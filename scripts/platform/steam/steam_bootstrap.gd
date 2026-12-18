extends RefCounted

# ---------------------------------------------------------------------------
# SteamBootstrap: the isolated backend lookup for the optional Steam build.
# GameProgress loads this script by path ONLY when the project setting
# "undead_dunes/steam/enabled" is true; plain builds never load it.
#
# create_provider(api_override, schema) returns a configured, NOT yet
# started SteamPlatformProvider, or null with `last_reason` set when:
#   - "undead_dunes/steam/enabled" is not true (default false)
#   - "undead_dunes/steam/app_id" is not a real positive app id (default 0;
#     Valve sample applications such as 480 are refused)
#   - no backend: no override and no "Steam" engine singleton (the
#     separately installed GodotSteam extension is absent)
# The singleton is looked up dynamically (Engine.has_singleton), so no
# Steam class or symbol is referenced at parse time. Tests pass a fake
# Object with the same method and signal names as api_override.
# No app id file is read or written, no network access and no automatic
# initialization happen here; the provider initializes explicitly in start().
# ---------------------------------------------------------------------------

const SETTING_ENABLED := "undead_dunes/steam/enabled"
const SETTING_APP_ID := "undead_dunes/steam/app_id"
const SINGLETON_NAME := "Steam"
const PROVIDER_PATH := "res://scripts/platform/steam/steam_platform_provider.gd"

var last_reason := ""


func is_enabled() -> bool:
	var value: Variant = ProjectSettings.get_setting(SETTING_ENABLED, false)
	return value is bool and value


func configured_app_id() -> int:
	# The configured id when it is valid, else 0.
	var value: Variant = ProjectSettings.get_setting(SETTING_APP_ID, 0)
	var adapter_script: Script = load(PROVIDER_PATH) as Script
	if adapter_script == null or not (value is int):
		return 0
	var probe: RefCounted = adapter_script.new()
	return int(value) if bool(probe.call(&"is_valid_app_id", value)) else 0


func find_backend() -> Object:
	if Engine.has_singleton(SINGLETON_NAME):
		return Engine.get_singleton(SINGLETON_NAME)
	return null


func create_provider(api_override: Object = null, schema: Array = []) -> PlatformProvider:
	last_reason = ""
	if not is_enabled():
		last_reason = "Steam integration is disabled in the project settings."
		return null
	var app_id := configured_app_id()
	if app_id == 0:
		last_reason = "No valid Steam app id is configured."
		return null
	var api: Object = api_override if api_override != null else find_backend()
	if api == null:
		last_reason = "The GodotSteam extension is not installed in this build."
		return null
	var adapter_script: Script = load(PROVIDER_PATH) as Script
	if adapter_script == null:
		last_reason = "The Steam adapter script could not be loaded."
		return null
	var provider: PlatformProvider = adapter_script.new() as PlatformProvider
	if provider == null or not bool(provider.call(&"configure", api, app_id)) \
			or not bool(provider.call(&"set_schema", schema)):
		last_reason = "The Steam adapter could not be configured."
		return null
	return provider
