extends SceneTree

# ---------------------------------------------------------------------------
# SENTINEL REVOLVERS GAMEPLAY (docs/ARCHITECTURE.md "Passives"): the equipped
# passive in REAL composed arenas (the shipped arena scene, real controllers,
# real enemies, real physics). Headless; import the project in the editor
# first.
#
#   equip       a genuinely bought + equipped Sentinel composes ONE effect for
#               every character; no loadout / owned-but-unequipped = nothing;
#               the run's loadout is frozen; the card joins the pool only
#               when equipped; equipping takes no slot
#   cadence     exactly ONE shot per 0.8 s tick, alternating revolvers, one
#               sound per tick; no target = no shot and nothing stored (one
#               shot when a target appears, never a salvo)
#   projectile  a real shot: 18 m/s per step, fixed direction (no homing),
#               at most 7 m of flight / 0.6 s, expires without a hit when the
#               target is gone; nothing beyond the 7 m range is targeted; the
#               muzzle reach is bounded
#   kills       50 per hit (x100 unit; Walker 100 HP: two hits), PASSIVE death cause, the
#               ONE kill pipeline (kill count, the played character's economy
#               kill), never a direct weapon hit / qualified time; identical
#               damage for all three characters (a maxed Weapon Damage tree
#               changes nothing)
#   walls       no target behind a wall; no shot from a muzzle orbiting behind
#               a wall; a wall stops a shot in flight; an invisible body in
#               the line takes the hit (first body ends the shot, no pierce)
#   ranks       I 8.5 m, II 0.65 s, III two simultaneous 25 shots per tick
#               (different targets preferred, a shared one allowed, still 50
#               per tick), always exactly two revolvers, no rank IV
#   combo       Warden Blades + Sentinel Revolvers (Shared Passive Slots II)
#               for all three characters: both composed, independent ranks
#               and damage; a Warden-only build composes exactly as before
#   lifecycle   pause / a level-up choice freeze (no catch-up), travel clears
#               every live shot and keeps the rank, a result removes every
#               shot (no hidden hit after RESULT), Restart composes a fresh
#               one, Title leaves nothing
#   density     exactly 300 real enemies with BOTH passives at rank III and a
#               240-enemy walled pocket: bounded queries / rays / shots /
#               cues, measured microseconds per advance (DENSITY lines)
#
# Summary: "SENTINEL REVOLVERS GAMEPLAY checks=N failures=M sections=K/9";
# exit 1 on any failure. All four persistence leases; in-memory profile
# stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/sentinel_revolvers_gameplay.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Blocker := preload("res://tests/fixtures/sentinel_blocker.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const CARD := &"sentinel_revolvers"
const WARDEN_CARD := &"warden_blades"
const SECTION_MINIMUMS := {"equip": 14, "cadence": 14, "projectile": 12, "kills": 12, "walls": 12, "ranks": 16,
	"combo": 16, "lifecycle": 16, "density": 16}
const DENSITY_AVERAGE_LIMIT_USEC := 6000
const DENSITY_PEAK_LIMIT_USEC := 30000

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
	begin_section("cadence")
	await _test_cadence()
	end_section()
	begin_section("projectile")
	await _test_projectile()
	end_section()
	begin_section("kills")
	await _test_kills()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("ranks")
	await _test_ranks()
	end_section()
	begin_section("combo")
	await _test_combo()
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
	print("SENTINEL REVOLVERS GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func step_seconds() -> float:
	return 1.0 / float(Engine.physics_ticks_per_second)


func fresh_profile(equip_for: Array = [], with_warden: bool = false, extra: Callable = Callable()) -> bool:
	# A new in-memory lease. Sentinel Revolvers is bought the GENUINE way
	# (Gunslinger SP: Walking Speed 1 + 6) and equipped in slot 1 for each
	# character in `equip_for`. with_warden: Warden Blades (Reaper SP) and
	# Shared Passive Slots II (Scattergunner SP) as well; Warden in slot 1,
	# Sentinel in slot 2.
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	var ok := true
	if not equip_for.is_empty():
		ok = bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers").ok)
		if with_warden:
			ok = ok and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
				and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
				and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok)
		for character_id: Variant in equip_for:
			if with_warden:
				ok = ok and bool(gp.equip_passive(StringName(character_id), 0, WardenRules.ID).ok) \
					and bool(gp.equip_passive(StringName(character_id), 1, Rules.ID).ok)
			else:
				ok = ok and bool(gp.equip_passive(StringName(character_id), 0, Rules.ID).ok)
	if extra.is_valid():
		extra.call()
	return ok


