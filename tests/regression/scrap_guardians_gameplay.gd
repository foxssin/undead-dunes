extends SceneTree

# ---------------------------------------------------------------------------
# SCRAP GUARDIANS GAMEPLAY (Scrap Guardians + the ballistic spit extension): the
# equipped passive in REAL composed arenas against REAL Bloated lobs (real
# director spawns, CombatController, HostileProjectiles, physics, the
# player's capsule and the existing infection judge). Headless; import the
# project in the editor first.
#
# Determinism: where a section needs a ball to meet a shield, the shield
# orbit PHASE is set once, right after the launch, so that shield k sits on
# the ball's line when the ball reaches the orbit (align_shield; the ball is
# then still far from the orbit, so the re-placed shield sweeps nothing).
# Everything else (the lob, the sweeps, claims, recharge) is untouched
# production. Test Bloateds stand still and are primed (see
# bloated_spit_gameplay.gd); the player's weapon is disarmed unless a section
# needs it.
#
#   equip      bought the genuine way (6 Scattergunner SP after Walking Speed
#              I) and equipped for all three characters: ONE effect, the card
#              joins the pool, equipping takes no slot; owned-but-unequipped
#              composes nothing
#   block      a real descending lob is blocked by the DRAWN shield: one
#              charge, one spark at the block point near the shield, at most
#              one cue, no judge call, no cure / infection / immunity change;
#              the empty pool dims the shields and the next ball passes to the
#              player (no invisible immunity); one charge back after 4 s
#   order      a wall in front of the shield stops the ball without spending
#              a charge; two balls arriving together on the last charge: one
#              block, the other reaches the player; player bullets are never
#              intercepted
#   ranks      I 3 s, II a third DRAWN shield, III two charges without a free
#              one; ranks are run-only
#   triple     Warden + Sentinel + Scrap on Shared Passive Slots III for all
#              three characters: three effects, independent ranks
#   lifecycle  pause / a choice freeze charges and countdown (no catch-up),
#              travel hides shields and keeps charges + rank, RESULT closes,
#              Restart composes a fresh base form, Title leaves nothing
#   density    300 real enemies (Bloateds included) with all three passives
#              at rank III and a 240-enemy walled pocket: bounded spit
#              warnings / balls / casts, measured microseconds of the hostile
#              pool + shields (DENSITY lines)
#
# Summary: "SCRAP GUARDIANS GAMEPLAY checks=N failures=M sections=K/7"; exit
# 1 on any failure. All four persistence leases; in-memory profile stores;
# real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/scrap_guardians_gameplay.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const HostileScript := preload("res://scripts/combat/hostile_projectiles.gd")
const SpitScript := preload("res://scripts/combat/spit_projectile.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const BULLET_SCENE := "res://scenes/combat/bullet.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const STATE_WARNING := 1
const CARD := &"scrap_guardians"
const SPIT_RADIUS := 0.22
# The Bloated's flat distance for the descending block proof and the wall
# throw. With the shipped lob (6 m/s, 35 deg, 0.9 m release ~1 m in front of
# the body) a 4.5 m throw peaks INSIDE the 2.2 m orbit and meets the shield
# still rising; from 6.5 m the apex lies ~3.1 m out, so the ball reaches the
# shield coming down. 6.5 m stays inside the spit's 3..7 m range, 9 m flat and
# 1.5 s lifetime (checked against the real lob in the sections).
const BLOCK_DISTANCE := 6.5
# The test wall's centre distance from the hero: between the launch point and
# the shield's contact sphere (orbit + contact radius), so it is met FIRST.
const WALL_DISTANCE := 3.2
const DENSITY_AVERAGE_LIMIT_USEC := 4000
const DENSITY_PEAK_LIMIT_USEC := 25000
const SECTION_MINIMUMS := {"equip": 12, "block": 16, "order": 10, "ranks": 8, "triple": 12, "lifecycle": 14, "density": 12}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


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
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("equip")
	await _test_equip()
	end_section()
	begin_section("block")
	await _test_block()
	end_section()
	begin_section("order")
	await _test_order()
	end_section()
	begin_section("ranks")
	await _test_ranks()
	end_section()
	begin_section("triple")
	await _test_triple()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("density")
	await _test_density()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("SCRAP GUARDIANS GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func fresh_profile(equip_for: Array = [], triple: bool = false, buy: bool = true) -> bool:
	# A new in-memory lease. Scrap Guardians is bought the GENUINE way
	# (Scattergunner SP: Walking Speed I + 6). triple: Warden Blades and
	# Sentinel Revolvers too, Shared Passive Slots II + III; slots Warden,
	# Sentinel, Scrap.
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 60 * 1800)
	var ok := true
	if buy:
		ok = bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.passive.scrap_guardians").ok)
	if triple:
		ok = ok and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
			and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers").ok) \
			and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
			and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok)
	for character_id: Variant in equip_for:
		if triple:
			ok = ok and bool(gp.equip_passive(StringName(character_id), 0, WardenRules.ID).ok) \
				and bool(gp.equip_passive(StringName(character_id), 1, SentinelRules.ID).ok) \
				and bool(gp.equip_passive(StringName(character_id), 2, Rules.ID).ok)
		else:
			ok = ok and bool(gp.equip_passive(StringName(character_id), 0, Rules.ID).ok)
	return ok


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 9191)
	arena.set("upgrade_seed", 9292)
	arena.set("area_seed", 93)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9393)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("passives") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	disarm(arena)
	await physics(2)
	return arena


