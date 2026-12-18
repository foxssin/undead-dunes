extends SceneTree

# ---------------------------------------------------------------------------
# CARRION SWARM (docs/PASSIVES.md "Carrion Swarm", docs/ARCHITECTURE.md
# "Passives"): the achievement passive carrion_swarm on REAL profile
# structures, the REAL GameProgress service, the REAL UpgradeState card and
# the REAL PassiveController / CarrionSwarmEffect / CarrionSwarmView on a bare
# physics stage. Headless; import the project first.
#
#   rules        exact numbers and pure helpers (7 s, 9 m, 65 damage, 3 / 5
#                birds, 1 / 3 distinct targets, 0.65 s second wave, the
#                approach fan, bounded seeds, dive / climb), the capsule wider
#                than the wall margin, pooled view and code-generated art
#   catalog      PassiveCatalog entry (achievement origin Grounded, no tree
#                node, Offensive, icon, card), the empty node id never maps
#                to a passive, unchanged trees, card, icon, SoundBank cues,
#                EN/DE/PL messages
#   progression  not owned before Grounded; earned through REAL run facts (24
#                kills are not enough, the 25th earns it) and owned at once;
#                equipped by every character, three slots, no duplicates; the
#                tree respec and the shared respec refund exactly what was
#                paid and keep it equipped; the frozen build; an existing
#                save that already holds Grounded owns it; codec round trip
#   cards        one level-up card, equipped only, 3 cumulative ranks, the
#                first rank is one of the five families, build-full refusal,
#                level-up rows from the rules, base text
#   model        the real controller on a stage: exact wave / second-wave
#                boundaries at 30 / 60 / 120 Hz, group choice with spread
#                approach angles and offset times, range / level / visibility
#                / WORLD line / phase gate negatives, PASSIVE attribution, the
#                per-bird distinct cap on a shared elite, rank II pierce, a
#                refused hit, a kill counted once, sound
#   walls        THIN WALL: a protected enemy 0.42 m behind a 0.1 m wall the
#                swept capsule reaches over is never struck at 30 / 60 / 120
#                Hz; a SIDE WALL along the path likewise, while the open side
#                is still struck; no bird beyond the wall; every struck point
#                has a clear WORLD line (the test's own rays); drawn birds and
#                shadows are the effect's authoritative positions every step;
#                query / ray budgets
#   lifecycle    pause freezes (no catch-up), a dry wave is consumed (no
#                deferred burst, no second wave), travel drops birds in
#                flight and the pending second wave (rank + countdown kept),
#                RESULT closes (also from inside a hit), HUD and snapshot
#
# Summary: "CARRION SWARM checks=N failures=M sections=K/7"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/carrion_swarm.gd
#
# The PassiveController, the effect and the effect-text / icon / SoundBank /
# UpgradePresentation scripts are loaded at RUNTIME after startup (never
# preloaded): they name autoload-backed helpers (LocText, SoundBank).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/carrion_swarm_rules.gd")
const View := preload("res://scripts/passives/carrion_swarm_view.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Target := preload("res://tests/fixtures/carrion_swarm_target.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const CONTROLLER_SCRIPT := "res://scripts/passives/passive_controller.gd"
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const SOUND_BANK_SCRIPT := "res://scripts/audio/sound_bank.gd"
const PRESENTATION_SCRIPT := "res://scripts/upgrades/upgrade_presentation.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"rules": 27, "catalog": 22, "progression": 20, "cards": 16, "model": 31, "walls": 24,
	"lifecycle": 18}
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CARRION := &"carrion_swarm"
const PHANTOM := &"phantom_executioner"
const WARDEN := &"warden_blades"
const GROUNDED := &"carrion_vultures_defeated_25"
const WALK := &"desert_reaper.walk_speed"
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const SLOTS := &"shared.passive_slots"
const RUN_FACTS := {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes", "eligible": true}
const POINT_UNITS := 1800
const STEP := 0.05
# The thin wall geometry (metres): the visible enemy, the wall centre and
# thickness, the protected enemy and its body width.
const FRONT_X := 4.0
const WALL_X := 5.0
const WALL_THICKNESS := 0.1
const GUARDED_X := 5.47
const GUARDED_WIDTH := 0.8

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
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
	local = ProfileOwner.local_owner()
	var stamps := _file_stamps()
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
	await _test_progression()
	end_section()
	begin_section("cards")
	_test_cards()
	end_section()
	begin_section("model")
	await _test_model()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	_teardown()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await physics_frame
	print("CARRION SWARM checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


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


func _finish_run(kills: int) -> void:
	# A REAL eligible run that records `kills` genuine Carrion Vulture kills and
	# reaches its result (the only production route to the counter).
	var run: ProgressRun = gp.begin_run(RUN_FACTS.duplicate())
	if run == null:
		return
	for index in range(kills):
		run.record_kill(&"carrion_vulture")
	run.finish({"victory": false, "elapsed": 200.0, "kills": kills, "bosses_defeated": 0})
	await frames(2)


func _setup(rank: int = 0, character_index: int = 1) -> void:
	# A bare stage: a floor (WORLD), a hero with a REAL UpgradeState holding
	# the bound Carrion Swarm card at `rank`, and the REAL controller.
	_teardown()
	stage = Node3D.new()
	stage.name = "CarrionStage"
	root.add_child(stage)
	add_box(Vector3(0.0, -0.5, 0.0), Vector3(80.0, 1.0, 80.0))
	var hero_script := GDScript.new()
	hero_script.source_code = "extends Node3D\nvar upgrades: Object = null\n"
	hero_script.reload()
	hero = Node3D.new()
	hero.set_script(hero_script)
	hero.name = "CarrionHero"
	stage.add_child(hero)
	hero.global_position = Vector3.ZERO
	var upgrades := _state(character_index)
	upgrades.bind_passives([CARRION])
	for index in range(rank):
		upgrades.apply(Rules.CARD_ID)
	hero.set("upgrades", upgrades)
	flow = RunFlow.new()
	sfx_log.clear()
	pitch_log.clear()
	controller = (load(CONTROLLER_SCRIPT) as Script).new()
	stage.add_child(controller)
	controller.call("setup", flow, hero, [CARRION], _sfx)
	await physics_frame
	await physics_frame


func _teardown() -> void:
	if stage != null and is_instance_valid(stage):
		stage.free()
	stage = null
	hero = null
	controller = null


func effect() -> RefCounted:
	return controller.get("swarm") if controller != null else null


func view() -> Node3D:
	return controller.get("swarm_view") if controller != null else null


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


func add_target(at: Vector3, start_health: float = 1.0e6, width: float = 0.3) -> StaticBody3D:
	var body: StaticBody3D = Target.new(start_health)
	# The fixture's own box (its first child); `width` widens the body (a
	# broad enemy the bird's capsule can graze).
	((body.get_child(0) as CollisionShape3D).shape as BoxShape3D).size = Vector3(width, 1.8, width)
	stage.add_child(body)
	body.global_position = at
	return body


func run_for(seconds: float, step: float = STEP) -> void:
	# Real physics frames, one controller step of exactly `step` each.
	for index in range(int(ceilf(seconds / step - 0.0001))):
		await physics_frame
		controller.call("advance", step)


func run_until(until: float, step: float = STEP, each: Callable = Callable()) -> void:
	# Steps of exactly `step` until the effect's ACTIVE clock reaches `until`
	# (bounded); `each` runs after every step.
	var limit := int(ceilf(until / step)) + 8
	for index in range(limit):
		if float(effect().clock) >= until - 1.0e-9:
			return
		await physics_frame
		controller.call("advance", step)
		if each.is_valid():
			each.call()


func hits(body: Node) -> int:
	return int(body.get("hits_taken")) if body != null and is_instance_valid(body) else 0


func passive_only(body: Node) -> bool:
	# Every recorded hit was 65 through DamageSource.PASSIVE.
	for kind: int in body.get("kinds"):
		if kind != DamageSource.PASSIVE:
			return false
	for amount: float in body.get("amounts"):
		if not is_equal_approx(amount, Rules.DAMAGE):
			return false
	return true


func per_bird(entries: Array) -> Dictionary:
	# {"wave:bird": [struck instance ids in order]} from a hit log.
	var result := {}
	for entry: Dictionary in entries:
		var key := "%d:%d" % [int(entry.wave), int(entry.bird)]
		if not result.has(key):
			result[key] = []
		(result[key] as Array).append(int(entry.key))
	return result


func distinct_per_bird(entries: Array, cap: int) -> bool:
	# No bird struck the same enemy twice nor more than `cap` enemies.
	var birds := per_bird(entries)
	for key: String in birds:
		var keys: Array = birds[key]
		var seen := {}
		for id: int in keys:
			if seen.has(id):
				return false
			seen[id] = true
		if keys.size() > cap:
			return false
	return true


func most_per_bird(entries: Array) -> int:
	var most := 0
	var birds := per_bird(entries)
	for key: String in birds:
		most = maxi(most, (birds[key] as Array).size())
	return most


func all_hits_clear() -> bool:
	# The test's OWN WORLD ray from every logged struck point to its enemy aim.
	var space := hero.get_world_3d().direct_space_state
	for entry: Dictionary in effect().call("hit_log"):
		var at: Vector3 = entry.at
		var aim: Vector3 = entry.enemy_aim
		if at.distance_to(aim) <= 0.001:
			continue
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(at, aim, 1)).is_empty():
			return false
	return true


func drawn_matches() -> bool:
	# Every flying (not waiting) bird is drawn exactly at the effect's
	# authoritative position of this step with its shadow on the floor below;
	# nothing else is drawn.
	var drawn := {}
	for record: Dictionary in view().call("drawn_birds"):
		drawn[int(record.slot)] = record
	var flying := 0
	for bird: Dictionary in effect().call("active_birds"):
		var slot := int(bird.slot)
		if int(bird.phase) == Rules.PHASE_WAIT:
			if drawn.has(slot):
				return false
			continue
		flying += 1
		if not drawn.has(slot):
			return false
		var record: Dictionary = drawn[slot]
		var at: Vector3 = bird.position
		var shadow: Vector3 = record.shadow
		if (record.position as Vector3).distance_to(at) > 0.0001 or not bool(record.shadow_visible) \
				or absf(shadow.x - at.x) > 0.0001 or absf(shadow.z - at.z) > 0.0001 \
				or absf(shadow.y - (float(bird.floor_y) + View.SHADOW_LIFT)) > 0.0001:
			return false
	return drawn.size() == flying


func count_color(image: Image, color: Color) -> int:
	var count := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var texel := image.get_pixel(x, y)
			if absf(texel.r - color.r) <= 1.5 / 255.0 and absf(texel.g - color.g) <= 1.5 / 255.0 \
					and absf(texel.b - color.b) <= 1.5 / 255.0 and texel.a > 0.5:
				count += 1
	return count


func opaque(image: Image, max_row: int = -1) -> int:
	var count := 0
	var rows := image.get_height() if max_row < 0 else mini(max_row, image.get_height())
	for y in range(rows):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.0:
				count += 1
	return count


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(Rules.ID == CARRION and Rules.CARD_ID == CARRION and Rules.ACHIEVEMENT == GROUNDED and Rules.MAX_RANK == 3,
		"ids, the Grounded origin and three run ranks")
	check(Rules.INTERVAL == 7.0 and Rules.RANGE == 9.0 and Rules.DAMAGE == 65.0 and Rules.SECOND_WAVE_DELAY == 0.65,
		"a wave every 7 s within 9 m, 65 per bird, the second wave 0.65 s later")
	var birds: Array[int] = []
	var targets: Array[int] = []
	var waves: Array[int] = []
	for rank in range(4):
		birds.append(Rules.birds_per_wave(rank))
		targets.append(Rules.targets_per_bird(rank))
		waves.append(Rules.waves_per_volley(rank))
	check(birds == [3, 5, 5, 5], "birds per wave: 3, rank I 5 (cumulative)")
	check(targets == [1, 1, 3, 3], "distinct targets per bird: 1, rank II 3")
	check(waves == [1, 1, 1, 2], "waves per volley: rank III two")
	check(Rules.clamp_rank(-2) == 0 and Rules.clamp_rank(9) == 3 and Rules.birds_per_wave(9) == 5
		and Rules.waves_per_volley(-1) == 1, "ranks are clamped")
	check(Rules.bird_delay(0) == 0.0 and is_equal_approx(Rules.bird_delay(2), 2.0 * Rules.BIRD_STAGGER)
		and Rules.bird_delay(-3) == 0.0 and Rules.BIRD_STAGGER > 0.0, "offset launch times inside a wave")
	var fan: Array[Vector3] = []
	for index in range(3):
		fan.append(Rules.approach_direction(Vector3(2.0, 0.0, 0.0), index, 3))
	check(fan[1].is_equal_approx(Vector3.RIGHT) and absf(rad_to_deg(fan[0].angle_to(fan[1])) - Rules.SPREAD_DEGREES) < 0.01
		and absf(rad_to_deg(fan[1].angle_to(fan[2])) - Rules.SPREAD_DEGREES) < 0.01
		and absf(rad_to_deg(fan[0].angle_to(fan[2])) - 2.0 * Rules.SPREAD_DEGREES) < 0.01,
		"spread approach angles: a fan 26 degrees apart centred on the group")
	check(Rules.approach_direction(Vector3.ZERO, 0, 1).is_equal_approx(Vector3.RIGHT)
		and absf(Rules.approach_direction(Vector3(0.0, 5.0, 3.0), 0, 1).y) < 0.000001, "flat directions; a degenerate base uses +X")
	var seeds := Rules.seed_indices(5)
	var many := Rules.seed_indices(240)
	var increasing := true
	for index in range(1, many.size()):
		increasing = increasing and many[index] > many[index - 1]
	check(seeds == PackedInt32Array([0, 1, 2, 3, 4]) and many.size() == Rules.CLUSTER_SEEDS and many[0] == 0 and increasing
		and many[many.size() - 1] < 240 and Rules.seed_indices(0).is_empty(), "bounded cluster seeds, the nearest always included")
	check(Rules.nearer_first({"distance": 2.0, "key": 9}, {"distance": 3.0, "key": 1})
		and not Rules.nearer_first({"distance": 3.0, "key": 1}, {"distance": 2.0, "key": 9})
		and Rules.nearer_first({"distance": 2.0, "key": 4}, {"distance": 2.0, "key": 9}), "nearest first, then the smaller id")
	check(Rules.better_cluster({"count": 4, "distance": 8.0, "key": 1}, {"count": 3, "distance": 1.0, "key": 2})
		and Rules.better_cluster({"count": 3, "distance": 1.0, "key": 5}, {"count": 3, "distance": 2.0, "key": 1}),
		"the group: most members, then the nearer seed")
	var sky := Vector3(0.0, 5.0, 0.0)
	var entry := Vector3(2.0, 0.9, 0.0)
	var middle := Rules.descent_point(sky, entry, 0.5)
	check(Rules.descent_point(sky, entry, 0.0).is_equal_approx(sky) and Rules.descent_point(sky, entry, 1.0).is_equal_approx(entry)
		and middle.y < sky.y and middle.y > entry.y and is_equal_approx(middle.x, 1.0), "the dive from the sky onto the entry")
	var from := Vector3(1.0, 0.9, 0.0)
	check(Rules.climb_point(from, Vector3.RIGHT, 1.0, true).x == from.x
		and is_equal_approx(Rules.climb_point(from, Vector3.RIGHT, 1.0, false).x, from.x + Rules.CLIMB_FORWARD)
		and is_equal_approx(Rules.climb_point(from, Vector3.RIGHT, 1.0, true).y, from.y + Rules.CLIMB_HEIGHT),
		"a bird stopped by a wall climbs straight up (never through it)")
	check(int(Rules.rank_effect(3).volley_hits) == 30 and int(Rules.rank_effect(0).volley_hits) == 3
		and int(Rules.rank_effect(2).targets) == 3, "volley strikes: base 3, max 5 x 3 x 2 = 30")
	check(Rules.MAX_BIRDS == 2 * Rules.RANK_ONE_BIRDS and Rules.MAX_STEP == 0.05 and Rules.PIERCE_TARGETS == 3,
		"two full rank III waves fit the bird pool; 1/20 s step clamp")
	check(Rules.BIRD_RADIUS > Rules.WALL_MARGIN and Rules.CONTACT_SAME_POINT > 0.0 and Rules.CONTACT_SAME_POINT < 0.01,
		"the swept capsule is wider than the wall margin, so every strike needs its own contact line")
	# Code-generated pixel art.
	var sheet := View.bird_sheet()
	check(View.FRAMES == 5 and sheet.get_width() == View.FRAME_W * View.FRAMES and sheet.get_height() == View.FRAME_H,
		"one 5 x (24 x 20) vulture sheet")
	var images: Array[Image] = []
	var all_drawn := true
	for frame in range(View.FRAMES):
		images.append(View.bird_frame(frame))
		all_drawn = all_drawn and opaque(images[frame]) >= 40
	var distinct := true
	for a in range(View.FRAMES):
		for b in range(a + 1, View.FRAMES):
			distinct = distinct and images[a].get_data() != images[b].get_data()
	check(all_drawn and distinct, "five distinct, fully drawn frames")
	check(opaque(images[View.FRAME_UP], 5) > opaque(images[View.FRAME_DOWN], 5),
		"the wings flap: raised in the up frame, lowered in the down frame")
	var mid := images[View.FRAME_MID]
	check(count_color(mid, View.SPECTRAL) > 0 and count_color(mid, View.BONE) > 0 and count_color(mid, View.EYE) > 0
		and count_color(mid, View.CONTOUR) > 0, "undead palette: spectral rim, bone skull, ember eye, dark contour")
	check(count_color(images[View.FRAME_STRIKE], View.TALON) > count_color(mid, View.TALON), "talons reach forward in the strike frame")
	var shadow := View.shadow_image()
	var feathers := View.feather_sheet_image()
	check(shadow.get_size() == Vector2i(View.SHADOW_W, View.SHADOW_H) and opaque(shadow) > 40
		and feathers.get_size() == Vector2i(View.FEATHER_SIZE * View.FEATHER_FRAMES, View.FEATHER_SIZE) and opaque(feathers) > 10,
		"dive shadow and spectral feather art")
	check(View.frame_for(Rules.PHASE_DESCENT, Rules.DESCENT_SECONDS * 0.9, 0) == View.FRAME_DIVE
		and View.frame_for(Rules.PHASE_STRIKE, 0.0, 3) == View.FRAME_STRIKE
		and View.frame_for(Rules.PHASE_DESCENT, 0.0, 0) == View.FLAP_CYCLE[0]
		and View.frame_for(Rules.PHASE_DESCENT, View.FLAP_FRAME_SECONDS * 1.01, 0) == View.FLAP_CYCLE[1],
		"flapping, then the tucked dive, then the strike frame")
	check(is_zero_approx(View.alpha_for(Rules.PHASE_CLIMB, Rules.CLIMB_SECONDS)) and View.alpha_for(Rules.PHASE_STRIKE, 0.1) > 0.9,
		"solid while striking, faded out at the end of the climb")
	var pool: Node3D = View.new()
	root.add_child(pool)
	check(int(pool.call("pool_size")) == Rules.MAX_BIRDS * 2 + View.MAX_FEATHERS and (pool.call("visible_nodes") as Array).is_empty()
		and pool.top_level, "fixed pools (10 birds, 10 shadows, 20 feathers), nothing drawn before a wave")
	var pixel := true
	for node: Node in pool.get_children():
		var sprite := node as Sprite3D
		pixel = pixel and sprite != null and sprite.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST and not sprite.shaded
	check(pixel, "every sprite is unshaded and nearest-filtered (Forward+ and GL Compatibility alike)")
	pool.free()


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	check(PassiveCatalog.has(CARRION) and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids()[5] == CARRION
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_CARRION),
		"the sixth catalog passive, appended after an exact prefix")
	check(PassiveCatalog.is_automatic(CARRION) and not PassiveCatalog.is_trait(CARRION)
		and PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES and PassiveCatalog.automatic_ids()[5] == CARRION
		and Contract.ACHIEVEMENT_ORIGIN_PASSIVES.has(CARRION),
		"an achievement grant that is also the sixth AUTOMATIC passive (its own card)")
	check(PassiveCatalog.category(CARRION) == PassiveCatalog.CATEGORY_OFFENSIVE and PassiveCatalog.icon_id(CARRION) == CARRION
		and PassiveCatalog.upgrade_id(CARRION) == CARRION and PassiveCatalog.display_name(CARRION) == "king.carrion_swarm"
		and _en(PassiveCatalog.display_name(CARRION)) == "Carrion Swarm",
		"Offensive, own icon, own card, name")
	# The catalog stores neutral keys; the English (en.po) is checked.
	var description_en := _en(PassiveCatalog.description(CARRION))
	check(description_en.contains("vultures") and description_en.contains("every character"),
		"the description says what it does and who can use it")
	var origin := PassiveCatalog.origin(CARRION)
	check(origin == PassiveCatalog.achievement_origin(GROUNDED) and Origins.is_complete(origin)
		and PassiveCatalog.origin_kind(CARRION) == PassiveCatalog.ORIGIN_ACHIEVEMENT and PassiveCatalog.origin_achievement(CARRION) == GROUNDED
		and PassiveCatalog.origin_node(CARRION) == &"" and PassiveCatalog.origin_character(CARRION) == &"",
		"a complete achievement origin (Grounded): no node, no character")
	check(PassiveCatalog.passive_of_node(&"") == PassiveCatalog.NONE and PassiveCatalog.passive_of_node(GROUNDED) == PassiveCatalog.NONE
		and PassiveCatalog.passive_of_node(Contract.PHANTOM_NODE) == PHANTOM and PassiveCatalog.passive_of_node(WARDEN_NODE) == WARDEN,
		"the empty id and an achievement id map to no passive; real nodes still map")
	var listed := false
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		for node: Dictionary in TreeCatalog.passive_nodes_for(character_id):
			listed = listed or StringName(node.get("passive", &"")) == CARRION
	check(not listed, "no skill tree sells it")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(TreeCatalog.all_nodes_for(character_id).size() == int(Contract.ALL_NODE_COUNTS[character_id])
			and TreeCatalog.full_tree_cost(character_id) == int(Contract.FULL_TREE_COSTS[character_id]),
			"%s: tree nodes and cost unchanged" % character_id)
	# Callers pass the achievement's display name KEY (the catalog's "combat.grounded").
	var described := Origins.describe(null, origin, "combat.grounded")
	check(int(described.cost) == 0 and String(described.origin_name) == "combat.grounded"
		and _en(described.origin_name) == "Grounded"
		and StringName(described.lost_on) == Origins.LOST_ON_NOTHING and not bool(described.owned),
		"no price, named Grounded, nothing removes it")
	var card := UpgradeCatalog.passive_card(CARRION)
	check(card != null and card.id == CARRION and card.max_rank == 3 and card.passive_id == CARRION and card.is_passive_card()
		and card.rank_values.is_empty() and card.character_tags == PackedStringArray(["*"]), "one passive card, max rank 3, any character")
	check(UpgradeCatalog.get_definition(CARRION) == card and UpgradeCatalog.validate().is_empty()
		and UpgradeCatalog.passive_cards().size() == Contract.AUTOMATIC_COUNT and UpgradeCatalog.passive_cards()[5] == card,
		"the catalog validates; the card is appended sixth (one card per AUTOMATIC passive)")
	# CHANGED CONTRACT (risk traits): the CATALOG grew past the cards. Card
	# count (6, Carrion Swarm last) and catalog count (9) are separate exact
	# expectations; Carrion Swarm stays the only AUTOMATIC achievement grant.
	# CHANGED CONTRACT (combat traits): twelve catalog entries against the
	# same six cards; the six entries after Carrion Swarm are cardless traits.
	# CHANGED CONTRACT (recovery traits): fifteen catalog entries against the
	# same six cards; the nine entries after Carrion Swarm are cardless traits.
	# CHANGED CONTRACT (fortune traits): eighteen catalog entries against the
	# same six cards; the twelve entries after Carrion Swarm are cardless
	# traits, the first nine of them unchanged.
	# CHANGED CONTRACT (survival traits): twenty-one catalog entries against the
	# same six cards; the fifteen entries after Carrion Swarm are cardless
	# traits, the first twelve of them unchanged.
	check(UpgradeCatalog.passive_cards().back() == card and PassiveCatalog.ids().size() == Contract.CATALOG_COUNT
		and Contract.CATALOG_COUNT == 21 and Contract.AUTOMATIC_COUNT == 6 and UpgradeCatalog.passive_cards().size() == 6
		and PassiveCatalog.ids().slice(Contract.AUTOMATIC_COUNT) == Contract.TRAIT_PASSIVES
		and Contract.TRAIT_PASSIVES.size() == 15
		and Contract.has_prefix(Contract.TRAIT_PASSIVES, Contract.TRAITS_BEFORE_FORTUNE_TRAITS)
		and Contract.has_prefix(Contract.TRAIT_PASSIVES, Contract.TRAITS_BEFORE_SURVIVAL_TRAITS),
		"six cards (Carrion Swarm last) against twenty-one catalog entries; the fifteen after it are cardless traits")
	var automatic_grants: Array[StringName] = []
	for passive_id: StringName in Contract.ACHIEVEMENT_ORIGIN_PASSIVES:
		if PassiveCatalog.is_automatic(passive_id):
			automatic_grants.append(passive_id)
	check(automatic_grants == Contract.ACHIEVEMENT_AUTOMATIC_PASSIVES and automatic_grants == [CARRION],
		"of the achievement grants only Carrion Swarm has a card")
	for index in range(CHARACTERS.count()):
		var ids: Array[StringName] = []
		for upgrade in UpgradeCatalog.for_character(CHARACTERS.get_definition(index).id):
			ids.append(upgrade.id)
		check(not ids.has(CARRION), "%s: never in the base pool" % CHARACTERS.get_definition(index).id)
	var icon_script: Script = load(ICON_SCRIPT)
	var rows: Array = (icon_script.get_script_constant_map().get("MAPS", {}) as Dictionary).get(CARRION, [])
	var well_formed := rows.size() == 12
	for row: Variant in rows:
		well_formed = well_formed and String(row).length() == 12
	check(well_formed, "a 12 x 12 pixel icon map")
	var texture: Texture2D = icon_script.call("texture", CARRION)
	var data := texture.get_image().get_data() if texture != null else PackedByteArray()
	check(texture != null and data != (icon_script.call("texture", PHANTOM) as Texture2D).get_image().get_data()
		and data != (icon_script.call("texture", WARDEN) as Texture2D).get_image().get_data()
		and data != (icon_script.call("texture", &"node") as Texture2D).get_image().get_data(), "the icon is its own art")
	var bank: Script = load(SOUND_BANK_SCRIPT)
	check(bool(bank.call("has_sfx", Rules.CRY_SFX)) and bool(bank.call("has_sfx", Rules.REND_SFX)), "carrion_cry and carrion_rend exist")
	var cues: Dictionary = bank.get_script_constant_map().get("SFX", {})
	var cry: Dictionary = cues.get(Rules.CRY_SFX, {})
	var rend: Dictionary = cues.get(Rules.REND_SFX, {})
	check(int(cry.get("max_voices", 0)) == 1 and int(rend.get("max_voices", 0)) == 1 and not bool(cry.get("steal", true))
		and not bool(rend.get("steal_pool", true)) and not bool(cry.get("steal_pool", true)) and bool(cry.get("gameplay", false))
		and float(cry.get("min_interval", 0.0)) < Rules.SECOND_WAVE_DELAY, "capped one-voice cues that never steal; the second-wave cry still fits")
	var slash: Dictionary = cues.get(&"phantom_slash", {})
	check(StringName(cry.get("group", &"")) != StringName(rend.get("group", &"")) and (cry.get("layers", []) as Array).size() >= 3
		and (rend.get("layers", []) as Array).size() >= 3 and cry.get("layers", []) != slash.get("layers", []),
		"own groups and synthesized layers (distinct from the phantom slash)")
	# The catalog and the card store neutral keys: each is an en.po key that
	# DE / PL carry in the same context with the English placeholders. Each
	# English message is the en.po msgstr of such a key.
	var catalogs := _po_catalogs()
	var keys := PackedStringArray([PassiveCatalog.display_name(CARRION), PassiveCatalog.description(CARRION),
		card.display_name, card.description])
	var messages := PackedStringArray(["Vultures per wave: {before} -> {after}",
		"Enemies each vulture rakes: {before} -> {after}, never the same one twice",
		"Waves per swoop: {before} -> {after}, the second {seconds} later",
		"The second wave searches again; no group, no wave",
		"Visible enemies on your level only; walls stop the vultures",
		"Locked: earn the achievement {achievement}"])
	var present := true
	for key in keys:
		for language: String in catalogs:
			present = present and _po_key(catalogs, language, key)
	for message in messages:
		for language: String in catalogs:
			present = present and _po_has(catalogs, language, message)
	check(present, "EN/DE/PL carry every Carrion Swarm message")
	# The catalog's name key carries the exact DE / PL names.
	var name_slot := "\u0004" + PassiveCatalog.display_name(CARRION)
	check(String((catalogs["de"] as Dictionary).get(name_slot, "")) == "Aasschwarm"
		and String((catalogs["pl"] as Dictionary).get(name_slot, "")) == "Rój Padlinożerców",
		"DE / PL translate the name")


