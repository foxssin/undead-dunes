extends RefCounted

# ---------------------------------------------------------------------------
# ChargeImpacts: the SWEPT CONTACT GEOMETRY, the bounded ENEMY BROADPHASE and
# the once-per-attack TARGET LEDGER of ONE charging attacker (docs/ARCHITECTURE.md
# "Charge tracking"). Preloaded by path (never a global class);
# one lazily created instance per Jackal / charging boss, reused for every
# attack of that attacker. It selects and records; it never deals damage,
# never shoves and never judges the player (the owner does, through the ONE
# player judge and the receivers' own rules).
#
# SWEEP = THE ACTUAL DISPLACEMENT OF ONE STEP
#   The owner records its position BEFORE move_and_slide (from) and calls the
#   sweep AFTER it (to): the segment is the body's REAL, wall-clipped, curved
#   path of this step, never the original straight warning or the intended
#   motion through a wall. A curved charge is a chain of such segments.
#   PLAYER  relative_sweep(): the earliest time t in [0, 1] at which the
#           attacker centre and the player centre, BOTH moving linearly over
#           the step (the player's position at the previous attacker step ->
#           now), come within `reach` (attacker contact radius + the player's
#           capsule radius) on the ground plane. No tunnelling at any rate:
#           the whole relative motion of the step is tested. Then the height
#           gap and ONE world ray between the two centres at time t (scenery
#           blocks; nothing is hit behind a wall).
#   ENEMIES sweep_enemies(): horizontal capsule queries along the segment on
#           the enemy hit layer (EffectQueries.enemies_along, the physics
#           broadphase: never a scan of every enemy) with radius = the
#           attacker's contact radius, so a target's own capsule overlaps it
#           exactly when its axis lies within contact radius + its body radius
#           of the segment. Each candidate is then checked exactly in the
#           plane (segment distance <= contact radius + body radius), for
#           eligibility and by ONE world ray from the segment's closest point.
#           Targets are returned in this step's path order. Target positions
#           are their current positions at the attacker's post-move time
#           (documented sampling; targets move far less per step than any
#           contact reach).
#
# SAME-STEP COVERAGE (truthful, bounded, nothing carried over: a deferred judgement could debit a target that already left the path)
#   Every candidate of a step is judged COMPLETELY in that same physics step
#   against that step's actual swept segment: exact planar reach, per-target
#   eligibility (alive, present, not a boss, same level) and ONE current world
#   ray. Only such fully accepted facts are ledgered and returned; the owner
#   applies the batch immediately (enemy.gd _apply_charge_impacts, with its
#   per-target owner / run / flight re-checks). There is NO pending queue, no
#   cross-step catch-up and no natural-end drain: a target that was not
#   accepted in the step that swept it is simply not hit by that step; it can
#   only be hit if a LATER actual segment of the same charge sweeps it again
#   (and passes the same full judgement then). A target leaving the path, a
#   blocked line, a cancel (close()) or the end of the charge therefore never
#   produces a later debit.
#   EXCLUSION   every body this attack can no longer admit in a NEW way is
#               excluded from the shape query by RID: the attacker itself,
#               every ledgered target and every boss met in this attack
#               (bosses are immune for good). A page therefore only ever holds
#               bodies that still need a decision, so admitted bodies can never
#               starve later victims of page capacity.
#   PAGING      at most MAX_PAGES_PER_STEP queries of MAX_RESULTS_PER_PAGE per
#               step (a FULL page is followed by the next page, additionally
#               excluding every body already seen in this step):
#               MAX_CANDIDATES_PER_STEP (256) candidate slots per step, at
#               least the authored 240 live cap (COVERED_LIVE_CAP).
#   RAY BUDGET  MAX_SIGHT_RAYS_PER_STEP == MAX_TARGETS_PER_STEP ==
#               MAX_CANDIDATES_PER_STEP: every candidate costs at most ONE ray
#               and ONE admission, so a step can judge every candidate it can
#               see - the budget is finite and tied to the authored cap, never
#               a silent truncation below it. Should it ever be spent anyway
#               (structurally unreachable), the remaining candidates are
#               REFUSED for this step (counted in budget_refusals), never
#               ledgered, excluded or queued.
#   LEDGER      MAX_LEDGER (256) ids, at least the authored 240 live cap, so a
#               full live encounter crossed by one charge is never truncated.
#               A full ledger refuses (counted) and never evicts.
#   COST        per attacker step: <= MAX_PAGES_PER_STEP shape queries and <=
#               MAX_SIGHT_RAYS_PER_STEP rays (one per candidate actually inside
#               the exact reach). No global enemy scan. Measured by the dense
#               gameplay section (pages, candidates, rays per step) - no
#               frame-rate promise is made.
#   RETIRED     pending_size() (always 0) and drain_pending() (always empty;
#               refused and counted when the attack is closed) remain only as
#               public compatibility shims of the former cross-step model.
#
# TARGET LEDGER AND ATTACK EPOCHS (stale / reentrant begin() safety)
#   Attack ids are the owners' AttackContext flight ids: globally unique and
#   strictly increasing. begin(attack_id) opens a NEW attack only when the id
#   is LATER than every id this helper has ever begun (the epoch high-water
#   mark); a repeated begin() of the SAME running id is a no-op that keeps
#   the ledger ("never reset per-charge dedupe while the attack is alive").
#   A begin() of a retired id (closed) or of an OLDER id (a stale or
#   reentrant callback while a newer attack runs) is REFUSED and counted:
#   it never reopens a retired epoch and never replaces a newer ledger.
#   Non-positive ids are refused. An accepted target's instance id is written
#   BEFORE it is returned, i.e. before the owner's damage / shove call, so a
#   callback that re-enters the owner gets nothing twice; a target that
#   leaves and re-enters the sweep later in the same attack is refused.
#   close() retires the running epoch for good (no reopening by a stale step
#   or callback); a closed attack admits nothing.
#
# ELIGIBILITY (fail closed)
#   alive, inside the tree, not queued for deletion, not the attacker itself,
#   NOT a boss (group "bosses": every boss is immune to enemy charges, its
#   own and others'), physically present on the ground (is_body_present:
#   an airborne Vulture or a buried Scorpion is not run over), on the same
#   level (|dy| <= MAX_VERTICAL_GAP).
# ---------------------------------------------------------------------------

