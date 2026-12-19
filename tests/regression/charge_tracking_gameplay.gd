extends SceneTree

# ---------------------------------------------------------------------------
# CHARGE TRACKING GAMEPLAY (docs/ARCHITECTURE.md "Charge tracking"):
# the REAL production attackers through the real game. Real composed arenas,
# real SpawnDirector spawns (every attacker bound to the run's services), the
# real Jackal / Scarab / Dune Abomination / Thirsting Saint state machines,
# real move_and_slide physics, the ONE player judge (Arena poll), the real
# Enemy hit / death transaction and the Arena's ONE kill pipeline. Headless.
#
#   jackal     left / right far-side players: the real sprint turns towards
#              them ONLY in the first third, every step at most 75 deg/s x dt,
#              nothing after the lock, the total = rate x window time at 30 /
#              60 / 120 Hz; an on-axis player keeps the heading bit-identical;
#              a strafing (moving) player: reversals inside the budget; the
#              path length stays within the 8 m budget
#   contact    EARLY CORRECTION: a player beside the old straight lane but on
#              the actual curve is hit (25 HP, once) while a Walker standing on
#              the OLD straight chord is not touched; the SAME staging with
#              tracking disabled on that Jackal's frozen copy misses the player
#              and shoves the chord Walker (real control); LATE DODGE: a player
#              who steps aside after the lock is missed; one accepted hit
#              despite an immunity reset and a reentrant judge; a thin real
#              WORLD wall between the stopped Jackal and the player blocks the
#              swept contact (sight); the stagger counter voids the contact.
#              Passive bystander: the unrelated chord Walker (1.4 m from the player,
#              inside its own melee start range) keeps its body, terrain and
#              shove receiver but ONLY its own attack scheduler is parked
#              (passive_bystander: AttackPhase.prime_cooldown); the ONE accepted
#              hit's source is exactly the staged Jackal, the control has none
#   shove      a Jackal shoves a normal unit ONCE (0.8 m x (1 - resistance),
#              along the heading, zero damage, no hit record, no reward); ONE
#              shove per charge: the overtaken unit re-swept by later actual segments of the
#              SAME charge (the test's own geometry) keeps its one shove and its
#              HP, the retained ledger (closed epoch == the charge's flight)
#              holds it, a genuinely later charge shoves it once more; an
#              immovable Tank is not moved, a shove into a real wall is clipped
#              by terrain and hurts nobody
#   scarab     the real bite lunge: 0.7 m nominal over the 0.16 s strike at 30 /
#              60 / 120 Hz, early correction <= 9.6 deg towards a side-stepping
#              player (sign per side), locked afterwards, staged warning
#              (possible / locked / done), the tracked aim accepts a point the
#              old fixed aim rejects, ONE accepted 10 HP bite only in the final
#              0.10 s, a late dodge is missed, no enemy damage or shove (passive
#              bystander: the physical bystander Walker's own scheduler is parked, so
#              the global melee service ends with zero held slots)
#   bosses     the real Burrowing Charge and Mirror Lunge: budget-bound turns
#              (18 / 22 deg) only inside 35 % / 25 % of the sprint, aim_origin
#              kept, 40 HP player hit once; 100 HP once per normal unit,
#              shoves by resistance, the boss itself and another boss immune;
#              once per charge: units re-swept by the SAME sprint take no second hit
#              or shove, the retained ledger is exactly {Walker, Tank}, a new
#              charge opens a new epoch
#   rewards    enemy-interaction reward routes for charge kills: a pure enemy kill (NONE: no
#              XP, kill, Coin or roll), a player-assisted kill (ASSIST: XP and
#              assist credit, no kill credit), a charge-killed Bloated roots an
#              ENEMY poison chain (never player credit)
#   lifecycle  pause freezes motion / tracking, travel and result cancel the
#              running charge (no contact, ledger closed, fan hidden, group
#              left), death mid-sprint, a target freed / killed inside a damage
#              callback, no slot / group leaks
#   density    a real boss sprint through a dense crowd (up to the 240 live
#              cap): every unit really swept (test's own geometry oracle with a
#              tolerance) is hit exactly once (100 HP), nobody outside, bounded
#              per-step work (<= 256 candidates, never more rays than
#              candidates, no drain rays), no budget refusal, nothing carried
#              over; measured values reported
#   retirement (attack epochs) REAL owners: a finished Jackal charge's
#              flight id can never reopen its ledger, a later genuine charge
#              opens fresh and shoves again; an OLDER begin() during a running
#              boss sprint keeps the newer ledger (still exactly one 100 HP
#              hit); a stale impact call after a travel cancel does nothing
#   density240 the REAL authored 240 live cap: one boss +
#              239 high-HP Walkers, 219 stacked ON the sprint path (all exactly
#              100 HP once, POSITIVE) and 20 stacked beside it (0 HP,
#              NEGATIVE), at 60 and 30 Hz. SAME-STEP COVERAGE: ONE step
#              debits more than the retired 32-target budget; a per-step
#              oracle proves every Walker a step strictly reached is debited
#              IN that step and no debit falls outside its own step's segment;
#              nothing refused or carried over; bounded per-step work. ESCAPE
#              (the frozen pending-escape finding): 237 stacked + a mover and
#              a stayer further along the path; once the stack is debited the
#              still unjudged mover leaves for a point 7 m behind the origin
#              and never loses HP nor enters the ledger (NEGATIVE), the stayer
#              and the stack lose exactly 100 HP (POSITIVE). The measured
#              wall time is printed (no FPS claim)
#   escalated  escalation Phase 2: the REAL escalated Abomination (stage 2,
#              regular event) turns its Burrowing Charge up to EXACTLY 30 deg
#              inside 50 % at 30 / 60 / 120 Hz towards either side, never after
#              the lock, never beyond the range; the normal (stage 1) boss keeps
#              18 deg; identity gates (stage 1, non-regular, the Saint) refuse
#   orbit      escalation Phase 2: the REAL escalated slam: six outer columns
#              orbit the FIXED centre (none moves in WARNING, 45 deg in the
#              1.5 s ACTIVE phase, none in FADING), central column fixed, the
#              warning footprint + direction shown, alternating CW / CCW,
#              boss planted until the active phase ends, pause freezes, centre
#              kept after the boss is freed; swept hits (player 30 HP, Walker
#              100 HP once per WHOLE slam, reentry refused, a later slam hits
#              anew) vs the old static footprint negative and a WORLD-wall
#              negative; eviction / clear end it without locking the boss;
#              the non-escalated slam stays static (control). REAL
#              REQUEST CAPACITY (30 of the 58 minimum checks; three fresh arenas):
#              0 / 16 / 13 remote fillers occupy the REAL 16-entry queue in the
#              SAME frame as the real escalated slam (nothing tuned):
#              uncongested positive (6 registered, real resolution, nothing
#              retired), all refused (0 registered, the six missing retired at
#              the ONE existing grace expiry) and partial (2 REAL columns run
#              their whole ACTIVE orbit with the boss planted, only the four
#              missing retired); each: requested stays 6, no early retirement,
#              no late column, a NATURAL later attack, alive / PLAYING
#   cistern    Cistern Scarab flanker: the surface / bare Scarab keeps 6.5 and
#              its weave; the production Cistern binding (the trial's own
#              setup hook) gives 7.2 and alternating sides; both sides flank
#              round towards the rear at 30 / 60 / 120 Hz while a Runner closes
#              straight (control); the real bite starts from the rear half; an
#              abrupt 180 deg turn neither teleports nor thrashes sides; a real
#              wall blocking the flank triggers the direct fallback; the route
#              is frozen during the committed bite; the shared heading is
#              updated once per frame for a 200-Scarab crowd (no per-actor work)
#   coordination (Scarab side coordination, user-authorized) SIDE COORDINATION in the REAL
#              Cistern after real travel (trial isolated by its documented
#              per-run wave_plan control): ONE population pass per active frame
#              (same frames as the heading); real stationary Scarabs (physics
#              off) beside / behind keep their side and count as occupants;
#              newcomers 11 m ahead take the less occupied side and really walk
#              round it; no oscillation; a real death and freed bodies leave the
#              registry at once; the reversed occupancy reverses the choice;
#              pause runs no pass; a COMMITTED bite keeps its side under a
#              fresh imbalance and switches only after it (positive control);
#              travelling out resets the registry
#   accent     (sector-only Scarab strike) the Scarab pincer BILLBOARD is gone, everything else
#              of the bite stays: the profile gate; the real Scarab bite shows
#              its ground sector in the windup and on every ACTIVE sample, never
#              an accent, keeps its cue / slot / judge (no cancel, no failed
#              show); a stale pooled accent forced visible on its slot is hidden
#              by the next striking show while the strike goes on; a visibility
#              callback that ends the attack during that hide leaves no slot or
#              part (reentry / ownership guards); SLOT REPLACEMENT: a callback
#              of that hide that cancels the Scarab AND starts a parked Walker's
#              real windup in the SAME slot: the stale Scarab show refuses and
#              releases, the Walker keeps slot, windup and visible sector, whose
#              position, texture and tone stay exactly those recorded at callback
#              exit (nine of the 18 minimum checks); the Walker reusing the same
#              slot and the Runner keep only the sector, while the Tank shows its accent
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails
# as "FAIL: SECTION INCOMPLETE". Summary:
# "CHARGE TRACKING GAMEPLAY checks=N failures=M sections=K/15"; exit 1 on any
# failure or incomplete section. Four debug persistence leases; the real
# settings / profile files are compared by SHA-256 at the end.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#        --script res://tests/regression/charge_tracking_gameplay.gd
#
# ---------------------------------------------------------------------------

const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const CHARGER_GROUP := &"tracked_charge_attackers"
const ATTACK_GROUP := &"charge_attackers"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Jackal states (jackal_enemy.gd JackalState) and boss states (BossState).
const J_TELEGRAPH := 2
const J_CHARGE := 3
const J_RECOVER := 4
const B_APPROACH := 1
const B_WINDUP := 2
const B_ATTACK := 3
const B_RECOVERY := 4
# AttackPhase phases (melee).
const P_WINDUP := 1
const P_COOLDOWN := 2
const P_ACTIVE := 3
const P_RECOVERY := 4
const SECTION_MINIMUMS := {"jackal": 22, "contact": 16, "shove": 12, "scarab": 18, "bosses": 22, "rewards": 12,
	"lifecycle": 16, "density": 10, "retirement": 10, "density240": 26, "escalated": 30, "orbit": 58, "cistern": 20,
	"coordination": 12, "accent": 18}
