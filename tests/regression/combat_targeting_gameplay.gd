extends SceneTree

# ---------------------------------------------------------------------------
# COMBAT TARGETING GAMEPLAY (docs/ARCHITECTURE.md "Combat targeting and provenance"): the frozen
# provenance THROUGH the real game: real composed arenas, real SpawnDirector
# spawns, the real Player trigger (Player._perform_attack -> shot_requested ->
# CombatController.spawn_bullet), real bullet flights with real physics, the
# real Enemy accepted-hit / death transaction and the Arena's ONE kill
# pipeline. Headless. No primed timer and no synthetic positive: every
# killing-hit fact below comes from a bullet that actually flew and hit.
#
#   projectile  a real primary Gunslinger shot kills a Walker: the ONE frozen
#               DeathContext holds the real shooter id, the stable weapon key
#               (pistol), the attack key / trigger id and the flight's chain
#               root, already inside `defeated`; the live Arena pipeline is
#               unchanged (one kill, one direct weapon kill) and agrees with
#               the new eligibility model; the snapshot survives freeing the
#               victim
#   freed       a real bullet scene with a real trigger payload, configured
#               for a TEMPORARY Node3D shooter (a substitute actor, NOT the
#               original Player) that is FREED during the flight: the death
#               still names its id (never dereferenced). The original Player
#               flight surviving the destruction of the Player and Arena is a
#               separate, complementary control outside this suite.
#   rejected    zero / negative / NaN / INF damage, an ENEMY provenance (no
#               friendly fire), null / legacy / unknown provenances, a dead
#               target and a phase-protected (buried) Burrowing Scorpion never
#               damage and never replace the last accepted hit
#   unattributed  a real nonlethal player hit followed by an unattributed or
#               a legacy MELEE lethal hit: the death never inherits the
#               player's provenance; live rewards unchanged, NEW policy NONE /
#               LEGACY_PLAYER, explicit assist input
#   nested      a runtime test subclass re-enters the receiver from inside a
#               hit (direct take_hit inside a provenance transaction, a
#               provenance hit inside a legacy one) and `defeated` listeners
#               hit the corpse: the right lethal cause, exactly one context,
#               no stale staged state afterwards
#   removal     a body queued for deletion REFUSES a provenance offer (even a
#               lethal one): no damage, its last accepted hit unchanged, no
#               DeathContext, no notice, no kill; travel clean-up
#               (retirement) is no death
#
# Corpses are only read while still valid: every check on a dead body runs
# before the next await (the Arena frees corpses during later frames).
#   rewards     spawn exclusions (debug provenance) vs the live pipeline; an
#               EXPLICIT test-only causal chain from a real Bloated death
#               through a ChainLedger admission and an opt-in policy; the
#               default enemy policy still refuses enemy targets; a pure enemy
#               chain earns nothing in the NEW policy
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; below its
# minimum it fails as "FAIL: SECTION INCOMPLETE". Summary:
# "COMBAT TARGETING GAMEPLAY checks=N failures=M sections=K/7"; exit 1 on any
# failure or incomplete section.
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/combat_targeting_gameplay.gd
# Node-derived production scripts (enemy.gd, bullet.gd, the arena) reference
# autoloads and are reached at runtime only. GameInput, GameLocale, GameAudio
# and GameProgress debug persistence leases are taken BEFORE the first scene;
# the real settings / profile files are compared by SHA-256 at the end.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const RewardEligibility := preload("res://scripts/combat/reward_eligibility.gd")
const ChainLedger := preload("res://scripts/combat/chain_ledger.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BULLET_SCENE := "res://scenes/combat/bullet.tscn"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const ENEMY_SCRIPT := "res://scripts/enemies/enemy.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const GUNSLINGER := 0
const MAX_FLIGHT_STEPS := 90
# Burrowing Scorpion ScorpionState.TUNNEL (buried: can_take_damage() false).
const SCORPION_TUNNEL := 2
const SCORPION_SURFACE := 0
const SECTION_MINIMUMS := {"projectile": 21, "freed": 9, "rejected": 22, "unattributed": 15, "nested": 18,
	"removal": 12, "rewards": 18}
# A test-only runtime subclass: re-enters the receiver from inside a hit.
const REENTRY_SOURCE := "extends \"res://scripts/enemies/enemy.gd\"\n\n\nvar reentry: Callable = Callable()\nvar reentries: int = 0\n\n\nfunc _play_hit_feedback(lethal: bool, flash_color: Color = Color.WHITE) -> void:\n\tsuper(lethal, flash_color)\n\tif lethal or not reentry.is_valid():\n\t\treturn\n\tvar hook := reentry\n\treentry = Callable()\n\treentries += 1\n\thook.call(self)\n"

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var sections_complete := 0
var captured: Array = []
# instance id -> number of `defeated` notices
var notices := {}
# instance id -> the killing hit seen INSIDE `defeated` (or null)
var hit_in_notice := {}
var _reentry_script: GDScript = null
# Provenances handed to the nested hooks (test-owned values).
var _nested_provenance: HitProvenance = null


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("projectile")
	await _test_projectile()
	end_section()
	begin_section("freed")
	await _test_freed_source()
	end_section()
	begin_section("rejected")
	await _test_rejected()
	end_section()
	begin_section("unattributed")
	await _test_unattributed()
	end_section()
	begin_section("nested")
	await _test_nested()
	end_section()
	begin_section("removal")
	await _test_removal()
	end_section()
	begin_section("rewards")
	await _test_rewards()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("COMBAT TARGETING GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 4646)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	notices.clear()
	hit_in_notice.clear()
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0,
		provenance: StringName = DamageSource.PROVENANCE_REGULAR) -> Node3D:
	# The real director path (reward provenance stamp included); XP 0 so a kill
	# never opens a level-up modal. Pinned: no pursuit, physics stays real.
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"provenance": provenance}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.connect(&"defeated", _on_notice)
	return enemy


