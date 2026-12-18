extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATES GAMEPLAY: the six Ultimates through REAL composed arenas (real
# Player input action, real physics frames, real bullets and swings, enemies
# spawned through the arena's SpawnDirector, the Arena's ONE kill pipeline,
# the real HUD and GameProgress under leases). Headless.
#
#   loadout      NONE default and valid, locked / cross-character / corrupt
#                requests resolve to NONE, the dedicated action in a NONE run
#                does nothing, an equipped run shows the HUD line with the live
#                glyph, the loadout is frozen (an unlock mid-run never equips)
#   charge       active combat time only (no enemy, pause: nothing), +0.25 s
#                per regular direct kill, Ultimate/secondary kills and kills
#                while busy never charge, one ready cue
#   sun_lance    activation by the real action, the pistol trigger suppressed,
#                a barrage of 60 volleys x 5 real shots at 2/3 D each, at most
#                40 D per target, identical with and without Split Shot, a
#                wall stops the lances, ends after 5.0 s (Ultimate pixel-art pass)
#   gravity_core moves 2 m/s, pulls normal enemies, elites 25 %, a boss never,
#                at most 16 target hits per tick, walls stop the core
#   crossfire    instant pellet hits beyond the ordinary range and ONE
#                supplemental volley of six crossing layers per regular
#                trigger (never per pellet, never the follow-up), 0.3 D per
#                target and trigger, 12 targets per trigger, the normal salvo
#                unchanged and never doubled, one batched visual (Ultimate pixel-art pass)
#   dragon       at most 3 ignitions per trigger, burn 6 x 0.15 D, one
#                immediate spread generation of 2 inherited 0.075 D burns,
#                replace/renew/refuse, 32 live burns (death bursts: the
#                dedicated ultimate_playtest_rework suite)
#   titan        x2.5 reach and model / x1.35 arc / x1.25 damage, normal-shape
#                semantics kept, titan-only targets ULTIMATE, Soul Harvest
#                only for normal-shape kills, the modifier restores the swing
#   harvest      nine aimed 8 m cutting dashes (0.125 s each, one cue per
#                started dash; Ultimate pixel-art pass), 2 D once per target and dash,
#                Sand Step refused without cooldown during the sequence,
#                activation refused during Sand Step (charge kept), walls,
#                Ultimate-owned protection (never Sand Step protection), no
#                dash_step (Blood Path) emission
#   attribution  Ultimate kills: one kill, one XP shard, no direct-kill credit,
#                no charge, no Powder Mark blast, no Soul Harvest, no spread
#   lifecycle    pause freezes, travel ends effects without hits and keeps the
#                charge progress, the secured finale closes (no same-frame
#                activation), a result closes, Restart/Title free everything
#   economy      CHANGED CONTRACT (meta economy and mastery migration; formerly
#                "mastery"): excluded-provenance targets never qualify time
#                even under real held fire, AFK hits stop qualifying 10 s
#                after the last input, a real lost run keeps its Coins and
#                Skill Points once (RESULT, Restart and Title add nothing;
#                CHANGED CONTRACT Coin Rewards: its Coins are only the
#                physical pickups it collected, kills / time pay none),
#                a real boss-free run unlocks nothing
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "ULTIMATES GAMEPLAY checks=N failures=M sections=11/11".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/ultimates_gameplay.gd
# All four persistence leases first; the real input/locale/audio/progress
# files are compared by SHA-256; autoloads are fetched from /root.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_SECURED := 10
# crossfire: the minimum 17 is NOT lowered below the section's real coverage:
# the window-end proof is split into a real own-clock expiry check and a
# cleanup check, and the ordinary shotgun afterwards is proven by its pellets'
# real flight (18 checks).
const SECTION_MINIMUMS := {"loadout": 21, "charge": 14, "sun_lance": 18, "gravity_core": 22, "crossfire": 17,
	"dragon": 23, "titan": 18, "harvest": 21, "attribution": 11, "lifecycle": 32, "economy": 20}

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var sections_complete := 0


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
	begin_section("loadout")
	await _test_loadout()
	end_section()
	begin_section("charge")
	await _test_charge()
	end_section()
	begin_section("sun_lance")
	await _test_sun_lance()
	end_section()
	begin_section("gravity_core")
	await _test_gravity_core()
	end_section()
	begin_section("crossfire")
	await _test_crossfire()
	end_section()
	begin_section("dragon")
	await _test_dragon_breath()
	end_section()
	begin_section("titan")
	await _test_titan_scythe()
	end_section()
	begin_section("harvest")
	await _test_last_harvest()
	end_section()
	begin_section("attribution")
	await _test_attribution()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("economy")
	await _test_economy_run()
	end_section()
	release_inputs()
	unpin_aim()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("ULTIMATES GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"ultimate", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func fresh_profile() -> void:
	# A new empty lease profile for the next arena (leases nest).
	gp.end_debug_lease()
	gp.begin_debug_lease()


func unlock(ultimate_id: StringName) -> void:
	# CHANGED CONTRACT (skill trees): the boss bridge is retired, so
	# both options use an explicit recorded (retained) grant fixture.
	var profile: ProfileData = gp.get_profile()
	profile.grant_unlock(Catalog.unlock_id(ultimate_id))


func new_arena(character_index: int, ultimate_id: StringName = &"", mode: int = 0) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	session.set_ultimate(character_index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 4141)
	arena.set("upgrade_seed", 4242)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 4343)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0,
		elite: bool = false) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier,
		"xp_reward": xp, "elite": elite}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func pin_aim(arena: Node, direction: Vector3) -> void:
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = direction.normalized()


func unpin_aim() -> void:
	gi._on_keyboard_mouse_activity()


