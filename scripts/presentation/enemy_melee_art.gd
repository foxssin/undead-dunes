extends RefCounted

# ---------------------------------------------------------------------------
# EnemyMeleeArt: the procedural pixel art of the enemy melee attacks
# (docs/ARCHITECTURE.md "Enemy melee"). Presentation only; preloaded (never a global
# class), no autoloads, no asset file. Same pipeline and pixel size as the
# Bloated spit art (bloated_spit_art.gd: character maps, nearest filtering,
# dark contour, unshaded Sprite3D). Every texture is generated ONCE and cached
# (static, shared, never modified afterwards); sprites are pooled by the run's
# EnemyMeleeService (at most MAX_SLOTS warnings), never created per attack.
#
#   zone     the flat GROUND SECTOR of one strike: radius = the profile's REAL
#            reach (the radial hit rule ends there for any part of the
#            player's capsule), angle = its arc around +X (the fixed aim).
#            Bright profile-coloured rim, dithered interior. Generated per
#            (profile, reach in pixels, arc in degrees); the cache holds at most
#            ZONE_CACHE_MAX entries (the four shipped profiles use four).
#   accent   12 x 12 billboard of the strike itself, one per profile:
#              walker  grasping hand + jaw (slow grab / bite)
#              runner  three claw slashes (drawn mirrored for the 2nd hit)
#              tank    a heavy fist with an impact bar (arm slam)
#              scarab  closing pincers (short pincer bite)
# Palette: each profile uses a tone of its own body colour so the attacker is
# recognisable from its warning; pale highlight P, dark contour.
# ---------------------------------------------------------------------------

const PIXEL := 0.05
const DARK := Color(0.05, 0.04, 0.03, 1.0)
const PALE := Color(1.0, 0.95, 0.84)
const ZONE_CACHE_MAX := 16
# Interior alpha of the dithered sector fill (the rim is opaque); the sprite's
# modulate alpha animates the whole zone.
const FILL_ALPHA := 0.42
# Transparent-pass order of the ground sector (see make_sprite): above the
# default 0 of ordinary transparent effects, so dust / puddles / shadows in a
# crowd never cover a live warning.
const ZONE_PRIORITY := 2
const PROFILE_COLORS := {
	&"walker": Color(0.9, 0.2, 0.14),
	&"runner": Color(1.0, 0.56, 0.1),
	&"tank": Color(0.68, 0.3, 0.95),
	&"scarab": Color(0.2, 0.8, 0.58),
}

const WALKER := [
	"............",
	"..C..C..C...",
	"..C..C..C...",
	"..CC.CC.CC..",
	"...CCCCCCC..",
	"...CPPPPCC..",
	"....CCCCC...",
	"............",
	"..CCCCCCCC..",
	"..C.P.P.PC..",
	"..CCCCCCCC..",
	"............",
]
const RUNNER := [
	"............",
	".C...C...C..",
	"..C...C...C.",
	"..PC..PC..PC",
	"...C...C...C",
	"...PC..PC..P",
	"....C...C...",
	"....PC..PC..",
	".....C...C..",
	".....P...P..",
	"............",
	"............",
]
const TANK := [
	"............",
	"...CCCCC....",
	"..CPPPPCC...",
	"..CCCCCCC...",
	"..CPCPCPC...",
	"..CCCCCCC...",
	"...CCCCC....",
	"....CCC.....",
	"............",
	".PPPPPPPPPP.",
	".CCCCCCCCCC.",
	"............",
]
const SCARAB := [
	"............",
	"..CC....CC..",
	".CPC....CPC.",
	".CC......CC.",
	".C........C.",
	".CC......CC.",
	"..CC....CC..",
	"...CC..CC...",
	"....CPPC....",
	"....CCCC....",
	"............",
	"............",
]
const ACCENTS := {&"walker": WALKER, &"runner": RUNNER, &"tank": TANK, &"scarab": SCARAB}

static var _accents: Dictionary = {}
static var _zones: Dictionary = {}
# Diagnostics (tests): textures generated since start.
static var zones_built: int = 0
static var accents_built: int = 0


static func profile_color(profile: StringName) -> Color:
	return PROFILE_COLORS.get(profile, PROFILE_COLORS[&"walker"])


static func zone_key(profile: StringName, reach: float, arc_degrees: float) -> String:
	return "%s|%d|%d" % [String(profile), zone_radius_pixels(reach), roundi(clampf(arc_degrees, 0.0, 360.0))]


static func zone_radius_pixels(reach: float) -> int:
	return clampi(roundi(maxf(reach, 0.0) / PIXEL), 4, 80)


static func zone_texture(profile: StringName, reach: float, arc_degrees: float) -> ImageTexture:
	var key := zone_key(profile, reach, arc_degrees)
	if _zones.has(key):
		return _zones[key]
	if _zones.size() >= ZONE_CACHE_MAX:
		# Bounded: only test data can produce this many shapes. Textures still
		# used by a pooled sprite stay referenced by that sprite.
		_zones.clear()
	var result := ImageTexture.create_from_image(zone_image(profile_color(profile), zone_radius_pixels(reach),
		clampf(arc_degrees, 0.0, 360.0)))
	_zones[key] = result
	zones_built += 1
	return result


