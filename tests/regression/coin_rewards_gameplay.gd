extends SceneTree

# ---------------------------------------------------------------------------
# COIN REWARDS GAMEPLAY: the Coin Rewards package (docs/COIN_REWARDS.md)
# through REAL composed arenas, director spawns, the ONE kill pipeline, the
# real reward chests, the real SECURED finales and the real result screen.
# Headless. NOT RUN by the author (no engine access); the coordinator runs it.
#
#   pipeline   an eligible death rolls ONCE on the Coin stream (positioned by
#              a probe copy of the run's own RNG state: deterministic test
#              randomness, never Monte Carlo) and a hit leaves ONE 20-Coin
#              pickup at the frozen death point; a miss drops nothing; a near
#              second drop merges exactly (one entitlement, 40); the XP shard
#              is unchanged; unattributed, summoned / optional / debug stamps,
#              spawn mutations (group / stamp changed before the death), an
#              ANONYMOUS modern player provenance, a replayed notice and a
#              removal never roll; a modern player provenance does; a debug
#              fixture (tainted) run never rolls
#   collect    no magnet / expiry (5 m away for 2 s), another floor never
#              collects, 1.9 m stays, 1.5 m collects through the run (+20,
#              receipt), a re-entrant listener is refused, the Resonance buff
#              widens the radius to 7 m
#   lifecycle  PAUSED and an open UPGRADE choice freeze collection; real
#              travel: AREA_TRAVEL freezes it, a Coin of another area is
#              neither drawn nor collected and stays owned by its area, the
#              current area's Coins still work; RESULT closes the ledger
#              (nothing paid on result); Restart / Title pay nothing and the
#              old run's claims are refused
#   bosses     a real scheduled Endless boss: no Coins at the kill, its chest
#              owes ONE claim (existing contents unchanged), opening pays
#              exactly 100 once (reveal card, receipt, re-entrant listener
#              refused); an unattributed boss owes nothing; the Endless
#              hunter's special chest pays its 100 once
#   secured    Survive 5 Min AND Survive 15 Min (hunter) finales: the result
#              is committed at the end of the finale frame (once), the
#              reward window stays open: a ground Coin collected by hand and
#              the finale chest's 100 are credited and shown on the result
#              screen; RESULT closes the window; Restart from the reward walk
#              closes it, pays nothing late and never reaches the new run
#   cistern    a genuine (shortened) Cistern clear + opening pays exactly 100
#              Coins + 2 Skill Points once, no boss / pickup share, no roll
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "COIN REWARDS GAMEPLAY checks=N failures=M sections=K/6".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/coin_rewards_gameplay.gd
# All four persistence leases first (in-memory profile stores only); the real
# input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const CoinController := preload("res://scripts/coins/coin_drop_controller.gd")
const CoinModel := preload("res://scripts/coins/coin_drop_model.gd")
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const GAME_OVER_PATH := "res://scripts/ui/menus/game_over.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const MODE_SURVIVAL_15 := 2
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const FLOW_REVEAL := 11
const TRIAL_WAVE := 2
const TRIAL_COMPLETE := 4
const SEED := 6161
const STEP := 0.05
const GUN := &"gunslinger"
# Exactly the unconditional checks of each section (no section may pass short).
# Fixture bounds (frames, never wall clock): how long resolve_choices may keep
# resolving legitimate choices, how long it waits for a deferred UPGRADE offer,
# and how long a real area travel may take to leave AREA_TRAVEL.
const CHOICE_SETTLE_FRAMES := 120
const OFFER_WAIT_FRAMES := 30
const TRAVEL_WAIT_FRAMES := 60
const SECTION_MINIMUMS := {"pipeline": 20, "collect": 10, "lifecycle": 21, "bosses": 19, "secured": 42, "cistern": 8}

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


func require(value: bool, label: String) -> bool:
	# A counted check that also gates the rest of its scenario (a failed
	# precondition leaves the section short, so it can never pass vacuously).
	check(value, label)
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
	var saved_map: StringName = session.selected_map_id
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("pipeline")
	await _test_pipeline()
	end_section()
	begin_section("collect")
	await _test_collect()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("bosses")
	await _test_bosses()
	end_section()
	begin_section("secured")
	await _test_secured(MODE_SURVIVAL)
	await _test_secured(MODE_SURVIVAL_15)
	end_section()
	begin_section("cistern")
	await _test_cistern()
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
	print("COIN REWARDS GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func lease() -> void:
	# A fresh, isolated memory store (nested inside the suite's outer lease).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})


func make_arena(mode: int = MODE_ENDLESS, fixture: bool = false) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	if fixture:
		arena.set("debug_fixture", true)
		arena.set("debug_skip_encounters", true)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	root.gui_release_focus()
	return arena


func spawn(arena: Node, offset: Vector3, modifiers: Dictionary = {}) -> Node3D:
	var options := {"health_multiplier": 1.0, "xp_reward": 1}
	options.merge(modifiers, true)
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), options, arena.player.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set_physics_process(false)
	return enemy


func kill(enemy: Node3D, kind: int = DamageSource.PROJECTILE) -> bool:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return false
	return bool(enemy.take_attributed_hit(float(enemy.get("health")) + 1.0e6, kind))


