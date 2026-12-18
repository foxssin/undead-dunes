extends SceneTree

# ---------------------------------------------------------------------------
# PHANTOM EXECUTIONER (docs/PASSIVES.md "Phantom Executioner",
# docs/ARCHITECTURE.md "Passives"): the Desert Reaper's SECOND tree passive
# phantom_executioner on REAL profile structures, the REAL GameProgress
# service, the REAL UpgradeState card and the REAL PassiveController /
# PhantomExecutionerEffect / PhantomExecutionerView on a bare physics stage.
# Headless; import the project first.
#
#   rules        exact numbers and pure helpers (4 s, 8 m, 150 / 200 damage,
#                one / two hits, 0.25 s follow-up, strictly below 20 %
#                execution, boss +100, target order, behind point), view pools
#                and the code-generated pixel art
#   catalog      PassiveCatalog entry (Reaper tree origin, Offensive, icon,
#                card), the TWO Reaper passive nodes (exact ids / order, 10
#                nodes, 64 SP; the others unchanged), upgrade card, icon art,
#                SoundBank cue, EN/DE/PL messages
#   progression  needs Weapon Damage I (9 SP from an empty tree), exact
#                refusals (prerequisite, insufficient byte-identical, foreign
#                payer, owned), owned for all, sibling of Titan Scythe, equip
#                any character / any slot, no duplicates, three slots with
#                Warden Blades + Thunder Totem, the Reaper respec refunds the
#                exact paid cost and unequips it EVERYWHERE (the shared Totem
#                stays), re-purchase, the service quote / stale refusal /
#                frozen build, codec round trip and an older save
#   cards        one level-up card, equipped only, 3 cumulative ranks, the
#                first rank is one of the five families, build-full refusal,
#                level-up rows from the rules, base text
#   model        the real controller on a stage: no idle follower, exact
#                timing at 20 / 30 / 60 / 120 Hz (strikes every 4 s, the
#                follow-up exactly 0.25 s later), weakened-only targeting
#                (lowest fraction, then nearest), range / level / visibility /
#                WORLD line, bounded query and ray budget, PASSIVE attribution,
#                rank I damage, the follow-up on the SAME live instance and its
#                negative cases (killed, out of range, hidden, walled, freed
#                with a new body at the same spot), execution strictly below
#                20 % (exactly 20 % is not), boss immunity by group and by
#                definition with +100 per hit, boss phase gates (never chosen,
#                a closing gate drops the follow-up), presentation exactly at
#                the struck enemy in the same step, one slash per hit
#   lifecycle    pause freezes everything (no catch-up), a dry strike is
#                consumed (no deferred burst), travel drops the pending
#                follow-up and the drawn phantom and keeps rank + countdown,
#                RESULT closes (also from inside a hit), HUD and snapshot
#   tree_ui      the REAL Character Select -> Skill Tree (Reaper): the node is
#                drawn next to Titan Scythe, reached with keyboard Right, its
#                locked / available / owned states, the detail (kind, base
#                form, icon), the ONE purchase dialog bought with real keys
#                after its real arming delay, the respec confirmation names
#                it and refunds the exact cost; no node overlaps another at
#                1280x720 and the compact 640x480
#
# Summary: "PHANTOM EXECUTIONER checks=N failures=M sections=K/7"; exit 1 on
# any failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/phantom_executioner.gd
# (--max-fps 60: the purchase dialog arms on Time.get_ticks_msec, so frames
# must take real time for its delay to elapse between genuine input events.)
#
# The PassiveController, the effect and the effect-text / icon scripts are
# loaded at RUNTIME after startup (never preloaded): they name autoload-backed
# helpers (LocText, SoundBank, UpgradePresentation).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const View := preload("res://scripts/passives/phantom_executioner_view.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Target := preload("res://tests/fixtures/phantom_executioner_target.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const CONTROLLER_SCRIPT := "res://scripts/passives/passive_controller.gd"
const EFFECT_SCRIPT := "res://scripts/passives/phantom_executioner_effect.gd"
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const SOUND_BANK_SCRIPT := "res://scripts/audio/sound_bank.gd"
const PRESENTATION_SCRIPT := "res://scripts/upgrades/upgrade_presentation.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"rules": 26, "catalog": 28, "progression": 36, "cards": 16, "model": 46, "lifecycle": 20,
	"tree_ui": 22}
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const PHANTOM := &"phantom_executioner"
const WARDEN := &"warden_blades"
const TOTEM := &"thunder_totem"
const NODE := &"desert_reaper.passive.phantom_executioner"
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const WEAPON := &"desert_reaper.weapon_damage"
const TITAN := &"desert_reaper.ultimate.titan_scythe"
const SLOTS := &"shared.passive_slots"
const TOTEM_NODE := &"shared.thunder_totem"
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
var sfx_log: Array[StringName] = []
var pitch_log: Array[float] = []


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
	begin_section("tree_ui")
	await _test_tree_ui()
	end_section()
	change_scene_to_file(TITLE)
	await frames(6)
	session.selected_character = saved_character
	Input.use_accumulated_input = true
	root.size = Vector2i(1280, 720)
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await physics_frame
	print("PHANTOM EXECUTIONER checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func _decode(text: String) -> ProfileData:
	var result := ProfileCodec.decode(text, local)
	return result.profile if int(result.status) == ProfileCodec.Status.OK else null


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


func _sfx(id: StringName, pitch: float = 1.0) -> void:
	sfx_log.append(id)
	pitch_log.append(pitch)


func _setup(rank: int = 0) -> void:
	# A bare stage: a floor (WORLD), a hero with a REAL UpgradeState holding
	# the bound Phantom Executioner card at `rank`, and the REAL controller.
	_teardown()
	stage = Node3D.new()
	stage.name = "PhantomStage"
	root.add_child(stage)
	add_box(Vector3(0.0, -0.5, 0.0), Vector3(80.0, 1.0, 80.0))
	var hero_script := GDScript.new()
	hero_script.source_code = "extends Node3D\nvar upgrades: Object = null\n"
	hero_script.reload()
	hero = Node3D.new()
	hero.set_script(hero_script)
	hero.name = "PhantomHero"
	stage.add_child(hero)
	hero.global_position = Vector3.ZERO
	var upgrades := _state(1)
	upgrades.bind_passives([PHANTOM])
	for index in range(rank):
		upgrades.apply(Rules.CARD_ID)
	hero.set("upgrades", upgrades)
	flow = RunFlow.new()
	sfx_log.clear()
	pitch_log.clear()
	controller = (load(CONTROLLER_SCRIPT) as Script).new()
	stage.add_child(controller)
	controller.call("setup", flow, hero, [PHANTOM], _sfx)
	await physics_frame
	await physics_frame


func _teardown() -> void:
	if stage != null and is_instance_valid(stage):
		stage.free()
	stage = null
	hero = null
	controller = null


func effect() -> RefCounted:
	return controller.get("phantom") if controller != null else null


func view() -> Node3D:
	return controller.get("phantom_view") if controller != null else null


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


func add_target(at: Vector3, start_health: float = 1000.0, fraction: float = 0.5) -> StaticBody3D:
	var body: StaticBody3D = Target.new(start_health, fraction)
	stage.add_child(body)
	body.global_position = at
	return body


func run_for(seconds: float, step: float = STEP) -> void:
	# Real physics frames, one controller step of exactly `step` each.
	for index in range(int(ceilf(seconds / step - 0.0001))):
		await physics_frame
		controller.call("advance", step)


func steps_until(done: Callable, step: float, limit: int) -> int:
	# The number of controller steps until `done` holds (-1: never).
	for index in range(limit):
		await physics_frame
		controller.call("advance", step)
		if bool(done.call()):
			return index + 1
	return -1


func hits(body: Node) -> int:
	return int(body.get("hits_taken")) if body != null and is_instance_valid(body) else 0


func amounts(body: Node) -> Array:
	return (body.get("amounts") as Array) if body != null and is_instance_valid(body) else []


func visible_named(prefix: String) -> Array[Sprite3D]:
	var result: Array[Sprite3D] = []
	for node: Node3D in view().call("visible_nodes"):
		if String(node.name).begins_with(prefix):
			result.append(node as Sprite3D)
	return result


func count_color(image: Image, color: Color) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var texel := image.get_pixel(x, y)
			if absf(texel.r - color.r) <= 1.5 / 255.0 and absf(texel.g - color.g) <= 1.5 / 255.0 \
					and absf(texel.b - color.b) <= 1.5 / 255.0 and texel.a > 0.5:
				count += 1
	return count


func opaque(image: Image) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.0:
				count += 1
	return count


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(Rules.ID == PHANTOM and Rules.CARD_ID == PHANTOM and Rules.NODE == NODE and Rules.MAX_RANK == 3, "ids and three ranks")
	check(Rules.INTERVAL == 4.0 and Rules.RANGE == 8.0, "a strike every 4 active seconds within 8 m")
	check(Rules.hit_damage(0) == 150.0 and Rules.hit_damage(1) == 200.0 and Rules.hit_damage(2) == 200.0 and Rules.hit_damage(3) == 200.0,
		"150 damage, +50 from rank I (cumulative)")
	check(Rules.hits_per_strike(0) == 1 and Rules.hits_per_strike(1) == 1 and Rules.hits_per_strike(2) == 2
		and Rules.hits_per_strike(3) == 2, "a second scythe hit from rank II")
	check(not Rules.executes(0) and not Rules.executes(1) and not Rules.executes(2) and Rules.executes(3), "execution at rank III only")
	check(Rules.SECOND_HIT_DELAY == 0.25 and Rules.EXECUTE_THRESHOLD == 0.2 and Rules.BOSS_BONUS_DAMAGE == 100.0,
		"0.25 s follow-up, 20 % threshold, +100 boss bonus")
	check(Rules.is_weakened(99.0, 100.0) and not Rules.is_weakened(100.0, 100.0) and not Rules.is_weakened(0.0, 100.0)
		and not Rules.is_weakened(NAN, 100.0) and not Rules.is_weakened(50.0, 0.0), "weakened = alive and strictly below its maximum")
	check(Rules.below_threshold(0.19999) and not Rules.below_threshold(0.2) and not Rules.below_threshold(0.21),
		"strictly below 20 % (exactly 20 % is not)")
	check(Rules.damage_for(3, false, 0.19, 19000.0) == 19000.0 + Rules.EXECUTE_MARGIN and Rules.damage_for(3, false, 0.2, 20000.0) == 200.0
		and Rules.damage_for(2, false, 0.1, 10000.0) == 200.0, "a regular execution deals the remaining health; never before rank III")
	check(Rules.damage_for(3, true, 0.1, 10000.0) == 300.0 and Rules.damage_for(3, true, 0.5, 50000.0) == 200.0
		and Rules.damage_for(2, true, 0.1, 10000.0) == 200.0, "a boss below 20 % takes +100 at rank III instead")
	check(Rules.is_execution(3, false, 0.19) and not Rules.is_execution(3, true, 0.01) and not Rules.is_execution(2, false, 0.01),
		"bosses are never executed")
	var a := {"fraction": 0.3, "distance": 6.0, "key": 9}
	var b := {"fraction": 0.6, "distance": 1.0, "key": 1}
	var c := {"fraction": 0.3, "distance": 4.0, "key": 50}
	var d := {"fraction": 0.3, "distance": 4.0, "key": 7}
	check(Rules.better_target(a, b) and not Rules.better_target(b, a), "the lowest health fraction first")
	check(Rules.better_target(c, a) and not Rules.better_target(a, c), "equal fractions: the nearest first")
	check(Rules.better_target(d, c) and not Rules.better_target(c, d), "a full tie: the smaller instance id (deterministic)")
	check(Rules.behind_point(Vector3.ZERO, Vector3(3.0, 0.0, 0.0)).is_equal_approx(Vector3(3.0 + Rules.BEHIND_DISTANCE, 0.0, 0.0))
		and Rules.behind_point(Vector3.ZERO, Vector3(0.0, 1.0, 2.0)).is_equal_approx(Vector3(0.0, 1.0, 2.0 + Rules.BEHIND_DISTANCE)),
		"the phantom stands BEHIND the target, away from the player, on the target's floor")
	check(Rules.behind_point(Vector3(1, 0, 1), Vector3(1, 0, 1)).is_equal_approx(Vector3(1.0 + Rules.BEHIND_DISTANCE, 0.0, 1.0)),
		"a target exactly on the player uses +X (never NaN)")
	check(Rules.clamp_rank(-3) == 0 and Rules.clamp_rank(9) == 3 and Rules.hit_damage(99) == Rules.hit_damage(3),
		"out-of-range ranks never invent values")
	var base := Rules.rank_effect(0)
	check(float(base.damage) == 150.0 and int(base.hits) == 1 and not bool(base.execute) and float(base.interval) == 4.0
		and float(base.strike_damage) == 150.0, "rank_effect(0): the base numbers")
	var top := Rules.rank_effect(3)
	check(float(top.damage) == 200.0 and int(top.hits) == 2 and bool(top.execute) and float(top.strike_damage) == 400.0,
		"rank_effect(3) is cumulative")
	check(Rules.CANDIDATE_BUDGET == 48 and Rules.LOS_RAY_BUDGET == 6 and Rules.PENDING_SLOTS == 1 and Rules.MAX_STEP == 0.05,
		"bounded: one 48-result query, 6 rays, one pending follow-up, 1/20 s steps")
	check(Rules.INTERVAL > Rules.SECOND_HIT_DELAY and Rules.PENDING_SLOTS >= Rules.hits_per_strike(3) - 1,
		"a follow-up always ends before the next strike (one pending slot suffices)")
	check(Rules.SLASH_SFX == &"phantom_slash" and Rules.SLASH_PITCH != Rules.FOLLOW_UP_PITCH
		and Rules.SLASH_PITCH != Rules.EXECUTE_PITCH, "one slash cue; follow-up and execution pitches differ")
	check(View.MAX_PHANTOMS == 2 and View.MAX_SLASHES == 4 and View.MAX_MARKS == 2 and View.HOLD_LIMIT > Rules.SECOND_HIT_DELAY,
		"fixed view pools; the hover outlasts the follow-up delay")
	var sheet := View.phantom_sheet()
	check(sheet.get_width() == View.FRAME_SIZE * View.FRAMES and sheet.get_height() == View.FRAME_SIZE,
		"the phantom sheet: six 24 x 24 frames")
	var swing := View.phantom_frame(View.FRAME_SWING)
	var follow := View.phantom_frame(View.FRAME_FOLLOW)
	var hover := View.phantom_frame(View.FRAME_HOVER)
	var dissolve := View.phantom_frame(View.FRAME_DISSOLVE)
	check(swing.get_data() != follow.get_data() and swing.get_data() != View.phantom_frame(View.FRAME_BACKHAND).get_data(),
		"swing, follow-through and backhand are distinct frames")
	check(count_color(swing, View.BLADE) >= 4 and count_color(swing, View.RIM) >= 20 and count_color(swing, View.EYE) == 2
		and count_color(swing, View.CONTOUR) >= 20, "the contact frame has a pale blade, a teal rim, two glowing eyes and a dark contour")
	check(opaque(dissolve) < opaque(hover) and opaque(dissolve) > 0, "the dissolve frame is a dithered hover frame")
	check(View.slash_image().get_size() == Vector2i(View.SLASH_SIZE, View.SLASH_SIZE) and opaque(View.slash_image()) >= 12
		and View.mark_image().get_size() == Vector2i(View.MARK_SIZE, View.MARK_SIZE), "slash and skull art in code")
	_test_slash_art()
	_test_skull_art()


func same_color(texel: Color, color: Color) -> bool:
	# RGBA8 quantization tolerance (as count_color).
	return absf(texel.r - color.r) <= 1.5 / 255.0 and absf(texel.g - color.g) <= 1.5 / 255.0 \
		and absf(texel.b - color.b) <= 1.5 / 255.0 and texel.a > 0.5


func art_only_inside_margin(image: Image) -> bool:
	# Every non-contour texel keeps a one-texel margin, so the outline is closed.
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var border := x == 0 or y == 0 or x == image.get_width() - 1 or y == image.get_height() - 1
			var texel := image.get_pixel(x, y)
			if border and texel.a > 0.0 and not same_color(texel, View.CONTOUR):
				return false
	return true


func centre_reads(image: Image) -> bool:
	# The 2 x 2 texels around the sprite centre (the struck / anchored point)
	# are opaque, and the 4 x 4 around it hold bone, teal or dark contour with
	# at least one dark texel (contrast over a white hit flash).
	var half := int(float(image.get_width()) * 0.5)
	for y in range(half - 1, half + 1):
		for x in range(half - 1, half + 1):
			if image.get_pixel(x, y).a < 0.99:
				return false
	var dark := 0
	for y in range(half - 2, half + 2):
		for x in range(half - 2, half + 2):
			if same_color(image.get_pixel(x, y), View.CONTOUR):
				dark += 1
	return dark >= 1


func flipped_variants(image: Image) -> Array[Image]:
	# The sprite as drawn for every approach direction: plain, flip_h,
	# flip_v (backhand) and both.
	var result: Array[Image] = [image]
	var h := image.duplicate() as Image
	h.flip_x()
	var v := image.duplicate() as Image
	v.flip_y()
	var hv := h.duplicate() as Image
	hv.flip_y()
	result.append(h)
	result.append(v)
	result.append(hv)
	return result


func _test_slash_art() -> void:
	var slash := View.slash_image()
	check(art_only_inside_margin(slash), "slash: a one-texel margin, so its dark contour is closed")
	check(count_color(slash, View.CONTOUR) >= 30 and count_color(slash, View.BLADE) >= 12
		and count_color(slash, View.BLADE_EDGE) >= 12, "slash: dark contour, bone core and luminous teal edge")
	var all_centred := true
	for variant in flipped_variants(slash):
		all_centred = all_centred and centre_reads(variant)
	check(all_centred, "slash: the centre (the aim point) is a dark-rimmed cut under every flip, never a hole")
	# Arc geometry, separately from the cut: bone texels on the crescent ring
	# above its centre and teal texels just outside them.
	var arc_bone := 0
	var arc_edge := 0
	for y in range(slash.get_height()):
		for x in range(slash.get_width()):
			var offset := Vector2(float(x), float(y)) - View.SLASH_ARC_CENTRE
			if offset.y > 2.0:
				continue
			var d := offset.length()
			var texel := slash.get_pixel(x, y)
			if d >= View.SLASH_BONE_RADII.x and d < View.SLASH_BONE_RADII.y and same_color(texel, View.BLADE):
				arc_bone += 1
			elif d >= View.SLASH_EDGE_RADII.x and d < View.SLASH_EDGE_RADII.y and same_color(texel, View.BLADE_EDGE):
				arc_edge += 1
	check(arc_bone >= 12 and arc_edge >= 12, "slash arc: a bone crescent with a teal rim (%d / %d)" % [arc_bone, arc_edge])
	# Cut geometry: the bone core lies on the diagonal through the centre.
	var on_diagonal := true
	for x in range(View.SLASH_CUT_FROM, View.SLASH_CUT_TO + 1):
		on_diagonal = on_diagonal and same_color(slash.get_pixel(x, View.SLASH_SIZE - 1 - x), View.BLADE)
	check(on_diagonal and View.SLASH_CUT_TO - View.SLASH_CUT_FROM >= 5, "slash cut: a bone diagonal through the centre")


func _test_skull_art() -> void:
	var skull := View.mark_image()
	check(art_only_inside_margin(skull), "skull: a one-texel margin, so its dark contour is closed")
	check(count_color(skull, View.CONTOUR) >= 20 and count_color(skull, View.BLADE) >= 30
		and count_color(skull, View.BLADE_EDGE) == 2, "skull: dark contour and sockets, bone, two teal glints")
	var all_centred := true
	for variant in flipped_variants(skull):
		all_centred = all_centred and centre_reads(variant)
	check(all_centred, "skull: an opaque, dark-accented centre under every flip")


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	check(PassiveCatalog.has(PHANTOM) and PassiveCatalog.ids()[4] == PHANTOM and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_CARRION),
		"Phantom Executioner is the fifth catalog passive (an exact prefix before Carrion Swarm)")
	check(Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_PHANTOM), "the four earlier passives keep their order")
	check(PassiveCatalog.origin(PHANTOM) == PassiveCatalog.character_origin(REAPER, NODE)
		and Origins.is_complete(PassiveCatalog.origin(PHANTOM)), "a complete Reaper tree origin")
	check(PassiveCatalog.origin_kind(PHANTOM) == PassiveCatalog.ORIGIN_CHARACTER_NODE and PassiveCatalog.origin_node(PHANTOM) == NODE
		and PassiveCatalog.passive_of_node(NODE) == PHANTOM and PassiveCatalog.origin_character(PHANTOM) == REAPER,
		"origin node maps both ways; the Desert Reaper")
	check(PassiveCatalog.category(PHANTOM) == PassiveCatalog.CATEGORY_OFFENSIVE and PassiveCatalog.icon_id(PHANTOM) == PHANTOM
		and PassiveCatalog.upgrade_id(PHANTOM) == PHANTOM and PassiveCatalog.display_name(PHANTOM) == "shared.phantom_executioner"
		and _en(PassiveCatalog.display_name(PHANTOM)) == "Phantom Executioner",
		"Offensive, own icon, own card, name")
	# The catalog stores neutral keys; the English (en.po) is checked.
	var description_en := _en(PassiveCatalog.description(PHANTOM))
	check(description_en.contains("phantom") and description_en.contains("every character"),
		"the description says what it does and who can use it")
	var node := TreeCatalog.node(NODE)
	check(not node.is_empty() and StringName(node.kind) == TreeCatalog.KIND_PASSIVE and int(node.max_rank) == 1
		and TreeCatalog.total_cost(node) == Contract.PHANTOM_COST and StringName(node.passive) == PHANTOM,
		"one passive node rank for 8 Reaper SP")
	check(StringName(node.requires) == WEAPON and int(node.requires_rank) == 1 and StringName(node.branch) == TreeCatalog.BRANCH_WEAPON
		and int(node.tier) == 1 and StringName(node.character) == REAPER, "requires Weapon Damage rank 1; Weapon column, tier 1")
	var titan := TreeCatalog.node(TITAN)
	check(StringName(titan.requires) == WEAPON and StringName(titan.branch) == TreeCatalog.BRANCH_WEAPON and int(titan.tier) == 1
		and StringName(node.requires) != TITAN and StringName(titan.requires) != NODE, "a SIBLING of Titan Scythe: neither requires the other")
	var reaper_ids: Array[StringName] = []
	for entry in TreeCatalog.passive_nodes_for(REAPER):
		reaper_ids.append(StringName(entry.id))
	check(reaper_ids == Contract.passive_node_ids(REAPER) and reaper_ids.size() == 2 and reaper_ids[0] == WARDEN_NODE,
		"the Reaper sells exactly two passives: Warden Blades, then Phantom Executioner")
	for character_id: StringName in [GUN, SCATTER]:
		var ids: Array[StringName] = []
		for entry in TreeCatalog.passive_nodes_for(character_id):
			ids.append(StringName(entry.id))
		check(ids == Contract.passive_node_ids(character_id) and ids.size() == 1, "%s: still exactly one passive node" % character_id)
	var all := TreeCatalog.all_nodes_for(REAPER)
	check(all.size() == 10 and StringName(all[9].id) == NODE and StringName(all[5].id) == WARDEN_NODE
		and StringName(all[6].id) == &"desert_reaper.vitality", "10 nodes: every earlier node keeps its index; the new one is last")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(TreeCatalog.full_tree_cost(character_id) == int(Contract.FULL_TREE_COSTS[character_id])
			and TreeCatalog.all_nodes_for(character_id).size() == int(Contract.ALL_NODE_COUNTS[character_id])
			and TreeCatalog.tree_cost(character_id) == 32 and TreeCatalog.nodes_for(character_id).size() == 5,
			"%s: full tree %d SP, core shape 5 / 32" % [character_id, int(Contract.FULL_TREE_COSTS[character_id])])
	var described := Origins.describe(null, PassiveCatalog.origin(PHANTOM))
	check(int(described.cost) == 8 and String(described.requires_name) == "skill_tree.weapon_damage"
		and _en(described.requires_name) == "Weapon Damage" and int(described.requires_rank) == 1
		and StringName(described.lost_on) == Origins.LOST_ON_CHARACTER_RESPEC and not bool(described.owned),
		"8 SP, needs Weapon Damage 1, the Reaper respec removes it")
	var card := UpgradeCatalog.passive_card(PHANTOM)
	check(card != null and card.id == PHANTOM and card.max_rank == 3 and card.passive_id == PHANTOM and card.is_passive_card()
		and card.rank_values.is_empty() and card.character_tags == PackedStringArray(["*"]), "one passive card, max rank 3, any character")
	# CHANGED CONTRACT (Carrion Swarm): the Phantom card keeps its fifth
	# position; the Carrion Swarm card is appended after it.
	check(UpgradeCatalog.get_definition(PHANTOM) == card and UpgradeCatalog.validate().is_empty()
		and UpgradeCatalog.passive_cards().size() == Contract.AUTOMATIC_COUNT and UpgradeCatalog.passive_cards()[4] == card
		and (UpgradeCatalog.passive_cards().back() as UpgradeDefinition).passive_id == Contract.CARRION,
		"the catalog validates; the card stays fifth (Carrion Swarm appended after it)")
	for index in range(CHARACTERS.count()):
		var ids: Array[StringName] = []
		for upgrade in UpgradeCatalog.for_character(CHARACTERS.get_definition(index).id):
			ids.append(upgrade.id)
		check(not ids.has(PHANTOM), "%s: never in the base pool" % CHARACTERS.get_definition(index).id)
	var icon_script: Script = load(ICON_SCRIPT)
	var maps: Dictionary = icon_script.get_script_constant_map().get("MAPS", {})
	var rows: Array = maps.get(PHANTOM, [])
	var well_formed := rows.size() == 12
	for row: Variant in rows:
		well_formed = well_formed and String(row).length() == 12
	check(well_formed, "a 12 x 12 pixel icon map")
	check(StringName(icon_script.call("for_tree_node", &"passive", &"", PHANTOM)) == PHANTOM, "the tree node shows the passive's icon")
	var texture: Texture2D = icon_script.call("texture", PHANTOM)
	var data := texture.get_image().get_data() if texture != null else PackedByteArray()
	check(texture != null and data != (icon_script.call("texture", WARDEN) as Texture2D).get_image().get_data()
		and data != (icon_script.call("texture", TOTEM) as Texture2D).get_image().get_data()
		and data != (icon_script.call("texture", &"node") as Texture2D).get_image().get_data(), "the icon is its own art")
	var bank: Script = load(SOUND_BANK_SCRIPT)
	check(bool(bank.call("has_sfx", Rules.SLASH_SFX)), "the phantom_slash cue exists in the SoundBank")
	var cue: Dictionary = (bank.get_script_constant_map().get("SFX", {}) as Dictionary).get(Rules.SLASH_SFX, {})
	check(int(cue.get("max_voices", 0)) == 1 and not bool(cue.get("steal", true)) and not bool(cue.get("steal_pool", true))
		and bool(cue.get("gameplay", false)), "own one-voice group, never steals a voice, a run sound")
	var totem_cue: Dictionary = (bank.get_script_constant_map().get("SFX", {}) as Dictionary).get(&"thunder_crackle", {})
	check(StringName(cue.get("group", &"")) == PHANTOM and StringName(cue.get("group", &"")) != StringName(totem_cue.get("group", &""))
		and (cue.get("layers", []) as Array).size() >= 3 and cue.get("layers", []) != totem_cue.get("layers", []),
		"its own group and synthesized layers (distinct from the Totem crackle)")
	# The catalog and the card store neutral keys: each is an en.po key that
	# DE / PL carry in the same context with the English placeholders. Each
	# English message is the en.po msgstr of such a key.
	var catalogs := _po_catalogs()
	var keys := PackedStringArray([PassiveCatalog.display_name(PHANTOM), PassiveCatalog.description(PHANTOM), card.display_name,
		card.description])
	var messages := PackedStringArray(["Damage per scythe hit: {before} -> {after}",
		"Scythe hits per strike: {before} -> {after}, the second {seconds} later",
		"Only while the same enemy is still alive, visible and in reach",
		"Executes regular enemies below {percent}% health on contact",
		"Bosses are never executed: below {percent}% they take +{damage} damage per hit instead",
		"Wounded visible enemies on your level only; walls stop the phantom"])
	var present := true
	for key in keys:
		for language: String in catalogs:
			present = present and _po_key(catalogs, language, key)
	for message in messages:
		for language: String in catalogs:
			present = present and _po_has(catalogs, language, message)
	check(present, "EN/DE/PL carry every Phantom Executioner message")
	# The catalog's name key carries the exact DE / PL names.
	var name_slot := "\u0004" + PassiveCatalog.display_name(PHANTOM)
	check(String((catalogs["de"] as Dictionary).get(name_slot, "")) == "Phantomhenker"
		and String((catalogs["pl"] as Dictionary).get(name_slot, "")) == "Widmowy Kat",
		"DE / PL translate the name")


