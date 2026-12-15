extends Node

# ---------------------------------------------------------------------------
# Test double of the run's HostileProjectiles for enemy AI core composition
# checks (tests/regression/enemy_ai_core.gd). It answers exactly what a
# Bloated asks of its bound service (closed, is_live, try_begin_warning,
# end_warning, launch) and records the calls, so a REAL Bloated can be
# driven in a bare physics sandbox without an arena, RunFlow or pool.
# `grant` decides whether a warning slot is given; `launch_result` whether a
# launch succeeds. close() mimics the real pool: it empties the holder list
# FIRST and then tells every holder at once (cancel_spit_warning).
# Never referenced by production code.
# ---------------------------------------------------------------------------

var closed := false
var live := true
var grant := false
var launch_result := false
var begun: int = 0
var refused: int = 0
var ended: int = 0
var launches: int = 0
var cancels_sent: int = 0
var _holders: Dictionary = {}


func is_live() -> bool:
	return live and not closed


func try_begin_warning(holder: Node) -> bool:
	if not is_live() or not grant or holder == null:
		refused += 1
		return false
	_holders[holder.get_instance_id()] = weakref(holder)
	begun += 1
	return true


func end_warning(holder: Object) -> bool:
	if holder == null:
		return false
	if _holders.erase(holder.get_instance_id()):
		ended += 1
		return true
	return false


func holds_warning(holder: Object) -> bool:
	return holder != null and _holders.has(holder.get_instance_id())


func warning_count() -> int:
	return _holders.size()


func launch(holder: Node, _body_point: Vector3, _spawn_point: Vector3, _ground_point: Vector3, _spec: Resource) -> bool:
	var held := end_warning(holder)
	launches += 1
	return held and launch_result and is_live()


func close() -> void:
	if closed:
		return
	closed = true
	var holders: Array[Node] = []
	for key: Variant in _holders:
		var node := (_holders[key] as WeakRef).get_ref() as Node
		if node != null and is_instance_valid(node):
			holders.append(node)
	_holders.clear()
	for holder in holders:
		if holder.has_method(&"cancel_spit_warning"):
			holder.call(&"cancel_spit_warning")
			cancels_sent += 1
