extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT COMBAT (docs/ARCHITECTURE.md "Passives", Traits; docs/PASSIVES.md
# "Combat traits"): the three cardless combat traits Berserker, Iron Skin and
# Predator, from their catalog data to the REAL shipped Arena for all three
# characters (pistol, saber, shotgun). Every expectation is an independent
# literal (tests/fixtures/passive_contract.gd and the constants below), never
# production output. Headless.
#
#   catalog    exact ids appended after the risk traits, achievement origins,
#              categories / filters, distinct 12 x 12 icons, cardless kind,
#              exact values, validate(), exact EN texts, DE / PL rows, .po
#   rules      Berserker's nine complete-step thresholds on fractional and
#              odd maxima (exact, a hair above, a hair below, death cap,
#              invalid input); Iron Skin's armour points under the 50 % cap
#              (SkillTreeBuild boundary) and -8 % walking, with Momentum in
#              exact whole physics ticks; Predator ADDED into the weapon
#              channel (x1.25 / x1.55 / x1.95, never x1.625), every loadout
#              order; payload copies and the contact rule; malformed
#              missing-health conditions dropped and reported
#   ownership  retroactive achievement grants, decoded save, permanence,
#              every character, nothing auto-equipped, frozen build vs. a
#              later loadout change, the character stat preview
#   neutral    owned but unequipped: every character's plain interval at low
#              health, base armour and walking, elite hits unboosted, payload
#              elite factor unused
#   berserker  real runs, every character with Glass Cannon (fractional
#              maxima): all nine thresholds and both sides of each, the
#              weapon floor with an attack-rate blessing, a real trigger's
#              cooldown counted in exact whole physics ticks, healing
#              reverses it, HUD EN / DE
#   ironskin   real runs, every character: bound armour, exact hit
#              mitigation against the plain run, walking speed and previews
#   predator   real runs, every character: a real shot / swing / pellet
#              volley against an ordinary Walker (x1.0), an elite (x1.25)
#              and a real Dune Abomination (x1.25); Glass Cannon + Predator
#              x1.30 / x1.55; the five boss types recognised at contact; a
#              shot that meets an ordinary enemy first stays ordinary; bleed
#              basis, reference volley and RNG untouched
#   lifecycle  all three in the three slots: HUD entries without ranks, no
#              visuals, never offered, pause freezes the cooldown, travel
#              keeps armour and factors, Restart without stacking, RESULT
#
# Summary: "TRAIT COMBAT checks=N failures=M sections=K/8"; exit 1 on any
# failure or an incomplete section. All four persistence leases; in-memory
# profile stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/trait_combat.gd
#
# Scripts that name autoloads (Player, UpgradeState, RunState, the effect
# texts, the dialog helpers, AttackPayload) are reached through the running
# scene or loaded at RUNTIME after startup; this script preloads only pure
# scripts and annotates nothing that names one.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")
const TraitRuntime := preload("res://scripts/progression/passives/passive_trait_runtime.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const PAYLOAD_SCRIPT := "res://scripts/upgrades/attack_payload.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
# Every shipped boss enemy (EnemyDefinition.is_boss; group "bosses").
const BOSS_DEFINITIONS := ["res://data/enemies/dune_abomination.tres", "res://data/enemies/thirsting_saint.tres",
	"res://data/enemies/gravekeeper.tres", "res://data/enemies/gravebound_pursuer.tres",
	"res://data/enemies/forgotten_king.tres"]
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 28, "rules": 34, "ownership": 15, "neutral": 24, "berserker": 45,
	"ironskin": 22, "predator": 38, "lifecycle": 17}
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CHARACTER_IDS: Array[StringName] = [GUN, REAPER, SCATTER]
const BERSERKER := &"berserker"
const IRON_SKIN := &"iron_skin"
const PREDATOR := &"predator"
const GLASS := &"glass_cannon"
const LAST := &"last_stand"
const MOMENTUM := &"momentum"
const SAND_SWEEPER := &"enemies_defeated_1000"
const INTO_THE_DEPTHS := &"cistern_trial_cleared"
const ABOMINATION_SLAYER := &"abomination_slain"
const DUNE_SURVIVOR := &"survival_victory"
const LONG_NIGHT := &"endless_ten_minutes"
const FIRST_STEPS := &"first_run_completed"
const SLOTS := &"shared.passive_slots"
const HP := &"max_hp"
const WALK := &"walk_speed"
const DAMAGE := &"weapon_damage"
const ARMOUR := &"armour"
const RATE := &"attack_rate"
const ELITE := &"elite_weapon_damage"
# Independent expected numbers.
const BASE_HP := {GUN: 100.0, REAPER: 110.0, SCATTER: 120.0}
const BASE_WALK := {GUN: 8.0, REAPER: 8.5, SCATTER: 7.5}
const GLASS_HP_SCALE := 0.75
const RATE_FULL := 1.27
const IRON_WALK_FACTOR := 0.92
const MOMENTUM_IRON_FACTOR := 1.07
const PREDATOR_FACTOR := 1.25
const GLASS_FACTOR := 1.30
const GLASS_PREDATOR_FACTOR := 1.55
const LOW_RISK_FACTOR := 1.70
const LOW_ALL_FACTOR := 1.95
# What multiplying instead of adding would wrongly give (1.30 x 1.25).
const DOUBLE_DIP_FACTOR := 1.625
const MAX_BLESSING_RATE := 1.5
# Odd and fractional maxima for the nine Berserker thresholds.
const ODD_MAXIMA := [100.0, 75.0, 82.5, 90.0, 137.3, 99.99, 0.7, 1234.567]
const NOTE_EN := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
const SCOPE_EN := "Weapon damage means the direct hits of your normal weapon only: never bleed, explosions, shards, passives or Ultimates."
const BERSERKER_ROW_EN := "+3% attack rate of your normal weapon per full 10% of missing health, up to +27%"
const IRON_ROWS_EN := "-8% walking speed\n+15 percentage points armour (total armour still at most 50%)"
const PREDATOR_ROW_EN := "+25% weapon damage against elites and bosses only"
const BERSERKER_TEXT_EN := NOTE_EN + "\n" + BERSERKER_ROW_EN
const IRON_TEXT_EN := NOTE_EN + "\n" + IRON_ROWS_EN
const PREDATOR_TEXT_EN := NOTE_EN + "\n" + PREDATOR_ROW_EN + "\n" + SCOPE_EN
const ROWS_DE := ["+3 % Angriffstempo deiner normalen Waffe je volle 10 % fehlender Gesundheit, bis zu +27 %",
	"+15 Prozentpunkte Rüstung (Rüstung insgesamt weiterhin höchstens 50 %)", "-8 % Laufgeschwindigkeit",
	"+25 % Waffenschaden nur gegen Elitegegner und Bosse"]
const ROWS_PL := ["+3% szybkości ataku zwykłej broni za każde pełne 10% brakującego zdrowia, maksymalnie +27%",
	"+15 pkt. proc. pancerza (łączny pancerz nadal najwyżej 50%)", "-8% prędkości ruchu",
	"+25% obrażeń broni tylko przeciw elitarnym wrogom i bossom"]
const NEW_MESSAGES := ["Berserker", "Iron Skin", "Predator",
	"{value} percentage points armour (total armour still at most 50%)", "{value}% attack rate",
	"{value}% weapon damage against elites and bosses only",
	"{value}% attack rate of your normal weapon per full {step}% of missing health, up to {max}%",
	"{name}: +{percent}% attack rate", "{name}: +{percent}% vs elites and bosses"]
const TRANSLATED_NAMES := {"de": ["Berserker", "Eisenhaut", "Raubtier"], "pl": ["Berserk", "Żelazna skóra", "Drapieżnik"]}
const RNG_SEED := 9001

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
# Real attack captures: [payload, critical] per emitted shot / swing.
var captured: Array = []
# Strikes of the current arena (each uses the next clear axis).
var strike_index := 0
# Plain-run references measured in the neutral section, per character:
# {"walker": damage per hit / pellet, "elite": ..., "ratio": dealt / incoming}.
var plain := {}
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
	begin_section("berserker")
	await _test_berserker()
	end_section()
	begin_section("ironskin")
	await _test_iron_skin()
	end_section()
	begin_section("predator")
	await _test_predator()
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
	print("TRAIT COMBAT checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func hp_at(top: float, steps: int) -> float:
	# The health at exactly `steps` complete 10 % steps missing.
	return top - top * float(steps) / 10.0


func rate_for(steps: int) -> float:
	# Berserker's independent factor: 1 + 0.03 x steps.
	return 1.0 + Contract.BERSERKER_PER_STEP * float(steps)


func expected_interval(raw: float, floor_value: float, blessing: float, steps: int) -> float:
	# interval / (blessing x (1 + 0.03 n)), never below the floor, never
	# longer than the plain interval.
	var rate := blessing * rate_for(steps)
	if rate <= 1.0:
		return raw
	return minf(raw, maxf(floor_value, raw / rate))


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


func strike(arena: Node, distance: float, kind: String, pellets: bool, bleed_ticks: int = 0) -> Dictionary:
	# ONE real attack of the run's own Player (the production trigger) at a
	# fresh target `distance` m away on a clear axis: the captured payload,
	# its crit roll, the target's health loss from that attack, its accepted
	# projectile hits (pellets) and, optionally, its bleed over bleed_ticks.
	# The target is freed afterwards, so no earlier target stands in a line.
	var player: Node3D = arena.get("player")
	var axes := clear_axes(arena, distance + 2.5)
	var direction := axes[strike_index % axes.size()] if not axes.is_empty() else Vector3.RIGHT
	strike_index += 1
	var enemy := spawn_target(arena, kind, player.global_position + direction * distance)
	if enemy == null:
		return {}
	await physics(2)
	var before := float(enemy.get("health"))
	var hits_before := int(enemy.get("provenance_hits_accepted"))
	captured.clear()
	player.call("_perform_attack", direction)
	var loss := before - float(enemy.get("health"))
	for index in range(40):
		if loss > 0.0:
			break
		await physics_frame
		loss = before - float(enemy.get("health"))
	if pellets:
		# Every pellet of the volley lands within a few more ticks.
		await physics(8)
		loss = before - float(enemy.get("health"))
	var hits := int(enemy.get("provenance_hits_accepted")) - hits_before
	var bleed := 0.0
	if bleed_ticks > 0:
		await physics(bleed_ticks)
		bleed = float(enemy.get("bleed_damage_taken"))
	var entry: Array = captured[0] if not captured.is_empty() else [null, false]
	var result := {"loss": loss, "hits": hits, "payload": entry[0], "critical": bool(entry[1]), "bleed": bleed,
		"elite_or_boss": false}
	if is_instance_valid(enemy):
		result["elite_or_boss"] = bool((load(PAYLOAD_SCRIPT) as Script).call("is_elite_or_boss", enemy))
		enemy.queue_free()
	await physics(2)
	if kind != "walker" and kind != "elite":
		# A boss leaves nothing behind that could touch a later target.
		arena.combat.clear_transient_actors(null)
	return result


func per_hit(result: Dictionary, pellets: bool) -> float:
	# The health loss of ONE direct hit (one pellet for the shotgun), crit
	# removed, so different strikes compare exactly.
	var payload: RefCounted = result.get("payload")
	if payload == null:
		return -1.0
	var amount := float(result.get("loss", 0.0))
	if pellets:
		amount /= float(maxi(1, int(result.get("hits", 0))))
	if bool(result.get("critical", false)):
		amount /= float(payload.get("crit_multiplier"))
	return amount


func plain_hit(payload: RefCounted) -> float:
	# One direct hit of a full-health sturdy target without any trait
	# (no crit, no execute, no distance rule, no chain).
	return float(payload.get("damage")) * float(payload.get("damage_scale"))


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	var traits: Array[StringName] = [BERSERKER, IRON_SKIN, PREDATOR]
	# CHANGED CONTRACT (recovery traits): three more entries follow the combat
	# traits, which stay entries 10-12 (traits 4-6) in this exact order.
	# CHANGED CONTRACT (fortune traits): three more after the recovery traits
	# (18 entries, 12 traits); the combat traits keep entries 10-12.
	# CHANGED CONTRACT (survival traits): three more after the fortune traits
	# (21 entries, 15 traits); the combat traits keep entries 10-12.
	check(traits == Contract.COMBAT_TRAITS and PassiveCatalog.ids().slice(9, 12) == traits
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_COMBAT_TRAITS)
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_RECOVERY_TRAITS)
		and Contract.PASSIVES_BEFORE_RECOVERY_TRAITS.slice(9) == traits
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids().size() == 21
		and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES and PassiveCatalog.trait_ids().slice(3, 6) == traits
		and PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES,
		"Berserker, Iron Skin, Predator after the nine earlier entries (entries 10-12 of 21, traits 4-6 of 15)")
	var cards: Array[StringName] = []
	for definition: Variant in UpgradeCatalog.passive_cards():
		cards.append(StringName((definition as Object).get("passive_id")))
	check(cards == Contract.AUTOMATIC_PASSIVES and cards.size() == 6, "still exactly six passive cards (traits add none)")
	var achievements := {BERSERKER: SAND_SWEEPER, IRON_SKIN: INTO_THE_DEPTHS, PREDATOR: ABOMINATION_SLAYER}
	var categories := {BERSERKER: &"offensive", IRON_SKIN: &"defensive", PREDATOR: &"offensive"}
	var names := {BERSERKER: "Berserker", IRON_SKIN: "Iron Skin", PREDATOR: "Predator"}
	# The catalog stores neutral keys: the exact stable name keys, English via en.po.
	var name_keys := {BERSERKER: "king.berserker", IRON_SKIN: "king.iron_skin", PREDATOR: "king.predator"}
	for trait_id in traits:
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
			and _en(PassiveCatalog.description(trait_id)).contains("every character"),
			"%s: %s, own icon, name, description" % [trait_id, categories[trait_id]])
	var berserker := TraitSet.sanitize_condition(PassiveCatalog.entry(BERSERKER).get("condition", {}))
	check(StringName(berserker.get("kind", &"")) == &"missing_health" and StringName(berserker.get("channel", &"")) == RATE
		and near(float(berserker.get("value", 0.0)), Contract.BERSERKER_PER_STEP) and near(float(berserker.get("value", 0.0)), 0.03)
		and near(float(berserker.get("step", 0.0)), Contract.BERSERKER_STEP) and near(float(berserker.get("step", 0.0)), 0.10)
		and TraitSet.max_missing_steps(float(berserker.get("step", 0.0))) == Contract.BERSERKER_MAX_STEPS
		and TraitSet.sanitize_modifiers(PassiveCatalog.entry(BERSERKER).get("modifiers", {})).is_empty(),
		"Berserker: exactly +3 % attack rate per complete 10 % missing health, nine steps, nothing unconditional")
	var iron := TraitSet.sanitize_modifiers(PassiveCatalog.entry(IRON_SKIN).get("modifiers", {}))
	check(iron.size() == 2 and near(float(iron.get(ARMOUR, 0.0)), Contract.IRON_SKIN_ARMOUR) and near(float(iron.get(ARMOUR, 0.0)), 0.15)
		and near(float(iron.get(WALK, 0.0)), Contract.IRON_SKIN_WALK) and near(float(iron.get(WALK, 0.0)), -0.08)
		and not PassiveCatalog.entry(IRON_SKIN).has("condition"), "Iron Skin: exactly +0.15 armour points, -8 % walking")
	var predator := TraitSet.sanitize_modifiers(PassiveCatalog.entry(PREDATOR).get("modifiers", {}))
	check(predator.size() == 1 and near(float(predator.get(ELITE, 0.0)), Contract.PREDATOR_DAMAGE)
		and near(float(predator.get(ELITE, 0.0)), 0.25) and not PassiveCatalog.entry(PREDATOR).has("condition"),
		"Predator: exactly +25 % elite-and-boss weapon damage, nothing else")
	check(PassiveTraits.validate(PassiveCatalog.PASSIVES).is_empty(), "the live catalog validates")
	# Icons: three new, distinct 12 x 12 maps.
	var icon_script: Script = load(ICON_SCRIPT)
	var maps: Dictionary = icon_script.get_script_constant_map().get("MAPS", {})
	for trait_id in traits:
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
	# Effect texts (exact EN), DE / PL rows, the dialog marks.
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var Modal: Script = load(MODAL_SCRIPT)
	check(String(Effect.call("base_text", BERSERKER)) == BERSERKER_TEXT_EN, "Berserker: exact EN effect text (no weapon note)")
	check(String(Effect.call("base_text", IRON_SKIN)) == IRON_TEXT_EN, "Iron Skin: exact EN effect text (walking, then armour points)")
	check(String(Effect.call("base_text", PREDATOR)) == PREDATOR_TEXT_EN, "Predator: exact EN effect text with the direct-hit note")
	check(String(Modal.call("card_name", PREDATOR)) == "Predator (trait)" and int(Effect.call("max_rank", BERSERKER)) == 0
		and int(Effect.call("max_rank", IRON_SKIN)) == 0 and int(Effect.call("max_rank", PREDATOR)) == 0,
		"the dialog marks the trait; no run ranks")
	gl.set_locale_now("de")
	check(String(Effect.call("base_text", BERSERKER)).contains(String(ROWS_DE[0]))
		and String(Effect.call("base_text", IRON_SKIN)).contains(String(ROWS_DE[1]))
		and String(Effect.call("base_text", IRON_SKIN)).contains(String(ROWS_DE[2]))
		and String(Effect.call("base_text", PREDATOR)).contains(String(ROWS_DE[3])), "DE: exact translated rows")
	gl.set_locale_now("pl")
	check(String(Effect.call("base_text", BERSERKER)).contains(String(ROWS_PL[0]))
		and String(Effect.call("base_text", IRON_SKIN)).contains(String(ROWS_PL[1]))
		and String(Effect.call("base_text", IRON_SKIN)).contains(String(ROWS_PL[2]))
		and String(Effect.call("base_text", PREDATOR)).contains(String(ROWS_PL[3])), "PL: exact translated rows")
	gl.set_locale_now("en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders;
	# the catalog's description keys too; the name keys carry the exact
	# DE / PL names.
	var catalogs := _po_catalogs()
	var name_key_list := ["king.berserker", "king.iron_skin", "king.predator"]
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message: String in NEW_MESSAGES:
			present = present and _po_has(catalogs, language, message)
		for trait_id in traits:
			present = present and _po_key(catalogs, language, PassiveCatalog.description(trait_id))
		if TRANSLATED_NAMES.has(language):
			var translated: Array = TRANSLATED_NAMES[language]
			var language_catalog: Dictionary = catalogs.get(language, {})
			for index in range(3):
				present = present and String(language_catalog.get("\u0004" + String(name_key_list[index]), "")) == String(translated[index])
		check(present, "%s.po carries every new trait message (names translated in DE / PL)" % language)
	# Filters: Offensive 9, Defensive 2, Utility 1 (unchanged: Momentum).
	# CHANGED CONTRACT (recovery traits): Defensive and Utility grew after
	# these entries (exact prefixes); Offensive is unchanged.
	# CHANGED CONTRACT (survival traits): Offensive grew after Predator
	# (Executioner, Lone Survivor; the nine earlier entries an exact prefix).
	check(PassiveCatalog.in_category(&"offensive") == Contract.OFFENSIVE
		and PassiveCatalog.in_category(&"offensive").slice(7, 9) == [BERSERKER, PREDATOR]
		and Contract.has_prefix(PassiveCatalog.in_category(&"offensive"), Contract.OFFENSIVE_BEFORE_SURVIVAL_TRAITS)
		and Contract.OFFENSIVE_BEFORE_SURVIVAL_TRAITS.size() == 9 and Contract.OFFENSIVE_BEFORE_SURVIVAL_TRAITS.slice(7) == [BERSERKER, PREDATOR]
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), [&"scrap_guardians", IRON_SKIN])
		and Contract.DEFENSIVE_BEFORE_RECOVERY_TRAITS == [&"scrap_guardians", IRON_SKIN]
		and Contract.has_prefix(PassiveCatalog.in_category(&"utility"), [MOMENTUM])
		and Contract.FILTER_COUNTS_BEFORE_RECOVERY_TRAITS == {&"": 12, &"offensive": 9, &"defensive": 2, &"utility": 1}
		and PassiveCatalog.in_category(&"").size() == 21,
		"filters: Offensive 9 before the survival traits (Berserker, Predator appended), Defensive starts Scrap, Iron Skin; Utility starts Momentum")
	# Source messages are neutral keys; their English (en.po) is compared.
	var channel_english := _en_list(Effect.call("source_messages"))
	check(channel_english.has(String(NEW_MESSAGES[3])) and channel_english.has(String(NEW_MESSAGES[4]))
		and channel_english.has(String(NEW_MESSAGES[5]))
		and _en_list(Effect.call("condition_source_messages")).has(String(NEW_MESSAGES[6])),
		"the new channel and condition messages are source messages")


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	# Berserker's complete steps on fractional and odd maxima.
	check(TraitSet.max_missing_steps(0.10) == 9 and TraitSet.max_missing_steps(0.25) == 3 and TraitSet.max_missing_steps(0.3) == 3
		and TraitSet.max_missing_steps(0.0) == 0 and TraitSet.max_missing_steps(1.0) == 0 and TraitSet.max_missing_steps(NAN) == 0,
		"the last complete step before death: 0.10 -> 9, 0.25 -> 3, 0.3 -> 3; invalid steps -> 0")
	var above_ok := true
	var below_ok := true
	for top: float in ODD_MAXIMA:
		var exact := true
		for steps in range(0, 10):
			exact = exact and TraitSet.missing_steps(hp_at(top, steps), top, 0.10) == steps \
				and TraitSet.missing_steps(top * float(10 - steps) / 10.0, top, 0.10) == steps
			if steps > 0:
				above_ok = above_ok and TraitSet.missing_steps(hp_at(top, steps) + top * 1e-6, top, 0.10) == steps - 1
				below_ok = below_ok and TraitSet.missing_steps(hp_at(top, steps) - top * 1e-6, top, 0.10) == steps
		check(exact, "max %s: every one of the nine thresholds counts exactly its step (both ways of computing it)" % str(top))
	check(above_ok, "a hair above each threshold: one step less, on every maximum")
	check(below_ok, "a hair below each threshold: the same step, on every maximum")
	check(TraitSet.missing_steps(0.0001, 100.0, 0.10) == 9 and TraitSet.missing_steps(0.0, 100.0, 0.10) == 9
		and TraitSet.missing_steps(-5.0, 100.0, 0.10) == 9, "near or at zero: capped at nine steps (+27 %), never ten")
	check(TraitSet.missing_steps(120.0, 100.0, 0.10) == 0 and TraitSet.missing_steps(50.0, 0.0, 0.10) == 0
		and TraitSet.missing_steps(50.0, NAN, 0.10) == 0 and TraitSet.missing_steps(NAN, 100.0, 0.10) == 0
		and TraitSet.missing_steps(50.0, -100.0, 0.10) == 0, "above full, invalid maxima or health: no step")
	var runtime := TraitRuntime.new(PassiveTraits.run_set([BERSERKER]))
	var factors_ok := runtime.attack_rate_factor(82.5, 82.5) == 1.0
	for steps in range(1, 10):
		factors_ok = factors_ok and near(runtime.attack_rate_factor(hp_at(82.5, steps), 82.5), rate_for(steps), 1e-12)
	check(factors_ok, "Berserker: 1 + 0.03 n at every threshold of 82.5 HP; exactly 1.0 at full health")
	check(near(runtime.attack_rate_factor(0.01, 82.5), RATE_FULL, 1e-12) and near(Contract.BERSERKER_MAX_BONUS, 0.27)
		and runtime.weapon_damage_factor(0.01, 82.5) == 1.0 and runtime.walk_factor(0.01, 82.5) == 1.0
		and runtime.elite_weapon_damage_factor(0.01, 82.5) == 1.0,
		"near death: exactly x1.27 attack rate; weapon damage and walking untouched")
	var drift := true
	for repeat in range(5):
		drift = drift and near(runtime.attack_rate_factor(hp_at(82.5, 4), 82.5), rate_for(4), 1e-12) \
			and runtime.attack_rate_factor(82.5, 82.5) == 1.0
	check(drift, "toggling low / full health five times: no drift, reversible")
	var mixed := PassiveTraits.run_set([BERSERKER, LAST, GLASS])
	var mixed_runtime := TraitRuntime.new(mixed)
	var reversed_runtime := TraitRuntime.new(PassiveTraits.run_set([GLASS, LAST, BERSERKER]))
	check(near(mixed_runtime.attack_rate_factor(20.0, 75.0), rate_for(7), 1e-12)
		and near(mixed_runtime.weapon_damage_factor(20.0, 75.0), LOW_RISK_FACTOR)
		and mixed_runtime.attack_rate_factor(20.0, 75.0) == reversed_runtime.attack_rate_factor(20.0, 75.0)
		and mixed_runtime.weapon_damage_factor(20.0, 75.0) == reversed_runtime.weapon_damage_factor(20.0, 75.0),
		"with Glass Cannon + Last Stand (20 of 75): x1.21 rate and x1.70 damage, separate channels, either order")
	# Iron Skin: armour POINTS and the walking malus.
	var iron := PassiveTraits.run_set([IRON_SKIN])
	check(near(iron.sum(ARMOUR), 0.15) and iron.factor(ARMOUR) == 1.0 and near(iron.apply(ARMOUR, 0.20), 0.35)
		and near(iron.factor(WALK), IRON_WALK_FACTOR) and iron.factor(DAMAGE) == 1.0 and not iron.is_neutral(),
		"Iron Skin: +0.15 armour points (never a factor), x0.92 walking, damage untouched")
	var iron_snapshot := iron.snapshot()
	var iron_factors: Dictionary = iron_snapshot.get("factors", {})
	var iron_points: Dictionary = iron_snapshot.get("points", {})
	# CHANGED CONTRACT (recovery traits): the appended run-level XP channel is
	# a sixth factor, exactly 1.0 for Iron Skin.
	# CHANGED CONTRACT (fortune traits): infection_rate and ultimate_charge
	# are appended as relative factors (exactly 1.0 for Iron Skin: eight
	# factors) and luck as a second POINT channel (exactly 0.0 here).
	check(iron_snapshot.get("traits") == [IRON_SKIN] and iron_factors.size() == 8 and not iron_factors.has(ARMOUR)
		and near(float(iron_factors.get(WALK, 0.0)), IRON_WALK_FACTOR) and float(iron_factors.get(HP, 0.0)) == 1.0
		and float(iron_factors.get(DAMAGE, 0.0)) == 1.0 and float(iron_factors.get(RATE, 0.0)) == 1.0
		and float(iron_factors.get(ELITE, 0.0)) == 1.0 and float(iron_factors.get(&"run_xp", 0.0)) == 1.0
		and float(iron_factors.get(&"infection_rate", 0.0)) == 1.0 and float(iron_factors.get(&"ultimate_charge", 0.0)) == 1.0
		and not iron_factors.has(&"luck") and iron_points.size() == 2 and float(iron_points.get(&"luck", -1.0)) == 0.0
		and near(float(iron_points.get(ARMOUR, 0.0)), 0.15) and TraitSet.POINT_CHANNELS == [ARMOUR, &"luck"],
		"Iron Skin snapshot: x0.92 walking among eight factors (the rest 1.0), +0.15 armour and 0 Luck under points")
	var cap_cases := [[0.0, 0.15], [0.30, 0.45], [0.35, 0.50], [0.40, 0.50], [0.50, 0.50]]
	var cap_ok := true
	for case: Array in cap_cases:
		var block := {"base_max_hp": 100.0, "base_walk_speed": 8.0, "base_armour": float(case[0]), "base_luck": 0.0}
		var with_iron := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [IRON_SKIN], block)
		var without := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [], block)
		cap_ok = cap_ok and near(with_iron.run_armour(), float(case[1])) and with_iron.run_armour() <= Contract.ARMOUR_CAP \
			and near(with_iron.armour(), float(case[0])) and without.run_armour() == without.armour()
	check(cap_ok, "run armour 0 -> 0.15, 0.30 -> 0.45, 0.35 -> 0.50, 0.40 -> 0.50 (never 0.55), 0.50 stays; no trait: armour()")
	var bonus_block := {"base_max_hp": 100.0, "base_walk_speed": 8.0, "base_armour": 0.25, "base_luck": 0.0, "armour_bonus": 0.20}
	var bonus_build := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {}, [IRON_SKIN], bonus_block)
	var bonus_stats := bonus_build.character_stats()
	check(near(bonus_build.run_armour(), 0.50) and near(float(bonus_stats.get("armour", 0.0)), 0.50)
		and near(float(bonus_stats.get("armour_tree", 0.0)), 0.45) and near(float(bonus_stats.get("walk_effective", 0.0)), 8.0 * IRON_WALK_FACTOR)
		and near(float(bonus_stats.get("walk_tree", 0.0)), 8.0), "base 0.25 + purchased 0.20 + 0.15 -> capped 0.50; the preview keys")
	# Momentum + Iron Skin in exact whole physics ticks: added once.
	var walker_runtime := TraitRuntime.new(PassiveTraits.run_set([MOMENTUM, IRON_SKIN]))
	var delta := 1.0 / float(ticks_per_second())
	var ramp := roundi(Contract.MOMENTUM_SECONDS * float(ticks_per_second()))
	check(near(walker_runtime.walk_factor(100.0, 100.0), IRON_WALK_FACTOR), "standing: x0.92")
	for tick in range(ramp - 1):
		walker_runtime.observe_motion(delta, true)
	var before_full := walker_runtime.walk_factor(100.0, 100.0)
	walker_runtime.observe_motion(delta, true)
	check(before_full < MOMENTUM_IRON_FACTOR - 1e-6 and before_full > IRON_WALK_FACTOR
		and near(walker_runtime.walk_factor(100.0, 100.0), MOMENTUM_IRON_FACTOR, 1e-12),
		"Momentum + Iron Skin: below x1.07 one tick early, exactly x1.07 (+15 %% - 8 %%, added) on tick %d" % ramp)
	walker_runtime.observe_motion(delta, false)
	check(near(walker_runtime.walk_factor(100.0, 100.0), IRON_WALK_FACTOR) and near(walker_runtime.static_walk_factor(), IRON_WALK_FACTOR),
		"a stop resets Momentum only: x0.92 again; the static part is x0.92")
	# Predator: ADDED into the weapon channel before the one clamp.
	var alone := TraitRuntime.new(PassiveTraits.run_set([PREDATOR]))
	check(alone.weapon_damage_factor(100.0, 100.0) == 1.0 and near(alone.elite_weapon_damage_factor(100.0, 100.0), PREDATOR_FACTOR)
		and alone.has_elite_bonus() and alone.static_weapon_damage_factor() == 1.0,
		"Predator alone: x1.0 for ordinary targets, x1.25 for elites and bosses; the card preview stays plain")
	var with_glass := TraitRuntime.new(PassiveTraits.run_set([GLASS, PREDATOR]))
	check(near(with_glass.weapon_damage_factor(75.0, 75.0), GLASS_FACTOR)
		and near(with_glass.elite_weapon_damage_factor(75.0, 75.0), GLASS_PREDATOR_FACTOR)
		and not near(with_glass.elite_weapon_damage_factor(75.0, 75.0), DOUBLE_DIP_FACTOR, 1e-3),
		"Glass Cannon + Predator: x1.30 ordinary, x1.55 elite (added, never x1.625)")
	var orders := [[GLASS, LAST, PREDATOR], [GLASS, PREDATOR, LAST], [LAST, GLASS, PREDATOR], [LAST, PREDATOR, GLASS],
		[PREDATOR, GLASS, LAST], [PREDATOR, LAST, GLASS]]
	var same := true
	for order: Array in orders:
		var permuted := TraitRuntime.new(PassiveTraits.run_set(order))
		same = same and near(permuted.weapon_damage_factor(20.0, 75.0), LOW_RISK_FACTOR) \
			and near(permuted.elite_weapon_damage_factor(20.0, 75.0), LOW_ALL_FACTOR) \
			and near(permuted.elite_weapon_damage_factor(75.0, 75.0), GLASS_PREDATOR_FACTOR)
	check(same, "all six loadout orders: x1.70 / x1.95 at 20 of 75, x1.55 elite at full health")
	check(not PassiveTraits.run_set([PREDATOR]).is_neutral() and PassiveTraits.run_set([PREDATOR]).factor(DAMAGE) == 1.0
		and near(PassiveTraits.run_set([PREDATOR]).sum(ELITE), 0.25), "Predator's set: its own channel, the plain channel untouched")
	# The payload: frozen factors, copies and the contact rule.
	var payload_script: Script = load(PAYLOAD_SCRIPT)
	var payload: RefCounted = payload_script.new()
	payload.set("damage", 200.0)
	check(float(payload.get("trait_elite_damage_mult")) == 0.0 and float(payload.call("direct_hit_damage", 200.0)) == 200.0,
		"a payload built elsewhere has no elite factor and is neutral")
	var boss_stub := Node.new()
	boss_stub.add_to_group(&"bosses")
	var plain_stub := Node.new()
	check(float(payload.call("direct_hit_damage", 200.0, boss_stub)) == 200.0, "no elite factor: a boss target is neutral too")
	payload.set("trait_damage_mult", GLASS_FACTOR)
	payload.set("trait_elite_damage_mult", GLASS_PREDATOR_FACTOR)
	check(near(float(payload.call("direct_hit_damage", 200.0, boss_stub)), 310.0)
		and near(float(payload.call("direct_hit_damage", 200.0, plain_stub)), 260.0)
		and near(float(payload.call("direct_hit_damage", 200.0)), 260.0),
		"the target at contact chooses ONE factor: boss 310 (x1.55), ordinary or none 260 (x1.30)")
	check(float(payload.call("hit_damage", boss_stub, false)) == 200.0
		and float(payload.call("make_follow_up", 1.0).get("trait_elite_damage_mult")) == GLASS_PREDATOR_FACTOR
		and float(payload.call("make_boosted", null, false, 0.0).get("trait_elite_damage_mult")) == GLASS_PREDATOR_FACTOR,
		"hit_damage (bleed basis) never includes it; follow-up and boosted copies keep it")
	check(bool(payload_script.call("is_elite_or_boss", boss_stub)) and not bool(payload_script.call("is_elite_or_boss", plain_stub))
		and not bool(payload_script.call("is_elite_or_boss", null)), "contact rule: group bosses yes; a plain node or nothing no")
	boss_stub.free()
	plain_stub.free()
	# Malformed missing-health conditions: dropped and reported.
	var origin := PassiveCatalog.achievement_origin(SAND_SWEEPER)
	var bad_conditions: Array = [
		{"kind": &"missing_health", "channel": RATE, "value": 0.03},
		{"kind": &"missing_health", "channel": RATE, "value": 0.03, "step": 0.0},
		{"kind": &"missing_health", "channel": RATE, "value": 0.03, "step": 1.0},
		{"kind": &"missing_health", "channel": RATE, "value": 0.0, "step": 0.1},
		{"kind": &"missing_health", "channel": ARMOUR, "value": 0.03, "step": 0.1},
		# CHANGED CONTRACT (fortune traits): the unknown channel is `mana`
		# (`luck` ships now as a point channel).
		{"kind": &"missing_health", "channel": &"mana", "value": 0.03, "step": 0.1}]
	var dropped := true
	var reported := true
	for condition: Variant in bad_conditions:
		dropped = dropped and TraitSet.sanitize_condition(condition).is_empty()
		var row := {"id": &"combat_probe", "origin": origin, "name": "Probe", "description": "A probe.", "icon": &"node",
			"category": &"offensive", "condition": condition}
		var problems := PassiveTraits.validate([row])
		reported = reported and problems.size() == 1 and problems[0].contains("malformed condition")
	check(dropped and reported, "malformed missing-health conditions (incl. a point channel) are dropped and reported (6 cases)")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	var profile := ProfileData.create(ProfileOwner.local_owner())
	check(not PassiveRules.is_owned(profile, BERSERKER) and not PassiveRules.is_owned(profile, IRON_SKIN)
		and not PassiveRules.is_owned(profile, PREDATOR), "a fresh profile owns no combat trait")
	check(profile.grant_achievement(INTO_THE_DEPTHS) and PassiveRules.is_owned(profile, IRON_SKIN)
		and not PassiveRules.is_owned(profile, BERSERKER) and not PassiveRules.is_owned(profile, PREDATOR),
		"Into the Depths owns exactly Iron Skin")
	profile.grant_achievement(SAND_SWEEPER)
	profile.grant_achievement(ABOMINATION_SLAYER)
	check(PassiveRules.owned_passives(profile) == [BERSERKER, IRON_SKIN, PREDATOR], "exactly the three combat traits, catalog order")
	profile.revision = 1
	var decoded: Variant = ProfileCodec.decode(ProfileCodec.encode(profile), ProfileOwner.local_owner())
	var loaded: ProfileData = decoded.profile if int(decoded.status) == ProfileCodec.Status.OK else null
	check(loaded != null and PassiveRules.owned_passives(loaded) == [BERSERKER, IRON_SKIN, PREDATOR],
		"a stored save with the achievements owns all three at once (retroactive)")
	profile.economy.credit_units(REAPER, 20 * 1800)
	check(bool(SharedRules.purchase(profile, REAPER, &"shared.cure_capacity").ok) and bool(SharedRules.respec(profile).ok)
		and PassiveRules.owned_passives(profile) == [BERSERKER, IRON_SKIN, PREDATOR], "a shared purchase + respec removes nothing")
	check(await fresh_profile([SAND_SWEEPER, INTO_THE_DEPTHS, ABOMINATION_SLAYER]), "all three earned on a service profile")
	var auto_equipped := false
	for character_id in CHARACTER_IDS:
		auto_equipped = auto_equipped or not (gp.get_run_passives(character_id) as Array).is_empty()
	check(not auto_equipped, "earning them equips nothing for any character")
	for trait_id: StringName in [BERSERKER, IRON_SKIN, PREDATOR]:
		var every := true
		for character_id in CHARACTER_IDS:
			every = every and bool(gp.equip_passive(character_id, 0, trait_id).ok) and gp.get_run_passives(character_id) == [trait_id]
		check(every, "%s: every character equips it in the free slot" % trait_id)
	check(not bool(gp.equip_passive(GUN, 1, BERSERKER).ok) and gp.get_run_passives(GUN) == [PREDATOR],
		"a locked second slot refuses (the one free slot holds one trait)")
	check(bool(gp.equip_passive(GUN, 0, IRON_SKIN).ok), "Iron Skin equipped for the Gunslinger")
	var view: Dictionary = gp.get_character_stat_view(GUN)
	var base_armour := float(view.get("base_armour", -1.0)) + float(view.get("armour_bonus", 0.0))
	var expected_armour := minf(Contract.ARMOUR_CAP, base_armour + Contract.IRON_SKIN_ARMOUR)
	var build: RefCounted = gp.capture_run_build(GUN)
	check((build.call("traits") as RefCounted).call("ids") == [IRON_SKIN] and near(float(build.call("run_armour")), expected_armour)
		and near(float(build.call("armour")), base_armour), "the frozen build: Iron Skin, run armour = base + 0.15 (capped)")
	check(near(float(view.get("armour", -1.0)), expected_armour) and near(float(view.get("armour_tree", -1.0)), base_armour)
		and near(float(view.get("walk_effective", 0.0)), float(BASE_WALK[GUN]) * IRON_WALK_FACTOR)
		and near(float(view.get("walk_tree", 0.0)), float(BASE_WALK[GUN])),
		"the stat preview: armour with Iron Skin (tree value kept), walking x0.92")
	check(bool(gp.equip_passive(GUN, 0, BERSERKER).ok) and (build.call("traits") as RefCounted).call("ids") == [IRON_SKIN]
		and near(float(build.call("run_armour")), expected_armour),
		"a later loadout change never reaches the frozen build (no live profile read)")
	check(near(float(gp.get_character_stat_view(GUN).get("armour", -1.0)), base_armour), "the preview follows: Berserker keeps the base armour")


