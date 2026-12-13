extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY INTERACTIONS GAMEPLAY (Step 9, docs/ARCHITECTURE.md "Enemy
# interactions"): the opted-in enemy fields THROUGH the real game: real
# composed arenas, real SpawnDirector spawns (reward provenance stamps), the
# real Player trigger and bullet physics, the real Enemy hit / death
# transaction, the real HazardField queue / phases, the real
# CombatController request adapter and PLAYING physics step, and the Arena's
# ONE kill pipeline with its real drop controllers. Headless.
#
#   gates     a real player-killed Bloated leaves a frozen poison root;
#             WARNING never damages; ACTIVE damages a normal unit; vertical
#             gap and range negatives; receiver gates (self, unknown team,
#             the DEFAULT enemy policy of spit / flesh / melee, legacy, a
#             queued body) with a positive control; a DEBUG victim takes
#             damage but earns no Coin / charge
#   exposure  quanta of 6.25 HP, ledger == integrated exposure, leaving /
#             re-entering never resets, the 100 HP cap per INDIVIDUAL puddle,
#             a second puddle is its own ledger, pause integrates nothing and
#             pays no catch-up; Fix01 PERMANENT DENSITY CONTROLS: 64 and 240
#             real stationary Walkers in ONE real puddle (source freed first,
#             unchanged live cap) each lose EXACTLY 100 HP over the ACTIVE
#             time, nothing in WARNING / FADING or outside, bounded work, the
#             per-step member pass observes the crowd; Fix02 PERMANENT
#             SHORT-EXIT CONTROL: 64 real stationary fillers keep the sweep
#             full while a real mover leaves the real edge for ONE step after
#             each of its confirmations; with every step counted
#             independently, no outside step is credited, exposure never
#             exceeds the inside time, damage stays within inside time at
#             25 HP/s + one quantum, and a stationary Walker of the same crowd
#             integrates all 180 steps (positive 25 HP/s control); Fix03
#             PERMANENT MOVING-SIGHT CONTROL: the same full crowd, a REAL thin
#             WORLD-layer wall inside the real puddle, a real mover crossing
#             6 cm (fully inside the field) behind the wall's end for two steps
#             after each confirmation; every step classified by the test's OWN
#             physics rays: no occluded step is ever credited or damaged, the
#             occluded time is never paid later, the member pass itself casts
#             the current rays; positive: a clear stationary Walker keeps
#             25 HP/s and, with the wall removed, the same point is damaged
#             again; Fix04 PERMANENT SHARED-SIGHT CONTROL (the per-resolve
#             observation memo, EnemyInteractions 3c): through the REAL
#             service methods with real Walkers and real walls, an identical
#             ray is cast once and reused, a DIFFERENT origin never reuses it,
#             target movement across a resolve boundary is re-read, and a REAL
#             damage call whose callback (a test-only enemy.gd subclass hook)
#             moves the target behind a wall or raises / removes a wall forces
#             a new ray that agrees with the test's own fresh physics ray;
#             then through the real resolve: two co-centred real puddles and
#             one with another centre, a target behind a real wall for one
#             centre but clear for the other (never credited through the wall,
#             credited every step by the other), a real mover crossing behind
#             the wall on a fixed schedule (no occluded credit; every clear
#             step credited by both co-centred puddles) and a clear target
#             credited every step by both (rays really shared); a co-centred
#             48-Walker density control: exactly 100 HP per puddle (200 HP);
#             Fix05 PERMANENT LOWER-RATE CONTROLS for KNOWN targets (the
#             mover is acquired before every window, so this is never the
#             initial-discovery lag): in the short-exit control EVERY inside
#             step is credited in that step, exposure reaches the inside time
#             and the damage is >= 25 HP/s of it minus one quantum, index 2
#             changes only with paged confirmations (bounded by the real sweep
#             count) and the known-record pass itself credited re-entries; the
#             moving-sight control runs twice (2 and, NEW, 1 occluded step
#             after each confirmation, so a renewed clear step falls between
#             two paged visits): every clear step credited, exposure reaches
#             the clear time, damage >= 25 HP/s of it minus one quantum, and
#             after the wall is removed the known mover is back at full rate
#             at once
#   bosses    the REAL Gravebound Pursuer (accepted PursuerFixture staging)
#             with its real cleave / furrow / ring: 100 HP once per attack and
#             target, overlapping pieces never multiply, a genuine later
#             attack hits again, the boss inside its own cleave is skipped as
#             the OWNER and its own provenance is refused by the policy (self);
#             a DIFFERENT-source, explicitly permitted enemy-owned hit is
#             refused by the boss receiver's immunity (enemy_effects_refused,
#             health unchanged); the slam, pulse, Grave Quake and Weeping
#             Pool recipes requested through the SAME boss's real signals
#             under a staged serial: multipart dedupe, persistent once per
#             second, FADING never damages
#   chain     a real player kill of Bloated A -> A's poison kills Bloated B ->
#             B's generation-1 poison (instigator carried) kills Walker C:
#             causal kill credit, XP shards, NO Coin / medkit roll, no direct
#             kill, no Ultimate report, no Skill Point unit
#   rewards   pure enemy kill (nothing, neutral RNG), once-only replayed and
#             reentrant notices, all three characters' DIRECT kills keep the
#             unchanged pipeline; Fix01 PROC PERMISSION: an enemy-owned MELEE
#             kill of a marked, bleeding victim fires no Soul Harvest, spreads
#             no bleed and detonates no mark (cleanup only, claim consumed
#             once); the PLAYER MELEE positive control fires all three
#   assist    an accepted player hit, the exact 300-step (5 s) boundary
#             inclusive / 301 exclusive, pause never ages it, refused / zero
#             and enemy hits never refresh it, a legacy melee hit does,
#             assist credit without kill credit, restart starts a new clock
#   budgets   a dense burst (20 Bloated deaths in one step): HazardField
#             caps unchanged, chain roots / per-step work bounded; 40 walkers
#             in ONE puddle are ALL eventually covered (paging, no
#             starvation, members integrated per step between sweeps); a
#             travel clear inside a kill callback stops the rest of the step
#             (exactly one death, its frozen killing hit kept) and leaves the
#             old pieces stale (only the live survivors are inspected later)
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails
# as "FAIL: SECTION INCOMPLETE". Summary:
# "ENEMY INTERACTIONS GAMEPLAY checks=N failures=M sections=K/7"; exit 1 on
# any failure or incomplete section. Four debug persistence leases; the real
# settings / profile files are compared by SHA-256 at the end.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/enemy_interactions_gameplay.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/combat/enemy_effect_rules.gd")
const EffectContext := preload("res://scripts/combat/enemy_effect_context.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const PursuerFixture := preload("res://tests/support/pursuer_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const POOL := "res://data/hazards/saint_pool.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const LETHAL_HIT := 5000.0
const QUANTUM := 6.25
const SECTION_MINIMUMS := {"gates": 20, "exposure": 14, "bosses": 24, "chain": 16, "rewards": 20, "assist": 14,
	"budgets": 14}
# Fix03 MOVING-SIGHT CONTROL geometry (test staging only, metres relative to
# the real puddle centre along the chosen direction / its tangent). A thin
# real WORLD-layer wall stands at WALL_DEPTH, spanning +-WALL_HALF_SPAN along
# the tangent. Seen from the centre, the clear point's sight line passes the
# wall's end ~2 cm outside it and the blocked point's (6 cm away: 3.6 m/s at
# 60 Hz) ~2 cm inside it. Both points and the steady point lie FULLY inside
# the 2.2 m field with the Walker's body radius, and the wall keeps more than
# a body radius from the mover. Every sight fact is verified by the test's
# own physics rays, never assumed from these numbers.
const WORLD_LAYER := 1
const SIGHT_WALL_DEPTH := 1.0
const SIGHT_WALL_HALF_SPAN := 0.4
const SIGHT_POINT_DEPTH := 1.5
const SIGHT_CLEAR_SIDE := 0.63
const SIGHT_BLOCKED_SIDE := 0.57
const SIGHT_STEADY_DEPTH := 0.8
# Fix04 SHARED-SIGHT CONTROL geometry (test staging only): metres from the
# co-centred puddles' centre P along the chosen direction (x) and its tangent
# (y). A thin real WORLD wall stands at depth SHARED_WALL_DEPTH (+- half span
# along the tangent); a second thin "gate" wall between P and the open target
# starts OFF the WORLD layer and is raised / removed only by a damage-callback
# hook. The other puddle C is centred at SHARED_OTHER_CENTRE, so its line to
# the walled target never crosses the wall. Every sight fact is verified by
# the test's own physics rays, never assumed from these numbers.
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const SHARED_WALL_DEPTH := 0.6
const SHARED_GATE_DEPTH := -0.5
const SHARED_WALL_HALF_SPAN := 0.3
const SHARED_OPEN := Vector2(-1.0, 0.0)
const SHARED_WALLED := Vector2(1.2, 0.15)
const SHARED_BEHIND := Vector2(1.4, 0.05)
const SHARED_OTHER_CENTRE := Vector2(1.2, 1.3)
const SHARED_FAR_ORIGIN := Vector2(1.5, 0.0)
const SHARED_MOVER_CLEAR := Vector2(1.1, -0.85)
const SHARED_MOVER_BLOCKED := Vector2(1.3, -0.2)
const SHARED_HOOK := Vector2(-4.5, 0.0)
# TEST-ONLY damage-callback hook (a real enemy.gd body; the hook runs inside
# the real hit transaction, i.e. inside EnemyInteractions._hit, exactly where
# foreign code can mutate the world). One-shot per arming.
const HOOK_SOURCE := "extends \"res://scripts/enemies/enemy.gd\"\n\n\nvar damage_hook: Callable = Callable()\nvar hook_calls: int = 0\n\n\nfunc _play_hit_feedback(lethal: bool, flash_color: Color = Color.WHITE) -> void:\n\tsuper(lethal, flash_color)\n\tif lethal or not damage_hook.is_valid():\n\t\treturn\n\tvar hook := damage_hook\n\tdamage_hook = Callable()\n\thook_calls += 1\n\thook.call()\n"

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
# The frozen context of the last real boss attack (bosses section).
var _last_boss_context: EffectContext = null
# The compiled HOOK_SOURCE subclass (shared-sight control).
var _hook_script: GDScript = null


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
	for entry: Array in [["gates", _test_gates], ["exposure", _test_exposure], ["bosses", _test_bosses],
			["chain", _test_chain], ["rewards", _test_rewards], ["assist", _test_assist], ["budgets", _test_budgets]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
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
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("ENEMY INTERACTIONS GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func new_arena(character_index: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9191)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0,
		provenance: StringName = DamageSource.PROVENANCE_REGULAR, xp: int = 0) -> Node3D:
	# The real director path; pinned (no pursuit, no attack AI), physics real.
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier,
		"xp_reward": xp, "provenance": provenance}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
		enemy.set("knockback_velocity", Vector3.ZERO)
	return enemy


func service(arena: Node) -> RefCounted:
	return arena.combat.enemy_interactions


func clock(arena: Node) -> int:
	return int(service(arena).call(&"active_step"))


func health(enemy: Variant) -> float:
	# Untyped on purpose: a FREED instance must reach is_instance_valid (a typed
	# Node3D parameter raises a "previously freed" script error instead).
	return float((enemy as Object).get("health")) if is_instance_valid(enemy) else -1.0


func alive(enemy: Variant) -> bool:
	return is_instance_valid(enemy) and not bool((enemy as Object).get("is_dead"))


func until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await physics_frame
	return bool(condition.call())


func fire_primary(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func aim(arena: Node, enemy: Node3D) -> Vector3:
	var offset: Vector3 = enemy.global_position - (arena.player as Node3D).global_position
	offset.y = 0.0
	return offset.normalized()


func pieces(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == id:
			result.append(hazard as Node3D)
	return result


func puddle_of(arena: Node, owner_id: int) -> Node3D:
	for hazard in pieces(arena, &"infectious_puddle"):
		if int(hazard.get_meta(&"hazard_source_id", 0)) == owner_id:
			return hazard
	return null


func context_of(piece: Node3D) -> EffectContext:
	return piece.get("enemy_effect") as EffectContext if is_instance_valid(piece) else null


func active(piece: Node3D) -> bool:
	return is_instance_valid(piece) and bool(piece.call(&"can_infect"))


func place(enemy: Node3D, point: Vector3) -> void:
	enemy.global_position = Vector3(point.x, enemy.global_position.y, point.z)


func killing_hit(enemy: Node3D) -> HitProvenance:
	var context: DeathContext = enemy.call(&"get_death_context") if is_instance_valid(enemy) else null
	return context.get_killing_hit() if context != null else null


func rng_states(arena: Node) -> Array:
	# Every existing drop channel's own stream (neutral RNG checks).
	var resonance_model: Variant = arena.resonance.get("model")
	var resonance_state: Variant = (resonance_model as Object).get("rng").state if resonance_model is Object else 0
	return [arena.coins.rng.state, arena.medkits.rng.state, arena.cures.loot_rng.state, resonance_state]


func kill_bloated_by_hazard(arena: Node, offset: Vector3) -> Node3D:
	# A Bloated killed by a plain take_hit (legacy NONE, like a hazard / debug
	# kill): a PURE enemy poison root (never player credit).
	var bloated := spawn(arena, BLOATED, offset)
	await physics(1)
	bloated.call(&"take_hit", LETHAL_HIT)
	await frames(2)
	return bloated


# --------------------------------------------------------------- gates --

func _test_gates() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var bloated := spawn(arena, BLOATED, Vector3(0.0, 0.0, 5.0))
	var target := spawn(arena, WALKER, Vector3(1.0, 0.0, 5.0), 20.0)
	var high := spawn(arena, WALKER, Vector3(-1.0, 0.0, 5.0), 20.0)
	var far := spawn(arena, WALKER, Vector3(5.5, 0.0, 5.0), 20.0)
	# Off the firing line (the shot must only reach the Bloated).
	var debug := spawn(arena, WALKER, Vector3(-0.9, 0.0, 5.9), 1.0, DamageSource.PROVENANCE_DEBUG)
	await physics(2)
	high.global_position += Vector3.UP * 2.5
	bloated.set("health", 0.5)
	debug.set("health", 6.0)
	var bloated_id := bloated.get_instance_id()
	fire_primary(arena, aim(arena, bloated))
	check(await until(func() -> bool: return not alive(bloated), 90), "a real bullet killed the Bloated")
	var kill := killing_hit(bloated)
	check(kill != null and kill.is_player_source(), "the Bloated's killing hit is the player's shot")
	await frames(2)
	# Pickup streams and Ultimate reports AFTER the Bloated's own direct kill
	# (its puddle is still in WARNING: nothing else can have died yet).
	var coin_after_bloated: int = arena.coins.rng.state
	var medkit_after_bloated: int = arena.medkits.rng.state
	var reported_after_bloated := int(arena.ultimates.get("kills_reported"))
	var puddle := puddle_of(arena, bloated_id)
	var context := context_of(puddle)
	check(puddle != null and context != null and context.is_valid(), "the real death puddle carries a frozen enemy context")
	if context == null:
		return
	check(context.mode == Rules.MODE_EXPOSURE and context.generation == 0 and context.owner_id == bloated_id
		and context.is_player_caused() and context.provenance.instigator_id == arena.player.get_instance_id(),
		"a player-caused poison ROOT owned by the dead Bloated")
	check(int(puddle.get("phase")) == 0 and not active(puddle), "the puddle starts in WARNING")
	var start_health := health(target)
	var warning_clean := true
	while is_instance_valid(puddle) and int(puddle.get("phase")) == 0:
		await physics_frame
		warning_clean = warning_clean and health(target) == start_health
	check(warning_clean, "WARNING never damages an enemy inside")
	await physics(40)
	check(health(target) < start_health and fmod(start_health - health(target), QUANTUM) < 0.001,
		"ACTIVE poison damages a normal unit in whole 6.25 HP quanta")
	check(health(high) == float(high.get("max_health")), "a unit 2.5 m above the field (another level) is never hit")
	check(health(far) == float(far.get("max_health")), "a unit outside the radius is never hit")
	check(not alive(debug), "a DEBUG-provenance unit takes the damage and dies")
	check(arena.coins.rng.state == coin_after_bloated and arena.medkits.rng.state == medkit_after_bloated
		and int(arena.ultimates.get("kills_reported")) == reported_after_bloated,
		"the DEBUG unit's causal poison death rolled no Coin / medkit and reported no Ultimate kill")
	check(int(arena.combat.death_procs_withheld) == 1 and int(arena.combat.soul_kills_reported) == 0,
		"its once-only proc claim was consumed as CLEANUP only (explicit permission withheld)")
	check(service(arena).call(&"ledger_record", context.ledger_key, high.get_instance_id()) == null
		and service(arena).call(&"ledger_record", context.ledger_key, far.get_instance_id()) == null,
		"the other-level and out-of-range units never got an exposure record")
	# Receiver gates (direct offers of real / derived values).
	var prov := context.provenance
	var target_id := target.get_instance_id()
	var before := health(target)
	var self_hit := HitProvenance.new(CombatTeam.ENEMY, target_id, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON, 0, 0,
		CombatTeam.ENEMY, target_id, 1, 0, Rules.field_policy() as TargetPolicy)
	check(not bool(target.call(&"take_provenanced_hit", 10.0, self_hit)) and health(target) == before, "self is refused")
	var unknown := HitProvenance.new(CombatTeam.UNKNOWN, 77, DamageSource.NONE)
	check(not bool(target.call(&"take_provenanced_hit", 10.0, unknown)) and health(target) == before, "an unknown team is refused")
	var melee_like := AttackContext.new(AttackContext.TEAM_ENEMY, far.get_instance_id(), 1, DamageSource.NONE, true, false)
	check(not bool(target.call(&"take_provenanced_hit", 10.0, melee_like.get_hit_provenance())) and health(target) == before,
		"the DEFAULT enemy policy (spit / flesh / melee contexts) still never hurts an enemy")
	check(not bool(target.call(&"take_provenanced_hit", 10.0, HitProvenance.legacy(DamageSource.NONE))) and health(target) == before,
		"a legacy value is refused by the adapter")
	var far_before := health(far)
	target.call(&"take_provenanced_hit", 10.0, prov)
	far.call(&"take_provenanced_hit", 10.0, prov)
	check(health(far) == far_before - 10.0, "positive control: the frozen field provenance damages another normal unit")
	var queued := spawn(arena, WALKER, Vector3(8.0, 0.0, 0.0), 1.0)
	await physics(1)
	queued.queue_free()
	check(not bool(queued.call(&"take_provenanced_hit", LETHAL_HIT, prov)) and int(queued.get("provenance_queued_refused")) == 1,
		"a body queued for deletion refuses even a lethal field offer")
	check(int(arena.direct_weapon_kills) == 1 and int(arena.combat.soul_kills_reported) == 0,
		"only the Bloated was a direct kill")
	check(int(arena.causal_chain_kills) == 1, "the debug unit's poison death was a causal chain kill")
	check(int(service(arena).get("hits_offered")) > 0 and int(service(arena).get("bosses_skipped")) == 0,
		"the step really offered hits (no boss present)")


# ------------------------------------------------------------- exposure --

func _test_exposure() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var target := spawn(arena, WALKER, Vector3(0.6, 0.0, 5.0), 20.0)
	var bloated := await kill_bloated_by_hazard(arena, Vector3(0.0, 0.0, 5.0))
	var puddle := puddle_of(arena, bloated.get_instance_id())
	var context := context_of(puddle)
	check(context != null and not context.is_player_caused(), "a legacy NONE kill leaves a PURE poison root")
	if context == null:
		return
	check(await until(func() -> bool: return active(puddle), 120), "the puddle turned ACTIVE")
	var start := health(target)
	var steps_ok := true
	var last := start
	for index in range(60):
		await physics_frame
		var now := health(target)
		steps_ok = steps_ok and (last - now == 0.0 or is_equal_approx(last - now, QUANTUM))
		last = now
	check(steps_ok, "at most ONE 6.25 HP quantum per physics step (no burst)")
	var record: Array = service(arena).call(&"ledger_record", context.ledger_key, target.get_instance_id())
	check(record != null and is_equal_approx(float(record[1]), Rules.poison_owed(float(record[0]))),
		"the ledger's dealt HP equals the integrated exposure's whole quanta")
	check(is_equal_approx(start - health(target), float(record[1])), "the target lost exactly the ledger's amount")
	check(float(record[0]) > 0.9 and float(record[0]) <= 1.05, "about one second of exposure integrated (%.3f s)" % float(record[0]))
	# Leave: nothing integrates, nothing is paid.
	place(target, puddle.global_position + Vector3(6.0, 0.0, 0.0))
	var outside := health(target)
	await physics(30)
	check(health(target) == outside, "outside the field no damage")
	# Pause: the clock and exposure stand still; resume pays no catch-up.
	place(target, puddle.global_position + Vector3(0.4, 0.0, 0.0))
	var step_before := clock(arena)
	paused = true
	await frames(30)
	check(clock(arena) == step_before and health(target) == outside, "a paused game ages nothing and pays nothing")
	paused = false
	await physics_frame
	await physics_frame
	check(outside - health(target) <= QUANTUM + 0.001, "resuming pays no catch-up burst")
	# Back inside until the cap; it never exceeds 100 per puddle.
	await until(func() -> bool: return start - health(target) >= Rules.POISON_CAP_PER_PUDDLE or not active(puddle), 360)
	check(is_equal_approx(start - health(target), Rules.POISON_CAP_PER_PUDDLE), "exactly 100 HP from ONE puddle")
	place(target, puddle.global_position + Vector3(6.0, 0.0, 0.0))
	await physics(5)
	place(target, puddle.global_position)
	await physics(30)
	check(is_equal_approx(start - health(target), Rules.POISON_CAP_PER_PUDDLE), "re-entering never resets the lifetime cap")
	# A second, individual puddle is its own ledger.
	var second_bloated := await kill_bloated_by_hazard(arena, Vector3(0.6, 0.0, 5.0))
	var second := puddle_of(arena, second_bloated.get_instance_id())
	check(second != null and context_of(second) != null and context_of(second).ledger_key != context.ledger_key,
		"a second puddle has its own ledger")
	var before_second := health(target)
	place(target, second.global_position)
	await until(func() -> bool: return active(second), 120)
	await physics(30)
	check(before_second - health(target) > 0.0 and before_second - health(target) <= Rules.POISON_CAP_PER_PUDDLE,
		"the second puddle damages again, within its own cap")
	check(float(target.get("health")) / float(target.get("max_health")) == float(target.call(&"get_health_fraction")),
		"the health fraction follows the real health")
	check(bool(arena.hazards.get("accepting")), "the field kept accepting (no closure side effect)")
	await _density_case(64)
	await _density_case(240)
	await _short_exit_case()
	await _moving_sight_case(2)
	# Fix05 RENEWED-SIGHT variant: occluded for ONE step after each
	# confirmation, so the known mover's renewed clear step falls BETWEEN two
	# paged visits (only the known-record pass can credit it).
	await _moving_sight_case(1)
	await _shared_sight_case()
	await _shared_density_case(48)


func _short_exit_case() -> void:
	# Fix02 PERMANENT SHORT-EXIT CONTROL (EnemyInteractions EXPOSURE
	# ACCOUNTING). 64 REAL stationary Walkers keep the candidate sweep full, so
	# one target is reached by the acquisition sweep only every few steps. A
	# REAL mover (its real body radius) stands 4 cm inside the real puddle's
	# edge and leaves to 4 cm outside (8 cm per step, never a teleport) for ONE
	# physics step right after each of its full confirmations (the read-only
	# ledger_record index 2), re-entering before the next one. Every simulated
	# step is counted INDEPENDENTLY (inside / outside): the mover's exposure may
	# grow only in inside steps and never exceed them, and its damage stays
	# within the inside time at 25 HP/s plus one quantum (the pre-window
	# fractional phase). A stationary Walker of the same crowd is the POSITIVE
	# control: every one of the window's steps is integrated (25 HP/s).
	var arena: Node = await new_arena(GUNSLINGER)
	var offset := Vector3(0.0, 0.0, 6.0)
	var center: Vector3 = (arena.player as Node3D).global_position + offset
	var fillers: Array[Node3D] = []
	for index in range(64):
		var filler: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0}, center)
		if filler != null:
			filler.set_physics_process(false)
			fillers.append(filler)
	var mover: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0}, center)
	check(fillers.size() == 64 and mover != null, "short exit: 64 real stationary fillers and a real mover spawned")
	if mover == null or fillers.is_empty():
		return
	mover.set_physics_process(false)
	var steady: Node3D = fillers[0]
	var bloated := await kill_bloated_by_hazard(arena, offset)
	var puddle := puddle_of(arena, bloated.get_instance_id())
	var context := context_of(puddle)
	check(context != null and context.mode == Rules.MODE_EXPOSURE, "short exit: a real Bloated death poison puddle")
	if context == null:
		return
	# The field's OWN geometry: the real centre, the sanitized radius and the
	# mover's real body radius (the service's inside rule for a disc).
	var field_center: Vector3 = puddle.global_position
	var to_field: Vector3 = field_center - (arena.player as Node3D).global_position
	to_field.y = 0.0
	var edge_dir := to_field.normalized()
	var reach := (puddle.get("definition") as HazardDefinition).radius + float(mover.call(&"get_body_radius"))
	var inside_point := field_center - edge_dir * (reach - 0.04)
	var outside_point := field_center - edge_dir * (reach + 0.04)
	place(mover, inside_point)
	check(await until(func() -> bool: return active(puddle), 120), "short exit: the puddle turned ACTIVE")
	await physics(10)
	var ledger := context.ledger_key
	var mover_id := mover.get_instance_id()
	var steady_id := steady.get_instance_id()
	var first: Variant = service(arena).call(&"ledger_record", ledger, mover_id)
	var steady_first: Variant = service(arena).call(&"ledger_record", ledger, steady_id)
	check(first is Array and (first as Array).size() >= 4 and steady_first is Array,
		"short exit: the mover and the stationary control were acquired (full records)")
	if not (first is Array) or not (steady_first is Array):
		return
	var step := 1.0 / float(Engine.physics_ticks_per_second)
	var start_hp := health(mover)
	var steady_hp := health(steady)
	var before: Dictionary = service(arena).call(&"snapshot")
	var sweeps_before := int(service(arena).call(&"sweep_count", context.effect_id))
	var last_stamp := -1.0
	var stamp_changes := 0
	var was_outside := false
	var inside_steps := 0
	var outside_steps := 0
	var credited_outside := 0
	var credited_inside := 0
	var exposure := float(first[0])
	# Entered from a physics-frame resume (the await above), so each position
	# set here is the one the next simulated step uses, and the record read
	# after the await reflects exactly that step.
	for index in range(180):
		var record: Variant = service(arena).call(&"ledger_record", ledger, mover_id)
		var confirmed := false
		if record is Array and (record as Array).size() >= 4 and float(record[2]) != last_stamp:
			last_stamp = float(record[2])
			confirmed = true
			stamp_changes += 1
		var outside := confirmed and not was_outside
		place(mover, outside_point if outside else inside_point)
		if outside:
			outside_steps += 1
		else:
			inside_steps += 1
		was_outside = outside
		await physics_frame
		var after: Variant = service(arena).call(&"ledger_record", ledger, mover_id)
		var now := float(after[0]) if after is Array else exposure
		if outside and now > exposure + 0.000001:
			credited_outside += 1
		if not outside and now > exposure + 0.000001:
			credited_inside += 1
		exposure = now
	var dealt := start_hp - health(mover)
	var upper := float(inside_steps) * step * Rules.POISON_DPS + QUANTUM + 0.02
	check(outside_steps >= 12 and inside_steps >= 90 and inside_steps + outside_steps == 180,
		"short exit: nonvacuous (%d one-step exits, %d inside steps, all 180 steps counted)" % [outside_steps, inside_steps])
	check(credited_outside == 0, "short exit: no exposure was credited for any step the mover spent outside (%d)" % credited_outside)
	check(exposure - float(first[0]) <= float(inside_steps) * step + 0.0001,
		"short exit: integrated exposure %.4f s never exceeds the actual inside time %.4f s" % [exposure - float(first[0]),
		float(inside_steps) * step])
	check(dealt > 0.0 and dealt <= upper,
		"short exit: unseen exits are never billed (dealt %.3f <= %.3f, inside %d, outside %d)" % [dealt, upper, inside_steps,
		outside_steps])
	check(alive(mover), "short exit: fractional nonlethal exposure is not a death")
	var steady_end: Variant = service(arena).call(&"ledger_record", ledger, steady_id)
	var steady_exposure := float(steady_end[0]) - float(steady_first[0]) if steady_end is Array else -1.0
	check(absf(steady_exposure - 180.0 * step) <= 0.001,
		"positive: the stationary Walker in the same full crowd integrated all 180 steps (%.4f s)" % steady_exposure)
	var steady_lost := steady_hp - health(steady)
	check(steady_end is Array and is_equal_approx(steady_lost, float(steady_end[1]) - float(steady_first[1]))
		and absf(steady_lost - 180.0 * step * Rules.POISON_DPS) <= QUANTUM + 0.001,
		"positive: 25 HP/s for the stationary target (%.2f HP over 180 steps)" % steady_lost)
	var snapshot: Dictionary = service(arena).call(&"snapshot")
	check(int(snapshot["member_budget_exhausted"]) == 0 and int(snapshot["max_member_checks_in_step"]) <= Rules.MAX_MEMBER_CHECKS_PER_STEP
		and int(snapshot["memberships_broken"]) >= outside_steps,
		"short exit: the member pass stayed inside its bound; every one-step exit ended the membership (%d >= %d)" % [
		int(snapshot["memberships_broken"]), outside_steps])
	# Step 9 Fix05 LOWER-RATE GUARDS (the mover was KNOWN before the window, so
	# none of this is the initial-discovery lag): EVERY inside step of the known
	# mover is credited in that same step, across its repeated one-step exits,
	# without waiting for the next paged confirmation, and it is damaged at
	# 25 HP/s of its inside time within one quantum (both bounds).
	check(credited_inside == inside_steps,
		"KNOWN short exit: every one of the %d inside steps was credited in that step (%d credited)" % [inside_steps,
		credited_inside])
	check(exposure - float(first[0]) >= float(inside_steps) * step - 0.0001,
		"KNOWN short exit: integrated exposure %.4f s reaches the actual inside time %.4f s (no lost re-entry steps)" % [
		exposure - float(first[0]), float(inside_steps) * step])
	var lower := maxf(0.0, float(inside_steps) * step * Rules.POISON_DPS - QUANTUM - 0.02)
	check(dealt >= lower,
		"KNOWN short exit: the known target keeps 25 HP/s through rapid re-entries (dealt %.3f >= %.3f, inside %d, outside %d)"
		% [dealt, lower, inside_steps, outside_steps])
	# Index 2 stays the truthful stamp of FULL PAGED confirmations: the mover
	# is reconfirmed at most once per completed candidate sweep of the piece,
	# so its observed stamp changes are bounded by the sweeps (+ the window's
	# first read and one partial sweep); a stamp written by the per-step known
	# pass would change in (almost) every inside step.
	var sweeps_run := int(service(arena).call(&"sweep_count", context.effect_id)) - sweeps_before
	check(stamp_changes <= sweeps_run + 2 and stamp_changes >= 12,
		"KNOWN short exit: index 2 changed only with paged confirmations (%d changes, %d sweeps)" % [stamp_changes,
		sweeps_run])
	check(int(snapshot["known_reentry_steps"]) - int(before["known_reentry_steps"]) > 0
		and int(snapshot["known_checks"]) > int(before["known_checks"]),
		"KNOWN short exit: re-entry steps were credited by the known-record pass itself (%d steps, %d known checks)"
		% [int(snapshot["known_reentry_steps"]) - int(before["known_reentry_steps"]),
		int(snapshot["known_checks"]) - int(before["known_checks"])])


