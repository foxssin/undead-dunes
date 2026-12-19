extends SceneTree

# ---------------------------------------------------------------------------
# THUNDER TOTEM (docs/PASSIVES.md "Thunder Totem", docs/ARCHITECTURE.md
# "Passives" / "Shared progression"): the shared-node passive thunder_totem on
# REAL profile structures, the REAL GameProgress service, the REAL
# UpgradeState card and the REAL PassiveController / ThunderTotemEffect /
# ThunderTotemView on a bare physics stage. Headless; import the project first.
#
#   rules        exact numbers and pure helpers (targets 2 / 3, waves 10 / 8 s,
#                totems 1 / 2, 6 pulses at ages 0..5 s, reach 6 / 3 m, 45
#                damage, tip height = the drawn rod tip, probe order)
#   catalog      PassiveCatalog entry (shared origin, Offensive, icon, card),
#                SharedProgressionCatalog node (8 SP, one rank, no
#                prerequisite, Equipment, passive node), upgrade card, icon
#                art, SoundBank cue, EN/DE/PL messages
#   progression  shared purchase by the VIEWING character (others pay
#                nothing), owned for all, NO run effect from buying alone,
#                refusals byte-identical (points, stale quote), equip any slot
#                / any character, no duplicates, max three slots, the
#                character respec keeps it, the shared respec refunds the
#                original payer and unequips it EVERYWHERE, repeatable
#                purchase by another payer, frozen run build
#   cards        one level-up card, equipped only, 3 cumulative ranks, the
#                first rank is one of the five families, build-full refusal,
#                level-up rows from the rules, base text
#   model        the real controller on a stage: first wave at the first
#                step, pulses exactly at ages 0..5 s, 6 pulses, retire at 6 s,
#                waves every 10 / 8 active seconds, chains (2 / 3 distinct
#                targets, nearest first, jumps <= 3 m, no repeats), WORLD line
#                per segment, level / visibility / range limits, kills,
#                PASSIVE attribution, shielded targets, arcs exactly on the
#                chain points, crackle once per striking step, rank III two
#                spaced totems, placement probes (crowded / blocked / no
#                floor and retry), bounded queries / rays / pools; the bolt
#                art (typed 2 x 5 / 2 x 3 textures) and every drawn bolt /
#                fork piece spanning exactly its segment; EXACT step timing
#                at 20 / 30 / 60 / 120 Hz (pulses at ages 0..5 s, retirement
#                at 6 s, waves 10 s then 8 s at rank II, drift-free ages)
#   lifecycle    pause freezes everything (no catch-up, no presentation), a
#                dry pulse is consumed (no deferred burst), travel drops
#                totems / arcs and keeps rank + countdown (the next wave lands
#                exactly when it runs out), RESULT closes (also from inside a
#                chain: nothing struck or drawn afterwards; a closed effect
#                ignores direct steps)
#   shared_ui    the REAL Character Select -> Skill Tree -> Shared page: the
#                Thunder Totem node is its own focusable node (keyboard Down
#                from Passive Slots), kind "Shared passive", price, base form
#                and icon in the detail; controller A opens / B closes the ONE
#                purchase dialog (passive text, one-time unlock), the dialog
#                arms only after its real delay (asserted), D-pad Right
#                focuses the purchase button and A buys with the shown
#                character's points (one request), "Owned"; the
#                Shared Respec confirmation names the unequip, refunds the
#                payer, clears every loadout, and the node is available again
#
# Summary: "THUNDER TOTEM checks=N failures=M sections=K/7"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/thunder_totem.gd
# (--max-fps 60: the purchase dialog arms on Time.get_ticks_msec, so frames
# must take real time for its delay to elapse between genuine input events.)
#
# The PassiveController, the effect and the effect-text / icon scripts are
# loaded at RUNTIME after startup (never preloaded): they name autoload-backed
# helpers (LocText, SoundBank, UpgradePresentation).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/thunder_totem_rules.gd")
const View := preload("res://scripts/passives/thunder_totem_view.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Target := preload("res://tests/fixtures/thunder_totem_target.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const CONTROLLER_SCRIPT := "res://scripts/passives/passive_controller.gd"
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const SOUND_BANK_SCRIPT := "res://scripts/audio/sound_bank.gd"
const PRESENTATION_SCRIPT := "res://scripts/upgrades/upgrade_presentation.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"rules": 22, "catalog": 24, "progression": 34, "cards": 16, "model": 48, "lifecycle": 20,
	"shared_ui": 18}
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const TOTEM := &"thunder_totem"
const NODE := &"shared.thunder_totem"
const SLOTS := &"shared.passive_slots"
const POINT_UNITS := 1800
const STEP := 0.05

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
var local: ProfileOwner
# Model stage.
var stage: Node3D
var hero: Node3D
var flow: RunFlow
var controller: Node
var floor_body: StaticBody3D
var sfx_log: Array[StringName] = []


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
	local = ProfileOwner.local_owner()
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("progression")
	_test_progression()
	end_section()
	begin_section("cards")
	_test_cards()
	end_section()
	begin_section("model")
	await _test_model()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("shared_ui")
	await _test_shared_ui()
	end_section()
	change_scene_to_file(TITLE)
	await frames(6)
	session.selected_character = saved_character
	Input.use_accumulated_input = true
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await physics_frame
	print("THUNDER TOTEM checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _rich(points: Dictionary) -> ProfileData:
	var profile := ProfileData.create(local)
	for key: Variant in points:
		profile.economy.credit_units(StringName(key), int(points[key]) * POINT_UNITS)
	return profile


func _state(character_index: int) -> UpgradeState:
	return UpgradeState.new(CHARACTERS.get_definition(character_index))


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


func _sfx(id: StringName, _pitch: float = 1.0) -> void:
	sfx_log.append(id)


func _setup(rank: int = 0, with_floor: bool = true) -> void:
	# A bare stage: a floor (WORLD), a hero with a REAL UpgradeState holding
	# the bound Thunder Totem card at `rank`, and the REAL PassiveController.
	stage = Node3D.new()
	stage.name = "ThunderTotemStage"
	root.add_child(stage)
	if with_floor:
		floor_body = add_box(Vector3(0.0, -0.5, 0.0), Vector3(80.0, 1.0, 80.0))
	var hero_script := GDScript.new()
	hero_script.source_code = "extends Node3D\nvar upgrades: Object = null\n"
	hero_script.reload()
	hero = Node3D.new()
	hero.set_script(hero_script)
	hero.name = "TotemHero"
	stage.add_child(hero)
	hero.global_position = Vector3.ZERO
	var upgrades := _state(0)
	upgrades.bind_passives([TOTEM])
	for index in range(rank):
		upgrades.apply(Rules.CARD_ID)
	hero.set("upgrades", upgrades)
	flow = RunFlow.new()
	sfx_log.clear()
	controller = (load(CONTROLLER_SCRIPT) as Script).new()
	stage.add_child(controller)
	controller.call("setup", flow, hero, [TOTEM], _sfx)
	await physics_frame
	await physics_frame


func _teardown() -> void:
	if stage != null and is_instance_valid(stage):
		stage.free()
	stage = null
	hero = null
	controller = null
	floor_body = null


func effect() -> RefCounted:
	return controller.get("totem") if controller != null else null


func view() -> Node3D:
	return controller.get("totem_view") if controller != null else null


func add_box(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	stage.add_child(body)
	body.global_position = center
	return body


func add_target(at: Vector3, start_health: float = 1.0e6) -> StaticBody3D:
	var body: StaticBody3D = Target.new(start_health)
	stage.add_child(body)
	body.global_position = at
	return body


func run_for(seconds: float) -> void:
	# Real physics frames, one controller step of exactly STEP each.
	for index in range(int(ceilf(seconds / STEP - 0.0001))):
		await physics_frame
		controller.call("advance", STEP)


func totem_spot() -> Vector3:
	# The first probe: screen-right of the hero (default camera basis: +X).
	return Vector3(Rules.SPAWN_DISTANCE, 0.0, 0.0)


func set_rank(rank: int) -> void:
	var upgrades: UpgradeState = hero.get("upgrades")
	while upgrades.passive_rank(TOTEM) < rank:
		upgrades.apply(Rules.CARD_ID)


func texel_is(image: Image, x: int, y: int, color: Color) -> bool:
	# An RGBA8 texel holds `color` (within one 8-bit step per channel).
	var texel := image.get_pixel(x, y)
	return absf(texel.r - color.r) <= 1.5 / 255.0 and absf(texel.g - color.g) <= 1.5 / 255.0 \
		and absf(texel.b - color.b) <= 1.5 / 255.0 and absf(texel.a - color.a) <= 1.5 / 255.0


func piece_spans(sprite: Sprite3D, from: Vector3, to: Vector3, basis: Basis) -> bool:
	# The drawn bolt piece covers EXACTLY from -> to on screen: centred on the
	# segment midpoint, along the segment's screen direction, its two rendered
	# ends one half texel (View.ARC_PIXEL / 2, the join overlap) beyond `from`
	# and `to`. 1 mm tolerance (float32 transforms; a texel is 50 mm).
	if sprite == null or not sprite.visible or sprite.texture == null:
		return false
	var span := Vector2((to - from).dot(basis.x), (to - from).dot(basis.y))
	if span.length() < 1.0e-3:
		return false
	var direction := span.normalized()
	var half := sprite.transform.basis.x * (float(sprite.texture.get_width()) * View.ARC_PIXEL * 0.5)
	var start := sprite.transform.origin - half
	var end := sprite.transform.origin + half
	var start_off := Vector2((start - from).dot(basis.x), (start - from).dot(basis.y))
	var end_off := Vector2((end - to).dot(basis.x), (end - to).dot(basis.y))
	var overlap := View.ARC_PIXEL * 0.5
	return sprite.transform.origin.distance_to((from + to) * 0.5) < 0.001 \
		and start_off.distance_to(-direction * overlap) < 0.001 and end_off.distance_to(direction * overlap) < 0.001


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(Rules.ID == TOTEM and Rules.CARD_ID == TOTEM and Rules.SHARED_NODE == NODE and Rules.MAX_RANK == 3, "ids and max rank")
	check(Rules.chain_targets(0) == 2 and Rules.chain_targets(1) == 3 and Rules.chain_targets(2) == 3 and Rules.chain_targets(3) == 3,
		"chain targets 2, then +1 from rank I (cumulative)")
	check(Rules.spawn_interval(0) == 10.0 and Rules.spawn_interval(1) == 10.0 and Rules.spawn_interval(2) == 8.0
		and Rules.spawn_interval(3) == 8.0, "a wave every 10 s, 8 s from rank II")
	check(Rules.totems_per_wave(0) == 1 and Rules.totems_per_wave(2) == 1 and Rules.totems_per_wave(3) == 2, "two totems at rank III only")
	check(Rules.LIFETIME == 6.0 and Rules.PULSE_PERIOD == 1.0 and Rules.PULSES == 6, "6 s lifetime, a pulse every 1 s, 6 pulses")
	check(Rules.INITIAL_RANGE == 6.0 and Rules.JUMP_RANGE == 3.0 and Rules.DAMAGE == 45.0, "6 m reach, 3 m jumps, 45 damage")
	check(Rules.MAX_TOTEMS == 2 and Rules.MAX_TOTEMS >= Rules.totems_per_wave(3), "a pool of two totems covers rank III")
	check(Rules.LIFETIME < Rules.spawn_interval(3), "a wave always ends before the next one (bounded live count)")
	check(Rules.clamp_rank(-4) == 0 and Rules.clamp_rank(9) == 3 and Rules.chain_targets(99) == 3, "ranks clamp")
	var due := []
	for pulse in range(8):
		due.append(Rules.pulse_due(float(pulse), pulse))
	check(due == [true, true, true, true, true, true, false, false], "pulses 0..5 are due at ages 0..5; no seventh")
	check(not Rules.pulse_due(0.95, 1) and Rules.pulse_due(1.0, 1) and not Rules.pulse_due(1.5, 6), "never early, never a 7th")
	check(is_equal_approx(Rules.TIP_HEIGHT, 1.35) and is_equal_approx(Rules.TIP_HEIGHT,
		(float(Rules.TOTEM_TEXELS_HIGH - Rules.TIP_TEXEL_ROW) - 0.5) * Rules.TOTEM_PIXEL), "the chain starts at the drawn rod tip (1.35 m)")
	var directions := Rules.spawn_directions(Vector3.RIGHT)
	check(directions.size() == Rules.SPAWN_PROBES and directions[0].is_equal_approx(Vector3.RIGHT)
		and directions[1].is_equal_approx(Vector3.LEFT), "probe order: screen-right first, then screen-left")
	var unit := true
	var distinct := {}
	for direction in directions:
		unit = unit and is_equal_approx(direction.length(), 1.0) and is_zero_approx(direction.y)
		distinct[str(direction.snapped(Vector3.ONE * 0.01))] = true
	check(unit and distinct.size() == Rules.SPAWN_PROBES, "eight distinct flat unit probe directions")
	var effect_one := Rules.rank_effect(1)
	check(int(effect_one.targets) == 3 and float(effect_one.interval) == 10.0 and int(effect_one.totems) == 1
		and float(effect_one.chain_damage) == 135.0, "rank_effect(1)")
	var effect_three := Rules.rank_effect(3)
	check(int(effect_three.targets) == 3 and float(effect_three.interval) == 8.0 and int(effect_three.totems) == 2
		and float(effect_three.damage) == 45.0, "rank_effect(3) is cumulative")
	check(Rules.nearer({"distance": 1.0, "key": 9}, {"distance": 2.0, "key": 1})
		and Rules.nearer({"distance": 2.0, "key": 1}, {"distance": 2.0, "key": 9}), "nearest first, then the smaller id")
	check(Rules.CANDIDATE_BUDGET == 32 and Rules.LOS_RAY_BUDGET == 8 and Rules.MAX_STEP == 0.05, "bounded search budgets")
	check(Rules.CRACKLE_SFX == &"thunder_crackle", "one crackle cue id")
	check(Rules.MIN_SPACING > Rules.CLEARANCE_RADIUS * 2.0 and Rules.SPAWN_DISTANCE * 2.0 > Rules.MIN_SPACING,
		"rank III spots are distinct and the opposite probe satisfies the spacing")
	check(View.MAX_LINKS == Rules.MAX_TOTEMS * Rules.RANK_ONE_TARGETS and View.LINK_PIECES == 6,
		"the arc pool covers every link of two full chains")
	var aligned := View.totem_sheet().get_size() == Vector2i(14 * View.FRAMES, 29)
	for frame_index in range(View.FRAMES):
		var art := View.totem_frame(frame_index)
		aligned = aligned and texel_is(art, 6, 1, View.COPPER) and texel_is(art, 7, 2, View.COPPER)
	check(aligned and is_equal_approx(Rules.TOTEM_PIXEL, WorldPixel.SIZE), "five 14 x 29 frames keep the copper tip at the chain origin")


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	check(PassiveCatalog.has(TOTEM) and PassiveCatalog.ids()[3] == TOTEM and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES,
		"Thunder Totem is the fourth catalog passive")
	check(PassiveCatalog.origin(TOTEM) == {"kind": &"shared_node", "node": NODE} and Origins.is_complete(PassiveCatalog.origin(TOTEM)),
		"a complete shared-node origin")
	check(PassiveCatalog.origin_kind(TOTEM) == PassiveCatalog.ORIGIN_SHARED_NODE and PassiveCatalog.origin_node(TOTEM) == NODE
		and PassiveCatalog.passive_of_node(NODE) == TOTEM and PassiveCatalog.origin_character(TOTEM) == &"",
		"origin node maps both ways; no character")
	check(PassiveCatalog.category(TOTEM) == PassiveCatalog.CATEGORY_OFFENSIVE and PassiveCatalog.icon_id(TOTEM) == TOTEM
		and PassiveCatalog.upgrade_id(TOTEM) == TOTEM and PassiveCatalog.display_name(TOTEM) == "shared.thunder_totem"
		and _en(PassiveCatalog.display_name(TOTEM)) == "Thunder Totem",
		"Offensive, own icon, own card, name")
	# The catalog stores neutral keys; the English (en.po) is checked.
	var description_en := _en(PassiveCatalog.description(TOTEM))
	check(description_en.contains("chain lightning") and description_en.contains("every character"),
		"the description says what it does and who can use it")
	var node := SharedCatalog.node(NODE)
	check(not node.is_empty() and int(node.max_rank) == 1 and SharedCatalog.cost_of_rank(node, 1) == 8
		and SharedCatalog.total_cost(node) == 8, "the shared node: one rank for 8")
	check(StringName(node.requires) == &"" and StringName(node.branch) == SharedCatalog.BRANCH_EQUIPMENT and not bool(node.future),
		"no prerequisite, Equipment branch, purchasable")
	check(SharedCatalog.is_passive_node(node) and StringName(node.passive) == TOTEM and SharedCatalog.passive_of(NODE) == TOTEM,
		"a PASSIVE node selling thunder_totem")
	check(SharedCatalog.value_at(node, 0) == 0 and SharedCatalog.value_at(node, 1) == 1
		and SharedCatalog.effect_text(node, 1) == "shared.thunder_totem_owned_every_character"
		and _en(SharedCatalog.effect_text(node, 1)) == "Thunder Totem owned: every character can equip it", "owned / not owned texts")
	check(SharedCatalog.node_ids().find(NODE) == SharedCatalog.node_ids().find(SLOTS) + 1, "appended right after Passive Slots")
	check(SharedCatalog.purchasable_cost() == Contract.SHARED_PURCHASABLE_COST, "61 purchasable shared points in total")
	for id in SharedCatalog.node_ids():
		if id != NODE:
			check(not SharedCatalog.is_passive_node(SharedCatalog.node(id)), "%s: still a run-effect node" % id)
	var card := UpgradeCatalog.passive_card(TOTEM)
	check(card != null and card.id == TOTEM and card.max_rank == 3 and card.passive_id == TOTEM and card.is_passive_card()
		and card.rank_values.is_empty() and card.character_tags == PackedStringArray(["*"]), "one passive card, max rank 3, any character")
	check(UpgradeCatalog.get_definition(TOTEM) == card and UpgradeCatalog.validate().is_empty(), "the catalog validates")
	for index in range(CHARACTERS.count()):
		var ids: Array[StringName] = []
		for upgrade in UpgradeCatalog.for_character(CHARACTERS.get_definition(index).id):
			ids.append(upgrade.id)
		check(not ids.has(TOTEM), "%s: never in the base pool" % CHARACTERS.get_definition(index).id)
	var icon_script: Script = load(ICON_SCRIPT)
	check(preload("res://tests/support/icon_sheet.gd").unique_square(icon_script, TOTEM), "unique 12 x 12 atlas icon in the shared palette")
	check(StringName(icon_script.call("for_shared_node", NODE)) == TOTEM
		and StringName(icon_script.call("for_shared_node", SLOTS)) == &"passive_slots", "the shared node shows the passive's icon")
	var texture: Texture2D = icon_script.call("texture", TOTEM)
	var distinct := texture != null and texture.get_image().get_data() != (icon_script.call("texture", &"sentinel_revolvers") as Texture2D).get_image().get_data()
	check(distinct, "the icon is its own art")
	var bank: Script = load(SOUND_BANK_SCRIPT)
	check(bool(bank.call("has_sfx", Rules.CRACKLE_SFX)), "the thunder_crackle cue exists in the SoundBank")
	var cue: Dictionary = (bank.get_script_constant_map().get("SFX", {}) as Dictionary).get(Rules.CRACKLE_SFX, {})
	check(int(cue.get("max_voices", 0)) == 1 and not bool(cue.get("steal", true)) and not bool(cue.get("steal_pool", true))
		and bool(cue.get("gameplay", false)),
		"own one-voice group, never steals a voice, a run sound")
	# The catalog, card and shared node store neutral keys: each is an en.po
	# key that DE / PL carry in the same context with the English placeholders.
	# Each English message is the en.po msgstr of such a key.
	var catalogs := _po_catalogs()
	var keys := PackedStringArray([PassiveCatalog.display_name(TOTEM), PassiveCatalog.description(TOTEM), card.display_name,
		card.description, String(node.name), String(node.description)])
	for line: String in (node.effects as PackedStringArray):
		keys.append(line)
	var messages := PackedStringArray(["Chain targets: {before} -> {after}",
		"A new totem every {before} -> {after}", "Totems at once: {before} -> {after}, at different spots",
		"Visible enemies on your level only; walls stop the lightning", "Shared passive",
		"{passive} is no longer owned and is unequipped for every character."])
	var present := true
	for key in keys:
		for language: String in catalogs:
			present = present and _po_key(catalogs, language, key)
	for message in messages:
		for language: String in catalogs:
			present = present and _po_has(catalogs, language, message)
	check(present, "EN/DE/PL carry every Thunder Totem message")


# ------------------------------------------------------------ progression --

func _test_progression() -> void:
	# Pure rules on a profile.
	var profile := _rich({GUN: 10, REAPER: 10, SCATTER: 10})
	var effects_before := SharedRules.effects(profile)
	check(not PassiveRules.is_owned(profile, TOTEM) and not Origins.owns(profile, PassiveCatalog.origin(TOTEM)), "fresh: not owned")
	var refused := PassiveRules.equip(profile, GUN, 0, TOTEM)
	check(not bool(refused.ok) and StringName(refused.reason) == PassiveRules.REASON_NOT_OWNED, "an unowned passive cannot be equipped")
	var poor := _rich({GUN: 7})
	var text := ProfileCodec.encode(poor)
	check(SharedRules.check_purchase(poor, GUN, NODE) == SharedRules.REASON_INSUFFICIENT
		and not bool(SharedRules.purchase(poor, GUN, NODE).ok) and ProfileCodec.encode(poor) == text,
		"7 SP are not enough: refused byte-identically")
	var bought := SharedRules.purchase(profile, GUN, NODE)
	check(bool(bought.ok) and int(bought.cost) == 8 and int(bought.rank) == 1, "the viewing Gunslinger buys it for 8")
	check(profile.economy.points(GUN) == 2 and profile.economy.points(REAPER) == 10 and profile.economy.points(SCATTER) == 10,
		"only the payer paid; owned once for all")
	check(PassiveRules.is_owned(profile, TOTEM) and PassiveRules.owned_passives(profile) == [TOTEM], "owned through the shared origin")
	check(SharedRules.effects(profile) == effects_before, "buying alone adds NO run effect")
	check(SharedRules.purchase(profile, REAPER, NODE).reason == SharedRules.REASON_MAXED, "a second purchase is refused (maxed)")
	check(PassiveRules.run_loadout(profile, GUN).is_empty(), "nothing is equipped automatically")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(bool(PassiveRules.equip(profile, character_id, 0, TOTEM).ok) and PassiveRules.run_loadout(profile, character_id) == [TOTEM],
			"%s equips it in the free slot" % character_id)
	# Three slots, no duplicates.
	check(bool(SharedRules.purchase(profile, REAPER, SLOTS).ok) and bool(SharedRules.purchase(profile, SCATTER, SLOTS).ok)
		and PassiveRules.slot_capacity(profile) == Contract.MAX_SLOTS, "Passive Slots III: three slots, still the maximum")
	var duplicate := PassiveRules.equip(profile, GUN, 2, TOTEM)
	check(not bool(duplicate.ok) and StringName(duplicate.reason) == PassiveRules.REASON_ALREADY_EQUIPPED, "never twice per character")
	check(PassiveRules.check_equip(profile, GUN, 3, TOTEM) == PassiveRules.REASON_SLOT_LOCKED, "no fourth slot")
	check(bool(PassiveRules.equip(profile, GUN, 0, &"").ok) and bool(PassiveRules.equip(profile, GUN, 2, TOTEM).ok)
		and PassiveRules.run_loadout(profile, GUN) == [TOTEM], "it fits any slot")
	# A character respec never touches it.
	check(bool(TreeRules.purchase(profile, GUN, &"gunslinger.walk_speed").ok) and bool(TreeRules.respec(profile, GUN).ok)
		and PassiveRules.is_owned(profile, TOTEM) and PassiveRules.run_loadout(profile, GUN) == [TOTEM],
		"the Gunslinger tree respec keeps the shared passive equipped")
	# The shared respec: refund to the ORIGINAL payer and unequip everywhere.
	var gun_before: int = profile.economy.points(GUN)
	var reaper_before: int = profile.economy.points(REAPER)
	var reset := SharedRules.respec(profile)
	check(bool(reset.ok) and int((reset.refunds as Dictionary).get("gunslinger", 0)) == 8
		and profile.economy.points(GUN) == gun_before + 8, "the shared respec refunds 8 to the Gunslinger who paid")
	check(profile.economy.points(REAPER) == reaper_before + 6 and not PassiveRules.is_owned(profile, TOTEM),
		"other ranks go to their payers; Thunder Totem is no longer owned")
	var cleared := PassiveRules.sanitize(profile)
	var everywhere := bool(cleared.changed)
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		everywhere = everywhere and (cleared.cleared as Dictionary).has(character_id) and PassiveRules.run_loadout(profile, character_id).is_empty()
	check(everywhere, "the dependent slots of EVERY character are cleared")
	check(profile.shared_progression.ledger(NODE).is_empty() and SharedRules.rank_of(profile, NODE) == 0,
		"the shared respec empties the node's ledger (rank 0)")
	var after_reset := PassiveRules.equip(profile, REAPER, 0, TOTEM)
	check(not bool(after_reset.ok) and StringName(after_reset.reason) == PassiveRules.REASON_NOT_OWNED
		and PassiveRules.run_loadout(profile, REAPER).is_empty(), "after the respec nobody can equip it until it is bought again")
	# Repeatable purchase by another payer.
	var points_before_again := {GUN: profile.economy.points(GUN), REAPER: profile.economy.points(REAPER),
		SCATTER: profile.economy.points(SCATTER)}
	var again := SharedRules.purchase(profile, SCATTER, NODE)
	check(bool(again.ok) and int(again.cost) == 8 and PassiveRules.is_owned(profile, TOTEM), "bought again (Scattergunner pays)")
	check(profile.economy.points(SCATTER) == int(points_before_again[SCATTER]) - 8
		and profile.economy.points(GUN) == int(points_before_again[GUN])
		and profile.economy.points(REAPER) == int(points_before_again[REAPER]), "the re-purchase charges only the new payer, exactly 8")
	check(profile.shared_progression.ledger(NODE) == [{"payer": "scattergunner", "paid": 8}], "the ledger names the new payer only")
	check(PassiveRules.run_loadout(profile, GUN).is_empty(), "re-buying never re-equips anything")
	# The service (GameProgress) and the real quote.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		gp.get_profile().economy.credit_units(character_id, 12 * POINT_UNITS)
	var quote: Dictionary = gp.get_purchase_quote(&"shared", REAPER, NODE)
	check(bool(quote.ok) and int(quote.cost) == 8 and StringName(quote.passive) == TOTEM and int(quote.target_rank) == 1
		and int(quote.max_rank) == 1, "the live quote names the passive and its 8 SP price")
	check(StringName(gp.get_purchase_quote(&"shared", REAPER, SLOTS).passive) == &"", "other shared quotes sell no passive")
	var stale: Dictionary = gp.purchase_shared_node(REAPER, NODE, 1, 7)
	check(not bool(stale.ok) and StringName(stale.reason) == &"stale" and not PassiveRules.is_owned(gp.get_profile(), TOTEM),
		"a stale quote is refused; nothing bought")
	var served: Dictionary = gp.purchase_shared_node(REAPER, NODE, int(quote.target_rank), int(quote.cost))
	check(bool(served.ok) and bool(served.saved) and int(gp.get_wallet_view(REAPER).points) == 4, "bought and saved through the service")
	var shared_view: Dictionary = gp.get_shared_view(GUN)
	var node_view: Dictionary = {}
	for entry: Dictionary in shared_view.nodes:
		if StringName(entry.id) == NODE:
			node_view = entry
	check(StringName(node_view.get("state", &"")) == SharedRules.STATE_MAXED and StringName(node_view.get("passive", &"")) == TOTEM,
		"the Shared page view: owned (maxed) passive node")
	check(bool(gp.equip_passive(SCATTER, 0, TOTEM).ok) and gp.get_run_passives(SCATTER) == [TOTEM], "the Scattergunner equips it")
	var build: RefCounted = gp.capture_run_build(SCATTER)
	check(build != null and build.call("equipped_passives") == [TOTEM] and bool(build.call("is_shared_neutral")),
		"the frozen build carries the passive and only the neutral base shared effects")
	var reset_view: Dictionary = gp.respec_shared()
	check(bool(reset_view.ok) and (reset_view.loadouts_cleared as Dictionary).has(SCATTER) and gp.get_run_passives(SCATTER).is_empty()
		and int(gp.get_wallet_view(REAPER).points) == 12, "the service respec refunds the Reaper and unequips everywhere")
	check(bool(gp.purchase_shared_node(GUN, NODE).ok) and PassiveRules.is_owned(gp.get_profile(), TOTEM),
		"repeatable: bought again by the Gunslinger after the respec")
	check(int(gp.get_wallet_view(GUN).points) == 4 and int(gp.get_wallet_view(REAPER).points) == 12
		and int(gp.get_wallet_view(SCATTER).points) == 12, "the service charged the Gunslinger 8; nobody else paid")
	gp.end_debug_lease()
	gp.begin_debug_lease()


# ------------------------------------------------------------------ cards --

func _test_cards() -> void:
	var unequipped := _state(1)
	check(unequipped.check_rank_up(TOTEM) == UpgradeState.REASON_NOT_IN_POOL and unequipped.passive_rank(TOTEM) == 0,
		"never offered unequipped")
	var state := _state(1)
	var size := state.pool.size()
	check(state.bind_passives([TOTEM, TOTEM, &"junk"]) and state.pool.size() == size + 1, "binding adds the card once")
	check(not state.bind_passives([TOTEM]), "binding happens once per run")
	check(state.passive_rank(TOTEM) == 0 and state.get_selected_count() == 0, "equipped: base form from the start, no build slot")
	check(state.apply(TOTEM) and state.passive_rank(TOTEM) == 1 and state.get_selected_count() == 1, "rank I takes one of the five")
	check(state.apply(TOTEM) and state.apply(TOTEM) and state.passive_rank(TOTEM) == 3 and state.get_selected_count() == 1,
		"ranks II and III take no further slot")
	check(not state.apply(TOTEM) and state.check_rank_up(TOTEM) == UpgradeState.REASON_MAXED, "no rank IV")
	# The five-family limit: a full build refuses the card's first rank.
	var full := _state(0)
	full.bind_passives([TOTEM])
	var families := 0
	for definition in UpgradeCatalog.for_character(CHARACTERS.get_definition(0).id):
		if families >= UpgradeState.MAX_SELECTED_SKILLS:
			break
		if full.check_rank_up(definition.id) == UpgradeState.OK_REASON and full.apply(definition.id):
			families += 1
	check(families == UpgradeState.MAX_SELECTED_SKILLS and full.check_rank_up(TOTEM) == UpgradeState.REASON_BUILD_FULL,
		"a full five-skill build refuses the first Thunder Totem rank")
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var presentation: Script = load(PRESENTATION_SCRIPT)
	var first: Array = presentation.call("passive_rows", TOTEM, 0)
	var keys := first.map(func(row: Dictionary) -> StringName: return StringName(row.key))
	check(keys.has(&"totem_targets") and keys.has(&"totem_rules") and keys.has(&"totem_parity") and not keys.has(&"totem_count"),
		"rank I rows: targets, rules, parity")
	var targets_row: Dictionary = first[keys.find(&"totem_targets")]
	check(String(targets_row.text) == "Chain targets: 2 -> 3" and float(targets_row.before) == 2.0 and float(targets_row.after) == 3.0,
		"rank I: 2 -> 3 targets")
	var second: Array = presentation.call("passive_rows", TOTEM, 1)
	check(String((second[0] as Dictionary).text) == "A new totem every 10s -> 8s", "rank II: 10 s -> 8 s")
	check(StringName((second[0] as Dictionary).key) == &"totem_interval" and float((second[0] as Dictionary).before) == Rules.SPAWN_INTERVAL
		and float((second[0] as Dictionary).after) == Rules.RANK_TWO_INTERVAL, "rank II row values come from the rules (10 -> 8)")
	var third: Array = presentation.call("passive_rows", TOTEM, 2)
	check(String((third[0] as Dictionary).text) == "Totems at once: 1 -> 2, at different spots", "rank III: two totems")
	check(StringName((third[0] as Dictionary).key) == &"totem_count" and float((third[0] as Dictionary).before) == float(Rules.BASE_TOTEMS)
		and float((third[0] as Dictionary).after) == float(Rules.RANK_THREE_TOTEMS), "rank III row values come from the rules (1 -> 2)")
	var ranks: Dictionary = Effect.call("upgrade_ranks", TOTEM)
	check(int(ranks.max_rank) == 3 and (ranks.ranks as Array).size() == 3 and (ranks.general as Array).size() == 2,
		"three run ranks; the rules and parity notes listed once")
	var base := String(Effect.call("base_text", TOTEM))
	check(base.contains("every 10 s") and base.contains("for 6 s") and base.contains("up to 2 visible enemies")
		and base.contains("6 m reach") and base.contains("3 m jumps") and base.contains("45 damage"), "the base text names the exact numbers")
	var probe := _state(2)
	probe.bind_passives([TOTEM])
	var described: Dictionary = presentation.call("describe", probe, TOTEM)
	check(String(described.title) == "THUNDER TOTEM" and String(described.rank) == "Next rank: 1/3" and bool(described.enabled),
		"the level-up card: title and next rank 1/3")


# ------------------------------------------------------------------ model --

func _test_model() -> void:
	await _setup(0)
	check(effect() != null and view() != null and controller.get_child_count() == 1, "the controller composed one totem effect + view")
	check(int(view().call("pool_size")) == 2 + 2 + View.MAX_LINKS * View.LINK_PIECES + View.MAX_SPARKS, "fixed sprite pools only")
	# First step: the first wave rises at the run's first PLAYING step.
	await run_for(STEP)
	var records: Array = effect().call("totem_records")
	check(records.size() == 1 and (records[0].position as Vector3).is_equal_approx(totem_spot()), "the first totem stands at 2.4 m screen-right")
	check(int(effect().pulses) == 1 and int(effect().dry_pulses) == 1 and sfx_log.is_empty(), "pulse 0 at spawn; nothing to strike, no sound")
	# Chain targets (relative to the totem at +2.4 m).
	var t := totem_spot()
	var first := add_target(t + Vector3(2.0, 0.0, 0.0))
	var second := add_target(t + Vector3(3.6, 0.0, 0.8))
	var third := add_target(t + Vector3(5.6, 0.0, 0.0))
	await physics_frame
	await run_for(1.0)
	var chains: Array = effect().call("chain_log")
	var last: Dictionary = chains[chains.size() - 1]
	check(int(last.pulse) == 1 and (last.targets as Array) == [first.get_instance_id(), second.get_instance_id()],
		"base chain: nearest first, then the nearest jump; exactly 2 distinct targets")
	check(int(first.get("hits_taken")) == 1 and int(second.get("hits_taken")) == 1 and int(third.get("hits_taken")) == 0,
		"one strike each; the third is beyond the base chain")
	check(is_equal_approx(float(first.get("damage_taken")), 45.0) and (first.get("kinds") as Array) == [DamageSource.PASSIVE],
		"45 damage through the attributed PASSIVE kind")
	var points: Array = last.points
	check(points.size() == 3 and (points[0] as Vector3).is_equal_approx(t + Vector3.UP * Rules.TIP_HEIGHT)
		and (points[1] as Vector3).is_equal_approx(first.global_position + Vector3.UP * Rules.AIM_HEIGHT),
		"the chain starts at the drawn tip and ends on the struck aim points")
	var links: Array = view().call("active_links")
	var matching := links.size() == 2
	for index in range(mini(links.size(), 2)):
		var link: Dictionary = links[index]
		matching = matching and (link.from as Vector3).is_equal_approx(points[index]) and (link.to as Vector3).is_equal_approx(points[index + 1])
		var line: PackedVector3Array = view().call("link_polyline", int(link.index))
		matching = matching and line.size() == View.KINKS + 2 and line[0].is_equal_approx(link.from) and line[line.size() - 1].is_equal_approx(link.to)
	check(matching, "every drawn arc runs exactly from the hop start to the struck target (no ghost arcs)")
	var bolt_pieces := 0
	for node: Node3D in view().call("visible_nodes"):
		if String(node.name).begins_with("Arc"):
			bolt_pieces += 1
	check(bolt_pieces == 2 * View.LINK_PIECES, "each link draws its 4 bolt pieces and a 2-piece fork")
	# The bolt art is real (typed rows: a 2 x 5 bolt, a 2 x 3 fork) and every
	# drawn piece spans EXACTLY its polyline segment on screen.
	var bolt_image := View.bolt_image(false)
	var fork_image := View.bolt_image(true)
	check(bolt_image != null and bolt_image.get_width() == 2 and bolt_image.get_height() == 5
		and texel_is(bolt_image, 0, 2, View.PALE) and texel_is(bolt_image, 1, 0, View.VIOLET) and texel_is(bolt_image, 1, 3, View.YELLOW)
		and fork_image != null and fork_image.get_width() == 2 and fork_image.get_height() == 3
		and texel_is(fork_image, 0, 1, View.YELLOW) and texel_is(fork_image, 1, 2, View.VIOLET),
		"bolt textures: a 2 x 5 violet / yellow / pale bolt and a 2 x 3 fork")
	var pool: Array = view().get("pieces")
	var textured := pool.size() == View.MAX_LINKS * View.LINK_PIECES
	for index in range(pool.size()):
		var sprite: Sprite3D = pool[index]
		textured = textured and sprite.texture != null \
			and sprite.texture.get_height() == (3 if index % View.LINK_PIECES >= View.MAIN_PIECES else 5)
	check(textured, "every pooled arc piece carries its bolt or fork texture")
	var basis: Basis = view().get("view_basis")
	var spans_ok := links.size() == 2
	var forks_ok := links.size() == 2
	for link: Dictionary in links:
		var base_index := int(link.index) * View.LINK_PIECES
		var line: PackedVector3Array = view().call("link_polyline", int(link.index))
		var branch: PackedVector3Array = view().call("fork_polyline", int(link.index))
		for piece in range(View.MAIN_PIECES):
			spans_ok = spans_ok and piece_spans(pool[base_index + piece], line[piece], line[piece + 1], basis)
		forks_ok = forks_ok and branch.size() == View.FORK_PIECES + 1 and branch[0].is_equal_approx(line[View.FORK_KINK]) \
			and is_equal_approx(branch[0].distance_to(branch[View.FORK_PIECES]), View.FORK_LENGTH)
		for piece in range(View.FORK_PIECES):
			forks_ok = forks_ok and piece_spans(pool[base_index + View.MAIN_PIECES + piece], branch[piece], branch[piece + 1], basis)
	check(spans_ok, "the 4 main pieces are drawn exactly from the tip / previous enemy to the struck aim point")
	check(forks_ok, "the fork leaves the middle kink and is drawn exactly along its 2 segments")
	check(sfx_log == [Rules.CRACKLE_SFX], "exactly one crackle for the striking pulse")
	# Timing: pulses 0..5 at ages 0..5 s; retired at 6 s; next wave at 10 s.
	await run_for(5.2)
	var pulses_of_first := 0
	var timing_ok := true
	for entry: Dictionary in effect().call("chain_log"):
		if int(entry.serial) == 0:
			pulses_of_first += 1
			timing_ok = timing_ok and absf(float(entry.clock) - (STEP + float(entry.pulse) * Rules.PULSE_PERIOD)) < STEP * 0.5 + 0.0001
	check(pulses_of_first == Rules.PULSES and timing_ok, "exactly 6 pulses, each 1 s apart starting at the spawn (%d)" % pulses_of_first)
	check(int(effect().live_count()) == 0 and int(effect().totems_retired) == 1, "the totem is gone after 6 s")
	check(int(first.get("hits_taken")) == 5 and int(second.get("hits_taken")) == 5, "one strike per pulse (5 striking pulses)")
	check(sfx_log.size() == 5, "one crackle per striking pulse (5)")
	var waves_before := int(effect().waves)
	await run_for(10.0 - 6.25 - STEP * 2.0)
	check(int(effect().waves) == waves_before, "no wave before 10 active seconds")
	await run_for(STEP * 4.0)
	check(int(effect().waves) == waves_before + 1 and int(effect().live_count()) == 1, "the next wave rises after 10 s")
	# Rank I: a third chain target, still no repeats.
	set_rank(1)
	await run_for(1.0)
	chains = effect().call("chain_log")
	last = chains[chains.size() - 1]
	check((last.targets as Array) == [first.get_instance_id(), second.get_instance_id(), third.get_instance_id()],
		"rank I: three distinct targets (+1)")
	check(int(effect().max_chain_length) == 3 and int(effect().max_chain_shapes) <= 3 and int(effect().max_chain_rays) <= Rules.LOS_RAY_BUDGET,
		"at most one query per hop and the ray budget per chain")
	_teardown()
	# No repeats: two enemies 2 m apart at rank I strike each once per chain.
	await _setup(1)
	var a := add_target(totem_spot() + Vector3(1.5, 0.0, 0.0))
	var b := add_target(totem_spot() + Vector3(3.5, 0.0, 0.0))
	await physics_frame
	await run_for(STEP)
	check(int(a.get("hits_taken")) == 1 and int(b.get("hits_taken")) == 1 and int(effect().max_chain_length) == 2,
		"a chain never strikes an enemy twice (no ping-pong)")
	_teardown()
	# Walls: hop 0 blocked; a segment blocked between two enemies.
	await _setup(1)
	t = totem_spot()
	var hidden := add_target(t + Vector3(2.0, 0.0, 0.0))
	add_box(t + Vector3(1.0, 1.5, 0.0), Vector3(0.3, 3.0, 1.2))
	await physics_frame
	await run_for(2.0)
	check(int(hidden.get("hits_taken")) == 0 and int(effect().los_blocked) >= 1 and int(effect().chains) == 0,
		"no damage through a wall (tip -> target)")
	_teardown()
	await _setup(1)
	t = totem_spot()
	var near := add_target(t + Vector3(2.0, 0.0, 0.0))
	var behind := add_target(t + Vector3(2.0, 0.0, 2.0))
	add_box(t + Vector3(2.0, 1.5, 1.0), Vector3(1.0, 3.0, 0.2))
	await physics_frame
	await run_for(STEP)
	check(int(near.get("hits_taken")) == 1 and int(behind.get("hits_taken")) == 0 and int(effect().los_blocked) >= 1,
		"each SEGMENT needs its own clear line: the jump behind the wall is refused")
	_teardown()
	# Level, visibility and range.
	await _setup(1)
	t = totem_spot()
	var raised := add_target(t + Vector3(1.5, 2.0, 0.0))
	var unseen := add_target(t + Vector3(0.0, 0.0, 1.5))
	unseen.visible = false
	var far := add_target(t + Vector3(6.4, 0.0, 0.0))
	await physics_frame
	await run_for(STEP)
	check(int(raised.get("hits_taken")) == 0, "an enemy on another level (2 m up) is never struck")
	check(int(unseen.get("hits_taken")) == 0 and int(effect().invisible_skipped) >= 1, "an invisible enemy is never struck")
	check(int(far.get("hits_taken")) == 0 and int(effect().chains) == 0, "beyond 6 m nothing is struck")
	var edge := add_target(t + Vector3(5.8, 0.0, 0.0))
	var beyond_jump := add_target(t + Vector3(5.8, 0.0, 3.3))
	await physics_frame
	await run_for(1.0)
	check(int(edge.get("hits_taken")) == 1 and int(beyond_jump.get("hits_taken")) == 0, "5.8 m is struck; a 3.3 m jump is not")
	_teardown()
	# Kills and shielded targets.
	await _setup(0)
	t = totem_spot()
	var weak := add_target(t + Vector3(1.5, 0.0, 0.0), 45.0)
	var next := add_target(t + Vector3(3.0, 0.0, 0.0))
	var shield := add_target(t + Vector3(4.5, 0.0, 0.0))
	shield.set("shielded", true)
	await physics_frame
	await run_for(STEP)
	check(bool(weak.get("is_dead")) and int(effect().kills) == 1 and int(next.get("hits_taken")) == 1,
		"a kill keeps the chain going from the fallen enemy's spot")
	await run_for(1.0)
	check(int(weak.get("hits_taken")) == 1 and int(next.get("hits_taken")) == 2 and int(shield.get("hits_taken")) == 1,
		"a dead enemy is never struck again; the chain moves on")
	check(int(effect().hits_refused) == 1 and is_equal_approx(float(shield.get("damage_taken")), 0.0),
		"an enemy status that cancels the hit decides (no forced damage)")
	_teardown()
	# Rank III: two totems at distinct ground spots, each with its own chains.
	await _setup(3)
	await run_for(STEP)
	var pair: Array = effect().call("totem_positions")
	check(pair.size() == 2 and (pair[0] as Vector3).distance_to(pair[1]) >= Rules.MIN_SPACING, "rank III: two spaced totems")
	check(int(effect().max_live) <= Rules.MAX_TOTEMS and int(effect().waves) == 1, "one wave, at most two live totems")
	var left := add_target(Vector3(-Rules.SPAWN_DISTANCE - 1.5, 0.0, 0.0))
	var right := add_target(totem_spot() + Vector3(1.5, 0.0, 0.0))
	await physics_frame
	await run_for(1.0)
	check(int(left.get("hits_taken")) >= 1 and int(right.get("hits_taken")) >= 1 and sfx_log.size() == 1,
		"both totems strike; their simultaneous pulses share ONE crackle")
	await run_for(7.0)
	check(int(effect().waves) == 2, "rank II-III cadence: the second wave rises after 8 s")
	_teardown()
	# Placement: crowded, blocked, no floor.
	await _setup(0)
	# A low rock (0.75 m: the line from the player passes over it, the floor
	# ray starts inside it and finds the sand) occupies the first spot.
	add_box(totem_spot() + Vector3(0.0, 0.375, 0.0), Vector3(0.6, 0.75, 0.6))
	await physics_frame
	await run_for(STEP)
	var crowded: Array = effect().call("totem_positions")
	check(int(effect().probes_crowded) >= 1 and crowded.size() == 1 and (crowded[0] as Vector3).is_equal_approx(-totem_spot()),
		"a rock on the first spot: planted on the open screen-left spot instead")
	_teardown()
	await _setup(0)
	add_box(Vector3(1.2, 1.5, 0.0), Vector3(0.2, 3.0, 2.0))
	await physics_frame
	await run_for(STEP)
	check(int(effect().probes_blocked) >= 1 and not (effect().call("totem_positions") as Array).has(totem_spot()),
		"never behind a wall from the player")
	_teardown()
	await _setup(0, false)
	await run_for(2.0)
	check(int(effect().live_count()) == 0 and int(effect().waves_refused) >= 3 and int(effect().waves_refused) <= 5
		and int(effect().probes_no_floor) >= 8, "no floor: nothing planted; the wave retries every 0.5 s")
	check(int(effect().max_wave_rays) <= Rules.SPAWN_PROBES * 2, "a wave spends at most two rays per probe")
	floor_body = add_box(Vector3(0.0, -0.5, 0.0), Vector3(80.0, 1.0, 80.0))
	await physics_frame
	await run_for(0.6)
	check(int(effect().live_count()) == 1 and int(effect().waves) == 1, "a floor appears: the due wave is planted (once)")
	_teardown()
	# Exact timing at the real step rates (20 Hz = Rules.MAX_STEP, 30, 60 and
	# 120 Hz): every pulse, retirement and wave lands on its EXACT step.
	for hz: int in [20, 30, 60, 120]:
		await _timing_at(hz)


func _timing_at(hz: int) -> void:
	# One fresh stage driven at `hz` controller steps per active second, rank 0
	# for the first 10 s, then rank II. Step 1 is the run's first PLAYING step:
	#   pulses   steps 1 + k*hz (k = 0..5), 1 + 10hz + k*hz, and 1 + 18hz
	#   retire   steps 1 + 6hz and 1 + 16hz (6 s after each spawn)
	#   waves    steps 1, 1 + 10hz (10 s) and 1 + 18hz (8 s at rank II)
	await _setup(0)
	var step := 1.0 / float(hz)
	add_target(totem_spot() + Vector3(1.5, 0.0, 0.0))
	await physics_frame
	var pulse_steps: Array[int] = []
	var retire_steps: Array[int] = []
	var wave_steps: Array[int] = []
	var age_error := 0.0
	var last_step := 1 + 18 * hz
	for index in range(1, last_step + 1):
		controller.call("advance", step)
		var fx := effect()
		while pulse_steps.size() < int(fx.pulses):
			pulse_steps.append(index)
		while retire_steps.size() < int(fx.totems_retired):
			retire_steps.append(index)
		while wave_steps.size() < int(fx.waves):
			wave_steps.append(index)
		for whole: int in [3, 5]:
			if index == 1 + whole * hz:
				# The totem's double-precision age after whole*hz steps.
				var records: Array = fx.call("totem_records")
				age_error = maxf(age_error, absf(float(records[0].age) - float(whole)) if records.size() == 1 else 1.0)
		if index == 1 + 10 * hz:
			set_rank(2)
		if index % 30 == 0:
			await physics_frame
	var expected_pulses: Array[int] = []
	for spawn_step: int in [1, 1 + 10 * hz]:
		for pulse in range(Rules.PULSES):
			expected_pulses.append(spawn_step + pulse * hz)
	expected_pulses.append(1 + 18 * hz)
	check(pulse_steps == expected_pulses, "%d Hz: six pulses per totem, each EXACTLY on ages 0..5 s (%s)" % [hz, str(pulse_steps)])
	check(retire_steps == [1 + 6 * hz, 1 + 16 * hz], "%d Hz: each totem retires EXACTLY 6 s after its spawn (%s)" % [hz, str(retire_steps)])
	check(wave_steps == [1, 1 + 10 * hz, 1 + 18 * hz], "%d Hz: waves EXACTLY at 0, 10 s and 8 s later at rank II (%s)" % [hz, str(wave_steps)])
	check(age_error < 1.0e-9, "%d Hz: totem ages accumulate without drift (error %.12f)" % [hz, age_error])
	var logged: Array = effect().call("chain_log")
	var clocks_ok := logged.size() == expected_pulses.size()
	for index in range(mini(logged.size(), expected_pulses.size())):
		var entry: Dictionary = logged[index]
		clocks_ok = clocks_ok and absf(float(entry.clock) - float(expected_pulses[index]) * step) < 1.0e-9 \
			and int(entry.pulse) == index % Rules.PULSES and int(entry.serial) == floori(float(index) / float(Rules.PULSES))
	check(clocks_ok, "%d Hz: every logged pulse clock is its exact step time (pulses 0..5 per totem)" % hz)
	_teardown()


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	await _setup(0)
	await run_for(STEP)
	var target := add_target(totem_spot() + Vector3(1.5, 0.0, 0.0))
	await physics_frame
	# Pause: nothing ages, pulses or plants; no catch-up afterwards.
	check(flow.request(RunFlow.State.PAUSED), "paused")
	var age: float = (effect().call("totem_records") as Array)[0].age
	var cooldown := float(effect().cooldown)
	var discharges := int(view().get("discharges_shown"))
	var frame: int = (view().get("totems") as Array)[0].frame
	for index in range(60):
		await physics_frame
		controller.call("advance", STEP)
	check(is_equal_approx((effect().call("totem_records") as Array)[0].age, age) and is_equal_approx(float(effect().cooldown), cooldown)
		and int(target.get("hits_taken")) == 0, "pause freezes age, countdown and pulses")
	check(int(view().get("discharges_shown")) == discharges and int((view().get("totems") as Array)[0].frame) == frame
		and int(effect().steps) == 1, "pause freezes the presentation too (no discharge, same frame, no step)")
	check(flow.request(RunFlow.State.PLAYING), "resumed")
	var pulses_before := int(effect().pulses)
	await physics_frame
	controller.call("advance", 3.0)
	check(int(effect().pulses) - pulses_before <= 1 and float(effect().clock) <= 0.1 + STEP * 2.0 + 0.0001,
		"a 3 s hitch moves at most one step (no stored pulses)")
	# A dry pulse is consumed: an enemy that arrives later is struck once per
	# remaining pulse, never a burst for the missed ones.
	await run_for(5.5)
	var hits := int(target.get("hits_taken"))
	check(hits == Rules.PULSES - 1 and int(effect().pulses) == Rules.PULSES, "five pulses struck once each; the dry first was not repeated")
	check(int(effect().dry_pulses) == 1 and int(effect().chains) == Rules.PULSES - 1 and int(effect().links) == Rules.PULSES - 1,
		"exactly one dry pulse and five one-link chains make up the six pulses")
	# Travel: totems and arcs dropped; rank and countdown stay.
	await run_for(4.5)
	check(int(effect().live_count()) == 1, "a new totem stands before travel")
	var countdown := float(effect().cooldown)
	var waves_at_travel := int(effect().waves)
	controller.call("cancel_for_travel")
	check(int(effect().live_count()) == 0 and (controller.call("owned_visuals") as Array).is_empty()
		and int(effect().transient_resets) == 1 and int(controller.get("travel_cancels")) == 1, "travel drops every totem and arc")
	check((view().call("active_links") as Array).is_empty() and int(view().get("shown_totems")) == 0,
		"the view keeps no arc or totem record across travel")
	check(is_equal_approx(float(effect().cooldown), countdown) and int(controller.call("passive_rank", TOTEM)) == 0,
		"rank and countdown stay (no free wave)")
	await run_for(1.0)
	check(int(effect().live_count()) == 0, "no totem until the next wave is due")
	var steps_to_wave := 0
	while int(effect().waves) == waves_at_travel and steps_to_wave < 400:
		await physics_frame
		controller.call("advance", STEP)
		steps_to_wave += 1
	check(20 + steps_to_wave == roundi(countdown / STEP) and int(effect().waves) == waves_at_travel + 1
		and int(effect().live_count()) == 1, "the kept countdown plants the next wave exactly when it runs out (%d steps)" % steps_to_wave)
	_teardown()
	# RESULT closes for good.
	await _setup(0)
	var victim := add_target(totem_spot() + Vector3(1.5, 0.0, 0.0))
	await physics_frame
	await run_for(STEP)
	check(int(victim.get("hits_taken")) == 1, "the first pulse strikes")
	controller.call("cancel_for_result")
	await run_for(3.0)
	check(bool(effect().closed) and int(victim.get("hits_taken")) == 1 and int(effect().live_count()) == 0
		and (controller.call("owned_visuals") as Array).is_empty(), "RESULT: closed, nothing struck or shown afterwards")
	controller.call("cancel_for_result")
	check(int(controller.get("result_cancels")) == 1 and int(effect().closes) == 1, "cancel_for_result is idempotent")
	# The closed effect itself refuses further steps (not only the controller).
	var closed_steps := int(effect().steps)
	var closed_pulses := int(effect().pulses)
	effect().call("advance", STEP, 0, hero.get_world_3d().direct_space_state)
	check(int(effect().steps) == closed_steps and int(effect().pulses) == closed_pulses and int(effect().live_count()) == 0
		and int(victim.get("hits_taken")) == 1, "a closed effect ignores a direct step: nothing ages, plants or pulses")
	_teardown()
	# A strike that ends the run stops the chain at once.
	await _setup(1)
	var ender := add_target(totem_spot() + Vector3(1.5, 0.0, 0.0))
	var spared := add_target(totem_spot() + Vector3(3.0, 0.0, 0.0))
	ender.set("on_hit", func() -> void:
		flow.request(RunFlow.State.RESULT)
		controller.call("cancel_for_result"))
	await physics_frame
	await run_for(STEP)
	check(int(ender.get("hits_taken")) == 1 and int(spared.get("hits_taken")) == 0 and int(effect().chains_stopped_by_result) == 1,
		"the chain stops at the strike that ended the run")
	check((controller.call("owned_visuals") as Array).is_empty() and sfx_log.is_empty(), "nothing is drawn or heard after it")
	await run_for(2.0)
	check(int(spared.get("hits_taken")) == 0 and int(effect().pulses) == 1, "no later pulse")
	var hud: Dictionary = controller.call("hud_state")
	check(StringName(hud.get("id", &"")) == TOTEM and bool(hud.get("closed", false)) and int(hud.get("targets", 0)) == 3,
		"the HUD / inspector entry names the totem, its rank numbers and the closed state")
	var snapshot: Dictionary = controller.call("snapshot")
	check(not (snapshot.get("totem", {}) as Dictionary).is_empty() and int((snapshot.totem as Dictionary).closes) == 1,
		"the debug snapshot carries the totem diagnostics")
	_teardown()


# -------------------------------------------------------------- shared ui --

func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func tap_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)


func tap_pad(code: JoyButton) -> void:
	for down in [true, false]:
		var event := InputEventJoypadButton.new()
		event.device = 7
		event.button_index = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)


