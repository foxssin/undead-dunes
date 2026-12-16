extends RefCounted

# ---------------------------------------------------------------------------
# MetaEconomyRules: the APPROVED permanent reward rates (docs/ARCHITECTURE.md
# "Meta economy"; the Coin sources are described in
# docs/ARCHITECTURE.md "Coin rewards") and the idempotent settlement of a
# run's cumulative facts into ONE profile's economy section. Pure, preloaded,
# no autoload identifiers; GameProgress is the only production caller.
#
# COINS (GLOBAL wallet, summed over every character) - Coin rewards.
# Coins are NEVER paid automatically for kills, time or a
# boss kill. They come ONLY from three explicit, verified claims:
#   coin pickup   a PHYSICAL ground Coin the player actually collected. An
#                 eligible regular kill rolls COIN_DROP_PERCENT (5 %) once;
#                 a hit drops ONE Coin pickup worth COIN_DROP_VALUE (20), so
#                 the mean stays 1 Coin per eligible kill, but only real
#                 collection credits it (merged pickups: n x 20)
#   boss chest    BOSS_CHEST_COINS (100, the boss's Coin reward)
#                 owed by the reward chest of a verified, currency-eligible
#                 scheduled boss, paid once when that chest is opened
#   Cistern chest TRIAL_COINS (100) + TRIAL_POINTS (2) (below)
# The claim AMOUNTS are constants here; ProgressRun owns the entitlements and
# the service credits through credit_coin_claim() / credit_trial_reward().
#
# SKILL POINTS (the run's FROZEN character only), exact in 1/1800 points,
# UNCHANGED:
#     +12 units per eligible kill        (1 point per 150 kills)
#     +10 units per qualified second     (1 point per 180 seconds)
#     +3600 units per verified boss      (+2 points)
#     the 0..1799 unit remainder carries across runs per character
# Examples from an empty profile (full qualifying seconds), points only:
#   3 min, 120 kills, 0 bosses  ->  1 point (+1440 units)
#   5 min, 300 kills, 1 boss    ->  5 points (+1200 units)
#   15 min, 1200 kills, 3 bosses -> 19 points
#   30 min, 3000 kills, 6 bosses -> 42 points
#
# LEGACY COIN REMAINDER (coin_seconds): the profile keeps its 0..5 second
# remainder of the retired time Coins INERT. Nothing here reads or writes it
# any more, so an old remainder can never mint a Coin later; it is preserved
# byte-identically (no profile schema change, no wallet migration).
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
# delta is credited (as Skill Point units), so repeated checkpoints, the
# RESULT reconciliation, a late duplicate, Restart, Title and abandonment can
# never pay twice. The watermark also accumulates the run's credited Coins /
# points (the run receipt shown on the result screen).
# ---------------------------------------------------------------------------

const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")

# The inert legacy remainder's bound (profile codec), kept for the section.
const COIN_SECONDS := Economy.COIN_SECONDS
const POINT_UNITS := Economy.POINT_UNITS
const UNITS_PER_KILL := 12
const UNITS_PER_SECOND := 10
const UNITS_PER_BOSS := 3600

# COINS (see the header): the confirmed Coin Rewards balance.
const COIN_DROP_PERCENT := 5
const COIN_DROP_VALUE := 20
const BOSS_CHEST_COINS := 100
# Claim sources (ProgressRun -> GameProgress); anything else pays nothing.
const CLAIM_PICKUP := &"coin_pickup"
const CLAIM_BOSS_CHEST := &"boss_chest"

const FACT_KILLS := "economy_kills"
const FACT_SECONDS := "qualified_seconds"
const FACT_BOSSES := "economy_bosses"
# Per-run sanity bounds of reported facts (same as ProgressMetrics).
const MAX_RUN_KILLS := 1000000
const MAX_RUN_SECONDS := 604800
const MAX_RUN_BOSSES := 10000
# The largest single pickup claim: every eligible kill of a run dropped and
# merged into ONE pickup (bounded by the run's kill sanity limit).
const MAX_PICKUP_CLAIM := COIN_DROP_VALUE * MAX_RUN_KILLS

const WATERMARK_KEY := "economy"

