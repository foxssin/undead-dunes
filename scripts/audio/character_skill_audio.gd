extends RefCounted

# ---------------------------------------------------------------------------
# CharacterSkillAudio: the run-owned router between SUCCESSFUL Character Skill
# / Bleeding Edge gameplay events and the existing GameAudio voice pool.
#
# PURE MODEL
# This script names no autoload, no node class and no scene, so it (and the
# effect models that only emit signals) stays compilable BEFORE the autoloads
# exist (SceneTree test entries preload it freely). The composed
# CombatController injects the only side effect: `sink`, a Callable
# func(id: StringName, pitch: float) -> bool, which is GameAudio.play_sfx in a
# real run (true = a voice really started). It is never a second playback
# engine: there is no queue, no timer and no deferred request; a report is
# either handed to GameAudio NOW or dropped NOW.
#
# OWNERSHIP OF THE CUES (sound IDs live in scripts/audio/sound_bank.gd)
#   routed here (CombatController owns the reports)
#     BLOOD_PATH        BloodTrail.trail_activated: once per dash, the first
#                       bleeding contact (primary OR inherited bleed)
#     POWDER_MARK       PowderMarks.mark_applied: a target FIRST becomes marked
#                       (never a renewal, never a duplicate contact)
#     POWDER_BLAST      PowderMarks.blast_executed: an explosion is RESOLVED in
#                       advance() (never at enqueue, never an overflow)
#     SHRAPNEL_SCATTER  ShrapnelField.shard_dropped: the FIRST successful drop
#                       of one regular trigger (attack id); refused drops
#                       (wall, no floor, flow, teardown) emit nothing
#     SHRAPNEL_STING    ShrapnelField.shard_struck: a shard really damages
#     BLEED_REND        CombatController.perform_melee: >= 1 ACCEPTED primary
#                       application in ONE swing (Enemy.apply_bleed == true)
#     BLEED_REND_INHERITED  BleedSpread.transfers grew in ONE advance step
#   played by Player itself (weapon-role replacements and readiness)
#     STEADY_READY      steady_ready false -> true
#     STEADY_SHOT       the consumed Steady Hand trigger's ONE base report
#     HARVEST_CHARGE    register_harvest_swing stored the charge
#     HARVEST_SWING     the consumed Harvest charge's ONE base swing sound
#
# BUNDLING (before GameAudio's own group interval/voice limits)
#   per physics frame  one request per cue and frame (several marks, blasts,
#                      shard hits or swings resolving in the same step are one
#                      cue)
#   per trigger        SHRAPNEL_SCATTER keys on the trigger's attack id: the
#                      remaining shards of that trigger are silent. Only the
#                      last RECENT_TRIGGERS ids are remembered (bounded ring).
# FLOW GATE: a report is dropped (counted in `gated`) unless the run still
# accepts same-frame events and is not secured: no cue after a result, during
# pause/travel teardown, or in the secured finale.
# clear() (area travel, secured finale) forgets every frame stamp and trigger
# id; counters stay for diagnostics. The router holds no node or actor.
#
# COUNTERS (validation; gameplay never reads them), per cue ID:
#   events     successful gameplay events reported
#   gated      dropped by the flow gate
#   bundled    merged into an earlier request of the same frame/trigger
#   requested  handed to GameAudio (attempted voices)
#   started    GameAudio actually started a voice (requested - started =
#              group interval, voice limit or full-pool refusals)
# ---------------------------------------------------------------------------

const BLOOD_PATH := &"blood_path_rush"
const POWDER_MARK := &"powder_mark_set"
const POWDER_BLAST := &"powder_blast"
const SHRAPNEL_SCATTER := &"shrapnel_scatter"
const SHRAPNEL_STING := &"shrapnel_sting"
const BLEED_REND := &"bleed_rend"
const BLEED_REND_INHERITED := &"bleed_rend_inherited"
const STEADY_READY := &"steady_ready"
const STEADY_SHOT := &"steady_shot"
const HARVEST_CHARGE := &"harvest_charge"
const HARVEST_SWING := &"harvest_swing"
# The existing Hot Barrel report pitch (a lower, heavier one shot sound).
const HOT_SHOT_PITCH := 0.78
# Routed cues (CombatController) and Player-owned cues.
const ROUTED_CUES: Array[StringName] = [BLOOD_PATH, POWDER_MARK, POWDER_BLAST, SHRAPNEL_SCATTER, SHRAPNEL_STING,
	BLEED_REND, BLEED_REND_INHERITED]
const PLAYER_CUES: Array[StringName] = [STEADY_READY, STEADY_SHOT, HARVEST_CHARGE, HARVEST_SWING]
const RECENT_TRIGGERS := 8

var sink: Callable = Callable()
var events: Dictionary = {}
var gated: Dictionary = {}
var bundled: Dictionary = {}
var requested: Dictionary = {}
var started: Dictionary = {}
var clears: int = 0
# cue -> physics frame of its last request (bounded by the cue set).
var _last_frame: Dictionary = {}
# The last RECENT_TRIGGERS attack ids that already produced SHRAPNEL_SCATTER.
var _recent_triggers := PackedInt64Array()


static func all_cues() -> Array[StringName]:
	var result: Array[StringName] = []
	result.append_array(ROUTED_CUES)
	result.append_array(PLAYER_CUES)
	return result


func report(cue: StringName, frame: int, flow: RunFlow, trigger_id: int = 0) -> bool:
	# One SUCCESSFUL gameplay event (see OWNERSHIP). Returns true only when a
	# voice really started.
	_bump(events, cue)
	if flow != null and (flow.secured or not flow.accepts_same_frame_events()):
		_bump(gated, cue)
		return false
	if trigger_id > 0:
		if _recent_triggers.has(trigger_id):
			_bump(bundled, cue)
			return false
		_recent_triggers.append(trigger_id)
		while _recent_triggers.size() > RECENT_TRIGGERS:
			_recent_triggers.remove_at(0)
	elif int(_last_frame.get(cue, -1)) == frame:
		_bump(bundled, cue)
		return false
	_last_frame[cue] = frame
	_bump(requested, cue)
	var played := false
	if sink.is_valid():
		played = bool(sink.call(cue, 1.0))
	if played:
		_bump(started, cue)
	return played


func clear() -> void:
	# Area travel / secured finale: no identity of the old area survives.
	clears += 1
	_last_frame.clear()
	_recent_triggers.clear()


func remembered_triggers() -> int:
	return _recent_triggers.size()


func count(table: Dictionary, cue: StringName) -> int:
	return int(table.get(cue, 0))


func snapshot() -> Dictionary:
	# Plain copies for diagnostics.
	return {"events": events.duplicate(), "gated": gated.duplicate(), "bundled": bundled.duplicate(),
		"requested": requested.duplicate(), "started": started.duplicate(), "clears": clears,
		"remembered_triggers": _recent_triggers.size()}


func _bump(table: Dictionary, cue: StringName) -> void:
	table[cue] = int(table.get(cue, 0)) + 1
