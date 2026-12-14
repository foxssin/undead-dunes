extends RefCounted

# ---------------------------------------------------------------------------
# EnemyInteractions: the run-owned Step 9 service that lets OPTED-IN enemy
# ground effects damage NORMAL enemy units (docs/ARCHITECTURE.md "Enemy
# interactions (Step 9)"). Preloaded (never a global class); created and
# driven by CombatController. It owns:
#
# 1. THE ONE ACTIVE GAMEPLAY CLOCK
#    tick(delta) is called once per Arena PLAYING physics step (CombatController
#    .advance_effects, Arena PHYSICS ORDER). active_step() counts those steps;
#    pauses, modals, travel and results call nothing, so nothing ages there
#    and nothing is banked. The ASSIST window (5 s) and the PERSISTENT
#    interval (1 s) are whole physics steps at the project's physics rate
#    (EnemyEffectRules.steps_for_seconds). Exposure integrates the ACTIVE
#    physics steps in which a target is OBSERVED inside an ACTIVE field (see
#    EXPOSURE ACCOUNTING below).
#
# 2. FREEZING AT REQUEST TIME (freeze_request)
#    CombatController calls it inside the producer's own hazard_requested /
#    shaped_hazard_requested emit, BEFORE forwarding the request to
#    HazardField. It reads the producer exactly once:
#      boss    group "bosses" + its authoritative hazard_attack_serial: one
#              ledger per attack ("b:<owner>:<serial>") shared by every piece,
#              one chain root per attack (every piece is a root effect)
#      death   a GENUINELY dead enemy requesting its own death_hazard: the
#              killing hit decides
#                - an earlier Step 9 field killed it (ENEMY / ENVIRONMENT
#                  source, a Step 9 attack key): a FOLLOW-UP of that root,
#                  generation + 1, instigator CARRIED from the killing hit;
#                  refused (generation / root / step budget, released root,
#                  closed) -> NO descendant field at all (suppress)
#                - anything else: a NEW root (generation 0). The instigator is
#                  the PLAYER only for an honest player kill: a migrated
#                  player hit with a known instigator id, or the explicit
#                  legacy player family converted to the ACTUAL run player id
#                  (never inferred from an unknown / NONE / anonymous hit);
#                  otherwise the dead Bloated itself (pure enemy chain). A
#                  refused root keeps the hazard EXACTLY as before (player
#                  contact, visuals); it only gets no enemy context.
#    Everything is frozen into an EnemyEffectContext (values only). Nothing
#    later reads the producer node; it may be freed at once.
#
# 3. BOUNDED, FAIR TARGET WORK (resolve)
#    Once per PLAYING physics step, after the weapon effects. Only ACTIVE,
#    non-evicted pieces of the CURRENT epoch (HazardField.enemy_effect_fields)
#    are processed; WARNING and FADING never damage. Fields are visited in a
#    ROTATING order. Per field ONE bounded cylinder query (EffectQueries, the
#    enemy hit layer, MAX_CANDIDATES_PER_FIELD) pages through the candidates:
#    bodies already processed in the current sweep are excluded by RID until
#    a non-full query completes the sweep (the field's sweep counter then
#    advances), so with more bodies than the page every eligible target is
#    reconfirmed once per sweep (never the same first bodies forever). Across
#    all fields at most MAX_CHECKS_PER_STEP candidate checks and
#    MAX_HITS_PER_STEP damage calls per step. Exhausted damage calls do NOT end
#    the step: the remaining checks still confirm exposure membership (owed
#    poison quanta wait for a later step in which the target is observed
#    inside; a discrete / persistent boss ledger is not written without its
#    damage call). This sweep is the ACQUISITION of poison members; their
#    per-step exposure is integrated by the member pass (EXPOSURE
#    ACCOUNTING). Per candidate:
#      eligible  alive, damageable now, in the tree, not queued for deletion,
#                not the effect's own owner, NOT a boss (boss immunity; the
#                receiver refuses again), within MAX_VERTICAL_GAP of the
#                field's ground height
#      inside    the field's OWN geometry with the target's real body radius:
#                circle radius + body radius, or HazardShape.contains_point
#                with the body radius as margin (marked area == hurt area)
#      sight     ONE current world ray fact (scenery blocks, other enemies
#                never do) from the piece's own reference point (centre /
#                apex / the lane axis point / the arc point at the target's
#                bearing); an IDENTICAL ray of the same resolve may supply it
#                (3c PER-RESOLVE OBSERVATION MEMO)
#      ledger    EXPOSURE: lifetime [exposure, dealt, confirmed_at, member,
#                credited] per puddle and target (EnemyEffectRules EXPOSURE
#                RECORD; re-entry never resets exposure or dealt; whole
#                quanta, capped at 100 HP; see EXPOSURE ACCOUNTING);
#                DISCRETE: once per attack ledger and target;
#                PERSISTENT: at most once per 1 s of active clock per attack
#                ledger and target. The ledger is written BEFORE the damage
#                call (atomic: a reentrant listener cannot double-hit).
#    An outside, sight-blocked or ineligible observation of a target that
#    has an exposure record in that puddle BREAKS its CURRENT membership; the
#    target stays KNOWN (3b).
#
# 3b. EXPOSURE ACCOUNTING (Step 9 Fix02 / Fix03 / Fix05: observed in-shape
#    time with CURRENT sight per step, for every KNOWN target)
#    A crowded target is reached by the paged acquisition sweep only once per
#    sweep, so the sweep cannot see a short exit between two of its visits.
#    Crediting the time BETWEEN two positive visits would bill unseen outside
#    time (the rejected Fix01 bracket). Exposure is therefore integrated at
#    physics-step resolution, and ONLY for steps in which the target was
#    actually observed inside:
#      acquire   a FULL confirmation by the sweep (eligible, inside the
#                field's own geometry, clear sight, field ACTIVE, current
#                epoch) makes the target KNOWN to that puddle (its lifetime
#                record) and a MEMBER, stamps index 2 (confirmed_at) and
#                credits THIS step's delta once
#                (EnemyEffectRules.exposure_confirm): no entry burst, nothing
#                before the first confirmation
#      known vs member (Fix05) KNOWN = the record exists (created only by a
#                full confirmation, kept until the puddle's ledger is released
#                or the epoch is cleared); MEMBER = the CURRENT observation
#                fact (index 3). A broken membership never forgets the target
#      integrate after the sweep, the known-record pass (_integrate_members)
#                observes EVERY KNOWN uncapped record (member or not) of every
#                ACTIVE current-epoch puddle in this same step with a CURRENT
#                check: instance lookup, the candidate eligibility reads, the
#                field's own planar geometry with the real body radius and
#                then (Step 9 Fix03) ONE current WORLD sight fact from the
#                piece's reference point to the target's current position
#                (_observe_in_field, shared with the sweep; no shape query).
#                Inside with clear sight: this step's delta
#                (exposure_observe_known; at most one delta per target and
#                step, a step already credited by its confirmation is skipped:
#                that confirmation established its own current sight in this
#                same step); a known non-member becomes a member again
#                (Fix05: the step it returns inside with clear sight is
#                credited at once, no wait for the next paged confirmation;
#                index 2 is NOT written, it stays the last full paged
#                confirmation). Outside / ineligible / sight BLOCKED: the
#                membership ENDS, nothing is credited and nothing is paid; the
#                target is observed again in the next step. A FREED id
#                (terminal: never valid again) is answered in O(1) without an
#                observation slot or a ray; its record (cap / dedupe) stays
#      break     an outside / blocked / ineligible sweep observation also ends
#                the membership (_break_membership); the record stays known
#    Sight is CURRENT for every credited step and every damage call (Fix03):
#    every sight fact is established inside the SAME resolve call that uses
#    it and is dropped before any foreign code runs (3c). No sight fact
#    survives a physics step, a damage call or the end of the resolve, so a
#    member that walks behind scenery (or a collider that appears) between
#    two sweep visits earns nothing for the occluded step, is never hit
#    through the wall and is never paid for that step later. Active time is
#    the PLAYING clock: a pause
#    runs no step and credits nothing (no catch-up); WARNING / FADING pieces
#    are never listed, so their steps are never credited. clear() drops every
#    record (new epoch). A sparse field (every target confirmed every step)
#    credits exactly one delta per step, the unchanged single-target
#    behaviour; a dense field credits the same, so 25 HP/s holds at density.
#    Owed whole quanta are paid as ONE damage call in a step in which the
#    target is observed inside WITH CURRENT CLEAR SIGHT (sweep or known-record
#    pass), never beyond the cap;
#    with the damage budget exhausted they wait for such a later step (never
#    to a body not observed inside again, never after the field stops being
#    ACTIVE). Lifetime exposure / dealt never reset on re-entry.
#    A KNOWN target therefore earns 25 HP/s for EVERY inside step with clear
#    sight, across short exits and occlusion, until its cap.
#    BOUND (under-credit only): the steps of a target's FIRST discovery before
#    its first full confirmation (at most one sweep; the unavoidable initial
#    discovery lag of the bounded paged acquisition) and, if
#    MAX_MEMBER_CHECKS_PER_STEP were ever exhausted, the unchecked records'
#    steps are NOT credited (it covers 6 puddles x 256 records, i.e. every
#    record of every concurrent puddle, so this never happens with the shipped
#    data). Nothing unobserved or occluded is ever billed.
#    COST: acquisition at most MAX_CHECKS_PER_STEP (96) candidate checks and
#    one shape query per processed field (<= 12 nodes); known-record pass at
#    most MAX_MEMBER_CHECKS_PER_STEP (1536) checks (a known target outside the
#    geometry costs its reads but no ray; a freed id costs O(1)). Every check
#    needs AT MOST ONE
#    current sight fact (only after eligibility and geometry passed), and a
#    fact is either ONE world ray or the result of an IDENTICAL ray already
#    cast in the same observation generation (3c). So at most 1536 + 96 =
#    1632 WORLD rays per step in the theoretical worst case (6 fully
#    overlapping puddles x 240 uncapped actors with pairwise different
#    reference points; <= 1440 with the 240 actor cap); one full 240-actor
#    puddle casts <= 240 rays (in practice ~208-224 member rays, the step's
#    own page is credited by its confirmations). Capped records, the step's
#    confirmed page and never-confirmed bodies (no record: initial discovery
#    stays with the paged sweep) are skipped without a check;
#    MAX_HITS_PER_STEP (32) damage calls per step shared by both passes.
#    Storage: one 5-value record per puddle and target (<=
#    MAX_TARGETS_PER_LEDGER; Fix05 adds no storage: the record IS the known
#    fact), one sweep counter per live piece and the
#    fixed-size observation slots of 3c (nothing in them is valid outside the
#    resolve that wrote it).
#
# 3c. PER-RESOLVE OBSERVATION MEMO (Step 9 Fix04: same-step reuse, no stale
#    fact)
#    Overlapping pieces observe the same bodies many times in ONE resolve
#    (six puddles x one crowd: the same target is checked once per piece).
#    _observe(target id) reads the field-independent facts of a target ONCE
#    per observation generation into a slot: instance validity, the
#    eligibility reads of EffectQueries.usable_target without the per-field
#    height gap (in the tree, not dead, can_take_damage, take_attributed_hit),
#    not queued for deletion, the take_provenanced_hit receiver, the boss hook
#    (refuses_enemy_effects; a body without it fails closed as before), the
#    CURRENT global position and the real body radius. _observe_in_field
#    then applies the per-piece rules (owner, height gap, the piece's own
#    geometry) and the sight rule. A slot also remembers its LAST ray: the
#    physics space (instance id), the exact `from` and `to` points and the
#    result. A later check of the same target in the same generation reuses
#    that result ONLY when the space, `from` and `to` are bit-identical
#    (Vector3 ==), i.e. the very same ray (co-centred circles / sectors, the
#    sweep and the member pass of identical pieces); any other origin or
#    target point casts a new ray and replaces the remembered one.
#    The generation is renewed (every slot becomes invalid) at the START and
#    the END of every resolve, after EVERY damage call (_hit: the receiver,
#    death, signals, procs, rewards, spawns and any listener are foreign code
#    that may move bodies, add / move / remove colliders or free nodes) and
#    by clear() / close(). Between two renewals only this service's own code
#    and read-only queries run (the eligibility hooks can_take_damage /
#    refuses_enemy_effects / get_body_radius, HazardField's can_infect /
#    enemy_effect_fields, RunFlow.is_playing, the physics shape / ray
#    queries); none of them moves a body or a collider, and no physics step
#    can occur inside one synchronous resolve, so a reused fact is exactly the
#    fact a new identical query would return. Nothing is ever reused across
#    physics steps, frames, pauses or epochs (a stationary target still gets
#    a fresh ray in every resolve: walls may change). Bound: at most
#    Rules.MAX_OBSERVATION_MEMO slots (preallocated typed arrays, no
#    per-target allocation); if a resolve ever observed more distinct ids, the
#    index is dropped and refilled (observation_overflows): only reuse is
#    lost, never correctness.
#    Damage goes ONLY through Enemy.take_provenanced_hit with the piece's
#    frozen provenance (ENEMY source, DamageSource.NONE, opt-in policy).
#    After every damage call the step re-checks the flow (PLAYING), closed,
#    the epoch and the field: a kill that ends the run, starts travel, clears
#    or evicts can never let the rest of this step's work resume.
#
# 4. BOOKKEEPING RELEASE AND EPOCHS
#    Each resolve first releases every chain root, ledger, candidate page and
#    sweep counter that no PENDING or LIVE piece references any more (HazardField.
#    enemy_effect_contexts). Roots use monotonic tokens (EnemyChainBudget), so
#    a released root can never be reopened by a retired callback, and there
#    is no permanent saturation. clear() (travel / area swap) starts a new
#    epoch: older pieces are stale and never damage. close() (secured finale,
#    result) refuses everything for good.
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/combat/enemy_effect_rules.gd")
const ChainBudget := preload("res://scripts/combat/enemy_chain_budget.gd")
const EffectContext := preload("res://scripts/combat/enemy_effect_context.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")