func fire(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "UltimateTestWall"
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


func press_ultimate() -> void:
	# The REAL action: pressed right after the physics_frame signal, i.e.
	# inside a physics step before the Player's _physics_process reads it.
	await physics_frame
	Input.action_press(&"ultimate")
	await physics_frame
	Input.action_release(&"ultimate")
	# physics_frame resumes before the Player callback. Let the input edge
	# finish and clear before observing activation or filling the next charge.
	await physics(2)
	await frames(1)


func activate(arena: Node) -> bool:
	# Fill the ONE charge (model API; the 90 s accrual itself is covered by
	# the charge section and ultimates_models) and press the real action.
	var controller: Node = arena.ultimates
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	var before: int = controller.activations
	await press_ultimate()
	return int(controller.activations) == before + 1


func effect_of(arena: Node) -> RefCounted:
	return (arena.ultimates as Node).effect


func reference(arena: Node) -> float:
	return float((arena.ultimates as Node).reference_damage())


# ------------------------------------------------------------- loadout --

func _test_loadout() -> void:
	fresh_profile()
	var arena: Node = await new_arena(GUNSLINGER, &"sun_lance")
	var controller: Node = arena.ultimates
	check(arena.ultimate_loadout == &"" and not controller.is_equipped(), "a LOCKED request starts the run with NONE")
	check(not bool(arena.hud.ultimate_line.visible) and not bool(arena.hud.ultimate_progress.visible), "NONE shows no HUD line")
	var spawned: int = arena.combat.bullets_spawned
	var requests: int = arena.player.ultimate_requests
	await press_ultimate()
	await physics(2)
	check(int(arena.player.ultimate_requests) == requests + 1, "the dedicated action reaches the Player")
	check(int(controller.rejections.get(&"none_equipped", 0)) == 1 and controller.activations == 0,
		"NONE: the action is refused and nothing activates")
	check(int(arena.combat.bullets_spawned) == spawned and int(arena.flow_state) == FLOW_PLAYING,
		"NONE: the press never fires the weapon or changes the flow")
	check(controller.owned_visuals().is_empty() and arena.hud.get_ultimate_text() == "", "NONE: no visual, no text")
	var cross: Node = await new_arena(GUNSLINGER, &"crossfire")
	check(cross.ultimate_loadout == &"", "a cross-character request resolves to NONE")
	session.selected_ultimates[GUNSLINGER] = 12345
	session.selected_character = GUNSLINGER
	var corrupt: Node = await _arena_without_request(GUNSLINGER)
	check(corrupt.ultimate_loadout == &"", "a corrupt session value resolves to NONE")
	# Equipped: the real rule data of the profile.
	unlock(&"sun_lance")
	var equipped: Node = await new_arena(GUNSLINGER, &"sun_lance")
	var live: Node = equipped.ultimates
	check(equipped.ultimate_loadout == &"sun_lance" and live.is_equipped(), "an unlocked request equips Sun Lance")
	await frames(2)
	check(bool(equipped.hud.ultimate_line.visible) and equipped.hud.get_ultimate_text().begins_with("Sun Lance: 0%"),
		"the HUD shows the charge (%s)" % equipped.hud.get_ultimate_text())
	await press_ultimate()
	check(int(live.rejections.get(&"not_ready", 0)) == 1 and live.activations == 0
		and not live.charge.is_ready(), "an empty charge refuses the action")
	live.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await frames(2)
	var glyphs: Array = equipped.hud.ultimate_line.get_glyphs()
	check(glyphs.size() == 1 and (glyphs[0] as PromptGlyph).action == &"ultimate",
		"READY draws the LIVE glyph of the ultimate action")
	check(equipped.hud.get_ultimate_text().contains("READY"), "the READY line (%s)" % equipped.hud.get_ultimate_text())
	var hint_actions: Array = []
	for entry: Variant in equipped.hud.controls_hint.entries:
		hint_actions.append((entry as Array)[0])
	check(hint_actions.has(&"ultimate"), "the controls hint lists the Ultimate action (%s)" % str(hint_actions))
	# Rebinding is followed by the glyph (keyboard prompt, a remapped key).
	gi._on_keyboard_mouse_activity()
	check(bool(gi.set_binding(&"key", &"ultimate", {"type": "key", "physical": KEY_R})), "rebinding the action")
	await frames(2)
	check(equipped.hud.get_ultimate_text().contains(String(PromptCatalog.key_prompt(KEY_R).label)),
		"the HUD glyph follows the rebinding (%s)" % equipped.hud.get_ultimate_text())
	gi.reset_bindings()
	# The loadout is frozen: an unlock earned mid-run never equips or changes it.
	unlock(&"gravity_core")
	session.set_ultimate(GUNSLINGER, &"gravity_core")
	await physics(3)
	check(equipped.ultimate_loadout == &"sun_lance" and live.loadout == &"sun_lance",
		"a mid-run unlock and a changed request never touch the frozen loadout")
	var next: Node = await new_arena(GUNSLINGER, &"gravity_core")
	check(next.ultimate_loadout == &"gravity_core", "the NEXT run may equip the new option explicitly")
	var reaper: Node = await new_arena(REAPER, &"")
	check(reaper.ultimate_loadout == &"" and not (reaper.ultimates as Node).is_equipped(),
		"NONE is a valid explicit choice")
	check((reaper.ultimates as Node).hud_state().is_empty(), "NONE reports no HUD state")
	# The catalog stores the exact neutral name key; its en.po English is the
	# name (a legacy English literal is never accepted as the key).
	var sun_name := String(Catalog.display_name(&"sun_lance"))
	check(sun_name == "skill.sun_lance" and LocText.is_key(sun_name) and LocText.source(sun_name) == "Sun Lance",
		"catalog name used by the HUD")


func _arena_without_request(character_index: int) -> Node:
	# Like new_arena, but the session request is left as the test set it.
	release_inputs()
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	session.selected_character = character_index
	return arena


# -------------------------------------------------------------- charge --

func _test_charge() -> void:
	fresh_profile()
	unlock(&"sun_lance")
	var arena: Node = await new_arena(GUNSLINGER, &"sun_lance")
	var controller: Node = arena.ultimates
	await physics(30)
	check(controller.charge.time_progress == 0.0 and not controller.is_active_combat(),
		"no living enemy: no active combat time")
	var walker := spawn(arena, TANK, Vector3(12.0, 0.0, 0.0), 50.0)
	await physics(60)
	var after_second: float = controller.charge.time_progress
	check(after_second > 0.9 and after_second < 1.1, "one second with an enemy present charges ~1 s (%.3f)" % after_second)
	arena.toggle_pause()
	await physics(30)
	check(near(controller.charge.time_progress, after_second, 0.0001) and int(arena.flow_state) == FLOW_PAUSED,
		"pause adds nothing")
	arena.toggle_pause()
	await frames(2)
	# A regular DIRECT weapon kill: a real bullet.
	var target := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.0), 1.0, 1)
	pin_aim(arena, Vector3.RIGHT)
	var kill_before: float = controller.charge.kill_progress
	var direct_before: int = arena.direct_weapon_kills
	fire(arena, Vector3.RIGHT)
	await physics(20)
	check(not is_instance_valid(target) or bool(target.get("is_dead")), "the real bullet killed the walker")
	check(near(controller.charge.kill_progress, kill_before + Catalog.KILL_CHARGE_SECONDS),
		"a regular direct kill adds exactly 0.25 s")
	check(int(arena.direct_weapon_kills) == direct_before + 1, "and counts as a direct weapon kill")
	# An Ultimate kill never charges and never counts as direct.
	var victim := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0), 1.0, 1)
	var refused: int = controller.kills_refused
	var kills: int = arena.kill_count
	# x100 enemy-health unit (docs/ARCHITECTURE.md "Enemy health unit x100"): the three lethal
	# fixture hits of this block are x100 (50.0 -> 5000.0) against the 100 HP
	# Walker (was 1 HP), so each stays a genuine kill.
	controller.context.strike(victim, 5000.0, DamageSource.ULTIMATE)
	await physics(2)
	check(int(arena.kill_count) == kills + 1 and int(controller.kills_refused) == refused + 1,
		"an Ultimate kill is one kill but refused for charge")
	check(near(controller.charge.kill_progress, kill_before + Catalog.KILL_CHARGE_SECONDS)
		and int(arena.direct_weapon_kills) == direct_before + 1, "no charge and no direct credit from it")
	# Unattributed damage (hazards, debug take_hit) never charges either.
	var plain := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 1.0, 1)
	plain.call("take_hit", 5000.0)
	await physics(2)
	check(int(controller.kills_refused) == refused + 2, "an unattributed kill is refused")
	# The controller completes the charge in a real step: ONE ready cue.
	var cues: int = controller.ready_cues
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS - controller.charge.progress_seconds() - 0.05)
	await physics(12)
	check(controller.charge.is_ready() and int(controller.ready_cues) == cues + 1, "the last active steps fill it: one ready cue")
	var model_ready_before: int = controller.charge.charges_completed
	await physics(30)
	check(controller.charge.charges_completed == model_ready_before and int(controller.ready_cues) == cues + 1,
		"a ready charge never completes or cues twice")
	# While the effect is busy, nothing charges.
	check(await activate(arena), "activation consumes the charge")
	var busy_kill := spawn(arena, WALKER, Vector3(0.0, 0.0, -4.0), 1.0, 1)
	var refused_busy: int = controller.kills_refused
	busy_kill.call("take_attributed_hit", 5000.0, DamageSource.PROJECTILE)
	await physics(2)
	check(int(controller.kills_refused) == refused_busy + 1 and controller.charge.kill_progress == 0.0
		and controller.charge.time_progress == 0.0, "while the effect runs no time or kill is charged")
	await physics(steps(5.2))
	check(not controller.is_busy() and controller.charge.time_progress > 0.0, "charging resumes after the effect ended")
	if is_instance_valid(walker):
		walker.queue_free()


# ----------------------------------------------------------- sun lance --