# ------------------------------------------------------------ progression --

func _test_progression() -> void:
	var unearned := _rich({GUN: 20})
	check(not PassiveRules.is_owned(unearned, CARRION) and PassiveRules.check_equip(unearned, GUN, 0, CARRION) == PassiveRules.REASON_NOT_OWNED,
		"before Grounded: not owned, equipping refused")
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		gp.get_profile().economy.credit_units(character_id, 20 * POINT_UNITS)
	var refused: Dictionary = gp.equip_passive(GUN, 0, CARRION)
	check(not bool(refused.ok) and StringName(refused.reason) == PassiveRules.REASON_NOT_OWNED and gp.get_run_passives(GUN).is_empty(),
		"the service refuses it before Grounded")
	await _finish_run(24)
	check(not bool(gp.is_achievement_earned(GROUNDED)) and not PassiveRules.is_owned(gp.get_profile(), CARRION),
		"24 genuine vulture kills: not earned, not owned")
	await _finish_run(1)
	check(bool(gp.is_achievement_earned(GROUNDED)) and PassiveRules.is_owned(gp.get_profile(), CARRION),
		"the 25th kill (a second real run) earns Grounded: owned at once")
	check(PassiveRules.run_loadout(gp.get_profile(), GUN).is_empty(), "earning it equips nothing")
	var known: Array = gp.get_passive_loadout_view(GUN).known
	var entry: Dictionary = known[5] if known.size() > 5 else {}
	check(known.size() == Contract.CATALOG_COUNT and StringName(entry.get("id", &"")) == CARRION and bool(entry.get("owned", false)),
		"the loadout view lists it owned (sixth)")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(bool(gp.equip_passive(character_id, 0, CARRION).ok) and gp.get_run_passives(character_id) == [CARRION],
			"%s equips it in the free slot" % character_id)
	# Three slots, Warden Blades beside it, never twice.
	var slots_paid := 0
	var slots_ok := true
	for index in range(2):
		var quote: Dictionary = gp.get_purchase_quote(&"shared", GUN, SLOTS)
		slots_ok = slots_ok and bool(gp.purchase_shared_node(GUN, SLOTS, int(quote.target_rank), int(quote.cost)).ok)
		slots_paid += int(quote.cost)
	check(slots_ok and slots_paid > 0 and PassiveRules.slot_capacity(gp.get_profile()) == Contract.MAX_SLOTS, "Passive Slots III: three slots")
	var tree_paid := 0
	var tree_ok := true
	for node_id: StringName in [WALK, WARDEN_NODE]:
		var quote: Dictionary = gp.get_purchase_quote(&"character", REAPER, node_id)
		tree_ok = tree_ok and bool(gp.purchase_skill_node(REAPER, node_id, int(quote.target_rank), int(quote.cost)).ok)
		tree_paid += int(quote.cost)
	check(tree_ok and bool(gp.equip_passive(GUN, 1, WARDEN).ok) and gp.get_run_passives(GUN) == [CARRION, WARDEN],
		"Warden Blades bought in the Reaper tree, equipped beside it")
	var duplicate: Dictionary = gp.equip_passive(GUN, 2, CARRION)
	check(not bool(duplicate.ok) and StringName(duplicate.reason) == PassiveRules.REASON_ALREADY_EQUIPPED, "never twice per character")
	check(PassiveRules.check_equip(gp.get_profile(), GUN, 3, CARRION) == PassiveRules.REASON_SLOT_LOCKED, "no fourth slot")
	var build: RefCounted = gp.capture_run_build(GUN)
	check(build != null and build.call("equipped_passives") == [CARRION, WARDEN], "the frozen build carries both passives")
	# Both respecs refund exactly what was paid and keep Carrion Swarm.
	var tree_reset: Dictionary = gp.respec_skill_tree(REAPER)
	check(bool(tree_reset.ok) and int(tree_reset.refund) == tree_paid and gp.get_run_passives(GUN) == [CARRION]
		and gp.get_run_passives(REAPER) == [CARRION] and PassiveRules.is_owned(gp.get_profile(), CARRION),
		"the tree respec refunds exactly %d; Carrion Swarm stays owned and equipped" % tree_paid)
	var shared_reset: Dictionary = gp.respec_shared()
	check(bool(shared_reset.ok) and int(shared_reset.total) == slots_paid
		and PassiveRules.slot_capacity(gp.get_profile()) == Contract.BASE_SLOTS and gp.get_run_passives(GUN) == [CARRION]
		and PassiveRules.is_owned(gp.get_profile(), CARRION), "the shared respec refunds exactly %d; Carrion Swarm stays" % slots_paid)
	check(build.call("equipped_passives") == [CARRION, WARDEN], "an already frozen build is unchanged by the respecs")
	# An existing save that already holds Grounded owns it at once.
	var older := _rich({SCATTER: 5})
	older.grant_achievement(GROUNDED)
	older.revision = 1
	var store := MemoryProfileStore.new(local)
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(older)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(bool(gp.is_achievement_earned(GROUNDED)) and PassiveRules.is_owned(gp.get_profile(), CARRION)
		and gp.get_run_passives(SCATTER).is_empty(), "a save that already earned Grounded owns it (no migration), nothing equipped")
	check(bool(gp.equip_passive(SCATTER, 0, CARRION).ok), "the Scattergunner equips it")
	var text := ProfileCodec.encode(gp.get_profile())
	var loaded := _decode(text)
	check(loaded != null and PassiveRules.is_owned(loaded, CARRION) and PassiveRules.run_loadout(loaded, SCATTER) == [CARRION]
		and ProfileCodec.encode(loaded) == text, "the codec round trip keeps ownership and loadout byte-identically")
	gp.end_debug_lease()
	gp.begin_debug_lease()


