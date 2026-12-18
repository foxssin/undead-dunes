extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT FORTUNE (docs/ARCHITECTURE.md "Passives", Traits; docs/PASSIVES.md
# "Fortune traits"): the three cardless fortune traits Gambler, Purified Blood
# and Overdrive, from their catalog data to the REAL shipped Arena. Every
# expectation is an independent literal (tests/fixtures/passive_contract.gd,
# the shipped run rules 30 s / 27 s infections, 5 s penalty, 2 s immunity, the
# Ultimate charge 90 s / 0.25 s per kill / 30 s kill cap and the constants
# below), never production output. Headless.
#
#   catalog    exact ids appended after the recovery traits (18 entries,
#              still six cards), achievement origins, Utility / Defensive
#              filters (18 / 9 / 5 / 4), distinct 12 x 12 icons, exact values
#              and EN texts, DE / PL rows, .po entries, validate()
#   rules      the luck POINT channel and the infection_rate / ultimate_charge
#              rates: composition in either order, clamps, sign rules,
#              validate() reports, HUD entry kinds; SkillTreeBuild.run_luck()
#              (Fortune convention, the 4.0 cap); LuckRoll's one draw; the
#              real UltimateCharge model (bind once, 0.3125 s per kill, the
#              96 / 120 kill caps, 4320 / 5400 whole ticks); the real
#              RunState countdown (bind once, the Steady Pulse split, the
#              discrete penalty, bit-exact without the trait)
#   ownership  retroactive achievement grants, decoded save, permanence,
#              nothing auto-equipped, every character, the stat preview and
#              its EN text (Gambler only), the frozen build
#   gambler    real runs of all three characters: bound maximum and Luck,
#              Coin / Medkit controllers, identical RNG streams and roll
#              counts against the unequipped run, Glass Cannon in either
#              order, HUD EN / DE
#   purified   real runs in exact whole ticks: the first infection ends at
#              tick 2572 instead of 1800 (2571 / 1799 still alive), immunity
#              and the run clock at full speed, HUD seconds and bar, the 5 s
#              penalty, a Cure, the next 27 s episode, the Steady Pulse split
#              (x0.6 then x0.7), Second Wind together, the unequipped control
#   overdrive  real runs through the UltimateController: no charge without
#              active combat, 4320 / 5400 ticks, 96 / 120 counted kills,
#              non-direct kills never charge, nothing banked while ready, the
#              busy rule, a new cycle keeps the gain, no Ultimate = no
#              charge, Soul Collector together, the unequipped control
#   lifecycle  all three in the three slots (both loadout orders), HUD EN /
#              DE / PL, no card, no build slot, no visual, never offered,
#              pause, travel, Restart builds everything fresh (no stacking),
#              RESULT freezes everything
#
# Summary: "TRAIT FORTUNE checks=N failures=M sections=K/7"; exit 1 on any
# failure or an incomplete section. All four persistence leases; in-memory
# profile stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/trait_fortune.gd
#
# Scripts that name autoloads (Player, RunState, the effect texts, the dialog
# helpers, the stat text, the hostile-source fixture) are reached through the
# running scene or loaded at RUNTIME after startup; this script preloads only
# pure scripts and annotates nothing that names one.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")
const TraitRuntime := preload("res://scripts/progression/passives/passive_trait_runtime.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const LuckRoll := preload("res://scripts/characters/luck_roll.gd")
const ChargeModel := preload("res://scripts/ultimates/ultimate_charge.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const STAT_TEXT_SCRIPT := "res://scripts/ui/menus/character_stat_text.gd"
const RUN_STATE_SCRIPT := "res://scripts/run/run_state.gd"
const EXPLICIT_SOURCE := "res://tests/fixtures/explicit_attack_source.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 28, "rules": 44, "ownership": 15, "gambler": 25, "purified": 32, "overdrive": 36,
	"lifecycle": 24}
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CHARACTER_IDS: Array[StringName] = [GUN, REAPER, SCATTER]
const GAMBLER := &"gambler"
const PURIFIED := &"purified_blood"
const OVERDRIVE := &"overdrive"
const FORTUNE: Array[StringName] = [GAMBLER, PURIFIED, OVERDRIVE]
const RESTLESS_DEAD := &"runs_completed_10"
const TWO_WAYS_HOME := &"forgotten_shelter_both_identities"
const SEASONED := &"survival_two_characters"
const ALL_THREE := [RESTLESS_DEAD, TWO_WAYS_HOME, SEASONED]
# Earlier traits used in combinations (and their achievements).
const GLASS := &"glass_cannon"
const DUNE_SURVIVOR := &"survival_victory"
const SECOND_WIND := &"second_wind"
const GRAVE_SURVIVOR := &"survival15_victory"
const SOUL := &"soul_collector"
const SOMEONE_WAS_HERE := &"forgotten_shelter_found"
const SLOTS := &"shared.passive_slots"
# Channel keys (independent literals).
const HP := &"max_hp"
const DAMAGE := &"weapon_damage"
const LUCK := &"luck"
const INFECTION := &"infection_rate"
const ULTIMATE := &"ultimate_charge"
# The Gunslinger's Ultimate and its recorded right.
const SUN_LANCE := &"sun_lance"
const SUN_LANCE_UNLOCK := &"ultimate.sun_lance"
# Independent expected numbers: character maxima and Luck (no purchase), the
# shipped run rules and the trait values.
const BASE_HP := {GUN: 100.0, REAPER: 110.0, SCATTER: 120.0}
const GAMBLER_HP := {GUN: 85.0, REAPER: 93.5, SCATTER: 102.0}
const BASE_LUCK := {GUN: 0.10, REAPER: 0.0, SCATTER: 0.0}
const GAMBLER_LUCK := {GUN: 0.60, REAPER: 0.50, SCATTER: 0.50}
const COIN_PERCENT := 5
const MEDKIT_PERCENT := 0.5
const TPS := 60
const INFECTION_SECONDS := 30.0
const SECOND_EPISODE_SECONDS := 27.0
const HIT_IMMUNITY := 2.0
const HIT_PENALTY := 5.0
const RATE := 0.70
const STEADY_PULSE_SCALE := 0.6
# Whole-tick boundaries at 60 Hz: the first tick that empties a 30 s
# countdown (TIME_EPSILON 0.0001), plain and at x0.70 (30 / (0.7 / 60) =
# 2571.43 -> 2572).
const PLAIN_EXPIRY_TICK := 1800
const PURIFIED_EXPIRY_TICK := 2572
# Ultimate charge: 90 s, 0.25 s per counted kill, at most 30 s from kills.
const CHARGE_SECONDS := 90.0
const KILL_SECONDS := 0.25
const OVERDRIVE_KILL_SECONDS := 0.3125
const KILL_CAP_SECONDS := 30.0
const PLAIN_CHARGE_TICKS := 5400
const OVERDRIVE_CHARGE_TICKS := 4320
const PLAIN_CAP_KILLS := 120
const OVERDRIVE_CAP_KILLS := 96
const PLAIN_TICKS_AFTER_CAP := 3600
const OVERDRIVE_TICKS_AFTER_CAP := 2880
# DamageSource kinds (numeric contract of combat_targeting_core.gd).
const KIND_NONE := 0
const KIND_PROJECTILE := 1
const KIND_PRIMARY_BLEED := 3
const KIND_ULTIMATE := 9
const KIND_PASSIVE := 12
const LETHAL := 1.0e7
const STRIKE := 500.0
const NOTE_EN := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
const GAMBLER_HP_ROW_EN := "-15% maximum health"
const GAMBLER_LUCK_ROW_EN := "+50% Luck (relative Coin and Medkit drop chance, added like Fortune; rewards and guaranteed drops unchanged)"
const PURIFIED_ROW_EN := "-30% infection countdown speed (extra infecting hits, immunity, Cures and other timers unchanged)"
const OVERDRIVE_ROW_EN := "+25% Ultimate charge from active combat time and direct weapon kills (0.3125 s instead of 0.25 s per kill); a full charge is still 90 s, at most 30 s of it from kills"
const ROWS_DE := ["+50 % Glück (relative Chance auf Münzen und Verbandskästen, addiert wie Fortuna; Belohnungen und garantierte Funde unverändert)",
	"-30 % Ablaufgeschwindigkeit des Infektionstimers (weitere infizierende Treffer, Immunität, Heilmittel und andere Timer unverändert)",
	"+25 % Ultimate-Ladung aus aktiver Kampfzeit und direkten Waffentötungen (0,3125 s statt 0,25 s pro Tötung); eine volle Ladung bleibt 90 s, davon höchstens 30 s aus Tötungen"]
const ROWS_PL := ["+50% szczęścia (względna szansa na monety i apteczki, dodawana jak Fortuna; nagrody i gwarantowane łupy bez zmian)",
	"-30% szybkości odliczania infekcji (kolejne zakażające trafienia, odporność, leki i inne liczniki bez zmian)",
	"+25% ładowania umiejętności ostatecznej z czasu aktywnej walki i bezpośrednich zabójstw bronią (0,3125 s zamiast 0,25 s za zabójstwo); pełne naładowanie to nadal 90 s, z czego najwyżej 30 s z zabójstw"]
const LUCK_MESSAGE := "{value}% Luck (relative Coin and Medkit drop chance, added like Fortune; rewards and guaranteed drops unchanged)"
const INFECTION_MESSAGE := "{value}% infection countdown speed (extra infecting hits, immunity, Cures and other timers unchanged)"
const ULTIMATE_MESSAGE := "{value}% Ultimate charge from active combat time and direct weapon kills ({kill} s instead of {base} s per kill); a full charge is still {charge} s, at most {cap} s of it from kills"
const NEW_MESSAGES := ["Gambler", "Purified Blood", "Overdrive", LUCK_MESSAGE, INFECTION_MESSAGE, ULTIMATE_MESSAGE,
	"{name}: +{percent}% Luck", "{name}: infection {percent}% slower", "{name}: +{percent}% Ultimate charge"]
const TRANSLATED_NAMES := {"de": ["Glücksspieler", "Gereinigtes Blut", "Overdrive"],
	"pl": ["Hazardzista", "Oczyszczona krew", "Przeładowanie"]}
const HUD_EN := ["Gambler: +50% Luck", "Purified Blood: infection 30% slower", "Overdrive: +25% Ultimate charge"]
const HUD_DE := ["Glücksspieler: +50 % Glück", "Gereinigtes Blut: Infektion 30 % langsamer", "Overdrive: +25 % Ultimate-Ladung"]
const HUD_PL := ["Hazardzista: +50% szczęścia", "Oczyszczona krew: infekcja wolniejsza o 30%",
	"Przeładowanie: +25% ładowania umiejętności ostatecznej"]
const RNG_HOLDERS := ["coins", "medkits", "cures", "resonance"]
# The real property path of each holder's RNG from the Arena.
const RNG_PATHS := {"coins": ["coins", "rng"], "medkits": ["medkits", "rng"], "cures": ["cures", "loot_rng"],
	"resonance": ["resonance", "model", "rng"]}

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
# Victims of the current arena (each at the next offset ring position).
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
	begin_section("ownership")
	await _test_ownership()
	end_section()
	begin_section("gambler")
	await _test_gambler()
	end_section()
	begin_section("purified")
	await _test_purified()
	end_section()
	begin_section("overdrive")
	await _test_overdrive()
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
	print("TRAIT FORTUNE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func tick() -> float:
	# One whole physics tick of the shipped 60 Hz loop.
	return 1.0 / float(TPS)


func fresh_state() -> RefCounted:
	# A real RunState with the default run rules (loaded at runtime).
	return (load(RUN_STATE_SCRIPT) as GDScript).new()


func fresh_profile(achievements: Array, equips: Dictionary = {}, slots: int = 1, unlocks: Array = []) -> bool:
	# A fresh in-memory profile: Skill Points, the given EARNED achievements,
	# recorded unlocks (an Ultimate right), optionally Shared Passive Slots II /
	# III (paid by the Gunslinger) and equips {character_id: [passive ids in
	# slot order]} through the service.
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	for achievement: Variant in achievements:
		gp.get_profile().grant_achievement(StringName(achievement))
	for unlock: Variant in unlocks:
		gp.get_profile().grant_unlock(StringName(unlock))
	var ok := true
	for index in range(slots - 1):
		ok = ok and bool(gp.purchase_shared_node(GUN, SLOTS).get("ok", false))
	for character_id: Variant in equips:
		var list: Array = equips[character_id]
		for slot in range(list.size()):
			ok = ok and bool(gp.equip_passive(StringName(character_id), slot, StringName(list[slot])).get("ok", false))
	return ok


func new_arena(character_index: int, ultimate: StringName = &"") -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character_index, ultimate)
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
	_clear_living(arena)
	root.gui_release_focus()
	kill_index = 0
	await physics(2)
	return arena


func _clear_living(arena: Node) -> void:
	# No living enemy is left from the first frames (an unattributed hit: never
	# a reward, never Ultimate charge), so the active-combat clock is idle.
	var container: Node = arena.get("enemies")
	if container == null:
		return
	for enemy in container.get_children():
		if enemy.get("is_dead") == false and enemy.has_method("take_hit"):
			enemy.call("take_hit", LETHAL)


func state_of(arena: Node) -> RefCounted:
	return arena.get("run_state")


func runtime_of(arena: Node) -> RefCounted:
	return (arena.get("player") as Node).get("trait_runtime")


func ultimates_of(arena: Node) -> Node:
	return arena.get("ultimates")


func charge_of(arena: Node) -> RefCounted:
	return ultimates_of(arena).get("charge")


func hud_text(arena: Node) -> String:
	arena.call("refresh_hud")
	return String((arena.hud.character_label as Label).text)


func infection_text(arena: Node) -> String:
	arena.call("refresh_hud")
	return String((arena.hud.get("infection_label") as Label).text)


func infection_bar(arena: Node) -> float:
	return float((arena.hud.get("infection_progress") as Range).value)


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
	# (coins.rng, medkits.rng, cures.loot_rng, resonance.model.rng)
	var result := {}
	for holder: String in RNG_HOLDERS:
		var value: Variant = arena
		for key: String in RNG_PATHS[holder]:
			value = (value as Object).get(key) if value is Object else null
		if value is RandomNumberGenerator:
			result[holder] = (value as RandomNumberGenerator).state
	return result


func decline_mutation(arena: Node) -> bool:
	# A real Cure heals an episode and may queue the identity choice. The next
	# real Arena frame opens it at its very start (nothing of that frame
	# advances: no clock, no countdown, no immunity) and the real modal declines
	# it with the offer's own token; the run must be PLAYING again, unpaused.
	# The transition is synchronous but the tree pause is applied later, so the
	# gate is the production acceptance guard (mutation modal active), not
	# SceneTree.paused.
	if not bool(arena.mutation.call("has_pending_choice")):
		return false
	arena.call("advance_frame", tick())
	if int(arena.get("flow_state")) != FLOW_MUTATION or not arena.mutation.is_modal_active():
		return false
	arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	return int(arena.get("flow_state")) == FLOW_PLAYING and not paused


func hostile(arena: Node, hp_damage: float, infects: bool) -> Node3D:
	# An explicit hostile source with a frozen profile, judged by the
	# production CombatController (tests/fixtures/explicit_attack_source.gd).
	var source: Node3D = (load(EXPLICIT_SOURCE) as GDScript).new()
	source.name = "FortuneStrike"
	source.call(&"configure_profile", hp_damage, infects, &"fortune_test_strike")
	arena.add_child(source)
	source.global_position = (arena.get("player") as Node3D).global_position + Vector3(1.0, 0.0, 0.0)
	return source


func judge(arena: Node, source: Node3D) -> bool:
	# THE production player judge; true for an ACCEPTED hit. The source is
	# released afterwards so no later physics step can touch the player.
	var accepted := bool(arena.combat.call("_try_contact_hit", source))
	source.queue_free()
	return accepted


func infect(arena: Node) -> bool:
	# One accepted infection-only hit through the production judge.
	state_of(arena).set("immunity_remaining", 0.0)
	return judge(arena, hostile(arena, 0.0, true))


func step_frames(arena: Node, count: int) -> void:
	# `count` exact whole run frames of one tick through the Arena's own frame
	# (synchronous: no engine frame runs in between).
	var step := tick()
	for index in range(count):
		arena.call("advance_frame", step)


func step_ultimate(arena: Node, count: int) -> void:
	# `count` exact whole PLAYING physics steps of the real UltimateController
	# (the Arena's physics order calls exactly this; synchronous).
	var controller := ultimates_of(arena)
	var step := tick()
	for index in range(count):
		controller.call("advance", step)


func result_cause(arena: Node) -> StringName:
	var details: Dictionary = arena.call("get_result_details")
	return StringName(details.get("cause", &""))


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


func has_problem(problems: PackedStringArray, text: String) -> bool:
	for problem in problems:
		if problem.contains(text):
			return true
	return false


func _trait_entry(id: StringName, extra: Dictionary) -> Dictionary:
	# A synthetic achievement-origin trait for the pure rules.
	var data := {"id": id, "origin": PassiveCatalog.achievement_origin(RESTLESS_DEAD), "name": "T", "description": "D",
		"icon": id, "category": &"utility"}
	data.merge(extra)
	return data


func hud_lines_found(arena: Node, lines: Array) -> int:
	var text := hud_text(arena)
	var found := 0
	for line: Variant in lines:
		if text.contains(String(line)):
			found += 1
	return found


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	# CHANGED CONTRACT (survival traits): three more entries follow the fortune
	# traits, which stay entries 16-18 (traits 10-12) in this exact order.
	check(FORTUNE == Contract.FORTUNE_TRAITS and PassiveCatalog.ids().slice(15, 18) == FORTUNE
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_FORTUNE_TRAITS)
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_SURVIVAL_TRAITS)
		and Contract.PASSIVES_BEFORE_SURVIVAL_TRAITS.slice(15) == FORTUNE
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids().size() == 21
		and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES and PassiveCatalog.trait_ids().slice(9, 12) == FORTUNE
		and Contract.has_prefix(PassiveCatalog.trait_ids(), Contract.TRAITS_BEFORE_FORTUNE_TRAITS)
		and PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES,
		"Gambler, Purified Blood, Overdrive after the fifteen earlier entries (entries 16-18 of 21, traits 10-12 of 15)")
	var cards: Array[StringName] = []
	for definition: Variant in UpgradeCatalog.passive_cards():
		cards.append(StringName((definition as Object).get("passive_id")))
	check(cards == Contract.AUTOMATIC_PASSIVES and cards.size() == 6, "still exactly six passive cards (the fortune traits add none)")
	var achievements := {GAMBLER: RESTLESS_DEAD, PURIFIED: TWO_WAYS_HOME, OVERDRIVE: SEASONED}
	var categories := {GAMBLER: &"utility", PURIFIED: &"defensive", OVERDRIVE: &"utility"}
	var names := {GAMBLER: "Gambler", PURIFIED: "Purified Blood", OVERDRIVE: "Overdrive"}
	# The catalog stores neutral keys: the exact stable name keys, English via en.po.
	var name_keys := {GAMBLER: "king.gambler", PURIFIED: "king.purified_blood", OVERDRIVE: "king.overdrive"}
	for trait_id in FORTUNE:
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
	var gambler := TraitSet.sanitize_modifiers(PassiveCatalog.entry(GAMBLER).get("modifiers", {}))
	check(gambler.size() == 2 and float(gambler.get(LUCK, 0.0)) == Contract.GAMBLER_LUCK and near(float(gambler.get(LUCK, 0.0)), 0.50)
		and float(gambler.get(HP, 0.0)) == Contract.GAMBLER_MAX_HP and near(float(gambler.get(HP, 0.0)), -0.15)
		and not PassiveCatalog.entry(GAMBLER).has("condition") and not PassiveCatalog.entry(GAMBLER).has("effect"),
		"Gambler: exactly +0.50 relative Luck and -0.15 maximum health, nothing else")
	var purified := TraitSet.sanitize_modifiers(PassiveCatalog.entry(PURIFIED).get("modifiers", {}))
	check(purified.size() == 1 and near(float(purified.get(INFECTION, 0.0)), -0.30)
		and near(1.0 + float(purified.get(INFECTION, 0.0)), Contract.PURIFIED_BLOOD_RATE)
		and not PassiveCatalog.entry(PURIFIED).has("condition") and not PassiveCatalog.entry(PURIFIED).has("effect"),
		"Purified Blood: exactly a 0.70 countdown rate, nothing else")
	var overdrive := TraitSet.sanitize_modifiers(PassiveCatalog.entry(OVERDRIVE).get("modifiers", {}))
	check(overdrive.size() == 1 and float(overdrive.get(ULTIMATE, 0.0)) == 0.25
		and 1.0 + float(overdrive.get(ULTIMATE, 0.0)) == Contract.OVERDRIVE_GAIN
		and not PassiveCatalog.entry(OVERDRIVE).has("condition") and not PassiveCatalog.entry(OVERDRIVE).has("effect"),
		"Overdrive: exactly x1.25 Ultimate charge gain, nothing else")
	check(PassiveTraits.validate(PassiveCatalog.PASSIVES).is_empty(), "the live catalog validates")
	var icon_script: Script = load(ICON_SCRIPT)
	var maps: Dictionary = icon_script.get_script_constant_map().get("MAPS", {})
	for trait_id in FORTUNE:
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
	check(String(Effect.call("base_text", GAMBLER)) == NOTE_EN + "\n" + GAMBLER_HP_ROW_EN + "\n" + GAMBLER_LUCK_ROW_EN,
		"Gambler: exact EN effect text (health row first, channel order; no weapon note)")
	check(String(Effect.call("base_text", PURIFIED)) == NOTE_EN + "\n" + PURIFIED_ROW_EN, "Purified Blood: exact EN effect text")
	check(String(Effect.call("base_text", OVERDRIVE)) == NOTE_EN + "\n" + OVERDRIVE_ROW_EN,
		"Overdrive: exact EN effect text with 0.3125 s per kill and the 90 s / 30 s limits")
	check(String(Modal.call("card_name", GAMBLER)) == "Gambler (trait)" and String(Modal.call("card_name", OVERDRIVE)) == "Overdrive (trait)"
		and int(Effect.call("max_rank", GAMBLER)) == 0 and int(Effect.call("max_rank", PURIFIED)) == 0
		and int(Effect.call("max_rank", OVERDRIVE)) == 0, "the dialog marks the traits; no run ranks")
	gl.set_locale_now("de")
	check(String(Effect.call("base_text", GAMBLER)).contains(String(ROWS_DE[0]))
		and String(Effect.call("base_text", PURIFIED)).contains(String(ROWS_DE[1]))
		and String(Effect.call("base_text", OVERDRIVE)).contains(String(ROWS_DE[2])), "DE: exact translated rows (decimal comma)")
	gl.set_locale_now("pl")
	check(String(Effect.call("base_text", GAMBLER)).contains(String(ROWS_PL[0]))
		and String(Effect.call("base_text", PURIFIED)).contains(String(ROWS_PL[1]))
		and String(Effect.call("base_text", OVERDRIVE)).contains(String(ROWS_PL[2])), "PL: exact translated rows (decimal comma)")
	gl.set_locale_now("en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders;
	# the catalog's description keys too; the name keys carry the exact
	# DE / PL names.
	var catalogs := _po_catalogs()
	var name_key_list := ["king.gambler", "king.purified_blood", "king.overdrive"]
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message: String in NEW_MESSAGES:
			present = present and _po_has(catalogs, language, message)
		for trait_id in FORTUNE:
			present = present and _po_key(catalogs, language, PassiveCatalog.description(trait_id))
		if TRANSLATED_NAMES.has(language):
			var translated: Array = TRANSLATED_NAMES[language]
			var language_catalog: Dictionary = catalogs.get(language, {})
			for index in range(3):
				present = present and String(language_catalog.get("\u0004" + String(name_key_list[index]), "")) == String(translated[index])
		check(present, "%s.po carries every new fortune message (names translated in DE / PL)" % language)
	# CHANGED CONTRACT (survival traits): Heavyweight follows Purified Blood in
	# Defensive (the fortune result an exact prefix); Utility is unchanged.
	check(PassiveCatalog.in_category(&"defensive") == Contract.DEFENSIVE
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), [&"scrap_guardians", &"iron_skin", &"vampirism", SECOND_WIND, PURIFIED])
		and Contract.DEFENSIVE_BEFORE_SURVIVAL_TRAITS == [&"scrap_guardians", &"iron_skin", &"vampirism", SECOND_WIND, PURIFIED]
		and PassiveCatalog.in_category(&"defensive")[4] == PURIFIED
		and PassiveCatalog.in_category(&"utility") == [&"momentum", SOUL, GAMBLER, OVERDRIVE]
		and PassiveCatalog.in_category(&"utility") == Contract.UTILITY
		and PassiveCatalog.in_category(&"offensive") == Contract.OFFENSIVE,
		"filters: Defensive has Purified Blood fifth; Utility Momentum, Soul Collector, Gambler, Overdrive; Offensive per contract")
	var counted := {}
	for target: StringName in [&"", &"offensive", &"defensive", &"utility"]:
		counted[target] = PassiveCatalog.in_category(target).size()
	check(counted == Contract.FILTER_COUNTS and counted == {&"": 21, &"offensive": 11, &"defensive": 6, &"utility": 4}
		and Contract.FILTER_COUNTS_BEFORE_SURVIVAL_TRAITS == {&"": 18, &"offensive": 9, &"defensive": 5, &"utility": 4},
		"filter members 21 / 11 / 6 / 4 (18 / 9 / 5 / 4 before the survival traits)")
	# Source messages are neutral keys; their English (en.po) is compared.
	var sources := _en_list(Effect.call("source_messages"))
	var catalog_english := _en_list(PassiveCatalog.source_messages())
	check(sources.has(LUCK_MESSAGE) and sources.has(INFECTION_MESSAGE) and sources.has(ULTIMATE_MESSAGE)
		and catalog_english.has("Gambler") and catalog_english.has("Purified Blood")
		and catalog_english.has("Overdrive"),
		"the three channel messages and the names are source messages")


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	_test_trait_set_rules()
	_test_build_and_luck_rules()
	_test_charge_model()
	_test_countdown_model()


