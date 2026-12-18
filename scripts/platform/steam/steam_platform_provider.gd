extends PlatformProvider

# ---------------------------------------------------------------------------
# SteamPlatformProvider: the optional GodotSteam 4.x adapter. Loaded BY PATH
# (steam_bootstrap.gd) only in a build that opted in; it never names a Steam
# class or compile-time symbol, so the project parses and runs without any
# native extension. Every backend call is dispatched dynamically on the
# injected Object (the "Steam" engine singleton in a real build, a fake in
# tests) after has_method(); a missing method or a wrongly typed result is a
# refusal, never an exception.
#
# BACKEND API USED (GodotSteam 4.x names)
#   steamInitEx(app_id, false) -> {"status": int, "verbal": String}, 0 = OK
#   getAppID() -> int, getSteamID() -> int (SteamID64), run_callbacks(),
#   steamShutdown(), getAchievement(name) -> {"ret": bool, "achieved": bool},
#   setAchievement(name) -> bool, getStatInt(name) -> int,
#   setStatInt(name, absolute) -> bool, storeStats() -> bool
#   signal user_stats_stored(game_id, result)   EResult OK = 1 confirms
#   signal user_achievement_stored(...)          informational only
# Not used: requestCurrentStats (deprecated), indicateAchievementProgress,
# clearAchievement / resetAllStats, timestamps (Valve records its own).
#
# LIFECYCLE (one owner: GameProgress polls every frame, also while paused)
#   configure(api, app_id) + set_schema(entries)   before start()
#   start()   steamInitEx with our own app id (never an embedded pump), then
#             getAppID must equal it and getSteamID must be a positive id:
#             the account is VERIFIED (STARTING). Any mismatch: FAILED.
#   poll()    run_callbacks(); while STARTING a successful getAchievement on
#             the first schema name means stats are loaded -> READY (bounded
#             probe retries, then FAILED). READY: timeouts, retries, stores.
#   shutdown() best-effort store, signals disconnected, steamShutdown()
#             exactly once (only if init succeeded). Terminal.
#
# ACHIEVEMENTS   queue_achievement(api): setAchievement at once (unless a
#   getAchievement read BEFORE any write of ours already says achieved: an
#   earlier unlock, confirmed without a write); storeStats at the next poll,
#   so simultaneous unlocks share one store. Confirmed ONLY by a matching
#   user_stats_stored(our app id, OK) for a store that contained it; a read
#   after our own write is never trusted (Steam answers from memory).
# PROGRESS STATS report_progress(api, value, goal, earned): achievements with
#   goal > 1 own the INT stat "STAT_" + api name without "ACH_". The absolute
#   value is goal when earned, else clamped to 0..goal-1 (Steam unlocks a
#   linked achievement by itself at the max, so the cap keeps prerequisites
#   and the local grant authoritative). Only rising values are written; an
#   untouched higher remote value is kept (increment-only, never a delta).
#   Stat-only changes are stored at most every STAT_BATCH_SECONDS, or at
#   flush() (run result, major events) and at exit.
# FAILURES  a false result, a failed callback or a missing callback
#   (STORE_TIMEOUT_SECONDS) returns the batch to pending with exponential
#   backoff; after MAX_STORE_FAILURES the provider parks until a new grant or
#   flush(). A callback without a store in flight, with another game id, or
#   after FAILED / SHUT_DOWN is ignored. getAppID / getSteamID are re-checked
#   before every send AND before any user_stats_stored is accepted (OK or
#   error); a change of app or account fails the provider for the rest of
#   the session: that callback is ignored, nothing is confirmed or sent.
# No account id, app id or backend text is ever printed; get_status() reports
# counts and flags only.
# ---------------------------------------------------------------------------

const ACCOUNT_KIND := "steam"
const INIT_OK := 0
const RESULT_OK := 1
const MAX_APP_ID := 4294967295
# Valve sample / test applications that must never ship as a default.
const SAMPLE_APP_IDS: Array[int] = [480]
const ACHIEVEMENT_PREFIX := "ACH_"
const STAT_PREFIX := "STAT_"
const STAT_BATCH_SECONDS := 120.0
const STORE_TIMEOUT_SECONDS := 15.0
const RETRY_BASE_SECONDS := 2.0
const RETRY_MAX_SECONDS := 300.0
const MAX_STORE_FAILURES := 6
const READY_PROBE_DELAYS: Array[float] = [1.0, 5.0, 30.0]