# ---------------------------------------------------------------- neutral --

func _test_neutral() -> void:
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		check(await fresh_profile([SAND_SWEEPER, INTO_THE_DEPTHS, ABOMINATION_SLAYER]), "%s: all three owned, none equipped" % character_id)
		var view: Dictionary = gp.get_character_stat_view(character_id)
		var base_armour := float(view.get("base_armour", 0.0))
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the plain arena composed" % character_id):
			continue
		var player: Node = arena.get("player")
		var state := state_of(arena)
		var runtime := runtime_of(arena)
		var raw := float(((player.get("upgrades") as Object).call("get_stats") as Object).get("interval"))
		check(runtime != null and bool(runtime.call("is_empty")) and float(player.call("get_trait_attack_rate_factor")) == 1.0
			and float(player.call("get_trait_elite_weapon_damage_factor")) == 1.0 and float(player.call("get_trait_walk_factor")) == 1.0,
			"%s: an empty runtime, every factor exactly 1.0" % character_id)
		state.set("hp", hp_at(float(state.get("max_hp")), 9))
		check(float(player.call("get_attack_interval")) == raw and float(state.get("max_hp")) == float(BASE_HP[character_id]),
			"%s: at 10 %% health the interval is the plain one (bit-exact)" % character_id)
		state.set("hp", float(state.get("max_hp")))
		check(near(float(state.get("armour")), base_armour) and float(player.call("get_walk_speed")) == float(BASE_WALK[character_id])
			and float(player.call("get_base_walk_speed")) == float(BASE_WALK[character_id]),
			"%s: base armour and base walking speed" % character_id)
		state.set("immunity_remaining", 0.0)
		state.call("apply_player_hit", 10.0, false)
		var incoming := float(state.get("last_hit_incoming_hp"))
		var ratio := float(state.get("last_hit_dealt_hp")) / incoming if incoming > 0.0 else -1.0
		state.set("immunity_remaining", 1.0e6)
		check(near(ratio, 1.0 - base_armour, 1e-9), "%s: an enemy hit is reduced by the base armour only" % character_id)
		if index == 0:
			var rng: RandomNumberGenerator = player.get("combat_rng")
			rng.seed = RNG_SEED
		var pellets := index == 2
		var distance := 1.4 if index == 1 else 2.5
		var walker := await strike(arena, distance, "walker", pellets)
		var elite := await strike(arena, distance, "elite", pellets)
		var refs := {"ratio": ratio, "walker": per_hit(walker, pellets), "elite": per_hit(elite, pellets)}
		plain[character_id] = refs
		if require(walker.get("payload") != null and elite.get("payload") != null, "%s: real plain attacks captured" % character_id):
			check(float(walker.payload.get("trait_elite_damage_mult")) == 0.0 and float(walker.payload.get("trait_damage_mult")) == 1.0
				and near(float(refs.walker), plain_hit(walker.payload), 1e-6) and float(refs.walker) > 0.0,
				"%s: the ordinary hit is the payload's plain damage; no elite factor frozen" % character_id)
			check(near(float(refs.elite), float(refs.walker), 1e-6) and bool(elite.elite_or_boss) and not bool(walker.elite_or_boss),
				"%s: an elite takes exactly the ordinary hit without Predator" % character_id)
		if index == 1:
			# The Reaper's bleed on an elite over one second (DOT reference).
			var bled := await strike(arena, distance, "elite", false, ticks_per_second())
			refs["elite_bleed"] = float(bled.get("bleed", -1.0))
			refs["elite_bleed_critical"] = bool(bled.get("critical", false))
		if index == 0:
			await strike(arena, 3.0, ABOMINATION, false)
			plain_rng_state = int((player.get("combat_rng") as RandomNumberGenerator).state)