# ------------------------------------------------------------------ cards --

func _test_cards() -> void:
	var unequipped := _state(1)
	check(unequipped.check_rank_up(CARRION) == UpgradeState.REASON_NOT_IN_POOL and unequipped.passive_rank(CARRION) == 0,
		"never offered unequipped")
	var state := _state(0)
	var size := state.pool.size()
	check(state.bind_passives([CARRION, CARRION, &"junk"]) and state.pool.size() == size + 1, "binding adds the card once")
	check(not state.bind_passives([CARRION]), "binding happens once per run")
	check(state.passive_rank(CARRION) == 0 and state.get_selected_count() == 0, "equipped: base form from the start, no build slot")
	check(state.apply(CARRION) and state.passive_rank(CARRION) == 1 and state.get_selected_count() == 1, "rank I takes one of the five")
	check(state.apply(CARRION) and state.apply(CARRION) and state.passive_rank(CARRION) == 3 and state.get_selected_count() == 1,
		"ranks II and III take no further slot")
	check(not state.apply(CARRION) and state.check_rank_up(CARRION) == UpgradeState.REASON_MAXED, "no rank IV")
	var both := _state(2)
	check(both.bind_passives([PHANTOM, CARRION]) and both.apply(PHANTOM) and both.apply(CARRION) and both.get_selected_count() == 2,
		"two equipped passives: one family each (no duplicate reward)")
	var full := _state(1)
	full.bind_passives([CARRION])
	var families := 0
	for definition in UpgradeCatalog.for_character(CHARACTERS.get_definition(1).id):
		if families >= UpgradeState.MAX_SELECTED_SKILLS:
			break
		if full.check_rank_up(definition.id) == UpgradeState.OK_REASON and full.apply(definition.id):
			families += 1
	check(families == UpgradeState.MAX_SELECTED_SKILLS and full.check_rank_up(CARRION) == UpgradeState.REASON_BUILD_FULL,
		"a full five-skill build refuses the first Carrion Swarm rank")
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var presentation: Script = load(PRESENTATION_SCRIPT)
	var first: Array = presentation.call("passive_rows", CARRION, 0)
	var keys := first.map(func(row: Dictionary) -> StringName: return StringName(row.key))
	var birds_row: Dictionary = first[keys.find(&"swarm_birds")] if keys.has(&"swarm_birds") else {}
	check(String(birds_row.get("text", "")) == "Vultures per wave: 3 -> 5" and float(birds_row.get("before", 0.0)) == 3.0
		and float(birds_row.get("after", 0.0)) == 5.0 and not keys.has(&"swarm_pierce"), "rank I: 3 -> 5 vultures")
	var second: Array = presentation.call("passive_rows", CARRION, 1)
	check(String((second[0] as Dictionary).text) == "Enemies each vulture rakes: 1 -> 3, never the same one twice"
		and float((second[0] as Dictionary).after) == 3.0, "rank II: each vulture rakes up to 3 distinct enemies")
	var third: Array = presentation.call("passive_rows", CARRION, 2)
	check(String((third[0] as Dictionary).text) == "Waves per swoop: 1 -> 2, the second 0.65s later"
		and StringName((third[1] as Dictionary).key) == &"swarm_second_search", "rank III: a second full wave 0.65 s later, its own search")
	var general := true
	for rows: Array in [first, second, third]:
		var row_keys := rows.map(func(row: Dictionary) -> StringName: return StringName(row.key))
		general = general and row_keys.has(&"swarm_rules") and row_keys.has(&"swarm_parity")
	check(general, "every rank names the visibility / wall rule and the character parity")
	var ranks: Dictionary = Effect.call("upgrade_ranks", CARRION)
	check(int(ranks.max_rank) == 3 and (ranks.ranks as Array).size() == 3, "three run ranks")
	var base := String(Effect.call("base_text", CARRION))
	check(base.contains("every 7 s") and base.contains("3 vultures") and base.contains("within 9 m") and base.contains("65 damage"),
		"the base text names the exact numbers")
	var probe := _state(2)
	probe.bind_passives([CARRION])
	var described: Dictionary = presentation.call("describe", probe, CARRION)
	check(String(described.title) == "CARRION SWARM" and String(described.rank) == "Next rank: 1/3" and bool(described.enabled),
		"the level-up card: title and next rank 1/3")