func _test_trait_set_rules() -> void:
	check(TraitSet.CHANNELS.slice(7) == [LUCK, INFECTION, ULTIMATE] and TraitSet.POINT_CHANNELS.has(LUCK)
		and not TraitSet.POINT_CHANNELS.has(INFECTION) and not TraitSet.POINT_CHANNELS.has(ULTIMATE),
		"three appended channels: luck is points, the two rates are relative")
	var gambler := PassiveTraits.run_set([GAMBLER])
	check(near(gambler.sum(LUCK), 0.50) and gambler.luck_points() == gambler.sum(LUCK) and gambler.factor(LUCK) == 1.0
		and near(gambler.apply(LUCK, 0.10), 0.60) and near(gambler.factor(HP), 0.85)
		and gambler.infection_countdown_rate() == 1.0 and gambler.ultimate_charge_factor() == 1.0 and gambler.run_xp_bonus() == 0.0,
		"Gambler: +0.50 Luck POINTS (never a factor), x0.85 maximum health, nothing else")
	var purified := PassiveTraits.run_set([PURIFIED])
	check(near(purified.infection_countdown_rate(), Contract.PURIFIED_BLOOD_RATE) and near(purified.factor(INFECTION), RATE)
		and purified.luck_points() == 0.0 and purified.ultimate_charge_factor() == 1.0 and purified.factor(HP) == 1.0
		and not purified.is_neutral(), "Purified Blood: countdown x0.70 only")
	var overdrive := PassiveTraits.run_set([OVERDRIVE])
	check(overdrive.ultimate_charge_factor() == Contract.OVERDRIVE_GAIN and overdrive.ultimate_charge_factor() == 1.25
		and overdrive.infection_countdown_rate() == 1.0 and overdrive.luck_points() == 0.0 and overdrive.factor(HP) == 1.0,
		"Overdrive: charge gain exactly x1.25, nothing else")
	var forward := PassiveTraits.run_set([GAMBLER, PURIFIED, OVERDRIVE])
	var backward := PassiveTraits.run_set([OVERDRIVE, PURIFIED, GAMBLER])
	check(forward.ids() == FORTUNE and backward.ids() == [OVERDRIVE, PURIFIED, GAMBLER]
		and forward.luck_points() == backward.luck_points() and near(forward.luck_points(), 0.50)
		and forward.infection_countdown_rate() == backward.infection_countdown_rate()
		and forward.ultimate_charge_factor() == backward.ultimate_charge_factor() and forward.ultimate_charge_factor() == 1.25
		and forward.factor(HP) == backward.factor(HP) and near(forward.factor(HP), 0.85),
		"all three together: the same values in either loadout order")
	var glass := PassiveTraits.run_set([GLASS, GAMBLER])
	var glass_back := PassiveTraits.run_set([GAMBLER, GLASS])
	check(near(glass.factor(HP), 0.60) and glass.factor(HP) == glass_back.factor(HP) and near(glass.factor(DAMAGE), 1.30)
		and near(glass.luck_points(), 0.50), "Glass Cannon + Gambler: -0.25 and -0.15 add to x0.60 (never 0.75 x 0.85), either order")
	var table := [
		_trait_entry(&"slow_a", {"modifiers": {INFECTION: -0.30}}),
		_trait_entry(&"slow_b", {"modifiers": {INFECTION: -0.30}}),
		_trait_entry(&"slow_c", {"modifiers": {INFECTION: -0.50}}),
		_trait_entry(&"fast_bad", {"modifiers": {INFECTION: 0.20}}),
		_trait_entry(&"charge_a", {"modifiers": {ULTIMATE: 1.0}}),
		_trait_entry(&"charge_b", {"modifiers": {ULTIMATE: 1.0}}),
		_trait_entry(&"charge_c", {"modifiers": {ULTIMATE: 1.0}}),
		_trait_entry(&"charge_bad", {"modifiers": {ULTIMATE: -0.20}}),
		_trait_entry(&"luck_a", {"modifiers": {LUCK: 0.50}}),
		_trait_entry(&"luck_b", {"modifiers": {LUCK: 0.50}}),
		_trait_entry(&"luck_bad", {"modifiers": {LUCK: -0.40}}),
	]
	check(near(PassiveTraits.build_set(table, [&"slow_a", &"slow_b"]).infection_countdown_rate(), 0.40)
		and near(PassiveTraits.build_set(table, [&"slow_b", &"slow_a"]).infection_countdown_rate(), 0.40),
		"two -0.30 rates ADD to x0.40 (never 0.7 x 0.7), either order")
	check(PassiveTraits.build_set(table, [&"slow_a", &"slow_b", &"slow_c"]).infection_countdown_rate() == TraitSet.MIN_FACTOR
		and TraitSet.MIN_FACTOR == 0.25, "a -1.10 sum clamps the countdown to x0.25")
	check(PassiveTraits.build_set(table, [&"fast_bad"]).infection_countdown_rate() == 1.0
		and near(PassiveTraits.build_set(table, [&"slow_a", &"fast_bad"]).infection_countdown_rate(), 0.90),
		"a positive rate never speeds the countdown up (x1.0); it only offsets another slow-down (-0.30 + 0.20 = x0.90)")
	check(PassiveTraits.build_set(table, [&"charge_a", &"charge_b", &"charge_c"]).ultimate_charge_factor() == TraitSet.MAX_FACTOR
		and PassiveTraits.build_set(table, [&"charge_bad"]).ultimate_charge_factor() == 1.0,
		"the charge gain clamps at x3.0 and a negative value never slows the charge (x1.0)")
	check(PassiveTraits.build_set(table, [&"luck_a", &"luck_b"]).luck_points() == 1.0
		and PassiveTraits.build_set(table, [&"luck_bad"]).luck_points() == 0.0
		and near(PassiveTraits.build_set(table, [&"luck_a", &"luck_bad"]).luck_points(), 0.10),
		"Luck points ADD (0.5 + 0.5 = 1.0, 0.5 - 0.4 = 0.1); a negative sum never lowers Luck (0.0)")
	var problems := PassiveTraits.validate(table)
	check(has_problem(problems, "fast_bad: modifier infection_rate must be negative")
		and has_problem(problems, "charge_bad: modifier ultimate_charge must be positive")
		and has_problem(problems, "luck_bad: modifier luck must be positive"),
		"validate() reports each wrong sign")
	check(not has_problem(problems, "slow_a") and not has_problem(problems, "charge_a") and not has_problem(problems, "luck_a"),
		"validate() accepts the well-formed entries")
	check(TraitSet.sanitize_condition({"kind": &"low_health", "channel": LUCK, "value": 0.5, "below_health": 0.3}).is_empty()
		and not TraitSet.sanitize_condition({"kind": &"low_health", "channel": INFECTION, "value": -0.3, "below_health": 0.3}).is_empty(),
		"luck is a point channel (never conditional); the relative countdown channel may be")
	var runtime := TraitRuntime.new(PassiveTraits.run_set([GAMBLER, PURIFIED, OVERDRIVE]))
	var entries: Array[Dictionary] = runtime.hud_entries(50.0, 100.0)
	var kinds: Array = entries.map(func(entry: Dictionary) -> StringName: return StringName(entry.get("kind", &"")))
	check(kinds == [&"luck", &"infection_slow", &"ultimate_charge"] and near(float(entries[0].get("bonus", 0.0)), 0.50)
		and near(float(entries[1].get("bonus", 0.0)), 0.30) and near(float(entries[2].get("bonus", 0.0)), 0.25)
		and bool(entries[0].get("active", false)) and bool(entries[1].get("active", false)) and bool(entries[2].get("active", false)),
		"HUD entries: Luck +0.50, countdown 0.30 slower, charge +0.25 (loadout order, always active)")
	check(near(runtime.walk_factor(50.0, 100.0), 1.0) and runtime.weapon_damage_factor(50.0, 100.0) == 1.0
		and runtime.attack_rate_factor(50.0, 100.0) == 1.0 and runtime.armour_points() == 0.0 and not runtime.has_kill_heal(),
		"the fortune traits touch no walking, damage, attack rate, armour or kill counter")


