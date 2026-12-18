class_name UpgradeState
extends RefCounted

# ---------------------------------------------------------------------------
# UpgradeState: the upgrade ranks ONE run has bought, plus every rule about
# which card may be offered or accepted next.
#
# OWNERSHIP AND LIFETIME
# Player creates one UpgradeState in _ready() and owns it. Restart reloads
# the arena, which creates a new Player and therefore a new, empty state, so
# ranks can never leak into the next run. Nothing here touches nodes, audio
# or the SceneTree, which keeps it easy to test headlessly.
#
# THE RULES (approved upgrade design)
# A card is ELIGIBLE when all of these hold (check_rank_up() returns &""):
#   - the ID exists in this character's pool ("unknown" / "not_in_pool");
#   - the run mode does not exclude it ("mode_excluded": every card whose
#     stats contain one of excluded_stats, e.g. insight_rank = Dune Sight in
#     Timed Survival; set by the Arena from RunModePolicy);
#   - its rank is below max_rank, unless it is uncapped Mastery ("maxed");
#   - FIVE-SKILL BUILD (below): a NEW skill needs a free slot ("build_full");
#   - every prerequisite rank is owned ("prerequisite");
#   - Mastery only: no finite card is eligible any more ("pool_not_exhausted");
#   - buying the next rank changes at least one final stat after all caps
#     ("no_effect"). This is what stops, for example, a sixth projectile
#     rank being offered after max_projectiles was reached through data.
#
# FIVE-SKILL BUILD (every mode and character)
#   A run may SELECT at most MAX_SELECTED_SKILLS (5) distinct BUILD SKILLS:
#   every finite card (max_rank > 0, not requires_exhausted_pool), including
#   Sand Step; NOT the Insight card (Dune Sight is the separate exploration
#   rank, see INSIGHT CARD). The selected skills are the build skills with
#   rank > 0 (get_selected_skills(), in first-selection order). Further ranks
#   of a selected skill never take another slot. Uncapped DUNE MASTERY is the
#   separate endless reward: never a build skill, never in the slot counter.
#   Run rewards (a bonus level, a Cure slot, challenge XP) and character base
#   stats are not upgrade ranks, so they never take a slot either. The same
#   holds for BASE ABILITIES of a weapon (the Desert Reaper's Sand Step dash,
#   WeaponDefinition.base_dash_*): owned at rank 0, no slot, no fake rank;
#   picking the Sand Step card later IS a selected skill and takes a slot.
#   With 5 selected, a new skill is refused ("build_full") HERE, in
#   check_rank_up(), so offers, stale cards and crafted IDs at the apply()
#   boundary all obey it; only ranks of the selected skills stay eligible.
#   BUILD COMPLETE (is_build_complete(), shown as "MAX LEVEL"): at least one
#   skill is selected and no finite card is eligible any more, i.e. every
#   selected skill is maxed or EFFECTIVELY maxed (its next rank would change
#   no final stat: "no_effect") and no slot/new skill is left. Mastery's
#   pool_not_exhausted rule asks exactly this question, so Dune Mastery is
#   offered from the next level-up after the build completes, even while
#   other catalog cards stay unowned (no global catalog scan). The question
#   is re-asked live: should a later stat change (e.g. Mastery damage lifting
#   a weapon above 1 damage) give an effectively maxed rank an effect again,
#   that rank becomes eligible again and Mastery waits behind it, exactly as
#   before; no state is latched, so nothing can wait forever on an
#   unreachable rank. Character levels and XP never stop.
#   Restart creates a new Player and therefore a new, empty build; area travel
#   keeps the same Player and UpgradeState (same build).
#
# OFFERS (generate_offers)
#   1. Collect the eligible IDs in catalog order (deterministic).
#   2. Draw up to `count` DISTINCT IDs without replacement, weighted by
#      UpgradeDefinition.weight, using the caller's RandomNumberGenerator.
#      The same seed and ranks always give the same offer (seed-testable).
#   3. Offense guarantee: if no drawn card is OFFENSE (or Mastery) but an
#      eligible offensive card exists, one randomly chosen slot is replaced
#      by a weighted draw from the remaining offensive cards.
#   4. Fewer than `count` eligible cards give a shorter offer; the menu then
#      shows fewer cards. Mastery keeps every level-up meaningful once the
#      finite pool is exhausted.
# The ARENA stores the returned offer until a valid choice is accepted; this
# script never caches offers, so redrawing the menu cannot reroll anything.
#
# CANDIDATE SEAM (get_offer_candidates)
#   generate_offers() and generate_reroll() read their candidates from ONE
#   function: get_eligible_ids() (pool, mode exclusion, caps, five-skill
#   build, prerequisites, Mastery exhaustion, stat effect) PLUS the Insight
#   card when the caller's offer CONTEXT qualifies (below). Rerolls, their
#   alternative scan and the controller's validation use the same context,
#   so no path can bypass the provenance rule.
#
# INSIGHT CARD (legacy card; stable id dune_sight, stat insight_rank)
#   Not a build skill: it never takes one of the five slots, never counts in
#   get_selected_count(), never blocks or delays "build complete"/Mastery and
#   is never eligible through check_rank_up()/apply() ("source_required"):
#   the default generic APIs fail closed. It is an offer candidate ONLY for a
#   context {"insight": true, "insight_rank": r, "insight_max": 3} that the
#   LevelUpController builds from the queued choice's FROZEN provenance
#   (RunState CHOICE PROVENANCE): a qualifying chest level, rank below the
#   cap, mode not excluding insight_rank. Accepting it raises
#   RunState.insight (InsightState.grant_rank), never an UpgradeState rank.
#   Its weight (0.65) is the definition's; it is not offensive, so the
#   offense guarantee is never satisfied by it. At most one Insight card
#   exists in the pool, so an offer holds at most one.
#
# REROLL (generate_reroll; the controller's explicit, budgeted request)
#   Pure apart from the caller's RNG; bounded (no retry-until-different):
#   1. candidates = get_offer_candidates() in catalog order; FRESH = the
#      candidates NOT in the previous offer, KEPT = previous IDs that are
#      still candidates. No fresh ID -> [] (no alternative; callers ask
#      has_reroll_alternative() first, so they never spend RNG on it).
#   2. size = min(count, candidates): the same size a normal draw would have.
#   3. Weighted draw without replacement from FRESH first (existing weights,
#      one randf per pick). Only if FRESH has fewer than `size` IDs, the rest
#      is filled by a weighted draw from KEPT: the smallest overlap that keeps
#      the offer as large as a normal one (small pools).
#   4. Offense guarantee (unchanged meaning): if no drawn card is offensive
#      (or Mastery) but an offensive candidate exists, ONE slot is replaced:
#      the replacement is a weighted pick from the undrawn offensive FRESH
#      IDs; only when no fresh offensive card exists at all does it come from
#      the undrawn offensive KEPT IDs (the one extra overlap the guarantee
#      needs). The replaced slot is a random KEPT slot when there is one (so
#      overlap never grows), otherwise a random slot. A kept replacement is
#      skipped when it would remove the only fresh card (count 1): the
#      "at least one new card" rule has priority. With count >= 2 both rules
#      always hold together.
#   Result: never a duplicate, every ID currently eligible, at least one ID
#   outside the previous offer. Earlier offers may recur later; nothing is
#   banished.
#
# PASSIVE CARDS (docs/ARCHITECTURE.md "Passives")
#   A card with UpgradeDefinition.passive_id improves an EQUIPPED passive
#   (Warden Blades ranks I-III) instead of weapon stats. bind_passives(ids)
#   is called ONCE by the Arena with the run's frozen loadout and appends
#   each equipped passive's card to THIS run's pool (catalog order after the
#   base pool). Without the passive the card is not in the pool at all
#   ("not_in_pool"), so only equipped passives get offers, and runs without
#   one keep their exact old pool and seeded offers. Equipping takes NO slot
#   (the base form works at rank 0); the FIRST chosen rank is an ordinary
#   build skill and takes one of the five slots; max_rank (3) is respected and
#   a maxed card counts as exhausted, so Dune Mastery follows the normal
#   rules. Each passive rank has a defined effect, so the no-effect rule
#   never blocks it (no weapon stat changes). A second bind is refused.
#   A cardless TRAIT (PassiveCatalog KIND_TRAIT) has no card, so binding it
#   adds nothing: no pool entry, no offer, no build slot, unchanged seeds.
#
# VALIDATION AT THE GAMEPLAY BOUNDARY
# apply() re-checks eligibility itself, so a UI bug, a stale button or a
# crafted ID cannot exceed a cap or skip a prerequisite. Whether the ID was
# part of the stored offer is checked by the arena (it owns the offer).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")

