extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY MELEE GAMEPLAY (docs/ARCHITECTURE.md "Enemy melee"): the four migrated
# melee profiles in REAL composed arenas (shipped arena scene, real director
# spawns bound through CombatController.track_enemy, the real
# EnemyMeleeService, the ONE real infection judge, real physics, the real
# player capsule). Headless; import the project in the editor first.
#
#
# The player is immune (1e6) and disarmed unless a section opens a judgement
# on purpose. Accepted hits use a CARRIED Cure where possible (HIT_CURED: an
# accepted hit without an infection episode, so no rescue carrier / mutation
# offer can take the run out of PLAYING); the one real INFECTED case runs
# last in its own arena. Times are counted in physics steps observed at the
# START of each step (a physics_frame await resumes before the step's nodes).
#
#   profiles   Walker / Runner / Tank / Scarab: private module copy with the
#              shipped tuning, chase before the attack, start inside the real
#              start distance, aim fixed at the windup start, windup / active /
#              recovery / cooldown lengths, zero voluntary velocity and
#              KIND_NONE steering while committed, slot held only until the
#              strike ends, warning parts (the strike accent for Walker /
#              Runner / Tank; sector-only Scarab strike: NO accent for the Scarab, whose ground
#              sector shows on every ACTIVE sample), one windup cue and one strike cue
#              per window, the strike judged by the real judge (immune ->
#              refused, nothing accepted), the next attack after the cooldown
#   judge      cures FIRST in the same Arena step (a pouch kept full, then
#              emptied on the strike step: STORED then HIT_CURED), protected /
#              immune spans refused and consumed (never replayed when the
#              protection ends), plain contact harmless (poll and
#              judge_contact), a 0 HP infects = false NO-OP strike refused before
#              register_hit / cures / feedback (damage-only profiles stay valid)
#   runner     two windows, two strike cues, ONE accepted hit per combo even
#              with the immunity cleared on purpose before the second claw;
#              ATOMIC acceptance: a hit_accepted listener that clears
#              the immunity and calls the PUBLIC judge with the live context is
#              refused (one hit, one cure, no infection); a travel clear inside
#              that callback cancels at once, stops the resolution pass (epoch)
#              and never marks the next combo
#   evade      out of range, a side step, standing behind the attacker, a wall
#              in between (one LOS ray, no hit), knockback during the warning
#              (the body really moves, the aim stays fixed, the warning follows
#              the REAL post-move body without an extra cue / clock / show);
#              candidate geometry with real bodies: another height (player on a 1.4 m
#              plinth: never a candidate, no new start), zero distance /
#              overlap (finite fallback aim, hits only from the real strike),
#              target change (locked strike never a candidate for another
#              target; positive control lands once)
#   lifecycle  death during the windup and during the strike, a body QUEUED
#              FOR DELETION (alive control one hit, queued none, slot
#              and warning released), travel clear, the secured finale's
#              combat call, RESULT close, a closed vs a never-bound service,
#              leaving the tree, pause (no clock, no catch up), Restart;
#              CANCELLATION TRANSACTION (own arena): while a real
#              clear_for_travel (flow PLAYING) hides a holder's sector, that
#              part's visibility_changed listener runs ANOTHER Runner's real
#              _try_begin_melee: refused, the clear returns with 0 held and 0
#              visible parts, then the same start is admitted (positive
#              control); the same with a NESTED clear and a NESTED close
#              inside the listener (guard restored, nothing held / visible);
#              CANCELLATION JUDGEMENT (own arena): two Runners frozen in their real ACTIVE
#              windows, the first (lower slot) accepted once by the PUBLIC
#              judge (positive control), then a listener of its sector hidden
#              by a real clear_for_travel public-judges the SECOND holder
#              (later slot still held, service still LIVE): refused, no hit,
#              cure or infection inside the clear, nothing held / visible
#   budget     ten attackers on a ring inside their start distances: the six
#              slots genuinely fill, real actor refusals (has_free_slot /
#              ray cap), every refused actor later gets its turn, no starved
#              actor, every held slot visible, constant 12-part pool; a missing
#              warning part cancels without a hit, a synchronous cancel from a
#              warning visibility callback hides every part
#   infected   (last, own arena) a real Walker strike starts a real INFECTION
#   load       240 real actors (Runners + Scarabs) next to the player for 6 s:
#              <= 6 held, <= 6 resolution rays per pass, <= 4 start rays per
#              step, every held slot visible, real strikes refused as immune,
#              the warning pool never grows, finite positions; step cost
#              printed as info (no frame-rate promise); an explicit 300-actor
#              stress (director max_enemies raised for this case only) and the
#              shipped 240 cap restored and asserted afterwards
#
# Summary: "ENEMY MELEE GAMEPLAY checks=N failures=M sections=K/8"; exit 1 on
# any failure. All four persistence leases; in-memory profile store; the real
# files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/enemy_melee_gameplay.gd
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const REAPER := 1
const FLOW_PLAYING := RunFlow.State.PLAYING
const FLOW_RESULT := 3
const P_READY := 0
const P_WINDUP := 1
const P_COOLDOWN := 2
const P_ACTIVE := 3
const P_RECOVERY := 4
const KIND_NONE := 0
const STRIKE_CUE := &"jackal_lunge"
# Shipped tuning (docs/ARCHITECTURE.md "Enemy melee"; implementation start tuning).
# CHANGED CONTRACT (explicit hostile attack profiles):
# each profile also names its approved player hit ("hp", "infects"); OLD all
# four said infects = true, NEW the Scarab bite deals 15 HP without infection
# (player HP rebalanced: Walker 25, Runner 20, Tank 45, Scarab 15).
# CHANGED CONTRACT (sector-only Scarab strike, Scarab
# pincer accent): "accent" names whether the strike draws its billboard accent.
# OLD every profile showed it; NEW the user removed ONLY the Scarab's
# closing-pincers billboard (EnemyMeleeService ACCENT PROFILE GATE). Walker /
# Runner / Tank keep true; the Scarab's ground sector stays mandatory.
const TUNING := {
	WALKER: {"profile": &"walker", "windup": 0.55, "active": 0.14, "recovery": 0.6, "cooldown": 0.65, "reach": 1.15,
		"arc": 75.0, "windows": 1, "cue": &"walker_groan", "hp": 25.0, "infects": true, "accent": true},
	RUNNER: {"profile": &"runner", "windup": 0.23, "active": 0.32, "recovery": 0.5, "cooldown": 0.45, "reach": 1.05,
		"arc": 70.0, "windows": 2, "cue": &"runner_shriek", "hp": 20.0, "infects": true, "accent": true},
	TANK: {"profile": &"tank", "windup": 0.85, "active": 0.2, "recovery": 0.9, "cooldown": 0.9, "reach": 1.95,
		"arc": 135.0, "windows": 1, "cue": &"tank_roar", "hp": 45.0, "infects": true, "accent": true},
	# CHANGED CONTRACT (charge tracking, Scarab lunge):
	# OLD "active" 0.1, NEW 0.16 (the approved lunge lives inside the strike);
	# every other value of every profile is unchanged.
	SCARAB: {"profile": &"scarab", "windup": 0.35, "active": 0.16, "recovery": 0.4, "cooldown": 0.55, "reach": 0.95,
		"arc": 55.0, "windows": 1, "cue": &"scorpion_click", "hp": 15.0, "infects": false, "accent": false},
}
const SECTION_MINIMUMS := {"profiles": 80, "judge": 18, "runner": 20, "evade": 28, "lifecycle": 32, "budget": 12,
	"infected": 4, "load": 12}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _hit_results: Array[StringName] = []
# Melee phase of the accepted hit's source at the moment of acceptance
# (-1 for a source without a melee clock): "no phantom hit" proofs.
var _hit_phases: Array[int] = []
var _reentry_target: Node = null
var _reentry_calls := 0
# Atomic-acceptance callback fixture (see _on_hit_nested): what the FIRST synchronous
# hit_accepted callback does ("judge": clear the immunity and call the
# public judge again; "clear": a travel clear), and what it observed.
var _nested_arena: Node = null
var _nested_mode := ""
var _nested_calls := 0
var _nested_context_live := false
var _nested_result := false
# Cancellation-transaction fixture (see _on_tx_zone_visibility): the
# watched warning part, what its FIRST hide does ("admit": another actor's
# real start; "nested_clear" / "nested_close": that service call first, then
# the same start), and what it observed.
var _tx_arena: Node = null
var _tx_service: Node = null
var _tx_zone: Sprite3D = null
var _tx_applicant: Node3D = null
var _tx_mode := ""
var _tx_fired := 0
var _tx_saw_cancelling := false
# Cancellation-judgement fixture (see _on_cj_zone_visibility): the
# FIRST holder's watched sector; when a real clear_for_travel hides it, the
# listener clears the immunity and calls the PUBLIC judge on the SECOND
# holder (whose later slot is not yet released) with its exact live context.
var _cj_arena: Node = null
var _cj_service: Node = null
var _cj_zone: Sprite3D = null
var _cj_target: Node3D = null
var _cj_armed := false
var _cj_fired := 0
var _cj_context_live := false
var _cj_target_held := false
var _cj_saw_closed := false
var _cj_result := true


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	fresh_profile()
	begin_section("profiles")
	await _test_profiles()
	end_section()
	begin_section("judge")
	await _test_judge()
	end_section()
	begin_section("runner")
	await _test_runner()
	end_section()
	begin_section("evade")
	await _test_evade()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("budget")
	await _test_budget()
	end_section()
	begin_section("infected")
	await _test_infected()
	end_section()
	begin_section("load")
	await _test_load()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("ENEMY MELEE GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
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


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func step_seconds() -> float:
	return 1.0 / float(Engine.physics_ticks_per_second)


func fresh_profile() -> void:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})


