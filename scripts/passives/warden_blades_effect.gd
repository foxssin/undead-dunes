extends RefCounted

# ---------------------------------------------------------------------------
# WardenBladesEffect: the gameplay of ONE equipped Warden Blades passive in
# ONE run (docs/ARCHITECTURE.md "Passives"; numbers in WardenBladesRules).
# Owned by the run's PassiveController, which calls advance() only in
# PLAYING physics steps (pause, choices, travel, SECURED and RESULT freeze
# it; there is no catch-up: each step moves at most WardenRules.MAX_STEP).
#
# ONE STEP
#   1. the orbit phase advances; each blade's VISIBLE position this step is
#      the end of its swept segment from last step's position (player motion
#      included), so a fast blade or player never tunnels through a body;
#      a player jump beyond PassiveFormation.TELEPORT_DISTANCE restarts the
#      sweep at the new place (nothing is cut along the jump)
#   2. the shared hit ledger drops expired / invalid entries
#   3. ONE bounded cylinder query around the player (WardenRules
#      CANDIDATE_BUDGET results) collects candidates for ALL blades; when the
#      previous step's query was FULL, this one excludes the bodies already
#      paged in this cycle (bounded RID list, WardenRules CANDIDATE PAGING),
#      so a saturated reach rotates through every body instead of returning
#      the same broadphase subset forever
#   4. a candidate touches a blade when its flat distance to that blade's
#      swept segment is within BLADE_RADIUS + its body radius; candidates in
#      the shared 0.6 s lockout are skipped; the cut spark is drawn ON the
#      touching blade's swept segment (the point nearest the body), so the
#      shown hit is where the drawn blade is
#   5. contacts are ordered fairly (WardenRules.fair_before) and at most
#      HIT_BUDGET are cut; each needs a clear WORLD line from the player (no
#      cut through walls); the lockout is recorded for every cut attempt
#   6. a cut is Enemy.take_attributed_hit(damage, DamageSource.PASSIVE) (the
#      enemy's own damage rules, phases and reductions decide); an ACCEPTED
#      nonzero cut on a survivor offers the small knockback (never replacing a
#      stronger running knockback) and, at rank III, charges the pulse
#   7. rank III: with 12 charges and the 4 s cooldown over, ONE pulse pushes
#      at most 8 enemies inside the rank I orbit (nearest first, a clear world
#      line each); charge 0 afterwards. No damage, no self-proc.
# Damage never reads weapon stats, crits, bleed or Ultimates (parity).
# Kills go through the Arena's ONE kill pipeline (enemy `defeated`).
# Nothing here keeps a node reference across steps (instance ids only).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/warden_blades_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const NEVER := -1.0e9

var flow: RunFlow
var player: Node3D
var queries := EffectQueries.new()
var sfx: Callable = Callable()
var view: Node3D = null
var clock: float = 0.0
var phase: float = 0.0
var rank: int = 0
var charge: int = 0
var pulse_ready_at: float = 0.0
var _ledger: Dictionary = {}
var _previous: Array[Vector3] = []
var _previous_center := Vector3.INF
var _last_sfx: float = NEVER
# Candidate paging: RIDs excluded from the next query and the matching
# instance ids (for pruning freed / dead bodies). At most Rules.MAX_EXCLUDED.
var _page_rids: Array[RID] = []
var _page_ids: Array[int] = []
# Diagnostics (tests, load fixtures, the debug inspector).
var steps: int = 0
var cut_attempts: int = 0
var hits_confirmed: int = 0
var hits_refused: int = 0
var kills: int = 0
var damage_dealt: float = 0.0
var blocked_by_walls: int = 0
var lockout_skips: int = 0
var saturated_steps: int = 0
var max_hits_in_step: int = 0
var max_candidates: int = 0
var max_ledger: int = 0
var ledger_pruned: int = 0
var knockbacks_offered: int = 0
var knockbacks_skipped: int = 0
var pulses: int = 0
var pulse_targets: int = 0
var max_pulse_targets: int = 0
var sfx_requests: int = 0
var transient_resets: int = 0
var full_queries: int = 0
var paged_queries: int = 0
var page_cycles: int = 0
var page_cycles_capped: int = 0
var max_excluded: int = 0
var pages_pruned: int = 0
var teleports: int = 0
# The latest cut sparks: {"spot", "blade"} (tests: the spark lies on a blade).
var _cut_log: Array[Dictionary] = []


