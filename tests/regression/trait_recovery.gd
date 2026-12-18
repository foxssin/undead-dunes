extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT RECOVERY (docs/ARCHITECTURE.md "Passives", Traits; docs/PASSIVES.md
# "Recovery traits"): the three cardless recovery traits Vampirism, Second
# Wind and Soul Collector, from their catalog data to the REAL shipped Arena.
# Every expectation is an independent literal (tests/fixtures/
# passive_contract.gd, the shipped run rules 20 / 10 / 0.5 XP and 2 s hit
# immunity, and the constants below), never production output. Headless.
#
#   catalog    exact ids appended after the combat traits (15 entries, still
#              six cards), achievement origins, Defensive / Utility filters
#              (15 / 9 / 4 / 2, Utility Momentum then Soul Collector),
#              distinct 12 x 12 icons, exact values and EN texts, DE / PL
#              rows, .po entries, validate()
#   rules      effect sanitizing (boundaries, malformed data), validate()
#              reports, order-independent composition (sum of charges,
#              largest share, summed heals), the kill counter at 19 / 20 /
#              21 / 40 kills, two rules on one kill, HUD entry kinds
#   xp         the real RunState.add_xp: repeated 1-XP grants (carry), a
#              level crossed by the carried rest, an eleven-grant sequence
#              without rounding loss, the per-grant clamp, exactly one bonus
#              level, late grants after a loss, binding once; the lethal
#              rescue at the exact zero boundary and a hair above it
#   ownership  retroactive achievement grants, decoded save, permanence,
#              nothing auto-equipped, every character, the frozen build, the
#              character stat preview unchanged
#   vampirism  a real run: 19 / 20 player kills (weapon, melee, bleed,
#              Ultimate, passive), hazard / debug (NONE) kills, a replayed
#              notice, the assist and causal enemy-field branches never
#              count; capped heal, no banking at full health; identical RNG
#              streams and level-up offer against the unequipped run; HUD
#              EN / DE
#   secondwind real runs through the production judge: every character
#              rescued at exactly 30 %, toast / flash / HUD, the normal 2 s
#              immunity in exact whole ticks, a second lethal hit, a carried
#              Cure used, two simultaneous lethal infecting hits, a fatal
#              infection penalty stays an infection loss, the countdown's
#              own expiry, travel never refills, the unequipped control
#   soul       real Mutation Shards collected through the drain (ledger
#              unchanged, +20 % with the carry), HUD XP line, a bonus level,
#              the result's level; the unequipped control
#   lifecycle  all three in the three slots (both loadout orders), HUD,
#              no card, no build slot, no visual, never offered, pause,
#              travel, Restart builds everything fresh
#
# Summary: "TRAIT RECOVERY checks=N failures=M sections=K/8"; exit 1 on any
# failure or an incomplete section. All four persistence leases; in-memory
# profile stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/trait_recovery.gd
#
# Scripts that name autoloads (Player, RunState, the effect texts, the dialog
# helpers, CombatController, the hostile-source fixture) are reached through
# the running scene or loaded at RUNTIME after startup; this script preloads
# only pure scripts and annotates nothing that names one.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")
const TraitRuntime := preload("res://scripts/progression/passives/passive_trait_runtime.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const RUN_STATE_SCRIPT := "res://scripts/run/run_state.gd"
const EXPLICIT_SOURCE := "res://tests/fixtures/explicit_attack_source.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 28, "rules": 30, "xp": 22, "ownership": 11, "vampirism": 22, "secondwind": 40,
	"soul": 16, "lifecycle": 18}
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CHARACTER_IDS: Array[StringName] = [GUN, REAPER, SCATTER]
const VAMPIRISM := &"vampirism"
const SECOND_WIND := &"second_wind"
const SOUL := &"soul_collector"
const RECOVERY: Array[StringName] = [VAMPIRISM, SECOND_WIND, SOUL]
const MIRROR_BREAKER := &"thirsting_saint_defeated"
const GRAVE_SURVIVOR := &"survival15_victory"
const SOMEONE_WAS_HERE := &"forgotten_shelter_found"
const ALL_THREE := [MIRROR_BREAKER, GRAVE_SURVIVOR, SOMEONE_WAS_HERE]
const SLOTS := &"shared.passive_slots"
const RUN_XP := &"run_xp"
# Independent expected numbers: character maxima (no Vitality bought), the
# shipped run rules (standard_run_rules.tres) and the trait values.
const BASE_HP := {GUN: 100.0, REAPER: 110.0, SCATTER: 120.0}
const RESCUED_HP := {GUN: 30.0, REAPER: 33.0, SCATTER: 36.0}
const HIT_IMMUNITY := 2.0
const INFECTION_SECONDS := 30.0
const XP_FIRST := 20
const XP_STEP := 10
const XP_QUADRATIC := 0.5
const XP_BONUS_PERCENT := 20
const MAX_XP_PER_GRANT := 10000
# DamageSource kinds (numeric contract of combat_targeting_core.gd).
const KIND_NONE := 0
const KIND_PROJECTILE := 1
const KIND_MELEE := 2
const KIND_PRIMARY_BLEED := 3
const KIND_ULTIMATE := 9
const KIND_PASSIVE := 12
const LETHAL := 1.0e7
const STRIKE := 500.0
# The XP sequence: five single XP, then mixed grants (base total 10279).
const XP_SEQUENCE := [1, 1, 1, 1, 1, 13, 7, 3, 250, 2, 9999]
const XP_SEQUENCE_BASE := 10279
const XP_SEQUENCE_SHARE := 2055
const XP_SEQUENCE_CARRY := 8000
const FIRST_FIVE_GRANTS := [1, 1, 1, 1, 2]
const NOTE_EN := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
const VAMP_ROW_EN := "Every 20 kills by you or your own passives restore 3 health (never above the maximum; nothing is stored at full health)"
const WIND_ROW_EN := "Once per run, a hit that would empty your health leaves you at exactly 30% of your maximum health instead. Travel never restores it; the normal hit immunity applies and the infection is unchanged."
const SOUL_ROW_EN := "+20% experience for your run level only (no Skill Points, Coins or mutation effects)"
const ROWS_DE := ["Alle 20 Tötungen durch dich oder deine eigenen Passiven stellen 3 Gesundheit wieder her (nie über das Maximum; bei voller Gesundheit wird nichts angespart)",
	"Einmal pro Lauf lässt dich ein Treffer, der deine Gesundheit leeren würde, stattdessen mit genau 30 % deiner maximalen Gesundheit zurück.",
	"+20 % Erfahrung nur für deine Laufstufe (keine Fertigkeitspunkte, Münzen oder Mutationseffekte)"]
const ROWS_PL := ["Co 20 zabójstw dokonanych przez ciebie lub twoje własne zdolności pasywne przywraca 3 zdrowia (nigdy ponad maksimum; przy pełnym zdrowiu nic się nie odkłada)",
	"Raz na rozgrywkę cios, który wyczerpałby twoje zdrowie, zostawia cię z dokładnie 30% maksymalnego zdrowia.",
	"+20% doświadczenia tylko na poziom w rozgrywce (bez punktów umiejętności, monet i efektów mutacji)"]
const NEW_MESSAGES := ["Vampirism", "Second Wind", "Soul Collector",
	"{value}% experience for your run level only (no Skill Points, Coins or mutation effects)",
	"Every {kills} kills by you or your own passives restore {heal} health (never above the maximum; nothing is stored at full health)",
	"Once per run, a hit that would empty your health leaves you at exactly {percent}% of your maximum health instead. Travel never restores it; the normal hit immunity applies and the infection is unchanged.",
	"{charges} times per run, a hit that would empty your health leaves you at exactly {percent}% of your maximum health instead. Travel never restores it; the normal hit immunity applies and the infection is unchanged.",
	"{name}: {count}/{kills} kills", "{name} (ready)", "{name} (used)", "{name}: +{percent}% XP",
	"Second Wind! You survived with {percent}% health."]
const TRANSLATED_NAMES := {"de": ["Vampirismus", "Zweiter Atem", "Seelensammler"],
	"pl": ["Wampiryzm", "Drugi oddech", "Kolekcjoner dusz"]}
const TOAST_EN := "Second Wind! You survived with 30% health."
const RNG_HOLDERS := ["coins", "medkits", "cures", "resonance"]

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
# Kills of the current arena (each at the next offset ring position).
var kill_index := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func require(value: bool, label: String) -> bool:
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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("xp")
	_test_xp()
	end_section()
	begin_section("ownership")
	await _test_ownership()
	end_section()
	begin_section("vampirism")
	await _test_vampirism()
	end_section()
	begin_section("secondwind")
	await _test_second_wind()
	end_section()
	begin_section("soul")
	await _test_soul()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("TRAIT RECOVERY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func near(a: float, b: float, tolerance: float = 1e-9) -> bool:
	return absf(a - b) <= tolerance


# ---------------------------------------------------- message key helpers --
# Stored text is a stable neutral KEY; localization/en.po msgstr is the
# authoritative English. Every check keeps its own independent English literal.

func _en(text: Variant, context: String = "") -> String:
	# English source of a genuine key; "" for anything else, so a legacy
	# English literal (an in-memory alias) never passes as a stored key.
	var key := String(text)
	return LocText.source(key, context) if LocText.is_key(key, context) else ""


func _en_list(texts: Variant) -> PackedStringArray:
	# The English source of every stored key, in order ("" marks a non-key).
	var result := PackedStringArray()
	if texts is Array or texts is PackedStringArray:
		for text: Variant in texts:
			result.append(_en(text))
	return result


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func ticks_per_second() -> int:
	return maxi(1, Engine.physics_ticks_per_second)


func requirement(level: int) -> int:
	# The shipped XP requirement of `level` -> level + 1 (independent model).
	var n := level - 1
	return XP_FIRST + XP_STEP * n + floori(XP_QUADRATIC * float(n) * float(n))


func model_level(total: int) -> Array[int]:
	# [level, xp] reached from level 1 with `total` XP (independent model).
	var level := 1
	var rest := total
	while rest >= requirement(level):
		rest -= requirement(level)
		level += 1
	var result: Array[int] = [level, rest]
	return result


func fresh_state() -> RefCounted:
	# A real RunState with the default run rules (loaded at runtime).
	return (load(RUN_STATE_SCRIPT) as GDScript).new()


func fresh_profile(achievements: Array, equips: Dictionary = {}, slots: int = 1) -> bool:
	# A fresh in-memory profile: Skill Points, the given EARNED achievements,
	# optionally Shared Passive Slots II / III (paid by the Gunslinger) and
	# equips {character_id: [passive ids in slot order]} through the service.
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	for achievement: Variant in achievements:
		gp.get_profile().grant_achievement(StringName(achievement))
	var ok := true
	for index in range(slots - 1):
		ok = ok and bool(gp.purchase_shared_node(GUN, SLOTS).get("ok", false))
	for character_id: Variant in equips:
		var list: Array = equips[character_id]
		for slot in range(list.size()):
			ok = ok and bool(gp.equip_passive(StringName(character_id), slot, StringName(list[slot])).get("ok", false))
	return ok


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(6)
	if arena.get("run_state") == null or arena.get("player") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	root.gui_release_focus()
	kill_index = 0
	await physics(2)
	return arena


func runtime_of(arena: Node) -> RefCounted:
	return (arena.get("player") as Node).get("trait_runtime")


func state_of(arena: Node) -> RefCounted:
	return arena.get("run_state")


func hud_text(arena: Node) -> String:
	arena.call("refresh_hud")
	return String((arena.hud.character_label as Label).text)


func spawn_victim(arena: Node) -> Node3D:
	# A fresh standing Walker without XP (so no shard) on a ring 4.5 m from the
	# player: away from every pickup radius, never touching the player.
	var player: Node3D = arena.get("player")
	var angle := TAU * float(kill_index % 16) / 16.0
	kill_index += 1
	var at := player.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 4.5
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"xp_reward": 0}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func kill_one(arena: Node, kind: int) -> Node3D:
	# ONE real genuine kill through the Arena's kill pipeline: a fresh victim
	# killed by a real hit of `kind` (KIND_NONE: a plain take_hit, the hazard /
	# debug path).
	var enemy := spawn_victim(arena)
	if enemy == null:
		return null
	if kind == KIND_NONE:
		enemy.call("take_hit", LETHAL)
	else:
		enemy.call("take_attributed_hit", LETHAL, kind)
	return enemy


func kill_many(arena: Node, kind: int, count: int) -> int:
	var dead := 0
	for index in range(count):
		var enemy := kill_one(arena, kind)
		if enemy != null and bool(enemy.get("is_dead")):
			dead += 1
	return dead


func rng_states(arena: Node) -> Dictionary:
	# The run's independent reward RNG streams (Coins, medkits, Cures, glands).
	var result := {}
	for holder: String in RNG_HOLDERS:
		var node: Variant = arena.get(holder)
		if node is Object:
			var rng: Variant = (node as Object).get("rng")
			if rng is RandomNumberGenerator:
				result[holder] = (rng as RandomNumberGenerator).state
	return result


func hostile(arena: Node, hp_damage: float, infects: bool) -> Node3D:
	# An explicit hostile source with a frozen profile, judged by the
	# production CombatController (tests/fixtures/explicit_attack_source.gd).
	var source: Node3D = (load(EXPLICIT_SOURCE) as GDScript).new()
	source.name = "RecoveryStrike"
	source.call(&"configure_profile", hp_damage, infects, &"recovery_test_strike")
	arena.add_child(source)
	source.global_position = (arena.get("player") as Node3D).global_position + Vector3(1.0, 0.0, 0.0)
	return source


func judge(arena: Node, source: Node3D) -> bool:
	# THE production player judge; true for an ACCEPTED hit.
	return bool(arena.combat.call("_try_contact_hit", source))


func step_frames(arena: Node, count: int) -> void:
	# `count` exact whole run frames of 1 / ticks_per_second() seconds through
	# the Arena's own frame (synchronous: no engine frame runs in between).
	var step := 1.0 / float(ticks_per_second())
	for index in range(count):
		arena.call("advance_frame", step)


func result_cause(arena: Node) -> StringName:
	var details: Dictionary = arena.call("get_result_details")
	return StringName(details.get("cause", &""))


func heal_color(arena: Node) -> Color:
	return (arena.hud.get_script() as Script).get_script_constant_map().get("HEAL_FLASH_COLOR", Color.BLACK)


func same_rgb(a: Color, b: Color) -> bool:
	return near(a.r, b.r, 1e-6) and near(a.g, b.g, 1e-6) and near(a.b, b.b, 1e-6)


func travel(arena: Node) -> bool:
	arena.travel.debug_enabled = true
	if not bool(arena.travel.debug_travel_now(true)):
		return false
	var left := false
	for index in range(240):
		if not arena.flow.is_playing():
			left = true
		elif left:
			break
		await process_frame
	return left and arena.flow.is_playing()


func _trait_entry(id: StringName, extra: Dictionary) -> Dictionary:
	# A synthetic achievement-origin trait for the pure rules.
	var data := {"id": id, "origin": PassiveCatalog.achievement_origin(MIRROR_BREAKER), "name": "T", "description": "D",
		"icon": id, "category": &"defensive"}
	data.merge(extra)
	return data


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	# CHANGED CONTRACT (fortune traits): three more entries follow the recovery
	# traits, which stay entries 13-15 (traits 7-9) in this exact order.
	check(RECOVERY == Contract.RECOVERY_TRAITS and PassiveCatalog.ids().slice(12, 15) == RECOVERY
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_RECOVERY_TRAITS)
		and Contract.PASSIVES_BEFORE_FORTUNE_TRAITS.slice(12) == RECOVERY
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_FORTUNE_TRAITS)
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids().size() == 21
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES and PassiveCatalog.trait_ids().slice(6, 9) == RECOVERY
		and PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES,
		# CHANGED CONTRACT (survival traits): 21 entries / 15 traits; the
		# recovery traits keep entries 13-15.
		"Vampirism, Second Wind, Soul Collector after the twelve earlier entries (entries 13-15 of 21, traits 7-9 of 15)")
	var cards: Array[StringName] = []
	for definition: Variant in UpgradeCatalog.passive_cards():
		cards.append(StringName((definition as Object).get("passive_id")))
	check(cards == Contract.AUTOMATIC_PASSIVES and cards.size() == 6, "still exactly six passive cards (the recovery traits add none)")
	var achievements := {VAMPIRISM: MIRROR_BREAKER, SECOND_WIND: GRAVE_SURVIVOR, SOUL: SOMEONE_WAS_HERE}
	var categories := {VAMPIRISM: &"defensive", SECOND_WIND: &"defensive", SOUL: &"utility"}
	var names := {VAMPIRISM: "Vampirism", SECOND_WIND: "Second Wind", SOUL: "Soul Collector"}
	# The catalog stores neutral keys: the exact stable name keys, English via en.po.
	var name_keys := {VAMPIRISM: "king.vampirism", SECOND_WIND: "king.second_wind", SOUL: "king.soul_collector"}
	for trait_id in RECOVERY:
		check(PassiveCatalog.is_trait(trait_id) and PassiveCatalog.kind(trait_id) == &"trait"
			and PassiveCatalog.upgrade_id(trait_id) == &"" and UpgradeCatalog.passive_card(trait_id) == null
			and UpgradeCatalog.get_definition(trait_id) == null, "%s: cardless trait (no upgrade id, no card)" % trait_id)
		check(PassiveCatalog.origin(trait_id) == PassiveCatalog.achievement_origin(achievements[trait_id])
			and PassiveCatalog.origin_node(trait_id) == &"" and PassiveCatalog.origin_character(trait_id) == &""
			and achievements[trait_id] == Contract.TRAIT_ACHIEVEMENTS[trait_id],
			"%s: achievement origin %s, no node, no character" % [trait_id, achievements[trait_id]])
		check(PassiveCatalog.category(trait_id) == categories[trait_id] and categories[trait_id] == Contract.TRAIT_CATEGORIES[trait_id]
			and PassiveCatalog.icon_id(trait_id) == trait_id and PassiveCatalog.display_name(trait_id) == name_keys[trait_id]
			and _en(PassiveCatalog.display_name(trait_id)) == names[trait_id]
			and names[trait_id] == Contract.TRAIT_NAMES[trait_id] and _en(PassiveCatalog.description(trait_id)).contains("every character"),
			"%s: %s, own icon, name, description" % [trait_id, categories[trait_id]])
	var vamp := TraitSet.sanitize_effect(PassiveCatalog.entry(VAMPIRISM).get("effect", {}))
	check(StringName(vamp.get("kind", &"")) == &"kill_heal" and int(vamp.get("kills", 0)) == Contract.VAMPIRISM_KILLS
		and int(vamp.get("kills", 0)) == 20 and float(vamp.get("heal", 0.0)) == Contract.VAMPIRISM_HEAL
		and float(vamp.get("heal", 0.0)) == 3.0 and not PassiveCatalog.entry(VAMPIRISM).has("modifiers")
		and not PassiveCatalog.entry(VAMPIRISM).has("condition"), "Vampirism: exactly every 20 kills restore 3 HP, nothing else")
	var wind := TraitSet.sanitize_effect(PassiveCatalog.entry(SECOND_WIND).get("effect", {}))
	check(StringName(wind.get("kind", &"")) == &"lethal_rescue" and float(wind.get("health", 0.0)) == Contract.SECOND_WIND_HEALTH
		and near(float(wind.get("health", 0.0)), 0.30) and int(wind.get("charges", 0)) == Contract.SECOND_WIND_CHARGES
		and int(wind.get("charges", 0)) == 1 and not PassiveCatalog.entry(SECOND_WIND).has("modifiers"),
		"Second Wind: exactly one rescue per run at 30 % of the maximum, nothing else")
	var soul := TraitSet.sanitize_modifiers(PassiveCatalog.entry(SOUL).get("modifiers", {}))
	check(soul.size() == 1 and float(soul.get(RUN_XP, 0.0)) == Contract.SOUL_COLLECTOR_XP and near(float(soul.get(RUN_XP, 0.0)), 0.20)
		and not PassiveCatalog.entry(SOUL).has("effect") and not PassiveCatalog.entry(SOUL).has("condition"),
		"Soul Collector: exactly +20 % run-level XP, nothing else")
	check(PassiveTraits.validate(PassiveCatalog.PASSIVES).is_empty(), "the live catalog validates")
	var icon_script: Script = load(ICON_SCRIPT)
	var maps: Dictionary = icon_script.get_script_constant_map().get("MAPS", {})
	for trait_id in RECOVERY:
		var rows: Array = maps.get(trait_id, [])
		var square := rows.size() == 12
		for row: Variant in rows:
			square = square and String(row).length() == 12
		var distinct := true
		for other: Variant in maps:
			if StringName(other) != trait_id:
				distinct = distinct and maps[other] != rows
		check(square and distinct and icon_script.call("texture", trait_id) != icon_script.call("texture", &"node"),
			"%s: its own distinct 12 x 12 pixel icon" % trait_id)
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var Modal: Script = load(MODAL_SCRIPT)
	check(String(Effect.call("base_text", VAMPIRISM)) == NOTE_EN + "\n" + VAMP_ROW_EN, "Vampirism: exact EN effect text")
	check(String(Effect.call("base_text", SECOND_WIND)) == NOTE_EN + "\n" + WIND_ROW_EN, "Second Wind: exact EN effect text")
	check(String(Effect.call("base_text", SOUL)) == NOTE_EN + "\n" + SOUL_ROW_EN, "Soul Collector: exact EN effect text (no weapon note)")
	check(String(Modal.call("card_name", SECOND_WIND)) == "Second Wind (trait)" and int(Effect.call("max_rank", VAMPIRISM)) == 0
		and int(Effect.call("max_rank", SECOND_WIND)) == 0 and int(Effect.call("max_rank", SOUL)) == 0,
		"the dialog marks the trait; no run ranks")
	gl.set_locale_now("de")
	check(String(Effect.call("base_text", VAMPIRISM)).contains(String(ROWS_DE[0]))
		and String(Effect.call("base_text", SECOND_WIND)).contains(String(ROWS_DE[1]))
		and String(Effect.call("base_text", SOUL)).contains(String(ROWS_DE[2])), "DE: exact translated rows")
	gl.set_locale_now("pl")
	check(String(Effect.call("base_text", VAMPIRISM)).contains(String(ROWS_PL[0]))
		and String(Effect.call("base_text", SECOND_WIND)).contains(String(ROWS_PL[1]))
		and String(Effect.call("base_text", SOUL)).contains(String(ROWS_PL[2])), "PL: exact translated rows")
	gl.set_locale_now("en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders;
	# the catalog's description keys too; the name keys carry the exact
	# DE / PL names.
	var catalogs := _po_catalogs()
	var name_key_list := ["king.vampirism", "king.second_wind", "king.soul_collector"]
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message: String in NEW_MESSAGES:
			present = present and _po_has(catalogs, language, message)
		for trait_id in RECOVERY:
			present = present and _po_key(catalogs, language, PassiveCatalog.description(trait_id))
		if TRANSLATED_NAMES.has(language):
			var translated: Array = TRANSLATED_NAMES[language]
			var language_catalog: Dictionary = catalogs.get(language, {})
			for index in range(3):
				present = present and String(language_catalog.get("\u0004" + String(name_key_list[index]), "")) == String(translated[index])
		check(present, "%s.po carries every new recovery message (names translated in DE / PL)" % language)
	# CHANGED CONTRACT (fortune traits): Defensive and Utility grew after these
	# entries (exact prefixes: the recovery step's result is unchanged);
	# Offensive is unchanged.
	check(Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), [&"scrap_guardians", &"iron_skin", VAMPIRISM, SECOND_WIND])
		and Contract.DEFENSIVE_BEFORE_FORTUNE_TRAITS == [&"scrap_guardians", &"iron_skin", VAMPIRISM, SECOND_WIND]
		and Contract.has_prefix(PassiveCatalog.in_category(&"utility"), [&"momentum", SOUL])
		and Contract.UTILITY_BEFORE_FORTUNE_TRAITS == [&"momentum", SOUL]
		and PassiveCatalog.in_category(&"defensive") == Contract.DEFENSIVE
		and PassiveCatalog.in_category(&"utility") == Contract.UTILITY
		and PassiveCatalog.in_category(&"offensive") == Contract.OFFENSIVE,
		"filters: Defensive starts Scrap, Iron Skin, Vampirism, Second Wind; Utility starts Momentum, Soul Collector; Offensive unchanged")
	var counted := {}
	for target: StringName in [&"", &"offensive", &"defensive", &"utility"]:
		counted[target] = PassiveCatalog.in_category(target).size()
	# CHANGED CONTRACT (survival traits): 21 / 11 / 6 / 4 now; the fortune
	# step's 18 / 9 / 5 / 4 stays an independent exact expectation.
	check(counted == Contract.FILTER_COUNTS and Contract.FILTER_COUNTS_BEFORE_FORTUNE_TRAITS == {&"": 15, &"offensive": 9,
			&"defensive": 4, &"utility": 2} and counted == {&"": 21, &"offensive": 11, &"defensive": 6, &"utility": 4}
			and Contract.FILTER_COUNTS_BEFORE_SURVIVAL_TRAITS == {&"": 18, &"offensive": 9, &"defensive": 5, &"utility": 4},
		"filter members 21 / 11 / 6 / 4 (15 / 9 / 4 / 2 before the fortune traits, 18 / 9 / 5 / 4 before the survival traits)")
	# Source messages are neutral keys; their English (en.po) is compared.
	check(_en_list(Effect.call("source_messages")).has(String(NEW_MESSAGES[3]))
		and _en_list(Effect.call("effect_source_messages")) == PackedStringArray([NEW_MESSAGES[4], NEW_MESSAGES[5], NEW_MESSAGES[6]])
		and _en_list(PassiveCatalog.source_messages()).has("Soul Collector"),
		"the run-XP channel, the three effect messages and the names are source messages")


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	# Effect sanitizing: valid forms and every malformed boundary.
	check(TraitSet.sanitize_effect({"kind": &"kill_heal", "kills": 20, "heal": 3.0}) == {"kind": &"kill_heal", "kills": 20, "heal": 3.0},
		"a kill_heal effect is kept exactly")
	check(TraitSet.sanitize_effect({&"kind": "lethal_rescue", &"health": 0.3, &"charges": 1.0})
		== {"kind": &"lethal_rescue", "health": 0.3, "charges": 1}, "StringName keys and a whole float count are accepted")
	check(TraitSet.sanitize_effect({"kind": &"lethal_rescue", "health": 1.0, "charges": 3}).get("charges", 0) == 3
		and TraitSet.sanitize_effect({"kind": &"kill_heal", "kills": 1, "heal": 100.0}).get("kills", 0) == 1,
		"the upper bounds (health 1.0, three charges, one kill, 100 HP) are valid")
	var malformed := [
		[{"kind": &"kill_heal", "kills": 0, "heal": 3.0}, "zero kills"],
		[{"kind": &"kill_heal", "kills": 1001, "heal": 3.0}, "more than 1000 kills"],
		[{"kind": &"kill_heal", "kills": 20.5, "heal": 3.0}, "a fractional kill count"],
		[{"kind": &"kill_heal", "kills": "20", "heal": 3.0}, "a text kill count"],
		[{"kind": &"kill_heal", "kills": 20, "heal": NAN}, "a NaN heal"],
		[{"kind": &"kill_heal", "kills": 20, "heal": 0.0}, "a zero heal"],
		[{"kind": &"kill_heal", "kills": 20, "heal": 100.5}, "a heal above 100"],
		[{"kind": &"lethal_rescue", "health": 0.0, "charges": 1}, "a zero health share"],
		[{"kind": &"lethal_rescue", "health": 1.01, "charges": 1}, "a health share above 1"],
		[{"kind": &"lethal_rescue", "health": 0.3, "charges": 0}, "zero charges"],
		[{"kind": &"lethal_rescue", "health": 0.3, "charges": 4}, "four charges"],
		[{"kind": &"regenerate", "health": 0.3, "charges": 1}, "an unknown kind"],
		[[0.3], "a non-dictionary"],
	]
	for case: Array in malformed:
		check(TraitSet.sanitize_effect(case[0]).is_empty(), "dropped: %s" % case[1])
	# validate() reports what the set drops.
	var clean := [_trait_entry(&"fix_a", {"effect": {"kind": &"kill_heal", "kills": 5, "heal": 2.0}}),
		_trait_entry(&"fix_b", {"modifiers": {RUN_XP: 0.5}})]
	check(PassiveTraits.validate(clean).is_empty(), "a synthetic table with a kill_heal effect and a run_xp bonus validates")
	var bad_effect := PassiveTraits.validate([_trait_entry(&"fix_c", {"effect": {"kind": &"kill_heal", "kills": 0, "heal": 2.0}})])
	check(bad_effect.size() == 1 and String(bad_effect[0]).contains("malformed effect"), "a malformed effect is reported once")
	var negative := PassiveTraits.validate([_trait_entry(&"fix_d", {"modifiers": {RUN_XP: -0.1}})])
	check(negative.size() == 1 and String(negative[0]).contains("run_xp must be positive"), "a negative run_xp is reported")
	var automatic := _trait_entry(&"fix_e", {"upgrade_id": &"fix_e", "effect": {"kind": &"kill_heal", "kills": 5, "heal": 2.0}})
	var auto_problems := PassiveTraits.validate([automatic])
	check(auto_problems.size() == 1 and String(auto_problems[0]).contains("no trait effect"), "an automatic passive with an effect is reported")
	# Order-independent composition on a synthetic table.
	var table := [_trait_entry(&"heal_a", {"effect": {"kind": &"kill_heal", "kills": 3, "heal": 1.0}}),
		_trait_entry(&"heal_b", {"effect": {"kind": &"kill_heal", "kills": 5, "heal": 2.0}}),
		_trait_entry(&"rescue_a", {"effect": {"kind": &"lethal_rescue", "health": 0.25, "charges": 2}}),
		_trait_entry(&"rescue_b", {"effect": {"kind": &"lethal_rescue", "health": 0.4, "charges": 2}}),
		_trait_entry(&"xp_a", {"modifiers": {RUN_XP: 1.0}}), _trait_entry(&"xp_b", {"modifiers": {RUN_XP: 1.0}}),
		_trait_entry(&"xp_c", {"modifiers": {RUN_XP: 0.75}})]
	var forward := PassiveTraits.build_set(table, [&"rescue_a", &"rescue_b"])
	var backward := PassiveTraits.build_set(table, [&"rescue_b", &"rescue_a"])
	check(forward.rescue_health() == 0.4 and backward.rescue_health() == 0.4 and forward.rescue_charges() == 3
		and backward.rescue_charges() == 3, "two rescues: the larger share (0.4) and 2 + 2 charges capped at 3, either order")
	var xp_set := PassiveTraits.build_set(table, [&"xp_a", &"xp_b", &"xp_c"])
	check(xp_set.run_xp_bonus() == 2.0 and PassiveTraits.build_set(table, [&"xp_c"]).run_xp_bonus() == 0.75,
		"run XP bonuses add up to at most +200 % (the factor clamp)")
	var heal_forward := TraitRuntime.new(PassiveTraits.build_set(table, [&"heal_a", &"heal_b"]))
	var heal_backward := TraitRuntime.new(PassiveTraits.build_set(table, [&"heal_b", &"heal_a"]))
	var dues_forward: Array[float] = []
	var dues_backward: Array[float] = []
	for index in range(15):
		dues_forward.append(heal_forward.note_credited_kill())
		dues_backward.append(heal_backward.note_credited_kill())
	check(dues_forward == dues_backward and dues_forward[2] == 1.0 and dues_forward[4] == 2.0 and dues_forward[5] == 1.0
		and dues_forward[14] == 3.0 and dues_forward[0] == 0.0, "two kill rules: each counts on its own; kill 15 sums 1 + 2 HP; either order")
	# The live recovery set: exact values, either loadout order, no channel side effect.
	var live := PassiveTraits.run_set([VAMPIRISM, SECOND_WIND, SOUL])
	var reverse := PassiveTraits.run_set([SOUL, SECOND_WIND, VAMPIRISM])
	check(live.run_xp_bonus() == Contract.SOUL_COLLECTOR_XP and live.rescue_health() == Contract.SECOND_WIND_HEALTH
		and live.rescue_charges() == 1 and live.kill_heal_rules().size() == 1
		and int(live.kill_heal_rules()[0]["kills"]) == 20 and float(live.kill_heal_rules()[0]["heal"]) == 3.0,
		"the live set: +0.20 XP, one 30 % rescue, one 20-kill / 3 HP rule")
	check(reverse.run_xp_bonus() == live.run_xp_bonus() and reverse.rescue_health() == live.rescue_health()
		and reverse.rescue_charges() == live.rescue_charges() and reverse.kill_heal_rules().size() == 1
		and reverse.ids() == [SOUL, SECOND_WIND, VAMPIRISM], "the reversed loadout binds identical values")
	var effects_only := PassiveTraits.run_set([VAMPIRISM, SECOND_WIND])
	check(effects_only.is_neutral() and effects_only.factor(&"max_hp") == 1.0 and effects_only.factor(RUN_XP) == 1.0
		and effects_only.run_xp_bonus() == 0.0, "effects add nothing to any channel (neutral factors)")
	check(not PassiveTraits.run_set([SOUL]).is_neutral() and near(PassiveTraits.run_set([SOUL]).factor(RUN_XP), 1.2)
		and PassiveTraits.run_set([SOUL]).rescue_charges() == 0 and PassiveTraits.run_set([SOUL]).kill_heal_rules().is_empty(),
		"Soul Collector alone: x1.2 run XP, no effect")
	# The live kill counter at its boundaries.
	var counter := TraitRuntime.new(PassiveTraits.run_set([VAMPIRISM]))
	var early := 0.0
	for index in range(19):
		early += counter.note_credited_kill()
	check(early == 0.0 and counter.kill_count(VAMPIRISM) == 19, "19 kills: no heal, counter 19")
	check(counter.note_credited_kill() == 3.0 and counter.kill_count(VAMPIRISM) == 0, "the 20th kill: exactly 3 HP due, counter back to 0")
	check(counter.note_credited_kill() == 0.0 and counter.kill_count(VAMPIRISM) == 1, "the 21st kill: nothing due, counter 1")
	var later := 0.0
	for index in range(18):
		later += counter.note_credited_kill()
	check(later == 0.0 and counter.note_credited_kill() == 3.0 and counter.credited_kills == 40 and counter.kill_heals_due == 2,
		"the 40th kill: the second 3 HP; 40 counted, two heals due")
	var empty := TraitRuntime.new(PassiveTraits.run_set([SOUL, SECOND_WIND]))
	check(not empty.has_kill_heal() and empty.note_credited_kill() == 0.0 and empty.credited_kills == 0
		and empty.kill_count(VAMPIRISM) == -1, "without Vampirism nothing is counted")
	var hud := TraitRuntime.new(PassiveTraits.run_set([VAMPIRISM, SECOND_WIND, SOUL]))
	for index in range(7):
		hud.note_credited_kill()
	var ready: Array[Dictionary] = hud.hud_entries(50.0, 100.0, 1)
	var used: Array[Dictionary] = hud.hud_entries(50.0, 100.0, 0)
	check(ready.size() == 3 and StringName(ready[0]["kind"]) == &"kill_heal" and int(ready[0]["count"]) == 7
		and int(ready[0]["kills"]) == 20 and StringName(ready[1]["kind"]) == &"lethal_rescue" and bool(ready[1]["active"])
		and StringName(ready[2]["kind"]) == &"run_xp" and float(ready[2]["bonus"]) == 0.20,
		"HUD entries: kill counter 7 / 20, rescue ready, +0.20 XP")
	check(not bool(used[1]["active"]) and bool(used[0]["active"]) and not ready[0].has("rank"),
		"HUD entries: the rescue reads used without a charge; no rank key")


