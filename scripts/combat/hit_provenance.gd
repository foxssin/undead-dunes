extends RefCounted

# ---------------------------------------------------------------------------
# HitProvenance: the FROZEN, value-only provenance of one attack / hit / death
# cause (docs/ARCHITECTURE.md "Combat targeting and provenance"). Preloaded (never a global
# class); no nodes, no autoloads, no damage formula.
#
# WHAT IT HOLDS (all plain values; never an attacker or victim node)
#   source_team       CombatTeam of the attack's OWNER (PLAYER / ENEMY /
#                     ENVIRONMENT / UNKNOWN)
#   source_id         the owner's instance id, or 0 (anonymous / unknown). An
#                     id, so the attack stays valid after the owner died or
#                     was freed; nothing is ever dereferenced through it.
#   damage_kind       the existing technical DamageSource kind (unchanged
#                     meaning; it never decides the team)
#   weapon_key        a STABLE weapon key (e.g. &"pistol", taken from the weapon
#                     resource at the trigger), never a display name.
#                     UNKNOWN_KEY when the producer cannot honestly supply one.
#   attack_key        a STABLE attack key (e.g. &"primary_shot"); UNKNOWN_KEY
#                     when unknown
#   attack_id         the producer's action id (Player trigger / swing id,
#                     the enemy combo number ...), 0 when none
#   flight_id         the AttackContext flight id this was frozen from, or 0
#   instigator_team   the REWARD instigator: who a death caused by this hit
#   instigator_id     would be credited to. A player attack names the PLAYER;
#                     an enemy attack names that ENEMY, whoever it targets. It
#                     changes ONLY through an explicit derive(carry = true).
#                     A PLAYER team with id 0 is an UNKNOWN identity: the
#                     player questions below answer false and new reward
#                     policies fail closed (has_anonymous_player_identity).
#   chain_root_id     the causal chain's root (the root attack's flight id)
#   generation        0 for a root attack; +1 per explicit derivation
#   legacy_bridge     true ONLY for the compatibility bridge below
#   legacy_player_family  the legacy bridge's ONE player fact (see LEGACY)
#   policy            the attack's immutable TargetPolicy
#
# FROZEN AT CONSTRUCTION (same pattern as AttackContext / DeathContext)
#   _init() fills and freezes everything; every later write (direct or via
#   set()) is refused and counted in writes_refused; `frozen` never thaws.
#   The nested policy is immutable too, and describe_provenance() returns a
#   NEW dictionary, so nothing hands out a mutable inner container.
#
# DERIVATION
#   derive() creates a NEW frozen child (same chain root, generation + 1); the
#   parent is never touched. The child's instigator is its OWN source unless
#   the caller passes carry_instigator = true (an explicit, documented causal
#   link, e.g. a future player-triggered Bloater poison chain). A pure enemy
#   chain therefore never acquires player credit by accident, and a boss that
#   merely targets the player is never a player instigator.
#   HARD_MAX_GENERATION only guards the integer; the tuning bound of a chain
#   is its owner's ChainLedger (scripts/combat/chain_ledger.gd).
#
# LEGACY (the explicit compatibility boundary)
#   Producers that are not migrated yet (player melee, passives, Ultimates,
#   bleed / burn ticks, secondary skill damage, hazards, debug and plain
#   take_hit calls) reach Enemy through the old take_hit /
#   take_attributed_hit. Their accepted hits are recorded as legacy(kind):
#   source / instigator UNKNOWN, keys UNKNOWN (never inferred from the kind),
#   the kind itself kept, and legacy_player_family = kind is one of the
#   EXPLICITLY listed existing player kinds (LEGACY_PLAYER_KINDS; not the
#   numeric DamageSource range, so a future kind is never included by
#   accident). Old procs keep reading DeathContext.cause / DamageSource
#   exactly as before; RewardEligibility uses legacy_player_family to mirror
#   the current rules for these producers only.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const SELF_PATH := "res://scripts/combat/hit_provenance.gd"