const RUNNER := "res://data/enemies/runner.tres"
const FlankHeadingScript := preload("res://scripts/enemies/ai/flank_heading.gd")
const MELEE_ART_PATH := "res://scripts/presentation/enemy_melee_art.gd"
# Entry-safe phase constant: a local mirror of scripts/challenges/cistern_challenge.gd
# enum Phase { IDLE, INTRO, WAVE, REST, COMPLETE, ABORTED } (ABORTED = 5).
# Referencing the CisternChallenge global class from this SceneTree entry
# script would eagerly compile its gameplay dependency graph before the
# autoloads register (as seen in the visual entry); reordering that enum would
# make this mirror stale.
const CISTERN_PHASE_ABORTED := 5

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
# hit_accepted listener state (contact section).
var _hits: Array = []
var _reentry_source: Node3D = null
var _reentry_answers: Array = []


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
	var saved_rate := Engine.physics_ticks_per_second
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	for entry: Array in [["jackal", _test_jackal], ["contact", _test_contact], ["shove", _test_shove],
			["scarab", _test_scarab], ["bosses", _test_bosses], ["rewards", _test_rewards],
			["lifecycle", _test_lifecycle], ["density", _test_density], ["retirement", _test_retirement],
			["density240", _test_density240], ["escalated", _test_escalated], ["orbit", _test_orbit],
			["cistern", _test_cistern], ["coordination", _test_coordination], ["accent", _test_accent]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		Engine.physics_ticks_per_second = saved_rate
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
	print("CHARGE TRACKING GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func new_arena(character_index: int = 0) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	Engine.physics_ticks_per_second = 60
	session.selected_character = character_index
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 10101)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func set_rate(hz: int) -> void:
	Engine.physics_ticks_per_second = hz
	await physics(3)


func spawn(arena: Node, path: String, at: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	# The real director path. Movement 0 (no pursuit) but the player stays
	# bound, so the body resolves its own physics every step (shoves).
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier,
		"xp_reward": xp, "provenance": DamageSource.PROVENANCE_REGULAR}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("knockback_velocity", Vector3.ZERO)
	return enemy


func passive_bystander(body: Node3D) -> Node3D:
	# Passive bystander: an UNRELATED bystander Walker staged within its own melee
	# start range of the player. ONLY this one body's attack scheduler is parked
	# through the public AttackPhase.prime_cooldown (60 s cap, longer than any
	# section); its body, terrain collision, charge-shove receiver, hurtbox and
	# run binding keep running unchanged. Never a blanket attack switch: the
	# staged attackers (Jackal, Scarab, bosses) and every other enemy are untouched.
	if body != null:
		var phase: RefCounted = body.get("melee_phase")
		if phase != null:
			phase.call("prime_cooldown", 1000.0)
	return body


func bystander_parked(body: Variant) -> bool:
	# The isolation really held (not vacuous): the bystander still lives, is
	# run-bound, and its scheduler never started a melee windup.
	if not alive(body):
		return false
	var phase: RefCounted = (body as Object).get("melee_phase")
	return phase != null and bool((body as Object).call("is_run_bound")) and int(phase.get(&"starts")) == 0 \
		and int(phase.get(&"fire_events")) == 0 and int(phase.get(&"strikes")) == 0


func spawn_boss(arena: Node, path: String, at: Vector3) -> Node3D:
	# The real boss with its shipped BossDefinition (configure_boss in the
	# director's setup hook), emerged, never starting an attack by itself.
	var definition := load(path) as BossDefinition
	var boss: Node3D = arena.director.spawn_definition(definition.enemy,
		{"setup": func(node: Node) -> void: node.call("configure_boss", definition, 1)}, at)
	if boss == null:
		return null
	boss.set("screen_check_override", 0)
	for index in range(400):
		if int(boss.get("state")) == B_APPROACH:
			break
		await physics_frame
	boss.set("cooldown_remaining", 1.0e6)
	return boss


func charge_pattern(boss: Node3D) -> BossAttackPattern:
	for pattern: BossAttackPattern in (boss.get("boss") as BossDefinition).patterns:
		if pattern.kind == BossAttackPattern.Kind.CHARGE:
			return pattern
	return null


func place_hero(arena: Node, point: Vector3) -> void:
	var hero: CharacterBody3D = arena.player
	hero.global_position = Vector3(point.x, hero.global_position.y, point.z)
	hero.velocity = Vector3.ZERO


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func turn_degrees(from: Vector3, to: Vector3) -> float:
	# Signed flat angle from `from` to `to` (the ChargeTracking sense).
	var a := Vector3(from.x, 0.0, from.z)
	var b := Vector3(to.x, 0.0, to.z)
	if a.length_squared() < 0.000001 or b.length_squared() < 0.000001:
		return 0.0
	return rad_to_deg(atan2(a.z * b.x - a.x * b.z, a.dot(b)))


func health(enemy: Variant) -> float:
	return float((enemy as Object).get("health")) if is_instance_valid(enemy) else -1.0


func alive(enemy: Variant) -> bool:
	return is_instance_valid(enemy) and not bool((enemy as Object).get("is_dead"))


func clear_area(arena: Node) -> void:
	arena.combat.clear_transient_actors(null)
	place_hero(arena, Vector3.ZERO)
	await physics(3)


func run_jackal(_arena: Node, jackal: Node3D, snapshot: Vector3, on_step: Callable = Callable()) -> Dictionary:
	# Forces the REAL telegraph along `snapshot` and samples every physics
	# step until the real RECOVER (see the section notes). `_arena` is kept
	# for call-site symmetry only (the Jackal runs in the current scene).
	jackal.call("_start_telegraph", snapshot)
	var model: RefCounted = jackal.get("tracking")
	var origin: Vector3 = jackal.global_position
	var samples: Array = [origin]
	var result := {"charged": false, "origin": origin, "path": samples, "max_step_turn": 0.0,
		"turn_after_lock": 0.0, "lock_progress": -1.0, "window_steps": 0, "fan_seen": false, "fan_after_lock": false}
	var last: Vector3 = jackal.get("charge_direction")
	var rate := 1.0 / float(Engine.physics_ticks_per_second)
	for index in range(900):
		var was_locked := bool(model.get(&"locked"))
		var was_charging := int(jackal.get("state")) == J_CHARGE
		await physics_frame
		if not is_instance_valid(jackal):
			break
		var state := int(jackal.get("state"))
		if on_step.is_valid():
			on_step.call(jackal, model)
		var fan: Node = jackal.get("fan")
		if state == J_TELEGRAPH or state == J_CHARGE:
			if fan != null and bool(fan.call(&"is_shown")):
				result["fan_seen"] = true
				if bool(model.get(&"locked")) and was_charging:
					result["fan_after_lock"] = true
		if state == J_CHARGE or (was_charging and state == J_RECOVER):
			result["charged"] = true
			var now: Vector3 = jackal.get("charge_direction")
			var step_turn := absf(turn_degrees(last, now))
			result["max_step_turn"] = maxf(float(result["max_step_turn"]), step_turn / rate)
			if was_locked and was_charging:
				result["turn_after_lock"] = float(result["turn_after_lock"]) + step_turn
			if bool(model.get(&"locked")) and float(result["lock_progress"]) < 0.0:
				result["lock_progress"] = float(model.get(&"travelled"))
			last = now
			samples.append(jackal.global_position)
		if state == J_RECOVER and bool(result["charged"]):
			break
	result["cumulative"] = rad_to_deg(float(model.get(&"cumulative")))
	result["signed"] = rad_to_deg(float(model.get(&"signed_total")))
	result["travelled"] = float(model.get(&"travelled"))
	result["window"] = float(model.get(&"window_length"))
	var length := 0.0
	for index in range(samples.size() - 1):
		length += flat(samples[index], samples[index + 1])
	result["length"] = length
	return result


func _on_hit(result: StringName, source: Node3D) -> void:
	_hits.append([result, source])
	if _reentry_source != null and source == _reentry_source:
		# A reentrant listener: clears the immunity and judges the same source.
		var arena := current_scene
		arena.run_state.immunity_remaining = 0.0
		_reentry_answers.append(bool(arena.combat.judge_contact(_reentry_source)))
		_reentry_source = null


# --------------------------------------------------------------- jackal --

func _test_jackal() -> void:
	var expected := 75.0 * (8.0 / 3.0) / 14.0
	for hz: int in [30, 60, 120]:
		var arena: Node = await new_arena()
		await set_rate(hz)
		for side: float in [1.0, -1.0]:
			await clear_area(arena)
			var start := Vector3(0.0, 0.0, -2.0)
			var jackal := spawn(arena, JACKAL, start)
			if jackal == null:
				check(false, "%d Hz: a Jackal spawns" % hz)
				continue
			check(bool(jackal.call("is_run_bound")), "%d Hz: the director's Jackal is bound to the run" % hz)
			# The player far to the side: every window step stays rate-bound.
			place_hero(arena, start + Vector3(6.0 * side, 0.0, 3.0))
			var facts: Dictionary = await run_jackal(arena, jackal, Vector3(0.0, 0.0, 1.0))
			var label := "%d Hz %s" % [hz, "right" if side > 0.0 else "left"]
			check(bool(facts["charged"]), "%s: the real telegraph became the real sprint" % label)
			check(absf(absf(float(facts["signed"])) - expected) < 0.05 and signf(float(facts["signed"])) == side,
				"%s: total turn %.3f deg == 75 deg/s x the first-third time (%.3f), towards the player"
				% [label, float(facts["signed"]), expected])
			check(float(facts["max_step_turn"]) <= 75.0 + 0.5 and float(facts["turn_after_lock"]) < 0.0001,
				"%s: never faster than 75 deg/s (%.2f) and no turn after the lock" % [label, float(facts["max_step_turn"])])
			check(float(facts["lock_progress"]) >= float(facts["window"]) - 0.0001 and float(facts["lock_progress"]) <= float(facts["window"]) + 14.0 / float(hz) + 0.001,
				"%s: locked at the first step past the third (%.3f m of %.3f)" % [label, float(facts["lock_progress"]), float(facts["window"])])
		# Start near a row boundary so that the tracked turn must change
		# the sprite and ground shadow before the heading locks.
		await clear_area(arena)
		var turning := spawn(arena, JACKAL, Vector3.ZERO)
		if turning != null:
			place_hero(arena, Vector3(7.0, 0.0, 2.0))
			var rows := {}
			var observe := func(actor: Node3D, _tracker: RefCounted) -> void:
				var sheet := actor.get("_heavy_motion") as Node3D
				if sheet != null and int(actor.get("state")) == J_CHARGE:
					rows[int(sheet.get("facing"))] = true
			await run_jackal(arena, turning, Vector3.BACK.rotated(Vector3.UP, deg_to_rad(17.0)), observe)
			var ground := turning.get("ground_shadow") as MeshInstance3D
			check(rows.keys() == [0, 1] and ground.transform.basis.z.is_equal_approx(Vector3(1, 0, 1).normalized()),
				"%d Hz: charge crosses a sprite row boundary and holds the new shadow heading" % hz)
		else:
			check(false, "%d Hz: turning Jackal spawns" % hz)
		jackal_cleanup(arena)
	# On-axis: bit-identical heading; a strafing player: reversals in budget.
	var axis_arena: Node = await new_arena()
	var axis_start := Vector3(0.0, 0.0, -3.0)
	var straight := spawn(axis_arena, JACKAL, axis_start)
	place_hero(axis_arena, axis_start + Vector3(0.0, 0.0, 12.0))
	var snapshot := Vector3(0.0, 0.0, 1.0)
	var axis_facts: Dictionary = await run_jackal(axis_arena, straight, snapshot)
	check(bool(axis_facts["charged"]) and float(axis_facts["cumulative"]) == 0.0
		and (straight.get("charge_direction") as Vector3) == snapshot, "on-axis player: the heading stays bit-identical (no turn spent)")
	check(float(axis_facts["length"]) <= 8.0 + 0.02 and float(axis_facts["travelled"]) <= 8.0 + 0.000001,
		"the path stays within the 8 m budget (actual %.3f m)" % float(axis_facts["length"]))
	check(bool(axis_facts["fan_seen"]) and not bool(axis_facts["fan_after_lock"]), "the fan shows while turning is possible and never after the lock")
	await clear_area(axis_arena)
	var strafer := spawn(axis_arena, JACKAL, axis_start)
	var flips := [0]
	var strafe := func(j: Node3D, model: RefCounted) -> void:
		if int(j.get("state")) == J_CHARGE and not bool(model.get(&"locked")):
			flips[0] = int(flips[0]) + 1
			# Three steps per side: counts 0..2 mod 6 right, 3..5 left (the
			# former floor(count / 3) % 2 == 0 for these non-negative counts).
			var side := 1.0 if int(flips[0]) % 6 < 3 else -1.0
			place_hero(axis_arena, j.global_position + Vector3(2.5 * side, 0.0, 2.0))
	place_hero(axis_arena, axis_start + Vector3(2.5, 0.0, 6.0))
	var weave: Dictionary = await run_jackal(axis_arena, strafer, snapshot, strafe)
	check(float(weave["cumulative"]) > absf(float(weave["signed"])) + 0.5,
		"a strafing player: reversals spend budget (cumulative %.2f > |net| %.2f)" % [float(weave["cumulative"]), absf(float(weave["signed"]))])
	check(float(weave["cumulative"]) <= 20.0 + 0.0001 and float(weave["cumulative"]) <= expected + 0.05
		and float(weave["max_step_turn"]) <= 75.5, "a strafing player: within rate and budget (%.2f deg)" % float(weave["cumulative"]))
	var snap: Dictionary = strafer.call("tracking_snapshot")
	check(bool(snap["bound"]) and bool((snap["profile"] as Dictionary).get("enabled", false))
		and not bool((snap["tracking"] as Dictionary)["active"]), "the frozen profile was enabled; the tracker closed with the attack")
	check(not strafer.is_in_group(CHARGER_GROUP) and not strafer.is_in_group(ATTACK_GROUP), "no group slot survives the attack")
	jackal_cleanup(axis_arena)


func jackal_cleanup(arena: Node) -> void:
	arena.combat.clear_transient_actors(null)


# -------------------------------------------------------------- contact --

func _test_contact() -> void:
	var arena: Node = await new_arena()
	if not arena.combat.hit_accepted.is_connected(_on_hit):
		arena.combat.hit_accepted.connect(_on_hit)
	var state: RunState = arena.run_state
	var start := Vector3(0.0, 0.0, -4.0)
	var snapshot := Vector3(0.0, 0.0, 1.0)
	var target := start + Vector3(1.4, 0.0, 7.5)
	var chord := start + Vector3(0.0, 0.0, 7.5)
	var reach := 0.45 + 0.05 + 0.45
	# The old straight lane would miss the target: lateral 1.4 m > 0.95 m reach.
	check(flat(target, start + snapshot * 7.5) > reach + 0.3, "staging: the target lies OUTSIDE the old straight lane's reach")
	# EARLY CORRECTION (tracked). Passive bystander: the chord Walker stands 1.4 m from
	# the player, inside its own melee start range; ONLY its attack scheduler
	# is parked (passive_bystander), so the one accepted player hit can only
	# come from the staged Jackal. Its body, terrain and shove receiver stay live.
	var jackal := spawn(arena, JACKAL, start)
	var chord_walker := passive_bystander(spawn(arena, WALKER, chord, 3.0))
	place_hero(arena, target)
	state.immunity_remaining = 0.0
	_hits.clear()
	_reentry_answers.clear()
	_reentry_source = jackal
	var hp_before := state.hp
	var hits_before := state.hits_taken
	var chord_start := chord_walker.global_position
	var facts: Dictionary = await run_jackal(arena, jackal, snapshot)
	await physics(6)
	state.immunity_remaining = 1.0e6
	check(bool(facts["charged"]) and state.hits_taken - hits_before == 1 and absf(hp_before - state.hp - 35.0) < 0.001,
		"early correction: the player on the ACTUAL curve is hit exactly once (35 HP)")
	check(int(jackal.get("charge_hits_accepted")) == 1 and int(jackal.get("sweep_contacts")) >= 1,
		"the hit came through the swept contact and the one-hit ledger")
	check(_reentry_answers == [false], "a reentrant listener that clears the immunity gets NO second hit from the same charge")
	check(_hits.size() == 1 and (_hits[0] as Array)[1] == jackal and (_hits[0] as Array)[0] == RunState.HIT_DAMAGED,
		"accepted-source identity: the ONE accepted hit (%d recorded) is exactly the staged Jackal's (damaged)" % _hits.size())
	check(not state.is_infected(), "the charge never infects")
	check(int(chord_walker.get("charge_shoves_received")) == 0 and flat(chord_walker.global_position, chord_start) < 0.05,
		"a Walker on the OLD straight chord (not on the actual curve) is never touched")
	var path: Array = facts["path"]
	var min_to_target := 99.0
	for index in range(path.size() - 1):
		min_to_target = minf(min_to_target, float(ChargeImpactsScript().call(&"segment_distance", target, path[index], path[index + 1])))
	check(min_to_target <= reach + 0.05, "the actual curved path really reaches the target (%.3f m)" % min_to_target)
	check(float(facts["cumulative"]) > 1.0 and float(facts["cumulative"]) <= 75.0 * (8.0 / 3.0) / 14.0 + 0.05
		and float(facts["turn_after_lock"]) < 0.0001,
		"the early correction (%.2f deg) stayed inside the first third's rate budget" % float(facts["cumulative"]))
	check(bystander_parked(chord_walker),
		"isolation: the chord Walker stayed live and run-bound with a parked scheduler (no melee start)")
	# CONTROL: the same staging with tracking disabled on THIS Jackal's copy.
	await clear_area(arena)
	var straight := spawn(arena, JACKAL, start)
	(straight.get("attack") as ChargeAttack).tracking_enabled = false
	var control_walker := passive_bystander(spawn(arena, WALKER, chord, 3.0))
	place_hero(arena, target)
	state.immunity_remaining = 0.0
	hits_before = state.hits_taken
	_hits.clear()
	var control: Dictionary = await run_jackal(arena, straight, snapshot)
	await physics(6)
	state.immunity_remaining = 1.0e6
	check(float(control["cumulative"]) == 0.0 and state.hits_taken == hits_before,
		"control (tracking off): the straight sprint misses the same player")
	check(_hits.is_empty(), "control: NO accepted hit from any source (%d recorded)" % _hits.size())
	check(int(control_walker.get("charge_shoves_received")) == 1, "control: the straight sprint shoves the chord Walker")
	check(bystander_parked(control_walker),
		"isolation: the control chord Walker stayed live and run-bound with a parked scheduler (no melee start)")
	# LATE DODGE: straight ahead, the player steps 2 m aside right after the lock.
	await clear_area(arena)
	var dodged := spawn(arena, JACKAL, start)
	place_hero(arena, start + Vector3(0.0, 0.0, 6.5))
	state.immunity_remaining = 0.0
	hits_before = state.hits_taken
	var moved := [false]
	var dodge := func(j: Node3D, model: RefCounted) -> void:
		if not bool(moved[0]) and int(j.get("state")) == J_CHARGE and bool(model.get(&"locked")):
			moved[0] = true
			place_hero(arena, start + Vector3(2.0, 0.0, 6.5))
	var late: Dictionary = await run_jackal(arena, dodged, snapshot, dodge)
	await physics(6)
	state.immunity_remaining = 1.0e6
	check(bool(moved[0]) and state.hits_taken == hits_before and float(late["turn_after_lock"]) < 0.0001,
		"late dodge: after the lock the sprint never follows (missed, %.2f deg before the lock)" % float(late["cumulative"]))
	# WALL: a 1 cm real WORLD wall between the stopped Jackal and the player.
	await clear_area(arena)
	var walled := spawn(arena, JACKAL, start)
	var player_at := start + Vector3(0.0, 0.0, 3.0)
	place_hero(arena, player_at)
	var wall := _wall(arena, start + Vector3(0.0, 0.0, 3.0 - 0.45 - 0.006), 0.01, 3.0)
	await physics(2)
	state.immunity_remaining = 0.0
	hits_before = state.hits_taken
	var blocked_before := int(((walled.call("tracking_snapshot") as Dictionary).get("impacts", {}) as Dictionary).get("player_sight_blocked", 0))
	await run_jackal(arena, walled, snapshot)
	await physics(6)
	state.immunity_remaining = 1.0e6
	var stopped_gap := flat(walled.global_position, arena.player.global_position)
	var blocked := int(((walled.call("tracking_snapshot") as Dictionary)["impacts"] as Dictionary).get("player_sight_blocked", 0))
	check(state.hits_taken == hits_before and stopped_gap < reach, "a thin wall: the body stops within reach (%.3f m) but NO hit behind the wall" % stopped_gap)
	check(blocked > blocked_before, "the swept contact was refused by the world sight ray (not by distance)")
	wall.queue_free()
	await physics(2)
	# STAGGER: a pending contact never survives the counter.
	await clear_area(arena)
	var countered := spawn(arena, JACKAL, start)
	place_hero(arena, start + Vector3(0.0, 0.0, 30.0))
	countered.call("_start_telegraph", snapshot)
	for index in range(120):
		await physics_frame
		if int(countered.get("state")) == J_CHARGE:
			break
	countered.set("_sweep_contact", true)
	countered.set("_sweep_contact_flight", int((countered.call("get_charge_attack") as RefCounted).get("flight_id")))
	countered.call("apply_knockback", Vector3(0.0, 0.0, -1.0), 12.0)
	check(int(countered.get("state")) == J_RECOVER and int(countered.get("staggers")) == 1
		and countered.call("current_player_attack") == null and not bool(countered.call("is_touching_player")),
		"stagger: RECOVER, the pending swept contact is voided (no hit offered)")
	check(int(countered.get("sweep_contacts_voided")) >= 1, "stagger: the voided contact is counted")
	arena.combat.hit_accepted.disconnect(_on_hit)


func ChargeImpactsScript() -> GDScript:
	return load("res://scripts/combat/charge_impacts.gd") as GDScript


func new_reentry_probe(attacker: Node3D) -> Dictionary:
	# Once per charge: per-attack accounting by the TEST'S OWN geometry (never the
	# helper's internal rejected_ledger branch, which the RID exclusion
	# legitimately bypasses). Per target: the attack id it was admitted in,
	# its HP and shove count right after the admitting step, and how many LATER
	# steps of that SAME open attack swept it again (actual attacker segment
	# within contact radius + body radius, the production reach rule).
	return {"last": attacker.global_position, "attack": {}, "hp": {}, "shoves": {}, "reentries": {}, "changed": {}}


func reentry_step(probe: Dictionary, targets: Array) -> Callable:
	# The on_step hook of run_jackal / run_boss (called after every physics step).
	return func(attacker: Node3D, _model: RefCounted) -> void:
		var here: Vector3 = attacker.global_position
		var from: Vector3 = probe["last"]
		probe["last"] = here
		var impacts: RefCounted = attacker.get("impacts")
		if impacts == null or not bool(impacts.get(&"open")):
			return
		var running := int(impacts.get(&"attack_id"))
		var base := float(attacker.call("charge_contact_radius"))
		for target: Variant in targets:
			if not alive(target):
				continue
			var body := target as Node3D
			var key := body.get_instance_id()
			if not (probe["attack"] as Dictionary).has(key):
				if bool(impacts.call(&"has_hit", key)):
					probe["attack"][key] = running
					probe["hp"][key] = health(body)
					probe["shoves"][key] = int(body.get("charge_shoves_received"))
				continue
			if int(probe["attack"][key]) != running or flat(from, here) < 0.000001:
				continue
			var reach := base + float(body.call("get_body_radius"))
			if float(ChargeImpactsScript().call(&"segment_distance", body.global_position, from, here)) <= reach:
				# Swept AGAIN by a later segment of the SAME attack.
				probe["reentries"][key] = int((probe["reentries"] as Dictionary).get(key, 0)) + 1
				if health(body) != float(probe["hp"][key]) or int(body.get("charge_shoves_received")) != int(probe["shoves"][key]):
					probe["changed"][key] = true


func reentry_unchanged(probe: Dictionary, body: Node3D) -> bool:
	# Every later same-attack sweep of `body` left its HP and shove count exactly
	# as the admitting step left them, and they are still unchanged now.
	var key := body.get_instance_id()
	if not (probe["attack"] as Dictionary).has(key) or (probe["changed"] as Dictionary).has(key):
		return false
	return health(body) == float(probe["hp"][key]) and int(body.get("charge_shoves_received")) == int(probe["shoves"][key])


func reentries_of(probe: Dictionary, body: Node3D) -> int:
	return int((probe["reentries"] as Dictionary).get(body.get_instance_id(), 0))


func _wall(arena: Node, center: Vector3, thickness: float, width: float) -> StaticBody3D:
	# A real WORLD-layer box across +Z at `center` (feet height).
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, 3.0, thickness)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = Vector3(center.x, (arena.player as Node3D).global_position.y + 1.5, center.z)
	return wall


# ---------------------------------------------------------------- shove --

func _test_shove() -> void:
	var arena: Node = await new_arena()
	var start := Vector3(0.0, 0.0, -4.0)
	var snapshot := Vector3(0.0, 0.0, 1.0)
	var jackal := spawn(arena, JACKAL, start)
	var walker := spawn(arena, WALKER, start + Vector3(0.3, 0.0, 3.0), 3.0)
	var tank := spawn(arena, TANK, start + Vector3(-0.3, 0.0, 6.0), 1.0)
	place_hero(arena, start + Vector3(0.0, 0.0, 30.0))
	var walker_hp := health(walker)
	var tank_hp := health(tank)
	var walker_start := walker.global_position
	var tank_start := tank.global_position
	var kills_before := int(arena.kill_count)
	var shards_before := int(arena.shards.model.dropped_total)
	var probe := new_reentry_probe(jackal)
	await run_jackal(arena, jackal, snapshot, reentry_step(probe, [walker, tank]))
	await physics(30)
	var resistance := float(walker.call("get_body_shove_resistance"))
	var accepted := float(walker.get("charge_shove_accepted"))
	var moved := walker.global_position - walker_start
	check(int(walker.get("charge_shoves_received")) == 1 and absf(accepted - 0.8 * (1.0 - resistance)) < 0.0001,
		"ONE shove of 0.8 m x (1 - %.2f) = %.2f m" % [resistance, accepted])
	check(absf(Vector2(moved.x, moved.z).length() - accepted) < 0.08 and moved.normalized().dot(snapshot) > 0.85,
		"the Walker really moved %.3f m forward along the charge" % Vector2(moved.x, moved.z).length())
	check(health(walker) == walker_hp and walker.call("get_last_accepted_hit") == null,
		"ZERO damage and no hit record from a Jackal shove")
	check(int(arena.kill_count) == kills_before and int(arena.shards.model.dropped_total) == shards_before,
		"no kill, XP or reward credit from a shove")
	# Once per charge: SAME-attack reentry by the test's own geometry. The overtaken
	# Walker is swept again by later actual segments of the same charge, yet its
	# HP and shove count stay exactly what the admitting step left (one shove).
	check(reentries_of(probe, walker) >= 1 and reentry_unchanged(probe, walker),
		"the overtaken Walker re-entered the sweep %d later step(s) of the SAME charge: no second shove, HP unchanged"
		% reentries_of(probe, walker))
	# The retained per-attack ledger: the real flight's closed epoch, the
	# Walker a member, every admission recorded exactly once.
	var model: RefCounted = jackal.get("impacts")
	var flight := int((jackal.call("get_charge_attack") as RefCounted).get(&"flight_id"))
	check(model != null and not bool(model.get(&"open")) and flight > 0 and int(model.get(&"attack_id")) == flight
		and int(model.get(&"epoch_high")) == flight and int(model.get(&"attacks_begun")) == 1
		and bool(model.call(&"has_hit", walker.get_instance_id()))
		and int(model.call(&"ledger_size")) == int(model.get(&"accepted_total")) and int(model.call(&"ledger_size")) >= 1,
		"the retained ledger: closed epoch == the charge's flight %d, the Walker a member, size == admissions" % flight)
	check(int(tank.get("charge_shoves_received")) == 0 and flat(tank.global_position, tank_start) < 0.05 and health(tank) == tank_hp,
		"an immovable Tank (resistance 1.0) is not moved and takes nothing")
	# A genuinely LATER charge of the same Jackal is a new epoch: the same Walker
	# is shoved exactly once more (POSITIVE), still with zero damage.
	if model != null:
		walker.global_position = jackal.global_position + Vector3(0.3, 0.0, 3.0)
		walker.set("knockback_velocity", Vector3.ZERO)
		place_hero(arena, jackal.global_position + Vector3(0.0, 0.0, 30.0))
		await physics(2)
		await run_jackal(arena, jackal, snapshot)
		await physics(30)
		var later := int(model.get(&"attack_id"))
		check(later > flight and int(model.get(&"epoch_high")) == later and int(model.get(&"attacks_begun")) == 2
			and bool(model.call(&"has_hit", walker.get_instance_id())) and int(walker.get("charge_shoves_received")) == 2
			and health(walker) == walker_hp,
			"a genuinely LATER charge (flight %d > %d) opens a new ledger and shoves the Walker once more (2 total, 0 HP)"
			% [later, flight])
	else:
		check(false, "a genuinely LATER charge (the Jackal's ledger exists)")
	# Terrain: a Walker right in front of a real wall is clipped, nobody hurt.
	await clear_area(arena)
	var pusher := spawn(arena, JACKAL, start)
	var pinned := spawn(arena, WALKER, start + Vector3(0.0, 0.0, 4.0), 3.0)
	var neighbour := spawn(arena, WALKER, start + Vector3(1.3, 0.0, 4.6), 3.0)
	var wall := _wall(arena, start + Vector3(0.0, 0.0, 4.0 + 0.45 + 0.12), 0.2, 2.0)
	await physics(3)
	var pinned_start := pinned.global_position
	var hp_pinned := health(pinned)
	var hp_neighbour := health(neighbour)
	place_hero(arena, start + Vector3(0.0, 0.0, 30.0))
	await run_jackal(arena, pusher, snapshot)
	await physics(30)
	check(int(pinned.get("charge_shoves_received")) == 1 and (pinned.global_position - pinned_start).z < 0.12,
		"a shove into a real wall is clipped by terrain (%.3f m)" % (pinned.global_position - pinned_start).z)
	check(health(pinned) == hp_pinned and health(neighbour) == hp_neighbour, "a pushed body never becomes a damage projectile")
	check(float(pinned.call("charge_shove_remaining")) == 0.0, "the shove's time is spent and nothing is banked")
	wall.queue_free()
	# Pause: a running shove waits (no catch-up afterwards).
	await clear_area(arena)
	var free_walker := spawn(arena, WALKER, start + Vector3(0.0, 0.0, 2.0), 3.0)
	await physics(2)
	var granted := float(free_walker.call("receive_charge_shove", Vector3(1.0, 0.0, 0.0), 0.8, 0.2))
	var paused_at := free_walker.global_position
	paused = true
	await physics(20)
	var still := flat(free_walker.global_position, paused_at)
	paused = false
	await physics(30)
	var travelled := flat(free_walker.global_position, paused_at)
	check(granted > 0.0 and still < 0.0001 and absf(travelled - granted) < 0.06,
		"pause freezes a running shove (moved %.4f m paused) and pays exactly the rest afterwards (%.3f of %.3f m)"
		% [still, travelled, granted])
	check(float(free_walker.call("receive_charge_shove", Vector3.ZERO, 0.8, 0.2)) == 0.0
		and float(free_walker.call("receive_charge_shove", Vector3(1, 0, 0), NAN, 0.2)) == 0.0,
		"invalid shove input is refused")
	var committed := spawn(arena, JACKAL, start + Vector3(3.0, 0.0, 0.0))
	place_hero(arena, start + Vector3(3.0, 0.0, 30.0))
	committed.call("_start_telegraph", Vector3(0.0, 0.0, 1.0))
	check(float(committed.call("receive_charge_shove", Vector3(1.0, 0.0, 0.0), 0.8, 0.2)) == 0.0,
		"a telegraphing (committed) Jackal refuses a charge shove like every walking shove")


