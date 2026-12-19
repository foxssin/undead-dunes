extends SceneTree

# ---------------------------------------------------------------------------
# OASIS POOL: the oasis reward pool (twelve options, three random distinct
# available cards, one shared blessing slot). Headless; pure models first,
# then REAL composed arenas under all four persistence leases; the real
# input/locale/audio/progress files are compared by SHA-256 before and after.
#
#   data/rules   twelve unique option ids, 6 instant + 6 blessings, weights
#                (common 100, Fresh Insight / Cleansing Spring 25), the
#                approved numbers of every blessing, sanitizing of broken
#                weights/duplicates, the Shelter blessings unchanged
#   draw         exactly three unique cards, one per category when available,
#                fixed-seed reproducibility, varied positions (shuffle),
#                weighted rarity over many seeds (no exact frequencies),
#                rare/zero/huge weights, empty categories filled, frozen
#                offers that never redraw or consume the reward RNG
#   availability full pouch, no Cure, ground cap, closed ledgers, the weapon
#                floor, an expired run
#   claims       stale/unknown/double/disabled/failed claims change nothing;
#                each of the twelve effects on pure models; mutable state is
#                re-checked (greyed out, never swapped); a refusing world
#                service runs first so nothing partial happens
#   slot         BlessingState kinds, refresh/replace, ward charges, the
#                Steady Pulse boundary split, snapshots v1/v2 and malformed
#                input, HUD text with charges
#   run state    the countdown share, heal immunity, ward immunity, the
#                Offering trade
#   shard bonus  quarter-XP carry, merge/split, frozen at collection, the
#                shared 16-grant budget, huge bundles, conservation
#   arena        composition and RNG isolation; the real modal (reopen,
#                locale, stale/double clicks, menu slot, keyboard, controller);
#                every reward through a real oasis for the relevant
#                characters (physical Supplies/Cure pickups, healing and
#                recovery, the trade, one bonus level and the maxed-build
#                Mastery fallback, Resonance on its own owner with unchanged
#                drop gates, damage once per hit and payload, the Pulse
#                boundary, the Ward's three accepted hits vs rejected
#                contacts, the Talisman's pickups, owed XP, budget and
#                reentrant listeners); replacement/refresh, the Shelter
#                blessing, travel, Restart; Timed Survival and the Cistern
#                never offer an oasis; caps, mutations and other RNG streams
#                unchanged
# Waits are fixed step counts (or the menu's 350 ms arming delay).
#
# Autoload-dependent production classes (the controllers) are reached only
# through the live arena at runtime, never named in this script.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/oasis_pool.gd
# Prints "OASIS POOL checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const RULES := "res://data/run/standard_oasis_reward_rules.tres"
const RUN_RULES := "res://data/run/standard_run_rules.tres"
# Enemy melee / explicit hostile profiles: the explicit infecting source of spawn_walker() (see
# there); loaded at runtime (a Node fixture is never preloaded here).
const EXPLICIT_SOURCE := "res://tests/fixtures/explicit_attack_source.gd"
const KEPT_LANTERN := "res://data/blessings/kept_lantern.tres"
const HUNTERS_SCENT := "res://data/blessings/hunters_scent.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const CHARACTERS := [GUNSLINGER, REAPER, SCATTERGUNNER]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_OASIS := 5
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const STEP := 0.05
const SEED := 5151
const PAD := 4
const MASTERY := &"dune_mastery"
# CHANGED CONTRACT (Oasis catalogue, docs/ARCHITECTURE.md "Medkits"):
# the appended instant card mend_wounds (+25 HP, only below full health)
# joins the pool: 13 option ids, 7 instant options.
const ALL_IDS: Array[StringName] = [&"drink", &"supplies", &"fresh_insight", &"resonant_water",
	&"cleansing_spring", &"offering", &"swift_sands", &"suns_fury", &"desert_hunter", &"steady_pulse",
	&"oasis_ward", &"buried_talisman", &"mend_wounds"]
const INSTANTS: Array[StringName] = [&"drink", &"supplies", &"fresh_insight", &"resonant_water",
	&"cleansing_spring", &"offering", &"mend_wounds"]

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true
# Whether the tree was unpaused by the game itself when resolve_modals last
# saw the run back in PLAYING/SECURED/RESULT (before the fixture re-paused it).
var last_resume_unpaused := false


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func near(a: float, b: float, epsilon: float = 0.0001) -> bool:
	return absf(a - b) <= epsilon


func _keyed(value: String, key: String, english: String) -> bool:
	# Exactly the stable message key, with its independent English en.po text.
	return value == key and LocText.is_key(key) and LocText.source(key) == english


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics_frames(count: int) -> void:
	for index in range(count):
		await physics_frame


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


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
	# Pure models.
	_test_rules_and_data()
	_test_draw()
	_test_availability()
	_test_claims_pure()
	_test_blessing_state()
	_test_run_state_hooks()
	_test_shard_bonus_model()
	# Real arenas.
	await _test_composition_and_streams()
	await _test_real_modal()
	await _test_menu_input()
	for character: int in CHARACTERS:
		await _test_drink(character)
	await _test_supplies()
	await _test_fresh_insight()
	await _test_resonant_water()
	for character: int in CHARACTERS:
		await _test_walk_and_attack(character)
	await _test_attack_floor_filter()
	for character: int in CHARACTERS:
		await _test_desert_hunter(character)
	await _test_steady_pulse()
	await _test_oasis_ward()
	await _test_ward_fatal_and_refresh()
	await _test_cleansing_spring()
	await _test_buried_talisman()
	await _test_offering()
	await _test_shared_slot_and_shelter()
	await _test_travel_restart_and_hud()
	await _test_mode_exclusions()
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
	print("OASIS POOL checks=%d failures=%d" % [checks, failures])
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


func standard_state() -> RunState:
	return RunState.new(load(RUN_RULES) as RunRules)


func pool_rules(weights: Dictionary) -> OasisRewardRules:
	# A TEST-ONLY copy of the shipped rules where only the given options can
	# be drawn (every other option weight is 0). The shared file is untouched.
	var shipped: OasisRewardRules = load(RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in ALL_IDS:
		all[id] = 0.0
	# Insight choice sources: the appended Sharpened Sight option is also 0 unless a
	# test asks for it (a missing id would get its default weight).
	all[&"sharpened_sight"] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


func full_context() -> Dictionary:
	return {"interval": 0.45, "interval_floor": 0.25, "walk_speed": 8.0, "damage": 1.0, "can_deposit": true,
		"site": Vector3(3.0, 0.0, 4.0), "ground_cure_room": true, "resonance_ready": true, "resonance_remaining": 0.0}


func fingerprint(state: RunState, blessings: BlessingState) -> String:
	return str(state.to_snapshot()) + "|" + str(blessings.to_snapshot())


func _svc_deposit(xp: int, site: Vector3, calls: Dictionary, answer: int) -> int:
	calls["deposit"] = int(calls.get("deposit", 0)) + 1
	calls["deposit_xp"] = xp
	calls["deposit_site"] = site
	return answer


func _svc_cure(site: Vector3, calls: Dictionary, answer: bool) -> bool:
	calls["cure"] = int(calls.get("cure", 0)) + 1
	calls["cure_site"] = site
	return answer


func _svc_resonance(calls: Dictionary, answer: bool) -> bool:
	calls["resonance"] = int(calls.get("resonance", 0)) + 1
	return answer


func fake_services(calls: Dictionary, ok: bool = true) -> Dictionary:
	return {"deposit_shards": _svc_deposit.bind(calls, 7 if ok else 0), "place_cure": _svc_cure.bind(calls, ok),
		"grant_resonance": _svc_resonance.bind(calls, ok)}


func offer_with(option: StringName, state: RunState, blessings: BlessingState, context: Dictionary,
		seed_value: int = 17) -> OasisRewardModel:
	# A pure model whose offer certainly holds `option` (only it and two
	# always-available fillers can be drawn).
	var weights := {option: 100.0, &"fresh_insight": 100.0, &"steady_pulse": 100.0}
	if option == &"fresh_insight":
		weights = {option: 100.0, &"supplies": 100.0, &"steady_pulse": 100.0}
	elif option == &"steady_pulse":
		weights = {option: 100.0, &"fresh_insight": 100.0, &"oasis_ward": 100.0}
	var model := OasisRewardModel.new(pool_rules(weights), seed_value)
	model.create_offer(state, blessings, context)
	return model


func new_arena(character: int = GUNSLINGER, mode: int = MODE_ENDLESS, rules: OasisRewardRules = null) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, SEED)
	if rules != null:
		arena.set("oasis_reward_rules", rules)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func open_oasis(arena: Node) -> bool:
	# The REAL path: the field places a site, the player stands in its ring,
	# the channel completes in a PLAYING step, the offer is drawn and the
	# OASIS modal opens deferred. The tree stays paused for exact timing.
	paused = true
	if int(arena.flow_state) != FLOW_PLAYING:
		return false
	# A site the field rolled by itself during stepped play is used as is.
	if not is_instance_valid(arena.oases.site) and not bool(arena.oases.debug_spawn_now()):
		return false
	var site: Vector3 = arena.oases.site.global_position
	arena.player.global_position = site + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(3)
	return int(arena.flow_state) == FLOW_OASIS and bool(arena.oasis.rewards.has_offer()) \
		and bool(arena.oasis_menu.visible)


func reset_oasis(arena: Node) -> void:
	# Fixture shortcut for a SECOND visit in one arena: end the used oasis'
	# cooldown and let its dry animation finish (the real field paths).
	arena.oases.model.cooldown_remaining = 0.0
	arena.oases.advance(2.5, arena.elapsed_time)
	await frames(2)


func site_of(arena: Node) -> Vector3:
	var point: Variant = arena.oases.get_site_position()
	return point if point is Vector3 else Vector3.ZERO


func claim(arena: Node, option: StringName) -> bool:
	var before: int = arena.oasis.claims
	arena.oasis.choose(arena.oasis.rewards.token, option)
	return int(arena.oasis.claims) == before + 1


func resolve_modals(arena: Node) -> void:
	# Resolves real UPGRADE/MUTATION choices until the run is back in
	# PLAYING/SECURED/RESULT. The REAL resume (arena._enter_flow) unpauses the
	# tree; that observation is kept in `last_resume_unpaused` for the explicit
	# coverage checks. Then the fixture's paused tree is restored, so callers
	# keep exact stepped timing (only advance_frame/steps move PLAYING time and
	# a plain `await frames()` never ticks the run).
	for attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			last_resume_unpaused = not paused
			paused = true
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(1)


func collect_playing(arena: Node, max_frames: int = 400, min_frames: int = 12) -> int:
	# PLAYING frames until nothing flies or is owed (choices resolved through
	# the real modal); bounded. The first `min_frames` always run, so a shard
	# still lying on the ground inside the radius starts and ends its flight.
	var used := 0
	for attempt in range(max_frames):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING:
			if used >= min_frames and arena.shards.model.moving_count() == 0 \
					and int(arena.shards.model.total_owed()) == 0:
				return used
			arena.advance_frame(STEP)
			used += 1
		elif state == FLOW_UPGRADE or state == FLOW_MUTATION:
			# resolve_modals itself restores the fixture's paused tree.
			await resolve_modals(arena)
			paused = true
		else:
			return used
	return used


