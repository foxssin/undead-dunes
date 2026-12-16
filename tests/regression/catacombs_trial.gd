extends SceneTree

# ---------------------------------------------------------------------------
# CATACOMBS TRIAL: the optional Necropolis Catacombs on the REAL arena
# (scenes/run/arena.tscn) of an EARNED Necropolis (the verified progression
# path, MemoryProfileStore leases only; never a hotwired map). Every arena,
# encounter and enemy is reached by path at runtime through Node / Variant.
#
#   layout   the authored room (scenes/areas/catacombs_area.tscn) passes its
#            physical contract for data/areas/catacombs.tres: central crypt,
#            crypt braziers, tombs and beacons are paired solids, the supplied
#            crypt stairs and braziers are placed, torchlight is grouped; a
#            moved solid (phantom obstacle) and a foreign definition are
#            refused
#   entry    Endless Necropolis: the entrance is bound with its own seeded
#            timer (210 s on the run clock), registers the Catacombs area of
#            THIS run only, rolls nothing before its earliest time
#   site     the reveal waits while a regular boss is due within the whole
#            trial window (73 s) and is free beyond it; a forced chance
#            reveals the crypt stairs on a loop road, off the
#            scenery, away from the player and every reserved space; it holds
#            the shared spacing (the Sarcophagus waits); out of reach and a
#            boss due before the trial could end refuse the descent (nothing
#            travels, the lifetime waits); an ignored site fades, releases
#            the spacing and the Sarcophagus may appear after the 45 s gap
#   descend  a deliberate interaction starts the real AREA_TRAVEL: the
#            Catacombs scene replaces the Necropolis visual, the player lands
#            on the arrival point, Necropolis actors are cleared; the horde,
#            the world Necromancers / Reapers and the regular boss are held;
#            floor, crypt and walls collide
#   trial    3 s intro without spawns, then 60 active s: pause and repeated
#            menus freeze the clock; the waves escalate (Walkers, Runners,
#            Reapers, ONE Necromancer with telegraphed graves) inside every
#            cap, at most two ordinary arrivals per frame, never next to the
#            player, only inside the room and off its solids; a kill is
#            refilled without exceeding the wave target; no debug skip; at
#            59.5 s no reward exists yet and the boss, schedule, horde and
#            world Necromancer holds still stand
#   return   the clock ends the trial: the real travel brings the player back
#            beside the stairs, every Catacombs actor and grave is gone, the
#            ordinary schedule is restored, ONE chest is reserved (trial
#            claim only), the milestone counts once, the site is spent, the
#            spacing is released and a later site gets its fair chance
#   payout   opening the chest pays 100 Coins and 2 Skill Points once
#   death    a run lost below ends the trial: no chest, claim, milestone or
#            counter, graves cancelled, status cleared, spacing released
#   guards   the Desert and Survive 5 Min never bind or register the
#            Catacombs; scripted travel refuses unknown, current, invalid or
#            boss-blocked destinations; a boss event refuses the descent
#   failure  a failed load of the Catacombs scene rolls back: the player
#            stays, the stairs collapse for the run, the spacing is released
#   strings  every new player text exists in EN, DE and PL
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/catacombs_trial.gd
# Prints "SECTION <name> checks=N" and "CATACOMBS TRIAL checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CATACOMBS_SCENE := "res://scenes/areas/catacombs_area.tscn"
const CATACOMBS_DEFINITION := "res://data/areas/catacombs.tres"
const NECROPOLIS_DEFINITION := "res://data/areas/necropolis.tres"
const STAIRS_SCENE := "res://scenes/areas/necropolis/crypt_stairs.tscn"
const BRAZIER_SCENE := "res://scenes/areas/necropolis/crypt_brazier.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const FLOW_AREA_TRAVEL := 6
const FLOW_REVEAL := 11
const CHEST_PENDING := 0
const SEED := 5151
const NECROPOLIS_ROOM := Rect2(-48, -43, 96, 86)
const CATACOMBS_ROOM := Rect2(-40, 2370, 80, 60)
const CATACOMBS_ARRIVAL := Vector2(0, 2419)
const CHEST_KEY := "encounter:catacombs_trial_cleared"
const MILESTONE_KEY := "catacombs_trial_cleared|"
const LOOP_POINTS := [Vector2(-29, -10), Vector2(-29, 0), Vector2(-29, 10), Vector2(-15, -20), Vector2(-15, 20),
	Vector2(29, -10), Vector2(29, 0), Vector2(29, 10), Vector2(15, -20), Vector2(15, 20)]
