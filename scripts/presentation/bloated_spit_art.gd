extends RefCounted

# ---------------------------------------------------------------------------
# The enemy_hits sheet supplies the shared attack sprites.
# Ground sectors remain driven by the attack profile and world scale.
#
#   glob     10 x 10  the flying spit: toxic green blob, pale core, dark
#                     contour (readable on bright sand)
#   charge   12 x 12  the belly charge during the warning (swells with the
#                     warning progress; the enemy scales the sprite node)
#   hint     32 x 9   the flat directional warning on the ground: three
#                     chevrons pointing +X along the FIXED aim
#   target   16 x 16  the flat LANDING marker on the fixed ground point
#                     (ring + cross; the lob comes down here)
#   shadow   10 x 6   the flat ground shadow under the flying ball (drawn
#                     translucent; shows the real ground track of the arc)
#   puff     12 x 12  the short impact puff when the ball hits ground / wall
# Palette: green G (threat colour of infection), lime L, pale P, dark D,
# shadow S (= dark, the sprite is drawn translucent).
# ---------------------------------------------------------------------------

const PIXEL := WorldPixel.SIZE
const GREEN := Color(0.36, 0.78, 0.12)
const LIME := Color(0.72, 1.0, 0.26)
const PALE := Color(0.93, 1.0, 0.78)
const DARK := Color(0.05, 0.09, 0.03, 1.0)
const POISON := Color(0.52, 0.2, 0.62)

const HITS := preload("res://assets/sprites/effects/enemy_hits.tres")
const IDS := [&"glob", &"charge", &"hint", &"target", &"shadow", &"puff"]

static var _textures: Dictionary = {}


static func texture(id: StringName) -> Texture2D:
	var key: StringName = id if id in IDS else &"glob"
	if not _textures.has(key):
		_textures[key] = HITS.regions[StringName("bloated_spit_" + String(key))]
	return _textures[key] as Texture2D


static func billboard(id: StringName) -> Sprite3D:
	var sprite := Sprite3D.new()
	sprite.texture = texture(id)
	sprite.pixel_size = PIXEL
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false
	return sprite


static func flat(id: StringName) -> Sprite3D:
	var sprite := billboard(id)
	sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	return sprite


static func flat_basis(yaw: float) -> Basis:
	# The image's +X axis points along (cos yaw, 0, sin yaw), lying flat.
	return Basis(Vector3.UP, -yaw) * Basis(Vector3.RIGHT, -PI * 0.5)
