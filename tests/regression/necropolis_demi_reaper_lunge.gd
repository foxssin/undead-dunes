extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS DEMI-MUTATED REAPER LUNGE: the Reaper's real attack in the REAL
# arena (scenes/run/arena.tscn) with physics running at 60 Hz. Every Reaper is
# spawned through the director (run-bound, like any arrival); most lunges are
# forced along an exact direction through the Reaper's own _start_telegraph,
# so every plant, lane and path is deterministic. MemoryProfileStore leases
# only.
#
#   plant     the telegraph stands still for 0.7 s with the pixel lane of the
#             exact snapshot (warning, then committed), the lunge covers 4 m
#             straight, the recovery stands still for 1 s
#   sidestep  a player who steps aside during the plant is never hit; the
#             heading never follows the player; the recovery still follows
#   hit       a player in the lane is hit ONCE for the authored HP (no
#             infection), even with the immunity reset every step
#   wall      a thin WORLD wall clips the lunge before it (lane included),
#             the body never passes it and no hit reaches the player behind
#             it; a Reaper pinned against a wall starts no telegraph
#   room      in the Necropolis the controller binds the real room: a lunge
#             at the outer wall stops inside the bounds with its margin
#   counter   a strong knockback staggers the plant, a weak one does not;
#             the travel/result cancel ends a lunge; a death mid-lunge frees
#             the attack slot and hides the lane; a new Reaper starts clean
#             and the shared resource is never written
#   natural   off screen it stalks straight in but never telegraphs; full
#             shared attack slots hold it back; on screen it plants towards
#             the player on its own
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_demi_reaper_lunge.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS DEMI REAPER LUNGE checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const REAPER := "res://data/enemies/demi_reaper.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 10101
const RATE := 60
# The shared charge state machine (jackal_enemy.gd JackalState).
const S_APPROACH := 0
const S_CIRCLE := 1
const S_TELEGRAPH := 2
const S_CHARGE := 3
const S_RECOVER := 4
const ATTACK_GROUP := &"charge_attackers"
const CHARGER_GROUP := &"tracked_charge_attackers"
# Authored numbers (data/enemies/demi_reaper.tres).
const PLANT := 0.7
const LUNGE := 4.0
const RECOVERY := 1.0
const DAMAGE := 35.0
const RADIUS := 0.55
const START := Vector3(0.0, 0.0, -4.0)
const AHEAD := Vector3(0.0, 0.0, 1.0)
# Exactly the unconditional checks of each section (no section may pass short).
const SECTION_MINIMUMS := {"plant": 9, "sidestep": 6, "hit": 6, "wall": 10, "room": 6, "counter": 12, "natural": 8}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var store: MemoryProfileStore
var _hits: Array = []
var _shot_serial := 700


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	var saved_rate := Engine.physics_ticks_per_second
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	for entry: Array in [["plant", _test_plant], ["sidestep", _test_sidestep], ["hit", _test_hit], ["wall", _test_wall],
			["room", _test_room], ["counter", _test_counter], ["natural", _test_natural]]:
		begin(String(entry[0]))
		await (entry[1] as Callable).call()
	Engine.physics_ticks_per_second = saved_rate
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS DEMI REAPER LUNGE checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease_earned() -> void:
	# An earned Necropolis (the verified Gravebound Pursuer path, as necropolis_run).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 61)
	run.record_scheduled_boss(61)
	run.record_hunter_victory(61, &"gravebound_pursuer")
	run.abandon()


func new_arena(map_id: StringName = &"desert_dunes") -> Node:
	# A live (unpaused) Endless arena at 60 Hz: no schedule, no hit until a
	# section opens the immunity, no transient actor left from the start.
	paused = false
	Engine.physics_ticks_per_second = RATE
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	root.gui_release_focus()
	await physics(2)
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func place_hero(arena: Node, point: Vector3) -> void:
	var hero: CharacterBody3D = arena.player
	hero.global_position = Vector3(point.x, hero.global_position.y, point.z)
	hero.velocity = Vector3.ZERO


