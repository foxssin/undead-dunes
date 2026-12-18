extends SceneTree

# ---------------------------------------------------------------------------
# The Abandoned Caravan (formerly the Forgotten Shelter; node, resource and
# ids keep "forgotten_shelter") as an IdentityEncounter with the REAL arena
# scene, flow, modal machinery, BlessingState, travel and GameProgress (under
# a lease).
#
# ABANDONED CARAVAN patch (deliberate behaviour change, commented below):
# Accept no longer grants the blessing and commits the milestone at once; it
# STARTS the identity route (Human "Last Light" / Mutated "Returning Trail")
# and grants NOTHING. The genuine route completion, the milestone, the reward
# chest and the blessing on its opening are covered end to end by
# tests/regression/abandoned_caravan.gd. This suite keeps every card,
# identity, blocker, result, travel and taint contract on the START.
#
#   data        definition, the two distinct, bounded 45 s identity
#               blessings, milestone wiring, catalogs
#   appearance  one seeded roll per run (reproducible), safe placement away
#               from the player and event spaces, pause never ages it, a boss
#               event or due boss delays it
#   human       Leave/cancel earns nothing and allows a retry; Accept starts
#               the Human route once and grants nothing; repeated
#               confirmations, replays, late signals, mutating later and
#               re-entering the area never start or pay twice
#   mutated     a mutated run sees the organic-trail presentation and starts
#               the Mutated (trail) route
#   pending     an undecided mutation choice defers the card (the identity is
#               about to be decided); afterwards the actual identity decides
#   identity    an identity change while the card is open (signal and silent
#               paths) refuses the stale token and redraws a new one
#   blockers    boss event, due scheduled boss, due Survival win: refused at
#               open AND at confirmation; Leave always works
#   result      a result preempts the open card; late clicks pay nothing
#   travel      leaving hides the place without resetting it; completion
#               survives travel
#   schedule    the Survival boss schedule is untouched and the due boss
#               starts right after the card closes
#   taint       a debug fixture claim commits nothing; an abandoned run keeps
#               an already committed milestone
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/identity_encounter.gd
# Prints "IDENTITY ENCOUNTER checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are taken before
# the first scene; the real profile is compared before and after.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const DEFINITION := "res://data/encounters/forgotten_shelter.tres"
const REAL_PROFILE := "user://profiles/local/profile.json"
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_ENCOUNTER := 9
const TRIAL_COMPLETE := 4

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var real_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	# Outer lease for the whole suite; every test nests its own store.
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_data()
	await _test_seeded_roll()
	await _test_appearance()
	await _test_human_path()
	await _test_two_identities()
	await _test_pending_choice_is_human()
	await _test_identity_change_while_open()
	await _test_blockers()
	await _test_result_preempts()
	await _test_travel()
	await _test_schedule()
	await _test_taint_and_abandon()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	check(_real_profile_stamp() == real_before, "the real player profile was neither created nor changed")
	print("IDENTITY ENCOUNTER checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


# ------------------------------------------------------------- helpers --

func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func lease() -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	return store


func new_arena(character: int = 0, mode: int = 0, area_seed: int = 77, configure: Callable = Callable()) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", area_seed)
	if configure.is_valid():
		configure.call(arena)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


func shelter_of(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/ForgottenShelter") as Node


func reveal(arena: Node) -> Node:
	# Make this run's roll appear NOW through the real reveal path.
	# ABANDONED CARAVAN patch: the reveal probes the real world under a
	# bounded per-frame budget, so it may take a few frames.
	var shelter := shelter_of(arena)
	shelter.phase = (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT
	shelter.appear_at = arena.elapsed_time
	paused = true
	for _attempt in range(8):
		arena.advance_frame(0.05)
		if shelter.is_site_visible():
			break
	paused = false
	return shelter


func approach(arena: Node, shelter: Node) -> void:
	# The wreck is solid: stand at its walkable approach point (in reach).
	arena.player.global_position = shelter.get_approach_point()
	root.gui_release_focus()


func phase_of(phase_name: String) -> int:
	return int((load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase[phase_name])


func open(arena: Node, shelter: Node) -> bool:
	approach(arena, shelter)
	var opened: bool = shelter.try_interaction()
	await frames(3)
	return opened and int(arena.flow_state) == FLOW_ENCOUNTER


func counter(metric: StringName) -> int:
	return gp.get_profile().get_counter(metric)


func identities() -> PackedStringArray:
	return gp.get_profile().get_set(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES)


func mutate(arena: Node) -> void:
	# MUTATION POOL: the first milestone (episode 1 healed) is made due and
	# its frozen offer's first card is accepted through the offer token.
	var state: RunState = arena.run_state
	state.mutations.note_episode_healed(1)
	state.mutations.prepare_offer()
	state.mutations.commit(state.mutations.offer_token(), state.mutations.offer_ids()[0])


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)


# ---------------------------------------------------------------- data --

func _test_data() -> void:
	var definition: IdentityEncounterDefinition = load(DEFINITION)
	check(definition != null and definition.is_valid(), "the Forgotten Shelter definition loads and is valid")
	check(definition.id == &"forgotten_shelter" and definition.milestone_id == ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER,
		"it commits the forgotten_shelter_completed milestone")
	check(ProgressMetrics.MILESTONES.has(definition.milestone_id) and bool(ProgressMetrics.MILESTONES[definition.milestone_id]),
		"the milestone requires an identity subject")
	var human := definition.human_blessing
	var mutated := definition.mutated_blessing
	check(human.id != mutated.id and human.display_name != mutated.display_name, "two distinct blessing presentations")
	# ABANDONED CARAVAN patch (deliberate): the former identical +12% walk
	# blessings became two DIFFERENT approved effects of the same duration:
	# Kept Lantern +1 s accepted-hit immunity, Hunter's Scent +20% weapon hit
	# damage, both 45 active seconds and both bounded.
	check(human.kind == BlessingDefinition.KIND_HIT_IMMUNITY and is_equal_approx(human.sanitized().immunity_seconds, 1.0)
		and mutated.kind == BlessingDefinition.KIND_WEAPON_DAMAGE and is_equal_approx(mutated.bonus, 0.2),
		"Kept Lantern +1 s hit immunity, Hunter's Scent +20% weapon hit damage")
	check(is_equal_approx(human.duration_seconds, 45.0) and is_equal_approx(mutated.duration_seconds, 45.0)
		and human.sanitized().immunity_seconds <= BlessingDefinition.HARD_MAX_IMMUNITY_ADD
		and mutated.bonus <= 0.25, "both are bounded temporary blessings of 45 s")
	check(definition.display_name == "caravan.abandoned_caravan" and LocText.is_key(definition.display_name)
		and LocText.source(definition.display_name) == "The Abandoned Caravan" and definition.id == &"forgotten_shelter",
		"visible name Abandoned Caravan, stable internal id kept")
	var rules: OasisRewardRules = load("res://data/run/standard_oasis_reward_rules.tres")
	# Oasis pool patch: the oasis pool grew to six blessings; the contract
	# kept here is that the Shelter's two identity blessings are NOT oasis
	# pool options (former label: "the oasis gift pool is unchanged").
	for blessing in rules.blessings:
		check(blessing.id != human.id and blessing.id != mutated.id,
			"the Shelter blessings are not oasis pool options (%s)" % blessing.id)
	check(definition.hint_rank == 1 and definition.appear_chance > 0.0 and definition.appear_chance < 1.0,
		"no Insight is required; Insight 1 only adds a hint; the place is not guaranteed")
	# Every player text is a neutral key translated in every catalog; the
	# blessings' uppercase card titles are their own title_name keys whose
	# English text is the uppercase English name.
	for blessing: BlessingDefinition in [human, mutated]:
		check(LocText.is_key(blessing.title_name)
			and LocText.source(blessing.title_name) == LocText.source(blessing.display_name).to_upper(),
			"%s: the card title key is the uppercase name (%s)" % [blessing.id, blessing.title_name])
	for locale in ["en", "de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		for text in definition.player_texts():
			check(translation != null and LocText.is_key(text) and not String(translation.get_message(text)).is_empty(),
				"%s has: %s" % [locale, text])
		for blessing: BlessingDefinition in [human, mutated]:
			for text in [blessing.display_name, blessing.title_name, blessing.flavor]:
				check(translation != null and LocText.is_key(text) and not String(translation.get_message(text)).is_empty(),
					"%s has: %s" % [locale, text])


func _test_seeded_roll() -> void:
	var store := lease()
	var first: Node = await new_arena(0, 0, 4711)
	var a := shelter_of(first)
	var phase_a: int = a.phase
	var time_a: float = a.appear_at
	var second: Node = await new_arena(0, 0, 4711)
	var b := shelter_of(second)
	check(int(b.phase) == phase_a and is_equal_approx(b.appear_at, time_a), "the same area seed reproduces the appearance roll")
	if int(b.phase) == (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT:
		check(b.appear_at >= b.rules.appear_min_seconds and b.appear_at <= b.rules.appear_max_seconds, "the appearance time is in its window")
	else:
		check(b.appear_at < 0.0, "an absent roll schedules nothing")
	var present := 0
	for seed_value in range(1, 401):
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value ^ String(b.rules.id).hash()
		if rng.randf() < b.rules.appear_chance:
			present += 1
	var share := float(present) / 400.0
	check(share > b.rules.appear_chance - 0.1 and share < b.rules.appear_chance + 0.1,
		"the shelter appears in only part of the runs (%.2f)" % share)
	check(store.writes == 0, "creating runs writes nothing")
	await to_title()
	gp.end_debug_lease()


# ---------------------------------------------------------- appearance --

func _test_appearance() -> void:
	lease()
	var arena: Node = await new_arena()
	var shelter := shelter_of(arena)
	check(shelter != null and arena.encounters.has(shelter), "the Forgotten Shelter is an authored, bound encounter")
	check(shelter.get_modal() is EncounterModal, "it owns one EncounterModal")
	# Pause never ages the appearance time.
	shelter.phase = (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT
	shelter.appear_at = arena.elapsed_time + 3.0
	arena.toggle_pause()
	var clock: float = arena.elapsed_time
	await create_timer(0.5, true, false, true).timeout
	check(arena.flow_state == FLOW_PAUSED and is_equal_approx(arena.elapsed_time, clock)
		and int(shelter.phase) == (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT, "pause neither advances the clock nor reveals the place")
	arena.toggle_pause()
	# A boss event delays the appearance (never forced into the fight).
	shelter.appear_at = arena.elapsed_time
	arena.bosses.debug_force_event(arena.elapsed_time)
	paused = true
	arena.advance_frame(0.05)
	paused = false
	check(bool(arena.bosses.is_event_active()) and int(shelter.phase) == (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT
		and not shelter.reveal_block_reason().is_empty(), "a boss event delays the appearance")
	arena = await new_arena()
	shelter = reveal(arena)
	check(int(shelter.phase) == (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.REVEALED and shelter.is_site_visible(), "the place appears through the real reveal")
	var distance := Vector2(shelter.site_point.x - arena.player.global_position.x,
		shelter.site_point.z - arena.player.global_position.z).length()
	check(distance >= shelter.rules.place_min_distance - 0.01 and distance <= shelter.rules.place_max_distance + 0.01,
		"it stands %.1f m from the player (never on top of them)" % distance)
	# ABANDONED CARAVAN patch: the run's reserved points now include the
	# encounter's own event spaces (RunEncounter.reserved_points); the
	# spacing rule is checked against every OTHER space.
	var own: Array = shelter.reserved_points()
	for point: Vector3 in arena._reserved_points():
		if own.has(point):
			continue
		check(Vector2(point.x - shelter.site_point.x, point.z - shelter.site_point.z).length() >= shelter.rules.keep_clear_radius,
			"it keeps clear of an active event space")
	# The details now hang under the oriented wreck root ("Oriented").
	check(shelter.site.get_node_or_null("Oriented/IdentityDetails/HumanRemnants") != null
		and shelter.site.get_node_or_null("Oriented/IdentityDetails/OrganicTrail") != null, "both identity presentations are built")
	var human_branch: Node3D = shelter.site.get_node("Oriented/IdentityDetails/HumanRemnants")
	var trail_branch: Node3D = shelter.site.get_node("Oriented/IdentityDetails/OrganicTrail")
	check(human_branch.visible and not trail_branch.visible, "a Human sees human remnants, not the trail")
	check(shelter.site.get_node("Oriented/IdentityDetails/InsightTallies").visible == false, "the Insight detail needs Dune Sight")
	await to_title()
	gp.end_debug_lease()


# --------------------------------------------------------------- human --

func _test_human_path() -> void:
	var store := lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	check(await open(arena, shelter), "Interact opens the paused card (flow ENCOUNTER)")
	check(paused and shelter.modal.is_menu_visible(), "the run is paused under the card")
	var view: Dictionary = shelter.get_offer_view()
	check(StringName(view.identity) == &"human" and LocText.render(view.info).contains("lantern"),
		"a Human reads the human remnants")
	check(not LocText.render(view.info).contains("Dune Sight"), "no Insight hint without Dune Sight")
	var options: Array = view.options
	check(options.size() == 2 and bool(options[0].enabled) and bool(options[1].enabled), "Accept and Leave are available")
	# ABANDONED CARAVAN patch (deliberate): the card names the task, the
	# chest and the REAL Kept Lantern effect (no more "+12% walk speed").
	var accept_text := LocText.render(options[0].lines)
	check(accept_text.contains("+1s hit immunity after each accepted hit for 45s") and accept_text.contains("Bonus level")
		and accept_text.contains("Cure") and not accept_text.contains("walk speed"), "the card states the exact final rewards")
	check(LocText.render(view.info).contains("20 active seconds"), "the card describes the Human task")
	var before_token: int = shelter.model.token
	shelter.choose(before_token, &"leave")
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and not paused, "Leave returns to play")
	check(not shelter.model.started and not shelter.model.completed and int(shelter.phase) == phase_of("REVEALED")
		and arena.oasis.blessings.get_active_id() == &"", "cancel earns nothing")
	check(counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0, "cancel commits no milestone")
	check(await open(arena, shelter), "a later retry opens a fresh card")
	check(shelter.model.token != before_token, "the retry uses a new token")
	shelter.choose(before_token, &"accept")
	check(not shelter.model.started, "a stale token cannot start the route")
	var level: int = arena.run_state.level
	var cures: int = arena.run_state.cures
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	# ABANDONED CARAVAN patch (deliberate): Accept STARTS the Human route and
	# grants nothing (the blessing, milestone and chest follow a genuine
	# success; see tests/regression/abandoned_caravan.gd).
	check(int(arena.flow_state) == FLOW_PLAYING and int(shelter.phase) == phase_of("ACTIVE") and shelter.model.started
		and shelter.model.route_identity == &"human" and shelter.route != null
		and shelter.route.kind == IdentityRouteModel.KIND_DEFEND, "Accept starts the Human (defend) route")
	check(arena.oasis.blessings.get_active_id() == &"" and is_equal_approx(float(arena.player.blessing_move_multiplier), 1.0)
		and arena.run_state.level == level and arena.run_state.cures == cures and arena.reward_chests.model.live_count() == 0,
		"starting grants no blessing, level, Cure or chest")
	check(counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0 and identities().is_empty()
		and not gp.is_achievement_earned(&"forgotten_shelter_found"), "starting commits no milestone")
	# Replays of every kind change nothing.
	var token: int = shelter.model.token
	shelter.choose(token, &"accept")
	check(not shelter.try_interaction(), "a started place cannot be opened again")
	mutate(arena)
	await frames(2)
	check(not shelter.try_interaction() and int(shelter.routes_started) == 1 and shelter.model.route_identity == &"human"
		and shelter.route.kind == IdentityRouteModel.KIND_DEFEND, "mutating after the start keeps the Human route")
	check(counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0 and int(shelter.milestones_sent) == 0
		and int(shelter.rewards_granted) == 0, "replayed confirmations and identity changes never complete anything")
	await frames(2)
	check(store.writes == 0, "nothing is saved for a started route")
	await to_title()
	check(counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0 and counter(ProgressMetrics.RUNS_COMPLETED) == 0,
		"leaving the run with an unfinished route adds nothing")
	gp.end_debug_lease()


func _test_two_identities() -> void:
	# ABANDONED CARAVAN patch (deliberate): "Two Ways Home" needs two GENUINE
	# route completions; that end-to-end path lives in
	# tests/regression/abandoned_caravan.gd. Here: both presentations start
	# their own route kind and record nothing at the start.
	lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	await open(arena, shelter)
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	check(shelter.route != null and shelter.route.kind == IdentityRouteModel.KIND_DEFEND and identities().is_empty(),
		"first run: the Human route starts, nothing recorded yet")
	arena = await new_arena(2, 0, 88)
	mutate(arena)
	await frames(2)
	if int(arena.flow_state) != FLOW_PLAYING:
		arena.flow.request(RunFlow.State.PLAYING)
	shelter = reveal(arena)
	arena.run_state.insight.set_rank(1)
	check(await open(arena, shelter), "a mutated survivor opens the same place")
	var view: Dictionary = shelter.get_offer_view()
	check(StringName(view.identity) == &"mutated" and LocText.render(view.info).contains("trail"), "a mutated survivor senses the trail")
	check(LocText.render(view.info).contains("Dune Sight"), "Insight 1 adds the flavour hint only")
	var trail_branch: Node3D = shelter.site.get_node("Oriented/IdentityDetails/OrganicTrail")
	check(trail_branch.visible, "the organic trail is shown to a mutated survivor")
	check(LocText.render(view.options[0].lines).contains("+20% weapon hit damage for 45s"),
		"the mutated card states Hunter's Scent's real effect")
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	check(shelter.route != null and shelter.route.kind == IdentityRouteModel.KIND_TRAIL
		and shelter.route.waypoints.size() == shelter.rules.trail_points and arena.oasis.blessings.get_active_id() == &"",
		"the Mutated (trail) route starts with its planned marks; no blessing yet")
	check(identities().is_empty() and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0,
		"starting either route records no identity")
	await to_title()
	gp.end_debug_lease()


func _test_pending_choice_is_human() -> void:
	lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	approach(arena, shelter)
	var state: RunState = arena.run_state
	state.mutations.note_episode_healed(1)
	check(state.mutations.has_pending_choice() and state.mutations.is_human(), "an undecided mutation choice is still Human")
	# ABANDONED CARAVAN patch (deliberate): a PENDING identity selection now
	# defers opening (and starting) the card, because the route's identity is
	# frozen at the start; the refusal names the reason and consumes nothing.
	check(not shelter.try_interaction() and not shelter.model.has_offer() and int(shelter.interactions_refused) == 1
		and String(arena.hud.get_toast_text()).contains("Choose your mutation first."),
		"a pending mutation choice defers the card with its reason")
	# The reason is a stable key (its English text is what the toast showed).
	check(shelter.block_reason() == "caravan.choose_your_mutation_first"
		and LocText.source(shelter.block_reason()) == "Choose your mutation first." and not shelter.model.started,
		"nothing is consumed while the identity is undecided")
	# Decline (Remain Human) through the real offer token: the actual
	# identity, Human, then decides the card.
	state.mutations.prepare_offer()
	state.mutations.commit(state.mutations.offer_token(), MutationState.DECLINE)
	check(not state.mutations.has_pending_choice() and state.mutations.is_human(), "the choice resolved as Human")
	approach(arena, shelter)
	check(shelter.try_interaction(), "the card opens once the identity is decided")
	check(StringName(shelter.model.pending.identity) == &"human", "the frozen offer is the Human presentation")
	await frames(3)
	shelter.choose(shelter.model.token, &"accept")
	check(shelter.model.route_identity == &"human" and shelter.route.kind == IdentityRouteModel.KIND_DEFEND,
		"the actual identity (Human) decides the route")
	await to_title()
	gp.end_debug_lease()


func _test_identity_change_while_open() -> void:
	lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	check(await open(arena, shelter), "card opened as Human")
	var human_token: int = shelter.model.token
	var presented: int = shelter.modal.menu.present_count
	mutate(arena)
	check(shelter.model.token != human_token and StringName(shelter.model.pending.identity) == &"mutated",
		"an identity change redraws the open card with a new token")
	check(int(shelter.modal.menu.present_count) > presented, "the card is re-presented")
	shelter.choose(human_token, &"accept")
	check(not shelter.model.started and arena.oasis.blessings.get_active_id() == &"", "the stale Human token is refused")
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	# ABANDONED CARAVAN patch (deliberate): the refreshed offer STARTS the
	# Mutated route exactly once (no reward at the start).
	check(shelter.model.route_identity == &"mutated" and int(shelter.routes_started) == 1
		and shelter.route.kind == IdentityRouteModel.KIND_TRAIL and arena.oasis.blessings.get_active_id() == &"",
		"the refreshed offer starts the Mutated route exactly once")
	check(identities().is_empty(), "nothing is recorded before a genuine completion")
	# The silent path (no signal): the claim itself rechecks the identity.
	arena = await new_arena()
	shelter = reveal(arena)
	await open(arena, shelter)
	var token: int = shelter.model.token
	# Silent ownership edit (no signal), as the single-choice test did.
	arena.run_state.mutations.recovered = true
	arena.run_state.mutations.owned.append(&"infected_arm")
	shelter.choose(token, &"accept")
	check(not shelter.model.started and shelter.model.stale_claims == 1 and shelter.model.token != token,
		"a silent identity change is detected at confirmation and refreshes the offer")
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	check(shelter.model.route_identity == &"mutated" and shelter.model.claims == 1,
		"only the current identity starts its route")
	await to_title()
	gp.end_debug_lease()


# ------------------------------------------------------------ blockers --

func _test_blockers() -> void:
	lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	approach(arena, shelter)
	arena.bosses.schedule.next_event_time = arena.elapsed_time
	check(not shelter.try_interaction() and int(arena.flow_state) == FLOW_PLAYING and shelter.interactions_refused == 1,
		"a due scheduled boss refuses the card")
	arena.bosses.advance(0.0, arena.elapsed_time)
	check(bool(arena.bosses.is_event_active()) and not shelter.try_interaction(), "a boss warning refuses the card")
	# Confirmation is rechecked while the card is open.
	arena = await new_arena()
	shelter = reveal(arena)
	check(await open(arena, shelter), "card open before the boss becomes due")
	arena.bosses.schedule.next_event_time = arena.elapsed_time
	var view: Dictionary = shelter.get_offer_view()
	check(not bool(view.options[0].enabled) and LocText.render(view.options[0].lines).contains("scheduled boss"),
		"the card shows why Accept is unavailable")
	shelter.choose(shelter.model.token, &"accept")
	check(not shelter.model.started and not shelter.model.completed and int(arena.flow_state) == FLOW_ENCOUNTER,
		"a blocked confirmation starts nothing and keeps the card")
	shelter.choose(shelter.model.token, &"leave")
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "Leave always works")
	# A due Survival win refuses the card too. Timed Survival itself binds no
	# encounter (RunModePolicy; tests/regression/timed_survival.gd), so the
	# guard is exercised on an Endless arena whose schedule is switched to a
	# met Survival requirement (the same rule the block reads).
	arena = await new_arena(0, 1)
	check(arena.encounters.is_empty() and arena.encounter_root.get_child_count() == 0,
		"Timed Survival binds no shelter")
	arena = await new_arena()
	shelter = reveal(arena)
	approach(arena, shelter)
	arena.bosses.schedule.survival = true
	arena.bosses.schedule.first_boss_defeated = true
	arena.bosses.schedule.finished = true
	arena.elapsed_time = 300.0
	check(not shelter.try_interaction() and shelter.block_reason() == "insight.victory_is_at_hand"
		and LocText.source(shelter.block_reason()) == "Victory is at hand.", "a due Survival win refuses the card")
	# Travel cannot interrupt the open card.
	arena = await new_arena()
	shelter = reveal(arena)
	await open(arena, shelter)
	arena.travel.debug_enabled = true
	check(not arena.travel.debug_travel_now(true) and int(arena.flow_state) == FLOW_ENCOUNTER, "travel cannot start under the card")
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "Escape/pause cannot skip the card")
	shelter.choose(shelter.model.token, &"leave")
	await to_title()
	gp.end_debug_lease()


func _test_result_preempts() -> void:
	lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	await open(arena, shelter)
	var token: int = shelter.model.token
	arena.finish_run(false)
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and not shelter.modal.is_menu_visible() and not shelter.model.has_offer(),
		"a result closes the card and drops its offer")
	shelter.choose(token, &"accept")
	check(not shelter.model.completed and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0,
		"a late click after the result pays nothing")
	check(arena.results_shown == 1, "the result is shown once")
	await to_title()
	gp.end_debug_lease()


# -------------------------------------------------------------- travel --

func _travel(arena: Node) -> void:
	arena.travel.debug_enabled = true
	arena.encounters[0].phase = TRIAL_COMPLETE
	arena.travel.debug_travel_now(true)
	await frames(10)


func _test_travel() -> void:
	lease()
	var arena: Node = await new_arena()
	var shelter := reveal(arena)
	var point: Vector3 = shelter.site_point
	await _travel(arena)
	check(arena.get_area_id() == &"cistern" and not shelter.is_site_visible(), "leaving the area hides the place")
	check(int(shelter.phase) == phase_of("REVEALED") and not shelter.try_interaction(), "it cannot be used from elsewhere")
	# ABANDONED CARAVAN patch: the wreck's obstacle exists only in its area.
	var wreck: Node = shelter.get_wreck()
	await frames(2)
	check(wreck != null and not bool(wreck.call("is_obstacle_enabled")), "the wreck's obstacle is off in another area")
	await _travel(arena)
	check(arena.get_area_id() == &"surface" and shelter.is_site_visible() and shelter.site_point.is_equal_approx(point),
		"returning shows the same place again (nothing reset)")
	await frames(2)
	check(bool(wreck.call("is_obstacle_enabled")), "the wreck is solid again at home")
	check(await open(arena, shelter), "the place still works after travel")
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	await _travel(arena)
	await _travel(arena)
	# ABANDONED CARAVAN patch (deliberate): Accept started the route; travel
	# keeps the started route (no restart, no reward, no second offer). The
	# genuine completion across travel is covered by abandoned_caravan.gd.
	check(int(shelter.phase) == phase_of("ACTIVE") and int(shelter.routes_started) == 1 and int(shelter.rewards_granted) == 0
		and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0, "the started route survives travel; re-entering pays nothing")
	approach(arena, shelter)
	check(not shelter.try_interaction() and not shelter.model.has_offer(), "no second offer after re-entering")
	await to_title()
	gp.end_debug_lease()


func _test_schedule() -> void:
	# Timed Survival has neither the shelter nor a scheduled boss
	# (RunModePolicy), so the schedule interplay is checked on the Endless
	# schedule (first slot 5:00).
	lease()
	var arena: Node = await new_arena()
	var before: Dictionary = arena.bosses.schedule.to_snapshot().duplicate(true)
	var shelter := reveal(arena)
	await open(arena, shelter)
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	check(arena.bosses.schedule.to_snapshot() == before, "the boss schedule is untouched by the shelter")
	check(shelter.allows_boss_advance(), "the shelter never holds the scheduled boss")
	# A boss that becomes due while a card is open starts right after it.
	arena = await new_arena()
	shelter = reveal(arena)
	arena.elapsed_time = 299.85
	await open(arena, shelter)
	var clock: float = arena.elapsed_time
	shelter.choose(shelter.model.token, &"leave")
	await frames(1)
	check(is_equal_approx(arena.elapsed_time, clock) or arena.elapsed_time > clock, "the clock resumes after the card")
	paused = true
	arena.advance_frame(0.2)
	paused = false
	check(bool(arena.bosses.is_event_active()), "the due scheduled boss starts at once after the card closes")
	await to_title()
	gp.end_debug_lease()


func _test_taint_and_abandon() -> void:
	var store := lease()
	paused = false
	change_scene_to_file(DEBUG_ARENA_SCENE)
	await frames(8)
	var fixture: Node = current_scene
	var arena: Node = fixture.arena
	var reveal_text: String = arena.debug_hooks.execute(&"shelter_reveal")
	check(reveal_text.begins_with("OK"), "the fixture reveals the shelter through the real path (%s)" % reveal_text)
	var visit_text: String = arena.debug_hooks.execute(&"shelter_visit")
	check(visit_text.begins_with("OK") and int(arena.flow_state) == FLOW_ENCOUNTER, "the fixture opens the real card")
	var shelter := shelter_of(arena)
	await frames(3)
	shelter.choose(shelter.model.token, &"accept")
	await frames(2)
	# ABANDONED CARAVAN patch: the fixture starts the real route (the reward
	# needs a genuine success; no debug helper bypasses it).
	check(int(shelter.routes_started) == 1 and arena.progress_run.is_tainted(), "the fixture can start the real route")
	check(counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0, "a debug fixture claim commits nothing to the outer lease")
	fixture.exit_fixture()
	await frames(6)
	check(store.writes == 0 and counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0, "leaving the fixture leaves the profile untouched")
	gp.end_debug_lease()