# Reason codes returned by check_rank_up(). &"" means "allowed".
const OK_REASON := &""
const REASON_UNKNOWN := &"unknown"
const REASON_NOT_IN_POOL := &"not_in_pool"
const REASON_MAXED := &"maxed"
const REASON_PREREQUISITE := &"prerequisite"
const REASON_POOL_NOT_EXHAUSTED := &"pool_not_exhausted"
const REASON_NO_EFFECT := &"no_effect"
const REASON_DISABLED := &"disabled"
const REASON_BUILD_FULL := &"build_full"
const REASON_MODE_EXCLUDED := &"mode_excluded"
# See INSIGHT CARD.
const REASON_SOURCE_REQUIRED := &"source_required"
const REASON_INSIGHT_MAXED := &"insight_maxed"
const INSIGHT_STAT := "insight_rank"
const INSIGHT_CARD_ID := &"dune_sight"
# See FIVE-SKILL BUILD.
const MAX_SELECTED_SKILLS := 5

var character_id: StringName = &""
# Arena enables this ONLY for an explicitly gated debug fixture. It never
# changes UpgradeDefinition.enabled_in_runs for other runs or players.
var allow_disabled_upgrades := false
var weapon: WeaponDefinition
# This character's cards plus shared cards, in catalog order.
var pool: Array[UpgradeDefinition] = []
# Upgrade ID (StringName) -> owned rank (int). Missing means rank 0.
var ranks: Dictionary = {}
# Cached final numbers for the current ranks. Rebuilt by apply().
var stats: WeaponStats
# Optional run-owned identity. It affects BOTH live stats and hypothetical
# next-rank stats, keeping previews and no-effect eligibility truthful.
var mutations: MutationState
# Accepted ranks in order, e.g. [&"quickdraw", &"deadeye"]; useful for tests
# and for a future run summary screen.
var history: Array[StringName] = []
# Stat keys whose cards this run's mode excludes (RunModePolicy
# excluded_upgrade_stats; see "mode_excluded"). Empty = nothing excluded.
var excluded_stats := PackedStringArray()
# TEMPORARY DESERT BLESSING DAMAGE (Desert Hunter): a run-owned factor the
# OasisController pushes through Player.set_blessing_modifiers(). The stats
# are REBUILT from weapon + ranks (+ mutation) with it, never multiplied on
# top of cached stats and never restored by division; 1.0 = neutral. Like a
# mutation it scales the final per-hit damage once (linear, so exactly the
# same as scaling the volley budget before Split Shot / pellets share it),
# and refresh_derived() recomputes the damage-derived values (Heavy Impact)
# from it once. Attack payloads already in flight keep their snapshot.
const MAX_BLESSING_DAMAGE_MULTIPLIER := 1.5
var blessing_damage_multiplier: float = 1.0
# PERMANENT SKILL TREE DAMAGE (docs/ARCHITECTURE.md "Skill trees"): the run's
# FROZEN total from its SkillTreeBuild, set ONCE at run start by the Arena
# through Player.apply_meta_build (1.0 = neutral, the default for standalone
# players and test actors). It is folded into WeaponStats.build's damage_mult
# product once on every rebuild (live stats, stats_after previews, the
# no-effect rule, mutation/oasis previews), never multiplied on cached stats.
# It is not an upgrade rank: no build slot, no card, no RunXP.
const MAX_META_DAMAGE_MULTIPLIER := 2.0
var meta_damage_multiplier: float = 1.0
var meta_damage_locked := false
# TEMPORARY PACT DAMAGE (the Necropolis Soul Pact): a second run-owned factor
# with the blessing's exact rules (rebuilt, never compounded or divided out,
# 1.0 = neutral), applied after it. Its owner sets an absolute value and
# restores 1.0 on expiry. Live stats and stat previews include it; the
# unblessed oasis previews do not.
const MAX_PACT_DAMAGE_MULTIPLIER := 1.5
var pact_damage_multiplier: float = 1.0
# CARDLESS TRAIT DAMAGE PREVIEW (docs/ARCHITECTURE.md "Passives", Traits): the
# UNCONDITIONAL trait weapon-damage factor (Glass Cannon) the Player hands
# over ONCE in apply_meta_build. Presentation only: it is stamped onto every
# built WeaponStats as trait_damage_factor so the shown "Damage per hit"
# equals a direct hit, while `damage`, reference_volley() and every derived
# or secondary value stay WITHOUT it (the real hit multiplies the payload's
# own frozen factor once). 1.0 = neutral; a second call is refused.
var trait_damage_preview_factor: float = 1.0
var trait_damage_preview_locked := false
# See PASSIVE CARDS: the run's frozen equipped passives (bound once).
var equipped_passives: Array[StringName] = []
var passives_bound := false
# get_build_status() cache (presentation only; never read by eligibility).
var _build_status_key: Array = []
var _build_status: Dictionary = {}