func _sight_heights_clear(space: PhysicsDirectSpaceState3D, ray: PhysicsRayQueryParameters3D, from: Vector3,
		to: Vector3) -> int:
	# The test's OWN physics oracle (its own ray object, WORLD layer only): how
	# many of three sight heights see `to` from `from` (3 = clear, 0 = blocked,
	# anything else = an ambiguous staging, counted as a failure).
	var clear := 0
	for height: float in [0.5, 0.9, 1.5]:
		ray.from = from + Vector3.UP * height
		ray.to = to + Vector3.UP * height
		if space.intersect_ray(ray).is_empty():
			clear += 1
	return clear


func _moving_sight_case(hidden_after: int) -> void:
	# Fix03 PERMANENT MOVING-SIGHT CONTROL (EnemyInteractions EXPOSURE
	# ACCOUNTING: current sight qualifies every credited step and every damage
	# call). 64 REAL stationary Walkers keep the candidate sweep full, so the
	# mover is reconfirmed by the acquisition sweep only every few steps. A REAL
	# thin WORLD-layer wall is built inside the REAL puddle. A REAL mover stands
	# FULLY inside the field with clear sight and crosses 6 cm (3.6 m/s) behind
	# the wall's end for `hidden_after` physics steps (2: the Fix03 control; 1:
	# the Fix05 renewed-sight variant) after each of its full confirmations
	# (the read-only ledger_record index 2), still fully inside the field.
	# Fix05 LOWER-RATE GUARD: the mover is KNOWN before the window, so EVERY
	# clear step must be credited in that step (renewed clear sight is never
	# left waiting for the next paged confirmation) and its damage stays within
	# 25 HP/s of the clear time +- one quantum.
	# Every one of the 180 steps is classified by the test's OWN physics rays
	# from the field centre to the mover's actual position, and every HP debit
	# is observed. NEGATIVE: no occluded step is ever credited or damaged, and
	# the occluded time is never paid on a later clear step. POSITIVE: a
	# stationary Walker of the same crowd with clear sight integrates all 180
	# steps (25 HP/s); with the wall removed, the SAME formerly blocked point is
	# damaged again.
	print("info: moving sight variant: occluded for %d step(s) after each confirmation" % hidden_after)
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var space: PhysicsDirectSpaceState3D = hero.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.new()
	ray.collision_mask = WORLD_LAYER
	ray.collide_with_areas = false
	ray.collide_with_bodies = true
	var direction := Vector3.RIGHT
	var tangent := Vector3.BACK
	var nominal := Vector3.ZERO
	var found := false
	for index in range(8):
		var angle := TAU * float(index) / 8.0
		direction = Vector3(cos(angle), 0.0, sin(angle))
		tangent = Vector3(-direction.z, 0.0, direction.x)
		nominal = hero.global_position + direction * 6.0
		var lateral := nominal + direction * SIGHT_POINT_DEPTH
		if _sight_heights_clear(space, ray, nominal, lateral + tangent * SIGHT_CLEAR_SIDE) == 3 \
				and _sight_heights_clear(space, ray, nominal, lateral + tangent * SIGHT_BLOCKED_SIDE) == 3 \
				and _sight_heights_clear(space, ray, nominal, nominal - direction * SIGHT_STEADY_DEPTH) == 3:
			found = true
			break
	check(found, "moving sight: a field position whose scenery leaves every test point clear (before the wall)")
	if not found:
		return
	var fillers: Array[Node3D] = []
	for index in range(64):
		var filler: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0}, nominal)
		if filler != null:
			filler.set_physics_process(false)
			fillers.append(filler)
	var mover: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0},
		nominal + direction * SIGHT_POINT_DEPTH + tangent * SIGHT_CLEAR_SIDE)
	var steady: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0},
		nominal - direction * SIGHT_STEADY_DEPTH)
	check(fillers.size() == 64 and mover != null and steady != null,
		"moving sight: 64 real stationary fillers, a real mover and a real steady control spawned")
	if mover == null or steady == null:
		return
	mover.set_physics_process(false)
	steady.set_physics_process(false)
	var bloated := await kill_bloated_by_hazard(arena, nominal - hero.global_position)
	var puddle := puddle_of(arena, bloated.get_instance_id())
	var context := context_of(puddle)
	check(context != null and context.mode == Rules.MODE_EXPOSURE, "moving sight: a real Bloated death poison puddle")
	if context == null:
		return
	# Every point relative to the REAL field centre.
	var field_center: Vector3 = puddle.global_position
	var visible_point := field_center + direction * SIGHT_POINT_DEPTH + tangent * SIGHT_CLEAR_SIDE
	var blocked_point := field_center + direction * SIGHT_POINT_DEPTH + tangent * SIGHT_BLOCKED_SIDE
	place(mover, visible_point)
	place(steady, field_center - direction * SIGHT_STEADY_DEPTH)
	var radius := (puddle.get("definition") as HazardDefinition).radius
	var body := float(mover.call(&"get_body_radius"))
	var flat_visible := Vector2(visible_point.x - field_center.x, visible_point.z - field_center.z).length()
	var flat_blocked := Vector2(blocked_point.x - field_center.x, blocked_point.z - field_center.z).length()
	var flat_steady := Vector2(steady.global_position.x - field_center.x, steady.global_position.z - field_center.z).length()
	check(flat_visible + body <= radius and flat_blocked + body <= radius
		and flat_steady + float(steady.call(&"get_body_radius")) <= radius,
		"moving sight: both mover points and the steady point lie FULLY inside the field, body included (%.3f / %.3f m + %.2f <= %.2f)"
		% [flat_visible, flat_blocked, body, radius])
	var blocked_probe := Vector3(blocked_point.x, mover.global_position.y, blocked_point.z)
	check(_sight_heights_clear(space, ray, field_center, mover.global_position) == 3
		and _sight_heights_clear(space, ray, field_center, blocked_probe) == 3
		and _sight_heights_clear(space, ray, field_center, steady.global_position) == 3,
		"moving sight: before the wall, independent WORLD rays from the real centre are clear to all three points")
	var wall := StaticBody3D.new()
	wall.collision_layer = WORLD_LAYER
	wall.collision_mask = 0
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.02, 3.0, SIGHT_WALL_HALF_SPAN * 2.0)
	collision.shape = box
	wall.add_child(collision)
	arena.add_child(wall)
	wall.global_transform = Transform3D(Basis(direction, Vector3.UP, tangent),
		field_center + direction * SIGHT_WALL_DEPTH + Vector3.UP * 1.5)
	await physics(2)
	check(_sight_heights_clear(space, ray, field_center, mover.global_position) == 3
		and _sight_heights_clear(space, ray, field_center, steady.global_position) == 3,
		"moving sight: with the real wall present, the clear point and the steady point still have clear WORLD sight")
	ray.from = field_center + Vector3.UP * 0.9
	ray.to = blocked_probe + Vector3.UP * 0.9
	var obstruction := space.intersect_ray(ray)
	check(_sight_heights_clear(space, ray, field_center, blocked_probe) == 0 and not obstruction.is_empty()
		and obstruction.get("collider") == wall,
		"moving sight: the point 6 cm away is blocked at every sight height, by THAT wall")
	check(await until(func() -> bool: return active(puddle), 120), "moving sight: the puddle turned ACTIVE")
	await physics(10)
	var svc := service(arena)
	var ledger := context.ledger_key
	var mover_id := mover.get_instance_id()
	var steady_id := steady.get_instance_id()
	var first: Variant = svc.call(&"ledger_record", ledger, mover_id)
	var steady_first: Variant = svc.call(&"ledger_record", ledger, steady_id)
	check(first is Array and (first as Array).size() >= 4 and steady_first is Array,
		"moving sight: the mover and the steady control were acquired with clear sight (full records)")
	if not (first is Array) or not (steady_first is Array):
		return
	var before: Dictionary = svc.call(&"snapshot")
	var step := 1.0 / float(Engine.physics_ticks_per_second)
	var start_hp := health(mover)
	var steady_hp := health(steady)
	var last_stamp := -1.0
	var hidden_remaining := 0
	var episodes := 0
	var visible_steps := 0
	var occluded_steps := 0
	var ambiguous := 0
	var mismatched := 0
	var occluded_damage := 0
	var credited_occluded := 0
	var credited_clear := 0
	var exposure := float(first[0])
	# Entered from a physics-frame resume (the await above), so each position
	# set here is the one the next simulated step uses, and the record / HP
	# read after the await reflect exactly that step.
	for index in range(180):
		var record: Variant = svc.call(&"ledger_record", ledger, mover_id)
		if record is Array and (record as Array).size() >= 4 and float(record[2]) != last_stamp:
			last_stamp = float(record[2])
			if hidden_remaining == 0:
				hidden_remaining = hidden_after
				episodes += 1
		var hidden := hidden_remaining > 0
		if hidden:
			hidden_remaining -= 1
		place(mover, blocked_point if hidden else visible_point)
		var seen := _sight_heights_clear(space, ray, field_center, mover.global_position)
		if seen != 0 and seen != 3:
			ambiguous += 1
		var clear := seen == 3
		if clear == hidden:
			mismatched += 1
		if clear:
			visible_steps += 1
		else:
			occluded_steps += 1
		var hp_before := health(mover)
		await physics_frame
		var after: Variant = svc.call(&"ledger_record", ledger, mover_id)
		var now := float(after[0]) if after is Array else exposure
		if not clear:
			if now > exposure + 0.000001:
				credited_occluded += 1
			if health(mover) < hp_before - 0.00001:
				occluded_damage += 1
		elif now > exposure + 0.000001:
			credited_clear += 1
		exposure = now
	var dealt := start_hp - health(mover)
	var upper := float(visible_steps) * step * Rules.POISON_DPS + QUANTUM + 0.02
	check(episodes >= 12 and occluded_steps >= 24 and visible_steps >= 30 and visible_steps + occluded_steps == 180
		and ambiguous == 0 and mismatched == 0,
		"moving sight: nonvacuous, every step physics-classified (%d crossings, %d occluded, %d clear, %d ambiguous, %d mismatched)"
		% [episodes, occluded_steps, visible_steps, ambiguous, mismatched])
	check(occluded_damage == 0,
		"NEGATIVE moving sight: the mover never lost HP in a step whose actual WORLD sight was blocked (%d)" % occluded_damage)
	check(credited_occluded == 0,
		"NEGATIVE moving sight: no exposure was credited for any occluded step (%d)" % credited_occluded)
	check(exposure - float(first[0]) <= float(visible_steps) * step + 0.0001,
		"moving sight: integrated exposure %.4f s never exceeds the clear-sight time %.4f s" % [exposure - float(first[0]),
		float(visible_steps) * step])
	check(dealt > 0.0 and dealt <= upper,
		"moving sight: clear steps still damage and occluded time is never paid later (0 < dealt %.3f <= %.3f)" % [dealt, upper])
	check(alive(mover), "moving sight: the nonlethal diagnostic mover is alive")
	var steady_end: Variant = svc.call(&"ledger_record", ledger, steady_id)
	var steady_exposure := float(steady_end[0]) - float(steady_first[0]) if steady_end is Array else -1.0
	check(absf(steady_exposure - 180.0 * step) <= 0.001,
		"POSITIVE moving sight: the clear-sight stationary Walker integrated all 180 steps (%.4f s)" % steady_exposure)
	var steady_lost := steady_hp - health(steady)
	check(steady_end is Array and is_equal_approx(steady_lost, float(steady_end[1]) - float(steady_first[1]))
		and absf(steady_lost - 180.0 * step * Rules.POISON_DPS) <= QUANTUM + 0.001,
		"POSITIVE moving sight: 25 HP/s for the clear stationary target (%.2f HP over 180 steps)" % steady_lost)
	var snapshot: Dictionary = svc.call(&"snapshot")
	var member_blocked := int(snapshot["member_sight_blocked"]) - int(before["member_sight_blocked"])
	var sweep_blocked := int(snapshot["sight_blocked"]) - int(before["sight_blocked"])
	var member_rays := int(snapshot["member_sight_rays"]) - int(before["member_sight_rays"])
	var member_checks := int(snapshot["member_checks"]) - int(before["member_checks"])
	check(member_blocked > 0 and member_blocked + sweep_blocked >= episodes and member_rays >= 180
		and member_rays <= member_checks and int(snapshot["member_budget_exhausted"]) == 0,
		"moving sight: the per-step member pass cast CURRENT rays (%d <= %d checks) and refused occluded member steps itself (%d; sweep %d; crossings %d)"
		% [member_rays, member_checks, member_blocked, sweep_blocked, episodes])
	# Fix05 LOWER-RATE GUARDS (renewed clear sight of a KNOWN target).
	check(credited_clear == visible_steps,
		"KNOWN renewed sight (%d hidden): every one of the %d clear steps was credited in that step (%d credited)"
		% [hidden_after, visible_steps, credited_clear])
	check(exposure - float(first[0]) >= float(visible_steps) * step - 0.0001,
		"KNOWN renewed sight (%d hidden): integrated exposure %.4f s reaches the clear-sight time %.4f s"
		% [hidden_after, exposure - float(first[0]), float(visible_steps) * step])
	var lower := maxf(0.0, float(visible_steps) * step * Rules.POISON_DPS - QUANTUM - 0.02)
	check(dealt >= lower,
		"KNOWN renewed sight (%d hidden): the known target keeps 25 HP/s of its clear time (dealt %.3f >= %.3f)"
		% [hidden_after, dealt, lower])
	if hidden_after == 1:
		# Here a renewed clear step lies between two paged visits: the
		# known-record pass itself must have credited such steps.
		var reentry_steps := int(snapshot["known_reentry_steps"]) - int(before["known_reentry_steps"])
		check(reentry_steps > 0 and occluded_steps >= 24,
			"KNOWN renewed sight (1 hidden): renewed clear steps were credited by the known-record pass itself (%d steps, %d occluded)"
			% [reentry_steps, occluded_steps])
	# POSITIVE: the wall leaves the WORLD layer at once and is freed; the SAME
	# formerly blocked point (inside the still ACTIVE field) is damaged again.
	wall.collision_layer = 0
	wall.queue_free()
	place(mover, blocked_point)
	await physics(2)
	check(_sight_heights_clear(space, ray, field_center, mover.global_position) == 3,
		"POSITIVE moving sight: with the wall removed the formerly blocked point has clear WORLD sight")
	var reentry_hp := health(mover)
	await physics(60)
	var regained := reentry_hp - health(mover)
	check(active(puddle) and regained > 0.0 and regained <= 60.0 * step * Rules.POISON_DPS + QUANTUM + 0.02,
		"POSITIVE moving sight: the same point is damaged again once sight is clear, within 25 HP/s + one quantum (%.2f HP)"
		% regained)
	# Fix05: the KNOWN mover regains the full rate at once when the wall goes
	# (no wait for a paged reconfirmation), within one quantum.
	check(regained >= 60.0 * step * Rules.POISON_DPS - QUANTUM - 0.02,
		"KNOWN renewed sight (%d hidden): after the wall is removed the known target is back at 25 HP/s at once (%.2f HP in 60 steps)"
		% [hidden_after, regained])


