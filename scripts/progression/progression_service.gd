extends Node

# ---------------------------------------------------------------------------
# GameProgress (autoload, see project.godot): the single owner of LOCAL,
# offline-first meta progression: the player profile, run facts, achievement
# and unlock policy, save batching and the optional platform mirror.
#
# WHY AN AUTOLOAD
# Progress must outlive scene changes (a result screen, Restart, Title) and
# be queried by menus before any run exists, like GameAudio and GameLocale.
# It owns no run state: each Arena holds its own ProgressRun and reports
# committed FACTS; this service alone turns facts into statistics,
# achievements and unlocks. Gameplay never talks to a platform provider.
#
# COLLABORATORS (pure models, no autoload identifiers)
#   ProfileOwner / ProfileData / ProfileCodec / ProfileStore   persistence
#   ProgressMetrics       supported metrics and how facts change them
#   ProgressionRules      deterministic achievement and unlock evaluation
#   UnlockPolicy          availability and safe fallbacks
#   ProgressionCatalog    registered data (data/progression/)
#   ProgressRun           one run's lifecycle and frozen facts
#   AchievementBanner     non-interactive notification (child node)
#
# STATE MACHINE (state_changed)
#   UNLOADED     nothing read yet. Loading is LAZY: the first query or run
#                reads the profile; startup never creates or rewrites a file
#   READY        profile in memory, saving allowed
#   SAVE_FAILED  the last save failed; progress stays in memory and the next
#                save request (or application exit) retries
#   READ_ONLY    the file belongs to a newer game version or another owner:
#                it is never overwritten; this session's progress stays in
#                memory only
#
# FACTS AND COMMITS
#   begin_run(facts)          Arena start; frozen character/mode/map and
#                             eligibility. Abandons any older active run.
#   run.record_milestone()    verified facts committed IMMEDIATELY (cistern
#                             trial clear, optional boss reward commit)
#   run.record_*()           eligible live kills, bosses and active time
#   run.record_progress()     catalog tracker facts (AchievementTracker):
#                             IMMEDIATE ones now, RESULT_ONLY ones at RESULT
#   run.finish(result)        completion statistics, committed ONCE at RESULT
#   run.abandon()             retain live facts, never fabricate a completion
# Gameplay systems report through an AchievementReporter bound to their run
# (the Arena owns one); nothing outside this service grants by id or writes
# the profile. get_achievement_progress() / get_achievement_progress_list()
# / get_metric_value() are the typed read-only lookups (Progress screen, the
# optional platform mirror).
# Every accepted change evaluates the catalog, emits achievement_earned /
# unlock_granted, announces new achievements once and requests ONE batched
# save at the end of the frame for grants/results. Ordinary runtime stats
# checkpoint every two real seconds or on abandonment/exit. Tainted runs
# (debug fixture, debug bypass) commit nothing at all.
#
# DEBUG / TEST LEASES
# begin_debug_lease(options) swaps in a temporary store (a MemoryProfileStore
# unless options.store is given), an optional catalog and provider, and
# disables notifications unless options.notifications is true. The previous
# profile, store and state are restored untouched by end_debug_lease().
# Leases nest. While any lease is held the real profile is never written and
# the session platform provider receives no request (only a provider the
# lease itself injected can, and only for a store of its own account).
#
# REWARD PRESENTATION (rich unlock notices; scripts/rewards/)
# Grants, saves and notification ELIGIBILITY stay here and are unchanged: a
# grant is recorded, emitted and its save requested exactly as before. Only
# the ANNOUNCEMENT of a newly granted world / character / Ultimate may be
# routed to a rich presenter instead of the compact banner:
#   register_notice_presenter(callable, run)  a live Arena's REVEAL owner
#   (RewardRevealController). A notice goes there only while notifications
#   are enabled AND the change came from a fact of THAT run (the accepted
#   fact currently being applied; a stale run never gets this far);
#   the presenter may refuse (RESULT, overflow), then the banner announces
#   the notice's exact legacy fallback (RewardNoticeModel FALLBACK). An
#   achievement bundled under such a notice is not announced separately.
#   release_notices(notices)  unshown notices handed back (RESULT, Title,
#   Restart): the banner announces their fallback, only within the same
#   store/lease epoch (a lease boundary drops them silently).
#   mark_notice_shown(notice)  a rich reveal was shown: its banner ids count
#   as announced (per-session dedupe, no duplicate legacy banner later).
# Loading, migration, lease defaults and debug runs stay quiet exactly as
# before (they never reach _after_change or are tainted).
#
# DELETE SAVEGAME (erase_local_progress; the Title's Controls page only)
# Refused (nothing changes) while a run or a secured reward window exists,
# while the tree is paused, or when the profile is READ_ONLY. Otherwise the
# CURRENT store runs ProfileStore.erase_profile() (the session owner's own
# folder only: the local profile, or a bound platform account's; under a
# lease that is the lease's store, never the real profile).
# On success (ERASED or ERASED_PENDING) the session is exactly a fresh
# start: a new ProfileData, not dirty, queued and runtime saves cancelled
# (store token bumped, so a deferred flush of the old profile is dropped and
# exit cannot write it back), notices/banners cleared, RunSession menu
# choices reset (reset_choices), then profile_changed and progress_erased.
# Settings files (input, audio, language) are never touched. No platform
# achievement is ever cleared or requested. REFUSED_PROTECTED (a newer or
# foreign file appeared) switches to READ_ONLY, exactly as loading it would.
# A pending deletion found while loading is completed right after the load.
#
# PLATFORM ACCOUNT AND SYNC (optional; docs/STEAM_INTEGRATION_PLAN.md)
# Every build starts with the offline NullPlatformProvider and the local
# owner. _ready() calls boot_platform(): only when the project setting
# "undead_dunes/steam/enabled" is true is scripts/platform/steam/ loaded by
# path; with a real app id and the GodotSteam singleton present the adapter
# starts and, once it VERIFIED an account, that account's owner
# (ProfileOwner.for_account("steam", <SteamID64>), folder
# user://profiles/steam_<SteamID64>/) replaces the local owner BEFORE the
# first profile load. Anything else stays offline and local for the whole
# session: no implicit migration, no later rebind, the local profile is
# never uploaded. The session provider (_session_provider) is polled from
# _process every frame, also while paused, flushed best-effort on exit and
# shut down exactly once.
# Sync rules (_platform_sync_target): an account-bound provider receives
# requests only for its own owner's profile in READY or SAVE_FAILED, never
# under a debug lease that did not inject it, never for a READ_ONLY
# (foreign / newer) file, never from tainted runs (they never reach
# _after_change), never from loading quietly or from erasure. Grants mirror
# at once (_mirror); after every accepted change the linked progress of
# achievements with goal > 1 is reported from ProgressionRules.progress_of
# (only values that changed reach the provider); run results, milestones and
# abandonment ask for a store (flush). Once per provider sync epoch (first
# READY, recovery after failures) reconcile_platform() replays the bound
# profile's local ledger; a fresh or erased profile simply has nothing to
# replay. Nothing read from a platform ever changes the profile.
# ---------------------------------------------------------------------------

signal state_changed(state: int)
signal profile_changed
signal achievement_earned(achievement_id: StringName)
signal unlock_granted(unlock_id: StringName)

enum State { UNLOADED, READY, SAVE_FAILED, READ_ONLY }

const COSMETICS := preload("res://data/progression/cosmetics.tres")
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const BANNER_SCRIPT := preload("res://scripts/ui/progression/achievement_banner.gd")
# ULTIMATES (scripts/ultimates/): pure rules on the same profile. CHANGED
# CONTRACT (skill trees): Ultimates are owned through a retained right or a
# skill tree purchase only; UltimateRules.evaluate() grants nothing from facts
# any more (the hook stays, so no duplicate notice can appear). Nothing here
# ever EQUIPS an Ultimate: the loadout is chosen in CharacterSelect and frozen
# per run (resolve_ultimate is the run-start gate).
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const UltimateRules := preload("res://scripts/ultimates/ultimate_rules.gd")
# PERMANENT ECONOMY (docs/ARCHITECTURE.md "Meta economy"): global Coins and per-character
# Skill Points live in the profile's typed economy section. Every eligible
# run fact (runtime checkpoint, RESULT, abandonment) is SETTLED here for the
# run's FROZEN character: only the positive delta over the per-run watermark
# is credited (MetaEconomyRules.apply_runtime), so no checkpoint, duplicate,
# reconciliation or late callback pays twice. The credited amounts are
# written back to the run's economy_receipt (result screen). Economy-only
# changes ride the ordinary runtime checkpoint cadence (RUNTIME_SAVE_SECONDS)
# and are flushed on RESULT, abandonment and exit; tainted runs and leases
# behave exactly as for every other fact.
# COIN REWARDS (docs/ARCHITECTURE.md "Coin rewards"): settlement credits
# Skill Point units only. Coins arrive solely as KIND_COIN_CLAIM facts (a
# collected ground pickup, an opened boss chest) and the separate Cistern
# trial claim. A Coin claim is accepted only from the CURRENT active run or
# from the ONE finished run whose secured reward window is open
# (_reward_run, see ProgressRun SECURED REWARD WINDOW); its source and fixed
# amount are read back from the run (take_coin_claim), never from the
# payload. Pickups ride the runtime checkpoint cadence (no per-pickup disk
# write); a boss chest saves like the trial claim. The window is closed by
# the run's real RESULT / Restart / Title, by begin_run() and at every lease
# boundary; a closed or replaced window never pays.
const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
# STARTING WORLDS AND CONTENT READINESS (future worlds): the one
# run-entry validation (pure; see run_entry_policy.gd). Earning a world
# (UnlockDefinition) and being able to PLAY it (MapDefinition.content_ready)
# are separate answers; a new world unlock is announced once by the banner.
const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
# REWARD PRESENTATION: pure builder of rich unlock notices (see header).
const RewardNotices := preload("res://scripts/rewards/reward_notice_model.gd")
# SKILL TREES (docs/ARCHITECTURE.md "Skill trees"). Purchases and the free full
# respec of ONE character are explicit player actions BETWEEN runs:
#   GATE        refused (zero mutation) while the profile is READ_ONLY or a
#               ProgressRun is ACTIVE (playing, paused, any choice, travel,
#               SECURED: begin_run until RESULT/abandonment). The menu lives in
#               Character Select only; a finished run's frozen build is a
#               snapshot, so nothing could change it anyway.
#   VALIDATION  SkillTreeRules validates the whole mutation first; a refusal
#               changes nothing and returns its reason.
#   CONTRACT    ACCEPTED-PENDING-SAVE: an accepted mutation applies wallet,
#               rank and ledger together to the ONE in-memory profile and is
#               flushed at once. If that save fails, the mutation stays
#               ACCEPTED in memory (state SAVE_FAILED) and every later save
#               request or the exit retries it, exactly like earned progress.
#               Each file the store writes is one whole profile, so a crash
#               leaves the newest valid copy either all-before or all-after
#               (a verified temp may legitimately hold the after state); no
#               rollback of the disk is pretended. Results report "saved"
#               separately, so the menu can tell a refusal from an accepted
#               but unsaved change.
#   SELECTION   a respec that removes a PAID Ultimate resets that character's
#               pre-run selection to NONE (never auto-equips the other one).
#   RUN BUILD   capture_run_build() is the Arena's run-start snapshot of the
#               spawned character's permanent stats (SkillTreeBuild).
const SkillTreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const SkillTreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const SKILL_TREE_READ_ONLY := &"read_only"
const SKILL_TREE_RUN_ACTIVE := &"run_active"
# SHARED PROGRESSION (docs/ARCHITECTURE.md "Shared progression"): the GLOBAL
# nodes (Cure pouch, packed Cure, Insight, level-up rerolls, passive
# slots), owned once for all characters and paid with the Skill Points of
# the character the player is viewing. Same GATE (read-only profile, any
# ACTIVE run) and the same ACCEPTED-PENDING-SAVE contract as the trees.
# purchase_shared_node / respec_shared are the only mutators; the shared
# respec is SEPARATE from the per-character respec (which never touches the
# shared nodes) and refunds every paid rank to its ORIGINAL payer.
# capture_run_build() freezes the shared effects together with the spawned
# character's core tree stats (SkillTreeBuild).
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
# PASSIVE LOADOUTS (docs/ARCHITECTURE.md "Passives"): equipable passives are
# OWNED through their origin (a character tree node, a shared node or an
# earned achievement; PassiveOrigins) and EQUIPPED per character (one free
# slot, Shared Passive Slots II / III). equip_passive() is the only loadout
# mutator: same GATE (read-only profile, any ACTIVE run) and the same
# ACCEPTED-PENDING-SAVE contract as the trees. Nothing is ever equipped
# automatically. A respec (character or shared) that removes ownership or
# slots clears the now-invalid equipment of EVERY character in the SAME
# accepted mutation (PassiveLoadoutRules.sanitize), so the next run never
# starts with it; a running build is a frozen snapshot and stays stable.
# PURCHASE QUOTES: get_purchase_quote() is the plain, LIVE description of
# one purchase (target rank, cost, payer, balance before/after, shortfall
# or refusal) for the shared purchase dialog. purchase_skill_node /
# purchase_shared_node accept the quoted target rank and cost; when the live
# state no longer matches them the purchase is REFUSED as "stale" (nothing
# changes), so a stale dialog can never execute a different transaction.
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveOrigins := preload("res://scripts/progression/passives/passive_origins.gd")
const PURCHASE_STALE := &"stale"
const SCOPE_CHARACTER := &"character"
const SCOPE_SHARED := &"shared"

