extends RefCounted

# ---------------------------------------------------------------------------
# DeathContext: the FROZEN facts of ONE genuine enemy death (package 4a,
# docs/ARCHITECTURE.md "Combat lifecycle and effect primitives"). Preloaded
# (never a global class); no nodes, no autoloads, no damage formula.
#
# WHO CREATES IT
#   Enemy.take_hit() creates exactly ONE per enemy, on the lethal hit, right
#   after the killing DamageSource kind was recorded and BEFORE `_on_death`,
#   `defeated` or `hazard_requested` run (Enemy.get_death_context()). The
#   is_dead guard makes a second lethal call impossible, so reentrant hits,
#   several hits in one step or any listener order never create a second one.
#   Removal paths (distance cleanup, cap replacement, crowd thinning, travel
#   clean-up, secured retirement) never create one: they are not deaths.
#
# WHAT IT HOLDS (all plain values; no node reference, alive or dead)
#   victim_id      the dead enemy's instance id (an id, never a node)
#   position       the world position AT the lethal hit (a Vector3 copy): it
#                  never follows the node when the corpse is moved or freed
#   cause          the killing DamageSource kind (== Enemy.death_cause)
#   definition_id  the EnemyDefinition id (&"" when unknown)
# Consumers that queue work (PowderMarks explosions, the Bleeding Edge spread,
# the Bloated death hazard request) copy these values; none keeps the enemy.
#
# FROZEN AT CREATION (same pattern as AttackContext)
#   _init() fills the fields and freezes them; every later write is refused
#   and counted in writes_refused; `frozen` can never be cleared. Every field
#   is a value type, so no getter can hand out a mutable inner container.
#
# PROC PREDICATES
#   Thin delegations to DamageSource (the ONE proc policy); this object adds
#   no rule of its own.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")

var victim_id: int = 0:
	set(value):
		if _guard():
			victim_id = value
var position: Vector3 = Vector3.ZERO:
	set(value):
		if _guard():
			position = value
var cause: int = DamageSource.NONE:
	set(value):
		if _guard():
			cause = value
var definition_id: StringName = &"":
	set(value):
		if _guard():
			definition_id = value
var frozen: bool = false:
	set(value):
		# One way only: a frozen context never thaws.
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0


func _init(victim: int = 0, at: Vector3 = Vector3.ZERO, killing_kind: int = DamageSource.NONE,
		definition_name: StringName = &"") -> void:
	victim_id = victim
	position = at if at.is_finite() else Vector3.ZERO
	cause = killing_kind
	definition_id = definition_name
	frozen = true


func _guard() -> bool:
	if frozen:
		writes_refused += 1
		return false
	return true


func is_valid() -> bool:
	return frozen and victim_id != 0


func may_detonate_mark() -> bool:
	return DamageSource.may_detonate_mark(cause)


func may_spread_bleed() -> bool:
	return DamageSource.may_spread_bleed(cause)


func counts_for_soul_harvest() -> bool:
	return DamageSource.counts_for_soul_harvest(cause)


func is_player_attributed() -> bool:
	return DamageSource.is_player_attributed(cause)


func describe() -> Dictionary:
	# A NEW dictionary per call (diagnostics); never an inner container.
	return {"victim_id": victim_id, "position": position, "cause": cause, "definition_id": definition_id,
		"frozen": frozen}
