extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT SURVIVAL (docs/ARCHITECTURE.md "Passives", Traits; docs/PASSIVES.md
# "Survival traits"): the three cardless survival traits Executioner, Lone
# Survivor and Heavyweight, from their catalog data to the REAL shipped Arena.
# Every expectation is an independent literal (tests/fixtures/passive_contract.gd
# and the constants below), never production output. Headless.
#
#   catalog      exact ids appended after the fortune traits (21 entries, 15
#                traits, still six automatic entries and six cards), achievement
#                origins, Offensive 11 / Defensive 6 / Utility 4, distinct 12 x 12
#                icons, exact values, exact EN texts, DE / PL rows, .po entries,
#                Executioner never named like the Phantom Executioner
#   rules        the wounded_target and isolation conditions: sanitizing and
#                validate() reports, the exact cross-multiplied 30 percent
#                boundary (30 of 100, 24.75 of 82.5), the inclusive 3 m radius,
#                order-independent composition, the payload contact rule with
#                every combination incl. an elite boss counted once and the one
#                clamp, copies, the bounded scan over real Node3D lifetimes,
#                HUD entry kinds
#   ownership    retroactive grants, a decoded save, permanence, no auto-equip,
#                every character, Heavyweight's stat preview and EN stat text,
#                combinations in the preview, the frozen build
#   neutral      owned but unequipped: exactly the plain run (factors, payload
#                defaults, no scan) and the plain per-hit references
#   executioner  real Gunslinger shots and Reaper swings against sturdy Walkers,
#                a real elite and a real Dune Abomination: 30 percent exactly /
#                below / above, the target's health read at CONTACT while the
#                bullet flies, never a kill, all five boss types, Last Stand /
#                Predator / Glass Cannon combinations, identical combat RNG, HUD
#   lone         the inclusive 3 m boundary on exact grid positions (both sides,
#                any axis), the 1.5 m level rule, enemy lifetimes (dead, queued,
#                removed, fresh, moved), the frozen trigger snapshot while the
#                bullet flies, melee negative control, Glass Cannon / Executioner
#                / Last Stand combinations, one scan per trigger, the SHIPPED 240
#                live-enemy cap (the 241st refused) with a bounded scan, HUD
#   heavyweight  all three characters: bound maximum, full start, walking speed
#                (live, permanent and real velocity), capped healing, armour
#                untouched; Glass Cannon, Gambler, Iron Skin and Momentum
#                combinations
#   lifecycle    all three in three slots (both orders), HUD EN / DE / PL, no
#                card / build slot / visual, never offered, pause, travel,
#                Restart without stacking, RESULT
#
# Summary: "TRAIT SURVIVAL checks=N failures=M sections=K/8"; exit 1 on any
# failure or an incomplete section. All four persistence leases; in-memory
# profile stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/trait_survival.gd
#
# Scripts that name autoloads (Player, RunState, AttackPayload, the effect
# texts, the dialog helpers, the stat text, the director rules) are reached
# through the running scene or loaded at RUNTIME after startup; this script
# preloads only pure scripts and annotates nothing that names one.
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
const STAT_TEXT_SCRIPT := "res://scripts/ui/menus/character_stat_text.gd"
const PAYLOAD_SCRIPT := "res://scripts/upgrades/attack_payload.gd"
const DIRECTOR_RULES_SCRIPT := "res://scripts/definitions/director_rules.gd"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const BOSS_DEFINITIONS := ["res://data/enemies/dune_abomination.tres", "res://data/enemies/thirsting_saint.tres",
	"res://data/enemies/gravekeeper.tres", "res://data/enemies/gravebound_pursuer.tres",
	"res://data/enemies/forgotten_king.tres"]
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 36, "rules": 30, "ownership": 18, "neutral": 12, "executioner": 38, "lone": 46,
	"heavyweight": 30, "lifecycle": 22}
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CHARACTER_IDS: Array[StringName] = [GUN, REAPER, SCATTER]
const EXEC := &"executioner"
const LONE := &"lone_survivor"
const HEAVY := &"heavyweight"
const SURVIVAL: Array[StringName] = [EXEC, LONE, HEAVY]
const DUG_OUT := &"burrowing_scorpions_defeated_25"
const HUNTED := &"hunter_becomes_hunted"
const FULL_ROSTER := &"survival_all_characters"
const ALL_THREE := [DUG_OUT, HUNTED, FULL_ROSTER]
# Earlier traits used in combinations (and their achievements).
const GLASS := &"glass_cannon"
const DUNE_SURVIVOR := &"survival_victory"
const LAST := &"last_stand"
const LONG_NIGHT := &"endless_ten_minutes"
const PREDATOR := &"predator"
const ABOMINATION_SLAYER := &"abomination_slain"
const IRON_SKIN := &"iron_skin"
const INTO_THE_DEPTHS := &"cistern_trial_cleared"
const GAMBLER := &"gambler"
const RESTLESS_DEAD := &"runs_completed_10"
const MOMENTUM := &"momentum"
const PHANTOM := &"phantom_executioner"
const SLOTS := &"shared.passive_slots"
# Channel keys (independent literals).
const HP := &"max_hp"
const WALK := &"walk_speed"
const DAMAGE := &"weapon_damage"
const ELITE := &"elite_weapon_damage"
const ARMOUR := &"armour"
# Independent expected numbers: character maxima and walking speeds.
const BASE_HP := {GUN: 100.0, REAPER: 110.0, SCATTER: 120.0}
const HEAVY_HP := {GUN: 130.0, REAPER: 143.0, SCATTER: 156.0}
const BASE_WALK := {GUN: 8.0, REAPER: 8.5, SCATTER: 7.5}
const HEAVY_WALK := {GUN: 7.04, REAPER: 7.48, SCATTER: 6.6}
const HEAVY_WALK_FACTOR := 0.88
const HEAVY_IRON_WALK_FACTOR := 0.80
const HEAVY_MOMENTUM_FACTOR := 1.03
const GLASS_HEAVY_HP := 105.0
const GAMBLER_HEAVY_HP := 115.0
# Weapon-damage factors (one channel, one clamp) and the wrong answers.
const EXEC_FACTOR := 1.35
const LONE_FACTOR := 1.20
const GLASS_FACTOR := 1.30
const LAST_FACTOR := 1.40
const PREDATOR_FACTOR := 1.25
const GLASS_LONE_FACTOR := 1.50
const GLASS_EXEC_FACTOR := 1.65
const LAST_EXEC_FACTOR := 1.75
const LAST_LONE_FACTOR := 1.60
const PRED_EXEC_FACTOR := 1.60
const LONE_EXEC_FACTOR := 1.55
const GLASS_PRED_EXEC_FACTOR := 1.90
const COMPOUNDED_PRED_EXEC := 1.6875
const ELITE_BOSS_TWICE := 1.85
const COMPOUNDED_GLASS_LONE := 1.56
# Executioner's sturdy targets: an exact maximum and the 30 percent boundary.
const TARGET_MAX := 1000000.0
const AT_THRESHOLD := 300000.0
const BELOW_THRESHOLD := 299999.0
const ABOVE_THRESHOLD := 300001.0
const HEALTHY := 900000.0
const LETHAL := 1.0e7
const RNG_SEED := 9001
# Lone Survivor: the radius and an exactly representable step beyond it.
const RADIUS := 3.0
const EDGE := 0.0009765625
const LEVEL_GAP := 1.5
const ENEMY_CAP := 240
const TPS := 60
const NOTE_EN := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
const SCOPE_EN := "Weapon damage means the direct hits of your normal weapon only: never bleed, explosions, shards, passives or Ultimates."
const EXEC_ROW_EN := "+35% weapon damage against an enemy below 30% of its maximum health before the hit, bosses included; never an instant kill"
const LONE_ROW_EN := "+20% weapon damage while no living enemy on your level is within 3 m of you (checked as each attack starts)"
const HEAVY_ROWS_EN := "+30% maximum health\n-12% walking speed"
const ROWS_DE := ["+35 % Waffenschaden gegen einen Gegner unter 30 % seines maximalen Lebens vor dem Treffer, Bosse eingeschlossen; nie ein Sofort-Tod",
	"+20 % Waffenschaden, solange kein lebender Gegner auf deiner Ebene innerhalb von 3 m um dich steht (geprüft bei jedem Angriffsbeginn)",
	"+30 % maximales Leben", "-12 % Laufgeschwindigkeit"]
const ROWS_PL := ["+35% obrażeń broni przeciw wrogowi poniżej 30% maksymalnego zdrowia przed trafieniem, także bossom; nigdy natychmiastowe zabójstwo",
	"+20% obrażeń broni, gdy żaden żywy wróg na twoim poziomie nie jest w promieniu 3 m od ciebie (sprawdzane na początku każdego ataku)",
	"+30% maksymalnego zdrowia", "-12% prędkości ruchu"]
const ISOLATION_MESSAGE := "{value}% weapon damage while no living enemy on your level is within {radius} m of you (checked as each attack starts)"
const WOUNDED_MESSAGE := "{value}% weapon damage against an enemy below {threshold}% of its maximum health before the hit, bosses included; never an instant kill"
const HUD_MESSAGE := "{name}: +{percent}% vs enemies below {threshold}% health"
const NEW_MESSAGES := ["Executioner", "Lone Survivor", "Heavyweight", ISOLATION_MESSAGE, WOUNDED_MESSAGE, HUD_MESSAGE]
const TRANSLATED_NAMES := {"de": ["Scharfrichter", "Einzelkämpfer", "Schwergewicht"],
	"pl": ["Egzekutor", "Samotny ocalały", "Waga ciężka"]}
const PHANTOM_NAMES := {"en": "Phantom Executioner", "de": "Phantomhenker", "pl": "Widmowy Kat"}
const PHANTOM_COMPACT_DE := "Henker"
const HUD_EN := ["Executioner: +35% vs enemies below 30% health", "Lone Survivor (active)", "Heavyweight"]
const HUD_DE := ["Scharfrichter: +35 % gegen Gegner unter 30 % Leben", "Einzelkämpfer (aktiv)", "Schwergewicht"]
const HUD_PL := ["Egzekutor: +35% przeciw wrogom poniżej 30% zdrowia", "Samotny ocalały (aktywny)", "Waga ciężka"]
const LONE_INACTIVE := {"en": "Lone Survivor (inactive)", "de": "Einzelkämpfer (inaktiv)", "pl": "Samotny ocalały (nieaktywny)"}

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
var captured: Array = []
var strike_index := 0
# The plain run's per-hit references (neutral section): {character: unit}.
var plain_unit := {}
var plain_rng_state := 0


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
	begin_section("neutral")
	await _test_neutral()
	end_section()
	begin_section("executioner")
	await _test_executioner()
	end_section()
	begin_section("lone")
	await _test_lone()
	end_section()
	begin_section("heavyweight")
	await _test_heavyweight()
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
	print("TRAIT SURVIVAL checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func tl(key: String, context: String = "") -> String:
	# The running locale's translation of a neutral message KEY (the same
	# LocText lookup the game's display path uses).
	return LocText.translate(key, context)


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


func release_inputs() -> void:
	for action in MOVE_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)


func press_direction(direction: Vector3) -> void:
	# Analog strengths on the REAL move actions (GameInput.get_move_vector).
	release_inputs()
	if direction.x > 0.0:
		Input.action_press(&"move_right", direction.x)
	elif direction.x < 0.0:
		Input.action_press(&"move_left", -direction.x)
	if direction.z > 0.0:
		Input.action_press(&"move_back", direction.z)
	elif direction.z < 0.0:
		Input.action_press(&"move_forward", -direction.z)


