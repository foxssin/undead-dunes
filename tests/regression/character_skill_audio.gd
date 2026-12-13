extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER SKILL AUDIO: trigger ownership of the new skill/bleed cues in REAL
# composed arenas (real Player triggers, swings and dashes, real bullets and
# pellets in real physics frames, enemies spawned through the arena's
# SpawnDirector, the Arena's ONE kill pipeline). Headless.
#
# Attempted events and started voices are counted separately:
#   router   arena.combat.skill_audio: events / gated / bundled / requested /
#            started per routed cue (scripts/audio/character_skill_audio.gd)
#   player   Player counters (steady_ready_transitions, steady_shots,
#            harvest_charges_stored, harvest_swings_empowered)
#   voices   GameAudio.sfx_counts (voices that really started)
#
#   steady      ready cue only on false -> true (never while ready, never in
#               pause), the consumed trigger plays ONE steady_shot instead of
#               gun_shot, Hot Barrel alone plays ONE gun_shot_hot instead of
#               gun_shot (Gunslinger pixel package C1), steady + hot = ONE
#               base report (gun group starts == 1), payload damage unchanged
#   powder      first mark only (renewal, duplicate contact and a PAUSED
#               contact are silent), clustered marks bundle per frame, a blast
#               cue per RESOLVED explosion (enqueue silent, overflow silent,
#               4 per step bundled), kills and the XP drop counted once
#   shrapnel    one scatter cue per trigger (bundled shards), a wall drop is
#               silent, a sting per real shard hit (same-step hits bundled),
#               first-contact damage unchanged, travel with pellets in flight
#               creates nothing and clears the router
#   bleed       one bleed_rend per swing with accepted applications (never one
#               per target), the accepted-refresh semantics of
#               Enemy.apply_bleed (new / no-effect refresh / stronger / longer
#               / cap / rejected), silent ticks (no cue, no bleed_tick voice),
#               a real death spread: ONE quieter inherited cue, the recipient
#               stays INHERITED (no primary stack) and proc-free
#   blood_path  ONE activation cue per dash (several bleeding contacts, many
#               segments), no general bleed cue for the extensions, a healthy
#               contact and a wall-blocked dash are silent, inherited bleed
#               activates too
#   harvest     a stored charge plays harvest_charge once; the consuming swing
#               plays ONE harvest_swing instead of the base swing (hit on
#               three targets, a miss, a Whirlwind), damage +40 % unchanged.
#               Swings use the LEGAL cadence (Player cooldown, never forced)
#               except one documented forced miss. Stores (Player) and starts
#               (GameAudio) are counted separately, with per-stage baselines:
#               a re-charge after max(0.3 s interval, cue length) + margin of
#               REAL time STARTS a cue; a rapid store inside the interval is
#               STORED but throttled (exact throttled +1, started +0) and
#               still consumed by the next swing; empowered reports and
#               travel are checked with the charge group clear.
#               "info: harvest <stage> ..." lines print the deltas.
#   lifecycle   pause freezes queued blasts (no cue while paused, no new cue
#               voice survives the pause cut) and resuming resolves them in
#               active time with per-frame bundling (no backlog burst); a
#               result gates every report; the secured-finale cancellation
#               clears the router; SFX volume 0 / Master mute with exact
#               restoration; Restart frees the old router and starts a fresh
#               one; Title cuts every new cue
#   stress      CONSTANT living crowds (overworld 300 = research clamp, x3
#               characters; Cistern 240 = shipped cap, Reaper) with the
#               fixture as SOLE crowd owner (see character_skill_expansion_
#               load.gd): accounting identity per cue, started <= requested,
#               sampled group voices <= limits (bleed <= 2), start rates
#               bounded by the group intervals, every trigger's ONE weapon
#               report started, UI and warning requests admitted under load,
#               weapon-role starts == consumptions, kills through the
#               death-proc hook once
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE"; an aborted section
# never completes, so the summary "CHARACTER SKILL AUDIO checks=N failures=M
# sections=9/9" then fails and the exit code is 1.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/character_skill_audio.gd
# All four persistence leases are taken BEFORE the first scene; the real
# input/locale/audio/progress files are compared by SHA-256 before and after.
# Autoloads are fetched from /root at runtime. The SceneTree entry preloads only
# scripts that name no autoload (the effect models, DamageSource and the pure
# router); CombatController/Player/Enemy are reached through the composed arena.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ShrapnelField := preload("res://scripts/combat/shrapnel_field.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const SkillAudio := preload("res://scripts/audio/character_skill_audio.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const ENEMY_PATHS := ["res://data/enemies/walker.tres", "res://data/enemies/runner.tres", "res://data/enemies/walker.tres",
	"res://data/enemies/tank.tres"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
# New SoundBank groups (sampled in the stress section) and their limits.
const NEW_GROUPS := {&"skill_blood_path": 1, &"skill_powder_mark": 1, &"skill_powder_blast": 2, &"skill_shrapnel": 1,
	&"skill_shrapnel_hit": 1, &"bleed_apply": 2, &"skill_steady_ready": 1, &"skill_harvest_charge": 1}
# Decorative group -> [cue ids, min_interval seconds] (start-rate bound).
const GROUP_CUES := {&"skill_blood_path": [[&"blood_path_rush"], 0.1], &"skill_powder_mark": [[&"powder_mark_set"], 0.08],
	&"skill_powder_blast": [[&"powder_blast"], 0.07], &"skill_shrapnel": [[&"shrapnel_scatter"], 0.08],
	&"skill_shrapnel_hit": [[&"shrapnel_sting"], 0.1], &"bleed_apply": [[&"bleed_rend", &"bleed_rend_inherited"], 0.1],
	&"skill_steady_ready": [[&"steady_ready"], 0.3], &"skill_harvest_charge": [[&"harvest_charge"], 0.3]}
const DECORATIVE_LIMIT := 10
# Harvest readmission: real-time margin added to max(min_interval, cue length)
# before a second charge cue is expected to START (see _test_harvest).
const HARVEST_CHARGE_GROUP := &"skill_harvest_charge"
const HARVEST_CLEAR_MARGIN_MSEC := 150
const STEPS := 300
const WARMUP_STEPS := 30
const REFILL_PER_STEP := 60
const CORPSE_HEADROOM := 64
const ADMIT_EVERY := 50
const SCENARIOS := [{"name": "overworld-300", "cistern": false, "target": 300, "characters": [0, 2, 1]},
	{"name": "cistern-240", "cistern": true, "target": 240, "characters": [1]}]
const BUILDS := {
	GUNSLINGER: [[&"steady_hand", 3], [&"powder_mark", 3], [&"split_shot", 3], [&"long_barrel", 1], [&"heavy_rounds", 2]],
	SCATTERGUNNER: [[&"backpedal", 3], [&"shrapnel_charge", 3], [&"extra_pellets", 3], [&"fast_pump", 2], [&"double_blast", 1]],
	REAPER: [[&"sharpened_edge", 2], [&"bleeding_edge", 3], [&"blood_path", 3], [&"harvest_swing", 3], [&"sand_step", 1]],
}
# Checks per stress scenario (a Cistern scenario adds isolation, travel,
# arrival and end-of-run quiet) and per section (hand-counted from source).
const STRESS_SCENARIO_CHECKS := 19
const CISTERN_EXTRA_CHECKS := 4
const SECTION_MINIMUMS := {"steady": 18, "powder": 20, "shrapnel": 14, "bleed": 25, "blood_path": 18, "harvest": 20,
	"lifecycle": 28, "stress": 4 * STRESS_SCENARIO_CHECKS + CISTERN_EXTRA_CHECKS + 1}

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var captured: Array = []
var section := ""
var section_counts := {}
var sections_complete := 0
var deaths := {}
var rng := RandomNumberGenerator.new()
var entered_enemies := 0
var stress_scenarios_done := 0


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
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
	rng.seed = 2612
	begin_section("steady")
	await _test_steady()
	end_section()
	begin_section("powder")
	await _test_powder()
	end_section()
	begin_section("shrapnel")
	await _test_shrapnel()
	end_section()
	begin_section("bleed")
	await _test_bleed()
	end_section()
	begin_section("blood_path")
	await _test_blood_path()
	end_section()
	begin_section("harvest")
	await _test_harvest()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("stress")
	await _test_stress()
	end_section()
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	begin_section("teardown")
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	end_section()
	await create_timer(0.3, true, false, true).timeout
	print("CHARACTER SKILL AUDIO checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size() + 1])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() + 1 else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func new_arena(character_index: int) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 9494)
	arena.set("upgrade_seed", 6464)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 5252)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	# The real director path; the actor stands still (instance speed 0).
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": xp},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func place(arena: Node, enemy: Node3D, offset: Vector3) -> void:
	var hero: Node3D = arena.player
	enemy.set("knockback_velocity", Vector3.ZERO)
	enemy.global_position = hero.global_position + offset


func give(arena: Node, id: StringName, ranks: int) -> bool:
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func fire(arena: Node, direction: Vector3) -> void:
	# One REAL trigger/swing through Player._perform_attack.
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "TestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


func record_death(enemy: Node3D) -> void:
	deaths[enemy.get_instance_id()] = int(enemy.get("death_cause"))


func watch_death(enemy: Node3D) -> int:
	enemy.connect(&"defeated", record_death)
	return enemy.get_instance_id()


func death_cause_of(id: int) -> int:
	return int(deaths.get(id, -1))


func routed(arena: Node, table: String, cue: StringName) -> int:
	# A router counter (events / gated / bundled / requested / started).
	var router: RefCounted = arena.combat.skill_audio
	return int(router.call("count", router.get(table), cue))