func new_arena(seed_value: int = 4747) -> Node:
	paused = false
	session.selected_character = REAPER
	session.selected_mode = 0
	session.set_ultimate(REAPER, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", seed_value)
	arena.set("upgrade_seed", seed_value + 1)
	arena.set("area_seed", 83)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, seed_value + 2)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("combat") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	var combat: Node = arena.combat
	if not combat.hit_accepted.is_connected(_on_hit_accepted):
		combat.hit_accepted.connect(_on_hit_accepted)
	await physics(2)
	return arena


func _on_hit_accepted(result: StringName, source: Node3D) -> void:
	_hit_results.append(result)
	_hit_phases.append(phase_of(source) if is_instance_valid(source) else -1)


func _on_hit_nested(_result: StringName, source: Node3D) -> void:
	# Runs INSIDE CombatController's judge (hit_accepted is emitted
	# synchronously), only for the first accepted hit after arming.
	if _nested_mode == "" or _nested_arena == null:
		return
	var mode := _nested_mode
	_nested_mode = ""
	_nested_calls += 1
	if mode == "judge":
		_nested_arena.run_state.immunity_remaining = 0.0
		var context: RefCounted = source.get("melee_context") as RefCounted if is_instance_valid(source) else null
		_nested_context_live = context != null
		_nested_result = bool(_nested_arena.combat.call("judge_melee_hit", source, context))
	elif mode == "clear":
		_nested_arena.combat.cancel_hostile_for_travel()


func reset_area(arena: Node) -> void:
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	arena.run_state.immunity_remaining = 1.0e6


func service_of(arena: Node) -> Node:
	return arena.combat.get("enemy_melee") as Node


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func flat_velocity(body: Node3D) -> Vector3:
	var value: Vector3 = body.get("velocity")
	return Vector3(value.x, 0.0, value.z)


func clear_direction(arena: Node, distance: float) -> Vector3:
	# A flat direction whose corridor (centre and +-1.5 m, at 0.9 m and 2.4 m)
	# is free of scenery up to `distance` + 3 m from the player.
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-direction.z, 0.0, direction.x) * 1.5
		var clear := true
		for height: float in [0.9, 2.4]:
			for offset: Vector3 in [Vector3.ZERO, side, -side]:
				var start := hero.global_position + Vector3.UP * height + offset
				var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 3.0), 1)
				clear = clear and space.intersect_ray(query).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func spawn_melee(arena: Node, path: String, offset: Vector3) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		# The deterministic spawn stagger is real behaviour; the timing checks
		# start from a known clock, so it is cleared here (fixture priming).
		(enemy.get("melee_phase") as RefCounted).call("prime_retry", 0.0)
	return enemy


func clock_of(enemy: Node) -> RefCounted:
	return enemy.get("melee_phase") as RefCounted if is_instance_valid(enemy) else null


func phase_of(enemy: Node) -> int:
	var clock := clock_of(enemy)
	return int(clock.get("phase")) if clock != null else -1


func combo_of(enemy: Node) -> RefCounted:
	return enemy.get("melee_combo") as RefCounted if is_instance_valid(enemy) else null


func wait_phase(enemy: Node, wanted: int, seconds: float) -> bool:
	for index in range(steps(seconds)):
		if not is_instance_valid(enemy):
			return false
		if phase_of(enemy) == wanted:
			return true
		await physics_frame
	return is_instance_valid(enemy) and phase_of(enemy) == wanted


func count_phase(enemy: Node, wanted: int, limit_seconds: float) -> int:
	# Steps (observed at step starts) the enemy stays in `wanted`.
	var count := 0
	while is_instance_valid(enemy) and phase_of(enemy) == wanted and count < steps(limit_seconds):
		count += 1
		await physics_frame
	return count