func _test_sun_lance() -> void:
	fresh_profile()
	unlock(&"sun_lance")
	var arena: Node = await new_arena(GUNSLINGER, &"sun_lance")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	var tank := spawn(arena, TANK, Vector3(6.0, 0.0, 0.0), 200.0)
	var d := reference(arena)
	# x100 enemy-health unit (absolute damage values): D is ABSOLUTE
	# damage; the x100 base pistol budget is 100 (was 1.0). Every D-relative
	# factor below (2/3 D, 40 D, 60 shots/s) is unchanged.
	check(near(d, 100.0), "D of the base pistol is its whole trigger budget (100)")
	await physics(2)
	check(await activate(arena), "the real action activates Sun Lance")
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): Sun Lance is a barrage of
	# REAL swept shots (12 volleys/s x 5 lances, 2/3 D each), independent of
	# Split Shot, drawn by ONE batched view. The former "beams / 50 ticks /
	# 0.8 D per tick / beams divide the budget" checks are replaced below; the
	# trigger lock, the 5.0 s window, the 40 D ceiling, the freed visual and the
	# wall rule are kept.
	var lance: RefCounted = effect_of(arena)
	check(bool(arena.player.ultimate_attack_locked) and near(float(lance.get("shot_damage")), 40.0 * d / 60.0)
		and near(float(lance.call("shots_per_second")), 60.0), "60 real shots per second at 2/3 D each; the trigger is locked")
	var first_volley := _first_volley_directions(lance)
	var spawned: int = arena.combat.bullets_spawned
	Input.action_press(&"shoot")
	await physics(30)
	Input.action_release(&"shoot")
	check(int(arena.combat.bullets_spawned) == spawned and int(arena.player.attacks_suppressed) > 0,
		"holding Attack fires no extra shot while the barrage runs")
	check(controller.owned_visuals().size() == 1 and int(lance.call("live_shot_count")) > 0,
		"ONE batched view draws every live shot (%d live)" % int(lance.call("live_shot_count")))
	await physics(steps(4.2))
	check(controller.is_busy() and bool(arena.player.ultimate_attack_locked) and controller.owned_visuals().size() == 1,
		"the barrage still runs ~4.75 s after activation (the old 2.5 s end is gone)")
	await physics(steps(0.9))
	check(not controller.is_busy() and not bool(arena.player.ultimate_attack_locked), "the barrage ends after 5.0 s")
	check(int(lance.get("volleys_emitted")) == 60 and int(lance.get("shots_fired")) == 300,
		"exactly 60 volleys and 300 shots (%d / %d)" % [int(lance.get("volleys_emitted")), int(lance.get("shots_fired"))])
	check(int(lance.get("volleys_dropped")) == 0 and int(lance.get("shots_refused")) == 0 and int(lance.get("max_volleys_step")) == 1
		and int(lance.get("max_live_seen")) <= 48, "no catch-up, drop or refusal at the normal step rate (max %d live shots)"
		% int(lance.get("max_live_seen")))
	check(near(health_lost(tank), 40.0 * d, 0.001) and int(lance.get("budget_capped")) > 0,
		"the target took exactly the 40 D ceiling (%.3f); further hits were refused by the ledger" % health_lost(tank))
	check(controller.owned_visuals().is_empty(), "the barrage's visuals are gone")
	# Split Shot: the barrage is INDEPENDENT of it (same geometry, count, rate).
	fresh_profile()
	unlock(&"sun_lance")
	var split: Node = await new_arena(GUNSLINGER, &"sun_lance")
	pin_aim(split, Vector3.RIGHT)
	var ranks := 0
	for index in range(4):
		if bool(split.player.apply_upgrade(&"split_shot")):
			ranks += 1
	var stats: WeaponStats = split.player.get_stats()
	check(ranks > 0 and stats.projectile_count > 1, "Split Shot adds projectiles (%d)" % stats.projectile_count)
	var split_tank := spawn(split, TANK, Vector3(5.0, 0.0, 0.0), 400.0)
	var split_d := reference(split)
	check(near(split_d, stats.damage * float(stats.projectile_count)), "D is the TOTAL split budget, not per pellet")
	await physics(2)
	check(await activate(split), "Split Shot barrage activates")
	var split_lance: RefCounted = effect_of(split)
	var split_volley := _first_volley_directions(split_lance)
	var same_fan := first_volley.size() == 5 and split_volley.size() == 5
	for index in range(mini(first_volley.size(), split_volley.size())):
		same_fan = same_fan and (first_volley[index] as Vector3).is_equal_approx(split_volley[index] as Vector3) \
			and (first_volley[index] as Vector3).is_equal_approx(Vector3.RIGHT.rotated(Vector3.UP,
				deg_to_rad(Catalog.sun_lance_angle(0, index))))
	check(same_fan and near(float(split_lance.get("shot_damage")), 40.0 * split_d / 60.0),
		"Split max emits the identical first volley as Split 0 (5 lances on the catalog fan); the shot damage is 2/3 D, never x count")
	await physics(steps(5.1))
	check(int(split_lance.get("volleys_emitted")) == 60 and int(split_lance.get("shots_fired")) == 300
		and health_lost(split_tank) <= 40.0 * split_d + 0.001,
		"Split max: the same 60 volleys / 300 shots, and a target never takes more than 40 D (%.3f)" % health_lost(split_tank))
	# Walls stop the beam.
	fresh_profile()
	unlock(&"sun_lance")
	var walled: Node = await new_arena(GUNSLINGER, &"sun_lance")
	pin_aim(walled, Vector3.RIGHT)
	var hero: Node3D = walled.player
	add_wall(walled, hero.global_position + Vector3(3.0, 1.0, 0.0), Vector3(0.5, 3.0, 6.0))
	var hidden := spawn(walled, TANK, Vector3(6.0, 0.0, 0.0), 50.0)
	await physics(3)
	check(await activate(walled), "walled lance activates")
	await physics(steps(5.1))
	check(near(health_lost(hidden), 0.0) and int(effect_of(walled).get("walls_clipped")) > 0,
		"a wall stops the lances: nothing behind it is hit")


func _line_reaches(arena: Node, from: Vector3, to: Vector3, reach: float) -> bool:
	# true when a recorded line end lies at least `reach` from its start, or
	# exactly on the first WORLD collider of that line (an independent ray).
	var span := to - from
	if span.length() >= reach - 0.01:
		return true
	if span.length() < 0.001:
		return false
	var query := PhysicsRayQueryParameters3D.create(from, from + span.normalized() * maxf(reach, span.length() + 1.0), 1)
	var hit := (arena.player as Node3D).get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and (hit["position"] as Vector3).distance_to(to) <= 0.05


func _first_volley_directions(lance: RefCounted) -> Array:
	# The directions of the live shots of volley 0, ordered by lance index.
	var by_lance := {}
	for record: Dictionary in lance.call("shot_records"):
		if int(record["volley"]) == 0:
			by_lance[int(record["lance"])] = record["direction"]
	var result: Array = []
	for index in range(5):
		if by_lance.has(index):
			result.append(by_lance[index])
	return result


# --------------------------------------------------------- gravity core --

func _test_gravity_core() -> void:
	fresh_profile()
	unlock(&"gravity_core")
	var arena: Node = await new_arena(GUNSLINGER, &"gravity_core")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	var normal := spawn(arena, TANK, Vector3(3.5, 0.0, 2.6), 200.0)
	var elite := spawn(arena, TANK, Vector3(3.5, 0.0, -2.6), 200.0, 0, true)
	var boss_like := spawn(arena, TANK, Vector3(1.2, 0.0, 3.0), 200.0)
	# A body in the "bosses" group stands for the bosses' displacement rule.
	boss_like.add_to_group(&"bosses")
	await physics(3)
	var start_normal := normal.global_position
	var start_elite := elite.global_position
	var start_boss := boss_like.global_position
	check(await activate(arena), "Gravity Core activates")
	var core: RefCounted = effect_of(arena)
	var origin: Vector3 = core.get("core_position")
	await physics(steps(2.0))
	var travelled: float = core.get("travelled")
	check(travelled > 3.5 and travelled < 4.5, "the core moves ~2 m/s (%.2f m in 2 s)" % travelled)
	var core_now: Vector3 = core.get("core_position")
	check(core_now.x > origin.x and absf(core_now.z - origin.z) < 0.01, "it moves along the aim")
	var moved_normal := Vector2(normal.global_position.x - start_normal.x, normal.global_position.z - start_normal.z).length()
	var moved_elite := Vector2(elite.global_position.x - start_elite.x, elite.global_position.z - start_elite.z).length()
	check(moved_normal > 0.5, "a normal enemy is pulled (%.2f m)" % moved_normal)
	check(moved_elite > 0.0 and moved_elite <= 0.25 * 3.0 * 2.0 + 0.1 and moved_elite < moved_normal,
		"an elite is pulled at 25 %% (%.2f m in 2 s; normal %.2f m)" % [moved_elite, moved_normal])
	check(boss_like.global_position.distance_to(start_boss) < 0.01 and int(boss_like.get("ultimate_pulls_received")) == 0,
		"a boss is never displaced")
	check(float(boss_like.call("receive_ultimate_pull", Vector3(3.0, 0.0, 0.0))) == 0.0, "the enemy itself refuses a boss pull")
	check(int(core.get("tick_hits")) > 0 and int(core.get("max_tick_hits")) <= 16, "ticks damage at most 16 targets")
	check(health_lost(normal) > 0.0, "the pulled enemy takes tick damage")
	await physics(steps(5.2))
	check(not controller.is_busy() and controller.owned_visuals().is_empty(), "the core ends after 7 s and its visuals are freed")
	check(int(core.get("ticks_done")) == 28, "exactly 28 ticks (%d)" % int(core.get("ticks_done")))
	# Target budget: 30 enemies inside the radius -> 16 hits per tick.
	fresh_profile()
	unlock(&"gravity_core")
	var crowd: Node = await new_arena(GUNSLINGER, &"gravity_core")
	pin_aim(crowd, Vector3.RIGHT)
	for index in range(30):
		var angle := TAU * float(index) / 30.0
		spawn(crowd, TANK, Vector3(1.2, 0.0, 0.0) + Vector3(cos(angle), 0.0, sin(angle)) * 2.6, 200.0)
	await physics(3)
	check(await activate(crowd), "crowd core activates")
	await physics(steps(1.0))
	check(int(effect_of(crowd).get("max_tick_hits")) == 16, "a dense crowd takes exactly 16 hits per tick")
	var crowd_core: RefCounted = effect_of(crowd)
	var pull_ids: Array = crowd_core.call("pull_targets")
	var pulled: Node3D = instance_from_id(int(pull_ids[0])) as Node3D
	crowd_core.call("_pull", 1.0 / float(Engine.physics_ticks_per_second))
	check(not (pulled.get("ultimate_pull_velocity") as Vector3).is_zero_approx(),
		"an owned target has a pending pull before cancellation")
	pulled.global_position += Vector3(40.0, 0.0, 0.0)
	crowd_core.call("_tick", crowd.ultimates.context)
	check(not (crowd_core.call("pull_targets") as Array).has(pulled.get_instance_id()),
		"the next tick has replaced that target before its motion was consumed")
	crowd_core.call("cancel", crowd.ultimates.context)
	check((pulled.get("ultimate_pull_velocity") as Vector3).is_zero_approx(),
		"cancellation revokes a pending offer before the next motion step")
	# Reviewer follow-up: the actor can skip a whole physics step after an
	# offer. A subsequent target-list replacement must revoke it NEXT step,
	# even before the effect is cancelled.
	pulled.set_physics_process(false)
	pulled.global_position = crowd.player.global_position + Vector3(1.2, 0.0, 0.8)
	await physics(2)
	crowd.ultimates.charge.add_active_time(Catalog.CHARGE_SECONDS)
	check(crowd.ultimates.request_activation(), "restart the real core for the skipped-motion case")
	crowd_core.call("_tick", crowd.ultimates.context)
	crowd_core.call("_pull", 1.0 / float(Engine.physics_ticks_per_second))
	check(not (pulled.get("ultimate_pull_velocity") as Vector3).is_zero_approx(),
		"the physics-paused actor really holds an unconsumed pull")
	pulled.global_position += Vector3(40.0, 0.0, 0.0)
	crowd_core.call("_tick", crowd.ultimates.context)
	crowd_core.call("_pull", 1.0 / float(Engine.physics_ticks_per_second))
	check(not (crowd_core.call("pull_targets") as Array).has(pulled.get_instance_id())
		and (pulled.get("ultimate_pull_velocity") as Vector3).is_zero_approx(),
		"the next step revokes a stale offer even if its actor never moved")
	crowd.ultimates.cancel_for_travel()
	pulled.set_physics_process(true)
	# A wall stops the core.
	fresh_profile()
	unlock(&"gravity_core")
	var walled: Node = await new_arena(GUNSLINGER, &"gravity_core")
	pin_aim(walled, Vector3.RIGHT)
	var walled_hero: Node3D = walled.player
	add_wall(walled, walled_hero.global_position + Vector3(3.0, 1.0, 0.0), Vector3(0.5, 3.0, 6.0))
	await physics(3)
	check(await activate(walled), "walled core activates")
	await physics(steps(2.0))
	var blocked_core: RefCounted = effect_of(walled)
	check(bool(blocked_core.get("blocked")) and (blocked_core.get("core_position") as Vector3).x < walled_hero.global_position.x + 3.0,
		"the wall stops the core")
	check(int(blocked_core.get("queries_issued")) > 0 and int(blocked_core.get("max_tick_hits")) <= 16,
		"the core used bounded world/enemy queries")


