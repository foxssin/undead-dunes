extends SceneTree

# ---------------------------------------------------------------------------
# ZOMBIE FLESH THROW GAMEPLAY (docs/ARCHITECTURE.md "Walker flesh throw"): the
# Walker flesh throw in REAL composed arenas (shipped arena scene, real
# director spawns bound through CombatController.track_enemy, the run's real
# "FleshProjectiles" pool and its real Bloated sibling, the ONE real infection
# judge, real physics, the real player capsule, real Scrap Guardian shields).
# Headless; import the project in the editor first.
#
#
# FIXTURE STAGING (explicit; everything else is production):
#   - the player is immune (1e6) and disarmed; spawning is off. An immunity /
#     cure / protection change is made only for the ONE step in which a real
#     ball is predicted to touch the capsule (hits_next_step: the ball's own
#     frozen lob point of the next step against the pool's own player_toi)
#   - the UNIT WALL is five real Tanks (radius 0.7, body_shove_resistance 1,
#     i.e. immovable) spawned by the director 1.42 m apart and given
#     movement_speed 0: solid, alive, crowd-blocking units that never chase.
#     The Walker behind them presses into the groove between two of them:
#     real move_and_slide contacts, real crowd rests
#   - flesh_screen_override = 1 (the documented test hook) replaces the
#     camera projection in a headless run, except in the gates section,
#     which also uses 0 (forced off screen) and -1 (the real camera path)
#   - a few cases edit the Walker's PRIVATE sanitized module copy
#     (infects / min_range); the shared resource is never written
#
#   jam          the shipped tuning end to end: separate 6 / 2 / 4 flesh pool
#                beside the untouched 12 / 2 / 6 poison pool, a real unit jam
#                (fresh slide contacts, real crowd rests bridged) -> ONE
#                warning (pooled charge / hint / marker on the FIXED ground
#                point, one cue, glow, the evidence consumed) -> windup 0.65 s
#                without voluntary motion -> ONE real ball to the FIXED point
#                (the player stepped aside: it lands on the ground, no judge)
#                -> 8 s cooldown while still jammed -> a second throw reaches
#                the ONE judge (immune: refused, consumed once)
#   judge        cures FIRST in the same Arena step (pouch full -> STORED ->
#                HIT_CURED), immunity and Ultimate protection consume the ball
#                once without a later delivery, an explicit infects = false
#                ball is refused before register_hit / cures, the enemy-melee contact
#                filter never drops the real ball, ONE judgement per flight (a
#                real hit_accepted listener clears the immunity and judges the
#                same ball again: refused, one cure used, no infection), no
#                XP / kill / hazard / enemy damage from any ball
#   negatives    free chase, a short contact (blockers moved away), blocker
#                death, a WALL, a POCKET, a real unit jam behind a wall (LOS
#                refused), pressing the PLAYER / melee phases, repeated
#                knockback, a far crowd rest without sampling, a target change
#   gates        age >= 2 s, continuous visibility >= 0.75 s (forced off
#                screen first), the real camera path far away, range (real
#                far geometry; min_range on the private copy)
#   arbitration  a running windup blocks every melee start (the player right
#                beside it), the fixed target survives that, melee resumes
#                after the throw; knockback DURING the windup: the warning
#                follows, the ball leaves the REAL post-knock body for the
#                FIXED point; melee and flesh never committed together
#   budget       four jammed Walkers: at most 2 warnings, flights + reserves
#                <= 6, real refusals, every Walker throws (no starvation), the
#                8 s cooldown per Walker, the deterministic retry stagger, a
#                Bloated beside them still warns and spits (separate budgets)
#   lifecycle    death in the windup, the SOURCE dying while its ball flies,
#                a queued body, travel in the windup and in flight, a travel
#                clear DURING THE FIRE (a charge hide listener inside the real
#                launch: nothing flies, no cue, one cancel), pause (no
#                clock, no catch-up), the secured finale (closed, no motion),
#                leaving the tree, RESULT, Restart, a hide listener inside a
#                real travel clear (admission refused, positive control) and a
#                nested close inside a hide listener
#   shield       a real Scrap Guardian shield blocks a real flesh lob (one
#                charge, no judge); a wall in front of the shield stops the
#                ball without spending a charge
#   load         240 real Walkers (real jams) for 6 s: bounded warnings /
#                flights / start rays / contact reads, constant pool, finite;
#                an explicit 300 stress and the shipped 240 cap restored
#   infected     (last, own arena) a real ball starts a real INFECTION
#
# Not covered here (honest): a Sand Step dash moves the capsule off the fixed
# lob, so the PROTECTED branch is proved with the Ultimate protection (the
# same judge line order); the vertical gate is proved by source and the core.
# Summary: "ZOMBIE FLESH THROW GAMEPLAY checks=N failures=M sections=K/10";
# exit 1 on any failure. All four persistence leases; in-memory profile
# stores; the real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/zombie_flesh_throw_gameplay.gd
# ---------------------------------------------------------------------------

const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const REAPER := 1
const P_READY := 0
const P_WINDUP := 1
const P_COOLDOWN := 2
const M_WINDUP := 1
const M_ACTIVE := 3
const M_RECOVERY := 4
const KIND_NONE := 0
const SVC_LIVE := 1
const SVC_CLOSED := 3
const WARN_CUE := &"walker_groan"
const FIRE_CUE := &"bloated_spit"
const WALL_DISTANCE := 3.4
const WALKER_DISTANCE := 4.7
const TANK_SPACING := 1.42
const BALL_RADIUS := 0.18
const SPAWN_AHEAD := 0.45 + 0.18 + 0.05
const SECTION_MINIMUMS := {"jam": 34, "judge": 24, "negatives": 30, "gates": 14, "arbitration": 13, "budget": 14,
	"lifecycle": 40, "shield": 10, "load": 14, "infected": 4}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _hit_results: Array[StringName] = []
# The player's spawn point of the current arena (reset_area puts it back).
var _home := Vector3.ZERO
# Test-owned static walls of the current case (freed by reset_area).
var _props: Array[Node] = []
# ARBITRATION INVARIANT (observe): steps on which one watched actor had a
# melee attack committed AND a flesh windup at the same time (must stay 0),
# and how many steps of each were seen (coverage).
var _overlap_steps := 0
var _melee_committed_steps := 0
var _flesh_windup_steps := 0
# REENTRY fixture (see _on_marker_hidden): the watched pooled part, what its
# first hide does, and what it observed.
var _rx_pool: Node = null
var _rx_part: Sprite3D = null
var _rx_applicant: Node3D = null
var _rx_holder: Node3D = null
var _rx_mode := ""
var _rx_fired := 0
var _rx_admitted := true
var _rx_holder_cancels := -1
# ONE JUDGEMENT PER FLIGHT fixture (see _on_reentrant_accept).
var _rj_combat: Node = null
var _rj_ball: Node3D = null
var _rj_state: RunState = null
var _rj_fired := 0
var _rj_nested_result := true
# CLEAR DURING THE FIRE fixture (see _on_fire_charge_hidden).
var _fx_combat: Node = null
var _fx_part: Sprite3D = null
var _fx_walker: Node3D = null
var _fx_armed := false
var _fx_fired := 0
var _fx_phase_seen := -1
var _fx_cancels_seen := -1


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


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
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	fresh_profile(false)
	begin_section("jam")
	await _test_jam()
	end_section()
	begin_section("judge")
	await _test_judge()
	end_section()
	begin_section("negatives")
	await _test_negatives()
	end_section()
	begin_section("gates")
	await _test_gates()
	end_section()
	begin_section("arbitration")
	await _test_arbitration()
	end_section()
	begin_section("budget")
	await _test_budget()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("shield")
	await _test_shield()
	end_section()
	fresh_profile(false)
	begin_section("load")
	await _test_load()
	end_section()
	begin_section("infected")
	await _test_infected()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("ZOMBIE FLESH THROW GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func step_seconds() -> float:
	return 1.0 / float(Engine.physics_ticks_per_second)


func fresh_profile(with_scrap: bool) -> bool:
	# A new in-memory lease. with_scrap: Scrap Guardians bought the GENUINE way
	# (Scattergunner SP: Walking Speed I + the passive) and equipped for the
	# Desert Reaper (slot 0).
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	if not with_scrap:
		return true
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 60 * 1800)
	return bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.passive.scrap_guardians").ok) \
		and bool(gp.equip_passive(&"desert_reaper", 0, ScrapRules.ID).ok)


func new_arena(seed_value: int) -> Node:
	paused = false
	_props.clear()
	session.selected_character = REAPER
	session.selected_mode = 0
	session.set_ultimate(REAPER, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", seed_value)
	arena.set("upgrade_seed", seed_value + 1)
	arena.set("area_seed", 83)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, seed_value + 2)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("combat") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	var combat: Node = arena.combat
	if not combat.hit_accepted.is_connected(_on_hit_accepted):
		combat.hit_accepted.connect(_on_hit_accepted)
	await physics(2)
	_home = (arena.player as Node3D).global_position
	return arena


func _on_hit_accepted(result: StringName, _source: Node3D) -> void:
	_hit_results.append(result)


func _on_reentrant_accept(_result: StringName, source: Node3D) -> void:
	# A REAL hit_accepted listener (runs synchronously inside the ONE judge,
	# after its feedback): clears the immunity and judges the SAME ball again
	# through the production entry. Fires once per arming.
	if _rj_combat == null or source != _rj_ball:
		return
	var combat := _rj_combat
	_rj_combat = null
	_rj_fired += 1
	_rj_state.immunity_remaining = 0.0
	_rj_nested_result = bool(combat.call("judge_flesh_hit", source))