func sfx(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func add_box(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "MeleeTestWall"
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


# --------------------------------------------------------------- profiles --

func _test_profiles() -> void:
	var arena := await new_arena()
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var service := service_of(arena)
	var service_constants: Dictionary = (service.get_script() as Script).get_script_constant_map() if service != null else {}
	check(service != null and int(service_constants.get("MAX_SLOTS", 0)) == 6 and int(service.call("pool_size")) == 12,
		"the run owns ONE melee service with 6 slots and 12 pooled warning sprites")
	for path: String in [WALKER, RUNNER, TANK, SCARAB]:
		var tune: Dictionary = TUNING[path]
		var tag := String(tune["profile"])
		reset_area(arena)
		# Each profile lands ONE accepted strike in this shared arena; start every
		# profile at full health so the summed player damage (25 + 20 + 45 + 15)
		# can never turn a later strike into a health death.
		arena.run_state.hp = arena.run_state.max_hp
		await physics(2)
		var direction := clear_direction(arena, 4.0)
		var enemy := spawn_melee(arena, path, direction * 3.4)
		if not require(enemy != null, "%s: spawned by the director" % tag):
			continue
		check(bool(enemy.call("uses_melee_attacks")) and not bool(enemy.call("infects_on_contact"))
			and bool(enemy.call("can_infect")), "%s: bound melee actor (contact never infects, still a live source)" % tag)
		var data: Resource = enemy.get("melee")
		var shared: Resource = (load(path) as EnemyDefinition).melee_attack
		check(data != null and data != shared and StringName(data.get("profile")) == tune["profile"],
			"%s: a PRIVATE copy of the module" % tag)
		check(absf(float(data.get("windup_seconds")) - float(tune["windup"])) < 0.0001
			and absf(float(data.get("active_seconds")) - float(tune["active"])) < 0.0001
			and absf(float(data.get("recovery_seconds")) - float(tune["recovery"])) < 0.0001
			and absf(float(data.get("cooldown_seconds")) - float(tune["cooldown"])) < 0.0001,
			"%s: the shipped timeline" % tag)
		check(absf(float(data.get("reach")) - float(tune["reach"])) < 0.0001
			and absf(float(data.get("arc_degrees")) - float(tune["arc"])) < 0.0001
			and (data.get("hit_windows") as PackedVector2Array).size() == int(tune["windows"])
			and bool(data.get("infects")) == bool(tune["infects"]) and absf(float(data.get("hp_damage")) - float(tune["hp"])) < 0.0001,
			"%s: reach / arc / windows / the explicit approved profile (Step 7)" % tag)
		var start_distance := float((enemy.call("melee_snapshot") as Dictionary).get("start_distance", 0.0))
		var radius := float(enemy.call("get_body_radius"))
		check(start_distance > radius + 0.45 and start_distance <= float(tune["reach"]) + 0.45 + 0.0001,
			"%s: start distance %.2f m between touching and reach + player radius" % [tag, start_distance])
		var windup_cues := sfx(StringName(tune["cue"]))
		var strike_cues := sfx(STRIKE_CUE)
		var start_distance_seen := INF
		var approached := false
		var first := flat(enemy.global_position, hero.global_position)
		if not require(await wait_phase(enemy, P_WINDUP, 4.0), "%s: an attack starts" % tag):
			continue
		start_distance_seen = flat(enemy.global_position, hero.global_position)
		approached = start_distance_seen < first - 0.3
		check(approached, "%s: the ordinary chase brought it closer before the attack (%.2f -> %.2f m)" % [tag, first,
			start_distance_seen])
		check(start_distance_seen <= start_distance + 0.25, "%s: started inside its start distance (%.2f m)" % [tag,
			start_distance_seen])
		var aim: Vector3 = (combo_of(enemy).get("aim") as Vector3)
		var to_hero := (hero.global_position - enemy.global_position)
		to_hero.y = 0.0
		check(aim.dot(to_hero.normalized()) > 0.98, "%s: the aim is fixed at the player's direction at the windup start" % tag)
		var slot := int(service.call("slot_of", enemy))
		check(slot >= 0 and int(service.call("held_count")) == 1, "%s: one run slot is held" % tag)
		check(bool((service.call("slot_parts_visible", slot) as Array)[0]), "%s: the ground sector shows" % tag)
		check(int(enemy.get("melee_windup_cues")) == 1, "%s: ONE windup cue request" % tag)
		check(sfx(StringName(tune["cue"])) - windup_cues <= 1, "%s: at most one windup voice started" % tag)
		# WINDUP: voluntary velocity zero, steering NONE, fixed aim.
		var windup_steps := 0
		var still := true
		var steering_none := true
		while phase_of(enemy) == P_WINDUP and windup_steps < steps(2.0):
			windup_steps += 1
			await physics_frame
			if phase_of(enemy) == P_WINDUP:
				still = still and flat_velocity(enemy).length() < 0.05
				steering_none = steering_none and int(enemy.call("_terrain_kind_now")) == KIND_NONE
		check(absf(float(windup_steps) * step_seconds() - float(tune["windup"])) <= 2.0 * step_seconds() + 0.001,
			"%s: windup %.3f s (%d steps)" % [tag, float(tune["windup"]), windup_steps])
		check(still and steering_none, "%s: no voluntary motion and KIND_NONE steering during the windup" % tag)
		check((combo_of(enemy).get("aim") as Vector3).is_equal_approx(aim), "%s: the aim never turned" % tag)
		# ACTIVE: the slot stays held, the accent shows (accent profiles only),
		# the ground sector shows on every sample, the judge is reached.
		check(phase_of(enemy) == P_ACTIVE, "%s: the windup's fire event became the strike" % tag)
		var judged_before := int(arena.combat.get("enemy_melee_judged"))
		var immune_before := int(arena.combat.get("immune_contacts"))
		var hits_before: int = arena.run_state.hits_taken
		var accent_seen := false
		var sector_steps := 0
		var held_during := true
		var active_steps := 0
		while phase_of(enemy) == P_ACTIVE and active_steps < steps(1.0):
			active_steps += 1
			var active_parts: Array = service.call("slot_parts_visible", slot)
			accent_seen = accent_seen or bool(active_parts[1])
			if bool(active_parts[0]):
				sector_steps += 1
			held_during = held_during and int(service.call("slot_of", enemy)) == slot
			await physics_frame
		# AttackPhase STRIKE EXTENSION: the step that used up the strike stays
		# ACTIVE for ONE more step start (its final span is judged), so the
		# observed length is the strike + one step.
		check(absf(float(active_steps) * step_seconds() - (float(tune["active"]) + step_seconds())) <= 1.5 * step_seconds() + 0.001,
			"%s: strike %.3f s + the judged final step (%d steps)" % [tag, float(tune["active"]), active_steps])
		# SPREAD05 CHANGED CONTRACT (see TUNING): accent profiles must show the
		# accent (unchanged); the Scarab must NOT, while its real ACTIVE samples
		# still show the ground sector on every step (the mandatory warning).
		if bool(tune["accent"]):
			check(accent_seen and held_during, "%s: the strike accent showed and the slot was held through the strike" % tag)
		else:
			check(not accent_seen and active_steps > 0 and sector_steps == active_steps and held_during,
				"%s: NO strike accent (pincer removed); the ground sector showed on all %d ACTIVE samples and the slot was held"
				% [tag, active_steps])
		check(int(arena.combat.get("enemy_melee_judged")) > judged_before
			and int(arena.combat.get("immune_contacts")) > immune_before and int(arena.run_state.hits_taken) == hits_before,
			"%s: the real strike reached the ONE judge; the immune player refused it" % tag)
		check(int(enemy.get("melee_strike_cues")) == int(tune["windows"]),
			"%s: one strike cue per hit window (%d)" % [tag, int(enemy.get("melee_strike_cues"))])
		check(sfx(STRIKE_CUE) - strike_cues <= int(tune["windows"]), "%s: no repeated strike voices" % tag)
		# RECOVERY: the slot is free, the warning hidden, still no motion.
		check(phase_of(enemy) == P_RECOVERY and int(service.call("slot_of", enemy)) == -1
			and int(service.call("visible_parts")) == 0, "%s: slot and warning released at the end of the strike" % tag)
		var recovery_steps := 0
		var still_recovering := true
		while phase_of(enemy) == P_RECOVERY and recovery_steps < steps(2.0):
			recovery_steps += 1
			await physics_frame
			if phase_of(enemy) == P_RECOVERY:
				still_recovering = still_recovering and flat_velocity(enemy).length() < 0.05
		check(absf(float(recovery_steps) * step_seconds() - float(tune["recovery"])) <= 2.0 * step_seconds() + 0.001,
			"%s: recovery %.3f s (%d steps)" % [tag, float(tune["recovery"]), recovery_steps])
		check(still_recovering, "%s: no voluntary motion during the recovery" % tag)
		check(phase_of(enemy) == P_COOLDOWN, "%s: COOLDOWN after the recovery" % tag)
		var cooldown_steps := await count_phase(enemy, P_COOLDOWN, 2.0)
		check(absf(float(cooldown_steps) * step_seconds() - float(tune["cooldown"])) <= 2.0 * step_seconds() + 0.001,
			"%s: cooldown %.3f s (%d steps)" % [tag, float(tune["cooldown"]), cooldown_steps])
		check(await wait_phase(enemy, P_WINDUP, 1.5) and int(enemy.get("melee_starts")) == 2,
			"%s: the next attack starts after the cooldown (still in range)" % tag)
		# An accepted strike through a CARRIED Cure: the real judge, no episode.
		arena.run_state.cures = 1
		arena.run_state.immunity_remaining = 0.0
		var accepted_before := int(enemy.get("melee_hits_accepted"))
		_hit_results.clear()
		check(await wait_phase(enemy, P_RECOVERY, 2.0), "%s: second strike completed" % tag)
		arena.run_state.immunity_remaining = 1.0e6
		# Explicit hostile attack profiles: an infecting
		# profile is still stopped by the carried Cure (HIT_CURED, Cure used); the
		# non-infecting Scarab bite is a damage-only hit that KEEPS the Cure.
		var infecting := bool(tune["infects"])
		var expected_result := RunState.HIT_CURED if infecting else RunState.HIT_DAMAGED
		var expected_cures := 0 if infecting else 1
		check(int(enemy.get("melee_hits_accepted")) == accepted_before + 1 and _hit_results.size() == 1
			and _hit_results[0] == expected_result and not bool(arena.run_state.infected)
			and int(arena.run_state.cures) == expected_cures,
			"%s: a real strike is ONE accepted hit through the judge (%s)" % [tag, String(expected_result)])
	check(int((service.call("snapshot") as Dictionary).get("max_held", 0)) == 1, "one actor never holds two slots")


# ------------------------------------------------------------------ judge --

func _test_judge() -> void:
	var arena := await new_arena(5151)
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var state: RunState = arena.run_state
	var direction := clear_direction(arena, 3.0)
	# 1. Cures FIRST in the same Arena step.
	check(int(state.get_capacity()) == 1, "a fresh run carries a 1-cure pouch (needed for the order proof)")
	state.cures = state.get_capacity()
	var walker := spawn_melee(arena, WALKER, direction * 1.3)
	var pickup: Node3D = arena.cures.spawn_cure(hero.global_position, false, true)
	if not require(walker != null and pickup != null, "a walker and a cure pickup"):
		return
	pickup.global_position = hero.global_position
	await physics(3)
	check(is_instance_valid(pickup) and not bool(pickup.get("consumed")), "a FULL pouch leaves the pickup on the ground")
	if not require(await wait_phase(walker, P_ACTIVE, 3.0), "the walker strikes"):
		return
	# This step's Arena _physics_process has not run yet: empty the pouch and
	# drop the immunity NOW, so the SAME step collects the cure, then judges.
	_hit_results.clear()
	state.cures = 0
	state.immunity_remaining = 0.0
	await physics(1)
	state.immunity_remaining = 1.0e6
	check(_hit_results.size() == 1 and _hit_results[0] == RunState.HIT_CURED,
		"the same step: cure STORED first, then the strike is HIT_CURED (%s)" % str(_hit_results))
	check(not bool(state.infected) and state.cures == 0 and (not is_instance_valid(pickup) or bool(pickup.get("consumed"))),
		"no infection; the picked cure was used by the strike")
	check(int(walker.get("melee_hits_accepted")) == 1, "the combo's ledger holds ONE accepted hit")
	await wait_phase(walker, P_COOLDOWN, 2.0)
	# 2. An immune span is judged ONCE, refused and consumed: clearing the
	# immunity and polling again in the same step replays nothing (both polls
	# run before this step's own Arena step, which then finds it judged too).
	var immune_before := int(arena.combat.get("immune_contacts"))
	var hits := state.hits_taken
	check(await wait_phase(walker, P_ACTIVE, 3.0), "the next strike (immune)")
	var judged_before := int(arena.combat.get("enemy_melee_judged"))
	arena.combat.poll_contact_hits()
	check(int(arena.combat.get("enemy_melee_judged")) == judged_before + 1
		and int(arena.combat.get("immune_contacts")) == immune_before + 1, "the immune span was judged once and refused")
	state.immunity_remaining = 0.0
	state.cures = 1
	arena.combat.poll_contact_hits()
	check(int(arena.combat.get("enemy_melee_judged")) == judged_before + 1 and state.hits_taken == hits and state.cures == 1,
		"a second poll in the same step finds the span consumed (no replay after the immunity ended)")
	state.immunity_remaining = 1.0e6
	await wait_phase(walker, P_COOLDOWN, 2.0)
	# Sand Step protection: an explicit strike is refused as PROTECTED by the
	# same judge (before immunity / cures), and nothing is delivered later.
	arena.player.call("apply_upgrade", &"sand_step")
	check(await wait_phase(walker, P_ACTIVE, 3.0), "a strike while the player dashes")
	var context: RefCounted = walker.get("melee_context")
	arena.player.call("request_dash", Vector3(-direction.z, 0.0, direction.x))
	await physics(1)
	if require(bool(arena.player.call("is_contact_protected")) and context != null, "Sand Step protection is active"):
		state.immunity_remaining = 0.0
		state.cures = 1
		var protected_before := int(arena.combat.get("protected_contacts"))
		check(not bool(arena.combat.call("judge_melee_hit", walker, context)) and state.cures == 1
			and int(arena.combat.get("protected_contacts")) == protected_before + 1,
			"a protected explicit strike is refused before immunity / cures (counted as protected)")
		hits = state.hits_taken
		var accepted_before := int(walker.get("melee_hits_accepted"))
		await wait_phase(walker, P_COOLDOWN, 2.0)
		check(state.hits_taken <= hits + 1 and int(walker.get("melee_hits_accepted")) <= accepted_before + 1,
			"after the protection nothing queued is delivered: at most the strike's own one hit")
	state.immunity_remaining = 1.0e6
	reset_area(arena)
	await physics(2)
	# 3. Plain contact is harmless (poll and judge_contact).
	var presser := spawn_melee(arena, WALKER, direction * 0.95)
	if not require(presser != null, "a pressing walker"):
		return
	presser.set_physics_process(false)
	await physics(3)
	state.immunity_remaining = 0.0
	state.cures = 1
	hits = state.hits_taken
	var refused := int(arena.combat.get("migrated_contacts_refused"))
	arena.combat.poll_contact_hits()
	check(bool(presser.call("is_touching_player")) and state.hits_taken == hits,
		"a touching migrated Walker without an attack: the real poll accepts nothing")
	check(not bool(arena.combat.judge_contact(presser)) and state.hits_taken == hits and state.cures == 1,
		"judge_contact on it is refused before register_hit / cures")
	check(int(arena.combat.get("migrated_contacts_refused")) >= refused + 2, "both refusals counted as migrated contacts")
	state.immunity_remaining = 1.0e6
	reset_area(arena)
	await physics(2)
	# 4. A NO-OP profile: judged and refused BEFORE any side effect.
	# CHANGED CONTRACT (damage-only hits, infects = false):
	# OLD infects = false alone was refused; NEW infects = false with HP damage
	# is a REAL damaging hit (covered by tests/regression/
	# health_damage_gameplay.gd), so the refused fixture now also has 0 HP:
	# exactly the profile that still does nothing.
	var harmless := spawn_melee(arena, WALKER, direction * 1.3)
	if not require(harmless != null, "a walker for the flag case"):
		return
	(harmless.get("melee") as Resource).set("infects", false)
	(harmless.get("melee") as Resource).set("hp_damage", 0.0)
	if not require(await wait_phase(harmless, P_WINDUP, 3.0), "it starts an attack"):
		return
	check(not bool((harmless.get("melee_context") as RefCounted).get("infects"))
		and is_zero_approx(float((harmless.get("melee_context") as RefCounted).get("hp_damage"))),
		"its frozen context says infects = false and 0 HP (a no-op profile)")
	state.immunity_remaining = 0.0
	state.cures = 1
	hits = state.hits_taken
	var ignored: int = state.hits_ignored
	var flag_before := int(arena.combat.get("enemy_melee_refused_flag"))
	_hit_results.clear()
	await wait_phase(harmless, P_RECOVERY, 2.0)
	check(int(arena.combat.get("enemy_melee_refused_flag")) > flag_before, "its strike reached the judge and was refused by the flag")
	check(state.hits_taken == hits and state.hits_ignored == ignored and state.cures == 1 and not bool(state.infected)
		and _hit_results.is_empty(), "no register_hit, no cure used, no infection, no feedback")
	state.immunity_remaining = 1.0e6


# ----------------------------------------------------------------- runner --

func _test_runner() -> void:
	var arena := await new_arena(6161)
	if not require(arena != null, "an arena"):
		return
	var state: RunState = arena.run_state
	var direction := clear_direction(arena, 3.0)
	var runner := spawn_melee(arena, RUNNER, direction * 1.2)
	if not require(runner != null and await wait_phase(runner, P_WINDUP, 3.0), "a runner winds up"):
		return
	state.cures = 1
	state.immunity_remaining = 0.0
	_hit_results.clear()
	var cleared := 0
	var guard := 0
	while phase_of(runner) != P_RECOVERY and guard < steps(1.5):
		guard += 1
		await physics_frame
		if not _hit_results.is_empty():
			# Clear the immunity ON PURPOSE (and give a cure back) before the
			# second claw: the combo ledger alone must refuse it.
			state.immunity_remaining = 0.0
			state.cures = 1
			cleared += 1
	state.immunity_remaining = 1.0e6
	var combo := combo_of(runner)
	check(_hit_results.size() == 1, "ONE accepted hit for the whole double-claw combo (%d)" % _hit_results.size())
	check(cleared > 0, "the immunity was cleared on purpose after the first hit")
	check(int(runner.get("melee_hits_accepted")) == 1 and bool(combo.get("accepted")), "the accepted-hit ledger is set")
	check(int(combo.get("spans_rejected")) > 0, "later spans of the second claw were refused by the ledger")
	check(int(runner.get("melee_strike_cues")) == 2, "two claws, two strike cues")
	check(int(state.cures) == 1 and int(state.cures_used) >= 1, "one cure used, the returned one stays")
	check(await wait_phase(runner, P_WINDUP, 3.0) and not bool(combo_of(runner).get("accepted")),
		"the next combo starts with a fresh ledger")
	# Atomic acceptance: acceptance is ATOMIC across judge callbacks. A hit_accepted
	# listener runs INSIDE the judge. "judge": it clears the immunity and
	# calls the PUBLIC judge_melee_hit with the source's live context;
	# "clear": it travel-clears (the source is cancelled inside the callback
	# and the running resolution pass must stop at the epoch change).
	var service := service_of(arena)
	for mode: String in ["judge", "clear"]:
		reset_area(arena)
		await physics(2)
		var claw := spawn_melee(arena, RUNNER, direction * 1.2)
		if not require(claw != null and await wait_phase(claw, P_WINDUP, 3.0), "%s: a runner winds up" % mode):
			continue
		var flight := int((claw.get("melee_context") as RefCounted).get("flight_id"))
		state.cures = 1
		state.immunity_remaining = 0.0
		var hits_before := state.hits_taken
		var used_before := state.cures_used
		var invalidated_before := int(service.get("passes_invalidated"))
		_hit_results.clear()
		_nested_arena = arena
		_nested_mode = mode
		_nested_calls = 0
		_nested_context_live = false
		_nested_result = true
		arena.combat.hit_accepted.connect(_on_hit_nested)
		var step_guard := 0
		while is_instance_valid(claw) and phase_of(claw) != P_RECOVERY and phase_of(claw) != P_COOLDOWN \
				and step_guard < steps(1.5):
			step_guard += 1
			await physics_frame
		arena.combat.hit_accepted.disconnect(_on_hit_nested)
		_nested_mode = ""
		state.immunity_remaining = 1.0e6
		check(_nested_calls == 1, "%s: the first accepted hit's callback ran (once)" % mode)
		check(state.hits_taken == hits_before + 1 and _hit_results.size() == 1 and _hit_results[0] == RunState.HIT_CURED,
			"%s: exactly ONE accepted hit (hits_taken +%d, %s)" % [mode, state.hits_taken - hits_before, str(_hit_results)])
		check(not bool(state.infected) and state.cures == 0 and state.cures_used == used_before + 1,
			"%s: the carried cure was consumed ONCE and the player was never infected" % mode)
		check(int(claw.get("melee_hits_accepted")) == 1, "%s: the combo's ledger holds the one accepted hit" % mode)
		if mode == "judge":
			check(_nested_context_live and not _nested_result,
				"judge: the PUBLIC judge called inside the callback with the live context is refused")
			check(int(claw.get("melee_strike_cues")) == 2, "judge: both claws still struck (2 windows, 1 accepted hit)")
		else:
			check(phase_of(claw) == P_COOLDOWN and int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0,
				"clear: the travel clear inside the callback cancelled the combo, its slot and warning at once")
			check(int(service.get("passes_invalidated")) > invalidated_before,
				"clear: the running resolution pass stopped at the lifecycle epoch change")
			check(await wait_phase(claw, P_WINDUP, 3.0) and not bool(combo_of(claw).get("accepted"))
				and int((claw.get("melee_context") as RefCounted).get("flight_id")) != flight,
				"clear: the NEXT combo starts with a fresh ledger (the old acceptance never marks it)")


# ------------------------------------------------------------------ evade --

func _test_evade() -> void:
	var arena := await new_arena(7171)
	if not require(arena != null, "an arena"):
		return
	var hero: Node3D = arena.player
	var state: RunState = arena.run_state
	var direction := clear_direction(arena, 4.0)
	var side := Vector3(-direction.z, 0.0, direction.x)
	# Each case: wait for a windup, move the player RELATIVE TO THE ATTACKER,
	# open the judgement. The aim points from the attacker towards -direction.
	#   out of range  3.5 m away along the aim (beyond reach + capsule radius)
	#   side step     1.2 m at 90 degrees (inside the reach, outside the arc)
	#   behind        1.2 m behind the attacker (inside the reach, 180 degrees)
	var cases := [["out of range", direction * -3.5], ["side step", side * 1.2], ["behind", direction * 1.2]]
	for entry: Array in cases:
		reset_area(arena)
		await physics(2)
		var home := hero.global_position
		var dodged := spawn_melee(arena, WALKER, direction * 1.3)
		if not require(dodged != null and await wait_phase(dodged, P_WINDUP, 3.0), "%s: windup" % String(entry[0])):
			continue
		hero.global_position = dodged.global_position + (entry[1] as Vector3)
		state.cures = 1
		state.immunity_remaining = 0.0
		_hit_results.clear()
		await wait_phase(dodged, P_RECOVERY, 2.0)
		state.immunity_remaining = 1.0e6
		check(_hit_results.is_empty() and int(dodged.get("melee_hits_accepted")) == 0,
			"%s: the fixed swing misses (no lock-on)" % String(entry[0]))
		hero.global_position = home
		await physics(2)
	# A wall between attacker and player: one LOS ray, no hit.
	reset_area(arena)
	await physics(2)
	var service := service_of(arena)
	var walker := spawn_melee(arena, WALKER, direction * 1.5)
	if require(walker != null and await wait_phase(walker, P_WINDUP, 3.0), "wall: windup"):
		# Thin along its local Z, turned so Z runs along the attack line.
		var wall := add_box(arena, hero.global_position + direction * 0.78 + Vector3.UP * 1.0, Vector3(2.0, 2.0, 0.12))
		wall.global_basis = Basis.looking_at(direction, Vector3.UP)
		var blocked_before := int(service.get("los_blocked"))
		state.cures = 1
		state.immunity_remaining = 0.0
		_hit_results.clear()
		await wait_phase(walker, P_RECOVERY, 2.0)
		state.immunity_remaining = 1.0e6
		check(int(service.get("los_blocked")) > blocked_before and _hit_results.is_empty(),
			"wall: the strike's line of sight is blocked; no hit")
		check(int((service.call("snapshot") as Dictionary).get("max_rays_in_pass", 99)) <= 6, "at most one ray per slot per pass")
		wall.queue_free()
	# Knockback during the warning: real motion, fixed aim, warning at the
	# REAL body position.
	reset_area(arena)
	await physics(2)
	var tank := spawn_melee(arena, TANK, direction * 2.0)
	if require(tank != null and await wait_phase(tank, P_WINDUP, 4.0), "knock: tank windup"):
		var aim: Vector3 = combo_of(tank).get("aim")
		var before := tank.global_position
		var windup_cues := int(tank.get("melee_windup_cues"))
		var advances := int(tank.get("melee_advances"))
		var shown_before := int(service.get("warnings_shown"))
		tank.call("apply_knockback", side, 8.0)
		await physics(6)
		var moved := flat(tank.global_position, before)
		check(moved > 0.2 and phase_of(tank) == P_WINDUP, "knock: the committed body really moved (%.2f m)" % moved)
		check((combo_of(tank).get("aim") as Vector3).is_equal_approx(aim), "knock: the aim stayed fixed")
		var slot := int(service.call("slot_of", tank))
		var zone: Sprite3D = service.call("zone_sprite", slot)
		check(zone != null and flat(zone.global_position, tank.global_position) < 0.05,
			"knock: the ground sector follows the REAL body")
		# The POST-MOVE placement adds no cue, no clock step and no extra show
		# (one show per active step, as before the knock).
		check(int(tank.get("melee_windup_cues")) == windup_cues and int(tank.get("melee_advances")) == advances + 6
			and int(service.get("warnings_shown")) == shown_before + 6 and int(service.get("warnings_followed")) > 0,
			"knock: the placement follows without an extra cue, clock step or show")
		var pulled := float(tank.call("receive_ultimate_pull", -side * 2.0))
		check(pulled > 0.0, "an Ultimate pull during the warning is accepted by the one movement loop (%.2f m/s)" % pulled)
	# ANOTHER HEIGHT (real bodies): during a windup the real player is
	# put on a 1.4 m plinth next to the attacker (beyond max_vertical_gap). The
	# strike is never a candidate (never judged, no hit) and no new attack
	# starts against the raised target.
	reset_area(arena)
	await physics(2)
	var climber := spawn_melee(arena, WALKER, direction * 1.3)
	if require(climber != null and await wait_phase(climber, P_WINDUP, 3.0), "height: windup"):
		var ground := hero.global_position
		var plinth := add_box(arena, ground + Vector3.UP * 0.7, Vector3(1.4, 1.4, 1.4))
		hero.global_position = ground + Vector3.UP * 1.5
		state.cures = 1
		state.immunity_remaining = 0.0
		var judged_before := int(arena.combat.get("enemy_melee_judged"))
		_hit_results.clear()
		await wait_phase(climber, P_RECOVERY, 2.0)
		var lifted := hero.global_position.y - ground.y
		check(lifted > 1.2, "height: the real player stands on the plinth (%.2f m up)" % lifted)
		check(_hit_results.is_empty() and int(climber.get("melee_hits_accepted")) == 0
			and int(arena.combat.get("enemy_melee_judged")) == judged_before,
			"height: the strike 1.4 m below is never a candidate (not judged, no hit)")
		var starts_before := int(climber.get("melee_starts"))
		await physics(steps(1.5))
		state.immunity_remaining = 1.0e6
		check(int(climber.get("melee_starts")) == starts_before and _hit_results.is_empty(),
			"height: no new attack starts against a target out of height")
		check(climber.global_position.is_finite() and hero.global_position.is_finite(), "height: positions stay finite")
		hero.global_position = ground
		plinth.queue_free()
		await physics(2)
	# ZERO DISTANCE / OVERLAP (real bodies): a Walker spawned exactly on
	# the player (the overlap release phases it through the capsule). Its aim
	# is the deterministic fallback; any accepted hit can only come from its
	# real strike (ACTIVE), at most one per combo; everything stays finite.
	reset_area(arena)
	await physics(2)
	var hugger := spawn_melee(arena, WALKER, Vector3.ZERO)
	if require(hugger != null and await wait_phase(hugger, P_WINDUP, 3.0), "zero distance: windup"):
		var lock: Vector3 = combo_of(hugger).get("aim")
		check(lock.is_finite() and absf(lock.length() - 1.0) < 0.001 and absf(lock.y) < 0.0001,
			"zero distance: the fixed aim is a finite flat unit direction")
		check(int(combo_of(hugger).get("target_id")) == hero.get_instance_id()
			and int((hugger.get("melee_context") as RefCounted).get("source_id")) == hugger.get_instance_id(),
			"zero distance: locked on the real player; the frozen context's source is the attacker")
		state.cures = 1
		state.immunity_remaining = 0.0
		_hit_results.clear()
		_hit_phases.clear()
		await wait_phase(hugger, P_RECOVERY, 2.0)
		state.immunity_remaining = 1.0e6
		var only_strikes := true
		for hit_phase: int in _hit_phases:
			only_strikes = only_strikes and hit_phase == P_ACTIVE
		check(_hit_results.size() <= 1 and only_strikes and int(hugger.get("melee_hits_accepted")) == _hit_results.size(),
			"zero distance: no phantom hit (only the real strike, at most once; %d)" % _hit_results.size())
		check(hugger.global_position.is_finite() and hero.global_position.is_finite() and flat_velocity(hugger).is_finite(),
			"zero distance: positions and velocity stay finite")
	# TARGET CHANGE (real bodies): the windup locked the real player;
	# the run's resolver target is then switched to a decoy standing on the
	# same spot. The locked strike is never a candidate for another target.
	# Positive control: target restored, the next combo lands once.
	reset_area(arena)
	await physics(2)
	var switcher := spawn_melee(arena, WALKER, direction * 1.3)
	if require(switcher != null and await wait_phase(switcher, P_WINDUP, 3.0), "target change: windup"):
		var locked_aim: Vector3 = combo_of(switcher).get("aim")
		check(int(combo_of(switcher).get("target_id")) == hero.get_instance_id(), "target change: the windup locked the real player")
		var decoy := CharacterBody3D.new()
		decoy.name = "MeleeDecoyTarget"
		decoy.collision_layer = 0
		decoy.collision_mask = 0
		arena.add_child(decoy)
		decoy.global_position = hero.global_position
		service.set("player", decoy)
		state.cures = 1
		state.immunity_remaining = 0.0
		var judged_at_switch := int(arena.combat.get("enemy_melee_judged"))
		_hit_results.clear()
		await wait_phase(switcher, P_RECOVERY, 2.0)
		state.immunity_remaining = 1.0e6
		service.set("player", hero)
		decoy.queue_free()
		check(_hit_results.is_empty() and int(switcher.get("melee_hits_accepted")) == 0
			and int(arena.combat.get("enemy_melee_judged")) == judged_at_switch,
			"target change: a strike locked on another target is never a candidate (not judged, no hit)")
		check(int(combo_of(switcher).get("target_id")) == hero.get_instance_id()
			and (combo_of(switcher).get("aim") as Vector3).is_equal_approx(locked_aim),
			"target change: the lock (target id, aim) never moved")
		check(await wait_phase(switcher, P_WINDUP, 3.0) and int(combo_of(switcher).get("target_id")) == hero.get_instance_id(),
			"target change: restored, the next combo locks the real player")
		state.cures = 1
		state.immunity_remaining = 0.0
		_hit_results.clear()
		await wait_phase(switcher, P_RECOVERY, 2.0)
		state.immunity_remaining = 1.0e6
		check(_hit_results.size() == 1 and int(switcher.get("melee_hits_accepted")) == 1,
			"target change: positive control, the same geometry lands ONE hit on the real target")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	var arena := await new_arena(8181)
	if not require(arena != null, "an arena"):
		return
	var state: RunState = arena.run_state
	var service := service_of(arena)
	var direction := clear_direction(arena, 3.0)
	# Death during the windup and during the strike.
	for wanted: int in [P_WINDUP, P_ACTIVE]:
		reset_area(arena)
		await physics(2)
		var walker := spawn_melee(arena, WALKER, direction * 1.3)
		if not require(walker != null and await wait_phase(walker, wanted, 3.0), "death case %d" % wanted):
			continue
		var id := walker.get_instance_id()
		var judged := int(arena.combat.get("enemy_melee_judged"))
		state.cures = 1
		state.immunity_remaining = 0.0
		_hit_results.clear()
		walker.call("take_hit", 1.0e9)
		check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0,
			"death (phase %d): slot and every warning part released synchronously" % wanted)
		await physics(steps(0.6))
		state.immunity_remaining = 1.0e6
		check(_hit_results.is_empty() and int(arena.combat.get("enemy_melee_judged")) == judged,
			"death (phase %d): no later strike from instance %d" % [wanted, id])
	# Queued deletion: a body QUEUED FOR DELETION never hits before its deferred
	# removal. A real Runner at 1.2 m; the player stays immune until the
	# strike is really ACTIVE, then the immunity is removed and the poll runs.
	# Alive control: exactly one real accepted hit in that window. Same case
	# with queue_free() right before the poll: no hit, slot and warning freed.
	for queued: bool in [false, true]:
		var label: String = "queued" if queued else "alive control"
		reset_area(arena)
		await physics(2)
		var victim := spawn_melee(arena, RUNNER, direction * 1.2)
		if not require(victim != null and await wait_phase(victim, P_ACTIVE, 3.0), "%s: a real strike" % label):
			continue
		state.cures = 1
		state.immunity_remaining = 0.0
		var hits_before := state.hits_taken
		_hit_results.clear()
		if queued:
			victim.queue_free()
		arena.combat.poll_contact_hits()
		state.immunity_remaining = 1.0e6
		if queued:
			check(state.hits_taken == hits_before and _hit_results.is_empty() and state.cures == 1,
				"queued: no hit before the deferred removal (cure kept)")
			check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0,
				"queued: its slot and every warning part were released at once")
			await physics(2)
			check(not is_instance_valid(victim) and state.hits_taken == hits_before and _hit_results.is_empty(),
				"queued: removed without any later hit")
		else:
			check(state.hits_taken == hits_before + 1 and _hit_results.size() == 1 and _hit_results[0] == RunState.HIT_CURED,
				"alive control: exactly one real accepted hit in the same window")
			check(int(victim.get("melee_hits_accepted")) == 1 and not bool(victim.get("is_dead")),
				"alive control: the living source's ledger holds it")
	# Travel clear: every attack cancelled now, the service stays usable.
	reset_area(arena)
	await physics(2)
	var traveller := spawn_melee(arena, WALKER, direction * 1.3)
	if require(traveller != null and await wait_phase(traveller, P_WINDUP, 3.0), "travel: windup"):
		arena.combat.cancel_hostile_for_travel()
		check(phase_of(traveller) == P_COOLDOWN and int(service.call("held_count")) == 0
			and int(service.call("visible_parts")) == 0 and not bool(service.get("closed")),
			"travel: cancelled at once (COOLDOWN), no slot, no warning; the service stays open")
		check(int(traveller.get("melee_cancels")) == 1, "travel: one cancel")
		await physics(2)
		var zero_steps := 0
		while phase_of(traveller) == P_COOLDOWN and zero_steps < steps(2.0):
			zero_steps += 1
			await physics_frame
		check(await wait_phase(traveller, P_WINDUP, 2.0), "travel: the same actor attacks again later")
	# Pause: no clock, no catch-up.
	reset_area(arena)
	await physics(2)
	var paused_walker := spawn_melee(arena, WALKER, direction * 1.3)
	if require(paused_walker != null and await wait_phase(paused_walker, P_WINDUP, 3.0), "pause: windup"):
		var left := float(clock_of(paused_walker).call("windup_left"))
		arena.toggle_pause()
		await physics(30)
		check(absf(float(clock_of(paused_walker).call("windup_left")) - left) < 0.0001, "pause: the windup clock stands still")
		arena.toggle_pause()
		await physics(1)
		check(phase_of(paused_walker) == P_WINDUP, "resume: no catch-up (still in the windup)")
	# The secured finale's combat call and RESULT close the service for good.
	reset_area(arena)
	await physics(2)
	var closer := spawn_melee(arena, WALKER, direction * 1.3)
	if require(closer != null and await wait_phase(closer, P_WINDUP, 3.0), "close: windup"):
		arena.combat.cancel_pending_effects()
		check(bool(service.get("closed")) and phase_of(closer) == P_COOLDOWN and int(service.call("held_count")) == 0,
			"secured finale call: closed, the attack cancelled")
		var starts := int(closer.get("melee_starts"))
		await physics(steps(1.5))
		check(int(closer.get("melee_starts")) == starts and phase_of(closer) != P_WINDUP,
			"closed (not missing): no new attack ever starts")
		check(not bool(closer.call("infects_on_contact")) and bool(closer.call("uses_melee_attacks")),
			"closed (not missing): no legacy contact fallback either")
		check(int(service.call("try_begin", closer, 99)) == -1 and int(service.get("refused_after_close")) >= 1,
			"a closed service refuses every slot")
		arena.combat.close_hostile_attacks()
		check(int(service.get("closes")) == 1, "close is idempotent")
	# Leaving the tree releases everything (new arena: the old one is closed).
	var old_service_id := service.get_instance_id()
	arena = await new_arena(8282)
	if not require(arena != null, "a second arena"):
		return
	service = service_of(arena)
	check(service.get_instance_id() != old_service_id and int(service.get("slots_granted")) == 0
		and not bool(service.get("closed")), "a fresh run owns a fresh, open service")
	direction = clear_direction(arena, 3.0)
	var leaver := spawn_melee(arena, WALKER, direction * 1.3)
	if require(leaver != null and await wait_phase(leaver, P_ACTIVE, 3.0), "exit: strike"):
		leaver.get_parent().remove_child(leaver)
		check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0,
			"leaving the tree releases the slot and the warning")
		check(phase_of(leaver) == P_READY and int(leaver.get("melee_cancels")) == 1, "a strike aborted on exit (no cooldown)")
		leaver.queue_free()
	# A never-bound actor (bare instance, same data): no attack.
	# CHANGED CONTRACT (body contact never hurts):
	# OLD it kept the legacy contact infection; NEW its body is harmless too.
	var bare: CharacterBody3D = (load("res://scenes/enemies/enemy.tscn") as PackedScene).instantiate()
	bare.set("definition", load(WALKER))
	bare.set("player", arena.player)
	arena.enemies.add_child(bare)
	bare.global_position = arena.player.global_position + direction * 1.2
	await physics(steps(1.5))
	check(not bool(bare.call("uses_melee_attacks")) and not bool(bare.call("infects_on_contact"))
		and bare.call("current_player_attack") == null and int(bare.get("melee_starts")) == 0,
		"never bound: no attack and a harmless body (data module alone starts nothing)")
	bare.queue_free()
	# RESULT: the run's own result path closes the service.
	reset_area(arena)
	await physics(2)
	var last := spawn_melee(arena, WALKER, direction * 1.3)
	if require(last != null and await wait_phase(last, P_WINDUP, 3.0), "result: windup"):
		arena.call("finish_run", false, &"test")
		await frames(3)
		check(bool(service.get("closed")) and int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0,
			"RESULT: closed, no slot, no warning")
	# Restart: a fresh arena again owns a fresh service.
	var closed_id := service.get_instance_id()
	var restarted := await new_arena(8383)
	check(restarted != null and service_of(restarted).get_instance_id() != closed_id
		and not bool(service_of(restarted).get("closed")), "Restart: a fresh service")
	await _test_cancel_transaction()
	await _test_cancel_judgement()