var flow: RunFlow = null
var hazards: Node3D = null
# The ACTUAL run player's instance id (the explicit legacy-player conversion;
# compared only, never dereferenced). 0 = unknown: no conversion at all.
var player_id: int = 0
var budget := ChainBudget.new(Rules.MAX_FOLLOW_UP_GENERATIONS, Rules.MAX_CHAIN_EFFECTS_PER_STEP,
	Rules.MAX_EFFECTS_PER_ROOT, Rules.MAX_TRACKED_ROOTS)
var queries := EffectQueries.new()

var _active_step: int = 0
var _active_seconds: float = 0.0
var _assist_window_steps: int = 300
var _persistent_interval_steps: int = 60
var _closed := false
var _resolving := false
var _next_effect_id: int = 1
var _field_cursor: int = 0
# ledger key -> {target instance id: record}. At most MAX_LEDGERS ledgers,
# each at most MAX_TARGETS_PER_LEDGER targets.
var _ledgers: Dictionary = {}
# boss attack ledger key -> its chain root token (while tracked).
var _attack_roots: Dictionary = {}
# effect id -> Array[RID] processed in the current candidate sweep.
var _pages: Dictionary = {}
# effect id -> completed candidate sweeps of that piece (EXPOSURE ACCOUNTING).
var _sweeps: Dictionary = {}
# Per-step work budgets across all fields (set at the start of every resolve;
# nested resolves are refused, so no other caller can touch them).
var _work_checks: int = 0
var _work_hits: int = 0

