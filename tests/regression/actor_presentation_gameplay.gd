extends SceneTree

# ---------------------------------------------------------------------------
# ACTOR PRESENTATION GAMEPLAY (docs/ARCHITECTURE.md "Actor presentation"):
# real arenas, the real director spawn path (CombatController.track_enemy binds
# the death renderer), real bullets and swings. Custom looks are applied by
# TEMPORARILY assigning an ActorAppearance to the cached shipped definition and
# restored afterwards (teardown asserts every original is back); legacy
# fixtures TEMPORARILY set a definition property (uses_scene_sprite) before the
# Player's _ready and restore it the same way; the shipped files on disk are
# never written.
#
#   defaults   all 11 enemies keep their built-in look: no binding, the named
#              built-in body roots. All three heroes bind directional motion
#              sheets. All three hide their
#              capsule and scene sprite and show their animated
#              weapon look (tests/regression/weapon_looks.gd covers it fully).
#              Legacy: a scoped uses_scene_sprite opt-in still shows the
#              Gunslinger's directional sprite with a hidden code-built box
#   swap       a stored model visual on every non-boss enemy, both bosses, the
#              Pursuer and a player; SpriteFrames-only looks (enemy and player
#              scene sprite); a weapon appearance; capsule / contact shapes and
#              the variant's own body root follow the swap correctly
#   rejection  imported physics is rejected with a reason; the built-in body,
#              collision bits and the player's built-in capsule stay (and the
#              sprite under a scoped legacy opt-in)
#   fallbacks  missing animations and anchors: stepping, anchor fallbacks
#   status     hit flash, elite glow, bleed pulse and pause on the per-instance
#              overlay; the shared model material never changes
#   parity     body radius, strike height, contact radius, collision bits and
#              damage are identical with and without a custom visual; a
#              custom-visual Gunslinger's real bullet kills with the real
#              PROJECTILE provenance from the unchanged origin
#   poses      Jackal facing, Vulture flight / dive, Scorpion burrow / strike,
#              Abomination, Gravebound Pursuer (every own attack kind) and
#              Thirsting Saint windup / attack / rise on custom visuals
#   death      built-in default, blood-only custom, regular pose, authored
#              sheet, frozen look after a resource change, reentrant clear via
#              the custom visual's visibility_changed (no revival), the 0.08 s
#              removal kept
#   bounded    40 custom-visual Walkers killed by real swings in one frame:
#              32 / 256 bounds, blood-only records, no node per death
#   warmup     the render warm-up shell (out of tree, no _ready) builds the
#              default boss body and a custom model / sprite boss visual
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails as
# "FAIL: SECTION INCOMPLETE". Every minimum equals the section's full count.
# Summary: "ACTOR PRESENTATION GAMEPLAY checks=N failures=M sections=K/10"
# (+1 teardown check); exit 1 on any failure.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#        --script res://tests/regression/actor_presentation_gameplay.gd
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const PursuerFixture := preload("res://tests/support/pursuer_fixture.gd")
const Catalog := preload("res://scripts/characters/character_catalog.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WARMUP_PATH := "res://scripts/presentation/render_warmup.gd"
const MODEL_LOOK := "res://data/appearances/examples/walker_model_example.tres"
const SPRITE_LOOK := "res://data/appearances/examples/walker_sprite_example.tres"
const MODEL_SCENE := "res://scenes/actors/visuals/templates/imported_model_visual.tscn"
const FRAMES := "res://assets/sprites/gunslinger/preview_frames.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://progress.save"]
const REGULAR := ["walker", "runner", "tank", "bloated", "jackal", "scarab", "carrion_vulture", "burrowing_scorpion"]
const ROOT_MEMBERS := {"jackal": "canine_root", "scarab": "scarab_body", "carrion_vulture": "bird_root",
	"burrowing_scorpion": "body_root"}
const BUILT_IN_ROOTS := {"jackal": "CanineBody", "scarab": "ScarabBody", "carrion_vulture": "VultureBody",
	"burrowing_scorpion": "ScorpionBody"}
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const B_APPROACH := 1
const LETHAL := 1.0e7
const SECTION_MINIMUMS := {"defaults": 26, "swap": 32, "rejection": 6, "fallbacks": 5, "status": 7, "parity": 7,
	"poses": 14, "death": 11, "bounded": 4, "warmup": 6}
