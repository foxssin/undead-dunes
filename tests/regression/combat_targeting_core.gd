extends SceneTree

# ---------------------------------------------------------------------------
# COMBAT TARGETING CORE (docs/ARCHITECTURE.md "Combat targeting and provenance"): the PURE
# models and their compatibility contracts. Headless, no arena, no scene, no
# autoload state: nothing here takes a lease or writes a setting, so nothing
# needs restoring (the scripts under test reference no autoload).
#
#   teams       CombatTeam: known / unknown teams, bits, single effects,
#               explicit AttackContext mapping, sanitising
#   policy      TargetPolicy: frozen, the compatibility defaults (player ->
#               enemies, enemy -> player, never same team / self), opt-in
#               same team, EXPLICIT self (a team mask alone never enables
#               self effects), PUSH / DAMAGE / STATUS configured separately,
#               fail closed for unknown teams, target id 0 and bad effects
#   provenance  HitProvenance: frozen value-only fields, refused writes,
#               explicit UNKNOWN keys, weapon keys from the resource (never a
#               display name), the legacy bridge (explicit kind list, never
#               the numeric range), derivation creates NEW values and never
#               mutates the parent, instigator only by explicit carry
#   context     AttackContext / DeathContext compatibility: EXACT describe()
#               key sets, old constructor calls, carried policy and
#               provenance, killing hit, death-effect derivation
#   reward      RewardEligibility for player / legacy / enemy / environment /
#               assist / causal chain / pure enemy chain / boss targeting /
#               spawn exclusions; coins are never credited; an UNKNOWN
#               reward identity (PLAYER team, id 0) fails closed
#   chain       ChainLedger: start-tuning defaults, invalid configs, the
#               generation / step / root / roots bounds, duplicates, retire,
#               retirement SATURATION (never evicted, never resurrected,
#               repeated stale work refused), clear / close / open epochs,
#               stale work, nested begin_step never resets (reentry), no
#               banking while paused
#   sources     DamageSource unchanged (no renumbering, no new kind, the
#               legacy range), the new models are pure and NOT wired into the
#               live reward pipeline, no new autoload
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; below its
# minimum it fails as "FAIL: SECTION INCOMPLETE". Summary:
# "COMBAT TARGETING CORE checks=N failures=M sections=K/7"; exit 1 on any
# failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/combat_targeting_core.gd
# ---------------------------------------------------------------------------

const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const RewardEligibility := preload("res://scripts/combat/reward_eligibility.gd")
const ChainLedger := preload("res://scripts/combat/chain_ledger.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const PISTOL := "res://data/weapons/pistol.tres"
const SHOTGUN := "res://data/weapons/shotgun.tres"
const NEW_SCRIPTS := ["res://scripts/combat/combat_team.gd", "res://scripts/combat/target_policy.gd",
	"res://scripts/combat/hit_provenance.gd", "res://scripts/combat/reward_eligibility.gd",
	"res://scripts/combat/chain_ledger.gd"]
const SECTION_MINIMUMS := {"teams": 12, "policy": 32, "provenance": 38, "context": 25, "reward": 42, "chain": 60,
	"sources": 13}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	begin_section("teams")
	_test_teams()
	end_section()
	begin_section("policy")
	_test_policy()
	end_section()
	begin_section("provenance")
	_test_provenance()
	end_section()
	begin_section("context")
	_test_context()
	end_section()
	begin_section("reward")
	_test_reward()
	end_section()
	begin_section("chain")
	_test_chain()
	end_section()
	begin_section("sources")
	_test_sources()
	end_section()
	print("COMBAT TARGETING CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------------ teams --

func _test_teams() -> void:
	check(CombatTeam.is_known_team(CombatTeam.PLAYER) and CombatTeam.is_known_team(CombatTeam.ENEMY)
		and CombatTeam.is_known_team(CombatTeam.ENVIRONMENT), "PLAYER / ENEMY / ENVIRONMENT are known teams")
	check(not CombatTeam.is_known_team(CombatTeam.UNKNOWN) and not CombatTeam.is_known_team(4)
		and not CombatTeam.is_known_team(-1), "UNKNOWN, 4 and -1 are not known teams (fail closed)")
	check(CombatTeam.team_bit(CombatTeam.UNKNOWN) == 0 and CombatTeam.team_bit(9) == 0, "an unknown team has no mask bit")
	var bits := [CombatTeam.team_bit(CombatTeam.PLAYER), CombatTeam.team_bit(CombatTeam.ENEMY),
		CombatTeam.team_bit(CombatTeam.ENVIRONMENT)]
	check(int(bits[0]) & int(bits[1]) == 0 and int(bits[1]) & int(bits[2]) == 0 and int(bits[0]) & int(bits[2]) == 0
		and int(bits[0]) != 0, "the three team bits are distinct and non-zero %s" % str(bits))
	check(CombatTeam.is_single_effect(CombatTeam.EFFECT_PUSH) and CombatTeam.is_single_effect(CombatTeam.EFFECT_DAMAGE)
		and CombatTeam.is_single_effect(CombatTeam.EFFECT_STATUS), "PUSH, DAMAGE and STATUS are single effects")
	check(not CombatTeam.is_single_effect(CombatTeam.EFFECT_NONE) and not CombatTeam.is_single_effect(CombatTeam.EFFECT_ALL)
		and not CombatTeam.is_single_effect(8), "NONE, a combined mask and an unknown bit are not one effect")
	check(CombatTeam.sanitize_effects(0xFF) == CombatTeam.EFFECT_ALL, "unknown effect bits are dropped")
	check(CombatTeam.sanitize_teams(0xFF) == int(bits[0]) | int(bits[1]) | int(bits[2]), "unknown team bits are dropped")
	check(CombatTeam.from_attack_team(AttackContext.TEAM_PLAYER) == CombatTeam.PLAYER
		and CombatTeam.from_attack_team(AttackContext.TEAM_ENEMY) == CombatTeam.ENEMY
		and CombatTeam.from_attack_team(AttackContext.TEAM_ENVIRONMENT) == CombatTeam.ENVIRONMENT,
		"AttackContext teams map EXPLICITLY onto CombatTeam")
	check(CombatTeam.from_attack_team(AttackContext.TEAM_NONE) == CombatTeam.UNKNOWN
		and CombatTeam.from_attack_team(7) == CombatTeam.UNKNOWN, "TEAM_NONE and unknown values stay UNKNOWN")
	check(AttackContext.TEAM_NONE == 0 and AttackContext.TEAM_PLAYER == 1 and AttackContext.TEAM_ENEMY == 2,
		"the existing AttackContext team numbers are unchanged")
	check(CombatTeam.team_name(CombatTeam.ENVIRONMENT) == &"environment" and CombatTeam.team_name(42) == &"unknown",
		"diagnostic team names are stable ids")


# ----------------------------------------------------------------- policy --

func _test_policy() -> void:
	var player_id := 1001
	var enemy_a := 2001
	var enemy_b := 2002
	var player := TargetPolicy.default_for_team(CombatTeam.PLAYER) as TargetPolicy
	var enemy := TargetPolicy.default_for_team(CombatTeam.ENEMY) as TargetPolicy
	var world := TargetPolicy.default_for_team(CombatTeam.ENVIRONMENT) as TargetPolicy
	var unknown := TargetPolicy.default_for_team(CombatTeam.UNKNOWN) as TargetPolicy
	check(player != null and enemy != null and world != null and unknown != null, "every team has a default policy")
	check(player.frozen and enemy.frozen and world.frozen and unknown.frozen, "defaults are frozen")
	check(TargetPolicy.default_for_team(CombatTeam.PLAYER) == player and TargetPolicy.default_for_team(77) == unknown,
		"defaults are shared immutable instances (an invalid team gets the UNKNOWN one)")
	# Player -> enemy: push, damage and status (knockback, damage, bleed).
	for effect: int in [CombatTeam.EFFECT_PUSH, CombatTeam.EFFECT_DAMAGE, CombatTeam.EFFECT_STATUS]:
		check(player.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, enemy_a, effect),
			"the player default permits effect %d on an enemy" % effect)
	check(not player.permits(CombatTeam.PLAYER, player_id, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_DAMAGE),
		"the player default never damages the player itself")
	check(not player.permits(CombatTeam.PLAYER, player_id, CombatTeam.PLAYER, 1002, CombatTeam.EFFECT_DAMAGE),
		"the player default never damages another player-team actor")
	check(not player.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENVIRONMENT, 3001, CombatTeam.EFFECT_DAMAGE),
		"the player default does not target the environment")
	# Enemy -> player only: no enemy friendly fire, no self damage.
	check(enemy.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_DAMAGE),
		"the enemy default damages the player")
	check(not enemy.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_b, CombatTeam.EFFECT_DAMAGE)
		and not enemy.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_b, CombatTeam.EFFECT_PUSH),
		"the enemy default NEVER damages or pushes another enemy (no friendly fire)")
	check(not enemy.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"the enemy default never damages itself")
	check(not enemy.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_PUSH)
		and not enemy.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_STATUS),
		"the enemy default is DAMAGE only (infection stays the explicit AttackContext flag)")
	check(world.permits(CombatTeam.ENVIRONMENT, 0, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_DAMAGE)
		and not world.permits(CombatTeam.ENVIRONMENT, 0, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"the environment default judges only the player (hazards unchanged)")
	check(not unknown.permits(CombatTeam.UNKNOWN, 0, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE)
		and unknown.is_empty(), "the UNKNOWN policy permits nothing")
	# Fail closed on invalid identities / effects, even for a permissive policy.
	var all := TargetPolicy.new(0xFF, CombatTeam.EFFECT_ALL, CombatTeam.EFFECT_ALL, CombatTeam.EFFECT_ALL)
	check(not all.permits(CombatTeam.UNKNOWN, player_id, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"an UNKNOWN source team fails closed")
	check(not all.permits(CombatTeam.PLAYER, player_id, 9, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"an invalid target team fails closed")
	check(not all.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, 0, CombatTeam.EFFECT_DAMAGE),
		"a target without identity (id 0) fails closed")
	check(not all.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_ALL)
		and not all.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_NONE)
		and not all.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, enemy_a, 8),
		"a combined, empty or unknown effect fails closed")
	check(all.permits(CombatTeam.PLAYER, 0, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"an anonymous source (id 0) is valid but never 'self'")
	# A TEAM MASK ALONE never enables self effects; same team is opt-in.
	var team_only := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY), CombatTeam.EFFECT_ALL)
	check(not team_only.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_b, CombatTeam.EFFECT_DAMAGE)
		and not team_only.allows_same_team(), "an enemy-team mask WITHOUT same-team effects hits no other enemy")
	check(not team_only.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE)
		and not team_only.allows_self(), "an enemy-team mask never damages the source itself")
	var same_team := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY), 0, CombatTeam.EFFECT_DAMAGE)
	check(same_team.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_b, CombatTeam.EFFECT_DAMAGE),
		"an EXPLICIT same-team DAMAGE opt-in hits another enemy")
	check(not same_team.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"same-team permission still never includes the source itself")
	var selfish := TargetPolicy.new(0, 0, 0, CombatTeam.EFFECT_STATUS)
	check(selfish.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_STATUS)
		and not selfish.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"self effects are EXPLICIT and per effect (status yes, damage no)")
	# PUSH-only vs DAMAGE vs STATUS are separate configurations.
	var push_only := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY) | CombatTeam.team_bit(CombatTeam.PLAYER),
		CombatTeam.EFFECT_DAMAGE, CombatTeam.EFFECT_PUSH)
	check(push_only.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_b, CombatTeam.EFFECT_PUSH)
		and not push_only.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.ENEMY, enemy_b, CombatTeam.EFFECT_DAMAGE),
		"a PushOnly same-team policy pushes other enemies WITHOUT damage")
	check(push_only.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_DAMAGE)
		and not push_only.permits(CombatTeam.ENEMY, enemy_a, CombatTeam.PLAYER, player_id, CombatTeam.EFFECT_PUSH),
		"the same policy damages (but does not push) the player")
	var status_only := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY), CombatTeam.EFFECT_STATUS)
	check(status_only.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_STATUS)
		and not status_only.permits(CombatTeam.PLAYER, player_id, CombatTeam.ENEMY, enemy_a, CombatTeam.EFFECT_DAMAGE),
		"a Status-only policy applies a status and nothing else")
	# Frozen: writes refused, values kept, describe() is a NEW dictionary.
	var before := push_only.describe()
	push_only.target_teams = 0
	push_only.other_effects = CombatTeam.EFFECT_ALL
	push_only.same_effects = 0
	push_only.self_effects = CombatTeam.EFFECT_ALL
	push_only.frozen = false
	push_only.set("other_effects", 0)
	check(push_only.describe() == before and push_only.frozen and push_only.writes_refused == 6,
		"every later write (incl. set() and thawing) is refused and counted (%d)" % push_only.writes_refused)
	var described := push_only.describe()
	described["same_effects"] = CombatTeam.EFFECT_ALL
	check(push_only.same_effects == CombatTeam.EFFECT_PUSH, "describe() hands out a copy")
	check(TargetPolicy.new(0xFF, 0xFF, 0xFF, 0xFF).describe() == {"target_teams": CombatTeam.sanitize_teams(0xFF),
		"other_effects": CombatTeam.EFFECT_ALL, "same_effects": CombatTeam.EFFECT_ALL, "self_effects": CombatTeam.EFFECT_ALL,
		"frozen": true}, "unknown mask bits are sanitised at construction")
	check(player.writes_refused == 0, "the shared player default was never written")


