extends SceneTree

# ---------------------------------------------------------------------------
# ZOMBIE FLESH THROW CORE (docs/ARCHITECTURE.md "Walker flesh throw"): the
# Walker flesh throw's building blocks as pure models, the shipped data, the
# cached art, the configured projectile pool (budgets, pooled warning art,
# cancellation transaction), source contracts and REAL physics in a bare
# sandbox. Headless; import the project in the editor first.
#
#
#   data       FleshThrowAttack: the shipped Walker start tuning, explicit
#              infects / interceptable, existing SoundBank cues, private copies,
#              sanitizing (NaN / INF / inverted ranges), every other enemy
#              without a module, the lob solvable over the whole start range
#   blockade   UnitBlockade: a qualifying unit jam reaches the threshold,
#              every reset reason (world, player, intent, free, no unit,
#              target id / jump / heading, teleport, stale gap, invalid
#              blocker), rest alone never counts, a rest-interleaved jam still
#              reaches the threshold in bounded active time, blocker slots,
#              pressing / progress helpers, idempotent counters
#   phase      AttackPhase as the flesh clock: one fire event, zero / NaN
#              deltas, finish / abort idempotence, cooldown and retry, no
#              strike phase
#   art        WalkerFleshArt: six cached textures, meat red (not the poison
#              green), contour, nearest / unshaded / hidden sprites, the
#              physical size contract
#   pool       the DEFAULT pool unchanged (12 / 2 / 6, poison art, cancel
#              callback); a configured flesh pool (6 / 2 / 4, 4 start rays per
#              step, 2 hidden warning sets), configure only before setup,
#              warning budget + flight reservation, start-ray cap, frozen
#              context validation, a real launch + flight + judge with the
#              BALL as the source (infects true / false), admission blocked
#              inside a hide callback, nested close, stale sweep, queued and
#              dead holders; reentrancy guards: the charge overlay applies to the
#              warning charge only, ONE judgement per flight (a nested judge of
#              the same ball + a reentrant advance refused; a clear + newer
#              flight in the freed slot survives the stale judge tail), a clear
#              DURING THE FIRE (inside launch's warning hide) and inside the
#              ball's own reveal create nothing, positive launch control;
#              fire-time clear staging builds each context FIRST (flight_id is
#              generated, not attack_id), a separate genuine stale caller is
#              refused, and a NEWER flight launched from the release's hide
#              into the same slot keeps ball / trail / shadow shown
#   sources    one move_and_slide, the frame-stamped clock, no cast / RNG /
#              node creation in the flesh section, pure models (executable
#              code; comments stripped), the real Bloated RangeBand fields, both pools
#              stepped after the passives, the one judge, no hazard path
#   sandbox    REAL physics: parked solid units jam a bound Walker -> fresh
#              contacts, rest bridging, warning (fixed target, pooled art,
#              one cue, zero voluntary velocity), real ball, judge; negative
#              controls: free chase, a wall (staged in the sandbox, with a
#              positive proof that it stops the Walker), a never-bound Walker; a pool
#              made non-live (closed / RunFlow PAUSED / modal UPGRADE / freed)
#              with an idle jam and a committed windup
#
# Production Node scripts are LOADED at runtime (enemy.gd references
# autoloads); pure models are preloaded.
# Summary: "ZOMBIE FLESH THROW CORE checks=N failures=M sections=K/7"; exit 1
# on any failure.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/zombie_flesh_throw_core.gd
# ---------------------------------------------------------------------------