# --------------------------------------------------------------- scarab --

func scarab_strike(_arena: Node, scarab: Node3D, on_step: Callable = Callable()) -> Dictionary:
	# Steps the REAL Scarab melee until its recovery and samples the lunge.
	# `_arena` is kept for call-site symmetry only (current scene).
	var positions: Array = []
	var result := {"windup": false, "struck": false, "windup_extra": Vector2.ZERO, "locked_extra": Vector2(-1, -1),
		"aim_windup": Vector3.ZERO, "positions": positions, "active_steps": 0, "turn_after_lock": 0.0}
	var model: RefCounted = scarab.get("melee_tracking")
	var last_aim := Vector3.ZERO
	for index in range(600):
		var phase := int((scarab.call("melee_snapshot") as Dictionary)["phase"])
		var was_locked := model != null and bool(model.get(&"locked")) and bool(model.get(&"active"))
		await physics_frame
		if not is_instance_valid(scarab):
			break
		phase = int((scarab.call("melee_snapshot") as Dictionary)["phase"])
		var lunge: Dictionary = scarab.call("lunge_snapshot")
		if phase == P_WINDUP and not bool(result["windup"]):
			result["windup"] = true
			result["windup_extra"] = lunge["warning_extra"]
			result["aim_windup"] = lunge["aim"]
			result["start"] = scarab.global_position
		if on_step.is_valid():
			on_step.call(scarab, phase)
		if phase == P_ACTIVE:
			result["struck"] = true
			result["active_steps"] = int(result["active_steps"]) + 1
			positions.append(scarab.global_position)
			var aim: Vector3 = lunge["aim"]
			if was_locked and last_aim != Vector3.ZERO:
				result["turn_after_lock"] = float(result["turn_after_lock"]) + absf(turn_degrees(last_aim, aim))
			last_aim = aim
			if model != null and bool(model.get(&"locked")) and (result["locked_extra"] as Vector2).x < 0.0 \
					and float(lunge["travelled"]) < 0.7 - 0.0001:
				result["locked_extra"] = lunge["warning_extra"]
		if phase == P_RECOVERY and bool(result["struck"]):
			result["end"] = scarab.global_position
			result["aim_end"] = (scarab.call("lunge_snapshot") as Dictionary)["aim"]
			break
	if model != null:
		result["cumulative"] = rad_to_deg(float(model.get(&"cumulative")))
		result["signed"] = rad_to_deg(float(model.get(&"signed_total")))
	result["lunge"] = scarab.call("lunge_snapshot") if is_instance_valid(scarab) else {}
	return result


func _test_scarab() -> void:
	var expected_turn := 120.0 * 0.08
	for hz: int in [30, 60, 120]:
		var rate_arena: Node = await new_arena()
		await set_rate(hz)
		for side: float in [1.0, -1.0]:
			await clear_area(rate_arena)
			var rate_hero_at: Vector3 = rate_arena.player.global_position
			var rate_scarab := spawn(rate_arena, SCARAB, rate_hero_at + Vector3(0.0, 0.0, -1.1))
			if rate_scarab == null:
				check(false, "%d Hz: a Scarab spawns" % hz)
				continue
			var label := "%d Hz %s" % [hz, "right" if side > 0.0 else "left"]
			# Once the windup started, the player side-steps FAR (late dodge
			# of the bite, a full-rate turn of the early lunge towards it).
			var stepped := [false]
			var sidestep := func(s: Node3D, phase: int) -> void:
				if not bool(stepped[0]) and phase == P_WINDUP:
					stepped[0] = true
					place_hero(rate_arena, s.global_position + Vector3(3.0 * side, 0.0, 1.2))
			var rate_hits_before: int = rate_arena.run_state.hits_taken
			rate_arena.run_state.immunity_remaining = 0.0
			var rate_facts: Dictionary = await scarab_strike(rate_arena, rate_scarab, sidestep)
			rate_arena.run_state.immunity_remaining = 1.0e6
			var lunge: Dictionary = rate_facts["lunge"]
			check(bool(rate_facts["struck"]) and absf(float(lunge.get("travelled", 0.0)) - 0.7) < 0.0001,
				"%s: the strike lunged exactly 0.7 m (nominal)" % label)
			var moved := flat(rate_facts.get("end", Vector3.ZERO), rate_facts.get("start", Vector3.ZERO))
			check(moved <= 0.7 + 0.01 and moved >= 0.6, "%s: the actual displacement %.3f m <= 0.7 m" % [label, moved])
			check(absf(absf(float(rate_facts.get("signed", 0.0))) - expected_turn) < 0.01
				and signf(float(rate_facts.get("signed", 0.0))) == side,
				"%s: early correction %.3f deg (= 120 deg/s x 0.08 s) towards the side-step"
				% [label, float(rate_facts.get("signed", 0.0))])
			check(float(rate_facts["turn_after_lock"]) < 0.0001 and rate_arena.run_state.hits_taken == rate_hits_before,
				"%s: locked after half the lunge; the far side-step is a missed bite" % label)
			check(absf(float(rate_facts["active_steps"]) / float(hz) - (0.16 + 1.0 / float(hz))) <= 1.5 / float(hz) + 0.001,
				"%s: the strike lasts 0.16 s (+ the judged final step)" % label)
		rate_arena.combat.clear_transient_actors(null)
	# Staged warning, tracked aim vs the old fixed aim, ONE bite, no enemy damage.
	var arena: Node = await new_arena()
	var hero_at: Vector3 = arena.player.global_position
	var scarab := spawn(arena, SCARAB, hero_at + Vector3(0.0, 0.0, -1.1))
	# Passive bystander: the physical bystander stays (no-damage / no-shove check below)
	# but ONLY its own attack scheduler is parked: 1.3 m from the player it
	# would otherwise claim a global melee slot of its own.
	var bystander := passive_bystander(spawn(arena, WALKER, hero_at + Vector3(-1.2, 0.0, -0.6), 3.0))
	var stand_hp := health(bystander)
	var shifted := [false]
	var lean := func(s: Node3D, phase: int) -> void:
		if not bool(shifted[0]) and phase == P_WINDUP:
			shifted[0] = true
			place_hero(arena, s.global_position + Vector3(0.45, 0.0, 1.05))
	arena.run_state.immunity_remaining = 0.0
	var hits_before: int = arena.run_state.hits_taken
	var hp_before: float = arena.run_state.hp
	var facts: Dictionary = await scarab_strike(arena, scarab, lean)
	await physics(4)
	arena.run_state.immunity_remaining = 1.0e6
	var windup_extra: Vector2 = facts["windup_extra"]
	check(absf(windup_extra.x - 0.7) < 0.0001 and absf(windup_extra.y - 2.0 * expected_turn) < 0.01,
		"windup warning: reach + 0.7 m and arc + 2 x %.1f deg (the whole possible bite)" % expected_turn)
	var locked_extra: Vector2 = facts["locked_extra"]
	check(absf(locked_extra.x - 0.35) < 0.0001 and locked_extra.y == 0.0, "after the lock: reach + the locked half, the exact arc")
	check(arena.run_state.hits_taken - hits_before == 1 and absf(hp_before - arena.run_state.hp - 15.0) < 0.001
		and not arena.run_state.is_infected(), "ONE accepted 15 HP bite, no infection")
	check(int(scarab.get("melee_hits_accepted")) == 1, "the combo's accepted-hit ledger counted it once")
	var windup_aim: Vector3 = facts["aim_windup"]
	var tracked_aim: Vector3 = facts.get("aim_end", windup_aim)
	var turned := turn_degrees(windup_aim, tracked_aim)
	check(turned > 0.5 and turned <= 10.0 + 0.0001, "the aim turned %.2f deg towards the early side-step (<= 10)" % turned)
	var origin: Vector3 = facts.get("end", scarab.global_position)
	var probe := origin + tracked_aim.rotated(Vector3.UP, deg_to_rad(27.0)) * 1.2
	var combo: RefCounted = scarab.get("melee_combo")
	check(MeleeArc.contains(origin, tracked_aim, probe, 0.95, 55.0, 0.45)
		and not MeleeArc.contains(origin, windup_aim, probe, 0.95, 55.0, 0.45) and (combo.get(&"aim") as Vector3).is_equal_approx(tracked_aim),
		"the strike geometry uses the REAL tracked aim: a point it covers is rejected by the old fixed aim")
	check(health(bystander) == stand_hp and int(bystander.get("charge_shoves_received")) == 0,
		"the lunge never damages or shoves another enemy")
	var service: Node = arena.combat.enemy_melee
	await physics(4)
	check(int(service.call("held_count")) == 0, "no melee slot leaks after the strike")
	check(bystander_parked(bystander),
		"isolation: the bystander Walker stayed live and run-bound with a parked scheduler (no melee start)")


# --------------------------------------------------------------- bosses --

func run_boss(_arena: Node, boss: Node3D, snapshot: Vector3, on_step: Callable = Callable()) -> Dictionary:
	# `_arena` is kept for call-site symmetry only (current scene).
	boss.call("_start_windup", charge_pattern(boss), snapshot)
	var model: RefCounted = boss.get("tracking")
	var origin: Vector3 = boss.get("aim_origin")
	var samples: Array = [boss.global_position]
	var result := {"attacked": false, "origin": origin, "turn_after_lock": 0.0, "path": samples,
		"fan_seen": false, "fan_after_lock": false, "lock_progress": -1.0}
	var last: Vector3 = boss.get("aim_direction")
	for index in range(900):
		var was_locked := bool(model.get(&"locked"))
		var was_attacking := int(boss.get("state")) == B_ATTACK
		await physics_frame
		if not is_instance_valid(boss):
			break
		var state := int(boss.get("state"))
		if on_step.is_valid():
			on_step.call(boss, model)
		var fan: Node = boss.get("fan")
		if (state == B_WINDUP or state == B_ATTACK) and fan != null and bool(fan.call(&"is_shown")):
			result["fan_seen"] = true
			if was_attacking and bool(model.get(&"locked")):
				result["fan_after_lock"] = true
		if state == B_ATTACK or (was_attacking and state == B_RECOVERY):
			result["attacked"] = true
			var now: Vector3 = boss.get("aim_direction")
			if was_locked and was_attacking:
				result["turn_after_lock"] = float(result["turn_after_lock"]) + absf(turn_degrees(last, now))
			if bool(model.get(&"locked")) and float(result["lock_progress"]) < 0.0:
				result["lock_progress"] = float(model.get(&"travelled"))
			last = now
			samples.append(boss.global_position)
		if state == B_RECOVERY and bool(result["attacked"]):
			break
	result["cumulative"] = rad_to_deg(float(model.get(&"cumulative")))
	result["signed"] = rad_to_deg(float(model.get(&"signed_total")))
	result["window"] = float(model.get(&"window_length"))
	return result


func _test_bosses() -> void:
	for row: Array in [[ABOMINATION_BOSS, "Burrowing Charge", 18.0, 0.35, 13.0], [SAINT_BOSS, "Mirror Lunge", 22.0, 0.25, 11.0]]:
		var arena: Node = await new_arena()
		var label := String(row[1])
		var start := Vector3(0.0, 0.0, -6.0)
		var boss: Node3D = await spawn_boss(arena, String(row[0]), start)
		if boss == null:
			check(false, "%s: the boss spawns" % label)
			continue
		check(bool(boss.call("is_run_bound")) and int(boss.get("state")) == B_APPROACH, "%s: a real bound boss emerged" % label)
		place_hero(arena, boss.global_position + Vector3(9.0, 0.0, 4.0))
		var snapshot := Vector3(0.0, 0.0, 1.0)
		var health_before := health(boss)
		var facts: Dictionary = await run_boss(arena, boss, snapshot)
		check(bool(facts["attacked"]) and absf(absf(float(facts["signed"])) - float(row[2])) < 0.01 and float(facts["signed"]) > 0.0,
			"%s: a far-side player gets exactly the %.0f deg budget (%.3f), towards the player" % [label, float(row[2]), float(facts["signed"])])
		check(float(facts["turn_after_lock"]) < 0.0001, "%s: no turn after the lock" % label)
		check(absf(float(facts["window"]) - float(row[3]) * float(row[4])) < 0.001
			and float(facts["lock_progress"]) >= float(facts["window"]) - 0.0001,
			"%s: the window is %.0f %% of the %.0f m sprint" % [label, float(row[3]) * 100.0, float(row[4])])
		check((boss.get("aim_origin") as Vector3) == (facts["origin"] as Vector3), "%s: aim_origin keeps the windup snapshot" % label)
		check(bool(facts["fan_seen"]) and not bool(facts["fan_after_lock"]), "%s: fan while turning, gone after the lock" % label)
		check(health(boss) == health_before, "%s: the charger never hits itself" % label)
		# The player in the path: 40 HP once (immunity reset does not reopen).
		boss.set("state", B_APPROACH)
		boss.set("cooldown_remaining", 1.0e6)
		await physics(2)
		place_hero(arena, boss.global_position + Vector3(0.0, 0.0, 5.0))
		arena.run_state.immunity_remaining = 0.0
		var hits_before: int = arena.run_state.hits_taken
		var hp_before: float = arena.run_state.hp
		var cleared := [false]
		var reset := func(_b: Node3D, _model: RefCounted) -> void:
			if not bool(cleared[0]) and arena.run_state.hits_taken > hits_before:
				cleared[0] = true
				arena.run_state.immunity_remaining = 0.0
		await run_boss(arena, boss, Vector3(0.0, 0.0, 1.0), reset)
		await physics(6)
		arena.run_state.immunity_remaining = 1.0e6
		check(arena.run_state.hits_taken - hits_before == 1 and absf(hp_before - arena.run_state.hp - 40.0) < 0.001
			and not arena.run_state.is_infected(), "%s: the player is hit ONCE for 40 HP (no infection), even with the immunity reset" % label)
	# Enemy impacts of the Burrowing Charge. The second boss emerges FIRST and
	# is then frozen in place (it never walks into the staging).
	var impact_arena: Node = await new_arena()
	var impact_start := Vector3(0.0, 0.0, -8.0)
	var saint: Node3D = await spawn_boss(impact_arena, SAINT_BOSS, impact_start + Vector3(0.6, 0.0, 9.5))
	if saint != null:
		saint.set_physics_process(false)
	var impact_boss: Node3D = await spawn_boss(impact_arena, ABOMINATION_BOSS, impact_start)
	if impact_boss == null:
		check(false, "the Abomination spawns for the enemy impacts")
		return
	var origin := impact_boss.global_position
	var walker := spawn(impact_arena, WALKER, origin + Vector3(0.4, 0.0, 3.0), 5.0)
	var tank := spawn(impact_arena, TANK, origin + Vector3(-0.5, 0.0, 6.0), 1.0)
	var walker_hp := health(walker)
	var tank_hp := health(tank)
	var saint_hp := health(saint)
	var tank_start := tank.global_position
	var walker_start := walker.global_position
	place_hero(impact_arena, origin + Vector3(0.0, 0.0, 20.0))
	var probe := new_reentry_probe(impact_boss)
	await run_boss(impact_arena, impact_boss, Vector3(0.0, 0.0, 1.0), reentry_step(probe, [walker, tank]))
	await physics(30)
	check(absf(walker_hp - health(walker) - 100.0) < 0.001, "a normal unit loses exactly 100 HP")
	var resistance := float(walker.call("get_body_shove_resistance"))
	check(int(walker.get("charge_shoves_received")) == 1 and absf(float(walker.get("charge_shove_accepted")) - 1.2 * (1.0 - resistance)) < 0.0001,
		"and ONE shove of 1.2 m x (1 - resistance)")
	check((walker.global_position - walker_start).z > 0.3, "the shove moved it forward along the sprint")
	var killing: HitProvenance = walker.call("get_last_accepted_hit")
	check(killing != null and killing.source_team == CombatTeam.ENEMY and killing.source_id == impact_boss.get_instance_id()
		and not killing.is_player_instigated() and killing.attack_key == &"abomination_burrowing_charge",
		"the hit is ENEMY-owned (source and instigator the boss), never player credit")
	check(absf(tank_hp - health(tank) - 100.0) < 0.001 and flat(tank.global_position, tank_start) < 0.05,
		"an immovable Tank takes the 100 HP but is not moved (resistance 1.0)")
	check(saint == null or health(saint) == saint_hp, "another boss in the path is immune")
	var impacts: Dictionary = (impact_boss.call("tracking_snapshot") as Dictionary)["impacts"]
	check(saint == null or int(impacts.get("rejected_boss", 0)) >= 1, "the boss was refused by the charge's own gate")
	# Once per charge by the test's own geometry. The units staying
	# in the sweep are swept again by later actual segments of the SAME sprint
	# (at least one re-sweep in total) and neither loses more HP nor gets a
	# second shove after the step that admitted it.
	var resweeps := reentries_of(probe, walker) + reentries_of(probe, tank)
	check(resweeps >= 1 and reentry_unchanged(probe, walker) and reentry_unchanged(probe, tank),
		"once per charge: the units staying in the sweep (%d later same-sprint re-sweeps) took no second hit or shove"
		% resweeps)
	var boss_model: RefCounted = impact_boss.get("impacts")
	var first_flight := int((impact_boss.call("get_boss_attack") as RefCounted).get(&"flight_id"))
	check(boss_model != null and not bool(boss_model.get(&"open")) and first_flight > 0
		and int(boss_model.get(&"attack_id")) == first_flight and int(boss_model.get(&"epoch_high")) == first_flight
		and bool(boss_model.call(&"has_hit", walker.get_instance_id())) and bool(boss_model.call(&"has_hit", tank.get_instance_id()))
		and (saint == null or not bool(boss_model.call(&"has_hit", saint.get_instance_id())))
		and int(boss_model.call(&"ledger_size")) == 2 and int(impacts.get("accepted_total", 0)) == 2,
		"the retained ledger: closed epoch == the sprint's flight %d, exactly {Walker, Tank} (2 accepted), never the boss"
		% first_flight)
	# Re-entry by placement: the Walker put back into the next charge is hit again
	# (a NEW charge = a new ledger), exactly once.
	impact_boss.set("state", B_APPROACH)
	impact_boss.set("cooldown_remaining", 1.0e6)
	await physics(2)
	walker.global_position = impact_boss.global_position + Vector3(0.0, 0.0, 3.0)
	walker_hp = health(walker)
	await run_boss(impact_arena, impact_boss, Vector3(0.0, 0.0, 1.0))
	await physics(4)
	check(absf(walker_hp - health(walker) - 100.0) < 0.001, "a genuinely NEW charge is a new ledger: 100 HP once more")
	var later_flight := int(boss_model.get(&"attack_id")) if boss_model != null else 0
	check(boss_model != null and later_flight > first_flight and int(boss_model.get(&"epoch_high")) == later_flight
		and bool(boss_model.call(&"has_hit", walker.get_instance_id())),
		"... through its own new epoch (flight %d > %d) whose ledger holds the Walker again" % [later_flight, first_flight])


# -------------------------------------------------------------- rewards --

func coin_and_medkit_states(arena: Node) -> Array:
	# The two player-only roll streams (Coin, medkit). The ASSIST route may
	# legitimately roll its non-Coin drops (Cure, Resonance), so those streams
	# are not compared here.
	return [arena.coins.rng.state, arena.medkits.rng.state]


