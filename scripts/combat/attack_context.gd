extends RefCounted

# ---------------------------------------------------------------------------
# AttackContext: the shared, FROZEN metadata of ONE attack flight
# (docs/ARCHITECTURE.md "Projectile foundation"). Preloaded (never a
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
# PLAYER MELEE (planned, docs/ARCHITECTURE.md "Projectile foundation"): a future MeleeAttack3D /
# MeleeResolver base will describe a swing with the same context (team
# PLAYER, kind MELEE, attack_id = the swing id). The projectile foundation sets no melee,
# contact or ground rule; CombatController.perform_melee + MeleeArc stay the
# swing resolver and melee_slash.gd stays presentation only.
#
# TARGETING AND PROVENANCE (docs/ARCHITECTURE.md "Combat targeting and provenance")
#   Optional TRAILING constructor arguments (every existing call keeps its
#   meaning): a stable weapon key, a stable attack key and an explicit
#   TargetPolicy. The context then freezes ONE HitProvenance of this flight
#   (get_hit_provenance(): team, source id, kind, keys, attack / flight id,
#   reward instigator, chain root = flight id, generation 0) and carries its
#   policy (get_target_policy()). Without an explicit policy the team's
#   compatibility default is used (TargetPolicy.default_for_team: PLAYER ->
#   enemies, ENEMY -> the player; never same team, never self), i.e. exactly
#   the compatibility rules. The reward instigator of a PLAYER context is the player
#   (source id); an ENEMY context names that enemy, whatever it targets.
#   describe() keeps its EXACT key set (golden controls); the new facts have
#   their own accessors and describe_provenance().
#
# PLAYER HIT PROFILE (player health, docs/ARCHITECTURE.md "Player health and the
# hostile hit profile")
#   A further optional TRAILING constructor argument freezes hp_damage: the
#   PLAYER HP an accepted hit of this ENEMY / ENVIRONMENT attack deals (player
#   HP units, 0..RunState.MAX_HIT_HP_DAMAGE; invalid values become 0). Together
#   with `infects` it is the attack's explicit profile, frozen when the attack
#   begins (windup / warning / launch) and judged by CombatController's ONE
#   player judge (RunState.apply_player_hit). A context whose profile does
#   nothing (0 HP and infects false) is refused there before any side effect:
#   no producer can invent a default attack. hp_damage > 0 with infects =
#   false is a REAL damaging hit (it is never discarded for !infects since
#   player health exists). describe() keeps its key set; describe_player_hit() reports the
#   profile separately. A PLAYER flight keeps hp_damage 0 (it never targets
#   the player).
# ---------------------------------------------------------------------------

const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")

const TEAM_NONE := 0
const TEAM_PLAYER := 1
const TEAM_ENEMY := 2
# Combat targeting: an environment-owned attack (hazards, the world). No producer
# uses it yet; CombatTeam.from_attack_team maps it explicitly.
const TEAM_ENVIRONMENT := 3
# PLAYER HIT PROFILE bound of one hit (equals RunState.MAX_HIT_HP_DAMAGE).
const MAX_PLAYER_HP_DAMAGE := 1000.0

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
# Player health (see PLAYER HIT PROFILE): player HP dealt by an accepted hit.
var hp_damage: float = 0.0:
	set(value):
		if _guard():
			hp_damage = value
var frozen: bool = false:
	set(value):
		# One way only: a frozen context never thaws.
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0
# Combat targeting (see TARGETING AND PROVENANCE): frozen with the context.
var _provenance: HitProvenance = null:
	set(value):
		if _guard():
			_provenance = value


func _init(team_value: int = TEAM_NONE, source: int = 0, attack: int = 0, kind: int = 0,
		infects_player: bool = false, may_intercept: bool = false, weapon_key: StringName = &"",
		attack_key: StringName = &"", policy: TargetPolicy = null, player_hp_damage: float = 0.0) -> void:
	team = team_value
	source_id = source
	attack_id = attack
	flight_id = next_flight_id()
	damage_kind = kind
	infects = infects_player
	interceptable = may_intercept
	# PLAYER HIT PROFILE: finite, never negative, bounded; a friendly flight
	# never carries player damage.
	if team_value != TEAM_PLAYER and is_finite(player_hp_damage) and player_hp_damage > 0.0:
		hp_damage = minf(player_hp_damage, MAX_PLAYER_HP_DAMAGE)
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


func affects_player() -> bool:
	# PLAYER HIT PROFILE: does an accepted hit of this frozen hostile attack
	# change anything (HP damage and / or infection)? A context that answers
	# false is refused by the player judge before any side effect.
	return frozen and (team == TEAM_ENEMY or team == TEAM_ENVIRONMENT) and (hp_damage > 0.0 or infects)


func hostile_attack_key() -> StringName:
	# The stable attack key of this flight's frozen provenance (&"" unknown).
	var key: StringName = _provenance.attack_key if _provenance != null else &""
	return &"" if key == HitProvenance.UNKNOWN_KEY else key


func describe_player_hit() -> Dictionary:
	# Separate diagnostics of the PLAYER HIT PROFILE (describe() is golden).
	return {"attack_key": hostile_attack_key(), "hp_damage": hp_damage, "infects": infects, "team": team,
		"source_id": source_id, "flight_id": flight_id}


func describe() -> Dictionary:
	return {"team": team, "source_id": source_id, "attack_id": attack_id, "flight_id": flight_id,
		"damage_kind": damage_kind, "infects": infects, "interceptable": interceptable, "frozen": frozen}


# ---------------------------------------- targeting / provenance accessors --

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