# --------------------------------------------------------------------- xp --

func _test_xp() -> void:
	# Unbound control: the same grants, bit-exact old behaviour.
	var plain := fresh_state()
	for amount: int in XP_SEQUENCE:
		plain.call("add_xp", amount)
	var plain_model := model_level(XP_SEQUENCE_BASE)
	check(int(plain.get("total_xp")) == XP_SEQUENCE_BASE and int(plain.get("trait_bonus_xp")) == 0
		and int(plain.call("trait_xp_carry")) == 0 and int(plain.call("granted_xp_total")) == XP_SEQUENCE_BASE,
		"unbound: 10279 XP, no share, no carry")
	check(int(plain.get("level")) == plain_model[0] and int(plain.get("xp")) == plain_model[1]
		and int(plain.get("pending_level_ups")) == plain_model[0] - 1, "unbound: level and bar of the independent model")
	# Bound: exact basis points, the carried rest, no rounding loss.
	var soul := fresh_state()
	check(bool(soul.call("bind_recovery_traits", 0.20, 0.0, 0)) and not bool(soul.call("bind_recovery_traits", 0.20, 0.30, 1))
		and soul.call("trait_xp_bonus") == 0.2 and int(soul.get("rescue_charges")) == 0, "binds once; a second bind is refused")
	var grants: Array[int] = []
	for index in range(5):
		var before := int(soul.get("total_xp"))
		soul.call("add_xp", 1)
		grants.append(int(soul.get("total_xp")) - before)
	check(grants == FIRST_FIVE_GRANTS, "five 1-XP grants add 1, 1, 1, 1, 2 (the carried fifths complete one XP)")
	check(int(soul.get("total_xp")) == 6 and int(soul.get("trait_bonus_xp")) == 1 and int(soul.call("trait_xp_carry")) == 0
		and int(soul.call("granted_xp_total")) == 5, "after five grants: 6 XP, a share of 1, nothing carried")
	for index in range(5, XP_SEQUENCE.size()):
		soul.call("add_xp", int(XP_SEQUENCE[index]))
	var soul_total := XP_SEQUENCE_BASE + XP_SEQUENCE_SHARE
	var soul_model := model_level(soul_total)
	check(int(soul.get("total_xp")) == soul_total and int(soul.get("trait_bonus_xp")) == XP_SEQUENCE_SHARE
		and int(soul.call("trait_xp_carry")) == XP_SEQUENCE_CARRY and int(soul.call("granted_xp_total")) == XP_SEQUENCE_BASE,
		"the sequence: 12334 XP, a share of 2055, 0.8 XP carried")
	check(XP_SEQUENCE_SHARE == floori(float(XP_SEQUENCE_BASE * XP_BONUS_PERCENT) / 100.0),
		"no rounding loss: the share equals floor(base x 20 / 100) of the whole sequence")
	check(int(soul.get("level")) == soul_model[0] and int(soul.get("xp")) == soul_model[1]
		and int(soul.get("pending_level_ups")) == soul_model[0] - 1 and soul_model[0] > plain_model[0],
		"bound: level and bar of the independent model (higher than unbound), one choice per level")
	var level := int(soul.get("level"))
	var bar := int(soul.get("xp"))
	var earned := int(soul.call("grant_bonus_level"))
	check(earned == requirement(level) - bar and int(soul.get("level")) == level + 1 and int(soul.get("xp")) == 0
		and int(soul.get("total_xp")) == soul_total + earned and int(soul.get("trait_bonus_xp")) == XP_SEQUENCE_SHARE
		and int(soul.call("trait_xp_carry")) == XP_SEQUENCE_CARRY, "a bonus level is exactly ONE level; share and carry untouched")
	# A level crossed by the carried rest alone (level 1 needs 20).
	var cross := fresh_state()
	cross.call("bind_recovery_traits", 0.20, 0.0, 0)
	var first_levels := int(cross.call("add_xp", 16))
	check(first_levels == 0 and int(cross.get("xp")) == 19 and int(cross.call("trait_xp_carry")) == 2000, "16 XP -> 19 (3.2), 0.2 carried")
	check(int(cross.call("add_xp", 1)) == 1 and int(cross.get("level")) == 2 and int(cross.get("xp")) == 0
		and int(cross.call("trait_xp_carry")) == 4000, "one more XP reaches 20: level 2 exactly (the share stays carried)")
	var cross_plain := fresh_state()
	cross_plain.call("add_xp", 16)
	check(int(cross_plain.call("add_xp", 1)) == 0 and int(cross_plain.get("xp")) == 17, "unbound control: 17 XP, still level 1")
	# The per-grant clamp applies to the grant, the share follows it.
	var big := fresh_state()
	big.call("bind_recovery_traits", 0.20, 0.0, 0)
	big.call("add_xp", 25000)
	check(int(big.get("total_xp")) == MAX_XP_PER_GRANT + 2000 and int(big.get("trait_bonus_xp")) == 2000,
		"a 25000 XP grant: clamped to 10000, +2000 share")
	# Binding rules.
	var late_bind := fresh_state()
	late_bind.call("add_xp", 1)
	check(not bool(late_bind.call("bind_recovery_traits", 0.20, 0.30, 1)) and late_bind.call("trait_xp_bonus") == 0.0
		and int(late_bind.get("rescue_charges")) == 0, "a bind after the first XP is refused")
	var junk := fresh_state()
	check(bool(junk.call("bind_recovery_traits", NAN, 0.0, 1)) and junk.call("trait_xp_bonus") == 0.0
		and int(junk.get("rescue_charges")) == 0 and float(junk.get("rescue_health_fraction")) == 0.0,
		"invalid values bind neutral (no bonus; no rescue without a share)")
	var clamp_state := fresh_state()
	clamp_state.call("bind_recovery_traits", 9.0, 1.5, 9)
	check(clamp_state.call("trait_xp_bonus") == 2.0 and float(clamp_state.get("rescue_health_fraction")) == 1.0
		and int(clamp_state.get("rescue_charges")) == 3, "out-of-range values clamp (+200 %, full health, three charges)")
	# Late grants after a loss change nothing (the carry included).
	soul.set("immunity_remaining", 0.0)
	check(StringName(soul.call("apply_player_hit", 999.0, false)) == &"killed" and bool(soul.get("expired")),
		"the bound state without a rescue loses by health")
	var frozen := [int(soul.get("total_xp")), int(soul.get("xp")), int(soul.get("trait_bonus_xp")), int(soul.call("trait_xp_carry"))]
	check(int(soul.call("add_xp", 50)) == 0 and [int(soul.get("total_xp")), int(soul.get("xp")), int(soul.get("trait_bonus_xp")),
		int(soul.call("trait_xp_carry"))] == frozen, "a grant after the loss adds nothing and keeps the carry")
	# The lethal rescue at the exact zero boundary (armour 0, default rules).
	var rescue := fresh_state()
	rescue.call("bind_recovery_traits", 0.0, 0.30, 1)
	rescue.set("hp", 25.0)
	var result := StringName(rescue.call("apply_player_hit", 25.0, false))
	check(result == &"damaged" and float(rescue.get("hp")) == 100.0 * Contract.SECOND_WIND_HEALTH and near(float(rescue.get("hp")), 30.0)
		and not bool(rescue.get("expired")), "a hit landing exactly on 0 HP is rescued to exactly 30 HP (an ordinary hit)")
	check(int(rescue.get("rescue_charges")) == 0 and int(rescue.get("rescues_used")) == 1 and bool(rescue.get("last_hit_rescued"))
		and float(rescue.get("immunity_remaining")) == HIT_IMMUNITY and float(rescue.get("hp_damage_taken")) == 25.0
		and int(rescue.get("hp_heals")) == 0, "the charge is spent, the normal 2 s immunity, 25 HP lost, no heal counted")
	var hair := fresh_state()
	hair.call("bind_recovery_traits", 0.0, 0.30, 1)
	hair.set("hp", 25.0001)
	hair.call("apply_player_hit", 25.0, false)
	check(near(float(hair.get("hp")), 0.0001, 1e-9) and int(hair.get("rescue_charges")) == 1 and not bool(hair.get("last_hit_rescued")),
		"a hair above the damage survives on its own: no rescue, the charge is kept")
	rescue.set("immunity_remaining", 0.0)
	check(StringName(rescue.call("apply_player_hit", 1.0, false)) == &"damaged" and not bool(rescue.get("last_hit_rescued")),
		"the next accepted hit resets last_hit_rescued")
	rescue.set("immunity_remaining", 0.0)
	check(StringName(rescue.call("apply_player_hit", 500.0, false)) == &"killed" and StringName(rescue.get("defeat_reason")) == &"health"
		and float(rescue.get("hp")) == 0.0, "a lethal hit after the rescue ends the run by health")
	var unbound := fresh_state()
	unbound.set("hp", 10.0)
	check(StringName(unbound.call("apply_player_hit", 500.0, false)) == &"killed" and int(unbound.get("rescues_used")) == 0,
		"without the trait the same hit is lethal (negative control)")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	var profile := ProfileData.create(ProfileOwner.local_owner())
	var none := true
	for trait_id in RECOVERY:
		none = none and not PassiveRules.is_owned(profile, trait_id)
	check(none, "a fresh profile owns no recovery trait")
	check(profile.grant_achievement(GRAVE_SURVIVOR) and PassiveRules.is_owned(profile, SECOND_WIND)
		and not PassiveRules.is_owned(profile, VAMPIRISM) and not PassiveRules.is_owned(profile, SOUL),
		"Grave Survivor owns exactly Second Wind")
	profile.grant_achievement(MIRROR_BREAKER)
	profile.grant_achievement(SOMEONE_WAS_HERE)
	check(PassiveRules.owned_passives(profile) == RECOVERY, "exactly the three recovery traits, catalog order")
	profile.revision = 1
	var decoded: Variant = ProfileCodec.decode(ProfileCodec.encode(profile), ProfileOwner.local_owner())
	var loaded: ProfileData = decoded.profile if int(decoded.status) == ProfileCodec.Status.OK else null
	check(loaded != null and PassiveRules.owned_passives(loaded) == RECOVERY,
		"a stored save with the achievements owns all three at once (retroactive)")
	profile.economy.credit_units(REAPER, 20 * 1800)
	check(bool(SharedRules.purchase(profile, REAPER, &"shared.cure_capacity").ok) and bool(SharedRules.respec(profile).ok)
		and PassiveRules.owned_passives(profile) == RECOVERY, "a shared purchase + respec removes nothing (permanent)")
	check(await fresh_profile(ALL_THREE), "all three earned on a service profile")
	var auto_equipped := false
	for character_id in CHARACTER_IDS:
		auto_equipped = auto_equipped or not (gp.get_run_passives(character_id) as Array).is_empty()
	check(not auto_equipped, "earning them equips nothing for any character")
	var plain_views := {}
	for character_id in CHARACTER_IDS:
		plain_views[character_id] = gp.get_character_stat_view(character_id)
	for trait_id in RECOVERY:
		var every := true
		var preview_same := true
		for character_id in CHARACTER_IDS:
			every = every and bool(gp.equip_passive(character_id, 0, trait_id).ok) and gp.get_run_passives(character_id) == [trait_id]
			var view: Dictionary = gp.get_character_stat_view(character_id)
			var plain_view: Dictionary = plain_views[character_id]
			preview_same = preview_same and float(view.get("max_hp", -1.0)) == float(plain_view.get("max_hp", -2.0)) \
				and float(view.get("armour", -1.0)) == float(plain_view.get("armour", -2.0)) \
				and float(view.get("walk_effective", -1.0)) == float(plain_view.get("walk_effective", -2.0))
		check(every and preview_same, "%s: every character equips it in the free slot; the stat preview is unchanged" % trait_id)
	# The loop above equips SOUL last for every character, so it already sits in GUN's slot 0.
	check(gp.get_run_passives(GUN) == [SOUL], "Soul Collector equipped for the Gunslinger")
	var mutations_before := int(gp.passive_mutations)
	var repeat: Dictionary = gp.equip_passive(GUN, 0, SOUL)
	check(not bool(repeat.ok) and StringName(repeat.reason) == PassiveRules.REASON_UNCHANGED
		and int(gp.passive_mutations) == mutations_before and gp.get_run_passives(GUN) == [SOUL],
		"re-equipping Soul Collector in the same slot is denied (unchanged) and mutates nothing")
	var build: RefCounted = gp.capture_run_build(GUN)
	var frozen_set: RefCounted = build.call("traits")
	check(frozen_set.call("ids") == [SOUL] and float(frozen_set.call("run_xp_bonus")) == 0.20, "the frozen build: Soul Collector, +0.20 XP")
	check(bool(gp.equip_passive(GUN, 0, SECOND_WIND).ok) and frozen_set.call("ids") == [SOUL]
		and int(frozen_set.call("rescue_charges")) == 0, "a later loadout change never reaches the frozen build (no live profile read)")


