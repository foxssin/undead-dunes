extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS ENCOUNTERS: the Necropolis-only overworld encounters on the REAL
# arena (scenes/run/arena.tscn) of an EARNED Necropolis (the verified
# progression path, MemoryProfileStore leases only; never a hotwired map).
#
#   models      EncounterSpacing (one holder, the gap after a release) and
#               RunState HP payment (strictly nonlethal, never a hit) and the
#               temporary damage reduction (absolute, bounded)
#   sites       Endless: both sites are the world's own bound encounters with
#               their own seeded streams; nothing before the earliest time;
#               a forced chance reveals the Cursed Sarcophagus on a loop road
#               (inside the walls, off the scenery, away from the player),
#               reserves its space, holds the spacing; the Soul Altar waits for
#               the spacing and its gap; a boss event blocks appearances
#   sarcophagus out of reach / boss due / failed spawn: refused, nothing used;
#               a safe guardian point (open floor, 3.5 m+ from the player)
#               for every player position in reach, even on the casket;
#               at the live cap the guardian takes a freed ordinary slot (cap
#               never exceeded), elite, protected, marked, blocking the horde
#               and other sites; a timed-out fight retires it without reward
#   despawn     a guardian removed without a death: no reward, site spent
#   reward      its genuine kill reserves exactly ONE chest; a replay adds none
#   window      revealed 86 s before the boss and usable at once; at 240 s
#               (boss at 300 s, inside the 85 s opening window) held with the
#               chance kept; held by the boss and its relief, then revealed;
#               a boss due while revealed freezes it; a player standing on
#               the casket opens it and the guardian keeps its distance
#   altar       the free offer (pause, three cards, controller focus, Back =
#               Leave), repeated open/leave keeps the area playable; too
#               little HP disables both pacts (nothing paid); a stale token
#               pays nothing; Pact of Fury pays 20 HP down to exactly 1 HP,
#               +25 % weapon damage with a HUD timer, pause freezes it, expiry
#               restores the exact damage; the altar is spent
#   ward        Pact of Warding: 25 % less HP damage after armour; the result
#               restores neutral
#   march5      Survive 5 Min: the Necropolis timeline (Death Marches at 90 s
#               and 225 s, no Desert beat), a real march from the earned map:
#               reserved within the cap, warning with lane, standards, banner
#               and held arrivals, safe formation geometry and a clear escape
#               lane, marching ranks that move straight, an ordinary kill,
#               retirement without kills, cleanup; a boss event cancels a march
#   march15     Survive 15 Min: marches at 90 / 225 / 450 s clear of the
#               midbosses (300 / 600 s), the 870 s announcement; the third
#               march runs after midboss I and midboss II cancels it while the
#               midboss rules stay intact
#   desert      no Necropolis site, no Death March, the unchanged Desert
#               timelines and timeline seeding
#   strings     every new player text exists in EN, DE and PL
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_encounters.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS ENCOUNTERS checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_ENCOUNTER := 9
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 5151
const LOOP_POINTS := [Vector2(-29, -10), Vector2(-29, 0), Vector2(-29, 10), Vector2(-15, -20), Vector2(-15, 20),
	Vector2(29, -10), Vector2(29, 0), Vector2(29, 10), Vector2(15, -20), Vector2(15, 20)]
const MARCH_SPOTS := [Vector3(0, 0.05, 20), Vector3(0, 0.05, 0), Vector3(0, 0.05, -5), Vector3(-29, 0.05, 0),
	Vector3(29, 0.05, 0), Vector3(0, 0.05, 30)]
const CHEST_KEY := "necropolis:cursed_sarcophagus"
const NEW_TEXTS := [
	"DEATH MARCH FROM ABOVE  {seconds}s\nStep into the marked lane!",
	"DEATH MARCH FROM BELOW  {seconds}s\nStep into the marked lane!",
	"DEATH MARCH FROM THE LEFT  {seconds}s\nStep into the marked lane!",
	"DEATH MARCH FROM THE RIGHT  {seconds}s\nStep into the marked lane!",
	"Death March: stay in the marked lane until it passes!",
	"The Death March could not form safely. It was skipped.",
	"Cursed Sarcophagus", "Soul Altar", "West loop", "East loop", "{site}: {loop}, {distance}m",
	"A Cursed Sarcophagus has surfaced. Follow its beam.", "The Cursed Sarcophagus sinks back into the earth.",
	"Open it to awaken its guardian. Defeat it for a reward chest.", "A boss is coming. The sarcophagus can wait.",
	"The sarcophagus resists. Try again in a moment.", "The guardian awakens! Defeat it for a reward chest.",
	"Sarcophagus Guardian: defeat it within {seconds}s", "Defeat the Sarcophagus Guardian first.",
	"The guardian is destroyed! A reward chest appeared.", "The guardian sank back into its tomb. No reward.",
	"The guardian vanished. The sarcophagus lies empty.", "A Soul Altar has kindled. Follow its beam.",
	"The Soul Altar's flame gutters out.", "Trade {hp} HP for a {seconds} s pact.",
	"Trade {hp} HP for a pact of {seconds} seconds. Opening this offer is free.", "Pact of Fury", "Pact of Warding",
	"+{percent}% damage for {seconds} s", "Take {percent}% less damage for {seconds} s",
	"Costs {hp} HP. It never takes your last HP.", "Not enough HP: you need more than {hp} HP (you have {current}).",
	"Nothing is paid. The altar stays.", "Pact of Fury sealed: +{percent}% damage for {seconds} s.",
	"Pact of Warding sealed: {percent}% less damage for {seconds} s.", "Pact of Fury: +{percent}% damage ({seconds}s)",
	"Pact of Warding: {percent}% less damage taken ({seconds}s)", "The Soul Pact fades.",
	"Leave", "Open", "Examine", "Once per run.", "The run is paused.",
]
const SECTION_MINIMUMS := {
	"models": 14, "sites": 14, "sarcophagus": 17, "despawn": 5, "reward": 7, "window": 17, "altar": 24, "ward": 5,
	"march5": 26, "march15": 9, "desert": 9, "strings": 3,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var store: MemoryProfileStore


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_models()
	await _test_sites()
	await _test_sarcophagus()
	await _test_despawn()
	await _test_reward()
	await _test_window()
	await _test_altar()
	await _test_ward()
	await _test_march5()
	await _test_march15()
	await _test_desert()
	_test_strings()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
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
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS ENCOUNTERS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(earned: bool) -> void:
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	if earned:
		# The verified service path that earns the Necropolis (see necropolis_run.gd).
		var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
		run.record_kill(&"gravebound_pursuer", 61)
		run.record_scheduled_boss(61)
		run.record_hunter_victory(61, &"gravebound_pursuer")
		run.abandon()


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func steps(arena: Node, seconds: float, step: float = 0.1) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func due_boss(arena: Node, at_time: float) -> Node3D:
	paused = true
	arena.elapsed_time = at_time - 0.05
	arena.run_state.immunity_remaining = 1.0e6
	arena.advance_frame(0.1)
	if not bool(arena.bosses.is_event_active()):
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	return arena.bosses.get_boss()


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func placeable(arena: Node, point: Vector3, margin: float) -> bool:
	return AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), point, margin)