func _local_point(origin: Vector3, direction: Vector3, tangent: Vector3, local: Vector2, height: float) -> Vector3:
	# A staged point (metres along `direction` / `tangent` from `origin`) at the
	# given world height (shared-sight control).
	var flat := origin + direction * local.x + tangent * local.y
	return Vector3(flat.x, height, flat.z)


func _flat_within(centre: Vector3, point: Vector3, reach: float) -> bool:
	return Vector2(point.x - centre.x, point.z - centre.z).length() <= reach


func _exposure_of(svc: RefCounted, ledger: String, target_id: int) -> float:
	# The integrated exposure of a read-only record copy (0 when absent).
	var record: Variant = svc.call(&"ledger_record", ledger, target_id)
	if record is Array and (record as Array).size() >= Rules.EXPOSURE_RECORD_SIZE:
		return float(record[0])
	return 0.0


func _sight_counters(svc: RefCounted) -> Vector3i:
	# The service's own diagnostics: (world rays cast, identical rays reused,
	# observation generations dropped after a damage call).
	var info: Dictionary = svc.call(&"snapshot")
	return Vector3i(int(info["sight_rays_cast"]), int(info["sight_rays_shared"]), int(info["observation_damage_resets"]))


func _hook_walker(arena: Node, at: Vector3) -> Node3D:
	# A REAL enemy.gd body (enemy.tscn, Walker data) whose script is the
	# test-only HOOK_SOURCE subclass: its armed hook runs inside the real hit
	# transaction. Pinned (no pursuit, no physics motion).
	if _hook_script == null:
		_hook_script = GDScript.new()
		_hook_script.source_code = HOOK_SOURCE
		if _hook_script.reload() != OK:
			_hook_script = null
			return null
	var enemy := (load(ENEMY_SCENE) as PackedScene).instantiate() as CharacterBody3D
	enemy.set_script(_hook_script)
	enemy.set("definition", load(WALKER) as EnemyDefinition)
	enemy.set("player", null)
	arena.enemies.add_child(enemy)
	enemy.global_position = at
	enemy.set("max_health", 2000.0)
	enemy.set("health", 2000.0)
	enemy.set("movement_speed", 0.0)
	enemy.set_physics_process(false)
	return enemy


