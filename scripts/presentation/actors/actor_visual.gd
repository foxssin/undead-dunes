@tool
class_name ActorVisual
extends Node3D

# ---------------------------------------------------------------------------
# ActorVisual: the OPTIONAL root script of a small, reusable actor visual
# scene (docs/ARCHITECTURE.md "Actor presentation"). A plain imported model
# (.glb / .gltf) works without it; this script only adds editor guidance:
#   - configuration warnings in the Scene dock: physics / gameplay nodes that
#     the runtime would REJECT (ActorVisualAudit), a missing AnimationPlayer /
#     AnimatedSprite3D, missing standard anchors and animation names
#   - a foot marker (editor only, never saved) at the actor's foot point
# It never reads an autoload, never needs a running game and is the ONLY
# script the runtime accepts inside a visual scene.
#
# CONVENTIONS (the ActorAppearance defaults; any other names can be set there)
#   origin            the actor's foot point (floor contact, between the feet);
#                     the actor's front is -Z
#   WeaponAnchor      Marker3D at the hands (weapon appearance, muzzle effects)
#   EffectAnchor      Marker3D at the body centre (hit and status effects)
#   OverheadAnchor    Marker3D above the head (markers, beacons)
#   animations        idle, move, windup, attack, recover, special, hit, death,
#                     status (AnimationPlayer) or the same names with
#                     _up/_down/_left/_right suffixes (AnimatedSprite3D)
# ---------------------------------------------------------------------------

const Audit := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
const STANDARD_ANCHORS: Array[NodePath] = [^"WeaponAnchor", ^"EffectAnchor", ^"OverheadAnchor"]
const EXPECTED_ANIMATIONS: Array[StringName] = [&"idle", &"move", &"attack", &"hit", &"death"]

# Animation names checked by the editor warnings (match the appearance).
@export var expected_animations: Array[StringName] = [&"idle", &"move", &"attack", &"hit", &"death"]
# Show the editor-only foot marker.
@export var show_foot_marker: bool = true:
	set(value):
		show_foot_marker = value
		_refresh_marker()

var _marker: MeshInstance3D = null


func _ready() -> void:
	if Engine.is_editor_hint():
		_refresh_marker()
		update_configuration_warnings()


func _get_configuration_warnings() -> PackedStringArray:
	return editor_warnings()


func editor_warnings() -> PackedStringArray:
	# Every problem the runtime would report for this visual, as text. Pure
	# reads of this subtree (callable outside the editor, e.g. by tests).
	var found := PackedStringArray()
	var report := Audit.audit_instance(self)
	for line: String in report["errors"]:
		found.append("REJECTED at runtime: " + line)
	found.append_array(report["warnings"] as PackedStringArray)
	for path in STANDARD_ANCHORS:
		if get_node_or_null(path) == null:
			found.append("missing anchor '%s': effects use the actor-space fallback height" % path)
	var names := available_animations()
	if not names.is_empty():
		for wanted in expected_animations:
			if not _has_animation(names, wanted):
				found.append("missing animation '%s': the binding falls back to idle / the code pose" % wanted)
	return found


func available_animations() -> PackedStringArray:
	# Animation names of the first AnimationPlayer and AnimatedSprite3D.
	var names := PackedStringArray()
	var pending: Array[Node] = [self]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node is AnimationPlayer:
			for animation_name in (node as AnimationPlayer).get_animation_list():
				names.append(String(animation_name))
		elif node is AnimatedSprite3D and (node as AnimatedSprite3D).sprite_frames != null:
			for animation_name in (node as AnimatedSprite3D).sprite_frames.get_animation_names():
				names.append(String(animation_name))
		if node != _marker:
			pending.append_array(node.get_children())
	return names


static func _has_animation(names: PackedStringArray, wanted: StringName) -> bool:
	var base := String(wanted)
	if names.has(base):
		return true
	for suffix in ["_down", "_up", "_left", "_right"]:
		if names.has(base + suffix):
			return true
	# The Gunslinger convention names the move cycle walk_<direction>.
	return wanted == &"move" and (names.has("walk_down") or names.has("walk"))


func _refresh_marker() -> void:
	# Editor-only helper geometry; internal child (never owned, never saved).
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if show_foot_marker and _marker == null:
		_marker = MeshInstance3D.new()
		_marker.name = "FootMarker"
		var cross := BoxMesh.new()
		cross.size = Vector3(0.6, 0.01, 0.06)
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(1.0, 0.85, 0.2)
		cross.material = material
		_marker.mesh = cross
		add_child(_marker, false, Node.INTERNAL_MODE_BACK)
	elif not show_foot_marker and _marker != null:
		_marker.queue_free()
		_marker = null