# Explicit unknown key: a producer that cannot name its weapon / attack.
const UNKNOWN_KEY := &"unknown"
# Stable attack keys of the migrated producer (bullet.gd). Not display names.
const ATTACK_PRIMARY_SHOT := &"primary_shot"
const ATTACK_FOLLOW_UP_SHOT := &"follow_up_shot"
# Integer guard only (see DERIVATION).
const HARD_MAX_GENERATION := 64
# The EXISTING player damage families, listed one by one (see LEGACY).
const LEGACY_PLAYER_KINDS := [DamageSource.PROJECTILE, DamageSource.MELEE, DamageSource.PRIMARY_BLEED,
	DamageSource.INHERITED_BLEED, DamageSource.IMPACT, DamageSource.POWDER_BLAST, DamageSource.SHRAPNEL,
	DamageSource.BLOOD_TRAIL, DamageSource.ULTIMATE, DamageSource.ULTIMATE_BURN, DamageSource.ULTIMATE_FIELD,
	DamageSource.PASSIVE]

# Shared immutable legacy values, one per kind (an accepted legacy hit never
# allocates). Bounded: only kinds NONE..PASSIVE are cached.
static var _legacy_cache: Dictionary = {}

var source_team: int = CombatTeam.UNKNOWN:
	set(value):
		if _guard():
			source_team = value
var source_id: int = 0:
	set(value):
		if _guard():
			source_id = value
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
var instigator_team: int = CombatTeam.UNKNOWN:
	set(value):
		if _guard():
			instigator_team = value
var instigator_id: int = 0:
	set(value):
		if _guard():
			instigator_id = value
var chain_root_id: int = 0:
	set(value):
		if _guard():
			chain_root_id = value
var generation: int = 0:
	set(value):
		if _guard():
			generation = value
var legacy_bridge: bool = false:
	set(value):
		if _guard():
			legacy_bridge = value
var legacy_player_family: bool = false:
	set(value):
		if _guard():
			legacy_player_family = value
var policy: TargetPolicy = null:
	set(value):
		if _guard():
			policy = value
var frozen: bool = false:
	set(value):
		# One way only: a frozen provenance never thaws.
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0


func _init(team: int = CombatTeam.UNKNOWN, source: int = 0, kind: int = DamageSource.NONE,
		weapon: StringName = &"", attack_name: StringName = &"", action_id: int = 0, flight: int = 0,
		instigator: int = CombatTeam.UNKNOWN, instigator_source: int = 0, root: int = 0, depth: int = 0,
		target_policy: TargetPolicy = null, bridge: bool = false) -> void:
	# Unknown teams stay explicitly UNKNOWN; empty keys become UNKNOWN_KEY.
	source_team = team if CombatTeam.is_known_team(team) else CombatTeam.UNKNOWN
	source_id = source
	damage_kind = kind
	weapon_key = weapon if weapon != &"" else UNKNOWN_KEY
	attack_key = attack_name if attack_name != &"" else UNKNOWN_KEY
	attack_id = action_id
	flight_id = flight
	instigator_team = instigator if CombatTeam.is_known_team(instigator) else CombatTeam.UNKNOWN
	instigator_id = instigator_source if CombatTeam.is_known_team(instigator) else 0
	chain_root_id = maxi(root, 0)
	generation = clampi(depth, 0, HARD_MAX_GENERATION)
	policy = target_policy if target_policy != null else (TargetPolicy.default_for_team(source_team) as TargetPolicy)
	legacy_bridge = bridge
	legacy_player_family = bridge and LEGACY_PLAYER_KINDS.has(kind)
	frozen = true


func _guard() -> bool:
	if frozen:
		writes_refused += 1
		return false
	return true


# ------------------------------------------------------------- factories --

static func legacy(kind: int) -> RefCounted:
	# The compatibility bridge value of an unmigrated producer (see LEGACY).
	# Never carries a team, an id or a key; cached per existing kind.
	var cacheable := kind >= DamageSource.NONE and kind <= DamageSource.PASSIVE
	if cacheable and _legacy_cache.has(kind):
		return _legacy_cache[kind] as RefCounted
	var script := load(SELF_PATH) as GDScript
	var value: RefCounted = script.new(CombatTeam.UNKNOWN, 0, kind, &"", &"", 0, 0, CombatTeam.UNKNOWN, 0, 0, 0,
		null, true)
	if cacheable:
		_legacy_cache[kind] = value
	return value


