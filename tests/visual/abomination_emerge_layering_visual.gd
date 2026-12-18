extends "res://tests/visual/abomination_pixel_visual.gd"

# ---------------------------------------------------------------------------
# ABOMINATION EMERGE LAYERING visual fixture: the RISE chips of a REAL Dune
# Abomination (real arena, BossDirector spawn, real director relocation) at
# NATURAL ground depth against the REAL Gunslinger (character 0, its
# AnimatedSprite3D billboard) staged, with the tree PAUSED, on / in front of /
# behind / beside the emergence point. Reuses new_arena(), set_window(),
# capture(), step(), until_state(), ui_rects(), _ray_hits_box() and
# upright_proof() of abomination_pixel_visual.gd; only _run_suite is replaced.
#
# Per window size (1280x720, 640x480) and per emergence (initial arrival, one
# repeated RISE after a real BURROW -> director emerge_at), six cases:
#   on         the player's feet ON the emergence point
#   front      0.6 m toward the camera (ground-projected camera back)
#   behind     1.2 m away from the camera
#   side       2.6 m along camera right (no overlap: chips must be visible)
#   rim        1.45 m along camera right: the player stands ON the visible
#              right rim of the ground burst (genuine player/chip overlap)
#   rim-front  1.45 m camera right + 0.3 m toward the camera
# Each case asserts:
#   TRANSFORM  the submitted RISE instance, decoded to its atlas cell, has its
#              pivot texel ON the boss root's ground anchor (lateral < 1 mm) at
#              camera-back depth FRONT_MARGIN; the Gunslinger billboard's depth
#              is recorded and the honest order (player in front of the chips
#              or not) is derived from the ACTUAL geometry. on / front / rim /
#              rim-front must be player-in-front.
#   PIXELS     A = still, B = RISE view hidden, C = RISE view + Gunslinger
#              sprite hidden, A2 = A re-grabbed (unstable pixels skipped). For
#              every opaque RISE texel (not under HUD, not inside a box of the
#              boss's own body): overlap = B != C (the Gunslinger paints it),
#              shown = A != B (the chips change it). Player in front: shown
#              <= 15 % of overlap texels; chips in front: >= 60 %. rim /
#              rim-front need >= 6 overlap texels (the causal player-over-
#              debris proof); every case needs >= 6 free (non-overlap) texels
#              of which >= 60 % are shown (the chips really draw).
#   VISIBLE    MASK-INDEPENDENT (the conservative body-box mask cannot erase
#              it): every stable, non-HUD RISE texel whose centre lies
#              >= RIM_LATERAL (1.2 m, beyond the 1.1 m capsule) beside the
#              pivot and that the Gunslinger does not paint is a rim texel; >= 6
#              rim texels, >= 60 % of them shown in the ACTUAL A/B read-backs,
#              and >= 6 RISE texels shown in total. The old 19-texel (1.045 m)
#              burst has no rim texel at all and was 0/51 visible: it fails.
#   OPACITY    (opaque player) after the capture the REAL Gunslinger sprite's
#              modulate.a is exactly 1 (see PLAYER PRESENTATION below).
#   side / behind also run the inherited upright_proof (kind RISE).
# PLAYER PRESENTATION (opaque occlusion silhouette): the fresh-arena player is in its real long
# spawn immunity, whose blink (IMMUNITY_TRANSPARENCY 0.55) is frozen while the
# tree is paused; a translucent sprite is valid production behaviour but is no
# opaque silhouette for an occlusion proof. Each case therefore saves the
# sprite's prior modulate, sets Color.WHITE (presentation only: HP, infection,
# immunity timers, collision, state and timing are untouched), refreshes the
# real HUD (the manual director spawn otherwise leaves a stale boss-warning
# HUD), captures, asserts modulate.a == 1 on the real sprite, runs the same
# A/B pixel proofs at the same thresholds and restores the prior modulate.
# LEGACY SPRITE FIXTURE (explicit, test process only): the shipped Gunslinger
# defaults to the coloured capsule with a separate animated weapon
# (uses_scene_sprite off). This proof needs the legacy AnimatedSprite3D
# billboard, so after the renderer guard the catalog's in-memory Gunslinger
# definition (the one Player._ready reads) opts in BEFORE any arena is built
# and is restored at teardown; nothing is saved. Each staging check also
# asserts that the shipped value was off and that the player uses the opted-in
# definition.
# FIXTURE MIGRATION (wide emerge burst): the burst is now 63 texels wide; the player ON /
# 0.6 m in FRONT of the root only covers the central part, which the rising
# body honestly hides, so on / front keep their TRANSFORM order check and the
# <= 15 % rule whenever >= 6 unmasked overlap texels exist, but their former
# ">= 6 overlap" demand moved to the explicit rim / rim-front placements. The
# body-masked overlap is reported (body_overlap) and never counts as proof.
#
#   REAL RENDERER REQUIRED: a headless / dummy-renderer run prints
#   "UNSUPPORTED" and exits 1 at once (no checks are faked).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/abomination_emerge_layering_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (native renderer = project setting, Forward+; Compatibility: add
#   --rendering-method gl_compatibility and another --out)
# Prints "LAYER" result lines and
# "ABOMINATION EMERGE LAYERING VISUAL captures=N checks=N failures=M sections=K/K".
# Expected in a passing rendered run: 24 PNG + manifest.json, checks=160
# (initial 80 + repeated 78 + 2 teardown).
# ---------------------------------------------------------------------------

