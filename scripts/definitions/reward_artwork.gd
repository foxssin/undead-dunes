class_name RewardArtwork
extends Resource

# ---------------------------------------------------------------------------
# RewardArtwork: OPTIONAL artwork of the reward reveal (Reward Presentation),
# keyed by STABLE id. The shipped table (data/ui/reward_artwork.tres) is EMPTY:
# every slot shows its reserved, empty frame until an artist assigns a
# Texture2D. Nothing here is generated, traced or drawn as a stand-in icon.
#
# HOW AN ARTIST ADDS ART (no gameplay code edit)
#   1. Import the Texture2D (pixel art: nearest filtering is applied by the
#      slot itself; any aspect ratio is letterboxed, never stretched).
#   2. Open data/ui/reward_artwork.tres and add an entry to `by_id`:
#      key = the stable id as a StringName, value = the texture.
# STABLE IDS
#   hero art (the large central slot, 1:1, shown at 96..176 logical px)
#     chest.reward                 reward chest summary (non-boss producers)
#     chest.boss                   boss reward chest summary
#     unlock.world.<map id>        e.g. unlock.world.necropolis
#     unlock.ultimate.<id>         e.g. unlock.ultimate.sun_lance
#     unlock.character.<id>        e.g. unlock.character.desert_reaper
#   card icons (1:1, shown at 48..64 logical px)
#     card.level  card.cure_healed  card.cure_stored  card.cure_full
#     card.cure_slot  card.blessing
#   related achievement strip (1:1, 40..48 logical px)
#     achievement.<achievement id>
# LOOKUP ORDER (texture_for): this table first (a deliberate override), then
# the content's OWN existing art field, else null (empty frame):
#   card.blessing          BlessingDefinition.artwork
#   unlock.character.<id>  CharacterDefinition.portrait
#   achievement.<id>       AchievementDefinition.display_icon(true): the
#                          achieved art of its pair, else its one-icon fallback
# Ultimates, worlds, chests and the generic cards have no art field of their
# own; only this table can give them art.
# The resource is read-only at runtime: the reveal only reads it and never
# writes gameplay or profile state into it.
# ---------------------------------------------------------------------------

const DEFAULT_PATH := "res://data/ui/reward_artwork.tres"

# StringName id -> Texture2D. Empty by default (no shipped artwork yet).
@export var by_id: Dictionary = {}


func texture_for(id: StringName, definition_artwork: Texture2D = null) -> Texture2D:
	var override: Variant = by_id.get(id, by_id.get(String(id), null))
	if override is Texture2D:
		return override
	return definition_artwork


static func load_default() -> RewardArtwork:
	# The shared table, or an empty one if the file is missing (optional art
	# never breaks a reveal).
	if ResourceLoader.exists(DEFAULT_PATH):
		var loaded := load(DEFAULT_PATH) as RewardArtwork
		if loaded != null:
			return loaded
	return RewardArtwork.new()