func setup(run_flow: RunFlow, actor: Node3D, sfx_sink: Callable, presentation: Node3D) -> void:
	flow = run_flow
	player = actor
	sfx = sfx_sink
	view = presentation


func is_live() -> bool:
	return flow != null and flow.is_playing() and not flow.secured


func ledger_size() -> int:
	return _ledger.size()


func last_cut(instance_id: int) -> float:
	return float(_ledger.get(instance_id, NEVER))


func blade_positions() -> Array[Vector3]:
	return _previous.duplicate()


func cut_log() -> Array[Dictionary]:
	return _cut_log.duplicate(true)


func advance(delta: float, run_rank: int, space: PhysicsDirectSpaceState3D) -> void:
	var step := clampf(delta, 0.0, Rules.MAX_STEP)
	if step <= 0.0 or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	steps += 1
	clock += step
	var new_rank := Rules.clamp_rank(run_rank)
	var count := Rules.blade_count(new_rank)
	var orbit := Rules.radius(new_rank)
	var center := player.global_position
	var lift := Vector3.UP * Rules.BLADE_HEIGHT
	# Start of each sweep: last step's VISIBLE blade (a new layout starts on
	# its own orbit at the old phase, never with a jump across the circle).
	var starts: Array[Vector3] = []
	var layout_changed := new_rank != rank or _previous.size() != count
	if Formation.teleported(_previous_center, center):
		# A jump is no motion: nothing between the two places is cut.
		teleports += 1
		layout_changed = true
	for index in range(count):
		if not layout_changed and index < _previous.size():
			starts.append(_previous[index])
		else:
			starts.append(center + lift + Rules.blade_offset(phase, index, count, orbit))
	rank = new_rank
	phase = wrapf(phase + Rules.angular_speed() * step, 0.0, TAU)
	var ends: Array[Vector3] = []
	var angles := PackedFloat32Array()
	for index in range(count):
		ends.append(center + lift + Rules.blade_offset(phase, index, count, orbit))
		angles.append(Rules.blade_angle(phase, index, count))
	_prune()
	var hits := 0
	if space != null and is_live():
		hits = _cut(space, center, starts, ends, orbit)
	_previous = ends
	_previous_center = center
	if view != null and is_instance_valid(view):
		view.call("show_blades", ends, angles)
		view.call("advance", step)
	if hits > 0 and clock - _last_sfx >= Rules.HIT_SFX_COOLDOWN:
		_last_sfx = clock
		_play(Rules.HIT_SFX, Rules.HIT_SFX_PITCH)
	if Rules.has_pulse(rank) and charge >= Rules.PULSE_HITS and clock >= pulse_ready_at and space != null and is_live():
		_pulse(space, center)


func _prune() -> void:
	# Expired (older than the lockout) or invalid (freed, dead) entries leave.
	var drop: Array = []
	for key: Variant in _ledger:
		if clock - float(_ledger[key]) >= Rules.HIT_COOLDOWN:
			drop.append(key)
			continue
		var node := instance_from_id(int(key)) as Node3D
		if node == null or not node.is_inside_tree() or node.get("is_dead") == true:
			drop.append(key)
	for key: Variant in drop:
		_ledger.erase(key)
	ledger_pruned += drop.size()