func _thin_wall(arena: Node, at: Vector3, direction: Vector3, tangent: Vector3, half_span: float, layer: int) -> StaticBody3D:
	# A REAL thin StaticBody3D wall (2 cm x 3 m x 2 half spans) across
	# `direction`, standing on the ground at `at`.
	var wall := StaticBody3D.new()
	wall.collision_layer = layer
	wall.collision_mask = 0
	var holder := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.02, 3.0, half_span * 2.0)
	holder.shape = box
	wall.add_child(holder)
	arena.add_child(wall)
	wall.global_transform = Transform3D(Basis(direction, Vector3.UP, tangent), at + Vector3.UP * 1.5)
	return wall


func _dying_bloated(arena: Node, at: Vector3) -> int:
	# A REAL Bloated killed by a plain take_hit in the frame it spawned (physics
	# process off, so sources spawned at the same point never separate): a PURE
	# enemy poison root exactly at `at`. Returns its instance id (0: no spawn).
	var bloated: Node3D = arena.director.spawn_definition(load(BLOATED), {"health_multiplier": 1.0, "xp_reward": 0}, at)
	if bloated == null:
		return 0
	bloated.set_physics_process(false)
	var bloated_id := bloated.get_instance_id()
	bloated.call(&"take_hit", LETHAL_HIT)
	return bloated_id


func _shared_staging_clear(space: PhysicsDirectSpaceState3D, ray: PhysicsRayQueryParameters3D, centre: Vector3,
		direction: Vector3, tangent: Vector3, height: float) -> bool:
	# Before any wall: the scenery leaves every staged sight line clear.
	var other := _local_point(centre, direction, tangent, SHARED_OTHER_CENTRE, centre.y)
	var far := _local_point(centre, direction, tangent, SHARED_FAR_ORIGIN, centre.y)
	var lines := [[centre, SHARED_OPEN], [centre, SHARED_WALLED], [centre, SHARED_BEHIND], [centre, SHARED_MOVER_CLEAR],
		[centre, SHARED_MOVER_BLOCKED], [other, SHARED_WALLED], [far, SHARED_OPEN]]
	for line: Array in lines:
		var from: Vector3 = line[0]
		var local: Vector2 = line[1]
		if _sight_heights_clear(space, ray, from, _local_point(centre, direction, tangent, local, height)) != 3:
			return false
	return true


