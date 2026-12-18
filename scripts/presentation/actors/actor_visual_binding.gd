@tool
extends RefCounted

# ---------------------------------------------------------------------------
# ActorVisualBinding: the runtime link between ONE actor (player or enemy)
# (also run by the editor preview, hence @tool; it reads no autoload)
# and the custom visual of its ActorAppearance (docs/ARCHITECTURE.md "Actor
# presentation"). Created only when the appearance replaces the built-in body
# (visual_scene or sprite_frames); the built-in bodies never create one.
#
# OWNERSHIP AND TOPOLOGY
#   actor (CharacterBody3D, unchanged gameplay root, collision and contact)
#     ActorVisual (Node3D, `root`)   facing, procedural lean / lift / sink /
#                                     squash: the actor's visual_root
#       <visual scene> (`model`)     foot offset, visual scale, yaw correction
# The binding never moves the actor, never reads or writes a collision shape
# and never feeds a gameplay calculation. Attack origins, hit tests, ranges
# and the body capsule stay actor-space constants / definition data.
#
# BIND (spawn time, also outside the tree for render warm-up)
#   instantiate the scene (no _ready while outside the tree) -> ActorVisualAudit
#   -> REJECT on any physics / gameplay node or foreign script (`problems`;
#   the caller keeps the built-in body) -> placement -> collect animation
#   player, animated sprite, sprites and meshes -> material override, tint,
#   SpriteFrames -> anchors -> animation name check (`warnings`, never fatal).
#   The appearance resource and every resource of the scene are only READ.
#
# STATUS / HIT FLASH (per instance)
#   3D meshes: ONE private additive overlay material per binding, attached as
#   material_overlay only while it adds colour (hit flash, bleed / burn pulse,
#   telegraph, elite / carrier glow, player status). Sprites: modulate. The
#   model's own (shared) materials are never written.
#
# ANIMATION (pausable: the nodes inherit the actor's pause mode)
#   A requested state resolves through a fixed fallback chain to an existing
#   animation (idle <- move / status / recover / special, attack <- windup);
#   hit and death play only when they exist. Missing names are reported once
#   at bind time (`missing_animations`) and fall back silently afterwards.
#   AnimatedSprite3D: "<name>_<direction>" first (directional_sprites), then
#   "<name>"; a move cycle may be named walk_<direction> (Gunslinger), and an
#   idle without its own animation rests on frame 0 of that cycle.
# ---------------------------------------------------------------------------

const Audit := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
# The stored AnimatedSprite3D visual used by a SpriteFrames-only appearance.
const SPRITE_TEMPLATE_PATH := "res://scenes/actors/visuals/templates/animated_sprite3d_visual.tscn"
const HOLDER_NAME := "ActorVisual"
const ANCHORS: Array[StringName] = [&"weapon", &"effect", &"overhead"]
# The states every visual should resolve (reported when they do not).
const CHECKED_STATES: Array[StringName] = [&"idle", &"move", &"attack", &"hit", &"death"]
# Overlay colour per unit of emission energy (4.0 = the full white hit flash).
const OVERLAY_PER_ENERGY := 0.25
# Sprite brightening per unit of emission energy.
const SPRITE_PER_ENERGY := 0.35
const MOVING_SPEED := 0.1
# Shown length of a hit reaction on visuals without a measurable animation.
const SPRITE_HIT_SECONDS := 0.2

const FALLBACKS := {
	&"idle": [&"idle"],
	&"move": [&"move", &"idle"],
	&"windup": [&"windup", &"attack", &"idle"],
	&"attack": [&"attack", &"idle"],
	&"recover": [&"recover", &"idle"],
	&"special": [&"special", &"move", &"idle"],
	&"hit": [&"hit"],
	&"death": [&"death"],
	&"status": [&"status", &"idle"],
}

var appearance: ActorAppearance = null
var root: Node3D = null
var model: Node3D = null
var problems := PackedStringArray()
var warnings := PackedStringArray()
var missing_animations := PackedStringArray()
var missing_anchors := PackedStringArray()
var procedural_pose := true
var face_movement := true
var animation_player: AnimationPlayer = null
var animated_sprite: AnimatedSprite3D = null

var _sprites: Array[SpriteBase3D] = []
var _base_modulates: Array[Color] = []
var _geometry: Array[GeometryInstance3D] = []
var _overlay: StandardMaterial3D = null
var _overlay_on := false
var _anchor_nodes: Dictionary = {}
var _action: StringName = &""
var _locomotion: StringName = &"idle"
var _status_active := false
var _hit_left: float = 0.0
var _action_left: float = 0.0
var _action_duration := 0.0
var _dead := false
var _playing: StringName = &""
var _still := false
var _playing_still := false
var _direction := "down"

