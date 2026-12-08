extends Node3D

# ---------------------------------------------------------------------------
# HazardPixelView: the pixel-art presentation of ONE target hazard (Plague
# Slam lava columns, Bloated poison puddle). A child of the hazard node
# (scripts/hazards/infectious_puddle.gd), created once in its _build_visual()
# and freed with it. Presentation only: it never decides contact, timing,
# caps or audio.
#
# TIME
# This node has NO _process, timer, tween or shader TIME. The hazard calls
# apply() from its own advance()/evict(), which only HazardField.advance()
# drives while the run is PLAYING. Every frame index and pose is a pure
# function of (phase, phase_time, age), so pause/upgrade/result screens
# freeze it, and a long frame or an eviction shows the correct LATER frame
# immediately (there is no animation state that could lag behind).
#
# PHASE -> LOOK (12 frames per second from the hazard's own clock)
#   WARNING  ground: dark plate in 5 discrete growth stages + blinking COMPLETE
#            rim on the real radius. Lava: no column; a low crust mound from
#            half the warning and 3 bulge frames in the last 0.25 s. Poison:
#            no bubbles.
#   ACTIVE   the FIRST active frame is already unmistakably dangerous: the
#            whole disc turns molten/toxic, the rim turns hot, the lava column
#            stands at FULL height (eruption frames, then a 3-frame hold loop),
#            the slam's floor vents spurt, the poison bubbles are mid-cycle.
#   FADING   the floor immediately switches to its cooled/dull texture, the
#            rim steps down twice and disappears; the column plays its 5
#            collapse frames spread over the real fade time (an eviction's
#            short fade simply skips frames); vents drop their last splash;
#            bubbles sink. A hazard evicted while still WARNING never shows
#            a column or bubbles.
#   DONE     everything hidden (the field frees the node).
#
# PLACEMENT (fixed camera yaw, see scenes/run/arena.tscn: +X right, +Z toward
# the camera)
#   boss_slam   the 2.4 m main geyser stands at MAIN_COLUMN_OFFSET (scaled by
#               radius / 3 m), front-right of the slam centre: the slam centre
#               IS the planted boss, which would hide a column at the centre.
#               Boss silhouette (dune_abomination.gd, s = 1, facing the player
#               / camera): body and hump to |x| 1.0 m, the hanging club arms to
#               |x| ~1.78 m between y 0.25..2.4 m and z ~0..0.75 m - all of it
#               nearer the orthographic camera (55 deg pitch, depth =
#               0.82 y + 0.57 z) than a billboard standing ~1 m in front. The
#               old (1.45, 0.95) anchor put the stem right behind the club.
#               At (2.0, 1.45) the stem axis is 0.22 m right of the club edge
#               and its foot 0.7 m further toward the camera, so the column
#               reads in front of / beside the boss with depth testing ON.
#               Footprint (1.1 m wide frame + the ground it hides, 2.42 m /
#               0.819 = 2.96 m deep): corners (2.55, 1.45) and (2.55, -1.51)
#               lie at 2.93 m / 2.96 m, inside the 3.0 m DISC (not only the
#               3.2 m contact reach), so the 3.6 m safe ring stays visible.
#               Five 0.55 m floor vents stand at 60 % of the radius.
#   boss_pulse  one 1.1 m column at the disc centre.
#   puddle      BUBBLE_COUNT bubbles at deterministic spots inside 0.54 x radius
#               (and at least 0.5 m inside the edge).
# BUDGET: at most 2 ground planes + 1 column + SPLASH_COUNT vents (lava) or
# BUBBLE_COUNT bubbles (poison) per hazard; built once, never re-created.
#
# AMBIENT POP (audio-visual coupling without phantom audio)
# HazardField calls mark_ambient_pop() only after GameAudio ACCEPTED its one
# field-wide puddle_bubble cue (play_sfx() returned true). Two bubbles of that
# puddle then pop at FEATURED_POP_SECONDS, the two bloops of the cue. A
# throttled/dropped request marks nothing; decorative bubbles never request
# audio themselves.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/hazards/hazard_pixel_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

# Mirrors infectious_puddle.gd Phase (checked by the regression test).
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1
const PHASE_FADING := 2