# -------------------------------------------------------------- berserker --

func _test_berserker() -> void:
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		check(await fresh_profile([SAND_SWEEPER, DUNE_SURVIVOR], {character_id: [BERSERKER, GLASS]}, 2),
			"%s: Berserker + Glass Cannon equipped" % character_id)
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the Berserker arena composed" % character_id):
			continue
		var player: Node = arena.get("player")
		var state := state_of(arena)
		var top := float(state.get("max_hp"))
		var raw := float(((player.get("upgrades") as Object).call("get_stats") as Object).get("interval"))
		var floor_value := float(player.call("get_attack_interval_floor"))
		check(near(top, float(BASE_HP[character_id]) * GLASS_HP_SCALE) and near(float(state.get("hp")), top),
			"%s: the run maximum is %s (Glass Cannon)" % [character_id, str(float(BASE_HP[character_id]) * GLASS_HP_SCALE)])
		check(float(player.call("get_trait_attack_rate_factor")) == 1.0 and float(player.call("get_attack_interval")) == raw,
			"%s: full health: no bonus, the plain interval bit-exact" % character_id)
		var exact := true
		var above := true
		var below := true
		for steps in range(1, 10):
			var at := hp_at(top, steps)
			state.set("hp", at)
			exact = exact and near(float(player.call("get_trait_attack_rate_factor")), rate_for(steps), 1e-12) \
				and near(float(player.call("get_attack_interval")), expected_interval(raw, floor_value, 1.0, steps), 1e-12)
			state.set("hp", at + top * 1e-6)
			above = above and near(float(player.call("get_attack_interval")), expected_interval(raw, floor_value, 1.0, steps - 1), 1e-12)
			state.set("hp", at - top * 1e-6)
			below = below and near(float(player.call("get_attack_interval")), expected_interval(raw, floor_value, 1.0, steps), 1e-12)
		check(exact, "%s: all nine thresholds give interval / (1 + 0.03 n) exactly" % character_id)
		check(above, "%s: a hair above each threshold: one step less" % character_id)
		check(below, "%s: a hair below each threshold: the same step" % character_id)
		state.set("hp", 0.001)
		check(near(float(player.call("get_trait_attack_rate_factor")), RATE_FULL, 1e-12)
			and near(float(player.call("get_trait_weapon_damage_factor")), GLASS_FACTOR),
			"%s: near death: x1.27 at most; weapon damage stays Glass Cannon's x1.30" % character_id)
		# The weapon floor with the strongest attack-rate blessing.
		player.call("set_blessing_modifiers", 1.0, MAX_BLESSING_RATE)
		state.set("hp", hp_at(top, 9))
		check(raw / (MAX_BLESSING_RATE * RATE_FULL) < floor_value
			and float(player.call("get_attack_interval")) == floor_value,
			"%s: blessing x1.5 and +27 %%: held at the weapon floor %s" % [character_id, str(floor_value)])
		state.set("hp", top)
		check(near(float(player.call("get_attack_interval")), expected_interval(raw, floor_value, MAX_BLESSING_RATE, 0), 1e-12),
			"%s: the blessing alone again at full health" % character_id)
		player.call("set_blessing_modifiers", 1.0, 1.0)
		# A REAL trigger freezes the cooldown at the trigger, in whole ticks.
		state.set("hp", hp_at(top, 9))
		await physics(1)
		var axes := clear_axes(arena, 3.0)
		var direction := axes[0] if not axes.is_empty() else Vector3.RIGHT
		player.call("_perform_attack", direction)
		var cooldown := float(player.get("shot_cooldown"))
		check(near(cooldown, expected_interval(raw, floor_value, 1.0, 9), 1e-12),
			"%s: the real attack starts the +27 %% cooldown" % character_id)
		var ticks := ceili(cooldown * float(ticks_per_second()) - 1e-9)
		await physics(ticks - 1)
		var early := float(player.get("shot_cooldown"))
		await physics(1)
		check(early > 1e-9 and float(player.get("shot_cooldown")) <= 1e-9,
			"%s: still cooling after %d whole ticks, ready on tick %d" % [character_id, ticks - 1, ticks])
		arena.call("refresh_hud")
		check(String((arena.hud.character_label as Label).text).contains("Berserker: +27% attack rate"), "%s: HUD +27%%" % character_id)
		# Healing reverses it at once: 10 % + 50 % = 60 % health, four steps.
		var gained := float(state.call("heal_hp", top * 0.5))
		player.call("_perform_attack", direction)
		check(gained > 0.0 and near(float(player.get("shot_cooldown")), expected_interval(raw, floor_value, 1.0, 4), 1e-9)
			and near(float(player.call("get_trait_attack_rate_factor")), rate_for(4), 1e-9),
			"%s: a real heal to 60 %%: the next attack uses +12 %% only" % character_id)
		arena.call("refresh_hud")
		check(String((arena.hud.character_label as Label).text).contains("Berserker: +12% attack rate"), "%s: HUD +12%%" % character_id)
		if index == 0:
			gl.set_locale_now("de")
			arena.call("refresh_hud")
			check(String((arena.hud.character_label as Label).text).contains("Berserker: +12 % Angriffstempo"), "DE HUD line")
			gl.set_locale_now("en")
		state.set("hp", top)
		check(float(player.call("get_trait_attack_rate_factor")) == 1.0 and float(player.call("get_attack_interval")) == raw,
			"%s: full again: bit-exact plain interval (no drift)" % character_id)


