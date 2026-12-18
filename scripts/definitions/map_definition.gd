class_name MapDefinition
extends Resource

# ---------------------------------------------------------------------------
# MapDefinition: per-map rules that used to be hardcoded inside arena.gd.
#
# CURRENT SCOPE (deliberately small)
# - which enemy variants appear, and when (spawn_stages)
# - which music cue the arena requests (music_cue; empty = no arena music)
# AreaDefinition references this map's spawn mix and a separate visual scene.
# AreaController swaps that visual under AreaRoot while the SAME Arena and
# run models stay alive. Ground and lighting belong to scenes/areas/; spawn
# markers remain under Arena/SpawnPoints. Arena.map is the surface fallback.
# To add an area, register an AreaDefinition with its visual scene/map and
# portal metadata; do not duplicate the whole arena or reset its run state.
#
# STABLE ID (meta progression)
# `id` names this spawn-rule/music resource for unlock rules and run facts
# (&"desert_dunes", &"necropolis", &"sunken_cistern"). It is NOT an
# AreaDefinition.id (&"surface", &"cistern", &"necropolis" name the areas of
# a live run) and it does not make a map selectable. Only maps listed in
# ProgressionCatalog.starting_maps are starting worlds: the Desert Dunes and
# the Necropolis.
#
# CONTENT READINESS (docs/ARCHITECTURE.md "Gravebound Pursuer")
# `content_ready` separates "this world exists and can be PLAYED" from "the
# player EARNED it" (UnlockDefinition). A registered world whose content does
# not exist yet keeps content_ready = false: it may be unlocked and listed
# ("Unlocked - In development"), but RunEntryPolicy refuses to start it and
# no fallback ever silently replaces it. Every shipped starting world is
# content-ready today. `locked_hint` is the message key of the sentence shown
# while it is still locked (selection status, translated at display).
#
# STARTING WORLD ROUTING (docs/ARCHITECTURE.md "Necropolis")
# `home_area` is the AreaDefinition a run of this world BEGINS in. Null keeps
# the Arena's own home area (the Desert surface with its quicksand portal).
# The home area must not reference this map back (Godot resources cannot load
# cycles): an area with an empty `map` uses the run's starting map.
# Every starting world hosts every run mode; a world without the hunter gets
# the regular boss as its Survive 15 Min finale (BossDirector REGULAR
# FINALE). `insight_sites` false: the world has no Insight
# stations or Insight quest, so the run never builds, hints or offers them.
# `loading_message` is the message key of the run-entry loading screen line
# (empty = the default "prompt.preparing_dunes").
#
# WORLD INSIGHT ENCOUNTERS (docs/ARCHITECTURE.md "The Forgotten King")
# `insight_encounters` true: the world's own authored encounters read the
# run's permanent Insight rank (the Necropolis royal tombs of the Forgotten
# King) in modes with optional events; the HUD then shows the rank with that
# encounter's objective. It never enables the Desert stations (insight_sites).
# `optional_boss` names this world's OPTIONAL boss (null keeps the director's
# default, the Thirsting Saint). The Arena hands it to BossDirector BEFORE
# configure(), so the one optional event kind spawns it; its reward is the
# generic optional-boss chest without the Saint's milestone.
# ---------------------------------------------------------------------------