# Diagnostics (tests / probes; gameplay never reads them).
var animation_requests: int = 0
var animation_fallbacks: int = 0
var status_writes: int = 0


# -------------------------------------------------------------------- bind --

func bind(actor: Node3D, value: ActorAppearance) -> bool:
	# true: the custom visual is attached under `actor` and `root` is its
	# visual root. false: nothing is attached (see `problems`); the caller
	# keeps its built-in body.
	release()
	problems = PackedStringArray()
	warnings = PackedStringArray()
	missing_animations = PackedStringArray()
	missing_anchors = PackedStringArray()
	appearance = value
	if actor == null:
		problems.append("no actor to attach the visual to")
		return false
	if value == null or not value.uses_custom_body():
		problems.append("the appearance uses the built-in body")
		return false
	var packed := value.visual_scene
	if packed == null:
		packed = load(SPRITE_TEMPLATE_PATH) as PackedScene
	if packed == null or not packed.can_instantiate():
		problems.append("the visual scene cannot be instantiated")
		return false
	var instance := packed.instantiate()
	var report := Audit.audit_instance(instance)
	problems.append_array(report["errors"] as PackedStringArray)
	warnings.append_array(report["warnings"] as PackedStringArray)
	if not problems.is_empty() or not instance is Node3D:
		if problems.is_empty():
			problems.append("the visual scene root is not a Node3D")
		if instance != null:
			instance.free()
		return false
	model = instance as Node3D
	root = Node3D.new()
	root.name = HOLDER_NAME
	root.add_child(model)
	procedural_pose = value.procedural_pose
	face_movement = value.face_movement
	_apply_placement(value)
	_collect(model)
	_apply_materials(value)
	_resolve_anchors(value)
	_check_animations()
	actor.add_child(root)
	_refresh()
	return true


func release() -> void:
	# Detaches and frees the custom visual (failed binds, tests). The actor's
	# own exit frees a bound visual together with the actor.
	if root != null and is_instance_valid(root):
		if root.is_inside_tree():
			root.get_parent().remove_child(root)
		root.free()
	root = null
	model = null
	animation_player = null
	animated_sprite = null
	_sprites.clear()
	_base_modulates.clear()
	_geometry.clear()
	_anchor_nodes.clear()
	_overlay = null
	_overlay_on = false
	_playing = &""


func is_bound() -> bool:
	return root != null and is_instance_valid(root)


func has_meshes() -> bool:
	return not _geometry.is_empty()


func is_sprite_visual() -> bool:
	return _geometry.is_empty() and not _sprites.is_empty()


func _apply_placement(value: ActorAppearance) -> void:
	var scale_value := value.visual_scale if is_finite(value.visual_scale) and value.visual_scale > 0.0 else 1.0
	scale_value = clampf(scale_value, 0.05, 20.0)
	var offset := value.foot_offset if value.foot_offset.is_finite() else Vector3.ZERO
	var yaw := deg_to_rad(value.yaw_offset_degrees) if is_finite(value.yaw_offset_degrees) else 0.0
	model.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale_value), offset) * model.transform


func _collect(node: Node) -> void:
	var pending: Array[Node] = [node]
	var wanted := appearance.animation_player_path if appearance != null else NodePath()
	if not wanted.is_empty():
		animation_player = model.get_node_or_null(wanted) as AnimationPlayer
		if animation_player == null:
			warnings.append("animation_player_path '%s' finds no AnimationPlayer; the first one is used" % wanted)
	while not pending.is_empty():
		var current: Node = pending.pop_back()
		if current is AnimationPlayer and animation_player == null:
			animation_player = current as AnimationPlayer
		if current is SpriteBase3D:
			_sprites.append(current as SpriteBase3D)
			if current is AnimatedSprite3D and animated_sprite == null:
				animated_sprite = current as AnimatedSprite3D
		elif current is GeometryInstance3D:
			_geometry.append(current as GeometryInstance3D)
		pending.append_array(current.get_children())


func _apply_materials(value: ActorAppearance) -> void:
	if value.material_override != null:
		for geometry in _geometry:
			geometry.material_override = value.material_override
	if value.sprite_frames != null:
		if animated_sprite != null:
			animated_sprite.sprite_frames = value.sprite_frames
		else:
			warnings.append("sprite_frames are set but the visual has no AnimatedSprite3D")
	_base_modulates.clear()
	for sprite in _sprites:
		sprite.modulate = sprite.modulate * value.tint
		_base_modulates.append(sprite.modulate)
		if value.sprite_pixel_size > 0.0 and is_finite(value.sprite_pixel_size):
			sprite.pixel_size = value.sprite_pixel_size
	if not _geometry.is_empty():
		_overlay = StandardMaterial3D.new()
		_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_overlay.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_overlay.albedo_color = Color.BLACK


