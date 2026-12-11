extends "res://scripts/hazards/hazard_field.gd"

# Test-only HazardField (tests/regression/combat_lifecycle.gd, section
# "batch"). After the FIRST successful _create_hazard() of a flush it runs one
# callback-boundary action, exactly like a creation side effect that ends the
# area, secures the finale or evicts a kind. Never referenced by production
# code. Loaded at RUNTIME by the test (HazardField references autoloads).

const ACTION_NONE := &""
const ACTION_CLEAR := &"clear"
const ACTION_CLOSE := &"close"
const ACTION_CLOSE_REOPEN := &"close_reopen"
const ACTION_CLEAR_REOPEN_PUSH := &"clear_reopen_push"
const ACTION_EVICT := &"evict"
const ACTION_PUSH := &"push"
const ACTION_NESTED_FLUSH := &"nested_flush"

var action: StringName = ACTION_NONE
var create_calls: int = 0
var action_runs: int = 0
var push_definition: HazardDefinition = null
var push_position := Vector3.ZERO


func _create_hazard(source: HazardDefinition, position_value: Vector3, hazard_shape: HazardShape = null,
		source_id: int = 0) -> Node3D:
	var hazard := super._create_hazard(source, position_value, hazard_shape, source_id)
	create_calls += 1
	if create_calls == 1 and action != ACTION_NONE:
		action_runs += 1
		match action:
			ACTION_CLEAR:
				clear_all()
			ACTION_CLOSE:
				accepting = false
			ACTION_CLOSE_REOPEN:
				accepting = false
				accepting = true
			ACTION_CLEAR_REOPEN_PUSH:
				clear_all()
				request_hazard(push_definition, push_position)
			ACTION_EVICT:
				evict_kind(source.id)
			ACTION_PUSH:
				request_hazard(push_definition, push_position)
			ACTION_NESTED_FLUSH:
				request_hazard(push_definition, push_position)
				flush_now()
	return hazard