static func weapon_key_for(weapon: Resource) -> StringName:
	# A STABLE key from the weapon RESOURCE itself (its file name, e.g.
	# res://data/weapons/pistol.tres -> &"pistol"), read at the trigger. Never
	# a display name; &"" (-> UNKNOWN_KEY later) for an unsaved resource.
	if weapon == null or weapon.resource_path.is_empty():
		return &""
	return StringName(weapon.resource_path.get_file().get_basename())


func derive(team: int, source: int, kind: int, attack_name: StringName = &"",
		child_policy: TargetPolicy = null, carry_instigator: bool = false, carry_weapon: bool = false) -> RefCounted:
	# A NEW frozen child of this provenance (see DERIVATION); null when this
	# value is not a valid root / parent or the integer guard is reached.
	if not is_valid() or generation >= HARD_MAX_GENERATION:
		return null
	var child_team := team if CombatTeam.is_known_team(team) else CombatTeam.UNKNOWN
	var credit_team := instigator_team if carry_instigator else child_team
	var credit_id := instigator_id if carry_instigator else source
	var script := get_script() as GDScript
	return script.new(child_team, source, kind, weapon_key if carry_weapon else &"", attack_name, 0, 0, credit_team,
		credit_id, chain_root_id, generation + 1, child_policy, false)


# ------------------------------------------------------------- questions --

func is_valid() -> bool:
	# A legacy bridge is a valid record of an unknown identity; a non-legacy
	# value needs a known source team.
	return frozen and generation >= 0 and (legacy_bridge or CombatTeam.is_known_team(source_team))


func has_known_source() -> bool:
	return frozen and not legacy_bridge and CombatTeam.is_known_team(source_team)


func has_weapon_key() -> bool:
	return weapon_key != UNKNOWN_KEY


func has_attack_key() -> bool:
	return attack_key != UNKNOWN_KEY


func is_player_instigated() -> bool:
	# EXPLICIT player credit only (never from the numeric damage kind), and
	# only for a KNOWN instigator identity: a PLAYER team with instigator id 0
	# is an anonymous / unknown identity and fails closed (no reward claim).
	# The id is only compared, never dereferenced.
	return frozen and not legacy_bridge and instigator_team == CombatTeam.PLAYER and instigator_id != 0


func is_player_source() -> bool:
	# The PLAYER's own attack (for weapon procs / Ultimate charge questions),
	# again only with a KNOWN source id (id 0 fails closed).
	return frozen and not legacy_bridge and source_team == CombatTeam.PLAYER and source_id != 0


func has_anonymous_player_identity() -> bool:
	# True when this (non-legacy) value claims the PLAYER team as source or
	# instigator but cannot name the id. New reward policies refuse it.
	return frozen and not legacy_bridge and ((source_team == CombatTeam.PLAYER and source_id == 0)
		or (instigator_team == CombatTeam.PLAYER and instigator_id == 0))


func permits(target_team: int, target_id: int, effect: int) -> bool:
	# This hit's own TargetPolicy for its own source (see TargetPolicy).
	return frozen and policy != null and policy.permits(source_team, source_id, target_team, target_id, effect)


func describe_provenance() -> Dictionary:
	# A NEW dictionary per call (diagnostics); the policy is described as a
	# new nested dictionary too, never handed out as an object.
	return {"source_team": source_team, "source_id": source_id, "damage_kind": damage_kind,
		"weapon_key": weapon_key, "attack_key": attack_key, "attack_id": attack_id, "flight_id": flight_id,
		"instigator_team": instigator_team, "instigator_id": instigator_id, "chain_root_id": chain_root_id,
		"generation": generation, "legacy_bridge": legacy_bridge, "legacy_player_family": legacy_player_family,
		"policy": policy.describe() if policy != null else {}, "frozen": frozen}