func clear_area(arena: Node) -> void:
	arena.combat.clear_transient_actors(null)
	place_hero(arena, Vector3(0.0, 0.0, 20.0))
	await physics(3)


func spawn_reaper(arena: Node, at: Vector3) -> Node3D:
	# The real director path (run-bound). Off screen and without pursuit, so
	# nothing but the section itself starts an attack.
	var enemy: Node3D = arena.director.spawn_definition(load(REAPER) as EnemyDefinition,
		{"provenance": DamageSource.PROVENANCE_REGULAR, "xp_reward": 0}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("screen_check_override", 0)
	return enemy


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func lane_visible(reaper: Node3D) -> bool:
	var fx: Node = reaper.get("pixel_fx")
	return fx != null and bool(fx.call(&"lane_visible"))


func lane_phase(reaper: Node3D) -> int:
	var fx: Node = reaper.get("pixel_fx")
	return int(fx.call(&"lane_phase")) if fx != null else Art.PHASE_HIDDEN


func lane_length(reaper: Node3D) -> float:
	var lane: MeshInstance3D = reaper.get("lane")
	if lane == null or not (lane.material_override is ShaderMaterial):
		return -1.0
	return float((lane.material_override as ShaderMaterial).get_shader_parameter(&"lane_length"))


func require(nodes: Array, label: String) -> bool:
	for node: Variant in nodes:
		if node == null or not is_instance_valid(node):
			check(false, label)
			return false
	return true


func wall(arena: Node, center: Vector3, thickness: float, width: float) -> StaticBody3D:
	# A real WORLD-layer box across +Z at `center` (feet height).
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, 3.0, thickness)
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = Vector3(center.x, (arena.player as Node3D).global_position.y + 1.5, center.z)
	return body


func _on_hit(result: StringName, source: Node3D) -> void:
	_hits.append([result, source])


func run_lunge(reaper: Node3D, direction: Vector3, on_step: Callable = Callable()) -> Dictionary:
	# Forces the REAL telegraph along `direction` (inside a physics step, so
	# the world probe sees the current space) and samples every physics step
	# until the recovery has ended.
	await physics_frame
	reaper.call("_start_telegraph", direction)
	var origin := reaper.global_position
	var snapshot: Vector3 = reaper.get("charge_direction")
	var facts := {"started": int(reaper.get("state")) == S_TELEGRAPH, "origin": origin, "snapshot": snapshot,
		"telegraph_steps": 0, "plant_drift": 0.0, "lane_warned": lane_phase(reaper) == Art.PHASE_WARNING,
		"lane_length": lane_length(reaper), "lane_lit": false, "charged": false, "path": 0.0, "far": 0.0,
		"heading_changed": false, "recover_steps": 0, "recover_drift": 0.0, "lane_hidden_after": false,
		"recovered": false, "dead": false, "end": origin}
	if not bool(facts["started"]):
		return facts
	var last := origin
	var previous := S_TELEGRAPH
	var recover_from := origin
	for index in range(600):
		await physics_frame
		if not is_instance_valid(reaper) or bool(reaper.get("is_dead")):
			facts["dead"] = true
			break
		var state := int(reaper.get("state"))
		if on_step.is_valid():
			on_step.call(reaper, state)
		var here := reaper.global_position
		if state == S_TELEGRAPH:
			facts["telegraph_steps"] = int(facts["telegraph_steps"]) + 1
			facts["plant_drift"] = maxf(float(facts["plant_drift"]), flat(here, origin))
			facts["lane_warned"] = bool(facts["lane_warned"]) and lane_phase(reaper) == Art.PHASE_WARNING
		elif state == S_CHARGE or (state == S_RECOVER and previous == S_CHARGE):
			# The step that ends a lunge still moved the body (then RECOVER).
			facts["charged"] = true
			facts["path"] = float(facts["path"]) + flat(last, here)
			if state == S_CHARGE and lane_phase(reaper) == Art.PHASE_COMMITTED:
				facts["lane_lit"] = true
			var heading: Vector3 = reaper.get("charge_direction")
			if (heading - snapshot).length() > 0.000001:
				facts["heading_changed"] = true
		if state == S_TELEGRAPH or state == S_CHARGE or state == S_RECOVER:
			facts["far"] = maxf(float(facts["far"]), (here - origin).dot(snapshot))
		if state == S_RECOVER:
			if previous != S_RECOVER:
				recover_from = here
				facts["end"] = here
				facts["lane_hidden_after"] = not lane_visible(reaper)
			facts["recover_steps"] = int(facts["recover_steps"]) + 1
			facts["recover_drift"] = maxf(float(facts["recover_drift"]), flat(here, recover_from))
		elif previous == S_RECOVER:
			facts["recovered"] = true
			break
		last = here
		previous = state
	return facts


