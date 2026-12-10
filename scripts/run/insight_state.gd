class_name InsightState
extends RefCounted

# Per-run perception, independent of infection, mutation and the XP level.
# This model supplies rules and discovery bookkeeping, NOT rewards itself.
# Discovery content explicitly calls try_discover() at its claim boundary;
# acquiring a rank never silently grants loot or spawns an enemy.
#
# INSIGHT RANK: a separate perception rank 0..3, OUTSIDE the five combat
# skill slots and the three mutation slots. It is NOT an UpgradeState rank.
# CHANGED CONTRACT (package 2b, docs/SHARED_PROGRESSION.md): Insight is the
# PERMANENT shared node shared.insight. The Arena binds the rank its frozen
# SkillTreeBuild captured ONCE at run start (bind_permanent_rank). No
# gameplay source raises it any more: GRANT_SOURCES is EMPTY, so
# grant_rank() always refuses (the retired chest Insight choice and the
# retired Oasis Sharpened Sight fail closed). restore_snapshot() NEVER
# changes the rank: an old snapshot's per-run rank is not a right and can
# neither raise nor lower the frozen entitlement. set_rank() remains ONLY for
# explicitly gated debug fixtures. Restart creates a new RunState that binds
# the then-current permanent rank and a fresh, EMPTY quest ledger: owning
# Insight 3 never pre-completes a station or summons anything.
#
# QUEST: `quest` (InsightQuestState) is the connected exploration quest of
# this run (Lost Tracks -> Memory Cache -> Echo Shrine -> Mirrored Oasis).
# Snapshot version 2 nests it; version 1 data is adapted (see
# InsightQuestState.adapt_legacy_ledger).
signal changed

const MAX_RANK := 3
const SNAPSHOT_VERSION := 2
# The retired producer sources (kept as names so stale callers fail closed;
# see INSIGHT RANK). GRANT_SOURCES is empty: nothing raises the rank live.
const SOURCE_CHEST_CHOICE := &"chest_choice"
const SOURCE_OASIS := &"oasis"
const GRANT_SOURCES: Array[StringName] = []
const MAX_DISCOVERIES := 256
const CAPABILITIES := {&"traces": 1, &"memories": 2, &"veiled_encounters": 3}
const IDENTITIES := [&"any", &"human", &"mutated"]
# At most this many ledger slots can be held back at once (see
# RESERVED SLOTS below). One optional encounter needs exactly one.
const MAX_RESERVED := 4
var _rank := 0
# Stable content IDs, not node instance IDs or positions. One ledger lives
# across area travel; a new RunState creates a fresh, empty ledger.
var _discoveries: Dictionary = {}
# RESERVED SLOTS. An optional encounter records its ACTIVATION
# when the player confirms the summon, but its COMPLETION only when the boss
# genuinely dies, possibly minutes later. In between, ordinary discoveries
# (rank-1 tracks auto-record on proximity) could fill the bounded ledger and
# make the earned completion impossible to record. The summon therefore
# reserves one slot up front: has_capacity()/try_discover() treat reserved
# slots as used, and only try_discover_reserved() may spend one. A lost or
# aborted encounter calls release_slot(). Reservations are transient run
# bookkeeping, deliberately NOT part of the snapshot: no fight survives a
# snapshot restore, so a restored ledger never carries a dangling hold.
var _reserved := 0
# The run's exploration quest (see QUEST).
var quest := InsightQuestState.new()
# Diagnostics: accepted / refused grant_rank() calls per run.
var rank_grants: int = 0
var rank_grant_refusals: int = 0
# The frozen permanent entitlement of this run (see INSIGHT RANK).
var _permanent_rank := 0
var _permanent_bound := false
# Diagnostics: snapshot ranks that restore_snapshot() ignored.
var snapshot_ranks_ignored: int = 0


func get_rank() -> int:
	return _rank


func bind_permanent_rank(value: int) -> bool:
	# ONCE per run (the Arena, from its frozen SkillTreeBuild); a second bind
	# is refused and changes nothing.
	if _permanent_bound:
		return false
	_permanent_bound = true
	_permanent_rank = clampi(value, 0, MAX_RANK)
	if _rank != _permanent_rank:
		_rank = _permanent_rank
		changed.emit()
	return true


func get_permanent_rank() -> int:
	return _permanent_rank


func is_permanent_bound() -> bool:
	return _permanent_bound


func can_grant_rank() -> bool:
	return _rank < MAX_RANK


func grant_rank(source: StringName) -> bool:
	# THE gameplay entry for +1 Insight rank (see INSIGHT RANK). Fails closed
	# for an unknown source and at the cap; nothing else changes then.
	if not GRANT_SOURCES.has(source) or _rank >= MAX_RANK:
		rank_grant_refusals += 1
		return false
	_rank += 1
	rank_grants += 1
	changed.emit()
	return true


func set_rank(value: int) -> bool:
	# Clamping protects fixture tools and snapshot input. Returning false on
	# no change prevents repeated HUD refreshes from broadcasting every frame.
	var next := clampi(value, 0, MAX_RANK)
	if next == _rank:
		return false
	_rank = next
	changed.emit()
	return true


func meets_requirement(required_rank: int) -> bool:
	# Rank 0 means public content. Invalid requirements fail CLOSED instead
	# of accidentally exposing content after a typo in a scene's Inspector.
	return required_rank >= 0 and required_rank <= MAX_RANK and _rank >= required_rank


func can_perceive(capability: StringName) -> bool:
	return CAPABILITIES.has(capability) and meets_requirement(int(CAPABILITIES[capability]))


