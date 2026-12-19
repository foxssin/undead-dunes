extends RefCounted

# ---------------------------------------------------------------------------
# The skill tree, purchase dialog and loadout share the skills atlas.
# Every icon occupies a padded 12 x 12 region.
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
const ICONS := preload("res://assets/ui/skills/skills.tres")


static func texture(icon_id: StringName) -> Texture2D:
	return ICONS.regions.get(icon_id, ICONS.regions[&"node"]) as Texture2D


static func for_tree_node(kind: StringName, stat: StringName, passive: StringName) -> StringName:
	# The icon id of a character tree node.
	if kind == &"ultimate":
		return &"ultimate"
	if kind == &"passive":
		return passive if ICONS.regions.has(passive) else &"node"
	return stat if ICONS.regions.has(stat) else &"node"


static func for_shared_node(node_id: StringName) -> StringName:
	# A shared PASSIVE NODE shows its passive's own icon.
	var passive := SharedCatalog.passive_of(node_id)
	if passive != &"" and ICONS.regions.has(PassiveCatalog.icon_id(passive)):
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
