extends SceneTree

# ---------------------------------------------------------------------------
# ABANDONED CARAVAN regression (headless; pure models first, then REAL
# composed arenas under all four persistence leases; the real input, locale,
# audio and progress files are compared by SHA-256 before and after).
#
#
# Covers the expanded identity encounter (internal id forgotten_shelter):
#   definition     shipped tuning (6/8 Walkers at 0/10 s, 20 s, 3 marks, 10
#                  Runners, 1 level + 1 Cure), explicit bounds, invalid
#                  authoring refused (no enemies, boss / missing enemy id,
#                  empty chest), the start-vs-completion model
#   route_model    IdentityRouteModel: credit only inside, never resets,
#                  0.25 s per-call cap, waves once at their thresholds,
#                  ordered marks, requeue (removal) vs genuine kill, success
#   chest_ledger   RewardChestModel OWED BLESSING: paid once by the first
#                  payout, malformed refused, merge policy at the area bound
#   immunity       Kept Lantern +1 s through RunState's central composition
#                  (base 2, Scar Armour 3 -> 4), only accepted hits, rejected
#                  hits refresh nothing, heal/arrival unchanged, infection
#                  and penalties still apply, 45 s expiry, frozen when not
#                  advanced, ward <-> lantern replacement both directions
#   damage         Hunter's Scent for all three characters: x1.2 weapon hit
#                  damage, EVERY numeric weapon stat equal to a Desert-Hunter
#                  -kind twin (pellet/split shares, derived payloads), no
#                  hazard field, replacement both ways, 45 s active expiry,
#                  pause freeze, Resonance independent
#   human_route    the REAL Arena -> reveal -> E -> card -> Leave -> E ->
#                  Accept -> lantern + circle -> telegraphed real Walkers ->
#                  credit inside only (outside/pause/boss/travel freeze) ->
#                  deletion requeued, cap-full waits without eviction ->
#                  genuine take_hit kills -> completion, milestone and
#                  achievement at once -> chest beside the wagon (safe) ->
#                  label names the blessing and the replaced Oasis blessing
#                  -> real E opens it -> unqualified caravan level + Cure +
#                  Kept Lantern -> real upgrade choice without Insight;
#                  exactly once afterwards
#   mutated_route  real trail: only the CURRENT mark by real E, order kept,
#                  marks persist across travel, the third mark alone never
#                  finishes, the ambush of real Runners killed genuinely ->
#                  chest at the last mark -> Hunter's Scent; Two Ways Home
#   insight_queue  the caravan chest's declared source behind a qualifying
#                  boss head and ahead of ordinary XP through the REAL
#                  LevelUpController: never Insight, shared rerolls
#   placement      real cactus colliders: a blocked ring defers the reveal
#                  (no reroll), clearing it reveals; wreck, whole circle and
#                  every mark keep clear of every cactus; chest points kept
#                  clear; spawn telegraphs never inside the wreck
#   lifecycle      pending mutation defers, identity change after start
#                  keeps the route, stale/duplicate callbacks, RESULT cancels
#                  pending spawns/telegraphs and a late kill counts nothing,
#                  Restart starts clean, an invalid definition stays ABSENT
#   toast          the reveal notice draws a LIVE glyph (PromptFlow) in the
#                  HUD toast: E -> PlayStation Cross -> Xbox A -> remapped F,
#                  EN/DE/PL, no bracketed text, the same tween and elapsed
#                  time (no timer reset), plain toasts unchanged, the world
#                  prompt checked separately
# FAIL VISIBLY: every section ends with done(); the summary fails unless all
# sections completed, so a script error or a missing arena piece can never
# end in a misleading failures=0.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/abandoned_caravan.gd
# Prints "ABANDONED CARAVAN checks=N failures=M sections=K/11"; exits 1 on
# failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CACTUS_SCENE := "res://scenes/environment/cactus.tscn"
const DEFINITION := "res://data/encounters/forgotten_shelter.tres"
const KEPT_LANTERN := "res://data/blessings/kept_lantern.tres"
const HUNTERS_SCENT := "res://data/blessings/hunters_scent.tres"
const DESERT_HUNTER := "res://data/blessings/desert_hunter.tres"
const OASIS_WARD := "res://data/blessings/oasis_ward.tres"
const ENCOUNTER_SCRIPT := "res://scripts/challenges/identity_encounter.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_ENCOUNTER := 9
# REWARD PRESENTATION (intentional flow change): the caravan chest's actual
# outcome (level, Cure, blessing replaced/gained) is shown in the REVEAL modal
# (state 11) first; the fixture presses its real Continue, after which the
# queued choice opens exactly as before. Payout assertions are unchanged.
const FLOW_REVEAL := 11
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const TRIAL_COMPLETE := 4
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const PAD := 4
const STEP := 1.0 / 60.0
const INSIGHT_CARD := &"dune_sight"
const CHEST_SOURCE := &"caravan_chest"
const SECTIONS: Array[String] = ["definition", "route_model", "chest_ledger", "immunity", "damage", "human_route",
	"mutated_route", "insight_queue", "placement", "lifecycle", "toast"]

var checks := 0
var failures := 0
var completed_sections: Array[String] = []
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func require(ok: bool, label: String) -> bool:
	# An ESSENTIAL step: a failure is counted and the caller returns at once
	# (its section then never reaches done() and fails again at the end).
	check(ok, "REQUIRED: " + label)
	return ok


func done(section: String) -> void:
	completed_sections.append(section)


