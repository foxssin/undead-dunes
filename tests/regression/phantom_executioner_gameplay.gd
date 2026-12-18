extends SceneTree

# ---------------------------------------------------------------------------
# PHANTOM EXECUTIONER GAMEPLAY (docs/PASSIVES.md "Phantom Executioner"): the
# equipped Phantom Executioner in the REAL shipped Arena for all three
# characters, bought the GENUINE way (Weapon Damage I + the Desert Reaper's
# tree node desert_reaper.passive.phantom_executioner through GameProgress
# with live quotes) and equipped in the loadout. Headless.
#
#   equip       not equipped / owned only: no phantom effect, no card;
#               equipped: ONE effect + view, NO idle follower (nothing drawn
#               between strikes), the card joins the pool, rank 0, HUD entry
#   strikes     real enemies: the first strike exactly when the ACTIVE
#               countdown runs out, then every 4 s (hit log clocks), only a
#               weakened visible enemy (a full-health one is ignored), the
#               lowest health fraction first, DamageSource.PASSIVE, identical
#               150 for every character (a maxed Weapon Damage tree changes
#               nothing), never a direct weapon hit / qualified time /
#               Ultimate kill charge, a kill counted once by the ONE kill
#               pipeline, no strike at a corpse; the phantom stands behind the
#               struck enemy facing it, the slash on its aim point, one slash
#               sound request per hit
#   walls       an enemy behind a real wall is never struck; without it, it is
#   ranks       the real card: 200 per hit, the follow-up exactly 0.25 s later
#               on the same enemy, execution strictly below 20 % (exactly 20 %
#               is not), a boss-tagged real enemy is never executed (+100 per
#               hit), HUD numbers
#   lifecycle   pause and a level-up choice freeze it; travel drops a pending
#               follow-up and every drawn phantom (rank kept); Restart composes
#               a fresh base form; RESULT closes (no strike afterwards); Title
#               frees everything
#   density     the SHIPPED live cap of exactly 240 enemies
#               (DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, never raised): the
#               crowd fills to 240, strikes stay ONE query and at most 6 rays
#               (follow-ups one ray, no query); prints a DENSITY line
#
# Summary: "PHANTOM EXECUTIONER GAMEPLAY checks=N failures=M sections=K/6";
# exit 1 on any failure. All four persistence leases; in-memory profile
# stores; real files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/phantom_executioner_gameplay.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const View := preload("res://scripts/passives/phantom_executioner_view.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const NODE := &"desert_reaper.passive.phantom_executioner"
const WEAPON := &"desert_reaper.weapon_damage"
const SECTION_MINIMUMS := {"equip": 14, "strikes": 18, "walls": 5, "ranks": 14, "lifecycle": 14, "density": 7}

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
	begin_section("strikes")
	await _test_strikes()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("ranks")
	await _test_ranks()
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
	print("PHANTOM EXECUTIONER GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func buy_phantom() -> bool:
	# The GENUINE route: Weapon Damage I, then the node, with live quotes.
	var first: Dictionary = gp.get_purchase_quote(&"character", &"desert_reaper", WEAPON)
	var ok := bool(gp.purchase_skill_node(&"desert_reaper", WEAPON, int(first.target_rank), int(first.cost)).ok)
	var quote: Dictionary = gp.get_purchase_quote(&"character", &"desert_reaper", NODE)
	return ok and bool(gp.purchase_skill_node(&"desert_reaper", NODE, int(quote.target_rank), int(quote.cost)).ok)


func fresh_profile(equip_for: Array = [], buy: bool = true, extra: Callable = Callable()) -> bool:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	var ok := true
	if buy:
		ok = buy_phantom()
	for character_id: Variant in equip_for:
		ok = ok and bool(gp.equip_passive(StringName(character_id), 0, Rules.ID).ok)
	if extra.is_valid():
		extra.call()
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
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9393)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("passives") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func phantom_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).get("phantom") if arena != null and arena.get("passives") != null else null


func view_of(arena: Node) -> Node3D:
	return (arena.passives as Node).get("phantom_view")


func spawn(arena: Node, path: String, at: Vector3, health_multiplier: float = 1000.0) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func weaken(enemy: Node3D, fraction: float) -> void:
	enemy.set("health", float(enemy.get("max_health")) * fraction)