func played(id: StringName) -> int:
	# Voices GameAudio really started for this ID (never reset by the game).
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func new_cues_playing() -> int:
	var total := 0
	var ids: Array[StringName] = ga.get_playing_sfx()
	var cues: Array[StringName] = SkillAudio.all_cues()
	for id: StringName in ids:
		if cues.has(id):
			total += 1
	return total


func payloads_for(arena: Node, count: int) -> Array:
	# Real trigger payloads (unique attack ids); their bullets never fly.
	var player: Node = arena.player
	if not player.shot_requested.is_connected(capture):
		player.shot_requested.connect(capture)
	var result: Array = []
	for index in range(count):
		captured.clear()
		fire(arena, Vector3.BACK)
		result.append(captured[0][0])
	for bullet: Node in arena.bullets.get_children():
		bullet.queue_free()
	return result


func mark(arena: Node, enemy: Node3D, payloads: Array) -> void:
	for payload: AttackPayload in payloads:
		arena.combat.on_projectile_contact(enemy, payload)


func travel(arena: Node) -> bool:
	arena.travel.debug_enabled = true
	var started := bool(arena.travel.debug_travel_now(true))
	await frames(8)
	return started


# --------------------------------------------------------------- steady --

func _test_steady() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	player.shot_requested.connect(capture)
	check(give(arena, &"steady_hand", 1), "Steady Hand rank 1 applies")
	var transitions: int = player.steady_ready_transitions
	var ready_voices := played(&"steady_ready")
	await physics(steps(1.1))
	check(bool(player.steady_ready) and int(player.steady_ready_transitions) == transitions + 1,
		"1 s of active stillness: ONE false -> true transition")
	check(played(&"steady_ready") == ready_voices + 1, "the ready cue started once")
	await physics(steps(0.7))
	check(int(player.steady_ready_transitions) == transitions + 1 and played(&"steady_ready") == ready_voices + 1,
		"staying ready never repeats the cue (no loop)")
	# Steady only: one stronger report instead of the ordinary one.
	var live: WeaponStats = player.get_stats()
	var gun := played(&"gun_shot")
	var strong := played(&"steady_shot")
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var boosted: AttackPayload = captured[0][0]
	check(played(&"steady_shot") == strong + 1 and played(&"gun_shot") == gun,
		"the consumed trigger plays ONE steady_shot and no gun_shot")
	check(near(boosted.damage, live.damage * (1.0 + live.steady_hand_bonus), 0.0001) and int(player.steady_shots) == 1,
		"the empowered damage is unchanged by audio (%.3f)" % boosted.damage)
	# Plain trigger: the ordinary report.
	fire(arena, Vector3.RIGHT)
	check(played(&"gun_shot") == gun + 1 and played(&"steady_shot") == strong + 1, "an ordinary trigger plays gun_shot")
	# Hot Barrel alone: its own hot report REPLACES gun_shot (Gunslinger pixel
	# package C1; the same gun group), still exactly one report.
	check(give(arena, &"long_barrel", 1), "Hot Barrel (Long Barrel) rank 1 applies")
	var stats: WeaponStats = player.get_stats()
	check(stats.hot_barrel_every > 0 and not bool(player.steady_ready), "Hot Barrel counts triggers; Steady Hand not ready")
	player.hot_barrel_counter = stats.hot_barrel_every - 1
	var salvos: int = player.hot_salvos
	var hot_reports := played(&"gun_shot_hot")
	fire(arena, Vector3.RIGHT)
	check(int(player.hot_salvos) == salvos + 1 and played(&"gun_shot_hot") == hot_reports + 1 and played(&"gun_shot") == gun + 1
		and played(&"steady_shot") == strong + 1, "a hot salvo alone plays ONE gun_shot_hot and no gun_shot")
	# Steady + hot: ONE base report (the stronger one), never two gunshots.
	await physics(steps(1.1))
	check(bool(player.steady_ready) and int(player.steady_ready_transitions) == transitions + 2,
		"ready again (second false -> true transition)")
	player.hot_barrel_counter = stats.hot_barrel_every - 1
	var gun_before := played(&"gun_shot")
	var hot_before := played(&"gun_shot_hot")
	var strong_before := played(&"steady_shot")
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var salvo: AttackPayload = captured[0][0]
	var reports := (played(&"gun_shot") - gun_before) + (played(&"gun_shot_hot") - hot_before) \
		+ (played(&"steady_shot") - strong_before)
	check(salvo.empowered and salvo.steady_bonus > 0.0 and int(player.hot_salvos) == salvos + 2, "a hot + steady trigger")
	check(reports == 1 and played(&"steady_shot") == strong_before + 1,
		"steady + hot starts exactly ONE base report (steady_shot), no duplicate gunshot (%d)" % reports)
	# Moving discards; standing again gives exactly one more transition.
	Input.action_press(&"move_right")
	await physics(3)
	Input.action_release(&"move_right")
	check(not bool(player.steady_ready), "moving discards the charge")
	await physics(steps(1.1))
	check(int(player.steady_ready_transitions) == transitions + 3, "standing again: exactly one more transition")
	# Pause freezes the charge: no cue while paused, no backlog after.
	Input.action_press(&"move_right")
	await physics(3)
	Input.action_release(&"move_right")
	await physics(steps(0.5))
	var paused_transitions: int = player.steady_ready_transitions
	var paused_voices := played(&"steady_ready")
	arena.toggle_pause()
	await frames(90)
	check(int(arena.flow_state) == FLOW_PAUSED and int(player.steady_ready_transitions) == paused_transitions
		and played(&"steady_ready") == paused_voices, "no ready transition or cue while paused (90 frames)")
	check(new_cues_playing() == 0, "the pause cut every new cue voice")
	arena.toggle_pause()
	await physics(steps(0.8))
	check(int(player.steady_ready_transitions) == paused_transitions + 1, "after resume exactly one transition (no backlog)")


# --------------------------------------------------------------- powder --

func _test_powder() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var marks: PowderMarks = arena.combat.powder_marks
	check(give(arena, &"powder_mark", 1), "Powder Mark rank 1 applies")
	# Three REAL triggers mark a Tank; the fourth only renews.
	var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 50.0, 1)
	for shot in range(3):
		fire(arena, Vector3.RIGHT)
		await physics(steps(0.35))
	check(marks.is_marked(tank) and marks.marks_applied == 1, "three real triggers mark the Tank")
	check(routed(arena, "events", SkillAudio.POWDER_MARK) == 1 and routed(arena, "requested", SkillAudio.POWDER_MARK) == 1
		and routed(arena, "started", SkillAudio.POWDER_MARK) == 1, "the first mark: one event, one started cue")
	var renewed := marks.marks_renewed
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.35))
	check(marks.marks_renewed > renewed and routed(arena, "events", SkillAudio.POWDER_MARK) == 1, "a renewal is silent")
	var payloads := payloads_for(arena, 3)
	var walker := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 10.0)
	arena.combat.on_projectile_contact(walker, payloads[0])
	arena.combat.on_projectile_contact(walker, payloads[0])
	check(marks.duplicate_contacts >= 1 and routed(arena, "events", SkillAudio.POWDER_MARK) == 1,
		"partial and duplicate contacts are silent")
	# A contact while PAUSED is refused by the bullet gate: no mark, no event.
	arena.toggle_pause()
	await frames(3)
	arena.combat.on_projectile_contact(walker, payloads[1])
	arena.combat.on_projectile_contact(walker, payloads[2])
	check(not marks.is_marked(walker) and routed(arena, "events", SkillAudio.POWDER_MARK) == 1,
		"contacts while paused mark nothing and report nothing")
	arena.toggle_pause()
	await physics(2)
	# Clustered marks in one frame: five events, ONE request.
	var crowd: Array[Node3D] = []
	for index in range(5):
		crowd.append(spawn(arena, WALKER, Vector3(-3.0 - float(index) * 1.7, 0.0, -3.0), 10.0))
	await physics(2)
	var requested_marks := routed(arena, "requested", SkillAudio.POWDER_MARK)
	for enemy in crowd:
		mark(arena, enemy, payloads)
	check(routed(arena, "events", SkillAudio.POWDER_MARK) == 6 and routed(arena, "requested", SkillAudio.POWDER_MARK) == requested_marks + 1
		and routed(arena, "bundled", SkillAudio.POWDER_MARK) == 4, "five marks in one frame: five events, ONE request, four bundled")
	# Kills: enqueue is silent; each RESOLVED blast is an event (4 per step).
	var kills_before: int = arena.kill_count
	var done_before := marks.explosions_done
	# Step 7 scale contract (Changed-Contracts-DE.md "Fix07"): lethal fixture
	# hits are x100 like enemy HP (Walker x10 = 1000 HP; 50.0 -> 5000.0).
	for enemy in crowd:
		enemy.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)
	check(marks.pending_count() == 5 and routed(arena, "events", SkillAudio.POWDER_BLAST) == 0,
		"five marked kills queue five blasts; the enqueue is silent")
	await physics(4)
	var resolved := marks.explosions_done - done_before
	check(resolved == 5 and routed(arena, "events", SkillAudio.POWDER_BLAST) == resolved,
		"one blast event per RESOLVED explosion (%d)" % resolved)
	check(routed(arena, "requested", SkillAudio.POWDER_BLAST) == 2 and routed(arena, "bundled", SkillAudio.POWDER_BLAST) == 3,
		"4 + 1 blasts in two steps: two requests, three bundled")
	var blast_started := routed(arena, "started", SkillAudio.POWDER_BLAST)
	check(blast_started >= 1 and blast_started <= 2, "started voices (%d) <= requests (group interval decides)" % blast_started)
	check(int(arena.kill_count) == kills_before + 5, "five genuine kills, each counted once")
	# The XP-carrying marked Tank: one kill, one drop, one blast.
	var drops_before: int = arena.shards.model.drops
	var blasts_before := routed(arena, "events", SkillAudio.POWDER_BLAST)
	# Step 7 scale contract (Fix07): Tank x50 = 30000 HP (was 300); 500.0 -> 50000.0.
	tank.call("take_attributed_hit", 50000.0, DamageSource.PROJECTILE)
	await physics(3)
	check(int(arena.kill_count) == kills_before + 6 and int(arena.shards.model.drops) == drops_before + 1,
		"the XP kill dropped its shard exactly once")
	check(routed(arena, "events", SkillAudio.POWDER_BLAST) == blasts_before + 1, "its blast is one more event")
	# Overflow: 33 marked kills, 32 queued, the 33rd overflows silently.
	var flood: Array[Node3D] = []
	for index in range(33):
		flood.append(spawn(arena, WALKER, Vector3(3.0 + float(index % 6) * 1.6, 0.0, -9.0 + floorf(float(index) / 6.0) * 1.6), 1.0))
	await physics(1)
	var overflow_before := marks.overflowed
	var events_before := routed(arena, "events", SkillAudio.POWDER_BLAST)
	var requests_before := routed(arena, "requested", SkillAudio.POWDER_BLAST)
	var done_flood := marks.explosions_done
	# Mark and kill one by one (never more than one live mark, so the 32-mark
	# cap never replaces one): 32 blasts queue, the 33rd overflows.
	for enemy in flood:
		mark(arena, enemy, payloads)
		# Step 7 scale contract (Fix07): 5.0 -> 500.0 against 100 HP Walkers.
		enemy.call("take_attributed_hit", 500.0, DamageSource.PROJECTILE)
	check(marks.overflowed == overflow_before + 1 and marks.pending_count() == 32, "the 33rd blast overflows")
	await physics(12)
	var flood_done := marks.explosions_done - done_flood
	check(flood_done == 32 and routed(arena, "events", SkillAudio.POWDER_BLAST) == events_before + 32,
		"32 resolved blasts are 32 events; the overflow is silent")
	check(routed(arena, "requested", SkillAudio.POWDER_BLAST) - requests_before == 8,
		"32 blasts drained four per step: exactly one request per step (8)")
	check(routed(arena, "started", SkillAudio.POWDER_BLAST) <= routed(arena, "requested", SkillAudio.POWDER_BLAST),
		"started <= requested")
	check(int(arena.kill_count) == kills_before + 6 + 33, "every flood kill (the overflowed one included) counted once")
	var travelled: bool = await travel(arena)
	check(travelled and int(arena.combat.skill_audio.get("clears")) >= 1, "travel clears the router")