func can_access(required_rank: int, human: bool, identity: StringName = &"any") -> bool:
	# Future Human/mutated variants can reuse this query without confusing
	# temporary infection with permanent identity. No such content ships yet.
	if not IDENTITIES.has(identity) or not meets_requirement(required_rank):
		return false
	return identity == &"any" or (identity == &"human" and human) or (identity == &"mutated" and not human)


func has_discovered(id: StringName) -> bool:
	return _discoveries.has(id)


func has_capacity() -> bool:
	# Menus can disable a reward before reaching the atomic try_discover gate.
	# Reserved slots count as used (see RESERVED SLOTS).
	return _discoveries.size() + _reserved < MAX_DISCOVERIES


func has_capacity_for(count: int) -> bool:
	# Room for `count` NEW records beyond every existing record
	# and reservation (a summon needs its activation plus one reservation).
	return count >= 0 and _discoveries.size() + _reserved + count <= MAX_DISCOVERIES


func get_reserved_count() -> int:
	return _reserved


func reserve_slot() -> bool:
	# Hold one free ledger slot for a later try_discover_reserved(). Returns
	# false (nothing held) when the ledger is full or MAX_RESERVED is reached.
	if _reserved >= MAX_RESERVED or not has_capacity():
		return false
	_reserved += 1
	return true


func release_slot() -> void:
	# Give back one unspent reservation (lost/aborted encounter). Idempotent
	# at zero, so a repeated cleanup callback can never go negative.
	_reserved = maxi(0, _reserved - 1)


func try_discover_reserved(id: StringName, required_rank: int) -> bool:
	# Spend ONE reservation to record `id`. Same at-most-once and validity
	# rules as try_discover(); without a reservation this is exactly
	# try_discover(). A false result spends nothing and must award nothing.
	if _reserved <= 0:
		return try_discover(id, required_rank)
	if not _valid_id(id) or not meets_requirement(required_rank) or has_discovered(id):
		return false
	# The reserved slot itself is guaranteed: other reservations still count.
	if _discoveries.size() + _reserved - 1 >= MAX_DISCOVERIES:
		return false
	_reserved -= 1
	_discoveries[id] = true
	changed.emit()
	return true


func try_discover(id: StringName, required_rank: int) -> bool:
	# True exactly once per valid ID. A caller must treat false as "do not
	# award anything", including when the bounded ledger is full. This is
	# bookkeeping only: it does not implement a reward transaction or loot.
	if not _valid_id(id) or not meets_requirement(required_rank) or has_discovered(id):
		return false
	if _discoveries.size() + _reserved >= MAX_DISCOVERIES:
		return false
	_discoveries[id] = true
	changed.emit()
	return true


func to_snapshot() -> Dictionary:
	# Deterministic ordering is useful for comparisons and the debug inspector.
	var ids: Array = _discoveries.keys()
	ids.sort()
	return {"version": SNAPSHOT_VERSION, "rank": _rank, "discoveries": ids, "quest": quest.to_snapshot()}


static func is_supported_version(data: Dictionary) -> bool:
	# The whole nested format, checked BEFORE any field changes (RunState
	# asks this before restoring its other blocks): version 1, or version 2
	# with an absent/empty or supported quest block.
	var version: Variant = data.get("version", 1)
	if not (version is int or version is float):
		return false
	if float(version) == 1.0:
		return true
	if float(version) != float(SNAPSHOT_VERSION):
		return false
	var raw_quest: Variant = data.get("quest", {})
	if raw_quest is Dictionary and not (raw_quest as Dictionary).is_empty():
		var quest_version: Variant = (raw_quest as Dictionary).get("version", -1)
		return (quest_version is int or quest_version is float) \
			and float(quest_version) == float(InsightQuestState.SNAPSHOT_VERSION)
	return true


func restore_snapshot(data: Dictionary) -> bool:
	# Reject unsupported formats before changing anything. Malformed fields
	# fall back to safe values; no unbounded list is processed or retained.
	# Version 1 (before the Insight Rework) has no quest block: the quest is
	# adapted from its ledger (InsightQuestState.adapt_legacy_ledger).
	# CHANGED CONTRACT (package 2b): the snapshot's "rank" is IGNORED; the
	# live (frozen permanent) rank stays exactly as it is.
	if not is_supported_version(data):
		return false
	var version := int(data.get("version", 1))
	var raw_quest: Variant = data.get("quest", {})
	var raw: Variant = data.get("rank", 0)
	if (raw is int or raw is float) and is_finite(float(raw)) and int(clampf(float(raw), 0.0, float(MAX_RANK))) != _rank:
		snapshot_ranks_ignored += 1
	var restored: Dictionary = {}
	var ids: Variant = data.get("discoveries", [])
	if ids is Array or ids is PackedStringArray:
		for index in range(mini(ids.size(), MAX_DISCOVERIES)):
			var value: Variant = ids[index]
			if value is String or value is StringName:
				var id := StringName(value)
				if _valid_id(id):
					restored[id] = true
	_discoveries = restored
	# Transient holds never survive a restore (see RESERVED SLOTS).
	_reserved = 0
	if version == SNAPSHOT_VERSION and raw_quest is Dictionary and not (raw_quest as Dictionary).is_empty():
		quest.restore_snapshot(raw_quest)
	else:
		quest.adapt_legacy_ledger(restored)
	changed.emit()
	return true


static func _valid_id(id: StringName) -> bool:
	var text := String(id)
	return not text.strip_edges().is_empty() and text.length() <= 96 and text == text.strip_edges()
