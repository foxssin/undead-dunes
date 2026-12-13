extends Node

# ---------------------------------------------------------------------------
# HostileProjectiles: the run-owned pool and budgets of ENEMY projectiles
# (package 3c: the Bloated poison spit, a real ballistic LOB since the user's
# extension). Created ONCE by the run's CombatController (child node
# "HostileProjectiles"), bound to every Bloated through CombatController.
# track_enemy (bind_hostile_projectiles, before the enemy enters the tree),
# freed with the scene. No autoload, no timer of its own: everything moves
# from the Arena's explicit PLAYING physics step.
#
# BUDGETS (explicit; no unbounded per-shot enemy list)
#   MAX_WARNINGS (2)       simultaneous spit warnings run-wide (holders by
#                          instance id + WeakRef; dead / freed / exited holders
#                          are pruned at every query, so a dead source never
#                          keeps a slot)
#   MAX_PROJECTILES (12)   real live spit nodes (fixed pool, created once). A
#                          warning RESERVES its shot slot at its start, so a
#                          shown warning is never refused for lack of a slot.
#   MAX_PUFFS (6)          impact puff sprites (fixed pool, created once; the
#                          oldest is reused)
#   MAX_STEP (1/20 s)      motion per step: no catch-up after a hitch
#   per spit and step      ProjectileAttack3D.MAX_MOTION_PIECES (4) chords;
#                          per chord ONE world sphere cast, the capsule maths
#                          and at most one shield query: at most 12 x 4 casts
#                          per step, ONE shared sphere query / shape
# LIFECYCLE (explicit RunFlow ownership)
#   advance(delta)         the Arena's PLAYING physics step, AFTER the passive
#                          step (Scrap Guardian shields have their swept
#                          positions of the SAME step); refused while not
#                          PLAYING / secured / closed: pause, every choice and
#                          travel freeze every spit and puff (no catch-up)
#   clear_for_travel()     AREA_TRAVEL entry and the area swap: every live
#                          spit, puff, warning and reservation is dropped
#                          (nothing crosses the fade); every warning HOLDER is
#                          told at once (cancel_spit_warning: its charge,
#                          marker and state go NOW, with its cooldown); the
#                          pool stays usable
#   close()                SECURED finale, RESULT, teardown: idempotent; the
#                          same immediate cancellation; no spit flies, starts
#                          or hits afterwards
# LAUNCH (launch, the end of a holder's warning)
#   The holder passes its body point, its real spawn point and the player's
#   GROUND point it captured at the START of its warning. The lob is solved
#   here (ProjectileKernel.solve_lob) from the real spawn point to that fixed
#   point lifted by the ball radius; an invalid lob (too far after a
#   knockback, too long, too short, bad data) is refused (the holder counts a
#   cancelled attack and starts its cooldown). The body -> spawn line is
#   checked with the REAL ball radius (start overlap at both ends + one sphere
#   sweep), so a ball never starts in or behind a wall.
# EARLIEST CONTACT (resolve_segment, called by a spit's ProjectileAttack3D
# step for every motion piece p0 -> p1, which covers the time slice
# [f0, f1] of this step):
#   world   the first WORLD contact of the SPHERE of the ball's real radius
#           (ProjectileKernel.sweep_sphere_world: a grazing wall edge counts;
#           enemies are NOT in the mask: a spit passes through other enemies).
#           A descending contact at the landing height is the GROUND, any
#           other a WALL; both end the ball with a puff and nothing else
#   shield  the interceptor's earliest relative sweep against the drawn
#           shields, each shield interpolated to THIS slice [f0, f1] of its
#           step motion (never the whole frame per piece); only asked for a
#           context that may_be_intercepted() (ENEMY + interceptable) while
#           armed. Shields are real spheres: a falling ball can meet them from
#           above, nothing else is immune
#   player  the relative sweep against the player's REAL capsule (player.tscn
#           CollisionShape3D: radius, height, centre; rounded caps included),
#           the player's feet interpolated to the same slice [f0, f1]
# The smallest slice time wins; ties resolve world, then shield, then player.
# A shield is only a QUERY until it is chosen: then claim_block() consumes
# exactly one charge atomically (it may refuse: the last charge was just
# spent by an earlier spit of this step); a refused claim removes the shield
# candidate and the next earliest contact is judged instead. A wall or the
# ground in front of a shield stops the spit WITHOUT spending a charge.
# A PLAYER contact consumes the spit ONCE, always (even when immunity, Sand
# Step or an Ultimate protection refuses the effect), and only then hands it
# to the EXISTING judge (CombatController._try_contact_hit through the
# injected `judge`): protections, immunity, cures first, mutation and result
# flow exactly like a bite. A shield block never reaches the judge.
# ONE JUDGEMENT PER FLIGHT (every pool; the default pool since Fix10): the
# contact opens the ball's ONE-SHOT JUDGE OFFER first, the ball claims it on
# the judge's first question, and the release after the judge is bound to the
# flight's generation (see _hit_player_once). A reentrant hit_accepted
# listener can never take a second hit from the same ball, even with the
# global immunity cleared.
# A spit never deals damage to enemies, never splashes and never leaves a
# puddle (no hazard request exists on any path here).
#
# CONFIGURED PROFILES (package 4d, docs/ZOMBIE_FLESH_THROW.md)
# The constants above are the DEFAULT profile: an instance that is never
# configured (the run's Bloated pool, every existing fixture) keeps exactly
# the historical budgets (2 warnings / 12 shots / 6 puffs), art, callbacks and
# behaviour; every default-path line below reads capacity_* values that equal
# those constants. configure_pool() (BEFORE setup, i.e. before any slot
# exists) turns ONE instance into a different small profile. The run's
# CombatController owns exactly two instances:
#   "HostileProjectiles"  default poison profile (Bloated): 2 / 12 / 6
#   "FleshProjectiles"    flesh profile (Walker flesh throw): 2 warnings /
#                         6 flights / 4 puffs, MAX 4 start line-of-sight rays
#                         per physics step, POOLED WARNING ART
# Separate instances: a burst of flesh throws can never starve the Bloated's
# budgets and vice versa (open run total 12 poison + 6 flesh flights, 2 + 2
# warnings, 6 + 4 puffs). Both are stepped by CombatController.advance_hostile
# AFTER the same passive (Scrap Guardian) step, share the one interceptor and
# the one judge, and are cleared / closed together. The resolve loop, the lob
# solver, the spawn check, the sweeps, the tie order and the consume-once
# contract are THE SAME CODE for both (nothing copied).
# A configured launch may pass the holder's own FROZEN AttackContext (built
# at its warning start: TEAM_ENEMY, source = the holder, explicit infects /
# interceptable flags, DamageSource.NONE); a context that is not frozen, not
# ENEMY or not the holder's is refused. Without one, the launch freezes a
# context from the spec's EXPLICIT profile (profile_context, Step 7: hp_damage,
# infects, interceptable, attack_key); there is no invented default attack.
# POOLED WARNING ART (configured profiles only): capacity_warnings sets of
# three Sprite3D (charge, hint, landing marker), created ONCE at setup with
# the profile's cached art, are bound to a warning at its start (holder id +
# flight id). show_warning / follow_warning place and reveal them; every end
# (end_warning, prune, travel, close) hides them. Hiding / showing a part
# emits visibility_changed SYNCHRONOUSLY, so the 4c CANCELLATION TRANSACTION
# rules apply here too (art profiles only; the default path is untouched):
#   _hide_depth / _cancel_depth  depth counters (never bools): while > 0 no
#                  admission (try_begin_warning) and no reveal; a listener can
#                  not re-occupy a set halfway through its own hide or a sweep
#   epoch          +1 per travel clear / close
#   revalidation   after EACH revealed part the holder must still own the
#                  set for the SAME flight and answer running_method(flight);
#                  otherwise the set is hidden whole (never half shown)
#   stale callers  a failed show hides a set only while it is free or still
#                  bound to the SAME holder and flight; a sweep cancels a
#                  holder only while it still runs the saved flight
#   queued bodies  a holder queued for deletion is refused, pruned and never
#                  launched
# CONFIGURED TRANSACTIONS (package 4d fix; configured pools only, the default
# poison path is the historical one EXCEPT the judge bullet, which Fix10
# applies to every pool):
#   clear / close  _drop_everything moves the epoch FIRST and holds _drop_depth
#                  while it deactivates the balls and puffs, so a visibility
#                  listener of a part being dropped can neither be admitted
#                  nor launch into a slot the sweep already passed
#   launch         ONE transaction bound to holder, flight and epoch:
#                  1. a holder whose set is bound to ANOTHER flight that it
#                     still runs is a stale caller: refused, nothing released
#                  2. end_warning (its hide may run listeners, e.g. a travel
#                     clear) ; then the epoch must be unchanged and no sweep /
#                     hide may be underway, otherwise the launch is STALE
#                     (stale_launches) and creates nothing
#                  3. the ball's own reveal (SpitProjectile REVEAL
#                     REVALIDATION); then the epoch, the flow and the ball's
#                     generation are checked again; a ball a callback cleared
#                     stays hidden and is not counted as launched
#   judge          (EVERY pool since Fix10, the default poison pool too)
#                  _hit_player opens the ball's ONE-SHOT JUDGE OFFER (bound
#                  to its generation) before the judge; a flight that already
#                  had its offer is consumed without a second judgement. After
#                  the judge the ball is released only while it is still the
#                  SAME flight (generation): a callback that cleared the pool
#                  and reused the slot for a newer flight never loses it
#                  (stale_releases_skipped)
#   advance        not reentrant: an advance called from inside a judge /
#                  callback of this pool's own step is refused
#                  (reentrant_advances_refused)
#   puffs          a puff revealed while a callback cleared / closed the pool
#                  is hidden again at once
# ---------------------------------------------------------------------------