func near(a: float, b: float, epsilon: float = 0.0005) -> bool:
	return absf(a - b) <= epsilon


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func physics(count: int = 2) -> void:
	for index in range(count):
		await physics_frame


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var stamps := _file_stamps()
	var saved_accumulated := Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	_test_definition()
	_test_route_model()
	_test_chest_ledger()
	await _test_immunity()
	await _test_damage()
	# One profile store for both routes: Two Ways Home needs both identities.
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	# CHANGED CONTRACT (shared progression): rerolls are the shared node; the route
	# checks of an untouched three-reroll budget keep an explicit owned fixture.
	check(SharedFixture.own_legacy_rerolls(gp), "fixture: the leased profile owns the shared reroll node")
	await _test_human_route()
	await _test_mutated_route()
	gp.end_debug_lease()
	await _test_insight_queue()
	await _test_placement()
	await _test_lifecycle()
	await _test_toast()
	paused = false
	var incomplete: Array[String] = []
	for section in SECTIONS:
		if not completed_sections.has(section):
			incomplete.append(section)
	check(incomplete.is_empty() and completed_sections.size() == SECTIONS.size(),
		"every section ran to its end (incomplete: %s)" % str(incomplete))
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_bindings()
	gi.set_prompt_family(&"auto")
	gi.reset_settings()
	if bool(gl.get("pseudo_enabled")):
		gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	Input.use_accumulated_input = saved_accumulated
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("ABANDONED CARAVAN checks=%d failures=%d sections=%d/%d" % [checks, failures, completed_sections.size(),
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

func phase_of(phase_name: String) -> int:
	return int((load(ENCOUNTER_SCRIPT) as GDScript).Phase[phase_name])


func new_arena(character_index: int = GUNSLINGER, area_seed: int = 31, configure: Callable = Callable()) -> Node:
	paused = false
	session.selected_mode = 0
	session.selected_character = character_index
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		check(false, "REQUIRED: the arena scene loads")
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", area_seed)
	arena.set("boss_seed", 7)
	arena.set("upgrade_seed", 11)
	arena.set("loot_seed", 5)
	arena.set("oasis_seed", 3)
	if configure.is_valid():
		configure.call(arena)
	change_scene_to_node(arena)
	await frames(4)
	if arena.get("director") == null or arena.get("player") == null or arena.get("run_state") == null:
		check(false, "REQUIRED: the arena composed its director, player and run state")
		return arena
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func composed(arena: Node) -> bool:
	if arena == null or not is_instance_valid(arena):
		return require(false, "the arena scene was instantiated")
	var missing: Array[String] = []
	for property: String in ["run_state", "level_ups", "reward_chests", "upgrade_menu", "hud", "bosses", "oasis",
			"player", "travel", "encounters", "mutation", "enemies", "director", "resonance"]:
		if arena.get(property) == null:
			missing.append(property)
	if missing.is_empty() and caravan(arena) == null:
		missing.append("Encounters/ForgottenShelter")
	return require(missing.is_empty(), "the arena composition is complete (missing: %s)" % str(missing))


func caravan(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/ForgottenShelter")


func step(arena: Node, count: int, delta: float = STEP) -> void:
	# Stepped PLAYING frames with the tree paused: exact and frame-rate free.
	paused = true
	for index in range(count):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(delta)
	paused = false


func reveal(arena: Node) -> bool:
	# The real reveal path (forced due time); bounded frames for the probes.
	var shelter := caravan(arena)
	shelter.phase = phase_of("DORMANT")
	shelter.appear_at = arena.elapsed_time
	paused = true
	for attempt in range(12):
		arena.advance_frame(STEP)
		if int(shelter.phase) == phase_of("REVEALED"):
			break
	paused = false
	await physics(2)
	return int(shelter.phase) == phase_of("REVEALED")


func open_card(arena: Node) -> bool:
	var shelter := caravan(arena)
	arena.player.global_position = shelter.get_approach_point()
	root.gui_release_focus()
	await frames(1)
	await tap_key(KEY_E)
	return int(arena.flow_state) == FLOW_ENCOUNTER


func wait_armed(menu: Node) -> bool:
	for attempt in range(40):
		if bool(menu.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return bool(menu.call("is_armed"))


func press_choice(arena: Node, kind: StringName) -> bool:
	# The REAL card button of the identity card (its versioned callback).
	var menu: Node = caravan(arena).modal.menu
	var slot: int = (menu.offer_kinds as Array).find(kind)
	if slot < 0 or not await wait_armed(menu):
		return false
	(menu.choices[slot] as Button).pressed.emit()
	await frames(2)
	return true


func press_card(arena: Node, id: StringName) -> bool:
	var menu: Node = arena.upgrade_menu
	var slot: int = (menu.offer_ids as Array).find(id)
	if slot < 0 or not await wait_armed(menu):
		return false
	(menu.choices[slot] as Button).pressed.emit()
	await frames(2)
	return true


func first_ordinary(offer: Array) -> StringName:
	for id: Variant in offer:
		if StringName(id) != INSIGHT_CARD:
			return StringName(id)
	return &""


func settle(arena: Node) -> void:
	# Resolves choices a collected Shard may have opened (ordinary cards,
	# Remain Human); bounded.
	for attempt in range(60):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		if int(arena.flow_state) == FLOW_REVEAL:
			RevealFixture.settle(arena)
		var lu: Node = arena.level_ups
		if int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty():
			lu.choose(first_ordinary(lu.current_offer))
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)


func kill(enemy: Node) -> void:
	# A genuine lethal hit through the enemy's own damage path.
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func route_enemies(shelter: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	if shelter.route == null:
		return result
	for id: int in shelter.route.live.keys():
		var enemy: Node3D = (shelter.route.live[id].node as WeakRef).get_ref() as Node3D
		if enemy != null and is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
			result.append(enemy)
	return result


func kill_route(shelter: Node) -> int:
	var count := 0
	for enemy in route_enemies(shelter):
		kill(enemy)
		count += 1
	return count


func admit(arena: Node, shelter: Node, max_frames: int = 240) -> void:
	# Stepped frames until every queued route enemy was admitted (bounded).
	for index in range(max_frames):
		if shelter.route == null or shelter.route.pending.is_empty():
			return
		step(arena, 1)


func outside_wreck(shelter: Node, point: Vector3, margin: float) -> bool:
	# The point lies outside the wreck's obstacle box grown by `margin`.
	var wreck: Node3D = shelter.get_wreck()
	if wreck == null:
		return true
	var local := wreck.global_transform.affine_inverse() * point
	var half := Vector2(shelter.WRECK_HALF_LENGTH + 0.05 + margin, shelter.WRECK_HALF_WIDTH + 0.1 + margin)
	return absf(local.x) > half.x or absf(local.z) > half.y


func chest_by_key(arena: Node, key: String) -> int:
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.key) == key:
			return int(record.id)
	return 0


func place_chests(arena: Node, steps: int = 24) -> void:
	# Real placement on the controller's own (PLAYING) advance.
	for index in range(steps):
		var pending := false
		for record: Dictionary in arena.reward_chests.model.records():
			if int(record.state) == RewardChestModel.State.PENDING and StringName(record.area) == arena.get_area_id():
				pending = true
		if not pending:
			return
		step(arena, 1)


func travel(arena: Node) -> void:
	# The real travel sequence (test travel tool) without the Cistern trial.
	arena.travel.debug_enabled = true
	arena.encounters[0].phase = TRIAL_COMPLETE
	arena.travel.debug_travel_now(true)
	await frames(10)


func mutate(arena: Node) -> void:
	# Own Infected Arm through the validated snapshot adapter (emits
	# identity_changed exactly like an accepted first mutation).
	arena.run_state.mutations.restore_snapshot({"version": 2, "owned": ["infected_arm"]})


func counter(metric: StringName) -> int:
	return gp.get_profile().get_counter(metric)


func identities() -> PackedStringArray:
	return gp.get_profile().get_set(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES)


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)


func stats_dump(stats: Object) -> Dictionary:
	# Every numeric/bool script property of a WeaponStats (derived values too).
	var result := {}
	if stats == null:
		return result
	for property: Dictionary in stats.get_property_list():
		if int(property.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var value: Variant = stats.get(String(property.name))
		if value is float or value is int or value is bool:
			result[String(property.name)] = value
	return result


# -------------------------------------------------------------- definition --

func _test_definition() -> void:
	var definition: IdentityEncounterDefinition = load(DEFINITION)
	if not require(definition != null and definition.is_valid(), "the caravan definition loads and is valid"):
		return
	var rules := definition.sanitized()
	check(rules.id == &"forgotten_shelter" and rules.milestone_id == ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER,
		"stable internal id and milestone kept")
	# The visible name is a stable message key; en.po holds the English text.
	check(rules.display_name == "caravan.abandoned_caravan" and LocText.is_key(rules.display_name)
		and LocText.source(rules.display_name) == "The Abandoned Caravan", "visible name: The Abandoned Caravan")
	check(near(rules.appear_chance, 0.45) and near(rules.appear_min_seconds, 70.0) and near(rules.appear_max_seconds, 200.0)
		and near(rules.place_min_distance, 11.0) and near(rules.place_max_distance, 15.0) and near(rules.keep_clear_radius, 7.0)
		and near(rules.interact_radius, 3.0), "45 % / 70..200 s / 11..15 m / 7 m / 3 m preserved")
	check(near(rules.defend_seconds, 20.0) and rules.defend_wave_counts == PackedInt32Array([6, 8])
		and near(rules.defend_wave_at[0], 0.0) and near(rules.defend_wave_at[1], 10.0) and rules.defend_enemy_id == "walker",
		"Human tuning: 20 s, 6 Walkers at 0 s and 8 at 10 s")
	check(rules.trail_points == 3 and rules.ambush_count == 10 and rules.ambush_enemy_id == "runner",
		"Mutated tuning: 3 marks, 10 Runners")
	check(rules.chest_levels == 1 and rules.chest_cures == 1, "chest: 1 bonus level + 1 Cure")
	# Explicit bounds (sanitized copies never exceed them).
	var wild := IdentityEncounterDefinition.new()
	wild.human_blessing = definition.human_blessing
	wild.mutated_blessing = definition.mutated_blessing
	wild.defend_seconds = 9999.0
	wild.defend_radius = -3.0
	wild.defend_offset = INF
	wild.defend_wave_counts = PackedInt32Array([500, -2, 3, 4, 5, 6])
	wild.defend_wave_at = PackedFloat32Array([-5.0, 999.0])
	wild.trail_points = 40
	wild.ambush_count = 900
	wild.telegraph_seconds = NAN
	var clean := wild.sanitized()
	check(near(clean.defend_seconds, 120.0) and near(clean.defend_radius, 2.0) and near(clean.defend_offset, 2.9)
		and clean.defend_wave_counts.size() == IdentityEncounterDefinition.MAX_WAVES
		and clean.defend_wave_counts[0] == IdentityEncounterDefinition.MAX_WAVE_ENEMIES and clean.defend_wave_counts[1] == 0
		and near(clean.defend_wave_at[0], 0.0) and near(clean.defend_wave_at[1], 120.0) and near(clean.defend_wave_at[2], 0.0)
		and clean.trail_points == IdentityEncounterDefinition.MAX_TRAIL_POINTS
		and clean.ambush_count == IdentityEncounterDefinition.MAX_WAVE_ENEMIES and near(clean.telegraph_seconds, 0.9),
		"every route value is clamped to its explicit bound (fallbacks for non-finite input)")
	# Invalid authoring fails closed (never appears, never pays).
	var no_enemies := definition.duplicate() as IdentityEncounterDefinition
	no_enemies.defend_wave_counts = PackedInt32Array([0, 0])
	check(not no_enemies.is_valid() and not no_enemies.route_problem().is_empty(), "a defend route without enemies is invalid")
	var boss_enemy := definition.duplicate() as IdentityEncounterDefinition
	boss_enemy.ambush_enemy_id = "dune_abomination"
	check(not boss_enemy.is_valid() and boss_enemy.route_problem().contains("boss"), "a boss cannot join a route")
	var missing := definition.duplicate() as IdentityEncounterDefinition
	missing.defend_enemy_id = "no_such_enemy"
	check(not missing.is_valid() and missing.route_problem().contains("Missing"), "a missing enemy id is invalid")
	var bad_path := definition.duplicate() as IdentityEncounterDefinition
	bad_path.defend_enemy_id = "../walker"
	check(not bad_path.is_valid(), "a path-like enemy id is invalid")
	var empty_chest := definition.duplicate() as IdentityEncounterDefinition
	empty_chest.chest_levels = 0
	empty_chest.chest_cures = 0
	check(not empty_chest.is_valid(), "an empty completion chest is invalid")
	# The model: Accept STARTS (identity frozen), complete() once, after a start.
	var model := IdentityEncounterModel.new()
	var state := RunState.new()
	check(not model.complete(), "no completion without a started route")
	check(model.create_offer(rules, state, &"surface", Vector3.ZERO, Vector3(1.0, 0.0, 0.0)), "an offer in reach")
	var token := model.token
	var start := model.claim(token, IdentityEncounterModel.ACCEPT, rules, state, &"surface", Vector3(1.0, 0.0, 0.0))
	check(bool(start.ok) and model.started and not model.completed and model.route_identity == &"human",
		"Accept starts the route with the identity frozen; nothing completed")
	check(not bool(model.claim(token, IdentityEncounterModel.ACCEPT, rules, state, &"surface", Vector3.ZERO).ok)
		and not model.create_offer(rules, state, &"surface", Vector3.ZERO, Vector3.ZERO), "a started route offers and starts nothing again")
	state.mutations.restore_snapshot({"version": 2, "owned": ["infected_arm"]})
	check(model.complete() and model.completed_identity == &"human", "completion keeps the identity frozen at the start")
	check(not model.complete() and model.completions == 1, "the completion is reserved exactly once")
	done("definition")


# -------------------------------------------------------------- route model --

func _test_route_model() -> void:
	var defend := IdentityRouteModel.defend(20.0, PackedInt32Array([6, 8]), PackedFloat32Array([0.0, 10.0]), "walker")
	check(defend.due_waves() == [0], "wave 1 is due at the start")
	check(defend.start_wave(0, 0.9) == 6 and defend.pending.size() == 6 and defend.start_wave(0, 0.9) == 0,
		"wave 1 queues 6 once")
	check(near(defend.credit(1.0, true), IdentityRouteModel.MAX_CREDIT_STEP), "one long frame credits at most 0.25 s")
	check(near(defend.credit(0.1, false), 0.0) and near(defend.credited, 0.25), "outside credits nothing and resets nothing")
	check(near(defend.credit(NAN, true), 0.0) and near(defend.credit(-1.0, true), 0.0) and defend.ignored_deltas == 2,
		"invalid deltas are refused")
	for index in range(39):
		defend.credit(0.25, true)
	check(near(defend.credited, 10.0) and defend.due_waves() == [1], "wave 2 is due at 10 credited seconds")
	defend.start_wave(1, 0.9)
	for index in range(100):
		defend.credit(0.25, true)
	check(near(defend.credited, 20.0) and near(defend.remaining_seconds(), 0.0), "credit stops at the total")
	check(not defend.is_success(), "20 s alone are no success while enemies are queued")
	# Admission: 14 entries become live, one is removed and requeued, then all die.
	var nodes: Array[Object] = []
	for index in range(14):
		var entry: Dictionary = defend.pending.pop_front()
		var holder := RefCounted.new()
		nodes.append(holder)
		defend.note_spawned(entry, 1000 + index, holder)
	check(defend.live.size() == 14 and defend.admitted == 14 and defend.pending.is_empty(), "14 admitted")
	check(defend.requeue(1003, 0.9) and defend.pending.size() == 1 and defend.live.size() == 13 and defend.replacements == 1
		and defend.killed == 0, "a removal returns its slot to the queue (never a kill)")
	check(not defend.requeue(1003, 0.9) and not defend.note_defeated(1003), "a removed id cannot count twice")
	for index in range(14):
		defend.note_defeated(1000 + index)
	check(defend.killed == 13 and not defend.is_success(), "13 kills + 1 requeued: still not settled")
	var again: Dictionary = defend.pending.pop_front()
	defend.note_spawned(again, 2000, RefCounted.new())
	check(defend.note_defeated(2000) and defend.is_settled() and defend.is_success() and defend.killed == 14,
		"every enemy of both waves genuinely killed + 20 s = success")
	check(defend.killed + defend.live.size() + defend.pending.size() == defend.started_enemies(),
		"ledger conservation: killed + live + pending == started enemies")
	# Trail.
	var marks: Array[Vector3] = [Vector3(5, 0, 0), Vector3(10, 0, 0), Vector3(15, 0, 0)]
	var trail := IdentityRouteModel.trail(marks, 10, "runner")
	check(trail.current_waypoint() == 0 and not trail.investigate(1) and trail.investigated == 0
		and trail.rejected_investigations == 1, "only the current mark can be investigated")
	check(trail.investigate(0) and trail.investigate(1) and trail.due_waves().is_empty(), "marks in order; no ambush before the last")
	check(not trail.replace_waypoint(0, Vector3(1, 0, 1)) and trail.replace_waypoint(2, Vector3(16, 0, 1)),
		"investigated marks never move; the current/future one may")
	check(trail.investigate(2) and trail.current_waypoint() == -1 and trail.due_waves() == [0], "the last mark makes the ambush due")
	check(not trail.is_success(), "the third mark alone never finishes the route")
	trail.start_wave(0, 0.9)
	check(trail.pending.size() == 10 and trail.due_waves().is_empty(), "one ambush of 10, once")
	for index in range(10):
		var entry: Dictionary = trail.pending.pop_front()
		trail.note_spawned(entry, 3000 + index, RefCounted.new())
		trail.note_defeated(3000 + index)
	check(trail.is_success() and trail.killed == 10, "the ambush genuinely killed: success")
	trail.clear_transient()
	check(trail.pending.is_empty() and trail.live.is_empty(), "clear_transient drops every pending spawn and id")
	done("route_model")


# ------------------------------------------------------------- chest ledger --

func _test_chest_ledger() -> void:
	var lantern: BlessingDefinition = load(KEPT_LANTERN)
	var ledger := RewardChestModel.new()
	var reward := {"levels": 1, "cures": 1, "cure_source": CureEconomyModel.SOURCE_CHALLENGE,
		"level_source": CHEST_SOURCE, "insight_eligible": false, "blessing": lantern}
	var id := ledger.reserve("encounter:forgotten_shelter_completed", &"identity_route", &"surface", Vector3.ZERO, reward)
	check(id > 0 and ledger.blessing_of(id) == lantern, "a chest owes the identity blessing")
	check(ledger.reserve("encounter:forgotten_shelter_completed", &"identity_route", &"surface", Vector3.ZERO, reward) == 0,
		"the same completion key is refused (no duplicate chest)")
	var provenance := ledger.provenance_of(id)
	check(provenance.size() == 1 and StringName(provenance[0].source) == CHEST_SOURCE and not bool(provenance[0].insight),
		"the chest level is the UNQUALIFIED caravan source")
	ledger.mark_placed(id, Vector3(1, 0, 0))
	var payout := ledger.begin_open(id)
	check(payout.get("blessing", null) == lantern and int(payout.levels) == 1 and int(payout.cures) == 1
		and ledger.blessing_of(id) == null and ledger.blessings_paid == 1, "the first payout hands out the blessing once")
	check(ledger.begin_open(id).is_empty(), "an opened chest pays nothing more")
	var wrong := reward.duplicate()
	wrong["blessing"] = "kept_lantern"
	check(ledger.reserve("bad:type", &"x", &"surface", Vector3.ZERO, wrong) == 0, "a non-definition blessing is refused")
	var weak := BlessingDefinition.new()
	weak.kind = BlessingDefinition.KIND_WEAPON_DAMAGE
	weak.bonus = 0.0
	var no_effect := reward.duplicate()
	no_effect["blessing"] = weak
	check(ledger.reserve("bad:effect", &"x", &"surface", Vector3.ZERO, no_effect) == 0, "a blessing without effect is refused")
	# Merge policy at the per-area bound.
	var full := RewardChestModel.new()
	for index in range(RewardChestModel.MAX_LIVE_PER_AREA):
		full.reserve("fill:%d" % index, &"x", &"surface", Vector3.ZERO, reward)
	check(full.reserve("overflow", &"x", &"surface", Vector3.ZERO, reward) == 0,
		"a blessing reservation never merges into a chest that already owes one (refused, retried by the producer)")
	check(not full.has_key("overflow"), "a refused reservation does not burn its key")
	var plain := RewardChestModel.new()
	for index in range(RewardChestModel.MAX_LIVE_PER_AREA):
		plain.reserve("plain:%d" % index, &"x", &"surface", Vector3.ZERO, {"cures": 1})
	var merged := plain.reserve("caravan", &"x", &"surface", Vector3.ZERO, reward)
	check(merged > 0 and plain.blessing_of(merged) == lantern and plain.merged_count == 1,
		"at the bound it merges into the oldest chest without a blessing, blessing kept")
	done("chest_ledger")


# ----------------------------------------------------------------- immunity --

func _test_immunity() -> void:
	var lantern: BlessingDefinition = load(KEPT_LANTERN)
	var ward: BlessingDefinition = load(OASIS_WARD)
	var hunter: BlessingDefinition = load(DESERT_HUNTER)
	# Pure composition (RunState is the immunity owner, BlessingState the slot).
	var state := RunState.new()
	var slot := BlessingState.new()
	check(near(state.get_hit_immunity(), 2.0), "base accepted-hit immunity 2 s")
	check(slot.apply(lantern) == BlessingState.RESULT_GRANTED and near(slot.get_hit_immunity_add(), 1.0),
		"Kept Lantern derives +1 s")
	state.set_blessing_hit_immunity_add(slot.get_hit_immunity_add())
	check(near(state.get_hit_immunity(), 3.0) and near(state.get_unblessed_hit_immunity(), 2.0), "2 + 1 = 3 s")
	check(state.register_hit() == RunState.HIT_INFECTED and near(state.immunity_remaining, 3.0) and state.is_infected(),
		"an accepted hit still infects and gets 3 s")
	var remaining := state.infection_remaining
	check(state.register_hit() == RunState.HIT_IMMUNE and near(state.immunity_remaining, 3.0)
		and near(state.infection_remaining, remaining), "a rejected (immune) hit refreshes nothing and costs nothing")
	state.advance(3.5)
	check(state.register_hit() == RunState.HIT_WORSENED and near(state.immunity_remaining, 3.0)
		and state.infection_remaining < remaining - 4.0, "a follow-up hit still loses its penalty; immunity set, never added")
	check(state.collect_cure() == RunState.PICKUP_HEALED and near(state.immunity_remaining, 3.0),
		"a heal is not a hit: max(running, 2 s) unchanged by the lantern")
	var arrival := RunState.new()
	arrival.set_blessing_hit_immunity_add(1.0)
	check(near(arrival.grant_arrival_protection(1.5), 1.5), "arrival protection is not a hit (unchanged)")
	# Scar Armour: 2 + 1 + 1 = 4, each added once.
	var armoured := RunState.new()
	armoured.mutations.restore_snapshot({"version": 2, "owned": ["scar_armour"]})
	armoured.set_blessing_hit_immunity_add(1.0)
	check(near(armoured.get_hit_immunity(), 4.0) and armoured.register_hit() == RunState.HIT_INFECTED
		and near(armoured.immunity_remaining, 4.0), "Scar Armour + Kept Lantern: 4 s, each offset once")
	armoured.set_blessing_hit_immunity_add(INF)
	check(near(armoured.blessing_hit_immunity_add, 0.0), "a non-finite push is neutral")
	armoured.set_blessing_hit_immunity_add(50.0)
	check(near(armoured.blessing_hit_immunity_add, RunState.MAX_BLESSING_IMMUNITY_ADD), "the push is bounded")
	# Expiry after 45 active seconds; nothing ticks without advance().
	var timed := BlessingState.new()
	timed.apply(lantern)
	for index in range(44):
		timed.advance(1.0)
	check(timed.get_active_id() == &"kept_lantern" and near(timed.get_hit_immunity_add(), 1.0), "active after 44 s")
	check(timed.advance(1.0) == BlessingState.EVENT_EXPIRED and near(timed.get_hit_immunity_add(), 0.0), "gone at 45 s")
	# Replacement both directions (shared slot, never stacked).
	var shared := BlessingState.new()
	shared.apply(ward)
	check(shared.apply(lantern) == BlessingState.RESULT_REPLACED and near(shared.get_ward_immunity_seconds(), 0.0)
		and near(shared.get_hit_immunity_add(), 1.0), "Kept Lantern replaces an Oasis Ward")
	check(shared.apply(hunter) == BlessingState.RESULT_REPLACED and near(shared.get_hit_immunity_add(), 0.0)
		and near(shared.get_damage_multiplier(), 1.25), "an Oasis blessing replaces Kept Lantern")
	check(shared.apply(lantern) == BlessingState.RESULT_REPLACED and near(shared.get_damage_multiplier(), 1.0),
		"and back: no stacking with the Oasis blessing")
	# Real arena: the blessing owner pushes the value; pause freezes it.
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var run_state: RunState = arena.run_state
	run_state.immunity_remaining = 0.0
	check(StringName(arena.oasis.grant_blessing(lantern)) == BlessingState.RESULT_GRANTED
		and near(run_state.blessing_hit_immunity_add, 1.0), "the real blessing owner pushes +1 s to RunState")
	# A carried Cure stops the infection (cures first), the hit is still
	# accepted and gets the composed 3 s; no infection is left to heal later
	# (a healed episode would make a mutation choice due).
	run_state.cures = 1
	check(run_state.register_hit() == RunState.HIT_CURED and near(run_state.immunity_remaining, 3.0)
		and run_state.cures == 0, "a real accepted hit in the arena gets 3 s (the Cure is still used)")
	arena.toggle_pause()
	var left: float = arena.oasis.blessings.remaining
	await create_timer(0.4, true, false, true).timeout
	check(int(arena.flow_state) == FLOW_PAUSED and near(arena.oasis.blessings.remaining, left), "the pause menu freezes it")
	arena.toggle_pause()
	await frames(2)
	run_state.immunity_remaining = 9999.0
	step(arena, 60, 1.0)
	check(arena.oasis.blessings.get_active_id() == &"" and near(run_state.blessing_hit_immunity_add, 0.0),
		"45 ACTIVE seconds later it expired and the push is neutral again")
	await to_title()
	done("immunity")


# ------------------------------------------------------------------- damage --

func _test_damage() -> void:
	var scent: BlessingDefinition = load(HUNTERS_SCENT)
	var lantern: BlessingDefinition = load(KEPT_LANTERN)
	var twin := BlessingDefinition.new()
	twin.id = &"test_hunter_twin"
	twin.display_name = "Twin"
	twin.kind = BlessingDefinition.KIND_WEAPON_DAMAGE
	twin.bonus = 0.2
	twin.duration_seconds = 45.0
	for character_index in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var arena: Node = await new_arena(character_index)
		if not composed(arena):
			return
		var player: Node = arena.player
		var base: Dictionary = stats_dump(player.get_unblessed_stats())
		var base_damage: float = player.get_unblessed_stats().damage
		check(StringName(arena.oasis.grant_blessing(scent)) == BlessingState.RESULT_GRANTED, "%d: Hunter's Scent granted" % character_index)
		var blessed: Dictionary = stats_dump(player.get_stats())
		check(near(float(player.get_stats().damage), base_damage * 1.2, 0.001),
			"%d: weapon hit damage x1.2 (%.3f -> %.3f)" % [character_index, base_damage, player.get_stats().damage])
		check(near(float(player.get_unblessed_stats().damage), base_damage), "%d: the unblessed base never drifts" % character_index)
		arena.oasis.grant_blessing(twin)
		var twin_stats: Dictionary = stats_dump(player.get_stats())
		var same := blessed.size() == twin_stats.size() and not blessed.is_empty()
		for key: String in blessed:
			if not twin_stats.has(key) or not is_equal_approx(float(blessed[key]), float(twin_stats[key])):
				same = false
				print("  stat differs: ", key, " ", blessed[key], " vs ", twin_stats.get(key))
		check(same, "%d: every weapon stat (pellets, split share, derived payloads) equals the Desert-Hunter composition"
			% character_index)
		check(base.has("interval") and is_equal_approx(float(base["interval"]), float(blessed.get("interval", -1.0))),
			"%d: the attack interval is unchanged (a damage blessing only)" % character_index)
		# Replacement both ways and Resonance independence.
		arena.oasis.grant_blessing(scent)
		check(StringName(arena.oasis.grant_blessing(lantern)) == BlessingState.RESULT_REPLACED
			and near(float(player.get_stats().damage), base_damage), "%d: Kept Lantern replaces it (damage back)" % character_index)
		check(StringName(arena.oasis.grant_blessing(scent)) == BlessingState.RESULT_REPLACED
			and near(arena.run_state.blessing_hit_immunity_add, 0.0), "%d: and Hunter's Scent replaces Kept Lantern" % character_index)
		check(bool(arena.resonance.grant_reward_buff()) and arena.oasis.blessings.get_active_id() == &"hunters_scent"
			and bool(arena.resonance.is_active()), "%d: Resonance runs independently of the blessing slot" % character_index)
		step(arena, 44, 1.0)
		check(arena.oasis.blessings.get_active_id() == &"hunters_scent", "%d: active after 44 active seconds" % character_index)
		step(arena, 2, 1.0)
		check(arena.oasis.blessings.get_active_id() == &"" and near(float(player.get_stats().damage), base_damage),
			"%d: expired after 45 active seconds, damage exactly restored" % character_index)
		await to_title()
	done("damage")


# --------------------------------------------------------------- human route --

func _test_human_route() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var shelter := caravan(arena)
	var state: RunState = arena.run_state
	var roll: float = shelter.appear_roll
	if not require(await reveal(arena), "the caravan is revealed through the real placement"):
		return
	check(near(shelter.appear_roll, roll), "forcing the time never rerolls existence")
	var wreck: Node3D = shelter.get_wreck()
	var report: Dictionary = wreck.call("silhouette_report") if wreck != null and wreck.has_method("silhouette_report") else {}
	check(int(report.get("wheels", 0)) >= 3 and int(report.get("spokes", 0)) >= 12 and int(report.get("ribs", 0)) >= 3
		and int(report.get("canvas", 0)) >= 3 and int(report.get("supplies", 0)) >= 5
		and float(report.get("height", 9.0)) < float(report.get("length", 0.0)), "the placeholder reads as a low, wide wrecked wagon")
	check(bool(report.get("obstacle", false)) and not bool(report.get("lit", true)), "solid wagon, cold lantern before the start")
	# E opens the card; Escape = Leave (nothing consumed); E again.
	if not require(await open_card(arena), "a real E press opens the card"):
		return
	var view: Dictionary = shelter.get_offer_view()
	var accept_text := LocText.render(view.options[0].lines)
	check(StringName(view.identity) == &"human" and LocText.render(view.info).contains("20 active seconds"),
		"the Human card describes the Last Light task")
	check(accept_text.contains("Bonus level") and accept_text.contains("Cure")
		and accept_text.contains("+1s hit immunity after each accepted hit for 45s")
		and accept_text.contains("Hit immunity after an accepted hit 2s -> 3s"), "the card names the final rewards truthfully")
	await create_timer(0.45, true, false, true).timeout
	await tap_key(KEY_ESCAPE)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and not shelter.model.started and shelter.route == null,
		"Leave returns to play and consumes nothing")
	if not require(await open_card(arena), "the card reopens"):
		return
	# An Oasis blessing is running: the card names what the chest would replace.
	arena.oasis.grant_blessing(load(DESERT_HUNTER))
	shelter.modal.present()
	check(LocText.render(shelter.get_offer_view().options[0].lines).contains("When you open the chest: Replaces Desert Hunter ("),
		"the card names the running Oasis blessing it would replace")
	var level: int = state.level
	var cures: int = state.cures
	if not require(await press_choice(arena, &"accept"), "Accept through the real card button"):
		return
	check(int(arena.flow_state) == FLOW_PLAYING and shelter.model.started and int(shelter.phase) == phase_of("ACTIVE")
		and shelter.route.kind == IdentityRouteModel.KIND_DEFEND, "Accept starts the Human route")
	check(state.level == level and state.cures == cures and arena.oasis.blessings.get_active_id() == &"desert_hunter"
		and arena.reward_chests.model.live_count() == 0 and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0,
		"starting grants no blessing, level, Cure, chest or milestone")
	check(bool(wreck.call("is_lantern_lit")) and shelter.get_circle().visible, "the lantern is lit and the circle is shown")
	# Inside the circle; the first wave is telegraphed then admitted.
	var inside: Vector3 = shelter.circle_center
	arena.player.global_position = inside
	step(arena, 1)
	check(shelter.route.pending.size() == 6 and shelter.route.live.is_empty(), "6 Walkers queued at the start")
	step(arena, 2)
	check(shelter.get_telegraph_count() >= 2 and route_enemies(shelter).is_empty(), "telegraphs first, no instant spawn")
	admit(arena, shelter)
	var walkers := route_enemies(shelter)
	check(walkers.size() == 6 and shelter.route.admitted == 6, "the 6 Walkers were admitted after their warning")
	var safe := true
	for enemy in walkers:
		var ok: bool = flat(enemy.global_position, arena.player.global_position) >= shelter.rules.spawn_player_clearance * 0.75 - 0.01 \
			and outside_wreck(shelter, enemy.global_position, 0.3) and StringName(enemy.definition.id) == &"walker"
		safe = safe and ok
	check(safe, "every Walker spawned away from the player, outside the wreck, from the real walker data")
	var credit: float = shelter.route.credited
	check(credit > 0.0 and credit < 3.0, "credit accrued inside the circle (%.2f s)" % credit)
	# Outside pauses (never resets).
	arena.player.global_position = inside + (inside - shelter.site_point).normalized() * (shelter.rules.defend_radius + 3.0)
	step(arena, 120)
	check(near(shelter.route.credited, credit), "stepping out pauses the count")
	check(String(arena.hud.get_timed_text()).contains("Return to the lantern circle"), "the objective asks to return")
	arena.player.global_position = inside
	# The pause menu freezes it.
	arena.toggle_pause()
	await create_timer(0.3, true, false, true).timeout
	check(near(shelter.route.credited, credit), "the pause menu freezes the count")
	arena.toggle_pause()
	await frames(1)
	credit = shelter.route.credited
	# A removal without death is requeued, never credited.
	var removed: Node3D = route_enemies(shelter)[0]
	removed.get_parent().remove_child(removed)
	removed.queue_free()
	step(arena, 1)
	check(shelter.route.replacements == 1 and shelter.route.killed == 0 and shelter.route.pending.size() == 1,
		"a deleted Walker is requeued (no kill credit)")
	# Cap full: the entry waits, nothing is evicted.
	var cap_before: int = arena.director.max_enemies
	var live_count: int = arena.director.live_enemy_count()
	arena.director.max_enemies = live_count
	step(arena, 90)
	check(shelter.route.cap_waits > 0 and shelter.route.pending.size() == 1 and arena.director.live_enemy_count() == live_count,
		"at the live cap the spawn waits and evicts nobody")
	arena.director.max_enemies = cap_before
	admit(arena, shelter)
	check(route_enemies(shelter).size() == 6 and shelter.route.admitted == 7, "after the cap frees, the replacement is admitted")
	# Genuine kills of wave 1.
	check(kill_route(shelter) == 6, "6 genuine kills through take_hit")
	step(arena, 1)
	check(shelter.route.killed == 6 and shelter.route.live.is_empty(), "the ledger counted 6 genuine kills")
	# Wave 2 at 10 credited seconds (once).
	for index in range(900):
		if shelter.route.credited >= 10.0:
			break
		step(arena, 1)
	step(arena, 1)
	check(shelter.route.started_enemies() == 14 and shelter.route.pending.size() + shelter.route.live.size() == 8,
		"the second wave (8) started once at 10 s")
	admit(arena, shelter)
	check(route_enemies(shelter).size() == 8, "8 Walkers of wave 2 admitted")
	# A scheduled boss suspends the route (never held); progress resumes.
	credit = shelter.route.credited
	arena.bosses.debug_force_event(arena.elapsed_time)
	step(arena, 1)
	check(bool(arena.bosses.is_event_active()) and shelter.allows_boss_advance(), "a boss warning starts; the route never holds it")
	step(arena, 120)
	check(near(shelter.route.credited, credit) and String(arena.hud.get_timed_text()).contains("waits until the boss"),
		"the boss warning freezes the count")
	arena.bosses.advance(10.0, arena.elapsed_time)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		boss.set_physics_process(false)
		for attempt in range(8):
			if boss.can_take_damage():
				break
			boss._physics_process(1.0)
		kill(boss)
		await frames(2)
	for index in range(900):
		if not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()):
			break
		step(arena, 1)
	check(boss != null and not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()),
		"the boss was genuinely defeated and its event ended")
	check(shelter.route.credited >= credit, "the count resumes after the boss without a reset")
	await settle(arena)
	# Kill wave 2 and finish the 20 s.
	check(kill_route(shelter) == 8, "8 genuine kills")
	for index in range(1200):
		if int(shelter.phase) != phase_of("ACTIVE"):
			break
		step(arena, 1)
		if not route_enemies(shelter).is_empty():
			kill_route(shelter)
	check(int(shelter.phase) == phase_of("CLAIMED") and shelter.model.completed and shelter.route.killed == 14,
		"20 s inside + all 14 genuinely killed completes the route")
	check(counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 1 and identities() == PackedStringArray(["human"])
		and gp.is_achievement_earned(&"forgotten_shelter_found"), "milestone and achievement committed at once")
	var key: String = shelter.chest_key()
	var chest_id := chest_by_key(arena, key)
	check(chest_id > 0 and chest_id == shelter.chest_id and arena.reward_chests.model.blessing_of(chest_id) == load(KEPT_LANTERN),
		"one chest reserved, owing Kept Lantern")
	check(arena.oasis.blessings.get_active_id() != &"kept_lantern", "the blessing slot is untouched until the chest is opened")
	# The chest is placed safely by the wagon.
	place_chests(arena)
	var point: Variant = arena.reward_chests.get_chest_point(chest_id)
	if not require(point is Vector3, "the chest was placed"):
		return
	check(flat(point, shelter.site_point) <= 7.0 and bool(arena.reward_chests.is_safe_point(point))
		and outside_wreck(shelter, point, 0.4), "the chest stands beside the wagon, safe, never inside it")
	# Before the claim: the label names the blessing and the replaced Oasis
	# blessing (a fresh Desert Hunter, as if just taken at an oasis).
	arena.oasis.grant_blessing(load(DESERT_HUNTER))
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 0.3)
	step(arena, 2)
	check(arena.reward_chests.select_target() == chest_id, "the caravan chest is the interaction target")
	var label: Label3D = arena.reward_chests.get_chest_node(chest_id).get_node("Hint")
	check(label.visible and label.text.contains("Kept Lantern") and label.text.contains("Replaces Desert Hunter ("),
		"the chest label shows the blessing and what it replaces before the claim")
	# Real E opens it: level (unqualified caravan source) + Cure + blessing.
	var queue_before: Array = state.choice_queue()
	var cures_before: int = state.cures
	root.gui_release_focus()
	await tap_key(KEY_E)
	var queue_after: Array = state.choice_queue()
	var caravan_levels := 0
	for row: Dictionary in queue_after:
		if StringName(row.source) == CHEST_SOURCE:
			caravan_levels += int(row.count)
			check(not bool(row.insight), "the caravan chest level is never Insight-qualified")
	check(caravan_levels == 1 or int(arena.flow_state) == FLOW_UPGRADE, "one caravan bonus level queued (%s -> %s)" % [
		str(queue_before), str(queue_after)])
	check(state.cures == cures_before + 1 or state.cures == state.get_capacity(), "the Cure went through the normal policy")
	check(arena.oasis.blessings.get_active_id() == &"kept_lantern" and near(arena.oasis.blessings.remaining, 45.0)
		and near(state.blessing_hit_immunity_add, 1.0), "Kept Lantern replaced Desert Hunter at the genuine claim")
	check(int(arena.reward_chests.model.blessings_paid) == 1 and int(arena.reward_chests.blessings_granted) == 1,
		"the blessing was paid exactly once")
	check(int(arena.flow_state) == FLOW_REVEAL, "the actual outcome is revealed first")
	RevealFixture.settle(arena)
	check(RevealFixture.text(arena).contains("Kept Lantern") and RevealFixture.text(arena).contains("Replaced Desert Hunter"),
		"the reveal names the gained blessing and the one it replaced")
	# The real upgrade choice: never Insight.
	await frames(3)
	var lu: Node = arena.level_ups
	if require(int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty(), "the real upgrade choice opened"):
		check(not bool(lu.offer_context.get("insight", false)) and not lu.current_offer.has(INSIGHT_CARD),
			"the caravan choice never offers Insight")
		check(int(lu.rerolls_left) == 3, "the shared reroll budget is untouched")
		check(await press_card(arena, first_ordinary(lu.current_offer)), "an ordinary card chosen through the real menu")
		await settle(arena)
	# Exactly once afterwards: replayed completion/reservation calls and
	# another E press complete, reserve and pay nothing more.
	var reserved_before: int = arena.reward_chests.model.reserved_count
	var cures_now: int = state.cures
	shelter._complete_route()
	shelter._reserve_chest()
	root.gui_release_focus()
	await tap_key(KEY_E)
	var record: Dictionary = arena.reward_chests.model.get_record(chest_id)
	check(int(shelter.milestones_sent) == 1 and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 1
		and shelter.model.completions == 1 and int(arena.reward_chests.model.reserved_count) == reserved_before
		and (record.is_empty() or int(record.state) == RewardChestModel.State.OPENED)
		and int(arena.reward_chests.model.blessings_paid) == 1 and state.cures == cures_now,
		"replays never complete, reserve or pay again")
	await to_title()
	done("human_route")