const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")

const MAX_RESULTS_PER_PAGE := 32
const MAX_PAGES_PER_STEP := 8
# Candidate slots of one step (see PAGING): at least COVERED_LIVE_CAP.
const MAX_CANDIDATES_PER_STEP := MAX_RESULTS_PER_PAGE * MAX_PAGES_PER_STEP
# One ray / one admission per candidate (see RAY BUDGET): judged in the step.
const MAX_SIGHT_RAYS_PER_STEP := MAX_CANDIDATES_PER_STEP
const MAX_TARGETS_PER_STEP := MAX_CANDIDATES_PER_STEP
const MAX_LEDGER := 256
# Bosses remembered per attack for exclusion (more are simply re-rejected).
const MAX_IMMUNE := 16
# The authored live cap the ledger must cover (DirectorRules.SHIPPED_MAX_LIVE_ENEMIES).
const COVERED_LIVE_CAP := 240
const MAX_VERTICAL_GAP := 1.5
# Height of the sight rays and of the query capsule's axis above the feet.
const SIGHT_HEIGHT := 0.9
const EPSILON := 0.000001
# Planar tolerance of the exact candidate check (float noise only).
const REACH_TOLERANCE := 0.001

var queries := EffectQueries.new()
# The running attack (see TARGET LEDGER AND ATTACK EPOCHS).
var attack_id: int = 0
var open := false
# The highest attack id ever begun (retired or running): the epoch mark.
var epoch_high: int = 0
var _ledger := {}
# RIDs excluded from every query of the running attack (see EXCLUSION).
var _exclude: Array[RID] = []
var _immune := 0
# Diagnostics (tests, inspector; gameplay never reads them).
var attacks_begun: int = 0
var begin_repeats: int = 0
var stale_begins: int = 0
var invalid_begins: int = 0
var sweeps: int = 0
var pages: int = 0
var full_pages: int = 0
var candidates_seen: int = 0
var rejected_ledger: int = 0
var rejected_ineligible: int = 0
var rejected_boss: int = 0
var rejected_reach: int = 0
var rejected_sight: int = 0
var budget_refusals: int = 0
var retired_drain_calls: int = 0
var ledger_full_refusals: int = 0
var accepted_total: int = 0
var sight_rays: int = 0
var player_sweeps: int = 0
var player_contacts: int = 0
var player_sight_blocked: int = 0
var closed_refusals: int = 0
var peak_candidates_per_step: int = 0
var peak_rays_per_step: int = 0