func disarm(arena: Node) -> void:
	arena.player.set("combat_enabled", false)


func scrap_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).scrap if arena != null and arena.get("passives") != null else null


func hostile_of(arena: Node) -> Node:
	return arena.combat.hostile


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func rank_up(arena: Node, card: StringName, count: int) -> bool:
	var ok := true
	for index in range(count):
		ok = ok and bool(arena.player.upgrades.apply(card))
	return ok


func corridor_clear(arena: Node, direction: Vector3, distance: float) -> bool:
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	var side := Vector3(-direction.z, 0.0, direction.x) * 0.8
	for height: float in [0.9, 2.4]:
		for offset: Vector3 in [Vector3.ZERO, side, -side]:
			var start := hero.global_position + Vector3.UP * height + offset
			var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)
			if not space.intersect_ray(query).is_empty():
				return false
	return true


func clear_direction(arena: Node, distance: float, both_ways: bool = false, skip: Array[Vector3] = []) -> Vector3:
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var taken := false
		for other in skip:
			taken = taken or direction.dot(other) > 0.75
		if taken:
			continue
		if corridor_clear(arena, direction, distance) and (not both_ways or corridor_clear(arena, -direction, distance)):
			return direction
	return Vector3.RIGHT


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1000.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		if enemy.get("spit") != null:
			enemy.set("screen_check_override", 1)
	return enemy


func prime(bloated: Node3D) -> void:
	bloated.set("spit_age", 10.0)
	bloated.set("spit_visible_time", 5.0)
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)


func wait_shots(bloated: Node3D, count: int, max_seconds: float) -> bool:
	for index in range(steps(max_seconds)):
		if int(bloated.get("spit_shots")) >= count:
			return true
		await physics_frame
	return int(bloated.get("spit_shots")) >= count


func wait_state(bloated: Node3D, state: int, max_seconds: float) -> bool:
	for index in range(steps(max_seconds)):
		if int(bloated.get("spit_state")) == state:
			return true
		await physics_frame
	return int(bloated.get("spit_state")) == state


func live_spits(hostile: Node) -> Array[SpitScript]:
	var result: Array[SpitScript] = []
	for node: Node3D in hostile.get("slots"):
		if bool(node.get("active")):
			result.append(node as SpitScript)
	return result


func wait_spits_done(hostile: Node, max_seconds: float) -> void:
	for index in range(steps(max_seconds)):
		if int(hostile.call("active_count")) == 0:
			return
		await physics_frame


func outcomes(hostile: Node) -> Array:
	var names: Array = []
	for entry: Dictionary in hostile.get("outcome_log"):
		names.append(StringName(entry.get("outcome", &"")))
	return names


func orbit_crossing(arena: Node, spit: SpitScript) -> float:
	# The lob time at which the ball first reaches the orbit radius; -1 = never.
	var hero: Node3D = arena.player
	if spit == null:
		return -1.0
	var t := spit.age
	while t <= spit.lob_time:
		if flat(spit.point_at(t), hero.global_position) <= Rules.ORBIT_RADIUS:
			return t
		t += 0.002
	return -1.0