func _test_rewards() -> void:
	var arena: Node = await new_arena()
	var boss: Node3D = await spawn_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -8.0))
	if boss == null:
		check(false, "the Abomination spawns for the reward routes")
		return
	var origin := boss.global_position
	# The assisted Walker stands CLOSEST to the player, so the real bullet
	# line from the player never crosses another staged unit.
	var plain := spawn(arena, WALKER, origin + Vector3(0.3, 0.0, 3.0), 1.0, 5)
	var bloated := spawn(arena, BLOATED, origin + Vector3(-0.2, 0.0, 6.0), 1.0, 0)
	var assisted := spawn(arena, WALKER, origin + Vector3(0.3, 0.0, 9.0), 8.0, 7)
	place_hero(arena, origin + Vector3(0.0, 0.0, 16.0))
	await physics(3)
	# A REAL player bullet hits the assisted Walker first (assist clock).
	arena.player.shot_cooldown = 0.0
	# Explicit type: `arena` is an untyped Node, so `arena.player` is a Variant.
	var hero_position: Vector3 = (arena.player as Node3D).global_position
	var aim_at: Vector3 = assisted.global_position - hero_position
	arena.player._perform_attack(Vector3(aim_at.x, 0.0, aim_at.z).normalized())
	for index in range(60):
		await physics_frame
		if int(assisted.call("last_player_hit_step")) >= 0:
			break
	check(int(assisted.call("last_player_hit_step")) >= 0, "a real player bullet hit the assisted Walker")
	assisted.set("health", 60.0)
	bloated.set("health", 50.0)
	var kills := int(arena.kill_count)
	var assists := int(arena.assist_kills)
	var unrewarded := int(arena.get("enemy_effect_kills_unrewarded"))
	var shards := int(arena.shards.model.dropped_total)
	var rngs := coin_and_medkit_states(arena)
	var withheld_before := int(arena.combat.death_procs_withheld)
	var bloated_id := bloated.get_instance_id()
	await run_boss(arena, boss, Vector3(0.0, 0.0, 1.0))
	await frames(4)
	check(not alive(plain) and not alive(assisted) and not alive(bloated), "the charge killed the three staged units")
	check(int(arena.kill_count) == kills, "no KILL credit for any charge kill (enemy-owned, never a player causal root)")
	check(int(arena.assist_kills) == assists + 1, "the player-assisted death earned assist credit only (ASSIST)")
	check(int(arena.get("enemy_effect_kills_unrewarded")) >= unrewarded + 2, "the pure enemy kills are world bookkeeping only (NONE)")
	check(int(arena.shards.model.dropped_total) == shards + 7, "XP only for the assisted death (7), never for the NONE deaths")
	check(coin_and_medkit_states(arena) == rngs, "no Coin or medkit roll from charge kills")
	var puddle: Node3D = null
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and int(hazard.get_meta(&"hazard_source_id", 0)) == bloated_id:
			puddle = hazard as Node3D
	var context: RefCounted = puddle.get("enemy_effect") as RefCounted if puddle != null else null
	var root_hit: HitProvenance = context.get("provenance") as HitProvenance if context != null else null
	check(puddle != null and root_hit != null, "the charge-killed Bloated still leaves its poison (an opted-in Step 9 root)")
	check(root_hit != null and root_hit.instigator_team == CombatTeam.ENEMY and root_hit.instigator_id == bloated_id
		and not root_hit.is_player_instigated() and root_hit.generation == 0,
		"the poison chain is rooted in the ENEMY (the Bloated), never in the player")
	var death: RefCounted = assisted.call("get_death_context") if is_instance_valid(assisted) else null
	check(death == null or not bool(death.call("get_killing_hit").call("is_player_source")),
		"the frozen killing hit is the boss's, not the player's")
	check(int(boss.get("charge_enemy_kills")) == 3, "the boss reports three charge kills")
	check(int(arena.combat.death_procs_withheld) >= withheld_before + 3, "no weapon proc for charge kills (procs withheld explicitly)")


# ------------------------------------------------------------ lifecycle --

func _test_lifecycle() -> void:
	# Pause.
	var arena: Node = await new_arena()
	var start := Vector3(0.0, 0.0, -4.0)
	var jackal := spawn(arena, JACKAL, start)
	place_hero(arena, start + Vector3(5.0, 0.0, 4.0))
	jackal.call("_start_telegraph", Vector3(0.0, 0.0, 1.0))
	var model: RefCounted = jackal.get("tracking")
	for index in range(120):
		await physics_frame
		if int(jackal.get("state")) == J_CHARGE and float(model.get(&"travelled")) > 0.5:
			break
	var at := jackal.global_position
	var progress := float(model.get(&"travelled"))
	var turn := float(model.get(&"cumulative"))
	var paused_fan: Node = jackal.get("fan")
	var fan_shown := paused_fan != null and bool(paused_fan.call(&"is_shown"))
	paused = true
	await physics(30)
	check(jackal.global_position == at and float(model.get(&"travelled")) == progress and float(model.get(&"cumulative")) == turn,
		"pause freezes the sprint, the window progress and the turn budget")
	check(paused_fan == null or bool(paused_fan.call(&"is_shown")) == fan_shown,
		"pause freezes the warning too (the fan is neither cleared nor advanced)")
	paused = false
	await physics(2)
	check(float(model.get(&"travelled")) > progress, "unpaused, the same charge continues (no catch-up burst)")
	# Travel cancel.
	arena.combat.cancel_hostile_for_travel()
	var fan: Node = jackal.get("fan")
	check(int(jackal.get("state")) == J_RECOVER and not jackal.is_in_group(CHARGER_GROUP) and not jackal.is_in_group(ATTACK_GROUP),
		"travel: the running sprint ends at once (RECOVER, groups left)")
	check(not bool(model.get(&"active")) and jackal.call("current_player_attack") == null
		and (fan == null or not bool(fan.call(&"is_shown"))), "travel: tracker closed, no contact offered, no fan")
	var impacts: Dictionary = (jackal.call("tracking_snapshot") as Dictionary)["impacts"]
	check(not bool(impacts.get("open", true)), "travel: the per-charge ledger is closed (never reopened by a stale step)")
	# Death mid-sprint.
	await clear_area(arena)
	var dying := spawn(arena, JACKAL, start)
	place_hero(arena, start + Vector3(0.0, 0.0, 20.0))
	dying.call("_start_telegraph", Vector3(0.0, 0.0, 1.0))
	for index in range(120):
		await physics_frame
		if int(dying.get("state")) == J_CHARGE:
			break
	var dying_fan: Node = dying.get("fan")
	dying.call("take_hit", 1.0e6)
	check(bool(dying.get("is_dead")) and dying.call("current_player_attack") == null and not dying.is_in_group(CHARGER_GROUP)
		and (dying_fan == null or not bool(dying_fan.call(&"is_shown"))), "death mid-sprint: no attack, no group, no fan")
	# The run's presentation clear (travel / result / finale) hides every fan.
	await clear_area(arena)
	var shown := spawn(arena, JACKAL, start)
	place_hero(arena, start + Vector3(4.0, 0.0, 6.0))
	shown.call("_start_telegraph", Vector3(0.0, 0.0, 1.0))
	var telegraph_fan: Node = shown.get("fan")
	var was_shown := telegraph_fan != null and bool(telegraph_fan.call(&"is_shown"))
	arena.combat.clear_attack_presentation()
	check(was_shown and not bool(telegraph_fan.call(&"is_shown")),
		"a telegraph fan was shown and CombatController.clear_attack_presentation hid it (group)")
	# Result cancel of a boss sprint.
	var result_arena: Node = await new_arena()
	var boss: Node3D = await spawn_boss(result_arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -8.0))
	if boss != null:
		place_hero(result_arena, boss.global_position + Vector3(0.0, 0.0, 30.0))
		boss.call("_start_windup", charge_pattern(boss), Vector3(0.0, 0.0, 1.0))
		for index in range(240):
			await physics_frame
			if int(boss.get("state")) == B_ATTACK:
				break
		check(boss.is_in_group(CHARGER_GROUP), "result: the sprinting boss is a tracked charger")
		result_arena.combat.close_hostile_attacks()
		var boss_impacts: Dictionary = (boss.call("tracking_snapshot") as Dictionary)["impacts"]
		check(int(boss.get("state")) == B_RECOVERY and not boss.is_in_group(CHARGER_GROUP) and not bool(boss_impacts.get("open", true)),
			"result / close: the boss sprint ends now, ledger closed, group left")
		check(not bool(boss.call("is_run_live")), "after close the service is not live: no further enemy impact can start")
		var sweeps_after_close := int(boss_impacts.get("sweeps", 0))
		await physics(30)
		var later_impacts: Dictionary = (boss.call("tracking_snapshot") as Dictionary)["impacts"]
		check(int(later_impacts.get("sweeps", 0)) == sweeps_after_close and not bool(later_impacts.get("open", true)),
			"no stale step reopens the closed ledger or sweeps again")
	# A target freed / killed inside the damage callbacks.
	var cb_arena: Node = await new_arena()
	var cb_boss: Node3D = await spawn_boss(cb_arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -8.0))
	if cb_boss == null:
		check(false, "the callback boss spawns")
		return
	var origin := cb_boss.global_position
	var first := spawn(cb_arena, WALKER, origin + Vector3(0.2, 0.0, 3.0), 1.0)
	var doomed := spawn(cb_arena, WALKER, origin + Vector3(-0.2, 0.0, 3.4), 3.0)
	var freed := spawn(cb_arena, WALKER, origin + Vector3(0.0, 0.0, 6.0), 3.0)
	var later := spawn(cb_arena, WALKER, origin + Vector3(0.3, 0.0, 9.0), 3.0)
	var later_hp := health(later)
	first.defeated.connect(func(_enemy: Node3D) -> void:
		if is_instance_valid(doomed):
			doomed.queue_free())
	place_hero(cb_arena, origin + Vector3(0.0, 0.0, 30.0))
	await physics(2)
	freed.queue_free()
	await run_boss(cb_arena, cb_boss, Vector3(0.0, 0.0, 1.0))
	await physics(4)
	check(not alive(first) and not is_instance_valid(doomed) and not is_instance_valid(freed),
		"a kill callback freed a queued neighbour; a freed unit was skipped (no error, no stale hit)")
	check(absf(later_hp - health(later) - 100.0) < 0.001, "the rest of the sprint still hits the next unit exactly once")
	check(not cb_boss.is_in_group(CHARGER_GROUP) and not bool(((cb_boss.call("tracking_snapshot") as Dictionary)["impacts"] as Dictionary).get("open", true)),
		"no group or ledger leak after the sprint")
	check(int(cb_arena.combat.enemy_melee.call("held_count")) == 0, "no melee slot leak")


# -------------------------------------------------------------- density --

func _test_density() -> void:
	var arena: Node = await new_arena()
	var boss: Node3D = await spawn_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -14.0))
	if boss == null:
		check(false, "the density boss spawns")
		return
	var origin := boss.global_position
	var crowd: Array[Node3D] = []
	var spacing := 0.92
	var capped := false
	for row in range(30):
		for column in range(9):
			if crowd.size() >= 239 or capped:
				break
			var at := origin + Vector3((float(column) - 4.0) * spacing, 0.0, 2.2 + float(row) * spacing)
			var unit := spawn(arena, WALKER, at, 3.0)
			if unit == null:
				# The real live cap refused: the crowd is as dense as the run allows.
				capped = true
				break
			crowd.append(unit)
	print("info: density crowd %d real Walkers (live cap respected)" % crowd.size())
	check(crowd.size() >= 150, "a dense real crowd stands in the sprint (%d units)" % crowd.size())
	place_hero(arena, origin + Vector3(0.0, 0.0, 40.0))
	await physics(4)
	var start_hp := {}
	for unit in crowd:
		start_hp[unit.get_instance_id()] = health(unit)
	var reach := float(boss.call("charge_contact_radius")) + 0.45
	var strict := {}
	var loose := {}
	# Lambdas capture locals by value: the previous boss position lives in a
	# shared array so every call sees the last step's end.
	var previous := [boss.global_position]
	var segment_script := ChargeImpactsScript()
	var sampler := func(b: Node3D, _model: RefCounted) -> void:
		var now := b.global_position
		var from: Vector3 = previous[0]
		if int(b.get("state")) == B_ATTACK or int(b.get("state")) == B_RECOVERY:
			for unit in crowd:
				if not is_instance_valid(unit):
					continue
				var d := float(segment_script.call(&"segment_distance", unit.global_position, from, now))
				if d <= reach - 0.05:
					strict[unit.get_instance_id()] = true
				if d <= reach + 0.05:
					loose[unit.get_instance_id()] = true
		previous[0] = now
	await run_boss(arena, boss, Vector3(0.0, 0.0, 1.0), sampler)
	await physics(2)
	var hit := {}
	var exact := true
	for unit in crowd:
		if not is_instance_valid(unit):
			continue
		var lost := float(start_hp[unit.get_instance_id()]) - health(unit)
		if lost > 0.0:
			hit[unit.get_instance_id()] = true
			if absf(lost - 100.0) > 0.001:
				exact = false
	var missed := 0
	for id: int in strict:
		if not hit.has(id):
			missed += 1
	var outside := 0
	for id: int in hit:
		if not loose.has(id):
			outside += 1
	var impacts: Dictionary = (boss.call("tracking_snapshot") as Dictionary)["impacts"]
	print("info: density swept strict=%d loose=%d hit=%d missed=%d outside=%d pages=%d full_pages=%d peak_candidates=%d rays=%d budget_refusals=%d"
		% [strict.size(), loose.size(), hit.size(), missed, outside, int(impacts.get("pages", 0)), int(impacts.get("full_pages", 0)),
		int(impacts.get("peak_candidates_per_step", 0)), int(impacts.get("sight_rays", 0)), int(impacts.get("budget_refusals", 0))])
	check(strict.size() >= 20, "the sprint really swept a dense part of the crowd (%d units)" % strict.size())
	check(missed == 0, "every unit the oracle saw swept was hit (%d missed)" % missed)
	check(outside == 0, "nobody outside the swept geometry was hit (%d)" % outside)
	check(exact, "every hit unit lost exactly 100 HP (once per charge)")
	# CHANGED BOUNDS (ChargeImpacts SAME-STEP COVERAGE / COST): 8
	# pages x 32 candidate slots per step and at most ONE ray per candidate.
	var step_cap := int(ChargeImpactsScript().get_script_constant_map().get("MAX_CANDIDATES_PER_STEP", 0))
	check(step_cap == 256 and int(impacts.get("peak_candidates_per_step", 0)) <= step_cap
		and int(impacts.get("peak_rays_per_step", 0)) <= int(impacts.get("peak_candidates_per_step", 0)),
		"bounded broadphase: <= 256 candidates per step and never more rays than candidates (peak %d / %d)"
		% [int(impacts.get("peak_candidates_per_step", 0)), int(impacts.get("peak_rays_per_step", 0))])
	check(int(impacts.get("sight_rays", 0)) <= int(impacts.get("candidates_seen", 0)) + int(impacts.get("player_sweeps", 0)),
		"bounded rays: <= one per enemy candidate (+ one per player sweep); no end-of-charge drain rays")
	check(int(impacts.get("budget_refusals", 0)) == 0 and int(impacts.get("pending", -1)) == 0,
		"SAME-STEP: no swept candidate was refused by the step budget and nothing is carried over")
	check(int(impacts.get("ledger_full_refusals", 0)) == 0 and int(impacts.get("ledger", 0)) == hit.size(),
		"the ledger recorded exactly the hit units, never full")
	check(not boss.is_in_group(CHARGER_GROUP), "the dense sprint ended cleanly")


# ------------------------------------------------------- shared helpers --

func spawn_configured_boss(arena: Node, path: String, at: Vector3, stage: int, regular: bool) -> Node3D:
	# The real boss through the director's setup hook with an explicit stage and
	# the escalation decision (BossDirector's order: configure_boss, then
	# configure_stage_escalation, BEFORE add_child), emerged, never attacking
	# by itself.
	var definition := load(path) as BossDefinition
	var setup := func(node: Node) -> void:
		node.call("configure_boss", definition, stage)
		node.call("configure_stage_escalation", regular)
	var boss: Node3D = arena.director.spawn_definition(definition.enemy, {"setup": setup}, at)
	if boss == null:
		return null
	boss.set("screen_check_override", 0)
	for index in range(400):
		if int(boss.get("state")) == B_APPROACH:
			break
		await physics_frame
	boss.set("cooldown_remaining", 1.0e6)
	return boss


func slam_pattern(boss: Node3D) -> BossAttackPattern:
	for pattern: BossAttackPattern in (boss.get("boss") as BossDefinition).patterns:
		if pattern.kind == BossAttackPattern.Kind.SLAM:
			return pattern
	return null


func slam_columns(arena: Node) -> Dictionary:
	# The live slam pieces: the outer boss_pulse columns (creation order) and
	# the central boss_slam column.
	var outer: Array[Node3D] = []
	var central: Node3D = null
	for field: Node3D in arena.hazards.live_hazards():
		var id: StringName = (field.get("definition") as HazardDefinition).id
		if id == &"boss_pulse":
			outer.append(field)
		elif id == &"boss_slam":
			central = field
	return {"outer": outer, "central": central}


func ring_point(orbit: RefCounted, bearing: float, radial: float, height: float) -> Vector3:
	# A point at `bearing` around the orbit's FROZEN centre, `radial` metres
	# outside the ring (negative: inside).
	var center: Vector3 = orbit.get(&"center")
	var radius := float(orbit.get(&"radius")) + radial
	return Vector3(center.x + cos(bearing) * radius, height, center.z + sin(bearing) * radius)


func _wall_facing(arena: Node, center: Vector3, normal: Vector3, thickness: float, width: float) -> StaticBody3D:
	# A real WORLD-layer wall whose face looks along `normal` (flat).
	var wall := _wall(arena, center, thickness, width)
	var flat_normal := Vector3(normal.x, 0.0, normal.z).normalized()
	wall.global_rotation = Vector3(0.0, atan2(flat_normal.x, flat_normal.z), 0.0)
	return wall


# ----------------------------------------------------------- retirement --

func _test_retirement() -> void:
	# Attack-epoch retirement through the REAL owners (Jackal, Dune Abomination).
	var arena: Node = await new_arena()
	var start := Vector3(0.0, 0.0, -4.0)
	var snapshot := Vector3(0.0, 0.0, 1.0)
	var jackal := spawn(arena, JACKAL, start)
	var walker := spawn(arena, WALKER, start + Vector3(0.2, 0.0, 3.0), 3.0)
	if jackal == null or walker == null:
		check(false, "the retirement staging spawns")
		return
	place_hero(arena, start + Vector3(0.0, 0.0, 30.0))
	await run_jackal(arena, jackal, snapshot)
	await physics(4)
	var impacts: RefCounted = jackal.get("impacts")
	var first_flight := int(impacts.get(&"attack_id")) if impacts != null else 0
	check(impacts != null and not bool(impacts.get(&"open")) and first_flight > 0
		and int(walker.get("charge_shoves_received")) == 1,
		"a real finished Jackal charge retired its epoch (flight %d) after ONE shove" % first_flight)
	if impacts == null:
		return
	check(not bool(impacts.call(&"begin", first_flight)) and not bool(impacts.get(&"open"))
		and int(impacts.call(&"ledger_size")) == 1 and int(impacts.get(&"stale_begins")) == 1,
		"NEGATIVE: a stale begin() with the finished charge's REAL flight id neither reopens nor erases its ledger")
	var stale := int(jackal.call("_apply_charge_impacts", impacts, jackal.global_position,
		jackal.global_position + snapshot * 4.0, jackal.get("_charge_provenance"), 0.0, 0.8, 0.2, snapshot, first_flight))
	check(stale == 0 and int(walker.get("charge_shoves_received")) == 1,
		"NEGATIVE: a stale impact step of the finished charge acts on nobody")
	# A genuinely LATER charge of the same Jackal: a new epoch, one more shove.
	walker.global_position = jackal.global_position + Vector3(0.2, 0.0, 3.0)
	place_hero(arena, jackal.global_position + Vector3(0.0, 0.0, 30.0))
	await physics(2)
	await run_jackal(arena, jackal, snapshot)
	await physics(4)
	var second_flight := int(impacts.get(&"attack_id"))
	check(second_flight > first_flight and int(impacts.get(&"epoch_high")) == second_flight
		and int(impacts.get(&"attacks_begun")) == 2, "POSITIVE: the later genuine charge opened its own epoch (%d > %d)"
		% [second_flight, first_flight])
	check(int(walker.get("charge_shoves_received")) == 2, "POSITIVE: the genuinely later charge shoves the same Walker once more")
	# An OLDER begin() while a newer boss sprint runs (a stale reentrant callback).
	await clear_area(arena)
	var boss: Node3D = await spawn_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -8.0))
	if boss == null:
		check(false, "the retirement boss spawns")
		return
	var target := spawn(arena, WALKER, boss.global_position + Vector3(0.3, 0.0, 4.0), 5.0)
	var target_hp := health(target)
	place_hero(arena, boss.global_position + Vector3(0.0, 0.0, 25.0))
	var probed := [false, 0, 0, 0]
	var reenter := func(b: Node3D, _model: RefCounted) -> void:
		var model: RefCounted = b.get("impacts")
		if not bool(probed[0]) and model != null and bool(model.get(&"open")) and int(model.call(&"ledger_size")) >= 1:
			probed[0] = true
			probed[1] = int(model.get(&"attack_id"))
			model.call(&"begin", first_flight)
			probed[2] = int(model.get(&"attack_id"))
			probed[3] = int(model.call(&"ledger_size"))
	await run_boss(arena, boss, Vector3(0.0, 0.0, 1.0), reenter)
	await physics(4)
	check(bool(probed[0]) and int(probed[2]) == int(probed[1]) and int(probed[1]) > first_flight and int(probed[3]) >= 1,
		"NEGATIVE: an OLDER begin() during the running boss sprint keeps the newer epoch and its ledger")
	check(absf(target_hp - health(target) - 100.0) < 0.001, "... and the Walker still lost exactly 100 HP, once")
	# A travel cancel retires the sprint: nothing reopens it afterwards.
	boss.set("state", B_APPROACH)
	boss.set("cooldown_remaining", 1.0e6)
	await physics(2)
	place_hero(arena, boss.global_position + Vector3(0.0, 0.0, 30.0))
	boss.call("_start_windup", charge_pattern(boss), Vector3(0.0, 0.0, 1.0))
	for index in range(240):
		await physics_frame
		if int(boss.get("state")) == B_ATTACK:
			break
	var boss_impacts: RefCounted = boss.get("impacts")
	var running := int(boss_impacts.get(&"attack_id"))
	arena.combat.cancel_hostile_for_travel()
	check(not bool(boss_impacts.get(&"open")) and not bool(boss_impacts.call(&"begin", running)),
		"travel retired the running sprint; its own id can not reopen it")
	var after_cancel := int(boss.call("_apply_charge_impacts", boss_impacts, boss.global_position,
		boss.global_position + Vector3(0.0, 0.0, 3.0), boss.get("_charge_provenance"), 100.0, 1.2, 0.25,
		Vector3(0.0, 0.0, 1.0), running))
	check(after_cancel == 0, "a stale impact call after the cancel deals nothing")
	check(int(boss_impacts.call(&"pending_size")) == 0 and int(boss_impacts.get(&"stale_begins")) >= 2
		and int(boss_impacts.get(&"epoch_high")) == running,
		"the cancel left nothing carried over; both stale begins were refused and counted; the epoch mark stays %d" % running)