# ------------------------------------------------------------- shrapnel --

func _test_shrapnel() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER)
	var field: ShrapnelField = arena.combat.shrapnel
	var hero: Node3D = arena.player
	check(give(arena, &"shrapnel_charge", 1), "Shrapnel Charge rank 1 applies")
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.45))
	check(field.dropped == 2 and routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER) == 2,
		"two real range-end shards: two events")
	check(routed(arena, "requested", SkillAudio.SHRAPNEL_SCATTER) == 1 and routed(arena, "bundled", SkillAudio.SHRAPNEL_SCATTER) == 1,
		"one trigger's shard group is ONE request (the second shard bundled)")
	check(routed(arena, "started", SkillAudio.SHRAPNEL_SCATTER) == 1, "its scatter cue started")
	# Two shards struck in the same step: two events, one request.
	var spots := field.shard_positions()
	var first := spawn(arena, WALKER, spots[0] - hero.global_position, 10.0)
	var second := spawn(arena, WALKER, spots[1] - hero.global_position, 10.0)
	await physics(4)
	check(field.hits == 2 and routed(arena, "events", SkillAudio.SHRAPNEL_STING) == 2, "two real shard hits: two events")
	check(routed(arena, "requested", SkillAudio.SHRAPNEL_STING) <= 2 and routed(arena, "requested", SkillAudio.SHRAPNEL_STING) >= 1
		and routed(arena, "started", SkillAudio.SHRAPNEL_STING) >= 1, "the hits produced at least one, at most two sting requests")
	# Step 7 scale contract (Changed-Contracts-DE.md, "Einheit x100"): 0.75 each -> 75 each.
	check(near(health_lost(first) + health_lost(second), 150.0, 0.0001), "shard damage unchanged in hits (75 each)")
	# A wall stops every pellet: no shard, no event.
	arena.combat.clear_transient_actors(null)
	var wall := add_wall(arena, hero.global_position + Vector3(1.6, 1.5, 0.0), Vector3(0.4, 3.0, 9.0))
	var scatter_events := routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER)
	var dropped_before := field.dropped
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.45))
	check(field.dropped == dropped_before and routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER) == scatter_events,
		"pellets stopped by a wall: no shard and no cue")
	wall.queue_free()
	await physics(2)
	# First-contact shards in a tank line; damage unchanged; one request.
	var tanks: Array[Node3D] = []
	for z in [-1.4, 0.0, 1.4]:
		tanks.append(spawn(arena, TANK, Vector3(3.0, 0.0, z), 20.0))
	var requests := routed(arena, "requested", SkillAudio.SHRAPNEL_SCATTER)
	scatter_events = routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER)
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.2))
	check(routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER) == scatter_events + 2
		and routed(arena, "requested", SkillAudio.SHRAPNEL_SCATTER) == requests + 1, "a new trigger: two drops, one more request")
	await physics(4)
	var tank_damage := 0.0
	for tank in tanks:
		tank_damage += health_lost(tank)
	# Step 7 scale contract (Fix07): 5 pellets 500 + two shards 150 = 650 (was 6.5).
	check(near(tank_damage, 650.0, 0.001), "five pellets + two shards: 650 damage (%.3f)" % tank_damage)
	var accounting := routed(arena, "events", SkillAudio.SHRAPNEL_STING) == routed(arena, "gated", SkillAudio.SHRAPNEL_STING) \
		+ routed(arena, "bundled", SkillAudio.SHRAPNEL_STING) + routed(arena, "requested", SkillAudio.SHRAPNEL_STING)
	check(accounting and routed(arena, "events", SkillAudio.SHRAPNEL_STING) == field.hits, "every shard hit is one accounted event")
	# Travel with pellets in flight: no drop, no cue, the router forgets.
	arena.combat.clear_transient_actors(null)
	await physics(2)
	fire(arena, Vector3.RIGHT)
	dropped_before = field.dropped
	scatter_events = routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER)
	var clears := int(arena.combat.skill_audio.get("clears"))
	var travelled: bool = await travel(arena)
	check(travelled, "travel starts with pellets in flight")
	check(field.dropped == dropped_before and routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER) == scatter_events,
		"travel creates no shard and no cue")
	check(int(arena.combat.skill_audio.get("clears")) > clears and int(arena.combat.skill_audio.call("remembered_triggers")) == 0,
		"travel cleared the router's trigger ids")


# ---------------------------------------------------------------- bleed --