# ------------------------------------------------------------------ model --

func _test_model() -> void:
	for hz: int in [30, 60, 120]:
		await _timing(hz)
	await _group_choice()
	await _negatives()
	await _shared_elite_and_pierce()
	await _refused_and_kill()
	_teardown()


func _timing(hz: int) -> void:
	# Rank III on one target: both waves of a volley on exact active-time
	# boundaries, the 7 s cadence kept by the carried overshoot.
	await _setup(3)
	var step := 1.0 / float(hz)
	var target := add_target(Vector3(3.0, 0.0, 0.0))
	await physics_frame
	# Sample exactly one whole step before the due time (run_until stops on the
	# first whole step at or past its target, so a half-step target would land
	# on 7 s itself).
	await run_until(Rules.INTERVAL - step, step)
	check(absf(float(effect().clock) - (Rules.INTERVAL - step)) < 0.000001,
		"%d Hz: sampled one whole step before 7 s (%.9f)" % [hz, float(effect().clock)])
	check(int(effect().waves_due) == 0 and hits(target) == 0, "%d Hz: nothing before 7 active seconds" % hz)
	await run_for(step, step)
	check(absf(float(effect().clock) - Rules.INTERVAL) < 0.000001 and int(effect().waves_due) == 1,
		"%d Hz: the very next step reaches 7 s and the first wave is due (clock %.9f, due %d)"
		% [hz, float(effect().clock), int(effect().waves_due)])
	await run_until(Rules.INTERVAL + Rules.SECOND_WAVE_DELAY + 1.0, step)
	var waves: Array = effect().call("wave_log")
	var first := float(waves[0].clock) if waves.size() > 0 else -1.0
	var second := float(waves[1].clock) if waves.size() > 1 else -1.0
	var expected := first + ceilf((Rules.SECOND_WAVE_DELAY - 0.000001) / step) * step
	check(waves.size() == 2 and int(waves[0].kind) == Rules.WAVE_FIRST and absf(first - Rules.INTERVAL) < 0.000001,
		"%d Hz: the first wave exactly at 7 s (%.9f)" % [hz, first])
	check(waves.size() == 2 and int(waves[1].kind) == Rules.WAVE_SECOND and absf(second - expected) < 0.000001
		and second - first >= Rules.SECOND_WAVE_DELAY - 0.000001,
		"%d Hz: the second wave on the first step boundary at or after 0.65 s (%.9f, expected %.9f)" % [hz, second, expected])
	check(hits(target) == 10 and int(effect().birds_launched) == 10 and int(effect().seconds_scheduled) == 1 and passive_only(target)
		and is_equal_approx(float(target.get("damage_taken")), 650.0), "%d Hz: two waves of five birds, 65 each, no duplicate hit" % hz)
	await run_until(2.0 * Rules.INTERVAL + Rules.SECOND_WAVE_DELAY + step, step)
	waves = effect().call("wave_log")
	var third := float(waves[2].clock) if waves.size() > 2 else -1.0
	var fourth := float(waves[3].clock) if waves.size() > 3 else -1.0
	check(waves.size() == 4 and int(effect().waves_due) == 4 and absf(third - 2.0 * Rules.INTERVAL) < 0.000001
		and absf(fourth - (third + ceilf((Rules.SECOND_WAVE_DELAY - 0.000001) / step) * step)) < 0.000001,
		"%d Hz: the next volley exactly 7 s later, its second wave on the same boundary rule" % hz)


