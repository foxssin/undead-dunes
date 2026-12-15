extends Node

# ---------------------------------------------------------------------------
# EnemyMeleeService: the run-owned BUDGET, WARNING POOL and HIT RESOLVER of the
# enemy melee attacks (docs/ARCHITECTURE.md "Enemy melee"). Created ONCE by the
# run's CombatController (child node "EnemyMelee"), bound to every enemy
# through CombatController.track_enemy (bind_enemy_melee, BEFORE the enemy
# enters the tree); only actors with an EnemyDefinition.melee_attack module
# use it. No autoload, no timer of its own: actors advance their OWN attack
# clocks in their physics step, the Arena's PLAYING step resolves hits here.
#
# OWNERSHIP
#   actor (enemy.gd ENEMY MELEE)  its AttackPhase clock, its MeleeCombo (aim,
#                                 windows, span / accepted-hit ledgers), its
#                                 frozen AttackContext, its body pose
#   this service                  the run-wide slot budget, the pooled warning
#                                 sprites, the world line-of-sight queries and
#                                 the ONE resolution pass per PLAYING step
#   CombatController              the ONE infection judge (_try_contact_hit):
#                                 RunFlow, Sand Step / Ultimate protection,
#                                 debug guard, immunity, cures first, infection
#                                 / worsening / result, audio / HUD / rumble
# BUDGETS (explicit; nothing grows with the crowd)
#   MAX_SLOTS (6)            simultaneously BOUND melee attacks run-wide: a slot
#                            is taken at the WINDUP start and released at the
#                            END OF THE STRIKE (ACTIVE -> RECOVERY); recovery
#                            and cooldown are the actor's own. Holders are kept
#                            by instance id + WeakRef in fixed arrays; dead,
#                            freed or exited holders are pruned at every query
#                            (no permanent slot). A refused start waits the
#                            actor's retry (0.25 s + a deterministic per-instance
#                            stagger), so freed slots rotate between actors.
#   warnings                 ONE pooled ground sector + ONE pooled strike accent
#                            per slot (12 Sprite3D created once at setup; the
#                            textures are the shared EnemyMeleeArt caches). A
#                            slot always owns its warning, so a granted attack is
#                            always shown; a warning that cannot be shown (a
#                            pool part freed by someone else, a callback ending
#                            it) cancels the attack: no unseen strike can hit.
#                            The GROUND SECTOR is that mandatory warning for
#                            every profile.
#   ACCENT PROFILE GATE      (user-authorized Scarab side-coordination change) the billboard
#                            strike accent above the attacker is drawn only for
#                            profiles NOT listed in ACCENTLESS_PROFILES. The
#                            Scarab (its closing-pincers billboard) is listed:
#                            its bites show the ground sector, the real model /
#                            lunge, the cues and the same slot budget and hit
#                            judgement, but no accent. The gate is a
#                            PRESENTATION choice only: an absent accent is never
#                            a failed show (it cannot cancel a valid strike),
#                            no transparent stand-in is drawn, and the pooled
#                            accent of an accentless strike is HIDDEN first (a
#                            stale accent left by an earlier holder of the slot
#                            can never stay visible). Walker / Runner / Tank
#                            accents are unchanged.
#   MAX_START_RAYS_PER_STEP  (4) start line-of-sight rays per physics step;
#                            beyond that a start is refused (retry)
#   resolution rays          at most ONE ray per real CANDIDATE (span inside a
#                            window AND inside reach / arc / height), i.e. at
#                            most MAX_SLOTS per step
# These queries are combat checks of a few actors next to the player. They
# never touch, use or bypass the terrain steering probe budget
# (TerrainSteeringBudget): no steering probe is made here.
# RESOLUTION (resolve, from CombatController.poll_contact_hits, i.e. the
# Arena's PLAYING physics step AFTER CureController.collect_touching: cures
# first). For each held slot (fixed order, at most MAX_SLOTS):
#   1. the holder claims its CURRENT strike span once (MeleeCombo.claim_span:
#      ACTIVE, inside a hit window, no accepted hit in this combo, same target
#      id) and checks the geometry from its REAL current position to the
#      player's REAL current position (melee_strike_candidate)
#   2. ONE world ray (layer WORLD) from the attacker's strike height to the
#      player's capsule centre; a wall in between protects
#   3. the judge (CombatController.judge_melee_hit) with the frozen context;
#      it opens the offer through the holder's live gate
#      (begin_melee_judgement: context, window, slot, ledger, live, not
#      queued for deletion) and, when register_hit ACCEPTS, marks the
#      holder's accepted-hit ledger (one per combo) BEFORE its cure / HUD /
#      audio / hit_accepted callbacks. This service touches the holder no
#      more after the judge returned.
# Nothing is queued: a span that was refused or skipped is gone; nothing is
# ever delivered later (protection end, immunity end, a closed run).
# A pass judges only the slots held when it began (snapshot of ids and
# flights) and stops when the lifecycle EPOCH changed under it (a callback
# travelled or closed): work admitted during the pass waits for the next.
# Holders QUEUED FOR DELETION are pruned like dead ones (admission, pruning,
# resolution) before the deferred removal.
# LIFECYCLE (explicit RunFlow ownership, like HostileProjectiles)
#   is_live()           not closed, PLAYING, not secured
#   clear_for_travel()  AREA_TRAVEL entry and the area swap: every holder is
#                       cancelled NOW (cancel_melee_attack), every slot and
#                       warning released; the service stays usable
#   close()             SECURED finale, RESULT, teardown (_exit_tree): the same
#                       cancellation, idempotent; nothing starts or hits after
# REENTRY: resolve() refuses a nested call (a judge callback that polls
# again); a callback calling the public judge directly is refused by the
# holder's in-flight offer / ledger; every release is idempotent and hides
# each warning part on its own; showing a part is followed by a revalidation
# of the holder. follow_warning() (the actor's POST-MOVE placement) only
# moves visible parts and revalidates the same way.
# CANCELLATION TRANSACTION (QA F8). Hiding a part emits visibility_changed
# synchronously, so ANY listener may run in the middle of a release or of a
# travel clear / close, while is_live() is still true (travel clear in a
# PLAYING flow). Two narrow depth guards close those windows:
#   _cancel_depth  > 0 while _cancel_all runs (clear_for_travel / close,
#                  nested ones included). No admission (has_free_slot /
#                  try_begin), no warning show and no resolution pass while
#                  it is set: a listener cannot re-occupy a slot the sweep
#                  already passed, so the clear returns with EVERY slot free
#                  and EVERY part hidden. A depth counter (never a bool) so a
#                  nested clear / close cannot unset the outer guard.
#   _hide_depth    > 0 while _hide_slot hides the parts of a slot. No
#                  admission while it is set, so a slot being released can
#                  not be re-granted to another holder halfway through its
#                  own hide (the rest of the hide would blank the newcomer).
# A refused applicant simply waits its staggered retry (no spin, no queue).
# A failed show / follow hides a slot only while it is free or still bound to
# the SAME holder and flight: a slot re-granted inside a callback belongs to
# a newer combo whose visuals are never touched by the stale caller.
# Reentrant accent hide: show_warning's stale-accent hide is such a callback point BEFORE any
# zone mutation; right after it the exact holder / flight / slot, the service
# state and the pool parts are revalidated (_still_owns_slot), so a callback
# that re-grants the slot can never have its sector moved, retextured or
# retoned by the stale caller.
# The sweep snapshots every holder (id, weak ref, flight) BEFORE releasing
# anything; since admission is closed from that moment, the outermost sweep's
# snapshot covers every holder of the transaction. Holders are cancelled
# through their weak ref only (a freed holder is skipped) and only when they
# are not running a DIFFERENT (newer) combo by then.
# Recursion is bounded by construction: a nested clear / close can only be
# triggered by a part going visible -> hidden (12 parts) and nothing can be
# revealed while cancelling; MAX_CANCEL_DEPTH is a hard backstop on top.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/enemy_melee_art.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")