func _shared_sight_case() -> void:
	# Fix04 PERMANENT SHARED-SIGHT CONTROL (EnemyInteractions 3c PER-RESOLVE
	# OBSERVATION MEMO). PART 1 drives the REAL service methods
	# (_observe_in_field, _forget_observations, _hit) between physics steps with
	# real Walkers, a real Bloated context and real walls: an identical ray is
	# cast once and reused once, a DIFFERENT origin never reuses it, a target
	# moved across a resolve boundary is re-read, and a REAL damage call whose
	# callback moves the target behind a wall, raises a wall or removes it
	# forces a NEW ray that agrees with the test's own fresh physics ray.
	# PART 2 runs the real PLAYING resolve for 120 steps: two real puddles with
	# the bit-identical centre A and one with its own centre C. A target behind
	# a real wall for A but clear for C is never acquired through the wall by
	# A1 / A2 and is credited every step by C; a real mover crosses behind the
	# wall (2 steps out of every 4, each step classified by the test's own
	# rays) and is never credited by A1 / A2 in an occluded step but in every
	# clear one; a clear target is credited every step by BOTH co-centred
	# puddles while their identical rays are really shared.
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var space: PhysicsDirectSpaceState3D = hero.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.new()
	ray.collision_mask = WORLD_LAYER
	ray.collide_with_areas = false
	ray.collide_with_bodies = true
	var floor_y := hero.global_position.y
	var direction := Vector3.RIGHT
	var tangent := Vector3.BACK
	var nominal := Vector3.ZERO
	var found := false
	for index in range(8):
		var angle := TAU * float(index) / 8.0
		direction = Vector3(cos(angle), 0.0, sin(angle))
		tangent = Vector3(-direction.z, 0.0, direction.x)
		nominal = hero.global_position + direction * 6.0
		if _shared_staging_clear(space, ray, nominal, direction, tangent, floor_y):
			found = true
			break
	check(found, "shared sight: a field position whose scenery leaves every staged sight line clear (before the walls)")
	if not found:
		return
	var spawn_args := {"health_multiplier": 20.0, "xp_reward": 0}
	var t_open: Node3D = arena.director.spawn_definition(load(WALKER), spawn_args,
		_local_point(nominal, direction, tangent, SHARED_OPEN, floor_y))
	var t_walled: Node3D = arena.director.spawn_definition(load(WALKER), spawn_args,
		_local_point(nominal, direction, tangent, SHARED_WALLED, floor_y))
	var mover: Node3D = arena.director.spawn_definition(load(WALKER), spawn_args,
		_local_point(nominal, direction, tangent, SHARED_MOVER_CLEAR, floor_y))
	var hook := _hook_walker(arena, _local_point(nominal, direction, tangent, SHARED_HOOK, floor_y))
	check(t_open != null and t_walled != null and mover != null and hook != null,
		"shared sight: three real Walkers and the real hook Walker (test-only enemy.gd subclass) spawned")
	if t_open == null or t_walled == null or mover == null or hook == null:
		return
	for staged: Node3D in [t_open, t_walled, mover]:
		staged.set_physics_process(false)
	var source_a1 := _dying_bloated(arena, nominal)
	var source_a2 := _dying_bloated(arena, nominal)
	var source_c := _dying_bloated(arena, _local_point(nominal, direction, tangent, SHARED_OTHER_CENTRE, nominal.y))
	await frames(2)
	check(source_a1 != 0 and source_a2 != 0 and source_c != 0, "shared sight: three real Bloated sources died in one frame")
	if source_a1 == 0 or source_a2 == 0 or source_c == 0:
		return
	var puddle_a1 := puddle_of(arena, source_a1)
	var puddle_a2 := puddle_of(arena, source_a2)
	var puddle_c := puddle_of(arena, source_c)
	var context_a1 := context_of(puddle_a1)
	var context_a2 := context_of(puddle_a2)
	var context_c := context_of(puddle_c)
	check(context_a1 != null and context_a2 != null and context_c != null and context_a1.mode == Rules.MODE_EXPOSURE
		and context_a2.mode == Rules.MODE_EXPOSURE and context_c.mode == Rules.MODE_EXPOSURE
		and context_a1.ledger_key != context_a2.ledger_key and context_a1.ledger_key != context_c.ledger_key
		and context_a2.ledger_key != context_c.ledger_key,
		"shared sight: three real Bloated death poison puddles, each with its own ledger")
	if context_a1 == null or context_a2 == null or context_c == null:
		return
	var centre_a: Vector3 = puddle_a1.global_position
	var centre_c: Vector3 = puddle_c.global_position
	check(puddle_a2.global_position == centre_a and not centre_c.is_equal_approx(centre_a),
		"shared sight: A1 and A2 share the bit-identical centre, C has its own")
	# Every point relative to the REAL centres, at the Walkers' real height.
	var body_y := t_open.global_position.y
	var open_at := _local_point(centre_a, direction, tangent, SHARED_OPEN, body_y)
	var walled_at := _local_point(centre_a, direction, tangent, SHARED_WALLED, body_y)
	var behind_at := _local_point(centre_a, direction, tangent, SHARED_BEHIND, body_y)
	var mover_clear_at := _local_point(centre_a, direction, tangent, SHARED_MOVER_CLEAR, body_y)
	var mover_blocked_at := _local_point(centre_a, direction, tangent, SHARED_MOVER_BLOCKED, body_y)
	var far_origin := _local_point(centre_a, direction, tangent, SHARED_FAR_ORIGIN, centre_a.y)
	place(t_open, open_at)
	place(t_walled, walled_at)
	place(mover, mover_clear_at)
	var radius := (puddle_a1.get("definition") as HazardDefinition).radius
	var body := float(t_open.call(&"get_body_radius"))
	var reach := radius + body
	check(_flat_within(centre_a, open_at, reach) and _flat_within(centre_a, walled_at, reach)
		and _flat_within(centre_a, behind_at, reach) and _flat_within(centre_a, mover_clear_at, reach)
		and _flat_within(centre_a, mover_blocked_at, reach) and _flat_within(centre_c, walled_at, reach)
		and _flat_within(far_origin, open_at, 3.0 + body),
		"shared sight: every staged point lies inside its field with the real body radius (reach %.2f m)" % reach)
	var wall := _thin_wall(arena, centre_a + direction * SHARED_WALL_DEPTH, direction, tangent, SHARED_WALL_HALF_SPAN,
		WORLD_LAYER)
	var gate := _thin_wall(arena, centre_a + direction * SHARED_GATE_DEPTH, direction, tangent, SHARED_WALL_HALF_SPAN, 0)
	await physics(2)
	check(_sight_heights_clear(space, ray, centre_a, open_at) == 3 and _sight_heights_clear(space, ray, centre_a, mover_clear_at) == 3
		and _sight_heights_clear(space, ray, centre_c, walled_at) == 3,
		"shared sight: with the wall present (gate off the WORLD layer) the open lines stay clear")
	ray.from = centre_a + Vector3.UP * 0.9
	ray.to = walled_at + Vector3.UP * 0.9
	var obstruction := space.intersect_ray(ray)
	check(_sight_heights_clear(space, ray, centre_a, walled_at) == 0 and _sight_heights_clear(space, ray, centre_a, mover_blocked_at) == 0
		and _sight_heights_clear(space, ray, centre_a, behind_at) == 0 and _sight_heights_clear(space, ray, far_origin, open_at) == 0
		and not obstruction.is_empty() and obstruction.get("collider") == wall,
		"shared sight: THAT wall blocks A's lines to the walled / behind / mover-blocked points and the far origin's line")
	# ---- PART 1: the memo's own rules through the REAL service methods ----
	var svc := service(arena)
	var consts: Dictionary = (svc.get_script() as Script).get_script_constant_map()
	var seen_clear := int(consts.get("SEEN_CLEAR", -1))
	var seen_blocked := int(consts.get("SEEN_BLOCKED", -1))
	var open_id := t_open.get_instance_id()
	svc.call(&"_forget_observations", true)
	var base := _sight_counters(svc)
	var first_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var again_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var paired := _sight_counters(svc)
	check(seen_clear >= 0 and seen_blocked >= 0 and first_seen == seen_clear and again_seen == seen_clear
		and paired.x - base.x == 1 and paired.y - base.y == 1,
		"MEMO: the identical ray (same space, centre and target point) is cast ONCE and reused once in one generation")
	var other_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, 3.0, far_origin, space))
	var back_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var origins := _sight_counters(svc)
	check(other_seen == seen_blocked and back_seen == seen_clear and origins.x - paired.x == 2 and origins.y == paired.y,
		"DIFFERENT ORIGINS: a blocked origin never reuses the clear ray (and vice versa); each casts its own")
	place(t_open, behind_at)
	svc.call(&"_forget_observations", true)
	var moved_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	place(t_open, open_at)
	svc.call(&"_forget_observations", true)
	var returned_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var moves := _sight_counters(svc)
	check(moved_seen == seen_blocked and returned_seen == seen_clear and moves.x - origins.x == 2 and moves.y == origins.y,
		"TARGET MOVEMENT across a resolve boundary: the position is re-read and a new ray cast (behind the wall blocked, back clear)")
	# A REAL damage call whose callback MOVES the observed target behind the wall.
	svc.call(&"_forget_observations", true)
	var primed_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	hook.set("damage_hook", func() -> void: place(t_open, behind_at))
	var hook_hp := health(hook)
	var before_move := _sight_counters(svc)
	svc.call(&"_hit", hook, 1.0, context_a1)
	var hit_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var after_move := _sight_counters(svc)
	check(int(hook.get("hook_calls")) == 1 and health(hook) < hook_hp,
		"staging: the REAL damage call (EnemyInteractions._hit -> Enemy.take_provenanced_hit) ran the hook inside it")
	check(primed_seen == seen_clear and hit_seen == seen_blocked and after_move.z - before_move.z == 1
		and after_move.x - before_move.x == 1 and after_move.y == before_move.y
		and _sight_heights_clear(space, ray, centre_a, t_open.global_position) == 0,
		"DAMAGE CALLBACK (movement): the clear fact did not survive the damage call; the moved target is re-read and BLOCKED")
	place(t_open, open_at)
	# A REAL damage call whose callback RAISES a wall onto the WORLD layer.
	svc.call(&"_forget_observations", true)
	var gate_primed := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	hook.set("damage_hook", func() -> void: gate.collision_layer = WORLD_LAYER)
	var before_raise := _sight_counters(svc)
	svc.call(&"_hit", hook, 1.0, context_a1)
	var raised_fresh := _sight_heights_clear(space, ray, centre_a, t_open.global_position)
	var raised_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var after_raise := _sight_counters(svc)
	check(gate_primed == seen_clear and int(hook.get("hook_calls")) == 2 and gate.collision_layer == WORLD_LAYER
		and (raised_fresh == 0 or raised_fresh == 3) and raised_seen == (seen_clear if raised_fresh == 3 else seen_blocked)
		and after_raise.x - before_raise.x == 1 and after_raise.y == before_raise.y and after_raise.z - before_raise.z == 1,
		"DAMAGE CALLBACK (collider raised): no reuse after the call; the NEW ray agrees with a fresh physics ray (%s)"
		% ("blocked" if raised_fresh == 0 else "clear"))
	print("info: shared sight: a wall raised inside the damage callback was %s to an immediate physics ray"
		% ("visible" if raised_fresh == 0 else "NOT yet visible"))
	# A REAL damage call whose callback REMOVES that wall again.
	svc.call(&"_forget_observations", true)
	var removal_fresh := _sight_heights_clear(space, ray, centre_a, t_open.global_position)
	var removal_primed := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	hook.set("damage_hook", func() -> void: gate.collision_layer = 0)
	var before_removal := _sight_counters(svc)
	svc.call(&"_hit", hook, 1.0, context_a1)
	var removed_fresh := _sight_heights_clear(space, ray, centre_a, t_open.global_position)
	var removed_seen := int(svc.call(&"_observe_in_field", open_id, 0, null, radius, centre_a, space))
	var after_removal := _sight_counters(svc)
	check(removal_primed == (seen_clear if removal_fresh == 3 else seen_blocked) and int(hook.get("hook_calls")) == 3
		and gate.collision_layer == 0 and (removed_fresh == 0 or removed_fresh == 3)
		and removed_seen == (seen_clear if removed_fresh == 3 else seen_blocked)
		and after_removal.x - before_removal.x == 1 and after_removal.y == before_removal.y
		and after_removal.z - before_removal.z == 1,
		"DAMAGE CALLBACK (collider removed): no reuse after the call; the NEW ray agrees with a fresh physics ray")
	svc.call(&"_forget_observations", true)
	await physics(2)
	check(gate.collision_layer == 0 and _sight_heights_clear(space, ray, centre_a, open_at) == 3,
		"shared sight: the gate is off the WORLD layer again before the resolve run")
	# ---- PART 2: the REAL PLAYING resolve ----
	check(await until(func() -> bool: return active(puddle_a1) and active(puddle_a2) and active(puddle_c), 120),
		"shared sight: all three real puddles turned ACTIVE")
	await physics(10)
	var key_a1 := context_a1.ledger_key
	var key_a2 := context_a2.ledger_key
	var key_c := context_c.ledger_key
	var walled_id := t_walled.get_instance_id()
	var mover_id := mover.get_instance_id()
	var open_a1 := _exposure_of(svc, key_a1, open_id)
	var open_a2 := _exposure_of(svc, key_a2, open_id)
	var walled_c := _exposure_of(svc, key_c, walled_id)
	var walled_record: Variant = svc.call(&"ledger_record", key_c, walled_id)
	check(open_a1 > 0.0 and open_a2 > 0.0 and walled_c > 0.0 and _exposure_of(svc, key_a1, mover_id) > 0.0
		and _exposure_of(svc, key_a2, mover_id) > 0.0 and walled_record is Array
		and svc.call(&"ledger_record", key_a1, walled_id) == null and svc.call(&"ledger_record", key_a2, walled_id) == null,
		"shared sight: the open target and the mover were acquired by A1 and A2, the walled target by C only")
	if not (walled_record is Array):
		return
	var walled_dealt := float(walled_record[1])
	var walled_hp := health(t_walled)
	var before: Dictionary = svc.call(&"snapshot")
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var clear_steps := 0
	var hidden_steps := 0
	var ambiguous := 0
	var mismatched := 0
	var credited_hidden := 0
	var credited_clear_a1 := 0
	var credited_clear_a2 := 0
	# Entered from a physics-frame resume (the await above), so each position
	# set here is the one the next simulated step uses, and the records read
	# after the await reflect exactly that step.
	for index in range(120):
		var hidden := index % 4 >= 2
		place(mover, mover_blocked_at if hidden else mover_clear_at)
		var sight := _sight_heights_clear(space, ray, centre_a, mover.global_position)
		if sight != 0 and sight != 3:
			ambiguous += 1
		var visible := sight == 3
		if visible == hidden:
			mismatched += 1
		if visible:
			clear_steps += 1
		else:
			hidden_steps += 1
		var mover_a1 := _exposure_of(svc, key_a1, mover_id)
		var mover_a2 := _exposure_of(svc, key_a2, mover_id)
		await physics_frame
		var grew_a1 := _exposure_of(svc, key_a1, mover_id) > mover_a1 + 0.000001
		var grew_a2 := _exposure_of(svc, key_a2, mover_id) > mover_a2 + 0.000001
		if not visible:
			if grew_a1 or grew_a2:
				credited_hidden += 1
		else:
			if grew_a1:
				credited_clear_a1 += 1
			if grew_a2:
				credited_clear_a2 += 1
	check(ambiguous == 0 and mismatched == 0 and clear_steps == 60 and hidden_steps == 60,
		"shared sight: nonvacuous mover schedule, every step physics-classified (%d clear, %d occluded, %d ambiguous, %d mismatched)"
		% [clear_steps, hidden_steps, ambiguous, mismatched])
	check(credited_hidden == 0,
		"NEGATIVE shared sight (movement): neither co-centred puddle credited the mover in any occluded step (%d)" % credited_hidden)
	check(credited_clear_a1 == clear_steps and credited_clear_a2 == clear_steps,
		"POSITIVE shared sight (movement): BOTH co-centred puddles credited every clear step (%d / %d of %d)"
		% [credited_clear_a1, credited_clear_a2, clear_steps])
	var open_gain_a1 := _exposure_of(svc, key_a1, open_id) - open_a1
	var open_gain_a2 := _exposure_of(svc, key_a2, open_id) - open_a2
	check(absf(open_gain_a1 - 120.0 * dt) <= 0.001 and absf(open_gain_a2 - 120.0 * dt) <= 0.001,
		"POSITIVE shared sight: the clear target integrated all 120 steps in BOTH co-centred puddles (%.4f / %.4f s)"
		% [open_gain_a1, open_gain_a2])
	var walled_end: Variant = svc.call(&"ledger_record", key_c, walled_id)
	var walled_paid := float(walled_end[1]) - walled_dealt if walled_end is Array else -1.0
	check(svc.call(&"ledger_record", key_a1, walled_id) == null and svc.call(&"ledger_record", key_a2, walled_id) == null
		and walled_paid >= 0.0 and is_equal_approx(walled_hp - health(t_walled), walled_paid),
		"NEGATIVE different origins: A1 / A2 never acquired the walled target; every HP it lost is C's ledger (%.2f HP)"
		% walled_paid)
	var walled_gain := _exposure_of(svc, key_c, walled_id) - walled_c
	check(absf(walled_gain - 120.0 * dt) <= 0.001,
		"POSITIVE different origins: C (clear line) integrated the walled target in all 120 steps (%.4f s)" % walled_gain)
	var after: Dictionary = svc.call(&"snapshot")
	var shared := int(after["sight_rays_shared"]) - int(before["sight_rays_shared"])
	var cast := int(after["sight_rays_cast"]) - int(before["sight_rays_cast"])
	var facts := int(after["sight_checks"]) - int(before["sight_checks"])
	check(shared >= 60 and cast > 0 and cast + shared <= facts and int(after["observation_overflows"]) == 0,
		"REUSE: the real resolve shared identical rays (%d shared, %d cast, %d sight facts), never beyond its facts" % [shared,
		cast, facts])