func pin(enemy: Node3D) -> void:
	# Without a player reference enemy.gd skips its motion step (no pursuit,
	# no attack AI); collisions and the hit layer stay real.
	enemy.set("player", null)
	enemy.set("knockback_velocity", Vector3.ZERO)


func _on_notice(enemy: Node3D) -> void:
	var id := enemy.get_instance_id()
	notices[id] = int(notices.get(id, 0)) + 1
	var context: DeathContext = enemy.call("get_death_context")
	hit_in_notice[id] = context.get_killing_hit() if context != null else null


func notice_count(id: int) -> int:
	return int(notices.get(id, 0))


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func fire_primary(arena: Node, direction: Vector3) -> Dictionary:
	# ONE real trigger through Player._perform_attack (the held-input path):
	# shot_requested -> CombatController.spawn_bullet. Returns the trigger's
	# payload and the bullet that spawn_bullet really added.
	captured.clear()
	var before: int = arena.combat.bullets_spawned
	arena.player.shot_requested.connect(capture)
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)
	arena.player.shot_requested.disconnect(capture)
	var bullet: Node3D = null
	var count: int = arena.bullets.get_child_count()
	if int(arena.combat.bullets_spawned) == before + 1 and count > 0:
		bullet = arena.bullets.get_child(count - 1) as Node3D
	var payload: AttackPayload = captured[0][0] if not captured.is_empty() else null
	return {"payload": payload, "bullet": bullet}


func wait_dead(enemy: Node3D, max_steps: int = MAX_FLIGHT_STEPS) -> bool:
	var waited := 0
	while waited < max_steps and is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
		await physics_frame
		waited += 1
	return is_instance_valid(enemy) and bool(enemy.get("is_dead"))


func wait_hit(enemy: Node3D, start_health: float, max_steps: int = MAX_FLIGHT_STEPS) -> bool:
	var waited := 0
	while waited < max_steps and is_instance_valid(enemy) and float(enemy.get("health")) >= start_health:
		await physics_frame
		waited += 1
	return is_instance_valid(enemy) and float(enemy.get("health")) < start_health


func aim(arena: Node, enemy: Node3D) -> Vector3:
	var hero: Node3D = arena.player
	var offset := enemy.global_position - hero.global_position
	offset.y = 0.0
	return offset.normalized()


func last_hit(enemy: Node3D) -> HitProvenance:
	return enemy.call("get_last_accepted_hit") as HitProvenance


func killing_hit(enemy: Node3D) -> HitProvenance:
	var context: DeathContext = enemy.call("get_death_context")
	return context.get_killing_hit() if context != null else null


func decide_for(enemy: Node3D, hit: HitProvenance, assist: bool = false) -> Dictionary:
	# The NEW eligibility model with the victim's REAL spawn facts.
	return RewardEligibility.decide(hit, DamageSource.is_reward_target(enemy), DamageSource.is_excluded_target(enemy),
		enemy.is_in_group(&"bosses"), assist)


func staged_clean(enemy: Node) -> bool:
	# No stale transaction state after every call returned.
	return int(enemy.get("_incoming_cause")) == DamageSource.NONE and enemy.get("_incoming_provenance") == null \
		and int(enemy.get("_staged_depth")) == 0 and int(enemy.get("_hit_depth")) == 0


func reentry_walker(arena: Node, offset: Vector3, health: float) -> Node3D:
	# A REAL enemy.gd body (enemy.tscn, Walker data) whose script is the
	# test-only REENTRY_SOURCE subclass; not tracked by the Arena.
	if _reentry_script == null:
		_reentry_script = GDScript.new()
		_reentry_script.source_code = REENTRY_SOURCE
		if _reentry_script.reload() != OK:
			_reentry_script = null
			return null
	var enemy := (load(ENEMY_SCENE) as PackedScene).instantiate() as CharacterBody3D
	enemy.set_script(_reentry_script)
	enemy.set("definition", load(WALKER) as EnemyDefinition)
	enemy.set("player", null)
	var hero: Node3D = arena.player
	arena.enemies.add_child(enemy)
	enemy.global_position = hero.global_position + offset
	enemy.set("max_health", health)
	enemy.set("health", health)
	enemy.set("movement_speed", 0.0)
	enemy.connect(&"defeated", _on_notice)
	return enemy


# ---------------------------------------------------------- projectile --