const MAX_SLOTS := 6
const MAX_START_RAYS_PER_STEP := 4
const DEFAULT_PLAYER_RADIUS := 0.45
const DEFAULT_PLAYER_HEIGHT := 1.8
# Ground lift of the sector (metres) and the accent's height above the feet.
const ZONE_LIFT := 0.06
const ACCENT_HEIGHT := 0.85
# Hard backstop of nested cancellation sweeps (see CANCELLATION TRANSACTION):
# the real hide sequence can nest at most once per pooled part (12) plus the
# outer sweep. A deeper call only advances the epoch; the enclosing sweeps
# still release and hide every slot before the outermost returns.
const MAX_CANCEL_DEPTH := MAX_SLOTS * 2 + 2
# ACCENT PROFILE GATE (see the header): profiles whose strikes draw NO
# billboard accent. Only the Scarab (its closing-pincers sprite).
const ACCENTLESS_PROFILES: Array[StringName] = [&"scarab"]

var flow: RunFlow
var player: Node3D
# func(source: Node3D, attack: AttackContext) -> bool: the existing judge.
var judge: Callable = Callable()
var closed := false
var player_radius: float = DEFAULT_PLAYER_RADIUS
var player_center_offset: float = DEFAULT_PLAYER_HEIGHT * 0.5
# Fixed slot arrays (index = slot). 0 = free.
var _ids: PackedInt64Array = PackedInt64Array()
var _refs: Array[WeakRef] = []
var _flights: PackedInt64Array = PackedInt64Array()
var _zones: Array[Sprite3D] = []
var _accents: Array[Sprite3D] = []
var _ray: PhysicsRayQueryParameters3D = null
var _ray_frame: int = -1
var _rays_this_frame: int = 0
var _resolving := false
# CANCELLATION TRANSACTION guards (depth counters, see the header).
var _cancel_depth: int = 0
var _hide_depth: int = 0
# Diagnostics (tests, load fixtures, the debug inspector).
var slots_granted: int = 0
var slots_refused: int = 0
var budget_refusals: int = 0
var slots_released: int = 0
var slots_pruned: int = 0
var max_held: int = 0
var refused_after_close: int = 0
var start_rays: int = 0
var start_rays_refused: int = 0
var resolve_passes: int = 0
var resolve_reentries: int = 0
var candidates: int = 0
var resolution_rays: int = 0
var max_rays_in_pass: int = 0
var los_blocked: int = 0
var judged: int = 0
var accepted: int = 0
var warnings_shown: int = 0
var warnings_followed: int = 0
var warnings_failed: int = 0
# LIFECYCLE EPOCH: +1 at every clear_for_travel / close (_cancel_all). A
# resolution pass stops as soon as the epoch changed under it (a judge
# callback travelled or closed the run), so it never judges work admitted
# after the clear.
var epoch: int = 0
var passes_invalidated: int = 0
var travel_clears: int = 0
var closes: int = 0
var cancels_sent: int = 0
# Admissions / shows / passes refused because a release or a cancellation
# sweep was underway (CANCELLATION TRANSACTION), nested sweeps, sweeps cut by
# MAX_CANCEL_DEPTH, and saved holders skipped because they already run a
# NEWER combo (never cancelled by the stale sweep).
var admissions_blocked: int = 0
var shows_blocked: int = 0
var passes_blocked: int = 0
var nested_cancels: int = 0
var cancel_depth_capped: int = 0
var cancels_skipped_rearmed: int = 0
# ACCENT PROFILE GATE: striking shows of an accentless profile (each one drew
# the sector without an accent) and stale pooled accents it had to hide.
var accents_suppressed: int = 0
var stale_accents_hidden: int = 0