func emerge(enemy: Node) -> void:
	# A boss rising from the sand cannot be damaged yet: step it (no physics
	# server) until it can, exactly like the Cure & Resonance suite.
	if not is_instance_valid(enemy):
		return
	enemy.set_physics_process(false)
	for step in range(24):
		if not enemy.has_method("can_take_damage") or bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func force_roll(arena: Node, hit: bool) -> bool:
	# Deterministic test randomness: a PROBE copy of the run's own Coin stream
	# finds the next draw that hits (or misses); the stream is positioned at
	# exactly that draw. Nothing else reads this stream.
	# CHANGED CONTRACT (Step 8, docs/ARCHITECTURE.md "Character base stats"):
	# this suite runs the Gunslinger, whose +10 % relative Luck makes the
	# live roll ONE randf() < 5.5 % (LuckRoll). The probe therefore predicts
	# with the controller's own roll_hits(rng, luck) and the run's bound Luck
	# instead of the legacy randi_range draw (identical at luck 0).
	var rng: RandomNumberGenerator = arena.coins.rng
	var luck: float = float(arena.coins.luck_bonus)
	var probe := RandomNumberGenerator.new()
	probe.seed = rng.seed
	probe.state = rng.state
	for attempt in range(1000):
		var at: int = probe.state
		var hits := CoinController.roll_hits(probe, luck)
		if hits == hit:
			rng.state = at
			return true
	return false


func wallet() -> int:
	return int(gp.get_wallet_view(GUN).coins)


func ground(arena: Node) -> Array:
	# The Coin records of the CURRENT area (copies of the ids' records).
	var rows: Array = []
	for id: int in arena.coins.model.area_ids(arena.get_area_id()):
		rows.append(arena.coins.model.get_record(id))
	return rows


func first_record(arena: Node) -> Dictionary:
	var rows := ground(arena)
	if rows.is_empty():
		return {}
	return rows[0] as Dictionary


func step_playing(arena: Node, count: int) -> void:
	for index in range(count):
		arena.run_state.immunity_remaining = 1.0e6
		arena.advance_frame(STEP)


func stand_near(arena: Node, spot: Vector3, distance: float, lift: float = 0.0) -> void:
	# The feet are placed relative to the Coin's OWN floor (spot is the record's
	# home, whose y is that area's floor height) plus an optional lift. Never
	# relative to the player's previous height: a lifted "another floor" check
	# must not leave the player raised for every later default (lift 0) call.
	arena.player.global_position = Vector3(spot.x + distance, spot.y + lift, spot.z)


func drop_coin(arena: Node, offset: Vector3) -> Vector3:
	# One genuine eligible kill on a positioned hit; returns the pickup point.
	force_roll(arena, true)
	var before: int = arena.coins.drops_made
	var victim := spawn(arena, offset)
	kill(victim)
	if int(arena.coins.drops_made) != before + 1:
		return Vector3.INF
	var spots := ground(arena)
	if spots.is_empty():
		return Vector3.INF
	var newest: Dictionary = spots[spots.size() - 1]
	return newest.home


func chest_claims(arena: Node) -> int:
	var total := 0
	for record: Dictionary in arena.reward_chests.model.records():
		total += arena.reward_chests.model.coin_claims_of(int(record.id)).size()
	return total


