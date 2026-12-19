extends Resource

## A presentation-only catalog entry. An empty ID always means the default art.
@export var id: StringName
@export var character: StringName
@export_enum("weapon", "outfit") var slot: String
@export_enum("common", "rare", "epic", "legendary") var rarity: String
@export_enum("shop", "achievement", "challenge") var source: String
@export var condition: StringName
@export_range(0, 1000000) var price: int
@export_color_no_alpha var tint := Color.WHITE
@export var placeholder := true
## Optional outfit-specific bust. Weapons never change the hero portrait.
@export var portrait: Texture2D