func _cut(space: PhysicsDirectSpaceState3D, center: Vector3, starts: Array[Vector3], ends: Array[Vector3],
		orbit: float) -> int:
	var moved := 0.0
	if _previous_center != Vector3.INF:
		moved = Vector2(center.x - _previous_center.x, center.z - _previous_center.z).length()
	var reach := orbit + Rules.BLADE_RADIUS + 1.2 + minf(moved, 2.0)
	_prune_pages()
	if not _page_rids.is_empty():
		paged_queries += 1
	var candidates := queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, reach, 3.0, Rules.CANDIDATE_BUDGET,
		_page_rids)
	_advance_pages(candidates)
	max_candidates = maxi(max_candidates, candidates.size())
	var contacts: Array[Dictionary] = []
	for enemy in candidates:
		if not EffectQueries.usable_target(enemy, center.y, Rules.MAX_VERTICAL_GAP):
			continue
		var key := enemy.get_instance_id()
		var last := last_cut(key)
		if clock - last < Rules.HIT_COOLDOWN:
			lockout_skips += 1
			continue
		var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4
		var best := INF
		var blade := -1
		for index in range(ends.size()):
			var distance := EffectQueries.flat_distance_to_segment(enemy.global_position, starts[index], ends[index])
			if distance <= Rules.BLADE_RADIUS + body and distance < best:
				best = distance
				blade = index
		if best < INF:
			contacts.append({"enemy": enemy, "key": key, "last": last, "distance": best, "blade": blade,
				"spot": _segment_point(enemy.global_position, starts[blade], ends[blade])})
	contacts.sort_custom(Rules.fair_before)
	var amount := Rules.damage(rank)
	var eye := center + Vector3.UP * Rules.EYE_HEIGHT
	var hits := 0
	for contact in contacts:
		if hits >= Rules.HIT_BUDGET:
			saturated_steps += 1
			break
		var enemy: Node3D = contact["enemy"]
		if not is_instance_valid(enemy) or not EffectQueries.usable_target(enemy, center.y, Rules.MAX_VERTICAL_GAP):
			continue
		if not queries.line_clear(space, eye, enemy.global_position + Vector3.UP * Rules.EYE_HEIGHT):
			blocked_by_walls += 1
			continue
		hits += 1
		cut_attempts += 1
		var key := int(contact["key"])
		_ledger[key] = clock
		var before := float(enemy.get("health")) if "health" in enemy else NAN
		# The spark sits on the touching blade (its swept segment), not on the
		# body: what is shown cutting is the drawn blade.
		var spot: Vector3 = contact["spot"]
		var killed := bool(enemy.call("take_attributed_hit", amount, DamageSource.PASSIVE))
		var after := float(enemy.get("health")) if is_instance_valid(enemy) and "health" in enemy else NAN
		var accepted := killed or (is_finite(before) and is_finite(after) and after < before)
		if not accepted:
			hits_refused += 1
		else:
			hits_confirmed += 1
			damage_dealt += (before - after) if is_finite(before) and is_finite(after) else amount
			if killed:
				kills += 1
			if Rules.has_pulse(rank):
				charge = mini(charge + 1, Rules.PULSE_HITS)
			if view != null and is_instance_valid(view):
				view.call("flash", spot)
			_cut_log.append({"spot": spot, "blade": int(contact["blade"]), "end": ends[int(contact["blade"])]})
			if _cut_log.size() > Rules.HIT_BUDGET:
				_cut_log.remove_at(0)
			if not killed and is_instance_valid(enemy):
				_knock(enemy, center, Rules.KNOCKBACK)
		if not is_live():
			break
	max_hits_in_step = maxi(max_hits_in_step, hits)
	max_ledger = maxi(max_ledger, _ledger.size())
	return hits


static func _segment_point(point: Vector3, from: Vector3, to: Vector3) -> Vector3:
	# The point of the swept blade segment nearest `point` (flat), at the
	# blade's own height.
	var flat := Vector2(to.x - from.x, to.z - from.z)
	var length_squared := flat.length_squared()
	if length_squared < 1.0e-10:
		return to
	var t := clampf(Vector2(point.x - from.x, point.z - from.z).dot(flat) / length_squared, 0.0, 1.0)
	return from.lerp(to, t)


func _advance_pages(candidates: Array[Node3D]) -> void:
	# See WardenRules CANDIDATE PAGING. Called once per step, right after the
	# one candidate query (queries.last_* describe that query).
	var raw := queries.last_raw_results
	if raw >= Rules.CANDIDATE_BUDGET:
		full_queries += 1
	if Rules.continue_paging(raw, _page_rids.size()):
		var count := mini(candidates.size(), queries.last_rids.size())
		for index in range(count):
			_page_rids.append(queries.last_rids[index])
			_page_ids.append(candidates[index].get_instance_id())
		max_excluded = maxi(max_excluded, _page_rids.size())
		return
	if not _page_rids.is_empty():
		page_cycles += 1
		if raw >= Rules.CANDIDATE_BUDGET:
			page_cycles_capped += 1
	_clear_pages()


func _prune_pages() -> void:
	# Freed, removed or dead bodies leave the exclusion list (bounded walk).
	for index in range(_page_ids.size() - 1, -1, -1):
		var node := instance_from_id(_page_ids[index]) as Node3D
		if node == null or not node.is_inside_tree() or node.get("is_dead") == true:
			_page_ids.remove_at(index)
			_page_rids.remove_at(index)
			pages_pruned += 1


func _clear_pages() -> void:
	_page_rids.clear()
	_page_ids.clear()


func excluded_count() -> int:
	return _page_rids.size()