func _on_tx_zone_visibility() -> void:
	# Runs SYNCHRONOUSLY inside the service's hide of the watched part, i.e.
	# in the middle of a travel clear, with the flow still PLAYING. Fires once.
	if _tx_mode == "" or not is_instance_valid(_tx_zone) or _tx_zone.visible:
		return
	var mode := _tx_mode
	_tx_mode = ""
	_tx_fired += 1
	_tx_saw_cancelling = bool(_tx_service.call("is_cancelling"))
	if mode == "nested_clear":
		_tx_service.call("clear_for_travel")
	elif mode == "nested_close":
		_tx_service.call("close")
	if is_instance_valid(_tx_applicant):
		# Another LEGITIMATE actor's real start path (not a fixture shortcut).
		_tx_applicant.call("_try_begin_melee", _tx_arena.player.global_position - _tx_applicant.global_position)


func _tx_watch(holder: Node3D, applicant: Node3D, mode: String) -> bool:
	# Connects the fixture to the CURRENT warning sector of `holder`.
	var slot := int(_tx_service.call("slot_of", holder))
	_tx_zone = _tx_service.call("zone_sprite", slot) as Sprite3D
	if _tx_zone == null or not _tx_zone.visible:
		return false
	_tx_applicant = applicant
	_tx_mode = mode
	_tx_fired = 0
	_tx_saw_cancelling = false
	_tx_zone.visibility_changed.connect(_on_tx_zone_visibility)
	return true


