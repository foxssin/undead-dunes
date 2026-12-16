extends RefCounted

# ---------------------------------------------------------------------------
# LuckRoll: THE random drop roll of the Coin and Medkit channels with the
# run's character Luck (docs/ARCHITECTURE.md "Character base stats").
# Pure and preloaded (no class_name, no autoload), so the drop controllers
# stay loadable standalone in core tests.
#
# LUCK is a RELATIVE bonus: chance = min(1, base_percent / 100 x (1 + luck)).
#   Coins   5 % base    -> Gunslinger luck 0.10: 5.5 %
#   Medkits 0.5 % base  -> luck 0.40 (0.10 base + Fortune III 0.30, the
#                          current character maximum): 0.7 %
# Luck never changes values (20 Coins, 25 HP), eligibility, caps, chests,
# Cures, Resonance, Mutation Shards, points, guaranteed rewards or SP.
#
# RNG CONSUMPTION (exactly ONE draw per admitted roll on the channel's own
# stream, never a second draw, never another channel's stream):
#   luck == 0 (or invalid)  the LEGACY draw, bit-exact with every earlier
#                           seed: generator.randi_range(1, 100) <= percent
#   luck  > 0               ONE generator.randf() < chance. A 1-in-100 integer
#                           roll cannot represent a fractional chance such as
#                           5.5 %, so the positive-luck path uses the stream's
#                           uniform float instead; it still consumes the
#                           channel's one roll per admitted kill.
# FRACTIONAL BASE RATES (roll_fraction, the Medkit channel): a float base
#   percent. A WHOLE number (0, 2, 100 ...) with luck 0 takes the legacy
#   integer draw above, bit-exact (test overrides keep their old streams); a
#   fractional base such as 0.5 % is never truncated: it takes the SAME one
#   generator.randf() < chance draw, with or without luck. The Coin channel
#   keeps calling roll() with its integer percent, unchanged.
# The callers keep every gate BEFORE the roll (eligibility, once-only kill
# token admission, closed/result, reentry): a refused kill draws nothing.
# ---------------------------------------------------------------------------

const MAX_LUCK := 4.0


static func sanitized_luck(luck: float) -> float:
	# Finite, 0..MAX_LUCK; anything invalid is neutral (0).
	if not is_finite(luck) or luck <= 0.0:
		return 0.0
	return minf(luck, MAX_LUCK)


static func chance(base_percent: float, luck: float) -> float:
	# The effective drop probability (0..1) for a base percent in 0..100.
	if not is_finite(base_percent) or base_percent <= 0.0:
		return 0.0
	return minf(1.0, clampf(base_percent, 0.0, 100.0) / 100.0 * (1.0 + sanitized_luck(luck)))


static func roll(generator: RandomNumberGenerator, base_percent: int, luck: float) -> bool:
	# THE roll (see RNG CONSUMPTION). Exactly one draw from `generator`.
	var bonus := sanitized_luck(luck)
	if bonus <= 0.0:
		return generator.randi_range(1, 100) <= base_percent
	return generator.randf() < chance(float(base_percent), bonus)


static func is_whole_percent(base_percent: float) -> bool:
	# A finite whole number in 0..100 (the legacy integer draw can express it).
	return is_finite(base_percent) and base_percent >= 0.0 and base_percent <= 100.0 \
		and base_percent == floorf(base_percent)


static func roll_fraction(generator: RandomNumberGenerator, base_percent: float, luck: float) -> bool:
	# THE roll for a float base percent (see FRACTIONAL BASE RATES). Exactly
	# one draw from `generator`; a whole percent delegates to roll().
	if is_whole_percent(base_percent):
		return roll(generator, int(base_percent), luck)
	return generator.randf() < chance(base_percent, luck)