# ------------------------------------------------------------ crossfire --

func _test_crossfire() -> void:
	fresh_profile()
	unlock(&"crossfire")
	var arena: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): the travelling carrier /
	# branch lattice (one carrier, 8 emissions, 72 live records, 16 m) is
	# replaced by INSTANT hits without a weapon range: the pellets resolve at
	# once (PROJECTILE) and one supplemental hitscan volley of six crossing
	# layers (ULTIMATE) follows every regular trigger. Kept: one supplemental
	# volley per regular trigger, 0.3 D per target, 12 targets / 3.6 D per
	# trigger, no follow-up volley, the unchanged normal salvo, one batched
	# visual and a clean window end.
	# Crossfire impact-cluster contract (user-specified, no perpendicular ladder):
	# the crossing lines form ONE impact cluster around the REAL aimed hit.
	# `ahead` stands 17 m out on the aim (beyond the pellets' ordinary ~9 m);
	# `near_side` stands ON the cluster's 90-degree line 5.4 m beside the impact,
	# between two pellet rays (the shotgun fans 5 pellets over 50 degrees);
	# `side` (17 m to the side) and `between` lie far outside every cluster line.
	# Everything stays inside the cactus-free home tile (|x|, |z| < 18 m).
	var ahead := spawn(arena, TANK, Vector3(17.0, 0.0, 0.0), 200.0)
	var impact_x := 17.0 - float(ahead.call("get_body_radius"))
	var side := spawn(arena, TANK, Vector3(5.0, 0.0, -17.0), 200.0)
	var near_side := spawn(arena, WALKER, Vector3(impact_x, 0.0, -5.4), 200.0)
	var between := spawn(arena, WALKER, Vector3(12.0, 0.0, 9.0), 200.0)
	var d := reference(arena)
	# x100 enemy-health unit (absolute damage values): the x100 base
	# shotgun budget is 5 pellets x 100 = 500 (was 5.0). The 0.3 D / 3.6 D
	# factors and the d / pellets split below are unchanged.
	check(near(d, 500.0), "D of the base shotgun is its TOTAL trigger budget (500)")
	await physics(2)
	check(await activate(arena), "Crossfire activates")
	var cross: RefCounted = effect_of(arena)
	check(near(float(cross.get("hit_damage")), 0.3 * d) and near(float(cross.call("trigger_budget")), 3.6 * d),
		"0.3 D per supplemental hit, at most 3.6 D per trigger")
	var spawned: int = arena.combat.bullets_spawned
	var direct_before: int = arena.combat.direct_hits
	fire(arena, Vector3.RIGHT)
	# Everything below is read in the SAME call that fired: nothing flew.
	var pellets: int = int(arena.combat.bullets_spawned) - spawned
	check(pellets == int((arena.player.get_stats() as WeaponStats).projectile_count), "the normal salvo is unchanged (%d pellets)" % pellets)
	check(health_lost(ahead) > 0.0 and int(cross.get("pellets_resolved")) == pellets,
		"IMMEDIATE forward hit 17 m away, in the firing call itself (%.3f; %d pellets resolved)" % [health_lost(ahead),
		int(cross.get("pellets_resolved"))])
	check(near(health_lost(ahead), d / float(pellets), 0.001) and int(arena.combat.direct_hits) == direct_before + 1,
		"exactly ONE pellet's normal PROJECTILE damage: never doubled as flying pellet AND hitscan (%.3f)" % health_lost(ahead))
	check(near(health_lost(near_side), 0.3 * d, 0.001) and near(health_lost(side), 0.0) and near(health_lost(between), 0.0),
		"the cluster's cross line hit the body beside the impact (%.3f); bodies far from the impact are untouched" % health_lost(near_side))
	check(int(cross.get("triggers_seen")) == 1 and int(cross.get("volleys_resolved")) == 1 and int(cross.get("layers_emitted")) == 6
		and int(cross.get("cross_hits")) == 1 and int(cross.get("primary_hits")) == 1,
		"ONE impact cluster of six crossing lines per trigger, formed on the aimed hit")
	var impact: Dictionary = cross.call("last_impact")
	var layers: Array = cross.call("last_layers")
	var centred := layers.size() == 6 and bool(impact.get("primary", false)) \
		and absf((impact["point"] as Vector3).x - (arena.player.global_position.x + impact_x)) < 0.1
	for layer: Dictionary in layers:
		var centre: Vector3 = layer["centre"]
		var half_span := (layer["to"] as Vector3).distance_to(layer["from"] as Vector3) * 0.5
		centred = centred and Vector2(centre.x - (impact["point"] as Vector3).x, centre.z - (impact["point"] as Vector3).z).length() <= 1.0001 \
			and absf(half_span - 6.0) < 0.001
	check(centred, "six finite 12 m lines centred within 1 m of the REAL impact on the aimed body (no screen-wide ladder)")
	var after_fire := [health_lost(ahead), health_lost(side), health_lost(near_side)]
	await physics(steps(1.0))
	check(near(health_lost(ahead), float(after_fire[0])) and near(health_lost(side), float(after_fire[1]))
		and near(health_lost(near_side), float(after_fire[2])) and int(arena.bullets.get_child_count()) == 0,
		"nothing arrives later: no pellet is still flying and no hit is delayed")
	# A Double Blast follow-up never adds a supplemental volley.
	var payload := AttackPayload.from_stats(arena.player.get_stats())
	var follow := payload.make_follow_up(0.6)
	cross.call("on_trigger", arena.player.global_position + Vector3.UP * 0.9, Vector3.RIGHT, follow, controller.context)
	check(int(cross.get("follow_ups_ignored")) == 1 and int(cross.get("volleys_resolved")) == 1, "a follow-up volley adds no supplemental volley")
	# A paused (blocked) attempt adds nothing either.
	arena.toggle_pause()
	cross.call("on_trigger", arena.player.global_position + Vector3.UP * 0.9, Vector3.RIGHT, AttackPayload.from_stats(arena.player.get_stats()),
		controller.context)
	check(int(cross.get("triggers_seen")) == 1, "a trigger notice outside live play resolves nothing")
	arena.toggle_pause()
	await frames(2)
	# The per-trigger cap (12 x 0.3 D) is staged with 15 cluster bodies in
	# tests/regression/g_revision1.gd; here: a second trigger stays inside it.
	var hits_before: int = cross.get("cross_hits")
	fire(arena, Vector3.RIGHT)
	check(int(cross.get("cross_hits")) - hits_before <= 12 and int(cross.get("max_group_hits")) <= 12
		and int(cross.get("volleys_resolved")) == 2, "a second trigger: one more cluster, inside the 12 x 0.3 D budget")
	check(controller.owned_visuals().size() == 1 and int(controller.pixel_fx.transient_count()) <= 160,
		"ONE batched view, however many tracers and sparks are live")
	# WINDOW EXPIRY by the effect's OWN clock (3 steps left). A physics_frame
	# signal is emitted BEFORE that step's nodes process, so N awaited signals
	# cover only N - 1 controller steps: the old fixed `physics(3)` sampled the
	# window with one step still to run. Instead the real `remaining` is read
	# between steps until the effect itself finishes (bounded), and the step
	# before must still have been live with at most one step left (no early
	# end, no cancel: finish() ran exactly once, cancels unchanged).
	cross.set("remaining", 0.05)
	var completions_before: int = cross.get("completions")
	var cancels_before: int = cross.get("cancels")
	var last_live_remaining := -1.0
	var waited := 0
	while bool(cross.get("active")) and waited < steps(0.05) + 3:
		last_live_remaining = float(cross.get("remaining"))
		await physics(1)
		waited += 1
	var step_seconds := 1.0 / float(Engine.physics_ticks_per_second)
	check(not bool(cross.get("active")) and int(cross.get("completions")) == completions_before + 1
		and int(cross.get("cancels")) == cancels_before and last_live_remaining > 0.0 and last_live_remaining <= step_seconds + 0.0001,
		"the window really expires on its own clock: live with %.4f s left one step earlier, then finish() (no cancel)" % last_live_remaining)
	check(not controller.is_busy() and controller.owned_visuals().is_empty() and int(controller.pixel_fx.transient_count()) == 0
		and int(cross.call("pending_count")) == 0 and (cross.call("last_layers") as Array).is_empty(),
		"the window end removes every tracer and cluster line and holds nothing, without damage")
	var seen_before: int = cross.get("triggers_seen")
	var resolved_before: int = cross.get("pellets_resolved")
	var far_before := health_lost(ahead)
	fire(arena, Vector3.RIGHT)
	var shooter: Vector3 = arena.player.global_position
	check(int(cross.get("triggers_seen")) == seen_before and int(cross.get("pellets_resolved")) == resolved_before
		and int(arena.bullets.get_child_count()) == pellets and near(health_lost(ahead), far_before),
		"after the window the shotgun is ordinary again: nothing resolves instantly, nothing hits, no volley (%d live pellets)"
		% int(arena.bullets.get_child_count()))
	# 6 signals = 5 processed steps: ~2.7 m of real flight at 32 m/s.
	await physics(6)
	var flown := 0
	for bullet: Node in arena.bullets.get_children():
		var at := (bullet as Node3D).global_position
		if Vector2(at.x - shooter.x, at.z - shooter.z).length() > 1.5 and at.x > shooter.x and (bullet as Node3D).is_physics_processing():
			flown += 1
	check(flown == pellets and near(health_lost(ahead), far_before),
		"... its REAL pellets fly (%d of %d moved > 1.5 m downrange under their own physics) and the target 17 m out is untouched meanwhile"
		% [flown, pellets])