# PER-RESOLVE OBSERVATION MEMO (3c). Field-independent target facts.
const OBS_UNUSABLE := 0
const OBS_REFUSES := 1
const OBS_USABLE := 2
# A slot's remembered ray.
const RAY_NONE := 0
const RAY_CLEAR := 1
const RAY_BLOCKED := 2
# Outcome of ONE observation of one target for one piece (_observe_in_field).
const SEEN_INELIGIBLE := 0
const SEEN_BOSS := 1
const SEEN_OUTSIDE := 2
const SEEN_BLOCKED := 3
const SEEN_CLEAR := 4
# target id -> slot, for the CURRENT resolve only (cleared at its start / end).
var _memo_slots: Dictionary = {}
var _memo_count: int = 0
# A slot is valid only while its stamp equals _memo_generation (renewed at
# resolve start / end, after every damage call, by clear() / close()).
var _memo_generation: int = 0
var _memo_stamp := PackedInt64Array()
var _memo_state := PackedByteArray()
var _memo_position := PackedVector3Array()
var _memo_radius := PackedFloat64Array()
var _memo_ray := PackedByteArray()
var _memo_ray_space := PackedInt64Array()
var _memo_ray_from := PackedVector3Array()
var _memo_ray_to := PackedVector3Array()

# Diagnostics (tests and QA; gameplay never reads them).
var requests_seen: int = 0
var contexts_frozen: int = 0
var roots_refused: int = 0
var descendants_admitted: int = 0
var descendants_suppressed: int = 0
var legacy_player_conversions: int = 0
var ledgers_refused: int = 0
var ledgers_released: int = 0
var ledger_targets_refused: int = 0
var stale_fields_skipped: int = 0
var candidate_checks: int = 0
var candidates_ineligible: int = 0
var bosses_skipped: int = 0
var outside_skipped: int = 0
var sight_blocked: int = 0
var hits_offered: int = 0
var damage_offered: float = 0.0
var kills_caused: int = 0
# Credited exposure steps in total / by a full confirmation / by the member
# pass, member checks made, steps whose member pass hit its bound.
var exposure_samples: int = 0
var exposure_confirmations: int = 0
var exposure_member_steps: int = 0
var member_checks: int = 0
var member_budget_exhausted: int = 0
var max_member_checks_in_step: int = 0
var memberships_broken: int = 0
# Step 9 Fix03: current-sight rays cast by the member pass (at most one per
# member check, so never more than max_member_checks_in_step in a step) and
# member steps refused because that ray was blocked (nothing credited / paid).
var member_sight_rays: int = 0
var member_sight_blocked: int = 0
# Step 9 Fix04 (3c): member_sight_rays above counts the member pass's current
# sight FACTS (one per member check that passed eligibility and geometry, as
# before); these split every sight fact of both passes into world rays
# actually cast and identical same-generation rays reused
# (sight_checks == sight_rays_cast + sight_rays_shared + facts without a
# physics space, which fail closed without a ray). observations_made /
# observations_reused: field-independent target reads done / reused;
# observation_damage_resets: generations dropped after a damage call;
# observation_overflows: the slot bound was reached (only reuse is lost).
var sight_checks: int = 0
var sight_rays_cast: int = 0
var sight_rays_shared: int = 0
var observations_made: int = 0
var observations_reused: int = 0
var observation_damage_resets: int = 0
var observation_overflows: int = 0
# Step 9 Fix05 (KNOWN-RECORD PASS): per-step checks of KNOWN records that were
# not current members (included in member_checks), such known targets observed
# inside with current clear sight again (membership restored without a paged
# confirmation), the steps credited by those restorations, and checks of
# freed (terminal) ids answered without an observation (included in
# member_checks).
var known_checks: int = 0
var known_reentries: int = 0
var known_reentry_steps: int = 0
var known_freed_skips: int = 0
var hits_deferred: int = 0
var work_budget_exhausted: int = 0
var steps_interrupted: int = 0
var nested_resolves_refused: int = 0
var max_checks_in_step: int = 0
var max_hits_in_step: int = 0
var max_fields_in_step: int = 0


func _init() -> void:
	var rate := int(Engine.physics_ticks_per_second)
	_assist_window_steps = Rules.steps_for_seconds(Rules.ASSIST_WINDOW_SECONDS, rate)
	_persistent_interval_steps = Rules.steps_for_seconds(Rules.PERSISTENT_INTERVAL_SECONDS, rate)
	# 3c: fixed-size observation slots, allocated once (never per target).
	var slots := Rules.MAX_OBSERVATION_MEMO
	_memo_stamp.resize(slots)
	_memo_stamp.fill(-1)
	_memo_state.resize(slots)
	_memo_position.resize(slots)
	_memo_radius.resize(slots)
	_memo_ray.resize(slots)
	_memo_ray_space.resize(slots)
	_memo_ray_from.resize(slots)
	_memo_ray_to.resize(slots)


