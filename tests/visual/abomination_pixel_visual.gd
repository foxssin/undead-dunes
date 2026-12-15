extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION PIXEL visual fixture (abomination pixel-art pass): captures of the REAL arena,
# camera, render pipeline and a REAL Dune Abomination spawned by the real
# BossDirector (regular stage 1 / escalated stage 2 events) in its real phases,
# with its real Grave Quake pieces in the real HazardField. No mock art. The
# tree is PAUSED for every still; time advances only through production clocks:
#   step(n)   exactly n PLAYING iterations (the specialist / Reaper pixel CLOCK HANDSHAKE),
#             audited against the SUBJECT boss's renderer clock (its physics)
#             and Arena.elapsed_time (process). PRE-SUBJECT warmup (fresh arena
#             settle, far placement, before the boss exists) is audited
#             separately on Arena.elapsed_time; an operational step that could
#             not be measured fails check_clock.
# Before every PNG the boss's real state, its snapshot (aim origin / continuous
# direction / half width / length) or the quake pieces' real field phases are
# asserted, plus the phase each material REALLY holds.
#
# PIXEL PROOFS (real renderer only; logical points map into the PHYSICAL PNG
# through root.get_stretch_transform())
#   lane     SLOT-HIDDEN DIFFERENCE with the tree paused (frame A; reference R
#            with ONLY the lane node hidden; node restored, frame B re-captured;
#            unstable A != B pixels skipped). Rim cells must be CHANGED by the
#            lane and show the phase colour (WARNING danger red / COMMITTED hot);
#            no pixel of the plane's screen rectangle may change beyond the
#            documented cover bound (pixel centre -> ground ray, 1.5 px slack).
#   quake    the same per piece with ONLY that piece's ground node hidden; the
#            bound is the EXACT arc (contact margin 0): a changed pixel must map
#            to a ground point no farther outside the band / clip rect than the
#            1.5 px footprint slack. WARNING rims ash-green, ACTIVE rims hot
#            pale green, FADING cells harmless (no green, no red). Every gap
#            corridor sample is unchanged by every piece.
#   upright  every drawn instance of the boss renderer / quake views READ BACK
#            and decoded to its atlas cell; each opaque texel is tested only if
#            NOT depth-occluded (exact rays against every visible body part box
#            of every enemy, the player's billboard, the test wall, and nearer
#            read-back FX texels; equal depth = GPU tie, not asserted); >= 70 %
#            of visible texels and of the wanted kind's texels (>= 6) match.
#   UI COVER every lane / quake / corridor / upright sample whose PNG pixel lies
#            under REAL drawn HUD geometry is counted as "ui" and never judged
#            by colour: each visible Control of the root viewport contributes
#            the rectangle it actually paints (PanelContainer / Panel: its
#            StyleBox incl. expand margins, shadow and AA feather; ColorRect
#            only with visible colour alpha; Label / RichTextLabel only with
#            text; texture controls only with a texture; ProgressBar its
#            background / fill; the cure_locator edge arrows their exact arrow
#            + tag; any other custom _draw its own rect), effective modulate
#            alpha > 0, mapped logical -> physical through
#            get_global_transform_with_canvas() and root.get_stretch_transform()
#            (+1 px). Transparent containers and invisible rects add nothing.
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   charge-warning (continuous bearing), charge-start, charge-mid,
#   charge-wallstop-recover; relocate-burrow, relocate-emerge;
#   quake-warning, quake-ring0/1/2-active, quake-fading;
#   combined-quake-poison (6 quake + 6 poison = the 12-node cap, Cure, Shard,
#   player) and combined-charge-lava-poison (slam + 6 pulses + 5 poison during
#   a real charge WINDUP), both staged from the real data durations
# SEQUENCE (1280x720): seq-charge-NNN and seq-quake-NNN every 5 physics steps
#   (12 fps, measured on both clocks)
# FAR ORIGIN (1280x720): farorigin-pos / -neg beyond +-2048 m: every READ-BACK
#   quad corner inside its view's local custom_aabb, the quake ground node
#   bounds enclose the exact band
# LOAD (1280x720, fixed 20 s, timing INFORMATION ONLY): an escalated boss under
#   periodic lava / poison. STAGED like the legacy escalation load: on APPROACH
#   frames the player is placed at 6.5 m with the quake made due by the boss's
#   own skip rule until one real Grave Quake ATTACKED, then at 12 m (only the
#   charge's range fits) until one real charge ATTACKED; afterwards it fights
#   naturally. Asserted: >= 1 quake and >= 1 charge attack, nonzero live quake
#   pieces and nonzero quake upright occupancy, the 12-node / 6 + 6 caps and the
#   fixed renderer budgets. Frame-time p50/p95/p99, draw calls, occupancy and
#   dropped decoration are printed only.
#
#   REAL RENDERER REQUIRED (headless prints UNSUPPORTED and fails).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/abomination_pixel_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (Compatibility: add --rendering-method gl_compatibility and another --out)
# Prints "SECTION", "CAPTURE", "info:" and
# "ABOMINATION PIXEL VISUAL captures=N checks=N failures=M sections=K/K".
# Fixture staging (also in the manifest): immune player, spawning off, the
# boss's screen gate forced on, cooldown zeroed and the on-screen clock aligned
# to its threshold (every other gate real), the quake made due by the boss's
# own skip rule, a drawn test wall, the player moved back next to the real
# BURROW for the stills, hazards requested at staged ticks, debug placement of
# the player for the far-origin stills. COMPOSITION: the charge stills use a
# continuous bearing that puts the boss / entry stomp / travelled puffs
# lower-right of the player, away from the upper-left HUD (the first candidate
# whose real sprint corridor is free of static bodies); the quake stills move
# the immune player (the camera follows it) to a nearby point beside the
# snapshotted quake centre two steps AFTER the real windup snapshot, and every
# quake still re-asserts the unchanged centre, gap axis, six planned arcs and
# field pieces (the field clocks are never touched).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/abomination_pixel_art.gd")
const Fx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const QuakeView := preload("res://scripts/presentation/abomination_quake_view.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const QUAKE_ID := &"abomination_quake"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_EMERGE := 0
const STATE_NAMES := ["EMERGE", "APPROACH", "WINDUP", "ATTACK", "RECOVERY", "BURROW", "HIDDEN", "DEATH"]
const SEQUENCE_STEPS := 5
const CHARGE_FRAMES := 24
const QUAKE_FRAMES := 38
const LOAD_SECONDS := 20.0
const CLOCK_TOLERANCE := 0.0001
const COLOR_TOLERANCE := 0.09
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
const STABLE_TOLERANCE := 0.02
const CHANGE_TOLERANCE := 0.03
const FX_TIE := 0.001
# A HUD paint below 1/255 effective alpha leaves the pixel unchanged.
const UI_ALPHA_MIN := 0.004
# Charge composition: continuous bearings (boss -> player) placing the boss /
# stomp / puffs lower-right of the player (first one with a free corridor).
const CHARGE_BEARINGS: Array[float] = [203.7, 213.7, 193.7, 223.7]
# Quake composition (metres from the snapshotted centre; camera follows the
# player): 2.5 m north, clear of the 1.1 m boss capsule, inside the ring-0 gap.
const QUAKE_FRAME := Vector3(0.0, 0.0, -2.5)
# Combined quake: player 4.5 m from the centre on the side OPPOSITE the tested
# ring-1 arc (free annulus 3.5 .. 5.5 m); poison / Cure / Shard on that side.
const COMBINED_PLAYER_BACK := 4.5
const COMBINED_FRAME_TICK := 2
# Six poison centres (metres, degrees from the TESTED arc's mid bearing): all
# on the far half, >= 6 m from the tested band, >= 4.5 m apart (radius 2.2).
const COMBINED_POISON: Array[Vector2] = [Vector2(8.0, 125.0), Vector2(8.0, 180.0), Vector2(8.0, 235.0),
	Vector2(12.5, 152.0), Vector2(12.5, 180.0), Vector2(12.5, 208.0)]
# Load staging ranges (legacy escalation load: 6.5 m with the skip rule due;
# 12 m: only the charge's 5 .. 14 m window fits, quake <= 10, slam <= 7.5).
const LOAD_QUAKE_RANGE := 6.5
const LOAD_CHARGE_RANGE := 12.0

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Lower bounds counted from the source for both sizes, reachable headless
# (captures add their size / mapping checks only when rendering): per size
# charge 14, relocate 6, quake 13, combined 6; once sequence 5, farorigin
# 2 x 5 + 1, load 6.
var section_minimums := {"charge": 28, "relocate": 12, "quake": 26, "combined": 12, "sequence": 5, "farorigin": 11, "load": 6}
var _draw_scripts := {}
var occluders: Array[MeshInstance3D] = []
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0, "warmup_calls": 0, "warmup_ticks": 0, "warmup_unmeasured": 0}
var clock_failures: Array = []
var _audit_mark := 0
var _unmeasured_mark := 0
var last_image: Image = null
var subject: Node = null
var out_folder := ""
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


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func wait_until(condition: Callable, max_msec: int) -> bool:
	var start := Time.get_ticks_msec()
	while not bool(condition.call()):
		if Time.get_ticks_msec() - start > max_msec:
			return bool(condition.call())
		await process_frame
	return true


func window_size() -> Vector2i:
	return DisplayServer.window_get_size() if rendering() else root.size