const FPS := 12.0
const WARNING_BLINK_HZ := 8.0
const WARNING_BLINK_ON := 0.55
const BULGE_SECONDS := 0.25
const MOUND_FROM_PROGRESS := 0.5
const LAVA_FILL_FPS := 6.0
const POISON_FILL_FPS := 4.0
const SPRITE_LIFT := 0.02
const SPLASH_COUNT := 5
const SPLASH_RADIUS_SHARE := 0.6
const SPLASH_ANGLES_DEG := [100.0, 160.0, 215.0, 270.0, 325.0]
# Splash frame per ACTIVE step (index offset by vent so they never march).
const SPLASH_ACTIVE_CYCLE := [1, 2, 0]
const SPLASH_FALL_FRAME := 3
const SPLASH_FADE_UNTIL := 0.4
# Camera-facing/right of the boss silhouette; see PLACEMENT for the footprint.
const MAIN_COLUMN_OFFSET := Vector3(2.0, 0.0, 1.45)
const MAIN_COLUMN_REFERENCE_RADIUS := 3.0
const BUBBLE_COUNT := 3
const BUBBLE_PERIODS := [1.35, 1.6, 1.9]
const BUBBLE_OFFSETS := [0.0, 0.55, 1.05]
const BUBBLE_MAX_SHARE := 0.54
const BUBBLE_EDGE_CLEARANCE := 0.5
# [start seconds, frame]; -1 = hidden (the rest of the period).
const BUBBLE_TIMELINE := [[0.0, 0], [0.125, 1], [0.25, 2], [0.5, 3], [0.75, 4], [0.8333, 5], [0.9167, 6],
	[1.0833, -1]]
const BUBBLE_SINK_UNTIL := 0.45
# The two audible bloops of SoundBank puddle_bubble start at these offsets.
const FEATURED_POP_SECONDS := [0.0, 0.16]
const FEATURED_POP_TIMELINES := [
	[[0.0, 4], [0.0833, 5], [0.1667, 6], [0.3333, -1]],
	[[0.0, 2], [0.16, 4], [0.24, 5], [0.32, 6], [0.4833, -1]],
]

var style: int = Art.Style.NONE
var radius: float = 1.0
var fill: MeshInstance3D
var rim: MeshInstance3D
var column: Sprite3D
var splashes: Array[Sprite3D] = []
var bubbles: Array[Sprite3D] = []
# Diagnostics for tests and the visual fixture (never read by gameplay).
var fill_layer: int = -1
var fill_stage: int = -1
var rim_layer: int = -1
var rim_stage: int = -1
var column_frame: int = -1
var featured_pops: int = 0
var seen_active := false

var _seed: int = 0
var _pop_age: float = -1.0
var _bubble_variant: Array[int] = []


func setup(definition: HazardDefinition, seed_value: int) -> void:
	# Call once before add_child(). Builds the bounded child set.
	style = Art.style_for(definition.id)
	radius = definition.radius
	_seed = seed_value
	var cells := Art.cells_for(radius)
	var plane := SharedGeometry.plane(Vector2.ONE * float(cells) * Art.CELL_SIZE)
	fill = _make_ground("PixelFill", plane, Art.FILL_LIFT)
	rim = _make_ground("PixelRim", plane, Art.RIM_LIFT)
	if Art.is_lava(style):
		column = _make_sprite("LavaColumn", Art.column_texture(style), Art.COLUMN_FRAMES, 1,
			Art.column_frame_size(style))
		column.position = column_anchor() + Vector3(0.0, SPRITE_LIFT, 0.0)
		if style == Art.Style.LAVA_LARGE:
			for index in range(SPLASH_COUNT):
				var vent := _make_sprite("LavaVent%d" % index, Art.splash_texture(), Art.SPLASH_FRAMES, 1, Art.SPLASH_SIZE)
				var angle := deg_to_rad(float(SPLASH_ANGLES_DEG[index]))
				var distance := radius * SPLASH_RADIUS_SHARE
				vent.position = Vector3(cos(angle) * distance, SPRITE_LIFT, sin(angle) * distance)
				splashes.append(vent)
	elif style == Art.Style.POISON:
		for index in range(BUBBLE_COUNT):
			var bubble := _make_sprite("PoisonBubble%d" % index, Art.bubble_texture(), Art.BUBBLE_FRAMES,
				Art.BUBBLE_WIDTHS.size(), Art.BUBBLE_SIZE)
			bubble.position = bubble_spot(index, 0)
			bubbles.append(bubble)
			_bubble_variant.append(index % Art.BUBBLE_WIDTHS.size())