const TRIAL_IDS := [&"walker", &"runner", &"demi_reaper", &"necromancer"]
# Live ordinary target, Reaper cap and Necromancer cap per wave (the shipped table).
const WAVE_LIVE := [12, 16, 20, 24]
const WAVE_REAPERS := [0, 1, 1, 2]
const NEW_TEXTS := [
	"The Catacombs", "Crypt Stairs", "Descend", "Crypt stairs have opened. Follow the beam to the Catacombs.",
	"The crypt stairs sink back into the earth.", "Survive {seconds}s below. No way back until it ends.",
	"A boss is near. The crypt stays shut for now.", "The crypt will not open right now.",
	"The crypt stairs collapsed. The Catacombs are lost.", "Survive the Catacombs first.",
	"Survive {seconds} seconds in the Catacombs!", "The Catacombs: survive {seconds}s. The dead wake in {count}s.",
	"Survive the Catacombs: {seconds}s - wave {wave}/{waves}", "Catacombs wave {wave}/{waves}: the dead grow restless.",
	"A Necromancer stirs in the dark!", "Catacombs survived! Climbing back up...",
	"Catacombs survived! A reward chest appeared beside you.",
]
const SECTION_MINIMUMS := {
	"layout": 9, "entry": 8, "site": 11, "descend": 13, "trial": 16, "return": 16, "payout": 5, "death": 9,
	"guards": 11, "failure": 6, "strings": 3,
}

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
	_test_layout()
	await _test_entry()
	await _test_site()
	await _test_full_trial()
	await _test_death()
	await _test_guards()
	await _test_failure()
	_test_strings()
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
	print("CATACOMBS TRIAL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease() -> void:
	# The verified service path that earns the Necropolis (see necropolis_run.gd).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 61)
	run.record_scheduled_boss(61)
	run.record_hunter_victory(61, &"gravebound_pursuer")
	run.abandon()


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func steps(arena: Node, seconds: float, step: float = 0.1) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func settle_travel(arena: Node) -> void:
	# The fade is 0 s: the deferred swap and fade-in run within a few frames;
	# the PLAYING entry unpauses the tree, so the suite pauses it again.
	for attempt in range(12):
		await frames(1)
		if int(arena.flow_state) != FLOW_AREA_TRAVEL:
			break
	paused = true


func site_of(arena: Node, node_name: String) -> Node:
	return arena.get_node_or_null("Encounters/" + node_name)


func info(site: Node) -> Dictionary:
	var data: Dictionary = site.call("snapshot")
	return data


func phase_name(site: Node) -> String:
	return String(info(site).get("phase", ""))


func trial_name(site: Node) -> String:
	return String(info(site).get("trial", ""))


func reveal(arena: Node, site: Node) -> bool:
	# The real reveal path after a forced chance (placement, blockers, spacing).
	paused = true
	var forced: bool = site.call("debug_force_ready")
	arena.advance_frame(0.05)
	return forced and phase_name(site) == "REVEALED"


func approach(arena: Node, site: Node) -> void:
	var point: Vector3 = site.get("site_point")
	arena.player.global_position = Vector3(point.x, 0.05, point.z + 1.6)
	root.gui_release_focus()


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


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


func count_key(arena: Node, key: String) -> int:
	var count := 0
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")) == key:
			count += 1
	return count


func enemy_id(enemy: Node) -> StringName:
	var definition: Resource = enemy.get("definition")
	return StringName(definition.get("id")) if definition != null else &""


func enter_catacombs(arena: Node) -> Node:
	# Reveal the stairs, step onto them and descend through the real travel.
	var site := site_of(arena, "Catacombs")
	if site == null or not reveal(arena, site):
		return null
	approach(arena, site)
	var used: bool = site.call("try_interaction")
	if not used:
		return null
	await settle_travel(arena)
	return site if arena.get_area_id() == &"catacombs" else null


# ------------------------------------------------------------------ layout --

func _test_layout() -> void:
	begin("layout")
	var source := load(CATACOMBS_DEFINITION) as AreaDefinition
	var definition := source.sanitized()
	check(definition.id == &"catacombs" and definition.bounded and definition.bounds == CATACOMBS_ROOM
		and not definition.portal_fixed and definition.portal_target == &"" and not definition.oasis_allowed
		and definition.map == null and definition.visual_scene_path == CATACOMBS_SCENE,
		"catacombs.tres: a bounded room without portal, oasis or own map (the run's Necropolis rules)")
	var packed := load(CATACOMBS_SCENE) as PackedScene
	var room: Node3D = packed.instantiate() as Node3D
	check(String(room.call("validate_area", definition)) == "", "the authored room matches its definition: %s"
		% String(room.call("validate_area", definition)))
	var crypt: Node3D = room.get_node_or_null("Art/Crypt/CentralCrypt") as Node3D
	var stairs: Node3D = room.get_node_or_null("Art/Stairs/ArrivalStairs") as Node3D
	var braziers: Node = room.get_node_or_null("Art/Braziers")
	var brazier_scenes := 0
	if braziers != null:
		for child: Node in braziers.get_children():
			brazier_scenes += 1 if child.scene_file_path == BRAZIER_SCENE else 0
	check(crypt != null and stairs != null and stairs.scene_file_path == STAIRS_SCENE and brazier_scenes == 4,
		"the central crypt, the supplied crypt stairs and four supplied crypt braziers are placed")
	var torches: Node = room.get_node_or_null("Lighting/Torches")
	var lit := 0
	if torches != null:
		for child: Node in torches.get_children():
			lit += 1 if child is OmniLight3D and child.is_in_group(&"catacombs_torch") else 0
	check(lit >= 8 and room.get_node_or_null("Lighting/CatacombsEnvironment") != null,
		"torchlight: grouped flickering lights and the room's own environment (%d torches)" % lit)
	room.call("bind_area", definition, null)
	var zones: Array = room.call("blocked_footprints")
	check(zones.size() == 11 and zones.has(Rect2(-10, 2394, 20, 12)),
		"eleven solid footprints in world space, the crypt at the room centre (%d)" % zones.size())
	var arrival := Vector3(CATACOMBS_ARRIVAL.x, 0.0, CATACOMBS_ARRIVAL.y)
	var typed_zones: Array[Rect2] = []
	for zone: Variant in zones:
		if zone is Rect2:
			typed_zones.append(zone as Rect2)
	check(AreaBounds.is_placeable(CATACOMBS_ROOM, typed_zones, arrival, 3.0), "the arrival lies on open floor, 3 m+ from every solid")
	# Lanes: both loops are open floor all the way round.
	var loop_open := true
	for point: Vector2 in [Vector2(-19.5, 2400), Vector2(19.5, 2400), Vector2(0, 2384.5), Vector2(0, 2415.5),
			Vector2(-34, 2400), Vector2(34, 2400), Vector2(0, 2374), Vector2(-34, 2374), Vector2(34, 2426)]:
		loop_open = loop_open and AreaBounds.is_placeable(CATACOMBS_ROOM, typed_zones, Vector3(point.x, 0.0, point.y), 1.5)
	check(loop_open, "the inner and outer lanes are open floor around the crypt")
	room.free()
	# Negative: a solid moved off its prop is a phantom obstacle; a foreign definition does not fit.
	var moved: Node3D = packed.instantiate() as Node3D
	var solid: Node3D = moved.get_node("Physics/Solids/BrazierNorthWest") as Node3D
	solid.position.x += 1.0
	check(not String(moved.call("validate_area", definition)).is_empty(), "a solid that no longer covers its prop is refused")
	moved.free()
	var foreign: Node3D = packed.instantiate() as Node3D
	check(not String(foreign.call("validate_area", (load(NECROPOLIS_DEFINITION) as AreaDefinition).sanitized())).is_empty(),
		"the room refuses the Necropolis definition")
	foreign.free()


# ------------------------------------------------------------------- entry --

func _test_entry() -> void:
	begin("entry")
	lease()
	var arena: Node = await new_arena(&"necropolis", 0)
	var site := site_of(arena, "Catacombs")
	check(site != null and arena.encounters.has(site) and bool(site.call("is_host_ready")),
		"Endless on the earned Necropolis binds the Catacombs entrance")
	if site == null:
		await to_title()
		return
	check(bool(site.call("is_in_bound_area")) and StringName(site.get("area_id")) == &"necropolis",
		"it belongs to the Necropolis home area")
	var registered: AreaDefinition = arena.areas.get_definition(&"catacombs")
	check(registered != null and registered.bounds == CATACOMBS_ROOM and not arena.areas.model.has_portal(&"catacombs")
		and arena.areas.get_portal_point() == null, "the Catacombs are an area of this run without any portal")
	var timer: EncounterTimer = site.get("timer")
	check(timer != null and is_equal_approx(timer.policy.earliest_seconds, 210.0)
		and timer.policy.clock == EncounterTimingPolicy.Clock.CALLER, "its own timer on the run clock from 210 s")
	var site_scene: PackedScene = site.get("site_scene")
	check(site_scene != null and site_scene.resource_path == STAIRS_SCENE, "the site uses the supplied crypt stairs")
	var stone := site_of(arena, "CursedSarcophagus")
	var stone_timer: EncounterTimer = stone.get("timer")
	var state: int = timer.rng_state()
	check(state != stone_timer.rng_state(), "a separate seeded stream")
	var twin: Node = await new_arena(&"necropolis", 0)
	var twin_timer: EncounterTimer = site_of(twin, "Catacombs").get("timer")
	check(twin_timer.rng_state() == state and is_equal_approx(twin_timer.policy.earliest_seconds, 210.0),
		"the same seed reproduces the same stream")
	paused = true
	twin.elapsed_time = 209.0
	twin.advance_frame(0.5)
	check(int(twin_timer.rolls) == 0 and phase_name(site_of(twin, "Catacombs")) == "DORMANT", "no roll before 210 s")
	paused = false
	await to_title()


# -------------------------------------------------------------------- site --

func _test_site() -> void:
	begin("site")
	lease()
	var arena: Node = await new_arena(&"necropolis", 0)
	var site := site_of(arena, "Catacombs")
	var stone := site_of(arena, "CursedSarcophagus")
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	# The reveal lookahead covers the whole trial window (3 s intro + 60 s +
	# 10 s margin = 73 s): stairs never appear while their descent is refused.
	var lookahead: float = site.get("boss_lookahead_seconds")
	check(lookahead >= 73.0 - 0.001, "the reveal lookahead covers intro, trial and margin (%.1f s)" % lookahead)
	var scheduled_next: float = arena.bosses.schedule.next_event_time
	arena.bosses.schedule.next_event_time = 300.0
	var early: StringName = site.call("appearance_block_reason", 240.0)
	check(early == &"boss_due", "at 240 s a boss due at 300 s keeps the stairs hidden (%s)" % early)
	arena.bosses.schedule.next_event_time = 240.0 + 75.0
	var clear: StringName = site.call("appearance_block_reason", 240.0)
	check(clear == &"", "a boss due after the whole trial window lets the stairs appear (%s)" % clear)
	arena.bosses.schedule.next_event_time = scheduled_next
	check(reveal(arena, site), "a forced chance reveals the crypt stairs")
	var point: Vector3 = site.get("site_point")
	check(LOOP_POINTS.has(Vector2(point.x, point.z))
		and AreaBounds.is_placeable(NECROPOLIS_ROOM, arena.areas.get_blocked_zones(), point, 2.0)
		and flat(point, arena.player.global_position) >= 10.0, "on a loop road, off the scenery, away from the player: %s" % point)
	check(bool(site.call("is_site_visible")) and String(arena.hud.get_status_text(&"catacombs")).contains("loop")
		and (arena.call("_reserved_points") as Array).has(point), "a marked site with HUD guidance and a reserved space")
	check(spacing.holder() == &"catacombs", "it holds the shared spacing")
	stone.call("debug_force_ready")
	arena.advance_frame(0.05)
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"spacing",
		"the Sarcophagus waits while the stairs are offered")
	check(not bool(site.call("try_interaction")) and arena.get_area_id() == &"necropolis", "out of reach: nothing happens")
	# A regular boss due before the trial could end keeps the stairs shut.
	approach(arena, site)
	var original_next: float = arena.bosses.schedule.next_event_time
	arena.bosses.schedule.next_event_time = float(arena.elapsed_time) + 50.0
	var left: float = site.get("site_left")
	check(not bool(site.call("try_interaction")) and int(arena.flow_state) == FLOW_PLAYING
		and String(arena.hud.get_toast_text()).contains("boss"), "a boss due soon refuses the descent with a reason")
	steps(arena, 2.0)
	check(phase_name(site) == "REVEALED" and is_equal_approx(float(site.get("site_left")), left),
		"the refused stairs stay and their lifetime waits")
	arena.bosses.schedule.next_event_time = original_next
	# An ignored site fades, releases the spacing, and later events get their chance.
	site.set("site_left", 0.01)
	arena.advance_frame(0.05)
	var timer: EncounterTimer = site.get("timer")
	check(phase_name(site) == "DORMANT" and int(site.get("expiries")) == 1 and spacing.holder() == &""
		and timer.is_waiting() and not bool(site.call("is_site_visible")), "an ignored site fades, re-arms and releases the spacing")
	check(String(arena.hud.get_status_text(&"catacombs")).is_empty(), "its HUD line is gone")
	stone.call("debug_force_ready")
	arena.advance_frame(0.05)
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"spacing", "the 45 s gap still applies")
	arena.elapsed_time = spacing.free_at() + 0.1
	arena.advance_frame(0.05)
	check(phase_name(stone) == "REVEALED" and spacing.holder() == &"cursed_sarcophagus",
		"after the gap the Sarcophagus appears: ignoring the stairs locks nothing out")
	paused = false
	await to_title()