func set_window(size_value: Vector2i) -> bool:
	if rendering():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size_value)
	root.size = size_value
	var settled := await wait_until(func() -> bool: return window_size() == size_value and root.size == size_value, 2000)
	await frames(3)
	return settled and window_size() == size_value and root.size == size_value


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
	out_folder = _out_folder()
	print("info: renderer method=%s adapter=%s display=%s physics_ticks=%d out=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), Engine.physics_ticks_per_second, out_folder])
	if not rendering():
		print("ABOMINATION PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh read-backs (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("charge")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _charge(size_value, tag)
		begin("relocate")
		await _relocate(size_value, tag)
		begin("quake")
		await _quake(size_value, tag)
		begin("combined")
		await _combined(size_value, tag)
	begin("sequence")
	await set_window(Vector2i(1280, 720))
	await _sequence(Vector2i(1280, 720))
	begin("farorigin")
	await _far_origin(Vector2i(1280, 720))
	begin("load")
	await _load_case()
	print("info: clock audit %s" % str(clock_audit))
	_write_manifest()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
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
	print("ABOMINATION PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _out_folder() -> String:
	var folder := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			folder = argument.trim_prefix("--out=")
	var project := ProjectSettings.globalize_path("res://").simplify_path().to_lower()
	if not folder.is_absolute_path() or folder.begins_with("res://") or folder.begins_with("user://") \
			or folder.simplify_path().to_lower().begins_with(project):
		return ""
	DirAccess.make_dir_recursive_absolute(folder)
	return folder


func out_file(file_name: String) -> String:
	return out_folder.path_join(file_name) if not out_folder.is_empty() else ""


# ----------------------------------------------------------------- arena --

func new_arena(seed_value: int) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	subject = null
	occluders.clear()
	await step(2, true)
	return arena


func stage_boss(arena: Node, stage: int) -> Node3D:
	# The schedule clock jumps to the regular slot (pre-subject); the real
	# director warns and spawns; the boss walks out of EMERGE on real steps.
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = stage - 1
	schedule.first_boss_defeated = stage > 1
	schedule.next_event_time = 300.0 * float(stage)
	arena.elapsed_time = 300.0 * float(stage) - 0.05
	arena.advance_frame(0.1)
	if not bosses.is_event_active():
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	var boss: Node3D = bosses.get_boss()
	subject = boss
	if boss != null:
		boss.set("screen_check_override", 1)
		await until_state(boss, S_APPROACH, 300)
	return boss


func fx_of(boss: Node) -> Fx:
	return boss.get("pixel_fx") as Fx if is_instance_valid(boss) else null


func state_of(boss: Node) -> int:
	return int(boss.get("state")) if is_instance_valid(boss) else -1


func state_name(boss: Node) -> String:
	var value := state_of(boss)
	return String(STATE_NAMES[value]) if value >= 0 and value < STATE_NAMES.size() else "freed"


func clocks() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or not is_instance_valid(subject):
		return {}
	var fx := fx_of(subject)
	if fx == null or bool(subject.get("is_dead")):
		return {}
	return {"physics_s": fx.clock(), "process_s": float(scene.get("elapsed_time"))}


func process_clock() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene):
		return {}
	return {"process_s": float(scene.get("elapsed_time"))}


func step(count: int, warmup: bool = false) -> void:
	if count <= 0:
		return
	var pre_subject := warmup and not is_instance_valid(subject)
	var before := process_clock() if pre_subject else clocks()
	paused = true
	await physics_frame
	paused = false
	for index in range(count):
		await physics_frame
	paused = true
	if pre_subject:
		_audit_warmup(count, before, process_clock())
	else:
		_audit(count, before, clocks())


func _audit_warmup(count: int, before: Dictionary, after: Dictionary) -> void:
	clock_audit["warmup_calls"] = int(clock_audit["warmup_calls"]) + 1
	clock_audit["warmup_ticks"] = int(clock_audit["warmup_ticks"]) + count
	if before.is_empty() or after.is_empty():
		clock_audit["warmup_unmeasured"] = int(clock_audit["warmup_unmeasured"]) + 1
		return
	var process_error := float(after["process_s"]) - float(before["process_s"]) - float(count) / float(Engine.physics_ticks_per_second)
	clock_audit["worst_process_error_s"] = maxf(float(clock_audit["worst_process_error_s"]), absf(process_error))
	if absf(process_error) > CLOCK_TOLERANCE:
		clock_audit["mismatches"] = int(clock_audit["mismatches"]) + 1
		if clock_failures.size() < 16:
			clock_failures.append({"section": section, "warmup": true, "requested_steps": count})


func _audit(count: int, before: Dictionary, after: Dictionary) -> void:
	clock_audit["calls"] = int(clock_audit["calls"]) + 1
	clock_audit["ticks"] = int(clock_audit["ticks"]) + count
	if before.is_empty() or after.is_empty():
		clock_audit["unmeasured"] = int(clock_audit["unmeasured"]) + 1
		return
	var want := float(count) / float(Engine.physics_ticks_per_second)
	var physics_error := float(after["physics_s"]) - float(before["physics_s"]) - want
	var process_error := float(after["process_s"]) - float(before["process_s"]) - want
	clock_audit["worst_physics_error_s"] = maxf(float(clock_audit["worst_physics_error_s"]), absf(physics_error))
	clock_audit["worst_process_error_s"] = maxf(float(clock_audit["worst_process_error_s"]), absf(process_error))
	if absf(physics_error) > CLOCK_TOLERANCE or absf(process_error) > CLOCK_TOLERANCE:
		clock_audit["mismatches"] = int(clock_audit["mismatches"]) + 1
		if clock_failures.size() < 16:
			clock_failures.append({"section": section, "requested_steps": count, "physics_delta_s": want + physics_error,
				"process_delta_s": want + process_error})


func check_clock(label: String) -> void:
	var fresh := int(clock_audit["mismatches"]) - _audit_mark
	_audit_mark = int(clock_audit["mismatches"])
	var fresh_unmeasured := int(clock_audit["unmeasured"]) - _unmeasured_mark
	_unmeasured_mark = int(clock_audit["unmeasured"])
	check(fresh == 0 and fresh_unmeasured == 0 and int(clock_audit["warmup_unmeasured"]) == 0,
		"%s: every operational step(n) was measured (%d new unmeasured) and advanced exactly n/60 s on the boss renderer clock and Arena.elapsed_time (%d new mismatches; pre-subject warmup %d calls; needs --fixed-fps 60 --max-fps 60) %s"
		% [label, fresh_unmeasured, fresh, int(clock_audit["warmup_calls"]), str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func until_state(boss: Node, wanted: int, max_steps: int) -> bool:
	return await step_until(func() -> bool: return state_of(boss) == wanted, max_steps)


func force(arena: Node, boss: Node3D, distance: float, bearing_degrees: float, quake: bool) -> bool:
	# Fixture: the player stands where only the wanted move fits (12 m: charge)
	# or the boss's own skip rule makes the quake due; cooldown zeroed and the
	# on-screen clock aligned to its threshold (every other gate real).
	var hero: Node3D = arena.player
	var angle := deg_to_rad(bearing_degrees)
	hero.global_position = Vector3(boss.global_position.x, hero.global_position.y, boss.global_position.z) \
		+ Vector3(cos(angle), 0.0, sin(angle)) * distance
	boss.set("cooldown_remaining", 0.0)
	boss.set("visible_time", (boss.get("boss") as BossDefinition).min_visible_seconds)
	if quake:
		boss.set("quake_skips", 99)
	if not await until_state(boss, S_WINDUP, 240):
		return false
	var pattern := boss.get("active_pattern") as BossAttackPattern
	return pattern != null and int(pattern.kind) == (BossAttackPattern.Kind.QUAKE if quake else BossAttackPattern.Kind.CHARGE)


func quake_nodes(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == QUAKE_ID:
			result.append(hazard as Node3D)
	return result


func view_of(hazard: Node) -> QuakeView:
	return hazard.call("get_quake_view") as QuakeView if is_instance_valid(hazard) else null


func ring_of(boss: Node, hazard: Node) -> int:
	var tune: AbominationEscalation = boss.get("escalation_tune")
	var piece: HazardShape = hazard.get("shape")
	return roundi(piece.extra_warning / tune.quake_stagger_seconds) if tune != null and piece != null else -1


func piece_of_ring(arena: Node, boss: Node, ring: int, phase: int) -> Node3D:
	for hazard in quake_nodes(arena):
		if ring_of(boss, hazard) == ring and int(hazard.get("phase")) == phase and not bool(hazard.get("evicted")):
			return hazard
	return null


func piece_toward(arena: Node, boss: Node, ring: int, phase: int, bearing: float) -> Node3D:
	# The ring's live piece in `phase` whose arc mid-bearing is closest to
	# `bearing` (atan2(z, x) space).
	var best: Node3D = null
	var best_error := INF
	for hazard in quake_nodes(arena):
		if ring_of(boss, hazard) != ring or int(hazard.get("phase")) != phase or bool(hazard.get("evicted")):
			continue
		var piece: HazardShape = hazard.get("shape")
		var error := absf(wrapf(piece.start_angle + piece.sweep * 0.5 - bearing, -PI, PI))
		if error < best_error:
			best = hazard
			best_error = error
	return best


func charge_bearing(arena: Node, boss: Node3D) -> Array:
	# Composition only: the first CHARGE_BEARINGS entry whose real sprint
	# corridor (boss capsule radius, the pattern's charge distance) is free of
	# static bodies on the boss's own collision mask. [bearing, corridor_clear].
	var distance := 13.0
	for pattern: BossAttackPattern in (boss.get("boss") as BossDefinition).patterns:
		if int(pattern.kind) == BossAttackPattern.Kind.CHARGE:
			distance = pattern.charge_distance
	var enemy_definition: EnemyDefinition = boss.get("definition")
	var radius := enemy_definition.radius if enemy_definition != null else 1.1
	var body := boss as CollisionObject3D
	var hero: Node3D = arena.player
	if body == null:
		return [CHARGE_BEARINGS[0], false]
	var excluded: Array[RID] = [body.get_rid()]
	if hero is CollisionObject3D:
		excluded.append((hero as CollisionObject3D).get_rid())
	var space := boss.get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	for bearing: float in CHARGE_BEARINGS:
		var direction := Vector3(cos(deg_to_rad(bearing)), 0.0, sin(deg_to_rad(bearing)))
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = sphere
		query.transform = Transform3D(Basis.IDENTITY, boss.global_position + Vector3.UP * (radius + 0.1))
		query.motion = direction * (distance + radius)
		query.collision_mask = body.collision_mask
		query.exclude = excluded
		var motion: PackedFloat32Array = space.cast_motion(query) if space != null else PackedFloat32Array()
		if motion.size() == 2 and motion[0] >= 1.0:
			return [bearing, true]
	return [CHARGE_BEARINGS[0], false]


func shape_key(piece: HazardShape) -> String:
	if piece == null:
		return "none"
	return "%.4f,%.4f|%.4f-%.4f|%.5f+%.5f|%.3f|%.3f|%s" % [piece.anchor.x, piece.anchor.y, piece.inner_radius,
		piece.outer_radius, piece.start_angle, piece.sweep, piece.extra_warning, piece.active_override, str(piece.clip)]


func quake_snapshot(arena: Node, boss: Node) -> Dictionary:
	# The boss's REAL snapshot (centre, gap axis, the planned arcs) and the
	# field's live pieces (shape + node position).
	var plan: Array[String] = []
	for piece: HazardShape in (boss.get("quake_shapes") as Array):
		plan.append(shape_key(piece))
	var field: Array[String] = []
	for hazard in quake_nodes(arena):
		field.append(shape_key(hazard.get("shape") as HazardShape) + "@%.4f,%.4f" % [hazard.global_position.x, hazard.global_position.z])
	field.sort()
	var center: Vector3 = boss.get("quake_center")
	var gap: float = boss.get("quake_gap_bearing")
	return {"center": center, "gap": gap, "plan": plan, "field": field}


func same_quake(arena: Node, boss: Node, snapshot: Dictionary, exact: bool) -> bool:
	# Unchanged centre / gap axis / planned arcs; every live field piece is one
	# of the snapshotted pieces (exact: the very same six).
	if snapshot.is_empty() or not is_instance_valid(boss):
		return false
	var now := quake_snapshot(arena, boss)
	if (now["center"] as Vector3) != (snapshot["center"] as Vector3) or float(now["gap"]) != float(snapshot["gap"]) \
			or (now["plan"] as Array) != (snapshot["plan"] as Array):
		return false
	var before: Array = snapshot["field"]
	var field: Array = now["field"]
	if exact:
		return field == before and field.size() == 6
	for key: String in field:
		if not before.has(key):
			return false
	return true


func reframe_quake(arena: Node, boss: Node, offset: Vector3) -> Dictionary:
	# Composition only, AFTER the real snapshot: the camera follows the player,
	# so the immune player is moved to centre + offset. Nothing of the boss,
	# the quake plan or the field (phases / clocks) is touched; the returned
	# snapshot is re-asserted before every quake still.
	var snapshot := quake_snapshot(arena, boss)
	var hero: Node3D = arena.player
	var center: Vector3 = snapshot["center"]
	hero.global_position = Vector3(center.x + offset.x, hero.global_position.y, center.z + offset.z)
	hero.set("velocity", Vector3.ZERO)
	return snapshot


# --------------------------------------------------------------- capture --

func capture(file_name: String, expected: Vector2i, note: String = "", extra: Dictionary = {}) -> void:
	last_image = null
	_refresh_all()
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "clock": clocks(), "boss": boss_summary(),
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))}
	if not note.is_empty():
		entry["note"] = note
	for key: Variant in extra:
		entry[key] = extra[key]
	manifest.append(entry)
	if not rendering() or out_folder.is_empty():
		return
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	var path := out_file(file_name + ".png")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d (got %s)" % [file_name, expected.x,
		expected.y, str(image.get_size()) if image != null else "none"])
	if image == null or image.get_size() != expected:
		return
	image.save_png(path)
	captures += 1
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	var mapping_ok := mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(expected)) <= 1.0
	entry["logical_rect"] = str(logical)
	entry["mapped_rect"] = str(mapped)
	check(mapping_ok, "%s: the logical viewport %s maps onto the %dx%d PNG (%s)" % [file_name, str(logical), expected.x,
		expected.y, str(mapped)])
	last_image = image if mapping_ok else null
	var cover: Array[String] = []
	for rect in ui_rects():
		cover.append(str(rect))
	entry["ui_cover_rects_physical"] = cover


