extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# LAST HARVEST (second Desert Reaper Ultimate). ONE activation starts NINE
# aimed cutting dashes (user-authorised count).
#
#   - each dash: at most 8 m over 0.125 s (64 m/s; was 0.25 s / 32 m/s) along
#     the aim read RIGHT BEFORE that dash (the player may re-aim in the 0.25 s
#     gaps, unchanged); the Player moves itself in its own physics step
#     (move_and_slide is a swept motion: walls stop it at any speed, a thin
#     wall included) and phases through enemy BODIES
#   - ULTIMATE-OWNED IMMUNITY (unchanged rule): begin() grants the Player's
#     owner-keyed Ultimate protection (PROTECTION_OWNER) BEFORE the first
#     dash moves, and it is held through every dash, every aim gap, every
#     phase boundary and the final gap; finish()/cancel() release THIS owner
#     only (travel, secured finale, result, Restart/Title), never Sand Step
#     protection, hit immunity or any other owner. Every real damage entry of
#     the player (enemy/boss contacts and ground hazards; all of them go
#     through CombatController._try_contact_hit and its poll) refuses while
#     any owner holds it. A contact still overlapping after the release is
#     judged normally in the next step (postponed, like Sand Step).
#   - damage 2 D per target and dash (kind ULTIMATE; unchanged), each target
#     at most once per dash (per-dash ledger, at most 24 targets per dash),
#     found by ONE bounded capsule query per dash physics step along the
#     ACTUAL movement of that step plus a world ray per new target (no hit
#     through a wall); no Sand Step / Blood Path proc (the Player emits
#     dash_step only for Sand Step), no bleed, no knockback.
#     CHANGED MAXIMUM: nine dashes that each cut the same target deal up to
#     9 x 2 D = 18 D to it (three dashes dealt up to 6 D). The per-dash damage
#     was deliberately NOT divided down.
#
# DASH MUTEX (Player.set_ultimate_motion_lock)
#   - activation is REFUSED (the charge stays) while a Sand Step dash or its
#     grace window runs, or another Ultimate dash moves the player
#   - for the whole sequence (dashes AND gaps) the lock is held: a Sand Step
#     request is refused WITHOUT starting its cooldown, so neither ability
#     spends the other's charge and only ONE motion source moves the body
#   - cancellation (travel, secured finale, result, Restart/Title) stops the
#     current dash at once (no catch-up movement or hits) and releases the
#     lock; remaining dashes are dropped. Nothing is queued, so no hit can
#     arrive after a cancellation.
#
# AUDIO: ONE cut cue per dash that REALLY started (rising pitch), requested
# the moment that dash starts: never ahead of a future dash, never for a
# refused dash, never after a cancellation.
#
# VISUALS (Ultimate pixel effects; UltimatePixelFx, presentation only)
#   one continuous tapering shadow ribbon per REAL dash, growing with the
#   body's actual movement of every dash step and fading in three stepped
#   stages afterwards (at most four ribbons live); one transient silhouette of
#   the player's actual body where each dash started (at most four, newest
#   brightest); a tight protective rim around the feet exactly while this
#   effect holds its protection.
# ---------------------------------------------------------------------------

const PHASE_IDLE := 0
const PHASE_DASH := 1
const PHASE_GAP := 2
const REJECT_SAND_STEP := &"sand_step_active"
const REJECT_MOVING := &"dash_active"
const PROTECTION_OWNER := &"ultimate_last_harvest"
const PITCH_STEP := 0.04