func _knock(enemy: Node3D, center: Vector3, strength: float) -> bool:
	# The enemy's OWN apply_knockback (resistance, immunity, phase rules).
	# A stronger impulse already running is never replaced by a weaker one.
	if not enemy.has_method("apply_knockback"):
		return false
	var running: Variant = enemy.get("knockback_velocity")
	if running is Vector3 and (running as Vector3).length() >= strength:
		knockbacks_skipped += 1
		return false
	var away := Vector3(enemy.global_position.x - center.x, 0.0, enemy.global_position.z - center.z)
	if away.length_squared() < 0.0001:
		away = Vector3.FORWARD
	enemy.call("apply_knockback", away, strength)
	knockbacks_offered += 1
	return true


func _pulse(space: PhysicsDirectSpaceState3D, center: Vector3) -> void:
	# Rank III warding pulse (see the header). Pure knockback.
	var radius := Rules.RANK_ONE_RADIUS
	var candidates := queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, radius + 1.2, 3.0,
		Rules.CANDIDATE_BUDGET)
	var chosen: Array[Dictionary] = []
	for enemy in candidates:
		if not EffectQueries.usable_target(enemy, center.y, Rules.MAX_VERTICAL_GAP):
			continue
		var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4
		var distance := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
		if distance - body > radius:
			continue
		chosen.append({"enemy": enemy, "key": enemy.get_instance_id(), "last": 0.0, "distance": distance})
	chosen.sort_custom(Rules.fair_before)
	var eye := center + Vector3.UP * Rules.EYE_HEIGHT
	var pushed := 0
	for entry in chosen:
		if pushed >= Rules.PULSE_TARGETS:
			break
		var enemy: Node3D = entry["enemy"]
		if not queries.line_clear(space, eye, enemy.global_position + Vector3.UP * Rules.EYE_HEIGHT):
			blocked_by_walls += 1
			continue
		pushed += 1
		_knock(enemy, center, Rules.PULSE_KNOCKBACK)
	pulses += 1
	pulse_targets += pushed
	max_pulse_targets = maxi(max_pulse_targets, pushed)
	charge = 0
	pulse_ready_at = clock + Rules.PULSE_COOLDOWN
	if view != null and is_instance_valid(view):
		view.call("pulse", center + Vector3.UP * 0.1, radius)
	_play(Rules.PULSE_SFX, Rules.PULSE_SFX_PITCH)


func _play(id: StringName, pitch: float) -> void:
	if sfx.is_valid():
		sfx_requests += 1
		sfx.call(id, pitch)


func reset_transient() -> void:
	# Area travel: the ledger, the pulse charge and the sweep start are
	# forgotten (no stored pulse, no sweep across the fade); the run rank,
	# the orbit phase and the cooldown clock stay.
	transient_resets += 1
	_ledger.clear()
	_clear_pages()
	_previous.clear()
	_previous_center = Vector3.INF
	charge = 0
	if view != null and is_instance_valid(view):
		view.call("clear")


func snapshot() -> Dictionary:
	return {"rank": rank, "blades": Rules.blade_count(rank), "radius": Rules.radius(rank), "damage": Rules.damage(rank),
		"clock": clock, "phase": phase, "charge": charge, "pulse_ready_at": pulse_ready_at, "ledger": _ledger.size(),
		"steps": steps, "cut_attempts": cut_attempts, "hits_confirmed": hits_confirmed, "hits_refused": hits_refused,
		"kills": kills, "damage_dealt": damage_dealt, "blocked_by_walls": blocked_by_walls,
		"lockout_skips": lockout_skips, "saturated_steps": saturated_steps, "max_hits_in_step": max_hits_in_step,
		"max_candidates": max_candidates, "max_ledger": max_ledger, "ledger_pruned": ledger_pruned,
		"knockbacks_offered": knockbacks_offered, "knockbacks_skipped": knockbacks_skipped, "pulses": pulses,
		"pulse_targets": pulse_targets, "max_pulse_targets": max_pulse_targets, "sfx_requests": sfx_requests,
		"transient_resets": transient_resets, "shape_queries": queries.shape_queries, "ray_queries": queries.ray_queries,
		"full_queries": full_queries, "paged_queries": paged_queries, "page_cycles": page_cycles,
		"page_cycles_capped": page_cycles_capped, "excluded": _page_rids.size(), "max_excluded": max_excluded,
		"pages_pruned": pages_pruned, "teleports": teleports}
