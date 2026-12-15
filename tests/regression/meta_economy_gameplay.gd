extends SceneTree

# ---------------------------------------------------------------------------
# META ECONOMY GAMEPLAY: the permanent economy through REAL composed arenas
# (docs/ARCHITECTURE.md "Meta economy"). Headless.
#
#   CHANGED CONTRACT (Coin rewards, docs/ARCHITECTURE.md "Coin rewards"): no kill, time or
#               boss kill pays Coins automatically any more. Below, every
#               former "+1 Coin per kill" is "one Coin ROLL per eligible
#               kill, no automatic Coin" (the 12 point units are unchanged),
#               the boss's +100 is "owed by its chest" (opened and paid in
#               tests/regression/coin_rewards_gameplay.gd), and the lifecycle
#               is asserted on the kill point units. Check counts and section
#               minimums are unchanged.
#   families    every accepted player damage family (direct projectile and
#               melee, primary / inherited bleed, impact, powder blast,
#               shrapnel, blood trail, Ultimate, Ultimate burn, Ultimate
#               field) earns exactly ONE kill Coin through the ONE kill
#               pipeline; an unattributed death, a summoned / optional-boss /
#               debug provenance and a replayed `defeated` signal earn none
#               (the kill itself still counts); provenance is stamped at
#               spawn by the SpawnDirector
#   boss        a REAL scheduled boss (BossDirector event): +100 Coins and
#               +2 points for the frozen character, no extra kill Coin, the
#               verified boss evidence is recorded but CHANGED CONTRACT (skill
#               trees) gifts no Ultimate any more;
#               projectile, bleed and Ultimate kills pay the bonus once; an
#               UNATTRIBUTED (DamageSource.NONE) or debug-EXCLUDED boss death
#               is still a verified boss victory but pays no currency
#   input       real held fire (no fresh key-down per shot) on regular
#               enemies earns qualified seconds; checkpoint cost is bounded
#               (settlements <= accepted facts), no per-frame scan added
#   lifecycle   checkpoint -> RESULT -> reload of the same store: the wallet
#               matches the receipt; a second result, Restart and Title add
#               nothing; a lost run keeps what it earned; an abandoned run
#               keeps its checkpointed Coins; a debug fixture earns nothing
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "META ECONOMY GAMEPLAY checks=N failures=M sections=4/4".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/meta_economy_gameplay.gd
# All four persistence leases first (in-memory profile stores only); the real
# input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const GUNSLINGER := 0
const SCATTERGUNNER := 2
const SECTION_MINIMUMS := {"families": 22, "boss": 14, "input": 6, "lifecycle": 13}
const FAMILIES := [DamageSource.PROJECTILE, DamageSource.MELEE, DamageSource.PRIMARY_BLEED,
	DamageSource.INHERITED_BLEED, DamageSource.IMPACT, DamageSource.POWDER_BLAST, DamageSource.SHRAPNEL,
	DamageSource.BLOOD_TRAIL, DamageSource.ULTIMATE, DamageSource.ULTIMATE_BURN, DamageSource.ULTIMATE_FIELD]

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
var store: MemoryProfileStore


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
	begin_section("families")
	await _test_families()
	end_section()
	begin_section("boss")
	await _test_boss()
	end_section()
	begin_section("input")
	await _test_input()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	release_inputs()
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
	print("META ECONOMY GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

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


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"ultimate", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func fresh_lease() -> void:
	# A new in-memory profile store for the next scenario (leases nest).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})


func new_arena(character_index: int, debug_fixture: bool = false) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 5151)
	arena.set("upgrade_seed", 5252)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 5353)
	if debug_fixture:
		arena.set("debug_fixture", true)
		arena.set("debug_skip_encounters", true)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, modifiers: Dictionary = {}) -> Node3D:
	var hero: Node3D = arena.player
	var options := {"health_multiplier": 1.0, "xp_reward": 0}
	options.merge(modifiers, true)
	var enemy: Node3D = arena.director.spawn_definition(load(path), options, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func coins() -> int:
	return int(gp.get_wallet_view(&"gunslinger").coins)


func units() -> int:
	# The Gunslinger's Skill Point progress in 1/1800 units (points included).
	return int(gp.get_wallet_view(&"gunslinger").points) * 1800 + int(gp.get_profile().economy.units(&"gunslinger"))


# ------------------------------------------------------------- families --

func _test_families() -> void:
	fresh_lease()
	var arena: Node = await new_arena(GUNSLINGER)
	var offset := 0
	# CHANGED CONTRACT (Coin rewards, docs/ARCHITECTURE.md "Coin rewards"): an eligible kill
	# pays NO automatic Coin any more; it rolls ONCE for a physical pickup
	# (left uncollected 6 m away here) and still earns its 12 point units.
	for kind: int in FAMILIES:
		var victim := spawn(arena, WALKER, Vector3(6.0 + float(offset % 4), 0.0, -4.0 + floorf(float(offset) / 4.0) * 2.0))
		offset += 1
		var before_coins := coins()
		var before_kills: int = arena.kill_count
		var before_rolls: int = arena.coins.rolls
		var killed: bool = victim != null and bool(victim.take_attributed_hit(1.0e6, kind))
		await physics(1)
		check(killed and int(arena.kill_count) == before_kills + 1 and coins() == before_coins
			and int(arena.coins.rolls) == before_rolls + 1,
			"damage family %d: one accepted kill rolls one Coin drop and pays no automatic Coin" % kind)
	var stamped := spawn(arena, WALKER, Vector3(-6.0, 0.0, 0.0))
	check(stamped != null and StringName(stamped.get_meta(DamageSource.PROVENANCE_META, &"")) == DamageSource.PROVENANCE_REGULAR,
		"the SpawnDirector stamps regular provenance at spawn")
	var before := coins()
	var kills_before: int = arena.kill_count
	var rolls_before: int = arena.coins.rolls
	stamped.take_hit(1.0e6)
	await physics(1)
	check(int(arena.kill_count) == kills_before + 1 and coins() == before and int(arena.coins.rolls) == rolls_before,
		"an unattributed death counts as a kill but earns no Coin (no roll)")
	for provenance: StringName in [DamageSource.PROVENANCE_SUMMONED, DamageSource.PROVENANCE_OPTIONAL_BOSS,
			DamageSource.PROVENANCE_DEBUG]:
		var excluded := spawn(arena, WALKER, Vector3(-6.0, 0.0, 3.0), {"provenance": provenance})
		check(excluded != null and StringName(excluded.get_meta(DamageSource.PROVENANCE_META, &"")) == provenance,
			"%s provenance is stamped at spawn" % provenance)
		before = coins()
		kills_before = arena.kill_count
		rolls_before = arena.coins.rolls
		excluded.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
		await physics(1)
		check(int(arena.kill_count) == kills_before + 1 and coins() == before and int(arena.coins.rolls) == rolls_before,
			"a %s kill still counts but earns no kill currency (no roll)" % provenance)
	var twice := spawn(arena, WALKER, Vector3(-6.0, 0.0, -3.0))
	before = coins()
	rolls_before = arena.coins.rolls
	twice.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
	arena.on_enemy_defeated(twice)
	if is_instance_valid(twice):
		twice.emit_signal(&"defeated", twice)
	await physics(1)
	check(coins() == before and int(arena.coins.rolls) == rolls_before + 1,
		"a replayed death (direct call and duplicate signal) rolls once and pays no automatic Coin")
	check(int(arena.progress_run.economy_kills) == FAMILIES.size() + 1, "the run tallied exactly the eligible kills")
	check(int(gp.get_wallet_view(&"gunslinger").points) == 0
		and int(gp.get_profile().economy.units(&"gunslinger")) == (FAMILIES.size() + 1) * 12,
		"each eligible kill adds 12 point units to the played character")


# ------------------------------------------------------------------ boss --

func _test_boss() -> void:
	fresh_lease()
	var arena: Node = await new_arena(GUNSLINGER)
	check(not bool(gp.is_ultimate_unlocked(&"sun_lance")), "Sun Lance starts locked")
	var boss: Node3D = await _scheduled_boss(arena)
	check(boss != null and boss.is_in_group(&"bosses"), "a REAL scheduled boss arrived through the BossDirector")
	if boss == null:
		return
	check(StringName(boss.get_meta(DamageSource.PROVENANCE_META, &"")) == DamageSource.PROVENANCE_REGULAR,
		"the scheduled boss carries regular provenance")
	var before_coins := coins()
	var before_kills: int = arena.progress_run.economy_kills
	await _kill_boss(boss, DamageSource.PROJECTILE)
	check(int(arena.progress_run.runtime_bosses) == 1, "the boss victory is verified once")
	# CHANGED CONTRACT (Coin Rewards): the +100 boss Coins are no longer paid
	# at the kill; the boss's reward chest owes them (opened in coin_rewards_*).
	check(coins() == before_coins and _chest_coin_claims(arena) == 1,
		"the boss pays no automatic Coins; its chest owes exactly one 100-Coin claim (%d)" % (coins() - before_coins))
	check(int(arena.progress_run.economy_kills) == before_kills, "the boss kill earns no extra kill Coin")
	check(int(gp.get_wallet_view(&"gunslinger").points) == 2, "the boss adds +2 Skill Points to the played character")
	# CHANGED CONTRACT (skill trees): the legacy boss-victory bridge is retired; the
	# verified boss evidence is still recorded but gifts no Ultimate.
	check(gp.get_profile().set_has(&"boss_victory_characters", &"gunslinger") and not bool(gp.is_ultimate_unlocked(&"sun_lance")),
		"the verified boss evidence is recorded but no longer unlocks the first Ultimate")
	check(not bool(gp.is_ultimate_unlocked(&"gravity_core")), "no second Ultimate follows from a boss")
	# Other ELIGIBLE player families (status, Ultimate) pay the same bonus once.
	for kind: int in [DamageSource.PRIMARY_BLEED, DamageSource.ULTIMATE]:
		var paid: Dictionary = await _boss_scenario(kind, false)
		check(bool(paid.spawned) and int(paid.bosses) == 1 and int(paid.economy_bosses) == 1 and int(paid.coins) == 0
			and int(paid.chest_claims) == 1 and int(paid.points) == 2 and int(paid.kill_coins) == 0,
			"damage family %d: a real scheduled boss pays +2 once and owes its 100 Coins in its chest (%d Coins at the kill)"
				% [kind, int(paid.coins)])
	# UNATTRIBUTED and EXCLUDED boss deaths: still a verified boss victory
	# (statistics, first-Ultimate evidence, unchanged policy) but NO currency.
	var unattributed: Dictionary = await _boss_scenario(DamageSource.NONE, false)
	check(bool(unattributed.spawned) and int(unattributed.bosses) == 1 and int(unattributed.economy_bosses) == 0,
		"an unattributed boss death is a verified boss victory but no economy boss")
	check(int(unattributed.coins) == 0 and int(unattributed.points) == 0 and int(unattributed.kill_coins) == 0
		and int(unattributed.chest_claims) == 0,
		"an unattributed boss death earns no Coins, no points and no chest Coin claim (%d / %d)"
			% [int(unattributed.coins), int(unattributed.points)])
	var excluded: Dictionary = await _boss_scenario(DamageSource.PROJECTILE, true)
	check(bool(excluded.spawned) and int(excluded.bosses) == 1 and int(excluded.economy_bosses) == 0
		and int(excluded.coins) == 0 and int(excluded.points) == 0 and int(excluded.chest_claims) == 0,
		"a debug-excluded boss killed by a projectile pays nothing (no chest Coin claim)")


func _scheduled_boss(arena: Node) -> Node3D:
	# Forces the NEXT scheduled BossDirector event and waits for its boss.
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	for attempt in range(steps(30.0)):
		await physics_frame
		var current: Variant = arena.bosses.current_boss
		if current is Node3D and is_instance_valid(current) and (current as Node3D).is_inside_tree() \
				and (not (current as Node3D).has_method("can_take_damage") or bool((current as Node3D).call("can_take_damage"))):
			return current
	return null


func _kill_boss(boss: Node3D, kind: int) -> void:
	for hit in range(40):
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			break
		if not boss.has_method("can_take_damage") or bool(boss.call("can_take_damage")):
			boss.take_attributed_hit(1.0e7, kind)
		await physics(2)
	await physics(2)


func _boss_scenario(kind: int, exclude: bool) -> Dictionary:
	# A fresh profile and arena; a REAL scheduled boss killed by `kind`
	# (optionally tagged as a debug-only target before the kill). Returns the
	# run's boss facts and the currency it earned.
	fresh_lease()
	var arena: Node = await new_arena(GUNSLINGER)
	var result := {"spawned": false, "bosses": 0, "economy_bosses": 0, "coins": 0, "points": 0, "kill_coins": 0,
		"chest_claims": 0}
	var boss: Node3D = await _scheduled_boss(arena)
	if boss == null:
		return result
	result.spawned = true
	if exclude:
		boss.add_to_group(&"debug_enemies")
	var before_coins := coins()
	var before_kills: int = arena.progress_run.economy_kills
	await _kill_boss(boss, kind)
	result.bosses = int(arena.progress_run.runtime_bosses)
	result.economy_bosses = int(arena.progress_run.economy_bosses)
	result.coins = coins() - before_coins
	result.points = int(gp.get_wallet_view(&"gunslinger").points)
	result.kill_coins = int(arena.progress_run.economy_kills) - before_kills
	result.chest_claims = _chest_coin_claims(arena)
	return result


func _chest_coin_claims(arena: Node) -> int:
	# Boss Coin claims owed by every reward chest of the run (Coin Rewards).
	var total := 0
	for record: Dictionary in arena.reward_chests.model.records():
		total += arena.reward_chests.model.coin_claims_of(int(record.id)).size()
	return total


# ----------------------------------------------------------------- input --

func _test_input() -> void:
	fresh_lease()
	var arena: Node = await new_arena(SCATTERGUNNER)
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = Vector3.RIGHT
	for index in range(6):
		spawn(arena, WALKER, Vector3(3.0, 0.0, -1.5 + float(index) * 0.6), {"xp_reward": 1})
	# A sturdy distant regular target keeps the combat active and takes hits.
	spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), {"health_multiplier": 400.0})
	await physics(2)
	var settlements_before: int = gp.economy_settlements
	Input.action_press(&"shoot")
	await physics(steps(4.0))
	Input.action_release(&"shoot")
	await physics(2)
	var run: ProgressRun = arena.progress_run
	check(int(arena.player.input_activity_steps) >= steps(3.0), "every held-fire step is real input (no fresh key-down needed)")
	check(int(run.economy_kills) >= 1, "real held fire made eligible kills (%d)" % int(run.economy_kills))
	check(int(run.qualified_seconds) >= 3, "held fire on regular enemies qualifies time (%d s)" % int(run.qualified_seconds))
	# CHANGED CONTRACT (Coin Rewards): kills and qualified seconds settle
	# Skill Point units exactly; the wallet holds only collected pickups.
	var expected_coins: int = arena.coins.coins_credited
	var expected_units := int(run.economy_kills) * 12 + int(run.qualified_seconds) * 10
	check(int(gp.get_wallet_view(&"scattergunner").coins) == expected_coins
		and int(run.economy_receipt.coins) == expected_coins
		and int(gp.get_wallet_view(&"scattergunner").points) * 1800 + int(gp.get_profile().economy.units(&"scattergunner"))
			== expected_units, "live checkpoints settled exactly (%d units, %d collected Coins)" % [expected_units, expected_coins])
	var settled: int = gp.economy_settlements - settlements_before
	check(settled >= 1 and settled <= int(run.runtime_kills) + int(run.qualified_seconds) + 2,
		"settlement work is bounded by the accepted facts (%d)" % settled)
	check(int(gp.get_wallet_view(&"gunslinger").coins) == expected_coins and int(gp.get_wallet_view(&"gunslinger").points) == 0,
		"Coins are global; another character gains no Skill Points")


