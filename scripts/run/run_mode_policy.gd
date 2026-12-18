class_name RunModePolicy
extends RefCounted

# ---------------------------------------------------------------------------
# RunModePolicy: the ONE place that says what a run MODE switches on or off.
#
# The Arena builds one policy from RunSession.selected_mode in _ready() and
# hands plain flags to the owners (no controller compares mode ids or strings
# itself). Restart reloads the arena, so every restart rebuilds the policy
# from the persisted menu choice.
#
#   ENDLESS          everything as before: scheduled bosses, optional events
#                    (Cistern travel/trial, Oasis, Insight sites, the optional
#                    Saint summon, authored encounters such as the Forgotten
#                    Shelter) and every upgrade, at the real director clock.
#                    No authored Timed timeline, no secured finale.
#   SURVIVAL         "Timed Survival" (Survive 5 Min): its OWN authored
#                    timeline (TimedEventSchedule, scripts/timed/) and a real
#                    finale boss (the victory needs the finale kill, not
#                    only the timer).
#     optional       OFF. No Endless producer starts: the
#     events         quicksand portal is never discovered (no Cistern
#                    travel/trial/reward), the OasisField never places a site,
#                    Insight sites are never built and cannot be interacted
#                    with, the optional Saint summon is refused and authored
#                    Endless encounters (Forgotten Shelter ...) are never bound.
#     timeline       ON (timed_events): 90 s Runner ring, 150 s optional Cursed
#                    Obelisk + guardian elites, 225 s Carrion Vulture wave,
#                    owned by TimedEventController (scripts/timed/).
#     finale         ON (scheduled_boss_events): the BossSchedule holds its
#                    single Survival event with finale_lead_seconds = 0, so the
#                    regular boss's warning (Dune Abomination; the Necropolis
#                    Gravekeeper) starts at survival_duration
#                    (300 s). The Endless slot table is NOT used (the schedule
#                    is in Survival mode: one event, retry if lost).
#     victory        the genuine finale kill, never the timer alone
#                    (BossSchedule.survival_requirement_met: time reached AND
#                    the finale slain). secured_finale: that kill enters the
#                    RunFlow SECURED phase (finale reward chest, explicit
#                    finish) instead of an immediate result.
#     upgrades       every upgrade whose stats contain an EXCLUDED STAT
#                    (insight_rank = Dune Sight) is never eligible: not in
#                    offers, not accepted at the apply() boundary, never part
#                    of the "is the build exhausted?" question.
#     pacing         the SpawnDirector's pacing clock runs at PACING x active
#                    time (2.0): the spawn STAGE, the points INCOME and the
#                    cost-weighted MIXTURE use pacing time, so 60 s of Survival
#                    spawns like 120 s of Endless. At t = 0 both clocks are 0,
#                    so the initial spawn rate is unchanged (accelerated
#                    progression, not a permanent 2x burst). Health, elite
#                    chance, XP, rescue health, the HUD difficulty number, the
#                    run/achievement clock and the survival timer keep the REAL
#                    active time. Caps, per-tick limits, the reserve bank and
#                    pause behaviour are untouched.
#   SURVIVAL_15      "Survive 15 Min" (APPENDED mode id 2).
#                    The same shared owners as Timed Survival, configured by
#                    explicit flags (never by a blanket is_survival test):
#     optional       OFF exactly like Survival 5 (no Cistern/quicksand, Oasis,
#     events         Insight sites/quest/offers, Saint, Caravan, Endless ring);
#                    Dune Sight excluded; ONE Cure slot (the second slot stays
#                    Cistern-exclusive and is never granted here).
#     timeline       ON with its OWN list data (timeline = &"survival15",
#                    data/run/survival15_timed_events.tres): rings, two
#                    optional obelisks with unique ids/reward keys, two
#                    Vulture waves, the 14:30 Pursuer announcement.
#     bosses         survival_seconds = 900. midboss_times 300 / 600: the Dune
#                    Abomination (role stage 1) and the ESCALATED Abomination
#                    (role stage 2, Grave Quake); in the Necropolis the
#                    Gravekeeper and its own modest stage-2 escalation
#                    (MapDefinition.regular_boss). A midboss that could only
#                    start after midboss_latest_start (13:30) is skipped
#                    visibly without reward. The FINALE is the existing
#                    Gravebound Pursuer (BossDirector HUNTER kind) due at 900
#                    (hunter_finale), with the director's bounded retries; a
#                    world without the hunter (the Necropolis) fills that same
#                    finale slot with the regular boss (BossDirector REGULAR
#                    FINALE; the Arena swaps hud_objective for its own text).
#     victory        only the accepted death of THE finale actor spawned for
#                    this finale (BossSchedule plan finale_settled); never the
#                    timer, never dead midbosses. secured_finale as Survival 5.
#     pacing         director clock x1 (real active time), NOT the Survival 5 x2.
#     progression    progress_mode &"survival15": its own victory metric and
#                    achievement; never Survival 5 victories or the Endless best
#                    time. A Pursuer finale kill is a verified hunter fact
#                    (the existing Necropolis path; ProgressRun validates the
#                    mode); a regular finale kill never is.
# ---------------------------------------------------------------------------

