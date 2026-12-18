class_name PlatformProvider
extends RefCounted

# ---------------------------------------------------------------------------
# PlatformProvider: the platform-neutral contract between local meta
# progression (the GameProgress autoload: profiles, achievements, unlocks) and
# a storefront backend. Every build creates the offline NullPlatformProvider
# first; only a build that explicitly opts in (ProjectSettings
# "undead_dunes/steam/enabled" plus a real app id, and a separately installed
# GodotSteam binding) may replace it with the Steam adapter in
# scripts/platform/steam/. No storefront autoload exists and no SDK is linked
# by this project. See docs/ARCHITECTURE.md "Platform seam" for the adapter
# contract and docs/STEAM_INTEGRATION_PLAN.md for the Steam setup.
#
# RULES OF THE SEAM
#   - Gameplay never talks to a provider. GameProgress owns local profiles
#     and decides unlocks; it MIRRORS local achievement grants to a provider
#     only while it is READY. A provider failure can never erase local
#     progress or grant a local reward.
#   - Achievement and stat names passed here are the PLATFORM API names; the
#     mapping from stable local IDs lives in authored data
#     (AchievementDefinition.platform_api_name), not in code.
#   - Implementations must not block, must not throw, and must report every
#     request as accepted/refused synchronously; confirmations arrive later
#     through poll().
#   - Concrete SDK classes (for example a GodotSteam-backed provider) are
#     loaded by path only after an availability check, so this project still
#     parses and imports on machines without any native extension.
#
# READINESS STATE MACHINE (one owner: the provider itself)
#   UNAVAILABLE  no backend (default build, non-Steam distribution, missing
#                extension, debug run with platform sync disabled)
#   STARTING     initialization requested, waiting for the backend
#   READY        requests may be queued and flushed
#   FAILED       initialization or the backend failed; local play continues
#   SHUT_DOWN    terminal; nothing is accepted any more
#   UNAVAILABLE -> STARTING -> READY | FAILED;  any -> SHUT_DOWN
#
# OPTIONAL ACCOUNT AND PROGRESS HOOKS (defaults: no account, refused, no-op)
#   get_account_kind() / get_account_id()  the platform account the backend
#       VERIFIED ("" = not account-bound: a plain achievement mirror).
#       GameProgress binds ProfileOwner.for_account(kind, id) from them
#       before the first profile load and only ever syncs that owner.
#   get_sync_epoch()  grows whenever the backend can accept a full
#       reconciliation from the local ledger (first READY, recovery).
#   report_progress(api_name, value, goal, earned)  absolute partial progress
#       of one local achievement (the backend decides its own stat rules).
#   flush_for_exit()  one best-effort upload right before shutdown().
#   get_status()  read-only diagnostics: never account ids or secrets.
# ---------------------------------------------------------------------------

enum State { UNAVAILABLE, STARTING, READY, FAILED, SHUT_DOWN }

const TRANSITIONS := {
	State.UNAVAILABLE: [State.STARTING, State.SHUT_DOWN],
	State.STARTING: [State.READY, State.FAILED, State.SHUT_DOWN],
	State.READY: [State.FAILED, State.SHUT_DOWN],
	State.FAILED: [State.STARTING, State.SHUT_DOWN],
	State.SHUT_DOWN: [],
}

var state: State = State.UNAVAILABLE
# Rejected transitions (diagnostics; a stale callback cannot revive a
# shut-down provider).
var rejected_transitions: int = 0
# Human-readable reason of the last failure (developer data, English).
var last_error := ""


func get_provider_id() -> StringName:
	return &"none"


func is_ready() -> bool:
	return state == State.READY


# Backends override: request initialization. Must not block.
func start() -> bool:
	return false


# Backends override: pump callbacks. Called by the owner every frame,
# INCLUDING while the tree is paused (the owner processes Always).
func poll(_delta: float) -> void:
	pass


# Backends override: mark an achievement for upload. Returns false when the
# request cannot be accepted now (the caller keeps its local record).
func queue_achievement(_api_name: String) -> bool:
	return false


# Backends override: true only after the backend CONFIRMED the unlock.
func is_achievement_confirmed(_api_name: String) -> bool:
	return false


# Backends override: upload queued changes. Rate limited by the caller.
func flush() -> bool:
	return false


func shutdown() -> void:
	_set_state(State.SHUT_DOWN)


# Backends override: the verified account kind ("steam"); "" = none.
func get_account_kind() -> String:
	return ""


# Backends override: the verified account id as decimal digits; "" = none.
func get_account_id() -> String:
	return ""


func get_sync_epoch() -> int:
	return 0


# Backends override: absolute progress of one local achievement. Returns
# false when the request cannot be accepted (the local record stays).
func report_progress(_api_name: String, _value: int, _goal: int, _earned: bool) -> bool:
	return false


# Backends override: a best-effort final upload; must not block.
func flush_for_exit() -> void:
	pass


func get_status() -> Dictionary:
	return {"provider": String(get_provider_id()), "state": State.keys()[state], "account_bound": false,
		"last_error": last_error}


func _set_state(next: State) -> bool:
	if not (TRANSITIONS[state] as Array).has(next):
		rejected_transitions += 1
		return false
	state = next
	return true