func _shared_density_case(count: int) -> void:
	# Fix04 PERMANENT CO-CENTRED DENSITY CONTROL (EnemyInteractions 3c): two REAL
	# Bloateds die in one frame at the same point (two real puddles with the
	# bit-identical centre and their own ledgers) over `count` real stationary
	# Walkers (more than one candidate page, so the per-step member pass of BOTH
	# puddles observes the crowd and shares identical rays). Every target must
	# lose EXACTLY 100 HP per puddle (200 HP): same-step reuse never
	# under-credits and never pays more than each puddle's cap.
	var arena: Node = await new_arena(GUNSLINGER)
	var hero: Node3D = arena.player
	var centre: Vector3 = hero.global_position + Vector3(0.0, 0.0, 6.0)
	var source_a := _dying_bloated(arena, centre)
	var source_b := _dying_bloated(arena, centre)
	await frames(2)
	check(source_a != 0 and source_b != 0, "co-centred density %d: two real Bloated sources died in one frame" % count)
	if source_a == 0 or source_b == 0:
		return
	var puddle_a := puddle_of(arena, source_a)
	var puddle_b := puddle_of(arena, source_b)
	var context_a := context_of(puddle_a)
	var context_b := context_of(puddle_b)
	check(context_a != null and context_b != null and context_a.mode == Rules.MODE_EXPOSURE
		and context_b.mode == Rules.MODE_EXPOSURE and context_a.ledger_key != context_b.ledger_key
		and puddle_a.global_position == puddle_b.global_position,
		"co-centred density %d: two real poison puddles with the bit-identical centre and their own ledgers" % count)
	if context_a == null or context_b == null:
		return
	var crowd: Array[Node3D] = []
	var initial: Array[float] = []
	for index in range(count):
		var walker: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0}, centre)
		if walker != null:
			walker.set_physics_process(false)
			crowd.append(walker)
			initial.append(health(walker))
	check(crowd.size() == count, "co-centred density %d: every real target spawned (%d)" % [count, crowd.size()])
	check(await until(func() -> bool: return active(puddle_a) and active(puddle_b), 120),
		"co-centred density %d: both puddles turned ACTIVE" % count)
	var svc := service(arena)
	var before: Dictionary = svc.call(&"snapshot")
	await until(func() -> bool: return not active(puddle_a) and not active(puddle_b), 420)
	var exact := 0
	var worst := 0.0
	for index in range(crowd.size()):
		var lost := initial[index] - health(crowd[index])
		worst = maxf(worst, lost)
		if absf(lost - 2.0 * Rules.POISON_CAP_PER_PUDDLE) <= 0.04:
			exact += 1
	check(exact == count,
		"co-centred density %d: EVERY target lost exactly 100 HP per puddle (200 HP; %d / %d)" % [count, exact, count])
	check(worst <= 2.0 * Rules.POISON_CAP_PER_PUDDLE + 0.001,
		"co-centred density %d: nobody exceeded the two per-puddle caps (%.2f)" % [count, worst])
	var after: Dictionary = svc.call(&"snapshot")
	var shared := int(after["sight_rays_shared"]) - int(before["sight_rays_shared"])
	var cast := int(after["sight_rays_cast"]) - int(before["sight_rays_cast"])
	var facts := int(after["sight_checks"]) - int(before["sight_checks"])
	check(int(after["member_budget_exhausted"]) == 0 and int(after["observation_overflows"]) == 0
		and int(after["max_member_checks_in_step"]) >= 2 * (count - Rules.MAX_CANDIDATES_PER_FIELD)
		and shared > 0 and cast > 0 and cast + shared <= facts and int(after["kills_caused"]) == 0,
		"co-centred density %d: both member passes observed the crowd, identical rays were shared (%d shared, %d cast, %d facts)"
		% [count, shared, cast, facts])


func _density_case(count: int) -> void:
	# Fix01 PERMANENT DENSITY CONTROL (EnemyInteractions EXPOSURE ACCOUNTING):
	# `count` REAL stationary normal Walkers (real director spawns, physics
	# process off so they cannot drift) stacked in ONE real Bloated death
	# puddle (real death, real HazardField phases, the real PLAYING resolve).
	# The dead Bloated is freed FIRST so 240 targets fit the UNCHANGED live cap.
	# Every target must lose EXACTLY the 100 HP cap over the puddle's ACTIVE
	# time (25 HP/s independent of density), never during WARNING / FADING,
	# never beyond the cap, with the per-step work bounds held.
	var arena: Node = await new_arena(GUNSLINGER)
	var offset := Vector3(0.0, 0.0, 6.0)
	var bloated := await kill_bloated_by_hazard(arena, offset)
	var puddle := puddle_of(arena, bloated.get_instance_id())
	var context := context_of(puddle)
	bloated.queue_free()
	await frames(2)
	check(context != null and context.mode == Rules.MODE_EXPOSURE and not active(puddle) and not is_instance_valid(bloated),
		"density %d: a real poison root in WARNING survives its freed source" % count)
	if context == null:
		return
	var center: Vector3 = (arena.player as Node3D).global_position + offset
	var crowd: Array[Node3D] = []
	var initial: Array[float] = []
	for index in range(count):
		var walker: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0}, center)
		if walker != null:
			walker.set_physics_process(false)
			crowd.append(walker)
			initial.append(health(walker))
	var outsider: Node3D = null
	if count < int(arena.director.get("max_enemies")):
		outsider = arena.director.spawn_definition(load(WALKER), {"health_multiplier": 20.0, "xp_reward": 0},
			center + Vector3(4.5, 0.0, 0.0))
		if outsider != null:
			outsider.set_physics_process(false)
	check(crowd.size() == count, "density %d: every real target spawned inside the live cap (%d)" % [count, crowd.size()])
	check(await until(func() -> bool: return active(puddle), 120), "density %d: the puddle turned ACTIVE" % count)
	var warning_clean := true
	for index in range(crowd.size()):
		warning_clean = warning_clean and health(crowd[index]) == initial[index]
	check(warning_clean, "density %d: WARNING damaged nobody" % count)
	await until(func() -> bool: return not active(puddle), 420)
	var exact := 0
	var worst := 0.0
	var at_fade: Array[float] = []
	for index in range(crowd.size()):
		var lost := initial[index] - health(crowd[index])
		worst = maxf(worst, lost)
		at_fade.append(health(crowd[index]))
		if absf(lost - Rules.POISON_CAP_PER_PUDDLE) <= 0.02:
			exact += 1
	check(exact == count, "density %d: EVERY target received exactly the 100 HP cap (%d / %d)" % [count, exact, count])
	check(worst <= Rules.POISON_CAP_PER_PUDDLE + 0.001, "density %d: nobody exceeded the per-puddle cap (%.2f)" % [count, worst])
	await physics(20)
	var fade_clean := true
	for index in range(crowd.size()):
		fade_clean = fade_clean and health(crowd[index]) == at_fade[index]
	check(fade_clean, "density %d: FADING damaged nobody" % count)
	if outsider != null:
		check(health(outsider) == float(outsider.get("max_health")), "density %d: a unit outside the radius was never hit" % count)
	var snapshot: Dictionary = service(arena).call(&"snapshot")
	check(int(snapshot["max_checks_in_step"]) <= Rules.MAX_CHECKS_PER_STEP and int(snapshot["max_hits_in_step"]) <= Rules.MAX_HITS_PER_STEP
		and int(snapshot["max_member_checks_in_step"]) <= Rules.MAX_MEMBER_CHECKS_PER_STEP
		and int(snapshot["member_budget_exhausted"]) == 0 and int(snapshot["kills_caused"]) == 0,
		"density %d: bounded acquisition, damage and member work per step, member pass never truncated, no kill" % count)
	# A step's own page (<= 32 bodies) is credited by its confirmations; every
	# OTHER member must have been observed by that same step's member pass.
	check(int(snapshot["max_member_checks_in_step"]) >= count - Rules.MAX_CANDIDATES_PER_FIELD
		and int(snapshot["exposure_member_steps"]) > 0,
		"density %d: the per-step member pass observed the rest of the crowd in one step (%d checks)" % [count,
		int(snapshot["max_member_checks_in_step"])])


# --------------------------------------------------------------- bosses --

func _piece_point(piece: Node3D, fraction: float) -> Vector3:
	var shape := piece.get("shape") as HazardShape
	var center := piece.global_position
	if shape == null:
		return center
	if shape.kind == HazardShape.Kind.SECTOR:
		var axis := shape.direction()
		return center + Vector3(axis.x, 0.0, axis.y) * shape.radius * fraction
	if shape.kind == HazardShape.Kind.LANE:
		var lane_axis := shape.direction()
		return center + Vector3(lane_axis.x, 0.0, lane_axis.y) * shape.length * fraction
	var angle := shape.start_angle + shape.sweep * 0.5
	return center + Vector3(cos(angle), 0.0, sin(angle)) * (shape.inner_radius + shape.outer_radius) * 0.5


func _best_overlap(list: Array[Node3D]) -> Vector3:
	# A point inside as many pieces of one attack as possible (multipart test).
	var best := _piece_point(list[0], 0.5)
	var best_count := 0
	for piece in list:
		for step_index in range(11):
			var point := _piece_point(piece, float(step_index) / 10.0)
			var count := 0
			for other in list:
				var shape := other.get("shape") as HazardShape
				if shape != null and shape.contains_point(point, 0.0):
					count += 1
			if count > best_count:
				best_count = count
				best = point
	return best


func _all_done(list: Array[Node3D]) -> bool:
	for piece in list:
		if is_instance_valid(piece) and bool(piece.call(&"is_live")):
			return false
	return true


func _real_attack(arena: Node, boss: Node3D, id: StringName, distance: float, bearing: float, victim: Node3D,
		label: String) -> float:
	# One REAL Pursuer attack; the victim stands in the best-overlap point of its
	# pieces during WARNING. Returns the damage taken (or -1 on failure).
	var started: bool = await PursuerFixture.force(self, arena, boss, id, distance, bearing)
	check(started, "%s: the real attack started" % label)
	await frames(2)
	var list := pieces(arena, id)
	if not started or list.is_empty():
		return -1.0
	var serial := int(boss.get("hazard_attack_serial"))
	var same := true
	for piece in list:
		var context := context_of(piece)
		same = same and context != null and context.provenance.attack_id == serial \
			and context.ledger_key == context_of(list[0]).ledger_key and context.mode == Rules.MODE_DISCRETE
	check(same, "%s: all %d pieces share ONE attack identity (serial %d)" % [label, list.size(), serial])
	_last_boss_context = context_of(list[0])
	place(victim, _best_overlap(list))
	var before := health(victim)
	await until(func() -> bool: return _all_done(list), 600)
	await physics(3)
	return before - health(victim)