func _test_bleed() -> void:
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1), "Sharpened Edge 1 and Bleeding Edge 1")
	var front := [Vector3(1.6, 0.0, -0.5), Vector3(1.9, 0.0, 0.0), Vector3(1.6, 0.0, 0.5)]
	var targets: Array[Node3D] = []
	for offset: Vector3 in front:
		targets.append(spawn(arena, WALKER, offset, 30.0))
	await physics(2)
	var accepted: int = arena.combat.bleed_applications_accepted
	fire(arena, Vector3.RIGHT)
	check(int(arena.combat.bleed_applications_accepted) == accepted + 3, "one swing: three accepted applications")
	check(routed(arena, "events", SkillAudio.BLEED_REND) == 1 and routed(arena, "requested", SkillAudio.BLEED_REND) == 1
		and routed(arena, "started", SkillAudio.BLEED_REND) == 1, "ONE bleed cue per swing, never one per target")
	var all_bleed := true
	for target in targets:
		if not bool(target.call("has_primary_bleed")):
			all_bleed = false
	check(all_bleed, "all three really bleed")
	# Ticks are silent: no application cue, no bleed_tick voice.
	var tick_voices := played(&"bleed_tick")
	var bled_before := 0.0
	for target in targets:
		bled_before += float(target.get("bleed_damage_taken"))
	await physics(steps(2.2))
	var bled_after := 0.0
	for target in targets:
		bled_after += float(target.get("bleed_damage_taken"))
	check(bled_after > bled_before, "the bleed ticked (%.3f -> %.3f)" % [bled_before, bled_after])
	check(routed(arena, "events", SkillAudio.BLEED_REND) == 1 and routed(arena, "events", SkillAudio.BLEED_REND_INHERITED) == 0,
		"ticks report no application")
	check(played(&"bleed_tick") == tick_voices, "ticks start no bleed_tick voice (silent ticks)")
	# Accepted-refresh semantics (Enemy.apply_bleed's return value).
	arena.combat.clear_transient_actors(null)
	await physics(1)
	var probe := spawn(arena, WALKER, Vector3(-4.0, 0.0, 4.0), 30.0)
	await physics(1)
	check(bool(probe.call("apply_bleed", 2.0, 2.0, 1)), "a new stack is accepted")
	check(not bool(probe.call("apply_bleed", 2.0, 2.0, 1)) and int(probe.call("get_bleed_stack_count")) == 1,
		"an identical refresh at the cap is a silent no-effect refresh (stack unchanged in count)")
	check(not bool(probe.call("apply_bleed", 1.0, 2.0, 1)), "a weaker, equally long replacement is silent")
	check(bool(probe.call("apply_bleed", 3.0, 2.0, 1)), "a stronger replacement is effective")
	await physics(steps(0.6))
	check(bool(probe.call("apply_bleed", 3.0, 2.0, 1)), "after a tick the same stack lasts longer: effective refresh")
	var wide := spawn(arena, WALKER, Vector3(-4.0, 0.0, -4.0), 30.0)
	await physics(1)
	check(bool(wide.call("apply_bleed", 1.0, 2.0, 2)) and bool(wide.call("apply_bleed", 1.0, 2.0, 2)),
		"two stacks below a cap of two are both accepted")
	check(not bool(wide.call("apply_bleed", 1.0, 2.0, 2)) and int(wide.call("get_bleed_stack_count")) == 2,
		"a third identical stack only refreshes at the cap: silent")
	check(not bool(probe.call("apply_bleed", 0.0, 2.0, 1)) and not bool(probe.call("apply_bleed", 2.0, 2.0, 0)),
		"invalid damage or no stack allowance is rejected")
	var dead := spawn(arena, WALKER, Vector3(4.0, 0.0, -4.0), 1.0)
	await physics(1)
	# Step 7 scale contract (Fix07): 50.0 -> 5000.0 against the 100 HP Walker.
	dead.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)
	check(bool(dead.get("is_dead")) and not bool(dead.call("apply_bleed", 2.0, 2.0, 1)), "a dead target is rejected")
	check(routed(arena, "events", SkillAudio.BLEED_REND) == 1, "direct model calls never route a cue (CombatController owns it)")
	# Same-frame repeat swing on the same targets: silent when the cap only refreshes.
	arena.combat.clear_transient_actors(null)
	await physics(1)
	var pair: Array[Node3D] = [spawn(arena, WALKER, front[0], 30.0), spawn(arena, WALKER, front[1], 30.0)]
	await physics(2)
	var cap: int = player.get_stats().bleed_stacks
	fire(arena, Vector3.RIGHT)
	var events_after_first := routed(arena, "events", SkillAudio.BLEED_REND)
	place(arena, pair[0], front[0])
	place(arena, pair[1], front[1])
	var silent_before: int = arena.combat.bleed_applications_silent
	fire(arena, Vector3.RIGHT)
	if cap <= 1:
		check(routed(arena, "events", SkillAudio.BLEED_REND) == events_after_first
			and int(arena.combat.bleed_applications_silent) == silent_before + 2,
			"an immediate second swing only refreshes (cap 1): no cue, two silent applications")
	else:
		check(routed(arena, "events", SkillAudio.BLEED_REND) == events_after_first + 1,
			"an immediate second swing adds stacks below the cap (%d): one more cue" % cap)
	# A real death spread: ONE quieter inherited cue; INHERITED stays inherited.
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var source := spawn(arena, WALKER, Vector3(0.0, 0.0, 2.2), 30.0)
	var recipient := spawn(arena, WALKER, Vector3(2.2, 0.0, 0.8), 30.0)
	await physics(2)
	fire(arena, Vector3.BACK)
	await physics(2)
	check(bool(source.call("has_primary_bleed")) and not bool(recipient.call("has_active_bleed")),
		"a real swing made the source bleed and missed the recipient")
	place(arena, source, Vector3(0.0, 0.0, 2.2))
	place(arena, recipient, Vector3(2.2, 0.0, 0.8))
	source.set("health", 0.01)
	var source_id := watch_death(source)
	var rend_before := routed(arena, "events", SkillAudio.BLEED_REND)
	var transfers_before: int = arena.combat.bleed_spread.transfers
	fire(arena, Vector3.BACK)
	var waited := 0
	while waited < 10 and not bool(recipient.call("has_inherited_bleed")):
		await physics_frame
		waited += 1
	check(death_cause_of(source_id) == DamageSource.MELEE and int(arena.combat.bleed_spread.transfers) == transfers_before + 1,
		"a real MELEE kill spread the bleed once")
	check(routed(arena, "events", SkillAudio.BLEED_REND) == rend_before, "the killing swing applied nothing: no rend")
	check(routed(arena, "events", SkillAudio.BLEED_REND_INHERITED) == 1 and routed(arena, "requested", SkillAudio.BLEED_REND_INHERITED) == 1,
		"the transfer step reports ONE inherited cue")
	check(int(recipient.call("get_bleed_stack_count")) == 0 and bool(recipient.call("has_inherited_bleed")),
		"the recipient bleeds INHERITED only (audio created no primary stack)")
	recipient.set("health", 0.002)
	var recipient_id := watch_death(recipient)
	var spread_before: int = arena.combat.bleed_spread.transfers
	waited = 0
	while waited < steps(0.8) and death_cause_of(recipient_id) < 0:
		await physics_frame
		waited += 1
	await physics(3)
	check(death_cause_of(recipient_id) == DamageSource.INHERITED_BLEED and int(arena.combat.bleed_spread.transfers) == spread_before,
		"the inherited bleed kills proc-free (no new spread)")
	check(routed(arena, "events", SkillAudio.BLEED_REND_INHERITED) == 1 and routed(arena, "events", SkillAudio.BLEED_REND) == rend_before,
		"its ticks and its death report nothing")


# ----------------------------------------------------------- blood path --

func _test_blood_path() -> void:
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	var trail: BloodTrail = arena.combat.blood_trail
	var hero: Node3D = arena.player
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1) and give(arena, &"blood_path", 1),
		"Blood Path 1 (with Bleeding Edge 1)")
	# Three bleeding enemies on the dash line, one healthy beside it.
	var bleeders: Array[Node3D] = []
	for x in [1.5, 3.0, 4.2]:
		var enemy := spawn(arena, WALKER, Vector3(x, 0.0, 0.0), 30.0)
		bleeders.append(enemy)
	var healthy := spawn(arena, WALKER, Vector3(2.4, 0.0, -0.9), 30.0)
	await physics(2)
	for enemy in bleeders:
		enemy.call("apply_bleed", 1.0, 2.0, 1)
	check(not bool(healthy.call("has_active_bleed")), "the side enemy is healthy")
	var rend := routed(arena, "events", SkillAudio.BLEED_REND)
	var dashes := played(&"sand_step")
	var start := hero.global_position
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3.RIGHT)), "Sand Step starts")
	await physics(steps(0.3))
	check(hero.global_position.x - start.x > 3.5, "the dash crossed all three bleeding enemies")
	check(trail.activations == 1 and trail.extensions >= 3, "one activation, three extensions (%d)" % trail.extensions)
	check(routed(arena, "events", SkillAudio.BLOOD_PATH) == 1 and routed(arena, "requested", SkillAudio.BLOOD_PATH) == 1
		and routed(arena, "started", SkillAudio.BLOOD_PATH) == 1, "ONE Blood Path cue for the whole dash")
	check(trail.segment_count() >= 1 and played(&"sand_step") == dashes + 1, "the Sand Step sound stays the dash's own cue")
	check(routed(arena, "events", SkillAudio.BLEED_REND) == rend, "the extensions add no general bleed cue")
	await physics(steps(2.3))
	check(routed(arena, "events", SkillAudio.BLOOD_PATH) == 1, "trail damage and expiry add no cue")
	# A dash past only a healthy enemy: no activation, no cue.
	arena.combat.clear_transient_actors(null)
	hero.global_position = start
	player.velocity = Vector3.ZERO
	await physics(2)
	var calm := spawn(arena, WALKER, Vector3(2.0, 0.0, 0.0), 30.0)
	await physics(2)
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3.RIGHT)), "a dash through a healthy enemy")
	await physics(steps(0.3))
	check(calm != null and trail.activations == 1 and routed(arena, "events", SkillAudio.BLOOD_PATH) == 1,
		"a healthy contact never activates (silent)")
	# A wall-blocked dash with a bleeding enemy behind the wall: silent.
	arena.combat.clear_transient_actors(null)
	hero.global_position = start
	player.velocity = Vector3.ZERO
	await physics(steps(0.4))
	var hidden := spawn(arena, WALKER, Vector3(1.8, 0.0, 0.0), 30.0)
	var wall := add_wall(arena, hero.global_position + Vector3(0.8, 1.5, 0.0), Vector3(0.1, 3.0, 4.0))
	await physics(2)
	hidden.call("apply_bleed", 1.0, 2.0, 1)
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3.RIGHT)), "a dash into a wall")
	await physics(steps(0.3))
	check(trail.activations == 1 and routed(arena, "events", SkillAudio.BLOOD_PATH) == 1, "a blocked dash without contact is silent")
	wall.queue_free()
	await physics(2)
	# Inherited bleed activates too (once), and stays inherited.
	arena.combat.clear_transient_actors(null)
	hero.global_position = start
	player.velocity = Vector3.ZERO
	await physics(steps(0.4))
	var carrier := spawn(arena, WALKER, Vector3(2.0, 0.0, 0.0), 30.0)
	await physics(2)
	check(bool(carrier.call("receive_inherited_bleed", PackedFloat64Array([0.05, 0.05, 0.05, 0.05]), 0.5)),
		"the carrier holds INHERITED bleed only")
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3.RIGHT)), "a dash through the inherited carrier")
	await physics(steps(0.3))
	check(trail.activations == 2 and trail.inherited_activations == 1 and routed(arena, "events", SkillAudio.BLOOD_PATH) == 2,
		"inherited bleed activates: one more cue")
	check(int(carrier.call("get_bleed_stack_count")) == 0, "the carrier stays INHERITED (no primary stack)")
	check(routed(arena, "events", SkillAudio.BLEED_REND) == rend and routed(arena, "events", SkillAudio.BLEED_REND_INHERITED) == 0,
		"no bleed application cue anywhere in Blood Path")