# ------------------------------------------------------------- mutated route --

func _test_mutated_route() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, 47)
	if not composed(arena):
		return
	var shelter := caravan(arena)
	mutate(arena)
	await frames(2)
	if not require(not arena.run_state.mutations.is_human(), "the run is mutated"):
		return
	if not require(await reveal(arena), "the caravan is revealed"):
		return
	var plan: Array = shelter.trail_plan.duplicate()
	check(plan.size() == 3, "three marks were planned at the reveal")
	var anchor: Vector3 = shelter.trail_anchor
	var last_distance := flat(anchor, shelter.site_point)
	var increasing := true
	for mark: Vector3 in plan:
		var distance := flat(mark, shelter.site_point)
		increasing = increasing and distance > last_distance
		last_distance = distance
	check(increasing and flat(plan[0], shelter.site_point) <= 12.0 and flat(plan[2], plan[1]) <= 7.0,
		"the marks lead steadily away from the wreck, close together")
	if not require(await open_card(arena), "E opens the mutated card"):
		return
	var view: Dictionary = shelter.get_offer_view()
	check(StringName(view.identity) == &"mutated" and LocText.render(view.info).contains("3 marks")
		and LocText.render(view.options[0].lines).contains("+20% weapon hit damage for 45s"), "the mutated card: task and reward")
	if not require(await press_choice(arena, &"accept"), "Accept through the real card"):
		return
	check(shelter.route.kind == IdentityRouteModel.KIND_TRAIL and shelter.get_marks().size() == 3, "the trail route starts")
	step(arena, 2)
	var marks: Array = shelter.get_marks()
	check(marks[0].visible and not marks[1].visible and not marks[2].visible, "only the first mark is revealed")
	# Pressing E at the second mark does nothing (order).
	arena.player.global_position = (plan[1] as Vector3) + Vector3(0.5, 0.0, 0.0)
	await frames(1)
	await tap_key(KEY_E)
	check(shelter.route.investigated == 0, "a later mark cannot be investigated first")
	# Far from the current mark: nothing.
	arena.player.global_position = (plan[0] as Vector3) + Vector3(shelter.rules.trail_interact_radius + 1.5, 0.0, 0.0)
	await frames(1)
	await tap_key(KEY_E)
	check(shelter.route.investigated == 0, "no distant investigation")
	# Mark 1 by real E.
	arena.player.global_position = (shelter.route.waypoints[0] as Vector3) + Vector3(0.6, 0.0, 0.0)
	step(arena, 2)
	check(shelter.get_mark_prompt() != null and shelter.get_mark_prompt().visible, "the live Investigate prompt shows at the mark")
	await tap_key(KEY_E)
	check(shelter.route.investigated == 1 and marks[1].visible, "mark 1 investigated; mark 2 revealed")
	# Travel away and back: progress persists, nothing restarts.
	await travel(arena)
	check(arena.get_area_id() == &"cistern" and not marks[0].visible, "marks hidden off-area")
	await travel(arena)
	await frames(2)
	check(arena.get_area_id() == &"surface" and shelter.route.investigated == 1 and marks[0].visible,
		"the investigated mark persisted across travel")
	for index in [1, 2]:
		arena.player.global_position = (shelter.route.waypoints[index] as Vector3) + Vector3(0.6, 0.0, 0.0)
		step(arena, 2)
		root.gui_release_focus()
		await tap_key(KEY_E)
	check(shelter.route.investigated == 3 and int(shelter.phase) == phase_of("ACTIVE"),
		"the third mark alone does not finish the route")
	arena.player.global_position = shelter.route.waypoints[2]
	step(arena, 1)
	check(shelter.route.pending.size() + shelter.route.live.size() == 10, "the ambush of 10 Runners is queued once")
	admit(arena, shelter)
	var runners := route_enemies(shelter)
	var safe := runners.size() == 10
	for enemy in runners:
		safe = safe and StringName(enemy.definition.id) == &"runner" \
			and flat(enemy.global_position, arena.player.global_position) >= shelter.rules.spawn_player_clearance * 0.75 - 0.01
	check(safe, "10 real Runners spawned around the last mark, away from the player")
	kill_route(shelter)
	for index in range(120):
		if int(shelter.phase) != phase_of("ACTIVE"):
			break
		step(arena, 1)
		kill_route(shelter)
	check(int(shelter.phase) == phase_of("CLAIMED") and shelter.reward_identity == &"mutated", "the ambush cleared: completed")
	check(identities() == PackedStringArray(["human", "mutated"]) and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 2
		and gp.is_achievement_earned(&"forgotten_shelter_both_identities"), "both identities: Two Ways Home")
	var chest_id: int = shelter.chest_id
	place_chests(arena)
	var point: Variant = arena.reward_chests.get_chest_point(chest_id)
	if not require(point is Vector3, "the chest was placed"):
		return
	check(flat(point, shelter.route.waypoints[2]) <= 6.0, "the chest stands at the last mark")
	var base_damage: float = arena.player.get_unblessed_stats().damage
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
	step(arena, 1)
	root.gui_release_focus()
	await tap_key(KEY_E)
	check(arena.oasis.blessings.get_active_id() == &"hunters_scent"
		and near(float(arena.player.get_stats().damage), base_damage * 1.2, 0.001), "Hunter's Scent at the genuine claim: x1.2")
	await settle(arena)
	await to_title()
	done("mutated_route")


