extends RefCounted

# ---------------------------------------------------------------------------
# DeathVisualHint: the FROZEN, value-only PRESENTATION metadata of ONE player
# weapon hit (Step 11, docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"). Preloaded (never a global class); no nodes, no autoloads, no
# damage formula, no reward fact.
#
# WHY IT EXISTS
# The weapon death presentation must be chosen from the ACCEPTED LETHAL HIT
# itself, never from the player's current weapon or character. A player bullet
# already freezes an honest HitProvenance (stable weapon_key / attack_key,
# attack and flight ids), but neither it nor a scythe swing records the
# DIRECTION of the hit, and the scythe still reaches Enemy through the legacy
# take_attributed_hit(MELEE) bridge whose provenance is (correctly) UNKNOWN.
# This narrow adapter carries exactly the missing presentation facts through
# the SAME accepted-hit transaction (Enemy stages it per take_hit depth next to
# the kind / provenance) without changing any proc, reward, eligibility or
# legacy identity rule:
#   - it NEVER names an instigator, a team or a reward identity, so it can not
#     create player credit, a proc or a Coin;
#   - it is only KEPT by Enemy when its damage_kind equals the accepted
#     transaction's kind (matches()), so a stale or foreign hint can never
#     decorate an unrelated hit (an Ultimate share, a bleed tick ...);
#   - every ACCEPTED hit replaces it (a hit without a hint resets it to null);
#     a refused / immune / zero hit never touches it.
#
# PRODUCERS (the only two)
#   for_projectile   bullet.gd _strike, from the bullet's OWN frozen flight
#                    provenance (weapon / attack keys, attack and flight ids)
#                    and its CURRENT physical travel direction at the strike
#                    (after a real ricochet that is the new leg's direction)
#   for_melee_swing  CombatController.perform_melee, ONCE per real swing, from
#                    the trigger's frozen payload (weapon_key stamped by Player
#                    from the weapon RESOURCE, attack id, Whirlwind flag), the
#                    swing's aim and the swing CENTRE the MeleeArc test measures
#                    from (both frozen at the swing). Only the NORMAL-shape
#                    MELEE hit carries it; a Titan ULTIMATE share never does.
#
# WHAT IT HOLDS (plain values only, frozen at construction)
#   damage_kind   the DamageSource kind of the hit it decorates
#   weapon_key    the stable weapon key (&"pistol", &"shotgun", &"saber" for
#                 the scythe, whose resource keeps its historical file name);
#                 UNKNOWN_KEY when the producer cannot name one honestly
#   attack_key    &"primary_shot" / &"follow_up_shot" (bullets, the existing
#                 HitProvenance keys) or ATTACK_SCYTHE_SWING /
#                 ATTACK_SCYTHE_WHIRLWIND (the scythe)
#   attack_id     the trigger / swing id (Player ACTION IDS), 0 when none
#   flight_id     the bullet's AttackContext flight id (0 for a swing)
#   direction     the FLAT unit direction of the hit (bullet travel / swing
#                 aim), Vector3.ZERO when degenerate or non-finite
#   origin        the FLAT swing centre (has_origin), else Vector3.ZERO
# Every later write is refused and counted (writes_refused); `frozen` never
# thaws. describe() returns a NEW dictionary.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const SELF_PATH := "res://scripts/combat/death_visual_hint.gd"

const UNKNOWN_KEY := &"unknown"
# Stable attack keys of the scythe producer (presentation metadata only).
const ATTACK_SCYTHE_SWING := &"scythe_swing"
const ATTACK_SCYTHE_WHIRLWIND := &"scythe_whirlwind"
# Coordinates beyond this are treated as non-finite (sanitizing bound only).
const MAX_COORDINATE := 1.0e6

var damage_kind: int = DamageSource.NONE:
	set(value):
		if _guard():
			damage_kind = value
var weapon_key: StringName = UNKNOWN_KEY:
	set(value):
		if _guard():
			weapon_key = value
var attack_key: StringName = UNKNOWN_KEY:
	set(value):
		if _guard():
			attack_key = value