func _init(character: CharacterDefinition = null, pool_override: Array = []) -> void:
	# pool_override lets tests build a state around hand-made definitions
	# without touching the shipped catalog. Normal play passes nothing.
	if character == null:
		return
	character_id = character.id
	weapon = character.weapon
	if pool_override.is_empty():
		pool = Catalog.for_character(character_id)
	else:
		for definition in pool_override:
			if definition is UpgradeDefinition:
				pool.append(definition)
	stats = _build_stats(ranks)


func bind_passives(passive_ids: Array) -> bool:
	# See PASSIVE CARDS. ONCE per UpgradeState (a run).
	if passives_bound:
		return false
	passives_bound = true
	for value: Variant in passive_ids:
		if not (value is StringName or value is String):
			continue
		var passive_id := StringName(value)
		var card := Catalog.passive_card(passive_id)
		if card == null or equipped_passives.has(passive_id):
			continue
		equipped_passives.append(passive_id)
		if get_definition(card.id) == null:
			pool.append(card)
	return true


func has_passive(passive_id: StringName) -> bool:
	return equipped_passives.has(passive_id)


func passive_rank(passive_id: StringName) -> int:
	# The run rank of an equipped passive's card (0 = base form).
	var card := Catalog.passive_card(passive_id)
	return get_rank(card.id) if card != null and has_passive(passive_id) else 0