func _init() -> void:
	_ids.resize(MAX_SLOTS)
	_flights.resize(MAX_SLOTS)
	for index in range(MAX_SLOTS):
		_ids[index] = 0
		_flights[index] = 0
		_refs.append(null)


func setup(run_flow: RunFlow, actor: Node3D, judge_callable: Callable) -> void:
	flow = run_flow
	player = actor
	judge = judge_callable
	_read_player_capsule()
	if _zones.is_empty():
		for index in range(MAX_SLOTS):
			var zone := Art.make_sprite(true)
			zone.name = "MeleeZone%d" % index
			add_child(zone)
			_zones.append(zone)
			var accent := Art.make_sprite(false)
			accent.name = "MeleeAccent%d" % index
			add_child(accent)
			_accents.append(accent)


func _read_player_capsule() -> void:
	# The player's REAL capsule (player.tscn CollisionShape3D), like
	# HostileProjectiles: its radius is MeleeArc's radius bonus.
	if player == null or not is_instance_valid(player):
		return
	var shape_node := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return
	var capsule := shape_node.shape as CapsuleShape3D
	player_radius = capsule.radius
	player_center_offset = shape_node.position.y


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


# ------------------------------------------------------------------ slots --

func _holder_at(index: int) -> Node3D:
	if _ids[index] == 0:
		return null
	var ref := _refs[index]
	var node: Node3D = (ref.get_ref() as Node3D) if ref != null else null
	if not _is_attacker_alive(node):
		return null
	return node


static func _is_attacker_alive(node: Node3D) -> bool:
	# A holder / applicant counts only while it is a real, living body in the
	# tree that is NOT queued for deletion (a queue_free()d body still sits in
	# the tree until the deferred removal, but may neither start nor hit).
	return node != null and is_instance_valid(node) and node.is_inside_tree() and not node.is_queued_for_deletion() \
		and not bool(node.get(&"is_dead"))