func steps(arena: Node, total: float, step: float = STEP) -> void:
	for index in range(roundi(total / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func spawn_walker(arena: Node, point: Vector3) -> Node3D:
	# CHANGED CONTRACT (enemy melee, docs/ARCHITECTURE.md "Enemy melee"): this helper only
	# provides an INFECTING source for the judge checks of the ward / immunity
	# / cure order below.
	# CHANGED CONTRACT (body contact never hurts):
	# OLD the Bloated's plain BODY was the legacy contact infection source; NEW
	# no enemy body ever harms, so the source is the explicit-attack fixture
	# (tests/fixtures/explicit_attack_source.gd) carrying the Bloated's REAL
	# shipped death-poison profile (15 HP + infects), judged by the unchanged
	# production judge. Every assertion is unchanged (five accepted hits cost
	# 75 HP: never a health death).
	var source: Node3D = (load(EXPLICIT_SOURCE) as GDScript).new()
	source.name = "ExplicitAttackSource"
	source.call(&"configure_bloated_poison")
	arena.add_child(source)
	source.global_position = point
	return source


func contact(arena: Node, enemy: Node3D) -> bool:
	# The REAL contact judge (Sand Step protection, immunity, cures first);
	# true when it was an ACCEPTED hit.
	return bool(arena.combat._try_contact_hit(enemy))


func max_build(arena: Node) -> void:
	# Five selected skills, every one maxed, through the real apply() path.
	var upgrades: UpgradeState = arena.player.upgrades
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for attempt in range(80):
		if upgrades.is_build_complete():
			return
		var offer: Array[StringName] = upgrades.generate_offers(rng, 3)
		var picked := false
		for id in offer:
			if id != MASTERY and arena.player.apply_upgrade(id):
				picked = true
				break
		if not picked:
			return


# ------------------------------------------------------------------- data --

func _test_rules_and_data() -> void:
	var shipped: OasisRewardRules = load(RULES)
	check(shipped != null, "the shipped oasis reward rules load")
	var rules := shipped.sanitized()
	var ids := rules.option_ids()
	var unique := {}
	for id in ids:
		unique[id] = true
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): Sharpened
	# Sight (+1 Insight) is REMOVED again (Insight is the permanent shared
	# node): back to six instant options; no other weight changed.
	# CHANGED CONTRACT (Mend Wounds): OLD twelve ids; NEW thirteen (mend_wounds appended).
	check(ids.size() == 13 and unique.size() == 13, "thirteen unique option ids (%s)" % str(ids))
	for id in ALL_IDS:
		check(ids.has(id), "the pool holds %s" % id)
	check(not ids.has(&"sharpened_sight") and OasisRewardRules.REMOVED_OPTIONS.has(&"sharpened_sight"),
		"the pool no longer holds sharpened_sight (listed as removed)")
	# CHANGED CONTRACT (Mend Wounds): OLD six instant options; NEW seven (Mend Wounds
	# APPENDED last, so every older option keeps its draw position).
	check(OasisRewardRules.INSTANT_OPTIONS.size() == 7 and rules.blessing_ids().size() == 6
		and OasisRewardRules.INSTANT_OPTIONS[6] == &"mend_wounds", "seven instant options (Mend Wounds last) and six blessings")
	for id in ALL_IDS:
		var expected := 25.0 if id == &"fresh_insight" or id == &"cleansing_spring" else 100.0
		check(near(rules.weight_of(id), expected), "%s has relative weight %d" % [id, roundi(expected)])
	check(near(rules.weight_of(&"sharpened_sight"), 0.0), "sharpened_sight has no weight (not in the pool)")
	check(near(rules.supplies_xp_fraction, 0.5) and rules.supplies_min_xp == 1, "Supplies: max(1, floor(0.50 x requirement))")
	check(near(rules.drink_immunity_seconds, 4.0), "Drink Deeply heals with max(immunity, 4 s)")
	# [kind, bonus, duration, name key, English name, card title key, English title]
	var expect := {
		&"swift_sands": [BlessingDefinition.KIND_MOVE_SPEED, 0.20, 45.0, "oasis.flowing_sands", "Flowing Sands",
			"oasis.flowing_sands_caps", "FLOWING SANDS"],
		&"suns_fury": [BlessingDefinition.KIND_ATTACK_RATE, 0.20, 45.0, "oasis.suns_fury", "Sun's Fury",
			"oasis.suns_fury_caps", "SUN'S FURY"],
		&"desert_hunter": [BlessingDefinition.KIND_WEAPON_DAMAGE, 0.25, 45.0, "oasis.desert_hunter", "Desert Hunter",
			"oasis.desert_hunter_caps", "DESERT HUNTER"],
		&"steady_pulse": [BlessingDefinition.KIND_INFECTION_SLOW, 0.40, 60.0, "oasis.steady_pulse", "Steady Pulse",
			"oasis.steady_pulse_caps", "STEADY PULSE"],
		&"buried_talisman": [BlessingDefinition.KIND_SHARD_XP, 0.25, 60.0, "oasis.buried_talisman", "Buried Talisman",
			"oasis.buried_talisman_caps", "BURIED TALISMAN"],
	}
	for id: StringName in expect:
		var definition := rules.get_blessing(id)
		var row: Array = expect[id]
		check(definition != null and definition.kind == int(row[0]) and near(definition.bonus, float(row[1]))
			and near(definition.duration_seconds, float(row[2])) and _keyed(definition.display_name, row[3], row[4])
			and _keyed(definition.title_name, row[5], row[6])
			and not definition.is_charge_based(), "%s has the approved values" % id)
	check(near(rules.get_blessing(&"steady_pulse").get_countdown_scale(), 0.6), "Steady Pulse: countdown x0.60")
	var ward := rules.get_blessing(&"oasis_ward")
	check(ward != null and ward.is_charge_based() and ward.charges == 3 and near(ward.immunity_seconds, 4.0)
		and _keyed(ward.display_name, "oasis.oasis_ward", "Oasis Ward") and _keyed(ward.title_name, "oasis.oasis_ward_caps", "OASIS WARD"),
		"Oasis Ward: three charges of 4 s, no timer")
	var defaults := OasisRewardRules.default_blessings()
	var same := defaults.size() == rules.blessings.size()
	for index in range(mini(defaults.size(), rules.blessings.size())):
		var a: BlessingDefinition = defaults[index]
		var b: BlessingDefinition = rules.blessings[index]
		same = same and a.id == b.id and a.kind == b.kind and near(a.bonus, b.bonus) \
			and near(a.duration_seconds, b.duration_seconds) and a.charges == b.charges and near(a.immunity_seconds, b.immunity_seconds)
	check(same, "the built-in fallback matches the shipped blessings")
	# Broken data is sanitized, never trusted.
	var broken := OasisRewardRules.new()
	broken.option_weights = {&"drink": -5.0, &"supplies": NAN, "offering": "x", &"fresh_insight": 1.0e9, &"nonsense": 50.0}
	var fake := BlessingDefinition.new()
	fake.id = &"drink"
	fake.display_name = "Fake"
	var list: Array[BlessingDefinition] = [shipped.blessings[0], shipped.blessings[0], fake]
	broken.blessings = list
	var clean := broken.sanitized()
	check(near(clean.weight_of(&"drink"), 0.0) and near(clean.weight_of(&"supplies"), 100.0)
		and near(clean.weight_of(&"offering"), 100.0) and near(clean.weight_of(&"fresh_insight"), OasisRewardRules.MAX_WEIGHT)
		and not clean.option_weights.has(&"nonsense"), "weights: negative -> 0, invalid -> default, huge -> bounded, unknown ignored")
	# CHANGED CONTRACT (shared progression): six instant options (Sharpened Sight
	# removed) + the one surviving blessing = 7. CHANGED CONTRACT (Mend Wounds): seven
	# instant options (Mend Wounds) + the one surviving blessing = 8.
	check(clean.blessings.size() == 1 and clean.option_ids().size() == 8,
		"a duplicate blessing id and a blessing named like an instant option are dropped")
	# ABANDONED CARAVAN patch (deliberate): the two identity blessings were
	# reworked from the shared +12% walk speed into Kept Lantern (+1 s
	# accepted-hit immunity, new appended kind HIT_IMMUNITY) and Hunter's
	# Scent (+20% weapon hit damage, Desert Hunter's WEAPON_DAMAGE kind), both
	# 45 active seconds. The contract kept here is unchanged: stable ids, exact
	# approved numbers and never an oasis pool option.
	var lantern: BlessingDefinition = load(KEPT_LANTERN)
	var scent: BlessingDefinition = load(HUNTERS_SCENT)
	check(lantern.id == &"kept_lantern" and lantern.kind == BlessingDefinition.KIND_HIT_IMMUNITY
		and near(lantern.sanitized().immunity_seconds, 1.0) and near(lantern.duration_seconds, 45.0)
		and lantern.sanitized().has_effect(), "kept_lantern: +1 s accepted-hit immunity for 45 s")
	check(scent.id == &"hunters_scent" and scent.kind == BlessingDefinition.KIND_WEAPON_DAMAGE
		and near(scent.bonus, 0.20) and near(scent.duration_seconds, 45.0), "hunters_scent: +20% weapon hit damage for 45 s")
	for definition: BlessingDefinition in [lantern, scent]:
		check(not rules.option_ids().has(definition.id), "%s stays outside the oasis pool" % definition.id)
	# Unchanged neighbours of this patch.
	# MUTATION POOL V2 (intentional change): eight definitions with the
	# approved additive deltas (Infected Arm +30% damage, Fevered Body +25%
	# rate) replace the former three multipliers (1.25 / 1.2).
	check(MutationState.DEFINITIONS.size() == 8 and near(MutationState.get_definition(&"infected_arm").damage_delta, 0.3)
		and near(MutationState.get_definition(&"fevered_body").attack_rate_delta, 0.25), "mutation pool and values as approved")
	check(DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240, "the shipped live enemy cap stays 240")


# ------------------------------------------------------------------- draw --

func _test_draw() -> void:
	var rules: OasisRewardRules = load(RULES)
	var state := standard_state()
	var blessings := BlessingState.new()
	var context := full_context()
	var bad := 0
	var both_categories := 0
	var counts := {}
	var instant_positions := {}
	var orders := {}
	var seed_count := 600
	for seed_value in range(1, seed_count + 1):
		var model := OasisRewardModel.new(rules, seed_value)
		model.create_offer(state, blessings, context)
		var ids := model.option_ids()
		var unique := {}
		var instants := 0
		var blessing_cards := 0
		for index in range(ids.size()):
			unique[ids[index]] = true
			counts[ids[index]] = int(counts.get(ids[index], 0)) + 1
			if INSTANTS.has(ids[index]):
				instants += 1
				instant_positions[index] = true
			else:
				blessing_cards += 1
		if ids.size() != 3 or unique.size() != 3:
			bad += 1
		if instants >= 1 and blessing_cards >= 1:
			both_categories += 1
		orders[str(ids)] = true
	check(bad == 0, "every offer holds exactly three distinct cards (%d bad of %d)" % [bad, seed_count])
	check(both_categories == seed_count, "every offer holds an instant AND a blessing when both exist")
	check(instant_positions.size() == 3, "card positions are shuffled (an instant appeared at %d positions)" % instant_positions.size())
	check(orders.size() > 50, "seeds produce varied offers (%d distinct)" % orders.size())
	var common_min := 1 << 30
	for id in [&"drink", &"supplies", &"resonant_water"]:
		common_min = mini(common_min, int(counts.get(id, 0)))
	var fresh := int(counts.get(&"fresh_insight", 0))
	var spring := int(counts.get(&"cleansing_spring", 0))
	check(fresh > 0 and spring > 0, "rare options do appear (%d / %d)" % [fresh, spring])
	check(fresh < common_min and spring < common_min,
		"rare options appear less often than any common instant (%d, %d < %d)" % [fresh, spring, common_min])
	# CHANGED CONTRACT (Mend Wounds): mend_wounds
	# is offered only below full health. The fixture above is a FRESH run at
	# full HP, so it correctly never draws it. Its positive coverage comes from
	# the WOUNDED pass below. The id keeps its own "drawn over many seeds"
	# assertion (no id is dropped), and the full-HP loop is unchanged.
	var wounded := standard_state()
	check(wounded.apply_player_hit(40.0, false) == RunState.HIT_DAMAGED and near(wounded.hp, 60.0)
		and wounded.needs_healing() and not wounded.is_infected() and wounded.cures == state.cures,
		"fixture: a wounded, uninfected run (60 / 100 HP, the same pouch)")
	# A copy of the shipped rules whose ONLY change is Mend Wounds at weight 0.
	var no_mend_rules := rules.sanitized()
	no_mend_rules.option_weights[&"mend_wounds"] = 0.0
	var wounded_counts := {}
	var parity_breaks := 0
	for seed_value in range(1, seed_count + 1):
		var wounded_model := OasisRewardModel.new(rules, seed_value)
		wounded_model.create_offer(wounded, blessings, context)
		for id in wounded_model.option_ids():
			wounded_counts[id] = int(wounded_counts.get(id, 0)) + 1
		var healthy_model := OasisRewardModel.new(rules, seed_value)
		healthy_model.create_offer(state, blessings, context)
		var filtered_model := OasisRewardModel.new(no_mend_rules, seed_value)
		filtered_model.create_offer(wounded, blessings, context)
		if healthy_model.option_ids() != filtered_model.option_ids():
			parity_breaks += 1
	for id in ALL_IDS:
		if id == &"mend_wounds":
			check(int(wounded_counts.get(id, 0)) > 0, "%s is drawn over many seeds (wounded run, %d draws)"
				% [id, int(wounded_counts.get(id, 0))])
		elif id != &"offering":
			check(int(counts.get(id, 0)) > 0, "%s is drawn over many seeds" % id)
	check(int(counts.get(&"offering", 0)) == 0, "no carried Cure: Offering is never drawn")
	check(int(counts.get(&"mend_wounds", 0)) == 0, "full health: Mend Wounds is never drawn (%d)" % int(counts.get(&"mend_wounds", 0)))
	check(parity_breaks == 0, "seed parity: full-HP draws equal wounded draws from the pool without Mend Wounds (%d of %d differ)"
		% [parity_breaks, seed_count])
	# Fixed-seed reproducibility.
	var first := OasisRewardModel.new(rules, 99)
	var second := OasisRewardModel.new(rules, 99)
	first.create_offer(state, blessings, context)
	second.create_offer(state, blessings, context)
	check(first.option_ids() == second.option_ids() and first.rng.state == second.rng.state, "the same seed draws the same cards in the same order")
	# Frozen: a later call returns the SAME offer and consumes nothing.
	var token := first.token
	var ids_before := first.option_ids()
	var rng_state: int = first.rng.state
	var draws := first.rng_draws
	state.cures = 1
	check(first.create_offer(state, blessings, {}) == token and first.option_ids() == ids_before
		and first.rng.state == rng_state and first.rng_draws == draws and first.offers_created == 1,
		"a pending offer never redraws, recalculates or consumes the reward RNG")
	state.cures = 0
	# Rarity is configurable.
	var none_rules := pool_rules({&"drink": 100.0, &"supplies": 100.0, &"fresh_insight": 0.0, &"swift_sands": 100.0,
		&"suns_fury": 100.0})
	var heavy_rules := pool_rules({&"drink": 100.0, &"supplies": 100.0, &"fresh_insight": 10000.0, &"swift_sands": 100.0,
		&"suns_fury": 100.0})
	var zero_seen := 0
	var heavy_seen := 0
	var drink_seen := 0
	for seed_value in range(1, 121):
		var zero_model := OasisRewardModel.new(none_rules, seed_value)
		zero_model.create_offer(state, blessings, context)
		if zero_model.option_ids().has(&"fresh_insight"):
			zero_seen += 1
		var heavy := OasisRewardModel.new(heavy_rules, seed_value)
		heavy.create_offer(state, blessings, context)
		if heavy.option_ids().has(&"fresh_insight"):
			heavy_seen += 1
		if heavy.option_ids().has(&"drink"):
			drink_seen += 1
	check(zero_seen == 0, "a zero weight removes an option")
	check(heavy_seen > drink_seen, "a large weight makes an option more frequent (%d > %d)" % [heavy_seen, drink_seen])
	# Empty categories are filled from the remaining pool.
	var only_blessings := pool_rules({&"swift_sands": 100.0, &"suns_fury": 100.0, &"steady_pulse": 100.0, &"oasis_ward": 100.0})
	var only_instants := pool_rules({&"drink": 100.0, &"supplies": 100.0, &"fresh_insight": 25.0, &"resonant_water": 100.0})
	var blessing_model := OasisRewardModel.new(only_blessings, 5)
	blessing_model.create_offer(state, blessings, context)
	var instant_model := OasisRewardModel.new(only_instants, 5)
	instant_model.create_offer(state, blessings, context)
	var all_blessings := blessing_model.option_ids().size() == 3
	for id in blessing_model.option_ids():
		all_blessings = all_blessings and not INSTANTS.has(id)
	var all_instants := instant_model.option_ids().size() == 3
	for id in instant_model.option_ids():
		all_instants = all_instants and INSTANTS.has(id)
	check(all_blessings and all_instants, "a genuinely empty category is filled from the other one (still three cards)")


func _test_availability() -> void:
	var rules: OasisRewardRules = load(RULES)
	var model := OasisRewardModel.new(rules, 3)
	var state := standard_state()
	var blessings := BlessingState.new()
	var context := full_context()
	# Mend Wounds: the fresh state is at FULL health, so Mend Wounds is filtered out
	# too; the count stays 11 (13 options - Offering - Mend Wounds).
	check(model.available_options(state, blessings, context).size() == 11,
		"a healthy run with room at full health: every option but Offering and Mend Wounds")
	state.cures = state.get_capacity()
	var full := model.available_options(state, blessings, context)
	check(not full.has(&"drink") and full.has(&"offering") and full.has(&"cleansing_spring"),
		"healthy with a full pouch: no Drink (filtered before drawing), Offering and Spring stay")
	state.cures = 0
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_INFECTED, "fixture infection")
	var infected := model.available_options(state, blessings, context)
	check(infected.has(&"drink") and not infected.has(&"offering"), "infected: Drink heals; no Cure means no Offering")
	var closed := context.duplicate()
	closed["ground_cure_room"] = false
	closed["resonance_ready"] = false
	closed["can_deposit"] = false
	var limited := model.available_options(state, blessings, closed)
	check(not limited.has(&"cleansing_spring") and not limited.has(&"resonant_water") and not limited.has(&"supplies"),
		"no ground room / closed Resonance / closed shard ledger remove their cards")
	var no_site := context.duplicate()
	no_site.erase("site")
	var siteless := model.available_options(state, blessings, no_site)
	check(not siteless.has(&"supplies") and not siteless.has(&"cleansing_spring"), "no oasis site: nothing is placed")
	var capped := context.duplicate()
	capped["interval"] = 0.25
	capped["interval_floor"] = 0.25
	check(not model.available_options(state, blessings, capped).has(&"suns_fury"), "an interval at the weapon floor filters Sun's Fury")
	capped["interval"] = 0.26
	check(model.available_options(state, blessings, capped).has(&"suns_fury"), "slightly above the floor it still helps")
	# Judged as if it REPLACED a running Sun's Fury (the unblessed interval).
	blessings.apply(rules.sanitized().get_blessing(&"suns_fury"))
	capped["interval"] = 0.25
	check(not model.available_options(state, blessings, capped).has(&"suns_fury"), "a running Sun's Fury does not make it effective")
	blessings.clear()
	state.expired = true
	check(model.available_options(state, blessings, context).is_empty(), "an expired run offers nothing")