# Distance (m) allowed between the weapon swing node and the rigged hand's grip.
const HAND_TOLERANCE := 0.08

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var sections_complete := 0
# Resource -> its original appearance (restored by restore_all()).
var _originals := {}
# Resource -> {property: original value} (use_property / restore_all()).
var _property_originals := {}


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
	restore_all()
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	var shipped := {}
	for id: String in REGULAR + ["dune_abomination", "gravebound_pursuer", "thirsting_saint"]:
		shipped[id] = (load("res://data/enemies/%s.tres" % id) as EnemyDefinition).appearance
	var shipped_characters := {}
	for index in range(3):
		var character := Catalog.get_definition(index)
		shipped_characters[index] = [character.appearance, character.uses_scene_sprite, character.hide_weapon_with_sprite]
	for entry: Array in [["defaults", _test_defaults], ["swap", _test_swap], ["rejection", _test_rejection],
			["fallbacks", _test_fallbacks], ["status", _test_status], ["parity", _test_parity], ["poses", _test_poses],
			["death", _test_death], ["bounded", _test_bounded], ["warmup", _test_warmup]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	var restored := true
	for id: String in shipped:
		restored = restored and (load("res://data/enemies/%s.tres" % id) as EnemyDefinition).appearance == shipped[id]
	for index in range(3):
		var character := Catalog.get_definition(index)
		restored = restored and character.appearance != null and [character.appearance, character.uses_scene_sprite,
			character.hide_weapon_with_sprite] == shipped_characters[index]
	# The shipped defaults themselves: no custom body for the Gunslinger, a rig
	# visual_scene for Desert Reaper and Scattergunner.
	restored = restored and Catalog.get_definition(GUNSLINGER).appearance.uses_custom_body() \
		and not Catalog.get_definition(GUNSLINGER).uses_scene_sprite \
		and Catalog.get_definition(REAPER).uses_custom_visual() and Catalog.get_definition(SCATTERGUNNER).uses_custom_visual()
	check(restored and _file_stamps() == stamps,
		"every shipped appearance is restored and the real settings / progress files are byte-identical")
	await create_timer(0.3, true, false, true).timeout
	print("ACTOR PRESENTATION GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func enemy_def(id: String) -> EnemyDefinition:
	return load("res://data/enemies/%s.tres" % id) as EnemyDefinition


func use_look(target: Resource, look: ActorAppearance) -> void:
	# Temporary appearance override of a cached shipped definition.
	if not _originals.has(target):
		_originals[target] = target.get(&"appearance")
	target.set(&"appearance", look)


func use_property(target: Resource, property: StringName, value: Variant) -> void:
	# Temporary value of a cached definition property, set BEFORE the Player's
	# _ready reads it (restore_all puts the original back).
	if not _property_originals.has(target):
		_property_originals[target] = {}
	var saved: Dictionary = _property_originals[target]
	if not saved.has(property):
		saved[property] = target.get(property)
	target.set(property, value)


func restore_all() -> void:
	for target: Resource in _originals:
		target.set(&"appearance", _originals[target])
	_originals.clear()
	for target: Resource in _property_originals:
		var saved: Dictionary = _property_originals[target]
		for property: StringName in saved:
			target.set(property, saved[property])
	_property_originals.clear()


func weapon_on_hand(hero: Node) -> bool:
	# The weapon swing node sits on the rigged hand's valid grip (the weapon
	# anchor's weapon_grip_world()).
	var binding: Object = hero.get("visual_binding")
	var model := binding.get("model") as Node3D if binding != null else null
	if model != null and model.has_method(&"snap_shot"):
		var view: Object = hero.get("weapon_look_view")
		var sprite := view.get("sidearm_sprite") as Sprite3D
		var art := preload("res://scripts/presentation/actors/shotgun_art.gd")
		var hand: Vector3 = model.call(&"cell_point", art.grip(model.get("facing"), model.get("pose")))
		return sprite != null and sprite.is_visible_in_tree() and sprite.texture == art.ATLAS \
			and is_equal_approx(sprite.global_position.distance_to(hand), 0.035)
	var anchor := binding.call(&"anchor_node", &"weapon") as Node3D if binding != null else null
	if anchor == null or not anchor.has_method(&"weapon_grip_world"):
		return false
	var grip: Variant = anchor.call(&"weapon_grip_world")
	return grip is Vector3 and (hero.get("weapon_mesh") as Node3D).global_position.distance_to(grip) <= HAND_TOLERANCE


func model_look() -> ActorAppearance:
	return load(MODEL_LOOK) as ActorAppearance


func scene_look(scene: PackedScene) -> ActorAppearance:
	var look := ActorAppearance.new()
	look.visual_scene = scene
	return look


func physics_scene() -> PackedScene:
	# An "imported model" that kept its generated collision body.
	var top := Node3D.new()
	top.name = "ImportedModel"
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	mesh.mesh = BoxMesh.new()
	top.add_child(mesh)
	var body := StaticBody3D.new()
	body.name = "Mesh-col"
	top.add_child(body)
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	return pack(top)


func bare_scene() -> PackedScene:
	# A static mesh: no AnimationPlayer, no anchors.
	var top := Node3D.new()
	top.name = "Bare"
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	mesh.mesh = SphereMesh.new()
	top.add_child(mesh)
	return pack(top)


static func joined(lines: PackedStringArray) -> String:
	# Report lines as ONE text for substring checks. String() has no
	# PackedStringArray constructor, so the typed array is joined explicitly.
	return "\n".join(lines)


static func pack(top: Node) -> PackedScene:
	var pending: Array[Node] = []
	pending.append_array(top.get_children())
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		node.owner = top
		pending.append_array(node.get_children())
	var packed := PackedScene.new()
	packed.pack(top)
	top.free()
	return packed


func new_arena(character_index: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9393)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, id: String, offset: Vector3, extra: Dictionary = {}, pinned: bool = true) -> Node3D:
	var modifiers := {"health_multiplier": 1.0, "xp_reward": 0, "provenance": DamageSource.PROVENANCE_REGULAR}
	for key: Variant in extra:
		modifiers[key] = extra[key]
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(enemy_def(id), modifiers, hero.global_position + offset)
	if enemy != null and pinned:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
	return enemy


func spawn_boss(arena: Node, path: String, at: Vector3) -> Node3D:
	var definition := load(path) as BossDefinition
	var boss: Node3D = arena.director.spawn_definition(definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", definition, 1)}, at)
	if boss == null:
		return null
	boss.set("screen_check_override", 0)
	for index in range(400):
		if int(boss.get("state")) == B_APPROACH:
			break
		await physics_frame
	boss.set("cooldown_remaining", 1.0e6)
	return boss


func binding_of(enemy: Object) -> Object:
	return enemy.get("visual_binding") if enemy != null and is_instance_valid(enemy) else null


func alive_id(enemy_id: int) -> bool:
	var node: Object = instance_from_id(enemy_id) if enemy_id != 0 else null
	return node != null and not bool(node.get("is_dead"))


func until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await physics_frame
	return bool(condition.call())


func shoot_dead(arena: Node, enemy: Node3D, max_steps: int = 60) -> bool:
	var offset: Vector3 = enemy.global_position - (arena.player as Node3D).global_position
	offset.y = 0.0
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(offset.normalized())
	var enemy_id := enemy.get_instance_id()
	return await until(func() -> bool: return not alive_id(enemy_id), max_steps)


func fx_of(arena: Node) -> Node3D:
	return arena.combat.weapon_death_fx as Node3D


func shape_of(enemy: Node3D, path: String) -> CapsuleShape3D:
	return (enemy.get_node(path) as CollisionShape3D).shape as CapsuleShape3D


func has_descendant_of(node: Node, type_name: String) -> bool:
	return not node.find_children("*", type_name, true, false).is_empty()


func constant(node: Object, enum_name: String, value_name: String) -> int:
	# An enum value of the actor's script or one of its base scripts.
	var current := node.get_script() as Script
	while current != null:
		var constants := current.get_script_constant_map()
		if constants.get(enum_name) is Dictionary:
			return int((constants[enum_name] as Dictionary)[value_name])
		current = current.get_base_script()
	return -1


# ------------------------------------------------------------- defaults --

func _test_defaults() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var index := 0
	for id: String in REGULAR:
		var angle := TAU * float(index) / float(REGULAR.size())
		index += 1
		var enemy := spawn(arena, id, Vector3(cos(angle), 0.0, sin(angle)) * 5.0)
		await physics(1)
		if id in ["tank", "bloated", "scarab", "burrowing_scorpion", "jackal", "carrion_vulture"]:
			check(enemy.get("appearance") == enemy_def(id).appearance and not (enemy.get("mesh") as Node3D).visible,
				"%s hides its original mesh when the custom body is bound" % id)
			var model := enemy.get("_heavy_motion") as Node3D
			check(model != null and binding_of(enemy).get("model") == model
				and model.scene_file_path == "res://scenes/actors/visuals/%s_motion.tscn" % id
				and model.get_node("Body").is_visible_in_tree(), "%s shows the bound motion sheet" % id)
			continue
		check(enemy != null and binding_of(enemy) == null and enemy.get("appearance") == enemy_def(id).appearance,
			"%s: the shipped appearance keeps the built-in body (no binding)" % id)
		var root_node := enemy.get("visual_root") as Node3D
		var expected: Variant = BUILT_IN_ROOTS.get(id, "MeshInstance3D")
		check(root_node != null and root_node.is_visible_in_tree() and String(root_node.name) == String(expected),
			"%s: the built-in body root %s is shown" % [id, expected])
	for boss_path: String in [ABOMINATION_BOSS, SAINT_BOSS]:
		var boss_arena: Node = await new_arena(GUNSLINGER)
		var boss := await spawn_boss(boss_arena, boss_path, (boss_arena.player as Node3D).global_position + Vector3(6.0, 0.0, 0.0))
		check_boss_sheet(boss, boss_path.get_file().get_basename())
	var hunt_arena: Node = await new_arena(GUNSLINGER)
	var pursuer: Node3D = await PursuerFixture.spawn(self, hunt_arena)
	check_boss_sheet(pursuer, "gravebound_pursuer")
	for character in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var player_arena: Node = await new_arena(character)
		var hero: Node3D = player_arena.player
		var definition := Catalog.get_definition(character)
		# WEAPON LOOKS (updated expectation): every character now shows its
		# shipped animated weapon look; the code-built meshes stay hidden.
		var look_view := hero.get("weapon_look_view") as AnimatedSprite3D
		var look_shown := look_view != null and look_view.is_visible_in_tree() \
			and look_view.sprite_frames == (preload("res://scripts/presentation/actors/scythe_art.gd").DEFAULT \
				if character == REAPER else definition.appearance.weapon_look.sprite_frames)
		var body := hero.get("body_mesh") as MeshInstance3D
		var material := hero.get("body_material") as StandardMaterial3D
		var scene_sprite := hero.get_node("AnimatedSprite3D") as AnimatedSprite3D
		var weapon_node := hero.get("weapon_mesh") as Node3D
		if character == GUNSLINGER:
			var box := weapon_node.get_node_or_null(^"Box") as Node3D
			check(hero.get("visual_binding") != null and hero.get("body_sprite") == null and not scene_sprite.visible
				and not body.visible and material.albedo_color == definition.body_color and box != null
				and not box.is_visible_in_tree() and weapon_node.visible and look_shown,
				"Gunslinger: motion sheet default (scene sprite off); the code-built box stays hidden and the animated pistol look is shown")
			check(not definition.uses_scene_sprite and not definition.uses_sprite_art() and scene_sprite.sprite_frames != null
				and scene_sprite.sprite_frames.has_animation(&"walk_right"),
				"Gunslinger: uses_scene_sprite is off by default; the preview frames stay on the scene sprite")
		else:
			var binding: Object = hero.get("visual_binding")
			var model := binding.get("model") as Node3D if binding != null else null
			var holder := binding.get("root") as Node3D if binding != null else null
			check(binding != null and bool(binding.call(&"is_bound")) and model != null and is_instance_valid(model)
				and holder != null and holder.is_visible_in_tree() and not has_descendant_of(holder, "CollisionObject3D")
				and not body.visible and not scene_sprite.visible and hero.get("body_sprite") == null
				and weapon_node.visible and look_shown and not definition.hide_weapon_with_sprite,
				"%s: the visual_scene replaces capsule and scene sprite; the animated weapon look stays visible" % definition.id)
			await frames(2)
			check(weapon_on_hand(hero) and is_equal_approx((hero.get("weapon_pivot") as Node3D).position.y, 0.95)
				and is_equal_approx(material.albedo_color.r, definition.body_color.r),
				"%s: the weapon follows the hand; the swing pivot stays at the actor-space 0.95 m" % definition.id)
	# LEGACY ART: the preview directional sprite, by a scoped opt-in set before
	# the Player's _ready (restored right after).
	use_property(Catalog.get_definition(GUNSLINGER).appearance, &"visual_scene", null)
	use_property(Catalog.get_definition(GUNSLINGER), &"uses_scene_sprite", true)
	var legacy_arena: Node = await new_arena(GUNSLINGER)
	var legacy: Node3D = legacy_arena.player
	var legacy_sprite := legacy.get("body_sprite") as AnimatedSprite3D
	var legacy_box := (legacy.get("weapon_mesh") as Node3D).get_node_or_null(^"Box") as Node3D
	var legacy_view := legacy.get("weapon_look_view") as AnimatedSprite3D
	check(legacy.get("visual_binding") == null and legacy_sprite != null and legacy_sprite.visible
		and not (legacy.get("body_mesh") as Node3D).visible and legacy_box != null and not legacy_box.is_visible_in_tree()
		and legacy_view != null and legacy_view.is_visible_in_tree(),
		"Gunslinger opt-in: directional scene sprite; the code-built box stays hidden and the animated pistol look is shown")
	restore_all()


# ----------------------------------------------------------------- swap --

func _test_swap() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var index := 0
	for id: String in REGULAR:
		use_look(enemy_def(id), model_look())
		var angle := TAU * float(index) / float(REGULAR.size())
		index += 1
		var enemy := spawn(arena, id, Vector3(cos(angle), 0.0, sin(angle)) * 6.0)
		await physics(2)
		var binding := binding_of(enemy)
		var definition := enemy_def(id)
		check(binding != null and bool(binding.call(&"is_bound")) and not (enemy.get("mesh") as Node3D).visible
			and enemy.get("visual_root") == binding.get("root"), "%s: the model replaces the built-in body" % id)
		var body_shape := shape_of(enemy, "CollisionShape3D")
		var contact := shape_of(enemy, "ContactArea/CollisionShape3D")
		check(is_equal_approx(body_shape.radius, definition.radius) and is_equal_approx(body_shape.height, definition.height)
			and is_equal_approx(contact.radius, definition.radius + 0.05), "%s: collision and contact capsules unchanged" % id)
		var member: Variant = ROOT_MEMBERS.get(id, "visual_root")
		check(enemy.get(String(member)) == binding.get("root") and not has_descendant_of(binding.get("root") as Node, "CollisionObject3D"),
			"%s: the variant's own body root drives the custom visual" % id)
	use_look(enemy_def("walker"), load(SPRITE_LOOK) as ActorAppearance)
	var sprite_walker := spawn(arena, "walker", Vector3(0.0, 0.0, 8.0))
	await physics(2)
	var sprite_binding := binding_of(sprite_walker)
	var animated: AnimatedSprite3D = null
	if sprite_binding != null:
		animated = sprite_binding.get("animated_sprite") as AnimatedSprite3D
	check(animated != null and animated.is_visible_in_tree() and animated.sprite_frames == load(FRAMES),
		"a SpriteFrames-only Walker shows the frames on the stored AnimatedSprite3D template")
	for boss_path: String in [ABOMINATION_BOSS, SAINT_BOSS]:
		var boss_definition := (load(boss_path) as BossDefinition).enemy
		use_look(boss_definition, model_look())
		var boss_arena: Node = await new_arena(GUNSLINGER)
		var boss := await spawn_boss(boss_arena, boss_path, (boss_arena.player as Node3D).global_position + Vector3(6.0, 0.0, 0.0))
		var binding := binding_of(boss)
		check(binding != null and boss.get("body_root") == binding.get("root")
			and is_equal_approx(float(boss.get("_body_height")), boss_definition.height),
			"%s: the custom visual is the boss body root (rise height kept)" % boss_path.get_file().get_basename())
	use_look(enemy_def("gravebound_pursuer"), model_look())
	var hunt_arena: Node = await new_arena(GUNSLINGER)
	var pursuer: Node3D = await PursuerFixture.spawn(self, hunt_arena)
	check(pursuer != null and binding_of(pursuer) != null and pursuer.get("body_root") == binding_of(pursuer).get("root"),
		"Gravebound Pursuer: the custom visual is its body root")
	restore_all()
	var gunslinger := Catalog.get_definition(GUNSLINGER)
	use_look(gunslinger, model_look())
	var model_arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = model_arena.player
	var scene_sprite := hero.get_node("AnimatedSprite3D") as AnimatedSprite3D
	check(hero.get("visual_binding") != null and not scene_sprite.visible and not (hero.get("body_mesh") as Node3D).visible
		and hero.get("body_sprite") == null, "Gunslinger: a model replaces the scene sprite and capsule")
	check((hero.get("weapon_mesh") as Node3D).visible and is_equal_approx((hero.get("weapon_pivot") as Node3D).position.y, 0.95),
		"a 3D model keeps the code-built weapon on the unchanged swing pivot")
	var frames_look := ActorAppearance.new()
	frames_look.sprite_frames = load(FRAMES) as SpriteFrames
	use_look(gunslinger, frames_look)
	var frames_arena: Node = await new_arena(GUNSLINGER)
	var frames_hero: Node3D = frames_arena.player
	var player_sprite := frames_hero.get("body_sprite") as AnimatedSprite3D
	check(player_sprite != null and player_sprite.sprite_frames == load(FRAMES) and frames_hero.get("visual_binding") == null,
		"a SpriteFrames swap uses the player scene's directional AnimatedSprite3D")
	restore_all()
	var reaper := Catalog.get_definition(REAPER)
	var weapon_look := ActorAppearance.new()
	weapon_look.weapon_scene = load(MODEL_SCENE) as PackedScene
	use_look(reaper, weapon_look)
	var reaper_arena: Node = await new_arena(REAPER)
	var reaper_hero: Node3D = reaper_arena.player
	var weapon := reaper_hero.get("weapon_appearance") as Node3D
	var scythe := (reaper_hero.get("weapon_mesh") as Node3D).get_node_or_null("Scythe") as Node3D
	# Updated expectation: the code-built MESHES are hidden while Scythe/Head
	# stays a visible node (the Titan overlay parent and fallback path).
	var hidden_meshes := scythe != null
	for path: String in ["Shaft", "Head/Collar", "Head/Blade"]:
		var part := scythe.get_node_or_null(path) as Node3D if scythe != null else null
		hidden_meshes = hidden_meshes and part != null and not part.is_visible_in_tree()
	var head := scythe.get_node_or_null("Head") as Node3D if scythe != null else null
	check(weapon != null and weapon.get_parent() == reaper_hero.get("weapon_mesh") and weapon.is_visible_in_tree()
		and hidden_meshes and head != null and head.is_visible_in_tree() and reaper_hero.get("weapon_look_view") == null,
		"a weapon appearance replaces the code-built scythe meshes on the swing node (head path kept visible, no look)")


# ------------------------------------------------------------ rejection --

func _test_rejection() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var reference := spawn(arena, "walker", Vector3(-4.0, 0.0, 0.0))
	use_look(enemy_def("walker"), scene_look(physics_scene()))
	var walker := spawn(arena, "walker", Vector3(4.0, 0.0, 0.0))
	await physics(2)
	var walker_problems: PackedStringArray = walker.get("appearance_problems") as PackedStringArray
	check(binding_of(walker) == null and joined(walker_problems).contains("StaticBody3D"),
		"an imported collision body is rejected with its reason")
	check((walker.get("mesh") as Node3D).visible and walker.get("visual_root") == walker.get("mesh"),
		"the rejected look keeps the built-in capsule")
	check(walker.find_children("*", "StaticBody3D", true, false).is_empty(), "no imported body entered the actor")
	check(walker.collision_layer == reference.collision_layer and walker.collision_mask == reference.collision_mask,
		"collision bits equal a default Walker's")
	restore_all()
	use_look(Catalog.get_definition(GUNSLINGER), scene_look(physics_scene()))
	var player_arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = player_arena.player
	var hero_problems: PackedStringArray = hero.get("appearance_problems") as PackedStringArray
	check(hero.get("visual_binding") == null and (hero.get("body_mesh") as Node3D).visible and hero.get("body_sprite") == null
		and not (hero.get_node("AnimatedSprite3D") as AnimatedSprite3D).visible and hero.find_children("*", "StaticBody3D", true, false).is_empty()
		and joined(hero_problems).contains("StaticBody3D"), "the player keeps its default capsule and reports why")
	# LEGACY ART: the same rejection with the scoped sprite opt-in (set before
	# the Player's _ready; restored by restore_all / end_section).
	use_property(Catalog.get_definition(GUNSLINGER), &"uses_scene_sprite", true)
	var legacy_arena: Node = await new_arena(GUNSLINGER)
	var legacy: Node3D = legacy_arena.player
	var legacy_sprite := legacy.get("body_sprite") as AnimatedSprite3D
	check(legacy.get("visual_binding") == null and legacy_sprite != null and legacy_sprite.visible
		and joined(legacy.get("appearance_problems") as PackedStringArray).contains("StaticBody3D"),
		"opt-in: the player keeps its sprite and reports why")
	restore_all()


# ------------------------------------------------------------ fallbacks --

func _test_fallbacks() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var look := scene_look(bare_scene())
	look.fallback_overhead_height = 2.5
	use_look(enemy_def("walker"), look)
	var walker := spawn(arena, "walker", Vector3(5.0, 0.0, 0.0), {}, false)
	await physics(1)
	var binding := binding_of(walker)
	check(binding != null and (binding.get("missing_anchors") as PackedStringArray).size() == 3,
		"a bare model reports all three missing anchors")
	var expected := walker.global_position + Vector3.UP * 2.5
	check((walker.call(&"get_visual_anchor_position", &"overhead") as Vector3).is_equal_approx(expected),
		"a missing anchor uses the actor-space fallback height")
	await physics(30)
	check(is_instance_valid(walker) and (binding.get("root") as Node3D).is_visible_in_tree() and binding.call(&"current_animation") == &"",
		"30 live steps without any animation: no crash, never invisible")
	var renamed := model_look().duplicate() as ActorAppearance
	for property in ["idle_animation", "move_animation", "windup_animation", "attack_animation", "hit_animation", "death_animation"]:
		renamed.set(property, &"absent")
	use_look(enemy_def("runner"), renamed)
	var runner := spawn(arena, "runner", Vector3(-5.0, 0.0, 0.0), {}, false)
	await physics(30)
	var runner_binding := binding_of(runner)
	check(runner_binding != null and (runner_binding.get("missing_animations") as PackedStringArray).size() == 5,
		"every missing animation name is reported once")
	runner.call(&"take_hit", 10.0)
	await physics(5)
	check(is_instance_valid(runner) and float(runner.get("health")) < float(runner.get("max_health")),
		"a hit without a hit animation still lands and flashes safely")


# ---------------------------------------------------------------- status --

func _test_status() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	use_look(enemy_def("tank"), model_look())
	var tank := spawn(arena, "tank", Vector3(5.0, 0.0, 0.0))
	await physics(2)
	var binding := binding_of(tank)
	var body := (binding.get("model") as Node).get_node("Model/Body") as MeshInstance3D
	var shared := (body.mesh as CapsuleMesh).material as StandardMaterial3D
	var albedo := shared.albedo_color
	tank.call(&"take_hit", 10.0)
	check(bool(binding.call(&"overlay_attached")) and body.material_overlay != null, "a hit flash shows on the custom model")
	await physics(20)
	check(not bool(binding.call(&"overlay_attached")) and body.material_overlay == null, "the flash fades back to no glow")
	tank.set("is_elite", true)
	tank.call(&"refresh_base_emission")
	var overlay := binding.call(&"overlay_material") as StandardMaterial3D
	check(bool(binding.call(&"overlay_attached")) and overlay.albedo_color.r > overlay.albedo_color.b,
		"the elite glow is mirrored (gold)")
	tank.set("is_elite", false)
	tank.call(&"refresh_base_emission")
	tank.call(&"take_hit", 10.0)
	paused = true
	await frames(20)
	check(bool(binding.call(&"overlay_attached")), "pause freezes the flash (node-bound tween)")
	paused = false
	await physics(20)
	check(not bool(binding.call(&"overlay_attached")), "after the pause the flash ends normally")
	tank.call(&"flash_bleed_transfer")
	check(bool(binding.call(&"overlay_attached")) and overlay.albedo_color.r > overlay.albedo_color.g,
		"the bleed pulse is mirrored (red)")
	check(shared.albedo_color == albedo and body.material_override == null, "the shared model material is never written")


# ---------------------------------------------------------------- parity --

func _test_parity() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var plain := spawn(arena, "walker", Vector3(-5.0, 0.0, 0.0))
	use_look(enemy_def("walker"), model_look())
	var custom := spawn(arena, "walker", Vector3(5.0, 0.0, 0.0))
	await physics(2)
	check(binding_of(custom) != null and binding_of(plain) == null, "one default and one custom Walker")
	check(is_equal_approx(float(plain.call(&"get_body_radius")), float(custom.call(&"get_body_radius")))
		and is_equal_approx(float(plain.call(&"charge_contact_radius")), float(custom.call(&"charge_contact_radius"))),
		"body and contact radii are identical")
	check(is_equal_approx(float(plain.call(&"melee_strike_height")), float(custom.call(&"melee_strike_height"))),
		"the melee strike height (attack origin) is identical")
	check(plain.collision_layer == custom.collision_layer and plain.collision_mask == custom.collision_mask,
		"collision bits are identical")
	for index in range(3):
		plain.call(&"take_hit", 25.0)
		custom.call(&"take_hit", 25.0)
	check(is_equal_approx(float(plain.get("health")), float(custom.get("health"))) and float(custom.get("health")) > 0.0,
		"identical hits deal identical damage")
	restore_all()
	use_look(Catalog.get_definition(GUNSLINGER), model_look())
	var model_arena: Node = await new_arena(GUNSLINGER)
	var target := spawn(model_arena, "walker", Vector3(4.0, 0.0, 0.0))
	await physics(2)
	var died := await shoot_dead(model_arena, target)
	var context: Object = target.call(&"get_death_context") if is_instance_valid(target) else null
	var hit: Object = context.call(&"get_killing_hit") if context != null else null
	check(died and hit != null and int(context.get("cause")) == DamageSource.PROJECTILE and hit.get("weapon_key") == &"pistol",
		"a custom-visual Gunslinger's real bullet kills with the real pistol provenance")
	check(is_equal_approx((model_arena.player.get("weapon_pivot") as Node3D).position.y, 0.95),
		"the weapon pivot (swing origin) stays at the actor-space height")


# ----------------------------------------------------------------- poses --

func _test_poses() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	for id: String in ["jackal", "carrion_vulture", "burrowing_scorpion"]:
		use_look(enemy_def(id), model_look())
	var jackal := spawn(arena, "jackal", Vector3(5.0, 0.0, 0.0))
	var vulture := spawn(arena, "carrion_vulture", Vector3(-5.0, 0.0, 0.0))
	var scorpion := spawn(arena, "burrowing_scorpion", Vector3(0.0, 0.0, 6.0))
	await physics(2)
	jackal.call(&"_face", Vector3(1.0, 0.0, 0.0))
	check(is_equal_approx((binding_of(jackal).get("root") as Node3D).rotation.y, atan2(-1.0, 0.0)),
		"Jackal: its facing turns the custom visual")
	var bird := binding_of(vulture)
	vulture.set("state", constant(vulture, "VultureState", "DIVE"))
	vulture.call(&"_update_visuals")
	check(bird.call(&"current_action") == &"attack", "Vulture DIVE: attack animation")
	vulture.set("state", constant(vulture, "VultureState", "WARNING"))
	vulture.call(&"_update_visuals")
	check(bird.call(&"current_action") == &"windup" and (bird.get("root") as Node3D).position.y > 0.5,
		"Vulture WARNING: windup while lifted to its flight height")
	var shadow := vulture.get("_shadow") as Node3D
	check(shadow != null and shadow.get_parent() == vulture and shadow.position.y < 0.2,
		"Vulture: the grounded height shadow is rebuilt under the real root, not the lifted visual")
	var bug := binding_of(scorpion)
	scorpion.set("state", constant(scorpion, "ScorpionState", "TUNNEL"))
	scorpion.call(&"_update_visuals", 0.0)
	check(bug.call(&"current_action") == &"special" and not (bug.get("root") as Node3D).visible
		and (bug.get("root") as Node3D).position.y < 0.0, "Scorpion TUNNEL: buried, hidden, special")
	scorpion.set("state", constant(scorpion, "ScorpionState", "STRIKE"))
	scorpion.call(&"_update_visuals", 0.0)
	check(bug.call(&"current_action") == &"attack" and (bug.get("root") as Node3D).visible, "Scorpion STRIKE: attack, visible")
	for boss_path: String in [ABOMINATION_BOSS, SAINT_BOSS]:
		var definition := load(boss_path) as BossDefinition
		use_look(definition.enemy, model_look())
		var boss_arena: Node = await new_arena(GUNSLINGER)
		var boss := await spawn_boss(boss_arena, boss_path, (boss_arena.player as Node3D).global_position + Vector3(6.0, 0.0, 0.0))
		var visual := binding_of(boss).get("root") as Node3D
		var poses_ok := true
		for pattern: BossAttackPattern in definition.patterns:
			boss.set("active_pattern", pattern)
			boss.call(&"_update_windup_visual", 0.8)
			poses_ok = poses_ok and absf(visual.rotation.x) > 0.01
			boss.call(&"_update_attack_pose")
			boss.call(&"_reset_pose")
		check(poses_ok and definition.patterns.size() > 0, "%s: every attack pattern leans the custom visual"
			% boss_path.get_file().get_basename())
		boss.call(&"_update_rise_visual", 0.0)
		check(visual.position.y < -1.0, "%s: emergence sinks the custom visual" % boss_path.get_file().get_basename())
		check(boss.call(&"_boss_action_for", constant(boss, "BossState", "WINDUP")) == &"windup"
			and boss.call(&"_boss_action_for", constant(boss, "BossState", "ATTACK")) == &"attack"
			and boss.call(&"_boss_action_for", constant(boss, "BossState", "BURROW")) == &"special",
			"%s: state -> animation mapping" % boss_path.get_file().get_basename())
	use_look(enemy_def("gravebound_pursuer"), model_look())
	var hunt_arena: Node = await new_arena(GUNSLINGER)
	var pursuer: Node3D = await PursuerFixture.spawn(self, hunt_arena)
	var hunter_visual: Node3D = null
	if pursuer != null and binding_of(pursuer) != null:
		hunter_visual = binding_of(pursuer).get("root") as Node3D
	var kinds := 0
	var leaned := true
	var boss_definition: BossDefinition = pursuer.get("boss") if pursuer != null else null
	for pattern: BossAttackPattern in (boss_definition.patterns if boss_definition != null else []):
		pursuer.set("active_pattern", pattern)
		pursuer.call(&"_update_windup_visual", 0.8)
		leaned = leaned and absf(hunter_visual.rotation.x) > 0.01
		pursuer.call(&"_update_attack_pose")
		pursuer.call(&"_reset_pose")
		kinds += 1
	check(kinds >= 3 and leaned, "Gravebound Pursuer: every own attack kind poses the custom visual without blade pivots")
	check(hunter_visual != null and is_zero_approx(hunter_visual.rotation.x), "the reset pose straightens it again")


# ----------------------------------------------------------------- death --

func _test_death() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var fx := fx_of(arena)
	var plain := spawn(arena, "walker", Vector3(4.0, 0.0, 0.0))
	await physics(2)
	await shoot_dead(arena, plain)
	var records := fx.call(&"records") as Array
	check(int(plain.get("weapon_death_profile")) == Profiles.PISTOL and int((records.back() as Dictionary)["art"]) == Profiles.ART_BUILT_IN
		and bool(plain.get("weapon_death_hides_body")), "default Walker: built-in pieces, body hidden (unchanged)")
	use_look(enemy_def("walker"), model_look())
	var custom := spawn(arena, "walker", Vector3(-4.0, 0.0, 0.0))
	await physics(2)
	var custom_root := binding_of(custom).get("root") as Node3D
	var custom_id := custom.get_instance_id()
	await shoot_dead(arena, custom)
	records = fx.call(&"records") as Array
	check(int(custom.get("weapon_death_profile")) == Profiles.PISTOL and int((records.back() as Dictionary)["art"]) == Profiles.ART_BLOOD_ONLY,
		"custom Walker: the pistol death is drawn as blood only")
	check(not bool(custom.get("weapon_death_hides_body")) and custom_root.visible
		and binding_of(custom).call(&"current_animation") == &"death", "the custom body keeps its regular death pose")
	await physics(12)
	check(instance_from_id(custom_id) == null and int(fx.call(&"live_count")) >= 1,
		"the actor is freed on the existing schedule; the effect lives on")
	var regular := model_look().duplicate() as ActorAppearance
	regular.death_art = ActorAppearance.DeathArt.REGULAR_POSE
	use_look(enemy_def("walker"), regular)
	var admitted_before := int(fx.get("admitted"))
	var posed := spawn(arena, "walker", Vector3(0.0, 0.0, 4.0))
	await physics(2)
	await shoot_dead(arena, posed)
	check(int(fx.get("admitted")) == admitted_before and int(posed.get("weapon_death_profile")) == Profiles.NONE,
		"REGULAR_POSE: no weapon pieces at all")
	use_look(enemy_def("walker"), model_look())
	var frozen := spawn(arena, "walker", Vector3(0.0, 0.0, -4.0))
	await physics(2)
	await shoot_dead(arena, frozen)
	var victim := int(((fx.call(&"records") as Array).back() as Dictionary)["victim_id"])
	restore_all()
	var same := true
	for entry: Dictionary in fx.call(&"records") as Array:
		if int(entry["victim_id"]) == victim:
			same = same and int(entry["art"]) == Profiles.ART_BLOOD_ONLY
	check(same, "the running effect keeps the look captured at the lethal hit after the resource changed back")
	# Authored sheet: registered at spawn (one sheet node), drawn after death.
	var image := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.3, 0.7, 0.4, 1.0))
	var art := ActorDeathArt.new()
	art.atlas = ImageTexture.create_from_image(image)
	art.body_regions = [Rect2i(0, 0, 16, 32)]
	var authored := model_look().duplicate() as ActorAppearance
	authored.death_art = ActorAppearance.DeathArt.AUTHORED
	authored.authored_death_art = art
	use_look(enemy_def("walker"), authored)
	var sheet_walker := spawn(arena, "walker", Vector3(4.0, 0.0, 4.0))
	await physics(2)
	check(int(fx.call(&"sheet_count")) == 1 and fx.get_child_count() == 2, "the authored sheet is registered at spawn")
	var hidden_seen := [false]
	var revived := [0]
	var sheet_root := binding_of(sheet_walker).get("root") as Node3D
	var listener := func() -> void:
		hidden_seen[0] = true
		revived[0] = int(fx.call(&"live_count"))
		fx.call(&"clear")
	sheet_root.visibility_changed.connect(listener)
	var admitted_mid := int(fx.get("admitted"))
	await shoot_dead(arena, sheet_walker)
	var admitted_art := int((fx.get("admitted_by_art") as Dictionary).get(Profiles.ART_AUTHORED, 0))
	check(int(fx.get("admitted")) == admitted_mid + 1 and admitted_art == 1, "the authored death was admitted as AUTHORED")
	check(hidden_seen[0] and int(revived[0]) >= 1, "the body hid only AFTER the admission (the record was already live)")
	await physics(10)
	check(int(fx.call(&"live_count")) == 0 and int(fx.get("admitted")) == admitted_mid + 1,
		"the clear inside visibility_changed removed it for good (no revival)")
	check(fx.get_child_count() == 2, "no node was created per death")
	if is_instance_valid(sheet_root) and sheet_root.visibility_changed.is_connected(listener):
		sheet_root.visibility_changed.disconnect(listener)


