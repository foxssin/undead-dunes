extends RefCounted

# ---------------------------------------------------------------------------
# PowderMarks: the Gunslinger's POWDER MARK (stable id powder_mark), run-owned
# and bounded. One instance per CombatController; Restart frees it with the
# scene, area travel and the secured finale call clear().
#
# COUNTING (register_contact, called by bullet.gd BEFORE its damage lands)
# Every DIRECT pistol projectile contact counts (first hit, Pierce and
# Ricochet alike), but each target at most ONCE per trigger: the trigger's
# AttackPayload.attack_id (the Player's unique action id; never a physics
# frame or an object id) is remembered per target, at most MARK_HITS ids.
# The contact from the third DIFFERENT trigger marks the target for
# MARK_SECONDS of ACTIVE time; the explosion damage is decided and STORED at
# that moment (powder_mark_fraction x the marking trigger's reference
# volley, i.e. before Hot Barrel / Steady Hand / crit). Later direct contacts
# only renew the duration; they never change or multiply the stored damage.
# Because the contact is registered before the damage, a third hit that also
# kills marks first, so the kill detonates.
#
# DEATH (on_death, from the Arena's ONE kill pipeline, once per kill)
# CombatController.on_kill_accepted hands over the victim's frozen
# DeathContext (scripts/combat/death_context.gd: victim id, death position at
# the lethal hit, killing kind). A marked target whose killing DamageSource
# may detonate (own direct weapon damage or own bleed:
# DamageSource.may_detonate_mark) queues ONE explosion at that FROZEN death
# point (moving or freeing the corpse later never moves the blast). The mark
# itself is the dedupe: it is consumed by the first death notice, so a
# repeated notice finds no mark and queues nothing. on_kill_accepted(enemy,
# cause) stays as the thin adapter of older callers (a genuine death's frozen
# context always wins over its `cause` argument). A caller that withholds
# death procs (enemy-interaction field deaths: on_death(context, false)) consumes
# the mark WITHOUT a blast whatever the killing kind. Explosions
# (POWDER_BLAST), shards, trails, Heavy Impact and inherited bleed never
# detonate a mark: a marked enemy killed by an explosion simply loses its
# mark, so no chain can form. Removal paths (despawn, cap replacement,
# thinning, travel clean-up, secured retirement) never reach the kill
# pipeline: their marks are dropped silently by the per-step prune, never
# exploded.
#
# LIMITS (deterministic)
#   MAX_MARKS (32) active marks; a new mark beyond it REPLACES the oldest one
#   without an explosion. MAX_PROGRESS (64) targets with partial counts; the
#   oldest partial count is forgotten first. MAX_QUEUE (32) pending explosions
#   in this model's OWN DeferredEffectQueue (scripts/combat/
#   deferred_effect_queue.gd; never shared with hazards or other procs); an
#   explosion arriving at a full queue is dropped (counted in overflowed):
#   only the SECONDARY effect is lost, never the kill, its drop or its XP,
#   which the pipeline already accepted. advance() resolves at most
#   MAX_EXPLOSIONS_PER_STEP (4) per PLAYING physics step (the queue's flow
#   gate is asked before EVERY explosion), each with ONE bounded area target
#   selection (EffectQueries.area_targets: MAX_TARGETS candidates, body radius
#   included, MAX_VERTICAL_GAP, a world ray per candidate). Selection, damage
#   and presentation are separate steps of _explode(); a resolved explosion is
#   atomic (all its selected targets are hit even when one of its kills opens
#   a modal or clears the queue), the NEXT one waits. Explosion damage is flat
#   (no crit, no execute, no knockback, no bleed).
#
# ACTIVE TIME AND AREAS
# advance() only runs in PLAYING physics steps (Arena physics order), so pause,
# choices, travel and the secured finale freeze every mark and the queue.
# clear() (travel clean-up, secured finale) drops every mark, partial count,
# queued explosion and visual of the old area without damage.
#
# VISUALS (pixel art: scripts/presentation/gunslinger_pixel_art.gd)
# A small flat pixel reticle (amber ring, gold notches) floats above every
# marked enemy, and the EXACT blast radius flashes as a pixel ground rim
# (0.10 m cells, never beyond the radius) for BLAST_SECONDS, cooling in three
# whole steps on THIS model's clock (advance() = PLAYING steps only; no
# tween). Both use SHARED immutable meshes/materials, parented to the run's
# effect root (freed with it); at most MAX_MARKS reticle nodes and
# MAX_LIVE_BLASTS rim nodes exist. Every node has a unique name
# ("PowderMark_<order>", "PowderBlast_<order>") and the metadata VISUAL_META
# (MARK_KIND / BLAST_KIND); mark_visuals() / blast_visuals() list the nodes
# this model OWNS (ownership is never inferred from a node name).
# blast_shown(center, radius) is emitted with every RESOLVED explosion; the
# CombatController's pixel renderer draws the 24 x 24 explosion flipbook and
# its brief dark remnant from it (presentation only, no damage, no audio).
#
# AUDIO EVENTS (Character Skill Audio; this model names no autoload)
#   mark_applied    emitted once when a target FIRST becomes marked (the same
#                   moment marks_applied counts it); a renewal, a duplicate
#                   contact or a partial count emits nothing
#   blast_executed  emitted when advance() RESOLVES a queued explosion (the
#                   same moment explosions_done counts it); enqueue, overflow,
#                   clear() and a blast-less consumption emit nothing
# The composed CombatController connects them to its CharacterSkillAudio
# router; the model itself never plays a sound.
# ---------------------------------------------------------------------------