func _group_choice() -> void:
	await _setup(0)
	var a := add_target(Vector3(5.6, 0.0, 3.6))
	var b := add_target(Vector3(6.0, 0.0, 3.0))
	var c := add_target(Vector3(6.6, 0.0, 3.4))
	var lone := add_target(Vector3(2.0, 0.0, -2.0))
	await physics_frame
	await run_until(Rules.INTERVAL)
	var waves: Array = effect().call("wave_log")
	var group := [a.get_instance_id(), b.get_instance_id(), c.get_instance_id()]
	var primaries: Array = waves[0].primaries if waves.size() == 1 else []
	var in_group := primaries.size() == 3
	for key: int in primaries:
		in_group = in_group and group.has(key)
	check(waves.size() == 1 and int(waves[0].members) == 3 and (waves[0].focus as Vector3).is_equal_approx(a.global_position),
		"the densest visible group is chosen, seeded at its nearest member (not the nearer lone enemy)")
	check(in_group, "one primary per bird, all inside the group")
	var birds: Array = effect().call("active_birds")
	birds.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x.index) < int(y.index))
	var toward := Vector3(a.global_position.x, 0.0, a.global_position.z).normalized()
	check(birds.size() == 3 and (birds[1].direction as Vector3).is_equal_approx(toward)
		and absf(rad_to_deg((birds[0].direction as Vector3).angle_to(birds[1].direction)) - Rules.SPREAD_DEGREES) < 0.01
		and absf(rad_to_deg((birds[1].direction as Vector3).angle_to(birds[2].direction)) - Rules.SPREAD_DEGREES) < 0.01,
		"spread approach angles centred on the line to the group")
	await run_for(STEP)
	birds = effect().call("active_birds")
	birds.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x.index) < int(y.index))
	check(birds.size() == 3 and int(birds[0].phase) == Rules.PHASE_DESCENT and int(birds[1].phase) == Rules.PHASE_WAIT
		and int(birds[2].phase) == Rules.PHASE_WAIT and drawn_matches(), "offset times: the first dives, the others still wait (not drawn)")
	await run_for(1.0)
	check(hits(a) + hits(b) + hits(c) == 3 and hits(lone) == 0, "three strikes in the group; the lone enemy is untouched")
	check(sfx_log.count(Rules.CRY_SFX) == 1 and is_equal_approx(pitch_log[sfx_log.find(Rules.CRY_SFX)], Rules.CRY_PITCH)
		and int(effect().rend_requests) >= 1 and sfx_log.count(Rules.REND_SFX) == int(effect().rend_requests)
		and int(effect().rend_requests) <= int(effect().hits_confirmed), "one cry per wave, at most one rend per striking step")