# Per achievement upload state.
enum Upload { PENDING, SET, SENT, CONFIRMED }

var app_id: int = 0
var _api: Object = null
var _initialized := false
var _account := ""
var _sync_epoch := 0
var _clock := 0.0

# Schema: api name -> goal; api name -> stat name (goal > 1 only).
var _goals: Dictionary = {}
var _stat_of: Dictionary = {}
var _probe_name := ""
var _probe_index := 0
var _probe_at := 0.0

# Achievement ledger: api name -> Upload; names we wrote this session.
var _uploads: Dictionary = {}
var _touched: Dictionary = {}
# Stat ledger (stat name -> int): wanted, accepted in memory, sent, confirmed.
var _stat_target: Dictionary = {}
var _stat_set: Dictionary = {}
var _stat_confirmed: Dictionary = {}
var _stat_touched: Dictionary = {}
var _stat_dirty_since := -1.0

# Store request in flight.
var _in_flight := false
var _in_flight_since := 0.0
var _in_flight_names: Array[String] = []
var _in_flight_stats: Dictionary = {}
var _urgent := false
var _retry_at := 0.0
var _failures := 0
var _parked := false
var _recovering := false

# Diagnostics (read-only for tests; never ids).
var init_calls: int = 0
var shutdown_calls: int = 0
var callback_pumps: int = 0
var store_calls: int = 0
var set_achievement_calls: int = 0
var set_stat_calls: int = 0
var callbacks_accepted: int = 0
var callbacks_ignored: int = 0
var informational_callbacks: int = 0
var timeouts: int = 0
var refused_calls: int = 0
var schema_problems := PackedStringArray()


func get_provider_id() -> StringName:
	return &"steam"


static func is_valid_app_id(value: Variant) -> bool:
	# A positive 32-bit Steam app id that is not a Valve sample application.
	if not (value is int):
		return false
	var number := int(value)
	return number > 0 and number <= MAX_APP_ID and not SAMPLE_APP_IDS.has(number)


static func stat_name_for(api_name: String, goal: int) -> String:
	# "ACH_SAND_SWEEPER", 1000 -> "STAT_SAND_SWEEPER"; instant (goal 1) -> "".
	if goal <= 1 or not api_name.begins_with(ACHIEVEMENT_PREFIX) or api_name.length() <= ACHIEVEMENT_PREFIX.length():
		return ""
	return STAT_PREFIX + api_name.substr(ACHIEVEMENT_PREFIX.length())


# ------------------------------------------------------------ configuration --

func configure(api: Object, configured_app_id: int) -> bool:
	# The injected backend entry: the GodotSteam singleton or a test fake.
	if state != State.UNAVAILABLE or _initialized:
		return false
	_api = api
	app_id = configured_app_id
	return true


func set_schema(entries: Array) -> bool:
	# entries: [{"api_name": String, "goal": int}, ...] from the local catalog.
	# Duplicate or malformed names are left out (and reported) so a data error
	# can never write to the wrong Steam name.
	if state != State.UNAVAILABLE and state != State.FAILED:
		return false
	_goals.clear()
	_stat_of.clear()
	schema_problems.clear()
	var seen: Dictionary = {}
	var dropped: Dictionary = {}
	for entry: Variant in entries:
		if not (entry is Dictionary):
			continue
		var api_name: Variant = (entry as Dictionary).get("api_name", "")
		var goal: Variant = (entry as Dictionary).get("goal", 0)
		if not (api_name is String) or not (goal is int) or not _is_schema_name(api_name) or int(goal) < 1:
			schema_problems.append("malformed schema entry")
			continue
		if seen.has(api_name):
			dropped[api_name] = true
			schema_problems.append("duplicate achievement name")
			continue
		seen[api_name] = int(goal)
	var stat_owner: Dictionary = {}
	for api_name: String in seen:
		if dropped.has(api_name):
			continue
		_goals[api_name] = seen[api_name]
		var stat := stat_name_for(api_name, seen[api_name])
		if stat.is_empty():
			continue
		if stat_owner.has(stat):
			_stat_of.erase(stat_owner[stat])
			schema_problems.append("duplicate stat name")
			continue
		stat_owner[stat] = api_name
		_stat_of[api_name] = stat
	# The readiness probe reads the first usable name in catalog order.
	_probe_name = ""
	for entry: Variant in entries:
		var candidate: Variant = (entry as Dictionary).get("api_name", "") if entry is Dictionary else ""
		if candidate is String and _goals.has(candidate):
			_probe_name = candidate
			break
	return not _goals.is_empty()