# ----------------------------------------------------------------- claims --

func _test_claims_pure() -> void:
	var context := full_context()
	# Stale, unknown, foreign, disabled and double claims.
	var state := standard_state()
	var blessings := BlessingState.new()
	var calls := {}
	var model := offer_with(&"supplies", state, blessings, context)
	var token := model.token
	var before := fingerprint(state, blessings)
	check(not bool(model.claim(token + 1, &"supplies", state, blessings, context, fake_services(calls)).ok), "a stale token is refused")
	check(not bool(model.claim(token, &"nonsense", state, blessings, context, fake_services(calls)).ok), "an unknown id is refused")
	check(not bool(model.claim(token, &"offering", state, blessings, context, fake_services(calls)).ok), "an option outside the offer is refused")
	check(fingerprint(state, blessings) == before and calls.is_empty() and model.token == token and model.has_offer(),
		"refused claims change nothing and keep the offer")
	var refused_calls := {}
	var refused := model.claim(token, &"supplies", state, blessings, context, fake_services(refused_calls, false))
	check(not bool(refused.ok) and StringName(refused.outcome) == OasisRewardModel.REJECT_SERVICE and model.has_offer()
		and fingerprint(state, blessings) == before, "a refusing world service fails the claim without partial effects")
	var ok := model.claim(token, &"supplies", state, blessings, context, fake_services(calls))
	check(bool(ok.ok) and int(calls.deposit) == 1, "the valid claim succeeds once")
	check(not bool(model.claim(token, &"supplies", state, blessings, context, fake_services(calls)).ok) and int(calls.deposit) == 1,
		"a second click finds a stale token")
	# DRINK DEEPLY: heal with max(immunity, 4 s); store without immunity.
	state = standard_state()
	blessings = BlessingState.new()
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 1.0
	model = offer_with(&"drink", state, blessings, context)
	var used := state.cures_used
	var heal := model.claim(model.token, &"drink", state, blessings, context, fake_services({}))
	check(bool(heal.ok) and StringName(heal.outcome) == OasisRewardModel.OUTCOME_HEALED and not state.is_infected()
		and near(state.immunity_remaining, 4.0) and state.cures_used == used + 1 and state.mutations.recovered,
		"Drink heals through the real recovery with exactly 4 s immunity")
	state = standard_state()
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 5.0
	model = offer_with(&"drink", state, blessings, context)
	model.claim(model.token, &"drink", state, blessings, context, fake_services({}))
	check(near(state.immunity_remaining, 5.0), "a longer running immunity is kept (max, never 5 + 4)")
	state = standard_state()
	state.immunity_remaining = 0.0
	model = offer_with(&"drink", state, blessings, context)
	var store := model.claim(model.token, &"drink", state, blessings, context, fake_services({}))
	check(bool(store.ok) and StringName(store.outcome) == OasisRewardModel.OUTCOME_STORED and state.cures == 1
		and near(state.immunity_remaining, 0.0) and not state.mutations.recovered, "healthy: +1 stored Cure, no immunity, no recovery")
	# Mutable re-check: a heal card whose infection is gone is greyed, not swapped.
	state = standard_state()
	state.immunity_remaining = 0.0
	state.register_hit()
	model = offer_with(&"drink", state, blessings, context)
	state.collect_cure()
	before = fingerprint(state, blessings)
	var stale := model.claim(model.token, &"drink", state, blessings, context, fake_services({}))
	check(not bool(stale.ok) and StringName(stale.outcome) == OasisRewardModel.REJECT_INVALID and not model.is_kind_enabled(&"drink")
		and fingerprint(state, blessings) == before and model.has_offer(), "a no-longer-fitting card is greyed and changes nothing")
	check(bool(model.claim(model.token, &"fresh_insight", state, blessings, context, fake_services({})).ok),
		"the other cards of the same offer stay claimable")
	# SCAVENGE SUPPLIES: frozen amount, a deposit only, no XP now.
	state = standard_state()
	state.level = 7
	var expected := maxi(1, floori(0.5 * float(state.xp_required(7))))
	calls = {}
	model = offer_with(&"supplies", state, blessings, context)
	check(int(model.get_option(&"supplies").xp) == expected, "Supplies freezes max(1, floor(0.5 x requirement)) = %d" % expected)
	state.level = 20
	var xp_before := state.total_xp
	model.claim(model.token, &"supplies", state, blessings, context, fake_services(calls))
	check(int(calls.deposit) == 1 and int(calls.deposit_xp) == expected and calls.deposit_site == context.site
		and state.total_xp == xp_before and state.pending_level_ups == 0, "the frozen amount is deposited at the oasis; no XP or level now")
	# FRESH INSIGHT: exactly one bonus level.
	state = standard_state()
	model = offer_with(&"fresh_insight", state, blessings, context)
	model.claim(model.token, &"fresh_insight", state, blessings, context, fake_services({}))
	check(state.level == 2 and state.pending_level_ups == 1 and state.xp == 0, "Fresh Insight: one bonus level, one pending choice")
	# RESONANT WATER: the Resonance service once.
	calls = {}
	model = offer_with(&"resonant_water", state, blessings, context)
	check(bool(model.claim(model.token, &"resonant_water", state, blessings, context, fake_services(calls)).ok)
		and int(calls.resonance) == 1, "Resonant Water asks the Resonance owner exactly once")
	# CLEANSING SPRING: the ground Cure first, then the normal heal.
	state = standard_state()
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 0.0
	calls = {}
	model = offer_with(&"cleansing_spring", state, blessings, context)
	var failed_spring := model.claim(model.token, &"cleansing_spring", state, blessings, context, fake_services(calls, false))
	check(not bool(failed_spring.ok) and state.is_infected(), "a Cure that cannot be placed heals nothing")
	var spring := model.claim(model.token, &"cleansing_spring", state, blessings, context, fake_services(calls))
	check(bool(spring.ok) and StringName(spring.pickup) == OasisRewardModel.OUTCOME_HEALED and not state.is_infected()
		and near(state.immunity_remaining, 2.0) and int(calls.cure) == 2 and calls.cure_site == context.site,
		"Spring: one ground Cure at the oasis, then the normal Cure heal (2 s, never 4)")
	state = standard_state()
	state.cures = 1
	calls = {}
	model = offer_with(&"cleansing_spring", state, blessings, context)
	model.claim(model.token, &"cleansing_spring", state, blessings, context, fake_services(calls))
	check(state.cures == 1 and int(calls.cure) == 1, "healthy with a full pouch: the Cure is placed, never stored")
	model = offer_with(&"cleansing_spring", state, blessings, context)
	var no_room := context.duplicate()
	no_room["ground_cure_room"] = false
	check(not bool(model.claim(model.token, &"cleansing_spring", state, blessings, no_room, fake_services({})).ok),
		"the ground capacity is re-checked at the claim")
	# OFFERING: one stored Cure for one level; never a use or a recovery.
	state = standard_state()
	state.cures = 1
	model = offer_with(&"offering", state, blessings, context)
	var collected := state.cures_collected
	used = state.cures_used
	var offering := model.claim(model.token, &"offering", state, blessings, context, fake_services({}))
	check(bool(offering.ok) and state.cures == 0 and state.cures_traded == 1 and state.cures_used == used
		and state.cures_collected == collected and state.level == 2 and state.pending_level_ups == 1
		and not state.mutations.recovered, "Offering trades one Cure for exactly one level")
	state.cures = 1
	model = offer_with(&"offering", state, blessings, context)
	state.cures = 0
	before = fingerprint(state, blessings)
	check(not bool(model.claim(model.token, &"offering", state, blessings, context, fake_services({})).ok)
		and fingerprint(state, blessings) == before and state.cures == 0, "no Cure at the claim: refused, never negative")
	# Blessing cards: the shared slot.
	state = standard_state()
	blessings = BlessingState.new()
	model = offer_with(&"steady_pulse", state, blessings, context)
	var granted := model.claim(model.token, &"steady_pulse", state, blessings, context, fake_services({}))
	check(bool(granted.ok) and blessings.get_active_id() == &"steady_pulse"
		and StringName(granted.blessing_result) == BlessingState.RESULT_GRANTED, "a blessing card fills the slot")
	model = offer_with(&"steady_pulse", state, blessings, context)
	var line := LocText.render(model.get_option(&"steady_pulse").lines)
	check(line.contains("Refreshes your blessing to 60s"), "the card says the same blessing refreshes")