static func zone_image(color: Color, radius: int, arc_degrees: float) -> Image:
	# Square image of (2 radius + 3) pixels, its centre pixel on the attacker's
	# centre, the sector opening along +X (flat_basis turns +X to the aim).
	var size := radius * 2 + 3
	var centre := radius + 1
	var half := deg_to_rad(arc_degrees * 0.5)
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var fill := Color(color.r, color.g, color.b, FILL_ALPHA)
	var rim := Color(color.r, color.g, color.b, 1.0)
	for y in range(size):
		for x in range(size):
			var dx := float(x - centre)
			var dy := float(y - centre)
			var distance := sqrt(dx * dx + dy * dy)
			if distance > float(radius) + 0.5 or distance < 1.5:
				continue
			var angle := absf(atan2(dy, dx))
			if arc_degrees < 360.0 and angle > half + 0.5 / maxf(distance, 1.0):
				continue
			var edge := distance > float(radius) - 0.75
			if arc_degrees < 360.0 and angle > half - 1.0 / maxf(distance, 1.0):
				edge = true
			if edge:
				image.set_pixel(x, y, rim)
			elif (x + y) % 2 == 0:
				image.set_pixel(x, y, fill)
			elif distance > float(radius) * 0.55 and (x * 3 + y) % 5 == 0:
				# Sparse pale grit in the outer half: reads as sand being struck.
				image.set_pixel(x, y, Color(PALE.r, PALE.g, PALE.b, FILL_ALPHA))
	return image


static func accent_texture(profile: StringName) -> ImageTexture:
	var key: StringName = profile if ACCENTS.has(profile) else &"walker"
	if _accents.has(key):
		return _accents[key]
	var result := ImageTexture.create_from_image(accent_image(ACCENTS[key], profile_color(key)))
	_accents[key] = result
	accents_built += 1
	return result


static func accent_image(rows: Array, color: Color) -> Image:
	var height := rows.size()
	var width := String(rows[0]).length()
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(height):
		var row := String(rows[y])
		for x in range(row.length()):
			match row[x]:
				"C":
					image.set_pixel(x, y, color)
				"P":
					image.set_pixel(x, y, PALE)
	_add_contour(image)
	return image


static func _add_contour(image: Image) -> void:
	# Every transparent pixel touching the silhouette becomes the dark contour.
	var width := image.get_width()
	var height := image.get_height()
	var edge: Array[Vector2i] = []
	for y in range(height):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.0:
				continue
			var touches := false
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var nx := x + dx
					var ny := y + dy
					if (dx != 0 or dy != 0) and nx >= 0 and ny >= 0 and nx < width and ny < height \
							and image.get_pixel(nx, ny).a > 0.0:
						touches = true
			if touches:
				edge.append(Vector2i(x, y))
	for point in edge:
		image.set_pixelv(point, DARK)


static func make_sprite(flat: bool) -> Sprite3D:
	# One pooled sprite (texture assigned per use from the caches above).
	var sprite := Sprite3D.new()
	sprite.pixel_size = PIXEL
	sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED if flat else BaseMaterial3D.BILLBOARD_ENABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	# GROUND SECTOR READABILITY (QA F10). A strike's sector lies on the sand
	# under the attacker and between it and the player, i.e. exactly where a
	# dense crowd stands: depth-tested, the opaque bodies on top of it hid
	# almost every pixel (0..2 changed pixels per held sector in the real
	# density still). The flat sector therefore skips the depth test and draws
	# late in the transparent pass (ZONE_PRIORITY), OVER the bodies standing on
	# it, so every bound strike shows its real reach / arc. The billboard
	# accent keeps the depth test (it stands in front of its attacker).
	# TRADEOFF (deliberate, bounded): a depth-independent sector is also drawn
	# over scenery between it and the camera. It is small (radius = the real
	# reach, <= 1.95 m), at most 6 exist, it lives only for one windup + strike,
	# and a start requires a clear world line from the attacker to the player,
	# so the sector covers open ground; at worst a wall edge inside that small
	# footprint is tinted for one windup + strike: about a second for the
	# shipped profiles (at most the Tank's 0.85 s windup + 0.20 s strike, plus
	# one judgement frame). No hit geometry, cap, node or texture changes.
	sprite.no_depth_test = flat
	sprite.render_priority = ZONE_PRIORITY if flat else 0
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.top_level = true
	sprite.visible = false
	return sprite


static func flat_basis(yaw: float) -> Basis:
	# The image's +X axis points along (cos yaw, 0, sin yaw), lying flat (the
	# same convention as BloatedSpitArt.flat_basis).
	return Basis(Vector3.UP, -yaw) * Basis(Vector3.RIGHT, -PI * 0.5)
