class_name BlessingState
extends RefCounted

# ---------------------------------------------------------------------------
# BlessingState: the ONE temporary desert blessing slot of a run, shared by
# every producer (oasis rewards, the Abandoned Caravan's Kept Lantern /
# Hunter's Scent, paid by its reward chest; internal id forgotten_shelter).
#
# OWNERSHIP AND LIFETIME
# The OasisController creates one BlessingState per run and is its only
# writer. Restart/Title replace the arena, so a new run always starts without
# a blessing; area travel keeps the same live slot. Nothing stores a
# blessing elsewhere: the controller pushes the DERIVED values below to their
# consumers (Player walk/attack/damage, the shard ledger's bonus source, the
# infection countdown, the ward hook) whenever the blessing starts, changes
# or ends.
#
# RULES (approved oasis-pool design)
#   - at most ONE active blessing (time- or charge-based);
#   - the SAME blessing id again refreshes it (full duration, or full
#     charges); it never stacks or adds;
#   - a DIFFERENT blessing replaces EVERYTHING of the old one (modifiers,
#     timer, charges); the card names the old one and what is left first
#     (replacement_msg);
#   - time passes only in advance(delta), which the controller calls from
#     PLAYING frames only, so pause, every modal, travel and the SECURED and
#     RESULT phases freeze it. A ward has no timer at all: only accepted hits
#     consume its charges (consume_ward_charge), the last one ends it.
#
# NO DRIFT BY CONSTRUCTION
# Every value is DERIVED from the active (sanitized) definition when asked;
# nothing multiplies a stored base value. Expiry, replacement or a spent
# ward simply makes them neutral (1.0 / 0 / delta) or the new value, so no
# base stat is ever divided back and nothing accumulates.
#
# STEADY PULSE BOUNDARY (infection_delta)
# The infected countdown of ONE valid step is split exactly at the blessing's
# remaining time: the part inside the blessing runs at its countdown scale,
# the part after it at full speed. The caller asks BEFORE advance() ticks the
# blessing, so a blessing ending inside a large step never slows the whole
# frame and never leaks into the next one.
# ---------------------------------------------------------------------------

const RESULT_GRANTED := &"granted"
const RESULT_REFRESHED := &"refreshed"
const RESULT_REPLACED := &"replaced"
const RESULT_REJECTED := &"rejected"
const EVENT_NONE := &""
const EVENT_EXPIRED := &"expired"
const EVENT_WARD_USED := &"ward_used"
const EVENT_WARD_SPENT := &"ward_spent"

# Version 2 adds `charges` (ward). Version 1 snapshots (time-based only)
# still restore; a version 1 snapshot naming a charge-based blessing cannot
# describe it and is refused.
const SNAPSHOT_VERSION := 2

# The active blessing (a sanitized copy) or null.
var active: BlessingDefinition = null
# Time-based blessings: active seconds left (0 for a ward).
var remaining: float = 0.0
# Charge-based blessings (ward): protected hits left (0 otherwise).
var charges: int = 0

# Statistics (telemetry/tests; never read by gameplay).
var grants: int = 0
var refreshes: int = 0
var replacements: int = 0
var expiries: int = 0
var ward_charges_used: int = 0
var wards_spent: int = 0
var rejected_restores: int = 0


func is_active() -> bool:
	if active == null:
		return false
	if active.is_charge_based():
		return charges > 0
	return remaining > 0.0


func is_charge_based() -> bool:
	return is_active() and active.is_charge_based()


func get_active_id() -> StringName:
	return active.id if is_active() else &""


func get_active_kind() -> int:
	return active.kind if is_active() else -1


func get_ratio() -> float:
	# HUD bar: remaining time, or remaining charges for a ward.
	if not is_active():
		return 0.0
	if active.is_charge_based():
		return clampf(float(charges) / float(maxi(1, active.charges)), 0.0, 1.0)
	return clampf(remaining / maxf(active.duration_seconds, 0.001), 0.0, 1.0)


func get_move_multiplier() -> float:
	return active.get_multiplier() if _is_kind(BlessingDefinition.KIND_MOVE_SPEED) else 1.0


func get_attack_rate_multiplier() -> float:
	return active.get_multiplier() if _is_kind(BlessingDefinition.KIND_ATTACK_RATE) else 1.0