signal skill_tree_changed(character_id: StringName)
signal shared_progression_changed
signal passive_loadout_changed(character_id: StringName)
# DELETE SAVEGAME: emitted after a successful deletion (fresh profile live).
signal progress_erased

# erase_local_progress() result codes.
const ERASE_DONE := &"erased"
const ERASE_DONE_PENDING := &"erased_pending"
const ERASE_FAILED := &"failed"
const ERASE_REFUSED_CONTEXT := &"refused_context"
const ERASE_REFUSED_READ_ONLY := &"refused_read_only"
const ERASE_REFUSED_PROTECTED := &"refused_protected"
const ERASE_REFUSED_SCOPE := &"refused_scope"
var erase_attempts: int = 0
var erases_completed: int = 0

var state: State = State.UNLOADED
var load_status: int = -1
var profile_owner: ProfileOwner
var store: ProfileStore
var catalog: ProgressionCatalog
var profile: ProfileData
var provider: PlatformProvider
var dirty := false
var notifications_enabled := true
var catalog_problems := PackedStringArray()
var banner: CanvasLayer

# Diagnostics (tests and the debug inspector).
var save_requests: int = 0
var saves_completed: int = 0
var save_failures: int = 0
var runs_started: int = 0
var tainted_runs: int = 0
var results_committed: int = 0
var milestones_committed: int = 0
# Accepted custom tracker entries that changed the profile.
var trackers_committed: int = 0
var rejected_facts: int = 0
var platform_requests: int = 0
var platform_skipped: int = 0
var ultimates_unlocked: int = 0
var economy_settlements: int = 0
# Reward Presentation diagnostics: notices routed to the rich presenter, and
# notices announced through the compact fallback after a release.
var rich_notices_routed: int = 0
var notices_released: int = 0
# Skill tree diagnostics: accepted mutations, refusals, accepted-but-unsaved.
var skill_tree_mutations: int = 0
var skill_tree_refusals: int = 0
var skill_tree_unsaved: int = 0
# Shared progression diagnostics.
var shared_mutations: int = 0
var shared_refusals: int = 0
var shared_unsaved: int = 0
var trial_claims_paid: int = 0
# Coin Rewards diagnostics: verified Coin claims credited / refused.
var coin_claims_paid: int = 0
var coin_claims_refused: int = 0
# Passive loadout diagnostics.
var passive_mutations: int = 0
var passive_refusals: int = 0
var passive_unsaved: int = 0
var loadouts_sanitized: int = 0
var stale_purchases: int = 0

const RUNTIME_SAVE_SECONDS := 2.0
var _runtime_save_remaining := -1.0
var _runtime_watermark: Dictionary = {}
var _active_run: ProgressRun
# The ONE finished run whose secured reward window is open (Coin claims only).
var _reward_run: ProgressRun = null
var _run_generation: int = 0
var _save_queued := false
var _store_token: int = 0
var _leases: Array[Dictionary] = []
var _exited := false
# REWARD PRESENTATION (see header): the one registered presenter, the run it
# presents for, its registration token and the keys routed this session.
var _notice_presenter: Callable = Callable()
var _notice_run: ProgressRun = null
var _notice_token: int = 0
var _routed_keys: Dictionary = {}
# The run whose fact is being applied right now (null otherwise).
var _fact_run: ProgressRun = null

# PLATFORM ACCOUNT AND SYNC (see header).
const STEAM_ENABLED_SETTING := "undead_dunes/steam/enabled"
const STEAM_BOOTSTRAP_PATH := "res://scripts/platform/steam/steam_bootstrap.gd"
var platform_bound := false
var platform_boot_note := ""
var platform_progress_reports: int = 0
var platform_reconciles: int = 0
var platform_flushes: int = 0
var _session_provider: PlatformProvider = null
var _platform_epoch_provider: PlatformProvider = null
var _platform_epoch: int = -1
var _platform_tick_msec: int = -1
# api name -> last progress value handed to the current sync target.
var _platform_reported: Dictionary = {}
var _platform_reported_for: PlatformProvider = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	profile_owner = ProfileOwner.local_owner()
	store = ProfileStore.new(profile_owner)
	catalog = _load_default_catalog()
	provider = NullPlatformProvider.new()
	_session_provider = provider
	catalog_problems = catalog.validate(_character_ids())
	if OS.is_debug_build():
		for problem in catalog_problems:
			push_warning("GameProgress catalog: " + problem)
	banner = BANNER_SCRIPT.new()
	banner.name = "AchievementBanner"
	add_child(banner)
	# Before anything can load the profile (loading is lazy).
	boot_platform()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_flush_for_exit()
		if _session_provider != null:
			_session_provider.flush_for_exit()


func _exit_tree() -> void:
	if _exited:
		return
	_exited = true
	_close_reward_window()
	if _active_run != null and _active_run.is_active():
		_active_run.abandon()
	_flush_for_exit()
	# The session provider is flushed best-effort and shut down exactly once
	# (a lease provider, if one is still installed, is shut down as before).
	if _session_provider != null:
		_session_provider.flush_for_exit()
		_session_provider.shutdown()
	if provider != null and provider != _session_provider:
		provider.shutdown()


# ------------------------------------------------------------------ loading --

func ensure_loaded() -> void:
	if state == State.UNLOADED:
		_load_from_store()


func _load_from_store() -> void:
	var loaded := store.load_profile()
	load_status = int(loaded.status)
	profile = loaded.profile
	dirty = false
	# ERASE_AMBIGUOUS: staged deletion files without a verified marker. Fresh
	# view, never saved, purged or revived (files kept for manual recovery).
	if load_status in [ProfileStore.LoadStatus.FUTURE_SCHEMA, ProfileStore.LoadStatus.FOREIGN_OWNER,
			ProfileStore.LoadStatus.ERASE_AMBIGUOUS]:
		_set_state(State.READ_ONLY)
	else:
		_set_state(State.READY)
	# DELETE SAVEGAME: a deletion the player confirmed was interrupted (a
	# verified marker exists). The profile is already fresh; remove the
	# leftover files now (a failure is retried by the next save, which
	# completes it before writing). The store refuses without the marker.
	if load_status == ProfileStore.LoadStatus.ERASE_PENDING and store.finish_pending_erase() != OK \
			and _leases.is_empty():
		push_warning("GameProgress: a pending savegame deletion could not be completed: " + store.last_error)
	if _leases.is_empty() and load_status not in [ProfileStore.LoadStatus.EMPTY, ProfileStore.LoadStatus.LOADED]:
		push_warning("GameProgress: profile load %s: %s" % [ProfileStore.LoadStatus.keys()[load_status],
			"; ".join(PackedStringArray(loaded.notes))])
	# Grants that newer catalog data makes due are re-derived quietly on
	# every load: no notification, no platform request and no save until the
	# player commits new progress. (A bound platform account replays the
	# local ledger later, once per sync epoch: reconcile_platform.)
	ProgressionRules.evaluate(profile, catalog)
	profile_changed.emit()


func _load_default_catalog() -> ProgressionCatalog:
	var loaded: Resource = load(CATALOG_PATH) if ResourceLoader.exists(CATALOG_PATH) else null
	var result := loaded as ProgressionCatalog
	if result == null:
		push_warning("GameProgress: %s is missing; no achievements or unlock rules are active." % CATALOG_PATH)
		result = ProgressionCatalog.new()
	return result


func _set_state(next: State) -> void:
	if state == next:
		return
	state = next
	state_changed.emit(int(next))


# ------------------------------------------------------------------ queries --

func get_profile() -> ProfileData:
	# Read-only view for menus and tests. Never modify the returned object.
	ensure_loaded()
	return profile


func is_read_only() -> bool:
	ensure_loaded()
	return state == State.READ_ONLY


func is_achievement_earned(achievement_id: StringName) -> bool:
	ensure_loaded()
	return profile.has_achievement(achievement_id)


func get_earned_count() -> int:
	ensure_loaded()
	var earned := 0
	for definition in catalog.achievements:
		if definition != null and profile.has_achievement(definition.id):
			earned += 1
	return earned