const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const SpitScript := preload("res://scripts/combat/spit_projectile.gd")
const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const FleshArt := preload("res://scripts/presentation/walker_flesh_art.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")

const MAX_PROJECTILES := 12
const MAX_WARNINGS := 2
const MAX_PUFFS := 6
const MAX_STEP := 0.05
const PUFF_SECONDS := 0.24
const DEFAULT_PLAYER_RADIUS := 0.45
const DEFAULT_PLAYER_HEIGHT := 1.8
# A world contact this close above the landing height, while descending, is
# the ground (presentation / diagnostics only: both end the ball the same way).
const GROUND_TOLERANCE := 0.08
const OUTCOME_WALL := &"wall"
const OUTCOME_GROUND := &"ground"
const OUTCOME_BLOCK := &"blocked"
const OUTCOME_PLAYER := &"player"
const OUTCOME_EXPIRED := &"expired"
const SPAWN_CLEARANCE := 0.05
# CONFIGURED PROFILES (see the header).
const PROFILE_POISON := &"poison"
const PROFILE_FLESH := &"flesh"
# Hard bounds of configure_pool() (nothing grows with the crowd).
const MAX_CONFIGURED_PROJECTILES := 12
const MAX_CONFIGURED_WARNINGS := 4
const MAX_CONFIGURED_PUFFS := 8
const MAX_CONFIGURED_START_RAYS := 8
# Pooled warning art placement (metres): ground lift of the hint / marker,
# hint length along the fixed aim, marker diameter.
const ART_HINT_LIFT := 0.07
const ART_HINT_LENGTH := 2.4
const ART_MARKER_SIZE := 1.0

# Profile values (see CONFIGURED PROFILES). Defaults == the historical pool.
var profile: StringName = PROFILE_POISON
var capacity_projectiles: int = MAX_PROJECTILES
var capacity_warnings: int = MAX_WARNINGS
var capacity_puffs: int = MAX_PUFFS
# Start line-of-sight rays per physics step (0 = this pool offers none).
var capacity_start_rays: int = 0
var cancel_method: StringName = &"cancel_spit_warning"
var warning_art_enabled := false
# Holder callbacks of the pooled warning art: running(flight) -> bool and the
# holder's current flight id (0 = none).
var running_method: StringName = &""
var flight_method: StringName = &""
var _configured := false

var flow: RunFlow
var player: Node3D
# func(source: Node3D) -> bool: the existing infection judge (accepted hit).
var judge: Callable = Callable()
# The run's projectile interceptor (Scrap Guardians effect) or null.
var interceptor: RefCounted = null
var closed := false
var slots: Array[Node3D] = []
var puffs: Array[Sprite3D] = []
var player_radius: float = DEFAULT_PLAYER_RADIUS
var player_height: float = DEFAULT_PLAYER_HEIGHT
var player_center_offset: float = DEFAULT_PLAYER_HEIGHT * 0.5
# instance id -> WeakRef of a warning holder; reservations follow warnings.
var _warnings: Dictionary = {}
var _player_prev := Vector3.INF
var _puff_life: Array[float] = []
var _puff_next: int = 0
# ONE shared world sphere query (and its one SphereShape3D) for every spit.
var _sphere_query: PhysicsShapeQueryParameters3D = Kernel.make_sphere_query(BODY.WORLD, 0.22)
# Diagnostics (tests, load fixtures, the debug inspector).
var steps: int = 0
var warnings_granted: int = 0
var warnings_refused: int = 0
var warnings_released: int = 0
var warnings_pruned: int = 0
var warnings_cancelled: int = 0
var pool_refused: int = 0
var launched: int = 0
var launches_refused: int = 0
var lob_refused: int = 0
var spawn_blocked: int = 0
var wall_stops: int = 0
var ground_stops: int = 0
var blocked: int = 0
var block_claims_refused: int = 0
var player_contacts: int = 0
var judged_accepted: int = 0
var expired: int = 0
var max_active: int = 0
var max_warnings: int = 0
var shape_casts: int = 0
var max_shape_casts_in_step: int = 0
var pieces_judged: int = 0
var interceptor_queries: int = 0
var puffs_shown: int = 0
var travel_clears: int = 0
var closes: int = 0
var refused_after_close: int = 0
var outcome_log: Array[Dictionary] = []
# POOLED WARNING ART state (configured art profiles only; see the header).
# Fixed parallel arrays, index = set; owner 0 = free.
var _set_owner := PackedInt64Array()
var _set_flight := PackedInt64Array()
var _set_charge: Array[Sprite3D] = []
var _set_hint: Array[Sprite3D] = []
var _set_marker: Array[Sprite3D] = []
var _hide_depth: int = 0
var _cancel_depth: int = 0
var epoch: int = 0
var _ray: PhysicsRayQueryParameters3D = null
var _ray_frame: int = -1
var _rays_this_frame: int = 0
# Diagnostics of the configured profile (tests, inspector).
var start_rays: int = 0
var start_rays_refused: int = 0
var context_refused: int = 0
var warning_shows: int = 0
var warning_follows: int = 0
var warning_show_failed: int = 0
var admissions_blocked: int = 0
var shows_blocked: int = 0
var nested_cancels: int = 0
var cancel_depth_capped: int = 0
var cancels_skipped_rearmed: int = 0
var queued_refused: int = 0
# CONFIGURED TRANSACTIONS (see the header): the drop sweep depth, the step
# guard and their diagnostics.
var _drop_depth: int = 0
var _advancing := false
var stale_launches: int = 0
var stale_releases_skipped: int = 0
var repeat_contacts_consumed: int = 0
var reentrant_advances_refused: int = 0