const FleshData := preload("res://scripts/definitions/flesh_throw_attack.gd")
const Blockade := preload("res://scripts/enemies/ai/unit_blockade.gd")
const AttackPhase := preload("res://scripts/enemies/ai/attack_phase.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const FleshArt := preload("res://scripts/presentation/walker_flesh_art.gd")
const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const OTHERS := ["res://data/enemies/runner.tres", "res://data/enemies/tank.tres", "res://data/enemies/scarab.tres",
	"res://data/enemies/bloated.tres", "res://data/enemies/jackal.tres", "res://data/enemies/carrion_vulture.tres",
	"res://data/enemies/burrowing_scorpion.tres", "res://data/enemies/dune_abomination.tres",
	"res://data/enemies/thirsting_saint.tres", "res://data/enemies/gravebound_pursuer.tres"]
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const POOL_SCRIPT := "res://scripts/combat/hostile_projectiles.gd"
const HOLDER_SCRIPT := "res://tests/fixtures/flesh_holder.gd"
const EPS := 0.0001
const DT := 1.0 / 60.0
const P_READY := 0
const P_WINDUP := 1
const P_COOLDOWN := 2
const KIND_NONE := 0
# Implementation start tuning (docs/ARCHITECTURE.md "Walker flesh throw").
const TUNING := {"min_blocked_seconds": 1.5, "max_progress_ratio": 0.2, "min_intent_speed": 0.5,
	"rest_gap_seconds": 0.12, "min_range": 2.2, "max_range": 6.5, "max_vertical_gap": 1.0, "min_age_seconds": 2.0,
	"min_visible_seconds": 0.75, "warning_seconds": 0.65, "cooldown_seconds": 8.0, "retry_seconds": 0.5,
	"speed": 7.0, "launch_angle_degrees": 25.0, "radius": 0.18, "shot_height": 1.1, "max_distance": 8.0,
	"lifetime": 1.5}
const SECTION_MINIMUMS := {"data": 30, "blockade": 45, "phase": 12, "art": 14, "pool": 45, "sources": 16,
	"sandbox": 45}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var sandbox: Node3D
var hero: CharacterBody3D
# Judge fixture of the configured pool (see _judge_spy).
var _judged: Array[Node3D] = []
var _judged_infects: Array[bool] = []
# Reentry fixtures (see _on_part_hidden).
var _reentry_pool: Node = null
var _reentry_applicant: Node3D = null
var _reentry_mode := ""
var _reentry_result := true
var _reentry_fired := 0
# ONE-JUDGEMENT-PER-FLIGHT fixture (see _reentrant_judge).
var _rj_pool: Node = null
var _rj_mode := ""
var _rj_depth := 0
var _rj_claims: Array[bool] = []
var _rj_nested: Array[bool] = []
var _rj_reused := false
var _rj_holder: Node3D = null
var _rj_body := Vector3.ZERO
var _rj_spawn := Vector3.ZERO
var _rj_spec: Resource = null
# STALE LAUNCH fixture (see _on_fire_part_changed).
var _fx_pool: Node = null
var _fx_part: Node3D = null
var _fx_on_show := false
var _fx_armed := false
var _fx_fired := 0
# RELEASE-HIDE REUSE fixture (see _on_release_hide).
var _rh_pool: Node = null
var _rh_slot: Node3D = null
var _rh_holder: Node3D = null
var _rh_body := Vector3.ZERO
var _rh_spawn := Vector3.ZERO
var _rh_spec: Resource = null
var _rh_armed := false
var _rh_fired := 0
var _rh_launched := false
var _rh_flight := 0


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


func near(a: float, b: float, tolerance: float = EPS) -> bool:
	return absf(a - b) <= tolerance


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	begin_section("data")
	_test_data()
	end_section()
	begin_section("blockade")
	_test_blockade()
	end_section()
	begin_section("phase")
	_test_phase()
	end_section()
	begin_section("art")
	_test_art()
	end_section()
	_build_sandbox()
	await physics_frame
	await physics_frame
	begin_section("pool")
	await _test_pool()
	end_section()
	begin_section("sources")
	_test_sources()
	end_section()
	begin_section("sandbox")
	await _test_sandbox()
	end_section()
	if sandbox != null and is_instance_valid(sandbox):
		sandbox.queue_free()
	await process_frame
	print("ZOMBIE FLESH THROW CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	var walker := load(WALKER) as EnemyDefinition
	var module: Resource = walker.flesh_throw if walker != null else null
	check(module != null and module.get_script() == FleshData, "walker.tres carries ONE FleshThrowAttack module")
	if module == null:
		return
	for key: String in TUNING:
		check(near(float(module.get(key)), float(TUNING[key])), "walker start tuning %s = %s" % [key, str(TUNING[key])])
	check(bool(module.get("infects")) and bool(module.get("interceptable")), "explicit infects = true, interceptable = true")
	check(StringName(module.get("warning_sound")) == &"walker_groan" and StringName(module.get("fire_sound")) == &"bloated_spit",
		"existing cues (no new audio)")
	var bank := FileAccess.get_file_as_string("res://scripts/audio/sound_bank.gd")
	check(bank.contains("&\"walker_groan\": {") and bank.contains("&\"bloated_spit\": {"), "both cue ids exist in the SoundBank")
	for path: String in OTHERS:
		var other := load(path) as EnemyDefinition
		check(other != null and other.flesh_throw == null, "%s: no flesh module (never throws)" % path.get_file())
	var fresh: Resource = FleshData.new()
	check(not bool(fresh.get("infects")), "the SCRIPT default infects is false (the data must say true)")
	var copy: Resource = module.call("sanitized")
	check(copy != module and near(float(copy.get("speed")), 7.0), "sanitized() returns a private copy")
	copy.set("speed", 3.0)
	check(near(float(module.get("speed")), 7.0), "editing the copy never writes the shared resource")
	fresh.set("min_blocked_seconds", NAN)
	fresh.set("speed", INF)
	fresh.set("min_range", 50.0)
	fresh.set("max_range", 1.0)
	fresh.set("max_progress_ratio", -3.0)
	fresh.set("rest_gap_seconds", 9.0)
	fresh.set("radius", 0.0)
	var clean: Resource = fresh.call("sanitized")
	check(near(float(clean.get("min_blocked_seconds")), 1.5), "NaN blocked seconds -> the start tuning")
	check(near(float(clean.get("speed")), 7.0), "INF speed -> the start tuning")
	check(near(float(clean.get("min_range")), 10.0) and float(clean.get("max_range")) >= 10.5 - EPS,
		"an inverted range is repaired (max above min)")
	check(near(float(clean.get("max_progress_ratio")), 0.01) and near(float(clean.get("rest_gap_seconds")), 0.5)
		and near(float(clean.get("radius")), 0.05), "ratio / rest gap / radius clamped")
	# The lob is solvable over the whole start range (spawn 0.68 m ahead).
	var offset := 0.45 + 0.18 + 0.05
	for flat_distance: float in [2.2 - offset, 4.0, 6.5 - offset]:
		var lob := Kernel.solve_lob(Vector3(0.0, 1.1, 0.0), Vector3(flat_distance, 0.18, 0.0), 7.0, 25.0, 1.5, 8.0)
		check(not lob.is_empty() and float(lob.get("landing_vy", 0.0)) < 0.0 and float(lob.get("time", 9.0)) <= 1.5,
			"a lob over %.2f m flat is valid and descends at the target" % flat_distance)
	check(Kernel.solve_lob(Vector3(0.0, 1.1, 0.0), Vector3(8.5, 0.18, 0.0), 7.0, 25.0, 1.5, 8.0).is_empty(),
		"beyond max_distance 8 m the lob is refused")


# --------------------------------------------------------------- blockade --

func _offer_jam(model: Blockade, steps: int, target := Vector3(-4.0, 0.0, 0.0), own := Vector3.ZERO, blocker := 77) -> bool:
	# `steps` qualifying samples: serious intent (2 m/s), stalled, one pressing unit.
	var any := false
	for index in range(steps):
		model.begin_sample()
		model.offer_blocker(blocker, own + Vector3(-0.9, 0.0, 0.0))
		any = model.commit(DT, 2.0, 2.0 * DT, 0.0, false, false, own, 5, target) or any
	return any


func _test_blockade() -> void:
	var model := Blockade.new()
	model.configure(1.5, 0.2, 0.5, 0.12)
	check(not model.has_evidence and not model.is_jammed(), "a fresh model holds no evidence")
	_offer_jam(model, 89)
	check(model.has_evidence and not model.is_jammed() and near(model.blocked_seconds, 89.0 * DT, 0.0001),
		"89 qualifying steps (1.483 s): evidence, not yet jammed")
	_offer_jam(model, 1)
	check(model.is_jammed() and model.blocker_count == 1 and model.stored_blocker_id(0) == 77,
		"90 steps (1.5 s): jammed, the blocker stored by id")
	check(model.target_id == 5 and model.heading.is_equal_approx(Vector3(-1.0, 0.0, 0.0)), "the target id and heading are anchored")
	# Every reset reason.
	var cases := [[Blockade.REASON_WORLD, "world"], [Blockade.REASON_PLAYER, "player"], [Blockade.REASON_INTENT, "intent"],
		[Blockade.REASON_FREE, "free"], [Blockade.REASON_NO_UNIT, "no unit"]]
	for entry: Array in cases:
		_offer_jam(model, 10)
		var reason := int(entry[0])
		var before := model.reason_count(reason)
		model.begin_sample()
		if reason != Blockade.REASON_NO_UNIT:
			model.offer_blocker(77, Vector3(-0.9, 0.0, 0.0))
		var world := reason == Blockade.REASON_WORLD
		var player_hit := reason == Blockade.REASON_PLAYER
		var intent := 0.3 if reason == Blockade.REASON_INTENT else 2.0
		var progress := 2.0 * DT * 0.5 if reason == Blockade.REASON_FREE else 0.0
		var accepted := model.commit(DT, intent, intent * DT, progress, world, player_hit, Vector3.ZERO, 5,
			Vector3(-4.0, 0.0, 0.0))
		check(not accepted and not model.has_evidence and model.reason_count(reason) == before + 1,
			"a %s step resets the evidence (counted once)" % String(entry[1]))
	# Target change / jump / heading / teleport re-anchor (the step itself still qualifies).
	_offer_jam(model, 30)
	model.begin_sample()
	model.offer_blocker(77, Vector3(-0.9, 0.0, 0.0))
	model.commit(DT, 2.0, 2.0 * DT, 0.0, false, false, Vector3.ZERO, 6, Vector3(-4.0, 0.0, 0.0))
	check(model.reason_count(Blockade.REASON_TARGET) == 1 and near(model.blocked_seconds, DT) and model.target_id == 6,
		"another target id resets and re-anchors")
	_offer_jam(model, 30, Vector3(-4.0, 0.0, 0.0))
	model.begin_sample()
	model.offer_blocker(77, Vector3(-0.9, 0.0, 0.0))
	model.commit(DT, 2.0, 2.0 * DT, 0.0, false, false, Vector3.ZERO, 5, Vector3(-4.0, 0.0, 3.5))
	check(model.reason_count(Blockade.REASON_TARGET) >= 2 and near(model.blocked_seconds, DT), "a target jump > 3 m resets")
	_offer_jam(model, 30, Vector3(-4.0, 0.0, 0.0))
	var turned := Vector3(-4.0, 0.0, 0.0).rotated(Vector3.UP, deg_to_rad(40.0))
	model.begin_sample()
	model.offer_blocker(77, Vector3(-0.9, 0.0, 0.0))
	model.commit(DT, 2.0, 2.0 * DT, 0.0, false, false, Vector3.ZERO, 5, turned)
	check(model.reason_count(Blockade.REASON_TARGET) >= 3 and near(model.blocked_seconds, DT),
		"the target direction turning by 40 degrees resets")
	_offer_jam(model, 30, turned)
	model.begin_sample()
	model.offer_blocker(77, Vector3(0.6, 0.0, 0.0))
	model.commit(DT, 2.0, 2.0 * DT, 0.0, false, false, Vector3(1.5, 0.0, 0.0), 5, turned)
	check(model.reason_count(Blockade.REASON_TELEPORT) == 1 and near(model.blocked_seconds, DT), "an own jump > 1 m (teleport) resets")
	# Rest gaps.
	model.reset(Blockade.REASON_CONTEXT)
	check(not model.bridge(DT, true) and model.rest_without_evidence == 1, "rest without prior evidence never counts")
	for index in range(300):
		model.bridge(DT, true)
	check(not model.has_evidence and model.blocked_seconds == 0.0, "rest alone (5 s of bridges) never builds evidence")
	_offer_jam(model, 10)
	var held := model.blocked_seconds
	var bridged := 0
	for index in range(7):
		if model.bridge(DT, true):
			bridged += 1
	check(bridged == 7 and near(model.blocked_seconds, held + 7.0 * DT) and model.gap_seconds <= 0.12,
		"a 0.117 s rest gap with valid blockers is bridged (active time counts)")
	check(not model.bridge(DT, true) and model.reason_count(Blockade.REASON_STALE) == 1 and not model.has_evidence,
		"a gap beyond 0.12 s is stale and resets")
	_offer_jam(model, 10)
	check(not model.bridge(DT, false) and model.reason_count(Blockade.REASON_BLOCKER) == 1,
		"an invalid revalidation (blocker gone / moved) resets")
	_offer_jam(model, 3)
	model.bridge(DT, true)
	model.bridge(DT, true)
	_offer_jam(model, 1)
	check(near(model.gap_seconds, 0.0) and model.has_evidence, "a real qualifying sample closes the gap again")
	# A real jam interleaved with crowd rests (2 real + 5 rested steps).
	model.reset(Blockade.REASON_CONTEXT)
	var active_steps := 0
	while not model.is_jammed() and active_steps < 200:
		_offer_jam(model, 2)
		active_steps += 2
		for index in range(5):
			if model.is_jammed():
				break
			model.bridge(DT, true)
			active_steps += 1
	check(model.is_jammed() and active_steps <= 92, "a rested jam is jammed after %d active steps (bounded, ~1.5 s)" % active_steps)
	check(model.bridged_steps > 0 and model.accepted_samples > 0, "both real samples and bridges contributed")
	# Blocker slots.
	model.begin_sample()
	check(model.offer_blocker(1, Vector3.ZERO) and not model.offer_blocker(1, Vector3.ONE), "a duplicate blocker is ignored")
	check(model.offer_blocker(2, Vector3.ZERO) and not model.offer_blocker(3, Vector3.ZERO) and model.pending_count() == 2,
		"at most MAX_BLOCKERS (2) are stored")
	check(not model.offer_blocker(0, Vector3.ZERO) and not model.offer_blocker(9, Vector3.INF), "id 0 / INF refused")
	# Helpers.
	var west := Vector3(-1.0, 0.0, 0.0)
	check(Blockade.pressing(Vector3(1.0, 0.0, 0.0), west), "a horizontal normal against the intent presses")
	check(not Blockade.pressing(Vector3(0.0, 1.0, 0.0), west), "a floor normal never presses")
	check(not Blockade.pressing(Vector3(0.0, 0.0, 1.0), west), "a side normal (sliding past) does not press")
	check(not Blockade.pressing(Vector3(-1.0, 0.0, 0.0), west), "a normal along the intent does not press")
	check(near(Blockade.progress_along(Vector3(0.5, 0.0, 0.0), west), 0.0), "backwards displacement is no progress")
	check(near(Blockade.progress_along(Vector3(-0.3, 2.0, 0.4), west), 0.3), "progress is the flat component along the intent")
	check(near(Blockade.progress_along(Vector3(NAN, 0.0, 0.0), west), 0.0), "NaN displacement is no progress")
	check(Blockade.flat_unit(Vector3(0.0, 5.0, 0.0)) == Vector3.ZERO, "a vertical vector has no flat direction")
	# Idempotent counters and invalid input.
	var resets := model.resets
	model.reset(Blockade.REASON_CONTEXT)
	var after_first := model.resets
	model.reset(Blockade.REASON_CONTEXT)
	check(model.resets == after_first and after_first <= resets + 1, "reset of an empty model counts nothing")
	model.begin_sample()
	model.offer_blocker(4, Vector3.ZERO)
	check(not model.commit(0.0, 2.0, 0.03, 0.0, false, false, Vector3.ZERO, 5, west * 4.0)
		and not model.commit(NAN, 2.0, 0.03, 0.0, false, false, Vector3.ZERO, 5, west * 4.0), "zero / NaN delta never counts")
	check(not model.commit(DT, 2.0, 2.0 * DT, 0.0, false, false, Vector3.ZERO, 5, west * 4.0),
		"pending blockers are consumed by every commit (a later commit has none)")
	var snapshot := model.snapshot()
	check(snapshot.has("blocked_seconds") and snapshot.has("reasons") and (snapshot["reasons"] as Dictionary).size() == Blockade.REASON_COUNT,
		"the snapshot carries every counter")
	_test_blockade_edges()


func _test_blockade_edges() -> void:
	# Boundaries and precedence pinned down explicitly (without them the runtime
	# count of this section would be 36, below the hand-counted 45: these are
	# the missing cases, not padding). A fresh model per edge set.
	var edge := Blockade.new()
	edge.configure(1.5, 0.2, 0.5, 0.12)
	var west_target := Vector3(-4.0, 0.0, 0.0)
	var request := 2.0 * DT
	var unit_spot := Vector3(-0.9, 0.0, 0.0)
	_offer_jam(edge, 3)
	edge.begin_sample()
	edge.offer_blocker(77, unit_spot)
	check(edge.commit(DT, 2.0, request, 0.19 * request, false, false, Vector3.ZERO, 5, west_target)
		and near(edge.blocked_seconds, 4.0 * DT), "progress just below 20% of the request is still a stall (counts)")
	var free_before := edge.reason_count(Blockade.REASON_FREE)
	edge.begin_sample()
	edge.offer_blocker(77, unit_spot)
	check(not edge.commit(DT, 2.0, request, 0.2 * request, false, false, Vector3.ZERO, 5, west_target)
		and edge.reason_count(Blockade.REASON_FREE) == free_before + 1 and not edge.has_evidence,
		"progress of exactly 20% of the request is free movement (resets)")
	edge.begin_sample()
	edge.offer_blocker(77, unit_spot)
	check(edge.commit(DT, 0.5, 0.5 * DT, 0.0, false, false, Vector3.ZERO, 5, west_target) and edge.has_evidence,
		"an intent of exactly min_intent_speed (0.5 m/s) qualifies")
	var intent_before := edge.reason_count(Blockade.REASON_INTENT)
	edge.begin_sample()
	edge.offer_blocker(77, unit_spot)
	check(not edge.commit(DT, 0.49, 0.49 * DT, 0.0, false, false, Vector3.ZERO, 5, west_target)
		and edge.reason_count(Blockade.REASON_INTENT) == intent_before + 1, "an intent just below 0.5 m/s resets (no HOLD jam)")
	_offer_jam(edge, 2)
	edge.begin_sample()
	edge.offer_blocker(77, unit_spot)
	check(not edge.commit(DT, 2.0, 0.0, 0.0, false, false, Vector3.ZERO, 5, west_target)
		and edge.reason_count(Blockade.REASON_INTENT) == intent_before + 2, "a zero requested distance is no intent (resets)")
	_offer_jam(edge, 2)
	var world_before := edge.reason_count(Blockade.REASON_WORLD)
	var player_before := edge.reason_count(Blockade.REASON_PLAYER)
	edge.begin_sample()
	edge.offer_blocker(77, unit_spot)
	check(not edge.commit(DT, 2.0, request, 0.0, true, true, Vector3.ZERO, 5, west_target)
		and edge.reason_count(Blockade.REASON_WORLD) == world_before + 1 and edge.reason_count(Blockade.REASON_PLAYER) == player_before,
		"a world contact wins over a unit and the player in the same step (counted as WORLD once)")
	_offer_jam(edge, 2)
	edge.begin_sample()
	edge.offer_blocker(1, unit_spot)
	edge.offer_blocker(2, unit_spot + Vector3(0.0, 0.0, 1.4))
	edge.offer_blocker(3, unit_spot + Vector3(0.0, 0.0, -1.4))
	check(edge.commit(DT, 2.0, request, 0.0, false, false, Vector3.ZERO, 5, west_target) and edge.blocker_count == 2
		and edge.stored_blocker_id(0) == 1 and edge.stored_blocker_id(1) == 2,
		"three pressing units: the sample counts, two blockers stored (fixed slots)")
	var held := edge.blocked_seconds
	var teleports := edge.reason_count(Blockade.REASON_TELEPORT)
	edge.begin_sample()
	edge.offer_blocker(1, unit_spot)
	check(edge.commit(DT, 2.0, request, 0.0, false, false, Vector3(0.0, 0.0, 0.9), 5, west_target)
		and near(edge.blocked_seconds, held + DT) and edge.reason_count(Blockade.REASON_TELEPORT) == teleports,
		"an own shift of 0.9 m (<= 1 m) is a shove inside the jam, not a teleport")
	held = edge.blocked_seconds
	var targets := edge.reason_count(Blockade.REASON_TARGET)
	edge.begin_sample()
	edge.offer_blocker(1, unit_spot)
	check(edge.commit(DT, 2.0, request, 0.0, false, false, Vector3(0.0, 0.0, 0.9), 5, Vector3(-6.5, 0.0, 0.0))
		and near(edge.blocked_seconds, held + DT) and edge.reason_count(Blockade.REASON_TARGET) == targets,
		"the target drifting 2.5 m (<= 3 m) within the heading cone keeps the evidence")
	var gap_before := edge.gap_seconds
	check(not edge.bridge(0.0, true) and not edge.bridge(NAN, true) and edge.has_evidence and near(edge.gap_seconds, gap_before),
		"a zero / NaN rest delta neither bridges nor resets")
	edge.configure(NAN, NAN, NAN, NAN)
	check(near(edge.min_seconds, 1.5) and near(edge.progress_ratio, 0.2) and near(edge.min_intent_speed, 0.5)
		and near(edge.rest_gap, 0.12), "configure: NaN values fall back to the start tuning")
	edge.configure(99.0, 5.0, -1.0, 4.0)
	check(near(edge.min_seconds, 30.0) and near(edge.progress_ratio, 1.0) and near(edge.min_intent_speed, 0.0)
		and near(edge.rest_gap, 1.0), "configure: out-of-range values are clamped (30 s / 1.0 / 0 / 1 s)")


# ------------------------------------------------------------------ phase --

func _test_phase() -> void:
	var phase := AttackPhase.new()
	phase.configure(0.65, 8.0, 0.5 + 0.05 * 3.0)
	check(near(phase.windup_seconds, 0.65) and near(phase.cooldown_seconds, 8.0) and near(phase.retry_seconds, 0.65),
		"the flesh clock: 0.65 s warning, 8 s cooldown, 0.5 s retry + deterministic stagger")
	check(phase.try_start() and not phase.try_start(), "one windup; a reentrant start is refused")
	var fires := 0
	var due_step := -1
	for index in range(60):
		if phase.advance(DT):
			fires += 1
			if due_step < 0:
				due_step = index + 1
	check(fires == 1 and due_step >= 39 and due_step <= 40, "exactly ONE fire event, after %d steps (0.65 s)" % due_step)
	check(not phase.advance(0.0) and not phase.advance(NAN) and not phase.advance(DT), "no zero / NaN / repeated fire")
	check(phase.finish() and not phase.finish() and phase.phase == P_COOLDOWN and near(phase.cooldown_left(), 8.0),
		"finish -> ONE 8 s cooldown (idempotent)")
	check(not phase.begin_active(), "the flesh clock has no strike phase")
	var refusals_before := phase.refusals
	phase.refuse()
	check(phase.refusals == refusals_before and near(phase.retry_left, 0.0) and not phase.try_start() and phase.phase == P_COOLDOWN,
		"during the cooldown a refusal sets no retry and no new windup starts")
	for index in range(479):
		phase.advance(DT)
	check(phase.phase == P_COOLDOWN, "still cooling down just before 8 s")
	phase.advance(DT)
	phase.advance(DT)
	check(phase.phase == P_READY, "READY after 8 s of active time")
	phase.refuse()
	check(not phase.can_start() and near(phase.retry_left, 0.65), "a refused start waits retry + stagger")
	phase.prime_retry(0.0)
	phase.try_start()
	check(phase.abort() and phase.phase == P_READY and not phase.abort(), "abort (leaving the tree): READY without a cooldown")
	# The warning art reads windup_progress(); a windup cancelled before it is
	# due never publishes a fire event (the phase section had 10 runtime
	# checks for a hand-counted 12: these complete it).
	check(phase.try_start(), "a new windup after the abort")
	phase.advance(0.325)
	check(near(phase.windup_progress(), 0.5, 0.001) and near(phase.windup_left(), 0.325, 0.001),
		"halfway through the 0.65 s warning the progress reads 0.5")
	check(phase.finish() and near(phase.windup_progress(), 0.0) and phase.fire_events == 1,
		"a windup cancelled before it is due publishes no fire event; progress is 0 outside WINDUP")


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	var sizes := {&"glob": Vector2i(10, 10), &"charge": Vector2i(12, 12), &"hint": Vector2i(32, 9),
		&"target": Vector2i(16, 16), &"shadow": Vector2i(10, 6), &"puff": Vector2i(12, 12)}
	for id: StringName in FleshArt.IDS:
		var texture := FleshArt.texture(id)
		check(texture != null and Vector2i(texture.get_size()) == sizes[id] and FleshArt.texture(id) == texture,
			"%s: %s, cached" % [id, str(sizes[id])])
	check(FleshArt.cached_count() == 6, "the cache holds exactly six shared textures")
	var meat := FleshArt.texture(&"glob").get_image()
	var poison := SpitArt.texture(&"glob").get_image()
	var red := meat.get_pixel(4, 5)
	var green := poison.get_pixel(4, 5)
	check(red.a > 0.9 and red.r > red.g * 2.0 and red.r > red.b * 2.0, "the flying chunk reads as raw meat (red dominant)")
	check(green.g > green.r, "the poison glob is green: the two lobs are distinguishable")
	check(meat.get_pixel(0, 4).a > 0.9 and meat.get_pixel(0, 4).r < 0.2, "a dark contour frames the chunk")
	check(meat.get_pixel(0, 0).a == 0.0, "the corner stays transparent")
	var sprite := FleshArt.billboard(&"glob")
	check(sprite.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST and not sprite.shaded and not sprite.visible,
		"pixel sprite: nearest, unshaded, created hidden")
	sprite.free()
	var flat := FleshArt.flat(&"target")
	check(flat.billboard == BaseMaterial3D.BILLBOARD_DISABLED, "flat parts lie on the ground")
	flat.free()
	check(near(Kernel.physical_pixel_size(Vector2(10, 10), 0.18), 0.036), "the 10 px chunk spans 2 x 0.18 m (physics radius)")


# ------------------------------------------------------------------- pool --

func _judge_spy(source: Node3D) -> bool:
	_judged.append(source)
	_judged_infects.append(bool(source.call("can_infect")))
	return false


func _new_pool(flow: RunFlow, configured: bool) -> Node:
	var pool: Node = (load(POOL_SCRIPT) as GDScript).new()
	if configured:
		pool.call("configure_pool", &"flesh", 6, 2, 4, 4, &"cancel_flesh_warning", &"is_flesh_warning_running",
			&"flesh_flight", true)
	sandbox.add_child(pool)
	pool.call("setup", flow, hero, _judge_spy)
	return pool


func _new_holder(offset: Vector3) -> Node3D:
	var holder: Node3D = (load(HOLDER_SCRIPT) as GDScript).new()
	sandbox.add_child(holder)
	holder.global_position = hero.global_position + offset
	return holder


func _on_part_hidden() -> void:
	# A listener INSIDE the pool's release / sweep (visibility_changed).
	if _reentry_mode == "" or _reentry_pool == null:
		return
	var part_mode := _reentry_mode
	_reentry_mode = ""
	_reentry_fired += 1
	if part_mode == "close":
		_reentry_pool.call("close")
	_reentry_result = bool(_reentry_pool.call("try_begin_warning", _reentry_applicant, 4242))


func _reentrant_judge(source: Node3D) -> bool:
	# Stands in for CombatController.judge_flesh_hit whose accepted feedback
	# (a hit_accepted listener) clears the immunity and judges AGAIN: the
	# production ball's can_infect() is asked exactly like _try_contact_hit
	# asks it. "nested": the SAME ball again + a reentrant pool advance;
	# "reuse": a travel clear and a NEWER flight launched into the freed slot.
	var claimed := bool(source.call("can_infect"))
	_rj_claims.append(claimed)
	if _rj_depth > 0 or not claimed:
		return claimed
	_rj_depth += 1
	if _rj_mode == "nested":
		_rj_nested.append(_reentrant_judge(source))
		_rj_pool.call("advance", DT)
	elif _rj_mode == "reuse":
		_rj_pool.call("clear_for_travel")
		var granted := bool(_rj_pool.call("try_begin_warning", _rj_holder, 26))
		var newer := AttackContext.new(AttackContext.TEAM_ENEMY, _rj_holder.get_instance_id(), 6, 0, true, true)
		_rj_reused = granted and bool(_rj_pool.call("launch", _rj_holder, _rj_body, _rj_spawn,
			hero.global_position + Vector3(0.0, 0.0, 4.0), _rj_spec, newer))
	_rj_depth -= 1
	return claimed


func _on_fire_part_changed() -> void:
	# A listener INSIDE a launch: on the watched part's hide (the warning
	# charge released by launch -> end_warning) or show (the ball's own
	# reveal), a legitimate travel clear runs while the flow stays PLAYING.
	if not _fx_armed or _fx_pool == null or not is_instance_valid(_fx_part) or _fx_part.visible != _fx_on_show:
		return
	_fx_armed = false
	_fx_fired += 1
	_fx_pool.call("clear_for_travel")


func _on_release_hide() -> void:
	# A listener INSIDE pool.release -> deactivate: once, on the released
	# ball's node hide, a NEW frozen context is built FIRST, the holder runs
	# exactly that flight, and it is reserved + launched through the public
	# pool API into the now-free same slot.
	if not _rh_armed or _rh_pool == null or not is_instance_valid(_rh_slot) or _rh_slot.visible:
		return
	_rh_armed = false
	_rh_fired += 1
	var newer := AttackContext.new(AttackContext.TEAM_ENEMY, _rh_holder.get_instance_id(), 33, 0, true, true)
	_rh_flight = newer.flight_id
	_rh_holder.set("running", true)
	_rh_holder.set("flight", newer.flight_id)
	_rh_launched = bool(_rh_pool.call("try_begin_warning", _rh_holder, newer.flight_id)) \
		and bool(_rh_pool.call("launch", _rh_holder, _rh_body, _rh_spawn,
			hero.global_position + Vector3(0.0, 0.0, 4.0), _rh_spec, newer))


func _test_pool() -> void:
	var flow := RunFlow.new()
	# The DEFAULT pool (the run's Bloated pool) keeps its default spit profile.
	var poison := _new_pool(flow, false)
	var snap: Dictionary = poison.call("snapshot")
	check(int(snap["pool_size"]) == 12 and int(snap["puff_pool"]) == 6 and int(snap["capacity_warnings"]) == 2,
		"default pool: 12 spits, 6 puffs, 2 warnings")
	check(StringName(poison.get("profile")) == &"poison" and not bool(poison.get("warning_art_enabled"))
		and StringName(poison.get("cancel_method")) == &"cancel_spit_warning" and int(snap["warning_sets"]) == 0,
		"default pool: poison art, cancel_spit_warning, no pooled warning art")
	check(StringName((poison.get("slots") as Array)[0].get("art_profile")) == &"poison", "default slots draw the poison glob")
	check(not bool(poison.call("configure_pool", &"flesh", 6, 2, 4, 4, &"x", &"y", &"z", true)),
		"configure_pool is refused once slots exist (no resize under live flights)")
	check(int(poison.call("start_line_clear", Vector3.ZERO, Vector3.ONE)) == -1, "the default pool offers no start rays")
	# The configured flesh pool.
	var pool := _new_pool(flow, true)
	snap = pool.call("snapshot")
	check(int(snap["pool_size"]) == 6 and int(snap["puff_pool"]) == 4 and int(snap["capacity_warnings"]) == 2
		and int(snap["capacity_start_rays"]) == 4 and int(snap["warning_sets"]) == 2, "flesh pool: 6 / 4 / 2, 4 rays, 2 sets")
	check(StringName((pool.get("slots") as Array)[0].get("art_profile")) == &"flesh", "flesh slots draw the meat chunk")
	check(int(pool.call("visible_warning_parts")) == 0, "every pooled warning part is created hidden")
	# CHARGE OVERLAY (dense readability): only the held warning chunk skips the
	# depth test; hint, marker, the flying chunk and the poison glob do not.
	var charge0: Sprite3D = (pool.get("_set_charge") as Array)[0]
	var hint0: Sprite3D = (pool.get("_set_hint") as Array)[0]
	var marker0: Sprite3D = (pool.get("_set_marker") as Array)[0]
	var flesh_glob: Sprite3D = (pool.get("slots") as Array)[0].get("glob")
	var poison_glob: Sprite3D = (poison.get("slots") as Array)[0].get("glob")
	check(charge0.no_depth_test and charge0.render_priority == FleshArt.CHARGE_RENDER_PRIORITY and not hint0.no_depth_test
		and not marker0.no_depth_test and not flesh_glob.no_depth_test and not poison_glob.no_depth_test,
		"only the warning charge draws over the crowd (no depth test, raised priority)")
	var a := _new_holder(Vector3(4.0, 0.0, 0.0))
	var b := _new_holder(Vector3(0.0, 0.0, 4.0))
	var c := _new_holder(Vector3(-4.0, 0.0, 0.0))
	a.set("flight", 11)
	b.set("flight", 12)
	c.set("flight", 13)
	check(not bool(pool.call("try_begin_warning", a, 0)), "a warning without a frozen flight id is refused")
	check(bool(pool.call("try_begin_warning", a, 11)) and bool(pool.call("try_begin_warning", b, 12)), "two warnings granted")
	check(not bool(pool.call("try_begin_warning", c, 13)) and int(pool.call("held_set_count")) == 2, "a third is refused (MAX 2)")
	check(not bool(pool.call("has_warning_capacity")), "the non-reserving query agrees")
	var aim := Vector3(-1.0, 0.0, 0.0)
	var shown := bool(pool.call("show_warning", a, 11, a.global_position + Vector3.UP * 1.25, aim, hero.global_position, 0.3, 0.45))
	check(shown and pool.call("warning_parts_of", a) == [true, true, true], "show_warning reveals charge, hint and marker")
	var marker: Sprite3D = pool.call("warning_part", a, 2)
	check(marker != null and Vector2(marker.global_position.x, marker.global_position.z).distance_to(
		Vector2(hero.global_position.x, hero.global_position.z)) < 0.01, "the landing marker lies ON the fixed ground point")
	check(not bool(pool.call("show_warning", a, 99, a.global_position, aim, hero.global_position, 0.3, 0.45)),
		"another flight id never shows this set")
	check(bool(pool.call("follow_warning", a, 11, a.global_position + Vector3(0.0, 1.25, 0.3), aim, hero.global_position, 0.5, 0.45)),
		"follow_warning places a held set (placement only)")
	check(bool(pool.call("end_warning", a)) and pool.call("warning_parts_of", a) == [false, false, false]
		and int(pool.call("held_set_count")) == 1, "end_warning hides the whole set and frees it")
	# Start ray cap: 4 per physics frame.
	await physics_frame
	var rays := 0
	for index in range(5):
		if int(pool.call("start_line_clear", Vector3(0.0, 1.1, 30.0), Vector3(2.0, 1.1, 30.0))) == 1:
			rays += 1
	check(rays == 4 and int(pool.get("start_rays_refused")) >= 1, "at most 4 start rays per physics step")
	await physics_frame
	check(int(pool.call("start_line_clear", Vector3(0.0, 1.1, 30.0), Vector3(2.0, 1.1, 30.0))) == 1, "the cap resets next step")
	# Launch: frozen context validation, a real flight, the judge with the BALL as source.
	pool.call("end_warning", b)
	var spec: Resource = (load(WALKER) as EnemyDefinition).flesh_throw.call("sanitized")
	check(bool(pool.call("try_begin_warning", a, 21)), "a new warning for the launch")
	var foreign := AttackContext.new(AttackContext.TEAM_ENEMY, b.get_instance_id(), 1, 0, true, true)
	var body_point := a.global_position + Vector3.UP * 1.1
	var spawn_point := body_point + aim * 0.68
	check(not bool(pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, foreign))
		and int(pool.get("context_refused")) == 1, "a context of ANOTHER source is refused")
	check(bool(pool.call("try_begin_warning", a, 22)), "warning again")
	var own := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 2, 0, true, true)
	check(bool(pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, own)), "the holder's own frozen context launches")
	var records: Array = pool.call("projectile_records")
	check(records.size() == 1 and int(records[0]["flight"]) == own.flight_id and int(records[0]["source"]) == a.get_instance_id(),
		"the ball carries the frozen context (flight, source id)")
	_judged.clear()
	_judged_infects.clear()
	for index in range(90):
		await physics_frame
		pool.call("advance", DT)
		if int(pool.call("active_count")) == 0:
			break
	check(_judged.size() == 1 and _judged_infects == [true], "the ball reached the player: ONE judge call, the BALL is the source (infects)")
	var entries: Array = pool.get("outcome_log")
	check(not entries.is_empty() and StringName(entries[entries.size() - 1]["outcome"]) == &"player" and int(pool.call("active_count")) == 0,
		"consumed ONCE on the player contact")
	# An explicit infects = false flag: consumed, judged as never infecting.
	check(bool(pool.call("try_begin_warning", a, 23)), "warning for the false-flag ball")
	var harmless := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 3, 0, false, true)
	pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, harmless)
	_judged.clear()
	_judged_infects.clear()
	for index in range(90):
		await physics_frame
		pool.call("advance", DT)
		if int(pool.call("active_count")) == 0:
			break
	check(_judged.size() == 1 and _judged_infects == [false] and int(pool.call("active_count")) == 0,
		"a false flag is consumed once and answers can_infect() = false (no infection source)")
	# ONE-JUDGEMENT REGRESSION: ONE judgement per flight although the judge's own feedback
	# judges the SAME ball again (immunity cleared) and steps the pool again.
	pool.set("judge", _reentrant_judge)
	_rj_pool = pool
	_rj_holder = a
	_rj_body = body_point
	_rj_spawn = spawn_point
	_rj_spec = spec
	_rj_mode = "nested"
	_rj_claims.clear()
	_rj_nested.clear()
	var once := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 4, 0, true, true)
	check(bool(pool.call("try_begin_warning", a, 24))
		and bool(pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, once)),
		"a ball for the reentrant judge flies")
	var accepted_before := int(pool.get("judged_accepted"))
	var contacts_before := int(pool.get("player_contacts"))
	var advances_refused := int(pool.get("reentrant_advances_refused"))
	for index in range(90):
		await physics_frame
		pool.call("advance", DT)
		if int(pool.call("active_count")) == 0:
			break
	check(_rj_claims == [true, false] and _rj_nested == [false],
		"the nested judgement of the SAME flight is refused: one claim per flight (%s)" % str(_rj_claims))
	check(int(pool.get("judged_accepted")) == accepted_before + 1 and int(pool.get("player_contacts")) == contacts_before + 1
		and int(pool.call("active_count")) == 0, "accepted ONCE, one contact, consumed")
	check(int(pool.get("reentrant_advances_refused")) == advances_refused + 1,
		"an advance from inside the judge is refused (no second step of the same ball)")
	# A clear + a NEWER flight in the freed slot inside the judge: the stale
	# judge tail never releases the newer flight.
	_rj_mode = "reuse"
	_rj_claims.clear()
	_rj_reused = false
	var reused := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 5, 0, true, true)
	check(bool(pool.call("try_begin_warning", a, 25))
		and bool(pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, reused)),
		"a ball for the slot-reuse judge flies")
	var skipped_before := int(pool.get("stale_releases_skipped"))
	for index in range(90):
		await physics_frame
		pool.call("advance", DT)
		if not _rj_claims.is_empty():
			break
	check(_rj_reused and _rj_claims == [true], "inside the judge a travel clear freed the slot and a NEWER flight launched")
	var survivors: Array = pool.call("projectile_records")
	check(survivors.size() == 1 and int(survivors[0]["flight"]) == 6
		and int(pool.get("stale_releases_skipped")) == skipped_before + 1,
		"the stale judge tail left the newer flight flying (generation-bound release)")
	pool.call("clear_for_travel")
	pool.set("judge", _judge_spy)
	_rj_mode = ""
	# FIRE-TIME CLEAR REGRESSION (core): a travel clear DURING THE FIRE. The listener runs in
	# the hide of the warning charge that launch -> end_warning performs.
	# FIXTURE STAGING: AttackContext.flight_id is a unique GENERATED id,
	# not the attack_id argument. A VALID caller therefore builds its frozen
	# context FIRST and aligns the holder's running flight and its reservation
	# with context.flight_id; otherwise _stale_flight_caller (correctly) refuses
	# the launch before any hide and the case would prove nothing.
	var fire_context := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 27, 0, true, true)
	a.set("running", true)
	a.set("flight", fire_context.flight_id)
	check(bool(pool.call("try_begin_warning", a, fire_context.flight_id))
		and bool(pool.call("show_warning", a, fire_context.flight_id, a.global_position + Vector3.UP, aim,
			hero.global_position, 0.9, 0.45)),
		"a shown warning about to fire")
	var launched_before := int(pool.get("launched"))
	var stale_before := int(pool.get("stale_launches"))
	_fx_pool = pool
	_fx_part = pool.call("warning_part", a, 0)
	_fx_on_show = false
	_fx_armed = true
	_fx_fired = 0
	_fx_part.visibility_changed.connect(_on_fire_part_changed)
	var stale_fired := bool(pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, fire_context))
	_fx_part.visibility_changed.disconnect(_on_fire_part_changed)
	check(_fx_fired == 1 and not stale_fired and int(pool.get("launched")) == launched_before
		and int(pool.get("stale_launches")) == stale_before + 1, "a clear inside the fire's warning hide: the launch is refused")
	check(int(pool.call("active_count")) == 0 and (pool.call("visible_nodes") as Array).is_empty()
		and int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0,
		"nothing flies or shows after that clear")
	# The fire ended that warning (a real Walker finishes its clock first).
	a.set("running", false)
	# A clear inside the BALL'S OWN reveal: the slot stays dark (no resurrection).
	var slot0: Node3D = (pool.get("slots") as Array)[0]
	_fx_pool = pool
	_fx_part = slot0.get("glob")
	_fx_on_show = true
	_fx_armed = true
	_fx_fired = 0
	_fx_part.visibility_changed.connect(_on_fire_part_changed)
	var reveal_context := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 28, 0, true, true)
	a.set("running", true)
	a.set("flight", reveal_context.flight_id)
	var reveal_fired := bool(pool.call("try_begin_warning", a, reveal_context.flight_id)) \
		and bool(pool.call("launch", a, body_point, spawn_point, hero.global_position, spec, reveal_context))
	_fx_part.visibility_changed.disconnect(_on_fire_part_changed)
	a.set("running", false)
	var trail0: Sprite3D = slot0.get("trail")
	var shadow0: Sprite3D = slot0.get("shadow")
	check(_fx_fired == 1 and not reveal_fired and not bool(slot0.get("active")) and int(pool.get("launched")) == launched_before,
		"a clear inside the ball's reveal: refused, not counted as launched")
	check(not slot0.visible and not (_fx_part as Sprite3D).visible and not trail0.visible and not shadow0.visible,
		"the cleared slot's ball, trail and shadow stay hidden (no resurrection)")
	_fx_pool = null
	_fx_part = null
	var control := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 29, 0, true, true)
	a.set("running", true)
	a.set("flight", control.flight_id)
	check(bool(pool.call("try_begin_warning", a, control.flight_id))
		and bool(pool.call("launch", a, body_point, spawn_point, hero.global_position + Vector3(0.0, 0.0, 4.0), spec, control))
		and int(pool.get("launched")) == launched_before + 1, "positive control: without a listener the same launch flies")
	a.set("running", false)
	# GENUINE STALE CALLER (kept separate from the staging above): the holder
	# already runs a NEWER warning; a caller with an OLDER frozen context is
	# refused before any hide and leaves the newer reservation and art intact.
	var older := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 30, 0, true, true)
	var newest := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 31, 0, true, true)
	a.set("running", true)
	a.set("flight", newest.flight_id)
	check(bool(pool.call("try_begin_warning", a, newest.flight_id))
		and bool(pool.call("show_warning", a, newest.flight_id, a.global_position + Vector3.UP, aim,
			hero.global_position, 0.3, 0.45)), "a newer warning is held and shown")
	var stale_launch_before := int(pool.get("stale_launches"))
	var launched_mid := int(pool.get("launched"))
	check(not bool(pool.call("launch", a, body_point, spawn_point, hero.global_position + Vector3(0.0, 0.0, 4.0), spec, older))
		and int(pool.get("stale_launches")) == stale_launch_before + 1 and int(pool.get("launched")) == launched_mid,
		"a stale caller (older frozen context) is refused")
	check(bool(pool.call("holds_warning", a)) and pool.call("warning_parts_of", a) == [true, true, true],
		"the newer warning keeps its reservation and its shown art")
	check(bool(pool.call("launch", a, body_point, spawn_point, hero.global_position + Vector3(0.0, 0.0, 4.0), spec, newest))
		and int(pool.get("launched")) == launched_mid + 1, "the newer flight's own caller still fires")
	a.set("running", false)
	pool.call("clear_for_travel")
	# RELEASE-HIDE REUSE REGRESSION: pool.release -> deactivate hides the
	# ball; that synchronous HIDE listener reserves and launches a NEWER flight
	# into the now-free SAME slot through the public API. The old release's
	# tail must not hide the newer flight's glob / trail / shadow.
	var first := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 32, 0, true, true)
	a.set("running", true)
	a.set("flight", first.flight_id)
	check(bool(pool.call("try_begin_warning", a, first.flight_id))
		and bool(pool.call("launch", a, body_point, spawn_point, hero.global_position + Vector3(0.0, 0.0, 4.0), spec, first)),
		"a ball to be released flies")
	a.set("running", false)
	var ball: Node3D = null
	for candidate: Node3D in (pool.get("slots") as Array):
		if bool(candidate.get("active")) and candidate.get("context") == first:
			ball = candidate
	check(ball != null, "the released ball's slot is found by its frozen context")
	if ball != null:
		var old_generation := int(ball.get("generation"))
		_rh_pool = pool
		_rh_slot = ball
		_rh_holder = a
		_rh_body = body_point
		_rh_spawn = spawn_point
		_rh_spec = spec
		_rh_armed = true
		_rh_fired = 0
		_rh_launched = false
		_rh_flight = 0
		ball.visibility_changed.connect(_on_release_hide)
		pool.call("release", ball, &"wall", ball.global_position)
		ball.visibility_changed.disconnect(_on_release_hide)
		check(_rh_fired == 1 and _rh_launched, "inside the release's hide a NEWER flight launched into the freed slot")
		check(bool(ball.get("active")) and int(ball.get("generation")) == old_generation + 1
			and (ball.get("context") as AttackContext).flight_id == _rh_flight, "the same slot now carries the newer flight")
		var glob_r: Sprite3D = ball.get("glob")
		var trail_r: Sprite3D = ball.get("trail")
		var shadow_r: Sprite3D = ball.get("shadow")
		check(ball.visible and glob_r.visible and trail_r.visible and shadow_r.visible,
			"the old release's tail left the newer ball, trail and shadow shown")
		a.set("running", false)
		pool.call("clear_for_travel")
		check(not ball.visible and not glob_r.visible and not trail_r.visible and not shadow_r.visible
			and int(pool.call("active_count")) == 0, "clearing the newer flight still hides its own parts")
	_rh_pool = null
	_rh_slot = null
	a.set("flight", 11)
	# Budget: 6 flights; a warning reserves its flight.
	var launched := 0
	for index in range(6):
		if bool(pool.call("try_begin_warning", a, 30 + index)):
			var context := AttackContext.new(AttackContext.TEAM_ENEMY, a.get_instance_id(), 10 + index, 0, true, true)
			# A fixed point 4 m beside the player (5.2 m flat from the spawn, inside
			# max_distance 8 m; the line passes 2.5 m from the capsule): the six
			# balls are all in flight at once (no advance in between).
			if bool(pool.call("launch", a, body_point, spawn_point, hero.global_position + Vector3(0.0, 0.0, 4.0), spec,
					context)):
				launched += 1
	check(launched == 6 and int(pool.call("active_count")) == 6, "six flights fly at once")
	check(not bool(pool.call("try_begin_warning", c, 40)) and int(pool.get("pool_refused")) >= 1,
		"a seventh flight is refused at its WARNING (the reservation rule)")
	pool.call("clear_for_travel")
	check(int(pool.call("active_count")) == 0, "travel drops every flight")
	# Cancellation transaction: admission blocked inside a hide callback.
	a.set("running", true)
	b.set("running", true)
	a.set("flight", 51)
	b.set("flight", 52)
	pool.call("try_begin_warning", a, 51)
	pool.call("try_begin_warning", b, 52)
	pool.call("show_warning", a, 51, a.global_position + Vector3.UP, aim, hero.global_position, 0.2, 0.45)
	pool.call("show_warning", b, 52, b.global_position + Vector3.UP, aim, hero.global_position, 0.2, 0.45)
	var charge: Sprite3D = pool.call("warning_part", a, 0)
	charge.visibility_changed.connect(_on_part_hidden)
	_reentry_pool = pool
	_reentry_applicant = c
	_reentry_mode = "admit"
	_reentry_result = true
	_reentry_fired = 0
	var cancels_a := int(a.get("cancels"))
	pool.call("clear_for_travel")
	check(_reentry_fired == 1 and not _reentry_result and int(pool.get("admissions_blocked")) >= 1,
		"a hide listener inside the travel sweep can not re-occupy a set")
	check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0,
		"the sweep returns with every set free and hidden")
	check(int(a.get("cancels")) == cancels_a + 1 and int(b.get("cancels")) >= 1, "every holder was told at once")
	charge.visibility_changed.disconnect(_on_part_hidden)
	c.set("flight", 4242)
	check(bool(pool.call("try_begin_warning", c, 4242)), "positive control: the same applicant is admitted afterwards")
	pool.call("end_warning", c)
	# Stale sweep: a holder already running a NEWER flight is not cancelled.
	b.set("running", true)
	b.set("flight", 61)
	pool.call("try_begin_warning", b, 61)
	b.set("flight", 62)
	var cancels_b := int(b.get("cancels"))
	pool.call("clear_for_travel")
	check(int(b.get("cancels")) == cancels_b and int(pool.get("cancels_skipped_rearmed")) >= 1,
		"a stale sweep never cancels a newer warning")
	# Dead and queued holders.
	a.set("running", true)
	a.set("flight", 71)
	pool.call("try_begin_warning", a, 71)
	pool.call("show_warning", a, 71, a.global_position + Vector3.UP, aim, hero.global_position, 0.2, 0.45)
	a.set("is_dead", true)
	pool.call("prune_warnings")
	check(int(pool.call("held_set_count")) == 0 and int(pool.call("visible_warning_parts")) == 0, "a dead holder's set is pruned and hidden")
	var queued := _new_holder(Vector3(2.0, 0.0, 2.0))
	queued.set("flight", 81)
	queued.queue_free()
	check(not bool(pool.call("try_begin_warning", queued, 81)) and int(pool.get("queued_refused")) >= 1,
		"a holder queued for deletion is refused")
	# Nested close inside a hide listener: closed, everything hidden.
	var d := _new_holder(Vector3(0.0, 0.0, -4.0))
	d.set("flight", 91)
	pool.call("try_begin_warning", d, 91)
	pool.call("show_warning", d, 91, d.global_position + Vector3.UP, aim, hero.global_position, 0.2, 0.45)
	var hint: Sprite3D = pool.call("warning_part", d, 1)
	hint.visibility_changed.connect(_on_part_hidden)
	_reentry_mode = "close"
	_reentry_applicant = c
	pool.call("clear_for_travel")
	check(bool(pool.get("closed")) and int(pool.call("visible_warning_parts")) == 0 and int(pool.call("held_set_count")) == 0,
		"a close nested inside the sweep leaves the pool closed, nothing held or shown")
	hint.visibility_changed.disconnect(_on_part_hidden)
	check(not bool(pool.call("try_begin_warning", d, 92)) and int(pool.get("refused_after_close")) >= 1, "closed: refused")
	pool.call("close")
	check(int(pool.get("closes")) == 1, "close is idempotent")
	for node: Node in [poison, pool, a, b, c, d]:
		if is_instance_valid(node):
			node.queue_free()
	await physics_frame