func wait_armed(dialog: Control) -> bool:
	var purchase: Control = dialog.purchase_modal
	for index in range(60):
		if bool(purchase.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func reaper_points() -> int:
	return int(gp.get_wallet_view(REAPER).points)


func _test_shared_ui() -> void:
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	Input.use_accumulated_input = false
	root.size = Vector2i(1280, 720)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		gp.get_profile().economy.credit_units(character_id, 10 * POINT_UNITS)
	gl.set_locale_now("en")
	session.selected_character = 1
	session.set_ultimate(1, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	var select: Control = current_scene
	(select.get("skill_tree_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(4)
	var dialog: Control = select.get("skill_tree_modal")
	check(dialog != null and dialog.visible, "the Skill Tree dialog opens from Character Select (Desert Reaper shown)")
	dialog.call("show_page", &"shared")
	await frames(4)
	var order: Array = dialog.get("node_order")
	check(bool(dialog.call("is_shared_page")) and order.size() == Contract.SHARED_NODE_COUNT and order[5] == NODE,
		"the Shared page lists the Thunder Totem node (last)")
	(dialog.call("node_button", SLOTS) as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_DOWN)
	var totem_button: Button = dialog.call("node_button", NODE)
	check(totem_button != null and root.gui_get_focus_owner() == totem_button and totem_button.focus_mode == Control.FOCUS_ALL,
		"keyboard Down from Passive Slots focuses the Thunder Totem node")
	var state_label := totem_button.find_child("State", true, false) as Label
	check(state_label != null and state_label.text == "Available: 8 SP", "the node shows its 8 SP price")
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var base := String(Effect.call("base_text", TOTEM))
	check(String((dialog.get("detail_kind") as Label).text) == "Shared passive", "the detail names the kind: Shared passive")
	check(String((dialog.get("detail_effect") as Label).text).contains(base)
		and String((dialog.get("detail_effect") as Label).text).contains("Thunder Totem owned: every character can equip it"),
		"the detail shows what buying does and the passive's exact base form")
	check(String((dialog.get("detail_requires") as Label).text) == "No requirement", "no prerequisite")
	var icon_script: Script = load(ICON_SCRIPT)
	check((dialog.get("detail_icon") as TextureRect).texture == icon_script.call("texture", TOTEM)
		and (totem_button.find_child("Icon", true, false) as TextureRect).texture == icon_script.call("texture", TOTEM),
		"node and detail show the Thunder Totem pixel icon")
	# Controller: A opens the ONE purchase dialog, B closes it, D-pad Right + A buys.
	gi._on_pad_activity(7)
	gi.set_prompt_family(&"xbox")
	await tap_pad(JOY_BUTTON_A)
	var purchase: Control = dialog.get("purchase_modal")
	check(bool(dialog.call("is_purchase_open")), "controller A opens the purchase dialog")
	check(String((purchase.get("title_label") as Label).text) == "Thunder Totem"
		and String((purchase.get("target_label") as Label).text) == "One-time unlock", "a one-time unlock of Thunder Totem")
	check(String((purchase.get("effect_label") as Label).text).contains(base), "the purchase dialog shows the passive's base form")
	check(String((purchase.get("payer_label") as Label).text).contains("shared skill for all characters"), "paid by the shown character")
	await tap_pad(JOY_BUTTON_B)
	check(not bool(dialog.call("is_purchase_open")) and reaper_points() == 10, "controller B closes it; nothing bought")
	await tap_pad(JOY_BUTTON_A)
	check(bool(dialog.call("is_purchase_open")) and not bool(purchase.call("is_armed")) and reaper_points() == 10,
		"controller A reopens it; not armed yet (the purchase delay holds)")
	# The real delay (SkillPurchaseModal.ARM_SECONDS on Time.get_ticks_msec):
	# wait until the dialog armed itself, then press the real route.
	var armed: bool = await wait_armed(dialog)
	check(armed, "the purchase dialog armed after its delay with no Confirm held")
	var requests_before := int(purchase.get("purchase_requests"))
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(root.gui_get_focus_owner() == purchase.get("confirm_button") and not (purchase.get("confirm_button") as Button).disabled,
		"D-pad Right focuses the enabled purchase button")
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	check(int(purchase.get("purchase_requests")) == requests_before + 1, "controller A on the armed button requests ONE purchase")
	check(reaper_points() == 2 and PassiveRules.is_owned(gp.get_profile(), TOTEM), "D-pad Right + A buys it with 8 Reaper SP")
	check(int(gp.get_wallet_view(GUN).points) == 10 and int(gp.get_wallet_view(SCATTER).points) == 10, "nobody else paid")
	if bool(dialog.call("is_purchase_open")):
		await tap_pad(JOY_BUTTON_B)
	await frames(2)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	state_label = (dialog.call("node_button", NODE) as Button).find_child("State", true, false) as Label
	check(state_label.text == "Owned", "the node now reads Owned")
	check(gp.get_run_passives(GUN).is_empty(), "buying equipped nothing")
	check(bool(gp.equip_passive(GUN, 0, TOTEM).ok) and bool(gp.equip_passive(SCATTER, 0, TOTEM).ok), "two characters equip it")
	# Shared Respec through the dialog (keyboard).
	(dialog.get("respec_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_confirming"))
		and String((dialog.get("confirm_text") as Label).text).contains("Thunder Totem is no longer owned and is unequipped for every character."),
		"the Shared Respec confirmation names the unequip")
	await tap_key(KEY_LEFT)
	await tap_key(KEY_ENTER)
	check(reaper_points() == 10 and not PassiveRules.is_owned(gp.get_profile(), TOTEM), "the respec refunds the Reaper's 8 SP")
	check(gp.get_run_passives(GUN).is_empty() and gp.get_run_passives(SCATTER).is_empty(), "every dependent slot is cleared")
	state_label = (dialog.call("node_button", NODE) as Button).find_child("State", true, false) as Label
	check(state_label.text == "Available: 8 SP", "the node can be bought again")
	await tap_key(KEY_ESCAPE)
	gp.end_debug_lease()
	gp.begin_debug_lease()