# -------------------------------------------------------------- harvest --

func reset_targets(arena: Node, targets: Array[Node3D], offsets: Array) -> void:
	for index in range(targets.size()):
		place(arena, targets[index], offsets[index])


func swing_ready(arena: Node, limit_seconds: float = 3.0) -> bool:
	# LEGAL cadence: wait (real physics frames) until the Player's own cooldown
	# has run out, exactly the condition of Player._physics_process. Never
	# resets shot_cooldown (unlike fire()). Bounded; false = never ready.
	var player: Node = arena.player
	var budget := steps(limit_seconds)
	while float(player.shot_cooldown) > 0.0 and budget > 0:
		await physics_frame
		budget -= 1
	return float(player.shot_cooldown) <= 0.0


func swing(arena: Node, direction: Vector3) -> void:
	# One REAL swing at the legal cadence (call after swing_ready()).
	arena.player._perform_attack(direction)


func harvest_interval_msec() -> int:
	var entry: Array = GROUP_CUES[HARVEST_CHARGE_GROUP]
	return int(float(entry[1]) * 1000.0)


func charge_clear_msec() -> int:
	# The harvest_charge group admits a new voice once its min_interval has
	# passed AND its single non-stealing voice has ended: the longer of the
	# interval and the rendered cue, plus a real-time margin.
	var stream: AudioStreamWAV = ga.get_sfx_stream(&"harvest_charge")
	var length_msec := int(ceilf(stream.get_length() * 1000.0)) if stream != null else harvest_interval_msec()
	return maxi(harvest_interval_msec(), length_msec) + HARVEST_CLEAR_MARGIN_MSEC


func wait_charge_clear(since_msec: int, limit_seconds: float = 3.0) -> bool:
	# Real physics frames until charge_clear_msec() of REAL time has passed
	# since the last admitted charge start and no charge voice still plays.
	var need := charge_clear_msec()
	var budget := steps(limit_seconds)
	while budget > 0 and (Time.get_ticks_msec() - since_msec < need
			or int(ga.get_active_voice_count(HARVEST_CHARGE_GROUP)) > 0):
		await physics_frame
		budget -= 1
	return Time.get_ticks_msec() - since_msec >= need and int(ga.get_active_voice_count(HARVEST_CHARGE_GROUP)) == 0


func charge_snapshot(player: Node) -> Dictionary:
	# Stores (Player) and starts/refusals (GameAudio) recorded SEPARATELY.
	var stats: Dictionary = ga.stats
	return {"msec": Time.get_ticks_msec(), "stores": int(player.harvest_charges_stored),
		"started": played(&"harvest_charge"), "throttled": int(stats.get("throttled", 0)),
		"voice_limited": int(stats.get("voice_limited", 0)), "pool_refused": int(stats.get("pool_refused", 0)),
		"voices": int(ga.get_active_voice_count(HARVEST_CHARGE_GROUP)), "ready": bool(player.harvest_ready)}


func charge_delta(before: Dictionary, after: Dictionary, key: String) -> int:
	return int(after[key]) - int(before[key])


func print_charge(stage: String, before: Dictionary, after: Dictionary, since_msec: int) -> void:
	# GameAudio refusal deltas are global (hit sounds of the same swing may
	# count too); they are exact only around a lone register_harvest_swing().
	print("info: harvest %s stores=+%d started=+%d throttled=+%d voice_limited=+%d pool_refused=+%d ready=%s since_last_charge_start_ms=%d group_voices=%d" % [
		stage, charge_delta(before, after, "stores"), charge_delta(before, after, "started"), charge_delta(before, after, "throttled"),
		charge_delta(before, after, "voice_limited"), charge_delta(before, after, "pool_refused"), str(after["ready"]),
		int(before["msec"]) - since_msec if since_msec >= 0 else -1, int(after["voices"])])


func _test_harvest() -> void:
	# Every audio expectation uses a baseline taken at its own stage (no
	# cumulative count across an intentionally throttled event).
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	check(give(arena, &"harvest_swing", 1), "Harvest Swing rank 1 applies")
	var front := [Vector3(1.6, 0.0, -0.5), Vector3(1.9, 0.0, 0.0), Vector3(1.6, 0.0, 0.5)]
	var targets: Array[Node3D] = []
	for offset: Vector3 in front:
		targets.append(spawn(arena, WALKER, offset, 30.0))
	await physics(2)
	var base: float = player.get_stats().damage
	var interval_msec := harvest_interval_msec()
	# 1) A legal storing swing: ONE stored charge, its ordinary sound + ONE cue.
	var legal: bool = await swing_ready(arena)
	var scythe := played(&"scythe_swing")
	var before := charge_snapshot(player)
	swing(arena, Vector3.RIGHT)
	var first := charge_snapshot(player)
	print_charge("store1", before, first, -1)
	check(legal and bool(player.harvest_ready) and int(player.harvest_charges_stored) == 1 and charge_delta(before, first, "stores") == 1,
		"three direct targets store one charge")
	check(charge_delta(before, first, "started") == 1 and played(&"scythe_swing") == scythe + 1,
		"the storing swing: its ordinary sound + ONE charge cue")
	# 2) The empowered swing (legal cadence): +40 %, ONE harvest_swing, no store.
	legal = await swing_ready(arena)
	reset_targets(arena, targets, front)
	var lost: Array[float] = []
	for target in targets:
		lost.append(health_lost(target))
	scythe = played(&"scythe_swing")
	var heavy := played(&"harvest_swing")
	before = charge_snapshot(player)
	swing(arena, Vector3.RIGHT)
	var after := charge_snapshot(player)
	var boosted := true
	for index in range(targets.size()):
		if not near(health_lost(targets[index]) - lost[index], base * 1.4, 0.0001):
			boosted = false
	check(legal and boosted, "the empowered swing still deals +40 %% direct damage (%.2f)" % (base * 1.4))
	check(played(&"harvest_swing") == heavy + 1 and played(&"scythe_swing") == scythe,
		"the consuming swing plays ONE harvest_swing (not per target) and no scythe_swing")
	check(not bool(player.harvest_ready) and charge_delta(before, after, "stores") == 0 and charge_delta(before, after, "started") == 0,
		"the empowered swing stores nothing (no charge cue)")
	# 3) READMISSION: legal cadence AND the charge group clear (min_interval /
	#    cue length + margin in REAL time since the first charge start).
	var ready_again: bool = await swing_ready(arena)
	var cleared: bool = await wait_charge_clear(int(first["msec"]))
	reset_targets(arena, targets, front)
	before = charge_snapshot(player)
	# Taken just BEFORE the readmitted voice can start: an upper bound for the
	# rapid gap measured in 5).
	var readmit_msec := int(before["msec"])
	check(ready_again and cleared, "re-charge cadence: cooldown over, charge group clear (%d ms since the first cue >= %d ms, group voices %d)"
		% [int(before["msec"]) - int(first["msec"]), charge_clear_msec(), int(before["voices"])])
	swing(arena, Vector3.RIGHT)
	var second := charge_snapshot(player)
	print_charge("store2-readmitted", before, second, int(first["msec"]))
	check(bool(player.harvest_ready) and charge_delta(before, second, "stores") == 1 and int(player.harvest_charges_stored) == 2,
		"charged again: the second charge is STORED")
	check(charge_delta(before, second, "started") == 1,
		"charged again after the group interval: a second charge cue STARTS (started +%d, throttled +%d, voice_limited +%d)"
		% [charge_delta(before, second, "started"), charge_delta(before, second, "throttled"), charge_delta(before, second, "voice_limited")])
	# 4) A rapid miss (fixture shortcut fire(): cooldown forced) consumes it.
	await physics(2)
	scythe = played(&"scythe_swing")
	heavy = played(&"harvest_swing")
	fire(arena, Vector3.LEFT)
	check(not bool(player.harvest_ready) and int(player.harvest_swings_empowered) == 2, "a miss consumes the charge")
	check(played(&"harvest_swing") == heavy + 1 and played(&"scythe_swing") == scythe,
		"the missed empowered swing still plays ONE harvest_swing")
	# 5) THROTTLED NEGATIVE CASE: a real store (the Player entry perform_melee
	#    calls once per swing) INSIDE the group interval of the readmitted cue
	#    is STORED but silent. The lone call makes the refusal deltas exact.
	before = charge_snapshot(player)
	var rapid_gap := int(before["msec"]) - readmit_msec
	var rapid_stored := bool(player.register_harvest_swing(3, false))
	var rapid := charge_snapshot(player)
	print_charge("store3-rapid-throttled", before, rapid, int(second["msec"]))
	check(rapid_stored and bool(player.harvest_ready) and charge_delta(before, rapid, "stores") == 1,
		"a rapid re-charge inside the interval is still STORED (not a missing store)")
	check(rapid_gap < interval_msec and charge_delta(before, rapid, "started") == 0 and charge_delta(before, rapid, "throttled") == 1
		and charge_delta(before, rapid, "voice_limited") == 0 and charge_delta(before, rapid, "pool_refused") == 0,
		"... and correctly silent by the group interval (%d ms < %d ms: throttled +%d, started +%d)"
		% [rapid_gap, interval_msec, charge_delta(before, rapid, "throttled"), charge_delta(before, rapid, "started")])
	# 6) The silently stored charge is real: the next legal swing consumes it,
	#    and no late charge cue appears.
	legal = await swing_ready(arena)
	scythe = played(&"scythe_swing")
	heavy = played(&"harvest_swing")
	before = charge_snapshot(player)
	swing(arena, Vector3.LEFT)
	after = charge_snapshot(player)
	check(legal and not bool(player.harvest_ready) and int(player.harvest_swings_empowered) == 3
		and played(&"harvest_swing") == heavy + 1 and played(&"scythe_swing") == scythe
		and charge_delta(before, after, "stores") == 0 and charge_delta(before, after, "started") == 0,
		"the silently stored charge is consumed by the next swing: ONE harvest_swing, no late charge cue")
	# 7) No charge: the ordinary swing sound.
	legal = await swing_ready(arena)
	scythe = played(&"scythe_swing")
	heavy = played(&"harvest_swing")
	swing(arena, Vector3.LEFT)
	check(legal and played(&"scythe_swing") == scythe + 1 and played(&"harvest_swing") == heavy, "no charge: the ordinary swing sound")
	# 8) An empowered report, asked with the group CLEAR (a cue would start).
	var clear_again: bool = await wait_charge_clear(int(second["msec"]))
	before = charge_snapshot(player)
	var reported := bool(player.register_harvest_swing(3, true))
	after = charge_snapshot(player)
	check(clear_again and not reported and not bool(player.harvest_ready) and charge_delta(before, after, "stores") == 0
		and charge_delta(before, after, "started") == 0 and charge_delta(before, after, "throttled") == 0
		and charge_delta(before, after, "voice_limited") == 0, "an empowered swing report never stores or plays a charge")
	# 9) Whirlwind + charge: ONE harvest_swing replaces the Whirlwind sound.
	check(give(arena, &"wide_sweep", 1) and give(arena, &"whirlwind", 1), "Wide Sweep 1 and Whirlwind apply")
	legal = await swing_ready(arena)
	player.harvest_ready = true
	player.swing_counter = int(player.get_stats().whirlwind_every) - 1
	var whirl := played(&"whirlwind")
	var whirls: int = player.whirlwind_count
	heavy = played(&"harvest_swing")
	before = charge_snapshot(player)
	swing(arena, Vector3.RIGHT)
	after = charge_snapshot(player)
	check(legal and int(player.whirlwind_count) == whirls + 1 and played(&"harvest_swing") == heavy + 1
		and played(&"whirlwind") == whirl and charge_delta(before, after, "stores") == 0,
		"an empowered Whirlwind plays ONE harvest_swing instead of the Whirlwind sound")
	# 10) Travel with a stored charge, the group clear: discarded, no cue.
	var clear_travel: bool = await wait_charge_clear(int(second["msec"]))
	player.harvest_ready = true
	before = charge_snapshot(player)
	var travelled: bool = await travel(arena)
	after = charge_snapshot(player)
	print_charge("travel", before, after, int(second["msec"]))
	check(travelled and not bool(player.harvest_ready), "travel discards the charge (no cue)")
	check(clear_travel and charge_delta(before, after, "started") == 0 and charge_delta(before, after, "stores") == 0,
		"travel plays no charge cue")