func spit_envelope_ok(arena: Node, spit: SpitScript, distance: float) -> bool:
	# The throw distance lies inside the shipped spit range and the real lob
	# inside its lifetime, and the ball DESCENDS where it crosses the orbit.
	var attack: Resource = (load(BLOATED) as Resource).get("spit_attack")
	var crossing := orbit_crossing(arena, spit)
	return attack != null and distance >= float(attack.get("min_range")) and distance <= float(attack.get("max_range")) \
		and spit.lob_time <= float(attack.get("lifetime")) and crossing >= 0.0 \
		and spit.point_at(crossing + 0.01).y < spit.point_at(crossing).y


func align_shield(arena: Node, spit: SpitScript, index: int) -> bool:
	# See the header: the orbit phase so that shield `index` sits on the
	# ball's line when the ball reaches the orbit radius.
	var effect := scrap_of(arena)
	var hero: Node3D = arena.player
	if effect == null or spit == null:
		return false
	var crossing := orbit_crossing(arena, spit)
	if crossing < 0.0:
		return false
	var at := spit.point_at(crossing)
	var angle := atan2(at.z - hero.global_position.z, at.x - hero.global_position.x)
	var count := int(effect.get("shield_total"))
	var phase := angle - TAU * float(index) / float(count) - Rules.angular_speed() * (crossing - spit.age)
	effect.set("phase", wrapf(phase, 0.0, TAU))
	return true


func nearest_shield(effect: RefCounted, point: Vector3) -> float:
	var best := INF
	for spot: Vector3 in effect.call("shield_positions"):
		best = minf(best, spot.distance_to(point))
	for spot: Vector3 in effect.call("previous_positions"):
		best = minf(best, spot.distance_to(point))
	return best