func configure_pool(profile_id: StringName, projectiles: int, warnings: int, puff_count: int, start_rays_per_step: int,
		cancel_callback: StringName, running_callback: StringName = &"", flight_callback: StringName = &"",
		pooled_warning_art: bool = false) -> bool:
	# See CONFIGURED PROFILES. Only BEFORE setup() (no slot exists yet) and
	# only once; every value is bounded. Returns false (nothing changes) when
	# refused, so an existing pool can never be resized under live flights.
	if _configured or not slots.is_empty() or not puffs.is_empty():
		return false
	_configured = true
	profile = profile_id if profile_id == PROFILE_FLESH else PROFILE_POISON
	capacity_projectiles = clampi(projectiles, 1, MAX_CONFIGURED_PROJECTILES)
	capacity_warnings = clampi(warnings, 1, mini(MAX_CONFIGURED_WARNINGS, capacity_projectiles))
	capacity_puffs = clampi(puff_count, 1, MAX_CONFIGURED_PUFFS)
	capacity_start_rays = clampi(start_rays_per_step, 0, MAX_CONFIGURED_START_RAYS)
	if cancel_callback != &"":
		cancel_method = cancel_callback
	running_method = running_callback
	flight_method = flight_callback
	warning_art_enabled = pooled_warning_art and running_callback != &""
	return true


func _art_billboard(id: StringName) -> Sprite3D:
	return FleshArt.billboard(id) if profile == PROFILE_FLESH else SpitArt.billboard(id)


func _art_flat(id: StringName) -> Sprite3D:
	return FleshArt.flat(id) if profile == PROFILE_FLESH else SpitArt.flat(id)


func setup(run_flow: RunFlow, actor: Node3D, judge_callable: Callable) -> void:
	flow = run_flow
	player = actor
	judge = judge_callable
	_read_player_capsule()
	if slots.is_empty():
		for index in range(capacity_projectiles):
			var spit: Node3D = SpitScript.new()
			spit.name = "Spit%d" % index
			spit.set(&"slot", index)
			# ART PROFILE (spit_projectile.gd): set before the slot enters the tree.
			spit.set(&"art_profile", profile)
			# ONE-SHOT JUDGE OFFER (spit_projectile.gd): the offer itself applies
			# to every slot (Fix10); judge_once only selects the configured-pool
			# details (claiming can_infect, generation-bound hide).
			spit.set(&"judge_once", _configured)
			add_child(spit)
			slots.append(spit)
	if puffs.is_empty():
		for index in range(capacity_puffs):
			var puff := _art_billboard(&"puff")
			puff.name = "Puff%d" % index
			puff.top_level = true
			add_child(puff)
			puffs.append(puff)
			_puff_life.append(0.0)
	if warning_art_enabled and _set_charge.is_empty():
		_build_warning_sets()


func _build_warning_sets() -> void:
	# ONE fixed set per warning slot (see POOLED WARNING ART). Every part is
	# created HIDDEN and stored before it is attached, so a child_entered_tree
	# callback can never find a partly built set.
	_set_owner.resize(capacity_warnings)
	_set_flight.resize(capacity_warnings)
	_set_owner.fill(0)
	_set_flight.fill(0)
	for index in range(capacity_warnings):
		var charge := _art_billboard(&"charge")
		charge.name = "WarnCharge%d" % index
		if profile == PROFILE_FLESH:
			# CHARGE OVERLAY (walker_flesh_art.gd): ONLY the held warning chunk
			# draws over the crowd bodies; the flying ball, its sweeps, the hint,
			# the marker and the poison art keep normal depth.
			FleshArt.overlay_charge(charge)
		var hint := _art_flat(&"hint")
		hint.name = "WarnHint%d" % index
		var marker := _art_flat(&"target")
		marker.name = "WarnMarker%d" % index
		for part: Sprite3D in [charge, hint, marker]:
			part.top_level = true
			part.visible = false
		_set_charge.append(charge)
		_set_hint.append(hint)
		_set_marker.append(marker)
	for index in range(capacity_warnings):
		add_child(_set_charge[index])
		add_child(_set_hint[index])
		add_child(_set_marker[index])


func _read_player_capsule() -> void:
	# The player's REAL hitbox (player.tscn CollisionShape3D capsule).
	if player == null or not is_instance_valid(player):
		return
	var shape_node := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return
	var capsule := shape_node.shape as CapsuleShape3D
	player_radius = capsule.radius
	player_height = capsule.height
	player_center_offset = shape_node.position.y


func capsule_axis() -> Vector2:
	# The capsule's inner axis (x = low, y = high) above the player's feet.
	var half := maxf(player_height * 0.5 - player_radius, 0.0)
	return Vector2(player_center_offset - half, player_center_offset + half)


func set_interceptor(value: RefCounted) -> void:
	interceptor = value


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


func _transaction_busy() -> bool:
	# A hide, a cancellation sweep or a drop sweep is underway (configured
	# pools; see CONFIGURED TRANSACTIONS): no admission, reveal or launch.
	return _hide_depth > 0 or _cancel_depth > 0 or _drop_depth > 0


# ------------------------------------------------------------- warnings --

