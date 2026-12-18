extends SceneTree

# ---------------------------------------------------------------------------
# THUNDER TOTEM VISUAL (docs/PASSIVES.md "Thunder Totem"): REAL rendered
# captures of the equipped Thunder Totem in the shipped arena for all three
# characters, at the base form (rank 0: one totem, a 2-target chain) and at
# max (rank III: two totems, 3-target chains), at 1280x720 and the compact
# 640x480, plus the return after travel, the result and Restart. What is seen
# is what strikes: the upright totem sprites stand on the effect's floor
# points with the drawn rod tip at the chain origin, every drawn arc runs
# exactly between the chain's points, pooled visuals only. With a real
# display the RENDERER is asserted (Forward+ or GL Compatibility) and the
# drawn pixels are compared with the same frame without the totem view (the
# totem and the arcs must change the pixels where they are projected). Run it
# once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/thunder_totem_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/thunder_totem_visual.gd -- --out=<folder>/compat
#
# The geometry checks also run headless (no captures, no pixel checks).
# Summary: "THUNDER TOTEM VISUAL captures=N checks=N failures=0 sections=2/2".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Rules := preload("res://scripts/passives/thunder_totem_rules.gd")
const View := preload("res://scripts/passives/thunder_totem_view.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const TANK := "res://data/enemies/tank.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const RENDERERS := ["forward_plus", "gl_compatibility"]
const SECTION_MINIMUMS := {"ranks": 60, "lifecycle": 10}
const NODE := &"shared.thunder_totem"
const MIN_CHANGED_PIXELS := 6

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
	var renderer := String(RenderingServer.get_current_rendering_method())
	print("RENDERER ", renderer, " display=", DisplayServer.get_name())
	begin_section("ranks")
	if not headless():
		check(RENDERERS.has(renderer), "a real renderer is active (%s)" % renderer)
	for index in range(CHARACTER_IDS.size()):
		await _ranks_scenario(index, SIZES[index % SIZES.size()])
	# The compact window once more at max for the first character.
	await _ranks_scenario(0, SIZES[1])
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
	if not headless():
		check(captures >= 8, "base and max captures were written (%d)" % captures)
	await create_timer(0.3, true, false, true).timeout
	print("THUNDER TOTEM VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func headless() -> bool:
	return DisplayServer.get_name() == "headless"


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


func steps_for(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func capture(file_name: String) -> void:
	if headless():
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("thunder_totem", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if not headless():
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func equip_profile(character_id: StringName) -> bool:
	# Bought the genuine way on the shared page (paid by the shown character)
	# and equipped in slot 1.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for owner_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(owner_id, 20 * 1800)
	var quote: Dictionary = gp.get_purchase_quote(&"shared", character_id, NODE)
	return bool(gp.purchase_shared_node(character_id, NODE, int(quote.target_rank), int(quote.cost)).ok) \
		and bool(gp.equip_passive(character_id, 0, Rules.ID).ok)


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
	await physics(2)
	return arena


func effect_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).get("totem")


func view_of(arena: Node) -> Node3D:
	return (arena.passives as Node).get("totem_view")


func spawn(arena: Node, at: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(TANK), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func open_direction(arena: Node, from: Vector3, distance: float) -> Vector3:
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var end := from + direction * (distance + 0.5) + Vector3.UP * Rules.AIM_HEIGHT
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP * Rules.TIP_HEIGHT, end, 1)).is_empty():
			return direction
	return Vector3.RIGHT


func wait_wave(arena: Node, wanted: int, seconds: float) -> bool:
	var effect := effect_of(arena)
	for index in range(steps_for(seconds)):
		if int(effect.call("live_count")) >= wanted:
			return true
		await physics_frame
	return int(effect.call("live_count")) >= wanted


func wait_chain(arena: Node, length: int, seconds: float) -> bool:
	# Physics frames until a chain of at least `length` struck targets.
	var effect := effect_of(arena)
	var before := (effect.call("chain_log") as Array).size()
	for index in range(steps_for(seconds)):
		await physics_frame
		var chain_log: Array = effect.call("chain_log")
		if chain_log.size() > before and ((chain_log[chain_log.size() - 1] as Dictionary).targets as Array).size() >= length:
			return true
	return false


func totems_match(arena: Node) -> bool:
	# Every live totem has a visible upright sprite whose bottom edge stands on
	# its floor point and whose drawn rod tip is the chain origin.
	var effect := effect_of(arena)
	var view := view_of(arena)
	var height := float(Rules.TOTEM_TEXELS_HIGH) * Rules.TOTEM_PIXEL
	var records: Array = effect.call("totem_records")
	var shown := 0
	for sprite: Sprite3D in view.totems:
		if sprite.visible:
			shown += 1
	var ok := shown == records.size() and not records.is_empty()
	for record: Dictionary in records:
		var sprite: Sprite3D = view.totems[int(record.slot)]
		var floor_point: Vector3 = record.position
		var drawn_tip := sprite.global_position.y + height * 0.5 - (float(Rules.TIP_TEXEL_ROW) + 0.5) * Rules.TOTEM_PIXEL
		ok = ok and sprite.visible and sprite.billboard == BaseMaterial3D.BILLBOARD_FIXED_Y \
			and sprite.global_position.is_equal_approx(floor_point + Vector3.UP * height * 0.5) \
			and is_equal_approx(drawn_tip, (record.tip as Vector3).y) and (view.rings[int(record.slot)] as Sprite3D).visible
	return ok


func arcs_match(arena: Node) -> bool:
	# The drawn links are exactly the latest chains' segments.
	var effect := effect_of(arena)
	var view := view_of(arena)
	var segments := []
	for entry: Dictionary in effect.call("chain_log"):
		var points: Array = entry.points
		for index in range(points.size() - 1):
			segments.append([points[index], points[index + 1]])
	var links: Array = view.call("active_links")
	var ok := not links.is_empty()
	for link: Dictionary in links:
		var found := false
		for segment: Array in segments:
			found = found or ((segment[0] as Vector3).is_equal_approx(link.from) and (segment[1] as Vector3).is_equal_approx(link.to))
		var line: PackedVector3Array = view.call("link_polyline", int(link.index))
		ok = ok and found and line[0].is_equal_approx(link.from) and line[line.size() - 1].is_equal_approx(link.to)
	return ok


func changed_pixels_near(arena: Node, points: Array[Vector3], radius: int) -> Array[int]:
	# REAL renderer check: the frame with and without the totem view (game
	# paused in between), counted per projected point. Headless: [].
	var counts: Array[int] = []
	if headless():
		return counts
	var camera: Camera3D = root.get_camera_3d()
	var view := view_of(arena)
	paused = true
	await RenderingServer.frame_post_draw
	var shown := root.get_texture().get_image()
	view.visible = false
	await process_frame
	await RenderingServer.frame_post_draw
	var hidden := root.get_texture().get_image()
	view.visible = true
	await process_frame
	paused = false
	var scale_x := float(shown.get_width()) / maxf(1.0, float(root.get_visible_rect().size.x))
	var scale_y := float(shown.get_height()) / maxf(1.0, float(root.get_visible_rect().size.y))
	for point in points:
		var pixel := camera.unproject_position(point) if camera != null else Vector2.ZERO
		var cx := int(pixel.x * scale_x)
		var cy := int(pixel.y * scale_y)
		var count := 0
		for y in range(maxi(cy - radius, 0), mini(cy + radius + 1, shown.get_height())):
			for x in range(maxi(cx - radius, 0), mini(cx + radius + 1, shown.get_width())):
				var a := shown.get_pixel(x, y)
				var b := hidden.get_pixel(x, y)
				if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.12:
					count += 1
		counts.append(count)
	return counts


# ------------------------------------------------------------------ ranks --

func _ranks_scenario(character_index: int, dimensions: Vector2i) -> void:
	var character_id := CHARACTER_IDS[character_index]
	var tag := "%s-%dx%d" % [character_id, dimensions.x, dimensions.y]
	set_window(dimensions)
	check(equip_profile(character_id), "%s: Thunder Totem bought on the shared page and equipped" % tag)
	var arena: Node = await new_arena(character_index)
	if arena == null or effect_of(arena) == null:
		check(false, "%s: the arena composed the totem" % tag)
		return
	check(await wait_wave(arena, 1, 0.5), "%s: the base form plants its first totem at once" % tag)
	var spot: Vector3 = (effect_of(arena).call("totem_positions") as Array)[0]
	var direction := open_direction(arena, spot, 5.5)
	var side := Vector3(-direction.z, 0.0, direction.x)
	for offset: Vector3 in [direction * 1.8, direction * 3.4 + side * 0.5, direction * 5.0]:
		spawn(arena, spot + offset)
	await physics(2)
	# BASE: one totem, a two-target chain.
	check(await wait_chain(arena, 2, 1.5), "%s base: a 2-target chain struck" % tag)
	await physics(1)
	check(totems_match(arena), "%s base: the totem stands on its floor point, rod tip = chain origin" % tag)
	check(arcs_match(arena), "%s base: every arc runs exactly between chain points" % tag)
	check(int(effect_of(arena).call("live_count")) == 1, "%s base: exactly one totem" % tag)
	check((arena.passives as Node).owned_visuals().size() <= int(view_of(arena).call("pool_size")), "%s base: pooled visuals" % tag)
	var base_link: Dictionary = (view_of(arena).call("active_links") as Array)[0]
	var base_points: Array[Vector3] = [spot + Vector3.UP * (Rules.TIP_HEIGHT - 0.4), ((base_link.from as Vector3) + (base_link.to as Vector3)) * 0.5]
	var base_counts: Array[int] = await changed_pixels_near(arena, base_points, 6)
	if not headless():
		check(base_counts.size() == 2 and base_counts[0] >= MIN_CHANGED_PIXELS and base_counts[1] >= MIN_CHANGED_PIXELS,
			"%s base: the renderer draws the totem and its arc where they are (%s)" % [tag, str(base_counts)])
	await capture("totem-%s-base" % tag)
	# MAX: rank III (cumulative), two totems with 3-target chains.
	for rank in range(Rules.MAX_RANK):
		check(bool(arena.player.upgrades.apply(Rules.CARD_ID)), "%s: rank %d chosen" % [tag, rank + 1])
	check(int((arena.passives as Node).call("passive_rank", Rules.ID)) == Rules.MAX_RANK, "%s: max rank" % tag)
	check(await wait_wave(arena, 2, 8.5), "%s max: a wave of two totems" % tag)
	var pair: Array = effect_of(arena).call("totem_positions")
	check(pair.size() == 2 and (pair[0] as Vector3).distance_to(pair[1]) >= Rules.MIN_SPACING, "%s max: distinct spots" % tag)
	await physics(2)
	var near_spot: Vector3 = pair[0]
	var max_dir := open_direction(arena, near_spot, 5.5)
	var max_side := Vector3(-max_dir.z, 0.0, max_dir.x)
	for offset: Vector3 in [max_dir * 1.6, max_dir * 3.2 - max_side * 0.4, max_dir * 4.8]:
		spawn(arena, near_spot + offset)
	await physics(2)
	check(await wait_chain(arena, 3, 1.5), "%s max: a 3-target chain struck" % tag)
	await physics(1)
	check(totems_match(arena), "%s max: both totems stand on their floor points" % tag)
	check(arcs_match(arena), "%s max: every arc runs exactly between chain points" % tag)
	check(int(effect_of(arena).max_live) <= Rules.MAX_TOTEMS and int(effect_of(arena).max_chain_length) == 3,
		"%s max: at most two totems, chains of three" % tag)
	var bolt_pieces := 0
	for node: Node3D in view_of(arena).call("visible_nodes"):
		if String(node.name).begins_with("Arc"):
			bolt_pieces += 1
	check(bolt_pieces >= 3 * View.LINK_PIECES and bolt_pieces <= View.MAX_LINKS * View.LINK_PIECES,
		"%s max: branching bolts drawn from the fixed pool (%d pieces)" % [tag, bolt_pieces])
	var max_link: Dictionary = (view_of(arena).call("active_links") as Array)[0]
	var max_points: Array[Vector3] = [(pair[1] as Vector3) + Vector3.UP * (Rules.TIP_HEIGHT - 0.4),
		((max_link.from as Vector3) + (max_link.to as Vector3)) * 0.5]
	var max_counts: Array[int] = await changed_pixels_near(arena, max_points, 6)
	if not headless():
		check(max_counts.size() == 2 and max_counts[0] >= MIN_CHANGED_PIXELS and max_counts[1] >= MIN_CHANGED_PIXELS,
			"%s max: the renderer draws the second totem and an arc (%s)" % [tag, str(max_counts)])
	await capture("totem-%s-max" % tag)


# -------------------------------------------------------------- lifecycle --

func _lifecycle_scenario() -> void:
	set_window(SIZES[1])
	check(equip_profile(&"gunslinger"), "Gunslinger equipped")
	var arena: Node = await new_arena(0)
	check(await wait_wave(arena, 1, 0.5), "a totem stands")
	var spot: Vector3 = (effect_of(arena).call("totem_positions") as Array)[0]
	var struck := spawn(arena, spot + open_direction(arena, spot, 3.0) * 2.0)
	check(await wait_chain(arena, 1, 1.5), "it strikes")
	# Same frame timing as the ranks scenario: one physics step after the chain.
	await physics(1)
	check(totems_match(arena) and arcs_match(arena), "before travel: the totem stands on its point and the arcs run between chain points")
	var struck_links: Array = view_of(arena).call("active_links")
	var struck_ends := not struck_links.is_empty() and is_instance_valid(struck)
	for link: Dictionary in struck_links:
		struck_ends = struck_ends and (link.to as Vector3).distance_to(struck.global_position + Vector3.UP * Rules.AIM_HEIGHT) < 0.6
	check(struck_ends, "before travel: every drawn arc ends on the struck enemy (%d links)" % struck_links.size())
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			if not (arena.passives as Node).owned_visuals().is_empty():
				shown_during += 1
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0, "nothing shows during AREA_TRAVEL (%d frames)" % travel_frames)
	check(int(effect_of(arena).call("live_count")) == 0, "travel removed the totem; the next wave brings a new one")
	var lingering: Array = view_of(arena).call("active_links")
	check(lingering.is_empty(), "after travel no arc lingers (%d active links)" % lingering.size())
	await capture("after-travel-gunslinger")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	var fresh_wave: bool = await wait_wave(fresh, 1, 0.5)
	check(fresh != arena and fresh_wave and totems_match(fresh)
		and int((fresh.passives as Node).call("passive_rank", Rules.ID)) == 0, "Restart: one fresh base-form totem")
	await capture("after-restart-gunslinger")
	# A live target and a live arc right before RESULT make the closing checks
	# meaningful: RESULT must drop the arc and stop striking a target in range.
	var fresh_spot: Vector3 = (effect_of(fresh).call("totem_positions") as Array)[0]
	spawn(fresh, fresh_spot + open_direction(fresh, fresh_spot, 3.0) * 2.0)
	check(await wait_chain(fresh, 1, 1.5), "after Restart the fresh totem strikes a target in range")
	fresh.finish_run(false, &"hit")
	var hits_at_result := int(effect_of(fresh).hits_confirmed)
	await frames(6)
	await physics(steps_for(1.0))
	check(bool(effect_of(fresh).closed) and (fresh.passives as Node).owned_visuals().is_empty(), "RESULT hides every totem and arc")
	var result_view := view_of(fresh)
	var result_links: Array = result_view.call("active_links") if is_instance_valid(result_view) else []
	check(bool(effect_of(fresh).closed) and result_links.is_empty() and int(effect_of(fresh).hits_confirmed) == hits_at_result,
		"RESULT: effect closed, no active links, no further hits (%d links, %d -> %d hits)"
		% [result_links.size(), hits_at_result, int(effect_of(fresh).hits_confirmed)])
	await capture("result-gunslinger")
