extends RefCounted

# ---------------------------------------------------------------------------
# MasteryRules: the MINIMAL character mastery foundation (Umsetzung-v1).
# Pure, preloaded, no autoload identifiers. No skins, no stat bonuses: the
# only consumer today is the second Ultimate unlock at level 5.
#
# CURVE (provisional): exactly MAX_LEVEL = 15 levels. Level 1 at 0 XP; the
# TOTAL XP for level L (2..15) is round(100 * (L - 1)^1.65).
#
# PERFORMANCE XP OF ONE RUN (provisional, every input bounded):
#   min(600, valid direct weapon kills)
#   + 10 * min(10, floor(qualified active combat seconds / 60))
#   + 100 * min(3, regular (scheduled) boss victories)
# A valid direct weapon kill is an accepted kill of a living regular enemy by
# the character's own direct weapon (DamageSource.is_direct_weapon), never an
# Ultimate, secondary, unattributed/debug or summoned (optional boss) kill.
# A qualified second is an ACTIVE combat second (UltimateCombatActivity) with
# a direct weapon hit within the last QUALIFY_WINDOW active seconds, so
# standing still near enemies or pausing never earns time XP. Lost runs earn
# their XP like won runs (no victory requirement).
#
# STORAGE: one growing profile COUNTER per character ("mastery_xp.<id>"),
# the existing schema-1 counter type (no schema change, no run list). The
# level is always DERIVED from the counter, never stored.
# ---------------------------------------------------------------------------

const MAX_LEVEL := 15
const CURVE_BASE := 100.0
const CURVE_EXPONENT := 1.65
const KILL_XP_CAP := 600
const MINUTE_XP := 10
const MINUTE_CAP := 10
const SECONDS_PER_MINUTE := 60
const BOSS_XP := 100
const BOSS_CAP := 3
const QUALIFY_WINDOW := 10.0
const MAX_RUN_XP := KILL_XP_CAP + MINUTE_XP * MINUTE_CAP + BOSS_XP * BOSS_CAP
const COUNTER_PREFIX := "mastery_xp."


static func threshold(level: int) -> int:
	# TOTAL XP needed for `level` (1 -> 0). Levels above MAX_LEVEL clamp.
	var clamped := clampi(level, 1, MAX_LEVEL)
	if clamped <= 1:
		return 0
	return roundi(CURVE_BASE * pow(float(clamped - 1), CURVE_EXPONENT))


static func level_for_xp(xp: int) -> int:
	var level := 1
	for candidate in range(2, MAX_LEVEL + 1):
		if xp >= threshold(candidate):
			level = candidate
		else:
			break
	return level


static func run_xp(direct_kills: int, qualified_seconds: int, boss_victories: int) -> int:
	var kills := clampi(direct_kills, 0, KILL_XP_CAP)
	var minutes := clampi(floori(float(maxi(qualified_seconds, 0)) / float(SECONDS_PER_MINUTE)), 0, MINUTE_CAP)
	var bosses := clampi(boss_victories, 0, BOSS_CAP)
	return kills + MINUTE_XP * minutes + BOSS_XP * bosses


static func counter_key(character_id: StringName) -> StringName:
	return StringName(COUNTER_PREFIX + String(character_id))


static func view(xp: int) -> Dictionary:
	# Plain data for menus: level, the XP inside the level band and the max.
	var total := maxi(xp, 0)
	var level := level_for_xp(total)
	var at_max := level >= MAX_LEVEL
	return {"level": level, "max_level": MAX_LEVEL, "xp": total, "level_floor": threshold(level),
		"next_threshold": total if at_max else threshold(level + 1), "at_max": at_max}