func setup(run_flow: RunFlow, hazard_field: Node3D, run_player: Node3D) -> void:
	flow = run_flow
	hazards = hazard_field
	player_id = run_player.get_instance_id() if is_instance_valid(run_player) else 0


# ------------------------------------------------------------------ clock --

func tick(delta: float) -> void:
	# ONE active PLAYING physics step (see THE ONE ACTIVE GAMEPLAY CLOCK).
	_active_step += 1
	_active_seconds += maxf(delta, 0.0) if is_finite(delta) else 0.0


func active_step() -> int:
	return _active_step


func active_seconds() -> float:
	return _active_seconds


func assist_window_steps() -> int:
	return _assist_window_steps


func persistent_interval_steps() -> int:
	return _persistent_interval_steps


func is_closed() -> bool:
	return _closed


# ------------------------------------------------------- request freezing --

func freeze_request(definition: HazardDefinition, source_id: int) -> Dictionary:
	# See FREEZING AT REQUEST TIME. Returns a NEW dictionary:
	#   context   the frozen EnemyEffectContext, or null (the hazard is created
	#             exactly as before and never hurts an enemy)
	#   suppress  true ONLY for a refused poison FOLLOW-UP: no field at all
	requests_seen += 1
	var none := {"context": null, "suppress": false}
	if definition == null or source_id == 0 or not Rules.is_opted_in(definition.id):
		return none
	if not is_instance_id_valid(source_id):
		return none
	var source := instance_from_id(source_id) as Node3D
	if source == null:
		return none
	var serial := int(Engine.get_physics_frames())
	if source.is_in_group(&"bosses") and "hazard_attack_serial" in source:
		if Rules.mode_for(definition.id, Rules.PRODUCER_BOSS) == Rules.MODE_NONE:
			return none
		return {"context": _freeze_boss(definition, source, source_id, serial), "suppress": false}
	if Rules.mode_for(definition.id, Rules.PRODUCER_DEATH) == Rules.MODE_NONE:
		return none
	var death: DeathContext = null
	if source.has_method(&"get_death_context"):
		death = source.call(&"get_death_context") as DeathContext
	var enemy_definition := source.get("definition") as EnemyDefinition
	if death == null or death.victim_id != source_id or enemy_definition == null \
			or enemy_definition.death_hazard != definition:
		return none
	return _freeze_death(definition, death, source_id, serial)


func _freeze_boss(definition: HazardDefinition, source: Node3D, source_id: int, serial: int) -> RefCounted:
	var attack_serial := int(source.get("hazard_attack_serial"))
	var ledger_key := "b:%d:%d" % [source_id, attack_serial]
	var root := int(_attack_roots.get(ledger_key, 0))
	if root != 0 and budget.is_tracked(root):
		# A further piece of the SAME attack: one more root effect, shared ledger.
		if budget.admit(root, 0, serial) != ChainBudget.ADMITTED:
			roots_refused += 1
			return null
	else:
		if not _ledgers.has(ledger_key) and _ledgers.size() >= Rules.MAX_LEDGERS:
			ledgers_refused += 1
			return null
		root = budget.open_root(serial)
		if root == 0:
			roots_refused += 1
			return null
		_attack_roots[ledger_key] = root
	if not _ledgers.has(ledger_key):
		_ledgers[ledger_key] = {}
	var provenance := HitProvenance.new(CombatTeam.ENEMY, source_id, DamageSource.NONE, &"",
		Rules.ATTACK_KEY_BOSS_GROUND, attack_serial, 0, CombatTeam.ENEMY, source_id, root, 0,
		Rules.field_policy() as TargetPolicy, false)
	return _make_context(definition.id, Rules.mode_for(definition.id, Rules.PRODUCER_BOSS), source_id, ledger_key,
		root, 0, provenance)


func _freeze_death(definition: HazardDefinition, death: DeathContext, source_id: int, serial: int) -> Dictionary:
	var killing := death.get_killing_hit()
	var effect_mode := Rules.mode_for(definition.id, Rules.PRODUCER_DEATH)
	if _is_chain_hit(killing):
		# FOLLOW-UP of an existing chain (see FREEZING AT REQUEST TIME).
		var generation := killing.generation + 1
		var root := killing.chain_root_id
		if _ledgers.size() >= Rules.MAX_LEDGERS:
			ledgers_refused += 1
			descendants_suppressed += 1
			return {"context": null, "suppress": true}
		if budget.admit(root, generation, serial) != ChainBudget.ADMITTED:
			descendants_suppressed += 1
			return {"context": null, "suppress": true}
		descendants_admitted += 1
		var child := HitProvenance.new(CombatTeam.ENEMY, source_id, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON,
			0, 0, killing.instigator_team, killing.instigator_id, root, generation, Rules.field_policy() as TargetPolicy,
			false)
		var child_key := "p:%d" % _next_effect_id
		_ledgers[child_key] = {}
		return {"context": _make_context(definition.id, effect_mode, source_id, child_key, root, generation, child),
			"suppress": false}
	# A NEW root: the Bloated died by a non-chain cause.
	if _ledgers.size() >= Rules.MAX_LEDGERS:
		ledgers_refused += 1
		return {"context": null, "suppress": false}
	var token := budget.open_root(serial)
	if token == 0:
		roots_refused += 1
		return {"context": null, "suppress": false}
	var instigator_team := CombatTeam.ENEMY
	var instigator_id := source_id
	if killing != null and killing.is_valid():
		if killing.legacy_bridge:
			# DELIBERATE CONVERSION: the explicit legacy player family (melee,
			# bleed, skills, passives, Ultimates) names the ACTUAL run player.
			if killing.legacy_player_family and player_id != 0:
				instigator_team = CombatTeam.PLAYER
				instigator_id = player_id
				legacy_player_conversions += 1
		elif killing.is_player_instigated():
			instigator_team = CombatTeam.PLAYER
			instigator_id = killing.instigator_id
	var provenance := HitProvenance.new(CombatTeam.ENEMY, source_id, DamageSource.NONE, &"", Rules.ATTACK_KEY_POISON,
		0, 0, instigator_team, instigator_id, token, 0, Rules.field_policy() as TargetPolicy, false)
	var key := "p:%d" % _next_effect_id
	_ledgers[key] = {}
	return {"context": _make_context(definition.id, effect_mode, source_id, key, token, 0, provenance),
		"suppress": false}