func open_direction(arena: Node, distance: float) -> Vector3:
	# A flat direction from the player with a clear world line to `distance`.
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var from: Vector3 = arena.player.global_position
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var end := from + direction * (distance + 0.8) + Vector3.UP * Rules.AIM_HEIGHT
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP * Rules.EYE_HEIGHT, end, 1)).is_empty():
			return direction
	return Vector3.RIGHT


func wait_strike(effect: RefCounted, before: int, seconds: float) -> bool:
	for index in range(steps(seconds)):
		await physics_frame
		if int(effect.strikes) > before:
			return true
	return int(effect.strikes) > before


func health_of(enemy: Node3D) -> float:
	return float(enemy.get("health")) if enemy != null and is_instance_valid(enemy) else 0.0


func slash_count() -> int:
	return int((ga.sfx_counts as Dictionary).get(Rules.SLASH_SFX, 0))


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	fresh_profile([], false)
	var bare: Node = await new_arena(0)
	if not require(bare != null, "the bare arena composed"):
		return
	check(phantom_of(bare) == null and not (bare.player.upgrades as UpgradeState).get_eligible_ids().has(Rules.CARD_ID)
		and (bare.player.upgrades as UpgradeState).check_rank_up(Rules.CARD_ID) == UpgradeState.REASON_NOT_IN_POOL,
		"not equipped: no phantom effect and never offered")
	check(fresh_profile([]), "bought in the Reaper tree (Weapon Damage I + the node) but not equipped")
	var owned_only: Node = await new_arena(1)
	check(phantom_of(owned_only) == null and (owned_only.passives as Node).call("hud_state") == {},
		"owned but not equipped: the run has no phantom at all")
	check((gp.capture_run_build(&"desert_reaper").call("equipped_passives") as Array).is_empty(), "owning it equips nothing")
	for index in range(CHARACTER_IDS.size()):
		var character_id := CHARACTER_IDS[index]
		check(fresh_profile([character_id]), "%s: bought (Reaper pays) and equipped" % character_id)
		var arena: Node = await new_arena(index)
		if not require(arena != null and phantom_of(arena) != null, "%s: the arena composed the phantom" % character_id):
			return
		check((arena.passives as Node).get_child_count() == 1 and bool((arena.passives as Node).call("has_passive", Rules.ID))
			and (arena.player.upgrades as UpgradeState).get_eligible_ids().has(Rules.CARD_ID)
			and int((arena.passives as Node).call("passive_rank", Rules.ID)) == 0,
			"%s: exactly one phantom view; the card joins the pool; rank 0 (base form from the start)" % character_id)
		var shown := 0
		for step_index in range(steps(1.5)):
			await physics_frame
			shown += (arena.passives as Node).owned_visuals().size()
		check(shown == 0 and int(phantom_of(arena).steps) > 0, "%s: NO idle follower while nothing is struck" % character_id)
	var hud: Dictionary = (current_scene.passives as Node).call("hud_state")
	check(StringName(hud.get("id", &"")) == Rules.ID and float(hud.get("damage", 0.0)) == Rules.BASE_DAMAGE
		and int(hud.get("hits", 0)) == 1 and String(hud.get("line", "")).contains("Phantom Executioner"),
		"the HUD / inspector entry names Phantom Executioner with its base numbers")


# ---------------------------------------------------------------- strikes --