# ------------------------------------------------------------- provenance --

func _test_provenance() -> void:
	var first_hit := HitProvenance.new(CombatTeam.PLAYER, 501, DamageSource.PROJECTILE, &"pistol",
		HitProvenance.ATTACK_PRIMARY_SHOT, 17, 9001, CombatTeam.PLAYER, 501, 9001, 0)
	check(first_hit.frozen and first_hit.is_valid() and first_hit.has_known_source(), "a player root hit is frozen and valid")
	check(first_hit.source_team == CombatTeam.PLAYER and first_hit.source_id == 501 and first_hit.damage_kind == DamageSource.PROJECTILE
		and first_hit.weapon_key == &"pistol" and first_hit.attack_key == &"primary_shot" and first_hit.attack_id == 17
		and first_hit.flight_id == 9001, "it carries exactly the given source, kind, keys and ids")
	check(first_hit.instigator_team == CombatTeam.PLAYER and first_hit.instigator_id == 501 and first_hit.chain_root_id == 9001
		and first_hit.generation == 0, "reward instigator, chain root and generation 0")
	check(first_hit.is_player_instigated() and first_hit.is_player_source() and not first_hit.legacy_bridge
		and not first_hit.legacy_player_family, "player instigated, player source, not a legacy bridge")
	check(first_hit.policy == TargetPolicy.default_for_team(CombatTeam.PLAYER), "no explicit policy: the team's default")
	check(first_hit.permits(CombatTeam.ENEMY, 7, CombatTeam.EFFECT_DAMAGE) and not first_hit.permits(CombatTeam.PLAYER, 501,
		CombatTeam.EFFECT_DAMAGE), "permits() asks the carried policy for this source")
	# Every write refused (direct and set()), values kept.
	var before := first_hit.describe_provenance()
	first_hit.source_team = CombatTeam.ENEMY
	first_hit.source_id = 1
	first_hit.damage_kind = DamageSource.NONE
	first_hit.weapon_key = &"shotgun"
	first_hit.attack_key = &"x"
	first_hit.attack_id = 0
	first_hit.flight_id = 0
	first_hit.instigator_team = CombatTeam.ENEMY
	first_hit.instigator_id = 0
	first_hit.chain_root_id = 1
	first_hit.generation = 3
	first_hit.legacy_bridge = true
	first_hit.legacy_player_family = true
	first_hit.policy = null
	first_hit.frozen = false
	first_hit.set("weapon_key", &"saber")
	check(first_hit.describe_provenance() == before and first_hit.frozen and first_hit.writes_refused == 16,
		"all 16 later writes refused and counted (%d)" % first_hit.writes_refused)
	var described := first_hit.describe_provenance()
	(described["policy"] as Dictionary)["other_effects"] = 0
	described["weapon_key"] = &"shotgun"
	check(first_hit.describe_provenance() == before and first_hit.policy.other_effects == CombatTeam.EFFECT_ALL,
		"describe_provenance() and its nested policy dictionary are copies")
	# Explicit UNKNOWN keys; unknown teams stay UNKNOWN.
	var anonymous := HitProvenance.new(CombatTeam.ENEMY, 77, DamageSource.NONE)
	check(anonymous.weapon_key == HitProvenance.UNKNOWN_KEY and anonymous.attack_key == HitProvenance.UNKNOWN_KEY
		and not anonymous.has_weapon_key() and not anonymous.has_attack_key(), "missing keys are explicit UNKNOWN")
	check(anonymous.instigator_team == CombatTeam.UNKNOWN and not anonymous.is_player_instigated(),
		"no instigator given: none is invented")
	var strange := HitProvenance.new(42, 5, DamageSource.PROJECTILE, &"", &"", 0, 0, 42, 5)
	check(strange.source_team == CombatTeam.UNKNOWN and strange.instigator_team == CombatTeam.UNKNOWN
		and strange.instigator_id == 0 and not strange.is_valid(), "an invalid team becomes UNKNOWN and is not valid")
	check(not strange.permits(CombatTeam.ENEMY, 9, CombatTeam.EFFECT_DAMAGE), "an UNKNOWN source permits nothing")
	var negative := HitProvenance.new(CombatTeam.ENEMY, 5, DamageSource.NONE, &"", &"", 0, 0, CombatTeam.ENEMY, 5, -4, -2)
	check(negative.chain_root_id == 0 and negative.generation == 0, "negative root / generation are clamped to 0")
	# Enemy damage with a numerically 'player' kind is still ENEMY-owned.
	var enemy_projectile := HitProvenance.new(CombatTeam.ENEMY, 88, DamageSource.PROJECTILE, &"", &"", 0, 0,
		CombatTeam.ENEMY, 88, 5, 0)
	check(DamageSource.is_player_attributed(enemy_projectile.damage_kind) and not enemy_projectile.is_player_instigated()
		and not enemy_projectile.is_player_source(), "an ENEMY hit is never player credited by its numeric kind")
	# Weapon keys come from the resource, never from a display name.
	var pistol := load(PISTOL) as Resource
	var shotgun := load(SHOTGUN) as Resource
	check(HitProvenance.weapon_key_for(pistol) == &"pistol" and HitProvenance.weapon_key_for(shotgun) == &"shotgun",
		"weapon keys: the resource file names (pistol / shotgun)")
	check(String(HitProvenance.weapon_key_for(pistol)) != String(pistol.get("display_name")),
		"the key is not the display name (%s)" % String(pistol.get("display_name")))
	check(HitProvenance.weapon_key_for(null) == &"" and HitProvenance.weapon_key_for(Resource.new()) == &"",
		"no resource / an unsaved resource: no key (UNKNOWN later)")
	# The legacy bridge.
	var legacy_melee := HitProvenance.legacy(DamageSource.MELEE) as HitProvenance
	check(legacy_melee.legacy_bridge and legacy_melee.legacy_player_family and legacy_melee.is_valid()
		and not legacy_melee.has_known_source(), "legacy MELEE: a valid bridge of the existing player family")
	check(legacy_melee.source_team == CombatTeam.UNKNOWN and legacy_melee.source_id == 0
		and legacy_melee.instigator_team == CombatTeam.UNKNOWN and not legacy_melee.has_weapon_key()
		and not legacy_melee.has_attack_key(), "the bridge invents no team, id, instigator or weapon")
	check(not legacy_melee.is_player_instigated() and not legacy_melee.is_player_source(),
		"the bridge is never an explicit player identity")
	check(not legacy_melee.permits(CombatTeam.ENEMY, 9, CombatTeam.EFFECT_DAMAGE), "the bridge permits nothing")
	check(HitProvenance.legacy(DamageSource.MELEE) == legacy_melee, "legacy values are shared per kind (no allocation)")
	var legacy_none := HitProvenance.legacy(DamageSource.NONE) as HitProvenance
	check(legacy_none.legacy_bridge and not legacy_none.legacy_player_family, "legacy NONE is not a player family")
	var family: Array = []
	for kind in range(DamageSource.NONE, DamageSource.PASSIVE + 3):
		if (HitProvenance.legacy(kind) as HitProvenance).legacy_player_family:
			family.append(kind)
	var expected: Array = []
	for kind in range(DamageSource.PROJECTILE, DamageSource.PASSIVE + 1):
		expected.append(kind)
	check(family == expected, "the legacy family is exactly the listed kinds 1..12 (%s)" % str(family))
	check(not (HitProvenance.legacy(DamageSource.PASSIVE + 1) as HitProvenance).legacy_player_family
		and HitProvenance.legacy(DamageSource.PASSIVE + 1) != HitProvenance.legacy(DamageSource.PASSIVE + 1),
		"a future kind is not in the family and is not cached")
	# Derivation: NEW values, parent untouched, explicit instigator carry.
	var parent := HitProvenance.new(CombatTeam.PLAYER, 501, DamageSource.PROJECTILE, &"pistol", &"primary_shot", 3, 700,
		CombatTeam.PLAYER, 501, 700, 0)
	var parent_before := parent.describe_provenance()
	var carried := parent.derive(CombatTeam.ENEMY, 601, DamageSource.NONE, &"bloated_poison", null, true) as HitProvenance
	check(carried != null and carried != parent and carried.frozen, "derive() returns a NEW frozen value")
	check(parent.describe_provenance() == parent_before and parent.writes_refused == 0, "the parent is never mutated")
	check(carried.source_team == CombatTeam.ENEMY and carried.source_id == 601 and carried.damage_kind == DamageSource.NONE
		and carried.attack_key == &"bloated_poison", "the child's own source, kind and attack key")
	check(carried.chain_root_id == 700 and carried.generation == 1, "same chain root, generation + 1")
	check(carried.instigator_team == CombatTeam.PLAYER and carried.instigator_id == 501 and carried.is_player_instigated()
		and not carried.is_player_source(), "EXPLICIT carry: player instigated, but enemy-owned damage")
	check(not carried.has_weapon_key(), "the weapon is not carried unless asked")
	check(carried.policy == TargetPolicy.default_for_team(CombatTeam.ENEMY), "the child gets its own team's default policy")
	var not_carried := parent.derive(CombatTeam.ENEMY, 601, DamageSource.NONE) as HitProvenance
	check(not_carried.instigator_team == CombatTeam.ENEMY and not_carried.instigator_id == 601
		and not not_carried.is_player_instigated(), "without carry the child credits its OWN source (no player credit)")
	var own_secondary := parent.derive(CombatTeam.PLAYER, 501, DamageSource.POWDER_BLAST, &"powder_blast", null, true,
		true) as HitProvenance
	check(own_secondary.weapon_key == &"pistol" and own_secondary.is_player_source(), "carry_weapon keeps the weapon key")
	var grand := carried.derive(CombatTeam.ENEMY, 602, DamageSource.NONE, &"", null, true) as HitProvenance
	check(grand.generation == 2 and grand.chain_root_id == 700 and grand.instigator_id == 501,
		"a grandchild keeps the root and the explicitly carried instigator")
	var enemy_root := HitProvenance.new(CombatTeam.ENEMY, 900, DamageSource.NONE, &"", &"", 0, 800, CombatTeam.ENEMY, 900, 800, 0)
	var enemy_chain := enemy_root.derive(CombatTeam.ENEMY, 901, DamageSource.NONE, &"", null, true) as HitProvenance
	check(enemy_chain.instigator_team == CombatTeam.ENEMY and not enemy_chain.is_player_instigated(),
		"a pure enemy chain never acquires player credit, even when carried")
	check(strange.derive(CombatTeam.ENEMY, 1, DamageSource.NONE) == null, "an invalid parent derives nothing")
	var deep := HitProvenance.new(CombatTeam.ENEMY, 1, DamageSource.NONE, &"", &"", 0, 0, CombatTeam.ENEMY, 1, 5,
		HitProvenance.HARD_MAX_GENERATION + 10)
	check(deep.generation == HitProvenance.HARD_MAX_GENERATION and deep.derive(CombatTeam.ENEMY, 2, DamageSource.NONE) == null,
		"the integer guard clamps and stops derivation (no overflow)")