func begin(attack: int) -> bool:
	# See TARGET LEDGER AND ATTACK EPOCHS. True when `attack` is (now) the
	# running attack.
	if open and attack == attack_id:
		begin_repeats += 1
		return true
	if attack <= 0:
		invalid_begins += 1
		return false
	if attack <= epoch_high:
		# A retired epoch, or an older one while a newer attack runs.
		stale_begins += 1
		return false
	attack_id = attack
	epoch_high = attack
	open = true
	_ledger.clear()
	_exclude.clear()
	_immune = 0
	attacks_begun += 1
	return true


func close() -> void:
	# The attack ended: its epoch is retired for good (see above).
	open = false


func has_hit(target_id: int) -> bool:
	return _ledger.has(target_id)


func ledger_size() -> int:
	return _ledger.size()


func pending_size() -> int:
	# RETIRED compatibility shim (see SAME-STEP COVERAGE): nothing is ever
	# carried across physics steps.
	return 0


# --------------------------------------------------------------- geometry --

static func relative_sweep(a0: Vector3, a1: Vector3, p0: Vector3, p1: Vector3, reach: float) -> float:
	# See SWEEP / PLAYER. Earliest t in [0, 1] with |flat(a(t) - p(t))| <=
	# reach, or -1.0 for no contact in this step (or invalid input).
	if not a0.is_finite() or not a1.is_finite() or not p0.is_finite() or not p1.is_finite() \
			or not is_finite(reach) or reach < 0.0:
		return -1.0
	var r0 := Vector2(a0.x - p0.x, a0.z - p0.z)
	var r1 := Vector2(a1.x - p1.x, a1.z - p1.z)
	var reach_squared := reach * reach
	if r0.length_squared() <= reach_squared:
		return 0.0
	var d := r1 - r0
	var a := d.length_squared()
	if a <= EPSILON:
		return -1.0
	var b := r0.dot(d)
	var c := r0.length_squared() - reach_squared
	var discriminant := b * b - a * c
	if discriminant < 0.0:
		return -1.0
	var t := (-b - sqrt(discriminant)) / a
	if t < 0.0 or t > 1.0:
		return -1.0
	return t


static func segment_distance(point: Vector3, a: Vector3, b: Vector3) -> float:
	# Flat distance of `point` to the segment a-b (EffectQueries' rule).
	return EffectQueries.flat_distance_to_segment(point, a, b)


static func segment_t(point: Vector3, a: Vector3, b: Vector3) -> float:
	# Flat parameter (0..1) of the closest point of the segment a-b to `point`.
	var span := Vector2(b.x - a.x, b.z - a.z)
	var length_squared := span.length_squared()
	if length_squared <= EPSILON:
		return 0.0
	return clampf(Vector2(point.x - a.x, point.z - a.z).dot(span) / length_squared, 0.0, 1.0)


# ------------------------------------------------------------------ player --