# ----------------------------------------------------------- density240 --

func _test_density240() -> void:
	# Density: the REAL authored 240 live cap (positive AND negative).
	for hz: int in [60, 30]:
		var arena: Node = await new_arena()
		await set_rate(hz)
		var director: Node = arena.director
		check(int(director.max_enemies) == 240, "%d Hz: the authored live cap is 240" % hz)
		var boss: Node3D = await spawn_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -9.0))
		if boss == null:
			check(false, "%d Hz: the density boss spawns" % hz)
			continue
		var origin := boss.global_position
		var path_point := origin + Vector3(0.0, 0.0, 5.0)
		var side_point := origin + Vector3(4.5, 0.0, 5.0)
		var on_path: Array[Node3D] = []
		var beside: Array[Node3D] = []
		var start_hp := {}
		var walker_definition := load(WALKER) as EnemyDefinition
		for index in range(239):
			var at := path_point if index < 219 else side_point
			var body: Node3D = director.spawn_definition(walker_definition, {"health_multiplier": 10.0, "xp_reward": 0,
				"provenance": DamageSource.PROVENANCE_REGULAR}, at)
			if body == null:
				break
			body.set_physics_process(false)
			start_hp[body.get_instance_id()] = health(body)
			if index < 219:
				on_path.append(body)
			else:
				beside.append(body)
		check(on_path.size() == 219 and beside.size() == 20 and int(director.live_enemy_count()) == 240,
			"%d Hz: real 240 live cap = 1 boss + 219 stacked ON the path + 20 stacked 4.5 m beside it" % hz)
		place_hero(arena, origin + Vector3(0.0, 0.0, 30.0))
		await physics(3)
		var boss_hp := health(boss)
		var all_bodies: Array[Node3D] = []
		all_bodies.append_array(on_path)
		all_bodies.append_array(beside)
		var oracle_stats := _new_oracle_stats(boss)
		var oracle := _same_step_oracle(boss, all_bodies, start_hp, oracle_stats)
		var began := Time.get_ticks_usec()
		var facts: Dictionary = await run_boss(arena, boss, Vector3(0.0, 0.0, 1.0), oracle)
		var elapsed_ms := float(Time.get_ticks_usec() - began) / 1000.0
		await physics(2)
		var exact := 0
		var wrong := 0
		for body in on_path:
			var debit := float(start_hp[body.get_instance_id()]) - health(body)
			if absf(debit - 100.0) < 0.001:
				exact += 1
			else:
				wrong += 1
		var untouched := 0
		for body in beside:
			if float(start_hp[body.get_instance_id()]) - health(body) == 0.0:
				untouched += 1
		var impacts: Dictionary = (boss.call("tracking_snapshot") as Dictionary)["impacts"]
		print("info: density240 %d Hz exact=%d wrong=%d untouched=%d sweeps=%d pages=%d peak_candidates=%d peak_rays=%d rays=%d budget_refusals=%d max_debited_in_one_step=%d late=%d off=%d wall_ms=%.1f (no FPS claim)"
			% [hz, exact, wrong, untouched, int(impacts.get("sweeps", 0)), int(impacts.get("pages", 0)),
			int(impacts.get("peak_candidates_per_step", 0)), int(impacts.get("peak_rays_per_step", 0)),
			int(impacts.get("sight_rays", 0)), int(impacts.get("budget_refusals", 0)), int(oracle_stats["max_new"]),
			int(oracle_stats["late"]), int(oracle_stats["off"]), elapsed_ms])
		check(bool(facts["attacked"]), "%d Hz: the real sprint ran through the crowd" % hz)
		check(exact == 219 and wrong == 0,
			"%d Hz POSITIVE: every one of the 219 crossed Walkers lost exactly 100 HP once (%d exact, %d wrong)" % [hz, exact, wrong])
		check(untouched == 20, "%d Hz NEGATIVE: the 20 Walkers beside the path lost nothing (%d untouched)" % [hz, untouched])
		check(int(impacts.get("ledger", 0)) == 219 and int(impacts.get("ledger_full_refusals", 0)) == 0
			and int(impacts.get("budget_refusals", 0)) == 0 and int(impacts.get("pending", -1)) == 0,
			"%d Hz: ledger 219, never full, no candidate refused by the step budget, nothing carried over" % hz)
		# SAME-STEP COVERAGE (replaces the retired "deferred and
		# admitted later" expectation): the dense stack is judged AND debited in
		# the very step that sweeps it, beyond the retired 32-target budget.
		check(int(oracle_stats["max_new"]) > 32 and int(impacts.get("peak_rays_per_step", 0)) > 32,
			"%d Hz POSITIVE: ONE physics step debited %d Walkers (> the retired 32 budget; peak %d rays in that step)"
			% [hz, int(oracle_stats["max_new"]), int(impacts.get("peak_rays_per_step", 0))])
		check(int(oracle_stats["steps"]) > 0 and int(oracle_stats["late"]) == 0 and int(oracle_stats["off"]) == 0,
			"%d Hz SAME-STEP: every Walker a step strictly reached was debited IN that step (%d late) and no debit fell outside its own step's segment (%d off)"
			% [hz, int(oracle_stats["late"]), int(oracle_stats["off"])])
		check(int(impacts.get("peak_candidates_per_step", 0)) <= 256
			and int(impacts.get("peak_rays_per_step", 0)) <= int(impacts.get("peak_candidates_per_step", 0)),
			"%d Hz: bounded per-step work (<= 256 candidates, never more rays than candidates)" % hz)
		check(int(director.max_enemies) == 240 and int(director.live_enemy_count()) == 240 and health(boss) == boss_hp,
			"%d Hz: cap unchanged, no deaths or extra actors, the boss untouched" % hz)
	await _density240_escape()


func _new_oracle_stats(boss: Node3D) -> Dictionary:
	return {"from": boss.global_position, "prev_state": int(boss.get("state")), "max_new": 0, "late": 0, "off": 0,
		"steps": 0, "debited": {}}


func _same_step_oracle(boss: Node3D, bodies: Array[Node3D], start_hp: Dictionary, stats: Dictionary) -> Callable:
	# Per-step SAME-STEP oracle for bodies whose own physics is off
	# (they never move by themselves). After each real boss step: every body
	# newly debited in THAT step must lie within that step's own actual
	# segment reach ("off" counts violations: no later / off-path payment),
	# and every still undebited body the step's segment strictly reached must
	# have been debited in that very step ("late" counts violations). "max_new"
	# is the largest number of bodies debited by one step.
	var reach := float(boss.call("charge_contact_radius"))
	if not bodies.is_empty():
		reach += float(bodies[0].call("get_body_radius"))
	var segment_script := ChargeImpactsScript()
	return func(b: Node3D, _model: RefCounted) -> void:
		var now := b.global_position
		var from: Vector3 = stats["from"]
		var before_state := int(stats["prev_state"])
		var state_now := int(b.get("state"))
		stats["from"] = now
		stats["prev_state"] = state_now
		if before_state != B_ATTACK and state_now != B_ATTACK:
			return
		stats["steps"] = int(stats["steps"]) + 1
		var debited: Dictionary = stats["debited"]
		var fresh := 0
		for body: Node3D in bodies:
			if not is_instance_valid(body):
				continue
			var id := body.get_instance_id()
			if debited.has(id):
				continue
			var d := float(segment_script.call(&"segment_distance", body.global_position, from, now))
			if health(body) < float(start_hp[id]):
				debited[id] = true
				fresh += 1
				if d > reach + 0.05:
					stats["off"] = int(stats["off"]) + 1
			elif before_state == B_ATTACK and d <= reach - 0.05:
				stats["late"] = int(stats["late"]) + 1
		stats["max_new"] = maxi(int(stats["max_new"]), fresh)


func _density240_escape() -> void:
	# Pending-escape guard (same-step coverage): REAL normal
	# Abomination + 239 real Walkers at the authored 240 cap. 237 stacked ON
	# the path, two more further along the SAME path (the "mover" and the
	# "stayer", 0.3 m apart). In the step the stack is first debited both are
	# still unjudged (not yet reached); the mover then leaves the path for a
	# clear point 7 m BEHIND the charge origin (same floor, alive, eligible, no
	# wall), beyond every actual segment. NEGATIVE: the mover never loses HP
	# (no carried-over contact, no natural-end payment) and is never ledgered.
	# POSITIVE controls: the stayer (same spot, not moved) and the whole stack
	# lose exactly 100 HP once; the stack is debited in ONE step (> 32).
	var escape_arena: Node = await new_arena()
	var director: Node = escape_arena.director
	var escape_boss: Node3D = await spawn_boss(escape_arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -9.0))
	if escape_boss == null:
		check(false, "escape: the boss spawns")
		return
	var origin := escape_boss.global_position
	var walker_definition := load(WALKER) as EnemyDefinition
	var stack: Array[Node3D] = []
	var all_bodies: Array[Node3D] = []
	var start_hp := {}
	for index in range(239):
		var at := origin + Vector3(0.0, 0.0, 5.0)
		if index == 237:
			at = origin + Vector3(0.0, 0.0, 9.0)
		elif index == 238:
			at = origin + Vector3(0.3, 0.0, 9.0)
		var body: Node3D = director.spawn_definition(walker_definition, {"health_multiplier": 10.0, "xp_reward": 0,
			"provenance": DamageSource.PROVENANCE_REGULAR}, at)
		if body == null:
			break
		body.set_physics_process(false)
		start_hp[body.get_instance_id()] = health(body)
		all_bodies.append(body)
		if index < 237:
			stack.append(body)
	check(all_bodies.size() == 239 and stack.size() == 237 and int(director.live_enemy_count()) == 240,
		"escape: real 240 cap = 1 boss + 237 stacked + mover + stayer on the same path")
	if all_bodies.size() != 239:
		return
	var mover: Node3D = all_bodies[237]
	var stayer: Node3D = all_bodies[238]
	var mover_hp := health(mover)
	var stayer_hp := health(stayer)
	place_hero(escape_arena, origin + Vector3(0.0, 0.0, 30.0))
	await physics(3)
	var oracle_stats := _new_oracle_stats(escape_boss)
	var oracle := _same_step_oracle(escape_boss, all_bodies, start_hp, oracle_stats)
	var escape := {"moved": false, "mover_unjudged": false, "stayer_unjudged": false}
	var behind := origin + Vector3(0.0, 0.0, -7.0)
	var step_and_escape := func(b: Node3D, model: RefCounted) -> void:
		oracle.call(b, model)
		if bool(escape["moved"]):
			return
		for body: Node3D in stack:
			if health(body) < float(start_hp[body.get_instance_id()]):
				escape["moved"] = true
				escape["mover_unjudged"] = health(mover) == mover_hp
				escape["stayer_unjudged"] = health(stayer) == stayer_hp
				mover.global_position = Vector3(behind.x, mover.global_position.y, behind.z)
				break
	var facts: Dictionary = await run_boss(escape_arena, escape_boss, Vector3(0.0, 0.0, 1.0), step_and_escape)
	await physics(90)
	var stack_exact := 0
	for body in stack:
		if absf(float(start_hp[body.get_instance_id()]) - health(body) - 100.0) < 0.001:
			stack_exact += 1
	var ledger: RefCounted = escape_boss.get("impacts")
	var impacts: Dictionary = (escape_boss.call("tracking_snapshot") as Dictionary)["impacts"]
	print("info: density240 escape moved=%s mover_debit=%.1f stayer_debit=%.1f stack_exact=%d max_debited_in_one_step=%d late=%d off=%d"
		% [bool(escape["moved"]), mover_hp - health(mover), stayer_hp - health(stayer), stack_exact,
		int(oracle_stats["max_new"]), int(oracle_stats["late"]), int(oracle_stats["off"])])
	check(bool(facts["attacked"]) and bool(escape["moved"]) and bool(escape["mover_unjudged"]) and bool(escape["stayer_unjudged"]),
		"escape: when the stack was first debited, mover and stayer were both still unjudged; the mover then left the path")
	check(mover_hp - health(mover) == 0.0 and ledger != null and not bool(ledger.call(&"has_hit", mover.get_instance_id())),
		"escape NEGATIVE: the previously unjudged target that left the path never loses HP and is never ledgered (debit %.1f)"
		% (mover_hp - health(mover)))
	check(absf(stayer_hp - health(stayer) - 100.0) < 0.001,
		"escape POSITIVE control: the stayer at the same spot (not moved) lost exactly 100 HP once")
	check(stack_exact == 237 and int(oracle_stats["max_new"]) > 32,
		"escape POSITIVE: all 237 stacked Walkers lost exactly 100 HP, debited by ONE step (%d)" % int(oracle_stats["max_new"]))
	check(int(oracle_stats["late"]) == 0 and int(oracle_stats["off"]) == 0 and int(impacts.get("ledger", 0)) == 238
		and int(impacts.get("budget_refusals", 0)) == 0 and int(impacts.get("pending", -1)) == 0,
		"escape SAME-STEP: no late or off-path debit; ledger = 238 (stack + stayer); nothing refused or carried over")
	check(int(director.max_enemies) == 240 and int(director.live_enemy_count()) == 240 and ledger != null
		and not bool(ledger.get(&"open")), "escape: same real 240 cap, no deaths or extra actors, the attack retired")


# ------------------------------------------------------------ escalated --

func _test_escalated() -> void:
	for hz: int in [30, 60, 120]:
		for side: float in [1.0, -1.0]:
			var arena: Node = await new_arena()
			await set_rate(hz)
			var label := "%d Hz %s" % [hz, "right" if side > 0.0 else "left"]
			var boss: Node3D = await spawn_configured_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -6.0), 2, true)
			if boss == null:
				check(false, "%s: the escalated boss spawns" % label)
				continue
			check(bool(boss.call("is_escalated")), "%s: a REAL escalated Abomination (stage 2, regular event)" % label)
			# Straight ahead during the windup; the player steps FAR aside only
			# once the REAL sprint started (a windup-only aim can not pass).
			place_hero(arena, boss.global_position + Vector3(0.0, 0.0, 12.0))
			var stepped := [false]
			var step_aside := func(b: Node3D, _model: RefCounted) -> void:
				if not bool(stepped[0]) and int(b.get("state")) == B_ATTACK:
					stepped[0] = true
					place_hero(arena, b.global_position + Vector3(9.0 * side, 0.0, 3.0))
			var facts: Dictionary = await run_boss(arena, boss, Vector3(0.0, 0.0, 1.0), step_aside)
			var profile: Dictionary = (boss.call("tracking_snapshot") as Dictionary)["profile"]
			check(near_value(float(profile.get("max_turn_degrees", 0.0)), 30.0) and near_value(float(profile.get("window_fraction", 0.0)), 0.5)
				and near_value(float(profile.get("turn_rate_degrees", 0.0)), 60.0) and int(boss.get("escalated_tracking_attacks")) == 1,
				"%s: the frozen escalated profile is 50 %% / 60 deg/s / 30 deg" % label)
			check(bool(facts["attacked"]) and absf(absf(float(facts["signed"])) - 30.0) < 0.01
				and signf(float(facts["signed"])) == side,
				"%s: exactly the 30 deg budget (%.3f) towards the side the player stepped to AFTER the sprint began"
				% [label, float(facts["signed"])])
			check(float(facts["turn_after_lock"]) < 0.0001 and absf(float(facts["window"]) - 6.5) < 0.001
				and float(facts["lock_progress"]) >= float(facts["window"]) - 0.0001,
				"%s: locked after 50 %% of the 13 m sprint (6.5 m), no later turn" % label)
			check(float(boss.get("charge_travelled")) <= float(boss.call("get_charge_distance")) + 0.001
				and near_value(charge_pattern(boss).charge_speed, 11.0) and near_value(charge_pattern(boss).hp_damage, 40.0),
				"%s: tracking never extends the range; speed and the 40 HP profile unchanged" % label)
			check(not arena.run_state.is_infected() and bool(stepped[0]), "%s: noninfecting; the side-step really happened mid-sprint" % label)
	# Identity / stage gates and the normal control.
	var gate_arena: Node = await new_arena()
	var normal: Node3D = await spawn_configured_boss(gate_arena, ABOMINATION_BOSS, Vector3(-10.0, 0.0, -6.0), 1, true)
	var non_regular: Node3D = await spawn_configured_boss(gate_arena, ABOMINATION_BOSS, Vector3(10.0, 0.0, -6.0), 2, false)
	check(normal != null and non_regular != null and not bool(normal.call("is_escalated"))
		and not bool(non_regular.call("is_escalated")), "gates: the first appearance and a non-regular stage-2 event stay normal")
	if normal != null:
		place_hero(gate_arena, normal.global_position + Vector3(9.0, 0.0, 4.0))
		var facts: Dictionary = await run_boss(gate_arena, normal, Vector3(0.0, 0.0, 1.0))
		check(absf(float(facts["signed"]) - 18.0) < 0.01 and int(normal.get("escalated_tracking_attacks")) == 0,
			"CONTROL: the normal Abomination keeps exactly its 18 deg budget (%.3f)" % float(facts["signed"]))
	if non_regular != null:
		non_regular.call("_start_windup", charge_pattern(non_regular), Vector3(0.0, 0.0, 1.0))
		var gate_profile: Dictionary = (non_regular.call("tracking_snapshot") as Dictionary)["profile"]
		check(near_value(float(gate_profile.get("max_turn_degrees", 0.0)), 18.0), "the non-regular event freezes the normal 18 deg profile")
	var saint_arena: Node = await new_arena()
	var saint: Node3D = await spawn_configured_boss(saint_arena, SAINT_BOSS, Vector3(0.0, 0.0, -8.0), 2, true)
	if saint == null:
		check(false, "the Saint spawns for the identity gate")
		return
	saint.call("_start_windup", charge_pattern(saint), Vector3(0.0, 0.0, 1.0))
	var saint_profile: Dictionary = (saint.call("tracking_snapshot") as Dictionary)["profile"]
	check(not bool(saint.call("is_escalated")) and near_value(float(saint_profile.get("max_turn_degrees", 0.0)), 22.0),
		"the Thirsting Saint (an extending script) is refused by identity and keeps its 22 deg Mirror Lunge")


func near_value(a: float, b: float, tolerance: float = 0.001) -> bool:
	return absf(a - b) <= tolerance


# ---------------------------------------------------------------- orbit --

func _test_orbit() -> void:
	# The escalation Phase 2 orbit staging, then the real
	# request-capacity cases (each in its own fresh arena, so an early return
	# of one part never skips the other).
	await _test_orbit_motion()
	for fill: int in [0, 16, 13]:
		await _orbit_capacity_case(fill)


func boss_attack_total(boss: Node3D) -> int:
	# Natural ATTACK entries of every pattern (attacks_by_id).
	var total := 0
	for value: Variant in (boss.get("attacks_by_id") as Dictionary).values():
		total += int(value)
	return total


