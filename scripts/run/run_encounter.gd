class_name RunEncounter
extends Node

# ---------------------------------------------------------------------------
# RunEncounter: the contract of an AUTHORED, map- or area-specific encounter.
#
# Encounters are child nodes of the Arena's "Encounters" node in the arena
# scene (or an inherited/alternative arena scene). The generic Arena never
# names a concrete encounter, area or reward. It only:
#   1. binds the shared EncounterContext once during _ready (bind_context),
#   2. advances every encounter in each PLAYING frame (advance), after the
#      boss director and before the spawn director, exactly once per frame,
#   3. asks every encounter for blockers (travel, interaction, optional
#      summon, scheduled boss advance) and combines the first non-empty one,
#   4. tells every encounter about a completed area swap (on_area_entered),
#   5. calls on_run_result() when a result is decided,
#   6. forwards milestone_committed to the run's meta-progression record,
#   7. registers the encounter's optional paused choice (get_modal(), an
#      EncounterModal) like any other modal; the encounter opens it through
#      EncounterContext.request_modal,
#   8. adds the encounter's reserved_points() to the run's reserved event
#      spaces (placements of chests, Insight stations and other encounters
#      keep clear of them),
#   9. combines activity_block_reason() of every OTHER encounter for an
#      encounter that asks EncounterContext.activity_block_reason(self)
#      before starting its own scripted combat activity (mutual exclusion of
#      scripted encounters without naming them),
#  10. in a world with Insight encounters (MapDefinition.insight_encounters)
#      shows the first non-null insight_objective() under the Insight rank.
# Teardown is the node's own lifetime: the encounter is freed with the arena.
#
# MILESTONES (meta progression)
# An encounter that completes a VERIFIED, once-per-run objective calls
# commit_milestone(id[, subject]) right after it reserved (and, where it
# grants one, committed) its own reward, never for an aborted, failed,
# cancelled or debug-skipped outcome. The id must be listed in
# ProgressMetrics.MILESTONES (with a subject when that table requires one,
# for example the identity of a Forgotten Shelter visit); the Arena forwards
# both without naming them, and GameProgress decides what they count toward.
#
# area_id binds the encounter to an area id from the AreaDefinitions. The
# base class answers "not here" for every other area, so encounters never
# need an Arena-side area check. An empty id means "every area".
#
# All default answers are neutral, so an encounter only overrides what it
# actually changes. Encounter state is per run (one node per arena), which is
# why area swaps cannot reset progress or repeat rewards.
# ---------------------------------------------------------------------------

signal milestone_committed(milestone_id: StringName, subject: StringName)

@export var area_id: StringName = &""

var context: EncounterContext


func bind_context(value: EncounterContext) -> void:
	context = value
	_on_bound()


# Report a verified once-per-run objective (see MILESTONES above).
func commit_milestone(milestone_id: StringName, subject: StringName = &"") -> void:
	milestone_committed.emit(milestone_id, subject)


# The encounter's own paused choice, or null (the default: none).
func get_modal() -> EncounterModal:
	return null


func is_in_bound_area() -> bool:
	return context != null and (area_id == &"" or context.current_area() == area_id)


# Called once after bind_context(); build UI here (the HUD exists already).
func _on_bound() -> void:
	pass


func advance(_delta: float) -> void:
	pass


func on_area_entered(_area: StringName) -> void:
	pass


# false: the scheduled boss director must wait for this frame.
func allows_boss_advance() -> bool:
	return true


# A non-empty AreaTravelModel-style reason seals the current portal.
func travel_block_reason() -> StringName:
	return &""


# Caption shown on a portal sealed by this encounter (source message).
func sealed_portal_caption() -> String:
	return ""


# Source message shown when an Insight interaction is refused.
func interaction_block_reason() -> String:
	return ""


# Source message shown on a refused optional-boss summon card.
func summon_block_reason() -> String:
	return ""


# Source message (translated where shown) while this encounter runs a
# SCRIPTED COMBAT ACTIVITY that must not overlap another one (an accepted
# route with its waves, a telegraphed ring). "" = nothing running. Other
# encounters read the combined answer through
# EncounterContext.activity_block_reason(self) and DEFER their own start;
# nothing is cancelled by it. Never consulted for Insight, travel or summons.
func activity_block_reason() -> String:
	return ""


# true while this encounter owns ordinary arrivals (debug spawning toggle).
func owns_spawning() -> bool:
	return false


# A SHORT LocText descriptor for the HUD's Insight line (an Insight quest
# owned by this encounter), or null (the default: nothing to show).
func insight_objective() -> Variant:
	return null


func on_run_result() -> void:
	pass


# World points of this encounter's own event spaces in the CURRENT area that
# other placements (reward chests, Insight stations, other encounters) keep
# clear of. Default: none.
func reserved_points() -> Array[Vector3]:
	return []


func snapshot() -> Dictionary:
	return {}


func debug_defeat_wave() -> bool:
	return false