func reset_area(arena: Node) -> void:
	# Removes every enemy (no death), every flying ball and warning (the
	# clear also runs the pools' travel clear), the case's walls; the player
	# back home, immune, unprotected and disarmed.
	arena.combat.clear_transient_actors(null)
	for prop in _props:
		if is_instance_valid(prop):
			prop.queue_free()
	_props.clear()
	var hero: Node3D = arena.player
	hero.global_position = _home
	hero.call("release_ultimate_protection", &"flesh_qa")
	arena.player.set("combat_enabled", false)
	arena.run_state.immunity_remaining = 1.0e6


func pool_of(arena: Node) -> Node:
	return arena.combat.get("flesh_hostile") as Node


func poison_of(arena: Node) -> Node:
	return arena.combat.get("hostile") as Node


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func flat_speed(body: Node3D) -> float:
	var value: Vector3 = body.get("velocity")
	return Vector2(value.x, value.z).length()


func side_of(direction: Vector3) -> Vector3:
	return Vector3(-direction.z, 0.0, direction.x)


func lane_clear(arena: Node, direction: Vector3, distance: float) -> bool:
	# No scenery in a 6 m wide lane (centre, +-1.5 m, +-3 m) at 0.9 m and 2.4 m
	# up to `distance` + 2 m from the player: room for a unit wall and a rig.
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	var side := side_of(direction)
	for height: float in [0.9, 2.4]:
		for offset: float in [0.0, 1.5, -1.5, 3.0, -3.0]:
			var start := hero.global_position + Vector3.UP * height + side * offset
			var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)
			if not space.intersect_ray(query).is_empty():
				return false
	return true


func rig_direction(arena: Node, distance: float, both_ways: bool = false, avoid: Array[Vector3] = []) -> Vector3:
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var taken := false
		for other in avoid:
			taken = taken or absf(direction.dot(other)) > 0.75
		if taken:
			continue
		if lane_clear(arena, direction, distance) and (not both_ways or lane_clear(arena, -direction, distance)):
			return direction
	return Vector3.RIGHT


func spawn(arena: Node, path: String, offset: Vector3) -> Node3D:
	var hero: Node3D = arena.player
	return arena.director.spawn_definition(load(path), {"health_multiplier": 1000.0, "xp_reward": 0, "elite": false},
		hero.global_position + offset)


func park_wall(arena: Node, direction: Vector3, distance: float, count: int = 5) -> Array[Node3D]:
	# FIXTURE STAGING (header): immovable, never-chasing real Tanks.
	var side := side_of(direction)
	var result: Array[Node3D] = []
	for index in range(count):
		var tank := spawn(arena, TANK, direction * distance + side * (TANK_SPACING * (float(index) - float(count - 1) * 0.5)))
		if tank != null:
			tank.set("movement_speed", 0.0)
			result.append(tank)
	return result


func spawn_walker(arena: Node, offset: Vector3, screen: int = 1) -> Node3D:
	var walker := spawn(arena, WALKER, offset)
	if walker != null:
		walker.set("flesh_screen_override", screen)
	return walker