const FRONT_OFFSET := 0.6
const BEHIND_OFFSET := 1.2
const SIDE_OFFSET := 2.6
const RIM_OFFSET := 1.45
const RIM_FRONT_OFFSET := 0.3
const RIM_LATERAL := 1.2
const ORDER_TIE := 0.03
const MIN_TEXELS := 6
const HIDDEN_MAX := 0.15
const SHOWN_MIN := 0.6
const CASES := ["on", "front", "behind", "side", "rim", "rim-front"]
const FRONT_CASES := ["on", "front", "rim", "rim-front"]
const OVERLAP_CASES := ["rim", "rim-front"]
const LegacySpriteCatalog := preload("res://scripts/characters/character_catalog.gd")

var layer_results: Array = []
# LEGACY SPRITE FIXTURE (see the header).
var legacy_sprite_definition: CharacterDefinition = null
var legacy_sprite_prior := true


func _run_suite() -> void:
	if not rendering() or RenderingServer.get_current_rendering_method() == "dummy":
		# REAL RENDERER REQUIRED: fail at once, before any lease or scene.
		print("info: renderer method=%s display=%s" % [RenderingServer.get_current_rendering_method(), DisplayServer.get_name()])
		print("ABOMINATION EMERGE LAYERING VISUAL UNSUPPORTED MODE headless (real renderer required)")
		print("FAIL: UNSUPPORTED headless / dummy-renderer run (no stills, no read-backs); rerun with a real renderer")
		print("ABOMINATION EMERGE LAYERING VISUAL captures=0 checks=0 failures=1 sections=0/2")
		quit(1)
		return
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	# Rendered-run minimums counted from the source, per size: initial
	# 1 window + 1 staging + 6 cases x (TRANSFORM + PIXELS + VISIBLE + OPACITY
	# + 2 capture checks) + 2 upright = 40; repeated 1 + 36 + 2 = 39.
	section_minimums = {"initial": 80, "repeated": 78}
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	out_folder = _out_folder()
	print("info: renderer method=%s adapter=%s display=%s out=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), out_folder])
	if not rendering():
		print("ABOMINATION EMERGE LAYERING VISUAL UNSUPPORTED MODE headless (real renderer required)")
	# LEGACY SPRITE FIXTURE: explicit opt-in before any arena (Player._ready).
	legacy_sprite_definition = LegacySpriteCatalog.get_definition(0) as CharacterDefinition
	legacy_sprite_prior = legacy_sprite_definition.uses_scene_sprite if legacy_sprite_definition != null else true
	if legacy_sprite_definition != null:
		legacy_sprite_definition.uses_scene_sprite = true
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		await _emerge_size(size_value, "%dx%d" % [size_value.x, size_value.y])
	print("info: clock audit %s" % str(clock_audit))
	for line: String in layer_results:
		print(line)
	_write_layer_manifest()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	if legacy_sprite_definition != null:
		legacy_sprite_definition.uses_scene_sprite = legacy_sprite_prior
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	for drain_step in range(5):
		OS.delay_msec(60)
		await process_frame
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(not out_folder.is_empty(), "--out named an absolute folder outside the project")
	if not rendering():
		failures += 1
		print("FAIL: UNSUPPORTED headless run (no stills, no read-backs); rerun with a real renderer")
	var complete := 0
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("ABOMINATION EMERGE LAYERING VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _write_layer_manifest() -> void:
	var path := out_file("manifest.json")
	if path.is_empty():
		return
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/abomination_emerge_layering_visual.gd",
		"notes": ["Legacy sprite fixture: the shipped Gunslinger defaults to the capsule; this run opts the in-memory definition into the legacy AnimatedSprite3D (uses_scene_sprite) before any arena and restores it at teardown (test process only, nothing saved).",
			"Player presentation: per case the immune Gunslinger's sprite modulate is saved, set to opaque WHITE (immunity itself untouched), the real HUD refreshed, modulate.a == 1 asserted after the capture, and the prior modulate restored.",
			"Tree paused for every still; the immune Gunslinger is placed on / in front of / behind / beside / on the right rim (1.45 m) / rim + 0.3 m front of the real emergence point (the camera follows it); spawning off; screen gate forced on.",
			"RISE burst (63 texels) at natural ground depth (FRONT_MARGIN); the rising body honestly hides the central part, the rim debris 1.21-1.65 m beside the root must be visible (VISIBLE is mask-independent).",
			"rim / rim-front are the causal player-over-debris overlap proofs; on / front keep TRANSFORM order and report body-masked overlap only."],
		"results": layer_results, "captures": manifest}, "\t"))
	handle.close()


