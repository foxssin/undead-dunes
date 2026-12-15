extends SceneTree

# ---------------------------------------------------------------------------
# WEAPON DEATH GAMEPLAY (docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"): the weapon-dependent Walker deaths THROUGH the real game:
# real composed arenas, real SpawnDirector spawns (reward provenance stamps,
# track_enemy binding), the real Player trigger / bullet physics / scythe
# swing, the real Enemy hit and death transaction, the real CombatController
# renderer, the Arena's ONE kill pipeline and the real flow transitions.
# Headless (the renderer still writes its instance buffer through the arena's
# real camera; no image is judged here).
#
#   pistol       a real pistol bullet kills a Walker: frozen killing hit +
#                visual hint (same flight), PISTOL admitted BEFORE `defeated`
#                (a listener sees is_dead, the collision bits off and the record
#                already live), golden describe() keys, the capsule hidden (not
#                squashed) with the unchanged removal timing, exactly one kill /
#                proc claim / direct kill, the record survives the freed victim,
#                value-only records, pieces drawn, retirement after 0.8 s
#   shotgun      a real shotgun trigger with three pellets in contact: the ONE
#                lethal pellet's flight, exactly one admission / kill, 12 pieces
#   scythe       a real scythe swing: the legacy MELEE bridge kept (identity
#                UNKNOWN), the swing's frozen hint (saber, attack id, centre,
#                aim), SCYTHE along centre -> body, Soul Harvest counting
#                unchanged; a real Whirlwind kills a Walker BEHIND the player
#   attribution  non-lethal pistol hits followed by a lethal legacy NONE, a real
#                PRIMARY bleed tick, PASSIVE / ULTIMATE / ULTIMATE_BURN damage
#                all fall back (the visual attribution resets); zero / negative /
#                NaN / refused offers never overwrite; a queued body refuses; a
#                weapon swap during the flight never changes the bullet's own
#                PISTOL identity
#   callbacks    a `defeated` listener swapping the weapon, moving the corpse,
#                re-hitting it and re-emitting `defeated`: ONE record at the
#                frozen point; a freed substitute shooter's bullet; a freed
#                victim; a nested lethal hit on another Walker inside the
#                callback
#   boundary     (cancellation boundary) a real Walker in its NATURAL melee windup killed by
#                a real pistol bullet: inside the death's own cancellation
#                (the real warning sprite's visibility_changed, before
#                _on_death and `defeated`) the record is ALREADY admitted; a
#                clear there removes it for good; an elite flip there neither
#                removes a normal Walker's effect nor adds one to an elite;
#                one kill / proc claim each; every listener disconnected
#   credit       enemy-interaction routes unchanged: assist / causal / pure-enemy poison kills of
#                Walkers keep their routes and counters and fall back
#   scope        every out-of-scope family (Runner, Tank, Bloated, Scarab,
#                Jackal, Vulture, Scorpion, elite Walker, cure-carrier Walker,
#                Dune Abomination, Thirsting Saint, Gravebound Pursuer) falls
#                back with the SAME accepted lethal transaction that selects
#                PISTOL for a normal Walker (two positive controls)
#   lifecycle    pause and an upgrade freeze the ages (no catch-up), travel
#                entry clears at once and refuses during AREA_TRAVEL, RESULT and
#                the secured finale clear and close, a clear inside `defeated`
#                drops the new record for good, teardown frees the renderer
#   removal      distance cleanup, the area clean-up and a hand-emitted fake
#                `defeated` never start an effect (no context, no admission)
#   density240   240 real Walker deaths by real scythe swings in 40-death
#                frames: every death admitted once, bounds (32 / 256) held,
#                oldest eviction only, 240 kills and proc claims, CPU measured
#                (information only, no FPS claim)
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails as
# "FAIL: SECTION INCOMPLETE". Every minimum equals the section's full,
# unconditional check count (counted from the code; the
# sections sum to 150, plus the one teardown check = 151).
# Summary: "WEAPON DEATH GAMEPLAY checks=N failures=M sections=K/11"; exit 1
# on any failure or incomplete section. Four debug persistence leases; the
# real settings / profile files are compared by SHA-256 at the end.
# Polling predicates (until / until_dead) capture instance IDs, never a node
# the real engine may free meanwhile (no freed lambda capture).
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --fixed-fps 60 --script res://tests/regression/weapon_death_gameplay.gd
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const PursuerFixture := preload("res://tests/support/pursuer_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BULLET_SCENE := "res://scenes/combat/bullet.tscn"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const SHOTGUN_RES := "res://data/weapons/shotgun.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_AREA_TRAVEL := 6
const B_APPROACH := 1
const LETHAL := 1.0e7
const STEP := 1.0 / 60.0
# The melee clock's WINDUP phase (scripts/enemies/ai/attack_phase.gd).
const P_WINDUP := 1
# Cancellation-boundary listener modes (see _test_boundary).
const BOUNDARY_OBSERVE := 0
const BOUNDARY_CLEAR := 1
const BOUNDARY_PROMOTE := 2
const BOUNDARY_DEMOTE := 3
const SECTION_MINIMUMS := {"pistol": 18, "shotgun": 7, "scythe": 11, "attribution": 13, "callbacks": 12, "boundary": 14,
	"credit": 9, "scope": 27, "lifecycle": 21, "removal": 6, "density240": 12}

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
# The frozen killing hit / visual hint of a REAL pistol bullet kill (scope
# and lifecycle reuse them through the SAME accepted lethal transaction).
var _real_hit: HitProvenance = null
var _real_hint: DeathVisualHint = null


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
	for entry: Array in [["pistol", _test_pistol], ["shotgun", _test_shotgun], ["scythe", _test_scythe],
			["attribution", _test_attribution], ["callbacks", _test_callbacks], ["boundary", _test_boundary],
			["credit", _test_credit],
			["scope", _test_scope], ["lifecycle", _test_lifecycle], ["removal", _test_removal],
			["density240", _test_density240]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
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
	print("WEAPON DEATH GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func new_arena(character_index: int, mode: int = MODE_ENDLESS) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9393)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, extra: Dictionary = {}) -> Node3D:
	# The real director path (track_enemy binds the renderer); pinned: no
	# pursuit, no attack AI. XP 0, so no shard can open a level-up mid-test.
	var modifiers := {"health_multiplier": health_multiplier, "xp_reward": 0, "provenance": DamageSource.PROVENANCE_REGULAR}
	for key: Variant in extra:
		modifiers[key] = extra[key]
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), modifiers, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
		enemy.set("knockback_velocity", Vector3.ZERO)
	return enemy


func fx_of(arena: Node) -> Node3D:
	return arena.combat.weapon_death_fx as Node3D


func fxi(arena: Node, property: String) -> int:
	return int(fx_of(arena).get(property))


func live(arena: Node) -> int:
	return int(fx_of(arena).call(&"live_count"))


func records(arena: Node) -> Array:
	return fx_of(arena).call(&"records") as Array


func alive(enemy: Variant) -> bool:
	return is_instance_valid(enemy) and not bool((enemy as Object).get("is_dead"))


func alive_id(enemy_id: int) -> bool:
	# alive() through an instance ID: a polling predicate holds only the id, so
	# no closure ever owns a node the real engine frees meanwhile (no freed lambda capture).
	var node: Object = instance_from_id(enemy_id) if enemy_id != 0 else null
	return node != null and not bool(node.get("is_dead"))


func melee_phase_of(enemy_id: int) -> int:
	# The real melee clock phase of a live body (-1 when gone), by id only.
	var node: Object = instance_from_id(enemy_id) if enemy_id != 0 else null
	var clock: Object = node.get("melee_phase") if node != null else null
	return int(clock.get("phase")) if clock != null else -1


func until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await physics_frame
	return bool(condition.call())


func aim(arena: Node, enemy: Node3D) -> Vector3:
	var offset: Vector3 = enemy.global_position - (arena.player as Node3D).global_position
	offset.y = 0.0
	return offset.normalized()


func attack(arena: Node, direction: Vector3) -> void:
	# The real Player trigger / swing (the suites' established cooldown reset).
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func shoot_dead(arena: Node, enemy: Node3D, max_steps: int = 60) -> bool:
	attack(arena, aim(arena, enemy))
	return await until_dead(enemy, max_steps)


func until_dead(enemy: Node3D, max_steps: int) -> bool:
	# Polls `not alive` through the instance ID only (see alive_id): the real
	# engine may free the body while the predicate is still referenced.
	var enemy_id := enemy.get_instance_id() if enemy != null else 0
	return await until(func() -> bool: return not alive_id(enemy_id), max_steps)


func has_visual_id(enemy_id: int) -> bool:
	# get_last_accepted_visual() != null through an instance ID (a freed or
	# unknown body answers false, never a freed-capture error).
	var node: Object = instance_from_id(enemy_id) if enemy_id != 0 else null
	return node != null and node.call(&"get_last_accepted_visual") != null


func until_visual(enemy: Node3D, max_steps: int) -> bool:
	# Waits for a real (non-lethal) weapon hit to be recorded. Like until_dead,
	# the predicate holds only the instance ID (no freed lambda capture), so even an
	# unexpected kill + real free during the wait cannot error the closure.
	var enemy_id := enemy.get_instance_id() if enemy != null else 0
	return await until(func() -> bool: return has_visual_id(enemy_id), max_steps)


func context_of(enemy: Variant) -> DeathContext:
	if not is_instance_valid(enemy):
		return null
	return (enemy as Object).call(&"get_death_context") as DeathContext


func profile_of(enemy: Variant) -> int:
	return int((enemy as Object).get("weapon_death_profile")) if is_instance_valid(enemy) else -1


func presented(enemy: Variant) -> bool:
	return is_instance_valid(enemy) and bool((enemy as Object).get("weapon_death_presented"))


func plain_records(arena: Node) -> bool:
	for entry: Dictionary in records(arena):
		for key: Variant in entry:
			if typeof(entry[key]) == TYPE_OBJECT:
				return false
	return true


func open_upgrade(arena: Node) -> void:
	arena.run_state.grant_bonus_level()
	arena.check_level_up()


func close_upgrade(arena: Node) -> void:
	var guard := 0
	while int(arena.flow_state) == FLOW_UPGRADE and guard < 6:
		guard += 1
		arena.level_ups.choose(arena.level_ups.current_offer[0])
		await frames(3)


func capture_real_pistol(arena: Node, offset: Vector3) -> bool:
	# A REAL pistol bullet kill whose frozen killing hit / hint later suites
	# reuse for the SAME accepted transaction on other bodies.
	var walker := spawn(arena, WALKER, offset)
	await physics(2)
	if not await shoot_dead(arena, walker):
		return false
	var context := context_of(walker)
	_real_hit = context.get_killing_hit() if context != null else null
	_real_hint = context.get_visual_hint() if context != null else null
	return _real_hit != null and _real_hint != null and profile_of(walker) == Profiles.PISTOL


# ---------------------------------------------------------------- pistol --

func _test_pistol() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var walker := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.0))
	await physics(2)
	var observed := {}
	walker.defeated.connect(func(enemy: Node3D) -> void:
		observed["dead"] = bool(enemy.get("is_dead"))
		observed["layer"] = int(enemy.get("collision_layer"))
		observed["mask"] = int(enemy.get("collision_mask"))
		observed["live"] = live(arena)
		observed["presented"] = bool(enemy.get("weapon_death_presented"))
		observed["keys"] = (enemy.call(&"get_death_context") as DeathContext).describe().keys())
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var direct_before: int = arena.direct_weapon_kills
	var admitted_before := fxi(arena, "admitted")
	var direction := aim(arena, walker)
	check(await shoot_dead(arena, walker), "a real pistol bullet killed the Walker")
	var context := context_of(walker)
	var hit := context.get_killing_hit() if context != null else null
	var hint := context.get_visual_hint() if context != null else null
	check(hit != null and hit.is_player_source() and hit.weapon_key == &"pistol" and hit.attack_key == &"primary_shot",
		"the frozen killing hit is the player's pistol primary shot")
	check(hint != null and hit != null and hint.weapon_key == &"pistol" and hint.flight_id == hit.flight_id
		and hint.attack_id == hit.attack_id and hint.direction.dot(direction) > 0.99,
		"the frozen visual hint is THAT bullet's (same flight, its travel direction)")
	check(profile_of(walker) == Profiles.PISTOL and presented(walker), "PISTOL selected and admitted")
	var record: Dictionary = records(arena)[0] if live(arena) == 1 else {}
	check(fxi(arena, "admitted") == admitted_before + 1 and live(arena) == 1
		and int((fx_of(arena).get("admitted_by_profile") as Dictionary)[Profiles.PISTOL]) == 1, "exactly one PISTOL record")
	check(not record.is_empty() and context != null and record["point"] == context.position
		and (record["direction"] as Vector3).dot(direction) > 0.99 and int(record["victim_id"]) == walker.get_instance_id(),
		"the record holds the frozen death point, direction and victim id")
	check(bool(observed.get("dead", false)) and int(observed.get("layer", -1)) == 0 and int(observed.get("mask", -1)) == 0,
		"inside `defeated` the body is dead with every collision bit off (before any animation)")
	check(int(observed.get("live", 0)) == 1 and bool(observed.get("presented", false)),
		"the presentation was admitted BEFORE `defeated`")
	var keys: Array = observed.get("keys", [])
	keys.sort()
	check(keys == ["cause", "definition_id", "frozen", "position", "victim_id"], "describe() keeps its golden keys")
	var body: Node3D = walker.get("visual_root") if is_instance_valid(walker) else null
	check(body != null and not body.visible and body.scale.is_equal_approx(Vector3.ONE),
		"the capsule is hidden, never squashed (no duplicate death)")
	var shadow: Node3D = walker.get("ground_shadow") if is_instance_valid(walker) else null
	check(shadow == null or not shadow.visible, "its ground shadow is hidden too")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.combat.death_procs_handled) == procs_before + 1
		and int(arena.direct_weapon_kills) == direct_before + 1, "exactly one kill, one proc claim, one direct kill")
	# No freed lambda capture: the predicate holds the instance ID, never the node the real
	# engine is about to free (no freed lambda capture); the free is the real one.
	var walker_id := walker.get_instance_id()
	var freed := await until(func() -> bool: return not is_instance_id_valid(walker_id), 12)
	check(freed and live(arena) == 1, "the body is freed on its usual schedule; the record outlives it")
	check(records(arena).size() == 1 and records(arena)[0]["point"] == record.get("point"), "the record is unchanged after the free")
	check(plain_records(arena), "records hold plain values only (no node / provenance)")
	fx_of(arena).call(&"refresh")
	var drawn := fxi(arena, "drawn_pieces")
	check(drawn > 0 and drawn <= Profiles.piece_count(Profiles.PISTOL), "the real camera draws its pieces (%d)" % drawn)
	var retired_before := fxi(arena, "retired")
	await physics(52)
	check(live(arena) == 0 and fxi(arena, "retired") == retired_before + 1, "it retires after its 0.8 active seconds")
	check(fx_of(arena).get_child_count() == 1, "the renderer still owns exactly one view node")


