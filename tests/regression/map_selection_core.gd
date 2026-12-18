extends SceneTree

# ---------------------------------------------------------------------------
# MAP SELECTION CORE: the starting-world selection's data contracts without
# menu scenes (docs/ARCHITECTURE.md "Menu flow and starting-world selection").
#
#   catalog       the shipped ProgressionCatalog.starting_maps: Desert Dunes
#                 ready + available by default, the Necropolis content-ready
#                 behind "The Hunter Becomes the Hunted" (every run mode, no
#                 mode ban, its own home area), the Sunken Cistern NOT a
#                 starting world, catalog valid
#   policy        RunEntryPolicy refusal ORDER and reasons: no_selection,
#                 unknown_world (incl. the Cistern), world_in_development
#                 (an UNREADY fixture copy of the Necropolis: locked OR
#                 earned, never debug-bypassable), world_locked (bypass only
#                 for a lock), world_not_served; no mode refusal exists; the
#                 isolated empty-catalog behaviour; message_for mapping
#   model         MapSelectionModel: entries from views + central answers
#                 (dedupe, invalid ids, startable only when BOTH agree),
#                 card states (no mode state), initial highlight and
#                 remembered notices, status / detail texts (no duplicates)
#   service       GameProgress under a memory lease: view keys, the service
#                 answer equals the policy answer, the earned shipped
#                 Necropolis (startable, also with Survive 15 Min chosen),
#                 an earned-but-unready fixture world, read-only
#                 queries write and start nothing
#   localization  every new source message in en / de / pl with a filled,
#                 placeholder-preserving msgstr; DE / PL actually translated
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/map_selection_core.gd
# Prints "SECTION <name> checks=N" and "MAP SELECTION CORE checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# Autoloads are fetched from /root at runtime; the GameProgress lease uses a
# MemoryProfileStore and the real persisted files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Model := preload("res://scripts/ui/menus/map_selection_model.gd")
const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Stable message key -> independent English text (the en.po msgstr).
const NEW_MESSAGES := {
	"world_select.choose_your_world": "CHOOSE YOUR WORLD",
	"world_select.choose_world_your_run_begins": "Choose the world your run begins in.",
	"world_select.mode_mode": "Mode: {mode}",
	"world_select.ready_to_play": "Ready to play",
	"world_select.locked": "Locked",
	"world_select.locked_in_development": "Locked - In development",
	"world_select.confirm_to_choose_your_survivor": "Confirm to choose your survivor next.",
	"world_select.your_previous_world_cannot_be": "Your previous world cannot be started now. Choose a world.",
	"world_select.no_starting_world_is_available": "No starting world is available. Go back to the title.",
	"world_select.world_selection_could_not_continue": "The world selection could not continue. Please try again.",
	"world_select.no_valid_world_is_selected": "No valid world is selected. Go back to choose one.",
	"pursuer.preparing_necropolis": "Preparing the necropolis...",
	"world.necropolis": "The Necropolis",
	"pursuer.survive_15_min_slay_boss": "SURVIVE 15 MIN + SLAY THE BOSS",
	"pursuer.choose_weapon_survive_fifteen_minutes_of":
		"Choose a weapon. Survive fifteen minutes of timed events and two Abominations, then slay the final Dune Abomination at 15:00.",
}
const REUSED_MESSAGES := {
	"pursuer.world_world": "World: {world}",
	"pursuer.unlocked_in_development": "Unlocked - In development",
	"skill.locked_hint": "Locked. {hint}",
	"progress.locked_requires_requirements": "Locked. Requires: {requirements}",
	"pursuer.this_world_is_still_in": "This world is still in development and cannot be started yet.",
	"pursuer.this_world_is_still_locked": "This world is still locked.",
	"pursuer.this_world_cannot_be_started": "This world cannot be started.",
	"world.desert_dunes_2": "Desert Dunes",
	"pursuer.necropolis": "Necropolis",
	"prompt.choose": "Choose", "prompt.select": "Select", "prompt.back": "Back", "prompt.confirm": "Confirm",
}
# Each minimum is the section's full unconditional count.
const SECTION_MINIMUMS := {"catalog": 10, "policy": 20, "model": 38, "service": 12, "localization": 5}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gp: Node
var shipped: ProgressionCatalog


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func _keyed(value: String, key: String) -> bool:
	# Exactly the stable message key, with the English text of the tables above.
	var english := String(NEW_MESSAGES.get(key, REUSED_MESSAGES.get(key, "")))
	return value == key and not english.is_empty() and LocText.is_key(key) and LocText.source(key) == english


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gp = root.get_node("GameProgress")
	var gl := root.get_node("GameLocale")
	var stamps := _file_stamps()
	# English source texts are compared below: the locale lease keeps the real
	# language setting untouched.
	gl.begin_debug_lease()
	gl.set_locale_now("en")
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	_test_catalog()
	_test_policy()
	_test_model()
	_test_service()
	_test_localization()
	gl.end_debug_lease()
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("MAP SELECTION CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _fresh_profile() -> ProfileData:
	return ProfileData.create(ProfileOwner.local_owner())


func _earned_profile() -> ProfileData:
	# The Necropolis unlock recorded through the real rule evaluation.
	var profile := _fresh_profile()
	profile.add_to_set(ProgressMetrics.HUNTER_BOSSES_DEFEATED, &"gravebound_pursuer")
	ProgressionRules.evaluate(profile, shipped)
	return profile


func _badlands_catalog() -> ProgressionCatalog:
	# Test-only: a READY starting world that is locked (the shipped data has
	# none), to reach the world_locked reason.
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	var rules: Array[UnlockDefinition] = []
	rules.append_array(shipped.unlocks)
	var rule := UnlockDefinition.new()
	rule.id = &"starting_map.test_badlands"
	rule.target_kind = UnlockDefinition.TargetKind.STARTING_MAP
	rule.target_id = &"test_badlands"
	rule.default_available = false
	rule.required_achievements.append(&"cistern_trial_cleared")
	rules.append(rule)
	catalog.unlocks = rules
	var maps: Array[MapDefinition] = []
	maps.append_array(shipped.starting_maps)
	var badlands := (load("res://data/maps/desert_dunes.tres") as MapDefinition).duplicate() as MapDefinition
	badlands.id = &"test_badlands"
	badlands.display_name = "Test Badlands"
	maps.append(badlands)
	catalog.starting_maps = maps
	return catalog


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	begin("catalog")
	check(shipped != null, "the shipped progression catalog loads")
	var ids: Array[StringName] = []
	for map in shipped.starting_maps:
		ids.append(map.id)
	check(ids == [&"desert_dunes", &"necropolis"], "starting worlds in catalog order: %s" % [ids])
	var dunes := shipped.get_starting_map(&"desert_dunes")
	check(dunes != null and dunes.content_ready and _keyed(dunes.display_name, "world.desert_dunes_2"), "the Desert Dunes are content-ready")
	var dunes_rule := shipped.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"desert_dunes")
	check(dunes_rule == null or dunes_rule.default_available, "the Desert Dunes are available by default")
	var necropolis := shipped.get_starting_map(&"necropolis")
	check(necropolis != null and necropolis.content_ready and necropolis.home_area != null
		and necropolis.home_area.id == &"necropolis" and not necropolis.insight_sites,
		"the Necropolis is registered, content-ready, with its own home area and no Insight sites")
	check(necropolis != null and not ("excluded_modes" in necropolis) and not necropolis.has_method(&"supports_mode"),
		"the Necropolis carries no mode ban: it hosts Endless, Survive 5 Min and Survive 15 Min")
	var rule := shipped.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"necropolis")
	check(rule != null and not rule.default_available and rule.required_achievements.size() == 1
		and rule.required_achievements[0] == &"hunter_becomes_hunted",
		"the Necropolis unlock is the existing 'The Hunter Becomes the Hunted' rule")
	check(necropolis != null and necropolis.locked_hint == "pursuer.defeat_gravebound_pursuer_on_desert"
		and LocText.is_key(necropolis.locked_hint) and LocText.source(necropolis.locked_hint).contains("Gravebound Pursuer"),
		"its locked hint names the Gravebound Pursuer")
	check(shipped.get_starting_map(&"sunken_cistern") == null, "the Sunken Cistern is not a starting world")
	check(shipped.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"sunken_cistern") == null, "and has no starting-world rule")
	check(shipped.validate([&"gunslinger", &"scattergunner", &"desert_reaper"]).is_empty(), "the shipped catalog validates")


# ----------------------------------------------------------------- policy --

func _reason(catalog: ProgressionCatalog, profile: ProfileData, map_id: StringName, arena: StringName = &"",
		bypass: bool = false) -> StringName:
	return StringName(RunEntryPolicy.check(catalog, profile, map_id, arena, bypass).get("reason", &""))


func _constants_of(path: String) -> Dictionary:
	var script: GDScript = load(path)
	return script.get_script_constant_map() if script != null else {}


func _test_policy() -> void:
	begin("policy")
	var fresh := _fresh_profile()
	var earned := _earned_profile()
	check(earned.has_unlock(&"starting_map.necropolis"), "fixture: the real rule unlocks the Necropolis")
	check(_reason(shipped, fresh, &"") == RunEntryPolicy.NO_SELECTION, "empty id: no_selection")
	check(_reason(shipped, fresh, &"not a valid key!") == RunEntryPolicy.NO_SELECTION, "invalid key: no_selection")
	check(_reason(shipped, fresh, &"", &"desert_dunes") == RunEntryPolicy.NO_SELECTION, "no_selection wins over a served arena")
	check(_reason(shipped, fresh, &"sunken_cistern") == RunEntryPolicy.UNKNOWN, "the Cistern is an unknown world")
	check(_reason(shipped, fresh, &"not_a_world") == RunEntryPolicy.UNKNOWN, "a forged id is an unknown world")
	check(_reason(shipped, fresh, &"sunken_cistern", &"sunken_cistern") == RunEntryPolicy.UNKNOWN,
		"unknown wins over a matching arena")
	# Readiness with a genuinely UNREADY fixture copy (same id, rule and hint).
	var unready := UnreadyWorld.catalog_with_unready(shipped)
	check(_reason(unready, fresh, &"necropolis") == RunEntryPolicy.UNREADY, "fixture: locked unready world: in development (before locked)")
	check(_reason(unready, earned, &"necropolis") == RunEntryPolicy.UNREADY, "fixture: earned unready world: still in development")
	check(_reason(unready, fresh, &"necropolis", &"", true) == RunEntryPolicy.UNREADY, "readiness is never debug-bypassable")
	check(_reason(unready, earned, &"necropolis", &"desert_dunes") == RunEntryPolicy.UNREADY, "in development wins over not served")
	check(_reason(unready, earned, &"necropolis", &"necropolis") == RunEntryPolicy.UNREADY, "in development wins over a served arena")
	# The shipped, ready Necropolis: the answer never depends on the run mode.
	check(_reason(shipped, fresh, &"necropolis") == RunEntryPolicy.LOCKED, "shipped Necropolis, fresh profile: world_locked")
	check(_reason(shipped, earned, &"necropolis") == RunEntryPolicy.ACCEPTED, "shipped Necropolis, earned: accepted")
	check(_reason(shipped, earned, &"necropolis", &"necropolis") == RunEntryPolicy.ACCEPTED,
		"earned: served by the routed Necropolis arena (every mode)")
	check(not _constants_of("res://scripts/progression/unlocks/run_entry_policy.gd").has("MODE_UNAVAILABLE"),
		"the policy has no mode refusal reason")
	check(_reason(shipped, fresh, &"necropolis", &"necropolis") == RunEntryPolicy.LOCKED, "locked wins over a served arena")
	check(_reason(shipped, fresh, &"necropolis", &"", true) == RunEntryPolicy.ACCEPTED, "a debug bypass lifts the lock")
	check(_reason(shipped, earned, &"necropolis", &"desert_dunes") == RunEntryPolicy.MISMATCH,
		"an arena pinned to the Desert refuses the Necropolis (world_not_served)")
	check(bool(RunEntryPolicy.check(shipped, fresh, &"desert_dunes").ok), "the Desert Dunes are accepted")
	check(_reason(shipped, fresh, &"desert_dunes", &"desert_dunes") == RunEntryPolicy.ACCEPTED, "served by the Desert arena")
	check(_reason(shipped, fresh, &"desert_dunes", &"necropolis") == RunEntryPolicy.MISMATCH, "another arena: world_not_served")
	var badlands := _badlands_catalog()
	check(badlands.validate([&"gunslinger", &"scattergunner", &"desert_reaper"]).is_empty(), "fixture: the locked test world catalog is valid")
	check(_reason(badlands, fresh, &"test_badlands") == RunEntryPolicy.LOCKED, "a ready but locked world: world_locked")
	check(_reason(badlands, fresh, &"test_badlands", &"", true) == RunEntryPolicy.ACCEPTED, "only a lock can be bypassed")
	check(_reason(badlands, fresh, &"test_badlands", &"desert_dunes") == RunEntryPolicy.LOCKED, "locked wins over not served")
	check(_reason(ProgressionCatalog.new(), fresh, &"desert_dunes") == RunEntryPolicy.ACCEPTED,
		"isolated: a catalog without starting worlds accepts a valid id (the screen refuses what it does not offer)")
	# message_for returns stable keys; their English sentences come from en.po.
	check(_keyed(RunEntryPolicy.message_for(RunEntryPolicy.UNREADY), "pursuer.this_world_is_still_in")
		and LocText.source(RunEntryPolicy.message_for(RunEntryPolicy.UNREADY)).contains("in development")
		and _keyed(RunEntryPolicy.message_for(RunEntryPolicy.LOCKED), "pursuer.this_world_is_still_locked")
		and LocText.source(RunEntryPolicy.message_for(RunEntryPolicy.LOCKED)).contains("locked")
		and RunEntryPolicy.message_for(RunEntryPolicy.UNKNOWN) == RunEntryPolicy.message_for(RunEntryPolicy.MISMATCH)
		and _keyed(RunEntryPolicy.message_for(RunEntryPolicy.UNKNOWN), "pursuer.this_world_cannot_be_started")
		and _keyed(RunEntryPolicy.message_for(RunEntryPolicy.NO_SELECTION), "pursuer.this_world_cannot_be_started")
		and RunEntryPolicy.message_for(RunEntryPolicy.ACCEPTED).is_empty(), "message_for keeps its sentences")
	check(RunEntryPolicy.message_for(&"world_mode_unavailable").is_empty(), "no mode refusal sentence exists")


# ------------------------------------------------------------------ model --

func _view(map_id: StringName, available: bool, ready: bool, hint: String = "", missing: Array = []) -> Dictionary:
	return {"id": map_id, "name": String(map_id).capitalize(), "available": available, "ready": ready,
		"startable": available and ready, "missing": PackedStringArray(missing), "hint": hint}


func _ok(map_id: StringName) -> Dictionary:
	return {"ok": true, "reason": RunEntryPolicy.ACCEPTED, "map_id": map_id}


func _no(map_id: StringName, reason: StringName) -> Dictionary:
	return {"ok": false, "reason": reason, "map_id": map_id}


func _test_model() -> void:
	begin("model")
	check(Model.state_of(true, true) == Model.STATE_READY, "available + ready: ready")
	check(Model.state_of(false, true) == Model.STATE_LOCKED, "locked + ready: locked")
	check(Model.state_of(true, false) == Model.STATE_IN_DEVELOPMENT, "earned + unready: in development")
	check(Model.state_of(false, false) == Model.STATE_LOCKED_IN_DEVELOPMENT, "locked + unready: locked, in development")
	var views: Array = [_view(&"desert_dunes", true, true), _view(&"necropolis", false, false, "Defeat the boss."),
		_view(&"desert_dunes", true, true), {"id": &"", "available": true, "ready": true, "startable": true}, "not a view"]
	var answers := {&"desert_dunes": _ok(&"desert_dunes"), &"necropolis": _no(&"necropolis", RunEntryPolicy.UNREADY)}
	var entries := Model.build_entries(views, answers)
	check(entries.size() == 2 and Model.ids_of(entries) == [&"desert_dunes", &"necropolis"],
		"one entry per valid, unique id in catalog order (duplicate, empty and malformed views skipped)")
	check(bool(entries[0].startable) and entries[0].reason == RunEntryPolicy.ACCEPTED and entries[0].state == Model.STATE_READY,
		"the ready world is startable")
	check(not bool(entries[1].startable) and entries[1].reason == RunEntryPolicy.UNREADY
		and entries[1].state == Model.STATE_LOCKED_IN_DEVELOPMENT, "the future world carries the policy's own reason")
	# Disagreement between the view and the central answer: never startable.
	var disagree := Model.build_entries([_view(&"desert_dunes", true, true)], {&"desert_dunes": _no(&"desert_dunes", RunEntryPolicy.LOCKED)})
	check(not bool(disagree[0].startable) and disagree[0].reason == RunEntryPolicy.LOCKED, "a refusing answer wins over a startable view")
	var no_answer := Model.build_entries([_view(&"desert_dunes", true, true)], {})
	check(not bool(no_answer[0].startable) and no_answer[0].reason == RunEntryPolicy.UNKNOWN, "no answer: never startable, generic reason")
	var false_accept := Model.build_entries([_view(&"necropolis", true, false)], {&"necropolis": _ok(&"necropolis")})
	check(not bool(false_accept[0].startable) and false_accept[0].reason == RunEntryPolicy.UNKNOWN,
		"an accepting answer cannot make an unready view startable")
	check(Model.index_of(entries, &"necropolis") == 1 and Model.index_of(entries, &"sunken_cistern") == -1
		and Model.index_of(entries, &"") == -1, "index_of")
	check(Model.first_startable(entries) == 0 and Model.is_startable(entries, &"desert_dunes")
		and not Model.is_startable(entries, &"necropolis") and not Model.is_startable(entries, &"x"), "startable lookups")
	# Initial highlight (never a commit) and remembered notices.
	check(Model.initial_index(entries, &"desert_dunes") == 0 and Model.remembered_notice(entries, &"desert_dunes") == Model.NOTICE_NONE,
		"remembered startable world: highlighted, no notice")
	check(Model.initial_index(entries, &"necropolis") == 0
		and Model.remembered_notice(entries, &"necropolis") == Model.NOTICE_REMEMBERED_UNAVAILABLE,
		"remembered unstartable world: first startable highlighted, notice shown")
	for forged: StringName in [&"sunken_cistern", &"not_a_world", &""]:
		check(Model.initial_index(entries, forged) == 0 and Model.remembered_notice(entries, forged) == Model.NOTICE_REMEMBERED_UNAVAILABLE,
			"remembered '%s': first startable highlighted, notice shown" % forged)
	var none_startable := Model.build_entries([_view(&"necropolis", false, false), _view(&"crypt", true, false)],
		{&"necropolis": _no(&"necropolis", RunEntryPolicy.UNREADY), &"crypt": _no(&"crypt", RunEntryPolicy.UNREADY)})
	check(Model.initial_index(none_startable, &"crypt") == 1, "nothing startable: the remembered listed world")
	check(Model.initial_index(none_startable, &"unknown") == 0, "nothing startable, nothing remembered: the first entry")
	var empty: Array[Dictionary] = []
	check(Model.initial_index(empty, &"desert_dunes") == -1 and Model.remembered_notice(empty, &"desert_dunes") == Model.NOTICE_EMPTY,
		"empty catalog: no highlight, empty notice")
	# Texts.
	# Status sources are stable keys (rendered by the card); English via en.po.
	check(_keyed(Model.status_source(Model.STATE_READY), "world_select.ready_to_play")
		and _keyed(Model.status_source(Model.STATE_LOCKED), "world_select.locked")
		and _keyed(Model.status_source(Model.STATE_IN_DEVELOPMENT), "pursuer.unlocked_in_development")
		and _keyed(Model.status_source(Model.STATE_LOCKED_IN_DEVELOPMENT), "world_select.locked_in_development"), "card status sources")
	# An earned, ready world is simply Ready: the cards know no mode state.
	var earned_ready := Model.build_entries([_view(&"necropolis", true, true)], {&"necropolis": _ok(&"necropolis")})
	check(bool(earned_ready[0].startable) and earned_ready[0].state == Model.STATE_READY,
		"an earned ready world: startable, Ready to play")
	check(not _constants_of("res://scripts/ui/menus/map_selection_model.gd").has("STATE_MODE_UNAVAILABLE"),
		"no mode-unavailable card state exists")
	check(Model.notice_source(Model.NOTICE_NONE).is_empty() and not Model.notice_source(Model.NOTICE_EMPTY).is_empty()
		and not Model.notice_source(Model.NOTICE_REMEMBERED_UNAVAILABLE).is_empty(), "notice sources")
	var ready_lines := Model.detail_lines(entries[0])
	check(ready_lines == PackedStringArray(["Confirm to choose your survivor next."]), "startable detail: what Confirm does")
	var locked_lines := Model.detail_lines(entries[1])
	# Detail lines are rendered (English here): the policy key's English text.
	var in_development := String(REUSED_MESSAGES["pursuer.this_world_is_still_in"])
	check(locked_lines.size() == 2 and locked_lines[0] == "Locked. Defeat the boss."
		and locked_lines[1] == in_development, "locked future world: hint, then the policy reason")
	var earned_entries := Model.build_entries([_view(&"necropolis", true, false, "Defeat the boss.")],
		{&"necropolis": _no(&"necropolis", RunEntryPolicy.UNREADY)})
	check(Model.detail_lines(earned_entries[0]) == PackedStringArray([in_development]),
		"earned future world: only the in-development reason")
	var requirement := Model.build_entries([_view(&"crypt", false, true, "", ["Dune Survivor"])], {&"crypt": _no(&"crypt", RunEntryPolicy.LOCKED)})
	check(Model.detail_lines(requirement[0]) == PackedStringArray(["Locked. Requires: Dune Survivor", "This world is still locked."]),
		"locked ready world without a hint: requirement names, then the lock reason")
	var bare := Model.build_entries([_view(&"crypt", false, true)], {&"crypt": _no(&"crypt", RunEntryPolicy.LOCKED)})
	check(Model.detail_lines(bare[0]) == PackedStringArray(["This world is still locked."]), "no hint, no requirement: the reason once")
	check(Model.detail_lines({}).is_empty(), "no entry: no detail")
	check(String(entries[1].hint) == "Defeat the boss." and (entries[1].missing as PackedStringArray).is_empty(),
		"hint and missing are carried")
	check(Model.ids_of(Model.build_entries([], {})).is_empty(), "no views: no entries")
	# Entries are plain copies: changing them changes no view.
	var source_views: Array = [_view(&"desert_dunes", true, true)]
	var copy := Model.build_entries(source_views, {&"desert_dunes": _ok(&"desert_dunes")})
	copy[0]["startable"] = false
	check(bool((source_views[0] as Dictionary).startable), "entries never alias the views")
	check(Model.state_of(true, true) != Model.state_of(false, false), "states are distinct")
	check(Model.NOTICE_NONE == &"" and Model.NOTICE_EMPTY != Model.NOTICE_REMEMBERED_UNAVAILABLE, "notice kinds are distinct")
	var shuffled := Model.build_entries([_view(&"necropolis", false, false), _view(&"desert_dunes", true, true)], answers)
	check(Model.ids_of(shuffled) == [&"necropolis", &"desert_dunes"] and Model.initial_index(shuffled, &"necropolis") == 1,
		"catalog order is kept; the fallback highlight is the first STARTABLE entry")
	check(Model.first_startable(none_startable) == -1, "nothing startable: first_startable is -1")
	check(not Model.is_startable(empty, &"desert_dunes"), "empty: nothing startable")
	check(Model.index_of(empty, &"desert_dunes") == -1, "empty: nothing listed")
	check(Model.remembered_notice(none_startable, &"crypt") == Model.NOTICE_REMEMBERED_UNAVAILABLE,
		"a listed but unstartable remembered world is announced")


# ---------------------------------------------------------------- service --

func _test_service() -> void:
	begin("service")
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var runs_before := int(gp.runs_started)
	var saves_before := int(gp.save_requests)
	var views: Array[Dictionary] = gp.get_starting_map_views()
	check(views.size() == 2, "two registered starting worlds")
	var keys_ok := true
	for view in views:
		for key: String in ["id", "name", "available", "ready", "startable", "missing", "hint"]:
			keys_ok = keys_ok and view.has(key)
	check(keys_ok, "every view has id, name, available, ready, startable, missing, hint")
	var profile: ProfileData = gp.get_profile()
	for map_id: StringName in [&"desert_dunes", &"necropolis", &"sunken_cistern", &"", &"not_a_world"]:
		check(gp.check_run_entry(map_id) == RunEntryPolicy.check(gp.get_catalog(), profile, map_id),
			"service answer == policy answer for '%s'" % map_id)
	var answers := {}
	for view in views:
		answers[StringName(view["id"])] = gp.check_run_entry(StringName(view["id"]))
	var entries := Model.build_entries(views, answers)
	check(Model.is_startable(entries, &"desert_dunes") and not Model.is_startable(entries, &"necropolis")
		and Model.index_of(entries, &"sunken_cistern") < 0, "fresh profile: only the Desert Dunes are startable; no Cistern card")
	# Earn the Necropolis through the verified service path.
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 77)
	run.record_scheduled_boss(77)
	run.record_hunter_victory(77, &"gravebound_pursuer")
	run.abandon()
	var earned_views: Array[Dictionary] = gp.get_starting_map_views()
	var earned_answers := {}
	for view in earned_views:
		earned_answers[StringName(view["id"])] = gp.check_run_entry(StringName(view["id"]))
	var earned := Model.build_entries(earned_views, earned_answers)
	var necropolis := earned[Model.index_of(earned, &"necropolis")]
	check(bool(necropolis.available) and bool(necropolis.startable) and necropolis.reason == RunEntryPolicy.ACCEPTED
		and necropolis.state == Model.STATE_READY, "earned shipped Necropolis: unlocked, ready, startable")
	var session: Node = root.get_node("RunSession")
	var saved_mode := int(session.selected_mode)
	session.selected_mode = 2
	var s15_answer: Dictionary = gp.check_run_entry(&"necropolis")
	session.selected_mode = saved_mode
	check(bool(s15_answer.get("ok", false)) and s15_answer == earned_answers[&"necropolis"],
		"Survive 15 Min chosen on the title: the earned Necropolis gets the same accepted answer")
	# Read-only queries: nothing written, no run started.
	var runs_after_grant := int(gp.runs_started)
	var saves_after_grant := int(gp.save_requests)
	gp.flush_now()
	var writes := store.writes
	for index in range(5):
		gp.get_starting_map_views()
		gp.check_run_entry(&"desert_dunes")
		gp.check_run_entry(&"necropolis")
	gp.flush_now()
	check(int(gp.runs_started) == runs_after_grant and runs_after_grant == runs_before + 1, "queries start no run")
	check(int(gp.save_requests) == saves_after_grant and saves_after_grant >= saves_before, "queries request no save")
	check(store.writes == writes, "queries write nothing")
	gp.end_debug_lease()
	# An earned but UNREADY world (fixture copy of the Necropolis).
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner()),
		"catalog": UnreadyWorld.catalog_with_unready(shipped)})
	var fixture_run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	fixture_run.record_kill(&"gravebound_pursuer", 78)
	fixture_run.record_scheduled_boss(78)
	fixture_run.record_hunter_victory(78, &"gravebound_pursuer")
	fixture_run.abandon()
	var fixture_views: Array[Dictionary] = gp.get_starting_map_views()
	var fixture_answers := {}
	for view in fixture_views:
		fixture_answers[StringName(view["id"])] = gp.check_run_entry(StringName(view["id"]))
	var fixture_entries := Model.build_entries(fixture_views, fixture_answers)
	var unready_entry := fixture_entries[Model.index_of(fixture_entries, &"necropolis")]
	check(bool(unready_entry.available) and not bool(unready_entry.startable) and unready_entry.reason == RunEntryPolicy.UNREADY
		and unready_entry.state == Model.STATE_IN_DEVELOPMENT, "fixture: earned unready world: unlocked, in development, never startable")
	gp.end_debug_lease()


# ---------------------------------------------------------- localization --

func _po_entries(path: String) -> Dictionary:
	# msgid -> msgstr (context-free entries; canonical double-quoted lines).
	var result := {}
	var text := FileAccess.get_file_as_string(path)
	var context := ""
	var msgid := ""
	var msgstr := ""
	var field := ""
	for raw: String in text.split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("#") or line.is_empty():
			continue
		if line.begins_with("msgctxt ") or line.begins_with("msgid "):
			if field == "str" and context.is_empty() and not msgid.is_empty():
				result[msgid] = msgstr
			if line.begins_with("msgctxt "):
				context = _unquote(line.trim_prefix("msgctxt "))
				msgid = ""
				field = "ctx"
				continue
			if field != "ctx":
				context = ""
			msgid = _unquote(line.trim_prefix("msgid "))
			msgstr = ""
			field = "id"
		elif line.begins_with("msgstr "):
			msgstr = _unquote(line.trim_prefix("msgstr "))
			field = "str"
		elif line.begins_with("\""):
			if field == "id":
				msgid += _unquote(line)
			elif field == "str":
				msgstr += _unquote(line)
	if field == "str" and context.is_empty() and not msgid.is_empty():
		result[msgid] = msgstr
	return result


func _unquote(quoted: String) -> String:
	var inner := quoted.strip_edges()
	if inner.length() >= 2 and inner.begins_with("\"") and inner.ends_with("\""):
		inner = inner.substr(1, inner.length() - 2)
	return inner.c_unescape()


func _test_localization() -> void:
	begin("localization")
	var catalogs := {}
	for language: String in ["en", "de", "pl"]:
		catalogs[language] = _po_entries("res://localization/%s.po" % language)
	# Every message is looked up by its stable key in each PO file. en.po must
	# hold exactly the independent English text; every translation keeps the
	# placeholders of that English text.
	var all_messages := NEW_MESSAGES.merged(REUSED_MESSAGES)
	check(all_messages.size() == NEW_MESSAGES.size() + REUSED_MESSAGES.size(), "the new and reused key tables are disjoint")
	for language: String in ["en", "de", "pl"]:
		var entries: Dictionary = catalogs[language]
		var missing := PackedStringArray()
		for key: String in all_messages:
			var english := String(all_messages[key])
			var translated := String(entries.get(key, ""))
			if not entries.has(key) or translated.is_empty() \
					or LocText.placeholders(translated) != LocText.placeholders(english) \
					or (language == "en" and translated != english):
				missing.append(key)
		check(missing.is_empty(), "%s.po has every starting-world message, filled, placeholders kept (missing: %s)"
			% [language, ", ".join(missing)])
	for language: String in ["de", "pl"]:
		var entries: Dictionary = catalogs[language]
		var same := PackedStringArray()
		for key: String in NEW_MESSAGES:
			if String(entries.get(key, NEW_MESSAGES[key])) == String(NEW_MESSAGES[key]):
				same.append(key)
		check(same.is_empty(), "%s translates every new message (untranslated: %s)" % [language, ", ".join(same)])
