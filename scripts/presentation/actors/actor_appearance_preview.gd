@tool
class_name ActorAppearancePreview
extends Node3D

# ---------------------------------------------------------------------------
# ActorAppearancePreview: an editor-safe preview of one ActorAppearance
# against the actor's REAL body size (docs/ARCHITECTURE.md "Actor
# presentation"). Open res://scenes/actors/appearance_preview.tscn, assign a
# CharacterDefinition / EnemyDefinition (or an appearance alone) and compare
# the visual with the translucent collision capsule and the foot marker.
#
# SAFE BY CONSTRUCTION
# No actor scene is instanced, so no gameplay script, AI, timer, autoload
# (GameAudio, RunSession, GameProgress), physics body or sound is involved.
# The custom visual goes through the SAME ActorVisualBinding (and therefore
# the same ActorVisualAudit rejection) as the game. Everything this node
# creates is an unowned child: it is shown in the viewport but never saved
# into the preview scene. build_preview() also works outside any tree.
#
# BUILT-IN BODIES
# A definition whose appearance keeps the built-in body (the shipped
# profiles) is previewed with its REAL stored original look: the saved
# ActorAppearance.default_visual scene (res://scenes/actors/visuals/defaults/
# <id>_visual.tscn, the exact meshes, materials, transforms and part names the
# actor shows) is instanced as `default_instance`, audited like any visual,
# with the collision size as a translucent proxy. The code-driven poses
# (facing, flight, burrow, arm and blade swings) are applied by the actor
# script at runtime, so the original is shown in its rest pose. Only an
# appearance WITHOUT a stored original falls back to the sized, coloured
# capsule proxy.
# ---------------------------------------------------------------------------

const Binding := preload("res://scripts/presentation/actors/actor_visual_binding.gd")
const Audit := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
const PREVIEW_STATES: Array[StringName] = [&"idle", &"move", &"windup", &"attack", &"recover", &"special", &"hit",
	&"death", &"status"]

# A CharacterDefinition or EnemyDefinition (its appearance, radius, height
# and colour are used). Optional when `appearance` is set.
@export var definition: Resource:
	set(value):
		definition = value
		_queue_rebuild()
@export var appearance: ActorAppearance:
	set(value):
		appearance = value
		_queue_rebuild()
@export_enum("idle", "move", "windup", "attack", "recover", "special", "hit", "death", "status") var preview_state: int = 0:
	set(value):
		preview_state = value
		_apply_state()
@export var show_collision_proxy: bool = true:
	set(value):
		show_collision_proxy = value
		_queue_rebuild()
# Used when the definition has no size (a CharacterDefinition: the player
# capsule is 0.45 x 1.8 m in scenes/player/player.tscn).
@export var fallback_radius: float = 0.45
@export var fallback_height: float = 1.8

var binding: Binding = null
var proxy: MeshInstance3D = null
# The instanced stored original look (built-in bodies only), else null.
var default_instance: Node3D = null
var problems := PackedStringArray()
var notes := PackedStringArray()
var _pending := false


func _ready() -> void:
	build_preview()


func _queue_rebuild() -> void:
	if _pending:
		return
	if not is_inside_tree():
		return
	_pending = true
	_rebuild_deferred.call_deferred()


func _rebuild_deferred() -> void:
	_pending = false
	build_preview()


func resolved_appearance() -> ActorAppearance:
	if appearance != null:
		return appearance
	if definition != null:
		var value: Variant = definition.get(&"appearance")
		if value is ActorAppearance:
			return value as ActorAppearance
	return null


func body_radius() -> float:
	var value: Variant = definition.get(&"radius") if definition != null else null
	return float(value) if value is float and float(value) > 0.0 else fallback_radius


func body_height() -> float:
	var value: Variant = definition.get(&"height") if definition != null else null
	return float(value) if value is float and float(value) > 0.0 else fallback_height