# Mirrors RunSession.Mode (ENDLESS 0, SURVIVAL 1, SURVIVAL_15 2). The autoload
# is not named here so this model also compiles in CLI test scripts before
# autoloads exist; tests/regression/timed_survival.gd and
# tests/regression/survival15_models.gd assert the values stay equal.
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const MODE_SURVIVAL_15 := 2
# Progression mode ids (mirror ProgressMetrics.MODE_*; literal here so this
# model has no dependency on the progression scripts).
const PROGRESS_ENDLESS := &"endless"
const PROGRESS_SURVIVAL := &"survival"
const PROGRESS_SURVIVAL_15 := &"survival15"
# Timeline data selectors (the Arena maps them to its exported schedules).
const TIMELINE_SURVIVAL := &"survival5"
const TIMELINE_SURVIVAL_15 := &"survival15"
# Survive 15 Min plan numbers (approved scope; research figures are design
# hypotheses, not measurements).
const SURVIVAL_15_SECONDS := 900.0
const SURVIVAL_15_MIDBOSSES := [300.0, 600.0]
const SURVIVAL_15_LATEST_MIDBOSS_START := 810.0
const SURVIVAL_15_FINALE_RELIEF := 20.0
const SURVIVAL_15_MIDBOSS_ATTEMPTS := 3
# Director pacing multiplier of Timed Survival (see pacing above).
const SURVIVAL_PACING_SCALE := 2.0
# Stat keys whose upgrades a mode may exclude. insight_rank is the only
# perception stat (Dune Sight).
const INSIGHT_STAT := "insight_rank"

var mode: int = 0
# Scheduled boss events (the Endless slots / the Survival finale).
var scheduled_boss_events := true
# Optional events: area travel (Cistern), Oasis, Insight sites, the optional
# summon and authored RunEncounters.
var optional_events := true
# Upgrades whose stats include an excluded stat are never eligible.
var excluded_upgrade_stats := PackedStringArray()
# SpawnDirector pacing clock multiplier (1.0 = real active time).
var director_pacing_scale := 1.0
# The authored Timed Survival timeline (TimedEventController).
var timed_events := false
# Seconds before survival_duration at which the Survival finale warning
# starts; < 0 keeps BossEventRules.survival_lead_seconds.
var finale_lead_seconds := -1.0
# The finale kill enters RunFlow SECURED (reward chest + explicit finish)
# instead of an immediate result.
var secured_finale := false
# The guaranteed 15-minute hunter (Gravebound Pursuer): ENDLESS only; the
# BossDirector additionally requires the map named by
# BossEventRules.hunter_map_id. Timed Survival stays exactly as shipped.
var hunter_event := true
# A timed victory (timer reached AND the finale slain): Survival 5 and 15.
var timed_victory := false
# >= 0 replaces the Arena's survival_duration export (Survive 15 Min: 900).
var survival_seconds := -1.0
# The finale is the director's HUNTER event (Survive 15 Min only).
var hunter_finale := false
# Midboss plan (Survive 15 Min): REGULAR events at these active seconds.
var midboss_times := PackedFloat64Array()
var midboss_latest_start := -1.0
var finale_relief_seconds := 0.0
var midboss_max_attempts := 0
# Bonus levels in a genuine regular/midboss chest (Endless 1, Survival 5 0).
var scheduled_boss_chest_levels := 1
# Legacy policy flag (boss-chest Insight). Shared progression: no
# gameplay reads it; the boss chest level is never Insight-eligible
# (Insight is the permanent shared node). Kept as plain policy data so the
# mode table and its tests stay comparable.
var boss_chest_insight := true
# The timeline data (TIMELINE_*; &"" = none).
var timeline: StringName = &""
# ProgressRun mode id (PROGRESS_*).
var progress_mode: StringName = PROGRESS_ENDLESS
# HUD objective source message (&"" = the HUD's own Endless/Survival text).
var hud_objective := ""