# -------------------------------------------------------------- full trial --

func _test_full_trial() -> void:
	begin("descend")
	lease()
	var arena: Node = await new_arena(&"necropolis", 0)
	var counter_before: int = gp.get_profile().get_counter(ProgressMetrics.CATACOMBS_TRIALS_CLEARED)
	var site := site_of(arena, "Catacombs")
	check(reveal(arena, site), "revealed")
	var stairs: Vector3 = site.get("site_point")
	# Necropolis actors that must not cross into the Catacombs.
	var walker: EnemyDefinition = load(WALKER)
	var outsider: Node3D = arena.director.spawn_definition(walker, {}, Vector3(0, 0.05, -30))
	check(outsider != null, "fixture: a Necropolis Walker exists before the descent")
	# The ordinary schedule is ON above (restored after the trial).
	arena.director.spawning_enabled = true
	approach(arena, site)
	var used: bool = site.call("try_interaction")
	check(used and int(arena.flow_state) == FLOW_AREA_TRAVEL and trial_name(site) == "DESCENDING",
		"a deliberate interaction starts the real area travel")
	check(not bool(site.call("try_interaction")), "a repeated press does nothing")
	await settle_travel(arena)
	var visual: Node = arena.areas.current_visual
	check(arena.get_area_id() == &"catacombs" and visual != null and visual.scene_file_path == CATACOMBS_SCENE
		and int(arena.areas.area_root_child_count()) == 1, "the authored Catacombs replaced the Necropolis visual")
	var feet: Vector3 = arena.player.global_position
	check(Vector2(feet.x, feet.z).distance_to(CATACOMBS_ARRIVAL) < 0.1, "the player lands on the arrival point: %s" % feet)
	check(not is_instance_valid(outsider) or not outsider.is_inside_tree(), "no Necropolis actor crossed into the Catacombs")
	check(trial_name(site) == "INTRO" and not bool(arena.director.spawning_enabled) and int(arena.flow_state) == FLOW_PLAYING,
		"the trial intro runs and the ordinary schedule is off")
	check(arena.areas.is_bounded() and arena.areas.get_bounds() == CATACOMBS_ROOM
		and (arena.director.area_blocked as Array).size() == 11, "spawns know the room and its solids")
	check(StringName(arena.call("_horde_block_reason")) == &"encounter"
		and StringName(arena.call("_necromancer_pause_reason")) == &"encounter",
		"the procession horde, the world Necromancers and Reapers are held")
	check(not bool(site.call("allows_boss_advance")) and String(site.call("activity_block_reason")) != "",
		"the regular boss director waits while the trial is committed")
	# Fixture: hold the intro while real (unpaused) physics frames run below;
	# the intro is re-armed to its shipped 3 s before the trial is timed.
	site.set("intro_left", 1000.0)
	var original_next: float = arena.bosses.schedule.next_event_time
	arena.bosses.schedule.next_event_time = float(arena.elapsed_time) + 0.3
	steps(arena, 1.0)
	check(not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()),
		"a boss slot passing below does not start a boss")
	arena.bosses.schedule.next_event_time = original_next
	paused = false
	await physics_frame
	await physics_frame
	var body: CharacterBody3D = arena.player
	check(body.test_move(Transform3D(Basis.IDENTITY, Vector3(0, 0.05, 2419)), Vector3(0, -1, 0)), "the floor carries the player")
	check(body.test_move(Transform3D(Basis.IDENTITY, Vector3(0, 0.6, 2408)), Vector3(0, 0, -4)), "the central crypt blocks the lane")
	check(body.test_move(Transform3D(Basis.IDENTITY, Vector3(-38.5, 0.6, 2400)), Vector3(-4, 0, 0))
		and not body.test_move(Transform3D(Basis.IDENTITY, Vector3(-19.5, 0.6, 2412)), Vector3(0, 0, -24)),
		"the wall stops the player; the west inner lane is open")
	paused = true
	check(trial_name(site) == "INTRO" and int(info(site).trial_spawns) == 0, "nothing arrived while the intro was held")
	site.set("intro_left", 3.0)
	await _test_trial(arena, site)
	await _test_return(arena, site, stairs, counter_before)
	await _test_payout(arena, site)
	paused = false
	await to_title()