func try_begin_warning(holder: Node, flight: int = 0) -> bool:
	# A Bloated asks for one of the capacity_warnings (default MAX_WARNINGS)
	# warning slots; the slot also reserves its shot's pool slot. Idempotent
	# while held. `flight` (configured art profiles): the holder's frozen
	# context flight id, bound to the warning's pooled art set.
	if not is_live():
		if closed:
			refused_after_close += 1
		warnings_refused += 1
		return false
	if holder == null or not is_instance_valid(holder) or not holder.is_inside_tree():
		warnings_refused += 1
		return false
	if warning_art_enabled:
		# CANCELLATION TRANSACTION (see the header): no admission while a set is
		# being hidden or a sweep runs; a queued body is no attacker any more.
		if _transaction_busy():
			admissions_blocked += 1
			warnings_refused += 1
			return false
		if holder.is_queued_for_deletion() or flight == 0:
			queued_refused += 1
			warnings_refused += 1
			return false
	prune_warnings()
	var key := holder.get_instance_id()
	if _warnings.has(key):
		return true
	if _warnings.size() >= capacity_warnings:
		warnings_refused += 1
		return false
	if active_count() + _warnings.size() >= capacity_projectiles:
		pool_refused += 1
		warnings_refused += 1
		return false
	if warning_art_enabled:
		var free_set := _set_of(0)
		if free_set < 0:
			# Unreachable (one set per warning slot); never grant an unshowable warning.
			warnings_refused += 1
			return false
		_set_owner[free_set] = key
		_set_flight[free_set] = flight
	_warnings[key] = weakref(holder)
	warnings_granted += 1
	max_warnings = maxi(max_warnings, _warnings.size())
	return true


func has_warning_capacity() -> bool:
	# A NON-reserving query (configured profiles check it before their start
	# ray): would try_begin_warning have room right now?
	if not is_live() or (warning_art_enabled and _transaction_busy()):
		return false
	prune_warnings()
	return _warnings.size() < capacity_warnings and active_count() + _warnings.size() < capacity_projectiles


func end_warning(holder: Object) -> bool:
	if holder == null:
		return false
	var key := holder.get_instance_id()
	var erased := _warnings.erase(key)
	if erased:
		warnings_released += 1
	if warning_art_enabled:
		# The reservation is gone BEFORE its parts are hidden: a listener of the
		# hide sees no held warning for this holder.
		var index := _set_of(key)
		if index >= 0:
			_release_set(index)
	return erased


func holds_warning(holder: Object) -> bool:
	return holder != null and _warnings.has(holder.get_instance_id())


func warning_count() -> int:
	prune_warnings()
	return _warnings.size()


func prune_warnings() -> int:
	# Dead, freed or exited holders never keep a slot (configured art
	# profiles: nor does a holder queued for deletion; its set is hidden).
	var stale: Array[int] = []
	for key: Variant in _warnings:
		var node := (_warnings[key] as WeakRef).get_ref() as Node
		if node == null or not is_instance_valid(node) or not node.is_inside_tree() or node.get(&"is_dead") == true \
				or (warning_art_enabled and node.is_queued_for_deletion()):
			stale.append(int(key))
	for key in stale:
		_warnings.erase(key)
	warnings_pruned += stale.size()
	if warning_art_enabled:
		for key in stale:
			var index := _set_of(key)
			if index >= 0:
				_release_set(index)
	return stale.size()


func _cancel_warnings() -> void:
	# Travel / close: every live holder drops its warning NOW (state, charge,
	# marker; cooldown), not at its next enemy tick. The dictionary is emptied
	# first, so a holder's own end_warning() call finds nothing left.
	if warning_art_enabled:
		_cancel_art_warnings()
		return
	var holders: Array[Node] = []
	for key: Variant in _warnings:
		var node := (_warnings[key] as WeakRef).get_ref() as Node
		if node != null and is_instance_valid(node):
			holders.append(node)
	_warnings.clear()
	for holder in holders:
		if holder.has_method(cancel_method):
			holder.call(cancel_method)
			warnings_cancelled += 1


func _cancel_art_warnings() -> void:
	# The CANCELLATION TRANSACTION of a configured art profile (see the
	# header), bounded and reentry-safe:
	#   1. the epoch moves first; admission and reveals close (_cancel_depth,
	#      a depth counter: a nested clear / close never reopens them)
	#   2. every holder is SNAPSHOTTED (weak ref + flight) before anything is
	#      released, then every reservation is dropped and every set hidden
	#   3. snapshotted holders are cancelled through their weak refs only while
	#      they still run the SAVED flight (a stale sweep never cancels a newer
	#      warning); their own end_warning() finds nothing left (idempotent)
	#   4. a final sweep re-hides every set, then the guard closes
	epoch += 1
	if _cancel_depth >= capacity_warnings * 3 + 2:
		# Unreachable by the real hide sequence (one nesting per pooled part at
		# most); the enclosing sweeps still release and hide everything.
		cancel_depth_capped += 1
		return
	if _cancel_depth > 0:
		nested_cancels += 1
	_cancel_depth += 1
	var saved_refs: Array[WeakRef] = []
	var saved_flights := PackedInt64Array()
	for key: Variant in _warnings:
		saved_refs.append(_warnings[key] as WeakRef)
		var index := _set_of(int(key))
		saved_flights.append(_set_flight[index] if index >= 0 else 0)
	_warnings.clear()
	for index in range(_set_owner.size()):
		_release_set(index)
	for item in range(saved_refs.size()):
		var holder := saved_refs[item].get_ref() as Node
		if holder == null or not is_instance_valid(holder) or not holder.has_method(cancel_method):
			continue
		if flight_method != &"" and holder.has_method(flight_method):
			var current := int(holder.call(flight_method))
			if current != 0 and current != saved_flights[item]:
				cancels_skipped_rearmed += 1
				continue
		holder.call(cancel_method)
		warnings_cancelled += 1
	for index in range(_set_owner.size()):
		_release_set(index)
	_cancel_depth -= 1


# -------------------------------------------------- pooled warning art --
# Configured art profiles only (see the header POOLED WARNING ART).

func _set_of(owner_id: int) -> int:
	for index in range(_set_owner.size()):
		if _set_owner[index] == owner_id:
			return index
	return -1


func _release_set(index: int) -> void:
	# Frees the set FIRST (a listener of the hide sees it unowned), then hides
	# every part on its own (a missing / freed part is skipped). Idempotent.
	if index < 0 or index >= _set_owner.size():
		return
	_set_owner[index] = 0
	_set_flight[index] = 0
	_hide_depth += 1
	if is_instance_valid(_set_charge[index]) and _set_charge[index].visible:
		_set_charge[index].visible = false
	if is_instance_valid(_set_hint[index]) and _set_hint[index].visible:
		_set_hint[index].visible = false
	if is_instance_valid(_set_marker[index]) and _set_marker[index].visible:
		_set_marker[index].visible = false
	_hide_depth -= 1


func _release_if_owned(index: int, holder_id: int, flight: int) -> void:
	# A failed show / follow: hide only a set that is free or still bound to
	# the SAME holder and flight (never a newer warning's set).
	if index < 0 or index >= _set_owner.size():
		return
	if _set_owner[index] == 0 or (_set_owner[index] == holder_id and _set_flight[index] == flight):
		_release_set(index)


func _set_valid(index: int) -> bool:
	return index >= 0 and index < _set_owner.size() and is_instance_valid(_set_charge[index]) \
		and is_instance_valid(_set_hint[index]) and is_instance_valid(_set_marker[index])