func _test_projectile() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var walker := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0))
	await physics(2)
	pin(walker)
	walker.set("health", 0.5)
	var id := walker.get_instance_id()
	var kills_before: int = arena.kill_count
	var direct_before: int = arena.direct_weapon_kills
	check(walker.call("get_death_context") == null and last_hit(walker) == null, "a fresh Walker: no death, no accepted hit")
	var shot := fire_primary(arena, aim(arena, walker))
	var bullet: Node3D = shot["bullet"]
	var payload: AttackPayload = shot["payload"]
	check(bullet != null and payload != null, "the real trigger spawned ONE real bullet")
	if bullet == null or payload == null:
		return
	var flight: AttackContext = bullet.get("context")
	var flight_hit := flight.get_hit_provenance()
	check(flight.describe().keys().size() == 8 and flight.is_friendly() and flight.damage_kind == DamageSource.PROJECTILE,
		"the bullet's frozen context is the unchanged PLAYER / PROJECTILE context")
	check(payload.weapon_key == &"pistol" and payload.weapon_key == HitProvenance.weapon_key_for(arena.player.weapon),
		"the Player stamped the stable weapon key of its weapon resource at the trigger")
	check(flight_hit.weapon_key == &"pistol" and flight_hit.attack_key == HitProvenance.ATTACK_PRIMARY_SHOT
		and flight_hit.attack_id == payload.attack_id and flight_hit.source_id == hero.get_instance_id(),
		"the flight carries weapon / attack key, the trigger id and the shooter id from capture time")
	var died: bool = await wait_dead(walker)
	check(died, "the real bullet killed the Walker")
	if not died:
		return
	var context: DeathContext = walker.call("get_death_context")
	var killing := killing_hit(walker)
	check(context != null and context.victim_id == id and context.cause == DamageSource.PROJECTILE
		and int(walker.get("death_cause")) == DamageSource.PROJECTILE, "ONE genuine death, PROJECTILE cause (unchanged)")
	check(killing == flight_hit, "the killing hit IS the flight's frozen provenance (same immutable value)")
	check(killing != null and killing.source_team == CombatTeam.PLAYER and killing.source_id == hero.get_instance_id()
		and killing.damage_kind == DamageSource.PROJECTILE, "killing hit: PLAYER team, the real shooter id, PROJECTILE")
	check(killing != null and killing.weapon_key == &"pistol" and killing.attack_key == &"primary_shot"
		and killing.attack_id == payload.attack_id, "killing hit: pistol / primary_shot / the real trigger id")
	check(killing != null and killing.flight_id == flight.flight_id and killing.chain_root_id == flight.flight_id
		and killing.generation == 0, "killing hit: the flight id is the chain root, generation 0")
	check(killing != null and killing.is_player_instigated() and killing.instigator_id == hero.get_instance_id()
		and not killing.legacy_bridge, "killing hit: the player is the explicit reward instigator")
	check(hit_in_notice.get(id) == killing and notice_count(id) == 1,
		"the killing hit was ALREADY frozen inside `defeated` (one notice)")
	check(last_hit(walker) == killing and int(walker.get("provenance_hits_accepted")) == 1
		and int(walker.get("provenance_offers_refused")) == 0, "the accepted lethal hit is the last accepted hit")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.direct_weapon_kills) == direct_before + 1,
		"the LIVE pipeline is unchanged: one kill, one direct weapon kill")
	var decision := decide_for(walker, killing)
	check(StringName(decision["kill_class"]) == RewardEligibility.CLASS_PLAYER and bool(decision["ultimate_charge"])
		and bool(decision["kill_credit"]) and bool(decision["coin_drop_eligible"]) and not bool(decision["coin_credit"]),
		"the NEW model agrees: a direct player kill, charge yes, future coin DROP only, no credit")
	check(bool(decision["ultimate_charge"]) == (int(arena.direct_weapon_kills) == direct_before + 1),
		"model Ultimate charge == live direct weapon classification")
	check(bool(decision["bleed_spread"]) == DamageSource.may_spread_bleed(context.cause)
		and bool(decision["powder_mark"]) == context.may_detonate_mark() and not bool(decision["soul_harvest"]),
		"model procs follow the unchanged DamageSource whitelists")
	check(staged_clean(walker), "no staged transaction state remains after the hit")
	# The snapshot outlives the victim.
	var described := context.describe_provenance()
	var keys := context.describe().keys()
	if is_instance_valid(walker):
		walker.free()
	check(not is_instance_valid(walker) and context.victim_id == id and killing.source_id == hero.get_instance_id()
		and killing.weapon_key == &"pistol", "the held context and killing hit stay readable after the victim is freed")
	check(context.describe_provenance() == described and context.describe().keys() == keys,
		"freeing the victim changes nothing in the frozen snapshot")
	await physics(2)


# ---------------------------------------------------------------- freed --