func get_damage_multiplier() -> float:
	return active.get_multiplier() if _is_kind(BlessingDefinition.KIND_WEAPON_DAMAGE) else 1.0


func get_countdown_scale() -> float:
	return active.get_countdown_scale() if _is_kind(BlessingDefinition.KIND_INFECTION_SLOW) else 1.0


func get_shard_xp_bonus_percent() -> int:
	return active.get_percent() if _is_kind(BlessingDefinition.KIND_SHARD_XP) else 0


func get_ward_immunity_seconds() -> float:
	return active.immunity_seconds if _is_kind(BlessingDefinition.KIND_WARD) else 0.0


func get_hit_immunity_add() -> float:
	# HIT_IMMUNITY (Kept Lantern): seconds RunState adds once to every
	# accepted hit's composed immunity while the blessing runs; 0 otherwise.
	return active.immunity_seconds if _is_kind(BlessingDefinition.KIND_HIT_IMMUNITY) else 0.0


func apply(definition: BlessingDefinition) -> StringName:
	# Grants, refreshes or replaces (see RULES). Returns a RESULT_* code.
	if definition == null:
		return RESULT_REJECTED
	var clean := definition.sanitized()
	var result := RESULT_GRANTED
	if is_active():
		result = RESULT_REFRESHED if active.id == clean.id else RESULT_REPLACED
	match result:
		RESULT_GRANTED:
			grants += 1
		RESULT_REFRESHED:
			refreshes += 1
		RESULT_REPLACED:
			replacements += 1
	# Replacement swaps the WHOLE slot: the old modifiers, timer and charges
	# are gone in this same assignment.
	active = clean
	if clean.is_charge_based():
		remaining = 0.0
		charges = clean.charges
	else:
		remaining = clean.duration_seconds
		charges = 0
	return result


func advance(delta: float) -> StringName:
	# One PLAYING frame. Returns EVENT_EXPIRED once, when the time runs out.
	# A ward has no timer; invalid deltas change nothing.
	if not is_active() or active.is_charge_based() or not is_finite(delta) or delta <= 0.0:
		return EVENT_NONE
	remaining = maxf(0.0, remaining - delta)
	if remaining <= 0.0:
		clear()
		expiries += 1
		return EVENT_EXPIRED
	return EVENT_NONE


func infection_delta(delta: float) -> float:
	# See STEADY PULSE BOUNDARY. Any other blessing (or none): delta itself.
	# An invalid delta is returned unchanged (RunState.advance rejects it).
	if not is_finite(delta) or delta <= 0.0 or not _is_kind(BlessingDefinition.KIND_INFECTION_SLOW):
		return delta
	var inside := minf(delta, remaining)
	return inside * get_countdown_scale() + (delta - inside)


func consume_ward_charge() -> StringName:
	# One ACCEPTED damaging hit while a ward is active (the controller checks
	# acceptance). Returns EVENT_WARD_USED, EVENT_WARD_SPENT for the last
	# charge (the slot is empty afterwards) or EVENT_NONE without a ward.
	if not _is_kind(BlessingDefinition.KIND_WARD):
		return EVENT_NONE
	charges -= 1
	ward_charges_used += 1
	if charges <= 0:
		clear()
		wards_spent += 1
		return EVENT_WARD_SPENT
	return EVENT_WARD_USED


func clear() -> void:
	active = null
	remaining = 0.0
	charges = 0


static func blessed_interval(interval: float, rate_multiplier: float, floor_value: float) -> float:
	# THE attack-rate formula (Player and the reward card preview share it):
	# the FINAL weapon interval divided by the rate multiplier, never below
	# the weapon's floor and never longer than the unblessed interval. It is
	# recomputed from live stats for every attack, so nothing drifts.
	if not is_finite(interval) or not is_finite(rate_multiplier) or rate_multiplier <= 1.0:
		return interval
	return minf(interval, maxf(floor_value, interval / rate_multiplier))


func describe_active() -> String:
	# HUD line, rendered in the current language each time the HUD asks:
	# "Flowing Sands: +20% walk speed (23s)" or, for a ward,
	# "Oasis Ward: 4s hit immunity per hit (charges left: 2)". Empty when
	# inactive.
	if not is_active():
		return ""
	if active.is_charge_based():
		return LocText.tr_format("{blessing}: {effect} (charges left: {charges})",
			{"blessing": LocText.msg(active.display_name), "effect": active.describe_short(), "charges": charges})
	return LocText.tr_format("{blessing}: {effect} ({seconds}s)", {"blessing": LocText.msg(active.display_name),
		"effect": active.describe_short(), "seconds": ceili(remaining)})


