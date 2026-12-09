extends RefCounted

# ---------------------------------------------------------------------------
# SkillTreeBuild: the IMMUTABLE permanent-stat snapshot of ONE run (package
# 2a, docs/SKILL_TREES.md). The Arena captures it once at run start for the
# character it actually spawned (GameProgress.capture_run_build) and hands
# the plain numbers to the Player / UpgradeState / MutationState. A purchase
# or respec afterwards changes the PROFILE only, never this object or the
# running Player; Restart and a new run capture a fresh snapshot.
#
# Values are TOTAL multipliers (1.0 = neutral):
#   damage_multiplier()        weapon damage (applied once in WeaponStats)
#   walk_multiplier()          walking speed (applied once in the Player's
#                              walk composition; never dashes)
#   shard_radius_multiplier()  Mutation Shard collection radius (applied once
#                              in MutationState.shard_collection_radius, then
#                              the existing 8 m cap)
# Every value is sanitized into [1.0, MAX_*]. The fields are private and only
# readable; there is no setter, and no profile or definition Resource is
# referenced, so the snapshot can never drift with later profile changes.
# A Player or test actor that never receives a build stays neutral.
# ---------------------------------------------------------------------------

const MAX_DAMAGE_MULTIPLIER := 2.0
const MAX_WALK_MULTIPLIER := 1.5
const MAX_SHARD_RADIUS_MULTIPLIER := 2.0

var _character_id: StringName = &""
var _damage := 1.0
var _walk := 1.0
var _shard_radius := 1.0
var _ranks: Dictionary = {}


func _init(owner_id: StringName = &"", damage_value: float = 1.0, walk_value: float = 1.0,
		radius_value: float = 1.0, rank_table: Dictionary = {}) -> void:
	_character_id = owner_id
	_damage = _clean(damage_value, MAX_DAMAGE_MULTIPLIER)
	_walk = _clean(walk_value, MAX_WALK_MULTIPLIER)
	_shard_radius = _clean(radius_value, MAX_SHARD_RADIUS_MULTIPLIER)
	_ranks = rank_table.duplicate(true)


static func neutral(owner_id: StringName = &"") -> RefCounted:
	var script: GDScript = load("res://scripts/progression/skill_trees/skill_tree_build.gd")
	return script.new(owner_id)


static func _clean(value: float, maximum: float) -> float:
	if not is_finite(value):
		return 1.0
	return clampf(value, 1.0, maximum)


func character_id() -> StringName:
	return _character_id


func damage_multiplier() -> float:
	return _damage


func walk_multiplier() -> float:
	return _walk


func shard_radius_multiplier() -> float:
	return _shard_radius


func is_neutral() -> bool:
	return _damage == 1.0 and _walk == 1.0 and _shard_radius == 1.0


func ranks() -> Dictionary:
	# A COPY of the effective stat ranks that produced this snapshot (node id
	# -> rank), for diagnostics and tests only.
	return _ranks.duplicate(true)


func snapshot() -> Dictionary:
	return {"character_id": _character_id, "damage": _damage, "walk": _walk, "shard_radius": _shard_radius,
		"ranks": _ranks.duplicate(true)}