func site_of(arena: Node, node_name: String) -> Node:
	return arena.get_node_or_null("Encounters/" + node_name)


func phase_name(site: Node) -> String:
	var data: Dictionary = site.call("snapshot")
	return String(data.get("phase", ""))


func reveal(arena: Node, site: Node) -> bool:
	# The real reveal path after a forced chance (placement, blockers, spacing).
	paused = true
	var forced: bool = site.call("debug_force_ready")
	arena.advance_frame(0.05)
	return forced and phase_name(site) == "REVEALED"


func approach(arena: Node, site: Node) -> void:
	var point: Vector3 = site.get("site_point")
	arena.player.global_position = Vector3(point.x, 0.05, point.z + 1.6)
	root.gui_release_focus()


func count_prefix(arena: Node, prefix: String) -> int:
	var count := 0
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")).begins_with(prefix):
			count += 1
	return count


func open_altar(arena: Node, altar: Node) -> bool:
	paused = false
	approach(arena, altar)
	var opened: bool = altar.call("try_interaction")
	await frames(3)
	return opened and int(arena.flow_state) == FLOW_ENCOUNTER


func leave_altar(arena: Node, altar: Node) -> void:
	altar.call("choose", int(altar.get("offer_token")), &"leave")
	await frames(3)


func march_spot(march: Node) -> Vector3:
	for spot: Vector3 in MARCH_SPOTS:
		var plan: Dictionary = march.call("plan_formation", spot)
		if not plan.is_empty():
			return spot
	return Vector3.INF


func march_phase(arena: Node, id: StringName) -> int:
	var model: TimedEventModel = arena.timed_events.model
	return int(model.phase_of(id))


# ------------------------------------------------------------------ models --

func _test_models() -> void:
	begin("models")
	var spacing := EncounterSpacing.new(45.0)
	check(spacing.is_free_for(&"a", 0.0) and spacing.claim(&"a", 0.0) and spacing.holder() == &"a", "a free ledger is claimed")
	check(spacing.claim(&"a", 1.0) and int(spacing.claims) == 1, "the holder's claim is idempotent")
	check(not spacing.is_free_for(&"b", 10.0) and not spacing.claim(&"b", 10.0) and int(spacing.refusals) == 1,
		"another owner is refused while it is held")
	check(not spacing.release(&"b", 10.0) and spacing.holder() == &"a", "only the holder releases")
	check(spacing.release(&"a", 10.0) and is_equal_approx(spacing.free_at(), 55.0), "the gap counts from the release")
	check(not spacing.is_free_for(&"b", 54.9) and spacing.is_free_for(&"b", 55.0), "nobody appears inside the gap")
	check(not spacing.is_free_for(&"", 100.0), "an anonymous owner never claims")
	var state := RunState.new()
	var full: float = state.hp
	check(state.can_pay_hp(20.0) and state.pay_hp(20.0) and is_equal_approx(state.hp, full - 20.0)
		and int(state.hits_taken) == 0 and is_equal_approx(state.hp_damage_taken, 0.0), "a payment is no hit and no damage")
	state.hp = 20.0
	check(not state.can_pay_hp(20.0) and not state.pay_hp(20.0) and is_equal_approx(state.hp, 20.0),
		"20 HP cannot pay 20 HP (strictly nonlethal)")
	state.hp = 21.0
	check(state.pay_hp(20.0) and is_equal_approx(state.hp, 1.0) and state.is_alive(), "21 HP pays down to exactly 1 HP")
	check(not state.can_pay_hp(NAN) and not state.can_pay_hp(-5.0) and not state.can_pay_hp(0.0), "invalid amounts pay nothing")
	state.set_temporary_damage_reduction(0.9)
	check(is_equal_approx(state.temporary_damage_reduction, RunState.MAX_TEMPORARY_REDUCTION), "the reduction is bounded")
	state.set_temporary_damage_reduction(NAN)
	check(is_equal_approx(state.temporary_damage_reduction, 0.0), "an invalid reduction is neutral")
	var hurt := RunState.new()
	hurt.set_temporary_damage_reduction(0.25)
	var before: float = hurt.hp
	hurt.apply_player_hit(40.0, false)
	check(is_equal_approx(before - hurt.hp, RunState.mitigated_hp_damage(40.0, hurt.armour) * 0.75),
		"an accepted hit loses 25 % less HP after the armour")


# ------------------------------------------------------------------- sites --