static func is_passive_card(definition: UpgradeDefinition) -> bool:
	return definition != null and definition.is_passive_card()


func get_rank(id: StringName) -> int:
	return int(ranks.get(id, 0))


func get_total_ranks() -> int:
	var total := 0
	for value in ranks.values():
		total += int(value)
	return total


func get_definition(id: StringName) -> UpgradeDefinition:
	# Only definitions in THIS pool count; a Scattergunner card ID submitted
	# for the Gunslinger is "not in pool", not a valid choice.
	for definition in pool:
		if definition.id == id:
			return definition
	return null


func get_stats() -> WeaponStats:
	return stats


func refresh_stats() -> void:
	# Used after a validated debug rank edit. Rebuild, never compound effects.
	stats = _build_stats(ranks)


func bind_mutations(state: MutationState) -> void:
	# Arena calls this once at startup. The run's MutationState then announces
	# every ownership or infection-condition change (modifiers_changed) and
	# the stats are REBUILT from weapon + ranks once per change: FUTURE
	# attacks follow at once, payloads already fired keep their snapshot.
	if mutations != null and mutations.modifiers_changed.is_connected(_on_mutation_modifiers_changed):
		mutations.modifiers_changed.disconnect(_on_mutation_modifiers_changed)
	mutations = state
	if mutations != null:
		mutations.modifiers_changed.connect(_on_mutation_modifiers_changed)
	stats = _build_stats(ranks)


func _on_mutation_modifiers_changed() -> void:
	stats = _build_stats(ranks)


func build_stats_with_mutations(mutation_ids: Array, infected_state: bool,
		include_blessing: bool = false) -> WeaponStats:
	# A HYPOTHETICAL build of the current ranks with the given mutation set
	# and infection condition (mutation card previews and the usefulness
	# rule). The same code path as the live stats; grants nothing.
	var result := WeaponStats.build(weapon, ranks, pool, meta_damage_multiplier)
	MutationState.apply_factors(result, weapon, MutationState.combine(mutation_ids, infected_state))
	if include_blessing and blessing_damage_multiplier > 1.0:
		result.scale_damage(blessing_damage_multiplier)
	if include_blessing and pact_damage_multiplier > 1.0:
		result.scale_damage(pact_damage_multiplier)
	result.refresh_derived(weapon)
	result.trait_damage_factor = trait_damage_preview_factor
	return result


func set_blessing_damage_multiplier(value: float) -> bool:
	# See TEMPORARY DESERT BLESSING DAMAGE. Returns true when the stats were
	# rebuilt (the factor changed). Invalid or below-neutral values are 1.0.
	var clean := clampf(value, 1.0, MAX_BLESSING_DAMAGE_MULTIPLIER) if is_finite(value) else 1.0
	if is_equal_approx(clean, blessing_damage_multiplier):
		return false
	blessing_damage_multiplier = clean
	stats = _build_stats(ranks)
	return true


func set_meta_damage_multiplier(value: float) -> bool:
	# See PERMANENT SKILL TREE DAMAGE. Accepted ONCE per UpgradeState (a run);
	# a second call is refused so a later profile change can never reach a
	# running build. Invalid or below-neutral values are 1.0.
	if meta_damage_locked:
		return false
	meta_damage_locked = true
	var clean := clampf(value, 1.0, MAX_META_DAMAGE_MULTIPLIER) if is_finite(value) else 1.0
	meta_damage_multiplier = clean
	stats = _build_stats(ranks)
	return true


