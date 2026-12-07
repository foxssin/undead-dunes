extends RefCounted

# ---------------------------------------------------------------------------
# MasteryRules: the MINIMAL character mastery foundation (Umsetzung-v1).
# Pure, preloaded, no autoload identifiers. No skins, no stat bonuses: the
# only consumer today is the second Ultimate unlock at level 5.
#
# CURVE (Mastery Pacing package, prototype values): exactly MAX_LEVEL = 15
# levels from the explicit TOTAL-XP table THRESHOLDS (index 0 = level 1):
#   L1 0, L2 100, L3 700, L4 1700, L5 3000, L6 4800, L7 7300, L8 10500,
#   L9 14400, L10 19000, L11 24400, L12 30600, L13 37600, L14 45500, L15 54300
# Per-level steps (100, 600, 1000, 1300, 1800, 2500, 3200, 3900, 4600, 5400,
# 6200, 7000, 7900, 8800) never shrink. With MAX_RUN_XP = 1000, level 5 (the
# second Ultimate) needs at least 3 capped runs (about 3-5 substantial runs);
# level 15 needs at least 55 capped runs.
# The former curve round(100 * (L - 1)^1.65) (L5 at 985 XP) is retired. The
# stored XP counter is unchanged; only the DERIVED level follows this table.
# Ultimate grants already recorded in the profile are never revoked (see
# UltimateRules); XP without a recorded grant is judged by this table only.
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
# TOTAL XP per level (index = level - 1). Exactly MAX_LEVEL entries.
const THRESHOLDS: Array[int] = [0, 100, 700, 1700, 3000, 4800, 7300, 10500, 14400, 19000, 24400, 30600,
	37600, 45500, 54300]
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
	return THRESHOLDS[clamped - 1]


static func level_for_xp(xp: int) -> int:
	# Negative (never stored) and huge (up to ProfileData.MAX_VALUE) totals are
	# safe: the scan only compares against the bounded table.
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
