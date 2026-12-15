extends SceneTree

# ---------------------------------------------------------------------------
# DEATH EFFECTS GAMEPLAY (combat lifecycle): the two real users of the shared death
# / deferred-effect primitives inside REAL composed arenas (real SpawnDirector
# spawns, real physics, the Arena's ONE kill pipeline, the real HazardField and
# PowderMarks). Headless.
#
#   puddle     a REAL Bloated death leaves ONE infectious puddle at the frozen
#              death point (a listener moving the corpse cannot move it),
#              created by the end-of-frame flush, WARNING 0.6 s then ACTIVE,
#              radius 2.2 + 0.2 contact margin, judged for the PLAYER only (an
#              enemy standing in it takes no damage: no explosion), one kill /
#              one shard / one proc claim, a repeated notice adds nothing
#   gates      same-frame UPGRADE kill still leaves a puddle that stays frozen
#              under the modal; pause freezes puddles and refuses requests;
#              travel clean-up in the same frame drops the pending request; a
#              closed field (secured finale / result: accepting = false) drops
#              the pending request; a kill after the result requests nothing
#   powder     a REAL marked explosion at the frozen death point (the corpse
#              moved away first), radius incl. body radius, wall, chain kill
#              forbidden, one kill / XP each
#   queue      pause and an UPGRADE opened by an explosion freeze the blast
#              queue (no catch-up), clear() during a drain (atomic current
#              blast, nothing after it), travel clears, the result freezes
#   budgets    32 queued blasts and a flood of puddle requests in ONE frame:
#              separate caps (32 / 16), the puddle overflow never takes a
#              blast slot, the blast overflow never takes a puddle slot
#   density    60 genuine deaths in one synchronous burst (Bloated, marked and
#              plain walkers): every kill counted once, one context each,
#              bounded pending work (16 requests, 32 blasts), at most four
#              explosions per physics step, hazard caps (6 live, 12 nodes),
#              everything resolved within the bounded number of steps
#   reaper     a Bleeding Edge MELEE death: Soul Harvest counted once and the
#              spread request queued at the FROZEN death point
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; the
# summary is "DEATH EFFECTS GAMEPLAY checks=N failures=M sections=K/7".
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/death_effects_gameplay.gd
# All four persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const GUNSLINGER := 0
const REAPER := 1
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1
# x100 enemy-health unit (docs/ARCHITECTURE.md "Enemy health unit x100"): enemy HP is x100 at
# the source (Walker 1 -> 100, Bloated 5 -> 500; Enemy.max_health = authored x
# health_multiplier). The legacy lethal fixture hit 50.0 is therefore x100, so
# every "genuine death" here is still a real overkill take_attributed_hit
# against a health_multiplier 1.0 Walker/Bloated (no forced death, no fake
# context). Used ONLY for hits that the legacy suite already meant as lethal.
const LETHAL_HIT := 5000.0
const SECTION_MINIMUMS := {"puddle": 15, "gates": 16, "powder": 11, "queue": 15, "budgets": 7, "density": 11, "reaper": 4}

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
var notices := {}
var _mover_offset := Vector3.ZERO
var _arena_for_hooks: Node = null
var _hook_calls := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(name: String) -> void:
	section = name
	section_counts[name] = 0
	print("SECTION ", name)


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


