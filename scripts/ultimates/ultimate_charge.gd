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
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")

var time_progress: float = 0.0
var kill_progress: float = 0.0
var ready := false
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


func add_active_time(delta: float) -> bool:
	# Returns true when THIS call completed the charge.
	if ready or not is_finite(delta) or delta <= 0.0:
		return false
	time_progress = minf(Catalog.CHARGE_SECONDS, time_progress + delta)
	return _check_ready()


func add_kill() -> bool:
	# One accepted regular direct weapon kill. Returns true when it counted.
	if ready:
		return false
	if kill_progress >= Catalog.KILL_CHARGE_CAP_SECONDS - 0.000001:
		kills_over_cap += 1
		return false
	kill_progress = minf(Catalog.KILL_CHARGE_CAP_SECONDS, kill_progress + Catalog.KILL_CHARGE_SECONDS)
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
	return {"time": time_progress, "kills": kill_progress, "ready": ready, "ratio": ratio(),
		"kills_counted": kills_counted, "kills_over_cap": kills_over_cap,
		"charges_completed": charges_completed, "charges_consumed": charges_consumed}
