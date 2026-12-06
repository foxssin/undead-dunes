class_name MutationDefinition
extends Resource

# One permanent trade-off of the MUTATION POOL (V2). These resources are
# shared READ-ONLY: owning one stores its stable ID in MutationState, never
# edits the resource.
#
# ADDITIVE DELTAS (approved pool rules)
# Every percentage is a DELTA of a field whose neutral value is 1.0. Deltas of
# the SAME field from several owned mutations ADD (MutationState.combine()):
#     factor = 1 + sum(deltas)          never sequential multiplication
# e.g. Mutated Legs +0.25 and Crystal Veins -0.10 -> walking x1.15. Oasis
# blessings stay a separate multiplier applied afterwards by their owners.
# Seconds are additive offsets of the existing base values (hit loss, hit
# immunity) and metres an additive offset of the normal Shard radius.
#
# CONDITIONAL FIELDS
#   near_damage_delta / far_damage_delta with near_radius (Predatory Hunger):
#       per TARGET, horizontal distance from the attack origin <= near_radius
#       is near, otherwise far (resolved per hit by AttackPayload.hit_damage).
#   infected_* / healthy_* (Plague Core): read from the run's CURRENT
#       infection state when stats are rebuilt; attacks snapshot them.
# Weapon factors are applied after rank calculations and caps, before attacks
# copy their payload. Walking changes independently of Sand Step.
@export var id: StringName = &""
@export var display_name: String = ""
@export_multiline var description: String = ""
# Unconditional weapon damage / attack RATE / walking deltas.
@export var damage_delta: float = 0.0
@export var attack_rate_delta: float = 0.0
@export var move_delta: float = 0.0
# New infection timers: base x (1 + sum). Running timers are never rewritten.
@export var infection_duration_delta: float = 0.0
# Seconds added to the base follow-up hit loss (5 s) while infected.
@export var hit_penalty_add: float = 0.0
# Seconds added to the accepted-hit immunity (RunState.register_hit).
@export var hit_immunity_add: float = 0.0
# Metres added to the NORMAL Shard pickup radius (never to Resonance's 7 m).
@export var shard_radius_add: float = 0.0
# Whole percent added to collected Shard XP (central shard bonus pipeline).
@export var shard_xp_percent: int = 0
# Predatory Hunger (see CONDITIONAL FIELDS); near_radius 0 = no distance rule.
@export var near_damage_delta: float = 0.0
@export var far_damage_delta: float = 0.0
@export var near_radius: float = 0.0
# Plague Core (see CONDITIONAL FIELDS).
@export var infected_damage_delta: float = 0.0
@export var infected_move_delta: float = 0.0
@export var healthy_attack_rate_delta: float = 0.0
# Optional choice-card artwork (presentation only; see ChoiceArtwork). Empty
# keeps the card's framed artwork area EMPTY. Never read by gameplay.
@export var artwork: Texture2D

# Bounds of one definition's numbers (malformed data never reaches physics).
const MAX_DELTA := 2.0
const MAX_SECONDS := 10.0
const MAX_RADIUS := 6.0
const MAX_XP_PERCENT := 100


func delta(field: StringName) -> float:
	# A sanitized delta / offset by field name. Non-finite data is neutral.
	var raw: Variant = get(field)
	if not (raw is float or raw is int):
		return 0.0
	var value := float(raw)
	if not is_finite(value):
		return 0.0
	match field:
		&"hit_penalty_add", &"hit_immunity_add":
			return clampf(value, -MAX_SECONDS, MAX_SECONDS)
		&"shard_radius_add", &"near_radius":
			return clampf(value, 0.0, MAX_RADIUS)
		&"shard_xp_percent":
			return float(clampi(int(value), 0, MAX_XP_PERCENT))
	return clampf(value, -MAX_DELTA, MAX_DELTA)


func has_condition() -> bool:
	# Plague Core style: an effect that depends on the infection state.
	return not is_zero_approx(delta(&"infected_damage_delta")) or not is_zero_approx(delta(&"infected_move_delta")) \
		or not is_zero_approx(delta(&"healthy_attack_rate_delta"))


func has_distance_rule() -> bool:
	return delta(&"near_radius") > 0.0 and (not is_zero_approx(delta(&"near_damage_delta"))
		or not is_zero_approx(delta(&"far_damage_delta")))


func benefit_kinds() -> PackedStringArray:
	# Which REAL benefits this definition has (used by the usefulness rule:
	# a card whose only benefit is attack RATE must improve the real interval).
	var kinds := PackedStringArray()
	if delta(&"damage_delta") > 0.0 or delta(&"near_damage_delta") > 0.0 or delta(&"infected_damage_delta") > 0.0:
		kinds.append("damage")
	if delta(&"attack_rate_delta") > 0.0:
		kinds.append("rate")
	if delta(&"move_delta") > 0.0 or delta(&"infected_move_delta") > 0.0:
		kinds.append("move")
	if delta(&"infection_duration_delta") > 0.0:
		kinds.append("duration")
	if delta(&"hit_penalty_add") < 0.0:
		kinds.append("hit_penalty")
	if delta(&"hit_immunity_add") > 0.0:
		kinds.append("immunity")
	if delta(&"shard_radius_add") > 0.0:
		kinds.append("shard_radius")
	if delta(&"shard_xp_percent") > 0.0:
		kinds.append("shard_xp")
	return kinds