func _test_build_and_luck_rules() -> void:
	var gun_block := {"base_max_hp": 100.0, "base_walk_speed": 8.0, "base_armour": 0.0, "base_luck": 0.10}
	var bare := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [], gun_block)
	var with_gambler := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [GAMBLER], gun_block)
	check(bare.run_luck() == bare.luck() and near(bare.run_luck(), 0.10) and near(with_gambler.run_luck(), 0.60)
		and near(with_gambler.luck(), 0.10) and near(with_gambler.run_max_hp(), 85.0) and with_gambler.max_hp() == 100.0,
		"run_luck: base 0.10 + 0.50 = 0.60 (luck() keeps the tree value); run maximum 85 of 100")
	var stats: Dictionary = with_gambler.character_stats()
	check(near(float(stats.get("luck", 0.0)), 0.60) and near(float(stats.get("luck_tree", 0.0)), 0.10)
		and near(float(stats.get("max_hp", 0.0)), 85.0) and near(float(stats.get("max_hp_tree", 0.0)), 100.0)
		and float((bare.character_stats() as Dictionary).get("luck", -1.0)) == float((bare.character_stats() as Dictionary).get("luck_tree", -2.0)),
		"the preview keys: luck 0.60 / luck_tree 0.10, max_hp 85 / max_hp_tree 100 (equal without the trait)")
	var fortune_block := gun_block.duplicate()
	fortune_block["fortune"] = 0.30
	var fortune_three := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [GAMBLER], fortune_block)
	check(near(fortune_three.run_luck(), 0.90) and near(fortune_three.luck(), 0.40),
		"Fortune III convention: 0.10 + 0.30 + 0.50 = 0.90 (added, never multiplied)")
	var cap_cases := [[3.5, 4.0], [3.6, 4.0], [4.0, 4.0], [3.0, 3.5]]
	var cap_ok := true
	for case: Array in cap_cases:
		var block := {"base_max_hp": 100.0, "base_walk_speed": 8.0, "base_armour": 0.0, "base_luck": float(case[0])}
		var capped := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [GAMBLER], block)
		var plain := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [], block)
		cap_ok = cap_ok and near(capped.run_luck(), float(case[1])) and capped.run_luck() <= Contract.LUCK_CAP \
			and plain.run_luck() == plain.luck()
	check(cap_ok, "the Luck cap 4.0 holds: 3.5 -> 4.0, 3.6 -> 4.0 (never 4.1), 4.0 -> 4.0, 3.0 -> 3.5")
	var other := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {&"passive_slots": 3}, [PURIFIED, OVERDRIVE], gun_block)
	check(other.equipped_passives() == [PURIFIED, OVERDRIVE] and other.run_luck() == bare.run_luck()
		and other.run_max_hp() == bare.run_max_hp()
		and other.run_armour() == bare.run_armour() and other.run_walk_effective() == bare.run_walk_effective(),
		"Purified Blood and Overdrive change no run stat (bit-exact)")
	var generator := RandomNumberGenerator.new()
	generator.seed = 9001
	var twin := RandomNumberGenerator.new()
	twin.seed = 9001
	LuckRoll.roll(generator, COIN_PERCENT, 0.60)
	twin.randf()
	LuckRoll.roll_fraction(generator, MEDKIT_PERCENT, 0.60)
	twin.randf()
	check(generator.state == twin.state, "Gambler's Luck: still exactly one draw per Coin roll and per Medkit roll")
	check(near(LuckRoll.chance(float(COIN_PERCENT), 0.60), 0.08) and near(LuckRoll.chance(float(COIN_PERCENT), 0.10), 0.055)
		and near(LuckRoll.chance(MEDKIT_PERCENT, 0.60), 0.008) and near(LuckRoll.chance(float(COIN_PERCENT), 0.50), 0.075),
		"chances: Coins 5.5 -> 8.0 per cent (Gunslinger), 7.5 (base 0); Medkits 0.8 per cent")


