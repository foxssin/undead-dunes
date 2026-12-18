extends RefCounted

# ---------------------------------------------------------------------------
# PassiveTraitRuntime: the RUN-SCOPED live state of the equipped cardless
# traits (docs/ARCHITECTURE.md "Passives", Traits). The Player creates ONE in
# apply_meta_build() from the run's frozen, immutable PassiveTraitSet
# (SkillTreeBuild.traits()); Restart / a new run builds a new Player and so a
# fresh runtime. Pure and preloaded (never a global class); names no
# autoload; reads no profile.
#
# WHAT IT ADDS TO THE SET: the momentum clock (the only mutable state) and
# the live factors the Player consumes:
#   walk_factor(hp, max)       walk_speed channel incl. momentum, applied ONCE
#                              in Player.walk_multiplier_for (every walking
#                              step and the walking previews)
#   weapon_damage_factor(...)  weapon_damage channel incl. low health, frozen
#                              into each DIRECT attack's payload at the
#                              trigger (AttackPayload.trait_damage_mult)
# Unconditional and conditional values of one channel are ADDED first, then
# clamped once (PassiveTraitSet.live_factor): Glass Cannon +30 % and an
# active Last Stand +40 % give x1.70.
#
# MOMENTUM CLOCK (seconds in a PackedFloat64Array slot): observe_motion() is
# called once per PLAYING walking physics step with the step's delta and
# whether it was REAL voluntary walking (is_voluntary_step: walking input,
# the walking branch, and the body actually advanced along that input inside
# this step's move_and_slide). A real step adds delta (capped at the longest
# ramp), any other observed step resets the clock to 0 at once. Dash, Ultimate
# dash, knockback, travel and debug placement never call it as voluntary;
# the Player freezes it (no call at all) while combat is disabled (pause,
# choices, travel fade, SECURED, RESULT) and reset_motion() on area travel.
# Without a momentum trait the clock never moves and nothing is counted.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")

# A step is real walking when the body advanced at least this fraction of the
# walked distance ALONG the walking input (sliding along a wall at a shallow
# angle still counts; pushing into a wall does not) ...
const MIN_PROGRESS_FRACTION := 0.25
# ... and not more than this multiple of it (a jump inside one step is a
# teleport or an external shove, never walking).
const MAX_STEP_FACTOR := 2.0
# Below this intended walking speed (m/s) there is no walking input.
const MIN_WALK_SPEED := 0.05
const SLOT_MOVING := 0

var _set: TraitSet = null
var _timing := PackedFloat64Array([0.0])
var _ramp := 0.0
# Diagnostics (tests): observed steps, real walking steps, clock resets.
var observed_steps: int = 0
var moving_steps: int = 0
var resets: int = 0


func _init(source_set: TraitSet = null) -> void:
	_set = source_set if source_set != null else TraitSet.new()
	_ramp = _set.ramp_seconds()


func trait_set() -> TraitSet:
	return _set


func is_empty() -> bool:
	return _set.is_empty()


func has_momentum() -> bool:
	return _ramp > 0.0


func moving_seconds() -> float:
	return _timing[SLOT_MOVING]


static func is_voluntary_step(walking: bool, intended_velocity: Vector3, displacement: Vector3, delta: float) -> bool:
	# See MOMENTUM CLOCK. Horizontal only; `intended_velocity` is the walking
	# velocity this step asked for, `displacement` the body's actual movement
	# inside this step's move_and_slide (never an external jump before it).
	if not walking or not (delta > 0.0) or not is_finite(delta):
		return false
	var wanted := Vector3(intended_velocity.x, 0.0, intended_velocity.z)
	var speed := wanted.length()
	if not is_finite(speed) or speed < MIN_WALK_SPEED:
		return false
	var moved := Vector3(displacement.x, 0.0, displacement.z)
	if not moved.is_finite():
		return false
	var step := speed * delta
	if moved.length() > step * MAX_STEP_FACTOR + 0.0001:
		return false
	return moved.dot(wanted / speed) >= step * MIN_PROGRESS_FRACTION


func observe_motion(delta: float, voluntary: bool) -> void:
	# One observed PLAYING walking-capable step (see MOMENTUM CLOCK).
	if _ramp <= 0.0:
		return
	observed_steps += 1
	if voluntary and delta > 0.0 and is_finite(delta):
		moving_steps += 1
		_timing[SLOT_MOVING] = minf(_timing[SLOT_MOVING] + delta, _ramp)
		return
	reset_motion()


func reset_motion() -> void:
	# The clock back to 0 (stop, wall, dash, travel). Idempotent.
	if _timing[SLOT_MOVING] != 0.0:
		resets += 1
	_timing[SLOT_MOVING] = 0.0


func momentum_progress() -> float:
	return TraitSet.ramp_progress(_timing[SLOT_MOVING], _ramp) if _ramp > 0.0 else 0.0


func walk_factor(hp: float, max_hp: float) -> float:
	return _set.live_factor(TraitSet.CHANNEL_WALK_SPEED, hp, max_hp, _timing[SLOT_MOVING])


func weapon_damage_factor(hp: float, max_hp: float) -> float:
	return _set.live_factor(TraitSet.CHANNEL_WEAPON_DAMAGE, hp, max_hp, _timing[SLOT_MOVING])


func static_weapon_damage_factor() -> float:
	# The unconditional part only (Glass Cannon): the level-up card previews.
	return _set.factor(TraitSet.CHANNEL_WEAPON_DAMAGE)


func hud_entries(hp: float, max_hp: float) -> Array[Dictionary]:
	# Plain feedback data per equipped trait, loadout order:
	#   {"id", "name" (English source), "kind": &"" (unconditional) /
	#    low_health / momentum, "active": bool, "bonus": current contribution}
	var result: Array[Dictionary] = []
	for passive_id in _set.ids():
		var condition := _set.condition_of(passive_id)
		var kind := StringName(condition.get("kind", &""))
		var bonus := 0.0
		if not condition.is_empty():
			bonus = TraitSet.condition_bonus(condition, hp, max_hp, _timing[SLOT_MOVING])
		result.append({"id": passive_id, "name": Catalog.display_name(passive_id), "kind": kind,
			"active": kind == &"" or bonus != 0.0, "bonus": bonus})
	return result


func snapshot(hp: float = 1.0, max_hp: float = 1.0) -> Dictionary:
	return {"traits": _set.ids(), "moving_seconds": _timing[SLOT_MOVING], "progress": momentum_progress(),
		"walk_factor": walk_factor(hp, max_hp), "weapon_damage_factor": weapon_damage_factor(hp, max_hp),
		"observed_steps": observed_steps, "moving_steps": moving_steps, "resets": resets}