# ---------------------------------------------------------------- sources --

func _code_lines(text: String, statement: String) -> int:
	var count := 0
	for line in text.split("\n"):
		if line.strip_edges() == statement:
			count += 1
	return count


func _strip_comments(text: String) -> String:
	# Drops every GDScript comment (from a '#' outside a string literal to the
	# end of its line); string literals are kept as written.
	var kept := PackedStringArray()
	for line in text.split("\n"):
		var quote := ""
		var cut := line.length()
		var index := 0
		while index < line.length():
			var character := line[index]
			if quote != "":
				if character == "\\":
					index += 1
				elif character == quote:
					quote = ""
			elif character == "\"" or character == "'":
				quote = character
			elif character == "#":
				cut = index
				break
			index += 1
		kept.append(line.substr(0, cut))
	return "\n".join(kept)


func _test_sources() -> void:
	var enemy := FileAccess.get_file_as_string("res://scripts/enemies/enemy.gd")
	check(_code_lines(enemy, "move_and_slide()") == 1, "enemy.gd keeps ONE move_and_slide (no second movement loop)")
	check(not enemy.contains("register_hit("), "enemy.gd never calls register_hit")
	check(enemy.contains("if frame != _flesh_frame:"), "the flesh clock advances at most once per physics frame")
	var start := enemy.find("# ----------------------------------------------------- walker flesh throw --")
	var stop := enemy.find("# ------------------------------------------------------- body collisions --")
	var flesh_text := enemy.substr(start, stop - start) if start >= 0 and stop > start else ""
	check(not flesh_text.is_empty(), "the flesh section exists")
	var clean := true
	for token in ["intersect_", "get_world_3d", "add_child", ".new()", "randf", "randi(", "PhysicsShapeQuery", "get_children"]:
		clean = clean and not flesh_text.replace("MeleeAttackContext.new(", "").replace("FleshBlockadeModel.new()", "") \
			.replace("MeleePhaseModel.new()", "").replace("FleshAIContextModel.new(", "").contains(token)
	check(clean, "the flesh section casts nothing, scans no group, creates no node, draws no RNG")
	check(flesh_text.contains("BODY.MAX_SLIDE_SCAN"), "contact reads are bounded by BODY.MAX_SLIDE_SCAN")
	for path: String in ["res://scripts/enemies/ai/unit_blockade.gd", "res://scripts/definitions/flesh_throw_attack.gd"]:
		# EXECUTABLE code only: the models' ownership comments legitimately NAME
		# move_and_slide / the actor adapter they are fed by.
		var text := _strip_comments(FileAccess.get_file_as_string(path))
		var pure := not text.is_empty() and not text.contains("func _physics_process") and not text.contains("move_and_slide")
		for token in ["get_tree", "GameAudio", "add_child", "get_world_3d", "intersect_", "randf", "randi(", "Node3D"]:
			pure = pure and not text.contains(token)
		check(pure, "%s: no tree, node, world query, autoload, RNG or physics step" % path.get_file())
	var art := FileAccess.get_file_as_string("res://scripts/presentation/walker_flesh_art.gd")
	var sheet := preload("res://assets/sprites/effects/enemy_hits.tres")
	check(not art.contains("GameAudio") and not art.contains("randf") and not art.contains("Image.create")
		and FleshArt.texture(&"glob") == sheet.regions[&"walker_flesh_glob"],
		"the flesh art is presentation only and references the authored enemy hit atlas")
	var combat := FileAccess.get_file_as_string("res://scripts/combat/combat_controller.gd")
	var advance := combat.substr(combat.find("func advance_hostile"), 500)
	check(advance.find("hostile.call(&\"advance\", delta)") >= 0 and advance.find("flesh_hostile.call(&\"advance\", delta)") >
		advance.find("hostile.call(&\"advance\", delta)"), "advance_hostile steps the poison pool, then the flesh pool")
	check(combat.contains("func judge_flesh_hit") and combat.substr(combat.find("func judge_flesh_hit"), 700).contains("return _try_contact_hit(source)"),
		"flesh balls reach the ONE existing judge with the ball as source")
	var setup_text := combat.substr(combat.find("flesh_hostile = HostileProjectilesScript.new()"), 600)
	check(setup_text.find("configure_pool") >= 0 and setup_text.find("configure_pool") < setup_text.find("\"setup\""),
		"the flesh pool is configured BEFORE its setup")
	var arena := FileAccess.get_file_as_string("res://scripts/run/arena.gd")
	var physics_at := arena.find("func _physics_process")
	var passives_at := arena.find("passives.call(\"advance\", delta)", physics_at)
	var hostile_at := arena.find("combat.advance_hostile(delta)", physics_at)
	var cures_at := arena.find("cures.collect_touching()", physics_at)
	check(cures_at > physics_at and passives_at > cures_at and hostile_at > passives_at,
		"Arena: cures first, then the passive shields, then both projectile pools")
	var pool_text := FileAccess.get_file_as_string(POOL_SCRIPT)
	check(not pool_text.contains("hazard_requested") and not pool_text.contains("request_hazard") and not pool_text.contains("take_hit"),
		"no projectile path requests a hazard or damages an enemy (no puddle, no splash)")
	check(_code_lines(pool_text, "func resolve_segment(spit: Node3D, from: Vector3, to: Vector3, f0: float = 0.0, f1: float = 1.0) -> bool:") == 1,
		"ONE resolve loop shared by both pools (nothing copied)")
	var bloated := load(BLOATED) as EnemyDefinition
	var spit: Resource = bloated.spit_attack
	check(near(float(spit.get("warning_seconds")), 0.9) and near(float(spit.get("cooldown_seconds")), 7.0)
		and near(float(spit.get("launch_angle_degrees")), 35.0) and near(float(spit.get("speed")), 6.0)
		and near(float(spit.get("min_range")), 3.0) and near(float(spit.get("max_range")), 7.0), "Bloated spit tuning unchanged")
	# The REAL RangeBand fields (scripts/definitions/range_band.gd): the Bloated
	# spacing 4.2 .. 5.8 m with 0.3 m hysteresis stays exactly as shipped.
	var band: Resource = bloated.range_band
	check(band != null and near(float(band.get("preferred_min")), 4.2, 0.001) and near(float(band.get("preferred_max")), 5.8, 0.001)
		and near(float(band.get("hysteresis")), 0.3, 0.001), "the Bloated range band is untouched: 4.2 .. 5.8 m, hysteresis 0.3")
	var comment_probe := _strip_comments("var a := 1 # move_and_slide\nvar b := \"#keep\" # drop")
	check(comment_probe == "var a := 1 \nvar b := \"#keep\" ", "the comment stripper drops comments only (strings kept)")


