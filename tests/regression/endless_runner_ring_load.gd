extends SceneTree

# ---------------------------------------------------------------------------
# ENDLESS RUNNER RING LOAD (headless stress fixture; REAL Endless arenas with
# real process AND physics frames: enemy AI, terrain steering, contacts,
# shards; all four persistence leases, real files compared by SHA-256).
# Worker-written, NOT RUN by the worker: the coordinator executes it.
#
#   at_cap        216 ordinary actors chasing the player (spawned through the
#                 director's own path) + a 24-Runner ring created AT the cap:
#                 live never exceeds 240 in any frame, at most 4 admissions
#                 and a bounded number of ring queries per frame, the
#                 director hold lasts only the batch, nothing evicted
#   cap_deferred  240 live: the due ring never warns, never evicts, makes one
#                 roll and bounded retries (zero placement queries while
#                 capacity is missing), then lapses
#   forty         a 40-Runner ring (run time >= 10:00) beside 200 actors, then
#                 real kills of every ring Runner (8 per frame) ending it once
# Timing lines start with "info:" and are INFORMATIONAL ONLY: headless
# wall-clock time per frame (process + physics + test overhead) is NOT a
# rendered frame rate and is never asserted.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/endless_runner_ring_load.gd
# Prints "ENDLESS RUNNER RING LOAD checks=N failures=M sections=K/3".
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const RULES_PATH := "res://data/encounters/runner_ring.tres"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const OWNER := &"runner_ring"
const SECTIONS: Array[String] = ["at_cap", "cap_deferred", "forty"]
# LOAD ORDER: RunnerRingEncounter is NEVER named statically here. It uses the
# GameAudio autoload in its body, and a SceneTree --script fixture compiles
# every class it names BEFORE the autoloads are registered (the compile fails
# and the arena's ring node is left without its script). Literal values are
# used instead and verified against the script loaded at RUNTIME after the
# arena composed (composed()).
const RING_SCRIPT := "res://scripts/challenges/runner_ring_encounter.gd"
const PHASE_IDLE := 0
const PHASE_PLANNING := 1
const PHASE_WARNING := 2
const PHASE_SPAWNING := 3
const PHASE_ACTIVE := 4

