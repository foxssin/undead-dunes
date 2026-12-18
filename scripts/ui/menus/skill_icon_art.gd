extends RefCounted

# ---------------------------------------------------------------------------
# SkillIconArt: the small pixel icons of the Skill Tree / purchase dialog /
# passive loadout. Generated HERE from 12 x 12 character maps
# into ImageTextures (cached per id), drawn with nearest filtering at 3x or
# 4x. No downloaded or external asset; presentation only (never an id).
#
# Palette: sand S, bronze B, dark D, teal (Reaper / spectral) T, pale P,
# rust R, green G, azure A (Sentinel Revolvers), metal M (Scrap Guardians),
# yellow Y and violet V (Thunder Totem's lightning), indigo I (Phantom
# Executioner's cloak), carrion plum C and ember E (Carrion Swarm's undead
# vulture; its spectral rim is the green G). The cardless traits reuse the
# palette (Glass Cannon, Last Stand, Momentum, Berserker, Iron Skin,
# Predator, Vampirism, Second Wind, Soul Collector, Gambler, Purified Blood,
# Overdrive, Executioner, Lone Survivor, Heavyweight), each with its own
# distinct map. Unknown ids fall back to
# "node". A shared node that SELLS a passive shows that passive's icon.
# ---------------------------------------------------------------------------