# ------------------------------------------------------------------- slot --

func _test_blessing_state() -> void:
	var rules := (load(RULES) as OasisRewardRules).sanitized()
	var slot := BlessingState.new()
	check(near(slot.get_move_multiplier(), 1.0) and near(slot.get_damage_multiplier(), 1.0) and near(slot.get_countdown_scale(), 1.0)
		and slot.get_shard_xp_bonus_percent() == 0 and near(slot.get_ward_immunity_seconds(), 0.0), "an empty slot is neutral")
	slot.apply(rules.get_blessing(&"swift_sands"))
	check(near(slot.get_move_multiplier(), 1.2) and near(slot.get_attack_rate_multiplier(), 1.0), "Flowing Sands: walk x1.2 only")
	slot.advance(20.0)
	check(slot.apply(rules.get_blessing(&"swift_sands")) == BlessingState.RESULT_REFRESHED and near(slot.remaining, 45.0),
		"the same blessing refreshes to 45 s (never 70 s)")
	check(slot.apply(rules.get_blessing(&"oasis_ward")) == BlessingState.RESULT_REPLACED and slot.charges == 3
		and near(slot.remaining, 0.0) and near(slot.get_move_multiplier(), 1.0), "a different blessing replaces everything")
	check(slot.advance(1000.0) == BlessingState.EVENT_NONE and slot.charges == 3, "a ward has no time limit")
	check(slot.describe_active().contains("charges left: 3") and near(slot.get_ratio(), 1.0), "HUD: charges, no fake seconds")
	check(slot.consume_ward_charge() == BlessingState.EVENT_WARD_USED and slot.charges == 2 and near(slot.get_ratio(), 2.0 / 3.0),
		"a protected hit uses one charge")
	var lantern: BlessingDefinition = load(KEPT_LANTERN)
	check(LocText.render(slot.replacement_msg(lantern)).contains("charges left: 2"), "replacing a ward names its charges")
	check(slot.apply(rules.get_blessing(&"oasis_ward")) == BlessingState.RESULT_REFRESHED and slot.charges == 3,
		"the same ward refreshes to 3 charges (never 5)")
	slot.consume_ward_charge()
	slot.consume_ward_charge()
	check(slot.consume_ward_charge() == BlessingState.EVENT_WARD_SPENT and not slot.is_active() and slot.charges == 0,
		"the last charge ends the blessing")
	check(slot.consume_ward_charge() == BlessingState.EVENT_NONE, "no ward, nothing consumed")
	# Steady Pulse: the countdown share is split at the blessing's end.
	slot.apply(rules.get_blessing(&"steady_pulse"))
	check(near(slot.infection_delta(1.0), 0.6), "inside the blessing the countdown runs at 60%")
	slot.remaining = 1.0
	check(near(slot.infection_delta(3.0), 0.6 + 2.0), "a step crossing the end: 1 s at 60% + 2 s at full speed")
	check(is_nan(slot.infection_delta(NAN)) and is_inf(slot.infection_delta(INF)) and near(slot.infection_delta(-1.0), -1.0),
		"invalid deltas pass through unchanged (RunState refuses them)")
	slot.advance(3.0)
	check(not slot.is_active() and near(slot.infection_delta(1.0), 1.0), "after expiry the countdown is unscaled")
	# Snapshots: round trips, the old format, malformed input.
	slot.apply(rules.get_blessing(&"buried_talisman"))
	slot.advance(10.0)
	var copy := BlessingState.new()
	check(copy.restore_snapshot(slot.to_snapshot(), rules.blessings) and copy.get_active_id() == &"buried_talisman"
		and near(copy.remaining, 50.0), "a timed blessing round-trips")
	slot.apply(rules.get_blessing(&"oasis_ward"))
	slot.consume_ward_charge()
	copy = BlessingState.new()
	check(copy.restore_snapshot(slot.to_snapshot(), rules.blessings) and copy.charges == 2 and copy.is_charge_based(),
		"a ward round-trips with its charges")
	check(copy.restore_snapshot({"version": 1, "id": "swift_sands", "remaining": 12.0}, rules.blessings)
		and copy.get_active_id() == &"swift_sands" and near(copy.remaining, 12.0), "version 1 snapshots still restore")
	var reference := str(copy.to_snapshot())
	for bad: Dictionary in [{"version": 1, "id": "oasis_ward", "remaining": 0.0}, {"version": 2, "id": "oasis_ward", "charges": 1.5},
			{"version": 2, "id": "oasis_ward", "charges": "3"}, {"version": 2, "id": true}, {"version": 2, "id": "swift_sands",
			"remaining": NAN}, {"id": "swift_sands", "remaining": 3.0}, {"version": 9, "id": "swift_sands"}]:
		check(not copy.restore_snapshot(bad, rules.blessings) and str(copy.to_snapshot()) == reference,
			"a malformed snapshot is refused without a ghost modifier: %s" % str(bad))
	check(copy.restore_snapshot({"version": 2, "id": "oasis_ward", "charges": 99}, rules.blessings) and copy.charges == 3,
		"too many charges are clamped to the definition")
	check(copy.restore_snapshot({"version": 2, "id": "oasis_ward", "charges": 0}, rules.blessings) and not copy.is_active(),
		"zero charges restore as no blessing")
	check(copy.restore_snapshot({"version": 2, "id": "unknown"}, rules.blessings) and not copy.is_active(),
		"an unknown id clears the slot")


func _test_run_state_hooks() -> void:
	var state := standard_state()
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 3.0
	var remaining := state.infection_remaining
	state.advance(1.0, 0.6)
	check(near(state.infection_remaining, remaining - 0.6) and near(state.immunity_remaining, 2.0),
		"only the countdown uses the scaled share; immunity ticks fully")
	for bad in [NAN, INF, -0.5, 2.0]:
		remaining = state.infection_remaining
		state.advance(1.0, bad)
		check(near(state.infection_remaining, remaining - 1.0), "an invalid countdown share (%s) falls back to the full step" % str(bad))
	remaining = state.infection_remaining
	state.advance(NAN, 0.5)
	check(near(state.infection_remaining, remaining), "an invalid step changes nothing")
	state.immunity_remaining = 0.0
	remaining = state.infection_remaining
	check(state.register_hit() == RunState.HIT_WORSENED and near(state.infection_remaining, remaining - 5.0),
		"extra-hit seconds are unchanged")
	state.immunity_remaining = 0.0
	state.collect_cure(10.0)
	check(near(state.immunity_remaining, RunState.MAX_REWARD_IMMUNITY), "a heal immunity override is bounded")
	state.immunity_remaining = 1.0
	check(near(state.extend_hit_immunity(4.0), 4.0) and near(state.extend_hit_immunity(3.0), 4.0)
		and near(state.extend_hit_immunity(NAN), 4.0), "ward immunity is max(running, 4 s)")
	state.cures = 0
	check(not state.trade_stored_cure() and state.cures == 0, "no carried Cure: no trade")
	state.cures = 1
	check(state.trade_stored_cure() and state.cures == 0 and state.cures_traded == 1, "one carried Cure traded")
	var restored := standard_state()
	check(restored.restore_snapshot(state.to_snapshot()) and restored.cures_traded == 1, "the trade statistic survives a snapshot")


func _test_shard_bonus_model() -> void:
	var feet := Vector3.ZERO
	var model := MutationShardModel.new()
	model.set_collect_bonus_percent(25)
	for index in range(4):
		model.drop(&"surface", feet + Vector3(cos(float(index) * PI * 0.5), 0.0, sin(float(index) * PI * 0.5)) * 1.4, 1)
	check(model.live_count() == 4, "four separate 1 XP shards")
	for step in range(20):
		model.advance(STEP, feet, &"surface")
	check(model.owed == 4 and model.bonus_owed == 1 and model.bonus_remainder == 0 and model.is_conserved(),
		"4 x 1 XP at 25%: the quarter-XP carry pays exactly 1 bonus XP")
	var merged := MutationShardModel.new()
	merged.set_collect_bonus_percent(25)
	for index in range(4):
		merged.drop(&"surface", feet, 1)
	for step in range(20):
		merged.advance(STEP, feet, &"surface")
	check(merged.live_count() == 0 and merged.owed == 4 and merged.bonus_owed == 1, "a merged 4 XP shard pays the same bonus")
	var split := MutationShardModel.new()
	split.set_collect_bonus_percent(25)
	for value in [1, 1, 1]:
		split.drop(&"surface", feet, value)
		for step in range(20):
			split.advance(STEP, feet, &"surface")
	check(split.bonus_owed == 0 and split.bonus_remainder == 75, "three quarters are carried, not lost")
	split.drop(&"surface", feet, 1)
	for step in range(20):
		split.advance(STEP, feet, &"surface")
	check(split.bonus_owed == 1 and split.bonus_remainder == 0, "the fourth quarter completes one XP")
	# Frozen at collection: neither later expiry nor a later bonus changes it.
	var frozen := MutationShardModel.new()
	frozen.set_collect_bonus_percent(25)
	frozen.drop(&"surface", feet, 40)
	for step in range(20):
		frozen.advance(STEP, feet, &"surface")
	frozen.set_collect_bonus_percent(0)
	frozen.drop(&"surface", feet, 40)
	for step in range(20):
		frozen.advance(STEP, feet, &"surface")
	frozen.set_collect_bonus_percent(25)
	var state := standard_state()
	state.level = 5000
	var paid := frozen.drain(state, 16)
	check(int(paid.granted) == 90 and int(paid.bonus) == 10 and frozen.is_settled() and frozen.is_conserved(),
		"bonus earned before expiry stays owed; XP owed earlier is never re-multiplied")
	# The SAME bounded budget for base and bonus.
	var big := MutationShardModel.new()
	big.set_collect_bonus_percent(25)
	big.drop(&"surface", feet, 150000)
	for step in range(20):
		big.advance(STEP, feet, &"surface")
	var big_state := standard_state()
	big_state.level = 5000
	var first := big.drain(big_state, 16)
	check(int(first.granted) == 160000 and int(first.bonus) == 10000 and big.owed == 0 and big.bonus_owed == 27500,
		"one drain pays at most 16 x 10,000 XP, base first then bonus")
	var second := big.drain(big_state, 16)
	check(int(second.granted) == 27500 and big.is_settled() and big.is_conserved()
		and big_state.total_xp == 187500, "the rest follows exactly once")
	# A huge bundle is one record paid in bounded chunks, never truncated.
	var huge := MutationShardModel.new()
	huge.drop(&"surface", feet, 6272505)
	for step in range(20):
		huge.advance(STEP, feet, &"surface")
	var huge_state := standard_state()
	huge_state.level = 5000
	var rounds := 0
	while not huge.is_settled() and rounds < 100:
		var chunk := huge.drain(huge_state, 16)
		check(int(chunk.granted) <= 160000, "bounded per drain")
		rounds += 1
	check(huge_state.total_xp == 6272505 and rounds == 40 and huge.is_conserved(), "a 6.27M XP bundle arrives in 40 bounded drains")


