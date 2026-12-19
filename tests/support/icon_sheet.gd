extends RefCounted

# Compare the actual imported pixels, including different IDs that point at
# identical art. Round-trip the palette through RGBA8 like the source PNG.
static func unique_square(icons: Script, id: StringName) -> bool:
	var constants := icons.get_script_constant_map()
	var regions: Dictionary = constants.ICONS.regions
	var icon := regions.get(id) as AtlasTexture
	if icon == null or icon.get_size() != Vector2(12, 12):
		return false
	var image := icon.get_image()
	var palette := {}
	var chip := Image.create_empty(1,1,false,Image.FORMAT_RGBA8)
	for colour: Color in constants.COLORS.values():
		chip.set_pixel(0,0,colour)
		palette[chip.get_pixel(0,0).to_rgba32()] = true
	var filled := false
	for y in 12:
		for x in 12:
			var pixel := image.get_pixel(x,y)
			if pixel.a > 0.0:
				if not palette.has(pixel.to_rgba32()):
					return false
				filled = true
	var data := image.get_data()
	for other: StringName in regions:
		if other != id and regions[other].get_image().get_data() == data:
			return false
	return filled