# ---------------------------------------------------------- dragon breath --

func _test_dragon_breath() -> void:
	fresh_profile()
	unlock(&"dragon_breath")
	var arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	var targets: Array[Node3D] = []
	for z in [-0.9, 0.0, 0.9]:
		for x in [2.5, 3.3]:
			targets.append(spawn(arena, TANK, Vector3(x, 0.0, z), 300.0))
	var d := reference(arena)
	await physics(3)
	check(await activate(arena), "Dragon Breath activates")
	var dragon: RefCounted = effect_of(arena)
	check(near(float(dragon.get("primary_tick")), 0.15 * d) and near(float(dragon.get("inherited_tick")), 0.075 * d),
		"burn ticks 0.15 D and inherited 0.075 D")
	fire(arena, Vector3.RIGHT)
	await physics(4)
	var ignited: int = dragon.get("ignitions")
	check(int(dragon.get("triggers_tracked")) == 1, "one trigger tracked")
	var primaries := 0
	for target in targets:
		var record: Dictionary = dragon.call("burn_of", target)
		if not record.is_empty() and not bool(record.inherited):
			primaries += 1
	check(primaries >= 1 and primaries <= 3, "at most three primary ignitions per trigger (%d)" % primaries)
	check(int(dragon.get("spreads_queued")) == primaries, "one spread per NEW primary burn")
	await physics(4)
	check(int(dragon.get("spread_applied")) <= 2 * primaries, "each spread reaches at most two neighbours")
	check(ignited >= primaries, "ignitions counted")
	await physics(steps(3.3))
	var primary_damage := 0.0
	var burned := 0
	for target in targets:
		var taken: float = target.get("burn_damage_taken")
		if taken > 0.0:
			burned += 1
		primary_damage = maxf(primary_damage, taken)
	check(near(primary_damage, 6.0 * 0.15 * d, 0.001), "a primary burn deals 6 ticks of 0.15 D (%.3f)" % primary_damage)
	check(burned >= primaries, "burns ticked on the ignited targets")
	check(int(dragon.call("burn_count")) <= 32, "never more than 32 burns")
	# Replace / renew / refuse and one generation only (model with real enemies).
	var a := targets[0]
	var b := targets[1]
	dragon.set("active", true)
	check(int(dragon.call("apply_burn", a, 0.15 * d, false, controller.context)) == 1, "a new primary burn")
	check(int(dragon.call("apply_burn", a, 0.15 * d, false, controller.context)) == 2, "an equal burn only renews")
	check(int(dragon.call("apply_burn", a, 0.075 * d, true, controller.context)) == 0, "a weaker inherited burn is refused")
	check(int(dragon.call("apply_burn", b, 0.075 * d, true, controller.context)) == 1
		and int(dragon.call("apply_burn", b, 0.15 * d, false, controller.context)) == 3, "a stronger burn replaces")
	var queued_before: int = dragon.get("spreads_queued")
	dragon.call("apply_burn", targets[2], 0.075 * d, true, controller.context)
	check(int(dragon.get("spreads_queued")) == queued_before, "inherited burns never queue a spread")
	# 32 live burns at most.
	var many: Array[Node3D] = []
	for index in range(40):
		many.append(spawn(arena, TANK, Vector3(-6.0 - float(index % 8) * 1.1, 0.0, -4.0 + floorf(float(index) / 8.0) * 1.1), 300.0))
	await physics(2)
	for enemy in many:
		dragon.call("apply_burn", enemy, 0.15 * d, false, controller.context)
	check(int(dragon.call("burn_count")) == 32 and int(dragon.get("burns_overflowed")) > 0, "burns cap at 32")
	# CHANGED CONTRACT (Ultimate pixel-art pass): the body flames are batched atlas quads of
	# ONE view instead of one mesh node per burn; one flame RECORD per live
	# burn is still asserted.
	check((dragon.call("flame_records") as Array).size() == 32 and controller.owned_visuals().size() <= 1,
		"one flame record per live burn, all in one batched view")
	# A burn kill is ULTIMATE_BURN: one kill, no direct credit.
	var weak := spawn(arena, WALKER, Vector3(0.0, 0.0, 5.0), 1.0, 1)
	await physics(2)
	var direct_before: int = arena.direct_weapon_kills
	var kills_before: int = arena.kill_count
	dragon.call("_drop", many[0].get_instance_id())
	# x100 enemy-health unit (absolute damage values): the burn tick is
	# absolute damage. The weak Walker (x1.0) now has 100 HP, so the lethal tick
	# is 500 (was 5.0 on 1 HP; the same 5x overkill). With 5.0 the Walker
	# survived, its burn stayed live in the slot freed by _drop above, and the
	# 32-burn cap then refused the boss burn below. The kill must be REAL: no
	# fake kill, no pool clearing.
	dragon.call("apply_burn", weak, 500.0, false, controller.context)
	await physics(steps(0.6))
	check((not is_instance_valid(weak) or bool(weak.get("is_dead"))) and int(arena.kill_count) == kills_before + 1,
		"a burn kill is one kill")
	check(int(arena.direct_weapon_kills) == direct_before, "a burn kill is never a direct weapon kill")
	# A real boss's HIDDEN phase is immune. Freeze only its own FSM so the
	# arena's active-time clock can prove burn expiry without a delayed hit.
	var buried: Node3D = spawn(arena, "res://data/enemies/dune_abomination.tres", Vector3(10.0, 0.0, 0.0), 100.0)
	buried.set_physics_process(false)
	buried.set("state", 1) # APPROACH: targetable for initial application.
	check(int(dragon.call("apply_burn", buried, 0.15 * d, false, controller.context)) == 1,
		"a real targetable boss can acquire a burn")
	buried.set("state", 6) # HIDDEN: real can_take_damage() refuses.
	var buried_health: float = buried.get("health")
	check(not bool(buried.call("can_take_damage")), "the boss is actually immune underground")
	await physics(steps(3.2))
	check((dragon.call("burn_of", buried) as Dictionary).is_empty()
		and near(float(buried.get("health")), buried_health), "the immune burn expires without damage")
	buried.set("state", 1)
	await physics(steps(0.6))
	check(near(float(buried.get("health")), buried_health), "emerging cannot replay expired burn ticks")
	dragon.set("active", false)


# ---------------------------------------------------------- titan scythe --

