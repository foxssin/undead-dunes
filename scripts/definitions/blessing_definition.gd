class_name BlessingDefinition
extends Resource

# ---------------------------------------------------------------------------
# BlessingDefinition: one TEMPORARY desert blessing (an oasis reward or an
# identity-encounter reward).
#
# WHAT IT IS
# A blessing is granted for a short time of ACTIVE play (or, for a ward, a
# number of protected hits). It is deliberately separate from
# CharacterDefinition, WeaponDefinition and UpgradeState: a blessing never
# changes a rank, a base value or a shared resource. The per-run
# BlessingState (scripts/run/blessing_state.gd) holds the ONE active blessing
# (time or charges) and derives plain multipliers from it; the
# OasisController pushes them to their consumers (see player.gd BLESSINGS).
#
# KINDS (plain ints stored as `kind` in the .tres files; APPENDED only)
#   MOVE_SPEED      walk speed x (1 + bonus). WALKING only, never the Sand
#                   Step dash distance/speed or its protection window.
#   ATTACK_RATE     attack rate x (1 + bonus): the FINAL weapon interval
#                   (after upgrades, mutations and caps) / (1 + bonus), never
#                   below the weapon's existing interval floor.
#   WEAPON_DAMAGE   weapon hit damage x (1 + bonus), applied ONCE to the
#                   rebuilt weapon stats (UpgradeState), so every weapon of
#                   every character and every damage-derived value (pellet
#                   share, bleed, Heavy Impact reference, hot salvo, pierce
#                   and ricochet keep) follows it exactly once. Hazards and
#                   enemy damage are never touched.
#   INFECTION_SLOW  the infected countdown runs at (1 - bonus) speed (0.40 ->
#                   x0.60). Only that countdown: immunity, the run clock and
#                   every other timer tick normally; no time is refilled.
#   WARD            charge-based (no timer): each of the next `charges`
#                   accepted damaging hits grants max(immunity, the ward's
#                   `immunity_seconds`) instead of the normal post-hit
#                   immunity. `bonus` and `duration_seconds` are unused.
#   SHARD_XP        +bonus XP on Mutation Shards COLLECTED while it is active
#                   (exact fractional carry, see MutationShardModel BONUS XP).
#   HIT_IMMUNITY    time-based: `immunity_seconds` are ADDED ONCE to the
#                   accepted-hit immunity that RunState composes centrally
#                   (base + mutation offsets + this), only for hits that were
#                   really accepted. Infection, Cure use and follow-up hit
#                   penalties are unchanged; rejected (immune) hits refresh
#                   nothing; heals, dashes and arrival protection are not
#                   hits. `bonus` is unused. (Kept Lantern.)
# All three characters benefit from every kind (they walk, attack, get hit
# and collect shards through the same code).
#
# OWNERSHIP
# Shipped definitions live in data/blessings/*.tres and are listed by
# OasisRewardRules.blessings (or an identity encounter). They are read-only;
# sanitized() returns a clamped COPY that the run works with, so a mistyped
# file can never create an unbounded speed, damage or protection.
# ---------------------------------------------------------------------------

const KIND_MOVE_SPEED := 0
const KIND_ATTACK_RATE := 1
const KIND_WEAPON_DAMAGE := 2
const KIND_INFECTION_SLOW := 3
const KIND_WARD := 4
const KIND_SHARD_XP := 5
const KIND_HIT_IMMUNITY := 6
const KIND_COUNT := 7

# Stable ID (snapshots, tests, "same blessing refreshes" rule).
@export var id: StringName = &""
@export var display_name: String = ""
# Message key of the upper-case card title ("oasis.flowing_sands_caps").
# Letter case belongs to the translator, so code never calls to_upper() on
# a translated name. Empty falls back to display_name.
@export var title_name: String = ""
@export_enum("Move speed", "Attack rate", "Weapon damage", "Infection countdown slow", "Ward", "Shard XP",
	"Hit immunity")
var kind: int = KIND_MOVE_SPEED
# Fractional strength: 0.10 = +10% (INFECTION_SLOW: 0.40 = countdown x0.60).
@export_range(0.0, 0.5, 0.01) var bonus: float = 0.1
# Seconds of ACTIVE play (frozen by pause and every modal). Unused by WARD.
@export_range(1.0, 120.0, 0.5) var duration_seconds: float = 30.0
# WARD only: protected accepted hits (no time limit).
@export_range(0, 9) var charges: int = 0
# WARD: immunity of each protected hit, as max(existing, this).
# HIT_IMMUNITY: seconds ADDED once to every accepted hit's immunity.
@export_range(0.0, 6.0, 0.5) var immunity_seconds: float = 0.0
# Optional flavour line shown under the numbers on the reward card.
@export var flavor: String = ""
# Optional reward-card artwork (presentation only; see ChoiceArtwork). Empty
# keeps the card's framed artwork area EMPTY. Never read by gameplay.
@export var artwork: Texture2D

# Absolute limits, independent of data.
const HARD_MAX_BONUS := 0.5
const HARD_MIN_DURATION := 1.0
const HARD_MAX_DURATION := 120.0
const HARD_MAX_CHARGES := 9
const DEFAULT_WARD_CHARGES := 3
const HARD_MIN_WARD_IMMUNITY := 0.5
const HARD_MAX_WARD_IMMUNITY := 6.0
const DEFAULT_WARD_IMMUNITY := 4.0
# HIT_IMMUNITY bounds (see KINDS): a small addition, never a long invulnerability.
const HARD_MIN_IMMUNITY_ADD := 0.1
const HARD_MAX_IMMUNITY_ADD := 2.0
const DEFAULT_IMMUNITY_ADD := 1.0