const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const SIZE := 12
const COLORS := {
	"S": Color(0.95, 0.86, 0.66), "B": Color(0.72, 0.5, 0.26), "D": Color(0.24, 0.16, 0.1),
	"T": Color(0.38, 0.96, 0.86), "P": Color(0.86, 1.0, 0.96), "R": Color(0.86, 0.38, 0.24),
	"G": Color(0.62, 0.92, 0.55),
	# Azure: the Sentinel Revolvers' spectral player colour.
	"A": Color(0.42, 0.74, 1.0),
	# Metal: the Scrap Guardians' rustic silver plate.
	"M": Color(0.76, 0.78, 0.8),
	# Yellow / violet: the Thunder Totem's lightning and runes.
	"Y": Color(1.0, 0.9, 0.3), "V": Color(0.58, 0.44, 1.0),
	# Indigo: the Phantom Executioner's cloak.
	"I": Color(0.24, 0.2, 0.46),
	# Carrion plum / ember: the Carrion Swarm's undead vulture and its eyes.
	"C": Color(0.42, 0.26, 0.4), "E": Color(1.0, 0.32, 0.2),
}
const MAPS := {
	&"weapon_damage": [
		"..........SS", ".........SPS", "........SPS.", ".......SPS..", "......SPS...", ".D...SPS....",
		".DD.SPS.....", "..DBPS......", "...BB.......", "..B.BD......", ".B....D.....", "B...........",
	],
	&"walk_speed": [
		"............", "...BBB......", "...BSB......", "...BSB......", "...BSB......", "...BSBB.....",
		"...BSSSBB...", "...BSSSSSB..", "...BBBBBBBB.", "............", ".S.S.S......", "............",
	],
	&"shard_radius": [
		".....T......", "....TPT.....", "...TPPPT....", "...TPPPT....", "....TPT.....", ".....T......",
		"............", ".B......B...", "B........B..", "B........B..", ".B......B...", "..BBBBBB....",
	],
	&"ultimate": [
		".....S......", ".....S......", "..S..S..S...", "...S.S.S....", "....SPS.....", "SSSSPRPSSSS.",
		"....SPS.....", "...S.S.S....", "..S..S..S...", ".....S......", ".....S......", "............",
	],
	&"warden_blades": [
		"....TTT.....", "..TT...T....", ".T.......T..", ".T..PP...T..", "T..P..P...T.", "T..P.SP...T.",
		".T..PP...T..", ".TT.....T...", "...T..TT....", "....TT......", "PPP......PPP", "............",
	],
	&"sentinel_revolvers": [
		"....AAAA....", "..AA....AA..", ".A........A.", "A.SSSSSSSSPA", "A.SBBBBBBBPA", "A.SSSBS....A",
		"A.DDSB.....A", ".ADD......A.", ".ADD.....A..", "..AA...AA...", "....AAA.....", "............",
	],
	&"scrap_guardians": [
		"..BBBBBBBB..", ".BMMMPMMMMB.", ".BMPMMMDMMB.", ".BMMMMMMMMB.", ".BBBDBBDBBB.", ".BMMMMDMMMB.",
		"..BMMMMMMB..", "..BMPMMMMB..", "...BMMMMB...", "....BMMB....", "S....BB....S", ".S........S.",
	],
	# A small bronze totem post with violet rune eyes and a copper rod, a
	# yellow zig-zag bolt leaping from its tip to the right.
	&"thunder_totem": [
		"...R.....YY.", "...R....YY..", "..BRB..YY...", ".BBBBB..YY..", ".BVSVB...YY.", ".BSSSB..YY..",
		"..BBB..Y....", "..DVD.......", "..DDD.......", ".BBBBB......", "BBBBBBB.....", "SSSSSSSS....",
	],
	# A hooded indigo phantom with a teal rim and pale eyes holding a bronze
	# scythe whose pale blade arcs over its hood.
	&"phantom_executioner": [
		"...PPPPPP...", "..P.....PB..", ".P.TTTT..B..", "..TIIIIT.B..", "..TIDDIT.B..", "..TPDDPT.B..",
		"..TIDDITB...", ".TIIIIIBT...", ".TIIIIBIT...", ".TIIIBIIT...", "..TITBIT....", "..T.TBT.T...",
	],
	# An undead vulture diving at the viewer: plum wings raised in a V with
	# spectral green rims, a bone skull head with ember eyes and a dark beak,
	# a short tail and two falling spectral / pale feathers.
	&"carrion_swarm": [
		"G..........G", "CG........GC", "CCG.PPPP.GCC", ".CCGPEEPGCC.", ".CCCPPPPCCC.", "..CCCPPCCC..",
		"...CCDDCC...", "....CCCC....", "....GCCG....", ".....GG.....", "..G.....P...", ".GG....PG...",
	],
	# Cardless traits. Glass Cannon: a pale glass barrel with a teal sheen and
	# dark cracks on two bronze wheels, a rust / yellow spark at the muzzle.
	&"glass_cannon": [
		"..........R.", "........RYR.", "..PPPPPPPPR.", ".PTTTTTTTTP.", "PTTDTTTTTTP.", "PTTTDDTTTTP.",
		".PTTTTDTTP..", "..PPPPPPP...", "..BBB..BBB..", "..BDB..BDB..", "..BBB..BBB..", "SSSSSSSSSSSS",
	],
	# Last Stand: a cracked red heart pierced from below by a pale upright
	# blade with a bronze guard and a yellow pommel gem.
	&"last_stand": [
		".....P......", "....PSP.....", ".RR.PSP.RR..", "RRRRPSPRRRR.", "RRRRPSPDRRR.", "RRRRPSPRDRR.",
		".RRRPSPDRR..", "..RRPSPRR...", "...BBBBB....", ".....B......", "....BYB.....", ".....B......",
	],
	# Momentum: two teal chevrons pointing ahead with pale tips and a short
	# sand dust trail behind them.
	&"momentum": [
		"............", "..TT..TT....", "...TT..TT...", "....TT..TT..", ".....TT..TT.", "S.S...TP..TP",
		".....TT..TT.", "....TT..TT..", "...TT..TT...", "..TT..TT....", ".S.S........", "............",
	],
	# Berserker: a horned sand rage mask with rust eyes, a dark open roar with
	# pale teeth and two rust drops below.
	&"berserker": [
		"B..........B", "BB........BB", ".BB.SSSS.BB.", "..BSSSSSSB..", "..SRRSSRRS..", "..SSRSSRSS..",
		"..SSSSSSSS..", "...SDDDDS...", "...SDPPDS...", "....SSSS....", "..R......R..", ".RR......RR.",
	],
	# Iron Skin: a riveted metal cuirass with a pale sheen and a bronze belt
	# above heavy dark boots (the weight that slows the walk).
	&"iron_skin": [
		"............", ".MMM....MMM.", ".MMMMBBMMMM.", ".MPMMMMMMDM.", "..MPMMMMDM..", "..MPMDDMMM..",
		"..MMMDDMMM..", "..MMMMMMMM..", "...BBBBBB...", "...MMDDMM...", "...MM..MM...", "..DDD..DDD..",
	],
	# Predator: three rust claw slashes above a yellow hunter's eye with a
	# dark slit pupil.
	&"predator": [
		"R...R...R...", ".R...R...R..", "..R...R...R.", "...R...R...R", "............", "...YYYYYY...",
		".YYYYDDYYYY.", "YYYYYDDYYYYY", ".YYYYDDYYYY.", "...YYYYYY...", "............", "............",
	],
	# Vampirism: a dark upper jaw with a rust gum and two long pale fangs,
	# rust blood drops falling below them.
	&"vampirism": [
		"............", ".DDDDDDDDDD.", ".DRRRRRRRRD.", ".DPPRRRRPPD.", "..PPDDDDPP..", "..PP....PP..",
		"...P....P...", "...R....R...", "............", "...R....R...", "..RRR..RRR..", "...R....R...",
	],
	# Second Wind: a rust heart with a pale shine, a teal gust curling around
	# it and a pale breath streak below.
	&"second_wind": [
		"............", "....TTTTTT..", "..........T.", ".RR.RR...TT.", "RPRRRRR.TTTT", "RRRRRRR....T",
		".RRRRR....T.", "..RRR.......", "...R...PPPP.", "...........P", "..PPPPPPPPP.", "............",
	],
	# Soul Collector: violet soul wisps drifting into a bronze lantern jar that
	# glows teal and pale with the souls already gathered.
	&"soul_collector": [
		"..V.....V...", ".VPV...VPV..", "..V.....V...", "....BBBB....", "...BDDDDB...", "..BTTVVTTB..",
		"..BTVPPVTB..", "..BTVPPVTB..", "..BTTVVTTB..", "..BTTTTTTB..", "...BBBBBB...", "..SSSSSSSS..",
	],
	# Gambler: a pale die with dark pips next to a yellow lucky coin, above a
	# small rust heart with a dark crack (the lower maximum health).
	&"gambler": [
		"............", ".PPPPPP.....", ".PDPPDP.....", ".PPPPPP.YYY.", ".PDPPDP.YSSY", ".PPPPPP.YBSY",
		"........YYY.", "............", ".RR.RR......", "RRRDRRR.....", ".RRDRR......", "..RRR.......",
	],
	# Purified Blood: a rust blood drop with a pale cleansing cross, two green
	# sparks and a calm teal ripple below (the slower countdown).
	&"purified_blood": [
		".....RR.....", ".....RR.....", "....RRRR....", "...RRRRRR...", "..RRRRRRRR..", "..RRRPPRRR..",
		"..RPPPPPPR..", "..RRRPPRRR..", "...RRPPRR...", "....RRRR....", ".G........G.", "..TTTTTTTT..",
	],
	# Overdrive: a violet charge ring around a yellow lightning bolt, over an
	# ember gauge bar with a pale overcharged tip.
	&"overdrive": [
		"...VVVVVV...", "..V......V..", ".V....YY..V.", "V....YY....V", "V...YY.....V", "V..YYYYYY..V",
		"V.....YY...V", "V....YY....V", ".V..YY....V.", "..V.Y....V..", "...VVVVVV...", ".EEEEEEEEPP.",
	],
	# Executioner: a heavy metal headsman's axe with a pale edge on a long
	# bronze haft, above a dark health bar with only a rust stub left (the
	# badly wounded target). No indigo hood or scythe: never the Phantom.
	&"executioner": [
		".MMMM.......", "MPMMMM......", "MPMMMMB.....", "MMMMMBB.....", ".MMM..BB....", ".......BB...",
		"........BB..", ".........BB.", "..........B.", "............", "DDDDDDDDDDDD", "DRRR.......D",
	],
	# Lone Survivor: one teal figure with a pale chest alone inside a wide
	# sand ring (the empty 3 m around it), two rust enemies far outside.
	&"lone_survivor": [
		"....SSSS....", "..S......S..", ".S........S.", ".S...TT...S.", "S...TPPT...S", "S....TT....S",
		"S...T..T...S", ".S........S.", ".S........S.", "..S......S..", "....SSSS....", "R..........R",
	],
	# Heavyweight: a dark-handled metal kettlebell with a pale sheen and a rust
	# heart (more health) resting heavily on a bronze floor with sand dust.
	&"heavyweight": [
		"...DDDDDD...", "..DD....DD..", "..D......D..", ".MMMMMMMMMM.", "MMPMMMMMMMMM", "MPMRRMRRMMMM",
		"MMMRRRRRMMMM", "MMMMRRRMMMMM", ".MMMMRMMMMM.", "..MMMMMMMM..", "BBBBBBBBBBBB", "..SSSSSSSS..",
	],
	# Base-stat nodes (keyed by the node's stat id): a heart (Vitality),
	# a shield (Armour) and a lucky coin (Fortune).
	&"vitality": [
		"............", ".RRR...RRR..", "RPPRR.RRRRR.", "RPRRRRRRRRR.", "RRRRRRRRRRR.", "RRRRRRRRRRR.",
		".RRRRRRRRR..", "..RRRRRRR...", "...RRRRR....", "....RRR.....", ".....R......", "............",
	],
	&"armour": [
		"............", ".BBBBBBBBBB.", ".BMMMMMMPMB.", ".BMMMMMMMPB.", ".BMMMDDMMMB.", ".BMMDDDDMMB.",
		"..BMMDDMMB..", "..BMMMMMMB..", "...BMMMMB...", "....BMMB....", ".....BB.....", "............",
	],
	&"fortune": [
		"..........P.", "...BBBB..PSP", "..BSSSSB..P.", ".BSSPSSSB...", ".BSPSBBSB...", ".BSSSBSSB...",
		".BSSSBSSB...", ".BSSBBSSB...", "..BSSSSB....", "...BBBB.....", "......G.G...", ".......G....",
	],
	&"cure_capacity": [
		"....BBBB....", ".....SS.....", ".....SS.....", "....SSSS....", "...SGGGGS...", "..SGGGGGGS..",
		"..SGGGGGGS..", "..SGGGGGGS..", "..SGGGGGGS..", "...SSSSSS...", "............", "............",
	],
	&"starting_cure": [
		"....BBBB....", ".....SS.....", "....SSSS....", "...SGGGGS...", "..SGGPGGGS..", "..SGPPPGGS..",
		"..SGGPGGGS..", "..SGGGGGGS..", "...SSSSSS...", "............", "BBBBBBBBBBBB", "............",
	],
	&"insight": [
		"............", "............", "...SSSSSS...", "..S......S..", ".S..TTTT..S.", "S..TTPPTT..S",
		".S..TTTT..S.", "..S......S..", "...SSSSSS...", "............", "............", "............",
	],
	&"rerolls": [
		"............", "..SSSSSSS...", "..S.....S...", "..S.B...S...", "..S...B.S...", "..S.....S...",
		"..SSSSSSS...", "..........R.", ".R.......RR.", ".RR......R..", "..RRRRRRR...", "............",
	],
	&"passive_slots": [
		"............", ".BBBB..BBBB.", ".B..B..B..B.", ".B.TB..B..B.", ".BBBB..BBBB.", "............",
		"............", ".BBBB..BBBB.", ".B..B..B..B.", ".B..B..B..B.", ".BBBB..BBBB.", "............",
	],
	&"lock": [
		"............", "....SSSS....", "...S....S...", "...S....S...", "...S....S...", "..BBBBBBBB..",
		"..BDDDDDDB..", "..BDDSSDDB..", "..BDDSSDDB..", "..BDDDDDDB..", "..BBBBBBBB..", "............",
	],
	&"node": [
		"............", "............", "....BBBB....", "...B....B...", "..B..SS..B..", "..B.SSSS.B..",
		"..B.SSSS.B..", "..B..SS..B..", "...B....B...", "....BBBB....", "............", "............",
	],
}