func _test_strikes() -> void:
	fresh_profile(CHARACTER_IDS, true, func() -> void:
		for rank in range(3):
			gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage"))
	var per_hit: Array[float] = []
	for index in range(CHARACTER_IDS.size()):
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: arena" % CHARACTER_IDS[index]):
			return
		var effect := phantom_of(arena)
		var direction := open_direction(arena, 3.0)
		var target := spawn(arena, TANK, arena.player.global_position + direction * 3.0)
		var healthy := spawn(arena, TANK, arena.player.global_position - direction * 2.0)
		weaken(target, 0.5)
		var before := health_of(target)
		check(await wait_strike(effect, 0, Rules.INTERVAL + 0.3), "%s: a strike within one interval" % CHARACTER_IDS[index])
		per_hit.append(before - health_of(target))
		check(is_equal_approx(health_of(healthy), float(healthy.get("max_health"))) and int(arena.combat.direct_hits) == 0
			and int(arena.combat.qualifying_direct_hits) == 0,
			"%s: the full-health enemy is ignored; never a direct weapon hit / qualified time" % CHARACTER_IDS[index])
	check(per_hit.size() == 3 and is_equal_approx(per_hit[0], 150.0) and is_equal_approx(per_hit[1], 150.0)
		and is_equal_approx(per_hit[2], 150.0), "identical 150 per strike for all characters (a maxed Weapon Damage tree changes nothing)")
	# Exact timing: the first strike exactly when the active countdown runs out,
	# then every 4 s.
	var timed_arena: Node = await new_arena(1)
	var timed := phantom_of(timed_arena)
	var timed_dir := open_direction(timed_arena, 3.0)
	var lowest := spawn(timed_arena, TANK, timed_arena.player.global_position + timed_dir * 4.0)
	var wounded := spawn(timed_arena, TANK, timed_arena.player.global_position + timed_dir * 2.0)
	weaken(lowest, 0.3)
	weaken(wounded, 0.6)
	var left := float(timed.cooldown)
	await physics(steps(left) - 2)
	check(int(timed.strikes_due) == 0, "no strike before the active countdown ran out")
	check(await wait_strike(timed, 0, 0.2), "the strike lands as the countdown runs out")
	var phantoms: Array = view_of(timed_arena).call("active_phantoms")
	var expected_floor := Rules.behind_point(timed_arena.player.global_position, lowest.global_position)
	var basis: Basis = view_of(timed_arena).get("view_basis")
	check(phantoms.size() == 1 and (phantoms[0].floor as Vector3).distance_to(expected_floor) < 0.02
		and int(phantoms[0].frame) == View.FRAME_SWING, "the phantom appears BEHIND the lowest-fraction enemy, in its contact frame")
	check(phantoms.size() == 1 and bool(phantoms[0].flip) == (Formation.screen_offset((phantoms[0].target as Vector3)
		- (phantoms[0].floor as Vector3), basis).x < 0.0), "under the real camera it faces the struck enemy")
	var slash_seen := false
	for node: Node3D in view_of(timed_arena).call("visible_nodes"):
		slash_seen = slash_seen or (String(node.name).begins_with("Slash")
			and node.global_position.distance_to(lowest.global_position + Vector3.UP * Rules.AIM_HEIGHT) < 0.02)
	check(slash_seen and is_equal_approx(health_of(wounded), float(wounded.get("max_health")) * 0.6),
		"the slash sits on the struck enemy; the less wounded one is untouched")
	check(await wait_strike(timed, 1, Rules.INTERVAL + 0.2), "the next strike")
	var timed_log: Array = timed.call("hit_log")
	check(timed_log.size() == 2 and is_equal_approx(float(timed_log[1].clock) - float(timed_log[0].clock), Rules.INTERVAL),
		"strikes exactly 4 active seconds apart (%s)" % str(timed_log.map(func(e: Dictionary) -> float: return float(e.clock))))
	check(int(timed.sfx_requests) == int(timed.hits_attempted) and int(timed.sfx_requests) == 2, "one slash sound request per hit")
	# Kills through the ONE pipeline, attributed to PASSIVE, no Ultimate charge.
	var arena: Node = await new_arena(2)
	var effect := phantom_of(arena)
	var walker := spawn(arena, WALKER, arena.player.global_position + open_direction(arena, 2.5) * 2.5, 1.0)
	weaken(walker, 0.4)
	var kills_before := int(arena.kill_count)
	var economy_before := int(arena.progress_run.economy_kills)
	var ultimate_kills := int(arena.ultimates.charge.kills_counted)
	check(await wait_strike(effect, 0, Rules.INTERVAL + 0.3), "the walker is struck")
	await physics(2)
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1, "the walker dies by the scythe: one kill in the run count")
	check(not is_instance_valid(walker) or int(walker.get("death_cause")) == DamageSource.PASSIVE, "death attributed to PASSIVE")
	check(int(arena.progress_run.economy_kills) == economy_before + 1 and int(arena.direct_weapon_kills) == 0,
		"credited once to the played character's economy; not a direct weapon kill")
	check(int(arena.ultimates.charge.kills_counted) == ultimate_kills, "no Ultimate kill charge from the phantom")
	var attempted := int(effect.hits_attempted)
	await physics(steps(Rules.INTERVAL + 0.3))
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1 and int(effect.hits_attempted) == attempted
		and int(effect.dry_strikes) >= 1, "no strike at the corpse, no second kill credit (the next strike is consumed)")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the wall arena composed"):
		return
	var effect := phantom_of(arena)
	var direction := open_direction(arena, 3.0)
	var origin: Vector3 = arena.player.global_position
	var wall := StaticBody3D.new()
	wall.name = "PhantomTestWall"
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 3.0, 0.3)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = origin + direction * 1.4 + Vector3.UP * 1.5
	wall.global_basis = Basis.looking_at(direction, Vector3.UP)
	await physics(2)
	var hidden := spawn(arena, TANK, origin + direction * 2.6)
	weaken(hidden, 0.2)
	var before := health_of(hidden)
	await physics(steps(Rules.INTERVAL + 0.3))
	check(is_equal_approx(health_of(hidden), before), "the walled enemy is never struck")
	check(int(effect.los_blocked) >= 1 and int(effect.hits_attempted) == 0, "the blocked line was refused by a world ray; no hit")
	wall.queue_free()
	await physics(2)
	check(await wait_strike(effect, 0, Rules.INTERVAL + 0.3), "with the wall gone the next strike comes")
	check(health_of(hidden) < before and int(effect.hits_attempted) >= 1, "the same enemy is struck now")
	check((arena.passives as Node).owned_visuals().size() <= int(view_of(arena).call("pool_size")), "pooled visuals only")


