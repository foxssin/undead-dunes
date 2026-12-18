extends SceneTree

# ---------------------------------------------------------------------------
# THUNDER TOTEM GAMEPLAY (docs/PASSIVES.md "Thunder Totem"): the equipped
# Thunder Totem in the REAL shipped Arena for all three characters, bought the
# GENUINE way (the shared node shared.thunder_totem, paid by the viewing
# character through GameProgress) and equipped in the loadout. Headless.
#
#   equip       not equipped: no totem effect, no card; equipped: ONE effect +
#               view, the first totem rises at the first PLAYING steps (base
#               form from the start), the card joins the pool only then, the
#               HUD / inspector entry, nothing else changes (no shared run
#               effect from the purchase)
#   chains      real enemies: strikes on visible enemies near the totem,
#               DamageSource.PASSIVE, identical 45 per strike for every
#               character (a maxed Weapon Damage tree changes nothing), never a
#               direct weapon hit / qualified time / Ultimate kill charge, a
#               kill counted once by the ONE kill pipeline, no strike at a
#               corpse, arcs end on the struck enemies; a base chain over
#               three enemies in a line strikes exactly the nearest two (45
#               each) and every drawn link / bolt piece spans exactly its
#               chain segment under the real camera
#   walls       an enemy behind a real wall is never struck
#   ranks       the real card: 3 targets, a wave every 8 s, two spaced totems
#   lifecycle   pause and a level-up choice freeze the totems; travel drops
#               them (rank kept); Restart composes a fresh base form; RESULT
#               closes (no strike afterwards); Title frees everything
#   density     SHIPPED: the real live cap is exactly 240 (both areas,
#               DirectorRules.SHIPPED_MAX_LIVE_ENEMIES): 300 placements admit
#               exactly 240, chains stay bounded. RESEARCH STRESS (fixture
#               only): this arena's SpawnDirector.max_enemies is explicitly
#               raised to the rejected 300 candidate
#               (DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES), 300 real enemies:
#               bounded queries (32 results) / rays per chain, at most two
#               live totems, at most one crackle per step; prints a DENSITY
#               line (frame time); the override is restored afterwards. No
#               shipped default, data file or setting changes
#
# Summary: "THUNDER TOTEM GAMEPLAY checks=N failures=M sections=K/6"; exit 1
# on any failure. All four persistence leases; in-memory profile stores; real
# files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/thunder_totem_gameplay.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/thunder_totem_rules.gd")
const View := preload("res://scripts/passives/thunder_totem_view.gd")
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
const NODE := &"shared.thunder_totem"
const SECTION_MINIMUMS := {"equip": 16, "chains": 16, "walls": 6, "ranks": 10, "lifecycle": 16, "density": 8}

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
	begin_section("chains")
	await _test_chains()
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
	print("THUNDER TOTEM GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func fresh_profile(equip_for: Array = [], extra: Callable = Callable()) -> bool:
	# A new in-memory lease. Thunder Totem is bought the GENUINE way: the
	# shared node, paid by the Desert Reaper (the "viewing" character) with
	# the live quote; equipped in slot 1 of each character in `equip_for`.
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	var ok := true
	if not equip_for.is_empty():
		var quote: Dictionary = gp.get_purchase_quote(&"shared", &"desert_reaper", NODE)
		ok = bool(gp.purchase_shared_node(&"desert_reaper", NODE, int(quote.target_rank), int(quote.cost)).ok)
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


func totem_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).get("totem") if arena != null and arena.get("passives") != null else null


func spawn(arena: Node, path: String, at: Vector3, health_multiplier: float = 1.0) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func wait_totem(arena: Node, seconds: float = 1.0) -> Vector3:
	# The floor point of the first live totem (INF when none rose in time).
	var effect := totem_of(arena)
	for index in range(steps(seconds)):
		if effect != null and int(effect.call("live_count")) > 0:
			return (effect.call("totem_positions") as Array)[0]
		await physics_frame
	return Vector3.INF


func open_direction(arena: Node, from: Vector3, distance: float) -> Vector3:
	# A flat direction from the totem tip with a clear world line to `distance`.
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var origin := from + Vector3.UP * Rules.TIP_HEIGHT
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var end := from + direction * (distance + 0.5) + Vector3.UP * Rules.AIM_HEIGHT
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, end, 1)).is_empty() \
				and space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP * 0.9, end, 1)).is_empty():
			return direction
	return Vector3.RIGHT