func _test_sites() -> void:
	begin("sites")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var sarcophagus := site_of(arena, "CursedSarcophagus")
	var altar := site_of(arena, "SoulAltar")
	check(sarcophagus != null and altar != null and arena.encounters.has(sarcophagus) and arena.encounters.has(altar),
		"Endless on the earned Necropolis binds the Cursed Sarcophagus and the Soul Altar")
	check(bool(sarcophagus.is_in_bound_area()) and bool(altar.is_in_bound_area()) and arena.encounter_context.spacing != null,
		"both belong to the Necropolis area and share the run's spacing ledger")
	var stone_timer: EncounterTimer = sarcophagus.get("timer")
	var altar_timer: EncounterTimer = altar.get("timer")
	var stone_state: int = stone_timer.rng_state()
	check(is_equal_approx(stone_timer.policy.earliest_seconds, 150.0) and is_equal_approx(altar_timer.policy.earliest_seconds, 240.0)
		and stone_timer.policy.clock == EncounterTimingPolicy.Clock.CALLER, "staggered earliest times on the run clock")
	check(stone_state != altar_timer.rng_state(), "separate seeded streams")
	paused = true
	arena.elapsed_time = 149.0
	arena.advance_frame(0.5)
	check(int(stone_timer.rolls) == 0 and phase_name(sarcophagus) == "DORMANT", "no roll before 150 s")
	arena.advance_frame(0.6)
	check(int(stone_timer.rolls) >= 1, "150 s: the first roll")
	# The same seed reproduces the stream; a boss event blocks appearances.
	var twin: Node = await new_arena(&"necropolis", 0)
	var twin_stone := site_of(twin, "CursedSarcophagus")
	var twin_timer: EncounterTimer = twin_stone.get("timer")
	check(twin_timer.rng_state() == stone_state, "the same seed reproduces the stream")
	paused = true
	twin.bosses.debug_force_event(twin.elapsed_time)
	twin.advance_frame(0.05)
	twin_stone.call("debug_force_ready")
	twin.advance_frame(0.05)
	check(bool(twin.bosses.is_event_active()) and phase_name(twin_stone) == "DORMANT"
		and StringName(twin_stone.get("last_block")) == &"boss", "a boss event keeps the site hidden")
	paused = false
	# The real reveal on a fresh arena.
	arena = await new_arena(&"necropolis", 0)
	sarcophagus = site_of(arena, "CursedSarcophagus")
	altar = site_of(arena, "SoulAltar")
	check(reveal(arena, sarcophagus), "a forced chance reveals the sarcophagus through placement")
	var point: Vector3 = sarcophagus.get("site_point")
	check(LOOP_POINTS.has(Vector2(point.x, point.z)) and placeable(arena, point, 2.0)
		and flat(point, arena.player.global_position) >= 10.0, "on a loop road, off the scenery, away from the player: %s" % point)
	check(bool(sarcophagus.call("is_site_visible")) and String(arena.hud.get_status_text(&"cursed_sarcophagus")).contains("loop"),
		"a visible site with HUD guidance (loop and distance)")
	check((arena.call("_reserved_points") as Array).has(point), "its space is reserved for other placements")
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	check(spacing.holder() == &"cursed_sarcophagus", "it holds the spacing")
	altar.call("debug_force_ready")
	arena.advance_frame(0.05)
	check(phase_name(altar) == "DORMANT" and StringName(altar.get("last_block")) == &"spacing", "the altar waits (no overlap)")
	sarcophagus.set("site_left", 0.01)
	arena.advance_frame(0.05)
	check(phase_name(sarcophagus) == "DORMANT" and int(sarcophagus.get("expiries")) == 1 and spacing.holder() == &""
		and not bool(sarcophagus.call("is_site_visible")), "an unused site fades and releases the spacing")
	arena.advance_frame(0.05)
	check(phase_name(altar) == "DORMANT" and StringName(altar.get("last_block")) == &"spacing", "the gap keeps the altar back")
	arena.elapsed_time = spacing.free_at() + 0.1
	arena.advance_frame(0.05)
	check(phase_name(altar) == "REVEALED" and spacing.holder() == &"soul_altar", "after the gap the altar kindles")
	paused = false
	await to_title()


# ------------------------------------------------------------- sarcophagus --