var checks := 0
var failures := 0
var completed_sections: Array[String] = []
var session: Node


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func require(ok: bool, label: String) -> bool:
	check(ok, "REQUIRED: " + label)
	return ok


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_mode: int = session.selected_mode
	var saved_character: int = session.selected_character
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	await _test_at_cap()
	await _test_cap_deferred()
	await _test_forty()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = saved_mode
	session.selected_character = saved_character
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	var incomplete: Array[String] = []
	for section in SECTIONS:
		if not completed_sections.has(section):
			incomplete.append(section)
	check(incomplete.is_empty(), "every section ran to its end (incomplete: %s)" % str(incomplete))
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("ENDLESS RUNNER RING LOAD checks=%d failures=%d sections=%d/%d" % [checks, failures, completed_sections.size(),
		SECTIONS.size()])
	quit(0 if failures == 0 else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


# ----------------------------------------------------------------- helpers --

func ring_constants_ok() -> bool:
	# Runtime-only access to RunnerRingEncounter (see LOAD ORDER above).
	var script := load(RING_SCRIPT) as GDScript
	if script == null or not script.can_instantiate():
		return false
	var phase_map: Dictionary = script.Phase
	return int(phase_map.get("IDLE", -1)) == PHASE_IDLE and int(phase_map.get("PLANNING", -1)) == PHASE_PLANNING \
		and int(phase_map.get("WARNING", -1)) == PHASE_WARNING and int(phase_map.get("SPAWNING", -1)) == PHASE_SPAWNING \
		and int(phase_map.get("ACTIVE", -1)) == PHASE_ACTIVE and phase_map.size() == 5


func is_ring(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var attached: Variant = node.get_script()
	return attached is GDScript and (attached as GDScript).resource_path == RING_SCRIPT \
		and (attached as GDScript).can_instantiate()


func bound(arena: Node, node: Node) -> bool:
	# Membership without Array.has(): the typed encounters array rejects a
	# script-less node with an engine error instead of answering false.
	var list: Variant = arena.get("encounters")
	if not (list is Array):
		return false
	for encounter: Variant in (list as Array):
		if is_same(encounter, node):
			return true
	return false


func composed(arena: Node) -> bool:
	# Guards EVERY section before any ring/director member is touched; a
	# failed composition bails without completing the section (fail-visible).
	if arena == null or not is_instance_valid(arena) or arena.get("director") == null or arena.get("player") == null \
			or arena.get("bosses") == null or arena.get("run_state") == null:
		return require(false, "the arena scene was instantiated and composed")
	if not require(ring_constants_ok(),
			"RunnerRingEncounter compiled after the autoloads; the fixture's literal phase values match it"):
		return false
	var ring: Node = arena.get_node_or_null("Encounters/RunnerRing")
	return require(is_ring(ring) and bound(arena, ring) and ring.get("schedule") != null, "the ring is bound")


func new_arena(area_seed: int) -> Node:
	paused = false
	session.selected_mode = 0
	session.selected_character = 0
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", area_seed)
	arena.set("spawn_seed", area_seed + 1)
	arena.set("loot_seed", 5)
	arena.set("boss_seed", 7)
	var copy := (load(RULES_PATH) as RunnerRingRules).duplicate() as RunnerRingRules
	copy.chance = 1.0
	var node := arena.get_node_or_null("Encounters/RunnerRing")
	if node != null:
		node.set("definition", copy)
	change_scene_to_node(arena)
	await frames(4)
	if arena.get("director") == null or arena.get("player") == null or arena.get("bosses") == null \
			or arena.get("run_state") == null:
		return arena
	arena.director.spawning_enabled = false
	arena.bosses.schedule.next_event_time = 100000.0
	arena.run_state.immunity_remaining = 99999.0
	arena.player.set_physics_process(false)
	root.gui_release_focus()
	return arena


func populate(arena: Node, target: int) -> void:
	# Ordinary actors through the director's own instancing path, 12-30 m
	# around the player (they chase it for real once frames run).
	var defs := [load(WALKER), load(RUNNER)]
	var feet: Vector3 = arena.player.global_position
	var index := 0
	while arena.director.live_enemy_count() < target and index < 2000:
		var angle := float(index) * 0.61
		var radius := 16.0 + float(index % 15)
		var enemy: Node3D = arena.director.spawn_definition(defs[index % 2], {}, Vector3(feet.x + cos(angle) * radius,
			feet.y, feet.z + sin(angle) * radius))
		index += 1
		if enemy == null:
			break


func make_due(ring: Node) -> void:
	if ring.schedule.state == RunnerRingSchedule.State.WAITING:
		ring.schedule.next_roll_at = ring.schedule.clock


func report(label: String, samples: Array[int]) -> void:
	if samples.is_empty():
		print("info: %s no frames" % label)
		return
	var sorted := samples.duplicate()
	sorted.sort()
	var total := 0
	for value: int in sorted:
		total += value
	var p95: int = sorted[mini(sorted.size() - 1, int(floor(float(sorted.size()) * 0.95)))]
	print("info: %s frames=%d avg=%.2fms p95=%.2fms max=%.2fms (headless wall clock, not FPS)" % [label, sorted.size(),
		float(total) / float(sorted.size()) / 1000.0, float(p95) / 1000.0, float(sorted[sorted.size() - 1]) / 1000.0])


# ------------------------------------------------------------------ at cap --

func _test_at_cap() -> void:
	var arena: Node = await new_arena(301)
	if not composed(arena):
		return
	var ring: Node = arena.get_node_or_null("Encounters/RunnerRing")
	arena.elapsed_time = 240.0
	populate(arena, 216)
	check(int(arena.director.live_enemy_count()) == 216, "216 ordinary actors")
	await frames(30)
	# Ordinary spawning ON: it competes for the 24 free slots until the ring
	# reserves them (the ring is due at once).
	arena.director.spawning_enabled = true
	make_due(ring)
	var samples: Array[int] = []
	var ring_samples: Array[int] = []
	var max_live := 0
	var held_frames := 0
	var frames_run := 0
	var accepted := false
	for index in range(900):
		var start := Time.get_ticks_usec()
		await process_frame
		var spent := Time.get_ticks_usec() - start
		samples.append(spent)
		frames_run += 1
		if int(ring.phase) == PHASE_SPAWNING or int(ring.phase) == PHASE_WARNING:
			ring_samples.append(spent)
		if int(ring.phase) == PHASE_WARNING:
			accepted = true
		max_live = maxi(max_live, int(arena.director.live_enemy_count()))
		if bool(arena.director.is_arrival_held()):
			held_frames += 1
		if accepted and int(ring.phase) == PHASE_ACTIVE:
			break
	print("info: at_cap frames=%d ring_spawned=%d dropped=%d live=%d max_live=%d held_frames=%d max_spawns=%d max_queries=%d plan_queries=%d plan_frames=%d" % [
		frames_run, ring.spawned_total, ring.slots_dropped, arena.director.live_enemy_count(), max_live, held_frames,
		ring.max_spawns_per_frame, ring.max_queries_per_frame, ring.layout.queries, ring.layout.frames])
	report("at_cap all", samples)
	report("at_cap warning+batch", ring_samples)
	check(accepted, "the ring was accepted while 216 actors chased the player")
	check(max_live <= 240, "the hard cap held every frame (max %d)" % max_live)
	check(int(ring.max_spawns_per_frame) <= 4, "at most 4 ring admissions per frame")
	var rules: RunnerRingRules = ring.rules
	check(int(ring.max_queries_per_frame) <= rules.plan_queries_per_frame + rules.spawns_per_frame * 2 * (1 + RunnerRingLayout.REPLAN_CANDIDATES * 2),
		"bounded ring queries per frame (%d)" % ring.max_queries_per_frame)
	check(held_frames <= 10, "ordinary arrivals were held only for the short batch (%d frames)" % held_frames)
	check(int(ring.phase) == PHASE_ACTIVE and ring.spawned_total + ring.slots_dropped == 24,
		"every reserved slot was admitted or safely dropped")
	check(not bool(arena.director.is_arrival_held()) and int(arena.director.reserved_slot_total()) == 0,
		"hold and reservation released")
	# Keep running with the ring alive (AI, steering, contacts).
	var live_samples: Array[int] = []
	for index in range(240):
		var start := Time.get_ticks_usec()
		await process_frame
		live_samples.append(Time.get_ticks_usec() - start)
		max_live = maxi(max_live, int(arena.director.live_enemy_count()))
	report("at_cap ring alive", live_samples)
	check(max_live <= 240, "still never above 240")
	print("info: terrain steering %s" % str(arena.director.terrain_budget.snapshot() if arena.director.terrain_budget.has_method("snapshot") else {}))
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)
	completed_sections.append("at_cap")


# ------------------------------------------------------------ cap deferred --

func _test_cap_deferred() -> void:
	var arena: Node = await new_arena(307)
	if not composed(arena):
		return
	var ring: Node = arena.get_node_or_null("Encounters/RunnerRing")
	arena.elapsed_time = 240.0
	populate(arena, 240)
	check(int(arena.director.live_enemy_count()) == 240, "240 live actors")
	var refs: Array = []
	for enemy in arena.enemies.get_children():
		refs.append(weakref(enemy))
	arena.director.spawning_enabled = true
	make_due(ring)
	var queries_before: int = ring.probe.queries
	var samples: Array[int] = []
	var warned := false
	for index in range(16 * 60):
		var start := Time.get_ticks_usec()
		await process_frame
		samples.append(Time.get_ticks_usec() - start)
		if int(ring.phase) == PHASE_WARNING:
			warned = true
	report("cap_deferred", samples)
	print("info: cap_deferred rolls=%d capacity_failures=%d lapses=%d queries=%d" % [ring.schedule.rolls,
		ring.capacity_failures, ring.schedule.lapses, ring.probe.queries - queries_before])
	check(not warned and ring.live.is_empty() and ring.schedule.rolls == 1, "a full cap never warns; one roll")
	check(ring.probe.queries == queries_before, "no placement query while capacity is missing")
	check(ring.schedule.lapses >= 1 or ring.schedule.is_pending(), "bounded retries (lapsed or still pending)")
	var evicted := 0
	for ref: WeakRef in refs:
		var enemy: Node = ref.get_ref()
		if enemy == null:
			evicted += 1
	print("info: cap_deferred actors gone during the window (ordinary deaths/cleanup, never the ring)=%d" % evicted)
	check(int(arena.director.reserved_slot_total()) == 0 and not bool(arena.director.is_arrival_held()),
		"nothing reserved or held")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)
	completed_sections.append("cap_deferred")