func set_trait_damage_preview_factor(value: float) -> bool:
	# See CARDLESS TRAIT DAMAGE PREVIEW. ONCE per UpgradeState (a run).
	if trait_damage_preview_locked:
		return false
	trait_damage_preview_locked = true
	var clean := value if is_finite(value) and value > 0.0 else 1.0
	if clean != trait_damage_preview_factor:
		# Only a real trait factor rebuilds (a neutral run keeps its stats object).
		trait_damage_preview_factor = clean
		stats = _build_stats(ranks)
	return true


func set_pact_damage_multiplier(value: float) -> bool:
	# See TEMPORARY PACT DAMAGE. Returns true when the stats were rebuilt.
	var clean := clampf(value, 1.0, MAX_PACT_DAMAGE_MULTIPLIER) if is_finite(value) else 1.0
	if is_equal_approx(clean, pact_damage_multiplier):
		return false
	pact_damage_multiplier = clean
	stats = _build_stats(ranks)
	return true


func build_unblessed_stats() -> WeaponStats:
	# A fresh build WITHOUT the temporary blessing factor (oasis card
	# previews compare against it, so a running blessing never compounds).
	return _build_stats(ranks, false)


func _build_stats(source_ranks: Dictionary, include_blessing: bool = true) -> WeaponStats:
	var result := WeaponStats.build(weapon, source_ranks, pool, meta_damage_multiplier)
	var scaled := false
	if mutations != null:
		mutations.apply_weapon_stats(result, weapon)
		scaled = true
	if include_blessing and blessing_damage_multiplier > 1.0:
		# A separate multiplier AFTER the additive mutation factor (e.g.
		# 1.15 x 1.25 = 1.4375), also on Predatory Hunger's near/far damages.
		result.scale_damage(blessing_damage_multiplier)
		scaled = true
	if include_blessing and pact_damage_multiplier > 1.0:
		result.scale_damage(pact_damage_multiplier)
		scaled = true
	if scaled:
		# Damage-derived values (Heavy Impact reference) follow the mutations
		# and the blessing factor, once.
		result.refresh_derived(weapon)
	# Presentation only (see CARDLESS TRAIT DAMAGE PREVIEW); never in `damage`.
	result.trait_damage_factor = trait_damage_preview_factor
	return result


func set_excluded_stats(stat_names: PackedStringArray) -> void:
	# Arena, once at run start (RunModePolicy). Cards using one of these stats
	# are "mode_excluded" everywhere: offers, apply() and build completion.
	excluded_stats = stat_names.duplicate()


func is_mode_excluded(definition: UpgradeDefinition) -> bool:
	if definition == null:
		return false
	for stat in excluded_stats:
		if definition.has_stat(stat):
			return true
	return false


static func is_build_skill(definition: UpgradeDefinition) -> bool:
	# A normal, finite, self-selected skill (see FIVE-SKILL BUILD). Uncapped
	# Mastery (requires_exhausted_pool) is the separate endless reward; the
	# Insight card is the separate exploration rank (see INSIGHT CARD).
	return definition != null and not definition.is_uncapped() and not definition.requires_exhausted_pool \
		and not is_insight_card(definition)


static func is_insight_card(definition: UpgradeDefinition) -> bool:
	return definition != null and definition.has_stat(INSIGHT_STAT)


func is_insight_id(id: StringName) -> bool:
	return is_insight_card(get_definition(id))


func check_insight_offer(id: StringName, context: Dictionary) -> StringName:
	# See INSIGHT CARD. Pure. &"" = this Insight card may be offered/accepted
	# for the choice described by `context`.
	var definition := get_definition(id)
	if definition == null:
		return REASON_UNKNOWN if Catalog.get_definition(id) == null else REASON_NOT_IN_POOL
	if not is_insight_card(definition):
		return REASON_NOT_IN_POOL
	if not definition.enabled_in_runs and not allow_disabled_upgrades:
		return REASON_DISABLED
	if is_mode_excluded(definition):
		return REASON_MODE_EXCLUDED
	if context.get("insight", false) != true:
		return REASON_SOURCE_REQUIRED
	var rank: Variant = context.get("insight_rank", null)
	var maximum: Variant = context.get("insight_max", InsightState.MAX_RANK)
	if not (rank is int) or not (maximum is int) or int(rank) < 0 or int(rank) >= mini(int(maximum), InsightState.MAX_RANK):
		return REASON_INSIGHT_MAXED
	return OK_REASON


