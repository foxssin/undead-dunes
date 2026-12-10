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
#
# SHARED EFFECTS (package 2b, docs/SHARED_PROGRESSION.md): the same snapshot
# also freezes the GLOBAL shared nodes ONCE, captured from the same profile
# at the same moment (plain ints, sanitized):
#   cure_capacity()     carried-Cure capacity target 1..3 (base 1)
#   starting_cures()    Cures packed at the start of a NEW run 0..1
#   insight_rank()      permanent Insight 0..3 (RunState.insight binds it)
#   rerolls_per_run()   level-up rerolls of this run: 0 (locked) or 3
#   passive_slots()     passive equipment capacity 1..3
# The 2a multipliers are unaffected (a neutral shared block keeps them
# bit-exact) and is_neutral() keeps its 2a meaning (stats only).
#
# PASSIVE LOADOUT (package 3a, docs/PASSIVES.md): equipped_passives() is the
# character's VALID equipped passives at capture time (owned, catalog ids,
# unique, at most passive_slots(), slot order). The Arena composes the run's
# PassiveController from exactly this list; an equip change, purchase or
# respec afterwards never reaches the running build. A build without the
# argument (tests, neutral) has no passive.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")

const MAX_DAMAGE_MULTIPLIER := 2.0
const MAX_WALK_MULTIPLIER := 1.5
const MAX_SHARD_RADIUS_MULTIPLIER := 2.0
const BASE_CURE_CAPACITY := 1
const MAX_CURE_CAPACITY := 3
const MAX_STARTING_CURES := 1
const MAX_INSIGHT_RANK := 3
const MAX_REROLLS_PER_RUN := 3
const BASE_PASSIVE_SLOTS := 1
const MAX_PASSIVE_SLOTS := 3

var _character_id: StringName = &""
var _damage := 1.0
var _walk := 1.0
var _shard_radius := 1.0
var _ranks: Dictionary = {}
var _cure_capacity := BASE_CURE_CAPACITY
var _starting_cures := 0
var _insight_rank := 0
var _rerolls_per_run := 0
var _passive_slots := BASE_PASSIVE_SLOTS
var _passives: Array[StringName] = []


func _init(owner_id: StringName = &"", damage_value: float = 1.0, walk_value: float = 1.0,
		radius_value: float = 1.0, rank_table: Dictionary = {}, shared: Dictionary = {},
		passive_list: Array = []) -> void:
	_character_id = owner_id
	_damage = _clean(damage_value, MAX_DAMAGE_MULTIPLIER)
	_walk = _clean(walk_value, MAX_WALK_MULTIPLIER)
	_shard_radius = _clean(radius_value, MAX_SHARD_RADIUS_MULTIPLIER)
	_ranks = rank_table.duplicate(true)
	_cure_capacity = _clean_int(shared.get(&"cure_capacity", BASE_CURE_CAPACITY), BASE_CURE_CAPACITY,
		MAX_CURE_CAPACITY, BASE_CURE_CAPACITY)
	_starting_cures = _clean_int(shared.get(&"starting_cures", 0), 0, MAX_STARTING_CURES, 0)
	_insight_rank = _clean_int(shared.get(&"insight_rank", 0), 0, MAX_INSIGHT_RANK, 0)
	# Rerolls are all-or-nothing: only an EXACT 3 (int, or finite integral
	# float 3.0) unlocks; anything else -- including higher values -- fails
	# closed to 0. The raw value is checked BEFORE any clamping.
	_rerolls_per_run = _clean_rerolls(shared.get(&"rerolls_per_run", 0))
	_passive_slots = _clean_int(shared.get(&"passive_slots", BASE_PASSIVE_SLOTS), BASE_PASSIVE_SLOTS,
		MAX_PASSIVE_SLOTS, BASE_PASSIVE_SLOTS)
	# Known catalog passives only, each once, never more than the slots.
	for value: Variant in passive_list:
		if not (value is StringName or value is String):
			continue
		var passive_id := StringName(value)
		if PassiveCatalog.has(passive_id) and not _passives.has(passive_id) and _passives.size() < _passive_slots:
			_passives.append(passive_id)


static func neutral(owner_id: StringName = &"") -> RefCounted:
	var script: GDScript = load("res://scripts/progression/skill_trees/skill_tree_build.gd")
	return script.new(owner_id)


static func _clean(value: float, maximum: float) -> float:
	if not is_finite(value):
		return 1.0
	return clampf(value, 1.0, maximum)


static func _clean_int(value: Variant, minimum: int, maximum: int, fallback: int) -> int:
	# Integral values only (an int, or a float without a fraction); anything
	# else is the neutral fallback. Clamped into minimum..maximum.
	if value is int:
		return clampi(int(value), minimum, maximum)
	if value is float and is_finite(float(value)) and float(value) == floorf(float(value)):
		return clampi(int(value), minimum, maximum)
	return fallback


static func _clean_rerolls(value: Variant) -> int:
	# Exact-match only, no clamping: int 3 or a finite float exactly 3.0.
	# bool, other types, other numbers (0, 1, 2, 4, 99, -1, 3.5, INF, NAN) -> 0.
	if typeof(value) == TYPE_INT:
		return MAX_REROLLS_PER_RUN if int(value) == MAX_REROLLS_PER_RUN else 0
	if typeof(value) == TYPE_FLOAT:
		var number: float = float(value)
		if is_finite(number) and number == float(MAX_REROLLS_PER_RUN):
			return MAX_REROLLS_PER_RUN
	return 0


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


func cure_capacity() -> int:
	return _cure_capacity


func starting_cures() -> int:
	return _starting_cures


func insight_rank() -> int:
	return _insight_rank


func rerolls_per_run() -> int:
	return _rerolls_per_run


func rerolls_allowed() -> bool:
	return _rerolls_per_run > 0


func passive_slots() -> int:
	return _passive_slots


func equipped_passives() -> Array[StringName]:
	# A COPY of the frozen, valid passive loadout (slot order).
	return _passives.duplicate()


func has_passive(passive_id: StringName) -> bool:
	return _passives.has(passive_id)


func shared_effects() -> Dictionary:
	# A COPY of the frozen shared block (plain ints).
	return {&"cure_capacity": _cure_capacity, &"starting_cures": _starting_cures, &"insight_rank": _insight_rank,
		&"rerolls_per_run": _rerolls_per_run, &"passive_slots": _passive_slots}


func is_shared_neutral() -> bool:
	return _cure_capacity == BASE_CURE_CAPACITY and _starting_cures == 0 and _insight_rank == 0 \
		and _rerolls_per_run == 0 and _passive_slots == BASE_PASSIVE_SLOTS


func snapshot() -> Dictionary:
	return {"character_id": _character_id, "damage": _damage, "walk": _walk, "shard_radius": _shard_radius,
		"ranks": _ranks.duplicate(true), "shared": shared_effects(), "passives": _passives.duplicate()}