func sweep_player(space: PhysicsDirectSpaceState3D, a0: Vector3, a1: Vector3, p0: Vector3, p1: Vector3,
		reach: float, max_gap: float) -> bool:
	# See SWEEP / PLAYER. True when the player was really swept in this step
	# (geometry, height and a clear world line). Records nothing: the ONE
	# player judge and the owner's per-attack hit ledger decide the hit.
	player_sweeps += 1
	var t := relative_sweep(a0, a1, p0, p1, reach)
	if t < 0.0:
		return false
	var attacker := a0.lerp(a1, t)
	var target := p0.lerp(p1, t)
	if absf(target.y - attacker.y) > max_gap:
		return false
	if space != null:
		sight_rays += 1
		if not queries.line_clear(space, attacker + Vector3.UP * SIGHT_HEIGHT, target + Vector3.UP * SIGHT_HEIGHT):
			player_sight_blocked += 1
			return false
	player_contacts += 1
	return true


# ----------------------------------------------------------------- enemies --

static func eligible_target(target: Node3D, owner_id: int, floor_y: float) -> int:
	# 0 = eligible; 1 = not usable; 2 = a boss (see ELIGIBILITY).
	if target == null or not is_instance_valid(target) or not target.is_inside_tree() \
			or target.is_queued_for_deletion():
		return 1
	if target.get_instance_id() == owner_id:
		return 1
	if not ("is_dead" in target) or bool(target.get("is_dead")):
		return 1
	if target.is_in_group(&"bosses"):
		return 2
	if not target.has_method(&"is_body_present") or not bool(target.call(&"is_body_present")):
		return 1
	if not target.has_method(&"receive_charge_shove") or not target.has_method(&"take_provenanced_hit"):
		return 1
	if absf(target.global_position.y - floor_y) > MAX_VERTICAL_GAP:
		return 1
	return 0


# Work left in the running sweep_enemies() call (reset every step).
var _rays_left: int = 0
var _admits_left: int = 0
var _step_rays: int = 0


func sweep_enemies(space: PhysicsDirectSpaceState3D, owner: Node3D, a0: Vector3, a1: Vector3,
		contact_radius: float) -> Array[Node3D]:
	# See SWEEP / ENEMIES and SAME-STEP COVERAGE. Returns the targets newly
	# admitted in THIS step (fully judged against this step's segment and
	# already recorded in the ledger), in path order. Nothing is deferred.
	var result: Array[Node3D] = []
	if not open:
		closed_refusals += 1
		return result
	if space == null or owner == null or not a0.is_finite() or not a1.is_finite():
		return result
	sweeps += 1
	var owner_id := owner.get_instance_id()
	if _exclude.is_empty() and owner is CollisionObject3D:
		# The attacker never needs a page slot (see EXCLUSION).
		_exclude.append((owner as CollisionObject3D).get_rid())
	var radius := maxf(contact_radius, 0.05) if is_finite(contact_radius) else 0.5
	_rays_left = MAX_SIGHT_RAYS_PER_STEP
	_admits_left = MAX_TARGETS_PER_STEP
	_step_rays = 0
	# This step's pages. The query exclusion = the attack's exclusion plus
	# every body already seen in THIS step (bounded, see PAGING).
	var step_exclude: Array[RID] = _exclude.duplicate()
	var accepted_t: Array[float] = []
	var step_candidates := 0
	for page in range(MAX_PAGES_PER_STEP):
		var found: Array[Node3D] = queries.enemies_along(space, a0, a1, radius, SIGHT_HEIGHT, MAX_RESULTS_PER_PAGE,
			step_exclude)
		pages += 1
		var raw := queries.last_raw_results
		var rids: Array[RID] = queries.last_rids.duplicate()
		for index in range(found.size()):
			step_candidates += 1
			candidates_seen += 1
			var rid := rids[index] if index < rids.size() else RID()
			if rid.is_valid():
				step_exclude.append(rid)
			_consider(space, found[index], rid, owner_id, a0, a1, radius, result, accepted_t)
		if raw < MAX_RESULTS_PER_PAGE:
			break
		full_pages += 1
	peak_candidates_per_step = maxi(peak_candidates_per_step, step_candidates)
	peak_rays_per_step = maxi(peak_rays_per_step, _step_rays)
	return result


