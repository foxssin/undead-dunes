extends SceneTree
# Source-tree audit. Also checks the UI and authoring scenes, which can
# legitimately be the sole consumers of a source rig or preview texture.
var files: PackedStringArray = []
var references := {}
var failures := 0
var sheets: PackedStringArray = []
var region_count := 0

func collect(folder: String) -> void:
	for name in DirAccess.get_directories_at(folder):
		collect(folder.path_join(name))
	for name in DirAccess.get_files_at(folder):
		var path := folder.path_join(name)
		if name.ends_with(".png"):
			files.append(path)
		elif name.get_extension() in ["gd","tscn","tres","json","gdshader"]:
			var source := FileAccess.get_file_as_string(path)
			if name.ends_with(".tres") and (source.contains("presentation/ultimate_sheet.gd") or source.contains("presentation/named_sheet.gd")):
				sheets.append(path)
			var start := 0
			while true:
				var pos := source.find("res://assets/",start)
				if pos == -1:
					break
				start = pos + 13
				var line := source.substr(pos, 240).get_slice("\n",0)
				var end := line.find(".png")
				if end >= 0:
					references[line.left(end+4)] = path

func check_sheet(path: String) -> void:
	var sheet := load(path)
	var cells: Dictionary = sheet.get("regions")
	var reference: Texture2D = null
	var numbered := sheet.get("pivots") is Dictionary
	if cells.is_empty() or (numbered and cells.size() != sheet.pivots.size()):
		failures += 1
	for key: Variant in cells:
		var frame := cells[key] as AtlasTexture
		if frame == null or frame.atlas == null:
			failures += 1
			continue
		if reference == null:
			reference = frame.atlas
		var bounds := Rect2(Vector2.ZERO, reference.get_size())
		if frame.atlas != reference or not frame.region.has_area() or not bounds.encloses(frame.region) \
				or frame.region != Rect2(Rect2i(frame.region)) or not frame.filter_clip \
				or (numbered and (not sheet.pivots.has(key) or not sheet.pivots[key].is_finite())):
			printerr("Invalid frame ",path," ",key)
			failures += 1
		region_count += 1

func check_sprites(node: Node, source: String, parent_basis := Basis.IDENTITY) -> int:
	var basis: Basis = parent_basis
	if node is Node3D:
		basis *= node.transform.basis
	var count := 0
	if node is Sprite3D:
		var step: Vector2 = Vector2(basis.x.length(), basis.y.length()) * node.pixel_size
		if not step.is_equal_approx(Vector2.ONE * WorldPixel.SIZE) \
				or node.texture_filter != BaseMaterial3D.TEXTURE_FILTER_NEAREST:
			printerr("Unexpected world pixel size or filter in ", source, " / ", node.name, " ", step)
			failures += 1
		count += 1
	for child in node.get_children():
		count += check_sprites(child, source, basis)
	return count


func check_world_scale() -> void:
	if WorldPixel.PIXELS_PER_METRE != 20:
		printerr("Review authoring grid and baked atlas sizes")
		failures += 1
	for name in ["cactus", "field_rock"]:
		var prop: Node = load("res://scenes/environment/" + name + ".tscn").instantiate()
		if check_sprites(prop, name) == 0:
			failures += 1
		prop.free()
	for art in [preload("res://scripts/presentation/actors/sidearm_art.gd"),
			preload("res://scripts/presentation/actors/shotgun_art.gd"),
			preload("res://scripts/presentation/actors/scythe_art.gd")]:
		if not is_equal_approx(art.PIXEL_SIZE, WorldPixel.SIZE):
			printerr("Unexpected weapon scale ", art.resource_path)
			failures += 1
	var paving := load("res://assets/environments/cistern/cistern_stone_floor.tres") as StandardMaterial3D
	var repeats := Vector2(paving.uv1_scale.x, paving.uv1_scale.y)
	var density := paving.albedo_texture.get_size() * repeats / Vector2(96, 72)
	if not density.is_equal_approx(Vector2.ONE * WorldPixel.PIXELS_PER_METRE):
		printerr("Unexpected cistern density ", density)
		failures += 1
	# Preserve native source-rig and fallback look contracts separately.
	for name: String in ["gunslinger_rig", "scattergunner_rig", "desert_reaper_rig",
			"gunslinger_motion", "scattergunner_motion", "desert_reaper_motion", "zombie_variant",
			"tank_motion", "bloated_motion", "scarab_motion", "burrowing_scorpion_motion",
			"dune_abomination_motion", "gravebound_pursuer_motion", "thirsting_saint_motion", "gravekeeper_motion",
			"jackal_motion", "carrion_vulture_motion", "necropolis/necromancer", "necropolis/demi_reaper"]:
		var expected := 0.025
		var scene := load("res://scenes/actors/visuals/"+name+".tscn") as PackedScene
		if not name.ends_with("_rig"):
			var actor := scene.instantiate()
			if check_sprites(actor, name) == 0:
				printerr("Missing actor sprite ", name)
				failures += 1
			actor.free()
			continue
		var state := scene.get_state()
		var matches := 0
		for i in state.get_node_count():
			for j in state.get_node_property_count(i):
				if state.get_node_property_name(i,j) == &"pixel_size" and is_equal_approx(float(state.get_node_property_value(i,j)),expected):
					matches += 1
		if matches == 0:
			printerr("Unexpected body scale ",name)
			failures += 1
	for name in ["pistol","shotgun","scythe"]:
		var look := load("res://data/appearances/weapon_looks/"+name+"_look.tres")
		if not is_equal_approx(float(look.get("pixel_size")),0.025):
			failures += 1
	for path in ["res://assets/tiles/desert_floor_02.tres", "res://assets/tiles/desert_floor_03.tres"]:
		var sand := load(path) as ShaderMaterial
		var tile := sand.get_shader_parameter("albedo_tex") as Texture2D
		if not is_equal_approx(tile.get_width() * float(sand.get_shader_parameter("texture_scale")), float(WorldPixel.PIXELS_PER_METRE)):
			printerr("Unexpected world texel density in ", path)
			failures += 1

func _initialize() -> void:
	for folder in ["assets","scripts","scenes","data"]:
		collect("res://"+folder)
	files.sort()
	for path in files:
		var texture := load(path) as Texture2D
		var settings := ConfigFile.new()
		if texture == null or settings.load(path+".import") != OK or settings.get_value("params","compress/mode") != 0 \
				or (path.begins_with("res://assets/tiles/") and settings.get_value("params","detect_3d/compress_to",0) != 0) \
				or settings.get_value("params","mipmaps/generate",true) or not references.has(path):
			printerr("Review references or import flags for ",path)
			failures += 1
			continue
		print(path," ",texture.get_size()," ",references[path])
	for path: String in references:
		if not FileAccess.file_exists(path) and not path.contains("%") and not path.contains('"'):
			printerr("Missing ",path)
			failures += 1
	for path in sheets:
		check_sheet(path)
	check_world_scale()
	print("ART AUDIT textures=",files.size()," sheets=",sheets.size()," regions=",region_count," failures=",failures)
	quit(0 if failures == 0 and not files.is_empty() else 1)