func prune() -> int:
	# Dead, freed or exited holders never keep a slot (or a visible warning).
	var pruned := 0
	for index in range(MAX_SLOTS):
		if _ids[index] != 0 and _holder_at(index) == null:
			_free_slot(index)
			pruned += 1
	slots_pruned += pruned
	return pruned


func held_count() -> int:
	var count := 0
	for index in range(MAX_SLOTS):
		if _ids[index] != 0:
			count += 1
	return count


func is_slot_held(index: int) -> bool:
	# Diagnostics: is slot `index` currently bound to a holder?
	return index >= 0 and index < MAX_SLOTS and _ids[index] != 0


func has_free_slot() -> bool:
	# Cheap pre-check before a start's line-of-sight ray (no ray is spent
	# while every slot is taken).
	# budget_refusals counts the REAL full-budget refusals of actors (their
	# start is refused here, before any ray or try_begin()).
	if not is_live():
		return false
	if admission_closed():
		# A release or a cancellation sweep is underway (a listener of a part
		# being hidden asks): refused without a budget refusal; retry later.
		admissions_blocked += 1
		return false
	prune()
	if held_count() < MAX_SLOTS:
		return true
	budget_refusals += 1
	return false


func slot_of(holder: Object) -> int:
	if holder == null:
		return -1
	var id := holder.get_instance_id()
	for index in range(MAX_SLOTS):
		if _ids[index] == id:
			return index
	return -1


func holds(holder: Object, flight: int) -> bool:
	var index := slot_of(holder)
	return index >= 0 and _flights[index] == flight


func try_begin(holder: Node3D, flight: int) -> int:
	# A melee actor asks for one of the MAX_SLOTS slots for the combo `flight`
	# (its frozen AttackContext's flight id). Returns the slot index, -1 when
	# refused. Idempotent for the same holder and flight.
	if not is_live():
		if closed:
			refused_after_close += 1
		slots_refused += 1
		return -1
	if not _is_attacker_alive(holder):
		slots_refused += 1
		return -1
	if admission_closed():
		# See CANCELLATION TRANSACTION: nothing is granted while a slot is
		# being hidden or a travel clear / close is sweeping.
		admissions_blocked += 1
		slots_refused += 1
		return -1
	var entry_epoch := epoch
	prune()
	var existing := slot_of(holder)
	if existing >= 0:
		if _flights[existing] == flight:
			return existing
		# A stale slot of an older combo of the same holder: release it first.
		_free_slot(existing)
	# Pruning / the release above hid parts: their listeners may have
	# travelled, closed or freed the applicant. Such a request is stale.
	if epoch != entry_epoch or not is_live() or not _is_attacker_alive(holder):
		slots_refused += 1
		return -1
	for index in range(MAX_SLOTS):
		if _ids[index] == 0:
			_ids[index] = holder.get_instance_id()
			_refs[index] = weakref(holder)
			_flights[index] = flight
			slots_granted += 1
			max_held = maxi(max_held, held_count())
			return index
	slots_refused += 1
	return -1


func end_attack(holder: Object) -> bool:
	# The holder's strike ended, was cancelled, or the holder died / left.
	# Releases its slot and hides its warning. Idempotent (false when the
	# holder holds nothing).
	var index := slot_of(holder)
	if index < 0:
		return false
	_free_slot(index)
	return true


func admission_closed() -> bool:
	# CANCELLATION TRANSACTION: true while a slot's parts are being hidden or
	# a travel clear / close sweep runs (both synchronous, both short).
	return _cancel_depth > 0 or _hide_depth > 0


func is_cancelling() -> bool:
	# Diagnostics: a travel clear / close sweep is running right now.
	return _cancel_depth > 0


func _free_slot(index: int) -> void:
	# Cleared BEFORE the views are hidden, so a visibility callback that asks
	# again finds the slot already free (idempotent reentry). The hide itself
	# closes admission (_hide_depth), so the freed index can not be re-granted
	# to another holder before every part of it is hidden.
	if _ids[index] != 0:
		_ids[index] = 0
		_refs[index] = null
		_flights[index] = 0
		slots_released += 1
	_hide_slot(index)


func _hide_slot(index: int) -> void:
	# Each part on its own (a part freed by someone else is tolerated). Hiding
	# emits visibility_changed synchronously: admission stays closed meanwhile
	# (depth counter, so a nested hide never reopens it for the outer one).
	_hide_depth += 1
	if index < _zones.size() and is_instance_valid(_zones[index]):
		_zones[index].visible = false
	if index < _accents.size() and is_instance_valid(_accents[index]):
		_accents[index].visible = false
	_hide_depth -= 1