func _resolve_anchors(value: ActorAppearance) -> void:
	for anchor in ANCHORS:
		var path := value.anchor_path(anchor)
		var node: Node3D = null
		if not path.is_empty():
			node = model.get_node_or_null(path) as Node3D
		if node != null:
			_anchor_nodes[anchor] = node
		else:
			missing_anchors.append(String(anchor))
			warnings.append("missing %s anchor '%s': the actor-space fallback height %.2f m is used"
				% [anchor, path, value.fallback_height(anchor)])


func _check_animations() -> void:
	if animation_player == null and animated_sprite == null:
		return
	for state in CHECKED_STATES:
		if _own_animation(appearance.animation_for(state), state == &"move") == &"":
			missing_animations.append(String(state))
			warnings.append("missing '%s' animation (%s): %s" % [state, appearance.animation_for(state),
				"no reaction is played" if state == &"hit" or state == &"death" else "falls back to idle"])


# ----------------------------------------------------------------- anchors --

func anchor_node(anchor: StringName) -> Node3D:
	var node: Variant = _anchor_nodes.get(anchor)
	return node as Node3D if node is Node3D and is_instance_valid(node) else null


# ---------------------------------------------------------------- status --

func apply_status(enabled: bool, color: Color, energy: float) -> void:
	# Mirrors the actor's emission layer (hit flash, pulses, glows) onto the
	# custom visual. Writes only this binding's overlay and sprite modulates.
	status_writes += 1
	var strength := 0.0
	if enabled and is_finite(energy):
		strength = maxf(energy, 0.0)
	if _overlay != null:
		var on := strength > 0.001
		if on:
			var gain := minf(strength * OVERLAY_PER_ENERGY, 1.0)
			_overlay.albedo_color = Color(color.r * gain, color.g * gain, color.b * gain, 1.0)
		if on != _overlay_on:
			_overlay_on = on
			for geometry in _geometry:
				if is_instance_valid(geometry):
					geometry.material_overlay = _overlay if on else null
	var lift := minf(strength * SPRITE_PER_ENERGY, 1.5)
	for index in range(_sprites.size()):
		var sprite := _sprites[index]
		if not is_instance_valid(sprite):
			continue
		var base := _base_modulates[index]
		sprite.modulate = Color(base.r + color.r * lift, base.g + color.g * lift, base.b + color.b * lift, base.a)


func apply_sprite_modulate(value: Color) -> void:
	# Player status colours (dash, infection, soul, resonance, immunity blink)
	# multiplied onto every sprite's base modulate.
	status_writes += 1
	for index in range(_sprites.size()):
		var sprite := _sprites[index]
		if is_instance_valid(sprite):
			sprite.modulate = _base_modulates[index] * value


func apply_transparency(value: float) -> void:
	for geometry in _geometry:
		if is_instance_valid(geometry):
			geometry.transparency = value


func overlay_material() -> StandardMaterial3D:
	return _overlay


func overlay_attached() -> bool:
	return _overlay_on


func set_status_active(active: bool) -> void:
	if _status_active == active:
		return
	_status_active = active
	if _locomotion != &"move":
		_locomotion = &"status" if active else &"idle"
	_refresh()


# --------------------------------------------------------------- animation --

func set_action(state: StringName) -> void:
	# A held action state (windup / attack / recover / special); &"" clears it.
	if _dead or (state == _action and _action_left <= 0.0):
		return
	_action = state
	_action_left = 0.0
	_refresh()


func pulse_action(state: StringName, seconds: float) -> void:
	# An action held for `seconds` of physics time (player attacks); cleared
	# by update_locomotion, so it pauses with the actor.
	if _dead:
		return
	_action_left = clampf(seconds, 0.0, 5.0) if is_finite(seconds) else 0.0
	_action = state
	_action_duration = _action_left
	_playing = &""
	_refresh()


func action_weight() -> float:
	return clampf(_action_left / _action_duration, 0.0, 1.0) if _action_duration > 0.0 else 0.0


func current_action() -> StringName:
	return _action


func play_hit() -> void:
	if _dead:
		return
	if _resolve(&"hit") == &"":
		return
	_hit_left = SPRITE_HIT_SECONDS
	if animation_player != null and animation_player.has_animation(_playing_name(&"hit")):
		_hit_left = maxf(animation_player.get_animation(_playing_name(&"hit")).length, 0.05)
	_playing = &""
	_refresh()


func play_death() -> void:
	# The regular death pose of the visual (after the death admission; the
	# actor is freed on its own unchanged schedule).
	if _dead:
		return
	_dead = true
	_hit_left = 0.0
	var name := _resolve(&"death")
	if name != &"":
		_start(name, &"death")


func is_dead() -> bool:
	return _dead


