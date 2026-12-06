class_name IdentityEncounterDefinition
extends Resource

# ---------------------------------------------------------------------------
# IdentityEncounterDefinition: data of ONE optional identity encounter (one
# place, one choice, two identity ROUTES), for example the Abandoned Caravan
# (data/encounters/forgotten_shelter.tres; the stable id, milestone and file
# name keep the historical "forgotten_shelter" for migration safety). Read by
# IdentityEncounter (scripts/challenges/identity_encounter.gd) through
# sanitized(); never written at runtime.
#
# IDENTITY
# The run's ACTUAL identity decides the presentation and the route:
# MutationState.is_human() is true until a mutation is really chosen. Human
# sees human_* texts and walks the DEFEND route, a mutated survivor sees
# mutated_* texts and walks the TRAIL route. hint_rank > 0 adds the *_hint
# line when the Insight rank is at least that high (flavour only; the
# encounter never requires Insight).
#
# APPEARANCE (one seeded roll per run, see IdentityEncounter)
# appear_chance decides whether the place exists this run; the time is drawn
# from [appear_min_seconds, appear_max_seconds] of ACTIVE play. It is placed
# place_min_distance..place_max_distance from the player and at least
# keep_clear_radius from portals, boss markers, the oasis, Insight sites and
# chests.
#
# ROUTES (Abandoned Caravan patch; every value is clamped by sanitized())
#   DEFEND (Human, "The Last Light")
#     defend_seconds        credited ACTIVE seconds inside the circle (5..120)
#     defend_radius         circle radius in metres (2..6)
#     defend_offset         circle centre distance from the site centre, on
#                           the lantern side, so the wreck never blocks the
#                           objective centre (2..6; the default wreck is
#                           1.7 m deep)
#     defend_wave_counts    enemies per wave (each 0..MAX_WAVE_ENEMIES, at
#                           most MAX_WAVES waves, at least one enemy in total)
#     defend_wave_at        credited seconds at which each wave starts
#                           (parallel to the counts; clamped to 0..defend_seconds;
#                           a missing entry means 0)
#     defend_enemy_id       file id under data/enemies (ordinary, not a boss)
#   TRAIL (Mutated, "The Returning Trail")
#     trail_points          waypoints (1..MAX_TRAIL_POINTS)
#     trail_step_min/max    metres between consecutive points (3..10)
#     trail_interact_radius Interact reach of a waypoint (1..3)
#     ambush_count          enemies of the ambush at the last point (1..MAX_WAVE_ENEMIES)
#     ambush_enemy_id       file id under data/enemies (ordinary, not a boss)
#   SHARED
#     spawn_ring_min/max    telegraphed spawn ring around the objective
#                           centre (3..14 / min..16)
#     spawn_player_clearance  minimum metres from the player (2..8)
#     telegraph_seconds     warning before each spawn (0.2..3)
#     chest_levels/cures    the completion chest (1 / 1 shipped; 0..2 each,
#                           at least one of them)
# An invalid route (no enemy at all, an unloadable or boss enemy id) makes
# is_valid() / route_problem() fail: the encounter then never appears and
# never pays anything (see IdentityEncounter CONFIGURATION).
#
# TEXT
# Every player-facing field is an English SOURCE message in en/de/pl.po.
# ---------------------------------------------------------------------------

const ENEMY_PATH := "res://data/enemies/%s.tres"
const MAX_WAVES := 4
const MAX_WAVE_ENEMIES := 16
const MAX_TRAIL_POINTS := 5

# Stable content id (debug, snapshots); never shown.
@export var id: StringName = &"identity_encounter"
@export var display_name: String = ""
# Progression milestone committed after a verified route completion; must be
# listed in ProgressMetrics.MILESTONES with a subject ("human" / "mutated").
@export var milestone_id: StringName = &""
# Optional replacement visual for the site (a cosmetic Node3D scene; final
# art). Empty = the procedural placeholder (scripts/challenges/caravan_wreck.gd).
# A scene may provide the CaravanWreck API (lantern, obstacle); otherwise
# the encounter uses it as pure decoration.
@export var site_scene: PackedScene