func _refresh_all() -> void:
	for node: Node in get_nodes_in_group(Fx.GROUP):
		(node as Fx).refresh()
	for node: Node in get_nodes_in_group(QuakeView.GROUP):
		(node as QuakeView).refresh()


func boss_summary() -> Dictionary:
	var result := {}
	if is_instance_valid(subject):
		var fx := fx_of(subject)
		result["state"] = state_name(subject)
		if fx != null:
			result["lane_phase"] = fx.lane_phase()
			result["records"] = fx.records().size()
			result["drawn"] = fx.drawn_instances
	var pieces: Array = []
	for node: Node in get_nodes_in_group(QuakeView.GROUP):
		pieces.append((node as QuakeView).snapshot())
	result["quake_views"] = pieces
	return result


func logical_to_image() -> Transform2D:
	return root.get_stretch_transform()


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func pixel_at(image: Image, camera: Camera3D, point: Vector3) -> Color:
	var physical := logical_to_image() * camera.unproject_position(point)
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


func image_px(image: Image, physical: Vector2) -> Color:
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


func ground_hit(camera: Camera3D, physical: Vector2, height: float) -> Vector3:
	var logical := logical_to_image().affine_inverse() * physical
	var origin := camera.project_ray_origin(logical)
	var normal := camera.project_ray_normal(logical)
	if absf(normal.y) < 0.000001:
		return Vector3.INF
	return origin + normal * ((height - origin.y) / normal.y)


func channel_delta(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


# ------------------------------------------------------------- UI cover --
# The HUD (CanvasLayer controls) is drawn OVER the 3D frame. A sample under a
# REAL painted HUD rectangle (opaque or translucent) cannot show its own colour,
# so it is counted as "ui" and skipped - never judged. Only geometry that the
# control really paints counts (see the header, UI COVER).

func ui_rects() -> Array[Rect2]:
	var result: Array[Rect2] = []
	if not rendering():
		return result
	var to_image := logical_to_image()
	var screen := Rect2(Vector2.ZERO, Vector2(window_size()))
	for node: Node in root.find_children("*", "Control", true, false):
		var control := node as Control
		if control == null or control.get_viewport() != root or not control.is_visible_in_tree():
			continue
		var alpha := _ui_alpha(control)
		if alpha <= UI_ALPHA_MIN:
			continue
		var drawn := _control_drawn(control, alpha)
		if not drawn.has_area():
			continue
		var physical: Rect2 = (to_image * control.get_global_transform_with_canvas()) * drawn
		physical = physical.grow(1.0).intersection(screen)
		if physical.has_area():
			result.append(physical)
	return result


func ui_covers(rects: Array[Rect2], physical: Vector2) -> bool:
	# The sampled PNG pixel (floor) is judged at its centre.
	var centre := Vector2(floorf(physical.x) + 0.5, floorf(physical.y) + 0.5)
	for rect in rects:
		if rect.has_point(centre):
			return true
	return false


func _ui_alpha(item: CanvasItem) -> float:
	# Effective alpha: own self_modulate times every CanvasItem ancestor's
	# modulate up to its CanvasLayer / viewport.
	var alpha := item.self_modulate.a
	var node: Node = item
	while node != null and not (node is CanvasLayer) and not (node is Viewport):
		if node is CanvasItem:
			alpha *= (node as CanvasItem).modulate.a
		node = node.get_parent()
	return alpha


func _custom_draw(control: Control) -> bool:
	var script := control.get_script() as Script
	if script == null:
		return false
	if not _draw_scripts.has(script):
		var found := false
		for method: Dictionary in script.get_script_method_list():
			if String(method.get("name", "")) == "_draw":
				found = true
		_draw_scripts[script] = found
	return bool(_draw_scripts[script])


func _stylebox_drawn(box: StyleBox, rect: Rect2, alpha: float) -> Rect2:
	# The local rectangle a StyleBox really paints for `rect` (empty: nothing).
	if box == null or box is StyleBoxEmpty:
		return Rect2()
	if box is StyleBoxFlat:
		var flat := box as StyleBoxFlat
		var fill := flat.draw_center and flat.bg_color.a * alpha > UI_ALPHA_MIN
		var border := flat.border_color.a * alpha > UI_ALPHA_MIN and (flat.border_width_left + flat.border_width_top
			+ flat.border_width_right + flat.border_width_bottom) > 0
		var shadow := flat.shadow_size > 0 and flat.shadow_color.a * alpha > UI_ALPHA_MIN
		var body := Rect2(rect.position - Vector2(flat.expand_margin_left, flat.expand_margin_top),
			rect.size + Vector2(flat.expand_margin_left + flat.expand_margin_right, flat.expand_margin_top + flat.expand_margin_bottom))
		var painted := Rect2()
		if fill or border:
			painted = body
		if shadow:
			var cast := Rect2(body.position + flat.shadow_offset, body.size).grow(float(flat.shadow_size))
			painted = cast if not painted.has_area() else painted.merge(cast)
		if painted.has_area() and flat.anti_aliasing:
			painted = painted.grow(flat.anti_aliasing_size)
		return painted
	if box is StyleBoxTexture:
		var textured := box as StyleBoxTexture
		if textured.texture == null:
			return Rect2()
		return Rect2(rect.position - Vector2(textured.expand_margin_left, textured.expand_margin_top),
			rect.size + Vector2(textured.expand_margin_left + textured.expand_margin_right,
			textured.expand_margin_top + textured.expand_margin_bottom))
	return rect


func _locator_drawn(control: Control) -> Rect2:
	# Mirror of cure_locator.gd _draw(): the edge triangle (2 px outline) and
	# its tag (fallback font 14, outline 4). Hidden target = nothing painted.
	if not bool(control.get("target_active")):
		return Rect2()
	var at: Vector2 = control.get("_arrow_position")
	var forward := Vector2.from_angle(float(control.get("_arrow_angle")))
	var side := forward.orthogonal()
	var arrow := 18.0
	var painted := Rect2(at + forward * arrow, Vector2.ZERO)
	painted = painted.expand(at - forward * arrow * 0.6 + side * arrow * 0.8)
	painted = painted.expand(at - forward * arrow * 0.6 - side * arrow * 0.8)
	painted = painted.grow(1.5)
	var font := ThemeDB.fallback_font
	var text := control.tr(String(control.get("label_text")))
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
	var label_center := at - forward * (arrow + 16.0 + maxf(0.0, text_size.x - 50.0) * 0.5)
	var baseline := label_center + Vector2(-text_size.x * 0.5, text_size.y * 0.3)
	var tag := Rect2(baseline - Vector2(0.0, font.get_ascent(14)), text_size).grow(4.0)
	return painted.merge(tag)


func _control_drawn(control: Control, alpha: float) -> Rect2:
	# The local rectangle the control itself paints (its children are visited
	# on their own); transparent containers paint nothing.
	var rect := Rect2(Vector2.ZERO, control.size)
	if "target_active" in control and "_arrow_position" in control:
		return _locator_drawn(control)
	if control is ColorRect:
		return rect if (control as ColorRect).color.a * alpha > UI_ALPHA_MIN else Rect2()
	if control is Label:
		return rect.grow(float(control.get_theme_constant("outline_size"))) \
			if not (control as Label).text.strip_edges().is_empty() and (control as Label).visible_ratio > 0.0 else Rect2()
	if control is RichTextLabel:
		return rect if not (control as RichTextLabel).get_parsed_text().strip_edges().is_empty() else Rect2()
	if control is TextureRect:
		return rect if (control as TextureRect).texture != null else Rect2()
	if control is NinePatchRect:
		return rect if (control as NinePatchRect).texture != null else Rect2()
	if control is TextureProgressBar:
		var textured := control as TextureProgressBar
		return rect if textured.texture_under != null or textured.texture_progress != null or textured.texture_over != null else Rect2()
	if control is ProgressBar:
		var bar := control as ProgressBar
		var painted := _stylebox_drawn(bar.get_theme_stylebox("background"), rect, alpha)
		var span := bar.max_value - bar.min_value
		var ratio := clampf((bar.value - bar.min_value) / span, 0.0, 1.0) if span > 0.0 else 0.0
		if ratio > 0.0:
			var fill := _stylebox_drawn(bar.get_theme_stylebox("fill"), rect, alpha)
			if fill.has_area():
				painted = fill if not painted.has_area() else painted.merge(fill)
		return painted
	if control is PanelContainer or control is Panel:
		return _stylebox_drawn(control.get_theme_stylebox("panel"), rect, alpha)
	if control is Button:
		var painted := _stylebox_drawn(control.get_theme_stylebox("normal"), rect, alpha)
		return painted if painted.has_area() or (control as Button).text.is_empty() else rect
	if control is TextureButton:
		return rect if (control as TextureButton).texture_normal != null else Rect2()
	if _custom_draw(control):
		return rect
	return Rect2()


# Colour classes, ONLY ever used together with the hidden-node DIFFERENCE (the
# pixel must really have been changed by the subject node): sand is never
# classified as hot or green by itself.
func danger(color: Color) -> bool:
	return color.r >= 0.55 and color.r - color.g >= 0.25 and color.r - color.b >= 0.35


func hot(color: Color) -> bool:
	return color.r >= 0.88 and color.g >= 0.6 and color.r - color.b >= 0.25


func quake_warn(color: Color) -> bool:
	return color.g >= 0.55 and color.g - color.b >= 0.25 and color.g >= color.r + 0.08


func quake_hot(color: Color) -> bool:
	return color.g >= 0.8 and color.g >= color.r - 0.02 and color.g - color.b >= 0.2


func other_hazard_cover(arena: Node, world: Vector3, own: Node) -> bool:
	# A ground sample lying under ANOTHER disc hazard's drawn footprint (its
	# radius plus 0.8 m for its upright columns / bubbles) shows a blend of two
	# ground layers: it is counted as hidden, never judged by colour.
	for hazard: Node in arena.hazards.get_children():
		if hazard == own or hazard.is_queued_for_deletion() or hazard.get("shape") != null:
			continue
		var definition: HazardDefinition = hazard.get("definition")
		var at: Vector3 = (hazard as Node3D).global_position
		if Vector2(world.x - at.x, world.z - at.z).length() <= definition.radius + 0.8:
			return true
	return false


func arc_depth(piece: HazardShape, local_point: Vector2) -> float:
	# CPU mirror of the shader's arc_depth (positive inside, metres).
	var radius := local_point.length()
	var depth := minf(radius - piece.inner_radius, piece.outer_radius - radius)
	var into := fposmod(atan2(local_point.y, local_point.x) - piece.start_angle, TAU)
	if into <= piece.sweep:
		depth = minf(depth, minf(into, piece.sweep - into) * radius)
	else:
		depth = minf(depth, -minf(into - piece.sweep, TAU - into) * radius)
	var clip := Art.clip_local(piece)
	if clip.has_area():
		depth = minf(depth, minf(minf(local_point.x - clip.position.x, local_point.y - clip.position.y),
			minf(clip.end.x - local_point.x, clip.end.y - local_point.y)))
	return depth


# ----------------------------------------------- hidden-node frame pairs --

func hidden_pair(nodes: Array[Node3D]) -> Array:
	# [reference with ONLY these nodes hidden, re-capture after restoring]; the
	# tree stays paused (models, clocks, actors and every other FX frozen).
	var before: Array[bool] = []
	for node in nodes:
		before.append(node.visible)
		node.visible = false
	_refresh_all()
	await frames(3)
	await RenderingServer.frame_post_draw
	var reference := root.get_texture().get_image()
	for index in range(nodes.size()):
		nodes[index].visible = before[index]
	_refresh_all()
	await frames(3)
	await RenderingServer.frame_post_draw
	var again := root.get_texture().get_image()
	var restored := true
	for index in range(nodes.size()):
		restored = restored and nodes[index].visible == before[index]
	return [reference, again, restored]


func lane_proof(arena: Node, boss: Node, label: String) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the lane proof" % label)
		return
	var fx := fx_of(boss)
	var entry := fx.lane_state()
	var phase := int(entry.get("phase", -1))
	var camera: Camera3D = arena.camera
	var actual := last_image
	var expected := actual.get_size()
	var before_entry := entry.duplicate(true)
	var before_clock := fx.clock()
	var before_elapsed := float(current_scene.get("elapsed_time"))
	var subject_nodes: Array[Node3D] = [fx.lane_node()]
	var pair: Array = await hidden_pair(subject_nodes)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var restored := bool(pair[2]) and fx.lane_state() == before_entry and fx.clock() == before_clock \
		and float(current_scene.get("elapsed_time")) == before_elapsed
	var dims_ok := reference != null and again != null and reference.get_size() == expected and again.get_size() == expected
	if dims_ok:
		reference.save_png(out_file(label + "-slot-hidden.png"))
	manifest.append({"file": label + "-slot-hidden.png", "kind": "reference-slot-hidden", "subject": "lane",
		"actual_recapture_identical": dims_ok and again.get_data() == actual.get_data()})
	check(restored and dims_ok and phase != Art.PHASE_HIDDEN,
		"%s: slot-hidden reference and re-capture are real %dx%d frames; lane, uniforms, renderer clock and elapsed_time restored (phase %d)"
		% [label, expected.x, expected.y, phase])
	if not dims_ok or phase == Art.PHASE_HIDDEN:
		return
	var placed: Transform3D = entry["transform"]
	var half: Vector2 = entry["half_size"]
	var half_width := float(entry["half_width"])
	var length := float(entry["length"])
	var columns := Art.lane_columns(half_width)
	var layers := upright_layers()
	var ui := ui_rects()
	var ui_count := 0
	var tested := 0
	var matched := 0
	var hidden_count := 0
	var rows := ceili(length / Art.CELL_SIZE) + 1
	for row in range(rows):
		for col in range(columns):
			if not Art.covered_lane(Vector2i(col, row), half_width, length):
				continue
			var rim := true
			for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				rim = rim and Art.covered_lane(Vector2i(col, row) + offset, half_width, length)
			var second := false
			for offset: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
				second = second or not Art.covered_lane(Vector2i(col, row) + offset, half_width, length)
			if not (rim and second) or (row * columns + col) % 3 != 0:
				continue
			var local_m := Vector2((float(col) + 0.5) * Art.CELL_SIZE - float(columns) * Art.CELL_SIZE * 0.5,
				length * 0.5 - (float(row) + 0.5) * Art.CELL_SIZE)
			var world := placed * Vector3(local_m.x / (2.0 * half.x), 0.0, local_m.y / (2.0 * half.y))
			if not on_screen(camera, world):
				continue
			var physical := logical_to_image() * camera.unproject_position(world)
			if ui_covers(ui, physical):
				ui_count += 1
				continue
			if occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0 or other_hazard_cover(arena, world, null):
				hidden_count += 1
				continue
			var seen := image_px(actual, physical)
			if channel_delta(seen, image_px(again, physical)) > STABLE_TOLERANCE:
				continue
			tested += 1
			var changed := channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE
			if changed and (hot(seen) if phase == Art.PHASE_COMMITTED else danger(seen)):
				matched += 1
	# The documented cover bound: the drawn columns across, the drawn rows along.
	var inverse := placed.affine_inverse()
	var drawn_along := float(ceili(length / Art.CELL_SIZE)) * Art.CELL_SIZE
	var drawn_across := float(columns) * Art.CELL_SIZE * 0.5
	var inside_bound := func(world: Vector3) -> bool:
		var local := inverse * world
		var local_m := Vector2(local.x * 2.0 * half.x, local.z * 2.0 * half.y)
		var along := length * 0.5 - local_m.y
		return absf(local_m.x) <= drawn_across and along >= 0.0 and along <= drawn_along
	var outside := _outside_changes(actual, again, reference, placed, inside_bound, camera)
	print("info: %s lane phase=%d tested=%d matched=%d hidden=%d ui=%d (rects %d) changed_window=%d outside_bound=%d %s"
		% [label, phase, tested, matched, hidden_count, ui_count, ui.size(), int(outside[0]), int(outside[1]), str(outside[2])])
	check(tested >= 8 and float(matched) >= 0.8 * float(tested) and int(outside[1]) == 0 and int(outside[0]) > 0,
		"%s: PIXEL PROOF lane phase %d: %d/%d rim cells changed by the lane into the phase colour; %d changed pixels beyond the cover bound"
		% [label, phase, matched, tested, int(outside[1])])


func _outside_changes(actual: Image, again: Image, reference: Image, placed: Transform3D, inside: Callable,
		camera: Camera3D) -> Array:
	# Every pixel of the plane node's screen rectangle (+2 px): a pixel CHANGED
	# by the hidden node must map (pixel centre -> ground ray) inside the bound,
	# allowing the 1.5 px footprint slack (probed at the four half-pixel offsets).
	var rect := Rect2()
	var first := true
	for corner: Vector3 in [Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 0.0, -0.5), Vector3(-0.5, 0.0, 0.5), Vector3(0.5, 0.0, 0.5)]:
		var screen := logical_to_image() * camera.unproject_position(placed * corner)
		rect = Rect2(screen, Vector2.ZERO) if first else rect.expand(screen)
		first = false
	rect = rect.grow(2.0).intersection(Rect2(Vector2.ZERO, Vector2(actual.get_size())))
	var height := placed.origin.y
	var changed := 0
	var outside := 0
	var examples: Array[String] = []
	for py in range(floori(rect.position.y), ceili(rect.end.y)):
		for px in range(floori(rect.position.x), ceili(rect.end.x)):
			if channel_delta(actual.get_pixel(px, py), again.get_pixel(px, py)) > STABLE_TOLERANCE:
				continue
			if channel_delta(again.get_pixel(px, py), reference.get_pixel(px, py)) <= CHANGE_TOLERANCE:
				continue
			changed += 1
			var near := false
			for offset: Vector2 in [Vector2(0.5, 0.5), Vector2(-1.0, 0.5), Vector2(2.0, 0.5), Vector2(0.5, -1.0), Vector2(0.5, 2.0)]:
				var world := ground_hit(camera, Vector2(float(px), float(py)) + offset, height)
				if world.is_finite() and bool(inside.call(world)):
					near = true
					break
			if not near:
				outside += 1
				if examples.size() < 4:
					examples.append("px(%d,%d)" % [px, py])
	return [changed, outside, examples]


