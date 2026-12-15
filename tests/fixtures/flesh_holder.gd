extends Node3D

# ---------------------------------------------------------------------------
# QA-ONLY warning holder for a CONFIGURED (flesh profile) HostileProjectiles
# pool (walker flesh throw tests: zombie_flesh_throw_core.gd). It answers exactly what
# the pooled warning art asks of a holder (is_dead, is_flesh_warning_running,
# flesh_flight, cancel_flesh_warning) and counts the cancellations, so the
# pool's budgets, admission guards, revalidation and cancellation transaction
# can be proved without a real Walker's timing. Optional hooks run INSIDE a
# pool callback (a cancel) to drive reentry cases. Never used by production.
# ---------------------------------------------------------------------------

var is_dead := false
# The flight this holder pretends to run (0 = none) and whether it runs.
var flight: int = 0
var running := true
var cancels: int = 0
# Called with this holder inside cancel_flesh_warning() (reentry cases).
var on_cancel: Callable = Callable()


func is_flesh_warning_running(asked: int) -> bool:
	return running and not is_dead and asked != 0 and asked == flight


func flesh_flight() -> int:
	return flight if running else 0


func cancel_flesh_warning() -> void:
	cancels += 1
	running = false
	if on_cancel.is_valid():
		on_cancel.call(self)