@export_group("Appearance")
@export_range(0.0, 1.0, 0.01) var appear_chance: float = 0.6
@export var appear_min_seconds: float = 70.0
@export var appear_max_seconds: float = 200.0
@export var place_min_distance: float = 11.0
@export var place_max_distance: float = 15.0
@export var keep_clear_radius: float = 7.0
@export var interact_radius: float = 3.0
@export_range(0, 3) var hint_rank: int = 1

@export_group("Human")
@export var human_text: String = ""
@export var human_hint: String = ""
@export var human_accept: String = ""
@export var human_task: String = ""
@export var human_blessing: BlessingDefinition

@export_group("Mutated")
@export var mutated_text: String = ""
@export var mutated_hint: String = ""
@export var mutated_accept: String = ""
@export var mutated_task: String = ""
@export var mutated_blessing: BlessingDefinition

@export_group("Shared texts")
@export var leave_title: String = ""
@export var leave_text: String = ""
@export var reveal_notice: String = ""

@export_group("Defend route (Human)")
@export var defend_seconds: float = 20.0
@export var defend_radius: float = 3.2
@export var defend_offset: float = 2.9
@export var defend_wave_counts: PackedInt32Array = PackedInt32Array([6, 8])
@export var defend_wave_at: PackedFloat32Array = PackedFloat32Array([0.0, 10.0])
@export var defend_enemy_id: String = "walker"

@export_group("Trail route (Mutated)")
@export var trail_points: int = 3
@export var trail_step_min: float = 5.0
@export var trail_step_max: float = 6.5
@export var trail_interact_radius: float = 2.2
@export var ambush_count: int = 10
@export var ambush_enemy_id: String = "runner"

@export_group("Spawns and chest")
@export var spawn_ring_min: float = 6.5
@export var spawn_ring_max: float = 9.0
@export var spawn_player_clearance: float = 4.0
@export var telegraph_seconds: float = 0.9
@export var chest_levels: int = 1
@export var chest_cures: int = 1

const HARD_MIN_APPEAR_SECONDS := 0.0
const HARD_MAX_APPEAR_SECONDS := 3600.0
const HARD_MAX_PLACE_DISTANCE := 30.0


func sanitized() -> IdentityEncounterDefinition:
	# A clamped COPY; the shared resource stays read-only. Blessings are
	# shared read-only definitions (BlessingState sanitizes them itself).
	var copy := IdentityEncounterDefinition.new()
	copy.id = id if id != &"" else &"identity_encounter"
	copy.display_name = display_name
	copy.milestone_id = milestone_id
	copy.site_scene = site_scene
	copy.appear_chance = clampf(appear_chance, 0.0, 1.0) if is_finite(appear_chance) else 0.0
	copy.appear_min_seconds = _finite_clamp(appear_min_seconds, HARD_MIN_APPEAR_SECONDS, HARD_MAX_APPEAR_SECONDS, 70.0)
	copy.appear_max_seconds = _finite_clamp(appear_max_seconds, copy.appear_min_seconds, HARD_MAX_APPEAR_SECONDS,
		copy.appear_min_seconds)
	copy.place_min_distance = _finite_clamp(place_min_distance, 4.0, HARD_MAX_PLACE_DISTANCE, 11.0)
	copy.place_max_distance = _finite_clamp(place_max_distance, copy.place_min_distance, HARD_MAX_PLACE_DISTANCE,
		copy.place_min_distance)
	copy.keep_clear_radius = _finite_clamp(keep_clear_radius, 0.0, 20.0, 7.0)
	copy.interact_radius = _finite_clamp(interact_radius, 1.0, 5.0, 3.0)
	copy.hint_rank = clampi(hint_rank, 0, 3)
	copy.human_text = human_text
	copy.human_hint = human_hint
	copy.human_accept = human_accept
	copy.human_task = human_task
	copy.human_blessing = human_blessing
	copy.mutated_text = mutated_text
	copy.mutated_hint = mutated_hint
	copy.mutated_accept = mutated_accept
	copy.mutated_task = mutated_task
	copy.mutated_blessing = mutated_blessing
	copy.leave_title = leave_title
	copy.leave_text = leave_text
	copy.reveal_notice = reveal_notice
	copy.defend_seconds = _finite_clamp(defend_seconds, 5.0, 120.0, 20.0)
	copy.defend_radius = _finite_clamp(defend_radius, 2.0, 6.0, 3.2)
	copy.defend_offset = _finite_clamp(defend_offset, 2.0, 6.0, 2.9)
	var counts := PackedInt32Array()
	var times := PackedFloat32Array()
	for index in range(mini(defend_wave_counts.size(), MAX_WAVES)):
		counts.append(clampi(defend_wave_counts[index], 0, MAX_WAVE_ENEMIES))
		var at := float(defend_wave_at[index]) if index < defend_wave_at.size() else 0.0
		times.append(_finite_clamp(at, 0.0, copy.defend_seconds, 0.0))
	copy.defend_wave_counts = counts
	copy.defend_wave_at = times
	copy.defend_enemy_id = defend_enemy_id.strip_edges()
	copy.trail_points = clampi(trail_points, 1, MAX_TRAIL_POINTS)
	copy.trail_step_min = _finite_clamp(trail_step_min, 3.0, 10.0, 5.0)
	copy.trail_step_max = _finite_clamp(trail_step_max, copy.trail_step_min, 10.0, copy.trail_step_min)
	copy.trail_interact_radius = _finite_clamp(trail_interact_radius, 1.0, 3.0, 2.2)
	copy.ambush_count = clampi(ambush_count, 1, MAX_WAVE_ENEMIES)
	copy.ambush_enemy_id = ambush_enemy_id.strip_edges()
	copy.spawn_ring_min = _finite_clamp(spawn_ring_min, 3.0, 14.0, 6.5)
	copy.spawn_ring_max = _finite_clamp(spawn_ring_max, copy.spawn_ring_min, 16.0, copy.spawn_ring_min)
	copy.spawn_player_clearance = _finite_clamp(spawn_player_clearance, 2.0, 8.0, 4.0)
	copy.telegraph_seconds = _finite_clamp(telegraph_seconds, 0.2, 3.0, 0.9)
	copy.chest_levels = clampi(chest_levels, 0, 2)
	copy.chest_cures = clampi(chest_cures, 0, 2)
	return copy