# --------------------------------------------------------------- shotgun --

func _test_shotgun() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER)
	# 1.2 m ahead: the walker's body subtends +-22 degrees, so three of the five
	# pellets reach it in the SAME step; the first kills it.
	var walker := spawn(arena, WALKER, Vector3(1.2, 0.0, 0.0))
	await physics(2)
	var offers_before := fxi(arena, "offers")
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var hits_before: int = arena.combat.direct_hits
	check(await shoot_dead(arena, walker, 30), "a real shotgun trigger killed the Walker")
	var context := context_of(walker)
	var hit := context.get_killing_hit() if context != null else null
	var hint := context.get_visual_hint() if context != null else null
	check(hit != null and hit.is_player_source() and hit.weapon_key == &"shotgun" and hit.attack_key == &"primary_shot",
		"the killing hit is a shotgun pellet")
	check(hint != null and hit != null and hint.flight_id == hit.flight_id and hint.weapon_key == &"shotgun",
		"the hint is the LETHAL pellet's own")
	check(profile_of(walker) == Profiles.SHOTGUN and presented(walker), "SHOTGUN selected and admitted")
	check(fxi(arena, "offers") == offers_before + 1 and int(arena.combat.direct_hits) >= hits_before + 1,
		"several pellets in contact: exactly ONE admission")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.combat.death_procs_handled) == procs_before + 1,
		"exactly one kill and one proc claim")
	check(live(arena) == 1 and int(records(arena)[0]["pieces"]) == 12, "the shotgun record reserves its 12 pieces")