static func for_mode(selected_mode: int) -> RunModePolicy:
	var policy := RunModePolicy.new()
	policy.mode = selected_mode
	if selected_mode == MODE_SURVIVAL:
		policy.scheduled_boss_events = true
		policy.optional_events = false
		policy.excluded_upgrade_stats = PackedStringArray([INSIGHT_STAT])
		policy.director_pacing_scale = SURVIVAL_PACING_SCALE
		policy.timed_events = true
		policy.finale_lead_seconds = 0.0
		policy.secured_finale = true
		policy.hunter_event = false
		policy.timed_victory = true
		policy.scheduled_boss_chest_levels = 0
		policy.boss_chest_insight = false
		policy.timeline = TIMELINE_SURVIVAL
		policy.progress_mode = PROGRESS_SURVIVAL
	elif selected_mode == MODE_SURVIVAL_15:
		policy.scheduled_boss_events = true
		policy.optional_events = false
		policy.excluded_upgrade_stats = PackedStringArray([INSIGHT_STAT])
		# x1: the real active clock (NOT the Survival 5 x2).
		policy.director_pacing_scale = 1.0
		policy.timed_events = true
		policy.finale_lead_seconds = 0.0
		policy.secured_finale = true
		policy.hunter_event = true
		policy.timed_victory = true
		policy.survival_seconds = SURVIVAL_15_SECONDS
		policy.hunter_finale = true
		policy.midboss_times = PackedFloat64Array(SURVIVAL_15_MIDBOSSES)
		policy.midboss_latest_start = SURVIVAL_15_LATEST_MIDBOSS_START
		policy.finale_relief_seconds = SURVIVAL_15_FINALE_RELIEF
		policy.midboss_max_attempts = SURVIVAL_15_MIDBOSS_ATTEMPTS
		policy.scheduled_boss_chest_levels = 1
		policy.boss_chest_insight = false
		policy.timeline = TIMELINE_SURVIVAL_15
		policy.progress_mode = PROGRESS_SURVIVAL_15
		policy.hud_objective = "pursuer.survive_15_min_slay_pursuer"
	return policy


func is_survival() -> bool:
	# Survival 5 ("Timed Survival") only; Survive 15 Min answers through its
	# explicit flags (timed_victory, hunter_finale, midboss_times ...).
	return mode == MODE_SURVIVAL


func is_survival_15() -> bool:
	return mode == MODE_SURVIVAL_15


func snapshot() -> Dictionary:
	return {"mode": mode, "scheduled_boss_events": scheduled_boss_events,
		"optional_events": optional_events, "excluded_upgrade_stats": excluded_upgrade_stats,
		"director_pacing_scale": director_pacing_scale, "timed_events": timed_events,
		"finale_lead_seconds": finale_lead_seconds, "secured_finale": secured_finale, "hunter_event": hunter_event,
		"timed_victory": timed_victory, "survival_seconds": survival_seconds, "hunter_finale": hunter_finale,
		"midboss_times": midboss_times, "midboss_latest_start": midboss_latest_start,
		"finale_relief_seconds": finale_relief_seconds, "midboss_max_attempts": midboss_max_attempts,
		"scheduled_boss_chest_levels": scheduled_boss_chest_levels, "boss_chest_insight": boss_chest_insight,
		"timeline": timeline, "progress_mode": progress_mode}