func _hide_if_owned(index: int, holder_id: int, flight: int) -> void:
	# A failed show / follow hides the slot only while it is free or still
	# bound to the SAME holder and flight. A slot re-granted inside a callback
	# belongs to a newer combo (another holder, or this holder's next flight):
	# the stale caller never blanks that combo's visible warning.
	if index < 0 or index >= MAX_SLOTS:
		return
	if _ids[index] == 0 or (_ids[index] == holder_id and _flights[index] == flight):
		_hide_slot(index)


# --------------------------------------------------------------- warnings --

static func profile_shows_accent(profile: StringName) -> bool:
	# ACCENT PROFILE GATE (see the header): false only for ACCENTLESS_PROFILES.
	return not ACCENTLESS_PROFILES.has(profile)


func show_warning(holder: Node3D, flight: int, profile: StringName, reach: float, arc_degrees: float,
		aim: Vector3, progress: float, striking: bool, mirrored: bool, body_radius: float) -> bool:
	# Places and shows the slot's warning for THIS step of the holder's combo
	# at the holder's REAL current position along the FIXED aim. Returns false
	# (every part of the slot hidden) when the warning is not (or no longer)
	# valid: no slot, another flight, a missing pool part, a cancellation
	# sweep underway, or a synchronous end path inside a visibility callback.
	# The caller then cancels (its OWN flight only). A slot that meanwhile
	# belongs to a newer combo is never hidden here (_hide_if_owned).
	if holder == null or not is_instance_valid(holder):
		warnings_failed += 1
		return false
	var holder_id := holder.get_instance_id()
	var index := slot_of(holder)
	if index < 0 or _flights[index] != flight or not is_live():
		warnings_failed += 1
		if index >= 0:
			_hide_if_owned(index, holder_id, flight)
		return false
	if _cancel_depth > 0:
		# CANCELLATION TRANSACTION: nothing is revealed while a travel clear /
		# close sweeps; this slot is about to be (or already was) released.
		shows_blocked += 1
		warnings_failed += 1
		_hide_if_owned(index, holder_id, flight)
		return false
	if index >= _zones.size() or not is_instance_valid(_zones[index]) or not is_instance_valid(_accents[index]):
		warnings_failed += 1
		_hide_if_owned(index, holder_id, flight)
		return false
	var zone := _zones[index]
	var accent := _accents[index]
	var origin := holder.global_position
	# ACCENT PROFILE GATE: an accentless profile's strike shows the sector only.
	var draws_accent := striking and profile_shows_accent(profile)
	if striking and not draws_accent:
		accents_suppressed += 1
	# A stale accent (the strike's window closed, or a profile that draws none
	# whose slot still shows an earlier holder's accent) is hidden FIRST: its
	# visibility callback then runs before the revalidated reveals below, so
	# no end path can slip in after the final check.
	if not draws_accent and accent.visible:
		if striking:
			stale_accents_hidden += 1
		accent.visible = false
		# Reentrancy guard: that hide ran ANY visibility callback synchronously (it may
		# have cancelled this holder and even re-granted THIS slot to another
		# holder that already showed its own warning). Revalidate the exact
		# holder, flight, slot, service state and pool parts BEFORE the first
		# zone mutation: a stale caller never moves, retextures, retones or
		# hides a newer owner's sector (ownership-aware cleanup only).
		# Counters exactly like the former late _reveal refusal: one failure.
		if not _still_owns_slot(index, zone, accent, holder, flight):
			warnings_failed += 1
			_hide_if_owned(index, holder_id, flight)
			return false
	var texture := Art.zone_texture(profile, reach, arc_degrees)
	if zone.texture != texture:
		zone.texture = texture
	_place_zone(zone, origin, aim)
	var tone := clampf(progress, 0.0, 1.0)
	zone.modulate = Color(1.0, 1.0, 1.0, 1.0) if striking else Color(0.92, 0.92, 0.92, 0.32 + 0.48 * tone)
	if not _reveal(index, zone, holder, holder_id, flight):
		return false
	if draws_accent:
		var accent_texture := Art.accent_texture(profile)
		if accent.texture != accent_texture:
			accent.texture = accent_texture
		accent.flip_h = mirrored
		accent.global_position = _accent_point(origin, aim, reach, body_radius)
		accent.scale = Vector3.ONE * (1.4 if profile == &"tank" else 1.0)
		if not _reveal(index, accent, holder, holder_id, flight):
			return false
		# The accent's callback may have hidden the sector without ending the
		# attack: a committed strike is never reported without its sector.
		if not (is_instance_valid(zone) and zone.visible):
			warnings_failed += 1
			_hide_if_owned(index, holder_id, flight)
			return false
	warnings_shown += 1
	return true