func quake_proof(arena: Node, boss: Node, hazard: Node3D, label: String) -> void:
	# One piece: ONLY its ground node hidden. Rim cells (exact band, the
	# shader's arc_depth mirror) show the phase colour; no changed pixel lies
	# beyond the EXACT band / clip rect (1.5 px slack); the gap corridor stays
	# unchanged.
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the quake proof" % label)
		return
	var view := view_of(hazard)
	if view == null:
		check(false, "%s: the quake piece and its view exist" % label)
		return
	var piece: HazardShape = hazard.get("shape")
	var phase := view.ground_phase
	var camera: Camera3D = arena.camera
	var actual := last_image
	var expected := actual.get_size()
	var before_state := view.ground_state()
	var before_field := [int(hazard.get("phase")), float(hazard.get("phase_time"))]
	var subject_nodes: Array[Node3D] = [view.ground_node()]
	var pair: Array = await hidden_pair(subject_nodes)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var restored := bool(pair[2]) and view.ground_state() == before_state \
		and [int(hazard.get("phase")), float(hazard.get("phase_time"))] == before_field
	var dims_ok := reference != null and again != null and reference.get_size() == expected and again.get_size() == expected
	if dims_ok:
		reference.save_png(out_file(label + "-piece-hidden.png"))
	manifest.append({"file": label + "-piece-hidden.png", "kind": "reference-piece-hidden", "ring": ring_of(boss, hazard),
		"field_phase": before_field})
	check(restored and dims_ok and phase != Art.PHASE_HIDDEN,
		"%s: piece-hidden reference and re-capture are real %dx%d frames; view uniforms and the piece's FIELD clock restored (phase %d)"
		% [label, expected.x, expected.y, phase])
	if not dims_ok or phase == Art.PHASE_HIDDEN:
		return
	var height := hazard.global_position.y + QuakeView.GROUND_LIFT
	var anchor3 := Vector3(piece.anchor.x, height, piece.anchor.y)
	var layers := upright_layers()
	var ui := ui_rects()
	var ui_count := 0
	var bounds := Art.arc_bounds(piece)
	var tested := 0
	var matched := 0
	var changed_inside := 0
	var hidden_count := 0
	var cell_m := Art.CELL_SIZE
	var cy := floorf(bounds.position.y / cell_m)
	while cy * cell_m < bounds.end.y:
		var cx := floorf(bounds.position.x / cell_m)
		while cx * cell_m < bounds.end.x:
			var centre := Vector2((cx + 0.5) * cell_m, (cy + 0.5) * cell_m)
			var depth := arc_depth(piece, centre)
			var wanted := Art.arc_inside(centre, piece) and (depth >= cell_m and depth < 2.0 * cell_m if phase != Art.PHASE_FADING else depth >= cell_m)
			if wanted and int(cx + cy * 7.0) % 4 == 0:
				var world := anchor3 + Vector3(centre.x, 0.0, centre.y)
				if on_screen(camera, world):
					var physical := logical_to_image() * camera.unproject_position(world)
					if ui_covers(ui, physical):
						ui_count += 1
					elif occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0 or other_hazard_cover(arena, world, hazard):
						hidden_count += 1
					else:
						var seen := image_px(actual, physical)
						if channel_delta(seen, image_px(again, physical)) <= STABLE_TOLERANCE:
							tested += 1
							var changed := channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE
							changed_inside += 1 if changed else 0
							if phase == Art.PHASE_FADING:
								matched += 1 if not quake_warn(seen) and not quake_hot(seen) and not danger(seen) else 0
							elif changed and (quake_hot(seen) if phase == Art.PHASE_ACTIVE else quake_warn(seen)):
								matched += 1
			cx += 1.0
		cy += 1.0
	var placed := view.ground_node().global_transform
	# The EXACT band (contact margin 0); only float noise (2 mm) and the pixel
	# footprint probes of _outside_changes are allowed.
	var inside_band := func(world: Vector3) -> bool:
		return arc_depth(piece, Vector2(world.x - piece.anchor.x, world.z - piece.anchor.y)) >= -0.002
	var outside := _outside_changes(actual, again, reference, placed, inside_band, camera)
	# Gap corridor: both gap bearings of every ring, across the gap chord.
	var tune: AbominationEscalation = boss.get("escalation_tune")
	var center: Vector3 = boss.get("quake_center")
	var axis: float = boss.get("quake_gap_bearing")
	var corridor_tested := 0
	var corridor_changed := 0
	var corridor_ui := 0
	if tune != null:
		for ring in range(tune.ring_count()):
			for gap_index in range(2):
				var bearing := axis + PI * float(gap_index)
				var radial := Vector2(cos(bearing), sin(bearing))
				var half_chord := tune.gap_chord(ring) * 0.5 - 0.15
				for lateral: float in [-half_chord, 0.0, half_chord]:
					var flat := Vector2(center.x, center.z) + radial * float(tune.quake_radii[ring]) + Vector2(-radial.y, radial.x) * lateral
					var world := Vector3(flat.x, height, flat.y)
					if not on_screen(camera, world):
						continue
					var physical := logical_to_image() * camera.unproject_position(world)
					# Under a translucent HUD panel a change would be attenuated:
					# such a corridor sample proves nothing, so it is not counted.
					if ui_covers(ui, physical):
						corridor_ui += 1
						continue
					if channel_delta(image_px(actual, physical), image_px(again, physical)) > STABLE_TOLERANCE:
						continue
					corridor_tested += 1
					if channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE:
						corridor_changed += 1
	print("info: %s quake ring=%d phase=%d tested=%d matched=%d changed=%d hidden=%d ui=%d (rects %d) window_changed=%d outside_band=%d %s corridor=%d changed=%d corridor_ui=%d"
		% [label, ring_of(boss, hazard), phase, tested, matched, changed_inside, hidden_count, ui_count, ui.size(), int(outside[0]),
		int(outside[1]), str(outside[2]), corridor_tested, corridor_changed, corridor_ui])
	var inside_ok := float(matched) >= 0.8 * float(tested)
	if phase == Art.PHASE_FADING:
		inside_ok = float(matched) >= 0.95 * float(tested) and changed_inside >= 3
	check(tested >= 8 and inside_ok and int(outside[1]) == 0 and int(outside[0]) > 0 and corridor_changed == 0,
		"%s: PIXEL PROOF quake ring %d phase %d: %d/%d %s; %d changed pixels outside the EXACT band / clip; corridor %d/%d unchanged"
		% [label, ring_of(boss, hazard), phase, matched, tested, "cells harmless" if phase == Art.PHASE_FADING else "rim cells changed into the phase colour",
		int(outside[1]), corridor_tested - corridor_changed, corridor_tested])