# CISTERN CHEST CURRENCY (docs/ARCHITECTURE.md "Shared progression"): opening the
# chest a VERIFIED Cistern trial clear reserved pays FIXED amounts once per
# genuine encounter per run: COINS to the global wallet and POINTS whole
# Skill Points to the run's FROZEN character. The amounts are constants here
# and never read from a reward dictionary. It is a separate, dedicated claim
# (credit_trial_reward): it never touches the kill / time / boss watermarks,
# the kill / time / boss rates or the fractional point units, and lifetime telemetry
# saturation never blocks it (only the spendable ceilings do, and then the
# whole claim is refused unchanged: all-before or all-after). The generic
# Coin claim path never pays it a second time.
# The Necropolis Catacombs trial (a verified 60 s survival and return) pays
# the same fixed amounts through the same dedicated claim.
const TRIAL_CISTERN := &"cistern_trial"
const TRIAL_CATACOMBS := &"catacombs_trial"
const TRIAL_COINS := {TRIAL_CISTERN: 100, TRIAL_CATACOMBS: 100}
const TRIAL_POINTS := {TRIAL_CISTERN: 2, TRIAL_CATACOMBS: 2}


static func credit(economy: Economy, character_id: StringName, kills: int, seconds: int, bosses: int) -> Dictionary:
	# Credits the given NEW contributions once. Returns {"coins", "points"}
	# actually added. Coin rewards: kills, seconds and
	# bosses credit Skill Point units only; "coins" is always 0 and the inert
	# coin_seconds remainder is never touched.
	var result := {"coins": 0, "points": 0}
	if economy == null:
		return result
	var k := clampi(kills, 0, MAX_RUN_KILLS)
	var s := clampi(seconds, 0, MAX_RUN_SECONDS)
	var b := clampi(bosses, 0, MAX_RUN_BOSSES)
	if character_id != &"":
		result.points = economy.credit_units(character_id, k * UNITS_PER_KILL + s * UNITS_PER_SECOND + b * UNITS_PER_BOSS)
	return result


static func preview(kills: int, seconds: int, bosses: int, coin_remainder: int = 0, unit_remainder: int = 0) -> Dictionary:
	# Pure arithmetic of one run on top of the given remainders (examples,
	# tests). Returns {"coins", "points", "coin_seconds", "units"}: "coins" is
	# always 0 (no automatic Coins) and "coin_seconds" is the given remainder,
	# returned unchanged (inert, see LEGACY COIN REMAINDER).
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
	var before_units := economy.units(character_id)
	var earned := credit(economy, character_id, delta_kills, delta_seconds, delta_bosses)
	mark["kills"] = kills
	mark["seconds"] = seconds
	mark["bosses"] = bosses
	mark["points"] = int(mark.get("points", 0)) + int(earned.points)
	watermark[WATERMARK_KEY] = mark
	return int(earned.points) > 0 or economy.units(character_id) != before_units


# ------------------------------------------------------------ coin claims --

static func is_valid_coin_claim(source: StringName, coins: int) -> bool:
	# Only the two known claim sources with their FIXED amounts: a pickup is a
	# positive whole number of COIN_DROP_VALUE (merged pickups), a boss chest
	# exactly BOSS_CHEST_COINS. Everything else (unknown source, 0, negative,
	# odd amounts, absurd sizes) is refused.
	if source == CLAIM_PICKUP:
		return coins >= COIN_DROP_VALUE and coins <= MAX_PICKUP_CLAIM and coins % COIN_DROP_VALUE == 0
	if source == CLAIM_BOSS_CHEST:
		return coins == BOSS_CHEST_COINS
	return false


static func can_credit_coins(economy: Economy, coins: int) -> bool:
	# The whole amount fits the spendable wallet ceiling (lifetime telemetry
	# saturation never blocks income, see ProfileEconomy.credit_coins).
	return economy != null and coins > 0 and economy.coins <= Economy.MAX_VALUE - coins