static func _place_zone(zone: Sprite3D, origin: Vector3, aim: Vector3) -> void:
	# The ground sector at the attacker's feet, turned to the FIXED aim: the
	# same origin and aim the resolver's MeleeArc test uses.
	zone.global_transform = Transform3D(Art.flat_basis(atan2(aim.z, aim.x)), origin + Vector3.UP * ZONE_LIFT)


static func _accent_point(origin: Vector3, aim: Vector3, reach: float, body_radius: float) -> Vector3:
	return origin + aim * (maxf(body_radius, 0.0) + reach * 0.45) + Vector3.UP * ACCENT_HEIGHT


func follow_warning(holder: Node3D, flight: int, aim: Vector3, reach: float, body_radius: float) -> bool:
	# POST-MOVE placement (the actor calls it after move_and_slide): the
	# slot's VISIBLE parts are moved to the holder's real current position
	# along the unchanged aim. Placement ONLY: no texture, tone, visibility,
	# clock, cue or counter of a shown warning changes, no slot is claimed.
	# Returns false (every part of the slot hidden) when the warning is no
	# longer valid; the caller then cancels, exactly like a failed show.
	# A service that is not live answers true: nothing moves, the frozen
	# warning simply holds (the actor checks liveness before calling).
	if not is_live():
		return true
	if holder == null or not is_instance_valid(holder):
		warnings_failed += 1
		return false
	var holder_id := holder.get_instance_id()
	var index := slot_of(holder)
	if index < 0 or _flights[index] != flight or not _is_attacker_alive(holder):
		warnings_failed += 1
		if index >= 0:
			_hide_if_owned(index, holder_id, flight)
		return false
	if index >= _zones.size() or not is_instance_valid(_zones[index]) or not is_instance_valid(_accents[index]):
		warnings_failed += 1
		_hide_if_owned(index, holder_id, flight)
		return false
	var origin := holder.global_position
	if _zones[index].visible:
		_place_zone(_zones[index], origin, aim)
	if _accents[index].visible:
		_accents[index].global_position = _accent_point(origin, aim, reach, body_radius)
	# Revalidate like _reveal: anything run by the placement may have ended
	# the attack synchronously.
	if is_instance_valid(holder) and holds(holder, flight) and is_live() \
			and bool(holder.call(&"is_melee_attack_running", flight)):
		warnings_followed += 1
		return true
	warnings_failed += 1
	_hide_if_owned(index, holder_id, flight)
	return false


func _still_owns_slot(index: int, zone: Variant, accent: Variant, holder: Variant, flight: int) -> bool:
	# Slot-ownership revalidation after a reentrant accent hide (see show_warning):
	# the SAME live holder still holds the SAME slot for the SAME flight and
	# still runs that attack, the service is live and not cancelling, and the
	# slot's pooled parts are the same valid nodes. Missing parts fail closed.
	# Untyped parameters, validity first: a part / holder freed by the callback
	# is never bound to a typed variable (a runtime error, not a false).
	if not is_instance_valid(holder) or not _is_attacker_alive(holder as Node3D):
		return false
	if index < 0 or index >= MAX_SLOTS or slot_of(holder) != index or _flights[index] != flight:
		return false
	if _cancel_depth > 0 or not is_live():
		return false
	if index >= _zones.size() or index >= _accents.size():
		return false
	if not is_instance_valid(zone) or not is_instance_valid(accent) \
			or not is_instance_valid(_zones[index]) or not is_instance_valid(_accents[index]) \
			or _zones[index] != zone or _accents[index] != accent:
		return false
	return bool(holder.call(&"is_melee_attack_running", flight))


func _reveal(index: int, part: Sprite3D, holder: Node3D, holder_id: int, flight: int) -> bool:
	# Shows one part, then revalidates: a visibility_changed callback may have
	# ended the attack synchronously (or started a travel clear / close). Then
	# every part of the slot is hidden, unless the slot meanwhile belongs to a
	# newer combo (_hide_if_owned). The part must still be shown, too.
	part.visible = true
	if is_instance_valid(part) and part.visible and _cancel_depth == 0 and is_instance_valid(holder) \
			and holds(holder, flight) and is_live() and bool(holder.call(&"is_melee_attack_running", flight)):
		return true
	warnings_failed += 1
	_hide_if_owned(index, holder_id, flight)
	return false