# -------------------------------------------------------------- iron skin --

func _test_iron_skin() -> void:
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		check(await fresh_profile([INTO_THE_DEPTHS], {character_id: [IRON_SKIN]}), "%s: Iron Skin equipped" % character_id)
		var view: Dictionary = gp.get_character_stat_view(character_id)
		var base_armour := float(view.get("base_armour", 0.0)) + float(view.get("armour_bonus", 0.0))
		var expected := minf(Contract.ARMOUR_CAP, base_armour + Contract.IRON_SKIN_ARMOUR)
		var walk := float(BASE_WALK[character_id]) * IRON_WALK_FACTOR
		check(near(float(view.get("armour", -1.0)), expected) and near(float(view.get("walk_effective", 0.0)), walk),
			"%s: the stat preview shows armour %s and %s m/s" % [character_id, str(expected), str(walk)])
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the Iron Skin arena composed" % character_id):
			continue
		var player: Node = arena.get("player")
		var state := state_of(arena)
		check(near(float(state.get("armour")), expected) and float(state.get("armour")) <= Contract.ARMOUR_CAP,
			"%s: the run binds armour base + 0.15 once (cap 0.50)" % character_id)
		check(near(float(player.call("get_walk_speed")), walk) and near(float(player.call("get_base_walk_speed")), walk)
			and near(float(player.call("get_trait_walk_factor")), IRON_WALK_FACTOR),
			"%s: walking x0.92 (live and permanent previews)" % character_id)
		state.set("immunity_remaining", 0.0)
		state.call("apply_player_hit", 10.0, false)
		var incoming := float(state.get("last_hit_incoming_hp"))
		var ratio := float(state.get("last_hit_dealt_hp")) / incoming if incoming > 0.0 else -1.0
		state.set("immunity_remaining", 1.0e6)
		check(near(ratio, 1.0 - expected, 1e-9), "%s: an enemy hit is reduced by exactly the bound armour" % character_id)
		var refs: Dictionary = plain.get(character_id, {})
		check(not refs.is_empty() and near(float(refs.get("ratio", 0.0)) - ratio, expected - base_armour, 1e-9),
			"%s: against the plain run the hit costs %s less of each point (Iron Skin's share)" % [character_id, str(expected - base_armour)])
		state.set("hp", hp_at(float(state.get("max_hp")), 9))
		check(float(player.call("get_trait_attack_rate_factor")) == 1.0 and float(player.call("get_trait_weapon_damage_factor")) == 1.0
			and float(player.call("get_trait_elite_weapon_damage_factor")) == 1.0,
			"%s: no attack-rate or damage change at low health" % character_id)
		state.set("hp", float(state.get("max_hp")))