func _orbit_capacity_case(fill: int) -> void:
	# REAL REQUEST CAPACITY (permanent form of the independent
	# request-recovery control): `fill` valid remote boss_pulse filler requests
	# with distinct source ids occupy the REAL 16-entry HazardField queue in
	# the SAME frame as the real escalated slam (no cap, timing, budget or
	# setting changed; the fillers stand > 25 m away). The slam's central
	# request is pushed first, then its six outer orbit requests:
	#   fill 0   UNCONGESTED positive: all seven admitted, resolved by the real
	#            columns (no grace expiry, nothing retired);
	#   fill 16  all seven refused: no column exists, the six missing requests
	#            are retired at the ONE existing hold expiry;
	#   fill 13  partial: the centre and two outer columns admitted, four
	#            refused: the two REAL columns run their whole ACTIVE orbit while
	#            the boss stays planted, only the four missing are retired.
	# Every case: the boss naturally starts a LATER attack (positive), stays
	# alive / PLAYING, and no refused request ever becomes a column later.
	var label := "capacity fill=%d" % fill
	var arena: Node = await new_arena()
	var boss: Node3D = await spawn_configured_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -6.0), 2, true)
	if boss == null:
		check(false, "%s: the escalated slam boss spawns" % label)
		return
	var hero_body: CharacterBody3D = arena.player
	hero_body.set_physics_process(false)
	place_hero(arena, Vector3(0.0, 0.0, 3.0))
	var hero := hero_body.global_position
	# Natural scheduling from here on: on-screen, and the cooldown the first
	# slam's own RECOVERY sets (spawn_configured_boss parked it at 1e6 only
	# until that slam).
	boss.set("screen_check_override", 1)
	var slam := slam_pattern(boss)
	var free_slots := 16 - fill
	var expected_registered := clampi(free_slots - 1, 0, 6)
	var expected_rejected := maxi(0, 7 - free_slots)
	var expected_missing := 6 - expected_registered
	var rejected_before := int(arena.hazards.get("requests_rejected"))
	var accepted := 0
	# SAME FRAME: no await between the fillers and the slam's windup.
	for index in range(fill):
		if bool(arena.hazards.call("request_hazard", slam.pulse_hazard, hero + Vector3(25.0 + float(index), 0.0, 25.0),
				10000 + index)):
			accepted += 1
	boss.call("_start_windup", slam, hero - boss.global_position)
	var rejected := int(arena.hazards.get("requests_rejected")) - rejected_before
	var orbit: RefCounted = boss.get("current_slam_orbit")
	var windups_before := int(boss.get("windups_started"))
	var hold_limit := float(boss.get("slam_orbit_hold_limit"))
	await physics(3)
	if orbit == null:
		check(false, "%s: the real escalated slam froze its orbit" % label)
		hero_body.set_physics_process(true)
		return
	var registered := int(orbit.call(&"registered_count"))
	check(accepted == fill and int(orbit.get(&"requested")) == 6 and registered == expected_registered
		and rejected == expected_rejected,
		"%s: the real queue took %d fillers in the SAME frame; six requested, %d registered (%d), %d refused (%d)"
		% [label, accepted, registered, expected_registered, rejected, expected_rejected])
	check(int(orbit.call(&"missing_count")) == expected_missing and int(orbit.get(&"retired_missing")) == 0
		and bool(boss.call("slam_orbit_unresolved")),
		"%s: before the hold bound the %d missing requests are kept (unresolved, nothing retired early)" % [label, expected_missing])
	var real_columns: Array = orbit.call(&"live_columns")
	var centre: Vector3 = orbit.get(&"center")
	var initial := {}
	for field: Node3D in arena.hazards.live_hazards():
		initial[field.get_instance_id()] = true
	var max_elapsed := {}
	var ever_evicted := false
	var live_ok := true
	var attack_frames := 0
	var left_attack := false
	var live_at_exit := -1
	var unresolved_after_exit := true
	var late_columns := 0
	var later_windup := false
	var steps := 0
	while steps < 600:
		await physics_frame
		steps += 1
		var boss_state := int(boss.get("state"))
		var live_now := 0
		for entry: Variant in real_columns:
			if not is_instance_valid(entry):
				continue
			var column := entry as Node3D
			var column_id := column.get_instance_id()
			if bool(column.get("evicted")):
				ever_evicted = true
			max_elapsed[column_id] = maxf(float(max_elapsed.get(column_id, 0.0)), float(column.get("orbit_active_elapsed")))
			if not bool(column.get("evicted")) and bool(column.call("is_live")):
				live_now += 1
		if not left_attack:
			if boss_state == B_ATTACK:
				attack_frames += 1
			if live_now > 0 and ((boss_state != B_WINDUP and boss_state != B_ATTACK) or not bool(boss.call("slam_orbit_unresolved"))):
				live_ok = false
			if attack_frames > 0 and boss_state != B_ATTACK:
				left_attack = true
				live_at_exit = live_now
				unresolved_after_exit = bool(boss.call("slam_orbit_unresolved"))
		if not later_windup and int(boss.get("windups_started")) > windups_before:
			later_windup = true
		if not later_windup:
			# Until the boss's NEXT windup: no new hazard near this slam (a
			# refused request is never created or applied late).
			for field: Node3D in arena.hazards.live_hazards():
				if not initial.has(field.get_instance_id()) and flat(field.global_position, centre) < 8.0:
					late_columns += 1
		if boss_attack_total(boss) >= 2:
			break
	var active := float(orbit.get(&"active_seconds"))
	var all_completed := real_columns.size() == expected_registered and max_elapsed.size() == expected_registered \
		and not ever_evicted
	for key: Variant in max_elapsed:
		if float(max_elapsed[key]) < active - 0.05:
			all_completed = false
	check(left_attack and live_at_exit == 0 and live_ok,
		"%s: planted (WINDUP / ATTACK, unresolved) while ANY real column was live; left ATTACK with none live" % label)
	check(all_completed, "%s: every admitted real column ran its whole %.1f s ACTIVE orbit, never evicted or cut short (%d columns)"
		% [label, active, max_elapsed.size()])
	var grace := int(boss.get("slam_orbit_grace_expiries"))
	var retired := int(boss.get("slam_orbit_requests_retired"))
	if expected_missing > 0:
		check(grace == 1 and retired == expected_missing and int(orbit.get(&"retired_missing")) == expected_missing
			and int(orbit.get(&"retirements")) == 1 and int(orbit.get(&"requested")) == 6,
			"%s: exactly the %d missing requests retired at the ONE existing grace expiry; `requested` stays 6 (grace %d, retired %d)"
			% [label, expected_missing, grace, retired])
		check(attack_frames >= int(hold_limit * float(Engine.physics_ticks_per_second)) - 2,
			"%s: retirement only at the existing hold bound (%d ATTACK steps, bound %.2f s)" % [label, attack_frames, hold_limit])
	else:
		check(grace == 0 and retired == 0 and int(orbit.get(&"retired_missing")) == 0 and int(orbit.get(&"retirements")) == 0,
			"%s: UNCONGESTED: released by the real columns' resolution, nothing retired (grace %d)" % [label, grace])
		check(int(boss.get("slam_orbit_hold_steps")) > 0,
			"%s: UNCONGESTED: planted beyond attack_seconds until the real columns ended" % label)
	check(not unresolved_after_exit, "%s: the finished slam no longer blocks attacks once it left ATTACK" % label)
	check(late_columns == 0 and int(orbit.call(&"registered_count")) == expected_registered,
		"%s: no refused request became a column later (no late damage; %d late)" % [label, late_columns])
	check(boss_attack_total(boss) >= 2,
		"%s: the boss NATURALLY starts a later attack after the completed hold (attacks %d)" % [label, boss_attack_total(boss)])
	check(alive(boss) and bool(arena.flow.call("is_playing")), "%s: the boss and the run stay alive / PLAYING" % label)
	print("ORBIT_CAPACITY %s registered=%d rejected=%d attacks=%d grace=%d retired=%d attack_steps=%d hold=%.2f" % [label,
		registered, rejected, boss_attack_total(boss), grace, retired, attack_frames, hold_limit])
	hero_body.set_physics_process(true)


func _test_orbit_motion() -> void:
	var arena: Node = await new_arena()
	if not arena.combat.hit_accepted.is_connected(_on_hit):
		arena.combat.hit_accepted.connect(_on_hit)
	var boss: Node3D = await spawn_configured_boss(arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -6.0), 2, true)
	if boss == null:
		check(false, "the escalated slam boss spawns")
		return
	var center := boss.global_position
	place_hero(arena, center + Vector3(0.0, 0.0, 14.0))
	var hero_y: float = (arena.player as Node3D).global_position.y
	var slam := slam_pattern(boss)
	boss.call("_start_windup", slam, Vector3(0.0, 0.0, 1.0))
	await physics(3)
	var pieces := slam_columns(arena)
	var outer: Array[Node3D] = pieces["outer"]
	var central: Node3D = pieces["central"]
	var orbits_ok := outer.size() == 6
	for column in outer:
		if column.get("orbit") == null or column.get("orbit") != boss.get("current_slam_orbit"):
			orbits_ok = false
	check(orbits_ok and central != null and central.get("orbit") == null,
		"six outer columns share the slam's ONE frozen orbit; the central column has none")
	if outer.size() != 6 or central == null:
		return
	var orbit: RefCounted = outer[0].get("orbit")
	var direction := float(orbit.get(&"direction"))
	var frozen_center: Vector3 = orbit.get(&"center")
	var pulse: HazardDefinition = outer[0].get("definition")
	check(direction == 1.0 and Vector2(frozen_center.x - center.x, frozen_center.z - center.z).length() < 0.001
		and near_value(float(orbit.get(&"radius")), 5.5) and near_value(rad_to_deg(float(orbit.get(&"rate"))), 30.0),
		"the first admitted slam: centre = the snapshotted boss position, 5.5 m, 30 deg/s, direction +1")
	check(near_value(pulse.warning_seconds, 1.7) and near_value(pulse.active_seconds, 1.5) and near_value(pulse.hp_damage, 30.0)
		and not pulse.infects and pulse.id == &"boss_pulse" and near_value((central.get("definition") as HazardDefinition).active_seconds, 0.5),
		"outer: 1.7 s warning, 1.5 s active, 30 HP, no infection; the central column keeps 0.5 s")
	# WARNING: no motion, the footprint + direction shown.
	var at_warning: Array[Vector3] = []
	for column in outer:
		at_warning.append(column.global_position)
	var central_at := central.global_position
	await physics(12)
	var still := true
	for index in range(6):
		if outer[index].global_position.distance_to(at_warning[index]) > 0.0001:
			still = false
	var view_state: Dictionary = (outer[0].call("get_orbit_view") as Node).call("state")
	check(still and central.global_position.distance_to(central_at) < 0.0001, "WARNING: no column moves; the central column is fixed")
	check(bool(view_state.get("shown", false)) and near_value(absf(rad_to_deg(float(view_state["arc_to"]) - float(view_state["arc_from"]))), 45.0, 0.01)
		and float(view_state["direction"]) == direction, "WARNING: the whole 45 deg footprint and the rotation direction are shown")
	# Targets: A (a Tank: no ranged module) on column 1's mid-sweep (positive),
	# B moved after 1 s onto column 2's ALREADY SWEPT footprint (7.5 deg past
	# its start; the column is >= 22.5 deg further on and no other column comes
	# within reach there: negative), C behind a WORLD wall on column 3's sweep
	# (negative), D the same offset without a wall on column 4 (positive
	# control), E low-HP on column 5's mid-sweep (a NONE kill).
	var bearing := func(index: int, degrees: float) -> float:
		return float(outer[index].get("orbit_start_angle")) + direction * deg_to_rad(degrees)
	var a := spawn(arena, TANK, ring_point(orbit, float(bearing.call(1, 22.5)), 0.0, hero_y), 5.0)
	var b := spawn(arena, WALKER, center + Vector3(0.0, 0.0, -14.0), 5.0)
	var c := spawn(arena, WALKER, ring_point(orbit, float(bearing.call(3, 22.5)), 1.2, hero_y), 5.0)
	var d := spawn(arena, WALKER, ring_point(orbit, float(bearing.call(4, 22.5)), 1.2, hero_y), 5.0)
	var e := spawn(arena, WALKER, ring_point(orbit, float(bearing.call(5, 22.5)), 0.0, hero_y), 1.0)
	var wall_at := ring_point(orbit, float(bearing.call(3, 22.5)), 0.65, hero_y)
	var wall := _wall_facing(arena, wall_at, wall_at - frozen_center, 0.1, 2.4)
	await physics(2)
	var hp := {}
	for unit in [a, b, c, d]:
		hp[unit] = health(unit)
	e.set("health", 50.0)
	var kills := int(arena.kill_count)
	var unrewarded := int(arena.get("enemy_effect_kills_unrewarded"))
	var guard := 0
	while not bool(outer[0].call("is_active")) and guard < 240:
		await physics_frame
		guard += 1
	check(bool(outer[0].call("is_active")), "the real ACTIVE phase began")
	var previous: Vector3 = outer[0].global_position - frozen_center
	var signed_total := 0.0
	var radius_error := 0.0
	var steps := 0
	var largest_step := 0.0
	var planted := true
	var moved_b := false
	var reentered := false
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	while bool(outer[0].call("is_active")) and steps < 240:
		planted = planted and int(boss.get("state")) == B_ATTACK \
			and Vector2(boss.global_position.x - center.x, boss.global_position.z - center.z).length() < 0.02
		await physics_frame
		steps += 1
		var now: Vector3 = outer[0].global_position - frozen_center
		var turn := Vector3(previous.x, 0.0, previous.z).signed_angle_to(Vector3(now.x, 0.0, now.z), Vector3.UP)
		signed_total += turn
		largest_step = maxf(largest_step, absf(turn))
		previous = now
		for column in outer:
			var offset := column.global_position - frozen_center
			radius_error = maxf(radius_error, absf(Vector2(offset.x, offset.z).length() - 5.5))
		var elapsed := float(outer[0].get("orbit_active_elapsed"))
		if not moved_b and elapsed >= 1.0:
			moved_b = true
			b.global_position = ring_point(orbit, float(bearing.call(2, 7.5)), 0.0, hero_y)
		if not reentered and is_instance_valid(a) and health(a) < float(hp[a]):
			reentered = true
			a.global_position = ring_point(orbit, float(bearing.call(1, 40.0)), 0.0, hero_y)
	check(steps >= int(1.5 * float(Engine.physics_ticks_per_second)) - 2 and steps <= int(1.5 * float(Engine.physics_ticks_per_second)) + 2,
		"ACTIVE lasts 1.5 s (%d steps)" % steps)
	check(absf(rad_to_deg(absf(signed_total)) - 45.0) <= 1.0, "a column really orbited %.2f deg (45)" % rad_to_deg(absf(signed_total)))
	check(largest_step <= 2.0 * deg_to_rad(30.0) * dt + 0.0001, "never faster than 30 deg/s per step (%.3f deg)" % rad_to_deg(largest_step))
	check(radius_error < 0.02, "all six columns keep the fixed 5.5 m radius (error %.4f)" % radius_error)
	check(planted and int(boss.get("slam_orbit_hold_steps")) > 0, "the boss stayed planted in ATTACK for the whole active orbit (hold extended)")
	var fade_at := outer[0].global_position
	await physics(3)
	check(not is_instance_valid(outer[0]) or outer[0].global_position.distance_to(fade_at) < 0.0001,
		"FADING: the column does not sweep a new path")
	var view_after: Dictionary = (outer[0].call("get_orbit_view") as Node).call("state") if is_instance_valid(outer[0]) else {}
	check(not bool(view_after.get("shown", false)), "FADING: the footprint warning is gone")
	for index in range(30):
		if int(boss.get("state")) != B_ATTACK:
			break
		await physics_frame
	check(int(boss.get("state")) == B_RECOVERY, "RECOVERY follows the true end of the active orbit")
	check(absf(float(hp[a]) - health(a) - 100.0) < 0.001,
		"POSITIVE: the swept column hit A on its curved path: exactly 100 HP, reentry ahead refused (%s)" % str(reentered))
	check(health(b) == float(hp[b]) and moved_b,
		"NEGATIVE: B entering the column's already swept (old static) footprint after it moved on is not hit")
	check(health(c) == float(hp[c]), "NEGATIVE: C behind a real WORLD wall (within reach of the arc) is not hit")
	check(absf(float(hp[d]) - health(d) - 100.0) < 0.001, "POSITIVE control: D at the same offset without a wall loses 100 HP")
	check(not alive(e) and int(arena.kill_count) == kills and int(arena.get("enemy_effect_kills_unrewarded")) >= unrewarded + 1,
		"a column kill is enemy-owned bookkeeping only (no kill credit, NONE route)")
	wall.queue_free()
	# Only the Tank stays for the second slam (no Walker ranged throw can touch
	# the player assertion below).
	for unit in [b, c, d]:
		if is_instance_valid(unit):
			unit.queue_free()
	# The player: second slam, opposite direction, a genuinely new ledger.
	arena.hazards.clear_all()
	await physics(3)
	boss.set("state", B_APPROACH)
	boss.set("cooldown_remaining", 1.0e6)
	await physics(2)
	center = boss.global_position
	boss.call("_start_windup", slam, Vector3(0.0, 0.0, 1.0))
	await physics(3)
	pieces = slam_columns(arena)
	outer = pieces["outer"]
	if outer.size() != 6:
		check(false, "the second slam requested six columns")
		return
	var second: RefCounted = outer[0].get("orbit")
	check(second != orbit and float(second.get(&"direction")) == -1.0 and int(boss.get("orbit_slams_admitted")) == 2,
		"the second admitted slam orbits the OTHER way (CW / CCW alternate)")
	var second_direction := float(second.get(&"direction"))
	var player_spot := ring_point(second, float(outer[1].get("orbit_start_angle")) + second_direction * deg_to_rad(22.5), 0.0, hero_y)
	place_hero(arena, player_spot)
	a.global_position = ring_point(second, float(outer[3].get("orbit_start_angle")) + second_direction * deg_to_rad(22.5), 0.0, hero_y)
	var a_before := health(a)
	_hits.clear()
	arena.run_state.immunity_remaining = 0.0
	var hp_before: float = arena.run_state.hp
	guard = 0
	while not bool(outer[0].call("is_active")) and guard < 240:
		await physics_frame
		guard += 1
	# PAUSE inside the active orbit: nothing moves, nothing ages.
	await physics(12)
	var paused_at := outer[0].global_position
	var paused_elapsed := float(outer[0].get("orbit_active_elapsed"))
	paused = true
	await physics(20)
	var frozen_ok := outer[0].global_position.distance_to(paused_at) < 0.0001 \
		and float(outer[0].get("orbit_active_elapsed")) == paused_elapsed
	paused = false
	check(frozen_ok, "pause freezes the orbit and its active clock (no catch-up)")
	# The source is freed mid-orbit: the frozen centre keeps the columns' path.
	boss.queue_free()
	guard = 0
	var free_radius := 0.0
	while is_instance_valid(outer[0]) and bool(outer[0].call("is_active")) and guard < 240:
		await physics_frame
		guard += 1
		if is_instance_valid(outer[0]):
			var offset: Vector3 = outer[0].global_position - (second.get(&"center") as Vector3)
			free_radius = maxf(free_radius, absf(Vector2(offset.x, offset.z).length() - 5.5))
	await physics(4)
	arena.run_state.immunity_remaining = 1.0e6
	var column_hits := 0
	for entry: Array in _hits:
		if entry[1] == outer[1]:
			column_hits += 1
	check(not is_instance_valid(boss) and free_radius < 0.02, "the source freed mid-orbit: the columns kept the FROZEN centre")
	check(column_hits == 1 and absf(hp_before - float(arena.run_state.hp) - 30.0) < 0.001 and not arena.run_state.is_infected(),
		"POSITIVE player: the arriving column hit ONCE for 30 HP, no infection (hits %d)" % column_hits)
	check(absf(a_before - health(a) - 100.0) < 0.001, "a genuinely LATER slam is a new ledger: the Tank loses 100 HP once more")
	# Through-wall PLAYER contact: the orbiting column's own sight rule.
	var probe_column: Node3D = null
	for column in outer:
		if is_instance_valid(column):
			probe_column = column
	if probe_column != null:
		var arc_point: Vector3 = probe_column.call("orbit_closest_point", probe_column.global_position + Vector3(0.0, 0.0, 0.01))
		var blocked_spot := arc_point + (arc_point - (second.get(&"center") as Vector3)).normalized() * 1.2
		var player_wall := _wall_facing(arena, arc_point + (blocked_spot - arc_point) * 0.5, blocked_spot - arc_point, 0.1, 2.0)
		await physics(2)
		var clear_spot := arc_point - (blocked_spot - arc_point)
		check(not bool(probe_column.call("contact_sight_clear", blocked_spot)) and bool(probe_column.call("contact_sight_clear", clear_spot)),
			"an orbiting column never reaches the player through a WORLD wall (clear on the open side)")
		player_wall.queue_free()
	arena.combat.hit_accepted.disconnect(_on_hit)
	# The non-escalated CONTROL, then an eviction mid-orbit (one slam at a time:
	# the boss_pulse kind cap is 8 and the field holds at most 12 nodes).
	var evict_arena: Node = await new_arena()
	var plain_boss: Node3D = await spawn_configured_boss(evict_arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, 14.0), 1, true)
	if plain_boss == null:
		check(false, "the control boss spawns")
		return
	place_hero(evict_arena, Vector3(18.0, 0.0, 4.0))
	plain_boss.call("_start_windup", slam_pattern(plain_boss), Vector3(0.0, 0.0, -1.0))
	await physics(3)
	var plain_outer: Array[Node3D] = slam_columns(evict_arena)["outer"]
	var plain_orbitless := plain_outer.size() == 6
	for column in plain_outer:
		if column.get("orbit") != null:
			plain_orbitless = false
	check(plain_orbitless and plain_boss.get("current_slam_orbit") == null,
		"CONTROL: the stage-1 slam requests six STATIC columns (no orbit)")
	var plain_at: Array[Vector3] = []
	for column in plain_outer:
		plain_at.append(column.global_position)
	guard = 0
	while plain_outer.size() > 0 and not bool(plain_outer[0].call("is_active")) and guard < 240:
		await physics_frame
		guard += 1
	await physics(10)
	var plain_static := plain_outer.size() == 6
	for index in range(plain_outer.size()):
		if is_instance_valid(plain_outer[index]) and plain_outer[index].global_position.distance_to(plain_at[index]) > 0.0001:
			plain_static = false
	check(plain_static and near_value((plain_outer[0].get("definition") as HazardDefinition).active_seconds, 0.5),
		"CONTROL: the stage-1 columns stay where they were warned (0.5 s active)")
	evict_arena.hazards.clear_all()
	plain_boss.queue_free()
	await physics(3)
	var evict_boss: Node3D = await spawn_configured_boss(evict_arena, ABOMINATION_BOSS, Vector3(0.0, 0.0, -6.0), 2, true)
	if evict_boss == null:
		check(false, "the eviction boss spawns")
		return
	evict_boss.call("_start_windup", slam_pattern(evict_boss), Vector3(0.0, 0.0, 1.0))
	await physics(3)
	var evict_outer: Array[Node3D] = slam_columns(evict_arena)["outer"]
	if evict_outer.size() != 6:
		check(false, "the eviction slam requested six columns")
		return
	guard = 0
	while not bool(evict_outer[0].call("is_active")) and guard < 240:
		await physics_frame
		guard += 1
	await physics(10)
	evict_arena.hazards.evict_kind(&"boss_pulse", evict_boss.get_instance_id())
	var evicted_at := evict_outer[0].global_position
	await physics(3)
	check(not is_instance_valid(evict_outer[0]) or evict_outer[0].global_position.distance_to(evicted_at) < 0.0001,
		"eviction freezes an orbiting column where it stands (no stale motion)")
	guard = 0
	while int(evict_boss.get("state")) == B_ATTACK and guard < 240:
		await physics_frame
		guard += 1
	check(int(evict_boss.get("state")) == B_RECOVERY and float(evict_boss.get("slam_orbit_hold_limit")) > 0.0
		and not bool(evict_boss.call("slam_orbit_unresolved")),
		"an evicted orbit releases the planted boss (bounded, never a lock)")
	check(int(evict_boss.get("slam_orbit_grace_expiries")) == 0, "the release came from the real resolution, not the grace bound")


