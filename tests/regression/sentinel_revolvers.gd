extends SceneTree

# ---------------------------------------------------------------------------
# SENTINEL REVOLVERS (docs/ARCHITECTURE.md "Passives"): the pure rules, the
# run-rank card in the level-up pool (alone and together with Warden Blades),
# its presentation and texts, the damage attribution, the fixed presentation
# pools, the controller's once-only composition of one or both passives, the
# synthesized shot cue and the Skill Tree icon. Headless, no arena (the
# real-arena behaviour is sentinel_revolvers_gameplay.gd; profiles and
# transactions are sentinel_revolvers_transactions.gd). Import the project in
# the editor first.
#
#   rules         2 revolvers floating 1.3 m left / right at 1.5 m (hover,
#                 rest pose, bounded turn, muzzle on the pivot -> aim line at
#                 the drawn barrel length, recoil), 0.8 s shared cadence (II 0.65 s), range 7 m (I 8.5 m),
#                 18 m/s, 0.6 s lifetime, flight distance = range, 0.5 damage
#                 (III two shots of 0.25: the same 0.5 per tick), exactly two
#                 revolvers at every rank, budgets, nearest-first order
#   pool          the card is in no base pool; bind adds it only when
#                 equipped; equipping takes no slot, the first rank one;
#                 max rank 3; with Warden Blades both cards are independent
#                 (own ranks, one slot each); a full build offers neither
#   presentation  card rows read the rules; Warden rows unchanged; the Skill
#                 Tree detail names the base numbers; EN/DE/PL have every source
#   attribution   PASSIVE_WEAPON is the existing PASSIVE kind: player damage,
#                 secondary, proc-free, quiet, never direct / Ultimate
#   pools         view pools 2 revolvers / 16 shots / 2 muzzles / 6 impacts
#                 never grow; the controller composes ONE Sentinel (and ONE
#                 Warden when both are equipped), refuses a second setup,
#                 closes on a result; camera-facing revolvers (barrel tip,
#                 flip, recoil); the side pivots / teleport / MAX_STEP clamp
#                 on a bare actor
#   assets        the sentinel_shot SFX exists (own one-voice group, never
#                 steals the pool) and renders; the icon is generated locally
#
# Summary: "SENTINEL REVOLVERS checks=N failures=M sections=K/6"; exit 1 on
# any failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/sentinel_revolvers.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelView := preload("res://scripts/passives/sentinel_revolvers_view.gd")
const SentinelEffect := preload("res://scripts/passives/sentinel_revolvers_effect.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const PassiveController := preload("res://scripts/passives/passive_controller.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
# The Skill Tree modal script names the GameLocale autoload, which a
# compile-time preload of this SceneTree script cannot resolve: it is LOADED
# AT RUNTIME (after the autoloads exist) where it is used.
const SKILL_TREE_MODAL_PATH := "res://scripts/ui/menus/skill_tree_modal.gd"
const IconArt := preload("res://scripts/ui/menus/skill_icon_art.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const SoundBank := preload("res://scripts/audio/sound_bank.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const SECTION_MINIMUMS := {"rules": 36, "pool": 24, "presentation": 20, "attribution": 9, "pools": 22, "assets": 8}
const CARD := &"sentinel_revolvers"
const WARDEN_CARD := &"warden_blades"

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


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
	root.get_node("GameLocale").call("begin_debug_lease")
	root.get_node("GameLocale").call("set_locale_now", "en")
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("pool")
	_test_pool()
	end_section()
	begin_section("presentation")
	_test_presentation()
	end_section()
	begin_section("attribution")
	_test_attribution()
	end_section()
	begin_section("pools")
	await _test_pools()
	end_section()
	begin_section("assets")
	_test_assets()
	end_section()
	root.get_node("GameLocale").call("set_locale_now", "en")
	root.get_node("GameLocale").call("end_debug_lease")
	print("SENTINEL REVOLVERS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _state(character_index: int) -> UpgradeState:
	return UpgradeState.new(CHARACTERS.get_definition(character_index))


func _row_keys(view: Dictionary) -> Array:
	var keys: Array = []
	for row: Dictionary in view.get("rows", []):
		keys.append(row.key)
	return keys


func _row(view: Dictionary, key: StringName) -> Dictionary:
	for row: Dictionary in view.get("rows", []):
		if StringName(row.key) == key:
			return row
	return {}


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(Rules.ID == PassiveCatalog.SENTINEL_REVOLVERS and Rules.CARD_ID == CARD and Rules.MAX_RANK == 3, "stable ids, max rank 3")
	# CHANGED CONTRACT (passive formation): the revolvers no longer orbit; they
	# float at fixed shoulder pivots left / right of the player (the old orbit
	# checks became the equally exact pivot / muzzle / recoil checks below).
	check(Rules.REVOLVERS == 2 and Rules.SIDE_OFFSET == 1.3 and Rules.MUZZLE_HEIGHT == 1.5 and Rules.ORBIT_RADIUS == Rules.SIDE_OFFSET,
		"two revolvers 1.3 m left / right at 1.5 m shoulder height (the detail text's {radius} is that side distance)")
	for rank in range(-1, 5):
		check(Rules.revolver_count(rank) == 2, "exactly two revolvers at rank %d" % rank)
	var side := Vector3.RIGHT
	var a := Rules.revolver_anchor(Vector3(2.0, 0.0, -3.0), 0, 0.7, side) - Vector3(2.0, 0.0, -3.0)
	var b := Rules.revolver_anchor(Vector3(2.0, 0.0, -3.0), 1, 0.7, side) - Vector3(2.0, 0.0, -3.0)
	# CHANGED CONTRACT (passive formation spacing): both pivots also sit
	# BACK_OFFSET behind the player (world -Z for screen-right +X), which lifts
	# them on screen above the held weapon; the side distance is unchanged.
	check(is_equal_approx(a.x, -1.3) and is_equal_approx(b.x, 1.3) and is_equal_approx(a.z, -Rules.BACK_OFFSET)
		and is_equal_approx(b.z, -Rules.BACK_OFFSET) and Rules.BACK_OFFSET >= 0.22 and Rules.BACK_OFFSET <= 0.3
		and Rules.back_axis(side).is_equal_approx(Vector3.FORWARD),
		"revolver 0 is exactly 1.3 m screen-left, revolver 1 exactly 1.3 m screen-right, both %.2f m behind the player" % Rules.BACK_OFFSET)
	check(absf(a.y - Rules.MUZZLE_HEIGHT) <= Rules.HOVER_AMPLITUDE + 0.0001 and absf(b.y - Rules.MUZZLE_HEIGHT) <= Rules.HOVER_AMPLITUDE + 0.0001
		and not is_equal_approx(a.y, b.y), "both hover within +-3 cm of shoulder height, out of step with each other")
	var still := Rules.revolver_anchor(Vector3.ZERO, 1, 0.7 + Rules.HOVER_SECONDS * 3.0, side)
	check(still.is_equal_approx(Rules.revolver_anchor(Vector3.ZERO, 1, 0.7, side)) and Rules.HOVER_AMPLITUDE > 0.0
		and Rules.HOVER_AMPLITUDE <= 0.05, "the hover is a subtle periodic bob (no drift, no orbit)")
	check(Rules.rest_angle(0) == PI and Rules.rest_angle(1) == 0.0, "idle: the left revolver points left, the right one right")
	check(is_equal_approx(Rules.turn_toward(0.1, PI, 0.2), 0.3) and is_equal_approx(Rules.turn_toward(PI - 0.05, -PI + 0.05, 1.0), -PI + 0.05),
		"turning is bounded and takes the short way round (across +-PI)")
	var basis := Formation.default_view_basis()
	var pivot := Vector3(1.3, 1.5, 0.0)
	var aim := Vector3(6.0, 0.9, 2.0)
	var tip := Rules.muzzle_point(pivot, aim, basis)
	check(is_equal_approx((tip - pivot).normalized().dot((aim - pivot).normalized()), 1.0),
		"the muzzle lies on the pivot -> aim line (the target ray covers the barrel)")
	check(is_equal_approx(Formation.screen_offset(tip - pivot, basis).length(), Rules.BARREL_REACH),
		"on screen the muzzle is exactly the drawn barrel length (%.4f m) from the pivot" % Rules.BARREL_REACH)
	check(Rules.muzzle_point(pivot, pivot + Vector3(0.05, 0.0, 0.0), basis).is_equal_approx(pivot + Vector3(0.05, 0.0, 0.0)),
		"the muzzle never passes the aim point")
	check(Rules.recoil_offset(0.0) == 0.0 and Rules.recoil_offset(Rules.RECOIL_SECONDS * 0.5) > 0.03
		and Rules.recoil_offset(Rules.RECOIL_SECONDS * 0.5) <= Rules.RECOIL_DISTANCE and Rules.recoil_offset(Rules.RECOIL_SECONDS) == 0.0,
		"recoil: none at the firing step (drawn tip = shot origin), a small kick, then back")
	check(Rules.BASE_INTERVAL == 0.8 and Rules.interval(0) == 0.8 and Rules.interval(1) == 0.8
		and Rules.interval(2) == 0.65 and Rules.interval(3) == 0.65, "cadence 0.8 / 0.8 / 0.65 / 0.65 s (II, cumulative)")
	check(Rules.shot_range(0) == 7.0 and Rules.shot_range(1) == 8.5 and Rules.shot_range(2) == 8.5 and Rules.shot_range(3) == 8.5,
		"range 7 m, 8.5 m from rank I (cumulative)")
	check(Rules.flight_distance(0) == 7.0 and Rules.flight_distance(1) == 8.5 and Rules.flight_distance(3) == 8.5,
		"the visible flight distance follows the range")
	check(Rules.PROJECTILE_SPEED == 18.0 and Rules.lifetime(0) == 0.6 and Rules.lifetime(3) == 0.6, "18 m/s, 0.6 s lifetime")
	for rank in range(4):
		check(Rules.flight_distance(rank) / Rules.PROJECTILE_SPEED <= Rules.lifetime(rank) + 0.000001,
			"rank %d: the flight distance is reachable within the lifetime (consistent TTL)" % rank)
	# x100 ENEMY-HEALTH UNIT (docs/ARCHITECTURE.md "Enemy health unit x100"):
	# 0.5 / 0.25 per shot are 50 / 25 in the x100 enemy-health unit (the same
	# two shots per base Walker); every other number is unchanged.
	check(Rules.damage(0) == 50.0 and Rules.damage(1) == 50.0 and Rules.damage(2) == 50.0 and Rules.damage(3) == 25.0,
		"damage per shot 50 / 50 / 50 / 25")
	check(Rules.shots_per_tick(0) == 1 and Rules.shots_per_tick(2) == 1 and Rules.shots_per_tick(3) == 2,
		"one shot per tick, two at rank III")
	for rank in range(4):
		check(is_equal_approx(Rules.damage_per_tick(rank), 50.0), "rank %d: 50 damage per tick (no hidden jump)" % rank)
	check(Rules.clamp_rank(-3) == 0 and Rules.clamp_rank(9) == 3 and Rules.damage(99) == Rules.damage(3)
		and Rules.interval(-1) == 0.8, "ranks clamp; out-of-range ranks never invent values")
	check(Rules.MAX_PROJECTILES == 16 and Rules.CANDIDATE_BUDGET <= 64 and Rules.LOS_RAY_BUDGET <= 12
		and Rules.MAX_SWEEPS <= 4 and is_equal_approx(Rules.MAX_STEP, 0.05), "fixed budgets: 16 shots, bounded queries / rays")
	var radii := Rules.search_radii(0)
	check(radii.size() <= Rules.SEARCH_RINGS and radii[radii.size() - 1] == 7.0, "rings end at the 7 m range")
	var ascending := true
	for index in range(radii.size() - 1):
		ascending = ascending and radii[index] < radii[index + 1]
	check(ascending and Rules.search_radii(1)[Rules.search_radii(1).size() - 1] == 8.5, "rings ascend; rank I ends at 8.5 m")
	var near_one := {"distance": 2.0, "key": 50}
	var far_one := {"distance": 3.0, "key": 1}
	var tie := {"distance": 2.0, "key": 60}
	check(Rules.nearer(near_one, far_one) and not Rules.nearer(far_one, near_one), "the nearer target first")
	check(Rules.nearer(near_one, tie) and not Rules.nearer(tie, near_one), "ties: the smaller id first (deterministic)")
	check(Rules.reaches(Vector3.ZERO, Vector3(7.3, 0.0, 0.0), 0.45, 0) and not Rules.reaches(Vector3.ZERO, Vector3(7.6, 0.0, 0.0), 0.45, 0),
		"the muzzle reach limit counts the target's body radius (7 m flight)")
	check(Rules.reaches(Vector3.ZERO, Vector3(8.8, 0.0, 0.0), 0.45, 1), "rank I reaches 8.5 m of flight")
	var effect := Rules.rank_effect(3)
	check(int(effect.revolvers) == 2 and float(effect["range"]) == 8.5 and float(effect.interval) == 0.65
		and int(effect.shots) == 2 and float(effect.damage) == 25.0 and is_equal_approx(float(effect.damage_per_tick), 50.0),
		"rank_effect(3) states the exact cumulative numbers")
	check(Rules.SHOT_SFX == &"sentinel_shot" and Rules.AIM_HOLD > 0.0 and Rules.SEARCH_RETRY > 0.0, "one shot cue id; aim hold; retry")


# ------------------------------------------------------------------- pool --

func _test_pool() -> void:
	var card := UpgradeCatalog.passive_card(Rules.ID)
	check(card != null and card.id == CARD and card.max_rank == 3 and card.passive_id == Rules.ID and card.is_passive_card()
		and card.rank_values.is_empty(), "one passive card, max rank 3, no weapon stats")
	check(UpgradeCatalog.validate().is_empty(), "the upgrade catalog validates (%s)" % ", ".join(UpgradeCatalog.validate()))
	# CHANGED COUNT (Scrap Guardians): Scrap Guardians appended a third passive card.
	# CHANGED COUNT (Thunder Totem): a fourth passive card is appended; the first
	# three keep their order.
	check(UpgradeCatalog.passive_card(WardenRules.ID) != null and UpgradeCatalog.passive_cards().size() == Contract.AUTOMATIC_COUNT
		and (UpgradeCatalog.passive_cards()[1] as UpgradeDefinition).passive_id == Rules.ID,
		"Warden Blades keeps its card; one passive card per shipped passive, Sentinel second")
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		var ids: Array[StringName] = []
		for upgrade in UpgradeCatalog.for_character(definition.id):
			ids.append(upgrade.id)
		check(not ids.has(CARD), "%s: the card is not in the base pool" % definition.id)
		var plain := _state(index)
		check(plain.check_rank_up(CARD) == UpgradeState.REASON_NOT_IN_POOL, "%s: without the passive it is never offered" % definition.id)
	var state := _state(0)
	var size := state.pool.size()
	check(state.bind_passives([Rules.ID, Rules.ID, &"junk", 7]) and state.pool.size() == size + 1, "binding adds the card once")
	check(not state.bind_passives([WardenRules.ID]) and not state.has_passive(WardenRules.ID), "a second bind is refused")
	check(state.passive_rank(Rules.ID) == 0 and state.get_selected_count() == 0, "equipped: base form, no build slot")
	check(state.check_rank_up(WARDEN_CARD) == UpgradeState.REASON_NOT_IN_POOL, "only the EQUIPPED passive's card is offered")
	var damage_before := state.get_stats().damage
	check(state.apply(CARD) and state.passive_rank(Rules.ID) == 1 and state.get_selected_count() == 1, "rank I takes one slot")
	check(state.apply(CARD) and state.apply(CARD) and state.passive_rank(Rules.ID) == 3 and state.get_selected_count() == 1,
		"ranks II and III take no further slot")
	check(not state.apply(CARD) and state.check_rank_up(CARD) == UpgradeState.REASON_MAXED and state.is_skill_exhausted(CARD),
		"rank IV refused; a maxed card counts as exhausted (normal replacement rules)")
	check(is_equal_approx(state.get_stats().damage, damage_before), "passive ranks never change weapon stats")
	# Warden Blades + Sentinel Revolvers together (Shared Passive Slots II).
	for index in range(CHARACTERS.count()):
		var both := _state(index)
		var base_size := both.pool.size()
		check(both.bind_passives([WardenRules.ID, Rules.ID]) and both.pool.size() == base_size + 2,
			"%d: both cards join the pool" % index)
		check(both.get_eligible_ids().has(CARD) and both.get_eligible_ids().has(WARDEN_CARD) and both.get_selected_count() == 0,
			"%d: both offered; equipping both takes no slot" % index)
		both.apply(CARD)
		both.apply(WARDEN_CARD)
		both.apply(WARDEN_CARD)
		check(both.passive_rank(Rules.ID) == 1 and both.passive_rank(WardenRules.ID) == 2 and both.get_selected_count() == 2,
			"%d: independent run ranks; each passive's first rank takes its own slot" % index)
	# A full build keeps both base forms and offers neither card.
	var full := _state(2)
	full.bind_passives([WardenRules.ID, Rules.ID])
	var guard := 0
	while full.get_selected_count() < UpgradeState.MAX_SELECTED_SKILLS and guard < 40:
		guard += 1
		var picked := false
		for id in full.get_eligible_ids():
			if id != CARD and id != WARDEN_CARD and full.get_rank(id) == 0 and full.apply(id):
				picked = true
				break
		if not picked:
			break
	check(full.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS, "five other skills fill the build")
	check(full.check_rank_up(CARD) == UpgradeState.REASON_BUILD_FULL and full.check_rank_up(WARDEN_CARD) == UpgradeState.REASON_BUILD_FULL,
		"a full build offers neither unchosen passive card")
	check(full.has_passive(Rules.ID) and full.passive_rank(Rules.ID) == 0 and full.has_passive(WardenRules.ID),
		"both base forms stay (rank 0)")


# ----------------------------------------------------------- presentation --

func _test_presentation() -> void:
	var state := _state(1)
	state.bind_passives([Rules.ID])
	var first := UpgradePresentation.describe(state, CARD)
	var keys := _row_keys(first)
	check(keys.has(&"sentinel_range") and keys.has(&"sentinel_rules") and keys.has(&"sentinel_parity")
		and not keys.has(&"sentinel_damage"), "rank I: the range, the rules line and the parity line")
	check(String(_row(first, &"sentinel_range").text) == "Range: 7.0 m -> 8.5 m", "rank I text (EN): %s" % _row(first, &"sentinel_range").text)
	check(is_equal_approx(float(_row(first, &"sentinel_range").before), 7.0) and is_equal_approx(float(_row(first, &"sentinel_range").after), 8.5),
		"rank I row numbers 7 -> 8.5")
	check(String(first.title) == "SENTINEL REVOLVERS" and bool(first.enabled) and String(first.rank) == "Next rank: 1/3",
		"title, enabled, next rank 1/3")
	state.apply(CARD)
	var second := UpgradePresentation.describe(state, CARD)
	check(String(_row(second, &"sentinel_interval").text) == "Shared cadence: one tick every 0.8s -> 0.65s",
		"rank II text: %s" % _row(second, &"sentinel_interval").text)
	check(is_equal_approx(float(_row(second, &"sentinel_interval").after), 0.65), "rank II row: 0.65 s")
	state.apply(CARD)
	var third := UpgradePresentation.describe(state, CARD)
	check(String(_row(third, &"sentinel_shots").text) == "Shots per tick: 1 -> 2, one from each revolver", "rank III shots text")
	check(String(_row(third, &"sentinel_damage").text) == "Damage per shot: 50 -> 25", "rank III damage text 50 -> 25")
	check(_row_keys(third).has(&"sentinel_targets"), "rank III: same total, prefers different targets")
	state.apply(CARD)
	check(String(UpgradePresentation.describe(state, CARD).rank) == "MAX", "a maxed card says MAX")
	# Warden Blades rows are unchanged by Sentinel Revolvers.
	var warden := _state(1)
	warden.bind_passives([WardenRules.ID])
	# CHANGED CONTRACT (passive formation): the Warden's outer ring is 3.1 m,
	# 3.4 m from rank I (Sentinel Revolvers still never changes its rows).
	check(String(_row(UpgradePresentation.describe(warden, WARDEN_CARD), &"warden_radius").text) == "Wider orbit: 3.1 m -> 3.4 m",
		"Warden Blades rank I row unchanged by the Sentinel")
	var modal_script := load(SKILL_TREE_MODAL_PATH) as GDScript
	check(modal_script != null, "the Skill Tree modal script loads at runtime")
	var detail := String(modal_script.call("sentinel_numbers_text")) if modal_script != null else ""
	# CHANGED CONTRACT (passive formation): the detail now names the 1.3 m side
	# distance of the floating revolvers instead of a 1.1 m orbit.
	check(detail.contains("1.3 m to your left and right") and detail.contains("0.8") and detail.contains("7")
		and detail.contains("50.0 damage") and detail.contains("3") and not detail.contains("orbit"),
		"the Skill Tree detail names 1.3 m left / right (no orbit), 0.8 s, 7 m, 50.0 damage and 3 ranks: %s" % detail)
	root.get_node("GameLocale").call("set_locale_now", "de")
	var german := String(modal_script.call("sentinel_numbers_text")) if modal_script != null else ""
	check(german.contains("1,3") and german.contains("0,8") and german.contains("links und rechts") and not german.contains("{"),
		"German detail uses decimal commas: %s" % german)
	check(String(UpgradePresentation.describe(state, CARD).title) == "WÄCHTERREVOLVER", "German card title")
	root.get_node("GameLocale").call("set_locale_now", "pl")
	var polish := String(modal_script.call("sentinel_numbers_text")) if modal_script != null else ""
	check(polish.contains("1,3") and polish.contains("0,8") and polish.contains("50,0") and not polish.contains("{"),
		"Polish detail uses decimal commas: %s" % polish)
	# The catalog stores the exact name key; English via en.po, Polish through
	# the real translation lookup.
	check(String(PassiveCatalog.display_name(Rules.ID)) == "shared.sentinel_revolvers"
		and _en(PassiveCatalog.display_name(Rules.ID)) == "Sentinel Revolvers"
		and LocText.translate(PassiveCatalog.display_name(Rules.ID)) == "Rewolwery Wartownika", "Polish passive name")
	root.get_node("GameLocale").call("set_locale_now", "en")
	# The catalog and the card store neutral keys: each is an en.po key that
	# DE / PL carry in the same context with the English placeholders. Each
	# English message is the en.po msgstr of such a key (labels show the
	# English).
	var catalogs := _po_catalogs()
	var source_keys := PackedStringArray([PassiveCatalog.display_name(Rules.ID), PassiveCatalog.description(Rules.ID),
		card_text("display"), card_text("description")])
	for key in source_keys:
		var present := true
		for language: String in catalogs:
			present = present and _po_key(catalogs, language, key)
		check(present, "EN/DE/PL have \"%s\"" % LocText.source(key).left(40))
	# CHANGED CONTRACT (passive formation): the base-form line names the side
	# distance of the floating revolvers (no orbit), matching the detail above.
	var sources := PackedStringArray(["Range: {before} m -> {after} m",
		"Shared cadence: one tick every {before} -> {after}", "Shots per tick: {before} -> {after}, one from each revolver",
		"Damage per shot: {before} -> {after}", "Same total damage per tick; prefers two different targets",
		"No homing, pierce or ricochet; walls stop the shots",
		"Same for every character: weapon, crit and bleed bonuses do not apply",
		"Base form: {revolvers} revolvers float {radius} m to your left and right and share one shot every {seconds} s at the nearest visible enemy within {range} m, {damage} damage per hit; walls block them. The same for every character; level-ups add up to {ranks} run ranks.",
		"Passives: {passives}"])
	for message in sources:
		var present := true
		for language: String in catalogs:
			present = present and _po_has(catalogs, language, message)
		check(present, "EN/DE/PL have \"%s\"" % message.left(40))


func card_text(field: String) -> String:
	var card := UpgradeCatalog.passive_card(Rules.ID)
	return card.display_name if field == "display" else card.description


# ---------------------------------------------------- message key helpers --
# Stored text is a stable neutral KEY; localization/en.po msgstr is the
# authoritative English. Every check keeps its own independent English literal.

func _en(text: Variant, context: String = "") -> String:
	# English source of a genuine key; "" for anything else, so a legacy
	# English literal (an in-memory alias) never passes as a stored key.
	var key := String(text)
	return LocText.source(key, context) if LocText.is_key(key, context) else ""


func _po_entries(language: String) -> Dictionary:
	# One shipped PO file as written on disk: "context\u0004key" -> msgstr
	# (header skipped). Parsed from the file, so the in-memory legacy English
	# aliases never count as catalog entries.
	var result := {}
	var entry := {}
	var field := ""
	var lines := FileAccess.get_file_as_string("res://localization/%s.po" % language).split("\n")
	lines.append("")
	for raw_line: String in lines:
		var line := raw_line.strip_edges()
		if line.begins_with("#"):
			continue
		if line.is_empty() or ((line.begins_with("msgctxt ") or line.begins_with("msgid ")) and entry.has("msgstr")):
			if entry.has("msgstr") and not String(entry.get("msgid", "")).is_empty():
				result[String(entry.get("msgctxt", "")) + "\u0004" + String(entry["msgid"])] = String(entry["msgstr"])
			entry = {}
			field = ""
			if line.is_empty():
				continue
		for field_name: String in ["msgctxt", "msgid", "msgstr"]:
			if line.begins_with(field_name + " "):
				field = field_name
				entry[field] = ""
				line = line.substr(field_name.length() + 1).strip_edges()
				break
		if not field.is_empty() and line.length() >= 2 and line.begins_with("\"") and line.ends_with("\""):
			entry[field] = String(entry[field]) + line.substr(1, line.length() - 2).c_unescape()
	return result


func _po_catalogs() -> Dictionary:
	# en / de / pl entries as written on disk.
	var catalogs := {}
	for language: String in ["en", "de", "pl"]:
		catalogs[language] = _po_entries(language)
	return catalogs


func _po_has(catalogs: Dictionary, language: String, english: String, context: String = "", translated: bool = false) -> bool:
	# true when en.po holds at least one neutral key (in `context`) whose msgstr
	# is exactly `english`, and `language` carries EVERY such key in the same
	# context with a non-empty msgstr keeping the English placeholders
	# (`translated`: DE / PL must also differ from the English text).
	var english_catalog: Dictionary = catalogs.get("en", {})
	var catalog: Dictionary = catalogs.get(language, {})
	var found := false
	for slot: String in english_catalog:
		var key := slot.get_slice("\u0004", 1)
		if slot.get_slice("\u0004", 0) != context or String(english_catalog[slot]) != english or key == english \
				or not LocText.is_key(key, context):
			continue
		found = true
		var text := String(catalog.get(slot, ""))
		if text.is_empty() or LocText.placeholders(text) != LocText.placeholders(english) \
				or (translated and language != "en" and text == english):
			return false
	return found


func _po_key(catalogs: Dictionary, language: String, key: String, context: String = "") -> bool:
	# true when `key` is a genuine neutral key of en.po (in `context`) and
	# `language` carries it with a non-empty msgstr keeping its placeholders.
	var slot := context + "\u0004" + key
	var english := String((catalogs.get("en", {}) as Dictionary).get(slot, ""))
	var text := String((catalogs.get(language, {}) as Dictionary).get(slot, ""))
	return LocText.is_key(key, context) and not english.is_empty() and english != key and not text.is_empty() \
		and LocText.placeholders(text) == LocText.placeholders(english)


# ------------------------------------------------------------ attribution --

func _test_attribution() -> void:
	var kind := DamageSource.PASSIVE_WEAPON
	check(kind == DamageSource.PASSIVE, "PASSIVE_WEAPON is the existing PASSIVE kind (no new damage family)")
	check(DamageSource.is_player_attributed(kind), "player damage (kills credit the played character)")
	check(DamageSource.is_secondary(kind) and DamageSource.is_passive(kind), "secondary and passive")
	check(not DamageSource.is_direct_weapon(kind), "never a direct weapon hit (no Ultimate charge / qualified time)")
	check(not DamageSource.counts_for_soul_harvest(kind) and not DamageSource.may_spread_bleed(kind)
		and not DamageSource.may_detonate_mark(kind), "no weapon death procs")
	check(not DamageSource.is_ultimate(kind) and not DamageSource.is_periodic(kind), "not an Ultimate, not a tick")
	check(DamageSource.is_quiet_hit(kind), "keeps the flash; no per-target hit sound")
	check(DamageSource.is_player_attributed(DamageSource.PASSIVE) and not DamageSource.is_player_attributed(13),
		"no new kind beyond PASSIVE exists")
	# CHANGED COUNT (Scrap Guardians): Scrap Guardians is appended after both.
	# CHANGED COUNT (Thunder Totem): appended fourth; the first three are unchanged.
	check(Contract.has_prefix(PassiveCatalog.ids(), [WardenRules.ID, Rules.ID, &"scrap_guardians"])
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES,
		"catalog order: Warden Blades, then Sentinel Revolvers, then Scrap Guardians, then Thunder Totem (appended)")


# ------------------------------------------------------------------ pools --

func _test_pools() -> void:
	var view: Node3D = SentinelView.new()
	root.add_child(view)
	await process_frame
	check(int(view.revolvers.size()) == 2 and int(view.projectiles.size()) == 16 and int(view.muzzles.size()) == 2
		and int(view.impacts.size()) == 6, "the view creates 2 revolvers, 16 shots, 2 muzzles, 6 impacts once")
	var children := view.get_child_count()
	check(children == int(view.call("pool_size")) and children == 26, "26 pooled sprites")
	for index in range(40):
		view.call("impact", Vector3(float(index), 0.0, 0.0))
		view.call("show_projectile", index, Vector3.ZERO, 0.0)
	check(view.get_child_count() == children and int(view.impacts_shown) == 40, "40 impacts reuse the 6 sparks")
	check(int(view.call("visible_projectiles")) == 16, "never more than 16 visible shots (slots past 15 ignored)")
	var pair: Array[Vector3] = [Vector3(-1.3, 1.5, 0.0), Vector3(1.3, 1.5, 0.0), Vector3(0.0, 1.5, 1.1)]
	view.call("show_revolvers", pair, PackedFloat32Array([PI, 0.0, 1.0]))
	check(int(view.shown_revolvers) == 2, "never more than two revolvers are shown")
	# CHANGED CONTRACT (passive formation): the revolvers face the camera and
	# turn in the screen plane; the drawn barrel tip is pivot + BARREL_REACH
	# along the on-screen aim, the grip stays down when pointing left.
	var basis := Formation.default_view_basis()
	var screen_dir := Vector2(cos(0.7), sin(0.7))
	view.call("show_revolvers", pair, PackedFloat32Array([PI - 0.2, 0.7]), PackedFloat32Array([0.0, 0.0]))
	var tip: Vector3 = view.call("barrel_tip", 1)
	check(Formation.screen_offset(tip - pair[1], basis).is_equal_approx(screen_dir * Rules.BARREL_REACH)
		and absf((tip - pair[1]).dot(basis.z)) < 0.0001, "the barrel tip lies in the camera plane along the 0.7 rad screen aim")
	check(view.revolvers[0].flip_v and not view.revolvers[1].flip_v and view.revolvers[0].global_basis.z.is_equal_approx(basis.z),
		"pointing left the art is flipped (grip down); every revolver faces the camera")
	view.call("show_revolvers", pair, PackedFloat32Array([PI, 0.0]), PackedFloat32Array([0.04, 0.0]))
	check(is_equal_approx(view.revolvers[0].global_position.x, -1.3 + 0.04) and view.revolvers[1].global_position.is_equal_approx(pair[1]),
		"recoil moves only the firing gun back along its barrel")
	view.call("muzzle", 0, Vector3.ZERO)
	view.call("muzzle", 1, Vector3.ONE)
	view.call("advance", 1.0)
	check(not view.muzzles[0].visible and not view.impacts[0].visible and view.revolvers[0].visible,
		"muzzles and impacts fade; revolvers stay")
	view.call("clear")
	check((view.call("visible_nodes") as Array).is_empty() and view.get_child_count() == children, "clear() hides everything")
	# A tracer lies flat along its flight: +X of the flat sprite follows the yaw.
	var yaw := 0.9
	var axis: Vector3 = SentinelView.flat_basis(yaw).x
	check(Vector2(axis.x, axis.z).normalized().is_equal_approx(Vector2(cos(yaw), sin(yaw))) and absf(axis.y) < 0.0001,
		"the flat tracer's +X points along the flight yaw")
	var gun: Image = SentinelView.revolver_image()
	var tracer: Image = SentinelView.projectile_image()
	# CHANGED CONTRACT (passive formation): a compact 19 x 15 revolver at the
	# hero's pixel size whose barrel is centred on the middle row and ends
	# exactly BARREL_PIXELS right of the centre.
	check(gun.get_width() == 19 and gun.get_height() == 15 and tracer.get_width() == 10 and tracer.get_height() == 5,
		"revolver 19 x 15, tracer 10 x 5 pixel art")
	var muzzle_column := int(float(gun.get_width()) * 0.5 + Rules.BARREL_PIXELS) - 1
	# The image is RGBA8, so palette colours are compared after the same 8-bit
	# quantization tolerance _count_colour uses; the symmetry pair is exact.
	check(_same_colour(gun.get_pixel(muzzle_column, 7), SentinelView.AZURE) and _same_colour(gun.get_pixel(muzzle_column + 1, 7), SentinelView.CONTOUR)
		and gun.get_pixel(muzzle_column, 6).to_rgba32() == gun.get_pixel(muzzle_column, 8).to_rgba32() and is_equal_approx(view.revolvers[0].pixel_size, Rules.PIXEL),
		"the azure muzzle column ends at the barrel tip on the centre row, symmetric above / below; hero pixel size")
	check(_count_colour(gun, SentinelView.CONTOUR) >= 12 and _count_colour(gun, SentinelView.BRASS) >= 10
		and _count_colour(gun, SentinelView.AZURE) >= 2, "the revolver: dark contour, brass body, azure muzzle")
	check(_count_colour(tracer, SentinelView.AZURE) >= 4 and _count_colour(tracer, SentinelView.PALE) >= 5
		and _count_colour(tracer, SentinelView.CONTOUR) >= 8, "the tracer: azure tail, pale core, dark contour")
	view.queue_free()
	# Controller composition.
	var actor := Node3D.new()
	root.add_child(actor)
	var controller: Node = PassiveController.new()
	root.add_child(controller)
	check(bool(controller.call("setup", null, actor, [Rules.ID, Rules.ID, &"junk", 3], Callable())),
		"the controller composes from the frozen list")
	check((controller.equipped as Array) == [Rules.ID] and controller.sentinel != null and controller.warden == null
		and controller.get_child_count() == 1, "ONE Sentinel effect and ONE view; no Warden")
	check(not bool(controller.call("setup", null, actor, [Rules.ID], Callable())) and int(controller.setups_refused) == 1
		and controller.get_child_count() == 1, "a second setup is refused (no duplicate revolvers)")
	var hud: Dictionary = controller.call("hud_state")
	check(StringName(hud.get("id", &"")) == Rules.ID and (hud.passives as Array).size() == 1 and String(hud.line).contains("Sentinel Revolvers"),
		"hud state names Sentinel Revolvers")
	var both: Node = PassiveController.new()
	root.add_child(both)
	both.call("setup", null, actor, [WardenRules.ID, Rules.ID], Callable())
	check(both.warden != null and both.sentinel != null and both.get_child_count() == 2 and (both.equipped as Array) == [WardenRules.ID, Rules.ID],
		"both passives: one Warden and one Sentinel, two views")
	var both_hud: Dictionary = both.call("hud_state")
	check((both_hud.passives as Array).size() == 2 and StringName(both_hud.id) == WardenRules.ID
		and String(both_hud.line).contains("Warden Blades") and String(both_hud.line).contains("Sentinel Revolvers"),
		"hud state lists both in loadout order (first entry keeps the 3a shape)")
	check((both.call("snapshot") as Dictionary).has("sentinel") and not ((both.call("snapshot") as Dictionary).sentinel as Dictionary).is_empty(),
		"the snapshot exposes the Sentinel diagnostics")
	# The formation on a bare actor (no flow, no space: no shot can happen).
	var effect: RefCounted = controller.sentinel
	for index in range(10):
		effect.call("advance", 1.0, 0, null)
	check(is_equal_approx(float(effect.clock), 10.0 * Rules.MAX_STEP), "each advance moves at most 1/20 s (no catch-up)")
	# CHANGED CONTRACT (passive formation): fixed side pivots with hover
	# instead of an orbit phase; idle revolvers rest pointing outward.
	var spots: Array = effect.call("revolver_positions")
	var clock := float(effect.clock)
	check(spots.size() == 2 and (spots[0] as Vector3).is_equal_approx(Rules.revolver_anchor(actor.global_position, 0, clock, Vector3.RIGHT))
		and (spots[1] as Vector3).is_equal_approx(Rules.revolver_anchor(actor.global_position, 1, clock, Vector3.RIGHT)),
		"revolvers 1.3 m left / right at shoulder height with their hover")
	check((effect.call("revolver_angles") as PackedFloat32Array) == PackedFloat32Array([PI, 0.0]), "idle: both point outward")
	actor.global_position = Vector3(40.0, 0.0, -25.0)
	effect.call("advance", Rules.MAX_STEP, 0, null)
	var moved: Array = effect.call("revolver_positions")
	check(absf((moved[0] as Vector3).x - 38.7) < 0.0001 and absf((moved[1] as Vector3).x - 41.3) < 0.0001
		and absf((moved[0] as Vector3).z + 25.0 + Rules.BACK_OFFSET) < 0.0001
		and absf((moved[1] as Vector3).z + 25.0 + Rules.BACK_OFFSET) < 0.0001, "a teleport moves both pivots with the player in the same step")
	check(int(effect.shots_fired) == 0 and int(effect.call("active_count")) == 0, "without flow / space: no shot")
	check(int((controller.sentinel_view as Node).shown_revolvers) == 2, "the view shows the two revolvers")
	controller.call("cancel_for_result")
	check(bool(controller.closed) and bool(effect.closed) and (controller.call("owned_visuals") as Array).is_empty(),
		"a result closes the effect and hides every sprite")
	var steps_closed := int(effect.steps)
	controller.call("advance", 0.05)
	effect.call("advance", 0.05, 0, null)
	check(int(effect.steps) == steps_closed, "a closed Sentinel never steps")
	var empty: Node = PassiveController.new()
	root.add_child(empty)
	empty.call("setup", null, actor, [], Callable())
	check(empty.sentinel == null and empty.sentinel_view == null and empty.get_child_count() == 0
		and (empty.call("hud_state") as Dictionary).is_empty(), "no passive: nothing composed")
	for node: Node in [controller, both, empty, actor]:
		node.queue_free()
	await process_frame


func _count_colour(image: Image, colour: Color) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if _same_colour(image.get_pixel(x, y), colour):
				count += 1
	return count


func _same_colour(pixel: Color, colour: Color) -> bool:
	# An opaque texel matching a palette colour within RGBA8 quantization.
	return pixel.a > 0.0 and absf(pixel.r - colour.r) < 0.01 and absf(pixel.g - colour.g) < 0.01 and absf(pixel.b - colour.b) < 0.01


# ----------------------------------------------------------------- assets --

func _test_assets() -> void:
	check(SoundBank.has_sfx(Rules.SHOT_SFX), "the sentinel_shot cue exists in the SoundBank")
	var spec: Dictionary = SoundBank.get_sfx_spec(Rules.SHOT_SFX)
	check(StringName(spec.get("group", &"")) == &"sentinel" and int(spec.get("max_voices", 0)) == 1,
		"its own one-voice group")
	check(float(spec.get("min_interval", 0.0)) > 0.0 and float(spec.get("min_interval", 1.0)) < Rules.RANK_TWO_INTERVAL,
		"a throttle below the fastest cadence (one cue per tick stays audible)")
	check(spec.get("steal_pool", true) == false and bool(spec.get("gameplay", false)) and not bool(spec.get("steal", true)),
		"never steals another voice; a gameplay sound (cut on pause / Restart / Title)")
	var samples: PackedFloat32Array = SoundBank.render_sfx(Rules.SHOT_SFX)
	var peak := 0.0
	for value in samples:
		peak = maxf(peak, absf(value))
	check(samples.size() > 0 and samples.size() < 22050 and peak > 0.1 and peak <= 1.0,
		"it renders a short, non-silent, unclipped one-shot (%d frames, peak %.2f)" % [samples.size(), peak])
	check(float(spec.get("volume_db", 0.0)) < float(SoundBank.get_sfx_spec(&"gun_shot").get("volume_db", 0.0)),
		"quieter than the Gunslinger's own report")
	check(PassiveCatalog.icon_id(Rules.ID) == &"sentinel_revolvers" and IconArt.MAPS.has(&"sentinel_revolvers")
		and IconArt.for_tree_node(&"passive", &"", Rules.ID) == &"sentinel_revolvers", "a generated Skill Tree icon")
	var icon := IconArt.texture(&"sentinel_revolvers").get_image()
	check(icon.get_width() == 12 and _count_colour(icon, IconArt.COLORS["A"]) >= 10
		and IconArt.texture(&"sentinel_revolvers") != IconArt.texture(&"node"), "a 12 x 12 azure-ringed revolver icon, not the fallback")
	var rows_ok := true
	for row: Variant in IconArt.MAPS[&"sentinel_revolvers"]:
		rows_ok = rows_ok and String(row).length() == 12
	check(rows_ok and (IconArt.MAPS[&"sentinel_revolvers"] as Array).size() == 12, "every icon row has 12 pixels")
