extends RefCounted

# ---------------------------------------------------------------------------
# CombatTeam: the TEAM / ORIGIN and EFFECT KIND vocabularies of package 4e
# (docs/ARCHITECTURE.md "Combat targeting and provenance", local
# docs/COMBAT_TARGETING.md). Preloaded (never a global class); static
# constants and pure helpers only, no state, no nodes, no autoloads.
#
# SEPARATE DIMENSIONS (never merged into one enum)
#   team / origin    WHO owns an attack: PLAYER, ENEMY, ENVIRONMENT or UNKNOWN
#   effect kind      WHAT a hit does to its target: PUSH, DAMAGE, STATUS
#   DamageSource     the TECHNICAL damage kind (projectile, melee, bleed ...);
#                    scripts/combat/damage_source.gd, unchanged and NOT
#                    extended: no enemy / environment kind was added, and
#                    no team is ever inferred from a DamageSource number
#   reward instigator  WHO a death is credited to (HitProvenance)
#   target permission  which team / effect pairs an attack may affect
#                    (TargetPolicy)
#
# VALUES
#   UNKNOWN 0, PLAYER 1, ENEMY 2 deliberately EQUAL AttackContext.TEAM_NONE /
#   TEAM_PLAYER / TEAM_ENEMY, so every existing frozen context keeps its
#   numbers and describe() output. The mapping is nevertheless EXPLICIT
#   (from_attack_team), so a future AttackContext value can never become a
#   known team by accident. ENVIRONMENT (3) is new: hazards, the world.
#   Effects are single bits so a policy can hold a mask of them.
#
# FAIL CLOSED
#   is_known_team() is false for UNKNOWN and every out-of-range value;
#   team_bit() is 0 for them, so no mask can ever contain an unknown team.
#   is_single_effect() accepts exactly one known effect bit.
# ---------------------------------------------------------------------------

const UNKNOWN := 0
const PLAYER := 1
const ENEMY := 2
const ENVIRONMENT := 3

const EFFECT_NONE := 0
const EFFECT_PUSH := 1
const EFFECT_DAMAGE := 2
const EFFECT_STATUS := 4
const EFFECT_ALL := EFFECT_PUSH | EFFECT_DAMAGE | EFFECT_STATUS


static func is_known_team(team: int) -> bool:
	return team == PLAYER or team == ENEMY or team == ENVIRONMENT


static func team_bit(team: int) -> int:
	# One bit per KNOWN team; 0 for UNKNOWN / invalid (never part of a mask).
	if not is_known_team(team):
		return 0
	return 1 << team


static func is_single_effect(effect: int) -> bool:
	return effect == EFFECT_PUSH or effect == EFFECT_DAMAGE or effect == EFFECT_STATUS


static func sanitize_effects(mask: int) -> int:
	# Unknown bits are dropped, never kept as a hidden permission.
	return mask & EFFECT_ALL


static func sanitize_teams(mask: int) -> int:
	return mask & (team_bit(PLAYER) | team_bit(ENEMY) | team_bit(ENVIRONMENT))


static func from_attack_team(attack_team: int) -> int:
	# AttackContext.TEAM_* -> CombatTeam, explicitly (see VALUES).
	match attack_team:
		1:
			return PLAYER
		2:
			return ENEMY
		3:
			return ENVIRONMENT
	return UNKNOWN


static func team_name(team: int) -> StringName:
	# Diagnostics only (stable ids, never shown to players).
	match team:
		PLAYER:
			return &"player"
		ENEMY:
			return &"enemy"
		ENVIRONMENT:
			return &"environment"
	return &"unknown"
