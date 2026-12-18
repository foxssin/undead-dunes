extends RefCounted

# ---------------------------------------------------------------------------
# Test-only stand-in for the GodotSteam 4.x singleton: the same method and
# signal NAMES the Steam adapter calls dynamically, with deterministic,
# scriptable behaviour. No network, no native library, never shipped. It
# models what the adapter must cope with, not Steam itself:
#   - memory vs stored state: set* only changes memory; storeStats() queues
#     ONE user_stats_stored callback delivered by run_callbacks(), and only an
#     OK result copies memory to "stored"
#   - getAchievement / getStatInt answer from MEMORY (as Steam does), so a
#     read after our own write proves nothing
#   - increment-only INT stats in 0..max; a linked stat reaching its max
#     unlocks its achievement in memory by itself (Steam's progress stats)
#   - scripted failures: init status, wrong app/account, unloaded stats,
#     false set/store results, failed or missing callbacks
# Every call is logged in `calls` as [method, args...].
# ---------------------------------------------------------------------------

signal user_stats_stored(game_id: int, result: int)
signal user_achievement_stored(game_id: int, group_achieve: bool, achievement_name: String, current_progress: int, max_progress: int)

const RESULT_OK := 1
const RESULT_FAIL := 2

# Identity reported after initialization (a synthetic, clearly fake id).
var app_id: int = 0
var steam_id: int = 76561190000000042
var reported_app_override: int = -1
var init_status: int = 0
# Schema: achievement names; stat name -> [max, linked achievement or ""].
var achievement_names: Dictionary = {}
var stat_schema: Dictionary = {}
# Steam state.
var stats_loaded := true
var memory_achievements: Dictionary = {}
var stored_achievements: Dictionary = {}
var memory_stats: Dictionary = {}
var stored_stats: Dictionary = {}
# Scripted behaviour.
var set_achievement_result := true
var set_stat_result := true
var store_result := true
var callback_result: int = RESULT_OK
var drop_callbacks := false
var pending: Array = []
# Diagnostics.
var calls: Array = []
var initialized := false
var init_calls: int = 0
var shutdown_calls: int = 0
var pumps: int = 0


func define(achievements: Dictionary, stats: Dictionary) -> void:
	# achievements: api name -> true; stats: stat name -> [max, achievement].
	achievement_names = achievements.duplicate()
	stat_schema = stats.duplicate(true)


func count(method: String) -> int:
	var total := 0
	for entry: Variant in calls:
		if String((entry as Array)[0]) == method:
			total += 1
	return total


func count_with(method: String, argument: Variant) -> int:
	var total := 0
	for entry: Variant in calls:
		var call_entry := entry as Array
		if String(call_entry[0]) == method and call_entry.size() > 1 and call_entry[1] == argument:
			total += 1
	return total


func writes() -> int:
	return count("setAchievement") + count("setStatInt") + count("storeStats")


func preset_remote(achievements: Array, stats: Dictionary) -> void:
	# Progress already on Steam before this session (another machine).
	for api_name: Variant in achievements:
		memory_achievements[api_name] = true
		stored_achievements[api_name] = true
	for stat: Variant in stats:
		memory_stats[stat] = int(stats[stat])
		stored_stats[stat] = int(stats[stat])


# ------------------------------------------------------------- GodotSteam --

func steamInitEx(requested_app_id: int = 0, embed_callbacks: bool = false) -> Dictionary:
	calls.append(["steamInitEx", requested_app_id, embed_callbacks])
	init_calls += 1
	if init_status != 0:
		return {"status": init_status, "verbal": "fake init failure"}
	initialized = true
	app_id = requested_app_id
	return {"status": 0, "verbal": "Steamworks active."}


func getAppID() -> int:
	calls.append(["getAppID"])
	if not initialized:
		return 0
	return reported_app_override if reported_app_override >= 0 else app_id


func getSteamID() -> int:
	calls.append(["getSteamID"])
	return steam_id if initialized else 0


func run_callbacks() -> void:
	pumps += 1
	if not initialized:
		return
	var due := pending.duplicate()
	pending.clear()
	for entry: Variant in due:
		var job := entry as Dictionary
		var result := int(job.result)
		if result == RESULT_OK:
			for api_name: Variant in job.achievements:
				if not stored_achievements.has(api_name):
					stored_achievements[api_name] = true
					user_achievement_stored.emit(app_id, false, String(api_name), 0, 0)
			for stat: Variant in job.stats:
				stored_stats[stat] = int(job.stats[stat])
		user_stats_stored.emit(app_id, result)


func steamShutdown() -> void:
	calls.append(["steamShutdown"])
	shutdown_calls += 1
	initialized = false


func getAchievement(achievement_name: String) -> Dictionary:
	calls.append(["getAchievement", achievement_name])
	if not initialized or not stats_loaded or not achievement_names.has(achievement_name):
		return {"ret": false, "achieved": false}
	return {"ret": true, "achieved": memory_achievements.has(achievement_name)}


func setAchievement(achievement_name: String) -> bool:
	calls.append(["setAchievement", achievement_name])
	if not initialized or not stats_loaded or not set_achievement_result or not achievement_names.has(achievement_name):
		return false
	memory_achievements[achievement_name] = true
	return true


func getStatInt(stat_name: String) -> int:
	calls.append(["getStatInt", stat_name])
	return int(memory_stats.get(stat_name, 0))


func setStatInt(stat_name: String, value: int) -> bool:
	calls.append(["setStatInt", stat_name, value])
	if not initialized or not stats_loaded or not set_stat_result or not stat_schema.has(stat_name):
		return false
	var rule: Array = stat_schema[stat_name]
	# Increment-only, bounded 0..max (Steam refuses the write otherwise).
	if value < int(memory_stats.get(stat_name, 0)) or value < 0 or value > int(rule[0]):
		return false
	memory_stats[stat_name] = value
	var linked := String(rule[1])
	if not linked.is_empty() and value >= int(rule[0]):
		memory_achievements[linked] = true
	return true


func storeStats() -> bool:
	calls.append(["storeStats"])
	if not initialized or not store_result:
		return false
	if not drop_callbacks:
		pending.append({"result": callback_result, "achievements": memory_achievements.keys(),
			"stats": memory_stats.duplicate()})
	return true


# Test helpers that stand in for Steam delivering unrelated or late callbacks.
func emit_stored(game_id: int, result: int) -> void:
	user_stats_stored.emit(game_id, result)