# ------------------------------------------------------------------- forty --

func _test_forty() -> void:
	var arena: Node = await new_arena(311)
	if not composed(arena):
		return
	var ring: Node = arena.get_node_or_null("Encounters/RunnerRing")
	arena.elapsed_time = 610.0
	populate(arena, 200)
	await frames(10)
	arena.director.spawning_enabled = true
	make_due(ring)
	var samples: Array[int] = []
	var max_live := 0
	for index in range(900):
		var start := Time.get_ticks_usec()
		await process_frame
		samples.append(Time.get_ticks_usec() - start)
		max_live = maxi(max_live, int(arena.director.live_enemy_count()))
		if int(ring.phase) == PHASE_ACTIVE:
			break
	report("forty creation", samples)
	check(int(ring.planned_count) == 40 and int(ring.schedule.frozen_count) == 40, "10:10 run time: a 40-Runner ring")
	check(ring.spawned_total + ring.slots_dropped == 40 and max_live <= 240, "40 slots resolved; cap held (max %d)" % max_live)
	check(int(ring.max_spawns_per_frame) <= 4, "4 admissions per frame at most")
	var kills_before: int = arena.kill_count
	var spawned: int = ring.spawned_total
	var kill_samples: Array[int] = []
	for index in range(120):
		var actors: Array = ring.live_actors()
		if actors.is_empty() and ring.live.is_empty():
			break
		for slot in range(mini(8, actors.size())):
			var enemy: Node3D = actors[slot]
			enemy.call("take_hit", float(enemy.get("health")) + 1.0)
		var start := Time.get_ticks_usec()
		await process_frame
		kill_samples.append(Time.get_ticks_usec() - start)
	report("forty kills", kill_samples)
	await frames(2)
	check(ring.kills_seen + ring.removals_seen >= spawned and arena.kill_count - kills_before >= ring.kills_seen,
		"every ring Runner died (or was cleaned up) through the ordinary paths")
	check(int(ring.phase) == PHASE_IDLE and ring.schedule.ends == 1, "the event ended exactly once")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)
	completed_sections.append("forty")