# ---------------------------------------------------------------- context --

func _test_context() -> void:
	# Old constructor calls keep their meaning; describe() keeps EXACT keys.
	var legacy_enemy := AttackContext.new(AttackContext.TEAM_ENEMY, 77, 3, DamageSource.NONE, true, true)
	var keys := legacy_enemy.describe().keys()
	keys.sort()
	var golden := ["attack_id", "damage_kind", "flight_id", "frozen", "infects", "interceptable", "source_id", "team"]
	check(keys == golden, "AttackContext.describe() keeps exactly its 8 golden keys (%s)" % str(keys))
	check(legacy_enemy.may_be_intercepted() and legacy_enemy.is_enemy() and legacy_enemy.infects,
		"an old enemy context still intercepts / infects as before")
	check(legacy_enemy.combat_team() == CombatTeam.ENEMY and legacy_enemy.get_target_policy() == TargetPolicy.default_for_team(CombatTeam.ENEMY),
		"an old enemy context carries the ENEMY default policy")
	check(not legacy_enemy.permits(CombatTeam.ENEMY, 78, CombatTeam.EFFECT_DAMAGE)
		and legacy_enemy.permits(CombatTeam.PLAYER, 5, CombatTeam.EFFECT_DAMAGE),
		"an enemy attack: the player yes, another enemy no (no friendly fire)")
	var provenance := legacy_enemy.get_hit_provenance()
	check(provenance != null and provenance.frozen and provenance.source_team == CombatTeam.ENEMY and provenance.source_id == 77
		and provenance.attack_id == 3 and provenance.flight_id == legacy_enemy.flight_id
		and provenance.chain_root_id == legacy_enemy.flight_id and provenance.generation == 0,
		"the frozen provenance mirrors the context (root = flight id)")
	check(provenance.instigator_team == CombatTeam.ENEMY and provenance.instigator_id == 77 and not provenance.is_player_instigated(),
		"an enemy attack's instigator is that enemy, whatever it targets")
	check(legacy_enemy.get_hit_provenance() == provenance, "the provenance is frozen once (same object every call)")
	var refused_before := legacy_enemy.writes_refused
	legacy_enemy.set("_provenance", null)
	check(legacy_enemy.get_hit_provenance() == provenance and legacy_enemy.writes_refused == refused_before + 1,
		"the carried provenance cannot be replaced")
	var shot := AttackContext.new(AttackContext.TEAM_PLAYER, 501, 12, DamageSource.PROJECTILE, false, false, &"pistol",
		HitProvenance.ATTACK_PRIMARY_SHOT)
	var shot_hit := shot.get_hit_provenance()
	check(shot_hit.weapon_key == &"pistol" and shot_hit.attack_key == &"primary_shot" and shot_hit.attack_id == 12
		and shot_hit.damage_kind == DamageSource.PROJECTILE, "trailing args: weapon / attack keys frozen into the provenance")
	check(shot_hit.is_player_instigated() and shot_hit.instigator_id == 501 and not shot.may_be_intercepted(),
		"a player shot: player instigated, never interceptable")
	check(shot.permits(CombatTeam.ENEMY, 9, CombatTeam.EFFECT_PUSH) and not shot.permits(CombatTeam.PLAYER, 501,
		CombatTeam.EFFECT_DAMAGE), "a player shot pushes enemies and never hurts its shooter")
	var custom := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY), 0, CombatTeam.EFFECT_PUSH)
	var charge := AttackContext.new(AttackContext.TEAM_ENEMY, 300, 1, DamageSource.NONE, false, false, &"", &"charge", custom)
	check(charge.get_target_policy() == custom and charge.permits(CombatTeam.ENEMY, 301, CombatTeam.EFFECT_PUSH)
		and not charge.permits(CombatTeam.ENEMY, 301, CombatTeam.EFFECT_DAMAGE), "an explicit policy is carried as given")
	check(AttackContext.new().get_hit_provenance().source_team == CombatTeam.UNKNOWN
		and not AttackContext.new().permits(CombatTeam.ENEMY, 1, CombatTeam.EFFECT_DAMAGE), "TEAM_NONE fails closed")
	check(shot.describe_provenance() != shot.describe_provenance().duplicate().merged({"weapon_key": &"x"}, true)
		and int(shot.describe_provenance()["flight_id"]) == shot.flight_id, "describe_provenance() is a separate accessor")
	# DeathContext compatibility and the killing hit.
	var death := DeathContext.new(4711, Vector3(1.0, 0.0, 2.0), DamageSource.PROJECTILE, &"walker", shot_hit)
	var death_keys := death.describe().keys()
	death_keys.sort()
	check(death_keys == ["cause", "definition_id", "frozen", "position", "victim_id"],
		"DeathContext.describe() keeps exactly its 5 golden keys (%s)" % str(death_keys))
	check(death.get_killing_hit() == shot_hit and death.has_killing_hit(), "the killing hit is carried")
	var old_style := DeathContext.new(4712, Vector3.ZERO, DamageSource.MELEE, &"walker")
	check(old_style.get_killing_hit() == null and not old_style.has_killing_hit() and old_style.is_valid(),
		"an old-style context (adapter / fixture) has no killing hit")
	var death_refused := death.writes_refused
	death.set("_killing_hit", null)
	check(death.get_killing_hit() == shot_hit and death.writes_refused == death_refused + 1, "the killing hit cannot be replaced")
	var nested := death.describe_provenance()
	(nested["killing_hit"] as Dictionary)["source_id"] = 1
	check(int((death.describe_provenance()["killing_hit"] as Dictionary)["source_id"]) == 501,
		"describe_provenance() of the death is a fresh copy")
	var poison := death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE, &"bloated_poison", null, true)
	check(poison != null and poison.source_team == CombatTeam.ENEMY and poison.source_id == 4711
		and poison.is_player_instigated() and poison.generation == 1 and poison.chain_root_id == shot_hit.chain_root_id,
		"an EXPLICIT player-triggered death effect: enemy-owned, player instigated, generation 1")
	check(death.get_killing_hit() == shot_hit and shot_hit.generation == 0, "deriving never mutates the death or its hit")
	var uncredited := death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE)
	check(uncredited.instigator_team == CombatTeam.ENEMY and uncredited.instigator_id == 4711,
		"without carry the death effect credits the dead enemy (no player credit)")
	var legacy_death := DeathContext.new(4713, Vector3.ZERO, DamageSource.MELEE, &"walker",
		HitProvenance.legacy(DamageSource.MELEE) as HitProvenance)
	check(legacy_death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE, &"", null, true) == null
		and old_style.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE) == null,
		"no chain starts from a legacy or unknown killing hit")
	check(death.may_detonate_mark() and death.is_player_attributed() and legacy_death.may_detonate_mark()
		and legacy_death.counts_for_soul_harvest(), "the existing proc predicates still read the frozen kind")
	check(legacy_enemy.writes_refused == refused_before + 1 and shot.writes_refused == 0,
		"the new accessors write nothing")


