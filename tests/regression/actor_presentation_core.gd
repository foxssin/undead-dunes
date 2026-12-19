extends SceneTree

# ---------------------------------------------------------------------------
# ACTOR PRESENTATION CORE (docs/ARCHITECTURE.md "Actor presentation"): the
# appearance data, the visual audit, the runtime binding, the editor preview
# and the death-art registry WITHOUT an arena. Nothing here writes an
# autoload, a setting or a shipped resource (fixtures are built in memory).
#
#   catalog    all 3 CharacterDefinitions and all 11 EnemyDefinitions reference
#              their stored data/appearances/<id>.tres; every shipped
#              appearance keeps the built-in body except the Desert Reaper's,
#              whose custom rig (REAPER_MOTION) replaces it with the scythe kept
#              visible; EnemyDefinition.scene (the gameplay variant scene) is
#              untouched and distinct; the Gunslinger defaults to its capsule
#              and the player's legacy sprite fields keep their meaning through
#              an explicit opt-in (an in-memory duplicate; nothing shared is
#              written)
#   audit      ActorVisualAudit: clean scenes pass; every physics / gameplay /
#              camera / audio / timer node, a group and a foreign script is
#              REJECTED with a readable reason; a non-Node3D root is rejected;
#              the stored templates and examples are clean
#   binding    ActorVisualBinding on an out-of-tree actor: holder / model
#              topology, composed placement, anchors and fallbacks, animation
#              fallback chains (AnimationPlayer and directional AnimatedSprite3D),
#              per-instance status overlay / modulate without touching shared
#              materials, release
#   rejection  a rejected visual attaches nothing and reports why
#   preview    ActorAppearancePreview out of any tree (no autoload, no actor
#              scene): collision proxy at the real capsule size (the stored
#              original look: actor_default_visuals.gd), custom visual
#              through the same binding, rejection reported
#   death_art  WeaponDeathProfiles.resolve_art / art_draws / hides_body; the
#              renderer's sheet registry (usable / unusable / cached / bounded,
#              frozen copies), art-aware admission (one-argument compatibility,
#              blood-only, authored, unknown sheet downgrade, regular pose
#              refused), filtered drawing with a real camera, 32 / 256 bounds
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails as
# "FAIL: SECTION INCOMPLETE". Every minimum equals the section's full,
# unconditional check count.
# Summary: "ACTOR PRESENTATION CORE checks=N failures=M sections=K/6"; exit 1 on
# any failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/actor_presentation_core.gd
# ---------------------------------------------------------------------------