static var _cache: Dictionary = {}


static func texture(icon_id: StringName) -> ImageTexture:
	var key := icon_id if MAPS.has(icon_id) else &"node"
	if _cache.has(key):
		return _cache[key]
	var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var rows: Array = MAPS[key]
	for y in range(mini(rows.size(), SIZE)):
		var row := String(rows[y])
		for x in range(mini(row.length(), SIZE)):
			var code := row[x]
			if COLORS.has(code):
				image.set_pixel(x, y, COLORS[code])
	var result := ImageTexture.create_from_image(image)
	_cache[key] = result
	return result


static func for_tree_node(kind: StringName, stat: StringName, passive: StringName) -> StringName:
	# The icon id of a character tree node.
	if kind == &"ultimate":
		return &"ultimate"
	if kind == &"passive":
		return passive if MAPS.has(passive) else &"node"
	return stat if MAPS.has(stat) else &"node"


static func for_shared_node(node_id: StringName) -> StringName:
	# A shared PASSIVE NODE shows its passive's own icon.
	var passive := SharedCatalog.passive_of(node_id)
	if passive != &"" and MAPS.has(PassiveCatalog.icon_id(passive)):
		return PassiveCatalog.icon_id(passive)
	var text := String(node_id)
	var suffix := StringName(text.substr(text.find(".") + 1)) if text.contains(".") else node_id
	match suffix:
		&"cure_capacity":
			return &"cure_capacity"
		&"starting_cure":
			return &"starting_cure"
		&"insight":
			return &"insight"
		&"rerolls":
			return &"rerolls"
		&"passive_slots":
			return &"passive_slots"
	return &"node"


static func icon_rect(icon_id: StringName, pixels: int = 36) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = texture(icon_id)
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = Vector2(pixels, pixels)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect
