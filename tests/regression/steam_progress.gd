extends SceneTree

# ---------------------------------------------------------------------------
# STEAM PROGRESS: the optional GodotSteam adapter
# (scripts/platform/steam/) and its GameProgress integration, driven by a
# deterministic fake backend with the GodotSteam method and signal names
# (tests/fixtures/fake_steam_api.gd). No SDK, no native extension, no
# network, no app id file; nothing here proves Steam behaviour itself.
#
#   names         all 16 API names and the 8 progress stats pinned
#                 independently of the catalog; schema hygiene; app ids
#   config        project settings off by default; bootstrap refusals; a
#                 disabled GameProgress never touches an injected backend
#   lifecycle     explicit init, identity checks, readiness probe with
#                 bounded retries, missing methods, exactly-once shutdown
#   achievements  immediate set, coalesced store, confirmation only by a
#                 matching OK callback, earlier unlocks, false results,
#                 failed / missing / late / wrong callbacks, in-flight
#                 changes, bounded backoff and parking
#   stats         capped absolute values, redundant writes, higher remote
#                 counts, increment-only, 120 s batching, flush, direct
#                 awards at the stat maximum
#   service       a REAL GameProgress (progression_service.gd, a fresh node)
#                 bound before loading; every partial path through real runs
#                 (cumulative kills, best time, distinct identities and
#                 characters, results), reconciliation of an old profile,
#                 no import from Steam, tainted runs
#   guards        debug leases, erase, READ_ONLY foreign file, account and
#                 app switch, boot failures, pause pump, exit flush
#   cloud         Auto-Cloud owner paths and the exact profile.json pattern
#   teardown      settings restored, real user files unchanged (SHA-256)
#
# Every profile is a MemoryProfileStore; the autoloads are fetched at
# runtime and the service script is loaded at runtime (no preload).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/steam_progress.gd
# Prints "SECTION <name> checks=N" and
# "STEAM PROGRESS checks=N failures=M sections=K/K"; exits 1 on any failure
# or an incomplete section.
# ---------------------------------------------------------------------------

const PROVIDER_PATH := "res://scripts/platform/steam/steam_platform_provider.gd"
const BOOTSTRAP_PATH := "res://scripts/platform/steam/steam_bootstrap.gd"
const SERVICE_PATH := "res://scripts/progression/progression_service.gd"
const FAKE_API := "res://tests/fixtures/fake_steam_api.gd"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const ENABLED := "undead_dunes/steam/enabled"
const APP_ID_SETTING := "undead_dunes/steam/app_id"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CLOUD_FILE := "profile.json"

# A synthetic app id used only against the fake backend (not a sample app).
const APP := 2468020
# Synthetic SteamID64 values of the fake backend.
const STEAM_ID := 76561190000000042
const OTHER_ID := 76561190000000077

# Provider states, pinned independently of PlatformProvider.
const UNAVAILABLE := 0
const STARTING := 1
const READY := 2
const FAILED := 3
const SHUT_DOWN := 4
# GameProgress states.
const SERVICE_UNLOADED := 0
const SERVICE_READY := 1
const SERVICE_READ_ONLY := 3

const ENDLESS := &"endless"
const SURVIVAL := &"survival"
const GUN := &"gunslinger"
const SCATTER := &"scattergunner"
const REAPER := &"desert_reaper"

# All 16 platform API names in catalog order, pinned independently.
const NAMES := ["ACH_FIRST_STEPS", "ACH_DUNE_SURVIVOR", "ACH_ABOMINATION_SLAYER", "ACH_INTO_THE_DEPTHS",
	"ACH_MIRROR_BREAKER", "ACH_SEASONED_SURVIVORS", "ACH_FULL_ROSTER", "ACH_SAND_SWEEPER", "ACH_RESTLESS_DEAD",
	"ACH_LONG_NIGHT", "ACH_GROUNDED", "ACH_DUG_OUT", "ACH_SOMEONE_WAS_HERE", "ACH_TWO_WAYS_HOME",
	"ACH_HUNTER_BECOMES_HUNTED", "ACH_GRAVE_SURVIVOR"]
# The eight progress achievements: api name -> [stat name, goal].
const STATS := {
	"ACH_SEASONED_SURVIVORS": ["STAT_SEASONED_SURVIVORS", 2],
	"ACH_FULL_ROSTER": ["STAT_FULL_ROSTER", 3],
	"ACH_SAND_SWEEPER": ["STAT_SAND_SWEEPER", 1000],
	"ACH_RESTLESS_DEAD": ["STAT_RESTLESS_DEAD", 10],
	"ACH_LONG_NIGHT": ["STAT_LONG_NIGHT", 600],
	"ACH_GROUNDED": ["STAT_GROUNDED", 25],
	"ACH_DUG_OUT": ["STAT_DUG_OUT", 25],
	"ACH_TWO_WAYS_HOME": ["STAT_TWO_WAYS_HOME", 2],
}

const SECTION_MINIMUMS := {
	"names": 80, "config": 16, "lifecycle": 26, "achievements": 32, "stats": 20, "service": 55,
	"guards": 32, "cloud": 18, "teardown": 8,
}

var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var catalog: ProgressionCatalog
var hashes: Dictionary = {}
var original_enabled: Variant = null
var original_app_id: Variant = null
var spawned: int = 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [", section, "]: ", label)


func begin(section_name: String) -> void:
	close_section()
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)


func close_section() -> void:
	if not section.is_empty():
		print("SECTION ", section, " checks=", int(section_checks.get(section, 0)))
	section = ""


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	original_enabled = ProjectSettings.get_setting(ENABLED, null)
	original_app_id = ProjectSettings.get_setting(APP_ID_SETTING, null)
	catalog = load(CATALOG_PATH) as ProgressionCatalog
	for path: String in PERSISTED:
		hashes[path] = FileAccess.get_sha256(path)
	_test_names()
	await _test_config()
	_test_lifecycle()
	_test_achievements()
	_test_stats()
	await _test_service()
	await _test_guards()
	await _test_cloud()
	_test_teardown()
	close_section()
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var ran := int(section_checks.get(section_name, 0))
		if ran >= int(SECTION_MINIMUMS[section_name]):
			complete += 1
		else:
			failures += 1
			print("FAIL: section ", section_name, " ran ", ran, " checks, minimum ", SECTION_MINIMUMS[section_name])
	print("STEAM PROGRESS checks=", checks, " failures=", failures, " sections=", complete, "/", SECTION_MINIMUMS.size())
	quit(1 if failures > 0 else 0)


# ----------------------------------------------------------------- helpers --

func frames(count: int = 3) -> void:
	for _index in range(count):
		await process_frame


func set_steam(enabled: bool, app_id: Variant) -> void:
	# In-memory only; ProjectSettings.save() is never called.
	ProjectSettings.set_setting(ENABLED, enabled)
	ProjectSettings.set_setting(APP_ID_SETTING, app_id)


func goal_of(api_name: String) -> int:
	return int((STATS[api_name] as Array)[1]) if STATS.has(api_name) else 1


func stat_of(api_name: String) -> String:
	return String((STATS[api_name] as Array)[0]) if STATS.has(api_name) else ""


func schema() -> Array:
	var entries: Array = []
	for api_name: String in NAMES:
		entries.append({"api_name": api_name, "goal": goal_of(api_name)})
	return entries


func fake() -> RefCounted:
	var api: RefCounted = load(FAKE_API).new()
	var achievements := {}
	for api_name: String in NAMES:
		achievements[api_name] = true
	var stats := {}
	for api_name: String in STATS:
		stats[stat_of(api_name)] = [goal_of(api_name), api_name]
	api.define(achievements, stats)
	api.steam_id = STEAM_ID
	return api


func provider_for(api: Object, app_id: int = APP) -> RefCounted:
	var provider: RefCounted = load(PROVIDER_PATH).new()
	provider.configure(api, app_id)
	provider.set_schema(schema())
	return provider


func ready_provider(api: Object) -> RefCounted:
	var provider := provider_for(api)
	provider.start()
	return provider


func steam_owner(account: int = STEAM_ID) -> ProfileOwner:
	return ProfileOwner.for_account("steam", str(account))


func steam_store(counters: Dictionary = {}, sets: Dictionary = {}, bests: Dictionary = {}, earned: Array = [],
		file_owner: ProfileOwner = null) -> MemoryProfileStore:
	# A Steam account's store; with data, a saved profile as an older session
	# wrote it (file_owner: a file written for ANOTHER owner).
	var store := MemoryProfileStore.new(steam_owner())
	if counters.is_empty() and sets.is_empty() and bests.is_empty() and earned.is_empty() and file_owner == null:
		return store
	var data := ProfileData.create(file_owner if file_owner != null else steam_owner())
	data.revision = 3
	for key: Variant in counters:
		data.counters[String(key)] = int(counters[key])
	for key: Variant in sets:
		for entry: Variant in sets[key]:
			data.add_to_set(StringName(key), StringName(entry))
	for key: Variant in bests:
		data.raise_best(StringName(key), int(bests[key]))
	for index in range(earned.size()):
		data.achievements[String(earned[index])] = index + 1
		data.grant_sequence = index + 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(data)
	return store


func spawn_service() -> Node:
	# A fresh instance of the REAL GameProgress script (not the autoload).
	spawned += 1
	var service: Node = load(SERVICE_PATH).new()
	service.name = "SteamProgressService%d" % spawned
	root.add_child(service)
	service.notifications_enabled = false
	await process_frame
	return service


func bound_service(api: Object, store: ProfileStore) -> Node:
	set_steam(false, 0)
	var service: Node = await spawn_service()
	set_steam(true, APP)
	service.boot_platform(api, store)
	set_steam(false, 0)
	return service


func despawn(service: Node) -> void:
	if is_instance_valid(service):
		if service.is_inside_tree():
			root.remove_child(service)
		service.free()
	await process_frame


func reporter(service: Node, mode: StringName, character: StringName = GUN, eligible: bool = true) -> AchievementReporter:
	var facts := {"character_id": character, "mode": mode, "starting_map_id": &"desert_dunes", "eligible": eligible}
	if not eligible:
		facts["taint_reason"] = "debug_fixture"
	var record: ProgressRun = service.begin_run(facts)
	return AchievementReporter.new(record)


func finish(rep: AchievementReporter, victory: bool) -> bool:
	return rep.run.finish({"victory": victory, "survival_requirement_met": victory, "elapsed": 300.0, "kills": 0})


func sets_of(api: RefCounted, api_name: String) -> int:
	return int(api.count_with("setAchievement", api_name))


func stat_writes(api: RefCounted, stat: String) -> int:
	return int(api.count_with("setStatInt", stat))


func memory_stat(api: RefCounted, stat: String) -> int:
	return int((api.memory_stats as Dictionary).get(stat, -1))


func stored_stat(api: RefCounted, stat: String) -> int:
	return int((api.stored_stats as Dictionary).get(stat, -1))


func stored(api: RefCounted, api_name: String) -> bool:
	return (api.stored_achievements as Dictionary).has(api_name)


func in_memory(api: RefCounted, api_name: String) -> bool:
	return (api.memory_achievements as Dictionary).has(api_name)


# ------------------------------------------------------------------- names --

func _test_names() -> void:
	begin("names")
	check(catalog != null and catalog.achievements.size() == NAMES.size() and NAMES.size() == 16, "16 shipped achievements")
	var seen := {}
	for index in range(NAMES.size()):
		var definition: AchievementDefinition = catalog.achievements[index] if catalog != null and index < catalog.achievements.size() else null
		var api_name: String = NAMES[index]
		seen[api_name] = true
		check(definition != null and definition.platform_api_name == api_name, "catalog position %d is %s" % [index, api_name])
		check(definition != null and definition.goal == goal_of(api_name), "%s goal %d" % [api_name, goal_of(api_name)])
	check(seen.size() == 16, "the 16 API names are unique")
	var probe: RefCounted = load(PROVIDER_PATH).new()
	var stat_names := {}
	for api_name: String in NAMES:
		var expected := stat_of(api_name)
		check(String(probe.stat_name_for(api_name, goal_of(api_name))) == expected,
			"%s -> %s" % [api_name, expected if not expected.is_empty() else "no stat (instant)"])
		if not expected.is_empty():
			stat_names[expected] = true
			check(expected == "STAT_" + api_name.trim_prefix("ACH_"), "%s follows STAT_ + name without ACH_" % expected)
	check(STATS.size() == 8 and stat_names.size() == 8, "exactly eight unique progress stats")
	check(probe.set_schema(schema()), "the shipped schema is accepted")
	var mapping: Dictionary = probe.get_stat_names()
	check(mapping.size() == 8, "the provider maps exactly the eight goal > 1 achievements")
	for api_name: String in NAMES:
		check(String(mapping.get(api_name, "")) == stat_of(api_name), "%s mapping as pinned" % api_name)
	check((probe.schema_problems as PackedStringArray).is_empty(), "the shipped schema has no problems")
	check(String(probe.stat_name_for("ACH_", 5)) == "" and String(probe.stat_name_for("STAT_X", 5)) == ""
		and String(probe.stat_name_for("ACH_X", 1)) == "", "no stat for malformed names or instant goals")
	var messy: RefCounted = load(PROVIDER_PATH).new()
	messy.set_schema([{"api_name": "ACH_A", "goal": 5}, {"api_name": "ACH_A", "goal": 5}, {"api_name": "ach_lower", "goal": 1},
		{"api_name": "ACH_B", "goal": 0}, "junk", {"api_name": "ACH_C", "goal": 3}])
	check(messy.get_stat_names() == {"ACH_C": "STAT_C"} and (messy.schema_problems as PackedStringArray).size() == 3,
		"duplicates and malformed entries are left out, never guessed")
	for bad: Variant in [0, -1, 480, 4294967296, "2468020", 2468020.0, null]:
		check(not bool(probe.is_valid_app_id(bad)), "app id %s refused" % str(bad))
	check(bool(probe.is_valid_app_id(APP)) and bool(probe.is_valid_app_id(4294967295)), "positive 32-bit app ids accepted")


# ------------------------------------------------------------------ config --

func _test_config() -> void:
	begin("config")
	check(original_enabled is bool and not bool(original_enabled), "%s defaults to false" % ENABLED)
	check(original_app_id is int and int(original_app_id) == 0, "%s defaults to 0" % APP_ID_SETTING)
	check(not Engine.has_singleton("Steam"), "this project ships no GodotSteam singleton (offline CI)")
	var api := fake()
	var bootstrap: RefCounted = load(BOOTSTRAP_PATH).new()
	set_steam(false, APP)
	check(bootstrap.create_provider(api, schema()) == null and not String(bootstrap.last_reason).is_empty(),
		"disabled: no provider")
	for bad: Variant in [0, 480, -5, "2468020"]:
		set_steam(true, bad)
		check(bootstrap.create_provider(api, schema()) == null and int(bootstrap.configured_app_id()) == 0,
			"enabled with app id %s: refused" % str(bad))
	set_steam(true, APP)
	check(int(bootstrap.configured_app_id()) == APP, "a real positive app id is read")
	check(bootstrap.find_backend() == null and bootstrap.create_provider(null, schema()) == null,
		"no extension: no backend, the build stays offline")
	var created: RefCounted = bootstrap.create_provider(api, schema())
	check(created != null and int(created.state) == UNAVAILABLE and StringName(created.get_provider_id()) == &"steam",
		"enabled + valid id + backend: a configured adapter, not started")
	check((api.calls as Array).is_empty() and int(api.init_calls) == 0, "creating the adapter never touches the backend")
	set_steam(false, 0)
	var service: Node = await spawn_service()
	check(not bool(service.platform_bound) and String(service.platform_boot_note) == "disabled",
		"a plain GameProgress boot stays offline")
	check(not bool(service.boot_platform(api, steam_store())) and (api.calls as Array).is_empty(),
		"disabled: an injected backend is never contacted")
	check((service.profile_owner as ProfileOwner).is_local() and String(service.get_platform_status()["provider"]) == "offline",
		"disabled: the local owner and the offline provider")
	check(int(service.state) == SERVICE_UNLOADED, "boot never loads a profile")
	await despawn(service)
	check((api.calls as Array).is_empty(), "nothing reached the backend at exit either")


# --------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var api := fake()
	var provider := provider_for(api)
	check(int(provider.state) == UNAVAILABLE and String(provider.get_account_id()).is_empty(), "configured, nothing verified")
	check(provider.start() and int(provider.state) == READY and provider.is_ready(), "init OK + successful read -> READY")
	check(int(api.count("steamInitEx")) == 1 and (api.calls as Array)[0] == ["steamInitEx", APP, false],
		"steamInitEx(app id, false): explicit, no embedded callback pump")
	check(String(provider.get_account_kind()) == "steam" and String(provider.get_account_id()) == str(STEAM_ID),
		"the SteamID64 is verified as decimal digits")
	check(int(provider.get_sync_epoch()) == 1, "first READY opens sync epoch 1")
	var status: Dictionary = provider.get_status()
	var text := JSON.stringify(status)
	check(bool(status["account_bound"]) and not text.contains(str(STEAM_ID)) and not text.contains(str(APP)),
		"the status reports flags and counts, never the account or app id")
	var pumps := int(api.pumps)
	provider.poll(0.016)
	provider.poll(0.016)
	check(int(api.pumps) == pumps + 2, "every poll pumps run_callbacks once")
	check(not provider.start(), "READY cannot restart")
	provider.shutdown()
	provider.shutdown()
	check(int(provider.state) == SHUT_DOWN and int(api.shutdown_calls) == 1 and int(provider.shutdown_calls) == 1,
		"steamShutdown exactly once")
	pumps = int(api.pumps)
	provider.poll(1.0)
	check(int(api.pumps) == pumps and not provider.queue_achievement("ACH_FIRST_STEPS")
		and not provider.report_progress("ACH_SAND_SWEEPER", 3, 1000, false) and not provider.flush(),
		"a shut-down provider pumps and accepts nothing")
	check(not provider.start() and int(api.init_calls) == 1, "a shut-down provider never re-initializes")
	# Failed initialization: FAILED, never shut down (nothing was initialized).
	var refused := fake()
	refused.init_status = 1
	var no_init := provider_for(refused)
	check(not no_init.start() and int(no_init.state) == FAILED and not String(no_init.last_error).is_empty()
		and String(no_init.get_account_id()).is_empty(), "init status != 0 -> FAILED, no account")
	no_init.shutdown()
	check(int(refused.shutdown_calls) == 0 and int(no_init.state) == SHUT_DOWN, "a failed init is never shut down")
	# Another app reported: rejected before anything is sent, closed once.
	var other_app := fake()
	other_app.reported_app_override = APP + 1
	var mismatch := provider_for(other_app)
	check(not mismatch.start() and int(mismatch.state) == FAILED and String(mismatch.get_account_id()).is_empty(),
		"a mismatched app id is rejected")
	mismatch.shutdown()
	check(int(other_app.shutdown_calls) == 1 and int(other_app.count("setAchievement")) == 0, "closed exactly once, nothing sent")
	var anonymous := fake()
	anonymous.steam_id = 0
	var nobody := provider_for(anonymous)
	check(not nobody.start() and int(nobody.state) == FAILED and int(anonymous.shutdown_calls) == 1,
		"no signed-in account -> FAILED, closed")
	for bad_id: int in [0, 480]:
		var unused := fake()
		var invalid := provider_for(unused, bad_id)
		check(not invalid.start() and int(invalid.state) == FAILED and int(unused.init_calls) == 0,
			"app id %d: refused before initialization" % bad_id)
	# A backend without any of the methods: refusals, no exception.
	var bare := RefCounted.new()
	var empty: RefCounted = load(PROVIDER_PATH).new()
	empty.configure(bare, APP)
	empty.set_schema(schema())
	check(not empty.start() and int(empty.state) == FAILED, "missing methods -> FAILED without an exception")
	empty.poll(1.0)
	empty.shutdown()
	check(int(empty.state) == SHUT_DOWN, "and it still shuts down cleanly")
	var unconfigured: RefCounted = load(PROVIDER_PATH).new()
	check(not unconfigured.start() and int(unconfigured.state) == FAILED, "no backend configured -> FAILED")
	# Stats not loaded yet: the account is verified, writes wait for READY.
	var slow := fake()
	slow.stats_loaded = false
	var waiting := provider_for(slow)
	check(waiting.start() and int(waiting.state) == STARTING and String(waiting.get_account_id()) == str(STEAM_ID),
		"verified account while stats load (STARTING)")
	check(not waiting.queue_achievement("ACH_FIRST_STEPS") and not waiting.report_progress("ACH_SAND_SWEEPER", 3, 1000, false)
		and int(slow.count("setAchievement")) == 0 and int(slow.count("setStatInt")) == 0, "STARTING refuses writes")
	waiting.poll(0.5)
	check(int(waiting.state) == STARTING and int(slow.count_with("getAchievement", NAMES[0])) == 1, "no probe before its delay")
	slow.stats_loaded = true
	waiting.poll(0.6)
	check(int(waiting.state) == READY and int(waiting.get_sync_epoch()) == 1, "a later successful read -> READY")
	var never := fake()
	never.stats_loaded = false
	var hopeless := provider_for(never)
	hopeless.start()
	for _index in range(60):
		hopeless.poll(1.0)
	check(int(hopeless.state) == FAILED and int(never.count("getAchievement")) == 4, "readiness probes are bounded (4), then FAILED")
	hopeless.shutdown()
	check(int(never.shutdown_calls) == 1, "an initialized but failed provider is still shut down once")
	# configure() is only allowed before start().
	var late := ready_provider(fake())
	check(not late.configure(fake(), APP) and not late.set_schema(schema()), "backend and schema are fixed once started")


# ------------------------------------------------------------ achievements --

func _test_achievements() -> void:
	begin("achievements")
	var api := fake()
	var provider := ready_provider(api)
	check(provider.queue_achievement("ACH_FIRST_STEPS") and sets_of(api, "ACH_FIRST_STEPS") == 1
		and int(api.count("storeStats")) == 0, "a grant calls setAchievement at once; the store waits")
	check(StringName(provider.achievement_state("ACH_FIRST_STEPS")) == &"set", "state SET")
	check(provider.queue_achievement("ACH_DUNE_SURVIVOR") and provider.queue_achievement("ACH_FIRST_STEPS")
		and sets_of(api, "ACH_FIRST_STEPS") == 1, "a duplicate request is not set again")
	provider.poll(0.016)
	check(int(api.count("storeStats")) == 1, "simultaneous unlocks share ONE storeStats at the next poll")
	check(not provider.is_achievement_confirmed("ACH_FIRST_STEPS") and StringName(provider.achievement_state("ACH_DUNE_SURVIVOR")) == &"sent",
		"an accepted store is not a confirmation")
	provider.poll(0.016)
	check(provider.is_achievement_confirmed("ACH_FIRST_STEPS") and provider.is_achievement_confirmed("ACH_DUNE_SURVIVOR")
		and stored(api, "ACH_FIRST_STEPS"), "the matching OK callback confirms both")
	check(int(provider.informational_callbacks) >= 2, "user_achievement_stored is counted, informational only")
	check(provider.queue_achievement("ACH_FIRST_STEPS") and sets_of(api, "ACH_FIRST_STEPS") == 1, "a confirmed name is never sent again")
	check(not provider.queue_achievement("ACH_NOT_IN_SCHEMA") and sets_of(api, "ACH_NOT_IN_SCHEMA") == 0, "unknown names are refused")
	# Earlier unlock: Steam already has it before any write of ours.
	var earlier := fake()
	earlier.preset_remote(["ACH_INTO_THE_DEPTHS"], {})
	var veteran := ready_provider(earlier)
	check(veteran.queue_achievement("ACH_INTO_THE_DEPTHS") and veteran.is_achievement_confirmed("ACH_INTO_THE_DEPTHS")
		and sets_of(earlier, "ACH_INTO_THE_DEPTHS") == 0, "an earlier unlock is confirmed by a successful read, no write")
	veteran.poll(0.016)
	check(int(earlier.count("storeStats")) == 0, "nothing to store")
	# setAchievement refused: pending, bounded backoff, then success.
	var stubborn := fake()
	stubborn.set_achievement_result = false
	var retrying := ready_provider(stubborn)
	check(retrying.queue_achievement("ACH_GRAVE_SURVIVOR") and StringName(retrying.achievement_state("ACH_GRAVE_SURVIVOR")) == &"pending",
		"a false setAchievement keeps the request pending")
	retrying.poll(0.5)
	check(sets_of(stubborn, "ACH_GRAVE_SURVIVOR") == 1, "no retry before the backoff")
	retrying.poll(2.0)
	check(sets_of(stubborn, "ACH_GRAVE_SURVIVOR") == 2 and int(stubborn.count("storeStats")) == 0, "retried after 2 s, still nothing stored")
	stubborn.set_achievement_result = true
	retrying.poll(4.5)
	check(sets_of(stubborn, "ACH_GRAVE_SURVIVOR") == 3 and int(stubborn.count("storeStats")) == 1, "the next backoff step sets and stores")
	retrying.poll(0.1)
	check(retrying.is_achievement_confirmed("ACH_GRAVE_SURVIVOR") and int(retrying.get_status()["failures"]) == 0,
		"confirmed; the failure count resets")
	# storeStats refused, then a failed callback: never promoted from memory.
	var flaky := fake()
	flaky.store_result = false
	var storing := ready_provider(flaky)
	storing.queue_achievement("ACH_MIRROR_BREAKER")
	storing.poll(0.016)
	check(int(flaky.count("storeStats")) == 1 and StringName(storing.achievement_state("ACH_MIRROR_BREAKER")) == &"pending"
		and in_memory(flaky, "ACH_MIRROR_BREAKER"), "a false storeStats returns the batch to pending (memory says achieved)")
	storing.poll(1.0)
	check(int(flaky.count("storeStats")) == 1, "backoff: no immediate store storm")
	flaky.store_result = true
	flaky.callback_result = 2
	storing.poll(1.5)
	check(int(flaky.count("storeStats")) == 2 and sets_of(flaky, "ACH_MIRROR_BREAKER") == 2, "retry: set again, stored again")
	storing.poll(0.016)
	check(not storing.is_achievement_confirmed("ACH_MIRROR_BREAKER") and not stored(flaky, "ACH_MIRROR_BREAKER")
		and int(flaky.count_with("getAchievement", "ACH_MIRROR_BREAKER")) == 1,
		"a failed callback confirms nothing; reads after our own write are never trusted")
	flaky.callback_result = 1
	storing.poll(5.0)
	storing.poll(0.016)
	check(storing.is_achievement_confirmed("ACH_MIRROR_BREAKER") and stored(flaky, "ACH_MIRROR_BREAKER"), "an OK callback after the retry confirms")
	# Changes during an in-flight request stay pending.
	var busy := fake()
	var flight := ready_provider(busy)
	flight.queue_achievement("ACH_SOMEONE_WAS_HERE")
	flight.poll(0.016)
	check(StringName(flight.achievement_state("ACH_SOMEONE_WAS_HERE")) == &"sent", "A in flight")
	flight.queue_achievement("ACH_HUNTER_BECOMES_HUNTED")
	check(StringName(flight.achievement_state("ACH_HUNTER_BECOMES_HUNTED")) == &"set" and int(busy.count("storeStats")) == 1,
		"B set while A is in flight; no second store yet")
	flight.poll(0.016)
	check(flight.is_achievement_confirmed("ACH_SOMEONE_WAS_HERE") and not flight.is_achievement_confirmed("ACH_HUNTER_BECOMES_HUNTED")
		and int(busy.count("storeStats")) == 2, "A's callback confirms only A; B gets its own store")
	flight.poll(0.016)
	check(flight.is_achievement_confirmed("ACH_HUNTER_BECOMES_HUNTED"), "then B is confirmed")
	# A wrong game id is ignored; the real one confirms.
	flight.queue_achievement("ACH_ABOMINATION_SLAYER")
	flight.poll(0.016)
	busy.drop_callbacks = true
	busy.emit_stored(APP + 7, 1)
	check(not flight.is_achievement_confirmed("ACH_ABOMINATION_SLAYER") and int(flight.callbacks_ignored) == 1,
		"a callback for another game id is ignored")
	flight.poll(0.016)
	check(flight.is_achievement_confirmed("ACH_ABOMINATION_SLAYER"), "the queued matching callback confirms")
	# Missing callback: timeout, retry; the late answer is ignored.
	flight.queue_achievement("ACH_INTO_THE_DEPTHS")
	flight.poll(0.016)
	var stores := int(busy.count("storeStats"))
	flight.poll(10.0)
	check(not flight.is_achievement_confirmed("ACH_INTO_THE_DEPTHS") and bool(flight.get_status()["in_flight"]), "still waiting at 10 s")
	flight.poll(6.0)
	check(int(flight.timeouts) == 1 and StringName(flight.achievement_state("ACH_INTO_THE_DEPTHS")) == &"pending"
		and int(busy.count("storeStats")) == stores, "no callback within 15 s -> timeout, pending, backoff")
	busy.emit_stored(APP, 1)
	check(not flight.is_achievement_confirmed("ACH_INTO_THE_DEPTHS") and int(flight.callbacks_ignored) == 2,
		"a late callback after the timeout is ignored")
	busy.drop_callbacks = false
	flight.poll(2.5)
	flight.poll(0.016)
	check(flight.is_achievement_confirmed("ACH_INTO_THE_DEPTHS"), "the retry is confirmed")
	# No storms: bounded failures, then parked until a grant or flush.
	var down := fake()
	down.store_result = false
	var parked := ready_provider(down)
	parked.queue_achievement("ACH_RESTLESS_DEAD")
	for _index in range(400):
		parked.poll(5.0)
	check(int(down.count("storeStats")) == int(parked.MAX_STORE_FAILURES) and bool(parked.get_status()["parked"]),
		"after %d failed stores the provider parks (2000 s, no storm)" % int(parked.MAX_STORE_FAILURES))
	down.store_result = true
	check(parked.flush(), "a major event un-parks")
	parked.poll(2.5)
	parked.poll(0.016)
	check(parked.is_achievement_confirmed("ACH_RESTLESS_DEAD") and not bool(parked.get_status()["parked"]), "and the backlog is confirmed")


# ------------------------------------------------------------------- stats --

func _test_stats() -> void:
	begin("stats")
	var api := fake()
	var provider := ready_provider(api)
	check(provider.report_progress("ACH_SAND_SWEEPER", 500, 1000, false) and memory_stat(api, "STAT_SAND_SWEEPER") == 500
		and int(api.count_with("getStatInt", "STAT_SAND_SWEEPER")) == 1, "partial progress: absolute value, remote read once first")
	check(provider.report_progress("ACH_SAND_SWEEPER", 500, 1000, false) and stat_writes(api, "STAT_SAND_SWEEPER") == 1,
		"the same value is never written twice")
	provider.report_progress("ACH_SAND_SWEEPER", 999, 1000, false)
	provider.report_progress("ACH_SAND_SWEEPER", 1000, 1000, false)
	provider.report_progress("ACH_SAND_SWEEPER", 1500, 1000, false)
	check(memory_stat(api, "STAT_SAND_SWEEPER") == 999 and stat_writes(api, "STAT_SAND_SWEEPER") == 2
		and not in_memory(api, "ACH_SAND_SWEEPER"), "capped at goal - 1 until the local grant: Steam cannot auto-unlock")
	check(int(api.count("storeStats")) == 0, "stat-only changes are not stored at once")
	provider.poll(60.0)
	check(int(api.count("storeStats")) == 0, "nor after 60 s")
	provider.poll(61.0)
	check(int(api.count("storeStats")) == 1, "a stat-only batch is stored after 120 s")
	provider.poll(0.016)
	check(stored_stat(api, "STAT_SAND_SWEEPER") == 999 and int((provider.stat_state("STAT_SAND_SWEEPER") as Dictionary)["confirmed"]) == 999,
		"the stored value is confirmed by the callback")
	check(provider.report_progress("ACH_SAND_SWEEPER", 1000, 1000, true) and memory_stat(api, "STAT_SAND_SWEEPER") == 1000
		and in_memory(api, "ACH_SAND_SWEEPER"), "earned: the goal is written (Steam unlocks it in memory)")
	check(provider.queue_achievement("ACH_SAND_SWEEPER") and sets_of(api, "ACH_SAND_SWEEPER") == 1
		and int(api.count_with("getAchievement", "ACH_SAND_SWEEPER")) == 0,
		"the direct award is still dispatched at the stat maximum (no read after our own write)")
	provider.poll(0.016)
	provider.poll(0.016)
	check(provider.is_achievement_confirmed("ACH_SAND_SWEEPER") and stored_stat(api, "STAT_SAND_SWEEPER") == 1000, "both confirmed")
	check(not provider.report_progress("ACH_FIRST_STEPS", 1, 1, true) and not provider.report_progress("ACH_GROUNDED", 5, 30, false),
		"instant achievements have no stat; a goal disagreeing with the schema is refused")
	# Higher remote counts are kept; never lowered, never a delta.
	var remote := fake()
	remote.preset_remote([], {"STAT_GROUNDED": 20})
	var keeper := ready_provider(remote)
	check(keeper.report_progress("ACH_GROUNDED", 12, 25, false) and stat_writes(remote, "STAT_GROUNDED") == 0
		and memory_stat(remote, "STAT_GROUNDED") == 20, "a higher remote count is kept (no write)")
	check(keeper.report_progress("ACH_GROUNDED", 21, 25, false) and memory_stat(remote, "STAT_GROUNDED") == 21
		and remote.calls.has(["setStatInt", "STAT_GROUNDED", 21]), "a higher local value is written as an absolute value")
	check(keeper.report_progress("ACH_GROUNDED", 5, 25, false) and stat_writes(remote, "STAT_GROUNDED") == 1
		and memory_stat(remote, "STAT_GROUNDED") == 21, "a lower local value (e.g. after a reset) never lowers it")
	check(keeper.flush() and int(remote.count("storeStats")) == 1, "flush() stores stat-only progress at once (major event)")
	keeper.poll(0.016)
	check(stored_stat(remote, "STAT_GROUNDED") == 21, "confirmed")
	# A refused setStatInt is retried after the backoff.
	var picky := fake()
	picky.set_stat_result = false
	var later := ready_provider(picky)
	later.report_progress("ACH_LONG_NIGHT", 300, 600, false)
	check(stat_writes(picky, "STAT_LONG_NIGHT") == 1 and memory_stat(picky, "STAT_LONG_NIGHT") == -1, "a false setStatInt keeps the target")
	later.report_progress("ACH_LONG_NIGHT", 320, 600, false)
	check(stat_writes(picky, "STAT_LONG_NIGHT") == 1, "no write while the backoff runs")
	picky.set_stat_result = true
	later.poll(2.5)
	check(memory_stat(picky, "STAT_LONG_NIGHT") == 320 and stat_writes(picky, "STAT_LONG_NIGHT") == 2, "the newest target is written on retry")
	# Prerequisite cap: Two Ways Home needs Someone Was Here.
	var cap := fake()
	var capped := ready_provider(cap)
	capped.report_progress("ACH_TWO_WAYS_HOME", 2, 2, false)
	check(memory_stat(cap, "STAT_TWO_WAYS_HOME") == 1 and not in_memory(cap, "ACH_TWO_WAYS_HOME"),
		"progress past the goal with a missing prerequisite stays at goal - 1")
	capped.queue_achievement("ACH_TWO_WAYS_HOME")
	check(memory_stat(cap, "STAT_TWO_WAYS_HOME") == 2 and sets_of(cap, "ACH_TWO_WAYS_HOME") == 1, "the grant raises it to the goal")


# ----------------------------------------------------------------- service --

func _test_service() -> void:
	begin("service")
	var api := fake()
	api.preset_remote(["ACH_MIRROR_BREAKER"], {"STAT_DUG_OUT": 24})
	var store := steam_store(
		{"enemies_defeated": 997, "carrion_vultures_defeated": 23, "burrowing_scorpions_defeated": 23,
			"runs_completed": 8, "survival_victories": 1},
		{"survival_victory_characters": ["gunslinger"], "forgotten_shelter_identities": ["human", "mutated"]},
		{"endless_best_seconds": 590},
		["first_run_completed", "survival_victory"])
	var service: Node = await bound_service(api, store)
	var owner: ProfileOwner = service.profile_owner
	check(bool(service.platform_bound) and owner.kind == "steam" and owner.account == str(STEAM_ID)
		and owner.profile_id == "steam_" + str(STEAM_ID), "boot binds ProfileOwner.for_account(steam, SteamID64)")
	check(service.store == store and int(service.state) == SERVICE_UNLOADED, "the account is selected BEFORE any profile load")
	check(String(service.get_platform_status()["provider"]) == "steam" and String(service.get_platform_status()["session_provider"]) == "steam",
		"the adapter is the session provider")
	set_steam(true, APP)
	check(not bool(service.boot_platform(fake(), steam_store())), "no second binding")
	set_steam(false, 0)
	check(int(api.writes()) == 0, "nothing is written before the profile is loaded")
	service.ensure_loaded()
	await frames(4)
	check(int(service.state) == SERVICE_READY and int(service.platform_reconciles) == 1, "one reconciliation after the load")
	check(sets_of(api, "ACH_FIRST_STEPS") == 1 and sets_of(api, "ACH_DUNE_SURVIVOR") == 1 and int(api.count("storeStats")) == 1,
		"the old profile's local-only awards are uploaded in one store")
	check(stored(api, "ACH_FIRST_STEPS") and stored(api, "ACH_DUNE_SURVIVOR"), "and confirmed")
	check(memory_stat(api, "STAT_SAND_SWEEPER") == 997 and memory_stat(api, "STAT_GROUNDED") == 23 and memory_stat(api, "STAT_RESTLESS_DEAD") == 8
		and memory_stat(api, "STAT_LONG_NIGHT") == 590 and memory_stat(api, "STAT_SEASONED_SURVIVORS") == 1
		and memory_stat(api, "STAT_FULL_ROSTER") == 1, "partial progress of the old profile (counters, best, distinct characters)")
	check(memory_stat(api, "STAT_TWO_WAYS_HOME") == 1 and not in_memory(api, "ACH_TWO_WAYS_HOME"),
		"two identities without Someone Was Here: capped at 1, never auto-unlocked")
	check(stat_writes(api, "STAT_DUG_OUT") == 0 and memory_stat(api, "STAT_DUG_OUT") == 24, "the higher remote Dug Out count is kept")
	check(stored_stat(api, "STAT_SAND_SWEEPER") == 997, "stats were stored with the awards")
	check(not bool(service.is_achievement_earned(&"thirsting_saint_defeated")) and sets_of(api, "ACH_MIRROR_BREAKER") == 0
		and (service.get_profile() as ProfileData).get_counter(&"burrowing_scorpions_defeated") == 23,
		"nothing on Steam is imported into the profile")
	await frames(2)
	check(int(service.platform_reconciles) == 1, "no rescan on later frames")
	# Immediate kills: cumulative counters, capped stats, immediate grants.
	var stores := int(api.count("storeStats"))
	var live := reporter(service, ENDLESS)
	check(live.report_kill(&"carrion_vulture", 11) and memory_stat(api, "STAT_GROUNDED") == 24
		and memory_stat(api, "STAT_SAND_SWEEPER") == 998 and sets_of(api, "ACH_GROUNDED") == 0, "a kill: absolute partial progress")
	var writes_now := int(api.writes())
	check(not live.report_kill(&"carrion_vulture", 11) and int(api.writes()) == writes_now, "a duplicate kill token writes nothing")
	check(live.report_kill(&"carrion_vulture", 12) and sets_of(api, "ACH_GROUNDED") == 1 and memory_stat(api, "STAT_GROUNDED") == 25,
		"Grounded at 25: setAchievement at once, stat at the goal")
	check(live.report_kill(&"burrowing_scorpion", 13) and sets_of(api, "ACH_SAND_SWEEPER") == 1
		and memory_stat(api, "STAT_SAND_SWEEPER") == 1000, "Sand Sweeper at 1000 in the same frame")
	check(stat_writes(api, "STAT_DUG_OUT") == 0, "local 24 Scorpions do not lower or repeat the remote 24")
	check(live.report_kill(&"burrowing_scorpion", 14) and sets_of(api, "ACH_DUG_OUT") == 1 and memory_stat(api, "STAT_DUG_OUT") == 25,
		"Dug Out at 25")
	check(int(api.count("storeStats")) == stores, "kills alone never store synchronously")
	await frames(3)
	check(int(api.count("storeStats")) == stores + 1 and stored(api, "ACH_GROUNDED") and stored(api, "ACH_SAND_SWEEPER")
		and stored(api, "ACH_DUG_OUT"), "three grants in one frame share one store and are confirmed")
	stores = int(api.count("storeStats"))
	check(live.report_kill(&"walker", 15) and memory_stat(api, "STAT_SAND_SWEEPER") == 1000 and stat_writes(api, "STAT_SAND_SWEEPER") >= 1,
		"an earned stat stays at its goal")
	await frames(2)
	check(int(api.count("storeStats")) == stores, "stat-only progress waits for the batch")
	# Best time.
	check(live.report_elapsed(595.0) and memory_stat(api, "STAT_LONG_NIGHT") == 595 and sets_of(api, "ACH_LONG_NIGHT") == 0, "a new best: 595")
	check(live.report_elapsed(600.0) and sets_of(api, "ACH_LONG_NIGHT") == 1 and memory_stat(api, "STAT_LONG_NIGHT") == 600, "Long Night at 10:00")
	writes_now = int(api.writes())
	live.report_elapsed(30.0)
	check(int(api.writes()) == writes_now, "time never rolls back")
	live.run.abandon()
	check(int(api.count("storeStats")) == stores + 1 and int(service.platform_flushes) >= 1, "leaving the run stores at once")
	await frames(2)
	check(stored(api, "ACH_LONG_NIGHT") and stored_stat(api, "STAT_GROUNDED") == 25, "confirmed")
	# Distinct identities with the prerequisite: a milestone is a store point.
	stores = int(api.count("storeStats"))
	var shelter := reporter(service, ENDLESS)
	check(shelter.report_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, ProgressMetrics.IDENTITY_HUMAN)
		and sets_of(api, "ACH_SOMEONE_WAS_HERE") == 1 and sets_of(api, "ACH_TWO_WAYS_HOME") == 1
		and memory_stat(api, "STAT_TWO_WAYS_HOME") == 2, "Someone Was Here releases Two Ways Home (stat at its goal)")
	check(int(api.count("storeStats")) == stores + 1, "the milestone stores at once")
	shelter.run.abandon()
	await frames(3)
	check(stored(api, "ACH_SOMEONE_WAS_HERE") and stored(api, "ACH_TWO_WAYS_HOME"), "confirmed")
	# Results: distinct characters and completed runs; the result stores.
	stores = int(api.count("storeStats"))
	check(finish(reporter(service, SURVIVAL, SCATTER), true) and sets_of(api, "ACH_SEASONED_SURVIVORS") == 1
		and memory_stat(api, "STAT_SEASONED_SURVIVORS") == 2 and memory_stat(api, "STAT_RESTLESS_DEAD") == 9,
		"Seasoned Survivors at 2 characters; Restless Dead 9")
	check(memory_stat(api, "STAT_FULL_ROSTER") == 2 and not in_memory(api, "ACH_FULL_ROSTER") and sets_of(api, "ACH_FULL_ROSTER") == 0,
		"Full Roster partial: 2 of 3")
	check(int(api.count("storeStats")) == stores + 1, "a run result stores at once")
	await frames(3)
	check(finish(reporter(service, SURVIVAL, REAPER), true) and sets_of(api, "ACH_FULL_ROSTER") == 1
		and sets_of(api, "ACH_RESTLESS_DEAD") == 1 and memory_stat(api, "STAT_FULL_ROSTER") == 3
		and memory_stat(api, "STAT_RESTLESS_DEAD") == 10, "Full Roster and Restless Dead at their goals")
	await frames(3)
	for api_name: String in ["ACH_FIRST_STEPS", "ACH_DUNE_SURVIVOR", "ACH_GROUNDED", "ACH_SAND_SWEEPER", "ACH_DUG_OUT",
			"ACH_LONG_NIGHT", "ACH_SOMEONE_WAS_HERE", "ACH_TWO_WAYS_HOME", "ACH_SEASONED_SURVIVORS", "ACH_FULL_ROSTER",
			"ACH_RESTLESS_DEAD"]:
		check(stored(api, api_name) and sets_of(api, api_name) == 1, "%s stored exactly once" % api_name)
	for api_name: String in STATS:
		var progress: AchievementProgress = null
		for entry: AchievementProgress in service.get_achievement_progress_list():
			if entry.platform_api_name == api_name:
				progress = entry
		var expected := 0
		if progress != null:
			expected = progress.goal if progress.earned else mini(progress.raw_value, progress.goal - 1)
		check(progress != null and stored_stat(api, stat_of(api_name)) == maxi(expected, 24 if api_name == "ACH_DUG_OUT" else 0),
			"%s stored as the capped local progress" % stat_of(api_name))
	check(not bool(service.is_achievement_earned(&"thirsting_saint_defeated")), "the remote-only Mirror Breaker is still not local")
	# Tainted runs write nothing.
	var writes_before := int(api.writes())
	var tainted := reporter(service, SURVIVAL, GUN, false)
	tainted.report_kill(&"walker", 70)
	tainted.report_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"thirsting_saint")
	finish(tainted, true)
	await frames(3)
	check(int(api.writes()) == writes_before and not bool(service.is_achievement_earned(&"thirsting_saint_defeated")),
		"a tainted run sends nothing")
	check(int(service.get_platform_status()["backend"]["callbacks_accepted"]) >= 5, "callbacks were pumped by the service itself")
	await despawn(service)
	check(int(api.shutdown_calls) == 1, "exit shuts the adapter down once")


# ------------------------------------------------------------------ guards --