func _test_sarcophagus() -> void:
	begin("sarcophagus")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var stone := site_of(arena, "CursedSarcophagus")
	check(reveal(arena, stone), "revealed")
	check(not bool(stone.call("try_interaction")), "out of reach: nothing opens")
	# Guardian placement: sites have no collision, so the player may stand ON
	# the casket. The ring must lie beyond the minimum player distance.
	var constants: Dictionary = (stone.get_script() as Script).get_script_constant_map()
	check(float(constants.get("GUARDIAN_SPAWN_RADIUS", 0.0)) > float(constants.get("GUARDIAN_MIN_PLAYER_DISTANCE", INF)),
		"the guardian ring lies beyond the minimum player distance")
	var casket: Vector3 = stone.get("site_point")
	arena.player.global_position = Vector3(casket.x, 0.05, casket.z)
	var centred: Variant = stone.call("guardian_point")
	check(centred is Vector3 and placeable(arena, centred, 1.0) and flat(centred, arena.player.global_position) >= 3.5
		and absf(flat(centred, casket) - 4.0) < 0.01, "a player on the casket still gets a safe guardian point: %s" % [centred])
	var reach: float = stone.get("interact_radius")
	var offered := 0
	var safe := true
	for distance: float in [0.0, reach * 0.4, reach * 0.75, reach]:
		for turn in range(8):
			var angle := TAU * float(turn) / 8.0
			arena.player.global_position = Vector3(casket.x + cos(angle) * distance, 0.05, casket.z + sin(angle) * distance)
			var candidate: Variant = stone.call("guardian_point")
			if candidate is Vector3:
				offered += 1
				safe = safe and placeable(arena, candidate, 1.0) and flat(candidate, arena.player.global_position) >= 3.5
	check(safe and offered > 0, "every guardian point offered within reach is on open floor, 3.5 m+ from the player (%d/32)" % offered)
	approach(arena, stone)
	var original_next: float = arena.bosses.schedule.next_event_time
	arena.bosses.schedule.next_event_time = arena.elapsed_time + 30.0
	check(not bool(stone.call("try_interaction")) and int(stone.get("awakenings")) == 0
		and String(arena.hud.get_toast_text()).contains("boss"), "a boss due soon refuses the opening")
	arena.bosses.schedule.next_event_time = original_next
	var guardian_definition: EnemyDefinition = stone.get("guardian")
	stone.set("guardian", null)
	check(not bool(stone.call("try_interaction")) and int(stone.get("spawn_failures")) == 1 and phase_name(stone) == "REVEALED",
		"a failed spawn keeps it sealed (nothing used)")
	stone.set("guardian", guardian_definition)
	# The live cap: the guardian takes a freed ordinary slot, never more.
	var director: Node = arena.director
	var cap_before: int = director.max_enemies
	var walker: EnemyDefinition = load(WALKER)
	director.max_enemies = int(director.live_enemy_count()) + 2
	for offset: Vector3 in [Vector3(-30, 0.05, -30), Vector3(30, 0.05, -30)]:
		director.spawn_definition(walker, {}, offset)
	check(int(director.live_enemy_count()) == int(director.max_enemies), "fixture: the arena is at its live cap")
	check(bool(stone.call("try_interaction")) and phase_name(stone) == "BUSY", "opening awakens the guardian")
	check(int(director.live_enemy_count()) <= int(director.max_enemies), "the cap is never exceeded")
	var guardian := instance_from_id(int(stone.get("guardian_id"))) as Node3D
	check(guardian != null and bool(guardian.get("is_elite")) and bool(guardian.get("is_event_protected"))
		and guardian.has_meta(&"sarcophagus_guardian") and guardian.get_node_or_null("GuardianRing") != null,
		"a distinctly marked, protected elite guardian")
	check(guardian != null and placeable(arena, guardian.global_position, 1.0)
		and flat(guardian.global_position, arena.player.global_position) >= 3.5, "it emerges on open floor beside the casket")
	check(not String(stone.call("activity_block_reason")).is_empty()
		and StringName(arena.call("_horde_block_reason")) == &"encounter", "the fight holds the procession horde")
	var altar := site_of(arena, "SoulAltar")
	altar.call("debug_force_ready")
	arena.advance_frame(0.05)
	check(phase_name(altar) == "DORMANT", "no other site appears during the fight")
	check(String(arena.hud.get_status_text(&"cursed_sarcophagus")).contains("Guardian"), "the HUD shows the fight timer")
	director.max_enemies = cap_before
	var kills: int = arena.kill_count
	stone.set("fight_left", 0.05)
	arena.advance_frame(0.1)
	var data: Dictionary = stone.call("snapshot")
	check(String(data.fight) == "FAILED" and int(data.timeouts) == 1 and phase_name(stone) == "SPENT",
		"a timed-out fight ends the sarcophagus")
	check((not is_instance_valid(guardian) or not guardian.is_inside_tree()) and int(arena.kill_count) == kills
		and count_prefix(arena, "necropolis:") == 0, "the guardian sinks back: no kill, no reward chest")
	check(not bool(stone.call("try_interaction")), "a spent sarcophagus never opens again")
	paused = false
	await to_title()


func _test_despawn() -> void:
	begin("despawn")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var stone := site_of(arena, "CursedSarcophagus")
	check(reveal(arena, stone), "revealed")
	approach(arena, stone)
	check(bool(stone.call("try_interaction")), "the guardian awakens")
	var guardian := instance_from_id(int(stone.get("guardian_id"))) as Node3D
	var parent := guardian.get_parent()
	parent.remove_child(guardian)
	guardian.queue_free()
	arena.advance_frame(0.05)
	var data: Dictionary = stone.call("snapshot")
	check(String(data.fight) == "FAILED" and int(data.losses) == 1, "a guardian removed without a death is a loss")
	check(count_prefix(arena, "necropolis:") == 0 and not bool(data.chest_pending), "no reward for a despawned guardian")
	check(phase_name(stone) == "SPENT" and (arena.encounter_context.spacing as EncounterSpacing).holder() == &"",
		"the site is spent and the spacing released")
	paused = false
	await to_title()


func _test_reward() -> void:
	begin("reward")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var stone := site_of(arena, "CursedSarcophagus")
	check(reveal(arena, stone), "revealed")
	approach(arena, stone)
	check(bool(stone.call("try_interaction")), "the guardian awakens")
	var guardian := instance_from_id(int(stone.get("guardian_id"))) as Node3D
	var kills: int = arena.kill_count
	var boss_kills: int = arena.boss_kills
	kill(guardian)
	check(phase_name(stone) == "SPENT" and String(arena.hud.get_toast_text()).contains("reward chest"), "spent, announced")
	arena.advance_frame(0.05)
	check(int(arena.kill_count) == kills + 1 and int(arena.boss_kills) == boss_kills, "its genuine kill counts once (no boss kill)")
	check(count_prefix(arena, CHEST_KEY) == 1 and bool(arena.reward_chests.model.has_key(CHEST_KEY)), "ONE reward chest is reserved")
	var chest_id: int = stone.get("chest_id")
	var record: Dictionary = arena.reward_chests.model.get_record(chest_id)
	check(chest_id > 0 and String(record.get("key", "")) == CHEST_KEY, "the chest record is the sarcophagus's own")
	stone.call("_on_guardian_defeated", guardian)
	arena.advance_frame(0.05)
	check(count_prefix(arena, CHEST_KEY) == 1 and int(stone.get("rewards_granted")) == 1, "a replayed death adds nothing")
	check(not bool(stone.call("try_interaction")), "one successful use per run")
	paused = false
	await to_title()