# ------------------------------------------------------------------ arena --

func _test_composition_and_streams() -> void:
	var arena: Node = await new_arena()
	var oasis: Node = arena.oasis
	check(oasis.shards == arena.shards and oasis.cures == arena.cures and oasis.resonance == arena.resonance,
		"the oasis uses the existing shard, Cure and Resonance owners as services")
	# CHANGED CONTRACT (shared progression): Sharpened Sight removed (twelve options).
	# CHANGED CONTRACT (Mend Wounds): Mend Wounds appended (thirteen options).
	check(oasis.rewards.rules.option_ids().size() == 13, "the arena runs the thirteen-option pool")
	var loot: int = arena.cures.loot_rng.state
	var gland: int = arena.resonance.model.rng.state
	var appear: int = arena.oases.model.rng.state
	var placement: int = arena.oases.placement_rng.state
	var upgrade: int = arena.level_ups.rng.state
	var combat: int = arena.player.combat_rng.state
	check(await open_oasis(arena), "a real oasis opens the reward modal")
	check(arena.oases.placement_rng.state != placement, "placing the site used the placement stream (fixture sanity)")
	var placed: int = arena.oases.placement_rng.state
	var reward_state: int = oasis.rewards.rng.state
	check(int(oasis.rewards.rng_draws) >= 3, "the draw used the reward stream")
	check(arena.cures.loot_rng.state == loot and arena.resonance.model.rng.state == gland and arena.oases.model.rng.state == appear
		and arena.level_ups.rng.state == upgrade and arena.player.combat_rng.state == combat,
		"the draw never touches the Cure, gland, appearance, upgrade or combat streams")
	var first: StringName = oasis.rewards.option_ids()[0]
	var kills: int = arena.kill_count
	check(claim(arena, first), "the first card is claimable")
	await resolve_modals(arena)
	check(arena.cures.loot_rng.state == loot and arena.resonance.model.rng.state == gland and arena.oases.model.rng.state == appear
		and arena.oases.placement_rng.state == placed and oasis.rewards.rng.state == reward_state and arena.kill_count == kills,
		"a claim consumes no random number and credits no kill")
	await to_title()


func _test_real_modal() -> void:
	var arena: Node = await new_arena()
	var oasis: Node = arena.oasis
	var menu: Control = arena.oasis_menu
	check(await open_oasis(arena), "the modal opens")
	var ids: Array[StringName] = oasis.rewards.option_ids()
	var token: int = oasis.rewards.token
	var rng_state: int = oasis.rewards.rng.state
	# Upgrade readability patch: the cards are ChoiceCards; their visible
	# text is get_display_text() (Button.text stays empty by design).
	var shown := 0
	for button: ChoiceCard in menu.choices:
		var text: String = button.get_display_text()
		if button.visible and not text.is_empty() and not text.contains("["):
			shown += 1
	check(ids.size() == 3 and shown == 3 and menu.offer_kinds == ids, "three readable cards, in offer order")
	var english: String = menu.choices[0].get_display_text()
	# Reopen and language switches never redraw.
	oasis.hide_modal()
	oasis.open_modal()
	await frames(2)
	check(oasis.rewards.token == token and oasis.rewards.option_ids() == ids and oasis.rewards.rng.state == rng_state
		and int(oasis.rewards.offers_created) == 1, "reopening shows the same frozen offer")
	for locale in ["de", "pl", "en"]:
		gl.set_locale_now(locale)
		await frames(2)
		check(oasis.rewards.token == token and oasis.rewards.option_ids() == ids and oasis.rewards.rng.state == rng_state,
			"switching to %s never redraws or consumes the reward RNG" % locale)
		if locale == "de":
			check(menu.choices[0].get_display_text() != english, "the cards re-render in German")
	check(menu.choices[0].get_display_text() == english, "English restored")
	# Invalid, stale and double clicks.
	var claims: int = oasis.claims
	oasis.choose(token + 7, ids[0])
	oasis.choose(token, &"not_an_option")
	check(int(oasis.claims) == claims and oasis.rewards.token == token and int(arena.flow_state) == FLOW_OASIS,
		"stale and unknown clicks change nothing")
	oasis.choose(token, ids[1])
	oasis.choose(token, ids[1])
	oasis.choose(token, ids[2])
	check(int(oasis.claims) == claims + 1 and not oasis.rewards.has_offer(), "one valid click; the doubles are refused")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "play resumes")
	check(last_resume_unpaused, "the real resume unpaused the tree (only the fixture re-pauses it for stepping)")
	# A result closes a pending offer safely.
	await reset_oasis(arena)
	check(await open_oasis(arena), "a second oasis opens")
	token = oasis.rewards.token
	arena.finish_run(false, &"hit")
	await frames(3)
	check(int(arena.flow_state) == FLOW_RESULT and not oasis.rewards.has_offer() and not menu.visible, "a result cancels the offer")
	claims = oasis.claims
	oasis.choose(token, ids[0])
	check(int(oasis.claims) == claims, "a late click after the result claims nothing")
	await to_title()


func wait_for_menu_arm(menu: Control) -> void:
	# The real input guard uses monotonic wall time, independent of fixed FPS.
	var deadline := Time.get_ticks_msec() + 1500
	while not menu.is_armed() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(menu.is_armed(), "the real input guard opens within the time budget")


func _test_menu_input() -> void:
	var arena: Node = await new_arena()
	var oasis: Node = arena.oasis
	var menu: Control = arena.oasis_menu
	# Mouse/slot path after the arming delay.
	check(await open_oasis(arena), "modal for the slot click")
	var ids: Array[StringName] = oasis.rewards.option_ids()
	menu._choose(1)
	check(int(oasis.claims) == 0 and int(menu.rejected_unarmed) == 1, "a click inside the arming delay is ignored")
	await wait_for_menu_arm(menu)
	menu._choose(1)
	check(int(oasis.claims) == 1 and int(oasis.rewards.claimed_by.get(ids[1], 0)) == 1, "a slot click claims the card in that slot")
	await resolve_modals(arena)
	# Keyboard: Enter on the focused first card.
	await reset_oasis(arena)
	gi._on_keyboard_mouse_activity()
	check(await open_oasis(arena), "modal for the keyboard")
	ids = oasis.rewards.option_ids()
	await wait_for_menu_arm(menu)
	menu.choices[0].grab_focus()
	var event := InputEventKey.new()
	event.physical_keycode = KEY_ENTER
	event.keycode = KEY_ENTER
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)
	await frames(3)
	check(int(oasis.claims) == 2 and int(oasis.rewards.claimed_by.get(ids[0], 0)) >= 1, "Enter claims the focused card")
	await resolve_modals(arena)
	# Controller: D-pad down then A, with the live prompt bar.
	await reset_oasis(arena)
	var pad_a := InputEventJoypadButton.new()
	pad_a.device = PAD
	pad_a.button_index = JOY_BUTTON_X
	pad_a.pressed = true
	Input.parse_input_event(pad_a)
	await frames(2)
	pad_a = pad_a.duplicate() as InputEventJoypadButton
	pad_a.pressed = false
	Input.parse_input_event(pad_a)
	await frames(2)
	check(bool(gi.is_controller_mode()), "the synthetic pad is the active controller")
	check(await open_oasis(arena), "modal for the controller")
	ids = oasis.rewards.option_ids()
	await wait_for_menu_arm(menu)
	check(menu.choices[0].has_focus(), "the first card has controller focus")
	for button_index in [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_A]:
		var press := InputEventJoypadButton.new()
		press.device = PAD
		press.button_index = button_index
		press.pressed = true
		Input.parse_input_event(press)
		await frames(2)
		var up := press.duplicate() as InputEventJoypadButton
		up.pressed = false
		Input.parse_input_event(up)
		await frames(2)
	check(int(oasis.claims) == 3 and int(oasis.rewards.claimed_by.get(ids[1], 0)) >= 1, "D-pad down + A claims the second card")
	await resolve_modals(arena)
	gi._on_keyboard_mouse_activity()
	await to_title()


func _test_drink(character: int) -> void:
	# Only three drawable options, so every available one is certainly shown.
	var arena: Node = await new_arena(character, MODE_ENDLESS, pool_rules({&"drink": 100.0, &"fresh_insight": 100.0,
		&"swift_sands": 100.0}))
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_INFECTED, "character %d: a real infection" % character)
	arena.cures.on_infection_started()
	state.immunity_remaining = 1.0
	var used := state.cures_used
	check(await open_oasis(arena) and oasis_has(arena, &"drink"), "character %d: Drink is offered while infected" % character)
	check(claim(arena, &"drink"), "character %d: Drink claimed" % character)
	check(not state.is_infected() and near(state.immunity_remaining, 4.0) and state.cures_used == used + 1
		and state.mutations.recovered, "character %d: healed with 4 s immunity (not 1 + 4)" % character)
	await frames(3)
	check(int(arena.flow_state) == FLOW_MUTATION, "character %d: the identity choice follows the real recovery" % character)
	await resolve_modals(arena)
	# Healthy with room: stored, no immunity.
	await reset_oasis(arena)
	state.immunity_remaining = 0.0
	check(await open_oasis(arena) and oasis_has(arena, &"drink"), "character %d: Drink offered while healthy with room" % character)
	claim(arena, &"drink")
	check(state.cures == 1 and near(state.immunity_remaining, 0.0), "character %d: +1 stored Cure, no immunity" % character)
	await resolve_modals(arena)
	# Healthy with a full pouch: filtered before drawing (this test pool has
	# only two other options; the shipped pool always fills three cards, see
	# _test_draw).
	await reset_oasis(arena)
	check(await open_oasis(arena) and not oasis_has(arena, &"drink") and arena.oasis.rewards.option_ids().size() == 2,
		"character %d: full pouch -> no Drink card" % character)
	claim(arena, &"fresh_insight")
	await resolve_modals(arena)
	await to_title()


func oasis_has(arena: Node, option: StringName) -> bool:
	return arena.oasis.rewards.option_ids().has(option)