func new_arena(character_index: int, mode: int = 0) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 7171)
	arena.set("upgrade_seed", 7272)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 7373)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("passives") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func add_wall(arena: Node, center: Vector3, size: Vector3, facing: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "SentinelTestWall"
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


func sentinel_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).sentinel if arena != null and arena.get("passives") != null else null


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func rank_up(arena: Node, card: StringName, count: int) -> bool:
	var ok := true
	for index in range(count):
		ok = ok and bool(arena.player.upgrades.apply(card))
	return ok


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func clear_direction(arena: Node, distance: float, skip: Array[Vector3] = []) -> Vector3:
	# A flat direction from the player whose lines (from the player and from
	# both sides of the orbit) are free of scenery up to `distance`, so the
	# shipped map never decides a geometry check.
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	var origin := hero.global_position + Vector3.UP * 0.9
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var taken := false
		for other in skip:
			taken = taken or direction.dot(other) > 0.8
		if taken:
			continue
		var side := Vector3(-direction.z, 0.0, direction.x) * 1.3
		var clear := true
		for start: Vector3 in [origin, origin + side, origin - side]:
			var query := PhysicsRayQueryParameters3D.create(start, origin + direction * (distance + 1.0), 1)
			clear = clear and space.intersect_ray(query).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func wait_shots(effect: RefCounted, count: int, max_seconds: float) -> bool:
	for index in range(steps(max_seconds)):
		if int(effect.shots_fired) >= count:
			return true
		await physics_frame
	return int(effect.shots_fired) >= count


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	check(fresh_profile(CHARACTER_IDS), "Sentinel Revolvers bought with 7 Gunslinger SP and equipped for all three characters")
	for index in range(CHARACTER_IDS.size()):
		var who := CHARACTER_IDS[index]
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the arena composed" % who):
			return
		var controller: Node = arena.passives
		check(controller.has_passive(Rules.ID) and sentinel_of(arena) != null and controller.warden == null,
			"%s: ONE Sentinel effect, no Warden" % who)
		check(arena.meta_build.equipped_passives() == [Rules.ID], "%s: the frozen build holds the loadout" % who)
		check(arena.player.upgrades.get_eligible_ids().has(CARD) and arena.player.upgrades.get_selected_count() == 0,
			"%s: the card joins the pool; equipping takes no slot" % who)
		await physics(6)
		check(int((controller.sentinel_view as Node).shown_revolvers) == 2 and controller.get_child_count() == 1,
			"%s: two visible revolvers, one view" % who)
	var frozen: Node = await new_arena(SCATTERGUNNER)
	var edit: Dictionary = gp.equip_passive(&"scattergunner", 0, &"")
	check(not bool(edit.ok) and StringName(edit.reason) == &"run_active" and (frozen.passives as Node).has_passive(Rules.ID),
		"loadout edits are refused during a run; the run keeps its passive")
	fresh_profile()
	var plain: Node = await new_arena(GUNSLINGER)
	check(sentinel_of(plain) == null and (plain.passives as Node).get_child_count() == 0
		and plain.player.upgrades.check_rank_up(CARD) == UpgradeState.REASON_NOT_IN_POOL, "no loadout: no effect, no card")
	fresh_profile([], false, func() -> void:
		gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed")
		gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers"))
	var unequipped: Node = await new_arena(GUNSLINGER)
	check(sentinel_of(unequipped) == null, "owned but not equipped: nothing is equipped automatically")
	check(not bool(gp.get_profile().passive_loadouts.slots(&"gunslinger").has(Rules.ID)), "the profile loadout stays empty")


# ---------------------------------------------------------------- cadence --

func _test_cadence() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the cadence arena composed"):
		return
	var effect := sentinel_of(arena)
	var direction := clear_direction(arena, 5.0)
	var tank := spawn(arena, TANK, direction * 4.0, 1000.0)
	if not require(tank != null, "a target spawned"):
		return
	var ga_before := int((ga.sfx_counts as Dictionary).get(Rules.SHOT_SFX, 0))
	await physics(steps(5.2))
	var shots_log: Array = effect.call("fire_log")
	check(shots_log.size() >= 5, "shots happened (%d)" % shots_log.size())
	var gaps_ok := true
	var alternating := true
	var min_gap := INF
	var max_gap := 0.0
	for index in range(1, shots_log.size()):
		var gap := float(shots_log[index].clock) - float(shots_log[index - 1].clock)
		min_gap = minf(min_gap, gap)
		max_gap = maxf(max_gap, gap)
		gaps_ok = gaps_ok and gap >= Rules.BASE_INTERVAL - step_seconds() - 0.0001 and gap <= Rules.BASE_INTERVAL + step_seconds() + 0.0001
		alternating = alternating and int(shots_log[index].revolver) != int(shots_log[index - 1].revolver)
	check(gaps_ok, "one shot every 0.8 s (min %.3f, max %.3f)" % [min_gap, max_gap])
	check(alternating, "the shots alternate between the two revolvers")
	check(int(effect.ticks) == int(effect.shots_fired) and int(effect.shots_fired) == shots_log.size(), "exactly ONE shot per tick")
	check(int(effect.sfx_requests) == int(effect.ticks), "one shot sound per tick (%d / %d)" % [int(effect.sfx_requests), int(effect.ticks)])
	check(int((ga.sfx_counts as Dictionary).get(Rules.SHOT_SFX, 0)) - ga_before <= int(effect.ticks), "GameAudio started at most one cue per tick")
	# x100 ENEMY-HEALTH UNIT (docs/ARCHITECTURE.md "Enemy health unit x100"):
	# the legacy 0.5 per shot is 50 (same hit count, same shots per kill).
	var all_half := true
	for entry: Dictionary in shots_log:
		all_half = all_half and is_equal_approx(float(entry.damage), 50.0) and int(entry.target) == tank.get_instance_id()
	check(all_half, "every shot carries 50 damage at the one target")
	var hits := int(effect.hits_confirmed)
	check(hits >= shots_log.size() - 1 and hits <= shots_log.size(), "every shot that had time to arrive hit (%d / %d)"
		% [hits, shots_log.size()])
	check(is_equal_approx(health_lost(tank), 50.0 * float(hits)), "health lost = 50 x hits (%.3f)" % health_lost(tank))
	check(int(effect.max_active) <= 2, "at most a shot or two in flight at this cadence")
	# No target: no shot, nothing stored; a new target gets ONE shot.
	var quiet: Node = await new_arena(REAPER)
	var idle := sentinel_of(quiet)
	await physics(steps(3.0))
	check(int(idle.shots_fired) == 0 and int(idle.dry_ticks) > 0 and int(idle.call("active_count")) == 0, "no target: no shot")
	# 3 s plus the arena's own start-up steps: at most one search per 0.1 s.
	check(int(idle.searches) <= int(ceilf(float(idle.clock) / Rules.SEARCH_RETRY)) + 1,
		"the empty search retries at most every 0.1 s (%d searches in %.2f s)" % [int(idle.searches), float(idle.clock)])
	check(float(idle.cooldown) <= 0.0001, "the due tick is held at zero (never accumulated)")
	var arrival_direction := clear_direction(quiet, 4.0)
	spawn(quiet, TANK, arrival_direction * 3.0, 1000.0)
	await physics(steps(0.7))
	check(int(idle.shots_fired) == 1, "a target after a quiet moment gets exactly ONE shot (no stored salvo): %d" % int(idle.shots_fired))
	await physics(steps(0.3))
	check(int(idle.shots_fired) == 2, "the next shot follows one full interval later")


# ------------------------------------------------------------- projectile --

func _test_projectile() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(GUNSLINGER)
	if not require(arena != null, "the projectile arena composed"):
		return
	var effect := sentinel_of(arena)
	var direction := clear_direction(arena, 7.0)
	var tank := spawn(arena, TANK, direction * 5.0, 1000.0)
	check(await wait_shots(effect, 1, 2.0), "the first shot is fired")
	# Remove the target right after the shot: the projectile flies its full
	# distance and expires without a hit.
	tank.global_position = arena.player.global_position - direction * 12.0
	var records: Array = effect.call("projectile_records")
	check(records.size() == 1, "one live projectile record")
	var first: Dictionary = records[0] if not records.is_empty() else {}
	var start_dir: Vector3 = first.get("direction", Vector3.ZERO)
	var muzzle: Vector3 = first.get("position", Vector3.ZERO)
	# CHANGED CONTRACT (passive formation): the shot starts at the firing
	# revolver's barrel tip, which is exactly the logged muzzle on the line
	# from that revolver's shoulder pivot to the aim.
	var fired: Dictionary = (effect.call("fire_log") as Array)[0] if not (effect.call("fire_log") as Array).is_empty() else {}
	var pivot: Vector3 = fired.get("pivot", Vector3.INF)
	# The pivot: exactly SIDE_OFFSET along the screen axis, BACK_OFFSET behind.
	var side_axis := Formation.side_axis(effect.call("view_basis"))
	check(muzzle.is_equal_approx(fired.get("muzzle", Vector3.INF)) and pivot.is_finite()
		and absf(absf((pivot - arena.player.global_position).dot(side_axis)) - Rules.SIDE_OFFSET) < 0.001
		and absf((pivot - arena.player.global_position).dot(Rules.back_axis(side_axis)) - Rules.BACK_OFFSET) < 0.001
		and (muzzle - pivot).normalized().is_equal_approx(start_dir)
		and muzzle.distance_to(pivot) <= Rules.BARREL_REACH / Rules.MIN_BARREL_PROJECTION + 0.001,
		"it starts at the barrel tip of a revolver floating 1.3 m beside the player")
	var max_travel := 0.0
	var max_age := 0.0
	var per_step := -1.0
	var previous := -1.0
	var straight := true
	var last_position := muzzle
	for index in range(steps(1.0)):
		await physics_frame
		var live: Array = effect.call("projectile_records")
		if live.is_empty():
			break
		var record: Dictionary = live[0]
		var travelled := float(record.travelled)
		if previous >= 0.0 and per_step < 0.0:
			per_step = travelled - previous
		previous = travelled
		max_travel = maxf(max_travel, travelled)
		max_age = maxf(max_age, float(record.age))
		straight = straight and (record.direction as Vector3).is_equal_approx(start_dir)
		last_position = record.position
	check(is_equal_approx(per_step, Rules.PROJECTILE_SPEED * step_seconds()), "18 m/s: %.3f m per step" % per_step)
	check(straight, "the direction never changes (no homing)")
	check(max_travel <= Rules.BASE_RANGE + 0.001 and max_travel >= Rules.BASE_RANGE - Rules.PROJECTILE_SPEED * step_seconds() - 0.01,
		"it flies at most 7 m (%.2f)" % max_travel)
	check(max_age <= Rules.PROJECTILE_LIFETIME + 0.0001, "never older than 0.6 s (%.3f)" % max_age)
	check(muzzle.distance_to(last_position) <= Rules.BASE_RANGE + 0.001, "the last position lies within 7 m of the muzzle")
	check(int(effect.call("active_count")) == 0 and int(effect.hits_attempted) == 0
		and (not is_instance_valid(tank) or is_equal_approx(health_lost(tank), 0.0)), "it expired without a hit")
	check(int((arena.passives.sentinel_view as Node).call("visible_projectiles")) == 0, "its sprite is hidden again")
	# Range: beyond 7 m nothing is targeted; within it the muzzle reach holds.
	var far_arena: Node = await new_arena(GUNSLINGER)
	var far_effect := sentinel_of(far_arena)
	var far_dir := clear_direction(far_arena, 8.0)
	spawn(far_arena, TANK, far_dir * 7.6, 1000.0)
	await physics(steps(2.5))
	check(int(far_effect.shots_fired) == 0, "a target 7.6 m away is never shot at (range 7 m)")
	var edge := spawn(far_arena, TANK, far_dir * 6.8 + Vector3(-far_dir.z, 0.0, far_dir.x) * 0.3, 1000.0)
	await physics(steps(3.0))
	var reach_ok := true
	for entry: Dictionary in far_effect.call("fire_log"):
		reach_ok = reach_ok and int(entry.target) == edge.get_instance_id() \
			and (entry.muzzle as Vector3).distance_to(edge.global_position + Vector3.UP * Rules.AIM_HEIGHT) \
				- float(edge.call("get_body_radius")) <= Rules.BASE_RANGE + 0.001
	check(int(far_effect.shots_fired) >= 1 and reach_ok, "a target at 6.8 m is shot only from a muzzle that can reach it (%d shots)"
		% int(far_effect.shots_fired))
	check(int(far_effect.hits_confirmed) >= 1, "and the shots arrive")


# ------------------------------------------------------------------ kills --

func _test_kills() -> void:
	fresh_profile(CHARACTER_IDS, false, func() -> void:
		for rank in range(3):
			gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage"))
	var per_hit: Array[float] = []
	for index in range(CHARACTER_IDS.size()):
		var character_arena: Node = await new_arena(index)
		if not require(character_arena != null, "%s: the arena composed" % CHARACTER_IDS[index]):
			return
		var character_effect: RefCounted = sentinel_of(character_arena)
		var tank := spawn(character_arena, TANK, clear_direction(character_arena, 4.0) * 3.0, 1000.0)
		await physics(steps(3.0))
		var hits := int(character_effect.hits_confirmed)
		per_hit.append(health_lost(tank) / maxf(1.0, float(hits)))
		check(hits >= 2 and int(character_arena.combat.direct_hits) == 0 and int(character_arena.combat.qualifying_direct_hits) == 0,
			"%s: %d hits, never direct weapon hits / qualified time" % [CHARACTER_IDS[index], hits])
	# x100 enemy-health unit (absolute damage values): every absolute
	# Sentinel damage in this file is x100: base shot 0.5 -> 50, rank III shot
	# 0.25 -> 25, rank III tick 0.5 -> 50, Walker left 0.5 -> 50 HP (of 100), and
	# the Warden rank II cut 1/3 -> 100/3. Hit, shot and tick counts, intervals,
	# ranges and geometry are unchanged.
	check(per_hit.size() == 3 and is_equal_approx(per_hit[0], 50.0) and is_equal_approx(per_hit[1], 50.0) and is_equal_approx(per_hit[2], 50.0),
		"identical 50 per hit for all characters (a maxed Weapon Damage tree changes nothing)")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var effect := sentinel_of(arena)
	var walker := spawn(arena, WALKER, clear_direction(arena, 4.0) * 3.0)
	var kills_before := int(arena.kill_count)
	var economy_before := int(arena.progress_run.economy_kills)
	var first_hit_health := -1.0
	for index in range(steps(3.0)):
		await physics_frame
		if first_hit_health < 0.0 and int(effect.hits_confirmed) == 1 and is_instance_valid(walker):
			first_hit_health = float(walker.get("health"))
		if int(effect.kills) > 0:
			break
	# x100 enemy-health unit: Walker 100 HP - one 50 shot = 50 HP left.
	check(is_equal_approx(first_hit_health, 50.0), "a Walker survives the first shot with 50 HP")
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1, "the second shot kills: one kill in the run count")
	check(not is_instance_valid(walker) or int(walker.get("death_cause")) == DamageSource.PASSIVE_WEAPON, "death attributed to PASSIVE")
	check(int(arena.progress_run.economy_kills) == economy_before + 1 and StringName(arena.progress_run.character_id) == &"scattergunner",
		"the kill credits the PLAYED character's economy once")
	check(int(arena.direct_weapon_kills) == 0, "not a direct weapon kill")
	await physics(steps(1.0))
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1, "no second kill credit, no shot at a corpse")
	check(int(effect.hits_attempted) == int(effect.hits_confirmed), "every attempted hit was accepted")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(GUNSLINGER)
	if not require(arena != null, "the wall arena composed"):
		return
	var hero: Node3D = arena.player
	var effect := sentinel_of(arena)
	# a) A target behind a wall is never shot.
	var direction := clear_direction(arena, 5.0)
	add_wall(arena, hero.global_position + direction * 1.9 + Vector3.UP * 0.9, Vector3(4.5, 1.8, 0.2), direction)
	await physics(2)
	var hidden := spawn(arena, TANK, direction * 3.2, 1000.0)
	await physics(steps(3.0))
	check(int(effect.shots_fired) == 0 and is_equal_approx(health_lost(hidden), 0.0), "no shot at a target behind a wall")
	check(int(effect.los_blocked) >= 1, "the line check refused it (%d)" % int(effect.los_blocked))
	# b) A revolver behind a wall never fires.
	# CHANGED CONTRACT (passive formation): the revolvers no longer orbit
	# behind a wall; the wall now stands between the player and the fixed
	# LEFT revolver, the target lies on the open right side.
	var side: Node = await new_arena(GUNSLINGER)
	var side_hero: Node3D = side.player
	var side_effect := sentinel_of(side)
	var left := Vector3.LEFT
	var left_side: Array[Vector3] = [left, left.rotated(Vector3.UP, PI / 4.0), left.rotated(Vector3.UP, -PI / 4.0),
		Vector3.FORWARD, Vector3.BACK]
	var open_dir := clear_direction(side, 5.0, left_side)
	add_wall(side, side_hero.global_position + left * 0.75 + Vector3.UP * 0.9, Vector3(4.0, 1.8, 0.12), left)
	await physics(2)
	spawn(side, TANK, open_dir * 4.0, 1000.0)
	await physics(steps(7.0))
	var behind := 0
	for entry: Dictionary in side_effect.call("fire_log"):
		var offset: Vector3 = (entry.muzzle as Vector3) - side_hero.global_position
		if Vector3(offset.x, 0.0, offset.z).dot(left) > 0.75:
			behind += 1
	check(int(side_effect.shots_fired) >= 4, "the open-side revolver keeps firing (%d)" % int(side_effect.shots_fired))
	check(behind == 0, "no shot from a muzzle behind the wall (%d)" % behind)
	check(int(side_effect.muzzle_blocked) >= 1, "blocked muzzles were refused (%d)" % int(side_effect.muzzle_blocked))
	# c) A wall placed in front of a shot in flight stops it.
	var flight: Node = await new_arena(GUNSLINGER)
	var flight_effect := sentinel_of(flight)
	var flight_dir := clear_direction(flight, 7.0)
	var target := spawn(flight, TANK, flight_dir * 6.0, 1000.0)
	check(await wait_shots(flight_effect, 1, 2.0), "a shot is in flight")
	var shot: Dictionary = (flight_effect.call("fire_log") as Array)[0]
	var muzzle: Vector3 = shot.muzzle
	var aim: Vector3 = shot.direction
	add_wall(flight, muzzle + Vector3(aim.x, 0.0, aim.z).normalized() * 3.5, Vector3(3.0, 2.4, 0.3), aim)
	await physics(steps(0.6))
	check(int(flight_effect.wall_stops) >= 1, "the wall stopped the shot (%d)" % int(flight_effect.wall_stops))
	check(is_equal_approx(health_lost(target), 0.0) and int(flight_effect.hits_attempted) == 0, "nothing behind the wall was hit")
	# d) The first body on the line takes the hit; no pierce.
	var body_arena: Node = await new_arena(GUNSLINGER)
	var body_effect := sentinel_of(body_arena)
	var line_dir := clear_direction(body_arena, 6.0)
	var blocker: StaticBody3D = Blocker.new()
	blocker.name = "SentinelBlocker"
	body_arena.add_child(blocker)
	blocker.global_position = (body_arena.player as Node3D).global_position + line_dir * 2.6
	blocker.global_basis = Basis.looking_at(line_dir, Vector3.UP)
	await physics(2)
	var shielded := spawn(body_arena, TANK, line_dir * 5.0, 1000.0)
	await physics(steps(4.0))
	check(int(body_effect.shots_fired) >= 3, "the visible target behind the invisible body is targeted (%d shots)" % int(body_effect.shots_fired))
	check(int(blocker.get("hits_taken")) >= 2 and is_equal_approx(health_lost(shielded), 0.0),
		"the first body took every hit (%d); nothing pierced to the target" % int(blocker.get("hits_taken")))
	check(int(body_effect.hits_attempted) == int(blocker.get("hits_taken")) and (blocker.get("kinds") as Array).has(DamageSource.PASSIVE),
		"exactly one body per shot, attributed PASSIVE")


