class_name ChoiceArtwork
extends Resource

# ---------------------------------------------------------------------------
# ChoiceArtwork: OPTIONAL card artwork for the level-up, oasis and mutation
# choice cards, keyed by STABLE id (never by the card slot of an offer).
#
# HOW AN ARTIST ADDS ART (no gameplay code edit)
#   1. Import the Texture2D into the project.
#   2. EITHER assign it to the definition's own `artwork` field in the
#      Inspector (UpgradeDefinition, BlessingDefinition, MutationDefinition;
#      the same pattern as CharacterDefinition.portrait),
#   3. OR open data/ui/choice_artwork.tres and add an entry to `by_id`:
#      key = the stable id as a StringName (e.g. &"long_reach", &"offering",
#      &"swift_sands", &"infected_arm", &"decline"), value = the texture. This
#      is also the only place for choices without a definition resource
#      (the six instant oasis rewards and the mutation decline card, stable
#      id &"decline": "Remain Human" / "No further mutation").
# Lookup order (texture_for): this table first (a deliberate override), then
# the definition's own `artwork`, else null. null keeps the reserved frame
# genuinely EMPTY: no placeholder icon, question mark or text is drawn.
#
# The ids of the three families never overlap (upgrade ids, oasis option /
# blessing ids, mutation ids + "decline"; checked by
# tests/regression/upgrade_readability.gd). The resource is read-only at
# runtime: menus only read it, nothing writes gameplay state into it.
# ---------------------------------------------------------------------------

const DEFAULT_PATH := "res://data/ui/choice_artwork.tres"

# StringName id -> Texture2D. Empty by default (no shipped artwork yet).
@export var by_id: Dictionary = {}


func texture_for(id: StringName, definition_artwork: Texture2D = null) -> Texture2D:
	var override: Variant = by_id.get(id, by_id.get(String(id), null))
	if override is Texture2D:
		return override
	return definition_artwork


static func load_default() -> ChoiceArtwork:
	# The shared table, or an empty one if the file is missing (never crash a
	# menu over optional art).
	if ResourceLoader.exists(DEFAULT_PATH):
		var loaded := load(DEFAULT_PATH) as ChoiceArtwork
		if loaded != null:
			return loaded
	return ChoiceArtwork.new()