# ---------------------------------------------------------------- sandbox --

func _build_sandbox() -> void:
	sandbox = Node3D.new()
	sandbox.name = "ZombieFleshCoreSandbox"
	root.add_child(sandbox)
	sandbox.global_position = Vector3(7000.0, 0.0, 7000.0)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	shape.shape = box
	floor_body.add_child(shape)
	sandbox.add_child(floor_body)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	hero = CharacterBody3D.new()
	hero.name = "StandInPlayer"
	hero.collision_layer = 2
	hero.collision_mask = 0
	var hero_shape := CollisionShape3D.new()
	# The pool reads the player's capsule from a child named CollisionShape3D.
	hero_shape.name = "CollisionShape3D"
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.45
	capsule.height = 1.8
	hero_shape.shape = capsule
	hero_shape.position = Vector3(0.0, 0.9, 0.0)
	hero.add_child(hero_shape)
	sandbox.add_child(hero)
	hero.position = Vector3.ZERO


func _spawn(path: String, offset: Vector3, pool: Node, with_player: bool = true) -> CharacterBody3D:
	var body := (load(ENEMY_SCENE) as PackedScene).instantiate() as CharacterBody3D
	body.set("definition", load(path))
	if with_player:
		body.set("player", hero)
	if pool != null:
		body.call("bind_flesh_projectiles", pool)
	sandbox.add_child(body)
	body.global_position = hero.global_position + offset
	return body