func sync_physics() -> void:
	# Right BEFORE a physics step (physics_frame is emitted before the step).
	await process_frame
	await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func flat_near(a: Vector3, b: Vector3, tolerance: float = 0.01) -> bool:
	return Vector2(a.x - b.x, a.z - b.z).length() <= tolerance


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
	begin_section("puddle")
	await _test_puddle()
	end_section()
	begin_section("gates")
	await _test_gates()
	end_section()
	begin_section("powder")
	await _test_powder()
	end_section()
	begin_section("queue")
	await _test_queue()
	end_section()
	begin_section("budgets")
	await _test_budgets()
	end_section()
	begin_section("density")
	await _test_density()
	end_section()
	begin_section("reaper")
	await _test_reaper()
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
	print("DEATH EFFECTS GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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
		arena.set(property, 5757)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	notices.clear()
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": xp},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		# Frozen in place (no pursuit, no gravity, no spit); physics stays real.
		enemy.set("player", null)
		enemy.connect(&"defeated", _on_notice)
	return enemy


func _on_notice(enemy: Node3D) -> void:
	var id := enemy.get_instance_id()
	notices[id] = int(notices.get(id, 0)) + 1


func _move_corpse(enemy: Node3D) -> void:
	enemy.global_position += _mover_offset


func move_before_arena(arena: Node, enemy: Node3D, offset: Vector3) -> void:
	# A `defeated` listener that moves the corpse BEFORE the Arena's pipeline.
	var arena_notice := Callable(arena, &"on_enemy_defeated")
	enemy.disconnect(&"defeated", arena_notice)
	_mover_offset = offset
	enemy.connect(&"defeated", _move_corpse)
	enemy.connect(&"defeated", arena_notice)


func puddles(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == &"infectious_puddle":
			result.append(hazard)
	return result


func hazard_nodes(arena: Node) -> int:
	var count := 0
	for child: Node in arena.hazards.get_children():
		if not child.is_queued_for_deletion():
			count += 1
	return count


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func marking_payloads(arena: Node) -> Array:
	var payloads: Array = []
	arena.player.shot_requested.connect(capture)
	for index in range(3):
		captured.clear()
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.BACK)
		if not captured.is_empty():
			payloads.append(captured[0][0])
	arena.player.shot_requested.disconnect(capture)
	for bullet: Node in arena.bullets.get_children():
		arena.bullets.remove_child(bullet)
		bullet.queue_free()
	return payloads


func mark(arena: Node, enemy: Node3D, payloads: Array) -> void:
	for payload: AttackPayload in payloads:
		arena.combat.on_projectile_contact(enemy, payload)


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "DeathEffectsWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func open_upgrade(arena: Node) -> void:
	arena.run_state.grant_bonus_level()
	arena.check_level_up()


func close_upgrade(arena: Node) -> void:
	var guard := 0
	while int(arena.flow_state) == FLOW_UPGRADE and guard < 6:
		guard += 1
		arena.level_ups.choose(arena.level_ups.current_offer[0])
		await frames(3)


# --------------------------------------------------------------- puddle --

func _test_puddle() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var bloated := spawn(arena, BLOATED, Vector3(6.0, 0.0, 3.0), 1.0, 1)
	# 1.5 m from the Bloated: inside the 2.2 m puddle, not touching its body.
	var bystander := spawn(arena, WALKER, Vector3(6.0, 0.0, 4.5), 10.0)
	await physics(2)
	var death_point := bloated.global_position
	move_before_arena(arena, bloated, Vector3(9.0, 0.0, -7.0))
	var kills_before: int = arena.kill_count
	var drops_before: int = arena.shards.model.drops
	var procs_before: int = arena.combat.death_procs_handled
	var received_before: int = arena.hazards.requests_received
	check(bool(bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)), "a real lethal projectile hit")
	var moved_point := bloated.global_position
	var context: DeathContext = bloated.call("get_death_context")
	check(int(arena.hazards.pending_count()) == 1 and int(arena.hazards.requests_received) == received_before + 1,
		"exactly ONE hazard request is pending in the death frame")
	check(puddles(arena).is_empty(), "no node is created inside the damage call (deferred flush)")
	# Repeated notices and hits add nothing.
	bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	arena.on_enemy_defeated(bloated)
	check(int(arena.hazards.pending_count()) == 1 and int(arena.kill_count) == kills_before + 1
		and int(arena.combat.death_procs_handled) == procs_before + 1 and int(arena.shards.model.drops) == drops_before + 1,
		"one kill, one proc claim, one shard, one request despite repeats")
	await process_frame
	var live := puddles(arena)
	check(live.size() == 1, "the end-of-frame flush created ONE puddle (%d)" % live.size())
	if live.size() != 1:
		return
	var puddle := live[0]
	check(flat_near(puddle.global_position, death_point) and context != null and flat_near(context.position, death_point),
		"the puddle lies at the FROZEN death point, not at the moved corpse")
	check(not flat_near(moved_point, death_point, 1.0), "the corpse really moved before the request (%s)" % str(moved_point))
	check(int(puddle.get("phase")) == PHASE_WARNING and not bool(puddle.call("can_infect")), "it starts in its harmless WARNING")
	var definition: HazardDefinition = puddle.get("definition")
	check(near(definition.radius, 2.2) and near(definition.contact_margin, 0.2) and near(definition.warning_seconds, 0.6)
		and near(definition.active_seconds, 6.0) and definition.max_concurrent == 6, "the shipped puddle data is unchanged")
	check(int(puddle.get_meta(&"hazard_source_id", 0)) == (context.victim_id if context != null else -1),
		"the request carries the victim id as its source")
	await physics(steps(0.75))
	await frames(2)
	check(int(puddle.get("phase")) == PHASE_ACTIVE and bool(puddle.call("can_infect")), "ACTIVE after the 0.6 s warning")
	var reach := definition.radius + definition.contact_margin
	check(bool(puddle.call("contains_point", death_point + Vector3(reach - 0.01, 0.0, 0.0)))
		and not bool(puddle.call("contains_point", death_point + Vector3(reach + 0.05, 0.0, 0.0))),
		"the contact boundary is radius + margin around the death point")
	check(arena.hazards.find_touching(death_point) == puddle and arena.hazards.find_touching(moved_point) == null,
		"the player contact judge finds it at the death point, never at the moved corpse")
	check(near(health_lost(bystander), 0.0) and not bool(bystander.get("is_dead")),
		"an enemy standing in the puddle takes no damage (a puddle, not an explosion)")
	check(puddles(arena).size() == 1 and int(arena.hazards.hazards_created) >= 1, "still exactly one puddle")


