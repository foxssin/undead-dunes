extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT RISK (docs/ARCHITECTURE.md "Passives", Traits; docs/PASSIVES.md
# "Risk traits"): the three shipped cardless traits Glass Cannon, Last Stand
# and Momentum, from their catalog data to the REAL shipped Arena. Every
# expectation is an independent literal (tests/fixtures/passive_contract.gd
# and the constants below), never production output. Headless.
#
#   catalog    exact ids, achievement origins, categories, icons (distinct
#              12 x 12 maps), cardless kind, exact values, validate(), the
#              exact EN effect texts and DE / PL rows, .po entries
#   rules      the live trait set: Glass Cannon x1.30 / x0.75; Last Stand
#              strictly below 30 % (boundary both sides, invalid maxima);
#              Glass Cannon + Last Stand ADDED (x1.70, never x1.82) in either
#              loadout order; the momentum clock in exact whole physics ticks
#              (linear, the full +15 % on the 3 s tick and not one tick
#              earlier, capped, reset); the voluntary-walking predicate
#              (wall push, slide, knockback, teleport, dash); malformed
#              conditions are dropped and reported
#   ownership  retroactive achievement grants on real profiles and a decoded
#              save, the genuine First Steps route, every character may
#              equip, nothing auto-equips, respecs keep them, the frozen run
#              build and the character stat preview (Glass Cannon 75 HP)
#   neutral    owned but unequipped traits change nothing in a real run
#              (factors exactly 1.0, 100 HP, base walk, payload 1.0, no clock)
#   damage     Glass Cannon in real runs: 75 HP, a REAL Gunslinger shot and a
#              REAL Desert Reaper swing deal exactly x1.30 of the plain run,
#              while stats.damage, the reference volley, bleed and enemy hits
#              on the player stay identical; the card preview shows x1.30
#   health     Last Stand in real runs (alone: 30 of 100; with Glass Cannon:
#              22.5 of 75): inactive AT the boundary, active strictly below,
#              real shot x1.70 with both, healing ends it on the next shot,
#              HUD feedback EN / DE
#   momentum   Momentum in real runs: the walking factor reaches exactly
#              x1.15 on the 3 s tick of real input walking, the real velocity
#              follows, stopping / a wall push / idle teleports / a Sand Step
#              dash never build it, HUD feedback
#   lifecycle  all three in one loadout: trait HUD entries without ranks, no
#              effect, view or orbit visual; pause and a level-up choice
#              freeze the clock, travel resets it, Restart builds a fresh
#              runtime without stacking (75 HP again), RESULT freezes it
#
# Summary: "TRAIT RISK checks=N failures=M sections=K/8"; exit 1 on any
# failure or an incomplete section. All four persistence leases; in-memory
# profile stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/trait_risk.gd
#
# Scripts that name autoloads (Player, UpgradeState, RunState, the effect
# texts, the dialog helpers, the upgrade presentation, AttackPayload) are
# reached through the running scene or loaded at RUNTIME after startup; this
# script preloads only pure scripts and annotates nothing that names one.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")
const TraitRuntime := preload("res://scripts/progression/passives/passive_trait_runtime.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const PRESENTATION_SCRIPT := "res://scripts/upgrades/upgrade_presentation.gd"
const PAYLOAD_SCRIPT := "res://scripts/upgrades/attack_payload.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 26, "rules": 34, "ownership": 18, "neutral": 10, "damage": 15, "health": 16,
	"momentum": 16, "lifecycle": 16}
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
const RUN_FACTS := {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes", "eligible": true}
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CHARACTER_IDS: Array[StringName] = [GUN, REAPER, SCATTER]
const GLASS := &"glass_cannon"
const LAST := &"last_stand"
const MOMENTUM := &"momentum"
const WARDEN := &"warden_blades"
const DUNE_SURVIVOR := &"survival_victory"
const LONG_NIGHT := &"endless_ten_minutes"
const FIRST_STEPS := &"first_run_completed"
const SLOTS := &"shared.passive_slots"
const HP := &"max_hp"
const WALK := &"walk_speed"
const DAMAGE := &"weapon_damage"
# Independent expected numbers.
const GUN_BASE_HP := 100.0
const GUN_BASE_WALK := 8.0
const GLASS_HP := 75.0
const LAST_THRESHOLD_ALONE := 30.0
const LAST_THRESHOLD_GLASS := 22.5
const GLASS_FACTOR := 1.30
const LAST_FACTOR := 1.40
const BOTH_FACTOR := 1.70
const COMPOUNDED_FACTOR := 1.82
const MOMENTUM_FACTOR := 1.15
const NOTE_EN := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
const SCOPE_EN := "Weapon damage means the direct hits of your normal weapon only: never bleed, explosions, shards, passives or Ultimates."
const GLASS_TEXT_EN := NOTE_EN + "\n-25% maximum health\n+30% weapon damage\n" + SCOPE_EN
const LAST_TEXT_EN := NOTE_EN + "\n+40% weapon damage while your health is below 30% of its maximum\n" + SCOPE_EN
const MOMENTUM_TEXT_EN := NOTE_EN + "\nUp to +15% walking speed, built up evenly over 3 s of continuous walking"
const NEW_MESSAGES := ["Glass Cannon", "Last Stand", "Momentum",
	"{value}% weapon damage while your health is below {threshold}% of its maximum",
	"Up to {value}% walking speed, built up evenly over {seconds} s of continuous walking", SCOPE_EN,
	"{name}: +{percent}% walking speed"]
const TRANSLATED_NAMES := {"de": ["Glaskanone", "Letztes Gefecht", "Schwung"],
	"pl": ["Szklane działo", "Ostatni bastion", "Rozpęd"]}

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
# Strikes of the current arena (each uses the next clear axis, so an earlier
# sturdy target never stands in the line of fire).
var strike_index := 0
# The walking corridor's centre and the current leg's sign (walk_ticks).
var walk_home := Vector3.INF
var walk_sign := 1.0
# Plain-run references measured in the neutral section.
var plain_shot_loss := 0.0
var plain_swing_loss := 0.0
var plain_damage := 0.0
var plain_reference := 0.0
var plain_bleed := 0.0
var plain_hit_loss := 0.0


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
	begin_section("damage")
	await _test_damage()
	end_section()
	begin_section("health")
	await _test_health()
	end_section()
	begin_section("momentum")
	await _test_momentum()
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
	print("TRAIT RISK checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func ramp_ticks() -> int:
	# The whole physics ticks of the 3 s ramp (180 at 60 Hz).
	return roundi(Contract.MOMENTUM_SECONDS * float(ticks_per_second()))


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
	walk_home = Vector3.INF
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


func clear_axes(arena: Node, length: float, both_ways: bool = true) -> Array[Vector3]:
	# The axis directions from the player with open ground (no WORLD body)
	# for `length` metres (and the opposite way too when both_ways).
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
		var signs: Array[float] = [1.0, -1.0]
		if not both_ways:
			signs = [1.0]
		for sign_value in signs:
			for step in range(1, ceili(length) + 1):
				query.transform = Transform3D(Basis.IDENTITY, player.global_position + direction * sign_value * float(step) + Vector3.UP)
				if not space.intersect_shape(query, 1).is_empty():
					clear = false
		if clear:
			result.append(direction)
	return result


func clear_axis(arena: Node, length: float, both_ways: bool = true) -> Vector3:
	var axes := clear_axes(arena, length, both_ways)
	return axes[0] if not axes.is_empty() else Vector3.RIGHT


func spawn_walker(arena: Node, at: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func strike(arena: Node, distance: float) -> Dictionary:
	# ONE real attack of the run's own Player (the production trigger) at a
	# sturdy Walker `distance` m away on open ground: the captured payload,
	# its crit roll and the Walker's health loss from that attack only.
	var player: Node3D = arena.get("player")
	var axes := clear_axes(arena, distance + 2.0, false)
	var direction := axes[strike_index % axes.size()] if not axes.is_empty() else Vector3.RIGHT
	strike_index += 1
	var enemy := spawn_walker(arena, player.global_position + direction * distance)
	if enemy == null:
		return {}
	await physics(3)
	var before := float(enemy.get("health"))
	captured.clear()
	player.call("_perform_attack", direction)
	var loss := before - float(enemy.get("health"))
	for index in range(40):
		if loss > 0.0:
			break
		await physics_frame
		loss = before - float(enemy.get("health"))
	var entry: Array = captured[0] if not captured.is_empty() else [null, false]
	var result := {"loss": loss, "payload": entry[0], "critical": bool(entry[1]), "enemy": enemy}
	return result


func expected_direct(payload: RefCounted, critical: bool) -> float:
	# The direct hit of a full-health sturdy target from the payload's own
	# frozen numbers (no execute, no distance rule, no chain), x the trait.
	var amount := float(payload.get("damage"))
	if critical:
		amount *= float(payload.get("crit_multiplier"))
	return amount * float(payload.get("trait_damage_mult"))


func walk_ticks(arena: Node, ticks: int, axis: Vector3) -> int:
	# Real input walking back and forth along `axis` inside a 3 m corridor
	# around walk_home (turning never stops the walk) until the runtime counted
	# `ticks` more REAL walking steps; returns the physics frames used
	# (bounded). The input stays pressed afterwards (callers release it).
	var runtime := runtime_of(arena)
	var player: Node3D = arena.get("player")
	if not walk_home.is_finite() or player.global_position.distance_to(walk_home) > 6.0:
		walk_home = player.global_position
		walk_sign = 1.0
	var start := int(runtime.get("moving_steps"))
	var used := 0
	press_direction(axis * walk_sign)
	while int(runtime.get("moving_steps")) - start < ticks and used < ticks * 3 + 30:
		var offset := (player.global_position - walk_home).dot(axis)
		if offset > 1.5 and walk_sign > 0.0:
			walk_sign = -1.0
			press_direction(axis * walk_sign)
		elif offset < -1.5 and walk_sign < 0.0:
			walk_sign = 1.0
			press_direction(axis * walk_sign)
		await physics_frame
		used += 1
	return used


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	var traits: Array[StringName] = [GLASS, LAST, MOMENTUM]
	# CHANGED CONTRACT (combat traits): the three risk traits stay the FIRST
	# three traits, right after the six automatic passives (catalog indices
	# 6..8); the combat traits follow them (tests/regression/trait_combat.gd).
	check(Contract.has_prefix(PassiveCatalog.trait_ids(), traits) and traits == Contract.RISK_TRAITS
		and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES and PassiveCatalog.ids().slice(6, 9) == traits
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES,
		"three risk traits appended after the six automatic passives (catalog entries 7-9)")
	var achievements := {GLASS: DUNE_SURVIVOR, LAST: LONG_NIGHT, MOMENTUM: FIRST_STEPS}
	var categories := {GLASS: &"offensive", LAST: &"offensive", MOMENTUM: &"utility"}
	var names := {GLASS: "Glass Cannon", LAST: "Last Stand", MOMENTUM: "Momentum"}
	# The catalog stores neutral keys: the exact stable name keys, English via en.po.
	var name_keys := {GLASS: "king.glass_cannon", LAST: "king.last_stand", MOMENTUM: "king.momentum"}
	for trait_id in traits:
		check(PassiveCatalog.is_trait(trait_id) and PassiveCatalog.kind(trait_id) == &"trait"
			and PassiveCatalog.upgrade_id(trait_id) == &"" and UpgradeCatalog.passive_card(trait_id) == null
			and UpgradeCatalog.get_definition(trait_id) == null, "%s: cardless trait (no upgrade id, no card)" % trait_id)
		check(PassiveCatalog.origin(trait_id) == PassiveCatalog.achievement_origin(achievements[trait_id])
			and PassiveCatalog.origin_node(trait_id) == &"" and PassiveCatalog.origin_character(trait_id) == &""
			and achievements[trait_id] == Contract.TRAIT_ACHIEVEMENTS[trait_id],
			"%s: achievement origin %s, no node, no character" % [trait_id, achievements[trait_id]])
		check(PassiveCatalog.category(trait_id) == categories[trait_id] and PassiveCatalog.icon_id(trait_id) == trait_id
			and PassiveCatalog.display_name(trait_id) == name_keys[trait_id]
			and _en(PassiveCatalog.display_name(trait_id)) == names[trait_id]
			and _en(PassiveCatalog.description(trait_id)).contains("every character"),
			"%s: %s, own icon, name, description" % [trait_id, categories[trait_id]])
	var glass_mods := TraitSet.sanitize_modifiers(PassiveCatalog.entry(GLASS).get("modifiers", {}))
	check(glass_mods.size() == 2 and near(float(glass_mods[DAMAGE]), Contract.GLASS_DAMAGE) and near(float(glass_mods[HP]), Contract.GLASS_MAX_HP)
		and near(float(glass_mods[DAMAGE]), 0.30) and near(float(glass_mods[HP]), -0.25)
		and not PassiveCatalog.entry(GLASS).has("condition"), "Glass Cannon: exactly +30 % weapon damage, -25 % maximum HP")
	var last_condition := TraitSet.sanitize_condition(PassiveCatalog.entry(LAST).get("condition", {}))
	check(StringName(last_condition.get("kind", &"")) == &"low_health" and StringName(last_condition.get("channel", &"")) == DAMAGE
		and near(float(last_condition.get("value", 0.0)), 0.40) and near(float(last_condition.get("below_health", 0.0)), 0.30)
		and TraitSet.sanitize_modifiers(PassiveCatalog.entry(LAST).get("modifiers", {})).is_empty(),
		"Last Stand: exactly +40 % weapon damage below 30 % health, nothing unconditional")
	var momentum_condition := TraitSet.sanitize_condition(PassiveCatalog.entry(MOMENTUM).get("condition", {}))
	check(StringName(momentum_condition.get("kind", &"")) == &"momentum" and StringName(momentum_condition.get("channel", &"")) == WALK
		and near(float(momentum_condition.get("value", 0.0)), 0.15) and near(float(momentum_condition.get("ramp_seconds", 0.0)), 3.0)
		and TraitSet.sanitize_modifiers(PassiveCatalog.entry(MOMENTUM).get("modifiers", {})).is_empty(),
		"Momentum: up to +15 % walking speed over 3 s, nothing unconditional")
	check(PassiveTraits.validate(PassiveCatalog.PASSIVES).is_empty(), "the live catalog validates")
	var cards: Array[StringName] = []
	for definition: Variant in UpgradeCatalog.passive_cards():
		cards.append((definition as UpgradeDefinition).passive_id)
	check(cards == Contract.AUTOMATIC_PASSIVES and cards.size() == 6, "still exactly six passive cards (traits add none)")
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
	check(String(Effect.call("base_text", GLASS)) == GLASS_TEXT_EN, "Glass Cannon: exact EN effect text")
	check(String(Effect.call("base_text", LAST)) == LAST_TEXT_EN, "Last Stand: exact EN effect text")
	check(String(Effect.call("base_text", MOMENTUM)) == MOMENTUM_TEXT_EN, "Momentum: exact EN effect text (no weapon note)")
	check(String(Modal.call("card_name", LAST)) == "Last Stand (trait)" and int(Effect.call("max_rank", MOMENTUM)) == 0,
		"the dialog marks the trait; no run ranks")
	gl.set_locale_now("de")
	check(String(Effect.call("base_text", MOMENTUM)).contains("Bis zu +15 % Laufgeschwindigkeit, gleichmäßig aufgebaut über 3 s ununterbrochenes Laufen")
		and String(Effect.call("base_text", LAST)).contains("+40 % Waffenschaden, solange deine Gesundheit unter 30 % ihres Maximums liegt"),
		"DE: exact translated condition rows")
	gl.set_locale_now("pl")
	check(String(Effect.call("base_text", LAST)).contains("+40% obrażeń broni, gdy twoje zdrowie jest poniżej 30% maksimum")
		and String(Effect.call("base_text", GLASS)).contains("+30% obrażeń broni"), "PL: exact translated rows")
	gl.set_locale_now("en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders;
	# the catalog's description keys too; the name keys carry the exact
	# DE / PL names.
	var catalogs := _po_catalogs()
	var name_key_list := ["king.glass_cannon", "king.last_stand", "king.momentum"]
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
	# CHANGED CONTRACT (combat traits): Berserker's missing-health message is
	# appended after the three risk messages (exact prefix).
	# CHANGED CONTRACT (survival traits): the isolation and wounded-target
	# messages are appended after these four (exact prefix, exact full list).
	# The source messages are neutral keys; their English (en.po) is compared
	# (a non-key maps to "" and can never match).
	var condition_sources := _en_list(Effect.call("condition_source_messages"))
	check(condition_sources.slice(0, 4) == PackedStringArray([NEW_MESSAGES[3], NEW_MESSAGES[4], SCOPE_EN,
			"{value}% attack rate of your normal weapon per full {step}% of missing health, up to {max}%"])
		and condition_sources == PackedStringArray([NEW_MESSAGES[3], NEW_MESSAGES[4], SCOPE_EN,
			"{value}% attack rate of your normal weapon per full {step}% of missing health, up to {max}%",
			"{value}% weapon damage while no living enemy on your level is within {radius} m of you (checked as each attack starts)",
			"{value}% weapon damage against an enemy below {threshold}% of its maximum health before the hit, bosses included; never an instant kill"]),
		"the condition source messages")


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	var glass := PassiveTraits.run_set([GLASS])
	check(glass.ids() == [GLASS] and near(glass.factor(DAMAGE), GLASS_FACTOR) and near(glass.factor(HP), 0.75)
		and glass.factor(WALK) == 1.0, "Glass Cannon: x1.30 weapon damage, x0.75 maximum HP, walking untouched")
	check(near(glass.apply(HP, 100.0), GLASS_HP) and near(glass.apply(HP, 120.0), 90.0) and glass.conditions().is_empty(),
		"Glass Cannon applies once: 100 -> 75, 120 -> 90")
	var last := PassiveTraits.run_set([LAST])
	check(last.is_neutral() and last.factor(DAMAGE) == 1.0 and last.has_condition(&"low_health")
		and not last.has_condition(&"momentum"), "Last Stand: unconditionally neutral, one low-health condition")
	# Boundary: STRICTLY below 30 of 100.
	check(last.live_factor(DAMAGE, 30.0, 100.0, 0.0) == 1.0 and not last.low_health_active(30.0, 100.0),
		"Last Stand: exactly 30 % health is NOT below (x1.0)")
	check(near(last.live_factor(DAMAGE, 29.99, 100.0, 0.0), LAST_FACTOR) and last.low_health_active(29.99, 100.0),
		"Last Stand: 29.99 of 100 is below (x1.40)")
	check(near(last.live_factor(DAMAGE, 0.0, 100.0, 0.0), LAST_FACTOR) and last.live_factor(DAMAGE, 100.0, 100.0, 0.0) == 1.0,
		"Last Stand: 0 HP active, full HP inactive")
	check(last.live_factor(DAMAGE, 1.0, 0.0, 0.0) == 1.0 and last.live_factor(DAMAGE, NAN, 100.0, 0.0) == 1.0
		and last.live_factor(DAMAGE, 1.0, INF, 0.0) == 1.0, "Last Stand: an invalid maximum or HP never activates it")
	check(last.live_factor(WALK, 1.0, 100.0, 0.0) == 1.0 and last.live_factor(HP, 1.0, 100.0, 0.0) == 1.0,
		"Last Stand touches only weapon damage")
	# Glass Cannon + Last Stand: ADDED in either order (x1.70, never x1.82).
	var both := PassiveTraits.run_set([GLASS, LAST])
	var reverse := PassiveTraits.run_set([LAST, GLASS])
	check(near(both.live_factor(DAMAGE, LAST_THRESHOLD_GLASS, GLASS_HP, 0.0), GLASS_FACTOR)
		and near(both.live_factor(DAMAGE, LAST_THRESHOLD_GLASS - 0.01, GLASS_HP, 0.0), BOTH_FACTOR),
		"Glass Cannon + Last Stand on 75 HP: 22.5 -> x1.30, 22.49 -> x1.70")
	check(not near(both.live_factor(DAMAGE, 1.0, GLASS_HP, 0.0), COMPOUNDED_FACTOR, 1e-6), "never compounded (x1.82)")
	var same_order := true
	for hp: float in [75.0, 22.5, 22.49, 10.0, 0.0]:
		same_order = same_order and both.live_factor(DAMAGE, hp, GLASS_HP, 0.0) == reverse.live_factor(DAMAGE, hp, GLASS_HP, 0.0)
	check(same_order and both.factor(HP) == reverse.factor(HP) and reverse.ids() == [LAST, GLASS],
		"the same factors in either loadout order")
	var again := both.live_factor(DAMAGE, 1.0, GLASS_HP, 0.0)
	check(again == both.live_factor(DAMAGE, 1.0, GLASS_HP, 0.0) and near(both.factor(DAMAGE), GLASS_FACTOR),
		"asking again never compounds (no counters in the set)")
	# Momentum ramp (pure set).
	var all := PassiveTraits.run_set([GLASS, LAST, MOMENTUM])
	check(all.live_factor(WALK, 75.0, 75.0, 0.0) == 1.0 and near(all.live_factor(WALK, 75.0, 75.0, 1.5), 1.075)
		and all.live_factor(WALK, 75.0, 75.0, 3.0) == MOMENTUM_FACTOR and all.live_factor(WALK, 75.0, 75.0, 30.0) == MOMENTUM_FACTOR,
		"Momentum: x1.0 at 0 s, x1.075 at 1.5 s, exactly x1.15 at 3 s and after")
	check(near(all.live_factor(DAMAGE, 1.0, GLASS_HP, 3.0), BOTH_FACTOR) and near(all.factor(HP), 0.75)
		and near(all.ramp_seconds(), 3.0), "all three: each channel independent; ramp 3 s")
	# The runtime clock in exact whole physics ticks.
	var tps := ticks_per_second()
	var delta := 1.0 / float(tps)
	var ticks := ramp_ticks()
	var runtime := TraitRuntime.new(all)
	var factors := PackedFloat64Array()
	for index in range(ticks - 1):
		runtime.observe_motion(delta, true)
		factors.append(runtime.walk_factor(75.0, 75.0))
	var linear := true
	for index in range(factors.size()):
		linear = linear and near(factors[index] - 1.0, 0.15 * float(index + 1) / float(ticks), 1e-9)
		if index > 0:
			linear = linear and factors[index] > factors[index - 1]
	check(linear and factors.size() == ticks - 1, "Momentum: linear and strictly rising for %d ticks" % (ticks - 1))
	check(runtime.walk_factor(75.0, 75.0) < MOMENTUM_FACTOR and runtime.momentum_progress() < 1.0,
		"one tick before %d ticks (3 s): not yet the full bonus" % ticks)
	runtime.observe_motion(delta, true)
	check(runtime.walk_factor(75.0, 75.0) == MOMENTUM_FACTOR and runtime.momentum_progress() == 1.0
		and int(runtime.moving_steps) == ticks, "exactly on tick %d (3 s): exactly x1.15" % ticks)
	for index in range(tps * 4):
		runtime.observe_motion(delta, true)
	check(runtime.moving_seconds() == Contract.MOMENTUM_SECONDS and runtime.walk_factor(75.0, 75.0) == MOMENTUM_FACTOR,
		"the clock is capped at 3 s; the bonus never grows past +15 %")
	var resets := int(runtime.resets)
	runtime.observe_motion(delta, false)
	check(runtime.moving_seconds() == 0.0 and runtime.walk_factor(75.0, 75.0) == 1.0 and int(runtime.resets) == resets + 1,
		"one non-walking step resets the clock at once")
	runtime.observe_motion(delta, false)
	check(int(runtime.resets) == resets + 1, "a reset at 0 counts nothing (idempotent)")
	runtime.observe_motion(-1.0, true)
	runtime.observe_motion(NAN, true)
	check(runtime.moving_seconds() == 0.0, "an invalid delta never advances the clock")
	var plain := TraitRuntime.new(PassiveTraits.run_set([GLASS, WARDEN]))
	plain.observe_motion(delta, true)
	check(not plain.has_momentum() and int(plain.observed_steps) == 0 and plain.walk_factor(1.0, 1.0) == 1.0
		and near(plain.weapon_damage_factor(1.0, 1.0), GLASS_FACTOR), "without Momentum the clock never moves")
	var empty := TraitRuntime.new(null)
	check(empty.is_empty() and empty.walk_factor(1.0, 1.0) == 1.0 and empty.weapon_damage_factor(0.0, 1.0) == 1.0,
		"an empty runtime is exactly neutral")
	# The voluntary-walking predicate (dt = one tick, 8 m/s along +X).
	var step := 8.0 * delta
	var wanted := Vector3(8.0, 0.0, 0.0)
	check(TraitRuntime.is_voluntary_step(true, wanted, Vector3(step, 0.0, 0.0), delta), "open ground: real walking")
	check(not TraitRuntime.is_voluntary_step(true, wanted, Vector3.ZERO, delta), "pushing into a wall: not walking")
	check(TraitRuntime.is_voluntary_step(true, Vector3(8.0, 0.0, 8.0).normalized() * 8.0,
		Vector3(step * 0.5, 0.0, 0.0), delta), "sliding along a wall at 45 deg (half the step along the input): walking")
	check(TraitRuntime.is_voluntary_step(true, wanted, Vector3(step * 0.25, 0.0, 0.0), delta)
		and not TraitRuntime.is_voluntary_step(true, wanted, Vector3(step * 0.24, 0.0, 0.0), delta),
		"boundary: 25 % of the step counts, 24 % does not")
	check(not TraitRuntime.is_voluntary_step(true, wanted, Vector3(-step, 0.0, 0.0), delta),
		"knocked backwards against the input: not walking")
	check(not TraitRuntime.is_voluntary_step(true, wanted, Vector3(5.0, 0.0, 0.0), delta), "a 5 m jump inside a step: a teleport")
	check(not TraitRuntime.is_voluntary_step(false, wanted, Vector3(step, 0.0, 0.0), delta), "a dash step is never walking")
	check(not TraitRuntime.is_voluntary_step(true, Vector3(0.01, 0.0, 0.0), Vector3(0.0002, 0.0, 0.0), delta)
		and not TraitRuntime.is_voluntary_step(true, wanted, Vector3(step, 0.0, 0.0), 0.0), "no input or no time: not walking")
	check(TraitRuntime.is_voluntary_step(true, wanted, Vector3(step, -0.4, 0.0), delta), "vertical motion is ignored (horizontal only)")
	# Malformed conditions: dropped by the set, reported by validate().
	var origin := PassiveCatalog.achievement_origin(FIRST_STEPS)
	var bad_conditions: Array = [
		{"kind": &"low_health", "channel": DAMAGE, "value": 0.4},
		{"kind": &"low_health", "channel": DAMAGE, "value": 0.4, "below_health": 1.0},
		{"kind": &"low_health", "channel": DAMAGE, "value": 0.4, "below_health": 0.0},
		{"kind": &"momentum", "channel": WALK, "value": 0.15, "ramp_seconds": 0.0},
		{"kind": &"momentum", "channel": WALK, "value": 0.15, "ramp_seconds": 31.0},
		{"kind": &"frenzy", "channel": WALK, "value": 0.15, "ramp_seconds": 3.0},
		# CHANGED CONTRACT (fortune traits): the unknown channel is `mana`
		# (`luck` ships now as a point channel).
		{"kind": &"momentum", "channel": &"mana", "value": 0.15, "ramp_seconds": 3.0},
		{"kind": &"momentum", "channel": WALK, "value": 0.0, "ramp_seconds": 3.0},
		{"kind": &"momentum", "channel": WALK, "value": NAN, "ramp_seconds": 3.0},
		[0.15]]
	var dropped := true
	var reported := true
	for condition: Variant in bad_conditions:
		dropped = dropped and TraitSet.sanitize_condition(condition).is_empty()
		var row := {"id": &"risk_probe", "origin": origin, "name": "Probe", "description": "A probe.", "icon": &"node",
			"category": &"utility", "condition": condition}
		var problems := PassiveTraits.validate([row])
		reported = reported and problems.size() == 1 and problems[0].contains("malformed condition")
		dropped = dropped and PassiveTraits.build_set([row], [&"risk_probe"]).conditions().is_empty()
	check(dropped, "every malformed condition is dropped by the set (10 cases)")
	check(reported, "every malformed condition is reported by validate() (10 cases)")
	check(near(float(TraitSet.sanitize_condition({"kind": &"momentum", "channel": WALK, "value": 2.0, "ramp_seconds": 3.0})["value"]), 1.0)
		and TraitSet.sanitize_condition({"kind": "low_health", "channel": "weapon_damage", "value": 0.4, "below_health": 0.3}).size() == 4,
		"values clamp like modifiers; String keys are accepted")
	var automatic := PassiveCatalog.entry(WARDEN)
	automatic["condition"] = {"kind": &"momentum", "channel": WALK, "value": 0.15, "ramp_seconds": 3.0}
	var auto_problems := PassiveTraits.validate([automatic])
	check(auto_problems.size() == 1 and auto_problems[0].contains("no trait condition")
		and PassiveTraits.build_set([automatic], [WARDEN]).conditions().is_empty(), "an automatic entry never carries a condition")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	var profile := ProfileData.create(ProfileOwner.local_owner())
	check(not PassiveRules.is_owned(profile, GLASS) and not PassiveRules.is_owned(profile, LAST)
		and not PassiveRules.is_owned(profile, MOMENTUM), "a fresh profile owns no trait")
	check(profile.grant_achievement(FIRST_STEPS) and PassiveRules.is_owned(profile, MOMENTUM)
		and not PassiveRules.is_owned(profile, GLASS) and not PassiveRules.is_owned(profile, LAST),
		"First Steps owns exactly Momentum")
	profile.grant_achievement(DUNE_SURVIVOR)
	profile.grant_achievement(LONG_NIGHT)
	check(PassiveRules.is_owned(profile, GLASS) and PassiveRules.is_owned(profile, LAST), "Dune Survivor / Long Night own their traits")
	check(PassiveRules.owned_passives(profile) == [GLASS, LAST, MOMENTUM], "exactly the three traits, catalog order")
	# Retroactive: an earlier save that already earned them.
	profile.revision = 1
	var decoded: Variant = ProfileCodec.decode(ProfileCodec.encode(profile), ProfileOwner.local_owner())
	var loaded: ProfileData = decoded.profile if int(decoded.status) == ProfileCodec.Status.OK else null
	check(loaded != null and PassiveRules.owned_passives(loaded) == [GLASS, LAST, MOMENTUM],
		"a stored save with the achievements owns all three at once (retroactive, no entitlement record)")
	profile.economy.credit_units(REAPER, 20 * 1800)
	check(bool(SharedRules.purchase(profile, REAPER, &"shared.cure_capacity").ok) and bool(SharedRules.respec(profile).ok)
		and PassiveRules.owned_passives(profile) == [GLASS, LAST, MOMENTUM], "a real shared purchase + respec removes nothing (permanent)")
	# The genuine route for First Steps: a real eligible run reaches its result.
	check(await fresh_profile([]), "a fresh service profile")
	var run: Object = gp.begin_run(RUN_FACTS.duplicate())
	if require(run != null, "a real run record opens"):
		run.call("finish", {"victory": false, "elapsed": 30.0, "kills": 0, "bosses_defeated": 0})
		await frames(2)
	check(bool(gp.is_achievement_earned(FIRST_STEPS)) and PassiveRules.is_owned(gp.get_profile(), MOMENTUM),
		"a real finished run earns First Steps: Momentum owned at once")
	var auto_equipped := false
	for character_id in CHARACTER_IDS:
		auto_equipped = auto_equipped or not (gp.get_run_passives(character_id) as Array).is_empty()
	check(not auto_equipped, "earning it equips nothing for any character")
	# Every character may equip each trait (one slot each).
	check(await fresh_profile([DUNE_SURVIVOR, LONG_NIGHT, FIRST_STEPS]), "all three earned")
	for trait_id: StringName in [GLASS, LAST, MOMENTUM]:
		var every := true
		for character_id in CHARACTER_IDS:
			every = every and bool(gp.equip_passive(character_id, 0, trait_id).ok) and gp.get_run_passives(character_id) == [trait_id]
		check(every, "%s: every character equips it in the free slot" % trait_id)
	var refused: Dictionary = gp.equip_passive(GUN, 1, LAST)
	check(not bool(refused.ok) and gp.get_run_passives(GUN) == [MOMENTUM], "a locked second slot refuses (slots unchanged)")
	# The frozen run build and the stat preview.
	check(bool(gp.equip_passive(GUN, 0, GLASS).ok), "Glass Cannon equipped for the Gunslinger")
	var build: RefCounted = gp.capture_run_build(GUN)
	var frozen_traits: RefCounted = build.call("traits")
	check(frozen_traits.call("ids") == [GLASS] and near(float(build.call("run_max_hp")), GLASS_HP)
		and near(float(build.call("max_hp")), GUN_BASE_HP), "the frozen build: Glass Cannon, run max 75 (tree value 100)")
	var view: Dictionary = gp.get_character_stat_view(GUN)
	check(near(float(view.get("max_hp", 0.0)), GLASS_HP) and near(float(view.get("max_hp_tree", 0.0)), GUN_BASE_HP)
		and near(float(view.get("base_max_hp", 0.0)), GUN_BASE_HP), "the stat preview shows the next run's 75 HP (base 100)")
	var reaper_view: Dictionary = gp.get_character_stat_view(REAPER)
	check(near(float(reaper_view.get("max_hp", 0.0)), float(reaper_view.get("max_hp_tree", -1.0))),
		"another character without the trait: preview unchanged")
	check(bool(gp.equip_passive(GUN, 0, MOMENTUM).ok) and frozen_traits.call("ids") == [GLASS]
		and near(float(build.call("run_max_hp")), GLASS_HP) and build.call("equipped_passives") == [GLASS],
		"a later loadout change never reaches the frozen build (no live profile read)")
	check(near(float(gp.get_character_stat_view(GUN).get("max_hp", 0.0)), GUN_BASE_HP),
		"the preview follows the new loadout: Momentum keeps 100 HP")


# ---------------------------------------------------------------- neutral --

func _test_neutral() -> void:
	# All three OWNED, none equipped: the run is exactly the plain run.
	check(await fresh_profile([DUNE_SURVIVOR, LONG_NIGHT, FIRST_STEPS]), "all three owned, none equipped")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the plain Gunslinger arena composed"):
		return
	var player: Node = arena.get("player")
	var runtime := runtime_of(arena)
	check(runtime != null and bool(runtime.call("is_empty")) and float(player.call("get_trait_walk_factor")) == 1.0
		and float(player.call("get_trait_weapon_damage_factor")) == 1.0, "no equipped trait: an empty runtime, factors exactly 1.0")
	check(float(state_of(arena).get("max_hp")) == GUN_BASE_HP and float(state_of(arena).get("hp")) == GUN_BASE_HP
		and float(player.call("get_walk_speed")) == GUN_BASE_WALK, "exactly 100 HP and 8 m/s")
	check((player.call("trait_hud_lines") as Array).is_empty() and (arena.passives as Node).call("hud_state") == {},
		"no trait HUD line, no passive entry")
	var stats: Object = (player.get("upgrades") as Object).call("get_stats")
	plain_damage = float(stats.get("damage"))
	plain_reference = float(stats.call("reference_volley"))
	check(float(stats.get("trait_damage_factor")) == 1.0 and float(stats.call("shown_damage")) == plain_damage,
		"the card preview shows the plain damage")
	var shot := await strike(arena, 3.0)
	if require(not shot.is_empty() and shot.payload != null, "a real plain shot was captured"):
		plain_shot_loss = float(shot.loss)
		check(float(shot.payload.get("trait_damage_mult")) == 1.0 and near(plain_shot_loss, expected_direct(shot.payload, shot.critical), 1e-6)
			and plain_shot_loss > 0.0, "the plain shot: factor 1.0, the payload's exact damage")
	var axis := clear_axis(arena, 4.0)
	await walk_ticks(arena, 1, axis)
	await physics(30)
	release_inputs()
	check(int(runtime.get("observed_steps")) == 0 and float(player.call("get_trait_walk_factor")) == 1.0,
		"walking with no trait: no momentum clock at all")
	state_of(arena).set("immunity_remaining", 0.0)
	var before := float(state_of(arena).get("hp"))
	state_of(arena).call("apply_player_hit", 10.0, false)
	plain_hit_loss = before - float(state_of(arena).get("hp"))
	state_of(arena).set("immunity_remaining", 1.0e6)
	check(plain_hit_loss > 0.0, "a plain enemy hit costs health")
	# The plain Desert Reaper swing (melee reference).
	var reaper: Node = await new_arena(1)
	if require(reaper != null, "the plain Reaper arena composed"):
		var swing := await strike(reaper, 1.4)
		if require(not swing.is_empty() and swing.payload != null, "a real plain swing was captured"):
			plain_swing_loss = float(swing.loss)
			await physics(ticks_per_second())
			plain_bleed = float((swing.enemy as Node).get("bleed_damage_taken"))
			check(float(swing.payload.get("trait_damage_mult")) == 1.0 and plain_swing_loss > 0.0
				and near(plain_swing_loss, expected_direct(swing.payload, swing.critical), 1e-6), "the plain swing: factor 1.0")


# ----------------------------------------------------------------- damage --

func _test_damage() -> void:
	check(await fresh_profile([DUNE_SURVIVOR], {GUN: [GLASS], REAPER: [GLASS]}), "Glass Cannon equipped (Gunslinger, Reaper)")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Glass Cannon Gunslinger arena composed"):
		return
	var player: Node = arena.get("player")
	var state := state_of(arena)
	check(near(float(state.get("max_hp")), GLASS_HP) and near(float(state.get("hp")), GLASS_HP),
		"-25 % maximum HP: the run starts full at 75")
	check(near(float(player.call("get_trait_weapon_damage_factor")), GLASS_FACTOR) and float(player.call("get_trait_walk_factor")) == 1.0
		and float(player.call("get_walk_speed")) == GUN_BASE_WALK, "x1.30 weapon damage; walking untouched")
	var upgrades: Object = player.get("upgrades")
	var stats: Object = upgrades.call("get_stats")
	check(float(stats.get("damage")) == plain_damage and float(stats.call("reference_volley")) == plain_reference,
		"stats.damage and the reference volley (skills, Ultimates) stay the plain values")
	check(near(float(stats.call("shown_damage")), plain_damage * GLASS_FACTOR, 1e-6)
		and near(float(stats.call("get_field_value", "damage")), plain_damage * GLASS_FACTOR, 1e-6),
		"the shown per-hit damage includes x1.30 exactly once")
	var presentation: Script = load(PRESENTATION_SCRIPT)
	var heavy: Object = upgrades.call("get_definition", &"heavy_rounds")
	if heavy != null:
		var after: Object = upgrades.call("stats_after", &"heavy_rounds")
		var described: Dictionary = presentation.call("describe", upgrades, &"heavy_rounds")
		var damage_row := {}
		for row: Dictionary in described.get("rows", []):
			if StringName(row.get("key", &"")) == &"damage":
				damage_row = row
		check(near(float(damage_row.get("before", 0.0)), plain_damage * GLASS_FACTOR, 1e-6)
			and near(float(damage_row.get("after", 0.0)), float(after.get("damage")) * GLASS_FACTOR, 1e-6),
			"the level-up card's per-hit row shows the real direct numbers (x1.30)")
	else:
		check(near(float((upgrades.call("stats_after", &"dune_mastery") as Object).call("shown_damage")),
			float((upgrades.call("stats_after", &"dune_mastery") as Object).get("damage")) * GLASS_FACTOR, 1e-6),
			"a preview build carries the shown factor")
	var shot := await strike(arena, 3.0)
	if require(not shot.is_empty() and shot.payload != null, "a real Glass Cannon shot was captured"):
		check(near(float(shot.payload.get("trait_damage_mult")), GLASS_FACTOR) and float(shot.payload.get("damage")) == plain_damage
			and float(shot.payload.get("reference_damage")) == plain_reference,
			"the payload freezes x1.30; its damage and reference budget are the plain values")
		check(near(float(shot.loss), expected_direct(shot.payload, shot.critical), 1e-6)
			and (shot.critical or near(float(shot.loss), plain_shot_loss * GLASS_FACTOR, 1e-6)),
			"the REAL direct PROJECTILE hit deals exactly x1.30 of the plain shot")
	state.set("immunity_remaining", 0.0)
	var before := float(state.get("hp"))
	state.call("apply_player_hit", 10.0, false)
	check(near(before - float(state.get("hp")), plain_hit_loss), "an enemy hit on the player costs the same (enemy damage untouched)")
	state.set("immunity_remaining", 1.0e6)
	# Payload neutrality (the only consumer is the direct hit).
	var payload: RefCounted = (load(PAYLOAD_SCRIPT) as Script).new()
	payload.set("damage", 200.0)
	check(float(payload.call("direct_hit_damage", 200.0)) == 200.0 and float(payload.call("hit_damage", null, false)) == 200.0,
		"a payload built elsewhere is neutral (Ultimate / test payloads)")
	payload.set("trait_damage_mult", GLASS_FACTOR)
	check(float(payload.call("hit_damage", null, false)) == 200.0 and near(float(payload.call("direct_hit_damage", 200.0)), 260.0)
		and float(payload.call("make_follow_up", 1.0).get("trait_damage_mult")) == GLASS_FACTOR,
		"hit_damage (bleed basis) never includes it; the direct hit once; a follow-up copies it")
	# The Desert Reaper: a REAL direct MELEE swing; bleed stays the plain amount.
	var reaper: Node = await new_arena(1)
	if require(reaper != null, "the Glass Cannon Reaper arena composed"):
		var swing := await strike(reaper, 1.4)
		if require(not swing.is_empty() and swing.payload != null, "a real Glass Cannon swing was captured"):
			check(near(float(swing.payload.get("trait_damage_mult")), GLASS_FACTOR)
				and near(float(swing.loss), expected_direct(swing.payload, swing.critical), 1e-6)
				and (swing.critical or near(float(swing.loss), plain_swing_loss * GLASS_FACTOR, 1e-6)),
				"the REAL direct MELEE hit deals exactly x1.30 of the plain swing")
			await physics(ticks_per_second())
			check(near(float((swing.enemy as Node).get("bleed_damage_taken")), plain_bleed, 1e-6),
				"its bleed over the same second equals the plain run's (bleed never scaled)")


# ----------------------------------------------------------------- health --

func _test_health() -> void:
	# Last Stand alone: 30 of 100.
	check(await fresh_profile([LONG_NIGHT], {GUN: [LAST]}), "Last Stand equipped alone")
	var alone: Node = await new_arena(0)
	if not require(alone != null, "the Last Stand arena composed"):
		return
	var player: Node = alone.get("player")
	var state := state_of(alone)
	check(float(state.get("max_hp")) == GUN_BASE_HP and float(player.call("get_trait_weapon_damage_factor")) == 1.0,
		"full health: 100 HP, no bonus")
	state.set("hp", LAST_THRESHOLD_ALONE)
	check(float(player.call("get_trait_weapon_damage_factor")) == 1.0, "exactly 30 of 100: still inactive")
	state.set("hp", LAST_THRESHOLD_ALONE - 0.01)
	check(near(float(player.call("get_trait_weapon_damage_factor")), LAST_FACTOR), "29.99 of 100: x1.40")
	state.set("hp", GUN_BASE_HP)
	# With Glass Cannon: 22.5 of 75, the bonuses ADDED.
	check(await fresh_profile([LONG_NIGHT, DUNE_SURVIVOR], {GUN: [GLASS, LAST]}, 2), "Glass Cannon + Last Stand in two slots")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the risk arena composed"):
		return
	player = arena.get("player")
	state = state_of(arena)
	check(near(float(state.get("max_hp")), GLASS_HP), "75 HP (Glass Cannon)")
	state.set("hp", LAST_THRESHOLD_GLASS)
	arena.call("refresh_hud")
	var hud_text := String((arena.hud.character_label as Label).text)
	check(near(float(player.call("get_trait_weapon_damage_factor")), GLASS_FACTOR) and hud_text.contains("Last Stand (inactive)")
		and hud_text.contains("Glass Cannon"), "exactly 22.5 of 75: Glass Cannon only; HUD: Last Stand (inactive)")
	state.set("hp", LAST_THRESHOLD_GLASS - 0.01)
	arena.call("refresh_hud")
	hud_text = String((arena.hud.character_label as Label).text)
	check(near(float(player.call("get_trait_weapon_damage_factor")), BOTH_FACTOR) and hud_text.contains("Last Stand (active)"),
		"22.49 of 75: x1.70 (added); HUD: Last Stand (active)")
	gl.set_locale_now("de")
	arena.call("refresh_hud")
	check(String((arena.hud.character_label as Label).text).contains("Letztes Gefecht (aktiv)")
		and String((arena.hud.character_label as Label).text).contains("Glaskanone"), "DE HUD: Letztes Gefecht (aktiv)")
	gl.set_locale_now("en")
	var low_shot := await strike(arena, 3.0)
	var low_payload: RefCounted = low_shot.get("payload")
	if require(low_payload != null, "a real low-health shot was captured"):
		check(near(float(low_payload.get("trait_damage_mult")), BOTH_FACTOR)
			and near(float(low_shot.loss), expected_direct(low_payload, low_shot.critical), 1e-6)
			and (low_shot.critical or near(float(low_shot.loss), plain_shot_loss * BOTH_FACTOR, 1e-6)),
			"the REAL shot below the threshold deals exactly x1.70 of the plain shot")
	# Healing above the threshold ends it on the very next use.
	var gained := float(state.call("heal_hp", 0.02))
	check(gained > 0.0 and float(state.get("hp")) >= LAST_THRESHOLD_GLASS
		and near(float(player.call("get_trait_weapon_damage_factor")), GLASS_FACTOR), "a real heal to 22.51: back to x1.30 at once")
	var healed_shot := await strike(arena, 3.0)
	if require(healed_shot.get("payload") != null, "a real healed shot was captured"):
		check(near(float((healed_shot.payload as RefCounted).get("trait_damage_mult")), GLASS_FACTOR)
			and (healed_shot.critical or near(float(healed_shot.loss), plain_shot_loss * GLASS_FACTOR, 1e-6)),
			"the next real shot carries x1.30 only")
	if low_payload != null:
		check(near(float(low_payload.get("trait_damage_mult")), BOTH_FACTOR), "an earlier payload keeps its frozen snapshot")
	state.set("hp", 0.5)
	check(near(float(player.call("get_trait_weapon_damage_factor")), BOTH_FACTOR) and float(player.call("get_trait_walk_factor")) == 1.0,
		"near death: x1.70, walking untouched")
	state.set("hp", GLASS_HP)
	check(near(float(player.call("get_trait_weapon_damage_factor")), GLASS_FACTOR), "full again: x1.30 (no drift after toggling)")


# --------------------------------------------------------------- momentum --

func _test_momentum() -> void:
	check(await fresh_profile([FIRST_STEPS], {GUN: [MOMENTUM], REAPER: [MOMENTUM]}), "Momentum equipped (Gunslinger, Reaper)")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the Momentum arena composed"):
		return
	var player: Node3D = arena.get("player")
	var runtime := runtime_of(arena)
	check(runtime != null and bool(runtime.call("has_momentum")) and float(player.call("get_walk_speed")) == GUN_BASE_WALK
		and near(float(state_of(arena).get("max_hp")), GUN_BASE_HP), "at rest: 8 m/s, 100 HP")
	var ticks := ramp_ticks()
	var axis := clear_axis(arena, 4.0)
	await walk_ticks(arena, ticks - 1, axis)
	check(int(runtime.get("moving_steps")) == ticks - 1 and float(player.call("get_trait_walk_factor")) < MOMENTUM_FACTOR
		and float(player.call("get_trait_walk_factor")) > 1.14, "%d real walking ticks: just below x1.15" % (ticks - 1))
	await physics_frame
	check(int(runtime.get("moving_steps")) == ticks and float(player.call("get_trait_walk_factor")) == MOMENTUM_FACTOR,
		"tick %d (3 s of real walking): exactly x1.15" % ticks)
	await physics_frame
	var velocity: Vector3 = player.get("velocity")
	check(near(Vector2(velocity.x, velocity.z).length(), GUN_BASE_WALK * MOMENTUM_FACTOR, 0.02)
		and near(float(player.call("get_walk_speed")), GUN_BASE_WALK * MOMENTUM_FACTOR, 1e-9),
		"the real walking velocity is 8 x 1.15 = 9.2 m/s (exactly once: no double application)")
	arena.call("refresh_hud")
	check(String((arena.hud.character_label as Label).text).contains("Momentum: +15% walking speed"), "HUD: Momentum: +15% walking speed")
	await walk_ticks(arena, ticks_per_second(), axis)
	check(float(runtime.call("moving_seconds")) == Contract.MOMENTUM_SECONDS and float(player.call("get_trait_walk_factor")) == MOMENTUM_FACTOR,
		"walking on (turning included): capped at +15 %")
	release_inputs()
	var resets := int(runtime.get("resets"))
	await physics(2)
	check(float(runtime.call("moving_seconds")) == 0.0 and int(runtime.get("resets")) == resets + 1
		and float(player.call("get_walk_speed")) == GUN_BASE_WALK, "stopping resets it at once (8 m/s again)")
	arena.call("refresh_hud")
	check(String((arena.hud.character_label as Label).text).contains("Momentum: +0% walking speed"), "HUD: Momentum: +0% walking speed")
	# A wall push never builds it.
	var radius := float(player.call("get_body_radius"))
	var wall_axis := clear_axis(arena, 3.0, false)
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.5, 4.0, 6.0) if absf(wall_axis.x) > 0.5 else Vector3(6.0, 4.0, 0.5)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = player.global_position + wall_axis * (radius + 0.03 + 0.25) + Vector3.UP * 1.5
	await physics(3)
	var pushing_max := 0.0
	press_direction(wall_axis)
	for index in range(ticks_per_second()):
		await physics_frame
		pushing_max = maxf(pushing_max, float(runtime.call("moving_seconds")))
	release_inputs()
	check(pushing_max <= 1.0 / float(ticks_per_second()) + 1e-9 and float(runtime.call("moving_seconds")) == 0.0
		and float(player.call("get_trait_walk_factor")) == 1.0, "a 1 s push into a wall never builds it")
	wall.queue_free()
	await physics(2)
	# Idle teleports never build it.
	var steps_before := int(runtime.get("moving_steps"))
	var teleport_axis := clear_axis(arena, 7.0, false)
	for index in range(30):
		player.global_position += teleport_axis * 0.2
		await physics_frame
	check(int(runtime.get("moving_steps")) == steps_before and float(runtime.call("moving_seconds")) == 0.0,
		"30 idle teleports (debug placement) never build it")
	# A Sand Step dash resets it; dash steps never count.
	var reaper: Node = await new_arena(1)
	if not require(reaper != null, "the Momentum Reaper arena composed"):
		return
	var reaper_player: Node3D = reaper.get("player")
	var reaper_runtime := runtime_of(reaper)
	var dash_axis := clear_axis(reaper, 6.0)
	await walk_ticks(reaper, ticks_per_second(), dash_axis)
	check(float(reaper_runtime.call("moving_seconds")) > 0.9, "the Reaper built about 1 s of momentum")
	var dash_resets := int(reaper_runtime.get("resets"))
	var dashed := bool(reaper_player.call("request_dash", -dash_axis))
	await physics(2)
	if require(dashed, "a real Sand Step dash starts"):
		check(int(reaper_runtime.get("resets")) == dash_resets + 1 and float(reaper_runtime.call("moving_seconds")) <= 1.0 / float(ticks_per_second()) + 1e-9,
			"the dash reset the clock")
		var during := int(reaper_runtime.get("moving_steps"))
		var dash_frames := 0
		while bool(reaper_player.call("is_dashing")) and dash_frames < 60:
			await physics_frame
			dash_frames += 1
		check(int(reaper_runtime.get("moving_steps")) - during <= 1 and dash_frames > 0, "no dash step counted as walking")
	release_inputs()


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	check(await fresh_profile([DUNE_SURVIVOR, LONG_NIGHT, FIRST_STEPS], {GUN: [GLASS, LAST, MOMENTUM]}, 3),
		"all three traits in the Gunslinger's three slots")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var player: Node3D = arena.get("player")
	var runtime := runtime_of(arena)
	var controller: Node = arena.passives
	var hud: Dictionary = controller.call("hud_state")
	var entries: Array = hud.get("passives", [])
	var no_rank := entries.size() == 3
	for entry: Dictionary in entries:
		no_rank = no_rank and not entry.has("rank") and StringName(entry.get("kind", &"")) == &"trait"
	check(no_rank and String(hud.get("line", "")) == "Passives: Glass Cannon, Last Stand, Momentum",
		"the real HUD entry lists the three traits by name, no rank, no numeral")
	check(controller.get_child_count() == 0 and (controller.call("owned_visuals") as Array).is_empty(),
		"no effect, view or orbit visual for a trait")
	check(near(float(state_of(arena).get("max_hp")), GLASS_HP) and near(float(player.call("get_trait_weapon_damage_factor")), GLASS_FACTOR),
		"75 HP, x1.30")
	var upgrades: Object = player.get("upgrades")
	check(int(upgrades.call("get_selected_count")) == 0 and (upgrades.get("equipped_passives") as Array).is_empty(),
		"no card bound, no build slot taken")
	var axis := clear_axis(arena, 4.0)
	await walk_ticks(arena, 30, axis)
	# Pause freezes the clock (held input or not).
	arena.call("toggle_pause")
	var paused_seconds := float(runtime.call("moving_seconds"))
	var paused_observed := int(runtime.get("observed_steps"))
	await physics(ticks_per_second())
	check(float(runtime.call("moving_seconds")) == paused_seconds and int(runtime.get("observed_steps")) == paused_observed
		and paused_seconds > 0.0, "pause freezes the momentum clock")
	arena.call("toggle_pause")
	release_inputs()
	await physics(2)
	# A level-up choice freezes it too.
	await walk_ticks(arena, 30, axis)
	state_of(arena).call("add_xp", int(state_of(arena).call("xp_to_next_level")))
	arena.call("check_level_up")
	await frames(4)
	if require(int(arena.get("flow_state")) == FLOW_UPGRADE, "a real level-up choice is open"):
		var choice_observed := int(runtime.get("observed_steps"))
		var choice_seconds := float(runtime.call("moving_seconds"))
		await physics(ticks_per_second())
		check(int(runtime.get("observed_steps")) == choice_observed and float(runtime.call("moving_seconds")) == choice_seconds,
			"a level-up choice freezes the clock")
		var offer: Array = arena.level_ups.current_offer
		check(not offer.has(GLASS) and not offer.has(LAST) and not offer.has(MOMENTUM), "a trait is never offered")
		if not offer.is_empty():
			arena.level_ups.choose(offer[0])
		await frames(4)
	release_inputs()
	check(int(arena.get("flow_state")) == FLOW_PLAYING, "the run resumes")
	# Travel resets the clock (the walking input stays HELD, so only the travel
	# entry can have reset it).
	await walk_ticks(arena, 30, axis)
	check(float(runtime.call("moving_seconds")) > 0.0, "momentum before travel")
	arena.travel.debug_enabled = true
	var travel_resets := int(runtime.get("resets"))
	if require(bool(arena.travel.debug_travel_now(true)), "travel starts"):
		var travel_frames := 0
		var cleared := true
		for index in range(240):
			if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
				travel_frames += 1
				cleared = cleared and float(runtime.call("moving_seconds")) == 0.0
			elif travel_frames > 0 and arena.flow.is_playing():
				break
			await process_frame
		check(travel_frames > 0 and cleared and int(runtime.get("resets")) >= travel_resets + 1,
			"AREA_TRAVEL resets the momentum clock while the input is held")
		check(runtime_of(arena) == runtime and near(float(state_of(arena).get("max_hp")), GLASS_HP),
			"the same runtime and 75 HP in the new area")
	release_inputs()
	# Restart: a fresh runtime, no stacking.
	walk_home = Vector3.INF
	await walk_ticks(arena, 20, clear_axis(arena, 4.0))
	release_inputs()
	arena.call("toggle_pause")
	arena.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	if not require(fresh != arena and fresh.get("run_state") != null, "Restart built a new Arena"):
		return
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	var fresh_runtime := runtime_of(fresh)
	check(fresh_runtime != null and fresh_runtime != runtime and float(fresh_runtime.call("moving_seconds")) == 0.0
		and int(fresh_runtime.get("moving_steps")) == 0, "Restart: a fresh runtime, the clock at 0, nothing carried over")
	check(near(float(state_of(fresh).get("max_hp")), GLASS_HP) and near(float((fresh.get("player") as Node).call("get_trait_weapon_damage_factor")), GLASS_FACTOR),
		"Restart: 75 HP and x1.30 again (never 56.25 / x1.69)")
	# RESULT freezes the clock for good.
	walk_home = Vector3.INF
	await walk_ticks(fresh, 20, clear_axis(fresh, 4.0))
	fresh.call("finish_run", false, &"hit")
	await frames(6)
	var result_observed := int(fresh_runtime.get("observed_steps"))
	press_direction(Vector3.RIGHT)
	await physics(ticks_per_second())
	release_inputs()
	check(int(fresh.get("flow_state")) == FLOW_RESULT and int(fresh_runtime.get("observed_steps")) == result_observed,
		"RESULT freezes the clock (no observation afterwards)")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(current_scene != fresh, "Title frees the run")