# ---------------------------------------------------------------- scythe --

func _test_scythe() -> void:
	var arena: Node = await new_arena(REAPER)
	var hero: Node3D = arena.player
	var walker := spawn(arena, WALKER, Vector3(2.0, 0.0, 0.6))
	await physics(2)
	var centre := Vector3(hero.global_position.x, 0.0, hero.global_position.z)
	var direction := aim(arena, walker)
	var soul_before: int = arena.combat.soul_kills_reported
	var hints_before: int = arena.combat.melee_visual_hints
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	attack(arena, direction)
	check(not alive(walker), "one real scythe swing killed the Walker (synchronously)")
	var context := context_of(walker)
	var hit := context.get_killing_hit() if context != null else null
	var hint := context.get_visual_hint() if context != null else null
	check(hit != null and hit.legacy_bridge and hit.legacy_player_family and not hit.has_weapon_key()
		and hit.damage_kind == DamageSource.MELEE, "the killing hit stays the legacy MELEE bridge (identity UNKNOWN, 4e rule)")
	check(hint != null and hint.weapon_key == &"saber" and hint.attack_key == DeathVisualHint.ATTACK_SCYTHE_SWING
		and hint.attack_id > 0 and hint.has_origin and hint.origin.is_equal_approx(centre) and hint.direction.dot(direction) > 0.999,
		"the swing froze weapon, attack id, centre and aim")
	check(profile_of(walker) == Profiles.SCYTHE and presented(walker), "SCYTHE selected and admitted")
	var radial := (walker.global_position - hero.global_position) if is_instance_valid(walker) else Vector3.ZERO
	radial.y = 0.0
	check(live(arena) == 1 and (records(arena)[0]["direction"] as Vector3).dot(radial.normalized()) > 0.999,
		"the split is thrown along swing centre -> body")
	check(int(arena.combat.soul_kills_reported) == soul_before + 1, "Soul Harvest still counts the MELEE kill once")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.combat.death_procs_handled) == procs_before + 1,
		"exactly one kill and one proc claim")
	check(int(arena.combat.melee_visual_hints) == hints_before + 1, "one frozen hint per real swing")
	await physics(8)
	var player: Node = arena.player
	var granted := bool(player.call("apply_upgrade", &"wide_sweep")) and bool(player.call("apply_upgrade", &"whirlwind"))
	check(granted, "a legal Wide Sweep -> Whirlwind build")
	var every: int = (player.call("get_stats") as WeaponStats).whirlwind_every
	player.set("swing_counter", maxi(every - 1, 0))
	var behind := spawn(arena, WALKER, Vector3(-1.8, 0.0, 0.0))
	await physics(2)
	attack(arena, Vector3.RIGHT)
	var whirl_hint := context_of(behind).get_visual_hint() if not alive(behind) and context_of(behind) != null else null
	check(not alive(behind) and profile_of(behind) == Profiles.SCYTHE and whirl_hint != null
		and whirl_hint.attack_key == DeathVisualHint.ATTACK_SCYTHE_WHIRLWIND, "a real Whirlwind killed a Walker BEHIND: SCYTHE")
	check(int(arena.combat.melee_visual_hints) == hints_before + 2, "the Whirlwind froze its own hint")


# ----------------------------------------------------------- attribution --