# ------------------------------------------------------------------ ranks --

func _test_ranks() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(1)
	if not require(arena != null, "the ranks arena composed"):
		return
	var effect := phantom_of(arena)
	for rank in range(1, Rules.MAX_RANK + 1):
		check(bool(arena.player.upgrades.apply(Rules.CARD_ID)) and int((arena.passives as Node).call("passive_rank", Rules.ID)) == rank,
			"rank %d chosen through the real card" % rank)
	check(int(arena.player.upgrades.get_selected_count()) == 1 and not bool(arena.player.upgrades.apply(Rules.CARD_ID)),
		"three ranks take ONE of the five build slots; no rank IV")
	var origin: Vector3 = arena.player.global_position
	var direction := open_direction(arena, 3.0)
	# The follow-up: 200 + 200 on the same enemy, exactly 0.25 s apart.
	var duelist := spawn(arena, TANK, origin + direction * 3.0)
	weaken(duelist, 0.6)
	var before := health_of(duelist)
	check(await wait_strike(effect, 0, Rules.INTERVAL + 0.3), "the first strike")
	await physics(steps(Rules.SECOND_HIT_DELAY) + 2)
	var duel_log: Array = effect.call("hit_log")
	check(is_equal_approx(before - health_of(duelist), 400.0) and duel_log.size() == 2
		and int(duel_log[0].key) == duelist.get_instance_id() and int(duel_log[1].key) == duelist.get_instance_id(),
		"rank II: two scythe hits of 200 on the same enemy")
	check(duel_log.size() == 2 and is_equal_approx(float(duel_log[1].clock) - float(duel_log[0].clock), Rules.SECOND_HIT_DELAY)
		and int(duel_log[1].kind) == Rules.HIT_FOLLOW_UP, "the follow-up exactly 0.25 active seconds later")
	duelist.queue_free()
	await physics(2)
	# Execution strictly below 20 %.
	var doomed := spawn(arena, TANK, origin + direction * 3.0)
	weaken(doomed, 0.15)
	var kills_before := int(arena.kill_count)
	check(await wait_strike(effect, 1, Rules.INTERVAL + 0.3), "the next strike")
	await physics(2)
	check(int(effect.executions) == 1 and int(arena.kill_count) == kills_before + 1
		and (not is_instance_valid(doomed) or int(doomed.get("death_cause")) == DamageSource.PASSIVE),
		"rank III: a regular enemy below 20 % is executed on contact (one PASSIVE kill)")
	# At (not below) 20 %: the first cut is the plain 200; the follow-up then
	# executes. 100 health above the threshold keeps the fraction clearly at or
	# above 20 % for any real maximum (the exact-boundary case is covered by
	# the model suite with an exactly representable maximum).
	var edge := spawn(arena, TANK, origin + direction * 3.0)
	edge.set("health", float(edge.get("max_health")) * Rules.EXECUTE_THRESHOLD + 100.0)
	var edge_before := health_of(edge)
	check(await wait_strike(effect, 2, Rules.INTERVAL + 0.3), "the strike on the 20 % enemy")
	check(is_instance_valid(edge) and is_equal_approx(edge_before - health_of(edge), 200.0) and int(effect.executions) == 1,
		"at 20 %: not executed, the plain 200")
	await physics(steps(Rules.SECOND_HIT_DELAY) + 2)
	check(int(effect.executions) == 2 and int(arena.kill_count) == kills_before + 2, "now below 20 %: the follow-up executes it")
	# A boss-tagged real enemy: never executed, +100 per hit below 20 %.
	var boss := spawn(arena, TANK, origin + direction * 3.0)
	boss.add_to_group(&"bosses")
	weaken(boss, 0.1)
	var boss_before := health_of(boss)
	check(await wait_strike(effect, 3, Rules.INTERVAL + 0.3), "the strike on the boss-tagged enemy")
	await physics(steps(Rules.SECOND_HIT_DELAY) + 2)
	check(is_instance_valid(boss) and not bool(boss.get("is_dead")) and is_equal_approx(boss_before - health_of(boss), 600.0)
		and int(effect.executions) == 2 and int(effect.boss_bonus_hits) == 2,
		"a boss is never executed: 300 per hit below 20 % (two hits)")
	boss.remove_from_group(&"bosses")
	var hud: Dictionary = (arena.passives as Node).call("hud_state")
	check(int(hud.get("hits", 0)) == 2 and float(hud.get("damage", 0.0)) == 200.0 and bool(hud.get("execute", false)),
		"the HUD entry follows the cumulative ranks")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var controller: Node = arena.passives
	var effect := phantom_of(arena)
	var target := spawn(arena, TANK, arena.player.global_position + open_direction(arena, 3.0) * 3.0)
	weaken(target, 0.5)
	await physics(steps(0.5))
	# Pause.
	arena.toggle_pause()
	var paused_steps := int(effect.steps)
	var paused_cooldown := float(effect.cooldown)
	await physics(steps(1.5))
	check(int(effect.steps) == paused_steps and float(effect.cooldown) == paused_cooldown, "pause freezes the countdown")
	arena.toggle_pause()
	var clock := float(effect.clock)
	await physics(1)
	check(float(effect.clock) - clock <= Rules.MAX_STEP + 0.0001, "no catch-up after the pause")
	# A real level-up choice.
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE, "a real level-up choice is open")
	var choice_steps := int(effect.steps)
	await physics(steps(1.5))
	check(int(effect.steps) == choice_steps, "a choice freezes the phantom")
	var offer: Array[StringName] = arena.level_ups.current_offer
	if offer.has(Rules.CARD_ID):
		arena.level_ups.choose(Rules.CARD_ID)
	elif not offer.is_empty():
		arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run resumes")
	# Make the follow-up certain, then travel right after a strike.
	while int(controller.call("passive_rank", Rules.ID)) < 2:
		arena.player.upgrades.apply(Rules.CARD_ID)
	var strikes_before := int(effect.strikes)
	check(await wait_strike(effect, strikes_before, Rules.INTERVAL + 0.3) and int(effect.call("pending_count")) == 1,
		"a strike with a pending follow-up")
	var dropped_before := int(effect.follow_ups_dropped)
	var follow_ups_before := int(effect.follow_ups)
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			shown_during += (controller.call("owned_visuals") as Array).size()
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0, "nothing shows during AREA_TRAVEL")
	check(int(effect.call("pending_count")) == 0 and int(effect.follow_ups_dropped) == dropped_before + 1
		and int(effect.follow_ups) == follow_ups_before and int(effect.transient_resets) >= 1,
		"travel dropped the pending follow-up (it never lands later)")
	check(phantom_of(arena) == effect and int(controller.call("passive_rank", Rules.ID)) == 2 and controller.get_child_count() == 1,
		"the SAME effect keeps its rank in the new area")
	# Restart: a fresh base form.
	var old_controller: Node = controller
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	check(phantom_of(fresh) != null and int((fresh.passives as Node).call("passive_rank", Rules.ID)) == 0
		and int(phantom_of(fresh).hits_attempted) == 0, "Restart: a fresh base-form phantom")
	# Result: no strike afterwards.
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	fresh.combat.clear_transient_actors(null)
	await physics(2)
	var result_effect := phantom_of(fresh)
	var victim := spawn(fresh, TANK, fresh.player.global_position + open_direction(fresh, 3.0) * 3.0)
	weaken(victim, 0.5)
	check(await wait_strike(result_effect, 0, Rules.INTERVAL + 0.3), "the fresh phantom strikes")
	var health_at_result := health_of(victim)
	var attempted := int(result_effect.hits_attempted)
	fresh.finish_run(false, &"hit")
	await frames(6)
	await physics(steps(Rules.INTERVAL + 0.5))
	check(int(fresh.flow_state) == FLOW_RESULT and bool(result_effect.closed) and is_equal_approx(health_of(victim), health_at_result)
		and int(result_effect.hits_attempted) == attempted, "RESULT closes the passive: no strike afterwards")
	check((fresh.passives as Node).owned_visuals().is_empty(), "nothing shows under the result")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(root.find_children("PhantomExecutionerView", "", true, false).is_empty(), "no phantom view survives at the Title")