# --------------------------------------------------------------- predator --

func _test_predator() -> void:
	var payload_script: Script = load(PAYLOAD_SCRIPT)
	for index in range(CHARACTER_IDS.size()):
		var character_id: StringName = CHARACTER_IDS[index]
		check(await fresh_profile([ABOMINATION_SLAYER], {character_id: [PREDATOR]}), "%s: Predator equipped" % character_id)
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the Predator arena composed" % character_id):
			continue
		var player: Node = arena.get("player")
		check(float(player.call("get_trait_weapon_damage_factor")) == 1.0
			and near(float(player.call("get_trait_elite_weapon_damage_factor")), PREDATOR_FACTOR),
			"%s: x1.0 ordinary, x1.25 elite and boss" % character_id)
		if index == 0:
			var rng: RandomNumberGenerator = player.get("combat_rng")
			rng.seed = RNG_SEED
		var pellets := index == 2
		var distance := 1.4 if index == 1 else 2.5
		var walker := await strike(arena, distance, "walker", pellets)
		var elite := await strike(arena, distance, "elite", pellets)
		var boss := await strike(arena, distance if index != 0 else 3.0, ABOMINATION, pellets)
		if not require(walker.get("payload") != null and elite.get("payload") != null and boss.get("payload") != null,
				"%s: three real attacks captured" % character_id):
			continue
		var payload: RefCounted = walker.payload
		var stats: Object = (player.get("upgrades") as Object).call("get_stats")
		check(float(payload.get("trait_damage_mult")) == 1.0 and near(float(payload.get("trait_elite_damage_mult")), PREDATOR_FACTOR)
			and float(payload.get("reference_damage")) == float(stats.call("reference_volley"))
			and float(payload.get("damage")) == float(stats.get("damage")) and float(stats.call("shown_damage")) == float(stats.get("damage")),
			"%s: the trigger freezes x1.0 and x1.25; damage, card preview and reference volley stay plain" % character_id)
		var unit := plain_hit(payload)
		check(near(per_hit(walker, pellets), unit, 1e-6) and not bool(walker.elite_or_boss),
			"%s: an ordinary Walker takes the plain hit (negative control)" % character_id)
		check(near(per_hit(elite, pellets), plain_hit(elite.payload) * PREDATOR_FACTOR, 1e-6) and bool(elite.elite_or_boss),
			"%s: a REAL elite takes exactly x1.25 at contact" % character_id)
		check(near(per_hit(boss, pellets), plain_hit(boss.payload) * PREDATOR_FACTOR, 1e-6) and bool(boss.elite_or_boss),
			"%s: a REAL Dune Abomination takes exactly x1.25 at contact" % character_id)
		var refs: Dictionary = plain.get(character_id, {})
		check(not refs.is_empty() and near(per_hit(elite, pellets), float(refs.get("elite", 0.0)) * PREDATOR_FACTOR, 1e-6)
			and near(per_hit(walker, pellets), float(refs.get("walker", 0.0)), 1e-6),
			"%s: against the plain run: elite x1.25, ordinary unchanged" % character_id)
		if pellets:
			check(int(elite.get("hits", 0)) >= 1 and int(boss.get("hits", 0)) >= 1, "%s: real pellets reached each target" % character_id)
		if index == 1:
			# Bleed (DOT) is computed from the unboosted hit.
			var plain_elite_bleed := float(refs.get("elite_bleed", -1.0))
			var bled := await strike(arena, distance, "elite", false, ticks_per_second())
			check(bled.get("payload") != null and near(float((bled.payload as RefCounted).call("hit_damage", null, false)), plain_hit(bled.payload))
				and plain_elite_bleed >= 0.0 and float(bled.get("bleed", -1.0)) >= 0.0
				and (bool(bled.get("critical", false)) != bool(refs.get("elite_bleed_critical", false))
					or near(float(bled.bleed), plain_elite_bleed, 1e-6)),
				"Reaper: an elite's bleed over one second equals the plain run's (DOT never boosted)")
		if index == 0:
			check(int((player.get("combat_rng") as RandomNumberGenerator).state) == plain_rng_state,
				"Gunslinger: the same seeded attacks leave the combat RNG exactly where the plain run left it")
			# Every shipped boss type is recognised at contact by the real payload.
			var all_bosses := true
			var axes := clear_axes(arena, 8.0)
			var away := axes[0] if not axes.is_empty() else Vector3.RIGHT
			for path: String in BOSS_DEFINITIONS:
				var real_boss: Node3D = spawn_target(arena, path, (player as Node3D).global_position + away * 7.0)
				await physics(2)
				all_bosses = all_bosses and real_boss != null and real_boss.is_in_group(&"bosses") \
					and bool(payload_script.call("is_elite_or_boss", real_boss)) \
					and near(float(payload.call("direct_hit_damage", 100.0, real_boss)), 125.0) \
					and float(payload.call("direct_hit_damage", 100.0, null)) == 100.0
				if real_boss != null:
					real_boss.queue_free()
				await physics(2)
			arena.combat.clear_transient_actors(null)
			check(all_bosses, "all five boss types (Abomination, Saint, Gravekeeper, Pursuer, King): x1.25 at contact")
			# The actual target decides: a shot aimed past an ordinary Walker
			# standing in front of an elite strikes the Walker at x1.0.
			var line_axes := clear_axes(arena, 6.0)
			var line := line_axes[0] if not line_axes.is_empty() else Vector3.RIGHT
			var front := spawn_target(arena, "walker", (player as Node3D).global_position + line * 2.0)
			var behind := spawn_target(arena, "elite", (player as Node3D).global_position + line * 4.5)
			await physics(2)
			if require(front != null and behind != null, "a Walker in front of an elite"):
				var front_before := float(front.get("health"))
				captured.clear()
				player.call("_perform_attack", line)
				await physics(12)
				var front_loss := front_before - float(front.get("health"))
				var shot_payload: RefCounted = captured[0][0] if not captured.is_empty() else null
				check(shot_payload != null and near(front_loss, plain_hit(shot_payload) * (float(shot_payload.get("crit_multiplier"))
					if bool(captured[0][1]) else 1.0), 1e-6), "the ordinary enemy met first takes x1.0, never the elite factor")
				front.queue_free()
				behind.queue_free()
				await physics(2)
	# Glass Cannon + Predator in a real run: added into one channel.
	check(await fresh_profile([ABOMINATION_SLAYER, DUNE_SURVIVOR], {GUN: [GLASS, PREDATOR]}, 2), "Glass Cannon + Predator equipped")
	var combo: Node = await new_arena(0)
	if not require(combo != null, "the combination arena composed"):
		return
	var combo_walker := await strike(combo, 2.5, "walker", false)
	var combo_elite := await strike(combo, 2.5, "elite", false)
	var combo_boss := await strike(combo, 3.0, ABOMINATION, false)
	if require(combo_walker.get("payload") != null and combo_elite.get("payload") != null and combo_boss.get("payload") != null,
			"three real combination shots captured"):
		check(near(float(combo_walker.payload.get("trait_damage_mult")), GLASS_FACTOR)
			and near(float(combo_walker.payload.get("trait_elite_damage_mult")), GLASS_PREDATOR_FACTOR),
			"the trigger freezes x1.30 and x1.55")
		check(near(per_hit(combo_walker, false), plain_hit(combo_walker.payload) * GLASS_FACTOR, 1e-6), "a REAL ordinary hit: x1.30")
		check(near(per_hit(combo_elite, false), plain_hit(combo_elite.payload) * GLASS_PREDATOR_FACTOR, 1e-6)
			and not near(per_hit(combo_elite, false), plain_hit(combo_elite.payload) * DOUBLE_DIP_FACTOR, 1e-3),
			"a REAL elite hit: x1.55 (added), never x1.625")
		check(near(per_hit(combo_boss, false), plain_hit(combo_boss.payload) * GLASS_PREDATOR_FACTOR, 1e-6), "a REAL boss hit: x1.55")
		check(int(combo.director.max_enemies) == 240, "the shipped live-enemy cap stays 240")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	check(await fresh_profile([SAND_SWEEPER, INTO_THE_DEPTHS, ABOMINATION_SLAYER], {GUN: [BERSERKER, IRON_SKIN, PREDATOR]}, 3),
		"all three combat traits in the Gunslinger's three slots")
	var view: Dictionary = gp.get_character_stat_view(GUN)
	var expected_armour := minf(Contract.ARMOUR_CAP, float(view.get("base_armour", 0.0)) + float(view.get("armour_bonus", 0.0))
		+ Contract.IRON_SKIN_ARMOUR)
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the lifecycle arena composed"):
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
	check(no_rank and String(hud.get("line", "")) == "Passives: Berserker, Iron Skin, Predator",
		"the real HUD entry lists the three traits by name, no rank, no numeral")
	check(controller.get_child_count() == 0 and (controller.call("owned_visuals") as Array).is_empty(),
		"no effect, view or orbit visual for a trait")
	var upgrades: Object = player.get("upgrades")
	check(int(upgrades.call("get_selected_count")) == 0 and (upgrades.get("equipped_passives") as Array).is_empty(),
		"no card bound, no build slot taken")
	arena.call("refresh_hud")
	var hud_text := String((arena.hud.character_label as Label).text)
	check(hud_text.contains("Iron Skin") and hud_text.contains("Predator: +25% vs elites and bosses")
		and hud_text.contains("Berserker: +0% attack rate"), "HUD identity lines: Berserker +0%, Iron Skin, Predator +25%")
	gl.set_locale_now("de")
	arena.call("refresh_hud")
	hud_text = String((arena.hud.character_label as Label).text)
	check(hud_text.contains("Eisenhaut") and hud_text.contains("Raubtier: +25 % gegen Elitegegner und Bosse"), "DE HUD lines")
	gl.set_locale_now("en")
	check(near(float(state.get("armour")), expected_armour) and near(float(player.call("get_walk_speed")), 8.0 * IRON_WALK_FACTOR),
		"armour and walking of Iron Skin")
	var raw := float((upgrades.call("get_stats") as Object).get("interval"))
	var floor_value := float(player.call("get_attack_interval_floor"))
	# Pause freezes a running Berserker cooldown.
	var top := float(state.get("max_hp"))
	state.set("hp", hp_at(top, 5))
	await physics(1)
	player.call("_perform_attack", Vector3.RIGHT)
	var started := float(player.get("shot_cooldown"))
	arena.call("toggle_pause")
	await physics(ticks_per_second())
	check(near(started, expected_interval(raw, floor_value, 1.0, 5), 1e-12) and float(player.get("shot_cooldown")) == started,
		"pause freezes the +15 % cooldown exactly")
	arena.call("toggle_pause")
	await physics(2)
	# A level-up choice never offers a trait.
	state.call("add_xp", int(state.call("xp_to_next_level")))
	arena.call("check_level_up")
	await frames(4)
	if require(int(arena.get("flow_state")) == FLOW_UPGRADE, "a real level-up choice is open"):
		var offer: Array = arena.level_ups.current_offer
		check(not offer.has(BERSERKER) and not offer.has(IRON_SKIN) and not offer.has(PREDATOR), "a trait is never offered")
		if not offer.is_empty():
			arena.level_ups.choose(offer[0])
		await frames(4)
	check(int(arena.get("flow_state")) == FLOW_PLAYING, "the run resumes")
	# Travel keeps the bound armour, the runtime and the live factors.
	arena.travel.debug_enabled = true
	if require(bool(arena.travel.debug_travel_now(true)), "travel starts"):
		var left := false
		for index in range(240):
			if not arena.flow.is_playing():
				left = true
			elif left:
				break
			await process_frame
		check(left and arena.flow.is_playing(), "travel ran and the run plays again")
	# The chosen card may have changed the maximum: read it again.
	top = float(state.get("max_hp"))
	state.set("hp", hp_at(top, 5))
	check(runtime_of(arena) == runtime and near(float(state.get("armour")), expected_armour)
		and near(float(player.call("get_trait_attack_rate_factor")), rate_for(5), 1e-12)
		and near(float(player.call("get_trait_elite_weapon_damage_factor")), PREDATOR_FACTOR),
		"after travel: the same runtime, the same armour, x1.15 rate at 50 %, x1.25 elite")
	# Restart: fresh, no stacking.
	arena.call("toggle_pause")
	arena.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	if not require(fresh != arena and fresh.get("run_state") != null, "Restart built a new Arena"):
		return
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	var fresh_player: Node = fresh.get("player")
	check(runtime_of(fresh) != null and runtime_of(fresh) != runtime and near(float(state_of(fresh).get("armour")), expected_armour)
		and float(fresh_player.call("get_trait_attack_rate_factor")) == 1.0
		and near(float(fresh_player.call("get_trait_elite_weapon_damage_factor")), PREDATOR_FACTOR)
		and near(float(fresh_player.call("get_walk_speed")), 8.0 * IRON_WALK_FACTOR),
		"Restart: a fresh runtime, armour bound once (never +0.30), full health x1.0 rate, x1.25 elite, x0.92 walking")
	# RESULT freezes the cooldown for good.
	fresh.run_state.set("hp", hp_at(float(fresh.run_state.get("max_hp")), 9))
	await physics(1)
	fresh_player.call("_perform_attack", Vector3.RIGHT)
	fresh.call("finish_run", false, &"hit")
	await frames(6)
	var frozen := float(fresh_player.get("shot_cooldown"))
	await physics(ticks_per_second())
	check(int(fresh.get("flow_state")) == FLOW_RESULT and float(fresh_player.get("shot_cooldown")) == frozen and frozen > 0.0,
		"RESULT freezes the running cooldown (no step afterwards)")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(current_scene != fresh, "Title frees the run")