func _test_supplies() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"supplies": 100.0, &"fresh_insight": 100.0,
		&"swift_sands": 100.0}))
	var state: RunState = arena.run_state
	state.level = 7
	var expected := maxi(1, floori(0.5 * float(state.xp_required(7))))
	check(await open_oasis(arena) and oasis_has(arena, &"supplies"), "Supplies is offered")
	check(int(arena.oasis.rewards.get_option(&"supplies").xp) == expected, "the card freezes %d XP" % expected)
	var site := site_of(arena)
	var total := state.total_xp
	var records: int = arena.shards.model.live_count()
	check(claim(arena, &"supplies"), "Supplies claimed")
	var ids: Array = arena.shards.model.area_ids(&"surface")
	var record: Dictionary = arena.shards.model.get_record(int(ids[ids.size() - 1])) if not ids.is_empty() else {}
	check(arena.shards.model.live_count() == records + 1 and int(record.get("xp", 0)) == expected
		and Vector2((record.pos as Vector3).x - site.x, (record.pos as Vector3).z - site.z).length() < 0.01,
		"one real collectible bundle lies at the used oasis")
	check(state.total_xp == total and state.pending_level_ups == 0, "no immediate XP or level")
	await resolve_modals(arena)
	await collect_playing(arena)
	check(state.total_xp == total + expected and arena.shards.model.is_conserved(), "walking over it pays exactly its XP")
	# A late-Endless bundle above 10,000 XP: one record, bounded drains, exact.
	await reset_oasis(arena)
	state.level = 5000
	expected = maxi(1, floori(0.5 * float(state.xp_required(5000))))
	check(expected > 160000, "a huge bundle (%d XP) exceeds one frame's budget" % expected)
	check(await open_oasis(arena), "second oasis")
	total = state.total_xp
	claim(arena, &"supplies")
	await resolve_modals(arena)
	for index in range(20):
		arena.advance_frame(STEP)
		if state.total_xp != total:
			break
	check(state.total_xp - total > 0 and state.total_xp - total <= 160000, "at most one 160,000 XP budget per frame")
	await collect_playing(arena, 200)
	check(state.total_xp == total + expected and arena.shards.model.is_settled(), "the whole bundle arrives, never truncated")
	await to_title()


func _test_fresh_insight() -> void:
	for character: int in CHARACTERS:
		var arena: Node = await new_arena(character, MODE_ENDLESS, pool_rules({&"fresh_insight": 100.0, &"supplies": 100.0,
			&"swift_sands": 100.0}))
		var state: RunState = arena.run_state
		var level := state.level
		var total := state.total_xp
		check(await open_oasis(arena) and oasis_has(arena, &"fresh_insight"), "character %d: Fresh Insight offered" % character)
		claim(arena, &"fresh_insight")
		check(state.level == level + 1 and state.pending_level_ups == 1 and state.total_xp - total == state.xp_required(level),
			"character %d: exactly one bonus level through grant_bonus_level" % character)
		await frames(3)
		check(int(arena.flow_state) == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty(),
			"character %d: the normal upgrade choice opens" % character)
		await resolve_modals(arena)
		check(state.pending_level_ups == 0 and int(arena.flow_state) == FLOW_PLAYING, "character %d: resolved once" % character)
		if character == GUNSLINGER:
			max_build(arena)
			check(arena.player.upgrades.is_build_complete(), "a maxed five-skill build")
			await reset_oasis(arena)
			check(await open_oasis(arena), "oasis for a maxed build")
			claim(arena, &"fresh_insight")
			await frames(3)
			check(int(arena.flow_state) == FLOW_UPGRADE and arena.level_ups.current_offer.size() == 1
				and arena.level_ups.current_offer[0] == MASTERY, "a maxed build gets Dune Mastery from the bonus level")
			await resolve_modals(arena)
		await to_title()


func _test_resonant_water() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"resonant_water": 100.0, &"fresh_insight": 100.0,
		&"swift_sands": 100.0}))
	var res: Node = arena.resonance
	var model: ResonanceGlandModel = res.model
	var gland_rng: int = model.rng.state
	var ground := model.ground_count()
	var opportunities := model.opportunities
	var cooldown := model.cooldown_remaining
	check(await open_oasis(arena) and oasis_has(arena, &"resonant_water"), "Resonant Water offered")
	check(claim(arena, &"resonant_water"), "claimed inside the paused OASIS modal")
	check(near(res.remaining_seconds(), 30.0) and near(res.collection_radius(), 7.0) and bool(arena.player.status_resonance)
		and int(model.reward_grants) == 1, "the existing Resonance runs 30 s at 7 m with its tint")
	check(model.rng.state == gland_rng and model.ground_count() == ground and model.opportunities == opportunities
		and near(model.cooldown_remaining, cooldown), "no fake gland: drop RNG, ground, opportunities and cooldown unchanged")
	await resolve_modals(arena)
	arena.refresh_hud()
	check(String(arena.hud.get_resonance_text()).contains("30"), "the shared HUD line shows it")
	steps(arena, 10.0)
	check(near(res.remaining_seconds(), 20.0, 0.06), "it counts active time")
	await reset_oasis(arena)
	check(await open_oasis(arena), "second oasis")
	var frozen: float = res.remaining_seconds()
	await frames(4)
	check(near(res.remaining_seconds(), frozen), "the modal freezes it")
	claim(arena, &"resonant_water")
	check(near(res.remaining_seconds(), 30.0), "a second grant refreshes to 30 s (never 50 s)")
	await resolve_modals(arena)
	steps(arena, 30.5)
	check(near(res.collection_radius(), MutationShardModel.PICKUP_RADIUS) and not bool(arena.player.status_resonance),
		"it expires to 1.75 m and removes the tint")
	# Refused outside a live PLAYING/OASIS state.
	arena.finish_run(false, &"hit")
	await frames(2)
	check(not bool(res.grant_reward_buff()) and int(res.reward_grants_refused) >= 1, "a stale grant after the result is refused")
	await to_title()


func _test_walk_and_attack(character: int) -> void:
	var arena: Node = await new_arena(character, MODE_ENDLESS, pool_rules({&"swift_sands": 100.0, &"suns_fury": 100.0,
		&"fresh_insight": 100.0}))
	var player: Node = arena.player
	var walk: float = player.get_walk_speed()
	var stats: WeaponStats = player.get_stats()
	var interval: float = player.get_attack_interval(stats)
	check(await open_oasis(arena), "character %d: oasis" % character)
	claim(arena, &"swift_sands")
	await resolve_modals(arena)
	check(near(player.get_walk_speed(), walk * 1.2), "character %d: Flowing Sands +20%% walk" % character)
	if character == REAPER:
		check(bool(player.request_dash(Vector3.FORWARD)) and near(float(player.dash_speed),
			float(player.get_stats().dash_distance) / 0.16, 0.001), "Sand Step speed ignores the walk blessing")
		player.set("move_phase", 0)
		player.set("dash_speed", 0.0)
	var remaining: float = arena.oasis.blessings.remaining
	await frames(5)
	check(near(arena.oasis.blessings.remaining, remaining), "the tree pause freezes it")
	steps(arena, 45.1)
	check(near(player.get_walk_speed(), walk) and not arena.oasis.blessings.is_active(), "character %d: expiry restores walking" % character)
	await reset_oasis(arena)
	check(await open_oasis(arena), "character %d: second oasis" % character)
	var expected := BlessingState.blessed_interval(interval, 1.2, player.get_attack_interval_floor())
	var preview := LocText.render(arena.oasis.rewards.get_option(&"suns_fury").lines)
	check(preview.contains("%.2fs -> %.2fs" % [interval, expected]), "character %d: the card previews the real interval" % character)
	claim(arena, &"suns_fury")
	await resolve_modals(arena)
	check(near(player.get_attack_interval(), expected) and expected < interval, "character %d: Sun's Fury +20%% attack rate" % character)
	check(near(float(player.get_stats().interval), interval), "the weapon stats themselves are not multiplied")
	steps(arena, 45.1)
	check(near(player.get_attack_interval(), interval), "character %d: expiry restores the interval" % character)
	await to_title()


func _test_attack_floor_filter() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	player.upgrades.ranks[&"quickdraw"] = 5
	player.upgrades.refresh_stats()
	var state: RunState = arena.run_state
	# Fixture (mutation pool): own Fevered Body through the validated snapshot
	# adapter (a seeded offer need not contain it).
	state.mutations.restore_snapshot({"version": 2, "owned": ["fevered_body"]})
	check(state.mutations.owns(&"fevered_body"), "fixture: Fevered Body")
	player.upgrades.refresh_stats()
	check(near(player.get_stats().interval, player.get_attack_interval_floor()), "the pistol sits at its floor")
	var context: Dictionary = arena.oasis._live_context()
	check(not arena.oasis.rewards.available_options(state, arena.oasis.blessings, context).has(&"suns_fury"),
		"Sun's Fury is never offered when it cannot help")
	await to_title()