func _park_wall(axis: Vector3, distance: float) -> Array[CharacterBody3D]:
	# FIXTURE STAGING: five real Tank bodies with NO player reference (their
	# physics step returns before moving): solid, alive, crowd-blocking units.
	var side := Vector3(-axis.z, 0.0, axis.x)
	var result: Array[CharacterBody3D] = []
	for index in range(5):
		result.append(_spawn(TANK, axis * distance + side * (1.4 * float(index - 2)), null, false))
	return result


func _step(pool: Node, count: int) -> void:
	# Real physics steps; the pool is driven like the Arena does (after the step start).
	for index in range(count):
		await physics_frame
		if pool != null and is_instance_valid(pool):
			pool.call("advance", DT)


func _clear(nodes: Array) -> void:
	for node: Variant in nodes:
		if node is Node and is_instance_valid(node):
			(node as Node).queue_free()
	await physics_frame
	await physics_frame


func _snap(body: Node) -> Dictionary:
	return body.call("flesh_snapshot") if is_instance_valid(body) else {}


func _phase(body: Node) -> int:
	return int(_snap(body).get("phase", -1))


func _flat_speed(body: Node3D) -> float:
	var value: Vector3 = body.get("velocity")
	return Vector2(value.x, value.z).length()


func _test_sandbox() -> void:
	var axis := Vector3(1.0, 0.0, 0.0)
	# 1. POSITIVE: a real unit jam -> warning -> real ball -> judge.
	var flow := RunFlow.new()
	var pool := _new_pool(flow, true)
	var wall := _park_wall(axis, 3.4)
	var walker := _spawn(WALKER, axis * 4.7, pool)
	walker.set("flesh_screen_override", 1)
	await _step(pool, 2)
	check(bool(walker.call("uses_flesh_throw")) and int(_snap(walker)["service"]) == 1, "bound to a LIVE flesh pool")
	var started := false
	var steps_taken := 0
	for index in range(360):
		await _step(pool, 1)
		steps_taken += 1
		if _phase(walker) == P_WINDUP:
			started = true
			break
	var snap := _snap(walker)
	var blockade: Dictionary = snap.get("blockade", {})
	check(started, "a real unit jam started a warning (%d steps)" % steps_taken)
	check(int(snap["contact_reads"]) > 0 and int(blockade.get("accepted", 0)) > 0, "fresh REAL slide contacts built the evidence")
	check(float(blockade.get("max_blocked_seconds", 0.0)) >= 1.5 - EPS, "at least 1.5 s of blockade before the start")
	check(float(snap["age"]) >= 2.0 - EPS and float(snap["visible_time"]) >= 0.75 - EPS, "age >= 2 s and visible >= 0.75 s")
	check(int(walker.get("crowd_rests_started")) > 0 and int(blockade.get("bridged", 0)) > 0,
		"the jammed Walker really rested and the rest gaps were bridged (rest stays enabled)")
	var target: Vector3 = walker.call("flesh_target")
	check(target.is_finite() and Vector2(target.x - hero.global_position.x, target.z - hero.global_position.z).length() < 0.01,
		"the target is the player's ground point at the start")
	check(pool.call("warning_parts_of", walker) == [true, true, true] and int(snap["warning_cues"]) == 1,
		"the pooled warning shows (charge, hint, marker); ONE warning cue")
	check(int(pool.call("held_set_count")) == 1 and int(pool.call("reserved_count")) == 1, "one warning slot reserves one flight")
	var hit_material: StandardMaterial3D = walker.get("hit_material")
	check(hit_material != null and hit_material.emission_enabled, "the windup glows (telegraph)")
	hero.global_position += Vector3(0.0, 0.0, 0.6)
	var still := true
	var none := true
	var windup_steps := 0
	while _phase(walker) == P_WINDUP and windup_steps < 80:
		await _step(pool, 1)
		windup_steps += 1
		if _phase(walker) == P_WINDUP:
			still = still and _flat_speed(walker) < 0.05
			none = none and int(walker.call("_terrain_kind_now")) == KIND_NONE
	check(still and none, "no voluntary motion and KIND_NONE steering during the windup")
	check(windup_steps >= 38 and windup_steps <= 41, "the warning lasted 0.65 s (%d steps)" % windup_steps)
	snap = _snap(walker)
	check(int(snap["launches"]) == 1 and int(snap["fire_cues"]) == 1 and _phase(walker) == P_COOLDOWN,
		"ONE launch, ONE fire cue, then the 8 s cooldown")
	var records: Array = pool.call("projectile_records")
	check(records.size() == 1 and int(records[0]["source"]) == walker.get_instance_id(), "a real flesh ball flies")
	var landing: Vector3 = records[0]["target"] if not records.is_empty() else Vector3.INF
	check(Vector2(landing.x - target.x, landing.z - target.z).length() < 0.01, "the lob lands on the FIXED target (the player moved away)")
	check(pool.call("warning_parts_of", walker) == [false, false, false] and int(pool.call("held_set_count")) == 0,
		"the warning art is released at the launch")
	_judged.clear()
	await _step(pool, 70)
	check(int(pool.call("active_count")) == 0 and int(pool.get("launched")) == 1, "the ball resolved (consumed once)")
	await _step(pool, 120)
	check(int(_snap(walker)["starts"]) == 1, "no second warning during the cooldown although still jammed")
	await _clear([walker, pool] + wall)
	# 2. FREE CHASE: no blocker, no evidence, no throw.
	pool = _new_pool(RunFlow.new(), true)
	var free := _spawn(WALKER, axis * -6.0, pool)
	free.set("flesh_screen_override", 1)
	await _step(pool, 240)
	snap = _snap(free)
	check(int(snap["starts"]) == 0 and float((snap["blockade"] as Dictionary).get("max_blocked_seconds", 9.0)) < 0.2,
		"free chase for 4 s: no evidence, no throw")
	check(int((snap["blockade"] as Dictionary)["reasons"]["free"]) >= 0 and int(snap["samples"]) > 0, "the free steps were sampled")
	await _clear([free, pool])
	# 3. A WALL (scenery) jam: world contacts never count.
	pool = _new_pool(RunFlow.new(), true)
	var static_wall := StaticBody3D.new()
	static_wall.collision_layer = 1
	static_wall.collision_mask = 0
	var wall_shape := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(0.4, 3.0, 12.0)
	wall_shape.shape = wall_box
	static_wall.add_child(wall_shape)
	sandbox.add_child(static_wall)
	# STAGING: the wall stands IN the sandbox, 3.4 m from the player along the
	# axis (its 12 m face spans the Walker's whole approach), between both.
	static_wall.global_position = hero.global_position + axis * 3.4 + Vector3(0.0, 1.5, 0.0)
	var walled := _spawn(WALKER, axis * 4.6, pool)
	walled.set("flesh_screen_override", 1)
	# POSITIVE CONTROL: the wall really obstructs the chase (the Walker presses
	# its face: on a wall, its centre held beyond the face + body radius), so
	# the no-throw result below is not vacuous.
	var pressed := 0
	var face := 3.4 + wall_box.size.x * 0.5
	for index in range(240):
		await _step(pool, 1)
		var offset := (walled.global_position - hero.global_position).dot(axis)
		if walled.is_on_wall() and offset > face and offset < face + 0.8:
			pressed += 1
	check(pressed > 0, "the staged wall physically stopped the Walker against its face (%d steps)" % pressed)
	snap = _snap(walled)
	check(int(snap["starts"]) == 0 and int((snap["blockade"] as Dictionary).get("accepted", 1)) == 0,
		"a Walker stopped by a WALL never collects unit evidence and never throws")
	await _clear([walled, pool, static_wall])
	# 4. NEVER BOUND: the same jam, nothing sampled or started; the old chase.
	wall = _park_wall(axis, 3.4)
	var bare := _spawn(WALKER, axis * 4.7, null)
	bare.set("flesh_screen_override", 1)
	await _step(null, 10)
	var gap := hero.global_position - bare.global_position
	gap.y = 0.0
	var expected := gap.normalized() * float(bare.call("pursuit_speed"))
	var actual: Vector3 = bare.get("velocity")
	check(Vector3(actual.x, 0.0, actual.z).distance_to(expected) < 0.01 or int(bare.get("crowd_rests_started")) > 0,
		"never bound: the inherited chase (or its unchanged crowd rest)")
	await _step(null, 240)
	snap = _snap(bare)
	check(not bool(snap["bound"]) and int(snap["samples"]) == 0 and int(snap["starts"]) == 0 and int(snap["advances"]) == 0,
		"never bound: no sample, no clock, no throw (data module alone does nothing)")
	# CHANGED CONTRACT (body contact never hurts):
	# OLD a never-bound actor kept the legacy contact infection; NEW no body harms.
	check(not bool(bare.call("infects_on_contact")) and bare.call("current_player_attack") == null,
		"never bound: its plain body contact is harmless (no legacy contact rule)")
	await _clear([bare] + wall)
	# 5. NOT LIVE: closed / paused / modal / freed, idle jam and committed windup.
	for mode: String in ["closed", "paused", "modal", "freed"]:
		await _nonlive(mode, axis)