func _negatives() -> void:
	# Out of range, above the level, hidden, behind a wall, phase-gated: the
	# due wave (rank III) is consumed and nothing else happens.
	await _setup(3)
	var far := add_target(Vector3(-9.3, 0.0, 0.0))
	add_box(Vector3(4.0, 1.0, 0.0), Vector3(1.5, 2.0, 1.5))
	var high := add_target(Vector3(4.0, 2.0, 0.0))
	var hidden := add_target(Vector3(0.0, 0.0, -4.0))
	hidden.visible = false
	add_box(Vector3(0.0, 1.5, 2.0), Vector3(3.0, 3.0, 0.2))
	var walled := add_target(Vector3(0.0, 0.0, 4.0))
	var gated := add_target(Vector3(-3.0, 0.0, -3.0))
	gated.set("gated", true)
	await physics_frame
	await run_until(Rules.INTERVAL + 1.0)
	var struck := hits(far) + hits(high) + hits(hidden) + hits(walled) + hits(gated)
	check(int(effect().waves_due) == 1 and int(effect().waves) == 0 and int(effect().dry_waves) == 1
		and int(effect().seconds_scheduled) == 0 and effect().call("live_count") == 0,
		"no valid group: the wave is consumed and no second wave is scheduled")
	check(int(effect().out_of_range_skipped) >= 1 and int(effect().unusable_skipped) >= 2 and int(effect().invisible_skipped) >= 1
		and int(effect().los_blocked) >= 1, "range, level, phase gate, visibility and the WORLD line each refused a candidate")
	check(struck == 0 and sfx_log.is_empty() and (controller.call("owned_visuals") as Array).is_empty(),
		"nothing is struck, heard or drawn")


