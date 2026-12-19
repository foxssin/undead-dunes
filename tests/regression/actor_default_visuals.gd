extends SceneTree

# ---------------------------------------------------------------------------
# ACTOR DEFAULT VISUALS (docs/ARCHITECTURE.md "Actor presentation", stored
# original looks): every shipped profile exposes its ORIGINAL look as a real,
# saved, purely visual scene, the actor's runtime build shows exactly that
# art, the editor preview shows it (never a generic placeholder) and the
# custom replacement path stays separate. Nothing is written to disk.
#
#   stored    all 14 ActorAppearance profiles reference
#             res://scenes/actors/visuals/defaults/<id>_visual.tscn (a
#             standalone file, not the custom slot); the custom slot is empty
#             except for the Desert Reaper, whose visual_scene is its rig
#             (CUSTOM_RIGS); each original is visual-only
#             (ActorVisualAudit clean, Node3D root, no script) with the
#             expected mesh count and named parts; the 11 enemy originals are
#             byte-identical to the extracted baseline hierarchy (SHA-256)
#   parity    the shipped runtime path builds the same art: each enemy's
#             real build_presentation_preview() (out of tree, no _ready, the
#             render warm-up path) has the saved original's named parts at the
#             same paths and the same meshes (class, size), materials
#             (albedo, shading, transparency), visibility and transforms; the
#             player originals equal the player scene's stored capsule /
#             directional sprite and the character colours. The Gunslinger's
#             directional sprite is its LEGACY look: the shipped definition
#             defaults to the capsule (uses_scene_sprite off) and the sprite
#             is validated through an explicit opt-in (an in-memory duplicate
#             with uses_scene_sprite on; the shared resource is never written)
#   preview   ActorAppearancePreview for every shipped definition instances
#             the saved original itself (scene_file_path, mesh count) with a
#             translucent collision proxy only; a shipped custom body (the
#             Desert Reaper rig) previews through the binding, and its saved
#             original through an explicit fixture (the profile duplicated
#             without its custom slot); a profile without an original keeps
#             the solid fallback proxy; children stay unowned
#   swap      the original is never a custom body (no binding); every saved
#             original binds cleanly as a custom visual_scene (the duplicate
#             workflow) without writing its shared materials; a custom
#             visual_scene always wins over the original; the shipped Desert
#             Reaper rig (Sprite3D showing a SubViewport Skeleton2D, plus
#             WeaponAnchor) binds cleanly and wins over its stored original
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails as
# "FAIL: SECTION INCOMPLETE". Every minimum equals the section's full,
# unconditional check count.
# Summary: "ACTOR DEFAULT VISUALS checks=N failures=M sections=K/4"; exit 1 on
# any failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/actor_default_visuals.gd
# ---------------------------------------------------------------------------

const Audit := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
const Binding := preload("res://scripts/presentation/actors/actor_visual_binding.gd")
const PREVIEW_PATH := "res://scripts/presentation/actors/actor_appearance_preview.gd"
const DEFAULTS_DIR := "res://scenes/actors/visuals/defaults/"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const FRAMES := "res://assets/sprites/gunslinger/preview_frames.tres"
const MODEL_TEMPLATE := "res://scenes/actors/visuals/templates/imported_model_visual.tscn"
const CHARACTERS := ["gunslinger", "desert_reaper", "scattergunner"]
const ENEMIES := ["walker", "runner", "tank", "bloated", "jackal", "scarab", "carrion_vulture", "burrowing_scorpion",
	"dune_abomination", "gravebound_pursuer", "thirsting_saint"]
# MeshInstance3D count of every saved original (the extracted hierarchy).
const MESH_COUNTS := {"walker": 1, "runner": 1, "tank": 1, "bloated": 7, "jackal": 14, "scarab": 2,
	"carrion_vulture": 22, "burrowing_scorpion": 32, "dune_abomination": 23, "gravebound_pursuer": 22,
	"thirsting_saint": 16, "gunslinger": 1, "desert_reaper": 1, "scattergunner": 1}
