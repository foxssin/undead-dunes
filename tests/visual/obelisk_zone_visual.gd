extends SceneTree

# ---------------------------------------------------------------------------
# Rendered fixture of the Timed Survival OBELISK ZONE (4.5 m Cursed Obelisk
# circle) over a REAL Timed Survival arena. Versioned test tool, never
# exported. Screenshots for human review PLUS a few rendered-state checks
# (printed as ISSUE lines and counted; exit code 1 when any check fails).
#
#   inside-<locale>-<size>   the player stands inside the shown circle with a
#                            half-charged hold (objective line + purple bar);
#                            two walkers inside (full speed) and three
#                            chasers outside (slowed 0.7: a Walker, a Scarab
#                            and a Jackal), all placed on the sand
#   outside-<locale>-<size>  the player stepped out: the charge reset (toast),
#                            the "stand in its circle" objective and the
#                            OBELISK edge arrow; nobody is slowed
# Locales: en, de, pl and the long developer pseudo locale en_XA.
# Sizes: 1280x720, 1920x1080, 640x480 (24 captures).
#
# Checks per capture: the ring and disc are 4.5 m and the marker stands on
# the ground ray hit at the circle centre; the zone is active and every
# placed enemy reports the expected pursuit factor; the HUD objective line,
# the hold bar (inside) and the toast (outside) are visible, inside the
# viewport and not truncated. Informational: how many of 24 ring samples
# project inside the viewport.
#
# HUD checks run on a SETTLED layout. Changing a Label's text only queues
# its minimum-size update and the side panel's container sort (deferred
# calls, flushed by the engine before every drawn frame). Read synchronously
# right after advance_frame(), a label whose text just gained a wrapped line
# still has the previous, shorter height, so get_visible_line_count() is
# one short although the drawn frame is correct. The fixture therefore
# prints that pre-layout state (informational) and asserts after settle():
#   - every wrapped line fits (get_visible_line_count() >= get_line_count()),
#   - the label is as tall as its own combined minimum size,
#   - an INDEPENDENT TextParagraph shaping of the same text, font, size and
#     content width (word-smart breaks) fits the allocated label height,
#   - the label lies inside the side panel, and every other visible
#     side-panel row ends above it or starts below it (no overlap).
#
# The tree is paused; the run is advanced only by explicit
# Arena.advance_frame() calls, so bodies stay exactly where they are placed.
# All four persistence leases are taken; nothing is written to user://.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/obelisk_zone_visual.gd [-- --out=<folder>]
# Default output: tests/output/obelisk_zone/ (git-ignored).
# Prints "OBELISK ZONE VISUAL captures=N issues=M".
# ---------------------------------------------------------------------------

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const WALKER := "res://data/enemies/walker.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const MODE_SURVIVAL := 1
const REAPER := 1
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl", "en_XA"]
const PSEUDO := "en_XA"
const RADIUS := 4.5
const RING_SAMPLES := 24

var captures := 0
var issues := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func _initialize() -> void:
	run.call_deferred()


func issue(ok: bool, label: String) -> void:
	if not ok:
		issues += 1
		print("ISSUE: ", label)


func settle() -> void:
	for index in range(8):
		await process_frame
	await RenderingServer.frame_post_draw


func capture(label: String) -> void:
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file("obelisk_zone", label + ".png"))
	captures += 1


func set_window(size: Vector2i) -> void:
	DisplayServer.window_set_size(size)
	root.size = size


func new_arena() -> Node:
	paused = false
	session.selected_mode = MODE_SURVIVAL
	session.selected_character = REAPER
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await settle()
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	root.gui_release_focus()
	paused = true
	return arena


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	var pseudo := bool(gl.enable_pseudo_locale())
	issue(pseudo, "the developer pseudo locale %s is available" % PSEUDO)
	for size: Vector2i in SIZES:
		set_window(size)
		var suffix := "%dx%d" % [size.x, size.y]
		for locale: String in LOCALES:
			if locale == PSEUDO and not pseudo:
				continue
			gl.set_locale_now(locale)
			await _scene(locale, suffix)
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	if bool(gl.pseudo_enabled):
		gl.disable_pseudo_locale()
	gp.banner.clear()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await settle()
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("OBELISK ZONE VISUAL captures=%d issues=%d" % [captures, issues])
	quit(0 if issues == 0 else 1)


# ------------------------------------------------------------------ scene --