func _test_window() -> void:
	# The boss window: a sarcophagus only appears when it can be opened at
	# once (no boss due within its 75 s + 10 s opening window), waits through
	# the boss and its relief, returns afterwards, freezes while revealed when
	# a boss becomes due, and opens for a player standing on the casket.
	begin("window")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var stone := site_of(arena, "CursedSarcophagus")
	var altar := site_of(arena, "SoulAltar")
	# Fixture: the altar's chance is spent, so only the sarcophagus claims the spacing.
	(altar.get("timer") as EncounterTimer).mark_consumed()
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	var timer: EncounterTimer = stone.get("timer")
	var window: float = stone.call("opening_window")
	var due: float = arena.bosses.schedule.next_event_time
	check(is_equal_approx(window, 85.0) and float(stone.get("boss_lookahead_seconds")) >= window,
		"the reveal lookahead covers the whole opening window (75 s fight + 10 s)")
	check(is_equal_approx(due, 300.0), "fixture: the first Endless boss slot is 300 s (%.1f)" % due)
	paused = true
	arena.elapsed_time = due - window - 1.0
	check(reveal(arena, stone) and String(stone.call("use_block_reason")).is_empty(),
		"86 s before the boss: revealed and usable at once")
	stone.set("site_left", 0.01)
	arena.advance_frame(0.05)
	check(phase_name(stone) == "DORMANT" and spacing.holder() == &"", "fixture: it fades unused and the chance re-arms")
	# 240 s, 60 s before the boss: the shared 45 s lookahead alone would show a
	# sarcophagus that refuses to open; the opening window holds it back.
	arena.elapsed_time = 240.0
	check(bool(stone.call("debug_force_ready")), "240 s: a chance is accepted")
	arena.advance_frame(0.05)
	var now: float = arena.elapsed_time
	check(not bool(stone.call("boss_due_within", now, 45.0)) and bool(stone.call("boss_due_within", now, window)),
		"fixture: the boss is due inside the opening window only")
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"boss_due" and timer.is_pending()
		and int(stone.get("reveals")) == 1 and spacing.holder() == &"", "240 s: held before the boss; the chance waits, nothing claimed")
	steps(arena, 10.0)
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"boss_due" and timer.is_pending(),
		"still held 50 s before the boss")
	var boss := due_boss(arena, due)
	check(boss != null, "the boss rises at its slot")
	if boss == null:
		paused = false
		await to_title()
		return
	arena.advance_frame(0.05)
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"boss", "the boss holds it")
	kill(boss)
	paused = false
	await frames(1)
	paused = true
	for index in range(200):
		if not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()):
			break
		arena.advance_frame(0.1)
	now = arena.elapsed_time
	check(int(arena.flow_state) == FLOW_PLAYING and not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive())
		and float(arena.bosses.next_boss_time(now)) - now > window, "fixture: the boss is defeated; the next one is far away")
	arena.advance_frame(0.05)
	check(phase_name(stone) == "DORMANT" and StringName(stone.get("last_block")) == &"boss_relief", "the relief after the boss holds it")
	arena.elapsed_time = float(arena.elapsed_time) + float(stone.get("boss_relief_seconds")) + 0.1
	arena.advance_frame(0.05)
	check(phase_name(stone) == "REVEALED" and int(stone.get("reveals")) == 2 and spacing.holder() == &"cursed_sarcophagus"
		and String(stone.call("use_block_reason")).is_empty(), "after the relief the waiting chance reveals a usable sarcophagus")
	# A boss becoming due while it is revealed freezes it (shown, refused, not fading).
	var next_slot: float = arena.bosses.schedule.next_event_time
	var left: float = stone.get("site_left")
	arena.bosses.schedule.next_event_time = float(arena.elapsed_time) + 60.0
	steps(arena, 5.0)
	approach(arena, stone)
	var refused := not bool(stone.call("try_interaction"))
	check(refused and phase_name(stone) == "REVEALED" and bool(stone.call("is_site_visible")) and int(stone.get("awakenings")) == 0
		and is_equal_approx(float(stone.get("site_left")), left), "a boss due inside the window freezes the revealed sarcophagus")
	arena.bosses.schedule.next_event_time = next_slot
	steps(arena, 1.0)
	check(float(stone.get("site_left")) < left - 0.5, "once the boss is far again its lifetime runs")
	# Opened by a player standing on the casket (sites have no collision).
	var casket: Vector3 = stone.get("site_point")
	arena.player.global_position = Vector3(casket.x, 0.05, casket.z)
	root.gui_release_focus()
	check(bool(stone.call("try_interaction")) and phase_name(stone) == "BUSY" and int(stone.get("awakenings")) == 1,
		"a player on the casket opens it")
	var guardian := instance_from_id(int(stone.get("guardian_id"))) as Node3D
	check(guardian != null and placeable(arena, guardian.global_position, 1.0)
		and flat(guardian.global_position, arena.player.global_position) >= 3.5, "its guardian emerges on open floor, 3.5 m+ away")
	paused = false
	await to_title()


# ------------------------------------------------------------------- altar --