signal mark_applied
signal blast_executed
# Presentation only (see VISUALS): the resolved explosion's centre and radius.
signal blast_shown(center: Vector3, radius: float)

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const DeferredEffectQueue := preload("res://scripts/combat/deferred_effect_queue.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const GunslingerArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

const MARK_HITS := 3
const MARK_SECONDS := 4.0
const MAX_MARKS := 32
const MAX_PROGRESS := 64
const MAX_QUEUE := 32
const MAX_EXPLOSIONS_PER_STEP := 4
const MAX_TARGETS := 24
const MAX_VERTICAL_GAP := 1.5
const MAX_LIVE_BLASTS := 8
const BLAST_SECONDS := 0.25
const MARK_COLOR := Color(1.0, 0.55, 0.1)
const BLAST_COLOR := Color(1.0, 0.62, 0.15, 0.85)
const VISUAL_META := &"skill_effect"
const MARK_KIND := &"powder_mark"
const BLAST_KIND := &"powder_blast"
const BLAST_AGE_META := &"powder_blast_age"
const BLAST_RADIUS_META := &"powder_blast_radius"
const BLAST_LIFT := 0.05

static var _mark_mesh: PlaneMesh
static var _blast_mesh: PlaneMesh

var queries := EffectQueries.new()
# target instance id -> {"attacks": PackedInt64Array, "order": int}
var _progress: Dictionary = {}
# target instance id -> {"damage": float, "radius": float, "remaining": float,
# "order": int, "visual": MeshInstance3D or null}
var _marks: Dictionary = {}
# FIFO of {"position": Vector3, "damage": float, "radius": float, "source_id": int}
# (read-only copies; plain values only, never a node).
var _queue := DeferredEffectQueue.new(MAX_QUEUE)
# Untyped: entries may already be freed when pruned.
var _blasts: Array = []
var _order: int = 0

# Diagnostics (tests and the load fixture; gameplay never reads them).
var contacts_counted: int = 0
var duplicate_contacts: int = 0
var marks_applied: int = 0
var marks_renewed: int = 0
var marks_replaced: int = 0
var marks_expired: int = 0
var marks_dropped: int = 0
var marks_consumed_without_blast: int = 0
var explosions_queued: int = 0
var explosions_done: int = 0
var overflowed: int = 0
var blast_hits: int = 0
var blast_damage: float = 0.0
var cleared: int = 0
var max_queue_seen: int = 0
var max_marks_seen: int = 0


func mark_count() -> int:
	return _marks.size()


func progress_count() -> int:
	return _progress.size()


func pending_count() -> int:
	return _queue.size()


func queue_diagnostics() -> Dictionary:
	# The explosion queue's own counters (a new dictionary; tests only).
	return _queue.diagnostics()


func is_marked(enemy: Object) -> bool:
	return enemy != null and is_instance_valid(enemy) and _marks.has(enemy.get_instance_id())


func stored_damage(enemy: Object) -> float:
	if not is_marked(enemy):
		return 0.0
	return float((_marks[enemy.get_instance_id()] as Dictionary)["damage"])


func remaining_seconds(enemy: Object) -> float:
	if not is_marked(enemy):
		return 0.0
	return float((_marks[enemy.get_instance_id()] as Dictionary)["remaining"])


func mark_visuals() -> Array[MeshInstance3D]:
	# The rings this model OWNS for its live marks (tests and fixtures).
	var result: Array[MeshInstance3D] = []
	for id: int in _marks.keys():
		var visual: Variant = (_marks[id] as Dictionary).get("visual", null)
		if is_instance_valid(visual) and not (visual as Node).is_queued_for_deletion():
			result.append(visual as MeshInstance3D)
	return result


func mark_visual_of(enemy: Object) -> MeshInstance3D:
	if not is_marked(enemy):
		return null
	var visual: Variant = (_marks[enemy.get_instance_id()] as Dictionary).get("visual", null)
	return visual as MeshInstance3D if is_instance_valid(visual) else null


func blast_visuals() -> Array[MeshInstance3D]:
	# The explosion flashes this model OWNS that are still showing.
	var result: Array[MeshInstance3D] = []
	for blast: Variant in _blasts:
		if is_instance_valid(blast) and not (blast as Node).is_queued_for_deletion():
			result.append(blast as MeshInstance3D)
	return result


func hits_counted(enemy: Object) -> int:
	if enemy == null or not is_instance_valid(enemy):
		return 0
	var entry: Variant = _progress.get(enemy.get_instance_id(), null)
	if entry is Dictionary:
		return (entry["attacks"] as PackedInt64Array).size()
	return MARK_HITS if is_marked(enemy) else 0


# ------------------------------------------------------------------ input --

func register_contact(enemy: Node3D, payload: AttackPayload, effect_root: Node) -> void:
	# One DIRECT projectile contact (see COUNTING).
	if enemy == null or payload == null or payload.powder_mark_fraction <= 0.0 or payload.attack_id <= 0:
		return
	var id := enemy.get_instance_id()
	if _marks.has(id):
		var mark: Dictionary = _marks[id]
		mark["remaining"] = MARK_SECONDS
		marks_renewed += 1
		return
	var entry: Dictionary = _progress.get(id, {})
	if entry.is_empty():
		if _progress.size() >= MAX_PROGRESS:
			_forget_oldest_progress()
		entry = {"attacks": PackedInt64Array(), "order": _next_order()}
		_progress[id] = entry
	var attacks: PackedInt64Array = entry["attacks"]
	if attacks.has(payload.attack_id):
		duplicate_contacts += 1
		return
	attacks.append(payload.attack_id)
	entry["attacks"] = attacks
	contacts_counted += 1
	if attacks.size() < MARK_HITS:
		return
	_progress.erase(id)
	if _marks.size() >= MAX_MARKS:
		_replace_oldest_mark()
	var damage := maxf(0.0, payload.powder_mark_fraction * payload.reference_damage)
	var order := _next_order()
	_marks[id] = {"damage": damage, "radius": maxf(0.5, payload.powder_mark_radius), "remaining": MARK_SECONDS,
		"order": order, "visual": _make_mark_visual(effect_root, enemy, order)}
	marks_applied += 1
	max_marks_seen = maxi(max_marks_seen, _marks.size())
	mark_applied.emit()


func on_kill_accepted(enemy: Node3D, cause: int) -> void:
	# Thin adapter for older callers (see DEATH). A GENUINE death's own frozen
	# DeathContext always wins (its point AND its killing kind; `cause` is
	# ignored then). Only a hand-made notice without a context gets a
	# snapshot taken now, with `cause` as its kind.
	if enemy == null:
		return
	var id := enemy.get_instance_id()
	var frozen: DeathContext = null
	if enemy.has_method("get_death_context"):
		frozen = enemy.call("get_death_context") as DeathContext
	if frozen != null and frozen.victim_id == id:
		on_death(frozen)
		return
	var at := enemy.global_position if enemy.is_inside_tree() else enemy.position
	on_death(DeathContext.new(id, at, cause))


func on_death(context: DeathContext, detonation_permitted: bool = true) -> void:
	# The Arena's single kill pipeline, once per genuine kill (see DEATH).
	# `detonation_permitted` (enemy-interaction proc permission, default true = normal detonation): the
	# caller's explicit proc permission (CombatController.on_kill_accepted).
	# false removes the victim's partial count and mark WITHOUT a blast
	# (counted in marks_consumed_without_blast), whatever its frozen killing
	# kind; the context itself is never rewritten.
	if context == null or not context.is_valid():
		return
	var id := context.victim_id
	_progress.erase(id)
	if not _marks.has(id):
		return
	var mark: Dictionary = _marks[id]
	_drop_mark(id)
	if not detonation_permitted or not context.may_detonate_mark():
		marks_consumed_without_blast += 1
		return
	var pushed := _queue.push({"position": context.position, "damage": float(mark["damage"]),
		"radius": float(mark["radius"]), "source_id": id})
	if pushed != DeferredEffectQueue.PUSH_OK:
		overflowed += 1
		return
	explosions_queued += 1
	max_queue_seen = maxi(max_queue_seen, _queue.size())


func clear() -> void:
	# Travel / secured finale: nothing of the old area survives (no damage).
	# Idempotent; a drain running right now stops before its next explosion.
	cleared += _marks.size() + _queue.size()
	for id: int in _marks.keys():
		_free_visual((_marks[id] as Dictionary).get("visual", null))
	_marks.clear()
	_progress.clear()
	_queue.clear()
	for blast: Variant in _blasts:
		if is_instance_valid(blast):
			(blast as Node).queue_free()
	_blasts.clear()


# ---------------------------------------------------------------- advance --

func advance(delta: float, effect_root: Node, flow: RunFlow) -> void:
	# One PLAYING physics step: age/prune marks, then at most
	# MAX_EXPLOSIONS_PER_STEP explosions.
	var step := maxf(delta, 0.0)
	_age_blasts(step)
	for id: int in _marks.keys():
		var mark: Dictionary = _marks[id]
		var node := instance_from_id(id) as Node3D
		if node == null or not node.is_inside_tree() or node.get("is_dead") == true:
			# Despawned, removed or dead outside the kill pipeline: no blast.
			_drop_mark(id)
			marks_dropped += 1
			continue
		mark["remaining"] = float(mark["remaining"]) - step
		if float(mark["remaining"]) <= 0.0:
			_drop_mark(id)
			marks_expired += 1
			continue
		var visual: Variant = mark.get("visual", null)
		if is_instance_valid(visual):
			(visual as Node3D).global_position = node.global_position + Vector3.UP * _mark_height(node)
	for id: int in _progress.keys():
		var holder := instance_from_id(id) as Node3D
		if holder == null or not holder.is_inside_tree() or holder.get("is_dead") == true:
			_progress.erase(id)
	if _queue.is_empty():
		return
	# At most MAX_EXPLOSIONS_PER_STEP; the flow gate is asked before EVERY
	# explosion, so a kill that opens a modal stops the rest (no catch-up).
	_queue.drain(MAX_EXPLOSIONS_PER_STEP, _explode.bind(effect_root), _may_resolve.bind(flow))


func _may_resolve(flow: RunFlow) -> bool:
	return flow == null or flow.is_playing()


func _explode(blast: Dictionary, effect_root: Node) -> void:
	# Trigger (the queued entry) -> target selection -> damage; the audio
	# event and the presentation never decide a target or a damage value.
	explosions_done += 1
	# Audio event before any damage: a blast kill that opens a choice still
	# belongs to this resolved explosion (see AUDIO EVENTS).
	blast_executed.emit()
	var space := _space(effect_root)
	var center: Vector3 = blast["position"]
	var radius := float(blast["radius"])
	var damage := float(blast["damage"])
	_flash(effect_root, center, radius)
	blast_shown.emit(center, radius)
	if space == null or damage <= 0.0:
		return
	var targets := queries.area_targets(space, center, radius, MAX_TARGETS, MAX_VERTICAL_GAP, int(blast["source_id"]))
	for enemy in targets:
		# Re-checked without a query: a target may have died since selection
		# (an earlier victim's kill pipeline); never hit a corpse.
		if not EffectQueries.usable_target(enemy, center.y, MAX_VERTICAL_GAP):
			continue
		blast_hits += 1
		blast_damage += damage
		enemy.call("take_attributed_hit", damage, DamageSource.POWDER_BLAST)


# ---------------------------------------------------------------- helpers --

func _next_order() -> int:
	_order += 1
	return _order


func _forget_oldest_progress() -> void:
	var oldest := -1
	var oldest_order := 0
	for id: int in _progress.keys():
		var order := int((_progress[id] as Dictionary)["order"])
		if oldest < 0 or order < oldest_order:
			oldest = id
			oldest_order = order
	if oldest >= 0:
		_progress.erase(oldest)


func _replace_oldest_mark() -> void:
	var oldest := -1
	var oldest_order := 0
	for id: int in _marks.keys():
		var order := int((_marks[id] as Dictionary)["order"])
		if oldest < 0 or order < oldest_order:
			oldest = id
			oldest_order = order
	if oldest >= 0:
		_drop_mark(oldest)
		marks_replaced += 1


func _drop_mark(id: int) -> void:
	if not _marks.has(id):
		return
	_free_visual((_marks[id] as Dictionary).get("visual", null))
	_marks.erase(id)


func _free_visual(visual: Variant) -> void:
	if is_instance_valid(visual):
		(visual as Node).queue_free()


static func _space(effect_root: Node) -> PhysicsDirectSpaceState3D:
	var spatial := effect_root as Node3D
	if spatial == null or not spatial.is_inside_tree():
		return null
	return spatial.get_world_3d().direct_space_state


static func _mark_height(enemy: Node3D) -> float:
	var definition: Variant = enemy.get("definition")
	if definition is EnemyDefinition:
		return (definition as EnemyDefinition).height + 0.35
	return 2.2


func _make_mark_visual(effect_root: Node, enemy: Node3D, order: int) -> MeshInstance3D:
	if effect_root == null or not effect_root.is_inside_tree():
		return null
	var ring := MeshInstance3D.new()
	# Unique name: Godot would rename a duplicate sibling ("@PowderMark@N").
	ring.name = "PowderMark_%d" % order
	ring.set_meta(VISUAL_META, MARK_KIND)
	ring.mesh = shared_mark_mesh()
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	effect_root.add_child(ring)
	ring.global_position = enemy.global_position + Vector3.UP * _mark_height(enemy)
	return ring


func _flash(effect_root: Node, center: Vector3, radius: float) -> void:
	if effect_root == null or not effect_root.is_inside_tree() or _blasts.size() >= MAX_LIVE_BLASTS:
		return
	var ring := MeshInstance3D.new()
	ring.name = "PowderBlast_%d" % _next_order()
	ring.set_meta(VISUAL_META, BLAST_KIND)
	ring.set_meta(BLAST_AGE_META, 0.0)
	ring.set_meta(BLAST_RADIUS_META, radius)
	ring.mesh = shared_blast_mesh()
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The REAL radius at once, in whole 0.10 m cells (no growing scale).
	ring.material_override = GunslingerArt.rim_material(radius, 0)
	effect_root.add_child(ring)
	ring.global_position = center + Vector3.UP * BLAST_LIFT
	# The unit plane (2 x 2 m) covers the rim texture's whole cell grid.
	var extent := GunslingerArt.rim_extent(radius)
	ring.scale = Vector3(extent, 1.0, extent)
	_blasts.append(ring)


func _age_blasts(step: float) -> void:
	# The rims age only with PLAYING steps (see VISUALS): three cooling stages,
	# then freed. Entries freed elsewhere (effect-root clean-up) are dropped.
	for index in range(_blasts.size() - 1, -1, -1):
		var entry: Variant = _blasts[index]
		if not is_instance_valid(entry) or (entry as Node).is_queued_for_deletion():
			_blasts.remove_at(index)
			continue
		var ring := entry as MeshInstance3D
		var age := float(ring.get_meta(BLAST_AGE_META, 0.0)) + step
		if age >= BLAST_SECONDS:
			ring.queue_free()
			_blasts.remove_at(index)
			continue
		ring.set_meta(BLAST_AGE_META, age)
		ring.material_override = GunslingerArt.rim_material(float(ring.get_meta(BLAST_RADIUS_META, 1.0)),
			GunslingerArt.rim_stage(age, BLAST_SECONDS))


static func shared_mark_mesh() -> PlaneMesh:
	# The flat pixel reticle above a marked target (11 x 11 texels, 0.055 m).
	if _mark_mesh == null:
		_mark_mesh = PlaneMesh.new()
		_mark_mesh.size = Vector2.ONE * float(GunslingerArt.MARK_TEXELS) * GunslingerArt.PIXEL_SIZE
		_mark_mesh.material = GunslingerArt.mark_material()
	return _mark_mesh


static func shared_blast_mesh() -> PlaneMesh:
	# A unit plane (half width 1 m); each rim node scales it to its cell grid
	# and wears the shared rim material of its real radius and stage.
	if _blast_mesh == null:
		_blast_mesh = PlaneMesh.new()
		_blast_mesh.size = Vector2(2.0, 2.0)
	return _blast_mesh
