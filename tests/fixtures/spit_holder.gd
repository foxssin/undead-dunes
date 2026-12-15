extends Node3D

# ---------------------------------------------------------------------------
# TEST-ONLY warning holder for the HostileProjectiles pool (projectile foundation / Bloated spit tests:
# projectile_foundation.gd, bloated_spit_gameplay.gd). It stands in for a
# Bloated where a test needs exact geometry or many launches in one frame:
# it answers what the pool asks of a holder (is_dead, cancel_spit_warning)
# and counts the immediate cancellations. Never used by production code.
# ---------------------------------------------------------------------------

var is_dead := false
var cancels: int = 0


func cancel_spit_warning() -> void:
	cancels += 1