const Audit := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
const Binding := preload("res://scripts/presentation/actors/actor_visual_binding.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const Art := preload("res://scripts/presentation/weapon_death_art.gd")
const FX_PATH := "res://scripts/presentation/weapon_death_fx.gd"
const PREVIEW_PATH := "res://scripts/presentation/actors/actor_appearance_preview.gd"
const VISUAL_SCRIPT_PATH := "res://scripts/presentation/actors/actor_visual.gd"
const MODEL_TEMPLATE := "res://scenes/actors/visuals/templates/imported_model_visual.tscn"
const SPRITE_TEMPLATE := "res://scenes/actors/visuals/templates/sprite3d_visual.tscn"
const ANIMATED_TEMPLATE := "res://scenes/actors/visuals/templates/animated_sprite3d_visual.tscn"
const CAPSULE_EXAMPLE := "res://scenes/actors/visuals/examples/walker_capsule_visual.tscn"
const FRAMES := "res://assets/sprites/gunslinger/preview_frames.tres"
const REAPER_MOTION := "res://scenes/actors/visuals/desert_reaper_motion.tscn"
const REAPER_ORIGINAL := "res://scenes/actors/visuals/defaults/desert_reaper_visual.tscn"
const CHARACTERS := ["gunslinger", "desert_reaper", "scattergunner"]
const ENEMIES := ["walker", "runner", "tank", "bloated", "jackal", "scarab", "carrion_vulture", "burrowing_scorpion",
	"dune_abomination", "gravebound_pursuer", "thirsting_saint"]
# Enemies whose gameplay variant scene is their own (EnemyDefinition.scene).
const VARIANT_SCENES := ["bloated", "jackal", "scarab", "carrion_vulture", "burrowing_scorpion", "dune_abomination",
	"gravebound_pursuer", "thirsting_saint"]
const SECTION_MINIMUMS := {"catalog": 43, "audit": 19, "binding": 31, "rejection": 6, "preview": 9, "death_art": 32}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	for entry: Array in [["catalog", _test_catalog], ["audit", _test_audit], ["binding", _test_binding],
			["rejection", _test_rejection], ["preview", _test_preview], ["death_art", _test_death_art]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
	print("ACTOR PRESENTATION CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- fixtures --

static func pack(root_node: Node) -> PackedScene:
	# Owns every descendant by the root, packs it and frees the source tree.
	var pending: Array[Node] = []
	pending.append_array(root_node.get_children())
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		node.owner = root_node
		pending.append_array(node.get_children())
	var packed := PackedScene.new()
	packed.pack(root_node)
	root_node.free()
	return packed


static func mesh_scene(extra: Node = null, with_anchors: bool = false) -> PackedScene:
	var top := Node3D.new()
	top.name = "Fixture"
	var body := MeshInstance3D.new()
	body.name = "Body"
	var capsule := CapsuleMesh.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.2, 0.4, 0.9)
	capsule.material = material
	body.mesh = capsule
	top.add_child(body)
	if with_anchors:
		for anchor_name in ["WeaponAnchor", "EffectAnchor", "OverheadAnchor"]:
			var marker := Marker3D.new()
			marker.name = anchor_name
			marker.position = Vector3(0.0, 1.0, 0.0)
			top.add_child(marker)
	if extra != null:
		top.add_child(extra)
		if extra.get_child_count() > 0:
			pass
	return pack(top)


static func joined(lines: PackedStringArray) -> String:
	# Report lines (errors / warnings / problems / notes) as ONE text for
	# substring checks. String() has no PackedStringArray constructor, so the
	# typed array is joined explicitly.
	return "\n".join(lines)


static func appearance_with(scene: PackedScene) -> ActorAppearance:
	var look := ActorAppearance.new()
	look.visual_scene = scene
	return look


var _spare_actors: Array[Node] = []


func bound(look: ActorAppearance) -> Array:
	# [binding, actor]; the actor is an out-of-tree plain Node3D (freed at the
	# end of the section by free_spare_actors()).
	var actor := Node3D.new()
	_spare_actors.append(actor)
	var binding := Binding.new()
	binding.bind(actor, look)
	return [binding, actor]


func free_spare_actors() -> void:
	for actor in _spare_actors:
		if is_instance_valid(actor):
			actor.free()
	_spare_actors.clear()


# -------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	for id: String in CHARACTERS:
		var definition := load("res://data/characters/%s.tres" % id) as CharacterDefinition
		var look := definition.appearance if definition != null else null
		check(look != null and look.resource_path == "res://data/appearances/%s.tres" % id,
			"%s references its stored appearance" % id)
		if id == "scattergunner":
			check(look != null and look.visual_scene != null and look.visual_scene.resource_path == "res://scenes/actors/visuals/scattergunner_motion.tscn"
				and look.sprite_frames == null and look.uses_custom_body() and definition.uses_custom_visual()
				and look.default_visual != null and look.default_visual.resource_path == "res://scenes/actors/visuals/defaults/scattergunner_visual.tscn"
				and not definition.hide_weapon_with_sprite and not look.hide_weapon, "Scattergunner keeps the shotgun with the motion sheet")
		elif id == "desert_reaper":
			check(look != null and look.visual_scene != null and look.visual_scene.resource_path == REAPER_MOTION
				and look.sprite_frames == null and look.uses_custom_body() and definition.uses_custom_visual()
				and look.default_visual != null and look.default_visual.resource_path == REAPER_ORIGINAL,
				"%s replaces the built-in look with its custom rig (stored original unchanged)" % id)
		else:
			check(look != null and look.uses_custom_body() and definition.uses_custom_visual() and look.visual_scene.resource_path == "res://scenes/actors/visuals/gunslinger_motion.tscn",
				"%s uses its own directional atlas" % id)
	for id: String in ENEMIES:
		var definition := load("res://data/enemies/%s.tres" % id) as EnemyDefinition
		var look := definition.appearance if definition != null else null
		check(look != null and look.resource_path == "res://data/appearances/%s.tres" % id,
			"%s references its stored appearance" % id)
		check(look != null and look.uses_custom_body() == (id in ["tank", "bloated", "scarab", "burrowing_scorpion", "jackal", "carrion_vulture"]) and look.death_art == ActorAppearance.DeathArt.AUTO,
			"%s has the expected visual and AUTO death art" % id)
		var expects_scene := VARIANT_SCENES.has(id)
		check((definition.scene != null) == expects_scene and (definition.scene == null
			or definition.scene.resource_path.begins_with("res://scenes/enemies/")),
			"%s keeps its gameplay variant scene slot unchanged and separate" % id)
	var gunslinger := load("res://data/characters/gunslinger.tres") as CharacterDefinition
	var reaper := load("res://data/characters/desert_reaper.tres") as CharacterDefinition
	check(not gunslinger.uses_scene_sprite and not gunslinger.uses_sprite_art() and gunslinger.effective_sprite_frames() == null
		and gunslinger.uses_custom_visual(),
		"the Gunslinger defaults to a rig without an extra scene sprite")
	# LEGACY SPRITE (explicit local opt-in): an in-memory duplicate; the shared
	# definition and the shipped default are never written.
	var legacy := gunslinger.duplicate() as CharacterDefinition
	legacy.appearance = gunslinger.appearance.duplicate() as ActorAppearance
	legacy.appearance.visual_scene = null
	legacy.uses_scene_sprite = true
	check(legacy.uses_sprite_art() and legacy.effective_sprite_frames() == null and not legacy.uses_custom_visual()
		and not gunslinger.uses_scene_sprite,
		"an explicit legacy opt-in still selects the player scene's directional sprite (its own frames); the shipped default stays off")
	check(not reaper.uses_sprite_art() and reaper.effective_sprite_frames() == null and reaper.uses_custom_visual()
		and not reaper.hide_weapon_with_sprite and not reaper.appearance.hide_weapon,
		"the Desert Reaper shows its custom rig and keeps its visible scythe (hide_weapon_with_sprite off)")
	var sprite_look := ActorAppearance.new()
	sprite_look.sprite_frames = load(FRAMES) as SpriteFrames
	check(sprite_look.uses_custom_body() and sprite_look.animation_for(&"move") == &"move"
		and sprite_look.animation_for(&"unknown") == &"", "appearance state names and the custom-body predicate")


# ---------------------------------------------------------------- audit --

func _test_audit() -> void:
	var clean := Audit.audit_scene(mesh_scene())
	check((clean["errors"] as PackedStringArray).is_empty() and int(clean["geometry"]) == 1, "a plain mesh scene is clean")
	check(joined(clean["warnings"] as PackedStringArray).contains("static"),
		"a scene without animation is reported as static (warning only)")
	var rejected_types: Array[String] = ["StaticBody3D", "CharacterBody3D", "RigidBody3D", "Area3D", "CollisionShape3D",
		"CollisionPolygon3D", "RayCast3D", "Camera3D", "AudioStreamPlayer3D", "Timer", "NavigationAgent3D"]
	for type_name in rejected_types:
		var node := ClassDB.instantiate(type_name) as Node
		node.name = "Intruder"
		var report := Audit.audit_scene(mesh_scene(node))
		var errors := report["errors"] as PackedStringArray
		check(errors.size() >= 1 and String(errors[0]).contains("Intruder"), "a %s is rejected with its path (%s)"
			% [type_name, errors[0] if errors.size() > 0 else "no error"])
	var grouped := Node3D.new()
	grouped.name = "Grouped"
	grouped.add_to_group(&"enemies", true)
	check(joined(Audit.audit_scene(mesh_scene(grouped))["errors"] as PackedStringArray).contains("group"),
		"a persistent group is rejected")
	var scripted := Node3D.new()
	scripted.name = "Scripted"
	var foreign := GDScript.new()
	foreign.source_code = "extends Node3D\n"
	foreign.reload()
	scripted.set_script(foreign)
	check(joined(Audit.audit_scene(mesh_scene(scripted))["errors"] as PackedStringArray).contains("script"),
		"a foreign script is rejected")
	var plain_root := Node.new()
	check(joined(Audit.audit_instance(plain_root)["errors"] as PackedStringArray).contains("Node3D"),
		"a non-Node3D root is rejected")
	plain_root.free()
	var all_clean := true
	for path: String in [MODEL_TEMPLATE, SPRITE_TEMPLATE, ANIMATED_TEMPLATE, CAPSULE_EXAMPLE]:
		all_clean = all_clean and (Audit.audit_scene(load(path) as PackedScene)["errors"] as PackedStringArray).is_empty()
	check(all_clean, "the stored templates and the example are clean (ActorVisual is the allowed script)")
	check(Audit.is_visual_script(load(VISUAL_SCRIPT_PATH) as Script), "ActorVisual is recognised")
	check(not (Audit.audit_scene(null)["errors"] as PackedStringArray).is_empty(), "no scene is an error, not a crash")


# -------------------------------------------------------------- binding --

func _test_binding() -> void:
	var look := appearance_with(load(MODEL_TEMPLATE) as PackedScene)
	look.foot_offset = Vector3(0.0, 0.1, 0.0)
	look.visual_scale = 2.0
	look.yaw_offset_degrees = 180.0
	var pair := bound(look)
	var binding := pair[0] as Binding
	var actor := pair[1] as Node3D
	check(binding.is_bound() and binding.root.get_parent() == actor and binding.root.name == "ActorVisual",
		"the visual is attached under the actor as ActorVisual")
	check(binding.model.get_parent() == binding.root, "the visual scene is the holder's child")
	check(binding.model.position.is_equal_approx(Vector3(0.0, 0.1, 0.0)) and is_equal_approx(binding.model.scale.x, 2.0),
		"foot offset and visual scale are applied to the model")
	check(binding.model.transform.basis.z.normalized().is_equal_approx(Vector3(0.0, 0.0, -1.0)),
		"the 180 degree yaw correction turns the model's front around")
	check(binding.animation_player != null and binding.missing_animations.is_empty(), "the template resolves every checked state")
	check(binding.missing_anchors.is_empty() and binding.anchor_node(&"weapon") != null, "the template anchors are found")
	binding.set_action(&"windup")
	check(binding.current_animation() == &"windup", "windup plays the windup animation")
	binding.set_action(&"")
	binding.update_locomotion(Vector3(2.0, 0.0, 0.0), 0.016, true)
	check(binding.current_animation() == &"move" and is_equal_approx(binding.root.rotation.y, atan2(-2.0, 0.0)),
		"movement plays move and faces the movement (3D)")
	binding.update_locomotion(Vector3.ZERO, 0.016, true)
	check(binding.current_animation() == &"idle", "standing plays idle")
	var shared := ((binding.model.get_node("Model/Body") as MeshInstance3D).mesh as CapsuleMesh).material as StandardMaterial3D
	var albedo := shared.albedo_color
	binding.apply_status(true, Color.WHITE, 4.0)
	var body := binding.model.get_node("Model/Body") as MeshInstance3D
	check(binding.overlay_attached() and body.material_overlay == binding.overlay_material(),
		"a hit flash attaches the per-instance overlay")
	check(binding.overlay_material().albedo_color.is_equal_approx(Color(1.0, 1.0, 1.0, 1.0)), "the flash is full white")
	check(shared.albedo_color == albedo and body.material_override == null, "the shared model material is never written")
	var twin := bound(look)
	check((twin[0] as Binding).overlay_material() != binding.overlay_material(), "every binding owns its own overlay")
	binding.apply_status(false, Color.WHITE, 0.0)
	check(not binding.overlay_attached() and body.material_overlay == null, "the overlay detaches when the flash ends")
	binding.play_hit()
	check(binding.requested_state() == &"hit" and binding.current_animation() == &"hit", "a hit plays its reaction")
	binding.play_death()
	check(binding.is_dead() and binding.current_animation() == &"death", "death plays the death animation")
	binding.set_action(&"attack")
	check(binding.current_animation() == &"death", "nothing replaces the death pose")
	# Fallback chains on missing names.
	var renamed := appearance_with(load(MODEL_TEMPLATE) as PackedScene)
	renamed.windup_animation = &"missing_windup"
	renamed.hit_animation = &"missing_hit"
	renamed.recover_animation = &""
	var fallback := bound(renamed)[0] as Binding
	fallback.set_action(&"windup")
	check(fallback.current_animation() == &"attack", "a missing windup falls back to attack")
	fallback.set_action(&"recover")
	check(fallback.current_animation() == &"idle", "an empty recover name falls back to idle")
	fallback.play_hit()
	check(fallback.current_animation() == &"idle" and fallback.missing_animations.has("hit"),
		"a missing hit keeps the current animation and is reported once")
	# Directional sprites (AnimatedSprite3D template with the Gunslinger frames).
	var sprite_look := ActorAppearance.new()
	sprite_look.sprite_frames = load(FRAMES) as SpriteFrames
	sprite_look.tint = Color(1.0, 0.5, 0.5)
	var sprite_pair := bound(sprite_look)
	var sprite_binding := sprite_pair[0] as Binding
	check(sprite_binding.is_bound() and sprite_binding.animated_sprite != null
		and sprite_binding.animated_sprite.sprite_frames == sprite_look.sprite_frames, "SpriteFrames alone use the stored template")
	check(sprite_binding.is_sprite_visual() and sprite_binding.current_animation() == &"idle_down", "idle uses idle_<direction>")
	sprite_binding.update_locomotion(Vector3(-3.0, 0.0, 0.0), 0.016, true)
	check(sprite_binding.current_animation() == &"walk_left" and is_equal_approx(sprite_binding.root.rotation.y, 0.0),
		"a sprite walks with walk_<direction> and is never turned edge-on")
	check(sprite_binding.animated_sprite.modulate.is_equal_approx(Color(1.0, 0.5, 0.5)), "the tint is the sprite's base modulate")
	sprite_binding.apply_status(true, Color.WHITE, 4.0)
	check(sprite_binding.animated_sprite.modulate.r > 1.0, "a flash brightens the sprite (modulate)")
	sprite_binding.apply_status(false, Color.WHITE, 0.0)
	check(sprite_binding.animated_sprite.modulate.is_equal_approx(Color(1.0, 0.5, 0.5)), "the sprite returns to its tint")
	# Walk-only frames: idle rests on frame 0 of the walk cycle.
	var walk_only := SpriteFrames.new()
	walk_only.add_animation(&"walk_down")
	walk_only.add_frame(&"walk_down", PlaceholderTexture2D.new())
	var still_look := ActorAppearance.new()
	still_look.sprite_frames = walk_only
	var still := bound(still_look)[0] as Binding
	check(still.current_animation() == &"walk_down" and not still.animated_sprite.is_playing(),
		"an idle without frames rests on the walk cycle's first frame")
	# Missing anchors fall back.
	var bare := bound(appearance_with(mesh_scene()))[0] as Binding
	check(bare.is_bound() and bare.missing_anchors.size() == 3 and bare.anchor_node(&"effect") == null,
		"a visual without anchors reports all three and uses fallbacks")
	check(joined(bare.warnings).contains("fallback"), "the anchor warning names the fallback")
	var anchored := bound(appearance_with(mesh_scene(null, true)))[0] as Binding
	check(anchored.missing_anchors.is_empty(), "anchors by the standard names are found")
	binding.release()
	check(not binding.is_bound() and actor.get_child_count() == 0, "release detaches and frees the visual")
	free_spare_actors()


# ------------------------------------------------------------ rejection --

func _test_rejection() -> void:
	var body := StaticBody3D.new()
	body.name = "ImportedCollision"
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	var look := appearance_with(mesh_scene(body))
	var actor := Node3D.new()
	var binding := Binding.new()
	check(not binding.bind(actor, look), "an imported collision body is rejected")
	check(actor.get_child_count() == 0 and not binding.is_bound(), "a rejected visual attaches nothing")
	var reasons := joined(binding.problems)
	check(reasons.contains("StaticBody3D") and reasons.contains("Shape"),
		"the reason names the body and its shape")
	var builtin := ActorAppearance.new()
	check(not binding.bind(actor, builtin) and joined(binding.problems).contains("built-in"),
		"the built-in body never creates a binding")
	check(not binding.bind(null, look), "no actor: refused, never a crash")
	var area := Area3D.new()
	check(not Binding.new().bind(actor, appearance_with(mesh_scene(area))) and actor.get_child_count() == 0,
		"an Area3D (new hit or contact volume) is rejected")
	actor.free()


# -------------------------------------------------------------- preview --

func _test_preview() -> void:
	var preview_script := load(PREVIEW_PATH) as GDScript
	var preview: Node3D = preview_script.new()
	preview.set(&"definition", load("res://data/enemies/walker.tres"))
	check(not bool(preview.call(&"build_preview")),
		"a built-in body is no custom visual (its stored original + the collision proxy are shown)")
	var proxy := preview.get(&"proxy") as MeshInstance3D
	var capsule := proxy.mesh as CapsuleMesh if proxy != null else null
	check(capsule != null and is_equal_approx(capsule.radius, 0.45) and is_equal_approx(capsule.height, 1.8),
		"the proxy has the real Walker capsule size")
	check(joined(preview.get(&"notes") as PackedStringArray).contains("built-in"), "the preview explains the built-in body")
	preview.set(&"appearance", load("res://data/appearances/examples/walker_model_example.tres"))
	check(bool(preview.call(&"build_preview")), "a custom appearance previews through the binding")
	var binding: Object = preview.get(&"binding")
	check(binding != null and bool(binding.call(&"is_bound")) and preview.get_node_or_null("ActorVisual") != null,
		"the preview shows the custom visual")
	preview.set(&"preview_state", 3)
	preview.call(&"_apply_state")
	check(binding != null and binding.call(&"current_animation") == &"attack", "the preview plays a chosen state")
	var body := StaticBody3D.new()
	preview.set(&"appearance", appearance_with(mesh_scene(body)))
	check(not bool(preview.call(&"build_preview"))
		and joined(preview.get(&"problems") as PackedStringArray).contains("StaticBody3D"),
		"the preview reports a rejected visual")
	check(preview.get_node_or_null("ActorVisual") == null, "a rejected visual is not shown")
	var owned := 0
	for child in preview.get_children():
		if child.owner != null:
			owned += 1
	check(owned == 0, "preview children are unowned (never saved into a scene)")
	preview.free()


# ------------------------------------------------------------- death art --

func authored_art() -> ActorDeathArt:
	var image := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.6, 0.9, 1.0))
	var art := ActorDeathArt.new()
	art.atlas = ImageTexture.create_from_image(image)
	art.pixel_size = 0.05
	art.body_regions = [Rect2i(0, 0, 16, 32), Rect2i(16, 0, 16, 32)]
	art.stump_regions = [Rect2i(32, 0, 16, 32)]
	art.fragment_regions = [Rect2i(48, 0, 8, 8)]
	return art


