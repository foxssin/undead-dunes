extends SceneTree

# Regression for late Endless kills after the ground shard pool is full.
# Same pure ledger used by the real controller; no persistence or autoloads.
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var model := MutationShardModel.new()
	for index in range(MutationShardModel.MAX_RECORDS_PER_AREA):
		model.drop(&"surface", Vector3(index * 3.0, 0, 0), 2)
	var oldest := int(model.area_ids(&"surface")[0])
	var point := Vector3(30, 0, 80)
	var id := model.drop(&"surface", point, 7)
	check(model.area_count(&"surface") == 160, "pool stays at 160")
	check(id == oldest, "reuses one existing record")
	check(model.get_record(id).pos == point and model.get_record(id).home == point,
		"overflow remains visible at the new kill position")
	check(int(model.get_record(id).xp) == 9 and model.pending_xp() == 327 and model.is_conserved(),
		"old and new XP are preserved")
	for step in range(10):
		model.advance(0.05, point, &"surface")
	check(model.owed == 9 and model.get_record(id).is_empty(), "nearby pickup reaches the relocated shard exactly once")
	check(model.is_conserved(), "pickup conservation")
	# Repeated distant kills must rotate records instead of chasing one shard.
	var rotating := MutationShardModel.new()
	for index in range(160):
		rotating.drop(&"surface", Vector3(index * 3.0, 0, 0), 2)
	var relocated_ids: Array[int] = []
	var points: Array[Vector3] = []
	for index in range(160):
		var kill_point := Vector3(index * 10.0, 0, 100)
		var moved := rotating.drop(&"surface", kill_point, 3)
		check(not relocated_ids.has(moved), "rotation uses each ground record before reusing one")
		relocated_ids.append(moved)
		points.append(kill_point)
	for index in range(160):
		var record := rotating.get_record(relocated_ids[index])
		check(record.pos == points[index] and record.home == points[index], "earlier drops stay at kill points")
		check(int(record.xp) == 5, "overflow reward keeps exact old XP")
	check(rotating.area_count(&"surface") == 160 and rotating.pending_xp() == 800 and rotating.is_conserved(), "rotation conserves XP and cap")
	var merged := rotating.drop(&"surface", points[0] + Vector3(0.1, 0, 0), 4)
	check(merged == relocated_ids[0] and int(rotating.get_record(merged).xp) == 9, "relocated bucket accepts local merge")
	var wrapped := rotating.drop(&"surface", Vector3(-50, 0, 200), 2)
	check(wrapped == relocated_ids[0], "rotation wraps after every ground record was reused")
	check(rotating.pending_xp() == 806 and rotating.is_conserved(), "merge and wrap preserve XP")
	# Existing flight must finish; cap fallback must not reset its timer.
	var flying := MutationShardModel.new()
	for index in range(160):
		flying.drop(&"surface", Vector3(index * 3.0, 0, 0), 1)
	flying.sweep_area(&"surface")
	var first := int(flying.area_ids(&"surface")[0])
	var before := flying.get_record(first)
	var initial_pos: Vector3 = before.pos
	var initial_state := int(before.state)
	flying.drop(&"surface", Vector3(0, 0, 100), 5)
	check(int(flying.get_record(first).state) == initial_state and flying.get_record(first).pos == initial_pos,
		"all-flying overflow adds XP without cancelling an incoming flight")
	check(flying.pending_xp() == 165 and flying.is_conserved(), "flight overflow conserves exact XP")
	print("ENDLESS XP SATURATION checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