# -------------------------------------------------------------- vampirism --

func _test_vampirism() -> void:
	# The unequipped control first (owned, not equipped): the reference streams.
	check(await fresh_profile([MIRROR_BREAKER]), "Vampirism owned, nothing equipped")
	var plain: Node = await new_arena(0)
	if not require(plain != null, "the plain arena composed"):
		return
	var plain_state := state_of(plain)
	var plain_top := float(plain_state.get("max_hp"))
	plain_state.set("hp", plain_top - 10.0)
	check(kill_many(plain, KIND_PROJECTILE, 20) == 20, "plain: twenty real weapon kills")
	check(float(plain_state.get("hp")) == plain_top - 10.0 and int(plain.get("trait_credited_kills")) == 0
		and bool(runtime_of(plain).call("is_empty")), "plain: no heal, nothing counted, an empty runtime")
	var plain_rngs := rng_states(plain)
	var plain_kills := int(plain.get("kill_count"))
	plain_state.set("hp", plain_top)
	plain_state.call("add_xp", requirement(1))
	plain.call("check_level_up")
	await frames(4)
	var plain_offer: Array = []
	if int(plain.get("flow_state")) == FLOW_UPGRADE:
		plain_offer = (plain.level_ups.current_offer as Array).duplicate()
	# The equipped run.
	check(await fresh_profile([MIRROR_BREAKER], {GUN: [VAMPIRISM]}), "Vampirism equipped for the Gunslinger")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Vampirism arena composed"):
		return
	var state := state_of(arena)
	var runtime := runtime_of(arena)
	var top := float(state.get("max_hp"))
	check(top == float(BASE_HP[GUN]) and bool(runtime.call("has_kill_heal")) and int(runtime.call("kill_count", VAMPIRISM)) == 0,
		"the run binds the counter at 0; the maximum is unchanged (100)")
	state.set("hp", top - 10.0)
	check(kill_many(arena, KIND_PROJECTILE, 19) == 19 and float(state.get("hp")) == top - 10.0
		and int(runtime.call("kill_count", VAMPIRISM)) == 19, "19 real weapon kills: no heal yet, counter 19")
	check(hud_text(arena).contains("Vampirism: 19/20 kills"), "HUD: Vampirism: 19/20 kills")
	kill_one(arena, KIND_PROJECTILE)
	check(float(state.get("hp")) == top - 10.0 + Contract.VAMPIRISM_HEAL and float(state.get("hp")) == 93.0
		and int(runtime.call("kill_count", VAMPIRISM)) == 0 and int(arena.get("trait_kill_heals")) == 1
		and float(arena.get("trait_kill_heal_hp")) == 3.0, "the 20th kill heals exactly 3 HP (90 -> 93); counter 0")
	check(same_rgb((arena.hud.hit_flash as ColorRect).color, heal_color(arena)), "the heal shows the warm heal flash")
	check(rng_states(arena) == plain_rngs and plain_rngs.has("coins") and plain_rngs.has("medkits")
		and int(arena.get("kill_count")) == plain_kills,
		"identical Coin / medkit / Cure / gland streams and kill count to the unequipped run (no RNG drawn)")
	# Every player-owned family counts; hazard / debug (NONE) never does.
	var kills_before := int(arena.get("kill_count"))
	kill_one(arena, KIND_MELEE)
	kill_one(arena, KIND_PRIMARY_BLEED)
	kill_one(arena, KIND_ULTIMATE)
	kill_one(arena, KIND_PASSIVE)
	check(int(runtime.call("kill_count", VAMPIRISM)) == 4, "melee, bleed, Ultimate and passive kills count (4)")
	kill_many(arena, KIND_NONE, 3)
	check(int(arena.get("kill_count")) == kills_before + 7 and int(runtime.call("kill_count", VAMPIRISM)) == 4,
		"three hazard / debug (NONE) kills count as kills but never for Vampirism")
	# A replayed notice of a counted death changes nothing.
	var counted := kill_one(arena, KIND_PROJECTILE)
	var after_counted := int(runtime.call("kill_count", VAMPIRISM))
	if counted != null:
		arena.call("on_enemy_defeated", counted)
	check(counted != null and after_counted == 5 and int(runtime.call("kill_count", VAMPIRISM)) == 5,
		"a replayed death notice is not counted twice")
	# The enemy-effect branches (assist, causal chain) never count: a real
	# death whose notice is handed to the Arena's enemy-effect branch with
	# that route (the route RewardEligibility gives enemy-field deaths).
	var death_script: Script = arena.combat.get_script()
	var assists := int(arena.get("assist_kills"))
	var causal := int(arena.get("causal_chain_kills"))
	var pipeline := Callable(arena, &"on_enemy_defeated")
	for route: StringName in [&"assist", &"causal"]:
		var victim := spawn_victim(arena)
		if victim == null:
			continue
		if victim.is_connected(&"defeated", pipeline):
			victim.disconnect(&"defeated", pipeline)
		victim.call("take_hit", LETHAL)
		var death: Object = death_script.call("death_context_of", victim, int(victim.get("death_cause")))
		arena.call("_on_enemy_effect_death", victim, death, route)
	check(int(arena.get("assist_kills")) == assists + 1 and int(arena.get("causal_chain_kills")) == causal + 1
		and int(runtime.call("kill_count", VAMPIRISM)) == 5, "an assist and a causal enemy-field kill never count")
	# The cap and no banking at full health.
	state.set("hp", top - 1.0)
	kill_many(arena, KIND_PROJECTILE, 15)
	check(float(state.get("hp")) == top and int(runtime.call("kill_count", VAMPIRISM)) == 0, "a heal 1 HP below the maximum caps at 100")
	kill_many(arena, KIND_PROJECTILE, 20)
	check(float(state.get("hp")) == top and int(runtime.call("kill_count", VAMPIRISM)) == 0 and int(arena.get("trait_kill_heals")) == 2,
		"at full health the 20th kill heals nothing and its heal is spent (counter 0)")
	state.set("hp", top - 10.0)
	kill_many(arena, KIND_PROJECTILE, 19)
	check(float(state.get("hp")) == top - 10.0, "nothing was banked: 19 kills after the full-health heal restore nothing")
	kill_one(arena, KIND_PROJECTILE)
	check(float(state.get("hp")) == top - 7.0 and int(arena.get("trait_kill_heals")) == 3, "the next 20th kill heals 3 HP again")
	gl.set_locale_now("de")
	check(hud_text(arena).contains("Vampirismus: 0/20 Tötungen"), "DE HUD: Vampirismus: 0/20 Tötungen")
	gl.set_locale_now("en")
	# Pause freezes the counter; the level-up offer is the plain run's.
	arena.call("toggle_pause")
	await frames(3)
	check(int(runtime.call("kill_count", VAMPIRISM)) == 0 and float(state.get("hp")) == top - 7.0, "pause changes nothing")
	arena.call("toggle_pause")
	await frames(3)
	state.set("hp", top)
	state.call("add_xp", requirement(1))
	arena.call("check_level_up")
	await frames(4)
	if require(int(arena.get("flow_state")) == FLOW_UPGRADE, "a real level-up choice is open"):
		check((arena.level_ups.current_offer as Array) == plain_offer and not plain_offer.is_empty()
			and not plain_offer.has(VAMPIRISM), "the same seeded offer as the unequipped run; the trait is never offered")