func _tx_unwatch() -> void:
	if is_instance_valid(_tx_zone) and _tx_zone.visibility_changed.is_connected(_on_tx_zone_visibility):
		_tx_zone.visibility_changed.disconnect(_on_tx_zone_visibility)
	_tx_mode = ""
	_tx_zone = null
	_tx_applicant = null


func _tx_rearm(actor: Node3D) -> bool:
	# Positive control: the SAME real start path, after the clear returned, with
	# the actor's own clock primed to READY (cooldown and retry cleared).
	actor.call("cancel_melee_attack")
	var clock := clock_of(actor)
	clock.call("prime_cooldown", 0.0)
	clock.call("prime_retry", 0.0)
	actor.call("_try_begin_melee", _tx_arena.player.global_position - actor.global_position)
	return phase_of(actor) == P_WINDUP and int(_tx_service.call("slot_of", actor)) >= 0


func _test_cancel_transaction() -> void:
	# Cancellation transaction: a travel clear is an ADMISSION TRANSACTION. Two real Runners next
	# to the immune, disarmed player, physics disabled (stepped only through
	# their real start path). A really winds up and holds a slot; while the
	# real clear_for_travel() hides A's sector (flow still PLAYING), that
	# part's visibility_changed listener runs B's real _try_begin_melee. The
	# clear must still return with NO slot held and NO part visible; after it
	# returned the same start succeeds (positive control). Then the same with
	# a NESTED clear and a NESTED close inside the listener.
	var arena := await new_arena(8484)
	if not require(arena != null, "transaction: an arena"):
		return
	var service := service_of(arena)
	_tx_arena = arena
	_tx_service = service
	var direction := clear_direction(arena, 3.0)
	var side := Vector3(-direction.z, 0.0, direction.x)
	# Both inside the Runner's 1.30 m start distance (1.21 m), 1 m apart.
	var runner_a := spawn_melee(arena, RUNNER, direction * 1.1 + side * 0.5)
	if not require(runner_a != null and await wait_phase(runner_a, P_WINDUP, 3.0), "transaction: A really winds up"):
		return
	runner_a.set_physics_process(false)
	var runner_b := spawn_melee(arena, RUNNER, direction * 1.1 - side * 0.5)
	if not require(runner_b != null, "transaction: B spawned"):
		return
	runner_b.set_physics_process(false)
	clock_of(runner_b).call("prime_retry", 0.0)
	await physics(1)
	check(int(service.call("held_count")) == 1 and int(service.call("slot_of", runner_b)) == -1,
		"transaction: only A holds a slot before the clear")
	# 1. Admission attempted from inside the clear.
	var refusals_b := int(runner_b.get("melee_refusals"))
	var blocked := int(service.get("admissions_blocked"))
	var cues_b := int(runner_b.get("melee_windup_cues"))
	if require(_tx_watch(runner_a, runner_b, "admit"), "transaction: A's sector is shown"):
		check(int(arena.get("flow_state")) == FLOW_PLAYING and bool(service.call("is_live")),
			"transaction: the flow is PLAYING (live service) when the clear starts")
		service.call("clear_for_travel")
		_tx_unwatch()
		check(_tx_fired == 1 and _tx_saw_cancelling, "the listener ran once, INSIDE the clear's sweep")
		check(int(runner_b.get("melee_refusals")) == refusals_b + 1 and int(service.get("admissions_blocked")) > blocked,
			"B's real start really asked for admission and was refused by the running clear")
		check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0,
			"after the clear: held_count 0 and no visible warning part (held %d, visible %d)" % [
				int(service.call("held_count")), int(service.call("visible_parts"))])
		check(phase_of(runner_b) != P_WINDUP and int(runner_b.get("melee_windup_cues")) == cues_b
			and int(service.call("slot_of", runner_b)) == -1, "B committed nothing: no windup, no cue, no slot")
		check(phase_of(runner_a) == P_COOLDOWN and not bool(service.get("closed")) and not bool(service.call("is_cancelling")),
			"A cancelled; the service stays open and the transaction guard is closed again")
		check(_tx_rearm(runner_b) and int(service.call("held_count")) == 1 and int(service.call("visible_parts")) >= 1,
			"positive control: after the clear the same real start is admitted (held 1, sector shown)")
	# 2. A NESTED clear inside the sweep (B now holds), then A's real start.
	var epoch := int(service.get("epoch"))
	var nested := int(service.get("nested_cancels"))
	var cues_a := int(runner_a.get("melee_windup_cues"))
	clock_of(runner_a).call("prime_cooldown", 0.0)
	clock_of(runner_a).call("prime_retry", 0.0)
	if require(_tx_watch(runner_b, runner_a, "nested_clear"), "nested clear: B's sector is shown"):
		service.call("clear_for_travel")
		_tx_unwatch()
		check(_tx_fired == 1 and int(service.get("nested_cancels")) == nested + 1 and int(service.get("epoch")) == epoch + 2,
			"the nested clear ran once inside the outer sweep (both epochs counted)")
		check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0
			and phase_of(runner_a) != P_WINDUP and int(runner_a.get("melee_windup_cues")) == cues_a,
			"nested clear: nothing held or visible, A's start refused")
		check(not bool(service.call("is_cancelling")) and not bool(service.get("closed")),
			"nested clear: the inner sweep did not reopen nor leave the guard set")
		check(_tx_rearm(runner_a) and int(service.call("held_count")) == 1,
			"positive control: the service is usable after the nested clear (A admitted)")
	# 3. A NESTED close inside a travel clear (A now holds), then B's start.
	# B (cancelled by the previous clear) is primed READY so its start could
	# genuinely succeed if the closing sweep let it through.
	clock_of(runner_b).call("prime_cooldown", 0.0)
	clock_of(runner_b).call("prime_retry", 0.0)
	if require(_tx_watch(runner_a, runner_b, "nested_close"), "nested close: A's sector is shown"):
		service.call("clear_for_travel")
		_tx_unwatch()
		check(_tx_fired == 1 and bool(service.get("closed")) and int(service.get("closes")) == 1,
			"the nested close ran once and closed the service")
		check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0
			and int(service.call("slot_of", runner_b)) == -1 and phase_of(runner_b) != P_WINDUP,
			"nested close: nothing held or visible, B's start refused")
		check(not bool(service.call("is_cancelling")) and int(service.call("try_begin", runner_b, 99)) == -1,
			"nested close: the guard is closed again and the closed service refuses every slot")
	_tx_arena = null
	_tx_service = null