func _test_charge_model() -> void:
	var plain := ChargeModel.new()
	check(plain.gain == 1.0 and plain.kill_seconds() == KILL_SECONDS and not plain.is_gain_bound(),
		"an unbound charge: gain 1.0, 0.25 s per kill")
	var boosted := ChargeModel.new()
	check(boosted.bind_gain(Contract.OVERDRIVE_GAIN) and boosted.gain == 1.25 and boosted.kill_seconds() == OVERDRIVE_KILL_SECONDS
		and boosted.kill_seconds() == Contract.OVERDRIVE_KILL_SECONDS and not boosted.bind_gain(2.0) and boosted.gain == 1.25,
		"bind once: x1.25, exactly 0.3125 s per kill; a second bind is refused")
	var touched := ChargeModel.new()
	touched.add_active_time(0.1)
	check(not touched.bind_gain(1.25) and touched.gain == 1.0, "a charge with progress is never re-scaled (bind refused)")
	var invalid := ChargeModel.new()
	var low := ChargeModel.new()
	var high := ChargeModel.new()
	check(invalid.bind_gain(NAN) and invalid.gain == 1.0 and low.bind_gain(0.5) and low.gain == 1.0
		and high.bind_gain(5.0) and high.gain == ChargeModel.MAX_GAIN and ChargeModel.MAX_GAIN == 3.0,
		"invalid gain = 1.0; never below 1.0, never above 3.0")
	for index in range(OVERDRIVE_CAP_KILLS - 1):
		boosted.add_kill()
	check(boosted.kill_progress == 29.6875 and boosted.kills_counted == 95, "95 counted kills: exactly 29.6875 s")
	check(boosted.add_kill() and boosted.kill_progress == KILL_CAP_SECONDS and boosted.kills_counted == OVERDRIVE_CAP_KILLS,
		"the 96th kill reaches exactly the 30 s kill cap")
	check(not boosted.add_kill() and boosted.kill_progress == KILL_CAP_SECONDS and boosted.kills_over_cap == 1,
		"the 97th kill is over the cap (30 s kept, nothing banked)")
	for index in range(PLAIN_CAP_KILLS - 1):
		plain.add_kill()
	check(plain.kill_progress == 29.75 and plain.add_kill() and plain.kill_progress == KILL_CAP_SECONDS
		and not plain.add_kill() and plain.kills_over_cap == 1, "without Overdrive: 119 -> 29.75 s, the 120th reaches 30 s, the 121st is over")
	var timed := ChargeModel.new()
	timed.bind_gain(1.25)
	var completed_early := false
	for index in range(OVERDRIVE_CHARGE_TICKS - 1):
		completed_early = completed_early or timed.add_active_time(tick())
	check(not completed_early and not timed.is_ready() and near(timed.time_progress, 4319.0 / 60.0 * 1.25, 1e-9),
		"4319 active ticks at x1.25: not ready yet")
	check(timed.add_active_time(tick()) and timed.is_ready() and timed.charges_completed == 1 and near(timed.ratio(), 1.0, 1e-9),
		"the 4320th tick (72 s) completes the 90 s charge")
	var slow := ChargeModel.new()
	var slow_early := false
	for index in range(PLAIN_CHARGE_TICKS - 1):
		slow_early = slow_early or slow.add_active_time(tick())
	check(not slow_early and not slow.is_ready() and slow.add_active_time(tick()) and slow.is_ready(),
		"without Overdrive: 5399 ticks not ready, the 5400th (90 s) completes")
	var mixed := ChargeModel.new()
	mixed.bind_gain(1.25)
	for index in range(OVERDRIVE_CAP_KILLS):
		mixed.add_kill()
	var mixed_early := false
	for index in range(OVERDRIVE_TICKS_AFTER_CAP - 1):
		mixed_early = mixed_early or mixed.add_active_time(tick())
	check(not mixed_early and not mixed.is_ready() and mixed.add_active_time(tick()) and mixed.is_ready(),
		"96 kills (30 s) + 2879 ticks not ready; the 2880th tick (48 s) completes")
	var ready_time := timed.time_progress
	check(not timed.add_kill() and not timed.add_active_time(tick()) and timed.time_progress == ready_time
		and near(timed.time_progress, CHARGE_SECONDS, 1e-9) and timed.progress_seconds() <= CHARGE_SECONDS
		and timed.kill_progress == 0.0, "while ready nothing is banked (90 s cap, one charge)")
	check(timed.consume() and timed.time_progress == 0.0 and timed.kill_progress == 0.0 and timed.gain == 1.25
		and not timed.bind_gain(1.25) and timed.gain == 1.25, "consume: a new cycle from zero with the SAME gain (never re-bound, never stacked)")