func _holder_runs(index: int, holder: Node, holder_id: int, flight: int) -> bool:
	# The ONE revalidation after every callback boundary of a reveal.
	return is_live() and _set_valid(index) and _set_owner[index] == holder_id and _set_flight[index] == flight \
		and holder != null and is_instance_valid(holder) and holder.is_inside_tree() \
		and not holder.is_queued_for_deletion() and bool(holder.call(running_method, flight))


func _place_set(index: int, feet: Vector3, charge_point: Vector3, aim: Vector3, target: Vector3, progress: float,
		body_radius: float) -> void:
	# Placement only (no visibility change, so no callback): the held chunk at
	# the hand, the hint from the body towards the FIXED target (never past
	# it), the landing marker ON the fixed ground point.
	var charge := _set_charge[index]
	var hint := _set_hint[index]
	var marker := _set_marker[index]
	var amount := clampf(progress, 0.0, 1.0)
	charge.global_position = charge_point
	charge.scale = Vector3.ONE * (0.55 + 0.6 * amount)
	charge.modulate = Color(1.0, 1.0, 1.0, 0.75 + 0.25 * amount)
	var yaw := atan2(aim.z, aim.x)
	var reach := ART_HINT_LENGTH
	if target.is_finite():
		var gap := Vector2(target.x - feet.x, target.z - feet.z).length() - body_radius
		reach = clampf(gap - ART_MARKER_SIZE * 0.5, 0.4, ART_HINT_LENGTH)
	var start := feet + aim * (body_radius + reach * 0.5)
	hint.global_transform = Transform3D(SpitArt.flat_basis(yaw), Vector3(start.x, feet.y + ART_HINT_LIFT, start.z))
	hint.scale = Vector3(reach / (32.0 * SpitArt.PIXEL), 1.0, 1.0)
	hint.modulate = Color(1.0, 1.0, 1.0, 0.45 + 0.55 * amount)
	if target.is_finite():
		var pulse := 1.0 + 0.08 * sin(amount * TAU * 2.0)
		marker.global_transform = Transform3D(SpitArt.flat_basis(0.0),
			Vector3(target.x, target.y + ART_HINT_LIFT + 0.01, target.z))
		marker.scale = Vector3.ONE * (ART_MARKER_SIZE / (16.0 * SpitArt.PIXEL)) * pulse
		marker.modulate = Color(1.0, 1.0, 1.0, 0.65 + 0.35 * amount)


func _reveal_part(part: Sprite3D, index: int, holder: Node, holder_id: int, flight: int) -> bool:
	# Shows ONE part, then revalidates (visibility_changed may have ended the
	# warning synchronously). On failure the set is hidden whole.
	if not is_instance_valid(part):
		_release_if_owned(index, holder_id, flight)
		return false
	if not part.visible:
		part.visible = true
	if _holder_runs(index, holder, holder_id, flight):
		return true
	_release_if_owned(index, holder_id, flight)
	return false


func show_warning(holder: Node, flight: int, charge_point: Vector3, aim: Vector3, target: Vector3, progress: float,
		body_radius: float) -> bool:
	# Places and reveals the holder's set for THIS windup step. false = the
	# warning can not be shown (no set, other flight, a missing part, a sweep or
	# hide underway, a callback ended it): the holder cancels its own flight.
	if not warning_art_enabled or holder == null or not is_instance_valid(holder):
		return false
	if _transaction_busy():
		shows_blocked += 1
		return false
	var holder_id := holder.get_instance_id()
	var index := _set_of(holder_id)
	if index < 0 or _set_flight[index] != flight or not _holder_runs(index, holder, holder_id, flight):
		warning_show_failed += 1
		_release_if_owned(index, holder_id, flight)
		return false
	var feet := (holder as Node3D).global_position if holder is Node3D else charge_point
	_place_set(index, feet, charge_point, aim, target, progress, body_radius)
	if not _reveal_part(_set_charge[index], index, holder, holder_id, flight) \
			or not _reveal_part(_set_hint[index], index, holder, holder_id, flight) \
			or not _reveal_part(_set_marker[index], index, holder, holder_id, flight):
		warning_show_failed += 1
		return false
	warning_shows += 1
	return true


func follow_warning(holder: Node, flight: int, charge_point: Vector3, aim: Vector3, target: Vector3, progress: float,
		body_radius: float) -> bool:
	# POST-MOVE placement of a shown set (knockback / pull moved the body):
	# placement only, no reveal, no clock, no cue. false = no longer owned.
	if not warning_art_enabled or holder == null or not is_instance_valid(holder):
		return false
	var holder_id := holder.get_instance_id()
	var index := _set_of(holder_id)
	if index < 0 or _set_flight[index] != flight or not _set_valid(index):
		return false
	var feet := (holder as Node3D).global_position if holder is Node3D else charge_point
	_place_set(index, feet, charge_point, aim, target, progress, body_radius)
	warning_follows += 1
	return true


func warning_parts_of(holder: Object) -> Array[bool]:
	# Diagnostics: [charge, hint, marker] visibility of the holder's set (all
	# false when it holds none). A new array per call; tests only.
	var result: Array[bool] = [false, false, false]
	if holder == null or not warning_art_enabled:
		return result
	var index := _set_of(holder.get_instance_id())
	if index < 0:
		return result
	result[0] = is_instance_valid(_set_charge[index]) and _set_charge[index].visible
	result[1] = is_instance_valid(_set_hint[index]) and _set_hint[index].visible
	result[2] = is_instance_valid(_set_marker[index]) and _set_marker[index].visible
	return result


func warning_part(holder: Object, part: int) -> Sprite3D:
	# Diagnostics / visual A-B proofs: 0 charge, 1 hint, 2 marker (or null).
	if holder == null or not warning_art_enabled:
		return null
	var index := _set_of(holder.get_instance_id())
	if index < 0:
		return null
	var parts: Array[Sprite3D] = _set_charge if part == 0 else (_set_hint if part == 1 else _set_marker)
	if not is_instance_valid(parts[index]):
		return null
	return parts[index]


func visible_warning_parts() -> int:
	# Index-based (a part freed by someone else is skipped, never assigned).
	var count := 0
	for index in range(_set_owner.size()):
		if is_instance_valid(_set_charge[index]) and _set_charge[index].visible:
			count += 1
		if is_instance_valid(_set_hint[index]) and _set_hint[index].visible:
			count += 1
		if is_instance_valid(_set_marker[index]) and _set_marker[index].visible:
			count += 1
	return count


func warning_set_count() -> int:
	return _set_charge.size()


func held_set_count() -> int:
	var count := 0
	for index in range(_set_owner.size()):
		if _set_owner[index] != 0:
			count += 1
	return count


# ------------------------------------------------------- start line of sight --

