extends SceneTree

# ---------------------------------------------------------------------------
# SCRAP GUARDIANS VISUAL (Scrap Guardians + the ballistic spit extension): REAL
# rendered captures in the shipped arena of
#   shields   the equipped Scrap Guardians for all three characters at
#             1280x720 and 640x480: base form (2 shields), rank II (3), the
#             DIMMED empty pool and the bright recharged pool
#   spit      the Bloated lob from the GAME camera and from a SIDE camera:
#             the warning (belly charge, chevron hint, landing marker on the
#             fixed ground point), the rise, the apex, the falling ball with
#             its ground shadow, a shield BLOCK (spark) and a ground landing
#             (puff)
#   combo     Warden + Sentinel + Scrap together (Shared Passive Slots III)
# The geometry checks also run headless: what is seen is what blocks / flies
# (shield sprites ARE the swept shield centres, the glob IS the ball, the
# shadow lies on the ground under it, the marker lies on the target, the
# spark at the block point; every shield sprite / the glob is drawn exactly
# 2 x its physical radius), everything projects inside the game camera's
# view at both window sizes, pooled visuals only. Run once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/scrap_guardians_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/scrap_guardians_visual.gd -- --out=<folder>/compat
#
# Summary: "SCRAP GUARDIANS VISUAL captures=N checks=N failures=0 sections=3/3".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Rules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapView := preload("res://scripts/passives/scrap_guardians_view.gd")
const SpitScript := preload("res://scripts/combat/spit_projectile.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const SECTION_MINIMUMS := {"shields": 30, "spit": 30, "combo": 5}
const CARD := &"scrap_guardians"
const OUTPUT := "scrap_guardians"

var checks := 0
var failures := 0
var captures := 0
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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	print("RENDERER ", RenderingServer.get_current_rendering_method(), " display=", DisplayServer.get_name())
	begin_section("shields")
	for index in range(CHARACTER_IDS.size()):
		await _shields_scenario(index, SIZES[index % SIZES.size()])
	end_section()
	begin_section("spit")
	for dimensions in SIZES:
		await _spit_scenario(dimensions)
	end_section()
	begin_section("combo")
	await _combo_scenario()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("SCRAP GUARDIANS VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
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


func capture(file_name: String) -> void:
	# The world is held still (tree paused) for the one rendered frame.
	if DisplayServer.get_name() == "headless":
		return
	paused = true
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, "%s-%s.png" % [file_name, renderer]))
	captures += 1
	paused = false


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func equip_profile(character_id: StringName, triple: bool = false) -> bool:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for owner_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(owner_id, 60 * 1800)
	var ok := bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.passive.scrap_guardians").ok)
	if triple:
		ok = ok and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
			and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers").ok) \
			and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
			and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
			and bool(gp.equip_passive(character_id, 0, WardenRules.ID).ok) \
			and bool(gp.equip_passive(character_id, 1, SentinelRules.ID).ok) \
			and bool(gp.equip_passive(character_id, 2, Rules.ID).ok)
	else:
		ok = ok and bool(gp.equip_passive(character_id, 0, Rules.ID).ok)
	return ok


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "upgrade_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9191)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	await physics(2)
	return arena


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func clear_direction(arena: Node, distance: float) -> Vector3:
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-direction.z, 0.0, direction.x) * 0.8
		var clear := true
		for height: float in [0.9, 2.4]:
			for offset: Vector3 in [Vector3.ZERO, side, -side]:
				var start := hero.global_position + Vector3.UP * height + offset
				clear = clear and space.intersect_ray(PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func on_screen(point: Vector3) -> bool:
	# Projects inside the game camera's view (both window sizes).
	var camera := root.get_camera_3d()
	if camera == null or camera.is_position_behind(point):
		return false
	return root.get_visible_rect().has_point(camera.unproject_position(point))


func shields_match(arena: Node) -> bool:
	# The visible shield sprites ARE the effect's swept shield centres.
	var view: Node = arena.passives.scrap_view
	var spots: Array = (arena.passives.scrap as RefCounted).call("shield_positions")
	var shown := 0
	var same := true
	for index in range((view.get("shields") as Array).size()):
		var sprite: Sprite3D = (view.get("shields") as Array)[index]
		if sprite.visible:
			shown += 1
			same = same and index < spots.size() and sprite.global_position.is_equal_approx(spots[index])
	return same and shown == spots.size()


func spawn_bloated(arena: Node, offset: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(BLOATED), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, (arena.player as Node3D).global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("screen_check_override", 1)
		enemy.set("spit_age", 10.0)
		enemy.set("spit_visible_time", 5.0)
	return enemy


func live_spit(arena: Node) -> SpitScript:
	for node: Node3D in arena.combat.hostile.get("slots"):
		if bool(node.get("active")):
			return node as SpitScript
	return null


func align_shield(arena: Node, spit: SpitScript, index: int) -> void:
	# Determinism (see scrap_guardians_gameplay.gd): shield `index` meets the ball.
	var effect: RefCounted = arena.passives.scrap
	var hero: Node3D = arena.player
	var t := spit.age
	while t <= spit.lob_time:
		if flat(spit.point_at(t), hero.global_position) <= Rules.ORBIT_RADIUS:
			var at := spit.point_at(t)
			var angle := atan2(at.z - hero.global_position.z, at.x - hero.global_position.x)
			var count := int(effect.get("shield_total"))
			effect.set("phase", wrapf(angle - TAU * float(index) / float(count) - Rules.angular_speed() * (t - spit.age), 0.0, TAU))
			return
		t += 0.002


func use_camera(camera: Camera3D) -> void:
	if camera != null and is_instance_valid(camera):
		camera.current = true


func side_camera(arena: Node, from: Vector3, to: Vector3) -> Camera3D:
	# A side view of the flight line (from + to midpoint, 6 m to the side).
	var middle := (from + to) * 0.5 + Vector3.UP * 1.0
	var line := Vector3(to.x - from.x, 0.0, to.z - from.z).normalized()
	var side := Vector3(-line.z, 0.0, line.x)
	var camera := Camera3D.new()
	camera.name = "ScrapVisualSideCamera"
	arena.add_child(camera)
	camera.global_position = middle + side * 6.5 + Vector3.UP * 0.6
	camera.look_at(middle, Vector3.UP)
	camera.fov = 55.0
	return camera


# ---------------------------------------------------------------- shields --

func _shields_scenario(character_index: int, dimensions: Vector2i) -> void:
	var who := "%s %dx%d" % [CHARACTER_IDS[character_index], dimensions.x, dimensions.y]
	set_window(dimensions)
	check(equip_profile(CHARACTER_IDS[character_index]), "%s: Scrap Guardians bought and equipped" % who)
	var arena: Node = await new_arena(character_index)
	if arena == null or arena.passives.scrap == null:
		check(false, "%s: the arena composed with Scrap Guardians" % who)
		return
	var effect: RefCounted = arena.passives.scrap
	var view: Node = arena.passives.scrap_view
	var hero: Node3D = arena.player
	await physics(6)
	check(int(view.call("visible_shields")) == 2 and shields_match(arena), "%s: two drawn shields ARE the hit centres" % who)
	var radii := true
	for spot: Vector3 in effect.call("shield_positions"):
		# CHANGED CONTRACT (passive formation): the inner ring is 2.2 m at 1.4 m.
		radii = radii and absf(flat(spot, hero.global_position) - Rules.ORBIT_RADIUS) < 0.01 \
			and absf(spot.y - hero.global_position.y - Rules.HIT_HEIGHT) < 0.01 and Rules.HIT_HEIGHT == 1.4
		radii = radii and on_screen(spot)
	check(radii, "%s: on the 2.2 m orbit at 1.4 m, inside the view" % who)
	check(bool(view.get("armed_look")), "%s: bright while charged" % who)
	await capture("shields-base-%s" % who.replace(" ", "-"))
	effect.call("claim_block", 99001 + character_index, 0, (effect.call("shield_positions") as Array)[0])
	await physics(3)
	check(not bool(view.get("armed_look")) and int(view.call("visible_shields")) == 2
		and ((view.get("shields") as Array)[0] as Sprite3D).modulate == ScrapView.EMPTY_TINT, "%s: empty = drawn but DIMMED" % who)
	check(int(view.call("visible_sparks")) >= 1, "%s: the block spark shows" % who)
	await capture("shields-empty-spark-%s" % who.replace(" ", "-"))
	await physics(steps(Rules.BASE_RECHARGE + 0.2))
	check(bool(view.get("armed_look")) and int(effect.get("charges")) == 1, "%s: recharged and bright again" % who)
	arena.player.upgrades.apply(CARD)
	arena.player.upgrades.apply(CARD)
	await physics(4)
	check(int(view.call("visible_shields")) == 3 and shields_match(arena), "%s: rank II draws THREE shields at the hit centres" % who)
	check(arena.passives.owned_visuals().size() <= ScrapView.MAX_SHIELDS + ScrapView.MAX_SPARKS, "%s: pooled visuals only" % who)
	# SHARED GEOMETRY: every drawn shield spans the physical hit diameter
	# 2 x Rules.SHIELD_RADIUS (larger texture dimension incl. its contour),
	# nearest-filtered, on the shared plate texture.
	var sized := absf(float(view.call("shield_extent")) - 2.0 * Rules.SHIELD_RADIUS) < 0.0001
	var shield_sprites: Array = view.get("shields")
	var plate: Texture2D = (shield_sprites[0] as Sprite3D).texture if not shield_sprites.is_empty() else null
	for sprite: Sprite3D in shield_sprites:
		sized = sized and sprite.texture == plate and sprite.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST \
			and absf(maxf(plate.get_width(), plate.get_height()) * sprite.pixel_size * sprite.scale.y - 2.0 * Rules.SHIELD_RADIUS) < 0.0001
	check(sized and plate != null, "%s: every shield sprite is drawn %.2f m = 2 x the %.2f m hit radius" % [who,
		float(view.call("shield_extent")), Rules.SHIELD_RADIUS])
	await capture("shields-rank2-%s" % who.replace(" ", "-"))


# ------------------------------------------------------------------- spit --

func _spit_scenario(dimensions: Vector2i) -> void:
	var size_label := "%dx%d" % [dimensions.x, dimensions.y]
	set_window(dimensions)
	check(equip_profile(&"desert_reaper"), "%s: Scrap Guardians equipped" % size_label)
	var arena: Node = await new_arena(1)
	var hero: Node3D = arena.player
	var game_camera := root.get_camera_3d()
	var direction := clear_direction(arena, 6.0)
	# 1) A ground landing, watched from the game camera, then the side camera.
	var bloated := spawn_bloated(arena, direction * 5.0)
	var started := false
	for index in range(30):
		if int(bloated.get("spit_state")) == 1:
			started = true
			break
		await physics_frame
	check(started, "%s: the warning starts" % size_label)
	var target: Vector3 = bloated.get("spit_target")
	var marker: Vector3 = bloated.call("spit_marker_position")
	check(bool(bloated.call("is_spit_warning_visible")) and flat(marker, target) < 0.01, "%s: charge, hint and the marker on the target" % size_label)
	check(on_screen(marker) and on_screen(bloated.global_position + Vector3.UP * 0.9), "%s: marker and belly inside the view" % size_label)
	await physics(steps(0.45))
	# The player steps away: the marker does not follow.
	hero.global_position += Vector3(-direction.z, 0.0, direction.x) * 1.8
	await physics(3)
	check((bloated.call("spit_marker_position") as Vector3).is_equal_approx(marker), "%s: the marker stays on the fixed point" % size_label)
	await capture("spit-warning-game-%s" % size_label)
	var side := side_camera(arena, bloated.global_position, target)
	side.current = true
	await capture("spit-warning-side-%s" % size_label)
	use_camera(game_camera)
	var spit: SpitScript = null
	for index in range(steps(1.0)):
		spit = live_spit(arena)
		if spit != null:
			break
		await physics_frame
	check(spit != null, "%s: the ball is thrown" % size_label)
	if spit == null:
		side.queue_free()
		return
	check(absf(spit.glob_extent() - 2.0 * spit.radius) < 0.0001 and is_equal_approx(spit.shadow.pixel_size, spit.glob.pixel_size),
		"%s: the glob is drawn %.2f m = 2 x its frozen %.2f m radius" % [size_label, spit.glob_extent(), spit.radius])
	var apex_time := spit.lob_rise / spit.lob_gravity
	var phases := [["rise", apex_time * 0.4], ["apex", apex_time], ["descent", apex_time + (spit.lob_time - apex_time) * 0.6]]
	for phase: Array in phases:
		var label := String(phase[0])
		while spit.active and spit.age < float(phase[1]):
			await physics_frame
		if not spit.active:
			check(false, "%s: the ball was still flying at the %s" % [size_label, label])
			continue
		check(spit.glob.visible and spit.glob.global_position.is_equal_approx(spit.global_position)
			and spit.global_position.distance_to(spit.point_at(spit.age)) < 0.001, "%s %s: the glob IS the ball on its arc" % [size_label, label])
		check(spit.shadow.visible and absf(spit.shadow.global_position.y - (spit.ground_y + SpitScript.SHADOW_LIFT)) < 0.01
			and flat(spit.shadow.global_position, spit.global_position) < 0.01, "%s %s: the shadow lies below it" % [size_label, label])
		check(on_screen(spit.global_position), "%s %s: inside the game view" % [size_label, label])
		if label == "rise":
			check(spit.velocity().y > 0.0, "%s: rising" % size_label)
		elif label == "descent":
			check(spit.velocity().y < 0.0 and spit.global_position.y < spit.point_at(apex_time).y, "%s: falling" % size_label)
		await capture("spit-%s-game-%s" % [label, size_label])
		side.current = true
		await capture("spit-%s-side-%s" % [label, size_label])
		use_camera(game_camera)
	while spit.active:
		await physics_frame
	var entries: Array = arena.combat.hostile.get("outcome_log")
	var last: Dictionary = entries[entries.size() - 1] if not entries.is_empty() else {}
	check(StringName(last.get("outcome", &"")) == &"ground" and int(arena.combat.hostile.call("visible_puffs")) == 1,
		"%s: it lands on the fixed point with ONE pixel puff" % size_label)
	await capture("spit-landing-puff-game-%s" % size_label)
	side.current = true
	await capture("spit-landing-puff-side-%s" % size_label)
	use_camera(game_camera)
	side.queue_free()
	# 2) A shield block of a descending ball.
	hero.global_position -= Vector3(-direction.z, 0.0, direction.x) * 1.8
	arena.combat.clear_transient_actors(null)
	await physics(3)
	var blocker := spawn_bloated(arena, direction * 4.5)
	var thrown: SpitScript = null
	for index in range(steps(1.6)):
		thrown = live_spit(arena)
		if thrown != null:
			break
		await physics_frame
	check(thrown != null and blocker != null, "%s: a second ball is thrown" % size_label)
	if thrown == null:
		return
	align_shield(arena, thrown, 0)
	var block_side := side_camera(arena, blocker.global_position, hero.global_position)
	var generation := thrown.generation
	while thrown.active and thrown.generation == generation:
		await physics_frame
	var view: Node = arena.passives.scrap_view
	var block_entries: Array = arena.combat.hostile.get("outcome_log")
	var blocked: Dictionary = block_entries[block_entries.size() - 1] if not block_entries.is_empty() else {}
	check(StringName(blocked.get("outcome", &"")) == &"blocked" and int(view.call("visible_sparks")) >= 1, "%s: a shield BLOCKS the ball" % size_label)
	var spark_at := Vector3.INF
	for sprite: Sprite3D in view.get("sparks"):
		if sprite.visible:
			spark_at = sprite.global_position
	check(spark_at.distance_to(blocked.get("point", Vector3.ZERO)) < 0.01 and on_screen(spark_at), "%s: the spark sits at the block point" % size_label)
	await capture("spit-block-game-%s" % size_label)
	block_side.current = true
	await capture("spit-block-side-%s" % size_label)
	use_camera(game_camera)
	block_side.queue_free()
	await physics(3)
	check(not bool(view.get("armed_look")), "%s: the spent pool dims the shields" % size_label)


# ------------------------------------------------------------------ combo --

func _combo_scenario() -> void:
	set_window(SIZES[0])
	check(equip_profile(&"gunslinger", true), "Warden + Sentinel + Scrap equipped (Shared Passive Slots III)")
	var arena: Node = await new_arena(0)
	var controller: Node = arena.passives
	check(controller.warden != null and controller.sentinel != null and controller.scrap != null, "all three composed")
	arena.player.upgrades.apply(&"warden_blades")
	arena.player.upgrades.apply(CARD)
	arena.player.upgrades.apply(CARD)
	await physics(8)
	check(int((controller.scrap_view as Node).call("visible_shields")) == 3 and shields_match(arena), "three shields beside blades and revolvers")
	var hero: Node3D = arena.player
	# CHANGED CONTRACT (passive formation): the revolvers float 1.3 m beside
	# the player, the shields ring them at 2.2 m (clearly farther out).
	var apart := true
	for spot: Vector3 in (controller.scrap as RefCounted).call("shield_positions"):
		apart = apart and flat(spot, hero.global_position) - SentinelRules.SIDE_OFFSET > 0.8
	check(apart, "the shield ring (2.2 m) reads apart from the revolvers (1.3 m beside the player)")
	check(controller.owned_visuals().size() <= 3 + 6 + 1 + 26 + 7, "pooled visuals of all three views only")
	await capture("combo-warden-sentinel-scrap")