func _test_attribution() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var offers_before := fxi(arena, "offers")
	# (a) non-lethal pistol hit, then a lethal legacy NONE (hazard / debug).
	var first := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.0), 3.0)
	await physics(2)
	attack(arena, aim(arena, first))
	await until_visual(first, 30)
	var earlier := first.call(&"get_last_accepted_visual") as DeathVisualHint
	check(alive(first) and earlier != null and earlier.weapon_key == &"pistol", "a non-lethal pistol hit is recorded")
	first.call(&"take_hit", LETHAL)
	var first_context := context_of(first)
	check(not alive(first) and profile_of(first) == Profiles.NONE and not presented(first)
		and first_context.get_visual_hint() == null and first_context.cause == DamageSource.NONE,
		"a later lethal legacy NONE hit resets the attribution: fallback")
	await physics(2)
	var squash: Node3D = first.get("visual_root") if is_instance_valid(first) else null
	check(squash == null or (squash.visible and squash.scale.y < 1.0), "the fallback keeps the original squash")
	# (b) non-lethal pistol hit, then a REAL primary bleed tick kills.
	var bleeding := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 3.0)
	await physics(2)
	attack(arena, aim(arena, bleeding))
	await until_visual(bleeding, 30)
	bleeding.call(&"apply_bleed", LETHAL, 0.5, 1)
	check(await until_dead(bleeding, 60), "a real bleed tick killed the shot Walker")
	check(context_of(bleeding) != null and context_of(bleeding).cause == DamageSource.PRIMARY_BLEED
		and profile_of(bleeding) == Profiles.NONE, "a bleed death falls back")
	# (c) passive / Ultimate / burn after a real non-lethal pistol hit.
	var kinds := [DamageSource.PASSIVE, DamageSource.ULTIMATE, DamageSource.ULTIMATE_BURN]
	for index in range(kinds.size()):
		var target := spawn(arena, WALKER, Vector3(-4.0, 0.0, -2.0 + 2.0 * float(index)), 3.0)
		await physics(2)
		attack(arena, aim(arena, target))
		await until_visual(target, 30)
		target.call(&"take_attributed_hit", LETHAL, int(kinds[index]))
		check(not alive(target) and profile_of(target) == Profiles.NONE and not presented(target),
			"a lethal kind %d after a pistol hit falls back" % int(kinds[index]))
	# (d) refused / zero / negative / NaN offers never overwrite the real hit.
	var guarded := spawn(arena, WALKER, Vector3(3.0, 0.0, 3.0), 3.0)
	await physics(2)
	attack(arena, aim(arena, guarded))
	await until_visual(guarded, 30)
	var kept := guarded.call(&"get_last_accepted_visual") as DeathVisualHint
	var kept_hit := guarded.call(&"get_last_accepted_hit") as HitProvenance
	guarded.call(&"take_hit", 0.0)
	guarded.call(&"take_hit", -5.0)
	guarded.call(&"take_hit", NAN)
	guarded.call(&"take_provenanced_hit", 10.0, null)
	var enemy_owned := AttackContext.new(AttackContext.TEAM_ENEMY, 999, 1, DamageSource.PROJECTILE, false, false, &"pistol",
		&"primary_shot")
	guarded.call(&"take_provenanced_hit", 10.0, enemy_owned.get_hit_provenance(),
		DeathVisualHint.for_projectile(enemy_owned.get_hit_provenance(), Vector3.RIGHT))
	check(guarded.call(&"get_last_accepted_visual") == kept and guarded.call(&"get_last_accepted_hit") == kept_hit,
		"zero / negative / NaN / refused offers never overwrite the accepted hit")
	guarded.set("health", 1.0)
	check(await shoot_dead(arena, guarded) and profile_of(guarded) == Profiles.PISTOL
		and context_of(guarded).get_visual_hint().flight_id != kept.flight_id, "the NEXT lethal bullet decides with its own flight")
	# (e) a body queued for deletion refuses even a real lethal offer.
	var queued := spawn(arena, WALKER, Vector3(-3.0, 0.0, 3.0))
	await physics(2)
	var admitted_before := fxi(arena, "admitted")
	var offer := AttackContext.new(AttackContext.TEAM_PLAYER, (arena.player as Node).get_instance_id(), 77,
		DamageSource.PROJECTILE, false, false, &"pistol", &"primary_shot")
	queued.queue_free()
	check(not bool(queued.call(&"take_provenanced_hit", LETHAL, offer.get_hit_provenance(),
		DeathVisualHint.for_projectile(offer.get_hit_provenance(), Vector3.RIGHT))) and fxi(arena, "admitted") == admitted_before
		and not bool(queued.get("is_dead")), "a queued body refuses the offer: no death, no admission")
	# (f) a weapon swap while the bullet flies never changes its identity.
	var far := spawn(arena, WALKER, Vector3(0.0, 0.0, -9.0))
	await physics(2)
	var hero: Node = arena.player
	var weapon: Resource = hero.get("weapon")
	attack(arena, aim(arena, far))
	hero.set("weapon", load(SHOTGUN_RES))
	var died := await until_dead(far, 60)
	hero.set("weapon", weapon)
	check(died and profile_of(far) == Profiles.PISTOL, "the bullet keeps its OWN pistol identity after a weapon swap")
	check(fxi(arena, "offers") - offers_before == 2, "only the two genuine pistol kills reached the renderer")


# ------------------------------------------------------------- callbacks --

func _test_callbacks() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var walker := spawn(arena, WALKER, Vector3(4.0, 0.0, 1.0))
	await physics(2)
	var hero: Node = arena.player
	var weapon: Resource = hero.get("weapon")
	# One-shot hostile listener (its own replayed notice re-enters it once and
	# returns at once).
	var state := {"calls": 0, "refused": 0}
	walker.defeated.connect(func(enemy: Node3D) -> void:
		state["calls"] = int(state["calls"]) + 1
		if int(state["calls"]) > 1:
			return
		hero.set("weapon", load(SHOTGUN_RES))
		enemy.global_position += Vector3(10.0, 0.0, 10.0)
		var death := enemy.call(&"get_death_context") as DeathContext
		if not bool(enemy.call(&"take_provenanced_hit", LETHAL, death.get_killing_hit(), death.get_visual_hint())):
			state["refused"] = int(state["refused"]) + 1
		if not bool(enemy.call(&"take_attributed_hit", LETHAL, DamageSource.PROJECTILE)):
			state["refused"] = int(state["refused"]) + 1
		enemy.defeated.emit(enemy))
	var offers_before := fxi(arena, "offers")
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	check(await shoot_dead(arena, walker), "a real pistol kill with a hostile `defeated` listener")
	hero.set("weapon", weapon)
	var context := context_of(walker)
	check(fxi(arena, "offers") == offers_before + 1 and live(arena) == 1, "re-hits and a replayed notice: ONE admission")
	var moved_away := not is_instance_valid(walker) \
		or not (records(arena)[0]["point"] as Vector3).is_equal_approx(walker.global_position)
	check(context != null and records(arena)[0]["point"] == context.position and moved_away,
		"the record keeps the FROZEN point, not the moved corpse")
	check(int(records(arena)[0]["profile"]) == Profiles.PISTOL, "the weapon swap inside the callback changes nothing")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.combat.death_procs_handled) == procs_before + 1,
		"one kill and one proc claim despite the replayed notice")
	check(int(state["refused"]) == 2 and int(state["calls"]) == 2, "both corpse re-hits were refused (one replay)")
	check(hero.get("weapon") == weapon, "the player's weapon is restored")
	# A freed substitute shooter (as staged in combat_targeting_gameplay.gd): its REAL bullet still decides.
	var victim := spawn(arena, WALKER, Vector3(4.0, 0.0, -5.0))
	await physics(2)
	var shooter := Node3D.new()
	arena.add_child(shooter)
	var shooter_id := shooter.get_instance_id()
	var payload := AttackPayload.from_stats((hero.get("upgrades") as UpgradeState).get_stats())
	payload.attack_id = 9001
	payload.weapon_key = &"pistol"
	var origin := Vector3(victim.global_position.x - 3.0, (hero as Node3D).global_position.y + 0.9, victim.global_position.z)
	var bullet := (load(BULLET_SCENE) as PackedScene).instantiate() as Node3D
	bullet.set("direction", Vector3.RIGHT)
	bullet.set("attack_origin", origin)
	bullet.call("configure", payload, false, shooter_id)
	arena.bullets.add_child(bullet)
	bullet.global_position = origin
	shooter.free()
	var died := await until_dead(victim, 60)
	var victim_context := context_of(victim)
	check(died and profile_of(victim) == Profiles.PISTOL and victim_context != null
		and victim_context.get_killing_hit().source_id == shooter_id,
		"a freed substitute shooter's real bullet still selects PISTOL (id only)")
	check(not is_instance_id_valid(shooter_id), "nothing kept the shooter alive")
	# The victim freed at once: the admitted record keeps its lifetime.
	var gone := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0))
	await physics(2)
	var gone_id := gone.get_instance_id()
	check(await shoot_dead(arena, gone), "a real kill")
	if is_instance_valid(gone):
		gone.free()
	await physics(2)
	check(records(arena).any(func(entry: Dictionary) -> bool: return int(entry["victim_id"]) == gone_id),
		"freeing the victim never removes its admitted record")
	# A nested lethal hit on ANOTHER Walker inside the callback.
	var outer := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0))
	var inner := spawn(arena, WALKER, Vector3(-6.0, 0.0, 6.0))
	await physics(2)
	outer.defeated.connect(func(enemy: Node3D) -> void:
		var death := enemy.call(&"get_death_context") as DeathContext
		inner.call(&"take_provenanced_hit", LETHAL, death.get_killing_hit(), death.get_visual_hint()))
	var nested_before := fxi(arena, "admitted")
	check(await shoot_dead(arena, outer) and not alive(inner) and fxi(arena, "admitted") == nested_before + 2
		and profile_of(inner) == Profiles.PISTOL, "a nested lethal hit inside `defeated` is its own admitted death")


