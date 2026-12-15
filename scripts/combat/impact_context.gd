extends RefCounted

# ---------------------------------------------------------------------------
# ImpactContext: the bounded HEAVY IMPACT budget of ONE original trigger.
#
# Player creates one per shotgun trigger when WeaponStats.impact_damage > 0
# and stores it on the AttackPayload (AttackPayload.impact). Every pellet,
# every Pierce hit and the Double Blast follow-up of that trigger share this
# one object (make_follow_up copies the reference). It is the ONLY mutable
# part of a payload: everything else stays a frozen snapshot.
#
# A pellet that hits a SURVIVOR which accepted real weapon knockback arms that
# enemy with this context (Enemy.arm_impact). While the armed enemy is still
# carrying the knockback, its OWN slide contacts (no extra query, no area)
# are checked; the first eligible enemy body it slams into takes `damage`
# (Enemy.take_attributed_hit with DamageSource.IMPACT) and the source disarms.
#
# RULES (claim() is the single gate)
#   - at most MAX_PROCS successful impacts per trigger in total;
#   - one SOURCE body procs at most once per trigger;
#   - one TARGET body receives at most one impact per trigger;
#   - a body never hits itself.
# Impact damage is flat (no crit, no execute), applies no knockback, bleed or
# other on-hit effect, and an IMPACT kill starts no death proc (DamageSource).
# Nothing recurses: only a direct pellet hit arms a body.
#
# MEMORY
# Only successful procs record instance IDs, so both lists hold at most
# MAX_PROCS ints. The object dies with the last payload/bullet/armed enemy
# referencing it (RefCounted); nothing global keeps dead actors.
#
# PRESENTATION (Scattergunner pixel effects; never read by claim(), damage or any rule above)
#   style     the trigger's presentation provenance, frozen by Player when it
#             creates the context (ScattergunnerPixelArt.STYLE_ID for an owned,
#             non-incendiary shotgun trigger, else &""). An armed body keeps
#             it after any loadout / Ultimate change; nothing re-derives it
#             from the current player. Set once in _init, never written later.
#   observer  optional Callable(point: Vector3, direction: Vector3) attached
#             by the run's CombatController for an owned style only.
#             note_collision() is called by Enemy._try_impact AFTER a
#             CLAIM_OK impact's damage call (never for a refused claim, the
#             arming or a disarm), with the contact's floor point and the
#             source's knock direction. It may draw and request a cue; it can
#             never change the impact, the kill pipeline or another proc.
# The one-argument constructor (and the default &"" style) keep every older
# caller exactly as before: no observer, no presentation.
# ---------------------------------------------------------------------------

const MAX_PROCS := 3

const CLAIM_OK := 0
const CLAIM_SPENT := 1
const CLAIM_SOURCE_USED := 2
const CLAIM_TARGET_USED := 3
const CLAIM_SELF := 4

var damage: float = 0.0
var procs: int = 0
var _sources: Array[int] = []
var _targets: Array[int] = []
# Presentation provenance and sink (see PRESENTATION).
var style: StringName = &""
var observer: Callable = Callable()
var collisions_noted: int = 0


func _init(amount: float = 0.0, presentation_style: StringName = &"") -> void:
	damage = maxf(0.0, amount) if is_finite(amount) else 0.0
	style = presentation_style


func note_collision(point: Vector3, direction: Vector3) -> void:
	# A CONFIRMED impact (see PRESENTATION): diagnostics, then the optional sink.
	collisions_noted += 1
	if observer.is_valid():
		observer.call(point, direction)


func is_spent() -> bool:
	return procs >= MAX_PROCS or damage <= 0.0


func can_arm(source_id: int) -> bool:
	return not is_spent() and not _sources.has(source_id)


func claim(source_id: int, target_id: int) -> int:
	# Reserves one impact for (source -> target). Returns CLAIM_OK when the
	# caller must now deal `damage`; any other code means "no impact".
	if source_id == target_id:
		return CLAIM_SELF
	if is_spent():
		return CLAIM_SPENT
	if _sources.has(source_id):
		return CLAIM_SOURCE_USED
	if _targets.has(target_id):
		return CLAIM_TARGET_USED
	_sources.append(source_id)
	_targets.append(target_id)
	procs += 1
	return CLAIM_OK