func open_only_chest(arena: Node) -> int:
	# Place the reserved chest on real controller steps, stand next to it and
	# open it through the controller's single opening path (as Interact does).
	for step in range(16):
		if arena.reward_chests.model.live_count() == 0 or arena.reward_chests.reserved_points().size() > 0:
			break
		arena.reward_chests.advance(0.016)
	var points: Array = arena.reward_chests.reserved_points()
	if points.is_empty():
		return 0
	arena.player.global_position = (points[0] as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var target: int = arena.reward_chests.select_target()
	if not arena.reward_chests.try_open():
		return 0
	return target


func resolve_choices(arena: Node) -> void:
	# The real choice paths: Continue a reveal, an ordinary upgrade card, the
	# mutation's decline. Never pays anything by itself and never forces a flow
	# state: it returns once the flow is no longer a choice (PLAYING / SECURED,
	# or RESULT etc. for the caller to judge).
	# The UPGRADE offer is drawn by the DEFERRED modal opening
	# (RunModal._open_deferred -> LevelUpController.present_next), so right
	# after check_level_up() / a chest level the flow is already UPGRADE while
	# current_offer is still empty. Wait (bounded) real frames for the actual
	# offer and then choose through the real API; production timing unchanged.
	var offer_wait := 0
	for attempt in range(CHOICE_SETTLE_FRAMES):
		if not is_instance_valid(arena):
			return
		var state := int(arena.flow_state)
		if state == FLOW_REVEAL:
			RevealFixture.settle(arena)
		elif state == FLOW_UPGRADE:
			if arena.level_ups.current_offer.is_empty():
				offer_wait += 1
				if offer_wait > OFFER_WAIT_FRAMES:
					# No counted check here (the helper runs a variable number of
					# times); the caller's own assertions report the outcome.
					print("info: resolve_choices: no upgrade offer within %d frames" % OFFER_WAIT_FRAMES)
					return
			else:
				offer_wait = 0
				arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
		else:
			return
		await frames(1)


func secured_steps(arena: Node, count: int, stop: Callable = Callable()) -> void:
	# SECURED frames by hand (tree paused), resolving every choice on the way.
	for index in range(count):
		if stop.is_valid() and bool(stop.call()):
			return
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			return
		if state == FLOW_SECURED:
			arena.advance_secured(STEP)
		else:
			await resolve_choices(arena)
			paused = true


func spawn_due_boss(arena: Node, at_time: float) -> Node3D:
	# The real due event (Survive 15 Min suite pattern): the active clock just
	# before `at_time`, one real frame starts it, the director completes it.
	var bosses: Node3D = arena.bosses
	paused = true
	arena.elapsed_time = at_time - 0.05
	arena.run_state.immunity_remaining = 1.0e6
	arena.advance_frame(0.1)
	if not bool(bosses.is_event_active()):
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = true
	var boss: Node3D = bosses.get_boss()
	emerge(boss)
	return boss


# ------------------------------------------------------------- pipeline --

func _test_pipeline() -> void:
	lease()
	var arena: Node = await make_arena()
	paused = true
	var run: ProgressRun = arena.progress_run
	check(not run.is_tainted() and arena.coins.authority == run and int(arena.coins.seed_value) == CoinController.derive_seed(SEED),
		"the Coin controller reports to this untainted run and seeds its own stream from the loot seed")
	# 1. A hit: ONE pickup at the frozen death point, nothing paid.
	check(force_roll(arena, true), "fixture: the Coin stream is positioned at a hit")
	var walker := spawn(arena, Vector3(6.0, 0.0, 0.0))
	var rolls: int = arena.coins.rolls
	var shards_before: int = arena.shards.model.drops
	var cash := wallet()
	check(kill(walker), "a real eligible kill (legacy player PROJECTILE bridge)")
	var death: RefCounted = walker.get_death_context()
	check(int(arena.coins.rolls) == rolls + 1 and int(arena.coins.live_count()) == 1 and run.outstanding_coin_drops() == 1,
		"exactly one roll, one pickup, one entitlement")
	var record := first_record(arena)
	var home: Vector3 = record.get("home", Vector3.INF)
	var frozen := Vector3.INF
	if death != null:
		frozen = death.get("position")
	check(is_equal_approx(home.x, frozen.x) and is_equal_approx(home.z, frozen.z)
		and is_equal_approx(home.y, float(arena.areas.current.floor_y)), "the pickup lies at the FROZEN death point on the floor")
	check(int(record.get("coins", 0)) == 20 and run.coin_drop_value(int(record.get("drop", 0))) == 20 and wallet() == cash,
		"it owes 20 and nothing was paid at the kill")
	check(int(arena.shards.model.drops) == shards_before + 1, "the kill's XP shard still dropped (XP path unchanged)")
	# 2. A miss.
	check(force_roll(arena, false), "fixture: the Coin stream is positioned at a miss")
	rolls = arena.coins.rolls
	kill(spawn(arena, Vector3(-6.0, 0.0, 5.0)))
	check(int(arena.coins.rolls) == rolls + 1 and int(arena.coins.live_count()) == 1, "a miss rolls once and drops nothing")
	# 3. A second hit 0.5 m away merges exactly.
	force_roll(arena, true)
	kill(spawn(arena, Vector3(6.0, 0.0, 0.5)))
	record = first_record(arena)
	check(int(arena.coins.live_count()) == 1 and int(record.get("coins", 0)) == 40
		and run.coin_drop_value(int(record.get("drop", 0))) == 40 and run.outstanding_coin_drops() == 1,
		"a near second drop merges into ONE pickup and ONE entitlement worth 40")
	# 4. Ineligible deaths never roll (the kill itself still counts).
	var kills: int = arena.kill_count
	rolls = arena.coins.rolls
	spawn(arena, Vector3(-6.0, 0.0, -5.0)).take_hit(1.0e6)
	check(int(arena.kill_count) == kills + 1 and int(arena.coins.rolls) == rolls, "an unattributed death counts but never rolls")
	for provenance: StringName in [DamageSource.PROVENANCE_SUMMONED, DamageSource.PROVENANCE_OPTIONAL_BOSS,
			DamageSource.PROVENANCE_DEBUG]:
		kills = arena.kill_count
		kill(spawn(arena, Vector3(-7.0, 0.0, 2.0), {"provenance": provenance}))
		check(int(arena.kill_count) == kills + 1 and int(arena.coins.rolls) == rolls, "a %s stamp never rolls" % provenance)
	var grouped := spawn(arena, Vector3(-7.0, 0.0, -2.0))
	grouped.add_to_group(&"summoned_enemies")
	var restamped := spawn(arena, Vector3(-8.0, 0.0, -2.0))
	restamped.set_meta(DamageSource.PROVENANCE_META, DamageSource.PROVENANCE_DEBUG)
	kill(grouped)
	kill(restamped)
	check(int(arena.coins.rolls) == rolls, "spawn mutations before the death (summoned group, debug stamp) never roll")
	var anonymous := spawn(arena, Vector3(-8.0, 0.0, 2.0))
	kills = arena.kill_count
	var nameless := HitProvenance.new(CombatTeam.PLAYER, 0, DamageSource.PROJECTILE, &"pistol", &"primary_shot", 1, 1,
		CombatTeam.PLAYER, 0)
	anonymous.take_provenanced_hit(1.0e6, nameless)
	check(int(arena.kill_count) == kills + 1 and int(arena.coins.rolls) == rolls,
		"an ANONYMOUS modern player identity kills but never rolls (fails closed)")
	var named := spawn(arena, Vector3(-9.0, 0.0, 0.0))
	var player_id: int = arena.player.get_instance_id()
	var shot := HitProvenance.new(CombatTeam.PLAYER, player_id, DamageSource.PROJECTILE, &"pistol", &"primary_shot", 2, 2,
		CombatTeam.PLAYER, player_id)
	named.take_provenanced_hit(1.0e6, shot)
	check(int(arena.coins.rolls) == rolls + 1, "a named modern player kill rolls exactly once")
	rolls = arena.coins.rolls
	if is_instance_valid(named):
		arena.on_enemy_defeated(named)
		named.emit_signal(&"defeated", named)
	check(int(arena.coins.rolls) == rolls, "a replayed death notice (direct call and duplicate signal) never rolls again")
	var gone := spawn(arena, Vector3(-9.0, 0.0, 3.0))
	kills = arena.kill_count
	arena.enemies.remove_child(gone)
	gone.queue_free()
	await frames(2)
	paused = true
	check(int(arena.kill_count) == kills and int(arena.coins.rolls) == rolls, "a removal is no death: no kill, no roll")
	# 5. A debug fixture run is tainted: no roll at all.
	var debug_arena: Node = await make_arena(MODE_ENDLESS, true)
	paused = true
	kill(spawn(debug_arena, Vector3(6.0, 0.0, 0.0)))
	check(debug_arena.progress_run.is_tainted() and int(debug_arena.coins.rolls) == 0 and int(debug_arena.coins.live_count()) == 0,
		"a debug fixture (tainted) run never rolls")
	paused = false


# -------------------------------------------------------------- collect --

func _test_collect() -> void:
	lease()
	var arena: Node = await make_arena()
	paused = true
	var run: ProgressRun = arena.progress_run
	var spot := drop_coin(arena, Vector3(5.0, 0.0, 0.0))
	if not require(spot.is_finite(), "a genuine Coin lies on the ground"):
		return
	step_playing(arena, 40)
	check(int(arena.coins.live_count()) == 1 and wallet() == 0, "5 m away for 2 active seconds: never pulled (no magnet, no expiry)")
	stand_near(arena, spot, 1.0, 2.0)
	step_playing(arena, 20)
	check(int(arena.coins.live_count()) == 1 and wallet() == 0, "standing 2 m above it (another floor) never collects")
	stand_near(arena, spot, 1.9)
	step_playing(arena, 20)
	check(int(arena.coins.live_count()) == 1, "1.9 m away stays (base radius 1.75 m)")
	# A re-entrant listener (profile_changed -> advance) during the claim.
	var calls: Array = []
	var reenter := func() -> void:
		calls.append(1)
		arena.coins.advance(STEP)
	gp.profile_changed.connect(reenter)
	var sounds: int = arena.coins.sound_requests
	var refused: int = arena.coins.reentry_refused
	stand_near(arena, spot, 1.5)
	step_playing(arena, 20)
	gp.profile_changed.disconnect(reenter)
	check(int(arena.coins.live_count()) == 0 and wallet() == 20 and int(arena.coins.claims_credited) == 1
		and run.outstanding_coin_drops() == 0, "1.5 m: collected and credited exactly 20 through the run")
	check(not calls.is_empty() and int(arena.coins.reentry_refused) > refused and wallet() == 20,
		"a re-entrant advance from the claim's listener is refused (no second credit)")
	var receipt: Dictionary = gp.get_run_economy(run)
	check(int(receipt.coins) == 20 and int(receipt.pickup_coins) == 20 and int(arena.coins.sound_requests) > sounds,
		"the receipt names the pickup; one pickup cue")
	# The Resonance buff widens the radius to 7 m.
	var far := drop_coin(arena, Vector3(-5.0, 0.0, 0.0))
	step_playing(arena, 10)
	check(far.is_finite() and int(arena.coins.live_count()) == 1, "5 m away without Resonance stays")
	check(bool(arena.resonance.grant_reward_buff()) and is_equal_approx(float(arena.coins.current_radius()), 7.0),
		"the existing Resonance buff gives the Coins its 7 m radius (no new magnet)")
	step_playing(arena, 20)
	check(int(arena.coins.live_count()) == 0 and wallet() == 40, "inside the Resonance radius the Coin flies in and is credited")
	paused = false


# ------------------------------------------------------------ lifecycle --

func _test_lifecycle() -> void:
	lease()
	var arena: Node = await make_arena()
	paused = true
	var run: ProgressRun = arena.progress_run
	# PAUSED freezes collection (the controller's own gate included).
	var spot := drop_coin(arena, Vector3(5.0, 0.0, 0.0))
	stand_near(arena, spot, 1.0)
	arena.toggle_pause()
	paused = true
	check(int(arena.flow_state) == FLOW_PAUSED, "the pause menu is open")
	for index in range(20):
		arena.advance_frame(STEP)
		arena.coins.advance(STEP)
	check(int(arena.coins.live_count()) == 1 and wallet() == 0, "PAUSED: nothing is collected, even by a direct step")
	arena.toggle_pause()
	paused = true
	step_playing(arena, 20)
	check(int(arena.coins.live_count()) == 0 and wallet() == 20, "back in PLAYING the Coin is collected")
	# An open UPGRADE choice freezes it as well.
	spot = drop_coin(arena, Vector3(-5.0, 0.0, 0.0))
	stand_near(arena, spot, 1.0)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(int(arena.flow_state) == FLOW_UPGRADE, "an upgrade choice is open")
	for index in range(20):
		arena.advance_frame(STEP)
		arena.coins.advance(STEP)
	check(int(arena.coins.live_count()) == 1 and wallet() == 20, "UPGRADE: nothing is collected")
	await resolve_choices(arena)
	paused = true
	step_playing(arena, 20)
	check(int(arena.coins.live_count()) == 0 and wallet() == 40, "after the choice the Coin is collected")
	# Real travel: AREA_TRAVEL freezes, other areas keep their Coins.
	var home: StringName = arena.get_area_id()
	var surface_spot := drop_coin(arena, Vector3(5.0, 0.0, 5.0))
	check(surface_spot.is_finite() and int(arena.coins.model.area_count(home)) == 1, "a surface Coin lies in the home area")
	arena.travel.debug_enabled = true
	paused = false
	var travelled := bool(arena.travel.debug_travel_now(true))
	var during := int(arena.flow_state)
	var claims_during: int = arena.coins.claims_credited
	arena.coins.advance(STEP)
	check(travelled and during == FLOW_AREA_TRAVEL and int(arena.coins.claims_credited) == claims_during,
		"AREA_TRAVEL freezes collection")
	await frames(8)
	# The real travel finishes through deferred steps (fade out, swap, fade
	# in, resume policy): wait bounded frames until it actually left
	# AREA_TRAVEL, then resolve any legitimate arrival choice the resume policy
	# opened. The destination's own encounter (e.g. a Cistern INTRO) is left
	# to its real sequencing; nothing is forced.
	for travel_frame in range(TRAVEL_WAIT_FRAMES):
		if int(arena.flow_state) != FLOW_AREA_TRAVEL:
			break
		await frames(1)
	await resolve_choices(arena)
	paused = true
	var away: StringName = arena.get_area_id()
	if require(away != home and int(arena.flow_state) == FLOW_PLAYING, "the real travel arrived in another area"):
		var arrival: Vector3 = arena.player.global_position
		arena.player.global_position = Vector3(surface_spot.x, arrival.y, surface_spot.z)
		step_playing(arena, 20)
		await frames(1)
		paused = true
		check(int(arena.coins.model.area_count(home)) == 1 and int(arena.coins.visible_count()) == 0 and wallet() == 40,
			"standing on its spot elsewhere: the home Coin is neither drawn nor collected")
		arena.player.global_position = arrival
		var below := drop_coin(arena, Vector3(4.0, 0.0, 0.0))
		check(below.is_finite() and int(arena.coins.model.area_count(away)) == 1, "a Coin drops in the current (new) area")
		stand_near(arena, below, 1.0)
		step_playing(arena, 20)
		check(int(arena.coins.model.area_count(away)) == 0 and wallet() == 60 and int(arena.coins.model.area_count(home)) == 1,
			"the current area's Coin is collected; the home Coin stays owned by its area")
	# RESULT closes the ledger: nothing is paid on or after the result.
	var last := drop_coin(arena, Vector3(-4.0, 0.0, 0.0))
	check(last.is_finite(), "one more Coin before the result")
	var banked := wallet()
	arena.finish_run(false, &"hit")
	await frames(4)
	paused = true
	stand_near(arena, last, 0.5)
	arena.coins.advance(STEP)
	arena.advance_frame(STEP)
	check(int(arena.flow_state) == FLOW_RESULT and bool(arena.coins.is_closed()) and wallet() == banked,
		"RESULT: closed, uncollected Coins are not paid")
	var details: Dictionary = arena.get_result_details().economy
	check(int(details.coins) == banked and int(details.pickup_coins) == banked and int(details.coins_total) == banked
		and banked % 20 == 0 and banked >= 40, "the result screen shows exactly the collected Coins (%d)" % banked)
	check(not run.claims_open() and not bool(run.claim_coin_drop(1).ok), "the finished run (no window) refuses late claims")
	paused = false
	# Restart and Title pay nothing; the old run never reaches the new one.
	var second: Node = await make_arena()
	paused = true
	var second_run: ProgressRun = second.progress_run
	var pending := drop_coin(second, Vector3(5.0, 0.0, 0.0))
	var pending_drop := int(first_record(second).get("drop", 0))
	check(pending.is_finite() and pending_drop > 0, "a Coin is left on the ground before Restart")
	paused = false
	second.toggle_pause()
	second.leave_paused_run(true)
	await frames(8)
	var third: Node = current_scene
	check(third != second and third.progress_run != null and third.progress_run != second_run and wallet() == banked,
		"Restart: a new run, no automatic payout")
	check(not second_run.claims_open() and not bool(second_run.claim_coin_drop(pending_drop).ok) and wallet() == banked,
		"the restarted run's late claim is refused")
	check(int(third.coins.live_count()) == 0 and third.coins.authority == third.progress_run, "the new arena starts with no Coins")
	paused = true
	var title_coin := drop_coin(third, Vector3(5.0, 0.0, 0.0))
	paused = false
	third.toggle_pause()
	third.leave_paused_run(false)
	await frames(8)
	check(title_coin.is_finite() and wallet() == banked, "Title pays nothing for a Coin left on the ground")


# --------------------------------------------------------------- bosses --

func _scheduled_boss(arena: Node) -> Node3D:
	# Forces the NEXT scheduled BossDirector event and waits for its boss.
	paused = false
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	for attempt in range(1800):
		await physics_frame
		var current: Variant = arena.bosses.current_boss
		if current is Node3D and is_instance_valid(current) and (current as Node3D).is_inside_tree():
			emerge(current as Node3D)
			paused = true
			return current
	paused = true
	return null


func _test_bosses() -> void:
	lease()
	var arena: Node = await make_arena()
	var run: ProgressRun = arena.progress_run
	var boss := await _scheduled_boss(arena)
	if not require(boss != null and boss.is_in_group(&"bosses"), "a REAL scheduled boss arrived"):
		return
	var token := boss.get_instance_id()
	var cash := wallet()
	var points: int = gp.get_wallet_view(GUN).points
	kill(boss)
	check(int(run.runtime_bosses) == 1 and wallet() == cash and run.has_boss_coin_entitlement(token),
		"the verified boss pays NO Coins at the kill and owes one boss-chest entitlement")
	check(int(gp.get_wallet_view(GUN).points) == points + 2, "its +2 Skill Points are unchanged")
	var chest := {}
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.key) == "boss:%d" % token or String(record.key) == "hunter:%d" % token:
			chest = record
	if not require(not chest.is_empty(), "its reward chest was reserved"):
		return
	var claims: Array = arena.reward_chests.model.coin_claims_of(int(chest.id))
	check(claims.size() == 1 and int((claims[0] as Dictionary).token) == token and String((claims[0] as Dictionary).key) == String(chest.key),
		"the chest owes exactly ONE claim bound to this kill and this chest")
	var owed: Dictionary = arena.reward_chests.model.reward_of(int(chest.id))
	check(int(owed.get("cures", 0)) <= 1 and int(owed.get("levels", 0)) <= 1 and not bool(owed.get("cure_slot", true)),
		"the chest's existing Cure / level contents are unchanged")
	var outcomes: Array = []
	var catch := func(_id: int, outcome: Dictionary) -> void: outcomes.append(outcome.duplicate(true))
	arena.reward_chests.opened.connect(catch)
	var nested: Array = []
	var reopen := func() -> void: nested.append(bool(arena.reward_chests.try_open()))
	gp.profile_changed.connect(reopen)
	var opened := open_only_chest(arena)
	gp.profile_changed.disconnect(reopen)
	arena.reward_chests.opened.disconnect(catch)
	check(opened > 0 and wallet() == cash + 100, "opening the chest pays exactly 100 Coins")
	check(not nested.has(true) and wallet() == cash + 100, "a re-entrant open from the claim's listener pays nothing twice")
	check(not outcomes.is_empty() and int((outcomes[0] as Dictionary).get("boss_coins", 0)) == 100,
		"the opening outcome carries the ACTUALLY credited 100")
	check(int(gp.get_run_economy(run).boss_coins) == 100 and int(gp.get_run_economy(run).coins) == 100,
		"the run receipt names the boss chest share")
	check(RevealFixture.is_revealing(arena), "the opening is revealed")
	RevealFixture.settle(arena)
	check(RevealFixture.text(arena).contains("+100 Coins"), "the reveal shows the credited +100 Coins")
	await resolve_choices(arena)
	paused = true
	check(not bool(arena.reward_chests.try_open()) and not bool(arena._claim_boss_coins(token, String(chest.key)).ok)
		and wallet() == cash + 100, "the chest and a replayed claim never pay again")
	var lines: PackedStringArray = (load(GAME_OVER_PATH) as GDScript).call("economy_lines", arena.get_economy_result())
	check("\n".join(lines).contains("Including boss chests: +100 Coins"), "the result legend names the boss chest share")
	# An unattributed boss death: a verified victory but no Coin claim.
	lease()
	var plain_arena: Node = await make_arena()
	var plain := await _scheduled_boss(plain_arena)
	if require(plain != null, "a second real scheduled boss arrived"):
		plain.take_hit(float(plain.get("health")) + 1.0e6)
		check(int(plain_arena.progress_run.runtime_bosses) == 1 and chest_claims(plain_arena) == 0 and wallet() == 0,
			"an unattributed boss death owes and pays no Coins")
	# The Endless hunter: its ONE special chest owes and pays the 100 once.
	lease()
	var hunt: Node = await make_arena()
	paused = true
	hunt.bosses.schedule.next_event_time = 1200.0
	hunt.elapsed_time = 899.95
	hunt.run_state.immunity_remaining = 1.0e6
	hunt.advance_frame(0.1)
	var hunter: Node3D = null
	if bool(hunt.bosses.is_hunter_event_active()):
		hunt.bosses.advance(10.0, hunt.elapsed_time)
		await frames(2)
		paused = true
		hunter = hunt.bosses.get_boss()
		emerge(hunter)
	if require(hunter != null and bool(hunt.bosses.is_hunter_boss(hunter)), "the genuine Endless hunter spawned"):
		var hunter_token := hunter.get_instance_id()
		kill(hunter)
		var hunter_chest: Dictionary = {}
		for record: Dictionary in hunt.reward_chests.model.records():
			if String(record.key) == "hunter:%d" % hunter_token:
				hunter_chest = record
		check(not hunter_chest.is_empty() and hunt.reward_chests.model.coin_claims_of(int(hunter_chest.get("id", 0))).size() == 1
			and chest_claims(hunt) == 1, "the hunter's special chest (and no other) owes its boss Coins")
		await resolve_choices(hunt)
		paused = true
		check(open_only_chest(hunt) > 0 and wallet() == 100 and int(gp.get_run_economy(hunt.progress_run).boss_coins) == 100,
			"opening the hunter chest pays exactly 100 once")
		await resolve_choices(hunt)
	paused = false


