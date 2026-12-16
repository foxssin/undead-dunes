extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS PROCESSION HORDE: capacity, placement and interruptions of the
# Endless horde in the REAL arena (scenes/run/arena.tscn) serving the
# Necropolis, MemoryProfileStore leases only. The tree stays paused and every
# run frame is an explicit Arena.advance_frame() step. The Necromancer and
# Reaper controllers are switched off here so capacity numbers are exact
# (their shared pause is covered by necropolis_horde.gd).
#
#   capacity       a near-full cap: the muster holds arrivals, never evicts,
#                  and starts the full wave once room appears; a muster that
#                  times out starts a smaller wave or defers; three deferrals
#                  decline the chance and rolling waits one interval; the
#                  hard cap holds on every frame
#   placement      near the north wall only the open side is chosen; at the
#                  wall no formation is viable (deferred, nothing held);
#                  scenery, walls and the player are refused; points close to
#                  a player who walked into the formation are skipped and the
#                  remainder is released
#   interruptions  a boss during the warning cancels it (cancel cooldown); a
#                  foreign arrival hold ends a muster and the chance waits; a
#                  boss during the rush keeps the arrived Walkers (full
#                  cooldown)
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_horde_capacity.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS HORDE CAPACITY checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 8231
const STEP := 0.1
const CENTER := Vector3(0, 0.05, 0)
const OWNER := &"necropolis_horde"
const TEST_OWNER := &"horde_capacity_test"
const WAVE_META := &"procession_wave"
const FILLER_META := &"horde_test_filler"
const NEAR_FULL_CAP := 140
const IDLE := 0
const MUSTER := 1
const WARNING := 2
const RUSH := 3
const ABOVE := -1
const BELOW := 1
# Exactly the unconditional checks of each section (no section may pass short).
const SECTION_MINIMUMS := {"capacity": 21, "placement": 13, "interruptions": 12}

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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_capacity()
	await _test_placement()
	await _test_interruptions()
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
	print("NECROPOLIS HORDE CAPACITY checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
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


func horde_arena(at: Vector3 = CENTER, cap: int = -1) -> Node:
	# A paused Endless Necropolis arena at 700 s: the boss schedule pushed far
	# away, the director's schedule ON with zero ordinary income, Necromancers
	# and Reapers off, the player at `at`, an optional lower live cap.
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"necropolis"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	root.gui_release_focus()
	paused = true
	arena.run_state.immunity_remaining = 1.0e6
	arena.bosses.schedule.next_event_time = 1.0e6
	arena.director.spawning_enabled = true
	arena.director.set_timeline_pressure(false, 0.0)
	arena.necromancers.enabled = false
	arena.demi_reapers.enabled = false
	# Whatever arrived during the start-up frames leaves (exact capacity).
	for enemy in arena.enemies.get_children():
		arena.enemies.remove_child(enemy)
		enemy.queue_free()
	if cap > 0:
		arena.director.max_enemies = cap
	arena.elapsed_time = 700.0
	arena.player.global_position = Vector3(at.x, CENTER.y, at.z)
	return arena


func fill(arena: Node, count: int) -> Array[Node3D]:
	# Ordinary filler Walkers along the west wall, far from every formation
	# of a player at the centre (they stand still: the tree is paused).
	var made: Array[Node3D] = []
	var definition := load(WALKER) as EnemyDefinition
	for index in range(count):
		var point := Vector3(-44.0 + float(index % 8) * 1.2, CENTER.y, -38.0 + float(floori(index / 8.0)) * 1.9)
		var walker: Node3D = arena.director.spawn_definition(definition, {}, point)
		if walker == null:
			break
		walker.set_meta(FILLER_META, true)
		made.append(walker)
	return made


func intact(nodes: Array[Node3D]) -> bool:
	# Every filler still stands (nothing was evicted for the horde).
	for node in nodes:
		if not is_instance_valid(node) or not node.is_inside_tree() or bool(node.get("is_dead")):
			return false
	return true


func remove(nodes: Array[Node3D], count: int) -> void:
	# Attrition: kills / distance cleanup free slots (the test's stand-in).
	for index in range(mini(count, nodes.size())):
		var node: Node3D = nodes.pop_back()
		node.get_parent().remove_child(node)
		node.queue_free()


func horde_walkers(arena: Node) -> int:
	var count := 0
	for enemy in arena.enemies.get_children():
		if enemy.has_meta(WAVE_META) and not bool(enemy.get("is_dead")):
			count += 1
	return count


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func run_for(arena: Node, seconds: float) -> bool:
	# Advances whole frames; false (and a failure) if the hard cap was ever
	# exceeded on the way.
	var within := true
	for index in range(roundi(seconds / STEP)):
		if int(arena.flow_state) != FLOW_PLAYING:
			break
		arena.advance_frame(STEP)
		within = within and int(arena.director.live_enemy_count()) <= int(arena.director.max_enemies)
	return within


func run_until(arena: Node, wanted: int, limit: int) -> int:
	var count := 0
	while int(arena.horde.state) != wanted and count < limit and int(arena.flow_state) == FLOW_PLAYING:
		arena.advance_frame(STEP)
		count += 1
	return count


# --------------------------------------------------------------- capacity --

func _test_capacity() -> void:
	begin("capacity")
	lease_earned()
	# Room appears during the muster: the full wave starts, nothing evicted.
	var arena: Node = await horde_arena(CENTER, NEAR_FULL_CAP)
	var horde: Node = arena.horde
	var fillers := fill(arena, 120)
	check(fillers.size() == 120 and int(horde.free_ordinary_slots()) == 20, "staging: 120 of 140 live, 20 free")
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	check(int(horde.state) == MUSTER and bool(arena.director.is_arrival_held(OWNER))
		and int(arena.director.reserved_slots(OWNER)) == 0, "too little room: a muster holds arrivals, nothing reserved")
	check(String(arena.call("_necromancer_pause_reason")) == "arrival_hold" and String(arena.hud.get_timed_text()) == ""
		and int(horde.visible_standards()) == 0, "the muster pauses the Necromancers' window and shows no warning yet")
	check(run_for(arena, 1.0) and int(horde.state) == MUSTER and intact(fillers) and fillers.size() == 120,
		"the muster waits and evicts nobody")
	remove(fillers, 90)
	arena.advance_frame(STEP)
	check(int(horde.state) == WARNING and int(arena.director.reserved_slots(OWNER)) == 100,
		"room appeared: the full wave of 100 is reserved")
	run_until(arena, RUSH, 40)
	check(run_for(arena, 6.0), "the rush stays within the hard cap of %d" % NEAR_FULL_CAP)
	check(horde_walkers(arena) == 100 and int(horde.state) == IDLE and intact(fillers),
		"100 Walkers arrived beside the 30 untouched fillers")
	check(float(horde.longest_hold) <= 12.0 + 0.4, "muster + warning + rush stayed bounded (%.1f s)" % float(horde.longest_hold))
	await to_title()
	# The muster times out with room for a smaller wave.
	arena = await horde_arena(CENTER, NEAR_FULL_CAP)
	horde = arena.horde
	fillers = fill(arena, 85)
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	check(int(horde.state) == MUSTER and int(horde.free_ordinary_slots()) == 55, "staging: a muster with 55 free")
	var muster_frames := run_until(arena, WARNING, 80)
	check(muster_frames >= 48 and muster_frames <= 52, "the muster ends after its 5 s bound (%d frames)" % muster_frames)
	check(int(horde.state) == WARNING and int(arena.director.reserved_slots(OWNER)) == 55 and horde.points.size() == 55,
		"a smaller wave of exactly the free 55 is reserved")
	check(run_for(arena, 8.0) and horde_walkers(arena) == 55 and intact(fillers) and int(horde.state) == IDLE,
		"55 Walkers arrive, every filler stands, the cap holds")
	# Frame quantization: each of the three phases may end one 0.1 s frame late.
	check(float(horde.longest_hold) >= 11.9 and float(horde.longest_hold) <= 12.0 + 0.4,
		"the full pressure window is about 12 s (%.1f s)" % float(horde.longest_hold))
	await to_title()
	# No room at all: deferrals, then the chance is declined.
	arena = await horde_arena(CENTER, NEAR_FULL_CAP)
	horde = arena.horde
	fillers = fill(arena, 130)
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	run_until(arena, IDLE, 80)
	check(int(horde.deferred_capacity) == 1 and not bool(arena.director.is_arrival_held())
		and int(arena.director.reserved_slots(OWNER)) == 0, "10 free < 30: deferred, hold and reservation released")
	check(bool(horde.timer.is_pending()) and intact(fillers) and int(arena.director.live_enemy_count()) == 130,
		"the chance waits; all 130 actors stand")
	check(run_for(arena, 7.5) and int(horde.musters) == 1, "no new muster during the 8 s retry gap")
	run_for(arena, 1.0)
	check(int(horde.musters) == 2 and int(horde.state) == MUSTER, "the retry musters again")
	run_until(arena, IDLE, 80)
	run_for(arena, 8.1)
	run_until(arena, IDLE, 80)
	check(int(horde.deferrals) == 3 and int(horde.declines) == 1 and bool(horde.timer.is_waiting())
		and int(horde.hordes_started) == 0, "three deferrals decline the chance")
	var rolls := int(horde.timer.rolls)
	run_for(arena, 29.0)
	check(int(horde.timer.rolls) == rolls and int(horde.musters) == 3, "rolling waits one 30 s interval")
	run_for(arena, 1.5)
	check(int(horde.timer.rolls) == rolls + 1, "then rolls again")
	check(intact(fillers) and int(horde.walkers_spawned) == 0, "no filler was ever evicted and no Walker forced in")
	await to_title()


# -------------------------------------------------------------- placement --

func _test_placement() -> void:
	begin("placement")
	lease_earned()
	var wall: Node = await horde_arena(Vector3(0, 0.05, -38.0))
	var horde: Node = wall.horde
	var feet: Vector3 = wall.player.global_position
	check(horde.formation_points(feet, ABOVE).is_empty() and not bool(horde.has_escape(feet, BELOW))
		and horde.choose_formation(feet, 100).is_empty(), "at the north wall neither side is viable")
	horde.debug_force_ready()
	wall.advance_frame(STEP)
	check(int(horde.deferred_formation) == 1 and int(horde.state) == IDLE and not bool(wall.director.is_arrival_held())
		and int(wall.director.reserved_slots(OWNER)) == 0 and String(wall.hud.get_timed_text()) == "",
		"no viable formation: deferred, nothing held, reserved or shown")
	await to_title()
	var near: Node = await horde_arena(Vector3(0, 0.05, -30.0))
	horde = near.horde
	feet = near.player.global_position
	var above: Array = horde.formation_points(feet, ABOVE)
	var below: Array = horde.formation_points(feet, BELOW)
	check(above.size() < below.size() and int(horde.choose_formation(feet, 100).get("side", 0)) == BELOW,
		"near the north wall the open side is chosen (above %d, below %d)" % [above.size(), below.size()])
	horde.debug_force_ready()
	near.advance_frame(STEP)
	var southward: bool = int(horde.side) == BELOW and not horde.points.is_empty()
	for point: Vector3 in horde.points:
		if point.z <= feet.z:
			southward = false
	check(int(horde.state) == WARNING and southward, "the warning comes from below, every point south of the player")
	var standards_ok := int(horde.visible_standards()) == 3
	for position: Vector3 in horde.standard_positions():
		if position.z <= feet.z or not AreaBounds.contains(ROOM, position, 0.9):
			standards_ok = false
	check(standards_ok and String(near.hud.get_timed_text()).contains("PROCESSION FROM BELOW"),
		"standards and banner name the side below")
	await to_title()
	var arena: Node = await horde_arena(CENTER)
	horde = arena.horde
	feet = arena.player.global_position
	var blocked: Array = arena.areas.get_blocked_zones()
	var largest := Rect2()
	for item: Variant in blocked:
		if item is Rect2 and (item as Rect2).get_area() > largest.get_area():
			largest = item
	var inside := largest.get_center()
	check(largest.has_area() and not bool(horde.is_safe_spawn(Vector3(inside.x, feet.y, inside.y))),
		"a point inside solid scenery is refused")
	check(not bool(horde.is_safe_spawn(Vector3(60.0, feet.y, 0.0))) and not bool(horde.is_safe_spawn(Vector3(0.0, feet.y, -42.5))),
		"points outside or at the walls are refused")
	check(not bool(horde.is_safe_spawn(feet + Vector3(3.0, 0.0, 0.0))), "a point beside the player is refused")
	var clean := true
	var both: Array = []
	both.append_array(horde.formation_points(feet, ABOVE))
	both.append_array(horde.formation_points(feet, BELOW))
	for point: Vector3 in both:
		if not AreaBounds.contains(ROOM, point, 1.5) or not AreaBounds.is_clear(blocked, point, 1.2):
			clean = false
	check(clean and both.size() >= 100 and bool(horde.is_safe_spawn(both[0])),
		"every candidate on both sides is inside the walls and off the scenery (%d)" % both.size())
	# The player walks into the formation during the warning.
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	check(int(horde.state) == WARNING and horde.points.size() == 100, "staging: a full warning")
	var into := Vector3(feet.x, feet.y, feet.z + float(horde.side) * 21.0)
	arena.player.global_position = into
	run_until(arena, RUSH, 40)
	run_for(arena, 1.5)
	var close := 0
	for enemy in arena.enemies.get_children():
		if enemy.has_meta(WAVE_META) and Vector2(enemy.global_position.x - into.x, enemy.global_position.z - into.z).length() < 9.0:
			close += 1
	check(int(horde.spawns_skipped) > 0 and close == 0, "points near the player's NEW position are skipped (%d)" % int(horde.spawns_skipped))
	check(int(horde.walkers_spawned) + int(horde.spawns_skipped) + int(horde.spawns_refused) == 100
		and int(arena.director.reserved_slots(OWNER)) == 0, "every point is accounted for; the unused remainder is released")
	check(bool(arena.director.is_arrival_held(OWNER)) and int(horde.state) == RUSH, "the hold still covers the rush")
	await to_title()


# ----------------------------------------------------------- interruptions --

func _test_interruptions() -> void:
	begin("interruptions")
	lease_earned()
	# A boss during the warning.
	var arena: Node = await horde_arena(CENTER)
	var horde: Node = arena.horde
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	check(int(horde.state) == WARNING, "staging: a warning")
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	arena.advance_frame(STEP)
	check(bool(arena.bosses.is_event_active()) and int(horde.state) == IDLE and int(horde.cancellations) == 1,
		"the boss event cancels the warning on its first frame")
	check(not bool(arena.director.is_arrival_held(OWNER)) and int(arena.director.reserved_slots(OWNER)) == 0
		and int(horde.visible_standards()) == 0 and String(arena.hud.get_timed_text()) == "" and horde_walkers(arena) == 0,
		"hold, reservation, standards and banner are gone; no Walker arrived")
	var wait := float(horde.get("_cooldown_until")) - float(arena.elapsed_time)
	check(bool(horde.timer.is_consumed()) and wait > 29.0 and wait <= 30.01 and not bool(horde.debug_force_ready()),
		"a cancelled warning waits the 30 s cancel cooldown (%.1f)" % wait)
	await to_title()
	# A foreign arrival hold during the muster.
	arena = await horde_arena(CENTER, NEAR_FULL_CAP)
	horde = arena.horde
	var fillers := fill(arena, 120)
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	check(int(horde.state) == MUSTER, "staging: a muster")
	arena.director.set_arrival_hold(TEST_OWNER, true)
	arena.advance_frame(STEP)
	check(int(horde.state) == IDLE and not bool(arena.director.is_arrival_held(OWNER))
		and bool(arena.director.is_arrival_held(TEST_OWNER)) and bool(horde.timer.is_pending()),
		"another owner's hold ends the muster; the accepted chance waits")
	run_for(arena, 2.0)
	check(int(horde.musters) == 1 and int(horde.state) == IDLE and String(horde.last_block) == "arrival_hold",
		"nothing restarts while the foreign hold lasts")
	arena.director.release_owner(TEST_OWNER)
	arena.advance_frame(STEP)
	check(int(horde.musters) == 2 and int(horde.state) == MUSTER and intact(fillers), "released: the muster resumes")
	await to_title()
	# A boss during the rush.
	arena = await horde_arena(CENTER)
	horde = arena.horde
	horde.debug_force_ready()
	arena.advance_frame(STEP)
	run_until(arena, RUSH, 40)
	check(int(horde.state) == RUSH and horde_walkers(arena) == 12, "staging: the rush brought its first 12")
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	arena.advance_frame(STEP)
	check(int(horde.state) == IDLE and horde_walkers(arena) == 12 and int(horde.last_wave_size) == 12,
		"the boss ends the rush; the 12 arrived Walkers stay")
	check(not bool(arena.director.is_arrival_held(OWNER)) and int(arena.director.reserved_slots(OWNER)) == 0,
		"hold and unused reservation are released at once")
	wait = float(horde.get("_cooldown_until")) - float(arena.elapsed_time)
	check(wait > 119.0 and wait <= 120.01, "a rush that brought Walkers counts: full cooldown (%.1f)" % wait)
	await to_title()