func request(profile: int, index: int) -> Dictionary:
	return {"profile": profile, "point": Vector3(float(index) * 0.1, 0.0, 0.0), "direction": Vector3.RIGHT, "seed": index,
		"victim_id": 2000 + index, "attack_id": index}


func _test_death_art() -> void:
	# The ONE resolution (never built-in pieces over a custom body).
	check(Profiles.resolve_art(Profiles.APPEARANCE_AUTO, false, false) == Profiles.ART_BUILT_IN, "AUTO + built-in: built-in pieces")
	check(Profiles.resolve_art(Profiles.APPEARANCE_AUTO, true, false) == Profiles.ART_BLOOD_ONLY, "AUTO + custom: blood only")
	check(Profiles.resolve_art(Profiles.APPEARANCE_BUILT_IN_WALKER, true, true) == Profiles.ART_BLOOD_ONLY,
		"built-in Walker pieces are refused for a custom body")
	check(Profiles.resolve_art(Profiles.APPEARANCE_REGULAR_POSE, false, false) == Profiles.ART_REGULAR_POSE, "regular pose")
	check(Profiles.resolve_art(Profiles.APPEARANCE_BLOOD_ONLY, false, false) == Profiles.ART_BLOOD_ONLY, "explicit blood only")
	check(Profiles.resolve_art(Profiles.APPEARANCE_AUTHORED, true, true) == Profiles.ART_AUTHORED, "usable authored art")
	check(Profiles.resolve_art(Profiles.APPEARANCE_AUTHORED, true, false) == Profiles.ART_BLOOD_ONLY,
		"unusable authored art on a custom body falls back to blood only")
	var never_built_in := true
	for mode in range(5):
		for usable: bool in [false, true]:
			never_built_in = never_built_in and Profiles.resolve_art(mode, true, usable) != Profiles.ART_BUILT_IN
	check(never_built_in, "no appearance mode ever yields built-in pieces for a custom body")
	var blood_kinds := true
	for kind in range(Art.Kind.size()):
		var figure := Art.is_body(kind) or kind == Art.Kind.FRAGMENT
		blood_kinds = blood_kinds and Profiles.art_draws(Profiles.ART_BLOOD_ONLY, kind) == not figure \
			and Profiles.art_draws(Profiles.ART_BUILT_IN, kind) and not Profiles.art_draws(Profiles.ART_REGULAR_POSE, kind)
	check(blood_kinds, "blood-only draws every blood kind and no body / fragment kind")
	check(Profiles.hides_body(Profiles.ART_BUILT_IN) and Profiles.hides_body(Profiles.ART_AUTHORED)
		and not Profiles.hides_body(Profiles.ART_BLOOD_ONLY), "only figure-drawing modes hide the actor's body")
	var art := authored_art()
	check(art.is_usable() and art.valid_regions() == 4 and art.problems().is_empty(), "a sheet with regions is usable")
	var empty_art := ActorDeathArt.new()
	check(not empty_art.is_usable() and not empty_art.problems().is_empty(), "a sheet without texture is unusable and explained")
	# The renderer, staged under a real camera.
	var world := Node3D.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 10.0, 7.0), Vector3.ZERO)
	camera.current = true
	var flow := RunFlow.new()
	var fx: Node3D = (load(FX_PATH) as GDScript).new()
	world.add_child(fx)
	fx.call(&"setup", flow)
	check(fx.get_child_count() == 1 and int(fx.call(&"sheet_count")) == 0, "no sheet node without authored art")
	check(int(fx.call(&"register_death_art", empty_art)) == 0 and int(fx.get(&"sheets_refused")) == 1,
		"an unusable sheet is refused")
	var key := int(fx.call(&"register_death_art", art))
	check(key == 1 and fx.get_child_count() == 2, "a usable sheet registers once with one view node")
	check(int(fx.call(&"register_death_art", art)) == key and fx.get_child_count() == 2, "the same sheet is cached")
	# One-argument compatibility and the art modes.
	check(bool(fx.call(&"admit", request(Profiles.PISTOL, 0))), "the one-argument admission still works")
	var records := fx.call(&"records") as Array
	check(int((records[0] as Dictionary)["art"]) == Profiles.ART_BUILT_IN, "a default admission is built-in")
	fx.call(&"refresh")
	var built_in_drawn := int(fx.get(&"drawn_pieces"))
	fx.call(&"clear")
	check(bool(fx.call(&"admit", request(Profiles.PISTOL, 1), Profiles.ART_BLOOD_ONLY, 0)), "blood-only is admitted")
	fx.call(&"refresh")
	var blood_drawn := int(fx.get(&"drawn_pieces"))
	check(built_in_drawn > 0 and blood_drawn == built_in_drawn - 1 and int(fx.get(&"sheet_drawn_pieces")) == 0,
		"blood-only draws the same death without the body piece (%d vs %d)" % [blood_drawn, built_in_drawn])
	fx.call(&"clear")
	check(bool(fx.call(&"admit", request(Profiles.PISTOL, 2), Profiles.ART_AUTHORED, key)), "authored art is admitted")
	fx.call(&"refresh")
	check(int(fx.get(&"sheet_drawn_pieces")) == 1 and int(fx.get(&"drawn_pieces")) == built_in_drawn - 1,
		"the authored body piece is drawn from the sheet, blood from the shared atlas")
	# Frozen registration: a later edit of the resource changes nothing drawn.
	art.body_regions = []
	art.atlas = null
	fx.call(&"refresh")
	check(int(fx.get(&"sheet_drawn_pieces")) == 1, "a running effect keeps the registered (frozen) sheet")
	fx.call(&"clear")
	check(bool(fx.call(&"admit", request(Profiles.SHOTGUN, 3), Profiles.ART_AUTHORED, 99))
		and int(((fx.call(&"records") as Array)[0] as Dictionary)["art"]) == Profiles.ART_BLOOD_ONLY
		and int(fx.get(&"art_downgrades")) == 1, "an unknown sheet key downgrades to blood only, never built-in pieces")
	var refused_before := int(fx.get(&"refused_invalid"))
	check(not bool(fx.call(&"admit", request(Profiles.PISTOL, 4), Profiles.ART_REGULAR_POSE, 0))
		and not bool(fx.call(&"admit", request(Profiles.PISTOL, 5), 77, 0))
		and int(fx.get(&"refused_invalid")) == refused_before + 2, "regular pose and unknown modes are refused")
	fx.call(&"clear")
	# Bounds hold with the art modes (blood only and authored alike).
	for index in range(40):
		fx.call(&"admit", request(Profiles.PISTOL, 10 + index), Profiles.ART_AUTHORED if index % 2 == 0
			else Profiles.ART_BLOOD_ONLY, key)
	fx.call(&"refresh")
	check(int(fx.call(&"live_count")) == Profiles.MAX_RECORDS and int(fx.call(&"reserved_pieces")) <= Profiles.MAX_PIECES,
		"40 deaths keep 32 records and at most 256 reserved pieces")
	check(int(fx.get(&"evicted")) > 0 and fx.get_child_count() == 2, "oldest eviction, no node per death")
	check(int(fx.get(&"drawn_pieces")) + int(fx.get(&"sheet_drawn_pieces")) <= Profiles.MAX_PIECES, "drawn pieces are bounded")
	var snapshot := fx.call(&"snapshot") as Dictionary
	check(int(snapshot["sheets"]) == 1 and int((snapshot["admitted_by_art"] as Dictionary)[Profiles.ART_AUTHORED]) >= 20,
		"diagnostics count sheets and admissions per art")
	for index in range(3):
		var other := authored_art()
		fx.call(&"register_death_art", other)
	check(int(fx.call(&"sheet_count")) == 4 and int(fx.call(&"register_death_art", authored_art())) == 0,
		"at most four sheets per renderer")
	fx.call(&"close")
	check(int(fx.call(&"live_count")) == 0 and int(fx.get(&"sheet_drawn_pieces")) == 0, "close clears every sheet too")
	world.queue_free()
	await process_frame
	check(not is_instance_valid(fx), "teardown frees the renderer and its sheet views")