# ---------------------------------------------------------------- gates --

func _test_gates() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	# Same-frame UPGRADE: the kill still counts and leaves a frozen puddle.
	var modal_bloated := spawn(arena, BLOATED, Vector3(5.0, 0.0, -4.0), 1.0)
	await physics(2)
	open_upgrade(arena)
	check(int(arena.flow_state) == FLOW_UPGRADE, "an upgrade choice is open")
	var kills_before: int = arena.kill_count
	modal_bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	await frames(2)
	var live := puddles(arena)
	check(int(arena.kill_count) == kills_before + 1 and live.size() == 1, "the same-frame modal kill counted and left ONE puddle")
	var age: float = live[0].get("age") if live.size() == 1 else -1.0
	await frames(20)
	check(live.size() == 1 and near(float(live[0].get("age")), age) and int(live[0].get("phase")) == PHASE_WARNING,
		"the modal freezes the puddle (no age, still WARNING)")
	await close_upgrade(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "the choice closed")
	await physics(steps(0.2))
	await frames(2)
	check(live.size() == 1 and float(live[0].get("age")) > age, "it ages again once PLAYING")
	# Pause: freezes the puddle and refuses new requests.
	arena.toggle_pause()
	var paused_age := float(live[0].get("age"))
	var paused_bloated := spawn(arena, BLOATED, Vector3(-5.0, 0.0, -4.0), 1.0)
	var ignored_before: int = arena.combat.hazard_requests_ignored
	paused_bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	await frames(20)
	check(near(float(live[0].get("age")), paused_age), "pause freezes the puddle")
	check(int(arena.combat.hazard_requests_ignored) == ignored_before + 1 and puddles(arena).size() == 1,
		"a death while PAUSED requests nothing (refused, counted)")
	arena.toggle_pause()
	await frames(2)
	# Travel clean-up in the SAME frame as the death drops the pending request.
	var travel_bloated := spawn(arena, BLOATED, Vector3(4.0, 0.0, 6.0), 1.0)
	await physics(2)
	travel_bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	check(int(arena.hazards.pending_count()) == 1, "the request is pending")
	arena.combat.clear_transient_actors(null)
	check(int(arena.hazards.pending_count()) == 0, "travel clean-up drops it before the flush")
	await frames(3)
	check(puddles(arena).is_empty(), "no puddle appears after the clean-up")
	# A closed field (secured finale / result) drops a same-frame pending request.
	var closed_bloated := spawn(arena, BLOATED, Vector3(-4.0, 0.0, 6.0), 1.0)
	await physics(2)
	var dropped_before: int = arena.hazards.requests_dropped_closed
	closed_bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	check(int(arena.hazards.pending_count()) == 1, "pending before the field closes")
	arena.hazards.accepting = false
	check(int(arena.hazards.pending_count()) == 0 and int(arena.hazards.requests_dropped_closed) == dropped_before + 1,
		"closing the field drops the pending request (counted)")
	arena.hazards.accepting = false
	check(int(arena.hazards.requests_dropped_closed) == dropped_before + 1, "closing twice is idempotent")
	await frames(3)
	check(puddles(arena).is_empty(), "no puddle from a closed field")
	arena.hazards.accepting = true
	var reopened := spawn(arena, BLOATED, Vector3(0.0, 0.0, 8.0), 1.0)
	await physics(2)
	reopened.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	await frames(2)
	check(puddles(arena).size() == 1, "a reopened field works exactly as before")
	# After the result: the kill is not accepted and requests nothing.
	var late := spawn(arena, BLOATED, Vector3(0.0, 0.0, -8.0), 1.0)
	await physics(2)
	arena.finish_run(false, &"hit")
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT, "the run reached its result")
	var result_kills: int = arena.kill_count
	var created_before: int = arena.hazards.hazards_created
	late.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	await frames(4)
	check(int(arena.kill_count) == result_kills and int(arena.hazards.hazards_created) == created_before,
		"a death after the result counts nothing and creates no puddle")