func _test_freed_source() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	# A real trigger payload (its own bullet is discarded before it flies).
	var shot := fire_primary(arena, Vector3.LEFT)
	var payload: AttackPayload = shot["payload"]
	for node: Node in arena.bullets.get_children():
		arena.bullets.remove_child(node)
		node.queue_free()
	check(payload != null and payload.weapon_key == &"pistol", "a real Gunslinger trigger payload")
	if payload == null:
		return
	var victim := spawn(arena, WALKER, Vector3(4.0, 0.0, -5.0))
	await physics(2)
	pin(victim)
	victim.set("health", 0.5)
	# A temporary shooter actor; the REAL bullet scene names it by id only.
	var shooter := Node3D.new()
	shooter.name = "TemporaryShooter"
	arena.add_child(shooter)
	var shooter_id := shooter.get_instance_id()
	# The real firing plane: the hero's feet + 0.9 m (Player shot height).
	var origin := Vector3(victim.global_position.x - 3.0, hero.global_position.y + 0.9, victim.global_position.z)
	var bullet := (load(BULLET_SCENE) as PackedScene).instantiate() as Node3D
	bullet.set("direction", Vector3.RIGHT)
	bullet.set("attack_origin", origin)
	bullet.call("configure", payload, false, shooter_id)
	arena.bullets.add_child(bullet)
	bullet.global_position = origin
	var flight: AttackContext = bullet.get("context")
	shooter.free()
	check(not is_instance_id_valid(shooter_id), "the shooter is freed while its bullet flies")
	var died: bool = await wait_dead(victim)
	check(died, "the bullet of the freed shooter still killed the Walker")
	var killing: HitProvenance = killing_hit(victim) if died else null
	check(killing != null and killing == flight.get_hit_provenance(), "the death froze that flight's provenance")
	check(killing != null and killing.source_id == shooter_id and killing.instigator_id == shooter_id,
		"the freed shooter is still named by id (source and instigator)")
	check(killing != null and killing.source_team == CombatTeam.PLAYER and killing.weapon_key == &"pistol"
		and killing.attack_id == payload.attack_id, "team, weapon key and trigger id survive the shooter")
	check(not is_instance_id_valid(killing.source_id) if killing != null else false,
		"nothing kept the shooter alive (value-only provenance)")
	check(died and int(victim.get("death_cause")) == DamageSource.PROJECTILE and notice_count(victim.get_instance_id()) == 1,
		"one ordinary PROJECTILE death")
	check(hero != null and killing != null and killing.source_id != hero.get_instance_id(),
		"the source is the real shooter, never re-derived from the player")
	await physics(2)


# ------------------------------------------------------------- rejected --

func _test_rejected() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var walker := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0), 50.0)
	var other := spawn(arena, WALKER, Vector3(6.0, 0.0, 6.0), 50.0)
	await physics(2)
	pin(walker)
	pin(other)
	var start := float(walker.get("health"))
	var shot := fire_primary(arena, aim(arena, walker))
	var bullet: Node3D = shot["bullet"]
	check(bullet != null, "a real bullet for the nonlethal hit")
	if bullet == null:
		return
	var flight_hit := (bullet.get("context") as AttackContext).get_hit_provenance()
	var landed: bool = await wait_hit(walker, start)
	check(landed, "the real bullet hit (nonlethal)")
	check(not bool(walker.get("is_dead")) and last_hit(walker) == flight_hit, "the accepted nonlethal hit is the last hit")
	var health := float(walker.get("health"))
	var accepted := int(walker.get("provenance_hits_accepted"))
	# Invalid damage: rejected by the unchanged guard, no metadata change.
	for amount: float in [0.0, -3.0, NAN, INF]:
		var result := bool(walker.call("take_provenanced_hit", amount, flight_hit))
		check(not result and is_equal_approx(float(walker.get("health")), health) and last_hit(walker) == flight_hit,
			"damage %s: refused, health and last hit unchanged" % str(amount))
	# An ENEMY attack provenance (another real Walker's id): no friendly fire.
	var enemy_hit := AttackContext.new(AttackContext.TEAM_ENEMY, other.get_instance_id(), 1, DamageSource.NONE, true,
		false).get_hit_provenance()
	var refused_before := int(walker.get("provenance_offers_refused"))
	check(not bool(walker.call("take_provenanced_hit", 50.0, enemy_hit)) and is_equal_approx(float(walker.get("health")), health)
		and last_hit(walker) == flight_hit, "an ENEMY provenance is refused: no damage, last hit unchanged")
	var enemy_projectile := HitProvenance.new(CombatTeam.ENEMY, other.get_instance_id(), DamageSource.PROJECTILE, &"",
		&"", 0, 0, CombatTeam.ENEMY, other.get_instance_id(), 7, 0)
	check(not bool(walker.call("take_provenanced_hit", 50.0, enemy_projectile))
		and is_equal_approx(float(walker.get("health")), health), "an ENEMY hit with a 'player' numeric kind is refused too")
	check(not bool(walker.call("take_provenanced_hit", 50.0, null)) and is_equal_approx(float(walker.get("health")), health),
		"a null provenance is refused (fail closed)")
	check(not bool(walker.call("take_provenanced_hit", 50.0, HitProvenance.legacy(DamageSource.PROJECTILE)))
		and is_equal_approx(float(walker.get("health")), health), "a legacy bridge is no identity and is refused")
	var unknown := HitProvenance.new(CombatTeam.UNKNOWN, 5, DamageSource.PROJECTILE)
	check(not bool(walker.call("take_provenanced_hit", 50.0, unknown)) and is_equal_approx(float(walker.get("health")), health),
		"an UNKNOWN-team provenance is refused")
	check(int(walker.get("provenance_offers_refused")) == refused_before + 5
		and int(walker.get("provenance_hits_accepted")) == accepted and last_hit(walker) == flight_hit,
		"five refused offers counted; nothing accepted; the last hit is still the real bullet")
	check(not bool(other.get("is_dead")) and is_equal_approx(float(other.get("health")), float(other.get("max_health"))),
		"the named enemy source was never touched")
	check(staged_clean(walker), "no staged state after the refusals")
	# A phase-protected target (a buried Burrowing Scorpion).
	var scorpion := spawn(arena, SCORPION, Vector3(0.0, 0.0, -7.0), 20.0)
	await physics(2)
	pin(scorpion)
	scorpion.set("state", SCORPION_TUNNEL)
	var scorpion_health := float(scorpion.get("health"))
	check(not bool(scorpion.call("can_take_damage")), "the buried Scorpion is phase protected")
	check(not bool(scorpion.call("take_provenanced_hit", 1.0, flight_hit)) and is_equal_approx(float(scorpion.get("health")),
		scorpion_health) and last_hit(scorpion) == null, "a protected target: no damage and NO last-hit record")
	check(not bool(scorpion.call("take_attributed_hit", 1.0, DamageSource.MELEE)) and last_hit(scorpion) == null,
		"a protected target refuses the legacy path as well")
	scorpion.set("state", SCORPION_SURFACE)
	check(bool(scorpion.call("can_take_damage")) and not bool(scorpion.call("take_provenanced_hit", 1.0, flight_hit))
		and float(scorpion.get("health")) < scorpion_health and last_hit(scorpion) == flight_hit,
		"surfaced again, the same offer is accepted and recorded")
	# A dead target refuses everything and keeps its killing hit.
	check(bool(walker.call("take_hit", 100000.0)), "an unattributed lethal hit kills the Walker")
	var killing := killing_hit(walker)
	check(not bool(walker.call("take_provenanced_hit", 5.0, flight_hit)) and last_hit(walker) == killing
		and killing_hit(walker) == killing, "a dead target refuses a later offer; last and killing hit unchanged")
	check(killing != null and killing.legacy_bridge and killing.damage_kind == DamageSource.NONE,
		"(the unattributed lethal hit is the legacy NONE bridge)")
	await physics(2)