func _test_countdown_model() -> void:
	var state := fresh_state()
	check(bool(state.call("bind_infection_countdown_rate", RATE)) and near(float(state.get("infection_countdown_rate")), RATE)
		and not bool(state.call("bind_infection_countdown_rate", 0.5)) and near(float(state.get("infection_countdown_rate")), RATE),
		"bind once: x0.70; a second bind is refused")
	var late := fresh_state()
	late.call("register_hit")
	check(not bool(late.call("bind_infection_countdown_rate", RATE)) and float(late.get("infection_countdown_rate")) == 1.0,
		"after an infection the rate can never be bound")
	var bad := fresh_state()
	var above := fresh_state()
	var below := fresh_state()
	check(bool(bad.call("bind_infection_countdown_rate", NAN)) and float(bad.get("infection_countdown_rate")) == 1.0
		and bool(above.call("bind_infection_countdown_rate", 1.5)) and float(above.get("infection_countdown_rate")) == 1.0
		and bool(below.call("bind_infection_countdown_rate", 0.1)) and float(below.get("infection_countdown_rate")) == 0.25,
		"invalid = 1.0; never above 1.0 (no speed-up), never below 0.25")
	check(StringName(state.call("register_hit")) == &"infected" and float(state.get("infection_remaining")) == INFECTION_SECONDS
		and float(state.get("immunity_remaining")) == HIT_IMMUNITY, "the model infects at the full 30 s start (the rate never shortens it)")
	state.call("advance", tick(), 0.5 * tick())
	check(near(float(state.get("infection_remaining")), INFECTION_SECONDS - 0.5 * tick() * RATE, 1e-12)
		and near(float(state.get("immunity_remaining")), HIT_IMMUNITY - tick(), 1e-12),
		"a supplied split (half a tick): the countdown loses split x 0.70, immunity the whole tick")
	var before := float(state.get("infection_remaining"))
	state.call("advance", tick(), 2.0 * tick())
	check(near(before - float(state.get("infection_remaining")), tick() * RATE, 1e-12),
		"an out-of-range split falls back to the whole tick, still x0.70")
	state.set("immunity_remaining", 0.0)
	before = float(state.get("infection_remaining"))
	check(StringName(state.call("register_hit")) == &"worsened" and near(before - float(state.get("infection_remaining")), HIT_PENALTY, 1e-12),
		"the discrete extra-hit penalty stays exactly 5 s")
	var unbound := fresh_state()
	var neutral := fresh_state()
	neutral.call("bind_infection_countdown_rate", 1.0)
	unbound.call("register_hit")
	neutral.call("register_hit")
	for delta: float in [0.1 + 0.2, tick(), 0.0123456789, 1.0 / 3.0]:
		unbound.call("advance", delta)
		neutral.call("advance", delta)
	var reference := INFECTION_SECONDS
	for delta: float in [0.1 + 0.2, tick(), 0.0123456789, 1.0 / 3.0]:
		reference = maxf(0.0, reference - delta)
	check(float(unbound.get("infection_remaining")) == reference and float(neutral.get("infection_remaining")) == reference,
		"without the trait (unbound or bound 1.0) the countdown is bit-exact")
	var edge := fresh_state()
	edge.call("bind_infection_countdown_rate", RATE)
	edge.call("register_hit")
	edge.set("infection_remaining", 10.0 * tick() * RATE)
	for index in range(9):
		edge.call("advance", tick())
	check(not bool(edge.get("expired")) and bool(edge.call("is_infected")), "ten ticks of x0.70 countdown left: alive after nine")
	edge.call("advance", tick())
	check(bool(edge.get("expired")) and StringName(edge.get("defeat_reason")) == &"infection", "the tenth whole tick expires it")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	var profile := ProfileData.create(ProfileOwner.local_owner())
	var none := true
	for trait_id in FORTUNE:
		none = none and not PassiveRules.is_owned(profile, trait_id)
	check(none, "a fresh profile owns no fortune trait")
	check(profile.grant_achievement(RESTLESS_DEAD) and PassiveRules.is_owned(profile, GAMBLER)
		and not PassiveRules.is_owned(profile, PURIFIED) and not PassiveRules.is_owned(profile, OVERDRIVE),
		"Restless Dead owns exactly Gambler")
	profile.grant_achievement(TWO_WAYS_HOME)
	profile.grant_achievement(SEASONED)
	check(PassiveRules.owned_passives(profile) == FORTUNE, "exactly the three fortune traits, catalog order")
	profile.revision = 1
	var decoded: Variant = ProfileCodec.decode(ProfileCodec.encode(profile), ProfileOwner.local_owner())
	var loaded: ProfileData = decoded.profile if int(decoded.status) == ProfileCodec.Status.OK else null
	check(loaded != null and PassiveRules.owned_passives(loaded) == FORTUNE,
		"a stored save with the achievements owns all three at once (retroactive)")
	profile.economy.credit_units(REAPER, 20 * 1800)
	check(bool(SharedRules.purchase(profile, REAPER, &"shared.cure_capacity").ok) and bool(SharedRules.respec(profile).ok)
		and PassiveRules.owned_passives(profile) == FORTUNE, "a shared purchase + respec removes nothing (permanent)")
	check(await fresh_profile(ALL_THREE), "all three earned on a service profile")
	var auto_equipped := false
	for character_id in CHARACTER_IDS:
		auto_equipped = auto_equipped or not (gp.get_run_passives(character_id) as Array).is_empty()
	check(not auto_equipped, "earning them equips nothing for any character")
	var plain_views := {}
	for character_id in CHARACTER_IDS:
		plain_views[character_id] = gp.get_character_stat_view(character_id)
	for trait_id in [PURIFIED, OVERDRIVE]:
		var every := true
		var preview_same := true
		for character_id in CHARACTER_IDS:
			every = every and bool(gp.equip_passive(character_id, 0, trait_id).ok) and gp.get_run_passives(character_id) == [trait_id]
			var view: Dictionary = gp.get_character_stat_view(character_id)
			var plain_view: Dictionary = plain_views[character_id]
			for key: String in ["max_hp", "armour", "walk_effective", "luck"]:
				preview_same = preview_same and float(view.get(key, -1.0)) == float(plain_view.get(key, -2.0))
		check(every and preview_same, "%s: every character equips it in the free slot; the stat preview is unchanged" % trait_id)
	var gambler_every := true
	var gambler_preview := true
	for character_id in CHARACTER_IDS:
		gambler_every = gambler_every and bool(gp.equip_passive(character_id, 0, GAMBLER).ok) \
			and gp.get_run_passives(character_id) == [GAMBLER]
		var view: Dictionary = gp.get_character_stat_view(character_id)
		gambler_preview = gambler_preview and near(float(view.get("max_hp", 0.0)), float(GAMBLER_HP[character_id])) \
			and near(float(view.get("max_hp_tree", 0.0)), float(BASE_HP[character_id])) \
			and near(float(view.get("luck", -1.0)), float(GAMBLER_LUCK[character_id])) \
			and near(float(view.get("luck_tree", -1.0)), float(BASE_LUCK[character_id]))
	check(gambler_every and gambler_preview,
		"Gambler: every character equips it; the preview shows 85 / 93.5 / 102 HP and Luck +0.60 / +0.50 / +0.50")
	var StatText: Script = load(STAT_TEXT_SCRIPT)
	var lines: PackedStringArray = StatText.call("lines", gp.get_character_stat_view(GUN))
	check(lines.has("Health: 85 HP (base 100 HP)")
		and lines.has("Luck: +60% Coin and Medkit drop chance (relative, base +10%)"),
		"the Gunslinger's stat text: 85 HP (base 100) and Luck +60 (base +10)")
	var reaper_lines: PackedStringArray = StatText.call("lines", gp.get_character_stat_view(REAPER))
	check(reaper_lines.has("Luck: +50% Coin and Medkit drop chance (relative, base +0%)"),
		"the Reaper's stat text: Luck +50 from a base of 0")
	var build: RefCounted = gp.capture_run_build(GUN)
	var frozen_set: RefCounted = build.call("traits")
	check(frozen_set.call("ids") == [GAMBLER] and near(float(build.call("run_luck")), 0.60)
		and near(float(build.call("run_max_hp")), 85.0), "the frozen build: Gambler, Luck 0.60, 85 HP")
	check(bool(gp.equip_passive(GUN, 0, PURIFIED).ok) and frozen_set.call("ids") == [GAMBLER]
		and near(float(build.call("run_luck")), 0.60) and float(frozen_set.call("infection_countdown_rate")) == 1.0,
		"a later loadout change never reaches the frozen build (no live profile read)")
	var repeat: Dictionary = gp.equip_passive(GUN, 0, PURIFIED)
	check(not bool(repeat.ok) and StringName(repeat.reason) == PassiveRules.REASON_UNCHANGED and gp.get_run_passives(GUN) == [PURIFIED],
		"re-equipping Purified Blood in the same slot is denied (unchanged)")