func health_lost(enemy: Node3D) -> float:
	if enemy == null or not is_instance_valid(enemy):
		return 0.0
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func piece_spans(sprite: Sprite3D, from: Vector3, to: Vector3, basis: Basis) -> bool:
	# The drawn bolt piece covers EXACTLY from -> to on screen: centred on the
	# segment midpoint, along the segment's screen direction, its two rendered
	# ends one half texel (View.ARC_PIXEL / 2, the join overlap) beyond `from`
	# and `to`. 1 mm tolerance (float32 transforms; a texel is 40 mm).
	if sprite == null or not sprite.visible or sprite.texture == null:
		return false
	var span := Vector2((to - from).dot(basis.x), (to - from).dot(basis.y))
	if span.length() < 1.0e-3:
		return false
	var direction := span.normalized()
	var half := sprite.transform.basis.x * (float(sprite.texture.get_width()) * View.ARC_PIXEL * 0.5)
	var start := sprite.transform.origin - half
	var end := sprite.transform.origin + half
	var start_off := Vector2((start - from).dot(basis.x), (start - from).dot(basis.y))
	var end_off := Vector2((end - to).dot(basis.x), (end - to).dot(basis.y))
	var overlap := View.ARC_PIXEL * 0.5
	return sprite.transform.origin.distance_to((from + to) * 0.5) < 0.001 \
		and start_off.distance_to(-direction * overlap) < 0.001 and end_off.distance_to(direction * overlap) < 0.001


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	fresh_profile([])
	var bare: Node = await new_arena(0)
	if not require(bare != null, "the bare arena composed"):
		return
	check(totem_of(bare) == null and not (bare.player.upgrades as UpgradeState).get_eligible_ids().has(Rules.CARD_ID)
		and (bare.player.upgrades as UpgradeState).check_rank_up(Rules.CARD_ID) == UpgradeState.REASON_NOT_IN_POOL,
		"not equipped: no totem effect and never offered")
	# Owned but NOT equipped: still nothing (no unconditional run bonus).
	check(fresh_profile([]) and bool(gp.purchase_shared_node(&"gunslinger", NODE).ok), "bought on the shared page")
	var owned_only: Node = await new_arena(0)
	check(totem_of(owned_only) == null and (owned_only.passives as Node).call("hud_state") == {},
		"owned but not equipped: the run has no totem at all")
	check(bool(gp.capture_run_build(&"gunslinger").call("is_shared_neutral")), "owning it adds no shared run effect")
	for index in range(CHARACTER_IDS.size()):
		var character_id := CHARACTER_IDS[index]
		check(fresh_profile([character_id]), "%s: bought (Reaper pays) and equipped" % character_id)
		var arena: Node = await new_arena(index)
		if not require(arena != null and totem_of(arena) != null, "%s: the arena composed the totem" % character_id):
			return
		check((arena.passives as Node).get_child_count() == 1 and bool((arena.passives as Node).call("has_passive", Rules.ID)),
			"%s: exactly one totem view" % character_id)
		var spot: Vector3 = await wait_totem(arena, 0.5)
		check(spot.is_finite() and Vector2(spot.x - arena.player.global_position.x, spot.z - arena.player.global_position.z).length()
			<= Rules.SPAWN_DISTANCE + 0.01, "%s: the base form plants a totem near the player from the start" % character_id)
		check((arena.player.upgrades as UpgradeState).get_eligible_ids().has(Rules.CARD_ID)
			and int((arena.passives as Node).call("passive_rank", Rules.ID)) == 0, "%s: the card joins the pool; rank 0" % character_id)
	var arena_hud: Node = current_scene
	var hud: Dictionary = (arena_hud.passives as Node).call("hud_state")
	check(StringName(hud.get("id", &"")) == Rules.ID and int(hud.get("targets", 0)) == 2 and String(hud.get("line", "")).contains("Thunder Totem"),
		"the HUD / inspector entry names Thunder Totem with its base numbers")


# ----------------------------------------------------------------- chains --