# --------------------------------------------------------------- powder --

func _test_powder() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies")
	var payloads := marking_payloads(arena)
	var marks: PowderMarks = arena.combat.powder_marks
	# Layout (offsets from the player; the marked target dies at (6, 0)):
	#   inside   (6, 1.6)   1.6 m: inside 1.5 m + 0.45 m
	#   chained  (7.3, 0.9) 1.58 m, marked, 0.5 health: dies to the blast
	#   walled   (6, -1.5)  behind a wall at z = -0.95
	#   outside  (6, 3.8)   beyond the radius
	#   decoy    (15, 5)    where the corpse is MOVED to: must stay untouched
	var target := spawn(arena, WALKER, Vector3(6.0, 0.0, 0.0), 1.0, 1)
	var inside := spawn(arena, WALKER, Vector3(6.0, 0.0, 1.6), 10.0)
	var chained := spawn(arena, WALKER, Vector3(7.3, 0.0, 0.9), 1.0)
	var walled := spawn(arena, WALKER, Vector3(6.0, 0.0, -1.5), 10.0)
	var outside := spawn(arena, WALKER, Vector3(6.0, 0.0, 3.8), 10.0)
	var decoy := spawn(arena, WALKER, Vector3(15.0, 0.0, 5.0), 10.0)
	add_wall(arena, arena.player.global_position + Vector3(6.0, 1.5, -0.95), Vector3(2.0, 3.0, 0.1))
	await physics(3)
	mark(arena, target, payloads)
	mark(arena, chained, payloads)
	chained.set("health", 0.5)
	check(marks.is_marked(target) and marks.is_marked(chained), "two real marks")
	var stored := marks.stored_damage(target)
	var death_point := target.global_position
	move_before_arena(arena, target, Vector3(9.0, 0.0, 5.0))
	var kills_before: int = arena.kill_count
	var drops_before: int = arena.shards.model.drops
	target.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	check(marks.pending_count() == 1 and marks.explosions_queued == 1, "ONE blast queued for the marked projectile kill")
	check(not flat_near(target.global_position, death_point, 1.0), "the corpse was moved away before the blast resolved")
	var resolved := 0
	while resolved < 6 and marks.explosions_done < 1:
		await physics_frame
		resolved += 1
	await physics(2)
	check(marks.explosions_done == 1, "the blast resolved in the following PLAYING steps")
	check(stored > 0.0 and near(health_lost(inside), stored, 0.0001),
		"inside: exactly the stored flat damage (%.3f of %.3f)" % [health_lost(inside), stored])
	check(near(health_lost(walled), 0.0) and near(health_lost(outside), 0.0), "behind the wall and outside: nothing")
	check(near(health_lost(decoy), 0.0), "the moved corpse's new spot is NOT the blast centre")
	check(bool(chained.get("is_dead")) and int(chained.get("death_cause")) == DamageSource.POWDER_BLAST,
		"the marked neighbour died to the blast (POWDER_BLAST)")
	check(marks.explosions_queued == 1 and marks.marks_consumed_without_blast == 1, "the blast kill never detonates its mark (no chain)")
	check(int(arena.kill_count) == kills_before + 2 and int(arena.shards.model.drops) == drops_before + 1,
		"two kills counted once each; the one XP-carrying kill dropped one shard")


# ---------------------------------------------------------------- queue --

func _open_modal_on_first_blast() -> void:
	_hook_calls += 1
	if _hook_calls == 1 and _arena_for_hooks != null:
		open_upgrade(_arena_for_hooks)


