extends Node3D

# Developer-only visibility samples, never a production discovery/encounter.
# DebugHooks loads this file dynamically inside its existing fixture gate.
# Each sample contains only a mesh and label: no physics, loot or AI. Reset
# frees them with the fixture; relocating/reusing them cannot grant rewards.
# Labels are translated here (debug.probe.* keys) and redrawn on a language
# change; the requirement data itself stays technical.
const Options := preload("res://scripts/debug/debug_fixture_options.gd")
const IDENTITY_KEYS := {"any": "debug.probe.identity.any", "human": "debug.probe.identity.human",
	"mutated": "debug.probe.identity.mutated"}
var _labels: Array = []


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_relabel()


func _relabel() -> void:
	for entry: Array in _labels:
		var label: Variant = entry[0]
		if is_instance_valid(label):
			(label as Label3D).text = _label_text(int(entry[1]), String(entry[2]))


static func _label_text(rank: int, identity: String) -> String:
	var shown := LocText.translate(String(IDENTITY_KEYS[identity])) if IDENTITY_KEYS.has(identity) else identity
	return Options.text("debug.probe.label", [rank, shown])


func configure(insight: InsightState, mutations: MutationState) -> void:
	_labels.clear()
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var requirements := [[1, "any"], [2, "any"], [3, "any"], [2, "human"], [2, "mutated"]]
	for index in range(requirements.size()):
		var entry: Array = requirements[index]
		var gate := InsightVisibility.new()
		gate.name = "Probe%d" % index
		gate.required_rank = int(entry[0])
		gate.required_identity = String(entry[1])
		gate.position = Vector3((float(index) - 2.0) * 2.0, 0.0, 0.0)
		add_child(gate)
		gate.bind(insight, mutations)
		var mesh := MeshInstance3D.new()
		var shape := CylinderMesh.new()
		shape.top_radius = 0.25
		shape.bottom_radius = 0.4
		shape.height = 0.8
		mesh.mesh = shape
		mesh.position.y = 0.4
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.35, 0.75, 0.9)
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mesh.material_override = material
		gate.add_child(mesh)
		var label := Label3D.new()
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		label.text = _label_text(int(entry[0]), String(entry[1]))
		_labels.append([label, int(entry[0]), String(entry[1])])
		label.font_size = 32
		label.pixel_size = 0.008
		label.position.y = 1.4
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		gate.add_child(label)