func _test_titan_scythe() -> void:
	fresh_profile()
	unlock(&"titan_scythe")
	var arena: Node = await new_arena(REAPER, &"titan_scythe")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	var stats: WeaponStats = arena.player.get_stats()
	var inner := spawn(arena, TANK, Vector3(2.0, 0.0, 0.0), 300.0)
	var outer := spawn(arena, TANK, Vector3(stats.melee_reach + 1.4, 0.0, 0.0), 300.0)
	var flank := spawn(arena, TANK, Vector3(cos(deg_to_rad(75.0)) * 2.0, 0.0, sin(deg_to_rad(75.0)) * 2.0), 300.0)
	# Between the OLD x1.8 and the NEW x2.5 reach, and beyond x2.5.
	var long_reach := spawn(arena, TANK, Vector3(stats.melee_reach * 2.2, 0.0, 0.0), 300.0)
	var beyond := spawn(arena, TANK, Vector3(stats.melee_reach * 2.5 + 1.6, 0.0, 0.0), 300.0)
	await physics(3)
	# Normal swing first: only the inner target is in reach/arc.
	fire(arena, Vector3.RIGHT)
	var base_hit := health_lost(inner)
	check(base_hit > 0.0 and near(health_lost(outer), 0.0) and near(health_lost(flank), 0.0),
		"a normal swing reaches only the normal shape")
	await physics(steps(0.8))
	for target in [inner, outer, flank, long_reach, beyond]:
		target.set("knockback_velocity", Vector3.ZERO)
	inner.global_position = arena.player.global_position + Vector3(2.0, 0.0, 0.0)
	outer.global_position = arena.player.global_position + Vector3(stats.melee_reach + 1.4, 0.0, 0.0)
	flank.global_position = arena.player.global_position + Vector3(cos(deg_to_rad(75.0)) * 2.0, 0.0, sin(deg_to_rad(75.0)) * 2.0)
	long_reach.global_position = arena.player.global_position + Vector3(stats.melee_reach * 2.2, 0.0, 0.0)
	beyond.global_position = arena.player.global_position + Vector3(stats.melee_reach * 2.5 + 1.6, 0.0, 0.0)
	await physics(2)
	check(await activate(arena), "Titan Scythe activates")
	var modifier: Dictionary = arena.player.ultimate_melee_modifier
	check(near(float(modifier.get("reach_mult", 0.0)), 2.5) and near(float(modifier.get("arc_mult", 0.0)), 1.35)
		and near(float(modifier.get("damage_mult", 0.0)), 1.25), "the swing modifier is x2.5 / x1.35 / x1.25")
	check(near(float(arena.player.weapon_mesh.scale.x), 2.5), "the visible scythe is scaled x2.5 (same as the reach)")
	var inner_before := health_lost(inner)
	var bonus_before: int = arena.combat.titan_bonus_hits
	var only_before: int = arena.combat.titan_only_hits
	arena.player.harvest_ready = false
	fire(arena, Vector3.RIGHT)
	check(near(health_lost(inner) - inner_before, base_hit * 1.25, 0.001), "the normal-shape target takes x1.25")
	check(int(arena.combat.titan_bonus_hits) == bonus_before + 1, "its amplified share is a separate ULTIMATE hit")
	check(near(health_lost(outer), base_hit * 1.25, 0.001) and near(health_lost(flank), base_hit * 1.25, 0.001),
		"the enlarged reach and arc really hit (x1.25 as ULTIMATE)")
	check(near(health_lost(long_reach), base_hit * 1.25, 0.001), "a target between x1.8 and x2.5 reach is now hit (%.3f)" % health_lost(long_reach))
	check(near(health_lost(beyond), 0.0), "nothing beyond the x2.5 reach is hit")
	check(int(arena.combat.titan_only_hits) == only_before + 3, "three titan-only targets")
	var payload := AttackPayload.from_stats(stats)
	payload.reach = stats.melee_reach
	payload.arc_degrees = 120.0
	arena.player.call("_apply_titan_modifier", payload)
	check(near(payload.titan_reach, stats.melee_reach * 2.5) and near(payload.titan_arc, 162.0), "reach x2.5, arc 120 -> 162")
	payload.arc_degrees = 250.0
	arena.player.call("_apply_titan_modifier", payload)
	check(near(payload.titan_arc, 300.0), "the arc is capped at 300 degrees")
	payload.is_whirlwind = true
	arena.player.call("_apply_titan_modifier", payload)
	check(near(payload.titan_arc, 360.0), "a Whirlwind stays a full circle")
	# Soul Harvest counts only normal-shape (MELEE) kills.
	await physics(steps(0.8))
	var soul_before: int = arena.combat.soul_kills_reported
	var far_walker := spawn(arena, WALKER, Vector3(stats.melee_reach + 1.2, 0.0, 0.0), 1.0, 1)
	await physics(2)
	fire(arena, Vector3.RIGHT)
	await physics(2)
	check(bool(far_walker.get("is_dead")) and int(far_walker.get("death_cause")) == DamageSource.ULTIMATE,
		"a titan-only kill is an ULTIMATE kill")
	check(int(arena.combat.soul_kills_reported) == soul_before, "it never counts for Soul Harvest")
	await physics(steps(0.8))
	var near_walker := spawn(arena, WALKER, Vector3(1.5, 0.0, 0.0), 1.0, 1)
	await physics(2)
	fire(arena, Vector3.RIGHT)
	await physics(2)
	check(int(near_walker.get("death_cause")) == DamageSource.MELEE and int(arena.combat.soul_kills_reported) == soul_before + 1,
		"a normal-shape kill stays a MELEE kill (Soul Harvest counts it)")
	# End: the next swing is normal again (time-lapse after 1 s of real time).
	var titan: RefCounted = effect_of(arena)
	var left: float = titan.get("remaining")
	await physics(steps(1.0))
	check(near(left - float(titan.get("remaining")), 1.0, 0.05), "the window counts active time")
	titan.set("remaining", 0.02)
	await physics(3)
	check(not controller.is_busy() and (arena.player.ultimate_melee_modifier as Dictionary).is_empty()
		and near(float(arena.player.weapon_mesh.scale.x), 1.0), "the end restores the normal scythe")


# ---------------------------------------------------------- last harvest --

var _dash_steps_seen := 0


func _count_dash_step(_id: int, _from: Vector3, _to: Vector3) -> void:
	_dash_steps_seen += 1


func _test_last_harvest() -> void:
	fresh_profile()
	unlock(&"last_harvest")
	var arena: Node = await new_arena(REAPER, &"last_harvest")
	var controller: Node = arena.ultimates
	var player: Node3D = arena.player
	pin_aim(arena, Vector3.RIGHT)
	var first := spawn(arena, TANK, Vector3(2.0, 0.0, 0.0), 300.0)
	var second := spawn(arena, TANK, Vector3(3.0, 0.0, 0.4), 300.0)
	var d := reference(arena)
	player.connect(&"dash_step", _count_dash_step)
	_dash_steps_seen = 0
	await physics(3)
	var start := player.global_position
	check(await activate(arena), "Last Harvest activates")
	check(bool(player.ultimate_motion_locked) and bool(player.call("is_ultimate_dashing")), "the first dash runs under the lock")
	check(not bool(player.call("is_contact_protected")), "a cutting dash never fakes SAND STEP contact protection")
	check(bool(player.call("is_ultimate_protected")) and (player.call("ultimate_protection_owners") as Array).has(&"ultimate_last_harvest"),
		"the sequence holds its OWN Ultimate protection (playtest rework)")
	check(bool(player.call("phases_enemy_bodies")), "it phases through enemy bodies")
	var cooldown: float = player.dash_cooldown_remaining
	var refused: int = player.sand_steps_refused_by_lock
	check(not bool(player.call("request_dash", Vector3.LEFT)) and near(float(player.dash_cooldown_remaining), cooldown)
		and int(player.sand_steps_refused_by_lock) == refused + 1, "Sand Step is refused without spending its cooldown")
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): NINE dashes of 0.125 s
	# (64 m/s) instead of three of 0.25 s; the waits below follow the new
	# timing and one cue per started dash is asserted. Kept: 8 m per dash,
	# 2 D per target and dash, the gap, the lock, the protection and the
	# immediate release of the trails.
	await physics(steps(0.2))
	var first_leg := Vector2(player.global_position.x - start.x, player.global_position.z - start.z).length()
	check(first_leg > 7.6 and first_leg < 8.2 and not bool(player.call("is_ultimate_dashing")),
		"the first dash covered ~8 m within 0.2 s (64 m/s; %.2f m)" % first_leg)
	check(near(health_lost(first), 2.0 * d, 0.001) and near(health_lost(second), 2.0 * d, 0.001),
		"each target on the lane took 2 D once")
	check(bool(player.call("is_ultimate_protected")), "still protected in the first aim gap")
	pin_aim(arena, Vector3.LEFT)
	await physics(steps(0.3))
	var harvest: RefCounted = effect_of(arena)
	check(int(harvest.get("dashes_started")) == 2, "the second dash started after the gap")
	await physics(steps(4.0))
	check(int(harvest.get("dashes_started")) == 9 and int(harvest.get("dash_cues")) == 9 and not controller.is_busy(),
		"nine dashes (one cue per started dash), then the sequence ends (%d dashes, %d cues)" % [int(harvest.get("dashes_started")),
		int(harvest.get("dash_cues"))])
	check(controller.owned_visuals().is_empty(), "natural completion releases the owned cutting trails immediately")
	check(not bool(player.ultimate_motion_locked) and not bool(player.call("is_ultimate_dashing")), "the lock is released")
	check(not bool(player.call("is_ultimate_protected")) and int(harvest.get("protection_releases")) == 1,
		"natural completion releases the Ultimate protection exactly once")
	check(near(health_lost(first), 4.0 * d, 0.001) and near(health_lost(second), 4.0 * d, 0.001),
		"the re-aimed second dash cut both targets once more (2 D per target and dash; the later dashes went past)")
	check(_dash_steps_seen == 0, "no Sand Step dash_step (Blood Path) during the cutting dashes")
	check(int(harvest.get("max_hits_in_dash")) <= 24, "at most 24 targets per dash")
	# Activation is refused during Sand Step (the charge stays).
	player.dash_cooldown_remaining = 0.0
	check(bool(player.call("request_dash", Vector3.RIGHT)), "Sand Step starts")
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await press_ultimate()
	check(int(controller.rejections.get(&"sand_step_active", 0)) == 1 and controller.charge.is_ready(),
		"Last Harvest is refused during Sand Step; the charge is kept")
	check(not bool(player.call("is_ultimate_protected")), "a refused activation grants no protection")
	await physics(steps(0.4))
	# A wall stops a cutting dash.
	pin_aim(arena, Vector3.FORWARD)
	var wall_x := player.global_position + Vector3(0.0, 1.0, -2.0)
	add_wall(arena, wall_x, Vector3(6.0, 3.0, 0.5))
	await physics(3)
	var before_wall := player.global_position
	await press_ultimate()
	await physics(steps(0.3))
	check(player.global_position.z > wall_x.z and before_wall.distance_to(player.global_position) < 2.0,
		"the wall stops the dash (moved %.2f m)" % before_wall.distance_to(player.global_position))
	player.disconnect(&"dash_step", _count_dash_step)
	(effect_of(arena) as RefCounted).call("cancel", controller.context)