func add_box(arena: Node, center: Vector3, size: Vector3, facing: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "FleshTestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	if facing.length_squared() > 0.0001:
		body.global_basis = Basis.looking_at(Vector3(facing.x, 0.0, facing.z).normalized(), Vector3.UP)
	_props.append(body)
	return body


func clock_of(walker: Node) -> RefCounted:
	return walker.get("flesh_phase") as RefCounted if is_instance_valid(walker) else null


func fphase(walker: Node) -> int:
	var clock := clock_of(walker)
	return int(clock.get("phase")) if clock != null else -1


func mphase(walker: Node) -> int:
	if not is_instance_valid(walker):
		return -1
	var clock := walker.get("melee_phase") as RefCounted
	return int(clock.get("phase")) if clock != null else -1


func fsnap(walker: Node) -> Dictionary:
	return walker.call("flesh_snapshot") if is_instance_valid(walker) else {}


func evidence(walker: Node) -> Dictionary:
	return fsnap(walker).get("blockade", {}) as Dictionary


func reason(walker: Node, name: String) -> int:
	return int((evidence(walker).get("reasons", {}) as Dictionary).get(name, 0))


func blocked(walker: Node) -> float:
	return float(fsnap(walker).get("blocked_active_seconds", 0.0))


func member(walker: Node, name: String) -> int:
	return int(walker.get(name)) if is_instance_valid(walker) else -1


func observe(walker: Node) -> void:
	# ARBITRATION INVARIANT (see the member comment).
	if not is_instance_valid(walker):
		return
	var melee := mphase(walker)
	var melee_committed := melee == M_WINDUP or melee == M_ACTIVE or melee == M_RECOVERY
	var throwing := fphase(walker) == P_WINDUP
	if melee_committed:
		_melee_committed_steps += 1
	if throwing:
		_flesh_windup_steps += 1
	if melee_committed and throwing:
		_overlap_steps += 1


func watch(walkers: Array, count: int) -> void:
	for index in range(count):
		await physics_frame
		for walker: Variant in walkers:
			if walker is Node:
				observe(walker as Node)


func wait_fphase(walker: Node, wanted: int, seconds: float) -> bool:
	for index in range(steps(seconds)):
		if not is_instance_valid(walker):
			return false
		if fphase(walker) == wanted:
			return true
		await physics_frame
		observe(walker)
	return is_instance_valid(walker) and fphase(walker) == wanted


func wait_member(walker: Node, name: String, count: int, seconds: float) -> bool:
	for index in range(steps(seconds)):
		if not is_instance_valid(walker):
			return false
		if member(walker, name) >= count:
			return true
		await physics_frame
		observe(walker)
	return member(walker, name) >= count


func balls(pool: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for node: Node3D in pool.get("slots"):
		if bool(node.get("active")):
			result.append(node)
	return result


func ball_from(pool: Node, source_id: int) -> Node3D:
	for ball in balls(pool):
		var context: RefCounted = ball.get("context")
		if context != null and int(context.get("source_id")) == source_id:
			return ball
	return null


func hits_next_step(pool: Node, ball: Node3D) -> bool:
	# The ball's own frozen lob point of the coming step against the pool's own
	# capsule sweep (prediction only; the real step decides).
	if ball == null or not is_instance_valid(ball) or not bool(ball.get("active")):
		return false
	var span := minf(step_seconds(), 0.05)
	var from: Vector3 = ball.global_position
	var to: Vector3 = ball.call("point_at", float(ball.get("age")) + span)
	return float(pool.call("player_toi", from, to, float(ball.get("radius")))) >= 0.0


func wait_contact(pool: Node, ball: Node3D, seconds: float) -> bool:
	for index in range(steps(seconds)):
		if hits_next_step(pool, ball):
			return true
		if ball == null or not is_instance_valid(ball) or not bool(ball.get("active")):
			return false
		await physics_frame
	return hits_next_step(pool, ball)


func wait_pool_idle(pool: Node, seconds: float) -> void:
	for index in range(steps(seconds)):
		if int(pool.call("active_count")) == 0:
			return
		await physics_frame


func last_outcome(pool: Node) -> Dictionary:
	var entries: Array = pool.get("outcome_log")
	if entries.is_empty():
		return {}
	var entry: Dictionary = entries[entries.size() - 1]
	return entry


func sfx(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func throw_once(arena: Node, direction: Vector3, infects: bool = true) -> Dictionary:
	# A fresh unit wall + Walker; waits for the Walker's REAL launch and
	# returns {walker, ball} (the ball is still flying towards the player).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var walker := spawn_walker(arena, direction * WALKER_DISTANCE)
	if walker == null:
		return {}
	if not infects:
		# CHANGED CONTRACT (damage-only hits,
		# infects = false): infects = false WITH HP damage is a real damaging
		# hit now (covered by health_damage_gameplay.gd), so the refused
		# "harmless" ball of this fixture is the no-op profile: 0 HP, no infection.
		(walker.get("flesh") as Resource).set("infects", false)
		(walker.get("flesh") as Resource).set("hp_damage", 0.0)
	if not await wait_member(walker, "flesh_launches", 1, 6.0):
		return {"walker": walker}
	return {"walker": walker, "ball": ball_from(pool_of(arena), walker.get_instance_id())}


# -------------------------------------------------------------------- jam --

func _test_jam() -> void:
	var arena := await new_arena(4801)
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var pool := pool_of(arena)
	var poison := poison_of(arena)
	if not require(pool != null and poison != null, "both enemy projectile pools exist"):
		return
	check(pool != poison and String(pool.name) == "FleshProjectiles", "the run owns a SEPARATE flesh pool")
	var flesh_snap: Dictionary = pool.call("snapshot")
	check(int(flesh_snap["pool_size"]) == 6 and int(flesh_snap["capacity_warnings"]) == 2 and int(flesh_snap["puff_pool"]) == 4
		and int(flesh_snap["capacity_start_rays"]) == 4 and int(flesh_snap["warning_sets"]) == 2
		and StringName(flesh_snap["profile"]) == &"flesh", "flesh pool: 6 flights / 2 warnings / 4 puffs / 4 rays / 2 sets")
	var poison_snap: Dictionary = poison.call("snapshot")
	check(int(poison_snap["pool_size"]) == 12 and int(poison_snap["capacity_warnings"]) == 2 and int(poison_snap["puff_pool"]) == 6
		and int(poison_snap["warning_sets"]) == 0 and StringName(poison_snap["profile"]) == &"poison"
		and int(poison_snap["capacity_start_rays"]) == 0, "the Bloated pool is untouched: 12 / 2 / 6, poison, no pooled art")
	var nodes_before := pool.get_child_count()
	var direction := rig_direction(arena, 6.0)
	var wall := park_wall(arena, direction, WALL_DISTANCE)
	check(wall.size() == 5, "five real Tanks parked as a solid unit wall")
	var walker := spawn_walker(arena, direction * WALKER_DISTANCE)
	if not require(walker != null, "a real Walker spawned by the director"):
		return
	check(bool(walker.call("uses_flesh_throw")) and walker.get("flesh_service") == pool, "bound to the run's flesh pool")
	var data: Resource = walker.get("flesh")
	check(data != null and data != (load(WALKER) as EnemyDefinition).flesh_throw and bool(data.get("infects")),
		"a PRIVATE sanitized copy with the explicit infects = true")
	check(not bool(walker.call("infects_on_contact")), "its body contact stays migrated (4c; never re-enabled)")
	for tank in wall:
		check(tank.get("flesh") == null and not bool(tank.call("uses_flesh_throw")), "a Tank never throws (no module)")
		break
	var warn_before := sfx(WARN_CUE)
	var waited := 0
	var jammed_seen := false
	while fphase(walker) != P_WINDUP and waited < steps(6.0):
		await physics_frame
		observe(walker)
		waited += 1
		jammed_seen = jammed_seen or bool(fsnap(walker).get("jammed", false))
	if not require(fphase(walker) == P_WINDUP, "a real unit jam started a warning (%d steps)" % waited):
		return
	var snap := fsnap(walker)
	var proof: Dictionary = snap.get("blockade", {})
	check(jammed_seen and int(snap["contact_reads"]) > 0 and int(proof.get("accepted", 0)) > 0,
		"fresh REAL slide contacts built the evidence (reads %d, accepted %d)" % [int(snap["contact_reads"]), int(proof.get("accepted", 0))])
	check(float(proof.get("max_blocked_seconds", 0.0)) >= 1.5 - 0.0001, "at least 1.5 s of blockade before the start")
	check(int(walker.get("crowd_rests_started")) > 0 and int(proof.get("bridged", 0)) > 0,
		"the jammed Walker really rested and fresh evidence bridged the rest gaps (rest stays enabled)")
	check(float(snap["age"]) >= 2.0 - 0.0001 and float(snap["visible_time"]) >= 0.75 - 0.0001, "active age >= 2 s, visible >= 0.75 s")
	check(int(snap["starts"]) == 1 and int(snap["warning_cues"]) == 1 and sfx(WARN_CUE) - warn_before <= 1,
		"ONE start, ONE warning cue request (at most one voice)")
	check(float(snap["blocked_active_seconds"]) == 0.0, "the jam that caused the throw is consumed (evidence reset)")
	var target: Vector3 = walker.call("flesh_target")
	check(target.is_finite() and flat(target, hero.global_position) < 0.01, "the target is the player's ground point at the start")
	check(int(pool.call("held_set_count")) == 1 and int(pool.call("reserved_count")) == 1,
		"one warning slot that reserves one flight")
	var shown_parts: Array = pool.call("warning_parts_of", walker)
	check(shown_parts.size() == 3 and bool(shown_parts[0]) and bool(shown_parts[1]) and bool(shown_parts[2]),
		"the pooled warning shows: charge, hint and landing marker")
	var marker: Sprite3D = pool.call("warning_part", walker, 2)
	check(marker != null and flat(marker.global_position, target) < 0.01, "the landing marker lies on the FIXED point")
	var material: StandardMaterial3D = walker.get("hit_material")
	check(material != null and material.emission_enabled, "the windup glows (telegraph)")
	# The player steps aside by 0.8 m (more than capsule + ball radius).
	hero.global_position += side_of(direction) * 0.8
	var still := true
	var steering_none := true
	var windup_steps := 0
	while fphase(walker) == P_WINDUP and windup_steps < steps(2.0):
		await physics_frame
		observe(walker)
		windup_steps += 1
		if fphase(walker) == P_WINDUP:
			still = still and flat_speed(walker) < 0.05
			steering_none = steering_none and int(walker.call("_terrain_kind_now")) == KIND_NONE
	check(still and steering_none, "no voluntary motion and KIND_NONE steering during the windup")
	check(absf(float(windup_steps) * step_seconds() - 0.65) <= 2.0 * step_seconds() + 0.001,
		"the warning lasted 0.65 s of active time (%d steps)" % windup_steps)
	snap = fsnap(walker)
	check(int(snap["launches"]) == 1 and int(snap["fire_cues"]) == 1 and fphase(walker) == P_COOLDOWN,
		"ONE launch, ONE fire cue, then the cooldown")
	var ball := ball_from(pool, walker.get_instance_id())
	if not require(ball != null, "a real flesh ball flies"):
		return
	var lob_target: Vector3 = ball.get("lob_target")
	check(flat(lob_target, target) < 0.01 and absf(lob_target.y - (target.y + BALL_RADIUS)) < 0.01,
		"the lob ends on the FIXED point (+ ball radius), not on the moved player")
	check(absf(float(ball.get("radius")) - BALL_RADIUS) < 0.0001 and StringName(ball.get("art_profile")) == &"flesh",
		"the ball's contact radius is the module's 0.18 m and it draws the meat chunk")
	check(absf(float(ball.call("glob_extent")) - 2.0 * BALL_RADIUS) < 0.01, "drawn chunk = physical diameter (one radius)")
	var origin: Vector3 = ball.get("lob_origin")
	check(absf(flat(origin, walker.global_position) - SPAWN_AHEAD) < 0.15 and absf(origin.y - (walker.global_position.y + 1.1)) < 0.1,
		"released from the real body at shot height, just in front of it")
	var context: RefCounted = ball.get("context")
	check(context != null and bool(context.get("frozen")) and int(context.get("source_id")) == walker.get_instance_id()
		and int(context.get("team")) == 2 and bool(context.get("infects")) and bool(context.get("interceptable"))
		and int(context.get("damage_kind")) == 0,
		"frozen context: TEAM_ENEMY source, infects, interceptable, DamageSource.NONE")
	var parts_now: Array = pool.call("warning_parts_of", walker)
	check(int(pool.call("held_set_count")) == 0 and int(pool.call("reserved_count")) == 0
		and parts_now.size() == 3 and not bool(parts_now[0]) and not bool(parts_now[1]) and not bool(parts_now[2]),
		"the warning and its reservation are released at the launch")
	var judged := int(arena.combat.get("flesh_judged"))
	await wait_pool_idle(pool, 1.6)
	var outcome := last_outcome(pool)
	check(StringName(outcome.get("outcome", &"")) == &"ground" and int(arena.combat.get("flesh_judged")) == judged
		and int(pool.get("player_contacts")) == 0, "no homing: the ball landed on the fixed point beside the player, no judge")
	check(int(pool.get("puffs_shown")) >= 1, "an impact spatter (presentation only)")
	# Still jammed in the COOLDOWN: evidence may grow, nothing starts.
	var cooldown_jam := false
	for index in range(steps(4.0)):
		await physics_frame
		observe(walker)
		cooldown_jam = cooldown_jam or bool(fsnap(walker).get("jammed", false))
	check(int(fsnap(walker)["starts"]) == 1 and fphase(walker) == P_COOLDOWN, "no second warning during the 8 s cooldown")
	check(cooldown_jam, "the jam was re-proved during the cooldown (the cooldown alone held the throw)")
	# The cooldown ends: the second throw reaches the ONE judge (immune).
	hero.global_position -= side_of(direction) * 0.8
	var immune_before := int(arena.combat.get("immune_contacts"))
	var hits_before: int = arena.run_state.hits_taken
	check(await wait_member(walker, "flesh_launches", 2, 6.0), "a second throw after the cooldown")
	var second := ball_from(pool, walker.get_instance_id())
	await wait_pool_idle(pool, 1.6)
	check(second != null and int(arena.combat.get("flesh_judged")) == judged + 1 and int(pool.get("player_contacts")) == 1,
		"the real ball touched the capsule and reached the ONE judge once")
	check(int(arena.combat.get("immune_contacts")) == immune_before + 1 and int(arena.run_state.hits_taken) == hits_before,
		"the immune player refused it; nothing registered")
	check(StringName(last_outcome(pool).get("outcome", &"")) == &"player" and int(pool.call("active_count")) == 0,
		"consumed ONCE on the contact")
	check(pool.get_child_count() == nodes_before, "the pool never created a node (fixed slots, puffs and sets)")
	check(_overlap_steps == 0, "melee and flesh were never committed together")


# ------------------------------------------------------------------ judge --

func _test_judge() -> void:
	var arena := await new_arena(4802)
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var state: RunState = arena.run_state
	var pool := pool_of(arena)
	var direction := rig_direction(arena, 6.0)
	var kills_before := int(arena.get("kill_count"))
	var xp_before := state.total_xp
	var hazards_before := int((arena.combat.get("hazards") as Node).get("hazards_created"))
	# 1. Cures FIRST in the same Arena step.
	check(int(state.get_capacity()) == 1, "a fresh run carries a 1-cure pouch (needed for the order proof)")
	reset_area(arena)
	state.cures = state.get_capacity()
	var pickup: Node3D = arena.cures.spawn_cure(hero.global_position, false, true)
	if not require(pickup != null, "a cure pickup"):
		return
	pickup.global_position = hero.global_position
	_props.append(pickup)
	var shot := await _throw_keep(arena, direction)
	var walker: Node3D = shot.get("walker")
	var ball: Node3D = shot.get("ball")
	if require(ball != null, "cures first: a real ball flies"):
		check(is_instance_valid(pickup) and not bool(pickup.get("consumed")), "a FULL pouch leaves the pickup on the ground")
		if require(await wait_contact(pool, ball, 1.6), "cures first: the contact step is predicted"):
			_hit_results.clear()
			var judged := int(arena.combat.get("flesh_judged"))
			var migrated := int(arena.combat.get("migrated_contacts_refused"))
			state.cures = 0
			state.immunity_remaining = 0.0
			await physics(1)
			state.immunity_remaining = 1.0e6
			check(_hit_results.size() == 1 and _hit_results[0] == RunState.HIT_CURED,
				"the same step: cure STORED first, then the flesh ball is HIT_CURED (%s)" % str(_hit_results))
			check(not bool(state.infected) and state.cures == 0 and (not is_instance_valid(pickup) or bool(pickup.get("consumed"))),
				"no infection; the picked cure was used by the ball")
			check(int(arena.combat.get("flesh_judged")) == judged + 1 and not bool(ball.get("active")),
				"judged once through judge_flesh_hit with the BALL as source; consumed")
			check(int(arena.combat.get("migrated_contacts_refused")) == migrated,
				"the 4c melee contact filter never dropped the real ball")
			check(int(last_outcome(pool).get("source", 0)) == walker.get_instance_id(), "the outcome names the Walker's frozen id")
	# 2. Immunity: judged once, refused, consumed; never delivered later.
	var immune_shot := await throw_once(arena, direction)
	ball = immune_shot.get("ball")
	if require(ball != null and await wait_contact(pool, ball, 1.6), "immune: a real ball meets the capsule"):
		state.cures = 1
		var immune_before := int(arena.combat.get("immune_contacts"))
		var contacts := int(pool.get("player_contacts"))
		var hits: int = state.hits_taken
		await physics(1)
		check(int(arena.combat.get("immune_contacts")) == immune_before + 1 and state.hits_taken == hits and state.cures == 1,
			"an immune contact is refused (counted immune, cure kept)")
		check(int(pool.get("player_contacts")) == contacts + 1 and not bool(ball.get("active")), "the ball was consumed anyway")
		var judged := int(arena.combat.get("flesh_judged"))
		state.immunity_remaining = 0.0
		await physics(steps(1.0))
		state.immunity_remaining = 1.0e6
		check(int(arena.combat.get("flesh_judged")) == judged and state.hits_taken == hits, "nothing is delivered after the immunity ends")
	# 3. Ultimate protection: refused before immunity / cures; consumed once.
	var ult_shot := await throw_once(arena, direction)
	ball = ult_shot.get("ball")
	if require(ball != null and await wait_contact(pool, ball, 1.6), "protected: a real ball meets the capsule"):
		hero.call("grant_ultimate_protection", &"flesh_qa")
		state.immunity_remaining = 0.0
		state.cures = 1
		var protected_before := int(arena.combat.get("ultimate_protected_contacts"))
		var hits: int = state.hits_taken
		await physics(1)
		hero.call("release_ultimate_protection", &"flesh_qa")
		check(int(arena.combat.get("ultimate_protected_contacts")) == protected_before + 1 and state.hits_taken == hits
			and state.cures == 1, "an Ultimate-protected contact is refused before register_hit / cures")
		check(not bool(ball.get("active")) and StringName(last_outcome(pool).get("outcome", &"")) == &"player",
			"the protected ball was consumed (no deferred hit)")
		var judged := int(arena.combat.get("flesh_judged"))
		await physics(steps(1.0))
		state.immunity_remaining = 1.0e6
		check(state.hits_taken == hits and int(arena.combat.get("flesh_judged")) == judged and not bool(state.infected),
			"nothing is delivered after the protection ends")
	# 4. A no-op profile (infects = false, 0 HP): judged, refused before any
	# side effect, consumed.
	var harmless := await throw_once(arena, direction, false)
	ball = harmless.get("ball")
	if require(ball != null, "false flag: a real ball flies"):
		var context: RefCounted = ball.get("context")
		check(context != null and not bool(context.get("infects")) and is_zero_approx(float(context.get("hp_damage"))),
			"its frozen context says infects = false and 0 HP (a no-op profile)")
		if require(await wait_contact(pool, ball, 1.6), "false flag: contact predicted"):
			state.immunity_remaining = 0.0
			state.cures = 1
			var hits: int = state.hits_taken
			var ignored: int = state.hits_ignored
			var judged := int(arena.combat.get("flesh_judged"))
			_hit_results.clear()
			await physics(1)
			state.immunity_remaining = 1.0e6
			check(int(arena.combat.get("flesh_judged")) == judged + 1 and not bool(ball.get("active")),
				"the false-flag ball reached the judge once and was consumed")
			check(state.hits_taken == hits and state.hits_ignored == ignored and state.cures == 1 and not bool(state.infected)
				and _hit_results.is_empty(), "no register_hit, no cure used, no infection, no feedback")
	# 4b. ONE judgement per flight: a real hit_accepted listener clears the
	# immunity and calls judge_flesh_hit with the SAME ball (reentrant judge guard).
	var again := await throw_once(arena, direction)
	ball = again.get("ball")
	if require(ball != null and await wait_contact(pool, ball, 1.6), "one per flight: a real ball meets the capsule"):
		state.immunity_remaining = 0.0
		state.cures = 1
		var hits: int = state.hits_taken
		var judged := int(arena.combat.get("flesh_judged"))
		var claimed_before := int(ball.get("offers_claimed"))
		_hit_results.clear()
		_rj_combat = arena.combat
		_rj_ball = ball
		_rj_state = state
		_rj_fired = 0
		_rj_nested_result = true
		arena.combat.hit_accepted.connect(_on_reentrant_accept)
		await physics(1)
		arena.combat.hit_accepted.disconnect(_on_reentrant_accept)
		_rj_combat = null
		state.immunity_remaining = 1.0e6
		check(_rj_fired == 1 and not _rj_nested_result,
			"a listener that clears the immunity and judges the SAME ball again is refused")
		check(state.hits_taken == hits + 1 and _hit_results.size() == 1 and _hit_results[0] == RunState.HIT_CURED
			and state.cures == 0 and not bool(state.infected), "exactly ONE hit for the flight: the carried cure used once, no infection")
		check(int(arena.combat.get("flesh_judged")) == judged + 2 and int(ball.get("offers_claimed")) == claimed_before + 1
			and not bool(ball.get("active")) and StringName(last_outcome(pool).get("outcome", &"")) == &"player",
			"both calls reached the ONE judge, ONE offer was claimed, the ball consumed once")
	# 5. No reward, kill, hazard or enemy damage from any ball.
	check(int(arena.get("kill_count")) == kills_before and state.total_xp == xp_before, "no kill and no XP from the throws")
	check(int((arena.combat.get("hazards") as Node).get("hazards_created")) == hazards_before, "no puddle / hazard was ever requested")
	var damaged := 0
	for enemy: Node in arena.enemies.get_children():
		if enemy.get("max_health") != null and float(enemy.get("health")) < float(enemy.get("max_health")):
			damaged += 1
	check(damaged == 0, "no enemy was damaged by a ball (no splash, no enemy effect)")


func _throw_keep(arena: Node, direction: Vector3) -> Dictionary:
	# throw_once without the area reset (the case's pickup stays).
	await physics(1)
	park_wall(arena, direction, WALL_DISTANCE)
	var walker := spawn_walker(arena, direction * WALKER_DISTANCE)
	if walker == null or not await wait_member(walker, "flesh_launches", 1, 6.0):
		return {"walker": walker}
	return {"walker": walker, "ball": ball_from(pool_of(arena), walker.get_instance_id())}


# -------------------------------------------------------------- negatives --

func _test_negatives() -> void:
	var arena := await new_arena(4803)
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var direction := rig_direction(arena, 12.0)
	var side := side_of(direction)
	# 1. Free chase: no unit, no evidence, no throw (it reaches the player).
	reset_area(arena)
	await physics(2)
	var free := spawn_walker(arena, direction * 6.0)
	if require(free != null, "free chase walker"):
		await watch([free], steps(4.0))
		var proof := evidence(free)
		check(int(fsnap(free)["starts"]) == 0 and int(proof.get("accepted", 1)) == 0, "free chase: no unit evidence, no throw")
		check(int(fsnap(free)["samples"]) > 0 and float(proof.get("max_blocked_seconds", 9.0)) == 0.0, "free chase: sampled, never blocked")
	# 2. Short contact: the blockers move away after 0.7 s (a gap opens).
	reset_area(arena)
	await physics(2)
	var wall := park_wall(arena, direction, WALL_DISTANCE)
	var brief := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(brief != null and wall.size() == 5, "short contact rig"):
		await watch([brief], steps(0.7))
		var had := float(evidence(brief).get("max_blocked_seconds", 0.0))
		for tank in wall:
			tank.global_position += side * 9.0
		await watch([brief], steps(0.3))
		check(had > 0.2 and had < 1.5, "short contact: real evidence (%.2f s) below the threshold" % had)
		check(blocked(brief) < 0.05, "short contact: the opened gap reset the evidence")
		await watch([brief], steps(3.0))
		check(int(fsnap(brief)["starts"]) == 0, "short contact: never a throw")
		check(reason(brief, "free") + reason(brief, "no_unit") + reason(brief, "blocker") + reason(brief, "stale") > 0,
			"short contact: counted as a free / unit-less / blocker reset")
	# 3. Blocker death before the threshold.
	reset_area(arena)
	await physics(2)
	wall = park_wall(arena, direction, WALL_DISTANCE)
	var widow := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(widow != null and wall.size() == 5, "blocker death rig"):
		var guard := 0
		while blocked(widow) < 1.0 and guard < steps(3.0):
			await physics_frame
			guard += 1
		check(blocked(widow) >= 1.0 and fphase(widow) == P_READY, "blocker death: 1 s of real evidence, no start yet")
		for tank in wall:
			tank.call("take_hit", 1.0e9)
		await watch([widow], steps(0.3))
		check(blocked(widow) < 0.05, "blocker death: the evidence was dropped")
		await watch([widow], steps(3.0))
		check(int(fsnap(widow)["starts"]) == 0, "blocker death: never a throw")
	# 4. A WALL (scenery) between the Walker and the player.
	reset_area(arena)
	await physics(2)
	add_box(arena, hero.global_position + direction * WALL_DISTANCE + Vector3.UP * 1.5, Vector3(12.0, 3.0, 0.4), direction)
	var walled := spawn_walker(arena, direction * 4.6)
	if require(walled != null, "wall walker"):
		await watch([walled], steps(4.0))
		var proof := evidence(walled)
		check(int(proof.get("accepted", 1)) == 0 and int(fsnap(walled)["starts"]) == 0,
			"a WALL never yields unit evidence and never a throw")
		check(int(fsnap(walled)["samples"]) > 0 and float(proof.get("max_blocked_seconds", 9.0)) == 0.0,
			"the walled steps were sampled; world / terrain-owned stalls never counted")
	# 5. A POCKET (scenery on three sides, open away from the player).
	reset_area(arena)
	await physics(2)
	add_box(arena, hero.global_position + direction * 3.9 + Vector3.UP * 1.5, Vector3(2.6, 3.0, 0.3), direction)
	add_box(arena, hero.global_position + direction * 4.7 + side * 1.1 + Vector3.UP * 1.5, Vector3(0.3, 3.0, 1.8), direction)
	add_box(arena, hero.global_position + direction * 4.7 - side * 1.1 + Vector3.UP * 1.5, Vector3(0.3, 3.0, 1.8), direction)
	var pocketed := spawn_walker(arena, direction * 4.6)
	if require(pocketed != null, "pocket walker"):
		await watch([pocketed], steps(4.0))
		check(int(evidence(pocketed).get("accepted", 1)) == 0 and int(fsnap(pocketed)["starts"]) == 0,
			"a scenery POCKET never yields unit evidence and never a throw")
	# 6. A REAL unit jam with a wall between the units and the player: the
	# start's one world ray refuses it (no throw over a wall).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	add_box(arena, hero.global_position + direction * 2.0 + Vector3.UP * 1.5, Vector3(8.0, 3.0, 0.3), direction)
	var hidden := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(hidden != null, "unit jam behind a wall"):
		await watch([hidden], steps(4.0))
		var snap := fsnap(hidden)
		check(float((snap["blockade"] as Dictionary).get("max_blocked_seconds", 0.0)) >= 1.5 - 0.0001,
			"behind a wall: the unit jam itself was real")
		check(int(snap["los_blocked"]) > 0 and int(snap["starts"]) == 0, "behind a wall: the world ray refused every start")
	# 7. Pressing the PLAYER (melee phases, no unit).
	reset_area(arena)
	await physics(2)
	var presser := spawn_walker(arena, direction * 1.6)
	if require(presser != null, "pressing walker"):
		await watch([presser], steps(3.0))
		check(int(presser.get("melee_starts")) > 0, "pressing: the 4c melee attacks the player")
		check(int(evidence(presser).get("accepted", 1)) == 0 and int(fsnap(presser)["starts"]) == 0,
			"pressing the player (and its melee phases) is never a unit jam")
	# 8. Repeated knockback (impulses never add evidence).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var knocked := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(knocked != null, "knockback rig"):
		var peak := 0.0
		for round_index in range(10):
			await watch([knocked], steps(0.4))
			peak = maxf(peak, blocked(knocked))
			knocked.call("apply_knockback", direction, 3.0)
		check(peak < 1.5 and int(fsnap(knocked)["starts"]) == 0, "repeated knockback: never 1.5 s of evidence, no throw")
		check(reason(knocked, "impulse") > 0, "impulse steps reset the evidence")
	# 9. A crowd rest far away (beyond max_range + margin): rest alone never counts.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, 9.5)
	var far_rest := spawn_walker(arena, direction * 11.0)
	if require(far_rest != null, "far rest rig"):
		await watch([far_rest], steps(3.0))
		var snap := fsnap(far_rest)
		check(int(far_rest.get("crowd_rests_started")) > 0, "far: the jammed body really rests")
		check(int(snap["samples"]) == 0 and int(snap["rest_steps"]) == 0 and int(snap["contact_reads"]) == 0,
			"far: no sample, no bridge, no contact read (bounded cost)")
		check(int(snap["starts"]) == 0 and float(snap["blocked_active_seconds"]) == 0.0, "far: rest alone never builds evidence")
	# 10. A target change mid-jam (the player relocates sideways).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var turned := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(turned != null, "target change rig"):
		var guard := 0
		while blocked(turned) < 0.9 and guard < steps(3.0):
			await physics_frame
			guard += 1
		var before := reason(turned, "target")
		check(blocked(turned) >= 0.9, "target change: real evidence first")
		# 3.2 m sideways: a target jump > 3 m and a ~35 degree heading turn.
		hero.global_position += side * 3.2
		await watch([turned], 3)
		check(reason(turned, "target") > before or blocked(turned) < 0.1, "a relocated player resets the evidence")
		check(blocked(turned) < 0.2 and int(fsnap(turned)["starts"]) == 0, "target change: the old jam was not carried over")
		hero.global_position = _home
	check(_overlap_steps == 0, "melee and flesh were never committed together")


# ------------------------------------------------------------------ gates --

func _test_gates() -> void:
	var arena := await new_arena(4804)
	if not require(arena != null, "an arena"):
		return
	var direction := rig_direction(arena, 9.0)
	# 1. Age: the jam is proved before 2 s of active age; the start waits.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var young := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(young != null, "age rig"):
		var early_jam := false
		for index in range(steps(3.0)):
			await physics_frame
			observe(young)
			var snap := fsnap(young)
			if bool(snap.get("jammed", false)) and float(snap["age"]) < 2.0 - 0.02 and int(snap["phase"]) == P_READY:
				early_jam = true
			if int(snap["phase"]) == P_WINDUP:
				break
		check(early_jam, "a jam proved before 2 s of age waits READY")
		check(fphase(young) == P_WINDUP and float(fsnap(young)["age"]) >= 2.0 - 0.0001, "the start came at age >= 2 s")
	# 2. Visibility: forced off screen for 3.5 s, then on screen.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var unseen := spawn_walker(arena, direction * WALKER_DISTANCE, 0)
	if require(unseen != null, "visibility rig"):
		await watch([unseen], steps(3.5))
		var snap := fsnap(unseen)
		check(int(snap["starts"]) == 0 and float(snap["visible_time"]) == 0.0, "off screen: no throw, no visible time")
		check(bool(snap.get("jammed", false)), "off screen: the jam itself is proved")
		unseen.set("flesh_screen_override", 1)
		var count := 0
		while fphase(unseen) != P_WINDUP and count < steps(3.0):
			await physics_frame
			count += 1
		check(fphase(unseen) == P_WINDUP and count >= steps(0.75) - 1,
			"on screen: the start waits for 0.75 s of continuous visibility (%d steps)" % count)
	# 3. The real camera path far away: never "visible" (no projection).
	reset_area(arena)
	await physics(2)
	var far_one := spawn_walker(arena, direction * 9.5, -1)
	if require(far_one != null, "far walker on the real camera path"):
		far_one.set("movement_speed", 0.0)
		await physics(steps(1.0))
		check(float(fsnap(far_one)["visible_time"]) == 0.0, "beyond max_range + margin a body never counts as on screen")
	# 4. Range: a real jam too far from the player (7.25 m > 6.5 m).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, 6.1)
	var distant := spawn_walker(arena, direction * 7.4)
	if require(distant != null, "far range rig"):
		await watch([distant], steps(3.5))
		var snap := fsnap(distant)
		check(float((snap["blockade"] as Dictionary).get("max_blocked_seconds", 0.0)) >= 1.5 - 0.0001,
			"too far: the jam inside the sampling reach is real")
		check(int(snap["starts"]) == 0 and int(snap["refusals"]) == 0, "too far: never a start (a gate, not a refusal)")
	# 5. min_range on the private copy (5 m > the 4.55 m jam).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var near_one := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(near_one != null, "min range rig"):
		(near_one.get("flesh") as Resource).set("min_range", 5.0)
		await watch([near_one], steps(3.5))
		check(bool(fsnap(near_one).get("jammed", false)) or float(evidence(near_one).get("max_blocked_seconds", 0.0)) >= 1.5 - 0.0001,
			"too near: the jam is real")
		check(int(fsnap(near_one)["starts"]) == 0, "too near (inside min_range): never a start")
		check(is_equal_approx(float((load(WALKER) as EnemyDefinition).flesh_throw.get("min_range")), 2.2),
			"the shared resource kept 2.2 m")


# ------------------------------------------------------------ arbitration --

func _test_arbitration() -> void:
	var arena := await new_arena(4805)
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var pool := pool_of(arena)
	var direction := rig_direction(arena, 8.0)
	_overlap_steps = 0
	_melee_committed_steps = 0
	_flesh_windup_steps = 0
	# 1. A running windup blocks every melee start (the player right beside it).
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var thrower := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(thrower != null and await wait_fphase(thrower, P_WINDUP, 6.0), "arbitration: a windup"):
		var target: Vector3 = thrower.call("flesh_target")
		var melee_before := int(thrower.get("melee_starts"))
		hero.global_position = thrower.global_position + direction * 1.3
		var blocked_melee := true
		while fphase(thrower) == P_WINDUP:
			await physics_frame
			observe(thrower)
			blocked_melee = blocked_melee and int(thrower.get("melee_starts")) == melee_before
		check(blocked_melee, "no melee start during the flesh windup although the player stood in reach")
		var ball := ball_from(pool, thrower.get_instance_id())
		var landing: Vector3 = ball.get("lob_target") if ball != null else Vector3.INF
		check(ball != null and flat(landing, target) < 0.01, "the ball still flies to the FIXED start point (no retarget)")
		check(await wait_member(thrower, "melee_starts", melee_before + 1, 2.0), "melee resumes after the throw")
		await watch([thrower], steps(1.5))
	# 2. Knockback DURING the windup: the warning follows, the ball leaves the
	# REAL post-knock body for the FIXED point.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var shoved := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(shoved != null and await wait_fphase(shoved, P_WINDUP, 6.0), "knockback: a windup"):
		var target: Vector3 = shoved.call("flesh_target")
		await physics(8)
		var before := shoved.global_position
		# Where the ball would leave WITHOUT the knockback (same fixed aim).
		var unknocked := before + Vector3(target.x - before.x, 0.0, target.z - before.z).normalized() * SPAWN_AHEAD
		shoved.call("apply_knockback", side_of(direction), 5.0)
		await physics(6)
		var moved := flat(shoved.global_position, before)
		check(moved > 0.15 and fphase(shoved) == P_WINDUP, "a real knockback moved the body %.2f m inside the windup" % moved)
		var marker: Sprite3D = pool.call("warning_part", shoved, 2)
		var charge: Sprite3D = pool.call("warning_part", shoved, 0)
		check(marker != null and flat(marker.global_position, target) < 0.01, "the landing marker stayed on the fixed point")
		check(charge != null and flat(charge.global_position, shoved.global_position) < 0.6, "the held chunk followed the real body")
		check(await wait_member(shoved, "flesh_launches", 1, 1.0), "the knocked Walker still throws")
		var ball := ball_from(pool, shoved.get_instance_id())
		if require(ball != null, "knockback: the ball"):
			var origin: Vector3 = ball.get("lob_origin")
			var landing: Vector3 = ball.get("lob_target")
			check(flat(origin, unknocked) > 0.15 and flat(origin, shoved.global_position) < SPAWN_AHEAD + 0.3,
				"released from the REAL post-knock body (%.2f m from the unknocked release point)" % flat(origin, unknocked))
			check(flat(landing, target) < 0.01, "aimed at the FIXED point")
	check(_overlap_steps == 0 and _flesh_windup_steps > 0 and _melee_committed_steps > 0,
		"melee and flesh never committed together (%d flesh / %d melee steps observed)" % [_flesh_windup_steps,
		_melee_committed_steps])


# ----------------------------------------------------------------- budget --

func _test_budget() -> void:
	var arena := await new_arena(4806)
	if not require(arena != null, "an arena"):
		return
	var pool := pool_of(arena)
	var poison := poison_of(arena)
	var direction := rig_direction(arena, 6.0, true)
	var across := rig_direction(arena, 6.0, false, [direction])
	var nodes_before := pool.get_child_count()
	var walkers: Array[Node3D] = []
	for sign_value: float in [1.0, -1.0]:
		var axis := direction * sign_value
		park_wall(arena, axis, WALL_DISTANCE)
		for offset: float in [TANK_SPACING * 0.5, -TANK_SPACING * 0.5]:
			var walker := spawn_walker(arena, axis * WALKER_DISTANCE + side_of(axis) * offset)
			if walker != null:
				walkers.append(walker)
	check(walkers.size() == 4, "four jammed Walkers on two unit walls")
	var bloated := spawn(arena, BLOATED, across * 5.0)
	if bloated != null:
		bloated.set("movement_speed", 0.0)
		bloated.set("screen_check_override", 1)
		bloated.set("spit_age", 10.0)
		bloated.set("spit_visible_time", 5.0)
		bloated.set("spit_cooldown", 0.0)
		bloated.set("spit_retry", 0.0)
	var poison_granted := int(poison.get("warnings_granted"))
	var peak_held := 0
	var peak_total := 0
	var saw_full := false
	var poison_free_while_full := true
	var first_launch := {}
	var second_start := {}
	var rays_before := int(pool.get("start_rays"))
	var watched := steps(11.0)
	for index in range(watched):
		await physics_frame
		var held := int(pool.call("held_set_count"))
		var active := int(pool.call("active_count"))
		peak_held = maxi(peak_held, held)
		peak_total = maxi(peak_total, active + int(pool.call("reserved_count")))
		if held == 2:
			saw_full = true
			poison_free_while_full = poison_free_while_full and (bool(poison.call("has_warning_capacity"))
				or int(poison.call("warning_count")) > 0)
		for walker in walkers:
			observe(walker)
			var key := walker.get_instance_id()
			if not first_launch.has(key) and int(walker.get("flesh_launches")) >= 1:
				first_launch[key] = index
			if not second_start.has(key) and int(walker.get("flesh_starts")) >= 2:
				second_start[key] = index
	var refusals := 0
	var throwers := 0
	for walker in walkers:
		refusals += int(walker.get("flesh_refusals"))
		if int(walker.get("flesh_starts")) >= 1:
			throwers += 1
	check(peak_held <= 2 and saw_full, "at most 2 flesh warnings at once; the cap was reached (peak %d)" % peak_held)
	check(peak_total <= 6 and int(pool.get("max_active")) <= 6, "flights + reservations never exceed 6 (peak %d)" % peak_total)
	check(refusals > 0, "real refusals while both warnings were held (%d)" % refusals)
	check(throwers == walkers.size(), "every jammed Walker threw (no starvation: %d of %d)" % [throwers, walkers.size()])
	var cooled := true
	for key: Variant in second_start:
		if first_launch.has(key):
			cooled = cooled and float(int(second_start[key]) - int(first_launch[key])) * step_seconds() >= 8.0 - 2.0 * step_seconds()
	check(cooled, "no Walker started again within 8 s of its launch (%d second starts)" % second_start.size())
	var staggered := true
	for walker in walkers:
		var expected := 0.5 + 0.05 * float(posmod(int(walker.call("_melee_seed")), 4))
		staggered = staggered and absf(float(clock_of(walker).get("retry_seconds")) - expected) < 0.0001
	check(staggered, "each retry is 0.5 s + the deterministic per-instance stagger (no RNG draw)")
	check(int(pool.get("start_rays")) - rays_before <= 4 * watched + 4, "start rays bounded by 4 per step")
	check(pool.get_child_count() == nodes_before, "the flesh pool never grew")
	check(bloated != null and int(poison.get("warnings_granted")) > poison_granted and int(bloated.get("spit_shots")) >= 1,
		"the Bloated beside them still warned and spat (separate budgets)")
	check(poison_free_while_full, "a full flesh pool never took a poison warning slot")
	check(int((poison.call("snapshot") as Dictionary)["pool_size"]) == 12 and int((pool.call("snapshot") as Dictionary)["pool_size"]) == 6,
		"open totals: 12 poison + 6 flesh flights")
	check(int(arena.run_state.hits_taken) == 0, "the immune player took no hit")
	check(_overlap_steps == 0, "melee and flesh were never committed together")


# -------------------------------------------------------------- lifecycle --

func _on_marker_hidden() -> void:
	# Runs SYNCHRONOUSLY inside the pool's hide of the watched part (the flow
	# still PLAYING). Fires once per arming.
	if _rx_mode == "" or not is_instance_valid(_rx_part) or _rx_part.visible:
		return
	var mode := _rx_mode
	_rx_mode = ""
	_rx_fired += 1
	if mode == "nested_close":
		_rx_pool.call("close")
	_rx_admitted = bool(_rx_pool.call("try_begin_warning", _rx_applicant, 4242))
	if is_instance_valid(_rx_holder):
		# A stale caller: cancelling the holder again changes nothing.
		_rx_holder.call("cancel_flesh_warning")
		_rx_holder_cancels = int(_rx_holder.get("flesh_cancels"))


func _on_fire_charge_hidden() -> void:
	# Runs SYNCHRONOUSLY inside the hide of a real Walker's warning charge
	# while RunFlow stays PLAYING: a legitimate travel clear. Records the
	# Walker's clock and cancel count at that moment (inside the FIRE the
	# clock is already finished but no cancel has been counted yet; a
	# cancellation during the warning would have counted its cancel first).
	if not _fx_armed or not is_instance_valid(_fx_part) or _fx_part.visible:
		return
	_fx_armed = false
	_fx_fired += 1
	_fx_phase_seen = fphase(_fx_walker)
	_fx_cancels_seen = member(_fx_walker, "flesh_cancels")
	_fx_combat.call("cancel_hostile_for_travel")


func _test_lifecycle() -> void:
	var arena := await new_arena(4807)
	if not require(arena != null, "an arena"):
		return
	var pool := pool_of(arena)
	var direction := rig_direction(arena, 6.0, true)
	# 1. Death during the windup: everything released synchronously.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var victim := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(victim != null and await wait_fphase(victim, P_WINDUP, 6.0), "death: a windup"):
		var launched := int(pool.get("launched"))
		var flight := int(victim.call("flesh_flight"))
		victim.call("take_hit", 1.0e9)
		check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0
			and int(pool.call("reserved_count")) == 0, "death: warning, set and reservation released at once")
		check(flight != 0 and int(victim.get("flesh_cancels")) == 1 and not bool(victim.call("is_flesh_warning_running", flight)),
			"death: one cancel; the warning never runs again")
		await physics(steps(1.0))
		check(int(pool.get("launched")) == launched, "death: an unfired warning never throws")
	# 2. The SOURCE dies while its ball flies: the ball keeps flying.
	var shot := await throw_once(arena, direction)
	var source: Node3D = shot.get("walker")
	var ball: Node3D = shot.get("ball")
	if require(source != null and ball != null, "source death: a ball in flight"):
		var source_id := source.get_instance_id()
		var judged := int(arena.combat.get("flesh_judged"))
		source.call("take_hit", 1.0e9)
		await physics(2)
		check(bool(ball.get("active")), "the ball keeps flying after its Walker died")
		await wait_pool_idle(pool, 1.6)
		check(int(last_outcome(pool).get("source", 0)) == source_id and StringName(last_outcome(pool).get("outcome", &"")) == &"player",
			"it reached the player with its frozen source id")
		check(int(arena.combat.get("flesh_judged")) == judged + 1, "and was judged once (immune player)")
	# 3. A body QUEUED FOR DELETION in its windup.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var queued := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(queued != null and await wait_fphase(queued, P_WINDUP, 6.0), "queued: a windup"):
		var launched := int(pool.get("launched"))
		var flight := int(queued.call("flesh_flight"))
		queued.queue_free()
		check(not bool(queued.call("is_flesh_warning_running", flight)), "queued: the warning no longer runs")
		pool.call("prune_warnings")
		check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0, "queued: pruned and hidden at once")
		check(not bool(pool.call("try_begin_warning", queued, flight + 1)), "queued: a new admission is refused")
		await physics(3)
		check(not is_instance_valid(queued) and int(pool.get("launched")) == launched, "queued: removed without a throw")
	# 4. Travel during the windup and during a flight.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var traveller := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(traveller != null and await wait_fphase(traveller, P_WINDUP, 6.0), "travel: a windup"):
		var launched := int(pool.get("launched"))
		arena.combat.cancel_hostile_for_travel()
		check(fphase(traveller) == P_COOLDOWN and int(traveller.get("flesh_cancels")) == 1, "travel: cancelled at once (COOLDOWN)")
		check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0 and not bool(pool.get("closed")),
			"travel: no set, no visible part; the pool stays open")
		check(blocked(traveller) == 0.0, "travel: no evidence survives")
		await physics(steps(1.0))
		check(int(pool.get("launched")) == launched, "travel: nothing thrown afterwards")
	var flying := await throw_once(arena, direction)
	if require(flying.get("ball") != null, "travel: a ball in flight"):
		var judged := int(arena.combat.get("flesh_judged"))
		arena.combat.cancel_hostile_for_travel()
		check(int(pool.call("active_count")) == 0, "travel: the flying ball is dropped")
		await physics(steps(1.0))
		check(int(arena.combat.get("flesh_judged")) == judged, "travel: no later contact")
	# 4b. Travel clear DURING THE FIRE (fire-time clear guard; distinct from the clear
	# during the warning above): nobody calls the clear from outside; a hide
	# listener of the charge runs it inside _fire_flesh -> launch -> end_warning.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var firer := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(firer != null and await wait_fphase(firer, P_WINDUP, 6.0), "fire clear: a windup"):
		var launched := int(pool.get("launched"))
		var stale := int(pool.get("stale_launches"))
		var clears := int(pool.get("travel_clears"))
		_fx_combat = arena.combat
		_fx_part = pool.call("warning_part", firer, 0)
		_fx_walker = firer
		_fx_armed = true
		_fx_fired = 0
		_fx_phase_seen = -1
		_fx_cancels_seen = -1
		_fx_part.visibility_changed.connect(_on_fire_charge_hidden)
		await wait_fphase(firer, P_COOLDOWN, 2.0)
		_fx_part.visibility_changed.disconnect(_on_fire_charge_hidden)
		_fx_armed = false
		check(_fx_fired == 1 and _fx_phase_seen == P_COOLDOWN and _fx_cancels_seen == 0
			and int(pool.get("travel_clears")) == clears + 1, "the clear ran INSIDE the fire (clock finished, no cancel yet)")
		check(int(pool.get("launched")) == launched and int(pool.get("stale_launches")) == stale + 1
			and int(pool.call("active_count")) == 0 and member(firer, "flesh_launches") == 0,
			"the stale launch of the dropped epoch created nothing")
		check(member(firer, "flesh_fire_cues") == 0 and member(firer, "flesh_cancels") == 1
			and int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0
			and (pool.call("visible_nodes") as Array).is_empty(), "no fire cue, one cancel, nothing held or shown")
		await physics(steps(1.0))
		check(int(pool.get("launched")) == launched and int(pool.call("active_count")) == 0, "fire clear: nothing appears later")
		_fx_combat = null
		_fx_part = null
		_fx_walker = null
	# 5. Pause: no clock, no catch-up.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var paused_one := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(paused_one != null and await wait_fphase(paused_one, P_WINDUP, 6.0), "pause: a windup"):
		var left := float(clock_of(paused_one).call("windup_left"))
		arena.toggle_pause()
		await physics(30)
		check(absf(float(clock_of(paused_one).call("windup_left")) - left) < 0.0001 and fphase(paused_one) == P_WINDUP,
			"pause: the windup clock stands still")
		check(int(pool.call("held_set_count")) == 1, "pause: the warning is held, not dropped")
		arena.toggle_pause()
		await physics(1)
		check(fphase(paused_one) == P_WINDUP, "resume: no catch-up (still in the windup)")
		check(await wait_member(paused_one, "flesh_launches", 1, 1.0), "resume: the throw completes later")
	# 6. The secured finale's combat call: closed, the windup cancelled, no motion.
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var closer := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(closer != null and await wait_fphase(closer, P_WINDUP, 6.0), "close: a windup"):
		arena.combat.cancel_pending_effects()
		check(bool(pool.get("closed")) and fphase(closer) == P_COOLDOWN and int(pool.call("held_set_count")) == 0,
			"secured finale: closed, the windup cancelled")
		var starts := int(closer.get("flesh_starts"))
		var still := true
		for index in range(steps(1.5)):
			await physics_frame
			still = still and flat_speed(closer) < 0.05 and int(closer.call("_terrain_kind_now")) == KIND_NONE
		check(int(closer.get("flesh_starts")) == starts and int(fsnap(closer)["service"]) == SVC_CLOSED,
			"closed (not missing): no new throw, service CLOSED")
		check(still and not bool(closer.call("infects_on_contact")), "closed: no voluntary motion, no legacy contact fallback")
		check(not bool(pool.call("try_begin_warning", closer, 77)) and int(pool.get("refused_after_close")) >= 1,
			"a closed pool refuses every warning")
		arena.combat.close_hostile_attacks()
		check(int(pool.get("closes")) == 1, "close is idempotent")
	# 7. Leaving the tree, RESULT, Restart (fresh arenas).
	var old_pool_id := pool.get_instance_id()
	arena = await new_arena(4808)
	if not require(arena != null, "a second arena"):
		return
	pool = pool_of(arena)
	check(pool.get_instance_id() != old_pool_id and not bool(pool.get("closed")) and int(pool.get("warnings_granted")) == 0,
		"Restart: a fresh, open flesh pool")
	direction = rig_direction(arena, 6.0, true)
	park_wall(arena, direction, WALL_DISTANCE)
	var leaver := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(leaver != null and await wait_fphase(leaver, P_WINDUP, 6.0), "exit: a windup"):
		leaver.get_parent().remove_child(leaver)
		check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0,
			"leaving the tree releases the set")
		check(fphase(leaver) == P_READY and int(leaver.get("flesh_cancels")) == 1, "a windup aborted on exit (no cooldown)")
		leaver.queue_free()
	reset_area(arena)
	await physics(2)
	park_wall(arena, direction, WALL_DISTANCE)
	var last := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(last != null and await wait_fphase(last, P_WINDUP, 6.0), "result: a windup"):
		arena.call("finish_run", false, &"test")
		await frames(3)
		check(bool(pool.get("closed")) and int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0,
			"RESULT: closed, no set, no visible part")
		check(int(last.get("flesh_launches")) == 0, "RESULT: the warning never threw")
	# 8. CANCELLATION TRANSACTION (own arena): a hide listener inside a real
	# travel clear can not re-occupy a set; a nested close leaves nothing.
	arena = await new_arena(4809)
	if not require(arena != null, "a reentry arena"):
		return
	pool = pool_of(arena)
	direction = rig_direction(arena, 6.0, true)
	park_wall(arena, direction, WALL_DISTANCE)
	park_wall(arena, -direction, WALL_DISTANCE)
	var holder := spawn_walker(arena, direction * WALKER_DISTANCE)
	var applicant := spawn_walker(arena, -direction * WALKER_DISTANCE, 0)
	if require(holder != null and applicant != null and await wait_fphase(holder, P_WINDUP, 6.0), "reentry: a held warning"):
		_rx_pool = pool
		_rx_part = pool.call("warning_part", holder, 2)
		_rx_applicant = applicant
		_rx_holder = holder
		_rx_mode = "admit"
		_rx_fired = 0
		_rx_admitted = true
		var blocked_before := int(pool.get("admissions_blocked"))
		_rx_part.visibility_changed.connect(_on_marker_hidden)
		arena.combat.cancel_hostile_for_travel()
		_rx_part.visibility_changed.disconnect(_on_marker_hidden)
		check(_rx_fired == 1 and not _rx_admitted and int(pool.get("admissions_blocked")) > blocked_before,
			"a hide listener inside the travel clear can not occupy a set")
		check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0,
			"the clear returns with every set free and hidden")
		check(_rx_holder_cancels == 1 and int(holder.get("flesh_cancels")) == 1, "a stale re-cancel inside the hide changed nothing")
		check(bool(pool.call("try_begin_warning", applicant, 4242)), "positive control: the same applicant is admitted afterwards")
		pool.call("end_warning", applicant)
		# Nested close: the applicant now becomes visible and throws its own warning.
		applicant.set("flesh_screen_override", 1)
		if require(await wait_fphase(applicant, P_WINDUP, 6.0), "nested close: a second held warning"):
			_rx_part = pool.call("warning_part", applicant, 1)
			_rx_applicant = holder
			_rx_holder = null
			_rx_mode = "nested_close"
			_rx_fired = 0
			_rx_part.visibility_changed.connect(_on_marker_hidden)
			arena.combat.cancel_hostile_for_travel()
			_rx_part.visibility_changed.disconnect(_on_marker_hidden)
			check(_rx_fired == 1 and bool(pool.get("closed")) and not _rx_admitted, "a close nested inside the hide: closed, refused")
			check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0,
				"nothing held or shown after the nested close")
			check(int(applicant.get("flesh_launches")) == 0 and fphase(applicant) != P_WINDUP, "the cancelled warning never threw")
	# Disarm the fixture (nothing may fire in a later section).
	_rx_mode = ""
	_rx_pool = null
	_rx_part = null
	_rx_applicant = null
	_rx_holder = null