func is_offer_eligible(id: StringName, context: Dictionary = {}) -> bool:
	# The ONE eligibility question of offers, rerolls and the controller's
	# acceptance check (see CANDIDATE SEAM).
	if is_insight_id(id):
		return check_insight_offer(id, context) == OK_REASON
	return is_eligible(id)


func get_selected_skills() -> Array[StringName]:
	# The selected build skills (rank > 0), in first-selection order. Ranks
	# set outside apply() (a validated debug edit) follow in pool order.
	var result: Array[StringName] = []
	for id in history:
		if not result.has(id) and get_rank(id) > 0 and is_build_skill(get_definition(id)):
			result.append(id)
	for definition in pool:
		if not result.has(definition.id) and get_rank(definition.id) > 0 and is_build_skill(definition):
			result.append(definition.id)
	return result


func get_selected_count() -> int:
	var count := 0
	for definition in pool:
		if get_rank(definition.id) > 0 and is_build_skill(definition):
			count += 1
	return count


func is_build_full() -> bool:
	# Five skills selected: only their ranks can still be offered.
	return get_selected_count() >= MAX_SELECTED_SKILLS


func is_build_complete() -> bool:
	# "MAX LEVEL" (see FIVE-SKILL BUILD): a selected build that cannot grow.
	return get_selected_count() > 0 and not _has_eligible_finite_card()


func get_build_status() -> Dictionary:
	# {"selected": int, "max": 5, "full": bool, "complete": bool} for the HUD,
	# which asks every PLAYING frame. Cached by a cheap key (ranks, the live
	# stats object, which every rebuild replaces, and the exclusions), so the
	# hypothetical-stat scan behind "complete" runs only after a real change.
	var key := [hash(ranks), stats.get_instance_id() if stats != null else 0, hash(excluded_stats)]
	if key != _build_status_key:
		_build_status_key = key
		var selected := get_selected_count()
		_build_status = {"selected": selected, "max": MAX_SELECTED_SKILLS,
			"full": selected >= MAX_SELECTED_SKILLS, "complete": is_build_complete()}
	return _build_status


func is_skill_exhausted(id: StringName) -> bool:
	# A selected skill that is maxed or effectively maxed (no eligible rank).
	return get_rank(id) > 0 and is_build_skill(get_definition(id)) and not is_eligible(id)


func check_rank_up(id: StringName) -> StringName:
	# Full eligibility check with a reason code (see header). Pure: no state
	# changes, so menus and tests may call it as often as they like.
	var definition := get_definition(id)
	if definition == null:
		return REASON_UNKNOWN if Catalog.get_definition(id) == null else REASON_NOT_IN_POOL
	var reason := _static_reason(definition)
	if reason != OK_REASON:
		return reason
	if definition.requires_exhausted_pool and _has_eligible_finite_card():
		return REASON_POOL_NOT_EXHAUSTED
	if not _rank_has_effect(id):
		return REASON_NO_EFFECT
	return OK_REASON


func _static_reason(definition: UpgradeDefinition) -> StringName:
	# Every rule except the Mastery exhaustion and the stat-effect tests, in
	# the documented order. Shared by check_rank_up() and the exhaustion scan,
	# so both always agree (and Mastery never asks about itself: no recursion).
	if not definition.enabled_in_runs and not allow_disabled_upgrades:
		return REASON_DISABLED
	if is_mode_excluded(definition):
		return REASON_MODE_EXCLUDED
	if is_insight_card(definition):
		# Never an ordinary rank (see INSIGHT CARD): offers use the context.
		return REASON_SOURCE_REQUIRED
	var rank := get_rank(definition.id)
	if not definition.is_uncapped() and rank >= definition.max_rank:
		return REASON_MAXED
	if rank <= 0 and is_build_skill(definition) and get_selected_count() >= MAX_SELECTED_SKILLS:
		return REASON_BUILD_FULL
	for key in definition.prerequisites.keys():
		if get_rank(StringName(key)) < int(definition.prerequisites[key]):
			return REASON_PREREQUISITE
	return OK_REASON


func is_eligible(id: StringName) -> bool:
	return check_rank_up(id) == OK_REASON


func get_eligible_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for definition in pool:
		if is_eligible(definition.id):
			result.append(definition.id)
	return result


func is_finite_pool_exhausted() -> bool:
	return not _has_eligible_finite_card()