# ------------------------------------------------------------- secondwind --

func _test_second_wind() -> void:
	check(await fresh_profile([GRAVE_SURVIVOR], {GUN: [SECOND_WIND], REAPER: [SECOND_WIND], SCATTER: [SECOND_WIND]}),
		"Second Wind equipped for every character")
	# Every character: rescued at exactly 30 % of its own maximum.
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the arena composed" % character_id):
			continue
		var state := state_of(arena)
		check(float(state.get("max_hp")) == float(BASE_HP[character_id]) and int(state.get("rescue_charges")) == 1
			and float(state.get("rescue_health_fraction")) == Contract.SECOND_WIND_HEALTH,
			"%s: one rescue bound at 30 %% of %d HP" % [character_id, int(BASE_HP[character_id])])
		check(hud_text(arena).contains("Second Wind (ready)"), "%s: HUD Second Wind (ready)" % character_id)
		var source := hostile(arena, STRIKE, false)
		state.set("hp", 10.0)
		state.set("immunity_remaining", 0.0)
		var accepted := judge(arena, source)
		var hp := float(state.get("hp"))
		check(accepted and hp == float(state.get("max_hp")) * Contract.SECOND_WIND_HEALTH and near(hp, float(RESCUED_HP[character_id]))
			and not bool(state.get("expired")) and int(state.get("rescue_charges")) == 0,
			"%s: a lethal hit leaves exactly %s HP; the run goes on" % [character_id, str(RESCUED_HP[character_id])])
		check(int(arena.get("second_wind_feedbacks")) == 1 and String((arena.hud.toast_label as Label).text) == TOAST_EN
			and same_rgb((arena.hud.hit_flash as ColorRect).color, heal_color(arena)),
			"%s: the toast and the heal flash announce it" % character_id)
		if index > 0:
			continue
		# The Gunslinger continues: normal immunity in exact whole ticks.
		var ticks := roundi(HIT_IMMUNITY * float(ticks_per_second()))
		check(float(state.get("immunity_remaining")) == HIT_IMMUNITY, "the rescued hit set the normal 2 s immunity (never extended)")
		check(not judge(arena, source) and float(state.get("hp")) == hp, "a second lethal hit in the same step is refused by the immunity")
		step_frames(arena, ticks - 1)
		check(bool(state.call("is_immune")) and not judge(arena, source) and float(state.get("hp")) == hp,
			"%d ticks later the immunity still refuses it" % (ticks - 1))
		step_frames(arena, 2)
		check(not bool(state.call("is_immune")), "after %d ticks the immunity is over" % (ticks + 1))
		check(hud_text(arena).contains("Second Wind (used)"), "HUD: Second Wind (used)")
		# Travel never refills it.
		var hits := int(state.get("hits_taken"))
		check(await travel(arena), "travel ran and the run plays again")
		check(int(state.get("rescue_charges")) == 0 and int(state.get("rescues_used")) == 1 and float(state.get("hp")) == hp
			and hud_text(arena).contains("Second Wind (used)"), "after travel: still used, the same health")
		state.set("immunity_remaining", 0.0)
		state.set("hp", 10.0)
		check(judge(arena, hostile(arena, STRIKE, false)) and int(state.get("hits_taken")) == hits + 1 and bool(state.get("expired"))
			and StringName(state.get("defeat_reason")) == &"health" and int(arena.get("second_wind_feedbacks")) == 1,
			"the next lethal hit ends the run by health (no second rescue)")
		await frames(6)
		check(int(arena.get("flow_state")) == FLOW_RESULT and result_cause(arena) == &"health", "RESULT: the health defeat")
	# A carried Cure is used by the rescued infecting hit.
	var cured: Node = await new_arena(0)
	if require(cured != null, "the Cure arena composed"):
		var state := state_of(cured)
		check(StringName(state.call("collect_cure")) == &"stored" and int(state.get("cures")) == 1, "a Cure is carried")
		state.set("hp", 5.0)
		state.set("immunity_remaining", 0.0)
		check(judge(cured, hostile(cured, STRIKE, true)) and float(state.get("hp")) == 30.0 and int(state.get("cures")) == 0
			and int(state.get("cures_used")) == 1 and not bool(state.call("is_infected")) and int(state.get("infection_episode")) == 0,
			"a lethal infecting hit: rescued to 30 HP and the carried Cure is used (no infection, no extra Cure)")
		check(int(cured.get("second_wind_feedbacks")) == 1 and cured.flow.is_playing(), "announced; the run plays on")
	# Two lethal infecting hits in the same step, no Cure.
	var twin: Node = await new_arena(0)
	if require(twin != null, "the simultaneous-hit arena composed"):
		var state := state_of(twin)
		var first := hostile(twin, STRIKE, true)
		var second := hostile(twin, STRIKE, true)
		state.set("hp", 5.0)
		state.set("immunity_remaining", 0.0)
		var ignored := int(state.get("hits_ignored"))
		var both := [judge(twin, first), judge(twin, second)]
		check(both == [true, false] and int(state.get("hits_taken")) == 1 and int(state.get("hits_ignored")) == ignored + 1,
			"two lethal infecting hits in one step: the first is accepted, the second refused by the immunity")
		check(float(state.get("hp")) == 30.0 and bool(state.call("is_infected")) and int(state.get("infection_episode")) == 1
			and float(state.get("infection_remaining")) == INFECTION_SECONDS and int(state.get("rescues_used")) == 1,
			"rescued to 30 HP; the infection starts normally (episode 1, 30 s), never reset")
		# The countdown's own expiry is never prevented (no charge left anyway,
		# checked again on a fresh run below with a charge).
	# A fatal infection penalty stays an infection loss.
	var fatal: Node = await new_arena(0)
	if require(fatal != null, "the penalty arena composed"):
		var state := state_of(fatal)
		state.set("immunity_remaining", 0.0)
		check(judge(fatal, hostile(fatal, 10.0, true)) and bool(state.call("is_infected")) and int(state.get("rescue_charges")) == 1,
			"a non-lethal infecting hit infects; the rescue stays ready")
		state.set("infection_remaining", 3.0)
		state.set("immunity_remaining", 0.0)
		state.set("hp", 5.0)
		check(judge(fatal, hostile(fatal, STRIKE, true)) and bool(state.get("expired")) and StringName(state.get("defeat_reason")) == &"hit"
			and int(state.get("rescues_used")) == 1 and int(fatal.get("second_wind_feedbacks")) == 0,
			"lethal HP and a penalty that empties the countdown: an infection loss (hit), never announced as a rescue")
		await frames(6)
		check(int(fatal.get("flow_state")) == FLOW_RESULT and result_cause(fatal) == &"hit", "RESULT: the infection (hit) cause, not health")
	# The countdown's own expiry, in exact whole ticks, with the rescue ready.
	var expiry: Node = await new_arena(0)
	if require(expiry != null, "the expiry arena composed"):
		var state := state_of(expiry)
		state.set("immunity_remaining", 0.0)
		judge(expiry, hostile(expiry, 10.0, true))
		state.set("infection_remaining", 5.0 / float(ticks_per_second()))
		step_frames(expiry, 4)
		check(not bool(state.get("expired")) and bool(state.call("is_infected")), "four ticks before the end: still infected and alive")
		step_frames(expiry, 1)
		check(bool(state.get("expired")) and StringName(state.get("defeat_reason")) == &"infection"
			and int(state.get("rescue_charges")) == 1 and int(state.get("rescues_used")) == 0,
			"the fifth tick: the infection expires; the unused rescue never prevents it")
		await frames(6)
		check(int(expiry.get("flow_state")) == FLOW_RESULT and result_cause(expiry) == &"infection", "RESULT: the infection cause")
	# Negative control: owned, not equipped.
	check(await fresh_profile([GRAVE_SURVIVOR]), "Second Wind owned, nothing equipped")
	var plain: Node = await new_arena(0)
	if require(plain != null, "the plain arena composed"):
		var state := state_of(plain)
		check(bool(state.call("is_recovery_bound")) and int(state.get("rescue_charges")) == 0 and state.call("trait_xp_bonus") == 0.0,
			"bound with zeros: no rescue, no XP bonus")
		state.set("hp", 10.0)
		state.set("immunity_remaining", 0.0)
		check(judge(plain, hostile(plain, STRIKE, false)) and bool(state.get("expired")) and float(state.get("hp")) == 0.0
			and int(plain.get("second_wind_feedbacks")) == 0, "the same lethal hit ends the plain run (no rescue, no feedback)")