func get_stat_names() -> Dictionary:
	# api name -> stat name, a copy (tests, documentation review).
	return _stat_of.duplicate()


func _is_schema_name(text: String) -> bool:
	if not text.begins_with(ACHIEVEMENT_PREFIX) or text.length() > 64:
		return false
	for index in range(text.length()):
		var code := text.unicode_at(index)
		if not ((code >= 65 and code <= 90) or (code >= 48 and code <= 57) or code == 95):
			return false
	return true


# ---------------------------------------------------------------- lifecycle --

func start() -> bool:
	if not _set_state(State.STARTING):
		return false
	if not _initialized:
		if not is_valid_app_id(app_id):
			return _fail("No valid Steam app id is configured.")
		if _goals.is_empty() or _probe_name.is_empty():
			return _fail("No achievement schema is configured.")
		init_calls += 1
		var result: Variant = _call(&"steamInitEx", [app_id, false])
		if not (result is Dictionary) or not ((result as Dictionary).get("status", -1) is int) \
				or int((result as Dictionary).get("status", -1)) != INIT_OK:
			return _fail("Steam could not be initialized.")
		_initialized = true
		var reported_app: Variant = _call(&"getAppID")
		var reported_user: Variant = _call(&"getSteamID")
		if not (reported_app is int) or int(reported_app) != app_id:
			return _fail_and_close("Steam reported another app id.")
		if not (reported_user is int) or int(reported_user) <= 0:
			return _fail_and_close("Steam reported no signed-in account.")
		_account = str(int(reported_user))
		_connect_signals()
	elif not _identity_ok():
		return false
	_probe_index = 0
	_probe_at = _clock
	_probe_ready()
	return state == State.STARTING or state == State.READY


func poll(delta: float) -> void:
	if state == State.SHUT_DOWN or state == State.UNAVAILABLE:
		return
	_clock += maxf(delta, 0.0)
	if _initialized:
		callback_pumps += 1
		_call(&"run_callbacks")
	if state == State.STARTING:
		if _clock >= _probe_at:
			_probe_ready()
		return
	if state != State.READY:
		return
	if _in_flight and _clock - _in_flight_since >= STORE_TIMEOUT_SECONDS:
		timeouts += 1
		_on_store_failed()
	if not _parked and _clock >= _retry_at:
		_dispatch_pending()
	_maybe_store(_urgent)


func shutdown() -> void:
	if state == State.SHUT_DOWN:
		return
	if state == State.READY:
		flush_for_exit()
	_disconnect_signals()
	_close_backend()
	_in_flight = false
	_set_state(State.SHUT_DOWN)


func flush_for_exit() -> void:
	# One last attempt that ignores backoff and parking; never waits.
	if state != State.READY:
		return
	_parked = false
	_retry_at = 0.0
	_dispatch_pending()
	_maybe_store(true)
	if _initialized:
		callback_pumps += 1
		_call(&"run_callbacks")


func get_account_kind() -> String:
	return ACCOUNT_KIND if not _account.is_empty() else ""


func get_account_id() -> String:
	return _account


func get_sync_epoch() -> int:
	return _sync_epoch


func _probe_ready() -> void:
	# Stats are usable once one getAchievement read succeeds (no dependency
	# on the deprecated requestCurrentStats). Bounded retries, then FAILED.
	if not _identity_ok():
		return
	var read: Variant = _call(&"getAchievement", [_probe_name])
	if read is Dictionary and bool((read as Dictionary).get("ret", false)):
		if _set_state(State.READY):
			_sync_epoch += 1
		return
	if _probe_index >= READY_PROBE_DELAYS.size():
		_fail("Steam statistics did not become available.")
		return
	_probe_at = _clock + READY_PROBE_DELAYS[_probe_index]
	_probe_index += 1


# ------------------------------------------------------------- achievements --