func _test_altar() -> void:
	begin("altar")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var altar := site_of(arena, "SoulAltar")
	check(reveal(arena, altar), "the altar kindles through the real reveal")
	var state: RunState = arena.run_state
	var full: float = state.hp
	var damage_before: float = (arena.player.get_stats() as WeaponStats).damage
	check(await open_altar(arena, altar), "Interact opens the paused offer (flow ENCOUNTER)")
	var modal: Node = altar.get("modal")
	check(paused and bool(modal.call("is_menu_visible")) and is_equal_approx(state.hp, full), "paused, opening is free")
	var view: Dictionary = altar.call("get_offer_view")
	var options: Array = view.options
	check(options.size() == 3 and StringName(options[0].kind) == &"fury" and StringName(options[1].kind) == &"ward"
		and StringName(options[2].kind) == &"leave", "Pact of Fury, Pact of Warding and Leave")
	check(bool(options[0].enabled) and bool(options[1].enabled) and bool(options[2].enabled), "all available at full HP")
	check(LocText.render(view.info).contains("20 HP") and LocText.render(options[0].lines).contains("+25% damage for 45 s")
		and LocText.render(options[1].lines).contains("25% less damage"), "the offer states the exact trade")
	var menu: Control = modal.get("menu")
	var cards: Array = menu.get("choices")
	check(root.gui_get_focus_owner() == cards[0], "controller focus starts on the first card")
	# Back (controller B / Escape) = Leave, once armed.
	menu.set("_armed_after_msec", 0)
	menu.set("_waiting_for_release", false)
	var back := InputEventAction.new()
	back.action = &"ui_cancel"
	back.pressed = true
	menu.call("_input", back)
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and not paused and int(altar.get("leaves")) == 1
		and is_equal_approx(state.hp, full) and phase_name(altar) == "REVEALED", "Back leaves for free; the altar stays")
	for cycle in range(3):
		var reopened := await open_altar(arena, altar)
		await leave_altar(arena, altar)
		check(reopened and int(arena.flow_state) == FLOW_PLAYING and not paused and not bool(modal.call("is_menu_visible")),
			"open/leave cycle %d keeps the area playable" % cycle)
	paused = true
	arena.advance_frame(0.05)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run still advances after the menus")
	# Too little HP: both pacts disabled with the reason; nothing can be paid.
	state.hp = 20.0
	check(await open_altar(arena, altar), "reopened at 20 HP")
	view = altar.call("get_offer_view")
	options = view.options
	check(not bool(options[0].enabled) and not bool(options[1].enabled) and bool(options[2].enabled)
		and LocText.render(options[0].lines).contains("Not enough HP"), "both pacts explain the missing HP")
	altar.call("choose", int(altar.get("offer_token")), &"fury")
	check(is_equal_approx(state.hp, 20.0) and not bool(altar.call("is_pact_active")) and int(altar.get("hp_refusals")) == 1,
		"a submitted pact without enough HP pays nothing")
	await leave_altar(arena, altar)
	state.hp = 21.0
	check(await open_altar(arena, altar), "reopened at 21 HP")
	var stale: int = int(altar.get("offer_token")) - 1
	altar.call("choose", stale, &"fury")
	check(is_equal_approx(state.hp, 21.0) and not bool(altar.call("is_pact_active")), "a stale card pays nothing")
	var hits: int = state.hits_taken
	var writes: int = store.writes
	altar.call("choose", int(altar.get("offer_token")), &"fury")
	check(store.writes == writes, "buying a pact edits no profile")
	await frames(3)
	check(is_equal_approx(state.hp, 1.0) and int(state.hits_taken) == hits, "the payment leaves exactly 1 HP and is no hit")
	var upgrades: UpgradeState = arena.player.get("upgrades")
	check(is_equal_approx(upgrades.pact_damage_multiplier, 1.25)
		and is_equal_approx((arena.player.get_stats() as WeaponStats).damage, damage_before * 1.25), "+25 % weapon damage")
	check(phase_name(altar) == "SPENT" and not bool(altar.call("try_interaction")), "the altar is used once per run")
	check(String(arena.hud.get_status_text(&"soul_pact")).contains("Pact of Fury")
		and String(arena.hud.get_status_text(&"soul_pact")).contains("45s") and bool(arena.hud.is_status_bar_visible(&"soul_pact")),
		"the HUD shows the pact with its remaining time")
	var left: float = altar.get("pact_left")
	paused = false
	arena.call("toggle_pause")
	await create_timer(0.3, true, false, true).timeout
	check(is_equal_approx(float(altar.get("pact_left")), left), "pause freezes the pact")
	arena.call("toggle_pause")
	await frames(2)
	paused = true
	steps(arena, 46.0)
	check(not bool(altar.call("is_pact_active")) and is_equal_approx(upgrades.pact_damage_multiplier, 1.0)
		and int(altar.get("pacts_expired")) == 1, "45 active seconds later the pact expires")
	check(is_equal_approx((arena.player.get_stats() as WeaponStats).damage, damage_before), "the weapon damage is exactly restored")
	check(String(arena.hud.get_status_text(&"soul_pact")).is_empty(), "the HUD line is gone")
	paused = false
	await to_title()


func _test_ward() -> void:
	begin("ward")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var altar := site_of(arena, "SoulAltar")
	check(reveal(arena, altar), "revealed")
	check(await open_altar(arena, altar), "opened")
	altar.call("choose", int(altar.get("offer_token")), &"ward")
	await frames(3)
	var state: RunState = arena.run_state
	check(is_equal_approx(state.temporary_damage_reduction, 0.25) and is_equal_approx(state.hp, state.max_hp - 20.0),
		"Pact of Warding: 20 HP paid, 25 % reduction")
	state.immunity_remaining = 0.0
	var before: float = state.hp
	state.apply_player_hit(40.0, false)
	check(is_equal_approx(before - state.hp, RunState.mitigated_hp_damage(40.0, state.armour) * 0.75),
		"an accepted hit loses 25 % less HP after the armour")
	arena.call("finish_run", false)
	await frames(3)
	check(is_equal_approx(state.temporary_damage_reduction, 0.0) and not bool(altar.call("is_pact_active")),
		"the result restores neutral")
	await to_title()


# ------------------------------------------------------------------ march5 --