func _test_trial(arena: Node, site: Node) -> void:
	begin("trial")
	# The intro: 3 s without a single arrival.
	var intro_frames := 0
	var quiet := true
	while trial_name(site) == "INTRO" and intro_frames < 40:
		arena.advance_frame(0.1)
		intro_frames += 1
		quiet = quiet and int(info(site).trial_spawns) == 0
	check(quiet and intro_frames >= 29 and intro_frames <= 31, "no arrival during the 3 s intro (%d frames)" % intro_frames)
	check(trial_name(site) == "ACTIVE" and is_equal_approx(float(site.get("survive_left")), 60.0),
		"the 60 s trial begins after the intro")
	check(String(arena.hud.get_status_text(&"catacombs")).contains("wave 1/4"), "the HUD shows the objective, time and wave")
	# Pause and repeated menus freeze the clock (the tree is re-paused at once
	# after each Continue, so no real frame runs the trial).
	var left: float = site.get("survive_left")
	var frozen := true
	for round_index in range(2):
		arena.call("toggle_pause")
		await frames(2)
		frozen = frozen and int(arena.flow_state) == FLOW_PAUSED
		arena.advance_frame(1.0)
		frozen = frozen and is_equal_approx(float(site.get("survive_left")), left)
		arena.call("toggle_pause")
		paused = true
		frozen = frozen and int(arena.flow_state) == FLOW_PLAYING
	check(frozen and is_equal_approx(float(site.get("survive_left")), left),
		"pause and repeated menus never advance the trial")
	check(not bool(site.call("debug_finish_trial")), "no debug skip outside an authorized fixture")
	# Escalating waves inside every cap.
	var necro: Node = site.get("necromancers")
	var seen := {}
	var within_caps := true
	var per_frame_ok := true
	var placement_ok := true
	var ids_ok := true
	var max_live := 0
	var max_reapers := 0
	var max_casters := 0
	var max_minions := 0
	var refill_checked := false
	var refill_ok := false
	var refill_bounded := true
	var stage_seen := -1
	var blocked: Array = arena.areas.get_blocked_zones()
	var typed_blocked: Array[Rect2] = []
	for zone: Variant in blocked:
		if zone is Rect2:
			typed_blocked.append(zone as Rect2)
	for frame in range(700):
		if int(arena.flow_state) != FLOW_PLAYING or float(site.get("survive_left")) <= 0.55:
			break
		arena.advance_frame(0.1)
		var data := info(site)
		var stage: int = int(data.stage)
		stage_seen = maxi(stage_seen, stage)
		var live: int = int(data.live_ordinary)
		var reapers: int = int(data.live_reapers)
		var casters: int = int(necro.call("living_casters"))
		var minions: int = int(necro.call("living_minions"))
		max_live = maxi(max_live, live)
		max_reapers = maxi(max_reapers, reapers)
		max_casters = maxi(max_casters, casters)
		max_minions = maxi(max_minions, minions)
		within_caps = within_caps and stage >= 0 and live <= int(WAVE_LIVE[stage]) and reapers <= int(WAVE_REAPERS[stage])
		within_caps = within_caps and casters <= 1 and minions + int(necro.call("pending_graves")) <= 4
		within_caps = within_caps and int(data.trial_spawns) <= 160
		within_caps = within_caps and int(arena.director.live_enemy_count()) <= int(arena.director.max_enemies)
		var fresh := 0
		for enemy: Node in arena.enemies.get_children():
			var id := enemy.get_instance_id()
			if seen.has(id):
				continue
			seen[id] = true
			var raised := enemy.is_in_group(&"raised_minions")
			fresh += 0 if raised else 1
			ids_ok = ids_ok and TRIAL_IDS.has(enemy_id(enemy))
			var at: Vector3 = (enemy as Node3D).global_position
			placement_ok = placement_ok and AreaBounds.is_placeable(CATACOMBS_ROOM, typed_blocked, at, 0.4)
			if not raised:
				placement_ok = placement_ok and flat(at, arena.player.global_position) >= 7.9
		per_frame_ok = per_frame_ok and fresh <= 4
		# One refill probe in wave 1: three kills are replaced, never above the target.
		if not refill_checked and stage == 0 and live == int(WAVE_LIVE[0]):
			refill_checked = true
			var killed := 0
			for enemy: Node in arena.enemies.get_children():
				if killed < 3 and enemy_id(enemy) == &"walker" and not bool(enemy.get("is_dead")):
					kill(enemy)
					killed += 1
			for probe in range(12):
				arena.advance_frame(0.1)
				refill_bounded = refill_bounded and int(info(site).live_ordinary) <= int(WAVE_LIVE[0])
			refill_ok = killed == 3 and int(info(site).live_ordinary) == int(WAVE_LIVE[0])
	var summary := info(site)
	check(stage_seen == 3 and trial_name(site) == "ACTIVE" and absf(float(site.get("survive_left")) - 0.5) < 0.05,
		"four escalating waves over 59.5 active seconds; still sealed (%.2f s left)" % float(site.get("survive_left")))
	check(String(site.call("travel_block_reason")) == "challenge", "the room stays sealed until the clock runs out")
	# Half a second before the end nothing is paid early and every hold stands.
	check(int(summary.reward_claims) == 0 and int(summary.reward_chest_id) == 0 and int(summary.clears) == 0
		and count_key(arena, CHEST_KEY) == 0 and not (arena.progress_run.milestones as Dictionary).has(MILESTONE_KEY),
		"at 59.5 s no reward, chest, clear or milestone exists yet")
	check(not bool(site.call("allows_boss_advance")) and not bool(arena.bosses.is_event_active())
		and not bool(arena.bosses.is_boss_alive()) and not bool(arena.director.spawning_enabled)
		and bool(site.call("owns_spawning")) and StringName(arena.call("_horde_block_reason")) == &"encounter"
		and StringName(arena.call("_necromancer_pause_reason")) == &"encounter",
		"at 59.5 s the boss director, ordinary schedule, horde and world Necromancers are still held")
	check(String(arena.hud.get_status_text(&"catacombs")).contains("wave 4/4"), "the HUD still shows the final wave")
	check(within_caps, "every wave stayed inside its live, Reaper, Necromancer, summon and director caps")
	check(per_frame_ok, "a bounded number of arrivals per frame (no burst)")
	check(placement_ok, "every arrival stood inside the room, off the solids, and never next to the player")
	check(ids_ok, "only Walkers, Runners, Demi-Reapers and the Necromancer arrived")
	check(max_live >= int(WAVE_LIVE[3]) - 2 and max_reapers >= 1 and int(summary.reapers_spawned) >= 1,
		"the waves filled up and Demi-Reapers joined (live %d, Reapers %d)" % [max_live, max_reapers])
	check(int(summary.casters_spawned) >= 1 and max_casters == 1 and int(necro.get("graves_shown")) >= 1 and max_minions <= 4,
		"one Necromancer raised its telegraphed graves within the summon cap")
	check(refill_checked and refill_ok and refill_bounded, "kills are refilled up to the wave target, never beyond")