func queue_achievement(api_name: String) -> bool:
	if not is_ready() or not _goals.has(api_name):
		refused_calls += 1
		return false
	# A grant always (re)enables uploads: a direct award is never parked.
	_unpark()
	var upload: int = int(_uploads.get(api_name, -1))
	if upload == Upload.CONFIRMED or upload == Upload.SET or upload == Upload.SENT:
		_raise_linked_stat(api_name)
		return true
	_uploads[api_name] = Upload.PENDING
	_dispatch_achievement(api_name)
	if state != State.READY:
		return false
	_raise_linked_stat(api_name)
	return true


func is_achievement_confirmed(api_name: String) -> bool:
	return int(_uploads.get(api_name, -1)) == Upload.CONFIRMED


func achievement_state(api_name: String) -> StringName:
	# &"none", &"pending", &"set", &"sent" or &"confirmed" (tests, inspector).
	match int(_uploads.get(api_name, -1)):
		Upload.PENDING:
			return &"pending"
		Upload.SET:
			return &"set"
		Upload.SENT:
			return &"sent"
		Upload.CONFIRMED:
			return &"confirmed"
	return &"none"


func flush() -> bool:
	# A major event (run result, milestone, explicit request): store now when
	# possible, otherwise as soon as the request in flight is answered.
	if not is_ready():
		return false
	_unpark()
	_urgent = true
	_maybe_store(true)
	return true


func _dispatch_achievement(api_name: String) -> void:
	if not _identity_ok():
		return
	if not _touched.has(api_name):
		# Read BEFORE any write of ours: Steam already knows an earlier unlock.
		var read: Variant = _call(&"getAchievement", [api_name])
		if read is Dictionary and bool((read as Dictionary).get("ret", false)) \
				and bool((read as Dictionary).get("achieved", false)):
			_uploads[api_name] = Upload.CONFIRMED
			return
	_touched[api_name] = true
	set_achievement_calls += 1
	var accepted: Variant = _call(&"setAchievement", [api_name])
	if accepted is bool and accepted:
		_uploads[api_name] = Upload.SET
		_urgent = true
	else:
		_uploads[api_name] = Upload.PENDING
		_schedule_retry()


func _raise_linked_stat(api_name: String) -> void:
	# A direct award always carries its stat to the goal as well.
	if _stat_of.has(api_name):
		report_progress(api_name, int(_goals[api_name]), int(_goals[api_name]), true)


# -------------------------------------------------------------------- stats --

func report_progress(api_name: String, value: int, goal: int, earned: bool) -> bool:
	if not is_ready() or not _stat_of.has(api_name):
		refused_calls += 1
		return false
	if int(_goals[api_name]) != goal:
		# The local rule and the reviewed schema disagree: never guess.
		refused_calls += 1
		return false
	var stat: String = _stat_of[api_name]
	var wanted := goal if earned else clampi(value, 0, goal - 1)
	if wanted <= _stat_floor(stat) or wanted <= int(_stat_target.get(stat, -1)):
		return true
	_stat_target[stat] = wanted
	if not _parked and _clock >= _retry_at:
		_dispatch_stat(stat, api_name)
	return true


func stat_state(stat: String) -> Dictionary:
	# {"target", "set", "confirmed"} (-1 = none). Tests and the inspector.
	return {"target": int(_stat_target.get(stat, -1)), "set": int(_stat_set.get(stat, -1)),
		"confirmed": int(_stat_confirmed.get(stat, -1))}


func _stat_floor(stat: String) -> int:
	return maxi(int(_stat_set.get(stat, -1)), int(_stat_confirmed.get(stat, -1)))


func _dispatch_stat(stat: String, api_name: String) -> void:
	var wanted := int(_stat_target.get(stat, -1))
	if wanted < 0 or wanted <= _stat_floor(stat) or not _identity_ok():
		return
	if not _stat_touched.has(stat):
		# Read BEFORE any write of ours: a higher remote count is kept.
		var remote: Variant = _call(&"getStatInt", [stat])
		if remote is int and int(remote) >= wanted:
			_stat_confirmed[stat] = int(remote)
			return
	_stat_touched[stat] = true
	# Our own write may make Steam unlock the linked achievement in memory, so
	# its later reads are never trusted as an earlier unlock either.
	_touched[api_name] = true
	set_stat_calls += 1
	var accepted: Variant = _call(&"setStatInt", [stat, wanted])
	if accepted is bool and accepted:
		_stat_set[stat] = wanted
		if _stat_dirty_since < 0.0:
			_stat_dirty_since = _clock
	else:
		_schedule_retry()


