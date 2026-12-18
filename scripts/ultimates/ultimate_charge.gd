extends RefCounted

# ---------------------------------------------------------------------------
# UltimateCharge: the ONE charge of a run's equipped Ultimate. Pure model.
#
#   - starts at zero every run (a new Arena creates a new controller)
#   - add_active_time(): ACTIVE combat seconds only (the controller decides
#     what is active; see UltimateCombatActivity)
#   - add_kill(): +KILL_CHARGE_SECONDS for one accepted regular DIRECT weapon
#     kill, at most KILL_CHARGE_CAP_SECONDS of kill contribution per cycle;
#     the caller never reports Ultimate, secondary, unattributed or summoned
#     kills (they are counted as refused there)
#   - ready once time + kill contribution >= CHARGE_SECONDS. At most ONE
#     charge: nothing is banked beyond it and nothing stacks
#   - consume(): the activation spends the whole charge and starts a NEW
#     cycle (time and kill contribution back to zero). The controller does
#     not add time or kills while an effect is busy, so recharging starts
#     only after the effect ended.
# Travel keeps the reached progress (a running effect ends without refund);
# nothing here ever grants a fresh free charge.
#
# CHARGE GAIN (Overdrive, docs/ARCHITECTURE.md "Passives"): bind_gain() sets
# ONE run-scoped factor once, before any progress (the Arena, from the frozen
# PassiveTraitSet's ultimate_charge_factor()). It scales each eligible
# active-time step (delta x gain) and each COUNTED kill (KILL_CHARGE_SECONDS x
# gain: 0.25 s -> 0.3125 s at 1.25). CHARGE_SECONDS (90 s), the kill cap
# (KILL_CHARGE_CAP_SECONDS, 30 s), the one-charge limit and every caller-side
# eligibility / busy rule are unchanged. 1.0 (the default) skips the
# multiplication, so a run without the trait is bit-exact.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
# CHARGE GAIN bounds (PassiveTraitSet.MAX_FACTOR; never below 1).
const MAX_GAIN := 3.0

var time_progress: float = 0.0
var kill_progress: float = 0.0
var ready := false
# CHARGE GAIN (see above): bound once; 1.0 = the normal gain.
var gain: float = 1.0
var _gain_bound := false
# Diagnostics (tests and the snapshot; gameplay never reads them).
var kills_counted: int = 0
var kills_over_cap: int = 0
var charges_completed: int = 0
var charges_consumed: int = 0


func progress_seconds() -> float:
	return minf(Catalog.CHARGE_SECONDS, time_progress + kill_progress)


func ratio() -> float:
	return clampf(progress_seconds() / Catalog.CHARGE_SECONDS, 0.0, 1.0)


func is_ready() -> bool:
	return ready


func bind_gain(factor: float) -> bool:
	# See CHARGE GAIN. ONCE and only while untouched (no progress, never
	# ready, nothing completed or consumed); false and nothing changes
	# otherwise. Invalid = neutral 1.0; valid values clamp into [1, MAX_GAIN].
	if _gain_bound or ready or time_progress > 0.0 or kill_progress > 0.0 or charges_completed > 0 \
			or charges_consumed > 0:
		return false
	_gain_bound = true
	if is_finite(factor):
		gain = clampf(factor, 1.0, MAX_GAIN)
	return true


func is_gain_bound() -> bool:
	return _gain_bound


func kill_seconds() -> float:
	# The charge seconds ONE counted kill adds (0.25 s; 0.3125 s at gain 1.25).
	return Catalog.KILL_CHARGE_SECONDS if gain == 1.0 else Catalog.KILL_CHARGE_SECONDS * gain


func add_active_time(delta: float) -> bool:
	# Returns true when THIS call completed the charge.
	if ready or not is_finite(delta) or delta <= 0.0:
		return false
	var gained := delta if gain == 1.0 else delta * gain
	time_progress = minf(Catalog.CHARGE_SECONDS, time_progress + gained)
	return _check_ready()


func add_kill() -> bool:
	# One accepted regular direct weapon kill. Returns true when it counted.
	if ready:
		return false
	if kill_progress >= Catalog.KILL_CHARGE_CAP_SECONDS - 0.000001:
		kills_over_cap += 1
		return false
	kill_progress = minf(Catalog.KILL_CHARGE_CAP_SECONDS, kill_progress + kill_seconds())
	kills_counted += 1
	_check_ready()
	return true


func consume() -> bool:
	if not ready:
		return false
	ready = false
	time_progress = 0.0
	kill_progress = 0.0
	charges_consumed += 1
	return true


func _check_ready() -> bool:
	if ready or time_progress + kill_progress < Catalog.CHARGE_SECONDS - 0.000001:
		return false
	ready = true
	charges_completed += 1
	return true


func snapshot() -> Dictionary:
	return {"time": time_progress, "kills": kill_progress, "ready": ready, "ratio": ratio(), "gain": gain,
		"kills_counted": kills_counted, "kills_over_cap": kills_over_cap,
		"charges_completed": charges_completed, "charges_consumed": charges_consumed}