func _test_march5() -> void:
	begin("march5")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 1)
	check(arena.encounters.is_empty() and arena.encounter_root.get_child_count() == 0, "Timed modes bind no site")
	var timed: Node = arena.timed_events
	var march: Node = timed.get("death_march")
	check(march != null and timed.get_node_or_null("DeathMarch") == march, "the Necropolis timeline builds the Death March owner")
	var model: TimedEventModel = timed.model
	check(model.list_mode and model.event_ids() == [&"death_march_1", &"death_march_2"]
		and is_equal_approx(model.time_of(&"death_march_1"), 90.0) and is_equal_approx(model.time_of(&"death_march_2"), 225.0),
		"Death Marches at 90 s and 225 s")
	var desert_kinds := 0
	for event: Dictionary in model.events:
		desert_kinds += 0 if int(event.kind) == TimedEventEntry.Kind.DEATH_MARCH else 1
	check(desert_kinds == 0, "no Runner ring, Cursed Obelisk or Carrion flock on this map")
	check(int(march.get("rng").seed) == SEED * 7919 + 97 and int(timed.rng.seed) == SEED * 6151 + 29,
		"its own stream; the timeline stream keeps its seeding")
	paused = true
	var spot := march_spot(march)
	check(spot.is_finite(), "a march fits the authored room at %s" % spot)
	if not spot.is_finite():
		paused = false
		await to_title()
		return
	arena.player.global_position = spot
	var director: Node = arena.director
	arena.elapsed_time = 89.95
	arena.advance_frame(0.1)
	check(march_phase(arena, &"death_march_1") == TimedEventModel.Phase.WARNING, "90 s: the first Death March warns")
	var plan: Dictionary = march.get("plan")
	var points: Array = plan.get("points", [])
	var schedule: TimedEventSchedule = march.get("schedule")
	check(points.size() >= schedule.march_min_marchers and points.size() <= schedule.march_files * schedule.march_ranks
		and int(director.reserved_slots(&"death_march")) == points.size(), "its ranks are reserved (%d)" % points.size())
	check(int(director.live_enemy_count()) + int(director.reserved_slot_total()) <= int(director.max_enemies), "within the cap")
	check(bool(director.timeline_hold), "ordinary arrivals are held")
	check(String(arena.hud.get_timed_text()).contains("DEATH MARCH FROM"), "the banner names the side")
	check(bool(march.call("is_lane_visible")) and int(march.call("visible_standards")) == 2, "the lane and two standards foreshadow it")
	var dir: Vector3 = plan.direction
	var lateral: Vector3 = plan.lateral
	var start := float(plan.start)
	var finish := float(plan.end)
	var depth := float(plan.depth)
	var geometry_ok := true
	var spawn_distance_ok := true
	var lane_gap_ok := true
	var lane_offset := float(plan.lane_offset)
	for point: Vector3 in points:
		# The file's point on the player's line, then its whole path.
		var origin: Vector3 = point + dir * (point - spot).dot(-dir)
		geometry_ok = geometry_ok and placeable(arena, point, 0.9) \
			and bool(march.call("is_path_clear", origin, dir, -(start + depth), finish))
		spawn_distance_ok = spawn_distance_ok and flat(point, spot) >= 12.0
		lane_gap_ok = lane_gap_ok and absf((point - spot).dot(lateral) - lane_offset) >= schedule.march_file_spacing - 0.01
	check(geometry_ok, "every file's whole path stays inside the walls and off the scenery")
	check(spawn_distance_ok, "the ranks start at least 12 m away")
	check(lane_gap_ok, "no file walks inside the escape lane")
	var lane: Vector3 = march.call("lane_center_point")
	check(absf(lane_offset) >= schedule.march_lane_min_offset - 0.01 and absf(lane_offset) <= schedule.march_lane_max_offset + 0.01
		and bool(march.call("is_path_clear", lane, dir, -start, finish)), "the lane is a short step aside and itself clear")
	steps(arena, 3.2)
	check(march_phase(arena, &"death_march_1") == TimedEventModel.Phase.ACTIVE, "the ranks march")
	steps(arena, 0.3)
	var marchers: Array = march.call("live_marchers")
	var marked := marchers.size() > 0
	for enemy: Node3D in marchers:
		marked = marked and bool(enemy.get("march_active")) and enemy.has_meta(&"death_march")
		marked = marked and (enemy.get("march_velocity") as Vector3).is_equal_approx(dir * schedule.march_speed)
		marked = marked and enemy.get_node_or_null("DeathMarchMark") != null
	check(marked, "distinct marchers walk the march direction (%d)" % marchers.size())
	var snap: Dictionary = march.call("snapshot")
	check(int(snap.spawned) + int(snap.skipped) == points.size() and int(snap.reserved) == 0,
		"every planned rank arrived or was skipped; the reservation is released")
	check(int(director.live_enemy_count()) <= int(director.max_enemies), "the cap holds")
	check(String(arena.hud.get_timed_text()).contains("Death March"), "the objective line follows the march")
	if marchers.is_empty():
		paused = false
		await to_title()
		return
	var walker := marchers[0] as Node3D
	var from := walker.global_position
	paused = false
	for index in range(12):
		await physics_frame
	paused = true
	var moved := walker.global_position - from if is_instance_valid(walker) else Vector3.ZERO
	check(moved.dot(dir) > 0.2 and absf(moved.dot(lateral)) < 0.6, "the ranks move straight along the march (%.2f m)" % moved.dot(dir))
	var target := (march.call("live_marchers") as Array)[0] as Node3D
	var kills: int = arena.kill_count
	kill(target)
	arena.advance_frame(0.05)
	check(int(arena.kill_count) == kills + 1, "a marcher's genuine kill is an ordinary kill")
	kills = arena.kill_count
	steps(arena, 20.0)
	snap = march.call("snapshot")
	check(march_phase(arena, &"death_march_1") == TimedEventModel.Phase.DONE and (march.call("live_marchers") as Array).is_empty(),
		"the march passes and ends")
	check(int(arena.kill_count) == kills and int(snap.retired) >= int(snap.spawned) - 1, "the rest retire without kills")
	check(not bool(director.timeline_hold) and not bool(march.call("is_lane_visible")) and int(march.call("visible_standards")) == 0
		and not String(arena.hud.get_timed_text()).contains("DEATH MARCH"), "hold, lane, standards and banner are cleared")
	# The second march and a boss event cancelling it.
	arena.player.global_position = spot
	arena.elapsed_time = 224.95
	arena.advance_frame(0.1)
	check(march_phase(arena, &"death_march_2") == TimedEventModel.Phase.WARNING, "225 s: the second Death March warns")
	steps(arena, 3.5)
	var running := (march.call("live_marchers") as Array).size()
	arena.bosses.debug_force_event(arena.elapsed_time)
	arena.advance_frame(0.1)
	snap = march.call("snapshot")
	check(running > 0 and (march.call("live_marchers") as Array).is_empty() and march_phase(arena, &"death_march_2") == TimedEventModel.Phase.DONE
		and [&"boss", &"finale"].has(StringName(snap.last_cancel)) and int(director.reserved_slots(&"death_march")) == 0,
		"a boss event cancels the march and retires its ranks")
	paused = false
	await to_title()


# ----------------------------------------------------------------- march15 --