# ------------------------------------------------------------------ cases --

func _emerge_size(size_value: Vector2i, tag: String) -> void:
	begin("initial")
	var settled := await set_window(size_value)
	check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
	var arena: Node = await new_arena(9404)
	var boss := await spawn_emerging(arena)
	var hero: Node3D = arena.player
	var low := body_y(boss)
	check(boss != null and fx_of(boss) != null and state_of(boss) == S_EMERGE and fx_of(boss).live_count(Fx.Effect.RISE) == 1
		and low < -0.05 and int(hero.get("character_id")) == 0 and hero.get("body_sprite") != null
		and legacy_sprite_definition != null and hero.get("character") == legacy_sprite_definition and not legacy_sprite_prior,
		"%s initial: the real arrival EMERGE (body_root %.2f below ground) with one RISE record; the player is the Gunslinger sprite (explicit legacy opt-in over the shipped capsule default)" % [tag, low])
	if boss == null or fx_of(boss) == null:
		return
	await _cases(arena, boss, "initial", size_value, tag)
	begin("repeated")
	var before := boss.global_position
	hero.global_position = boss.global_position + Vector3(-34.0, 0.0, -34.0)
	var burrowed := await until_state(boss, S_BURROW, 400)
	var emerged := false
	if burrowed:
		emerged = await until_state(boss, S_EMERGE, 900)
	var moved := Vector2(boss.global_position.x - before.x, boss.global_position.z - before.z).length()
	check(emerged and fx_of(boss).live_count(Fx.Effect.RISE) == 1 and int(boss.get("emergences")) == 2 and moved > 5.0
		and body_y(boss) < -0.05, "%s repeated: a real BURROW and the director's emerge_at re-emerged the boss %.2f m away with one RISE" % [tag, moved])
	if not emerged:
		return
	await _cases(arena, boss, "repeated", size_value, tag)


