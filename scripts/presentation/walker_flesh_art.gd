extends RefCounted

# ---------------------------------------------------------------------------
# WalkerFleshArt: the procedural pixel art of the Walker's flesh throw
# (docs/ARCHITECTURE.md "Walker flesh throw"). Presentation only (never read by the simulation); preloaded
# (never a global class), no autoloads. Every texture is generated ONCE from
# character maps and cached (static, shared, never modified afterwards): no
# asset file, no per-enemy or per-shot texture or material. The SAME id set
# and the same static API as BloatedSpitArt, so the shared HostileProjectiles
# pool and SpitProjectile select an art PROFILE without any new code path;
# the dark contour helper is BloatedSpitArt.add_contour (shared, not copied).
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

const PIXEL := 0.05
const RAW := Color(0.78, 0.16, 0.14)
const BLOOD := Color(0.42, 0.04, 0.06)
const FAT := Color(0.98, 0.66, 0.62)
const BONE := Color(0.96, 0.92, 0.8)
const DARK := Color(0.08, 0.02, 0.02, 1.0)
# Telegraph glow of the throwing Walker (enemy.gd EMISSION LAYERS).
const GLOW := Color(0.95, 0.25, 0.18)
# Render priority of the pooled warning charge (see overlay_charge).
const CHARGE_RENDER_PRIORITY := 10

const GLOB := [
	"..........",
	"...RRRB...",
	"..RRPRBB..",
	".RRPPRRBR.",
	".RDRRRRRR.",
	".RRRDRRPR.",
	".DRRRRRRD.",
	"..DRRDRD..",
	"...DDDD...",
	"..........",
]
const CHARGE := [
	"............",
	"....RRRB....",
	"...RRPRBB...",
	"..RRPPRRBR..",
	".RRPPRRRRRR.",
	".RDRRRDRRPR.",
	".RRRRRRRRRR.",
	".DRRDRRRRRD.",
	"..DRRRRDRR..",
	"...DRRRRD...",
	"....DDDD....",
	"............",
]
const HINT := [
	"................................",
	".DD.........DD.........DD.......",
	"..RDD........RDD........RDD.....",
	"...RRDD.......RRDD.......RRDD...",
	"....PRRD.......PRRD.......PRRD..",
	"...RRDD.......RRDD.......RRDD...",
	"..RDD........RDD........RDD.....",
	".DD.........DD.........DD.......",
	"................................",
]
const TARGET := [
	"................",
	".....DDDDDD.....",
	"...DD......DD...",
	"..D..........D..",
	".D.....RR.....D.",
	".D.....RR.....D.",
	"D......RR......D",
	"D..RRRRPPRRRR..D",
	"D..RRRRPPRRRR..D",
	"D......RR......D",
	".D.....RR.....D.",
	".D.....RR.....D.",
	"..D..........D..",
	"...DD......DD...",
	".....DDDDDD.....",
	"................",
]
const SHADOW := [
	"..........",
	"..SSSSSS..",
	".SSSSSSSS.",
	".SSSSSSSS.",
	"..SSSSSS..",
	"..........",
]
const PUFF := [
	"............",
	"..R.....D...",
	"...D.RR.R...",
	".....RP.....",
	".RD.RRPR.DR.",
	"...RPRRPR...",
	"...RPRRRD...",
	".DR.RRRD.RD.",
	".....RD.....",
	"...R.DR.D...",
	"..D.....R...",
	"............",
]
const ROWS := {&"glob": GLOB, &"charge": CHARGE, &"hint": HINT, &"target": TARGET, &"shadow": SHADOW, &"puff": PUFF}
const IDS := [&"glob", &"charge", &"hint", &"target", &"shadow", &"puff"]

static var _textures: Dictionary = {}


static func texture(id: StringName) -> ImageTexture:
	if _textures.has(id):
		return _textures[id]
	var rows: Array = ROWS.get(id, GLOB)
	var result := ImageTexture.create_from_image(image_from_rows(rows))
	_textures[id] = result
	return result


static func cached_count() -> int:
	return _textures.size()


static func image_from_rows(rows: Array) -> Image:
	var height := rows.size()
	var width := String(rows[0]).length()
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(height):
		var row := String(rows[y])
		for x in range(row.length()):
			match row[x]:
				"R":
					image.set_pixel(x, y, RAW)
				"D":
					image.set_pixel(x, y, BLOOD)
				"P":
					image.set_pixel(x, y, FAT)
				"B":
					image.set_pixel(x, y, BONE)
				"S":
					image.set_pixel(x, y, DARK)
	SpitArt.add_contour(image)
	return image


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