func slot_parts_visible(index: int) -> Array[bool]:
	# Diagnostics: [zone, accent] visibility of one slot, each on its own.
	var zone := index >= 0 and index < _zones.size() and is_instance_valid(_zones[index]) and _zones[index].visible
	var accent := index >= 0 and index < _accents.size() and is_instance_valid(_accents[index]) and _accents[index].visible
	return [zone, accent]


func visible_parts() -> int:
	# By index, validity first: a part freed by someone else must never be
	# bound to a typed variable (that is a runtime error, not a false).
	var count := 0
	for index in range(_zones.size()):
		if is_instance_valid(_zones[index]) and _zones[index].visible:
			count += 1
	for index in range(_accents.size()):
		if is_instance_valid(_accents[index]) and _accents[index].visible:
			count += 1
	return count


func pool_size() -> int:
	return _zones.size() + _accents.size()


func zone_sprite(index: int) -> Sprite3D:
	if index < 0 or index >= _zones.size() or not is_instance_valid(_zones[index]):
		return null
	return _zones[index]


func accent_sprite(index: int) -> Sprite3D:
	if index < 0 or index >= _accents.size() or not is_instance_valid(_accents[index]):
		return null
	return _accents[index]


# ----------------------------------------------------------- line of sight --

func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	return player.get_world_3d().direct_space_state


func _line_clear(from: Vector3, to: Vector3) -> bool:
	var space := _space()
	if space == null:
		return false
	if _ray == null:
		_ray = PhysicsRayQueryParameters3D.new()
		_ray.collide_with_areas = false
		_ray.collide_with_bodies = true
		_ray.collision_mask = BODY.WORLD
		_ray.hit_from_inside = false
	_ray.from = from
	_ray.to = to
	return space.intersect_ray(_ray).is_empty()


func start_line_clear(holder: Node3D, strike_height: float) -> int:
	# A start's ONE world ray (see BUDGETS). 1 = clear, 0 = blocked,
	# -1 = refused by the per-step ray cap (the caller retries later).
	var frame := Engine.get_physics_frames()
	if frame != _ray_frame:
		_ray_frame = frame
		_rays_this_frame = 0
	if _rays_this_frame >= MAX_START_RAYS_PER_STEP:
		start_rays_refused += 1
		return -1
	if player == null or not is_instance_valid(player) or holder == null:
		return 0
	_rays_this_frame += 1
	start_rays += 1
	var from := holder.global_position + Vector3.UP * strike_height
	var to := player.global_position + Vector3.UP * player_center_offset
	return 1 if _line_clear(from, to) else 0


# -------------------------------------------------------------- resolution --

func resolve() -> int:
	# See RESOLUTION. Returns the number of ACCEPTED hits of this pass (0 or 1
	# in practice: the first accepted hit starts the global immunity).
	if _resolving:
		resolve_reentries += 1
		return 0
	if _cancel_depth > 0:
		# A listener inside a travel clear / close sweep polls: the holders are
		# being cancelled, nothing is judged (CANCELLATION TRANSACTION).
		passes_blocked += 1
		return 0
	if not is_live() or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return 0
	_resolving = true
	resolve_passes += 1
	var accepted_now := 0
	var rays := 0
	# The pass judges ONLY the work held when it began (fixed snapshot of the
	# slot ids and flights) and only within the same lifecycle epoch: a judge
	# callback that travels / closes (epoch change) ends the pass; a slot
	# released and refilled by a callback is skipped (other id or flight).
	var pass_epoch := epoch
	var pass_ids := _ids.duplicate()
	var pass_flights := _flights.duplicate()
	for index in range(MAX_SLOTS):
		if epoch != pass_epoch:
			passes_invalidated += 1
			break
		if not is_live() or player == null or not is_instance_valid(player):
			break
		if pass_ids[index] == 0 or _ids[index] != pass_ids[index] or _flights[index] != pass_flights[index]:
			continue
		var holder := _holder_at(index)
		if holder == null:
			_free_slot(index)
			slots_pruned += 1
			continue
		var feet := player.global_position
		var context: RefCounted = holder.call(&"melee_strike_candidate", feet, player_radius, player.get_instance_id())
		if context == null:
			continue
		candidates += 1
		rays += 1
		resolution_rays += 1
		var height := float(holder.call(&"melee_strike_height"))
		if not _line_clear(holder.global_position + Vector3.UP * height, feet + Vector3.UP * player_center_offset):
			los_blocked += 1
			continue
		judged += 1
		# The judge marks the combo's accepted-hit ledger itself, BEFORE its
		# callbacks (begin / end_melee_judgement); nothing is touched here
		# afterwards (the holder may be gone or on a NEW combo by then).
		if judge.is_valid() and bool(judge.call(holder, context)):
			accepted += 1
			accepted_now += 1
	max_rays_in_pass = maxi(max_rays_in_pass, rays)
	_resolving = false
	return accepted_now