# ------------------------------------------------------------------- stores --

func _dispatch_pending() -> void:
	for api_name: String in _uploads.keys():
		if int(_uploads[api_name]) == Upload.PENDING:
			_dispatch_achievement(api_name)
			if state != State.READY:
				return
	for api_name: String in _stat_of:
		var stat: String = _stat_of[api_name]
		if int(_stat_target.get(stat, -1)) > _stat_floor(stat):
			_dispatch_stat(stat, api_name)
			if state != State.READY:
				return


func _has_unsent_stats() -> bool:
	for stat: String in _stat_set:
		if int(_stat_set[stat]) > int(_stat_confirmed.get(stat, -1)) and int(_in_flight_stats.get(stat, -1)) < int(_stat_set[stat]):
			return true
	return false


func _maybe_store(force: bool) -> void:
	# Parked (too many failures): only a new grant, flush() or the exit flush
	# un-parks; nothing retries on its own.
	if state != State.READY or _in_flight or _parked or _clock < _retry_at:
		return
	var names: Array[String] = []
	for api_name: String in _uploads.keys():
		if int(_uploads[api_name]) == Upload.SET:
			names.append(api_name)
	var stats_due := _has_unsent_stats()
	if names.is_empty() and not stats_due:
		_urgent = false
		return
	if names.is_empty() and not force and _clock - _stat_dirty_since < STAT_BATCH_SECONDS:
		return
	if not _identity_ok():
		return
	store_calls += 1
	var accepted: Variant = _call(&"storeStats")
	if not (accepted is bool and accepted):
		_on_store_failed()
		return
	_in_flight = true
	_in_flight_since = _clock
	_in_flight_names = names
	for api_name in names:
		_uploads[api_name] = Upload.SENT
	_in_flight_stats = {}
	for stat: String in _stat_set:
		if int(_stat_set[stat]) > int(_stat_confirmed.get(stat, -1)):
			_in_flight_stats[stat] = int(_stat_set[stat])
	_stat_dirty_since = -1.0
	_urgent = false


func _on_user_stats_stored(game_id: Variant = 0, result: Variant = -1) -> void:
	# The live app and account are re-checked BEFORE any result (OK or error)
	# is accepted: a callback delivered after a switch carries our app id but
	# can no longer be attributed to the verified account, so the provider
	# fails closed (nothing confirmed, nothing retried, nothing sent again).
	# An unchanged live client keeps READY whatever the callback says.
	if state != State.READY or not _identity_ok():
		callbacks_ignored += 1
		return
	if not _in_flight or not (game_id is int) or int(game_id) != app_id:
		callbacks_ignored += 1
		return
	callbacks_accepted += 1
	_in_flight = false
	if not (result is int) or int(result) != RESULT_OK:
		_mark_store_failed()
		return
	for api_name in _in_flight_names:
		if int(_uploads.get(api_name, -1)) == Upload.SENT:
			_uploads[api_name] = Upload.CONFIRMED
	for stat: String in _in_flight_stats:
		_stat_confirmed[stat] = maxi(int(_stat_confirmed.get(stat, -1)), int(_in_flight_stats[stat]))
	_in_flight_names = []
	_in_flight_stats = {}
	# Values set while the store was in flight are still due.
	if _has_unsent_stats() and _stat_dirty_since < 0.0:
		_stat_dirty_since = _clock
	_failures = 0
	_retry_at = 0.0
	if _recovering:
		_recovering = false
		_sync_epoch += 1


func _on_user_achievement_stored(_game_id: Variant = 0, _group: Variant = false, _name: Variant = "",
		_current: Variant = 0, _maximum: Variant = 0) -> void:
	# Informational only: never a confirmation (user_stats_stored is).
	informational_callbacks += 1


func _on_store_failed() -> void:
	_in_flight = false
	_mark_store_failed()


func _mark_store_failed() -> void:
	# The batch returns to pending: achievements are set again on retry and
	# a read after our own write is never taken as confirmation.
	for api_name in _in_flight_names:
		if int(_uploads.get(api_name, -1)) == Upload.SENT:
			_uploads[api_name] = Upload.PENDING
	for api_name: String in _uploads.keys():
		if int(_uploads[api_name]) == Upload.SET:
			_uploads[api_name] = Upload.PENDING
	for stat: String in _stat_set.keys():
		if int(_stat_set[stat]) > int(_stat_confirmed.get(stat, -1)):
			_stat_set.erase(stat)
	_in_flight_names = []
	_in_flight_stats = {}
	_stat_dirty_since = -1.0
	_recovering = true
	_schedule_retry()


