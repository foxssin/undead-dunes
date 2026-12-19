extends RefCounted

# ---------------------------------------------------------------------------
# QA-ONLY screen-space footprints of the passive formation (docs/ARCHITECTURE.md
# "Passive formation"; used by tests/regression/passive_formation.gd and
# tests/visual/passive_formation_visual.gd). Pure: no autoload, no node kept.
#
# Every OPAQUE texel (alpha > 0) of a sprite is projected with the camera
# basis (orthographic: linear) onto the screen at the reference resolution
# (PassiveFormation.REFERENCE_HEIGHT_PIXELS over the CAMERA_SIZE view, i.e.
# 40 px per metre) and marks the 1 px cells its projected quad covers. Two
# elements are SEPARATED by `gap` pixels when no cell of one lies within the
# Chebyshev distance `gap` of a cell of the other (at least `gap` empty
# pixels between them). Sprite rules mirror Sprite3D: centred texture,
# `offset` in texels, flip_h / flip_v, billboards facing the camera, flat
# sprites along their own basis (scale included). Meshes (the capsule body of
# characters without sprite art) use their projected AABB, filled.
# ---------------------------------------------------------------------------

const Formation := preload("res://scripts/passives/passive_formation.gd")
const PIXELS_PER_METRE := Formation.REFERENCE_HEIGHT_PIXELS / Formation.CAMERA_SIZE

static var _images: Dictionary = {}


static func invalidate_image(texture: Texture2D) -> void:
	_images.erase(texture.get_instance_id())


static func image_of(texture: Texture2D) -> Image:
	# Cached CPU copy of a texture (generated pixel art / atlas frames).
	if texture == null:
		return null
	var key := texture.get_instance_id()
	if not _images.has(key):
		var image: Image = null
		if texture is AtlasTexture:
			# AtlasTexture.get_image() blits from the (possibly compressed)
			# atlas before decompressing, which fails; crop the decompressed
			# atlas copy instead. The project atlases carry no margins.
			var atlas := texture as AtlasTexture
			var source := image_of(atlas.atlas)
			if source != null:
				var region := Rect2i(atlas.region)
				if region.size.x <= 0 or region.size.y <= 0:
					# An empty region means "the whole atlas".
					region = Rect2i(Vector2i.ZERO, source.get_size())
				region = region.intersection(Rect2i(Vector2i.ZERO, source.get_size()))
				if region.size.x > 0 and region.size.y > 0:
					image = source.get_region(region)
		else:
			image = texture.get_image()
		if image != null and image.is_compressed():
			image.decompress()
		_images[key] = image
	return _images[key]


static func to_screen(point: Vector3, origin: Vector3, basis: Basis) -> Vector2:
	# Reference pixels, x right, y UP, relative to `origin`'s projection.
	return Formation.screen_offset(point - origin, basis) * PIXELS_PER_METRE


static func quad_cells(image: Image, centre: Vector3, axis_x: Vector3, axis_y: Vector3, pixel_size: float, offset: Vector2,
		flip_h: bool, flip_v: bool, origin: Vector3, basis: Basis, into: Dictionary = {}) -> Dictionary:
	# The cells covered by every opaque texel of `image` drawn as a centred
	# quad at `centre` with the (scaled) local axes.
	if image == null:
		return into
	var width := image.get_width()
	var height := image.get_height()
	var step_x := Formation.screen_offset(axis_x * pixel_size, basis) * PIXELS_PER_METRE
	var step_y := Formation.screen_offset(axis_y * pixel_size, basis) * PIXELS_PER_METRE
	var base := to_screen(centre, origin, basis)
	for v in range(height):
		for u in range(width):
			if image.get_pixel(u, v).a <= 0.0:
				continue
			var column := (width - 1 - u) if flip_h else u
			var row := (height - 1 - v) if flip_v else v
			# Lower-left corner of the texel in local texel units (texture row 0
			# is the top, local +Y is up).
			var lx := float(column) - float(width) * 0.5 + offset.x
			var ly := float(height) * 0.5 - float(row) - 1.0 + offset.y
			_mark(into, base + step_x * lx + step_y * ly, step_x, step_y)
	return into


static func _mark(cells: Dictionary, corner: Vector2, step_x: Vector2, step_y: Vector2) -> void:
	var low := corner.min(corner + step_x).min(corner + step_y).min(corner + step_x + step_y)
	var high := corner.max(corner + step_x).max(corner + step_y).max(corner + step_x + step_y)
	for y in range(floori(low.y), ceili(high.y)):
		for x in range(floori(low.x), ceili(high.x)):
			cells[Vector2i(x, y)] = true