func _test_chains() -> void:
	fresh_profile(CHARACTER_IDS, func() -> void:
		for rank in range(3):
			gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage"))
	var per_hit: Array[float] = []
	for index in range(CHARACTER_IDS.size()):
		var character_arena: Node = await new_arena(index)
		if not require(character_arena != null, "%s: arena" % CHARACTER_IDS[index]):
			return
		var character_effect := totem_of(character_arena)
		var character_spot: Vector3 = await wait_totem(character_arena)
		var character_dir := open_direction(character_arena, character_spot, 3.0)
		var target := spawn(character_arena, TANK, character_spot + character_dir * 2.0, 1000.0)
		await physics(steps(2.2))
		var hits := int(character_effect.hits_confirmed)
		per_hit.append(health_lost(target) / maxf(1.0, float(hits)))
		check(hits >= 2 and int(character_arena.combat.direct_hits) == 0 and int(character_arena.combat.qualifying_direct_hits) == 0,
			"%s: %d strikes, never direct weapon hits / qualified time" % [CHARACTER_IDS[index], hits])
	check(per_hit.size() == 3 and is_equal_approx(per_hit[0], 45.0) and is_equal_approx(per_hit[1], 45.0)
		and is_equal_approx(per_hit[2], 45.0), "identical 45 per strike for all characters (a maxed Weapon Damage tree changes nothing)")
	var arena: Node = await new_arena(2)
	var effect := totem_of(arena)
	var spot: Vector3 = await wait_totem(arena)
	var direction := open_direction(arena, spot, 3.0)
	var walker := spawn(arena, WALKER, spot + direction * 1.8)
	var kills_before := int(arena.kill_count)
	var economy_before := int(arena.progress_run.economy_kills)
	var ultimate_kills := int(arena.ultimates.charge.kills_counted)
	for index in range(steps(4.5)):
		await physics_frame
		if int(effect.kills) > 0:
			break
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1, "the walker dies by the chain: one kill in the run count")
	check(not is_instance_valid(walker) or int(walker.get("death_cause")) == DamageSource.PASSIVE, "death attributed to PASSIVE")
	check(int(arena.progress_run.economy_kills) == economy_before + 1 and int(arena.direct_weapon_kills) == 0,
		"credited once to the played character's economy; not a direct weapon kill")
	check(int(arena.ultimates.charge.kills_counted) == ultimate_kills, "no Ultimate kill charge from the totem")
	var attempted := int(effect.hits_attempted)
	await physics(steps(2.0))
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1 and int(effect.hits_attempted) == attempted,
		"no strike at the corpse, no second kill credit")
	var tank := spawn(arena, TANK, spot + direction * 2.0, 1000.0)
	var chains_before := int(effect.chains)
	var waves_before := int(effect.waves)
	# The corpse check above outlasts the first totem: all of its pulses are
	# spent, so nothing can strike the tank until the next wave raises a new
	# totem. Wait up to one full spawn interval (plus a tick of margin) and
	# stop at the first chain.
	for index in range(steps(Rules.SPAWN_INTERVAL) + 1):
		await physics_frame
		if int(effect.chains) > chains_before:
			break
	check(int(effect.chains) > chains_before and int(effect.waves) == waves_before + 1,
		"the next wave (exactly one new wave) brings the strike on the fresh enemy")
	check(is_equal_approx(health_lost(tank), 45.0), "that first strike costs the fresh enemy exactly 45")
	var links: Array = (arena.passives.totem_view as Node).call("active_links")
	var ends_ok := not links.is_empty()
	for link: Dictionary in links:
		ends_ok = ends_ok and (link.to as Vector3).distance_to(tank.global_position + Vector3.UP * Rules.AIM_HEIGHT) < 0.6
	check(health_lost(tank) > 0.0 and ends_ok, "right after a strike the drawn arcs end on the struck enemy")
	# A real base chain over three enemies in an open line: nearest first, then
	# the nearest jump, never a third target at rank 0; every drawn link and
	# bolt piece sits exactly on the chain's points under the REAL camera.
	var line_arena: Node = await new_arena(0)
	if not require(line_arena != null, "the chain-line arena composed"):
		return
	var line_effect := totem_of(line_arena)
	var line_spot: Vector3 = await wait_totem(line_arena)
	# 2 m apart (tank radius 0.7): the third is within the 3 m jump of the
	# second, so only the base target count keeps it out of the chain.
	var line_dir := open_direction(line_arena, line_spot, 6.5)
	var near := spawn(line_arena, TANK, line_spot + line_dir * 2.0, 1000.0)
	var middle := spawn(line_arena, TANK, line_spot + line_dir * 4.0, 1000.0)
	var last := spawn(line_arena, TANK, line_spot + line_dir * 6.0, 1000.0)
	var line_before := int(line_effect.chains)
	for index in range(steps(1.2)):
		await physics_frame
		if int(line_effect.chains) > line_before:
			break
	var line_log: Array = line_effect.call("chain_log")
	var newest: Dictionary = line_log[line_log.size() - 1] if not line_log.is_empty() else {}
	check(near != null and middle != null and last != null and (newest.get("targets", []) as Array)
		== [near.get_instance_id(), middle.get_instance_id()], "base chain: the nearest enemy, then the nearest jump (2 targets)")
	check(is_equal_approx(health_lost(near), Rules.DAMAGE) and is_equal_approx(health_lost(middle), Rules.DAMAGE)
		and is_equal_approx(health_lost(last), 0.0), "one chain: exactly 45 to each of the two, the third enemy is untouched")
	var line_view: Node = line_arena.passives.totem_view
	var line_links: Array = line_view.call("active_links")
	var points: Array = newest.get("points", [])
	var exact := line_links.size() == 2 and points.size() == 3
	var pieces: Array = line_view.get("pieces")
	var basis: Basis = line_view.get("view_basis")
	for link: Dictionary in line_links:
		var hop := -1
		for index in range(points.size() - 1):
			if (link.from as Vector3).is_equal_approx(points[index]) and (link.to as Vector3).is_equal_approx(points[index + 1]):
				hop = index
		exact = exact and hop >= 0
		var polyline: PackedVector3Array = line_view.call("link_polyline", int(link.index))
		exact = exact and polyline.size() == View.KINKS + 2 and polyline[0].is_equal_approx(link.from) \
			and polyline[polyline.size() - 1].is_equal_approx(link.to)
		for piece in range(mini(polyline.size() - 1, View.MAIN_PIECES)):
			exact = exact and piece_spans(pieces[int(link.index) * View.LINK_PIECES + piece], polyline[piece], polyline[piece + 1], basis)
	check(exact, "every drawn link and its bolt pieces run exactly from the hop start to the struck aim point")
	check(points.size() == 3 and (points[0] as Vector3).is_equal_approx(line_spot + Vector3.UP * Rules.TIP_HEIGHT)
		and (points[1] as Vector3).distance_to(near.global_position + Vector3.UP * Rules.AIM_HEIGHT) < 0.6
		and (points[2] as Vector3).distance_to(middle.global_position + Vector3.UP * Rules.AIM_HEIGHT) < 0.6,
		"the chain starts exactly at the drawn rod tip and ends on the two struck enemies")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the wall arena composed"):
		return
	var effect := totem_of(arena)
	var spot: Vector3 = await wait_totem(arena)
	var direction := open_direction(arena, spot, 3.0)
	var wall := StaticBody3D.new()
	wall.name = "TotemTestWall"
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 3.0, 0.3)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = spot + direction * 1.2 + Vector3.UP * 1.5
	wall.global_basis = Basis.looking_at(direction, Vector3.UP)
	await physics(2)
	var hidden := spawn(arena, TANK, spot + direction * 2.4, 1000.0)
	await physics(steps(2.5))
	check(is_equal_approx(health_lost(hidden), 0.0), "the walled enemy is never struck")
	check(int(effect.los_blocked) >= 1, "the blocked segment was refused by a world ray")
	check(int(effect.hits_attempted) == 0, "no strike happened at all")
	wall.queue_free()
	await physics(2)
	await physics(steps(1.1))
	check(health_lost(hidden) > 0.0, "with the wall gone the same enemy is struck")
	check(int(effect.hits_attempted) >= 1 and (effect.call("chain_log") as Array).size() >= 1, "the chain log records it")
	check((arena.passives as Node).owned_visuals().size() <= int((arena.passives.totem_view as Node).call("pool_size")),
		"pooled visuals only")