func steps_match(steps: int, seconds: float, slack: int) -> bool:
	return absf(float(steps) / float(RATE) - seconds) <= float(slack) / float(RATE) + 0.0001


# ------------------------------------------------------------------ plant --

func _test_plant() -> void:
	var arena: Node = await new_arena()
	await clear_area(arena)
	var reaper := spawn_reaper(arena, START)
	if not require([reaper], "a Reaper spawns"):
		await to_title()
		return
	check(bool(reaper.call("is_run_bound")) and bool(reaper.call("uses_custom_visual")),
		"the director's Reaper is bound to the run and shows its authored visual")
	await physics(1)
	check(is_equal_approx(float(reaper.call("lunge_reach", AHEAD)), LUNGE), "staging: the 4 m path ahead is free of WORLD blockers")
	var facts: Dictionary = await run_lunge(reaper, AHEAD)
	check(bool(facts["started"]) and bool(facts["lane_warned"]) and is_equal_approx(float(facts["lane_length"]), LUNGE),
		"the plant shows the warning lane of the exact 4 m snapshot")
	check(steps_match(int(facts["telegraph_steps"]) + 1, PLANT, 2), "the feet stay planted for 0.7 s (%d steps)"
		% int(facts["telegraph_steps"]))
	check(float(facts["plant_drift"]) < 0.01, "no movement during the plant (%.4f m)" % float(facts["plant_drift"]))
	check(bool(facts["charged"]) and bool(facts["lane_lit"]) and not bool(facts["heading_changed"]),
		"the lunge runs straight along the committed lane")
	check(absf(float(facts["path"]) - LUNGE) <= 0.05 and float(facts["far"]) <= LUNGE + 0.02,
		"it covers the full 4 m and never more (%.3f m)" % float(facts["path"]))
	check(bool(facts["recovered"]) and steps_match(int(facts["recover_steps"]), RECOVERY, 3)
		and float(facts["recover_drift"]) < 0.01, "then it stands still for the 1 s recovery (%d steps)" % int(facts["recover_steps"]))
	check(bool(facts["lane_hidden_after"]) and not reaper.is_in_group(ATTACK_GROUP) and not reaper.is_in_group(CHARGER_GROUP),
		"the lane is gone and no attack slot survives the lunge")
	await to_title()


# --------------------------------------------------------------- sidestep --