func sanitized() -> BlessingDefinition:
	var copy := BlessingDefinition.new()
	copy.kind = clampi(kind, 0, KIND_COUNT - 1)
	copy.id = id if id != &"" else StringName("blessing_%d" % copy.kind)
	# A missing name shows a neutral generic key, never text derived from the id.
	copy.display_name = display_name if display_name != "" else "oasis.blessing"
	copy.title_name = title_name if title_name != "" else copy.display_name
	copy.bonus = clampf(bonus, 0.0, HARD_MAX_BONUS) if is_finite(bonus) else 0.1
	copy.duration_seconds = clampf(duration_seconds, HARD_MIN_DURATION, HARD_MAX_DURATION) \
		if is_finite(duration_seconds) else 30.0
	if copy.kind == KIND_WARD:
		copy.charges = clampi(charges, 1, HARD_MAX_CHARGES) if charges > 0 else DEFAULT_WARD_CHARGES
		copy.immunity_seconds = clampf(immunity_seconds, HARD_MIN_WARD_IMMUNITY, HARD_MAX_WARD_IMMUNITY) \
			if is_finite(immunity_seconds) and immunity_seconds > 0.0 else DEFAULT_WARD_IMMUNITY
	elif copy.kind == KIND_HIT_IMMUNITY:
		copy.charges = 0
		copy.immunity_seconds = clampf(immunity_seconds, HARD_MIN_IMMUNITY_ADD, HARD_MAX_IMMUNITY_ADD) \
			if is_finite(immunity_seconds) and immunity_seconds > 0.0 else DEFAULT_IMMUNITY_ADD
	else:
		copy.charges = 0
		copy.immunity_seconds = 0.0
	copy.flavor = flavor
	copy.artwork = artwork
	return copy


func is_charge_based() -> bool:
	return kind == KIND_WARD


func has_effect() -> bool:
	# A blessing that would change nothing is never drawn (see
	# OasisRewardModel availability). Call it on a sanitized copy: a
	# sanitized ward always has charges and a positive immunity.
	if kind == KIND_WARD:
		return charges > 0 and is_finite(immunity_seconds) and immunity_seconds > 0.0
	if kind == KIND_HIT_IMMUNITY:
		return is_finite(immunity_seconds) and immunity_seconds > 0.0
	return is_finite(bonus) and bonus > 0.0


func get_multiplier() -> float:
	# The factor this blessing applies to its stat (1.10 for +10%).
	return 1.0 + clampf(bonus, 0.0, HARD_MAX_BONUS)


func get_countdown_scale() -> float:
	# INFECTION_SLOW: the speed of the infected countdown (0.60 for 0.40).
	return 1.0 - clampf(bonus, 0.0, HARD_MAX_BONUS)


func get_percent() -> int:
	return roundi(clampf(bonus, 0.0, HARD_MAX_BONUS) * 100.0)


func describe_effect() -> String:
	# Rendered in the current language. Stored offers use describe_effect_msg().
	return LocText.render(describe_effect_msg())


func describe_effect_msg() -> Dictionary:
	# One complete sentence per kind (no "+%d%% %s" glue), so a translator
	# can reorder the number, the stat and the duration.
	var percent := get_percent()
	var seconds := roundi(duration_seconds)
	match kind:
		KIND_ATTACK_RATE:
			return LocText.msg("oasis.plus_percent_percent_attack_rate", {"percent": percent, "seconds": seconds})
		KIND_WEAPON_DAMAGE:
			return LocText.msg("oasis.plus_percent_percent_weapon_hit", {"percent": percent, "seconds": seconds})
		KIND_INFECTION_SLOW:
			return LocText.msg("oasis.infection_countdown_runs_at_percent",
				{"percent": roundi(get_countdown_scale() * 100.0), "seconds": seconds})
		KIND_WARD:
			return LocText.msg("oasis.your_next_charges_accepted_hits",
				{"charges": charges, "seconds": _seconds_text(immunity_seconds)})
		KIND_SHARD_XP:
			return LocText.msg("oasis.plus_percent_percent_xp_from",
				{"percent": percent, "seconds": seconds})
		KIND_HIT_IMMUNITY:
			return LocText.msg("caravan.plus_immunity_s_hit_immunity",
				{"immunity": LocText.number(immunity_seconds, 0, 1), "seconds": seconds})
	return LocText.msg("oasis.plus_percent_percent_walk_speed", {"percent": percent, "seconds": seconds})


func describe_short() -> String:
	# The effect without its duration (HUD line), current language.
	var percent := get_percent()
	match kind:
		KIND_ATTACK_RATE:
			return LocText.tr_format("oasis.plus_percent_percent_attack_rate_2", {"percent": percent})
		KIND_WEAPON_DAMAGE:
			return LocText.tr_format("oasis.plus_percent_percent_weapon_hit_damage", {"percent": percent})
		KIND_INFECTION_SLOW:
			return LocText.tr_format("oasis.infection_countdown_at_percent_percent",
				{"percent": roundi(get_countdown_scale() * 100.0)})
		KIND_WARD:
			return LocText.tr_format("oasis.seconds_s_hit_immunity_per", {"seconds": _seconds_text(immunity_seconds)})
		KIND_SHARD_XP:
			return LocText.tr_format("oasis.plus_percent_percent_shard_xp", {"percent": percent})
		KIND_HIT_IMMUNITY:
			return LocText.tr_format("caravan.plus_seconds_s_hit_immunity",
				{"seconds": LocText.number(immunity_seconds, 0, 1)})
	return LocText.tr_format("oasis.plus_percent_percent_walk_speed_2", {"percent": percent})


static func _seconds_text(value: float) -> String:
	return "%d" % roundi(value) if is_equal_approx(value, roundf(value)) else "%.1f" % value
