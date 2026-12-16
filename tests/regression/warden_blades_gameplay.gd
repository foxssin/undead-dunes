extends SceneTree

# ---------------------------------------------------------------------------
# WARDEN BLADES GAMEPLAY (docs/ARCHITECTURE.md "Passives"): the equipped passive
# in REAL composed arenas (the shipped arena scene, real controllers, real
# enemies, real physics). Headless; import the project in the editor
# first.
#
#   equip       a genuinely bought + equipped Warden Blades composes ONE
#               PassiveController effect for every character; no loadout =
#               no effect; the run's loadout is frozen at its start; the card
#               joins the pool only when equipped
#   cuts        visible blade sweeps cut touching enemies for exactly 50 per
#               hit (x100 unit; Walker 100 HP: two cuts), the shared 0.6 s lockout, kills
#               through the ONE kill pipeline (kill count, PASSIVE death
#               cause), no direct weapon hit / qualified-time counter, the
#               same damage for all three characters (a maxed Weapon Damage
#               tree changes nothing), small knockback through the enemy
#   walls       a wall between the player and the enemy blocks every cut
#   ranks       rank I reaches 3.4 m, rank II has three blades at exactly 100/3,
#               rank III pulses after 12 confirmed hits, at most 8 targets,
#               at least 4 s apart, charge capped at 12, no damage
#   lifecycle   pause and a level-up choice freeze the blades without
#               catch-up; travel resets the transient state and the blades
#               return; a result closes them; Restart composes a fresh one
#               (old freed, no duplicates); Title leaves nothing behind
#   density     exactly 300 real crowded enemies (this arena's director cap is
#               raised explicitly to the 300 research candidate and restored;
#               the shipped 240 cap is asserted unchanged), 96 SATURATED
#               persistent static targets on the blade circle (all must be
#               cut: candidate paging, no permanent starvation, bounded
#               exclusion, freed bodies pruned) and a 240-enemy walled
#               cistern-density pocket: one shape query per step, at most 64
#               candidates, at most 16 hits per step, bounded ledger / rays /
#               cues, measured microseconds per advance (DENSITY lines)
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a
# section below its minimum fails. Summary: "WARDEN BLADES GAMEPLAY checks=N
# failures=M sections=K/6"; exit 1 on any failure.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/warden_blades_gameplay.gd
# All four persistence leases; in-memory profile stores; real files compared
# by SHA-256.
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/warden_blades_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const StaticTarget := preload("res://tests/fixtures/warden_static_target.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const CARD := &"warden_blades"
const SECTION_MINIMUMS := {"equip": 14, "cuts": 18, "walls": 4, "ranks": 14, "lifecycle": 18, "density": 16}
# Generous per-advance ceilings (microseconds) that still catch a full scan
# per blade or a quadratic blow-up; the measured numbers are printed.
const DENSITY_AVERAGE_LIMIT_USEC := 6000
const DENSITY_PEAK_LIMIT_USEC := 30000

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
	begin_section("equip")
	await _test_equip()
	end_section()
	begin_section("cuts")
	await _test_cuts()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("ranks")
	await _test_ranks()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("density")
	await _test_density()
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
	print("WARDEN BLADES GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func fresh_profile(equip_for: Array = [], extra: Callable = Callable()) -> bool:
	# A new in-memory lease. Warden Blades is bought the GENUINE way (Reaper SP:
	# Walking Speed 1 + 6) and equipped for each character in `equip_for`.
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	var ok := true
	if not equip_for.is_empty():
		ok = bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok)
		for character_id: Variant in equip_for:
			ok = ok and bool(gp.equip_passive(StringName(character_id), 0, Rules.ID).ok)
	if extra.is_valid():
		extra.call()
	return ok


func new_arena(character_index: int, mode: int = 0) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 5151)
	arena.set("upgrade_seed", 5252)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 5353)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("passives") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "WardenTestWall"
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