# ------------------------------------------------------------ progression --

func _test_progression() -> void:
	var profile := _rich({GUN: 20, REAPER: 20, SCATTER: 20})
	check(not PassiveRules.is_owned(profile, PHANTOM) and not Origins.owns(profile, PassiveCatalog.origin(PHANTOM)), "fresh: not owned")
	var refused := PassiveRules.equip(profile, REAPER, 0, PHANTOM)
	check(not bool(refused.ok) and StringName(refused.reason) == PassiveRules.REASON_NOT_OWNED, "an unowned passive cannot be equipped")
	check(TreeRules.check_purchase(profile, REAPER, NODE) == TreeRules.REASON_PREREQUISITE, "it needs Weapon Damage rank 1 first")
	check(TreeRules.check_purchase(profile, GUN, NODE) == TreeRules.REASON_FOREIGN_NODE, "another character cannot buy the Reaper node")
	# 8 SP from an empty tree are one short (Weapon Damage I costs 1).
	var poor := _rich({REAPER: 8})
	check(bool(TreeRules.purchase(poor, REAPER, WEAPON).ok) and poor.economy.points(REAPER) == 7, "Weapon Damage I bought for 1")
	var text := ProfileCodec.encode(poor)
	check(TreeRules.check_purchase(poor, REAPER, NODE) == TreeRules.REASON_INSUFFICIENT
		and not bool(TreeRules.purchase(poor, REAPER, NODE).ok) and ProfileCodec.encode(poor) == text,
		"7 SP are not enough: refused byte-identically")
	# Exactly 9 SP from an empty tree.
	var exact := _rich({REAPER: Contract.PHANTOM_PATH_COST})
	var first := TreeRules.purchase(exact, REAPER, WEAPON)
	var bought := TreeRules.purchase(exact, REAPER, NODE)
	check(bool(first.ok) and bool(bought.ok) and int(bought.cost) == 8 and StringName(bought.passive) == PHANTOM
		and exact.economy.points(REAPER) == 0, "9 SP from an empty tree: Weapon Damage I + the node, nothing left")
	check(PassiveRules.is_owned(exact, PHANTOM) and PassiveRules.owned_passives(exact) == [PHANTOM]
		and not PassiveRules.is_owned(exact, WARDEN), "owned through its own node only (Warden Blades stays unowned)")
	check(TreeRules.stored_rank(exact, REAPER, TITAN) == 0 and TreeRules.check_purchase(exact, REAPER, NODE) == TreeRules.REASON_OWNED,
		"Titan Scythe was not needed; a second purchase is refused (owned)")
	check(PassiveRules.run_loadout(exact, REAPER).is_empty(), "nothing is equipped automatically")
	# The rich profile: buy it, equip it anywhere.
	check(bool(TreeRules.purchase(profile, REAPER, WEAPON).ok) and bool(TreeRules.purchase(profile, REAPER, NODE).ok)
		and profile.economy.points(REAPER) == 11 and profile.economy.points(GUN) == 20, "only the Reaper paid (1 + 8)")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(bool(PassiveRules.equip(profile, character_id, 0, PHANTOM).ok) and PassiveRules.run_loadout(profile, character_id) == [PHANTOM],
			"%s equips it in the free slot" % character_id)
	# Three slots with Warden Blades and the shared Thunder Totem; no duplicates.
	check(bool(SharedRules.purchase(profile, GUN, SLOTS).ok) and bool(SharedRules.purchase(profile, SCATTER, SLOTS).ok)
		and PassiveRules.slot_capacity(profile) == Contract.MAX_SLOTS, "Passive Slots III: three slots, still the maximum")
	check(bool(TreeRules.purchase(profile, REAPER, &"desert_reaper.walk_speed").ok) and bool(TreeRules.purchase(profile, REAPER, WARDEN_NODE).ok)
		and bool(SharedRules.purchase(profile, GUN, TOTEM_NODE).ok), "Warden Blades and Thunder Totem bought too")
	check(bool(PassiveRules.equip(profile, GUN, 1, WARDEN).ok) and bool(PassiveRules.equip(profile, GUN, 2, TOTEM).ok)
		and PassiveRules.run_loadout(profile, GUN) == [PHANTOM, WARDEN, TOTEM], "three distinct passives in three slots")
	var duplicate := PassiveRules.equip(profile, GUN, 1, PHANTOM)
	check(not bool(duplicate.ok) and StringName(duplicate.reason) == PassiveRules.REASON_ALREADY_EQUIPPED, "never twice per character")
	check(PassiveRules.check_equip(profile, GUN, 3, PHANTOM) == PassiveRules.REASON_SLOT_LOCKED, "no fourth slot")
	# The Reaper respec refunds EXACTLY what was paid and unequips it everywhere.
	var points_before: int = profile.economy.points(REAPER)
	var preview := TreeRules.respec_preview(profile, REAPER)
	check(bool(preview.ok) and int(preview.refund) == 1 + 8 + 1 + 6 and (preview.passives as Array).has(PHANTOM)
		and (preview.passives as Array).has(WARDEN), "the preview refunds 16 (1 + 8 + 1 + 6) and names both passives")
	var reset := TreeRules.respec(profile, REAPER)
	check(bool(reset.ok) and profile.economy.points(REAPER) == points_before + 16 and not PassiveRules.is_owned(profile, PHANTOM),
		"the respec refunds the exact paid cost; Phantom Executioner is no longer owned")
	var cleared := PassiveRules.sanitize(profile)
	var everywhere := bool(cleared.changed)
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		everywhere = everywhere and not PassiveRules.run_loadout(profile, character_id).has(PHANTOM)
	check(everywhere and PassiveRules.run_loadout(profile, GUN) == [TOTEM], "unequipped for EVERY character; the shared Totem stays")
	check(PassiveRules.is_owned(profile, TOTEM) and SharedRules.rank_of(profile, TOTEM_NODE) == 1, "the character respec never touches the shared node")
	check(TreeRules.check_purchase(profile, REAPER, NODE) == TreeRules.REASON_PREREQUISITE, "after the respec Weapon Damage I is needed again")
	check(bool(TreeRules.purchase(profile, REAPER, WEAPON).ok) and bool(TreeRules.purchase(profile, REAPER, NODE).ok)
		and PassiveRules.is_owned(profile, PHANTOM) and PassiveRules.run_loadout(profile, GUN) == [TOTEM],
		"bought again; re-buying never re-equips anything")
	# Codec: a round trip keeps it; an older save (before this node) decodes unchanged.
	check(bool(PassiveRules.equip(profile, SCATTER, 0, PHANTOM).ok), "equipped for the Scattergunner")
	var saved := ProfileCodec.encode(profile)
	var loaded := _decode(saved)
	check(loaded != null and PassiveRules.is_owned(loaded, PHANTOM) and PassiveRules.run_loadout(loaded, SCATTER) == [PHANTOM]
		and ProfileCodec.encode(loaded) == saved, "the codec round trip keeps ownership and loadout byte-identically")
	var older := _rich({REAPER: 10})
	TreeRules.purchase(older, REAPER, &"desert_reaper.walk_speed")
	TreeRules.purchase(older, REAPER, WARDEN_NODE)
	PassiveRules.equip(older, REAPER, 0, WARDEN)
	var older_text := ProfileCodec.encode(older)
	var older_loaded := _decode(older_text)
	check(older_loaded != null and PassiveRules.is_owned(older_loaded, WARDEN) and not PassiveRules.is_owned(older_loaded, PHANTOM)
		and PassiveRules.run_loadout(older_loaded, REAPER) == [WARDEN] and ProfileCodec.encode(older_loaded) == older_text,
		"a save without the new node decodes unchanged (Warden Blades kept, nothing granted)")
	# The service: quote, stale refusal, purchase, view, frozen build, respec.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		gp.get_profile().economy.credit_units(character_id, 12 * POINT_UNITS)
	var locked: Dictionary = gp.get_purchase_quote(&"character", REAPER, NODE)
	check(not bool(locked.ok) and StringName(locked.reason) == TreeRules.REASON_PREREQUISITE
		and String(locked.requires_name) == "skill_tree.weapon_damage" and _en(locked.requires_name) == "Weapon Damage",
		"the live quote is locked behind Weapon Damage I")
	check(bool(gp.purchase_skill_node(REAPER, WEAPON).ok), "Weapon Damage I through the service")
	var quote: Dictionary = gp.get_purchase_quote(&"character", REAPER, NODE)
	check(bool(quote.ok) and int(quote.cost) == 8 and StringName(quote.passive) == PHANTOM and int(quote.target_rank) == 1,
		"the live quote names the passive and its 8 SP price")
	var stale: Dictionary = gp.purchase_skill_node(REAPER, NODE, 1, 7)
	check(not bool(stale.ok) and StringName(stale.reason) == &"stale" and not PassiveRules.is_owned(gp.get_profile(), PHANTOM),
		"a stale quote is refused; nothing bought")
	var served: Dictionary = gp.purchase_skill_node(REAPER, NODE, int(quote.target_rank), int(quote.cost))
	check(bool(served.ok) and bool(served.saved) and int(gp.get_wallet_view(REAPER).points) == 3, "bought and saved (12 - 1 - 8)")
	var known: Array = gp.get_passive_loadout_view(GUN).known
	var entry: Dictionary = known[4] if known.size() > 4 else {}
	check(StringName(entry.get("id", &"")) == PHANTOM and bool(entry.get("owned", false)), "the loadout view lists it owned (fifth)")
	check(bool(gp.equip_passive(GUN, 0, PHANTOM).ok) and gp.get_run_passives(GUN) == [PHANTOM], "the Gunslinger equips it")
	var build: RefCounted = gp.capture_run_build(GUN)
	check(build != null and build.call("equipped_passives") == [PHANTOM], "the frozen build carries the passive")
	var service_reset: Dictionary = gp.respec_skill_tree(REAPER)
	check(bool(service_reset.ok) and int(service_reset.refund) == 9 and (service_reset.loadouts_cleared as Dictionary).has(GUN)
		and gp.get_run_passives(GUN).is_empty() and int(gp.get_wallet_view(REAPER).points) == 12,
		"the service respec refunds 9 and unequips it in the same mutation")
	check(build.call("equipped_passives") == [PHANTOM], "an already frozen build is unchanged by the respec")
	gp.end_debug_lease()
	gp.begin_debug_lease()