# ------------------------------------------------------------------ ranks --

func _test_ranks() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(1)
	if not require(arena != null, "the ranks arena composed"):
		return
	var effect := totem_of(arena)
	for rank in range(1, Rules.MAX_RANK + 1):
		check(bool(arena.player.upgrades.apply(Rules.CARD_ID)) and int((arena.passives as Node).call("passive_rank", Rules.ID)) == rank,
			"rank %d chosen through the real card" % rank)
	check(int(arena.player.upgrades.get_selected_count()) == 1, "three ranks take ONE of the five build slots")
	check(not bool(arena.player.upgrades.apply(Rules.CARD_ID)), "no rank IV")
	# The rank III wave: wait for the next wave (at most 8 s).
	var waves := int(effect.waves)
	for index in range(steps(8.5)):
		await physics_frame
		if int(effect.waves) > waves:
			break
	await physics(2)
	var positions: Array = effect.call("totem_positions")
	check(int(effect.waves) > waves and positions.size() == 2, "rank III: a wave of two totems")
	check(positions.size() == 2 and (positions[0] as Vector3).distance_to(positions[1]) >= Rules.MIN_SPACING,
		"at distinct ground positions")
	check(float(effect.cooldown) <= Rules.RANK_TWO_INTERVAL and float(effect.cooldown) > Rules.RANK_TWO_INTERVAL - 0.2,
		"the next wave is due 8 active seconds after this one")
	var hud: Dictionary = (arena.passives as Node).call("hud_state")
	check(int(hud.get("targets", 0)) == 3 and int(hud.get("totems", 0)) == 2 and float(hud.get("interval", 0.0)) == 8.0,
		"the HUD entry follows the cumulative ranks")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var controller: Node = arena.passives
	var effect := totem_of(arena)
	var spot: Vector3 = await wait_totem(arena)
	spawn(arena, TANK, spot + open_direction(arena, spot, 3.0) * 2.0, 1000.0)
	await physics(steps(0.3))
	# Pause.
	arena.toggle_pause()
	var paused_steps := int(effect.steps)
	var paused_records: String = str(effect.call("totem_records"))
	var paused_cooldown := float(effect.cooldown)
	await physics(steps(1.5))
	check(int(effect.steps) == paused_steps and str(effect.call("totem_records")) == paused_records
		and float(effect.cooldown) == paused_cooldown, "pause freezes the totems and the countdown")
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
	var choice_hits := int(effect.hits_attempted)
	await physics(steps(1.5))
	check(int(effect.steps) == choice_steps and int(effect.hits_attempted) == choice_hits, "a choice freezes the totems")
	var offer: Array[StringName] = arena.level_ups.current_offer
	check(offer.has(Rules.CARD_ID) or not arena.player.upgrades.get_eligible_ids().is_empty(), "the offer is a real level-up draw")
	if offer.has(Rules.CARD_ID):
		arena.level_ups.choose(Rules.CARD_ID)
	elif not offer.is_empty():
		arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run resumes")
	var rank_after := int(controller.call("passive_rank", Rules.ID))
	# Travel.
	await physics(2)
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	var live_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			if not (controller.call("owned_visuals") as Array).is_empty():
				shown_during += 1
			live_during += int(effect.call("live_count"))
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0 and live_during == 0, "nothing stands or shows during AREA_TRAVEL")
	check(int(effect.transient_resets) >= 1 and int(controller.get("travel_cancels")) >= 1, "travel cleared the transients")
	check(totem_of(arena) == effect and int(controller.call("passive_rank", Rules.ID)) == rank_after
		and controller.get_child_count() == 1, "the SAME effect keeps its rank in the new area")
	# Restart: a fresh base form.
	var old_controller: Node = controller
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	check(totem_of(fresh) != null and int((fresh.passives as Node).call("passive_rank", Rules.ID)) == 0
		and int(totem_of(fresh).hits_attempted) == 0, "Restart: a fresh base-form totem")
	# Result: no strike afterwards.
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	fresh.combat.clear_transient_actors(null)
	await physics(2)
	var result_effect := totem_of(fresh)
	var result_spot: Vector3 = await wait_totem(fresh)
	var victim := spawn(fresh, TANK, result_spot + open_direction(fresh, result_spot, 3.0) * 2.0, 1000.0)
	await physics(steps(1.1))
	var health_at_result := float(victim.get("health"))
	var attempted := int(result_effect.hits_attempted)
	fresh.finish_run(false, &"hit")
	await frames(6)
	await physics(steps(2.5))
	check(int(fresh.flow_state) == FLOW_RESULT and bool(result_effect.closed) and int(result_effect.call("live_count")) == 0,
		"the result closes the passive and removes every totem")
	check(float(victim.get("health")) == health_at_result and int(result_effect.hits_attempted) == attempted,
		"no strike after RESULT")
	check((fresh.passives as Node).owned_visuals().is_empty(), "nothing shows under the result")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(root.find_children("ThunderTotemView", "", true, false).is_empty(), "no totem view survives at the Title")