func update_locomotion(velocity: Vector3, delta: float, face: bool, facing: Vector3 = Vector3.ZERO) -> void:
	# Once per physics step: idle / move / status choice, sprite direction and
	# (3D visuals, when the actor has no facing of its own) the movement yaw.
	if _dead or not is_bound():
		return
	var flat := Vector2(velocity.x, velocity.z)
	var moving := flat.length() > MOVING_SPEED
	var look := facing if facing.length_squared() > 0.001 else (Vector3(velocity.x, 0.0, velocity.z) if moving else Vector3.ZERO)
	if look.length_squared() > 0.001:
		set_direction(look)
		if face and face_movement and not is_sprite_visual():
			root.rotation.y = atan2(-look.x, -look.z)
	if _hit_left > 0.0 and is_finite(delta):
		_hit_left = maxf(_hit_left - maxf(delta, 0.0), 0.0)
	if _action_left > 0.0 and is_finite(delta):
		_action_left = maxf(_action_left - maxf(delta, 0.0), 0.0)
		if _action_left <= 0.0:
			_action = &""
	_locomotion = &"move" if moving else (&"status" if _status_active else &"idle")
	_refresh()


func set_direction(direction: Vector3) -> void:
	# Screen direction of directional sprites (the player's 4-way rule).
	if direction.length_squared() <= 0.001:
		return
	if absf(direction.x) > absf(direction.z):
		_direction = "right" if direction.x > 0.0 else "left"
	else:
		_direction = "down" if direction.z > 0.0 else "up"


func current_animation() -> StringName:
	return _playing


func requested_state() -> StringName:
	if _dead:
		return &"death"
	if _hit_left > 0.0:
		return &"hit"
	if _action != &"":
		return _action
	return _locomotion


func _refresh() -> void:
	if _dead or not is_bound():
		return
	var state := requested_state()
	var name := _resolve(state)
	if name == &"" and state == &"hit":
		name = _resolve(_action if _action != &"" else _locomotion)
	if name == &"":
		return
	if name != _playing or _still != _playing_still:
		_start(name, state)


func _start(name: StringName, state: StringName) -> void:
	animation_requests += 1
	_playing = name
	_playing_still = _still
	if animation_player != null and animation_player.has_animation(name):
		animation_player.play(name)
		return
	if animated_sprite != null and animated_sprite.sprite_frames != null:
		if _still and state != &"move":
			animated_sprite.animation = name
			animated_sprite.stop()
			animated_sprite.frame = 0
		else:
			animated_sprite.play(name)


func _resolve(state: StringName) -> StringName:
	# The existing animation for `state` along its fallback chain, else &"".
	_still = false
	if appearance == null or (animation_player == null and animated_sprite == null):
		return &""
	var chain: Array = FALLBACKS.get(state, [state])
	for index in range(chain.size()):
		var step: StringName = chain[index]
		var found := _own_animation(appearance.animation_for(step), step == &"move")
		if found != &"":
			if index > 0:
				animation_fallbacks += 1
			return found
		if step == &"idle" and animated_sprite != null:
			# Gunslinger convention: an idle without its own animation rests on
			# frame 0 of the directional walk cycle.
			var resting := _own_animation(appearance.animation_for(&"move"), true)
			if resting != &"":
				_still = true
				animation_fallbacks += 1
				return resting
	return &""


func _own_animation(name: StringName, move_cycle: bool) -> StringName:
	# The concrete animation name for a configured name (directional sprite
	# suffixes, the walk_<direction> move convention), or &"" when missing.
	if name == &"":
		return &""
	if animation_player != null:
		if animation_player.has_animation(name):
			return name
		return &""
	if animated_sprite == null or animated_sprite.sprite_frames == null:
		return &""
	var frames := animated_sprite.sprite_frames
	var candidates: Array[String] = []
	if appearance.directional_sprites:
		candidates.append("%s_%s" % [name, _direction])
	candidates.append(String(name))
	if move_cycle:
		if appearance.directional_sprites:
			candidates.append("walk_%s" % _direction)
		candidates.append("walk")
	for candidate in candidates:
		if frames.has_animation(StringName(candidate)):
			return StringName(candidate)
	return &""


func _playing_name(state: StringName) -> StringName:
	return appearance.animation_for(state) if appearance != null else &""


func describe() -> Dictionary:
	# Plain diagnostics (tests / probes).
	return {"bound": is_bound(), "meshes": _geometry.size(), "sprites": _sprites.size(),
		"animation_player": animation_player != null, "animated_sprite": animated_sprite != null,
		"problems": problems.duplicate(), "warnings": warnings.duplicate(),
		"missing_animations": missing_animations.duplicate(), "missing_anchors": missing_anchors.duplicate(),
		"playing": _playing, "action": _action, "dead": _dead, "overlay": _overlay_on,
		"requests": animation_requests, "fallbacks": animation_fallbacks}