@export var id: StringName = &""
@export var display_name: String = "world.map"
@export var content_ready: bool = true
@export var locked_hint: String = ""
@export_group("Starting world")
@export var home_area: AreaDefinition
@export var insight_sites: bool = true
@export var insight_encounters: bool = false
@export var optional_boss: BossDefinition
@export var loading_message: String = ""
@export_group("")
# Stages may be listed in any order; the latest start_time <= elapsed wins.
# The stages are read by the points-budget SpawnDirector
# (scripts/director/spawn_budget.gd): a stage UNLOCKS variants and gives
# their relative weights; how OFTEN anything arrives is the director's
# income (DirectorRules), and each variant's EnemyDefinition.spawn_cost.
# Desert Dunes: Walkers; Runners from 60 s; Jackals from 90 s; Tanks from
# 120 s; Bloated Zombies from 165 s; a heavier late mix from 240 s.
@export var spawn_stages: Array[EnemySpawnStage] = []
# Music cue ID from scripts/audio/sound_bank.gd. Empty keeps the arena quiet
# apart from sound effects (the title theme fades out when a run begins).
# Desert Dunes uses &"desert_combat", the looping arena theme.
@export var music_cue: StringName = &""
# Music cue of this world's REGULAR boss events (scheduled bosses, Survive 15
# Min midbosses and the REGULAR FINALE substitute), in every area of the run.
# Empty keeps the boss definition's own cue (&"boss_battle"). Optional and
# hunter bosses always keep their own cues. The Necropolis uses &"gravekeeper".
@export var regular_boss_music_cue: StringName = &""
# This world's REGULAR boss (scheduled Endless bosses, the Survive 5 Min
# finale, both Survive 15 Min midbosses and the REGULAR FINALE substitute).
# The Arena hands it to BossDirector.boss_definition BEFORE configure(), so
# the director's ONE regular slot spawns it with the unchanged timing,
# priority, retry, kill, chest, victory and stage contracts. Null keeps the
# director's default, the Dune Abomination (the Desert Dunes). The Necropolis
# uses the Gravekeeper (data/bosses/gravekeeper.tres). Optional and hunter
# bosses are never chosen here.
@export var regular_boss: BossDefinition
# Optional rescue carrier body. Null preserves the surface Tank.
@export var rescue_enemy: EnemyDefinition
# Optional Necromancer pressure of this world: a NecromancerPlan
# (scripts/definitions/necromancer_plan.gd, preloaded by path, hence typed
# Resource). Null = no Necromancer; only the Necropolis sets one.
@export var necromancer_plan: Resource
# Optional Demi-mutated Reaper arrivals of this world: a DemiReaperPlan
# (scripts/definitions/demi_reaper_plan.gd, preloaded by path, hence typed
# Resource). Null = no Reaper; only the Necropolis sets one.
@export var demi_reaper_plan: Resource
# Optional Endless procession horde of this world: a NecropolisHordePlan
# (scripts/definitions/necropolis_horde_plan.gd, preloaded by path, hence typed
# Resource). Null = no horde; only the Necropolis sets one.
@export var horde_plan: Resource
# WORLD ENCOUNTERS: authored RunEncounter scenes (a root node with a
# RunEncounter script) this world adds to the arena's Encounters node at run
# start, before encounters are bound. They follow every encounter rule: bound
# only in modes with optional events (Endless), and limited to their own
# area_id. Empty = nothing added (the Desert Dunes). The Necropolis adds the
# Cursed Sarcophagus, the Soul Altar, the Catacombs entrance and, last, the
# Forgotten King's royal tombs (scenes/encounters/).
@export var encounters: Array[PackedScene] = []
# WORLD TIMELINES: this world's own Timed Survival timelines. Null keeps the
# arena's shared ones (the Desert Dunes). The Necropolis replaces the Desert
# beats (Runner ring, Cursed Obelisk, Carrion flock) with its Death March
# (data/run/necropolis_timed_events.tres, necropolis_survival15_timed_events.tres).
@export var timed_schedule: TimedEventSchedule
@export var timed_schedule_15: TimedEventSchedule


func get_stage(elapsed: float) -> EnemySpawnStage:
	var best: EnemySpawnStage = null
	for stage in spawn_stages:
		if stage == null or stage.start_time > elapsed:
			continue
		if best == null or stage.start_time >= best.start_time:
			best = stage
	return best


func choose_enemy(elapsed: float, roll: float) -> EnemyDefinition:
	# Returning null is allowed: Enemy falls back to its default Walker data.
	var stage := get_stage(elapsed)
	return stage.choose(roll) if stage != null else null