func fresh_profile(achievements: Array, equips: Dictionary = {}, slots: int = 1) -> bool:
	# A fresh in-memory profile: Skill Points, the given EARNED achievements,
	# optionally Shared Passive Slots II / III (paid by the Gunslinger) and
	# equips {character_id: [passive ids in slot order]} through the service.
	release_inputs()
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
	release_inputs()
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
	captured.clear()
	strike_index = 0
	var player: Node = arena.get("player")
	player.connect(&"shot_requested", _on_shot)
	player.connect(&"melee_requested", _on_swing)
	await physics(2)
	return arena


func _on_shot(_origin: Vector3, _direction: Vector3, payload: RefCounted, critical: bool) -> void:
	captured.append([payload, critical])


func _on_swing(_origin: Vector3, _direction: Vector3, payload: RefCounted, critical: bool) -> void:
	captured.append([payload, critical])


func runtime_of(arena: Node) -> RefCounted:
	return (arena.get("player") as Node).get("trait_runtime")


func state_of(arena: Node) -> RefCounted:
	return arena.get("run_state")


func factor_of(arena: Node) -> float:
	return float((arena.get("player") as Node).call("get_trait_weapon_damage_factor"))


func isolation_of(arena: Node) -> float:
	return float((arena.get("player") as Node).call("get_trait_isolation_distance"))


func hud_text(arena: Node) -> String:
	arena.call("refresh_hud")
	return String((arena.hud.character_label as Label).text)


func hud_lines_found(arena: Node, lines: Array) -> int:
	var text := hud_text(arena)
	var found := 0
	for line: Variant in lines:
		if text.contains(String(line)):
			found += 1
	return found


func clear_axes(arena: Node, length: float) -> Array[Vector3]:
	# The axis directions from the player with open ground (no WORLD body).
	var player: Node3D = arena.get("player")
	var space := player.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.8
	query.shape = sphere
	query.collision_mask = 1
	var result: Array[Vector3] = []
	for direction: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
		var clear := true
		for step in range(1, ceili(length) + 1):
			query.transform = Transform3D(Basis.IDENTITY, player.global_position + direction * float(step) + Vector3.UP)
			if not space.intersect_shape(query, 1).is_empty():
				clear = false
		if clear:
			result.append(direction)
	return result


func spawn_target(arena: Node, kind: String, at: Vector3) -> Node3D:
	# "walker" (ordinary), "elite" (a director elite Walker) or a boss
	# definition path; sturdy, without XP, standing still where possible.
	var enemy: Node3D = null
	if kind == "walker" or kind == "elite":
		enemy = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 1000.0, "xp_reward": 0,
			"elite": kind == "elite"}, at)
		if enemy != null:
			enemy.set("movement_speed", 0.0)
	else:
		enemy = arena.director.spawn_definition(load(kind), {"xp_reward": 0}, at)
	return enemy


func wound(enemy: Node, health: float) -> void:
	# An exact maximum and the given current health (sturdy: never lethal).
	enemy.set("max_health", TARGET_MAX)
	enemy.set("health", health)


func strike(arena: Node, distance: float, kind: String, health: float, in_flight: Callable = Callable()) -> Dictionary:
	# ONE real attack of the run's own Player (the production trigger) at a
	# fresh target `distance` m away on a clear axis, its health set to
	# `health` of TARGET_MAX before the trigger. `in_flight` runs right after
	# the trigger while the bullet still flies (it may change the target or
	# the scene); the loss is measured from the value it leaves. Returns the
	# captured payload, its crit roll, the loss, whether the bullet was still
	# in flight, and the target's state after the hit. The target is freed.
	var player: Node3D = arena.get("player")
	var axes := clear_axes(arena, distance + 2.5)
	var direction := axes[strike_index % axes.size()] if not axes.is_empty() else Vector3.RIGHT
	strike_index += 1
	var enemy := spawn_target(arena, kind, player.global_position + direction * distance)
	if enemy == null:
		return {}
	await physics(2)
	wound(enemy, health)
	captured.clear()
	player.call("_perform_attack", direction)
	var flying := float(enemy.get("health")) == health
	var base := health
	if in_flight.is_valid() and flying:
		in_flight.call(enemy)
		base = float(enemy.get("health"))
	var loss := base - float(enemy.get("health"))
	for index in range(60):
		if loss > 0.0:
			break
		await physics_frame
		loss = base - float(enemy.get("health"))
	var entry: Array = captured[0] if not captured.is_empty() else [null, false]
	var result := {"loss": loss, "payload": entry[0], "critical": bool(entry[1]), "flying": flying,
		"alive": is_instance_valid(enemy) and not bool(enemy.get("is_dead")),
		"after": float(enemy.get("health")) if is_instance_valid(enemy) else -1.0}
	if is_instance_valid(enemy):
		enemy.queue_free()
	await physics(2)
	arena.combat.clear_transient_actors(null)
	return result


func per_hit(result: Dictionary) -> float:
	# The health loss of ONE direct hit with the crit removed.
	var payload: RefCounted = result.get("payload")
	if payload == null:
		return -1.0
	var amount := float(result.get("loss", 0.0))
	if bool(result.get("critical", false)):
		amount /= float(payload.get("crit_multiplier"))
	return amount


func plain_hit(payload: RefCounted) -> float:
	# One direct hit without any trait (no crit, no execute, no chain).
	if payload == null:
		return -2.0
	return float(payload.get("damage")) * float(payload.get("damage_scale"))


func scaled(result: Dictionary, factor: float) -> bool:
	# The real per-hit loss is exactly the plain hit x `factor` (one factor).
	var payload: RefCounted = result.get("payload")
	return payload != null and near(per_hit(result), plain_hit(payload) * factor, 1e-6)


func snap_player(arena: Node) -> Vector3:
	# Debug placement on an exact grid point (whole metres, 1/8 m height), so
	# offsets of whole and binary-fraction metres stay exact.
	var player: Node3D = arena.get("player")
	var at := player.global_position
	player.global_position = Vector3(roundf(at.x), roundf(at.y * 8.0) / 8.0, roundf(at.z))
	return player.global_position


func trigger(arena: Node, direction: Vector3) -> RefCounted:
	# One real trigger (synchronous); the captured payload (null if none).
	captured.clear()
	(arena.get("player") as Node).call("_perform_attack", direction)
	return captured[0][0] if not captured.is_empty() else null


func leave_run() -> bool:
	# Back to the title (the run ends), so the loadout gate opens again:
	# true when ProgressionService.skill_tree_block_reason() is clear.
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	return StringName(gp.skill_tree_block_reason()) == &""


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


func living_within(arena: Node, radius: float) -> int:
	# The test's own count of living enemies inside `radius` m (horizontal,
	# inclusive) on the player's level (|dy| <= 1.5 m): an independent oracle.
	var at := (arena.get("player") as Node3D).global_position
	var count := 0
	for node: Node in get_nodes_in_group(&"enemies"):
		var enemy := node as Node3D
		if enemy == null or not enemy.is_inside_tree() or enemy.is_queued_for_deletion() or bool(enemy.get("is_dead")):
			continue
		var offset := enemy.global_position - at
		if absf(offset.y) <= LEVEL_GAP and Vector2(offset.x, offset.z).length() <= radius:
			count += 1
	return count