# ------------------------------------------------------------- insight queue --

func _test_insight_queue() -> void:
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): rerolls are
	# the shared node (explicit owned fixture keeps this check's intention)
	# and NO head qualifies for Insight any more, the boss head included.
	check(SharedFixture.own_legacy_rerolls(gp), "fixture: the leased profile owns the shared reroll node")
	var arena: Node = await new_arena()
	if not composed(arena):
		gp.end_debug_lease()
		return
	var shelter := caravan(arena)
	var state: RunState = arena.run_state
	var source: StringName = shelter.CHEST_LEVEL_SOURCE
	check(source == CHEST_SOURCE and not RunState.INSIGHT_CHOICE_SOURCES.has(source), "the caravan source is not an Insight source")
	# A (formerly qualifying) boss head, then the caravan level (the chest's
	# exact call), then ordinary XP.
	state.grant_bonus_level(RunState.CHOICE_SOURCE_BOSS_CHEST, true)
	state.grant_bonus_level(source, true)
	state.add_xp(state.xp_to_next_level())
	var queue: Array = state.choice_queue()
	check(queue.size() == 3 and not bool(queue[0].insight) and not bool(queue[1].insight) and not bool(queue[2].insight),
		"no head qualifies: boss, caravan (even if flagged) and XP")
	arena.check_level_up()
	await frames(3)
	var lu: Node = arena.level_ups
	if not require(int(arena.flow_state) == FLOW_UPGRADE, "the real upgrade modal opened"):
		gp.end_debug_lease()
		return
	check(not bool(lu.offer_context.get("insight", true)) and not lu.current_offer.has(INSIGHT_CARD),
		"the boss head is an ordinary choice")
	lu.choose(first_ordinary(lu.current_offer))
	await frames(3)
	check(not bool(lu.offer_context.get("insight", false)) and not lu.current_offer.has(INSIGHT_CARD)
		and StringName(lu.offer_context.get("source", &"")) == source, "the caravan head behind it never offers Insight")
	var rerolls: int = lu.rerolls_left
	check(bool(lu.reroll(lu.offer_version)) and int(lu.rerolls_left) == rerolls - 1 and not lu.current_offer.has(INSIGHT_CARD),
		"a shared reroll on the caravan head keeps it unqualified")
	lu.choose(first_ordinary(lu.current_offer))
	await frames(3)
	check(not lu.current_offer.has(INSIGHT_CARD) and not bool(lu.offer_context.get("insight", false)),
		"the XP head after it never offers Insight")
	lu.choose(first_ordinary(lu.current_offer))
	await settle(arena)
	check(int(lu.rerolls_left) == rerolls - 1, "the reroll budget is the shared run budget")
	await to_title()
	gp.end_debug_lease()
	done("insight_queue")