# ------------------------------------------------------------ lifecycle --

func _test_lifecycle() -> void:
	# Pause with queued blasts: frozen, no cue; resume resolves them in active
	# time with per-frame bundling (no backlog burst).
	var arena: Node = await new_arena(GUNSLINGER)
	var marks: PowderMarks = arena.combat.powder_marks
	check(give(arena, &"powder_mark", 1), "Powder Mark for the lifecycle")
	var payloads := payloads_for(arena, 3)
	var crowd: Array[Node3D] = []
	for index in range(8):
		crowd.append(spawn(arena, WALKER, Vector3(-6.0 + float(index % 4) * 2.2, 0.0, 4.0 + floorf(float(index) / 4.0) * 2.2), 10.0))
	await physics(2)
	for enemy in crowd:
		mark(arena, enemy, payloads)
	var done_before := marks.explosions_done
	# Step 7 scale contract (Fix07): Walker x10 = 1000 HP; 50.0 -> 5000.0.
	for enemy in crowd:
		enemy.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED and marks.pending_count() == 8, "eight blasts queued, the run is paused")
	await frames(30)
	check(marks.explosions_done == done_before and routed(arena, "events", SkillAudio.POWDER_BLAST) == 0,
		"nothing resolves or reports while paused")
	check(new_cues_playing() == 0, "the pause cut every new cue voice")
	arena.toggle_pause()
	await physics(4)
	check(marks.explosions_done == done_before + 8 and routed(arena, "events", SkillAudio.POWDER_BLAST) == 8,
		"after resume the eight blasts resolve in active time")
	check(routed(arena, "requested", SkillAudio.POWDER_BLAST) == 2 and routed(arena, "bundled", SkillAudio.POWDER_BLAST) == 6,
		"two steps, two requests: no queued audio backlog")
	# A result gates every report and freezes the effects.
	var fresh_payloads := payloads_for(arena, 3)
	var late := spawn(arena, WALKER, Vector3(5.0, 0.0, -5.0), 10.0)
	await physics(1)
	arena.finish_run(false, &"hit")
	await frames(10)
	check(int(arena.flow_state) == FLOW_RESULT, "the run reached its result")
	var marks_events := routed(arena, "events", SkillAudio.POWDER_MARK)
	mark(arena, late, fresh_payloads)
	check(routed(arena, "events", SkillAudio.POWDER_MARK) == marks_events and not marks.is_marked(late),
		"a contact after the result marks and reports nothing")
	var router: RefCounted = arena.combat.skill_audio
	var gated_before := routed(arena, "gated", SkillAudio.POWDER_BLAST)
	check(not bool(router.call("report", SkillAudio.POWDER_BLAST, Engine.get_physics_frames(), arena.flow))
		and routed(arena, "gated", SkillAudio.POWDER_BLAST) == gated_before + 1, "a late report is gated after the result")
	router = null
	# Secured-finale cancellation path: the router is cleared with the effects.
	var cancel_arena: Node = await new_arena(SCATTERGUNNER)
	check(give(cancel_arena, &"shrapnel_charge", 1), "Shrapnel Charge for the cancellation")
	fire(cancel_arena, Vector3.RIGHT)
	await physics(steps(0.45))
	check(int(cancel_arena.combat.skill_audio.call("remembered_triggers")) == 1, "the router remembers the live trigger")
	var clears := int(cancel_arena.combat.skill_audio.get("clears"))
	cancel_arena.combat.cancel_pending_effects()
	check(int(cancel_arena.combat.skill_audio.get("clears")) == clears + 1
		and int(cancel_arena.combat.skill_audio.call("remembered_triggers")) == 0
		and cancel_arena.combat.shrapnel.live_count() == 0, "the secured-finale cancellation clears effects AND the router")
	var secured_flow := RunFlow.new()
	check(secured_flow.secure() and not bool(cancel_arena.combat.skill_audio.call("report", SkillAudio.SHRAPNEL_STING, 1, secured_flow)),
		"a secured flow gates every report")
	# SFX volume 0 / Master mute: the new cues use the SFX bus; exact restore.
	var sfx_bus := AudioServer.get_bus_index(&"SFX")
	var music_bus := AudioServer.get_bus_index(&"Music")
	var saved_sfx: float = ga.sfx_volume
	var saved_music: float = ga.music_volume
	var saved_sfx_db := AudioServer.get_bus_volume_db(sfx_bus)
	var saved_sfx_mute := AudioServer.is_bus_mute(sfx_bus)
	var saved_music_db := AudioServer.get_bus_volume_db(music_bus)
	var saved_master_mute := AudioServer.is_bus_mute(0)
	check(sfx_bus > 0 and music_bus > 0, "the SFX and Music buses exist")
	var buses: Array[StringName] = ga.get_sfx_voice_buses()
	var all_sfx := not buses.is_empty()
	for bus: StringName in buses:
		if bus != &"SFX":
			all_sfx = false
	check(all_sfx and AudioServer.get_bus_send(sfx_bus) == &"Master", "every voice plays on SFX, which sends to Master")
	ga.set_sfx_volume(0.0)
	check(AudioServer.is_bus_mute(sfx_bus), "SFX volume 0 mutes the SFX bus")
	var started_before := routed(cancel_arena, "started", SkillAudio.SHRAPNEL_SCATTER)
	cancel_arena.combat.clear_transient_actors(null)
	await physics(2)
	fire(cancel_arena, Vector3.RIGHT)
	await physics(steps(0.45))
	check(routed(cancel_arena, "started", SkillAudio.SHRAPNEL_SCATTER) == started_before + 1,
		"a muted SFX bus changes no trigger ownership (the voice still starts, inaudibly)")
	ga.set_sfx_volume(0.5)
	check(not AudioServer.is_bus_mute(sfx_bus) and near(AudioServer.get_bus_volume_db(sfx_bus), linear_to_db(0.5), 0.001),
		"SFX 0.5 applies to the bus the new cues use")
	AudioServer.set_bus_mute(0, true)
	check(AudioServer.is_bus_mute(0), "Master mute silences everything downstream")
	AudioServer.set_bus_mute(0, saved_master_mute)
	ga.set_sfx_volume(saved_sfx)
	check(near(float(ga.sfx_volume), saved_sfx) and near(AudioServer.get_bus_volume_db(sfx_bus), saved_sfx_db, 0.0001)
		and AudioServer.is_bus_mute(sfx_bus) == saved_sfx_mute and AudioServer.is_bus_mute(0) == saved_master_mute,
		"SFX and Master are restored exactly")
	check(near(float(ga.music_volume), saved_music) and near(AudioServer.get_bus_volume_db(music_bus), saved_music_db, 0.0001),
		"Music is untouched")
	# Restart: the old router is freed, the new run starts clean.
	var reaper: Node = await new_arena(REAPER)
	check(give(reaper, &"sharpened_edge", 1) and give(reaper, &"bleeding_edge", 1) and give(reaper, &"blood_path", 1),
		"a Reaper build for Restart")
	var bleeder := spawn(reaper, WALKER, Vector3(2.0, 0.0, 0.0), 30.0)
	await physics(2)
	bleeder.call("apply_bleed", 2.0, 2.0, 1)
	reaper.player.dash_cooldown_remaining = 0.0
	reaper.player.request_dash(Vector3.RIGHT)
	await physics(steps(0.25))
	check(routed(reaper, "events", SkillAudio.BLOOD_PATH) == 1, "a Blood Path cue before Restart")
	var old_router: WeakRef = weakref(reaper.combat.skill_audio)
	var old_trail: WeakRef = weakref(reaper.combat.blood_trail)
	reaper.toggle_pause()
	reaper.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != reaper and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	check(old_router.get_ref() == null and old_trail.get_ref() == null, "the old router and models were freed (no retained run)")
	if fresh.has_method("advance_frame"):
		check(routed(fresh, "events", SkillAudio.BLOOD_PATH) == 0 and int(fresh.combat.skill_audio.get("clears")) >= 0
			and fresh.combat.skill_audio != null, "the new run has its own empty router")
	check(new_cues_playing() == 0, "Restart cut every old cue voice")
	# Title cuts every new cue.
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(new_cues_playing() == 0 and ga.get_current_music_cue() == &"title", "Title: no new cue plays, the title theme owns the music")


