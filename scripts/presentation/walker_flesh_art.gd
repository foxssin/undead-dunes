extends RefCounted

# ---------------------------------------------------------------------------
# The enemy_hits sheet supplies the shared attack sprites.
# Ground sectors remain driven by the attack profile and world scale.
#
#   glob     10 x 10  the flying meat chunk: raw red / dark red flesh, a pale
#                     fat streak and a bone-white knob (reads as "meat", never
#                     as the green poison glob)
#   charge   12 x 12  the chunk torn off and held during the warning (the actor
#                     scales the pooled sprite with the warning progress)
#   hint     32 x 9   the flat ground hint: three blood-red chevrons along +X
#   target   16 x 16  the flat LANDING marker on the FIXED ground point
#   shadow   10 x 6   the translucent ground shadow under the flying chunk
#   puff     12 x 12  the short impact spatter (presentation only: no puddle,
#                     no hazard, it fades in PUFF_SECONDS)
# Palette: R raw red, D dark blood, P pale pink fat, B bone, S shadow (dark).
# ---------------------------------------------------------------------------

const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")

const PIXEL := WorldPixel.SIZE
const RAW := Color(0.78, 0.16, 0.14)
const BLOOD := Color(0.42, 0.04, 0.06)
const FAT := Color(0.98, 0.66, 0.62)
const BONE := Color(0.96, 0.92, 0.8)
const DARK := Color(0.08, 0.02, 0.02, 1.0)
# Telegraph glow of the throwing Walker (enemy.gd EMISSION LAYERS).
const GLOW := Color(0.95, 0.25, 0.18)
# Render priority of the pooled warning charge (see overlay_charge).
const CHARGE_RENDER_PRIORITY := 10

const HITS := preload("res://assets/sprites/effects/enemy_hits.tres")
const IDS := [&"glob", &"charge", &"hint", &"target", &"shadow", &"puff"]

static var _textures: Dictionary = {}


static func texture(id: StringName) -> Texture2D:
	var key: StringName = id if id in IDS else &"glob"
	if not _textures.has(key):
		_textures[key] = HITS.regions[StringName("walker_flesh_" + String(key))]
	return _textures[key] as Texture2D


static func cached_count() -> int:
	return _textures.size()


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


static func overlay_charge(sprite: Sprite3D) -> void:
	# WARNING CHARGE OVERLAY (readability): the held chunk of a
	# Walker's warning sits at its hand, i.e. usually right behind the very
	# units that jam it, so with normal depth it can be fully occluded by a
	# parked Tank. ONLY this pooled charge part therefore skips the depth test
	# and draws in the transparent pass with a raised render priority, so it
	# stays readable over the crowd. Tradeoff (docs/ARCHITECTURE.md "Walker flesh throw"): it
	# also draws over scenery in front of it; a warning only starts with a
	# clear world line to the player and an on-screen body, so this is rare and
	# short (0.65 s). Node parameters only: the cached texture stays shared,
	# no material or shader is created, and nothing here touches the flying
	# ball, its sweeps, the hint, the landing marker or the poison art.
	sprite.no_depth_test = true
	sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	sprite.render_priority = CHARGE_RENDER_PRIORITY


static func flat_basis(yaw: float) -> Basis:
	return SpitArt.flat_basis(yaw)