# -------------------------------------------------------------- boundary --
# Cancellation boundary: the REAL reentrant cleanup boundary of a death. A real Walker in
# its NATURAL melee windup (its own bound AI and the run's EnemyMeleeService)
# is killed by a real pistol bullet. The death's _cancel_melee releases the
# slot and hides its REAL warning sprite, whose visibility_changed runs a
# listener synchronously INSIDE the lethal transaction (before _on_death and
# `defeated`). The presentation must already be decided there, from the
# ORIGINAL lethal facts: a clear in that callback removes the admitted record
# (never admitted afterwards) and an elite flip there changes nothing.

func boundary_kill(arena: Node, offset: Vector3, mode: int) -> Dictionary:
	# Plain facts observed inside and right after the cancellation callback.
	# The listener captures ids / values only and is disconnected afterwards.
	var service: Node = arena.combat.get("enemy_melee") as Node
	var fx := fx_of(arena)
	fx.call(&"clear")
	var result := {"windup": false, "zone_shown": false, "fired": 0, "collision_off": false, "live_inside": -1,
		"presented_inside": false, "scope_inside": false, "killed": false, "profile": -1, "presented": false,
		"scope_after": false, "live_after": -1, "epoch_moved": false, "offers": -1, "disconnected": false,
		"body_hidden": false, "squashed": false}
	var walker := spawn(arena, WALKER, offset, 1.0, {"elite": mode == BOUNDARY_DEMOTE})
	if walker == null or service == null:
		return result
	# One real pistol bullet always kills (an elite's larger pool included).
	walker.set("health", 1.0)
	await physics(2)
	var walker_id := walker.get_instance_id()
	# Fixture priming only (as enemy_melee_gameplay): the spawn stagger is
	# cleared and the real target restored; the Walker's OWN AI starts the
	# windup inside its shipped start distance (1.4 m).
	(walker.get("melee_phase") as RefCounted).call("prime_retry", 0.0)
	walker.set("player", arena.player)
	result["windup"] = await until(func() -> bool: return melee_phase_of(walker_id) == P_WINDUP, 120)
	var slot := int(service.call("slot_of", walker)) if is_instance_valid(walker) else -1
	var zone: Sprite3D = service.get_node_or_null("MeleeZone%d" % slot) as Sprite3D if slot >= 0 else null
	result["zone_shown"] = zone != null and zone.visible
	var epoch_before := int(fx.call(&"epoch"))
	var offers_before := fxi(arena, "offers")
	var listener := func() -> void:
		var body: Object = instance_from_id(walker_id)
		if body == null or not bool(body.get("is_dead")) or int(result["fired"]) > 0:
			return
		result["fired"] = 1
		result["collision_off"] = int(body.get("collision_layer")) == 0 and int(body.get("collision_mask")) == 0
		result["live_inside"] = live(arena)
		result["presented_inside"] = bool(body.get("weapon_death_presented"))
		result["scope_inside"] = bool(body.call(&"weapon_death_body"))
		match mode:
			BOUNDARY_CLEAR:
				# A run-epoch change (travel / result / teardown use the same clear).
				fx_of(arena).call(&"clear")
			BOUNDARY_PROMOTE:
				body.set("is_elite", true)
			BOUNDARY_DEMOTE:
				body.set("is_elite", false)
	if zone != null:
		zone.visibility_changed.connect(listener)
	result["killed"] = await shoot_dead(arena, walker)
	if zone != null and zone.visibility_changed.is_connected(listener):
		zone.visibility_changed.disconnect(listener)
	result["disconnected"] = zone == null or not zone.visibility_changed.is_connected(listener)
	result["profile"] = profile_of(walker)
	result["presented"] = presented(walker)
	result["scope_after"] = is_instance_valid(walker) and bool(walker.call(&"weapon_death_body"))
	result["live_after"] = live(arena)
	result["epoch_moved"] = int(fx.call(&"epoch")) > epoch_before
	result["offers"] = fxi(arena, "offers") - offers_before
	# One step later (well inside LETHAL_FEEDBACK_SECONDS): the body's own death look.
	await physics(1)
	var capsule: Node3D = walker.get("visual_root") as Node3D if is_instance_valid(walker) else null
	result["body_hidden"] = capsule != null and not capsule.visible
	result["squashed"] = capsule != null and capsule.visible and capsule.scale.y < 1.0
	return result