func _on_cj_zone_visibility() -> void:
	# Runs SYNCHRONOUSLY inside the clear's hide of the FIRST holder's sector
	# (flow still PLAYING, the second holder's later slot not yet released).
	# Fires once: drops the immunity and asks the PUBLIC judge for the second
	# holder's exact live context. The immunity is restored by the caller
	# right after the clear returns (before any physics step).
	if not _cj_armed or not is_instance_valid(_cj_zone) or _cj_zone.visible:
		return
	_cj_armed = false
	_cj_fired += 1
	_cj_saw_closed = bool(_cj_service.call("admission_closed"))
	if not is_instance_valid(_cj_target):
		return
	var context: RefCounted = _cj_target.get("melee_context") as RefCounted
	_cj_context_live = context != null
	_cj_target_held = context != null and bool(_cj_service.call("holds", _cj_target, int(context.get("flight_id"))))
	_cj_arena.run_state.immunity_remaining = 0.0
	_cj_result = bool(_cj_arena.combat.call("judge_melee_hit", _cj_target, context))


func _test_cancel_judgement() -> void:
	# Cancellation judgement: the PUBLIC judge must not bypass the cancellation transaction.
	# resolve() refuses while _cancel_depth > 0, but a hide listener can call
	# CombatController.judge_melee_hit directly; the actor's shared live gate
	# (is_melee_strike_live) must refuse while admission_closed(). Two real
	# Runners on opposite sides of the immune, disarmed player, each frozen
	# (physics off) as it reaches its real ACTIVE window.
	var arena := await new_arena(8686)
	if not require(arena != null, "cancel judgement: an arena"):
		return
	var service := service_of(arena)
	var state: RunState = arena.run_state
	# Inside the Runner's 1.30 m start distance, on opposite sides.
	var one := spawn_melee(arena, RUNNER, Vector3(1.15, 0.0, 0.0))
	var two := spawn_melee(arena, RUNNER, Vector3(-1.15, 0.0, 0.0))
	if not require(one != null and two != null, "cancel judgement: two Runners spawned"):
		return
	var guard := 0
	while guard < steps(3.0) and (one.is_physics_processing() or two.is_physics_processing()):
		guard += 1
		# Observed at the step start (before the actors' own step): an actor
		# that just reached ACTIVE is frozen inside its first hit window.
		for actor: Node3D in [one, two]:
			if is_instance_valid(actor) and actor.is_physics_processing() and phase_of(actor) == P_ACTIVE:
				actor.set_physics_process(false)
		if one.is_physics_processing() or two.is_physics_processing():
			await physics_frame
	if not require(phase_of(one) == P_ACTIVE and phase_of(two) == P_ACTIVE, "cancel judgement: BOTH in their real ACTIVE windows"):
		one.set_physics_process(true)
		two.set_physics_process(true)
		return
	# FIRST = the lower slot (the sweep releases slots in index order).
	var first: Node3D = one
	var second: Node3D = two
	if int(service.call("slot_of", two)) < int(service.call("slot_of", one)):
		first = two
		second = one
	var first_slot := int(service.call("slot_of", first))
	var second_slot := int(service.call("slot_of", second))
	check(first_slot >= 0 and second_slot >= 0 and first_slot < second_slot,
		"cancel judgement: both hold slots, first %d < second %d" % [first_slot, second_slot])
	# Positive control: the same public judge accepts the FIRST holder's live
	# strike once (consuming one carried cure), synchronously (no step runs).
	state.cures = 1
	state.immunity_remaining = 0.0
	var control_hits := state.hits_taken
	_hit_results.clear()
	var control := bool(arena.combat.call("judge_melee_hit", first, first.get("melee_context")))
	state.immunity_remaining = 1.0e6
	check(control and state.hits_taken == control_hits + 1 and state.cures == 0 and not bool(state.infected),
		"positive control: the public judge accepts the FIRST holder once (cure consumed, no infection)")
	# The clear: a listener of the FIRST sector's hide judges the SECOND holder.
	_cj_arena = arena
	_cj_service = service
	_cj_zone = service.call("zone_sprite", first_slot) as Sprite3D
	_cj_target = second
	_cj_fired = 0
	_cj_context_live = false
	_cj_target_held = false
	_cj_saw_closed = false
	_cj_result = true
	if require(_cj_zone != null and _cj_zone.visible, "cancel judgement: the FIRST holder's sector is shown"):
		# A carried cure again: a wrongly accepted nested hit would consume it.
		state.cures = 1
		var hits := state.hits_taken
		var used := state.cures_used
		var second_accepted := int(second.get("melee_hits_accepted"))
		check(int(arena.get("flow_state")) == FLOW_PLAYING and bool(service.call("is_live")),
			"cancel judgement: the flow is PLAYING (live service) when the clear starts")
		_hit_results.clear()
		_cj_armed = true
		_cj_zone.visibility_changed.connect(_on_cj_zone_visibility)
		service.call("clear_for_travel")
		_cj_zone.visibility_changed.disconnect(_on_cj_zone_visibility)
		_cj_armed = false
		state.immunity_remaining = 1.0e6
		check(_cj_fired == 1 and _cj_saw_closed and _cj_context_live and _cj_target_held,
			"the listener ran once INSIDE the clear, with the second holder's live context and its slot still held")
		check(not _cj_result, "the PUBLIC judge called inside the clear refuses the second holder")
		check(state.hits_taken == hits and state.cures == 1 and state.cures_used == used and not bool(state.infected)
			and _hit_results.is_empty() and int(second.get("melee_hits_accepted")) == second_accepted,
			"no hit, cure, infection, feedback or ledger mutation inside the clear (hits +%d)" % [state.hits_taken - hits])
		check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0
			and not bool(service.call("admission_closed")) and not bool(service.get("closed")),
			"after the clear: nothing held or visible, the guard closed again, the service open")
	_cj_armed = false
	for actor: Node3D in [one, two]:
		if is_instance_valid(actor):
			actor.set_physics_process(true)
	_cj_arena = null
	_cj_service = null
	_cj_zone = null
	_cj_target = null
	reset_area(arena)
	await physics(2)