func _test_return(arena: Node, site: Node, stairs: Vector3, counter_before: int) -> void:
	begin("return")
	var necro: Node = site.get("necromancers")
	var travelled := false
	var clear_frames := 0
	for index in range(8):
		arena.advance_frame(0.1)
		clear_frames += 1
		if int(arena.flow_state) == FLOW_AREA_TRAVEL:
			travelled = true
			break
	check(travelled and clear_frames <= 6 and trial_name(site) == "RETURNING",
		"the clock ends the trial at 60 s and the real way back starts (%d frames)" % clear_frames)
	var trial_ids: Array[int] = []
	for enemy: Node in arena.enemies.get_children():
		trial_ids.append(enemy.get_instance_id())
	check(int(necro.call("pending_graves")) == 0 and int(necro.call("visible_warnings")) == 0,
		"pending graves end without a Walker")
	await settle_travel(arena)
	check(arena.get_area_id() == &"necropolis" and int(arena.flow_state) == FLOW_PLAYING
		and arena.areas.current_visual.scene_file_path == "res://scenes/areas/necropolis_area.tscn",
		"back in the Necropolis")
	var feet: Vector3 = arena.player.global_position
	var return_point: Vector3 = site.get("return_point")
	check(flat(feet, return_point) < 0.1 and flat(feet, stairs) <= 5.0
		and AreaBounds.is_placeable(NECROPOLIS_ROOM, arena.areas.get_blocked_zones(), feet, 1.0),
		"the player stands on open floor beside the stairs: %s" % feet)
	var lingering := 0
	for id: int in trial_ids:
		var node: Object = instance_from_id(id)
		if is_instance_valid(node) and (node as Node).is_inside_tree():
			lingering += 1
	check(lingering == 0 and trial_ids.size() > 0, "every Catacombs actor is gone (%d were alive at the end)" % trial_ids.size())
	await frames(1)
	paused = true
	check(arena.hazards.get_child_count() == 0 and arena.bullets.get_child_count() == 0, "no lingering hazard or projectile")
	check(trial_name(site) == "DONE" and phase_name(site) == "SPENT" and not bool(site.call("is_site_visible")),
		"the trial is done and the stairs are spent")
	check(bool(arena.director.spawning_enabled) and bool(site.call("allows_boss_advance"))
		and String(site.call("activity_block_reason")).is_empty(), "the ordinary schedule, the boss director and the world resume")
	arena.director.spawning_enabled = false
	var chest_id: int = site.get("reward_chest_id")
	var record: Dictionary = arena.reward_chests.model.get_record(chest_id)
	check(chest_id > 0 and count_key(arena, CHEST_KEY) == 1 and StringName(record.get("area", &"")) == &"necropolis",
		"exactly ONE chest is reserved in the Necropolis")
	var owed: Dictionary = arena.reward_chests.model.reward_of(chest_id)
	check(int(owed.get("levels", -1)) == 0 and int(owed.get("cures", -1)) == 0
		and arena.reward_chests.model.trial_claims_of(chest_id) == [{"trial": &"catacombs_trial", "key": CHEST_KEY}],
		"it owes only the Catacombs trial claim")
	check((arena.progress_run.milestones as Dictionary).has(MILESTONE_KEY)
		and gp.get_profile().get_counter(ProgressMetrics.CATACOMBS_TRIALS_CLEARED) == counter_before + 1,
		"the verified clear counts once")
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	check(spacing.holder() == &"" and spacing.free_at() > float(arena.elapsed_time), "the spacing is released with its gap")
	check(String(arena.hud.get_status_text(&"catacombs")).is_empty(), "no trial line remains on the HUD")
	# No duplicate reward or second use.
	site.call("_reserve_reward")
	site.call("on_area_entered", &"necropolis")
	approach(arena, site)
	check(count_key(arena, CHEST_KEY) == 1 and int(info(site).reward_claims) == 1 and not bool(site.call("try_interaction")),
		"replays and presses add nothing")
	check(gp.get_profile().get_counter(ProgressMetrics.CATACOMBS_TRIALS_CLEARED) == counter_before + 1,
		"and count nothing again")
	# Inside the gap no other site appears (the fair chance after it is covered in "site").
	var stone := site_of(arena, "CursedSarcophagus")
	stone.call("debug_force_ready")
	arena.advance_frame(0.05)
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"spacing",
		"the shared gap holds the next site back")


