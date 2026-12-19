extends SceneTree
## Regression: all eight zombie rigs build a real Skeleton2D/Bone2D hierarchy from the shared
## part sheets, stay inside their art box for every clip/phase, loop cleanly, and read as
## clearly different Walker and Runner motion.
## Run: godot --headless --path game --script res://tests/regression/zombie_rigs.gd

const SHOWCASE := "res://scenes/actors/visuals/zombie_rig_showcase.tscn"
const RIG_SCRIPT := "res://scripts/presentation/actors/zombie_rig_2d.gd"
const PARTS_PATH := "res://assets/sprites/zombies/parts.json"
const CLIPS: Array[StringName] = [&"idle", &"move", &"attack"]
const LIMIT := Rect2(-92.01, -172.01, 184.02, 171.02)
const BONES := {
	"Hip": "Skeleton", "Torso": "Hip", "Head": "Torso",
	"ArmNear": "Torso", "ForearmNear": "ArmNear", "ArmFar": "Torso", "ForearmFar": "ArmFar",
	"ThighNear": "Hip", "ShinNear": "ThighNear", "ThighFar": "Hip", "ShinFar": "ThighFar",
}

var _failures: Array[String] = []


func _initialize() -> void:
	var boxes: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PARTS_PATH))
	var packed := load(SHOWCASE) as PackedScene
	_expect(packed != null, "showcase scene loads")
	if packed == null or boxes == null:
		_finish()
		return
	var showcase := packed.instantiate()
	root.add_child(showcase)
	_expect(showcase.get_class() == "Node2D" and showcase.get_script() == null,
			"showcase root is a plain Node2D")
	for banned in ["Label", "RichTextLabel", "Viewport", "Camera2D"]:
		_expect(showcase.find_children("*", banned, true, false).is_empty(),
				"showcase has no " + banned)

	var rigs: Array = []
	for child in showcase.get_children():
		var scr: Script = child.get_script()
		if scr != null and scr.resource_path == RIG_SCRIPT:
			rigs.append(child)
	_expect(rigs.size() == 8, "showcase holds 8 rigs, found %d" % rigs.size())

	var stats := {}
	var torso_regions := {}
	var row_y := {"walker": [], "runner": []}
	for rig in rigs:
		rig.set_process(false)
		var tag := _tag(rig)
		_expect(not stats.has(tag), tag + ": unique rig")
		row_y["runner" if rig.runner else "walker"].append(rig.position.y)
		stats[tag] = _check_rig(rig, boxes)
		torso_regions[tag] = _torso_region(rig)
	for kind in row_y:
		var ys: Array = row_y[kind]
		_expect(ys.size() == 4 and ys.min() == ys.max(), kind + ": one row of four")
	if not row_y["walker"].is_empty() and not row_y["runner"].is_empty():
		_expect(row_y["walker"][0] < row_y["runner"][0], "walker row above runner row")
	var unique_regions := {}
	for tag in torso_regions:
		unique_regions[torso_regions[tag]] = true
	_expect(unique_regions.size() == 8, "each rig uses its own sheet row")

	for v in 4:
		var w: Dictionary = stats.get("walker%d" % v, {})
		var r: Dictionary = stats.get("runner%d" % v, {})
		if w.is_empty() or r.is_empty():
			_expect(false, "variant %d: walker and runner present" % v)
			continue
		_expect(r["lean"] > w["lean"] + 0.3, "variant %d: runner leans far lower" % v)
		_expect(r["top"] > w["top"] + 8.0, "variant %d: runner sprints lower" % v)
		_expect(r["stride"] > w["stride"] * 1.8, "variant %d: runner strides longer" % v)

	_check_setters(torso_regions)
	showcase.free()
	_finish()