# --------------------------------------------------------- upright proofs --

func atlas_entries() -> Dictionary:
	var result := {}
	for kind: int in [Art.Kind.PUFF, Art.Kind.STOMP, Art.Kind.SINK, Art.Kind.RISE, Art.Kind.SLAB, Art.Kind.FRAGMENT]:
		for variant in range(Art.variant_count(kind)):
			for frame_index in range(Art.frame_count(kind)):
				var entry := Art.cell(kind, variant, frame_index)
				if entry.size() == 3:
					result[(entry[0] as Rect2i).position] = [kind, variant, frame_index]
	return result


func upright_views() -> Array[MultiMeshInstance3D]:
	var result: Array[MultiMeshInstance3D] = []
	for node: Node in get_nodes_in_group(Fx.GROUP):
		result.append((node as Fx).view_node())
	for node: Node in get_nodes_in_group(QuakeView.GROUP):
		result.append((node as QuakeView).view_node())
	return result


func upright_layers() -> Array:
	var result: Array = []
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var cells := atlas_entries()
	for view in upright_views():
		if view == null or not view.is_visible_in_tree():
			continue
		var multimesh := view.multimesh
		for index in range(multimesh.visible_instance_count):
			var data := multimesh.get_instance_custom_data(index)
			var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
			var cell_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
			if not cells.has(origin) or cell_size.x <= 0 or cell_size.y <= 0:
				continue
			result.append({"view": view, "index": index, "placed": view.global_transform * multimesh.get_instance_transform(index),
				"region": atlas.get_region(Rect2i(origin, cell_size)), "size": cell_size})
	return result


func fx_cover(world: Vector3, layers: Array, own_view: Node, own_index: int) -> int:
	var result := 0
	for layer: Dictionary in layers:
		if layer["view"] == own_view and int(layer["index"]) == own_index:
			continue
		var local: Vector3 = (layer["placed"] as Transform3D).affine_inverse() * world
		if absf(local.x) > 0.5 or absf(local.y) > 0.5:
			continue
		var size: Vector2i = layer["size"]
		var tx := clampi(floori((local.x + 0.5) * float(size.x)), 0, size.x - 1)
		var ty := clampi(floori((0.5 - local.y) * float(size.y)), 0, size.y - 1)
		if (layer["region"] as Image).get_pixel(tx, ty).a < 0.5:
			continue
		if local.z < -FX_TIE:
			return 1
		if local.z <= FX_TIE:
			result = 2
	return result


func _ray_hits_box(part: MeshInstance3D, world: Vector3, toward: Vector3) -> bool:
	var inverse := part.global_transform.affine_inverse()
	var origin := inverse * world
	var direction := inverse.basis * toward
	var box := part.get_aabb()
	var t_min := 0.0005
	var t_max := 1000.0
	for axis in range(3):
		var o := origin[axis]
		var d := direction[axis]
		var low := box.position[axis]
		var high := box.end[axis]
		if absf(d) < 0.000000001:
			if o < low or o > high:
				return false
			continue
		var t1 := (low - o) / d
		var t2 := (high - o) / d
		t_min = maxf(t_min, minf(t1, t2))
		t_max = minf(t_max, maxf(t1, t2))
		if t_min > t_max:
			return false
	return true


func _behind_sprite(sprite: SpriteBase3D, world: Vector3, camera: Camera3D) -> bool:
	if sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED:
		return false
	var texture: Texture2D = null
	if sprite is AnimatedSprite3D:
		var animated := sprite as AnimatedSprite3D
		if animated.sprite_frames != null:
			texture = animated.sprite_frames.get_frame_texture(animated.animation, animated.frame)
	elif sprite is Sprite3D:
		texture = (sprite as Sprite3D).texture
	if texture == null:
		return false
	var facing := camera.global_basis.orthonormalized()
	var sprite_scale := sprite.global_basis.get_scale()
	var half_size := texture.get_size() * sprite.pixel_size * 0.5 * Vector2(absf(sprite_scale.x), absf(sprite_scale.y))
	var center := sprite.global_position + (facing.x * sprite.offset.x + facing.y * sprite.offset.y) * sprite.pixel_size
	var relative := world - center
	return absf(relative.dot(facing.x)) <= half_size.x and absf(relative.dot(facing.y)) <= half_size.y \
		and relative.dot(facing.z) < 0.0


func occluded(arena: Node, camera: Camera3D, world: Vector3) -> bool:
	# DEPTH-AWARE: only a point really BEHIND a drawn body part (exact ray vs the
	# part's mesh box in its current transform), the player's billboard or the
	# drawn test wall is skipped.
	var toward := camera.global_basis.z.normalized()
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or not (enemy is Node3D) or not (enemy as Node3D).is_visible_in_tree():
			continue
		for part: Node in enemy.find_children("*", "MeshInstance3D", true, false):
			var mesh_node := part as MeshInstance3D
			if not mesh_node.is_visible_in_tree() or mesh_node.mesh == null or mesh_node.mesh is PlaneMesh:
				continue
			if _ray_hits_box(mesh_node, world, toward):
				return true
	for part in occluders:
		if is_instance_valid(part) and part.is_visible_in_tree() and _ray_hits_box(part, world, toward):
			return true
	var hero: Node3D = arena.player
	for child: Node in hero.get_children():
		if child is SpriteBase3D and (child as SpriteBase3D).is_visible_in_tree() and _behind_sprite(child as SpriteBase3D, world, camera):
			return true
	return false


func upright_proof(arena: Node, view: MultiMeshInstance3D, want_kind: int, label: String) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the upright proof" % label)
		return
	var camera: Camera3D = arena.camera
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var cells := atlas_entries()
	var layers := upright_layers()
	var ui := ui_rects()
	var ui_count := 0
	var kinds := {}
	var sampled := 0
	var matched := 0
	var undecoded := 0
	var hidden_count := 0
	var covered := 0
	var tied := 0
	var want_sampled := 0
	var want_matched := 0
	for index in range(multimesh.visible_instance_count):
		var placed := view.global_transform * multimesh.get_instance_transform(index)
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		var cell_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
		if not cells.has(origin):
			undecoded += 1
			continue
		var key: Array = cells[origin]
		kinds[int(key[0])] = int(kinds.get(int(key[0]), 0)) + 1
		var region := atlas.get_region(Rect2i(origin, cell_size))
		for y in range(cell_size.y):
			for x in range(cell_size.x):
				var texel := region.get_pixel(x, y)
				if texel.a < 0.5:
					continue
				var world := placed * Vector3((float(x) + 0.5) / float(cell_size.x) - 0.5, 0.5 - (float(y) + 0.5) / float(cell_size.y), 0.0)
				if not on_screen(camera, world):
					continue
				if ui_covers(ui, logical_to_image() * camera.unproject_position(world)):
					ui_count += 1
					continue
				if occluded(arena, camera, world):
					hidden_count += 1
					continue
				var cover := fx_cover(world, layers, view, index)
				if cover == 1:
					covered += 1
					continue
				if cover == 2:
					tied += 1
					continue
				sampled += 1
				var seen := pixel_at(last_image, camera, world)
				var same := absf(seen.r - texel.r) <= COLOR_TOLERANCE and absf(seen.g - texel.g) <= COLOR_TOLERANCE \
					and absf(seen.b - texel.b) <= COLOR_TOLERANCE
				matched += 1 if same else 0
				if int(key[0]) == want_kind:
					want_sampled += 1
					want_matched += 1 if same else 0
	print("info: %s upright instances=%d undecoded=%d kinds=%s sampled=%d matched=%d occluded=%d ui=%d (rects %d) fx_covered=%d tied=%d want=%d %d/%d"
		% [label, multimesh.visible_instance_count, undecoded, str(kinds), sampled, matched, hidden_count, ui_count, ui.size(), covered,
		tied, want_kind, want_matched, want_sampled])
	check(undecoded == 0 and int(kinds.get(want_kind, 0)) >= 1 and sampled >= 6 and float(matched) >= 0.7 * float(sampled)
		and want_sampled >= 6 and float(want_matched) >= 0.7 * float(want_sampled),
		"%s: PIXEL PROOF read-back instances decode to the atlas (kind %d present) and %d/%d truly visible texels show their own colour (kind: %d/%d)"
		% [label, want_kind, matched, sampled, want_matched, want_sampled])