func _test_sidestep() -> void:
	var arena: Node = await new_arena()
	if not arena.combat.hit_accepted.is_connected(_on_hit):
		arena.combat.hit_accepted.connect(_on_hit)
	await clear_area(arena)
	var state: RunState = arena.run_state
	var reaper := spawn_reaper(arena, START)
	if not require([reaper], "a Reaper spawns"):
		await to_title()
		return
	place_hero(arena, START + Vector3(0.0, 0.0, 3.2))
	state.immunity_remaining = 0.0
	_hits.clear()
	var hits_before := state.hits_taken
	var hp_before := state.hp
	var stepped := [false]
	var dodge := func(body: Node3D, now: int) -> void:
		# One side-step of 1.6 m halfway through the plant.
		if now == S_TELEGRAPH and not bool(stepped[0]) and float(body.get("state_time")) >= PLANT * 0.5:
			stepped[0] = true
			place_hero(arena, START + Vector3(1.6, 0.0, 3.2))
		state.immunity_remaining = 0.0
	var facts: Dictionary = await run_lunge(reaper, AHEAD, dodge)
	await physics(6)
	state.immunity_remaining = 1.0e6
	check(bool(stepped[0]) and bool(facts["charged"]), "staging: the player stepped aside during the plant, then the lunge ran")
	check(state.hits_taken == hits_before and is_equal_approx(state.hp, hp_before) and _hits.is_empty(),
		"the side-stepped player is never hit")
	check(not bool(facts["heading_changed"]) and (reaper.get("charge_direction") as Vector3) == AHEAD,
		"the heading never follows the player after the lock")
	check(absf(float(facts["path"]) - LUNGE) <= 0.05, "the lunge still runs its full length past the player")
	check(bool(facts["recovered"]) and steps_match(int(facts["recover_steps"]), RECOVERY, 3),
		"a miss still ends in the full 1 s recovery (the punish window)")
	check(int(reaper.get("charge_hits_accepted")) == 0, "the one-hit ledger stayed empty")
	arena.combat.hit_accepted.disconnect(_on_hit)
	await to_title()


# -------------------------------------------------------------------- hit --

func _test_hit() -> void:
	var arena: Node = await new_arena()
	if not arena.combat.hit_accepted.is_connected(_on_hit):
		arena.combat.hit_accepted.connect(_on_hit)
	await clear_area(arena)
	var state: RunState = arena.run_state
	var reaper := spawn_reaper(arena, START)
	if not require([reaper], "a Reaper spawns"):
		await to_title()
		return
	place_hero(arena, START + Vector3(0.0, 0.0, 3.2))
	_hits.clear()
	var hits_before := state.hits_taken
	var hp_before := state.hp
	# The immunity is reopened every step: only the ledger can refuse a second hit.
	var reopen := func(_body: Node3D, _now: int) -> void:
		state.immunity_remaining = 0.0
	state.immunity_remaining = 0.0
	var facts: Dictionary = await run_lunge(reaper, AHEAD, reopen)
	for index in range(30):
		state.immunity_remaining = 0.0
		await physics_frame
	state.immunity_remaining = 1.0e6
	check(bool(facts["charged"]) and state.hits_taken == hits_before + 1, "the player in the lane is hit exactly once")
	check(absf(hp_before - state.hp - DAMAGE) < 0.001, "for the authored %.0f HP" % DAMAGE)
	check(not state.is_infected(), "the lunge never infects")
	check(int(reaper.get("charge_hits_accepted")) == 1, "through the one-hit ledger")
	check(_hits.size() == 1 and (_hits[0] as Array)[1] == reaper and (_hits[0] as Array)[0] == RunState.HIT_DAMAGED,
		"the ONE accepted hit is exactly the Reaper's (damaged)")
	check(reaper.call("current_player_attack") == null and int(reaper.get("state")) != S_CHARGE,
		"no attack is offered after the lunge (planted, recovering and stalking bodies are harmless)")
	arena.combat.hit_accepted.disconnect(_on_hit)
	await to_title()


# ------------------------------------------------------------------- wall --

