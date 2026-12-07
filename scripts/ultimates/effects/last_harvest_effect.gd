extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# LAST HARVEST (second Desert Reaper Ultimate). ONE activation starts THREE
# aimed cutting dashes.
#
#   - each dash: at most 8 m over 0.25 s (32 m/s; playtest rework, was 4 m
#     in 0.2 s) along the aim read RIGHT BEFORE that dash (the player may
#     re-aim in the 0.25 s gaps); the Player moves itself in its own physics
#     step (move_and_slide is a swept motion: walls stop it at any speed) and
#     phases through enemy BODIES
#   - ULTIMATE-OWNED IMMUNITY (user-authorised playtest rework; supersedes
#     the former "no new invulnerability" rule): begin() grants the Player's
#     owner-keyed Ultimate protection (PROTECTION_OWNER) BEFORE the first
#     dash moves, and it is held through every dash, every aim gap, every
#     phase boundary and the final gap; finish()/cancel() release THIS owner
#     only (travel, secured finale, result, Restart/Title), never Sand Step
#     protection, hit immunity or any other owner. Every real damage entry of
#     the player (enemy/boss contacts and ground hazards; all of them go
#     through CombatController._try_contact_hit and its poll) refuses while
#     any owner holds it. A contact still overlapping after the release is
#     judged normally in the next step (postponed, like Sand Step).
#   - damage 2 D per target and dash (kind ULTIMATE), each target at most
#     once per dash (per-dash ledger, at most 24 targets per dash), found by
#     ONE bounded capsule query per dash physics step along the ACTUAL
#     movement of that step plus a world ray per new target (no hit through
#     a wall); no Sand Step / Blood Path proc (the Player emits dash_step only
#     for Sand Step), no bleed, no knockback
#
# DASH MUTEX (Player.set_ultimate_motion_lock)
#   - activation is REFUSED (the charge stays) while a Sand Step dash or its
#     grace window runs, or another Ultimate dash moves the player
#   - for the whole sequence (dashes AND gaps) the lock is held: a Sand Step
#     request is refused WITHOUT starting its cooldown, so neither ability
#     spends the other's charge and only ONE motion source moves the body
#   - cancellation (travel, secured finale, result, Restart/Title) stops the
#     current dash at once (no catch-up movement or hits) and releases the
#     lock; remaining dashes are dropped.
# ---------------------------------------------------------------------------

const PHASE_IDLE := 0
const PHASE_DASH := 1
const PHASE_GAP := 2
const REJECT_SAND_STEP := &"sand_step_active"
const REJECT_MOVING := &"dash_active"
const PROTECTION_OWNER := &"ultimate_last_harvest"

var phase: int = PHASE_IDLE
var dash_index: int = 0
var gap_timer: float = 0.0
var _hit_ids: Dictionary = {}
var _dash_start := Vector3.ZERO
var _lanes: Array = []
# Diagnostics.
var dashes_started: int = 0
var dashes_refused: int = 0
var dash_hits: int = 0
var dash_targets_capped: int = 0
var max_hits_in_dash: int = 0
var dash_steps: int = 0
var protection_grants: int = 0
var protection_releases: int = 0
var _protection_held := false


func _init() -> void:
	super(Catalog.LAST_HARVEST)


func can_begin(ctx: UltimateContext) -> StringName:
	if ctx.player == null:
		return REJECT_MOVING
	if ctx.player.has_method("is_contact_protected") and bool(ctx.player.call("is_contact_protected")):
		return REJECT_SAND_STEP
	if ctx.player.has_method("is_ultimate_dashing") and bool(ctx.player.call("is_ultimate_dashing")):
		return REJECT_MOVING
	return &""


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	dash_index = 0
	ctx.player.call("set_ultimate_motion_lock", true)
	# Immunity first: it covers the very first movement step of dash one.
	if ctx.player.has_method("grant_ultimate_protection"):
		ctx.player.call("grant_ultimate_protection", PROTECTION_OWNER)
		_protection_held = true
		protection_grants += 1
	ctx.play(Catalog.sfx(id))
	_start_dash(ctx)