# ---------------------------------------------------------------- placement --

func _test_placement() -> void:
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	var arena: Node = await new_arena(GUNSLINGER, 59)
	if not composed(arena):
		gp.end_debug_lease()
		return
	var shelter := caravan(arena)
	var cactus_scene := load(CACTUS_SCENE) as PackedScene
	var feet: Vector3 = arena.player.global_position
	# A dense band of REAL cactus colliders over the whole 9..17 m ring.
	var cacti: Array[Node3D] = []
	for ring in range(4):
		var radius := 9.0 + 2.6 * float(ring)
		var count := int(ceil(TAU * radius / 2.4))
		for index in range(count):
			var angle := TAU * float(index) / float(count) + 0.4 * float(ring)
			var cactus := cactus_scene.instantiate() as Node3D
			arena.add_child(cactus)
			cactus.global_position = Vector3(feet.x + cos(angle) * radius, 0.0, feet.z + sin(angle) * radius)
			cacti.append(cactus)
	await physics(3)
	var roll: float = shelter.appear_roll
	var _appear: float = shelter.appear_at
	shelter.phase = phase_of("DORMANT")
	shelter.appear_at = arena.elapsed_time
	var queries_before: int = shelter.probe.queries
	step(arena, 10)
	check(int(shelter.phase) == phase_of("DORMANT") and int(shelter.placement_failures) >= 1, "a blocked ring defers the reveal")
	check(near(shelter.appear_roll, roll), "deferring never rerolls existence")
	check(int(shelter.probe.queries) - queries_before <= 10 * (shelter.PLACEMENT_QUERY_BUDGET + 16),
		"the probes stay within the per-frame budget")
	for cactus in cacti:
		cactus.queue_free()
	await physics(3)
	# Real event spaces keep it clear too: a chest placed on the ring.
	var chest_point := feet + Vector3(12.0, 0.0, 0.0)
	var blocker: int = arena.reward_chests.model.reserve("placement:blocker", &"test", arena.get_area_id(), chest_point,
		{"cures": 1, "cure_source": &"boss"})
	arena.reward_chests.model.mark_placed(blocker, chest_point)
	arena.reward_chests._build_node(blocker, chest_point)
	# Leave a few real cacti near the ring to dodge.
	var near_cacti: Array[Node3D] = []
	for index in range(6):
		var angle := TAU * float(index) / 6.0 + 0.2
		var cactus := cactus_scene.instantiate() as Node3D
		arena.add_child(cactus)
		cactus.global_position = Vector3(feet.x + cos(angle) * 13.0, 0.0, feet.z + sin(angle) * 13.0)
		near_cacti.append(cactus)
	await physics(3)
	for attempt in range(40):
		if int(shelter.phase) == phase_of("REVEALED"):
			break
		step(arena, 1)
	if not require(int(shelter.phase) == phase_of("REVEALED"), "with room available the caravan is revealed"):
		gp.end_debug_lease()
		return
	check(flat(shelter.site_point, chest_point) >= shelter.rules.keep_clear_radius, "it keeps clear of a placed chest")
	# Every cactus collider of the scene (generated and added) is clear of the
	# wreck footprint, the WHOLE circle and every mark.
	var colliders := _cactus_colliders(arena)
	check(colliders.size() >= near_cacti.size(), "real cactus colliders were found (%d)" % colliders.size())
	var clear := true
	for collider: Vector3 in colliders:
		if flat(collider, shelter.site_point) < shelter.WRECK_CLEAR_RADIUS + 0.99:
			clear = false
		if flat(collider, shelter.circle_center) < shelter.rules.defend_radius + 0.99:
			clear = false
		for mark: Vector3 in shelter.trail_plan:
			if flat(mark, collider) < shelter.WAYPOINT_CLEARANCE + 0.99:
				clear = false
	check(clear, "the wreck, the whole circle and every mark keep clear of every cactus")
	var bounds: Rect2 = arena.areas.get_bounds()
	check(not AreaBounds.is_bounded(bounds) or AreaBounds.contains(bounds, shelter.site_point, 1.0), "inside the area bounds")
	var distance := flat(shelter.site_point, feet)
	check(distance >= 10.99 and distance <= 15.01, "11..15 m from the player (%.2f)" % distance)
	check(flat(shelter.circle_center, shelter.site_point) >= 2.0 and outside_wreck(shelter, shelter.circle_center, 0.4),
		"the wreck never blocks the objective centre")
	# The wreck is a real obstacle on world layer 1 (terrain steering, probes).
	var body: StaticBody3D = shelter.get_wreck().call("get_obstacle_body")
	check(body != null and body.collision_layer == 1, "the wreck's obstacle is on world layer 1")
	await physics(2)
	var probe := SiteProbe.new()
	probe.bind(arena.player)
	check(not probe.area_clear(shelter.site_point, 0.5), "a probe at the wagon finds the obstacle")
	check(probe.area_clear(shelter.circle_center, 0.5), "the circle centre is free")
	await to_title()
	gp.end_debug_lease()
	done("placement")