func _scene(locale: String, suffix: String) -> void:
	var arena: Node = await new_arena()
	var timed: Node = arena.timed_events
	arena.elapsed_time = 149.95
	arena.advance_frame(0.1)
	for frame in range(20):
		if timed.obelisk_center is Vector3:
			break
		arena.advance_frame(0.05)
	if not (timed.obelisk_center is Vector3):
		issue(false, "%s %s: the obelisk circle was not placed" % [locale, suffix])
		return
	var center: Vector3 = timed.obelisk_center
	var y: float = arena.player.global_position.y
	_put_player(arena, center, Vector3(1.2, 0.0, 0.8))
	# Representative actors: two inside, three outside (on clear sand).
	var inside: Array[Node3D] = []
	for offset: Vector3 in [Vector3(-2.6, 0.0, 1.2), Vector3(0.4, 0.0, -3.1)]:
		var walker := _spawn(arena, WALKER, Vector3(center.x + offset.x, y, center.z + offset.z))
		if walker != null:
			inside.append(walker)
	var outside: Array[Node3D] = []
	var paths := [WALKER, SCARAB, JACKAL]
	for index in range(paths.size()):
		var point := _clear_spot(arena, center, 7.0 + float(index) * 0.6, 0.6 + float(index) * 2.1)
		var enemy := _spawn(arena, String(paths[index]), point)
		if enemy != null:
			outside.append(enemy)
	# A half-charged hold: 6 s of continuous standing (real PLAYING frames).
	for frame in range(60):
		arena.advance_frame(0.1)
	_check_world(arena, timed, center, "%s %s inside" % [locale, suffix])
	_check_factors(inside, outside, true, "%s %s inside" % [locale, suffix])
	# HUD geometry only after the deferred layout pass (see the header).
	_print_unsettled(arena, "%s %s inside" % [locale, suffix])
	await settle()
	_check_hud(arena, true, "%s %s inside" % [locale, suffix])
	await capture("inside-%s-%s" % [locale, suffix])
	# The player steps out: reset toast, distance objective, edge arrow.
	_put_player(arena, center, Vector3(6.4, 0.0, 0.0))
	arena.advance_frame(0.1)
	_check_world(arena, timed, center, "%s %s outside" % [locale, suffix])
	_check_factors(inside, outside, false, "%s %s outside" % [locale, suffix])
	_print_unsettled(arena, "%s %s outside" % [locale, suffix])
	await settle()
	_check_hud(arena, false, "%s %s outside" % [locale, suffix])
	await capture("outside-%s-%s" % [locale, suffix])


func _put_player(arena: Node, center: Vector3, offset: Vector3) -> void:
	arena.player.global_position = Vector3(center.x + offset.x, arena.player.global_position.y, center.z + offset.z)


func _spawn(arena: Node, path: String, point: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path) as EnemyDefinition, {}, point)
	if enemy != null:
		enemy.set_physics_process(false)
		if "screen_check_override" in enemy:
			enemy.set("screen_check_override", 0)
	return enemy


func _clear_spot(arena: Node, center: Vector3, distance: float, start_angle: float) -> Vector3:
	var anchor: Node3D = arena.player
	var space := anchor.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = 1.2
	cylinder.height = 2.2
	query.shape = cylinder
	query.collision_mask = 1
	var y := anchor.global_position.y
	for index in range(16):
		var angle := start_angle + TAU * float(index) / 16.0
		var point := Vector3(center.x + cos(angle) * distance, y, center.z + sin(angle) * distance)
		query.transform = Transform3D(Basis.IDENTITY, point + Vector3(0.0, 1.4, 0.0))
		if space.intersect_shape(query, 1).is_empty():
			return point
	return Vector3(center.x + distance, y, center.z)


# ----------------------------------------------------------------- checks --

func _check_world(arena: Node, timed: Node, center: Vector3, label: String) -> void:
	var marker: Node3D = timed._obelisk_marker
	var zone: ObeliskZoneField = timed.zone
	issue(marker.visible and zone.is_active(), "%s: the circle is shown and its zone is active" % label)
	var torus := (marker.get_child(0) as MeshInstance3D).mesh as TorusMesh
	var disc := (timed._obelisk_disc as MeshInstance3D).mesh as CylinderMesh
	issue(torus != null and is_equal_approx(torus.outer_radius, RADIUS) and disc != null and is_equal_approx(disc.top_radius, RADIUS),
		"%s: ring and disc are 4.5 m" % label)
	var space: PhysicsDirectSpaceState3D = arena.player.get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(center + Vector3(0.0, 2.5, 0.0),
		center - Vector3(0.0, 2.5, 0.0), 1))
	issue(not hit.is_empty() and absf((hit["position"] as Vector3).y - marker.global_position.y) < 0.01,
		"%s: the marker stands on the ground" % label)
	var camera: Camera3D = arena.camera
	var rect := Rect2(Vector2.ZERO, Vector2(root.size))
	var shown := 0
	for index in range(RING_SAMPLES):
		var angle := TAU * float(index) / float(RING_SAMPLES)
		var point := center + Vector3(cos(angle) * RADIUS, 0.06, sin(angle) * RADIUS)
		if not camera.is_position_behind(point) and rect.has_point(camera.unproject_position(point)):
			shown += 1
	print("OBELISK ZONE VISUAL %s: %d / %d ring samples on screen" % [label, shown, RING_SAMPLES])


func _check_factors(inside: Array[Node3D], outside: Array[Node3D], player_inside: bool, label: String) -> void:
	issue(inside.size() == 2 and outside.size() == 3, "%s: five representative enemies were placed" % label)
	for enemy in inside:
		issue(float(enemy.call("pursuit_factor")) == 1.0, "%s: an enemy inside keeps full pursuit" % label)
	for enemy in outside:
		var expected := ObeliskZoneField.SLOW_FACTOR if player_inside else 1.0
		issue(float(enemy.call("pursuit_factor")) == expected, "%s: %s outside has factor %.1f" % [label,
			String((enemy.get("definition") as EnemyDefinition).id), expected])