# ------------------------------------------------------------ state asserts --

func lane_exact(boss: Node3D) -> bool:
	var fx := fx_of(boss)
	var entry := fx.lane_state()
	var half_width: float = boss.call("get_lane_half_width")
	var length: float = boss.call("get_lane_length")
	var origin: Vector3 = boss.get("aim_origin")
	var direction: Vector3 = boss.get("aim_direction")
	var center := origin - direction * half_width + direction * (length * 0.5)
	var placed: Transform3D = entry["transform"]
	return bool(entry["visible"]) and is_equal_approx(float(entry["half_width"]), half_width) and is_equal_approx(float(entry["length"]), length) \
		and Vector2(placed.origin.x - center.x, placed.origin.z - center.z).length() < 0.001 \
		and (-placed.basis.z.normalized()).distance_to(direction) < 0.0005


func expect(boss: Node3D, state: int, lane_phase: int, label: String) -> bool:
	var ok := is_instance_valid(boss) and state_of(boss) == state and fx_of(boss) != null and fx_of(boss).lane_phase() == lane_phase
	check(ok, "%s: the Abomination is in %s and its lane holds phase %d (got %s / %d)" % [label, STATE_NAMES[state], lane_phase,
		state_name(boss), fx_of(boss).lane_phase() if fx_of(boss) != null else -9])
	return ok


# ----------------------------------------------------------------- charge --

func _charge(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9101)
	var boss := await stage_boss(arena, 1)
	check(boss != null and fx_of(boss) != null, "%s charge: a real stage-1 boss with its renderer" % tag)
	if boss == null:
		return
	# Composition: the boss / entry stomp start lower-right of the player and
	# the puffs follow the real path towards it, away from the upper-left HUD.
	var chosen := charge_bearing(arena, boss)
	print("info: %s charge composition bearing=%.1f deg corridor_clear=%s" % [tag, float(chosen[0]), str(chosen[1])])
	var started := await force(arena, boss, 12.0, float(chosen[0]), false)
	await step(20)
	if expect(boss, S_WINDUP, Art.PHASE_WARNING, "charge-warning-%s" % tag):
		var warning_direction: Vector3 = boss.get("aim_direction")
		check(started and lane_exact(boss) and absf(fposmod(rad_to_deg(atan2(warning_direction.z, warning_direction.x)) + 0.01, 45.0)) > 0.02,
			"%s charge: the lane IS the committed rectangle at a continuous bearing (%.2f deg)" % [tag,
			rad_to_deg(atan2(warning_direction.z, warning_direction.x))])
		await capture("charge-warning-%s" % tag, size_value, "WINDUP: exact committed rectangle at a continuous bearing, progressive fill")
		await lane_proof(arena, boss, "charge-warning-%s" % tag)
	await until_state(boss, S_ATTACK, 90)
	if expect(boss, S_ATTACK, Art.PHASE_COMMITTED, "charge-start-%s" % tag):
		await capture("charge-start-%s" % tag, size_value, "first real ATTACK step: full lane lit, entry stomp")
		await lane_proof(arena, boss, "charge-start-%s" % tag)
		upright_proof(arena, fx_of(boss).view_node(), Art.Kind.STOMP, "charge-start-%s" % tag)
	await step(30)
	if expect(boss, S_ATTACK, Art.PHASE_COMMITTED, "charge-mid-%s" % tag):
		check(fx_of(boss).live_count(Fx.Effect.PUFF) >= 2, "%s charge: sand puffs on the travelled path" % tag)
		await capture("charge-mid-%s" % tag, size_value, "mid sprint: puffs on the actual travelled path")
		upright_proof(arena, fx_of(boss).view_node(), Art.Kind.PUFF, "charge-mid-%s" % tag)
	check_clock("%s charge" % tag)
	# Wall stop + recovery: a drawn fixture wall across the next lane.
	await until_state(boss, S_APPROACH, 300)
	var bearing := -61.3
	var direction := Vector3(cos(deg_to_rad(bearing)), 0.0, sin(deg_to_rad(bearing)))
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 2.0, 7.0)
	shape_node.shape = box
	wall.add_child(shape_node)
	var wall_mesh := MeshInstance3D.new()
	var wall_box := BoxMesh.new()
	wall_box.size = box.size
	wall_mesh.mesh = wall_box
	wall.add_child(wall_mesh)
	arena.add_child(wall)
	occluders.append(wall_mesh)
	var origin := boss.global_position
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(-direction.z, direction.x)), origin + direction * 5.0 + Vector3.UP)
	started = await force(arena, boss, 12.0, bearing, false)
	await until_state(boss, S_RECOVERY, 200)
	var reached := Vector2(boss.global_position.x - origin.x, boss.global_position.z - origin.z).length()
	check(started and state_of(boss) == S_RECOVERY and reached < 5.0 and fx_of(boss).lane_phase() == Art.PHASE_HIDDEN
		and fx_of(boss).live_count(Fx.Effect.PUFF) >= 1, "%s charge: the wall stopped the sprint at %.2f m; lane hidden; remnant puffs only" % [tag, reached])
	await capture("charge-wallstop-recover-%s" % tag, size_value, "RECOVERY after a wall stop (a drawn fixture wall)")
	upright_proof(arena, fx_of(boss).view_node(), Art.Kind.PUFF, "charge-wallstop-recover-%s" % tag)


# --------------------------------------------------------------- relocate --

func _relocate(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9202)
	var boss := await stage_boss(arena, 1)
	check(boss != null, "%s relocate: a real boss" % tag)
	if boss == null:
		return
	var hero: Node3D = arena.player
	hero.global_position = boss.global_position + Vector3(-34.0, 0.0, -34.0)
	var burrowed := await until_state(boss, S_BURROW, 400)
	# Staging: the player is moved back next to the real BURROW for the still
	# (the boss's own burrow clock runs on; nothing is extended).
	hero.global_position = boss.global_position + Vector3(0.0, 0.0, 6.0)
	await step(8)
	var fx := fx_of(boss)
	check(burrowed and state_of(boss) == S_BURROW and fx.live_count(Fx.Effect.SINK) == 1 and on_screen(arena.camera, boss.global_position),
		"%s relocate: the real BURROW shows one sinking-chip record on screen" % tag)
	await capture("relocate-burrow-%s" % tag, size_value, "real BURROW: sand chips sinking into a funnel (player staged back next to it)")
	upright_proof(arena, fx.view_node(), Art.Kind.SINK, "relocate-burrow-%s" % tag)
	var emerged := await until_state(boss, S_EMERGE, 600)
	await step(6)
	check(emerged and state_of(boss) == S_EMERGE and fx.live_count(Fx.Effect.RISE) == 1 and fx.live_count(Fx.Effect.SINK) == 0
		and on_screen(arena.camera, boss.global_position), "%s relocate: the director's emerge_at shows one rising-chip record" % tag)
	await capture("relocate-emerge-%s" % tag, size_value, "real EMERGE after the director's relocation warning: chips thrown up")
	upright_proof(arena, fx.view_node(), Art.Kind.RISE, "relocate-emerge-%s" % tag)
	check_clock("%s relocate" % tag)


# ------------------------------------------------------------------ quake --

func _quake(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9303)
	var boss := await stage_boss(arena, 2)
	check(boss != null and bool(boss.call("is_escalated")), "%s quake: a real escalated stage-2 boss" % tag)
	if boss == null:
		return
	var started := await force(arena, boss, 7.5, 74.0, true)
	# Two real steps (the pieces are in the field), then the composition move;
	# the 30-step timeline to the warning still is unchanged.
	await step(2)
	var snapshot := reframe_quake(arena, boss, QUAKE_FRAME)
	await step(28)
	var pieces := quake_nodes(arena)
	var warning_ok := started and pieces.size() == 6 and same_quake(arena, boss, snapshot, true)
	for hazard in pieces:
		warning_ok = warning_ok and int(hazard.get("phase")) == 0 and view_of(hazard).danger_visible()
	check(warning_ok, "%s quake: six real pieces, all WARNING in the field and drawn as warnings; centre / gap axis / six arcs unchanged after the reframing (player %s)"
		% [tag, str((arena.player as Node3D).global_position)])
	await capture("quake-warning-%s" % tag, size_value, "WINDUP: the six exact bands warn, cracks growing; gaps open")
	var first := piece_of_ring(arena, boss, 0, 0)
	if first != null:
		await quake_proof(arena, boss, first, "quake-warning-%s" % tag)
	for ring in range(3):
		var found := await step_until(func() -> bool: return piece_of_ring(arena, boss, ring, 1) != null, 120)
		await step(1)
		var hazard := piece_of_ring(arena, boss, ring, 1)
		check(found and hazard != null and view_of(hazard).ground_phase == Art.PHASE_ACTIVE and same_quake(arena, boss, snapshot, false),
			"%s quake: ring %d is ACTIVE on its own field clock and drawn active; the snapshot is unchanged" % [tag, ring])
		if hazard == null:
			continue
		await capture("quake-ring%d-active-%s" % [ring, tag], size_value, "ring %d ACTIVE: heaved band and slabs, other rings in their own phases" % ring)
		await quake_proof(arena, boss, hazard, "quake-ring%d-active-%s" % [ring, tag])
		if ring == 1:
			upright_proof(arena, view_of(hazard).view_node(), Art.Kind.SLAB, "quake-ring%d-active-%s" % [ring, tag])
	var fading := await step_until(func() -> bool: return piece_of_ring(arena, boss, 2, 2) != null, 60)
	await step(1)
	var faded := piece_of_ring(arena, boss, 2, 2)
	check(fading and faded != null and view_of(faded).ground_phase == Art.PHASE_FADING and not view_of(faded).danger_visible()
		and same_quake(arena, boss, snapshot, false), "%s quake: the last ring FADES naturally into harmless rubble; the snapshot is unchanged" % tag)
	if faded != null:
		await capture("quake-fading-%s" % tag, size_value, "ring 2 FADING: harmless rubble and collapsing slabs")
		await quake_proof(arena, boss, faded, "quake-fading-%s" % tag)
	check_clock("%s quake" % tag)


# --------------------------------------------------------------- combined --