# ------------------------------------------------------------------- soul --

func _real_shard(arena: Node, xp: int) -> bool:
	# ONE real Mutation Shard dropped at the player and collected through the
	# shard controller's own pickup, flight and bounded drain.
	var model: Object = arena.shards.model
	var before := int(model.get("collected_total"))
	arena.shards.drop((arena.get("player") as Node3D).global_position, xp)
	for index in range(240):
		await process_frame
		if int(model.get("collected_total")) >= before + xp and int(model.call("total_owed")) == 0:
			return true
	return false


func _test_soul() -> void:
	check(await fresh_profile([SOMEONE_WAS_HERE]), "Soul Collector owned, nothing equipped")
	var plain: Node = await new_arena(0)
	if not require(plain != null, "the plain arena composed"):
		return
	check(await _real_shard(plain, 10) and await _real_shard(plain, 1), "plain: two real shards collected")
	var plain_state := state_of(plain)
	check(int(plain_state.get("total_xp")) == 11 and int(plain_state.get("trait_bonus_xp")) == 0, "plain: 11 XP, no share")
	check(await fresh_profile([SOMEONE_WAS_HERE], {GUN: [SOUL]}), "Soul Collector equipped for the Gunslinger")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Soul Collector arena composed"):
		return
	var state := state_of(arena)
	var model: Object = arena.shards.model
	check(state.call("trait_xp_bonus") == 0.2 and int(state.get("rescue_charges")) == 0, "the run binds +20 % XP, no rescue")
	check(await _real_shard(arena, 10), "a 10 XP shard collected")
	check(int(state.get("total_xp")) == 12 and int(state.get("xp")) == 12 and int(state.get("trait_bonus_xp")) == 2
		and int(model.get("granted_total")) == 10 and int(model.get("owed")) == 0 and bool(model.call("is_conserved")),
		"10 XP shard: 12 run XP; the shard ledger paid exactly 10 and stays conserved")
	check(await _real_shard(arena, 1), "a 1 XP shard collected")
	check(int(state.get("total_xp")) == 13 and int(state.call("trait_xp_carry")) == 2000 and int(model.get("granted_total")) == 11
		and bool(model.call("is_conserved")) and int(model.get("bonus_owed")) == 0, "1 XP shard: 13 run XP, 0.2 carried; no shard bonus")
	arena.call("refresh_hud")
	check(String((arena.hud.xp_label as Label).text) == "XP: 13 / 20" and hud_text(arena).contains("Soul Collector: +20% XP"),
		"HUD: the XP bar shows the real 13 / 20; Soul Collector: +20% XP")
	gl.set_locale_now("de")
	check(hud_text(arena).contains("Seelensammler: +20 % EP"), "DE HUD: Seelensammler: +20 % EP")
	gl.set_locale_now("en")
	var carry := int(state.call("trait_xp_carry"))
	var share := int(state.get("trait_bonus_xp"))
	check(int(state.call("grant_bonus_level")) == 7 and int(state.get("level")) == 2 and int(state.get("xp")) == 0
		and int(state.get("trait_bonus_xp")) == share and int(state.call("trait_xp_carry")) == carry,
		"a bonus level fills exactly the 7 missing XP: one level, no share")
	check(requirement(2) == 30 and int(state.call("add_xp", 25)) == 1 and int(state.get("level")) == 3 and int(state.get("xp")) == 0
		and int(state.get("trait_bonus_xp")) == share + 5 and int(state.call("trait_xp_carry")) == carry,
		"25 XP at level 2 plus its +5 share fills exactly the 30 XP bar: level 3 (unbound it would stay at 25 / 30)")
	check(int(state.get("pending_level_ups")) == 2, "two choices pending (the bonus level and the XP level)")
	arena.call("finish_run", false, &"hit")
	await frames(6)
	var details: Dictionary = arena.call("get_result_details")
	check(int(arena.get("flow_state")) == FLOW_RESULT and int(details.get("level", 0)) == 3,
		"RESULT: the level reached is the run's real level 3")
	var total := int(state.get("total_xp"))
	check(int(arena.shards.drop((arena.get("player") as Node3D).global_position, 40)) == 0 and int(state.get("total_xp")) == total
		and int(state.get("trait_bonus_xp")) == share + 5, "after the result no shard is accepted; no XP, no share")


