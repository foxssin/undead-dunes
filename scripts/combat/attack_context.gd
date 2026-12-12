extends RefCounted

# ---------------------------------------------------------------------------
# AttackContext: the shared, FROZEN metadata of ONE attack flight (package
# 3c, docs/ARCHITECTURE.md "Projectile foundation"). Preloaded (never a
# global class); no nodes, no autoloads.
#
# WHAT IT IS
#   Who attacks (team, source instance id: an id, never a node reference, so
#   a flying spit outlives its Bloated), which trigger / swing it belongs to
#   (attack_id, the run-owned weapon action id or 0), which ONE flight this is
#   (flight_id: unique per context, never reused), the EXISTING DamageSource
#   kind its hits use, and two explicit flags:
#     infects        a contact with the PLAYER goes to the existing infection
#                    judge (CombatController._try_contact_hit: protections,
#                    immunity, cures first, mutation / result flow)
#     interceptable  a Scrap Guardian shield may block it (only ENEMY flights
#                    that say so; a friendly flight is never a shield target)
# WHAT IT IS NOT
#   No damage formula: player damage stays AttackPayload.hit_damage (crit,
#   execute, falloff, Predatory Hunger) and the shared per-trigger budgets
#   (ImpactContext, ShrapnelContext) stay on the payload. No hit lists: every
#   flight keeps its own (bullet _hit_ids), nothing mutable is shared.
#
# FROZEN AT LAUNCH
#   _init() fills the fields and freezes them; every later write is refused
#   (and counted in writes_refused); `frozen` itself can never be cleared. A
#   context is immutable for its whole flight.
#
# MELEE (follow-up package, docs/ARCHITECTURE.md): the planned MeleeAttack3D /
# MeleeResolver base will describe a swing with the same context (team
# PLAYER, kind MELEE, attack_id = the swing id). Package 3c changes no melee,
# contact or ground rule; CombatController.perform_melee + MeleeArc stay the
# swing resolver and melee_slash.gd stays presentation only.
#
# TARGETING AND PROVENANCE (package 4e, docs/COMBAT_TARGETING.md)
#   Optional TRAILING constructor arguments (every existing call keeps its
#   meaning): a stable weapon key, a stable attack key and an explicit
#   TargetPolicy. The context then freezes ONE HitProvenance of this flight
#   (get_hit_provenance(): team, source id, kind, keys, attack / flight id,
#   reward instigator, chain root = flight id, generation 0) and carries its
#   policy (get_target_policy()). Without an explicit policy the team's
#   compatibility default is used (TargetPolicy.default_for_team: PLAYER ->
#   enemies, ENEMY -> the player; never same team, never self), i.e. exactly
#   today's rules. The reward instigator of a PLAYER context is the player
#   (source id); an ENEMY context names that enemy, whatever it targets.
#   describe() keeps its EXACT key set (golden controls); the new facts have
#   their own accessors and describe_provenance().
# ---------------------------------------------------------------------------

const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")

const TEAM_NONE := 0
const TEAM_PLAYER := 1
const TEAM_ENEMY := 2
# Package 4e: an environment-owned attack (hazards, the world). No producer
# uses it yet; CombatTeam.from_attack_team maps it explicitly.
const TEAM_ENVIRONMENT := 3

static var _next_flight: int = 0

var team: int = TEAM_NONE:
	set(value):
		if _guard():
			team = value
var source_id: int = 0:
	set(value):
		if _guard():
			source_id = value
var attack_id: int = 0:
	set(value):
		if _guard():
			attack_id = value
var flight_id: int = 0:
	set(value):
		if _guard():
			flight_id = value
var damage_kind: int = 0:
	set(value):
		if _guard():
			damage_kind = value
var infects: bool = false:
	set(value):
		if _guard():
			infects = value
var interceptable: bool = false:
	set(value):
		if _guard():
			interceptable = value
var frozen: bool = false:
	set(value):
		# One way only: a frozen context never thaws.
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0
# Package 4e (see TARGETING AND PROVENANCE): frozen with the context.
var _provenance: HitProvenance = null:
	set(value):
		if _guard():
			_provenance = value


func _init(team_value: int = TEAM_NONE, source: int = 0, attack: int = 0, kind: int = 0,
		infects_player: bool = false, may_intercept: bool = false, weapon_key: StringName = &"",
		attack_key: StringName = &"", policy: TargetPolicy = null) -> void:
	team = team_value
	source_id = source
	attack_id = attack
	flight_id = next_flight_id()
	damage_kind = kind
	infects = infects_player
	interceptable = may_intercept
	var owner_team := CombatTeam.from_attack_team(team_value)
	# The reward instigator is the attack's own owner (never its target).
	_provenance = HitProvenance.new(owner_team, source, kind, weapon_key, attack_key, attack, flight_id, owner_team,
		source, flight_id, 0, policy)
	frozen = true


func _guard() -> bool:
	if frozen:
		writes_refused += 1
		return false
	return true


static func next_flight_id() -> int:
	_next_flight += 1
	return _next_flight


func is_enemy() -> bool:
	return team == TEAM_ENEMY


func is_friendly() -> bool:
	return team == TEAM_PLAYER


func may_be_intercepted() -> bool:
	# The ONLY question a Scrap Guardian shield asks (see the header).
	return frozen and team == TEAM_ENEMY and interceptable


func describe() -> Dictionary:
	return {"team": team, "source_id": source_id, "attack_id": attack_id, "flight_id": flight_id,
		"damage_kind": damage_kind, "infects": infects, "interceptable": interceptable, "frozen": frozen}


# ------------------------------------------------- package 4e accessors --

func combat_team() -> int:
	# The CombatTeam of this attack's owner (explicit mapping, see CombatTeam).
	return CombatTeam.from_attack_team(team)


func get_hit_provenance() -> HitProvenance:
	# The frozen provenance of this flight (immutable; safe to hand to a
	# receiver and to keep after the shooter / this context is gone).
	return _provenance


func get_target_policy() -> TargetPolicy:
	return _provenance.policy if _provenance != null else null


func permits(target_team: int, target_id: int, effect: int) -> bool:
	# Pure: may THIS attack apply `effect` to that target? (TargetPolicy).
	return frozen and _provenance != null and _provenance.permits(target_team, target_id, effect)


func describe_provenance() -> Dictionary:
	# Separate diagnostics (a NEW dictionary); describe() stays unchanged.
	return _provenance.describe_provenance() if _provenance != null else {}
