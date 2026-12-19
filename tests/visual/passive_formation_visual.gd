extends SceneTree

# ---------------------------------------------------------------------------
# PASSIVE FORMATION VISUAL (docs/ARCHITECTURE.md "Passive formation"): REAL
# rendered captures of ALL THREE passives equipped together (Shared Passive
# Slots III) in the shipped arena, with live targets: Sentinel Revolvers
# floating left / right at shoulder height and aiming on their own, the
# compact Scrap Guardians inner ring, the wider Warden Blades outer ring with
# its short stepped trail. Base form and max ranks (3 + 3 + 2 elements), the
# three characters (sprite hero and capsule heroes), two window sizes, four
# moments each (different orbit phases, aims, hover, recoil). At every moment
# the opaque texels of the hero body and every formation sprite, projected
# with the LIVE camera, keep at least PassiveFormation.MIN_GAP_PIXELS of
# empty screen pairwise (reference resolution), and what is drawn is what
# acts (revolvers at the fire pivots, shields at the block centres, blades at
# the cut sweeps). At real shots the barrel tip IS the shot origin on screen
# (reference and window pixels). Travel hides everything, Restart rebuilds a
# fresh base formation. The geometry checks also run headless (captures=0).
# Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/passive_formation_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/passive_formation_visual.gd -- --out=<folder>/compat
#
# Summary: "PASSIVE FORMATION VISUAL captures=N checks=N failures=0 sections=4/4".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Screen := preload("res://tests/support/formation_screen.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
# Profile classes are LOADED AT RUNTIME (after the autoloads exist).
const MEMORY_STORE_PATH := "res://scripts/progression/profiles/memory_profile_store.gd"
const PROFILE_OWNER_PATH := "res://scripts/progression/profiles/profile_owner.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const TANK := "res://data/enemies/tank.tres"
const WALKER := "res://data/enemies/walker.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
# (character index, window size): the sprite hero at both sizes, both capsule heroes.
const RUNS := [[0, Vector2i(1280, 720)], [0, Vector2i(640, 480)], [1, Vector2i(1280, 720)], [2, Vector2i(640, 480)]]
# Physics frames between the four moments of one run (different phases / aims).
const MOMENTS: Array[int] = [15, 32, 42, 47]
# base: 4 runs x (equip, composed, 4 moments x 3, shots) = 60; max adds the
# rank check (64); muzzle: equip + >= 6 shots x 3 + count + blade sparks = 21.
const SECTION_MINIMUMS := {"base": 60, "max": 64, "muzzle": 21, "lifecycle": 6}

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
	begin_section("base")
	for run: Array in RUNS:
		await _formation_scenario(int(run[0]), run[1], false)
	end_section()
	begin_section("max")
	for run: Array in RUNS:
		await _formation_scenario(int(run[0]), run[1], true)
	end_section()
	begin_section("muzzle")
	await _muzzle_scenario()
	end_section()
	begin_section("lifecycle")
	await _lifecycle_scenario()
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
	print("PASSIVE FORMATION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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


func capture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("passive_formation", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func equip_all(character_id: StringName) -> bool:
	# Warden Blades, Sentinel Revolvers and Scrap Guardians bought and
	# equipped in the three slots of Shared Passive Slots III.
	gp.end_debug_lease()
	var owner: Variant = (load(PROFILE_OWNER_PATH) as GDScript).call("local_owner")
	gp.begin_debug_lease({"store": (load(MEMORY_STORE_PATH) as GDScript).new(owner)})
	for owner_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(owner_id, 60 * 1800)
	return bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.passive.scrap_guardians").ok) \
		and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
		and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers").ok) \
		and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
		and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
		and bool(gp.equip_passive(character_id, 0, WardenRules.ID).ok) \
		and bool(gp.equip_passive(character_id, 1, SentinelRules.ID).ok) \
		and bool(gp.equip_passive(character_id, 2, ScrapRules.ID).ok)


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "upgrade_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 8181)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	# The hero holds fire: only the passives act (no hero weapon effects).
	arena.player.set("combat_enabled", false)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, (arena.player as Node3D).global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func clear_direction(arena: Node, distance: float, skip: Array[Vector3] = []) -> Vector3:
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
			clear = clear and space.intersect_ray(PhysicsRayQueryParameters3D.create(start, origin + direction * (distance + 1.0), 1)).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func add_targets(arena: Node) -> void:
	# Tanks beyond the blade ring (the revolvers shoot them, from both sides)
	# and one sturdy Walker on the blade ring (cuts, sparks).
	var used: Array[Vector3] = []
	for distance: float in [5.0, 4.8, 5.4]:
		var direction := clear_direction(arena, distance + 0.5, used)
		used.append(direction)
		spawn(arena, TANK, direction * distance, 1000.0)
	var ring := clear_direction(arena, WardenRules.RANK_ONE_RADIUS + 1.0, used)
	spawn(arena, WALKER, ring * WardenRules.BASE_RADIUS, 1000.0)


func view_basis() -> Basis:
	var camera := root.get_camera_3d()
	return camera.global_basis.orthonormalized() if camera != null else Formation.default_view_basis()


func hero_footprint(hero: Node3D, origin: Vector3, basis: Basis) -> Dictionary:
	# The hero BODY as drawn: its body sprite (every frame: any pose) or its
	# capsule body mesh. The held weapon model is not part of the formation
	# contract (docs/ARCHITECTURE.md "Passive formation").
	var cells := {}
	var weapon := hero.get_node_or_null("WeaponPivot")
	for node: Node in hero.find_children("AnimatedSprite3D", "AnimatedSprite3D", true, false):
		var sprite := node as AnimatedSprite3D
		if sprite.is_visible_in_tree() and (weapon == null or not weapon.is_ancestor_of(sprite)):
			Screen.animated_cells(sprite, sprite.global_position, origin, basis, true, cells)
	for node: Node in hero.find_children("*", "Sprite3D", true, false):
		var canvas := node as Sprite3D
		if canvas.texture is ViewportTexture and canvas.is_visible_in_tree() and not weapon.is_ancestor_of(canvas):
			Screen.invalidate_image(canvas.texture)
			cells.merge(Screen.sprite_cells(canvas, origin, basis))
	if cells.is_empty():
		for node: Node in hero.find_children("*", "MeshInstance3D", true, false):
			var mesh := node as MeshInstance3D
			if mesh.is_visible_in_tree() and mesh.mesh is CapsuleMesh and (weapon == null or not weapon.is_ancestor_of(mesh)):
				Screen.box_cells(mesh.get_aabb(), mesh.global_transform, origin, basis, cells)
	return cells


func formation_elements(arena: Node) -> Array[Dictionary]:
	var controller: Node = arena.passives
	var hero: Node3D = arena.player
	var origin := hero.global_position
	var basis := view_basis()
	var elements: Array[Dictionary] = [Screen.element("hero", hero_footprint(hero, origin, basis))]
	for group: Array in [[controller.sentinel_view, "revolvers", "revolver"], [controller.scrap_view, "shields", "shield"],
			[controller.warden_view, "blades", "blade"]]:
		var view: Node = group[0]
		var sprites: Array = view.get(String(group[1]))
		for index in range(sprites.size()):
			var sprite: Sprite3D = sprites[index]
			if sprite.visible:
				elements.append(Screen.element("%s%d" % [group[2], index], Screen.sprite_cells(sprite, origin, basis)))
	return elements


func drawn_is_acting(arena: Node) -> bool:
	# Revolvers at the fire pivots (less the recoil), shields at the block
	# centres, blades at the cut sweep ends.
	var controller: Node = arena.passives
	var pivots: Array = (controller.sentinel as RefCounted).call("revolver_positions")
	var revolvers: Array = controller.sentinel_view.get("revolvers")
	var same := pivots.size() == 2
	for index in range(mini(pivots.size(), revolvers.size())):
		same = same and (revolvers[index] as Sprite3D).global_position.distance_to(pivots[index]) <= SentinelRules.RECOIL_DISTANCE + 0.0001
	var spots: Array = (controller.scrap as RefCounted).call("shield_positions")
	var shields: Array = controller.scrap_view.get("shields")
	for index in range(spots.size()):
		same = same and (shields[index] as Sprite3D).visible and (shields[index] as Sprite3D).global_position.is_equal_approx(spots[index])
	var blades: Array = (controller.warden as RefCounted).call("blade_positions")
	var drawn: Array = controller.warden_view.get("blades")
	for index in range(blades.size()):
		same = same and (drawn[index] as Sprite3D).visible and (drawn[index] as Sprite3D).global_position.is_equal_approx(blades[index])
	return same and not spots.is_empty() and not blades.is_empty()


# -------------------------------------------------------------- formation --

func _formation_scenario(character_index: int, dimensions: Vector2i, maxed: bool) -> void:
	var character_id := CHARACTER_IDS[character_index]
	var who := "%s %s %dx%d" % [character_id, "max" if maxed else "base", dimensions.x, dimensions.y]
	set_window(dimensions)
	check(equip_all(character_id), "%s: all three passives bought and equipped" % who)
	var arena: Node = await new_arena(character_index)
	if arena == null or arena.get("passives") == null or arena.passives.sentinel == null or arena.passives.scrap == null \
			or arena.passives.warden == null:
		check(false, "%s: the arena composed with all three passives" % who)
		return
	check(true, "%s: the arena composed with all three passives" % who)
	if maxed:
		var applied := true
		for card: StringName in [WardenRules.CARD_ID, ScrapRules.CARD_ID, SentinelRules.CARD_ID]:
			for rank in range(3):
				applied = applied and bool(arena.player.upgrades.apply(card))
		check(applied and int(arena.passives.passive_rank(WardenRules.ID)) == 3 and int(arena.passives.passive_rank(ScrapRules.ID)) == 3
			and int(arena.passives.passive_rank(SentinelRules.ID)) == 3, "%s: every passive at rank III" % who)
	add_targets(arena)
	var expected := 2 + (3 if maxed else 2) + (3 if maxed else 2)
	for moment in range(MOMENTS.size()):
		await physics(MOMENTS[moment])
		var elements := formation_elements(arena)
		var clash := Screen.first_clash(elements, int(Formation.MIN_GAP_PIXELS))
		check(elements.size() == 1 + expected and not bool((elements[0] as Dictionary).empty),
			"%s moment %d: hero body + %d formation sprites drawn (%d)" % [who, moment, expected, elements.size() - 1])
		check(clash.is_empty(), "%s moment %d: every pair keeps >= %d px of screen apart%s"
			% [who, moment, int(Formation.MIN_GAP_PIXELS), "" if clash.is_empty() else " (" + clash + ")"])
		check(drawn_is_acting(arena), "%s moment %d: what is drawn is what fires / blocks / cuts" % [who, moment])
		await capture("formation-%s-%s-%dx%d-m%d" % [character_id, "max" if maxed else "base", dimensions.x, dimensions.y, moment])
	check(int((arena.passives.sentinel as RefCounted).get("shots_fired")) >= 1, "%s: the revolvers were targeting and shooting" % who)


# ----------------------------------------------------------------- muzzle --

func _muzzle_scenario() -> void:
	set_window(Vector2i(1280, 720))
	check(equip_all(&"gunslinger"), "muzzle: all three equipped")
	var arena: Node = await new_arena(0)
	for card: StringName in [WardenRules.CARD_ID, ScrapRules.CARD_ID, SentinelRules.CARD_ID]:
		for rank in range(3):
			arena.player.upgrades.apply(card)
	add_targets(arena)
	var effect: RefCounted = arena.passives.sentinel
	var view: Node = arena.passives.sentinel_view
	var camera := root.get_camera_3d()
	var basis := view_basis()
	var shots_checked := 0
	for attempt in range(8):
		var before := int(effect.get("shots_fired"))
		var fired := false
		for index in range(90):
			await physics_frame
			if int(effect.get("shots_fired")) > before:
				fired = true
				break
		if not fired:
			continue
		# The physics step that fired is complete and no later step ran.
		var log_entries: Array = effect.call("fire_log")
		var last: Dictionary = log_entries.back()
		var revolver := int(last.revolver)
		var tip: Vector3 = view.call("barrel_tip", revolver)
		var muzzle: Vector3 = last.muzzle
		var window_miss := camera.unproject_position(tip).distance_to(camera.unproject_position(muzzle)) if camera != null else INF
		check(Screen.screen_distance(tip, muzzle, basis) <= 0.5 and window_miss <= 1.0,
			"shot %d (revolver %d): the drawn barrel tip IS the shot origin (%.2f window px)" % [attempt, revolver, window_miss])
		var started := false
		for record: Dictionary in effect.call("projectile_records"):
			started = started or ((record.position as Vector3).is_equal_approx(muzzle) and float(record.travelled) == 0.0)
		check(started, "shot %d: the live tracer starts at that tip" % attempt)
		var axis := Formation.screen_offset((view.get("revolvers") as Array)[revolver].global_basis.x, basis).normalized()
		check(axis.dot(Formation.screen_offset(last.direction, basis).normalized()) > 0.9999,
			"shot %d: the revolver points along its actual shot on screen" % attempt)
		shots_checked += 1
		if attempt == 2:
			await capture("muzzle-gunslinger-max")
	check(shots_checked >= 6, "muzzle: at least six real shots checked (%d)" % shots_checked)
	var warden: RefCounted = arena.passives.warden
	await physics(120)
	var cuts: Array = warden.call("cut_log")
	var on_blade := not cuts.is_empty()
	for cut: Dictionary in cuts:
		on_blade = on_blade and absf(Vector2((cut.spot as Vector3).x - (arena.player as Node3D).global_position.x,
			(cut.spot as Vector3).z - (arena.player as Node3D).global_position.z).length() - WardenRules.RANK_ONE_RADIUS) < 0.05
	check(on_blade, "the Warden's cut sparks sit on the drawn 3.4 m blade ring (%d cuts)" % cuts.size())


# -------------------------------------------------------------- lifecycle --

func _lifecycle_scenario() -> void:
	set_window(Vector2i(640, 480))
	check(equip_all(&"scattergunner"), "lifecycle: all three equipped")
	var arena: Node = await new_arena(2)
	await physics(20)
	check((arena.passives as Node).owned_visuals().size() >= 6, "the formation shows before travel")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	var returned := false
	for index in range(240):
		if not arena.flow.is_playing():
			travel_frames += 1
			if not (arena.passives as Node).owned_visuals().is_empty():
				shown_during += 1
		elif travel_frames > 0:
			returned = true
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0, "nothing of the formation shows during travel (%d frames)" % travel_frames)
	await physics(20)
	var clash := Screen.first_clash(formation_elements(arena), int(Formation.MIN_GAP_PIXELS))
	check(returned and clash.is_empty() and drawn_is_acting(arena), "the same clear formation returns in the new area %s" % clash)
	await capture("after-travel-scattergunner")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	await physics(20)
	check(fresh != arena and int((fresh.passives as Node).passive_rank(WardenRules.ID)) == 0 and drawn_is_acting(fresh)
		and Screen.first_clash(formation_elements(fresh), int(Formation.MIN_GAP_PIXELS)).is_empty(),
		"Restart: one fresh, clear base formation")
	await capture("after-restart-scattergunner")