func body_color() -> Color:
	if definition != null:
		for property in [&"color", &"body_color"]:
			var value: Variant = definition.get(property)
			if value is Color:
				return value as Color
	return Color(0.7, 0.7, 0.7)


func build_preview() -> bool:
	# Rebuilds the preview children. true when a custom visual is shown (a
	# built-in body shows its stored original instead and returns false).
	clear_preview()
	problems = PackedStringArray()
	notes = PackedStringArray()
	var look := resolved_appearance()
	var custom := look != null and look.uses_custom_body()
	var original := false
	if look != null and not custom and look.has_default_visual():
		original = _show_default_visual(look)
	if show_collision_proxy or look == null or (not custom and not original):
		_build_proxy(custom or original)
	var shown := false
	if look == null:
		notes.append("no appearance: assign a definition or an ActorAppearance")
	elif not custom and original:
		notes.append("built-in body, shown as its stored original %s (rest pose; the actor script animates the same parts at runtime); the translucent capsule is the collision size"
			% look.default_visual.resource_path)
	elif not custom:
		notes.append("built-in body: the actor script builds it at spawn; the proxy shows its collision size")
	else:
		binding = Binding.new()
		shown = binding.bind(self, look)
		if shown:
			notes.append_array(binding.warnings)
			_apply_state()
		else:
			problems.append_array(binding.problems)
			binding = null
	if Engine.is_editor_hint():
		update_configuration_warnings()
	return shown


func clear_preview() -> void:
	if binding != null:
		binding.release()
		binding = null
	if proxy != null and is_instance_valid(proxy):
		if proxy.get_parent() != null:
			proxy.get_parent().remove_child(proxy)
		proxy.free()
	proxy = null
	if default_instance != null and is_instance_valid(default_instance):
		if default_instance.get_parent() != null:
			default_instance.get_parent().remove_child(default_instance)
		default_instance.free()
	default_instance = null


func _show_default_visual(look: ActorAppearance) -> bool:
	# Instances the stored original look (unowned child, never saved into the
	# preview scene). It passes the same audit as any visual; a rejected or
	# broken original is reported and the capsule proxy is shown instead.
	var instance := look.default_visual.instantiate()
	var report := Audit.audit_instance(instance)
	var errors := report["errors"] as PackedStringArray
	if not errors.is_empty() or not instance is Node3D:
		for line in errors:
			problems.append("stored original %s: %s" % [look.default_visual.resource_path, line])
		if instance != null:
			instance.free()
		return false
	default_instance = instance as Node3D
	add_child(default_instance)
	return true


func _build_proxy(translucent: bool) -> void:
	proxy = MeshInstance3D.new()
	proxy.name = "CollisionProxy"
	var capsule := CapsuleMesh.new()
	capsule.radius = body_radius()
	capsule.height = maxf(body_height(), capsule.radius * 2.0)
	var material := StandardMaterial3D.new()
	var color := body_color()
	if translucent:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		color = Color(0.3, 0.8, 1.0, 0.25)
	material.albedo_color = color
	capsule.material = material
	proxy.mesh = capsule
	proxy.position.y = capsule.height * 0.5
	add_child(proxy)


func _apply_state() -> void:
	if binding == null or not binding.is_bound():
		return
	var state: StringName = PREVIEW_STATES[clampi(preview_state, 0, PREVIEW_STATES.size() - 1)]
	match state:
		&"idle", &"status":
			binding.set_action(&"")
			binding.set_status_active(state == &"status")
			binding.update_locomotion(Vector3.ZERO, 0.0, false)
		&"move":
			binding.set_action(&"")
			binding.update_locomotion(Vector3(0.0, 0.0, 1.0), 0.0, false)
		&"hit":
			binding.play_hit()
		&"death":
			binding.play_death()
		_:
			binding.set_action(state)


func _get_configuration_warnings() -> PackedStringArray:
	var found := PackedStringArray()
	for line in problems:
		found.append("REJECTED (the game keeps the built-in body): " + line)
	for line in notes:
		found.append(line)
	return found