func _test_guards() -> void:
	begin("guards")
	# Debug leases: the session provider gets no request, keeps pumping.
	var api := fake()
	var service: Node = await bound_service(api, steam_store())
	service.ensure_loaded()
	await frames(3)
	var writes_before := int(api.writes())
	var reports_before := int(service.platform_progress_reports)
	var session: Variant = service.provider
	service.begin_debug_lease()
	check(String(service.get_platform_status()["provider"]) == "offline" and String(service.get_platform_status()["session_provider"]) == "steam",
		"a lease installs the offline provider; the session provider stays")
	var pumps := int(api.pumps)
	var debug := reporter(service, SURVIVAL, SCATTER)
	debug.report_kill(&"carrion_vulture", 1)
	debug.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	finish(debug, true)
	await frames(3)
	check(int(api.writes()) == writes_before and int(service.platform_progress_reports) == reports_before,
		"a debug profile writes nothing to Steam and reports no progress")
	check(int(api.pumps) > pumps, "callbacks are still pumped during the lease")
	service.end_debug_lease()
	check(service.provider == session and bool(service.get_platform_status()["syncing"]), "the session provider is restored")
	service.begin_debug_lease({"provider": session})
	check(service.provider != session, "a lease can never borrow the session provider")
	reporter(service, ENDLESS).report_kill(&"walker", 2)
	service.end_debug_lease()
	check(int(api.writes()) == writes_before, "still nothing written")
	# Pause: the single owner keeps pumping.
	paused = true
	pumps = int(api.pumps)
	await frames(3)
	check(int(api.pumps) >= pumps + 3, "the pump runs every frame while the tree is paused")
	paused = false
	# Erase: no Steam call, no import, remote state untouched.
	var live := reporter(service, ENDLESS)
	for token in [3, 4, 5]:
		live.report_kill(&"walker", token)
	live.report_elapsed(30.0)
	live.run.abandon()
	await frames(3)
	var stored_before: Dictionary = (api.stored_stats as Dictionary).duplicate()
	writes_before = int(api.writes())
	var erased: Dictionary = service.erase_local_progress()
	check(bool(erased["ok"]) and not (service.store as MemoryProfileStore).files.has((service.store as ProfileStore).path_of(ProfileStore.Copy.PRIMARY)),
		"the bound Steam profile can be deleted (its own folder only)")
	check(int(api.writes()) == writes_before and api.stored_stats == stored_before, "deleting makes no Steam call")
	var fresh := reporter(service, ENDLESS)
	fresh.report_kill(&"walker", 6)
	fresh.run.abandon()
	await frames(3)
	check(int(api.writes()) == writes_before and int(stored_before.get("STAT_SAND_SWEEPER", -1)) == 3
		and memory_stat(api, "STAT_SAND_SWEEPER") == 3, "lower fresh progress (1 of 3) never lowers Steam")
	check((service.get_profile() as ProfileData).get_counter(&"enemies_defeated") == 1, "and Steam never refills the fresh profile")
	await despawn(service)
	# READ_ONLY: a file of another account in this folder.
	var guarded := fake()
	var foreign := steam_store({"runs_completed": 4}, {}, {}, ["first_run_completed"], steam_owner(OTHER_ID))
	var read_only: Node = await bound_service(guarded, foreign)
	read_only.ensure_loaded()
	await frames(3)
	check(int(read_only.state) == SERVICE_READ_ONLY and int(read_only.platform_reconciles) == 0, "a foreign file: READ_ONLY, no reconciliation")
	var visitor := reporter(read_only, ENDLESS)
	visitor.report_kill(&"walker", 1)
	visitor.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	visitor.run.abandon()
	await frames(3)
	check(int(guarded.writes()) == 0 and bool(read_only.is_achievement_earned(&"cistern_trial_cleared")),
		"session progress stays local; nothing is sent for a read-only profile")
	await despawn(read_only)
	# Account switch mid-session: rejected before sending; no rebind.
	var switching := fake()
	var switched: Node = await bound_service(switching, steam_store())
	switched.ensure_loaded()
	await frames(3)
	switching.steam_id = OTHER_ID
	var after := reporter(switched, ENDLESS)
	after.report_kill(&"walker", 1)
	after.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	after.run.abandon()
	await frames(2)
	var backend: Dictionary = switched.get_platform_status()["backend"]
	check(int(switching.writes()) == 0 and String(backend["state"]) == "FAILED", "another signed-in account: FAILED before any write")
	check((switched.profile_owner as ProfileOwner).account == str(STEAM_ID) and not bool(switched.get_platform_status()["syncing"]),
		"the running profile keeps its owner and is never rebound")
	var ignored := int(backend["callbacks_ignored"])
	switching.emit_stored(APP, 1)
	check(int(switched.get_platform_status()["backend"]["callbacks_ignored"]) == ignored + 1, "late callbacks after the switch are ignored")
	await despawn(switched)
	check(int(switching.shutdown_calls) == 1, "still shut down exactly once")
	# App switch mid-session (adapter level).
	var moved := fake()
	var moving := ready_provider(moved)
	moved.reported_app_override = APP + 1
	check(not moving.queue_achievement("ACH_FIRST_STEPS") and sets_of(moved, "ACH_FIRST_STEPS") == 0 and int(moving.state) == FAILED,
		"another app id reported later: nothing is sent")
	# A store in flight, then the live account or app switches BEFORE any poll
	# or write: its user_stats_stored(ORIGINAL app id, OK or error) is ignored
	# and the provider fails closed. Delivered directly and by the pump.
	for race: Array in [["account", 1, "emit"], ["app", 1, "emit"], ["account", 2, "emit"], ["app", 2, "emit"],
			["account", 1, "pump"], ["app", 1, "pump"], ["account", 2, "pump"], ["app", 2, "pump"]]:
		var label := "%s switch, result %d, %s" % [String(race[0]), int(race[1]), String(race[2])]
		var raced := fake()
		var racing := ready_provider(raced)
		raced.drop_callbacks = String(race[2]) == "emit"
		raced.callback_result = int(race[1])
		racing.queue_achievement("ACH_FIRST_STEPS")
		racing.poll(0.016)
		check(int(raced.count("storeStats")) == 1 and bool(racing.get_status()["in_flight"])
			and StringName(racing.achievement_state("ACH_FIRST_STEPS")) == &"sent", "%s: one store in flight" % label)
		# A wrong game id on the unchanged live client: ignored, still READY.
		var ignored_now := int(racing.callbacks_ignored)
		raced.emit_stored(APP + 7, 1)
		check(int(racing.state) == READY and bool(racing.get_status()["in_flight"]) and int(racing.callbacks_ignored) == ignored_now + 1,
			"%s: a wrong game id before the switch is ignored without failing" % label)
		if String(race[0]) == "account":
			raced.steam_id = OTHER_ID
		else:
			raced.reported_app_override = APP + 1
		var accepted := int(racing.callbacks_accepted)
		ignored_now = int(racing.callbacks_ignored)
		var writes_now := int(raced.writes())
		if String(race[2]) == "emit":
			raced.emit_stored(APP, int(race[1]))
		else:
			racing.poll(0.016)
		check(int(racing.state) == FAILED and int(racing.callbacks_accepted) == accepted and int(racing.callbacks_ignored) == ignored_now + 1,
			"%s: the callback is ignored and the provider fails closed" % label)
		check(not racing.is_achievement_confirmed("ACH_FIRST_STEPS") and not bool(racing.get_status()["in_flight"])
			and int(racing.get_status()["failures"]) == 0, "%s: nothing confirmed, no retry scheduled" % label)
		racing.poll(20.0)
		check(not racing.queue_achievement("ACH_DUNE_SURVIVOR") and not racing.flush() and int(raced.writes()) == writes_now
			and int(racing.timeouts) == 0 and int(racing.callbacks_accepted) == accepted, "%s: no new stores or writes" % label)
		racing.shutdown()
		racing.shutdown()
		raced.emit_stored(APP, 1)
		check(int(racing.state) == SHUT_DOWN and int(raced.shutdown_calls) == 1 and int(raced.writes()) == writes_now
			and not racing.is_achievement_confirmed("ACH_FIRST_STEPS"), "%s: shut down exactly once, no exit store" % label)
	# Boot failures: offline local owner, the backend closed correctly.
	for boot_case: Array in [[480, 0], [0, 0], [APP, 1]]:
		var failing := fake()
		failing.init_status = int(boot_case[1])
		var probe: Node = await spawn_service()
		set_steam(true, boot_case[0])
		check(not bool(probe.boot_platform(failing, steam_store())) and (probe.profile_owner as ProfileOwner).is_local()
			and String(probe.get_platform_status()["provider"]) == "offline", "boot failure %s: offline and local" % str(boot_case))
		set_steam(false, 0)
		check(int(failing.shutdown_calls) == 0 and int(failing.writes()) == 0, "boot failure %s: nothing sent or closed" % str(boot_case))
		await despawn(probe)
	var wrong_store := fake()
	var picky: Node = await spawn_service()
	set_steam(true, APP)
	var other_store := MemoryProfileStore.new(steam_owner(OTHER_ID))
	check(not bool(picky.boot_platform(wrong_store, other_store)) and (picky.profile_owner as ProfileOwner).is_local(),
		"a store of another account is refused")
	set_steam(false, 0)
	check(int(wrong_store.shutdown_calls) == 1 and int(wrong_store.writes()) == 0, "the started adapter is closed once")
	# Load the offline profile (a memory copy: the real local file is never
	# read here), then no later boot may bind an account to it.
	picky.store = MemoryProfileStore.new(ProfileOwner.local_owner())
	picky.ensure_loaded()
	var late_api := fake()
	set_steam(true, APP)
	check(not bool(picky.boot_platform(late_api, steam_store())) and (late_api.calls as Array).is_empty()
		and (picky.profile_owner as ProfileOwner).is_local(), "after a profile load no account is ever bound (backend untouched)")
	set_steam(false, 0)
	await despawn(picky)
	# Exit: pending stat-only progress is flushed before the shutdown.
	var leaving := fake()
	var quitter: Node = await bound_service(leaving, steam_store())
	quitter.ensure_loaded()
	await frames(3)
	var exit_run := reporter(quitter, ENDLESS)
	exit_run.report_kill(&"walker", 1)
	var provider: RefCounted = quitter.provider
	check(memory_stat(leaving, "STAT_SAND_SWEEPER") == 1 and int(leaving.count("storeStats")) == 0, "pending stat-only progress")
	quitter.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(int(leaving.count("storeStats")) == 1 and stored_stat(leaving, "STAT_SAND_SWEEPER") == 1 and int(leaving.shutdown_calls) == 0,
		"the close request stores pending progress at once (one callback pump), before any shutdown")
	await despawn(quitter)
	check(int(leaving.count("storeStats")) == 1, "nothing left to store at exit")
	check(int(leaving.shutdown_calls) == 1 and int(provider.state) == SHUT_DOWN, "then exactly one steamShutdown")
	var order: Array = []
	for entry: Variant in leaving.calls:
		if String((entry as Array)[0]) in ["storeStats", "steamShutdown"]:
			order.append(String((entry as Array)[0]))
	check(order == ["storeStats", "steamShutdown"], "the store precedes the shutdown")
	check((leaving.get_signal_connection_list("user_stats_stored") as Array).is_empty(), "callbacks are disconnected")
	# The autoload of this plain test run stays offline.
	var gp: Node = root.get_node("GameProgress")
	check(not bool(gp.platform_bound) and String(gp.get_platform_status()["provider"]) == "offline"
		and (gp.profile_owner as ProfileOwner).is_local(), "the real GameProgress is offline and local")