# ------------------------------------------------------------------ ranks --

func _test_ranks() -> void:
	fresh_profile([&"scattergunner"])
	var arena: Node = await new_arena(SCATTERGUNNER)
	if not require(arena != null, "the rank arena composed"):
		return
	var effect := sentinel_of(arena)
	var view: Node = arena.passives.sentinel_view
	var far_dir := clear_direction(arena, 9.0)
	var far := spawn(arena, TANK, far_dir * 7.6, 1000.0)
	await physics(steps(2.0))
	check(int(effect.shots_fired) == 0 and is_equal_approx(health_lost(far), 0.0), "base form: 7.6 m is out of range")
	check(rank_up(arena, CARD, 1) and int(arena.passives.passive_rank(Rules.ID)) == 1 and arena.player.upgrades.get_selected_count() == 1,
		"rank I chosen (one build slot)")
	await physics(steps(2.5))
	check(int(effect.shots_fired) >= 1 and health_lost(far) > 0.0, "rank I: 8.5 m reaches it (%d shots)" % int(effect.shots_fired))
	check(int(view.shown_revolvers) == 2, "rank I: still two revolvers")
	check(rank_up(arena, CARD, 1), "rank II chosen")
	await physics(steps(4.0))
	var shots_log: Array = effect.call("fire_log")
	var gaps_ok := true
	var compared := 0
	for index in range(1, shots_log.size()):
		if int(shots_log[index].rank) < 2 or int(shots_log[index - 1].rank) < 2:
			continue
		var gap := float(shots_log[index].clock) - float(shots_log[index - 1].clock)
		compared += 1
		gaps_ok = gaps_ok and absf(gap - Rules.RANK_TWO_INTERVAL) <= step_seconds() + 0.0001
	check(compared >= 3 and gaps_ok, "rank II: one shot every 0.65 s (%d gaps)" % compared)
	check(int(view.shown_revolvers) == 2 and arena.player.upgrades.get_selected_count() == 1, "rank II: two revolvers, still one slot")
	# Rank III: two simultaneous shots, different targets preferred.
	check(rank_up(arena, CARD, 1), "rank III chosen")
	var taken: Array[Vector3] = [far_dir]
	var near_dir := clear_direction(arena, 5.0, taken)
	var second := spawn(arena, TANK, near_dir * 3.0, 1000.0)
	var ticks_before := int(effect.ticks)
	var shots_before := int(effect.shots_fired)
	var distinct_before := int(effect.distinct_target_ticks)
	var dealt_before := float(effect.damage_dealt)
	var hits_before := int(effect.hits_confirmed)
	# A rank-II shot may still be flying to the 7.6 m target: its damage was
	# snapshotted at FIRE (Rules.BASE_DAMAGE, x100: 50) and is NOT retuned by the rank-up. The window
	# therefore first lets every old-rank shot resolve (within its lifetime),
	# proves the old/new split exactly, then measures pure rank-III hits.
	var old_shots: Array = effect.call("projectile_records")
	var old_kept := true
	for record: Dictionary in old_shots:
		old_kept = old_kept and is_equal_approx(float(record.damage), Rules.BASE_DAMAGE)
	check(old_kept, "shots flying at the rank-up keep their FIRE damage 50 (%d in flight)" % old_shots.size())
	var window := steps(4.0)
	var settle := 0
	var settled := true
	for record: Dictionary in old_shots:
		settled = settled and not is_equal_approx(float(record.damage), Rules.BASE_DAMAGE)
	while not settled and settle < steps(Rules.PROJECTILE_LIFETIME + 0.2):
		await physics(1)
		settle += 1
		settled = true
		for record: Dictionary in effect.call("projectile_records"):
			settled = settled and not is_equal_approx(float(record.damage), Rules.BASE_DAMAGE)
	check(settled, "every old-rank shot resolved within its lifetime (%d steps)" % settle)
	var dealt_mid := float(effect.damage_dealt)
	var hits_mid := int(effect.hits_confirmed)
	var transition_hits := hits_mid - hits_before
	var old_hits := (dealt_mid - dealt_before - Rules.RANK_THREE_DAMAGE * float(transition_hits)) \
		/ (Rules.BASE_DAMAGE - Rules.RANK_THREE_DAMAGE)
	check(absf(old_hits - roundf(old_hits)) < 0.001 and roundi(old_hits) >= 0 and roundi(old_hits) <= old_shots.size(),
		"transition: exactly %d old 50 hit(s) + %d new 25 hit(s) (%.3f dealt, %d old shots flying)" % [roundi(old_hits),
			transition_hits - roundi(old_hits), dealt_mid - dealt_before, old_shots.size()])
	await physics(window - settle)
	var ticks := int(effect.ticks) - ticks_before
	var shots := int(effect.shots_fired) - shots_before
	check(ticks >= 4 and shots == ticks * 2, "rank III: two shots per tick (%d shots / %d ticks)" % [shots, ticks])
	check(int(effect.distinct_target_ticks) - distinct_before == ticks, "both targets are covered every tick (different targets preferred)")
	var hits := int(effect.hits_confirmed) - hits_mid
	# x100 enemy-health unit: rank III shot 0.25 -> 25.
	check(hits >= 2 and is_equal_approx((float(effect.damage_dealt) - dealt_mid) / float(hits), 25.0),
		"rank III: 25 per hit once the old shots resolved (%d hits, %.3f dealt)" % [hits, float(effect.damage_dealt) - dealt_mid])
	var tick_damage := {}
	var revolvers_used := {}
	for entry: Dictionary in effect.call("fire_log"):
		if int(entry.rank) == 3:
			tick_damage[int(entry.tick)] = float(tick_damage.get(int(entry.tick), 0.0)) + float(entry.damage)
			revolvers_used[int(entry.revolver)] = true
	var per_tick_ok := not tick_damage.is_empty()
	for value: Variant in tick_damage.values():
		# x100 enemy-health unit: rank III tick 2 x 25 = 50 (was 0.5).
		per_tick_ok = per_tick_ok and is_equal_approx(float(value), 50.0)
	check(per_tick_ok and revolvers_used.size() == 2, "50 per tick in total, one shot from each revolver")
	check(int(effect.sfx_requests) == int(effect.ticks), "still ONE sound per tick")
	check(health_lost(second) > 0.0 and health_lost(far) > 0.0, "both targets take damage")
	check(int(view.shown_revolvers) == 2, "rank III: exactly two revolvers")
	check(not bool(arena.player.upgrades.apply(CARD)), "no rank IV")
	# A single target: both shots may share it.
	var solo: Node = await new_arena(SCATTERGUNNER)
	rank_up(solo, CARD, 3)
	var solo_effect := sentinel_of(solo)
	var only := spawn(solo, TANK, clear_direction(solo, 4.0) * 3.0, 1000.0)
	await physics(steps(3.0))
	check(int(solo_effect.shared_target_ticks) >= 1 and int(solo_effect.distinct_target_ticks) == 0,
		"one target: both revolvers share it (%d shared ticks)" % int(solo_effect.shared_target_ticks))
	# x100 enemy-health unit: shared rank III hit 0.25 -> 25.
	check(is_equal_approx(health_lost(only), 25.0 * float(int(solo_effect.hits_confirmed))), "every shared hit is 25")