func _test_desert_hunter(character: int) -> void:
	var arena: Node = await new_arena(character, MODE_ENDLESS, pool_rules({&"desert_hunter": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	var player: Node = arena.player
	if character == GUNSLINGER:
		player.upgrades.ranks[&"split_shot"] = 2
	elif character == SCATTERGUNNER:
		player.upgrades.ranks[&"stopping_power"] = 1
	player.upgrades.refresh_stats()
	var base: WeaponStats = player.get_stats()
	check(await open_oasis(arena), "character %d: oasis" % character)
	var preview := LocText.render(arena.oasis.rewards.get_option(&"desert_hunter").lines)
	# CHANGED CONTRACT (x100 absolute damage values): the preview
	# shows the REAL x100 per-hit damage with the documented 1..2 decimals of
	# the upgrade cards (oasis_reward_model.gd preview_msg: LocText.number(v,
	# 1, 2), e.g. "100.0 -> 125.0"), no longer the fixed "%.2f" ("1.00 -> 1.25").
	# The +25% factor and the real base.damage are unchanged.
	var hunter_line := "%s -> %s" % [LocText.format_number(base.damage, 1, 2), LocText.format_number(base.damage * 1.25, 1, 2)]
	check(preview.contains(hunter_line),
		"character %d: the card previews hit damage (%s in %s)" % [character, hunter_line, preview])
	claim(arena, &"desert_hunter")
	await resolve_modals(arena)
	var blessed: WeaponStats = player.get_stats()
	check(near(blessed.damage, base.damage * 1.25) and blessed.projectile_count == base.projectile_count,
		"character %d: +25%% per hit, the same projectile count (split once)" % character)
	check(near(blessed.impact_damage, base.impact_damage * 1.25), "character %d: Heavy Impact follows it exactly once" % character)
	check(near(blessed.interval, base.interval) and near(blessed.melee_reach, base.melee_reach)
		and near(blessed.projectile_speed, base.projectile_speed), "character %d: nothing else changes" % character)
	var payload := AttackPayload.from_stats(blessed)
	check(near(payload.damage, base.damage * 1.25), "character %d: attack payloads carry it once" % character)
	var unblessed: WeaponStats = player.get_unblessed_stats()
	check(near(unblessed.damage, base.damage), "the card preview base stays unblessed")
	if character == GUNSLINGER:
		var bullets_before: int = arena.bullets.get_child_count()
		player._perform_attack(Vector3.FORWARD)
		await frames(1)
		var shot: Node = arena.bullets.get_child(arena.bullets.get_child_count() - 1) if arena.bullets.get_child_count() > bullets_before else null
		check(shot != null and near(float(shot.payload.damage), base.damage * 1.25), "a real emitted bullet carries the blessed damage")
		steps(arena, 45.1)
		check(shot == null or not is_instance_valid(shot) or near(float(shot.payload.damage), base.damage * 1.25),
			"a payload already in flight keeps its snapshot")
	else:
		steps(arena, 45.1)
	var after: WeaponStats = player.get_stats()
	check(near(after.damage, base.damage) and near(after.impact_damage, base.impact_damage),
		"character %d: expiry restores the exact unblessed stats" % character)
	for cycle in range(5):
		player.set_blessing_modifiers(1.0, 1.0, 1.25)
		player.set_blessing_modifiers(1.0, 1.0, 1.0)
	check(near(player.get_stats().damage, base.damage), "repeated grant/expire cycles never drift")
	await to_title()


func _test_steady_pulse() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"steady_pulse": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	state.register_hit()
	arena.cures.on_infection_started()
	state.immunity_remaining = 9999.0
	check(await open_oasis(arena), "oasis")
	claim(arena, &"steady_pulse")
	await resolve_modals(arena)
	var remaining := state.infection_remaining
	var immunity := state.immunity_remaining
	var elapsed: float = arena.elapsed_time
	var cure: Node3D = arena.cures.spawn_cure(arena.player.global_position + Vector3(6.0, 0.0, 0.0), false)
	var age: float = cure.age if cure != null else 0.0
	steps(arena, 10.0)
	check(near(state.infection_remaining, remaining - 6.0, 0.01), "10 s of play cost the countdown only 6 s")
	check(near(state.immunity_remaining, immunity - 10.0, 0.01) and near(arena.elapsed_time - elapsed, 10.0, 0.01)
		and (cure == null or near(cure.age - age, 10.0, 0.01)), "immunity, the run clock and Cure lifetimes tick normally")
	state.immunity_remaining = 0.0
	remaining = state.infection_remaining
	check(state.register_hit() == RunState.HIT_WORSENED and near(state.infection_remaining, remaining - 5.0),
		"further hits still cost 5 s")
	state.immunity_remaining = 9999.0
	# The end inside one large valid step.
	arena.oasis.blessings.remaining = 0.5
	remaining = state.infection_remaining
	arena.advance_frame(2.0)
	check(near(state.infection_remaining, remaining - (0.5 * 0.6 + 1.5), 0.001) and not arena.oasis.blessings.is_active(),
		"a 2 s step ending the blessing after 0.5 s costs 0.3 + 1.5 s")
	remaining = state.infection_remaining
	arena.advance_frame(1.0)
	check(near(state.infection_remaining, remaining - 1.0, 0.001), "afterwards the countdown runs at full speed")
	# Invalid deltas: the whole blessing step is refused.
	arena.oasis.apply_blessing(arena.oasis.rewards.rules.get_blessing(&"steady_pulse"))
	var before: float = arena.oasis.blessings.remaining
	var ignored: int = arena.oasis.ignored_deltas
	for bad in [NAN, INF, -1.0]:
		arena.oasis.advance_blessing(bad)
		state.advance(bad, arena.oasis.infection_delta(bad))
	check(near(arena.oasis.blessings.remaining, before) and int(arena.oasis.ignored_deltas) == ignored + 3
		and is_finite(state.infection_remaining), "NaN/INF/negative steps change no timer")
	# Works for an infection that starts later within its duration.
	state.collect_cure()
	arena.notify_infection_cleared()
	await resolve_modals(arena)
	steps(arena, 5.0)
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 9999.0
	remaining = state.infection_remaining
	steps(arena, 1.0)
	check(near(state.infection_remaining, remaining - 0.6, 0.01), "a later infection is slowed too (no refill)")
	await to_title()


func _test_oasis_ward() -> void:
	var arena: Node = await new_arena(REAPER, MODE_ENDLESS, pool_rules({&"oasis_ward": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	var state: RunState = arena.run_state
	var oasis: Node = arena.oasis
	check(await open_oasis(arena), "oasis")
	var text := LocText.render(oasis.rewards.get_option(&"oasis_ward").lines)
	check(text.contains("Your next 3 accepted hits give 4s hit immunity each") and text.contains("No time limit"),
		"the card shows charges and no fake duration")
	claim(arena, &"oasis_ward")
	await resolve_modals(arena)
	arena.refresh_hud()
	check(String(arena.hud.blessing_label.text).contains("charges left: 3") and near(arena.hud.blessing_progress.value, 1.0),
		"the HUD shows three charges")
	# The real judge decides acceptance; overlap polling is not needed for it.
	var walker := spawn_walker(arena, arena.player.global_position + Vector3(6.0, 0.0, 0.0))
	check(walker != null, "a walker for the contact judge")
	state.cures = 1
	state.immunity_remaining = 0.0
	check(contact(arena, walker) and state.cures == 0 and not state.is_infected(), "hit 1: the carried Cure stops it (CURED)")
	check(near(state.immunity_remaining, 4.0) and oasis.blessings.charges == 2, "hit 1: 4 s immunity (never 2 + 4), two charges left")
	state.immunity_remaining = 0.0
	check(contact(arena, walker) and state.is_infected() and near(state.immunity_remaining, 4.0) and oasis.blessings.charges == 1,
		"hit 2: INFECTED with 4 s immunity, one charge left")
	arena.cures.on_infection_started()
	var hits := state.hits_taken
	check(not contact(arena, walker) and oasis.blessings.charges == 1, "an immune contact consumes nothing")
	state.immunity_remaining = 0.0
	state.grant_arrival_protection(3.0)
	check(not contact(arena, walker) and oasis.blessings.charges == 1, "arrival protection consumes nothing")
	state.immunity_remaining = 0.0
	arena._on_hit_accepted(RunState.HIT_INFECTED, walker)
	check(oasis.blessings.charges == 1 and state.hits_taken == hits, "a replayed/stale accepted-hit callback consumes nothing")
	check(not bool(oasis.on_hit_accepted(RunState.HIT_IMMUNE)) and not bool(oasis.on_hit_accepted(RunState.HIT_FATAL)),
		"immune and fatal outcomes never use a charge")
	arena.player.request_dash(Vector3.FORWARD)
	check(bool(arena.player.is_contact_protected()) and not contact(arena, walker) and oasis.blessings.charges == 1,
		"Sand Step protection consumes nothing")
	arena.player.set("move_phase", 0)
	arena.player.set("dash_speed", 0.0)
	var countdown := state.infection_remaining
	state.immunity_remaining = 0.0
	check(contact(arena, walker) and near(state.infection_remaining, countdown - 5.0) and near(state.immunity_remaining, 4.0),
		"hit 3: WORSENED keeps its 5 s penalty, 4 s immunity")
	check(not oasis.blessings.is_active() and oasis.blessings.get_ward_immunity_seconds() == 0.0,
		"the last charge ends the ward after protecting")
	state.immunity_remaining = 0.0
	check(contact(arena, walker) and near(state.immunity_remaining, 2.0), "afterwards hits get the normal 2 s again")
	await to_title()


func _test_ward_fatal_and_refresh() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"oasis_ward": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	var state: RunState = arena.run_state
	var oasis: Node = arena.oasis
	check(await open_oasis(arena), "oasis")
	claim(arena, &"oasis_ward")
	await resolve_modals(arena)
	var walker := spawn_walker(arena, arena.player.global_position + Vector3(6.0, 0.0, 0.0))
	state.immunity_remaining = 0.0
	check(walker != null and contact(arena, walker) and oasis.blessings.charges == 2, "one charge used")
	await reset_oasis(arena)
	check(await open_oasis(arena) and oasis_has(arena, &"oasis_ward"), "the ward is offered again")
	var line := LocText.render(oasis.rewards.get_option(&"oasis_ward").lines)
	check(line.contains("Refreshes your blessing to 3 charges"), "the card says it refreshes to 3 charges")
	claim(arena, &"oasis_ward")
	check(oasis.blessings.charges == 3, "the same ward refreshes to 3 (never 5)")
	await resolve_modals(arena)
	# A fatal hit stays fatal and consumes nothing.
	state.infection_remaining = 3.0
	state.immunity_remaining = 0.0
	check(contact(arena, walker), "the fatal hit is accepted")
	await frames(3)
	check(int(arena.flow_state) == FLOW_RESULT and oasis.blessings.charges == 3, "fatal: the run ends, no charge is used")
	await to_title()


func _test_cleansing_spring() -> void:
	var weights := {&"cleansing_spring": 100.0, &"fresh_insight": 100.0, &"swift_sands": 100.0}
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules(weights))
	var state: RunState = arena.run_state
	var cures: Node = arena.cures
	var gland_rng: int = arena.resonance.model.rng.state
	var loot: int = cures.loot_rng.state
	var glands: int = arena.resonance.ground_count()
	state.immunity_remaining = 0.0
	state.register_hit()
	arena.cures.on_infection_started()
	state.immunity_remaining = 0.5
	check(await open_oasis(arena) and oasis_has(arena, &"cleansing_spring"), "Cleansing Spring offered")
	var site := site_of(arena)
	var live: int = cures.live_pickups().size()
	var spawned := int((cures.economy.spawned as Dictionary).get(CureEconomyModel.SOURCE_OASIS, 0))
	claim(arena, &"cleansing_spring")
	check(not state.is_infected() and near(state.immunity_remaining, 2.0) and state.mutations.recovered,
		"infected: one real recovery with the normal Cure immunity")
	var pickups: Array = cures.live_pickups()
	var cure: Node3D = pickups[pickups.size() - 1] if pickups.size() > live else null
	check(cure != null and StringName(cure.source) == CureEconomyModel.SOURCE_OASIS
		and int((cures.economy.spawned as Dictionary)[CureEconomyModel.SOURCE_OASIS]) == spawned + 1,
		"one physical oasis-source Cure appears")
	var feet: Vector3 = arena.player.global_position
	check(cure != null and Vector2(cure.global_position.x - feet.x, cure.global_position.z - feet.z).length() >= 1.49
		and Vector2(cure.global_position.x - site.x, cure.global_position.z - site.z).length() <= 3.2,
		"it lies at the oasis, clear of the player's feet")
	check(arena.resonance.ground_count() == glands and arena.resonance.model.rng.state == gland_rng and cures.loot_rng.state == loot,
		"no gland roll, no Cure roll")
	await resolve_modals(arena)
	# Walk over it: the normal pickup stores it.
	paused = false
	arena.player.global_position = cure.global_position
	await physics_frames(6)
	paused = true
	check(state.cures == 1 and int(((cures.economy.picked_up as Dictionary)[CureEconomyModel.SOURCE_OASIS] as Dictionary).stored) == 1,
		"the oasis Cure is collected through the normal pickup")
	# Healthy with a full pouch: still a ground Cure.
	await reset_oasis(arena)
	state.immunity_remaining = 9999.0
	check(await open_oasis(arena) and oasis_has(arena, &"cleansing_spring"), "offered with a full pouch")
	live = cures.live_pickups().size()
	claim(arena, &"cleansing_spring")
	check(state.cures == 1 and cures.live_pickups().size() == live + 1, "a full pouch: the Cure waits on the ground")
	await resolve_modals(arena)
	# The ground cap filters it and never removes another Cure.
	await reset_oasis(arena)
	var origin: Vector3 = arena.player.global_position + Vector3(5.0, 0.0, 5.0)
	while cures.live_pickups().size() < state.rules.max_cure_pickups:
		cures.spawn_cure(origin, false, true, CureEconomyModel.SOURCE_BOSS)
	var full: Array = cures.live_pickups()
	check(await open_oasis(arena) and not oasis_has(arena, &"cleansing_spring") and arena.oasis.rewards.option_ids().size() == 2,
		"at the ground cap the Spring is not offered")
	check(cures.live_pickups() == full, "no Cure was removed")
	claim(arena, &"fresh_insight")
	await resolve_modals(arena)
	await to_title()
	# Revalidation at the claim: the cap is reached while the card is open.
	arena = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules(weights))
	state = arena.run_state
	cures = arena.cures
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 9999.0
	check(await open_oasis(arena) and oasis_has(arena, &"cleansing_spring"), "offered while the ground has room")
	var token: int = arena.oasis.rewards.token
	while cures.live_pickups().size() < state.rules.max_cure_pickups:
		cures.spawn_cure(arena.player.global_position + Vector3(5.0, 0.0, 5.0), true)
	full = cures.live_pickups()
	arena.oasis.choose(token, &"cleansing_spring")
	check(state.is_infected() and cures.live_pickups() == full and arena.oasis.rewards.token == token
		and not arena.oasis.rewards.is_kind_enabled(&"cleansing_spring") and int(arena.flow_state) == FLOW_OASIS,
		"no room at the claim: no heal, no Cure, the offer stays with the card greyed")
	check(cures.has_rescue_pickup(), "the rescue Cure is untouched")
	check(claim(arena, &"fresh_insight"), "another card of the same offer works")
	await resolve_modals(arena)
	await to_title()


func _test_buried_talisman() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"buried_talisman": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	var state: RunState = arena.run_state
	var shards: Node = arena.shards
	var model: MutationShardModel = shards.model
	state.level = 5000
	check(await open_oasis(arena), "oasis")
	claim(arena, &"buried_talisman")
	await resolve_modals(arena)
	check(int(shards.get_xp_bonus_percent()) == 25, "the slot pushed +25% to the shard ledger")
	arena.player.global_position = Vector3(0.0, arena.player.global_position.y, 0.0)
	var feet: Vector3 = arena.player.global_position
	var total := state.total_xp
	for index in range(4):
		shards.drop(feet + Vector3(cos(float(index) * PI * 0.5), 0.0, sin(float(index) * PI * 0.5)) * 1.4, 1)
	await frames(1)
	await collect_playing(arena)
	check(state.total_xp == total + 5, "four 1 XP pickups pay 4 + 1 bonus XP (quarter carry)")
	total = state.total_xp
	for index in range(4):
		shards.drop(feet + Vector3(0.3, 0.0, 0.0), 1)
	await collect_playing(arena)
	check(state.total_xp == total + 5, "the merged 4 XP shard pays the same")
	# A Supplies-style reward deposit is an ordinary shard and qualifies.
	total = state.total_xp
	shards.deposit(feet + Vector3(0.5, 0.0, 0.0), 8)
	await collect_playing(arena)
	check(state.total_xp == total + 10, "a deposited bundle earns the bonus when collected")
	# A bonus level is never multiplied.
	total = state.total_xp
	var earned := state.grant_bonus_level()
	check(state.total_xp == total + earned and model.bonus_earned_total == 4, "bonus levels never pass through the shard bonus")
	# grant_bonus_level only QUEUES the level (no flow request), so this returns
	# at once; the UPGRADE opens at the next PLAYING step (resolved below).
	await resolve_modals(arena)
	# Owed XP across frames; expiry keeps what was earned; one budget per frame.
	total = state.total_xp
	var calls := [0]
	var reentrant := func() -> void:
		calls[0] += 1
		shards.advance(STEP, 1.75)
	shards.changed.connect(reentrant)
	var refused: int = shards.reentry_refused
	shards.drop(feet + Vector3(0.2, 0.0, 0.0), 250000)
	for index in range(20):
		arena.advance_frame(STEP)
		if state.total_xp != total:
			break
	var first := state.total_xp - total
	check(first <= 160000 and int(shards.reentry_refused) > refused, "one budget per frame; the reentrant listener is refused")
	check(model.bonus_owed > 0, "the bonus is owed with the base")
	# The first drain step's level-up request opened the queued bonus level's
	# UPGRADE; no PLAYING time passes inside it. Resolve the real choice first
	# (synchronous resume, then the fixture re-pauses), THEN expire in PLAYING.
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING and state.pending_level_ups == 0 and last_resume_unpaused
		and model.bonus_owed > 0, "the queued level resolves for real and the bonus is still owed at expiry")
	arena.oasis.blessings.remaining = 0.01
	arena.advance_frame(STEP)
	check(not arena.oasis.blessings.is_active() and int(shards.get_xp_bonus_percent()) == 0, "the Talisman expired")
	await collect_playing(arena)
	shards.changed.disconnect(reentrant)
	check(state.total_xp == total + 312500 and model.is_settled() and model.is_conserved(),
		"expiry never erased the earned bonus: 250,000 + 62,500 exactly once")
	total = state.total_xp
	shards.drop(feet + Vector3(0.2, 0.0, 0.0), 40)
	await collect_playing(arena)
	check(state.total_xp == total + 40, "after expiry no bonus is added")
	await to_title()
	# A level-up listener with the bonus: one request, exact XP.
	arena = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"buried_talisman": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	state = arena.run_state
	check(await open_oasis(arena), "oasis")
	claim(arena, &"buried_talisman")
	await resolve_modals(arena)
	feet = arena.player.global_position
	arena.shards.drop(feet + Vector3(0.2, 0.0, 0.0), 16)
	for index in range(12):
		if int(arena.flow_state) != FLOW_PLAYING:
			break
		arena.advance_frame(STEP)
	check(state.total_xp == 20 and state.level == 2 and int(arena.flow_state) == FLOW_UPGRADE,
		"16 XP + 4 bonus reach level 2 and open the normal choice")
	await resolve_modals(arena)
	await to_title()


func _test_offering() -> void:
	var weights := {&"offering": 100.0, &"fresh_insight": 100.0, &"swift_sands": 100.0}
	var arena: Node = await new_arena(SCATTERGUNNER, MODE_ENDLESS, pool_rules(weights))
	var state: RunState = arena.run_state
	check(await open_oasis(arena) and not oasis_has(arena, &"offering"), "no Cure: no Offering card")
	claim(arena, &"fresh_insight")
	await resolve_modals(arena)
	state.cures = 1
	await reset_oasis(arena)
	check(await open_oasis(arena) and oasis_has(arena, &"offering"), "a carried Cure: Offering offered")
	check(LocText.render(arena.oasis.rewards.get_option(&"offering").lines).contains("pouch 1 -> 0 of 1"), "the card shows the cost")
	var level := state.level
	var used := state.cures_used
	claim(arena, &"offering")
	check(state.cures == 0 and state.cures_traded == 1 and state.cures_used == used and state.level == level + 1
		and not state.mutations.recovered, "one Cure for exactly one level; not a use or a recovery")
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE, "the normal upgrade choice follows")
	await resolve_modals(arena)
	state.cures = 1
	await reset_oasis(arena)
	check(await open_oasis(arena) and oasis_has(arena, &"offering"), "offered again")
	state.cures = 0
	level = state.level
	arena.oasis.choose(arena.oasis.rewards.token, &"offering")
	check(state.cures == 0 and state.level == level and int(arena.flow_state) == FLOW_OASIS, "no Cure at the claim: refused atomically")
	claim(arena, &"fresh_insight")
	await resolve_modals(arena)
	await to_title()


func _test_shared_slot_and_shelter() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"desert_hunter": 100.0, &"resonant_water": 100.0,
		&"oasis_ward": 100.0}))
	var player: Node = arena.player
	var base: float = player.get_stats().damage
	var walk: float = player.get_walk_speed()
	check(await open_oasis(arena), "oasis")
	claim(arena, &"desert_hunter")
	await resolve_modals(arena)
	await reset_oasis(arena)
	check(await open_oasis(arena) and oasis_has(arena, &"oasis_ward"), "second oasis")
	var line := LocText.render(arena.oasis.rewards.get_option(&"oasis_ward").lines)
	check(line.contains("Replaces Desert Hunter (") and line.contains("s left)"), "the card names the blessing it replaces")
	claim(arena, &"resonant_water")
	check(arena.oasis.blessings.get_active_id() == &"desert_hunter" and bool(arena.resonance.is_active()),
		"Resonance runs in parallel and never touches the blessing slot")
	await resolve_modals(arena)
	var lantern: BlessingDefinition = load(KEPT_LANTERN)
	check(StringName(arena.oasis.grant_blessing(lantern)) == BlessingState.RESULT_REPLACED, "the Caravan blessing replaces it")
	# CHANGED CONTRACT (Abandoned Caravan, deliberate): Kept Lantern no longer changes the
	# walk speed; it adds +1 s to the accepted-hit immunity instead.
	check(near(player.get_stats().damage, base) and near(player.get_walk_speed(), walk)
		and near(arena.oasis.blessings.remaining, 45.0)
		and near(arena.run_state.get_hit_immunity(), arena.run_state.get_unblessed_hit_immunity() + 1.0),
		"Kept Lantern: +1 s hit immunity for 45 s, the damage bonus is gone, walk speed unchanged")
	await to_title()