func get_achievement_views() -> Array[Dictionary]:
	# Plain data for the Progress screen. Names are English source messages.
	# "icon" is the art for the CURRENT state (AchievementDefinition
	# display_icon: the earned / unearned pair, else the one-icon fallback,
	# else null) and "icon_exact" says it is a state-specific pair drawn as
	# authored (never tinted). Display only: never affects earning, values or
	# the profile.
	ensure_loaded()
	var views: Array[Dictionary] = []
	for definition in catalog.achievements:
		if definition == null:
			continue
		var earned := profile.has_achievement(definition.id)
		var value := definition.goal if earned else mini(ProgressionRules.metric_value(profile, definition, catalog), definition.goal)
		var missing := PackedStringArray()
		if not earned:
			for required in definition.prerequisites:
				if not profile.has_achievement(required):
					var other := catalog.get_achievement(required)
					missing.append(other.display_name if other != null else String(required))
		views.append({"id": definition.id, "name": definition.display_name, "description": definition.description,
			"value": value, "goal": definition.goal, "earned": earned, "missing": missing,
			"icon": definition.display_icon(earned), "icon_exact": definition.has_icon_pair()})
	return views


func get_achievement_progress(achievement_id: StringName) -> AchievementProgress:
	# Typed, read-only snapshot of ONE catalog achievement (null = unknown id).
	# For menus and the optional platform mirror (progress stats);
	# it never grants or changes anything.
	ensure_loaded()
	var definition := catalog.get_achievement(achievement_id)
	if definition == null:
		return null
	return ProgressionRules.progress_of(profile, catalog, definition)


func get_achievement_progress_list() -> Array[AchievementProgress]:
	# Every catalog achievement in catalog order (see get_achievement_progress).
	ensure_loaded()
	var result: Array[AchievementProgress] = []
	for definition in catalog.achievements:
		if definition != null:
			result.append(ProgressionRules.progress_of(profile, catalog, definition))
	return result


func get_metric_value(metric: StringName, subject: StringName = &"") -> int:
	# The stored value of a built-in metric or catalog tracker (0 = unknown).
	ensure_loaded()
	return ProgressionRules.metric_kind_value(profile, catalog, metric, subject)


func get_content_views() -> Array[Dictionary]:
	ensure_loaded()
	var views: Array[Dictionary] = []
	for rule in catalog.unlocks:
		if rule == null:
			continue
		var available := UnlockPolicy.is_available(catalog, profile, rule.target_kind, rule.target_id)
		var missing := PackedStringArray()
		for definition in UnlockPolicy.missing_requirements(catalog, profile, rule.target_kind, rule.target_id):
			missing.append(definition.display_name)
		var content_ready := true
		if rule.target_kind == UnlockDefinition.TargetKind.STARTING_MAP:
			content_ready = RunEntryPolicy.is_ready(catalog, rule.target_id)
		views.append({"id": rule.id, "kind": int(rule.target_kind), "target_id": rule.target_id,
			"name": _target_name(rule), "default": rule.default_available, "available": available,
			"missing": missing, "ready": content_ready})
	return views


func get_starting_map_views() -> Array[Dictionary]:
	# Plain data for the pre-run world cards (MapSelection) and the confirmed
	# world summary (CharacterSelect): one entry per registered starting world
	# in catalog order. "startable" = available AND content-ready (the same
	# answer check_run_entry gives).
	ensure_loaded()
	var views: Array[Dictionary] = []
	for map in catalog.starting_maps:
		if map == null:
			continue
		var available := is_starting_map_available(map.id)
		var missing := get_missing_requirement_names(UnlockDefinition.TargetKind.STARTING_MAP, map.id)
		views.append({"id": map.id, "name": map.display_name, "available": available, "ready": map.content_ready,
			"startable": available and map.content_ready, "missing": missing, "hint": map.locked_hint})
	return views


func is_starting_map_ready(map_id: StringName) -> bool:
	ensure_loaded()
	return RunEntryPolicy.is_ready(catalog, map_id)


func check_run_entry(selected_map_id: StringName, arena_map_id: StringName = &"", bypass_lock: bool = false) -> Dictionary:
	# THE run-entry validation of the selected starting world (MapSelection
	# Confirm, CharacterSelect Play and the Arena's run entry gate). Read-only.
	# See RunEntryPolicy.
	ensure_loaded()
	return RunEntryPolicy.check(catalog, profile, selected_map_id, arena_map_id, bypass_lock)


func is_character_available(character_id: StringName) -> bool:
	ensure_loaded()
	return UnlockPolicy.is_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, character_id)


func is_starting_map_available(map_id: StringName) -> bool:
	ensure_loaded()
	return UnlockPolicy.is_available(catalog, profile, UnlockDefinition.TargetKind.STARTING_MAP, map_id)


func get_missing_requirement_names(kind: UnlockDefinition.TargetKind, target: StringName) -> PackedStringArray:
	ensure_loaded()
	var names := PackedStringArray()
	for definition in UnlockPolicy.missing_requirements(catalog, profile, kind, target):
		names.append(definition.display_name)
	return names


func first_available_character_index() -> int:
	# Catalog index (RunSession.selected_character) of the first available
	# character in MENU order, or -1 when nothing is available.
	ensure_loaded()
	var order: Array[int] = CHARACTERS.get_menu_order()
	var ids: Array[StringName] = []
	for index in order:
		ids.append(CHARACTERS.get_definition(index).id)
	var position := UnlockPolicy.first_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, ids)
	return order[position] if position >= 0 else -1


func first_available_starting_map() -> MapDefinition:
	ensure_loaded()
	for map in catalog.starting_maps:
		# A future world (content not ready) is never a fallback.
		if map != null and map.content_ready and is_starting_map_available(map.id):
			return map
	return null


func resolve_run_start(requested_index: int, map_id: StringName, bypass_allowed: bool) -> Dictionary:
	# THE run-start gate (called by the Arena before its Player is ready).
	# A locked character or starting world is replaced by the first
	# available one; only an explicit debug fixture may keep it, which
	# taints that run ("bypass").
	ensure_loaded()
	var index := clampi(requested_index, 0, CHARACTERS.count() - 1)
	var result := {"character_index": index, "map_available": true, "fallback_map": null, "bypass": false}
	var character: CharacterDefinition = CHARACTERS.get_definition(index)
	if not is_character_available(character.id):
		if bypass_allowed:
			result.bypass = true
		else:
			var fallback := first_available_character_index()
			if fallback >= 0:
				result.character_index = fallback
	if map_id != &"" and not is_starting_map_available(map_id):
		if bypass_allowed:
			result.bypass = true
		else:
			result.map_available = false
			result.fallback_map = first_available_starting_map()
	return result


func get_status() -> Dictionary:
	# {"message": source message, "warning": bool} for the Progress screen.
	# Never a file path or developer error text.
	ensure_loaded()
	if state == State.READ_ONLY:
		if load_status == ProfileStore.LoadStatus.FOREIGN_OWNER:
			return {"message": LocText.mark("progress.this_progress_file_belongs_to"), "warning": true}
		if load_status == ProfileStore.LoadStatus.ERASE_AMBIGUOUS:
			# Reuses an existing localized message: the leftovers cannot be
			# interpreted, a fresh profile is shown and every file is kept.
			return {"message": LocText.mark("progress.progress_file_could_not_be"), "warning": true}
		return {"message": LocText.mark("progress.this_progress_file_is_from"), "warning": true}
	if state == State.SAVE_FAILED:
		return {"message": LocText.mark("progress.progress_could_not_be_saved"), "warning": true}
	if load_status == ProfileStore.LoadStatus.RECOVERED:
		return {"message": LocText.mark("progress.progress_was_restored_from_backup"), "warning": false}
	if load_status == ProfileStore.LoadStatus.UNREADABLE:
		return {"message": LocText.mark("progress.progress_file_could_not_be"), "warning": true}
	if not _leases.is_empty():
		return {"message": LocText.mark("progress.developer_session_progress_is_not"), "warning": false}
	return {"message": LocText.mark("progress.progress_is_saved_on_this"), "warning": false}


func get_catalog() -> ProgressionCatalog:
	return catalog


func _target_name(rule: UnlockDefinition) -> String:
	match rule.target_kind:
		UnlockDefinition.TargetKind.CHARACTER:
			for definition: CharacterDefinition in CHARACTERS.DEFINITIONS:
				if definition.id == rule.target_id:
					return definition.display_name
		UnlockDefinition.TargetKind.STARTING_MAP:
			var map := catalog.get_starting_map(rule.target_id)
			if map != null:
				return map.display_name
	return String(rule.target_id)


func _character_ids() -> Array:
	var ids: Array = []
	for definition: CharacterDefinition in CHARACTERS.DEFINITIONS:
		ids.append(definition.id)
	return ids


# --------------------------------------------------------------------- runs --

func begin_run(facts: Dictionary) -> ProgressRun:
	# facts: "character_id", "mode", "starting_map_id", "eligible",
	# "taint_reason". Returns the run object the caller reports to.
	ensure_loaded()
	# A newer run ends any open secured reward window first (Coin Rewards).
	_close_reward_window()
	if _active_run != null and _active_run.is_active():
		_active_run.abandon()
	_run_generation += 1
	var run := ProgressRun.new(_run_generation, facts, _on_run_fact, catalog.trackers)
	_active_run = run
	_runtime_watermark = {}
	runs_started += 1
	if run.is_tainted():
		tainted_runs += 1
	return run


func get_active_run() -> ProgressRun:
	return _active_run