# ----------------------------------------------------------------- budget --

func _on_zone_visibility() -> void:
	# A synchronous cancel from inside a warning part's visibility callback.
	_reentry_calls += 1
	if is_instance_valid(_reentry_target):
		_reentry_target.call("cancel_melee_attack")


func _test_budget() -> void:
	var arena := await new_arena(9292)
	if not require(arena != null, "an arena"):
		return
	var service := service_of(arena)
	# SATURATION: ten attackers on a 1.28 m ring, i.e. INSIDE both start
	# distances (Runner 1.30 m, Walker 1.40 m) from the first step (spawn
	# stagger cleared by spawn_melee). The ray cap admits 4 per step, the
	# budget 6 in total; the rest are refused by the REAL actor path
	# (has_free_slot / ray cap -> melee_refusals) and retry.
	var attackers: Array[Node3D] = []
	for index in range(10):
		var angle := TAU * float(index) / 10.0
		var enemy := spawn_melee(arena, RUNNER if index % 2 == 0 else WALKER, Vector3(cos(angle), 0.0, sin(angle)) * 1.28)
		if enemy != null:
			attackers.append(enemy)
	check(attackers.size() == 10, "ten attackers around the player")
	var peak := 0
	var nodes_before := service.get_child_count()
	var budget_before := int(service.get("budget_refusals"))
	# Per attacker: starts at its FIRST observed refusal in the first 3 s
	# (-1 = never refused there); refusals last seen.
	var refused_at: Array[int] = []
	var refusals_seen: Array[int] = []
	for enemy in attackers:
		refused_at.append(-1)
		refusals_seen.append(int(enemy.get("melee_refusals")))
	var invisible_steps := 0
	for index in range(steps(6.0)):
		await physics_frame
		peak = maxi(peak, int(service.call("held_count")))
		for slot_index in range(attackers.size()):
			var attacker := attackers[slot_index]
			if not is_instance_valid(attacker):
				continue
			var refusals := int(attacker.get("melee_refusals"))
			if refusals > refusals_seen[slot_index] and refused_at[slot_index] < 0 and index < steps(3.0):
				refused_at[slot_index] = int(attacker.get("melee_starts"))
			refusals_seen[slot_index] = refusals
			# NO INVISIBLE ATTACK: every held slot shows its ground sector.
			var held_slot := int(service.call("slot_of", attacker))
			if held_slot >= 0 and not bool((service.call("slot_parts_visible", held_slot) as Array)[0]):
				invisible_steps += 1
	var distinct := 0
	var refused := 0
	var served := 0
	for slot_index in range(attackers.size()):
		var attacker := attackers[slot_index]
		if is_instance_valid(attacker) and int(attacker.get("melee_starts")) > 0:
			distinct += 1
		if refused_at[slot_index] >= 0:
			refused += 1
			if is_instance_valid(attacker) and int(attacker.get("melee_starts")) > refused_at[slot_index]:
				served += 1
	check(peak == 6 and int((service.call("snapshot") as Dictionary).get("max_held", 0)) == 6,
		"the six slots genuinely fill, never more (peak %d)" % peak)
	check(int(service.get("budget_refusals")) > budget_before and refused >= 4,
		"full budget: real actor starts were refused (%d budget refusals, %d actors refused)" % [
			int(service.get("budget_refusals")) - budget_before, refused])
	check(served == refused, "every refused actor retried and later got its turn (%d of %d)" % [served, refused])
	check(distinct == 10, "no starved actor: %d of 10 attacked within 6 s" % distinct)
	check(invisible_steps == 0, "no invisible attack: every held slot showed its warning (%d bad steps)" % invisible_steps)
	check(service.get_child_count() == nodes_before and int(service.call("pool_size")) == 12
		and int(service.call("visible_parts")) <= 12, "the 12-part warning pool is constant (no node per attack)")
	reset_area(arena)
	await physics(2)
	# A missing warning part: the attack is cancelled, never an unseen strike.
	var direction := clear_direction(arena, 3.0)
	var walker := spawn_melee(arena, WALKER, direction * 1.3)
	if require(walker != null and await wait_phase(walker, P_WINDUP, 3.0), "missing part: windup"):
		var slot := int(service.call("slot_of", walker))
		var zone: Sprite3D = service.call("zone_sprite", slot)
		zone.free()
		arena.run_state.cures = 1
		arena.run_state.immunity_remaining = 0.0
		_hit_results.clear()
		await physics(2)
		check(phase_of(walker) == P_COOLDOWN and int(walker.get("melee_cancels")) == 1,
			"a warning that can not be shown cancels the attack")
		await physics(steps(0.5))
		arena.run_state.immunity_remaining = 1.0e6
		check(_hit_results.is_empty() and int(service.get("warnings_failed")) > 0, "no hit without a warning")
	# A synchronous cancel inside a part's visibility callback.
	arena = await new_arena(9393)
	if not require(arena != null, "a fresh arena"):
		return
	service = service_of(arena)
	direction = clear_direction(arena, 3.0)
	var target := spawn_melee(arena, WALKER, direction * 1.3)
	if require(target != null, "reentry: walker"):
		_reentry_target = target
		_reentry_calls = 0
		var zone0: Sprite3D = service.call("zone_sprite", 0)
		zone0.visibility_changed.connect(_on_zone_visibility)
		await physics(steps(2.0))
		zone0.visibility_changed.disconnect(_on_zone_visibility)
		check(_reentry_calls > 0, "the callback fired while the warning was shown")
		check(int(service.call("visible_parts")) == 0 and int(service.call("held_count")) == 0,
			"every part hidden and the slot free after the reentrant cancel")
		check(int(target.get("melee_strikes")) == 0, "the cancelled windup never struck")
		_reentry_target = null