# ----------------------------------------------------------------- reward --

func _hit(team: int, kind: int, instigator: int, generation: int = 0) -> HitProvenance:
	return HitProvenance.new(team, 11, kind, &"", &"", 0, 0, instigator, 11 if instigator == team else 22, 100, generation)


func _test_reward() -> void:
	var player_shot := _hit(CombatTeam.PLAYER, DamageSource.PROJECTILE, CombatTeam.PLAYER)
	var direct := RewardEligibility.decide(player_shot, true, false, false)
	check(StringName(direct["kill_class"]) == RewardEligibility.CLASS_PLAYER, "a player projectile kill is CLASS_PLAYER")
	check(bool(direct["xp_and_drops"]) and bool(direct["kill_credit"]) and not bool(direct["assist_credit"]),
		"direct: XP / drops and kill credit")
	check(bool(direct["weapon_procs"]) and bool(direct["bleed_spread"]) and bool(direct["powder_mark"])
		and not bool(direct["soul_harvest"]), "direct projectile: the CURRENT proc whitelist (no Soul Harvest)")
	check(bool(direct["ultimate_charge"]) and bool(direct["coin_drop_eligible"]) and not bool(direct["coin_credit"]),
		"direct: Ultimate charge and future coin DROP eligibility, never a coin credit")
	check(int(direct["instigator_id"]) == 11, "the credited instigator id")
	# Never broadening the existing restrictions.
	var passive := RewardEligibility.decide(_hit(CombatTeam.PLAYER, DamageSource.PASSIVE, CombatTeam.PLAYER), true, false, false)
	check(bool(passive["kill_credit"]) and not bool(passive["weapon_procs"]) and not bool(passive["ultimate_charge"]),
		"a player PASSIVE kill: credit, but no weapon proc and no Ultimate charge")
	var ultimate := RewardEligibility.decide(_hit(CombatTeam.PLAYER, DamageSource.ULTIMATE, CombatTeam.PLAYER), true, false, false)
	check(not bool(ultimate["weapon_procs"]) and not bool(ultimate["ultimate_charge"]), "an Ultimate kill never recharges or procs")
	var blast := RewardEligibility.decide(_hit(CombatTeam.PLAYER, DamageSource.POWDER_BLAST, CombatTeam.PLAYER, 1), true, false, false)
	check(not bool(blast["powder_mark"]) and not bool(blast["ultimate_charge"]), "a secondary blast kill never chains")
	# The legacy bridge mirrors today's rules for unmigrated producers.
	var melee := RewardEligibility.decide(HitProvenance.legacy(DamageSource.MELEE) as HitProvenance, true, false, false)
	check(StringName(melee["kill_class"]) == RewardEligibility.CLASS_LEGACY_PLAYER and bool(melee["soul_harvest"])
		and bool(melee["ultimate_charge"]) and bool(melee["kill_credit"]), "legacy MELEE: today's scythe rules")
	var bleed := RewardEligibility.decide(HitProvenance.legacy(DamageSource.PRIMARY_BLEED) as HitProvenance, true, false, false)
	check(bool(bleed["soul_harvest"]) and not bool(bleed["ultimate_charge"]), "legacy PRIMARY_BLEED: soul yes, charge no")
	var unattributed := RewardEligibility.decide(HitProvenance.legacy(DamageSource.NONE) as HitProvenance, true, false, false)
	check(StringName(unattributed["kill_class"]) == RewardEligibility.CLASS_NONE and not bool(unattributed["xp_and_drops"]),
		"legacy NONE (hazard / plain take_hit): nothing in the NEW policy")
	# Pure enemy / environment kills: nothing, whatever the numeric kind.
	for kind: int in [DamageSource.NONE, DamageSource.PROJECTILE, DamageSource.MELEE, DamageSource.PASSIVE]:
		var by_enemy := RewardEligibility.decide(_hit(CombatTeam.ENEMY, kind, CombatTeam.ENEMY), true, false, false)
		check(StringName(by_enemy["kill_class"]) == RewardEligibility.CLASS_NONE and not bool(by_enemy["xp_and_drops"])
			and not bool(by_enemy["kill_credit"]) and not bool(by_enemy["weapon_procs"]) and not bool(by_enemy["ultimate_charge"])
			and not bool(by_enemy["coin_drop_eligible"]), "an ENEMY kill with kind %d earns the player nothing" % kind)
	var by_world := RewardEligibility.decide(_hit(CombatTeam.ENVIRONMENT, DamageSource.NONE, CombatTeam.ENVIRONMENT), true, false, false)
	check(StringName(by_world["kill_class"]) == RewardEligibility.CLASS_NONE and not bool(by_world["xp_and_drops"]),
		"an ENVIRONMENT kill earns nothing")
	# Assist: explicit input only.
	var assist := RewardEligibility.decide(_hit(CombatTeam.ENEMY, DamageSource.NONE, CombatTeam.ENEMY), true, false, false, true)
	check(StringName(assist["kill_class"]) == RewardEligibility.CLASS_ASSIST and bool(assist["xp_and_drops"])
		and bool(assist["assist_credit"]), "an explicit assist: XP / drops and assist credit")
	check(not bool(assist["kill_credit"]) and not bool(assist["weapon_procs"]) and not bool(assist["ultimate_charge"])
		and not bool(assist["coin_drop_eligible"]) and int(assist["instigator_id"]) == 0,
		"an assist: no kill credit, no direct weapon proc, no extra Ultimate charge, no coins")
	var assisted_direct := RewardEligibility.decide(player_shot, true, false, false, true)
	check(StringName(assisted_direct["kill_class"]) == RewardEligibility.CLASS_PLAYER, "a direct kill stays direct with an assist flag")
	check(RewardEligibility.kill_class(null, true) == RewardEligibility.CLASS_ASSIST
		and RewardEligibility.kill_class(null) == RewardEligibility.CLASS_NONE, "an unknown death: NONE, or ASSIST when qualified")
	# Explicit causal chain (player-triggered Bloater poison).
	var chain := _hit(CombatTeam.ENEMY, DamageSource.NONE, CombatTeam.PLAYER, 1)
	var causal := RewardEligibility.decide(chain, true, false, false)
	check(StringName(causal["kill_class"]) == RewardEligibility.CLASS_CAUSAL_CHAIN and bool(causal["xp_and_drops"])
		and bool(causal["kill_credit"]), "a causal chain: XP / drops and player kill credit")
	check(not bool(causal["weapon_procs"]) and not bool(causal["ultimate_charge"]) and not bool(causal["coin_drop_eligible"])
		and not bool(causal["coin_credit"]), "the poison stays ENEMY damage: no procs, no charge, no coins")
	var chain_projectile := RewardEligibility.decide(_hit(CombatTeam.ENEMY, DamageSource.PROJECTILE, CombatTeam.PLAYER, 1), true, false, false)
	check(not bool(chain_projectile["weapon_procs"]) and not bool(chain_projectile["ultimate_charge"]),
		"even with a 'player' numeric kind, chain damage never procs a weapon")
	# Real derivations: boss targeting, pure enemy chain, explicit chain.
	var boss_attack := AttackContext.new(AttackContext.TEAM_ENEMY, 5000, 1, DamageSource.NONE, true, false).get_hit_provenance()
	check(StringName(RewardEligibility.decide(boss_attack, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"a boss merely targeting the player is not a causal player kill")
	var pure_chain := boss_attack.derive(CombatTeam.ENEMY, 5001, DamageSource.NONE, &"", null, true) as HitProvenance
	check(StringName(RewardEligibility.decide(pure_chain, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"a pure enemy chain never acquires player credit")
	var bullet_ctx := AttackContext.new(AttackContext.TEAM_PLAYER, 501, 2, DamageSource.PROJECTILE, false, false, &"pistol",
		HitProvenance.ATTACK_PRIMARY_SHOT)
	var bloated_death := DeathContext.new(6000, Vector3.ZERO, DamageSource.PROJECTILE, &"bloated", bullet_ctx.get_hit_provenance())
	var real_chain := bloated_death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE, &"bloated_poison", null, true)
	check(StringName(RewardEligibility.decide(real_chain, true, false, false)["kill_class"]) == RewardEligibility.CLASS_CAUSAL_CHAIN
		and int(RewardEligibility.decide(real_chain, true, false, false)["instigator_id"]) == 501,
		"a Bloater killed by the player: its explicitly carried poison is a causal player chain")
	var silent_chain := bloated_death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE, &"bloated_poison")
	check(StringName(RewardEligibility.decide(silent_chain, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"without the explicit carry the same poison credits nobody")
	# Spawn exclusions are never erased by attribution.
	var excluded := RewardEligibility.decide(player_shot, false, true, false)
	check(bool(excluded["kill_credit"]) and not bool(excluded["ultimate_charge"]) and not bool(excluded["coin_drop_eligible"]),
		"an excluded (debug / summoned / optional) victim: no Ultimate charge, no coin drop")
	var unstamped := RewardEligibility.decide(player_shot, false, false, false)
	check(bool(unstamped["ultimate_charge"]) and not bool(unstamped["coin_drop_eligible"]),
		"no regular stamp: charge as today, but no coin (no stamp, no coin)")
	var boss := RewardEligibility.decide(player_shot, true, false, true)
	check(bool(boss["kill_credit"]) and not bool(boss["coin_drop_eligible"]) and not bool(boss["coin_credit"]),
		"a boss kill: credit, no automatic coin and no coin drop (Chest rewards later)")
	var excluded_chain := RewardEligibility.decide(chain, false, true, false)
	check(not bool(excluded_chain["coin_drop_eligible"]) and not bool(excluded_chain["ultimate_charge"]),
		"an excluded causal chain victim earns no coin and no charge either")
	# Fail closed and never a coin credit, for every class.
	check(StringName(RewardEligibility.decide(null, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"a null killing hit fails closed")
	var invalid := HitProvenance.new(CombatTeam.UNKNOWN, 1, DamageSource.PROJECTILE, &"", &"", 0, 0, CombatTeam.PLAYER, 1)
	check(StringName(RewardEligibility.decide(invalid, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"an unknown source with a 'player' instigator fails closed")
	# UNKNOWN reward identity: a KNOWN PLAYER team with id 0 never mints a
	# reward (ids are values only; no node exists or is dereferenced here).
	var anon_instigator := HitProvenance.new(CombatTeam.PLAYER, 501, DamageSource.PROJECTILE, &"pistol",
		HitProvenance.ATTACK_PRIMARY_SHOT, 1, 50, CombatTeam.PLAYER, 0, 50, 0)
	check(anon_instigator.is_valid() and anon_instigator.instigator_team == CombatTeam.PLAYER
		and anon_instigator.instigator_id == 0 and not anon_instigator.is_player_instigated()
		and anon_instigator.has_anonymous_player_identity(), "a PLAYER instigator with id 0 is an UNKNOWN identity")
	var anon_decision := RewardEligibility.decide(anon_instigator, true, false, false)
	check(StringName(anon_decision["kill_class"]) == RewardEligibility.CLASS_NONE and not bool(anon_decision["xp_and_drops"])
		and not bool(anon_decision["kill_credit"]) and not bool(anon_decision["weapon_procs"])
		and not bool(anon_decision["ultimate_charge"]) and not bool(anon_decision["coin_drop_eligible"])
		and int(anon_decision["instigator_id"]) == 0, "an unknown player instigator mints no XP, credit, proc, charge or coin")
	var anon_source := HitProvenance.new(CombatTeam.PLAYER, 0, DamageSource.PROJECTILE, &"pistol",
		HitProvenance.ATTACK_PRIMARY_SHOT, 1, 51, CombatTeam.PLAYER, 501, 51, 0)
	check(not anon_source.is_player_source() and anon_source.has_anonymous_player_identity()
		and StringName(RewardEligibility.decide(anon_source, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"an anonymous PLAYER source (id 0) is neither a direct kill nor a causal chain")
	var anon_shot := AttackContext.new(AttackContext.TEAM_PLAYER, 0, 3, DamageSource.PROJECTILE, false, false, &"pistol",
		HitProvenance.ATTACK_PRIMARY_SHOT).get_hit_provenance()
	check(StringName(RewardEligibility.decide(anon_shot, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE
		and not bool(RewardEligibility.decide(anon_shot, true, false, false)["ultimate_charge"]),
		"an anonymous player AttackContext (source id 0) earns nothing")
	var anon_chain := HitProvenance.new(CombatTeam.ENEMY, 601, DamageSource.NONE, &"", &"bloated_poison", 0, 0,
		CombatTeam.PLAYER, 0, 52, 1)
	var anon_carried := anon_instigator.derive(CombatTeam.ENEMY, 602, DamageSource.NONE, &"bloated_poison", null, true) as HitProvenance
	check(StringName(RewardEligibility.decide(anon_chain, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE
		and anon_carried != null and anon_carried.instigator_id == 0
		and StringName(RewardEligibility.decide(anon_carried, true, false, false)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"a chain carrying an UNKNOWN player instigator is no causal player chain")
	var anon_assist := RewardEligibility.decide(anon_instigator, true, false, false, true)
	check(StringName(anon_assist["kill_class"]) == RewardEligibility.CLASS_ASSIST and bool(anon_assist["assist_credit"])
		and not bool(anon_assist["kill_credit"]) and int(anon_assist["instigator_id"]) == 0,
		"the caller-qualified assist input keeps its documented rule")
	check(StringName(RewardEligibility.decide(HitProvenance.legacy(DamageSource.MELEE) as HitProvenance, true, false,
		false)["kill_class"]) == RewardEligibility.CLASS_LEGACY_PLAYER,
		"the explicit LEGACY bridge keeps its documented compatibility rule")
	var any_coin := false
	for decision: Dictionary in [direct, passive, ultimate, blast, melee, bleed, unattributed, by_world, assist, causal,
			excluded, unstamped, boss, excluded_chain]:
		any_coin = any_coin or bool(decision["coin_credit"])
	check(not any_coin, "no class ever credits Coins directly")
	var first := RewardEligibility.decide(player_shot, true, false, false)
	first["coin_credit"] = true
	check(not bool(RewardEligibility.decide(player_shot, true, false, false)["coin_credit"]), "each decision is a new dictionary")


# ------------------------------------------------------------------ chain --

func _test_chain() -> void:
	var ledger := ChainLedger.new()
	check(ledger.is_valid() and ledger.max_generation == 4 and ledger.max_per_step == 32 and ledger.max_per_root == 256
		and ledger.max_roots == 32, "start tuning defaults 4 / 32 / 256 / 32")
	ledger.max_per_step = 1000
	ledger.max_generation = 16
	check(ledger.max_per_step == 32 and ledger.max_generation == 4 and ledger.config_writes_refused == 2,
		"bounds cannot be widened after construction")
	# Invalid configurations refuse everything (never silently clamped).
	for config: Array in [[-1, 32, 256, 32], [17, 32, 256, 32], [4, 0, 256, 32], [4, 2000, 256, 32], [4, 32, 0, 32],
			[4, 32, 5000, 32], [4, 32, 256, 0], [4, 32, 256, 300]]:
		var bad := ChainLedger.new(int(config[0]), int(config[1]), int(config[2]), int(config[3]))
		check(not bad.is_valid() and bad.admit(1, 0, 1, 0) == ChainLedger.REFUSED_INVALID_CONFIG,
			"invalid config %s refuses everything" % str(config))
	check(ChainLedger.new(0, 1, 1, 1).is_valid(), "a minimal valid config (root only) is accepted")
	# Basic admission and invalid input.
	ledger.begin_step(1)
	check(ledger.admit(700, 0, 11, 0) == ChainLedger.ADMITTED, "a root event is admitted")
	check(ledger.admit(700, 0, 11, 0) == ChainLedger.REFUSED_DUPLICATE, "the same victim in the same root is a duplicate")
	check(ledger.admit(701, 0, 11, 0) == ChainLedger.ADMITTED, "the same victim in ANOTHER root is its own event")
	check(ledger.admit(0, 0, 12, 0) == ChainLedger.REFUSED_INVALID and ledger.admit(700, 0, 0, 0) == ChainLedger.REFUSED_INVALID
		and ledger.admit(700, -1, 12, 0) == ChainLedger.REFUSED_INVALID, "root 0, victim 0 and negative generation are invalid")
	check(ledger.admit(700, 4, 12, 0) == ChainLedger.ADMITTED and ledger.admit(700, 5, 13, 0) == ChainLedger.REFUSED_GENERATION,
		"generation 4 is admitted, generation 5 refused")
	check(ledger.admit(700, 1, 14, 3) == ChainLedger.REFUSED_STALE, "an event of another epoch is stale")
	# Per-step budget; nested begin_step never resets it; pause banks nothing.
	var step_ledger := ChainLedger.new()
	step_ledger.begin_step(10)
	var admitted := 0
	for victim in range(1, 41):
		if step_ledger.admit(900, 1, victim, 0) == ChainLedger.ADMITTED:
			admitted += 1
	check(admitted == 32 and step_ledger.step_used() == 32, "at most 32 events per active step (%d)" % admitted)
	check(not step_ledger.begin_step(10) and step_ledger.admit(900, 1, 100, 0) == ChainLedger.REFUSED_STEP_BUDGET,
		"a nested begin_step with the SAME serial never resets the step budget")
	check(not step_ledger.begin_step(9) and step_ledger.step_used() == 32, "an older serial changes nothing")
	check(step_ledger.begin_step(11) and step_ledger.step_used() == 0 and step_ledger.admit(900, 1, 101, 0) == ChainLedger.ADMITTED,
		"a NEW active step opens a fresh budget")
	check(step_ledger.begin_step(500) and step_ledger.step_used() == 0, "after a long pause the budget is ONE step (nothing banked)")
	admitted = 0
	for victim in range(1000, 1100):
		if step_ledger.admit(901, 0, victim, 0) == ChainLedger.ADMITTED:
			admitted += 1
	check(admitted == 32, "skipped steps never add budget (%d after the pause)" % admitted)
	# Per-root budget (256) across steps.
	var root_ledger := ChainLedger.new()
	var serial := 0
	admitted = 0
	var last_code := ChainLedger.ADMITTED
	for victim in range(1, 300):
		if root_ledger.step_used() >= 32:
			serial += 1
			root_ledger.begin_step(serial)
		last_code = root_ledger.admit(42, 2, victim, 0)
		if last_code == ChainLedger.ADMITTED:
			admitted += 1
	check(admitted == 256 and root_ledger.root_events(42) == 256, "at most 256 events per root in total (%d)" % admitted)
	check(last_code == ChainLedger.REFUSED_ROOT_BUDGET, "the root is then exhausted (code %d)" % last_code)
	root_ledger.begin_step(serial + 1)
	check(root_ledger.admit(43, 0, 1, 0) == ChainLedger.ADMITTED, "an exhausted root never starves another root")
	# Roots bound, retire and clear.
	var roots := ChainLedger.new(4, 1024, 4, 3)
	roots.begin_step(1)
	check(roots.admit(1, 0, 5, 0) == ChainLedger.ADMITTED and roots.admit(2, 0, 5, 0) == ChainLedger.ADMITTED
		and roots.admit(3, 0, 5, 0) == ChainLedger.ADMITTED, "three roots tracked")
	check(roots.admit(4, 0, 5, 0) == ChainLedger.REFUSED_ROOTS_FULL and roots.root_count() == 3,
		"a fourth root is refused (bounded storage)")
	roots.retire(2)
	check(roots.root_count() == 2 and roots.admit(2, 0, 6, 0) == ChainLedger.REFUSED_RETIRED, "a retired root is refused")
	check(roots.admit(4, 0, 5, 0) == ChainLedger.ADMITTED, "retiring freed its storage for a new root")
	roots.retire(0)
	roots.retire(2)
	check(int(roots.diagnostics()["retired"]) == 1, "retire is idempotent; root 0 is ignored")
	for retired_id in range(10, 20):
		roots.retire(retired_id)
	check(int(roots.diagnostics()["retired"]) == 3 and roots.is_retirement_saturated()
		and bool(roots.diagnostics()["retirement_saturated"]),
		"the retired set stays bounded by max_roots and SATURATES instead of evicting")
	check(roots.admit(2, 0, 7, 0) == ChainLedger.REFUSED_RETIRED, "an earlier retirement is never evicted")
	check(roots.admit(12, 0, 5, 0) == ChainLedger.REFUSED_RETIREMENT_SATURATED
		and roots.admit(19, 0, 5, 0) == ChainLedger.REFUSED_RETIREMENT_SATURATED,
		"a retirement that could not be remembered still never resumes")
	check(roots.admit(99, 0, 5, 0) == ChainLedger.REFUSED_RETIREMENT_SATURATED and roots.root_count() == 3,
		"saturated: every untracked root is refused (fail closed)")
	check(roots.admit(1, 0, 6, 0) == ChainLedger.ADMITTED and roots.admit(1, 0, 6, 0) == ChainLedger.REFUSED_DUPLICATE,
		"a root still tracked keeps its own dedupe and budget")
	roots.clear()
	check(roots.root_count() == 0 and int(roots.diagnostics()["retired"]) == 0 and not roots.is_retirement_saturated()
		and roots.admit(2, 0, 6, 0) == ChainLedger.ADMITTED, "the EXPLICIT clear() drops roots, retirements and the saturation")
	# Retirement reproduction: retired roots never resurrect after the retirement
	# storage saturates, however often stale work is offered later.
	var saturated := ChainLedger.new(2, 32, 32, 2)
	check(saturated.open(1), "a fresh epoch 1")
	saturated.begin_step(1)
	check(saturated.admit(100, 0, 1, 1) == ChainLedger.ADMITTED and saturated.admit(101, 0, 1, 1) == ChainLedger.ADMITTED,
		"roots 100 and 101 spend real budget first")
	saturated.retire(100)
	saturated.retire(101)
	saturated.retire(102)
	check(saturated.is_retirement_saturated() and int(saturated.diagnostics()["retired"]) == 2,
		"the third retirement saturates the bounded set (2 remembered)")
	check(saturated.admit(100, 0, 300, 1) == ChainLedger.REFUSED_RETIRED, "repro: admit(100, 0, 300, epoch 1) is refused")
	var resurrected := 0
	for attempt in range(60):
		saturated.begin_step(2 + attempt)
		for root_id: int in [100, 101, 102]:
			if saturated.admit(root_id, attempt % 3, 400 + attempt, 1) == ChainLedger.ADMITTED:
				resurrected += 1
		saturated.retire(500 + attempt)
		# The same retired root offered with the OLD epoch 0 (stale work).
		if saturated.admit(100, 0, 1, 0) == ChainLedger.ADMITTED:
			resurrected += 1
	check(resurrected == 0, "60 steps of repeated (and stale-epoch) work never resume a retired root (%d)" % resurrected)
	check(saturated.root_count() == 0 and saturated.step_used() == 0 and int(saturated.diagnostics()["retired"]) == 2,
		"nothing was stored and the retired set stayed bounded")
	check(int(saturated.refusals_by_code.get(ChainLedger.REFUSED_STALE, 0)) == 60,
		"the older-epoch offers were refused as STALE")
	var neighbour := ChainLedger.new(2, 32, 32, 2)
	check(neighbour.open(1) and neighbour.admit(100, 0, 300, 1) == ChainLedger.ADMITTED,
		"another owner's ledger is independent of this saturation")
	check(saturated.open(2) and not saturated.is_retirement_saturated() and saturated.admit(100, 0, 300, 2) == ChainLedger.ADMITTED,
		"only an explicit NEW epoch starts over (root 100 is fresh in epoch 2)")
	# Epochs: close / open, stale work, no auto reopen.
	var epochs := ChainLedger.new()
	epochs.begin_step(1)
	check(epochs.admit(5, 0, 1, 0) == ChainLedger.ADMITTED, "epoch 0 admits")
	epochs.close()
	epochs.close()
	check(epochs.is_closed() and epochs.admit(5, 0, 2, 0) == ChainLedger.REFUSED_CLOSED, "close() refuses (idempotent)")
	epochs.begin_step(2)
	check(epochs.admit(6, 0, 1, 0) == ChainLedger.REFUSED_CLOSED, "a new step never reopens a closed ledger")
	check(not epochs.open(0) and epochs.is_closed(), "open() needs a strictly newer epoch")
	check(epochs.open(1) and not epochs.is_closed() and epochs.root_count() == 0 and epochs.epoch() == 1,
		"open(1): a new, empty epoch")
	epochs.begin_step(3)
	check(epochs.admit(5, 0, 1, 0) == ChainLedger.REFUSED_STALE and epochs.admit(5, 0, 1, 1) == ChainLedger.ADMITTED,
		"work of the old epoch is stale; the same root in the new epoch is fresh")
	# Provenance convenience: real roots and generations only.
	var shot := AttackContext.new(AttackContext.TEAM_PLAYER, 501, 1, DamageSource.PROJECTILE).get_hit_provenance()
	var child := shot.derive(CombatTeam.ENEMY, 601, DamageSource.NONE, &"", null, true) as HitProvenance
	var provenance_ledger := ChainLedger.new()
	provenance_ledger.begin_step(1)
	check(provenance_ledger.admit_provenance(child, 777, 0) == ChainLedger.ADMITTED
		and provenance_ledger.root_events(shot.chain_root_id) == 1, "a derived provenance is admitted under its root")
	check(provenance_ledger.admit_provenance(child, 777, 0) == ChainLedger.REFUSED_DUPLICATE, "the same chain victim twice is refused")
	check(provenance_ledger.admit_provenance(HitProvenance.legacy(DamageSource.MELEE) as HitProvenance, 778, 0)
		== ChainLedger.REFUSED_INVALID and provenance_ledger.admit_provenance(null, 778, 0) == ChainLedger.REFUSED_INVALID,
		"a legacy bridge (no root) or null is refused")
	var generation_five := child
	for depth in range(4):
		generation_five = generation_five.derive(CombatTeam.ENEMY, 610 + depth, DamageSource.NONE, &"", null, true) as HitProvenance
	check(generation_five.generation == 5 and provenance_ledger.admit_provenance(generation_five, 779, 0) == ChainLedger.REFUSED_GENERATION,
		"a fifth-generation event is refused")
	check(child.generation == 1 and shot.generation == 0, "admission never mutates a provenance")
	# Separate owners keep separate budgets.
	var owner_a := ChainLedger.new()
	var owner_b := ChainLedger.new()
	owner_a.begin_step(1)
	owner_b.begin_step(1)
	for victim in range(1, 40):
		owner_a.admit(1, 0, victim, 0)
	check(owner_a.step_used() == 32 and owner_b.admit(1, 0, 1, 0) == ChainLedger.ADMITTED,
		"one owner's exhausted step never starves another owner")
	var diagnostics := owner_a.diagnostics()
	diagnostics["admitted"] = 0
	check(int(owner_a.diagnostics()["admitted"]) == 32 and int(owner_a.refused) == 7, "diagnostics are copies; refusals counted")
	check(int(owner_a.refusals_by_code.get(ChainLedger.REFUSED_STEP_BUDGET, 0)) == 7, "refusals are counted by code")


# ---------------------------------------------------------------- sources --

func _strip_comments(text: String) -> String:
	# Executable code only (whole-line and trailing comments outside strings).
	var kept := PackedStringArray()
	for line: String in text.split("\n"):
		var quote := ""
		var cut := line.length()
		var index := 0
		while index < line.length():
			var character := line[index]
			if not quote.is_empty():
				if character == "\\":
					index += 2
					continue
				if character == quote:
					quote = ""
			elif character == "\"" or character == "'":
				quote = character
			elif character == "#":
				cut = index
				break
			index += 1
		kept.append(line.substr(0, cut))
	return "\n".join(kept)


func _test_sources() -> void:
	check(DamageSource.NONE == 0 and DamageSource.PROJECTILE == 1 and DamageSource.MELEE == 2 and DamageSource.PRIMARY_BLEED == 3
		and DamageSource.INHERITED_BLEED == 4 and DamageSource.IMPACT == 5 and DamageSource.POWDER_BLAST == 6
		and DamageSource.SHRAPNEL == 7 and DamageSource.BLOOD_TRAIL == 8 and DamageSource.ULTIMATE == 9
		and DamageSource.ULTIMATE_BURN == 10 and DamageSource.ULTIMATE_FIELD == 11 and DamageSource.PASSIVE == 12
		and DamageSource.PASSIVE_WEAPON == DamageSource.PASSIVE, "DamageSource kinds 0..12 are unchanged (no renumbering)")
	var attributed: Array = []
	for kind in range(-1, 16):
		if DamageSource.is_player_attributed(kind):
			attributed.append(kind)
	check(attributed.size() == 12 and int(attributed[0]) == 1 and int(attributed[11]) == 12,
		"the LIVE range predicate is unchanged (1..12)")
	var source_text := _strip_comments(FileAccess.get_file_as_string("res://scripts/combat/damage_source.gd"))
	var kinds := 0
	for line: String in source_text.split("\n"):
		if line.begins_with("const ") and line.contains(" := ") and not line.contains("preload") \
				and not line.contains("&\"") and not line.contains("PASSIVE_WEAPON"):
			kinds += 1
	check(kinds == 13, "no new DamageSource kind was added (13 constants, %d)" % kinds)
	for path: String in NEW_SCRIPTS:
		var code := _strip_comments(FileAccess.get_file_as_string(path))
		var pure := code.begins_with("extends RefCounted")
		for token in ["get_tree", "GameAudio", "GameProgress", "RunSession", "Node3D", "get_nodes_in_group", "add_child",
				"get_world_3d", "intersect_", "randf", "randi(", "Engine.", "_physics_process", "await "]:
			pure = pure and not code.contains(token)
		check(pure, "%s is a pure RefCounted model (no tree, scene query, autoload, RNG or step)" % path.get_file())
	var arena_code := _strip_comments(FileAccess.get_file_as_string("res://scripts/run/arena.gd"))
	var combat_code := _strip_comments(FileAccess.get_file_as_string("res://scripts/combat/combat_controller.gd"))
	# CHANGED CONTRACT (docs/ARCHITECTURE.md "Coin rewards"): the Arena now
	# reads exactly ONE answer of the policy live, `coin_drop_eligible` (the
	# Coin roll gate). Every other answer stays unwired, and the combat
	# controller still never reads the policy.
	check(arena_code.count("RewardEligibility.decide(") == 1 and arena_code.contains("\"coin_drop_eligible\"")
		and not combat_code.contains("reward_eligibility") and not combat_code.contains("RewardEligibility"),
		"the reward policy is live ONLY for the Arena's Coin drop decision")
	var other_answers := false
	for key: String in ["\"xp_and_drops\"", "\"kill_credit\"", "\"assist_credit\"", "\"weapon_procs\"", "\"soul_harvest\"",
			"\"bleed_spread\"", "\"powder_mark\"", "\"ultimate_charge\"", "\"coin_credit\"", "\"instigator_id\""]:
		other_answers = other_answers or arena_code.contains(key)
	check(not other_answers, "no other RewardEligibility answer (XP, credit, procs, charge, coin credit) is wired live")
	check(not arena_code.contains("chain_ledger") and not combat_code.contains("chain_ledger"),
		"no live chain mechanic uses the ledger in 4e")
	var autoloads := PackedStringArray()
	for entry: Dictionary in ProjectSettings.get_property_list():
		var key := String(entry["name"])
		if key.begins_with("autoload/"):
			autoloads.append(String(ProjectSettings.get_setting(key)))
	var any_new := false
	for path: String in NEW_SCRIPTS:
		for autoload: String in autoloads:
			any_new = any_new or autoload.contains(path.get_file())
	check(not autoloads.is_empty() and not any_new, "no new autoload (%d existing)" % autoloads.size())
	var enemy_code := _strip_comments(FileAccess.get_file_as_string("res://scripts/enemies/enemy.gd"))
	check(enemy_code.contains("func take_provenanced_hit") and enemy_code.contains("func take_attributed_hit")
		and enemy_code.contains("func take_hit"), "the receiver keeps take_hit / take_attributed_hit and adds the adapter")
	var bullet_code := _strip_comments(FileAccess.get_file_as_string("res://scripts/combat/bullet.gd"))
	check(bullet_code.contains("take_provenanced_hit(amount, context.get_hit_provenance())")
		and bullet_code.contains("take_attributed_hit(amount, DamageSource.PROJECTILE)"),
		"the bullet hands its frozen provenance to the receiver and keeps the old fallback")
