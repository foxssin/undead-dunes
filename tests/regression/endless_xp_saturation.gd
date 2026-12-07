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