func column_anchor() -> Vector3:
	# Foot point of the lava column (see PLACEMENT).
	if style == Art.Style.LAVA_LARGE:
		return MAIN_COLUMN_OFFSET * (radius / MAIN_COLUMN_REFERENCE_RADIUS)
	return Vector3.ZERO


func bubble_spot(index: int, cycle: int) -> Vector3:
	# Deterministic bubble position of one cycle, always well inside the disc.
	var value := _mix(index, cycle, _seed)
	var angle := float(value % 3600) / 3600.0 * TAU
	var share := float(int(value / 3600.0) % 1000) / 1000.0
	var distance := minf(radius * (0.12 + (BUBBLE_MAX_SHARE - 0.12) * share),
		maxf(0.0, radius - BUBBLE_EDGE_CLEARANCE))
	return Vector3(cos(angle) * distance, SPRITE_LIFT, sin(angle) * distance)


func apply(phase: int, phase_time: float, age: float, warning_seconds: float, fade_seconds: float,
		evicted: bool) -> void:
	# The ONLY entry point that changes the look (see TIME).
	match phase:
		PHASE_WARNING:
			var progress := clampf(phase_time / maxf(warning_seconds, 0.001), 0.0, 1.0)
			_set_fill(Art.LAYER_FILL_WARN, mini(Art.WARN_STAGES - 1, floori(progress * float(Art.WARN_STAGES))))
			var bright := fmod(phase_time * WARNING_BLINK_HZ, 1.0) < WARNING_BLINK_ON
			_set_rim(Art.LAYER_RIM_WARN, 0 if bright else 1)
			_set_column(_warning_column_frame(progress, warning_seconds - phase_time))
			_hide_all(splashes)
			_hide_all(bubbles)
		PHASE_ACTIVE:
			seen_active = true
			var step := floori(phase_time * FPS)
			if Art.is_lava(style):
				_set_fill(Art.LAYER_FILL_ACTIVE, floori(phase_time * LAVA_FILL_FPS) % Art.ACTIVE_FRAMES)
			else:
				_set_fill(Art.LAYER_FILL_ACTIVE, floori(phase_time * POISON_FILL_FPS) % Art.ACTIVE_FRAMES)
			_set_rim(Art.LAYER_RIM_HOT, 0)
			if step <= 1:
				_set_column(Art.FRAME_ERUPT + step)
			else:
				_set_column(Art.FRAME_HOLD + (step - 2) % Art.HOLD_FRAMES)
			for index in range(splashes.size()):
				_show_frame(splashes[index], int(SPLASH_ACTIVE_CYCLE[posmod(step + index * 2, SPLASH_ACTIVE_CYCLE.size())]))
			_update_bubbles(phase_time, age)
		PHASE_FADING:
			if not evicted:
				# A natural fade always followed a real ACTIVE phase (a long
				# frame may have skipped drawing it).
				seen_active = true
			var done := clampf(phase_time / maxf(fade_seconds, 0.001), 0.0, 1.0)
			_set_fill(Art.LAYER_FILL_FADE, 0)
			if done < 1.0 / 3.0:
				_set_rim(Art.LAYER_RIM_COOL, 0)
			elif done < 2.0 / 3.0:
				_set_rim(Art.LAYER_RIM_COOL, 1)
			else:
				_hide_rim()
			if seen_active:
				_set_column(Art.FRAME_COLLAPSE + mini(Art.COLLAPSE_FRAMES - 1, floori(done * float(Art.COLLAPSE_FRAMES))))
			else:
				_set_column(-1)
			for vent in splashes:
				if seen_active and done < SPLASH_FADE_UNTIL:
					_show_frame(vent, SPLASH_FALL_FRAME)
				else:
					vent.visible = false
			for index in range(bubbles.size()):
				if seen_active and done < BUBBLE_SINK_UNTIL:
					_show_frame(bubbles[index], _bubble_variant[index] * Art.BUBBLE_FRAMES + Art.BUBBLE_SINK)
				else:
					bubbles[index].visible = false
		_:
			fill.visible = false
			_hide_rim()
			_set_column(-1)
			_hide_all(splashes)
			_hide_all(bubbles)


func mark_ambient_pop(age: float) -> void:
	# See AMBIENT POP. Only meaningful for an ACTIVE poison puddle.
	if style != Art.Style.POISON or bubbles.is_empty():
		return
	_pop_age = age
	featured_pops += 1