# ------------------------------------------------------------------ cards --

func _test_cards() -> void:
	var unequipped := _state(1)
	check(unequipped.check_rank_up(PHANTOM) == UpgradeState.REASON_NOT_IN_POOL and unequipped.passive_rank(PHANTOM) == 0,
		"never offered unequipped")
	var state := _state(0)
	var size := state.pool.size()
	check(state.bind_passives([PHANTOM, PHANTOM, &"junk"]) and state.pool.size() == size + 1, "binding adds the card once")
	check(not state.bind_passives([PHANTOM]), "binding happens once per run")
	check(state.passive_rank(PHANTOM) == 0 and state.get_selected_count() == 0, "equipped: base form from the start, no build slot")
	check(state.apply(PHANTOM) and state.passive_rank(PHANTOM) == 1 and state.get_selected_count() == 1, "rank I takes one of the five")
	check(state.apply(PHANTOM) and state.apply(PHANTOM) and state.passive_rank(PHANTOM) == 3 and state.get_selected_count() == 1,
		"ranks II and III take no further slot")
	check(not state.apply(PHANTOM) and state.check_rank_up(PHANTOM) == UpgradeState.REASON_MAXED, "no rank IV")
	var both := _state(2)
	check(both.bind_passives([WARDEN, PHANTOM]) and both.apply(WARDEN) and both.apply(PHANTOM) and both.get_selected_count() == 2,
		"two equipped passives: one family each (no duplicate reward)")
	var full := _state(1)
	full.bind_passives([PHANTOM])
	var families := 0
	for definition in UpgradeCatalog.for_character(CHARACTERS.get_definition(1).id):
		if families >= UpgradeState.MAX_SELECTED_SKILLS:
			break
		if full.check_rank_up(definition.id) == UpgradeState.OK_REASON and full.apply(definition.id):
			families += 1
	check(families == UpgradeState.MAX_SELECTED_SKILLS and full.check_rank_up(PHANTOM) == UpgradeState.REASON_BUILD_FULL,
		"a full five-skill build refuses the first Phantom Executioner rank")
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var presentation: Script = load(PRESENTATION_SCRIPT)
	var first: Array = presentation.call("passive_rows", PHANTOM, 0)
	var keys := first.map(func(row: Dictionary) -> StringName: return StringName(row.key))
	check(keys.has(&"phantom_damage") and keys.has(&"phantom_rules") and keys.has(&"phantom_parity") and not keys.has(&"phantom_execute"),
		"rank I rows: damage, rules, parity")
	var damage_row: Dictionary = first[keys.find(&"phantom_damage")]
	check(String(damage_row.text) == "Damage per scythe hit: 150 -> 200" and float(damage_row.before) == 150.0
		and float(damage_row.after) == 200.0, "rank I: 150 -> 200 per hit")
	var second: Array = presentation.call("passive_rows", PHANTOM, 1)
	check(String((second[0] as Dictionary).text) == "Scythe hits per strike: 1 -> 2, the second 0.25s later"
		and float((second[0] as Dictionary).after) == 2.0, "rank II: a second hit 0.25 s later")
	check(StringName((second[1] as Dictionary).key) == &"phantom_same_target", "rank II names the same-target condition")
	var third: Array = presentation.call("passive_rows", PHANTOM, 2)
	check(String((third[0] as Dictionary).text) == "Executes regular enemies below 20% health on contact"
		and String((third[1] as Dictionary).text) == "Bosses are never executed: below 20% they take +100 damage per hit instead",
		"rank III: execution and the boss rule from the rules' numbers")
	var ranks: Dictionary = Effect.call("upgrade_ranks", PHANTOM)
	check(int(ranks.max_rank) == 3 and (ranks.ranks as Array).size() == 3 and (ranks.general as Array).size() == 2,
		"three run ranks; the rules and parity notes listed once")
	var base := String(Effect.call("base_text", PHANTOM))
	check(base.contains("every 4 s") and base.contains("within 8 m") and base.contains("150 damage") and base.contains("full health"),
		"the base text names the exact numbers")
	var probe := _state(2)
	probe.bind_passives([PHANTOM])
	var described: Dictionary = presentation.call("describe", probe, PHANTOM)
	check(String(described.title) == "PHANTOM EXECUTIONER" and String(described.rank) == "Next rank: 1/3" and bool(described.enabled),
		"the level-up card: title and next rank 1/3")