func _clear_on_first_blast() -> void:
	_hook_calls += 1
	if _hook_calls == 1 and _arena_for_hooks != null:
		(_arena_for_hooks.combat.powder_marks as PowderMarks).clear()


func queue_blasts(arena: Node, payloads: Array, count: int, origin: Vector3) -> Array[Node3D]:
	# `count` marked walkers killed by PROJECTILE in one synchronous burst.
	var victims: Array[Node3D] = []
	for index in range(count):
		var victim := spawn(arena, WALKER, origin + Vector3(float(index % 4) * 4.0, 0.0, floorf(float(index) / 4.0) * 4.0), 1.0)
		if victim != null:
			victims.append(victim)
	await physics(2)
	for victim in victims:
		mark(arena, victim, payloads)
	for victim in victims:
		victim.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	return victims


func _test_queue() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies")
	var payloads := marking_payloads(arena)
	var marks: PowderMarks = arena.combat.powder_marks
	# Pause freezes the queue; no catch-up on resume (at most 4 per step).
	# The kills land while PLAYING (a PAUSED death is not accepted at all);
	# the pause follows synchronously, before any physics step resolves one.
	await queue_blasts(arena, payloads, 8, Vector3(-20.0, 0.0, 10.0))
	arena.toggle_pause()
	check(marks.pending_count() == 8, "eight blasts queued")
	await frames(20)
	check(marks.pending_count() == 8 and marks.explosions_done == 0, "pause: nothing resolves")
	arena.toggle_pause()
	# physics_frame is emitted BEFORE a step: between the two awaits exactly
	# one PLAYING step runs.
	await physics_frame
	var before := marks.explosions_done
	await physics_frame
	check(marks.explosions_done - before <= PowderMarks.MAX_EXPLOSIONS_PER_STEP and marks.explosions_done - before >= 1,
		"resumed: one step resolves at most four (no catch-up, %d)" % (marks.explosions_done - before))
	await physics(4)
	check(marks.pending_count() == 0 and marks.explosions_done == 8, "the rest follows in later steps")
	# An UPGRADE opened by the first blast stops the drain before the next.
	_arena_for_hooks = arena
	_hook_calls = 0
	marks.blast_executed.connect(_open_modal_on_first_blast)
	await queue_blasts(arena, payloads, 4, Vector3(-20.0, 0.0, -14.0))
	var done_before := marks.explosions_done
	var waited := 0
	while waited < 6 and marks.explosions_done == done_before:
		await physics_frame
		waited += 1
	check(int(arena.flow_state) == FLOW_UPGRADE and marks.explosions_done == done_before + 1 and marks.pending_count() == 3,
		"the modal opened by blast 1 stops the drain: 3 wait (%d done, %d pending)" % [marks.explosions_done - done_before,
		marks.pending_count()])
	await frames(20)
	check(marks.explosions_done == done_before + 1 and marks.pending_count() == 3, "the modal freezes the rest")
	marks.blast_executed.disconnect(_open_modal_on_first_blast)
	await close_upgrade(arena)
	await physics(3)
	check(marks.pending_count() == 0 and marks.explosions_done == done_before + 4, "after the choice the rest resolves")
	# clear() during a drain: the running blast is atomic, nothing after it.
	# The bystander stands 1 m from the FIRST victim (the first blast's centre).
	var bystander := spawn(arena, WALKER, Vector3(14.0, 0.0, -13.0), 10.0)
	_hook_calls = 0
	marks.blast_executed.connect(_clear_on_first_blast)
	done_before = marks.explosions_done
	var victims := await queue_blasts(arena, payloads, 4, Vector3(14.0, 0.0, -14.0))
	check(victims.size() == 4 and marks.pending_count() == 4, "four more blasts queued")
	await physics(3)
	marks.blast_executed.disconnect(_clear_on_first_blast)
	check(marks.explosions_done == done_before + 1 and marks.pending_count() == 0,
		"clear() inside blast 1: exactly one resolved, the rest dropped unexecuted")
	check(health_lost(bystander) > 0.0, "the running blast still hit its selected target (atomic)")
	# Travel clears; the result freezes.
	await queue_blasts(arena, payloads, 2, Vector3(-14.0, 0.0, 22.0))
	check(marks.pending_count() == 2, "two pending before travel")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	await frames(10)
	check(marks.pending_count() == 0, "travel cleared the queue")
	await physics(3)
	var after_travel := marks.explosions_done
	await queue_blasts(arena, payloads, 2, Vector3(-6.0, 0.0, 6.0))
	var pending_at_result := marks.pending_count()
	arena.finish_run(false, &"hit")
	await frames(10)
	await physics(4)
	check(int(arena.flow_state) == FLOW_RESULT and marks.explosions_done == after_travel and marks.pending_count() == pending_at_result,
		"the result freezes the queue (no blast after the result)")