func add_wall(arena: Node, center: Vector3, size: Vector3, facing: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "ScrapTestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	if facing.length_squared() > 0.0001:
		body.global_basis = Basis.looking_at(Vector3(facing.x, 0.0, facing.z).normalized(), Vector3.UP)
	return body


func throw_at_player(arena: Node, direction: Vector3, distance: float, shield_index: int = 0, align: bool = true) -> SpitScript:
	# One primed Bloated, its warning, its real lob; the shield aligned.
	var bloated := spawn(arena, BLOATED, direction * distance)
	if bloated == null:
		return null
	prime(bloated)
	if not await wait_shots(bloated, 1, 1.6):
		return null
	var spits := live_spits(hostile_of(arena))
	var spit: SpitScript = spits[spits.size() - 1] if not spits.is_empty() else null
	if align and spit != null:
		align_shield(arena, spit, shield_index)
	return spit


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	check(fresh_profile(CHARACTER_IDS), "Scrap Guardians bought with 7 Scattergunner SP and equipped for all three characters")
	for index in range(CHARACTER_IDS.size()):
		var who := CHARACTER_IDS[index]
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the arena composed" % who):
			return
		var controller: Node = arena.passives
		check(controller.has_passive(Rules.ID) and scrap_of(arena) != null and controller.warden == null and controller.sentinel == null,
			"%s: ONE Scrap effect" % who)
		check(arena.meta_build.equipped_passives() == [Rules.ID], "%s: the frozen build holds the loadout" % who)
		check(arena.player.upgrades.get_eligible_ids().has(CARD) and arena.player.upgrades.get_selected_count() == 0,
			"%s: the card joins the pool; equipping takes no slot" % who)
		await physics(6)
		check(int((controller.scrap_view as Node).call("visible_shields")) == 2 and bool((controller.scrap_view as Node).get("armed_look")),
			"%s: two bright shields" % who)
	var frozen: Node = await new_arena(SCATTERGUNNER)
	var edit: Dictionary = gp.equip_passive(&"scattergunner", 0, &"")
	check(not bool(edit.ok) and StringName(edit.reason) == &"run_active" and scrap_of(frozen) != null,
		"loadout edits are refused during a run")
	fresh_profile([], false, true)
	var owned: Node = await new_arena(SCATTERGUNNER)
	check(scrap_of(owned) == null and (owned.passives as Node).get_child_count() == 0
		and owned.player.upgrades.check_rank_up(CARD) == UpgradeState.REASON_NOT_IN_POOL, "owned but not equipped: nothing, no card")
	fresh_profile([], false, false)
	check(not bool(gp.equip_passive(&"scattergunner", 0, Rules.ID).ok), "an unbought passive cannot be equipped")


# ------------------------------------------------------------------ block --

func _test_block() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the block arena composed"):
		return
	var effect := scrap_of(arena)
	var hostile := hostile_of(arena)
	var view: Node = (arena.passives as Node).scrap_view
	await physics(4)
	arena.run_state.immunity_remaining = 0.0
	arena.run_state.cures = 1
	var cue_before := int((ga.sfx_counts as Dictionary).get(Rules.BLOCK_SFX, 0))
	var direction := clear_direction(arena, BLOCK_DISTANCE)
	var spit := await throw_at_player(arena, direction, BLOCK_DISTANCE, 0)
	if not require(spit != null, "a real lob is thrown"):
		return
	check(spit_envelope_ok(arena, spit, BLOCK_DISTANCE),
		"the %.1f m lob is inside the spit range / lifetime and descends at the orbit" % BLOCK_DISTANCE)
	var flight := spit.context.flight_id
	var vy_at_block := 0.0
	for index in range(steps(1.5)):
		if not spit.active:
			break
		vy_at_block = spit.velocity().y
		await physics_frame
	var entries: Array = hostile.get("outcome_log")
	var last: Dictionary = entries[entries.size() - 1] if not entries.is_empty() else {}
	check(StringName(last.get("outcome", &"")) == &"blocked" and int(hostile.get("blocked")) == 1, "a DRAWN shield blocked the real lob")
	check(vy_at_block < 0.0, "the ball was coming down when it was blocked (vy %.2f)" % vy_at_block)
	var point: Vector3 = last.get("point", Vector3.INF)
	check(nearest_shield(effect, point) <= Rules.contact_radius(SPIT_RADIUS) + 0.1,
		"the block point lies at a drawn shield (%.2f m)" % nearest_shield(effect, point))
	check(int(effect.get("blocks")) == 1 and int(effect.get("charges")) == 0, "exactly one charge spent")
	var block_entries: Array = effect.call("block_log")
	check(block_entries.size() == 1 and int(block_entries[0].flight) == flight, "the block names this very flight")
	check(int(hostile.get("player_contacts")) == 0 and int(arena.combat.get("hostile_judged")) == 0, "a block never reaches the judge")
	check(int(arena.run_state.cures) == 1 and int(arena.run_state.cures_used) == 0 and not bool(arena.run_state.infected)
		and float(arena.run_state.immunity_remaining) == 0.0, "no cure, infection or immunity from a block")
	check(int(view.get("sparks_shown")) == 1 and int(view.call("visible_sparks")) >= 1, "one spark at the block")
	check(int(effect.get("cue_requests")) == 1 and int((ga.sfx_counts as Dictionary).get(Rules.BLOCK_SFX, 0)) - cue_before <= 1,
		"at most one block cue")
	await physics(2)
	check(not bool(view.get("armed_look")) and int(view.call("visible_shields")) == 2, "empty: both shields stay drawn, DIMMED")
	# Empty: the next ball passes the aligned shield and reaches the player.
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var through := await throw_at_player(arena, direction, 4.5, 0)
	check(through != null, "a second lob while empty")
	await wait_spits_done(hostile, 1.5)
	check(int(hostile.get("blocked")) == 1 and int(hostile.get("player_contacts")) == 1, "an empty pool blocks nothing: the ball hits")
	check(int(effect.get("charges")) == 0 and int(effect.get("blocks")) == 1, "nothing was spent while empty")
	# One charge back after 4 s of active time.
	var left := float(effect.get("recharge_left"))
	await physics(steps(maxf(left - 0.2, 0.0)))
	check(int(effect.get("charges")) == 0, "still empty just before the 4 s")
	await physics(steps(0.4))
	check(int(effect.get("charges")) == 1 and bool(view.get("armed_look")), "one charge back; the shields are bright again")
	check(int(effect.get("intercept_queries")) >= 1 and int(hostile.get("interceptor_queries")) >= 1,
		"only the pool's own spits asked the shields")


# ------------------------------------------------------------------ order --

func _test_order() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the order arena composed"):
		return
	var effect := scrap_of(arena)
	var hostile := hostile_of(arena)
	var hero: Node3D = arena.player
	await physics(4)
	var direction := clear_direction(arena, BLOCK_DISTANCE, true)
	# A wall in front of the shield: no charge spent. The wall stands
	# between the launch point and the shield's contact sphere, so the ball
	# meets the wall first (the shield is aligned on the same line).
	check(WALL_DISTANCE - 0.1 > Rules.ORBIT_RADIUS + Rules.contact_radius(SPIT_RADIUS)
		and WALL_DISTANCE + 0.1 + SPIT_RADIUS < BLOCK_DISTANCE - 1.0,
		"the test wall lies outside the shield contact sphere and clear of the launch point")
	var bloated := spawn(arena, BLOATED, direction * BLOCK_DISTANCE)
	prime(bloated)
	await wait_state(bloated, STATE_WARNING, 0.5)
	var wall := add_wall(arena, hero.global_position + direction * WALL_DISTANCE + Vector3.UP * 1.5, Vector3(3.0, 3.0, 0.2), direction)
	await wait_shots(bloated, 1, 1.2)
	var walled := live_spits(hostile)
	check(walled.size() == 1 and spit_envelope_ok(arena, walled[0], BLOCK_DISTANCE),
		"a real ball is in flight towards the wall")
	if not walled.is_empty():
		align_shield(arena, walled[0], 0)
	await wait_spits_done(hostile, 1.5)
	check(outcomes(hostile).has(&"wall") and int(hostile.get("blocked")) == 0 and int(effect.get("charges")) == 1,
		"the wall in front of the shield stopped the ball; no charge spent")
	check(int(effect.get("claims_refused")) == 0 and int(hostile.get("player_contacts")) == 0, "no claim, no contact")
	wall.queue_free()
	arena.combat.clear_transient_actors(null)
	await physics(3)
	# Two balls on the last charge: opposite Bloateds, opposite shields.
	var east := spawn(arena, BLOATED, direction * 4.5)
	var west := spawn(arena, BLOATED, -direction * 4.5)
	if not require(east != null and west != null, "two opposite Bloateds"):
		return
	prime(east)
	prime(west)
	await wait_shots(east, 1, 1.6)
	await wait_shots(west, 1, 0.3)
	var pair := live_spits(hostile)
	check(pair.size() == 2, "two balls fly at once")
	if pair.size() == 2:
		align_shield(arena, pair[0], 0)
	var blocked_before := int(hostile.get("blocked"))
	var contacts_before := int(hostile.get("player_contacts"))
	await wait_spits_done(hostile, 1.6)
	check(int(hostile.get("blocked")) - blocked_before == 1 and int(effect.get("blocks")) == 1,
		"one charge: exactly ONE of the two balls was blocked")
	check(int(hostile.get("player_contacts")) - contacts_before == 1, "the other one reached the player")
	check(int(effect.get("charges")) == 0 and int(effect.get("duplicate_claims")) == 0, "the last charge was spent once")
	# Player bullets are never intercepted: real bullets fired from the
	# player through the orbit (with a charge ready) reach their target.
	arena.combat.clear_transient_actors(null)
	await physics(steps(Rules.BASE_RECHARGE + 0.3))
	check(int(effect.get("charges")) == 1, "the charge is back before the bullets")
	var queries := int(effect.get("intercept_queries"))
	var aim := clear_direction(arena, 5.0)
	var tank := spawn(arena, TANK, aim * 4.0)
	await physics(2)
	var bullet_scene := load(BULLET_SCENE) as PackedScene
	for index in range(6):
		var bullet := bullet_scene.instantiate() as Node3D
		bullet.call("configure", null, false, 0)
		bullet.set("direction", aim)
		arena.add_child(bullet)
		bullet.global_position = hero.global_position + Vector3.UP * 0.9
		await physics(5)
	await physics(steps(0.4))
	# x100 enemy-health unit: 3 legacy
	# points of bullet damage are 300 (the same three Pistol hits).
	check(tank != null and float(tank.get("max_health")) - float(tank.get("health")) >= 300.0, "player bullets cross the orbit and hit")
	check(int(effect.get("intercept_queries")) == queries and int(effect.get("charges")) == 1 and int(effect.get("blocks")) == 1,
		"player bullets never ask or spend the shields")


# ------------------------------------------------------------------ ranks --

func _test_ranks() -> void:
	fresh_profile([&"scattergunner"])
	var arena: Node = await new_arena(SCATTERGUNNER)
	if not require(arena != null, "the ranks arena composed"):
		return
	var effect := scrap_of(arena)
	var view: Node = (arena.passives as Node).scrap_view
	await physics(3)
	check(rank_up(arena, CARD, 1), "rank I chosen")
	await physics(2)
	check(int(effect.get("rank")) == 1 and is_equal_approx(Rules.recharge_seconds(int(effect.get("rank"))), 3.0), "rank I: 3 s recharge")
	effect.call("claim_block", 70001, 0, (effect.call("shield_positions") as Array)[0])
	await physics(steps(2.8))
	check(int(effect.get("charges")) == 0, "empty before 3 s")
	await physics(steps(0.4))
	check(int(effect.get("charges")) == 1, "back within 3 s")
	check(rank_up(arena, CARD, 1), "rank II chosen")
	await physics(3)
	check(int(effect.get("shield_total")) == 3 and int(view.call("visible_shields")) == 3, "rank II: a third DRAWN shield")
	check(rank_up(arena, CARD, 1), "rank III chosen")
	await physics(2)
	check(int(effect.call("capacity")) == 2 and int(effect.get("charges")) == 1, "rank III: capacity 2, no free charge")
	await physics(steps(3.2))
	check(int(effect.get("charges")) == 2, "the second charge after 3 s")
	check(not rank_up(arena, CARD, 1) and int((arena.passives as Node).passive_rank(Rules.ID)) == 3, "no rank IV")
	var next: Node = await new_arena(SCATTERGUNNER)
	check(int(scrap_of(next).get("rank")) == 0 and int(scrap_of(next).get("charges")) == 1, "a new run starts at the base form, full")


# ----------------------------------------------------------------- triple --

func _test_triple() -> void:
	check(fresh_profile(CHARACTER_IDS, true), "Warden + Sentinel + Scrap equipped for all three (Shared Passive Slots III)")
	for index in range(CHARACTER_IDS.size()):
		var who := CHARACTER_IDS[index]
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the triple arena composed" % who):
			return
		var controller: Node = arena.passives
		check(controller.warden != null and controller.sentinel != null and controller.scrap != null and controller.get_child_count() == 3
			and arena.meta_build.equipped_passives() == [WardenRules.ID, SentinelRules.ID, Rules.ID], "%s: three effects, loadout order" % who)
		rank_up(arena, CARD, 2)
		rank_up(arena, &"sentinel_revolvers", 1)
		check(int(controller.passive_rank(Rules.ID)) == 2 and int(controller.passive_rank(SentinelRules.ID)) == 1
			and int(controller.passive_rank(WardenRules.ID)) == 0 and arena.player.upgrades.get_selected_count() == 2,
			"%s: independent ranks, one slot per improved family" % who)
		await physics(6)
		check(int((controller.scrap_view as Node).call("visible_shields")) == 3 and (controller.owned_visuals() as Array).size() <= 3 + 6 + 1 + 26 + 7,
			"%s: three shields drawn; pooled visuals only" % who)
	var all_three: Node = current_scene
	check(controller_hud_names(all_three) == 3, "the HUD lists all three passives")


func controller_hud_names(arena: Node) -> int:
	var hud: Dictionary = (arena.passives as Node).call("hud_state")
	return (hud.get("passives", []) as Array).size()


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var controller: Node = arena.passives
	var effect := scrap_of(arena)
	await physics(4)
	rank_up(arena, CARD, 1)
	await physics(2)
	effect.call("claim_block", 80001, 0, (effect.call("shield_positions") as Array)[0])
	# Pause.
	arena.toggle_pause()
	var left := float(effect.get("recharge_left"))
	var steps_paused := int(effect.get("steps"))
	await physics(40)
	check(float(effect.get("recharge_left")) == left and int(effect.get("steps")) == steps_paused, "pause freezes the countdown")
	arena.toggle_pause()
	disarm(arena)
	await physics(1)
	check(left - float(effect.get("recharge_left")) <= Rules.MAX_STEP + 0.0001, "no catch-up after the pause")
	# A real level-up choice.
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE, "a real level-up choice is open")
	var choice_left := float(effect.get("recharge_left"))
	await physics(40)
	check(float(effect.get("recharge_left")) == choice_left, "a choice freezes the countdown")
	var offer: Array[StringName] = arena.level_ups.current_offer
	if offer.has(CARD):
		arena.level_ups.choose(CARD)
	elif not offer.is_empty():
		arena.level_ups.choose(offer[0])
	await frames(4)
	disarm(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run resumes")
	# Travel: shields hidden, charges / countdown / rank kept.
	var rank_before := int(controller.passive_rank(Rules.ID))
	var charges_before := int(effect.get("charges"))
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			shown_during += int((controller.scrap_view as Node).call("visible_shields"))
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0, "no shield shows during AREA_TRAVEL")
	check(int(effect.get("transient_resets")) >= 1 and int(effect.get("charges")) >= charges_before
		and int(controller.passive_rank(Rules.ID)) == rank_before, "travel keeps charges (nothing refilled for free) and the rank")
	await physics(6)
	check(scrap_of(arena) == effect and int((controller.scrap_view as Node).call("visible_shields")) == int(effect.get("shield_total")),
		"the SAME shields return in the new area")
	# Restart.
	var old_controller: Node = controller
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	check(scrap_of(fresh) != null and int(scrap_of(fresh).get("rank")) == 0 and int(scrap_of(fresh).get("charges")) == 1,
		"Restart: a fresh base form with a full charge")
	check(_count_named(root, "ScrapGuardiansView") == 1, "exactly one Scrap view after Restart")
	# Result: closed, hidden, no block afterwards.
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	fresh.combat.clear_transient_actors(null)
	disarm(fresh)
	await physics(3)
	var result_effect := scrap_of(fresh)
	fresh.finish_run(false, &"hit")
	check(bool(result_effect.get("closed")) and not bool(result_effect.call("is_armed")), "RESULT closes the shields at once")
	await frames(6)
	await physics(20)
	check(int(fresh.flow_state) == FLOW_RESULT and (fresh.passives as Node).owned_visuals().is_empty(), "nothing shows under the result")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(_count_named(root, "ScrapGuardiansView") == 0 and _count_named(root, "HostileProjectiles") == 0,
		"no Scrap view or hostile pool survives at the Title")