# --------------------------------------------------------------- stress --

func living(arena: Node) -> int:
	var count := 0
	for enemy: Node in arena.combat.enemies.get_children():
		if not enemy.is_queued_for_deletion() and not bool(enemy.get("is_dead")):
			count += 1
	return count


func spawn_point(arena: Node) -> Vector3:
	var hero: Node3D = arena.player
	var angle := rng.randf() * TAU
	var distance := rng.randf_range(3.0, 14.0)
	var at := hero.global_position + Vector3(cos(angle), 0.0, sin(angle)) * distance
	var bounds: Rect2 = arena.areas.get_bounds()
	if bounds.has_area():
		at.x = clampf(at.x, bounds.position.x + 1.0, bounds.end.x - 1.0)
		at.z = clampf(at.z, bounds.position.y + 1.0, bounds.end.y - 1.0)
	return at


func refill(arena: Node, target: int) -> int:
	var live := living(arena)
	var spawned := 0
	while live < target and spawned < REFILL_PER_STEP:
		var path: String = ENEMY_PATHS[rng.randi_range(0, ENEMY_PATHS.size() - 1)]
		var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": 1.0, "xp_reward": 0},
			spawn_point(arena))
		if enemy == null:
			break
		spawned += 1
		live += 1
	return spawned


func _on_enemy_entered(_node: Node) -> void:
	entered_enemies += 1


func phase_value(encounter: Node, key: String) -> int:
	var phases: Variant = (encounter.get_script() as Script).get_script_constant_map().get("Phase", null)
	return int((phases as Dictionary).get(key, -1)) if phases is Dictionary else -1


func isolate_area_encounters(arena: Node, area: StringName) -> Dictionary:
	# The documented runtime API of the load fixture: an IDLE encounter bound
	# to `area` with a per-run wave_plan copy is emptied (its arrival takes
	# the ABORTED exit); anything else bound there is reported as unknown.
	var isolated: Array = []
	var unknown := PackedStringArray()
	for encounter: Node in arena.encounters:
		var bound := StringName(encounter.get("area_id"))
		if bound != area and bound != &"":
			continue
		if "wave_plan" in encounter and "phase" in encounter and int(encounter.get("phase")) == phase_value(encounter, "IDLE"):
			var empty_plan: Array = []
			encounter.set("wave_plan", empty_plan)
			isolated.append(encounter)
		else:
			unknown.append(String(encounter.name))
	return {"isolated": isolated, "unknown": unknown}


func isolation_problem(encounters: Array) -> String:
	if encounters.is_empty():
		return "nothing was isolated"
	for item: Variant in encounters:
		var encounter := item as Node
		if encounter == null or not is_instance_valid(encounter):
			return "an isolated encounter is gone"
		var data: Dictionary = encounter.call("snapshot")
		if int(data.get("phase", -1)) != phase_value(encounter, "ABORTED") or int(data.get("pending", -1)) != 0 \
				or int(data.get("alive", -1)) != 0 or int(data.get("wave", -1)) != 0 \
				or int(data.get("reward_claims", -1)) != 0 or int(data.get("pressure_spawned", -1)) != 0 \
				or bool(encounter.call("owns_spawning")) or StringName(encounter.call("travel_block_reason")) != &"":
			return "%s not quiet: %s" % [String(encounter.name), str(data)]
	return ""


func _test_stress() -> void:
	for scenario: Dictionary in SCENARIOS:
		for character: Variant in scenario["characters"]:
			var done_before := stress_scenarios_done
			await _stress_scenario(scenario, int(character))
			if stress_scenarios_done != done_before + 1:
				failures += 1
				print("FAIL: STRESS SCENARIO ABORTED %s-%d (no valid measurement)" % [String(scenario["name"]), int(character)])
	check(stress_scenarios_done == 4, "all four stress scenarios completed with valid measurements (%d/4)" % stress_scenarios_done)