func _test_bosses() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var victim := spawn(arena, WALKER, Vector3(20.0, 0.0, 20.0), 30.0)
	var boss: Node3D = await PursuerFixture.spawn(self, arena)
	check(boss != null and boss.is_in_group(&"bosses"), "a real Gravebound Pursuer (boss) is live")
	if boss == null:
		return
	var boss_health := health(boss)
	var cleave := await _real_attack(arena, boss, PursuerFixture.CLEAVE, PursuerFixture.CLEAVE_RANGE,
		PursuerFixture.CLEAVE_BEARING, victim, "cleave")
	check(is_equal_approx(cleave, Rules.BOSS_HIT_DAMAGE), "cleave: exactly 100 HP once (%.2f)" % cleave)
	# SELF (production path): the cleave is centred on its own boss. The service
	# skips the effect's OWNER before any boss filter, so this proves self
	# refusal only; the different-source boss immunity is proven separately
	# below (its counter must not be claimed from a self case).
	check(health(boss) == boss_health and int(service(arena).get("bosses_skipped")) == 0,
		"the boss inside its own cleave is never damaged (skipped as the owner; no foreign field reached it)")
	var again := await _real_attack(arena, boss, PursuerFixture.CLEAVE, PursuerFixture.CLEAVE_RANGE,
		PursuerFixture.CLEAVE_BEARING, victim, "cleave 2")
	check(is_equal_approx(again, Rules.BOSS_HIT_DAMAGE), "a genuine LATER cleave hits again (%.2f)" % again)
	var furrow := await _real_attack(arena, boss, PursuerFixture.FURROW, PursuerFixture.FURROW_RANGE,
		PursuerFixture.FURROW_BEARING, victim, "furrow")
	check(is_equal_approx(furrow, Rules.BOSS_HIT_DAMAGE), "furrow: overlapping lanes still 100 HP once (%.2f)" % furrow)
	var ring := await _real_attack(arena, boss, PursuerFixture.RING, PursuerFixture.RING_RANGE,
		PursuerFixture.RING_BEARING, victim, "ring")
	check(is_equal_approx(ring, Rules.BOSS_HIT_DAMAGE), "ring: 100 HP once (%.2f)" % ring)
	# Direct offers into the REAL boss receiver (Enemy.take_provenanced_hit).
	# SELF: the frozen context of its own last real attack (survives the freed
	# pieces). TargetPolicy refuses self (never self) BEFORE the receiver's
	# immunity rule, so only the policy refusal counter moves.
	var any_context := _last_boss_context
	var refused_before := int(boss.get("enemy_effects_refused"))
	var offers_before := int(boss.get("provenance_offers_refused"))
	var self_before := health(boss)
	if any_context != null:
		check(any_context.owner_id == boss.get_instance_id()
			and not bool(boss.call(&"take_provenanced_hit", 100.0, any_context.provenance)) and health(boss) == self_before
			and int(boss.get("provenance_offers_refused")) == offers_before + 1
			and int(boss.get("enemy_effects_refused")) == refused_before,
			"SELF: the boss's own field provenance is refused by its policy (never self), not by the immunity rule")
	else:
		check(false, "a field context to offer the boss")
	# DIFFERENT SOURCE: an enemy-owned hit of ANOTHER real enemy under the real
	# field policy, which explicitly permits enemy DAMAGE on this boss's id. The
	# boss receiver refuses it by its immunity (enemy_effects_refused), with any
	# damage kind (a player weapon kind included).
	var donor_id := victim.get_instance_id()
	var foreign := HitProvenance.new(CombatTeam.ENEMY, donor_id, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON, 0, 0,
		CombatTeam.ENEMY, donor_id, 1, 0, Rules.field_policy() as TargetPolicy)
	var foreign_melee := HitProvenance.new(CombatTeam.ENEMY, donor_id, DamageSource.MELEE, &"", Rules.ATTACK_KEY_BOSS_GROUND,
		0, 0, CombatTeam.ENEMY, donor_id, 1, 0, Rules.field_policy() as TargetPolicy)
	check(foreign.permits(CombatTeam.ENEMY, boss.get_instance_id(), CombatTeam.EFFECT_DAMAGE)
		and foreign_melee.permits(CombatTeam.ENEMY, boss.get_instance_id(), CombatTeam.EFFECT_DAMAGE),
		"precondition: the different-source policy explicitly permits enemy DAMAGE on the boss")
	var immune_before := int(boss.get("enemy_effects_refused"))
	var policy_before := int(boss.get("provenance_offers_refused"))
	var foreign_before := health(boss)
	check(not bool(boss.call(&"take_provenanced_hit", 100.0, foreign)) and not bool(boss.call(&"take_provenanced_hit", 100.0,
		foreign_melee)) and health(boss) == foreign_before and int(boss.get("enemy_effects_refused")) == immune_before + 2
		and int(boss.get("provenance_offers_refused")) == policy_before,
		"DIFFERENT SOURCE: the boss receiver refuses both permitted enemy-owned hits by immunity (counted twice, no damage)")
	# Staged recipes through the SAME boss's real signals (see the header).
	boss.set("player", null)
	boss.set("cooldown_remaining", 1.0e6)
	var anchor: Vector3 = (arena.player as Node3D).global_position + Vector3(-12.0, 0.0, -6.0)
	var slam_victim := spawn(arena, WALKER, Vector3(-11.5, 0.0, -6.0), 30.0)
	var pool_victim := spawn(arena, WALKER, Vector3(-11.6, 0.0, 6.0), 30.0)
	var quake_victim := spawn(arena, WALKER, Vector3(-6.0, 0.0, -14.0), 30.0)
	await physics(2)
	boss.set("hazard_attack_serial", int(boss.get("hazard_attack_serial")) + 1)
	boss.emit_signal(&"hazard_requested", load(SLAM), anchor)
	boss.emit_signal(&"hazard_requested", load(PULSE), anchor + Vector3(1.0, 0.0, 0.0))
	place(slam_victim, anchor + Vector3(0.5, 0.0, 0.0))
	await frames(2)
	var slam_pieces := pieces(arena, &"boss_slam")
	slam_pieces.append_array(pieces(arena, &"boss_pulse"))
	check(slam_pieces.size() >= 2 and context_of(slam_pieces[0]) != null and context_of(slam_pieces[1]) != null
		and context_of(slam_pieces[0]).ledger_key == context_of(slam_pieces[1]).ledger_key, "slam centre + pulse: one attack ledger")
	var slam_before := health(slam_victim)
	var slam_warning_clean := true
	while not slam_pieces.is_empty() and is_instance_valid(slam_pieces[0]) and int(slam_pieces[0].get("phase")) == 0:
		await physics_frame
		slam_warning_clean = slam_warning_clean and health(slam_victim) == slam_before
	check(slam_warning_clean, "the slam WARNING never damages")
	await until(func() -> bool: return _all_done(slam_pieces), 240)
	check(is_equal_approx(slam_before - health(slam_victim), Rules.BOSS_HIT_DAMAGE), "slam + overlapping pulse: 100 HP once")
	boss.set("hazard_attack_serial", int(boss.get("hazard_attack_serial")) + 1)
	boss.emit_signal(&"hazard_requested", load(SLAM), anchor)
	await frames(2)
	var later := pieces(arena, &"boss_slam")
	await until(func() -> bool: return _all_done(later), 240)
	check(is_equal_approx(slam_before - health(slam_victim), 2.0 * Rules.BOSS_HIT_DAMAGE), "a later slam (new serial) hits again")
	# Weeping Pool: two overlapping pools of one volley, persistent once per second.
	var pool_point := (arena.player as Node3D).global_position + Vector3(-12.0, 0.0, 6.0)
	boss.set("hazard_attack_serial", int(boss.get("hazard_attack_serial")) + 1)
	boss.emit_signal(&"hazard_requested", load(POOL), pool_point)
	boss.emit_signal(&"hazard_requested", load(POOL), pool_point + Vector3(0.8, 0.0, 0.0))
	place(pool_victim, pool_point + Vector3(0.4, 0.0, 0.0))
	await frames(2)
	var pools := pieces(arena, &"saint_pool")
	check(pools.size() == 2 and context_of(pools[0]) != null and context_of(pools[0]).mode == Rules.MODE_PERSISTENT,
		"two Weeping Pools with a persistent context")
	var pool_before := health(pool_victim)
	await until(func() -> bool: return _all_done(pools), 240)
	check(is_equal_approx(pool_before - health(pool_victim), Rules.BOSS_HIT_DAMAGE),
		"overlapping pools of one volley: 100 HP once within the 1 s interval")
	# Grave Quake: two overlapping arcs of one attack.
	var quake := HazardDefinition.new()
	quake.id = &"abomination_quake"
	quake.hp_damage = 40.0
	quake.active_seconds = 0.5
	var center := (arena.player as Node3D).global_position + Vector3(-6.0, 0.0, -18.0)
	boss.set("hazard_attack_serial", int(boss.get("hazard_attack_serial")) + 1)
	var arc_a := HazardShape.arc(Vector2(center.x, center.z), 3.0, 5.0, 0.8, 1.4)
	arc_a.style = HazardShape.Style.QUAKE
	var arc_b := HazardShape.arc(Vector2(center.x, center.z), 3.5, 5.5, 1.0, 1.2)
	arc_b.style = HazardShape.Style.QUAKE
	boss.emit_signal(&"shaped_hazard_requested", quake, arc_a)
	boss.emit_signal(&"shaped_hazard_requested", quake, arc_b)
	place(quake_victim, center + Vector3(cos(1.5), 0.0, sin(1.5)) * 4.2)
	await frames(2)
	var bands := pieces(arena, &"abomination_quake")
	check(bands.size() == 2 and context_of(bands[0]) != null and context_of(bands[0]).ledger_key == context_of(bands[1]).ledger_key,
		"two quake bands of one attack")
	var quake_before := health(quake_victim)
	await until(func() -> bool: return _all_done(bands), 240)
	check(is_equal_approx(quake_before - health(quake_victim), Rules.BOSS_HIT_DAMAGE), "overlapping quake bands: 100 HP once")
	# FADING never damages: a fresh unit placed into a fading piece.
	boss.set("hazard_attack_serial", int(boss.get("hazard_attack_serial")) + 1)
	boss.emit_signal(&"hazard_requested", load(SLAM), anchor)
	await frames(2)
	var fading := pieces(arena, &"boss_slam")
	var fresh := spawn(arena, WALKER, Vector3(30.0, 0.0, 30.0), 30.0)
	await until(func() -> bool: return not fading.is_empty() and is_instance_valid(fading[0]) and int(fading[0].get("phase")) == 2, 240)
	place(fresh, anchor)
	var fresh_before := health(fresh)
	await physics(10)
	check(health(fresh) == fresh_before, "a FADING piece never damages")
	check(health(boss) == boss_health, "the boss never took damage from any enemy field")
	check(int(arena.kill_count) == 0 and int(arena.assist_kills) == 0, "no kill or assist credit from boss fields")


# ---------------------------------------------------------------- chain --

func _test_chain() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var a := spawn(arena, BLOATED, Vector3(0.0, 0.0, 6.0))
	var b := spawn(arena, BLOATED, Vector3(2.0, 0.0, 6.0))
	var c := spawn(arena, WALKER, Vector3(4.0, 0.0, 6.0), 1.0, DamageSource.PROVENANCE_REGULAR, 1)
	await physics(2)
	a.set("health", 0.5)
	b.set("health", 10.0)
	c.set("health", 10.0)
	var a_id := a.get_instance_id()
	var b_id := b.get_instance_id()
	fire_primary(arena, aim(arena, a))
	check(await until(func() -> bool: return not alive(a), 90), "the player's shot killed Bloated A")
	await frames(2)
	var coin_after_a: int = arena.coins.rng.state
	var medkit_after_a: int = arena.medkits.rng.state
	var kills_after_a := int(arena.kill_count)
	var direct_after_a := int(arena.direct_weapon_kills)
	var reported_after_a := int(arena.ultimates.get("kills_reported"))
	var economy_after_a := int(arena.progress_run.get("economy_kills")) if arena.progress_run != null else 0
	var shards_after_a: int = arena.shards.live_count()
	var a_context := context_of(puddle_of(arena, a_id))
	check(a_context != null and a_context.generation == 0 and a_context.is_player_caused(), "A: a player-caused root")
	check(await until(func() -> bool: return not alive(b), 300), "A's poison killed Bloated B")
	var b_kill := killing_hit(b)
	check(b_kill != null and b_kill.attack_key == Rules.ATTACK_KEY_POISON and b_kill.generation == 0
		and b_kill.chain_root_id == a_context.root_token and b_kill.source_id == a_id, "B died by A's frozen poison")
	await frames(2)
	var b_context := context_of(puddle_of(arena, b_id))
	check(b_context != null and b_context.generation == 1 and b_context.root_token == a_context.root_token
		and b_context.provenance.instigator_id == arena.player.get_instance_id(), "B's puddle: generation 1, the player instigator CARRIED")
	check(await until(func() -> bool: return not alive(c), 300), "B's poison killed Walker C")
	var c_kill := killing_hit(c)
	check(c_kill != null and c_kill.generation == 1 and c_kill.source_id == b_id and c_kill.is_player_instigated()
		and not c_kill.is_player_source(), "C's killing hit: enemy-owned, player-instigated, generation 1")
	await frames(2)
	check(int(arena.causal_chain_kills) == 2 and int(arena.kill_count) == kills_after_a + 2, "B and C: two causal kill credits")
	check(int(arena.direct_weapon_kills) == direct_after_a, "no direct weapon kill for the chain")
	check(int(arena.ultimates.get("kills_reported")) == reported_after_a, "the Ultimate controller never saw the chain kills")
	check(arena.coins.rng.state == coin_after_a and arena.medkits.rng.state == medkit_after_a,
		"no Coin and no medkit roll for the chain (their streams untouched)")
	if arena.progress_run != null:
		check(int(arena.progress_run.get("economy_kills")) == economy_after_a, "no Skill Point kill unit for the chain")
	else:
		check(true, "no progress run in this staging")
	check(arena.shards.live_count() >= shards_after_a, "C's XP became a shard (B's xp is 0 here)")
	check(int(arena.combat.soul_kills_reported) == 0, "no weapon proc (Soul Harvest)")
	check(bool(c.get("enemy_reward_claimed")) if is_instance_valid(c) else true, "C's reward was preclaimed once")
	var chain: Dictionary = (service(arena).call(&"snapshot") as Dictionary)["chain"]
	check(int(chain["admitted"]) >= 2 and int(service(arena).get("descendants_admitted")) >= 1, "the chain budget admitted the follow-up")


# -------------------------------------------------------------- rewards --

func _direct_kill(character: int, label: String) -> void:
	var arena: Node = await new_arena(character)
	var hero: Node3D = arena.player
	var offset := Vector3(0.0, 0.0, 1.4) if character == REAPER else Vector3(0.0, 0.0, 4.0)
	var walker := spawn(arena, WALKER, offset, 1.0, DamageSource.PROVENANCE_REGULAR, 1)
	await physics(2)
	walker.set("health", 0.5)
	var kills := int(arena.kill_count)
	var direct := int(arena.direct_weapon_kills)
	var coin_state: int = arena.coins.rng.state
	hero.set("shot_cooldown", 0.0)
	hero.call(&"_perform_attack", aim(arena, walker))
	check(await until(func() -> bool: return not alive(walker), 90), "%s: the direct attack killed the Walker" % label)
	check(int(arena.kill_count) == kills + 1 and int(arena.direct_weapon_kills) == direct + 1,
		"%s: the UNCHANGED pipeline counts one direct kill" % label)
	check(arena.coins.rng.state != coin_state and int(arena.causal_chain_kills) == 0 and int(arena.assist_kills) == 0,
		"%s: the direct kill rolled its Coin as before; no new route" % label)


func _test_rewards() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var victim := spawn(arena, WALKER, Vector3(0.6, 0.0, 6.0), 1.0, DamageSource.PROVENANCE_REGULAR, 1)
	await physics(2)
	victim.set("health", 6.0)
	var replays := [0]
	victim.connect(&"defeated", func(enemy: Node3D) -> void:
		replays[0] += 1
		if replays[0] == 1:
			arena.on_enemy_defeated(enemy))
	var bloated := await kill_bloated_by_hazard(arena, Vector3(0.0, 0.0, 6.0))
	var kills := int(arena.kill_count)
	var runtime := int(arena.progress_run.get("runtime_kills")) if arena.progress_run != null else 0
	var shards: int = arena.shards.live_count()
	var states := rng_states(arena)
	check(context_of(puddle_of(arena, bloated.get_instance_id())) != null, "a pure enemy poison root exists")
	check(await until(func() -> bool: return not alive(victim), 240), "the pure enemy poison killed the Walker")
	await frames(2)
	check(int(arena.kill_count) == kills and int(arena.enemy_effect_kills_unrewarded) == 1, "pure enemy kill: no kill credit")
	check(arena.shards.live_count() == shards, "pure enemy kill: no XP shard")
	check(rng_states(arena) == states, "pure enemy kill: no Coin / medkit / Cure / Resonance roll (neutral RNG)")
	if arena.progress_run != null:
		check(int(arena.progress_run.get("runtime_kills")) == runtime, "pure enemy kill: no run statistic")
	else:
		check(true, "no progress run in this staging")
	check(int(arena.enemy_effect_notices_refused) == 1, "the reentrant notice from a defeated listener was refused once")
	if is_instance_valid(victim):
		arena.on_enemy_defeated(victim)
	check(int(arena.enemy_effect_notices_refused) == (2 if is_instance_valid(victim) else 1) and int(arena.kill_count) == kills,
		"a replayed notice changes nothing")
	check(int(arena.assist_kills) == 0 and int(arena.causal_chain_kills) == 0, "no assist / causal credit")
	await _direct_kill(GUNSLINGER, "Gunslinger")
	await _direct_kill(SCATTERGUNNER, "Scattergunner")
	await _direct_kill(REAPER, "Desert Reaper")
	await _proc_boundary(false)
	await _proc_boundary(true)