func start_line_clear(from: Vector3, to: Vector3) -> int:
	# A configured profile's ONE world ray before a start. 1 = clear,
	# 0 = blocked, -1 = refused (the per-step cap capacity_start_rays, no
	# space, or a pool that offers no start rays): the caller retries later.
	if capacity_start_rays <= 0 or not is_live():
		start_rays_refused += 1
		return -1
	var frame := Engine.get_physics_frames()
	if frame != _ray_frame:
		_ray_frame = frame
		_rays_this_frame = 0
	if _rays_this_frame >= capacity_start_rays:
		start_rays_refused += 1
		return -1
	var space := _space()
	if space == null or not from.is_finite() or not to.is_finite():
		start_rays_refused += 1
		return -1
	_rays_this_frame += 1
	start_rays += 1
	if _ray == null:
		_ray = PhysicsRayQueryParameters3D.new()
		_ray.collide_with_areas = false
		_ray.collide_with_bodies = true
		_ray.collision_mask = BODY.WORLD
		_ray.hit_from_inside = true
	_ray.from = from
	_ray.to = to
	return 1 if space.intersect_ray(_ray).is_empty() else 0


# ---------------------------------------------------------------- launch --

func launch(holder: Node, body_point: Vector3, spawn_point: Vector3, ground_point: Vector3, spec: Resource,
		frozen_attack: AttackContext = null) -> bool:
	# The warning of `holder` completed: ONE lob leaves the REAL spawn point
	# for the FIXED ground point captured at the warning's start (see LAUNCH).
	# The holder's warning (and its reservation) ends here in every case
	# (configured pools: except for a stale caller, see CONFIGURED
	# TRANSACTIONS). `frozen_attack` (CONFIGURED PROFILES): the holder's own
	# frozen context.
	if _configured and _stale_flight_caller(holder, frozen_attack):
		# A caller of an OLDER flight while the holder already runs a newer
		# warning: that warning (and its set) is left untouched.
		stale_launches += 1
		launches_refused += 1
		return false
	var start_epoch := epoch
	var held := end_warning(holder)
	if _configured and (epoch != start_epoch or _transaction_busy()):
		# CALLBACK BOUNDARY: the hide inside end_warning ran a listener that
		# cleared / closed this pool (or a sweep is still underway): this launch
		# belongs to a dropped epoch and creates nothing.
		stale_launches += 1
		launches_refused += 1
		return false
	if not is_live():
		if closed:
			refused_after_close += 1
		launches_refused += 1
		return false
	if not held or holder == null or not is_instance_valid(holder) or holder.get(&"is_dead") == true or spec == null:
		launches_refused += 1
		return false
	if warning_art_enabled and holder.is_queued_for_deletion():
		queued_refused += 1
		launches_refused += 1
		return false
	if frozen_attack != null and (not frozen_attack.frozen or not frozen_attack.is_enemy()
			or frozen_attack.source_id != holder.get_instance_id()):
		context_refused += 1
		launches_refused += 1
		return false
	var ball_radius := float(spec.get(&"radius"))
	var lob := Kernel.solve_lob(spawn_point, ground_point + Vector3.UP * ball_radius, float(spec.get(&"speed")),
		float(spec.get(&"launch_angle_degrees")), float(spec.get(&"lifetime")), float(spec.get(&"max_distance")))
	if lob.is_empty():
		lob_refused += 1
		launches_refused += 1
		return false
	if not _spawn_clear(body_point, spawn_point, ball_radius):
		spawn_blocked += 1
		launches_refused += 1
		return false
	var spit := _free_slot()
	if spit == null:
		pool_refused += 1
		launches_refused += 1
		return false
	var attack: AttackContext = frozen_attack
	if attack == null:
		# PLAYER HIT PROFILE (Step 7): no invented default attack. The ball's
		# profile is frozen NOW from the launching module's EXPLICIT data
		# (SpitAttack hp_damage / infects / interceptable / attack_key); a spec
		# without them launches a harmless ball (0 HP, no infection), which the
		# judge refuses before any side effect.
		attack = profile_context(holder, spec)
	if not _configured:
		# The default (poison) path, unchanged.
		spit.call(&"launch", self, lob, ball_radius, attack)
		launched += 1
		max_active = maxi(max_active, active_count())
		return true
	var expected := int(spit.get(&"generation")) + 1
	var revealed := bool(spit.call(&"launch", self, lob, ball_radius, attack))
	# CALLBACK BOUNDARY: the ball's reveal may have run listeners.
	var same_flight := int(spit.get(&"generation")) == expected and bool(spit.get(&"active"))
	if not revealed or not same_flight or epoch != start_epoch or not is_live():
		if same_flight:
			# Still this launch's ball, but its epoch / flow is gone: drop it.
			spit.call(&"deactivate")
		stale_launches += 1
		launches_refused += 1
		return false
	launched += 1
	max_active = maxi(max_active, active_count())
	return true


static func profile_context(holder: Node, spec: Resource) -> AttackContext:
	# The frozen TEAM_ENEMY context of a default-path launch, built ONLY from
	# the module's explicit fields (see launch). Missing / invalid values are
	# neutral: 0 HP, no infection, not interceptable unless the module says so.
	var raw_damage: Variant = spec.get(&"hp_damage") if spec != null else null
	var damage := float(raw_damage) if (raw_damage is float or raw_damage is int) and is_finite(float(raw_damage)) else 0.0
	# Custom module fields are read through Resource.get() and are therefore
	# Variant: only a genuine bool `true` counts (an int 1, a String "true" or a
	# missing field stays neutral). Explicit `: bool` keeps the strict parser
	# from having to infer a type out of a Variant comparison.
	var raw_infects: Variant = spec.get(&"infects") if spec != null else null
	var infects: bool = raw_infects is bool and bool(raw_infects)
	var raw_intercept: Variant = spec.get(&"interceptable") if spec != null else null
	var intercept: bool = raw_intercept is bool and bool(raw_intercept)
	var raw_key: Variant = spec.get(&"attack_key") if spec != null else null
	var key: StringName = StringName(raw_key) if raw_key is StringName or raw_key is String else &""
	return AttackContext.new(AttackContext.TEAM_ENEMY, holder.get_instance_id(), 0, DamageSource.NONE, infects,
		intercept, &"", key, null, damage)


func _stale_flight_caller(holder: Node, frozen_attack: AttackContext) -> bool:
	# Launch step 1 (CONFIGURED TRANSACTIONS): the holder's set is bound to
	# ANOTHER flight than the caller's frozen context AND the holder still runs
	# that other flight. A pure query (the holder's running callback answers
	# from its own state).
	if not warning_art_enabled or frozen_attack == null or holder == null or not is_instance_valid(holder):
		return false
	var index := _set_of(holder.get_instance_id())
	if index < 0 or _set_flight[index] == frozen_attack.flight_id:
		return false
	return running_method != &"" and holder.has_method(running_method) \
		and bool(holder.call(running_method, _set_flight[index]))


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	return player.get_world_3d().direct_space_state