# --------------------------------------------------------- unattributed --

func _test_unattributed() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var walker := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 20.0)
	await physics(2)
	pin(walker)
	var start := float(walker.get("health"))
	var shot := fire_primary(arena, aim(arena, walker))
	var bullet: Node3D = shot["bullet"]
	var landed := false
	if bullet != null:
		landed = await wait_hit(walker, start)
	check(landed, "a real nonlethal player hit landed")
	var player_hit := last_hit(walker)
	check(player_hit != null and player_hit.is_player_instigated() and player_hit.source_id == hero.get_instance_id(),
		"the last accepted hit is the player's")
	var kills_before: int = arena.kill_count
	var direct_before: int = arena.direct_weapon_kills
	# An unattributed lethal hit (hazard / debug / plain take_hit).
	check(bool(walker.call("take_hit", 100000.0)), "the unattributed hit kills")
	var killing := killing_hit(walker)
	check(killing != null and killing != player_hit and killing.legacy_bridge and killing.damage_kind == DamageSource.NONE,
		"the death is the unattributed bridge, NOT the earlier player's provenance")
	check(killing != null and killing.source_id == 0 and killing.source_team == CombatTeam.UNKNOWN
		and not killing.is_player_instigated() and not killing.has_weapon_key(), "no inherited shooter, team or weapon")
	check(int(walker.get("death_cause")) == DamageSource.NONE and (walker.call("get_death_context") as DeathContext).cause == DamageSource.NONE,
		"the legacy kind stays NONE")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.direct_weapon_kills) == direct_before,
		"LIVE pipeline unchanged: the unattributed death still counts as a kill, never as direct")
	check(StringName(decide_for(walker, killing)["kill_class"]) == RewardEligibility.CLASS_NONE
		and not bool(decide_for(walker, killing)["xp_and_drops"]), "the NEW model (not live): no player reward")
	var assist := decide_for(walker, killing, true)
	check(StringName(assist["kill_class"]) == RewardEligibility.CLASS_ASSIST and bool(assist["xp_and_drops"])
		and not bool(assist["kill_credit"]) and not bool(assist["ultimate_charge"]) and not bool(assist["coin_drop_eligible"]),
		"with the EXPLICIT assist input: assist XP / drops only")
	# The first transaction is checked NOW, while its corpse is still valid
	# (the Arena frees it during the awaits below; never touched again).
	check(is_instance_valid(walker) and staged_clean(walker), "no staged state remains on the first Walker")
	# A legacy MELEE lethal hit after a real player bullet.
	var second := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0), 20.0)
	await physics(2)
	pin(second)
	var second_start := float(second.get("health"))
	fire_primary(arena, aim(arena, second))
	var second_landed: bool = await wait_hit(second, second_start)
	check(second_landed, "a real nonlethal hit on the second Walker")
	var second_player := last_hit(second)
	check(bool(second.call("take_attributed_hit", 100000.0, DamageSource.MELEE)), "a legacy MELEE hit kills")
	var melee := killing_hit(second)
	check(melee != null and melee != second_player and melee.legacy_bridge and melee.damage_kind == DamageSource.MELEE
		and melee.legacy_player_family and melee.source_id == 0 and not melee.has_weapon_key(),
		"the legacy bridge keeps MELEE without inventing the shooter or a weapon")
	var legacy := decide_for(second, melee)
	check(StringName(legacy["kill_class"]) == RewardEligibility.CLASS_LEGACY_PLAYER and bool(legacy["soul_harvest"])
		and bool(legacy["ultimate_charge"]), "the legacy bridge mirrors today's melee rules")
	# No await since the MELEE death: the second corpse is still valid here.
	check(is_instance_valid(second) and staged_clean(second), "no staged state remains on the second Walker")
	await physics(2)


