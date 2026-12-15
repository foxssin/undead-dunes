extends RefCounted

# ---------------------------------------------------------------------------
# TargetPolicy: the IMMUTABLE target / effect permission of one attack
# (docs/ARCHITECTURE.md "Combat targeting and provenance"). Preloaded (never a global class);
# plain values only, no nodes, no autoloads, no scene queries.
#
# OWNERSHIP
#   A policy is a VALUE carried by an attack: AttackContext.get_target_policy()
#   and HitProvenance.policy. It never looks at the scene: the caller supplies
#   the source team / id and the target team / id it already knows, and
#   permits() answers with a pure decision. It deals no damage, judges no
#   collision and opens no second infection / register_hit path; infection
#   stays AttackContext.infects and shield interception stays
#   AttackContext.may_be_intercepted() (the existing Scrap Guardian rule).
#
# FIELDS (frozen at construction, every later write refused and counted)
#   target_teams    mask of CombatTeam.team_bit() targets the attack may touch
#   other_effects   effects allowed on a target of a DIFFERENT known team
#   same_effects    effects allowed on a SAME-team target that is not the
#                   source itself; opt-in (0 = no friendly fire). The target
#                   team must still be in target_teams.
#   self_effects    effects allowed on the source ITSELF; explicit (0 = never).
#                   Neither target_teams nor same_effects can enable self
#                   effects: a team mask alone never means self damage.
# Effects are configured SEPARATELY, so a future PushOnly charge (PUSH on the
# own team, DAMAGE on the player), a Damage charge and a Status aura are
# three different policies, not one flag.
#
# FAIL CLOSED (permits() answers false)
#   an unknown / invalid source or target team, a target id of 0 (no
#   identity), an effect that is not exactly ONE known effect bit, and every
#   pair the masks do not name. A source id of 0 (an anonymous source such as
#   a test bullet) simply cannot match any target as "self".
#
# DEFAULTS (default_for_team; cached shared immutable instances)
#   PLAYER       enemies: PUSH | DAMAGE | STATUS (knockback, damage, bleed)
#   ENEMY        the player: DAMAGE (an accepted contact hit; whether it
#                infects stays the explicit AttackContext.infects flag)
#   ENVIRONMENT  the player: DAMAGE (hazards judge only the player today)
#   UNKNOWN      nothing
# None of them allows same-team or self effects, i.e. exactly today's rules:
# no enemy friendly fire, no player self damage.
# ---------------------------------------------------------------------------

const CombatTeam := preload("res://scripts/combat/combat_team.gd")
# This script's own path: the static factory below instances it through the
# (cached) resource instead of a self-preload.
const SELF_PATH := "res://scripts/combat/target_policy.gd"

# Cached immutable defaults, one per team key (at most 4 entries).
static var _defaults: Dictionary = {}

var target_teams: int = 0:
	set(value):
		if _guard():
			target_teams = value
var other_effects: int = 0:
	set(value):
		if _guard():
			other_effects = value
var same_effects: int = 0:
	set(value):
		if _guard():
			same_effects = value
var self_effects: int = 0:
	set(value):
		if _guard():
			self_effects = value
var frozen: bool = false:
	set(value):
		# One way only: a frozen policy never thaws.
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0


func _init(teams: int = 0, effects_on_others: int = 0, effects_on_same_team: int = 0,
		effects_on_self: int = 0) -> void:
	# Unknown bits are dropped (never a hidden permission).
	target_teams = CombatTeam.sanitize_teams(teams)
	other_effects = CombatTeam.sanitize_effects(effects_on_others)
	same_effects = CombatTeam.sanitize_effects(effects_on_same_team)
	self_effects = CombatTeam.sanitize_effects(effects_on_self)
	frozen = true


func _guard() -> bool:
	if frozen:
		writes_refused += 1
		return false
	return true


static func default_for_team(team: int) -> RefCounted:
	# The compatibility default of every existing producer (see DEFAULTS).
	# Shared instances are safe: a policy is immutable.
	var key := team if CombatTeam.is_known_team(team) else CombatTeam.UNKNOWN
	if _defaults.has(key):
		return _defaults[key] as RefCounted
	var script := load(SELF_PATH) as GDScript
	var policy: RefCounted
	if key == CombatTeam.PLAYER:
		policy = script.new(CombatTeam.team_bit(CombatTeam.ENEMY), CombatTeam.EFFECT_ALL)
	elif key == CombatTeam.ENEMY or key == CombatTeam.ENVIRONMENT:
		policy = script.new(CombatTeam.team_bit(CombatTeam.PLAYER), CombatTeam.EFFECT_DAMAGE)
	else:
		policy = script.new()
	_defaults[key] = policy
	return policy


func permits(source_team: int, source_id: int, target_team: int, target_id: int, effect: int) -> bool:
	# THE pure decision (see FAIL CLOSED). No scene access, no side effect.
	if not frozen or not CombatTeam.is_known_team(source_team) or not CombatTeam.is_known_team(target_team):
		return false
	if target_id == 0 or not CombatTeam.is_single_effect(effect):
		return false
	if source_id != 0 and target_id == source_id:
		# Self is decided ONLY by the explicit self mask.
		return (self_effects & effect) != 0
	if (target_teams & CombatTeam.team_bit(target_team)) == 0:
		return false
	if target_team == source_team:
		return (same_effects & effect) != 0
	return (other_effects & effect) != 0


func allows_same_team() -> bool:
	return same_effects != 0


func allows_self() -> bool:
	return self_effects != 0


func is_empty() -> bool:
	return target_teams == 0 and self_effects == 0


func describe() -> Dictionary:
	# A NEW dictionary per call (diagnostics); never an inner container.
	return {"target_teams": target_teams, "other_effects": other_effects, "same_effects": same_effects,
		"self_effects": self_effects, "frozen": frozen}