# ------------------------------------------------------------------- cloud --

func _test_cloud() -> void:
	begin("cloud")
	var owner := steam_owner()
	check(owner != null and owner.profile_id == "steam_" + str(STEAM_ID), "profile id steam_<SteamID64>")
	var disk := ProfileStore.new(owner)
	check(disk.root_valid and disk.root == "user://profiles/steam_" + str(STEAM_ID), "folder user://profiles/steam_<SteamID64>")
	check(disk.path_of(ProfileStore.Copy.PRIMARY) == disk.root + "/" + CLOUD_FILE and ProfileStore.PRIMARY_FILE == CLOUD_FILE,
		"the one Auto-Cloud file is exactly profile.json")
	# The Auto-Cloud pattern is the exact name (glob semantics): only the
	# primary copy matches; temp, backup, quarantine, staged and marker never.
	for file_name in ProfileStore.erase_artifact_names():
		check(file_name.match(CLOUD_FILE) == (file_name == ProfileStore.PRIMARY_FILE)
			and not (ProfileStore.ERASE_STAGED_PREFIX + file_name).match(CLOUD_FILE),
			"%s: synced only if it is the primary copy" % file_name)
	check(not ProfileStore.ERASE_MARKER_FILE.match(CLOUD_FILE) and not (ProfileStore.QUARANTINE_FILE % 1).match(CLOUD_FILE),
		"the deletion marker and quarantined files are outside the pattern")
	check(ProfileStore.default_root(ProfileOwner.local_owner()) == "user://profiles/local" and disk.root != "user://profiles/local",
		"the offline local profile is a separate folder (no implicit migration)")
	for settings: String in ["user://input_settings.cfg", "user://audio_settings.cfg", "user://locale_settings.cfg"]:
		check(not settings.begins_with(ProfileStore.PROFILES_ROOT + "/"), "%s is outside every profile folder" % settings)
	check(ProfileOwner.for_account("steam", "") == null and ProfileOwner.for_account("steam", "12a") == null
		and ProfileOwner.for_account("steam", "123456789012345678901") == null and ProfileOwner.for_account("Steam", "42") == null,
		"malformed account ids never select a folder")
	# A save of a bound session lands in exactly that owner's profile.json.
	var api := fake()
	var store := steam_store()
	var service: Node = await bound_service(api, store)
	var live := reporter(service, ENDLESS)
	live.report_kill(&"walker", 1)
	live.run.abandon()
	await frames(2)
	check(service.flush_now(), "the bound profile saves")
	var primary := store.path_of(ProfileStore.Copy.PRIMARY)
	check(store.files.has(primary) and primary == disk.path_of(ProfileStore.Copy.PRIMARY), "written to user://profiles/steam_<id>/profile.json")
	var decoded: Dictionary = ProfileCodec.decode(String(store.files.get(primary, "")), owner)
	check(int(decoded.status) == ProfileCodec.Status.OK and (decoded.profile as ProfileData).owner_account == str(STEAM_ID)
		and (decoded.profile as ProfileData).owner_kind == "steam", "the file records its Steam owner")
	check(int(ProfileCodec.decode(String(store.files.get(primary, "")), ProfileOwner.local_owner()).status) == ProfileCodec.Status.FOREIGN_OWNER,
		"a cloud copy can never be read as the local profile")
	var outside := 0
	for path: Variant in store.files:
		if not String(path).begins_with(disk.root + "/"):
			outside += 1
	check(outside == 0, "no file outside the account folder")
	check(int(api.count("storeStats")) == 1 and stored_stat(api, "STAT_SAND_SWEEPER") == 1,
		"progress reaches Steam as a stat (one store at the run end), never as a cloud file write by the adapter")
	await despawn(service)


# ---------------------------------------------------------------- teardown --

func _test_teardown() -> void:
	begin("teardown")
	set_steam(false, 0)
	check(ProjectSettings.get_setting(ENABLED, null) is bool and not bool(ProjectSettings.get_setting(ENABLED, true)), "setting restored: disabled")
	check(int(ProjectSettings.get_setting(APP_ID_SETTING, -1)) == 0, "setting restored: no app id")
	for path: String in PERSISTED:
		check(FileAccess.get_sha256(path) == String(hashes[path]), "%s unchanged" % path)
	check(not DirAccess.dir_exists_absolute("user://profiles/steam_" + str(STEAM_ID))
		and not DirAccess.dir_exists_absolute("user://profiles/steam_" + str(OTHER_ID)), "no Steam profile folder was created on disk")
	var gp: Node = root.get_node("GameProgress")
	check(not bool(gp.platform_bound) and not gp.has_debug_lease(), "the real GameProgress was never bound or leased")
	check(not FileAccess.file_exists("res://steam_appid.txt"), "no app id file was created")