# ------------------------------------------------------------------ combo --

func _test_combo() -> void:
	check(fresh_profile(CHARACTER_IDS, true), "Warden Blades + Sentinel Revolvers equipped for all three (Shared Passive Slots II)")
	for index in range(CHARACTER_IDS.size()):
		var who := CHARACTER_IDS[index]
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the combo arena composed" % who):
			return
		var controller: Node = arena.passives
		check(controller.warden != null and controller.sentinel != null and controller.get_child_count() == 2
			and arena.meta_build.equipped_passives() == [WardenRules.ID, Rules.ID], "%s: both composed once, loadout order" % who)
		check(arena.player.upgrades.get_eligible_ids().has(CARD) and arena.player.upgrades.get_eligible_ids().has(WARDEN_CARD),
			"%s: both cards offered" % who)
		rank_up(arena, WARDEN_CARD, 2)
		rank_up(arena, CARD, 1)
		check(int(controller.passive_rank(WardenRules.ID)) == 2 and int(controller.passive_rank(Rules.ID)) == 1
			and arena.player.upgrades.get_selected_count() == 2, "%s: independent ranks, one slot each" % who)
		var direction := clear_direction(arena, 5.0)
		var used: Array[Vector3] = [direction]
		var close := spawn(arena, TANK, clear_direction(arena, 2.5, used) * WardenRules.RANK_ONE_RADIUS, 1000.0)
		var far := spawn(arena, TANK, direction * 4.5, 1000.0)
		await physics(steps(3.0))
		var warden: RefCounted = controller.warden
		var sentinel: RefCounted = controller.sentinel
		check(int(warden.hits_confirmed) >= 2 and int(sentinel.hits_confirmed) >= 2, "%s: both passives deal damage" % who)
		# x100 enemy-health unit: Warden rank II cut 1/3 -> 100/3 (exact
		# float quotient, never a rounded 33.33), Sentinel shot 0.5 -> 50.
		check(is_equal_approx(float(warden.damage_dealt) / float(maxi(1, int(warden.hits_confirmed))), 100.0 / 3.0)
			and is_equal_approx(float(sentinel.damage_dealt) / float(maxi(1, int(sentinel.hits_confirmed))), 50.0),
			"%s: Warden rank II 100/3 per cut, Sentinel 50 per shot (independent)" % who)
		check(is_equal_approx(health_lost(close) + health_lost(far), float(warden.damage_dealt) + float(sentinel.damage_dealt)),
			"%s: total damage = Warden + Sentinel, nothing else" % who)
		check(int(controller.snapshot().views) == 2 and (controller.owned_visuals() as Array).size() <= 3 + 6 + 1 + 26,
			"%s: pooled visuals only (both views)" % who)
	# A Warden-only build composes exactly as without Sentinel Revolvers.
	fresh_profile([], false, func() -> void:
		gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed")
		gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades")
		gp.equip_passive(&"desert_reaper", 0, WardenRules.ID))
	var warden_only: Node = await new_arena(REAPER)
	var only_controller: Node = warden_only.passives
	check(only_controller.warden != null and only_controller.sentinel == null and only_controller.sentinel_view == null
		and only_controller.get_child_count() == 1, "Warden-only: one Warden, no Sentinel, one view")
	check(not warden_only.player.upgrades.get_eligible_ids().has(CARD), "Warden-only: the Sentinel card is not offered")
	await physics(6)
	check(int((only_controller.warden_view as Node).shown_blades) == 2 and (only_controller.owned_visuals() as Array).size() <= 3 + 6 + 1,
		"Warden-only: the 3a visual budget holds")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(GUNSLINGER)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var controller: Node = arena.passives
	var effect := sentinel_of(arena)
	var direction := clear_direction(arena, 7.0)
	spawn(arena, TANK, direction * 6.0, 1000.0)
	check(await wait_shots(effect, 1, 2.0), "a shot is in flight")
	# Pause.
	arena.toggle_pause()
	var paused_steps := int(effect.steps)
	var paused_clock := float(effect.clock)
	var paused_cooldown := float(effect.cooldown)
	var paused_records: Array = effect.call("projectile_records")
	await physics(30)
	check(int(effect.steps) == paused_steps and float(effect.cooldown) == paused_cooldown, "pause freezes the cadence")
	check(str(effect.call("projectile_records")) == str(paused_records), "pause freezes the shot in flight")
	arena.toggle_pause()
	await physics(1)
	check(float(effect.clock) - paused_clock <= Rules.MAX_STEP + 0.0001, "no catch-up after the pause")
	# A real level-up choice.
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE, "a real level-up choice is open")
	var choice_steps := int(effect.steps)
	var choice_shots := int(effect.shots_fired)
	await physics(60)
	check(int(effect.steps) == choice_steps and int(effect.shots_fired) == choice_shots, "a choice freezes the revolvers")
	if arena.player.upgrades.get_eligible_ids().has(CARD) and (arena.level_ups.current_offer as Array).has(CARD):
		arena.level_ups.choose(CARD)
	else:
		var offer: Array[StringName] = arena.level_ups.current_offer
		if not offer.is_empty():
			arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run resumes")
	var rank_after := int(controller.passive_rank(Rules.ID))
	# Travel: every live shot is removed; the rank and the effect stay.
	check(await wait_shots(effect, int(effect.shots_fired) + 1, 2.0) and int(effect.call("active_count")) >= 1, "a shot flies before travel")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	var live_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			if not (controller.owned_visuals() as Array).is_empty():
				shown_during += 1
			live_during += int(effect.call("active_count"))
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0 and live_during == 0, "nothing flies or shows during AREA_TRAVEL")
	check(int(effect.transient_resets) >= 1 and int(controller.travel_cancels) >= 1, "travel reset the transient state")
	await physics(6)
	check(sentinel_of(arena) == effect and int(controller.passive_rank(Rules.ID)) == rank_after
		and int((controller.sentinel_view as Node).shown_revolvers) == 2 and controller.get_child_count() == 1,
		"the SAME revolvers return in the new area with the same rank")
	# Restart: a NEW run with a fresh controller; the old one is freed.
	var old_controller: Node = controller
	var old_visuals: Array = controller.owned_visuals()
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	var all_freed := not old_visuals.is_empty()
	for node: Variant in old_visuals:
		all_freed = all_freed and not is_instance_valid(node)
	check(all_freed, "every old revolver sprite was freed (%d)" % old_visuals.size())
	check(sentinel_of(fresh) != null and int((fresh.passives as Node).passive_rank(Rules.ID)) == 0
		and int(sentinel_of(fresh).shots_fired) == 0, "Restart: a fresh base-form Sentinel")
	check(_views(root) == 1, "exactly one Sentinel view after Restart")
	# Result: a shot in flight is removed; nothing hits afterwards.
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	fresh.combat.clear_transient_actors(null)
	await physics(2)
	var result_effect := sentinel_of(fresh)
	var victim := spawn(fresh, TANK, clear_direction(fresh, 7.0) * 6.0, 1000.0)
	check(await wait_shots(result_effect, 1, 2.0) and int(result_effect.call("active_count")) == 1, "a shot is in flight at the result")
	var health_at_result := float(victim.get("health"))
	fresh.finish_run(false, &"hit")
	await frames(6)
	await physics(30)
	check(int(fresh.flow_state) == FLOW_RESULT and bool(result_effect.closed) and int(result_effect.call("active_count")) == 0,
		"the result closes the passive and removes the shot")
	check(float(victim.get("health")) == health_at_result and int(result_effect.hits_attempted) == 0,
		"no hidden hit after RESULT")
	check((fresh.passives as Node).owned_visuals().is_empty(), "nothing shows under the result")
	# Title.
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(_views(root) == 0, "no Sentinel view survives at the Title")


