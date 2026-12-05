class_name MutationState
extends RefCounted

# Visual identity gates can react immediately without frame-by-frame polling.
signal identity_changed

# Per-run identity, separate from temporary infection. A Cure can make the
# player healthy without making them Human again. Future encounters should
# query is_human()/get_id(), not RunState.infected or the player's colour.
# No singleton or shared resource is changed; Restart creates a new instance.
const HUMAN := &"human"
# Presentation tones of option lines (same values as ChoiceCard.TONE_*).
const TONE_GOOD := &"good"
const TONE_BAD := &"bad"
const TONE_NEUTRAL := &"neutral"
const TONE_CONDITION := &"condition"
const TONE_UNAVAILABLE := &"unavailable"
const DEFINITIONS := [
	preload("res://data/mutations/infected_arm.tres"),
	preload("res://data/mutations/mutated_legs.tres"),
	preload("res://data/mutations/fevered_body.tres"),
]
var recovered := false
# Empty means undecided; HUMAN means explicitly declined for this run.
var choice: StringName = &""


func note_recovery() -> void:
	# Called ONLY when collect_cure() heals an infection already in progress.
	# Stored Cures preventing a new episode never reach this boundary.
	recovered = true


func has_pending_choice() -> bool:
	return recovered and choice == &""


func is_human() -> bool:
	return choice == &"" or choice == HUMAN


func get_id() -> StringName:
	return HUMAN if is_human() else choice


static func get_definition(id: StringName) -> MutationDefinition:
	for definition: MutationDefinition in DEFINITIONS:
		if definition.id == id:
			return definition
	return null


func multiplier(field: StringName) -> float:
	var definition := get_definition(choice)
	return definition.multiplier(field) if definition != null else 1.0


func hit_penalty_add() -> float:
	var definition := get_definition(choice)
	return definition.hit_penalty_add() if definition != null else 0.0


func can_choose(id: StringName, interval: float, floor_interval: float) -> bool:
	if not has_pending_choice():
		return false
	if id == HUMAN:
		return true
	var definition := get_definition(id)
	if definition == null:
		return false
	# Do not charge a permanent downside for an attack-rate benefit that is
	# already completely lost to the weapon floor. Checked again on commit.
	if definition.attack_rate_multiplier > 1.0:
		return maxf(floor_interval, interval / definition.attack_rate_multiplier) < interval - 0.00001
	return true


func choose(id: StringName, interval: float, floor_interval: float) -> bool:
	# Invalid IDs, duplicates and late clicks have no side effects.
	if not can_choose(id, interval, floor_interval):
		return false
	choice = id
	identity_changed.emit()
	return true


func options(interval: float, floor_interval: float, context: Dictionary = {}) -> Array:
	# Titles/lines are SOURCE messages / LocText descriptors rendered in the
	# current language by the menu. Each card lists one line per REAL effect
	# of its MutationDefinition (the same fields gameplay reads), with a
	# parallel "tones" array: benefits "good", downsides "bad" (shown just
	# as prominently), context "neutral", rules "condition". Optional live
	# `context` (MutationController) adds real before/after values:
	#   "damage"      unblessed weapon damage per hit now
	#   "walk_speed"  walking speed now (Human, no blessing)
	#   "hit_penalty" seconds a further infected hit costs now
	#   "minimum_infection"  the shortest possible infection timer
	# The attack-rate preview uses the same floor formula as can_choose() and
	# apply_weapon_stats(). Nothing here changes a value, an offer or RNG.
	var result: Array = []
	for definition: MutationDefinition in DEFINITIONS:
		var enabled := can_choose(definition.id, interval, floor_interval)
		var lines: Array = []
		var tones: Array = []
		# The permanent-for-this-run rule is the menu's info line ("Choose once
		# for this run ... Cures ... do not remove a mutation").
		_effect_lines(definition, interval, floor_interval, context, lines, tones)
		if not enabled:
			lines.append(LocText.msg("Unavailable: attack rate already capped"))
			tones.append(TONE_UNAVAILABLE)
		result.append({"kind": definition.id, "title": LocText.msg(definition.display_name),
			"lines": lines, "tones": tones, "enabled": enabled})
	result.append({"kind": HUMAN, "title": LocText.msg("Remain Human"),
		"lines": [LocText.msg("Keep your humanity. No bonus or penalty."), LocText.msg("No further mutation offers this run.")],
		"tones": [TONE_NEUTRAL, TONE_CONDITION],
		"enabled": has_pending_choice()})
	return result