func _cactus_colliders(arena: Node) -> Array[Vector3]:
	# Test-only scene walk: every cylinder collider on a static body (cacti).
	var result: Array[Vector3] = []
	var stack: Array[Node] = [arena]
	var visited := 0
	while not stack.is_empty() and visited < 20000:
		var node: Node = stack.pop_back()
		visited += 1
		if node is CollisionShape3D and (node as CollisionShape3D).shape is CylinderShape3D \
				and node.get_parent() is StaticBody3D and (node as Node3D).is_inside_tree():
			result.append((node as Node3D).global_position)
		for child in node.get_children():
			stack.append(child)
	return result


# ---------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	# Pending identity selection defers the card; afterwards it opens.
	var arena: Node = await new_arena()
	if not composed(arena):
		gp.end_debug_lease()
		return
	var shelter := caravan(arena)
	if not require(await reveal(arena), "revealed"):
		gp.end_debug_lease()
		return
	arena.player.global_position = shelter.get_approach_point()
	arena.run_state.mutations.note_episode_healed(1)
	check(not shelter.try_interaction() and not shelter.model.has_offer(), "a pending mutation choice defers the card")
	arena.run_state.mutations.prepare_offer()
	arena.run_state.mutations.commit(arena.run_state.mutations.offer_token(), MutationState.DECLINE)
	root.gui_release_focus()
	check(shelter.try_interaction(), "once decided, the card opens")
	await frames(3)
	# Stale and duplicate callbacks.
	var token: int = shelter.model.token
	shelter.choose(token + 7, &"accept")
	check(not shelter.model.started and int(shelter.choice_rejections) == 1, "a forged token starts nothing")
	shelter.choose(token, &"accept")
	shelter.choose(token, &"accept")
	shelter.modal.menu.reward_chosen.emit(token, &"accept")
	await frames(2)
	check(int(shelter.routes_started) == 1 and shelter.model.claims == 1, "duplicate and replayed callbacks start nothing more")
	# Identity changes after the start keep the route.
	mutate(arena)
	await frames(2)
	check(shelter.route.kind == IdentityRouteModel.KIND_DEFEND and shelter.model.route_identity == &"human",
		"mutating after the start keeps the Human route")
	# Travel freezes the route and requeues removed enemies.
	arena.player.global_position = shelter.circle_center
	step(arena, 1)
	admit(arena, shelter)
	var live_before := route_enemies(shelter).size()
	var credit: float = shelter.route.credited
	await travel(arena)
	step(arena, 120)
	check(arena.get_area_id() == &"cistern" and near(shelter.route.credited, credit), "off-area: the count is frozen")
	check(shelter.route.killed == 0 and shelter.route.pending.size() + shelter.route.live.size() == 6,
		"travel clean-up removals are requeued, never credited (live before %d)" % live_before)
	await travel(arena)
	arena.player.global_position = shelter.circle_center
	admit(arena, shelter)
	check(route_enemies(shelter).size() == 6 and shelter.route.started_enemies() == 6, "back home: re-admitted, no second wave")
	# RESULT cancels transient activity; a late kill counts nothing.
	var survivors := route_enemies(shelter)
	if not require(not survivors.is_empty(), "route enemies are live before the result"):
		gp.end_debug_lease()
		return
	# One slot back in the queue (model seam) so a telegraph is pending.
	shelter.route.requeue(survivors[0].get_instance_id(), 0.9)
	step(arena, 1)
	check(shelter.route.pending.size() == 1 and shelter.get_telegraph_count() == 1, "one telegraphed spawn is pending")
	arena.finish_run(false)
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and shelter.route.pending.is_empty() and shelter.get_telegraph_count() == 0,
		"the result clears pending spawns and telegraphs")
	var killed: int = shelter.route.killed
	for other in survivors:
		kill(other)
	check(shelter.route.killed == killed and not shelter.model.completed and shelter.chest_id == 0,
		"a late kill after the result counts nothing; no completion, no chest")
	# Restart: a fresh encounter, nothing carried over.
	arena = await new_arena()
	shelter = caravan(arena)
	check(shelter.route == null and not shelter.model.started and shelter.chest_id == 0 and shelter.get_telegraph_count() == 0,
		"Restart starts clean")
	# An invalid definition keeps the encounter ABSENT (never appears or pays).
	var broken := (load(DEFINITION) as IdentityEncounterDefinition).duplicate() as IdentityEncounterDefinition
	broken.ambush_enemy_id = "dune_abomination"
	broken.appear_chance = 1.0
	var configure := func(scene: Node) -> void:
		var node := scene.get_node_or_null("Encounters/ForgottenShelter")
		if node != null:
			node.set("definition", broken)
	arena = await new_arena(GUNSLINGER, 31, configure)
	shelter = caravan(arena)
	check(int(shelter.phase) == phase_of("ABSENT") and not String(shelter.configuration_error).is_empty(),
		"invalid authoring data: ABSENT with a configuration error (%s)" % shelter.configuration_error)
	step(arena, 30)
	check(not shelter.is_site_visible() and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0,
		"it never appears and never pays")
	await to_title()
	gp.end_debug_lease()
	done("lifecycle")