# --------------------------------------------------------------- nested --

func _nested_direct_lethal(enemy: Node) -> void:
	# Inside a provenance transaction: an unattributed DIRECT lethal hit.
	enemy.call("take_hit", 100000.0)


func _nested_provenance_lethal(enemy: Node) -> void:
	# Inside a legacy transaction: a provenance lethal hit.
	enemy.call("take_provenanced_hit", 100000.0, _nested_provenance)


func _nested_provenance_light(enemy: Node) -> void:
	enemy.call("take_provenanced_hit", 1.0, _nested_provenance)


func _corpse_rehit(enemy: Node3D) -> void:
	# A `defeated` listener that hits the corpse every way it can.
	enemy.call("take_provenanced_hit", 50.0, _nested_provenance)
	enemy.call("take_attributed_hit", 50.0, DamageSource.PROJECTILE)
	enemy.call("take_hit", 50.0)


func _test_nested() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var player_a := AttackContext.new(AttackContext.TEAM_PLAYER, hero.get_instance_id(), 101, DamageSource.PROJECTILE,
		false, false, &"pistol", HitProvenance.ATTACK_PRIMARY_SHOT).get_hit_provenance()
	var player_b := AttackContext.new(AttackContext.TEAM_PLAYER, hero.get_instance_id(), 102, DamageSource.PROJECTILE,
		false, false, &"pistol", HitProvenance.ATTACK_FOLLOW_UP_SHOT).get_hit_provenance()
	# 1. A DIRECT take_hit nested inside a provenance transaction.
	var first := reentry_walker(arena, Vector3(3.0, 0.0, 3.0), 20.0)
	check(first != null, "the test-only reentry subclass compiles and enters the arena")
	if first == null:
		return
	await physics(2)
	first.set("reentry", _nested_direct_lethal)
	var outer := bool(first.call("take_provenanced_hit", 1.0, player_a))
	var first_id := first.get_instance_id()
	check(int(first.get("reentries")) == 1 and bool(first.get("is_dead")), "the nested direct hit ran and killed")
	check(not outer, "the outer (nonlethal) offer reports no kill")
	var first_kill := killing_hit(first)
	check(first_kill != null and first_kill.legacy_bridge and first_kill.damage_kind == DamageSource.NONE
		and first_kill != player_a, "the lethal cause is the nested UNATTRIBUTED hit, not the outer provenance")
	check(int(first.get("death_cause")) == DamageSource.NONE, "the legacy kind is NONE (no inherited PROJECTILE)")
	check(notice_count(first_id) == 1 and hit_in_notice.get(first_id) == first_kill, "exactly one death notice and context")
	check(last_hit(first) == first_kill and staged_clean(first), "the newest accepted hit wins; no stale staged state")
	# 2. A provenance hit nested inside a LEGACY transaction.
	var second := reentry_walker(arena, Vector3(-3.0, 0.0, 3.0), 20.0)
	await physics(2)
	_nested_provenance = player_b
	second.set("reentry", _nested_provenance_lethal)
	var legacy_outer := bool(second.call("take_attributed_hit", 1.0, DamageSource.MELEE))
	var second_id := second.get_instance_id()
	check(not legacy_outer and bool(second.get("is_dead")) and int(second.get("reentries")) == 1,
		"the nested provenance hit killed inside the legacy MELEE call")
	var second_kill := killing_hit(second)
	check(second_kill == player_b and int(second.get("death_cause")) == DamageSource.PROJECTILE,
		"the lethal cause is the NESTED provenance (PROJECTILE), not the outer MELEE")
	check(notice_count(second_id) == 1 and staged_clean(second), "one notice; the outer call restored, nothing stale")
	# 3. A nonlethal nested provenance hit: the newest accepted hit wins, the
	#    outer transaction resumes untouched, the next lethal hit is its own.
	var third := reentry_walker(arena, Vector3(0.0, 0.0, -4.0), 20.0)
	await physics(2)
	_nested_provenance = player_b
	third.set("reentry", _nested_provenance_light)
	check(not bool(third.call("take_provenanced_hit", 1.0, player_a)) and int(third.get("reentries")) == 1,
		"outer and nested nonlethal hits both ran")
	check(last_hit(third) == player_b and is_equal_approx(float(third.get("health")), 18.0) and staged_clean(third),
		"both accepted (health 18), the nested one is the newest, nothing stale")
	check(bool(third.call("take_provenanced_hit", 100000.0, player_a)) and killing_hit(third) == player_a,
		"a later lethal hit freezes ITS provenance")
	# 4. `defeated` listeners hitting the corpse (death callbacks), through
	#    the Arena-tracked director path.
	var walker := spawn(arena, WALKER, Vector3(5.0, 0.0, -2.0))
	await physics(2)
	pin(walker)
	walker.set("health", 0.5)
	_nested_provenance = player_b
	walker.connect(&"defeated", _corpse_rehit)
	var kills_before: int = arena.kill_count
	check(bool(walker.call("take_provenanced_hit", 1.0, player_a)), "the provenance hit is lethal")
	var walker_id := walker.get_instance_id()
	var context: DeathContext = walker.call("get_death_context")
	check(context != null and context.get_killing_hit() == player_a and notice_count(walker_id) == 1,
		"one context with the lethal provenance despite the re-hitting listener")
	check(last_hit(walker) == player_a and int(walker.get("provenance_hits_accepted")) == 1,
		"corpse hits were never accepted (last hit unchanged)")
	check(int(arena.kill_count) == kills_before + 1 and staged_clean(walker), "one Arena kill; no stale staged state")
	check(walker.call("get_death_context") == context and context.cause == DamageSource.PROJECTILE,
		"the context was never replaced")
	await physics(2)