static func _effect_lines(definition: MutationDefinition, interval: float, floor_interval: float, context: Dictionary,
		lines: Array, tones: Array) -> void:
	var damage := definition.multiplier(&"damage_multiplier")
	if not is_equal_approx(damage, 1.0):
		var damage_source := "+{percent}% weapon hit damage" if damage > 1.0 else "-{percent}% weapon hit damage"
		lines.append(LocText.msg(damage_source, {"percent": _percent(damage - 1.0)}))
		tones.append(TONE_GOOD if damage > 1.0 else TONE_BAD)
		if context.has("damage"):
			var hit := float(context["damage"])
			lines.append(LocText.msg("Damage per hit {before} -> {after}",
				{"before": LocText.number(hit, 1, 2), "after": LocText.number(hit * damage, 1, 2)}))
			tones.append(TONE_NEUTRAL)
	var rate := definition.multiplier(&"attack_rate_multiplier")
	if not is_equal_approx(rate, 1.0) and is_finite(interval) and interval > 0.0:
		# Same floor rule as can_choose()/apply_weapon_stats(): the real gain.
		var after := maxf(floor_interval, interval / rate) if rate > 1.0 else interval / rate
		var gain := (interval / after - 1.0) * 100.0
		if not is_equal_approx(after, interval):
			var rate_source := "+{percent}% attack rate (existing cap applies)" if gain > 0.0 \
				else "-{percent}% attack rate"
			lines.append(LocText.msg(rate_source, {"percent": LocText.number(absf(gain), 0, 1)}))
			tones.append(TONE_GOOD if gain > 0.0 else TONE_BAD)
			lines.append(LocText.msg("Attack interval {before}s -> {after}s",
				{"before": LocText.number(interval, 2, 3), "after": LocText.number(after, 2, 3)}))
			tones.append(TONE_NEUTRAL)
	var move := definition.multiplier(&"move_multiplier")
	if not is_equal_approx(move, 1.0):
		var move_source := "+{percent}% walking speed" if move > 1.0 else "-{percent}% walking speed"
		lines.append(LocText.msg(move_source, {"percent": _percent(move - 1.0)}))
		tones.append(TONE_GOOD if move > 1.0 else TONE_BAD)
		if context.has("walk_speed"):
			var speed := float(context["walk_speed"])
			lines.append(LocText.msg("Walk speed {before} -> {after} (Sand Step unchanged)",
				{"before": LocText.number(speed, 1, 2), "after": LocText.number(speed * move, 1, 2)}))
			tones.append(TONE_NEUTRAL)
	var infection := definition.multiplier(&"infection_duration_multiplier")
	if not is_equal_approx(infection, 1.0):
		if infection < 1.0:
			# Shorter timers leave less time to find a Cure: a downside.
			lines.append(LocText.msg("New infection timers are {percent}% shorter; minimum {seconds}s", {
				"percent": _percent(1.0 - infection),
				"seconds": LocText.number(float(context.get("minimum_infection", 5.0)), 0, 1)}))
			tones.append(TONE_BAD)
		else:
			lines.append(LocText.msg("New infection timers are {percent}% longer", {"percent": _percent(infection - 1.0)}))
			tones.append(TONE_GOOD)
	var penalty := definition.hit_penalty_add()
	if penalty > 0.0:
		var before := float(context.get("hit_penalty", 5.0))
		lines.append(LocText.msg("Further infected hits cost {after}s instead of {before}s",
			{"before": LocText.number(before, 0, 1), "after": LocText.number(before + penalty, 0, 1)}))
		tones.append(TONE_BAD)


static func _percent(fraction: float) -> Dictionary:
	return LocText.number(absf(fraction) * 100.0, 0, 1)


func apply_weapon_stats(stats: WeaponStats, weapon: WeaponDefinition) -> void:
	# Only fresh stat objects are passed here. Rebuilds start from weapon and
	# ranks every time, so refreshes never compound or mutate old payloads.
	stats.damage *= multiplier(&"damage_multiplier")
	stats.interval = maxf(maxf(weapon.minimum_interval, WeaponStats.HARD_MIN_INTERVAL),
		stats.interval / multiplier(&"attack_rate_multiplier"))


func to_snapshot() -> Dictionary:
	return {"recovered": recovered, "choice": String(choice), "human": is_human()}


func restore_snapshot(data: Dictionary) -> void:
	# Derive identity from the validated ID, never trust a separate human bit.
	recovered = bool(data.get("recovered", false))
	var id := StringName(str(data.get("choice", "")))
	choice = &""
	if recovered and (id == HUMAN or get_definition(id) != null):
		choice = id
	identity_changed.emit()
