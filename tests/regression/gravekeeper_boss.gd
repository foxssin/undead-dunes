extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEKEEPER BOSS: the Necropolis regular boss in the REAL arena
# (scenes/run/arena.tscn), MemoryProfileStore leases only. The arena, the
# BossDirector, the boss node and GameAudio are reached through Node / Variant
# at runtime; no autoload-dependent class is preloaded or named statically
# (only pure data / model classes are typed).
#
#   data        the boss / enemy / appearance / tuning data, the Necropolis map
#               binding (and the Desert's null binding), sanitized fairness
#               floors, the eleven synthesized cues, EN / DE / PL names
#   visual      the supplied visual (+Z model turned by yaw 180) is bound, its
#               shovel / lantern / wisp meshes are grouped under pivots without
#               moving them, the model faces the boss's heading, a ground
#               shadow exists, no Abomination body, pixel effects or identity
#   shovel      the fan locks its direction, marks the exact sector, never
#               hurts in WARNING, hurts ONCE in front (finite radius), never
#               behind; the shovel rises in anticipation and sweeps; a clear
#               RECOVERY (stuck shovel); no attack starts while pieces live
#   walls       the same fan never strikes through a solid Necropolis footprint
#               (sight-checked; the marked area stays a superset)
#   portals     discs under the locked and recent player positions, staged,
#               on open floor, spaced; nothing hurts before its own eruption;
#               no tracking after the lock; turquoise souls burst UP
#   gates       a wall across the route with an inner, walkable gap and free
#               ends, gates on open floor only, timed denial (warning harmless,
#               active hurts with the immunity cadence, harmless after), the
#               gap never hurts, gate props without collision; an unusable
#               route falls back to another attack
#   enrage      not before half health; at half: faster, brisker cooldown,
#               a second portal wave, more gates, unchanged warnings, souls
#   relocation  a kited Gravekeeper burrows (effects hidden), re-emerges on
#               open floor at a fair distance through the director
#   cleanup     its kill evicts every pending piece and hides every effect (no
#               harm afterwards); a result does the same during a gate attack
#   modes       Endless stage 1, Survive 5 Min finale (unescalated, win
#               secured), Survive 15 Min finale (escalated stage 3, ONE finale
#               chest, never the hunter)
#   progression a Gravekeeper kill counts as a scheduled boss but never earns
#               Abomination Slayer (pure rules + live counters)
#   desert      negative: the Desert regular boss stays the Dune Abomination and
#               its kill still earns Abomination Slayer
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/gravekeeper_boss.gd
# Prints "SECTION <name> checks=N" and "GRAVEKEEPER BOSS checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const BOSS_PATH := "res://data/bosses/gravekeeper.tres"
const TUNING_PATH := "res://data/bosses/gravekeeper_tuning.tres"
const VISUAL_PATH := "res://scenes/actors/visuals/necropolis/gravekeeper.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const ROOM := Rect2(-48, -43, 96, 86)
const WORLD_MASK := 1
const SHOVEL := BossAttackPattern.Kind.SHOVEL
const PORTALS := BossAttackPattern.Kind.PORTALS
const GATES := BossAttackPattern.Kind.GATES
const SHOVEL_ID := &"gravekeeper_shovel"
const PORTAL_ID := &"gravekeeper_portal"
const GATE_ID := &"gravekeeper_gate"
# BossState values of scripts/enemies/dune_abomination.gd (never typed here).
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_HIDDEN := 6
const CUES: Array[StringName] = [&"gravekeeper_warning", &"gravekeeper_emerge", &"gravekeeper_burrow",
	&"gravekeeper_shovel_tell", &"gravekeeper_shovel_swing", &"gravekeeper_portal_tell", &"gravekeeper_soul_burst",
	&"gravekeeper_gate_tell", &"gravekeeper_gate_rise", &"gravekeeper_enrage", &"gravekeeper_death"]
