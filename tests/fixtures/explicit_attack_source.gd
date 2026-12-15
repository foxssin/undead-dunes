extends Node3D

# ---------------------------------------------------------------------------
# ExplicitAttackSource (TEST FIXTURE ONLY, player health and damage; never exported, never used
# by gameplay code). A minimal hostile source for JUDGE-LEVEL checks (Oasis
# Ward, immunity order, Cures first, fatal outcomes) that need a stable
# INFECTING attack independent of geometry and time.
#
# WHY IT EXISTS
# Such checks once used a plain enemy body (a Bloated) as a "legacy contact
# infection source". Enemy bodies are now harmless on contact; the only
# sources the player judge accepts answer current_player_attack() with an
# EXPLICIT frozen AttackContext. This fixture answers exactly that, with a
# profile COPIED from real shipped data (by default the Bloated's death
# poison: 10 HP + infects), so the production judge
# (CombatController._try_contact_hit -> RunState.apply_player_hit) runs
# unchanged. It has no ledger (like an ACTIVE hazard field: the global
# immunity alone spaces repeated hits) and never expires.
# ---------------------------------------------------------------------------

const AttackContextScript := preload("res://scripts/combat/attack_context.gd")
const BLOATED := "res://data/enemies/bloated.tres"

var attack: AttackContextScript = null
var hits_committed: int = 0


func configure_from_hazard(definition: HazardDefinition) -> void:
	# The REAL data profile of a hazard definition (sanitized copy).
	var clean := (definition if definition != null else HazardDefinition.new()).sanitized()
	attack = AttackContextScript.new(AttackContextScript.TEAM_ENVIRONMENT, get_instance_id(), 0, 0, clean.infects,
		false, &"", clean.attack_key, null, clean.hp_damage)


func configure_bloated_poison() -> void:
	# The shipped Bloated death poison (10 HP + infects).
	configure_from_hazard((load(BLOATED) as EnemyDefinition).death_hazard)


func configure_profile(hp_damage: float, infects: bool, key: StringName) -> void:
	attack = AttackContextScript.new(AttackContextScript.TEAM_ENEMY, get_instance_id(), 0, 0, infects, false, &"",
		key, null, hp_damage)


func configure_from_melee(definition: EnemyDefinition) -> void:
	# The REAL shipped melee profile of an enemy definition (sanitized copy).
	var module: Resource = definition.melee_attack.call("sanitized") if definition != null and definition.melee_attack != null else null
	if module == null:
		attack = null
		return
	configure_profile(float(module.get(&"hp_damage")), bool(module.get(&"infects")), StringName(module.get(&"attack_key")))


func configure_from_pattern(pattern: BossAttackPattern) -> void:
	# The REAL shipped CHARGE profile of a boss pattern (sanitized copy).
	var clean := pattern.sanitized() if pattern != null else null
	if clean == null:
		attack = null
		return
	configure_profile(clean.hp_damage, clean.infects, clean.attack_key)


func current_player_attack() -> AttackContextScript:
	if attack == null or not attack.affects_player():
		return null
	return attack


func can_infect() -> bool:
	# Legacy "live hostile source" query used by older probes.
	return current_player_attack() != null


func commit_player_hit(_hit: AttackContextScript) -> void:
	hits_committed += 1