func _proc_boundary(player_source: bool) -> void:
	# Fix01 PROC PERMISSION through the REAL kill pipeline (Desert Reaper, so
	# Soul Harvest is live). The SAME positive MELEE identity shape under an
	# explicit same-team DAMAGE policy kills a Powder-marked victim carrying a
	# spreadable primary bleed; only the source team differs. Enemy-owned: the
	# enemy-field branch withholds every proc (cleanup only: the claim is
	# consumed, the residual bleed released, the mark removed WITHOUT a blast).
	# PLAYER: the unchanged legacy pipeline fires all three procs.
	var label := "PLAYER MELEE" if player_source else "enemy-owned MELEE"
	var arena: Node = await new_arena(REAPER)
	var victim := spawn(arena, WALKER, Vector3(6.0, 0.0, 0.0), 1.0, DamageSource.PROVENANCE_REGULAR, 1)
	var donor := spawn(arena, WALKER, Vector3(9.0, 0.0, 0.0), 20.0)
	await physics(2)
	# Fix02 LOAD ORDER: a runtime Node boundary, never the CombatController
	# global class (a main-script type annotation would compile it, and its
	# GameAudio-dependent dependencies, before the autoloads are registered).
	var combat: Node = arena.combat
	var payload := AttackPayload.new()
	payload.powder_mark_fraction = 1.0
	payload.reference_damage = 10.0
	payload.powder_mark_radius = 2.0
	for attack in range(1, 4):
		payload.attack_id = attack
		combat.powder_marks.register_contact(victim, payload, combat.effects)
	var bled := bool(victim.call(&"apply_bleed", 30.0, 3.0, 1, 2, 2.0))
	check(combat.powder_marks.is_marked(victim) and bled, "%s: the victim is Powder-marked and carries a spreadable bleed" % label)
	var source_id: int = (arena.player as Node3D).get_instance_id() if player_source else donor.get_instance_id()
	var team := CombatTeam.PLAYER if player_source else CombatTeam.ENEMY
	var policy := TargetPolicy.new(CombatTeam.team_bit(CombatTeam.ENEMY), CombatTeam.EFFECT_DAMAGE, CombatTeam.EFFECT_DAMAGE, 0)
	var hit := HitProvenance.new(team, source_id, DamageSource.MELEE, &"unknown", &"fix01_proc_control", 911, 912, team,
		source_id, 912, 0, policy)
	var soul := int(combat.soul_kills_reported)
	var handled := int(combat.death_procs_handled)
	var withheld := int(combat.death_procs_withheld)
	var released := int(combat.bleed_residue_released)
	# Fix03: an explicit typed conversion (the dynamic Node boundary yields a
	# Variant, whose type `:=` cannot infer).
	var spreads: int = int(combat.bleed_spread.pending_count())
	var blasts := int(combat.powder_marks.explosions_queued)
	var consumed := int(combat.powder_marks.marks_consumed_without_blast)
	check(bool(victim.call(&"take_provenanced_hit", LETHAL_HIT, hit)), "%s: the lethal hit is accepted" % label)
	if player_source:
		check(int(combat.soul_kills_reported) == soul + 1 and int(combat.death_procs_handled) == handled + 1
			and int(combat.death_procs_withheld) == withheld, "positive control: a PLAYER MELEE kill fires Soul Harvest (unchanged)")
		check(combat.bleed_spread.pending_count() == spreads + 1 and int(combat.bleed_residue_released) == released,
			"positive control: its residual primary bleed is queued to spread")
		check(not combat.powder_marks.is_marked(victim) and int(combat.powder_marks.explosions_queued) == blasts + 1
			and int(combat.powder_marks.marks_consumed_without_blast) == consumed, "positive control: its Powder Mark detonates")
		return
	check(int(combat.soul_kills_reported) == soul and int(combat.death_procs_handled) == handled + 1
		and int(combat.death_procs_withheld) == withheld + 1,
		"negative: an enemy-owned MELEE kill fires NO Soul Harvest; its claim is consumed as cleanup")
	check(int(combat.bleed_residue_released) == released + 1 and combat.bleed_spread.pending_count() == spreads
		and (victim.get("death_bleed_residue") as Dictionary).is_empty(), "negative: the residual bleed is released, never spread")
	check(not combat.powder_marks.is_marked(victim) and int(combat.powder_marks.marks_consumed_without_blast) == consumed + 1
		and int(combat.powder_marks.explosions_queued) == blasts and combat.powder_marks.pending_count() == 0,
		"negative: the Powder Mark is removed WITHOUT a blast")
	combat.on_kill_accepted(victim)
	check(int(combat.soul_kills_reported) == soul and int(combat.death_procs_handled) == handled + 1,
		"negative: a later default-permission notice finds the claim consumed (once only, no late proc)")
	check(int(arena.kill_count) == 0 and int(arena.direct_weapon_kills) == 0 and int(arena.enemy_effect_kills_unrewarded) == 1,
		"negative: the enemy-owned kill is world bookkeeping only (no kill / direct credit)")


# --------------------------------------------------------------- assist --

func _test_assist() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var first := spawn(arena, WALKER, Vector3(-1.5, 0.0, 5.0), 20.0, DamageSource.PROVENANCE_REGULAR, 1)
	var second := spawn(arena, WALKER, Vector3(1.5, 0.0, 5.0), 20.0, DamageSource.PROVENANCE_REGULAR, 1)
	var donor := await kill_bloated_by_hazard(arena, Vector3(-20.0, 0.0, -20.0))
	var donor_context := context_of(puddle_of(arena, donor.get_instance_id()))
	check(donor_context != null and not donor_context.is_player_caused(), "a real PURE enemy provenance to finish with")
	if donor_context == null:
		return
	var prov := donor_context.provenance
	check(int(first.call(&"last_player_hit_step")) == -1, "no player hit yet")
	var start := health(first)
	fire_primary(arena, aim(arena, first))
	check(await until(func() -> bool: return health(first) < start, 90), "a real player bullet hit the first Walker")
	var hit_step := int(first.call(&"last_player_hit_step"))
	check(hit_step >= 0, "the accepted player hit stamped the active clock")
	first.call(&"take_hit", 0.0)
	first.call(&"take_provenanced_hit", 5.0, prov)
	check(int(first.call(&"last_player_hit_step")) == hit_step, "zero damage and enemy damage never refresh the window")
	fire_primary(arena, aim(arena, second))
	await until(func() -> bool: return health(second) < float(second.get("max_health")), 90)
	var second_step := int(second.call(&"last_player_hit_step"))
	second.call(&"take_attributed_hit", 1.0, DamageSource.MELEE)
	check(int(second.call(&"last_player_hit_step")) >= second_step, "a legacy player-family hit refreshes (positive control)")
	second_step = int(second.call(&"last_player_hit_step"))
	var paused_at := clock(arena)
	paused = true
	await frames(40)
	check(clock(arena) == paused_at, "pausing never ages the window")
	paused = false
	await until(func() -> bool: return clock(arena) - hit_step >= 300, 400)
	check(clock(arena) - hit_step == 300, "the first Walker reached EXACTLY 300 active steps")
	first.call(&"take_provenanced_hit", LETHAL_HIT, prov)
	var first_death: DeathContext = first.call(&"get_death_context")
	check(first_death != null and first_death.player_assist_qualified(), "300 steps (5 s): the assist is frozen at death (inclusive)")
	await until(func() -> bool: return clock(arena) - second_step >= 301, 400)
	check(clock(arena) - second_step == 301, "the second Walker reached 301 active steps")
	var assists := int(arena.assist_kills)
	second.call(&"take_provenanced_hit", LETHAL_HIT, prov)
	var second_death: DeathContext = second.call(&"get_death_context")
	check(second_death != null and not second_death.player_assist_qualified(), "301 steps: no assist (exclusive)")
	await frames(2)
	check(int(arena.assist_kills) == assists and int(arena.enemy_effect_kills_unrewarded) >= 1, "301 steps: a pure enemy kill")
	check(int(arena.assist_kills) == 1 and int(arena.kill_count) == 1, "the assist earned assist credit, NO kill credit (only the donor counted)")
	var old_service := service(arena)
	var old_step := clock(arena)
	var restarted: Node = await new_arena(GUNSLINGER)
	check(service(restarted) != old_service and clock(restarted) < old_step, "a restart starts a NEW active clock")


# -------------------------------------------------------------- budgets --

func _test_budgets() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	# 40 walkers in ONE puddle: more than one candidate page.
	var crowd: Array[Node3D] = []
	for index in range(40):
		var ring := float(index % 8) / 8.0 * TAU
		var radius := 0.5 + 0.35 * floorf(float(index) / 8.0)
		crowd.append(spawn(arena, WALKER, Vector3(cos(ring) * radius, 0.0, 6.0 + sin(ring) * radius), 20.0))
	await physics(2)
	var bloated := await kill_bloated_by_hazard(arena, Vector3(0.0, 0.0, 6.0))
	var puddle := puddle_of(arena, bloated.get_instance_id())
	await until(func() -> bool: return active(puddle), 120)
	await physics(90)
	var touched := 0
	for walker in crowd:
		if health(walker) < float(walker.get("max_health")):
			touched += 1
	check(touched == 40, "all 40 crowded walkers were covered by the paging sweep (%d)" % touched)
	var snapshot: Dictionary = service(arena).call(&"snapshot")
	check(int(snapshot["max_checks_in_step"]) <= Rules.MAX_CHECKS_PER_STEP, "candidate checks per step bounded")
	check(int(snapshot["max_hits_in_step"]) <= Rules.MAX_HITS_PER_STEP, "damage calls per step bounded")
	check(int(snapshot["exposure_member_steps"]) > 0 and int(snapshot["exposure_confirmations"]) > 0
		and int(service(arena).call(&"sweep_count", context_of(puddle).effect_id)) > 1,
		"40 bodies need more than one page: acquired members are integrated per step between their sweep confirmations")
	# A dense burst: 20 Bloated deaths in ONE synchronous step.
	var burst: Array[Node3D] = []
	for index in range(20):
		burst.append(spawn(arena, BLOATED, Vector3(-10.0 + float(index % 5) * 1.5, 0.0, -8.0 - floorf(float(index) / 5.0) * 1.5)))
	await physics(2)
	for bloat in burst:
		bloat.call(&"take_hit", LETHAL_HIT)
	check(int(arena.hazards.pending_count()) <= 16, "HazardField keeps its 16 pending requests per frame")
	var chain: Dictionary = (service(arena).call(&"snapshot") as Dictionary)["chain"]
	check(int(chain["step_used"]) <= Rules.MAX_CHAIN_EFFECTS_PER_STEP and int(chain["roots"]) <= Rules.MAX_TRACKED_ROOTS,
		"chain admissions per step and tracked roots bounded")
	await frames(3)
	check(arena.hazards.get_child_count() <= 12, "HazardField keeps its 12 node cap")
	await physics(240)
	var released: Dictionary = (service(arena).call(&"snapshot") as Dictionary)["chain"]
	check(int(released["roots_released"]) > 0, "finished roots were released (no permanent saturation)")
	var later_bloated := await kill_bloated_by_hazard(arena, Vector3(12.0, 0.0, 0.0))
	check(context_of(puddle_of(arena, later_bloated.get_instance_id())) != null, "a later root still opens after many chains")
	# Queue invalidation inside a kill callback: travel clears mid-step.
	await physics(400)
	var victims: Array[Node3D] = []
	for index in range(3):
		var walker := spawn(arena, WALKER, Vector3(0.4 * float(index), 0.0, -20.0), 1.0)
		victims.append(walker)
	await physics(2)
	for walker in victims:
		walker.set("health", 1.0)
	var clears := [0]
	for walker in victims:
		walker.connect(&"defeated", func(_enemy: Node3D) -> void:
			if clears[0] == 0:
				clears[0] += 1
				arena.combat.cancel_hostile_for_travel())
	var epoch: int = int((service(arena).call(&"snapshot") as Dictionary)["chain"]["epoch"])
	var trap := await kill_bloated_by_hazard(arena, Vector3(0.4, 0.0, -20.0))
	var trap_id := trap.get_instance_id()
	var trap_piece := puddle_of(arena, trap_id)
	await until(func() -> bool: return clears[0] > 0, 240)
	# SAFE FACTS right after the reentrant clear (same step, every body still
	# valid): who died, the frozen killing hit of that ONE corpse, and the
	# legitimate live survivors. Afterwards ONLY the survivors are inspected;
	# the corpse may be freed by its own death sequence at any later step.
	var dead := 0
	var survivors: Array[Node3D] = []
	var corpse_hit: HitProvenance = null
	for walker in victims:
		if alive(walker):
			survivors.append(walker)
		else:
			dead += 1
			corpse_hit = killing_hit(walker)
	check(clears[0] == 1 and dead == 1, "the travel clear inside the first kill stopped the rest of that step (%d dead)" % dead)
	check(survivors.size() == victims.size() - 1 and survivors.size() == 2,
		"exactly one death: the two other units are legitimate live survivors")
	var trap_context := context_of(trap_piece)
	check(corpse_hit != null and trap_context != null and corpse_hit.attack_key == Rules.ATTACK_KEY_POISON
		and corpse_hit.source_id == trap_id and corpse_hit.chain_root_id == trap_context.root_token,
		"the one death's frozen killing hit is the trap puddle's own poison (old epoch root)")
	check(int((service(arena).call(&"snapshot") as Dictionary)["chain"]["epoch"]) > epoch, "a new epoch began")
	var survivors_health: Array[float] = []
	for walker in survivors:
		survivors_health.append(health(walker))
	await physics(60)
	var unchanged := true
	for index in range(survivors.size()):
		unchanged = unchanged and alive(survivors[index]) and health(survivors[index]) == survivors_health[index]
	check(unchanged and active(trap_piece), "the stale piece is still ACTIVE but never damages again")
	check(int(service(arena).get("stale_fields_skipped")) > 0, "stale pieces are skipped by epoch")