func target_node(health: float, max_health: float, elite: bool = false, boss_group: bool = false) -> Node:
	# A real enemy scene instance OUTSIDE the tree (never ready, never moves):
	# only its health, maximum, elite flag and group are read by the contact
	# rule. Freed by the caller.
	var enemy: Node = (load(ENEMY_SCENE) as PackedScene).instantiate()
	enemy.set("max_health", max_health)
	enemy.set("health", health)
	enemy.set("is_elite", elite)
	if boss_group:
		enemy.add_to_group(&"bosses")
	return enemy


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	check(SURVIVAL == Contract.SURVIVAL_TRAITS and PassiveCatalog.ids().slice(18) == SURVIVAL
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids().size() == 21
		and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES and PassiveCatalog.trait_ids().slice(12) == SURVIVAL
		and PassiveCatalog.trait_ids().size() == 15
		and Contract.has_prefix(PassiveCatalog.trait_ids(), Contract.TRAITS_BEFORE_SURVIVAL_TRAITS),
		"Executioner, Lone Survivor, Heavyweight appended after the eighteen earlier entries (21 entries, 15 traits)")
	# The six AUTOMATIC entries are an independent expectation.
	check(PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES and PassiveCatalog.automatic_ids() == [&"warden_blades",
			&"sentinel_revolvers", &"scrap_guardians", &"thunder_totem", PHANTOM, &"carrion_swarm"],
		"still exactly the six automatic entries in their order")
	var cards: Array[StringName] = []
	for definition: Variant in UpgradeCatalog.passive_cards():
		cards.append(StringName((definition as Object).get("passive_id")))
	check(cards == Contract.AUTOMATIC_PASSIVES and cards.size() == 6, "still exactly six passive cards (the survival traits add none)")
	var automatic_grants: Array[StringName] = []
	for passive_id: StringName in Contract.ACHIEVEMENT_ORIGIN_PASSIVES:
		if PassiveCatalog.is_automatic(passive_id):
			automatic_grants.append(passive_id)
	check(automatic_grants == [&"carrion_swarm"] and Contract.ACHIEVEMENT_ORIGIN_PASSIVES.slice(13) == SURVIVAL
		and Contract.ACHIEVEMENT_ORIGIN_PASSIVES.size() == 16,
		"sixteen achievement grants: the survival traits are grants, Carrion Swarm stays the only automatic one")
	var achievements := {EXEC: DUG_OUT, LONE: HUNTED, HEAVY: FULL_ROSTER}
	var categories := {EXEC: &"offensive", LONE: &"offensive", HEAVY: &"defensive"}
	var names := {EXEC: "Executioner", LONE: "Lone Survivor", HEAVY: "Heavyweight"}
	# The catalog stores neutral keys: the exact stable name keys, English via en.po.
	var name_keys := {EXEC: "king.executioner", LONE: "king.lone_survivor", HEAVY: "king.heavyweight"}
	for trait_id in SURVIVAL:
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
		var pooled := false
		for character_id in CHARACTER_IDS:
			for upgrade: Variant in UpgradeCatalog.for_character(character_id):
				pooled = pooled or StringName((upgrade as Object).get("id")) == trait_id
		check(not pooled, "%s: never in any character's level-up pool" % trait_id)
	# Exact values (independent literals and the contract fixture).
	var exec_entry := PassiveCatalog.entry(EXEC)
	check(TraitSet.sanitize_condition(exec_entry.get("condition", {})) == {"kind": &"wounded_target", "channel": DAMAGE,
			"value": Contract.EXECUTIONER_DAMAGE, "below_percent": Contract.EXECUTIONER_BELOW_PERCENT}
		and Contract.EXECUTIONER_DAMAGE == 0.35 and Contract.EXECUTIONER_BELOW_PERCENT == 30
		and not exec_entry.has("modifiers") and not exec_entry.has("effect"),
		"Executioner: exactly +0.35 weapon damage below a whole 30 percent of the target's maximum, nothing else")
	var lone_entry := PassiveCatalog.entry(LONE)
	check(TraitSet.sanitize_condition(lone_entry.get("condition", {})) == {"kind": &"isolation", "channel": DAMAGE,
			"value": Contract.LONE_SURVIVOR_DAMAGE, "radius": Contract.LONE_SURVIVOR_RADIUS}
		and Contract.LONE_SURVIVOR_DAMAGE == 0.20 and Contract.LONE_SURVIVOR_RADIUS == 3.0
		and not lone_entry.has("modifiers") and not lone_entry.has("effect"),
		"Lone Survivor: exactly +0.20 weapon damage while no living enemy is within 3 m, nothing else")
	var heavy_entry := PassiveCatalog.entry(HEAVY)
	check(TraitSet.sanitize_modifiers(heavy_entry.get("modifiers", {})) == {HP: Contract.HEAVYWEIGHT_MAX_HP, WALK: Contract.HEAVYWEIGHT_WALK}
		and Contract.HEAVYWEIGHT_MAX_HP == 0.30 and Contract.HEAVYWEIGHT_WALK == -0.12
		and not heavy_entry.has("condition") and not heavy_entry.has("effect"),
		"Heavyweight: exactly +0.30 maximum health and -0.12 walking speed, nothing else")
	check(PassiveTraits.validate(PassiveCatalog.PASSIVES).is_empty(), "the live catalog validates")
	# Filters: Offensive 11 / Defensive 6 / Utility 4 (unchanged).
	check(PassiveCatalog.in_category(&"offensive") == Contract.OFFENSIVE and PassiveCatalog.in_category(&"offensive").slice(9) == [EXEC, LONE]
		and Contract.has_prefix(PassiveCatalog.in_category(&"offensive"), Contract.OFFENSIVE_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.in_category(&"defensive") == Contract.DEFENSIVE and PassiveCatalog.in_category(&"defensive").back() == HEAVY
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), Contract.DEFENSIVE_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.in_category(&"utility") == [MOMENTUM, &"soul_collector", GAMBLER, &"overdrive"],
		"Offensive ends with Executioner, Lone Survivor; Defensive ends with Heavyweight; Utility unchanged")
	var counted := {}
	for target: StringName in [&"", &"offensive", &"defensive", &"utility"]:
		counted[target] = PassiveCatalog.in_category(target).size()
	check(counted == Contract.FILTER_COUNTS and counted == {&"": 21, &"offensive": 11, &"defensive": 6, &"utility": 4},
		"filter members 21 / 11 / 6 / 4")
	# Icons: three distinct 12 x 12 maps, distinct from every other icon.
	var icon_script: Script = load(ICON_SCRIPT)
	var maps: Dictionary = icon_script.get_script_constant_map().get("MAPS", {})
	var palette: Dictionary = icon_script.get_script_constant_map().get("COLORS", {})
	for trait_id in SURVIVAL:
		var rows: Array = maps.get(trait_id, [])
		var square := rows.size() == 12
		for row: Variant in rows:
			square = square and String(row).length() == 12
			for letter in String(row):
				square = square and (letter == "." or palette.has(letter))
		var distinct := true
		for other: Variant in maps:
			if StringName(other) != trait_id:
				distinct = distinct and maps[other] != rows
		check(square and distinct and icon_script.call("texture", trait_id) != icon_script.call("texture", &"node"),
			"%s: its own distinct 12 x 12 pixel icon in the shared palette" % trait_id)
	check(maps.get(EXEC, []) != maps.get(PHANTOM, []), "Executioner's icon is never the Phantom Executioner's")
	# Exact EN effect texts.
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var Modal: Script = load(MODAL_SCRIPT)
	check(String(Effect.call("base_text", EXEC)) == NOTE_EN + "\n" + EXEC_ROW_EN + "\n" + SCOPE_EN,
		"Executioner: exact EN text (note, the threshold row, the direct-hit scope)")
	check(String(Effect.call("base_text", LONE)) == NOTE_EN + "\n" + LONE_ROW_EN + "\n" + SCOPE_EN,
		"Lone Survivor: exact EN text (note, the radius row, the direct-hit scope)")
	check(String(Effect.call("base_text", HEAVY)) == NOTE_EN + "\n" + HEAVY_ROWS_EN,
		"Heavyweight: exact EN text (health row first, channel order; no weapon note)")
	check(String(Modal.call("card_name", EXEC)) == "Executioner (trait)" and String(Modal.call("card_name", LONE)) == "Lone Survivor (trait)"
		and String(Modal.call("card_name", HEAVY)) == "Heavyweight (trait)" and int(Effect.call("max_rank", EXEC)) == 0
		and int(Effect.call("max_rank", LONE)) == 0 and int(Effect.call("max_rank", HEAVY)) == 0,
		"the dialog marks the traits; no run ranks")
	# Source messages are neutral keys; their English (en.po) is compared.
	var condition_english := _en_list(Effect.call("condition_source_messages"))
	var catalog_english := _en_list(PassiveCatalog.source_messages())
	check(condition_english.has(ISOLATION_MESSAGE) and condition_english.has(WOUNDED_MESSAGE)
		and catalog_english.has("Executioner") and catalog_english.has("Lone Survivor")
		and catalog_english.has("Heavyweight"), "the two condition messages and the names are source messages")
	# DE / PL rows and names; Executioner is never the Phantom's name.
	for locale: String in ["de", "pl"]:
		gl.set_locale_now(locale)
		var rows: Array = ROWS_DE if locale == "de" else ROWS_PL
		check(String(Effect.call("base_text", EXEC)).contains(String(rows[0]))
			and String(Effect.call("base_text", LONE)).contains(String(rows[1]))
			and String(Effect.call("base_text", HEAVY)).contains(String(rows[2]) + "\n" + String(rows[3])),
			"%s: exact translated rows" % locale)
		# The catalog's stored name keys, translated in the running locale.
		var translated: Array = TRANSLATED_NAMES[locale]
		var exec_shown := tl(PassiveCatalog.display_name(EXEC))
		var phantom_shown := tl(PassiveCatalog.display_name(PHANTOM))
		check(exec_shown == String(translated[0]) and tl(PassiveCatalog.display_name(LONE)) == String(translated[1])
			and tl(PassiveCatalog.display_name(HEAVY)) == String(translated[2]) and phantom_shown == String(PHANTOM_NAMES[locale])
			and exec_shown != phantom_shown
			and exec_shown != tl("skill_tree.compact_phantom_executioner", "compact skill node"),
			"%s: translated names; Executioner differs from the Phantom Executioner (full and compact)" % locale)
	gl.set_locale_now("de")
	check(tl("skill_tree.compact_phantom_executioner", "compact skill node") == PHANTOM_COMPACT_DE
		and tl(PassiveCatalog.display_name(EXEC)) != PHANTOM_COMPACT_DE,
		"DE: the compact Phantom node label Henker is never the trait's name")
	gl.set_locale_now("en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders;
	# the catalog's description keys too; the name keys carry the exact
	# DE / PL names.
	var catalogs := _po_catalogs()
	var name_key_list := ["king.executioner", "king.lone_survivor", "king.heavyweight"]
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message: String in NEW_MESSAGES:
			present = present and _po_has(catalogs, language, message)
		for trait_id in SURVIVAL:
			present = present and _po_key(catalogs, language, PassiveCatalog.description(trait_id))
		if TRANSLATED_NAMES.has(language):
			var translated: Array = TRANSLATED_NAMES[language]
			var language_catalog: Dictionary = catalogs.get(language, {})
			for index in range(3):
				present = present and String(language_catalog.get("\u0004" + String(name_key_list[index]), "")) == String(translated[index])
		check(present, "%s.po carries every new survival message (names translated in DE / PL)" % language)


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	# Executioner's exact cross-multiplied threshold (strictly below).
	check(not TraitSet.is_target_below_percent(30.0, 100.0, 30) and TraitSet.is_target_below_percent(29.999, 100.0, 30)
		and not TraitSet.is_target_below_percent(30.001, 100.0, 30),
		"30 of 100 is not below 30 percent; 29.999 is, 30.001 is not")
	check(not TraitSet.is_target_below_percent(24.75, 82.5, 30) and TraitSet.is_target_below_percent(24.749, 82.5, 30)
		and not TraitSet.is_target_below_percent(AT_THRESHOLD, TARGET_MAX, 30)
		and TraitSet.is_target_below_percent(BELOW_THRESHOLD, TARGET_MAX, 30),
		"fractional and large maxima: exactly 30 percent is never below (no float noise), a hair less is")
	check(not TraitSet.is_target_below_percent(0.0, 100.0, 30) and not TraitSet.is_target_below_percent(-1.0, 100.0, 30)
		and not TraitSet.is_target_below_percent(10.0, 0.0, 30) and not TraitSet.is_target_below_percent(NAN, 100.0, 30)
		and not TraitSet.is_target_below_percent(10.0, INF, 30) and not TraitSet.is_target_below_percent(10.0, 100.0, 0)
		and not TraitSet.is_target_below_percent(10.0, 100.0, 100) and TraitSet.is_target_below_percent(0.5, 100.0, 1),
		"dead, invalid or non-finite targets and percents outside 1..99 never count")
	# Lone Survivor's inclusive radius.
	check(not TraitSet.is_isolated(RADIUS, RADIUS) and TraitSet.is_isolated(RADIUS + EDGE, RADIUS)
		and not TraitSet.is_isolated(RADIUS - EDGE, RADIUS) and TraitSet.is_isolated(INF, RADIUS)
		and not TraitSet.is_isolated(0.0, RADIUS) and not TraitSet.is_isolated(NAN, RADIUS) and not TraitSet.is_isolated(INF, 0.0),
		"an enemy at exactly 3 m cancels it, beyond it is isolated; none at all is isolated; unknown never")
	# Sanitizing: string keys, a whole float percent, the bounds.
	check(TraitSet.sanitize_condition({"kind": "wounded_target", "channel": "weapon_damage", "value": 0.35, "below_percent": 30.0})
			== {"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": 30}
		and TraitSet.sanitize_condition({"kind": "isolation", "channel": "weapon_damage", "value": 0.2, "radius": 10.0}).size() == 4
		and TraitSet.sanitize_condition({"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": 99}).size() == 4
		and TraitSet.sanitize_condition({"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": 1}).size() == 4,
		"string keys and a whole float percent are accepted; the bounds 1, 99 and a 10 m radius are valid")
	var origin := PassiveCatalog.achievement_origin(DUG_OUT)
	var bad_conditions: Array = [
		{"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35},
		{"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": 0},
		{"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": 100},
		{"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": 30.5},
		{"kind": &"wounded_target", "channel": DAMAGE, "value": 0.35, "below_percent": "30"},
		{"kind": &"wounded_target", "channel": WALK, "value": 0.35, "below_percent": 30},
		{"kind": &"wounded_target", "channel": DAMAGE, "value": 0.0, "below_percent": 30},
		{"kind": &"isolation", "channel": DAMAGE, "value": 0.2},
		{"kind": &"isolation", "channel": DAMAGE, "value": 0.2, "radius": 0.0},
		{"kind": &"isolation", "channel": DAMAGE, "value": 0.2, "radius": 10.5},
		{"kind": &"isolation", "channel": DAMAGE, "value": 0.2, "radius": INF},
		{"kind": &"isolation", "channel": ARMOUR, "value": 0.2, "radius": 3.0},
		{"kind": &"isolation", "channel": HP, "value": 0.2, "radius": 3.0},
		{"kind": &"isolation", "channel": DAMAGE, "value": NAN, "radius": 3.0}]
	var dropped := true
	var reported := true
	for condition: Variant in bad_conditions:
		dropped = dropped and TraitSet.sanitize_condition(condition).is_empty()
		var row := {"id": &"survival_probe", "origin": origin, "name": "Probe", "description": "A probe.", "icon": &"node",
			"category": &"offensive", "condition": condition}
		var problems := PassiveTraits.validate([row])
		reported = reported and problems.size() == 1 and problems[0].contains("malformed condition")
		dropped = dropped and PassiveTraits.build_set([row], [&"survival_probe"]).conditions().is_empty()
	check(dropped, "every malformed survival condition is dropped by the set (14 cases)")
	check(reported, "every malformed survival condition is reported by validate() (14 cases)")
	# The live sets.
	var lone_set := PassiveTraits.run_set([LONE])
	check(lone_set.is_neutral() and lone_set.factor(DAMAGE) == 1.0 and lone_set.live_factor(DAMAGE, 100.0, 100.0, 0.0) == 1.0
		and near(lone_set.live_factor(DAMAGE, 100.0, 100.0, 0.0, INF), LONE_FACTOR)
		and lone_set.live_factor(DAMAGE, 100.0, 100.0, 0.0, RADIUS) == 1.0
		and near(lone_set.live_factor(DAMAGE, 100.0, 100.0, 0.0, RADIUS + EDGE), LONE_FACTOR)
		and lone_set.live_factor(WALK, 100.0, 100.0, 0.0, INF) == 1.0 and lone_set.isolation_radius() == RADIUS,
		"Lone Survivor: no unconditional part, x1.20 only while isolated (unknown = off), weapon damage only")
	var exec_set := PassiveTraits.run_set([EXEC])
	check(exec_set.is_neutral() and exec_set.live_factor(DAMAGE, 1.0, 100.0, 0.0, INF) == 1.0
		and exec_set.wounded_rules() == PackedFloat64Array([30.0, 0.35]) and exec_set.isolation_radius() == 0.0
		and near(TraitSet.wounded_bonus(exec_set.wounded_rules(), BELOW_THRESHOLD, TARGET_MAX), 0.35)
		and TraitSet.wounded_bonus(exec_set.wounded_rules(), AT_THRESHOLD, TARGET_MAX) == 0.0,
		"Executioner: never part of the player-side sum; its one [30, 0.35] rule is resolved per target")
	var heavy_set := PassiveTraits.run_set([HEAVY])
	check(near(heavy_set.factor(HP), 1.30) and near(heavy_set.factor(WALK), HEAVY_WALK_FACTOR)
		and near(heavy_set.apply(HP, 100.0), 130.0) and heavy_set.conditions().is_empty() and heavy_set.factor(DAMAGE) == 1.0,
		"Heavyweight: x1.30 maximum health, x0.88 walking, nothing conditional, no damage")
	# Order-independent composition (every order of each triple).
	var orders: Array = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
	var same_triple := true
	var same_risk := true
	var same_stats := true
	for order: Array in orders:
		var offensive: Array = []
		var risky: Array = []
		var stats: Array = []
		for index: int in order:
			offensive.append([GLASS, PREDATOR, EXEC][index])
			risky.append([LAST, LONE, EXEC][index])
			stats.append([GLASS, HEAVY, IRON_SKIN][index])
		var runtime := TraitRuntime.new(PassiveTraits.run_set(offensive))
		same_triple = same_triple and near(float(runtime.call("weapon_damage_sum", 100.0, 100.0, INF)), 0.30) \
			and near(float(runtime.call("elite_bonus")), 0.25) and runtime.call("wounded_rules") == PackedFloat64Array([30.0, 0.35])
		var risk := TraitRuntime.new(PassiveTraits.run_set(risky))
		same_risk = same_risk and near(float(risk.call("weapon_damage_factor", 29.0, 100.0, INF)), LAST_LONE_FACTOR) \
			and near(float(risk.call("weapon_damage_factor", 29.0, 100.0, RADIUS)), LAST_FACTOR) \
			and near(float(risk.call("weapon_damage_factor", 30.0, 100.0, INF)), LONE_FACTOR)
		var built := PassiveTraits.run_set(stats)
		same_stats = same_stats and near(built.factor(HP), 1.05) and near(built.factor(WALK), HEAVY_IRON_WALK_FACTOR) \
			and near(built.sum(ARMOUR), 0.15)
	check(same_triple, "Glass Cannon + Predator + Executioner: sum 0.30, elite 0.25, one rule, in all six orders")
	check(same_risk, "Last Stand + Lone Survivor + Executioner: x1.60 low and isolated, x1.40 crowded, x1.20 healthy, all orders")
	check(same_stats, "Glass Cannon + Heavyweight + Iron Skin: x1.05 health, x0.80 walking, armour points kept, all orders")
	# The payload contact rule (the real script, fields stamped as the trigger does).
	var Payload: Script = load(PAYLOAD_SCRIPT)
	var wounded := target_node(BELOW_THRESHOLD, TARGET_MAX)
	var at_line := target_node(AT_THRESHOLD, TARGET_MAX)
	var healthy := target_node(HEALTHY, TARGET_MAX)
	var dead := target_node(0.0, TARGET_MAX)
	var wounded_elite := target_node(BELOW_THRESHOLD, TARGET_MAX, true)
	var healthy_elite := target_node(HEALTHY, TARGET_MAX, true)
	var elite_boss := target_node(BELOW_THRESHOLD, TARGET_MAX, true, true)
	var neutral: RefCounted = Payload.new()
	check((neutral.get("trait_wounded_rules") as PackedFloat64Array).is_empty() and float(neutral.get("trait_damage_sum")) == 0.0
		and float(neutral.get("trait_elite_bonus")) == 0.0 and float(neutral.call("direct_hit_damage", 200.0, wounded)) == 200.0
		and float(neutral.call("direct_hit_damage", 200.0)) == 200.0,
		"a payload built elsewhere is neutral even against a wounded target (bit-exact)")
	var exec_payload: RefCounted = Payload.new()
	exec_payload.set("trait_wounded_rules", PackedFloat64Array([30.0, 0.35]))
	check(near(float(exec_payload.call("direct_hit_damage", 100.0, wounded)), 135.0)
		and float(exec_payload.call("direct_hit_damage", 100.0, at_line)) == 100.0
		and float(exec_payload.call("direct_hit_damage", 100.0, healthy)) == 100.0
		and float(exec_payload.call("direct_hit_damage", 100.0, dead)) == 100.0
		and float(exec_payload.call("direct_hit_damage", 100.0, null)) == 100.0
		and float(exec_payload.call("direct_hit_damage", 100.0)) == 100.0,
		"Executioner alone: x1.35 strictly below 30 percent; exactly 30, healthy, dead, null and the target-less form stay 100")
	var glass_payload: RefCounted = Payload.new()
	glass_payload.set("trait_damage_mult", GLASS_FACTOR)
	glass_payload.set("trait_damage_sum", 0.30)
	glass_payload.set("trait_wounded_rules", PackedFloat64Array([30.0, 0.35]))
	check(near(float(glass_payload.call("direct_hit_damage", 100.0, wounded)), 165.0)
		and near(float(glass_payload.call("direct_hit_damage", 100.0, healthy)), 130.0)
		and not near(float(glass_payload.call("direct_hit_damage", 100.0, wounded)), 175.5, 1e-3),
		"Glass Cannon + Executioner: x1.65 on a wounded target (added, never x1.755), x1.30 otherwise")
	var predator_payload: RefCounted = Payload.new()
	predator_payload.set("trait_elite_damage_mult", PREDATOR_FACTOR)
	predator_payload.set("trait_elite_bonus", 0.25)
	predator_payload.set("trait_wounded_rules", PackedFloat64Array([30.0, 0.35]))
	check(near(float(predator_payload.call("direct_hit_damage", 100.0, wounded_elite)), 160.0)
		and near(float(predator_payload.call("direct_hit_damage", 100.0, healthy_elite)), 125.0)
		and near(float(predator_payload.call("direct_hit_damage", 100.0, wounded)), 135.0)
		and float(predator_payload.call("direct_hit_damage", 100.0, healthy)) == 100.0
		and not near(float(predator_payload.call("direct_hit_damage", 100.0, wounded_elite)), COMPOUNDED_PRED_EXEC * 100.0, 1e-3),
		"Predator + Executioner: x1.60 wounded elite (never x1.6875), x1.25 healthy elite, x1.35 wounded ordinary, x1.0 otherwise")
	check(near(float(predator_payload.call("direct_hit_damage", 100.0, elite_boss)), 160.0)
		and not near(float(predator_payload.call("direct_hit_damage", 100.0, elite_boss)), ELITE_BOSS_TWICE * 100.0, 1e-3),
		"an elite that is also a boss: the elite-and-boss part counts once (x1.60, never x1.85)")
	var clamped: RefCounted = Payload.new()
	clamped.set("trait_damage_mult", 3.0)
	clamped.set("trait_damage_sum", 2.5)
	clamped.set("trait_wounded_rules", PackedFloat64Array([30.0, 0.35]))
	check(near(float(clamped.call("direct_hit_damage", 100.0, wounded)), 300.0), "one clamp: at most x3.0 even with the bonus")
	var copies := [exec_payload.call("make_follow_up", 1.0), exec_payload.call("make_boosted", null, false, 0.0)]
	var copied := true
	for copy: Variant in copies:
		copied = copied and (copy as RefCounted).get("trait_wounded_rules") == PackedFloat64Array([30.0, 0.35]) \
			and near(float((copy as RefCounted).call("direct_hit_damage", 100.0, wounded)), 135.0)
	check(copied, "a Double Blast follow-up and a boosted salvo keep the frozen rules")
	exec_payload.set("damage", 100.0)
	check(float(exec_payload.call("hit_damage", wounded, false)) == 100.0 and float(exec_payload.call("hit_damage", healthy, false)) == 100.0,
		"hit_damage (bleed, Heavy Impact, reference) never includes the bonus")
	healthy.set("health", BELOW_THRESHOLD)
	wounded.set("health", HEALTHY)
	check(near(float(exec_payload.call("direct_hit_damage", 100.0, healthy)), 135.0)
		and float(exec_payload.call("direct_hit_damage", 100.0, wounded)) == 100.0,
		"the target's CURRENT health decides at contact (the same payload, the targets swapped)")
	for node: Node in [wounded, at_line, healthy, dead, wounded_elite, healthy_elite, elite_boss]:
		node.free()
	# The bounded isolation scan over real Node3D lifetimes (inside the tree).
	var runtime := TraitRuntime.new(PassiveTraits.run_set([LONE]))
	var origin_point := Vector3(5.0, 0.5, -7.0)
	var at_edge := Node3D.new()
	root.add_child(at_edge)
	at_edge.global_position = origin_point + Vector3(RADIUS, 0.0, 0.0)
	check(float(runtime.call("nearest_enemy_distance", origin_point, [at_edge])) == RADIUS
		and int(runtime.get("isolation_scans")) == 1 and int(runtime.get("last_isolation_visited")) == 1,
		"an enemy at exactly 3 m: distance 3.0 (one scan, one visit)")
	at_edge.global_position = origin_point + Vector3(0.0, 0.0, -(RADIUS + EDGE))
	check(float(runtime.call("nearest_enemy_distance", origin_point, [at_edge])) > RADIUS,
		"moved a hair beyond 3 m on another axis: beyond the radius (its CURRENT position)")
	var above := Node3D.new()
	root.add_child(above)
	above.global_position = origin_point + Vector3(1.0, LEVEL_GAP, 0.0)
	var higher := Node3D.new()
	root.add_child(higher)
	higher.global_position = origin_point + Vector3(0.0, LEVEL_GAP + 0.125, 1.0)
	check(float(runtime.call("nearest_enemy_distance", origin_point, [higher])) == INF
		and float(runtime.call("nearest_enemy_distance", origin_point, [above])) == 1.0,
		"the level rule: 1.625 m above never counts, exactly 1.5 m above does")
	var detached := Node3D.new()
	var queued := Node3D.new()
	root.add_child(queued)
	queued.global_position = origin_point + Vector3(0.5, 0.0, 0.0)
	queued.queue_free()
	var freed := Node3D.new()
	freed.free()
	check(float(runtime.call("nearest_enemy_distance", origin_point, [detached, queued, freed, 7, null])) == INF,
		"detached, queued, freed and junk candidates never count")
	detached.free()
	var visits_before := int(runtime.get("isolation_visited"))
	check(float(runtime.call("nearest_enemy_distance", origin_point, [above, at_edge, higher])) == 1.0
		and int(runtime.get("last_isolation_visited")) == 1 and int(runtime.get("isolation_visited")) == visits_before + 1,
		"the scan stops at the first enemy inside the radius (one visit)")
	var bare := TraitRuntime.new(PassiveTraits.run_set([EXEC, HEAVY]))
	check(float(bare.call("nearest_enemy_distance", origin_point, [above])) == 0.0 and int(bare.get("isolation_scans")) == 0
		and not bool(bare.call("has_isolation")), "without Lone Survivor nothing is scanned at all")
	for node: Node in [at_edge, above, higher]:
		node.queue_free()
	# HUD entry kinds.
	var hud := TraitRuntime.new(PassiveTraits.run_set([EXEC, LONE, HEAVY]))
	var alone: Array[Dictionary] = hud.call("hud_entries", 100.0, 100.0, -1, INF)
	var crowded: Array[Dictionary] = hud.call("hud_entries", 100.0, 100.0, -1, 2.0)
	check(alone.size() == 3 and StringName(alone[0]["kind"]) == &"wounded_target" and bool(alone[0]["active"])
		and near(float(alone[0]["bonus"]), 0.35) and int(alone[0].get("threshold", 0)) == 30
		and StringName(alone[1]["kind"]) == &"isolation" and bool(alone[1]["active"]) and near(float(alone[1]["bonus"]), 0.20)
		and StringName(alone[2]["kind"]) == &"" and bool(alone[2]["active"]),
		"HUD entries: Executioner armed with +0.35 below 30, Lone Survivor active while alone, Heavyweight by name")
	check(not bool(crowded[1]["active"]) and float(crowded[1]["bonus"]) == 0.0 and bool(crowded[0]["active"]),
		"HUD entries: Lone Survivor inactive with an enemy at 2 m; Executioner stays armed")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	var profile := ProfileData.create(ProfileOwner.local_owner())
	var none := true
	for trait_id in SURVIVAL:
		none = none and not PassiveRules.is_owned(profile, trait_id)
	check(none, "a fresh profile owns no survival trait")
	check(profile.grant_achievement(DUG_OUT) and PassiveRules.is_owned(profile, EXEC)
		and not PassiveRules.is_owned(profile, LONE) and not PassiveRules.is_owned(profile, HEAVY),
		"Dug Out owns exactly Executioner")
	profile.grant_achievement(HUNTED)
	check(PassiveRules.owned_passives(profile) == [EXEC, LONE], "The Hunter Becomes the Hunted adds Lone Survivor")
	profile.grant_achievement(FULL_ROSTER)
	check(PassiveRules.owned_passives(profile) == SURVIVAL, "Full Roster adds Heavyweight: exactly the three, catalog order")
	profile.revision = 1
	var decoded: Variant = ProfileCodec.decode(ProfileCodec.encode(profile), ProfileOwner.local_owner())
	var loaded: ProfileData = decoded.profile if int(decoded.status) == ProfileCodec.Status.OK else null
	check(loaded != null and PassiveRules.owned_passives(loaded) == SURVIVAL,
		"a stored save with the achievements owns all three at once (retroactive)")
	profile.economy.credit_units(REAPER, 20 * 1800)
	check(bool(SharedRules.purchase(profile, REAPER, &"shared.cure_capacity").ok) and bool(SharedRules.respec(profile).ok)
		and PassiveRules.owned_passives(profile) == SURVIVAL, "a shared purchase + respec removes nothing (permanent)")
	check(await fresh_profile([]), "a service profile without the achievements")
	var refused: Dictionary = gp.equip_passive(GUN, 0, EXEC)
	check(not bool(refused.ok) and StringName(refused.reason) == PassiveRules.REASON_NOT_OWNED and gp.get_run_passives(GUN).is_empty(),
		"the service refuses an unowned survival trait")
	check(await fresh_profile(ALL_THREE), "all three earned on a service profile")
	var auto_equipped := false
	for character_id in CHARACTER_IDS:
		auto_equipped = auto_equipped or not (gp.get_run_passives(character_id) as Array).is_empty()
	check(not auto_equipped, "earning them equips nothing for any character")
	var plain_views := {}
	for character_id in CHARACTER_IDS:
		plain_views[character_id] = gp.get_character_stat_view(character_id)
	for trait_id in [EXEC, LONE]:
		var every := true
		var preview_same := true
		for character_id in CHARACTER_IDS:
			every = every and bool(gp.equip_passive(character_id, 0, trait_id).ok) and gp.get_run_passives(character_id) == [trait_id]
			var view: Dictionary = gp.get_character_stat_view(character_id)
			var plain_view: Dictionary = plain_views[character_id]
			for key: String in ["max_hp", "armour", "walk_effective", "luck"]:
				preview_same = preview_same and float(view.get(key, -1.0)) == float(plain_view.get(key, -2.0))
		check(every and preview_same, "%s: every character equips it in the free slot; the stat preview is unchanged" % trait_id)
	var heavy_every := true
	var heavy_preview := true
	for character_id in CHARACTER_IDS:
		heavy_every = heavy_every and bool(gp.equip_passive(character_id, 0, HEAVY).ok) and gp.get_run_passives(character_id) == [HEAVY]
		var view: Dictionary = gp.get_character_stat_view(character_id)
		heavy_preview = heavy_preview and near(float(view.get("max_hp", 0.0)), float(HEAVY_HP[character_id]), 1e-9) \
			and near(float(view.get("max_hp_tree", 0.0)), float(BASE_HP[character_id])) \
			and near(float(view.get("walk_effective", 0.0)), float(HEAVY_WALK[character_id]), 1e-9) \
			and near(float(view.get("walk_tree", 0.0)), float(BASE_WALK[character_id]))
	check(heavy_every and heavy_preview,
		"Heavyweight: every character; the preview shows 130 / 143 / 156 HP and 7.04 / 7.48 / 6.6 m/s (bases kept)")
	var StatText: Script = load(STAT_TEXT_SCRIPT)
	var lines: PackedStringArray = StatText.call("lines", gp.get_character_stat_view(GUN))
	check(lines.has("Health: 130 HP (base 100 HP)") and lines.has("Walking Speed: 7.04 m/s (base 8 m/s)"),
		"the Gunslinger's stat text: 130 HP (base 100) and 7.04 m/s (base 8)")
	var build: RefCounted = gp.capture_run_build(GUN)
	var frozen_set: RefCounted = build.call("traits")
	check(frozen_set != null and frozen_set.call("ids") == [HEAVY] and near(float(build.call("run_max_hp")), 130.0),
		"the frozen build holds Heavyweight (130 HP)")
	check(bool(gp.equip_passive(GUN, 0, EXEC).ok) and frozen_set.call("ids") == [HEAVY] and near(float(build.call("run_max_hp")), 130.0),
		"a later loadout change never reaches the frozen build (no live profile read)")
	# Combinations in the preview (the max_hp / walk_speed channels).
	check(await fresh_profile(ALL_THREE + [DUNE_SURVIVOR, RESTLESS_DEAD, INTO_THE_DEPTHS], {GUN: [GLASS, HEAVY]}, 3),
		"Glass Cannon + Heavyweight equipped (three slots bought)")
	check(near(float(gp.get_character_stat_view(GUN).get("max_hp", 0.0)), GLASS_HEAVY_HP),
		"Glass Cannon + Heavyweight: 105 HP (added: -0.25 + 0.30), never 97.5")
	check(bool(gp.equip_passive(GUN, 0, GAMBLER).ok) and near(float(gp.get_character_stat_view(GUN).get("max_hp", 0.0)), GAMBLER_HEAVY_HP),
		"Gambler + Heavyweight: 115 HP (added: -0.15 + 0.30)")
	check(bool(gp.equip_passive(GUN, 0, IRON_SKIN).ok)
		and near(float(gp.get_character_stat_view(GUN).get("walk_effective", 0.0)), 8.0 * HEAVY_IRON_WALK_FACTOR, 1e-9),
		"Iron Skin + Heavyweight: 6.4 m/s (added: -0.08 - 0.12)")


# ---------------------------------------------------------------- neutral --

func _test_neutral() -> void:
	# All three OWNED, none equipped: exactly the plain run.
	check(await fresh_profile(ALL_THREE), "all three owned, none equipped")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the plain Gunslinger arena composed"):
		return
	var player: Node = arena.get("player")
	var runtime := runtime_of(arena)
	check(runtime != null and bool(runtime.call("is_empty")) and not bool(runtime.call("has_isolation"))
		and not bool(runtime.call("has_wounded_rules")) and factor_of(arena) == 1.0 and isolation_of(arena) == 0.0,
		"no equipped trait: an empty runtime, factor exactly 1.0, nothing to scan")
	check(float(state_of(arena).get("max_hp")) == 100.0 and float(player.call("get_walk_speed")) == 8.0,
		"exactly 100 HP and 8 m/s")
	(player.get("combat_rng") as RandomNumberGenerator).seed = RNG_SEED
	var healthy := await strike(arena, 4.5, "walker", HEALTHY)
	var low := await strike(arena, 4.5, "walker", BELOW_THRESHOLD)
	var low_elite := await strike(arena, 4.5, "elite", BELOW_THRESHOLD)
	plain_rng_state = int((player.get("combat_rng") as RandomNumberGenerator).state)
	if require(healthy.get("payload") != null and low.get("payload") != null and low_elite.get("payload") != null,
			"three real plain shots captured"):
		var payload: RefCounted = low.payload
		check(float(payload.get("trait_damage_mult")) == 1.0 and float(payload.get("trait_elite_damage_mult")) == 0.0
			and (payload.get("trait_wounded_rules") as PackedFloat64Array).is_empty() and float(payload.get("trait_damage_sum")) == 0.0
			and float(payload.get("trait_elite_bonus")) == 0.0, "the plain payload keeps every trait default")
		check(scaled(healthy, 1.0) and scaled(low, 1.0) and scaled(low_elite, 1.0),
			"the plain shots deal the plain hit, a wounded target and a wounded elite included")
		plain_unit[GUN] = per_hit(healthy)
		check(int(runtime.get("isolation_scans")) == 0, "no isolation scan in the plain run")
	check((player.call("trait_hud_lines") as Array).is_empty(), "no trait HUD line")
	var reaper: Node = await new_arena(1)
	if require(reaper != null, "the plain Reaper arena composed"):
		var swing := await strike(reaper, 1.4, "walker", BELOW_THRESHOLD)
		if require(swing.get("payload") != null, "a real plain swing captured"):
			check(scaled(swing, 1.0) and bool(swing.alive), "the plain swing on a wounded Walker: the plain hit")
			plain_unit[REAPER] = per_hit(swing)


# ------------------------------------------------------------ executioner --

func _test_executioner() -> void:
	# No new RNG: the same seeded attacks with all three survival traits.
	check(await fresh_profile(ALL_THREE, {GUN: [EXEC, LONE, HEAVY]}, 3), "all three equipped (RNG control)")
	var control: Node = await new_arena(0)
	if require(control != null, "the RNG control arena composed"):
		var control_player: Node = control.get("player")
		(control_player.get("combat_rng") as RandomNumberGenerator).seed = RNG_SEED
		await strike(control, 4.5, "walker", HEALTHY)
		await strike(control, 4.5, "walker", BELOW_THRESHOLD)
		await strike(control, 4.5, "elite", BELOW_THRESHOLD)
		check(int((control_player.get("combat_rng") as RandomNumberGenerator).state) == plain_rng_state,
			"the same seeded attacks leave the combat RNG exactly where the plain run left it")
	check(await fresh_profile([DUG_OUT], {GUN: [EXEC], REAPER: [EXEC]}), "Executioner equipped (Gunslinger, Reaper)")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Executioner Gunslinger arena composed"):
		return
	var player: Node = arena.get("player")
	check(factor_of(arena) == 1.0 and isolation_of(arena) == 0.0 and float(player.call("get_trait_elite_weapon_damage_factor")) == 1.0,
		"the player-side factor stays x1.0 (the bonus is target-side), nothing scanned")
	var at_line := await strike(arena, 4.5, "walker", AT_THRESHOLD)
	var below := await strike(arena, 4.5, "walker", BELOW_THRESHOLD)
	var above := await strike(arena, 4.5, "walker", ABOVE_THRESHOLD)
	if require(at_line.get("payload") != null and below.get("payload") != null and above.get("payload") != null,
			"three real Executioner shots captured"):
		var payload: RefCounted = below.payload
		check(float(payload.get("trait_damage_mult")) == 1.0 and float(payload.get("trait_elite_damage_mult")) == 0.0
			and payload.get("trait_wounded_rules") == PackedFloat64Array([30.0, 0.35]) and float(payload.get("trait_damage_sum")) == 0.0
			and float(payload.get("trait_elite_bonus")) == 0.0, "the trigger freezes the [30, 0.35] rule and a zero player-side sum")
		check(scaled(at_line, 1.0), "exactly 30 percent of the maximum before the hit: the plain hit")
		check(scaled(below, EXEC_FACTOR) and near(per_hit(below), float(plain_unit.get(GUN, -1.0)) * EXEC_FACTOR, 1e-6),
			"strictly below 30 percent: exactly x1.35 of the plain run's shot")
		check(scaled(above, 1.0), "a hair above 30 percent: the plain hit")
		check(bool(below.alive) and near(float(below.after), BELOW_THRESHOLD - float(below.loss), 1e-6) and float(below.after) > 0.0,
			"the boosted hit only adds damage: the target lives on (never an instant kill)")
	# The target's health at CONTACT decides (the bullet is still flying).
	var turned_low := await strike(arena, 7.5, "walker", HEALTHY, func(enemy: Node) -> void: enemy.set("health", BELOW_THRESHOLD))
	var turned_high := await strike(arena, 7.5, "walker", BELOW_THRESHOLD, func(enemy: Node) -> void: enemy.set("health", HEALTHY))
	check(bool(turned_low.get("flying", false)) and bool(turned_high.get("flying", false)),
		"both real bullets were still in flight when the target's health changed")
	check(scaled(turned_low, EXEC_FACTOR), "healthy at the trigger, wounded at contact: x1.35")
	check(scaled(turned_high, 1.0), "wounded at the trigger, healed before contact: the plain hit")
	# A real boss (bosses included) and every shipped boss type at contact.
	var boss := await strike(arena, 3.0, ABOMINATION, BELOW_THRESHOLD)
	if require(boss.get("payload") != null, "a real shot at a wounded Dune Abomination"):
		check(scaled(boss, EXEC_FACTOR) and bool(boss.alive), "a REAL wounded Dune Abomination takes exactly x1.35 and lives on")
	var probe: RefCounted = trigger(arena, Vector3.RIGHT)
	arena.combat.clear_transient_actors(null)
	var axes := clear_axes(arena, 8.0)
	var away := axes[0] if not axes.is_empty() else Vector3.RIGHT
	var all_bosses := probe != null
	for path: String in BOSS_DEFINITIONS:
		var real_boss: Node3D = spawn_target(arena, path, (player as Node3D).global_position + away * 7.0)
		await physics(2)
		if real_boss == null or probe == null:
			all_bosses = false
			continue
		wound(real_boss, BELOW_THRESHOLD)
		var low_amount := float(probe.call("direct_hit_damage", 100.0, real_boss))
		wound(real_boss, AT_THRESHOLD)
		var line_amount := float(probe.call("direct_hit_damage", 100.0, real_boss))
		all_bosses = all_bosses and real_boss.is_in_group(&"bosses") and near(low_amount, 135.0) and line_amount == 100.0
		real_boss.queue_free()
		await physics(2)
	arena.combat.clear_transient_actors(null)
	check(all_bosses, "all five boss types: x1.35 strictly below 30 percent, plain at exactly 30")
	check(hud_text(arena).contains(HUD_EN[0]), "HUD: Executioner: +35% vs enemies below 30% health")
	gl.set_locale_now("de")
	check(hud_text(arena).contains(HUD_DE[0]), "HUD DE: Scharfrichter")
	gl.set_locale_now("pl")
	check(hud_text(arena).contains(HUD_PL[0]), "HUD PL: Egzekutor")
	gl.set_locale_now("en")
	# The Desert Reaper: a REAL direct MELEE swing; the bleed basis stays plain.
	var reaper: Node = await new_arena(1)
	if require(reaper != null, "the Executioner Reaper arena composed"):
		var swing := await strike(reaper, 1.4, "walker", BELOW_THRESHOLD)
		var line_swing := await strike(reaper, 1.4, "walker", AT_THRESHOLD)
		if require(swing.get("payload") != null and line_swing.get("payload") != null, "two real Executioner swings captured"):
			check(scaled(swing, EXEC_FACTOR) and near(per_hit(swing), float(plain_unit.get(REAPER, -1.0)) * EXEC_FACTOR, 1e-6),
				"a REAL swing on a wounded Walker: exactly x1.35 of the plain swing")
			check(scaled(line_swing, 1.0), "a REAL swing at exactly 30 percent: the plain hit")
			check(float((swing.payload as RefCounted).call("hit_damage", null, false)) == plain_hit(swing.payload),
				"the swing's bleed basis (hit_damage) is the plain amount")
	# Last Stand + Executioner: one channel, added.
	check(await fresh_profile([DUG_OUT, LONG_NIGHT], {GUN: [LAST, EXEC]}, 2), "Last Stand + Executioner equipped")
	var risky: Node = await new_arena(0)
	if require(risky != null, "the Last Stand arena composed"):
		state_of(risky).set("hp", 29.0)
		var low_low := await strike(risky, 4.5, "walker", BELOW_THRESHOLD)
		var low_high := await strike(risky, 4.5, "walker", HEALTHY)
		state_of(risky).set("hp", 30.0)
		var high_low := await strike(risky, 4.5, "walker", BELOW_THRESHOLD)
		var low_payload: RefCounted = low_low.get("payload")
		check(low_payload != null and scaled(low_low, LAST_EXEC_FACTOR) and near(float(low_payload.get("trait_damage_sum")), 0.40),
			"Last Stand active + a wounded target: exactly x1.75 (0.40 frozen at the trigger + 0.35 at contact)")
		check(scaled(low_high, LAST_FACTOR), "Last Stand active, a healthy target: x1.40")
		check(scaled(high_low, EXEC_FACTOR), "exactly 30 of 100 player health (Last Stand off), a wounded target: x1.35")
	# Predator + Executioner: elite and boss parts at contact, counted once.
	check(await fresh_profile([DUG_OUT, ABOMINATION_SLAYER], {GUN: [PREDATOR, EXEC]}, 2), "Predator + Executioner equipped")
	var hunter: Node = await new_arena(0)
	if require(hunter != null, "the Predator arena composed"):
		var elite_low := await strike(hunter, 4.5, "elite", BELOW_THRESHOLD)
		var elite_high := await strike(hunter, 4.5, "elite", HEALTHY)
		var plain_low := await strike(hunter, 4.5, "walker", BELOW_THRESHOLD)
		var boss_low := await strike(hunter, 3.0, ABOMINATION, BELOW_THRESHOLD)
		check(scaled(elite_low, PRED_EXEC_FACTOR) and not scaled(elite_low, COMPOUNDED_PRED_EXEC),
			"a REAL wounded elite: exactly x1.60 (added), never x1.6875")
		check(scaled(elite_high, PREDATOR_FACTOR) and scaled(plain_low, EXEC_FACTOR),
			"a healthy elite x1.25; a wounded ordinary Walker x1.35")
		check(scaled(boss_low, PRED_EXEC_FACTOR) and bool(boss_low.get("alive", false)),
			"a REAL wounded Dune Abomination: exactly x1.60 and alive")
		var elite_payload: RefCounted = elite_low.get("payload")
		var elite_boss: Node3D = spawn_target(hunter, ABOMINATION, (hunter.get("player") as Node3D).global_position + Vector3(0.0, 0.0, 7.0))
		await physics(2)
		if require(elite_boss != null and elite_payload != null, "a real Abomination marked elite"):
			elite_boss.set("is_elite", true)
			wound(elite_boss, BELOW_THRESHOLD)
			check(near(float(elite_payload.call("direct_hit_damage", 100.0, elite_boss)), 160.0),
				"a real boss that is also elite: the part counts once (x1.60, never x1.85)")
			elite_boss.queue_free()
			await physics(2)
	check(await fresh_profile([DUG_OUT, ABOMINATION_SLAYER, DUNE_SURVIVOR], {GUN: [GLASS, PREDATOR, EXEC]}, 3),
		"Glass Cannon + Predator + Executioner in three slots")
	var triple: Node = await new_arena(0)
	if require(triple != null, "the three-slot arena composed"):
		var triple_boss := await strike(triple, 3.0, ABOMINATION, BELOW_THRESHOLD)
		var triple_walker := await strike(triple, 4.5, "walker", HEALTHY)
		check(scaled(triple_boss, GLASS_PRED_EXEC_FACTOR), "a REAL wounded boss: exactly x1.90 (0.30 + 0.25 + 0.35, one clamp)")
		check(scaled(triple_walker, GLASS_FACTOR), "a healthy ordinary Walker: x1.30 only")


# ------------------------------------------------------------------- lone --

func _test_lone() -> void:
	check(await fresh_profile([HUNTED], {GUN: [LONE], REAPER: [LONE]}), "Lone Survivor equipped (Gunslinger, Reaper)")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Lone Survivor arena composed"):
		return
	var player: Node3D = arena.get("player")
	var runtime := runtime_of(arena)
	check(bool(runtime.call("has_isolation")) and float(runtime.call("isolation_radius")) == RADIUS,
		"the runtime knows the 3 m radius")
	check(isolation_of(arena) == INF and near(factor_of(arena), LONE_FACTOR), "no living enemy at all: isolated, x1.20")
	check(hud_text(arena).contains(HUD_EN[1]), "HUD: Lone Survivor (active)")
	# The inclusive boundary on exact grid positions.
	var origin := snap_player(arena)
	var edge := spawn_target(arena, "walker", origin + Vector3(6.0, 0.0, 0.0))
	if not require(edge != null, "a Walker for the boundary"):
		return
	edge.global_position = origin + Vector3(RADIUS, 0.0, 0.0)
	var scans := int(runtime.get("isolation_scans"))
	var on_line: RefCounted = trigger(arena, Vector3.LEFT)
	check(int(runtime.get("isolation_scans")) == scans + 1, "one trigger: exactly one scan")
	check(on_line != null and float(on_line.get("trait_damage_mult")) == 1.0 and factor_of(arena) == 1.0
		and isolation_of(arena) == RADIUS, "an enemy at exactly 3.0 m: no bonus (inclusive), the payload freezes x1.0")
	check(hud_text(arena).contains(LONE_INACTIVE["en"]), "HUD: Lone Survivor (inactive)")
	edge.global_position = origin + Vector3(RADIUS + EDGE, 0.0, 0.0)
	var beyond: RefCounted = trigger(arena, Vector3.LEFT)
	check(beyond != null and near(float(beyond.get("trait_damage_mult")), LONE_FACTOR) and near(factor_of(arena), LONE_FACTOR),
		"a hair beyond 3 m (1/1024): x1.20 at the very next trigger")
	edge.global_position = origin + Vector3(RADIUS - EDGE, 0.0, 0.0)
	var inside: RefCounted = trigger(arena, Vector3.LEFT)
	check(inside != null and float(inside.get("trait_damage_mult")) == 1.0, "a hair inside 3 m: x1.0")
	edge.global_position = origin + Vector3(0.0, 0.0, -RADIUS)
	check(factor_of(arena) == 1.0 and isolation_of(arena) == RADIUS, "exactly 3 m along the other axis: x1.0 (horizontal distance)")
	edge.global_position = origin + Vector3(1.0, LEVEL_GAP, 0.0)
	check(factor_of(arena) == 1.0, "1 m away and exactly 1.5 m higher: the same level, x1.0")
	edge.global_position = origin + Vector3(1.0, LEVEL_GAP + 0.125, 0.0)
	check(near(factor_of(arena), LONE_FACTOR), "1 m away but 1.625 m higher: another level, x1.20")
	edge.global_position = origin + Vector3(1.0, -(LEVEL_GAP + 0.125), 0.0)
	check(near(factor_of(arena), LONE_FACTOR), "1 m away but 1.625 m lower: another level, x1.20")
	# Lifetimes: dead, queued, removed, fresh, moved.
	edge.global_position = origin + Vector3(1.0, 0.0, 0.0)
	check(factor_of(arena) == 1.0, "a living Walker 1 m away: x1.0")
	edge.call("take_hit", LETHAL)
	check(bool(edge.get("is_dead")) and near(factor_of(arena), LONE_FACTOR), "the same Walker killed: its body never counts (x1.20)")
	var queued := spawn_target(arena, "walker", origin + Vector3(0.0, 0.0, 1.0))
	if require(queued != null, "a fresh Walker 1 m away"):
		check(factor_of(arena) == 1.0, "a freshly spawned Walker counts at once (x1.0)")
		queued.queue_free()
		check(queued.is_queued_for_deletion() and near(factor_of(arena), LONE_FACTOR), "queued for deletion: never counts (x1.20)")
	var removed := spawn_target(arena, "walker", origin + Vector3(-1.0, 0.0, 0.0))
	if require(removed != null, "another Walker 1 m away"):
		check(factor_of(arena) == 1.0, "x1.0 while it stands there")
		arena.combat.clear_transient_actors(null)
		check(near(factor_of(arena), LONE_FACTOR), "removed without death (travel cleanup): never counts (x1.20)")
	var mover := spawn_target(arena, "walker", origin + Vector3(1.0, 0.0, 1.0))
	if require(mover != null, "a Walker that moves"):
		check(factor_of(arena) == 1.0, "x1.0 near")
		mover.global_position = origin + Vector3(5.0, 0.0, 0.0)
		check(near(factor_of(arena), LONE_FACTOR), "moved to 5 m: x1.20 at once (current positions, nothing cached)")
		mover.queue_free()
	await physics(3)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	# Real shots: isolated, crowded, and the frozen trigger snapshot.
	var alone := await strike(arena, 7.5, "walker", HEALTHY)
	if require(alone.get("payload") != null, "a real isolated shot captured"):
		check(near(float((alone.payload as RefCounted).get("trait_damage_mult")), LONE_FACTOR) and scaled(alone, LONE_FACTOR)
			and near(per_hit(alone), float(plain_unit.get(GUN, -1.0)) * LONE_FACTOR, 1e-6),
			"a REAL shot with no enemy within 3 m: exactly x1.20 of the plain shot")
	# Near enemies stand on a DIAGONAL (off every shot axis), so no shot
	# along an axis can meet them first.
	var behind := spawn_target(arena, "walker", player.global_position + Vector3(1.4, 0.0, 1.4))
	var crowded := await strike(arena, 7.5, "walker", HEALTHY)
	check(behind != null and crowded.get("payload") != null and scaled(crowded, 1.0)
		and float((crowded.payload as RefCounted).get("trait_damage_mult")) == 1.0,
		"a REAL shot with an enemy 2 m away: the plain hit at the far target")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	# Lambdas capture locals by value: the notes go into a shared Array.
	var notes: Array = []
	var arrive := func(_enemy: Node) -> void:
		var newcomer := spawn_target(arena, "walker", player.global_position + Vector3(1.2, 0.0, 1.2))
		notes.append(newcomer != null)
		notes.append(factor_of(arena))
	var frozen := await strike(arena, 7.5, "walker", HEALTHY, arrive)
	check(bool(frozen.get("flying", false)) and notes.size() == 2 and bool(notes[0]) and scaled(frozen, LONE_FACTOR),
		"an enemy arriving next to the player while the bullet flies: the hit keeps x1.20 frozen at the trigger")
	check(notes.size() == 2 and float(notes[1]) == 1.0, "meanwhile the live factor already showed x1.0 for the NEXT attack")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var leaver := spawn_target(arena, "walker", player.global_position + Vector3(-1.2, 0.0, 1.2))
	# Recorded BEFORE the callback frees it (a freed reference is never read).
	var leaver_spawned := leaver != null and is_instance_valid(leaver)
	var leaver_notes: Array = []
	var leave := func(_enemy: Node) -> void:
		leaver_notes.append(is_instance_valid(leaver) and not leaver.is_queued_for_deletion())
		if is_instance_valid(leaver):
			leaver.queue_free()
	var frozen_low := await strike(arena, 7.5, "walker", HEALTHY, leave)
	check(leaver_spawned and leaver_notes == [true] and bool(frozen_low.get("flying", false)) and scaled(frozen_low, 1.0),
		"the near enemy leaving while the bullet flies: the hit keeps x1.0 frozen at the trigger")
	check(not is_instance_valid(leaver) and near(factor_of(arena), LONE_FACTOR),
		"the leaver is gone afterwards: the live factor is x1.20 for the NEXT attack")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	gl.set_locale_now("de")
	check(hud_text(arena).contains(HUD_DE[1]), "HUD DE: Einzelkämpfer (aktiv)")
	gl.set_locale_now("pl")
	check(hud_text(arena).contains(HUD_PL[1]), "HUD PL: Samotny ocalały (aktywny)")
	gl.set_locale_now("en")
	# The SHIPPED live-enemy cap: 240, the 241st refused, a bounded scan.
	var rules_script: Script = load(DIRECTOR_RULES_SCRIPT)
	check(int(rules_script.get_script_constant_map().get("SHIPPED_MAX_LIVE_ENEMIES", -1)) == Contract.SHIPPED_LIVE_ENEMY_CAP
		and Contract.SHIPPED_LIVE_ENEMY_CAP == ENEMY_CAP and int(arena.director.max_enemies) == ENEMY_CAP,
		"the shipped cap is 240 and this arena runs with it")
	var spawned := 0
	var center := player.global_position
	for index in range(ENEMY_CAP + 4):
		if int(arena.director.live_enemy_count()) >= ENEMY_CAP:
			break
		var angle := TAU * float(index) / float(ENEMY_CAP)
		var ring := 12.0 + float(index % 8)
		var far := spawn_target(arena, "walker", center + Vector3(cos(angle), 0.0, sin(angle)) * ring)
		if far != null:
			spawned += 1
	var extra := spawn_target(arena, "walker", center + Vector3(25.0, 0.0, 0.0))
	check(int(arena.director.live_enemy_count()) == ENEMY_CAP and extra == null and int(arena.director.max_enemies) == ENEMY_CAP,
		"exactly 240 live enemies; the 241st is refused (the cap is never raised)")
	var group_size := get_nodes_in_group(&"enemies").size()
	var cap_scans := int(runtime.get("isolation_scans"))
	var cap_payload: RefCounted = trigger(arena, Vector3.RIGHT)
	check(cap_payload != null and near(float(cap_payload.get("trait_damage_mult")), LONE_FACTOR)
		and int(runtime.get("isolation_scans")) == cap_scans + 1,
		"240 enemies all beyond 3 m: x1.20 from exactly one scan")
	check(int(runtime.get("last_isolation_visited")) == group_size and group_size <= ENEMY_CAP,
		"that scan visited each live enemy once (%d, never more than the cap)" % group_size)
	var near_one: Node3D = get_nodes_in_group(&"enemies")[0]
	near_one.global_position = player.global_position + Vector3(2.0, 0.0, 0.0)
	var cap_near: RefCounted = trigger(arena, Vector3.RIGHT)
	check(cap_near != null and float(cap_near.get("trait_damage_mult")) == 1.0
		and int(runtime.get("last_isolation_visited")) <= group_size,
		"one of the 240 moved to 2 m: x1.0, the scan still bounded by the group")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	# Melee negative control: the swing's own target stands inside 3 m.
	var reaper: Node = await new_arena(1)
	if require(reaper != null, "the Lone Survivor Reaper arena composed"):
		check(near(factor_of(reaper), LONE_FACTOR), "the Reaper alone: x1.20 before the swing")
		var swing := await strike(reaper, 1.4, "walker", HEALTHY)
		if require(swing.get("payload") != null, "a real Lone Survivor swing captured"):
			check(float((swing.payload as RefCounted).get("trait_damage_mult")) == 1.0 and scaled(swing, 1.0),
				"a REAL swing at a Walker 1.4 m away: that enemy is within 3 m, so the plain hit (negative control)")
	# Combinations.
	check(await fresh_profile([HUNTED, DUNE_SURVIVOR, DUG_OUT, LONG_NIGHT], {GUN: [GLASS, LONE]}, 3), "Glass Cannon + Lone Survivor")
	var combo: Node = await new_arena(0)
	if require(combo != null, "the combination arena composed"):
		var glass_alone := await strike(combo, 7.5, "walker", HEALTHY)
		check(scaled(glass_alone, GLASS_LONE_FACTOR) and not scaled(glass_alone, COMPOUNDED_GLASS_LONE),
			"Glass Cannon + Lone Survivor isolated: exactly x1.50 (added), never x1.56")
		var slots_before: Array = (gp.get_run_passives(GUN) as Array).duplicate()
		var mid_run: Dictionary = gp.equip_passive(GUN, 2, EXEC)
		check(not bool(mid_run.ok) and StringName(mid_run.reason) == &"run_active" and gp.get_run_passives(GUN) == slots_before,
			"a swap during the active run is refused (run_active); the equipped slots stay intact")
		check(await leave_run(), "back at the title: the loadout gate is clear")
		check(bool(gp.equip_passive(GUN, 2, EXEC).ok) and bool(gp.equip_passive(GUN, 0, LAST).ok)
			and gp.get_run_passives(GUN) == [LAST, LONE, EXEC], "Last Stand + Executioner join Lone Survivor (three slots)")
		var trio: Node = await new_arena(0)
		if require(trio != null, "the Last Stand + Executioner + Lone Survivor arena composed"):
			var trio_low := await strike(trio, 7.5, "walker", BELOW_THRESHOLD)
			check(scaled(trio_low, LONE_EXEC_FACTOR), "isolated + a wounded target: exactly x1.55 (0.20 + 0.35)")
			state_of(trio).set("hp", 29.0)
			var trio_risky := await strike(trio, 7.5, "walker", HEALTHY)
			check(scaled(trio_risky, LAST_LONE_FACTOR), "isolated + Last Stand active: exactly x1.60 (0.20 + 0.40)")


# ------------------------------------------------------------ heavyweight --

func _test_heavyweight() -> void:
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		check(await fresh_profile([FULL_ROSTER], {character_id: [HEAVY]}), "%s: Heavyweight equipped" % character_id)
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the Heavyweight arena composed" % character_id):
			continue
		var player: Node3D = arena.get("player")
		var state := state_of(arena)
		check(near(float(state.get("max_hp")), float(HEAVY_HP[character_id]), 1e-9)
			and near(float(state.get("hp")), float(HEAVY_HP[character_id]), 1e-9),
			"%s: the run binds the +30 percent maximum once and starts full" % character_id)
		check(near(float(player.call("get_walk_speed")), float(HEAVY_WALK[character_id]), 1e-9)
			and near(float(player.call("get_base_walk_speed")), float(HEAVY_WALK[character_id]), 1e-9)
			and near(float(player.call("get_trait_walk_factor")), HEAVY_WALK_FACTOR),
			"%s: walking x0.88 (live and permanent previews)" % character_id)
		check(factor_of(arena) == 1.0 and isolation_of(arena) == 0.0, "%s: no weapon change, nothing scanned" % character_id)
		var axes := clear_axes(arena, 8.0)
		var axis := axes[0] if not axes.is_empty() else Vector3.RIGHT
		press_direction(axis)
		await physics(30)
		var velocity: Vector3 = player.get("velocity")
		release_inputs()
		check(near(Vector2(velocity.x, velocity.z).length(), float(HEAVY_WALK[character_id]), 0.02),
			"%s: the real walking velocity is the slowed speed" % character_id)
		await physics(15)
		state.set("hp", float(HEAVY_HP[character_id]) - 50.0)
		state.call("heal_hp", 1000.0)
		check(near(float(state.get("hp")), float(HEAVY_HP[character_id]), 1e-9), "%s: healing stops at the new maximum" % character_id)
		var view: Dictionary = gp.get_character_stat_view(character_id)
		check(near(float(state.get("armour")), float(view.get("armour", -1.0))), "%s: armour untouched" % character_id)
	check(hud_lines_found(current_scene, [HUD_EN[2]]) == 1, "HUD: Heavyweight by name")
	# Combinations in real runs.
	check(await fresh_profile([FULL_ROSTER, DUNE_SURVIVOR, INTO_THE_DEPTHS, RESTLESS_DEAD], {GUN: [HEAVY, GLASS]}, 3),
		"Heavyweight + Glass Cannon (Heavyweight first)")
	var glassy: Node = await new_arena(0)
	if require(glassy != null, "the Glass Cannon arena composed"):
		check(near(float(state_of(glassy).get("max_hp")), GLASS_HEAVY_HP) and near(factor_of(glassy), GLASS_FACTOR),
			"105 HP (one channel) and x1.30 weapon damage")
	check(await leave_run(), "back at the title before Iron Skin: the loadout gate is clear")
	check(bool(gp.equip_passive(GUN, 1, IRON_SKIN).ok), "Iron Skin replaces Glass Cannon")
	var iron: Node = await new_arena(0)
	if require(iron != null, "the Iron Skin arena composed"):
		check(near(float((iron.get("player") as Node).call("get_walk_speed")), 8.0 * HEAVY_IRON_WALK_FACTOR, 1e-9)
			and near(float(state_of(iron).get("max_hp")), 130.0), "6.4 m/s (x0.80, added) and 130 HP")
	check(await leave_run(), "back at the title before Gambler: the loadout gate is clear")
	check(bool(gp.equip_passive(GUN, 1, GAMBLER).ok), "Gambler replaces Iron Skin")
	var lucky: Node = await new_arena(0)
	if require(lucky != null, "the Gambler arena composed"):
		check(near(float(state_of(lucky).get("max_hp")), GAMBLER_HEAVY_HP) and near(float(state_of(lucky).call("get_luck_bonus")), 0.60),
			"115 HP (added) and the Gunslinger's Luck 0.60")
	# Momentum + Heavyweight on the real runtime: added before the one clamp.
	var moving := TraitRuntime.new(PassiveTraits.run_set([MOMENTUM, HEAVY]))
	check(near(float(moving.call("walk_factor", 100.0, 100.0)), HEAVY_WALK_FACTOR), "standing: x0.88")
	for tick_index in range(3 * TPS):
		moving.call("observe_motion", 1.0 / float(TPS), true)
	check(near(float(moving.call("walk_factor", 100.0, 100.0)), HEAVY_MOMENTUM_FACTOR) and near(float(moving.call("static_walk_factor")), HEAVY_WALK_FACTOR),
		"after 180 whole ticks of walking: x1.03 (0.15 - 0.12, never 1.15 x 0.88); the permanent preview keeps x0.88")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	check(await fresh_profile(ALL_THREE, {GUN: [EXEC, LONE, HEAVY], SCATTER: [HEAVY, LONE, EXEC]}, 3),
		"all three in three slots (Gunslinger forward, Scattergunner reversed)")
	var reversed: Node = await new_arena(2)
	if require(reversed != null, "the reversed arena composed"):
		var reversed_runtime := runtime_of(reversed)
		check(near(float(state_of(reversed).get("max_hp")), float(HEAVY_HP[SCATTER]))
			and near(float((reversed.get("player") as Node).call("get_walk_speed")), float(HEAVY_WALK[SCATTER]), 1e-9)
			and reversed_runtime.call("wounded_rules") == PackedFloat64Array([30.0, 0.35])
			and float(reversed_runtime.call("isolation_radius")) == RADIUS and near(factor_of(reversed), LONE_FACTOR),
			"the reversed loadout binds the same values (156 HP, 6.6 m/s, the rule, the radius)")
		check(hud_lines_found(reversed, HUD_EN) == 3, "reversed: all three HUD lines")
	var arena: Node = await new_arena(0)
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
	check(no_rank and String(hud.get("line", "")) == "Passives: Executioner, Lone Survivor, Heavyweight",
		"the real HUD entry lists the three traits by name, no rank, no numeral")
	check(controller.get_child_count() == 0 and (controller.call("owned_visuals") as Array).is_empty(),
		"no effect, view or orbit visual for a trait")
	var upgrades: Object = player.get("upgrades")
	check(int(upgrades.call("get_selected_count")) == 0 and (upgrades.get("equipped_passives") as Array).is_empty(),
		"no card bound, no build slot taken")
	check(hud_lines_found(arena, HUD_EN) == 3, "HUD EN: the three lines")
	gl.set_locale_now("de")
	check(hud_lines_found(arena, HUD_DE) == 3, "HUD DE: the three translated lines")
	gl.set_locale_now("pl")
	check(hud_lines_found(arena, HUD_PL) == 3, "HUD PL: the three translated lines")
	gl.set_locale_now("en")
	var debug: Dictionary = player.call("trait_debug_snapshot")
	check((debug.get("traits", []) as Array) == SURVIVAL and bool(debug.get("isolated", false))
		and near(float(debug.get("live_weapon_damage_factor", 0.0)), LONE_FACTOR)
		and debug.get("wounded_rules") == PackedFloat64Array([30.0, 0.35]),
		"the debug snapshot lists the three traits, the isolation and the frozen rule")
	# Pause: no trigger, nothing re-bound.
	captured.clear()
	arena.call("toggle_pause")
	await frames(6)
	check(captured.is_empty() and runtime_of(arena) == runtime and near(float(state.get("max_hp")), 130.0),
		"pause: no attack is triggered; the same runtime and 130 HP")
	arena.call("toggle_pause")
	await frames(2)
	# A level-up never offers a survival trait.
	state.call("add_xp", 60)
	arena.call("check_level_up")
	await frames(4)
	if require(int(arena.get("flow_state")) == FLOW_UPGRADE, "a real level-up choice is open"):
		var offered := false
		for attempt in range(12):
			if int(arena.get("flow_state")) != FLOW_UPGRADE:
				break
			var offer: Array = (arena.level_ups.current_offer as Array).duplicate()
			offered = offered or offer.has(EXEC) or offer.has(LONE) or offer.has(HEAVY)
			if offer.is_empty():
				break
			arena.level_ups.choose(offer[0])
			await frames(4)
		check(not offered and int(arena.get("flow_state")) == FLOW_PLAYING, "a survival trait is never offered; the run plays on")
	# Travel: the old area's enemies are gone, everything else is kept.
	var lingering := spawn_target(arena, "walker", (player as Node3D).global_position + Vector3(1.0, 0.0, 0.0))
	check(lingering != null and factor_of(arena) == 1.0, "an enemy 1 m away before travel: x1.0")
	check(await travel(arena), "travel ran and the run plays again")
	check(state_of(arena) == state and runtime_of(arena) == runtime and near(float(state.get("max_hp")), 130.0)
		and near(float(player.call("get_walk_speed")), 7.04, 1e-9),
		"after travel: the same RunState and runtime, 130 HP and 7.04 m/s (nothing re-bound)")
	check(not is_instance_valid(lingering) or not lingering.is_inside_tree(), "the old area's enemy left the tree")
	var near_after := living_within(arena, RADIUS)
	check((near_after == 0 and near(factor_of(arena), LONE_FACTOR)) or (near_after > 0 and factor_of(arena) == 1.0),
		"after travel: the factor follows the NEW area's living enemies only (%d within 3 m)" % near_after)
	# Restart: everything fresh, nothing stacked.
	if int(arena.get("flow_state")) == FLOW_PLAYING:
		arena.call("toggle_pause")
		arena.call("leave_paused_run", true)
		await frames(8)
	var fresh: Node = current_scene
	if not require(fresh != arena and fresh.get("run_state") != null, "Restart built a new Arena"):
		return
	fresh.director.spawning_enabled = false
	fresh.combat.clear_transient_actors(null)
	var fresh_runtime := runtime_of(fresh)
	check(fresh_runtime != runtime and near(float(state_of(fresh).get("max_hp")), 130.0) and near(float(state_of(fresh).get("hp")), 130.0)
		and fresh_runtime.call("wounded_rules") == PackedFloat64Array([30.0, 0.35])
		and near(float((fresh.get("player") as Node).call("get_walk_speed")), 7.04, 1e-9),
		"Restart: a fresh runtime, 130 HP full (never 169), 7.04 m/s (never 6.1952)")
	# RESULT: no attack afterwards, the bound values stay.
	fresh.call("finish_run", false, &"hit")
	await frames(4)
	(fresh.get("player") as Node).connect(&"shot_requested", _on_shot)
	captured.clear()
	await physics(10)
	check(int(fresh.get("flow_state")) == FLOW_RESULT and captured.is_empty() and near(float(state_of(fresh).get("max_hp")), 130.0),
		"RESULT: no attack is triggered; the maximum stays 130")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