# ---------------------------------------------------------------- density --

func _test_density() -> void:
	fresh_profile([&"scattergunner"])
	var arena: Node = await new_arena(2)
	if not require(arena != null, "the density arena composed"):
		return
	var effect := totem_of(arena)
	arena.player.upgrades.apply(Rules.CARD_ID)
	var spot: Vector3 = await wait_totem(arena)
	var director: Node = arena.director
	# SHIPPED behaviour first: the real live cap is EXACTLY 240 (both areas,
	# DirectorRules.SHIPPED_MAX_LIVE_ENEMIES). 300 placements in ten rings
	# around the totem: exactly 240 are admitted, the rest are refused.
	var shipped_cap := int(director.max_enemies)
	check(shipped_cap == 240 and DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240,
		"the shipped live cap is exactly 240 (%d)" % shipped_cap)
	var placements: Array[Vector3] = []
	for ring in range(10):
		for index in range(30):
			var angle := TAU * float(index) / 30.0 + float(ring) * 0.1
			var radius := 1.4 + float(ring) * 0.8
			placements.append(spot + Vector3(cos(angle), 0.0, sin(angle)) * radius)
	var live_before := int(director.call("live_enemy_count"))
	var spawned := 0
	var refused: Array[Vector3] = []
	for at in placements:
		if spawn(arena, WALKER, at, 1000.0) != null:
			spawned += 1
		else:
			refused.append(at)
	check(spawned == 240 - live_before and refused.size() == placements.size() - spawned
		and int(director.call("live_enemy_count")) == 240 and spawn(arena, WALKER, spot + Vector3(9.5, 0.0, 0.0), 1000.0) == null,
		"shipped: the crowd fills EXACTLY 240 live enemies; every further placement is refused (%d admitted, %d refused)"
			% [spawned, refused.size()])
	var shipped_chains := int(effect.chains)
	await physics(steps(2.0))
	check(int(effect.chains) > shipped_chains and int(effect.max_chain_shapes) <= Rules.chain_targets(1)
		and int(effect.max_chain_rays) <= Rules.LOS_RAY_BUDGET and int(director.call("live_enemy_count")) <= 240,
		"shipped 240 crowd: chains strike with bounded queries / rays; the cap holds")
	# RESEARCH STRESS (fixture only): the rejected 300 candidate
	# (DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES) by an explicit, isolated
	# override of THIS arena's SpawnDirector.max_enemies, restored below. No
	# shipped default, data file or setting changes.
	director.max_enemies = DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES
	for at in refused:
		if spawn(arena, WALKER, at, 1000.0) != null:
			spawned += 1
	check(spawned >= 280, "a dense real crowd at the research density (%d of 300 enemies)" % spawned)
	var sfx_before := int(effect.sfx_requests)
	var striking_before := int(effect.chains)
	var slowest := 0
	var total := 0
	var measured := 0
	for index in range(steps(6.0)):
		var started := Time.get_ticks_usec()
		await physics_frame
		var spent := Time.get_ticks_usec() - started
		slowest = maxi(slowest, spent)
		total += spent
		measured += 1
	print("DENSITY totem_crowd300 enemies=%d frames=%d avg_usec=%d peak_usec=%d chains=%d max_rays=%d max_shapes=%d" % [spawned,
		measured, roundi(float(total) / float(maxi(1, measured))), slowest, int(effect.chains) - striking_before, int(effect.max_chain_rays),
		int(effect.max_chain_shapes)])
	check(int(effect.queries.last_raw_results) <= Rules.CANDIDATE_BUDGET, "every candidate query is capped at 32 results")
	check(int(effect.chains) > striking_before and int(effect.max_chain_length) <= Rules.chain_targets(1),
		"chains strike in the crowd, never more than the rank's targets")
	check(int(effect.max_chain_shapes) <= Rules.chain_targets(1) and int(effect.max_chain_rays) <= Rules.LOS_RAY_BUDGET,
		"at most one query per hop and the ray budget per chain")
	check(int(effect.max_live) <= Rules.MAX_TOTEMS and int(effect.max_wave_rays) <= Rules.SPAWN_PROBES * 2,
		"bounded live totems and placement rays")
	check(int(effect.sfx_requests) - sfx_before <= int(effect.chains) - striking_before, "at most one crackle per striking chain")
	check((arena.passives as Node).owned_visuals().size() <= int((arena.passives.totem_view as Node).call("pool_size")),
		"fixed sprite pools under load")
	check(int(effect.hits_attempted) == int(effect.hits_confirmed) + int(effect.hits_refused), "every strike is accounted for")
	check(int(arena.combat.direct_hits) == 0, "still never a direct weapon hit")
	# End of the research stress: the fixture's override is restored.
	director.max_enemies = shipped_cap
	check(int(director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
		and spawn(arena, WALKER, spot + Vector3(9.5, 0.0, 0.0), 1000.0) == null,
		"the research override is restored to the shipped 240 cap (over-cap spawns refused again)")