func _spawn_clear(body_point: Vector3, spawn_point: Vector3, ball_radius: float) -> bool:
	# The REAL ball from the body to the spawn point: no start overlap at
	# either end and no wall in between (three queries, launch only).
	var space := _space()
	if space == null:
		return false
	shape_casts += 3
	if Kernel.sphere_overlaps(space, _sphere_query, ball_radius, body_point) \
			or Kernel.sphere_overlaps(space, _sphere_query, ball_radius, spawn_point):
		return false
	return Kernel.sweep_sphere_world(space, _sphere_query, ball_radius, body_point, spawn_point) < 0.0


func _free_slot() -> Node3D:
	for spit in slots:
		if not bool(spit.get(&"active")):
			return spit
	return null


func active_count() -> int:
	var count := 0
	for spit in slots:
		if bool(spit.get(&"active")):
			count += 1
	return count


func reserved_count() -> int:
	return _warnings.size()


# ------------------------------------------------------------------- step --

func advance(delta: float) -> void:
	# One PLAYING physics step (Arena PHYSICS ORDER, after the passives).
	if not is_live():
		return
	if _configured and _advancing:
		# CONFIGURED TRANSACTIONS (advance): a judge / callback inside this
		# pool's own step never steps the balls a second time.
		reentrant_advances_refused += 1
		return
	var step := clampf(delta, 0.0, MAX_STEP)
	if step <= 0.0 or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	steps += 1
	prune_warnings()
	if not _player_prev.is_finite():
		_player_prev = player.global_position
	var casts_before := shape_casts
	_advancing = _configured
	for spit in slots:
		if not is_live():
			break
		if bool(spit.get(&"active")):
			spit.call(&"step_flight", step)
			if bool(spit.get(&"active")):
				spit.call(&"refresh_presentation")
	_advancing = false
	max_shape_casts_in_step = maxi(max_shape_casts_in_step, shape_casts - casts_before)
	_advance_puffs(step)
	if is_instance_valid(player):
		_player_prev = player.global_position


func resolve_segment(spit: Node3D, from: Vector3, to: Vector3, f0: float = 0.0, f1: float = 1.0) -> bool:
	# See EARLIEST CONTACT. [f0, f1] = this piece's slice of the step. true =
	# the spit flies on (commit the piece).
	if not is_live() or spit == null or not bool(spit.get(&"active")):
		return false
	pieces_judged += 1
	var attack: AttackContext = spit.get(&"context")
	var spit_radius := float(spit.get(&"radius"))
	# World: the real sphere of the ball.
	shape_casts += 1
	var wall_t := Kernel.sweep_sphere_world(_space(), _sphere_query, spit_radius, from, to)
	# Player: the real capsule on this slice.
	var player_t := player_toi(from, to, spit_radius, f0, f1)
	# Shield: only an interceptable ENEMY flight while the interceptor is armed.
	var shield := Vector2(Kernel.NO_HIT, -1.0)
	if attack != null and attack.may_be_intercepted() and interceptor != null \
			and bool(interceptor.call(&"is_armed")):
		interceptor_queries += 1
		shield = interceptor.call(&"earliest_intercept", from, to, spit_radius, f0, f1)
	# Pick the earliest; a refused claim drops the shield candidate.
	for _attempt in range(2):
		var shield_t := shield.x
		var wall_first := wall_t >= 0.0 and (shield_t < 0.0 or wall_t <= shield_t) and (player_t < 0.0 or wall_t <= player_t)
		if wall_first:
			var point := Kernel.lerp_point(from, to, wall_t)
			var ground_limit := float(spit.get(&"ground_y")) + spit_radius + GROUND_TOLERANCE
			release(spit, OUTCOME_GROUND if to.y < from.y and point.y <= ground_limit else OUTCOME_WALL, point)
			return false
		var shield_first := shield_t >= 0.0 and (player_t < 0.0 or shield_t <= player_t)
		if shield_first:
			var point := Kernel.lerp_point(from, to, shield_t)
			if bool(interceptor.call(&"claim_block", attack.flight_id, int(shield.y), point)):
				blocked += 1
				release(spit, OUTCOME_BLOCK, point)
				return false
			block_claims_refused += 1
			shield = Vector2(Kernel.NO_HIT, -1.0)
			continue
		if player_t >= 0.0:
			_hit_player(spit, Kernel.lerp_point(from, to, player_t))
			return false
		return true
	return true


func player_toi(from: Vector3, to: Vector3, spit_radius: float, f0: float = 0.0, f1: float = 1.0) -> float:
	# The REAL capsule (rounded caps) whose feet move along THIS slice [f0, f1]
	# of the player's step motion (previous -> current position).
	if player == null or not is_instance_valid(player):
		return Kernel.NO_HIT
	var now := player.global_position
	var before := _player_prev if _player_prev.is_finite() else now
	var axis := capsule_axis()
	return Kernel.sweep_capsule_toi(from, to, before.lerp(now, clampf(f0, 0.0, 1.0)), before.lerp(now, clampf(f1, 0.0, 1.0)),
		axis.x, axis.y, player_radius + spit_radius)


func _hit_player(spit: Node3D, point: Vector3) -> void:
	# The physical contact consumes this spit ONCE, whatever the judge says.
	# Fix10: EVERY pool, the default poison pool included, judges through the
	# flight's ONE-SHOT JUDGE OFFER and the generation-bound release below.
	# The old default path only set `judging` before the judge, so a
	# hit_accepted listener that cleared the immunity could make the same ball
	# hit twice, and a listener that cleared + relaunched this slot lost the
	# newer flight to the old contact's release.
	_hit_player_once(spit, point)


func _hit_player_once(spit: Node3D, point: Vector3) -> void:
	# Every pool (see CONFIGURED TRANSACTIONS, judge; default pool since
	# Fix10): the SAME judge call, but the flight's ONE offer is opened first
	# and the release after the judge is bound to this flight's generation.
	# CLAIM / CLEANUP ORDER
	#   1. remember the flight (generation) that touched the player
	#   2. open its one offer; a flight that already had it is only consumed
	#   3. the judge: the ball's current_player_attack() claims the offer
	#      before RunState / feedback / hit_accepted (SpitProjectile)
	#   4. release ONLY while the slot still holds the remembered flight
	var generation := int(spit.get(&"generation"))
	if not bool(spit.call(&"open_judge_offer")):
		# REPEAT GATE: this flight already had its judgement (a reentrant
		# step reached it again): consumed, never judged twice.
		repeat_contacts_consumed += 1
		release(spit, OUTCOME_PLAYER, point)
		return
	player_contacts += 1
	var accepted := false
	if judge.is_valid():
		accepted = bool(judge.call(spit))
	if accepted:
		judged_accepted += 1
	# CALLBACK BOUNDARY (generation gate): the judge's feedback / hit_accepted
	# listeners may have ended the run, cleared the pool or even relaunched
	# this slot. A NEWER flight in the slot is never released, hidden or
	# puffed by this older contact; an ended / cleared same flight is already
	# inactive, so release() below does nothing for it.
	if int(spit.get(&"generation")) != generation:
		stale_releases_skipped += 1
		return
	release(spit, OUTCOME_PLAYER, point)


