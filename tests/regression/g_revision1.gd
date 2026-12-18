extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE REFINEMENTS regression (user playtest corrections; the summary line prints the "G REVISION 1" label) through the
# REAL arena, UltimateController, Player, CombatController, bullets, physics
# and kill pipeline (staging: tests/support/ultimate_pixel_fixture.gd).
# HEADLESS-SAFE: effect records and renderer records only; the transformed
# texels / rendered pixels are proven by tests/visual/g_revision1_visual.gd.
#
#   sun        all 8 aims: every lance of a volley starts at the ONE muzzle
#              point (eye + aim x 0.9 m) and every drawn lance / trail item
#              ends no further back than that origin (young shots included);
#              a moving shooter; 60 shots / s; a muzzle inside a wall fires
#              nothing through it; a 1 s stall stays bounded; cancel clears
#   crossfire  immediate aimed hit in the firing call; a straddled target
#              (configured 4-pellet payload probe through the real
#              Player._fire_trigger_volley) is hit by the aim carrier with ONE
#              pellet's damage, EVEN with a flanker on every pellet ray (its
#              real cluster forms, pellet damage = the normal sum); a LEGAL
#              trigger into a crowd hits the aimed body with its centre
#              pellet and each flanker with its own; one 6-line cluster centred on the
#              REAL impact; 12 x 0.3 D nearest OTHER bodies, the aimed body
#              excluded, one hit per body however many lines; a lethal aimed
#              hit still forms its cluster; a miss fizzles 12 m ahead without
#              damage; walls clip the aim and every line; the Double Blast
#              follow-up adds no cluster; cluster kills are ULTIMATE (no
#              direct hit / proc); bounded rays / scan / tracers; cancel
#   dragon     every incendiary pellet is drawn ONCE by the pixel renderer
#              (sphere, shell, trail hidden), never behind its spawn point in
#              all 8 aims, moves at the real speed; fan sparks; after the
#              window pellets are ordinary again. ENGULFING BODY FIRE on a
#              walker, a tank, an inherited walker and a real boss at once
#              (the pellets' real flight and the spread awaited as a PHYSICAL
#              condition, bounded): layout over the body's SCREEN silhouette
#              under the live camera (foot row on its real bottom, both edges,
#              a crown over the head, the torso window free, sizes from the
#              body), the live items on each capsule's camera-side plane,
#              early / mid / late, pause, cleanup; worst
#              case 32 burns x 9 quads + projectiles inside the buffer. SHOT
#              CAPACITY: a real legal max build at the interval floor stays
#              under the 48 slots with every pellet in the new look; a
#              NON-LEGAL 60-pellet probe degrades to the ordinary visible look
#   titan      the swept band: connected stepped strokes covering the real
#              arc inside the real reach, <= 2 echoes; the hit test unchanged
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/g_revision1.gd
# Prints "G REVISION 1 checks=N failures=M sections=K/K"; exits 1 on failure.
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Declared minimums = the checks each section really contains. sun: the first
# candidate declared 14 but the section was written with 11 checks that
# already cover everything its header promises (8 aims + origin, young
# shots, flash, moving shooter, rate, stall, cancel, walled muzzle); the 14 was
# a miscount, corrected here, no check removed. crossfire +6 (guaranteed aim
# in a crowd), dragon +11 (engulfing body fire, shot capacity).
const SECTION_MINIMUMS := {"sun": 11, "crossfire": 31, "dragon": 18, "titan": 6}
const EPS := 0.01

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


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