# --------------------------------------------------------------- bounded --

func _test_bounded() -> void:
	use_look(enemy_def("walker"), model_look())
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	var children := fx.get_child_count()
	var bodies: Array[Node3D] = []
	var rings := [[1.4, 9], [2.2, 15], [2.9, 16]]
	for ring: Array in rings:
		for slot in range(int(ring[1])):
			var angle := TAU * float(slot) / float(int(ring[1]))
			var body := spawn(arena, "walker", Vector3(cos(angle), 0.0, sin(angle)) * float(ring[0]))
			if body != null:
				bodies.append(body)
	var admitted_before := int(fx.get("admitted"))
	for quarter in range(4):
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, float(quarter) * PI * 0.5))
	var dead := 0
	for body in bodies:
		if not is_instance_valid(body) or bool(body.get("is_dead")):
			dead += 1
	check(bodies.size() == 40 and dead == 40 and int(fx.get("admitted")) == admitted_before + 40,
		"40 custom-visual Walkers die in one frame, each admitted once")
	var blood_only := true
	for entry: Dictionary in fx.call(&"records") as Array:
		blood_only = blood_only and int(entry["art"]) == Profiles.ART_BLOOD_ONLY
	check(blood_only and int(fx.call(&"live_count")) <= Profiles.MAX_RECORDS
		and int(fx.call(&"reserved_pieces")) <= Profiles.MAX_PIECES, "blood-only records within 32 / 256")
	check(fx.get_child_count() == children, "no node per death")
	await physics(12)
	var freed := true
	for body in bodies:
		freed = freed and not is_instance_valid(body)
	check(freed, "every actor was freed on the existing schedule")


