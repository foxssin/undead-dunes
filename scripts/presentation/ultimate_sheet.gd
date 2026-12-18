extends Resource

## A cell key packs kind, variant and frame (UltimatePixelArt.key_of).
## Open a named region to adjust it in Godot's atlas inspector.
@export var sheet: Texture2D
@export var regions: Dictionary[int, AtlasTexture] = {}
@export var pivots: Dictionary[int, Vector2] = {}