func is_valid() -> bool:
	# Both identities need a reward with a real effect and a playable route;
	# otherwise the encounter never appears (it never pays half a reward).
	if human_blessing == null or mutated_blessing == null:
		return false
	if not human_blessing.sanitized().has_effect() or not mutated_blessing.sanitized().has_effect():
		return false
	return route_problem().is_empty()


func route_problem() -> String:
	# Developer-facing reason (English, debug snapshot only) or "" when both
	# routes can be played. Call it on a sanitized copy for clamped values.
	var total := 0
	for count in defend_wave_counts:
		total += maxi(0, count)
	if total <= 0:
		return "The defend route needs at least one enemy."
	if ambush_count <= 0:
		return "The trail route needs at least one ambush enemy."
	if chest_levels <= 0 and chest_cures <= 0:
		return "The completion chest needs a level or a Cure."
	for enemy_id: String in [defend_enemy_id, ambush_enemy_id]:
		var problem := enemy_problem(enemy_id)
		if not problem.is_empty():
			return problem
	return ""


static func enemy_problem(enemy_id: String) -> String:
	if enemy_id.is_empty() or not enemy_id.is_valid_filename() or enemy_id.contains("."):
		return "Invalid enemy file id: %s" % enemy_id
	var path := ENEMY_PATH % enemy_id
	if not ResourceLoader.exists(path):
		return "Missing enemy definition: %s" % path
	var resource: Resource = load(path)
	if not (resource is EnemyDefinition):
		return "Not an EnemyDefinition: %s" % path
	if (resource as EnemyDefinition).is_boss:
		return "A boss cannot join an identity route: %s" % path
	return ""


func blessing_for(identity: StringName) -> BlessingDefinition:
	return human_blessing if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_blessing


func text_for(identity: StringName) -> String:
	return human_text if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_text


func hint_for(identity: StringName) -> String:
	return human_hint if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_hint


func accept_for(identity: StringName) -> String:
	return human_accept if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_accept


func task_for(identity: StringName) -> String:
	return human_task if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_task


func player_texts() -> PackedStringArray:
	# Every player-facing source message (catalog coverage checks).
	var texts := PackedStringArray()
	for value in [display_name, human_text, human_hint, human_accept, human_task, mutated_text, mutated_hint,
			mutated_accept, mutated_task, leave_title, leave_text, reveal_notice]:
		if not String(value).is_empty():
			texts.append(String(value))
	return texts


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