func _combined(size_value: Vector2i, tag: String) -> void:
	# (a) A real quake: six poison puddles requested so their ACTIVE phase is
	# mid-window when ring 1 is ACTIVE (6 quake + 6 poison = the 12-node cap).
	var arena: Node = await new_arena(9404)
	var boss := await stage_boss(arena, 2)
	if boss == null:
		check(false, "%s combined: a real escalated boss" % tag)
		return
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var tune: AbominationEscalation = boss.get("escalation_tune")
	var rate := float(Engine.physics_ticks_per_second)
	# Gap axis ~ south: the TESTED ring-1 arc (the one centred on axis - 90 deg)
	# faces east, clear of the upper-left HUD and the top boss bar.
	var started := await force(arena, boss, 7.5, 93.0, true)
	var center: Vector3 = boss.get("quake_center")
	var axis: float = boss.get("quake_gap_bearing")
	var tested_bearing := wrapf(axis - PI * 0.5, -PI, PI)
	var along := Vector3(cos(tested_bearing), 0.0, sin(tested_bearing))
	var across := Vector3(-along.z, 0.0, along.x)
	var ring_one := tune.ring_warning(1) + 0.5 * tune.quake_active_seconds
	var lead := puddle.warning_seconds + 0.5 * minf(puddle.active_seconds, 1.0)
	var request_tick := maxi(0, roundi((ring_one - lead - float(boss.get("state_time"))) * rate))
	var target_tick := roundi((ring_one - float(boss.get("state_time"))) * rate)
	var accepted := 0
	var snapshot := {}
	var spots: Array[String] = []
	for tick in range(target_tick + 1):
		if tick == COMBINED_FRAME_TICK:
			# Composition AFTER the real snapshot: the player (camera) stands
			# in the free annulus on the side opposite the tested arc.
			snapshot = reframe_quake(arena, boss, -along * COMBINED_PLAYER_BACK)
		if tick == request_tick:
			for entry: Vector2 in COMBINED_POISON:
				var angle := tested_bearing + deg_to_rad(entry.y)
				# All six on the far half, >= 6 m from the tested band (radius
				# 2.2 + 0.8 m drawn cover), so the tested arc stays readable.
				var spot := center + Vector3(cos(angle), 0.0, sin(angle)) * entry.x
				spots.append("%.2f,%.2f" % [spot.x, spot.z])
				accepted += 1 if arena.hazards.request_hazard(puddle, spot) else 0
			arena.hazards.flush_now()
		if tick == target_tick:
			break
		await step(1)
	# Cure and Shard beside the player, on the poison side (clear of the tested arc).
	var cure: Node3D = arena.cures.spawn_cure(center - along * 3.6 + across * 2.4, false)
	var shard_id: int = arena.shards.drop(center - along * 3.6 - across * 2.4, 6)
	var live_quake := 0
	var active_poison := 0
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		var hazard_id := (hazard.get("definition") as HazardDefinition).id
		if hazard_id == QUAKE_ID and bool(hazard.call("is_live")):
			live_quake += 1
		elif hazard_id == puddle.id and bool(hazard.call("can_infect")):
			active_poison += 1
	var active_piece := piece_toward(arena, boss, 1, 1, tested_bearing)
	var ring_active := active_piece != null
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	print("info: %s combined-quake request_tick=%d target_tick=%d accepted=%d live_quake=%d active_poison=%d nodes=%d tested_arc_mid=%.1f deg poison=%s"
		% [tag, request_tick, target_tick, accepted, live_quake, active_poison, arena.hazards.get_child_count(),
		rad_to_deg(tested_bearing), str(spots)])
	check(started and request_tick > COMBINED_FRAME_TICK and accepted == 6 and ring_active and active_poison == 6
		and arena.hazards.get_child_count() <= 12 and cure != null and on_screen(camera, hero.global_position)
		and on_screen(camera, cure.global_position) and not shard.is_empty() and same_quake(arena, boss, snapshot, false),
		"%s combined: ring 1 ACTIVE + 6 active poison within the real 12-node cap, player / Cure / Shard present; quake snapshot unchanged after the reframing" % tag)
	await capture("combined-quake-poison-%s" % tag, size_value, "a real Grave Quake ring ACTIVE beside six active poison puddles (staged ticks), player, Cure, Shard",
		{"poison": spots, "tested_arc_mid_deg": rad_to_deg(tested_bearing)})
	if active_piece != null:
		await quake_proof(arena, boss, active_piece, "combined-quake-poison-%s" % tag)
	check_clock("%s combined quake" % tag)
	# (b) A real charge WINDUP with an ACTIVE slam + 6 pulses + 5 poison.
	arena = await new_arena(9405)
	boss = await stage_boss(arena, 1)
	if boss == null:
		check(false, "%s combined: a real stage-1 boss" % tag)
		return
	hero = arena.player
	# The player stands where force() will put it (12 m at -33 deg; no physics
	# runs in between), so every hazard is requested around the real target.
	var load_charge_bearing := deg_to_rad(-33.0)
	hero.global_position = Vector3(boss.global_position.x, hero.global_position.y, boss.global_position.z) \
		+ Vector3(cos(load_charge_bearing), 0.0, sin(load_charge_bearing)) * 12.0
	var slam_def := load(SLAM) as HazardDefinition
	var pulse_def := load(PULSE) as HazardDefinition
	# Lane axis from the player toward the boss: (-0.84, 0.54); its normal
	# (0.54, 0.84). The slam ring (centre + 4.4 + 1.3 m) and the poison discs
	# stay >= 1.9 m clear of the 1.6 m lane half width.
	var slam_center := hero.global_position + Vector3(8.0, 0.0, 4.0)
	var requests := 0
	accepted = 0
	requests += 1
	accepted += 1 if arena.hazards.request_hazard(slam_def, slam_center) else 0
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		requests += 1
		accepted += 1 if arena.hazards.request_hazard(pulse_def, slam_center + Vector3(cos(angle), 0.0, sin(angle)) * 4.4) else 0
	for index in range(5):
		requests += 1
		accepted += 1 if arena.hazards.request_hazard(puddle, hero.global_position + Vector3(-2.0 - 2.2 * float(index), 0.0, -5.0)) else 0
	arena.hazards.flush_now()
	# The real charge decision on the next legal tick; the slam's REAL warning
	# then runs out while the committed lane is still drawn (windup or sprint).
	var slam_node: Node = null
	for hazard: Node in arena.hazards.get_children():
		if (hazard.get("definition") as HazardDefinition).id == slam_def.id:
			slam_node = hazard
	started = await force(arena, boss, 12.0, -33.0, false)
	var slam_live := await step_until(func() -> bool: return is_instance_valid(slam_node) and bool(slam_node.call("can_infect")), 150)
	await step(2)
	var active_poison_b := 0
	var live_pulses := 0
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		var hazard_id := (hazard.get("definition") as HazardDefinition).id
		if hazard_id == puddle.id and bool(hazard.call("can_infect")):
			active_poison_b += 1
		elif hazard_id == pulse_def.id and bool(hazard.call("is_live")):
			live_pulses += 1
	var lane_phase := fx_of(boss).lane_phase()
	print("info: %s combined-charge accepted=%d/%d slam_active=%s pulses_live=%d poison_active=%d nodes=%d state=%s lane=%d" % [tag,
		accepted, requests, str(slam_live), live_pulses, active_poison_b, arena.hazards.get_child_count(), state_name(boss), lane_phase])
	check(started and slam_live and (state_of(boss) == S_WINDUP or state_of(boss) == S_ATTACK) and lane_exact(boss)
		and (lane_phase == Art.PHASE_WARNING or lane_phase == Art.PHASE_COMMITTED) and accepted == 12 and requests == 12
		and live_pulses == 6 and active_poison_b == 5 and arena.hazards.get_child_count() == 12,
		"%s combined: a real charge lane over an ACTIVE slam, six pulses and five active poison at the 12-node cap" % tag)
	await capture("combined-charge-lava-poison-%s" % tag, size_value, "a real charge lane (windup or sprint) over an ACTIVE slam, six pulses and five poison (staged request tick)")
	await lane_proof(arena, boss, "combined-charge-lava-poison-%s" % tag)
	check_clock("%s combined charge" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(9505)
	var boss := await stage_boss(arena, 2)
	if boss == null:
		check(false, "sequence: a real escalated boss")
		return
	var captures_before := captures
	var started := await force(arena, boss, 12.0, 41.0, false)
	var lane_phases := {}
	var gaps_ok := true
	var previous := {}
	for index in range(CHARGE_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		lane_phases[fx_of(boss).lane_phase()] = true
		await capture("seq-charge-%03d" % index, size_value, "every 5 physics steps (12 fps, measured): WINDUP -> ATTACK -> RECOVERY",
			{"state": state_name(boss)})
		await step(SEQUENCE_STEPS)
	check(started and lane_phases.has(Art.PHASE_WARNING) and lane_phases.has(Art.PHASE_COMMITTED),
		"sequence: the lane went WARNING -> COMMITTED (%s)" % str(lane_phases.keys()))
	await until_state(boss, S_APPROACH, 300)
	started = await force(arena, boss, 7.5, 41.0, true)
	var phases := {}
	previous = {}
	for index in range(QUAKE_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		for hazard in quake_nodes(arena):
			phases[view_of(hazard).ground_phase] = true
		await capture("seq-quake-%03d" % index, size_value, "every 5 physics steps: WARNING -> rings ACTIVE in order -> FADING",
			{"state": state_name(boss)})
		await step(SEQUENCE_STEPS)
	check(started and phases.has(Art.PHASE_WARNING) and phases.has(Art.PHASE_ACTIVE) and phases.has(Art.PHASE_FADING),
		"sequence: the quake views went WARNING -> ACTIVE -> FADING (%s)" % str(phases.keys()))
	check(gaps_ok, "sequence: consecutive frames are exactly %d steps apart on both clocks" % SEQUENCE_STEPS)
	check(not rendering() or captures - captures_before == CHARGE_FRAMES + QUAKE_FRAMES,
		"sequence: all %d frames were written (%d)" % [CHARGE_FRAMES + QUAKE_FRAMES, captures - captures_before])
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func _far_origin(size_value: Vector2i) -> void:
	for file_name: String in FAR_TARGETS:
		var target: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(9606)
		var hero: Node3D = arena.player
		hero.global_position = Vector3(target.x, hero.global_position.y, target.z)
		hero.set("velocity", Vector3.ZERO)
		await step(4, true)
		var feet := hero.global_position
		check(absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT,
			"%s: the player really stands at %s, beyond the old +-%d m box" % [file_name, str(feet), int(OLD_CULL_EXTENT)])
		var boss := await stage_boss(arena, 2)
		if boss == null:
			check(false, "%s: a real boss far away" % file_name)
			continue
		var started := await force(arena, boss, 7.5, 12.0, true)
		# Same 90-step timeline; the composition move two steps after the snapshot.
		await step(2)
		var snapshot := reframe_quake(arena, boss, QUAKE_FRAME)
		await step(int(1.5 * 60.0) - 2)
		var framed := hero.global_position
		check(same_quake(arena, boss, snapshot, true) and (absf(framed.x) > OLD_CULL_EXTENT or absf(framed.z) > OLD_CULL_EXTENT),
			"%s: after the reframing the player still stands far away (%s); centre / gap axis / six arcs unchanged" % [file_name, str(framed)])
		var quad := Art.upright_quad().get_aabb()
		var corners := 0
		var outside := 0
		var drawn := 0
		_refresh_all()
		for view in upright_views():
			var box: AABB = view.custom_aabb
			drawn += view.multimesh.visible_instance_count
			for index in range(view.multimesh.visible_instance_count):
				var instance := view.multimesh.get_instance_transform(index)
				for corner: Vector3 in [quad.position, quad.position + Vector3(quad.size.x, 0.0, 0.0),
						quad.position + Vector3(0.0, quad.size.y, 0.0), quad.position + Vector3(quad.size.x, quad.size.y, 0.0)]:
					corners += 1
					if not box.has_point(instance * corner):
						outside += 1
		check(rendering() and started and drawn >= 2 and corners == drawn * 4 and outside == 0,
			"%s: every READ-BACK quad corner (%d) lies inside its view's local custom_aabb (%d outside)" % [file_name, corners, outside])
		var enclosed := true
		for hazard in quake_nodes(arena):
			var piece: HazardShape = hazard.get("shape")
			var ground := view_of(hazard).ground_node()
			var node_box := ground.global_transform * ground.get_aabb()
			for sample in range(16):
				var angle := piece.start_angle + piece.sweep * float(sample) / 15.0
				for radius: float in [piece.inner_radius, piece.outer_radius]:
					var flat := piece.anchor + Vector2(cos(angle), sin(angle)) * radius
					enclosed = enclosed and node_box.grow(0.001).has_point(Vector3(flat.x, node_box.get_center().y, flat.y))
		check(enclosed and quake_nodes(arena).size() == 6, "%s: every quake ground node's bounds enclose its exact band far from the origin" % file_name)
		await capture(file_name, size_value, "debug placement beyond +-2048 m: a real quake far from the origin (player reframed beside the snapshotted centre)",
			{"player_placed": str(feet), "player_framed": str(framed)})
		var piece_now: Node3D = null
		for hazard in quake_nodes(arena):
			if view_of(hazard).danger_visible() and on_screen(arena.camera, hazard.global_position + Vector3(0.0, 0.0, 0.1)):
				piece_now = hazard
		if piece_now == null and not quake_nodes(arena).is_empty():
			piece_now = quake_nodes(arena)[0]
		if piece_now != null:
			await quake_proof(arena, boss, piece_now, file_name)
		else:
			check(false, "%s: a quake piece exists for the far-origin proof" % file_name)
	check_clock("farorigin")


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	await set_window(Vector2i(1280, 720))
	var arena: Node = await new_arena(9707)
	var boss := await stage_boss(arena, 2)
	if boss == null:
		check(false, "load: a real escalated boss")
		return
	var hero: Node3D = arena.player
	var slam := load(SLAM) as HazardDefinition
	var pulse := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	# The boss's REAL pattern ids (the escalated copy includes the quake).
	var quake_attack: StringName = &"boss_quake"
	var charge_attack: StringName = &"boss_charge"
	for pattern: BossAttackPattern in (boss.get("boss") as BossDefinition).patterns:
		if int(pattern.kind) == BossAttackPattern.Kind.QUAKE:
			quake_attack = pattern.id
		elif int(pattern.kind) == BossAttackPattern.Kind.CHARGE:
			charge_attack = pattern.id
	var staged := {"quake_frames": 0, "charge_frames": 0, "quake_attack_at_s": -1.0, "charge_attack_at_s": -1.0}
	paused = false
	var frame_usec := PackedInt64Array()
	var peaks := {"draw_calls": 0, "boss_drawn": 0, "quake_drawn": 0, "hazards": 0, "live_quake": 0, "live_poison": 0}
	var next_hazard := 1.0
	var started := Time.get_ticks_usec()
	var last := started
	var elapsed := 0.0
	while elapsed < LOAD_SECONDS:
		await process_frame
		var now := Time.get_ticks_usec()
		frame_usec.append(now - last)
		last = now
		elapsed = float(now - started) / 1000000.0
		if is_instance_valid(boss) and state_of(boss) == S_APPROACH:
			boss.set("cooldown_remaining", minf(float(boss.get("cooldown_remaining")), 0.3))
			# STAGED DECISIONS (legacy escalation load): only the player's range
			# and the boss's own skip rule; the boss still decides, every gate
			# (cooldown, visibility, quake resolution, anti-repeat) stays real.
			var done: Dictionary = boss.get("attacks_by_id")
			var range_m := 0.0
			if int(done.get(quake_attack, 0)) == 0:
				range_m = LOAD_QUAKE_RANGE
				boss.set("quake_skips", 99)
				staged["quake_frames"] = int(staged["quake_frames"]) + 1
			elif int(done.get(charge_attack, 0)) == 0:
				range_m = LOAD_CHARGE_RANGE
				staged["charge_frames"] = int(staged["charge_frames"]) + 1
			if range_m > 0.0:
				var toward := hero.global_position - boss.global_position
				toward.y = 0.0
				if toward.length_squared() < 0.01:
					toward = Vector3.RIGHT
				toward = toward.normalized() * range_m
				hero.global_position = Vector3(boss.global_position.x + toward.x, hero.global_position.y, boss.global_position.z + toward.z)
		if is_instance_valid(boss):
			var so_far: Dictionary = boss.get("attacks_by_id")
			if float(staged["quake_attack_at_s"]) < 0.0 and int(so_far.get(quake_attack, 0)) > 0:
				staged["quake_attack_at_s"] = snappedf(elapsed, 0.01)
			if float(staged["charge_attack_at_s"]) < 0.0 and int(so_far.get(charge_attack, 0)) > 0:
				staged["charge_attack_at_s"] = snappedf(elapsed, 0.01)
		if elapsed >= next_hazard:
			next_hazard += 2.5
			var center := hero.global_position + Vector3(-6.0, 0.0, 6.0)
			arena.hazards.request_hazard(slam, center)
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + elapsed
				arena.hazards.request_hazard(pulse, center + Vector3(cos(angle), 0.0, sin(angle)) * 4.4)
			for index in range(2):
				arena.hazards.request_hazard(puddle, hero.global_position + Vector3(5.0 + 2.0 * float(index), 0.0, -3.0 + elapsed * 0.1))
		var quake_drawn := 0
		for node: Node in get_nodes_in_group(QuakeView.GROUP):
			quake_drawn += (node as QuakeView).drawn_instances
		var live_quake := 0
		var live_poison := 0
		for hazard: Node in arena.hazards.get_children():
			if hazard.is_queued_for_deletion() or not bool(hazard.call("is_live")):
				continue
			var hazard_id := (hazard.get("definition") as HazardDefinition).id
			live_quake += 1 if hazard_id == QUAKE_ID else 0
			live_poison += 1 if hazard_id == puddle.id else 0
		peaks["draw_calls"] = maxi(int(peaks["draw_calls"]), int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		peaks["boss_drawn"] = maxi(int(peaks["boss_drawn"]), fx_of(boss).drawn_instances if is_instance_valid(boss) else 0)
		peaks["quake_drawn"] = maxi(int(peaks["quake_drawn"]), quake_drawn)
		peaks["hazards"] = maxi(int(peaks["hazards"]), arena.hazards.get_child_count())
		peaks["live_quake"] = maxi(int(peaks["live_quake"]), live_quake)
		peaks["live_poison"] = maxi(int(peaks["live_poison"]), live_poison)
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var fx := fx_of(boss)
	var dropped := 0
	for effect: Variant in fx.overflowed:
		dropped += int(fx.overflowed[effect])
	var attacks: Dictionary = boss.get("attacks_by_id")
	var p50 := float(sorted[count >> 1]) / 1000.0
	var p95 := float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0
	var p99 := float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms peaks=%s attacks=%s dropped_decoration=%d renderer=%s adapter=%s cpu=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, p50, p95, p99, float(sorted[count - 1]) / 1000.0, str(peaks), str(attacks), dropped,
		RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_name(), OS.get_processor_name()])
	print("info: load staging (fixture) quake range %.1f m + skip rule due on %d APPROACH frames, charge range %.1f m on %d APPROACH frames; first quake ATTACK at %.2f s, first charge ATTACK at %.2f s (wall clock, information)"
		% [LOAD_QUAKE_RANGE, int(staged["quake_frames"]), LOAD_CHARGE_RANGE, int(staged["charge_frames"]), float(staged["quake_attack_at_s"]),
		float(staged["charge_attack_at_s"])])
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": p50, "p95_ms": p95, "p99_ms": p99, "peaks": peaks,
		"attacks": attacks, "staging": staged, "dropped_decoration": dropped, "renderer": RenderingServer.get_current_rendering_method(),
		"machine": {"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
			"cpu": OS.get_processor_name(), "threads": OS.get_processor_count()},
		"caps": {"hazard_nodes": 12, "quake_pieces": 6, "poison": 6, "boss_upright": Fx.MAX_UPRIGHT, "quake_upright_per_piece": QuakeView.MAX_UPRIGHT},
		"note": "machine-dependent information, not an FPS promise"}})
	check(count > 10 and attacks.size() >= 1, "the load case ran (%d frames) with real boss attacks %s" % [count, str(attacks)])
	check(int(attacks.get(quake_attack, 0)) >= 1 and int(attacks.get(charge_attack, 0)) >= 1 and int(peaks["live_quake"]) >= 1
		and int(peaks["quake_drawn"]) >= 1,
		"the staged load exercised a real Grave Quake (%d) AND a real charge (%d) with live quake pieces (peak %d) and nonzero quake upright occupancy (peak %d)"
		% [int(attacks.get(quake_attack, 0)), int(attacks.get(charge_attack, 0)), int(peaks["live_quake"]), int(peaks["quake_drawn"])])
	check(int(peaks["hazards"]) <= 12 and int(peaks["live_quake"]) <= 6 and int(peaks["live_poison"]) <= 6,
		"the 12-node cap and the 6 quake / 6 poison kind caps held (%s)" % str(peaks))
	check(int(peaks["boss_drawn"]) <= Fx.MAX_UPRIGHT and int(peaks["quake_drawn"]) <= 6 * QuakeView.MAX_UPRIGHT,
		"renderer instances stayed within their fixed budgets")
	arena.combat.clear_attack_presentation()
	check(fx.live_count() == 0 and fx.lane_phase() == Art.PHASE_HIDDEN, "clearing leaves no boss accent or lane behind")
	check(int(clock_audit["warmup_unmeasured"]) == 0, "no pre-subject warmup step was unmeasured")


