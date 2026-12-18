extends SceneTree

# ---------------------------------------------------------------------------
# Platform seam regression (no SDK, no network). Verifies the
# PlatformProvider contract with the shipped NullPlatformProvider and a
# test-only fake, and that the project ships no storefront autoload, no
# enabled Steam setting or sample app id, and names Steam SDK calls only
# dynamically inside scripts/platform/steam/ (engine singleton lookup in the
# bootstrap alone). The adapter itself is covered by steam_progress.gd.
# Passing this suite says NOTHING about Steam itself; it is not Steamworks
# certification.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/platform_seam.gd
# Prints "PLATFORM SEAM checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const FAKE_SCRIPT := "res://tests/fixtures/fake_platform_provider.gd"
# The one folder allowed to name storefront SDK calls (dynamically only).
const ADAPTER_DIR := "res://scripts/platform/steam"
const STEAM_ENABLED := "undead_dunes/steam/enabled"
const STEAM_APP_ID := "undead_dunes/steam/app_id"
const UNAVAILABLE := 0
const STARTING := 1
const READY := 2
const FAILED := 3
const SHUT_DOWN := 4

var checks := 0
var failures := 0


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	_test_null_provider()
	_test_fake_provider()
	_test_no_storefront_wiring()
	print("PLATFORM SEAM checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func _test_null_provider() -> void:
	var provider := NullPlatformProvider.new()
	check(provider.get_provider_id() == &"offline" and provider.state == UNAVAILABLE, "null provider starts UNAVAILABLE")
	check(not provider.start() and provider.state == UNAVAILABLE and not provider.last_error.is_empty(),
		"null provider refuses to start and explains why")
	check(not provider.queue_achievement("ACH_TEST") and not provider.is_achievement_confirmed("ACH_TEST") \
		and not provider.flush() and not provider.is_ready(), "null provider accepts and confirms nothing")
	check(provider.get_account_kind().is_empty() and provider.get_account_id().is_empty() and provider.get_sync_epoch() == 0
		and not provider.report_progress("ACH_TEST", 1, 2, false) and not bool(provider.get_status().get("account_bound", true)),
		"null provider verifies no account and accepts no progress")
	provider.poll(0.016)
	provider.shutdown()
	check(provider.state == SHUT_DOWN, "shutdown is terminal")
	check(not provider._set_state(READY) and provider.rejected_transitions == 1, "a shut-down provider cannot be revived")


func _test_fake_provider() -> void:
	var provider = load(FAKE_SCRIPT).new()
	check(not provider.queue_achievement("ACH_A"), "requests before start are refused (caller keeps its local record)")
	check(provider.start() and provider.state == STARTING and not provider.is_ready(), "start moves to STARTING without blocking")
	check(not provider.queue_achievement("ACH_A"), "requests while STARTING are refused")
	provider.poll(0.016)
	check(provider.state == READY and provider.is_ready(), "the callback pump completes initialization")
	check(provider.queue_achievement("ACH_A") and provider.queue_achievement("ACH_A") and provider.queued.size() == 1,
		"duplicate requests are collapsed")
	check(not provider.is_achievement_confirmed("ACH_A"), "nothing is confirmed before a flush")
	check(provider.flush() and provider.is_achievement_confirmed("ACH_A") and provider.flushes == 1, "flush confirms queued requests")
	check(provider.queue_achievement("ACH_A") and provider.queued.is_empty(), "an already confirmed request is not queued again")
	var rejected: int = provider.rejected_transitions
	check(not provider._set_state(STARTING) and provider.rejected_transitions == rejected + 1, "READY cannot restart")
	provider.shutdown()
	provider.poll(0.016)
	check(provider.state == SHUT_DOWN and not provider.queue_achievement("ACH_B") and not provider.flush(), "shut down stays shut down")
	var failing = load(FAKE_SCRIPT).new()
	failing.fail_start = true
	check(not failing.start() and failing.state == FAILED and not failing.last_error.is_empty(), "a failed start reports FAILED")
	failing.fail_start = false
	check(failing.start() and failing.state == STARTING, "FAILED may retry")


func _test_no_storefront_wiring() -> void:
	for entry in ProjectSettings.get_property_list():
		var key := String(entry.name)
		if key.begins_with("autoload/"):
			var value := String(ProjectSettings.get_setting(key)).to_lower()
			check(not value.contains("steam") and not value.contains("platform"), "no storefront autoload (%s)" % key)
		# No automatic Steam initialization, embedded callback pump or app id
		# in any engine/extension setting of the project.
		if key.begins_with("steam/"):
			var setting: Variant = ProjectSettings.get_setting(key)
			check(not (setting is bool and setting) and not (setting is int and int(setting) != 0),
				"no enabled GodotSteam project setting (%s)" % key)
	# The opt-in is explicit and off by default, with no app id (and no
	# Valve sample application) in the shipped project.
	check(ProjectSettings.get_setting(STEAM_ENABLED, null) is bool and not bool(ProjectSettings.get_setting(STEAM_ENABLED, true)),
		"%s is present and false" % STEAM_ENABLED)
	check(ProjectSettings.get_setting(STEAM_APP_ID, null) is int and int(ProjectSettings.get_setting(STEAM_APP_ID, -1)) == 0,
		"%s is present and 0" % STEAM_APP_ID)
	var project_text := FileAccess.get_file_as_string("res://project.godot")
	var steam_lines := PackedStringArray()
	for line in project_text.split("\n"):
		if line.to_lower().contains("steam"):
			steam_lines.append(line.strip_edges())
	check(steam_lines == PackedStringArray(["steam/enabled=false", "steam/app_id=0"]),
		"project.godot holds exactly the disabled Steam defaults, no sample app id %s" % str(steam_lines))
	# Storefront SDK names may appear ONLY in the narrow adapter folder, and
	# even there only through dynamic calls: no static Steam.<member> access,
	# and the engine singleton is looked up in the bootstrap alone.
	var static_access := RegEx.create_from_string("\\bSteam\\.[A-Za-z_]")
	var offenders := PackedStringArray()
	var adapter_offenders := PackedStringArray()
	var adapter_files := 0
	for path in _files("res://scripts", ".gd"):
		var source := FileAccess.get_file_as_string(path)
		var in_adapter := path.begins_with(ADAPTER_DIR + "/")
		if source.contains("steam_appid") or static_access.search(source) != null:
			offenders.append(path)
		if not in_adapter and (source.contains("Steam.") or source.contains("steamInit") or source.contains("has_singleton")
				or source.contains("get_singleton") or source.contains("storeStats") or source.contains("setAchievement")):
			offenders.append(path)
		if in_adapter:
			adapter_files += 1
			if path != ADAPTER_DIR + "/steam_bootstrap.gd" and (source.contains("has_singleton") or source.contains("get_singleton")):
				adapter_offenders.append(path)
			if source.contains("class_name") or source.contains("preload(") or source.contains("OS.execute") \
					or source.contains("HTTPRequest") or source.contains("StreamPeer"):
				adapter_offenders.append(path)
	check(offenders.is_empty(), "no production script outside %s references a Steam SDK symbol %s" % [ADAPTER_DIR, str(offenders)])
	check(adapter_files == 2 and adapter_offenders.is_empty(),
		"the adapter folder holds exactly the bootstrap and the provider, dynamic only %s" % str(adapter_offenders))
	var provider_source := FileAccess.get_file_as_string(ADAPTER_DIR + "/steam_platform_provider.gd")
	check(provider_source.contains("&\"steamInitEx\", [app_id, false]") and not provider_source.contains("requestCurrentStats(")
		and not provider_source.contains("indicateAchievementProgress("),
		"explicit initialization without an embedded pump; no deprecated or progress-toast persistence calls")
	check(not FileAccess.file_exists("res://steam_appid.txt"), "no steam_appid.txt in the project")
	# A plain run: the real GameProgress stays offline and local.
	var gp: Node = root.get_node_or_null("GameProgress")
	check(gp != null and not bool(gp.get("platform_bound")) and StringName(gp.call("get_platform_status").get("provider", "")) == &"offline",
		"GameProgress keeps the offline provider in a plain build")
	check(gp != null and (gp.get("profile_owner") as ProfileOwner).is_local(), "GameProgress keeps the local owner in a plain build")


func _files(root_path: String, suffix: String) -> PackedStringArray:
	var result := PackedStringArray()
	for directory in DirAccess.get_directories_at(root_path):
		result.append_array(_files(root_path.path_join(directory), suffix))
	for file_name in DirAccess.get_files_at(root_path):
		if file_name.ends_with(suffix):
			result.append(root_path.path_join(file_name))
	return result