# -------------------------------------------------------------- removal --

func _test_removal() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var player_hit := AttackContext.new(AttackContext.TEAM_PLAYER, hero.get_instance_id(), 201, DamageSource.PROJECTILE,
		false, false, &"pistol", HitProvenance.ATTACK_PRIMARY_SHOT).get_hit_provenance()
	# 1. A body already queued for deletion (a removal in progress) REFUSES
	#    the new adapter's offer: no damage, no metadata change, no death.
	var queued := spawn(arena, WALKER, Vector3(4.0, 0.0, 4.0), 20.0)
	await physics(2)
	pin(queued)
	var queued_id := queued.get_instance_id()
	check(not bool(queued.call("take_provenanced_hit", 1.0, player_hit)) and last_hit(queued) == player_hit,
		"a genuine accepted provenance hit first (the last accepted hit)")
	var health := float(queued.get("health"))
	var accepted := int(queued.get("provenance_hits_accepted"))
	var kills_queued: int = arena.kill_count
	queued.queue_free()
	check(queued.is_queued_for_deletion(), "the body is queued for deletion")
	# A lethal amount with the SAME frozen hit: the removal must not become a death.
	check(not bool(queued.call("take_provenanced_hit", 99999.0, player_hit))
		and is_equal_approx(float(queued.get("health")), health), "the queued body refuses the offer: no damage")
	check(last_hit(queued) == player_hit and int(queued.get("provenance_hits_accepted")) == accepted,
		"the last accepted hit is unchanged (no legacy record replaces it)")
	check(queued.call("get_death_context") == null and not bool(queued.get("is_dead")),
		"no DeathContext and no death are manufactured")
	check(notice_count(queued_id) == 0 and int(arena.kill_count) == kills_queued,
		"no `defeated` notice and no kill (no procs or rewards follow)")
	check(int(queued.get("provenance_queued_refused")) == 1 and int(queued.get("provenance_offers_refused")) == 0,
		"counted as a queued refusal, separate from identity / policy refusals")
	check(staged_clean(queued), "no staged state after the refusal")
	await physics(2)
	# 2. Travel clean-up (retirement) after a real accepted hit: no death.
	var retired := spawn(arena, WALKER, Vector3(-4.0, 0.0, 4.0), 20.0)
	await physics(2)
	pin(retired)
	var retired_id := retired.get_instance_id()
	check(not bool(retired.call("take_provenanced_hit", 1.0, player_hit)) and last_hit(retired) == player_hit,
		"an accepted nonlethal provenance hit before the retirement")
	var kills_before: int = arena.kill_count
	arena.combat.clear_transient_actors(null)
	await physics(2)
	check(notice_count(retired_id) == 0 and int(arena.kill_count) == kills_before, "retirement: no `defeated`, no kill")
	check(not is_instance_valid(retired) or retired.call("get_death_context") == null,
		"retirement creates no DeathContext (removal is not death)")
	check(not is_instance_valid(retired) or not retired.is_inside_tree(), "the retired body left the arena")


# -------------------------------------------------------------- rewards --