func _test_march15() -> void:
	begin("march15")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 2)
	var model: TimedEventModel = arena.timed_events.model
	check(model.event_ids() == [&"death_march_1", &"death_march_2", &"death_march_3", &"gravekeeper_announce"],
		"three Death Marches and the finale announcement")
	var bosses: Node = arena.bosses
	# The plan's boss times: both midbosses and the 900 s finale.
	var boss_times: Array[float] = [900.0]
	for row: Variant in bosses.schedule.midbosses:
		boss_times.append(float(row.time))
	var plan_ok := boss_times.size() == 3
	for id: StringName in [&"death_march_1", &"death_march_2", &"death_march_3"]:
		var at := model.time_of(id)
		var next_boss := INF
		for boss_at: float in boss_times:
			if boss_at > at:
				next_boss = minf(next_boss, boss_at)
		plan_ok = plan_ok and at + model.schedule.boss_guard_seconds <= next_boss
	check(plan_ok and is_equal_approx(model.time_of(&"death_march_3"), 450.0), "every march starts clear of the midboss plan")
	paused = true
	var first := due_boss(arena, 300.0)
	check(first != null and int(first.get("stage")) == 1, "midboss I rises at 300 s")
	kill(first)
	paused = false
	await frames(1)
	paused = true
	steps(arena, 5.0)
	var march: Node = arena.timed_events.get("death_march")
	var spot := march_spot(march)
	if not spot.is_finite():
		check(false, "a march fits the authored room")
		paused = false
		await to_title()
		return
	arena.player.global_position = spot
	arena.elapsed_time = 449.95
	arena.advance_frame(0.1)
	for index in range(200):
		if march_phase(arena, &"death_march_3") != TimedEventModel.Phase.PENDING:
			break
		arena.advance_frame(0.1)
	check(march_phase(arena, &"death_march_1") == TimedEventModel.Phase.MISSED
		and march_phase(arena, &"death_march_3") == TimedEventModel.Phase.WARNING, "the third march runs after midboss I")
	steps(arena, 3.5)
	var running := (march.call("live_marchers") as Array).size()
	check(running > 0, "its ranks march (%d)" % running)
	var second := due_boss(arena, 600.0)
	var snap: Dictionary = march.call("snapshot")
	check(StringName(snap.last_cancel) == &"boss" and (march.call("live_marchers") as Array).is_empty()
		and march_phase(arena, &"death_march_3") == TimedEventModel.Phase.DONE, "midboss II cancels the march")
	check(second != null and int(second.get("stage")) == 2 and bool(second.call(&"is_escalated")), "the midboss rules are intact")
	check(not bool(arena.director.timeline_hold) and int(arena.director.reserved_slots(&"death_march")) == 0, "nothing is left held")
	check(not bool(arena.victory_secured), "no march changes the win")
	paused = false
	await to_title()


# ------------------------------------------------------------------ desert --

func _test_desert() -> void:
	begin("desert")
	lease(true)
	var desert: Node = await new_arena(&"desert_dunes", 0)
	check(site_of(desert, "CursedSarcophagus") == null and site_of(desert, "SoulAltar") == null
		and site_of(desert, "Catacombs") == null and desert.encounters.size() == 3, "no Necropolis site in the Desert Dunes")
	var five: Node = await new_arena(&"desert_dunes", 1)
	var timed: Node = five.timed_events
	check(timed.get("death_march") == null and timed.get_node_or_null("DeathMarch") == null, "no Death March owner")
	var model: TimedEventModel = timed.model
	check(not model.list_mode and model.event_ids() == [TimedEventModel.EVENT_RING, TimedEventModel.EVENT_OBELISK,
		TimedEventModel.EVENT_VULTURES], "Survive 5 Min keeps its three Desert beats")
	check(int(timed.rng.seed) == SEED * 6151 + 29, "the Desert timeline stream keeps its seeding")
	var fifteen: Node = await new_arena(&"desert_dunes", 2)
	var long_model: TimedEventModel = fifteen.timed_events.model
	var marches := 0
	for event: Dictionary in long_model.events:
		marches += 1 if int(event.kind) == TimedEventEntry.Kind.DEATH_MARCH else 0
	check(long_model.list_mode and long_model.events.size() == 7 and marches == 0
		and long_model.event_ids().has(&"runner_ring_1"), "Survive 15 Min keeps its seven Desert events")
	check(fifteen.timed_events.get("death_march") == null, "and no Death March")
	var desert_map: MapDefinition = load("res://data/maps/desert_dunes.tres")
	check(desert_map.encounters.is_empty() and desert_map.timed_schedule == null and desert_map.timed_schedule_15 == null,
		"the Desert map adds no world encounter or timeline")
	var necropolis_map: MapDefinition = load("res://data/maps/necropolis.tres")
	# The Sarcophagus and the Altar come first, so they keep their spacing
	# priority over the Catacombs entrance in a frame where several are due;
	# the Forgotten King's royal tombs come last (they yield to all three).
	var world_paths: Array[String] = []
	for packed: PackedScene in necropolis_map.encounters:
		world_paths.append(packed.resource_path if packed != null else "")
	check(world_paths == ["res://scenes/encounters/cursed_sarcophagus_encounter.tscn",
		"res://scenes/encounters/soul_altar_encounter.tscn", "res://scenes/encounters/catacombs_encounter.tscn",
		"res://scenes/encounters/forgotten_king_encounter.tscn"]
		and necropolis_map.timed_schedule != null and necropolis_map.timed_schedule_15 != null,
		"the Necropolis map carries its three sites and the royal tombs in order, and its timelines")
	check(desert_map.optional_boss == null and not desert_map.insight_encounters and necropolis_map.insight_encounters
		and necropolis_map.optional_boss != null and necropolis_map.optional_boss.id == &"forgotten_king",
		"only the Necropolis names its own optional boss and Insight encounters")
	await to_title()


# ----------------------------------------------------------------- strings --

func _test_strings() -> void:
	begin("strings")
	for locale: String in ["en", "de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		var missing: Array[String] = []
		for text: String in NEW_TEXTS:
			if translation == null or String(translation.get_message(text)).is_empty():
				missing.append(text)
		check(missing.is_empty(), "%s has every new text (missing: %s)" % [locale, missing])