func _test_travel_restart_and_hud() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_ENDLESS, pool_rules({&"buried_talisman": 100.0, &"fresh_insight": 100.0,
		&"supplies": 100.0}))
	arena.travel.debug_enabled = true
	check(await open_oasis(arena), "oasis")
	claim(arena, &"buried_talisman")
	await resolve_modals(arena)
	steps(arena, 5.0)
	# TIMER FREEZE ACROSS TRAVEL. The blessing ticks only in PLAYING frames,
	# by the same delta that advances the run's active clock (elapsed_time).
	# This check formerly let eight UNPAUSED frames run after the travel and
	# allowed a 0.2 s blessing loss: those frames were already PLAYING again
	# after `resolved`, so the tolerance measured headless wall-clock frame
	# time, not the fade (observed: 55.000 -> 54.815 s). Now the
	# AREA_TRAVEL span is observed at `arrived` (mid-swap) and at `resolved`
	# (the travel's end, where the fixture holds the tree paused again), the
	# blessing loss is compared with the active clock, and the resume is
	# stepped explicitly. Destination and XP bonus are asserted separately.
	var left: float = arena.oasis.blessings.remaining
	var clock0: float = arena.elapsed_time
	var seen := {}
	var on_arrived := func(_arrival: Vector3) -> void:
		seen["arrived_flow"] = int(arena.flow_state)
		seen["arrived_left"] = float(arena.oasis.blessings.remaining)
		seen["arrived_clock"] = float(arena.elapsed_time)
	var on_resolved := func() -> void:
		# Runs after the Arena's own resume (connected first): hold here.
		seen["resolved_left"] = float(arena.oasis.blessings.remaining)
		seen["resolved_clock"] = float(arena.elapsed_time)
		paused = true
	arena.travel.arrived.connect(on_arrived)
	arena.travel.resolved.connect(on_resolved)
	paused = false
	check(arena.travel.debug_travel_now(true), "travel to the Cistern")
	await frames(8)
	paused = true
	arena.travel.arrived.disconnect(on_arrived)
	arena.travel.resolved.disconnect(on_resolved)
	check(arena.get_area_id() == &"cistern" and int(arena.flow_state) == FLOW_PLAYING, "arrived in the Cistern, PLAYING (held)")
	check(int(seen.get("arrived_flow", -1)) == FLOW_AREA_TRAVEL and near(float(seen.get("arrived_left", -1.0)), left)
		and near(float(seen.get("arrived_clock", -1.0)), clock0), "mid-travel (AREA_TRAVEL): blessing and run clock frozen")
	check(near(float(seen.get("resolved_left", -1.0)), left) and near(float(seen.get("resolved_clock", -1.0)), clock0),
		"at the travel's end the blessing lost nothing (%.4f -> %.4f s)" % [left, float(seen.get("resolved_left", -1.0))])
	var clock1: float = arena.elapsed_time
	var left1: float = arena.oasis.blessings.remaining
	check(near(left - left1, clock1 - clock0), "blessing loss equals active run time (%.4f s vs %.4f s)" % [left - left1, clock1 - clock0])
	check(arena.oasis.blessings.get_active_id() == &"buried_talisman" and int(arena.shards.get_xp_bonus_percent()) == 25,
		"travel keeps the Buried Talisman and its +25% XP bonus")
	for index in range(8):
		arena.advance_frame(STEP)
	check(near(arena.oasis.blessings.remaining, left1 - 8.0 * STEP) and near(arena.elapsed_time - clock1, 8.0 * STEP),
		"after the travel the blessing resumes with PLAYING time (8 steps = %.2f s)" % (8.0 * STEP))
	check(not bool(arena.oases.debug_spawn_now()), "the Cistern never places an oasis")
	await to_title()
	var fresh: Node = await new_arena(GUNSLINGER)
	check(not fresh.oasis.blessings.is_active() and int(fresh.shards.get_xp_bonus_percent()) == 0
		and near(fresh.player.get_blessing_damage_multiplier(), 1.0) and not fresh.oasis.rewards.has_offer()
		and int(fresh.oasis.rewards.offers_created) == 0, "a new run starts with nothing")
	await to_title()


func _test_mode_exclusions() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_SURVIVAL)
	check(not bool(arena.oasis.events_enabled) and not bool(arena.oases.debug_spawn_now()), "Timed Survival places no oasis")
	for index in range(200):
		if int(arena.flow_state) != FLOW_PLAYING:
			break
		arena.advance_frame(0.5)
	check(int(arena.oases.sites_created) == 0 and int(arena.oasis.rewards.offers_created) == 0,
		"no oasis, channel or reward in 100 s of Timed Survival")
	await to_title()