# -------------------------------------------------------------- budgets --

func _test_budgets() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies")
	var payloads := marking_payloads(arena)
	var marks: PowderMarks = arena.combat.powder_marks
	var walkers: Array[Node3D] = []
	var bloateds: Array[Node3D] = []
	for index in range(33):
		walkers.append(spawn(arena, WALKER, Vector3(-30.0 + float(index % 11) * 3.0, 0.0, 12.0 + floorf(float(index) / 11.0) * 3.0), 1.0))
	for index in range(20):
		bloateds.append(spawn(arena, BLOATED, Vector3(-30.0 + float(index % 10) * 3.0, 0.0, -14.0 - floorf(float(index) / 10.0) * 3.0), 1.0))
	await physics(2)
	# Only the first 32 are marked now: PowderMarks keeps at most MAX_MARKS
	# (32) marks and a 33rd mark would evict the OLDEST one (no blast). The
	# 33rd walker is marked after the first 32 deaths consumed their marks,
	# still inside the same synchronous burst (no physics step in between).
	for index in range(PowderMarks.MAX_MARKS):
		mark(arena, walkers[index], payloads)
	check(marks.mark_count() == PowderMarks.MAX_MARKS and marks.marks_replaced == 0
		and not marks.is_marked(walkers[32]), "32 marks before the burst (none evicted; the 33rd walker unmarked)")
	var rejected_before: int = arena.hazards.requests_rejected
	# ONE frame: 32 blasts, 20 puddle requests, then the 33rd blast.
	for index in range(32):
		walkers[index].call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	for bloated in bloateds:
		bloated.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	check(marks.pending_count() == PowderMarks.MAX_QUEUE and marks.overflowed == 0,
		"32 blasts queued; the puddle flood took no blast slot")
	check(int(arena.hazards.pending_count()) == 16 and int(arena.hazards.requests_rejected) == rejected_before + 4,
		"16 puddle requests accepted this frame, 4 refused at the field's own cap")
	# Same synchronous burst: the 33rd walker is marked only now (its mark
	# cannot evict a pending one: the first 32 marks were consumed), then dies.
	mark(arena, walkers[32], payloads)
	check(marks.is_marked(walkers[32]) and marks.marks_replaced == 0, "the 33rd walker is marked without evicting a mark")
	walkers[32].call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	check(marks.overflowed == 1 and marks.pending_count() == PowderMarks.MAX_QUEUE and int(arena.hazards.pending_count()) == 16,
		"the 33rd blast overflows only the blast queue")
	var queue_diag := marks.queue_diagnostics()
	var field_diag: Dictionary = arena.hazards.request_queue_diagnostics()
	check(int(queue_diag["capacity"]) == 32 and int(field_diag["capacity"]) == 16 and int(queue_diag["overflowed"]) == 1
		and int(field_diag["overflowed"]) == 0, "two separate kernels with their own caps and counters")
	await process_frame
	check(puddles(arena).size() <= 6 and hazard_nodes(arena) <= 12, "the flush respects the per-kind (6) and node (12) caps")
	check(int(arena.kill_count) >= 53, "all 53 genuine kills were counted")


# -------------------------------------------------------------- density --