# ---------------------------------------------------------------- gambler --

func _test_gambler() -> void:
	check(await fresh_profile([RESTLESS_DEAD], {GUN: [GAMBLER], REAPER: [GAMBLER], SCATTER: [GAMBLER]}),
		"Gambler equipped by every character")
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the Gambler arena composed" % character_id):
			continue
		var state := state_of(arena)
		check(near(float(state.get("max_hp")), float(GAMBLER_HP[character_id])) and float(state.get("hp")) == float(state.get("max_hp")),
			"%s: the run starts full at the bound maximum %s" % [character_id, str(GAMBLER_HP[character_id])])
		check(near(float(state.call("get_luck_bonus")), float(GAMBLER_LUCK[character_id]))
			and near(float(arena.coins.get("luck_bonus")), float(GAMBLER_LUCK[character_id]))
			and near(float(arena.medkits.get("luck_bonus")), float(GAMBLER_LUCK[character_id])),
			"%s: RunState, Coin and Medkit controllers all read Luck %s" % [character_id, str(GAMBLER_LUCK[character_id])])
	var gun: Node = await new_arena(0)
	if not require(gun != null, "the Gunslinger Gambler arena composed"):
		return
	check(hud_text(gun).contains(String(HUD_EN[0])), "HUD: 'Gambler: +50% Luck'")
	check((gun.passives as Node).get_child_count() == 0 and ((gun.passives as Node).call("owned_visuals") as Array).is_empty(),
		"no effect, view or orbit visual")
	check(near(LuckRoll.chance(float(COIN_PERCENT), float(gun.coins.get("luck_bonus"))), 0.08)
		and near(LuckRoll.chance(MEDKIT_PERCENT, float(gun.medkits.get("luck_bonus"))), 0.008),
		"the real controllers roll 8 per cent Coins and 0.8 per cent Medkits")
	var rolls_before := int(gun.coins.get("rolls"))
	check(kill_many(gun, KIND_PROJECTILE, 40) == 40, "40 real weapon kills")
	var gambler_rng := rng_states(gun)
	var gambler_rolls := [int(gun.coins.get("rolls")) - rolls_before, int(gun.medkits.get("rolls"))]
	check(int(gambler_rolls[0]) == 40 and gambler_rng.size() == RNG_HOLDERS.size(), "one Coin roll per kill; every reward stream found")
	gl.set_locale_now("de")
	check(hud_text(gun).contains(String(HUD_DE[0])), "DE HUD: 'Glücksspieler: +50 % Glück'")
	gl.set_locale_now("en")
	check(await fresh_profile([RESTLESS_DEAD]), "Gambler owned, nothing equipped")
	var plain: Node = await new_arena(0)
	if require(plain != null, "the plain arena composed"):
		var state := state_of(plain)
		check(float(state.get("max_hp")) == 100.0 and near(float(state.call("get_luck_bonus")), 0.10)
			and near(float(plain.coins.get("luck_bonus")), 0.10) and not hud_text(plain).contains("Gambler"),
			"unequipped: 100 HP, Luck 0.10, no HUD line")
		var plain_before := int(plain.coins.get("rolls"))
		kill_many(plain, KIND_PROJECTILE, 40)
		check(rng_states(plain) == gambler_rng and [int(plain.coins.get("rolls")) - plain_before, int(plain.medkits.get("rolls"))] == gambler_rolls,
			"the same 40 kills: identical RNG streams and roll counts (Gambler adds no draw)")
	check(await fresh_profile([RESTLESS_DEAD, DUNE_SURVIVOR], {GUN: [GLASS, GAMBLER]}, 2), "Glass Cannon, then Gambler")
	var combo: Node = await new_arena(0)
	var combo_hp := -1.0
	if require(combo != null, "the combination arena composed"):
		combo_hp = float(state_of(combo).get("max_hp"))
		check(near(combo_hp, 60.0) and near(float(state_of(combo).call("get_luck_bonus")), 0.60),
			"Glass Cannon + Gambler: 60 HP (-0.40 added once), Luck 0.60")
	check(await fresh_profile([RESTLESS_DEAD, DUNE_SURVIVOR], {GUN: [GAMBLER, GLASS]}, 2), "Gambler, then Glass Cannon")
	var reverse: Node = await new_arena(0)
	if require(reverse != null, "the reversed combination arena composed"):
		check(float(state_of(reverse).get("max_hp")) == combo_hp and near(float(state_of(reverse).call("get_luck_bonus")), 0.60),
			"the reversed loadout binds the identical maximum and Luck")


# --------------------------------------------------------------- purified --

func _test_purified() -> void:
	check(ticks_per_second() == TPS, "the shipped loop runs 60 physics ticks per second")
	check(await fresh_profile([TWO_WAYS_HOME], {GUN: [PURIFIED]}), "Purified Blood equipped by the Gunslinger")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Purified Blood arena composed"):
		return
	var state := state_of(arena)
	check(bool(state.call("is_infection_rate_bound")) and near(float(state.get("infection_countdown_rate")), RATE)
		and float(state.get("max_hp")) == 100.0 and near(float(state.call("get_luck_bonus")), 0.10),
		"bound once at run start: x0.70; health and Luck unchanged")
	check(hud_text(arena).contains(String(HUD_EN[1])), "HUD: 'Purified Blood: infection 30% slower'")
	check(infect(arena) and bool(state.call("is_infected")) and float(state.get("infection_remaining")) == INFECTION_SECONDS
		and float(state.get("infection_duration")) == INFECTION_SECONDS and float(state.get("immunity_remaining")) == HIT_IMMUNITY,
		"the first infection starts at exactly 30 s with 2 s immunity")
	var clock_before := float(arena.get("elapsed_time"))
	var samples := PackedFloat64Array()
	for second in range(3):
		step_frames(arena, TPS)
		samples.append(float(state.get("infection_remaining")))
	check(near(float(state.get("immunity_remaining")), 0.0, 1e-9) and near(float(arena.get("elapsed_time")) - clock_before, 3.0, 1e-9),
		"after 180 ticks: immunity and the run clock ran at full speed (3 s)")
	check(near(samples[0], INFECTION_SECONDS - RATE, 1e-9) and near(samples[1], INFECTION_SECONDS - 2.0 * RATE, 1e-9)
		and near(samples[2], INFECTION_SECONDS - 3.0 * RATE, 1e-9),
		"the countdown loses exactly 0.70 s per 60 ticks (29.3, 28.6, 27.9)")
	step_frames(arena, 600 - 3 * TPS)
	check(near(float(state.get("infection_remaining")), 23.0, 1e-9) and infection_text(arena).contains("INFECTED: 23.0s / 30s")
		and near(infection_bar(arena), 23.0 / 30.0, 0.01),
		"600 ticks (10 s): 23.0 s left; the HUD shows 'INFECTED: 23.0s / 30s' and a matching bar")
	step_frames(arena, PURIFIED_EXPIRY_TICK - 1 - 600)
	check(not bool(state.get("expired")) and bool(state.call("is_infected"))
		and near(float(state.get("infection_remaining")), INFECTION_SECONDS - 2571.0 * tick() * RATE, 1e-9),
		"tick 2571 (42.85 s): still infected and alive (0.005 s left)")
	step_frames(arena, 1)
	check(bool(state.get("expired")) and StringName(state.get("defeat_reason")) == &"infection",
		"tick 2572: the infection expires (the plain run ends at tick 1800)")
	await frames(6)
	check(int(arena.get("flow_state")) == FLOW_RESULT and result_cause(arena) == &"infection", "RESULT: the infection cause")
	# Discrete penalty, Cure, the next episode and Steady Pulse.
	var other: Node = await new_arena(0)
	if require(other != null, "the second Purified Blood arena composed"):
		var other_state := state_of(other)
		check(infect(other), "infected")
		step_frames(other, 2 * TPS)
		var before := float(other_state.get("infection_remaining"))
		check(near(before, INFECTION_SECONDS - 2.0 * RATE, 1e-9), "120 ticks: 28.6 s left")
		other_state.set("immunity_remaining", 0.0)
		check(judge(other, hostile(other, 0.0, true)) and near(before - float(other_state.get("infection_remaining")), HIT_PENALTY, 1e-12)
			and int(other_state.get("infection_episode")) == 1 and int(other_state.get("hits_taken")) == 2,
			"a further infecting hit still costs exactly 5 s (same episode)")
		var blessing: Variant = other.oasis.rewards.rules.get_blessing(&"steady_pulse")
		if require(blessing != null, "the shipped Steady Pulse blessing exists"):
			other.oasis.apply_blessing(blessing)
			other.oasis.blessings.remaining = 0.5
			before = float(other_state.get("infection_remaining"))
			other.advance_frame(2.0)
			check(near(before - float(other_state.get("infection_remaining")), (0.5 * STEADY_PULSE_SCALE + 1.5) * RATE, 1e-9)
				and not other.oasis.blessings.is_active(),
				"Steady Pulse ending after 0.5 s of a 2 s step: (0.3 + 1.5) x 0.70 = 1.26 s (the split kept)")
			before = float(other_state.get("infection_remaining"))
			other.advance_frame(1.0)
			check(near(before - float(other_state.get("infection_remaining")), RATE, 1e-9), "afterwards x0.70 alone")
		check(StringName(other_state.call("collect_cure")) == &"healed" and not bool(other_state.call("is_infected"))
			and int(other_state.get("infection_episode")) == 1, "a Cure still cures at once")
		var cured_clock := float(other.get("elapsed_time"))
		check(decline_mutation(other) and float(other.get("elapsed_time")) == cured_clock,
			"the healed episode's identity choice opens in the real modal (no time passes) and is declined: PLAYING")
		other_state.set("immunity_remaining", 0.0)
		check(judge(other, hostile(other, 0.0, true)) and int(other_state.get("infection_episode")) == 2
			and float(other_state.get("infection_duration")) == SECOND_EPISODE_SECONDS
			and float(other_state.get("infection_remaining")) == SECOND_EPISODE_SECONDS,
			"the second infection starts at the normal 27 s (episode durations unchanged)")
		step_frames(other, TPS)
		check(near(float(other_state.get("infection_remaining")), SECOND_EPISODE_SECONDS - RATE, 1e-9),
			"and also counts down at x0.70")
	# Purified Blood together with Second Wind.
	check(await fresh_profile([TWO_WAYS_HOME, GRAVE_SURVIVOR], {GUN: [SECOND_WIND, PURIFIED]}, 2), "Second Wind + Purified Blood")
	var paired: Node = await new_arena(0)
	if require(paired != null, "the paired arena composed"):
		var paired_state := state_of(paired)
		check(near(float(paired_state.get("infection_countdown_rate")), RATE) and int(paired_state.get("rescue_charges")) == 1,
			"both bound: x0.70 and one rescue")
		paired_state.set("hp", 5.0)
		paired_state.set("immunity_remaining", 0.0)
		check(judge(paired, hostile(paired, STRIKE, true)) and float(paired_state.get("hp")) == 30.0
			and bool(paired_state.call("is_infected")) and float(paired_state.get("infection_remaining")) == INFECTION_SECONDS,
			"a lethal infecting hit: rescued to 30 HP; the infection starts normally at 30 s")
		step_frames(paired, TPS)
		check(near(float(paired_state.get("infection_remaining")), INFECTION_SECONDS - RATE, 1e-9), "and counts down at x0.70")
	# Negative control: owned, not equipped.
	check(await fresh_profile([TWO_WAYS_HOME]), "Purified Blood owned, nothing equipped")
	var plain: Node = await new_arena(0)
	if require(plain != null, "the plain arena composed"):
		var plain_state := state_of(plain)
		check(bool(plain_state.call("is_infection_rate_bound")) and float(plain_state.get("infection_countdown_rate")) == 1.0
			and not hud_text(plain).contains("Purified Blood"), "bound with 1.0; no HUD line")
		check(infect(plain), "infected (plain)")
		step_frames(plain, 600)
		check(near(float(plain_state.get("infection_remaining")), 20.0, 1e-9) and infection_text(plain).contains("INFECTED: 20.0s / 30s"),
			"600 ticks: 20.0 s left at the normal speed")
		var blessing: Variant = plain.oasis.rewards.rules.get_blessing(&"steady_pulse")
		if blessing != null:
			plain.oasis.apply_blessing(blessing)
			plain.oasis.blessings.remaining = 0.5
			var before := float(plain_state.get("infection_remaining"))
			plain.advance_frame(2.0)
			check(near(before - float(plain_state.get("infection_remaining")), 0.5 * STEADY_PULSE_SCALE + 1.5, 1e-9),
				"plain Steady Pulse step: 1.8 s (the blessing split alone)")
			# Give the 1.8 s back so the whole-tick expiry boundary below still
			# counts from the 600-tick mark (the 2 s blessing step is no tick).
			plain_state.set("infection_remaining", float(plain_state.get("infection_remaining")) + 1.8)
		step_frames(plain, PLAIN_EXPIRY_TICK - 1 - 600)
		check(not bool(plain_state.get("expired")) and bool(plain_state.call("is_infected")), "tick 1799: still alive")
		step_frames(plain, 1)
		check(bool(plain_state.get("expired")) and StringName(plain_state.get("defeat_reason")) == &"infection",
			"tick 1800: the plain infection expires")


