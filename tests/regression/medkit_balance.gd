extends SceneTree

# ---------------------------------------------------------------------------
# MEDKIT BALANCE: the medkit drop rate, ground cap, active-play lifetime and
# expiry blink (docs/ARCHITECTURE.md "Medkits", docs/HEALTH_DAMAGE.md).
# Headless.
#
#   rate        RunRules.medkit_drop_percent is a FLOAT 0.5 % (never 5 / 50,
#               never truncated); Luck scales it relatively (0.55 % Gunslinger,
#               0.7 % at the current 40 % maximum); the fractional roll is ONE
#               randf() on the channel's stream (seeded boundary draws);
#               whole-number overrides 0 / 2 / 100 keep the exact legacy
#               integer draw; the Coin roll is untouched
#   lifetime    the pure MedkitDropModel: 4 kits per area (slots released on
#               expiry), exact 29.75 / 30 s boundaries, per-kit ages, ageing in
#               EVERY area, invalid / zero / closed time ages nothing, a due kit
#               is never handed out, the slow blink table (0.5 s visible /
#               0.5 s hidden during the last 5 s)
#   controller  the REAL MedkitDropController with a real RunFlow / RunState
#               in a bare tree: no consumption at full HP, the blink on the
#               real kit / shadow MultiMeshes, PAUSED / UPGRADE / AREA_TRAVEL
#               freeze, expiry before a same-step pickup, a hidden-phase kit
#               still heals, the per-area cap through real rolls, off-area
#               expiry with no stale instance on return, RESULT stops ageing
#   arena       a REAL composed Arena: its frames age the kit by exactly their
#               active time, pause freezes it, the real batches blink and
#               drop the expired kit
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails. Summary:
# "MEDKIT BALANCE checks=N failures=M sections=K/4".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#          --script res://tests/regression/medkit_balance.gd
# Every persistence lease is taken first; the profile store is in memory. The
# controller and the Arena are loaded at RUNTIME (after the autoloads exist);
# only the pure model and LuckRoll are preloaded.
# ---------------------------------------------------------------------------