const SECTION_MINIMUMS := {
	"data": 16, "visual": 9, "shovel": 13, "walls": 4, "portals": 11, "gates": 14, "enrage": 10, "relocation": 6,
	"cleanup": 9, "modes": 8, "progression": 5, "desert": 5,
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


func _keyed(value: String, key: String, english: String) -> bool:
	# Exactly the stable message key, with its independent English en.po text.
	return value == key and LocText.is_key(key) and LocText.source(key) == english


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
	_test_data()
	await _test_fight()
	await _test_cleanup()
	await _test_modes()
	_test_progression_rules()
	await _test_desert()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	gl.set_locale_now("en")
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
	print("GRAVEKEEPER BOSS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(earned: bool) -> void:
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	if earned:
		# The verified service path that unlocks the Necropolis.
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
		arena.set(property, 4242)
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


func due_boss(arena: Node, at_time: float) -> Node3D:
	# The real frame starts the event due at `at_time`, then the director
	# completes its warning. Leaves the tree paused (only explicit calls run).
	paused = true
	arena.elapsed_time = at_time - 0.05
	arena.run_state.immunity_remaining = 1.0e6
	arena.advance_frame(0.1)
	if not bool(arena.bosses.is_event_active()):
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	return arena.bosses.get_boss()


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	enemy.set_physics_process(false)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func ground(arena: Node) -> float:
	return float(arena.player.global_position.y)


func at(arena: Node, x: float, z: float) -> Vector3:
	return Vector3(x, ground(arena), z)


func ready_boss(arena: Node, boss: Node3D, spot: Vector3) -> void:
	# Out of EMERGE into APPROACH, driven manually; no spontaneous attack
	# (forced "off screen"); placed at `spot`.
	boss.set_physics_process(false)
	boss.set("screen_check_override", 0)
	for index in range(8):
		if int(boss.get("state")) != S_EMERGE:
			break
		boss.call("_physics_process", 0.5)
	boss.global_position = Vector3(spot.x, boss.global_position.y, spot.z)
	# Keep the boss itself: a null keeper would free it with the other actors.
	arena.combat.clear_transient_actors(boss)


func step(boss: Node3D, seconds: float, dt: float = 0.1) -> void:
	for index in range(roundi(seconds / dt)):
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			return
		boss.call("_physics_process", dt)


func reset_boss(arena: Node, boss: Node3D) -> void:
	# Ends any attack of the previous section: pieces cleared, APPROACH.
	arena.hazards.clear_all()
	boss.call("clear_attack_presentation")
	boss.call("_set_state", S_APPROACH)
	boss.set("cooldown_remaining", 0.0)


func windup(arena: Node, boss: Node3D, kind: int) -> bool:
	var pattern: BossAttackPattern = boss.call("pattern_of_kind", kind)
	var to_player: Vector3 = arena.player.global_position - boss.global_position
	to_player.y = 0.0
	boss.call("_start_windup", pattern, to_player)
	arena.hazards.flush_now()
	return int(boss.get("state")) == S_WINDUP


func pieces(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		var definition := hazard.get("definition") as HazardDefinition
		if definition != null and definition.id == id:
			result.append(hazard)
	return result


func damage_at(arena: Node, point: Vector3, fresh: bool = true) -> float:
	# One real contact poll with the player at `point`; HP lost by it.
	arena.player.global_position = point
	if fresh:
		arena.run_state.immunity_remaining = 0.0
		arena.run_state.hp = arena.run_state.max_hp
	var before := float(arena.run_state.hp)
	arena.combat.poll_contact_hits()
	return before - float(arena.run_state.hp)


func shield(arena: Node) -> void:
	arena.run_state.immunity_remaining = 1.0e6
	arena.run_state.hp = arena.run_state.max_hp


func count_prefix(arena: Node, prefix: String) -> int:
	var count := 0
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")).begins_with(prefix):
			count += 1
	return count


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func open_floor(arena: Node, point: Vector3, margin: float) -> bool:
	return AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), point, margin)


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	begin("data")
	var keeper := load(BOSS_PATH) as BossDefinition
	check(keeper != null and keeper.id == &"gravekeeper" and _keyed(keeper.display_name, "gravekeeper.gravekeeper_caps", "THE GRAVEKEEPER")
		and keeper.music_cue == &"gravekeeper", "the Gravekeeper BossDefinition (id, name, its own boss theme)")
	var kinds: Array[int] = []
	for pattern in keeper.patterns:
		kinds.append(int(pattern.kind))
	check(kinds == [SHOVEL, PORTALS, GATES], "three distinct patterns: shovel fan, grave portals, ghost gates")
	var enemy := keeper.enemy
	check(enemy != null and enemy.id == &"gravekeeper" and enemy.is_boss and enemy.scene != null
		and enemy.scene.resource_path == "res://scenes/enemies/gravekeeper.tscn", "its own boss enemy and scene")
	var look := enemy.appearance
	check(look != null and look.visual_scene != null and look.visual_scene.resource_path == VISUAL_PATH
		and is_equal_approx(look.yaw_offset_degrees, 180.0) and look.shadow_visible and look.shadow_size.x > 2.0,
		"the appearance binds the supplied +Z visual with yaw 180 and a ground shadow")
	var necropolis := load("res://data/maps/necropolis.tres") as MapDefinition
	var desert := load("res://data/maps/desert_dunes.tres") as MapDefinition
	check(necropolis.regular_boss != null and necropolis.regular_boss.resource_path == BOSS_PATH,
		"the Necropolis map binds the Gravekeeper as its regular boss")
	check(desert.regular_boss == null, "negative: the Desert map binds none (the Abomination default stays)")
	var tune := (load(TUNING_PATH) as GravekeeperTuning).sanitized()
	check(tune.shovel_windup_seconds >= GravekeeperTuning.HARD_MIN_SHOVEL_WINDUP
		and tune.portal_warning_seconds >= GravekeeperTuning.HARD_MIN_PORTAL_WARNING
		and tune.gate_warning_seconds >= GravekeeperTuning.HARD_MIN_GATE_WARNING, "the shipped warnings meet the floors")
	var hostile := GravekeeperTuning.new()
	hostile.shovel_windup_seconds = 0.0
	hostile.portal_warning_seconds = NAN
	hostile.gate_warning_seconds = -4.0
	hostile.gate_width = 0.2
	hostile.gate_active_seconds = 99.0
	hostile.portal_count = 50
	hostile.gate_count = 1
	hostile.enrage_speed_scale = 9.0
	var safe := hostile.sanitized()
	check(safe.shovel_windup_seconds >= 1.0 and safe.portal_warning_seconds >= 1.2 and safe.gate_warning_seconds >= 1.3,
		"negative: hostile warnings are raised to the floors")
	check(safe.gate_width >= GravekeeperTuning.HARD_MIN_GAP and safe.gate_active_seconds <= GravekeeperTuning.HARD_MAX_GATE_ACTIVE,
		"negative: the gap stays walkable and the gate denial stays temporary")
	check(safe.portal_total(true, true) <= GravekeeperTuning.MAX_PORTALS and safe.gate_total(true) <= GravekeeperTuning.MAX_GATES
		and safe.gate_total(false) >= GravekeeperTuning.MIN_GATES and safe.speed_scale(true, true) <= 1.5 * 1.2,
		"negative: piece counts and speed stay bounded")
	check(tune.portal_total(false, false) == 3 and tune.portal_total(true, false) == 5 and tune.portal_total(false, true) == 4
		and tune.gate_total(false) == 5 and tune.gate_total(true) == 7, "enrage / escalation add portals and gates")
	var delays_ok := true
	for index in range(tune.portal_total(true, true)):
		var extra := tune.portal_extra_warning(index, true, true)
		delays_ok = delays_ok and extra >= 0.0 and extra <= HazardShape.HARD_MAX_EXTRA_WARNING
	check(delays_ok and tune.portal_extra_warning(tune.first_wave_size(true, false), true, false) >= tune.portal_wave_delay_seconds,
		"staged eruptions are bounded; the enraged second wave starts after the wave delay")
	var bank_source := FileAccess.get_file_as_string("res://scripts/audio/sound_bank.gd")
	var cues_known := not bank_source.is_empty() and keeper.warning_sound == CUES[0] and keeper.emerge_sound == CUES[1] \
		and keeper.burrow_sound == CUES[2] and enemy.death_sound == CUES[10]
	for cue in CUES:
		cues_known = cues_known and bank_source.contains("&\"%s\": {" % cue)
	check(cues_known, "the eleven Gravekeeper cues are synthesized in the sound bank")
	var names := {}
	for locale in ["de", "pl"]:
		gl.set_locale_now(locale)
		names[locale] = [TranslationServer.translate("THE GRAVEKEEPER"), TranslationServer.translate("GHOST GATES - pass through the open gap")]
	gl.set_locale_now("en")
	check((names["de"] as Array)[0] == "DER GRABWÄCHTER" and (names["pl"] as Array)[0] == "GRABARZ",
		"the boss name is localized (DE / PL)")
	check((names["de"] as Array)[1] != "GHOST GATES - pass through the open gap"
		and (names["pl"] as Array)[1] != "GHOST GATES - pass through the open gap", "the phase hints are localized (DE / PL)")
	var shape := HazardShape.sector(Vector2.ZERO, 0.0, 5.0, 120.0)
	shape.sight_check = true
	check(shape.sanitized().sight_check and not HazardShape.sector(Vector2.ZERO, 0.0, 5.0, 120.0).sight_check,
		"the sight check is opt-in and survives sanitizing")
	check(shape.contains_xz(Vector2(4.9, 0.0)) and not shape.contains_xz(Vector2(5.2, 0.0)) and not shape.contains_xz(Vector2(-1.0, 0.0)),
		"the fan's directional hit test has a finite radius and no back side")


# ------------------------------------------------------------------ fight --

func _test_fight() -> void:
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	arena.combat.clear_transient_actors(null)
	arena.player.global_position = at(arena, 0.0, 20.0)
	var boss := due_boss(arena, float(arena.bosses.schedule.next_event_time))
	begin("visual")
	check(boss != null and boss.definition.id == &"gravekeeper", "the real regular event spawned the Gravekeeper")
	if boss == null:
		paused = false
		await to_title()
		return
	ready_boss(arena, boss, at(arena, 0.0, 16.0))
	_check_visual(arena, boss)
	_test_shovel(arena, boss)
	_test_walls(arena, boss)
	_test_portals(arena, boss)
	_test_gates(arena, boss)
	_test_enrage(arena, boss)
	_test_relocation(arena, boss)
	paused = false
	await to_title()


func _check_visual(arena: Node, boss: Node3D) -> void:
	var binding: Object = boss.get("visual_binding")
	check(binding != null and bool(boss.call("uses_custom_visual")), "the supplied visual replaced the built-in body")
	var model: Node3D = binding.get("model") if binding != null else null
	check(model != null and model.name == "Gravekeeper" and absf(absf(model.rotation.y) - PI) < 0.01
		and is_equal_approx(model.scale.x, 1.0), "the +Z model is turned by yaw 180 at scale 1")
	var shovel: Node3D = model.get_node_or_null("ShovelPivot") if model != null else null
	var lantern: Node3D = model.get_node_or_null("LanternPivot") if model != null else null
	check(shovel != null and lantern != null and model.get_node_or_null("WispPivot") != null
		and shovel.get_node_or_null("Blade") != null and shovel.get_node_or_null("SpadeShaft") != null
		and lantern.get_node_or_null("CapturedSoulFlame") != null and model.get_node_or_null("Blade") == null,
		"the shovel, lantern and wisp meshes are grouped under their pivots")
	if shovel != null:
		var saved := shovel.rotation
		shovel.rotation = Vector3.ZERO
		var blade := shovel.get_node("Blade") as Node3D
		check(model.to_local(blade.global_position).distance_to(Vector3(1.32, 0.82, 1.23)) < 0.01,
			"regrouping kept every mesh exactly where the scene authored it")
		shovel.rotation = saved
	var heading := Vector3(1.0, 0.0, 1.0).normalized()
	boss.call("_face", heading)
	var forward := model.global_transform.basis.z if model != null else Vector3.ZERO
	forward.y = 0.0
	check(forward.length() > 0.5 and forward.normalized().dot(heading) > 0.99, "the model's +Z front faces the boss heading")
	var shadow: MeshInstance3D = boss.get("ground_shadow")
	check(shadow != null and shadow.visible, "a pixel ground shadow lies under the boss")
	check(not bool(boss.call("pixel_identity_ok")) and boss.get("pixel_fx") == null
		and (boss.get("arm_pivots") as Array).is_empty() and not bool(boss.call("escalation_identity_ok")),
		"no Abomination body, pixel effects or escalation identity")
	check(not bool(arena.bosses.is_hunter_boss(boss))
		and _keyed(String(arena.bosses.get_event_display_name()), "gravekeeper.gravekeeper_caps", "THE GRAVEKEEPER")
		and _keyed(String(arena.bosses.get_hud_state(arena.elapsed_time).get("name", "")), "gravekeeper.gravekeeper_caps", "THE GRAVEKEEPER"),
		"the HUD names THE GRAVEKEEPER; it is never the hunter")
	check((boss.call("owned_hazard_ids") as Array) == [SHOVEL_ID, PORTAL_ID, GATE_ID] and int(boss.get("state")) == S_APPROACH,
		"it declares its three hazard ids and walks (APPROACH)")


func _test_shovel(arena: Node, boss: Node3D) -> void:
	begin("shovel")
	reset_boss(arena, boss)
	var origin := at(arena, 0.0, 16.0)
	boss.global_position = Vector3(origin.x, boss.global_position.y, origin.z)
	var front := at(arena, 0.0, 19.0)
	arena.player.global_position = front
	var shovel: Node3D = boss.get("shovel_pivot")
	var rest := shovel.rotation if shovel != null else Vector3.ZERO
	check(windup(arena, boss, SHOVEL) and int(boss.get("planned_kind")) == SHOVEL, "the shovel windup starts")
	var live := pieces(arena, SHOVEL_ID)
	check(live.size() == 1, "ONE marked sector is requested")
	var shape: HazardShape = live[0].get("shape") if live.size() == 1 else null
	check(shape != null and shape.kind == HazardShape.Kind.SECTOR and shape.sight_check and is_equal_approx(shape.radius, 5.2)
		and absf(wrapf(shape.facing - PI * 0.5, -PI, PI)) < 0.01, "the exact sector faces the locked direction (+Z)")
	check(damage_at(arena, front) == 0.0, "WARNING never hurts, even in the middle of the fan")
	# Lock: the player runs to the side; the plan and the heading stay.
	arena.player.global_position = at(arena, 4.0, 16.0)
	step(boss, 0.6)
	var facing: Vector3 = boss.get("facing")
	check(shape != null and absf(wrapf(shape.facing - PI * 0.5, -PI, PI)) < 0.01
		and facing.distance_to(Vector3(0, 0, 1)) < 0.01, "no tracking after the lock")
	check(shovel != null and shovel.rotation.x > rest.x + 0.6 and float((boss.get("body_root") as Node3D).position.y) < -0.05,
		"anticipation: the body crouches and the shovel is raised (%s)" % str(shovel.rotation if shovel != null else Vector3.ZERO))
	arena.hazards.advance(1.15)
	var behind := at(arena, 0.0, 13.0)
	check(damage_at(arena, behind) == 0.0, "negative: ACTIVE never hurts behind the boss")
	check(damage_at(arena, at(arena, 0.0, 22.0)) == 0.0, "negative: nothing past the finite radius (6 m)")
	check(damage_at(arena, front) > 0.0, "ACTIVE hurts in front of the boss")
	check(damage_at(arena, front, false) == 0.0, "one hit: the immunity spaces the next one")
	shield(arena)
	step(boss, 0.8)
	check(int(boss.get("state")) == S_ATTACK and shovel != null and shovel.rotation.y < 0.0,
		"the shovel sweeps across the front during ATTACK")
	var waits_before := int(boss.get("resolution_waits"))
	step(boss, 0.3)
	check(int(boss.get("state")) == S_ATTACK and bool(boss.call("own_pieces_unresolved"))
		and int(boss.get("resolution_waits")) > waits_before, "it stays planted while its own sector is unresolved")
	arena.hazards.advance(1.0)
	step(boss, 0.3)
	check(int(boss.get("state")) == S_RECOVERY
		and _keyed(String(boss.call("get_phase_text")), "gravekeeper.shovel_is_stuck_strike_now", "THE SHOVEL IS STUCK - strike now")
		and shovel != null and shovel.rotation.x < -0.5, "a clear RECOVERY: the shovel is stuck in the ground")


func _test_walls(arena: Node, boss: Node3D) -> void:
	begin("walls")
	reset_boss(arena, boss)
	var pair := _blocked_pair(arena)
	check(pair.size() == 2, "fixture: a solid footprint with open floor on both sides within the fan")
	if pair.size() != 2:
		return
	var origin: Vector3 = pair[0]
	var target: Vector3 = pair[1]
	boss.global_position = Vector3(origin.x, boss.global_position.y, origin.z)
	arena.player.global_position = target
	check(windup(arena, boss, SHOVEL), "the fan is aimed through the footprint")
	arena.hazards.advance(1.15)
	var live := pieces(arena, SHOVEL_ID)
	var hazard: Node3D = live[0] if live.size() == 1 else null
	check(hazard != null and bool(hazard.call("contains_point", target)), "the marked sector covers the hidden player")
	check(damage_at(arena, target) == 0.0 and hazard != null and int(hazard.get("orbit_contact_blocked")) > 0,
		"the scenery blocks the strike (one sight ray, never through a wall)")
	shield(arena)
	reset_boss(arena, boss)


func _blocked_pair(arena: Node) -> Array:
	# Boss and player on opposite sides of a solid footprint whose collider
	# really blocks the 0.9 m sight ray, both on open floor, inside the fan.
	var space := (arena.player as Node3D).get_world_3d().direct_space_state
	var zones: Array = arena.areas.get_blocked_zones()
	for item: Variant in zones:
		var rect: Rect2 = item
		var center := rect.get_center()
		for axis: Vector2 in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
			var half := absf(axis.dot(rect.size)) * 0.5
			for gap in [0.9, 1.3]:
				var a := center - axis * (half + float(gap))
				var b := center + axis * (half + 0.8)
				if a.distance_to(b) > 4.9:
					continue
				var pa := at(arena, a.x, a.y)
				var pb := at(arena, b.x, b.y)
				if not open_floor(arena, pa, 0.3) or not open_floor(arena, pb, 0.3):
					continue
				var query := PhysicsRayQueryParameters3D.create(pa + Vector3.UP * 0.9, pb + Vector3.UP * 0.9, WORLD_MASK)
				if space.intersect_ray(query).is_empty():
					continue
				return [pa, pb]
	return []


func _test_portals(arena: Node, boss: Node3D) -> void:
	begin("portals")
	reset_boss(arena, boss)
	boss.global_position = Vector3(0.0, boss.global_position.y, 10.0)
	var trail: Array[Vector3] = [at(arena, 0.0, 26.0), at(arena, 0.0, 24.0), at(arena, 0.0, 22.0)]
	for point in trail:
		arena.player.global_position = point
		step(boss, 0.3, 0.3)
	var now := at(arena, 0.0, 20.0)
	arena.player.global_position = now
	check(windup(arena, boss, PORTALS), "the portal windup starts")
	var centers: Array = boss.get("planned_portals")
	var delays: Array = boss.get("planned_portal_delays")
	check(centers.size() == 3 and pieces(arena, PORTAL_ID).size() == 3, "three portals (stage 1, calm)")
	check(centers.size() > 0 and flat(centers[0], now) < 0.01, "the first portal lies under the locked player position")
	var on_trail := true
	var spaced := true
	var open := true
	for index in range(centers.size()):
		var center: Vector3 = centers[index]
		var known := flat(center, now) < 0.01
		for point in trail:
			known = known or flat(center, point) < 0.01
		on_trail = on_trail and (known or (flat(center, now) >= 2.3 and flat(center, now) <= 4.0))
		open = open and open_floor(arena, center, 0.0)
		for other in range(index):
			spaced = spaced and flat(center, centers[other]) >= 1.8 - 0.001
	check(on_trail, "the others lie under recent player positions (or on the near ring)")
	check(spaced and open, "spaced and on open floor only")
	check(delays.size() == 3 and is_equal_approx(float(delays[0]), 0.0) and float(delays[1]) > float(delays[0])
		and float(delays[2]) > float(delays[1]), "staged eruptions (%s)" % str(delays))
	check(damage_at(arena, now) == 0.0, "WARNING: the marked grave never hurts yet")
	arena.player.global_position = at(arena, 3.0, 14.0)
	step(boss, 0.5)
	check(flat(boss.get("planned_portals")[0], now) < 0.01, "no tracking after the lock")
	arena.hazards.advance(1.35)
	check(damage_at(arena, centers[1]) == 0.0, "a later grave stays harmless before its own eruption (no unmarked hit)")
	check(damage_at(arena, now) > 0.0, "the first grave hurts once it erupts")
	shield(arena)
	step(boss, 1.0)
	var souls: Array = boss.call("attack_fx_nodes")
	var rising := false
	for soul: Node3D in souls:
		rising = rising or soul.position.y > ground(arena) + 0.5
	check(souls.size() >= 1 and rising, "turquoise souls burst UP from the marked graves")
	arena.hazards.advance(2.0)
	step(boss, 1.0)
	check(int(boss.get("state")) == S_RECOVERY
		and _keyed(String(boss.call("get_phase_text")), "gravekeeper.lantern_dims_strike_now", "THE LANTERN DIMS - strike now"),
		"the attack resolves into a clear RECOVERY")
	step(boss, 0.6)
	check((boss.call("attack_fx_nodes") as Array).is_empty(), "the souls are gone after the eruptions")
	reset_boss(arena, boss)


func _gate_route(arena: Node, boss: Node3D) -> Array:
	for route: Array in [[Vector2(0, 10), Vector2(0, 20)], [Vector2(-15, 12), Vector2(-15, 22)],
			[Vector2(15, 12), Vector2(15, 22)], [Vector2(0, -10), Vector2(0, -20)], [Vector2(20, -20), Vector2(30, -20)]]:
		var a := at(arena, (route[0] as Vector2).x, (route[0] as Vector2).y)
		var b := at(arena, (route[1] as Vector2).x, (route[1] as Vector2).y)
		var plan: Dictionary = boss.call("plan_gates", a, b)
		if (plan.get("centers", []) as Array).size() >= 3:
			return [a, b]
	return []


func _test_gates(arena: Node, boss: Node3D) -> void:
	begin("gates")
	reset_boss(arena, boss)
	var route := _gate_route(arena, boss)
	check(route.size() == 2, "fixture: an open route for a gate wall")
	if route.size() != 2:
		return
	var origin: Vector3 = route[0]
	var target: Vector3 = route[1]
	boss.global_position = Vector3(origin.x, boss.global_position.y, origin.z)
	arena.player.global_position = target
	check(windup(arena, boss, GATES) and int(boss.get("planned_kind")) == GATES, "the gate windup starts")
	var gates: Array = boss.get("planned_gates")
	var gap: Vector3 = boss.get("gate_gap_center")
	var axis: Vector3 = boss.get("gate_axis")
	var live := pieces(arena, GATE_ID)
	check(gates.size() >= 2 and gates.size() <= 4 and live.size() == gates.size(), "a short wall of soul gates (%d)" % gates.size())
	var forward := (target - origin)
	forward.y = 0.0
	check(absf(axis.dot(forward.normalized())) < 0.01, "the wall stands ACROSS the route")
	check(gap.is_finite() and open_floor(arena, gap, 0.5), "the gap is open, walkable floor")
	var gap_free := true
	var ends_inner := true
	var gates_open := true
	var along: Array[float] = []
	for hazard in live:
		gap_free = gap_free and not bool(hazard.call("contains_point", gap))
	for center: Vector3 in gates:
		gates_open = gates_open and open_floor(arena, center, 0.25)
		along.append((center - gap).dot(axis))
	var lower := 0
	var higher := 0
	for value in along:
		if value < 0.0:
			lower += 1
		else:
			higher += 1
	ends_inner = lower >= 1 and higher >= 1
	check(gap_free, "no gate covers the gap")
	check(gates_open, "every gate stands on open floor (walls and footprints respected)")
	check(ends_inner or gates.size() < 4, "the gap is an inner slot with gates on both sides (free ends around)")
	var gate_point: Vector3 = gates[0]
	check(damage_at(arena, gate_point) == 0.0, "WARNING: a rising gate never hurts")
	step(boss, 0.7)
	var props: Array = boss.call("attack_fx_nodes")
	var rising := props.size() == gates.size()
	var no_bodies := true
	for prop: Node3D in props:
		rising = rising and prop.position.y < ground(arena) - 0.1
		no_bodies = no_bodies and prop.find_children("*", "CollisionObject3D", true, false).is_empty()
	check(rising, "the soul gates rise out of the ground during the warning")
	check(no_bodies, "the gates are effects only: no collision, the path geometry never changes")
	arena.hazards.advance(1.5)
	check(damage_at(arena, gate_point) > 0.0, "ACTIVE: passing through a gate hurts")
	check(damage_at(arena, gate_point, false) == 0.0 and damage_at(arena, gap) == 0.0,
		"bounded cadence (immunity) and the gap never hurts")
	arena.hazards.advance(1.0)
	check(damage_at(arena, gate_point) > 0.0, "timed denial: still active after the immunity")
	arena.hazards.advance(2.5)
	check(damage_at(arena, gate_point) == 0.0, "temporary: the gates stop hurting")
	shield(arena)
	# An unusable route (no room for a wall) never shows gates: fallback.
	reset_boss(arena, boss)
	var refused_before := int(boss.get("gate_plans_refused"))
	boss.global_position = Vector3(origin.x, boss.global_position.y, origin.z)
	arena.player.global_position = origin + Vector3(0.4, 0.0, 0.0)
	windup(arena, boss, GATES)
	check(int(boss.get("gate_plans_refused")) == refused_before + 1 and int(boss.get("planned_kind")) != GATES
		and pieces(arena, GATE_ID).is_empty(), "negative: a route without room falls back to another attack")
	reset_boss(arena, boss)


func _test_enrage(arena: Node, boss: Node3D) -> void:
	begin("enrage")
	reset_boss(arena, boss)
	var max_health := float(boss.get("max_health"))
	var speed_before := float(boss.get("boss").approach_speed)
	boss.set("health", max_health * 0.5 + 5.0)
	step(boss, 0.1)
	check(not bool(boss.call("is_enraged")), "negative: no enrage above half health")
	boss.call("take_hit", 10.0)
	step(boss, 0.1)
	check(bool(boss.call("is_enraged")) and int(boss.get("enrage_switches")) == 1, "enraged once at half health")
	check(is_equal_approx(float(boss.get("boss").approach_speed), minf(speed_before * 1.15, 6.0)),
		"a brisker advance (x1.15)")
	check(float(boss.get("cooldown_remaining")) >= 1.0
		and _keyed(String(boss.call("get_phase_text")), "gravekeeper.souls_rage_more_graves_and", "THE SOULS RAGE - more graves and gates"),
		"a harmless roar before the next attack, announced under the bar")
	check(int(boss.call("orbit_soul_count")) == 3, "raging lost souls circle the body")
	boss.set("cooldown_remaining", 0.0)
	arena.player.global_position = at(arena, 0.0, 20.0)
	boss.global_position = Vector3(0.0, boss.global_position.y, 12.0)
	windup(arena, boss, PORTALS)
	var delays: Array = boss.get("planned_portal_delays")
	check(delays.size() == 5 and float(delays[4]) >= 0.9 and pieces(arena, PORTAL_ID).size() == 5,
		"more graves in a second wave (%s)" % str(delays))
	check(is_equal_approx(float(boss.get("windup_seconds")), 1.3), "the warning is never shortened")
	var tune := (load(TUNING_PATH) as GravekeeperTuning).sanitized()
	var plan: Dictionary = boss.call("plan_gates", at(arena, 0.0, 10.0), at(arena, 0.0, 20.0))
	check(int(plan.get("slots", 0)) == tune.gate_total(true), "more gate slots on the wall (%d)" % int(plan.get("slots", 0)))
	reset_boss(arena, boss)
	boss.call("_set_state", S_RECOVERY)
	boss.set("active_pattern", boss.call("pattern_of_kind", SHOVEL))
	boss.call("_set_state", S_APPROACH)
	var expected := maxf(0.5, 1.8 * float(boss.get("recovery_scale")) * 0.7)
	check(absf(float(boss.get("cooldown_remaining")) - expected) < 0.01, "a brisker cadence after each recovery")
	check(not bool(boss.call("is_escalated")), "a stage-1 Endless boss is never stage-escalated")
	reset_boss(arena, boss)


func _test_relocation(arena: Node, boss: Node3D) -> void:
	begin("relocation")
	reset_boss(arena, boss)
	boss.global_position = Vector3(0.0, boss.global_position.y, 12.0)
	var far := Vector3.INF
	for spot: Vector2 in [Vector2(-40, -36), Vector2(40, -36), Vector2(-40, 36), Vector2(40, 36), Vector2(0, -38)]:
		var candidate := at(arena, spot.x, spot.y)
		if open_floor(arena, candidate, 1.0) and flat(candidate, boss.global_position) > 30.0:
			far = candidate
			break
	check(far.is_finite(), "fixture: a far open spot to kite to")
	if not far.is_finite():
		return
	arena.player.global_position = far
	for index in range(12):
		boss.call("_physics_process", 0.5)
		if int(boss.get("state")) == S_HIDDEN:
			break
	check(int(boss.get("state")) == S_HIDDEN and int(arena.bosses.phase) == 1 and bool(arena.bosses.warning_is_relocation),
		"kited: it digs a new grave and the director marks the re-emergence")
	check((boss.call("attack_fx_nodes") as Array).is_empty()
		and _keyed(String(boss.call("get_phase_text")), "gravekeeper.digging_new_grave", "DIGGING A NEW GRAVE"),
		"nothing of an attack stays visible underground")
	arena.bosses.advance(10.0, arena.elapsed_time)
	var feet: Vector3 = arena.player.global_position
	check(int(boss.get("state")) == S_EMERGE and int(boss.get("relocations")) >= 1, "the same Gravekeeper re-emerges (emerge_at)")
	check(open_floor(arena, boss.global_position, 1.0), "on open floor, off every footprint")
	check(flat(boss.global_position, feet) >= 9.0 - 0.01, "at a fair distance from the player")


# ---------------------------------------------------------------- cleanup --

func _test_cleanup() -> void:
	begin("cleanup")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	arena.player.global_position = at(arena, 0.0, 20.0)
	var boss := due_boss(arena, float(arena.bosses.schedule.next_event_time))
	check(boss != null, "a real Gravekeeper fights")
	if boss == null:
		paused = false
		await to_title()
		return
	ready_boss(arena, boss, at(arena, 0.0, 12.0))
	arena.player.global_position = at(arena, 0.0, 20.0)
	windup(arena, boss, PORTALS)
	step(boss, 1.25)
	var planned: Array = boss.get("planned_portals")
	check(pieces(arena, PORTAL_ID).size() == 3 and planned.size() == 3, "graves are marked when it falls")
	kill(boss)
	check(int(arena.boss_kills) == 1 and not bool(arena.bosses.is_event_active()), "its genuine kill ends the event")
	check(pieces(arena, PORTAL_ID).is_empty() and not bool(arena.hazards.has_unresolved_kind(PORTAL_ID)),
		"every pending grave is evicted at once")
	check((boss.call("attack_fx_nodes") as Array).is_empty() and int(boss.call("orbit_soul_count")) == 0,
		"every soul effect is hidden")
	arena.hazards.advance(2.0)
	check(damage_at(arena, planned[0]) == 0.0, "no harm after the death")
	shield(arena)
	paused = false
	await frames(2)
	arena.combat.clear_transient_actors(null)
	var next := due_boss(arena, float(arena.bosses.schedule.next_event_time))
	check(next != null and next.definition.id == &"gravekeeper", "the next scheduled Gravekeeper rises")
	if next == null:
		paused = false
		await to_title()
		return
	ready_boss(arena, next, at(arena, 0.0, 10.0))
	var route := _gate_route(arena, next)
	if route.size() == 2:
		next.global_position = Vector3((route[0] as Vector3).x, next.global_position.y, (route[0] as Vector3).z)
		arena.player.global_position = route[1]
	windup(arena, next, GATES)
	step(next, 0.5)
	check(pieces(arena, GATE_ID).size() >= 2 and (next.call("attack_fx_nodes") as Array).size() >= 2,
		"ghost gates are marked and rising when the run ends")
	var clears_before := int(next.get("presentation_clears"))
	paused = false
	arena.finish_run(false, &"infection")
	await frames(3)
	check(pieces(arena, GATE_ID).is_empty() and int(next.get("presentation_clears")) > clears_before
		and (next.call("attack_fx_nodes") as Array).is_empty(), "a result evicts its gates and hides their effects")
	await to_title()


# ------------------------------------------------------------------ modes --

func _test_modes() -> void:
	begin("modes")
	lease(true)
	var endless: Node = await new_arena(&"necropolis", 0)
	var first := due_boss(endless, float(endless.bosses.schedule.next_event_time))
	check(first != null and first.definition.id == &"gravekeeper" and int(first.get("stage")) == 1
		and not bool(first.call("is_escalated")), "Endless: the first scheduled boss is the stage-1 Gravekeeper")
	paused = false
	var timed: Node = await new_arena(&"necropolis", 1)
	var finale := due_boss(timed, 300.0)
	check(finale != null and finale.definition.id == &"gravekeeper" and not bool(finale.call("is_escalated")),
		"Survive 5 Min: the 5:00 finale is the unescalated Gravekeeper")
	if finale != null:
		kill(finale)
	check(bool(timed.victory_secured) and int(timed.flow.state) == RunFlow.State.SECURED, "its genuine kill secures the win")
	check(StringName(timed.get_result_details().get("regular_boss", &"")) == &"gravekeeper"
		and not bool(timed.get_result_details().get("finale_hunter", true)), "the result names the Gravekeeper, never the Pursuer")
	paused = false
	await frames(2)
	var long_run: Node = await new_arena(&"necropolis", 2)
	var bosses: Node = long_run.bosses
	paused = true
	bosses.schedule.update_plan(2000.0)
	paused = false
	var keeper := due_boss(long_run, 900.0)
	check(keeper != null and keeper.definition.id == &"gravekeeper" and int(keeper.get("stage")) == 3
		and bool(keeper.call("is_escalated")) and bool(bosses.is_finale_event_active()),
		"Survive 15 Min: the 15:00 finale is the escalated stage-3 Gravekeeper")
	check(keeper != null and not bool(bosses.is_hunter_boss(keeper)) and int(bosses.hunter_status) == 0
		and _keyed(String(bosses.get_finale_display_name()), "gravekeeper.gravekeeper_caps", "THE GRAVEKEEPER"),
		"never the hunter; announced by name")
	check(keeper != null and float(keeper.get("boss").approach_speed) > 2.4, "its stage escalation is a modest speed-up")
	if keeper != null:
		kill(keeper)
	check(bool(long_run.victory_secured) and count_prefix(long_run, "timed_finale:") == 1 and count_prefix(long_run, "hunter:") == 0,
		"its kill secures the win with ONE finale chest, no hunter chest")
	paused = false
	await to_title()


# ------------------------------------------------------------ progression --

func _test_progression_rules() -> void:
	begin("progression")
	var catalog := load(CATALOG_PATH) as ProgressionCatalog
	var keeper_profile := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_run_result(keeper_profile, {"character_id": &"gunslinger", "mode": &"endless", "victory": false,
		"survival_requirement_met": false, "elapsed": 600.0, "kills": 40, "bosses_defeated": 1,
		"kills_by_enemy": {"gravekeeper": 1}})
	var grants := ProgressionRules.evaluate(keeper_profile, catalog)
	check(keeper_profile.get_counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 1,
		"a Gravekeeper kill still counts as a scheduled boss (generic statistics)")
	check(keeper_profile.get_counter(ProgressMetrics.DUNE_BOSSES_DEFEATED) == 0 and not (grants.achievements as Array).has(&"abomination_slain"),
		"negative: it never earns Abomination Slayer")
	var desert_profile := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_run_result(desert_profile, {"character_id": &"gunslinger", "mode": &"endless", "victory": false,
		"survival_requirement_met": false, "elapsed": 600.0, "kills": 40, "bosses_defeated": 1,
		"kills_by_enemy": {"dune_abomination": 1}})
	check((ProgressionRules.evaluate(desert_profile, catalog).achievements as Array).has(&"abomination_slain"),
		"positive: a Dune Abomination kill still earns it")
	var hunter_profile := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_run_result(hunter_profile, {"character_id": &"gunslinger", "mode": &"endless", "victory": false,
		"survival_requirement_met": false, "elapsed": 900.0, "kills": 40, "bosses_defeated": 1,
		"kills_by_enemy": {"gravebound_pursuer": 1}})
	check((ProgressionRules.evaluate(hunter_profile, catalog).achievements as Array).has(&"abomination_slain"),
		"unchanged: the Desert's Pursuer kill still earns it")
	check(catalog.get_achievement(&"abomination_slain").metric == ProgressMetrics.DUNE_BOSSES_DEFEATED
		and ProgressMetrics.kind_of(ProgressMetrics.DUNE_BOSSES_DEFEATED) == ProgressMetrics.Kind.COUNTER,
		"Abomination Slayer reads the Desert boss counter")


# ----------------------------------------------------------------- desert --

func _test_desert() -> void:
	begin("desert")
	lease(false)
	var arena: Node = await new_arena(&"desert_dunes", 0)
	check(arena.bosses.boss.id == &"dune_abomination" and arena.bosses.boss_definition.resource_path == "res://data/bosses/dune_abomination.tres",
		"the Desert keeps the Dune Abomination as its regular boss")
	var scheduled_before: int = gp.get_profile().get_counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED)
	var boss := due_boss(arena, float(arena.bosses.schedule.next_event_time))
	check(boss != null and boss.definition.id == &"dune_abomination" and not boss.has_method("gravekeeper_snapshot"),
		"its scheduled boss is the Abomination, never the Gravekeeper")
	if boss != null:
		kill(boss)
	check(gp.get_profile().get_counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == scheduled_before + 1
		and gp.get_profile().get_counter(ProgressMetrics.DUNE_BOSSES_DEFEATED) == 1, "the kill feeds both counters")
	check(gp.is_achievement_earned(&"abomination_slain"), "Abomination Slayer is earned live by the real kill")
	check(not (arena.bosses.music_history as Array).has(&"gravekeeper"), "the Gravekeeper theme never played")
	paused = false
	await to_title()