func spawn_emerging(arena: Node) -> Node3D:
	# stage_boss() without walking out of EMERGE: the real director spawns the
	# stage-1 boss (paused), its arrival RISE record is age 0.
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = 0
	schedule.first_boss_defeated = false
	schedule.next_event_time = 300.0
	arena.elapsed_time = 300.0 - 0.05
	arena.advance_frame(0.1)
	if not bosses.is_event_active():
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = true
	var boss: Node3D = bosses.get_boss()
	subject = boss
	if boss != null:
		boss.set("screen_check_override", 1)
	return boss


func body_y(boss: Node3D) -> float:
	var body: Node3D = boss.get("body_root") as Node3D if is_instance_valid(boss) else null
	return body.position.y if body != null else 0.0


func _cases(arena: Node, boss: Node3D, stage_tag: String, size_value: Vector2i, tag: String) -> void:
	var camera: Camera3D = arena.camera
	var facing := camera.global_basis.orthonormalized()
	var toward := Vector3(facing.z.x, 0.0, facing.z.z).normalized()
	var across := Vector3(facing.x.x, 0.0, facing.x.z).normalized()
	var offsets := {"on": Vector3.ZERO, "front": toward * FRONT_OFFSET, "behind": -toward * BEHIND_OFFSET, "side": across * SIDE_OFFSET,
		"rim": across * RIM_OFFSET, "rim-front": across * RIM_OFFSET + toward * RIM_FRONT_OFFSET}
	for case_name: String in CASES:
		await _case(arena, boss, case_name, offsets[case_name], "%s-%s-%s" % [stage_tag, case_name, tag], size_value)
	# Leave the player clear of the capsule before physics resumes.
	var hero: Node3D = arena.player
	hero.global_position = Vector3(boss.global_position.x, hero.global_position.y, boss.global_position.z) + across * SIDE_OFFSET * 2.0


func rise_instance(fx: Fx) -> Dictionary:
	# The submitted RISE instance decoded through its custom data (atlas cell).
	var view := fx.view_node()
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var cells := atlas_entries()
	for index in range(multimesh.visible_instance_count):
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		if not cells.has(origin) or int((cells[origin] as Array)[0]) != Art.Kind.RISE:
			continue
		var key: Array = cells[origin]
		var entry := Art.cell(Art.Kind.RISE, 0, int(key[2]))
		var rect: Rect2i = entry[0]
		var pivot: Vector2 = entry[1]
		var placed := view.global_transform * multimesh.get_instance_transform(index)
		var local := Vector3(pivot.x / float(rect.size.x) - 0.5, 0.5 - pivot.y / float(rect.size.y), 0.0)
		return {"placed": placed, "pivot": placed * local, "region": atlas.get_region(rect), "size": rect.size, "frame": int(key[2]),
			"pivot_texel": pivot}
	return {}


func boss_hides(boss: Node3D, camera: Camera3D, world: Vector3) -> bool:
	# The rising body may honestly hide chips: exact rays vs its part boxes.
	var toward := camera.global_basis.z.normalized()
	for part: Node in boss.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := part as MeshInstance3D
		if not mesh_node.is_visible_in_tree() or mesh_node.mesh == null or mesh_node.mesh is PlaneMesh:
			continue
		if _ray_hits_box(mesh_node, world, toward):
			return true
	return false


func grab() -> Image:
	await frames(2)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _case(arena: Node, boss: Node3D, case_name: String, offset: Vector3, label: String, size_value: Vector2i) -> void:
	# PLAYER PRESENTATION staging: opaque sprite for the occlusion
	# proof; only Sprite.modulate is touched and it is restored afterwards.
	var sprite := arena.player.get("body_sprite") as AnimatedSprite3D
	var prior_modulate: Color = sprite.modulate if sprite != null else Color.WHITE
	if sprite != null:
		sprite.modulate = Color.WHITE
	await _layer_case(arena, boss, case_name, offset, label, size_value, prior_modulate.a)
	if is_instance_valid(sprite):
		sprite.modulate = prior_modulate