func replacement_msg(incoming: BlessingDefinition) -> Dictionary:
	# The card line that explains what choosing `incoming` does to the slot
	# ({} when the slot is empty). Frozen as a descriptor by the caller.
	if incoming == null or not is_active():
		return {}
	var clean := incoming.sanitized()
	if active.id == clean.id:
		if clean.is_charge_based():
			return LocText.msg("Refreshes your blessing to {charges} charges (no stacking)", {"charges": clean.charges})
		return LocText.msg("Refreshes your blessing to {seconds}s (no stacking)",
			{"seconds": roundi(clean.duration_seconds)})
	if active.is_charge_based():
		return LocText.msg("Replaces {blessing} (charges left: {charges})",
			{"blessing": LocText.msg(active.display_name), "charges": charges})
	return LocText.msg("Replaces {blessing} ({seconds}s left)",
		{"blessing": LocText.msg(active.display_name), "seconds": ceili(remaining)})


# ----------------------------------------------------------------- snapshot --
# Plain data for inspection/validation and possible future persistence.
# Area travel already preserves this same live blessing and its time/charges.

func to_snapshot() -> Dictionary:
	return {
		"version": SNAPSHOT_VERSION,
		"id": get_active_id(),
		"remaining": remaining if is_active() and not active.is_charge_based() else 0.0,
		"charges": charges if is_charge_based() else 0,
	}


func restore_snapshot(data: Dictionary, pool: Array[BlessingDefinition]) -> bool:
	# Looks the ID up in the given pool and clamps time/charges to that
	# definition. EVERY field is validated BEFORE anything changes: an
	# unsupported version or a malformed value (wrong type, non-finite,
	# fractional charges, a version 1 ward) returns false and leaves the
	# current slot untouched, so no ghost modifier can appear. An empty or
	# unknown id clears the slot (true). Zero time/charges clear it too.
	var version := _int_value(data.get("version", null))
	if version != 1 and version != SNAPSHOT_VERSION:
		return _refuse_restore()
	var raw_id: Variant = data.get("id", "")
	if not (raw_id is String or raw_id is StringName):
		return _refuse_restore()
	var raw_remaining: Variant = data.get("remaining", 0.0)
	if not (raw_remaining is float or raw_remaining is int) or not is_finite(float(raw_remaining)):
		return _refuse_restore()
	var raw_charges: Variant = data.get("charges", 0)
	if version == 1:
		raw_charges = 0
	if not (raw_charges is int or raw_charges is float) or not is_finite(float(raw_charges)) \
			or not is_equal_approx(float(raw_charges), roundf(float(raw_charges))):
		return _refuse_restore()
	var wanted := StringName(str(raw_id))
	var found: BlessingDefinition = null
	if wanted != &"":
		for definition in pool:
			if definition != null and definition.id == wanted:
				found = definition.sanitized()
				break
	if found != null and found.is_charge_based() and version == 1:
		return _refuse_restore()
	clear()
	if found == null:
		return true
	if found.is_charge_based():
		var count := clampi(roundi(float(raw_charges)), 0, found.charges)
		if count > 0:
			active = found
			charges = count
		return true
	var seconds := clampf(float(raw_remaining), 0.0, found.duration_seconds)
	if seconds > 0.0:
		active = found
		remaining = seconds
	return true


func stats_snapshot() -> Dictionary:
	return {"grants": grants, "refreshes": refreshes, "replacements": replacements,
		"expiries": expiries, "active": get_active_id(), "remaining": remaining, "charges": charges,
		"ward_charges_used": ward_charges_used, "wards_spent": wards_spent,
		"rejected_restores": rejected_restores}


# ---------------------------------------------------------------- internals --

func _is_kind(kind: int) -> bool:
	return is_active() and active.kind == kind


func _refuse_restore() -> bool:
	rejected_restores += 1
	return false


static func _int_value(value: Variant) -> int:
	if value is int:
		return value
	if value is float and is_finite(value) and is_equal_approx(value, roundf(value)):
		return roundi(value)
	return -1