func upright_nodes() -> Array[Sprite3D]:
	# Every upright billboard of this hazard (tests / visual fixture).
	var result: Array[Sprite3D] = []
	if column != null:
		result.append(column)
	result.append_array(splashes)
	result.append_array(bubbles)
	return result


# ---------------------------------------------------------------- private --

func _warning_column_frame(progress: float, left: float) -> int:
	if column == null:
		return -1
	if left <= BULGE_SECONDS:
		return Art.FRAME_BULGE + clampi(2 - floori(left * FPS), 0, 2)
	if progress >= MOUND_FROM_PROGRESS:
		return Art.FRAME_BULGE
	return -1


func _update_bubbles(active_time: float, age: float) -> void:
	for index in range(bubbles.size()):
		var sprite := bubbles[index]
		var period := float(BUBBLE_PERIODS[index])
		var local_time := active_time + float(BUBBLE_OFFSETS[index])
		var cycle := floori(local_time / period)
		var frame_index := _timeline_frame(BUBBLE_TIMELINE, local_time - float(cycle) * period)
		if _pop_age >= 0.0 and index < FEATURED_POP_TIMELINES.size():
			var timeline: Array = FEATURED_POP_TIMELINES[index]
			var since := age - _pop_age
			if since >= 0.0 and since < float((timeline[timeline.size() - 1] as Array)[0]):
				frame_index = _timeline_frame(timeline, since)
		var variant := posmod(index + cycle, Art.BUBBLE_WIDTHS.size())
		_bubble_variant[index] = variant
		sprite.position = bubble_spot(index, cycle)
		if frame_index < 0:
			sprite.visible = false
		else:
			_show_frame(sprite, variant * Art.BUBBLE_FRAMES + frame_index)


static func _timeline_frame(timeline: Array, local_time: float) -> int:
	var frame_index := -1
	for entry: Array in timeline:
		if local_time >= float(entry[0]):
			frame_index = int(entry[1])
	return frame_index


func _set_fill(layer: int, stage: int) -> void:
	fill.visible = true
	if layer == fill_layer and stage == fill_stage:
		return
	fill_layer = layer
	fill_stage = stage
	fill.material_override = Art.ground_material(style, layer, stage, radius)


func _set_rim(layer: int, stage: int) -> void:
	rim.visible = true
	if layer == rim_layer and stage == rim_stage:
		return
	rim_layer = layer
	rim_stage = stage
	rim.material_override = Art.ground_material(style, layer, stage, radius)


func _hide_rim() -> void:
	rim.visible = false
	rim_layer = -1
	rim_stage = -1


func _set_column(frame_index: int) -> void:
	column_frame = frame_index
	if column == null:
		return
	if frame_index < 0:
		column.visible = false
		return
	_show_frame(column, frame_index)


static func _show_frame(sprite: Sprite3D, frame_index: int) -> void:
	if sprite.frame != frame_index:
		sprite.frame = frame_index
	sprite.visible = true


static func _hide_all(sprites: Array[Sprite3D]) -> void:
	for sprite in sprites:
		sprite.visible = false


func _make_ground(node_name: String, plane: PlaneMesh, lift: float) -> MeshInstance3D:
	var ground := MeshInstance3D.new()
	ground.name = node_name
	ground.mesh = plane
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ground.position.y = lift
	ground.visible = false
	add_child(ground)
	return ground


func _make_sprite(node_name: String, texture: Texture2D, columns: int, rows: int, frame_size: Vector2i) -> Sprite3D:
	# Drop-style billboard: unshaded, alpha-cut (writes depth like the drops),
	# nearest, no shadow; the FOOT sits on the node origin (offset by half
	# the frame height), so the art stands on the ground at any camera angle.
	var sprite := Sprite3D.new()
	sprite.name = node_name
	sprite.texture = texture
	sprite.hframes = columns
	sprite.vframes = rows
	sprite.pixel_size = Art.PIXEL_SIZE
	sprite.centered = true
	sprite.offset = Vector2(0.0, float(frame_size.y) * 0.5)
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.shaded = false
	sprite.double_sided = true
	sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	sprite.alpha_scissor_threshold = 0.5
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false
	add_child(sprite)
	return sprite


static func _mix(a: int, b: int, c: int) -> int:
	var value := (a * 73856093) ^ (b * 19349663) ^ (c * 83492791)
	value = (value ^ (value >> 13)) * 1274126177
	return (value ^ (value >> 16)) & 0x7fffffff
