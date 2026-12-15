extends RefCounted

# ---------------------------------------------------------------------------
# DeathContext: the FROZEN facts of ONE genuine enemy death (combat lifecycle,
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
#
# KILLING HIT PROVENANCE (docs/ARCHITECTURE.md "Combat targeting and provenance")
#   An optional TRAILING constructor argument: the frozen HitProvenance of the
#   hit that killed (Enemy's last ACCEPTED hit, i.e. this lethal one), read
#   through get_killing_hit(). It is frozen into the context BEFORE any death
#   hook, signal or callback, holds only values (source team / id, kind,
#   weapon / attack keys, reward instigator, chain root / generation) and so
#   survives the attacker AND the victim being freed. A legacy producer's
#   killing hit is the explicit HitProvenance.legacy(kind) bridge (identity
#   UNKNOWN, never a guessed weapon). A fixture / adapter context without one
#   answers null. describe() keeps its EXACT key set (golden controls);
#   describe_provenance() is the separate diagnostics accessor.
#   derive_death_effect() builds a NEW frozen child provenance for an effect
#   this death causes (e.g. a future Bloater poison chain); the killing hit
#   and this context are never mutated.
#
# KILLING HIT PRESENTATION (docs/ARCHITECTURE.md "Weapon-dependent
# death presentation")
#   An optional TRAILING constructor argument after the enemy-interactions assist fact:
#   the frozen DeathVisualHint the lethal ACCEPTED hit carried (weapon /
#   attack keys, ids, flat direction, swing centre), read through
#   get_visual_hint(). Enemy keeps a hint only when it matches the accepted
#   transaction's kind and resets it on every other accepted hit, so this is
#   the lethal hit's own presentation identity or null (fixtures, adapters,
#   every indirect / enemy / environment / unknown death). It is presentation
#   metadata ONLY: no proc, reward, credit or eligibility rule reads it.
#   describe() and describe_provenance() keep their EXACT key sets (golden
#   controls); describe_visual() is a separate diagnostics accessor.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")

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
# Combat targeting (see KILLING HIT PROVENANCE): frozen with the context.
var _killing_hit: HitProvenance = null:
	set(value):
		if _guard():
			_killing_hit = value
# ASSIST (docs/ARCHITECTURE.md "Enemy interactions"): an optional
# TRAILING constructor fact, frozen with the context: the victim's last
# ACCEPTED positive player-owned hit was at most 5 ACTIVE PLAYING seconds old
# at the lethal hit (Enemy._assist_qualified_now). False for fixtures,
# adapters and never-bound actors. describe() keeps its golden keys.
var _player_assist: bool = false:
	set(value):
		if _guard():
			_player_assist = value
# Weapon death presentation (see KILLING HIT PRESENTATION): frozen with the context.
var _visual_hint: DeathVisualHint = null:
	set(value):
		if _guard():
			_visual_hint = value


func _init(victim: int = 0, at: Vector3 = Vector3.ZERO, killing_kind: int = DamageSource.NONE,
		definition_name: StringName = &"", killing_hit: HitProvenance = null, player_assist: bool = false,
		visual_hint: DeathVisualHint = null) -> void:
	victim_id = victim
	position = at if at.is_finite() else Vector3.ZERO
	cause = killing_kind
	definition_id = definition_name
	# Only a FROZEN provenance is kept (a mutable one cannot exist, but a
	# foreign object is never stored).
	_killing_hit = killing_hit if killing_hit != null and killing_hit.frozen else null
	_player_assist = player_assist
	# Weapon death presentation: only a FROZEN hint of the killing kind is kept (the same rule
	# Enemy applies when the hit is accepted; repeated here for adapters).
	_visual_hint = visual_hint if DeathVisualHint.matches(visual_hint, killing_kind) else null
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


# ---------------------------------------- provenance / presentation accessors --

func get_killing_hit() -> HitProvenance:
	# The frozen provenance of the lethal hit, or null (see the header).
	return _killing_hit


func has_killing_hit() -> bool:
	return _killing_hit != null


func player_assist_qualified() -> bool:
	# Enemy interactions: the frozen assist qualification (see _player_assist).
	return _player_assist


func get_visual_hint() -> DeathVisualHint:
	# Weapon death presentation: the lethal hit's frozen presentation hint, or null (see KILLING
	# HIT PRESENTATION). Immutable; safe to keep after every node is gone.
	return _visual_hint


func has_visual_hint() -> bool:
	return _visual_hint != null


func describe_visual() -> Dictionary:
	# Weapon death diagnostics (a NEW dictionary); describe() keeps its key set.
	return {"victim_id": victim_id, "cause": cause, "definition_id": definition_id,
		"visual_hint": _visual_hint.describe() if _visual_hint != null else {}}


func describe_provenance() -> Dictionary:
	# Separate diagnostics (a NEW dictionary, the nested provenance described
	# as a new dictionary as well); describe() stays unchanged.
	return {"victim_id": victim_id, "cause": cause,
		"killing_hit": _killing_hit.describe_provenance() if _killing_hit != null else {}}


func derive_death_effect(team: int, kind: int, attack_name: StringName = &"",
		effect_policy: TargetPolicy = null, carry_instigator: bool = false) -> HitProvenance:
	# A NEW frozen provenance for an effect caused BY this death, owned by the
	# dead victim (source id = victim_id, e.g. ENEMY-owned poison). The reward
	# instigator moves on only when the caller passes carry_instigator = true
	# (an explicit causal chain); otherwise the effect credits its own owner.
	# Null without a valid killing hit: no chain starts from an unknown death.
	if _killing_hit == null or not _killing_hit.is_valid() or _killing_hit.legacy_bridge:
		return null
	return _killing_hit.derive(team, victim_id, kind, attack_name, effect_policy, carry_instigator, false) as HitProvenance