var phase: int = PHASE_IDLE
var dash_index: int = 0
var gap_timer: float = 0.0
var _hit_ids: Dictionary = {}
var _dash_start := Vector3.ZERO
var _clock: float = 0.0
# Diagnostics.
var dashes_started: int = 0
var dashes_refused: int = 0
var dash_hits: int = 0
var dash_targets_capped: int = 0
var max_hits_in_dash: int = 0
var dash_steps: int = 0
var dash_cues: int = 0
var protection_grants: int = 0
var protection_releases: int = 0
var _protection_held := false
# Per activation: the ACTUAL start and end point of every started dash.
var _dash_paths: Array[Dictionary] = []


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
	_clock = 0.0
	_dash_paths.clear()
	ctx.player.call("set_ultimate_motion_lock", true)
	# Immunity first: it covers the very first movement step of dash one.
	if ctx.player.has_method("grant_ultimate_protection"):
		ctx.player.call("grant_ultimate_protection", PROTECTION_OWNER)
		_protection_held = true
		protection_grants += 1
	_start_dash(ctx)
	_update_visuals(ctx)


func _start_dash(ctx: UltimateContext) -> void:
	_hit_ids.clear()
	_dash_start = ctx.feet()
	var started := bool(ctx.player.call("begin_ultimate_dash", ctx.aim(), float(tuning["dash_distance"]),
		float(tuning["dash_seconds"])))
	if started:
		dashes_started += 1
		phase = PHASE_DASH
		_dash_paths.append({"index": dash_index, "from": _dash_start, "to": _dash_start})
		var fx := pixel()
		if fx != null:
			fx.spawn_afterimage(ctx.player)
			fx.ribbon_begin(_dash_start)
		# ONE cue for THIS dash, now that it really started (see AUDIO).
		dash_cues += 1
		ctx.play(Catalog.sfx(id), 1.0 + PITCH_STEP * float(dash_index))
	else:
		# Never queued or retried later: that dash is simply skipped.
		dashes_refused += 1
		phase = PHASE_GAP
		gap_timer = float(tuning["gap"])


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	_clock += delta
	if phase == PHASE_DASH:
		if not bool(ctx.player.call("is_ultimate_dashing")):
			var fx := pixel()
			if fx != null:
				fx.ribbon_end()
			phase = PHASE_GAP
			gap_timer = float(tuning["gap"])
		_update_visuals(ctx)
		return
	if phase == PHASE_GAP:
		gap_timer -= delta
		if gap_timer > 0.000001:
			_update_visuals(ctx)
			return
		dash_index += 1
		if dash_index >= int(tuning["dashes"]):
			finish(ctx)
			return
		_start_dash(ctx)
	_update_visuals(ctx)


func on_dash_step(from: Vector3, to: Vector3, ctx: UltimateContext) -> void:
	if not active or phase != PHASE_DASH or not ctx.is_live():
		return
	dash_steps += 1
	if not _dash_paths.is_empty():
		_dash_paths[_dash_paths.size() - 1]["to"] = to
	var fx := pixel()
	if fx != null:
		fx.ribbon_extend(to)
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
		if not active or not ctx.is_live():
			break
	max_hits_in_dash = maxi(max_hits_in_dash, _hit_ids.size())


func _update_visuals(ctx: UltimateContext) -> void:
	# The protective rim follows the REAL ownership state (see VISUALS).
	var fx := pixel()
	if fx == null or not active:
		return
	fx.begin_live()
	if _protection_held and ctx.player != null and is_instance_valid(ctx.player) \
			and bool(ctx.player.call("is_ultimate_protected")):
		fx.show_guard(ctx.feet(), _clock)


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


func dash_paths() -> Array[Dictionary]:
	# Tests and the visual fixture: {index, from, to} of every dash that really
	# started in this activation (the body's actual start and latest position).
	return _dash_paths.duplicate(true)


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"phase": phase, "dash_index": dash_index, "dashes_started": dashes_started,
		"dashes_refused": dashes_refused, "dash_hits": dash_hits, "dash_targets_capped": dash_targets_capped,
		"max_hits_in_dash": max_hits_in_dash, "dash_steps": dash_steps, "dash_cues": dash_cues,
		"protection_held": _protection_held, "protection_grants": protection_grants,
		"protection_releases": protection_releases})
	return data
