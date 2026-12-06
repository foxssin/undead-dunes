extends RefCounted

# ---------------------------------------------------------------------------
# ShrapnelContext: the Shrapnel Charge pellet selection of ONE trigger.
#
# Player creates one per REGULAR Scattergunner trigger when
# WeaponStats.shrapnel_count > 0 and attaches it to that trigger's primary
# salvo only (AttackPayload.shrapnel; never copied, so a Double Blast
# follow-up has none and leaves no shard).
#
# SELECTION (deterministic, evenly spread over the real fan)
# n = min(shrapnel_count, pellets) pellet INDICES are selected:
#   index_k = floor((k + 0.5) * pellets / n)   for k in 0..n-1
# e.g. 5 pellets: n=2 -> 1,3; n=3 -> 0,2,4; n=4 -> 0,1,3,4.
# The whole budget (shrapnel_fraction x reference volley) is split EQUALLY
# among exactly these n selected pellets: per_shard = budget / n. A selected
# pellet that is never spawned (live-bullet cap, flow left PLAYING), hits a
# wall first or finds no reachable ground keeps its share to itself: nothing
# is redistributed, so the trigger's shards together never exceed the budget.
#
# TICKETS
# Player calls begin_pellet(index) right before emitting pellet `index`;
# CombatController.spawn_bullet() then asks take_ticket() ONCE for the real
# bullet it created. A ticket is granted at most once per selected index.
# ---------------------------------------------------------------------------

var attack_id: int = 0
var per_shard: float = 0.0
var selected := PackedInt32Array()
var budget: float = 0.0
var _current: int = -1
var _taken := PackedInt32Array()
# Diagnostics (tests).
var tickets_granted: int = 0


func _init(id: int = 0, pellets: int = 0, wanted: int = 0, total_budget: float = 0.0) -> void:
	attack_id = id
	var count := mini(maxi(wanted, 0), maxi(pellets, 0))
	if count <= 0 or not is_finite(total_budget) or total_budget <= 0.0:
		return
	budget = total_budget
	per_shard = total_budget / float(count)
	for k in range(count):
		selected.append(clampi(floori((float(k) + 0.5) * float(pellets) / float(count)), 0, pellets - 1))


static func selection(pellets: int, wanted: int) -> PackedInt32Array:
	# The same selection as _init (tests and previews).
	var result := PackedInt32Array()
	var count := mini(maxi(wanted, 0), maxi(pellets, 0))
	for k in range(count):
		result.append(clampi(floori((float(k) + 0.5) * float(pellets) / float(count)), 0, pellets - 1))
	return result


func begin_pellet(index: int) -> void:
	_current = index


func take_ticket() -> bool:
	# true exactly once for each selected index (see TICKETS).
	if _current < 0 or per_shard <= 0.0 or not selected.has(_current) or _taken.has(_current):
		return false
	_taken.append(_current)
	tickets_granted += 1
	return true