# -------------------------------------------------------------- cistern --

func bound_scarab(arena: Node, trial: Node, at: Vector3) -> Node3D:
	# A Scarab through the REAL director with the trial's OWN production
	# binding (CisternChallenge._bind_spawn_role as the setup hook).
	return arena.director.spawn_definition(load(SCARAB), {"setup": Callable(trial, "_bind_spawn_role"), "xp_reward": 0}, at)


func flank_bearing(trial: Node, hero: Vector3, body: Node3D) -> float:
	var heading: Vector3 = (trial.get("flank_heading") as RefCounted).get(&"heading")
	# bearing_of is STATIC: called directly on the preloaded script class.
	return FlankHeadingScript.bearing_of(hero, body.global_position, heading)


func _test_cistern() -> void:
	var arena: Node = await new_arena()
	var bare: Node3D = arena.director.spawn_definition(load(SCARAB), {"xp_reward": 0}, Vector3(10.0, 0.0, 0.0))
	check(bare != null and near_value(float(bare.call("pursuit_speed")), 6.5) and not bool(bare.call("is_cistern_flanker")),
		"the generic / surface Scarab keeps 6.5 m/s and its weave (no role)")
	var trial: Node = null
	for encounter in arena.encounters:
		if encounter.has_method(&"_bind_spawn_role"):
			trial = encounter
	check(trial != null and trial.get("flank_heading") != null, "the run's real Cistern trial owns ONE shared heading context")
	if trial == null:
		return
	var sides := {1.0: 0, -1.0: 0}
	var bound_ok := true
	for index in range(6):
		var scarab := bound_scarab(arena, trial, Vector3(-10.0 + float(index), 0.0, 12.0))
		if scarab == null or not bool(scarab.call("is_cistern_flanker")) or not near_value(float(scarab.call("pursuit_speed")), 7.2):
			bound_ok = false
			continue
		sides[float(scarab.get("flank_side"))] = int(sides[float(scarab.get("flank_side"))]) + 1
	check(bound_ok and int(sides[1.0]) == 3 and int(sides[-1.0]) == 3,
		"the production Cistern binding: 7.2 m/s, alternating sides (3 left, 3 right)")
	var runner: Node3D = arena.director.spawn_definition(load(RUNNER), {"setup": Callable(trial, "_bind_spawn_role"), "xp_reward": 0},
		Vector3(0.0, 0.0, 16.0))
	check(runner != null and not runner.has_method(&"is_cistern_flanker")
		and near_value(float(runner.call("pursuit_speed")), (load(RUNNER) as EnemyDefinition).movement_speed),
		"a Runner through the same hook is untouched (no role, its own speed)")
	check(int(trial.get("flank_roles_bound")) == 6, "only the six Scarabs were bound")
	# Both-side flanking at 30 / 60 / 120 Hz (the player MOVES east by intent;
	# its body stays put so the geometry is exact), with a straight Runner control.
	for hz: int in [30, 60, 120]:
		var flank_arena: Node = await new_arena()
		await set_rate(hz)
		var flank_trial: Node = null
		for encounter in flank_arena.encounters:
			if encounter.has_method(&"_bind_spawn_role"):
				flank_trial = encounter
		var hero_node: Node3D = flank_arena.player
		hero_node.set_physics_process(false)
		var hero := hero_node.global_position
		hero_node.set("_step_move_direction", Vector3(1.0, 0.0, 0.0))
		var dt := 1.0 / float(hz)
		for index in range(hz):
			flank_trial.call("_update_flank_heading", dt)
		var left_scarab := bound_scarab(flank_arena, flank_trial, hero + Vector3(9.0, 0.0, -0.6))
		var right_scarab := bound_scarab(flank_arena, flank_trial, hero + Vector3(9.0, 0.0, 0.6))
		var control_runner: Node3D = flank_arena.director.spawn_definition(load(RUNNER), {"xp_reward": 0}, hero + Vector3(9.0, 0.0, 2.0))
		if left_scarab == null or right_scarab == null or control_runner == null:
			check(false, "%d Hz: the flank staging spawns" % hz)
			continue
		var bodies: Array[Node3D] = [left_scarab, right_scarab]
		var reached := [false, false]
		var wrong_side := [false, false]
		var front_bite := [false, false]
		var rear_bite := [false, false]
		var runner_max := 0.0
		for step in range(hz * 5):
			flank_trial.call("_update_flank_heading", dt)
			await physics_frame
			for index in range(2):
				var body := bodies[index]
				if not is_instance_valid(body):
					continue
				var b := flank_bearing(flank_trial, hero, body)
				var side := float(body.get("flank_side"))
				if absf(b) > deg_to_rad(30.0) and absf(b) < deg_to_rad(150.0) and signf(b) != side and not bool(reached[index]):
					wrong_side[index] = true
				if absf(b) >= PI * 0.5:
					reached[index] = true
				var snap: Dictionary = body.call("melee_snapshot")
				if int(snap.get("phase", 0)) == P_WINDUP:
					if absf(b) >= PI * 0.5:
						rear_bite[index] = true
					else:
						front_bite[index] = true
			if is_instance_valid(control_runner) and flat(control_runner.global_position, hero) > 2.0:
				runner_max = maxf(runner_max, absf(flank_bearing(flank_trial, hero, control_runner)))
		var label := "%d Hz" % hz
		check(float(left_scarab.get("flank_side")) != float(right_scarab.get("flank_side")),
			"%s: the two Scarabs flank on OPPOSITE sides" % label)
		check(bool(reached[0]) and bool(reached[1]) and not bool(wrong_side[0]) and not bool(wrong_side[1]),
			"%s: both went round their OWN side to behind the moving player" % label)
		check(bool(rear_bite[0]) and bool(rear_bite[1]) and not bool(front_bite[0]) and not bool(front_bite[1]),
			"%s: both real bites started from the REAR half (none from the front)" % label)
		check(runner_max < deg_to_rad(25.0), "%s CONTROL: the Runner pursues straight (max bearing %.1f deg)" % [label, rad_to_deg(runner_max)])
		check(int(left_scarab.get("flank_frozen_steps")) > 0, "%s: the route froze during the committed bite" % label)
	# 60 Hz: abrupt 180 deg turn, pause, knockback, wall fallback, committed freeze.
	var turn_arena: Node = await new_arena()
	var turn_trial: Node = null
	for encounter in turn_arena.encounters:
		if encounter.has_method(&"_bind_spawn_role"):
			turn_trial = encounter
	var turn_hero: Node3D = turn_arena.player
	turn_hero.set_physics_process(false)
	var origin := turn_hero.global_position
	turn_hero.set("_step_move_direction", Vector3(1.0, 0.0, 0.0))
	for index in range(60):
		turn_trial.call("_update_flank_heading", 1.0 / 60.0)
	var turner := bound_scarab(turn_arena, turn_trial, origin + Vector3(-8.0, 0.0, -1.0))
	if turner == null:
		check(false, "the turn staging spawns")
		return
	for index in range(60):
		turn_trial.call("_update_flank_heading", 1.0 / 60.0)
		await physics_frame
	turn_hero.set("_step_move_direction", Vector3(-1.0, 0.0, 0.0))
	var largest_move := 0.0
	var last_at := turner.global_position
	var flips_before := int(turner.get("flank_side_flips"))
	for index in range(120):
		turn_trial.call("_update_flank_heading", 1.0 / 60.0)
		await physics_frame
		if int((turner.call("melee_snapshot") as Dictionary).get("phase", 0)) == P_ACTIVE:
			last_at = turner.global_position
			continue
		largest_move = maxf(largest_move, flat(turner.global_position, last_at))
		last_at = turner.global_position
	# The fastest legal walking step is a FLANK BURST: 7.2 m/s x 1.15.
	check(largest_move <= 7.2 * 1.15 / 60.0 * 1.6 + 0.02, "abrupt 180 deg player turn: no teleport (largest walking step %.3f m)" % largest_move)
	check(int(turner.get("flank_side_flips")) - flips_before <= 1, "abrupt 180 deg player turn: at most ONE deliberate side change (no thrash)")
	var paused_at := turner.global_position
	var blocked_before := float(turner.get("flank_blocked_time"))
	paused = true
	await physics(20)
	var pause_ok := turner.global_position == paused_at and float(turner.get("flank_blocked_time")) == blocked_before
	paused = false
	check(pause_ok, "pause: no motion and no blockage time accrues")
	turner.call("apply_knockback", Vector3(0.0, 0.0, 1.0), 9.0)
	var knocked_before := float(turner.get("flank_blocked_time"))
	turn_trial.call("_update_flank_heading", 1.0 / 60.0)
	await physics_frame
	check(float(turner.get("flank_blocked_time")) <= knocked_before, "a knockback step is never counted as blocked progress")
	# A real wall across the flank route: the direct fallback, not an endless stall.
	var block_arena: Node = await new_arena()
	var block_trial: Node = null
	for encounter in block_arena.encounters:
		if encounter.has_method(&"_bind_spawn_role"):
			block_trial = encounter
	var block_hero: Node3D = block_arena.player
	block_hero.set_physics_process(false)
	var block_origin := block_hero.global_position
	block_hero.set("_step_move_direction", Vector3(1.0, 0.0, 0.0))
	for index in range(60):
		block_trial.call("_update_flank_heading", 1.0 / 60.0)
	var stuck := bound_scarab(block_arena, block_trial, block_origin + Vector3(8.0, 0.0, 0.0))
	if stuck == null:
		check(false, "the fallback staging spawns")
		return
	# route_target is STATIC: called directly on the preloaded script class.
	var block_heading: Vector3 = (block_trial.get("flank_heading") as RefCounted).get(&"heading")
	var route := FlankHeadingScript.route_target(block_origin, stuck.global_position, block_heading,
		float(stuck.get("flank_side")), stuck.get("flank_role") as Resource)
	var route_target: Vector3 = route["target"]
	var toward := Vector3(route_target.x - stuck.global_position.x, 0.0, route_target.z - stuck.global_position.z).normalized()
	var block := _wall_facing(block_arena, stuck.global_position + toward * 0.9, toward, 0.3, 8.0)
	await physics(2)
	var start_gap := flat(stuck.global_position, block_origin)
	var fell_back := false
	var closed := false
	for index in range(240):
		block_trial.call("_update_flank_heading", 1.0 / 60.0)
		await physics_frame
		if int(stuck.get("flank_fallbacks")) > 0:
			fell_back = true
		if flat(stuck.global_position, block_origin) < start_gap - 2.0 or int(stuck.get("melee_starts")) > 0:
			closed = true
		if fell_back and closed:
			break
	check(fell_back, "a real wall blocking the flank route triggers the direct fallback (after genuine failed progress)")
	check(closed, "the fallback really closes on the player (frontline attack instead of an endless orbit)")
	block.queue_free()
	# 200 bound Scarabs: ONE shared heading update per frame, cheap per-actor steering.
	var crowd_arena: Node = await new_arena()
	var crowd_trial: Node = null
	for encounter in crowd_arena.encounters:
		if encounter.has_method(&"_bind_spawn_role"):
			crowd_trial = encounter
	var crowd_hero: Node3D = crowd_arena.player
	crowd_hero.set_physics_process(false)
	var crowd_origin := crowd_hero.global_position
	var crowd: Array[Node3D] = []
	for index in range(200):
		var angle := TAU * float(index) / 200.0
		var ring := 14.0 + float(index % 5) * 1.2
		var body := bound_scarab(crowd_arena, crowd_trial, crowd_origin + Vector3(cos(angle), 0.0, sin(angle)) * ring)
		if body != null:
			crowd.append(body)
	var heading_model: RefCounted = crowd_trial.get("flank_heading")
	var updates_before := int(heading_model.get(&"updates"))
	var began := Time.get_ticks_usec()
	for index in range(30):
		crowd_trial.call("_update_flank_heading", 1.0 / 60.0)
		await physics_frame
	var per_step_ms := float(Time.get_ticks_usec() - began) / 1000.0 / 30.0
	var acted := 0
	for body in crowd:
		if is_instance_valid(body) and int(body.get("flank_steps")) > 0:
			acted += 1
	print("info: cistern crowd %d bound Scarabs, %.2f ms wall time per physics frame (no FPS claim)" % [crowd.size(), per_step_ms])
	check(crowd.size() == 200 and acted == 200, "200 bound Scarabs all steer (%d acted)" % acted)
	check(int(heading_model.get(&"updates")) - updates_before == 30,
		"the shared heading is computed ONCE per frame (30 updates for 200 actors, never per actor)")


# --------------------------------------------------------- coordination --

func cistern_trial_arena() -> Array:
	# [arena, trial] in the REAL Cistern after real travel. The run's trial is
	# isolated BEFORE arrival through its documented per-run fixture control (an
	# empty wave_plan: the quiet ABORTED exit, no wave, no pressure) while
	# advance() keeps running the shared heading AND the coordination pass.
	# trial is null when the staging was not reached (the caller FAILS).
	var arena: Node = await new_arena()
	var trial: Node = null
	for encounter in arena.encounters:
		if encounter.has_method(&"_bind_spawn_role"):
			trial = encounter
	if trial == null:
		return [arena, null]
	var empty_plan: Array = []
	trial.set("wave_plan", empty_plan)
	arena.travel.debug_enabled = true
	if not bool(arena.travel.debug_travel_now(true)):
		return [arena, null]
	for index in range(180):
		if StringName(arena.call("get_area_id")) == &"cistern" and int(trial.get("phase")) == CISTERN_PHASE_ABORTED:
			break
		await physics_frame
	await frames(4)
	arena.run_state.immunity_remaining = 1.0e6
	arena.director.spawning_enabled = false
	# Disarmed (as in enemy_melee_gameplay): the player's own attacks must not
	# kill a staged Scarab and change the measured occupancy.
	arena.player.set("combat_enabled", false)
	if StringName(arena.call("get_area_id")) != &"cistern" or int(trial.get("phase")) != CISTERN_PHASE_ABORTED:
		return [arena, null]
	return [arena, trial]


func freeze_hero_forward(arena: Node, trial: Node) -> Vector3:
	# The frozen independent side-coordination frame: the player body still (physics off,
	# no move intent), looking and heading along -Z, so for a body behind it +X
	# is the -1 side and -X the +1 side. Returns the player's position.
	var hero: Node3D = arena.player
	hero.set_physics_process(false)
	hero.set("_step_move_direction", Vector3.ZERO)
	hero.set("current_aim_direction", Vector3.FORWARD)
	(trial.get("flank_heading") as RefCounted).set(&"heading", Vector3.FORWARD)
	return hero.global_position


func coord(model: RefCounted, key: String) -> int:
	return int((model.call(&"coordination_snapshot") as Dictionary).get(key, -1))


func coordination_side_point(center: Vector3, side_value: float, index: int) -> Vector3:
	# Beside / behind the player within 8 m on `side_value` (the frozen
	# independent layout: 2.5 .. 3.5 m across, 3.0 .. 5.4 m behind).
	return center + Vector3(-side_value * (2.5 + float(index % 2)), 0.0, 3.0 + float(index % 4) * 0.8)


func stationary_scarab(arena: Node, trial: Node, at: Vector3) -> Node3D:
	# A REAL role-bound Scarab whose physics step is off: a grounded body that
	# stays where the director placed it (occupancy must not need motion).
	var body := bound_scarab(arena, trial, at)
	if body != null:
		body.set_physics_process(false)
	return body


func free_all(bodies: Array) -> void:
	for body in bodies:
		if is_instance_valid(body):
			(body as Node).queue_free()


