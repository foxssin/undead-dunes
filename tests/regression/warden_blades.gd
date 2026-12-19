extends SceneTree

# ---------------------------------------------------------------------------
# WARDEN BLADES (docs/ARCHITECTURE.md "Passives"): the pure rules, the run-rank
# card in the level-up pool, its presentation, the damage attribution policy,
# the fixed presentation pools and the controller's once-only composition.
# Headless, no arena (the real-arena behaviour is warden_blades_gameplay.gd).
# Import the project in the editor first.
#
#   rules         0.5 damage per hit (user-approved; replaces the earlier 10),
#                 rank II exactly 1/3 per blade (2/3 of the base, never
#                 rounded), 2 -> 3 blades, 3.1 -> 3.4 m, 2.4 s per revolution,
#                 shared 0.6 s lockout, pulse 12 hits / 4 s / 8 targets /
#                 knockback 4, budgets 16 hits / 64 candidates / 1/20 s step,
#                 even spacing, fair target order, candidate paging (5 pages
#                 per cycle, at most 256 excluded RIDs, no permanent
#                 starvation)
#   pool          the card is NOT in any base pool; bind_passives() adds it
#                 once for the equipped passive only; equipping takes no build
#                 slot, the first rank takes one of five; max rank 3; a full
#                 build keeps the base form (rank 0) and never offers the card
#   presentation  the card rows read the rules (radius, blades, damage 0.5 ->
#                 0.33, lockout, pulse, parity); EN/DE/PL have every source
#   attribution   DamageSource.PASSIVE is player damage, secondary, proc-free,
#                 quiet; never a direct weapon hit, never an Ultimate kind
#   pools         the view owns 3 blades, 6 sparks, 1 ring (never grows); the
#                 blade art keeps its 32 x 16 footprint with a dark contour and
#                 the sprite adds a faint stepped trail behind it (offset keeps
#                 the blade centred);
#                 the controller composes ONE effect, a second setup is refused
#
# Summary: "WARDEN BLADES checks=N failures=M sections=K/5"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/warden_blades.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/warden_blades_rules.gd")
const WardenView := preload("res://scripts/passives/warden_blades_view.gd")
const PassiveController := preload("res://scripts/passives/passive_controller.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const SECTION_MINIMUMS := {"rules": 30, "pool": 18, "presentation": 12, "attribution": 10, "pools": 12}
const CARD := &"warden_blades"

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
	root.get_node("GameLocale").call("end_debug_lease")
	print("WARDEN BLADES checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _state(character_index: int) -> UpgradeState:
	return UpgradeState.new(CHARACTERS.get_definition(character_index))


# ---------------------------------------------------- message key helpers --
# Stored text is a stable neutral KEY; localization/en.po msgstr is the
# authoritative English. Every check keeps its own independent English literal.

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


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	# x100 ENEMY-HEALTH UNIT (docs/ARCHITECTURE.md "Enemy health unit x100"):
	# the user-approved 0.5 / 1/3 per blade hit are 50 / 100/3 in the x100
	# enemy-health unit (a base Walker has 100 HP): the same two hits per
	# Walker at rank 0, the same three at rank II. Exact floats as before.
	check(Rules.BASE_DAMAGE == 50.0, "base damage is exactly 50 per blade hit (the approved 0.5 x 100)")
	check(Rules.RANK_TWO_DAMAGE == 100.0 / 3.0 and is_equal_approx(Rules.RANK_TWO_DAMAGE, Rules.BASE_DAMAGE * 2.0 / 3.0),
		"rank II deals exactly 100/3 per blade (2/3 of the base)")
	check(Rules.RANK_TWO_DAMAGE != 33.33 and Rules.RANK_TWO_DAMAGE != 0.0 and Rules.RANK_TWO_DAMAGE != 100.0,
		"rank II is never silently rounded")
	check(is_equal_approx(Rules.damage(2) * 3.0, 100.0), "three rank-II blades together equal two base blades (100)")
	check(Rules.damage(0) == 50.0 and Rules.damage(1) == 50.0 and Rules.damage(2) == 100.0 / 3.0 and Rules.damage(3) == 100.0 / 3.0,
		"damage per rank 50 / 50 / 100/3 / 100/3")
	check(Rules.blade_count(0) == 2 and Rules.blade_count(1) == 2 and Rules.blade_count(2) == 3 and Rules.blade_count(3) == 3,
		"blades 2 / 2 / 3 / 3")
	# CHANGED CONTRACT (passive formation): the wider outer ring, 0.9 m
	# outside the 2.2 m shield ring; rank I keeps its +0.3 m step.
	check(Rules.radius(0) == 3.1 and Rules.radius(1) == 3.4 and Rules.radius(2) == 3.4 and Rules.radius(3) == 3.4,
		"orbit 3.1 m, then 3.4 m from rank I")
	check(not Rules.has_pulse(0) and not Rules.has_pulse(2) and Rules.has_pulse(3), "the pulse exists at rank III only")
	check(Rules.clamp_rank(-4) == 0 and Rules.clamp_rank(9) == 3 and Rules.MAX_RANK == 3, "ranks clamp to 0..3")
	check(Rules.damage(99) == Rules.damage(3) and Rules.blade_count(-1) == 2, "out-of-range ranks never invent values")
	check(Rules.REVOLUTION_SECONDS == 2.4 and is_equal_approx(Rules.angular_speed(), TAU / 2.4), "one revolution per 2.4 s")
	check(Rules.HIT_COOLDOWN == 0.6, "the shared lockout is 0.6 s")
	check(Rules.KNOCKBACK == 1.5 and Rules.PULSE_KNOCKBACK == 4.0, "knockback 1.5, pulse knockback 4")
	check(Rules.PULSE_HITS == 12 and Rules.PULSE_COOLDOWN == 4.0 and Rules.PULSE_TARGETS == 8,
		"pulse after 12 confirmed hits, at most every 4 s, at most 8 targets")
	check(Rules.HIT_BUDGET == 16 and Rules.CANDIDATE_BUDGET == 64 and is_equal_approx(Rules.MAX_STEP, 0.05),
		"budgets: 16 hits / 64 candidates per step, at most 1/20 s of motion per step")
	for count in [2, 3]:
		var angles: Array[float] = []
		for index in range(count):
			angles.append(Rules.blade_angle(0.3, index, count))
		var even := true
		for index in range(count):
			var gap := wrapf(angles[(index + 1) % count] - angles[index], 0.0, TAU)
			even = even and is_equal_approx(gap, TAU / float(count))
		check(even, "%d blades are evenly spaced on one shared orbit" % count)
		var offset := Rules.blade_offset(1.1, 1, count, 3.4)
		check(is_equal_approx(Vector2(offset.x, offset.z).length(), 3.4) and offset.y == 0.0,
			"%d blades: each sits exactly on the 3.4 m orbit" % count)
	check(Rules.blade_angle(TAU * 3.0 + 0.5, 0, 2) >= 0.0 and Rules.blade_angle(TAU * 3.0 + 0.5, 0, 2) < TAU,
		"blade angles wrap into one revolution")
	# Fair target order.
	var never := {"last": -1.0e9, "distance": 1.0, "key": 50}
	var old := {"last": 1.0, "distance": 0.1, "key": 10}
	var recent := {"last": 2.0, "distance": 0.0, "key": 5}
	check(Rules.fair_before(never, old) and Rules.fair_before(old, recent), "the oldest last cut comes first (never = oldest)")
	var near_one := {"last": 1.0, "distance": 0.2, "key": 99}
	var far_one := {"last": 1.0, "distance": 0.6, "key": 1}
	check(Rules.fair_before(near_one, far_one) and not Rules.fair_before(far_one, near_one), "then the nearer contact")
	var tie_a := {"last": 1.0, "distance": 0.2, "key": 3}
	var tie_b := {"last": 1.0, "distance": 0.2, "key": 4}
	check(Rules.fair_before(tie_a, tie_b) and not Rules.fair_before(tie_b, tie_a), "then the smaller id (deterministic)")
	var crowd: Array = []
	for index in range(40):
		crowd.append({"last": float(index % 5), "distance": float(index % 7) * 0.1, "key": 1000 - index})
	crowd.sort_custom(Rules.fair_before)
	var ordered := true
	for index in range(crowd.size() - 1):
		ordered = ordered and not Rules.fair_before(crowd[index + 1], crowd[index])
	check(ordered, "sorting a crowd with fair_before is a consistent total order")
	var effect := Rules.rank_effect(2)
	check(int(effect.blades) == 3 and float(effect.radius) == 3.4 and float(effect.damage) == 100.0 / 3.0
		and float(effect.cooldown) == 0.6 and not bool(effect.pulse), "rank_effect(2) states the exact numbers")
	check(bool(Rules.rank_effect(3).pulse) and int(Rules.rank_effect(3).pulse_targets) == 8, "rank_effect(3) has the pulse")
	check(Rules.BLADE_RADIUS > 0.0 and Rules.BLADE_RADIUS < Rules.BASE_RADIUS, "the blade's hit size is smaller than the orbit")
	check(Rules.HIT_SFX_COOLDOWN >= 0.2, "one restrained hit cue behind a shared cooldown")
	check(Rules.ID == PassiveCatalog.WARDEN_BLADES and Rules.CARD_ID == CARD, "stable ids")
	# Candidate paging (no permanent starvation; bounded exclusion).
	check(Rules.CANDIDATE_PAGES == 5 and Rules.MAX_EXCLUDED == 256
		and Rules.CANDIDATE_BUDGET * Rules.CANDIDATE_PAGES >= 300, "one paging cycle covers 320 bodies (>= every supported crowd)")
	check(not Rules.continue_paging(63, 0) and not Rules.continue_paging(0, 128), "a query that is not full ends the cycle")
	check(Rules.continue_paging(64, 0) and Rules.continue_paging(64, 192), "a full query pages on while the exclusion fits")
	check(not Rules.continue_paging(64, 256), "the exclusion never grows past MAX_EXCLUDED (the cycle restarts)")
	var pages := 0
	var excluded := 0
	while Rules.continue_paging(Rules.CANDIDATE_BUDGET, excluded):
		excluded += Rules.CANDIDATE_BUDGET
		pages += 1
	check(pages == Rules.CANDIDATE_PAGES - 1 and excluded == Rules.MAX_EXCLUDED,
		"a permanently full reach visits exactly %d pages before restarting" % Rules.CANDIDATE_PAGES)


# ------------------------------------------------------------------- pool --

func _test_pool() -> void:
	var card := UpgradeCatalog.passive_card(Rules.ID)
	check(card != null and card.id == CARD and card.max_rank == 3 and card.passive_id == Rules.ID and card.is_passive_card(),
		"one passive card, max rank 3")
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		var ids: Array[StringName] = []
		for upgrade in UpgradeCatalog.for_character(definition.id):
			ids.append(upgrade.id)
		check(not ids.has(CARD), "%s: the card is not in the base pool" % definition.id)
		var plain := _state(index)
		check(plain.check_rank_up(CARD) == UpgradeState.REASON_NOT_IN_POOL and not plain.get_eligible_ids().has(CARD),
			"%s: without the passive the card is never offered" % definition.id)
	var state := _state(1)
	var pool_size := state.pool.size()
	check(state.bind_passives([Rules.ID, Rules.ID, &"unknown_passive", 4]) and state.pool.size() == pool_size + 1,
		"binding adds the card once (duplicates / junk ignored)")
	check(not state.bind_passives([Rules.ID]) and state.pool.size() == pool_size + 1, "a second bind is refused")
	check(state.has_passive(Rules.ID) and state.passive_rank(Rules.ID) == 0, "equipped: base form (rank 0)")
	check(state.get_selected_count() == 0, "equipping takes NO build slot")
	check(state.get_eligible_ids().has(CARD), "the card is offered for the equipped passive")
	var before_damage := state.get_stats().damage
	check(state.apply(CARD) and state.passive_rank(Rules.ID) == 1 and state.get_selected_count() == 1,
		"the first rank takes one of the five slots")
	check(is_equal_approx(state.get_stats().damage, before_damage), "a passive rank never changes weapon stats")
	check(state.apply(CARD) and state.apply(CARD) and state.passive_rank(Rules.ID) == 3, "ranks II and III")
	check(not state.apply(CARD) and state.check_rank_up(CARD) == UpgradeState.REASON_MAXED and state.get_selected_count() == 1,
		"rank IV is refused (max rank); still one slot")
	check(state.is_skill_exhausted(CARD), "a maxed card counts as exhausted (normal replacement rules)")
	# A full build keeps the base form and never offers the card.
	var full := _state(0)
	full.bind_passives([Rules.ID])
	var guard := 0
	while full.get_selected_count() < UpgradeState.MAX_SELECTED_SKILLS and guard < 40:
		guard += 1
		var picked := false
		for id in full.get_eligible_ids():
			if id != CARD and full.get_rank(id) == 0 and full.apply(id):
				picked = true
				break
		if not picked:
			break
	check(full.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS, "five other skills fill the build")
	check(full.check_rank_up(CARD) == UpgradeState.REASON_BUILD_FULL and not full.get_eligible_ids().has(CARD),
		"a full build never offers the unchosen passive card")
	check(full.has_passive(Rules.ID) and full.passive_rank(Rules.ID) == 0, "the base form stays (rank 0)")


# ----------------------------------------------------------- presentation --

func _test_presentation() -> void:
	var state := _state(2)
	state.bind_passives([Rules.ID])
	var first := UpgradePresentation.describe(state, CARD)
	var keys: Array = []
	for row: Dictionary in first.get("rows", []):
		keys.append(row.key)
	check(keys.has(&"warden_radius") and keys.has(&"warden_parity") and not keys.has(&"warden_damage"),
		"rank I: the wider orbit and the parity line")
	var radius_row: Dictionary = first.rows[keys.find(&"warden_radius")]
	check(is_equal_approx(float(radius_row.before), 3.1) and is_equal_approx(float(radius_row.after), 3.4),
		"rank I row: 3.1 -> 3.4 m")
	check(String(radius_row.text) == "Wider orbit: 3.1 m -> 3.4 m", "rank I text (EN)")
	state.apply(CARD)
	var second := UpgradePresentation.describe(state, CARD)
	var second_keys: Array = []
	for row: Dictionary in second.rows:
		second_keys.append(row.key)
	var damage_row: Dictionary = second.rows[second_keys.find(&"warden_damage")]
	# x100 enemy-health unit: 0.5 -> 1/3 is 50 -> 100/3 (shown "50 -> 33.33").
	check(is_equal_approx(float(damage_row.before), 50.0) and is_equal_approx(float(damage_row.after), 100.0 / 3.0),
		"rank II row: 50 -> 100/3 damage per hit")
	check(String(damage_row.text) == "Damage per blade hit: 50 -> 33.33", "rank II text names 50 -> 33.33 (never 10 / 6.67)")
	check(second_keys.has(&"warden_blades") and second_keys.has(&"warden_lockout"), "rank II: 3 blades, the unchanged lockout")
	state.apply(CARD)
	var third := UpgradePresentation.describe(state, CARD)
	var third_keys: Array = []
	for row: Dictionary in third.rows:
		third_keys.append(row.key)
	check(third_keys.has(&"warden_pulse") and third_keys.has(&"warden_pulse_limit"), "rank III: the pulse and its limit")
	check(String(third.rows[third_keys.find(&"warden_pulse")].text).contains("12")
		and String(third.rows[third_keys.find(&"warden_pulse")].text).contains("8"), "the pulse text names 12 hits and 8 targets")
	state.apply(CARD)
	check(String(UpgradePresentation.describe(state, CARD).rank) == "MAX", "a maxed card says MAX")
	# The catalog and the card store neutral keys: each is an en.po key that
	# DE / PL carry in the same context with the English placeholders. Each
	# English row message is the en.po msgstr of such a key (labels show the
	# English).
	var catalogs := _po_catalogs()
	var source_keys := PassiveCatalog.source_messages()
	source_keys.append_array(PackedStringArray([UpgradeCatalog.passive_card(Rules.ID).display_name,
		UpgradeCatalog.passive_card(Rules.ID).description]))
	for key in source_keys:
		var present := true
		for language: String in catalogs:
			present = present and _po_key(catalogs, language, key)
		check(present, "EN/DE/PL have \"%s\"" % LocText.source(key).left(40))
	for message: String in ["Wider orbit: {before} m -> {after} m", "Blades: {before} -> {after}",
			"Damage per blade hit: {before} -> {after}", "Each enemy is still cut at most once every {seconds} by all blades",
			"Warding pulse: after {hits} blade hits, push up to {targets} enemies out of the orbit (no damage)",
			"At most once every {seconds}; no stored pulses",
			"Same for every character: weapon, crit and bleed bonuses do not apply"]:
		var present := true
		for language: String in catalogs:
			present = present and _po_has(catalogs, language, message)
		check(present, "EN/DE/PL have \"%s\"" % message.left(40))


# ------------------------------------------------------------ attribution --

func _test_attribution() -> void:
	var kind := DamageSource.PASSIVE
	check(DamageSource.is_player_attributed(kind), "passive damage is player damage (kills reward the played character)")
	check(DamageSource.is_secondary(kind) and DamageSource.is_passive(kind), "secondary and passive")
	check(not DamageSource.counts_for_soul_harvest(kind), "no Soul Harvest")
	check(not DamageSource.may_spread_bleed(kind), "no bleed spread")
	check(not DamageSource.may_detonate_mark(kind), "no Powder Mark detonation")
	check(not DamageSource.is_ultimate(kind), "never an Ultimate kind")
	check(not DamageSource.is_bleed(kind) and not DamageSource.is_periodic(kind), "not bleed, not a periodic tick")
	check(DamageSource.is_quiet_hit(kind) and not DamageSource.is_quiet_field(kind),
		"keeps the hit flash, no per-target hit sound")
	for other in [DamageSource.PROJECTILE, DamageSource.MELEE, DamageSource.ULTIMATE, DamageSource.NONE]:
		check(not DamageSource.is_quiet_hit(other), "kind %d keeps its own feedback" % other)


# ------------------------------------------------------------------ pools --

func _test_pools() -> void:
	var view: Node3D = WardenView.new()
	root.add_child(view)
	await process_frame
	check(int(view.blades.size()) == WardenView.MAX_BLADES and int(view.flashes.size()) == WardenView.MAX_FLASHES
		and view.ring != null, "the view creates 3 blades, 6 sparks and 1 ring once")
	var children := view.get_child_count()
	for index in range(50):
		view.call("flash", Vector3(float(index), 0.0, 0.0))
	check(view.get_child_count() == children and int(view.flashes_shown) == 50, "50 cuts reuse the 6 sparks (round robin)")
	var positions: Array[Vector3] = [Vector3.ZERO, Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD]
	view.call("show_blades", positions, PackedFloat32Array([0.0, 1.0, 2.0, 3.0]))
	check(int(view.shown_blades) == 3 and view.get_child_count() == children, "never more than 3 blades are shown")
	view.call("pulse", Vector3.ZERO, 1.7)
	view.call("advance", 1.0)
	check(not view.ring.visible and view.call("visible_nodes").size() == 3, "sparks and the ring fade; the blades stay")
	view.call("clear")
	check((view.call("visible_nodes") as Array).is_empty(), "clear() hides everything")
	var pair: Array[Vector3] = [Vector3.ZERO, Vector3.RIGHT]
	view.call("show_blades", pair, PackedFloat32Array([0.0, PI]))
	check(int(view.shown_blades) == 2 and (view.call("visible_nodes") as Array).size() == 2
		and view.get_child_count() == children, "two blades reuse the pool; the third stays hidden")
	# World size stays at 0.8 x 0.4 m with half the old texel count per axis.
	var art: Image = WardenView.blade_image()
	var contour := 0
	var core := 0
	for y in range(art.get_height()):
		for x in range(art.get_width()):
			var pixel := art.get_pixel(x, y)
			if pixel.a > 0.0 and pixel.get_luminance() < 0.12:
				contour += 1
			elif pixel.a > 0.0 and absf(pixel.r - WardenView.PALE.r) < 0.01 and absf(pixel.g - WardenView.PALE.g) < 0.01 \
					and absf(pixel.b - WardenView.PALE.b) < 0.01:
				core += 1
	check(art.get_size() == Vector2i(16, 8) and contour >= 12 and core >= 10,
		"the 16 x 8 blade has a dark contour (%d px) and pale core (%d px)" % [contour, core])
	# The drawn sprite adds a short stepped trail BEHIND the unchanged blade;
	# the sprite offset keeps the blade itself centred on the hit position.
	var trailed: Image = WardenView.trailed_blade_image()
	var same_blade := trailed.get_width() == 16 + WardenView.TRAIL_PIXELS and trailed.get_height() == 8
	for y in range(art.get_height()):
		for x in range(art.get_width()):
			same_blade = same_blade and trailed.get_pixel(x + WardenView.TRAIL_PIXELS, y).is_equal_approx(art.get_pixel(x, y))
	var trail_alphas: Array[float] = []
	for x in range(WardenView.TRAIL_PIXELS):
		trail_alphas.append(trailed.get_pixel(x, 3).a)
	check(same_blade and trail_alphas[0] == 0.0 and trail_alphas[3] == 0.0 and trail_alphas[7] == 0.0
		and trail_alphas[1] > 0.0 and trail_alphas[5] > trail_alphas[1] and trail_alphas[5] < 0.6,
		"a faint two-step trail (gaps between the steps, brighter near the blade) behind the unchanged blade art")
	var blade_view: Node3D = WardenView.new()
	root.add_child(blade_view)
	await process_frame
	check(is_equal_approx((blade_view.blades[0] as Sprite3D).offset.x, -float(WardenView.TRAIL_PIXELS) * 0.5)
		and is_equal_approx((blade_view.blades[0] as Sprite3D).pixel_size * art.get_width(), 0.8)
		and (blade_view.blades[0] as Sprite3D).texture.get_width() == 16 + WardenView.TRAIL_PIXELS,
		"the blade sprite's offset centres the blade (not the trail) on its position")
	blade_view.queue_free()
	view.queue_free()
	var controller: Node = PassiveController.new()
	root.add_child(controller)
	var actor := Node3D.new()
	root.add_child(actor)
	check(bool(controller.call("setup", null, actor, [Rules.ID, Rules.ID, &"junk"], Callable())),
		"the controller composes from the frozen list")
	check((controller.equipped as Array) == [Rules.ID] and controller.warden != null and controller.get_child_count() == 1,
		"ONE effect and ONE view, never two")
	check(not bool(controller.call("setup", null, actor, [Rules.ID], Callable())) and int(controller.setups_refused) == 1
		and controller.get_child_count() == 1, "a second setup is refused (no duplicate blades on restore)")
	var empty: Node = PassiveController.new()
	root.add_child(empty)
	empty.call("setup", null, actor, [], Callable())
	check(empty.warden == null and empty.get_child_count() == 0 and (empty.call("hud_state") as Dictionary).is_empty(),
		"no passive equipped: no effect, no view")
	controller.call("cancel_for_result")
	check(bool(controller.closed) and (controller.call("owned_visuals") as Array).is_empty(), "a result closes and hides")
	controller.call("advance", 0.05)
	check(int(controller.warden.steps) == 0, "a closed controller never steps")
	for node: Node in [controller, empty, actor]:
		node.queue_free()
	await process_frame