func _check_rig(rig, boxes: Dictionary) -> Dictionary:
	var tag := _tag(rig)
	rig.pose(&"idle", 0.0)
	_expect(rig.find_children("*", "Skeleton2D", true, false).size() == 1, tag + ": one Skeleton2D")
	_expect(rig.find_children("*", "Bone2D", true, false).size() == BONES.size(), tag + ": bone count")
	for bone_name: String in BONES:
		var bone := rig.find_child(bone_name, true, false) as Bone2D
		if bone == null:
			_expect(false, tag + ": missing bone " + bone_name)
			continue
		var label := tag + " " + bone_name
		_expect(String(bone.get_parent().name) == BONES[bone_name], label + ": parent")
		_expect(not bone.get_autocalculate_length_and_angle(), label + ": manual length")
		_expect(bone.get_length() > 1.0, label + ": length")
		_expect(absf(bone.rest.determinant()) > 0.5, label + ": rest set")
		if bone_name != "Hip":
			_expect(bone.rest.origin.is_equal_approx(bone.position), label + ": rest joint")

	var sprites: Array = rig.find_children("*", "Sprite2D", true, false)
	_expect(sprites.size() == 10, tag + ": 10 part sprites")
	var kind_boxes: Array = boxes["runner" if rig.runner else "walker"]
	var far := 0
	for sp: Sprite2D in sprites:
		var label := tag + " " + sp.name
		_expect(sp.get_parent() is Bone2D, label + ": attached to a bone")
		_expect(sp.region_enabled and sp.texture != null, label + ": textured region")
		if sp.texture == null:
			continue
		_expect(Rect2(Vector2.ZERO, sp.texture.get_size()).encloses(sp.region_rect), label + ": region on sheet")
		var inside := false
		for i in 6:
			var b: Array = kind_boxes[int(rig.variant) * 6 + i]
			inside = inside or Rect2(b[0], b[1], b[2], b[3]).encloses(sp.region_rect)
		if sp.name == &"HeadArt":
			var atlas: Texture2D = rig.runner_angles if rig.runner else rig.walker_angles
			inside = sp.texture == atlas and sp.region_rect == Rect2(324, 4 + rig.variant * 64, 46, 50)
		_expect(inside, label + ": region inside its variant part box")
		if String(sp.name).contains("Far"):
			far += 1
			_expect(sp.modulate.r < 0.9, label + ": far limb shaded")
	_expect(far == 4, tag + ": four far limb parts")

	for clip in CLIPS:
		for i in 9:
			var p := i / 8.0
			rig.pose(clip, p)
			var art := _art_rect(rig)
			_expect(LIMIT.encloses(art), "%s %s %.3f: art %s inside box" % [tag, clip, p, art])
			_expect(art.size.y > 80.0, "%s %s %.3f: full body height" % [tag, clip, p])
		rig.pose(clip, 0.0)
		var start := _signature(rig)
		rig.pose(clip, 1.0)
		_expect(_same(start, _signature(rig)), "%s %s: loops" % [tag, clip])
		rig.pose(clip, 0.3)
		var once := _signature(rig)
		rig.pose(clip, 0.3)
		_expect(_same(once, _signature(rig)), "%s %s: deterministic" % [tag, clip])
		_expect(not _same(start, once), "%s %s: animates" % [tag, clip])

	rig.pose(&"idle", 0.0)
	var idle_height := _art_rect(rig).size.y
	_expect(idle_height > 95.0 and idle_height < 172.0, "%s: idle height %.1f" % [tag, idle_height])

	var lean := 0.0
	var top := 0.0
	var thigh_min := INF
	var thigh_max := -INF
	var head_min := INF
	var head_max := -INF
	var torso := rig.find_child("Torso", true, false) as Bone2D
	var thigh := rig.find_child("ThighNear", true, false) as Bone2D
	var head := rig.find_child("Head", true, false) as Bone2D
	for i in 16:
		rig.pose(&"move", i / 16.0)
		lean += torso.rotation / 16.0
		top += _art_rect(rig).position.y / 16.0
		thigh_min = minf(thigh_min, thigh.rotation)
		thigh_max = maxf(thigh_max, thigh.rotation)
		rig.pose(&"idle", i / 16.0)
		head_min = minf(head_min, head.rotation)
		head_max = maxf(head_max, head.rotation)
	_expect(head_max - head_min > 0.15, tag + ": head lolls in idle")

	rig.pose(&"attack", 0.0)
	var rest := _tip(rig, "ForearmNear")
	var high := rest
	var reach := rest
	var high_i := 0
	var reach_i := 0
	for i in 51:
		rig.pose(&"attack", i / 50.0)
		var hand := _tip(rig, "ForearmNear")
		if hand.y < high.y:
			high = hand
			high_i = i
		if hand.x > reach.x:
			reach = hand
			reach_i = i
	_expect(high.y < rest.y - 30.0, tag + ": claw winds up high")
	_expect(reach.x > rest.x + 12.0, tag + ": claw strikes forward")
	_expect(high_i < reach_i, tag + ": windup precedes strike")
	return {"lean": lean, "top": top, "stride": thigh_max - thigh_min}


func _check_setters(torso_regions: Dictionary) -> void:
	var fresh: Node2D = (load(RIG_SCRIPT) as GDScript).new()
	fresh.set("runner", true)
	fresh.set("variant", 2)
	root.add_child(fresh)
	fresh.set_process(false)
	fresh.call("pose", &"attack", 0.5)
	_expect(_torso_region(fresh) == torso_regions.get("runner2"), "script instance matches runner2")
	fresh.set("variant", 1)
	fresh.call("pose", &"move", 0.25)
	_expect(_torso_region(fresh) == torso_regions.get("runner1"), "variant change rebuilds rig")
	_expect(fresh.find_children("*", "Bone2D", true, false).size() == BONES.size(), "rebuild leaves one rig")
	fresh.free()


func _tag(rig) -> String:
	return "%s%d" % ["runner" if rig.runner else "walker", rig.variant]


func _torso_region(rig) -> Rect2:
	var sp := rig.find_child("TorsoArt", true, false) as Sprite2D
	return sp.region_rect if sp else Rect2()


func _to_rig(rig, world: Vector2) -> Vector2:
	var inv: Transform2D = rig.get_global_transform().affine_inverse()
	return inv * world


func _tip(rig, bone_name: String) -> Vector2:
	var bone := rig.find_child(bone_name, true, false) as Bone2D
	var local := Vector2.from_angle(bone.get_bone_angle()) * bone.get_length()
	return _to_rig(rig, bone.get_global_transform() * local)


func _art_rect(rig) -> Rect2:
	var out := Rect2()
	var first := true
	for sp: Sprite2D in rig.find_children("*", "Sprite2D", true, false):
		var r := sp.get_rect()
		var xf := sp.get_global_transform()
		for corner in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
			var q := _to_rig(rig, xf * corner)
			out = Rect2(q, Vector2.ZERO) if first else out.expand(q)
			first = false
	return out


func _signature(rig) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for bone: Bone2D in rig.find_children("*", "Bone2D", true, false):
		out.append(bone.rotation)
		out.append(bone.position.x)
		out.append(bone.position.y)
	var skeleton := rig.find_child("Skeleton", true, false) as Node2D
	out.append(skeleton.scale.x)
	return out


func _same(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if absf(a[i] - b[i]) > 0.001:
			return false
	return true


func _expect(ok: bool, what: String) -> void:
	if not ok:
		_failures.append(what)


func _finish() -> void:
	for failure in _failures:
		push_error("zombie_rigs: " + failure)
	print("zombie_rigs: %s" % ("ok" if _failures.is_empty() else "%d failures" % _failures.size()))
	quit(0 if _failures.is_empty() else 1)