# ------------------------------------------------------------------ model --

func _test_model() -> void:
	await _setup(0)
	check(effect() != null and view() != null and controller.get_child_count() == 1, "the controller composed one phantom effect + view")
	check(int(view().call("pool_size")) == View.MAX_PHANTOMS + View.MAX_SLASHES + View.MAX_MARKS, "fixed sprite pools only")
	var healthy := add_target(Vector3(2.0, 0.0, 0.0), 1000.0, 1.0)
	await physics_frame
	await run_for(1.0)
	check((controller.call("owned_visuals") as Array).is_empty(), "no idle follower: nothing is drawn before a strike")
	await run_for(3.0)
	check(int(effect().strikes_due) == 1 and int(effect().dry_strikes) == 1 and hits(healthy) == 0 and int(effect().healthy_skipped) >= 1,
		"a full-health enemy is never struck; the due strike is consumed")
	check((controller.call("owned_visuals") as Array).is_empty() and sfx_log.is_empty(), "a dry strike draws and sounds nothing")
	# Exact timing at several physics rates (double-precision countdowns).
	for hz: int in [20, 30, 60, 120]:
		await _setup(2)
		var timed := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
		await physics_frame
		var step := 1.0 / float(hz)
		var to_first: int = await steps_until(func() -> bool: return hits(timed) >= 1, step, hz * 5)
		var to_second: int = await steps_until(func() -> bool: return hits(timed) >= 2, step, hz)
		var to_third: int = await steps_until(func() -> bool: return hits(timed) >= 3, step, hz * 5)
		var follow_expected := int(ceilf(Rules.SECOND_HIT_DELAY * float(hz) - 0.0001))
		check(to_first == 4 * hz and to_second == follow_expected and to_second + to_third == 4 * hz,
			"%d Hz: first strike after exactly %d steps, the follow-up %d steps later, the next strike 4 s after the first (%d, %d, %d)"
			% [hz, 4 * hz, follow_expected, to_first, to_second, to_third])
	# Target choice: weakened only; lowest fraction, then nearest.
	await _setup(0)
	var far_weak := add_target(Vector3(6.0, 0.0, 0.0), 1000.0, 0.3)
	var near_weak := add_target(Vector3(0.0, 0.0, 4.0), 1000.0, 0.3)
	var mid := add_target(Vector3(-2.0, 0.0, 0.0), 1000.0, 0.6)
	var full := add_target(Vector3(0.0, 0.0, -1.0), 1000.0, 1.0)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(near_weak) == 1 and hits(far_weak) == 0 and hits(mid) == 0 and hits(full) == 0,
		"the lowest health fraction first, then the nearest; full health never")
	check(near_weak.get("kinds") == [DamageSource.PASSIVE] and amounts(near_weak) == [150.0] and is_equal_approx(float(near_weak.get("health")), 150.0),
		"150 damage as the attributed player PASSIVE kind")
	var phantoms: Array = view().call("active_phantoms")
	var expected_floor := Rules.behind_point(hero.global_position, near_weak.global_position)
	check(phantoms.size() == 1 and (phantoms[0].floor as Vector3).is_equal_approx(expected_floor) and int(phantoms[0].frame) == View.FRAME_SWING,
		"the phantom appears BEHIND the struck enemy in its swing contact frame, in the same step")
	var sprite: Sprite3D = (view().get("phantoms") as Array)[int(phantoms[0].slot)] if phantoms.size() == 1 else null
	var height := float(View.FRAME_SIZE) * View.PHANTOM_PIXEL
	check(sprite != null and sprite.visible and sprite.billboard == BaseMaterial3D.BILLBOARD_FIXED_Y
		and is_equal_approx(sprite.global_position.x, expected_floor.x) and is_equal_approx(sprite.global_position.z, expected_floor.z)
		and sprite.global_position.y >= expected_floor.y + height * 0.5 - 0.001 and sprite.global_position.y <= expected_floor.y + height * 0.5 + 0.041,
		"the drawn phantom stands upright on that floor point")
	var slashes := visible_named("Slash")
	var aim: Vector3 = near_weak.global_position + Vector3.UP * Rules.AIM_HEIGHT
	check(slashes.size() == 1 and slashes[0].global_position.is_equal_approx(aim), "one slash exactly on the struck aim point")
	check(sfx_log == [Rules.SLASH_SFX] and pitch_log == [Rules.SLASH_PITCH], "ONE slash sound in the same step")
	await run_for(0.5)
	check((controller.call("owned_visuals") as Array).is_empty() and (view().call("active_phantoms") as Array).is_empty(),
		"the phantom vanishes after its swing (no idle follower)")
	# Range, level and visibility.
	await _setup(0)
	var outside := add_target(Vector3(Rules.RANGE + 0.3, 0.0, 0.0), 1000.0, 0.1)
	var high := add_target(Vector3(-3.0, Rules.MAX_VERTICAL_GAP + 0.4, 0.0), 1000.0, 0.1)
	var hidden := add_target(Vector3(0.0, 0.0, -3.0), 1000.0, 0.1)
	hidden.visible = false
	var inside := add_target(Vector3(0.0, 0.0, Rules.RANGE - 0.3), 1000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(inside) == 1 and hits(outside) == 0 and hits(high) == 0 and hits(hidden) == 0,
		"out of range, another level or invisible: skipped even when more wounded")
	check(int(effect().out_of_range_skipped) >= 1 and int(effect().unusable_skipped) >= 1 and int(effect().invisible_skipped) >= 1,
		"each refusal is counted for its own reason")
	# A WORLD wall blocks; the next valid candidate is struck.
	await _setup(0)
	add_box(Vector3(2.0, 1.0, 0.0), Vector3(0.3, 2.0, 3.0))
	var walled := add_target(Vector3(3.5, 0.0, 0.0), 1000.0, 0.1)
	var open := add_target(Vector3(-3.5, 0.0, 0.0), 1000.0, 0.6)
	await physics_frame
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(walled) == 0 and hits(open) == 1 and int(effect().los_blocked) == 1, "a walled enemy is never struck; the next valid one is")
	check(int(effect().max_strike_shapes) == 1 and int(effect().max_strike_rays) == 2, "one bounded query and exactly two rays")
	# The ray budget: eight walled candidates exhaust it; the ninth is never examined.
	await _setup(0)
	add_box(Vector3(2.0, 1.0, 0.0), Vector3(0.3, 2.0, 10.0))
	var walled_crowd: Array[StaticBody3D] = []
	for index in range(8):
		walled_crowd.append(add_target(Vector3(3.0 + 0.4 * float(index), 0.0, -2.0 + 0.5 * float(index)), 1000.0, 0.1 + 0.01 * float(index)))
	var reachable := add_target(Vector3(-3.0, 0.0, 0.0), 1000.0, 0.9)
	await physics_frame
	await physics_frame
	await run_for(Rules.INTERVAL)
	var crowd_hits := 0
	for body in walled_crowd:
		crowd_hits += hits(body)
	check(crowd_hits == 0 and hits(reachable) == 0 and int(effect().los_budget_exhausted) == 1
		and int(effect().max_strike_rays) == Rules.LOS_RAY_BUDGET and int(effect().dry_strikes) == 1,
		"at most 6 rays per strike; a candidate beyond the budget is never examined (consumed, bounded)")
	# Rank I: 200.
	await _setup(1)
	var ranked := add_target(Vector3(3.0, 0.0, 0.0), 1000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(amounts(ranked) == [200.0] and int(effect().call("pending_count")) == 0, "rank I: 200 per hit, still one hit")
	# Rank II: the follow-up on the SAME target exactly 0.25 s later.
	await _setup(2)
	var duelist := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(duelist) == 1 and int(effect().call("pending_count")) == 1, "rank II: the first cut lands; one follow-up pending")
	var duel_phantoms: Array = view().call("active_phantoms")
	check(duel_phantoms.size() == 1 and bool(duel_phantoms[0].flip), "the phantom faces its target (mirrored: the target is on its left)")
	await run_for(Rules.SECOND_HIT_DELAY - STEP)
	check(hits(duelist) == 1 and int(view().call("phase_of", int(duel_phantoms[0].slot))) == View.PHASE_HOLD,
		"no follow-up before 0.25 s; the phantom hovers meanwhile")
	await run_for(STEP)
	check(hits(duelist) == 2 and duelist.get("kinds") == [DamageSource.PASSIVE, DamageSource.PASSIVE] and amounts(duelist) == [200.0, 200.0],
		"the follow-up lands exactly 0.25 s later: 200 PASSIVE again")
	var duel_log: Array = effect().call("hit_log")
	check(duel_log.size() == 2 and int(duel_log[0].key) == int(duel_log[1].key) and int(duel_log[0].serial) == int(duel_log[1].serial)
		and int(duel_log[1].kind) == Rules.HIT_FOLLOW_UP, "the same strike serial and the same target")
	var backhand: Array = view().call("active_phantoms")
	check(backhand.size() == 1 and int(backhand[0].frame) == View.FRAME_BACKHAND and int(view().get("follow_up_swings")) == 1,
		"the same phantom shows the backhand contact frame (no second phantom)")
	check(sfx_log.size() == 2 and pitch_log == [Rules.SLASH_PITCH, Rules.FOLLOW_UP_PITCH], "one slash per hit; the follow-up has its pitch")
	await run_for(1.0)
	check((controller.call("owned_visuals") as Array).is_empty() and int(effect().call("pending_count")) == 0 and hits(duelist) == 2,
		"then it vanishes; nothing pending, no third hit before the next strike")
	# Follow-up negatives.
	await _setup(2)
	var fragile := add_target(Vector3(3.0, 0.0, 0.0), 1000.0, 0.15)
	await physics_frame
	await run_for(Rules.INTERVAL + 0.5)
	check(hits(fragile) == 1 and bool(fragile.get("is_dead")) and int(effect().follow_ups_scheduled) == 0
		and int(effect().follow_ups_dropped) == 1, "the first cut killed it: no follow-up at the corpse")
	await _setup(2)
	var runner := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	runner.global_position = Vector3(Rules.RANGE + 1.0, 0.0, 0.0)
	await physics_frame
	await run_for(0.5)
	check(hits(runner) == 1 and int(effect().follow_ups_dropped) == 1 and int(view().get("dismissed")) == 1,
		"out of range by the follow-up: dropped silently, the phantom dissolves without a swing")
	await _setup(2)
	var vanished := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	vanished.visible = false
	await run_for(0.5)
	check(hits(vanished) == 1 and int(effect().follow_ups_dropped) == 1, "hidden by the follow-up: dropped")
	await _setup(2)
	var screened := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	add_box(Vector3(1.5, 1.0, 0.0), Vector3(0.3, 2.0, 2.0))
	await physics_frame
	await physics_frame
	await run_for(0.5)
	check(hits(screened) == 1 and int(effect().follow_ups_dropped) == 1 and int(effect().max_follow_up_rays) == 1
		and int(effect().max_follow_up_shapes) == 0, "a wall by the follow-up: dropped after ONE ray, no query")
	await _setup(2)
	var original := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	original.free()
	var newcomer := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.4)
	await physics_frame
	await run_for(0.5)
	check(hits(newcomer) == 0 and int(effect().follow_ups_dropped) == 1 and int(effect().follow_ups) == 0,
		"a freed target is never replaced: a new body at the same spot is not struck by the old follow-up")
	# Rank III: execution strictly below 20 %.
	await _setup(3)
	var doomed := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.19)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(bool(doomed.get("is_dead")) and hits(doomed) == 1 and int(effect().executions) == 1 and int(effect().kills) == 1,
		"rank III: a regular enemy strictly below 20 % is executed on contact")
	check(amounts(doomed).size() == 1 and float(amounts(doomed)[0]) >= 19000.0 + Rules.EXECUTE_MARGIN - 0.01
		and doomed.get("kinds") == [DamageSource.PASSIVE], "the execution is the same attributed PASSIVE hit")
	check(int(view().get("marks_shown")) == 1 and visible_named("Mark").size() == 1 and pitch_log == [Rules.EXECUTE_PITCH],
		"a skull rises over the executed enemy; the slash uses the execution pitch")
	check(int(effect().follow_ups_scheduled) == 0, "no follow-up at an executed enemy")
	await _setup(3)
	var edge := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.2)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(edge) == 1 and amounts(edge) == [200.0] and not bool(edge.get("is_dead")) and int(effect().executions) == 0,
		"exactly 20 %: no execution, the plain 200")
	await run_for(Rules.SECOND_HIT_DELAY)
	check(hits(edge) == 2 and bool(edge.get("is_dead")) and int(effect().executions) == 1,
		"after that cut it is below 20 %: the follow-up executes it")
	# Bosses: never executed, +100 per hit below 20 %, phase gates hold.
	await _setup(3)
	var boss := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.1)
	boss.call("mark_boss_group")
	await physics_frame
	await run_for(Rules.INTERVAL + Rules.SECOND_HIT_DELAY)
	check(hits(boss) == 2 and not bool(boss.get("is_dead")) and amounts(boss) == [300.0, 300.0] and int(effect().executions) == 0
		and int(effect().boss_bonus_hits) == 2, "a boss (group) below 20 % is never executed: +100 per hit instead")
	await _setup(3)
	var tall := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	tall.call("mark_boss_definition")
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(amounts(tall) == [200.0] and int(effect().boss_bonus_hits) == 0, "above 20 % a boss (definition) takes the plain 200")
	tall.set("health", 10000.0)
	await run_for(Rules.SECOND_HIT_DELAY)
	check(amounts(tall) == [200.0, 300.0] and not bool(tall.get("is_dead")) and int(effect().executions) == 0,
		"below 20 % the definition boss takes 300, never an execution")
	await _setup(3)
	var buried := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.1)
	buried.call("mark_boss_group")
	buried.set("gated", true)
	var other := add_target(Vector3(-3.0, 0.0, 0.0), 1000.0, 0.9)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(buried) == 0 and hits(other) == 1, "a gated boss (phase gate) is never chosen; another target is")
	await run_for(Rules.SECOND_HIT_DELAY)
	buried.set("gated", false)
	await run_for(Rules.INTERVAL - Rules.SECOND_HIT_DELAY)
	check(hits(buried) == 1 and amounts(buried) == [300.0], "once the gate opens the boss is struck (bonus, never executed)")
	buried.set("gated", true)
	await run_for(Rules.SECOND_HIT_DELAY)
	check(hits(buried) == 1 and int(effect().follow_ups_dropped) >= 1, "a gate closing before the follow-up drops it (no ghost hit)")
	var effect_script: Script = load(EFFECT_SCRIPT)
	var plain := add_target(Vector3(9.0, 0.0, 9.0), 1000.0, 0.5)
	check(bool(effect_script.call("is_boss", buried)) and not bool(effect_script.call("is_boss", plain))
		and not bool(effect_script.call("is_boss", null)), "boss detection: group or definition; a plain enemy or nothing is not")
	_teardown()


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	await _setup(0)
	var target := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(2.0)
	check(flow.request(RunFlow.State.PAUSED), "paused")
	var cooldown := float(effect().cooldown)
	var paused_steps := int(effect().steps)
	for index in range(120):
		await physics_frame
		controller.call("advance", STEP)
	check(is_equal_approx(float(effect().cooldown), cooldown) and int(effect().steps) == paused_steps and hits(target) == 0,
		"pause freezes the countdown and strikes nothing")
	check(flow.request(RunFlow.State.PLAYING), "resumed")
	var clock := float(effect().clock)
	await physics_frame
	controller.call("advance", 3.0)
	check(float(effect().clock) - clock <= Rules.MAX_STEP + 0.0001 and hits(target) == 0, "a 3 s hitch moves at most one step (no catch-up)")
	await run_for(2.0)
	check(hits(target) == 1 and int(effect().strikes) == 1, "the strike lands when the ACTIVE countdown runs out")
	# A dry strike is consumed: a target that arrives later waits for the next interval.
	target.free()
	await run_for(Rules.INTERVAL)
	check(int(effect().dry_strikes) == 1 and int(effect().strikes) == 1, "the next due strike found nobody (consumed)")
	var late := add_target(Vector3(0.0, 0.0, 3.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL - 0.3)
	check(hits(late) == 0, "no stored or deferred burst for the missed strike")
	await run_for(0.3)
	check(hits(late) == 1 and int(effect().strikes) == 2, "the arriving target is struck exactly at the next interval")
	# Travel: the pending follow-up and the drawn phantom are dropped.
	await _setup(2)
	var traveller := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(traveller) == 1 and int(effect().call("pending_count")) == 1, "a follow-up is pending before travel")
	var countdown := float(effect().cooldown)
	controller.call("cancel_for_travel")
	check(int(effect().call("pending_count")) == 0 and (controller.call("owned_visuals") as Array).is_empty()
		and (view().call("active_phantoms") as Array).is_empty() and int(effect().transient_resets) == 1
		and int(controller.get("travel_cancels")) == 1, "travel drops the pending follow-up and every drawn phantom / slash")
	check(is_equal_approx(float(effect().cooldown), countdown) and int(controller.call("passive_rank", PHANTOM)) == 2,
		"rank and countdown stay (no free strike)")
	await run_for(1.0)
	check(hits(traveller) == 1, "the dropped follow-up never lands later")
	var to_next: int = await steps_until(func() -> bool: return hits(traveller) >= 2, STEP, 200)
	check(20 + to_next == roundi(countdown / STEP), "the kept countdown strikes exactly when it runs out (%d steps)" % to_next)
	# RESULT closes for good (also with a follow-up pending).
	await _setup(2)
	var victim := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	await physics_frame
	await run_for(Rules.INTERVAL)
	check(hits(victim) == 1 and int(effect().call("pending_count")) == 1, "the first cut; a follow-up pending")
	controller.call("cancel_for_result")
	await run_for(Rules.INTERVAL + 1.0)
	check(bool(effect().closed) and hits(victim) == 1 and int(effect().call("pending_count")) == 0
		and (controller.call("owned_visuals") as Array).is_empty(), "RESULT: closed, no follow-up, nothing struck or shown afterwards")
	controller.call("cancel_for_result")
	check(int(controller.get("result_cancels")) == 1 and int(effect().closes) == 1, "cancel_for_result is idempotent")
	var closed_steps := int(effect().steps)
	effect().call("advance", STEP, 2, hero.get_world_3d().direct_space_state)
	check(int(effect().steps) == closed_steps and hits(victim) == 1, "a closed effect ignores a direct step")
	# A hit that ends the run stops everything at once.
	await _setup(2)
	var ender := add_target(Vector3(3.0, 0.0, 0.0), 100000.0, 0.5)
	ender.set("on_hit", func() -> void:
		flow.request(RunFlow.State.RESULT)
		controller.call("cancel_for_result"))
	await physics_frame
	await run_for(Rules.INTERVAL + 0.5)
	check(hits(ender) == 1 and int(effect().stopped_by_result) == 1 and int(effect().follow_ups_scheduled) == 0,
		"the hit that ended the run schedules no follow-up")
	check((controller.call("owned_visuals") as Array).is_empty() and sfx_log.is_empty(), "nothing is drawn or heard after it")
	var hud: Dictionary = controller.call("hud_state")
	check(StringName(hud.get("id", &"")) == PHANTOM and bool(hud.get("closed", false)) and int(hud.get("hits", 0)) == 2
		and float(hud.get("damage", 0.0)) == 200.0 and String(hud.get("line", "")).contains("Phantom Executioner II"),
		"the HUD / inspector entry names the passive, its rank numbers and the closed state")
	var snapshot: Dictionary = controller.call("snapshot")
	check(not (snapshot.get("phantom", {}) as Dictionary).is_empty() and int((snapshot.phantom as Dictionary).closes) == 1,
		"the debug snapshot carries the phantom diagnostics")
	_teardown()