var attack_id: int = 0:
	set(value):
		if _guard():
			attack_id = value
var flight_id: int = 0:
	set(value):
		if _guard():
			flight_id = value
var direction: Vector3 = Vector3.ZERO:
	set(value):
		if _guard():
			direction = value
var origin: Vector3 = Vector3.ZERO:
	set(value):
		if _guard():
			origin = value
var has_origin: bool = false:
	set(value):
		if _guard():
			has_origin = value
var frozen: bool = false:
	set(value):
		# One way only: a frozen hint never thaws.
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0


func _init(kind: int = DamageSource.NONE, weapon: StringName = &"", attack_name: StringName = &"", action_id: int = 0,
		flight: int = 0, aim: Vector3 = Vector3.ZERO, centre: Vector3 = Vector3.INF) -> void:
	damage_kind = kind
	weapon_key = weapon if weapon != &"" else UNKNOWN_KEY
	attack_key = attack_name if attack_name != &"" else UNKNOWN_KEY
	attack_id = maxi(action_id, 0)
	flight_id = maxi(flight, 0)
	direction = flat_unit(aim)
	var flat_centre := Vector3(centre.x, 0.0, centre.z)
	var centre_ok := centre.is_finite() and absf(centre.x) <= MAX_COORDINATE and absf(centre.z) <= MAX_COORDINATE
	origin = flat_centre if centre_ok else Vector3.ZERO
	has_origin = centre_ok
	frozen = true


func _guard() -> bool:
	if frozen:
		writes_refused += 1
		return false
	return true


# ------------------------------------------------------------- factories --

static func for_projectile(provenance: RefCounted, travel: Vector3) -> RefCounted:
	# The hint of ONE real bullet strike (see PRODUCERS). Null without an honest
	# migrated provenance (null, unfrozen, the legacy bridge): such a hit can
	# never select a weapon presentation.
	if provenance == null or not bool(provenance.get("frozen")) or bool(provenance.get("legacy_bridge")):
		return null
	var script := load(SELF_PATH) as GDScript
	return script.new(int(provenance.get("damage_kind")), StringName(provenance.get("weapon_key")),
		StringName(provenance.get("attack_key")), int(provenance.get("attack_id")), int(provenance.get("flight_id")), travel)


static func for_melee_swing(weapon: StringName, action_id: int, whirlwind: bool, aim: Vector3,
		centre: Vector3) -> RefCounted:
	# The hint of ONE real swing (see PRODUCERS); the same frozen value is handed
	# to every NORMAL-shape MELEE hit of that swing.
	var script := load(SELF_PATH) as GDScript
	return script.new(DamageSource.MELEE, weapon, ATTACK_SCYTHE_WHIRLWIND if whirlwind else ATTACK_SCYTHE_SWING,
		action_id, 0, aim, centre)


static func flat_unit(value: Vector3) -> Vector3:
	# The flat (XZ) unit vector of `value`; ZERO when degenerate / non-finite.
	if not value.is_finite():
		return Vector3.ZERO
	var flat := Vector3(value.x, 0.0, value.z)
	if flat.length_squared() < 0.000001:
		return Vector3.ZERO
	return flat.normalized()


# ------------------------------------------------------------- questions --

static func matches(hint: RefCounted, kind: int) -> bool:
	# Enemy keeps a staged hint ONLY when it is a frozen hint of THIS accepted
	# transaction's damage kind (see WHY IT EXISTS). Pure; never mutates.
	return hint != null and bool(hint.get("frozen")) and int(hint.get("damage_kind")) == kind \
		and kind != DamageSource.NONE


func is_valid() -> bool:
	return frozen and damage_kind != DamageSource.NONE and weapon_key != UNKNOWN_KEY


func has_direction() -> bool:
	return direction != Vector3.ZERO


func describe() -> Dictionary:
	# A NEW dictionary per call (diagnostics); never an inner container.
	return {"damage_kind": damage_kind, "weapon_key": weapon_key, "attack_key": attack_key, "attack_id": attack_id,
		"flight_id": flight_id, "direction": direction, "origin": origin, "has_origin": has_origin, "frozen": frozen}