func _test_wall() -> void:
	var arena: Node = await new_arena()
	await clear_area(arena)
	var state: RunState = arena.run_state
	# A thin real WORLD wall between the Reaper and the player 3 m ahead.
	var player_at := START + Vector3(0.0, 0.0, 3.0)
	var face := player_at.z - 0.45 - 0.011
	var thin := wall(arena, Vector3(0.0, 0.0, face + 0.005), 0.01, 3.0)
	await physics(2)
	var reaper := spawn_reaper(arena, START)
	if not require([reaper], "a Reaper spawns"):
		await to_title()
		return
	place_hero(arena, player_at)
	state.immunity_remaining = 0.0
	var hits_before := state.hits_taken
	var reopen := func(_body: Node3D, _now: int) -> void:
		state.immunity_remaining = 0.0
	var facts: Dictionary = await run_lunge(reaper, AHEAD, reopen)
	await physics(6)
	state.immunity_remaining = 1.0e6
	var snap: Dictionary = reaper.call("reaper_snapshot")
	var expected := (face - START.z) - RADIUS - 0.05
	check(bool(facts["started"]) and int(snap["clipped"]) == 1, "the lunge towards the wall is clipped before the telegraph")
	check(absf(float(snap["last_reach"]) - expected) <= 0.06 and float(snap["last_reach"]) < LUNGE,
		"it ends before the wall face (%.3f m, expected %.3f m)" % [float(snap["last_reach"]), expected])
	check(is_equal_approx(float(facts["lane_length"]), float(snap["last_reach"])), "the lane shows the clipped length, never through the wall")
	check(float(facts["far"]) + START.z + RADIUS <= face + 0.02, "the body never passes the wall face")
	check(state.hits_taken == hits_before, "no hit reaches the player behind the wall")
	check(float(facts["path"]) <= float(snap["last_reach"]) + 0.02, "the path stays within the clipped lunge")
	check((load(REAPER) as EnemyDefinition).charge_attack.charge_distance == LUNGE, "the shared ChargeAttack keeps its 4 m")
	thin.queue_free()
	# A Reaper pinned 0.3 m in front of a wall starts no telegraph at all.
	await clear_area(arena)
	var pinned_at := Vector3(6.0, 0.0, -4.0)
	var close := wall(arena, Vector3(pinned_at.x, 0.0, pinned_at.z + RADIUS + 0.3 + 0.005), 0.01, 3.0)
	await physics(2)
	var pinned := spawn_reaper(arena, pinned_at)
	if not require([pinned], "a pinned Reaper spawns"):
		await to_title()
		return
	place_hero(arena, pinned_at + Vector3(0.0, 0.0, 3.0))
	var pinned_facts: Dictionary = await run_lunge(pinned, AHEAD)
	var pinned_snap: Dictionary = pinned.call("reaper_snapshot")
	check(not bool(pinned_facts["started"]) and int(pinned_snap["refused"]) == 1 and int(pinned_snap["telegraphs"]) == 0,
		"pinned: refused, no telegraph")
	check(not lane_visible(pinned) and pinned.call("get_charge_attack") == null and not pinned.is_in_group(ATTACK_GROUP),
		"pinned: no lane, no frozen attack, no slot")
	check(float(pinned.call("lunge_reach", Vector3(-1.0, 0.0, 0.0))) >= LUNGE - 0.001, "the free side still allows the full lunge")
	close.queue_free()
	await to_title()


# ------------------------------------------------------------------- room --

func _test_room() -> void:
	lease_earned()
	var arena: Node = await new_arena(&"necropolis")
	var point := Vector3(-44.0, 0.05, 6.0)
	check(arena.demi_reapers != null and AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), point, 1.0),
		"staging: the Necropolis composes the controller; the point by the west wall is open floor")
	place_hero(arena, Vector3(-38.0, 0.0, 12.0))
	var reaper: Node3D = arena.demi_reapers.spawn_reaper(float(arena.elapsed_time), point)
	if not require([reaper], "the controller places a Reaper by the west wall"):
		await to_title()
		return
	reaper.set("movement_speed", 0.0)
	reaper.set("screen_check_override", 0)
	check(reaper.get("room") == ROOM, "the controller bound the real room")
	var facts: Dictionary = await run_lunge(reaper, Vector3(-1.0, 0.0, 0.0))
	var snap: Dictionary = reaper.call("reaper_snapshot")
	var start_x: float = (facts["origin"] as Vector3).x
	var expected := (start_x - ROOM.position.x) - RADIUS - 0.4
	check(bool(facts["charged"]) and int(snap["clipped"]) == 1 and absf(float(snap["last_reach"]) - expected) <= 0.06,
		"the lunge at the outer wall is clipped to the room margin (%.3f m)" % float(snap["last_reach"]))
	var end: Vector3 = facts["end"]
	check(AreaBounds.contains(ROOM, end, RADIUS) and end.x >= ROOM.position.x + RADIUS + 0.4 - 0.06,
		"the body stops inside the bounds (x %.3f)" % end.x)
	check(is_equal_approx(float(facts["lane_length"]), float(snap["last_reach"])), "the lane never reaches past the room")
	check(bool(facts["recovered"]), "it recovers normally afterwards")
	await to_title()