# ----------------------------------------------------------------- shield --

func align_shield(arena: Node, ball: Node3D, index: int) -> bool:
	# The orbit PHASE so that shield `index` sits on the ball's line when the
	# ball reaches the orbit radius (same staging as scrap_guardians_gameplay).
	var effect: RefCounted = (arena.passives as Node).get("scrap")
	var hero: Node3D = arena.player
	if effect == null or ball == null:
		return false
	var crossing := -1.0
	var t := float(ball.get("age"))
	while t <= float(ball.get("lob_time")):
		var probe: Vector3 = ball.call("point_at", t)
		if flat(probe, hero.global_position) <= ScrapRules.ORBIT_RADIUS:
			crossing = t
			break
		t += 0.002
	if crossing < 0.0:
		return false
	var at: Vector3 = ball.call("point_at", crossing)
	var angle := atan2(at.z - hero.global_position.z, at.x - hero.global_position.x)
	var count := int(effect.get("shield_total"))
	var phase := angle - TAU * float(index) / float(count) - ScrapRules.angular_speed() * (crossing - float(ball.get("age")))
	effect.set("phase", wrapf(phase, 0.0, TAU))
	return true


func _test_shield() -> void:
	check(fresh_profile(true), "Scrap Guardians bought the genuine way and equipped for the Desert Reaper")
	var arena := await new_arena(4810)
	if not require(arena != null and (arena.passives as Node).get("scrap") != null, "a shield arena"):
		return
	var effect: RefCounted = (arena.passives as Node).get("scrap")
	var pool := pool_of(arena)
	await physics(4)
	var direction := rig_direction(arena, 6.0)
	# 1. A real flesh lob is blocked by a drawn shield.
	arena.run_state.immunity_remaining = 0.0
	arena.run_state.cures = 1
	var shot := await _throw_keep(arena, direction)
	var ball: Node3D = shot.get("ball")
	if require(ball != null and align_shield(arena, ball, 0), "a real lob and an aligned shield"):
		var flight := int((ball.get("context") as RefCounted).get("flight_id"))
		var judged := int(arena.combat.get("flesh_judged"))
		await wait_pool_idle(pool, 1.6)
		check(StringName(last_outcome(pool).get("outcome", &"")) == &"blocked" and int(pool.get("blocked")) == 1,
			"a drawn shield blocked the real flesh lob")
		check(int(effect.get("blocks")) == 1 and int(effect.get("charges")) == 0, "exactly one charge spent")
		var block_entries: Array = effect.call("block_log")
		var first_block: Dictionary = block_entries[0] if block_entries.size() == 1 else {}
		check(block_entries.size() == 1 and int(first_block.get("flight", -1)) == flight, "the block names this very flight")
		check(int(arena.combat.get("flesh_judged")) == judged and int(pool.get("player_contacts")) == 0, "a block never reaches the judge")
		check(int(arena.run_state.cures) == 1 and not bool(arena.run_state.infected), "no cure, no infection from a block")
	arena.run_state.immunity_remaining = 1.0e6
	# 2. A wall in front of the shield: stopped without spending a charge.
	arena = await new_arena(4811)
	if not require(arena != null, "a second shield arena"):
		return
	effect = (arena.passives as Node).get("scrap")
	pool = pool_of(arena)
	await physics(4)
	direction = rig_direction(arena, 6.0)
	var hero: Node3D = arena.player
	park_wall(arena, direction, WALL_DISTANCE)
	var walker := spawn_walker(arena, direction * WALKER_DISTANCE)
	if require(walker != null and await wait_fphase(walker, P_WINDUP, 6.0), "wall case: a windup"):
		# Added AFTER the start's line check (the start was legal).
		# The shield now orbits at 2.2 m. Include its contact envelope so
		# the ball must cross the obstacle before it can touch the shield.
		var before_ring := ScrapRules.ORBIT_RADIUS + ScrapRules.contact_radius(BALL_RADIUS) + 0.25
		add_box(arena, hero.global_position + direction * before_ring + Vector3.UP * 1.5, Vector3(3.0, 3.0, 0.2), direction)
		check(await wait_member(walker, "flesh_launches", 1, 1.0), "wall case: launched")
		var walled := ball_from(pool, walker.get_instance_id())
		if walled != null:
			align_shield(arena, walled, 0)
		await wait_pool_idle(pool, 1.6)
		check(StringName(last_outcome(pool).get("outcome", &"")) == &"wall" and int(pool.get("blocked")) == 0,
			"the wall in front of the shield stopped the ball first")
		check(int(effect.get("charges")) == 1 and int(effect.get("blocks")) == 0, "no charge was spent")