func _on_run_fact(run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
	# REWARD PRESENTATION: remember which run delivered the fact while it is
	# applied, so its grants can be offered to that run's own presenter (a
	# secured finale commits its result while the Arena is still in SECURED).
	_fact_run = run
	var accepted := _apply_run_fact(run, kind, payload)
	_fact_run = null
	return accepted


func _apply_run_fact(run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
	# Only the CURRENT run may report. A replaced Arena, a run from before a
	# lease boundary or a duplicate result is rejected here. The ONE exception
	# (Coin Rewards): the finished run of an open secured reward window may
	# still deliver Coin claims and close its window; nothing else.
	if run != null and kind == ProgressRun.KIND_REWARD_CLOSE:
		return _on_reward_window_closed(run)
	if run != null and run == _reward_run and kind == ProgressRun.KIND_COIN_CLAIM:
		return _apply_coin_claim(run, payload)
	if run == null or run != _active_run:
		rejected_facts += 1
		return false
	match kind:
		ProgressRun.KIND_ABANDON:
			# Earned economy facts are settled before the run is dropped (a
			# loss or an abandonment keeps what was earned).
			if not run.is_tainted() and _settle_economy(run, payload):
				dirty = true
				profile_changed.emit()
			_active_run = null
			# Accepted live facts survive Title/Restart even without an award.
			_request_save()
			if not run.is_tainted():
				_platform_flush()
			return true
		ProgressRun.KIND_RUNTIME:
			if run.is_tainted() or not run.is_active():
				rejected_facts += 1
				return false
			var economy_changed := _settle_economy(run, payload)
			if ProgressMetrics.apply_runtime(profile, payload, _runtime_watermark):
				_after_change(true)
			elif economy_changed:
				_after_economy_change()
			return true
		ProgressRun.KIND_MILESTONE:
			if run.is_tainted():
				rejected_facts += 1
				return false
			var milestone_id := StringName(payload.get("id", &""))
			# Defence in depth: a verified-only milestone (the hunter) is
			# accepted only when the run itself recorded it through its
			# verified path (ProgressRun.record_hunter_victory).
			if ProgressMetrics.VERIFIED_ONLY_MILESTONES.has(milestone_id) \
					and not run.milestones.has("%s|*" % milestone_id):
				rejected_facts += 1
				return false
			# Survive 15 Min mode: the hunter fact only from an allowed mode
			# (Endless or Survive 15 Min; ProgressMetrics HUNTER VICTORY MODES).
			if milestone_id == ProgressMetrics.MILESTONE_HUNTER and not ProgressMetrics.hunter_mode_allowed(run.mode):
				rejected_facts += 1
				return false
			var changed := ProgressMetrics.apply_milestone(profile, milestone_id,
				StringName(payload.get("subject", &"")))
			if not changed:
				rejected_facts += 1
				return false
			milestones_committed += 1
			_after_change()
			_platform_flush()
			return true
		ProgressRun.KIND_RESULT:
			_active_run = null
			if run.is_tainted():
				rejected_facts += 1
				return false
			# SECURED REWARD WINDOW: this finished run may still claim Coins
			# (and only Coins) until its window closes. The watermark stays
			# the run's own receipt until begin_run() replaces it.
			if run.has_reward_window():
				_reward_run = run
			results_committed += 1
			var changed := _settle_economy(run, payload)
			changed = ProgressMetrics.apply_runtime(profile, payload, _runtime_watermark) or changed
			changed = ProgressMetrics.apply_run_result(profile, payload, false) or changed
			for raw: Variant in payload.get("trackers", []):
				if raw is Dictionary:
					changed = _apply_tracker_entry(run, raw, ProgressMetrics.Timing.RESULT_ONLY) or changed
			if changed:
				_after_change()
			# A run result is a store point for batched progress stats.
			_platform_flush()
			return true
		ProgressRun.KIND_TRACKER:
			# CUSTOM TRACKERS: an IMMEDIATE entry of the current, active,
			# untainted run (a RESULT_ONLY tracker is refused here).
			if run.is_tainted() or not run.is_active() \
					or _tracker_for(run, payload, ProgressMetrics.Timing.IMMEDIATE) == null:
				rejected_facts += 1
				return false
			if _apply_tracker_entry(run, payload, ProgressMetrics.Timing.IMMEDIATE):
				_after_change(true)
			return true
		ProgressRun.KIND_TRIAL_CLAIM:
			return _apply_trial_claim(run, payload)
		ProgressRun.KIND_COIN_CLAIM:
			return _apply_coin_claim(run, payload)
	rejected_facts += 1
	return false


func _apply_coin_claim(run: ProgressRun, payload: Dictionary) -> bool:
	# COIN REWARDS: a verified Coin claim of the CURRENT active run or of the
	# open reward-window run. The run already consumed its entitlement; the
	# source and the FIXED amount are read back through the one-shot serial
	# (a forged payload, replayed serial or another run's serial finds
	# nothing), validated by MetaEconomyRules and credited whole or not at
	# all (wallet ceiling). Accepted-pending-save like all earned progress: a
	# pickup rides the runtime checkpoint cadence, a boss chest requests the
	# batched save at once; a read-only profile keeps it in memory only.
	var open := (run == _active_run and run.is_active()) or (run == _reward_run and run.has_reward_window())
	if run.is_tainted() or not open:
		rejected_facts += 1
		coin_claims_refused += 1
		return false
	var claim: Dictionary = run.take_coin_claim(int(payload.get("claim", 0)))
	if claim.is_empty():
		rejected_facts += 1
		coin_claims_refused += 1
		return false
	var source := StringName(claim.get("source", &""))
	var credited := EconomyRules.credit_coin_claim(profile.economy, source, int(claim.get("coins", 0)), _runtime_watermark)
	if not bool(credited.ok):
		rejected_facts += 1
		coin_claims_refused += 1
		return false
	payload["result"] = credited
	run.economy_receipt = EconomyRules.receipt(_runtime_watermark)
	coin_claims_paid += 1
	if source == EconomyRules.CLAIM_BOSS_CHEST:
		dirty = true
		profile_changed.emit()
		_request_save()
	else:
		_after_economy_change()
	return true


func _on_reward_window_closed(run: ProgressRun) -> bool:
	# The run closed its own secured reward window (RESULT, Restart, Title):
	# no further claim is accepted; whatever it earned is saved now.
	if run != _reward_run:
		return false
	_reward_run = null
	_request_save()
	return true


func _close_reward_window() -> void:
	# A boundary (newer run, lease swap, exit) ends an open window first. The
	# run closes itself (its own state, then the service hook above); the
	# reference is dropped either way, so a stale window can never pay.
	if _reward_run == null:
		return
	var previous := _reward_run
	_reward_run = null
	previous.close_reward_window()


func _apply_trial_claim(run: ProgressRun, payload: Dictionary) -> bool:
	# CISTERN CHEST CURRENCY (MetaEconomyRules): ProgressRun already verified
	# the clear, the chest identity and once-per-run; here the CURRENT, ACTIVE,
	# untainted run is checked again and the FIXED amounts are credited to the
	# run's FROZEN character in ONE in-memory step (Coins + points together),
	# then saved like any accepted earned progress (accepted-pending-save: a
	# failed write keeps it dirty and retries; a read-only profile keeps it in
	# memory only, exactly like kill / time / boss income).
	if run.is_tainted() or not run.is_active():
		rejected_facts += 1
		return false
	var credited := EconomyRules.credit_trial_reward(profile.economy, run.character_id,
		StringName(payload.get("trial", &"")), _runtime_watermark)
	if not bool(credited.ok):
		rejected_facts += 1
		return false
	payload["result"] = credited
	run.economy_receipt = EconomyRules.receipt(_runtime_watermark)
	trial_claims_paid += 1
	dirty = true
	profile_changed.emit()
	_request_save()
	return true


func _tracker_for(run: ProgressRun, entry: Dictionary, timing: int) -> AchievementTracker:
	# Defence in depth for a tracker entry: a tracker of THIS catalog with the
	# expected timing, allowed in the run's frozen mode, and an entry shape
	# its kind accepts. null = refused.
	var tracker := catalog.get_tracker(StringName(entry.get("id", &"")))
	if tracker == null or tracker.timing != timing or not tracker.validate().is_empty() \
			or not tracker.allows_mode(run.mode) or not (entry.get("amount", 0) is int):
		return null
	var subject := ProgressMetrics.as_id(entry.get("subject", &""))
	if (tracker.kind == ProgressMetrics.Kind.SET) != (subject != &""):
		return null
	return tracker


func _apply_tracker_entry(run: ProgressRun, entry: Dictionary, timing: int) -> bool:
	# CUSTOM TRACKERS: one validated entry -> the profile (ProgressMetrics).
	var tracker := _tracker_for(run, entry, timing)
	if tracker == null:
		rejected_facts += 1
		return false
	if not ProgressMetrics.apply_tracker(profile, tracker.kind, tracker.id, ProgressMetrics.as_id(entry.get("subject", &"")),
			int(entry.get("amount", 0)), tracker.max_per_run):
		return false
	trackers_committed += 1
	return true


func _settle_economy(run: ProgressRun, payload: Dictionary) -> bool:
	# See PERMANENT ECONOMY. The FROZEN run character, never the payload's.
	var changed := EconomyRules.apply_runtime(profile.economy, run.character_id, payload, _runtime_watermark)
	if changed:
		economy_settlements += 1
	run.economy_receipt = EconomyRules.receipt(_runtime_watermark)
	return changed


func _after_economy_change() -> void:
	# An economy-only checkpoint: no achievement or unlock can follow from it,
	# so it is batched on the runtime cadence (never a per-frame disk write).
	dirty = true
	profile_changed.emit()
	if _runtime_save_remaining < 0.0:
		_runtime_save_remaining = RUNTIME_SAVE_SECONDS


func _after_change(runtime_only: bool = false) -> void:
	dirty = true
	var grants := ProgressionRules.evaluate(profile, catalog)
	var ultimates := UltimateRules.evaluate(profile)
	# Pure: which grants get a rich notice and which achievements it bundles.
	var notices: Dictionary = RewardNotices.build(grants, ultimates, catalog)
	var bundled: Array = notices.get("bundled", [])
	for achievement_id: StringName in grants.achievements:
		_on_achievement_granted(achievement_id, bundled.has(achievement_id))
	for unlock_id: StringName in grants.unlocks:
		unlock_granted.emit(unlock_id)
	for ultimate_id in ultimates:
		_on_ultimate_granted(ultimate_id)
	_announce_notices(notices.get("notices", []))
	_sync_platform_progress()
	profile_changed.emit()
	if not runtime_only or not grants.achievements.is_empty() or not grants.unlocks.is_empty() \
			or not ultimates.is_empty():
		_request_save()
	elif _runtime_save_remaining < 0.0:
		_runtime_save_remaining = RUNTIME_SAVE_SECONDS


func _process(delta: float) -> void:
	# Real-time checkpoint batching only; gameplay timers stay owned by Arena.
	# The platform callback pump runs first, every frame, also while paused.
	_poll_platform()
	if _runtime_save_remaining < 0.0:
		return
	_runtime_save_remaining -= delta
	if _runtime_save_remaining <= 0.0:
		_runtime_save_remaining = -1.0
		_request_save()


func _on_achievement_granted(achievement_id: StringName, bundled: bool = false) -> void:
	# `bundled`: shown as the related strip of a rich unlock notice of the
	# same change (or in its fallback), so no separate banner here.
	achievement_earned.emit(achievement_id)
	var definition := catalog.get_achievement(achievement_id)
	if definition == null:
		return
	if notifications_enabled and banner != null and not bundled:
		banner.announce(achievement_id, definition.display_name)
	_mirror(definition)


func _on_ultimate_granted(ultimate_id: StringName) -> void:
	ultimates_unlocked += 1
	unlock_granted.emit(UltimateCatalog.unlock_id(ultimate_id))


func _announce_notices(notices: Array) -> void:
	# A NEW world / character / Ultimate grant (RewardNoticeModel): the rich
	# reveal of the live Arena that produced it, else its exact legacy banner
	# fallback ("pursuer.new_world_unlocked_name_in",
	# "skill.ultimate_unlocked_name", ...). Eligibility is the unchanged
	# notification flag.
	if not notifications_enabled or banner == null:
		return
	for raw: Variant in notices:
		if not (raw is Dictionary):
			continue
		var notice: Dictionary = raw
		if _route_rich(notice):
			continue
		_announce_fallback(notice)


func _route_rich(notice: Dictionary) -> bool:
	# Only grants of the presenter's OWN run (the fact being applied right
	# now came from it); the presenter itself refuses under RESULT.
	if not _notice_presenter.is_valid() or _notice_run == null or _fact_run == null or _notice_run != _fact_run:
		return false
	var key := String(notice.get("key", ""))
	if key.is_empty():
		return false
	if _routed_keys.has(key):
		# Already presented or queued this session (defence in depth).
		return true
	notice["store_token"] = _store_token
	if not bool(_notice_presenter.call(notice)):
		return false
	_routed_keys[key] = true
	rich_notices_routed += 1
	return true


func _announce_fallback(notice: Dictionary) -> void:
	for raw: Variant in notice.get("fallback", []):
		if raw is Array and (raw as Array).size() >= 3:
			var entry: Array = raw
			banner.announce(StringName(entry[0]), String(entry[1]), String(entry[2]))


# ------------------------------------------------------ reward presentation --

func register_notice_presenter(presenter: Callable, run: ProgressRun) -> int:
	# See REWARD PRESENTATION. One presenter at a time (the newest Arena).
	_notice_token += 1
	_notice_presenter = presenter
	_notice_run = run
	return _notice_token


func unregister_notice_presenter(token: int) -> void:
	# Only the CURRENT registration may unregister (a stale Arena's late exit
	# never removes the newer Arena's presenter).
	if token <= 0 or token != _notice_token:
		return
	_notice_presenter = Callable()
	_notice_run = null


func has_notice_presenter() -> bool:
	return _notice_presenter.is_valid() and _notice_run != null


func release_notices(notices: Array) -> void:
	# Unshown rich notices handed back (see REWARD PRESENTATION).
	for raw: Variant in notices:
		if not (raw is Dictionary):
			continue
		var notice: Dictionary = raw
		if int(notice.get("store_token", -1)) != _store_token or not notifications_enabled or banner == null:
			continue
		notices_released += 1
		_announce_fallback(notice)


func mark_notice_shown(notice: Dictionary) -> void:
	if banner == null:
		return
	for raw: Variant in notice.get("fallback", []):
		if raw is Array and not (raw as Array).is_empty():
			banner.mark_announced(StringName((raw as Array)[0]))


# ------------------------------------------------------- ultimates, economy --
# Read-only views and the run-start gate. Menus never change the profile.

func is_ultimate_unlocked(ultimate_id: StringName) -> bool:
	ensure_loaded()
	return UltimateRules.is_unlocked(profile, ultimate_id)


func resolve_ultimate(character_id: StringName, requested: Variant) -> StringName:
	# THE loadout gate (CharacterSelect and the Arena's run start): NONE for
	# an empty, corrupt, unknown, cross-character or locked request.
	ensure_loaded()
	if not (requested is StringName or requested is String):
		return UltimateCatalog.NONE
	var wanted := StringName(requested)
	if not UltimateCatalog.has(wanted) or UltimateCatalog.character_of(wanted) != character_id:
		return UltimateCatalog.NONE
	return wanted if UltimateRules.is_unlocked(profile, wanted) else UltimateCatalog.NONE


func get_wallet_view(character_id: StringName) -> Dictionary:
	# Plain data for menus: the GLOBAL Coin wallet and THIS character's
	# spendable Skill Points (whole amounts only; the bounded fractional
	# remainder is an accounting detail, never shown as a bar).
	ensure_loaded()
	return {"coins": profile.economy.coins, "character_id": character_id,
		"points": profile.economy.points(character_id)}


func get_economy_view() -> Dictionary:
	# Plain data for the Progress screen: the wallet and every shipped
	# character's Skill Points in menu order.
	ensure_loaded()
	var characters: Array[Dictionary] = []
	for index in CHARACTERS.get_menu_order():
		var definition: CharacterDefinition = CHARACTERS.get_definition(index)
		characters.append({"id": definition.id, "name": definition.display_name,
			"points": profile.economy.points(definition.id)})
	return {"coins": profile.economy.coins, "characters": characters}


func get_run_economy(run: ProgressRun) -> Dictionary:
	# What the service credited for `run` (its receipt; zero when none).
	# "coins" / "points" include a paid Cistern chest claim; "trial_coins" /
	# "trial_points" name that part (shared progression). Coin rewards: "coins" also
	# holds the collected pickups ("pickup_coins") and opened boss chests
	# ("boss_coins"), including claims of the secured reward walk.
	var receipt: Dictionary = run.economy_receipt if run != null else {}
	return {"coins": int(receipt.get("coins", 0)), "points": int(receipt.get("points", 0)),
		"trial_coins": int(receipt.get("trial_coins", 0)), "trial_points": int(receipt.get("trial_points", 0)),
		"pickup_coins": int(receipt.get("pickup_coins", 0)), "boss_coins": int(receipt.get("boss_coins", 0))}


func has_reward_window(run: ProgressRun) -> bool:
	# True while `run` is the finished run whose secured reward window is open.
	return run != null and run == _reward_run and run.has_reward_window()


func get_ultimate_views(character_id: StringName) -> Array[Dictionary]:
	# Plain data for CharacterSelect: one entry per option of the character in
	# slot order. Texts are English source messages (translated by the menu).
	# Skill trees: both options are bought in the
	# character's skill tree; "source" is &"retained", &"purchased" or &"".
	ensure_loaded()
	var views: Array[Dictionary] = []
	for ultimate_id in UltimateCatalog.for_character(character_id):
		var unlocked := UltimateRules.is_unlocked(profile, ultimate_id)
		var tree_node := SkillTreeCatalog.node(SkillTreeCatalog.ultimate_node_id(ultimate_id))
		var cost := SkillTreeCatalog.total_cost(tree_node)
		var required := SkillTreeCatalog.node(StringName(tree_node.get("requires", &"")))
		views.append({"id": ultimate_id, "name": UltimateCatalog.display_name(ultimate_id),
			"description": UltimateCatalog.description(ultimate_id), "unlocked": unlocked,
			"slot": UltimateCatalog.slot_of(ultimate_id), "source": UltimateRules.source_of(profile, ultimate_id),
			"hint": LocText.msg("skill.unlock_it_in_this_characters",
				{"cost": cost, "node": LocText.msg(String(required.get("name", ""))),
					"rank": int(tree_node.get("requires_rank", 1))})})
	return views


# -------------------------------------------------------------- skill trees --
# See SKILL TREES in the header. Menus read plain views; only the two action
# methods below change the profile.

func skill_tree_block_reason() -> StringName:
	# &"" when tree actions are allowed now (see GATE).
	ensure_loaded()
	if state == State.READ_ONLY:
		return SKILL_TREE_READ_ONLY
	if _active_run != null and _active_run.is_active():
		return SKILL_TREE_RUN_ACTIVE
	return &""


func get_skill_tree_view(character_id: StringName) -> Dictionary:
	# Plain data for the Skill Tree menu: the character's spendable points, the
	# node views (SkillTreeRules.node_views), the free respec preview, the
	# branch names and the current gate. Texts are English source messages.
	ensure_loaded()
	var branches: Array[Dictionary] = []
	for branch: Dictionary in SkillTreeCatalog.BRANCHES:
		branches.append({"id": branch["id"], "name": branch["name"]})
	# "tree_cost" is the FULL tree (passive and base-stat nodes
	# included): 32 + 6 + 18 = 56 for every character. "stats" (base stats) is
	# the base vs effective character stat preview (get_character_stat_view).
	return {"character_id": character_id, "points": profile.economy.points(character_id),
		"spent": SkillTreeRules.spent_points(profile, character_id),
		"tree_cost": SkillTreeCatalog.full_tree_cost(character_id),
		"nodes": SkillTreeRules.node_views(profile, character_id),
		"respec": SkillTreeRules.respec_preview(profile, character_id), "branches": branches,
		"block_reason": skill_tree_block_reason(), "save_failed": state == State.SAVE_FAILED,
		"stats": get_character_stat_view(character_id)}


func preview_skill_tree_respec(character_id: StringName) -> Dictionary:
	ensure_loaded()
	return SkillTreeRules.respec_preview(profile, character_id)


func purchase_skill_node(character_id: StringName, node_id: StringName, expected_rank: int = -1,
		expected_cost: int = -1) -> Dictionary:
	# One rank of one node. {"ok", "reason", "cost", "rank", "node",
	# "ultimate", "passive", "saved"}; see SKILL TREES (GATE / CONTRACT).
	# expected_rank / expected_cost (>= 0): the purchase dialog's quote; a
	# live mismatch is refused as "stale" (see PURCHASE QUOTES).
	var blocked := skill_tree_block_reason()
	if blocked != &"":
		skill_tree_refusals += 1
		return {"ok": false, "reason": blocked, "cost": 0, "rank": 0, "node": node_id, "ultimate": &"", "passive": &"",
			"saved": false}
	if not _quote_matches(get_purchase_quote(SCOPE_CHARACTER, character_id, node_id), expected_rank, expected_cost):
		skill_tree_refusals += 1
		stale_purchases += 1
		return {"ok": false, "reason": PURCHASE_STALE, "cost": 0, "rank": 0, "node": node_id, "ultimate": &"",
			"passive": &"", "saved": false}
	var result := SkillTreeRules.purchase(profile, character_id, node_id)
	if not bool(result.ok):
		skill_tree_refusals += 1
		result["saved"] = false
		return result
	result["saved"] = _commit_skill_tree(character_id)
	return result


func respec_skill_tree(character_id: StringName) -> Dictionary:
	# The FREE full reset of one character's supported tree. {"ok", "reason",
	# "refund", "nodes", "kept", "ultimates", "saved"}.
	var blocked := skill_tree_block_reason()
	if blocked != &"":
		skill_tree_refusals += 1
		return {"ok": false, "reason": blocked, "refund": 0, "nodes": [], "kept": [], "ultimates": [], "passives": [],
			"loadouts_cleared": {}, "saved": false}
	var result := SkillTreeRules.respec(profile, character_id)
	if not bool(result.ok):
		skill_tree_refusals += 1
		result["saved"] = false
		return result
	_sanitize_ultimate_selection(character_id)
	# Passives: a removed passive leaves every character's loadout in the
	# SAME accepted mutation (one save; all-before or all-after on disk).
	result["loadouts_cleared"] = _sanitize_loadouts()
	result["saved"] = _commit_skill_tree(character_id)
	return result


func capture_run_build(character_id: StringName) -> RefCounted:
	# THE run-start snapshot (Arena): an independent, immutable SkillTreeBuild
	# of the spawned character's effective stat ranks AND the global shared
	# effects (shared progression). Later purchases or a respec never reach a run
	# that already captured its build.
	# Base stats (docs/ARCHITECTURE.md "Character base stats"): the spawned
	# character's base profile is COPIED (plain numbers) into the same
	# snapshot together with the purchased Vitality / Armour / Fortune ranks.
	ensure_loaded()
	return SkillTreeRules.build_for(profile, character_id, character_base_profile(character_id))


func character_base_profile(character_id: StringName) -> Dictionary:
	# Base stats: the PLAIN base stats of the catalog character with this stable id
	# ({} for an unknown id: a neutral snapshot). Read-only; never cached.
	for index in range(CHARACTERS.count()):
		var definition: CharacterDefinition = CHARACTERS.get_definition(index)
		if definition != null and definition.id == character_id:
			return definition.base_stat_profile()
	return {}


func get_character_stat_view(character_id: StringName) -> Dictionary:
	# Base stats: plain preview data for the character selection and the Skill
	# Tree: the base profile and the EFFECTIVE values with this profile's
	# current permanent purchases (exactly what the next run would freeze).
	# Built through the same snapshot code path as capture_run_build().
	ensure_loaded()
	var build: RefCounted = SkillTreeRules.build_for(profile, character_id, character_base_profile(character_id))
	if build == null or not build.has_method(&"character_stats"):
		return {}
	var view: Dictionary = build.call(&"character_stats")
	view["character_id"] = character_id
	return view


# -------------------------------------------------------- shared progression --
# See SHARED PROGRESSION in the header. Menus read plain views; only the two
# action methods below change the profile.

func get_shared_view(payer: StringName) -> Dictionary:
	# Plain data for the shared page: the payer's spendable points, every
	# shared node view (SharedProgressionRules.node_views), the shared respec
	# preview, branch names, every character's points (refund targets) and
	# the current gate. Texts are English source messages.
	ensure_loaded()
	var branches: Array[Dictionary] = []
	for branch: Dictionary in SharedCatalog.BRANCHES:
		branches.append({"id": branch["id"], "name": branch["name"]})
	var wallets := {}
	for character_id in SharedCatalog.characters():
		wallets[character_id] = profile.economy.points(character_id)
	return {"payer": payer, "points": profile.economy.points(payer), "wallets": wallets,
		"spent": SharedRules.spent_total(profile), "purchasable_cost": SharedCatalog.purchasable_cost(),
		"nodes": SharedRules.node_views(profile, payer), "respec": SharedRules.respec_preview(profile),
		"branches": branches, "effects": SharedRules.effects(profile),
		"block_reason": skill_tree_block_reason(), "save_failed": state == State.SAVE_FAILED}


func preview_shared_respec() -> Dictionary:
	ensure_loaded()
	return SharedRules.respec_preview(profile)


func get_shared_effects() -> Dictionary:
	# The effects a run started NOW would freeze (menus; never a live run).
	ensure_loaded()
	return SharedRules.effects(profile)


func purchase_shared_node(payer: StringName, node_id: StringName, expected_rank: int = -1,
		expected_cost: int = -1) -> Dictionary:
	# One rank of one SHARED node, paid by `payer`. {"ok", "reason", "cost",
	# "rank", "node", "payer", "saved"}; same GATE / CONTRACT as the trees and
	# the same "stale" quote check (see PURCHASE QUOTES).
	var blocked := skill_tree_block_reason()
	if blocked != &"":
		shared_refusals += 1
		return {"ok": false, "reason": blocked, "cost": 0, "rank": 0, "node": node_id, "payer": payer, "saved": false}
	if not _quote_matches(get_purchase_quote(SCOPE_SHARED, payer, node_id), expected_rank, expected_cost):
		shared_refusals += 1
		stale_purchases += 1
		return {"ok": false, "reason": PURCHASE_STALE, "cost": 0, "rank": 0, "node": node_id, "payer": payer,
			"saved": false}
	var result := SharedRules.purchase(profile, payer, node_id)
	if not bool(result.ok):
		shared_refusals += 1
		result["saved"] = false
		return result
	result["saved"] = _commit_shared()
	return result


func respec_shared() -> Dictionary:
	# The SEPARATE free full shared respec. {"ok", "reason", "refunds",
	# "total", "nodes", "removed", "kept", "saved"}.
	var blocked := skill_tree_block_reason()
	if blocked != &"":
		shared_refusals += 1
		return {"ok": false, "reason": blocked, "refunds": {}, "total": 0, "nodes": [], "removed": {}, "kept": [],
			"loadouts_cleared": {}, "saved": false}
	var result := SharedRules.respec(profile)
	if not bool(result.ok):
		shared_refusals += 1
		result["saved"] = false
		return result
	# Passives: fewer passive slots clear the equipment beyond them.
	result["loadouts_cleared"] = _sanitize_loadouts()
	result["saved"] = _commit_shared()
	return result


# ------------------------------------------------------- purchase quotes --
# See PURCHASE QUOTES in the header.

func get_purchase_quote(scope: StringName, payer: StringName, node_id: StringName) -> Dictionary:
	# {"scope", "node", "payer", "kind", "name", "description", "current_rank",
	#  "target_rank", "max_rank", "cost", "points_before", "points_after",
	#  "shortfall", "reason", "ok", "effect_now", "effect_next", "requires",
	#  "requires_name", "requires_rank", "ultimate", "passive",
	#  "block_reason", "save_failed"}. Texts are English source messages.
	ensure_loaded()
	var quote := {"scope": scope, "node": node_id, "payer": payer, "kind": &"", "name": "", "description": "",
		"current_rank": 0, "target_rank": 0, "max_rank": 0, "cost": 0, "points_before": 0, "points_after": 0,
		"shortfall": 0, "reason": &"unknown_node", "ok": false, "effect_now": "", "effect_next": "",
		"requires": &"", "requires_name": "", "requires_rank": 0, "ultimate": &"", "passive": &"",
		"percent_now": 0, "percent_next": 0, "block_reason": skill_tree_block_reason(),
		"save_failed": state == State.SAVE_FAILED}
	var points := profile.economy.points(payer) if SharedCatalog.has_character(payer) else 0
	quote.points_before = points
	if scope == SCOPE_SHARED:
		var entry := SharedCatalog.node(node_id)
		if entry.is_empty():
			return quote
		var current := SharedRules.effective_rank(profile, entry)
		var maximum := int(entry["max_rank"])
		quote.kind = &"shared"
		quote.name = String(entry["name"])
		quote.description = String(entry["description"])
		quote.current_rank = current
		quote.max_rank = maximum
		quote.target_rank = mini(current + 1, maximum)
		quote.cost = maxi(0, SharedCatalog.cost_of_rank(entry, current + 1)) if current < maximum else 0
		quote.effect_now = SharedCatalog.effect_text(entry, current)
		quote.effect_next = SharedCatalog.effect_text(entry, current + 1) if current < maximum else ""
		# A shared PASSIVE NODE names the passive it sells (purchase dialog).
		quote.passive = SharedCatalog.passive_of(node_id)
		quote.reason = SharedRules.check_purchase(profile, payer, node_id)
	else:
		var entry := SkillTreeCatalog.node(node_id)
		if entry.is_empty():
			return quote
		var current := SkillTreeRules.effective_rank(profile, entry)
		var maximum := int(entry["max_rank"])
		quote.kind = StringName(entry["kind"])
		quote.name = String(entry["name"])
		quote.description = String(entry["description"])
		quote.current_rank = current
		quote.max_rank = maximum
		quote.target_rank = mini(current + 1, maximum)
		quote.cost = maxi(0, SkillTreeCatalog.cost_of_rank(entry, current + 1)) if current < maximum else 0
		quote.ultimate = StringName(entry.get("ultimate", &""))
		quote.passive = StringName(entry.get("passive", &""))
		quote.requires = StringName(entry.get("requires", &""))
		quote.requires_rank = int(entry.get("requires_rank", 0))
		quote.requires_name = String(SkillTreeCatalog.node(quote.requires).get("name", "")) if quote.requires != &"" else ""
		quote.effect_now = String(entry.get("effect", ""))
		quote.percent_now = roundi(SkillTreeCatalog.total_bonus(entry, current) * 100.0)
		quote.percent_next = roundi(SkillTreeCatalog.total_bonus(entry, current + 1) * 100.0) if current < maximum else 0
		quote.reason = SkillTreeRules.check_purchase(profile, payer, node_id)
	quote.points_after = points - int(quote.cost)
	quote.shortfall = maxi(0, int(quote.cost) - points)
	if StringName(quote.block_reason) != &"":
		quote.reason = StringName(quote.block_reason)
	quote.ok = StringName(quote.reason) == &""
	return quote


func _quote_matches(quote: Dictionary, expected_rank: int, expected_cost: int) -> bool:
	# No expectation (-1) = the plain unquoted call. Otherwise the LIVE target
	# rank and cost must be exactly what the dialog showed.
	if expected_rank >= 0 and int(quote.get("target_rank", -1)) != expected_rank:
		return false
	if expected_cost >= 0 and int(quote.get("cost", -1)) != expected_cost:
		return false
	if (expected_rank >= 0 or expected_cost >= 0) and int(quote.get("current_rank", 0)) >= int(quote.get("max_rank", 0)):
		return false
	return true


# ---------------------------------------------------------- passive loadout --
# See PASSIVE LOADOUTS in the header.

func get_passive_loadout_view(character_id: StringName) -> Dictionary:
	# {"character_id", "capacity", "max_slots", "slots": [{"index", "passive",
	#  "name", "locked", "unlock_cost"}], "owned": [{"id", "name",
	#  "description", "equipped"}], "known": every catalog passive [{"id",
	#  "name", "owned"} + PassiveOrigins.describe(): "origin_kind",
	#  "origin_node", "origin_character", "origin_achievement", "origin_name",
	#  "cost", "requires_name", "requires_rank", "lost_on"], "block_reason",
	#  "save_failed"}.
	ensure_loaded()
	var capacity := PassiveRules.slot_capacity(profile)
	var effective := PassiveRules.effective_slots(profile, character_id)
	var slot_node := SharedCatalog.node(SharedCatalog.NODE_PASSIVE_SLOTS)
	var slots: Array[Dictionary] = []
	for index in range(SharedCatalog.MAX_PASSIVE_SLOTS):
		var passive_id: StringName = effective[index] if index < effective.size() else PassiveCatalog.NONE
		slots.append({"index": index, "passive": passive_id, "name": PassiveCatalog.display_name(passive_id),
			"locked": index >= capacity, "unlock_rank": index,
			"unlock_cost": maxi(0, SharedCatalog.cost_of_rank(slot_node, index)) if index > 0 else 0})
	var owned: Array[Dictionary] = []
	var known: Array[Dictionary] = []
	for passive_id in PassiveCatalog.ids():
		var is_owned := PassiveRules.is_owned(profile, passive_id)
		var entry := {"id": passive_id, "name": PassiveCatalog.display_name(passive_id), "owned": is_owned}
		# Origin data of every kind (the "owned" above is the same resolver).
		entry.merge(PassiveOrigins.describe(profile, PassiveCatalog.origin(passive_id),
			_achievement_source_name(PassiveCatalog.origin_achievement(passive_id))))
		known.append(entry)
		if is_owned:
			owned.append({"id": passive_id, "name": PassiveCatalog.display_name(passive_id),
				"description": PassiveCatalog.description(passive_id), "equipped": effective.has(passive_id)})
	return {"character_id": character_id, "capacity": capacity, "max_slots": SharedCatalog.MAX_PASSIVE_SLOTS,
		"slots": slots, "owned": owned, "known": known, "block_reason": skill_tree_block_reason(),
		"save_failed": state == State.SAVE_FAILED}


func _achievement_source_name(achievement_id: StringName) -> String:
	# The English display name of a catalog achievement ("" when unknown or
	# not an achievement origin; the view then shows the id).
	if achievement_id == &"" or catalog == null:
		return ""
	var definition := catalog.get_achievement(achievement_id)
	return definition.display_name if definition != null else ""


func equipped_portrait(hero: CharacterDefinition) -> Texture2D:
	ensure_loaded()
	return COSMETICS.portrait_for(hero, COSMETICS.equipped(profile, hero.id, "outfit"))


func cosmetic_tint(character: StringName, slot: String) -> Color:
	ensure_loaded()
	var item := COSMETICS.equipped(profile, character, slot)
	return item.tint if item != null else Color.WHITE


func cosmetic_offer(id: StringName) -> Dictionary:
	ensure_loaded()
	var item := COSMETICS.find(id)
	if item == null or item.source != "shop" or item.price <= 0 or COSMETICS.owned(profile, item):
		return {}
	# Test art can only be purchased in an isolated, volatile profile.
	if item.placeholder and (_leases.is_empty() or not store is MemoryProfileStore):
		return {}
	if not _cosmetic_change_allowed(item.character) or profile.economy.coins < item.price:
		return {}
	return {"id": id, "character": item.character, "price": item.price, "coins": profile.economy.coins,
		"profile": profile.get_instance_id(), "revision": profile.revision, "session": _store_token}


func _cosmetic_change_allowed(character: StringName) -> bool:
	return skill_tree_block_reason() == &"" and _reward_run == null and character in _character_ids() \
		and is_character_available(character)


func buy_cosmetic(offer: Dictionary) -> bool:
	var id := StringName(offer.get("id", &""))
	if offer.is_empty() or offer != cosmetic_offer(id):
		return false
	var candidate := profile.duplicate_profile()
	if not candidate.add_to_set(COSMETICS.PURCHASES, id):
		return false
	candidate.economy.coins -= COSMETICS.find(id).price
	return _save_cosmetics(candidate)


func equip_cosmetic(character: StringName, slot: String, id: StringName) -> bool:
	if not _cosmetic_change_allowed(character):
		return false
	var candidate := profile.duplicate_profile()
	if not COSMETICS.select(candidate, character, slot, id):
		return false
	return candidate.equals(profile) or _save_cosmetics(candidate)


func _save_cosmetics(candidate: ProfileData) -> bool:
	# Publish only a successfully persisted copy, including any unsaved awards.
	candidate.revision = mini(ProfileData.MAX_VALUE, profile.revision + 1)
	save_requests += 1
	if store.save_profile(candidate) != OK:
		save_failures += 1
		return false
	profile = candidate
	dirty = false
	saves_completed += 1
	_runtime_save_remaining = -1.0
	_set_state(State.READY)
	profile_changed.emit()
	return true


func get_run_passives(character_id: StringName) -> Array[StringName]:
	# What a run started NOW would equip (menus only; the Arena uses its build).
	ensure_loaded()
	return PassiveRules.run_loadout(profile, character_id)


func equip_passive(character_id: StringName, slot_index: int, passive_id: StringName) -> Dictionary:
	# Equip (or, with &"", unequip) ONE slot of ONE character. {"ok", "reason",
	# "character", "slot", "passive", "previous", "saved"}. See PASSIVE LOADOUTS.
	var blocked := skill_tree_block_reason()
	if blocked != &"":
		passive_refusals += 1
		return {"ok": false, "reason": blocked, "character": character_id, "slot": slot_index, "passive": passive_id,
			"previous": &"", "saved": false}
	var result := PassiveRules.equip(profile, character_id, slot_index, passive_id)
	if not bool(result.ok):
		passive_refusals += 1
		result["saved"] = false
		return result
	passive_mutations += 1
	dirty = true
	profile_changed.emit()
	passive_loadout_changed.emit(character_id)
	var saved := flush_now()
	if not saved:
		passive_unsaved += 1
	result["saved"] = saved
	return result


func _sanitize_loadouts() -> Dictionary:
	# Inside an already ACCEPTED respec (before its commit/save).
	var outcome := PassiveRules.sanitize(profile)
	if bool(outcome.changed):
		loadouts_sanitized += 1
		for character_id: Variant in (outcome.cleared as Dictionary):
			passive_loadout_changed.emit(StringName(character_id))
	return outcome.cleared


func _commit_shared() -> bool:
	# ACCEPTED (see _commit_skill_tree): flush now; a failure keeps it dirty.
	shared_mutations += 1
	dirty = true
	profile_changed.emit()
	shared_progression_changed.emit()
	var saved := flush_now()
	if not saved:
		shared_unsaved += 1
	return saved


func _commit_skill_tree(character_id: StringName) -> bool:
	# ACCEPTED: the in-memory profile already holds the whole mutation. Flush
	# now; a failure keeps it accepted and dirty for the next retry.
	skill_tree_mutations += 1
	dirty = true
	profile_changed.emit()
	skill_tree_changed.emit(character_id)
	var saved := flush_now()
	if not saved:
		skill_tree_unsaved += 1
	return saved


func _sanitize_ultimate_selection(character_id: StringName) -> void:
	# A pre-run selection of an Ultimate that is no longer owned becomes NONE
	# (no other option is equipped automatically).
	var session := get_node_or_null(^"/root/RunSession")
	if session == null:
		return
	for index in range(CHARACTERS.count()):
		if CHARACTERS.get_definition(index).id != character_id:
			continue
		var requested: StringName = session.call("get_ultimate", index)
		if requested != UltimateCatalog.NONE and resolve_ultimate(character_id, requested) == UltimateCatalog.NONE:
			session.call("set_ultimate", index, UltimateCatalog.NONE)


func _mirror(definition: AchievementDefinition) -> void:
	# Optional platform mirror of a LOCAL grant (bundled ones included). The
	# local record is already final; an unavailable backend (the offline
	# default) or a profile the provider does not own is simply skipped. An
	# account-bound backend keeps its own retry ledger; reconcile_platform()
	# replays the local ledger once per sync epoch.
	if definition.platform_api_name.is_empty():
		return
	var target := _platform_sync_target()
	if target == null:
		platform_skipped += 1
		return
	if target.queue_achievement(definition.platform_api_name):
		platform_requests += 1
	else:
		platform_skipped += 1


# ------------------------------------------------------- platform account --

func boot_platform(api_override: Object = null, store_override: ProfileStore = null) -> bool:
	# See PLATFORM ACCOUNT AND SYNC. Returns true when a verified platform
	# account was bound. Refused once a profile was loaded, under a lease or
	# after a binding: the running profile is never rebound. api_override /
	# store_override are the test seam (a fake backend with the GodotSteam
	# method and signal names, a MemoryProfileStore of the same owner); the
	# project setting gates them exactly like the real singleton.
	if platform_bound or state != State.UNLOADED or not _leases.is_empty():
		return false
	var enabled: Variant = ProjectSettings.get_setting(STEAM_ENABLED_SETTING, false)
	if not (enabled is bool and enabled):
		platform_boot_note = "disabled"
		return false
	var bootstrap_script: Script = load(STEAM_BOOTSTRAP_PATH) as Script
	if bootstrap_script == null:
		platform_boot_note = "the Steam bootstrap is missing"
		return false
	var bootstrap: RefCounted = bootstrap_script.new()
	var candidate: Variant = bootstrap.call(&"create_provider", api_override, _platform_schema())
	if not (candidate is PlatformProvider):
		platform_boot_note = String(bootstrap.get(&"last_reason"))
		return false
	return _bind_platform(candidate, store_override)


func _bind_platform(candidate: PlatformProvider, store_override: ProfileStore) -> bool:
	if not candidate.start():
		platform_boot_note = candidate.last_error
		candidate.shutdown()
		return false
	var account_owner := ProfileOwner.for_account(candidate.get_account_kind(), candidate.get_account_id())
	var bound_store: ProfileStore = store_override if store_override != null \
		else (ProfileStore.new(account_owner) if account_owner != null else null)
	if account_owner == null or bound_store == null or not bound_store.root_valid \
			or not bound_store.owner.matches(account_owner.kind, account_owner.account) \
			or bound_store.owner.profile_id != account_owner.profile_id:
		platform_boot_note = "the platform account could not select a profile"
		candidate.shutdown()
		return false
	var offline := _session_provider
	profile_owner = account_owner
	store = bound_store
	provider = candidate
	_session_provider = candidate
	platform_bound = true
	platform_boot_note = "bound"
	if offline != null and offline != candidate:
		offline.shutdown()
	return true


func _platform_schema() -> Array:
	var entries: Array = []
	for definition in catalog.achievements:
		if definition != null and not definition.platform_api_name.is_empty():
			entries.append({"api_name": definition.platform_api_name, "goal": definition.goal})
	return entries


func _platform_sync_target() -> PlatformProvider:
	# The provider that may receive requests for the CURRENT profile, or null.
	if provider == null or not provider.is_ready():
		return null
	var account := provider.get_account_id()
	if account.is_empty():
		# A plain, account-free mirror (contract unchanged): grants only.
		return provider
	if not _leases.is_empty() and provider == _session_provider:
		return null
	if state != State.READY and state != State.SAVE_FAILED:
		return null
	var kind := provider.get_account_kind()
	if store == null or store.owner == null or not store.owner.matches(kind, account):
		return null
	if profile == null or profile.owner_kind != kind or profile.owner_account != account:
		return null
	return provider


func _sync_platform_progress() -> void:
	# Partial progress of the achievements with goal > 1 through the common
	# progress path; only changed values reach the provider (it writes only
	# rising values and decides its own stat names and caps).
	var target := _platform_sync_target()
	if target == null or target.get_account_id().is_empty():
		return
	if _platform_reported_for != target:
		_platform_reported_for = target
		_platform_reported.clear()
	for definition in catalog.achievements:
		if definition == null or definition.goal <= 1 or definition.platform_api_name.is_empty():
			continue
		var progress := ProgressionRules.progress_of(profile, catalog, definition)
		var key := definition.platform_api_name
		var shown := progress.goal if progress.earned else mini(progress.raw_value, progress.goal)
		var signature := shown * 2 + (1 if progress.earned else 0)
		if int(_platform_reported.get(key, -1)) == signature:
			continue
		if target.report_progress(key, progress.raw_value, progress.goal, progress.earned):
			_platform_reported[key] = signature
			platform_progress_reports += 1


func reconcile_platform() -> int:
	# Replays the bound profile's LOCAL ledger (earned achievements, linked
	# progress) to the account-bound provider. Idempotent; returns the number
	# of accepted achievement requests. Never reads anything back.
	var target := _platform_sync_target()
	if target == null or target.get_account_id().is_empty():
		return 0
	platform_reconciles += 1
	_platform_reported.clear()
	_platform_reported_for = target
	var accepted := 0
	for definition in catalog.achievements:
		if definition == null or definition.platform_api_name.is_empty():
			continue
		if profile.has_achievement(definition.id) and target.queue_achievement(definition.platform_api_name):
			accepted += 1
	_sync_platform_progress()
	return accepted


func _poll_platform() -> void:
	var now := Time.get_ticks_msec()
	var elapsed := 0.0 if _platform_tick_msec < 0 else float(now - _platform_tick_msec) / 1000.0
	_platform_tick_msec = now
	if _session_provider != null:
		_session_provider.poll(elapsed)
	if provider != null and provider != _session_provider:
		provider.poll(elapsed)
	# Reconcile once per (provider, sync epoch), only for a loaded profile.
	var target := _platform_sync_target()
	if target == null or target.get_account_id().is_empty():
		return
	var epoch := target.get_sync_epoch()
	if target == _platform_epoch_provider and epoch == _platform_epoch:
		return
	_platform_epoch_provider = target
	_platform_epoch = epoch
	reconcile_platform()


func _platform_flush() -> void:
	# Store point (run result, milestone, abandonment) for an account-bound
	# provider only; a plain mirror keeps its own flush policy.
	var target := _platform_sync_target()
	if target != null and not target.get_account_id().is_empty() and target.flush():
		platform_flushes += 1


func get_platform_status() -> Dictionary:
	# Plain data for tests and the inspector: never an account id or path.
	return {"bound": platform_bound, "owner_kind": profile_owner.kind if profile_owner != null else "",
		"provider": String(provider.get_provider_id()) if provider != null else "",
		"session_provider": String(_session_provider.get_provider_id()) if _session_provider != null else "",
		"syncing": _platform_sync_target() != null, "note": platform_boot_note,
		"requests": platform_requests, "skipped": platform_skipped, "progress_reports": platform_progress_reports,
		"reconciles": platform_reconciles, "flushes": platform_flushes,
		"backend": _session_provider.get_status() if _session_provider != null else {}}


# ------------------------------------------------------------------- saving --

func _request_save() -> void:
	if state == State.READ_ONLY or state == State.UNLOADED or not dirty:
		return
	save_requests += 1
	if _save_queued:
		return
	_save_queued = true
	_runtime_save_remaining = -1.0
	_flush_queued.call_deferred(_store_token)


func _flush_queued(token: int) -> void:
	if token != _store_token:
		return
	_save_queued = false
	flush_now()


func flush_now() -> bool:
	# Writes the dirty profile once. Returns true when nothing is pending.
	if state == State.UNLOADED or state == State.READ_ONLY:
		return false
	if not dirty:
		return true
	profile.revision = mini(ProfileData.MAX_VALUE, profile.revision + 1)
	var error := store.save_profile(profile)
	if error != OK:
		save_failures += 1
		_set_state(State.SAVE_FAILED)
		if _leases.is_empty():
			push_warning("GameProgress: progress could not be saved: " + store.last_error)
		return false
	saves_completed += 1
	dirty = false
	_runtime_save_remaining = -1.0
	_set_state(State.READY)
	return true


func _flush_for_exit() -> void:
	if _leases.is_empty() and dirty:
		flush_now()


# ------------------------------------------------------ delete savegame --

func erase_refusal() -> StringName:
	# &"" when a deletion may be attempted now, otherwise the ERASE_REFUSED_*
	# code. Checked again by erase_local_progress() at the final confirmation.
	ensure_loaded()
	if (_active_run != null and _active_run.is_active()) or _reward_run != null \
			or (is_inside_tree() and get_tree().paused):
		return ERASE_REFUSED_CONTEXT
	if state == State.READ_ONLY:
		return ERASE_REFUSED_READ_ONLY
	return &""


func erase_local_progress() -> Dictionary:
	# {"result": ERASE_* code, "ok": bool}. See DELETE SAVEGAME.
	erase_attempts += 1
	var refusal := erase_refusal()
	if refusal != &"":
		return {"result": refusal, "ok": false}
	var outcome: Dictionary = store.erase_profile()
	match int(outcome.status):
		ProfileStore.EraseStatus.ERASED, ProfileStore.EraseStatus.ERASED_PENDING:
			var pending := int(outcome.status) == ProfileStore.EraseStatus.ERASED_PENDING
			if pending and _leases.is_empty():
				push_warning("GameProgress: savegame deleted; cleanup pending: " + store.last_error)
			_reset_to_fresh_profile()
			erases_completed += 1
			return {"result": ERASE_DONE_PENDING if pending else ERASE_DONE, "ok": true}
		ProfileStore.EraseStatus.REFUSED_PROTECTED:
			# A newer or foreign file is here now: treat it as loading would.
			var probe: Dictionary = store.load_profile()
			var status := int(probe.status)
			if status in [ProfileStore.LoadStatus.FUTURE_SCHEMA, ProfileStore.LoadStatus.FOREIGN_OWNER,
					ProfileStore.LoadStatus.ERASE_AMBIGUOUS]:
				load_status = status
			_set_state(State.READ_ONLY)
			return {"result": ERASE_REFUSED_PROTECTED, "ok": false}
		ProfileStore.EraseStatus.REFUSED_READ_ONLY:
			return {"result": ERASE_REFUSED_READ_ONLY, "ok": false}
		ProfileStore.EraseStatus.REFUSED_SCOPE:
			if _leases.is_empty():
				push_warning("GameProgress: savegame deletion refused: " + store.last_error)
			return {"result": ERASE_REFUSED_SCOPE, "ok": false}
	if _leases.is_empty():
		push_warning("GameProgress: savegame deletion failed, nothing was deleted: " + store.last_error)
	return {"result": ERASE_FAILED, "ok": false}


func _reset_to_fresh_profile() -> void:
	# Exactly the state of a fresh start with no file: every stale reference,
	# queued or timed save and pending notice of the old profile is dropped.
	_close_reward_window()
	_active_run = null
	_store_token += 1
	_save_queued = false
	_runtime_save_remaining = -1.0
	_runtime_watermark = {}
	_routed_keys.clear()
	if banner != null:
		banner.clear()
	profile = ProfileData.create(store.owner)
	dirty = false
	load_status = ProfileStore.LoadStatus.EMPTY
	_set_state(State.READY)
	# Default grants are derived quietly, as on every load.
	ProgressionRules.evaluate(profile, catalog)
	var session := get_node_or_null(^"/root/RunSession")
	if session != null and session.has_method(&"reset_choices"):
		session.call(&"reset_choices")
	profile_changed.emit()
	progress_erased.emit()


# ------------------------------------------------------------------- leases --

func begin_debug_lease(options: Dictionary = {}) -> void:
	# options: "store" ProfileStore, "catalog" ProgressionCatalog,
	# "provider" PlatformProvider, "notifications" bool (default false).
	# A lease boundary closes an open secured reward window BEFORE the swap,
	# so no claim of the old profile's run can reach the leased profile.
	_close_reward_window()
	_leases.append(_capture())
	_active_run = null
	var lease_store: Variant = options.get("store", null)
	store = lease_store if lease_store is ProfileStore else MemoryProfileStore.new(profile_owner)
	var lease_catalog: Variant = options.get("catalog", null)
	catalog = lease_catalog if lease_catalog is ProgressionCatalog else _load_default_catalog()
	# The session provider (a bound platform account) never serves a leased
	# profile; it keeps being polled and is restored by end_debug_lease().
	var lease_provider: Variant = options.get("provider", null)
	provider = lease_provider if lease_provider is PlatformProvider and lease_provider != _session_provider \
		else NullPlatformProvider.new()
	notifications_enabled = bool(options.get("notifications", false))
	_store_token += 1
	_save_queued = false
	_runtime_save_remaining = -1.0
	_runtime_watermark = {}
	_routed_keys.clear()
	if banner != null:
		banner.clear()
	state = State.UNLOADED
	_load_from_store()


func end_debug_lease() -> void:
	if _leases.is_empty():
		return
	_close_reward_window()
	var saved: Dictionary = _leases.pop_back()
	_active_run = null
	_routed_keys.clear()
	if banner != null:
		banner.clear()
	store = saved.store
	catalog = saved.catalog
	provider = saved.provider
	profile = saved.profile
	load_status = int(saved.load_status)
	dirty = bool(saved.dirty)
	notifications_enabled = bool(saved.notifications)
	_store_token += 1
	_save_queued = false
	_runtime_save_remaining = -1.0
	_runtime_watermark = {}
	_set_state(int(saved.state) as State)
	profile_changed.emit()
	if dirty:
		_request_save()


func has_debug_lease() -> bool:
	return not _leases.is_empty()


func _capture() -> Dictionary:
	return {"store": store, "catalog": catalog, "provider": provider, "profile": profile,
		"state": int(state), "load_status": load_status, "dirty": dirty,
		"notifications": notifications_enabled}


func snapshot() -> Dictionary:
	# Plain data for tests and the debug inspector (no file paths).
	return {"state": State.keys()[state], "load_status": load_status, "dirty": dirty,
		"leases": _leases.size(), "save_requests": save_requests, "saves": saves_completed,
		"save_failures": save_failures, "runs_started": runs_started, "tainted_runs": tainted_runs,
		"results_committed": results_committed, "milestones_committed": milestones_committed,
		"rejected_facts": rejected_facts, "platform_requests": platform_requests,
		"platform_skipped": platform_skipped, "ultimates_unlocked": ultimates_unlocked,
		"economy_settlements": economy_settlements, "skill_tree_mutations": skill_tree_mutations,
		"skill_tree_refusals": skill_tree_refusals, "skill_tree_unsaved": skill_tree_unsaved,
		"shared_mutations": shared_mutations, "shared_refusals": shared_refusals, "shared_unsaved": shared_unsaved,
		"trial_claims_paid": trial_claims_paid, "coin_claims_paid": coin_claims_paid,
		"coin_claims_refused": coin_claims_refused, "reward_window": _reward_run != null,
		"passive_mutations": passive_mutations,
		"passive_refusals": passive_refusals, "passive_unsaved": passive_unsaved,
		"loadouts_sanitized": loadouts_sanitized, "stale_purchases": stale_purchases,
		"rich_notices_routed": rich_notices_routed, "notices_released": notices_released,
		"notice_presenter": has_notice_presenter(),
		"erase_attempts": erase_attempts, "erases_completed": erases_completed,
		"active_run": _active_run.snapshot() if _active_run != null else {}}
