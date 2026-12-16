extends RefCounted

# Test-only progression catalogs with a starting world whose content is NOT
# ready. The shipped Necropolis is playable; suites that guard the
# "registered but in development" behaviour (world_in_development refusals,
# "Unlocked - In development" cards, IN DEVELOPMENT reveals, the fallback
# banner) use this genuinely unready copy instead of the shipped data.
#
#   unready_copy(map)               a duplicate of `map` with content_ready
#                                   false and no home area (the shipped
#                                   resource is never modified)
#   catalog_with_unready(shipped)   the shipped catalog (same achievements and
#                                   unlock rules) whose Necropolis entry is
#                                   that unready copy: same id, name, hint and
#                                   unlock rule, so every text stays the same
# Hand the catalog to GameProgress.begin_debug_lease({"catalog": ...}) or to
# RunEntryPolicy.check directly. Preloaded by suites; never by production.

const NECROPOLIS_ID := &"necropolis"


static func unready_copy(map: MapDefinition) -> MapDefinition:
	var copy := map.duplicate() as MapDefinition
	copy.content_ready = false
	copy.home_area = null
	return copy


static func catalog_with_unready(shipped: ProgressionCatalog, map_id: StringName = NECROPOLIS_ID) -> ProgressionCatalog:
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	catalog.unlocks = shipped.unlocks.duplicate()
	var maps: Array[MapDefinition] = []
	for map in shipped.starting_maps:
		maps.append(unready_copy(map) if map != null and map.id == map_id else map)
	catalog.starting_maps = maps
	return catalog