func _stress_scenario(scenario: Dictionary, character_index: int) -> void:
	var label := "%s-%s" % [String(scenario["name"]), ["gunslinger", "reaper", "scattergunner"][character_index]]
	var target := int(scenario["target"])
	var checks_before := checks
	print("info: stress scenario ", label)
	var arena: Node = await new_arena(character_index)
	if arena == null or not is_instance_valid(arena) or arena.get("combat") == null or arena.get("player") == null:
		failures += 1
		print("FAIL: %s: the arena did not compose" % label)
		return
	var player: Node = arena.player
	check(arena.combat.get("skill_audio") != null, "%s: the composed controller owns a skill-audio router" % label)
	for entry: Array in BUILDS[character_index]:
		for rank in range(int(entry[1])):
			player.apply_upgrade(StringName(entry[0]))
	var build_ok := true
	for entry: Array in BUILDS[character_index]:
		if player.upgrades.get_rank(StringName(entry[0])) < int(entry[1]):
			build_ok = false
	check(build_ok, "%s: the rank-3 build applied through the real Player" % label)
	var cistern := bool(scenario["cistern"])
	var isolated: Array = []
	if cistern:
		var isolation := isolate_area_encounters(arena, &"cistern")
		isolated = isolation["isolated"]
		var unknown: PackedStringArray = isolation["unknown"]
		check(isolated.size() == 1 and unknown.is_empty(), "%s: the Cistern trial is isolated before arrival ([%s])" % [label,
			", ".join(unknown)])
		var arrived: bool = await travel(arena)
		check(arrived and arena.get_area_id() == &"cistern", "%s: real travel to the Cistern" % label)
		arena.run_state.immunity_remaining = 1.0e6
		arena.director.spawning_enabled = false
		var arrival := isolation_problem(isolated)
		check(arrival.is_empty(), "%s: the trial took its ABORTED exit (%s)" % [label, arrival])
	var cap := target + CORPSE_HEADROOM
	arena.director.max_enemies = cap
	var weapon: WeaponDefinition = player.weapon
	var base_ids: Array[StringName] = [weapon.attack_sound, SkillAudio.STEADY_SHOT, SkillAudio.HARVEST_SWING]
	if weapon.whirlwind_sound != &"" and not base_ids.has(weapon.whirlwind_sound):
		base_ids.append(weapon.whirlwind_sound)
	var base_before := 0
	for id: StringName in base_ids:
		base_before += played(id)
	var triggers_before: int = player.projectile_triggers
	var swings_before: int = arena.combat.melee_swings
	var steady_before: int = player.steady_shots
	var steady_voices := played(&"steady_shot")
	var heavy_before: int = player.harvest_swings_empowered
	var heavy_voices := played(&"harvest_swing")
	var ready_before: int = player.steady_ready_transitions
	var ready_voices := played(&"steady_ready")
	var charges_before: int = player.harvest_charges_stored
	var charge_voices := played(&"harvest_charge")
	var cue_voices := {}
	for group: StringName in GROUP_CUES.keys():
		for id: StringName in (GROUP_CUES[group] as Array)[0]:
			cue_voices[id] = played(id)
	var stats_before: Dictionary = (ga.stats as Dictionary).duplicate()
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var group_max := {}
	var decorative_max := 0
	var pool_max := 0
	var admissions := 0
	var admitted := 0
	var live_min := 1 << 30
	var live_max := 0
	var playing_samples := 0
	var aborted := false
	var scheduling_drift := false
	var fixture_spawns := 0
	var aim_angle := 0.0
	entered_enemies = 0
	var enemy_root: Node = arena.combat.enemies
	enemy_root.child_entered_tree.connect(_on_enemy_entered)
	var started_msec := Time.get_ticks_msec()
	var decorative_ids: Array[StringName] = []
	for group: StringName in GROUP_CUES.keys():
		for id: StringName in (GROUP_CUES[group] as Array)[0]:
			decorative_ids.append(id)
	for index in range(STEPS):
		await physics_frame
		if bool(arena.director.spawning_enabled):
			scheduling_drift = true
		fixture_spawns += refill(arena, target)
		var live := living(arena)
		if index >= WARMUP_STEPS:
			live_min = mini(live_min, live)
			live_max = maxi(live_max, live)
			if int(arena.flow_state) == FLOW_PLAYING:
				playing_samples += 1
		for group: StringName in NEW_GROUPS.keys():
			group_max[group] = maxi(int(group_max.get(group, 0)), int(ga.get_active_voice_count(group)))
		var now_playing: Array[StringName] = ga.get_playing_sfx()
		pool_max = maxi(pool_max, now_playing.size())
		var decorative_now := 0
		for id: StringName in now_playing:
			if decorative_ids.has(id):
				decorative_now += 1
		decorative_max = maxi(decorative_max, decorative_now)
		if index % ADMIT_EVERY == ADMIT_EVERY - 1:
			# UI and a critical warning must be admitted on the loaded pool.
			admissions += 2
			if bool(ga.play_sfx(&"ui_select")):
				admitted += 1
			if bool(ga.play_sfx(&"infection_warning")):
				admitted += 1
		if float(player.shot_cooldown) <= 0.0:
			aim_angle += 0.61
			player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, aim_angle))
		if character_index == REAPER and index % 40 == 20:
			player.dash_cooldown_remaining = 0.0
			player.request_dash(Vector3.RIGHT.rotated(Vector3.UP, aim_angle))
		if int(arena.flow_state) != FLOW_PLAYING:
			aborted = true
			break
	if enemy_root.child_entered_tree.is_connected(_on_enemy_entered):
		enemy_root.child_entered_tree.disconnect(_on_enemy_entered)
	var elapsed_msec := maxi(1, Time.get_ticks_msec() - started_msec)
	var foreign := entered_enemies - fixture_spawns
	var expected_samples := STEPS - WARMUP_STEPS
	check(not aborted and playing_samples == expected_samples, "%s: %d of %d samples in PLAYING (no modal/result)" % [label,
		playing_samples, expected_samples])
	check(fixture_spawns > 0 and foreign == 0, "%s: the fixture is the sole crowd owner (foreign %d)" % [label, foreign])
	check(not scheduling_drift, "%s: director scheduling stayed disabled" % label)
	var owners := PackedStringArray()
	for encounter: Node in arena.encounters:
		if bool(encounter.call("owns_spawning")) or not String(encounter.call("activity_block_reason")).is_empty():
			owners.append(String(encounter.name))
	check(owners.is_empty(), "%s: no authored encounter owns spawning or runs an activity ([%s])" % [label, ", ".join(owners)])
	check(live_min == target and live_max == target, "%s: a CONSTANT living crowd of %d (min %d, max %d)" % [label, target,
		live_min, live_max])
	var end_problem := ""
	if cistern:
		end_problem = isolation_problem(isolated)
		check(end_problem.is_empty(), "%s: the isolated trial stayed quiet (%s)" % [label, end_problem])
	# Router accounting for every routed cue.
	var identity := true
	var started_ok := true
	var routed_events := 0
	for cue: StringName in SkillAudio.ROUTED_CUES:
		var events := routed(arena, "events", cue)
		routed_events += events
		if events != routed(arena, "gated", cue) + routed(arena, "bundled", cue) + routed(arena, "requested", cue):
			identity = false
		if routed(arena, "started", cue) > routed(arena, "requested", cue):
			started_ok = false
	check(identity, "%s: events == gated + bundled + requested for every routed cue" % label)
	check(started_ok, "%s: started <= requested for every routed cue" % label)
	match character_index:
		GUNSLINGER:
			check(routed(arena, "events", SkillAudio.POWDER_MARK) > 0 and routed(arena, "events", SkillAudio.POWDER_BLAST) > 0
				and int(player.steady_shots) > steady_before, "%s: marks, blasts and steady shots really happened" % label)
		SCATTERGUNNER:
			check(routed(arena, "events", SkillAudio.SHRAPNEL_SCATTER) > 0 and routed(arena, "events", SkillAudio.SHRAPNEL_STING) > 0,
				"%s: shard drops and shard hits really happened" % label)
		REAPER:
			check(routed(arena, "events", SkillAudio.BLEED_REND) > 0 and routed(arena, "events", SkillAudio.BLOOD_PATH) > 0
				and int(player.harvest_charges_stored) > charges_before, "%s: bleed, trails and Harvest charges really happened" % label)
	var groups_ok := true
	for group: StringName in NEW_GROUPS.keys():
		if int(group_max.get(group, 0)) > int(NEW_GROUPS[group]):
			groups_ok = false
	check(groups_ok, "%s: sampled voices never exceed a new group's limit %s" % [label, str(group_max)])
	check(int(group_max.get(&"bleed_apply", 0)) <= 2, "%s: the bleed group stayed at <= 2 voices" % label)
	check(decorative_max <= DECORATIVE_LIMIT and pool_max <= 16, "%s: decorative voices <= %d (max %d), pool <= 16 (max %d)" % [
		label, DECORATIVE_LIMIT, decorative_max, pool_max])
	var rates_ok := true
	var rate_report := PackedStringArray()
	for group: StringName in GROUP_CUES.keys():
		var entry: Array = GROUP_CUES[group]
		var group_started := 0
		for id: StringName in entry[0]:
			group_started += played(id) - int(cue_voices.get(id, 0))
		var bound := ceili(float(elapsed_msec) / (float(entry[1]) * 1000.0)) + int(NEW_GROUPS[group])
		rate_report.append("%s=%d/%d" % [String(group), group_started, bound])
		if group_started > bound:
			rates_ok = false
	check(rates_ok, "%s: starts per group bounded by the interval over %d ms (%s)" % [label, elapsed_msec, ", ".join(rate_report)])
	var base_after := 0
	for id: StringName in base_ids:
		base_after += played(id)
	var triggers: int = (int(arena.combat.melee_swings) - swings_before) if character_index == REAPER \
		else (int(player.projectile_triggers) - triggers_before)
	check(triggers > 0 and base_after - base_before == triggers,
		"%s: every trigger's ONE weapon report started (%d reports, %d triggers)" % [label, base_after - base_before, triggers])
	check(admissions > 0 and admitted == admissions, "%s: UI and warning requests admitted under load (%d/%d)" % [label,
		admitted, admissions])
	check(played(&"steady_shot") - steady_voices == int(player.steady_shots) - steady_before
		and played(&"harvest_swing") - heavy_voices == int(player.harvest_swings_empowered) - heavy_before,
		"%s: weapon-role cues started once per consumption" % label)
	check(played(&"steady_ready") - ready_voices <= int(player.steady_ready_transitions) - ready_before
		and played(&"harvest_charge") - charge_voices <= int(player.harvest_charges_stored) - charges_before,
		"%s: readiness/charge cues never exceed their transitions" % label)
	var kills: int = int(arena.kill_count) - kills_before
	check(kills > 0 and int(arena.combat.death_procs_handled) - procs_before == kills,
		"%s: %d kills, each through the death-proc hook once" % [label, kills])
	var valid := not aborted and playing_samples == expected_samples and live_min == target and live_max == target \
		and foreign == 0 and not scheduling_drift and owners.is_empty() and end_problem.is_empty()
	var stats_after: Dictionary = ga.stats
	var deltas := PackedStringArray()
	for key: Variant in stats_after.keys():
		deltas.append("%s=%d" % [String(key), int(stats_after[key]) - int(stats_before.get(key, 0))])
	var cue_lines := PackedStringArray()
	for cue: StringName in SkillAudio.ROUTED_CUES:
		cue_lines.append("%s e%d g%d b%d r%d s%d" % [String(cue), routed(arena, "events", cue), routed(arena, "gated", cue),
			routed(arena, "bundled", cue), routed(arena, "requested", cue), routed(arena, "started", cue)])
	if valid:
		print("info: stress %s target=%d elapsed_ms=%d routed_events=%d pool_max=%d decorative_max=%d groups=%s" % [label, target,
			elapsed_msec, routed_events, pool_max, decorative_max, str(group_max)])
		print("info: stress %s cues [%s]" % [label, "; ".join(cue_lines)])
		print("info: stress %s gameaudio [%s]" % [label, ", ".join(deltas)])
		print("info: stress %s player steady_shots=%d ready=%d harvest_charges=%d harvest_swings=%d" % [label,
			int(player.steady_shots) - steady_before, int(player.steady_ready_transitions) - ready_before,
			int(player.harvest_charges_stored) - charges_before, int(player.harvest_swings_empowered) - heavy_before])
	else:
		print("info: stress %s INVALID: no measurement reported (samples %d/%d, living %d..%d of %d, foreign %d, drift %s, owners [%s], isolation '%s')" % [
			label, playing_samples, expected_samples, live_min, live_max, target, foreign, str(scheduling_drift),
			", ".join(owners), end_problem])
	var minimum := STRESS_SCENARIO_CHECKS + (CISTERN_EXTRA_CHECKS if cistern else 0)
	var scenario_checks := checks - checks_before
	print("info: stress %s checks=%d" % [label, scenario_checks])
	if valid and scenario_checks >= minimum:
		stress_scenarios_done += 1
	else:
		failures += 1
		print("FAIL: STRESS SCENARIO INCOMPLETE %s (checks %d of %d, valid %s)" % [label, scenario_checks, minimum, str(valid)])
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