# -------------------------------------------------------------------- toast --

func _test_toast() -> void:
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	var arena: Node = await new_arena()
	if not composed(arena):
		gp.end_debug_lease()
		return
	var shelter := caravan(arena)
	if not require(await reveal(arena), "revealed"):
		gp.end_debug_lease()
		return
	var hud: Control = arena.hud
	step(arena, 1)
	if not require(hud.get_toast_region() == hud.toast_prompt and hud.toast_prompt.visible, "the reveal notice is an input toast"):
		gp.end_debug_lease()
		return
	var tween: Tween = hud.toast_tween
	paused = true
	var elapsed: float = tween.get_total_elapsed_time() if tween != null else -1.0
	var glyphs: Array = hud.get_toast_glyphs()
	check(glyphs.size() == 1 and (glyphs[0] as PromptGlyph).action == &"interact"
		and (glyphs[0] as PromptGlyph).get_label_text() == "E", "keyboard: the live E glyph")
	check(not String(hud.get_toast_visible_text()).contains("[") and String(hud.get_toast_visible_text()).contains("caravan"),
		"no bracketed button text is drawn")
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(3)
	glyphs = hud.get_toast_glyphs()
	check(glyphs.size() == 1 and (glyphs[0] as PromptGlyph).get_symbol() == "cross"
		and not String(hud.get_toast_visible_text()).contains("Cross"), "PlayStation: the drawn Cross symbol")
	gi.set_prompt_family(&"xbox")
	await frames(3)
	glyphs = hud.get_toast_glyphs()
	check(glyphs.size() == 1 and (glyphs[0] as PromptGlyph).get_label_text() == "A", "Xbox: A")
	gi.set_prompt_family(&"auto")
	check(bool(gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_F})), "interact remaps to F")
	gi._on_keyboard_mouse_activity()
	await frames(3)
	glyphs = hud.get_toast_glyphs()
	check(glyphs.size() == 1 and (glyphs[0] as PromptGlyph).get_label_text() == "F", "remapped: F")
	for locale in ["de", "pl"]:
		gl.set_locale_now(locale)
		await frames(3)
		check(hud.get_toast_glyphs().size() == 1 and not String(hud.get_toast_visible_text()).contains("[")
			and not String(hud.get_toast_visible_text()).contains("caravan"), "%s: re-rendered words, live glyph kept" % locale)
	gl.set_locale_now("en")
	await frames(3)
	check(hud.toast_tween == tween and tween != null and tween.is_valid()
		and near(tween.get_total_elapsed_time(), elapsed, 0.001), "device, family, remap and language never restart the timer")
	# Layout: the input toast keeps clear of the side panel.
	hud.refresh_notification_layout()
	var region: Rect2 = hud.get_notification_regions().get("toast", Rect2())
	var clear := region.has_area()
	for rect: Rect2 in hud.get_reserved_hud_rects():
		clear = clear and not region.intersects(rect)
	check(clear, "the input toast keeps clear of the reserved HUD space (%s)" % region)
	paused = false
	# The world prompt is a separate path and stays correct.
	arena.player.global_position = shelter.get_approach_point()
	step(arena, 2)
	var prompt: Node = shelter.get_prompt()
	check(prompt != null and prompt.visible, "the world prompt shows separately at the wagon")
	# Plain toasts keep the Label path.
	hud.show_toast(LocText.msg("The reflection shattered."))
	check(hud.get_toast_region() == hud.toast_label and not hud.toast_prompt.visible
		and hud.get_toast_text() == "The reflection shattered.", "a plain toast stays a plain Label")
	gi.reset_bindings()
	await to_title()
	gp.end_debug_lease()
	done("toast")