# --------------------------------------------------------------- infected --

func _test_infected() -> void:
	var arena := await new_arena(10101)
	if not require(arena != null, "an arena"):
		return
	var state: RunState = arena.run_state
	var direction := clear_direction(arena, 3.0)
	# CHANGED CONTRACT (explicit hostile attack profiles): OLD the
	# infection producer was a Scarab (all four profiles infected). NEW the
	# approved Scarab bite is 15 HP with infects = false (HIT_DAMAGED, see the
	# TUNING table and the profiles section), so the infection-positive producer
	# is a real WALKER (25 HP, infects = true) at the suite's standard walker
	# strike distance (1.3, as in the lifecycle/cures cases). Every infection,
	# episode, ledger and judge assertion below is unchanged.
	var walker := spawn_melee(arena, WALKER, direction * 1.3)
	if not require(walker != null and await wait_phase(walker, P_WINDUP, 3.0), "a walker winds up"):
		return
	state.cures = 0
	state.immunity_remaining = 0.0
	_hit_results.clear()
	await wait_phase(walker, P_RECOVERY, 2.0)
	check(_hit_results.size() == 1 and _hit_results[0] == RunState.HIT_INFECTED, "a real strike starts a real INFECTION")
	check(bool(state.infected) and state.infection_episode == 1, "the infection episode began through the one judge")
	check(int(walker.get("melee_hits_accepted")) == 1, "the strike's ledger has the accepted hit")
	check(int(arena.combat.get("enemy_melee_judged")) >= 1, "it came through judge_melee_hit")


# ------------------------------------------------------------------- load --

func _test_load() -> void:
	var arena := await new_arena(12121)
	if not require(arena != null, "an arena"):
		return
	var service := service_of(arena)
	var spawned := 0
	for index in range(240):
		var band := floorf(float(index) / 24.0)
		var ring := 2.0 + band * 1.1
		var angle := TAU * float(index % 24) / 24.0 + band * 0.13
		var enemy := spawn_melee(arena, RUNNER if index % 2 == 0 else SCARAB, Vector3(cos(angle), 0.0, sin(angle)) * ring)
		if enemy != null:
			spawned += 1
	check(spawned == 240, "240 real melee actors spawned (%d)" % spawned)
	var nodes_before := service.get_child_count()
	var peak := 0
	var peak_rays := 0
	var finite := true
	var immune_before := int(arena.combat.get("immune_contacts"))
	var unshown_slots := 0
	var started := Time.get_ticks_usec()
	for index in range(steps(6.0)):
		await physics_frame
		peak = maxi(peak, int(service.call("held_count")))
		var snapshot: Dictionary = service.call("snapshot")
		peak_rays = maxi(peak_rays, int(snapshot.get("max_rays_in_pass", 0)))
		# NO INVISIBLE ATTACK under load: each held slot (at most 6, read by
		# index from the service) shows its ground sector.
		for slot_index in range(6):
			var parts: Array = service.call("slot_parts_visible", slot_index)
			if bool(service.call("is_slot_held", slot_index)) and not bool(parts[0]):
				unshown_slots += 1
	var elapsed := float(Time.get_ticks_usec() - started) / 1000.0
	for enemy: Node in arena.enemies.get_children():
		finite = finite and (enemy as Node3D).global_position.is_finite()
	var snap: Dictionary = service.call("snapshot")
	print("info: melee load 240 actors 6 s wall=%.1f ms granted=%d refused=%d start_rays=%d refused_rays=%d candidates=%d" % [
		elapsed, int(snap.get("slots_granted", 0)), int(snap.get("slots_refused", 0)), int(snap.get("start_rays", 0)),
		int(snap.get("start_rays_refused", 0)), int(snap.get("candidates", 0))])
	check(peak <= 6, "240 actors: never more than 6 bound attacks (peak %d)" % peak)
	check(peak_rays <= 6, "240 actors: at most 6 resolution rays per pass (%d)" % peak_rays)
	check(int(snap.get("start_rays", 0)) <= 4 * steps(6.0) + 4, "start rays bounded by 4 per step")
	check(service.get_child_count() == nodes_before and int(service.call("visible_parts")) <= 12, "the warning pool never grew")
	check(finite, "every position stays finite")
	check(int(snap.get("slots_granted", 0)) > 6, "slots were reused many times")
	check(int(arena.run_state.hits_taken) == 0 and int(arena.combat.get("immune_contacts")) > immune_before,
		"under load real strikes reached the one judge and the immune player took no hit")
	check(unshown_slots == 0, "under load every held slot showed its warning (%d bad slot steps)" % unshown_slots)
	# Explicit 300-actor STRESS (director cap raised for this case only).
	var director: Node = arena.director
	var shipped := int(director.get("max_enemies"))
	check(shipped == 240, "the shipped live cap is 240")
	director.set("max_enemies", 300)
	var extra := 0
	for index in range(60):
		var angle := TAU * float(index) / 60.0
		var enemy := spawn_melee(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * 14.0)
		if enemy != null:
			extra += 1
	check(extra == 60, "stress: 300 live actors (explicit stress value)")
	var stress_peak := 0
	for index in range(steps(2.0)):
		await physics_frame
		stress_peak = maxi(stress_peak, int(service.call("held_count")))
	check(stress_peak <= 6, "stress: still at most 6 bound attacks (%d)" % stress_peak)
	director.set("max_enemies", shipped)
	check(int(director.get("max_enemies")) == 240, "the shipped 240 cap is restored after the stress case")
