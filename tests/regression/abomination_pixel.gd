extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION PIXEL (abomination pixel-art pass) regression: the Dune Abomination's CHARGE lane,
# charge dust, BURROW / EMERGE chips and the GRAVE QUAKE piece views, driven
# by the REAL arena (scenes/run/arena.tscn), the real BossDirector / schedule
# (legitimate regular stage 1 and escalated stage 2 events), real physics ticks
# and the real HazardField. HEADLESS-SAFE: only CPU-side state is read (the
# uniforms the materials really hold, renderer records, MultiMesh counts); no
# GPU read-back, no dummy-renderer identity check.
#
#   art        atlas built once, alpha 0/1, <= 6 colours + a dark tinted
#              outline on every painted edge, no TIME identifier in the
#              comment-stripped shader code, no depth_test_disabled; the arc
#              CPU mirror agrees with HazardShape.contains_xz on a dense grid of
#              every planned piece (clipped too); lane cells contain the exact
#              rectangle; slab / fragment anchors are inside with clearance
#   identity   real stage-1 and stage-2 Abominations opt in; the real stage-3
#              Gravebound Pursuer, a director-style Thirsting Saint and an
#              Abomination script carrying the Saint's data keep the original
#              box lane; Pursuer BONES, lava / poison and a mis-styled /
#              mis-named shaped hazard never get a quake view; specialist pixel art untouched
#   charge     stage 1 and stage 2: exact committed rectangle from the FIRST
#              WINDUP tick at a continuous bearing, fill == state_time /
#              windup, no homing, COMMITTED during the real ATTACK, one stomp,
#              puffs ON the actual travelled polyline at the spacing, hidden at
#              RECOVERY and no mark afterwards; a wall stop (real StaticBody3D)
#   relocate   real far-away leash: sinking chips once at the real BURROW,
#              intangible as before, cleared at HIDDEN, rising chips once at
#              the director's emerge_at, one burrow / emerge cue each
#   quake      six pieces == the planned arcs, each with a view whose
#              uniforms ARE its shape, phase / frame from the FIELD clock (rings
#              differ at one instant), slabs only ACTIVE / natural FADING, gaps
#              and the gap corridor empty, unresolved guard, one strike per
#              ring, a rejected request builds nothing, eviction hides at once,
#              a puddle burst at the node cap never removes a quake piece
#   lifecycle  pause freezes, a long step ends records without catch-up,
#              clear_attack_presentation, result, death mid-charge, disabled
#   ab         two identical seeded runs, the second with every renderer
#              DETACHED: per-tick state / position / boss RNG state, attack /
#              piece / field / contact / hit / kill / quake-resolution
#              counters are identical; inside each run a test-owned
#              LockstepPump replaces the Arena's idle-frame clock (one real
#              advance_frame per physics step after the boss, hazard flush at
#              a fixed phase), audited and removed on every return path
#   stress     bounded budgets, overflow drops decoration only, the global RNG
#              untouched by renderer paths, materials per instance, far-origin
#              local bounds, per-instance isolation
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/abomination_pixel.gd
# (--max-fps 60 ONLY: keeps GameAudio's wall-clock min_interval in step with
# the physics ticks. Do NOT add --fixed-fps here: it disables real-time
# synchronization, so wall-clock throttles drop otherwise valid cues.)
# Prints "SECTION ...", "info:" lines and "ABOMINATION PIXEL checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section. All
# four persistence leases; the real settings / profile files are compared by
# SHA-256. The runner must also treat engine ERROR / SCRIPT ERROR lines as
# failures (a script cannot observe them).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/abomination_pixel_art.gd")
const Fx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const QuakeView := preload("res://scripts/presentation/abomination_quake_view.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const SpecialistFx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const ESCALATION_PATH := "res://data/bosses/dune_abomination_escalation.tres"
# The poison puddle is the Bloated's embedded death_hazard (no standalone file).
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM_PATH := "res://data/hazards/boss_slam.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const ABOMINATION_SCRIPT := "res://scripts/enemies/dune_abomination.gd"
const QUAKE_ID := &"abomination_quake"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# BossState values of scripts/enemies/dune_abomination.gd.
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_HIDDEN := 6
const BOUNDARY_TOLERANCE := 0.0002
# Minimum checks per section = the checks a passing run executes there
# (charge runs _run_charge twice: 2 x 8 + 5); counted from the source, no
# padding. A section that returns early is reported INCOMPLETE.
const SECTION_MINIMUMS := {"art": 11, "identity": 9, "charge": 21, "relocate": 9, "quake": 17, "lifecycle": 9, "ab": 9,
	"stress": 10}
# A/B trace windows (unchanged): charge samples 0..149, quake samples 150..409.
const AB_CHARGE_SAMPLES := 150
const AB_QUAKE_SAMPLES := 260


# A/B ONLY (tests/README.md, Abomination Pixel, "A/B clock"). The HazardField
# is advanced only from Arena._process (the IDLE frame, variable process delta)
# while the boss and the trace run on PHYSICS ticks; the quake's last ring and
# the boss's hold end at the same nominal 2.75 s, so the per-tick unresolved
# query depended on how idle frames interleaved with physics steps (CPU load).
# Inside _scenario ONLY, this test-owned node replaces that idle clock:
# Arena.set_process(false), then once per PHYSICS step, after every
# default-priority _physics_process (boss, player, Arena contact poll):
#   1. HazardField.flush_now(): the requests this step emitted (the boss's
#      quake pieces at WINDUP entry) are created NOW, before the field advances;
#   2. exactly what the disabled Arena._process would have done (secured ->
#      advance_secured, else the REAL advance_frame) with the PHYSICS delta;
#   3. HazardField.flush_now() again: requests emitted DURING the advance are
#      created before the next advance (the bounded queue's take_all empties it,
#      so the engine's still-queued deferred flush later finds nothing: no
#      duplicate creation).
# Pausable like the Arena itself. No production code or engine flag changes;
# it only audits (never corrects) what the clocks did.
class LockstepPump extends Node:
	const LATE_PRIORITY := 100000
	var arena: Node = null
	var field: Node = null
	var steps: int = 0
	var last_delta: float = 0.0
	# Distinct physics deltas seen (value -> steps).
	var deltas: Dictionary = {}
	var paused_steps: int = 0
	var arena_processing_steps: int = 0
	var secured_steps: int = 0
	# Hazards created by the pump's own flushes (before / after the advance).
	var pre_flush_created: int = 0
	var post_flush_created: int = 0
	# Hazards created BETWEEN two pump steps (by anything else).
	var foreign_created: int = 0
	# A piece whose age changed between two pump steps, or that was first seen
	# already aged: something other than the pump advanced the field.
	var foreign_advances: int = 0
	# A piece alive across one pump advance whose age did not grow by EXACTLY
	# that step's delta (0 or 2+ field advances in one pump step).
	var missed_advances: int = 0
	var piece_advances: int = 0
	# Pump steps that ended with a request still pending.
	var unflushed_steps: int = 0
	var _ages: Dictionary = {}
	var _created_at_end: int = -1

	func _init(target: Node) -> void:
		arena = target
		field = target.get("hazards")
		name = "AbLockstepPump"
		process_mode = Node.PROCESS_MODE_PAUSABLE
		process_physics_priority = LATE_PRIORITY

	func _physics_process(delta: float) -> void:
		if not is_instance_valid(arena) or not is_instance_valid(field):
			return
		steps += 1
		last_delta = delta
		deltas[delta] = int(deltas.get(delta, 0)) + 1
		if get_tree().paused:
			paused_steps += 1
		if arena.is_processing():
			arena_processing_steps += 1
		var created := int(field.get("hazards_created"))
		if _created_at_end >= 0 and created != _created_at_end:
			foreign_created += created - _created_at_end
		for piece: Node in _pieces():
			var id := piece.get_instance_id()
			var age := float(piece.get("age"))
			if (_ages.has(id) and age != float(_ages[id])) or (not _ages.has(id) and age != 0.0):
				foreign_advances += 1
		field.call("flush_now")
		pre_flush_created += int(field.get("hazards_created")) - created
		var before := {}
		for piece: Node in _pieces():
			before[piece.get_instance_id()] = float(piece.get("age"))
		var flow: Object = arena.get("flow")
		if flow != null and bool(flow.call("is_secured_phase")):
			secured_steps += 1
			arena.call("advance_secured", delta)
		else:
			arena.call("advance_frame", delta)
		for piece: Node in _pieces():
			var id := piece.get_instance_id()
			if before.has(id):
				if float(piece.get("age")) == float(before[id]) + delta:
					piece_advances += 1
				else:
					missed_advances += 1
		var mid := int(field.get("hazards_created"))
		field.call("flush_now")
		post_flush_created += int(field.get("hazards_created")) - mid
		if int(field.call("pending_count")) > 0:
			unflushed_steps += 1
		_ages.clear()
		for piece: Node in _pieces():
			_ages[piece.get_instance_id()] = float(piece.get("age"))
		_created_at_end = int(field.get("hazards_created"))

	func _pieces() -> Array[Node]:
		var result: Array[Node] = []
		for piece: Node in field.get_children():
			if not piece.is_queued_for_deletion():
				result.append(piece)
		return result

	func audit() -> Dictionary:
		# A snapshot (new dictionary); physics_frames lets the caller compare
		# pump steps with the engine's real physics steps over a span.
		return {"physics_frames": Engine.get_physics_frames(), "steps": steps, "paused_steps": paused_steps,
			"arena_processing_steps": arena_processing_steps, "secured_steps": secured_steps,
			"pre_flush_created": pre_flush_created, "post_flush_created": post_flush_created,
			"foreign_created": foreign_created, "foreign_advances": foreign_advances, "missed_advances": missed_advances,
			"piece_advances": piece_advances, "unflushed_steps": unflushed_steps,
			"hazards_created": int(field.get("hazards_created")) if is_instance_valid(field) else -1,
			"deltas": deltas.duplicate(), "mode": process_mode, "priority": process_physics_priority}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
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


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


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
	_test_art()
	await _test_identity()
	await _test_charge()
	await _test_relocate()
	await _test_quake()
	await _test_lifecycle()
	await _test_ab()
	await _test_stress()
	Fx.detach_new = false
	QuakeView.detach_new = false
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	for drain_step in range(5):
		OS.delay_msec(60)
		await process_frame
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
	print("ABOMINATION PIXEL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func make_arena(seed_value: int) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn_regular_stage(arena: Node, stage: int) -> Node3D:
	# The PURE schedule clock jumps to the stage's regular slot; the event then
	# starts, warns and spawns through the real BossDirector (configure_boss +
	# configure_stage_escalation in its spawn setup).
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = stage - 1
	schedule.first_boss_defeated = stage > 1
	var slot := 300.0 * float(stage)
	schedule.next_event_time = slot
	arena.elapsed_time = slot - 0.05
	arena.advance_frame(0.1)
	if not bosses.is_event_active() or int(bosses.current_stage) != stage:
		paused = false
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	return bosses.get_boss()


func ready_boss(arena: Node, stage: int) -> Node3D:
	var boss: Node3D = await spawn_regular_stage(arena, stage)
	if boss == null:
		return null
	await wait_state(boss, S_APPROACH, 400)
	return boss


func wait_state(boss: Node3D, wanted: int, max_ticks: int) -> bool:
	for index in range(max_ticks):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func fx_of(boss: Node3D) -> Fx:
	return boss.get("pixel_fx") as Fx if is_instance_valid(boss) else null


func place_player(arena: Node, boss: Node3D, distance: float, bearing_degrees: float) -> void:
	var hero: Node3D = arena.player
	var angle := deg_to_rad(bearing_degrees)
	var direction := Vector3(cos(angle), 0.0, sin(angle))
	hero.global_position = Vector3(boss.global_position.x, hero.global_position.y, boss.global_position.z) + direction * distance


func force_pattern(arena: Node, boss: Node3D, distance: float, bearing_degrees: float, quake: bool) -> bool:
	# Every real gate stays (range, cooldown, on-screen time, unresolved quake):
	# the player stands where only the wanted move fits (12 m: only the charge),
	# or the boss's own skip rule makes the quake due at the next legal choice.
	place_player(arena, boss, distance, bearing_degrees)
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	# Aligns the on-screen clock to its threshold so the decision is taken at
	# this exact distance (no drift while the boss walks); the gate still runs.
	boss.set("visible_time", (boss.get("boss") as BossDefinition).min_visible_seconds)
	if quake:
		boss.set("quake_skips", 99)
	if not await wait_state(boss, S_WINDUP, 240):
		return false
	var pattern := boss.get("active_pattern") as BossAttackPattern
	if pattern == null:
		return false
	return int(pattern.kind) == (BossAttackPattern.Kind.QUAKE if quake else BossAttackPattern.Kind.CHARGE)


func quake_nodes(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		if (hazard.get("definition") as HazardDefinition).id == QUAKE_ID:
			result.append(hazard as Node3D)
	return result


func view_of(hazard: Node) -> QuakeView:
	return hazard.call("get_quake_view") as QuakeView if is_instance_valid(hazard) else null


func kill(boss: Node3D) -> void:
	if is_instance_valid(boss):
		boss.call("take_attributed_hit", float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)


func played(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func lane_matches(boss: Node3D, fx: Fx) -> bool:
	# The renderer's lane IS the boss's committed rectangle: start half a width
	# behind the snapshotted origin, get_lane_length() long, continuous yaw.
	var state := fx.lane_state()
	var half_width: float = boss.call("get_lane_half_width")
	var length: float = boss.call("get_lane_length")
	var origin: Vector3 = boss.get("aim_origin")
	var direction: Vector3 = boss.get("aim_direction")
	var center := origin - direction * half_width + direction * (length * 0.5)
	var placed: Transform3D = state["transform"]
	var forward := -placed.basis.z.normalized()
	return bool(state["visible"]) and is_equal_approx(float(state["half_width"]), half_width) \
		and is_equal_approx(float(state["length"]), length) and Vector2(placed.origin.x - center.x, placed.origin.z - center.z).length() < 0.001 \
		and forward.distance_to(direction) < 0.0005


func quantized_rgba8(colour: Color) -> Color:
	# The exact colour a FORMAT_RGBA8 image stores for `colour`.
	var probe := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	probe.set_pixel(0, 0, colour)
	return probe.get_pixel(0, 0)


func distance_to_polyline(point: Vector3, line: Array[Vector3]) -> float:
	var best := INF
	var flat := Vector2(point.x, point.z)
	for index in range(line.size() - 1):
		var a := Vector2(line[index].x, line[index].z)
		var b := Vector2(line[index + 1].x, line[index + 1].z)
		var ab := b - a
		var share := 0.0 if ab.length_squared() < 1.0e-12 else clampf((flat - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		best = minf(best, flat.distance_to(a + ab * share))
	if line.size() == 1:
		best = flat.distance_to(Vector2(line[0].x, line[0].z))
	return best


func near_boundary(piece: HazardShape, world: Vector2) -> bool:
	# Within BOUNDARY_TOLERANCE of a radius, an arc end or the clip rect.
	var offset := world - piece.anchor
	var radius := offset.length()
	if absf(radius - piece.inner_radius) < BOUNDARY_TOLERANCE or absf(radius - piece.outer_radius) < BOUNDARY_TOLERANCE:
		return true
	var into := fposmod(atan2(offset.y, offset.x) - piece.start_angle, TAU)
	if minf(absf(into - piece.sweep), minf(into, TAU - into)) * maxf(radius, 0.001) < BOUNDARY_TOLERANCE:
		return true
	if AreaBounds.is_bounded(piece.clip):
		var edges := [world.x - piece.clip.position.x, world.y - piece.clip.position.y, piece.clip.end.x - world.x,
			piece.clip.end.y - world.y]
		for edge: float in edges:
			if absf(edge) < BOUNDARY_TOLERANCE:
				return true
	return false


func mirror_mismatches(piece: HazardShape, step_size: float) -> Vector2i:
	# Dense grid (offset so it never sits on the arc lattice) over the band's
	# whole bounding box plus one metre: (mismatches, inside samples).
	var reach := piece.outer_radius + 1.0
	var mismatches := 0
	var inside := 0
	var bounds := Art.arc_bounds(piece)
	var x := -reach + 0.0371
	while x <= reach:
		var z := -reach + 0.0193
		while z <= reach:
			var local_point := Vector2(x, z)
			var world := piece.anchor + local_point
			var model := piece.contains_xz(world)
			if model:
				inside += 1
				if not bounds.has_point(local_point):
					mismatches += 1
			if model != Art.arc_inside(local_point, piece) and not near_boundary(piece, world):
				mismatches += 1
			z += step_size
		x += step_size
	return Vector2i(mismatches, inside)


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	Art.prewarm()
	var builds := Art.atlas_builds
	Art.atlas_texture()
	Art.upright_quad()
	check(builds == 1 and Art.atlas_builds == 1 and Art.cell_count() == 35,
		"the atlas is built once and holds 35 cells (puff 4, stomp 3, sink 5, rise 5, slab 3x5, fragment 3)")
	var binary := true
	var small := true
	var outlined := true
	var tinted := true
	for kind: int in [Art.Kind.PUFF, Art.Kind.STOMP, Art.Kind.SINK, Art.Kind.RISE, Art.Kind.SLAB, Art.Kind.FRAGMENT]:
		var outline: Color = (Art.colors_for(kind) as Array)[Art.K_OUTLINE]
		if outline.get_luminance() > 0.25 or (outline.r < 0.01 and outline.g < 0.01 and outline.b < 0.01):
			tinted = false
		# The atlas is FORMAT_RGBA8: the expected outline is the palette colour
		# quantized through that same format, then compared EXACTLY.
		var outline_texel := quantized_rgba8(outline)
		for variant in range(Art.variant_count(kind)):
			for frame_index in range(Art.frame_count(kind)):
				var image := Art.cell_image(kind, variant, frame_index)
				if image == null or image.get_format() != Image.FORMAT_RGBA8:
					binary = false
					continue
				var colours := {}
				for y in range(image.get_height()):
					for x in range(image.get_width()):
						var texel := image.get_pixel(x, y)
						if texel.a != 0.0 and texel.a != 1.0:
							binary = false
						if texel.a == 0.0:
							continue
						colours[texel.to_html(false)] = true
						var edge := x == 0 or y == 0 or x == image.get_width() - 1 or y == image.get_height() - 1
						for offset: Vector2i in GunArt.NEIGHBOURS:
							var nx := x + offset.x
							var ny := y + offset.y
							if nx >= 0 and ny >= 0 and nx < image.get_width() and ny < image.get_height() and image.get_pixel(nx, ny).a == 0.0:
								edge = true
						if edge and (texel.r != outline_texel.r or texel.g != outline_texel.g or texel.b != outline_texel.b):
							outlined = false
				if colours.size() > 6:
					small = false
	check(binary, "every cell is RGBA8 and every atlas texel is alpha 0 or 1 (alpha scissor, no soft edge)")
	check(small, "every cell uses at most 6 colours")
	check(outlined and tinted, "every painted edge texel is the family's dark TINTED outline (never pure black)")
	var no_time := true
	var no_global_depth := true
	for code: String in [Art.GROUND_SHADER_CODE, GunArt.SHADER_CODE]:
		var stripped := RegEx.create_from_string("(?s)/\\*.*?\\*/").sub(code, "", true)
		stripped = RegEx.create_from_string("//[^\\n]*").sub(stripped, "", true)
		if RegEx.create_from_string("\\bTIME\\b").search(stripped) != null:
			no_time = false
		if stripped.contains("depth_test_disabled"):
			no_global_depth = false
	check(no_time, "no shader reads TIME (comments stripped): frames come from gameplay clocks")
	check(no_global_depth and (Art.upright_material().shader.code as String).contains("ALPHA_SCISSOR_THRESHOLD"),
		"no depth_test_disabled anywhere; the upright atlas uses alpha scissor (depth-correct)")
	# The arc CPU mirror IS the model (open desert and a wall-clipped plan).
	var tune := (load(ESCALATION_PATH) as AbominationEscalation).sanitized()
	var open_plan := tune.plan_quake(Vector2(3.3, -1.7), 0.61, Rect2())
	var clipped_plan := tune.plan_quake(Vector2(3.3, -1.7), 0.61, Rect2(Vector2(-3.0, -6.0), Vector2(14.0, 9.0)))
	var mismatches := 0
	var inside := 0
	for piece: HazardShape in open_plan + clipped_plan:
		var result := mirror_mismatches(piece, 0.13)
		mismatches += result.x
		inside += result.y
	print("info: arc mirror samples inside=%d mismatches=%d" % [inside, mismatches])
	check(open_plan.size() == 6 and clipped_plan.size() == 6 and mismatches == 0 and inside > 1000,
		"the arc mirror and the plane bounds agree with HazardShape.contains_xz on every sample of 12 pieces")
	# Lane cover: every point of the exact rectangle lies on a drawn cell, and
	# no drawn cell lies beyond 0.05 m across / 0.1 m past the far end.
	var covered := true
	var bounded := true
	for half_width: float in [1.6, 1.33, 0.97]:
		for length: float in [16.2, 9.73]:
			for step_index in range(41):
				var along := length * float(step_index) / 40.0
				for side in range(21):
					var across := -half_width + 2.0 * half_width * float(side) / 20.0
					if not Art.lane_point_covered(across, along, half_width, length):
						covered = false
			var columns := Art.lane_columns(half_width)
			if float(columns) * Art.CELL_SIZE * 0.5 > half_width + 0.05 + 0.00001:
				bounded = false
			if not Art.covered_lane(Vector2i(0, floori((length - 0.0001) / Art.CELL_SIZE)), half_width, length) \
					or Art.covered_lane(Vector2i(0, ceili(length / Art.CELL_SIZE) + 1), half_width, length):
				bounded = false
	check(covered, "the lane cells contain every point of the exact committed rectangle")
	check(bounded, "the lane cells exceed the rectangle by <= 0.05 m across and < 0.1 m past the end")
	# Slab / fragment anchors: inside with clearance, bounded, deterministic.
	var anchors_ok := true
	var deterministic := true
	for piece: HazardShape in open_plan + clipped_plan:
		var view := QuakeView.new()
		view.setup(piece)
		var twin := QuakeView.new()
		twin.setup(piece)
		if view.slab_points() != twin.slab_points() or view.fragment_points() != twin.fragment_points():
			deterministic = false
		if view.slab_points().size() > QuakeView.MAX_SLABS or view.fragment_points().size() > QuakeView.MAX_FRAGMENTS:
			anchors_ok = false
		for foot: Vector2 in view.slab_points() + view.fragment_points():
			for probe: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				var radial := foot.normalized()
				var tangent := Vector2(-radial.y, radial.x)
				var offset := (radial * probe.x + tangent * probe.y) * (QuakeView.SLAB_FOOT_CLEAR - 0.001)
				if not piece.contains_xz(piece.anchor + foot + offset):
					anchors_ok = false
		view.free()
		twin.free()
	check(anchors_ok, "every slab / fragment foot is inside its band with SLAB_FOOT_CLEAR to every edge, within budget")
	check(deterministic, "anchors are a pure function of the piece (no RNG)")


# --------------------------------------------------------------- identity --

func _test_identity() -> void:
	begin("identity")
	# One fresh arena per real event (a boss kill may open reward flow).
	var arena: Node = await make_arena(5151)
	var plain: Node3D = await ready_boss(arena, 1)
	check(plain != null and String((plain.get_script() as Script).resource_path) == ABOMINATION_SCRIPT
		and not bool(plain.call("is_escalated")) and fx_of(plain) != null and bool(plain.call("pixel_identity_ok")),
		"a real REGULAR stage-1 Abomination (not escalated) opts in")
	if plain != null:
		check(plain.get("lane") == fx_of(plain).lane_node() and plain.get("lane_fill") == null and plain.get("lane_material") == null,
			"its lane IS the pixel slot (no box lane, no fill box)")
		check(fx_of(plain).is_in_group(Fx.GROUP) and fx_of(plain).top_level and fx_of(plain).lane_phase() == Art.PHASE_HIDDEN,
			"the renderer is a top-level grouped child with its lane hidden at rest")
	arena = await make_arena(5152)
	var escalated: Node3D = await ready_boss(arena, 2)
	check(escalated != null and bool(escalated.call("is_escalated")) and fx_of(escalated) != null,
		"a real REGULAR stage-2 escalated Abomination opts in too (never gated on escalation)")
	arena = await make_arena(5153)
	var pursuer: Node3D = await spawn_regular_stage(arena, 3)
	print("info: regular stage 3 boss script = %s" % (String((pursuer.get_script() as Script).resource_path) if pursuer != null else "none"))
	check(pursuer != null and String((pursuer.get_script() as Script).resource_path) != ABOMINATION_SCRIPT
		and pursuer.get("pixel_fx") == null and (pursuer.get("lane") as MeshInstance3D).mesh is BoxMesh
		and pursuer.get("lane_fill") != null, "the real stage-3 Gravebound Pursuer (extends it) keeps the original box lane")
	# Director-style construction (the SpawnDirector "setup" hook the BossDirector
	# uses): the Thirsting Saint, and the Abomination script carrying the Saint's
	# data (id identity refused).
	var saint_definition := load(SAINT_BOSS) as BossDefinition
	var abomination_definition := load(ABOMINATION_BOSS) as BossDefinition
	var saint: Node3D = arena.director.spawn_definition(saint_definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", saint_definition, 2)},
		arena.player.global_position + Vector3(9.0, 0.0, 0.0))
	# Saint pixel-art pass (intentional, topology only): the director-style Saint now owns
	# its OWN SaintPixelFx lane instead of the box lane; it still never gets the
	# Abomination renderer this suite covers.
	check(saint != null and saint.get("pixel_fx") == null and saint.get("saint_fx") != null
		and saint.get("lane") == (saint.get("saint_fx") as Node).call("lane_node") and saint.get("lane_fill") == null,
		"the Thirsting Saint never gets the Abomination renderer (its own Saint pixel lane)")
	var disguised: Node3D = arena.director.spawn_definition(abomination_definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", saint_definition, 2)},
		arena.player.global_position + Vector3(-9.0, 0.0, 0.0))
	check(disguised != null and disguised.get("pixel_fx") == null and not bool(disguised.call("pixel_identity_ok")),
		"the Abomination script with another boss's data is refused (id identity)")
	for node: Node3D in [saint, disguised]:
		if is_instance_valid(node):
			node.queue_free()
	await frames(2)
	# Shaped / disc hazards that are NOT the quake keep their own looks.
	var field: Node3D = arena.hazards
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var slam := load(SLAM_PATH) as HazardDefinition
	var bones := HazardShape.arc(Vector2(40.0, 40.0), 3.0, 4.0, 0.3, 2.0)
	bones.style = HazardShape.Style.BONES
	var wrong_style := HazardShape.arc(Vector2(48.0, 40.0), 3.0, 4.0, 0.3, 2.0)
	var quake_def := HazardDefinition.new()
	quake_def.id = QUAKE_ID
	var styled := HazardShape.arc(Vector2(56.0, 40.0), 3.0, 4.0, 0.3, 2.0)
	styled.style = HazardShape.Style.QUAKE
	field.request_hazard(puddle, Vector3(30.0, 0.0, 30.0))
	field.request_hazard(slam, Vector3(36.0, 0.0, 30.0))
	field.request_hazard(puddle, bones.anchor3(), 0, bones)
	field.request_hazard(quake_def, wrong_style.anchor3(), 0, wrong_style)
	field.request_hazard(slam, styled.anchor3(), 0, styled)
	field.call("flush_now")
	var others_plain := true
	for hazard: Node in field.get_children():
		if hazard.call("get_quake_view") != null:
			others_plain = false
	var children := field.get_children()
	check(others_plain and children.size() == 5 and children[0].call("get_pixel_view") != null
		and children[1].call("get_pixel_view") != null and children[2].get_node_or_null("ShapeFill") != null
		and children[3].get_node_or_null("ShapeFill") != null and children[4].get_node_or_null("ShapeFill") != null,
		"poison / lava keep their pixel views; BONES, a quake id without QUAKE style and a QUAKE style without the id keep HazardShape meshes")
	field.call("clear_all")
	var jackal: Node3D = arena.director.spawn_definition(load(JACKAL) as EnemyDefinition, {}, arena.player.global_position + Vector3(6.0, 0.0, 0.0))
	check(jackal != null and jackal.get("pixel_fx") is SpecialistFx and not (jackal.get("pixel_fx") as Node).is_in_group(Fx.GROUP),
		"an E1 Jackal keeps its own specialist renderer (not in the Abomination group)")
	if is_instance_valid(jackal):
		jackal.queue_free()
	await frames(2)


# ----------------------------------------------------------------- charge --

func _run_charge(arena: Node, boss: Node3D, stage_label: String, bearing: float) -> void:
	var fx := fx_of(boss)
	var hero: Node3D = arena.player
	var started := await force_pattern(arena, boss, 12.0, bearing, false)
	check(started and fx != null and lane_matches(boss, fx) and fx.lane_phase() == Art.PHASE_WARNING,
		"%s: the exact committed rectangle at %.0f deg is drawn from the FIRST WINDUP tick" % [stage_label, bearing])
	if not started or fx == null:
		return
	var windup: float = boss.get("windup_seconds")
	var origin: Vector3 = boss.get("aim_origin")
	var direction: Vector3 = boss.get("aim_direction")
	var yaw_degrees := rad_to_deg(atan2(direction.z, direction.x))
	var octant_snapped := fposmod(yaw_degrees + 0.01, 45.0) < 0.02
	print("info: %s requested bearing %.2f deg, snapshot %.3f deg" % [stage_label, bearing, yaw_degrees])
	check(not octant_snapped and absf(wrapf(yaw_degrees - bearing, -180.0, 180.0)) < 3.0,
		"%s: the lane yaw is the continuous snapshot bearing (no octant snapping)" % stage_label)
	await physics(int(windup * 30.0))
	var expected_fill := clampf(float(boss.get("state_time")) / windup, 0.0, 1.0)
	check(int(boss.get("state")) == S_WINDUP and absf(float(fx.lane_state()["progress"]) - expected_fill) < 0.0001,
		"%s: the fill IS state_time / windup (%.3f)" % [stage_label, expected_fill])
	# No homing: the player walks sideways; aim and lane stay put.
	hero.global_position += direction.cross(Vector3.UP) * 3.0
	await physics(2)
	check(lane_matches(boss, fx) and (boss.get("aim_origin") as Vector3) == origin and (boss.get("aim_direction") as Vector3) == direction,
		"%s: the player moving never moves the snapshot or the lane" % stage_label)
	var stomps_before := int(fx.spawned[Fx.Effect.STOMP])
	var polyline: Array[Vector3] = []
	await wait_state(boss, S_ATTACK, 120)
	# physics_frame resumes BEFORE the nodes step: the boss has already made
	# its first sprint step from the origin.
	polyline.append(origin)
	polyline.append(boss.global_position)
	check(fx.lane_phase() == Art.PHASE_COMMITTED and int(fx.spawned[Fx.Effect.STOMP]) == stomps_before + 1 and fx.travel_open(),
		"%s: the REAL ATTACK lights the full lane and leaves ONE entry stomp" % stage_label)
	for tick in range(240):
		if int(boss.get("state")) != S_ATTACK:
			break
		await physics_frame
		polyline.append(boss.global_position)
	check(int(boss.get("state")) == S_RECOVERY and fx.lane_phase() == Art.PHASE_HIDDEN and not fx.travel_open(),
		"%s: RECOVERY hides the lane and closes the travel" % stage_label)
	var travelled := 0.0
	for index in range(polyline.size() - 1):
		travelled += Vector2(polyline[index + 1].x - polyline[index].x, polyline[index + 1].z - polyline[index].z).length()
	var puffs: Array[Vector3] = []
	for record: Dictionary in fx.records():
		if int(record["effect"]) == Fx.Effect.PUFF:
			puffs.append(record["point"] as Vector3)
	var on_line := true
	for point in puffs:
		if distance_to_polyline(point, polyline) > 0.001:
			on_line = false
	var expected_marks := mini(Fx.MARKS_PER_TRAVEL, floori(travelled / Fx.PUFF_SPACING + 0.5))
	print("info: %s charge travelled=%.2f m (nominal %.2f) marks=%d live puffs=%d" % [stage_label, travelled,
		float(boss.call("get_charge_distance")), fx.travel_marks(), puffs.size()])
	check(on_line and fx.travel_marks() == expected_marks and puffs.size() <= fx.travel_marks(),
		"%s: every puff lies ON the actual travelled polyline at the spacing (%d marks over %.2f m)" % [stage_label,
		fx.travel_marks(), travelled])
	var spawned_after := int(fx.spawned[Fx.Effect.PUFF])
	await physics(30)
	check(int(fx.spawned[Fx.Effect.PUFF]) == spawned_after and fx.live_count(Fx.Effect.PUFF) <= puffs.size(),
		"%s: no new mark after RECOVERY; the remnants only age out" % stage_label)


func _test_charge() -> void:
	begin("charge")
	var arena: Node = await make_arena(6262)
	var plain: Node3D = await ready_boss(arena, 1)
	check(plain != null, "a real stage-1 boss is ready")
	if plain != null:
		await _run_charge(arena, plain, "stage 1", 37.0)
	arena = await make_arena(6263)
	var escalated: Node3D = await ready_boss(arena, 2)
	check(escalated != null and bool(escalated.call("is_escalated")), "a real stage-2 escalated boss is ready")
	if escalated == null:
		return
	await _run_charge(arena, escalated, "stage 2", -118.5)
	# Wall stop: a real static wall across the next lane.
	await wait_state(escalated, S_APPROACH, 240)
	var fx := fx_of(escalated)
	var hits_before := int(arena.run_state.hits_taken)
	var bearing := 12.0
	var direction := Vector3(cos(deg_to_rad(bearing)), 0.0, sin(deg_to_rad(bearing)))
	var wall := StaticBody3D.new()
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 4.0, 8.0)
	shape_node.shape = box
	wall.add_child(shape_node)
	wall.collision_layer = 1
	arena.add_child(wall)
	var wall_at := escalated.global_position + direction * 4.5
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(-direction.z, direction.x)), wall_at + Vector3.UP * 2.0)
	var started := await force_pattern(arena, escalated, 12.0, bearing, false)
	check(started, "the boss commits a charge into the wall")
	if started:
		var origin: Vector3 = escalated.get("aim_origin")
		await wait_state(escalated, S_RECOVERY, 300)
		var reach := Vector2(escalated.global_position.x - origin.x, escalated.global_position.z - origin.z).length()
		var beyond := false
		for record: Dictionary in fx.records():
			var point: Vector3 = record["point"]
			if (point - origin).dot(direction) > reach + 0.001:
				beyond = true
		check(reach < 4.5 and float(escalated.get("charge_travelled")) <= float(escalated.call("get_charge_distance")) + 0.001
			and not beyond, "the wall stops the sprint early (%.2f m) and no mark lies past the real stop" % reach)
	check(int(arena.run_state.hits_taken) == hits_before, "the presentation adds no hit (hits_taken unchanged)")
	wall.queue_free()
	kill(escalated)
	await physics(60)


# --------------------------------------------------------------- relocate --

func _test_relocate() -> void:
	begin("relocate")
	var arena: Node = await make_arena(7373)
	var boss: Node3D = await ready_boss(arena, 1)
	check(boss != null and fx_of(boss) != null, "a real boss with its renderer")
	if boss == null:
		return
	var fx := fx_of(boss)
	ga.reset_stats()
	var sinks := int(fx.spawned[Fx.Effect.SINK])
	var rises := int(fx.spawned[Fx.Effect.RISE])
	# The real leash: far away for relocate_seconds.
	place_player(arena, boss, 48.0, 200.0)
	var burrowed := await wait_state(boss, S_BURROW, 400)
	check(burrowed and int(fx.spawned[Fx.Effect.SINK]) == sinks + 1 and fx.live_count(Fx.Effect.SINK) == 1
		and fx.live_count(Fx.Effect.PUFF) == 0 and fx.lane_phase() == Art.PHASE_HIDDEN,
		"the real BURROW entry leaves exactly one sinking-chip record (charge marks gone)")
	var follow: Dictionary = fx.records()[0] if fx.live_count() > 0 else {}
	check(bool(follow.get("follow", false)) and not bool(boss.call("can_take_damage")) and not bool(boss.call("is_hit_layer_enabled")),
		"the chips follow the real body; it is intangible exactly as before")
	await wait_state(boss, S_HIDDEN, 120)
	check(fx.live_count() == 0 and fx.drawn_instances == 0, "HIDDEN clears every chip at once")
	check(played(&"boss_burrow") == 1 and played(&"boss_emerge") == 0, "one boss_burrow at the real burrow, no emerge yet")
	var emerged := await wait_state(boss, S_EMERGE, 600)
	var records := fx.records()
	check(emerged and int(fx.spawned[Fx.Effect.RISE]) == rises + 1 and records.size() == 1
		and int(records[0]["effect"]) == Fx.Effect.RISE, "the director's emerge_at shows ONE rising-chip record")
	check(played(&"boss_emerge") == 1 and int(arena.bosses.relocations_completed) >= 1,
		"one boss_emerge from the boss itself; the director handoff completed")
	await physics(2)
	var hero: Node3D = arena.player
	check(Vector2(boss.global_position.x - hero.global_position.x, boss.global_position.z - hero.global_position.z).length() < 30.0
		and fx.drawn_instances <= 1, "the boss re-emerged near the player; the chips draw at its real position")
	await wait_state(boss, S_APPROACH, 200)
	check(int(boss.get("emergences")) == 2, "two real emergences (arrival + relocation)")
	kill(boss)
	await physics(30)


# ------------------------------------------------------------------ quake --

func _test_quake() -> void:
	begin("quake")
	var arena: Node = await make_arena(8484)
	var boss: Node3D = await ready_boss(arena, 2)
	check(boss != null and bool(boss.call("is_escalated")), "a real escalated stage-2 boss")
	if boss == null:
		return
	ga.reset_stats()
	var started := await force_pattern(arena, boss, 8.0, 63.0, true)
	check(started, "the real Grave Quake started")
	if not started:
		return
	await physics(2)
	var pieces := quake_nodes(arena)
	var planned: Array = boss.call("get_quake_shapes")
	var exact := pieces.size() == 6
	for index in range(mini(pieces.size(), planned.size())):
		var view := view_of(pieces[index])
		var piece: HazardShape = pieces[index].get("shape")
		var plan: HazardShape = planned[index]
		var state := view.ground_state() if view != null else {}
		if view == null or not is_equal_approx(piece.inner_radius, plan.inner_radius) \
				or not is_equal_approx(float(state["inner"]), piece.inner_radius) or not is_equal_approx(float(state["outer"]), piece.outer_radius) \
				or not is_equal_approx(float(state["start"]), piece.start_angle) or not is_equal_approx(float(state["sweep"]), piece.sweep) \
				or not piece.anchor.is_equal_approx(plan.anchor):
			exact = false
	check(exact, "six quake pieces, each with a view whose uniforms ARE its HazardShape (== the planned arc)")
	var all_warning := true
	for hazard in pieces:
		var view := view_of(hazard)
		if view == null or not view.danger_visible() or view.ground_phase != Art.PHASE_WARNING or view.drawn_instances != 0:
			all_warning = false
	check(all_warning, "every piece shows its exact WARNING band from creation, no upright art yet")
	# Gaps: the corridor points on every ring and both gap bearings are outside
	# every band in the model AND in the drawn mirror.
	var center: Vector3 = boss.get("quake_center")
	var axis: float = boss.get("quake_gap_bearing")
	var tune: AbominationEscalation = boss.get("escalation_tune")
	var gap_clear := true
	for ring in range(tune.ring_count()):
		for gap_index in range(2):
			var bearing := axis + PI * float(gap_index)
			var half_chord := tune.gap_chord(ring) * 0.5 - 0.05
			for lateral: float in [-half_chord, 0.0, half_chord]:
				for radius: float in [tune.inner_radius(ring) + 0.02, float(tune.quake_radii[ring]), tune.outer_radius(ring) - 0.02]:
					var radial := Vector2(cos(bearing), sin(bearing))
					var world := Vector2(center.x, center.z) + radial * radius + Vector2(-radial.y, radial.x) * lateral
					for hazard in pieces:
						var piece: HazardShape = hazard.get("shape")
						if piece.contains_xz(world) or Art.arc_inside(world - piece.anchor, piece):
							gap_clear = false
	check(gap_clear, "the safe gaps (both bearings, every ring, across the gap chord) are outside every band and its drawing")
	check(bool(boss.call("quake_unresolved")) and bool(arena.hazards.call("has_unresolved_kind", QUAKE_ID, boss.get_instance_id())),
		"the boss's own unresolved guard (field clocks, bound to its identity) holds while the pieces are queued / live")
	# Field clock drives every view; rings differ at one instant.
	var consistent := true
	var mixed_phases := false
	var slabs_only_when_allowed := true
	var unresolved_at_exit := false
	for tick in range(300):
		var phases := {}
		for hazard in quake_nodes(arena):
			var view := view_of(hazard)
			var phase := int(hazard.get("phase"))
			var evicted := bool(hazard.get("evicted"))
			phases[phase] = true
			var expected := Art.PHASE_HIDDEN
			if phase == 0:
				expected = Art.PHASE_WARNING
			elif phase == 1:
				expected = Art.PHASE_ACTIVE
			elif phase == 2 and not evicted:
				expected = Art.PHASE_FADING
			if view.ground_phase != expected or view.danger_visible() != (phase < 2 and not evicted):
				consistent = false
			if phase == 0:
				var definition: HazardDefinition = hazard.get("definition")
				var stage := mini(Art.WARN_STAGES - 1, floori(clampf(float(hazard.get("phase_time")) / definition.warning_seconds, 0.0, 1.0)
					* float(Art.WARN_STAGES)))
				if view.ground_frame != stage:
					consistent = false
			if view.drawn_instances > 0 and phase == 0:
				slabs_only_when_allowed = false
		if phases.size() > 1:
			mixed_phases = true
		if int(boss.get("state")) == S_RECOVERY:
			unresolved_at_exit = bool(boss.call("quake_unresolved"))
			break
		await physics_frame
	check(consistent, "every view's phase / frame is its own hazard's FIELD clock (WARNING stage, ACTIVE, natural FADING)")
	check(mixed_phases, "rings show different phases at one instant (field clock, not the boss's attack clock)")
	check(slabs_only_when_allowed, "no upright slab or fragment while a piece is still a warning")
	check(int(boss.get("state")) == S_RECOVERY and not unresolved_at_exit,
		"the boss leaves ATTACK only once the field reports no unresolved piece")
	check(played(&"abomination_quake_tell") == 1 and played(&"abomination_quake_strike") == 3,
		"one tell and exactly one strike per ring (%d)" % played(&"abomination_quake_strike"))
	# Rejection: a closed field builds nothing.
	var field: Node3D = arena.hazards
	var count_before := field.get_child_count()
	var recipe: HazardDefinition = boss.get("quake_hazard_quiet")
	var extra: Array[HazardShape] = tune.plan_quake(Vector2(boss.global_position.x, boss.global_position.z) + Vector2(30.0, 0.0), 0.2, Rect2())
	field.set("accepting", false)
	var accepted := bool(field.call("request_hazard", recipe, extra[0].anchor3(), 0, extra[0]))
	field.call("flush_now")
	field.set("accepting", true)
	check(not accepted and field.get_child_count() == count_before, "a rejected quake request builds no node and no view")
	# Clean cap fixture: the real quake's bands may still be FADING naturally
	# (not live, so evict_kind rightly leaves them). Clear the field so only
	# the six new test pieces exist, captured as the eviction targets.
	field.call("clear_all")
	for piece: HazardShape in extra:
		field.call("request_hazard", recipe, piece.anchor3(), 0, piece)
	field.call("flush_now")
	var test_pieces := quake_nodes(arena)
	var fresh := test_pieces.size() == 6 and field.get_child_count() == 6
	for hazard in test_pieces:
		if not bool(hazard.call("is_live")) or bool(hazard.get("evicted")):
			fresh = false
	# Node cap: the six live quake pieces, then a burst of puddles (9 > the
	# puddle's own cap and > the 6 free node slots).
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var removed_before := int(field.get("hazards_removed_at_node_cap"))
	for index in range(9):
		field.call("request_hazard", puddle, boss.global_position + Vector3(-20.0 - 2.5 * float(index), 0.0, 5.0))
	field.call("flush_now")
	var live_quakes := 0
	var warnings_shown := true
	var survivors := true
	for hazard in test_pieces:
		if not is_instance_valid(hazard) or hazard.get_parent() != field:
			survivors = false
			continue
		if bool(hazard.call("is_live")):
			live_quakes += 1
			if not view_of(hazard).danger_visible():
				warnings_shown = false
	check(fresh and survivors and live_quakes == 6 and warnings_shown and field.get_child_count() <= 12
		and field.get_child_count() > 6 and int(field.get("hazards_removed_at_node_cap")) > removed_before,
		"a puddle burst at the 12-node cap never removes a priority-2 quake piece (%d live, %d nodes, %d removed at cap)"
		% [live_quakes, field.get_child_count(), int(field.get("hazards_removed_at_node_cap")) - removed_before])
	# Eviction (the owner's cleanup path): every ACTUALLY evicted view hidden at once.
	var evicted_count := int(field.call("evict_kind", QUAKE_ID))
	var hidden := evicted_count == 6 and test_pieces.size() == 6
	for hazard in test_pieces:
		if not is_instance_valid(hazard):
			hidden = false
			continue
		var view := view_of(hazard)
		if not bool(hazard.get("evicted")) or view == null or view.danger_visible() or view.ground_node().visible \
				or view.drawn_instances != 0 or not view.hidden_by_eviction:
			hidden = false
	check(hidden, "eviction hides ground, slabs and fragments of every evicted piece immediately (%d evicted)" % evicted_count)
	field.call("clear_all")
	await frames(2)
	check(quake_nodes(arena).is_empty(), "clear_all frees every piece with its view")
	# Wall clip through the director's bounds.
	var bounds := Rect2(Vector2(boss.global_position.x - 7.0, boss.global_position.z - 5.0), Vector2(14.0, 12.0))
	boss.call("set_arena_bounds", bounds)
	await wait_state(boss, S_APPROACH, 300)
	ga.reset_stats()
	var clipped := await force_pattern(arena, boss, 6.0, 20.0, true)
	await physics(2)
	var clip_ok := clipped and quake_nodes(arena).size() == 6
	for hazard in quake_nodes(arena):
		var piece: HazardShape = hazard.get("shape")
		var state := view_of(hazard).ground_state()
		var local_clip := Art.clip_local(piece)
		var stored: Vector4 = state["clip_rect"]
		if int(state["clipped"]) != 1 or not stored.is_equal_approx(Vector4(local_clip.position.x, local_clip.position.y,
				local_clip.end.x, local_clip.end.y)):
			clip_ok = false
		for sample in range(48):
			var angle := TAU * float(sample) / 48.0
			var radius := (piece.inner_radius + piece.outer_radius) * 0.5
			var world := piece.anchor + Vector2(cos(angle), sin(angle)) * radius
			if not AreaBounds.contains(bounds, Vector3(world.x, 0.0, world.y)) and Art.arc_inside(world - piece.anchor, piece):
				clip_ok = false
	check(clip_ok, "a bounded room clips every view exactly at the wall (uniform == the piece's clip rect)")
	boss.call("set_arena_bounds", Rect2())
	kill(boss)
	await physics(10)
	var after_death := true
	for hazard in quake_nodes(arena):
		if view_of(hazard).danger_visible():
			after_death = false
	check(after_death, "the boss's death (director eviction) leaves no quake warning drawn")
	await physics(60)


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await make_arena(9595)
	var boss: Node3D = await ready_boss(arena, 1)
	check(boss != null, "a real boss")
	if boss == null:
		return
	var fx := fx_of(boss)
	var started := await force_pattern(arena, boss, 12.0, 151.0, false)
	await wait_state(boss, S_ATTACK, 120)
	await physics(8)
	check(started and fx.live_count() > 0, "a live charge with records")
	var ages := fx.records()
	var clock_before := fx.clock()
	paused = true
	await frames(20)
	check(fx.records() == ages and fx.clock() == clock_before, "a paused tree freezes every record and the renderer clock")
	paused = false
	var spawned_before: Dictionary = fx.spawned.duplicate()
	fx.advance(5.0)
	check(fx.live_count() == 0 and fx.spawned == spawned_before, "a long step ends stale records without catch-up or new marks")
	await physics(4)
	arena.combat.clear_attack_presentation()
	check(fx.lane_phase() == Art.PHASE_HIDDEN and fx.live_count() == 0 and not fx.travel_open(),
		"clear_attack_presentation (result / travel / finale) clears lane, marks and travel")
	await wait_state(boss, S_APPROACH, 300)
	started = await force_pattern(arena, boss, 12.0, 151.0, false)
	await wait_state(boss, S_ATTACK, 120)
	await physics(4)
	kill(boss)
	check(fx.lane_phase() == Art.PHASE_HIDDEN and fx.live_count() == 0 and int(boss.get("state")) == 7,
		"a death mid-charge clears everything at once")
	await physics(10)
	arena = await make_arena(9596)
	var next: Node3D = await ready_boss(arena, 2)
	check(next != null, "a second real boss")
	if next == null:
		return
	var next_fx := fx_of(next)
	started = await force_pattern(arena, next, 12.0, 21.0, false)
	await physics(3)
	next.process_mode = Node.PROCESS_MODE_DISABLED
	check(started and next_fx.lane_phase() == Art.PHASE_HIDDEN and next_fx.live_count() == 0,
		"PROCESS_MODE_DISABLED (secured finale) clears the renderer")
	next.process_mode = Node.PROCESS_MODE_INHERIT
	await wait_state(next, S_APPROACH, 400)
	started = await force_pattern(arena, next, 8.0, 21.0, true)
	await physics(3)
	arena.finish_run(false, &"hit")
	await frames(6)
	var drawn := false
	for hazard in quake_nodes(arena):
		if view_of(hazard).danger_visible():
			drawn = true
	check(started and next_fx.lane_phase() == Art.PHASE_HIDDEN and next_fx.live_count() == 0 and not drawn,
		"the run result clears the boss renderer and its quake warnings")
	paused = false


# --------------------------------------------------------------------- ab --

func _scenario(detach: bool) -> Dictionary:
	# One seeded scripted fight: a charge, then a quake, recorded per tick.
	# CLOCK: from right after make_arena until this function returns, the
	# Arena's idle _process is off and LockstepPump advances the real run loop
	# once per physics step (see LockstepPump; tests/README.md "A/B clock").
	# The boss is spawned after the pump is installed. Every return path below
	# removes the pump and restores the Arena's processing (_remove_pump).
	Fx.detach_new = detach
	QuakeView.detach_new = detach
	seed(424242)
	var arena: Node = await make_arena(1313)
	var was_processing := arena.is_processing()
	arena.set_process(false)
	var pump := LockstepPump.new(arena)
	root.add_child(pump)
	var boss: Node3D = await ready_boss(arena, 2)
	var trace: Array = []
	# Per sample, next to (never inside) the trace: [engine physics frame,
	# pump steps, Arena.elapsed_time]; all read at the same physics_frame.
	var clock: Array = []
	if boss == null:
		var aborted := _remove_pump(arena, pump, was_processing)
		Fx.detach_new = false
		QuakeView.detach_new = false
		return {"trace": trace, "clock": clock, "counters": [], "drew": false, "span": {}, "pump": aborted}
	var rng: RandomNumberGenerator = boss.get("behavior_rng")
	await force_pattern(arena, boss, 12.0, 33.0, false)
	var span_start := pump.audit()
	var requested_start := int(boss.get("quake_pieces_requested"))
	for tick in range(AB_CHARGE_SAMPLES):
		trace.append([int(boss.get("state")), boss.global_position.snapped(Vector3.ONE * 0.0001), rng.state])
		clock.append([Engine.get_physics_frames(), pump.steps, float(arena.get("elapsed_time"))])
		await physics_frame
	await wait_state(boss, S_APPROACH, 300)
	await force_pattern(arena, boss, 8.0, 33.0, true)
	for tick in range(AB_QUAKE_SAMPLES):
		trace.append([int(boss.get("state")), boss.global_position.snapped(Vector3.ONE * 0.0001), rng.state,
			arena.hazards.call("has_unresolved_kind", QUAKE_ID)])
		clock.append([Engine.get_physics_frames(), pump.steps, float(arena.get("elapsed_time"))])
		await physics_frame
	var span_end := pump.audit()
	var span := {"start": span_start, "end": span_end,
		"quake_requested": int(boss.get("quake_pieces_requested")) - requested_start}
	var field: Node3D = arena.hazards
	# The boss's resolution waits / grace expiries and the field's stale
	# activations are exactly the values a field-clock phase shift would move.
	var counters := [boss.get("attacks_by_id"), int(boss.get("quake_pieces_requested")), int(boss.get("windups_started")),
		int(field.get("hazards_created")), int(field.get("hazards_evicted")), int(field.get("activation_cues")),
		int(arena.combat.immune_contacts), int(arena.combat.hazard_hits), int(arena.run_state.hits_taken),
		int(arena.run_state.hits_ignored), int(boss.get("quake_resolution_waits")), int(boss.get("quake_grace_expiries")),
		int(field.get("stale_activation_skips"))]
	var defeated := [0]
	boss.connect(&"defeated", func(_enemy: Node) -> void: defeated[0] = int(defeated[0]) + 1)
	kill(boss)
	await physics(4)
	counters.append(int(defeated[0]))
	counters.append(int(boss.get("state")))
	var fx := fx_of(boss)
	var drew := fx != null and fx.lane_shows > 0
	var removed := _remove_pump(arena, pump, was_processing)
	Fx.detach_new = false
	QuakeView.detach_new = false
	return {"trace": trace, "clock": clock, "counters": counters, "drew": drew, "span": span, "pump": removed}


func _pump_nodes() -> int:
	var count := 0
	for node: Node in root.find_children("*", "", true, false):
		if node is LockstepPump:
			count += 1
	return count


func _remove_pump(arena: Node, pump: LockstepPump, was_processing: bool) -> Dictionary:
	# Frees the pump at once (no deferred free, no extra frame) and restores
	# the Arena's own _process; reports what it really found afterwards.
	var life: Dictionary = pump.audit() if is_instance_valid(pump) else {}
	if is_instance_valid(pump):
		if pump.get_parent() != null:
			pump.get_parent().remove_child(pump)
		pump.free()
	if is_instance_valid(arena):
		arena.set_process(was_processing)
	return {"life": life, "was_processing": was_processing, "freed": not is_instance_valid(pump),
		"processing_after": is_instance_valid(arena) and arena.is_processing(), "leftover": _pump_nodes()}


func _span_delta(run: Dictionary, key: String) -> int:
	var span: Dictionary = run.get("span", {})
	if not span.has("start") or not span.has("end"):
		return -1
	return int((span["end"] as Dictionary)[key]) - int((span["start"] as Dictionary)[key])


func _pump_clock_problem(run: Dictionary) -> String:
	# "" when the pump really was the run loop's only clock: one pump step and
	# one advance_frame (elapsed_time += delta, exact) per real physics step
	# across every sample of both windows, as many pump steps as physics steps
	# over the whole span (gap included), one fixed physics delta, never while
	# paused, never with Arena._process enabled.
	var clock: Array = run.get("clock", [])
	var life: Dictionary = (run.get("pump", {}) as Dictionary).get("life", {})
	if clock.size() != AB_CHARGE_SAMPLES + AB_QUAKE_SAMPLES or life.is_empty():
		return "clock samples %d, pump audit %s" % [clock.size(), str(not life.is_empty())]
	var deltas: Dictionary = life["deltas"]
	if deltas.size() != 1:
		return "pump saw %d distinct deltas %s" % [deltas.size(), str(deltas.keys())]
	var delta: float = deltas.keys()[0]
	if absf(delta - 1.0 / float(Engine.physics_ticks_per_second)) > 1.0e-9:
		return "pump delta %.12f is not one physics step" % delta
	if int(life["paused_steps"]) != 0 or int(life["arena_processing_steps"]) != 0:
		return "pump stepped %d times while paused, %d times with Arena._process on" % [int(life["paused_steps"]),
			int(life["arena_processing_steps"])]
	if int(life["mode"]) != Node.PROCESS_MODE_PAUSABLE or int(life["priority"]) != LockstepPump.LATE_PRIORITY:
		return "pump mode %d / priority %d" % [int(life["mode"]), int(life["priority"])]
	for index in range(1, clock.size()):
		if index == AB_CHARGE_SAMPLES:
			continue
		var previous: Array = clock[index - 1]
		var current: Array = clock[index]
		if int(current[0]) - int(previous[0]) != 1 or int(current[1]) - int(previous[1]) != 1 \
				or float(current[2]) != float(previous[2]) + delta:
			return "sample %d: physics +%d, pump +%d, elapsed %.9f -> %.9f" % [index, int(current[0]) - int(previous[0]),
				int(current[1]) - int(previous[1]), float(previous[2]), float(current[2])]
	var physics_span := int(clock[clock.size() - 1][0]) - int(clock[0][0])
	var pump_span := int(clock[clock.size() - 1][1]) - int(clock[0][1])
	if physics_span != pump_span or _span_delta(run, "steps") != _span_delta(run, "physics_frames"):
		return "pump steps %d / %d vs physics steps %d / %d over the span" % [pump_span, _span_delta(run, "steps"),
			physics_span, _span_delta(run, "physics_frames")]
	return ""


func _pump_field_problem(run: Dictionary) -> String:
	# "" when, over the span, the field advanced exactly once per pump step and
	# nowhere else: no piece aged between pump steps or was first seen aged, every
	# piece alive across a pump advance aged by exactly that delta (not 0, not
	# twice), the queue was empty at the end of every pump step, and real quake
	# pieces were observed (not vacuous).
	var problems: Array[String] = []
	for key: String in ["foreign_advances", "missed_advances", "unflushed_steps", "secured_steps"]:
		if _span_delta(run, key) != 0:
			problems.append("%s=%d" % [key, _span_delta(run, key)])
	var life: Dictionary = (run.get("pump", {}) as Dictionary).get("life", {})
	if life.is_empty() or int(life["foreign_advances"]) != 0:
		problems.append("lifetime foreign_advances=%s" % str(life.get("foreign_advances", "?")))
	if _span_delta(run, "piece_advances") <= 0:
		problems.append("no piece advance observed (%d)" % _span_delta(run, "piece_advances"))
	return ", ".join(problems)


func _pump_creation_problem(run: Dictionary) -> String:
	# "" when every hazard created over the span came from the pump's flushes
	# (none between pump steps), and the boss's quake requests were created by
	# the pre-advance flush of the step that emitted them.
	var span: Dictionary = run.get("span", {})
	var requested := int(span.get("quake_requested", -1))
	var pre := _span_delta(run, "pre_flush_created")
	var post := _span_delta(run, "post_flush_created")
	var foreign := _span_delta(run, "foreign_created")
	var created := _span_delta(run, "hazards_created")
	if requested <= 0 or foreign != 0 or pre + post != created or pre < requested:
		return "quake requested %d, created %d = pre-advance %d + post-advance %d, between steps %d" % [requested, created,
			pre, post, foreign]
	return ""


func _pump_restore_problem(run: Dictionary) -> String:
	var removed: Dictionary = run.get("pump", {})
	if removed.is_empty():
		return "no pump report"
	if not bool(removed["was_processing"]) or not bool(removed["processing_after"]) or not bool(removed["freed"]) \
			or int(removed["leftover"]) != 0:
		return "Arena processing before %s after %s, pump freed %s, pump nodes left %d" % [str(removed["was_processing"]),
			str(removed["processing_after"]), str(removed["freed"]), int(removed["leftover"])]
	return ""


func _both(problem_a: String, problem_b: String) -> String:
	if problem_a == "" and problem_b == "":
		return "ok"
	return "drawn: %s | detached: %s" % [problem_a if problem_a != "" else "ok", problem_b if problem_b != "" else "ok"]


func _test_ab() -> void:
	begin("ab")
	var drawn: Dictionary = await _scenario(false)
	var detached: Dictionary = await _scenario(true)
	var trace_a: Array = drawn["trace"]
	var trace_b: Array = detached["trace"]
	check(trace_a.size() > 300 and trace_a.size() == trace_b.size(), "both runs recorded the same number of ticks (%d)" % trace_a.size())
	var first_diff := -1
	for index in range(mini(trace_a.size(), trace_b.size())):
		if trace_a[index] != trace_b[index]:
			first_diff = index
			break
	check(first_diff < 0, "per-tick state, position, boss RNG state and unresolved query are identical (first diff %d)" % first_diff)
	check(drawn["counters"] == detached["counters"], "attack / piece / field / contact / hit / kill counters are identical %s vs %s"
		% [str(drawn["counters"]), str(detached["counters"])])
	check(bool(drawn["drew"]) and not bool(detached["drew"]), "the first run really drew, the second really was detached")
	# Clock guards: the renderer must be the ONLY difference between the runs.
	var clock_report := _both(_pump_clock_problem(drawn), _pump_clock_problem(detached))
	check(clock_report == "ok", "both runs: one pump step and one real advance_frame per real physics step at one fixed physics delta, pausable, Arena._process off (%s)"
		% clock_report)
	var field_report := _both(_pump_field_problem(drawn), _pump_field_problem(detached))
	check(field_report == "ok", "both runs: the HazardField advanced exactly once per pump step and never elsewhere; no request left pending (%s)"
		% field_report)
	var creation_report := _both(_pump_creation_problem(drawn), _pump_creation_problem(detached))
	check(creation_report == "ok", "both runs: every hazard was created by the pump's flushes, the quake pieces before the advance of their own step (%s)"
		% creation_report)
	var elapsed_a: Array = []
	var elapsed_b: Array = []
	for sample: Array in drawn["clock"]:
		elapsed_a.append(sample[2])
	for sample: Array in detached["clock"]:
		elapsed_b.append(sample[2])
	var life_a: Dictionary = (drawn["pump"] as Dictionary).get("life", {})
	var life_b: Dictionary = (detached["pump"] as Dictionary).get("life", {})
	check(elapsed_a.size() == AB_CHARGE_SAMPLES + AB_QUAKE_SAMPLES and elapsed_a == elapsed_b
		and (life_a.get("deltas", {}) as Dictionary).keys() == (life_b.get("deltas", {}) as Dictionary).keys()
		and _span_delta(drawn, "steps") == _span_delta(detached, "steps")
		and _span_delta(drawn, "pre_flush_created") == _span_delta(detached, "pre_flush_created"),
		"both runs drove the IDENTICAL clock: per-sample elapsed_time, delta, span steps and pre-advance creations")
	var restore_report := _both(_pump_restore_problem(drawn), _pump_restore_problem(detached))
	check(restore_report == "ok" and _pump_nodes() == 0,
		"both runs: the pump was freed and the Arena's _process restored on return; no pump left (%s, now %d)"
		% [restore_report, _pump_nodes()])


# ----------------------------------------------------------------- stress --

func _test_stress() -> void:
	begin("stress")
	var arena: Node = await make_arena(2727)
	var boss: Node3D = await ready_boss(arena, 1)
	check(boss != null, "a real boss")
	if boss == null:
		return
	var fx := fx_of(boss)
	check(fx.view_node().multimesh.instance_count == Fx.MAX_UPRIGHT and Fx.MAX_UPRIGHT == 13
		and fx.view_node().multimesh.mesh == Art.upright_quad(), "one shared-quad MultiMesh of exactly 13 slots")
	seed(5151)
	var probe_a := randi()
	seed(5151)
	fx.begin_travel(boss.global_position)
	for index in range(400):
		fx.note_travel(boss.global_position + Vector3(0.25 * float(index), 0.0, 0.0), boss.global_position + Vector3(0.25 * float(index + 1), 0.0, 0.0))
	for index in range(20):
		fx.spawn_effect(Fx.Effect.STOMP, boss.global_position)
		fx.spawn_effect(Fx.Effect.RISE, boss.global_position, true)
	fx.refresh()
	check(fx.travel_marks() == Fx.MARKS_PER_TRAVEL and fx.live_count(Fx.Effect.PUFF) <= Fx.PUFF_BUDGET
		and fx.live_count(Fx.Effect.STOMP) == 1 and fx.live_count(Fx.Effect.RISE) == 1 and fx.drawn_instances <= Fx.MAX_UPRIGHT
		and int(fx.overflowed[Fx.Effect.STOMP]) > 0, "overflow drops only the oldest decoration; every budget holds")
	check(randi() == probe_a, "renderer paths never draw from the global RNG")
	fx.clear()
	# Per-instance isolation: a second director-style boss owns its own material.
	var definition := load(ABOMINATION_BOSS) as BossDefinition
	var twin: Node3D = arena.director.spawn_definition(definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", definition, 1)},
		arena.player.global_position + Vector3(-11.0, 0.0, 4.0))
	var twin_fx := fx_of(twin)
	check(twin_fx != null and twin_fx.lane_node().material_override != fx.lane_node().material_override
		and twin_fx.lane_node().mesh == fx.lane_node().mesh, "each boss owns its lane material on the one shared plane")
	if twin_fx != null:
		fx.show_lane(boss.global_position, Vector3(0.3, 0.0, 0.9), 1.6, 15.2, 0.07)
		fx.set_lane_progress(0.4)
		check(twin_fx.lane_phase() == Art.PHASE_HIDDEN and is_zero_approx(float(twin_fx.lane_state()["progress"])),
			"showing one boss's lane never touches its twin")
		fx.hide_lane()
		twin.queue_free()
	# Quake views: bounded instances, private materials, local bounds far away.
	var tune := (load(ESCALATION_PATH) as AbominationEscalation).sanitized()
	var made_before := Art.ground_materials_made
	var field: Node3D = arena.hazards
	var recipe := HazardDefinition.new()
	recipe.id = QUAKE_ID
	recipe.contact_margin = 0.0
	recipe.max_concurrent = 6
	recipe.cap_priority = 2
	recipe.warning_seconds = 0.6
	recipe.active_seconds = 0.5
	recipe.fade_seconds = 0.3
	var far_plan: Array[HazardShape] = tune.plan_quake(Vector2(2048.0, -2048.0), 1.1, Rect2())
	for piece: HazardShape in far_plan:
		field.call("request_hazard", recipe, piece.anchor3(), 0, piece)
	field.call("flush_now")
	var views: Array[QuakeView] = []
	for hazard in quake_nodes(arena):
		views.append(view_of(hazard))
	check(views.size() == 6 and Art.ground_materials_made == made_before + 6 and views[0].ground_node().material_override != views[1].ground_node().material_override,
		"six far pieces: one private ground material each, made once")
	var bounded := true
	for view in views:
		if view.view_node().multimesh.instance_count != QuakeView.MAX_UPRIGHT or view.slab_points().size() > QuakeView.MAX_SLABS:
			bounded = false
	check(bounded, "each piece: one MultiMesh of 12 slots, <= 6 slabs and <= 6 fragments")
	# One long field step: ring 0 fades naturally, ring 1 is ACTIVE, ring 2 warns.
	field.call("advance", 1.3)
	var local_ok := true
	for hazard in quake_nodes(arena):
		var view := view_of(hazard)
		var piece: HazardShape = hazard.get("shape")
		var box := view.view_node().custom_aabb
		var placed := view.ground_node().transform
		if view.drawn_instances > 0 and (box.size.length() > 2.0 * piece.outer_radius + 4.0 or box.position.length() > piece.outer_radius + 3.0):
			local_ok = false
		if placed.basis.get_scale().x > 2.0 * piece.outer_radius + 0.5 or placed.origin.length() > piece.outer_radius + 1.0 \
				or hazard.global_position.distance_to(piece.anchor3(hazard.global_position.y)) > 0.001:
			local_ok = false
	check(local_ok, "at (+2048, -2048) every bound is LOCAL to its piece (no origin-centred giant box)")
	var active_drawn := 0
	for view in views:
		if view.ground_phase == Art.PHASE_ACTIVE:
			active_drawn += view.drawn_instances
	check(active_drawn > 0 and active_drawn <= 6 * QuakeView.MAX_UPRIGHT, "active pieces draw a bounded number of slabs (%d)" % active_drawn)
	field.call("clear_all")
	kill(boss)
	await physics(30)