func _has_eligible_finite_card() -> bool:
	# Same checks as check_rank_up() but skipping Mastery cards, which avoids
	# infinite recursion (Mastery asks "is anything else still available?").
	# The build-slot and mode rules are part of _static_reason(), so with five
	# selected skills only THEIR ranks are asked about: Mastery unlocks from
	# the selected build, never from a scan of every catalog card.
	for definition in pool:
		if definition.requires_exhausted_pool:
			continue
		if _static_reason(definition) != OK_REASON:
			continue
		if _rank_has_effect(definition.id):
			return true
	return false


func _rank_has_effect(id: StringName) -> bool:
	# PASSIVE CARDS: every rank below the cap has its own defined effect.
	var definition := get_definition(id)
	if is_passive_card(definition):
		return has_passive(definition.passive_id) and (definition.is_uncapped() or get_rank(id) < definition.max_rank)
	# The projectile chain preserves the first legacy point of base damage
	# (AttackPayload.CHAIN_DAMAGE_FLOOR: 100 in the x100 health unit, see
	# scripts/combat/health_scale.gd). Thus a retention-only rank cannot help a
	# weapon still dealing <= that floor: both 50% and 70% retention leave the
	# same protected amount unchanged.
	# Exclude that rank until a damage upgrade makes retention meaningful.
	# Apply the same rule to offers AND Mastery exhaustion to avoid offering
	# a dead rank or leaving the pool permanently blocked behind it.
	var after := stats_after(id)
	var changed := stats.changed_fields(after)
	if stats.damage <= AttackPayload.CHAIN_DAMAGE_FLOOR and after.damage <= AttackPayload.CHAIN_DAMAGE_FLOOR:
		var retention_index := changed.find("pierce_damage_keep")
		if retention_index >= 0:
			changed.remove_at(retention_index)
	return not changed.is_empty()


func stats_after(id: StringName) -> WeaponStats:
	# The final stats if `id` gained one more rank. Used by previews and by
	# the no-effect rule. Works on a copy, so it never grants anything.
	var next_ranks := ranks.duplicate()
	next_ranks[id] = get_rank(id) + 1
	return _build_stats(next_ranks)


func preview_lines(id: StringName) -> PackedStringArray:
	# "Attack interval: 0.20s -> 0.18s" lines for a card. Built from the same
	# WeaponStats code that attacks use, so the text is always truthful.
	if get_definition(id) == null:
		return PackedStringArray()
	return stats.describe_changes(stats_after(id))


func get_offer_candidates(context: Dictionary = {}) -> Array[StringName]:
	# See CANDIDATE SEAM: the ONE candidate list of normal offers and rerolls,
	# in catalog order. Without a qualifying context it is exactly
	# get_eligible_ids() (the Insight card fails closed).
	var result: Array[StringName] = []
	for definition in pool:
		if is_insight_card(definition):
			if check_insight_offer(definition.id, context) == OK_REASON:
				result.append(definition.id)
		elif is_eligible(definition.id):
			result.append(definition.id)
	return result


func get_reroll_alternatives(previous: Array[StringName], context: Dictionary = {}) -> Array[StringName]:
	# Candidates outside the previous offer (catalog order). Pure: no RNG.
	var result: Array[StringName] = []
	for id in get_offer_candidates(context):
		if not previous.has(id):
			result.append(id)
	return result


func has_reroll_alternative(previous: Array[StringName], context: Dictionary = {}) -> bool:
	return not get_reroll_alternatives(previous, context).is_empty()


func generate_reroll(rng: RandomNumberGenerator, previous: Array[StringName], count: int = 3,
		context: Dictionary = {}) -> Array[StringName]:
	# See REROLL in the header. Returns [] when no alternative exists.
	var offers: Array[StringName] = []
	var candidates := get_offer_candidates(context)
	var fresh_left: Array[StringName] = []
	var kept_left: Array[StringName] = []
	for id in candidates:
		if previous.has(id):
			kept_left.append(id)
		else:
			fresh_left.append(id)
	if fresh_left.is_empty() or count <= 0:
		return offers
	var size := mini(count, candidates.size())
	while offers.size() < size and not fresh_left.is_empty():
		var pick := _weighted_pick(fresh_left, rng)
		offers.append(pick)
		fresh_left.erase(pick)
	while offers.size() < size and not kept_left.is_empty():
		var kept := _weighted_pick(kept_left, rng)
		offers.append(kept)
		kept_left.erase(kept)
	if _contains_offense(offers):
		return offers
	var offensive_fresh: Array[StringName] = []
	for id in fresh_left:
		if _is_offensive(id):
			offensive_fresh.append(id)
	var offensive_kept: Array[StringName] = []
	for id in kept_left:
		if _is_offensive(id):
			offensive_kept.append(id)
	var kept_slots: Array[int] = []
	for index in range(offers.size()):
		if previous.has(offers[index]):
			kept_slots.append(index)
	var replacement: StringName
	if not offensive_fresh.is_empty():
		replacement = _weighted_pick(offensive_fresh, rng)
	elif not offensive_kept.is_empty():
		# The only fresh card must survive (see REROLL step 4).
		if kept_slots.is_empty() and offers.size() < 2:
			return offers
		replacement = _weighted_pick(offensive_kept, rng)
	else:
		return offers
	var slot: int
	if not kept_slots.is_empty():
		slot = kept_slots[rng.randi_range(0, kept_slots.size() - 1)]
	else:
		slot = rng.randi_range(0, offers.size() - 1)
	offers[slot] = replacement
	return offers