func _print_unsettled(arena: Node, label: String) -> void:
	# Informational evidence for the header note: the objective label read
	# synchronously after advance_frame(), BEFORE the deferred layout pass.
	var line: Label = arena.hud.event_line
	if line == null:
		return
	print("OBELISK ZONE VISUAL %s: objective before the layout pass: %d / %d lines fit, height %.1f, minimum %.1f" % [
		label, line.get_visible_line_count(), line.get_line_count(), line.size.y, line.get_combined_minimum_size().y])


func _check_hud(arena: Node, player_inside: bool, label: String) -> void:
	# Call only after settle(): see the header (settled-layout HUD checks).
	var hud: Control = arena.hud
	var view := hud.get_viewport_rect()
	var line: Label = hud.event_line
	issue(line != null and line.is_visible_in_tree() and not line.text.is_empty(), "%s: the objective line is shown" % label)
	if line != null:
		issue(view.encloses(line.get_global_rect()), "%s: the objective line is inside the viewport" % label)
		_check_side_row(hud, line, label)
	var bar: Control = hud.event_progress
	if player_inside:
		issue(bar != null and bar.is_visible_in_tree() and view.encloses(bar.get_global_rect()),
			"%s: the hold bar is visible inside the viewport" % label)
		issue(hud.get_timed_text().contains("6.0"), "%s: the objective shows the 6.0 s charge" % label)
	else:
		var toast: Label = hud.toast_label
		issue(toast != null and toast.is_visible_in_tree() and view.encloses(toast.get_global_rect())
			and toast.get_visible_line_count() >= toast.get_line_count(), "%s: the reset toast is fully visible" % label)


func _check_side_row(hud: Control, line: Label, label: String) -> void:
	# The wrapped objective line keeps every line inside its allocated rect,
	# and that rect is clear of every other visible side-panel row.
	var lines := line.get_line_count()
	var fitting := line.get_visible_line_count()
	issue(fitting >= lines, "%s: no objective line is cut off (%d / %d lines fit)" % [label, fitting, lines])
	var minimum := line.get_combined_minimum_size().y
	issue(line.size.y + 0.5 >= minimum, "%s: the objective line is as tall as its wrapped text (%.1f >= %.1f)" % [
		label, line.size.y, minimum])
	var shaped := _shaped_text(line)
	issue(line.size.y + 0.5 >= shaped.y, "%s: the independently shaped text (%d lines, %.1f px) fits the allocated %.1f px" % [
		label, int(shaped.x), shaped.y, line.size.y])
	print("OBELISK ZONE VISUAL %s: objective %d line(s) (independent shaping %d), height %.1f, width %.1f" % [label,
		lines, int(shaped.x), line.size.y, line.size.x])
	var rect := line.get_global_rect()
	var panel: Control = hud.side_panel
	issue(panel != null and panel.get_global_rect().grow(0.5).encloses(rect),
		"%s: the objective line lies inside the side panel" % label)
	var box := line.get_parent()
	for child in box.get_children():
		var row := child as Control
		if row == null or row == line or not row.is_visible_in_tree():
			continue
		var other := row.get_global_rect()
		if row.get_index() < line.get_index():
			issue(other.end.y <= rect.position.y + 0.5, "%s: %s ends above the objective line (%.1f <= %.1f)" % [label,
				row.name, other.end.y, rect.position.y])
		else:
			issue(other.position.y + 0.5 >= rect.end.y, "%s: %s starts below the objective line (%.1f >= %.1f)" % [label,
				row.name, other.position.y, rect.end.y])


func _shaped_text(line: Label) -> Vector2:
	# Independent of the Label's own line metrics: shape the same text with
	# the same font, size and locale at the label's real content width using
	# the Label's AUTOWRAP_WORD_SMART break flags. x = line count, y = the
	# height the text needs (line heights, line spacing between lines,
	# paragraph spacing per explicit break, stylebox padding).
	var font := line.get_theme_font(&"font")
	var font_size := line.get_theme_font_size(&"font_size")
	var style := line.get_theme_stylebox(&"normal")
	var padding := style.get_minimum_size() if style != null else Vector2.ZERO
	var paragraph := TextParagraph.new()
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	paragraph.width = maxf(1.0, line.size.x - padding.x)
	paragraph.add_string(line.text, font, font_size, TranslationServer.get_locale())
	var count := paragraph.get_line_count()
	var height := 0.0
	for index in range(count):
		height += paragraph.get_line_size(index).y
	height += float(line.get_theme_constant(&"line_spacing")) * float(maxi(0, count - 1))
	if line.has_theme_constant(&"paragraph_spacing"):
		height += float(line.get_theme_constant(&"paragraph_spacing")) * float(line.text.count("\n"))
	return Vector2(float(count), height + padding.y)
