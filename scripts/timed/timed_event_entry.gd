class_name TimedEventEntry
extends Resource

# ---------------------------------------------------------------------------
# TimedEventEntry: ONE authored event of a LIST timeline (Survive 15 Min).
# A TimedEventSchedule with a non-empty `entries` list is a list timeline
# (Survive 15 Min, data/run/survival15_timed_events.tres); an empty list keeps
# the original three-event Survive 5 Min timeline built from the schedule's
# own fields (unchanged).
#
# FIELDS
#   id            stable, unique event id ("runner_ring_1"); repeated kinds
#                 therefore never share a phase, a reservation or a reward
#   kind          RING / OBELISK / VULTURES / ANNOUNCE / DEATH_MARCH (the
#                 Necropolis formation sweep; see TimedEventSchedule
#                 "Death March"). Values are appended, never renumbered.
#   time          active seconds at which the event is due
#   close_seconds OBELISK: an UNRESOLVED circle sinks at this active time
#                 (< 0 = only the finale closes it). A summoned guardian
#                 cohort is never closed by it.
#   ring_count    RING: Runners on the ring (0 = the schedule's ring_count)
#   vulture_subwaves / vulture_per_subwave / vulture_max_alive
#                 VULTURES overrides (0 = the schedule's value); bounded by
#                 TimedEventSchedule's absolute limits
#   reward_key    OBELISK: the chest key ("" = "timed_obelisk:<id>"); unique
#                 per obelisk so two obelisks never share a payout
# Read-only data; TimedEventSchedule.sanitized() copies and clamps it.
# ---------------------------------------------------------------------------

enum Kind { RING, OBELISK, VULTURES, ANNOUNCE, DEATH_MARCH }

@export var id: StringName = &""
@export var kind: Kind = Kind.RING
@export var time: float = 0.0
@export var close_seconds: float = -1.0
@export var ring_count: int = 0
@export var vulture_subwaves: int = 0
@export var vulture_per_subwave: int = 0
@export var vulture_max_alive: int = 0
@export var reward_key: String = ""


func sanitized_copy(max_ring: int, max_subwaves: int, max_per_subwave: int, max_alive: int) -> TimedEventEntry:
	var copy := TimedEventEntry.new()
	copy.id = id
	copy.kind = kind
	copy.time = clampf(time, 1.0, 3600.0) if is_finite(time) else 1.0
	copy.close_seconds = close_seconds if is_finite(close_seconds) and close_seconds > copy.time else -1.0
	copy.ring_count = clampi(ring_count, 0, max_ring)
	if copy.ring_count > 0:
		copy.ring_count = maxi(copy.ring_count, 6)
	copy.vulture_subwaves = clampi(vulture_subwaves, 0, max_subwaves)
	copy.vulture_per_subwave = clampi(vulture_per_subwave, 0, max_per_subwave)
	copy.vulture_max_alive = clampi(vulture_max_alive, 0, max_alive)
	copy.reward_key = reward_key.strip_edges()
	if copy.kind == Kind.OBELISK and copy.reward_key.is_empty():
		copy.reward_key = "timed_obelisk:%s" % String(id)
	return copy


func kind_name() -> String:
	return Kind.keys()[kind]