func _test_payout(arena: Node, site: Node) -> void:
	begin("payout")
	var chest_id: int = site.get("reward_chest_id")
	var chests: Node = arena.reward_chests
	paused = false
	await physics_frame
	await physics_frame
	paused = true
	for step in range(60):
		var record: Dictionary = chests.model.get_record(chest_id)
		if record.is_empty() or int(record.get("state", CHEST_PENDING)) != CHEST_PENDING:
			break
		chests.advance(0.016)
	var point: Variant = chests.get_chest_point(chest_id)
	check(point is Vector3, "the chest was placed beside the player")
	if not (point is Vector3):
		return
	var coins_before: int = int(gp.get_wallet_view(&"gunslinger").coins)
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var opened: bool = chests.try_open()
	RevealFixture.settle(arena)
	await frames(3)
	paused = true
	var receipt: Dictionary = gp.get_run_economy(arena.progress_run)
	check(opened and int(chests.trial_claims_credited) == 1 and int(receipt.get("trial_coins", 0)) == 100
		and int(receipt.get("trial_points", 0)) == 2, "opening pays 100 Coins and 2 Skill Points once")
	check(int(gp.get_wallet_view(&"gunslinger").coins) >= coins_before + 100, "the Coins reach the wallet")
	check(not chests.try_open() and int(chests.trial_claims_credited) == 1, "no duplicate payout")
	check(int(arena.flow_state) == FLOW_PLAYING or int(arena.flow_state) == FLOW_REVEAL, "the run continues")