# ---------------------------------------------------------------- density --

func _test_density() -> void:
	fresh_profile([&"scattergunner"])
	var arena: Node = await new_arena(2)
	if not require(arena != null, "the density arena composed"):
		return
	var effect := phantom_of(arena)
	arena.player.upgrades.apply(Rules.CARD_ID)
	arena.player.upgrades.apply(Rules.CARD_ID)
	var director: Node = arena.director
	var shipped_cap := int(director.max_enemies)
	check(shipped_cap == 240 and DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240, "the shipped live cap is exactly 240 (%d)" % shipped_cap)
	var origin: Vector3 = arena.player.global_position
	var live_before := int(director.call("live_enemy_count"))
	var spawned: Array[Node3D] = []
	for ring in range(10):
		for index in range(30):
			var angle := TAU * float(index) / 30.0 + float(ring) * 0.1
			var radius := 1.6 + float(ring) * 0.75
			var enemy := spawn(arena, WALKER, origin + Vector3(cos(angle), 0.0, sin(angle)) * radius)
			if enemy != null:
				spawned.append(enemy)
	check(spawned.size() == 240 - live_before and int(director.call("live_enemy_count")) == 240
		and spawn(arena, WALKER, origin + Vector3(9.5, 0.0, 0.0)) == null,
		"shipped: the crowd fills EXACTLY 240 live enemies; every further placement is refused (%d admitted)" % spawned.size())
	for index in range(0, spawned.size(), 5):
		weaken(spawned[index], 0.3 + 0.002 * float(index))
	var strikes_before := int(effect.strikes)
	var slowest := 0
	var total := 0
	var measured := 0
	for index in range(steps(Rules.INTERVAL * 2.0 + 0.5)):
		var started := Time.get_ticks_usec()
		await physics_frame
		var spent := Time.get_ticks_usec() - started
		slowest = maxi(slowest, spent)
		total += spent
		measured += 1
	check(int(effect.strikes) >= strikes_before + 2, "the 240 crowd: strikes keep landing")
	check(int(effect.max_strike_shapes) == 1 and int(effect.max_strike_rays) <= Rules.LOS_RAY_BUDGET,
		"each strike is ONE bounded query and at most 6 rays")
	check(int(effect.max_follow_up_shapes) == 0 and int(effect.max_follow_up_rays) <= 1 and int(effect.call("pending_count")) <= 1,
		"each follow-up is at most one ray, no query; at most one pending")
	check(int(director.call("live_enemy_count")) <= 240 and int(effect.sfx_requests) <= int(effect.hits_attempted),
		"the cap holds; at most one slash request per hit")
	check((arena.passives as Node).owned_visuals().size() <= int(view_of(arena).call("pool_size")), "pooled visuals only")
	print("DENSITY phantom_executioner enemies=240 frames=%d avg_us=%d max_us=%d strikes=%d" % [measured,
		total / maxi(measured, 1), slowest, int(effect.strikes)])