func _is_chain_hit(killing: HitProvenance) -> bool:
	# A killing hit of a Step 9 field: non-legacy, enemy / environment source,
	# one of this service's stable attack keys (only these fields can damage an
	# enemy with an enemy-owned provenance at all).
	return killing != null and killing.is_valid() and not killing.legacy_bridge \
		and (killing.source_team == CombatTeam.ENEMY or killing.source_team == CombatTeam.ENVIRONMENT) \
		and (killing.attack_key == Rules.ATTACK_KEY_POISON or killing.attack_key == Rules.ATTACK_KEY_BOSS_GROUND)


func _make_context(hazard_id: StringName, effect_mode: int, owner: int, ledger_key: String, root: int, generation: int,
		provenance: HitProvenance) -> RefCounted:
	var context := EffectContext.new(_next_effect_id, hazard_id, effect_mode, owner, ledger_key, root, generation,
		budget.epoch(), provenance)
	_next_effect_id += 1
	contexts_frozen += 1
	return context


# ------------------------------------------------------------ target work --

func resolve(delta: float) -> void:
	# See BOUNDED, FAIR TARGET WORK. Called once per PLAYING physics step.
	if _resolving:
		nested_resolves_refused += 1
		return
	if _closed or not is_finite(delta) or delta <= 0.0 or not _hazards_ready():
		return
	_resolving = true
	# 3c: nothing observed before this resolve is valid in it ...
	_forget_observations(true)
	_release_finished()
	_resolve_fields(delta)
	# ... and nothing observed in it survives it.
	_forget_observations(true)
	_resolving = false


func _hazards_ready() -> bool:
	return hazards != null and is_instance_valid(hazards) and hazards.is_inside_tree()


func _release_finished() -> void:
	# See BOOKKEEPING RELEASE AND EPOCHS.
	var roots := {}
	var ledgers := {}
	var effects := {}
	var epoch := budget.epoch()
	var listed: Array = hazards.call(&"enemy_effect_contexts")
	for value: Variant in listed:
		var context := value as EffectContext
		if context == null or context.epoch != epoch:
			continue
		roots[context.root_token] = true
		ledgers[context.ledger_key] = true
		effects[context.effect_id] = true
	budget.retain_only(roots)
	for key: String in _ledgers.keys():
		if not ledgers.has(key) and _ledgers.erase(key):
			ledgers_released += 1
	for key: String in _attack_roots.keys():
		if not budget.is_tracked(int(_attack_roots[key])):
			_attack_roots.erase(key)
	for id: int in _pages.keys():
		if not effects.has(id):
			_pages.erase(id)
	for id: int in _sweeps.keys():
		if not effects.has(id):
			_sweeps.erase(id)


func _resolve_fields(delta: float) -> void:
	var fields: Array[Node3D] = []
	fields.assign(hazards.call(&"enemy_effect_fields"))
	if fields.is_empty():
		return
	var count := fields.size()
	max_fields_in_step = maxi(max_fields_in_step, count)
	var start := _field_cursor % count
	_field_cursor = (start + 1) % count
	var epoch := budget.epoch()
	_work_checks = Rules.MAX_CHECKS_PER_STEP
	_work_hits = Rules.MAX_HITS_PER_STEP
	var interrupted := false
	for offset in range(count):
		if not _may_continue(epoch):
			steps_interrupted += 1
			interrupted = true
			break
		if _work_checks <= 0:
			# Damage calls alone never end the step (EXPOSURE ACCOUNTING): the
			# remaining checks still confirm membership.
			work_budget_exhausted += 1
			break
		_resolve_field(fields[(start + offset) % count], delta, epoch)
	if not interrupted:
		# The per-step membership integration runs in EVERY step, also when the
		# acquisition checks ran out (it has its own bound).
		_integrate_members(fields, start, delta, epoch)
	max_checks_in_step = maxi(max_checks_in_step, Rules.MAX_CHECKS_PER_STEP - _work_checks)
	max_hits_in_step = maxi(max_hits_in_step, Rules.MAX_HITS_PER_STEP - _work_hits)


func _may_continue(epoch: int) -> bool:
	return not _closed and budget.epoch() == epoch and flow != null and flow.is_playing() and _hazards_ready()


func _field_live(field: Node3D) -> bool:
	return is_instance_valid(field) and not field.is_queued_for_deletion() and bool(field.call(&"can_infect"))


func _resolve_field(field: Node3D, delta: float, epoch: int) -> void:
	if not _field_live(field):
		return
	var context := field.get("enemy_effect") as EffectContext
	if context == null or not context.is_valid() or context.epoch != epoch or not _ledgers.has(context.ledger_key):
		stale_fields_skipped += 1
		return
	var definition := field.get("definition") as HazardDefinition
	if definition == null:
		return
	var shape := field.get("shape") as HazardShape
	# A missing world fails closed: no candidates, no sight.
	var world := field.get_world_3d()
	var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
	var center := field.global_position
	var owner_id := context.owner_id
	var extent := shape.max_extent() if shape != null else definition.radius
	# Step 10 Phase 2 (ESCALATED SLAM ORBIT): an orbiting column is judged on
	# the disc swept along this step's arc; the query grows by the arc's chord.
	var orbiting: Node3D = field if shape == null and field.get(&"orbit") != null else null
	if orbiting != null:
		extent += float(orbiting.call(&"orbit_sweep_extent"))
	var page: Array[RID] = []
	if _pages.has(context.effect_id):
		page = _pages[context.effect_id]
	var sweep := int(_sweeps.get(context.effect_id, 0))
	var candidates := queries.enemies_in_cylinder(space, center + Vector3.DOWN * EffectQueries.AREA_QUERY_DROP,
		extent + Rules.CANDIDATE_BODY_ALLOWANCE, EffectQueries.AREA_QUERY_HEIGHT, Rules.MAX_CANDIDATES_PER_FIELD, page)
	var full := queries.last_raw_results >= Rules.MAX_CANDIDATES_PER_FIELD
	var rids: Array[RID] = queries.last_rids.duplicate()
	var processed := 0
	for index in range(candidates.size()):
		if _work_checks <= 0:
			break
		if not _may_continue(epoch) or not _field_live(field):
			steps_interrupted += 1
			break
		_work_checks -= 1
		candidate_checks += 1
		processed += 1
		if index < rids.size():
			page.append(rids[index])
		var target := candidates[index]
		if not is_instance_valid(target):
			candidates_ineligible += 1
			continue
		var target_id := target.get_instance_id()
		var seen := _observe_in_field(target_id, owner_id, shape, definition.radius, center, space, orbiting)
		if seen != SEEN_CLEAR:
			if seen == SEEN_INELIGIBLE:
				candidates_ineligible += 1
			elif seen == SEEN_BOSS:
				# Boss immunity (and fail closed for a body without the hook).
				bosses_skipped += 1
			elif seen == SEEN_OUTSIDE:
				outside_skipped += 1
			else:
				sight_blocked += 1
			_break_membership(context, target_id)
			continue
		if _apply(context, target, delta, sweep, _work_hits > 0):
			_work_hits -= 1
	if not full and processed == candidates.size():
		# The sweep reached every candidate in range: the next step starts over
		# with the NEXT sweep (the sweep number is stored with a confirmation).
		page.clear()
		_sweeps[context.effect_id] = sweep + 1
	if _pages.has(context.effect_id) or not page.is_empty():
		_pages[context.effect_id] = page