func _test_boundary() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var ring := 1.25
	# (a) POSITIVE: a plain observer of the real cancellation callback.
	var seen := await boundary_kill(arena, Vector3(ring, 0.0, 0.0), BOUNDARY_OBSERVE)
	check(bool(seen["windup"]) and bool(seen["zone_shown"]), "a real Walker started its NATURAL melee windup, warning shown")
	check(bool(seen["killed"]) and int(seen["fired"]) == 1 and bool(seen["collision_off"]),
		"its real pistol death hid the warning: ONE reentrant callback, body dead, collision bits off")
	check(int(seen["live_inside"]) == 1 and bool(seen["presented_inside"]) and bool(seen["scope_inside"]),
		"PISTOL was already admitted when the cancellation callback ran (before any reentrant cleanup)")
	check(int(seen["profile"]) == Profiles.PISTOL and int(seen["live_after"]) == 1 and int(seen["offers"]) == 1
		and bool(seen["body_hidden"]), "exactly one PISTOL record survives the cancellation; the capsule is hidden")
	# (b) a clear (epoch change) inside the cancellation callback.
	var cleared := await boundary_kill(arena, Vector3(0.0, 0.0, ring), BOUNDARY_CLEAR)
	check(bool(cleared["windup"]) and bool(cleared["zone_shown"]) and bool(cleared["killed"]) and int(cleared["fired"]) == 1
		and int(cleared["live_inside"]) == 1, "a clear inside the warning-hide callback runs AFTER the admission")
	check(bool(cleared["epoch_moved"]) and int(cleared["live_after"]) == 0 and int(cleared["offers"]) == 1,
		"that clear removed the already-admitted record (one offer, epoch moved)")
	var offers_after_clear := fxi(arena, "offers")
	await physics(10)
	check(live(arena) == 0 and fxi(arena, "offers") == offers_after_clear,
		"nothing is admitted or revived after the epoch moved (no post-clear resurrection)")
	# (c) a NORMAL Walker flipped elite inside the callback keeps its effect.
	var promoted := await boundary_kill(arena, Vector3(-ring, 0.0, 0.0), BOUNDARY_PROMOTE)
	check(bool(promoted["windup"]) and bool(promoted["zone_shown"]) and bool(promoted["killed"])
		and int(promoted["fired"]) == 1 and bool(promoted["scope_inside"]),
		"a NORMAL Walker's cancellation callback flips it elite")
	check(int(promoted["profile"]) == Profiles.PISTOL and bool(promoted["presented"]) and int(promoted["live_after"]) == 1
		and int(promoted["offers"]) == 1 and not bool(promoted["scope_after"]),
		"POSITIVE: the ORIGINAL normal scope keeps its PISTOL effect (the late flip changes nothing)")
	# (d) an ELITE Walker flipped normal inside the callback stays the fallback.
	var demoted := await boundary_kill(arena, Vector3(0.0, 0.0, -ring), BOUNDARY_DEMOTE)
	check(bool(demoted["windup"]) and bool(demoted["zone_shown"]) and bool(demoted["killed"])
		and int(demoted["fired"]) == 1 and not bool(demoted["scope_inside"]) and int(demoted["live_inside"]) == 0
		and not bool(demoted["presented_inside"]), "an ELITE Walker (no admission) is flipped normal in its callback")
	check(int(demoted["profile"]) == Profiles.NONE and not bool(demoted["presented"]) and int(demoted["offers"]) == 0
		and int(demoted["live_after"]) == 0 and bool(demoted["scope_after"]),
		"NEGATIVE: the ORIGINAL elite scope stays the fallback (the late flip adds nothing)")
	check(bool(demoted["squashed"]), "the elite keeps its original fallback squash")
	check(int(arena.kill_count) == kills_before + 4 and int(arena.combat.death_procs_handled) == procs_before + 4,
		"four ordinary kills: exactly one kill and one proc claim each")
	check(bool(seen["disconnected"]) and bool(cleared["disconnected"]) and bool(promoted["disconnected"])
		and bool(demoted["disconnected"]), "every boundary listener was disconnected (no callback outlives its case)")


# ---------------------------------------------------------------- credit --

func _test_credit() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var offers_before := fxi(arena, "offers")
	# ASSIST: a real pistol hit on W, then a PURE enemy poison kills it.
	var assisted := spawn(arena, WALKER, Vector3(5.0, 0.0, 0.0), 3.0)
	await physics(2)
	attack(arena, aim(arena, assisted))
	var shot := await until_visual(assisted, 30)
	check(shot and alive(assisted), "W took a real, non-lethal player shot")
	assisted.set("health", 10.0)
	var pure_root := spawn(arena, BLOATED, Vector3(5.8, 0.0, 0.0))
	await physics(2)
	var assists_before: int = arena.assist_kills
	pure_root.call(&"take_hit", LETHAL)
	check(await until_dead(assisted, 600) and int(arena.assist_kills) == assists_before + 1,
		"W died to the enemy poison: the Step 9 ASSIST route")
	check(profile_of(assisted) == Profiles.NONE and not presented(assisted), "the assist death falls back")
	# CAUSAL: Bloated A killed by a real pistol bullet; A's poison kills C.
	var bloated := spawn(arena, BLOATED, Vector3(0.0, 0.0, -14.0))
	var chained := spawn(arena, WALKER, Vector3(0.7, 0.0, -14.0))
	await physics(2)
	bloated.set("health", 1.0)
	chained.set("health", 10.0)
	var causal_before: int = arena.causal_chain_kills
	check(await shoot_dead(arena, bloated) and profile_of(bloated) == Profiles.NONE, "a pistol-killed Bloated falls back (out of scope)")
	check(await until_dead(chained, 600) and int(arena.causal_chain_kills) == causal_before + 1,
		"C died to the player-caused poison: the CAUSAL route")
	check(profile_of(chained) == Profiles.NONE and context_of(chained).get_visual_hint() == null, "the causal death falls back")
	# PURE ENEMY: a Bloated killed by legacy NONE; its poison kills D.
	var other_root := spawn(arena, BLOATED, Vector3(-14.0, 0.0, 0.0))
	var bystander := spawn(arena, WALKER, Vector3(-13.3, 0.0, 0.0))
	await physics(2)
	bystander.set("health", 10.0)
	var unrewarded_before: int = arena.enemy_effect_kills_unrewarded
	other_root.call(&"take_hit", LETHAL)
	check(await until_dead(bystander, 600)
		and int(arena.enemy_effect_kills_unrewarded) == unrewarded_before + 1, "D died to a pure enemy poison: no credit route")
	check(profile_of(bystander) == Profiles.NONE, "the pure enemy death falls back")
	check(fxi(arena, "offers") == offers_before, "no route of Step 9 ever reached the renderer")


# ----------------------------------------------------------------- scope --

func kill_out_of_scope(arena: Node, enemy: Node3D) -> bool:
	# A real pistol bullet first; a body that never became targetable for it
	# gets the SAME accepted lethal transaction of a real bullet (the captured
	# frozen killing hit / hint) while it is targetable. Never a forced death.
	if enemy == null:
		return false
	enemy.set("health", 1.0)
	if await shoot_dead(arena, enemy, 45):
		return true
	for index in range(120):
		if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
			return true
		if bool(enemy.call(&"can_take_damage")):
			enemy.call(&"take_provenanced_hit", LETHAL, _real_hit, _real_hint)
			return not alive(enemy)
		await physics_frame
	print("info: %s stayed untargetable (no death, no admission)" % String(enemy.name))
	return false


func scope_case(arena: Node, label: String, enemy: Node3D) -> void:
	check(enemy != null and not bool(enemy.call(&"weapon_death_body")), "%s: the frozen scope fact is false" % label)
	var admitted_before := fxi(arena, "admitted")
	var died := await kill_out_of_scope(arena, enemy)
	check(fxi(arena, "admitted") == admitted_before and (not died or profile_of(enemy) <= Profiles.NONE),
		"%s: %s, no weapon death presentation" % [label, "killed by the accepted lethal hit" if died else "untargetable"])