static func sprite_cells(sprite: Sprite3D, origin: Vector3, basis: Basis, into: Dictionary = {}) -> Dictionary:
	# A live Sprite3D (in the tree) as drawn now.
	var axes := _axes(sprite, basis)
	return quad_cells(image_of(sprite.texture), sprite.global_position, axes[0], axes[1], sprite.pixel_size, sprite.offset,
		sprite.flip_h, sprite.flip_v, origin, basis, into)


static func animated_cells(sprite: AnimatedSprite3D, centre: Vector3, origin: Vector3, basis: Basis, all_frames: bool,
		into: Dictionary = {}) -> Dictionary:
	# The body sprite at `centre`: the current frame, or the UNION of every
	# frame of every animation (the worst case of any pose).
	var frames := sprite.sprite_frames
	if frames == null:
		return into
	var scale := sprite.scale
	var axis_x := basis.x * scale.x
	var axis_y := basis.y * scale.y
	if sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED:
		axis_x = sprite.basis.x
		axis_y = sprite.basis.y
	var textures: Array[Texture2D] = []
	if all_frames:
		for animation in frames.get_animation_names():
			for index in range(frames.get_frame_count(animation)):
				textures.append(frames.get_frame_texture(animation, index))
	else:
		textures.append(frames.get_frame_texture(sprite.animation, sprite.frame))
	for texture in textures:
		quad_cells(image_of(texture), centre, axis_x, axis_y, sprite.pixel_size, sprite.offset, sprite.flip_h, sprite.flip_v,
			origin, basis, into)
	return into


static func box_cells(aabb: AABB, transform: Transform3D, origin: Vector3, basis: Basis, into: Dictionary = {}) -> Dictionary:
	# A mesh body: its projected AABB, filled.
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for index in range(8):
		var point := to_screen(transform * aabb.get_endpoint(index), origin, basis)
		low = low.min(point)
		high = high.max(point)
	for y in range(floori(low.y), ceili(high.y)):
		for x in range(floori(low.x), ceili(high.x)):
			into[Vector2i(x, y)] = true
	return into


static func _axes(sprite: Sprite3D, basis: Basis) -> Array[Vector3]:
	var result: Array[Vector3] = []
	if sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED:
		result.append(sprite.global_basis.x)
		result.append(sprite.global_basis.y)
	else:
		var scale := sprite.global_basis.get_scale()
		result.append(basis.x * scale.x)
		result.append(basis.y * scale.y)
	return result


static func element(label: String, cells: Dictionary) -> Dictionary:
	# A named footprint with its cell bounds.
	var low := Vector2i(1 << 30, 1 << 30)
	var high := Vector2i(-(1 << 30), -(1 << 30))
	for key: Vector2i in cells:
		low = low.min(key)
		high = high.max(key)
	return {"label": label, "cells": cells, "low": low, "high": high, "empty": cells.is_empty()}


static func separated(a: Dictionary, b: Dictionary, gap: int) -> bool:
	# At least `gap` empty pixels between the two footprints.
	if bool(a["empty"]) or bool(b["empty"]):
		return true
	var a_low: Vector2i = a["low"]
	var a_high: Vector2i = a["high"]
	var b_low: Vector2i = b["low"]
	var b_high: Vector2i = b["high"]
	if a_high.x + gap < b_low.x or b_high.x + gap < a_low.x or a_high.y + gap < b_low.y or b_high.y + gap < a_low.y:
		return true
	var small: Dictionary = a["cells"]
	var large: Dictionary = b["cells"]
	if small.size() > large.size():
		small = b["cells"]
		large = a["cells"]
	for key: Vector2i in small:
		for dy in range(-gap, gap + 1):
			for dx in range(-gap, gap + 1):
				if large.has(Vector2i(key.x + dx, key.y + dy)):
					return false
	return true


static func first_clash(elements: Array[Dictionary], gap: int) -> String:
	# "" when every pair is separated, else the first clashing pair's labels.
	for i in range(elements.size()):
		for j in range(i + 1, elements.size()):
			if not separated(elements[i], elements[j], gap):
				return "%s x %s" % [elements[i]["label"], elements[j]["label"]]
	return ""


static func screen_distance(a: Vector3, b: Vector3, basis: Basis) -> float:
	# Reference pixels between the projections of two points.
	return (Formation.screen_offset(a - b, basis) * PIXELS_PER_METRE).length()