# ---------------------------------------------------------------- counter --

func _test_counter() -> void:
	var arena: Node = await new_arena()
	await clear_area(arena)
	place_hero(arena, Vector3(0.0, 0.0, 20.0))
	# A weak knockback does not cancel the plant; a strong one staggers it.
	var reaper := spawn_reaper(arena, START)
	if not require([reaper], "a Reaper spawns"):
		await to_title()
		return
	await physics_frame
	reaper.call("_start_telegraph", AHEAD)
	await physics(10)
	reaper.call("apply_knockback", Vector3(0.0, 0.0, -1.0), 1.0)
	check(int(reaper.get("state")) == S_TELEGRAPH and int(reaper.get("staggers")) == 0, "a weak knockback leaves the plant running")
	reaper.call("apply_knockback", Vector3(0.0, 0.0, -1.0), 12.0)
	check(int(reaper.get("state")) == S_RECOVER and int(reaper.get("staggers")) == 1, "a strong knockback staggers it into RECOVER")
	check(reaper.call("current_player_attack") == null and not lane_visible(reaper) and not reaper.is_in_group(ATTACK_GROUP),
		"the stagger offers no hit, hides the lane and frees the slot")
	# The travel / result cancel ends a running lunge.
	await clear_area(arena)
	place_hero(arena, Vector3(0.0, 0.0, 20.0))
	var cancelled := spawn_reaper(arena, START)
	if not require([cancelled], "a second Reaper spawns"):
		await to_title()
		return
	await physics_frame
	cancelled.call("_start_telegraph", AHEAD)
	for index in range(120):
		await physics_frame
		if int(cancelled.get("state")) == S_CHARGE:
			break
	check(int(cancelled.get("state")) == S_CHARGE and cancelled.is_in_group(CHARGER_GROUP), "staging: the lunge is running")
	cancelled.call("cancel_tracked_charge")
	check(int(cancelled.get("state")) == S_RECOVER and cancelled.call("current_player_attack") == null
		and not cancelled.is_in_group(CHARGER_GROUP) and not cancelled.is_in_group(ATTACK_GROUP),
		"the cancel ends it in RECOVER with nothing left to hit")
	# A death mid-lunge.
	await clear_area(arena)
	place_hero(arena, Vector3(0.0, 0.0, 20.0))
	var doomed := spawn_reaper(arena, START)
	if not require([doomed], "a third Reaper spawns"):
		await to_title()
		return
	await physics_frame
	doomed.call("_start_telegraph", AHEAD)
	for index in range(120):
		await physics_frame
		if int(doomed.get("state")) == S_CHARGE:
			break
	check(int(doomed.get("state")) == S_CHARGE, "staging: the third lunge is running")
	_shot_serial += 1
	var id: int = arena.player.get_instance_id()
	doomed.take_provenanced_hit(float(doomed.get("health")) + 1.0, HitProvenance.new(CombatTeam.PLAYER, id,
		DamageSource.PROJECTILE, &"pistol", &"primary_shot", _shot_serial, _shot_serial, CombatTeam.PLAYER, id))
	check(bool(doomed.get("is_dead")) and doomed.call("current_player_attack") == null, "shot dead mid-lunge: no hit offered")
	check(not lane_visible(doomed) and not doomed.is_in_group(ATTACK_GROUP) and not doomed.is_in_group(CHARGER_GROUP),
		"the lane is hidden and both attack groups are left at once")
	# A fresh Reaper after the clear-up starts clean.
	await clear_area(arena)
	var standing := 0
	for body in arena.enemies.get_children():
		if not bool(body.get("is_dead")):
			standing += 1
	check(standing == 0 and get_nodes_in_group(ATTACK_GROUP).is_empty(),
		"the clear-up leaves no living Reaper and no attack slot")
	var fresh := spawn_reaper(arena, START)
	if not require([fresh], "a fresh Reaper spawns"):
		await to_title()
		return
	var snap: Dictionary = fresh.call("reaper_snapshot")
	check(int(snap["state"]) == S_APPROACH and int(snap["telegraphs"]) == 0 and int(snap["hits"]) == 0,
		"the fresh Reaper starts approaching with clean counters")
	check(is_equal_approx(float(snap["lunge"]), LUNGE) and is_equal_approx(float(snap["nominal_lunge"]), LUNGE),
		"its own lunge is the full 4 m again")
	var copy: ChargeAttack = fresh.get("attack")
	check(not copy.tracking_enabled and not copy.infects and copy != (load(REAPER) as EnemyDefinition).charge_attack,
		"tracking and infection are forced off on its private copy")
	await to_title()