# ----------------------------------------------------------- attribution --

func _test_attribution() -> void:
	fresh_profile()
	unlock(&"sun_lance")
	var arena: Node = await new_arena(GUNSLINGER, &"sun_lance")
	var controller: Node = arena.ultimates
	check(bool(arena.player.apply_upgrade(&"powder_mark")), "Powder Mark for the attribution check")
	pin_aim(arena, Vector3.RIGHT)
	var marked := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 2.0, 3)
	await physics(2)
	for index in range(3):
		fire(arena, Vector3.RIGHT)
		await physics(12)
	var marks: RefCounted = arena.combat.powder_marks
	var was_marked: bool = marks.call("is_marked", marked)
	check(was_marked, "three real triggers marked the target")
	var kills_before: int = arena.kill_count
	var runtime_before: int = arena.progress_run.runtime_kills
	var direct_before: int = arena.direct_weapon_kills
	var procs_before: int = arena.combat.death_procs_handled
	var blasts_before: int = marks.get("explosions_queued")
	var consumed_before: int = marks.get("marks_consumed_without_blast")
	# x100 enemy-health unit: overkills are x100 like enemy HP (Tank x2 =
	# 1200 HP; 999.0 -> 99900.0, Walker 100 HP; 99.0 -> 9900.0 below), so the
	# FIRST strike kills and the repeated one really reaches a corpse.
	controller.context.strike(marked, 99900.0, DamageSource.ULTIMATE)
	var cause: int = marked.get("death_cause")
	await physics(3)
	check(cause == DamageSource.ULTIMATE, "the killing kind is ULTIMATE")
	check(int(arena.kill_count) == kills_before + 1 and int(arena.progress_run.runtime_kills) == runtime_before + 1,
		"exactly one kill through the ONE pipeline")
	check(int(arena.combat.death_procs_handled) == procs_before + 1, "death procs claimed once")
	check(int(arena.direct_weapon_kills) == direct_before, "no direct weapon kill credit")
	check(int(marks.get("explosions_queued")) == blasts_before and int(marks.get("marks_consumed_without_blast")) == consumed_before + 1,
		"a marked target killed by an Ultimate loses its mark without a blast")
	check(DamageSource.is_secondary(DamageSource.ULTIMATE) and DamageSource.is_secondary(DamageSource.ULTIMATE_BURN),
		"both Ultimate kinds are secondary")
	for kind in [DamageSource.ULTIMATE, DamageSource.ULTIMATE_BURN]:
		check(not DamageSource.counts_for_soul_harvest(kind) and not DamageSource.may_spread_bleed(kind)
			and not DamageSource.may_detonate_mark(kind) and not DamageSource.is_direct_weapon(kind) and not DamageSource.is_bleed(kind),
			"kind %d never procs Soul Harvest, spread, marks, direct credit or counts as bleed" % kind)
	# An XP shard of the kill exists exactly once (the pipeline's shard drop).
	var dropped := spawn(arena, WALKER, Vector3(-3.0, 0.0, 0.0), 1.0, 7)
	await physics(2)
	var dropped_before: int = arena.shards.model.dropped_total
	controller.context.strike(dropped, 9900.0, DamageSource.ULTIMATE)
	controller.context.strike(dropped, 9900.0, DamageSource.ULTIMATE)
	await physics(2)
	check(int(arena.shards.model.dropped_total) == dropped_before + 7 and int(arena.kill_count) == kills_before + 2,
		"the Ultimate kill dropped its 7 XP exactly once (a repeated strike on the corpse adds nothing)")


# ------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	fresh_profile()
	unlock(&"gravity_core")
	var arena: Node = await new_arena(GUNSLINGER, &"gravity_core")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	spawn(arena, TANK, Vector3(10.0, 0.0, 0.0), 50.0)
	await physics(2)
	check(await activate(arena), "an effect to freeze")
	var core: RefCounted = effect_of(arena)
	await physics(10)
	arena.toggle_pause()
	var frozen: float = core.get("remaining")
	await physics(30)
	check(near(float(core.get("remaining")), frozen) and controller.is_busy(), "pause freezes the effect")
	arena.toggle_pause()
	await frames(2)
	# A paused choice (UPGRADE, a real level-up) freezes it too.
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE and paused, "a real level-up choice is open")
	var during_choice: float = core.get("remaining")
	await physics(20)
	check(near(float(core.get("remaining")), during_choice), "a level-up choice freezes the effect")
	var activations_before: int = controller.activations
	await press_ultimate()
	check(int(controller.activations) == activations_before, "no activation behind a choice")
	var offer: Array[StringName] = arena.level_ups.current_offer
	check(not offer.is_empty(), "the choice has an offer")
	arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING and controller.is_busy(), "the effect resumes after the choice")
	# Travel ends the effect without hits; the reached charge stays.
	controller.charge.add_active_time(30.0)
	var progress: float = controller.charge.progress_seconds()
	var hits: int = controller.context.hits_dealt
	var visuals: Array = controller.owned_visuals()
	check(not visuals.is_empty(), "core visuals before travel")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	await frames(8)
	check(not controller.is_busy() and int(controller.travel_cancels) == 1, "travel ended the effect")
	check(int(controller.context.hits_dealt) == hits, "no hit or catch-up event from the cancellation")
	check(near(controller.charge.progress_seconds(), progress), "the reached charge progress is kept (no refund, no gift)")
	# CHANGED CONTRACT (Ultimate pixel-art pass): the presentation is ONE persistent batched
	# view owned by the controller (not nodes under the effect root that travel
	# frees); after the cancellation it must be EMPTY and no longer listed.
	var fx: Node = controller.pixel_fx
	fx.call("refresh")
	check(controller.owned_visuals().is_empty() and not bool(fx.call("has_content")) and int(fx.get("drawn_instances")) == 0,
		"the effect's visuals are gone")
	# Last Harvest cancelled by travel releases the dash lock.
	fresh_profile()
	unlock(&"last_harvest")
	var reaper: Node = await new_arena(REAPER, &"last_harvest")
	pin_aim(reaper, Vector3.RIGHT)
	check(await activate(reaper), "a cutting sequence to cancel")
	reaper.travel.debug_enabled = true
	reaper.travel.debug_travel_now(true)
	await frames(8)
	check(not bool(reaper.player.ultimate_motion_locked) and not bool(reaper.player.call("is_ultimate_dashing")),
		"travel releases the motion lock and stops the dash")
	check(not bool(reaper.player.call("is_ultimate_protected")), "travel releases the Ultimate protection")
	# The secured finale closes the controller in the SAME frame.
	fresh_profile()
	unlock(&"sun_lance")
	var timed: Node = await new_arena(GUNSLINGER, &"sun_lance", 1)
	var timed_controller: Node = timed.ultimates
	pin_aim(timed, Vector3.RIGHT)
	spawn(timed, TANK, Vector3(6.0, 0.0, 0.0), 300.0)
	await physics(2)
	check(await activate(timed), "a lance burning at the finale")
	check(bool(timed.mode_policy.secured_finale), "Timed Survival uses the secured finale")
	timed.call("_secure_victory")
	check(timed_controller.closed and not timed_controller.is_busy() and not bool(timed.player.ultimate_attack_locked),
		"the secured victory ends the effect at once")
	timed_controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	check(not timed_controller.request_activation() and int(timed_controller.rejections.get(&"closed", 0)) == 1,
		"no activation in the same frame after securing")
	await frames(3)
	check(int(timed.flow_state) == FLOW_SECURED, "the run is SECURED")
	await press_ultimate()
	check(timed_controller.activations == 1 and timed_controller.hud_state().get("closed", false) == true,
		"no activation in SECURED")
	# A result closes it as well.
	fresh_profile()
	unlock(&"crossfire")
	var lost: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	pin_aim(lost, Vector3.RIGHT)
	check(await activate(lost), "a crossfire window at the result")
	lost.finish_run(false, &"hit")
	await frames(6)
	var lost_controller: Node = lost.ultimates
	check(int(lost.flow_state) == FLOW_RESULT and lost_controller.closed and not lost_controller.is_busy(), "the result closes the Ultimate")
	check(not bool(lost.hud.ultimate_line.visible), "the HUD line is hidden under the result")
	# Restart / Title free the controller, its effect and every visual.
	fresh_profile()
	unlock(&"dragon_breath")
	var dragon_arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	pin_aim(dragon_arena, Vector3.RIGHT)
	for x in [2.5, 3.2]:
		spawn(dragon_arena, TANK, Vector3(x, 0.0, 0.0), 300.0)
	await physics(2)
	check(await activate(dragon_arena), "burns before Restart")
	fire(dragon_arena, Vector3.RIGHT)
	await physics(4)
	var old_controller: Node = dragon_arena.ultimates
	var old_visuals: Array = old_controller.owned_visuals()
	check(not old_visuals.is_empty(), "live flame markers before Restart")
	dragon_arena.toggle_pause()
	dragon_arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != dragon_arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	var all_freed := true
	for node in old_visuals:
		if is_instance_valid(node):
			all_freed = false
	check(all_freed, "every old Ultimate visual was freed")
	check(fresh.ultimate_loadout == &"dragon_breath" and not (fresh.ultimates as Node).charge.is_ready()
		and (fresh.ultimates as Node).charge.progress_seconds() == 0.0, "Restart keeps the choice, charge starts at zero")
	fresh.toggle_pause()
	fresh.leave_paused_run(false)
	await frames(8)
	check(current_scene.scene_file_path.ends_with("title_screen.tscn"), "Title reached")
	check(_ultimate_nodes(root) == 0, "no Ultimate visual node survives in the tree after Title")