func _shared_elite_and_pierce() -> void:
	# Rank II: every bird strikes a lone elite at most once (its own cap).
	await _setup(2)
	var elite := add_target(Vector3(3.0, 0.0, 0.0))
	await physics_frame
	await run_until(Rules.INTERVAL + 1.0)
	var entries: Array = effect().call("hit_log")
	check(hits(elite) == 5 and per_bird(entries).size() == 5 and most_per_bird(entries) == 1 and int(effect().repeat_skipped) >= 1,
		"five birds strike the shared elite once each; a bird crossing it again skips it")
	check(passive_only(elite) and is_equal_approx(float(effect().damage_dealt), 5.0 * Rules.DAMAGE),
		"every strike is 65 through DamageSource.PASSIVE")
	check(int(view().get("bursts")) == int(effect().hits_confirmed) and int(view().get("feathers_shown")) == 2 * int(view().get("bursts")),
		"spectral feathers burst on every confirmed strike")
	# Rank II pierce through a line; the base form strikes one enemy per bird.
	var lines := {}
	for rank: int in [2, 0]:
		await _setup(rank)
		for x: float in [4.0, 4.8, 5.6]:
			add_target(Vector3(x, 0.0, 0.0))
		await physics_frame
		await run_until(Rules.INTERVAL + 1.0)
		lines[rank] = effect().call("hit_log")
	check(most_per_bird(lines[2]) == 3 and distinct_per_bird(lines[2], 3), "rank II: a bird rakes three distinct enemies, never one twice")
	check(most_per_bird(lines[0]) == 1 and (lines[0] as Array).size() == 3 and distinct_per_bird(lines[0], 1),
		"base: one enemy per bird, three birds")


func _refused_and_kill() -> void:
	await _setup(0)
	var shielded := add_target(Vector3(3.0, 0.0, 0.0))
	shielded.set("shielded", true)
	await physics_frame
	await run_until(Rules.INTERVAL + 1.0)
	check(int(effect().hits_attempted) == 3 and int(effect().hits_refused) == 3 and int(effect().hits_confirmed) == 0
		and float(shielded.get("damage_taken")) == 0.0 and int(view().get("bursts")) == 0 and int(effect().rend_requests) == 0,
		"a status that reduces the strike to nothing refuses it: no damage, feathers or rend")
	await _setup(0)
	var prey := add_target(Vector3(3.0, 0.0, 0.0), 100.0)
	await physics_frame
	await run_until(Rules.INTERVAL + 1.0)
	check(hits(prey) == 2 and int(prey.get("deaths")) == 1 and int(effect().kills) == 1 and int(effect().hits_attempted) == 2
		and is_equal_approx(float(effect().damage_dealt), 100.0), "65 then the last 35 kill it once; the third bird strikes no corpse")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	for hz: int in [30, 60, 120]:
		await _thin_wall(hz)
	await _side_wall()
	_teardown()


func _thin_wall(hz: int) -> void:
	# The visible enemy at x 4, a 0.1 m wall centred at x 5 and a broad enemy
	# (half-width 0.4) at x 5.47: its body starts 0.02 m behind the wall, so the
	# 0.45 m capsule of a bird stopped 0.25 m before the wall overlaps it.
	await _setup(3)
	var step := 1.0 / float(hz)
	var front := add_target(Vector3(FRONT_X, 0.0, 0.0))
	var guarded := add_target(Vector3(GUARDED_X, 0.0, 0.0), 1.0e6, GUARDED_WIDTH)
	add_box(Vector3(WALL_X, 1.5, 0.0), Vector3(WALL_THICKNESS, 3.0, 12.0))
	await physics_frame
	var wall_face := WALL_X - WALL_THICKNESS * 0.5
	var tracked := {"x": -INF, "drawn": true, "striking": 0}
	await run_until(Rules.INTERVAL + Rules.SECOND_WAVE_DELAY + 1.2, step, func() -> void:
		for bird: Dictionary in effect().call("active_birds"):
			tracked.x = maxf(float(tracked.x), (bird.position as Vector3).x)
			if int(bird.phase) == Rules.PHASE_STRIKE:
				tracked.striking = int(tracked.striking) + 1
		tracked.drawn = bool(tracked.drawn) and drawn_matches())
	var tag := "%d Hz" % hz
	check(hits(front) == 10 and passive_only(front), "%s: the visible front enemy takes both waves' ten strikes" % tag)
	check(hits(guarded) == 0 and float(guarded.get("damage_taken")) == 0.0,
		"%s: the enemy behind the thin wall is never struck (%d contact refusals)" % [tag, int(effect().contact_blocked)])
	check(int(effect().contact_blocked) >= 1 and int(effect().los_blocked) >= 1,
		"%s: the capsule DID reach it; the contact line and the group line were refused by the wall" % tag)
	check(int(effect().walls_hit) >= 1 and float(tracked.x) < wall_face,
		"%s: the glides stop before the wall; no bird is ever beyond it (max x %.3f)" % [tag, float(tracked.x)])
	check(all_hits_clear() and distinct_per_bird(effect().call("hit_log"), Rules.PIERCE_TARGETS),
		"%s: every struck point has a clear WORLD line to its enemy (the test's own rays)" % tag)
	check(bool(tracked.drawn) and int(tracked.striking) > 0, "%s: the drawn birds and shadows are the swept positions of every step" % tag)
	check(int(effect().max_launch_shapes) == 1
		and int(effect().max_launch_rays) <= Rules.LOS_RAY_BUDGET + Rules.MEMBER_RAY_BUDGET + Rules.RANK_ONE_BIRDS
		and int(effect().max_step_shapes) <= Rules.MAX_BIRDS and int(effect().max_step_rays) <= Rules.MAX_BIRDS * (1 + Rules.BIRD_QUERY_BUDGET)
		and int(effect().max_live_birds) <= Rules.MAX_BIRDS,
		"%s: budgets (launch 1 query / %d rays, step %d queries / %d rays)" % [tag, int(effect().max_launch_rays),
			int(effect().max_step_shapes), int(effect().max_step_rays)])