# ------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	# CHANGED CONTRACT (Coin Rewards): the lifecycle is asserted on the kill
	# Skill Point units (12 each; formerly also one Coin each). No kill pays a
	# Coin; the drops of these kills fall 6 m away and stay uncollected.
	fresh_lease()
	var arena: Node = await new_arena(GUNSLINGER)
	for index in range(9):
		var victim := spawn(arena, WALKER, Vector3(6.0, 0.0, -4.0 + float(index)))
		victim.take_attributed_hit(1.0e6, DamageSource.POWDER_BLAST)
	await physics(2)
	check(units() == 108 and coins() == 0, "nine live kills are checkpointed at once (108 units, no Coin)")
	await create_timer(2.6, true, false, true).timeout
	check(store.writes > 0, "the runtime checkpoint cadence saved the wallet (no per-frame write)")
	arena.finish_run(false, &"hit")
	await frames(6)
	var details: Dictionary = arena.get_result_details().economy
	check(int(details.coins) == 0 and int(details.coins_total) == 0 and int(details.points) == 0 and bool(details.eligible),
		"the result readout shows the receipt and the totals")
	check(not arena.progress_run.finish({"victory": true}) and units() == 108 and coins() == 0, "a second result pays nothing")
	arena.toggle_pause()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(units() == 108 and coins() == 0, "Title after the result adds nothing")
	# Reload the same store through a new lease: the wallet matches the receipt.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(coins() == 0 and units() == 108, "the reloaded wallet matches (0 Coins, 108 units)")
	# Abandon mid-run (Restart): checkpointed units stay, nothing doubles.
	var second: Node = await new_arena(GUNSLINGER)
	for index in range(4):
		var victim := spawn(second, WALKER, Vector3(6.0, 0.0, float(index)))
		victim.take_attributed_hit(1.0e6, DamageSource.ULTIMATE)
	await physics(2)
	check(units() == 156 and coins() == 0, "four Ultimate kills add 48 units and no Coin")
	second.toggle_pause()
	second.leave_paused_run(true)
	await frames(8)
	check(units() == 156 and coins() == 0, "Restart (abandonment) keeps the four and adds nothing")
	var third: Node = current_scene
	check(third != second and third.progress_run != null and int(third.progress_run.economy_kills) == 0,
		"the restarted arena runs a fresh ProgressRun")
	# A lost run keeps what it earned.
	var victim_lost := spawn(third, WALKER, Vector3(6.0, 0.0, 0.0))
	victim_lost.take_attributed_hit(1.0e6, DamageSource.MELEE)
	await physics(2)
	third.finish_run(false, &"hit")
	await frames(6)
	check(units() == 168 and int(third.get_result_details().economy.coins) == 0, "a LOST run keeps its kill units")
	third.toggle_pause()
	paused = false
	# A debug fixture run (tainted) earns nothing at all.
	var debug_arena: Node = await new_arena(GUNSLINGER, true)
	check(debug_arena.progress_run != null and debug_arena.progress_run.is_tainted(), "the debug fixture run is tainted")
	for index in range(5):
		var victim := spawn(debug_arena, WALKER, Vector3(6.0, 0.0, float(index)))
		if victim != null:
			victim.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
	await physics(2)
	debug_arena.finish_run(false, &"hit")
	await frames(6)
	check(units() == 168 and coins() == 0 and int(debug_arena.coins.rolls) == 0,
		"debug fixture kills earn nothing (no units, no Coin roll)")
	check(not bool(debug_arena.get_result_details().economy.eligible), "its result says no Coins are earned")
	debug_arena.toggle_pause()
	paused = false