func generate_offers(rng: RandomNumberGenerator, count: int = 3, context: Dictionary = {}) -> Array[StringName]:
	# See OFFERS in the header. The returned array never contains duplicates
	# and only contains IDs that were eligible at the time of drawing.
	# `context`: the queued choice's provenance (see INSIGHT CARD).
	var offers: Array[StringName] = []
	var candidates := get_offer_candidates(context)
	while offers.size() < count and not candidates.is_empty():
		var pick := _weighted_pick(candidates, rng)
		offers.append(pick)
		candidates.erase(pick)
	if offers.is_empty() or _contains_offense(offers):
		return offers
	var offensive_left: Array[StringName] = []
	for id in candidates:
		if _is_offensive(id):
			offensive_left.append(id)
	if offensive_left.is_empty():
		return offers
	# Replace one random slot. The replacement comes from the cards NOT yet
	# drawn, so the offer stays distinct.
	var replacement := _weighted_pick(offensive_left, rng)
	offers[rng.randi_range(0, offers.size() - 1)] = replacement
	return offers


func _is_offensive(id: StringName) -> bool:
	# Mastery is pure damage, so it satisfies the offense guarantee too.
	var definition := get_definition(id)
	return definition != null and (definition.is_offense() or definition.is_mastery())


func _contains_offense(ids: Array[StringName]) -> bool:
	for id in ids:
		if _is_offensive(id):
			return true
	return false


func _weighted_pick(ids: Array[StringName], rng: RandomNumberGenerator) -> StringName:
	# Roulette-wheel selection: a card with weight 2 occupies twice the span
	# of a weight-1 card. One rng.randf() per pick keeps sequences seedable.
	var total := 0.0
	for id in ids:
		total += _weight_of(id)
	var roll := rng.randf() * total
	for id in ids:
		roll -= _weight_of(id)
		if roll < 0.0:
			return id
	# Floating-point leftovers land on the last entry.
	return ids[ids.size() - 1]


func _weight_of(id: StringName) -> float:
	var definition := get_definition(id)
	return maxf(0.001, definition.weight) if definition != null else 0.001


func apply(id: StringName) -> bool:
	# The ONLY method that raises a rank. Re-validates everything; an invalid,
	# capped, unmet-prerequisite or no-effect ID changes nothing and returns
	# false so the caller keeps the milestone and the stored offer.
	if check_rank_up(id) != OK_REASON:
		return false
	ranks[id] = get_rank(id) + 1
	history.append(id)
	stats = _build_stats(ranks)
	return true


func describe_selected_skills() -> String:
	# The owned build in the current language: "QUICKDRAW  [2/5], DEADEYE
	# [MAX]". [MAX] marks a selected skill that is maxed or EFFECTIVELY maxed
	# (its next rank would change nothing), so a "3/5" skill that can never
	# grow further reads as finished instead of as a missing offer.
	var parts := PackedStringArray()
	for id in get_selected_skills():
		var definition := get_definition(id)
		var badge := LocText.translate("upgrade_menu.max") if is_skill_exhausted(id) else describe_rank(id)
		parts.append(LocText.tr_format("upgrade_menu.name_rank", {"name": LocText.msg(definition.display_name), "rank": badge}))
	return ", ".join(parts)


func describe_rank(id: StringName) -> String:
	# Card badge: "[2/5]" for finite cards, "[rank 3]" style for uncapped.
	# Rendered in the current language at display time.
	var definition := get_definition(id)
	if definition == null:
		return ""
	if definition.is_uncapped():
		return LocText.tr_format("upgrade_menu.rank_rank", {"rank": get_rank(id)})
	return LocText.tr_format("upgrade_menu.rank_max", {"rank": get_rank(id), "max": definition.max_rank})