func _schedule_retry() -> void:
	# One step of backoff per failed batch: several refusals in the same pass
	# (a reconciliation before Steam accepts writes) count once.
	if _parked or _retry_at > _clock:
		return
	_failures += 1
	if _failures >= MAX_STORE_FAILURES:
		_parked = true
		return
	var delay := minf(RETRY_BASE_SECONDS * pow(2.0, float(_failures - 1)), RETRY_MAX_SECONDS)
	_retry_at = maxf(_retry_at, _clock + delay)


func _unpark() -> void:
	if not _parked:
		return
	_parked = false
	_failures = 0
	_retry_at = _clock + RETRY_BASE_SECONDS


# ----------------------------------------------------------------- backend --

func _identity_ok() -> bool:
	# The app and the signed-in account must still be the ones verified at
	# start; otherwise nothing is ever sent again in this session.
	if not _initialized or _account.is_empty():
		return false
	var reported_app: Variant = _call(&"getAppID")
	var reported_user: Variant = _call(&"getSteamID")
	if reported_app is int and int(reported_app) == app_id and reported_user is int and str(int(reported_user)) == _account:
		return true
	_fail("The Steam app or account changed.")
	return false


func _call(method: StringName, arguments: Array = []) -> Variant:
	if _api == null or not is_instance_valid(_api) or not _api.has_method(method):
		return null
	return _api.callv(method, arguments)


func _connect_signals() -> void:
	if _api == null or not is_instance_valid(_api):
		return
	if _api.has_signal(&"user_stats_stored") and not _api.is_connected(&"user_stats_stored", _on_user_stats_stored):
		_api.connect(&"user_stats_stored", _on_user_stats_stored)
	if _api.has_signal(&"user_achievement_stored") and not _api.is_connected(&"user_achievement_stored", _on_user_achievement_stored):
		_api.connect(&"user_achievement_stored", _on_user_achievement_stored)


func _disconnect_signals() -> void:
	if _api == null or not is_instance_valid(_api):
		return
	if _api.has_signal(&"user_stats_stored") and _api.is_connected(&"user_stats_stored", _on_user_stats_stored):
		_api.disconnect(&"user_stats_stored", _on_user_stats_stored)
	if _api.has_signal(&"user_achievement_stored") and _api.is_connected(&"user_achievement_stored", _on_user_achievement_stored):
		_api.disconnect(&"user_achievement_stored", _on_user_achievement_stored)


func _close_backend() -> void:
	if not _initialized:
		return
	_initialized = false
	shutdown_calls += 1
	_call(&"steamShutdown")


func _fail(reason: String) -> bool:
	last_error = reason
	_in_flight = false
	_set_state(State.FAILED)
	return false


func _fail_and_close(reason: String) -> bool:
	_fail(reason)
	_disconnect_signals()
	_close_backend()
	_account = ""
	return false


func get_status() -> Dictionary:
	var pending := 0
	var confirmed := 0
	for api_name: String in _uploads:
		if int(_uploads[api_name]) == Upload.CONFIRMED:
			confirmed += 1
		else:
			pending += 1
	var stats_pending := 0
	for stat: String in _stat_target:
		if int(_stat_target[stat]) > int(_stat_confirmed.get(stat, -1)):
			stats_pending += 1
	return {"provider": "steam", "state": State.keys()[state], "account_bound": not _account.is_empty(),
		"initialized": _initialized, "pending_achievements": pending, "confirmed_achievements": confirmed,
		"pending_stats": stats_pending, "in_flight": _in_flight, "parked": _parked, "failures": _failures,
		"sync_epoch": _sync_epoch, "init_calls": init_calls, "shutdown_calls": shutdown_calls,
		"callback_pumps": callback_pumps, "store_calls": store_calls, "set_achievement_calls": set_achievement_calls,
		"set_stat_calls": set_stat_calls, "callbacks_accepted": callbacks_accepted, "callbacks_ignored": callbacks_ignored,
		"informational_callbacks": informational_callbacks, "timeouts": timeouts, "refused_calls": refused_calls,
		"schema_problems": schema_problems.size(), "last_error": last_error}