# ---------------------------------------------------------------- tree ui --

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


func wait_armed(dialog: Control) -> bool:
	var purchase: Control = dialog.purchase_modal
	for index in range(60):
		if bool(purchase.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func reaper_points() -> int:
	return int(gp.get_wallet_view(REAPER).points)


func state_of(dialog: Control, node_id: StringName) -> String:
	var button := dialog.call("node_button", node_id) as Button
	var label := button.find_child("State", true, false) as Label if button != null else null
	return label.text if label != null else ""


func no_overlap(dialog: Control) -> bool:
	var rects: Array[Rect2] = []
	for id: Variant in dialog.get("node_order"):
		rects.append((dialog.call("node_button", StringName(id)) as Control).get_global_rect().grow(-1.0))
	for i in range(rects.size()):
		for j in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j]):
				return false
	return true


func open_reaper_tree(size: Vector2i) -> Control:
	root.size = size
	session.selected_character = 1
	session.set_ultimate(1, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	var select: Control = current_scene
	(select.get("skill_tree_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(4)
	return select.get("skill_tree_modal")


func _test_tree_ui() -> void:
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	Input.use_accumulated_input = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		gp.get_profile().economy.credit_units(character_id, 10 * POINT_UNITS)
	gl.set_locale_now("en")
	var dialog: Control = await open_reaper_tree(Vector2i(1280, 720))
	check(dialog != null and dialog.visible and String(dialog.get("character_id")) == "desert_reaper",
		"the Skill Tree opens from Character Select on the Reaper tree")
	var order: Array = dialog.get("node_order")
	check(order.size() == 10 and order[9] == NODE and order[5] == WARDEN_NODE, "the graph lists ten nodes; Phantom Executioner last")
	await frames(4)
	check(no_overlap(dialog), "1280x720: no node overlaps another")
	var titan_button := dialog.call("node_button", TITAN) as Button
	var phantom_button := dialog.call("node_button", NODE) as Button
	check(titan_button != null and phantom_button != null and is_equal_approx(titan_button.get_global_rect().position.y,
		phantom_button.get_global_rect().position.y) and phantom_button.get_global_rect().position.x > titan_button.get_global_rect().end.x,
		"drawn in the Titan Scythe row, to its right")
	var edge := false
	for item: Array in dialog.get("_edges"):
		edge = edge or (StringName(item[0]) == WEAPON and StringName(item[1]) == NODE)
	check(edge, "a connector from Weapon Damage (its only prerequisite)")
	titan_button.grab_focus()
	await frames(2)
	await tap_key(KEY_RIGHT)
	check(root.gui_get_focus_owner() == phantom_button and phantom_button.focus_mode == Control.FOCUS_ALL,
		"keyboard Right from Titan Scythe focuses Phantom Executioner")
	check(state_of(dialog, NODE) == "Locked: 8 SP", "locked behind Weapon Damage I, priced 8 SP")
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var base := String(Effect.call("base_text", PHANTOM))
	check(String((dialog.get("detail_kind") as Label).text) == "Passive"
		and String((dialog.get("detail_effect") as Label).text).contains(base)
		and String((dialog.get("detail_effect") as Label).text).contains("hooded phantom"),
		"the detail names the kind, the description and the exact base form")
	check(String((dialog.get("detail_requires") as Label).text).contains("Weapon Damage"), "the detail names the prerequisite")
	var icon_script: Script = load(ICON_SCRIPT)
	check((dialog.get("detail_icon") as TextureRect).texture == icon_script.call("texture", PHANTOM)
		and (phantom_button.find_child("Icon", true, false) as TextureRect).texture == icon_script.call("texture", PHANTOM),
		"node and detail show the Phantom Executioner pixel icon")
	# Weapon Damage I with real keys.
	(dialog.call("node_button", WEAPON) as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(await wait_armed(dialog), "the purchase dialog armed after its real delay")
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	await frames(2)
	check(reaper_points() == 9 and state_of(dialog, NODE) == "Available: 8 SP", "Weapon Damage I bought; the node is available")
	if bool(dialog.call("is_purchase_open")):
		await tap_key(KEY_ESCAPE)
	# The graph may rebuild after a purchase: always ask for the live button.
	phantom_button = dialog.call("node_button", NODE) as Button
	phantom_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	var purchase: Control = dialog.get("purchase_modal")
	check(bool(dialog.call("is_purchase_open")) and not bool(purchase.call("is_armed")) and reaper_points() == 9,
		"Enter opens the ONE purchase dialog; not armed yet, nothing bought")
	check(String((purchase.get("confirm_button") as Button).text) == "Unlock for 8 SP"
		and String((purchase.get("effect_label") as Label).text).contains("hooded phantom"), "a one-time unlock for 8 SP naming the passive")
	check(await wait_armed(dialog), "armed after its real delay")
	var requests_before := int(purchase.get("purchase_requests"))
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	await frames(2)
	check(int(purchase.get("purchase_requests")) == requests_before + 1 and reaper_points() == 1
		and PassiveRules.is_owned(gp.get_profile(), PHANTOM), "Right + Enter buys it with 8 Reaper SP (one request)")
	check(int(gp.get_wallet_view(GUN).points) == 10 and int(gp.get_wallet_view(SCATTER).points) == 10, "nobody else paid")
	if bool(dialog.call("is_purchase_open")):
		await tap_key(KEY_ESCAPE)
	check(state_of(dialog, NODE) == "Owned" and gp.get_run_passives(REAPER).is_empty(), "the node reads Owned; nothing equipped")
	check(bool(gp.equip_passive(SCATTER, 0, PHANTOM).ok), "the Scattergunner equips it")
	(dialog.get("respec_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_confirming")) and String((dialog.get("confirm_text") as Label).text).contains("Phantom Executioner"),
		"the respec confirmation names the removed passive")
	await tap_key(KEY_LEFT)
	await tap_key(KEY_ENTER)
	check(reaper_points() == 10 and not PassiveRules.is_owned(gp.get_profile(), PHANTOM) and gp.get_run_passives(SCATTER).is_empty(),
		"the respec refunds exactly 9 and unequips it everywhere")
	check(state_of(dialog, NODE) == "Locked: 8 SP", "locked again until Weapon Damage I")
	await tap_key(KEY_ESCAPE)
	# Compact 640x480: same graph, no overlap, the node reachable and scrolled into view.
	var compact: Control = await open_reaper_tree(Vector2i(640, 480))
	check(compact != null and compact.visible and bool(compact.get("compact")), "640x480 opens the compact Skill Tree")
	await frames(4)
	check(no_overlap(compact), "640x480: no node overlaps another")
	(compact.call("node_button", TITAN) as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_RIGHT)
	await frames(4)
	var compact_button := compact.call("node_button", NODE) as Button
	var scroll: ScrollContainer = compact.get("tree_scroll")
	check(root.gui_get_focus_owner() == compact_button and scroll.get_global_rect().grow(1.0).encloses(compact_button.get_global_rect()),
		"640x480: keyboard Right reaches it and the scroll keeps it fully in view")
	await tap_key(KEY_ESCAPE)
	root.size = Vector2i(1280, 720)
	gp.end_debug_lease()
	gp.begin_debug_lease()