# -------------------------------------------------------------- secured --

func _test_secured(mode: int) -> void:
	var tag := "Survive 5" if mode == MODE_SURVIVAL else "Survive 15"
	lease()
	var arena: Node = await make_arena(mode)
	paused = true
	var run: ProgressRun = arena.progress_run
	if mode == MODE_SURVIVAL_15:
		arena.bosses.schedule.update_plan(2000.0)
	# A genuine ground Coin BEFORE the finale (far from the player).
	var spot := drop_coin(arena, Vector3(7.0, 0.0, 0.0))
	check(spot.is_finite() and wallet() == 0, "%s: a ground Coin lies uncollected before the finale" % tag)
	var boss := await spawn_due_boss(arena, 300.0 if mode == MODE_SURVIVAL else 900.0)
	if not require(boss != null and is_instance_valid(boss), "%s: the real finale boss spawned" % tag):
		return
	var token := boss.get_instance_id()
	var results_before: int = gp.results_committed
	kill(boss)
	check(bool(arena.victory_secured) and int(arena.flow_state) == FLOW_SECURED, "%s: the finale kill SECURED the victory" % tag)
	var chest_id: int = arena.finale_chest_id
	check(chest_id > 0 and arena.reward_chests.model.coin_claims_of(chest_id).size() == 1 and wallet() == 0,
		"%s: the ONE finale chest owes the boss Coins; nothing is paid at the kill" % tag)
	check(String(arena.reward_chests.model.get_record(chest_id).get("key", "")) == "timed_finale:%d" % token,
		"%s: under the finale key of THIS kill" % tag)
	await frames(2)
	paused = true
	check(run.state == ProgressRun.State.FINISHED and int(gp.results_committed) == results_before + 1,
		"%s: the result was committed ONCE at the end of the finale frame (not delayed)" % tag)
	check(bool(gp.has_reward_window(run)) and run.claims_open() and gp.get_active_run() == null,
		"%s: the narrow reward window is open while no run is active" % tag)
	check(int(arena.coins.live_count()) == 1 and wallet() == 0, "%s: the ground Coin is NOT swept or paid automatically" % tag)
	# Collect it by hand during the reward walk.
	stand_near(arena, spot, 1.0)
	await secured_steps(arena, 160, func() -> bool: return int(arena.coins.live_count()) == 0)
	check(int(arena.coins.live_count()) == 0 and wallet() == 20 and int(gp.get_run_economy(run).pickup_coins) == 20,
		"%s: a ground Coin collected during SECURED is credited to the finished run" % tag)
	# Open the finale chest in the window.
	await resolve_choices(arena)
	paused = true
	var opened := open_only_chest(arena)
	check(opened == chest_id and wallet() == 120 and int(gp.get_run_economy(run).boss_coins) == 100,
		"%s: the finale chest pays its 100 boss Coins in the window" % tag)
	check(not bool(arena.reward_chests.try_open()) and wallet() == 120, "%s: never twice" % tag)
	check(not run.record_kill(&"walker", 1, true) and not run.record_qualified_seconds(9999)
		and int(gp.results_committed) == results_before + 1, "%s: the window reopened no kill, time or result" % tag)
	# Run on to the real RESULT (choices through their real paths).
	for attempt in range(60):
		if int(arena.results_shown) > 0:
			break
		await secured_steps(arena, 10)
		await frames(1)
		paused = true
	check(int(arena.results_shown) == 1 and bool(arena._result_victory) and int(gp.results_committed) == results_before + 1,
		"%s: one victory RESULT, nothing committed twice" % tag)
	check(not bool(gp.has_reward_window(run)) and not run.claims_open() and not bool(run.claim_boss_coins(token,
		"timed_finale:%d" % token).ok) and wallet() == 120, "%s: RESULT closed the window for good" % tag)
	var details: Dictionary = arena.get_result_details().economy
	check(int(details.coins) == 120 and int(details.boss_coins) == 100 and int(details.pickup_coins) == 20
		and int(details.coins_total) == 120, "%s: the result readout includes the reward walk (120 = 100 + 20)" % tag)
	var summary := String(arena.game_over.summary.text)
	check(summary.contains(LocText.tr_format("Coins earned: +{coins} (total {total})", {"coins": 120, "total": 120}))
		and summary.contains(LocText.tr_format("Including boss chests: +{coins} Coins", {"coins": 100})),
		"%s: the result screen shows +120 and the boss chest share" % tag)
	paused = false
	# Restart from the reward walk: the window closes, nothing is paid late.
	lease()
	var walk: Node = await make_arena(mode)
	paused = true
	var walk_run: ProgressRun = walk.progress_run
	if mode == MODE_SURVIVAL_15:
		walk.bosses.schedule.update_plan(2000.0)
	var walk_spot := drop_coin(walk, Vector3(7.0, 0.0, 0.0))
	var walk_drop := int(first_record(walk).get("drop", 0))
	var walk_boss := await spawn_due_boss(walk, 300.0 if mode == MODE_SURVIVAL else 900.0)
	if not require(walk_boss != null and walk_spot.is_finite(), "%s: a second finale with a ground Coin" % tag):
		return
	var walk_token := walk_boss.get_instance_id()
	kill(walk_boss)
	await frames(2)
	paused = true
	check(bool(gp.has_reward_window(walk_run)), "%s: the second run's window is open" % tag)
	await resolve_choices(walk)
	paused = false
	walk.toggle_pause()
	walk.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != walk and fresh.progress_run != null and fresh.progress_run != walk_run and not walk_run.claims_open()
		and not bool(gp.has_reward_window(walk_run)), "%s: Restart from the reward walk closed the window" % tag)
	check(not bool(walk_run.claim_coin_drop(walk_drop).ok) and not bool(walk_run.claim_boss_coins(walk_token,
		"timed_finale:%d" % walk_token).ok) and wallet() == 0, "%s: late claims of the old run pay nothing" % tag)
	check(fresh.progress_run.is_active() and int(gp.get_run_economy(fresh.progress_run).coins) == 0,
		"%s: nothing of the old run reached the new one" % tag)
	paused = false