# ------------------------------------------------------------------- death --

func _test_death() -> void:
	begin("death")
	lease()
	var arena: Node = await new_arena(&"necropolis", 0)
	var counter_before: int = gp.get_profile().get_counter(ProgressMetrics.CATACOMBS_TRIALS_CLEARED)
	var coins_before: int = int(gp.get_wallet_view(&"gunslinger").coins)
	var site: Node = await enter_catacombs(arena)
	check(site != null, "descended")
	if site == null:
		await to_title()
		return
	steps(arena, 20.0)
	var necro: Node = site.get("necromancers")
	check(trial_name(site) == "ACTIVE" and int(info(site).trial_spawns) > 0, "the trial is running")
	arena.call("finish_run", false, &"health")
	check(int(arena.flow_state) == FLOW_RESULT, "the run is lost below")
	check(trial_name(site) == "ABORTED" and String(arena.hud.get_status_text(&"catacombs")).is_empty(),
		"the trial ends without a status line")
	check(int(necro.call("pending_graves")) == 0 and not bool(necro.get("enabled")), "no grave survives the result")
	check(count_key(arena, CHEST_KEY) == 0 and int(info(site).reward_claims) == 0, "no chest for an unfinished trial")
	check(not (arena.progress_run.milestones as Dictionary).has(MILESTONE_KEY)
		and gp.get_profile().get_counter(ProgressMetrics.CATACOMBS_TRIALS_CLEARED) == counter_before,
		"no milestone and no counter")
	check(int(gp.get_wallet_view(&"gunslinger").coins) == coins_before
		and not arena.progress_run.trial_claims.has(&"catacombs_trial"), "no trial claim, no Coins")
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	check(spacing.holder() == &"", "the spacing is released")
	advance_after_result(arena, site)
	paused = false
	await to_title()


