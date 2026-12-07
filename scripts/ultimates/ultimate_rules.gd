extends RefCounted

# ---------------------------------------------------------------------------
# UltimateRules: unlock and mastery bookkeeping on ONE ProfileData. Pure and
# preloaded; GameProgress is the only production caller (it decides when to
# notify and save). Uses only the existing schema-1 aggregates:
#
#   unlocks  "ultimate.<id>" grant records (idempotent, never revoked)
#   sets     "boss_victory_characters": character ids with a VERIFIED regular
#            boss victory (fed by live runtime facts of an eligible run)
#   counters "mastery_xp.<character id>" (MasteryRules)
#
# FIRST OPTION: the character's first verified REGULAR (scheduled) boss
# victory. Live evidence: a runtime fact of an eligible run whose cumulative
# "bosses_defeated" is > 0 adds the run's character to the set at once.
# MIGRATION OF EXISTING EVIDENCE: "survival_victory_characters" (a verified
# Survival win REQUIRES slaying the scheduled finale boss with that very
# character) is honoured too. The global aggregate counter
# "scheduled_bosses_defeated" is NEVER used: it does not say which character
# won, so it is no proof for any one character.
# SECOND OPTION: mastery level >= UltimateCatalog.SECOND_UNLOCK_LEVEL (the
# level derived from the CURRENT MasteryRules table).
#
# is_unlocked() answers from the grant OR the live rule, so evidence that
# exists before its grant was written (a migrated profile) is still honoured
# without a load-time write. evaluate() records the grants (once).
#
# MASTERY PACING (curve change, MasteryRules.THRESHOLDS; L5 985 -> 3000 XP):
# a recorded "ultimate.<id>" grant is authoritative and NEVER revoked, even
# when the derived level of the unchanged XP counter is now below 5. No
# compatibility migration exists and none is needed: every shipped build
# added mastery XP and evaluated the grants in the same accepted change
# (GameProgress._after_change) before any save, so no saved profile holds
# old-curve level-5 XP without its recorded grant. XP without a recorded
# grant (old or new) is judged by the CURRENT table only; there is no
# old-threshold fallback for any XP.
#
# MASTERY CHECKPOINTS (apply_runtime): runs publish their CUMULATIVE run XP;
# only the positive delta over the service's per-run watermark is added, so
# repeated runtime facts, the RESULT reconciliation, Restart and Title can
# never award the same XP twice. Facts without the "mastery_xp" key (older
# fact sources, model tests) change nothing here.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")

const BOSS_VICTORY_SET := &"boss_victory_characters"
# The verified Survival-win set of ProgressMetrics (named here, not imported,
# so this model never depends on the metrics script).
const SURVIVAL_VICTORY_SET := &"survival_victory_characters"
const FACT_MASTERY_XP := "mastery_xp"
const FACT_CHARACTER := "character_id"
const FACT_BOSSES := "bosses_defeated"
const MAX_FACT_BOSSES := 10000


static func mastery_xp(profile: ProfileData, character_id: StringName) -> int:
	if profile == null or character_id == &"":
		return 0
	return profile.get_counter(Mastery.counter_key(character_id))


static func mastery_level(profile: ProfileData, character_id: StringName) -> int:
	return Mastery.level_for_xp(mastery_xp(profile, character_id))


static func has_boss_victory(profile: ProfileData, character_id: StringName) -> bool:
	if profile == null or character_id == &"":
		return false
	return profile.set_has(BOSS_VICTORY_SET, character_id) or profile.set_has(SURVIVAL_VICTORY_SET, character_id)


static func requirement_met(profile: ProfileData, ultimate_id: StringName) -> bool:
	if profile == null or not Catalog.has(ultimate_id):
		return false
	var character := Catalog.character_of(ultimate_id)
	var rule := Catalog.unlock_rule(ultimate_id)
	if rule == Catalog.UNLOCK_BOSS:
		return has_boss_victory(profile, character)
	if rule == Catalog.UNLOCK_MASTERY:
		return mastery_level(profile, character) >= Catalog.SECOND_UNLOCK_LEVEL
	return false


static func is_unlocked(profile: ProfileData, ultimate_id: StringName) -> bool:
	if profile == null or not Catalog.has(ultimate_id):
		return false
	return profile.has_unlock(Catalog.unlock_id(ultimate_id)) or requirement_met(profile, ultimate_id)


static func evaluate(profile: ProfileData) -> Array[StringName]:
	# Records every due grant once; returns the ULTIMATE ids granted now.
	var granted: Array[StringName] = []
	if profile == null:
		return granted
	for ultimate_id in Catalog.ids():
		if profile.has_unlock(Catalog.unlock_id(ultimate_id)):
			continue
		if requirement_met(profile, ultimate_id) and profile.grant_unlock(Catalog.unlock_id(ultimate_id)):
			granted.append(ultimate_id)
	return granted


static func apply_runtime(profile: ProfileData, facts: Dictionary, watermark: Dictionary) -> bool:
	# See MASTERY CHECKPOINTS. Only facts of the new run emitter carry the key.
	if profile == null or not facts.has(FACT_MASTERY_XP):
		return false
	var character := _as_id(facts.get(FACT_CHARACTER, &""))
	if character == &"":
		return false
	var changed := false
	var xp := _bounded(facts.get(FACT_MASTERY_XP, 0), Mastery.MAX_RUN_XP)
	var before := int(watermark.get(FACT_MASTERY_XP, 0))
	if xp > before:
		changed = profile.add_counter(Mastery.counter_key(character), xp - before)
		watermark[FACT_MASTERY_XP] = xp
	if _bounded(facts.get(FACT_BOSSES, 0), MAX_FACT_BOSSES) > 0:
		changed = profile.add_to_set(BOSS_VICTORY_SET, character) or changed
	return changed


static func _as_id(value: Variant) -> StringName:
	if value is StringName or value is String:
		var text := String(value)
		return StringName(text) if ProfileData.is_valid_key(text) else &""
	return &""


static func _bounded(value: Variant, maximum: int) -> int:
	if value is int:
		return clampi(int(value), 0, maximum)
	if value is float and is_finite(float(value)):
		return int(clampf(float(value), 0.0, float(maximum)))
	return 0
