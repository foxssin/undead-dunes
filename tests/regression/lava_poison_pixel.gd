extends SceneTree

# ---------------------------------------------------------------------------
# LAVA COLUMNS + POISON BUBBLES regression (presentation pass for boss_slam,
# boss_pulse and infectious_puddle). It exercises the PRODUCTION art module,
# view nodes, HazardField and the real arena; gameplay contracts are asserted
# against the shipped data, never against copies of the new constants.
#
#   art        cached atlases (built once, exact sizes), alpha strictly 0/1,
#              <= 6 colours per family, every silhouette closed by its tinted
#              outline, warning frames low / eruption frames full height /
#              collapse frames cooled, bubble widths 4/6/8, ground cell rule
#              (complete rim, nothing beyond the radius), bounded material cache
#   field      a bare HazardField per target id: phase, can_infect,
#              find_touching and contains_point at every WARNING/ACTIVE/FADING
#              boundary against the definition; the look at each boundary
#              (first ACTIVE frame already full height); foot anchoring; every
#              upright footprint (incl. the ground it hides) inside the reach;
#              bubbles inside the disc; bounded children, no per-frame
#              creation; large delta (no stale cue); per-kind eviction and the
#              node cap; non-target ids and shaped hazards keep the old look
#   slam       the REAL Dune Abomination Plague Slam in the real arena: one
#              centre + six pulses with the right styles, the 0.6 s second
#              beat, ONE boss_slam cue (boss-owned, none from the field), the
#              six pulses merged into ONE boss_pulse cue, the safe ring never
#              touches and is never hidden, the tree pause freezes the art, a
#              boss death evicts a pending slam without any later cue
#   bloated    REAL Bloated deaths: six live puddles (cap 6, oldest evicted),
#              poison style, hiss on activation, the ambient cue cadence and
#              ONE featured pop per ACCEPTED ambient cue (no per-bubble audio)
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/lava_poison_pixel.gd
# Prints "SECTION <name>", "FAIL: ..." lines, "SECTION <name> checks=N" and
# "LAVA POISON PIXEL CHECKS=N FAILURES=M sections=K/K"; exits 1 on any failure.
# All four persistence leases are held; the real settings/profile files are
# compared byte-for-byte (SHA-256) at the end. Never exported.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const FIELD_PATH := "res://scripts/hazards/hazard_field.gd"
const ART_PATH := "res://scripts/hazards/hazard_pixel_art.gd"
const VIEW_PATH := "res://scripts/hazards/hazard_pixel_view.gd"
const PUDDLE_PATH := "res://scripts/hazards/infectious_puddle.gd"
const SLAM_PATH := "res://data/hazards/boss_slam.tres"
const PULSE_PATH := "res://data/hazards/boss_pulse.tres"
const SAINT_POOL_PATH := "res://data/hazards/saint_pool.tres"
const BLOATED_PATH := "res://data/enemies/bloated.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"art": 30, "field": 120, "slam": 16, "bloated": 10}
const S_APPROACH := 1
const S_WINDUP := 2
# Ground depth hidden behind an upright billboard of height H is H / CAMERA_SIN
# (arena.tscn camera: pitched 55 degrees, sin = 0.819).
const CAMERA_SIN := 0.819
const SAFE_RING := 3.6

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var art: GDScript
var view_script: GDScript
var field_script: GDScript
var ga: Node
var gi: Node
var gl: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(count):
		await physics_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	ga = root.get_node("GameAudio")
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	art = load(ART_PATH)
	view_script = load(VIEW_PATH)
	field_script = load(FIELD_PATH)
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_art()
	_test_field()
	await _test_slam()
	await _test_bloated()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("LAVA POISON PIXEL CHECKS=%d FAILURES=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func puddle_definition() -> HazardDefinition:
	return (load(BLOATED_PATH) as EnemyDefinition).death_hazard


func new_field() -> Node3D:
	var field: Node3D = field_script.new()
	root.add_child(field)
	return field


func spawn_one(field: Node3D, definition: HazardDefinition, at: Vector3) -> Node3D:
	field.request_hazard(definition, at)
	field.flush_now()
	return field.get_child(field.get_child_count() - 1) as Node3D


func view_of(hazard: Node) -> Node3D:
	return hazard.call("get_pixel_view") as Node3D if hazard != null else null


func visible_count(sprites: Array) -> int:
	var count := 0
	for sprite: Sprite3D in sprites:
		if sprite.visible:
			count += 1
	return count


func frame_rows(image: Image, frame_rect: Rect2i) -> int:
	# Height of the opaque part of one atlas frame (top opaque row -> bottom).
	for y in range(frame_rect.size.y):
		for x in range(frame_rect.size.x):
			if image.get_pixel(frame_rect.position.x + x, frame_rect.position.y + y).a > 0.5:
				return frame_rect.size.y - y
	return 0


func same_color(a: Color, b: Color) -> bool:
	# RGBA8 textures quantize to 1/255; compare within that step.
	return absf(a.r - b.r) < 0.006 and absf(a.g - b.g) < 0.006 and absf(a.b - b.b) < 0.006


func frame_has(image: Image, frame_rect: Rect2i, color: Color) -> bool:
	for y in range(frame_rect.size.y):
		for x in range(frame_rect.size.x):
			var pixel := image.get_pixel(frame_rect.position.x + x, frame_rect.position.y + y)
			if pixel.a > 0.5 and same_color(pixel, color):
				return true
	return false


func sprite_rect(sprite: Sprite3D) -> Rect2:
	# The billboard's local rect in metres (x centred, y up from the node
	# origin), read from the node's own texture/frame/offset settings
	# (Sprite3D rebuilds get_aabb() only in a deferred redraw).
	var frame_px := Vector2(float(sprite.texture.get_width()) / float(sprite.hframes),
		float(sprite.texture.get_height()) / float(sprite.vframes))
	var origin_px := sprite.offset - (frame_px * 0.5 if sprite.centered else Vector2.ZERO)
	return Rect2(origin_px * sprite.pixel_size, frame_px * sprite.pixel_size)


func occlusion_inside(view: Node3D, sprite: Sprite3D, reach: float) -> bool:
	# The billboard plus the ground it hides behind it (camera looks to -Z)
	# must stay inside the hazard's own reach.
	var rect := sprite_rect(sprite)
	var foot := sprite.position
	var half := rect.size.x * 0.5
	var depth := (rect.position.y + rect.size.y) / CAMERA_SIN
	for corner: Vector2 in [Vector2(foot.x - half, foot.z), Vector2(foot.x + half, foot.z),
			Vector2(foot.x - half, foot.z - depth), Vector2(foot.x + half, foot.z - depth)]:
		if corner.length() > reach + 0.001:
			print("info: occlusion corner %s of %s outside reach %.2f" % [str(corner), sprite.name, reach])
			return false
	return view != null


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	var style := (art.get_script_constant_map()["Style"] as Dictionary)
	var lava_large := int(style["LAVA_LARGE"])
	var lava_small := int(style["LAVA_SMALL"])
	var poison := int(style["POISON"])
	check(int(art.style_for(&"boss_slam")) == lava_large and int(art.style_for(&"boss_pulse")) == lava_small
		and int(art.style_for(&"infectious_puddle")) == poison, "exactly the three target ids have a pixel style")
	var foreign := 0
	for id: StringName in [&"saint_pool", &"pursuer_cleave", &"pursuer_furrow", &"pursuer_ring", &"abomination_quake",
			&"hazard", &""]:
		foreign += int(art.style_for(id))
	check(foreign == 0, "every other hazard id keeps the original look")
	var constants := view_script.get_script_constant_map()
	var puddle_constants := (load(PUDDLE_PATH) as GDScript).get_script_constant_map()
	var phases: Dictionary = puddle_constants["Phase"]
	check(int(phases["WARNING"]) == int(constants["PHASE_WARNING"]) and int(phases["ACTIVE"]) == int(constants["PHASE_ACTIVE"])
		and int(phases["FADING"]) == int(constants["PHASE_FADING"]), "the view's phase numbers mirror infectious_puddle.gd")
	var large: Texture2D = art.column_texture(lava_large)
	var small: Texture2D = art.column_texture(lava_small)
	var splash: Texture2D = art.splash_texture()
	var bubble: Texture2D = art.bubble_texture()
	check(large == art.column_texture(lava_large) and bubble == art.bubble_texture(), "atlases are built once and shared")
	check(large.get_width() == 20 * 13 and large.get_height() == 44, "large column: 13 frames of 20 x 44 texels")
	check(small.get_width() == 12 * 13 and small.get_height() == 20, "small column: 13 frames of 12 x 20 texels")
	check(splash.get_width() == 6 * 4 and splash.get_height() == 10, "vent splash: 4 frames of 6 x 10 texels")
	check(bubble.get_width() == 10 * 8 and bubble.get_height() == 12 * 3, "bubbles: 3 sizes x 8 frames of 10 x 12 texels")
	var atlases := [[large, Vector2i(20, 44), art.LAVA_COLORS], [small, Vector2i(12, 20), art.LAVA_COLORS],
		[splash, Vector2i(6, 10), art.LAVA_COLORS], [bubble, Vector2i(10, 12), art.POISON_COLORS]]
	for entry: Array in atlases:
		var image := (entry[0] as Texture2D).get_image()
		var cell: Vector2i = entry[1]
		var outline: Color = (entry[2] as Array)[1]
		var binary := true
		var palette := {}
		var open_edges := 0
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				var pixel := image.get_pixel(x, y)
				if pixel.a > 0.001 and pixel.a < 0.999:
					binary = false
				if pixel.a < 0.5:
					continue
				palette[pixel.to_html(false)] = true
				if same_color(pixel, outline):
					continue
				# A coloured texel must be enclosed: its 4 neighbours inside the
				# same frame are opaque (the frame's bottom row is the ground).
				var local := Vector2i(x % cell.x, y % cell.y)
				for offset: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
					var next := local + offset
					if next.y >= cell.y:
						continue
					if next.x < 0 or next.x >= cell.x or next.y < 0 \
							or image.get_pixel(x + offset.x, y + offset.y).a < 0.5:
						open_edges += 1
		check(binary, "%dx%d atlas: alpha is strictly 0 or 1" % [cell.x, cell.y])
		check(palette.size() <= 6 and palette.size() >= 4, "%dx%d atlas: %d colours (<= 6)" % [cell.x, cell.y, palette.size()])
		check(open_edges == 0, "%dx%d atlas: every silhouette is closed by its tinted outline (%d open)" % [cell.x, cell.y, open_edges])
	var large_image := large.get_image()
	var small_image := small.get_image()
	var core: Color = art.LAVA_COLORS[art.K_CORE]
	for item: Array in [[large_image, 20, 44, "large"], [small_image, 12, 20, "small"]]:
		var image: Image = item[0]
		var frame_w: int = item[1]
		var frame_h: int = item[2]
		var rows := PackedInt32Array()
		for frame in range(13):
			rows.append(frame_rows(image, Rect2i(frame * frame_w, 0, frame_w, frame_h)))
		print("info: %s column frame heights %s" % [String(item[3]), str(rows)])
		check(rows[0] <= 5 and rows[1] <= 5 and rows[2] <= 5, "%s: the WARNING bulge is a low mound (<= 4 texels + outline)" % item[3])
		var full := true
		for frame in range(3, 8):
			if rows[frame] < int(frame_h * 0.85):
				full = false
		check(full and rows[3] >= frame_h - 2, "%s: the FIRST eruption frame and the hold loop stand at full height" % item[3])
		check(rows[8] > rows[11] and rows[11] > rows[12] and rows[12] <= 3, "%s: the collapse sinks to a low puddle" % item[3])
		check(frame_has(image, Rect2i(3 * frame_w, 0, frame_w, frame_h), core)
			and not frame_has(image, Rect2i(10 * frame_w, 0, frame_w, frame_h), core)
			and not frame_has(image, Rect2i(12 * frame_w, 0, frame_w, frame_h), core),
			"%s: a gold core while erupting, none once cooling" % item[3])
	var bubble_image := bubble.get_image()
	var widths := PackedInt32Array()
	for variant in range(3):
		var top := variant * 12
		var left := 99
		var right := -1
		for y in range(12):
			for x in range(10):
				if bubble_image.get_pixel(2 * 10 + x, top + y).a > 0.5:
					left = mini(left, x)
					right = maxi(right, x)
		widths.append(right - left + 1)
	check(widths == PackedInt32Array([4, 6, 8]), "the full bubble is 4 / 6 / 8 texels wide (%s)" % str(widths))
	# Ground: the cell rule and a complete rim.
	var rim_material: StandardMaterial3D = art.ground_material(lava_small, art.LAYER_RIM_HOT, 0, 1.3)
	check(rim_material == art.ground_material(lava_small, art.LAYER_RIM_HOT, 0, 1.3), "ground materials are shared per key")
	check(rim_material.render_priority > (art.ground_material(lava_small, art.LAYER_FILL_ACTIVE, 0, 1.3) as StandardMaterial3D).render_priority
		and rim_material.render_priority < -5, "the rim draws over the fill, both under actor shadows (-5)")
	var rim_image := (rim_material.albedo_texture as Texture2D).get_image()
	var cells := rim_image.get_width()
	var outside := 0
	for y in range(cells):
		for x in range(cells):
			var centre := Vector2(float(x) + 0.5 - cells * 0.5, float(y) + 0.5 - cells * 0.5) * 0.1
			if rim_image.get_pixel(x, y).a > 0.0 and centre.length() > 1.3 + 0.0001:
				outside += 1
	check(cells == 26 and outside == 0, "the rim never draws a cell beyond the radius (cells %d, outside %d)" % [cells, outside])
	var gaps := 0
	for step in range(72):
		var angle := TAU * float(step) / 72.0
		var hit := false
		for sample in range(10):
			var distance := 1.1 + 0.02 * float(sample)
			var cell := Vector2i(floori(cos(angle) * distance / 0.1 + cells * 0.5), floori(sin(angle) * distance / 0.1 + cells * 0.5))
			if rim_image.get_pixel(clampi(cell.x, 0, cells - 1), clampi(cell.y, 0, cells - 1)).a > 0.5:
				hit = true
		if not hit:
			gaps += 1
	check(gaps == 0, "the rim is a COMPLETE boundary (%d open directions of 72)" % gaps)
	var resets_before := int(art.ground_cache_resets)
	for index in range(140):
		art.ground_material(lava_small, art.LAYER_RIM_WARN, 0, 0.3 + 0.01 * float(index))
	check(int(art.ground_entry_count()) <= int(art.MAX_GROUND_ENTRIES) and int(art.ground_cache_resets) > resets_before,
		"the ground cache stays bounded (%d entries, resets %d)" % [int(art.ground_entry_count()), int(art.ground_cache_resets)])


# ------------------------------------------------------------------ field --

func _test_field() -> void:
	begin("field")
	var style := (art.get_script_constant_map()["Style"] as Dictionary)
	var cases := [[load(SLAM_PATH), int(style["LAVA_LARGE"]), 8], [load(PULSE_PATH), int(style["LAVA_SMALL"]), 3],
		[puddle_definition(), int(style["POISON"]), 5]]
	for entry: Array in cases:
		_probe_lifecycle(entry[0] as HazardDefinition, int(entry[1]), int(entry[2]))
	_probe_bubbles()
	_probe_large_delta()
	_probe_caps()
	_probe_isolation()


func _probe_lifecycle(source: HazardDefinition, expected_style: int, expected_children: int) -> void:
	var field := new_field()
	var hazard := spawn_one(field, source, Vector3.ZERO)
	var definition: HazardDefinition = hazard.get("definition")
	var tag := String(definition.id)
	var view := view_of(hazard)
	check(view != null and int(view.get("style")) == expected_style, "%s: the pixel view with its style" % tag)
	if view == null:
		field.free()
		return
	check(view.get_child_count() == expected_children, "%s: %d bounded children (%d)" % [tag, expected_children, view.get_child_count()])
	check(hazard.get_child_count() == 1, "%s: no smooth disc/ring/bubble meshes besides the view" % tag)
	var lava := bool(art.is_lava(expected_style))
	var column: Sprite3D = view.get("column")
	var splashes: Array = view.get("splashes")
	var bubbles: Array = view.get("bubbles")
	var child_ids := {}
	for child in view.get_children():
		child_ids[child.get_instance_id()] = true
	var materials := {}
	var w := definition.warning_seconds
	var a := definition.active_seconds
	var f := definition.fade_seconds
	var reach := definition.radius + definition.contact_margin
	# [time, expected phase]
	var probes := [[0.02, 0], [w - 0.02, 0], [w + 0.02, 1], [w + a - 0.02, 1], [w + a + 0.02, 2], [w + a + f - 0.02, 2]]
	var clock := 0.0
	for probe: Array in probes:
		field.advance(float(probe[0]) - clock)
		clock = float(probe[0])
		var expected := int(probe[1])
		var at := "%s t=%.2f" % [tag, clock]
		check(int(hazard.get("phase")) == expected, "%s: phase %d (got %d)" % [at, expected, int(hazard.get("phase"))])
		check(bool(hazard.call("can_infect")) == (expected == 1), "%s: infects only while ACTIVE" % at)
		check(field.find_touching(Vector3(reach - 0.02, 0.0, 0.0)) == (hazard if expected == 1 else null)
			and field.find_touching(Vector3(0.0, 0.0, -(reach + 0.02))) == null, "%s: the contact edge is radius + margin" % at)
		check(bool(hazard.call("contains_point", Vector3(0.0, 0.0, reach - 0.02)))
			and not bool(hazard.call("contains_point", Vector3(reach + 0.02, 0.0, 0.0))), "%s: unchanged circle geometry" % at)
		var fill: MeshInstance3D = view.get("fill")
		materials[fill.material_override.get_instance_id()] = true
		check(fill.material_override == art.ground_material(expected_style, int(view.get("fill_layer")),
			int(view.get("fill_stage")), definition.radius), "%s: the floor uses the SHARED cached material" % at)
		var column_frame := int(view.get("column_frame"))
		match expected:
			0:
				check(int(view.get("fill_layer")) == art.LAYER_FILL_WARN and int(view.get("rim_layer")) == art.LAYER_RIM_WARN,
					"%s: warning floor + blinking complete rim" % at)
				check(visible_count(splashes) == 0 and visible_count(bubbles) == 0, "%s: no vents or bubbles while warning" % at)
				if lava:
					var late := w - clock <= 0.25
					check((late and column_frame >= 0 and column_frame <= 2 and column.visible)
						or (not late and column_frame == -1 and not column.visible), "%s: only the low bulge precursor (frame %d)" % [at, column_frame])
			1:
				check(int(view.get("fill_layer")) == art.LAYER_FILL_ACTIVE and int(view.get("rim_layer")) == art.LAYER_RIM_HOT,
					"%s: the whole disc is molten/toxic with a hot rim" % at)
				if lava:
					var first := clock - w < 1.0 / 12.0
					check(column.visible and ((first and column_frame == art.FRAME_ERUPT)
						or (not first and column_frame >= art.FRAME_HOLD and column_frame < art.FRAME_COLLAPSE)),
						"%s: full-height column (frame %d)" % [at, column_frame])
					var rect := sprite_rect(column)
					var size: Vector2i = art.column_frame_size(expected_style)
					check(absf(rect.position.y) < 0.001 and absf(rect.size.y - float(size.y) * float(art.PIXEL_SIZE)) < 0.001
						and column.billboard == BaseMaterial3D.BILLBOARD_ENABLED and column.alpha_cut == SpriteBase3D.ALPHA_CUT_DISCARD
						and column.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST and not column.shaded,
						"%s: drop-style billboard, foot on its origin, %.2f m tall" % [at, rect.size.y])
					check(visible_count(splashes) == splashes.size(), "%s: every floor vent spurts" % at)
				else:
					check(visible_count(bubbles) >= 1, "%s: bubbles are up from the first active frame" % at)
			2:
				check(int(view.get("fill_layer")) == art.LAYER_FILL_FADE, "%s: the floor is cooled at once" % at)
				check(not bool(hazard.call("can_infect")), "%s: harmless" % at)
				if lava:
					var expected_frame := int(art.FRAME_COLLAPSE) + mini(4, floori((clock - w - a) / f * 5.0))
					check(column_frame == expected_frame, "%s: collapse frame %d (got %d)" % [at, expected_frame, column_frame])
				for sprite: Sprite3D in bubbles:
					if sprite.visible and sprite.frame % art.BUBBLE_FRAMES != art.BUBBLE_SINK:
						check(false, "%s: a fading bubble must sink" % at)
	check(int(view.get("rim_layer")) == -1, "%s: the rim is gone at the end of the fade" % tag)
	for sprite: Sprite3D in view.call("upright_nodes"):
		check(occlusion_inside(view, sprite, reach), "%s: %s and the ground it hides stay inside the reach" % [tag, sprite.name])
	var same := view.get_child_count() == child_ids.size()
	for child in view.get_children():
		same = same and child_ids.has(child.get_instance_id())
	check(same, "%s: no node was created after the build" % tag)
	check(materials.size() <= 5, "%s: a handful of shared fill looks (%d)" % [tag, materials.size()])
	field.advance(0.05)
	check(field.get_child_count() == 0 and int(field.get("hazards_expired")) == 1, "%s: freed after the fade" % tag)
	field.free()


func _probe_bubbles() -> void:
	var field := new_field()
	var hazard := spawn_one(field, puddle_definition(), Vector3.ZERO)
	var definition: HazardDefinition = hazard.get("definition")
	var view := view_of(hazard)
	field.advance(definition.warning_seconds + 0.001)
	var bubbles: Array = view.get("bubbles")
	var outside := 0
	var seen_frames := {}
	var spots := {}
	var steps := int(definition.active_seconds * 30.0) - 2
	for step in range(steps):
		field.advance(1.0 / 30.0)
		for sprite: Sprite3D in bubbles:
			if not sprite.visible:
				continue
			seen_frames[sprite.frame % art.BUBBLE_FRAMES] = true
			spots[str(sprite.position)] = true
			if Vector2(sprite.position.x, sprite.position.z).length() + sprite_rect(sprite).size.x * 0.5 > definition.radius:
				outside += 1
	check(outside == 0, "bubbles (incl. their spray) stay inside the puddle (%d outside)" % outside)
	check(seen_frames.size() == 7 and not seen_frames.has(art.BUBBLE_SINK), "a bubble cycle shows bud..splash (%s)" % str(seen_frames.keys()))
	check(spots.size() >= 6, "bubbles reappear at several deterministic spots (%d)" % spots.size())
	check(bubbles.size() >= 2 and bubbles.size() <= 4, "2..4 bubbles per puddle (%d)" % bubbles.size())
	field.free()


func _probe_large_delta() -> void:
	var field := new_field()
	var pulse := load(PULSE_PATH) as HazardDefinition
	var w := pulse.warning_seconds
	var a := pulse.active_seconds
	# Isolation: reset_stats() clears counts/throttle times but not live voices.
	# An earlier probe's boss_pulse voice (max_voices 1, no stealing) would
	# otherwise refuse this scenario's live cue. Stop old SFX first, then reset.
	ga.stop_all_sfx()
	ga.reset_stats()
	check(int(ga.get_active_voice_count(&"boss_pulse")) == 0, "large delta: the pulse group starts with no live voice")
	var hazard := spawn_one(field, pulse, Vector3.ZERO)
	field.advance(w + a + 0.1)
	var view := view_of(hazard)
	check(int(hazard.get("phase")) == 2 and not bool(hazard.call("can_infect")), "large delta: WARNING -> FADING in one frame")
	check(int(view.get("column_frame")) == art.FRAME_COLLAPSE + 1 and int(view.get("fill_layer")) == art.LAYER_FILL_FADE,
		"large delta: the correct LATER look (collapse frame %d)" % int(view.get("column_frame")))
	check(int(field.get("activation_cues")) == 1 and int(field.get("stale_activation_skips")) == 1
		and int(ga.sfx_counts.get(&"boss_pulse", 0)) == 0, "large delta: no stale eruption cue after the fact")
	var skipping := spawn_one(field, pulse, Vector3(10.0, 0.0, 0.0))
	field.advance(w + 0.2)
	check(int(skipping.get("phase")) == 1 and int(view_of(skipping).get("column_frame")) == art.FRAME_HOLD,
		"large delta into ACTIVE: the hold frame for 0.2 s of eruption")
	check(int(ga.sfx_counts.get(&"boss_pulse", 0)) == 1, "a live activation still plays its one cue")
	field.advance(30.0)
	check(field.get_child_count() == 0 and int(ga.sfx_counts.get(&"boss_pulse", 0)) == 1, "a huge delta just ends both, silently")
	ga.stop_all_sfx()
	field.free()


func _probe_caps() -> void:
	var field := new_field()
	var puddle := puddle_definition()
	var first := spawn_one(field, puddle, Vector3(0.0, 0.0, 0.0))
	for index in range(1, 6):
		spawn_one(field, puddle, Vector3(6.0 * float(index), 0.0, 0.0))
	spawn_one(field, puddle, Vector3(0.0, 0.0, 8.0))
	var first_view := view_of(first)
	check(bool(first.get("evicted")) and int(first.get("phase")) == 2, "per-kind cap: the oldest puddle is evicted")
	check(int(first_view.get("fill_layer")) == art.LAYER_FILL_FADE and visible_count(first_view.get("bubbles")) == 0,
		"evicted while WARNING: cooled at once, never shows bubbles")
	field.advance(0.3)
	check(not first.is_inside_tree() and (field.call("live_hazards") as Array).size() == 6, "the evicted puddle is gone after its short fade")
	field.advance(puddle.warning_seconds)
	var active_victim: Node3D = field.get_child(0) as Node3D
	spawn_one(field, puddle, Vector3(0.0, 0.0, -8.0))
	var victim_view := view_of(active_victim)
	var sinking := 0
	for sprite: Sprite3D in victim_view.get("bubbles"):
		if sprite.visible and sprite.frame % art.BUBBLE_FRAMES == art.BUBBLE_SINK:
			sinking += 1
	check(bool(active_victim.get("evicted")) and not bool(active_victim.call("can_infect"))
		and int(victim_view.get("fill_layer")) == art.LAYER_FILL_FADE and sinking >= 1,
		"evicted while ACTIVE: harmless at once, bubbles sink (%d)" % sinking)
	# Node cap: eight pulses join the six puddles.
	var pulse := load(PULSE_PATH) as HazardDefinition
	for index in range(8):
		field.request_hazard(pulse, Vector3(-4.0 * float(index + 1), 0.0, 5.0))
	field.flush_now()
	check(field.get_child_count() <= 12 and int(field.get("hazards_removed_at_node_cap")) > 0,
		"node cap: at most 12 hazard nodes (%d)" % field.get_child_count())
	var consistent := true
	for hazard in field.get_children():
		var view := view_of(hazard)
		var phase := int(hazard.get("phase"))
		var layer := int(view.get("fill_layer"))
		if (phase == 0 and layer != art.LAYER_FILL_WARN) or (phase == 1 and layer != art.LAYER_FILL_ACTIVE) \
				or (phase == 2 and layer != art.LAYER_FILL_FADE):
			consistent = false
	check(consistent, "after cap eviction every remaining hazard shows its own phase")
	field.free()


func _probe_isolation() -> void:
	var field := new_field()
	var saint := spawn_one(field, load(SAINT_POOL_PATH) as HazardDefinition, Vector3.ZERO)
	# Saint pixel-art pass (intentional, topology only): saint_pool now owns its OWN
	# SaintPoolView instead of the smooth Disc/Ring; it still never gets the
	# lava/poison HazardPixelView this suite covers.
	check(view_of(saint) == null and saint.get_node_or_null("Disc") == null and saint.get_node_or_null("Ring") == null
		and saint.call("get_saint_pool_view") != null, "saint_pool never gets the lava/poison pixel view (own Saint pool view)")
	var slam := load(SLAM_PATH) as HazardDefinition
	var shape := HazardShape.sector(Vector2(12.0, 0.0), 0.0, 3.0, 90.0)
	field.request_hazard(slam, shape.anchor3(), 0, shape)
	field.flush_now()
	var shaped := field.get_child(field.get_child_count() - 1)
	check(view_of(shaped) == null and shaped.get_node_or_null("ShapeFill") != null,
		"a SHAPED hazard keeps the HazardShape fill even with a target id")
	field.free()


# ------------------------------------------------------------------- slam --

func make_arena(seed_value: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn_boss(arena: Node) -> Node3D:
	# The pure schedule clock jumps to the first regular slot; the real
	# director warns and spawns the Dune Abomination.
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = 0
	schedule.first_boss_defeated = false
	schedule.next_event_time = 300.0
	arena.elapsed_time = 299.95
	arena.advance_frame(0.1)
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	return bosses.get_boss()


func wait_state(boss: Node3D, wanted: int, max_frames: int) -> bool:
	for index in range(max_frames):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func hazards_of(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == id:
			result.append(hazard as Node3D)
	return result


func ring_hidden(hazards: Array[Node3D], center: Vector3) -> int:
	# Samples of the safe ring covered by an upright billboard (or the ground
	# behind it) of any slam/pulse hazard.
	var hidden := 0
	for step in range(48):
		var angle := TAU * float(step) / 48.0
		var spot := Vector2(center.x, center.z) + Vector2(cos(angle), sin(angle)) * SAFE_RING
		for hazard in hazards:
			var view := view_of(hazard)
			for sprite: Sprite3D in view.call("upright_nodes"):
				var foot := sprite.global_position
				var rect := sprite_rect(sprite)
				if absf(spot.x - foot.x) <= rect.size.x * 0.5 and spot.y <= foot.z \
						and spot.y >= foot.z - (rect.position.y + rect.size.y) / CAMERA_SIN:
					hidden += 1
	return hidden


func _test_slam() -> void:
	begin("slam")
	var arena: Node = await make_arena(4242)
	var boss: Node3D = await spawn_boss(arena)
	check(boss != null, "fixture: the real Dune Abomination spawned")
	if boss == null:
		return
	await wait_state(boss, S_APPROACH, 600)
	boss.set("screen_check_override", 1)
	# Within 5 m only the Plague Slam fits (the charge needs >= 5 m).
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 3.0)
	ga.reset_stats()
	boss.set("cooldown_remaining", 0.0)
	var started: bool = await wait_state(boss, S_WINDUP, 600)
	check(started and (boss.get("active_pattern") as BossAttackPattern).id == &"boss_slam", "the real Plague Slam windup started")
	if not started:
		return
	await frames(2)
	var center_list := hazards_of(arena, &"boss_slam")
	var pulses := hazards_of(arena, &"boss_pulse")
	check(center_list.size() == 1 and pulses.size() == 6, "one centre and six pulse hazards (%d / %d)" % [center_list.size(), pulses.size()])
	if center_list.size() != 1 or pulses.is_empty():
		return
	var center := center_list[0]
	var slam_center: Vector3 = boss.get("slam_center")
	var styles_ok := view_of(center) != null and int(view_of(center).get("style")) == int(art.style_for(&"boss_slam"))
	for pulse in pulses:
		styles_ok = styles_ok and view_of(pulse) != null and int(view_of(pulse).get("style")) == int(art.style_for(&"boss_pulse"))
		styles_ok = styles_ok and absf(Vector2(pulse.global_position.x - slam_center.x, pulse.global_position.z - slam_center.z).length() - 5.5) < 0.01
	check(styles_ok, "the centre is lava-large, the six pulses lava-small on the 5.5 m ring")
	var stagger := (pulses[0].get("definition") as HazardDefinition).warning_seconds - (center.get("definition") as HazardDefinition).warning_seconds
	check(absf(stagger - 0.6) < 0.001 and absf(float(pulses[0].get("age")) - float(center.get("age"))) < 0.001,
		"the pulses erupt as the 0.6 s second beat")
	check(int(ga.sfx_counts.get(&"boss_slam_windup", 0)) == 1, "one windup cue")
	# Freeze: a paused tree must not move any art.
	paused = true
	var frozen_time := float(center.get("phase_time"))
	var frozen_stage := int(view_of(center).get("fill_stage"))
	await frames(12)
	check(is_equal_approx(float(center.get("phase_time")), frozen_time) and int(view_of(center).get("fill_stage")) == frozen_stage,
		"pause freezes the hazard clock and its art")
	paused = false
	var all_targets: Array[Node3D] = [center]
	all_targets.append_array(pulses)
	var max_hidden := 0
	var ring_touch := 0
	var inner_touch := 0
	var center_active_seen := false
	var pulses_active_seen := false
	var same_step := true
	for index in range(400):
		var center_active := is_instance_valid(center) and bool(center.call("can_infect"))
		var active_pulses := 0
		for pulse in pulses:
			if is_instance_valid(pulse) and bool(pulse.call("can_infect")):
				active_pulses += 1
		if active_pulses > 0 and active_pulses < pulses.size():
			same_step = false
		if center_active and not center_active_seen:
			center_active_seen = true
			check(int(view_of(center).get("column_frame")) >= art.FRAME_ERUPT, "the centre column is up on its first active frame")
		if center_active:
			var inner := slam_center + Vector3(2.0, 0.0, 0.0)
			inner.y = arena.player.global_position.y
			if arena.hazards.find_touching(inner) != null:
				inner_touch += 1
		if active_pulses == pulses.size():
			pulses_active_seen = true
		for step in range(24):
			var angle := TAU * float(step) / 24.0
			var probe := slam_center + Vector3(cos(angle), 0.0, sin(angle)) * SAFE_RING
			probe.y = arena.player.global_position.y
			if arena.hazards.find_touching(probe) != null:
				ring_touch += 1
		var live: Array[Node3D] = []
		for hazard in all_targets:
			if is_instance_valid(hazard) and hazard.is_inside_tree():
				live.append(hazard)
		max_hidden = maxi(max_hidden, ring_hidden(live, slam_center))
		if live.is_empty():
			break
		await process_frame
	check(center_active_seen and inner_touch > 0, "the centre hurts on its whole floor while ACTIVE (%d)" % inner_touch)
	check(pulses_active_seen and same_step, "all six pulses turn ACTIVE in the same field step")
	check(ring_touch == 0, "the 3.6 m safe ring never touches (%d)" % ring_touch)
	check(max_hidden == 0, "no column, vent or the ground behind it covers the safe ring (%d samples)" % max_hidden)
	check(int(ga.sfx_counts.get(&"boss_slam", 0)) == 1, "exactly ONE boss_slam cue (the boss's; the hazard adds none)")
	check(int(ga.sfx_counts.get(&"boss_pulse", 0)) == 1, "six simultaneous pulses -> ONE boss_pulse cue (%d)" % int(ga.sfx_counts.get(&"boss_pulse", 0)))
	# Boss death during the next windup: every pending marker is evicted and no
	# eruption cue follows.
	# RECOVERY (or already APPROACH) -> APPROACH, then force the next windup.
	await wait_state(boss, S_APPROACH, 600)
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 3.0)
	boss.set("cooldown_remaining", 0.0)
	var again: bool = await wait_state(boss, S_WINDUP, 600)
	await frames(2)
	var pending := hazards_of(arena, &"boss_slam")
	pending.append_array(hazards_of(arena, &"boss_pulse"))
	check(again and pending.size() == 7, "a second slam windup is marked (%d)" % pending.size())
	var slam_before := int(ga.sfx_counts.get(&"boss_slam", 0))
	var pulse_before := int(ga.sfx_counts.get(&"boss_pulse", 0))
	boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
	await frames(2)
	var evicted_ok := true
	for hazard in pending:
		if is_instance_valid(hazard) and hazard.is_inside_tree():
			var view := view_of(hazard)
			evicted_ok = evicted_ok and bool(hazard.get("evicted")) and not bool(hazard.call("can_infect")) \
				and int(view.get("column_frame")) == -1 and int(view.get("fill_layer")) == art.LAYER_FILL_FADE
	check(evicted_ok, "the boss death evicts the pending slam: harmless, cooled, no column ever rises")
	await physics(150)
	check(hazards_of(arena, &"boss_slam").is_empty() and hazards_of(arena, &"boss_pulse").is_empty(), "every marker is cleaned up")
	check(int(ga.sfx_counts.get(&"boss_slam", 0)) == slam_before and int(ga.sfx_counts.get(&"boss_pulse", 0)) == pulse_before,
		"no stale eruption cue after the eviction")
	ga.stop_all_sfx()


# ---------------------------------------------------------------- bloated --

func _test_bloated() -> void:
	begin("bloated")
	var arena: Node = await make_arena(5151)
	var hero: Node3D = arena.player
	var bloated := load(BLOATED_PATH) as EnemyDefinition
	var bodies: Array[Node3D] = []
	for index in range(7):
		var angle := TAU * float(index) / 7.0
		var body: Node3D = arena.director.spawn_definition(bloated, {"xp_reward": 0},
			hero.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 6.0)
		if body != null:
			body.set("screen_check_override", 1)
			bodies.append(body)
	await physics(3)
	ga.reset_stats()
	var cues_before := int(arena.hazards.get("activation_cues"))
	for body in bodies:
		if is_instance_valid(body) and not bool(body.get("is_dead")):
			body.take_attributed_hit(float(body.get("health")) + 1.0, DamageSource.PROJECTILE)
		await physics_frame
	await frames(2)
	var puddles := hazards_of(arena, &"infectious_puddle")
	var live := 0
	var styled := true
	for puddle in puddles:
		if bool(puddle.call("is_live")):
			live += 1
		styled = styled and view_of(puddle) != null and int(view_of(puddle).get("style")) == int(art.style_for(&"infectious_puddle"))
	check(bodies.size() == 7 and live == 6, "seven real deaths -> six live puddles (cap 6, %d)" % live)
	check(int(arena.hazards.get("hazards_evicted")) >= 1, "the oldest puddle was evicted")
	check(styled, "every death puddle uses the pixel poison look")
	check(int(ga.sfx_counts.get(&"bloated_death", 0)) >= 1, "the death burst is heard")
	# Into ACTIVE, then measure the ambient cadence near the player.
	var waited := 0
	while int(arena.hazards.get("activation_cues")) - cues_before < 6 and waited < 240:
		waited += 1
		await physics_frame
	var hisses := int(ga.sfx_counts.get(&"puddle_hiss", 0))
	check(hisses >= 1 and hisses <= 6, "puddle_hiss on activation, at most one per puddle (%d)" % hisses)
	var ambient_before := int(arena.hazards.get("ambient_cues"))
	var synced_before := int(arena.hazards.get("ambient_pops_synced"))
	var bubble_before := int(ga.sfx_counts.get(&"puddle_bubble", 0))
	# Run time on the arena's own clock (also valid under --fixed-fps).
	var started_at := float(arena.elapsed_time)
	await physics(210)
	var seconds := float(arena.elapsed_time) - started_at
	var ambient := int(arena.hazards.get("ambient_cues")) - ambient_before
	var synced := int(arena.hazards.get("ambient_pops_synced")) - synced_before
	var bubble_plays := int(ga.sfx_counts.get(&"puddle_bubble", 0)) - bubble_before
	print("info: ambient window %.2f s cues=%d accepted=%d" % [seconds, ambient, synced])
	check(ambient >= 1 and ambient <= ceili(seconds / 1.6) + 1, "ONE field-wide ambient cue per 1.6 s (%d in %.1f s)" % [ambient, seconds])
	check(synced == bubble_plays and synced <= ambient, "one featured pop per ACCEPTED cue, no phantom audio (%d / %d)" % [synced, bubble_plays])
	var featured := 0
	var visible_bubbles := 0
	for puddle in hazards_of(arena, &"infectious_puddle"):
		var view := view_of(puddle)
		featured += int(view.get("featured_pops"))
		visible_bubbles += visible_count(view.get("bubbles"))
	check(featured >= synced, "the accepted cues reached a live puddle view (%d)" % featured)
	check(visible_bubbles >= 1, "decorative bubbles are visible (%d) while only the ambient cue sounds" % visible_bubbles)
	# Pause freeze with live bubbles.
	paused = true
	var snapshot := []
	for puddle in hazards_of(arena, &"infectious_puddle"):
		for sprite: Sprite3D in view_of(puddle).get("bubbles"):
			snapshot.append([sprite.visible, sprite.frame, sprite.position])
	var ambient_frozen := int(arena.hazards.get("ambient_cues"))
	await frames(30)
	var after := []
	for puddle in hazards_of(arena, &"infectious_puddle"):
		for sprite: Sprite3D in view_of(puddle).get("bubbles"):
			after.append([sprite.visible, sprite.frame, sprite.position])
	check(after == snapshot and int(arena.hazards.get("ambient_cues")) == ambient_frozen, "pause freezes bubbles and the ambient cue")
	paused = false
	ga.stop_all_sfx()