func _views(node: Node) -> int:
	var count := 1 if node.name == "SentinelRevolversView" else 0
	for child in node.get_children():
		count += _views(child)
	return count


# ---------------------------------------------------------------- density --

func _crowd(arena: Node, count: int, inner: float, outer: float, seed_value: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var spawned := 0
	for index in range(count):
		var angle := rng.randf() * TAU
		var distance := lerpf(inner, outer, sqrt(rng.randf()))
		var path := TANK if index % 3 == 0 else WALKER
		if spawn(arena, path, Vector3(cos(angle), 0.0, sin(angle)) * distance, 1.0e5) != null:
			spawned += 1
	return spawned


func _benchmark(arena: Node, calls: int) -> Dictionary:
	# Synchronous microbenchmark of BOTH real effects against the real space.
	var controller: Node = arena.passives
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var warden: RefCounted = controller.warden
	var sentinel: RefCounted = controller.sentinel
	var warden_rank := int(controller.passive_rank(WardenRules.ID))
	var sentinel_rank := int(controller.passive_rank(Rules.ID))
	var total := 0
	var peak := 0
	var sentinel_total := 0
	for index in range(calls):
		var start := Time.get_ticks_usec()
		if warden != null:
			warden.advance(1.0 / 60.0, warden_rank, space)
		var middle := Time.get_ticks_usec()
		sentinel.advance(1.0 / 60.0, sentinel_rank, space)
		var spent := Time.get_ticks_usec() - start
		sentinel_total += Time.get_ticks_usec() - middle
		total += spent
		peak = maxi(peak, spent)
	return {"average": float(total) / float(maxi(1, calls)), "peak": peak,
		"sentinel_average": float(sentinel_total) / float(maxi(1, calls))}


func _budgets(effect: RefCounted, label: String) -> void:
	check(int(effect.max_tick_shapes) <= Rules.SEARCH_RINGS, "%s: at most %d shape queries per tick (%d)" % [label, Rules.SEARCH_RINGS,
		int(effect.max_tick_shapes)])
	check(int(effect.max_tick_rays) <= Rules.LOS_RAY_BUDGET + Rules.REVOLVERS, "%s: bounded rays per tick (%d)" % [label,
		int(effect.max_tick_rays)])
	check(int(effect.max_candidates) <= Rules.CANDIDATE_BUDGET * Rules.SEARCH_RINGS, "%s: bounded candidates (%d)" % [label,
		int(effect.max_candidates)])
	check(int(effect.max_active) <= Rules.MAX_PROJECTILES and int(effect.pool_overflow) == 0, "%s: at most 16 live shots (%d)" % [label,
		int(effect.max_active)])
	check(int(effect.max_sweeps_in_step) <= Rules.MAX_PROJECTILES * Rules.MAX_SWEEPS, "%s: bounded sweep rays per step (%d)" % [label,
		int(effect.max_sweeps_in_step)])
	check(int(effect.sfx_requests) <= int(effect.ticks), "%s: at most one cue per tick" % label)


func _test_density() -> void:
	fresh_profile([&"gunslinger"], true)
	var arena: Node = await new_arena(GUNSLINGER)
	if not require(arena != null, "the density arena composed"):
		return
	rank_up(arena, WARDEN_CARD, 3)
	rank_up(arena, CARD, 3)
	var director: Node = arena.director
	var shipped_cap := int(director.max_enemies)
	check(shipped_cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the arena starts with the shipped cap (%d)" % shipped_cap)
	# QA-only 300-actor fixture: this one arena's director is raised to the
	# documented research candidate and restored afterwards.
	director.max_enemies = DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES
	var spawned := _crowd(arena, 300, 0.8, 8.0, 3003)
	check(spawned == 300 and get_nodes_in_group(&"enemies").size() >= 300, "exactly 300 real enemies (%d)" % spawned)
	var effect := sentinel_of(arena)
	var frame_start := Time.get_ticks_usec()
	await physics(steps(4.0))
	var frame_usec := float(Time.get_ticks_usec() - frame_start) / float(maxi(1, steps(4.0)))
	check(int(effect.shots_fired) >= 8 and int(effect.hits_confirmed) >= 4, "the revolvers keep firing into the crowd (%d shots)"
		% int(effect.shots_fired))
	_budgets(effect, "300 crowd")
	check(int((arena.passives.warden as RefCounted).max_hits_in_step) <= WardenRules.HIT_BUDGET, "the Warden budget holds beside it")
	var crowd_bench := _benchmark(arena, 120)
	print("DENSITY crowd300 enemies=%d avg_usec=%.1f sentinel_avg_usec=%.1f peak_usec=%d frame_usec=%.1f shots=%d max_active=%d max_tick_shapes=%d max_tick_rays=%d" % [
		spawned, float(crowd_bench.average), float(crowd_bench.sentinel_average), int(crowd_bench.peak), frame_usec,
		int(effect.shots_fired), int(effect.max_active), int(effect.max_tick_shapes), int(effect.max_tick_rays)])
	check(float(crowd_bench.average) <= DENSITY_AVERAGE_LIMIT_USEC, "300 crowd: both passives average %.1f us" % float(crowd_bench.average))
	check(int(crowd_bench.peak) <= DENSITY_PEAK_LIMIT_USEC, "300 crowd: both passives peak %d us" % int(crowd_bench.peak))
	director.max_enemies = shipped_cap
	check(int(director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the fixture cap override is restored")
	# A 240-enemy walled pocket (cistern density, walls around the player).
	fresh_profile([&"desert_reaper"], true)
	var pocket: Node = await new_arena(REAPER)
	if not require(pocket != null, "the pocket arena composed"):
		return
	check(int(pocket.director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "a fresh arena keeps the shipped 240 cap")
	rank_up(pocket, WARDEN_CARD, 2)
	rank_up(pocket, CARD, 3)
	var hero: Node3D = pocket.player
	for side_offset: Vector3 in [Vector3(4.5, 0.9, 0.0), Vector3(-4.5, 0.9, 0.0)]:
		add_wall(pocket, hero.global_position + side_offset, Vector3(0.4, 1.8, 9.0))
	add_wall(pocket, hero.global_position + Vector3(0.9, 0.9, 0.0), Vector3(0.12, 1.8, 0.9))
	await physics(2)
	var pocket_spawned := _crowd(pocket, 240, 0.8, 7.5, 2404)
	check(pocket_spawned >= 220, "a 240-enemy walled pocket (%d)" % pocket_spawned)
	var pocket_effect := sentinel_of(pocket)
	await physics(steps(4.0))
	_budgets(pocket_effect, "240 pocket")
	check(int(pocket_effect.muzzle_blocked) + int(pocket_effect.los_blocked) + int(pocket_effect.wall_stops) >= 1,
		"pocket: walls still block shots in a crowd")
	var pocket_bench := _benchmark(pocket, 120)
	print("DENSITY pocket240 enemies=%d avg_usec=%.1f sentinel_avg_usec=%.1f peak_usec=%d shots=%d muzzle_blocked=%d los_blocked=%d wall_stops=%d" % [
		pocket_spawned, float(pocket_bench.average), float(pocket_bench.sentinel_average), int(pocket_bench.peak),
		int(pocket_effect.shots_fired), int(pocket_effect.muzzle_blocked), int(pocket_effect.los_blocked), int(pocket_effect.wall_stops)])
	check(float(pocket_bench.average) <= DENSITY_AVERAGE_LIMIT_USEC, "240 pocket: average %.1f us" % float(pocket_bench.average))
	check(int(pocket_bench.peak) <= DENSITY_PEAK_LIMIT_USEC, "240 pocket: peak %d us" % int(pocket_bench.peak))