# -------------------------------------------------------------- lifecycle --

func _cancel_all() -> void:
	# Travel / close: every holder ends its attack NOW (state, warning, pose;
	# its own cooldown). A bounded, reentry-safe transaction (see the header
	# CANCELLATION TRANSACTION):
	#   1. the epoch moves FIRST, so a resolution pass running underneath (this
	#      clear came from one of its judge callbacks) stops before its next slot
	#   2. admission, shows and passes close (_cancel_depth, a depth counter: a
	#      nested clear / close never reopens them for this outer sweep)
	#   3. every holder is SNAPSHOTTED (id, weak ref, flight) before anything is
	#      released, then every slot is emptied and every part hidden; a
	#      listener of those hides can not re-occupy a passed slot (2.)
	#   4. the snapshotted holders are cancelled through their weak refs (a
	#      freed holder is skipped, a holder already running a NEWER combo is
	#      left alone); their own end_attack() finds nothing left (idempotent)
	#   5. a final sweep re-hides every part (a no-op unless a cancel callback
	#      changed one), then the guard closes: the service is usable again
	epoch += 1
	if _cancel_depth >= MAX_CANCEL_DEPTH:
		# Unreachable by the real hide sequence (see MAX_CANCEL_DEPTH); the
		# enclosing sweeps still release and hide everything before the
		# outermost returns.
		cancel_depth_capped += 1
		return
	if _cancel_depth > 0:
		nested_cancels += 1
	_cancel_depth += 1
	var saved_refs: Array[WeakRef] = []
	var saved_flights: PackedInt64Array = PackedInt64Array()
	for index in range(MAX_SLOTS):
		if _holder_at(index) != null:
			saved_refs.append(_refs[index])
			saved_flights.append(_flights[index])
	for index in range(MAX_SLOTS):
		_free_slot(index)
	for item in range(saved_refs.size()):
		var holder := saved_refs[item].get_ref() as Node3D
		if holder == null or not is_instance_valid(holder) or not holder.has_method(&"cancel_melee_attack"):
			continue
		if holder.has_method(&"melee_flight"):
			var current := int(holder.call(&"melee_flight"))
			if current != 0 and current != saved_flights[item]:
				cancels_skipped_rearmed += 1
				continue
		holder.call(&"cancel_melee_attack")
		cancels_sent += 1
	for index in range(MAX_SLOTS):
		_free_slot(index)
	_cancel_depth -= 1


func clear_for_travel() -> void:
	travel_clears += 1
	_cancel_all()


func close() -> void:
	if closed:
		# Idempotent. A close nested inside a running sweep (a listener of a
		# part being hidden) still leaves every slot free and every part hidden
		# when it returns: it sweeps once more (bounded, see _cancel_all).
		if _cancel_depth > 0:
			_cancel_all()
		return
	closed = true
	closes += 1
	_cancel_all()


func _exit_tree() -> void:
	close()


func snapshot() -> Dictionary:
	return {"closed": closed, "held": held_count(), "max_held": max_held, "slots_granted": slots_granted,
		"slots_refused": slots_refused, "budget_refusals": budget_refusals, "slots_released": slots_released, "slots_pruned": slots_pruned,
		"refused_after_close": refused_after_close, "start_rays": start_rays, "start_rays_refused": start_rays_refused,
		"resolve_passes": resolve_passes, "resolve_reentries": resolve_reentries, "candidates": candidates,
		"resolution_rays": resolution_rays, "max_rays_in_pass": max_rays_in_pass, "los_blocked": los_blocked,
		"judged": judged, "accepted": accepted, "warnings_shown": warnings_shown, "warnings_followed": warnings_followed,
		"warnings_failed": warnings_failed, "visible_parts": visible_parts(), "pool_size": pool_size(),
		"travel_clears": travel_clears, "closes": closes, "cancels_sent": cancels_sent, "epoch": epoch,
		"passes_invalidated": passes_invalidated, "admissions_blocked": admissions_blocked, "shows_blocked": shows_blocked,
		"passes_blocked": passes_blocked, "nested_cancels": nested_cancels, "cancel_depth_capped": cancel_depth_capped,
		"cancels_skipped_rearmed": cancels_skipped_rearmed, "accents_suppressed": accents_suppressed,
		"stale_accents_hidden": stale_accents_hidden}