func advance_after_result(arena: Node, site: Node) -> void:
	# A result is terminal: nothing ticks, spawns or travels afterwards.
	var spawns: int = int(info(site).trial_spawns)
	site.call("advance", 1.0)
	check(int(info(site).trial_spawns) == spawns and arena.get_area_id() == &"catacombs", "nothing advances after the result")


# ------------------------------------------------------------------ guards --

func _test_guards() -> void:
	begin("guards")
	lease()
	var desert: Node = await new_arena(&"desert_dunes", 0)
	check(site_of(desert, "Catacombs") == null and desert.areas.get_definition(&"catacombs") == null,
		"the Desert Dunes never bind or register the Catacombs")
	check(not bool(desert.travel.begin_scripted_travel(&"catacombs")) and int(desert.flow_state) == FLOW_PLAYING,
		"scripted travel to an unknown area is refused")
	var timed: Node = await new_arena(&"necropolis", 1)
	check(site_of(timed, "Catacombs") == null and timed.areas.get_definition(&"catacombs") == null
		and timed.encounters.is_empty(), "Survive 5 Min on the Necropolis has no Catacombs")
	check(not bool(timed.travel.begin_scripted_travel(&"catacombs")), "and refuses the travel")
	var arena: Node = await new_arena(&"necropolis", 0)
	paused = true
	var travel: Node = arena.travel
	check(not bool(travel.begin_scripted_travel(&"necropolis")), "the current area is no destination")
	check(not bool(travel.begin_scripted_travel(&"catacombs", Vector3(NAN, 0, 0))), "a non-finite arrival is refused")
	check(not bool(arena.encounter_context.travel_to(&"nowhere")) and int(arena.flow_state) == FLOW_PLAYING
		and not bool(arena.areas.model.commit_pending), "an unknown destination changes nothing")
	var site := site_of(arena, "Catacombs")
	check(reveal(arena, site), "revealed")
	arena.bosses.debug_force_event(arena.elapsed_time)
	arena.advance_frame(0.05)
	check(bool(arena.bosses.is_event_active()), "fixture: a boss event is running")
	check(not bool(travel.begin_scripted_travel(&"catacombs")), "a boss event blocks scripted travel")
	approach(arena, site)
	check(not bool(site.call("try_interaction")) and arena.get_area_id() == &"necropolis"
		and int(info(site).entries) == 0, "and refuses the descent (never over a boss)")
	check(trial_name(site) == "NONE" and phase_name(site) == "REVEALED", "the stairs stay offered")
	paused = false
	await to_title()


# ----------------------------------------------------------------- failure --

func _test_failure() -> void:
	begin("failure")
	lease()
	var arena: Node = await new_arena(&"necropolis", 0)
	var site := site_of(arena, "Catacombs")
	check(reveal(arena, site), "revealed")
	arena.areas.debug_fail_next_load = true
	approach(arena, site)
	check(bool(site.call("try_interaction")), "the descent starts")
	await settle_travel(arena)
	check(arena.get_area_id() == &"necropolis" and int(arena.flow_state) == FLOW_PLAYING
		and bool(arena.areas.model.failed_destinations.has(&"catacombs")), "the failed load rolls back; the destination closes")
	arena.advance_frame(0.05)
	check(trial_name(site) == "ABORTED" and phase_name(site) == "SPENT"
		and String(arena.hud.get_toast_text()).contains("collapsed"), "the stairs collapse for the run with a reason")
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	check(spacing.holder() == &"" and bool(site.call("allows_boss_advance"))
		and String(site.call("activity_block_reason")).is_empty(), "nothing stays held")
	check(not bool(arena.travel.begin_scripted_travel(&"catacombs")), "a closed destination is never retried")
	paused = false
	await to_title()


# ----------------------------------------------------------------- strings --

func _test_strings() -> void:
	begin("strings")
	for locale: String in ["en", "de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		var missing: Array[String] = []
		for text: String in NEW_TEXTS:
			if translation == null or String(translation.get_message(text)).is_empty():
				missing.append(text)
		check(missing.is_empty(), "%s has every new text (missing: %s)" % [locale, missing])
