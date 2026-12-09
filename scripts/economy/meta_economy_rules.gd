extends RefCounted

# ---------------------------------------------------------------------------
# MetaEconomyRules: the APPROVED permanent reward rates (Economy & Mastery
# Migration package, docs/META_ECONOMY.md) and the idempotent settlement of a
# run's cumulative facts into ONE profile's economy section. Pure, preloaded,
# no autoload identifiers; GameProgress is the only production caller.
#
# RATES (no per-run cap, no diminishing Endless reward)
#   Coins (GLOBAL wallet, summed over every character)
#     1 per eligible regular enemy kill
#     10 per qualified combat minute = 1 per COIN_SECONDS (6) qualified
#        seconds; the 0..5 second remainder carries across runs
#     100 per verified regular scheduled boss victory (the boss kill itself
#        earns no kill Coin: the bonus replaces it)
#   Skill Points (the run's FROZEN character only), exact in 1/1800 points:
#     +12 units per eligible kill        (1 point per 150 kills)
#     +10 units per qualified second     (1 point per 180 seconds)
#     +3600 units per verified boss      (+2 points)
#     the 0..1799 unit remainder carries across runs per character
# Examples from an empty profile (full qualifying seconds):
#   3 min, 120 kills, 0 bosses  ->  150 Coins,  1 point (+1440 units)
#   5 min, 300 kills, 1 boss    ->  450 Coins,  5 points (+1200 units)
#   15 min, 1200 kills, 3 bosses -> 1650 Coins, 19 points
#   30 min, 3000 kills, 6 bosses -> 3900 Coins, 42 points
#
# ELIGIBILITY is decided upstream and only COUNTED here: the Arena flags a
# kill as eligible (spawn provenance "regular", a player damage family, not a
# boss), UltimateCombatActivity decides qualified seconds, ProgressRun accepts
# a scheduled boss only for an accepted kill token of the same run and counts
# it as an ECONOMY boss only when the Arena flags that death eligible (same
# positive rule: regular provenance, a player damage family, not excluded).
# An unattributed / debug / excluded boss death is a verified boss victory
# for statistics and the first Ultimate, but "economy_bosses" ignores it.
#
# SETTLEMENT (apply_runtime): a run publishes CUMULATIVE facts
# ("economy_kills", "qualified_seconds", "economy_bosses"). The service's
# per-run watermark remembers what was already settled; only the positive
# delta is credited, so repeated checkpoints, the RESULT reconciliation, a
# late duplicate, Restart, Title and abandonment can never pay twice. The
# watermark also accumulates the run's credited Coins / points (the run
# receipt shown on the result screen).
# ---------------------------------------------------------------------------

const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")

const COINS_PER_KILL := 1
const COINS_PER_MINUTE := 10
const COIN_SECONDS := Economy.COIN_SECONDS
const COINS_PER_BOSS := 100
const POINT_UNITS := Economy.POINT_UNITS
const UNITS_PER_KILL := 12
const UNITS_PER_SECOND := 10
const UNITS_PER_BOSS := 3600

const FACT_KILLS := "economy_kills"
const FACT_SECONDS := "qualified_seconds"
const FACT_BOSSES := "economy_bosses"
# Per-run sanity bounds of reported facts (same as ProgressMetrics).
const MAX_RUN_KILLS := 1000000
const MAX_RUN_SECONDS := 604800
const MAX_RUN_BOSSES := 10000

const WATERMARK_KEY := "economy"


static func credit(economy: Economy, character_id: StringName, kills: int, seconds: int, bosses: int) -> Dictionary:
	# Credits the given NEW contributions once. Returns {"coins", "points"}
	# actually added (whole amounts; remainders stay in the section).
	var result := {"coins": 0, "points": 0}
	if economy == null:
		return result
	var k := clampi(kills, 0, MAX_RUN_KILLS)
	var s := clampi(seconds, 0, MAX_RUN_SECONDS)
	var b := clampi(bosses, 0, MAX_RUN_BOSSES)
	var coins := economy.credit_coins(k * COINS_PER_KILL + b * COINS_PER_BOSS)
	coins += economy.credit_coin_seconds(s)
	result.coins = coins
	if character_id != &"":
		result.points = economy.credit_units(character_id, k * UNITS_PER_KILL + s * UNITS_PER_SECOND + b * UNITS_PER_BOSS)
	return result