func _layer_case(arena: Node, boss: Node3D, case_name: String, offset: Vector3, label: String, size_value: Vector2i,
		prior_alpha: float) -> void:
	var hero: Node3D = arena.player
	var fx := fx_of(boss)
	var root_at := boss.global_position
	hero.global_position = Vector3(root_at.x, hero.global_position.y, root_at.z) + offset
	# The real HUD, refreshed after the manual director spawn (BOSS FIGHT /
	# EMERGING instead of the stale boss-warning HUD) and before the still.
	arena.refresh_hud()
	await capture("emerge-" + label, size_value, "paused: Gunslinger %s the emergence point; RISE at natural ground depth" % case_name)
	var shown_sprite := hero.get("body_sprite") as AnimatedSprite3D
	check(shown_sprite != null and shown_sprite.modulate.a == 1.0,
		"%s: OPACITY the real Gunslinger sprite is opaque after the capture (modulate.a %.3f, prior %.3f; immunity untouched)"
		% [label, shown_sprite.modulate.a if shown_sprite != null else -1.0, prior_alpha])
	# TRANSFORM evidence (actual submitted instance; the camera is the real one).
	var camera: Camera3D = arena.camera
	var back := camera.global_basis.orthonormalized().z
	var anchor := root_at + Vector3.UP * Fx.FOOT_LIFT
	var rise := rise_instance(fx)
	var sprite := hero.get("body_sprite") as AnimatedSprite3D
	var depth := INF
	var lateral := INF
	var sprite_depth := -INF
	if not rise.is_empty():
		var rel: Vector3 = (rise["pivot"] as Vector3) - anchor
		depth = rel.dot(back)
		lateral = (rel - back * depth).length()
	if sprite != null:
		sprite_depth = (sprite.global_position - anchor).dot(back)
	var player_front := sprite_depth > depth + ORDER_TIE
	var must_front := FRONT_CASES.has(case_name)
	var must_overlap := OVERLAP_CASES.has(case_name)
	check(not rise.is_empty() and lateral < 0.001 and absf(depth - Fx.FRONT_MARGIN) < 0.0005 and sprite != null and sprite.is_visible_in_tree()
		and (player_front or not must_front),
		"%s: TRANSFORM the submitted RISE pivot sits on the root ground anchor (lateral %.4f m) at depth %.4f (FRONT_MARGIN %.2f); Gunslinger billboard depth %.3f -> player %s"
		% [label, lateral, depth, Fx.FRONT_MARGIN, sprite_depth, "IN FRONT" if player_front else "behind"])
	if case_name == "side" or case_name == "behind":
		upright_proof(arena, fx.view_node(), Art.Kind.RISE, "emerge-" + label)
	if not rendering() or last_image == null or rise.is_empty() or sprite == null:
		check(not rendering(), "%s: a rendered frame exists for the layering pixel proof" % label)
		check(not rendering(), "%s: VISIBLE rim debris measured in actual read-backs (no frame / instance)" % label)
		layer_results.append("LAYER %s NOT MEASURED (no rendered frame / instance)" % label)
		return
	var still := last_image
	var view := fx.view_node()
	view.visible = false
	var no_fx := await grab()
	sprite.visible = false
	var neither := await grab()
	sprite.visible = true
	view.visible = true
	fx.refresh()
	var again := await grab()
	var placed: Transform3D = rise["placed"]
	var region: Image = rise["region"]
	var cell_size: Vector2i = rise["size"]
	var ui := ui_rects()
	var pivot_texel: Vector2 = rise["pivot_texel"]
	var counts := {"texels": 0, "ui": 0, "unstable": 0, "shown": 0, "body": 0, "body_shown": 0, "body_overlap": 0,
		"overlap": 0, "overlap_shown": 0, "free": 0, "free_shown": 0, "rim": 0, "rim_free": 0, "rim_free_shown": 0,
		"rim_overlap": 0, "rim_overlap_shown": 0}
	for y in range(cell_size.y):
		for x in range(cell_size.x):
			if region.get_pixel(x, y).a < 0.5:
				continue
			var world := placed * Vector3((float(x) + 0.5) / float(cell_size.x) - 0.5, 0.5 - (float(y) + 0.5) / float(cell_size.y), 0.0)
			if not on_screen(camera, world):
				continue
			counts["texels"] += 1
			var physical := logical_to_image() * camera.unproject_position(world)
			if ui_covers(ui, physical):
				counts["ui"] += 1
				continue
			var seen := image_px(still, physical)
			if channel_delta(seen, image_px(again, physical)) > STABLE_TOLERANCE:
				counts["unstable"] += 1
				continue
			# ACTUAL A/B evidence for every stable texel (the mask below never
			# removes a texel from the VISIBLE rim proof).
			var without := image_px(no_fx, physical)
			var shown := channel_delta(seen, without) > CHANGE_TOLERANCE
			var painted := channel_delta(without, image_px(neither, physical)) > CHANGE_TOLERANCE
			counts["shown"] += 1 if shown else 0
			if absf(float(x) + 0.5 - pivot_texel.x) * Art.PIXEL_SIZE >= RIM_LATERAL:
				counts["rim"] += 1
				if painted:
					counts["rim_overlap"] += 1
					counts["rim_overlap_shown"] += 1 if shown else 0
				else:
					counts["rim_free"] += 1
					counts["rim_free_shown"] += 1 if shown else 0
			if boss_hides(boss, camera, world):
				counts["body"] += 1
				counts["body_shown"] += 1 if shown else 0
				counts["body_overlap"] += 1 if painted else 0
				continue
			if painted:
				counts["overlap"] += 1
				counts["overlap_shown"] += 1 if shown else 0
			else:
				counts["free"] += 1
				counts["free_shown"] += 1 if shown else 0
	var overlap := int(counts["overlap"])
	var overlap_shown := int(counts["overlap_shown"])
	var free_count := int(counts["free"])
	var order_ok := true
	if overlap >= MIN_TEXELS:
		order_ok = float(overlap_shown) <= HIDDEN_MAX * float(overlap) if player_front else float(overlap_shown) >= SHOWN_MIN * float(overlap)
	var ok := order_ok and (overlap >= MIN_TEXELS or not must_overlap) and (player_front or not must_front) \
		and free_count >= MIN_TEXELS and float(int(counts["free_shown"])) >= SHOWN_MIN * float(free_count)
	var rim_free := int(counts["rim_free"])
	var visible_ok := rim_free >= MIN_TEXELS and float(int(counts["rim_free_shown"])) >= SHOWN_MIN * float(rim_free) \
		and int(counts["shown"]) >= MIN_TEXELS
	var line := "LAYER %s %s/%s player_%s chip_depth=%.4f sprite_depth=%.3f counts=%s" % [label, "ok" if ok else "FAIL",
		"visible" if visible_ok else "NOT-VISIBLE", "front" if player_front else "behind", depth, sprite_depth, str(counts)]
	layer_results.append(line)
	print(line)
	check(ok, "%s: PIXELS chips over the Gunslinger %d/%d (player %s: %s), free chips shown %d/%d (needs >= %d overlap for rim/rim-front, >= %d free; body-masked overlap %d reported only)"
		% [label, overlap_shown, overlap, "in front" if player_front else "behind", "<= 15 %" if player_front else ">= 60 %",
		int(counts["free_shown"]), free_count, MIN_TEXELS, MIN_TEXELS, int(counts["body_overlap"])])
	check(visible_ok, "%s: VISIBLE (actual A/B, no body mask) rim debris >= %.2f m beside the root shown %d/%d (needs >= %d, >= 60 %%), RISE texels shown in total %d (needs >= %d)"
		% [label, RIM_LATERAL, int(counts["rim_free_shown"]), rim_free, MIN_TEXELS, int(counts["shown"]), MIN_TEXELS])