func aims() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for index in range(8):
		result.append(Vector3.RIGHT.rotated(Vector3.UP, TAU * float(index) / 8.0))
	return result


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := Fixture.file_stamps(PERSISTED)
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_sun()
	await _test_crossfire()
	await _test_dragon()
	await _test_titan()
	for action: StringName in [&"move_right", &"move_left"]:
		Input.action_release(action)
	Fixture.unpin_aim(gi)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	for frame in range(6):
		await process_frame
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	session.selected_map_id = &"desert_dunes"
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(Fixture.file_stamps(PERSISTED) == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("G REVISION 1 checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func arena_with(ultimate_id: StringName, seed_value: int, character: int = -1) -> Node:
	return await Fixture.build_arena(self, gp, session, ultimate_id, seed_value, character)


# -------------------------------------------------------------------- sun --

func _sun_items_forward(lance: RefCounted, fx: Node) -> Dictionary:
	# Every drawn lance / trail item lies on a REAL shot's travelled segment:
	# its tail (head - direction x drawn length) is not behind that shot's
	# muzzle origin, and its head is not past the shot's head.
	fx.call("refresh")
	var records: Array = lance.call("shot_records")
	var items := 0
	var behind := 0
	var orphan := 0
	for item: Dictionary in fx.call("live_items"):
		var kind := int(item["kind"])
		if kind != PixelArt.Kind.LANCE and kind != PixelArt.Kind.LANCE_TRAIL:
			continue
		items += 1
		var direction: Vector3 = item["direction"]
		var point: Vector3 = item["point"]
		var tail := point - direction * float(item["length"])
		var owner: Dictionary = {}
		for record: Dictionary in records:
			var along := flat(point - (record["origin"] as Vector3)).dot(record["direction"] as Vector3)
			if (record["direction"] as Vector3).is_equal_approx(direction) and along <= float(record["travelled"]) + EPS \
					and flat(point - (record["origin"] as Vector3)).cross(record["direction"] as Vector3).length() < EPS:
				owner = record
				break
		if owner.is_empty():
			orphan += 1
			continue
		if flat(tail - (owner["origin"] as Vector3)).dot(direction) < -EPS:
			behind += 1
	return {"items": items, "behind": behind, "orphan": orphan, "shots": records.size()}


func _test_sun() -> void:
	begin("sun")
	var arena: Node = await arena_with(Catalog.SUN_LANCE, 9101)
	var hero: Node3D = arena.player
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	await physics(2)
	check(await Fixture.activate(self, arena), "Sun Lance activates through the real action")
	var lance: RefCounted = Fixture.effect_of(arena)
	var fx: Node = Fixture.fx_of(arena)
	var all_forward := true
	var all_origin := true
	var young_seen := 0
	for aim in aims():
		Fixture.pin_aim(gi, arena, aim)
		await physics(7)
		var newest := -1
		for record: Dictionary in lance.call("shot_records"):
			newest = maxi(newest, int(record["volley"]))
		var muzzle := hero.global_position + Vector3.UP * Fixture.SHOT_HEIGHT + aim * PixelFx.MUZZLE_FORWARD
		for record: Dictionary in lance.call("shot_records"):
			if int(record["volley"]) == newest:
				all_origin = all_origin and (record["origin"] as Vector3).distance_to(muzzle) < 0.02
				young_seen += 1 if float(record["travelled"]) < PixelArt.head_reach(PixelArt.Kind.LANCE) else 0
		var bounds := _sun_items_forward(lance, fx)
		all_forward = all_forward and int(bounds["items"]) >= int(bounds["shots"]) and int(bounds["behind"]) == 0 \
			and int(bounds["orphan"]) == 0
		print("info: sun aim %s %s" % [str(aim.snapped(Vector3.ONE * 0.01)), str(bounds)])
	check(all_origin, "all 8 aims: every lance of the newest volley starts at the ONE muzzle point eye + aim x 0.9 m")
	check(all_forward, "all 8 aims: every drawn lance / trail lies on its shot's travelled segment, never behind its muzzle origin")
	check(young_seen >= 8, "young shots (shorter than one lance) were present and judged (%d)" % young_seen)
	# Muzzle flash and shots share the origin.
	var flash_ok := false
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.SUN_MUZZLE:
			for shot: Dictionary in lance.call("shot_records"):
				flash_ok = flash_ok or (record["point"] as Vector3).distance_to(shot["origin"] as Vector3) < 0.001
	check(flash_ok, "the muzzle flash sits exactly on a live volley's shot origin")
	# Moving shooter: walking AWAY from the aim and sideways.
	Fixture.pin_aim(gi, arena, Vector3.LEFT)
	Input.action_press(&"move_right")
	var start := hero.global_position
	var moving_ok := true
	for sample in range(4):
		await physics(5)
		var bounds := _sun_items_forward(lance, fx)
		moving_ok = moving_ok and int(bounds["behind"]) == 0 and int(bounds["orphan"]) == 0
	Input.action_release(&"move_right")
	var moved := flat(hero.global_position - start).length()
	check(moved > 1.0 and moving_ok, "a shooter backing away from the aim (%.1f m): still nothing drawn behind any shot's muzzle" % moved)
	var fired_before: int = lance.get("shots_fired")
	await physics(60)
	check(int(lance.get("shots_fired")) - fired_before == 60, "the real rate is unchanged: 60 shots in 60 physics steps")
	# A 1 s stall: bounded catch-up, no shot past its limit.
	var emitted_before: int = lance.get("volleys_emitted")
	lance.call("advance", 1.0, Fixture.context_of(arena))
	var in_limit := true
	for record: Dictionary in lance.call("shot_records"):
		in_limit = in_limit and float(record["travelled"]) <= float(record["limit"]) + 0.0001
	check(int(lance.get("volleys_emitted")) - emitted_before <= 3 and int(lance.call("live_shot_count")) <= 48 and in_limit,
		"a 1 s stall emits at most 3 volleys; <= 48 live records; none past its limit")
	Fixture.controller_of(arena).cancel_for_travel()
	check(int(lance.call("live_shot_count")) == 0 and int(fx.call("live_count")) == 0 and not bool(hero.get("ultimate_attack_locked")),
		"cancel clears every shot record and live item and releases the trigger lock")
	# A muzzle INSIDE a wall: the volley never fires through it.
	var walled: Node = await arena_with(Catalog.SUN_LANCE, 9102)
	var wall_hero: Node3D = walled.player
	Fixture.pin_aim(gi, walled, Vector3.RIGHT)
	# The path to the muzzle (0.9 m ahead) crosses this wall (0.45 .. 0.65 m).
	Fixture.add_wall(walled, wall_hero.global_position + Vector3(0.55, 1.0, 0.0), Vector3(0.2, 3.0, 6.0))
	var hidden := Fixture.spawn(walled, Fixture.TANK, Vector3(4.0, 0.0, 0.0), 50.0)
	await physics(3)
	check(await Fixture.activate(self, walled), "walled Sun Lance activates")
	var walled_lance: RefCounted = Fixture.effect_of(walled)
	await physics(30)
	var far_heads := 0
	for record: Dictionary in walled_lance.call("shot_records"):
		far_heads += 1 if (record["head"] as Vector3).x > wall_hero.global_position.x + 0.66 else 0
	check(near(Fixture.health_lost(hidden), 0.0) and far_heads == 0 and int(walled_lance.get("walls_clipped")) > 0,
		"a wall in front of the barrel stops every lance at once (no shot head beyond it, nothing behind it hit)")
	Fixture.controller_of(walled).cancel_for_travel()


# -------------------------------------------------------------- crossfire --

func _cross_arena(seed_value: int) -> Node:
	var arena: Node = await arena_with(Catalog.CROSSFIRE, seed_value)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	return arena


func _test_crossfire() -> void:
	begin("crossfire")
	var tuning := Catalog.tuning(Catalog.CROSSFIRE)
	var arena: Node = await _cross_arena(9201)
	var hero: Node3D = arena.player
	var aimed := Fixture.spawn(arena, Fixture.TANK, Vector3(12.0, 0.0, 0.0), 500.0)
	var impact_x := 12.0 - float(aimed.call("get_body_radius"))
	var crowd: Array[Node3D] = []
	for offset: Vector3 in Fixture.cluster_crowd(impact_x):
		crowd.append(Fixture.spawn(arena, Fixture.WALKER, offset, 500.0))
	var outside := Fixture.spawn(arena, Fixture.WALKER, Vector3(4.0, 0.0, 9.0), 500.0)
	await physics(2)
	var d := float(Fixture.controller_of(arena).call("reference_damage"))
	check(await Fixture.activate(self, arena), "Crossfire activates")
	var cross: RefCounted = Fixture.effect_of(arena)
	var fx: Node = Fixture.fx_of(arena)
	var pellets := int((hero.call("get_stats") as WeaponStats).projectile_count)
	var direct_before: int = arena.combat.direct_hits
	var tracers_before := int((fx.get("spawned") as Dictionary).get(PixelArt.Kind.TRACER, 0))
	Fixture.fire(arena, Vector3.RIGHT)
	# --- everything below is read inside the firing call's own frame ---
	check(near(Fixture.health_lost(aimed), d / float(pellets), 0.001) and int(cross.get("primary_hits")) == 1,
		"IMMEDIATE aimed hit in the same physics step: exactly ONE pellet's normal damage, no cluster damage on it (%.3f)" % Fixture.health_lost(aimed))
	var impact: Dictionary = cross.call("last_impact")
	var point: Vector3 = impact.get("point", Vector3.INF)
	check(bool(impact.get("primary", false)) and int(impact.get("target", 0)) == aimed.get_instance_id()
		and absf(point.x - (hero.global_position.x + impact_x)) < 0.1 and absf(point.z - hero.global_position.z) < 0.05,
		"the cluster's impact is the REAL contact point on the aimed body's surface")
	var layers: Array = cross.call("last_layers")
	var angles: Array = tuning["line_angles"]
	var geometry_ok := layers.size() == 6
	for index in range(layers.size()):
		var layer: Dictionary = layers[index]
		var span := flat((layer["to"] as Vector3) - (layer["from"] as Vector3))
		var want := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(float(angles[index])))
		geometry_ok = geometry_ok and near(span.length(), 2.0 * float(tuning["line_half_length"]), 0.001) \
			and absf(span.normalized().dot(want)) > 0.9999 and flat((layer["centre"] as Vector3) - point).length() <= 1.0001
	check(geometry_ok, "six finite 12 m crossing lines at 0 / 90 / +-30 / +-60 degrees, each centred within 1 m of the impact")
	var struck := 0
	var refused_far := true
	var worst := 0.0
	var total := 0.0
	for index in range(crowd.size()):
		var lost := Fixture.health_lost(crowd[index])
		total += lost
		worst = maxf(worst, lost)
		if lost > 0.0:
			struck += 1
			refused_far = refused_far and index != 4 and index != 7 and index != 12
	check(struck == 12 and refused_far and int(cross.get("cap_refusals")) == 3,
		"12 OTHER bodies hit, nearest the impact first; the three farthest refused (%d struck)" % struck)
	check(near(worst, 0.3 * d, 0.001) and int(cross.get("ledger_repeats")) > 0 and near(total, 3.6 * d, 0.001),
		"one 0.3 D hit per body although several lines touch some of them (%d repeats); trigger total 3.6 D" % int(cross.get("ledger_repeats")))
	check(near(Fixture.health_lost(outside), 0.0) and int(arena.combat.direct_hits) == direct_before + 1,
		"a body away from every line is untouched; cluster hits are NOT direct weapon hits (one direct hit: the pellet)")
	check(int(cross.get("pellets_resolved")) == pellets and int(arena.bullets.get_child_count()) == pellets
		and int(cross.call("pending_count")) == 0, "every pellet resolved in the call; nothing is held afterwards")
	check(int((fx.get("spawned") as Dictionary).get(PixelArt.Kind.TRACER, 0)) - tracers_before == pellets + 6
		and int(fx.get("clusters_spawned")) == 1, "presentation: one tracer per pellet + ONE 6-line cluster per trigger")
	await physics(30)
	check(near(Fixture.health_lost(aimed), d / float(pellets), 0.001) and near(total, 0.0 + _sum_lost(crowd), 0.001)
		and int(arena.bullets.get_child_count()) == 0, "no late damage: nothing flies and nothing arrives afterwards")
	check(int(cross.get("max_rays_trigger")) <= 3 * 6 + int(tuning["max_occlusion_rays"]) + 8 and int(cross.get("max_scan_seen")) <= 240
		and int(cross.get("max_pending_seen")) <= 32 and int(fx.call("transient_count", PixelArt.Kind.TRACER)) <= 72,
		"bounded: rays %d, scan %d, held pellets %d, tracers <= 72" % [int(cross.get("max_rays_trigger")),
		int(cross.get("max_scan_seen")), int(cross.get("max_pending_seen"))])
	# Double Blast follow-up: instant primary, NO cluster.
	var volleys_before: int = cross.get("volleys_resolved")
	var clusters_before: int = fx.get("clusters_spawned")
	var resolved_before: int = cross.get("pellets_resolved")
	var follow := AttackPayload.from_stats(hero.call("get_stats")).make_follow_up(0.6)
	follow.attack_id = 900001
	hero.call("_fire_volley", Fixture.muzzle(arena), Vector3.RIGHT, follow)
	check(int(cross.get("pellets_resolved")) > resolved_before and int(cross.get("volleys_resolved")) == volleys_before
		and int(fx.get("clusters_spawned")) == clusters_before and int(cross.call("pending_count")) == 0,
		"a Double Blast follow-up volley hits instantly but adds NO cluster")
	cross.call("on_trigger", Fixture.muzzle(arena), Vector3.RIGHT, follow, Fixture.context_of(arena))
	check(int(cross.get("follow_ups_ignored")) >= 1 and int(cross.get("volleys_resolved")) == volleys_before,
		"a follow-up notice is ignored (no recursion, no second cluster)")
	# STRADDLE PROBE (configured payload, NOT a legal build: every legal shotgun
	# fan has an ODD pellet count whose centre pellet flies along the aim): 4
	# pellets fan at +-8.3 / +-25 degrees around a narrow body 10 m out, fired
	# through the REAL Player._fire_trigger_volley (the call a real trigger
	# makes: the salvo, then its trigger_fired notice).
	var probe: Node = await _cross_arena(9202)
	var probe_hero: Node3D = probe.player
	var narrow := Fixture.spawn(probe, Fixture.WALKER, Vector3(10.0, 0.0, 0.0), 500.0)
	await physics(2)
	check(await Fixture.activate(self, probe), "probe Crossfire activates")
	var probe_cross: RefCounted = Fixture.effect_of(probe)
	var straddle := AttackPayload.from_stats(probe_hero.call("get_stats"))
	straddle.projectile_count = 4
	straddle.attack_id = 900002
	var per_pellet := float(probe.ultimates.call("reference_damage")) / float(int((probe_hero.call("get_stats") as WeaponStats).projectile_count))
	var damage_before: float = Fixture.context_of(probe).get("damage_dealt")
	probe_hero.call("_fire_trigger_volley", Fixture.muzzle(probe), Vector3.RIGHT, straddle)
	check(near(Fixture.health_lost(narrow), per_pellet, 0.001) and int(probe_cross.get("carriers_aligned")) == 1
		and int(probe_cross.get("primary_hits")) == 1 and int(probe_cross.get("late_carries")) == 0,
		"a body straddled by the spread is still hit: the nearest held pellet flies the aim ray FIRST, ONE pellet's damage (%.3f)" % Fixture.health_lost(narrow))
	check(near(float(Fixture.context_of(probe).get("damage_dealt")) - damage_before, 0.0, 0.0001),
		"the carrier is one of the trigger's own pellets, not added Ultimate damage (no extra shot)")
	# Lethal aimed hit: the cluster still forms on the captured impact.
	# (xp 0: no level-up modal may interrupt the call.) The neighbour stands on
	# the cluster's cross line 5.4 m beside the impact, outside the pellet fan.
	var victim := Fixture.spawn(probe, Fixture.WALKER, Vector3(-8.0, 0.0, 0.0), 0.01)
	var neighbour := Fixture.spawn(probe, Fixture.WALKER, Vector3(-8.0 + float(victim.call("get_body_radius")), 0.0, 5.4), 500.0)
	Fixture.pin_aim(gi, probe, Vector3.LEFT)
	await physics(2)
	var snapshots_before: int = probe_cross.get("snapshots_taken")
	Fixture.fire(probe, Vector3.LEFT)
	var lethal: Dictionary = probe_cross.call("last_impact")
	var probe_d := float(probe.ultimates.call("reference_damage"))
	check(bool(victim.get("is_dead")) and bool(lethal.get("primary", false)) and near(Fixture.health_lost(neighbour), 0.3 * probe_d, 0.001)
		and int(probe_cross.get("snapshots_taken")) == snapshots_before + 1,
		"a LETHAL aimed hit keeps its impact (snapshotted before any pellet damage): the cluster forms and hits a neighbour")
	await physics(3)
	check(near(Fixture.health_lost(neighbour), 0.3 * probe_d, 0.001),
		"no recursion / proc chain: the neighbour took exactly one cluster hit and nothing later")
	# MISS: nothing on the aim -> the lines show 12 m ahead and fizzle. The
	# ghost stands ON the miss cluster's cross line, between two pellet rays.
	var lost_before := _sum_lost([neighbour, narrow])
	Fixture.pin_aim(gi, probe, Vector3.FORWARD)
	var ghost := Fixture.spawn(probe, Fixture.WALKER, Vector3(4.2, 0.0, -12.0), 500.0)
	await physics(2)
	var misses_before: int = probe_cross.get("misses")
	Fixture.fire(probe, Vector3.FORWARD)
	var miss: Dictionary = probe_cross.call("last_impact")
	var miss_point: Vector3 = miss.get("point", Vector3.INF)
	check(int(probe_cross.get("misses")) == misses_before + 1 and not bool(miss.get("primary", true))
		and near(flat(miss_point - Fixture.muzzle(probe)).length(), float(tuning["miss_distance"]), 0.001),
		"a miss: the cluster is shown exactly 12 m ahead")
	check(near(Fixture.health_lost(ghost), 0.0) and near(_sum_lost([neighbour, narrow]), lost_before),
		"a fizzling miss deals no secondary damage, even to a body ON its lines (no fabricated target)")
	Fixture.controller_of(probe).cancel_for_travel()
	check(int(probe_cross.call("pending_count")) == 0 and probe_cross.call("last_layers").is_empty(), "cancel leaves nothing held")
	# WALLS: across the aim (the miss sits on the wall) and beside the impact.
	var walled: Node = await _cross_arena(9203)
	var wall_hero: Node3D = walled.player
	Fixture.add_wall(walled, wall_hero.global_position + Vector3(4.0, 1.0, 0.0), Vector3(0.5, 3.0, 16.0))
	var behind := Fixture.spawn(walled, Fixture.TANK, Vector3(7.0, 0.0, 0.0), 200.0)
	await physics(3)
	check(await Fixture.activate(self, walled), "walled Crossfire activates")
	var walled_cross: RefCounted = Fixture.effect_of(walled)
	Fixture.fire(walled, Vector3.RIGHT)
	var on_wall: Dictionary = walled_cross.call("last_impact")
	var clipped := true
	for layer: Dictionary in walled_cross.call("last_layers"):
		for end: Vector3 in [layer["to"] as Vector3, layer["from"] as Vector3]:
			clipped = clipped and end.x <= wall_hero.global_position.x + 3.76
	check(near(Fixture.health_lost(behind), 0.0) and not bool(on_wall.get("primary", true)) and clipped
		and (on_wall["point"] as Vector3).x <= wall_hero.global_position.x + 3.76,
		"a wall across the aim: nothing behind it is hit; the fizzle sits on the wall and no line passes it")
	Fixture.controller_of(walled).cancel_for_travel()
	var sided: Node = await _cross_arena(9204)
	var side_hero: Node3D = sided.player
	var side_aimed := Fixture.spawn(sided, Fixture.TANK, Vector3(6.0, 0.0, 0.0), 500.0)
	var side_x := 6.0 - float(side_aimed.call("get_body_radius"))
	Fixture.add_wall(sided, side_hero.global_position + Vector3(6.0, 1.0, 2.5), Vector3(6.0, 3.0, 0.5))
	var shielded := Fixture.spawn(sided, Fixture.WALKER, Vector3(side_x, 0.0, 4.0), 500.0)
	var open_side := Fixture.spawn(sided, Fixture.WALKER, Vector3(side_x, 0.0, -4.0), 500.0)
	await physics(3)
	check(await Fixture.activate(self, sided), "side-walled Crossfire activates")
	Fixture.fire(sided, Vector3.RIGHT)
	var side_d := float(sided.ultimates.call("reference_damage"))
	check(near(Fixture.health_lost(open_side), 0.3 * side_d, 0.001) and near(Fixture.health_lost(shielded), 0.0),
		"a wall beside the impact clips only ITS side of a line: no hidden hit across it")
	Fixture.controller_of(sided).cancel_for_travel()
	await _cross_flanked()


func _pellet_hits(arena: Node, payload: AttackPayload) -> Array[int]:
	# Every enemy id struck by a REAL pellet of `payload` (null = of every
	# bullet; the resolved bullets stay children until the frame ends).
	var result: Array[int] = []
	for bullet: Node in arena.bullets.get_children():
		if payload == null or bullet.get("payload") == payload:
			var struck_log: Array[int] = bullet.get("hit_log")
			result.append_array(struck_log)
	return result


func _cross_flanked() -> void:
	# GUARANTEED AIM IN A CROWD (user guarantee: an unobstructed damageable
	# enemy under the aim is hit immediately, even in a crowd). Every SIDE
	# pellet ray has its own flanking body, so the side pellets all find other
	# targets first in their own fan.
	var arena: Node = await _cross_arena(9205)
	var hero: Node3D = arena.player
	var stats: WeaponStats = hero.call("get_stats")
	var aimed := Fixture.spawn(arena, Fixture.WALKER, Vector3(10.0, 0.0, 0.0), 500.0)
	# 1) CONFIGURED straddle (4 pellets, NOT a legal count): flankers stand ON
	# all four pellet rays 10 m out, so without the carrier every pellet would
	# be spent on a flanker and the straddled centre would take nothing.
	var flankers: Array[Node3D] = []
	for index in range(4):
		var angle := deg_to_rad(-stats.spread_degrees * 0.5 + stats.spread_degrees * float(index) / 3.0)
		flankers.append(Fixture.spawn(arena, Fixture.WALKER, Vector3.RIGHT.rotated(Vector3.UP, angle) * 10.0, 500.0))
	# 2) LEGAL 5-pellet trigger to the LEFT: a flanker on every side pellet ray.
	var left_aimed := Fixture.spawn(arena, Fixture.WALKER, Vector3(-10.0, 0.0, 0.0), 500.0)
	var left_flankers: Array[Node3D] = []
	for index in range(stats.projectile_count):
		var angle := deg_to_rad(-stats.spread_degrees * 0.5 + stats.spread_degrees * float(index) / float(stats.projectile_count - 1))
		if absf(angle) > 0.001:
			left_flankers.append(Fixture.spawn(arena, Fixture.WALKER, Vector3.LEFT.rotated(Vector3.UP, angle) * 10.0, 500.0))
	await physics(2)
	check(await Fixture.activate(self, arena), "flanked Crossfire activates")
	var cross: RefCounted = Fixture.effect_of(arena)
	var fx: Node = Fixture.fx_of(arena)
	var ctx: RefCounted = Fixture.context_of(arena)
	var per_pellet := float(arena.ultimates.call("reference_damage")) / float(stats.projectile_count)
	var configured := AttackPayload.from_stats(stats)
	configured.projectile_count = 4
	configured.attack_id = 900003
	var direct_before: int = arena.combat.direct_hits
	var damage_before: float = ctx.get("damage_dealt")
	var cluster_before: float = cross.get("cross_damage")
	var clusters_before: int = fx.get("clusters_spawned")
	var all_before := _sum_lost(flankers) + Fixture.health_lost(aimed)
	hero.call("_fire_trigger_volley", Fixture.muzzle(arena), Vector3.RIGHT, configured)
	var struck := _pellet_hits(arena, configured)
	var flankers_struck := 0
	for flanker in flankers:
		flankers_struck += 1 if struck.has(flanker.get_instance_id()) else 0
	var impact: Dictionary = cross.call("last_impact")
	var point: Vector3 = impact.get("point", Vector3.INF)
	var surface_x := hero.global_position.x + 10.0 - float(aimed.call("get_body_radius"))
	var cluster_damage := float(cross.get("cross_damage")) - cluster_before
	var pellet_damage := _sum_lost(flankers) + Fixture.health_lost(aimed) - all_before - cluster_damage
	print("info: flanked straddle struck=%s flankers_struck=%d aimed=%.3f pellets=%.3f cluster=%.3f" % [str(struck.size()),
		flankers_struck, Fixture.health_lost(aimed), pellet_damage, cluster_damage])
	check(near(Fixture.health_lost(aimed), per_pellet, 0.001) and struck.count(aimed.get_instance_id()) == 1
		and flankers_struck == 3 and struck.size() == 4 and int(arena.combat.direct_hits) - direct_before == 4,
		"a straddled centre with a flanker on EVERY pellet ray still takes exactly one pellet (the carrier); the other 3 pellets strike 3 flankers")
	check(bool(impact.get("primary", false)) and int(impact.get("target", 0)) == aimed.get_instance_id()
		and absf(point.x - surface_x) < 0.1 and absf(point.z - hero.global_position.z) < 0.05
		and int(fx.get("clusters_spawned")) == clusters_before + 1,
		"its REAL impact cluster forms on the straddled body's surface")
	check(near(pellet_damage, 4.0 * per_pellet, 0.001) and near(float(ctx.get("damage_dealt")) - damage_before, cluster_damage, 0.0001)
		and cluster_damage <= float(cross.call("trigger_budget")) + 0.0001,
		"budget: the 4 pellets dealt exactly 4 pellets' damage (no added shot); the only Ultimate damage is the bounded cluster")
	await physics(2)
	# The LEGAL trigger: the centre pellet is already on the aim (no turn needed).
	Fixture.pin_aim(gi, arena, Vector3.LEFT)
	await physics(2)
	var aligned_before: int = cross.get("carriers_aligned")
	var flown_before: int = cross.get("carriers_flown")
	Fixture.fire(arena, Vector3.LEFT)
	var left_struck := _pellet_hits(arena, null)
	var every_flank := true
	for flanker in left_flankers:
		every_flank = every_flank and left_struck.count(flanker.get_instance_id()) == 1
	check(near(Fixture.health_lost(left_aimed), per_pellet, 0.001) and left_struck.count(left_aimed.get_instance_id()) == 1
		and every_flank and left_flankers.size() == stats.projectile_count - 1 and left_struck.size() == stats.projectile_count
		and int(cross.get("carriers_flown")) == flown_before + 1
		and int(cross.get("carriers_aligned")) == aligned_before and int(cross.call("pending_count")) == 0,
		"a LEGAL %d-pellet trigger into a crowd: the aimed body takes its centre pellet at once, every flanker its own; nothing held afterwards"
		% stats.projectile_count)
	Fixture.controller_of(arena).cancel_for_travel()
	check(int(cross.call("pending_count")) == 0 and int(cross.get("held_flushed")) == 0,
		"no real trigger ever left a held pellet behind (nothing flushed, nothing pending)")


func _sum_lost(enemies: Array) -> float:
	var total := 0.0
	for enemy: Node in enemies:
		if is_instance_valid(enemy):
			total += Fixture.health_lost(enemy)
	return total


# ----------------------------------------------------------------- dragon --

func _test_dragon() -> void:
	begin("dragon")
	var arena: Node = await arena_with(Catalog.DRAGON_BREATH, 9301)
	var hero: Node3D = arena.player
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	for z: float in [-0.9, 0.9]:
		Fixture.spawn(arena, Fixture.TANK, Vector3(3.0, 0.0, z), 500.0)
	await physics(2)
	check(await Fixture.activate(self, arena), "Dragon Breath activates")
	var dragon: RefCounted = Fixture.effect_of(arena)
	var fx: Node = Fixture.fx_of(arena)
	var pellets := int((hero.call("get_stats") as WeaponStats).projectile_count)
	Fixture.fire(arena, Vector3.RIGHT)
	var handed := 0
	var old_visible := 0
	for bullet: Node in arena.bullets.get_children():
		if not bool(bullet.get("incendiary")):
			continue
		handed += 1 if bool(bullet.get("ultimate_drawn")) else 0
		for path: NodePath in [^"MeshInstance3D", ^"FlameShell", ^"GPUParticles3D"]:
			var part := bullet.get_node_or_null(path) as Node3D
			old_visible += 1 if part != null and part.visible else 0
	check(int(fx.call("dragon_shot_count")) == pellets and handed == pellets and old_visible == 0,
		"every incendiary pellet (%d) is drawn ONCE by the pixel renderer; its old sphere / shell / trail are hidden (%d visible)" % [handed, old_visible])
	check(int(fx.call("transient_count", PixelArt.Kind.FAN_SPARK)) == PixelFx.FAN_SPARKS
		and int(fx.call("transient_count", PixelArt.Kind.DRAGON_FLASH)) == 1 and int(fx.call("transient_count", PixelArt.Kind.EMBER)) == 6
		and int(fx.call("transient_count", PixelArt.Kind.SMOKE)) == 2,
		"the white-hot flash, its embers and smoke are unchanged, joined by %d golden fan sparks" % PixelFx.FAN_SPARKS)
	var before: Array = fx.call("dragon_shot_records")
	await physics(1)
	var after: Array = fx.call("dragon_shot_records")
	var speed_ok := before.size() == after.size() and not after.is_empty()
	for index in range(mini(before.size(), after.size())):
		speed_ok = speed_ok and near(flat((after[index]["point"] as Vector3) - (before[index]["point"] as Vector3)).length(), 32.0 / 60.0, 0.01)
	check(speed_ok, "the real bullets move at their unchanged 32 m/s; the drawn projectiles follow them")
	var all_forward := true
	var judged := 0
	for aim in aims():
		Fixture.pin_aim(gi, arena, aim)
		await physics(2)
		Fixture.fire(arena, aim)
		for step in range(3):
			for record: Dictionary in fx.call("dragon_shot_records"):
				judged += 1
				var tail := (record["point"] as Vector3) - (record["direction"] as Vector3) * float(record["behind"])
				all_forward = all_forward and flat(tail - (record["origin"] as Vector3)).dot(record["direction"] as Vector3) >= -EPS \
					and float(record["behind"]) <= float(record["travelled"]) + EPS
			await physics(1)
	check(all_forward and judged >= 8 * pellets, "all 8 aims: no drawn projectile reaches behind its real spawn point (%d samples)" % judged)
	await physics(30)
	check(int(dragon.get("primary_ignitions")) >= 1 and int(dragon.get("pellets_presented")) >= 9 * pellets,
		"ignition is unchanged (%d primaries); every trigger's pellets were presented" % int(dragon.get("primary_ignitions")))
	(dragon as RefCounted).set("remaining", 0.02)
	await physics(3)
	Fixture.fire(arena, Vector3.RIGHT)
	var plain_visible := 0
	for bullet: Node in arena.bullets.get_children():
		if not bool(bullet.get("incendiary")) and not bool(bullet.get("ultimate_drawn")):
			plain_visible += 1
	check(plain_visible >= pellets and int(fx.call("dragon_shot_count")) == 0,
		"after the window the pellets are ordinary again and nothing is handed over (%d)" % plain_visible)
	Fixture.controller_of(arena).cancel_for_travel()
	await _dragon_body_fire()
	await _dragon_shot_capacity()


func _covers(spans: Array, from: float, to: float) -> bool:
	# true when the Vector2(low, high) intervals cover [from, to] without a gap.
	var reached := from
	var progressed := true
	while progressed and reached < to:
		progressed = false
		for span: Vector2 in spans:
			if span.x <= reached + 0.001 and span.y > reached + 0.001:
				reached = span.y
				progressed = true
	return reached >= to


func _fire_cells(record: Dictionary) -> Array:
	# SCREEN cells (Rect2: x along the camera's right axis, y = up along the
	# camera's up axis, metres relative to the feet's screen point) of the 8
	# tongues and the core flame of one burning body.
	var upright := float(record["upright"])
	var cells: Array = []
	for tongue: Dictionary in record["tongues"]:
		var width := PixelArt.blaze_width(int(tongue["size"]))
		cells.append(Rect2(float(tongue["side"]) - width * 0.5, float(tongue["foot_v"]), width,
			float(tongue["top_v"]) - float(tongue["foot_v"])))
	var core: Rect2i = PixelArt.cell(PixelArt.Kind.FLAME, PixelArt.FLAME_INHERITED if bool(record["inherited"]) else PixelArt.FLAME_PRIMARY, 0)[0]
	var core_size := Vector2(core.size) * PixelArt.PIXEL_SIZE
	cells.append(Rect2(-core_size.x * 0.5, float(record["core_lift"]) * upright, core_size.x, core_size.y))
	return cells


func _fire_layout_ok(record: Dictionary, live_upright: float) -> bool:
	# BODY FIRE LAYOUT of one burning body, judged in its SCREEN silhouette
	# (PixelFx BODY FIRE LAYOUT). The silhouette is recomputed here from the
	# capsule and the LIVE gameplay camera (orthographic: an upright metre shows
	# `upright` metres tall; the capsule's ends are circles of the full radius):
	#   bottom = r x upright - r, top = (h - r) x upright + r, sides +-r.
	# Contract: the foot row stands ON the bottom (both sides); both edges x =
	# +-r are covered without a gap from 15 % of the height to the head's top;
	# the head's top is covered across +-0.5 r and flames rise >= 0.25 m above
	# it; NO cell enters the torso window (+-0.35 r, 50 .. 74 % of the height).
	var tongues: Array = record["tongues"]
	var radius := float(record["radius"])
	var height := float(record["height"])
	var upright := float(record["upright"])
	var bottom := radius * upright - radius
	var top := (height - radius) * upright + radius
	var span := top - bottom
	var cells := _fire_cells(record)
	var ok := tongues.size() == PixelFx.BLAZE_TONGUES and near(upright, live_upright, 0.0001) and live_upright < 0.99
	var feet_left := false
	var feet_right := false
	var highest := -INF
	# (1 mm inset: a cell that only TOUCHES the window's edge is outside it.)
	var window := Rect2(-0.35 * radius + 0.001, bottom + 0.5 * span + 0.001, 0.7 * radius - 0.002, 0.24 * span - 0.002)
	var intruders := 0
	for index in range(cells.size()):
		var cell: Rect2 = cells[index]
		highest = maxf(highest, cell.end.y)
		if index < tongues.size():
			var tongue: Dictionary = tongues[index]
			# The world lift really shows at the screen foot (lift x upright).
			ok = ok and near(float(tongue["lift"]) * upright, float(tongue["foot_v"]), 0.0001)
			if cell.position.y <= bottom + 0.001:
				feet_left = feet_left or float(tongue["side"]) < 0.0
				feet_right = feet_right or float(tongue["side"]) > 0.0
		if cell.intersects(window):
			intruders += 1
	var edges_ok := true
	for edge_x: float in [-radius, radius]:
		var spans: Array = []
		for cell: Rect2 in cells:
			if cell.position.x <= edge_x and cell.end.x >= edge_x:
				spans.append(Vector2(cell.position.y, cell.end.y))
		edges_ok = edges_ok and _covers(spans, bottom + 0.15 * span, top)
	var crown_spans: Array = []
	for cell: Rect2 in cells:
		if cell.position.y <= top - 0.05 and cell.end.y >= top - 0.05:
			crown_spans.append(Vector2(cell.position.x, cell.end.x))
	var head_ok := _covers(crown_spans, -0.5 * radius, 0.5 * radius)
	print("info: body fire layout r=%.2f h=%.2f upright=%.3f silhouette=[%.2f, %.2f] feet=%s/%s edges=%s head=%s above=%.2f window_intruders=%d" % [
		radius, height, upright, bottom, top, str(feet_left), str(feet_right), str(edges_ok), str(head_ok), highest - top, intruders])
	return ok and feet_left and feet_right and edges_ok and head_ok and highest >= top + 0.25 and intruders == 0


func _blaze_items_ok(fx: Node, records: Array) -> bool:
	# The LIVE layer really holds 1 core FLAME + 8 BLAZE tongues per burning
	# body, each tongue on the camera-side plane of ITS body's capsule at its
	# own lift (nudge >= radius + margin, rise = height - radius - lift); the
	# core flame on the axis at its crown lift, CORE_AHEAD in front of that plane.
	var items: Array = fx.call("live_items")
	var matched := 0
	var cores := 0
	for record: Dictionary in records:
		var feet: Vector3 = record["feet"]
		var radius := float(record["radius"])
		var height := float(record["height"])
		var core_lift := float(record["core_lift"])
		for item: Dictionary in items:
			if int(item["kind"]) == PixelArt.Kind.FLAME and (item["point"] as Vector3).distance_to(feet + Vector3.UP * core_lift) <= 0.01 \
					and near(float(item["side"]), 0.0) and float(item["nudge"]) >= radius + PixelFx.BODY_MARGIN + PixelFx.CORE_AHEAD - 0.0001 \
					and near(float(item["rise"]), maxf(height - radius - core_lift, 0.0), 0.0001):
				cores += 1
				break
		for tongue: Dictionary in record["tongues"]:
			var want := feet + Vector3.UP * float(tongue["lift"])
			for item: Dictionary in items:
				if int(item["kind"]) != PixelArt.Kind.BLAZE or (item["point"] as Vector3).distance_to(want) > 0.01 \
						or not near(float(item["side"]), float(tongue["side"]), 0.001):
					continue
				var tone_ok := (int(item["variant"]) >= PixelArt.BLAZE_INHERITED) == bool(record["inherited"])
				if tone_ok and float(item["nudge"]) >= radius + PixelFx.BODY_MARGIN - 0.0001 \
						and near(float(item["rise"]), maxf(height - radius - float(tongue["lift"]), 0.0), 0.0001):
					matched += 1
					break
	return matched == PixelFx.BLAZE_TONGUES * records.size() and cores == records.size() \
		and int(fx.call("live_count", PixelArt.Kind.BLAZE)) == PixelFx.BLAZE_TONGUES * records.size() \
		and int(fx.call("live_count", PixelArt.Kind.FLAME)) == records.size()


func _cast_burning(dragon: RefCounted, cast: Array, heir: Node3D) -> bool:
	# The body-fire cast's REAL burn records: every body burns; the heir's burn
	# is the INHERITED one of the immediate spread, every other one PRIMARY.
	for body: Node3D in cast:
		var burn: Dictionary = dragon.call("burn_of", body)
		if burn.is_empty() or bool(burn["inherited"]) != (body == heir):
			return false
	return true


func _blaze_frames(fx: Node) -> Array:
	var result: Array = []
	for item: Dictionary in fx.call("live_items"):
		if int(item["kind"]) == PixelArt.Kind.BLAZE:
			result.append(int(item["frame"]))
	return result


func _dragon_body_fire() -> void:
	# ENGULFING BODY FIRE on a walker, a tank, an inherited walker and a real
	# boss, simultaneously, through the burn's early / mid / late life.
	var arena: Node = await arena_with(Catalog.DRAGON_BREATH, 9302)
	var walker := Fixture.spawn(arena, Fixture.WALKER, Vector3(3.5, 0.0, -1.0), 500.0)
	var tank := Fixture.spawn(arena, Fixture.TANK, Vector3(3.5, 0.0, 1.2), 500.0)
	# Outside the pellet fan, 2.2 m from the walker: the REAL immediate spread.
	var heir := Fixture.spawn(arena, Fixture.WALKER, Vector3(3.5, 0.0, -3.2), 500.0)
	var boss := Fixture.spawn(arena, ABOMINATION, Vector3(-6.0, 0.0, 0.5), 500.0)
	# STAGING (as ultimates_gameplay): the boss's own FSM is frozen in its
	# targetable APPROACH state; its burn record is applied by the effect's own
	# apply_burn. Only the presentation of that real record is judged here.
	boss.set_physics_process(false)
	boss.set("state", 1)
	await physics(2)
	check(await Fixture.activate(self, arena), "body-fire Dragon Breath activates")
	var dragon: RefCounted = Fixture.effect_of(arena)
	var fx: Node = Fixture.fx_of(arena)
	Fixture.fire(arena, Vector3.RIGHT)
	dragon.call("apply_burn", boss, float(dragon.get("primary_tick")), false, Fixture.context_of(arena))
	# The walker / tank pellets still have to FLY ~3 m at 32 m/s (~6 physics
	# steps) before their real collision ignites them, and the immediate spread
	# to the heir resolves in a later effect step. Wait for that PHYSICAL
	# condition (bounded: 60 steps = 1 s), never for a fixed frame count; no
	# burn is applied by hand to these three.
	var cast := [walker, tank, heir, boss]
	var waited := 0
	while not _cast_burning(dragon, cast, heir) and waited < 60:
		await physics(1)
		waited += 1
	var records: Array = dragon.call("blaze_records")
	var by_id := {}
	for record: Dictionary in records:
		by_id[int(record["id"])] = record
	var all_burning := _cast_burning(dragon, cast, heir)
	print("info: body fire cast burning after %d physics steps (primary ignitions %d, immediate spreads applied %d)" % [waited,
		int(dragon.get("primary_ignitions")), int(dragon.get("spread_applied"))])
	check(all_burning and records.size() == 4 and int(dragon.get("primary_ignitions")) >= 2 and int(dragon.get("spread_applied")) >= 1,
		"four bodies burn AT ONCE: walker and tank (primary, real trigger), a walker by the real immediate spread (inherited), a real boss (%d steps)" % waited)
	var layout_ok := records.size() == 4
	var classes := []
	var live_upright := absf((arena.camera as Camera3D).global_basis.orthonormalized().y.y)
	for body: Node3D in cast:
		var record: Dictionary = by_id.get(body.get_instance_id(), {})
		if record.is_empty():
			layout_ok = false
			continue
		layout_ok = layout_ok and _fire_layout_ok(record, live_upright)
		classes.append(int(((record["tongues"] as Array)[2] as Dictionary)["size"]))
		print("info: body fire r=%.2f h=%.2f tongues=%s" % [float(record["radius"]), float(record["height"]), str(record["tongues"])])
	check(layout_ok and classes == [0, 1, 0, 2],
		"every burning body is engulfed over its COMPLETE screen silhouette: foot tongues on its real bottom, both edges, a crown over the head; the torso window stays free; sizes from the real body (walker S, tank M, boss L: %s)" % str(classes))
	check(_blaze_items_ok(fx, records),
		"the live layer holds 1 core flame + %d BLAZE tongues per body, each on ITS capsule's camera-side plane (depth tested), paler tones for the inherited burn" % PixelFx.BLAZE_TONGUES)
	# EARLY / MID / LATE: the full engulfing stays for the burn's whole life and
	# keeps stepping (frames change).
	var stages_ok := true
	var animated := 0
	var last_frames := _blaze_frames(fx)
	var ticks_seen: Array[int] = []
	# Sample 6 / 10 / 10 flame steps. Allow a one-step clock boundary in either direction without sampling the same frame.
	for wait: int in [36, 60, 60]:
		await physics(wait)
		var now: Array = dragon.call("blaze_records")
		var walker_ticks := -1
		for record: Dictionary in now:
			if int(record["id"]) == walker.get_instance_id():
				walker_ticks = int(record["ticks_left"])
		ticks_seen.append(walker_ticks)
		stages_ok = stages_ok and now.size() == 4 and _blaze_items_ok(fx, now)
		var frames_now := _blaze_frames(fx)
		animated += 1 if frames_now != last_frames else 0
		last_frames = frames_now
	check(stages_ok and animated == 3 and ticks_seen.size() == 3 and ticks_seen[0] >= 4 and ticks_seen[2] <= 2 and ticks_seen[2] >= 1,
		"early / mid / late burn (walker ticks left %s): all four bodies stay fully engulfed and the tongues keep stepping" % str(ticks_seen))
	# PAUSE: nothing steps; cleanup: cancel removes every tongue.
	var paused_frames := _blaze_frames(fx)
	var clock_before := float(fx.call("clock"))
	paused = true
	for frame in range(10):
		await process_frame
	var still := _blaze_frames(fx) == paused_frames and near(float(fx.call("clock")), clock_before)
	paused = false
	Fixture.controller_of(arena).cancel_for_travel()
	check(still and int(fx.call("live_count", PixelArt.Kind.BLAZE)) == 0 and int(fx.call("live_count", PixelArt.Kind.FLAME)) == 0
		and int(dragon.call("burn_count")) == 0,
		"paused: the fire is frozen (same frames, same clock); a cancellation clears every tongue and burn")
	# WORST CASE: 32 live burns (the catalog cap) x 9 quads + a real trigger's
	# projectiles and embers inside the ONE buffer, nothing refused.
	var full: Node = await arena_with(Catalog.DRAGON_BREATH, 9303)
	var many: Array[Node3D] = []
	for index in range(PixelFx.MAX_BURNING_BODIES + 2):
		many.append(Fixture.spawn(full, Fixture.TANK, Vector3(-4.0 - float(index % 6) * 1.6, 0.0, -6.0 + floorf(float(index) / 6.0) * 2.0), 500.0))
	await physics(2)
	check(await Fixture.activate(self, full), "worst-case Dragon Breath activates")
	var full_dragon: RefCounted = Fixture.effect_of(full)
	var full_fx: Node = Fixture.fx_of(full)
	for enemy in many:
		full_dragon.call("apply_burn", enemy, float(full_dragon.get("primary_tick")), false, Fixture.context_of(full))
	var refused_before: int = full_fx.get("live_refused")
	Fixture.fire(full, Vector3.RIGHT)
	await physics(2)
	full_fx.call("refresh")
	print("info: worst body fire burns=%d live=%d drawn=%d shots=%d embers=%d" % [int(full_dragon.call("burn_count")),
		int(full_fx.call("live_count")), int(full_fx.get("drawn_instances")), int(full_fx.get("drawn_dragon_shots")),
		int(full_fx.get("drawn_dragon_embers"))])
	check(int(Catalog.tuning(Catalog.DRAGON_BREATH)["max_burns"]) == PixelFx.MAX_BURNING_BODIES
		and int(full_dragon.call("burn_count")) == PixelFx.MAX_BURNING_BODIES and int(full_dragon.get("burns_overflowed")) == 2
		and int(full_fx.call("live_count")) == PixelFx.MAX_LIVE and PixelFx.MAX_LIVE == PixelFx.MAX_BURNING_BODIES * PixelFx.BODY_QUADS
		and int(full_fx.get("live_refused")) == refused_before
		and int(full_fx.get("drawn_dragon_shots")) == int(full_fx.call("dragon_shot_count")) and int(full_fx.call("dragon_shot_count")) > 0
		and int(full_fx.get("drawn_instances")) <= PixelFx.MAX_INSTANCES
		and PixelFx.MAX_INSTANCES >= PixelFx.MAX_LIVE + PixelFx.MAX_TRANSIENT + PixelFx.MAX_RIBBONS * PixelFx.RIBBON_SEGMENTS
			+ PixelFx.MAX_DRAGON_SHOTS * (1 + PixelFx.DRAGON_SHOT_EMBERS),
		"worst case: 32 burns (2 more refused by the unchanged cap) x %d quads fill the live layer exactly, every live projectile is drawn, the total stays in the %d-instance buffer"
		% [PixelFx.BODY_QUADS, PixelFx.MAX_INSTANCES])
	Fixture.controller_of(full).cancel_for_travel()


func _incendiary_census(arena: Node) -> Vector3i:
	# (live incendiary pellets, handed over with old parts hidden, still in the
	# OLD look with their sphere visible). Never both, never neither.
	var census := Vector3i.ZERO
	for bullet: Node in arena.bullets.get_children():
		if not bool(bullet.get("incendiary")) or bullet.is_queued_for_deletion():
			continue
		census.x += 1
		var core := bullet.get_node_or_null(^"MeshInstance3D") as Node3D
		var shell := bullet.get_node_or_null(^"FlameShell") as Node3D
		var old_visible := (core != null and core.visible) or (shell != null and shell.visible)
		if bool(bullet.get("ultimate_drawn")) and not old_visible:
			census.y += 1
		elif not bool(bullet.get("ultimate_drawn")) and core != null and core.visible:
			census.z += 1
	return census


func _dragon_shot_capacity() -> void:
	# LEGAL HEADROOM of the 48 tracked projectiles, measured on a real legal
	# max build: Extra Pellets 3 (11 pellets), Fast Pump 5, Double Blast 3,
	# Long Shells, triggers at the shotgun's own interval FLOOR (0.45 s).
	var arena: Node = await arena_with(Catalog.DRAGON_BREATH, 9304)
	var hero: Node3D = arena.player
	for id: StringName in [&"fast_pump", &"fast_pump", &"fast_pump", &"fast_pump", &"fast_pump", &"double_blast", &"double_blast",
			&"double_blast", &"extra_pellets", &"extra_pellets", &"extra_pellets", &"long_shells", &"long_shells", &"long_shells",
			&"long_shells", &"long_shells"]:
		hero.call("apply_upgrade", id)
	var stats: WeaponStats = hero.call("get_stats")
	var weapon: WeaponDefinition = hero.get("weapon")
	var floor_seconds := float(hero.call("get_attack_interval_floor"))
	var lifetime := minf(weapon.max_projectile_range, stats.projectile_speed * stats.projectile_lifetime) / stats.projectile_speed
	var follow := ceili(float(weapon.max_projectiles) * weapon.double_blast_pellet_fraction)
	var legal_bound := weapon.max_projectiles + follow if lifetime < floor_seconds and weapon.max_ricochets == 0 \
		else 2 * (weapon.max_projectiles + follow)
	await physics(2)
	check(await Fixture.activate(self, arena), "capacity Dragon Breath activates")
	var fx: Node = Fixture.fx_of(arena)
	var steps_per_trigger := ceili(floor_seconds * 60.0 - 0.0001)
	var peak := 0
	var all_handed := true
	var follow_ups := 0
	var triggers := 0
	for trigger in range(10):
		Fixture.fire(arena, Vector3.RIGHT)
		triggers += 1
		for frame in range(steps_per_trigger):
			var census := _incendiary_census(arena)
			peak = maxi(peak, census.x)
			all_handed = all_handed and census.y == census.x and census.z == 0
			if census.x > stats.projectile_count:
				follow_ups += 1
			await physics(1)
	print("info: dragon legal capacity pellets=%d interval_floor=%.2f lifetime=%.3f follow=%d bound=%d peak=%d overlap_steps=%d" % [
		stats.projectile_count, floor_seconds, lifetime, follow, legal_bound, peak, follow_ups])
	check(stats.projectile_count == weapon.max_projectiles and stats.double_blast_chance > 0.0 and triggers == 10
		and peak <= legal_bound and legal_bound <= PixelFx.MAX_DRAGON_SHOTS and all_handed and int(fx.get("dragon_shots_refused")) == 0,
		"LEGAL max build at the interval floor: peak %d concurrent incendiary pellets <= legal bound %d <= %d tracked slots; EVERY live pellet wears the new look"
		% [peak, legal_bound, PixelFx.MAX_DRAGON_SHOTS])
	# NON-LEGAL ROBUSTNESS PROBE (configured 60-pellet payload, impossible in
	# play): 48 are drawn by the renderer, the rest keep their ORDINARY visible
	# look; no pellet is invisible, none is drawn twice.
	await physics(30)
	var configured := AttackPayload.from_stats(stats)
	configured.projectile_count = 60
	configured.incendiary = true
	configured.attack_id = 900004
	var refused_before: int = fx.get("dragon_shots_refused")
	hero.call("_fire_volley", Fixture.muzzle(arena), Vector3.RIGHT, configured)
	fx.call("refresh")
	var flood := _incendiary_census(arena)
	print("info: dragon non-legal flood %s refused=%d drawn=%d" % [str(flood), int(fx.get("dragon_shots_refused")) - refused_before,
		int(fx.get("drawn_dragon_shots"))])
	check(flood.x == 60 and flood.y == PixelFx.MAX_DRAGON_SHOTS and flood.z == 60 - PixelFx.MAX_DRAGON_SHOTS
		and int(fx.get("dragon_shots_refused")) - refused_before == 60 - PixelFx.MAX_DRAGON_SHOTS
		and int(fx.get("drawn_dragon_shots")) == PixelFx.MAX_DRAGON_SHOTS,
		"NON-LEGAL 60-pellet probe: 48 new-look projectiles all drawn, 12 keep their ordinary visible look (counted); none invisible, none doubled")
	Fixture.controller_of(arena).cancel_for_travel()


# ------------------------------------------------------------------ titan --

func _test_titan() -> void:
	begin("titan")
	var arena: Node = await arena_with(Catalog.TITAN_SCYTHE, 9401)
	var hero: Node3D = arena.player
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	var payload := AttackPayload.from_stats(hero.call("get_stats"))
	var reach := payload.reach * 2.5
	var arc := clampf(payload.arc_degrees * 1.35, payload.arc_degrees, maxf(payload.arc_degrees, 300.0))
	var inside := Fixture.spawn(arena, Fixture.TANK, Vector3(reach * 0.85, 0.0, 0.0), 500.0)
	var beyond := Fixture.spawn(arena, Fixture.TANK, Vector3(reach + 1.2, 0.0, 0.0), 500.0)
	await physics(2)
	check(await Fixture.activate(self, arena), "Titan Scythe activates")
	var fx: Node = Fixture.fx_of(arena)
	Fixture.fire(arena, Vector3.RIGHT)
	check(Fixture.health_lost(inside) > 0.0 and near(Fixture.health_lost(beyond), 0.0),
		"the hit test is unchanged: x2.5 reach hits inside, nothing beyond the real reach")
	var tiles: Array = []
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.SWEEP:
			tiles.append(record)
	var tile_rect: Rect2i = PixelArt.cell(PixelArt.Kind.SWEEP, 0, 0)[0]
	var tile_length := float(tile_rect.size.x) * PixelArt.PIXEL_SIZE
	var half := deg_to_rad(arc * 0.5)
	var radius := reach - 0.15
	var in_shape := not tiles.is_empty()
	var rings := {}
	for record: Dictionary in tiles:
		var offset := flat((record["point"] as Vector3) - hero.global_position)
		var angle := absf(Vector3.RIGHT.signed_angle_to(offset, Vector3.UP))
		in_shape = in_shape and offset.length() <= radius + 0.01 and angle <= half + 0.01
		var ring := snappedf(offset.length(), 0.01)
		if not rings.has(ring):
			rings[ring] = []
		(rings[ring] as Array).append(angle * signf(Vector3.RIGHT.signed_angle_to(offset, Vector3.UP)))
	var connected := rings.size() == PixelFx.SWEEP_RINGS.size()
	var covered := true
	for ring: float in rings:
		var list: Array = rings[ring]
		list.sort()
		for index in range(1, list.size()):
			connected = connected and (float(list[index]) - float(list[index - 1])) * ring <= tile_length + 0.001
		covered = covered and float(list[0]) - tile_length * 0.5 / ring <= -half + 0.6 / ring \
			and float(list[list.size() - 1]) + tile_length * 0.5 / ring >= half - 0.6 / ring
	print("info: titan reach %.2f arc %.0f tiles %d rings %s" % [reach, arc, tiles.size(), str(rings.keys())])
	check(in_shape and tiles.size() <= int(PixelFx.BUDGETS[PixelArt.Kind.SWEEP]),
		"%d swept-band tiles, all INSIDE the real reach and arc (bounded by the SWEEP budget)" % tiles.size())
	check(connected and covered, "four rings of CONNECTED stepped strokes span the whole real arc (no sparse snapshots)")
	await physics(4)
	var shown := 0
	var waiting := 0
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.SWEEP:
			shown += 1 if int(record["frame"]) >= 0 else 0
			waiting += 1 if float(record["age"]) < 0.0 else 0
	check(shown > 0 and waiting > 0 and int(fx.call("echo_count")) <= PixelFx.MAX_ECHOES,
		"the band is revealed progressively with the real swing (%d shown, %d still waiting); at most two echoes" % [shown, waiting])
	Fixture.controller_of(arena).cancel_for_travel()
	check(int(fx.call("transient_count", PixelArt.Kind.SWEEP)) == 0, "cancel clears the band")
