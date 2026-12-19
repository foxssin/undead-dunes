@tool
extends RefCounted

# ---------------------------------------------------------------------------
# ActorVisualAudit: the ONE validation of a replaceable actor visual
# (docs/ARCHITECTURE.md "Actor presentation"). Static, preloaded, no autoload,
# no tree: the runtime binding, the editor preview / configuration warnings
# and the tests share it.
#
# A visual scene is PURELY VISUAL. It is REJECTED (error) when any node is:
#   - a physics or gameplay body / area / shape: CollisionObject3D (every
#     StaticBody3D, CharacterBody3D, RigidBody3D, AnimatableBody3D, Area3D,
#     PhysicalBone3D, VehicleBody3D), CollisionShape3D, CollisionPolygon3D,
#     Joint3D, SoftBody3D, RayCast3D, ShapeCast3D, SpringArm3D,
#     VehicleWheel3D
#   - navigation, camera, audio or timer logic: NavigationAgent3D,
#     NavigationRegion3D, NavigationObstacle3D, NavigationLink3D, Camera3D,
#     AudioStreamPlayer / 2D / 3D, AudioListener3D, Timer
#   - a node with a persistent group (gameplay code finds actors by group)
#   - a node with a script other than ActorVisual (or a script extending it)
# so replacing art can never add collision, sounds, cameras or behaviour.
# Imported models: disable "physics" / collision generation in the import
# settings (or drop the -col / -colonly suffixes) before using them.
#
# Warnings (the visual is still used, with a safe fallback):
#   - no AnimationPlayer / AnimatedSprite3D or scripted combat sprites
#   - an AnimatedSprite3D without frames
#   - missing anchors or animation names (checked by the binding / preview
#     against the ActorAppearance names)
# ---------------------------------------------------------------------------

const ACTOR_VISUAL_SCRIPT_PATH := "res://scripts/presentation/actors/actor_visual.gd"
# Bound on the scanned nodes (a pathological scene is rejected, not hung on).
const MAX_NODES := 4096

const REJECTED_CLASSES: Array[StringName] = [
	&"CollisionObject3D", &"CollisionShape3D", &"CollisionPolygon3D", &"Joint3D", &"SoftBody3D", &"RayCast3D",
	&"ShapeCast3D", &"SpringArm3D", &"VehicleWheel3D", &"NavigationAgent3D", &"NavigationRegion3D",
	&"NavigationObstacle3D", &"NavigationLink3D", &"Camera3D", &"AudioStreamPlayer", &"AudioStreamPlayer2D",
	&"AudioStreamPlayer3D", &"AudioListener3D", &"Timer", &"CollisionObject2D", &"CollisionShape2D",
]


static func rejected_class_of(node: Node) -> StringName:
	# The first REJECTED_CLASSES entry this node is (or extends), else &"".
	if node == null:
		return &""
	for name_value in REJECTED_CLASSES:
		if node.is_class(String(name_value)):
			return name_value
	return &""


static func is_visual_script(candidate: Script) -> bool:
	# ActorVisual itself or a script that extends it (bounded walk).
	var current := candidate
	var depth := 0
	while current != null and depth < 16:
		if current.resource_path == ACTOR_VISUAL_SCRIPT_PATH:
			return true
		current = current.get_base_script()
		depth += 1
	return false


static func audit_instance(root: Node) -> Dictionary:
	# {"errors": PackedStringArray, "warnings": PackedStringArray, "nodes": int,
	#  "animation_players": int, "animated_sprites": int, "sprites": int,
	#  "geometry": int}. Reads the instance only (no signal, no callback).
	var errors := PackedStringArray()
	var warnings := PackedStringArray()
	var result := {"errors": errors, "warnings": warnings, "nodes": 0, "animation_players": 0, "animated_sprites": 0,
		"sprites": 0, "geometry": 0}
	if root == null:
		errors.append("the visual scene produced no node")
		return result
	if not root is Node3D:
		errors.append("the visual scene root '%s' is a %s; a Node3D root is required" % [root.name, root.get_class()])
	var pending: Array[Node] = [root]
	var count := 0
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		count += 1
		if count > MAX_NODES:
			errors.append("the visual scene has more than %d nodes" % MAX_NODES)
			break
		var path := _label(root, node)
		var rejected := rejected_class_of(node)
		if rejected != &"":
			errors.append("'%s' is a %s (%s): physics, navigation, camera, audio and timer nodes are not allowed in a visual scene"
				% [path, node.get_class(), rejected])
		for group: StringName in node.get_groups():
			if not String(group).begins_with("_"):
				errors.append("'%s' is in the group '%s': visual scenes must not join groups" % [path, group])
		var attached := node.get_script() as Script
		if attached != null and not is_visual_script(attached):
			errors.append("'%s' has the script '%s': only ActorVisual scripts are allowed in a visual scene"
				% [path, attached.resource_path])
		if node is AnimationPlayer:
			result["animation_players"] = int(result["animation_players"]) + 1
		if node is AnimatedSprite3D:
			result["animated_sprites"] = int(result["animated_sprites"]) + 1
			if (node as AnimatedSprite3D).sprite_frames == null:
				warnings.append("'%s' has no SpriteFrames (assign them here or in the appearance)" % path)
		elif node is SpriteBase3D:
			result["sprites"] = int(result["sprites"]) + 1
		elif node is GeometryInstance3D:
			result["geometry"] = int(result["geometry"]) + 1
		pending.append_array(node.get_children(true))
	result["nodes"] = count
	if int(result["animation_players"]) == 0 and int(result["animated_sprites"]) == 0 \
			and not (int(result["sprites"]) > 0 and root.has_method(&"set_combat_motion")):
		warnings.append("no AnimationPlayer or AnimatedSprite3D: the visual is static (code poses only)")
	if int(result["geometry"]) + int(result["sprites"]) + int(result["animated_sprites"]) == 0:
		warnings.append("the visual scene has no mesh or sprite to draw")
	return result


static func audit_scene(packed: PackedScene) -> Dictionary:
	# Instances the scene OUTSIDE any tree (no _ready, no _enter_tree), audits
	# it and frees it again.
	if packed == null or not packed.can_instantiate():
		return {"errors": PackedStringArray(["no instantiable visual scene"]), "warnings": PackedStringArray(),
			"nodes": 0}
	var instance := packed.instantiate()
	var result := audit_instance(instance)
	if instance != null:
		instance.free()
	return result


static func _label(root: Node, node: Node) -> String:
	if node == root:
		return String(root.name)
	return "%s/%s" % [root.name, root.get_path_to(node)] if root.is_ancestor_of(node) else String(node.name)