# ---------------------------------------------------------------- warmup --

func check_boss_sheet(actor: Node, id: String) -> void:
	var binding := binding_of(actor)
	var model := binding.get("model") as Node3D if binding != null else null
	check(model != null and actor.get("body_root") == binding.get("root") and actor.get("_sheet") == model
		and model.scene_file_path == "res://scenes/actors/visuals/%s_motion.tscn" % id
		and model.get_node("Body").is_visible_in_tree(), "%s binds its directional body" % id)


func _test_warmup() -> void:
	var definition := load(ABOMINATION_BOSS) as BossDefinition
	var shell: Node = definition.enemy.scene.instantiate()
	shell.set(&"definition", definition.enemy)
	check(bool(shell.call(&"build_presentation_preview")) and not shell.is_inside_tree(),
		"the default boss preview builds out of the tree (no _ready)")
	var body := shell.get_node_or_null("ActorVisual") as Node3D
	check(body != null and body.visible and body.find_children("*", "Sprite3D", true, false).size() == 1,
		"the default boss preview exposes one sprite")
	shell.free()
	use_look(definition.enemy, model_look())
	var custom: Node = definition.enemy.scene.instantiate()
	custom.set(&"definition", definition.enemy)
	check(bool(custom.call(&"build_presentation_preview")), "a custom boss look previews out of the tree")
	var visual := custom.get_node_or_null("ActorVisual") as Node3D
	check(visual != null and visual.visible and custom.get("body_root") == visual
		and not visual.find_children("*", "MeshInstance3D", true, false).is_empty(), "the custom boss visual has visible geometry")
	var staging := Node3D.new()
	(load(WARMUP_PATH) as Script).call(&"_transfer_visuals", custom, staging)
	check(staging.get_node_or_null("ActorVisual") != null and staging.find_children("*", "CollisionShape3D", true, false).is_empty(),
		"the warm-up transfer moves the custom visual, never a collision shape")
	custom.free()
	staging.free()
	use_look(definition.enemy, load(SPRITE_LOOK) as ActorAppearance)
	var sprite_shell: Node = definition.enemy.scene.instantiate()
	sprite_shell.set(&"definition", definition.enemy)
	sprite_shell.call(&"build_presentation_preview")
	check(not sprite_shell.find_children("*", "AnimatedSprite3D", true, false).is_empty(),
		"a sprite boss look previews its AnimatedSprite3D")
	sprite_shell.free()