func _forget_observations(drop_index: bool) -> void:
	# 3c: renew the observation generation, so NO slot written before this call
	# is valid after it. `drop_index` (resolve start / end, clear, close) also
	# forgets the id -> slot index itself, so not even an index outlives one
	# resolve. Damage calls renew only the generation (the slots are refreshed
	# in place on their next use).
	_memo_generation += 1
	if drop_index:
		_memo_slots.clear()
		_memo_count = 0


func _observe(target_id: int) -> int:
	# 3c: the slot holding the CURRENT field-independent facts of one target in
	# this observation generation (read now, or read earlier in the same
	# generation). The reads are exactly the candidate eligibility reads
	# (EffectQueries.usable_target without the per-field height gap, not
	# queued, the take_provenanced_hit receiver, the boss hook), the current
	# global position and the real body radius (EffectQueries.body_radius_of).
	var slot := int(_memo_slots.get(target_id, -1))
	if slot >= 0 and _memo_stamp[slot] == _memo_generation:
		observations_reused += 1
		return slot
	if slot < 0:
		if _memo_count >= Rules.MAX_OBSERVATION_MEMO:
			# Bound reached: drop the index and refill it (only reuse is lost).
			observation_overflows += 1
			_memo_slots.clear()
			_memo_count = 0
		slot = _memo_count
		_memo_count += 1
		_memo_slots[target_id] = slot
	observations_made += 1
	var state := OBS_UNUSABLE
	var at := Vector3.ZERO
	var body := EffectQueries.DEFAULT_BODY_RADIUS
	var target: Node3D = null
	if target_id != 0 and is_instance_id_valid(target_id):
		target = instance_from_id(target_id) as Node3D
	if target != null and target.is_inside_tree() and not target.is_queued_for_deletion() and "is_dead" in target \
			and not bool(target.get("is_dead")) and target.has_method(&"can_take_damage") \
			and bool(target.call(&"can_take_damage")) and target.has_method(&"take_attributed_hit") \
			and target.has_method(&"take_provenanced_hit"):
		at = target.global_position
		body = EffectQueries.body_radius_of(target)
		# Boss immunity; a body without the hook fails closed (counted as a boss
		# by the sweep, exactly as before).
		state = OBS_REFUSES
		if target.has_method(&"refuses_enemy_effects") and not bool(target.call(&"refuses_enemy_effects")):
			state = OBS_USABLE
	_memo_stamp[slot] = _memo_generation
	_memo_state[slot] = state
	_memo_position[slot] = at
	_memo_radius[slot] = body
	_memo_ray[slot] = RAY_NONE
	return slot


func _observe_in_field(target_id: int, owner_id: int, shape: HazardShape, radius: float, center: Vector3,
		space: PhysicsDirectSpaceState3D, orbiting: Node3D = null) -> int:
	# `orbiting` (Step 10 Phase 2, optional): an orbiting escalated-slam column.
	# Then `inside` is its disc swept along this step's arc with the real body
	# radius (InfectiousPuddle.orbit_contains) and the sight ray starts at the
	# swept arc's point closest to the target (orbit_closest_point).
	# ONE CURRENT observation of one target for one piece, shared by the sweep
	# and the member pass (the caller keeps its own diagnostics). In order:
	#   eligible  _observe's facts, not the piece's owner, within
	#             MAX_VERTICAL_GAP of the piece's ground height (else
	#             SEEN_INELIGIBLE; a boss / hookless body is SEEN_BOSS)
	#   inside    the piece's OWN geometry with the real body radius: circle
	#             radius + body, or HazardShape.contains_point with the body as
	#             margin (else SEEN_OUTSIDE)
	#   sight     the ONE world ray (see sight) from the piece's reference point
	#             to the target's CURRENT position at AREA_SIGHT_HEIGHT, through
	#             the service's reused query object; the result of an IDENTICAL
	#             ray (same space, bit-identical from / to) of this generation
	#             is reused (3c). A missing space fails closed (SEEN_BLOCKED).
	var slot := _observe(target_id)
	var state := _memo_state[slot]
	if state == OBS_UNUSABLE or target_id == owner_id:
		return SEEN_INELIGIBLE
	var at := _memo_position[slot]
	if not (absf(at.y - center.y) <= Rules.MAX_VERTICAL_GAP):
		return SEEN_INELIGIBLE
	if state != OBS_USABLE:
		return SEEN_BOSS
	var body := _memo_radius[slot]
	if shape != null:
		if not shape.contains_point(at, body):
			return SEEN_OUTSIDE
	elif orbiting != null:
		if not bool(orbiting.call(&"orbit_contains", at, body)):
			return SEEN_OUTSIDE
	elif not EffectQueries.within_flat_reach(center, at, radius + body):
		return SEEN_OUTSIDE
	sight_checks += 1
	if space == null:
		return SEEN_BLOCKED
	var lift := Vector3.UP * EffectQueries.AREA_SIGHT_HEIGHT
	var origin := center
	if shape != null:
		origin = _sight_origin(shape, center, at)
	elif orbiting != null:
		origin = orbiting.call(&"orbit_closest_point", at)
	var eye := origin + lift
	var goal := at + lift
	var space_id := space.get_instance_id()
	if _memo_ray[slot] != RAY_NONE and _memo_ray_space[slot] == space_id and _memo_ray_from[slot] == eye \
			and _memo_ray_to[slot] == goal:
		sight_rays_shared += 1
		return SEEN_CLEAR if _memo_ray[slot] == RAY_CLEAR else SEEN_BLOCKED
	var unblocked := queries.line_clear(space, eye, goal)
	sight_rays_cast += 1
	_memo_ray[slot] = RAY_CLEAR if unblocked else RAY_BLOCKED
	_memo_ray_space[slot] = space_id
	_memo_ray_from[slot] = eye
	_memo_ray_to[slot] = goal
	return SEEN_CLEAR if unblocked else SEEN_BLOCKED


static func _sight_origin(shape: HazardShape, center: Vector3, at: Vector3) -> Vector3:
	# The piece's own reference point for the one world ray (see sight) towards
	# a target standing at `at`.
	if shape == null or shape.kind == HazardShape.Kind.SECTOR:
		return center
	if shape.kind == HazardShape.Kind.LANE:
		var axis := shape.direction()
		var end := center + Vector3(axis.x, 0.0, axis.y) * shape.length
		var point := EffectQueries.closest_on_segment(at, center, end)
		return Vector3(point.x, center.y, point.z)
	var offset := Vector3(at.x - center.x, 0.0, at.z - center.z)
	if offset.length_squared() < 0.000001:
		return center
	return center + offset.normalized() * ((shape.inner_radius + shape.outer_radius) * 0.5)