func _count_named(node: Node, wanted: String) -> int:
	var count := 1 if node.name == wanted else 0
	for child in node.get_children():
		count += _count_named(child, wanted)
	return count


# ---------------------------------------------------------------- density --

func _crowd(arena: Node, count: int, inner: float, outer: float, seed_value: int, bloated_every: int) -> Dictionary:
	# Returns {"spawned": n, "bloateds": [...]}; every bloated_every-th enemy
	# is a primed Bloated 3.5 .. 6.5 m away (a maximal spit load).
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var bloateds: Array[Node3D] = []
	var spawned := 0
	for index in range(count):
		var angle := rng.randf() * TAU
		var distance := lerpf(inner, outer, sqrt(rng.randf()))
		var path := WALKER
		if index % bloated_every == 0:
			path = BLOATED
			distance = lerpf(3.5, 6.5, rng.randf())
		elif index % 3 == 0:
			path = TANK
		var enemy := spawn(arena, path, Vector3(cos(angle), 0.0, sin(angle)) * distance, 1.0e5)
		if enemy != null:
			spawned += 1
			if path == BLOATED:
				prime(enemy)
				bloateds.append(enemy)
	return {"spawned": spawned, "bloateds": bloateds}


func _bench(arena: Node, calls: int) -> Dictionary:
	# The hostile pool + the shields, synchronously, against the real space.
	var hostile := hostile_of(arena)
	var effect := scrap_of(arena)
	var rank := int((arena.passives as Node).passive_rank(Rules.ID))
	var total := 0
	var peak := 0
	for index in range(calls):
		var start := Time.get_ticks_usec()
		effect.call("advance", 1.0 / 60.0, rank)
		hostile.call("advance", 1.0 / 60.0)
		var spent := Time.get_ticks_usec() - start
		total += spent
		peak = maxi(peak, spent)
	return {"average": float(total) / float(maxi(1, calls)), "peak": peak}