func _ultimate_nodes(node: Node) -> int:
	# Every live node carrying an Ultimate visual tag (bounded tree walk).
	var count := 0
	if node.has_meta(&"ultimate_effect") and not node.is_queued_for_deletion():
		count += 1
	for child in node.get_children():
		count += _ultimate_nodes(child)
	return count


# --------------------------------------------------------------- economy --

func _held_fire(_arena: Node, steps_held: int) -> void:
	# REAL held attack input (the shoot action held down; no fresh key-down
	# per shot), released afterwards.
	Input.action_press(&"shoot")
	await physics(steps_held)
	Input.action_release(&"shoot")
	await physics(1)


func _test_economy_run() -> void:
	fresh_profile()
	var excluded_arena: Node = await new_arena(GUNSLINGER, &"")
	pin_aim(excluded_arena, Vector3.RIGHT)
	var excluded: Node3D = spawn(excluded_arena, TANK, Vector3(4.0, 0.0, 0.0), 100.0)
	# A non-regular spawn provenance (what a summoner would stamp at spawn).
	excluded.set_meta(DamageSource.PROVENANCE_META, DamageSource.PROVENANCE_SUMMONED)
	await physics(2)
	await _held_fire(excluded_arena, 30)
	check(health_lost(excluded) > 0.0 and int(excluded_arena.combat.direct_hits) > 0,
		"real held fire hit the excluded summoned target")
	check(int(excluded_arena.player.input_activity_steps) > 0, "a held trigger is real gameplay input")
	check(int(excluded_arena.combat.qualifying_direct_hits) == 0
		and float(excluded_arena.ultimates.activity.qualified_seconds) == 0.0,
		"summoned hits cannot refresh the qualified window, even under real input")
	excluded.set_meta(DamageSource.PROVENANCE_META, DamageSource.PROVENANCE_REGULAR)
	excluded.add_to_group(&"summoned_enemies")
	await _held_fire(excluded_arena, 30)
	check(int(excluded_arena.combat.qualifying_direct_hits) == 0, "group-tagged summoned enemies are excluded too")
	excluded.remove_from_group(&"summoned_enemies")
	excluded.add_to_group(&"debug_enemies")
	await _held_fire(excluded_arena, 30)
	check(int(excluded_arena.combat.qualifying_direct_hits) == 0, "debug-only target hits never qualify time")
	excluded.remove_from_group(&"debug_enemies")
	await _held_fire(excluded_arena, 30)
	check(int(excluded_arena.combat.qualifying_direct_hits) > 0
		and float(excluded_arena.ultimates.activity.qualified_seconds) > 0.0,
		"the same regular target qualifies under real held fire once exclusion is removed")
	# AFK: direct hits WITHOUT any input (scripted attacks) stop qualifying at
	# most 10 active seconds after the last real input.
	for second in range(13):
		fire(excluded_arena, Vector3.RIGHT)
		await physics(steps(1.0))
	var afk_seconds := float(excluded_arena.ultimates.activity.qualified_seconds)
	fire(excluded_arena, Vector3.RIGHT)
	await physics(steps(2.0))
	check(not excluded_arena.ultimates.activity.is_qualifying()
		and is_equal_approx(float(excluded_arena.ultimates.activity.qualified_seconds), afk_seconds),
		"AFK hits keep landing but qualify nothing 10 s after the last input")
	fresh_profile()
	var arena: Node = await new_arena(SCATTERGUNNER, &"")
	pin_aim(arena, Vector3.RIGHT)
	for index in range(5):
		spawn(arena, WALKER, Vector3(3.0, 0.0, -1.0 + float(index) * 0.5), 1.0, 1)
	# A distant living enemy keeps the combat ACTIVE after the walkers fell.
	spawn(arena, TANK, Vector3(-12.0, 0.0, 0.0), 50.0)
	await physics(2)
	await _held_fire(arena, 20)
	var kills: int = arena.progress_run.economy_kills
	check(kills >= 1, "real pellets made eligible regular kills (%d)" % kills)
	var wallet: Dictionary = gp.get_wallet_view(&"scattergunner")
	# CHANGED CONTRACT (Coin Rewards): kills pay no automatic Coins; the wallet
	# holds exactly the physical pickups this run actually collected.
	check(int(wallet.coins) == int(arena.coins.coins_credited)
		and int(arena.progress_run.economy_receipt.get("coins", 0)) == int(wallet.coins)
		and int(gp.get_profile().economy.units(&"scattergunner")) > 0,
		"the kills settle Skill Point units at once; Coins only from collected pickups (%d)" % int(wallet.coins))
	check(int(arena.ultimates.activity.direct_hit_steps) >= 1, "the activity clock saw the direct hits")
	await physics(steps(2.1))
	var qualified: int = arena.progress_run.qualified_seconds
	check(qualified >= 2, "active seconds after a direct hit and real input qualify (%d)" % qualified)
	arena.finish_run(false, &"hit")
	await frames(6)
	var coins: int = int(gp.get_wallet_view(&"scattergunner").coins)
	var units := kills * 12 + qualified * 10
	# CHANGED CONTRACT (Coin Rewards): no kill / time Coins; only collected
	# pickups (20 each) are in the wallet, never re-paid by the result.
	check(coins == int(arena.coins.coins_credited) and coins % 20 == 0,
		"the LOST run keeps its collected Coins only; the result reconciles without double award (%d)" % coins)
	check(int(gp.get_wallet_view(&"scattergunner").points) == floori(float(units) / 1800.0)
		and int(gp.get_profile().economy.units(&"scattergunner")) == units % 1800,
		"Skill Point units of the run are exact (12 per kill, 10 per second)")
	check(int(gp.get_wallet_view(&"gunslinger").points) == 0 and int(gp.get_wallet_view(&"desert_reaper").points) == 0
		and int(gp.get_profile().economy.units(&"gunslinger")) == 0, "only the played character earned Skill Points")
	var economy: Dictionary = arena.get_result_details().economy
	check(int(economy.coins) == coins and int(economy.coins_total) == coins and bool(economy.eligible),
		"the result screen shows the credited run receipt")
	arena.toggle_pause()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(int(gp.get_wallet_view(&"scattergunner").coins) == coins, "Title adds nothing")
	var again: Node = await new_arena(SCATTERGUNNER, &"")
	again.toggle_pause()
	again.leave_paused_run(true)
	await frames(8)
	check(int(gp.get_wallet_view(&"scattergunner").coins) == coins, "Restart adds nothing")
	check(not bool(gp.is_ultimate_unlocked(&"crossfire")), "a run without a boss victory unlocks nothing")
	check(session.get_ultimate(SCATTERGUNNER) == &"", "no option was equipped automatically")
	check(int(gp.get_profile().get_counter(&"scheduled_bosses_defeated")) == 0, "no boss fact was invented")
	current_scene.toggle_pause()
	paused = false