func _test_coordination() -> void:
	var staged: Array = await cistern_trial_arena()
	var arena: Node = staged[0]
	var trial: Node = staged[1]
	check(trial != null, "real travel into the Cistern: the run's trial is isolated (quiet ABORTED exit) and keeps advancing")
	if trial == null:
		return
	var model: RefCounted = trial.get("flank_heading")
	var center := freeze_hero_forward(arena, trial)
	var passes_before := coord(model, "passes")
	var updates_before := int(model.get(&"updates"))
	await frames(30)
	var pass_delta := coord(model, "passes") - passes_before
	var update_delta := int(model.get(&"updates")) - updates_before
	check(pass_delta >= 25 and pass_delta == update_delta,
		"ONE population pass per active Cistern frame, on the heading's frames (%d passes, %d heading updates in 30 frames)"
		% [pass_delta, update_delta])
	# Real stationary occupants: 8 on the +1 side, 2 on the -1 side.
	var blockers: Array[Node3D] = []
	for index in range(10):
		var body := stationary_scarab(arena, trial, coordination_side_point(center, 1.0 if index < 8 else -1.0, index))
		if body != null:
			blockers.append(body)
	await physics(5)
	var own_sides := blockers.size() == 10
	for index in range(blockers.size()):
		own_sides = own_sides and float(blockers[index].get("flank_side")) == (1.0 if index < 8 else -1.0)
	check(own_sides and int(model.call(&"occupants_of", 1.0)) == 8 and int(model.call(&"occupants_of", -1.0)) == 2,
		"10 real Scarabs standing still (physics off) beside / behind keep the side they stand on; the pass counts 8 / 2 occupants")
	var incoming: Array[Node3D] = []
	for index in range(4):
		var body := bound_scarab(arena, trial, center + Vector3(float(index) * 0.8 - 1.2, 0.0, -11.0))
		if body != null:
			incoming.append(body)
	await physics(35)
	var chosen: Array = []
	var opposite := 0
	for body in incoming:
		chosen.append(float(body.get("flank_side")))
		if float(body.get("flank_side")) < 0.0:
			opposite += 1
	check(incoming.size() == 4 and opposite == 4 and int(model.call(&"load_of", -1.0)) == 6
		and int(model.call(&"load_of", 1.0)) == 8,
		"newcomers 11 m ahead take the LESS occupied -1 side (%d / 4, %s); loads 8 / 6 with their reservations" % [opposite,
		str(chosen)])
	await physics(25)
	var stable := true
	var on_route := 0
	for index in range(incoming.size()):
		var body := incoming[index]
		stable = stable and float(body.get("flank_side")) == float(chosen[index]) \
			and int(body.get("flank_coordinated_switches")) == 0 and int(body.get("flank_side_flips")) == 0
		if flank_bearing(trial, center, body) < 0.0:
			on_route += 1
	check(stable, "no oscillation: one active second later every newcomer still has its first side (no switch, no flip)")
	check(on_route >= 3, "the newcomers really walk round the chosen -1 flank (%d of 4 already on that side)" % on_route)
	# A real death releases at once; freed bodies leave on tree exit.
	var victim := blockers[0]
	var victim_serial := int(victim.get("flank_serial"))
	var releases_before := coord(model, "releases")
	victim.call("take_hit", float(victim.get("health")) + 1.0)
	check(victim_serial > 0 and bool(victim.get("is_dead")) and coord(model, "releases") == releases_before + 1
		and not bool(model.call(&"is_registered", victim_serial)) and int(model.call(&"occupants_of", 1.0)) == 7,
		"a real death releases its registration AT ONCE (no pass needed): occupants 8 -> 7")
	free_all(blockers)
	free_all(incoming)
	await physics(5)
	check(int(model.call(&"registered_count")) == 0 and int(model.call(&"load_of", 1.0)) == 0
		and int(model.call(&"load_of", -1.0)) == 0 and arena.director.live_enemy_count() <= 240,
		"freed bodies leave the shared registry (tree-exit release): nothing registered, empty loads, the 240 cap kept")
	# The SAME context after the frees: the reversed real occupancy.
	var mirrored: Array[Node3D] = []
	for index in range(10):
		var body := stationary_scarab(arena, trial, coordination_side_point(center, -1.0 if index < 8 else 1.0, index))
		if body != null:
			mirrored.append(body)
	await physics(5)
	var reversed: Array[Node3D] = []
	for index in range(4):
		var body := bound_scarab(arena, trial, center + Vector3(float(index) * 0.8 - 1.2, 0.0, -11.0))
		if body != null:
			reversed.append(body)
	await physics(35)
	var to_plus := 0
	for body in reversed:
		if float(body.get("flank_side")) > 0.0:
			to_plus += 1
	check(mirrored.size() == 10 and reversed.size() == 4 and to_plus == 4,
		"after the frees the REVERSED real occupancy (8 on -1) sends every newcomer to +1 (%d / 4)" % to_plus)
	# Pause: no pass, no clock, no motion.
	var paused_passes := coord(model, "passes")
	var paused_at: Array = []
	for body in reversed:
		paused_at.append(body.global_position)
	paused = true
	await physics(30)
	var frozen := coord(model, "passes") == paused_passes
	for index in range(reversed.size()):
		frozen = frozen and reversed[index].global_position == paused_at[index] and float(reversed[index].get("flank_side")) == 1.0
	var paused_count := coord(model, "passes") - paused_passes
	paused = false
	check(frozen, "pause: no population pass, no side change, no motion (%d passes while paused)" % paused_count)
	# A COMMITTED bite keeps its side under a fresh imbalance (then a positive
	# control: the same body switches once it is free again).
	free_all(mirrored)
	free_all(reversed)
	await physics(5)
	var biter := bound_scarab(arena, trial, center + Vector3(0.0, 0.0, -1.1))
	if biter == null:
		check(false, "the committed-bite staging spawns")
		return
	# Walking speed 0 (the suite's spawn() fixture control): it stays a FRONT
	# body 1.1 m ahead, inside its own authored melee start range (reach 0.95 +
	# player radius - start margin 0.20, about 1.20 m), and bites from there
	# instead of walking its lateral route out of range; its real lunge is
	# independent of the walking speed. Held
	# still past its 1 s side hold (the pass keeps ageing it: no motion is
	# needed for occupancy or clocks), then released into its real bite.
	biter.set("movement_speed", 0.0)
	biter.set_physics_process(false)
	await physics(70)
	var bite_side := float(biter.get("flank_side"))
	var bite_serial := int(biter.get("flank_serial"))
	biter.set_physics_process(true)
	var started := false
	for index in range(90):
		await physics_frame
		if int((biter.call("melee_snapshot") as Dictionary)["phase"]) == P_WINDUP:
			started = true
			break
	var crowd: Array[Node3D] = []
	for index in range(6):
		var body := stationary_scarab(arena, trial, coordination_side_point(center, bite_side, index))
		if body != null:
			crowd.append(body)
	var committed_frames := 0
	var kept := true
	for index in range(120):
		await physics_frame
		var phase := int((biter.call("melee_snapshot") as Dictionary)["phase"])
		if phase != P_WINDUP and phase != P_ACTIVE and phase != P_RECOVERY:
			break
		committed_frames += 1
		kept = kept and float(biter.get("flank_side")) == bite_side and float(model.call(&"side_of", bite_serial, 0.0)) == bite_side
	check(started and crowd.size() == 6 and committed_frames >= 45 and kept and int(biter.get("melee_strikes")) == 1,
		"a COMMITTED bite keeps its side through windup / strike / recovery (%d frames) under a fresh 7 vs 0 imbalance"
		% committed_frames)
	var switched := false
	for index in range(20):
		await physics_frame
		if float(biter.get("flank_side")) == -bite_side and float(model.call(&"side_of", bite_serial, 0.0)) == -bite_side:
			switched = true
			break
	check(switched and int(biter.get("flank_coordinated_switches")) == 1,
		"positive control: right after the bite the same front body moves to the less loaded side (exactly once)")
	# Travelling out clears the Cistern actors and resets the registry.
	var registered_before := int(model.call(&"registered_count"))
	var resets_before := coord(model, "resets")
	var left := bool(arena.travel.debug_travel_now(true))
	for index in range(180):
		if StringName(arena.call("get_area_id")) != &"cistern":
			break
		await physics_frame
	await frames(4)
	check(left and registered_before >= 7 and StringName(arena.call("get_area_id")) != &"cistern"
		and int(model.call(&"registered_count")) == 0 and coord(model, "resets") > resets_before,
		"travelling out of the Cistern resets the shared registry (%d -> %d registered)" % [registered_before,
		int(model.call(&"registered_count"))])


# --------------------------------------------------------------- accent --

func observe_strike(service: Node, enemy: Node3D) -> Dictionary:
	# Steps ONE real melee attack of `enemy` until its recovery and samples its
	# pooled warning parts at every step start (the slot is held from the
	# windup start to the end of the strike).
	var seen := {"windup_zone": false, "slot": -1, "active": 0, "zone": 0, "accent": false, "texture": null,
		"recovered": false}
	for index in range(400):
		await physics_frame
		if not is_instance_valid(enemy):
			break
		var phase := int((enemy.call("melee_snapshot") as Dictionary)["phase"])
		var slot := int(service.call("slot_of", enemy))
		var parts: Array = service.call("slot_parts_visible", slot) if slot >= 0 else [false, false]
		if phase == P_WINDUP and bool(parts[0]):
			seen["windup_zone"] = true
		if phase == P_ACTIVE:
			seen["active"] = int(seen["active"]) + 1
			seen["slot"] = slot
			if bool(parts[0]):
				seen["zone"] = int(seen["zone"]) + 1
			if bool(parts[1]):
				seen["accent"] = true
				seen["texture"] = (service.call("accent_sprite", slot) as Sprite3D).texture
		if phase == P_RECOVERY and int(seen["active"]) > 0:
			seen["recovered"] = true
			break
	return seen


func open_window(enemy: Node3D) -> bool:
	# Steps until the real Scarab strike's hit window (0.06 .. 0.16 s of its
	# ACTIVE phase) is open with more striking steps still to come.
	for index in range(400):
		await physics_frame
		if not is_instance_valid(enemy):
			return false
		var clock: RefCounted = enemy.get("melee_phase")
		var elapsed := float(clock.get(&"active_elapsed"))
		if int(clock.get(&"phase")) == P_ACTIVE and elapsed >= 0.07 and elapsed <= 0.12:
			return true
	return false


func _test_accent() -> void:
	var arena: Node = await new_arena()
	# Disarmed: the player's own attacks never end a staged strike early.
	arena.player.set("combat_enabled", false)
	var service: Node = arena.combat.enemy_melee
	check(not bool(service.call("profile_shows_accent", &"scarab")) and not bool(service.call("profile_shows_accent", &"walker"))
		and not bool(service.call("profile_shows_accent", &"runner")) and bool(service.call("profile_shows_accent", &"tank")),
		"only the Tank retains a billboard strike accent among these four profiles")
	var hero_at: Vector3 = arena.player.global_position
	var scarab := spawn(arena, SCARAB, hero_at + Vector3(0.0, 0.0, -1.1))
	if scarab == null:
		check(false, "the accent staging Scarab spawns")
		return
	var before: Dictionary = service.call("snapshot")
	var judged_before := int(arena.combat.get("enemy_melee_judged"))
	var seen: Dictionary = await observe_strike(service, scarab)
	var after: Dictionary = service.call("snapshot")
	check(bool(seen["recovered"]) and bool(seen["windup_zone"]) and int(seen["active"]) > 0
		and int(seen["zone"]) == int(seen["active"]) and not bool(seen["accent"]),
		"the real Scarab bite: ground sector in the windup and on EVERY active sample (%d / %d), the pincer accent never"
		% [int(seen["zone"]), int(seen["active"])])
	check(int(scarab.get("melee_strikes")) == 1 and int(scarab.get("melee_cancels")) == 0
		and int(scarab.get("melee_strike_cues")) == 1 and int(arena.combat.get("enemy_melee_judged")) > judged_before,
		"without its accent the bite is still a valid strike: no cancel, its strike cue, judged by the ONE judge")
	check(int(after["accents_suppressed"]) > int(before["accents_suppressed"])
		and int(after["warnings_failed"]) == int(before["warnings_failed"]) and int(after["held"]) == 0
		and int(after["visible_parts"]) == 0,
		"the absent accent is a counted presentation choice, never a failed show; slot and sector released after the strike")
	var scarab_slot := int(seen["slot"])
	# A stale pooled accent on the Scarab's slot is hidden by its striking show.
	await clear_area(arena)
	hero_at = arena.player.global_position
	var stale_scarab := spawn(arena, SCARAB, hero_at + Vector3(0.0, 0.0, -1.1))
	if stale_scarab == null:
		check(false, "the stale-accent Scarab spawns")
		return
	var stale_open: bool = await open_window(stale_scarab)
	var stale_slot := int(service.call("slot_of", stale_scarab))
	var stale_accent: Sprite3D = service.call("accent_sprite", stale_slot) if stale_slot >= 0 else null
	var stale_before := int((service.call("snapshot") as Dictionary)["stale_accents_hidden"])
	var stale_cancels := int(stale_scarab.get("melee_cancels"))
	if stale_accent != null:
		# Simulates an accent some earlier holder / callback left visible.
		stale_accent.visible = true
	await physics_frame
	var stale_phase := int((stale_scarab.call("melee_snapshot") as Dictionary)["phase"])
	var zone_now := stale_slot >= 0 and bool((service.call("slot_parts_visible", stale_slot) as Array)[0])
	check(stale_open and stale_accent != null and not stale_accent.visible and zone_now and stale_phase == P_ACTIVE
		and int((service.call("snapshot") as Dictionary)["stale_accents_hidden"]) == stale_before + 1
		and int(stale_scarab.get("melee_cancels")) == stale_cancels,
		"a stale pooled accent left visible on the Scarab's slot is hidden by its next striking show; the sector stays")
	var stale_finished := false
	for index in range(60):
		await physics_frame
		if int((stale_scarab.call("melee_snapshot") as Dictionary)["phase"]) == P_RECOVERY:
			stale_finished = true
			break
	check(stale_finished and int(stale_scarab.get("melee_strikes")) == 1 and int(stale_scarab.get("melee_cancels")) == stale_cancels,
		"after hiding the stale accent the strike ends normally (one strike, no cancel)")
	# REENTRY: a callback that ends the attack while that stale accent is hidden.
	await clear_area(arena)
	hero_at = arena.player.global_position
	var guarded := spawn(arena, SCARAB, hero_at + Vector3(0.0, 0.0, -1.1))
	if guarded == null:
		check(false, "the callback-guard Scarab spawns")
		return
	var guarded_open: bool = await open_window(guarded)
	var guarded_slot := int(service.call("slot_of", guarded))
	var guarded_accent: Sprite3D = service.call("accent_sprite", guarded_slot) if guarded_slot >= 0 else null
	var failed_before := int((service.call("snapshot") as Dictionary)["warnings_failed"])
	var calls := [0]
	if guarded_accent != null:
		guarded_accent.visible = true
		var listener := func() -> void:
			if not guarded_accent.visible and is_instance_valid(guarded):
				calls[0] = int(calls[0]) + 1
				guarded.call("cancel_melee_attack")
		guarded_accent.visibility_changed.connect(listener, CONNECT_ONE_SHOT)
	await physics_frame
	var guarded_state: Dictionary = service.call("snapshot")
	check(guarded_open and int(calls[0]) == 1 and int((guarded.call("melee_snapshot") as Dictionary)["phase"]) == P_COOLDOWN
		and int(guarded_state["held"]) == 0 and int(guarded_state["visible_parts"]) == 0
		and int(guarded_state["warnings_failed"]) > failed_before and int(guarded.get("melee_hits_accepted")) == 0,
		"a visibility callback that ends the Scarab's attack during that hide leaves no slot and no visible part (guards intact)")
	# SLOT REPLACEMENT: the stale-accent hide's callback cancels the Scarab
	# AND, through the parked Walker's own real start path, re-grants the SAME
	# slot to that Walker's genuine windup (its own sector shown). The outer,
	# now stale Scarab show must refuse and leave the new owner's sector exactly
	# as recorded at callback exit: position, texture and tone.
	await clear_area(arena)
	hero_at = arena.player.global_position
	var swap_scarab := spawn(arena, SCARAB, hero_at + Vector3(0.0, 0.0, -1.1))
	var swap_walker := spawn(arena, WALKER, hero_at + Vector3(0.0, 0.0, 1.4))
	if swap_scarab == null or swap_walker == null:
		check(false, "the replacement-callback Scarab and Walker spawn")
		return
	# Only this Walker's physics step is parked (same frame as its spawn), so it
	# takes no slot before the callback starts its windup.
	swap_walker.set_physics_process(false)
	var swap_open: bool = await open_window(swap_scarab)
	# The Scarab's own step is parked too: its striking show is called exactly
	# once below, so the return value is the one under test.
	swap_scarab.set_physics_process(false)
	var swap_slot := int(service.call("slot_of", swap_scarab))
	var swap_zone: Sprite3D = service.call("zone_sprite", swap_slot) if swap_slot >= 0 else null
	var swap_accent: Sprite3D = service.call("accent_sprite", swap_slot) if swap_slot >= 0 else null
	check(swap_open and swap_slot >= 0 and swap_zone != null and swap_accent != null and swap_zone.visible
		and int(service.call("slot_of", swap_walker)) < 0 and int(service.call("held_count")) == 1,
		"replacement staging: the real Scarab strikes in its own slot, the parked Walker holds none")
	if swap_zone == null or swap_accent == null:
		return
	var swap_texture_before: Texture2D = swap_zone.texture
	var swap_before: Dictionary = service.call("snapshot")
	var swap_cancels := int(swap_scarab.get("melee_cancels"))
	var swap_facts := {"calls": 0, "slot": -1, "phase": -1, "visible": false}
	var swap_listener := func() -> void:
		if swap_accent.visible or int(swap_facts["calls"]) > 0:
			return
		swap_facts["calls"] = int(swap_facts["calls"]) + 1
		swap_scarab.call("cancel_melee_attack")
		# The Walker's public cooldown AND spawn retry are cleared (a valid
		# start), then its REAL start path claims the freed slot.
		var walker_phase: RefCounted = swap_walker.get("melee_phase")
		walker_phase.call("prime_cooldown", 0.0)
		walker_phase.call("prime_retry", 0.0)
		walker_phase.call("advance", 0.001)
		swap_walker.call("_try_begin_melee", arena.player.global_position - swap_walker.global_position)
		swap_facts["slot"] = int(service.call("slot_of", swap_walker))
		swap_facts["phase"] = int(walker_phase.get(&"phase"))
		swap_facts["visible"] = swap_zone.visible
		swap_facts["position"] = swap_zone.global_position
		swap_facts["texture"] = swap_zone.texture
		swap_facts["modulate"] = swap_zone.modulate
	swap_accent.visible = true
	swap_accent.visibility_changed.connect(swap_listener)
	var swap_shown := bool(swap_scarab.call("_show_melee_warning", true, false))
	if swap_accent.visibility_changed.is_connected(swap_listener):
		swap_accent.visibility_changed.disconnect(swap_listener)
	var swap_after: Dictionary = service.call("snapshot")
	check(int(swap_facts["calls"]) == 1
		and int(swap_after["stale_accents_hidden"]) == int(swap_before["stale_accents_hidden"]) + 1,
		"the stale accent hide inside the Scarab's striking show really ran the replacement callback once")
	check(int(swap_facts["slot"]) == swap_slot and int(swap_facts["phase"]) == P_WINDUP and bool(swap_facts["visible"])
		and int(swap_scarab.get("melee_cancels")) == swap_cancels + 1
		and int((swap_scarab.call("melee_snapshot") as Dictionary)["phase"]) == P_COOLDOWN,
		"the callback genuinely cancelled the Scarab and re-granted the SAME slot to a live Walker windup with its own sector")
	var swap_position: Vector3 = swap_facts.get("position", Vector3.INF)
	var swap_texture: Variant = swap_facts.get("texture", null)
	var swap_modulate: Color = swap_facts.get("modulate", Color(1.0, 1.0, 1.0, 1.0))
	check(swap_facts.has("position") and swap_texture != null and swap_texture != swap_texture_before
		and swap_modulate != Color(1.0, 1.0, 1.0, 1.0) and flat(swap_position, swap_scarab.global_position) > 1.0,
		"non-vacuous: the Walker's sector differs from the Scarab's in texture, tone and place at callback exit")
	check(not swap_shown and int(service.call("slot_of", swap_scarab)) < 0
		and int(swap_after["warnings_failed"]) == int(swap_before["warnings_failed"]) + 1,
		"the old Scarab show refuses after the replacement (released, exactly one failed show)")
	var swap_walker_flight := int((swap_walker.call("melee_snapshot") as Dictionary)["flight"])
	check(swap_zone.visible and int(service.call("slot_of", swap_walker)) == swap_slot
		and bool(service.call("holds", swap_walker, swap_walker_flight))
		and bool(swap_walker.call("is_melee_attack_running", swap_walker_flight))
		and int((swap_walker.call("melee_snapshot") as Dictionary)["phase"]) == P_WINDUP
		and int(service.call("held_count")) == 1 and not swap_accent.visible,
		"the new owner keeps its slot, its windup and its visible ground sector (no accent)")
	check(swap_facts.has("position") and swap_zone.global_position.distance_to(swap_position) < 0.0001,
		"the stale Scarab show cannot relocate the new owner's ground warning")
	check(swap_texture != null and swap_zone.texture == swap_texture,
		"the stale Scarab show cannot replace the new owner's warning texture")
	check(swap_facts.has("modulate") and swap_zone.modulate == swap_modulate,
		"the stale Scarab show cannot replace the new owner's warning tone")
	# Check both zombie strikes and the Tank control after slot reuse.
	var art: GDScript = load(MELEE_ART_PATH) as GDScript
	# Zero walking speed: each control starts inside its own authored melee
	# start range (Walker ~1.40 m, Runner ~1.30 m -> staged 1.1 m; Tank 1.5 m).
	for entry: Array in [[WALKER, &"walker", 1.1], [RUNNER, &"runner", 1.1], [TANK, &"tank", 1.5]]:
		await clear_area(arena)
		hero_at = arena.player.global_position
		var tag := String(entry[1])
		var other := spawn(arena, String(entry[0]), hero_at + Vector3(0.0, 0.0, -float(entry[2])))
		if other == null:
			check(false, "%s: the accent control spawns" % tag)
			continue
		var other_seen: Dictionary = await observe_strike(service, other)
		var expected_texture: Variant = art.call(&"accent_texture", entry[1])
		var reused := tag != "walker" or int(other_seen["slot"]) == scarab_slot
		var where := (" in the very slot the Scarab used (%d)" % scarab_slot) if tag == "walker" else ""
		var correct_art := not bool(other_seen["accent"])
		if tag == "tank":
			correct_art = bool(other_seen["accent"]) and other_seen["texture"] == expected_texture
		check(bool(other_seen["recovered"]) and correct_art and int(other_seen["zone"]) == int(other_seen["active"])
			and reused, "%s: the sector and profile-specific accent rule hold%s" % [tag, where])
	await clear_area(arena)
	await physics(2)
	check(int(service.call("held_count")) == 0 and int(service.call("visible_parts")) == 0 and int(service.call("pool_size")) == 12,
		"no slot or warning part leaks; the 12-part pool never grew")