func _side_wall() -> void:
	# A thin wall ALONG the path (z 0.2 .. 0.25) with a broad enemy behind it
	# (z 0.35 .. 1.15) the capsule reaches over; the same enemy on the open side
	# is still struck.
	await _setup(2)
	var front := add_target(Vector3(FRONT_X, 0.0, 0.0))
	var walled := add_target(Vector3(5.0, 0.0, 0.75), 1.0e6, GUARDED_WIDTH)
	var open := add_target(Vector3(5.0, 0.0, -0.75), 1.0e6, GUARDED_WIDTH)
	add_box(Vector3(4.5, 1.5, 0.225), Vector3(7.0, 3.0, 0.05))
	await physics_frame
	await run_until(Rules.INTERVAL + 1.2)
	check(hits(walled) == 0 and int(effect().contact_blocked) >= 1,
		"side wall: the enemy across it is never struck though the capsule reaches it")
	check(hits(front) >= 1 and hits(open) >= 1 and passive_only(open), "side wall: the open side is still struck")
	check(all_hits_clear() and distinct_per_bird(effect().call("hit_log"), Rules.PIERCE_TARGETS),
		"side wall: every struck point has a clear WORLD line; distinct per bird")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	await _setup(0)
	var target := add_target(Vector3(3.0, 0.0, 0.0))
	await physics_frame
	await run_for(2.0)
	check(flow.request(RunFlow.State.PAUSED), "paused")
	var cooldown := float(effect().cooldown)
	var paused_steps := int(effect().steps)
	for index in range(120):
		await physics_frame
		controller.call("advance", STEP)
	check(is_equal_approx(float(effect().cooldown), cooldown) and int(effect().steps) == paused_steps and hits(target) == 0,
		"pause freezes the countdown")
	check(flow.request(RunFlow.State.PLAYING), "resumed")
	var clock := float(effect().clock)
	await physics_frame
	controller.call("advance", 3.0)
	check(float(effect().clock) - clock <= Rules.MAX_STEP + 0.0001 and hits(target) == 0, "a 3 s hitch moves at most one step (no catch-up)")
	# A dry wave (rank III) is consumed: no second wave, no deferred burst.
	await _setup(3)
	await run_until(Rules.INTERVAL + 1.0)
	check(int(effect().dry_waves) == 1 and int(effect().waves) == 0 and int(effect().seconds_scheduled) == 0 and sfx_log.is_empty(),
		"a due wave without enemies is consumed silently; no second wave")
	var late := add_target(Vector3(3.0, 0.0, 0.0))
	await physics_frame
	# Sample exactly one whole STEP before the 14 s due time.
	await run_until(2.0 * Rules.INTERVAL - STEP)
	check(absf(float(effect().clock) - (2.0 * Rules.INTERVAL - STEP)) < 0.000001,
		"sampled one whole step before 14 s (%.9f)" % float(effect().clock))
	check(hits(late) == 0 and int(effect().waves) == 0, "no stored or deferred burst for the missed wave")
	check(int(effect().waves_due) == 1, "only the dry 7 s wave is due before 14 s (due %d)" % int(effect().waves_due))
	await run_for(STEP)
	check(absf(float(effect().clock) - 2.0 * Rules.INTERVAL) < 0.000001 and int(effect().waves_due) == 2
		and int(effect().waves) == 1,
		"the very next step reaches 14 s and exactly one new wave is due and launched (clock %.9f, due %d)"
		% [float(effect().clock), int(effect().waves_due)])
	await run_until(2.0 * Rules.INTERVAL + 1.0)
	check(hits(late) == 5 and int(effect().waves) == 2 and absf(float((effect().call("wave_log") as Array)[0].clock) - 14.0) < 0.000001,
		"the next wave launches exactly on the kept cadence (14 s)")
	# Travel drops every bird in flight and the pending second wave.
	await _setup(3)
	var traveller := add_target(Vector3(3.0, 0.0, 0.0))
	await physics_frame
	await run_until(Rules.INTERVAL + 0.1)
	check(int(effect().call("live_count")) == 5 and float(effect().call("second_wave_left")) > 0.0 and hits(traveller) == 0,
		"five vultures in flight and the second wave pending before travel")
	var countdown := float(effect().cooldown)
	controller.call("cancel_for_travel")
	check(int(effect().call("live_count")) == 0 and float(effect().call("second_wave_left")) < 0.0 and int(effect().seconds_dropped) == 1
		and int(effect().birds_dropped) == 5 and (controller.call("owned_visuals") as Array).is_empty()
		and (view().call("drawn_birds") as Array).is_empty() and int(effect().transient_resets) == 1
		and int(controller.get("travel_cancels")) == 1, "travel drops the birds, the pending second wave and every drawn sprite")
	check(is_equal_approx(float(effect().cooldown), countdown) and int(controller.call("passive_rank", CARRION)) == 3,
		"rank and countdown stay (no free wave)")
	await run_for(1.5)
	check(hits(traveller) == 0 and int(effect().waves) == 1 and int(effect().second_waves) == 0,
		"no dropped bird or second wave lands later")
	await run_until(2.0 * Rules.INTERVAL)
	var waves: Array = effect().call("wave_log")
	check(waves.size() == 2 and absf(float(waves[1].clock) - 2.0 * Rules.INTERVAL) < 0.000001,
		"the kept countdown launches exactly at 14 s")
	# RESULT closes for good.
	await _setup(2)
	var victim := add_target(Vector3(3.0, 0.0, 0.0))
	await physics_frame
	await run_until(Rules.INTERVAL + 0.5)
	var struck := hits(victim)
	controller.call("cancel_for_result")
	await run_for(Rules.INTERVAL + 1.0)
	check(struck >= 1 and bool(effect().closed) and hits(victim) == struck and int(effect().call("live_count")) == 0
		and (controller.call("owned_visuals") as Array).is_empty(), "RESULT: closed, nothing struck or shown afterwards")
	controller.call("cancel_for_result")
	var closed_steps := int(effect().steps)
	effect().call("advance", STEP, 2, hero.get_world_3d().direct_space_state)
	check(int(controller.get("result_cancels")) == 1 and int(effect().closes) == 1 and int(effect().steps) == closed_steps,
		"cancel_for_result is idempotent; a closed effect ignores a direct step")
	# A strike that ends the run stops everything at once.
	await _setup(3)
	var ender := add_target(Vector3(3.0, 0.0, 0.0))
	ender.set("on_hit", func() -> void:
		flow.request(RunFlow.State.RESULT)
		controller.call("cancel_for_result"))
	await physics_frame
	await run_for(Rules.INTERVAL + 1.5)
	check(hits(ender) == 1 and int(effect().hits_attempted) == 1 and int(effect().stopped_by_result) >= 1
		and int(effect().second_waves) == 0, "the run-ending strike stops every other bird and the second wave")
	check((controller.call("owned_visuals") as Array).is_empty() and sfx_log == [Rules.CRY_SFX],
		"nothing is drawn or heard after it (only the launch cry before it)")
	var hud: Dictionary = controller.call("hud_state")
	check(StringName(hud.get("id", &"")) == CARRION and bool(hud.get("closed", false)) and int(hud.get("birds", 0)) == 5
		and int(hud.get("targets", 0)) == 3 and int(hud.get("waves", 0)) == 2
		and String(hud.get("line", "")).contains("Carrion Swarm III"), "the HUD / inspector entry names the passive, its rank numbers")
	var snapshot: Dictionary = controller.call("snapshot")
	var swarm: Dictionary = snapshot.get("swarm", {})
	check(int(swarm.get("closes", 0)) == 1 and swarm.has("contact_blocked"), "the debug snapshot carries the swarm diagnostics")
