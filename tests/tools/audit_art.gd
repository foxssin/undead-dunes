extends SceneTree
# Source-tree audit. Also checks the UI and authoring scenes, which can
# legitimately be the sole consumers of a source rig or preview texture.
var files: PackedStringArray = []
var references := {}
var failures := 0

func collect(folder: String) -> void:
	for name in DirAccess.get_directories_at(folder):
		collect(folder.path_join(name))
	for name in DirAccess.get_files_at(folder):
		var path := folder.path_join(name)
		if name.ends_with(".png"):
			files.append(path)
		elif name.get_extension() in ["gd","tscn","tres","json","gdshader"]:
			var source := FileAccess.get_file_as_string(path)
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

func _initialize() -> void:
	for folder in ["assets","scripts","scenes","data"]:
		collect("res://"+folder)
	files.sort()
	for path in files:
		var texture := load(path) as Texture2D
		var settings := ConfigFile.new()
		if texture == null or settings.load(path+".import") != OK or settings.get_value("params","compress/mode") != 0 \
				or settings.get_value("params","mipmaps/generate",true) or not references.has(path):
			printerr("Review references or import flags for ",path)
			failures += 1
			continue
		print(path," ",texture.get_size()," ",references[path])
	for path: String in references:
		if not FileAccess.file_exists(path) and not path.contains("%") and not path.contains('"'):
			printerr("Missing ",path)
			failures += 1
	print("ART AUDIT textures=",files.size()," failures=",failures)
	quit(0 if failures == 0 and not files.is_empty() else 1)