const MedkitModel := preload("res://scripts/medkits/medkit_drop_model.gd")
const LuckRoll := preload("res://scripts/characters/luck_roll.gd")
const MEDKIT_CONTROLLER := "res://scripts/medkits/medkit_drop_controller.gd"
const COIN_CONTROLLER := "res://scripts/coins/coin_drop_controller.gd"
const RUN_RULES := "res://data/run/standard_run_rules.tres"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const SEED := 7272
# Exactly representable step, so every age boundary is exact.
const TICK := 0.25
const HOME := &"home"
const AWAY := &"away"
const BOUNDS := Rect2(-40.0, -40.0, 80.0, 80.0)
# Full-count minima: every minimum equals the section's FULL, unconditional
# check count (never lowered): rate 18, lifetime 36, controller 23, arena 6
# (+1 teardown = 84 in total).
const SECTION_MINIMUMS := {"rate": 18, "lifetime": 36, "controller": 23, "arena": 6}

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
var changed_count := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func near(a: float, b: float, tolerance: float = 0.000000001) -> bool:
	return absf(a - b) <= tolerance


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
	var saved_map: StringName = session.selected_map_id
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	begin_section("rate")
	_test_rate()
	end_section()
	begin_section("lifetime")
	_test_lifetime()
	end_section()
	begin_section("controller")
	await _test_controller()
	end_section()
	begin_section("arena")
	await _test_arena()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = saved_map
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
	print("MEDKIT BALANCE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func seeded(seed_value: int) -> RandomNumberGenerator:
	var generator := RandomNumberGenerator.new()
	generator.seed = seed_value
	return generator


func first_seed_with_draw(low: float, high: float) -> int:
	# Deterministic: the first seed whose FIRST randf() lies in [low, high).
	for candidate in range(1, 2000000):
		var value := seeded(candidate).randf()
		if value >= low and value < high:
			return candidate
	return -1


func step_kits(kits: Node, count: int) -> void:
	for index in range(count):
		kits.call(&"advance", TICK)


func frozen_after_steps(kits: Node, model: MedkitModel, play_time: float) -> bool:
	# Three long steps in a non-PLAYING state must age nothing.
	for index in range(3):
		kits.call(&"advance", 10.0)
	return near(model.play_time, play_time) and model.live_count() >= 1


func _on_kits_changed() -> void:
	changed_count += 1


func make_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = MODE_ENDLESS
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	root.gui_release_focus()
	return arena


# ------------------------------------------------------------------- rate --

func _test_rate() -> void:
	var shipped := (load(RUN_RULES) as RunRules).sanitized()
	check(typeof(shipped.medkit_drop_percent) == TYPE_FLOAT and is_equal_approx(shipped.medkit_drop_percent, 0.5),
		"shipped: a FLOAT 0.5 % per eligible kill (not 5, not 50, not truncated to 0)")
	check(is_equal_approx(RunRules.new().medkit_drop_percent, 0.5), "the script default is 0.5 % too")
	var broken := RunRules.new()
	broken.medkit_drop_percent = NAN
	var below := RunRules.new()
	below.medkit_drop_percent = -3.0
	var above := RunRules.new()
	above.medkit_drop_percent = 250.0
	check(is_equal_approx(broken.sanitized().medkit_drop_percent, 0.5) and is_equal_approx(below.sanitized().medkit_drop_percent, 0.0)
		and is_equal_approx(above.sanitized().medkit_drop_percent, 100.0), "sanitized: NaN -> 0.5, below 0 -> 0, above 100 -> 100")
	var whole := RunRules.new()
	whole.medkit_drop_percent = 2
	check(is_equal_approx(whole.sanitized().medkit_drop_percent, 2.0) and LuckRoll.is_whole_percent(whole.sanitized().medkit_drop_percent),
		"an integer override stays a whole percent (legacy draw)")
	check(near(LuckRoll.chance(0.5, 0.0), 0.005) and near(LuckRoll.chance(0.5, 0.1), 0.0055) and near(LuckRoll.chance(0.5, 0.4), 0.007),
		"0.5 % base, 0.55 % at Gunslinger Luck, 0.7 % at the current 40 % maximum")
	# Exactly ONE randf() per fractional roll (a duplicate stream decides).
	var lucky := seeded(4100)
	var mirror := seeded(4100)
	var same := true
	var states := true
	var hits := 0
	for index in range(3000):
		var want := mirror.randf() < 0.005
		var got := LuckRoll.roll_fraction(lucky, 0.5, 0.0)
		same = same and got == want
		states = states and lucky.state == mirror.state
		hits += 1 if got else 0
	check(same and states, "luck 0: 0.5 % is ONE randf() < 0.005 per roll (never the integer draw)")
	check(hits > 0 and hits < 60, "non-vacuous and never truncated or rounded up: %d hits in 3000" % hits)
	var controller_script := load(MEDKIT_CONTROLLER) as GDScript
	var wrapped := seeded(4200)
	var wrapped_mirror := seeded(4200)
	var wrapped_same := true
	for index in range(500):
		var want := wrapped_mirror.randf() < 0.007
		wrapped_same = wrapped_same and bool(controller_script.call(&"roll_hits", wrapped, 0.5, 0.4)) == want \
			and wrapped.state == wrapped_mirror.state
	check(wrapped_same, "MedkitDropController.roll_hits(rng, 0.5, 0.4): ONE randf() < 0.7 %")
	# Threshold boundaries with controlled first draws.
	var just_in := first_seed_with_draw(0.0049, 0.005)
	var luck_only := first_seed_with_draw(0.0055, 0.007)
	var beyond := first_seed_with_draw(0.007, 0.0075)
	check(just_in > 0 and luck_only > 0 and beyond > 0, "deterministic seeds around the 0.5 / 0.55 / 0.7 % thresholds exist")
	if just_in > 0 and luck_only > 0 and beyond > 0:
		check(LuckRoll.roll_fraction(seeded(just_in), 0.5, 0.0), "a draw just below 0.005 hits at luck 0")
		check(not LuckRoll.roll_fraction(seeded(luck_only), 0.5, 0.0) and not LuckRoll.roll_fraction(seeded(luck_only), 0.5, 0.1)
			and LuckRoll.roll_fraction(seeded(luck_only), 0.5, 0.4),
			"a draw in [0.0055, 0.007): miss at luck 0 and 0.10, hit at the 40 % maximum")
		check(not LuckRoll.roll_fraction(seeded(beyond), 0.5, 0.4), "a draw >= 0.007 misses even at the 40 % maximum")
	else:
		for skipped in range(3):
			check(false, "threshold boundary (no seed, dependent check %d)" % skipped)
	# Whole-number overrides: the exact legacy integer draw.
	var full := seeded(77)
	var full_mirror := seeded(77)
	var always := true
	for index in range(400):
		always = always and LuckRoll.roll_fraction(full, 100.0, 0.0) and full_mirror.randi_range(1, 100) <= 100 \
			and full.state == full_mirror.state
	check(always, "override 100: always hits through the legacy integer draw (same stream state)")
	var empty := seeded(78)
	var empty_mirror := seeded(78)
	var never := true
	for index in range(400):
		never = never and not LuckRoll.roll_fraction(empty, 0.0, 0.0)
		empty_mirror.randi_range(1, 100)
		never = never and empty.state == empty_mirror.state
	check(never, "override 0: never hits, the legacy draw is still consumed exactly once")
	var two := seeded(79)
	var two_mirror := seeded(79)
	var two_same := true
	for index in range(400):
		two_same = two_same and bool(controller_script.call(&"roll_hits", two, 2)) == (two_mirror.randi_range(1, 100) <= 2) \
			and two.state == two_mirror.state
	check(two_same, "an integer 2 % override through the controller = legacy randi_range(1, 100) <= 2")
	# The Coin channel is untouched.
	var coin_script := load(COIN_CONTROLLER) as GDScript
	var coin := seeded(80)
	var coin_mirror := seeded(80)
	var coin_same := true
	for index in range(600):
		coin_same = coin_same and LuckRoll.roll(coin, 5, 0.0) == (coin_mirror.randi_range(1, 100) <= 5) \
			and coin.state == coin_mirror.state
	check(coin_same, "the Coin roll (integer 5 %, luck 0) is the untouched legacy draw")
	var coin_lucky := seeded(81)
	var coin_lucky_mirror := seeded(81)
	var coin_lucky_same := true
	for index in range(600):
		coin_lucky_same = coin_lucky_same and bool(coin_script.call(&"roll_hits", coin_lucky, 0.1)) == (coin_lucky_mirror.randf() < 0.055)
	check(coin_lucky_same and coin_lucky.state == coin_lucky_mirror.state, "the Coin roll with Gunslinger Luck is unchanged (one randf < 5.5 %)")
	var invalid := seeded(82)
	var invalid_mirror := seeded(82)
	var invalid_hit := LuckRoll.roll_fraction(invalid, NAN, 0.4)
	invalid_mirror.randf()
	check(not invalid_hit and invalid.state == invalid_mirror.state, "an invalid percent never hits and still draws exactly once")


# --------------------------------------------------------------- lifetime --

func _test_lifetime() -> void:
	check(MedkitModel.MAX_RECORDS_PER_AREA == 4 and MedkitModel.MAX_AREAS == 8 and near(MedkitModel.LIFETIME_SECONDS, 30.0)
		and near(MedkitModel.BLINK_SECONDS, 5.0) and near(MedkitModel.BLINK_PERIOD, 1.0),
		"4 kits per area, 8 areas, 30 s lifetime, 5 s blink, one blink cycle per second")
	var model := MedkitModel.new()
	var id := model.add_drop(HOME, Vector3(3.0, 0.0, 0.0), 25.0)
	check(id > 0 and near(model.age_of(id), 0.0), "a new kit is 0 s old")
	model.advance_time(29.75)
	check(model.live_count() == 1 and near(model.age_of(id), 29.75) and model.expired == 0, "29.75 s: still on the ground")
	check(model.advance_time(0.25) == 1 and model.live_count() == 0 and model.area_count(HOME) == 0 and model.get_record(id).is_empty()
		and model.expired == 1, "exactly 30 s of active play: expired, record and slot released")
	var staggered := MedkitModel.new()
	var first := staggered.add_drop(HOME, Vector3(1.0, 0.0, 0.0), 25.0)
	staggered.advance_time(10.0)
	var second := staggered.add_drop(HOME, Vector3(2.0, 0.0, 0.0), 25.0)
	staggered.advance_time(19.75)
	check(staggered.live_count() == 2 and near(staggered.age_of(first), 29.75) and near(staggered.age_of(second), 19.75),
		"each kit ages from its own drop")
	staggered.advance_time(0.25)
	check(staggered.get_record(first).is_empty() and not staggered.get_record(second).is_empty() and near(staggered.age_of(second), 20.0),
		"the older kit expires at its 30 s; the younger keeps its own time")
	staggered.advance_time(10.0)
	check(staggered.live_count() == 0 and staggered.expired == 2, "the younger kit expires at its own 30 s")
	var areas := MedkitModel.new()
	var home_id := areas.add_drop(HOME, Vector3.ZERO, 25.0)
	var away_id := areas.add_drop(AWAY, Vector3.ZERO, 25.0)
	areas.advance_time(30.0)
	check(areas.get_record(home_id).is_empty() and areas.get_record(away_id).is_empty() and areas.area_count(AWAY) == 0,
		"the clock is run-wide: kits in EVERY area expire (no area-local timer)")
	var capped := MedkitModel.new()
	for index in range(4):
		capped.add_drop(HOME, Vector3(float(index), 0.0, 0.0), 25.0)
	check(capped.add_drop(HOME, Vector3(9.0, 0.0, 0.0), 25.0) == 0 and capped.cap_refused == 1 and capped.area_count(HOME) == 4,
		"a fifth kit in one area is refused")
	check(capped.add_drop(AWAY, Vector3.ZERO, 25.0) > 0, "the cap is PER area: another area still takes a kit")
	capped.advance_time(30.0)
	var refilled := 0
	for index in range(4):
		if capped.add_drop(HOME, Vector3(float(index), 0.0, 1.0), 25.0) > 0:
			refilled += 1
	check(refilled == 4 and capped.area_count(HOME) == 4 and capped.add_drop(HOME, Vector3(9.0, 0.0, 1.0), 25.0) == 0
		and capped.cap_refused == 2, "expired kits free their slots: four fit again, the fifth is refused")
	var frozen := MedkitModel.new()
	var frozen_id := frozen.add_drop(HOME, Vector3.ZERO, 25.0)
	frozen.advance_time(10.0)
	check(frozen.advance_time(-1.0) == 0 and frozen.advance_time(NAN) == 0 and frozen.advance_time(INF) == 0
		and near(frozen.play_time, 10.0) and near(frozen.age_of(frozen_id), 10.0), "negative / NaN / INF time ages nothing")
	check(frozen.advance_time(0.0) == 0 and near(frozen.play_time, 10.0) and frozen.live_count() == 1, "a zero step ages nothing")
	frozen.close()
	check(frozen.advance_time(100.0) == 0 and near(frozen.play_time, 10.0) and frozen.live_count() == 1,
		"a closed ledger (RESULT) no longer ages")
	var due := MedkitModel.new()
	due.add_drop(HOME, Vector3(0.5, 0.0, 0.0), 25.0)
	due.play_time = 30.0
	check(due.take_near(Vector3.ZERO, HOME).is_empty() and due.live_count() == 1, "a kit at its 30 s is never handed out")
	check(due.expire_due() == 1 and due.live_count() == 0, "expire_due releases it")
	var late := MedkitModel.new()
	var late_id := late.add_drop(HOME, Vector3(0.5, 0.0, 0.0), 25.0)
	late.advance_time(29.75)
	check(int(late.take_near(Vector3.ZERO, HOME).get("id", 0)) == late_id, "29.75 s (blinking): still collectable")
	# The slow pixel blink: [age, drawn, blinking].
	var table := [[0.0, true, false], [24.75, true, false], [24.999, true, false], [25.0, true, true], [25.25, true, true],
		[25.499, true, true], [25.5, false, true], [25.75, false, true], [25.999, false, true], [26.0, true, true],
		[27.5, false, true], [29.0, true, true], [29.49, true, true], [29.5, false, true], [29.75, false, true],
		[29.999, false, true], [30.0, false, false], [31.0, false, false]]
	for row: Array in table:
		var age := float(row[0])
		check(MedkitModel.is_blink_visible(age) == bool(row[1]) and MedkitModel.is_blinking_age(age) == bool(row[2]),
			"age %.3f s: drawn %s, blinking %s" % [age, str(row[1]), str(row[2])])
	check(MedkitModel.is_expired_age(30.0) and not MedkitModel.is_expired_age(29.999), "the expiry boundary is age >= 30 s")


# ------------------------------------------------------------- controller --

func _test_controller() -> void:
	changed_count = 0
	var world := Node3D.new()
	world.name = "MedkitBalanceWorld"
	root.add_child(world)
	var player := Node3D.new()
	world.add_child(player)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.position = Vector3(0.0, 12.0, 12.0)
	var flow := RunFlow.new()
	var state := RunState.new(load(RUN_RULES) as RunRules)
	var kits: Node = (load(MEDKIT_CONTROLLER) as GDScript).new()
	world.add_child(kits)
	kits.call(&"setup", flow, state, player, camera, null, SEED)
	kits.call(&"set_area_context", HOME, BOUNDS)
	kits.connect(&"changed", Callable(self, &"_on_kits_changed"))
	var model: MedkitModel = kits.get(&"model")
	check(is_equal_approx(float(kits.get(&"drop_percent")), 0.5) and near(float((kits.call(&"snapshot") as Dictionary)["chance"]), 0.005)
		and near(float(kits.get(&"heal_amount")), 25.0), "the real controller runs the shipped 0.5 % (unbound Luck) and 25 HP")
	# A real drop through the roll path with the integer override 100.
	kits.set(&"drop_percent", 100)
	var rng: RandomNumberGenerator = kits.get(&"rng")
	var mirror := RandomNumberGenerator.new()
	mirror.seed = rng.seed
	mirror.state = rng.state
	mirror.randi_range(1, 100)
	var result := StringName(kits.call(&"on_enemy_killed", Vector3(3.0, 0.0, 0.0), 9001, true))
	check(result == &"drop" and rng.state == mirror.state and int(kits.call(&"live_count")) == 1,
		"override 100: one legacy draw, one kit")
	var ids: Array = model.area_ids(HOME)
	var kit_id: int = int(ids[0]) if not ids.is_empty() else 0
	var kit_pos: Vector3 = model.get_record(kit_id).get("pos", Vector3(3.0, 0.0, 0.0))
	var kit_node: MultiMeshInstance3D = kits.call(&"get_kit_node")
	var shadow_node: MultiMeshInstance3D = kits.call(&"get_shadow_node")
	check(kit_node.multimesh.instance_count == 4 and shadow_node.multimesh.instance_count == 4,
		"the kit and shadow batches hold at most the 4-kit area cap")
	# Full health: standing on the kit consumes nothing.
	player.global_position = kit_pos
	step_kits(kits, 4)
	check(int(kits.call(&"live_count")) == 1 and int(kits.get(&"kits_used")) == 0 and int(kits.get(&"full_health_skips")) > 0
		and near(state.hp, state.max_hp), "at full health the kit is never consumed")
	player.global_position = Vector3(-10.0, 0.0, 0.0)
	step_kits(kits, 95)
	check(near(model.age_of(kit_id), 24.75) and int(kits.call(&"visible_count")) == 1 and kit_node.multimesh.visible_instance_count == 1
		and shadow_node.multimesh.visible_instance_count == 1 and int(kits.get(&"blink_hidden_last")) == 0,
		"24.75 s: drawn steadily, kit and shadow (no blink yet)")
	step_kits(kits, 1)
	check(int(kits.call(&"visible_count")) == 1 and MedkitModel.is_blinking_age(model.age_of(kit_id)),
		"25.0 s: the blink starts in its visible half")
	step_kits(kits, 2)
	check(int(kits.call(&"visible_count")) == 0 and kit_node.multimesh.visible_instance_count == 0
		and shadow_node.multimesh.visible_instance_count == 0 and int(kits.get(&"blink_hidden_last")) == 1
		and int(kits.call(&"live_count")) == 1, "25.5 s: the hidden half hides kit AND shadow; the kit stays on the ground")
	step_kits(kits, 1)
	check(int(kits.call(&"visible_count")) == 0, "25.75 s: still hidden (slow 0.5 s phases)")
	step_kits(kits, 1)
	check(int(kits.call(&"visible_count")) == 1 and int(kits.get(&"blink_hidden_last")) == 0, "26.0 s: drawn again (one cycle per second)")
	# Pause, menus and travel freeze the lifetime.
	var frozen_time := model.play_time
	check(flow.request(RunFlow.State.PAUSED) and frozen_after_steps(kits, model, frozen_time), "PAUSED: 30 s of steps age nothing")
	check(flow.request(RunFlow.State.PLAYING) and flow.request(RunFlow.State.UPGRADE) and frozen_after_steps(kits, model, frozen_time),
		"a level-up menu (UPGRADE) freezes it")
	check(flow.request(RunFlow.State.PLAYING) and flow.request(RunFlow.State.AREA_TRAVEL) and frozen_after_steps(kits, model, frozen_time),
		"area travel freezes it")
	check(flow.request(RunFlow.State.PLAYING) and near(model.age_of(kit_id), 26.0) and int(kits.call(&"visible_count")) == 1,
		"back in PLAYING: the same age (26.0 s) and blink phase")
	step_kits(kits, 15)
	check(int(kits.call(&"live_count")) == 1 and int(kits.call(&"visible_count")) == 0 and int(kits.get(&"blink_hidden_last")) == 1,
		"29.75 s: hidden half, still on the ground")
	# The expiry step runs BEFORE a same-step pickup.
	state.hp = 50.0
	player.global_position = kit_pos
	var changes_before := changed_count
	step_kits(kits, 1)
	check(int(kits.call(&"live_count")) == 0 and near(state.hp, 50.0) and int(kits.get(&"kits_used")) == 0
		and int(kits.get(&"kits_expired")) == 1, "30.0 s: expired before collection, no heal from an expired kit")
	check(int(kits.call(&"visible_count")) == 0 and kit_node.multimesh.visible_instance_count == 0
		and shadow_node.multimesh.visible_instance_count == 0 and int(kits.get(&"blink_hidden_last")) == 0
		and changed_count > changes_before, "the stale instance is gone and the owner announced the change")
	# A kit in its hidden blink half still heals a wounded player.
	player.global_position = Vector3(-10.0, 0.0, 0.0)
	var hidden_drop := StringName(kits.call(&"on_enemy_killed", Vector3(3.0, 0.0, 0.0), 9002, true))
	step_kits(kits, 102)
	var hidden_before := int(kits.call(&"visible_count")) == 0 and int(kits.call(&"live_count")) == 1
	player.global_position = Vector3(3.0, 0.0, 0.0)
	step_kits(kits, 1)
	check(hidden_drop == &"drop" and hidden_before and near(state.hp, 75.0) and int(kits.get(&"kits_used")) == 1
		and int(kits.call(&"live_count")) == 0, "a kit in its hidden blink half still heals a wounded player (+25)")
	# The per-area cap through real rolls, and off-area ageing.
	state.hp = state.max_hp
	player.global_position = Vector3(-10.0, 0.0, 0.0)
	var placed := 0
	for index in range(4):
		if StringName(kits.call(&"on_enemy_killed", Vector3(float(index), 0.0, 3.0), 9100 + index, true)) == &"drop":
			placed += 1
	check(placed == 4 and StringName(kits.call(&"on_enemy_killed", Vector3(5.0, 0.0, 3.0), 9104, true)) == &"capped"
		and model.area_count(HOME) == 4, "four kits per area through the real roll; the fifth roll is capped")
	kits.call(&"set_area_context", AWAY, BOUNDS)
	step_kits(kits, 40)
	check(StringName(kits.call(&"on_enemy_killed", Vector3(1.0, 0.0, 1.0), 9105, true)) == &"drop" and model.area_count(AWAY) == 1,
		"the other area has its own slots")
	step_kits(kits, 80)
	check(model.area_count(HOME) == 0 and model.area_count(AWAY) == 1, "off-area: the home kits expired while the player was away; the 20 s away kit stays")
	kits.call(&"set_area_context", HOME, BOUNDS)
	await frames(2)
	check(int(kits.call(&"visible_count")) == 0 and kit_node.multimesh.visible_instance_count == 0, "on return no stale home kit is drawn")
	check(StringName(kits.call(&"on_enemy_killed", Vector3(2.0, 0.0, 2.0), 9106, true)) == &"drop" and model.area_count(HOME) == 1,
		"the released home slots take new kits")
	kits.call(&"cancel_for_result")
	var closed_time := model.play_time
	kits.call(&"advance", 60.0)
	check(near(model.play_time, closed_time) and model.area_count(AWAY) == 1 and model.area_count(HOME) == 1,
		"RESULT: the closed ledger no longer ages")
	world.queue_free()
	await frames(2)


# ------------------------------------------------------------------ arena --

func _test_arena() -> void:
	var arena: Node = await make_arena()
	var kits: Node = arena.medkits
	var model: MedkitModel = kits.model
	check(kits != null and is_equal_approx(float(kits.drop_percent), 0.5) and kits.get_kit_node().multimesh.instance_count == 4,
		"the composed run's medkit owner: 0.5 %, a 4-kit batch")
	var feet: Vector3 = arena.player.global_position
	var id := model.add_drop(kits.area, feet + Vector3(6.0, 0.0, 0.0), 25.0)
	var start := model.play_time
	# No await between these steps: only these frames advance the run.
	for index in range(4):
		arena.advance_frame(TICK)
	check(id > 0 and near(model.play_time - start, 1.0) and near(model.age_of(id), 1.0) and arena.flow.is_playing(),
		"real Arena frames age the kit by exactly their active time")
	arena.toggle_pause()
	await frames(10)
	arena.advance_frame(TICK)
	kits.advance(5.0)
	check(arena.flow.state == RunFlow.State.PAUSED and near(model.age_of(id), 1.0) and model.live_count() == 1,
		"pause: real paused frames, a paused Arena frame and a direct step age nothing")
	arena.toggle_pause()
	# The real controller of the real run (no await: no foreign frames).
	for index in range(97):
		kits.advance(TICK)
	check(near(model.age_of(id), 25.25) and int(kits.visible_count()) == 1 and kits.get_kit_node().multimesh.visible_instance_count == 1,
		"25.25 s in the real arena: drawn (visible blink half)")
	kits.advance(TICK)
	check(int(kits.visible_count()) == 0 and kits.get_kit_node().multimesh.visible_instance_count == 0
		and kits.get_shadow_node().multimesh.visible_instance_count == 0 and model.live_count() == 1,
		"25.5 s: the real batches hide kit and shadow (hidden half)")
	for index in range(18):
		kits.advance(TICK)
	check(model.live_count() == 0 and int(kits.kits_expired) == 1 and int(kits.visible_count()) == 0
		and kits.get_kit_node().multimesh.visible_instance_count == 0, "30 s: expired in the real arena, no stale instance")