func warden_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).warden if arena != null and arena.get("passives") != null else null


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func rank_up(arena: Node, count: int) -> bool:
	var ok := true
	for index in range(count):
		ok = ok and bool(arena.player.upgrades.apply(CARD))
	return ok


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	check(fresh_profile(CHARACTER_IDS), "Warden Blades bought with 7 Reaper SP and equipped for all three characters")
	for index in range(CHARACTER_IDS.size()):
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: the arena composed" % CHARACTER_IDS[index]):
			return
		var controller: Node = arena.passives
		check(controller.has_passive(Rules.ID) and warden_of(arena) != null, "%s: ONE Warden effect is composed" % CHARACTER_IDS[index])
		check(arena.meta_build.equipped_passives() == [Rules.ID], "%s: the frozen build holds the loadout" % CHARACTER_IDS[index])
		check(arena.player.upgrades.has_passive(Rules.ID) and arena.player.upgrades.get_eligible_ids().has(CARD),
			"%s: the improvement card joins the pool" % CHARACTER_IDS[index])
		check(arena.player.upgrades.get_selected_count() == 0, "%s: equipping takes no build slot" % CHARACTER_IDS[index])
		await physics(6)
		check(int((controller.warden_view as Node).shown_blades) == 2, "%s: two visible blades" % CHARACTER_IDS[index])
	# The run's loadout is frozen: unequipping during the run changes nothing.
	var frozen: Node = await new_arena(GUNSLINGER)
	var run_controller: Node = frozen.passives
	var edit: Dictionary = gp.equip_passive(&"gunslinger", 0, &"")
	check(not bool(edit.ok) and StringName(edit.reason) == &"run_active", "the profile refuses loadout edits during a run")
	check(run_controller.has_passive(Rules.ID), "the running build keeps its passive")
	# No loadout: no effect, no card.
	fresh_profile()
	var plain: Node = await new_arena(SCATTERGUNNER)
	check(warden_of(plain) == null and not (plain.passives as Node).is_equipped(), "no loadout: no effect")
	check(not plain.player.upgrades.get_eligible_ids().has(CARD)
		and plain.player.upgrades.check_rank_up(CARD) == UpgradeState.REASON_NOT_IN_POOL, "no loadout: the card is never offered")
	check((plain.passives as Node).get_child_count() == 0, "no loadout: no view node")
	# Owned but not equipped: still no effect.
	fresh_profile([], func() -> void:
		gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed")
		gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades"))
	var unequipped: Node = await new_arena(REAPER)
	check(warden_of(unequipped) == null, "owned but not equipped: nothing is equipped automatically")


# ------------------------------------------------------------------- cuts --

func _measure_cuts(character_index: int, seconds: float) -> Dictionary:
	var arena: Node = await new_arena(character_index)
	if arena == null:
		return {}
	var tank := spawn(arena, TANK, Vector3(Rules.BASE_RADIUS, 0.0, 0.0), 1000.0)
	var warden := warden_of(arena)
	var last := -1.0
	var min_gap := INF
	var key := tank.get_instance_id()
	for index in range(steps(seconds)):
		await physics_frame
		var now := float(warden.last_cut(key))
		if now > -1.0e8 and now != last:
			if last > -1.0e8 and last >= 0.0:
				min_gap = minf(min_gap, now - last)
			last = now
	return {"arena": arena, "tank": tank, "lost": health_lost(tank), "confirmed": int(warden.hits_confirmed),
		"min_gap": min_gap, "lockout_skips": int(warden.lockout_skips), "knockbacks": int(warden.knockbacks_offered),
		"direct": int(arena.combat.direct_hits), "qualifying": int(arena.combat.qualifying_direct_hits)}


func _test_cuts() -> void:
	fresh_profile(CHARACTER_IDS, func() -> void:
		# The Gunslinger maxes Weapon Damage: the passive must not scale.
		for rank in range(3):
			gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage"))
	var per_hit: Array[float] = []
	for index in range(CHARACTER_IDS.size()):
		var result: Dictionary = await _measure_cuts(index, 3.0)
		if not require(not result.is_empty(), "%s: the cut arena composed" % CHARACTER_IDS[index]):
			return
		var confirmed := int(result.confirmed)
		check(confirmed >= 2, "%s: the blades cut a touching enemy repeatedly (%d)" % [CHARACTER_IDS[index], confirmed])
		# x100 enemy-health unit (absolute damage values): every absolute
		# Warden damage in this file is x100: base cut 0.5 -> 50, Walker left
		# 0.5 -> 50 HP (of 100), rank II cut 1/3 -> 100/3 (exact float quotient,
		# never a rounded 33.33). Cut counts, the 0.6 s lockout, reaches, the
		# rank III pulse rules and the fairness comparison are unchanged.
		check(is_equal_approx(float(result.lost), 50.0 * float(confirmed)),
			"%s: every accepted cut deals exactly 50 (%.3f lost / %d)" % [CHARACTER_IDS[index], float(result.lost), confirmed])
		check(float(result.min_gap) >= Rules.HIT_COOLDOWN - 0.0001,
			"%s: the same enemy is never cut twice within 0.6 s (min gap %.3f)" % [CHARACTER_IDS[index], float(result.min_gap)])
		check(int(result.direct) == 0 and int(result.qualifying) == 0,
			"%s: cuts are never direct weapon hits / qualified-time activity" % CHARACTER_IDS[index])
		per_hit.append(float(result.lost) / maxf(1.0, float(confirmed)))
	check(per_hit.size() == 3 and is_equal_approx(per_hit[0], per_hit[1]) and is_equal_approx(per_hit[1], per_hit[2]),
		"identical damage for all three characters (a maxed Weapon Damage tree changes nothing)")
	# A Walker (100 HP, x100 unit) dies on the second cut through the ONE kill pipeline.
	var arena: Node = await new_arena(REAPER)
	var walker := spawn(arena, WALKER, Vector3(Rules.BASE_RADIUS, 0.0, 0.0))
	var warden := warden_of(arena)
	var kills_before: int = int(arena.kill_count)
	var first_hit_health := -1.0
	for index in range(steps(4.0)):
		await physics_frame
		if first_hit_health < 0.0 and int(warden.hits_confirmed) == 1 and is_instance_valid(walker):
			first_hit_health = float(walker.get("health"))
		if int(warden.kills) > 0:
			break
	# x100 enemy-health unit: 100 HP - one 50 cut = 50 HP left.
	check(is_equal_approx(first_hit_health, 50.0), "a Walker survives the first cut with 50 HP (float health)")
	check(int(warden.kills) == 1 and int(arena.kill_count) == kills_before + 1, "the second cut kills: one kill in the run count")
	check(not is_instance_valid(walker) or (bool(walker.get("is_dead")) and int(walker.get("death_cause")) == DamageSource.PASSIVE),
		"the death is attributed to PASSIVE")
	check(int(warden.knockbacks_offered) >= 1, "a surviving enemy gets the small knockback through Enemy.apply_knockback")
	check(int(warden.sfx_requests) <= int(ceilf(float(warden.clock) / Rules.HIT_SFX_COOLDOWN)) + 1,
		"the hit cue respects its shared cooldown")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the wall arena composed"):
		return
	var hero: Node3D = arena.player
	add_wall(arena, hero.global_position + Vector3(0.75, 0.9, 0.0), Vector3(0.12, 1.8, 3.0))
	await physics(2)
	var tank := spawn(arena, TANK, Vector3(Rules.BASE_RADIUS, 0.0, 0.0), 1000.0)
	var warden := warden_of(arena)
	await physics(steps(3.0))
	check(int(warden.blocked_by_walls) >= 1, "the wall blocked cut attempts (%d)" % int(warden.blocked_by_walls))
	check(is_equal_approx(health_lost(tank), 0.0), "no damage through the wall")
	var open_tank := spawn(arena, TANK, Vector3(-Rules.BASE_RADIUS, 0.0, 0.0), 1000.0)
	await physics(steps(3.0))
	check(health_lost(open_tank) > 0.0, "an enemy on the open side is still cut")
	check(is_equal_approx(health_lost(tank), 0.0), "the walled enemy stays untouched")


# ------------------------------------------------------------------ ranks --

func _test_ranks() -> void:
	fresh_profile([&"scattergunner"])
	var arena: Node = await new_arena(SCATTERGUNNER)
	if not require(arena != null, "the rank arena composed"):
		return
	var warden := warden_of(arena)
	# Contact reach = orbit + blade half width (0.32) + the enemy's body radius.
	# For the Tank: base 3.1 + 0.32 + r, rank I 3.4 + 0.32 + r. Its centre sits
	# between both reaches, so only rank I can cut it.
	# CHANGED CONTRACT (passive formation): the outer ring moved out by 1.7 m
	# (1.4 / 1.7 -> 3.1 / 3.4), so the fixture Tank moved out by the same 1.7 m
	# (2.55 -> 4.25); the margins to both reaches are unchanged.
	var far := spawn(arena, TANK, Vector3(4.25, 0.0, 0.0), 1000.0)
	var far_radius := float(far.call("get_body_radius"))
	var far_distance := Vector2(far.global_position.x - arena.player.global_position.x,
		far.global_position.z - arena.player.global_position.z).length()
	check(far_distance > Rules.BASE_RADIUS + Rules.BLADE_RADIUS + far_radius
		and far_distance < Rules.RANK_ONE_RADIUS + Rules.BLADE_RADIUS + far_radius,
		"the fixture Tank (r %.2f) at %.2f m lies between the base and the rank I reach" % [far_radius, far_distance])
	await physics(steps(2.6))
	check(is_equal_approx(health_lost(far), 0.0), "base form: the Tank beyond the 3.1 m orbit's reach is never cut")
	check(rank_up(arena, 1) and int(arena.passives.passive_rank(Rules.ID)) == 1, "rank I chosen (one build slot)")
	await physics(steps(2.6))
	check(health_lost(far) > 0.0, "rank I: the 3.4 m orbit reaches it")
	check(rank_up(arena, 1), "rank II chosen")
	await physics(4)
	check(int((arena.passives.warden_view as Node).shown_blades) == 3, "rank II: three visible blades")
	var tank := spawn(arena, TANK, Vector3(0.0, 0.0, Rules.RANK_ONE_RADIUS), 1000.0)
	var before := int(warden.hits_confirmed)
	var dealt_before := float(warden.damage_dealt)
	await physics(steps(3.0))
	var hits := int(warden.hits_confirmed) - before
	# x100 enemy-health unit: rank II cut 1/3 -> 100/3 (exact quotient).
	check(hits >= 2 and is_equal_approx((float(warden.damage_dealt) - dealt_before) / float(maxi(1, hits)), 100.0 / 3.0),
		"rank II: each cut deals exactly 100/3 (%d cuts)" % hits)
	check(arena.player.upgrades.get_selected_count() == 1, "ranks II/III take no further slot")
	# Rank III: a ring of tanks feeds confirmed hits.
	check(rank_up(arena, 1) and Rules.has_pulse(int(arena.passives.passive_rank(Rules.ID))), "rank III chosen")
	var targets: Array[Node3D] = [far, tank]
	for index in range(10):
		var angle := TAU * float(index) / 10.0
		targets.append(spawn(arena, TANK, Vector3(cos(angle), 0.0, sin(angle)) * Rules.RANK_ONE_RADIUS, 1000.0))
	var pulse_clocks: Array[float] = []
	var max_charge := 0
	var hits_before_pulses := int(warden.hits_confirmed)
	for index in range(steps(10.0)):
		await physics_frame
		max_charge = maxi(max_charge, int(warden.charge))
		if pulse_clocks.size() < int(warden.pulses):
			pulse_clocks.append(float(warden.clock))
	check(pulse_clocks.size() >= 2, "rank III pulses repeatedly (%d)" % pulse_clocks.size())
	var spaced := true
	for index in range(pulse_clocks.size() - 1):
		spaced = spaced and pulse_clocks[index + 1] - pulse_clocks[index] >= Rules.PULSE_COOLDOWN - 0.0001
	check(spaced, "pulses are at least 4 s apart")
	check(max_charge <= Rules.PULSE_HITS, "the charge is capped at 12 during the cooldown (max %d)" % max_charge)
	check(int(warden.max_pulse_targets) <= Rules.PULSE_TARGETS and int(warden.max_pulse_targets) >= 1,
		"a pulse pushes at most 8 targets (%d)" % int(warden.max_pulse_targets))
	check(int(warden.hits_confirmed) - hits_before_pulses >= Rules.PULSE_HITS, "the pulses were earned by confirmed hits")
	# Nothing else damages these targets (no attack input), so their total
	# health loss equals the confirmed cut damage: the pulse adds none.
	var total_lost := 0.0
	for target in targets:
		if target != null and is_instance_valid(target):
			total_lost += health_lost(target)
	check(is_equal_approx(total_lost, float(warden.damage_dealt)),
		"the pulse adds no damage (%.3f lost = %.3f cut damage)" % [total_lost, float(warden.damage_dealt)])
	check(not bool(arena.player.upgrades.apply(CARD)), "no rank IV")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	fresh_profile([&"gunslinger"])
	var arena: Node = await new_arena(GUNSLINGER)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var controller: Node = arena.passives
	var warden := warden_of(arena)
	spawn(arena, TANK, Vector3(Rules.BASE_RADIUS, 0.0, 0.0), 1000.0)
	await physics(10)
	# Pause.
	arena.toggle_pause()
	var paused_steps := int(warden.steps)
	var paused_clock := float(warden.clock)
	await physics(30)
	check(int(warden.steps) == paused_steps and float(warden.clock) == paused_clock, "pause freezes the blades")
	arena.toggle_pause()
	await physics(1)
	check(float(warden.clock) - paused_clock <= Rules.MAX_STEP + 0.0001, "no catch-up after the pause")
	# A real level-up choice.
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE, "a real level-up choice is open")
	var choice_steps := int(warden.steps)
	await physics(20)
	check(int(warden.steps) == choice_steps, "a choice freezes the blades")
	var offer: Array[StringName] = arena.level_ups.current_offer
	if not offer.is_empty():
		arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run resumes")
	var rank_after_choice := int(controller.passive_rank(Rules.ID))
	# Travel.
	await physics(4)
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	await frames(8)
	check(int(controller.travel_cancels) >= 1 and int(warden.transient_resets) >= 1, "travel resets the transient state")
	check(int(warden.ledger_size()) == 0 and int(warden.charge) == 0, "no lockout or pulse charge crosses the travel")
	check(int(warden.excluded_count()) == 0, "no candidate page crosses the travel")
	await physics(6)
	check(int((controller.warden_view as Node).shown_blades) == Rules.blade_count(rank_after_choice) and warden_of(arena) == warden,
		"the SAME blades return in the new area (no duplicate)")
	check(controller.get_child_count() == 1 and int(controller.passive_rank(Rules.ID)) == rank_after_choice,
		"one view; the run rank is kept")
	# Restart: a NEW run with a fresh controller; the old one is freed.
	var old_controller: Node = controller
	var old_visuals: Array = controller.owned_visuals()
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	var all_freed := true
	for node: Variant in old_visuals:
		if is_instance_valid(node):
			all_freed = false
	check(all_freed, "every old blade visual was freed")
	check(fresh.get("passives") != null and warden_of(fresh) != null and int(warden_of(fresh).steps) <= 30
		and int((fresh.passives as Node).passive_rank(Rules.ID)) == 0, "Restart: a fresh base-form Warden (rank 0)")
	check(_warden_views(root) == 1, "exactly one Warden view exists after Restart")
	# Result.
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	await physics(4)
	fresh.finish_run(false, &"hit")
	await frames(6)
	var fresh_controller: Node = fresh.passives
	var result_steps := int(warden_of(fresh).steps)
	await physics(10)
	check(int(fresh.flow_state) == FLOW_RESULT and bool(fresh_controller.closed), "a result closes the passive")
	check(int(warden_of(fresh).steps) == result_steps and fresh_controller.owned_visuals().is_empty(),
		"nothing steps or shows under the result")
	# Title.
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(_warden_views(root) == 0, "no Warden view survives at the Title")


func _warden_views(node: Node) -> int:
	var count := 1 if node.name == "WardenBladesView" else 0
	for child in node.get_children():
		count += _warden_views(child)
	return count


# ---------------------------------------------------------------- density --

func _crowd(arena: Node, count: int, inner: float, outer: float, seed_value: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var spawned := 0
	for index in range(count):
		var angle := rng.randf() * TAU
		var distance := lerpf(inner, outer, sqrt(rng.randf()))
		var path := TANK if index % 3 == 0 else WALKER
		if spawn(arena, path, Vector3(cos(angle), 0.0, sin(angle)) * distance, 1.0e5) != null:
			spawned += 1
	return spawned


func _test_saturated_ring() -> void:
	# SATURATED PERSISTENT TARGETS: 96 non-overlapping static targets exactly
	# on the base blade circle (more than one 64-result query can return).
	# Without candidate paging the broadphase returns the same 64 forever and
	# 32 are never cut; with it, every target is cut within a few orbits.
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the saturation arena composed"):
		return
	var warden := warden_of(arena)
	var hero: Node3D = arena.player
	var targets: Array[StaticBody3D] = []
	for index in range(96):
		var angle := TAU * float(index) / 96.0
		var target: StaticBody3D = StaticTarget.new()
		target.name = "WardenSaturationTarget%d" % index
		arena.add_child(target)
		target.global_position = hero.global_position + Vector3(cos(angle), 0.0, sin(angle)) * Rules.BASE_RADIUS
		targets.append(target)
	await physics(2)
	var steps_before := int(warden.steps)
	var shapes_before := int(warden.queries.shape_queries)
	await physics(600)
	var stepped := int(warden.steps) - steps_before
	var shapes := int(warden.queries.shape_queries) - shapes_before
	var cut := 0
	var most := 0
	for target in targets:
		var taken := int(target.get("hits_taken"))
		if taken > 0:
			cut += 1
		most = maxi(most, taken)
	print("DENSITY saturated96 targets=%d cut=%d steps=%d full_queries=%d page_cycles=%d max_excluded=%d max_candidates=%d" % [
		targets.size(), cut, stepped, int(warden.full_queries), int(warden.page_cycles), int(warden.max_excluded),
		int(warden.max_candidates)])
	check(int(warden.full_queries) > 0, "96 targets saturate the 64-result query (%d full queries)" % int(warden.full_queries))
	check(cut == 96, "no permanent starvation: all 96 persistent targets were cut (%d)" % cut)
	check(int(warden.page_cycles) > 0 and int(warden.paged_queries) > 0, "the query pages through the reach in cycles")
	check(int(warden.max_excluded) > 0 and int(warden.max_excluded) <= Rules.MAX_EXCLUDED,
		"the exclusion list stays bounded (%d <= %d)" % [int(warden.max_excluded), Rules.MAX_EXCLUDED])
	check(stepped > 0 and shapes <= stepped, "still ONE shape query per step (%d / %d)" % [shapes, stepped])
	check(int(warden.max_candidates) <= Rules.CANDIDATE_BUDGET and int(warden.max_hits_in_step) <= Rules.HIT_BUDGET,
		"candidate and hit budgets hold while paging")
	check(most <= int(ceilf(float(stepped) / float(Engine.physics_ticks_per_second) / Rules.HIT_COOLDOWN)) + 1,
		"the shared 0.6 s lockout still holds per target (max %d cuts)" % most)
	# Freed bodies leave the page list (pruned, never kept by reference).
	for index in range(0, targets.size(), 2):
		targets[index].queue_free()
	await physics(3)
	var stale := 0
	for id: int in warden.get("_page_ids"):
		if instance_from_id(id) == null:
			stale += 1
	check(stale == 0 and int(warden.excluded_count()) <= 48, "freed targets are pruned from the page list (%d stale)" % stale)


func _benchmark(arena: Node, calls: int) -> Dictionary:
	# Synchronous microbenchmark of the REAL effect against the REAL space.
	var warden := warden_of(arena)
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var rank := int((arena.passives as Node).passive_rank(Rules.ID))
	var total := 0
	var peak := 0
	for index in range(calls):
		var start := Time.get_ticks_usec()
		warden.advance(1.0 / 60.0, rank, space)
		var spent := Time.get_ticks_usec() - start
		total += spent
		peak = maxi(peak, spent)
	return {"average": float(total) / float(maxi(1, calls)), "peak": peak}


func _test_density() -> void:
	fresh_profile([&"desert_reaper"])
	var arena: Node = await new_arena(REAPER)
	if not require(arena != null, "the density arena composed"):
		return
	rank_up(arena, 3)
	# QA-only 300-actor fixture: the SHIPPED live cap is 240; this one arena's
	# director is raised explicitly to the documented research candidate (300,
	# DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES) and restored afterwards. No
	# production limit or spawn data changes.
	var director: Node = arena.director
	var shipped_cap := int(director.max_enemies)
	check(shipped_cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the arena starts with the shipped cap (%d)" % shipped_cap)
	director.max_enemies = DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES
	var spawned := _crowd(arena, 300, 0.6, 7.0, 3001)
	check(spawned == 300 and get_nodes_in_group(&"enemies").size() >= 300,
		"a controlled crowd of exactly 300 real enemies (%d)" % spawned)
	var warden := warden_of(arena)
	var shapes_before := int(warden.queries.shape_queries)
	var steps_before := int(warden.steps)
	var frame_start := Time.get_ticks_usec()
	await physics(steps(3.0))
	var frame_usec := float(Time.get_ticks_usec() - frame_start) / float(maxi(1, steps(3.0)))
	var stepped := int(warden.steps) - steps_before
	var shapes := int(warden.queries.shape_queries) - shapes_before - int(warden.pulses)
	check(stepped > 0 and shapes <= stepped, "ONE shared candidate query per step (%d queries / %d steps)" % [shapes, stepped])
	check(int(warden.max_candidates) <= Rules.CANDIDATE_BUDGET, "at most 64 candidates (%d)" % int(warden.max_candidates))
	check(int(warden.max_hits_in_step) <= Rules.HIT_BUDGET, "at most 16 hits per step (%d)" % int(warden.max_hits_in_step))
	check(int(warden.max_ledger) <= Rules.CANDIDATE_BUDGET * 4, "the lockout ledger stays bounded (%d)" % int(warden.max_ledger))
	check(int(warden.max_pulse_targets) <= Rules.PULSE_TARGETS, "pulses stay within 8 targets")
	check(int(warden.queries.ray_queries) <= int(warden.cut_attempts) + int(warden.blocked_by_walls)
		+ int(warden.pulses) * Rules.CANDIDATE_BUDGET, "rays only for accepted candidates and pulse targets")
	check(int(warden.sfx_requests) <= int(ceilf(float(warden.clock) / Rules.HIT_SFX_COOLDOWN)) + int(warden.pulses) + 1,
		"the shared audio cooldown holds in a crowd (%d cues)" % int(warden.sfx_requests))
	check((arena.passives as Node).owned_visuals().size() <= 3 + 6 + 1, "pooled visuals only (3 blades, 6 sparks, 1 ring)")
	var crowd_bench := _benchmark(arena, 120)
	print("DENSITY crowd300 enemies=%d avg_usec=%.1f peak_usec=%d frame_usec=%.1f max_candidates=%d max_hits=%d saturated=%d" % [
		spawned, float(crowd_bench.average), int(crowd_bench.peak), frame_usec, int(warden.max_candidates),
		int(warden.max_hits_in_step), int(warden.saturated_steps)])
	check(float(crowd_bench.average) <= DENSITY_AVERAGE_LIMIT_USEC, "300 crowd: average advance %.1f us" % float(crowd_bench.average))
	check(int(crowd_bench.peak) <= DENSITY_PEAK_LIMIT_USEC, "300 crowd: peak advance %d us" % int(crowd_bench.peak))
	# Fairness under saturation: many touching enemies are ALL reached.
	var touched := 0
	var inside := 0
	for enemy in get_nodes_in_group(&"enemies"):
		var node := enemy as Node3D
		if node == null or not is_instance_valid(node) or bool(node.get("is_dead")):
			continue
		var flat := Vector2(node.global_position.x - arena.player.global_position.x,
			node.global_position.z - arena.player.global_position.z).length()
		if absf(flat - Rules.RANK_ONE_RADIUS) < 0.3:
			inside += 1
			if health_lost(node) > 0.0:
				touched += 1
	check(inside == 0 or float(touched) >= float(inside) * 0.75,
		"fair order: most enemies on the orbit were cut (%d of %d)" % [touched, inside])
	director.max_enemies = shipped_cap
	check(int(director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the fixture cap override is restored")
	await _test_saturated_ring()
	# A 240-enemy walled pocket (cistern density, walls around the player).
	fresh_profile([&"desert_reaper"])
	var pocket: Node = await new_arena(REAPER)
	if not require(pocket != null, "the pocket arena composed"):
		return
	check(int(pocket.director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES,
		"a fresh arena keeps the shipped 240 cap (the 300 override never leaks)")
	rank_up(pocket, 2)
	var hero: Node3D = pocket.player
	for side in [Vector3(4.5, 0.9, 0.0), Vector3(-4.5, 0.9, 0.0)]:
		add_wall(pocket, hero.global_position + side, Vector3(0.4, 1.8, 9.0))
	add_wall(pocket, hero.global_position + Vector3(1.2, 0.9, 0.0), Vector3(0.12, 1.8, 0.8))
	await physics(2)
	var pocket_spawned := _crowd(pocket, 240, 0.6, 4.0, 2402)
	check(pocket_spawned >= 220, "a 240-enemy cistern-density pocket (%d)" % pocket_spawned)
	var pocket_warden := warden_of(pocket)
	await physics(steps(3.0))
	check(int(pocket_warden.max_candidates) <= Rules.CANDIDATE_BUDGET and int(pocket_warden.max_hits_in_step) <= Rules.HIT_BUDGET,
		"pocket: candidate and hit budgets hold")
	check(int(pocket_warden.blocked_by_walls) >= 1, "pocket: walls still block cuts in a crowd")
	var pocket_bench := _benchmark(pocket, 120)
	print("DENSITY pocket240 enemies=%d avg_usec=%.1f peak_usec=%d max_candidates=%d max_hits=%d blocked=%d" % [
		pocket_spawned, float(pocket_bench.average), int(pocket_bench.peak), int(pocket_warden.max_candidates),
		int(pocket_warden.max_hits_in_step), int(pocket_warden.blocked_by_walls)])
	check(float(pocket_bench.average) <= DENSITY_AVERAGE_LIMIT_USEC, "240 pocket: average advance %.1f us" % float(pocket_bench.average))
	check(int(pocket_bench.peak) <= DENSITY_PEAK_LIMIT_USEC, "240 pocket: peak advance %d us" % int(pocket_bench.peak))