func _spit_budgets(hostile: Node, label: String) -> void:
	check(int(hostile.get("max_warnings")) <= HostileScript.MAX_WARNINGS, "%s: at most 2 warnings (%d)" % [label, int(hostile.get("max_warnings"))])
	check(int(hostile.get("max_active")) <= HostileScript.MAX_PROJECTILES, "%s: at most 12 balls (%d)" % [label, int(hostile.get("max_active"))])
	check(int(hostile.get("max_shape_casts_in_step")) <= HostileScript.MAX_PROJECTILES * SpitScript.MOTION_PIECES + 3,
		"%s: bounded world casts per step (%d)" % [label, int(hostile.get("max_shape_casts_in_step"))])


func _test_density() -> void:
	fresh_profile([&"gunslinger", &"desert_reaper"], true)
	var arena: Node = await new_arena(GUNSLINGER)
	if not require(arena != null, "the density arena composed"):
		return
	rank_up(arena, &"warden_blades", 3)
	rank_up(arena, &"sentinel_revolvers", 3)
	rank_up(arena, CARD, 3)
	var director: Node = arena.director
	var shipped_cap := int(director.max_enemies)
	check(shipped_cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the arena starts with the shipped cap (%d)" % shipped_cap)
	director.max_enemies = DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES
	var crowd := _crowd(arena, 300, 0.8, 8.0, 3113, 12)
	var spawned := int(crowd.spawned)
	var bloateds: Array = crowd.bloateds
	check(spawned == 300 and bloateds.size() >= 20, "exactly 300 real enemies, %d of them Bloateds" % bloateds.size())
	var hostile := hostile_of(arena)
	var effect := scrap_of(arena)
	var frame_start := Time.get_ticks_usec()
	await physics(steps(4.0))
	var frame_usec := float(Time.get_ticks_usec() - frame_start) / float(maxi(1, steps(4.0)))
	check(int(hostile.get("launched")) >= 2, "the crowd's Bloateds really spit (%d balls)" % int(hostile.get("launched")))
	_spit_budgets(hostile, "300 crowd")
	check(int(effect.get("rank")) == 3 and int(effect.get("shield_total")) == 3, "Scrap rank III with three shields")
	var bench := _bench(arena, 120)
	print("DENSITY scrap_crowd300 enemies=%d bloateds=%d avg_usec=%.1f peak_usec=%d frame_usec=%.1f launched=%d blocked=%d max_active=%d max_casts=%d" % [
		spawned, bloateds.size(), float(bench.average), int(bench.peak), frame_usec, int(hostile.get("launched")),
		int(hostile.get("blocked")), int(hostile.get("max_active")), int(hostile.get("max_shape_casts_in_step"))])
	check(float(bench.average) <= DENSITY_AVERAGE_LIMIT_USEC, "300 crowd: pool + shields average %.1f us" % float(bench.average))
	check(int(bench.peak) <= DENSITY_PEAK_LIMIT_USEC, "300 crowd: pool + shields peak %d us" % int(bench.peak))
	director.max_enemies = shipped_cap
	check(int(director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the fixture cap override is restored")
	# A 240-enemy walled pocket.
	var pocket: Node = await new_arena(REAPER)
	if not require(pocket != null, "the pocket arena composed"):
		return
	rank_up(pocket, &"warden_blades", 2)
	rank_up(pocket, &"sentinel_revolvers", 3)
	rank_up(pocket, CARD, 3)
	var hero: Node3D = pocket.player
	for side_offset: Vector3 in [Vector3(4.5, 0.9, 0.0), Vector3(-4.5, 0.9, 0.0)]:
		add_wall(pocket, hero.global_position + side_offset, Vector3(0.4, 1.8, 9.0))
	add_wall(pocket, hero.global_position + Vector3(0.9, 0.9, 0.0), Vector3(0.12, 1.8, 0.9))
	await physics(2)
	var pocket_crowd := _crowd(pocket, 240, 0.8, 7.5, 2424, 12)
	var pocket_spawned := int(pocket_crowd.spawned)
	var pocket_bloateds: Array = pocket_crowd.bloateds
	check(pocket_spawned >= 220, "a 240-enemy walled pocket (%d)" % pocket_spawned)
	var pocket_hostile := hostile_of(pocket)
	await physics(steps(4.0))
	_spit_budgets(pocket_hostile, "240 pocket")
	var pocket_bench := _bench(pocket, 120)
	print("DENSITY scrap_pocket240 enemies=%d bloateds=%d avg_usec=%.1f peak_usec=%d launched=%d wall_stops=%d spawn_blocked=%d blocked=%d" % [
		pocket_spawned, pocket_bloateds.size(), float(pocket_bench.average), int(pocket_bench.peak), int(pocket_hostile.get("launched")),
		int(pocket_hostile.get("wall_stops")), int(pocket_hostile.get("spawn_blocked")), int(pocket_hostile.get("blocked"))])
	check(float(pocket_bench.average) <= DENSITY_AVERAGE_LIMIT_USEC, "240 pocket: average %.1f us" % float(pocket_bench.average))
	check(int(pocket_bench.peak) <= DENSITY_PEAK_LIMIT_USEC, "240 pocket: peak %d us" % int(pocket_bench.peak))