# ------------------------------------------------------------------- load --

func _test_load() -> void:
	var arena := await new_arena(4812)
	if not require(arena != null, "an arena"):
		return
	var pool := pool_of(arena)
	var spawned := 0
	for index in range(240):
		var band := floorf(float(index) / 24.0)
		var ring := 3.0 + band * 1.1
		var angle := TAU * float(index % 24) / 24.0 + band * 0.13
		if spawn_walker(arena, Vector3(cos(angle), 0.0, sin(angle)) * ring) != null:
			spawned += 1
	check(spawned == 240, "240 real Walkers spawned (%d)" % spawned)
	var nodes_before := pool.get_child_count()
	var peak_held := 0
	var peak_total := 0
	var peak_rays := 0
	var rays_last := int(pool.get("start_rays"))
	var unshown := 0
	var started := Time.get_ticks_usec()
	var watched := steps(6.0)
	for index in range(watched):
		await physics_frame
		var held := int(pool.call("held_set_count"))
		peak_held = maxi(peak_held, held)
		peak_total = maxi(peak_total, int(pool.call("active_count")) + int(pool.call("reserved_count")))
		var rays := int(pool.get("start_rays"))
		peak_rays = maxi(peak_rays, rays - rays_last)
		rays_last = rays
		# No invisible warning under load: every held set shows its marker.
		if int(pool.call("visible_warning_parts")) < held * 3:
			unshown += 1
	var elapsed := float(Time.get_ticks_usec() - started) / 1000.0
	var starts := 0
	var reads := 0
	var finite := true
	for enemy: Node in arena.enemies.get_children():
		var body := enemy as Node3D
		finite = finite and body.global_position.is_finite()
		starts += int(body.get("flesh_starts"))
		reads += int(body.get("flesh_contact_reads"))
	print("info: flesh load 240 walkers 6 s wall=%.1f ms starts=%d contact_reads=%d start_rays=%d refused_rays=%d" % [elapsed,
		starts, reads, int(pool.get("start_rays")), int(pool.get("start_rays_refused"))])
	check(peak_held <= 2, "240 Walkers: never more than 2 flesh warnings (peak %d)" % peak_held)
	check(peak_total <= 6 and int(pool.get("max_active")) <= 6, "240 Walkers: flights + reservations <= 6 (peak %d)" % peak_total)
	check(peak_rays <= 4, "240 Walkers: at most 4 start rays per step (peak %d)" % peak_rays)
	check(reads <= spawned * watched, "at most one bounded contact read per actor step (%d)" % reads)
	check(unshown == 0, "every held warning showed all three parts (%d bad steps)" % unshown)
	check(pool.get_child_count() == nodes_before, "the flesh pool never grew under load")
	check(finite, "every position stays finite")
	check(starts > 0, "real crowd jams still produced throws (%d starts)" % starts)
	check(int(arena.run_state.hits_taken) == 0, "the immune player took no hit")
	# Explicit 300 STRESS (the director cap raised for this case only).
	var director: Node = arena.director
	var shipped := int(director.get("max_enemies"))
	check(shipped == 240, "the shipped live cap is 240")
	director.set("max_enemies", 300)
	var extra := 0
	for index in range(60):
		var angle := TAU * float(index) / 60.0
		if spawn_walker(arena, Vector3(cos(angle), 0.0, sin(angle)) * 14.5) != null:
			extra += 1
	check(extra == 60, "stress: 300 live actors (explicit stress value)")
	var stress_held := 0
	var stress_total := 0
	for index in range(steps(2.0)):
		await physics_frame
		stress_held = maxi(stress_held, int(pool.call("held_set_count")))
		stress_total = maxi(stress_total, int(pool.call("active_count")) + int(pool.call("reserved_count")))
	check(stress_held <= 2 and stress_total <= 6, "stress: still <= 2 warnings and <= 6 flights")
	director.set("max_enemies", shipped)
	check(int(director.get("max_enemies")) == 240, "the shipped 240 cap is restored after the stress case")


# --------------------------------------------------------------- infected --

func _test_infected() -> void:
	var arena := await new_arena(4813)
	if not require(arena != null, "an arena"):
		return
	var state: RunState = arena.run_state
	var pool := pool_of(arena)
	var direction := rig_direction(arena, 6.0)
	var shot := await throw_once(arena, direction)
	var ball: Node3D = shot.get("ball")
	if not require(ball != null and await wait_contact(pool, ball, 1.6), "a real ball meets the capsule"):
		return
	state.cures = 0
	state.immunity_remaining = 0.0
	var judged := int(arena.combat.get("flesh_judged"))
	_hit_results.clear()
	await physics(1)
	check(_hit_results.size() == 1 and _hit_results[0] == RunState.HIT_INFECTED, "a real flesh ball starts a real INFECTION")
	check(bool(state.infected) and state.infection_episode == 1, "the infection episode began through the one judge")
	check(int(arena.combat.get("flesh_judged")) == judged + 1, "it came through judge_flesh_hit")