func release(spit: Node3D, outcome: StringName, point: Vector3) -> void:
	if spit == null or not bool(spit.get(&"active")):
		return
	if outcome == OUTCOME_EXPIRED:
		expired += 1
	elif outcome == OUTCOME_WALL:
		wall_stops += 1
	elif outcome == OUTCOME_GROUND:
		ground_stops += 1
	var attack: AttackContext = spit.get(&"context")
	outcome_log.append({"outcome": outcome, "point": point, "flight": attack.flight_id if attack != null else 0,
		"source": attack.source_id if attack != null else 0, "slot": int(spit.get(&"slot")),
		"travelled": float(spit.get(&"travelled")), "age": float(spit.get(&"age")),
		"generation": int(spit.get(&"generation"))})
	if outcome_log.size() > 32:
		outcome_log.remove_at(0)
	var release_epoch := epoch
	spit.call(&"deactivate")
	# Configured pools: a hide listener of the ball that cleared the pool
	# leaves no puff behind (CONFIGURED TRANSACTIONS, puffs).
	if (outcome == OUTCOME_WALL or outcome == OUTCOME_GROUND or outcome == OUTCOME_PLAYER) and not closed \
			and (not _configured or epoch == release_epoch):
		_show_puff(point)


# ----------------------------------------------------------------- puffs --

func _show_puff(point: Vector3) -> void:
	# A short pixel puff (presentation only): the oldest of MAX_PUFFS reused.
	if puffs.is_empty() or not point.is_finite():
		return
	var index := _puff_next
	_puff_next = (_puff_next + 1) % puffs.size()
	var puff := puffs[index]
	puff.global_position = point
	puff.scale = Vector3.ONE * 0.7
	puff.modulate = Color(1, 1, 1, 1)
	var puff_epoch := epoch
	puff.visible = true
	if _configured and (closed or epoch != puff_epoch):
		# CALLBACK BOUNDARY: the reveal's listener cleared / closed the pool.
		_puff_life[index] = 0.0
		if is_instance_valid(puff) and puff.visible:
			puff.visible = false
		return
	_puff_life[index] = PUFF_SECONDS
	puffs_shown += 1


func _advance_puffs(step: float) -> void:
	for index in range(puffs.size()):
		if _puff_life[index] <= 0.0:
			continue
		_puff_life[index] = maxf(_puff_life[index] - step, 0.0)
		var left := _puff_life[index] / PUFF_SECONDS
		var puff := puffs[index]
		puff.scale = Vector3.ONE * (0.7 + 0.8 * (1.0 - left))
		puff.modulate = Color(1, 1, 1, left)
		puff.visible = left > 0.0


func visible_puffs() -> int:
	var count := 0
	for puff in puffs:
		if puff.visible:
			count += 1
	return count


# -------------------------------------------------------------- lifecycle --

func _drop_everything() -> void:
	# Configured pools: the epoch moves FIRST and _drop_depth closes admission,
	# reveals and launches while balls and puffs are hidden (see CONFIGURED
	# TRANSACTIONS); the warning sweep below holds its own depth.
	if _configured:
		epoch += 1
		_drop_depth += 1
	for spit in slots:
		if bool(spit.get(&"active")):
			spit.call(&"deactivate")
	for index in range(puffs.size()):
		_puff_life[index] = 0.0
		puffs[index].visible = false
	if _configured:
		_drop_depth -= 1
	_cancel_warnings()
	_player_prev = Vector3.INF


func clear_for_travel() -> void:
	travel_clears += 1
	_drop_everything()


func close() -> void:
	if closed:
		# Configured art profiles: a close nested inside a running sweep (a
		# listener of a part being hidden) still leaves every set free and
		# hidden when it returns (one more bounded sweep). Default: unchanged.
		if warning_art_enabled and _cancel_depth > 0:
			_cancel_art_warnings()
		return
	closed = true
	closes += 1
	_drop_everything()


func _exit_tree() -> void:
	close()


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for spit in slots:
		if spit.visible:
			result.append(spit)
	return result


func projectile_records() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for spit in slots:
		if bool(spit.get(&"active")):
			var attack: AttackContext = spit.get(&"context")
			result.append({"slot": int(spit.get(&"slot")), "position": spit.global_position,
				"direction": spit.get(&"direction"), "velocity": spit.call(&"velocity"),
				"target": spit.get(&"lob_target"), "flight_time": float(spit.get(&"lob_time")),
				"gravity": float(spit.get(&"lob_gravity")), "rise": float(spit.get(&"lob_rise")),
				"age": float(spit.get(&"age")), "travelled": float(spit.get(&"travelled")),
				"lifetime": float(spit.get(&"lifetime")), "flight": attack.flight_id if attack != null else 0,
				"source": attack.source_id if attack != null else 0, "generation": int(spit.get(&"generation"))})
	return result


func snapshot() -> Dictionary:
	return {"closed": closed, "active": active_count(), "warnings": _warnings.size(), "steps": steps,
		"warnings_granted": warnings_granted, "warnings_refused": warnings_refused,
		"warnings_released": warnings_released, "warnings_pruned": warnings_pruned,
		"warnings_cancelled": warnings_cancelled, "pool_refused": pool_refused, "launched": launched,
		"launches_refused": launches_refused, "lob_refused": lob_refused, "spawn_blocked": spawn_blocked,
		"wall_stops": wall_stops, "ground_stops": ground_stops, "blocked": blocked,
		"block_claims_refused": block_claims_refused, "player_contacts": player_contacts,
		"judged_accepted": judged_accepted, "expired": expired, "max_active": max_active,
		"max_warnings": max_warnings, "shape_casts": shape_casts, "max_shape_casts_in_step": max_shape_casts_in_step,
		"pieces_judged": pieces_judged, "interceptor_queries": interceptor_queries, "puffs_shown": puffs_shown,
		"puffs_visible": visible_puffs(), "travel_clears": travel_clears, "closes": closes,
		"refused_after_close": refused_after_close, "pool_size": slots.size(), "puff_pool": puffs.size(),
		"profile": profile, "capacity_projectiles": capacity_projectiles, "capacity_warnings": capacity_warnings,
		"capacity_start_rays": capacity_start_rays, "reserved": _warnings.size(), "start_rays": start_rays,
		"start_rays_refused": start_rays_refused, "context_refused": context_refused, "queued_refused": queued_refused,
		"warning_sets": _set_charge.size(), "held_sets": held_set_count(), "visible_warning_parts": visible_warning_parts(),
		"warning_shows": warning_shows, "warning_follows": warning_follows, "warning_show_failed": warning_show_failed,
		"admissions_blocked": admissions_blocked, "shows_blocked": shows_blocked, "nested_cancels": nested_cancels,
		"cancel_depth_capped": cancel_depth_capped, "cancels_skipped_rearmed": cancels_skipped_rearmed, "epoch": epoch,
		"stale_launches": stale_launches, "stale_releases_skipped": stale_releases_skipped,
		"repeat_contacts_consumed": repeat_contacts_consumed, "reentrant_advances_refused": reentrant_advances_refused}