# Named parts the actor scripts create and animate (paths below the root).
const NAMED_PARTS := {
	"walker": ["MeshInstance3D"],
	"runner": ["MeshInstance3D"],
	"tank": ["MeshInstance3D"],
	"bloated": ["MeshInstance3D", "MeshInstance3D/Belly"],
	"jackal": ["MeshInstance3D", "CanineBody"],
	"scarab": ["MeshInstance3D", "ScarabBody"],
	"carrion_vulture": ["MeshInstance3D", "VultureBody", "VultureBody/Head", "VultureBody/WingLeft", "VultureBody/WingRight"],
	"burrowing_scorpion": ["MeshInstance3D", "ScorpionBody", "ScorpionBody/Tail", "ScorpionBody/Claw"],
	"dune_abomination": ["MeshInstance3D", "AbominationBody"],
	"gravebound_pursuer": ["MeshInstance3D", "PursuerBody", "PursuerBody/BladePivot", "PursuerBody/BladePivot/GraveBlade"],
	"thirsting_saint": ["MeshInstance3D", "SaintBody"],
	"gunslinger": ["MeshInstance3D", "AnimatedSprite3D"],
	"desert_reaper": ["MeshInstance3D"],
	"scattergunner": ["MeshInstance3D"],
}
# SHA-256 of the extracted baseline originals (input/Extracted-Default-Visuals.json).
const SOURCE_SHA256 := {
	"bloated": "7608166e69cf030c6f66c2aa36a35a6396b8c4c39d5dd7584e125064041d1bf0",
	"burrowing_scorpion": "f2842f299cf12ab663d5670b7712f3edcbd171100edd5ed9e3664a0d2bb137c2",
	"carrion_vulture": "0f80a030e03a2221edbab97d7297b6b4054cef889f34213d8dd1ddc62fcbb20e",
	"dune_abomination": "cd50c9fd4dd39b00b04467d3874ae5981bb97a063e4e93161e8a6883549a97e7",
	"gravebound_pursuer": "6987f9afef4214804141a5fc2233d73628e771d3c6293c696ff043069aa3ad3c",
	"jackal": "6b5d7681147812f25cfc94bd9d2b589ad9776ff69a0fdbe47c28d3d8dc4d0e1f",
	"runner": "a073646545e8a3b9bbd6b383d63d18f2e139fd1ccb9c91a006184cdbbc001873",
	"scarab": "05686f8c23bf0c774efbe8b1e52ecffae4bd68228b5aa03a447c3290ec872ce3",
	"tank": "c8944c5a44931d39d96f811862f879e8a8bd53ac865e9d3ee9afd4c2d680a600",
	"thirsting_saint": "b593502087baa88b2002d0b010bd12d38f6988ce4b89467811ce3ff19267b9d9",
	"walker": "600bc599800078213c58409be4aacbd4c9d042c2676cd2ad2c371c6833a18b4d",
}
const REAPER_MOTION := "res://scenes/actors/visuals/desert_reaper_motion.tscn"
# Shipped profiles whose custom visual_scene slot is filled (id -> scene path).
# Their default_visual (the stored original) is unchanged.
const CUSTOM_RIGS := {
	"thirsting_saint": "res://scenes/actors/visuals/thirsting_saint_motion.tscn",
	"gravebound_pursuer": "res://scenes/actors/visuals/gravebound_pursuer_motion.tscn",
	"dune_abomination": "res://scenes/actors/visuals/dune_abomination_motion.tscn",
	"jackal": "res://scenes/actors/visuals/jackal_motion.tscn",
	"carrion_vulture": "res://scenes/actors/visuals/carrion_vulture_motion.tscn",
	"scarab": "res://scenes/actors/visuals/scarab_motion.tscn",
	"burrowing_scorpion": "res://scenes/actors/visuals/burrowing_scorpion_motion.tscn",
	"tank": "res://scenes/actors/visuals/tank_motion.tscn",
	"bloated": "res://scenes/actors/visuals/bloated_motion.tscn", "gunslinger": "res://scenes/actors/visuals/gunslinger_motion.tscn", "desert_reaper": REAPER_MOTION, "scattergunner": "res://scenes/actors/visuals/scattergunner_motion.tscn"}