func _make_nonlive(mode: String, holder: Array) -> void:
	var flow := holder[0] as RunFlow
	if mode == "closed":
		(holder[1] as Node).call("close")
	elif mode == "paused":
		check(flow.request(RunFlow.State.PAUSED) and not flow.is_playing(), "paused: RunFlow left PLAYING (tree not paused)")
	elif mode == "modal":
		check(flow.request(RunFlow.State.UPGRADE) and not flow.is_playing(), "modal: RunFlow in UPGRADE (a choice)")
	else:
		(holder[1] as Node).free()


func _nonlive(mode: String, axis: Vector3) -> void:
	# [RunFlow, pool] in an untyped Array: a freed pool is never re-bound to a typed variable.
	var holder: Array = [RunFlow.new(), null]
	holder[1] = _new_pool(holder[0] as RunFlow, true)
	var wall := _park_wall(axis, 3.4)
	var walker := _spawn(WALKER, axis * 4.7, holder[1] as Node)
	walker.set("flesh_screen_override", 1)
	# Idle jam with evidence, then non-live: the evidence is dropped, nothing moves or starts.
	for index in range(60):
		await _step(holder[1] as Node, 1)
	var had := float(_snap(walker)["blocked_active_seconds"])
	_make_nonlive(mode, holder)
	var spot := walker.global_position
	var still := true
	for index in range(60):
		await physics_frame
		still = still and _flat_speed(walker) < 0.01 and int(walker.call("_terrain_kind_now")) == KIND_NONE
	var snap := _snap(walker)
	check(had > 0.2 and float(snap["blocked_active_seconds"]) == 0.0, "%s: evidence (%.2f s) dropped, never grows" % [mode, had])
	check(still and Vector2(walker.global_position.x - spot.x, walker.global_position.z - spot.z).length() < 0.02,
		"%s: no voluntary motion, steering NONE" % mode)
	check(int(snap["starts"]) == 0 and int(snap["service"]) == (3 if mode == "closed" or mode == "freed" else 2),
		"%s: no start; service state %d" % [mode, int(snap["service"])])
	var knock_from := walker.global_position
	walker.call("apply_knockback", Vector3(0.0, 0.0, 1.0), 8.0)
	for index in range(8):
		await physics_frame
	check(Vector2(walker.global_position.x - knock_from.x, walker.global_position.z - knock_from.z).length() > 0.1,
		"%s: a real knockback still moves the body" % mode)
	await _clear([walker] + wall)
	if is_instance_valid(holder[1]):
		(holder[1] as Node).queue_free()
	await physics_frame
	# A committed windup: FROZEN holds it, CLOSED / FREED cancel it (no launch).
	holder = [RunFlow.new(), null]
	holder[1] = _new_pool(holder[0] as RunFlow, true)
	wall = _park_wall(axis, 3.4)
	walker = _spawn(WALKER, axis * 4.7, holder[1] as Node)
	walker.set("flesh_screen_override", 1)
	var started := false
	for index in range(360):
		await _step(holder[1] as Node, 1)
		if _phase(walker) == P_WINDUP:
			started = true
			break
	check(started, "%s: LIVE control: a real windup started" % mode)
	if started:
		var left := float((walker.get("flesh_phase") as RefCounted).call("windup_left"))
		_make_nonlive(mode, holder)
		for index in range(40):
			await physics_frame
		snap = _snap(walker)
		if mode == "paused" or mode == "modal":
			check(_phase(walker) == P_WINDUP and near(float((walker.get("flesh_phase") as RefCounted).call("windup_left")), left),
				"%s: FROZEN holds the windup (no clock, no catch-up)" % mode)
		else:
			check(_phase(walker) == P_COOLDOWN and int(snap["cancels"]) == 1, "%s: the windup is cancelled at once" % mode)
		check(int(snap["launches"]) == 0, "%s: nothing was thrown" % mode)
	await _clear([walker] + wall)
	if is_instance_valid(holder[1]):
		(holder[1] as Node).queue_free()
	await physics_frame