func _break_membership(context: EffectContext, target_id: int) -> void:
	# An outside / blocked / ineligible observation ends the target's CURRENT
	# exposure membership in this puddle (EXPOSURE ACCOUNTING): this step earns
	# nothing. The target stays KNOWN (its record is kept): the known-record
	# pass observes it again in every later step and credits a step in which it
	# is inside with clear sight again (Fix05). Lifetime exposure and dealt HP
	# are kept.
	if context.mode != Rules.MODE_EXPOSURE or not _ledgers.has(context.ledger_key):
		return
	var record: Variant = (_ledgers[context.ledger_key] as Dictionary).get(target_id, null)
	if Rules.exposure_break(record):
		memberships_broken += 1


func _integrate_members(fields: Array[Node3D], start: int, delta: float, epoch: int) -> void:
	# EXPOSURE ACCOUNTING, integrate: ONE CURRENT observation of every KNOWN
	# uncapped record (Step 9 Fix05: member or not; the record's existence is
	# the known fact, membership only the current one) of every ACTIVE
	# current-epoch poison puddle in this physics step,
	# bounded by Rules.MAX_MEMBER_CHECKS_PER_STEP (fields in the same rotating
	# order as the sweep). A known target qualifies for THIS step only when it is
	# eligible, inside the field's own geometry AND has clear WORLD sight right
	# now (Step 9 Fix03: one current sight fact per record that passed the
	# cheap checks; Fix04: a fact of an IDENTICAL ray of this same observation
	# generation may supply it, never one from an earlier step or from before a
	# damage call, see 3c). Only such a step is credited and only in such a
	# step is anything paid. A known target that returns inside with clear
	# sight after an outside / blocked / ineligible step is credited in THIS
	# step (Fix05: no wait for the next paged confirmation; index 2 of its
	# record is not touched, it stays the last full paged confirmation).
	var count := fields.size()
	var checked := 0
	for offset in range(count):
		if not _may_continue(epoch):
			steps_interrupted += 1
			break
		var field := fields[(start + offset) % count]
		if not _field_live(field):
			continue
		var context := field.get("enemy_effect") as EffectContext
		if context == null or not context.is_valid() or context.mode != Rules.MODE_EXPOSURE or context.epoch != epoch \
				or not _ledgers.has(context.ledger_key):
			continue
		var definition := field.get("definition") as HazardDefinition
		if definition == null:
			continue
		var shape := field.get("shape") as HazardShape
		var center := field.global_position
		var radius := definition.radius
		var owner_id := context.owner_id
		# The field's physics space (looked up once per field and step; a
		# missing world fails closed: every member's sight counts as blocked).
		var world := field.get_world_3d()
		var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
		var ledger: Dictionary = _ledgers[context.ledger_key]
		# The piece's current sweep counter (stored as the membership's sweep
		# when a known target becomes a member again; never index 2).
		var sweep := int(_sweeps.get(context.effect_id, 0))
		for id: int in ledger.keys():
			var record: Variant = ledger.get(id, null)
			if not Rules.exposure_awaits_known(record, _active_step):
				# Not an exposure record, capped, or this step was already
				# credited by its full confirmation: no check needed.
				continue
			if checked >= Rules.MAX_MEMBER_CHECKS_PER_STEP:
				# Bound reached: the remaining records are NOT credited this step.
				member_budget_exhausted += 1
				max_member_checks_in_step = maxi(max_member_checks_in_step, checked)
				return
			checked += 1
			member_checks += 1
			var was_member := int(record[3]) != Rules.MEMBERSHIP_BROKEN
			if not was_member:
				known_checks += 1
			if not is_instance_id_valid(id):
				# TERMINAL: the body was freed (an instance id is never valid again).
				# O(1), no observation slot, no ray; nothing credited or paid. The
				# record itself (cap / dedupe) is kept for the puddle's lifetime.
				known_freed_skips += 1
				Rules.exposure_observe_known(record, delta, _active_step, false, sweep)
				if was_member:
					memberships_broken += 1
				continue
			var seen := _observe_in_field(id, owner_id, shape, radius, center, space)
			if seen == SEEN_BLOCKED or seen == SEEN_CLEAR:
				# Eligibility and geometry passed: this record's CURRENT sight fact.
				member_sight_rays += 1
			if seen != SEEN_CLEAR:
				# Outside / ineligible, or CURRENT SIGHT (Fix03) blocked: checked
				# BEFORE anything is credited or paid. This step earns nothing,
				# nothing is paid, and a membership ends (the target stays KNOWN
				# and is observed again next step; the occluded / outside time is
				# never paid later).
				Rules.exposure_observe_known(record, delta, _active_step, false, sweep)
				if seen == SEEN_BLOCKED:
					member_sight_blocked += 1
				if was_member:
					memberships_broken += 1
				continue
			# Inside with CURRENT clear sight: a known non-member is a member
			# again and THIS step is credited (Fix05), exactly like a member.
			if not was_member:
				known_reentries += 1
			if Rules.exposure_observe_known(record, delta, _active_step, true, sweep) <= 0.0:
				continue
			exposure_member_steps += 1
			exposure_samples += 1
			if not was_member:
				known_reentry_steps += 1
			if _pay_owed(record, id, context, _work_hits > 0):
				_work_hits -= 1
				if not _may_continue(epoch) or not _field_live(field):
					# A kill ended the run, travelled, cleared or evicted: stop.
					steps_interrupted += 1
					max_member_checks_in_step = maxi(max_member_checks_in_step, checked)
					return
	max_member_checks_in_step = maxi(max_member_checks_in_step, checked)


func _member_target(target_id: int) -> Node3D:
	# The member's node, or null when it was freed (never dereferences a stale id).
	if target_id == 0 or not is_instance_id_valid(target_id):
		return null
	return instance_from_id(target_id) as Node3D


func _pay_owed(record: Array, target_id: int, context: EffectContext, may_hit: bool) -> bool:
	# Owed whole quanta of the integrated exposure as ONE damage call, the
	# ledger written BEFORE the call (a reentrant listener cannot double-hit).
	# Only ever called right after the target was observed inside with clear
	# sight in this observation generation (no foreign code ran in between),
	# so its node is the one just observed.
	var dealt := float(record[1])
	var owed := maxf(dealt, Rules.poison_owed(float(record[0])))
	if owed - dealt <= 0.0:
		return false
	if not may_hit:
		hits_deferred += 1
		return false
	var target := _member_target(target_id)
	if target == null:
		# Defensive only (an observed target cannot vanish without foreign
		# code): nothing is written, nothing is paid.
		return false
	record[1] = owed
	return _hit(target, owed - dealt, context)