# -------------------------------------------------------------- lifecycle --

func _lifecycle_lines(arena: Node) -> PackedStringArray:
	var text := hud_text(arena)
	var found := PackedStringArray()
	for line: String in ["Vampirism: 0/20 kills", "Second Wind (ready)", "Soul Collector: +20% XP"]:
		if text.contains(line):
			found.append(line)
	return found


func _test_lifecycle() -> void:
	check(await fresh_profile(ALL_THREE, {REAPER: [VAMPIRISM, SECOND_WIND, SOUL], SCATTER: [SOUL, SECOND_WIND, VAMPIRISM]}, 3),
		"all three in three slots (Reaper forward, Scattergunner reversed)")
	var reversed: Node = await new_arena(2)
	if require(reversed != null, "the reversed arena composed"):
		var state := state_of(reversed)
		check(state.call("trait_xp_bonus") == 0.2 and float(state.get("rescue_health_fraction")) == 0.30
			and int(state.get("rescue_charges")) == 1 and bool(runtime_of(reversed).call("has_kill_heal")),
			"the reversed loadout binds the same values")
		check(_lifecycle_lines(reversed).size() == 3, "reversed: all three HUD lines")
	var arena: Node = await new_arena(1)
	if not require(arena != null, "the combined arena composed"):
		return
	var player: Node = arena.get("player")
	var state := state_of(arena)
	var runtime := runtime_of(arena)
	var controller: Node = arena.passives
	var hud: Dictionary = controller.call("hud_state")
	var entries: Array = hud.get("passives", [])
	var no_rank := entries.size() == 3
	for entry: Dictionary in entries:
		no_rank = no_rank and not entry.has("rank") and StringName(entry.get("kind", &"")) == &"trait"
	check(no_rank and String(hud.get("line", "")) == "Passives: Vampirism, Second Wind, Soul Collector",
		"the real HUD entry lists the three traits by name, no rank, no numeral")
	check(controller.get_child_count() == 0 and (controller.call("owned_visuals") as Array).is_empty(),
		"no effect, view or orbit visual for a trait")
	var upgrades: Object = player.get("upgrades")
	check(int(upgrades.call("get_selected_count")) == 0 and (upgrades.get("equipped_passives") as Array).is_empty(),
		"no card bound, no build slot taken")
	check(_lifecycle_lines(arena).size() == 3, "HUD identity lines: Vampirism 0/20, Second Wind (ready), Soul Collector +20%")
	# The three together: a rescue, then a kill heal on top, then XP.
	var source := hostile(arena, STRIKE, false)
	state.set("hp", 10.0)
	state.set("immunity_remaining", 0.0)
	check(judge(arena, source) and float(state.get("hp")) == float(RESCUED_HP[REAPER]), "Reaper: rescued to exactly 33 HP")
	kill_many(arena, KIND_PROJECTILE, 20)
	check(float(state.get("hp")) == float(RESCUED_HP[REAPER]) + 3.0, "20 kills on top: 36 HP")
	state.call("add_xp", 10)
	check(int(state.get("total_xp")) == 12, "10 XP grant: 12 run XP")
	# Pause and travel keep everything; nothing refills.
	kill_many(arena, KIND_PROJECTILE, 7)
	arena.call("toggle_pause")
	await frames(3)
	check(int(runtime.call("kill_count", VAMPIRISM)) == 7 and int(state.get("rescue_charges")) == 0, "pause keeps the counter and the used rescue")
	arena.call("toggle_pause")
	await frames(3)
	check(await travel(arena), "travel ran and the run plays again")
	check(runtime_of(arena) == runtime and int(runtime.call("kill_count", VAMPIRISM)) == 7 and int(state.get("rescue_charges")) == 0
		and int(state.get("total_xp")) == 12 and state.call("trait_xp_bonus") == 0.2,
		"after travel: the same runtime and counter, the rescue still used, the same XP bonus")
	# A level-up never offers a trait (every pending choice is resolved).
	state.call("add_xp", 60)
	arena.call("check_level_up")
	await frames(4)
	if require(int(arena.get("flow_state")) == FLOW_UPGRADE, "a real level-up choice is open"):
		var offered := false
		for attempt in range(12):
			if int(arena.get("flow_state")) != FLOW_UPGRADE:
				break
			var offer: Array = (arena.level_ups.current_offer as Array).duplicate()
			offered = offered or offer.has(VAMPIRISM) or offer.has(SECOND_WIND) or offer.has(SOUL)
			if offer.is_empty():
				break
			arena.level_ups.choose(offer[0])
			await frames(4)
		check(not offered and int(arena.get("flow_state")) == FLOW_PLAYING, "a recovery trait is never offered; the run plays on")
	# Restart: everything fresh, nothing stacked.
	if int(arena.get("flow_state")) == FLOW_PLAYING:
		arena.call("toggle_pause")
		arena.call("leave_paused_run", true)
		await frames(8)
	var fresh: Node = current_scene
	if not require(fresh != arena and fresh.get("run_state") != null, "Restart built a new Arena"):
		return
	fresh.director.spawning_enabled = false
	var fresh_state_node := state_of(fresh)
	var fresh_runtime := runtime_of(fresh)
	check(fresh_runtime != null and fresh_runtime != runtime and int(fresh_runtime.call("kill_count", VAMPIRISM)) == 0
		and int(fresh_state_node.get("rescue_charges")) == 1 and int(fresh_state_node.call("trait_xp_carry")) == 0
		and fresh_state_node.call("trait_xp_bonus") == 0.2 and float(fresh_state_node.get("hp")) == float(BASE_HP[REAPER]),
		"Restart: a fresh counter, one fresh rescue, no carry, +20 % XP once (never stacked), full 110 HP")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(current_scene != fresh, "Title frees the run")