# -------------------------------------------------------------- cistern --

func _clear_cistern(arena: Node) -> Node:
	# The genuine Cistern trial (shortened wave plan, Shared Progression suite
	# pattern). Its enemies die by UNATTRIBUTED hits, so no Coin roll happens.
	var trial: Node = null
	for encounter: Node in arena.encounters:
		if encounter.get("wave_plan") is Array and encounter.get("reward_chest_id") != null:
			trial = encounter
	if trial == null:
		return null
	trial.wave_plan = [[{"id": "walker", "count": 1}]]
	arena.travel.debug_enabled = true
	if not bool(arena.travel.debug_travel_now(true)):
		return null
	await frames(8)
	paused = true
	for step in range(240):
		if int(trial.phase) == TRIAL_COMPLETE:
			break
		if int(arena.flow_state) != FLOW_PLAYING:
			await resolve_choices(arena)
			paused = true
			continue
		arena.run_state.immunity_remaining = 1.0e6
		arena.advance_frame(0.25)
		if int(trial.phase) == TRIAL_WAVE:
			for enemy in arena.enemies.get_children():
				if not bool(enemy.get("is_dead")) and enemy.has_method("take_hit"):
					enemy.call("take_hit", float(enemy.get("health")) + 1.0)
	await resolve_choices(arena)
	paused = true
	return trial