static func credit_coin_claim(economy: Economy, source: StringName, coins: int, watermark: Dictionary) -> Dictionary:
	# One VERIFIED Coin claim (ProgressRun already consumed its entitlement).
	# Validate-then-apply: the WHOLE amount or nothing (a wallet at its
	# ceiling refuses the claim unchanged; it is never truncated). Returns
	# {"ok", "coins", "source"} with the amount ACTUALLY credited. The run
	# receipt (watermark) records it under "coins" and its source share
	# ("pickup_coins" / "boss_coins"), never inside the kill / time / boss
	# watermarks.
	var result := {"ok": false, "coins": 0, "source": source}
	if not is_valid_coin_claim(source, coins) or not can_credit_coins(economy, coins):
		return result
	var added := economy.credit_coins(coins)
	if added != coins:
		# Unreachable after can_credit_coins (defence in depth): never report
		# more than was credited.
		push_warning("MetaEconomyRules: a Coin claim was only partly credited.")
	var mark: Dictionary = watermark.get(WATERMARK_KEY, {})
	mark["coins"] = int(mark.get("coins", 0)) + added
	var share_key := "pickup_coins" if source == CLAIM_PICKUP else "boss_coins"
	mark[share_key] = int(mark.get(share_key, 0)) + added
	watermark[WATERMARK_KEY] = mark
	result.ok = added > 0
	result.coins = added
	return result


# ---------------------------------------------------------- Cistern chest --

static func can_credit_trial(economy: Economy, character_id: StringName, trial: StringName) -> bool:
	# Pure: both fixed amounts fit the spendable ceilings (and the character map).
	if economy == null or character_id == &"" or not TRIAL_COINS.has(trial) \
			or not Economy.is_valid_key(String(character_id)):
		return false
	var coins := int(TRIAL_COINS[trial])
	var points := int(TRIAL_POINTS[trial])
	if economy.coins > Economy.MAX_VALUE - coins:
		return false
	if not economy.characters.has(String(character_id)) and economy.characters.size() >= Economy.MAX_CHARACTERS:
		return false
	return economy.points(character_id) <= Economy.MAX_VALUE - points


static func credit_trial_reward(economy: Economy, character_id: StringName, trial: StringName,
		watermark: Dictionary) -> Dictionary:
	# See CISTERN CHEST CURRENCY. Validate-then-apply; {"ok", "coins",
	# "points"} with the amounts ACTUALLY credited (0 / 0 when refused). The
	# run receipt (watermark) records them beside, never inside, the
	# kill / time / boss watermarks.
	var result := {"ok": false, "coins": 0, "points": 0}
	if not can_credit_trial(economy, character_id, trial):
		return result
	var units_before := economy.units(character_id)
	var coins := economy.credit_coins(int(TRIAL_COINS[trial]))
	# Whole points through the unit path: units_before + n x POINT_UNITS keeps
	# the fractional remainder exactly as it was.
	var points := economy.credit_units(character_id, int(TRIAL_POINTS[trial]) * POINT_UNITS)
	if economy.units(character_id) != units_before:
		push_warning("MetaEconomyRules: the trial credit changed a fractional remainder.")
	var mark: Dictionary = watermark.get(WATERMARK_KEY, {})
	mark["coins"] = int(mark.get("coins", 0)) + coins
	mark["points"] = int(mark.get("points", 0)) + points
	mark["trial_coins"] = int(mark.get("trial_coins", 0)) + coins
	mark["trial_points"] = int(mark.get("trial_points", 0)) + points
	watermark[WATERMARK_KEY] = mark
	result.ok = true
	result.coins = coins
	result.points = points
	return result


static func receipt(watermark: Dictionary) -> Dictionary:
	# The run's settled facts and credited amounts (plain data). "coins" is
	# every Coin credited for the run (collected pickups, boss chests, the
	# Cistern chest); "pickup_coins" / "boss_coins" / "trial_coins" name the
	# shares; "points" includes the Cistern chest's "trial_points".
	var mark: Dictionary = watermark.get(WATERMARK_KEY, {})
	return {"kills": int(mark.get("kills", 0)), "seconds": int(mark.get("seconds", 0)),
		"bosses": int(mark.get("bosses", 0)), "coins": int(mark.get("coins", 0)), "points": int(mark.get("points", 0)),
		"trial_coins": int(mark.get("trial_coins", 0)), "trial_points": int(mark.get("trial_points", 0)),
		"pickup_coins": int(mark.get("pickup_coins", 0)), "boss_coins": int(mark.get("boss_coins", 0))}


static func _bounded(value: Variant, maximum: int) -> int:
	if value is int:
		return clampi(int(value), 0, maximum)
	if value is float and is_finite(float(value)):
		return int(clampf(float(value), 0.0, float(maximum)))
	return 0