func _apply(context: EffectContext, target: Node3D, delta: float, sweep: int, may_hit: bool) -> bool:
	# The ledger decision (see ledger), written BEFORE the damage call. True
	# when a damage call was made. `may_hit` false: the step's damage calls are
	# exhausted (exposure is still credited, owed quanta wait; a discrete /
	# persistent ledger is left untouched so the next visit can still pay).
	var ledger: Dictionary = _ledgers[context.ledger_key]
	var id := target.get_instance_id()
	if not ledger.has(id) and ledger.size() >= Rules.MAX_TARGETS_PER_LEDGER:
		ledger_targets_refused += 1
		return false
	if context.mode == Rules.MODE_EXPOSURE:
		# EXPOSURE ACCOUNTING, acquire: a FULL confirmation credits THIS step
		# once and (re)starts the membership (EnemyEffectRules EXPOSURE RECORD).
		var stored: Variant = ledger.get(id, null)
		var record: Array = Rules.new_exposure_record()
		if Rules.is_exposure_record(stored):
			record = stored
		if float(record[1]) >= Rules.POISON_CAP_PER_PUDDLE:
			return false
		ledger[id] = record
		if Rules.exposure_confirm(record, delta, _active_step, _active_seconds, sweep) > 0.0:
			exposure_confirmations += 1
			exposure_samples += 1
		return _pay_owed(record, id, context, may_hit)
	if context.mode == Rules.MODE_DISCRETE:
		if ledger.has(id):
			return false
		if not may_hit:
			hits_deferred += 1
			return false
		ledger[id] = _active_step
		return _hit(target, Rules.BOSS_HIT_DAMAGE, context)
	if context.mode == Rules.MODE_PERSISTENT:
		if ledger.has(id) and _active_step - int(ledger[id]) < _persistent_interval_steps:
			return false
		if not may_hit:
			hits_deferred += 1
			return false
		ledger[id] = _active_step
		return _hit(target, Rules.BOSS_HIT_DAMAGE, context)
	return false


func _hit(target: Node3D, amount: float, context: EffectContext) -> bool:
	hits_offered += 1
	damage_offered += amount
	var killed := bool(target.call(&"take_provenanced_hit", amount, context.provenance))
	# 3c: the receiver and everything it triggers (death, signals, procs,
	# rewards, spawns, listeners) is FOREIGN code that may move bodies, change
	# colliders or free nodes: no observation made before this call is valid
	# after it.
	_forget_observations(false)
	observation_damage_resets += 1
	if killed:
		kills_caused += 1
	return true


# -------------------------------------------------------------- lifecycle --

func clear() -> void:
	# Travel / area swap (CombatController.cancel_hostile_for_travel): a NEW
	# epoch; every root, ledger and page is dropped; older pieces are stale.
	budget.clear()
	_ledgers.clear()
	_attack_roots.clear()
	_pages.clear()
	_sweeps.clear()
	_forget_observations(true)


func close() -> void:
	# Secured finale / result (CombatController.close_hostile_attacks):
	# refuses every freeze and every resolve for good. Idempotent.
	_closed = true
	budget.close()
	_ledgers.clear()
	_attack_roots.clear()
	_pages.clear()
	_sweeps.clear()
	_forget_observations(true)


func ledger_record(ledger_key: String, target_id: int) -> Variant:
	# Tests / QA (read-only): a COPY of one ledger record (null when absent).
	# A poison record is the stored EnemyEffectRules EXPOSURE RECORD itself
	# ([exposure, dealt, confirmed_at, member, credited]): index 2 is the
	# active-seconds stamp of the last FULL PAGED acquisition confirmation,
	# exactly as stored (never synthesised; the Fix05 known-record pass never
	# writes it); index 3 is the CURRENT membership; a boss record is its
	# active step.
	if not _ledgers.has(ledger_key):
		return null
	var ledger: Dictionary = _ledgers[ledger_key]
	if not ledger.has(target_id):
		return null
	var record: Variant = ledger[target_id]
	return (record as Array).duplicate() if record is Array else record


func ledger_count() -> int:
	return _ledgers.size()


func sweep_count(effect_id: int) -> int:
	# Tests: completed candidate sweeps of one live piece (0 when untracked).
	return int(_sweeps.get(effect_id, 0))


func snapshot() -> Dictionary:
	# A NEW dictionary of plain values (tests, QA).
	return {"active_step": _active_step, "active_seconds": _active_seconds, "closed": _closed,
		"assist_window_steps": _assist_window_steps, "persistent_interval_steps": _persistent_interval_steps,
		"requests_seen": requests_seen, "contexts_frozen": contexts_frozen, "roots_refused": roots_refused,
		"descendants_admitted": descendants_admitted, "descendants_suppressed": descendants_suppressed,
		"legacy_player_conversions": legacy_player_conversions, "ledgers": _ledgers.size(),
		"ledgers_refused": ledgers_refused, "ledgers_released": ledgers_released,
		"ledger_targets_refused": ledger_targets_refused, "pages": _pages.size(),
		"stale_fields_skipped": stale_fields_skipped, "candidate_checks": candidate_checks,
		"candidates_ineligible": candidates_ineligible, "bosses_skipped": bosses_skipped,
		"outside_skipped": outside_skipped, "sight_blocked": sight_blocked, "hits_offered": hits_offered,
		"damage_offered": damage_offered, "kills_caused": kills_caused, "exposure_samples": exposure_samples,
		"exposure_confirmations": exposure_confirmations, "exposure_member_steps": exposure_member_steps,
		"member_checks": member_checks, "member_budget_exhausted": member_budget_exhausted,
		"max_member_checks_in_step": max_member_checks_in_step, "memberships_broken": memberships_broken,
		"member_sight_rays": member_sight_rays, "member_sight_blocked": member_sight_blocked,
		"sight_checks": sight_checks, "sight_rays_cast": sight_rays_cast, "sight_rays_shared": sight_rays_shared,
		"observations_made": observations_made, "observations_reused": observations_reused,
		"observation_damage_resets": observation_damage_resets, "observation_overflows": observation_overflows,
		"observation_slots": Rules.MAX_OBSERVATION_MEMO,
		"known_checks": known_checks, "known_reentries": known_reentries,
		"known_reentry_steps": known_reentry_steps, "known_freed_skips": known_freed_skips,
		"hits_deferred": hits_deferred, "sweeps": _sweeps.size(),
		"work_budget_exhausted": work_budget_exhausted, "steps_interrupted": steps_interrupted,
		"nested_resolves_refused": nested_resolves_refused, "max_checks_in_step": max_checks_in_step,
		"max_hits_in_step": max_hits_in_step, "max_fields_in_step": max_fields_in_step,
		"chain": budget.diagnostics()}