func _test_cistern() -> void:
	lease()
	var arena: Node = await make_arena()
	var trial: Node = await _clear_cistern(arena)
	if not require(trial != null and int(trial.phase) == TRIAL_COMPLETE and int(trial.reward_chest_id) > 0,
			"a genuine (shortened) Cistern clear reserved its chest"):
		return
	var id := int(trial.reward_chest_id)
	check(arena.reward_chests.model.coin_claims_of(id).is_empty() and int(arena.coins.rolls) == 0,
		"the Cistern chest owes no boss Coin claim; the trial rolled no Coin")
	var cash := wallet()
	var points: int = gp.get_wallet_view(GUN).points
	for step in range(16):
		arena.reward_chests.advance(0.016)
	var point: Variant = arena.reward_chests.get_chest_point(id)
	if not require(point is Vector3, "the Cistern chest was placed"):
		return
	for enemy in arena.enemies.get_children():
		enemy.get_parent().remove_child(enemy)
		enemy.queue_free()
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	check(bool(arena.reward_chests.try_open()), "the real interaction opened the Cistern chest")
	check(wallet() == cash + 100 and int(gp.get_wallet_view(GUN).points) == points + 2,
		"it pays EXACTLY 100 Coins + 2 Skill Points (never also a generic Coin claim)")
	var receipt: Dictionary = gp.get_run_economy(arena.progress_run)
	check(int(receipt.trial_coins) == 100 and int(receipt.trial_points) == 2 and int(receipt.boss_coins) == 0
		and int(receipt.pickup_coins) == 0 and int(receipt.coins) == 100, "the receipt: the trial share only")
	RevealFixture.settle(arena)
	await resolve_choices(arena)
	paused = true
	check(not bool(arena.reward_chests.try_open()) and not bool(arena.progress_run.claim_trial_reward(&"cistern_trial",
		"encounter:cistern_trial_cleared").ok) and wallet() == cash + 100, "a replay pays nothing")
	var lines: PackedStringArray = (load(GAME_OVER_PATH) as GDScript).call("economy_lines", arena.get_economy_result())
	var text := "\n".join(lines)
	check(text.contains("Including the Cistern chest: +100 Coins, +2 Skill Points") and not text.contains("Including boss chests"),
		"the result legend names the Cistern share and no boss share")
	paused = false