func _test_rewards() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	# 1. Spawn exclusion: a DEBUG-provenance Walker killed by a real bullet.
	var debug_walker := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 1.0, DamageSource.PROVENANCE_DEBUG)
	await physics(2)
	pin(debug_walker)
	debug_walker.set("health", 0.5)
	var kills_before: int = arena.kill_count
	var direct_before: int = arena.direct_weapon_kills
	fire_primary(arena, aim(arena, debug_walker))
	var debug_died: bool = await wait_dead(debug_walker)
	check(debug_died, "the real bullet killed the debug Walker")
	if not debug_died:
		return
	var debug_kill := killing_hit(debug_walker)
	check(debug_kill != null and debug_kill.is_player_instigated() and debug_kill.weapon_key == &"pistol",
		"attribution is real: the player's pistol shot")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.direct_weapon_kills) == direct_before,
		"LIVE: an excluded victim counts as a kill but never as a direct (charge) kill")
	var excluded := decide_for(debug_walker, debug_kill)
	check(StringName(excluded["kill_class"]) == RewardEligibility.CLASS_PLAYER and not bool(excluded["ultimate_charge"])
		and not bool(excluded["coin_drop_eligible"]), "the NEW model keeps the exclusion: no charge, no coin drop")
	# 2. An EXPLICIT test-only causal chain from a real Bloated death.
	var bloated := spawn(arena, BLOATED, Vector3(-5.0, 0.0, 0.0))
	var target := spawn(arena, WALKER, Vector3(-5.0, 0.0, 6.0))
	var bystander := spawn(arena, WALKER, Vector3(5.0, 0.0, -6.0))
	await physics(2)
	pin(bloated)
	pin(target)
	pin(bystander)
	bloated.set("health", 0.5)
	target.set("health", 0.5)
	bystander.set("health", 0.5)
	fire_primary(arena, aim(arena, bloated))
	var bloated_died: bool = await wait_dead(bloated)
	check(bloated_died, "the real bullet killed the Bloated")
	var bloated_death: DeathContext = bloated.call("get_death_context") if bloated_died else null
	check(bloated_death != null and bloated_death.get_killing_hit() != null
		and bloated_death.get_killing_hit().is_player_instigated(), "the Bloated's death froze the player's shot")
	if bloated_death == null:
		return
	# Default enemy policy: the derived poison may NOT hurt another enemy.
	var default_poison := bloated_death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE, &"bloated_poison", null, true)
	check(default_poison != null and not bool(bystander.call("take_provenanced_hit", 5.0, default_poison))
		and not bool(bystander.get("is_dead")), "with the DEFAULT enemy policy the poison is refused (no friendly fire)")
	# An explicit opt-in policy (test only; no live producer uses one).
	var opt_in := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY) | CombatTeam.team_bit(CombatTeam.PLAYER),
		CombatTeam.EFFECT_DAMAGE, CombatTeam.EFFECT_DAMAGE)
	var poison := bloated_death.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE, &"bloated_poison", opt_in, true)
	check(poison != null and poison.source_team == CombatTeam.ENEMY and poison.source_id == bloated_death.victim_id
		and poison.generation == 1 and poison.chain_root_id == bloated_death.get_killing_hit().chain_root_id,
		"the derived poison: ENEMY-owned by the dead Bloated, generation 1, same chain root")
	check(bloated_death.get_killing_hit().generation == 0, "deriving left the frozen killing hit untouched")
	var ledger := ChainLedger.new()
	ledger.begin_step(Engine.get_physics_frames())
	check(ledger.admit_provenance(poison, target.get_instance_id(), 0) == ChainLedger.ADMITTED
		and ledger.admit_provenance(poison, target.get_instance_id(), 0) == ChainLedger.REFUSED_DUPLICATE,
		"the owner's ledger admits the chain event once")
	var chain_kills := int(arena.kill_count)
	var chain_direct := int(arena.direct_weapon_kills)
	var souls: int = arena.combat.soul_kills_reported
	check(bool(target.call("take_provenanced_hit", 5.0, poison)), "the opted-in poison kills the target Walker")
	var chain_kill := killing_hit(target)
	check(chain_kill == poison and int(target.get("death_cause")) == DamageSource.NONE,
		"the target's death froze the derived chain provenance (NONE kind)")
	var causal := decide_for(target, chain_kill)
	check(StringName(causal["kill_class"]) == RewardEligibility.CLASS_CAUSAL_CHAIN and bool(causal["kill_credit"])
		and bool(causal["xp_and_drops"]) and int(causal["instigator_id"]) == hero.get_instance_id(),
		"NEW model: a causal player chain (kill credit, XP / drops, the player instigator)")
	check(not bool(causal["weapon_procs"]) and not bool(causal["ultimate_charge"]) and not bool(causal["coin_drop_eligible"])
		and not bool(causal["coin_credit"]), "the poison is no player attack: no procs, no charge, no coins")
	check(int(arena.kill_count) == chain_kills + 1 and int(arena.direct_weapon_kills) == chain_direct
		and int(arena.combat.soul_kills_reported) == souls, "LIVE: one ordinary kill, no direct kill, no Soul Harvest")
	# 3. A pure enemy chain (no player cause) earns nothing in the new model.
	var boss_like := AttackContext.new(AttackContext.TEAM_ENEMY, bloated_death.victim_id, 9, DamageSource.NONE, true, false,
		&"", &"slam", opt_in).get_hit_provenance()
	var pure := boss_like.derive(CombatTeam.ENEMY, bloated_death.victim_id, DamageSource.NONE, &"", opt_in, true) as HitProvenance
	check(bool(bystander.call("take_provenanced_hit", 5.0, pure)), "a pure enemy chain kills the bystander (test opt-in)")
	var pure_kill := killing_hit(bystander)
	check(pure_kill == pure and not pure_kill.is_player_instigated()
		and StringName(decide_for(bystander, pure_kill)["kill_class"]) == RewardEligibility.CLASS_NONE,
		"NEW model: a pure enemy chain earns the player nothing (even though it targeted the player)")
	check(staged_clean(target) and staged_clean(bystander), "no staged state remains")
	await physics(2)