func _test_density() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark rank 1 applies")
	var payloads := marking_payloads(arena)
	var marks: PowderMarks = arena.combat.powder_marks
	var victims: Array[Node3D] = []
	for index in range(60):
		var ring := floorf(float(index) / 20.0)
		var angle := TAU * float(index % 20) / 20.0
		var at := Vector3(cos(angle), 0.0, sin(angle)) * (10.0 + ring * 4.0)
		var path := BLOATED if index % 3 == 0 else WALKER
		# XP 0: a collected shard must not open a level-up mid-measurement.
		victims.append(spawn(arena, path, at, 1.0))
	await physics(2)
	var marked := 0
	for index in range(victims.size()):
		if index % 3 == 1:
			mark(arena, victims[index], payloads)
			marked += 1
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var started := Time.get_ticks_usec()
	for victim in victims:
		victim.call("take_attributed_hit", LETHAL_HIT, DamageSource.PROJECTILE)
	var burst_usec := Time.get_ticks_usec() - started
	print("info: density burst of %d genuine deaths took %d usec (information only)" % [victims.size(), burst_usec])
	check(int(arena.kill_count) == kills_before + 60 and int(arena.combat.death_procs_handled) == procs_before + 60,
		"60 genuine deaths: 60 kills and 60 proc claims")
	var ids := {}
	var contexts_ok := true
	for victim in victims:
		var context: DeathContext = victim.call("get_death_context")
		contexts_ok = contexts_ok and context != null and context.victim_id == victim.get_instance_id() and not ids.has(context.victim_id)
		if context != null:
			ids[context.victim_id] = true
	check(contexts_ok and ids.size() == 60, "one distinct frozen context per victim")
	var notices_ok := true
	for victim in victims:
		notices_ok = notices_ok and int(notices.get(victim.get_instance_id(), 0)) == 1
	check(notices_ok, "every victim emitted exactly one `defeated`")
	check(marks.pending_count() == mini(marked, PowderMarks.MAX_QUEUE) and marks.pending_count() <= PowderMarks.MAX_QUEUE,
		"%d marked deaths queued %d blasts (bounded)" % [marked, marks.pending_count()])
	check(int(arena.hazards.pending_count()) == 16, "20 Bloated deaths: 16 requests pending (bounded), the rest refused")
	await sync_physics()
	var worst := 0
	var steps_taken := 0
	while marks.pending_count() > 0 and steps_taken < 20:
		var before := marks.explosions_done
		await physics_frame
		steps_taken += 1
		worst = maxi(worst, marks.explosions_done - before)
	check(worst <= PowderMarks.MAX_EXPLOSIONS_PER_STEP and worst >= 1, "at most four explosions per physics step (%d)" % worst)
	check(marks.pending_count() == 0 and steps_taken <= int(ceilf(float(marked) / 4.0)) + 1,
		"every blast resolved within the bounded number of steps (%d)" % steps_taken)
	await frames(2)
	check(puddles(arena).size() <= 6 and hazard_nodes(arena) <= 12, "the hazard caps hold after the burst")
	check(marks.explosions_queued == marked and marks.marks_consumed_without_blast == 0,
		"no blast kill detonated anything else (no chain)")
	check(marks.max_queue_seen <= PowderMarks.MAX_QUEUE, "the blast queue never exceeded 32")


# --------------------------------------------------------------- reaper --

func _test_reaper() -> void:
	var arena: Node = await new_arena(REAPER)
	var source := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 1.0)
	var recipient := spawn(arena, WALKER, Vector3(0.0, 0.0, 5.6), 50.0)
	await physics(2)
	# x100 enemy-health unit: absolute damage only is x100 -- the bleed
	# TOTAL 2.0 -> 200.0 and the lethal MELEE hit 5.0 -> 500.0 against the
	# 100 HP Walker (was 1 HP). Duration 2.0 s, 1 stack, 1 spread target and
	# the 3.0 m radius are not damage and stay unchanged.
	source.call("apply_bleed", 200.0, 2.0, 1, 1, 3.0)
	var death_point := source.global_position
	move_before_arena(arena, source, Vector3(0.0, 0.0, -12.0))
	var soul_before: int = arena.combat.soul_kills_reported
	var requested_before: int = arena.combat.bleed_spread.requested
	source.call("take_attributed_hit", 500.0, DamageSource.MELEE)
	check(int(arena.combat.soul_kills_reported) == soul_before + 1, "the MELEE kill counted Soul Harvest once")
	check(int(arena.combat.bleed_spread.requested) == requested_before + 1 and int(arena.combat.bleed_spread.pending_count()) == 1,
		"one spread request queued")
	var pending: Array = arena.combat.bleed_spread.get("_pending")
	check(pending.size() == 1 and flat_near((pending[0] as Dictionary)["position"] as Vector3, death_point),
		"the spread starts at the FROZEN death point, not at the moved corpse")
	await physics(2)
	check((recipient.get("inherited_bleed") as Array).size() == 1, "the neighbour at the death point received the spread")
