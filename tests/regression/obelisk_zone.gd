extends SceneTree

# ---------------------------------------------------------------------------
# OBELISK ZONE (Timed Survival patch): the Cursed Obelisk circle grows from
# 3 m to 4.5 m (ONE authoritative TimedEventSchedule.obelisk_radius) and, while
# the circle is shown and the player stands inside it, enemies OUTSIDE it
# pursue at exactly 70 % (scripts/timed/obelisk_zone_field.gd). Headless,
# all four persistence leases; the real input/locale/audio/progress files are
# compared by SHA-256 before and after.
#
#   model        schedule default/sanitize (4.5 m, 6 m bound, unchanged hold,
#                guardians, refills, distance and start), the exact 0.7 factor,
#                horizontal boundary-inclusive contains_flat (diagonal, height)
#   field        inactive/active, player and enemy just inside / on the
#                boundary / just outside, height ignored, 1000 repeated queries
#                never compound, several enemies independently, every
#                non-PLAYING flow state (pause, every choice, travel,
#                SECURED, RESULT), deactivate/reactivate counters, dispose,
#                a freed player
#   sandbox      REAL enemies (real floor, real player, real physics or single
#                manual steps at a fixed 1/60 s): exact horizontal boundaries,
#                several walkers at once for many steps, enemy crossing into
#                the circle, player leaving/entering, pause freezes bodies and
#                the first resumed step reads the CURRENT state; elite, data
#                cap (9 -> 6 m/s), Runner/Tank/Bloated; the Scarab weave shape;
#                Jackal APPROACH slowed vs. orbit/telegraph clock/charge
#                unchanged (field-less twin); Vulture APPROACH flight slowed vs.
#                orbit/warning/dive unchanged (twin); Scorpion SURFACE;
#                knockback and body shove added unchanged (decay too); terrain
#                steering detours a real cactus at the slowed speed and is never
#                faster; Dune Abomination and Thirsting Saint exempt
#   source       the field owns no node/timer/Area3D/scan/RNG; movement_speed
#                is written exactly by the clamped Enemy configure step and the
#                ONE authorized clamped Cistern-role startup speed in
#                Scarab._ready (Cistern Scarab role), nowhere else; bosses never call
#                pursuit_speed
#   scarab role  a real role-bound Scarab under the real field: the
#                authored 7.2 m/s over outside / inside / disabled cycles, 7.2
#                x 0.7 only while the zone is eligible, never written by the
#                slow; a default unbound Scarab stays 6.5
#   arena        composition (one field per Timed run, bound to every spawn,
#                none in Endless, cap 240), active EXACTLY while the marker
#                shows, ring/disc/clearance probe = 4.5 m, marker on the ground,
#                a real cactus 0.1 m inside the circle blocks placement and
#                0.2 m outside does not; real walkers inside/outside, player
#                leaving/entering, pause menu and upgrade choice grant nothing
#                and the first resumed step is correct, no RNG draw and no new
#                node; area context change and a far teleport; hold inclusion
#                at 4.4 m (beyond the old 3 m), leaving resets, boundary
#                agreement between hold and zone, 11.9 s is not enough, the
#                zone closes in the completion frame (no invisible protection),
#                unslowed guardians, exactly ONE chest; a defeat, the finale
#                (boss exempt even under an active field) and Restart
#                (old field disposed, fresh inert field) leave nothing behind
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/obelisk_zone.gd
# Prints "OBELISK ZONE checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const CACTUS_SCENE := "res://scenes/environment/cactus.tscn"
const STANDARD_SCHEDULE := "res://data/run/standard_timed_events.tres"
const BODY := preload("res://scripts/physics/body_contacts.gd")
# No autoload reference: safe to preload (see enemy_obstacle_avoidance.gd).
const TerrainBudget := preload("res://scripts/enemies/terrain_steering_budget.gd")
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const SAINT := "res://data/enemies/thirsting_saint.tres"
const FIELD_SOURCE := "res://scripts/timed/obelisk_zone_field.gd"
# Narrowed movement_speed write contract (see _test_source_architecture).
const ENEMY_SOURCE := "res://scripts/enemies/enemy.gd"
const SCARAB_SOURCE := "res://scripts/enemies/scarab_enemy.gd"
const FLANK_HEADING_SOURCE := "res://scripts/enemies/ai/flank_heading.gd"
# Both writes clamp to the variant's _max_pursuit_speed() hook: Enemy returns
# MAX_PURSUIT_SPEED (the 9 -> 6 m/s Walker cap below), the Scarab its own
# FlankRole.HARD_MAX_SPEED (7.2 m/s, checked in _test_source_architecture).
const CONFIGURE_WRITE := "movement_speed = clampf(definition.movement_speed, 0.0, _max_pursuit_speed())"
const ROLE_STARTUP_WRITE := "movement_speed = clampf(float(flank_role.get(&\"approach_speed\")), 0.0, _max_pursuit_speed())"
# Any assignment / compound assignment (never ==) or a reflective set().
const SPEED_WRITE_PATTERN := "(?<![A-Za-z0-9_])movement_speed\\s*[-+*/]?=(?!=)|set\\(\\s*&?\"movement_speed\""
# 167 base checks + 2 (the write contract is checked as 3 writes) + 18 (Scarab
# role runtime) + 1 (the pursuit cap hook): a run that silently skips checks
# fails.
const MIN_CHECKS := 188
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const OBELISK := &"cursed_obelisk"
const RADIUS := 4.5
const SLOW := 0.7
const DT := 1.0 / 60.0
const EPS := 0.001

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true
# Sandbox state (see new_sandbox).
var sandbox: Node3D
var hero: CharacterBody3D
var budget: TerrainBudget
var sandbox_flow: RunFlow
var field: ObeliskZoneField


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func ticks(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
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
	gi.reset_settings()
	gl.set_locale_now("en")
	_test_schedule_and_rule_model()
	_test_field_lifetime()
	_test_source_architecture()
	await _test_sandbox_rule()
	await _test_sandbox_composition()
	await _test_sandbox_scarab_role()
	await _test_sandbox_jackal_and_scorpion()
	await _test_sandbox_vulture()
	await _test_sandbox_impulses()
	await _test_sandbox_steering()
	await _test_sandbox_bosses()
	await _test_arena_composition_and_endless()
	await _test_arena_placement_and_ring()
	await _test_arena_movement_and_menus()
	await _test_arena_hold_completion_and_reward()
	await _test_arena_result()
	await _test_arena_finale()
	await _test_arena_restart()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	if checks < MIN_CHECKS:
		failures += 1
		print("FAIL: INCOMPLETE run (%d < %d checks)" % [checks, MIN_CHECKS])
	print("OBELISK ZONE checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func planar_speed(enemy: Node) -> float:
	var motion: Vector3 = enemy.get("velocity")
	return Vector2(motion.x, motion.z).length()


func manual_speed(enemy: Node) -> float:
	# ONE real physics step of this enemy (its own _physics_process: behavior,
	# terrain steer, shove/knockback, move_and_slide) with a fixed 1/60 s.
	# Callers await physics_frame first, so move_and_slide uses the physics
	# delta too.
	enemy.call("_physics_process", DT)
	return planar_speed(enemy)


func enum_value(node: Node, enum_name: String, key: String) -> int:
	var script: Script = node.get_script()
	while script != null:
		var constants: Dictionary = script.get_script_constant_map()
		if constants.has(enum_name):
			return int((constants[enum_name] as Dictionary)[key])
		script = script.get_base_script()
	return -1


func script_constant(node: Node, constant: String) -> Variant:
	var script: Script = node.get_script()
	while script != null:
		var constants: Dictionary = script.get_script_constant_map()
		if constants.has(constant):
			return constants[constant]
		script = script.get_base_script()
	return null


func code_only(path: String) -> String:
	# Executable code of a script: every comment (whole-line or trailing) is
	# dropped, so header documentation never satisfies or fails a token scan.
	var lines := PackedStringArray()
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var cut := line.find("#")
		lines.append(line if cut < 0 else line.substr(0, cut))
	return "\n".join(lines)


func enemy_scripts(folder: String) -> PackedStringArray:
	# Every .gd under folder, subfolders included (sorted, deterministic).
	var result := PackedStringArray()
	for file_name in DirAccess.get_files_at(folder):
		if file_name.ends_with(".gd"):
			result.append(folder.path_join(file_name))
	for sub in DirAccess.get_directories_at(folder):
		result.append_array(enemy_scripts(folder.path_join(sub)))
	return result


func movement_speed_writes(path: String) -> Array[Dictionary]:
	# Every executable line of path that WRITES movement_speed, with its
	# enclosing function signature and the previous code line (its guard).
	var pattern := RegEx.create_from_string(SPEED_WRITE_PATTERN)
	var result: Array[Dictionary] = []
	var function_line := ""
	var previous := ""
	for line in code_only(path).split("\n"):
		var text := line.strip_edges()
		if text.is_empty():
			continue
		if line.begins_with("func ") or line.begins_with("static func "):
			function_line = text
		if pattern.search(text) != null:
			result.append({"line": text, "function": function_line, "guard": previous})
		previous = text
	return result


# ------------------------------------------------------------------ sandbox --

func new_sandbox() -> void:
	# A flat floor, the real player at the origin and a test-owned field
	# (centre = origin, 4.5 m) in a PLAYING RunFlow. Real physics runs.
	paused = false
	session.selected_character = 0
	session.selected_mode = MODE_SURVIVAL
	var scene := Node3D.new()
	scene.name = "ObeliskZoneSandbox"
	scene.add_child(_static_box(Vector3(0.0, -0.2, 0.0), Vector3(240.0, 0.4, 240.0)))
	var actor := (load(PLAYER_SCENE) as PackedScene).instantiate() as CharacterBody3D
	scene.add_child(actor)
	change_scene_to_node(scene)
	await frames(3)
	sandbox = scene
	hero = actor
	hero.global_position = Vector3.ZERO
	hero.velocity = Vector3.ZERO
	budget = TerrainBudget.new()
	sandbox_flow = RunFlow.new()
	field = ObeliskZoneField.new(sandbox_flow, hero, RADIUS)
	field.set_active(true, Vector3.ZERO)
	await physics(3)


func _static_box(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = BODY.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = center
	return body


func add_cactus(parent: Node3D, collider_center: Vector3) -> StaticBody3D:
	# The REAL cactus scene, placed so its collider (offset inside the scene)
	# stands at collider_center (x/z).
	var cactus := (load(CACTUS_SCENE) as PackedScene).instantiate() as StaticBody3D
	var shape_node := cactus.get_node("CollisionShape3D") as CollisionShape3D
	cactus.position = Vector3(collider_center.x - shape_node.position.x, collider_center.y,
		collider_center.z - shape_node.position.z)
	parent.add_child(cactus)
	return cactus


func add_enemy(path: String, at: Vector3, zoned: bool = true, elite: bool = false) -> CharacterBody3D:
	return add_enemy_definition(load(path) as EnemyDefinition, at, zoned, elite)


func add_enemy_definition(definition: EnemyDefinition, at: Vector3, zoned: bool = true, elite: bool = false,
		flank_context: RefCounted = null) -> CharacterBody3D:
	# The SpawnDirector instancing contract (definition, player, modifiers,
	# budgets and the field BEFORE add_child); protected so distance cleanup
	# never removes a test actor; off screen so no attack starts by itself.
	# Cistern Scarab role: a non-null flank_context is the Cistern spawn context, applied
	# exactly like CisternChallenge's "setup" hook (configure_cistern_role,
	# BEFORE add_child); every existing caller passes none.
	var scene: PackedScene = definition.scene
	if scene == null:
		scene = load(ENEMY_SCENE)
	var enemy := scene.instantiate() as CharacterBody3D
	enemy.set("definition", definition)
	enemy.set("player", hero)
	enemy.set("is_event_protected", true)
	enemy.call("configure_spawn", 1.0, elite, -1, 4242 + sandbox.get_child_count())
	if "screen_check_override" in enemy:
		enemy.set("screen_check_override", 0)
	enemy.call("bind_terrain_budget", budget)
	if zoned:
		enemy.call("bind_pursuit_field", field)
	if flank_context != null:
		enemy.set_meta(&"fix09_role_bound", bool(enemy.call("configure_cistern_role", flank_context)))
	enemy.position = sandbox.to_local(at)
	sandbox.add_child(enemy)
	return enemy


func remove_enemy(enemy: Node) -> void:
	# Out of the space at once (remove_child), freed at the end of the frame.
	if is_instance_valid(enemy) and enemy.get_parent() != null:
		enemy.get_parent().remove_child(enemy)
		enemy.queue_free()


# -------------------------------------------------------------------- arena --

func new_arena(character: int = 0, mode: int = MODE_SURVIVAL) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func steps(arena: Node, seconds: float, step: float = 0.1) -> void:
	# Real PLAYING frames (Arena.advance_frame) with the tree paused by the
	# caller, so bodies stay where they are and results are deterministic.
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func phase(arena: Node, id: StringName) -> int:
	return int(arena.timed_events.model.phase_of(id))


func start_obelisk(arena: Node) -> bool:
	# The real 2:30 start and bounded placement (paused tree).
	arena.elapsed_time = 149.95
	arena.advance_frame(0.1)
	for frame in range(20):
		if arena.timed_events.obelisk_center is Vector3:
			return true
		arena.advance_frame(0.05)
	return arena.timed_events.obelisk_center is Vector3


func place_player(arena: Node, offset: Vector3) -> void:
	var center: Vector3 = arena.timed_events.obelisk_center
	arena.player.global_position = Vector3(center.x + offset.x, arena.player.global_position.y, center.z + offset.z)


func scenery_clear(anchor: Node3D, point: Vector3, radius: float) -> bool:
	# One cylinder query on world layer 1 (cacti, walls) around `point`.
	var space := anchor.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = radius
	cylinder.height = 2.2
	query.shape = cylinder
	query.collision_mask = 1
	query.transform = Transform3D(Basis.IDENTITY, point + Vector3(0.0, 1.4, 0.0))
	return space.intersect_shape(query, 1).is_empty()


func clear_spot(arena: Node, center: Vector3, distance: float, start_angle: float) -> Vector3:
	# A point `distance` from the centre whose 1.2 m surroundings are free of
	# scenery, so a single movement step is never deflected by a random
	# desert cactus.
	var anchor: Node3D = arena.player
	var y := anchor.global_position.y
	for index in range(16):
		var angle := start_angle + TAU * float(index) / 16.0
		var point := Vector3(center.x + cos(angle) * distance, y, center.z + sin(angle) * distance)
		if scenery_clear(anchor, point, 1.2):
			return point
	return Vector3(center.x + distance, y, center.z)


func walker_at(arena: Node, point: Vector3) -> Node3D:
	var walker: Node3D = arena.director.spawn_definition(load(WALKER) as EnemyDefinition, {}, point)
	if walker != null:
		walker.set_physics_process(false)
	return walker


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func guardians(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for id: int in arena.timed_events.model.live_member_ids():
		var node := instance_from_id(id) as Node3D
		if node != null:
			result.append(node)
	return result


func resolve_modals(arena: Node) -> void:
	for attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(1)


func finale_boss(arena: Node) -> Node3D:
	# The REAL finale path (timer -> BossSchedule warning -> BossDirector).
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	steps(arena, 3.5, 0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		emerge(boss)
	return boss


# ------------------------------------------------------------------- models --

func _test_schedule_and_rule_model() -> void:
	var standard: TimedEventSchedule = load(STANDARD_SCHEDULE)
	check(is_equal_approx(standard.obelisk_radius, RADIUS) and is_equal_approx(standard.sanitized().obelisk_radius, RADIUS),
		"the shipped schedule's authoritative obelisk radius is 4.5 m")
	check(is_equal_approx(TimedEventSchedule.new().sanitized().obelisk_radius, RADIUS), "the script default is 4.5 m")
	var wild := standard.duplicate() as TimedEventSchedule
	wild.obelisk_radius = NAN
	check(is_equal_approx(wild.sanitized().obelisk_radius, RADIUS), "a non-finite radius falls back to 4.5 m")
	wild.obelisk_radius = 100.0
	check(is_equal_approx(wild.sanitized().obelisk_radius, 6.0), "the radius keeps its 6 m hard bound")
	var clean := standard.sanitized()
	check(is_equal_approx(clean.obelisk_hold_seconds, 12.0) and clean.elite_count() == 3 and clean.obelisk_replacements == 3
		and is_equal_approx(clean.obelisk_distance, 12.0) and is_equal_approx(clean.obelisk_seconds, 150.0)
		and is_equal_approx(clean.obelisk_health_multiplier, 2.0),
		"hold 12 s, 3 guardians, 3 refills, 12 m distance, 2:30 start and guardian health are unchanged")
	check(is_equal_approx(ObeliskZoneField.SLOW_FACTOR, SLOW), "the approved pursuit factor is exactly 0.7")
	var model := TimedEventModel.new(standard, 300.0)
	var completions := 0
	for frame in range(119):
		if model.advance_hold(true, 0.1):
			completions += 1
	check(completions == 0 and absf(model.hold_charge - 11.9) < 0.0001, "11.9 continuous seconds do not complete the hold")
	model.advance_hold(false, 0.1)
	check(is_zero_approx(model.hold_charge) and model.hold_resets == 1, "leaving resets the charge")
	for frame in range(121):
		if model.advance_hold(true, 0.1):
			completions += 1
	check(completions == 1 and model.hold_complete, "12 continuous seconds complete it exactly once")
	var center := Vector3(8.0, 0.0, -6.0)
	check(ObeliskZoneField.contains_flat(Vector3(12.5, 0.0, -6.0), center, RADIUS), "on the boundary (4.5 m) counts as inside")
	check(ObeliskZoneField.contains_flat(Vector3(12.49, 0.0, -6.0), center, RADIUS), "just inside counts as inside")
	check(not ObeliskZoneField.contains_flat(Vector3(12.51, 0.0, -6.0), center, RADIUS), "just outside counts as outside")
	check(ObeliskZoneField.contains_flat(Vector3(12.4, 80.0, -6.0), center, RADIUS)
		and ObeliskZoneField.contains_flat(Vector3(8.0, -40.0, -1.5), center, RADIUS), "height never matters (horizontal distance)")
	check(not ObeliskZoneField.contains_flat(Vector3(11.3, 0.0, -2.7), center, RADIUS),
		"the diagonal uses the true distance (3.3/3.3 = 4.67 m is outside)")


func _test_field_lifetime() -> void:
	var actor := Node3D.new()
	actor.name = "ObeliskZoneProbePlayer"
	root.add_child(actor)
	var flow := RunFlow.new()
	var zone := ObeliskZoneField.new(flow, actor, RADIUS)
	var center := Vector3(8.0, 0.0, -6.0)
	actor.global_position = Vector3(9.0, 0.0, -6.0)
	var outside := Vector3(8.0, 0.0, 6.0)
	var inside := Vector3(6.0, 0.0, -6.0)
	check(not zone.is_active() and zone.pursuit_factor_at(outside) == 1.0 and not zone.player_inside(),
		"an inactive field slows nothing")
	zone.set_active(true, center)
	check(zone.is_active() and zone.player_inside() and zone.pursuit_factor_at(outside) == ObeliskZoneField.SLOW_FACTOR
		and zone.pursuit_factor_at(inside) == 1.0, "active, player inside: an enemy outside 0.7, inside 1.0")
	check(zone.pursuit_factor_at(Vector3(8.0, 0.0, -1.5)) == 1.0
		and zone.pursuit_factor_at(Vector3(8.0, 0.0, -1.49)) == ObeliskZoneField.SLOW_FACTOR
		and zone.pursuit_factor_at(Vector3(8.0, 0.0, -1.51)) == 1.0,
		"an enemy on the boundary / just outside / just inside: 1.0 / 0.7 / 1.0")
	actor.global_position = Vector3(12.5, 0.0, -6.0)
	check(zone.player_inside() and zone.pursuit_factor_at(outside) == ObeliskZoneField.SLOW_FACTOR, "a player on the boundary is inside")
	actor.global_position = Vector3(12.51, 0.0, -6.0)
	check(not zone.player_inside() and zone.pursuit_factor_at(outside) == 1.0, "a player just outside: nobody is slowed")
	actor.global_position = Vector3(12.4, 25.0, -6.0)
	check(zone.player_inside() and zone.pursuit_factor_at(Vector3(20.0, -10.0, -6.0)) == ObeliskZoneField.SLOW_FACTOR,
		"the player's height is ignored")
	actor.global_position = Vector3(9.0, 0.0, -6.0)
	var exact := true
	for index in range(1000):
		if zone.pursuit_factor_at(outside) != ObeliskZoneField.SLOW_FACTOR or zone.pursuit_factor_at(inside) != 1.0:
			exact = false
	check(exact, "1000 repeated queries: always exactly 0.7 / 1.0 (nothing compounds)")
	var spots := [[Vector3(8.0, 0.0, 6.0), SLOW], [Vector3(3.0, 0.0, -6.0), SLOW], [Vector3(8.0, 0.0, -3.0), 1.0],
		[Vector3(14.0, 0.0, 0.0), SLOW], [Vector3(11.0, 0.0, -8.0), 1.0]]
	var independent := true
	for entry: Array in spots:
		if not is_equal_approx(zone.pursuit_factor_at(entry[0]), float(entry[1])):
			independent = false
	check(independent, "five enemies at once: each gets its own factor from its own position")
	var blocking := true
	for next_state: int in [RunFlow.State.PAUSED, RunFlow.State.UPGRADE, RunFlow.State.OASIS, RunFlow.State.AREA_TRAVEL,
			RunFlow.State.MUTATION, RunFlow.State.DISCOVERY, RunFlow.State.ENCOUNTER]:
		if not flow.request(next_state as RunFlow.State) or zone.is_active() or zone.pursuit_factor_at(outside) != 1.0:
			blocking = false
		if not flow.request(RunFlow.State.PLAYING) or zone.pursuit_factor_at(outside) != ObeliskZoneField.SLOW_FACTOR:
			blocking = false
	check(blocking, "pause, every choice and area travel grant nothing; PLAYING applies at once (no stale value)")
	zone.set_active(false)
	check(zone.pursuit_factor_at(outside) == 1.0 and zone.activations == 1 and zone.deactivations == 1,
		"deactivated: nothing is slowed")
	zone.set_active(true, center)
	zone.set_active(true, center)
	check(zone.activations == 2 and zone.pursuit_factor_at(outside) == ObeliskZoneField.SLOW_FACTOR, "re-activation is idempotent")
	check(flow.secure() and int(flow.state) == FLOW_SECURED and zone.pursuit_factor_at(outside) == 1.0,
		"SECURED (finale won) grants nothing")
	check(flow.request(RunFlow.State.RESULT) and zone.pursuit_factor_at(outside) == 1.0, "RESULT grants nothing")
	var other := ObeliskZoneField.new(RunFlow.new(), actor, RADIUS)
	other.set_active(true, center)
	other.dispose()
	other.set_active(true, center)
	check(other.is_disposed() and not other.is_active() and other.pursuit_factor_at(outside) == 1.0,
		"a disposed field never slows again, even if asked to activate")
	var orphan := ObeliskZoneField.new(RunFlow.new(), actor, RADIUS)
	orphan.set_active(true, center)
	check(orphan.pursuit_factor_at(outside) == ObeliskZoneField.SLOW_FACTOR, "the orphan check starts active")
	actor.free()
	check(not orphan.is_active() and orphan.pursuit_factor_at(outside) == 1.0 and not orphan.player_inside(),
		"a freed player: nothing is slowed and nothing errors")


func _test_source_architecture() -> void:
	var source := code_only(FIELD_SOURCE)
	for token: String in ["Area3D", "Timer", "Node.new", "add_child", "get_children", "get_nodes_in_group", "get_tree",
			"randf", "randi", "RandomNumberGenerator", "movement_speed", "velocity", "signal ", "connect("]:
		check(not source.contains(token), "the zone field never uses %s (no node, scan, RNG or body write)" % token)
	# NARROWED CONTRACT (supersedes "ONE write in all enemy scripts"):
	# exactly the clamped configure step in Enemy plus exactly the authorized
	# Cistern-role startup clamp in Scarab._ready; no other write anywhere
	# under res://scripts/enemies (subfolders included); the slow never writes.
	var by_file := {}
	var total := 0
	for path: String in enemy_scripts("res://scripts/enemies"):
		var found := movement_speed_writes(path)
		total += found.size()
		if not found.is_empty():
			by_file[path] = found
	var enemy_writes: Array = by_file.get(ENEMY_SOURCE, [])
	check(enemy_writes.size() == 1 and String(enemy_writes[0]["line"]) == CONFIGURE_WRITE
		and String(enemy_writes[0]["function"]).begins_with("func _configure_variant("),
		"Enemy writes movement_speed exactly ONCE: the clamped configure step in _configure_variant (%s)" % str(enemy_writes))
	var scarab_writes: Array = by_file.get(SCARAB_SOURCE, [])
	check(scarab_writes.size() == 1 and String(scarab_writes[0]["line"]) == ROLE_STARTUP_WRITE
		and String(scarab_writes[0]["function"]).begins_with("func _ready(")
		and String(scarab_writes[0]["guard"]) == "if is_cistern_flanker():",
		"Scarab writes movement_speed exactly ONCE: the authorized clamped Cistern-role startup speed in _ready, guarded by is_cistern_flanker() (%s)"
		% str(scarab_writes))
	var others := by_file.keys().filter(func(path: Variant) -> bool: return path != ENEMY_SOURCE and path != SCARAB_SOURCE)
	check(others.is_empty() and total == 2,
		"no other movement_speed write in any enemy script (%d writes in total, extra files %s); the slow never mutates it"
		% [total, str(others)])
	# The cap hook: Enemy answers MAX_PURSUIT_SPEED (6 m/s), ONLY the Scarab
	# overrides it (FlankRole.HARD_MAX_SPEED, 7.2 m/s); no other enemy script.
	var cap_overrides: Array = []
	for path: String in enemy_scripts("res://scripts/enemies"):
		if code_only(path).contains("func _max_pursuit_speed("):
			cap_overrides.append(path)
	# The returned expression right after the signature (comment lines are
	# already blank in code_only, so \s* spans them).
	var cap_body := RegEx.create_from_string("func _max_pursuit_speed\\(\\) -> float:\\s*return ([A-Za-z_.]+)\\s")
	var enemy_cap := cap_body.search(code_only(ENEMY_SOURCE))
	var scarab_cap := cap_body.search(code_only(SCARAB_SOURCE))
	check(cap_overrides.size() == 2 and cap_overrides.has(ENEMY_SOURCE) and cap_overrides.has(SCARAB_SOURCE)
		and enemy_cap != null and enemy_cap.get_string(1) == "MAX_PURSUIT_SPEED"
		and scarab_cap != null and scarab_cap.get_string(1) == "FlankRoleScript.HARD_MAX_SPEED"
		and is_equal_approx(float((load("res://scripts/definitions/flank_role.gd") as GDScript).get_script_constant_map()
			.get("HARD_MAX_SPEED", 0.0)), 7.2),
		"the pursuit cap hook: Enemy keeps MAX_PURSUIT_SPEED, ONLY the Scarab raises it to 7.2 m/s (%s)" % str(cap_overrides))
	for path: String in ["res://scripts/enemies/dune_abomination.gd", "res://scripts/enemies/thirsting_saint.gd"]:
		check(not code_only(path).contains("pursuit_speed("), "%s never reads the slowed pursuit speed" % path.get_file())
	var director_code := code_only("res://scripts/director/spawn_director.gd")
	check(director_code.contains("bind_pursuit_field(pursuit_field)"), "the director binds the one field at spawn")


# ------------------------------------------------------------------ sandbox --

func _test_sandbox_rule() -> void:
	await new_sandbox()
	# Exact horizontal boundaries: one walker at a time, ONE manual step.
	var cases := [[Vector3(4.4, 0.0, 0.0), 2.0, "just inside (4.4 m)"], [Vector3(4.5, 0.0, 0.0), 2.0, "on the boundary (4.5 m)"],
		[Vector3(4.6, 0.0, 0.0), 1.4, "just outside (4.6 m)"], [Vector3(0.0, 0.0, -4.5), 2.0, "on the boundary (-z)"],
		[Vector3(3.3, 0.0, 3.3), 1.4, "on the 4.67 m diagonal"],
		[Vector3(4.0, 3.0, 0.0), 2.0, "4 m away but 3 m up (5 m in 3D): still inside"]]
	for entry: Array in cases:
		var walker := add_enemy(WALKER, entry[0])
		walker.set_physics_process(false)
		await physics_frame
		var speed := manual_speed(walker)
		check(absf(speed - float(entry[1])) < EPS, "walker %s chases at %.3f m/s (expected %.1f)" % [entry[2], speed, float(entry[1])])
		check(is_equal_approx(float(walker.get("movement_speed")), 2.0), "walker %s keeps movement_speed 2.0" % entry[2])
		remove_enemy(walker)
	# Several walkers at once, many REAL physics steps.
	var outside_group: Array[CharacterBody3D] = []
	for index in range(3):
		var angle := 0.4 + TAU * float(index) / 3.0
		outside_group.append(add_enemy(WALKER, Vector3(cos(angle) * 11.0, 0.0, sin(angle) * 11.0)))
	var inside_group: Array[CharacterBody3D] = [add_enemy(WALKER, Vector3(3.0, 0.0, 1.6)), add_enemy(WALKER, Vector3(-2.2, 0.0, -2.6))]
	await physics(4)
	var worst := 0.0
	for frame in range(20):
		await physics_frame
		for walker in outside_group:
			worst = maxf(worst, absf(planar_speed(walker) - 1.4))
			if float(walker.call("pursuit_factor")) != ObeliskZoneField.SLOW_FACTOR:
				worst = 99.0
		for walker in inside_group:
			worst = maxf(worst, absf(planar_speed(walker) - 2.0))
	check(worst < EPS, "real physics, 20 steps: three walkers outside at 1.4, two inside at 2.0 (worst %.4f)" % worst)
	var untouched := true
	for walker in outside_group + inside_group:
		if not is_equal_approx(float(walker.get("movement_speed")), 2.0):
			untouched = false
	check(untouched, "movement_speed is never changed by the slow")
	for walker in inside_group:
		remove_enemy(walker)
	# The player leaves, then re-enters the circle.
	hero.global_position = Vector3(30.0, 0.0, 30.0)
	await physics(3)
	var left_ok := true
	for walker in outside_group:
		if absf(planar_speed(walker) - 2.0) > EPS:
			left_ok = false
	check(left_ok and not field.player_inside(), "player outside the circle: every enemy chases at full speed")
	hero.global_position = Vector3.ZERO
	await physics(3)
	var back_ok := true
	for walker in outside_group:
		if absf(planar_speed(walker) - 1.4) > EPS:
			back_ok = false
	check(back_ok and field.player_inside(), "player back inside: enemies outside are slowed again")
	for walker in outside_group:
		remove_enemy(walker)
	# An enemy crossing INTO the circle switches to full speed on the step
	# that starts inside (factor judged at the pre-step position).
	var crosser := add_enemy(WALKER, Vector3(0.0, 0.0, 5.2))
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var saw_slow := false
	var saw_full := false
	var crossing_ok := true
	for frame in range(ticks(1.2)):
		await physics_frame
		var motion: Vector3 = crosser.get("velocity")
		var before := crosser.global_position - Vector3(motion.x, 0.0, motion.z) * dt
		var distance := flat(before, Vector3.ZERO)
		var speed := planar_speed(crosser)
		if speed < 0.05:
			# Not stepped yet (first frame after add_child).
			continue
		if distance > RADIUS + 0.01:
			saw_slow = true
			crossing_ok = crossing_ok and absf(speed - 1.4) < EPS
		elif distance < RADIUS - 0.01 and distance > 1.5:
			saw_full = true
			crossing_ok = crossing_ok and absf(speed - 2.0) < EPS
	check(saw_slow and saw_full and crossing_ok, "an enemy entering the circle: 1.4 outside, 2.0 from the first step inside")
	# A body relocated OUT of the circle is slowed from its next step on.
	crosser.set_physics_process(false)
	crosser.global_position = Vector3(-9.0, 0.0, 0.0)
	await physics_frame
	check(absf(manual_speed(crosser) - 1.4) < EPS, "an enemy moved out of the circle is slowed on its next step")
	# Pause: frozen bodies do not move; the first resumed step reads the
	# CURRENT state (the player left while paused: full speed, no stale slow).
	crosser.set_physics_process(true)
	var frozen := crosser.global_position
	paused = true
	sandbox_flow.request(RunFlow.State.PAUSED)
	await physics(4)
	check(crosser.global_position.is_equal_approx(frozen) and not field.is_active(), "paused: no step, no slow")
	hero.global_position = Vector3(30.0, 0.0, -30.0)
	sandbox_flow.request(RunFlow.State.PLAYING)
	crosser.set_physics_process(false)
	await physics_frame
	check(absf(manual_speed(crosser) - 2.0) < EPS, "the first resumed step after the player left while paused is full speed")
	hero.global_position = Vector3.ZERO
	check(absf(manual_speed(crosser) - 1.4) < EPS, "and the next step after the player re-entered is slowed again")
	paused = false
	# Deactivated (circle closed): nobody is slowed; field-less enemies never.
	field.set_active(false)
	check(absf(manual_speed(crosser) - 2.0) < EPS, "a closed circle slows nothing")
	field.set_active(true, Vector3.ZERO)
	var plain := add_enemy(WALKER, Vector3(0.0, 0.0, -12.0), false)
	plain.set_physics_process(false)
	await physics_frame
	check(plain.get("pursuit_field") == null and absf(manual_speed(plain) - 2.0) < EPS,
		"an enemy without a field (Endless, hand-placed) is never slowed")


func _test_sandbox_composition() -> void:
	await new_sandbox()
	var fast := (load(WALKER) as EnemyDefinition).duplicate() as EnemyDefinition
	fast.movement_speed = 9.0
	var rows := [[add_enemy(TANK, Vector3(0.0, 0.0, 12.0), true, true), 1.2, "elite Tank"],
		[add_enemy(RUNNER, Vector3(12.0, 0.0, 0.0)), 3.5, "Runner"],
		[add_enemy(BLOATED, Vector3(-12.0, 0.0, 0.0)), 1.0, "Bloated"],
		[add_enemy_definition(fast, Vector3(0.0, 0.0, -12.0)), 6.0, "9 m/s data (capped at 6)"]]
	for row: Array in rows:
		(row[0] as Node).set_physics_process(false)
	await physics_frame
	for row: Array in rows:
		var enemy: Node = row[0]
		var base := float(row[1])
		var speed := manual_speed(enemy)
		check(is_equal_approx(float(enemy.get("movement_speed")), base) and absf(speed - base * SLOW) < EPS,
			"%s outside: %.3f m/s = min(data, cap) x 0.7 (expected %.3f)" % [row[2], speed, base * SLOW])
	check(bool((rows[0][0] as Node).get("is_elite")), "the elite flag composes (elite pursuit is slowed by the same rule)")
	check(float(fast.movement_speed) == 9.0, "the shared definition copy is untouched")
	var capped: Node = rows[3][0]
	capped.global_position = Vector3(0.0, 0.0, -2.0)
	check(absf(manual_speed(capped) - 6.0) < EPS, "the capped chaser inside the circle keeps exactly the 6 m/s cap")
	# Scarab: the weave SHAPE is unchanged, only its speed is scaled.
	var scarab := add_enemy(SCARAB, Vector3(10.0, 0.0, 6.0))
	scarab.set_physics_process(false)
	var rate := float(script_constant(scarab, "WEAVE_RATE"))
	var strength := float(script_constant(scarab, "WEAVE_STRENGTH"))
	var scarab_speed := float(scarab.get("movement_speed"))
	var shape_ok := true
	await physics_frame
	for step in range(12):
		var to_hero := hero.global_position - scarab.global_position
		to_hero.y = 0.0
		manual_speed(scarab)
		var forward := to_hero.normalized()
		var side := Vector3(-forward.z, 0.0, forward.x)
		var expected := (forward + side * sin(float(scarab.get("weave_time")) * rate) * strength).normalized() * scarab_speed * SLOW
		var motion: Vector3 = scarab.get("velocity")
		if Vector2(motion.x - expected.x, motion.z - expected.z).length() > EPS:
			shape_ok = false
	check(shape_ok and is_equal_approx(scarab_speed, 6.5),
		"Scarab outside: the weave direction is unchanged and its speed is exactly 6.5 x 0.7")


func _test_sandbox_scarab_role() -> void:
	# Cistern Scarab role: the authorized Cistern-role startup speed (Scarab._ready) under the
	# REAL field. A role-bound Scarab (the shipped definition's FlankRole, a
	# real FlankHeading context, configure_cistern_role BEFORE add_child exactly
	# like the Cistern setup hook, the sandbox field bound) starts at its
	# authored 7.2 m/s; over three outside / inside / disabled-field cycles
	# (single manual steps at 1/60 s) it pursues at 7.2 x 0.7 ONLY while the
	# zone is really eligible (active, player inside, body outside) and at 7.2
	# otherwise, and its movement_speed stays 7.2 throughout (the slow never
	# writes it). A default unbound Scarab beside it stays at 6.5. These ten
	# steps (1/6 s) lie inside the staggered first FLANK BURST wait (>= 1.1 s),
	# so every measured step is unboosted (asserted through flank_burst_factor).
	await new_sandbox()
	var definition := load(SCARAB) as EnemyDefinition
	var role_source: Resource = definition.flank_role
	var authored := float(role_source.get(&"approach_speed")) if role_source != null else -1.0
	var base := float(definition.movement_speed)
	check(is_equal_approx(authored, 7.2) and is_equal_approx(base, 6.5),
		"Scarab data: authored Cistern-role approach 7.2 m/s, definition speed 6.5 m/s (got %.3f / %.3f)" % [authored, base])
	var flank_heading_script := load(FLANK_HEADING_SOURCE) as GDScript
	var context: RefCounted = flank_heading_script.new(role_source.call(&"sanitized") if role_source != null else null)
	var outside := Vector3(10.0, 0.0, 6.0)
	var plain_outside := Vector3(-10.0, 0.0, 6.0)
	var inside := Vector3(2.6, 0.0, 1.2)
	var bound := add_enemy_definition(definition, outside, true, false, context)
	var plain := add_enemy(SCARAB, plain_outside)
	bound.set_physics_process(false)
	plain.set_physics_process(false)
	await physics_frame
	check(bool(bound.get_meta(&"fix09_role_bound", false)) and bool(bound.call("is_cistern_flanker"))
		and bound.get("pursuit_field") == field and is_equal_approx(float(bound.get("movement_speed")), authored),
		"the Cistern-role Scarab (configure_cistern_role before add_child, real field bound) starts at its authored 7.2 m/s (got %.3f)"
		% float(bound.get("movement_speed")))
	check(not bool(plain.call("is_cistern_flanker")) and plain.get("pursuit_field") == field
		and is_equal_approx(float(plain.get("movement_speed")), base),
		"a default unbound Scarab (same field) keeps 6.5 m/s (got %.3f)" % float(plain.get("movement_speed")))
	for cycle in range(3):
		# OUTSIDE the circle, zone eligible: the role speed is slowed.
		bound.global_position = outside
		plain.global_position = plain_outside
		await physics_frame
		var slowed := manual_speed(bound)
		var plain_slowed := manual_speed(plain)
		check(field.is_active() and field.player_inside() and float(bound.call("pursuit_factor")) == ObeliskZoneField.SLOW_FACTOR
			and absf(float(bound.call("pursuit_speed")) - authored * SLOW) < EPS and absf(slowed - authored * SLOW) < EPS
			and is_equal_approx(float(bound.get("movement_speed")), authored) and float(bound.get("flank_burst_factor")) == 1.0,
			"role Scarab cycle %d OUTSIDE (zone eligible): %.3f m/s = 7.2 x 0.7 (no burst), movement_speed stays 7.2" % [cycle, slowed])
		check(absf(plain_slowed - base * SLOW) < EPS and is_equal_approx(float(plain.get("movement_speed")), base),
			"unbound Scarab cycle %d OUTSIDE: %.3f m/s = 6.5 x 0.7, movement_speed stays 6.5" % [cycle, plain_slowed])
		# INSIDE the circle: full role speed.
		bound.global_position = inside
		await physics_frame
		var full := manual_speed(bound)
		check(float(bound.call("pursuit_factor")) == 1.0 and absf(full - authored) < EPS
			and is_equal_approx(float(bound.get("movement_speed")), authored),
			"role Scarab cycle %d INSIDE: %.3f m/s = 7.2 (no slow), movement_speed stays 7.2" % [cycle, full])
		# Field DISABLED (circle closed), body outside again: full role speed.
		field.set_active(false)
		bound.global_position = outside
		await physics_frame
		var closed := manual_speed(bound)
		check(not field.is_active() and float(bound.call("pursuit_factor")) == 1.0 and absf(closed - authored) < EPS
			and is_equal_approx(float(bound.get("movement_speed")), authored),
			"role Scarab cycle %d field DISABLED: %.3f m/s = 7.2, movement_speed stays 7.2" % [cycle, closed])
		field.set_active(true, Vector3.ZERO)
	# The player outside the circle: the zone is not eligible either.
	bound.global_position = outside
	hero.global_position = Vector3(30.0, 0.0, -30.0)
	await physics_frame
	var away := manual_speed(bound)
	check(field.is_active() and not field.player_inside() and float(bound.call("pursuit_factor")) == 1.0
		and absf(away - authored) < EPS and is_equal_approx(float(bound.get("movement_speed")), authored),
		"role Scarab with the player OUTSIDE the circle: %.3f m/s = 7.2 (zone not eligible)" % away)
	hero.global_position = Vector3.ZERO
	check(is_equal_approx(float(definition.movement_speed), 6.5) and is_equal_approx(float(role_source.get(&"approach_speed")), 7.2)
		and is_equal_approx(float(bound.get("movement_speed")), authored) and is_equal_approx(float(plain.get("movement_speed")), base),
		"no base mutation: definition 6.5, authored role 7.2, role body 7.2, unbound body 6.5 after every cycle")
	# Teardown: both bodies out of the space, the field active again at the
	# sandbox centre and the player back on it.
	remove_enemy(bound)
	remove_enemy(plain)
	await physics_frame
	var removed := (not is_instance_valid(bound) or bound.get_parent() == null) \
		and (not is_instance_valid(plain) or plain.get_parent() == null)
	check(removed and field.is_active() and field.player_inside() and flat(hero.global_position, Vector3.ZERO) < 0.05,
		"Scarab role teardown: both bodies removed, the field active again, the player restored at the centre")


func _test_sandbox_jackal_and_scorpion() -> void:
	await new_sandbox()
	var zoned := add_enemy(JACKAL, Vector3(0.0, 0.0, 12.0))
	var twin := add_enemy(JACKAL, Vector3(0.0, 0.0, -12.0), false)
	zoned.set_physics_process(false)
	twin.set_physics_process(false)
	await physics_frame
	var approach := enum_value(zoned, "JackalState", "APPROACH")
	var circle := enum_value(zoned, "JackalState", "CIRCLE")
	var charge := enum_value(zoned, "JackalState", "CHARGE")
	check(int(zoned.get("state")) == approach and absf(manual_speed(zoned) - 5.5 * SLOW) < EPS
		and absf(manual_speed(twin) - 5.5) < EPS, "Jackal APPROACH (ordinary chase): 3.85 outside vs 5.5 for its twin")
	var attack: ChargeAttack = zoned.get("attack")
	zoned.global_position = Vector3(0.0, 0.0, attack.circle_radius + 1.0)
	twin.global_position = Vector3(0.0, 0.0, -(attack.circle_radius + 1.0))
	zoned.call("_set_state", circle)
	twin.call("_set_state", circle)
	var orbit_a := manual_speed(zoned)
	var orbit_b := manual_speed(twin)
	check(int(zoned.get("state")) == circle and absf(orbit_a - attack.circle_speed) < EPS and absf(orbit_b - attack.circle_speed) < EPS,
		"Jackal CIRCLE keeps its authored orbit speed (%.2f / %.2f)" % [orbit_a, orbit_b])
	# Telegraph clock and committed charge: identical with and without field.
	zoned.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	twin.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	var steps_a := 0
	var steps_b := 0
	var still := true
	var clock_ok := true
	for step in range(240):
		var a_waiting := int(zoned.get("state")) != charge
		var b_waiting := int(twin.get("state")) != charge
		if not a_waiting and not b_waiting:
			break
		if a_waiting:
			steps_a += 1
			var speed_a := manual_speed(zoned)
			if int(zoned.get("state")) != charge and speed_a > EPS:
				still = false
		if b_waiting:
			steps_b += 1
			manual_speed(twin)
		if a_waiting and b_waiting and int(zoned.get("state")) != charge \
				and absf(float(zoned.get("state_time")) - float(twin.get("state_time"))) > 0.000001:
			clock_ok = false
	check(still and clock_ok and steps_a == steps_b and absf(float(steps_a) - attack.telegraph_seconds / DT) <= 1.0001,
		"Jackal TELEGRAPH: standing, same clock and length with the zone (%d vs %d steps)" % [steps_a, steps_b])
	var charge_a := planar_speed(zoned)
	var charge_b := planar_speed(twin)
	check(absf(charge_a - attack.charge_speed) < EPS and absf(charge_b - attack.charge_speed) < EPS,
		"Jackal CHARGE keeps its full committed speed (%.2f / %.2f)" % [charge_a, charge_b])
	var scorpion := add_enemy(SCORPION, Vector3(12.0, 0.0, 0.0))
	var scorpion_twin := add_enemy(SCORPION, Vector3(-12.0, 0.0, 0.0), false)
	scorpion.set_physics_process(false)
	scorpion_twin.set_physics_process(false)
	await physics_frame
	var surface := enum_value(scorpion, "ScorpionState", "SURFACE")
	var walk_a := manual_speed(scorpion)
	var walk_b := manual_speed(scorpion_twin)
	var walk := float(scorpion.get("movement_speed"))
	check(int(scorpion.get("state")) == surface and absf(walk_a - walk * SLOW) < EPS and absf(walk_b - walk) < EPS,
		"Scorpion SURFACE walking: %.2f outside vs %.2f twin" % [walk_a, walk_b])


func _test_sandbox_vulture() -> void:
	await new_sandbox()
	var zoned := add_enemy(VULTURE, Vector3(0.0, 0.0, 12.0))
	var twin := add_enemy(VULTURE, Vector3(0.0, 0.0, -12.0), false)
	zoned.set_physics_process(false)
	twin.set_physics_process(false)
	await physics_frame
	var approach := enum_value(zoned, "VultureState", "APPROACH")
	var circle := enum_value(zoned, "VultureState", "CIRCLE")
	var dive_state := enum_value(zoned, "VultureState", "DIVE")
	var strike := enum_value(zoned, "VultureState", "STRIKE")
	var flight := float(zoned.get("movement_speed"))
	check(int(zoned.get("state")) == approach and bool(zoned.call("is_airborne")) and absf(manual_speed(zoned) - flight * SLOW) < EPS
		and absf(manual_speed(twin) - flight) < EPS, "Vulture APPROACH flight (ordinary chase): slowed outside, twin at full speed")
	var dive: DiveAttack = zoned.get("dive")
	zoned.global_position = Vector3(0.0, 0.0, dive.orbit_radius + 1.0)
	twin.global_position = Vector3(0.0, 0.0, -(dive.orbit_radius + 1.0))
	zoned.call("_set_state", circle)
	twin.call("_set_state", circle)
	var orbit_a := manual_speed(zoned)
	var orbit_b := manual_speed(twin)
	check(absf(orbit_a - dive.orbit_speed) < EPS and absf(orbit_b - dive.orbit_speed) < EPS,
		"Vulture CIRCLE keeps its authored orbit speed (%.2f / %.2f)" % [orbit_a, orbit_b])
	zoned.global_position = Vector3(0.0, 0.0, 12.0)
	twin.global_position = Vector3(0.0, 0.0, -12.0)
	for bird: Node in [zoned, twin]:
		var offset := hero.global_position - (bird as Node3D).global_position
		bird.call("_start_warning", Vector3(offset.x, 0.0, offset.z))
	check(is_equal_approx(float(zoned.get("dive_seconds")), float(twin.get("dive_seconds"))), "both dives are equally long")
	var anim_before := float(zoned.get("_anim_clock"))
	var warn_a := 0
	var warn_b := 0
	for step in range(400):
		var a_waiting := int(zoned.get("state")) != dive_state and int(zoned.get("state")) != strike
		var b_waiting := int(twin.get("state")) != dive_state and int(twin.get("state")) != strike
		if a_waiting:
			warn_a += 1
			manual_speed(zoned)
		if b_waiting:
			warn_b += 1
			manual_speed(twin)
		if not a_waiting and not b_waiting:
			break
	check(warn_a == warn_b and warn_a > 1, "Vulture WARNING: identical telegraph length with the zone (%d vs %d)" % [warn_a, warn_b])
	check(absf(float(zoned.get("_anim_clock")) - anim_before - float(warn_a) * DT) < 0.0001, "animation clock advances at full rate")
	var dive_a := 0
	var dive_b := 0
	var lane_ok := true
	for step in range(400):
		var a_diving := int(zoned.get("state")) == dive_state
		var b_diving := int(twin.get("state")) == dive_state
		if a_diving:
			dive_a += 1
			manual_speed(zoned)
			var origin: Vector3 = zoned.get("dive_origin")
			var target: Vector3 = zoned.get("strike_center")
			var progress := clampf(float(zoned.get("state_time")) / float(zoned.get("dive_seconds")), 0.0, 1.0)
			if int(zoned.get("state")) == dive_state and flat(zoned.global_position, origin.lerp(target, progress)) > 0.0001:
				lane_ok = false
		if b_diving:
			dive_b += 1
			manual_speed(twin)
		if not a_diving and not b_diving:
			break
	check(dive_a == dive_b and dive_a > 1 and lane_ok and int(zoned.get("state")) == strike,
		"Vulture DIVE: committed lane at full rate, same length as the twin (%d vs %d steps)" % [dive_a, dive_b])


func _test_sandbox_impulses() -> void:
	await new_sandbox()
	var knocked := add_enemy(WALKER, Vector3(0.0, 0.0, 12.0))
	var shoved := add_enemy(WALKER, Vector3(0.0, 0.0, -12.0))
	knocked.set_physics_process(false)
	shoved.set_physics_process(false)
	await physics_frame
	var definition: EnemyDefinition = knocked.get("definition")
	var resistance := clampf(definition.knockback_resistance, 0.0, 0.95)
	knocked.call("apply_knockback", Vector3(1.0, 0.0, 0.0), 6.0)
	var knock: Vector3 = knocked.get("knockback_velocity")
	check(absf(knock.length() - 6.0 * (1.0 - resistance)) < EPS, "knockback strength is not slowed")
	var to_hero := hero.global_position - knocked.global_position
	to_hero.y = 0.0
	manual_speed(knocked)
	var expected := to_hero.normalized() * 2.0 * SLOW + knock
	var motion: Vector3 = knocked.get("velocity")
	check(Vector2(motion.x - expected.x, motion.z - expected.z).length() < EPS,
		"slowed chase + the UNCHANGED knockback impulse (%.3f, %.3f)" % [motion.x, motion.z])
	var decayed: Vector3 = knocked.get("knockback_velocity")
	check(absf(decayed.length() - (knock.length() - 18.0 * DT)) < EPS, "knockback decays at its own unchanged rate")
	var accepted := float(shoved.call("receive_body_shove", Vector3(2.0, 0.0, 0.0), null))
	var pending: Vector3 = shoved.get("body_shove_velocity")
	check(accepted > 0.0 and absf(pending.length() - accepted) < EPS, "a walking shove is accepted with its own bound")
	var to_hero_b := hero.global_position - shoved.global_position
	to_hero_b.y = 0.0
	manual_speed(shoved)
	var expected_b := to_hero_b.normalized() * 2.0 * SLOW + pending
	var motion_b: Vector3 = shoved.get("velocity")
	check(Vector2(motion_b.x - expected_b.x, motion_b.z - expected_b.z).length() < EPS,
		"slowed chase + the UNCHANGED body shove")
	check(is_equal_approx(float(knocked.get("movement_speed")), 2.0) and is_equal_approx(float(shoved.get("movement_speed")), 2.0),
		"impulses never touch movement_speed")


func _test_sandbox_steering() -> void:
	# A REAL cactus between a slowed walker and the player (real physics,
	# the run's probe budget): the detour starts, never exceeds the slowed
	# speed, gets past the cactus, and inside the circle the walker runs at 2.0.
	await new_sandbox()
	add_cactus(sandbox, Vector3(0.0, 0.0, 9.5))
	await physics(3)
	var walker := add_enemy(WALKER, Vector3(0.0, 0.0, 14.0))
	var detoured := false
	var passed := false
	var over := 0.0
	var reached_full := false
	var inside_ok := true
	for frame in range(ticks(16.0)):
		await physics_frame
		var at := walker.global_position
		var distance := flat(at, Vector3.ZERO)
		var speed := planar_speed(walker)
		if bool(walker.call("is_terrain_detouring")):
			detoured = true
		if distance > RADIUS + 0.1:
			# The slid velocity of the step (sliding along the cactus only
			# shortens it); a tiny solver margin is tolerated.
			over = maxf(over, speed - 1.4)
		if at.z < 8.0:
			passed = true
		if distance < RADIUS - 0.2 and distance > 2.2 and not bool(walker.call("is_terrain_detouring")):
			reached_full = true
			inside_ok = inside_ok and absf(speed - 2.0) < EPS
		if distance < 2.0:
			break
	check(detoured and budget.detours_started >= 1, "terrain steering starts a detour for the slowed walker")
	check(over <= 0.01, "never faster than the slowed chase while outside (excess %.4f m/s)" % over)
	check(passed, "the slowed walker gets around the real cactus")
	check(reached_full and inside_ok, "inside the circle it chases at full speed again")


func _test_sandbox_bosses() -> void:
	await new_sandbox()
	var control := add_enemy(WALKER, Vector3(14.0, 0.0, 0.0))
	for path: String in [ABOMINATION, SAINT]:
		var boss := add_enemy(path, Vector3(0.0, 0.0, 16.0 if path == ABOMINATION else -16.0))
		check(boss.get("pursuit_field") == field and bool(boss.call("_pursuit_field_exempt"))
			and float(boss.call("pursuit_factor")) == 1.0, "%s is exempt even outside an active circle" % path.get_file())
	check(float(control.call("pursuit_factor")) == ObeliskZoneField.SLOW_FACTOR, "(control: a walker there is slowed)")


# -------------------------------------------------------------------- arena --

func _test_arena_composition_and_endless() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	var timed: Node = arena.timed_events
	var zone: ObeliskZoneField = timed.zone
	check(zone != null and arena.director.pursuit_field == zone and is_equal_approx(zone.radius, RADIUS)
		and is_equal_approx(float(timed.model.schedule.obelisk_radius), RADIUS), "Timed: ONE run-owned 4.5 m field, bound to the director")
	check(not zone.is_active() and not bool(timed.is_zone_active()), "the field is inert before the obelisk")
	check(int(arena.director.max_enemies) == 240, "the live cap stays 240")
	paused = true
	var walker := walker_at(arena, arena.player.global_position + Vector3(0.0, 0.0, 15.0))
	check(walker != null and walker.get("pursuit_field") == zone, "every spawned enemy receives the run's field")
	arena.elapsed_time = 89.95
	var inert := true
	for frame in range(30):
		arena.advance_frame(0.1)
		if zone.is_active():
			inert = false
	check(inert and phase(arena, &"runner_ring") != TimedEventModel.Phase.PENDING, "the Runner ring never activates it")
	paused = false
	await to_title()
	var endless: Node = await new_arena(0, MODE_ENDLESS)
	check(endless.timed_events == null and endless.director.pursuit_field == null, "Endless composes no field")
	paused = true
	var feet: Vector3 = endless.player.global_position
	var plain := walker_at(endless, clear_spot(endless, feet, 15.0, 0.0))
	await physics_frame
	check(plain.get("pursuit_field") == null and float(plain.call("pursuit_factor")) == 1.0 and absf(manual_speed(plain) - 2.0) < EPS,
		"Endless: no field, ordinary 2.0 m/s chase")
	paused = false
	await to_title()


func _test_arena_placement_and_ring() -> void:
	var arena: Node = await new_arena(1)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var zone: ObeliskZoneField = timed.zone
	paused = true
	arena.elapsed_time = 149.95
	var invariant := true
	arena.advance_frame(0.1)
	for frame in range(20):
		if bool(timed._obelisk_marker.visible) != zone.is_active():
			invariant = false
		if timed.obelisk_center is Vector3:
			break
		arena.advance_frame(0.05)
	if not (timed.obelisk_center is Vector3):
		check(false, "the obelisk circle was placed")
		paused = false
		await to_title()
		return
	var center: Vector3 = timed.obelisk_center
	check(invariant and zone.is_active() and bool(timed._obelisk_marker.visible) and zone.center.is_equal_approx(center),
		"the field is active EXACTLY while the circle is shown, at its centre")
	var marker: Node3D = timed._obelisk_marker
	var torus := (marker.get_child(0) as MeshInstance3D).mesh as TorusMesh
	var disc := (timed._obelisk_disc as MeshInstance3D).mesh as CylinderMesh
	check(torus != null and is_equal_approx(torus.outer_radius, RADIUS) and disc != null and is_equal_approx(disc.top_radius, RADIUS)
		and is_equal_approx(disc.bottom_radius, RADIUS), "the visible ring and disc are 4.5 m")
	var probe := (timed._circle_probe as PhysicsShapeQueryParameters3D).shape as CylinderShape3D
	check(probe != null and is_equal_approx(probe.radius, RADIUS), "the placement clearance probe is a 4.5 m cylinder")
	var space: PhysicsDirectSpaceState3D = arena.player.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(center + Vector3(0.0, 2.5, 0.0), center - Vector3(0.0, 2.5, 0.0), 1)
	var hit := space.intersect_ray(ray)
	check(not hit.is_empty() and absf((hit["position"] as Vector3).y - marker.global_position.y) < 0.01
		and marker.global_position.is_equal_approx(center), "the marker stands on the ground at the circle centre")
	check(bool(timed.is_circle_clear(center, RADIUS)), "the whole 4.5 m disc is free of scenery")
	check(flat(center, arena.player.global_position) - RADIUS >= 2.5, "the player starts well outside the larger circle")
	check(arena.hud.get_timed_text().contains("Cursed Obelisk"), "the HUD objective is shown")
	# A real cactus reaching 0.1 m into the circle blocks it; 0.2 m outside not.
	var cactus := add_cactus(arena as Node3D, Vector3(center.x + RADIUS - 0.1 + 1.0, center.y, center.z))
	paused = false
	await physics(3)
	paused = true
	check(not bool(timed.is_circle_clear(center, RADIUS)), "a cactus 0.1 m inside the circle blocks placement")
	check(bool(timed._body_clear(center, RADIUS)), "(the former sphere probe would have accepted that circle)")
	cactus.position.x += 0.3
	paused = false
	await physics(3)
	paused = true
	check(bool(timed.is_circle_clear(center, RADIUS)), "a cactus 0.2 m outside the circle does not block it")
	cactus.queue_free()
	paused = false
	await to_title()


func _test_arena_movement_and_menus() -> void:
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var zone: ObeliskZoneField = timed.zone
	paused = true
	if not start_obelisk(arena):
		check(false, "the obelisk circle was placed (movement)")
		paused = false
		await to_title()
		return
	var center: Vector3 = timed.obelisk_center
	var y: float = arena.player.global_position.y
	place_player(arena, Vector3(1.0, 0.0, 0.5))
	arena.advance_frame(0.05)
	check(zone.is_active() and zone.player_inside() and bool(timed.obelisk_inside), "player inside the shown circle")
	var outside: Array[Node3D] = []
	for start: float in [0.0, 2.6, 4.2]:
		var walker := walker_at(arena, clear_spot(arena, center, 8.5 + start * 0.3, start))
		if walker != null:
			outside.append(walker)
	var inside: Array[Node3D] = []
	for offset: Vector3 in [Vector3(-2.6, 0.0, 1.0), Vector3(0.5, 0.0, -3.2)]:
		var walker := walker_at(arena, Vector3(center.x + offset.x, y, center.z + offset.z))
		if walker != null:
			inside.append(walker)
	check(outside.size() == 3 and inside.size() == 2, "five real arena walkers")
	var rng_state: int = timed.rng.state
	var director_before: Dictionary = arena.director.to_snapshot()
	var budget_before: Dictionary = arena.director.terrain_budget.snapshot()
	var enemy_children := outside[0].get_child_count()
	var controller_children: int = timed.get_child_count()
	await physics_frame
	var worst := 0.0
	for step in range(30):
		for walker in outside:
			worst = maxf(worst, absf(manual_speed(walker) - 1.4))
		for walker in inside:
			worst = maxf(worst, absf(manual_speed(walker) - 2.0))
	check(worst < EPS, "real arena, 30 steps: outside 1.4 m/s, inside 2.0 m/s (worst %.4f)" % worst)
	var unchanged := true
	for walker in outside + inside:
		if not is_equal_approx(float(walker.get("movement_speed")), 2.0):
			unchanged = false
	check(unchanged, "no walker's movement_speed changed")
	check(int(timed.rng.state) == rng_state and arena.director.to_snapshot() == director_before,
		"no RNG draw: the timeline and director streams are untouched by the slow")
	check(int(arena.director.terrain_budget.snapshot()["casts"]) == int(budget_before["casts"]),
		"open-ground pursuit spends no terrain probe")
	check(outside[0].get_child_count() == enemy_children and int(timed.get_child_count()) == controller_children,
		"no node was added to the enemies or the controller")
	# The player leaves and re-enters (no frame advance needed: live positions).
	place_player(arena, Vector3(0.0, 0.0, -6.5))
	var left := true
	for walker in outside:
		left = left and absf(manual_speed(walker) - 2.0) < EPS
	check(left and zone.is_active() and not zone.player_inside(), "player out: full speed at once")
	place_player(arena, Vector3(1.0, 0.0, 0.5))
	var back := true
	for walker in outside:
		back = back and absf(manual_speed(walker) - 1.4) < EPS
	check(back, "player in again: slowed at once")
	# Pause menu: nothing is granted, bodies do not move; resume is immediate.
	paused = false
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED and not zone.is_active(), "the pause menu grants no slow")
	var mover := outside[1]
	mover.set_physics_process(true)
	var frozen := mover.global_position
	await physics(4)
	check(mover.global_position.is_equal_approx(frozen), "paused: no movement step at all")
	mover.set_physics_process(false)
	# CHANGED CONTRACT (enemy melee): this used to expect a forced step behind
	# the pause menu to run the full 2.0 m/s chase ("unslowed"). The director's
	# Walkers are now BOUND melee actors, and a bound melee actor takes NO
	# voluntary step while the run is not PLAYING (docs/ARCHITECTURE.md "Enemy melee", NOT
	# LIVE). The old assertion is therefore split into the two invariants it
	# really guarded: the circle grants no slow (factor exactly 1.0), AND the
	# forced real _physics_process step of the bound Walker moves it at zero
	# voluntary speed (not 2.0 m/s and not 1.4 m/s).
	check(is_equal_approx(zone.pursuit_factor_at(outside[0].global_position), 1.0),
		"(behind the pause menu the circle's slow factor is exactly 1.0: no slow granted)")
	check(bool(outside[0].call("uses_melee_attacks")) and manual_speed(outside[0]) < EPS,
		"(a step forced behind the pause menu moves the bound melee Walker at zero voluntary speed)")
	place_player(arena, Vector3(0.0, 0.0, -6.5))
	arena.toggle_pause()
	paused = true
	await physics_frame
	check(int(arena.flow_state) == FLOW_PLAYING and absf(manual_speed(outside[2]) - 2.0) < EPS,
		"resume after the player left while paused: the first step is full speed (no stale slow)")
	place_player(arena, Vector3(1.0, 0.0, 0.5))
	check(absf(manual_speed(outside[2]) - 1.4) < EPS, "player back in: slowed on the next step")
	# A queued upgrade choice: nothing is granted; resuming applies at once.
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(int(arena.flow_state) == FLOW_UPGRADE and not zone.is_active(), "an upgrade choice grants no slow")
	# CHANGED CONTRACT (enemy melee): same split as behind the pause menu (the
	# upgrade choice is not PLAYING either): no slow factor, and the forced step
	# of the bound melee Walker has zero voluntary speed instead of 2.0 m/s.
	check(is_equal_approx(zone.pursuit_factor_at(outside[0].global_position), 1.0),
		"(behind the choice the circle's slow factor is exactly 1.0: no slow granted)")
	check(bool(outside[0].call("uses_melee_attacks")) and manual_speed(outside[0]) < EPS,
		"(a step forced behind the choice moves the bound melee Walker at zero voluntary speed)")
	await resolve_modals(arena)
	paused = true
	place_player(arena, Vector3(1.0, 0.0, 0.5))
	await physics_frame
	check(int(arena.flow_state) == FLOW_PLAYING and zone.is_active() and absf(manual_speed(outside[0]) - 1.4) < EPS,
		"after the choice the circle slows again from the first step")
	# Area ownership: Timed has no travel; an area context change neither
	# reopens nor extends anything, and a far teleport (as travel would do)
	# simply leaves the circle.
	check(not bool(arena.areas.is_travel_enabled()), "Timed Survival has no area travel")
	var activations := zone.activations
	timed.set_area_context(Rect2(center.x - 40.0, center.z - 40.0, 80.0, 80.0))
	arena.advance_frame(0.05)
	check(zone.activations == activations and zone.center.is_equal_approx(center), "an area context change does not move or reopen the circle")
	arena.player.global_position = Vector3(center.x + 60.0, y, center.z)
	check(not zone.player_inside() and absf(manual_speed(outside[0]) - 2.0) < EPS, "a far teleport: nothing is slowed")
	paused = false
	await to_title()


func _test_arena_hold_completion_and_reward() -> void:
	var arena: Node = await new_arena(1)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var zone: ObeliskZoneField = timed.zone
	paused = true
	if not start_obelisk(arena):
		check(false, "the obelisk circle was placed (hold)")
		paused = false
		await to_title()
		return
	var center: Vector3 = timed.obelisk_center
	place_player(arena, Vector3(4.4, 0.0, 0.0))
	arena.advance_frame(0.1)
	check(bool(timed.obelisk_inside) and absf(float(timed.model.hold_charge) - 0.1) < 0.0001,
		"4.4 m from the centre (outside the former 3 m circle) charges the hold")
	place_player(arena, Vector3(4.6, 0.0, 0.0))
	arena.advance_frame(0.1)
	check(not bool(timed.obelisk_inside) and is_zero_approx(float(timed.model.hold_charge)) and int(timed.model.hold_resets) == 1,
		"4.6 m is outside: leaving resets the charge")
	var agree := true
	for distance: float in [4.49, 4.5, 4.5000001, 4.51]:
		place_player(arena, Vector3(distance, 0.0, 0.0))
		arena.advance_frame(0.05)
		var at: Vector3 = arena.player.global_position
		if bool(timed.obelisk_inside) != zone.contains(at) or zone.player_inside() != bool(timed.obelisk_inside):
			agree = false
	check(agree, "near the boundary the hold and the zone always agree on inside/outside")
	place_player(arena, Vector3(6.0, 0.0, 0.0))
	arena.advance_frame(0.1)
	place_player(arena, Vector3(1.2, 0.0, 0.4))
	steps(arena, 11.9, 0.1)
	check(not bool(timed.model.hold_complete) and absf(float(timed.model.hold_charge) - 11.9) < 0.01 and zone.is_active(),
		"11.9 continuous seconds are not enough; the circle is still shown")
	var walker := walker_at(arena, clear_spot(arena, center, 9.0, 1.0))
	await physics_frame
	check(absf(manual_speed(walker) - 1.4) < EPS, "an outside walker is slowed until the hold completes")
	for frame in range(10):
		arena.advance_frame(0.05)
		if bool(timed.model.hold_complete):
			break
	check(bool(timed.model.hold_complete) and int(timed.model.cohort_state) == TimedEventModel.Cohort.SUMMONING,
		"12 continuous seconds summon the guardians")
	check(not bool(timed._obelisk_marker.visible) and not zone.is_active() and zone.deactivations == 1,
		"the zone closes in the very frame the circle closes")
	check(absf(manual_speed(walker) - 2.0) < EPS, "no invisible protection after completion (player still standing there)")
	for frame in range(6):
		arena.advance_frame(0.05)
	var cohort := guardians(arena)
	var guardians_ok := cohort.size() == 3
	for guardian in cohort:
		if not bool(guardian.get("is_elite")) or not bool(guardian.get("is_event_protected")) \
				or float(guardian.call("pursuit_factor")) != 1.0:
			guardians_ok = false
	check(guardians_ok, "three protected elite guardians, never slowed")
	for guardian in cohort:
		kill(guardian)
	check(int(timed.model.cohort_state) == TimedEventModel.Cohort.CLEARED and int(timed.model.kills_credited) == 3
		and int(arena.reward_chests.model.reserved_count) == 1, "genuine kills reserve exactly ONE chest")
	if not cohort.is_empty():
		arena.on_enemy_defeated(cohort[0])
	check(int(arena.reward_chests.model.reserved_count) == 1, "a replayed kill reserves nothing more")
	arena.advance_frame(0.05)
	check(phase(arena, OBELISK) == TimedEventModel.Phase.DONE and not zone.is_active() and zone.activations == 1,
		"the event ends; the circle was never reopened or extended")
	paused = false
	await to_title()


func _test_arena_result() -> void:
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var zone: ObeliskZoneField = timed.zone
	paused = true
	if start_obelisk(arena):
		place_player(arena, Vector3(1.0, 0.0, 0.0))
		arena.advance_frame(0.05)
		check(zone.is_active() and zone.player_inside(), "result: the circle is active before the defeat")
		arena.finish_run(false)
		check(int(arena.flow_state) == FLOW_RESULT and not zone.is_active() and not bool(zone.snapshot()["active"]),
			"a defeat closes the field at once")
	else:
		check(false, "the obelisk circle was placed (result)")
	paused = false
	await to_title()


func _test_arena_finale() -> void:
	var arena: Node = await new_arena(1)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var zone: ObeliskZoneField = timed.zone
	paused = true
	if not start_obelisk(arena):
		check(false, "the obelisk circle was placed (finale)")
		paused = false
		await to_title()
		return
	place_player(arena, Vector3(1.0, 0.0, 0.0))
	arena.advance_frame(0.05)
	check(zone.is_active(), "finale: the circle is active before 5:00")
	var boss := finale_boss(arena)
	check(phase(arena, OBELISK) == TimedEventModel.Phase.DONE and not zone.is_active() and not bool(timed._obelisk_marker.visible),
		"the finale sinks the circle and closes the field")
	if boss == null:
		check(false, "the finale boss spawned")
	else:
		check(boss.get("pursuit_field") == zone and bool(boss.call("_pursuit_field_exempt")) and float(boss.call("pursuit_factor")) == 1.0,
			"the finale boss is bound like every enemy but exempt")
		var probe := ObeliskZoneField.new(arena.flow, arena.player, RADIUS)
		probe.set_active(true, arena.player.global_position)
		boss.call("bind_pursuit_field", probe)
		var control := walker_at(arena, arena.player.global_position + Vector3(0.0, 0.0, 14.0))
		if control != null:
			control.call("bind_pursuit_field", probe)
		check(float(boss.call("pursuit_factor")) == 1.0 and control != null
			and float(control.call("pursuit_factor")) == ObeliskZoneField.SLOW_FACTOR,
			"even under an active field the boss is never slowed (control walker is)")
		boss.call("bind_pursuit_field", zone)
		probe.dispose()
	paused = false
	await to_title()


func _test_arena_restart() -> void:
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var old_zone: ObeliskZoneField = timed.zone
	paused = true
	if not start_obelisk(arena):
		check(false, "the obelisk circle was placed (restart)")
		paused = false
		await to_title()
		return
	place_player(arena, Vector3(1.0, 0.0, 0.0))
	arena.advance_frame(0.05)
	check(old_zone.is_active(), "restart: the circle is active")
	paused = false
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(old_zone.is_disposed() and not old_zone.is_active(), "Restart disposes the old field (teardown)")
	if fresh == null or fresh.get("timed_events") == null:
		check(false, "the restarted Timed arena exists")
	else:
		var fresh_zone: ObeliskZoneField = fresh.timed_events.zone
		check(fresh_zone != null and fresh_zone != old_zone and not fresh_zone.is_active()
			and fresh.director.pursuit_field == fresh_zone, "the new run has its own inert field")
	await to_title()