func spawn_boss(arena: Node, path: String, at: Vector3) -> Node3D:
	# The real boss with its shipped BossDefinition (charge_tracking_gameplay
	# staging), emerged, never starting an attack by itself.
	var definition := load(path) as BossDefinition
	var boss: Node3D = arena.director.spawn_definition(definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", definition, 1)}, at)
	if boss == null:
		return null
	boss.set("screen_check_override", 0)
	for index in range(400):
		if int(boss.get("state")) == B_APPROACH:
			break
		await physics_frame
	boss.set("cooldown_remaining", 1.0e6)
	return boss


func _test_scope() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(await capture_real_pistol(arena, Vector3(4.0, 0.0, 0.0)), "POSITIVE: a normal Walker killed by a real bullet: PISTOL")
	var control := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0))
	await physics(2)
	control.call(&"take_provenanced_hit", LETHAL, _real_hit, _real_hint)
	check(not alive(control) and profile_of(control) == Profiles.PISTOL,
		"POSITIVE: the same accepted lethal transaction selects PISTOL for a normal Walker")
	var offers_before := fxi(arena, "offers")
	var families := [["runner", RUNNER, {}], ["tank", TANK, {}], ["bloated", BLOATED, {}], ["scarab", SCARAB, {}],
		["jackal", JACKAL, {}], ["vulture", VULTURE, {}], ["scorpion", SCORPION, {}], ["elite walker", WALKER, {"elite": true}],
		["carrier walker", WALKER, {"setup": func(node: Node) -> void: node.call("configure_cure_carrier", 2.0)}]]
	var index := 0
	for family: Array in families:
		var angle := TAU * float(index) / float(families.size())
		index += 1
		var enemy := spawn(arena, String(family[1]), Vector3(cos(angle), 0.0, sin(angle)) * 4.5, 1.0, family[2] as Dictionary)
		await physics(2)
		await scope_case(arena, String(family[0]), enemy)
	check(fxi(arena, "offers") == offers_before, "no out-of-scope family ever reached the renderer")
	for boss_path: String in [ABOMINATION_BOSS, SAINT_BOSS]:
		var boss_arena: Node = await new_arena(GUNSLINGER)
		await capture_real_pistol(boss_arena, Vector3(-4.0, 0.0, 0.0))
		var boss := await spawn_boss(boss_arena, boss_path, (boss_arena.player as Node3D).global_position + Vector3(5.0, 0.0, 0.0))
		await scope_case(boss_arena, boss_path.get_file().get_basename(), boss)
	var hunter_arena: Node = await new_arena(GUNSLINGER)
	await capture_real_pistol(hunter_arena, Vector3(-4.0, 0.0, 0.0))
	var pursuer: Node3D = await PursuerFixture.spawn(self, hunter_arena)
	if pursuer != null:
		PursuerFixture.place_player(hunter_arena, pursuer, 5.0, 180.0)
	await scope_case(hunter_arena, "gravebound pursuer", pursuer)


# ------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var fx := fx_of(arena)
	check(await capture_real_pistol(arena, Vector3(4.0, 0.0, 0.0)) and live(arena) == 1, "a real pistol death is live")
	await physics(6)
	var age_before := float(records(arena)[0]["age"])
	arena.toggle_pause()
	await frames(20)
	check(float(records(arena)[0]["age"]) == age_before, "PAUSE freezes the age (%.4f)" % age_before)
	fx.call(&"refresh")
	check(fxi(arena, "drawn_pieces") > 0, "the frozen death is still drawn under the pause")
	arena.toggle_pause()
	await physics_frame
	await physics_frame
	check(float(records(arena)[0]["age"]) > age_before and float(records(arena)[0]["age"]) <= age_before + 2.0 * STEP + 0.0001,
		"after the pause it resumes without catch-up")
	# An upgrade choice opened in the same frame as a genuine death.
	var modal_walker := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0))
	await physics(2)
	open_upgrade(arena)
	check(int(arena.flow_state) == FLOW_UPGRADE, "an upgrade choice is open")
	var modal_admitted := fxi(arena, "admitted")
	modal_walker.call(&"take_provenanced_hit", LETHAL, _real_hit, _real_hint)
	check(fxi(arena, "admitted") == modal_admitted + 1 and profile_of(modal_walker) == Profiles.PISTOL,
		"a same-frame genuine death under the upgrade is admitted")
	var frozen_ages: Array = records(arena).map(func(entry: Dictionary) -> float: return float(entry["age"]))
	await frames(20)
	check(records(arena).map(func(entry: Dictionary) -> float: return float(entry["age"])) == frozen_ages,
		"the upgrade freezes every age")
	await close_upgrade(arena)
	await physics(3)
	check(int(arena.flow_state) == FLOW_PLAYING and float(records(arena)[records(arena).size() - 1]["age"]) > 0.0,
		"after the choice the ages advance again")
	# A clear inside `defeated` drops the new record for good.
	var cleared_walker := spawn(arena, WALKER, Vector3(-4.0, 0.0, 2.0))
	await physics(2)
	cleared_walker.defeated.connect(func(_enemy: Node3D) -> void: arena.combat.clear_attack_presentation())
	var epoch_before := int(fx.call(&"epoch"))
	cleared_walker.call(&"take_provenanced_hit", LETHAL, _real_hit, _real_hint)
	check(live(arena) == 0 and int(fx.call(&"epoch")) > epoch_before, "a clear inside `defeated` removes the just-admitted record")
	await physics(10)
	check(live(arena) == 0, "nothing revives after the epoch moved")
	# Travel: cleared at the ENTRY, refused during AREA_TRAVEL.
	var travel_walker := spawn(arena, WALKER, Vector3(4.0, 0.0, -3.0))
	await physics(2)
	travel_walker.call(&"take_provenanced_hit", LETHAL, _real_hit, _real_hint)
	check(live(arena) == 1, "a death is live before travel")
	arena.travel.debug_enabled = true
	var travelled := bool(arena.travel.debug_travel_now(true))
	check(travelled and live(arena) == 0, "the travel entry clears every piece at once")
	check(int(arena.flow_state) == FLOW_AREA_TRAVEL and not bool(fx.call(&"accepts")), "AREA_TRAVEL refuses admissions")
	await frames(12)
	await physics(4)
	var arrival := spawn(arena, WALKER, Vector3(3.0, 0.0, 0.0))
	await physics(2)
	check(int(arena.flow_state) == FLOW_PLAYING and await shoot_dead(arena, arrival) and live(arena) == 1,
		"after arrival a new real kill is admitted again")
	# RESULT clears and closes.
	var late := spawn(arena, WALKER, Vector3(-3.0, 0.0, -3.0))
	await physics(2)
	arena.finish_run(false, &"hit")
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and live(arena) == 0 and bool(fx.call(&"is_closed")), "RESULT clears and closes")
	var closed_before := fxi(arena, "refused_closed")
	late.call(&"take_provenanced_hit", LETHAL, _real_hit, _real_hint)
	check(not alive(late) and not presented(late) and fxi(arena, "refused_closed") == closed_before + 1,
		"a death after RESULT is refused (the fallback squash plays)")
	check(fx.get_child_count() == 1, "the renderer never created another node")
	# The secured finale clears and closes.
	var timed: Node = await new_arena(GUNSLINGER, MODE_SURVIVAL)
	check(await capture_real_pistol(timed, Vector3(4.0, 0.0, 0.0)) and live(timed) == 1, "a Survival run with a live death")
	check(bool(timed.call("_secure_victory")) and bool(timed.flow.secured), "the secured finale is entered")
	check(live(timed) == 0 and bool(fx_of(timed).call(&"is_closed")), "SECURED clears and closes the renderer")
	# Teardown: the renderer leaves with its scene.
	var old := fx_of(timed)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(not is_instance_valid(old) and not is_instance_valid(fx), "teardown freed every renderer with its scene")