func drain_pending(_space: PhysicsDirectSpaceState3D, _owner: Node3D) -> Array[Node3D]:
	# RETIRED compatibility shim (see SAME-STEP COVERAGE): there is never any
	# carried-over contact to pay, so this always returns an empty batch and
	# never judges, ledgers or casts anything. A call on a closed attack is
	# still refused and counted like a stale sweep.
	var result: Array[Node3D] = []
	retired_drain_calls += 1
	if not open:
		closed_refusals += 1
	return result


func _consider(space: PhysicsDirectSpaceState3D, target: Node3D, rid: RID, owner_id: int, a0: Vector3, a1: Vector3,
		radius: float, result: Array[Node3D], accepted_t: Array[float]) -> void:
	# The COMPLETE judgement of one candidate of THIS step (see SAME-STEP
	# COVERAGE): accepted now or not at all.
	if target == null or not is_instance_valid(target):
		rejected_ineligible += 1
		return
	var target_id := target.get_instance_id()
	if _ledger.has(target_id):
		rejected_ledger += 1
		return
	var gate := eligible_target(target, owner_id, a1.y)
	if gate == 2:
		rejected_boss += 1
		if rid.is_valid() and _immune < MAX_IMMUNE:
			# Bosses are immune for the whole attack (see EXCLUSION).
			_immune += 1
			_exclude.append(rid)
		return
	if gate != 0:
		rejected_ineligible += 1
		return
	var body_radius := BODY.body_radius_of(target)
	var position := target.global_position
	if segment_distance(position, a0, a1) > radius + body_radius + REACH_TOLERANCE:
		rejected_reach += 1
		return
	var t := segment_t(position, a0, a1)
	var closest := a0.lerp(a1, t)
	var eye := closest + Vector3.UP * SIGHT_HEIGHT
	if _rays_left <= 0 or _admits_left <= 0:
		# Structurally unreachable (one ray per candidate slot, see RAY
		# BUDGET). Refused for THIS step: never ledgered, excluded or queued;
		# only a later actual segment that sweeps it again can admit it.
		budget_refusals += 1
		return
	_rays_left -= 1
	_step_rays += 1
	sight_rays += 1
	if not queries.line_clear(space, eye, position + Vector3.UP * SIGHT_HEIGHT):
		rejected_sight += 1
		return
	if not _record(target_id):
		return
	if rid.is_valid():
		_exclude.append(rid)
	_admits_left -= 1
	# Path order among THIS step's admissions.
	var at := result.size()
	while at > 0 and accepted_t[at - 1] > t:
		at -= 1
	result.insert(at, target)
	accepted_t.insert(at, t)


func _record(target_id: int) -> bool:
	# The ledger write, BEFORE the owner acts (see TARGET LEDGER).
	if _ledger.size() >= MAX_LEDGER:
		ledger_full_refusals += 1
		return false
	_ledger[target_id] = true
	accepted_total += 1
	return true


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call). "pending" is always 0
	# (retired cross-step model, see SAME-STEP COVERAGE).
	return {"attack_id": attack_id, "open": open, "epoch_high": epoch_high, "ledger": _ledger.size(),
		"attacks_begun": attacks_begun, "begin_repeats": begin_repeats, "stale_begins": stale_begins,
		"invalid_begins": invalid_begins, "sweeps": sweeps, "pages": pages, "full_pages": full_pages,
		"candidates_seen": candidates_seen, "rejected_ledger": rejected_ledger,
		"rejected_ineligible": rejected_ineligible, "rejected_boss": rejected_boss, "rejected_reach": rejected_reach,
		"rejected_sight": rejected_sight, "budget_refusals": budget_refusals, "pending": 0,
		"retired_drain_calls": retired_drain_calls, "excluded": _exclude.size(),
		"ledger_full_refusals": ledger_full_refusals, "accepted_total": accepted_total, "sight_rays": sight_rays,
		"player_sweeps": player_sweeps, "player_contacts": player_contacts,
		"player_sight_blocked": player_sight_blocked, "closed_refusals": closed_refusals,
		"peak_candidates_per_step": peak_candidates_per_step, "peak_rays_per_step": peak_rays_per_step,
		"shape_queries": queries.shape_queries, "ray_queries": queries.ray_queries}