const TOLERANCE := 0.002
const SECTION_MINIMUMS := {"stored": 53, "parity": 37, "preview": 31, "swap": 18}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	for entry: Array in [["stored", _test_stored], ["parity", _test_parity], ["preview", _test_preview],
			["swap", _test_swap]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
	print("ACTOR DEFAULT VISUALS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func all_ids() -> Array[String]:
	var ids: Array[String] = []
	for id: String in CHARACTERS:
		ids.append(id)
	for id: String in ENEMIES:
		ids.append(id)
	return ids


func definition_of(id: String) -> Resource:
	if CHARACTERS.has(id):
		return load("res://data/characters/%s.tres" % id)
	return load("res://data/enemies/%s.tres" % id)


func appearance_of(id: String) -> ActorAppearance:
	var definition := definition_of(id)
	return definition.get(&"appearance") as ActorAppearance if definition != null else null


func original_path(id: String) -> String:
	return DEFAULTS_DIR + "%s_visual.tscn" % id


static func joined(lines: PackedStringArray) -> String:
	# Report lines as ONE text for substring checks (typed join; String() has
	# no PackedStringArray constructor).
	return "\n".join(lines)


static func mesh_nodes(top: Node) -> Array[MeshInstance3D]:
	# Every MeshInstance3D of `top`'s subtree, `top` included.
	var found: Array[MeshInstance3D] = []
	var pending: Array[Node] = [top]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children())
		if node is MeshInstance3D:
			found.append(node as MeshInstance3D)
	return found


static func active_material(node: MeshInstance3D) -> Material:
	# The material the node draws its first surface with (override first).
	if node.material_override != null:
		return node.material_override
	if node.mesh == null or node.mesh.get_surface_count() == 0:
		return null
	var surface := node.get_surface_override_material(0)
	return surface if surface != null else node.mesh.surface_get_material(0)


static func describe_mesh(node: MeshInstance3D, base: Node) -> Dictionary:
	# Mesh class / bounds, drawn material, own + ancestor visibility and the
	# transform relative to `base` (works outside any tree).
	var transform := Transform3D.IDENTITY
	var shown := true
	var current: Node = node
	while current != null and current != base:
		if current is Node3D:
			transform = (current as Node3D).transform * transform
			shown = shown and (current as Node3D).visible
		current = current.get_parent()
	var material := active_material(node)
	var albedo := Color(0.0, 0.0, 0.0, 0.0)
	var shading := -1
	var transparency := -1
	if material is BaseMaterial3D:
		albedo = (material as BaseMaterial3D).albedo_color
		shading = int((material as BaseMaterial3D).shading_mode)
		transparency = int((material as BaseMaterial3D).transparency)
	return {"name": String(node.name), "class": node.mesh.get_class() if node.mesh != null else "",
		"aabb": node.mesh.get_aabb() if node.mesh != null else AABB(), "transform": transform, "visible": shown,
		"material": material.get_class() if material != null else "", "albedo": albedo, "shading": shading,
		"transparency": transparency}


static func near(a: float, b: float) -> bool:
	return absf(a - b) <= TOLERANCE


static func vector_near(a: Vector3, b: Vector3) -> bool:
	return near(a.x, b.x) and near(a.y, b.y) and near(a.z, b.z)


static func transform_near(a: Transform3D, b: Transform3D) -> bool:
	return vector_near(a.origin, b.origin) and vector_near(a.basis.x, b.basis.x) and vector_near(a.basis.y, b.basis.y) \
		and vector_near(a.basis.z, b.basis.z)


static func records_match(a: Dictionary, b: Dictionary) -> bool:
	var box_a: AABB = a["aabb"]
	var box_b: AABB = b["aabb"]
	var color_a: Color = a["albedo"]
	var color_b: Color = b["albedo"]
	return String(a["class"]) == String(b["class"]) and vector_near(box_a.position, box_b.position) \
		and vector_near(box_a.size, box_b.size) and transform_near(a["transform"], b["transform"]) \
		and bool(a["visible"]) == bool(b["visible"]) and String(a["material"]) == String(b["material"]) \
		and near(color_a.r, color_b.r) and near(color_a.g, color_b.g) and near(color_a.b, color_b.b) \
		and near(color_a.a, color_b.a) and int(a["shading"]) == int(b["shading"]) \
		and int(a["transparency"]) == int(b["transparency"])


static func unmatched(saved: Array[Dictionary], built: Array[Dictionary]) -> PackedStringArray:
	# Every saved mesh record must match exactly one built record (and the
	# counts must agree); the names of the unmatched records are returned.
	var missing := PackedStringArray()
	var used: Array[bool] = []
	used.resize(built.size())
	used.fill(false)
	for record in saved:
		var hit := -1
		for index in range(built.size()):
			if not used[index] and records_match(record, built[index]):
				hit = index
				break
		if hit < 0:
			missing.append("saved %s (%s)" % [record["name"], record["class"]])
		else:
			used[hit] = true
	for index in range(built.size()):
		if not used[index]:
			missing.append("built %s (%s)" % [built[index]["name"], built[index]["class"]])
	return missing


static func subtree_records(visual_root: Node, top_names: PackedStringArray) -> Array[Dictionary]:
	# Mesh records of the named top-level children of `visual_root`, relative to it.
	var records: Array[Dictionary] = []
	for top_name in top_names:
		var top := visual_root.get_node_or_null(NodePath(top_name))
		if top == null:
			continue
		for node in mesh_nodes(top):
			records.append(describe_mesh(node, visual_root))
	return records


static func named_paths(visual_root: Node) -> PackedStringArray:
	# Paths of every explicitly named node below `visual_root` (generated names of
	# unnamed code-built parts start with "_" in the saved scene).
	var paths := PackedStringArray()
	var pending: Array[Node] = []
	pending.append_array(visual_root.get_children())
	while not pending.is_empty():
		var node: Node = pending.pop_front()
		if not String(node.name).begins_with("_"):
			paths.append(String(visual_root.get_path_to(node)))
		pending.append_array(node.get_children())
	return paths


static func frames_signature(frames: SpriteFrames) -> String:
	# Animation names, loop, speed, frame durations and atlas regions / sheets.
	if frames == null:
		return "none"
	var names: Array[String] = []
	for animation_name in frames.get_animation_names():
		names.append(String(animation_name))
	names.sort()
	var parts := PackedStringArray()
	for animation_name in names:
		parts.append("%s loop=%s speed=%.3f" % [animation_name, frames.get_animation_loop(animation_name),
			frames.get_animation_speed(animation_name)])
		for index in range(frames.get_frame_count(animation_name)):
			var texture := frames.get_frame_texture(animation_name, index)
			var region := "?"
			if texture is AtlasTexture:
				var atlas := texture as AtlasTexture
				region = "%s %s" % [atlas.atlas.resource_path if atlas.atlas != null else "", atlas.region]
			parts.append("  %d %.3f %s" % [index, frames.get_frame_duration(animation_name, index), region])
	return "\n".join(parts)


# --------------------------------------------------------------- stored --

func _test_stored() -> void:
	for id: String in all_ids():
		var look := appearance_of(id)
		var packed: PackedScene = look.default_visual if look != null else null
		# The custom slot: empty (built-in body) or the shipped rig (CUSTOM_RIGS);
		# never the original itself.
		var slot_ok := false
		if look != null:
			if CUSTOM_RIGS.has(id):
				slot_ok = look.visual_scene != null and look.visual_scene.resource_path == String(CUSTOM_RIGS[id]) \
					and look.uses_custom_body()
			else:
				slot_ok = look.visual_scene == null and not look.uses_custom_body()
		check(packed != null and packed.resource_path == original_path(id) and not packed.resource_path.contains("::")
			and ResourceLoader.exists(original_path(id)) and slot_ok and look.sprite_frames == null
			and look.has_default_visual(),
			"%s: the profile exposes its saved original %s (not a custom input; custom slot %s)"
			% [id, original_path(id), String(CUSTOM_RIGS.get(id, "empty"))])
		var instance: Node = packed.instantiate() if packed != null and packed.can_instantiate() else null
		var report := Audit.audit_instance(instance)
		check(instance is Node3D and instance.get_script() == null and (report["errors"] as PackedStringArray).is_empty(),
			"%s: the original is a visual-only scene (%s)" % [id, joined(report["errors"] as PackedStringArray)])
		var parts_ok := instance != null and mesh_nodes(instance).size() == int(MESH_COUNTS[id])
		if instance != null:
			for path: String in NAMED_PARTS[id]:
				parts_ok = parts_ok and instance.get_node_or_null(NodePath(path)) != null
		if id == "gunslinger" and instance != null:
			var sprite := instance.get_node_or_null("AnimatedSprite3D") as AnimatedSprite3D
			parts_ok = parts_ok and sprite != null and sprite.visible and sprite.sprite_frames == load(FRAMES) \
				and not (instance.get_node("MeshInstance3D") as Node3D).visible
		check(parts_ok, "%s: %d meshes and the named parts %s" % [id, int(MESH_COUNTS[id]), str(NAMED_PARTS[id])])
		if instance != null:
			instance.free()
	for id: String in ENEMIES:
		var digest := FileAccess.get_sha256(original_path(id))
		check(digest == String(SOURCE_SHA256[id]),
			"%s: the original is byte-identical to the extracted baseline hierarchy (%s)" % [id, digest])


# --------------------------------------------------------------- parity --

func _test_parity() -> void:
	for id: String in ENEMIES:
		var definition := definition_of(id) as EnemyDefinition
		if CUSTOM_RIGS.has(id):
			# Exercise the saved fallback independently of the shipped motion scene.
			definition = definition.duplicate()
			definition.appearance = definition.appearance.duplicate()
			definition.appearance.visual_scene = null
		var scene: PackedScene = definition.scene if definition.scene != null else load(ENEMY_SCENE) as PackedScene
		var shell: Node = scene.instantiate()
		shell.set(&"definition", definition)
		var built := bool(shell.call(&"build_presentation_preview")) and not shell.is_inside_tree()
		check(built, "%s: the shipped runtime build runs out of the tree (render warm-up path)" % id)
		var original: Node = definition.appearance.default_visual.instantiate()
		var named := named_paths(original)
		var names_ok := not named.is_empty()
		for path in named:
			var saved_node := original.get_node(NodePath(path))
			var runtime_node := shell.get_node_or_null(NodePath(path))
			names_ok = names_ok and runtime_node != null and runtime_node.get_class() == saved_node.get_class()
		check(names_ok, "%s: the runtime build has every named part of the original at the same path (%s)"
			% [id, ", ".join(named)])
		var top_names := PackedStringArray()
		for child in original.get_children():
			top_names.append(String(child.name))
		var saved_records := subtree_records(original, top_names)
		var built_records := subtree_records(shell, top_names)
		var missing := unmatched(saved_records, built_records)
		check(saved_records.size() == int(MESH_COUNTS[id]) and missing.is_empty(),
			"%s: the runtime build draws exactly the original's meshes, materials and transforms (%d saved, %d built; %s)"
			% [id, saved_records.size(), built_records.size(), "; ".join(missing)])
		original.free()
		shell.free()
	# Players: the originals reuse the player scene's stored capsule / sprite.
	var player: Node = (load(PLAYER_SCENE) as PackedScene).instantiate()
	var stored_capsule := player.get_node("MeshInstance3D") as MeshInstance3D
	var stored_sprite := player.get_node("AnimatedSprite3D") as AnimatedSprite3D
	var stored_mesh := stored_capsule.mesh as CapsuleMesh
	for id: String in ["desert_reaper", "scattergunner"]:
		var character := definition_of(id) as CharacterDefinition
		var original: Node = character.appearance.default_visual.instantiate()
		var capsule := original.get_node("MeshInstance3D") as MeshInstance3D
		var mesh := capsule.mesh as CapsuleMesh
		var material := capsule.material_override as StandardMaterial3D
		check(mesh != null and near(mesh.radius, stored_mesh.radius) and near(mesh.height, stored_mesh.height)
			and transform_near(capsule.transform, stored_capsule.transform) and capsule.visible and material != null
			and material.albedo_color.is_equal_approx(character.body_color),
			"%s: the original is the player scene's capsule in the character colour" % id)
		original.free()
	var gunslinger := definition_of("gunslinger") as CharacterDefinition
	# LEGACY SPRITE (explicit local opt-in): the stored original is the legacy
	# directional sprite; the shipped definition no longer selects it, so the
	# opt-in is an in-memory duplicate (the shared resource is never written).
	var legacy := gunslinger.duplicate() as CharacterDefinition
	legacy.appearance = gunslinger.appearance.duplicate() as ActorAppearance
	legacy.appearance.visual_scene = null
	legacy.uses_scene_sprite = true
	var gun_original: Node = gunslinger.appearance.default_visual.instantiate()
	var sprite := gun_original.get_node("AnimatedSprite3D") as AnimatedSprite3D
	var hidden_capsule := gun_original.get_node("MeshInstance3D") as MeshInstance3D
	var hidden_mesh := hidden_capsule.mesh as CapsuleMesh
	check(sprite != null and near(sprite.pixel_size, stored_sprite.pixel_size) and sprite.billboard == stored_sprite.billboard
		and sprite.texture_filter == stored_sprite.texture_filter and transform_near(sprite.transform, stored_sprite.transform)
		and frames_signature(sprite.sprite_frames) == frames_signature(stored_sprite.sprite_frames)
		and hidden_mesh != null and near(hidden_mesh.radius, stored_mesh.radius) and not hidden_capsule.visible
		and legacy.uses_sprite_art() and legacy.effective_sprite_frames() == null,
		"gunslinger: the original is the player scene's directional sprite with the extracted SpriteFrames (legacy look, selected by an explicit opt-in)")
	check(not gunslinger.uses_scene_sprite and not gunslinger.uses_sprite_art() and gunslinger.effective_sprite_frames() == null
		and gunslinger.uses_custom_visual() and stored_capsule.mesh is CapsuleMesh
		and frames_signature(stored_sprite.sprite_frames) == frames_signature(load(FRAMES) as SpriteFrames),
		"gunslinger: the shipped default uses the Gunslinger rig; the legacy frames stay in the player scene for opt-in")
	gun_original.free()
	player.free()


# -------------------------------------------------------------- preview --

func _test_preview() -> void:
	var preview_script := load(PREVIEW_PATH) as GDScript
	var preview: Node3D = preview_script.new()
	for id: String in all_ids():
		var look := appearance_of(id)
		var original_look: ActorAppearance = null
		if CUSTOM_RIGS.has(id):
			# The shipped custom body previews through the binding (the custom
			# visual_scene wins over the original).
			preview.set(&"appearance", null)
			preview.set(&"definition", definition_of(id))
			var rig_shown := bool(preview.call(&"build_preview"))
			var rig_binding: Object = preview.get(&"binding")
			var rig_model: Node = rig_binding.get(&"model") as Node if rig_binding != null else null
			check(rig_shown and rig_model != null and rig_model.scene_file_path == String(CUSTOM_RIGS[id])
				and preview.get(&"default_instance") == null and (preview.get(&"problems") as PackedStringArray).is_empty(),
				"%s: the preview shows the shipped custom rig %s through the binding" % [id, String(CUSTOM_RIGS[id])])
			# Explicit fixture: the same profile without its custom slot previews
			# the saved original (in-memory duplicate; the shipped profile is unchanged).
			original_look = look.duplicate() as ActorAppearance
			original_look.visual_scene = null
			original_look.sprite_frames = null
		preview.set(&"appearance", original_look)
		preview.set(&"definition", definition_of(id))
		var custom := bool(preview.call(&"build_preview"))
		var shown := preview.get(&"default_instance") as Node3D
		check(not custom and shown != null and shown.get_parent() == preview
			and shown.scene_file_path == look.default_visual.resource_path
			and mesh_nodes(shown).size() == int(MESH_COUNTS[id]),
			"%s: the preview shows the saved original itself (%s)" % [id, original_path(id)])
		var proxy := preview.get(&"proxy") as MeshInstance3D
		var proxy_material: StandardMaterial3D = null
		if proxy != null and proxy.mesh != null:
			proxy_material = proxy.mesh.surface_get_material(0) as StandardMaterial3D
		check(proxy_material != null and proxy_material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
			and joined(preview.get(&"notes") as PackedStringArray).contains(original_path(id))
			and (preview.get(&"problems") as PackedStringArray).is_empty(),
			"%s: only a translucent collision proxy accompanies the real art (no generic placeholder body)" % id)
	var owned := 0
	for child in preview.get_children():
		if child.owner != null:
			owned += 1
	check(owned == 0, "preview children are unowned (never saved into the preview scene)")
	var bare := ActorAppearance.new()
	preview.set(&"definition", null)
	preview.set(&"appearance", bare)
	preview.call(&"build_preview")
	var fallback := preview.get(&"proxy") as MeshInstance3D
	var fallback_material: StandardMaterial3D = null
	if fallback != null and fallback.mesh != null:
		fallback_material = fallback.mesh.surface_get_material(0) as StandardMaterial3D
	check(preview.get(&"default_instance") == null and fallback_material != null
		and fallback_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED,
		"a profile without a stored original keeps the solid fallback proxy")
	preview.free()


# ----------------------------------------------------------------- swap --

func _test_swap() -> void:
	var walker_look := appearance_of("walker")
	var actor := Node3D.new()
	var refused := Binding.new()
	check(not refused.bind(actor, walker_look) and actor.get_child_count() == 0
		and joined(refused.problems).contains("built-in"),
		"the stored original alone is no custom body: no binding, the built-in body stays")
	for id: String in all_ids():
		var look := ActorAppearance.new()
		look.visual_scene = appearance_of(id).default_visual
		var binding := Binding.new()
		var bound := binding.bind(actor, look)
		var model: Node = binding.model if bound else null
		check(bound and binding.problems.is_empty() and model != null
			and mesh_nodes(model).size() == int(MESH_COUNTS[id])
			and model.find_children("*", "CollisionObject3D", true, false).is_empty(),
			"%s: the saved original binds cleanly as a custom visual_scene (duplicate workflow)" % id)
		binding.release()
	var both := ActorAppearance.new()
	both.default_visual = walker_look.default_visual
	both.visual_scene = load(MODEL_TEMPLATE) as PackedScene
	var custom := Binding.new()
	check(custom.bind(actor, both) and custom.model != null
		and custom.model.scene_file_path == MODEL_TEMPLATE and custom.animation_player != null,
		"a custom visual_scene always wins over the original (separate custom animation path)")
	custom.release()
	# The Reaper keeps an independently animated waist and feet on one atlas.
	var reaper_look := appearance_of("desert_reaper")
	var rig := Binding.new()
	var rig_ok := rig.bind(actor, reaper_look) and rig.problems.is_empty() and rig.model != null \
		and rig.model.scene_file_path == REAPER_MOTION and reaper_look.default_visual != null \
		and reaper_look.default_visual.resource_path == original_path("desert_reaper") \
		and rig.anchor_node(&"weapon") != null \
		and rig.model.find_children("*", "CollisionObject3D", true, false).is_empty()
	var split := false
	if rig_ok:
		var upper := rig.model.get_node_or_null("Upper") as Sprite3D
		var lower := rig.model.get_node_or_null("Lower") as Sprite3D
		split = upper != null and lower != null and upper.texture == lower.texture \
			and upper.texture == preload("res://assets/sprites/reaper/motion.png") \
			and upper.region_enabled and lower.region_enabled and upper.pixel_size == lower.pixel_size \
			and rig.model.find_children("*", "SubViewport", true, false).is_empty()
	check(rig_ok and split, "desert_reaper: two sheet regions and WeaponAnchor replace the original")
	rig.release()
	var jackal := ActorAppearance.new()
	jackal.visual_scene = appearance_of("jackal").default_visual
	var status := Binding.new()
	var status_bound := status.bind(actor, jackal)
	var materials: Array[Material] = []
	var colors: Array[Color] = []
	if status_bound:
		for node in mesh_nodes(status.model):
			var material := active_material(node)
			if material is BaseMaterial3D and not materials.has(material):
				materials.append(material)
				colors.append((material as BaseMaterial3D).albedo_color)
	status.apply_status(true, Color.WHITE, 4.0)
	status.apply_status(false, Color.WHITE, 0.0)
	var untouched := status_bound and not materials.is_empty()
	for index in range(materials.size()):
		var base := materials[index] as BaseMaterial3D
		untouched = untouched and base.albedo_color == colors[index] and not base.emission_enabled
	check(untouched, "status and hit flash on a bound original never write its shared materials")
	status.release()
	actor.free()