# -------------------------------------------------------------- overdrive --

func _test_overdrive() -> void:
	check(await fresh_profile([SEASONED], {GUN: [OVERDRIVE]}, 1, [SUN_LANCE_UNLOCK]), "Overdrive equipped; Sun Lance owned")
	var arena: Node = await new_arena(0, SUN_LANCE)
	if not require(arena != null, "the Overdrive arena composed"):
		return
	var controller := ultimates_of(arena)
	var charge := charge_of(arena)
	check(StringName(controller.get("loadout")) == SUN_LANCE and float(charge.get("gain")) == 1.25 and bool(charge.call("is_gain_bound"))
		and float(charge.get("time_progress")) == 0.0 and float(charge.get("kill_progress")) == 0.0,
		"Sun Lance equipped; the charge bound once at x1.25 and empty")
	check(hud_text(arena).contains(String(HUD_EN[2])), "HUD: 'Overdrive: +25% Ultimate charge'")
	step_ultimate(arena, TPS)
	check(float(charge.get("time_progress")) == 0.0 and not bool(controller.call("is_active_combat")),
		"no living enemy: no active combat, no charge (eligibility unchanged)")
	var victim := spawn_victim(arena)
	if not require(victim != null and bool(controller.call("is_active_combat")), "a living enemy: active combat"):
		return
	step_ultimate(arena, OVERDRIVE_CHARGE_TICKS - 1)
	check(not bool(charge.call("is_ready")) and near(float(charge.get("time_progress")), 4319.0 / 60.0 * 1.25, 1e-9)
		and int(controller.get("ready_cues")) == 0, "4319 active ticks: not ready")
	step_ultimate(arena, 1)
	check(bool(charge.call("is_ready")) and int(controller.get("ready_cues")) == 1 and int(charge.get("charges_completed")) == 1,
		"the 4320th tick (72 s instead of 90 s) completes the charge with one ready cue")
	var ready_time := float(charge.get("time_progress"))
	step_ultimate(arena, TPS)
	var charged_before := int(controller.get("kills_charged"))
	kill_one(arena, KIND_PROJECTILE)
	check(float(charge.get("time_progress")) == ready_time and near(ready_time, CHARGE_SECONDS, 1e-9)
		and float(charge.get("kill_progress")) == 0.0
		and int(controller.get("kills_charged")) == charged_before and int(controller.get("ready_cues")) == 1,
		"while ready: nothing is banked by time or kills (one charge)")
	victim = spawn_victim(arena)
	if require(bool(controller.call("request_activation")) and bool(controller.call("is_busy")), "the ready charge activates Sun Lance"):
		check(float(charge.get("time_progress")) == 0.0 and float(charge.get("kill_progress")) == 0.0,
			"activation spends the whole charge")
		var refused_before := int(controller.get("kills_refused"))
		kill_one(arena, KIND_PROJECTILE)
		check(int(controller.get("kills_refused")) == refused_before + 1 and float(charge.get("kill_progress")) == 0.0,
			"a direct kill while the effect is busy never charges (busy rule)")
		spawn_victim(arena)
		step_ultimate(arena, 1)
		check(float(charge.get("time_progress")) == 0.0, "a busy step adds no active time")
		var guard := 0
		while bool(controller.call("is_busy")) and guard < 60 * TPS:
			step_ultimate(arena, 1)
			guard += 1
		if require(not bool(controller.call("is_busy")), "the effect ended"):
			_clear_living(arena)
			spawn_victim(arena)
			var after_busy := float(charge.get("time_progress"))
			step_ultimate(arena, 1)
			check(near(float(charge.get("time_progress")) - after_busy, tick() * 1.25, 1e-12) and float(charge.get("gain")) == 1.25,
				"the new cycle charges again at x1.25 (the same gain, no refund)")
	# The kill share.
	var kills: Node = await new_arena(0, SUN_LANCE)
	if require(kills != null, "the kill-share arena composed"):
		var kill_charge := charge_of(kills)
		var kill_controller := ultimates_of(kills)
		for kind in [KIND_PASSIVE, KIND_ULTIMATE, KIND_PRIMARY_BLEED, KIND_NONE]:
			kill_one(kills, kind)
		check(float(kill_charge.get("kill_progress")) == 0.0 and int(kill_controller.get("kills_charged")) == 0,
			"passive, Ultimate, bleed and unattributed kills never charge")
		check(kill_many(kills, KIND_PROJECTILE, OVERDRIVE_CAP_KILLS - 1) == 95 and float(kill_charge.get("kill_progress")) == 29.6875,
			"95 direct weapon kills: exactly 29.6875 s")
		kill_one(kills, KIND_PROJECTILE)
		check(float(kill_charge.get("kill_progress")) == KILL_CAP_SECONDS and int(kill_controller.get("kills_charged")) == OVERDRIVE_CAP_KILLS,
			"the 96th kill reaches exactly the 30 s kill cap")
		kill_one(kills, KIND_PROJECTILE)
		check(float(kill_charge.get("kill_progress")) == KILL_CAP_SECONDS and int(kill_charge.get("kills_over_cap")) == 1
			and int(kill_controller.get("kills_charged")) == OVERDRIVE_CAP_KILLS, "the 97th is over the cap (30 s kept)")
		spawn_victim(kills)
		step_ultimate(kills, OVERDRIVE_TICKS_AFTER_CAP - 1)
		check(not bool(kill_charge.call("is_ready")), "30 s from kills + 2879 ticks: not ready")
		step_ultimate(kills, 1)
		check(bool(kill_charge.call("is_ready")), "the 2880th tick (48 s x 1.25 = 60 s) completes the 90 s charge")
	# Overdrive without an Ultimate, together with Soul Collector.
	check(await fresh_profile([SEASONED, SOMEONE_WAS_HERE], {GUN: [SOUL, OVERDRIVE]}, 2), "Soul Collector + Overdrive, no Ultimate")
	var bare: Node = await new_arena(0)
	if require(bare != null, "the no-Ultimate arena composed"):
		var bare_charge := charge_of(bare)
		spawn_victim(bare)
		step_ultimate(bare, 600)
		kill_one(bare, KIND_PROJECTILE)
		check(not bool(ultimates_of(bare).call("is_equipped")) and float(bare_charge.get("gain")) == 1.25
			and float(bare_charge.get("time_progress")) == 0.0 and float(bare_charge.get("kill_progress")) == 0.0,
			"no Ultimate: the gain is bound but nothing ever charges")
		check(float(state_of(bare).call("trait_xp_bonus")) == 0.2 and hud_lines_found(bare, [HUD_EN[2], "Soul Collector: +20% XP"]) == 2,
			"Soul Collector still +20 % XP; both HUD lines")
	# Negative control: owned, not equipped.
	check(await fresh_profile([SEASONED], {}, 1, [SUN_LANCE_UNLOCK]), "Overdrive owned, nothing equipped")
	var plain: Node = await new_arena(0, SUN_LANCE)
	if require(plain != null, "the plain arena composed"):
		var plain_charge := charge_of(plain)
		check(float(plain_charge.get("gain")) == 1.0 and not hud_text(plain).contains("Overdrive"), "gain 1.0; no HUD line")
		check(kill_many(plain, KIND_PROJECTILE, OVERDRIVE_CAP_KILLS) == 96 and float(plain_charge.get("kill_progress")) == 24.0,
			"96 kills: 24 s without Overdrive")
		kill_many(plain, KIND_PROJECTILE, PLAIN_CAP_KILLS - OVERDRIVE_CAP_KILLS - 1)
		check(float(plain_charge.get("kill_progress")) == 29.75, "119 kills: 29.75 s")
		kill_one(plain, KIND_PROJECTILE)
		kill_one(plain, KIND_PROJECTILE)
		check(float(plain_charge.get("kill_progress")) == KILL_CAP_SECONDS and int(plain_charge.get("kills_over_cap")) == 1,
			"the 120th reaches 30 s, the 121st is over the cap")
		spawn_victim(plain)
		step_ultimate(plain, PLAIN_TICKS_AFTER_CAP - 1)
		check(not bool(plain_charge.call("is_ready")), "30 s from kills + 3599 ticks: not ready")
		step_ultimate(plain, 1)
		check(bool(plain_charge.call("is_ready")), "the 3600th tick (60 s) completes the plain charge")
	var timed: Node = await new_arena(0, SUN_LANCE)
	if require(timed != null, "the plain time arena composed"):
		var timed_charge := charge_of(timed)
		spawn_victim(timed)
		step_ultimate(timed, OVERDRIVE_CHARGE_TICKS)
		check(not bool(timed_charge.call("is_ready")) and near(float(timed_charge.get("time_progress")), 72.0, 1e-9),
			"without Overdrive 4320 ticks are only 72 s")
		step_ultimate(timed, PLAIN_CHARGE_TICKS - OVERDRIVE_CHARGE_TICKS - 1)
		check(not bool(timed_charge.call("is_ready")), "5399 ticks: not ready")
		step_ultimate(timed, 1)
		check(bool(timed_charge.call("is_ready")), "the 5400th tick (90 s) completes the plain charge")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	check(await fresh_profile(ALL_THREE, {REAPER: [GAMBLER, PURIFIED, OVERDRIVE], SCATTER: [OVERDRIVE, PURIFIED, GAMBLER]}, 3),
		"all three in three slots (Reaper forward, Scattergunner reversed)")
	var reversed: Node = await new_arena(2)
	if require(reversed != null, "the reversed arena composed"):
		var state := state_of(reversed)
		check(near(float(state.get("max_hp")), float(GAMBLER_HP[SCATTER])) and near(float(state.call("get_luck_bonus")), 0.50)
			and near(float(state.get("infection_countdown_rate")), RATE) and float(charge_of(reversed).get("gain")) == 1.25,
			"the reversed loadout binds the same values (102 HP, Luck 0.50, x0.70, x1.25)")
		check(hud_lines_found(reversed, HUD_EN) == 3, "reversed: all three HUD lines")
	var arena: Node = await new_arena(1)
	if not require(arena != null, "the combined arena composed"):
		return
	var player: Node = arena.get("player")
	var state := state_of(arena)
	var charge := charge_of(arena)
	var controller: Node = arena.passives
	var hud: Dictionary = controller.call("hud_state")
	var entries: Array = hud.get("passives", [])
	var no_rank := entries.size() == 3
	for entry: Dictionary in entries:
		no_rank = no_rank and not entry.has("rank") and StringName(entry.get("kind", &"")) == &"trait"
	check(no_rank and String(hud.get("line", "")) == "Passives: Gambler, Purified Blood, Overdrive",
		"the real HUD entry lists the three traits by name, no rank, no numeral")
	check(controller.get_child_count() == 0 and (controller.call("owned_visuals") as Array).is_empty(),
		"no effect, view or orbit visual for a trait")
	var upgrades: Object = player.get("upgrades")
	check(int(upgrades.call("get_selected_count")) == 0 and (upgrades.get("equipped_passives") as Array).is_empty(),
		"no card bound, no build slot taken")
	check(near(float(state.get("max_hp")), float(GAMBLER_HP[REAPER])) and near(float(state.call("get_luck_bonus")), 0.50)
		and near(float(state.get("infection_countdown_rate")), RATE) and float(charge.get("gain")) == 1.25,
		"Reaper: 93.5 HP, Luck 0.50, x0.70 countdown, x1.25 charge")
	check(hud_lines_found(arena, HUD_EN) == 3, "HUD EN: the three lines")
	gl.set_locale_now("de")
	check(hud_lines_found(arena, HUD_DE) == 3, "HUD DE: the three translated lines")
	gl.set_locale_now("pl")
	check(hud_lines_found(arena, HUD_PL) == 3, "HUD PL: the three translated lines")
	gl.set_locale_now("en")
	# Pause freezes the countdown; travel keeps every bound value.
	check(infect(arena), "infected")
	var remaining := float(state.get("infection_remaining"))
	arena.call("toggle_pause")
	await frames(6)
	check(float(state.get("infection_remaining")) == remaining and near(float(state.get("infection_countdown_rate")), RATE)
		and float(charge.get("time_progress")) == 0.0, "pause freezes the countdown (and nothing charges)")
	arena.call("toggle_pause")
	await frames(2)
	state.call("collect_cure")
	check(not bool(state.call("is_infected")), "cured before travelling")
	check(decline_mutation(arena), "the cured episode's identity choice opens in the real modal and is declined: PLAYING")
	check(await travel(arena), "travel ran and the run plays again")
	check(state_of(arena) == state and near(float(state.get("infection_countdown_rate")), RATE)
		and near(float(state.call("get_luck_bonus")), 0.50) and near(float(state.get("max_hp")), float(GAMBLER_HP[REAPER]))
		and charge_of(arena) == charge and float(charge.get("gain")) == 1.25,
		"after travel: the same RunState and charge, the same x0.70, Luck, maximum and x1.25 (nothing re-bound)")
	check(infect(arena), "infected after travel")
	remaining = float(state.get("infection_remaining"))
	step_frames(arena, TPS)
	check(near(remaining - float(state.get("infection_remaining")), RATE, 1e-9), "after travel the countdown still loses 0.70 s per second")
	state.call("collect_cure")
	# A further identity choice queued by this Cure (if this episode is a
	# milestone) is resolved through the real modal before the level-up.
	if bool(arena.mutation.call("has_pending_choice")):
		check(decline_mutation(arena), "the second cured episode's identity choice is declined in the real modal")
	check(not bool(state.call("is_infected")) and not bool(arena.mutation.call("has_pending_choice"))
		and int(arena.get("flow_state")) == FLOW_PLAYING and not paused,
		"cured after travel; no identity choice pending; PLAYING")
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
			offered = offered or offer.has(GAMBLER) or offer.has(PURIFIED) or offer.has(OVERDRIVE)
			if offer.is_empty():
				break
			arena.level_ups.choose(offer[0])
			await frames(4)
		check(not offered and int(arena.get("flow_state")) == FLOW_PLAYING, "a fortune trait is never offered; the run plays on")
	# Restart: everything fresh, nothing stacked.
	if int(arena.get("flow_state")) == FLOW_PLAYING:
		arena.call("toggle_pause")
		arena.call("leave_paused_run", true)
		await frames(8)
	var fresh: Node = current_scene
	if not require(fresh != arena and fresh.get("run_state") != null, "Restart built a new Arena"):
		return
	fresh.director.spawning_enabled = false
	var fresh_run := state_of(fresh)
	var fresh_charge := charge_of(fresh)
	check(fresh_run != state and bool(fresh_run.call("is_infection_rate_bound"))
		and near(float(fresh_run.get("infection_countdown_rate")), RATE) and not bool(fresh_run.call("is_infected"))
		and near(float(fresh_run.call("get_luck_bonus")), 0.50) and near(float(fresh_run.get("max_hp")), float(GAMBLER_HP[REAPER]))
		and float(fresh_run.get("hp")) == float(fresh_run.get("max_hp")),
		"Restart: a fresh RunState, x0.70 once (never 0.49), Luck 0.50 (never 1.0), 93.5 HP full (never 79.475)")
	check(fresh_charge != charge and float(fresh_charge.get("gain")) == 1.25 and float(fresh_charge.get("time_progress")) == 0.0
		and float(fresh_charge.get("kill_progress")) == 0.0, "Restart: a fresh charge at x1.25 (never 1.5625), empty")
	# RESULT freezes everything.
	fresh_run.set("immunity_remaining", 0.0)
	check(judge(fresh, hostile(fresh, 0.0, true)), "infected on the fresh run")
	fresh.call("finish_run", false, &"hit")
	await frames(6)
	var frozen := float(fresh_run.get("infection_remaining"))
	# The run's own steps after RESULT (the Arena frame and the Ultimate step).
	fresh.call("advance_frame", 1.0)
	ultimates_of(fresh).call("advance", 1.0)
	check(int(fresh.get("flow_state")) == FLOW_RESULT and float(fresh_run.get("infection_remaining")) == frozen
		and float(fresh_charge.get("time_progress")) == 0.0 and bool(ultimates_of(fresh).get("closed")),
		"RESULT: no countdown and no charge afterwards (the Ultimate controller is closed)")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(current_scene != fresh, "Title frees the run")