static func preview(kills: int, seconds: int, bosses: int, coin_remainder: int = 0, unit_remainder: int = 0) -> Dictionary:
	# Pure arithmetic of one run on top of the given remainders (examples,
	# tests). Returns {"coins", "points", "coin_seconds", "units"}.
	var economy := Economy.new()
	economy.coin_seconds = clampi(coin_remainder, 0, COIN_SECONDS - 1)
	if unit_remainder > 0:
		economy.characters["preview"] = {"points": 0, "points_earned": 0, "units": clampi(unit_remainder, 0, POINT_UNITS - 1)}
	var earned := credit(economy, &"preview", kills, seconds, bosses)
	return {"coins": int(earned.coins), "points": int(earned.points), "coin_seconds": economy.coin_seconds,
		"units": economy.units(&"preview")}


static func apply_runtime(economy: Economy, character_id: StringName, facts: Dictionary, watermark: Dictionary) -> bool:
	# See SETTLEMENT. `character_id` is the run's FROZEN character (never read
	# from the payload). Returns true when the section changed.
	if economy == null or character_id == &"":
		return false
	if not (facts.has(FACT_KILLS) or facts.has(FACT_SECONDS) or facts.has(FACT_BOSSES)):
		# Older fact sources without economy facts change nothing here.
		return false
	var mark: Dictionary = watermark.get(WATERMARK_KEY, {})
	var kills := maxi(int(mark.get("kills", 0)), _bounded(facts.get(FACT_KILLS, 0), MAX_RUN_KILLS))
	var seconds := maxi(int(mark.get("seconds", 0)), _bounded(facts.get(FACT_SECONDS, 0), MAX_RUN_SECONDS))
	var bosses := maxi(int(mark.get("bosses", 0)), _bounded(facts.get(FACT_BOSSES, 0), MAX_RUN_BOSSES))
	var delta_kills := kills - int(mark.get("kills", 0))
	var delta_seconds := seconds - int(mark.get("seconds", 0))
	var delta_bosses := bosses - int(mark.get("bosses", 0))
	if delta_kills <= 0 and delta_seconds <= 0 and delta_bosses <= 0:
		return false
	var before_seconds := economy.coin_seconds
	var before_units := economy.units(character_id)
	var earned := credit(economy, character_id, delta_kills, delta_seconds, delta_bosses)
	mark["kills"] = kills
	mark["seconds"] = seconds
	mark["bosses"] = bosses
	mark["coins"] = int(mark.get("coins", 0)) + int(earned.coins)
	mark["points"] = int(mark.get("points", 0)) + int(earned.points)
	watermark[WATERMARK_KEY] = mark
	return int(earned.coins) > 0 or int(earned.points) > 0 or economy.coin_seconds != before_seconds \
		or economy.units(character_id) != before_units


static func receipt(watermark: Dictionary) -> Dictionary:
	# The run's settled facts and credited amounts (plain data).
	var mark: Dictionary = watermark.get(WATERMARK_KEY, {})
	return {"kills": int(mark.get("kills", 0)), "seconds": int(mark.get("seconds", 0)),
		"bosses": int(mark.get("bosses", 0)), "coins": int(mark.get("coins", 0)), "points": int(mark.get("points", 0))}


static func _bounded(value: Variant, maximum: int) -> int:
	if value is int:
		return clampi(int(value), 0, maximum)
	if value is float and is_finite(float(value)):
		return int(clampf(float(value), 0.0, float(maximum)))
	return 0