# ---------------------------------------------------------------- natural --

func _test_natural() -> void:
	var arena: Node = await new_arena()
	await clear_area(arena)
	var reaper := spawn_reaper(arena, START)
	if not require([reaper], "a Reaper spawns"):
		await to_title()
		return
	reaper.set("movement_speed", 3.6)
	place_hero(arena, START + Vector3(0.0, 0.0, 8.0))
	await physics(1)
	check(is_equal_approx(float(reaper.call("lunge_reach", AHEAD)), LUNGE), "staging: the corridor ahead is free of WORLD blockers")
	# Off screen: it closes in straight and stands, but never telegraphs.
	await physics(RATE * 3)
	var hero: Vector3 = arena.player.global_position
	var gap := flat(reaper.global_position, hero)
	check(int(reaper.get("telegraphs_started")) == 0 and int(reaper.get("state")) == S_CIRCLE,
		"off screen it never telegraphs, even within reach")
	check(gap >= 3.3 and gap <= 4.2 and absf(reaper.global_position.x - START.x) < 0.3,
		"it stalked straight in to its plant distance (%.2f m), no orbit" % gap)
	# On screen with every shared attack slot taken: still no telegraph.
	var holders: Array[Node] = []
	for index in range(3):
		var holder := Node.new()
		arena.add_child(holder)
		holder.add_to_group(ATTACK_GROUP)
		holders.append(holder)
	reaper.set("screen_check_override", 1)
	await physics(90)
	check(int(reaper.get("telegraphs_started")) == 0, "full shared charge slots hold the telegraph back")
	for holder in holders:
		holder.queue_free()
	await physics(1)
	# A free slot: it plants towards the player on its own.
	var toward := Vector3.ZERO
	var origin := Vector3.ZERO
	var planted := true
	var seen := false
	for index in range(RATE * 2):
		await physics_frame
		if int(reaper.get("state")) == S_TELEGRAPH:
			if not seen:
				seen = true
				origin = reaper.global_position
				toward = (arena.player.global_position - origin)
				toward.y = 0.0
				toward = toward.normalized()
			planted = planted and flat(reaper.global_position, origin) < 0.01
		elif seen:
			break
	check(seen and int(reaper.get("telegraphs_started")) == 1, "on screen with a free slot it telegraphs by itself")
	check(seen and (reaper.get("charge_direction") as Vector3).dot(toward) > 0.99, "the planted lane points at the player")
	check(seen and planted, "its feet stay planted for the whole warning")
	check(arena.run_state.hits_taken == 0, "the immune staging player took no hit from the natural lunge")
	await to_title()