func _start_dash(ctx: UltimateContext) -> void:
	_hit_ids.clear()
	# Forget lanes whose fade already freed them (bounded: at most the three
	# lanes of the current sequence remain referenced).
	_lanes = _lanes.filter(func(lane: Variant) -> bool: return Visuals.alive(lane))
	_dash_start = ctx.feet()
	var started := bool(ctx.player.call("begin_ultimate_dash", ctx.aim(), float(tuning["dash_distance"]),
		float(tuning["dash_seconds"])))
	if started:
		dashes_started += 1
		phase = PHASE_DASH
		var lane := Visuals.make(ctx.effects, Visuals.KIND_LANE, Visuals.KIND_LANE, _next_order())
		_lanes.append(lane)
		Visuals.place_segment(lane, _dash_start, _dash_start, 1.4, 1.0)
		if dash_index > 0:
			ctx.play(Catalog.sfx(id), 1.0 + 0.08 * float(dash_index))
	else:
		# Never queued or retried later: that dash is simply skipped.
		dashes_refused += 1
		phase = PHASE_GAP
		gap_timer = float(tuning["gap"])


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	if phase == PHASE_DASH:
		if not bool(ctx.player.call("is_ultimate_dashing")):
			_fade_lane()
			phase = PHASE_GAP
			gap_timer = float(tuning["gap"])
		return
	if phase == PHASE_GAP:
		gap_timer -= delta
		if gap_timer > 0.000001:
			return
		dash_index += 1
		if dash_index >= int(tuning["dashes"]):
			finish(ctx)
			return
		_start_dash(ctx)


func on_dash_step(from: Vector3, to: Vector3, ctx: UltimateContext) -> void:
	if not active or phase != PHASE_DASH or not ctx.is_live():
		return
	dash_steps += 1
	if not _lanes.is_empty():
		var lane: Variant = _lanes[_lanes.size() - 1]
		if Visuals.alive(lane):
			Visuals.place_segment(lane as MeshInstance3D, _dash_start + Vector3.UP * 0.05, to + Vector3.UP * 0.05, 1.4, 1.0)
	var limit := int(tuning["max_targets_per_dash"])
	var room := limit - _hit_ids.size()
	if room <= 0:
		dash_targets_capped += 1
		return
	var space := ctx.space()
	if space == null:
		return
	var candidates := ctx.queries.enemies_along(space, from, to, float(tuning["cut_radius"]), EYE_HEIGHT, room + 4)
	queries_issued += 1
	var damage := float(tuning["damage_d"]) * reference_damage
	for enemy in candidates:
		if _hit_ids.size() >= limit:
			dash_targets_capped += 1
			break
		var key := enemy.get_instance_id()
		if _hit_ids.has(key) or not usable(enemy, from.y):
			continue
		var closest := EffectQueries.closest_on_segment(enemy.global_position, from, to)
		if not ctx.queries.line_clear(space, closest + Vector3.UP * EYE_HEIGHT, enemy.global_position + Vector3.UP * EYE_HEIGHT):
			continue
		_hit_ids[key] = true
		dash_hits += 1
		ctx.strike(enemy, damage, DamageSource.ULTIMATE)
		if not ctx.is_live():
			break
	max_hits_in_dash = maxi(max_hits_in_dash, _hit_ids.size())


func _fade_lane() -> void:
	if _lanes.is_empty():
		return
	var lane: Variant = _lanes[_lanes.size() - 1]
	if Visuals.alive(lane):
		# Node-bound tween: freezes with the tree, dies with the effect root.
		var node := lane as MeshInstance3D
		var tween := node.create_tween()
		tween.tween_property(node, "scale:x", 0.05, 0.35)
		tween.tween_callback(node.queue_free)


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_clear_visuals()
	_release(ctx)
	phase = PHASE_IDLE


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_release(ctx)
	phase = PHASE_IDLE


func _release(ctx: UltimateContext) -> void:
	_hit_ids.clear()
	if ctx == null or ctx.player == null or not is_instance_valid(ctx.player):
		# The player left with the scene: nothing remains to release.
		_protection_held = false
		return
	if ctx.player.has_method("cancel_ultimate_dash"):
		ctx.player.call("cancel_ultimate_dash")
	if ctx.player.has_method("set_ultimate_motion_lock"):
		ctx.player.call("set_ultimate_motion_lock", false)
	if _protection_held and ctx.player.has_method("release_ultimate_protection"):
		ctx.player.call("release_ultimate_protection", PROTECTION_OWNER)
		protection_releases += 1
	_protection_held = false


func holds_protection() -> bool:
	return _protection_held


func _clear_visuals() -> void:
	for lane: Variant in _lanes:
		Visuals.release(lane)
	_lanes.clear()


func owned_visuals() -> Array[MeshInstance3D]:
	return collect_visuals(_lanes)


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"phase": phase, "dash_index": dash_index, "dashes_started": dashes_started,
		"dashes_refused": dashes_refused, "dash_hits": dash_hits, "dash_targets_capped": dash_targets_capped,
		"max_hits_in_dash": max_hits_in_dash, "dash_steps": dash_steps, "protection_held": _protection_held,
		"protection_grants": protection_grants, "protection_releases": protection_releases})
	return data