func _write_manifest() -> void:
	var path := out_file("manifest.json")
	if path.is_empty():
		return
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/abomination_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps (step(n), audited against the boss renderer clock and Arena.elapsed_time; run with --fixed-fps 60 --max-fps 60).",
			"Every boss was spawned by the real BossDirector (regular stage 1 / escalated stage 2); state, snapshot, lane geometry, quake pieces and the phase each material holds were asserted before each PNG.",
			"Fixture staging: immune player, spawning off, the boss's screen gate forced on, cooldown zeroed / on-screen clock aligned, the quake made due by the boss's own skip rule, a drawn test wall, the player moved back next to the real BURROW, hazards requested at staged ticks, debug placement of the player far from the origin.",
				"Composition: charge stills use a continuous bearing placing boss / stomp / puffs lower-right of the player (away from the upper-left HUD); quake stills move the immune player (camera) beside the snapshotted quake centre two steps after the real windup snapshot, and the unchanged centre / gap axis / arcs are re-asserted before each still.",
				"Load staging: on APPROACH frames the player is placed at 6.5 m with the quake skip rule due until one real quake attacked, then at 12 m (only the charge range fits) until one real charge attacked; the boss itself decides with every other gate real.",
				"UI cover: samples under the real painted HUD rectangles (ui_cover_rects_physical per capture) are counted as ui and never judged by colour.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise. Nobody has judged these images in this package."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures, "captures": manifest}, "  "))
	handle.close()