# --------------------------------------------------------------- removal --

func _test_removal() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var offers_before := fxi(arena, "offers")
	# Distance cleanup of a shot (not killed) Walker.
	var runaway := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.0), 3.0)
	await physics(2)
	attack(arena, aim(arena, runaway))
	await until_visual(runaway, 30)
	runaway.set("player", arena.player)
	runaway.global_position += Vector3(400.0, 0.0, 0.0)
	# No freed lambda capture: resolved through the instance ID each step (the real distance
	# cleanup frees the body; the closure never owns it).
	var runaway_id := runaway.get_instance_id()
	var runaway_gone := func() -> bool:
		var body: Node = instance_from_id(runaway_id) as Node
		return body == null or body.is_queued_for_deletion()
	var cleaned := await until(runaway_gone, 10)
	check(cleaned and fxi(arena, "offers") == offers_before, "distance cleanup of a shot Walker starts no effect")
	# The area clean-up (travel / swap) of a shot Walker.
	var swept := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 3.0)
	await physics(2)
	attack(arena, aim(arena, swept))
	await until_visual(swept, 30)
	arena.combat.clear_transient_actors(null)
	# The removed body is only queued (valid until the frame ends): it has no
	# death context and nothing reached the renderer.
	check(is_instance_valid(swept) and swept.is_queued_for_deletion() and context_of(swept) == null
		and fxi(arena, "offers") == offers_before, "the area clean-up is no death and no effect")
	# A hand-emitted fake `defeated`.
	var faked := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0))
	await physics(2)
	faked.defeated.emit(faked)
	check(context_of(faked) == null and alive(faked), "a fake notice creates no death context")
	check(fxi(arena, "offers") == offers_before and live(arena) == 0, "a fake notice never starts an effect")
	check(profile_of(faked) == Profiles.NONE and not presented(faked), "the fake notice selected nothing")
	check(fx_of(arena).get_child_count() == 1, "no node was created by removals")


# ------------------------------------------------------------ density240 --

func _test_density240() -> void:
	var arena: Node = await new_arena(REAPER)
	var fx := fx_of(arena)
	var hero: Node3D = arena.player
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var offers_before := fxi(arena, "offers")
	var admitted_before := fxi(arena, "admitted")
	var refused_before := fxi(arena, "refused_flow") + fxi(arena, "refused_closed") + fxi(arena, "refused_invalid")
	var sync_usec_before := fxi(arena, "sync_usec")
	var syncs_before := fxi(arena, "syncs")
	var spawned_all := true
	var in_frame_ok := true
	# Three rings around the player: 9 + 15 + 16 = 40 Walkers per batch.
	var rings := [[1.4, 9], [2.2, 15], [2.9, 16]]
	for batch in range(6):
		var batch_bodies: Array[Node3D] = []
		for ring: Array in rings:
			for slot in range(int(ring[1])):
				var angle := TAU * (float(slot) + 0.5 * float(batch % 2)) / float(int(ring[1]))
				var body := spawn(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * float(ring[0]))
				spawned_all = spawned_all and body != null
				if body != null:
					batch_bodies.append(body)
		var admitted_in := fxi(arena, "admitted")
		# Four real swings (0, 90, 180, 270 degrees; the 120 degree arcs
		# overlap) in ONE frame kill the whole batch, in the SAME frame it was
		# spawned (no physics step: no depenetration can move a body out of
		# the real reach).
		for quarter in range(4):
			attack(arena, Vector3.RIGHT.rotated(Vector3.UP, float(quarter) * PI * 0.5))
		var dead := 0
		for body in batch_bodies:
			if not alive(body):
				dead += 1
		in_frame_ok = in_frame_ok and dead == batch_bodies.size() and fxi(arena, "admitted") - admitted_in == dead \
			and live(arena) <= Profiles.MAX_RECORDS
		await physics(8)
	check(spawned_all and hero != null, "six batches of 40 real Walkers spawned")
	check(int(arena.kill_count) == kills_before + 240, "240 genuine kills counted once each (%d)" % (int(arena.kill_count) - kills_before))
	check(int(arena.combat.death_procs_handled) == procs_before + 240, "240 proc claims, once each")
	check(fxi(arena, "offers") == offers_before + 240 and fxi(arena, "admitted") == admitted_before + 240,
		"every death was offered and admitted exactly once")
	check(in_frame_ok, "40 deaths in ONE frame: each admitted at once, never more than 32 live")
	check(fxi(arena, "peak_records") <= Profiles.MAX_RECORDS and fxi(arena, "peak_reserved") <= Profiles.MAX_PIECES
		and fxi(arena, "peak_drawn") <= Profiles.MAX_PIECES, "the bounds held (peaks %d / %d / %d)" % [fxi(arena, "peak_records"),
		fxi(arena, "peak_reserved"), fxi(arena, "peak_drawn")])
	check(fxi(arena, "evicted") > 0, "oldest eviction happened only because the pool saturated (%d)" % fxi(arena, "evicted"))
	check(fxi(arena, "admitted") == live(arena) + fxi(arena, "evicted") + fxi(arena, "retired") + fxi(arena, "cleared_records"),
		"every admitted record is accounted for")
	check(fxi(arena, "refused_flow") + fxi(arena, "refused_closed") + fxi(arena, "refused_invalid") == refused_before,
		"no PLAYING death was refused")
	check(fx.get_child_count() == 1, "no node per death or piece")
	var syncs := fxi(arena, "syncs") - syncs_before
	var usec := fxi(arena, "sync_usec") - sync_usec_before
	check(syncs > 0 and usec >= 0, "the renderer's own CPU time was measured")
	print("info: density240 renderer sync %d calls, %d usec total, %.1f usec mean; advance %d calls, %d usec total (CPU only, no FPS claim)"
		% [syncs, usec, float(usec) / float(maxi(syncs, 1)), fxi(arena, "advances"), fxi(arena, "advance_usec")])
	fx.call(&"clear")
	check(live(arena) == 0 and int(fx.call(&"reserved_pieces")) == 0, "a clear leaves nothing behind")
