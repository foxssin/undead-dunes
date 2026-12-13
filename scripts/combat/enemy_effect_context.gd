extends RefCounted

# ---------------------------------------------------------------------------
# EnemyEffectContext: the FROZEN enemy-damage facts of ONE opted-in hazard
# piece (Step 9, docs/ARCHITECTURE.md "Enemy interactions"). Preloaded (never
# a global class); values only, never a node.
#
# WHO CREATES IT
#   EnemyInteractions.freeze_request() ONCE, when the producer REQUESTS the
#   hazard (CombatController._on_hazard_requested / _on_shaped_hazard_
#   requested, inside the producer's own emit). Nothing reads the producer
#   later: the shooter / boss / dead Bloated may be freed while the piece is
#   pending, live or fading, and this value stays valid. HazardField carries it
#   through its request queue (optional trailing argument) onto the created
#   node (InfectiousPuddle.enemy_effect); the PLAYER contact, the piece's
#   geometry, timing and visuals never read it.
#
# WHAT IT HOLDS
#   effect_id     unique per request (monotonic per run owner)
#   hazard_id     the opted-in HazardDefinition id
#   mode          EnemyEffectRules.MODE_EXPOSURE / DISCRETE / PERSISTENT
#   owner_id      the requesting enemy's instance id (compared, never used to
#                 find a node); the receiver's "self" check uses it
#   ledger_key    the dedupe ledger this piece shares: one INDIVIDUAL puddle
#                 ("p:<effect_id>") or one boss ATTACK ("b:<owner>:<serial>"),
#                 so every visual piece of one attack shares one ledger
#   root_token    the EnemyChainBudget root this piece belongs to
#   generation    0 for a root effect, +1 per poison follow-up
#   epoch         the owner's chain epoch at freezing (travel bumps it: an
#                 older piece is stale and never damages)
#   provenance    the frozen HitProvenance every enemy hit of this piece
#                 carries: source ENEMY (owner_id), DamageSource.NONE, the
#                 stable attack key, the REWARD instigator (the PLAYER only
#                 for a genuine player-caused poison chain, else the enemy
#                 owner), chain root = root_token, the generation and the
#                 explicit opt-in field policy
#
# FROZEN AT CONSTRUCTION: every later write (direct or set()) is refused and
# counted in writes_refused.
# ---------------------------------------------------------------------------

const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")

var effect_id: int = 0:
	set(value):
		if _guard():
			effect_id = value
var hazard_id: StringName = &"":
	set(value):
		if _guard():
			hazard_id = value
var mode: int = 0:
	set(value):
		if _guard():
			mode = value
var owner_id: int = 0:
	set(value):
		if _guard():
			owner_id = value
var ledger_key: String = "":
	set(value):
		if _guard():
			ledger_key = value
var root_token: int = 0:
	set(value):
		if _guard():
			root_token = value
var generation: int = 0:
	set(value):
		if _guard():
			generation = value
var epoch: int = 0:
	set(value):
		if _guard():
			epoch = value
var provenance: HitProvenance = null:
	set(value):
		if _guard():
			provenance = value
var frozen: bool = false:
	set(value):
		if value:
			frozen = true
		else:
			writes_refused += 1
var writes_refused: int = 0


func _init(effect: int = 0, hazard: StringName = &"", effect_mode: int = 0, owner: int = 0, ledger: String = "",
		root: int = 0, depth: int = 0, chain_epoch: int = 0, hit: HitProvenance = null) -> void:
	effect_id = effect
	hazard_id = hazard
	mode = effect_mode
	owner_id = owner
	ledger_key = ledger
	root_token = root
	generation = depth
	epoch = chain_epoch
	provenance = hit if hit != null and hit.frozen else null
	frozen = true


func _guard() -> bool:
	if frozen:
		writes_refused += 1
		return false
	return true


func is_valid() -> bool:
	return frozen and effect_id > 0 and mode > 0 and root_token > 0 and provenance != null \
		and provenance.is_valid() and not ledger_key.is_empty()


func is_player_caused() -> bool:
	# The explicit causal reward instigator (see HitProvenance).
	return provenance != null and provenance.is_player_instigated()


func describe() -> Dictionary:
	# A NEW dictionary per call (diagnostics, tests).
	return {"effect_id": effect_id, "hazard_id": hazard_id, "mode": mode, "owner_id": owner_id,
		"ledger_key": ledger_key, "root_token": root_token, "generation": generation, "epoch": epoch,
		"provenance": provenance.describe_provenance() if provenance != null else {}, "frozen": frozen}
