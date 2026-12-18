extends RefCounted

# ---------------------------------------------------------------------------
# SoundBank: every sound in the game, described as data and rendered by
# RetroSynth. All material is original and generated in code: no samples,
# no external packs, no copyrighted melodies.
#
# OWNERSHIP
# GameAudio (scripts/audio/audio_manager.gd) renders each SFX entry once at
# startup, caches the AudioStreamWAV and uses the playback fields below to
# decide whether a request may play. Gameplay scripts only ever pass an ID
# such as &"gun_shot"; WeaponDefinition/EnemyDefinition resources store
# these IDs, so new content can reuse sounds without code changes.
#
# PLAYBACK FIELDS (per SFX entry)
#   volume_db     mix level of this sound before the SFX bus volume
#   pitch_jitter  random +/- pitch_scale variation so repeats feel less robotic
#   group         sounds sharing a group share the limits below
#                 (all enemy deaths are one group, for example)
#   max_voices    simultaneous voices allowed for the group
#   min_interval  seconds that must pass between two starts in the group
#   steal         true: when the group is full, restart its oldest voice
#                 (weapon shots stay responsive); false: drop the request
#                 (crowd noises simply skip)
#   priority      0 enemy, 1 weapon, 2 UI and player-state cues (infection,
#                 cures), 3 stinger. When all 16 voices are busy, a request
#                 may only steal a voice of <= priority
#   steal_pool    optional, default true. false: when all 16 voices are busy
#                 the request is dropped instead of stealing ANY other voice
#                 (decorative Character Skill layers and the puddle_bubble
#                 ambient: they only ever take a FREE voice, so they can never
#                 evict a weapon, UI or warning voice; those may still steal
#                 the decorative voices)
#   gameplay      true for sounds that belong to a run; GameAudio stops them
#                 when a new arena or the title screen opens
#   layers        RetroSynth layer dictionaries (see retro_synth.gd)
#
# ADDING A SOUND
# Copy an entry, give it a new &"id", tweak its layers, and reference the ID
# from a definition resource or a play_sfx() call. It is cached automatically.
# ---------------------------------------------------------------------------

const Synth := preload("res://scripts/audio/retro_synth.gd")

# Peak level of every rendered one-shot. Volume differences come from
# volume_db, so the synthesis layers can be designed at a comfortable level.
const SFX_PEAK := 0.8
const MUSIC_PEAK := 0.6

const SFX := {
	# Insight cues use the existing bounded voice pool. Reveal is world audio;
	# open/claim remain audible while paused and have their own throttle groups
	# so a following upgrade jingle is not swallowed by the claim sound.
	&"insight_reveal": {
		"volume_db": -18.0, "group": &"insight_world", "max_voices": 1,
		"min_interval": 0.4, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 420.0, "f1": 620.0, "len": 0.25, "vol": 0.3, "attack": 0.04, "release": 0.12},
			{"wave": "pulse", "duty": 0.25, "note": 83, "at": 0.12, "len": 0.12, "vol": 0.12, "release": 0.08},
		],
	},
	&"insight_open": {
		"volume_db": -13.0, "group": &"insight_ui", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 64, "len": 0.22, "vol": 0.3, "release": 0.1},
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.08, "len": 0.18, "vol": 0.25, "release": 0.1},
		],
	},
	&"insight_claim": {
		"volume_db": -12.0, "group": &"insight_reward", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 72, "len": 0.15, "vol": 0.35},
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.1, "len": 0.15, "vol": 0.25},
			{"wave": "triangle", "note": 84, "at": 0.2, "len": 0.3, "vol": 0.35, "release": 0.18},
		],
	},
	# ---------------- ULTIMATES (scripts/ultimates/) ----------------
	# One cast cue per ACTIVATION (never per tick, shot, layer, pellet or burn
	# tick; Last Harvest plays its cut once per dash that really started),
	# all in ONE shared group "ultimate_cast" (1 voice, steal: a new cast
	# replaces an old one), plus the charge-ready chime, ONE throttled
	# burn crackle group, the throttled Dragon Breath death-burst group and the
	# Dragon Breath ammunition report (in the shotgun group: it REPLACES the
	# normal blast for the window). Gameplay sounds: GameAudio cuts them on
	# pause, Restart and Title. Original synthesized material only.
	# ULTIMATE PIXEL EFFECTS: the LAYERS of ultimate_sun_lance,
	# ultimate_gravity_core, ultimate_crossfire and ultimate_last_harvest carry
	# the pixel-effect voicing; the playback fields of every Ultimate cue are
	# shared contract and NO dedicated cue id exists (the bank keeps its size). The per-event sounds use
	# existing ids: Sun Lance's throttled barrage cadence is the pistol's own
	# report at a brighter pitch (its "gun" group policy), a Titan swing is the
	# weapon's one swing report at a lower pitch, Crossfire keeps the normal
	# shotgun report, Last Harvest plays its cut once per dash that started.
	&"ultimate_ready": {
		# The charge is full: a short rising two-note shimmer (player state).
		"volume_db": -13.0, "group": &"ultimate_ready", "max_voices": 1, "min_interval": 0.5,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 79, "len": 0.12, "vol": 0.45, "attack": 0.01, "release": 0.06},
			{"wave": "pulse", "duty": 0.25, "note": 86, "at": 0.09, "len": 0.2, "vol": 0.32, "vib_rate": 9.0, "vib_depth": 0.01, "release": 0.12},
			{"wave": "triangle", "note": 91, "at": 0.16, "len": 0.22, "vol": 0.25, "release": 0.15},
		],
	},
	&"ultimate_sun_lance": {
		# Ultimate pixel voicing (layers only): the barrage IGNITES. A sunny pulse
		# strike, a searing pulse that swells behind it and a deep triangle
		# body; the brief bright noise is the muzzle. One cue per activation
		# (the barrage cadence itself is the pistol's own throttled report).
		"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 1320.0, "f1": 1760.0, "len": 0.16, "vol": 0.4, "attack": 0.004, "release": 0.08},
			{"wave": "pulse", "duty": 0.125, "f0": 880.0, "f1": 1320.0, "at": 0.06, "len": 0.44, "vol": 0.3, "attack": 0.02, "vib_rate": 14.0, "vib_depth": 0.02, "release": 0.2},
			{"wave": "triangle", "f0": 196.0, "f1": 294.0, "len": 0.6, "vol": 0.5, "attack": 0.02, "release": 0.25},
			{"wave": "noise", "f0": 22050.0, "lp0": 6000.0, "lp1": 2400.0, "len": 0.22, "vol": 0.16, "attack": 0.004, "release": 0.12, "seed": 0x5A11},
		],
	},
	&"ultimate_gravity_core": {
		# Ultimate pixel voicing (layers only): a COMPACT falling suction. The
		# triangle drops from 190 Hz to 44 Hz, a darkening noise is the
		# inrush and a thin, quiet pulse is the restrained rough overtone.
		# One cue per activation: never a sound per pulled enemy or tick.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 190.0, "f1": 44.0, "len": 0.62, "vol": 0.8, "attack": 0.008, "vib_rate": 6.0, "vib_depth": 0.04, "release": 0.28},
			{"wave": "noise", "f0": 22050.0, "lp0": 1500.0, "lp1": 180.0, "len": 0.5, "vol": 0.34, "attack": 0.03, "release": 0.25, "seed": 0x6C0E},
			{"wave": "pulse", "duty": 0.125, "f0": 96.0, "f1": 48.0, "at": 0.04, "len": 0.36, "vol": 0.14, "attack": 0.02, "release": 0.2},
		],
	},
	&"ultimate_crossfire": {
		# Ultimate pixel voicing (layers only): the double shotgun rack, then two thin
		# CROSSING zips (one falling, one rising) over the widening metallic
		# ring: the activation sign of the instant crossing volleys. The
		# per-trigger sound stays the normal shotgun report alone.
		"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 1200.0, "len": 0.06, "vol": 0.6, "attack": 0.004, "release": 0.03, "seed": 0x0C5F},
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 1200.0, "at": 0.12, "len": 0.06, "vol": 0.6, "attack": 0.004, "release": 0.03, "seed": 0x0C60},
			{"wave": "pulse", "duty": 0.125, "f0": 2200.0, "f1": 1100.0, "at": 0.19, "len": 0.09, "vol": 0.26, "attack": 0.004, "release": 0.05},
			{"wave": "pulse", "duty": 0.125, "f0": 1650.0, "f1": 2600.0, "at": 0.25, "len": 0.09, "vol": 0.22, "attack": 0.004, "release": 0.05},
			{"wave": "pulse", "duty": 0.25, "f0": 520.0, "f1": 780.0, "at": 0.18, "len": 0.3, "vol": 0.26, "attack": 0.004, "release": 0.18},
		],
	},
	&"ultimate_dragon_breath": {
		# A roaring flare: a swelling low-passed noise whoosh with a growl.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 3200.0, "len": 0.55, "vol": 0.7, "attack": 0.08, "release": 0.25, "seed": 0x0D2A},
			{"wave": "triangle", "f0": 90.0, "f1": 70.0, "len": 0.55, "vol": 0.5, "attack": 0.04, "vib_rate": 22.0, "vib_depth": 0.08, "release": 0.2},
		],
	},
	&"ultimate_burn": {
		# Reserved crackle for burn ignitions (throttled, never per tick; the
		# prototype plays it at most once per 0.35 s through its own group).
		"volume_db": -19.0, "pitch_jitter": 0.06, "group": &"ultimate_burn", "max_voices": 1,
		"min_interval": 0.35, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 12000.0, "lp0": 3000.0, "lp1": 1400.0, "len": 0.12, "vol": 0.5, "attack": 0.005, "release": 0.06, "seed": 0x0B12},
		],
	},
	&"ultimate_dragon_shot": {
		# DRAGON BREATH AMMUNITION: the ONE report of every accepted trigger
		# inside the window, REPLACING shotgun_blast (Player SHOT STYLE; never
		# per pellet or burned target). A heavy blast transient, an incendiary
		# whoosh with a low roar, then a brief crackle. It shares the shotgun
		# voice group and limits, so it can never stack on a normal report;
		# the normal blast returns with the window's end.
		"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.22, "vol": 0.75, "decay": 14.0, "attack": 0.001, "release": 0.05, "seed": 0x0DB1},
			{"wave": "pulse", "duty": 0.5, "f0": 150.0, "f1": 40.0, "len": 0.18, "vol": 0.65, "decay": 14.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 450.0, "lp1": 3600.0, "at": 0.04, "len": 0.42, "vol": 0.55, "attack": 0.07, "release": 0.2, "seed": 0x0DB2},
			{"wave": "triangle", "f0": 96.0, "f1": 60.0, "at": 0.05, "len": 0.4, "vol": 0.42, "attack": 0.04, "vib_rate": 24.0, "vib_depth": 0.09, "release": 0.18},
			{"wave": "noise", "short": true, "f0": 3200.0, "at": 0.3, "len": 0.24, "vol": 0.22, "attack": 0.002, "decay": 9.0, "release": 0.06},
		],
	},
	&"ultimate_burn_burst": {
		# DRAGON BREATH DEATH BURST: a burning primary died and its flames leap
		# to up to three neighbours. A short low "whoomp" with a crackle tail,
		# clearly lower and rounder than the ignition crackle and the firing
		# report. Decorative layer: own throttled group, never steals.
		"volume_db": -15.0, "pitch_jitter": 0.05, "group": &"ultimate_burst", "max_voices": 1,
		"min_interval": 0.2, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 380.0, "len": 0.3, "vol": 0.65, "attack": 0.006, "release": 0.15, "seed": 0x0B57},
			{"wave": "triangle", "f0": 140.0, "f1": 52.0, "len": 0.26, "vol": 0.5, "attack": 0.004, "release": 0.12},
			{"wave": "noise", "short": true, "f0": 2600.0, "at": 0.09, "len": 0.16, "vol": 0.2, "attack": 0.002, "decay": 12.0, "release": 0.05},
		],
	},
	&"ultimate_titan_scythe": {
		# A huge blade unfolding: a slow metallic sweep over a low swell.
		"volume_db": -8.0, "pitch_jitter": 0.02, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.2, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 800.0, "lp1": 4800.0, "len": 0.45, "vol": 0.5, "attack": 0.05, "release": 0.2, "seed": 0x7175},
			{"wave": "pulse", "duty": 0.125, "f0": 330.0, "f1": 660.0, "at": 0.1, "len": 0.4, "vol": 0.25, "release": 0.2},
			{"wave": "triangle", "f0": 110.0, "f1": 82.0, "len": 0.6, "vol": 0.55, "attack": 0.03, "release": 0.25},
		],
	},
	&"ultimate_last_harvest": {
		# A sharp spectral cut: ONE per dash that really started (nine per
		# sequence, 0.375 s apart; the effect raises the pitch per dash).
		# Ultimate pixel voicing (layers only): shorter (0.15 s, the dash itself now
		# lasts 0.125 s) so consecutive cuts never smear, with a thin edge.
		"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"ultimate_cast", "max_voices": 1,
		"min_interval": 0.12, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 7000.0, "lp1": 1600.0, "len": 0.12, "vol": 0.7, "attack": 0.004, "release": 0.06, "seed": 0x1A57},
			{"wave": "triangle", "f0": 700.0, "f1": 230.0, "len": 0.15, "vol": 0.4, "attack": 0.004, "release": 0.08},
			{"wave": "pulse", "duty": 0.125, "f0": 1500.0, "f1": 900.0, "at": 0.02, "len": 0.07, "vol": 0.14, "attack": 0.004, "release": 0.04},
		],
	},
	# ---------------- UI (priority 2, processed while paused) ----------------
	&"ui_move": {
		"volume_db": -16.0, "group": &"ui_move", "max_voices": 1, "min_interval": 0.045,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 1180.0, "f1": 1240.0, "len": 0.035, "vol": 0.5, "release": 0.015},
		],
	},
	&"ui_select": {
		"volume_db": -11.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.0, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 83, "at": 0.045, "len": 0.08, "vol": 0.5, "release": 0.04},
		],
	},
	&"ui_confirm": {
		"volume_db": -10.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 72, "at": 0.0, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.05, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 84, "at": 0.1, "len": 0.12, "vol": 0.5, "decay": 8.0, "release": 0.05},
		],
	},
	&"ui_back": {
		"volume_db": -11.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 79, "at": 0.0, "len": 0.06, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 72, "at": 0.06, "len": 0.1, "vol": 0.45, "release": 0.05},
		],
	},
	&"ui_start": {
		"volume_db": -8.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 66, "at": 0.06, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.12, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.18, "len": 0.3, "vol": 0.5, "vib_rate": 6.0, "vib_depth": 0.01, "release": 0.12},
			{"wave": "triangle", "note": 50, "at": 0.0, "len": 0.45, "vol": 0.5, "release": 0.1},
		],
	},
	&"upgrade_unlock": {
		# Plays when the upgrade modal opens while the tree is paused.
		"volume_db": -8.0, "group": &"upgrade", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 74, "at": 0.0, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 78, "at": 0.07, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.14, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 86, "at": 0.21, "len": 0.3, "vol": 0.5, "vib_rate": 7.0, "vib_depth": 0.01, "release": 0.15},
			{"wave": "pulse", "duty": 0.5, "note": 86, "at": 0.245, "len": 0.25, "vol": 0.12, "release": 0.15},
			{"wave": "triangle", "f0": 300.0, "f1": 900.0, "at": 0.0, "len": 0.3, "vol": 0.25},
		],
	},
	&"upgrade_choose": {
		"volume_db": -8.0, "group": &"upgrade", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 420.0, "f1": 1700.0, "at": 0.0, "len": 0.16, "vol": 0.45, "release": 0.03},
			{"wave": "pulse", "duty": 0.5, "note": 86, "at": 0.14, "len": 0.22, "vol": 0.4, "decay": 6.0, "release": 0.1},
			{"wave": "triangle", "note": 74, "at": 0.14, "len": 0.22, "vol": 0.4, "release": 0.1},
		],
	},

	# ---------------- Weapons (priority 1, one per attack trigger) ----------
	&"gun_shot": {
		# The Gunslinger's ONE report per accepted trigger (Split Shot fans
		# included): a dry bright snap, a short falling crack tone and a
		# compact low body that is gone after ~90 ms (no tail to smear a fast
		# cadence). Playback fields unchanged.
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"gun", "max_voices": 3,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 15000.0, "len": 0.022, "vol": 0.6, "decay": 120.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 1600.0, "f1": 320.0, "len": 0.05, "vol": 0.45, "decay": 45.0, "attack": 0.001},
			{"wave": "triangle", "f0": 240.0, "f1": 105.0, "at": 0.003, "len": 0.075, "vol": 0.65, "attack": 0.002, "release": 0.03},
			{"wave": "noise", "f0": 22050.0, "lp0": 3200.0, "lp1": 600.0, "len": 0.06, "vol": 0.3, "attack": 0.002, "release": 0.03, "seed": 0x6A11},
		],
	},
	&"gun_shot_hot": {
		# HOT BARREL report of an owned Gunslinger trigger: it REPLACES
		# gun_shot for that one trigger (same gun group, limits and level, so
		# it can never stack a second full report). Snap, a heavier body and a
		# short hot hiss with a faint sizzle instead of a pitch-shifted copy.
		"volume_db": -13.0, "pitch_jitter": 0.04, "group": &"gun", "max_voices": 3,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 15000.0, "len": 0.025, "vol": 0.55, "decay": 110.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 1300.0, "f1": 220.0, "len": 0.06, "vol": 0.42, "decay": 38.0, "attack": 0.001},
			{"wave": "triangle", "f0": 200.0, "f1": 80.0, "at": 0.003, "len": 0.1, "vol": 0.7, "attack": 0.002, "release": 0.04},
			{"wave": "noise", "f0": 22050.0, "lp0": 9000.0, "lp1": 2600.0, "at": 0.02, "len": 0.2, "vol": 0.34, "attack": 0.02, "release": 0.1, "seed": 0x4F7E},
			{"wave": "noise", "short": true, "f0": 5200.0, "lp0": 6000.0, "lp1": 3000.0, "at": 0.05, "len": 0.12, "vol": 0.1, "attack": 0.01, "decay": 14.0, "release": 0.05},
		],
	},
	&"sentinel_shot": {
		# SENTINEL REVOLVERS (Gunslinger passive, scripts/passives/): ONE short report
		# per shared cadence tick (never per shot, revolver or hit; rank III's
		# two simultaneous shots share it). A small, dry crack (short noise
		# snap, a falling thin pulse, a light triangle body) with a faint
		# spectral ping on top: clearly smaller and quieter than the
		# Gunslinger's own gun_shot. Its own one-voice group with a 0.25 s
		# floor; steal_pool false: it only takes a FREE voice and never evicts
		# a weapon, UI or warning voice. Original synthesized material.
		"volume_db": -17.0, "pitch_jitter": 0.05, "group": &"sentinel", "max_voices": 1,
		"min_interval": 0.25, "steal": false, "priority": 1, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 16000.0, "len": 0.02, "vol": 0.45, "decay": 120.0, "attack": 0.001, "seed": 0x5E71},
			{"wave": "pulse", "duty": 0.125, "f0": 1800.0, "f1": 600.0, "len": 0.05, "vol": 0.3, "decay": 45.0, "attack": 0.001},
			{"wave": "triangle", "f0": 330.0, "f1": 160.0, "len": 0.07, "vol": 0.4, "attack": 0.002, "release": 0.03},
			{"wave": "pulse", "duty": 0.25, "note": 88, "at": 0.03, "len": 0.08, "vol": 0.12, "vib_rate": 12.0, "vib_depth": 0.01, "attack": 0.004, "release": 0.05},
		],
	},
	&"scrap_block": {
		# SCRAP GUARDIANS (Scattergunner passive, scripts/passives/): ONE metallic clang per
		# real block (never per query, shield or recharge). A bright detuned
		# pulse pair (struck sheet metal), a short noise scrape and a light
		# falling triangle body. Its own one-voice group with a short floor;
		# steal_pool false: it only takes a FREE voice and never evicts a
		# weapon, UI or warning voice. Original synthesized material.
		"volume_db": -15.0, "pitch_jitter": 0.04, "group": &"scrap_guard", "max_voices": 1,
		"min_interval": 0.08, "steal": false, "priority": 1, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1960.0, "f1": 1720.0, "len": 0.16, "vol": 0.3, "decay": 18.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 2470.0, "f1": 2300.0, "len": 0.12, "vol": 0.2, "decay": 22.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 7000.0, "lp1": 2200.0, "len": 0.05, "vol": 0.35, "decay": 60.0, "attack": 0.001, "seed": 0x5C4A},
			{"wave": "triangle", "f0": 420.0, "f1": 260.0, "len": 0.09, "vol": 0.35, "attack": 0.002, "release": 0.04},
		],
	},
	&"thunder_crackle": {
		# THUNDER TOTEM (shared passive, scripts/passives/): ONE short electric
		# crackle per pulse step that struck (never per hit, link or totem; rank
		# III's two totems share it). A bright, gritty noise snap with a fast
		# high-pass sizzle tail, a buzzing square-ish pulse that falls and a
		# faint low thump of the discharge: dry and short, clearly unlike the
		# Sentinel's report or the Scrap clang. Its own one-voice group with a
		# 0.2 s floor; steal_pool false: it only takes a FREE voice and never
		# evicts a weapon, UI or warning voice. Original synthesized material.
		"volume_db": -17.0, "pitch_jitter": 0.06, "group": &"thunder_totem", "max_voices": 1,
		"min_interval": 0.2, "steal": false, "priority": 1, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "len": 0.03, "vol": 0.5, "decay": 90.0, "attack": 0.001, "seed": 0x7A11},
			{"wave": "noise", "short": true, "f0": 9000.0, "lp0": 12000.0, "lp1": 5000.0, "at": 0.01, "len": 0.14, "vol": 0.22, "attack": 0.003, "decay": 22.0, "release": 0.04, "seed": 0x7B22},
			{"wave": "pulse", "duty": 0.5, "f0": 2400.0, "f1": 900.0, "len": 0.07, "vol": 0.22, "decay": 30.0, "attack": 0.001, "vib_rate": 60.0, "vib_depth": 0.08},
			{"wave": "triangle", "f0": 140.0, "f1": 70.0, "at": 0.005, "len": 0.08, "vol": 0.3, "attack": 0.002, "release": 0.04},
		],
	},
	&"phantom_slash": {
		# PHANTOM EXECUTIONER (Reaper passive, scripts/passives/): ONE spectral
		# scythe slash per resolved hit, requested in the SAME step as the
		# phantom's contact frame (the follow-up and an execution use their own
		# pitch, never a second voice). An airy band-limited noise WHOOSH whose
		# filter sweeps down (the blade through the air), a thin high sine-like
		# triangle ring that slides up (the luminous edge) and a soft, hollow
		# low pulse breath (the phantom): breathy and ghostly, clearly unlike
		# the Sentinel's report, the Scrap clang or the Totem crackle. Its own
		# one-voice group with a 0.2 s floor (the 0.25 s follow-up still
		# sounds); steal_pool false: it only takes a FREE voice and never
		# evicts a weapon, UI or warning voice. Original synthesized material.
		"volume_db": -16.0, "pitch_jitter": 0.04, "group": &"phantom_executioner", "max_voices": 1,
		"min_interval": 0.2, "steal": false, "priority": 1, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 9000.0, "lp1": 1400.0, "len": 0.16, "vol": 0.42, "attack": 0.02, "release": 0.07, "seed": 0x9A55},
			{"wave": "triangle", "f0": 1400.0, "f1": 2600.0, "at": 0.03, "len": 0.12, "vol": 0.16, "vib_rate": 9.0, "vib_depth": 0.02, "attack": 0.01, "release": 0.06},
			{"wave": "pulse", "duty": 0.125, "f0": 220.0, "f1": 150.0, "at": 0.01, "len": 0.14, "vol": 0.1, "attack": 0.03, "release": 0.07},
		],
	},
	&"carrion_cry": {
		# CARRION SWARM (achievement passive, scripts/passives/): ONE raspy cry
		# per LAUNCHED wave (never per bird or hit; the rank III second wave
		# uses its own, higher pitch). Two detuned, heavily wobbling narrow
		# pulses falling from a low croak (the rasp of a dead throat), a
		# band-limited noise hiss under them and a faint rising spectral
		# shimmer: hoarse and hollow, clearly unlike the living Carrion
		# Vulture's thin screech and every other passive cue. Its own one-voice
		# group with a 0.3 s floor (the 0.65 s second wave still sounds);
		# steal_pool false: it only takes a FREE voice and never evicts a
		# weapon, UI or warning voice. Original synthesized material.
		"volume_db": -17.0, "pitch_jitter": 0.05, "group": &"carrion_swarm", "max_voices": 1,
		"min_interval": 0.3, "steal": false, "priority": 1, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 640.0, "f1": 360.0, "len": 0.34, "vol": 0.26, "vib_rate": 44.0, "vib_depth": 0.09, "attack": 0.012, "release": 0.12},
			{"wave": "pulse", "duty": 0.25, "f0": 662.0, "f1": 372.0, "at": 0.018, "len": 0.3, "vol": 0.14, "vib_rate": 37.0, "vib_depth": 0.11, "attack": 0.012, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 3600.0, "lp1": 1100.0, "len": 0.32, "vol": 0.2, "attack": 0.02, "release": 0.12, "seed": 0xCA77},
			{"wave": "triangle", "f0": 2200.0, "f1": 3000.0, "at": 0.08, "len": 0.2, "vol": 0.06, "vib_rate": 7.0, "vib_depth": 0.03, "attack": 0.04, "release": 0.1},
		],
	},
	&"carrion_rend": {
		# CARRION SWARM: at most ONE rend per physics step in which a vulture
		# struck (never per bird or per hit), requested in the SAME step as the
		# hit and its feather burst. A short rising wing whoosh, a dry noise rip
		# of talons and a small falling thud. Its own one-voice group with a
		# short floor; steal_pool false: it only takes a FREE voice and never
		# evicts a weapon, UI or warning voice. Original synthesized material.
		"volume_db": -19.0, "pitch_jitter": 0.06, "group": &"carrion_rend", "max_voices": 1,
		"min_interval": 0.09, "steal": false, "priority": 1, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 8000.0, "len": 0.08, "vol": 0.34, "attack": 0.03, "release": 0.03, "seed": 0xFE47},
			{"wave": "noise", "short": true, "f0": 3200.0, "at": 0.05, "len": 0.05, "vol": 0.26, "decay": 45.0, "attack": 0.001, "seed": 0xFE48},
			{"wave": "triangle", "f0": 260.0, "f1": 140.0, "at": 0.05, "len": 0.06, "vol": 0.2, "attack": 0.002, "release": 0.03},
		],
	},
	&"bloated_spit_charge": {
		# BLOATED POISON SPIT (ballistic lob): ONE wet, rising gurgle when a
		# warning starts (never per frame). Bubbly low-passed noise swelling
		# under a slow upward triangle. Its own one-voice group (at most two
		# warnings run at once anyway); an enemy-priority sound that only takes
		# a FREE voice. Original synthesized material.
		"volume_db": -14.0, "pitch_jitter": 0.06, "group": &"bloated_spit_charge", "max_voices": 1,
		"min_interval": 0.3, "steal": false, "priority": 0, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 400.0, "lp1": 1400.0, "len": 0.55, "vol": 0.5, "attack": 0.12, "release": 0.12, "seed": 0x6B1E},
			{"wave": "triangle", "f0": 140.0, "f1": 260.0, "len": 0.55, "vol": 0.45, "attack": 0.08, "vib_rate": 11.0, "vib_depth": 0.05, "release": 0.1},
		],
	},
	&"bloated_spit": {
		# BLOATED POISON SPIT (ballistic lob): ONE short wet "ptoo" when the spit
		# really leaves the belly (a refused launch plays nothing).
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"bloated_spit", "max_voices": 1,
		"min_interval": 0.2, "steal": false, "priority": 0, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2600.0, "lp1": 700.0, "len": 0.12, "vol": 0.55, "decay": 24.0, "attack": 0.003, "seed": 0x6B1F},
			{"wave": "triangle", "f0": 320.0, "f1": 120.0, "len": 0.14, "vol": 0.5, "attack": 0.002, "release": 0.05},
		],
	},
	&"saber_swing": {
		# Filtered noise whose cutoff rises: an airy "whoosh", not a gunshot.
		"volume_db": -9.0, "pitch_jitter": 0.08, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 4200.0, "len": 0.17, "vol": 0.9, "attack": 0.04, "release": 0.09},
			{"wave": "triangle", "f0": 260.0, "f1": 140.0, "len": 0.12, "vol": 0.2, "attack": 0.01},
		],
	},
	&"scythe_swing": {
		# (Desert Reaper's scythe): a slower, lower sweep than the
		# old saber whoosh, plus a short metallic ring from the long blade.
		# Same melee voice group and limits, so Whirlwind still replaces it.
		# Reaper pixel voicing (layers only; playback fields fixed): a DIRECTED
		# sweep (low-pass opening 300 Hz -> 3.6 kHz over 0.2 s, soft 30 ms
		# onset), a falling triangle body and a SHORT metallic end at the cut:
		# a narrow pulse ping plus a tiny filtered "tsk" at ~0.13 s; ~0.23 s.
		"volume_db": -9.0, "pitch_jitter": 0.06, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 3600.0, "len": 0.2, "vol": 0.9, "attack": 0.03, "release": 0.09, "seed": 0x5C17},
			{"wave": "triangle", "f0": 200.0, "f1": 100.0, "len": 0.16, "vol": 0.24, "attack": 0.01, "release": 0.05},
			{"wave": "pulse", "duty": 0.125, "note": 93, "at": 0.13, "len": 0.09, "vol": 0.13, "decay": 22.0, "attack": 0.004, "release": 0.04},
			{"wave": "noise", "short": true, "f0": 9000.0, "lp0": 6000.0, "lp1": 3000.0, "at": 0.12, "len": 0.04, "vol": 0.16, "decay": 40.0, "attack": 0.004, "release": 0.02, "seed": 0x5C18},
		],
	},
	&"shotgun_blast": {
		# ONE blast per accepted trigger (player.gd plays it outside the pellet
		# loop). Scattergunner pixel voicing (layers only; playback fields fixed): a
		# WIDE noise attack (a full-band crack plus a broad low-passed blast
		# that closes from 7 kHz to 1.1 kHz) over a SHORT low body (triangle
		# 150 -> 52 Hz and a brief pulse punch). The rendered cue is 0.19 s
		# (0.198 s at the lowest jittered pitch), so even at the fastest legal
		# cadence (0.45 s interval, pump at 45 % = 0.2025 s) the pump starts
		# after the blast has ended.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 11000.0, "len": 0.03, "vol": 0.65, "decay": 70.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 7000.0, "lp1": 1100.0, "len": 0.18, "vol": 0.8, "decay": 12.0, "attack": 0.002, "release": 0.05, "seed": 0x5C47},
			{"wave": "triangle", "f0": 150.0, "f1": 52.0, "at": 0.004, "len": 0.14, "vol": 0.8, "attack": 0.003, "release": 0.05},
			{"wave": "pulse", "duty": 0.5, "f0": 110.0, "f1": 45.0, "len": 0.09, "vol": 0.3, "decay": 22.0, "attack": 0.002},
		],
	},
	&"shotgun_pump": {
		# Two mechanical clicks ("chk ... chak") 100 ms apart with a faint
		# slide rasp between them. Player schedules it at 45% of the current
		# cooldown after each blast (unchanged timing). Scattergunner pixel voicing (layers
		# only): a thin bright pull click, a quiet filtered slide, then the
		# heavier lock with a short metallic knock and a small low thunk.
		"volume_db": -10.0, "pitch_jitter": 0.03, "group": &"pump", "max_voices": 1,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 14000.0, "len": 0.02, "vol": 0.6, "decay": 120.0, "attack": 0.001, "release": 0.004},
			{"wave": "pulse", "duty": 0.25, "f0": 1500.0, "f1": 900.0, "len": 0.016, "vol": 0.26, "attack": 0.001, "release": 0.004},
			{"wave": "noise", "f0": 22050.0, "lp0": 2600.0, "lp1": 1700.0, "at": 0.025, "len": 0.06, "vol": 0.16, "attack": 0.01, "release": 0.02, "seed": 0x2D31},
			{"wave": "noise", "f0": 8000.0, "at": 0.1, "len": 0.04, "vol": 0.85, "decay": 65.0, "attack": 0.001, "release": 0.01, "seed": 0x2D11},
			{"wave": "pulse", "duty": 0.5, "f0": 600.0, "f1": 320.0, "at": 0.1, "len": 0.03, "vol": 0.42, "attack": 0.001, "release": 0.008},
			{"wave": "triangle", "f0": 190.0, "f1": 120.0, "at": 0.1, "len": 0.05, "vol": 0.35, "attack": 0.001, "release": 0.015},
		],
	},

	# ---------------- Enemies (priority 0, heavily throttled) --------------
	&"enemy_hit": {
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 6000.0, "len": 0.05, "vol": 0.6, "decay": 55.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 520.0, "f1": 260.0, "len": 0.05, "vol": 0.45, "attack": 0.001, "release": 0.01},
		],
	},
	&"walker_groan": {
		"volume_db": -18.0, "pitch_jitter": 0.1, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 150.0, "f1": 118.0, "len": 0.45, "vol": 0.5, "vib_rate": 6.0, "vib_depth": 0.04, "attack": 0.05, "release": 0.15},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 300.0, "len": 0.45, "vol": 0.25, "attack": 0.05, "release": 0.15},
		],
	},
	&"runner_shriek": {
		"volume_db": -19.0, "pitch_jitter": 0.1, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 430.0, "f1": 720.0, "len": 0.22, "vol": 0.45, "vib_rate": 13.0, "vib_depth": 0.03, "attack": 0.02, "release": 0.08},
			{"wave": "noise", "short": true, "f0": 8000.0, "len": 0.1, "vol": 0.08, "attack": 0.02},
		],
	},
	&"tank_roar": {
		"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 92.0, "f1": 68.0, "len": 0.6, "vol": 0.55, "vib_rate": 4.0, "vib_depth": 0.05, "attack": 0.08, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 380.0, "lp1": 200.0, "len": 0.6, "vol": 0.4, "attack": 0.08, "release": 0.2},
			{"wave": "triangle", "f0": 70.0, "f1": 55.0, "len": 0.6, "vol": 0.4, "attack": 0.08, "release": 0.2},
		],
	},
	&"walker_death": {
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 5000.0, "len": 0.2, "vol": 0.6, "decay": 15.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 320.0, "f1": 80.0, "len": 0.2, "vol": 0.5, "release": 0.05},
		],
	},
	&"runner_death": {
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "len": 0.14, "vol": 0.5, "decay": 25.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 620.0, "f1": 150.0, "len": 0.14, "vol": 0.45, "release": 0.04},
		],
	},
	&"tank_death": {
		"volume_db": -12.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 3500.0, "len": 0.45, "vol": 0.7, "decay": 7.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 200.0, "f1": 40.0, "len": 0.4, "vol": 0.6, "release": 0.1},
			{"wave": "triangle", "f0": 110.0, "f1": 40.0, "len": 0.45, "vol": 0.5, "release": 0.1},
		],
	},

	# ---------------- Result stingers (priority 3) ------------------------
	# &"victory" is kept unchanged and callable for compatibility, but the
	# arena no longer plays it at a victory result: its motif (D F# A -> D)
	# opens the &"victory_results" music cue on the Music bus instead (see
	# VICTORY RESULTS THEME), so the motif is heard once. &"defeat" is still
	# the defeat result stinger.
	&"victory": {
		"volume_db": -7.0, "group": &"stinger", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 66, "at": 0.15, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.3, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.45, "len": 0.8, "vol": 0.5, "vib_rate": 5.5, "vib_depth": 0.008, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 66, "at": 0.45, "len": 0.8, "vol": 0.25, "release": 0.3},
			{"wave": "triangle", "note": 50, "at": 0.0, "len": 0.45, "vol": 0.35},
			{"wave": "triangle", "note": 38, "at": 0.45, "len": 0.8, "vol": 0.5, "release": 0.3},
			{"wave": "noise", "f0": 9000.0, "at": 0.45, "len": 0.2, "vol": 0.25, "decay": 15.0, "attack": 0.001},
		],
	},
	&"defeat": {
		"volume_db": -7.0, "group": &"stinger", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 69, "at": 0.0, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 65, "at": 0.24, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 62, "at": 0.48, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 61, "note_to": 56, "at": 0.72, "len": 0.9, "vol": 0.45, "vib_rate": 5.0, "vib_depth": 0.015, "release": 0.4},
			{"wave": "triangle", "note": 38, "note_to": 33, "at": 0.72, "len": 0.9, "vol": 0.5, "release": 0.4},
			{"wave": "noise", "f0": 22050.0, "lp0": 800.0, "lp1": 150.0, "at": 0.72, "len": 0.7, "vol": 0.2, "attack": 0.05, "release": 0.3},
		],
	},

	# ---------------- Upgrade abilities -----------------------
	# All are "gameplay" sounds (cut on Restart/Title) and throttled per
	# group, so procs that can fire many times per second (crits, ricochets,
	# bleed ticks) collapse into an occasional cue instead of a buzz.
	&"sand_step": {
		# Sand Step dash: a falling filtered-noise "fwoosh" of kicked sand
		# with a soft low thump, clearly unlike the rising saber whoosh.
		# Reaper pixel voicing (layers only): SHORTER and DRIER (~0.19 s instead of
		# 0.25 s): the falling sand whoosh closes faster, the grit is a short
		# filtered tick and the thump is brief, so it ends before the Blood
		# Path pull swells and never smears over the next action.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"dash", "max_voices": 1,
		"min_interval": 0.05, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3800.0, "lp1": 600.0, "len": 0.18, "vol": 0.9, "attack": 0.006, "release": 0.08, "seed": 0x5A57},
			{"wave": "noise", "short": true, "f0": 6000.0, "lp0": 5000.0, "lp1": 2500.0, "len": 0.08, "vol": 0.18, "decay": 30.0, "attack": 0.004, "release": 0.03, "seed": 0x5A58},
			{"wave": "triangle", "f0": 220.0, "f1": 95.0, "len": 0.1, "vol": 0.3, "attack": 0.004, "release": 0.04},
		],
	},
	&"sand_step_ready": {
		# Very quiet two-note blip when the dash cooldown completes (the
		# actual ready transition only; Player plays it). Reaper pixel voicing: same notes,
		# soft 4 ms onsets so the tiny blip never clicks.
		"volume_db": -19.0, "group": &"dash_ready", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.0, "len": 0.05, "vol": 0.4, "attack": 0.004, "release": 0.02},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.05, "len": 0.08, "vol": 0.4, "decay": 12.0, "attack": 0.004, "release": 0.03},
		],
	},
	&"whirlwind": {
		# Replaces saber_swing on the radial swing (still ONE sound per
		# attack): the cutoff sweeps up and back down like a full turn, with
		# a warbling triangle underneath. Shares the melee voice group.
		# Reaper pixel voicing (layers only): BROADER and LOWER than scythe_swing:
		# the turn opens from 250 Hz, peaks at 4.2 kHz and closes to 350 Hz,
		# over a low triangle weight (90 -> 60 Hz) and a dark end ring; ~0.42 s.
		"volume_db": -8.0, "pitch_jitter": 0.05, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 250.0, "lp1": 4200.0, "at": 0.0, "len": 0.2, "vol": 0.85, "attack": 0.04, "release": 0.05, "seed": 0x4B1C},
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 350.0, "at": 0.17, "len": 0.22, "vol": 0.75, "attack": 0.02, "release": 0.12, "seed": 0x4B1D},
			{"wave": "triangle", "f0": 140.0, "f1": 300.0, "len": 0.38, "vol": 0.22, "vib_rate": 14.0, "vib_depth": 0.07, "attack": 0.03, "release": 0.1},
			{"wave": "triangle", "f0": 90.0, "f1": 60.0, "at": 0.05, "len": 0.3, "vol": 0.3, "attack": 0.02, "release": 0.1},
			{"wave": "pulse", "duty": 0.125, "note": 86, "at": 0.3, "len": 0.1, "vol": 0.1, "decay": 18.0, "attack": 0.004, "release": 0.05},
		],
	},
	&"crit_hit": {
		# Bright metallic "tink" above the pistol's 1.1 kHz chirp. One per
		# critical projectile at most, and the group allows one start per 60 ms.
		"volume_db": -14.0, "pitch_jitter": 0.04, "group": &"crit", "max_voices": 1,
		"min_interval": 0.06, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 93, "at": 0.0, "len": 0.12, "vol": 0.5, "decay": 18.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "note": 100, "at": 0.015, "len": 0.08, "vol": 0.3, "decay": 25.0, "attack": 0.001},
			{"wave": "noise", "f0": 15000.0, "len": 0.03, "vol": 0.35, "decay": 90.0, "attack": 0.001},
		],
	},
	&"ricochet": {
		# Classic falling "pt-wiing" with a fast wobble. Drops (no stealing)
		# when two are already ringing.
		"volume_db": -16.0, "pitch_jitter": 0.08, "group": &"ricochet", "max_voices": 2,
		"min_interval": 0.05, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 2600.0, "f1": 1100.0, "len": 0.16, "vol": 0.4, "vib_rate": 32.0, "vib_depth": 0.03, "attack": 0.001, "release": 0.05},
			{"wave": "noise", "short": true, "f0": 12000.0, "len": 0.025, "vol": 0.3, "decay": 100.0, "attack": 0.001},
		],
	},
	&"bleed_tick": {
		# Dull wet tick for bleed damage. Kept unchanged and callable for
		# compatibility, but NO gameplay path requests it any more: periodic
		# bleed ticks are silent since Character Skill Audio (the audible
		# Bleeding Edge feedback is the application cue &"bleed_rend").
		# Enemy priority, one voice, at most about five per second.
		"volume_db": -21.0, "pitch_jitter": 0.12, "group": &"bleed", "max_voices": 1,
		"min_interval": 0.18, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 300.0, "len": 0.09, "vol": 0.7, "attack": 0.004, "release": 0.04},
			{"wave": "pulse", "duty": 0.5, "f0": 240.0, "f1": 140.0, "len": 0.07, "vol": 0.3, "attack": 0.002, "release": 0.02},
		],
	},
	&"double_blast": {
		# The follow-up volley: a shorter, lighter cousin of shotgun_blast in
		# the same voice group, so the two never pile up beyond two voices.
		# Scattergunner pixel voicing (layers only): a thinner crack, a brighter and much
		# shorter blast noise and a small higher body (190 -> 90 Hz) instead of
		# the deep pulse: clearly the lighter second salvo, not a second full
		# report. Played once per REAL follow-up volley (Player).
		"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 13000.0, "len": 0.02, "vol": 0.55, "decay": 90.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 8000.0, "lp1": 1800.0, "len": 0.12, "vol": 0.7, "decay": 18.0, "attack": 0.002, "release": 0.04, "seed": 0x6A5D},
			{"wave": "triangle", "f0": 190.0, "f1": 90.0, "at": 0.003, "len": 0.08, "vol": 0.5, "attack": 0.003, "release": 0.03},
		],
	},

	# ---------------- Infection and cures --------------------------------
	# All are gameplay sounds: Restart/Title cut them with the other run
	# sounds, and none can play over a later run. The arena plays at most one
	# of these per accepted hit, per collected cure or per warning beat;
	# hit immunity (2 s) and the warning cadence bound how often that is.
	&"infection_hit": {
		# An accepted zombie hit: a wet bite (low-passed noise snap), a sour
		# falling minor-second pulse pair and a low body thud. The arena plays
		# it at pitch 1.0 for a new infection and lower for a worsening hit.
		# Priority 2 so a crowd of enemy sounds can never steal it.
		"volume_db": -7.0, "pitch_jitter": 0.03, "group": &"player_hit", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 700.0, "len": 0.16, "vol": 0.85, "attack": 0.002, "release": 0.06},
			{"wave": "pulse", "duty": 0.25, "note": 70, "note_to": 58, "at": 0.02, "len": 0.32, "vol": 0.4, "vib_rate": 11.0, "vib_depth": 0.03, "release": 0.12},
			{"wave": "pulse", "duty": 0.5, "note": 71, "note_to": 59, "at": 0.02, "len": 0.32, "vol": 0.25, "release": 0.12},
			{"wave": "triangle", "f0": 150.0, "f1": 55.0, "len": 0.2, "vol": 0.6, "attack": 0.002, "release": 0.05},
		],
	},
	&"cure_pickup": {
		# A cure stored in the inventory: a short, clean two-note chime (a
		# rising fifth) with a soft triangle under it. Deliberately smaller
		# than cure_heal, which marks the moment an infection is removed.
		"volume_db": -10.0, "group": &"cure", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.0, "len": 0.07, "vol": 0.45, "release": 0.02},
			{"wave": "pulse", "duty": 0.25, "note": 86, "at": 0.065, "len": 0.16, "vol": 0.45, "decay": 7.0, "release": 0.06},
			{"wave": "triangle", "note": 67, "at": 0.0, "len": 0.22, "vol": 0.35, "release": 0.06},
		],
	},
	&"shard_pickup": {
		# A Mutation Shard collected: a tiny, glassy two-step tick, quieter and
		# shorter than cure_pickup. Crowds are coalesced twice: the shard
		# controller requests at most one per collecting frame, and this group
		# keeps one voice with a minimum interval and drops extra requests.
		"volume_db": -19.0, "pitch_jitter": 0.04, "group": &"shard_pickup", "max_voices": 1,
		"min_interval": 0.06, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 91, "at": 0.0, "len": 0.03, "vol": 0.4, "release": 0.015},
			{"wave": "triangle", "note": 98, "at": 0.025, "len": 0.06, "vol": 0.35, "decay": 9.0, "release": 0.03},
		],
	},
	&"cure_heal": {
		# The infection is gone (a cure picked up while infected, or a carried
		# cure used up by a hit): a bright major arpeggio climbing an octave,
		# a sustained top note with gentle vibrato and a faint airy shimmer.
		"volume_db": -8.0, "group": &"cure", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 72, "at": 0.0, "len": 0.08, "vol": 0.4},
			{"wave": "pulse", "duty": 0.125, "note": 76, "at": 0.06, "len": 0.08, "vol": 0.4},
			{"wave": "pulse", "duty": 0.125, "note": 79, "at": 0.12, "len": 0.08, "vol": 0.4},
			{"wave": "pulse", "duty": 0.25, "note": 84, "at": 0.18, "len": 0.36, "vol": 0.45, "vib_rate": 6.5, "vib_depth": 0.008, "release": 0.18},
			{"wave": "triangle", "note": 60, "at": 0.0, "len": 0.5, "vol": 0.35, "release": 0.15},
			{"wave": "noise", "f0": 22050.0, "lp0": 2500.0, "lp1": 9000.0, "at": 0.15, "len": 0.3, "vol": 0.08, "attack": 0.05, "release": 0.15},
		],
	},
	&"infection_warning": {
		# Urgent "time is running out" beat: a heartbeat double thump plus a
		# thin high tick. The arena repeats it once per second below 10 s and
		# twice per second below 5 s of ACTIVE play (so it stops under pause
		# menus and upgrade modals); min_interval is a second safety net.
		"volume_db": -11.0, "group": &"infection_warning", "max_voices": 1, "min_interval": 0.3,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 95.0, "f1": 48.0, "at": 0.0, "len": 0.1, "vol": 0.8, "attack": 0.002, "release": 0.03},
			{"wave": "triangle", "f0": 85.0, "f1": 45.0, "at": 0.13, "len": 0.11, "vol": 0.65, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.0, "len": 0.035, "vol": 0.18, "release": 0.015},
		],
	},

	# ---------------- Infected Jackal and Bloated Zombie ------------------
	# Original synth sounds, all gameplay sounds (cut on Pause/Restart/Title)
	# and throttled per group. Spawn voices, hits and deaths join the SHARED
	# enemy_voice / enemy_hit / enemy_death groups, so a crowd of the new
	# enemies is limited exactly like Walkers. Attack and hazard cues have
	# their own small groups: one cue per EVENT (a telegraph, a sprint, a
	# puddle activation), never a per-frame loop.
	&"jackal_bark": {
		# Spawn voice: a short double bark, two quick falling pulse yaps with
		# breathy noise, higher and choppier than any zombie groan.
		"volume_db": -16.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 640.0, "f1": 360.0, "at": 0.0, "len": 0.09, "vol": 0.5, "attack": 0.004, "release": 0.03},
			{"wave": "noise", "f0": 22050.0, "lp0": 2600.0, "lp1": 900.0, "at": 0.0, "len": 0.08, "vol": 0.35, "attack": 0.003, "release": 0.03},
			{"wave": "pulse", "duty": 0.25, "f0": 720.0, "f1": 400.0, "at": 0.15, "len": 0.1, "vol": 0.5, "attack": 0.004, "release": 0.04},
			{"wave": "noise", "f0": 22050.0, "lp0": 2800.0, "lp1": 800.0, "at": 0.15, "len": 0.09, "vol": 0.35, "attack": 0.003, "release": 0.04, "seed": 0x3A71},
		],
	},
	&"jackal_growl": {
		# TELEGRAPH cue (one per telegraph): a harsh, short rasping growl (25 %
		# pulse + rasped noise, fast vibrato) with a rising mid whine in its
		# second half that cuts through gunfire. 0.5 s inside the 0.7 s window.
		# Weapon priority: a crowd of enemy noises can never drop a warning.
		"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"jackal_tell", "max_voices": 2,
		"min_interval": 0.12, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 120.0, "f1": 175.0, "len": 0.5, "vol": 0.5, "vib_rate": 28.0, "vib_depth": 0.12, "attack": 0.02, "release": 0.07},
			{"wave": "noise", "f0": 22050.0, "lp0": 700.0, "lp1": 1500.0, "len": 0.5, "vol": 0.35, "vib_rate": 28.0, "vib_depth": 0.3, "attack": 0.03, "release": 0.07, "seed": 0x1F3D},
			{"wave": "pulse", "duty": 0.125, "f0": 520.0, "f1": 980.0, "at": 0.22, "len": 0.28, "vol": 0.2, "vib_rate": 14.0, "vib_depth": 0.03, "attack": 0.04, "release": 0.06},
		],
	},
	&"jackal_lunge": {
		# CHARGE start (one per sprint): a sharp snap onset, a short rising
		# filtered-noise rush and a low paw thump; distinct from the falling
		# Sand Step whoosh and much shorter than the growl.
		"volume_db": -12.0, "pitch_jitter": 0.06, "group": &"jackal_lunge", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 1250.0, "f1": 320.0, "len": 0.05, "vol": 0.55, "attack": 0.006, "release": 0.015},
			{"wave": "noise", "f0": 22050.0, "lp0": 1200.0, "lp1": 5200.0, "at": 0.012, "len": 0.17, "vol": 0.65, "attack": 0.008, "release": 0.08, "seed": 0x2A51},
			{"wave": "triangle", "f0": 190.0, "f1": 85.0, "len": 0.1, "vol": 0.35, "attack": 0.006, "release": 0.03},
		],
	},
	&"jackal_yelp": {
		# Non-lethal hit (Jackals have 2 health): a quick up-down yelp. Shares
		# the enemy_hit group limits with the generic hit sound.
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 850.0, "f1": 1450.0, "len": 0.06, "vol": 0.45, "attack": 0.002, "release": 0.01},
			{"wave": "pulse", "duty": 0.25, "f0": 1450.0, "f1": 900.0, "at": 0.06, "len": 0.06, "vol": 0.4, "release": 0.03},
			{"wave": "noise", "f0": 6000.0, "len": 0.04, "vol": 0.35, "decay": 60.0, "attack": 0.001},
		],
	},
	&"jackal_death": {
		# A falling, wavering whimper over a short noise hit and a soft thud.
		"volume_db": -14.0, "pitch_jitter": 0.08, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 1100.0, "f1": 260.0, "len": 0.3, "vol": 0.45, "vib_rate": 14.0, "vib_depth": 0.04, "attack": 0.003, "release": 0.08},
			{"wave": "noise", "f0": 5000.0, "len": 0.16, "vol": 0.5, "decay": 18.0, "attack": 0.001},
			{"wave": "triangle", "f0": 160.0, "f1": 60.0, "at": 0.05, "len": 0.18, "vol": 0.4, "attack": 0.002},
		],
	},
	&"bloated_groan": {
		# Spawn voice: a slow, very low groan with a gurgling triangle (fast,
		# deep vibrato) and murky noise; lower and wetter than the Tank roar.
		"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 88.0, "f1": 66.0, "len": 0.7, "vol": 0.5, "vib_rate": 5.0, "vib_depth": 0.06, "attack": 0.1, "release": 0.2},
			{"wave": "triangle", "f0": 140.0, "f1": 110.0, "len": 0.7, "vol": 0.35, "vib_rate": 17.0, "vib_depth": 0.18, "attack": 0.1, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 320.0, "lp1": 180.0, "len": 0.7, "vol": 0.4, "attack": 0.1, "release": 0.2, "seed": 0x2B6E},
		],
	},
	&"bloated_hit": {
		# Non-lethal hit: a wet squelch (closing low-pass sweep) and a soft
		# thump, clearly duller than the generic enemy_hit click.
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1900.0, "lp1": 280.0, "len": 0.13, "vol": 0.8, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "f0": 210.0, "f1": 85.0, "len": 0.11, "vol": 0.45, "attack": 0.002, "release": 0.03},
		],
	},
	&"bloated_death": {
		# The burst: a sharp noise pop, a long wet splash (low-pass closing
		# from 2.4 kHz), a deep thump, then two small drips. It is also the
		# audible start of the puddle's 0.6 s warning.
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.12, "vol": 0.7, "decay": 22.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 200.0, "at": 0.02, "len": 0.45, "vol": 0.75, "attack": 0.005, "release": 0.15, "seed": 0x5C21},
			{"wave": "triangle", "f0": 130.0, "f1": 38.0, "len": 0.35, "vol": 0.6, "attack": 0.002, "release": 0.08},
			{"wave": "pulse", "duty": 0.125, "f0": 900.0, "f1": 520.0, "at": 0.3, "len": 0.04, "vol": 0.18, "release": 0.015},
			{"wave": "pulse", "duty": 0.125, "f0": 760.0, "f1": 430.0, "at": 0.43, "len": 0.04, "vol": 0.14, "release": 0.015},
		],
	},
	# ---------------- Carrion Vulture and Burrowing Scorpion ----------------
	# Original synth sounds (Combat and Identity). Spawn voices, hits and
	# deaths join the SHARED enemy_voice / enemy_hit / enemy_death groups, so
	# a crowd of specialists is limited exactly like Walkers. Telegraphs share
	# one small specialist_tell group (weapon priority, so a crowd can never
	# drop a warning) and attacks one specialist_attack group: one cue per
	# EVENT (a warning, a dive, a landing, a burrow), never a per-frame loop.
	&"vulture_screech": {
		# Spawn voice: a hoarse, falling squawk with breathy noise.
		"volume_db": -17.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1500.0, "f1": 700.0, "len": 0.32, "vol": 0.4, "vib_rate": 26.0, "vib_depth": 0.05, "attack": 0.01, "release": 0.08},
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 1500.0, "len": 0.3, "vol": 0.35, "attack": 0.01, "release": 0.08, "seed": 0x6B12},
		],
	},
	&"vulture_warning": {
		# DIVE WARNING (one per warning): a thin, rising tonal shriek with an
		# octave-lower double and only a little breath, clearly tonal against
		# the airy dive and the noisy gunfire; 0.82 s inside the 1.1 s window.
		"volume_db": -11.0, "pitch_jitter": 0.03, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 760.0, "f1": 1480.0, "len": 0.82, "vol": 0.38, "vib_rate": 16.0, "vib_depth": 0.06, "attack": 0.04, "release": 0.12},
			{"wave": "pulse", "duty": 0.25, "f0": 380.0, "f1": 740.0, "len": 0.82, "vol": 0.16, "vib_rate": 16.0, "vib_depth": 0.06, "attack": 0.06, "release": 0.12},
			{"wave": "noise", "f0": 22050.0, "lp0": 1400.0, "lp1": 2600.0, "at": 0.05, "len": 0.7, "vol": 0.12, "attack": 0.15, "release": 0.1, "seed": 0x2D47},
		],
	},
	&"vulture_dive": {
		# Dive start: an airy falling wind rush (soft attack, closing filter)
		# with a faint fluttering layer; no tonal shriek, no impact.
		"volume_db": -12.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 6000.0, "lp1": 650.0, "len": 0.4, "vol": 0.7, "attack": 0.05, "release": 0.12, "seed": 0x41C3},
			{"wave": "noise", "f0": 16000.0, "lp0": 3000.0, "lp1": 900.0, "at": 0.04, "len": 0.3, "vol": 0.25, "vib_rate": 9.0, "vib_depth": 0.2, "attack": 0.06, "release": 0.1, "seed": 0x41C9},
			{"wave": "triangle", "f0": 480.0, "f1": 200.0, "len": 0.32, "vol": 0.14, "attack": 0.05, "release": 0.08},
		],
	},
	&"vulture_impact": {
		# Landing (the only material hit of the chain): a dry, short sand thud
		# and a gritty grain crackle; shorter and drier than before.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 150.0, "f1": 48.0, "len": 0.16, "vol": 0.7, "attack": 0.006, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 3200.0, "lp1": 350.0, "len": 0.2, "vol": 0.6, "attack": 0.006, "release": 0.08, "seed": 0x1E5A},
			{"wave": "noise", "f0": 7000.0, "lp0": 5000.0, "at": 0.05, "len": 0.09, "vol": 0.28, "decay": 28.0, "attack": 0.002, "release": 0.03, "seed": 0x1E61},
		],
	},
	&"vulture_hit": {
		# Non-lethal hit: a clipped squawk with a feather puff.
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1100.0, "f1": 1600.0, "len": 0.07, "vol": 0.4, "attack": 0.002, "release": 0.02},
			{"wave": "noise", "f0": 7000.0, "len": 0.06, "vol": 0.3, "decay": 50.0, "attack": 0.001},
		],
	},
	&"vulture_death": {
		# A long falling croak over a dull thump and a last flutter.
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 900.0, "f1": 240.0, "len": 0.4, "vol": 0.4, "vib_rate": 12.0, "vib_depth": 0.05, "attack": 0.005, "release": 0.1},
			{"wave": "triangle", "f0": 140.0, "f1": 55.0, "at": 0.05, "len": 0.2, "vol": 0.45, "attack": 0.002},
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 800.0, "at": 0.2, "len": 0.18, "vol": 0.25, "attack": 0.01, "release": 0.06, "seed": 0x7A21},
		],
	},
	&"scorpion_click": {
		# Spawn voice: three dry chitin clicks.
		"volume_db": -17.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.03, "vol": 0.5, "decay": 90.0, "attack": 0.001},
			{"wave": "noise", "f0": 8000.0, "at": 0.08, "len": 0.03, "vol": 0.45, "decay": 90.0, "attack": 0.001},
			{"wave": "noise", "f0": 10000.0, "at": 0.15, "len": 0.03, "vol": 0.5, "decay": 90.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.125, "f0": 2400.0, "f1": 1800.0, "at": 0.15, "len": 0.03, "vol": 0.15, "release": 0.01},
		],
	},
	&"scorpion_burrow": {
		# Digging in: a LOW, dark scraping slide (closing filter, slow scrape
		# modulation) over a sinking body tone. The noise clock is 1.8 kHz
		# (not the full 22.05 kHz white clock): its sample-and-hold spectrum
		# nulls at the clock, and the 18 Hz clock vibrato is the audible scrape;
		# the one-pole filter starts at 700 Hz, so the 6 dB/oct tail leaves
		# little energy above 2 kHz (darker than the 3.8 kHz-clock emergence).
		"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 1800.0, "lp0": 700.0, "lp1": 260.0, "len": 0.42, "vol": 0.7, "vib_rate": 18.0, "vib_depth": 0.25, "attack": 0.03, "release": 0.14, "seed": 0x5D19},
			{"wave": "triangle", "f0": 120.0, "f1": 55.0, "len": 0.4, "vol": 0.4, "attack": 0.03, "release": 0.1},
		],
	},
	&"scorpion_warning": {
		# EMERGE WARNING (one per ambush): a clear rising rumble with a tremor,
		# a mid-band pulse riding on it (keeps the tell audible over gunfire and
		# hazards without more gain) and a dry click near its end; 0.82 s
		# inside the 1.0 s wait under the marked circle.
		"volume_db": -11.0, "pitch_jitter": 0.03, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 52.0, "f1": 88.0, "len": 0.82, "vol": 0.42, "vib_rate": 12.0, "vib_depth": 0.14, "attack": 0.08, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 260.0, "lp1": 1100.0, "len": 0.82, "vol": 0.35, "vib_rate": 12.0, "vib_depth": 0.3, "attack": 0.12, "release": 0.1, "seed": 0x3B77},
			{"wave": "pulse", "duty": 0.25, "f0": 240.0, "f1": 420.0, "at": 0.1, "len": 0.66, "vol": 0.16, "vib_rate": 12.0, "vib_depth": 0.1, "attack": 0.1, "release": 0.08},
			{"wave": "noise", "f0": 9000.0, "lp0": 6000.0, "at": 0.72, "len": 0.05, "vol": 0.28, "decay": 60.0, "attack": 0.002, "release": 0.02, "seed": 0x3B7D},
		],
	},
	&"scorpion_emerge": {
		# Breaking the surface: a COARSE, grainy sand burst (low noise clock)
		# with a short spray and a rising scrape tone.
		"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 3800.0, "lp0": 900.0, "lp1": 3000.0, "len": 0.3, "vol": 0.7, "attack": 0.008, "release": 0.12, "seed": 0x6E03},
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 600.0, "at": 0.06, "len": 0.2, "vol": 0.3, "decay": 9.0, "attack": 0.004, "release": 0.06, "seed": 0x6E0B},
			{"wave": "triangle", "f0": 85.0, "f1": 190.0, "len": 0.26, "vol": 0.32, "attack": 0.008, "release": 0.07},
		],
	},
	&"scorpion_rattle": {
		# Tail cocked: a SHORT bright chitin rattle (one per windup).
		"volume_db": -13.0, "pitch_jitter": 0.05, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 11000.0, "lp0": 7500.0, "len": 0.28, "vol": 0.45, "vib_rate": 30.0, "vib_depth": 0.6, "attack": 0.006, "release": 0.06, "seed": 0x2C31},
			{"wave": "pulse", "duty": 0.125, "f0": 1900.0, "f1": 2400.0, "len": 0.28, "vol": 0.12, "vib_rate": 30.0, "vib_depth": 0.08, "attack": 0.006, "release": 0.06},
		],
	},
	&"scorpion_sting": {
		# The strike: a sharp snap, a short venomous hiss and a small body hit.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 1800.0, "f1": 430.0, "len": 0.05, "vol": 0.5, "attack": 0.006, "release": 0.015},
			{"wave": "noise", "f0": 22050.0, "lp0": 6500.0, "lp1": 1900.0, "at": 0.02, "len": 0.17, "vol": 0.42, "attack": 0.004, "release": 0.07, "seed": 0x2F68},
			{"wave": "triangle", "f0": 230.0, "f1": 80.0, "len": 0.1, "vol": 0.35, "attack": 0.006, "release": 0.03},
		],
	},
	&"scorpion_hit": {
		# Non-lethal hit: a hard carapace tick.
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 12000.0, "len": 0.04, "vol": 0.5, "decay": 70.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 900.0, "f1": 700.0, "len": 0.05, "vol": 0.3, "attack": 0.001, "release": 0.02},
		],
	},
	&"scorpion_death": {
		# A crunching shell crack and a fading leg scrabble.
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 10000.0, "len": 0.14, "vol": 0.6, "decay": 20.0, "attack": 0.001},
			{"wave": "triangle", "f0": 170.0, "f1": 50.0, "len": 0.22, "vol": 0.45, "attack": 0.002, "release": 0.05},
			{"wave": "noise", "f0": 9000.0, "at": 0.15, "len": 0.25, "vol": 0.2, "vib_rate": 28.0, "vib_depth": 0.5, "attack": 0.01, "release": 0.08},
		],
	},
	# The Forgotten Shelter: a soft reveal in the world, a quiet paused open
	# cue and a warm reward chord. Own small groups, like the Insight cues.
	&"shelter_reveal": {
		"volume_db": -17.0, "group": &"encounter_world", "max_voices": 1,
		"min_interval": 0.5, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 62, "len": 0.35, "vol": 0.3, "attack": 0.04, "release": 0.15},
			{"wave": "triangle", "note": 69, "at": 0.18, "len": 0.4, "vol": 0.25, "attack": 0.04, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 1600.0, "len": 0.6, "vol": 0.08, "attack": 0.2, "release": 0.25, "seed": 0x48D1},
		],
	},
	&"shelter_open": {
		"volume_db": -13.0, "group": &"encounter_ui", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 57, "len": 0.25, "vol": 0.3, "release": 0.12},
			{"wave": "pulse", "duty": 0.25, "note": 64, "at": 0.1, "len": 0.25, "vol": 0.18, "release": 0.12},
		],
	},
	&"shelter_claim": {
		"volume_db": -11.0, "group": &"encounter_reward", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 62, "len": 0.2, "vol": 0.3},
			{"wave": "triangle", "note": 66, "at": 0.1, "len": 0.2, "vol": 0.28},
			{"wave": "triangle", "note": 69, "at": 0.2, "len": 0.45, "vol": 0.32, "release": 0.25},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.3, "len": 0.35, "vol": 0.12, "release": 0.2},
		],
	},
	&"puddle_hiss": {
		# Puddle turns ACTIVE (one per puddle, LAVA/POISON PIXEL pass): a wet
		# acid hiss whose low-pass opens fast, a fine short-mode sizzle on top
		# and two wet rising bloops. Clearly later and thinner than the
		# bloated_death body burst that started the warning.
		"volume_db": -14.0, "pitch_jitter": 0.06, "group": &"hazard", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 5200.0, "len": 0.36, "vol": 0.6, "attack": 0.02, "release": 0.16, "seed": 0x3A51},
			{"wave": "noise", "short": true, "f0": 15000.0, "f1": 11000.0, "at": 0.03, "len": 0.24, "vol": 0.1, "attack": 0.03, "release": 0.12},
			{"wave": "triangle", "f0": 170.0, "f1": 430.0, "at": 0.06, "len": 0.07, "vol": 0.4, "attack": 0.004, "release": 0.02},
			{"wave": "triangle", "f0": 210.0, "f1": 520.0, "at": 0.2, "len": 0.06, "vol": 0.32, "attack": 0.004, "release": 0.02},
			{"wave": "noise", "f0": 6000.0, "at": 0.26, "len": 0.015, "vol": 0.18, "decay": 120.0, "attack": 0.001},
		],
	},
	&"puddle_bubble": {
		# Quiet ambient "bloop ... pop, bloop ... pop" (LAVA/POISON PIXEL pass).
		# HazardField plays at most one per ambient_interval (1.6 s) for ALL
		# puddles together, only while one is active near the player; one
		# voice, 0.8 s throttle as a safety net. The two bloops start at 0.0
		# and 0.16 s, the offsets HazardPixelView.FEATURED_POP_SECONDS uses for
		# the two visible pops of an ACCEPTED cue. Decorative: steal_pool =
		# false, it only ever takes a free voice.
		"volume_db": -21.0, "pitch_jitter": 0.12, "group": &"hazard_ambient", "max_voices": 1,
		"min_interval": 0.8, "steal": false, "priority": 0, "steal_pool": false, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 160.0, "f1": 430.0, "at": 0.0, "len": 0.075, "vol": 0.6, "attack": 0.004, "release": 0.02},
			{"wave": "noise", "f0": 7000.0, "at": 0.07, "len": 0.014, "vol": 0.2, "decay": 140.0, "attack": 0.001},
			{"wave": "triangle", "f0": 200.0, "f1": 520.0, "at": 0.16, "len": 0.065, "vol": 0.5, "attack": 0.004, "release": 0.02},
			{"wave": "noise", "f0": 8000.0, "at": 0.222, "len": 0.012, "vol": 0.16, "decay": 150.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 450.0, "lp1": 260.0, "len": 0.27, "vol": 0.12, "attack": 0.03, "release": 0.09, "seed": 0x6E19},
		],
	},

	# ---------------- Boss and oasis --------------------------------------
	# Original synth sounds; all gameplay sounds (cut on Pause/Restart/Title).
	# One cue per EVENT (a warning, a windup, an attack, an emergence, a
	# drink), never per frame. Boss telegraph/attack cues use weapon priority
	# (1) so a crowd of enemy noises can never drop a warning; the arrival
	# warning, the death payoff and the oasis chimes use priority 2 like the
	# other player-state cues. Hits on the boss have their own one-voice group
	# with a 90 ms throttle, so a pistol stream or a shotgun blast of eleven
	# pellets produces one dull thud, not a buzz.
	&"boss_warning": {
		# Arrival warning (one per warning): a slow detuned low horn swelling
		# over a sand rumble, with a sour minor-second whine (B/C) on top.
		"volume_db": -8.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 58.0, "f1": 62.0, "len": 1.7, "vol": 0.5, "vib_rate": 3.5, "vib_depth": 0.03, "attack": 0.35, "release": 0.5},
			{"wave": "pulse", "duty": 0.25, "f0": 87.0, "f1": 92.0, "len": 1.7, "vol": 0.25, "vib_rate": 3.1, "vib_depth": 0.025, "attack": 0.4, "release": 0.5},
			{"wave": "triangle", "f0": 41.0, "f1": 46.0, "len": 1.8, "vol": 0.55, "attack": 0.3, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 250.0, "lp1": 700.0, "len": 1.8, "vol": 0.35, "attack": 0.4, "release": 0.6, "seed": 0x7A11},
			{"wave": "pulse", "duty": 0.125, "note": 71, "at": 0.6, "len": 1.0, "vol": 0.1, "vib_rate": 7.0, "vib_depth": 0.01, "attack": 0.2, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 72, "at": 0.6, "len": 1.0, "vol": 0.08, "attack": 0.2, "release": 0.3},
		],
	},
	&"boss_emerge": {
		# The boss rises (Abomination pixel layers; playback fields fixed): a deep
		# heave thump, the sand bursting open, COARSE low-clock chips thrown up
		# and pattering down, a growling roar glide and a short settling hiss.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 130.0, "f1": 36.0, "len": 0.45, "vol": 0.7, "attack": 0.003, "release": 0.12},
			{"wave": "noise", "f0": 22050.0, "lp0": 350.0, "lp1": 3000.0, "at": 0.02, "len": 0.5, "vol": 0.6, "attack": 0.03, "release": 0.25, "seed": 0x1C5A},
			{"wave": "noise", "f0": 3000.0, "f1": 900.0, "at": 0.08, "len": 0.55, "vol": 0.3, "attack": 0.02, "release": 0.3, "seed": 0x47E1},
			{"wave": "pulse", "duty": 0.5, "f0": 72.0, "f1": 105.0, "at": 0.18, "len": 0.8, "vol": 0.38, "vib_rate": 17.0, "vib_depth": 0.08, "attack": 0.1, "release": 0.3},
			{"wave": "noise", "f0": 22050.0, "lp0": 2600.0, "lp1": 220.0, "at": 0.55, "len": 0.5, "vol": 0.35, "attack": 0.04, "release": 0.3, "seed": 0x2D88},
		],
	},
	&"boss_burrow": {
		# The boss sinks away to relocate (Abomination pixel layers; playback fields
		# fixed): a SHORT, LOW sand suction - muffled sand swelling in while
		# its low-pass closes further, slow coarse grains, a sinking sub glide
		# and a muffled settle once the body is gone. Kept darker than the
		# emergence's thrown-up chips as a whole cue, not only as it closes.
		"volume_db": -11.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1000.0, "lp1": 180.0, "len": 0.55, "vol": 0.75, "attack": 0.18, "release": 0.06, "seed": 0x2B71},
			{"wave": "noise", "f0": 900.0, "f1": 350.0, "len": 0.5, "vol": 0.22, "attack": 0.1, "release": 0.12, "seed": 0x1D93},
			{"wave": "triangle", "f0": 120.0, "f1": 40.0, "at": 0.05, "len": 0.6, "vol": 0.5, "attack": 0.03, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 150.0, "at": 0.5, "len": 0.25, "vol": 0.25, "attack": 0.01, "release": 0.15, "seed": 0x6C25},
		],
	},
	&"boss_roar": {
		# CHARGE telegraph (one per windup): a guttural roar rising over 0.9 s
		# (the reaction window is 1.0 s) with a thin whine in its second half,
		# so the ear hears the sprint coming. Lower and longer than the
		# Jackal's growl.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 65.0, "f1": 120.0, "len": 0.9, "vol": 0.55, "vib_rate": 22.0, "vib_depth": 0.1, "attack": 0.05, "release": 0.12},
			{"wave": "noise", "f0": 22050.0, "lp0": 350.0, "lp1": 1400.0, "len": 0.9, "vol": 0.45, "attack": 0.05, "release": 0.12, "seed": 0x2F17},
			{"wave": "pulse", "duty": 0.125, "f0": 300.0, "f1": 900.0, "at": 0.45, "len": 0.45, "vol": 0.16, "attack": 0.05, "release": 0.06},
		],
	},
	&"boss_slam_windup": {
		# SLAM telegraph (one per windup, LAVA/POISON PIXEL pass): a rising
		# underground rumble (filtered noise opening up over a slow sub swell),
		# a strained low growl and four dry crust cracks that come faster
		# towards the eruption. It ends by 1.02 s, before the 1.1 s warning.
		"volume_db": -9.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 180.0, "lp1": 950.0, "len": 1.0, "vol": 0.6, "attack": 0.25, "release": 0.08, "seed": 0x2C47},
			{"wave": "triangle", "f0": 42.0, "f1": 68.0, "len": 1.0, "vol": 0.55, "attack": 0.3, "release": 0.08, "vib_rate": 6.0, "vib_depth": 0.04},
			{"wave": "pulse", "duty": 0.25, "f0": 72.0, "f1": 118.0, "at": 0.15, "len": 0.85, "vol": 0.22, "vib_rate": 11.0, "vib_depth": 0.07, "attack": 0.2, "release": 0.08},
			{"wave": "noise", "f0": 11000.0, "at": 0.38, "len": 0.03, "vol": 0.22, "decay": 110.0, "attack": 0.001},
			{"wave": "noise", "f0": 10000.0, "at": 0.62, "len": 0.03, "vol": 0.28, "decay": 110.0, "attack": 0.001},
			{"wave": "noise", "f0": 12000.0, "at": 0.8, "len": 0.03, "vol": 0.32, "decay": 110.0, "attack": 0.001},
			{"wave": "noise", "f0": 11000.0, "at": 0.92, "len": 0.03, "vol": 0.36, "decay": 110.0, "attack": 0.001},
		],
	},
	&"boss_charge": {
		# The sprint starts (Abomination pixel layers; playback fields fixed): a
		# heavy stomp with a dry impact tick, a ROLLING low growl (fast vibrato
		# on a hollow square) under a rush of sand opening up, and coarse grit.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 150.0, "f1": 40.0, "len": 0.22, "vol": 0.8, "attack": 0.002, "release": 0.06},
			{"wave": "noise", "f0": 12000.0, "len": 0.04, "vol": 0.35, "decay": 80.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 62.0, "f1": 78.0, "at": 0.04, "len": 0.5, "vol": 0.32, "vib_rate": 14.0, "vib_depth": 0.12, "attack": 0.02, "release": 0.15},
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 3800.0, "at": 0.05, "len": 0.45, "vol": 0.6, "attack": 0.08, "release": 0.2, "seed": 0x5E3B},
			{"wave": "noise", "f0": 2400.0, "f1": 1400.0, "at": 0.1, "len": 0.4, "vol": 0.15, "attack": 0.05, "release": 0.15, "seed": 0x3A6F},
		],
	},
	&"boss_slam": {
		# The slam erupts as the centre disc fires (played ONCE by the boss on
		# ATTACK entry; the boss_slam hazard itself has no activation cue, LAVA/
		# POISON PIXEL pass): a dry crust crack, bass pressure (a falling sub
		# triangle and a decaying square body), a hot noisy eruption whose
		# low-pass opens and closes again, and a quiet falling settle as the
		# column sinks.
		"volume_db": -7.0, "pitch_jitter": 0.03, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 12000.0, "len": 0.05, "vol": 0.7, "decay": 70.0, "attack": 0.001},
			{"wave": "noise", "short": true, "f0": 4200.0, "at": 0.008, "len": 0.04, "vol": 0.25, "decay": 60.0, "attack": 0.001},
			{"wave": "triangle", "f0": 110.0, "f1": 32.0, "len": 0.62, "vol": 0.85, "attack": 0.002, "release": 0.16},
			{"wave": "pulse", "duty": 0.5, "f0": 70.0, "f1": 38.0, "at": 0.01, "len": 0.42, "vol": 0.35, "decay": 5.0, "attack": 0.002, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 5200.0, "at": 0.02, "len": 0.22, "vol": 0.55, "attack": 0.01, "release": 0.04, "seed": 0x33C1},
			{"wave": "noise", "f0": 22050.0, "lp0": 4600.0, "lp1": 700.0, "at": 0.22, "len": 0.48, "vol": 0.42, "attack": 0.01, "release": 0.2, "seed": 0x51A7},
			{"wave": "noise", "f0": 22050.0, "lp0": 700.0, "lp1": 160.0, "at": 0.62, "len": 0.38, "vol": 0.18, "attack": 0.04, "release": 0.2, "seed": 0x1F3D},
		],
	},
	&"boss_pulse": {
		# The six ring columns erupt (HazardField requests one per disc on
		# activation; this group's single voice and 0.15 s throttle merge the
		# six simultaneous discs into ONE cue, never six bass hits). LAVA/
		# POISON PIXEL pass: a shorter, lighter, higher eruption than the
		# slam - a small crack, a mid body without a sub drop and a quick
		# opening hiss.
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 12000.0, "len": 0.035, "vol": 0.5, "decay": 90.0, "attack": 0.001},
			{"wave": "triangle", "f0": 190.0, "f1": 85.0, "len": 0.16, "vol": 0.6, "attack": 0.002, "release": 0.04},
			{"wave": "noise", "f0": 22050.0, "lp0": 1400.0, "lp1": 4800.0, "at": 0.01, "len": 0.12, "vol": 0.45, "attack": 0.008, "release": 0.03, "seed": 0x4D2A},
			{"wave": "noise", "f0": 22050.0, "lp0": 4000.0, "lp1": 900.0, "at": 0.12, "len": 0.18, "vol": 0.3, "attack": 0.01, "release": 0.1, "seed": 0x2E61},
			{"wave": "pulse", "duty": 0.125, "f0": 640.0, "f1": 300.0, "at": 0.005, "len": 0.08, "vol": 0.14, "attack": 0.002, "release": 0.03},
		],
	},
	# ---- Abomination Escalation: the GRAVE QUAKE (stage >= 2 only) ----
	# ONE tell per windup (shared boss_tell group: never stacks with another
	# boss's tell) and ONE strike per ring beat (only one arc per ring carries
	# the id; shared boss_pulse group, one voice, 0.15 s throttle: the three
	# beats 0.5 s apart all play, a duplicate never). Timbre: hollow war-drum pounds
	# and cracking earth, unlike the slam's metallic crack and the Pursuer's
	# funeral bells. Original, generated in code.
	&"abomination_quake_tell": {
		# Quake windup (1.4 s; Abomination pixel layers, playback fields fixed): the
		# SAME three accelerating low drum pounds (0.0 / 0.5 / 0.85 s), each
		# now with a dry earth-crack tick, under a swelling ground rumble and a
		# sour groan; after the last pound a coarse low-clock crackle rises
		# towards the first burst, ending tight by 1.3 s.
		"volume_db": -8.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 110.0, "f1": 42.0, "len": 0.22, "vol": 0.75, "attack": 0.002, "release": 0.06},
			{"wave": "triangle", "f0": 115.0, "f1": 42.0, "at": 0.5, "len": 0.22, "vol": 0.8, "attack": 0.002, "release": 0.06},
			{"wave": "triangle", "f0": 120.0, "f1": 40.0, "at": 0.85, "len": 0.22, "vol": 0.85, "attack": 0.002, "release": 0.06},
			{"wave": "noise", "f0": 9000.0, "at": 0.01, "len": 0.05, "vol": 0.3, "decay": 60.0, "attack": 0.001, "seed": 0x4E21},
			{"wave": "noise", "f0": 8500.0, "at": 0.51, "len": 0.05, "vol": 0.34, "decay": 60.0, "attack": 0.001, "seed": 0x29B3},
			{"wave": "noise", "f0": 8000.0, "at": 0.86, "len": 0.05, "vol": 0.4, "decay": 60.0, "attack": 0.001, "seed": 0x6D17},
			{"wave": "noise", "f0": 22050.0, "lp0": 160.0, "lp1": 650.0, "len": 1.3, "vol": 0.38, "attack": 0.35, "release": 0.15, "seed": 0x7A91},
			{"wave": "pulse", "duty": 0.25, "f0": 66.0, "f1": 100.0, "at": 0.3, "len": 0.95, "vol": 0.18, "vib_rate": 7.0, "vib_depth": 0.05, "attack": 0.2, "release": 0.12},
			{"wave": "noise", "f0": 1400.0, "f1": 2600.0, "at": 0.9, "len": 0.4, "vol": 0.2, "attack": 0.05, "release": 0.1, "seed": 0x5B2D},
		],
	},
	&"abomination_quake_strike": {
		# One band bursts (one per ring; Abomination pixel layers, playback fields
		# fixed): a deep pound, a sharp split, CHUNKY low-clock stone grit
		# with a second chunk, and a short falling debris tail.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 100.0, "f1": 34.0, "len": 0.3, "vol": 0.85, "attack": 0.002, "release": 0.08},
			{"wave": "noise", "f0": 12000.0, "len": 0.03, "vol": 0.5, "decay": 90.0, "attack": 0.001},
			{"wave": "noise", "f0": 2200.0, "f1": 800.0, "at": 0.01, "len": 0.18, "vol": 0.4, "decay": 12.0, "attack": 0.002, "release": 0.04, "seed": 0x3D5B},
			{"wave": "noise", "short": true, "f0": 3000.0, "at": 0.06, "len": 0.07, "vol": 0.2, "decay": 35.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 1800.0, "lp1": 240.0, "at": 0.02, "len": 0.32, "vol": 0.4, "attack": 0.004, "release": 0.12, "seed": 0x6A1F},
		],
	},
	&"boss_hit": {
		# Non-lethal hit on the boss: a dull, meaty thud (see header note).
		"volume_db": -13.0, "pitch_jitter": 0.1, "group": &"boss_hit", "max_voices": 1, "min_interval": 0.09,
		"steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1300.0, "lp1": 260.0, "len": 0.1, "vol": 0.8, "attack": 0.002, "release": 0.04},
			{"wave": "triangle", "f0": 170.0, "f1": 90.0, "len": 0.09, "vol": 0.5, "attack": 0.002, "release": 0.03},
		],
	},
	&"boss_death": {
		# The collapse: a long falling roar, a crashing sand avalanche and a
		# final sub thump. Priority 2 so nothing can drop the payoff.
		"volume_db": -6.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 130.0, "f1": 38.0, "len": 1.5, "vol": 0.5, "vib_rate": 14.0, "vib_depth": 0.08, "attack": 0.02, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 4000.0, "lp1": 180.0, "len": 1.8, "vol": 0.6, "attack": 0.01, "release": 0.7, "seed": 0x6B5D},
			{"wave": "triangle", "f0": 90.0, "f1": 28.0, "at": 0.9, "len": 0.9, "vol": 0.7, "attack": 0.005, "release": 0.4},
			{"wave": "noise", "f0": 6000.0, "len": 0.3, "vol": 0.5, "decay": 10.0, "attack": 0.001},
		],
	},
	# ---------------- Optional boss: the Thirsting Saint --------------
	# Same mixing rules as the Dune Abomination above: one cue per event,
	# shared boss groups (boss_alert / boss_body / boss_tell / boss_attack /
	# boss_pulse / boss_hit / boss_death) so the two bosses can never stack
	# voices, glassy "water and mirror" timbres so the optional boss reads
	# differently from the brute. All original, generated in code.
	# SAINT PIXEL EFFECTS (Thirsting Saint): the eight attack / relocation cues
	# below define their voicing in the LAYERS only (volume, group, voices, interval, steal,
	# priority, pitch jitter and gameplay flags are fixed playback contract); each plays
	# once at its existing source transition. Glass = thin 12.5 % pulse pings
	# with fast decay; water = filtered noise; sand = clocked short grains.
	&"saint_warning": {
		# Arrival warning: a slow falling glass chime (A5 E5 C#5 A4), each note
		# now with a thin octave glass ping, over a low hollow drone and a faint
		# water rush, ending on a sour high whine.
		"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 81, "len": 0.5, "vol": 0.35, "decay": 3.0, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 93, "len": 0.14, "vol": 0.1, "decay": 18.0, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "note": 76, "at": 0.35, "len": 0.5, "vol": 0.35, "decay": 3.0, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.35, "len": 0.14, "vol": 0.09, "decay": 18.0, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "note": 73, "at": 0.7, "len": 0.6, "vol": 0.35, "decay": 2.5, "release": 0.25},
			{"wave": "pulse", "duty": 0.125, "note": 85, "at": 0.7, "len": 0.14, "vol": 0.08, "decay": 18.0, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "note": 69, "at": 1.05, "len": 0.8, "vol": 0.4, "decay": 2.0, "release": 0.35},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 1.05, "len": 0.16, "vol": 0.08, "decay": 16.0, "attack": 0.002, "release": 0.05},
			{"wave": "pulse", "duty": 0.5, "f0": 55.0, "f1": 52.0, "len": 1.9, "vol": 0.3, "vib_rate": 2.5, "vib_depth": 0.02, "attack": 0.4, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 1600.0, "len": 1.8, "vol": 0.16, "attack": 0.6, "release": 0.6, "seed": 0x51A7},
			{"wave": "pulse", "duty": 0.125, "note": 92, "note_to": 91, "at": 1.1, "len": 0.7, "vol": 0.06, "vib_rate": 6.0, "vib_depth": 0.01, "attack": 0.2, "release": 0.25},
		],
	},
	&"saint_emerge": {
		# Rising from the mirror (relocation arrival): a short dry spill of sand
		# grains first, then the bubbling upward water sweep and a soft
		# choir-like pulse swelling into a bell with one glass ping.
		"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 7000.0, "len": 0.32, "vol": 0.3, "decay": 9.0, "attack": 0.004, "release": 0.08, "seed": 0x2B62},
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 2400.0, "at": 0.1, "len": 0.95, "vol": 0.42, "attack": 0.08, "release": 0.3, "seed": 0x2B61},
			{"wave": "pulse", "duty": 0.25, "note": 57, "note_to": 64, "at": 0.1, "len": 1.0, "vol": 0.26, "vib_rate": 5.0, "vib_depth": 0.015, "attack": 0.2, "release": 0.3},
			{"wave": "triangle", "note": 76, "at": 0.9, "len": 0.5, "vol": 0.36, "decay": 3.5, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.9, "len": 0.14, "vol": 0.07, "decay": 18.0, "attack": 0.002, "release": 0.05},
		],
	},
	&"saint_burrow": {
		# Sinking away (relocation, not a lunge): a draining gurgle falling into
		# the sand, a restrained grainy sand trickle and one last glint.
		"volume_db": -11.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 250.0, "len": 0.8, "vol": 0.6, "attack": 0.05, "release": 0.3, "seed": 0x3C29},
			{"wave": "noise", "f0": 5200.0, "f1": 2400.0, "at": 0.05, "len": 0.55, "vol": 0.18, "decay": 4.0, "attack": 0.02, "release": 0.15, "seed": 0x3C2A},
			{"wave": "triangle", "note": 64, "note_to": 45, "len": 0.7, "vol": 0.32, "attack": 0.02, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 84, "note_to": 76, "at": 0.62, "len": 0.16, "vol": 0.06, "decay": 12.0, "attack": 0.002, "release": 0.06},
		],
	},
	&"saint_reflection": {
		# The EARLY tell (one per reflection stage): a cool mirrored shimmer,
		# an upward and a downward glide crossing each other under three
		# rising glass pings; ends before the 0.6 s reflection stage does.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 79, "note_to": 88, "len": 0.42, "vol": 0.3, "attack": 0.02, "release": 0.12},
			{"wave": "triangle", "note": 88, "note_to": 79, "len": 0.42, "vol": 0.26, "attack": 0.02, "release": 0.12},
			{"wave": "pulse", "duty": 0.125, "note": 96, "len": 0.12, "vol": 0.12, "decay": 20.0, "attack": 0.002, "release": 0.05},
			{"wave": "pulse", "duty": 0.125, "note": 100, "at": 0.08, "len": 0.12, "vol": 0.1, "decay": 20.0, "attack": 0.002, "release": 0.05},
			{"wave": "pulse", "duty": 0.125, "note": 103, "at": 0.17, "len": 0.14, "vol": 0.08, "decay": 18.0, "attack": 0.002, "release": 0.06},
			{"wave": "noise", "short": true, "f0": 12000.0, "len": 0.38, "vol": 0.05, "attack": 0.1, "release": 0.15},
		],
	},
	&"saint_lunge_tell": {
		# LUNGE telegraph: a glass tick as the lane appears, a rising thirsty
		# wail with a tight vibrato over a low string-like pulse, and a thin
		# air swell rising into the sprint; inside the 0.9 s reaction window.
		"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 91, "len": 0.12, "vol": 0.1, "decay": 18.0, "attack": 0.002, "release": 0.05},
			{"wave": "pulse", "duty": 0.25, "note": 64, "note_to": 76, "len": 0.82, "vol": 0.32, "vib_rate": 11.0, "vib_depth": 0.03, "attack": 0.05, "release": 0.1},
			{"wave": "pulse", "duty": 0.5, "note": 40, "len": 0.82, "vol": 0.26, "attack": 0.05, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 2400.0, "len": 0.82, "vol": 0.18, "attack": 0.3, "release": 0.1, "seed": 0x1D3F},
			{"wave": "noise", "f0": 22050.0, "lp0": 2500.0, "lp1": 7000.0, "at": 0.5, "len": 0.32, "vol": 0.1, "attack": 0.25, "release": 0.04, "seed": 0x1D40},
		],
	},
	&"saint_lunge": {
		# The lunge starts: an airy, sharp cut - a bright air rush whose
		# low-pass closes, a short glassy transient, a thin falling slice and a
		# light body push (no heavy bass: the sprint, not a hit).
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 7000.0, "lp1": 1800.0, "len": 0.42, "vol": 0.55, "attack": 0.004, "release": 0.2, "seed": 0x6A1D},
			{"wave": "noise", "short": true, "f0": 11000.0, "len": 0.05, "vol": 0.25, "decay": 50.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.125, "f0": 1500.0, "f1": 520.0, "len": 0.09, "vol": 0.16, "attack": 0.002, "release": 0.03},
			{"wave": "triangle", "f0": 200.0, "f1": 70.0, "len": 0.12, "vol": 0.3, "attack": 0.002, "release": 0.04},
		],
	},
	&"saint_pools_tell": {
		# POOLS telegraph: three falling drops (one per pool), each with a thin
		# glass plink, over a slow minor-second pulse and a cool water swell
		# filling up, so the ear counts the circles; inside the 1.2 s warning.
		# The first drop is a little louder: the pad is still fading in under
		# it, so it would otherwise read weaker than drops two and three.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 84, "note_to": 72, "len": 0.12, "vol": 0.44, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.125, "note": 96, "len": 0.08, "vol": 0.08, "decay": 25.0, "attack": 0.002, "release": 0.03},
			{"wave": "triangle", "note": 83, "note_to": 71, "at": 0.3, "len": 0.12, "vol": 0.36, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.125, "note": 95, "at": 0.3, "len": 0.08, "vol": 0.08, "decay": 25.0, "attack": 0.002, "release": 0.03},
			{"wave": "triangle", "note": 82, "note_to": 70, "at": 0.6, "len": 0.12, "vol": 0.36, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.125, "note": 94, "at": 0.6, "len": 0.08, "vol": 0.08, "decay": 25.0, "attack": 0.002, "release": 0.03},
			{"wave": "pulse", "duty": 0.5, "note": 52, "len": 1.1, "vol": 0.12, "attack": 0.1, "release": 0.2},
			{"wave": "pulse", "duty": 0.5, "note": 53, "len": 1.1, "vol": 0.08, "attack": 0.1, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 350.0, "lp1": 1500.0, "at": 0.2, "len": 0.9, "vol": 0.1, "attack": 0.5, "release": 0.15, "seed": 0x5E11},
		],
	},
	&"saint_pool_burst": {
		# The pools turn harmful (HazardField plays it once per disc; this
		# group's single voice and 0.15 s throttle merge the discs to ONE): a
		# bright liquid slap - a crisp transient, a high splash whose low-pass
		# closes, a light FALLING body (never the poison's rising wet bass
		# bloops) and a short glassy overtone with one high drip.
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 10000.0, "len": 0.04, "vol": 0.3, "decay": 60.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 6500.0, "lp1": 900.0, "len": 0.34, "vol": 0.55, "attack": 0.003, "release": 0.14, "seed": 0x4E11},
			{"wave": "triangle", "f0": 340.0, "f1": 150.0, "len": 0.13, "vol": 0.42, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.25, "note": 93, "at": 0.02, "len": 0.18, "vol": 0.16, "decay": 8.0, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "f0": 1300.0, "f1": 760.0, "at": 0.13, "len": 0.06, "vol": 0.14, "attack": 0.002, "release": 0.02},
		],
	},
	&"saint_hit": {
		# Non-lethal hit on the Saint: a short cracked-glass tick (throttled
		# like boss_hit, sharing its group so both bosses stay quiet).
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"boss_hit", "max_voices": 1, "min_interval": 0.09,
		"steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "len": 0.06, "vol": 0.5, "decay": 40.0, "attack": 0.001},
			{"wave": "triangle", "f0": 600.0, "f1": 380.0, "len": 0.08, "vol": 0.4, "attack": 0.002, "release": 0.03},
		],
	},
	&"saint_death": {
		# The Saint falls: a mirror shattering (bright noise burst + scattered
		# glass pings) and a long descending sigh resolving on a low A.
		"volume_db": -7.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "len": 0.4, "vol": 0.6, "decay": 7.0, "attack": 0.001, "release": 0.1, "seed": 0x7F03},
			{"wave": "triangle", "note": 93, "at": 0.05, "len": 0.2, "vol": 0.25, "decay": 12.0},
			{"wave": "triangle", "note": 88, "at": 0.15, "len": 0.2, "vol": 0.25, "decay": 12.0},
			{"wave": "triangle", "note": 91, "at": 0.27, "len": 0.2, "vol": 0.2, "decay": 12.0},
			{"wave": "pulse", "duty": 0.25, "note": 69, "note_to": 57, "at": 0.3, "len": 1.4, "vol": 0.3, "vib_rate": 5.0, "vib_depth": 0.02, "attack": 0.1, "release": 0.5},
			{"wave": "triangle", "note": 45, "at": 1.0, "len": 1.0, "vol": 0.5, "attack": 0.05, "release": 0.5},
		],
	},
	# ---------------- The hunter: the Gravebound Pursuer --------------
	# Same mixing rules as both bosses above: one cue per event, the SHARED
	# boss groups (boss_alert / boss_body / boss_tell / boss_attack /
	# boss_pulse / boss_death) and their voice limits, so no boss can stack
	# voices. Timbre: grave dirt (low filtered noise), dragged iron (detuned
	# pulse scrapes) and a tolling funeral bell (triangle with slow decay).
	# All original, generated in code; music reuses the existing boss cue.
	# PURSUER PIXEL EFFECTS (Gravebound Pursuer): the ten attack / relocation / phase
	# cues below define their voicing in the LAYERS only (volume, group, voices, interval, steal,
	# priority, pitch jitter and gameplay flags are fixed playback contract); each plays
	# once at its existing source transition. Bone = dry, short grainy noise
	# knocks (low LFSR clocks); blade metal = thin pulse glides; grave sand =
	# filtered noise. pursuer_death is untouched.
	&"pursuer_warning": {
		# Arrival: the two slow funeral-bell tolls (D3 then A2), each now with a
		# thin bell overtone and a dry double bone knock after it, over the
		# dragging-iron scrape and a grave-dirt rumble.
		"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 50, "len": 1.0, "vol": 0.45, "decay": 1.6, "release": 0.4},
			{"wave": "pulse", "duty": 0.125, "note": 62, "len": 0.5, "vol": 0.08, "decay": 5.0, "attack": 0.004, "release": 0.1},
			{"wave": "triangle", "note": 45, "at": 1.0, "len": 1.2, "vol": 0.5, "decay": 1.3, "release": 0.5},
			{"wave": "pulse", "duty": 0.125, "note": 57, "at": 1.0, "len": 0.5, "vol": 0.08, "decay": 5.0, "attack": 0.004, "release": 0.1},
			{"wave": "noise", "f0": 3200.0, "at": 0.55, "len": 0.06, "vol": 0.24, "decay": 45.0, "attack": 0.002, "seed": 0x6A81},
			{"wave": "noise", "f0": 3600.0, "at": 0.63, "len": 0.06, "vol": 0.2, "decay": 45.0, "attack": 0.002, "seed": 0x6A82},
			{"wave": "noise", "f0": 3000.0, "at": 1.6, "len": 0.06, "vol": 0.24, "decay": 45.0, "attack": 0.002, "seed": 0x6A83},
			{"wave": "noise", "f0": 3400.0, "at": 1.68, "len": 0.06, "vol": 0.2, "decay": 45.0, "attack": 0.002, "seed": 0x6A84},
			{"wave": "pulse", "duty": 0.125, "f0": 70.0, "f1": 120.0, "len": 2.0, "vol": 0.12, "vib_rate": 9.0, "vib_depth": 0.05, "attack": 0.3, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 900.0, "len": 2.1, "vol": 0.22, "attack": 0.6, "release": 0.6, "seed": 0x6A7E},
		],
	},
	&"pursuer_emerge": {
		# Rising out of its grave (restrained): a short spill of dry sand grains
		# first, then the dirt heave and the low groan, two bone clicks of the
		# body breaking the surface and a settling thud; ends by 1.2 s.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 6000.0, "len": 0.3, "vol": 0.28, "decay": 9.0, "attack": 0.004, "release": 0.08, "seed": 0x3E92},
			{"wave": "noise", "f0": 22050.0, "lp0": 250.0, "lp1": 1300.0, "at": 0.08, "len": 1.1, "vol": 0.5, "attack": 0.12, "release": 0.35, "seed": 0x3E91},
			{"wave": "pulse", "duty": 0.5, "f0": 55.0, "f1": 82.0, "at": 0.1, "len": 1.1, "vol": 0.3, "vib_rate": 4.0, "vib_depth": 0.04, "attack": 0.2, "release": 0.35},
			{"wave": "noise", "f0": 4200.0, "at": 0.62, "len": 0.05, "vol": 0.2, "decay": 50.0, "attack": 0.002, "seed": 0x3E93},
			{"wave": "noise", "f0": 3600.0, "at": 0.78, "len": 0.05, "vol": 0.18, "decay": 50.0, "attack": 0.002, "seed": 0x3E94},
			{"wave": "triangle", "f0": 150.0, "f1": 70.0, "at": 0.95, "len": 0.25, "vol": 0.3, "attack": 0.004, "release": 0.08},
		],
	},
	&"pursuer_burrow": {
		# Sinking back into the sand: the falling dirt slide darkening as it
		# drains, a restrained sand trickle, a falling groan and one last bone
		# click; ends inside the 0.9 s burrow.
		"volume_db": -10.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1600.0, "lp1": 200.0, "len": 0.8, "vol": 0.6, "attack": 0.05, "release": 0.3, "seed": 0x2D17},
			{"wave": "noise", "f0": 5200.0, "f1": 2200.0, "at": 0.04, "len": 0.5, "vol": 0.16, "decay": 4.5, "attack": 0.02, "release": 0.15, "seed": 0x2D18},
			{"wave": "triangle", "f0": 140.0, "f1": 50.0, "len": 0.75, "vol": 0.33, "attack": 0.02, "release": 0.2},
			{"wave": "noise", "f0": 3800.0, "at": 0.6, "len": 0.05, "vol": 0.14, "decay": 50.0, "attack": 0.002, "seed": 0x2D19},
		],
	},
	&"pursuer_cleave_tell": {
		# CLEAVE windup (1.2 s): dry bone / metal PREPARATION - four ratchet
		# clicks accelerating as the blade is drawn back, the rising thin iron
		# scrape over a low drone, a tight sand intake and one high catch of the
		# edge at 0.92 s; everything ends by 1.1 s, before the cut.
		"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 4500.0, "len": 0.05, "vol": 0.3, "decay": 55.0, "attack": 0.002, "seed": 0x5C21},
			{"wave": "noise", "f0": 4800.0, "at": 0.3, "len": 0.05, "vol": 0.3, "decay": 55.0, "attack": 0.002, "seed": 0x5C22},
			{"wave": "noise", "f0": 5100.0, "at": 0.55, "len": 0.05, "vol": 0.32, "decay": 55.0, "attack": 0.002, "seed": 0x5C23},
			{"wave": "noise", "f0": 5400.0, "at": 0.75, "len": 0.05, "vol": 0.34, "decay": 55.0, "attack": 0.002, "seed": 0x5C24},
			{"wave": "pulse", "duty": 0.125, "f0": 180.0, "f1": 460.0, "len": 1.05, "vol": 0.2, "vib_rate": 13.0, "vib_depth": 0.04, "attack": 0.05, "release": 0.08},
			{"wave": "noise", "f0": 22050.0, "lp0": 700.0, "lp1": 3400.0, "at": 0.35, "len": 0.75, "vol": 0.26, "attack": 0.45, "release": 0.03, "seed": 0x5C1E},
			{"wave": "triangle", "note": 38, "len": 1.05, "vol": 0.28, "attack": 0.1, "release": 0.1},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.92, "len": 0.12, "vol": 0.1, "decay": 22.0, "attack": 0.002, "release": 0.04},
		],
	},
	&"pursuer_cleave": {
		# The blade CUTS (the sector turns harmful): a short heavy slice - a
		# metallic snap, a bright whoosh whose low-pass closes, a falling blade
		# ring, a heavy thud of iron into sand and a dry bone crack; 0.31 s.
		"volume_db": -8.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 11000.0, "len": 0.03, "vol": 0.4, "decay": 80.0, "attack": 0.002},
			{"wave": "noise", "f0": 22050.0, "lp0": 6000.0, "lp1": 700.0, "len": 0.3, "vol": 0.55, "attack": 0.004, "release": 0.12, "seed": 0x7B2C},
			{"wave": "pulse", "duty": 0.25, "f0": 900.0, "f1": 220.0, "len": 0.14, "vol": 0.2, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "f0": 120.0, "f1": 42.0, "at": 0.05, "len": 0.26, "vol": 0.6, "attack": 0.002, "release": 0.08},
			{"wave": "noise", "f0": 3500.0, "at": 0.06, "len": 0.08, "vol": 0.22, "decay": 35.0, "attack": 0.002, "seed": 0x7B2D},
		],
	},
	&"pursuer_furrow_tell": {
		# FURROW warning (>= 1.3 s): an ASCENDING ground crackle - seven dry
		# grains, each faster and brighter (LFSR clock 1.5 -> 5.4 kHz) running
		# away under the sand, over a rising low groan and a dark rumble; ends
		# by 1.2 s.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 1500.0, "at": 0.08, "len": 0.06, "vol": 0.3, "decay": 40.0, "attack": 0.002, "seed": 0x1F01},
			{"wave": "noise", "f0": 2000.0, "at": 0.38, "len": 0.06, "vol": 0.3, "decay": 40.0, "attack": 0.002, "seed": 0x1F02},
			{"wave": "noise", "f0": 2600.0, "at": 0.6, "len": 0.06, "vol": 0.32, "decay": 42.0, "attack": 0.002, "seed": 0x1F03},
			{"wave": "noise", "f0": 3200.0, "at": 0.78, "len": 0.05, "vol": 0.32, "decay": 45.0, "attack": 0.002, "seed": 0x1F04},
			{"wave": "noise", "f0": 3900.0, "at": 0.92, "len": 0.05, "vol": 0.34, "decay": 48.0, "attack": 0.002, "seed": 0x1F05},
			{"wave": "noise", "f0": 4600.0, "at": 1.03, "len": 0.05, "vol": 0.34, "decay": 50.0, "attack": 0.002, "seed": 0x1F06},
			{"wave": "noise", "f0": 5400.0, "at": 1.12, "len": 0.05, "vol": 0.36, "decay": 52.0, "attack": 0.002, "seed": 0x1F07},
			{"wave": "pulse", "duty": 0.5, "note": 40, "note_to": 47, "len": 1.2, "vol": 0.22, "attack": 0.15, "release": 0.12},
			{"wave": "noise", "f0": 22050.0, "lp0": 180.0, "lp1": 700.0, "len": 1.2, "vol": 0.24, "attack": 0.3, "release": 0.1, "seed": 0x1F08},
		],
	},
	&"pursuer_furrow_erupt": {
		# One bone eruption (HazardField plays it once per segment; the pulse
		# group's single voice and 0.12 s throttle keep the staggered run tidy):
		# a dry snap, a short hollow bone knock, a dirt crunch and a thin dry
		# ring; 0.14 s, shorter than the 0.15 s stagger, so beats never smear.
		"volume_db": -11.0, "pitch_jitter": 0.08, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.12,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 6000.0, "len": 0.04, "vol": 0.45, "decay": 60.0, "attack": 0.002, "seed": 0x1B0F},
			{"wave": "triangle", "f0": 360.0, "f1": 130.0, "len": 0.11, "vol": 0.5, "attack": 0.002, "release": 0.035},
			{"wave": "noise", "f0": 22050.0, "lp0": 1400.0, "lp1": 300.0, "at": 0.01, "len": 0.13, "vol": 0.32, "attack": 0.003, "release": 0.05, "seed": 0x1B0E},
			{"wave": "pulse", "duty": 0.125, "f0": 1250.0, "f1": 820.0, "at": 0.005, "len": 0.05, "vol": 0.1, "attack": 0.002, "release": 0.02},
		],
	},
	&"pursuer_ring_tell": {
		# RING warning (>= 1.4 s): a rhythm unlike the furrow's crackle - three
		# hollow "knock-toll" PAIRS 0.35 s apart (the rings' own eruption beat),
		# the tolls rising A3 C4 E4, over a hollow drone, then a bone rattle
		# swelling towards the first burst; ends by 1.32 s.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 520.0, "f1": 300.0, "len": 0.05, "vol": 0.4, "attack": 0.002, "release": 0.02},
			{"wave": "triangle", "note": 57, "at": 0.09, "len": 0.3, "vol": 0.36, "decay": 6.0, "release": 0.1},
			{"wave": "triangle", "f0": 560.0, "f1": 320.0, "at": 0.35, "len": 0.05, "vol": 0.4, "attack": 0.002, "release": 0.02},
			{"wave": "triangle", "note": 60, "at": 0.44, "len": 0.3, "vol": 0.36, "decay": 6.0, "release": 0.1},
			{"wave": "triangle", "f0": 600.0, "f1": 340.0, "at": 0.7, "len": 0.05, "vol": 0.4, "attack": 0.002, "release": 0.02},
			{"wave": "triangle", "note": 64, "at": 0.79, "len": 0.36, "vol": 0.38, "decay": 5.0, "release": 0.12},
			{"wave": "pulse", "duty": 0.5, "note": 33, "len": 1.3, "vol": 0.18, "attack": 0.2, "release": 0.2},
			{"wave": "noise", "f0": 4000.0, "at": 0.95, "len": 0.37, "vol": 0.16, "vib_rate": 18.0, "vib_depth": 0.4, "attack": 0.25, "release": 0.04, "seed": 0x48D1},
		],
	},
	&"pursuer_ring_erupt": {
		# The burial arcs of ONE ring rise (one per ring beat; the twin arcs of
		# a ring merge in this group's 0.15 s throttle): a GROUPED heavy bone
		# rise in two steps like the drawings - a light clack, then one 12 fps
		# frame later the heavy clack, thump and dirt - and a short rib rattle;
		# 0.33 s, inside the 0.35 s ring stagger.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 5000.0, "len": 0.035, "vol": 0.35, "decay": 70.0, "attack": 0.002, "seed": 0x48C4},
			{"wave": "triangle", "f0": 240.0, "f1": 120.0, "len": 0.07, "vol": 0.35, "attack": 0.002, "release": 0.02},
			{"wave": "noise", "f0": 6500.0, "at": 0.083, "len": 0.04, "vol": 0.45, "decay": 60.0, "attack": 0.002, "seed": 0x48C5},
			{"wave": "triangle", "f0": 110.0, "f1": 38.0, "at": 0.083, "len": 0.24, "vol": 0.7, "attack": 0.002, "release": 0.07},
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 300.0, "at": 0.083, "len": 0.25, "vol": 0.45, "attack": 0.003, "release": 0.1, "seed": 0x48C3},
			{"wave": "noise", "short": true, "f0": 2600.0, "at": 0.16, "len": 0.16, "vol": 0.12, "vib_rate": 22.0, "vib_depth": 0.35, "attack": 0.01, "release": 0.05},
		],
	},
	&"pursuer_phase2": {
		# The blade is raised (phase 2): a dry bone crack, the grinding iron
		# screech rising over the bell struck twice (each with a thin metal
		# overtone) and a grave-sand swell; ends by 0.98 s.
		"volume_db": -8.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 3800.0, "len": 0.05, "vol": 0.3, "decay": 50.0, "attack": 0.002, "seed": 0x2F6B},
			{"wave": "pulse", "duty": 0.125, "f0": 150.0, "f1": 620.0, "len": 0.85, "vol": 0.2, "vib_rate": 18.0, "vib_depth": 0.06, "attack": 0.05, "release": 0.15},
			{"wave": "triangle", "note": 52, "at": 0.02, "len": 0.5, "vol": 0.4, "decay": 3.5, "release": 0.15},
			{"wave": "pulse", "duty": 0.125, "note": 76, "at": 0.02, "len": 0.2, "vol": 0.07, "decay": 12.0, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "note": 52, "at": 0.48, "len": 0.5, "vol": 0.45, "decay": 3.0, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 76, "at": 0.48, "len": 0.2, "vol": 0.07, "decay": 12.0, "attack": 0.002, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 400.0, "lp1": 2000.0, "len": 0.95, "vol": 0.18, "attack": 0.3, "release": 0.25, "seed": 0x2F6A},
		],
	},
	&"pursuer_death": {
		# The hunter is buried for good: the blade clangs down, a long collapse
		# of dirt and a final low bell that rings out.
		"volume_db": -6.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 700.0, "f1": 380.0, "len": 0.35, "vol": 0.25, "decay": 6.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 3500.0, "lp1": 160.0, "len": 1.9, "vol": 0.55, "attack": 0.02, "release": 0.7, "seed": 0x5A11},
			{"wave": "pulse", "duty": 0.5, "f0": 90.0, "f1": 30.0, "at": 0.2, "len": 1.4, "vol": 0.35, "vib_rate": 6.0, "vib_depth": 0.05, "attack": 0.05, "release": 0.5},
			{"wave": "triangle", "note": 38, "at": 1.1, "len": 1.4, "vol": 0.5, "decay": 1.2, "release": 0.6},
		],
	},
	# ---------------- The Necropolis regular boss: the Gravekeeper ----------
	# Same mixing rules and SHARED boss groups as every boss above (one cue per
	# event, bounded voices). Timbre, distinct from the Pursuer's dragged iron
	# and the Abomination's roars: a chipped gold chime (bright pulse bell with
	# a detuned partner), the dry iron SPADE (short scraped noise and a ringing
	# blade), grave earth (low filtered noise) and whispering turquoise souls
	# (high vibrato noise and thin rising glides). All original, generated in
	# code; the music is the existing &"gravekeeper" boss loop.
	&"gravekeeper_warning": {
		# Arrival: three chipped gold chimes falling (E5 C5 A4) over a low earth
		# rumble, a spade scraping the ground and a soul whisper swelling.
		"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 76, "len": 0.6, "vol": 0.22, "decay": 4.0, "attack": 0.003, "release": 0.2},
			# A slightly sharp partner (E5 + ~20 cents): the chip in the gold.
			{"wave": "pulse", "duty": 0.25, "f0": 667.0, "len": 0.5, "vol": 0.08, "decay": 5.0, "attack": 0.003},
			{"wave": "pulse", "duty": 0.125, "note": 72, "at": 0.55, "len": 0.6, "vol": 0.22, "decay": 4.0, "attack": 0.003, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 69, "at": 1.1, "len": 0.9, "vol": 0.24, "decay": 3.0, "attack": 0.003, "release": 0.3},
			{"wave": "triangle", "note": 33, "len": 2.0, "vol": 0.35, "attack": 0.3, "release": 0.6},
			{"wave": "noise", "f0": 22050.0, "lp0": 2600.0, "lp1": 500.0, "at": 0.3, "len": 0.5, "vol": 0.22, "attack": 0.02, "release": 0.2, "seed": 0x6B01},
			{"wave": "noise", "f0": 9000.0, "at": 0.8, "len": 1.2, "vol": 0.1, "vib_rate": 7.0, "vib_depth": 0.35, "attack": 0.5, "release": 0.5, "seed": 0x6B02},
		],
	},
	&"gravekeeper_emerge": {
		# Climbing out of the grave: an earth heave, the spade biting the edge
		# twice and a breathy soul rising; ends by 1.3 s.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 1500.0, "len": 1.1, "vol": 0.48, "attack": 0.15, "release": 0.35, "seed": 0x6B11},
			{"wave": "pulse", "duty": 0.5, "f0": 60.0, "f1": 95.0, "len": 1.0, "vol": 0.26, "attack": 0.2, "release": 0.3},
			{"wave": "noise", "f0": 5200.0, "at": 0.45, "len": 0.07, "vol": 0.26, "decay": 40.0, "attack": 0.002, "seed": 0x6B12},
			{"wave": "noise", "f0": 4800.0, "at": 0.7, "len": 0.07, "vol": 0.24, "decay": 40.0, "attack": 0.002, "seed": 0x6B13},
			{"wave": "triangle", "f0": 420.0, "f1": 880.0, "at": 0.5, "len": 0.8, "vol": 0.12, "vib_rate": 6.0, "vib_depth": 0.03, "attack": 0.3, "release": 0.3},
		],
	},
	&"gravekeeper_burrow": {
		# Digging a new grave: three quick spade scoops and earth closing over.
		"volume_db": -10.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 600.0, "len": 0.14, "vol": 0.36, "attack": 0.004, "release": 0.05, "seed": 0x6B21},
			{"wave": "noise", "f0": 22050.0, "lp0": 2000.0, "lp1": 500.0, "at": 0.22, "len": 0.14, "vol": 0.34, "attack": 0.004, "release": 0.05, "seed": 0x6B22},
			{"wave": "noise", "f0": 22050.0, "lp0": 1800.0, "lp1": 400.0, "at": 0.44, "len": 0.14, "vol": 0.32, "attack": 0.004, "release": 0.05, "seed": 0x6B23},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 150.0, "at": 0.4, "len": 0.45, "vol": 0.4, "attack": 0.05, "release": 0.2, "seed": 0x6B24},
			{"wave": "triangle", "f0": 130.0, "f1": 55.0, "len": 0.8, "vol": 0.26, "attack": 0.03, "release": 0.2},
		],
	},
	&"gravekeeper_shovel_tell": {
		# SHOVEL windup (>= 1.0 s): the spade dragged back across stone - a
		# rising scrape, a creaking wooden haft (slow pulse wobble) and a gold
		# chime that climbs with the lift; ends by 0.95 s, before the sweep.
		"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 4200.0, "len": 0.9, "vol": 0.3, "attack": 0.25, "release": 0.05, "seed": 0x6B31},
			{"wave": "pulse", "duty": 0.25, "f0": 95.0, "f1": 140.0, "len": 0.9, "vol": 0.14, "vib_rate": 5.0, "vib_depth": 0.08, "attack": 0.1, "release": 0.05},
			{"wave": "pulse", "duty": 0.125, "note": 69, "note_to": 81, "at": 0.15, "len": 0.75, "vol": 0.12, "attack": 0.05, "release": 0.05},
			{"wave": "triangle", "note": 40, "len": 0.9, "vol": 0.24, "attack": 0.1, "release": 0.08},
		],
	},
	&"gravekeeper_shovel_swing": {
		# The fan turns harmful: a wide heavy whoosh, the flat of the spade
		# ringing (bright falling pulse) and grave earth thrown; 0.36 s.
		"volume_db": -8.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1200.0, "lp1": 5200.0, "len": 0.16, "vol": 0.45, "attack": 0.01, "release": 0.04, "seed": 0x6B41},
			{"wave": "noise", "f0": 22050.0, "lp0": 5200.0, "lp1": 600.0, "at": 0.12, "len": 0.22, "vol": 0.4, "attack": 0.005, "release": 0.1, "seed": 0x6B42},
			{"wave": "pulse", "duty": 0.125, "f0": 1400.0, "f1": 700.0, "at": 0.1, "len": 0.22, "vol": 0.16, "decay": 10.0, "attack": 0.002},
			{"wave": "triangle", "f0": 140.0, "f1": 60.0, "at": 0.12, "len": 0.22, "vol": 0.45, "attack": 0.002, "release": 0.07},
		],
	},
	&"gravekeeper_portal_tell": {
		# PORTALS warning: the lantern is raised - a hollow choir of two pulse
		# voices bending UP a fifth, whispering souls and a slow heartbeat
		# under the ground; ends by 1.2 s.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 57, "note_to": 64, "len": 1.15, "vol": 0.16, "vib_rate": 5.5, "vib_depth": 0.02, "attack": 0.2, "release": 0.15},
			{"wave": "pulse", "duty": 0.25, "note": 64, "note_to": 71, "len": 1.15, "vol": 0.1, "vib_rate": 6.0, "vib_depth": 0.02, "attack": 0.3, "release": 0.15},
			{"wave": "noise", "f0": 11000.0, "len": 1.15, "vol": 0.12, "vib_rate": 9.0, "vib_depth": 0.45, "attack": 0.4, "release": 0.2, "seed": 0x6B51},
			{"wave": "triangle", "f0": 70.0, "f1": 50.0, "at": 0.1, "len": 0.12, "vol": 0.4, "attack": 0.003, "release": 0.05},
			{"wave": "triangle", "f0": 70.0, "f1": 50.0, "at": 0.55, "len": 0.12, "vol": 0.4, "attack": 0.003, "release": 0.05},
		],
	},
	&"gravekeeper_soul_burst": {
		# One portal erupts (HazardField plays it once per portal; the pulse
		# group's single voice and 0.12 s throttle keep the staged run clean):
		# a cracked-earth pop, a rising soul glide and a breathy sigh; 0.28 s.
		"volume_db": -11.0, "pitch_jitter": 0.07, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.12,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1800.0, "lp1": 300.0, "len": 0.1, "vol": 0.36, "attack": 0.002, "release": 0.04, "seed": 0x6B61},
			{"wave": "triangle", "f0": 500.0, "f1": 1300.0, "len": 0.24, "vol": 0.26, "attack": 0.005, "release": 0.08},
			{"wave": "noise", "f0": 12000.0, "at": 0.04, "len": 0.22, "vol": 0.14, "vib_rate": 14.0, "vib_depth": 0.4, "attack": 0.02, "release": 0.08, "seed": 0x6B62},
		],
	},
	&"gravekeeper_gate_tell": {
		# GATES warning: stone grinding up out of the earth in three steps under
		# a low soul drone, each step with a small gold tick; ends by 1.3 s.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 400.0, "lp1": 900.0, "len": 0.3, "vol": 0.3, "attack": 0.05, "release": 0.08, "seed": 0x6B71},
			{"wave": "noise", "f0": 22050.0, "lp0": 450.0, "lp1": 1000.0, "at": 0.42, "len": 0.3, "vol": 0.3, "attack": 0.05, "release": 0.08, "seed": 0x6B72},
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 1200.0, "at": 0.84, "len": 0.3, "vol": 0.32, "attack": 0.05, "release": 0.08, "seed": 0x6B73},
			{"wave": "pulse", "duty": 0.125, "note": 79, "at": 0.3, "len": 0.08, "vol": 0.08, "decay": 25.0, "attack": 0.002},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.72, "len": 0.08, "vol": 0.08, "decay": 25.0, "attack": 0.002},
			{"wave": "pulse", "duty": 0.125, "note": 84, "at": 1.14, "len": 0.08, "vol": 0.09, "decay": 25.0, "attack": 0.002},
			{"wave": "pulse", "duty": 0.5, "note": 38, "len": 1.25, "vol": 0.16, "vib_rate": 4.0, "vib_depth": 0.02, "attack": 0.2, "release": 0.15},
		],
	},
	&"gravekeeper_gate_rise": {
		# The gates flare (one cue for the whole wall): a bright soul flare and a
		# humming turquoise sustain that fades; 0.6 s.
		"volume_db": -10.0, "pitch_jitter": 0.03, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 4000.0, "lp1": 800.0, "len": 0.2, "vol": 0.3, "attack": 0.004, "release": 0.08, "seed": 0x6B81},
			{"wave": "pulse", "duty": 0.25, "note": 62, "len": 0.6, "vol": 0.16, "vib_rate": 7.0, "vib_depth": 0.02, "attack": 0.02, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 69, "len": 0.6, "vol": 0.1, "vib_rate": 7.5, "vib_depth": 0.02, "attack": 0.02, "release": 0.3},
		],
	},
	&"gravekeeper_enrage": {
		# Half health: the souls in the lantern scream - a gold chime struck
		# hard twice, a falling choir and a burst of whispering souls; < 1.0 s.
		"volume_db": -8.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 81, "len": 0.4, "vol": 0.22, "decay": 6.0, "attack": 0.002},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.3, "len": 0.4, "vol": 0.24, "decay": 6.0, "attack": 0.002},
			{"wave": "pulse", "duty": 0.5, "note": 64, "note_to": 52, "at": 0.1, "len": 0.8, "vol": 0.18, "vib_rate": 7.0, "vib_depth": 0.04, "attack": 0.05, "release": 0.25},
			{"wave": "noise", "f0": 12000.0, "len": 0.95, "vol": 0.16, "vib_rate": 12.0, "vib_depth": 0.5, "attack": 0.1, "release": 0.3, "seed": 0x6B91},
		],
	},
	&"gravekeeper_death": {
		# The Gravekeeper falls into its own grave: the spade clatters, the
		# freed souls rise (a long glide up), the gold mask cracks and the earth
		# closes with a final low chime.
		"volume_db": -6.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1200.0, "f1": 500.0, "len": 0.3, "vol": 0.22, "decay": 7.0, "attack": 0.001},
			{"wave": "noise", "f0": 6000.0, "at": 0.25, "len": 0.08, "vol": 0.3, "decay": 35.0, "attack": 0.002, "seed": 0x6BA1},
			{"wave": "triangle", "f0": 300.0, "f1": 1400.0, "at": 0.3, "len": 1.3, "vol": 0.18, "vib_rate": 5.0, "vib_depth": 0.03, "attack": 0.2, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 150.0, "at": 0.2, "len": 1.7, "vol": 0.48, "attack": 0.05, "release": 0.6, "seed": 0x6BA2},
			{"wave": "pulse", "duty": 0.125, "note": 57, "at": 1.2, "len": 1.2, "vol": 0.22, "decay": 1.6, "attack": 0.003, "release": 0.5},
		],
	},
	# ---------------- The Necropolis optional boss: the Forgotten King -------
	# Same mixing rules and SHARED boss groups as every boss above. Timbre,
	# distinct from the Gravekeeper's chipped chime and spade: a royal brass
	# fanfare (stacked square-ish pulses in fourths), a deep court gong
	# (detuned low triangles with a long decay), heavy stone seals (short low
	# noise slams with a metallic ring) and a hollow regal choir. All original,
	# generated in code; the fight music is the existing &"gravekeeper" loop.
	&"forgotten_king_warning": {
		# Arrival: a slow, falling brass call in fourths (D5 A4 E4) over a court
		# gong and a choir swell.
		"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 74, "len": 0.55, "vol": 0.2, "decay": 3.0, "attack": 0.02, "release": 0.15},
			{"wave": "pulse", "duty": 0.5, "note": 69, "len": 0.55, "vol": 0.1, "decay": 3.0, "attack": 0.02, "release": 0.15},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.6, "len": 0.55, "vol": 0.2, "decay": 3.0, "attack": 0.02, "release": 0.15},
			{"wave": "pulse", "duty": 0.25, "note": 64, "at": 1.2, "len": 0.9, "vol": 0.22, "decay": 2.2, "attack": 0.02, "release": 0.3},
			{"wave": "triangle", "note": 31, "len": 2.2, "vol": 0.4, "decay": 1.2, "attack": 0.005, "release": 0.6},
			{"wave": "triangle", "f0": 50.5, "len": 2.0, "vol": 0.2, "decay": 1.4, "attack": 0.005, "release": 0.5},
			{"wave": "pulse", "duty": 0.5, "note": 50, "note_to": 57, "at": 0.4, "len": 1.6, "vol": 0.1, "vib_rate": 5.0, "vib_depth": 0.02, "attack": 0.5, "release": 0.5},
		],
	},
	&"forgotten_king_emerge": {
		# Rising from the tomb: a stone lid grinding aside, a rising choir and
		# a bright crown shimmer; ends by 1.4 s.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 350.0, "lp1": 1200.0, "len": 0.9, "vol": 0.42, "attack": 0.1, "release": 0.3, "seed": 0x7C01},
			{"wave": "pulse", "duty": 0.5, "note": 45, "note_to": 57, "at": 0.3, "len": 1.0, "vol": 0.16, "vib_rate": 5.0, "vib_depth": 0.02, "attack": 0.3, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 86, "note_to": 93, "at": 0.8, "len": 0.5, "vol": 0.07, "attack": 0.05, "release": 0.2},
		],
	},
	&"forgotten_king_fade": {
		# Fading into shadow before a relocation: a breathy downward sigh and
		# a soft gong.
		"volume_db": -10.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "lp0": 4000.0, "lp1": 600.0, "len": 0.8, "vol": 0.22, "attack": 0.05, "release": 0.3, "seed": 0x7C11},
			{"wave": "pulse", "duty": 0.5, "note": 57, "note_to": 45, "len": 0.8, "vol": 0.12, "attack": 0.05, "release": 0.3},
			{"wave": "triangle", "note": 33, "len": 0.9, "vol": 0.26, "decay": 2.5, "attack": 0.005, "release": 0.3},
		],
	},
	&"forgotten_king_judgement_tell": {
		# ROYAL JUDGEMENT warning (>= 1.0 s): a gavel-like gong strike, then a
		# rising brass chord that swells towards the verdict; ends by 1.2 s.
		"volume_db": -9.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 36, "len": 0.5, "vol": 0.42, "decay": 4.0, "attack": 0.002, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 2500.0, "lp1": 400.0, "len": 0.12, "vol": 0.3, "attack": 0.002, "release": 0.05, "seed": 0x7C21},
			{"wave": "pulse", "duty": 0.25, "note": 62, "note_to": 69, "at": 0.15, "len": 1.0, "vol": 0.14, "attack": 0.2, "release": 0.05},
			{"wave": "pulse", "duty": 0.5, "note": 67, "note_to": 74, "at": 0.15, "len": 1.0, "vol": 0.08, "attack": 0.3, "release": 0.05},
		],
	},
	&"forgotten_king_judgement_wave": {
		# One judgement band strikes (HazardField plays it per band; the pulse
		# group's single voice turns the staged bands into a rolling verdict):
		# a bright brass stab over a short low thud; 0.3 s.
		"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.12,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 74, "len": 0.22, "vol": 0.2, "decay": 9.0, "attack": 0.002},
			{"wave": "triangle", "f0": 110.0, "f1": 55.0, "len": 0.2, "vol": 0.4, "attack": 0.002, "release": 0.06},
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 500.0, "len": 0.1, "vol": 0.22, "attack": 0.002, "release": 0.04, "seed": 0x7C31},
		],
	},
	&"forgotten_king_seal_tell": {
		# GOLDEN SEALS warning: heavy stones dragged inwards (two grinding
		# scrapes) under a hollow choir bending down; ends by 1.4 s.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 1400.0, "len": 0.6, "vol": 0.3, "attack": 0.08, "release": 0.1, "seed": 0x7C41},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 1600.0, "at": 0.65, "len": 0.6, "vol": 0.32, "attack": 0.08, "release": 0.1, "seed": 0x7C42},
			{"wave": "pulse", "duty": 0.5, "note": 57, "note_to": 52, "len": 1.35, "vol": 0.14, "vib_rate": 5.5, "vib_depth": 0.02, "attack": 0.2, "release": 0.15},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 1.15, "len": 0.15, "vol": 0.08, "decay": 15.0, "attack": 0.002},
		],
	},
	&"forgotten_king_seal_slam": {
		# The seals land (one cue for all lanes): a stone slam, a metallic gold
		# ring and dust; 0.5 s.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1800.0, "lp1": 200.0, "len": 0.3, "vol": 0.5, "attack": 0.002, "release": 0.12, "seed": 0x7C51},
			{"wave": "triangle", "f0": 90.0, "f1": 40.0, "len": 0.3, "vol": 0.5, "attack": 0.002, "release": 0.1},
			{"wave": "pulse", "duty": 0.125, "f0": 1320.0, "f1": 1180.0, "at": 0.02, "len": 0.45, "vol": 0.12, "decay": 6.0, "attack": 0.002},
		],
	},
	&"forgotten_king_enrage": {
		# Half health, the King's wrath: two hard gong strikes and a rising,
		# dissonant brass call; < 1.0 s.
		"volume_db": -8.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 33, "len": 0.5, "vol": 0.45, "decay": 4.0, "attack": 0.002},
			{"wave": "triangle", "note": 33, "at": 0.3, "len": 0.5, "vol": 0.48, "decay": 4.0, "attack": 0.002},
			{"wave": "pulse", "duty": 0.25, "note": 64, "note_to": 75, "at": 0.15, "len": 0.75, "vol": 0.18, "attack": 0.05, "release": 0.2},
			{"wave": "pulse", "duty": 0.25, "note": 70, "note_to": 81, "at": 0.15, "len": 0.75, "vol": 0.1, "attack": 0.05, "release": 0.2},
		],
	},
	&"forgotten_king_death": {
		# The King falls: the crown clatters, a last brass call falls apart,
		# the regalia crumble to dust and a final deep gong rings out.
		"volume_db": -6.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1500.0, "f1": 900.0, "len": 0.25, "vol": 0.2, "decay": 8.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "note": 69, "note_to": 57, "at": 0.2, "len": 1.0, "vol": 0.16, "vib_rate": 6.0, "vib_depth": 0.03, "attack": 0.05, "release": 0.4},
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 160.0, "at": 0.3, "len": 1.6, "vol": 0.45, "attack": 0.05, "release": 0.6, "seed": 0x7C61},
			{"wave": "triangle", "note": 29, "at": 1.0, "len": 1.6, "vol": 0.5, "decay": 1.1, "attack": 0.003, "release": 0.6},
		],
	},
	# Royal tombs of the Forgotten King quest (scripts/challenges/
	# forgotten_king_encounter.gd): one sighting and one seal break at a time.
	&"royal_tomb_reveal": {
		# Insight reveals a tomb: a distant brass call and a soft shimmer.
		"volume_db": -13.0, "group": &"royal_tomb", "max_voices": 1, "min_interval": 0.4,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 69, "len": 0.4, "vol": 0.18, "decay": 4.0, "attack": 0.03, "release": 0.15},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.3, "len": 0.6, "vol": 0.18, "decay": 3.0, "attack": 0.03, "release": 0.2},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.3, "len": 0.6, "vol": 0.05, "vib_rate": 6.0, "vib_depth": 0.01, "attack": 0.1, "release": 0.3},
		],
	},
	&"royal_tomb_break": {
		# A royal seal breaks: a stone crack, a gold chime and a low sigh.
		"volume_db": -10.0, "group": &"royal_tomb", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 400.0, "len": 0.18, "vol": 0.4, "attack": 0.002, "release": 0.06, "seed": 0x7C71},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.05, "len": 0.5, "vol": 0.16, "decay": 5.0, "attack": 0.002, "release": 0.15},
			{"wave": "pulse", "duty": 0.5, "note": 50, "note_to": 45, "at": 0.15, "len": 0.6, "vol": 0.1, "attack": 0.05, "release": 0.25},
		],
	},
	&"oasis_appear": {
		# An oasis appeared: a cool, watery rising E major arpeggio on soft
		# triangles with a faint glassy overtone and a trickle of filtered
		# noise. Rounder and more "organic" than the bright pulse cure chimes.
		"volume_db": -10.0, "group": &"oasis", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 64, "at": 0.0, "len": 0.5, "vol": 0.45, "attack": 0.01, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 68, "at": 0.11, "len": 0.5, "vol": 0.42, "attack": 0.01, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 71, "at": 0.22, "len": 0.5, "vol": 0.4, "attack": 0.01, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 76, "at": 0.33, "len": 0.7, "vol": 0.4, "attack": 0.01, "decay": 2.5, "release": 0.3, "vib_rate": 5.0, "vib_depth": 0.006},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.33, "len": 0.5, "vol": 0.06, "decay": 4.0, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 5000.0, "lp1": 2000.0, "len": 1.0, "vol": 0.08, "attack": 0.2, "release": 0.4, "seed": 0x0A51},
		],
	},
	&"oasis_channel": {
		# Drinking starts (once per channel start, throttled): a soft lapping
		# "blub-blub" of two rising triangle blips over water noise.
		"volume_db": -14.0, "pitch_jitter": 0.06, "group": &"oasis_channel", "max_voices": 1, "min_interval": 0.5,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 320.0, "f1": 620.0, "len": 0.09, "vol": 0.5, "attack": 0.004, "release": 0.03},
			{"wave": "triangle", "f0": 380.0, "f1": 700.0, "at": 0.13, "len": 0.08, "vol": 0.4, "attack": 0.004, "release": 0.03},
			{"wave": "noise", "f0": 22050.0, "lp0": 1400.0, "lp1": 700.0, "len": 0.3, "vol": 0.2, "attack": 0.02, "release": 0.12, "seed": 0x2C44},
		],
	},
	&"oasis_heal": {
		# The drink is complete (cleansed, or a cure stored): a water splash
		# opening into a warm triangle E major-seventh arpeggio, a sustained
		# top note with gentle vibrato and a low, breathing root underneath.
		"volume_db": -8.0, "group": &"oasis", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 600.0, "len": 0.35, "vol": 0.35, "attack": 0.005, "release": 0.15, "seed": 0x5A0E},
			{"wave": "triangle", "note": 64, "at": 0.04, "len": 0.25, "vol": 0.45, "release": 0.1},
			{"wave": "triangle", "note": 68, "at": 0.12, "len": 0.25, "vol": 0.45, "release": 0.1},
			{"wave": "triangle", "note": 71, "at": 0.2, "len": 0.25, "vol": 0.45, "release": 0.1},
			{"wave": "triangle", "note": 75, "at": 0.28, "len": 0.8, "vol": 0.45, "vib_rate": 5.0, "vib_depth": 0.008, "release": 0.35},
			{"wave": "pulse", "duty": 0.125, "note": 87, "at": 0.28, "len": 0.6, "vol": 0.07, "decay": 3.0, "release": 0.25},
			{"wave": "triangle", "note": 52, "at": 0.0, "len": 0.9, "vol": 0.3, "attack": 0.08, "release": 0.35},
		],
	},
	&"oasis_dry": {
		# An untouched oasis dries up: a falling sand hiss and a sagging tone.
		"volume_db": -12.0, "group": &"oasis", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 180.0, "len": 0.9, "vol": 0.6, "attack": 0.05, "release": 0.4, "seed": 0x6D07},
			{"wave": "triangle", "note": 71, "note_to": 59, "len": 0.7, "vol": 0.3, "attack": 0.02, "release": 0.3},
		],
	},

	# ---------------- Oasis rewards ---------------------------------------
	# Two original chimes. oasis_reward_open plays ONCE when the paused gift
	# modal opens (like upgrade_unlock, a UI cue: it is not cut by
	# stop_gameplay_sfx and shares nothing with the upgrade group, so the two
	# jingles never steal each other when Supplies leads straight into a
	# level-up). blessing_gain confirms a chosen Desert Blessing. The Drink
	# gift reuses oasis_heal and Supplies reuses ui_confirm.
	&"oasis_reward_open": {
		# A shimmering "treasure found" figure: a quick rising B major
		# arpeggio on soft triangles under a thin, high 12.5% pulse sparkle.
		"volume_db": -9.0, "group": &"oasis_reward", "max_voices": 1, "min_interval": 0.15,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 71, "at": 0.0, "len": 0.14, "vol": 0.45, "release": 0.05},
			{"wave": "triangle", "note": 75, "at": 0.07, "len": 0.14, "vol": 0.45, "release": 0.05},
			{"wave": "triangle", "note": 78, "at": 0.14, "len": 0.14, "vol": 0.45, "release": 0.05},
			{"wave": "triangle", "note": 83, "at": 0.21, "len": 0.45, "vol": 0.45, "vib_rate": 6.0, "vib_depth": 0.008, "release": 0.25},
			{"wave": "pulse", "duty": 0.125, "note": 95, "at": 0.21, "len": 0.35, "vol": 0.06, "decay": 5.0, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 6000.0, "lp1": 2500.0, "len": 0.5, "vol": 0.05, "attack": 0.05, "release": 0.25, "seed": 0x0A5E},
		],
	},
	&"blessing_gain": {
		# A warm, swelling two-note "power" call: a low fifth rising into a
		# sustained octave with gentle vibrato over a short upward sweep.
		"volume_db": -9.0, "group": &"oasis_reward", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 220.0, "f1": 660.0, "len": 0.18, "vol": 0.3, "release": 0.05},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.08, "len": 0.14, "vol": 0.4, "release": 0.04},
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.2, "len": 0.5, "vol": 0.42, "vib_rate": 7.0, "vib_depth": 0.01, "release": 0.25},
			{"wave": "triangle", "note": 57, "at": 0.08, "len": 0.6, "vol": 0.35, "attack": 0.03, "release": 0.25},
		],
	},

	# ---------------- Quicksand and areas ---------------------------------
	# Four original cues. quicksand_form plays ONCE when the surface quicksand
	# appears (its 3 s forming warning starts), portal_channel once per channel
	# start (throttled like the oasis drink), quicksand_sink when a travel is
	# committed and area_arrival when the new area fades in. All are gameplay
	# sounds with their own groups, so they never steal the oasis, upgrade or
	# weapon groups.
	&"quicksand_form": {
		# A low churning rumble: a rising filtered-noise swell over a slowly
		# climbing triangle, with a soft pulse "gurgle" on top.
		"volume_db": -8.0, "group": &"quicksand", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 250.0, "lp1": 1400.0, "len": 1.2, "vol": 0.55, "attack": 0.25, "release": 0.4, "seed": 0x5A4D},
			{"wave": "triangle", "f0": 55.0, "f1": 95.0, "len": 1.1, "vol": 0.6, "attack": 0.1, "release": 0.4},
			{"wave": "pulse", "duty": 0.25, "f0": 180.0, "f1": 120.0, "at": 0.35, "len": 0.12, "vol": 0.15, "release": 0.05},
			{"wave": "pulse", "duty": 0.25, "f0": 200.0, "f1": 130.0, "at": 0.62, "len": 0.12, "vol": 0.13, "release": 0.05},
		],
	},
	&"portal_channel": {
		# Sinking starts: a short sand trickle and a falling soft blip.
		"volume_db": -13.0, "pitch_jitter": 0.05, "group": &"portal_channel", "max_voices": 1, "min_interval": 0.4,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 800.0, "len": 0.4, "vol": 0.4, "attack": 0.03, "release": 0.15, "seed": 0x3B71},
			{"wave": "triangle", "f0": 330.0, "f1": 190.0, "len": 0.16, "vol": 0.45, "attack": 0.004, "release": 0.05},
		],
	},
	&"quicksand_sink": {
		# The travel commits: a long downward swoosh of sand closing overhead
		# (noise low-pass sweeping down) with a falling pulse and a dull thud.
		"volume_db": -7.0, "group": &"quicksand_sink", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3200.0, "lp1": 180.0, "len": 0.9, "vol": 0.6, "attack": 0.02, "release": 0.35, "seed": 0x6E19},
			{"wave": "pulse", "duty": 0.5, "f0": 420.0, "f1": 70.0, "len": 0.7, "vol": 0.22, "attack": 0.01, "release": 0.25},
			{"wave": "triangle", "f0": 110.0, "f1": 40.0, "at": 0.6, "len": 0.3, "vol": 0.6, "attack": 0.003, "release": 0.12},
		],
	},
	&"area_arrival": {
		# Arrival: two cool echoing water-drop chimes (a fifth apart, each
		# repeated quieter like an echo in a vault) over a low breath.
		"volume_db": -9.0, "group": &"area_arrival", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 81, "note_to": 76, "len": 0.12, "vol": 0.45, "attack": 0.002, "release": 0.06},
			{"wave": "triangle", "note": 81, "note_to": 76, "at": 0.22, "len": 0.12, "vol": 0.18, "attack": 0.002, "release": 0.06},
			{"wave": "triangle", "note": 74, "note_to": 69, "at": 0.3, "len": 0.14, "vol": 0.42, "attack": 0.002, "release": 0.07},
			{"wave": "triangle", "note": 74, "note_to": 69, "at": 0.55, "len": 0.14, "vol": 0.16, "attack": 0.002, "release": 0.07},
			{"wave": "triangle", "note": 50, "len": 0.9, "vol": 0.3, "attack": 0.15, "release": 0.4},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 400.0, "len": 0.9, "vol": 0.1, "attack": 0.2, "release": 0.4, "seed": 0x1D2E},
		],
	},

	# ---------------- Character Skill Audio --------------------------------
	# Original cues for the six character skills and Bleeding Edge. The event
	# owners are documented in scripts/audio/character_skill_audio.gd (router
	# IDs), scripts/combat/combat_controller.gd and scripts/player/player.gd.
	# Two kinds:
	#   WEAPON ROLE  steady_shot and harvest_swing REPLACE the ordinary base
	#                attack sound of one trigger/swing (never added on top), so
	#                they keep the weapon's group, limits and priority 1.
	#   DECORATIVE   every other cue: priority 0, own small group, steal false
	#                and steal_pool false, i.e. they never steal a busy voice
	#                (not even an enemy one) and can never evict a weapon, UI or
	#                warning voice; weapon/UI/warning requests may still steal
	#                them. All are gameplay sounds (cut by pause, Restart and
	#                Title like every run sound).
	# Every layer starting at t = 0 ramps in over >= 4 ms and every noise layer
	# is low-pass filtered (no raw full-band noise), so the starts are soft and
	# no adjacent-sample step approaches a full-scale square edge
	# (tests/audio/character_skill_audio.gd checks the rendered PCM).
	# Bleeding Edge application feedback (primary and inherited) shares ONE
	# group (bleed_apply: 2 voices, 0.1 s between starts). Periodic bleed
	# ticks are silent: Enemy.take_hit no longer requests &"bleed_tick" (the
	# recipe stays callable), and no new cue plays per tick.
	&"blood_path_rush": {
		# Blood Path ACTIVATION (once per dash): a dark wet swell that rises and
		# sinks again under a low heartbeat glide, pitched below the Sand Step
		# fwoosh so the two read as one gesture.
		# Reaper pixel voicing (layers only): a LOW WET PULL that stays under the Sand
		# Step whoosh: every noise layer below ~900 Hz (Sand Step opens at
		# 3.8 kHz), a slow 50 ms onset, the pull body peaking after the dash
		# cue's bright start and a short wet gurgle glide; ~0.38 s.
		"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"skill_blood_path", "max_voices": 1,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 900.0, "len": 0.22, "vol": 0.55, "attack": 0.05, "release": 0.08, "seed": 0x51D3},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 220.0, "at": 0.14, "len": 0.24, "vol": 0.5, "attack": 0.03, "release": 0.12, "seed": 0x2E71},
			{"wave": "triangle", "f0": 110.0, "f1": 62.0, "len": 0.32, "vol": 0.6, "attack": 0.02, "release": 0.12},
			{"wave": "triangle", "f0": 240.0, "f1": 140.0, "at": 0.06, "len": 0.14, "vol": 0.18, "vib_rate": 16.0, "vib_depth": 0.05, "attack": 0.02, "release": 0.06},
		],
	},
	&"powder_mark_set": {
		# A mark is SET (first time a target becomes marked): a discreet
		# two-step "cock" click, two short high triangle ticks.
		"volume_db": -17.0, "pitch_jitter": 0.03, "group": &"skill_powder_mark", "max_voices": 1,
		"min_interval": 0.08, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 98, "len": 0.02, "vol": 0.5, "attack": 0.004, "release": 0.012},
			{"wave": "noise", "f0": 22050.0, "lp0": 3500.0, "lp1": 1500.0, "len": 0.022, "vol": 0.3, "attack": 0.004, "release": 0.012, "seed": 0x1A2B},
			{"wave": "triangle", "note": 91, "at": 0.045, "len": 0.03, "vol": 0.45, "attack": 0.002, "release": 0.02},
			{"wave": "triangle", "f0": 220.0, "f1": 160.0, "at": 0.045, "len": 0.04, "vol": 0.25, "attack": 0.003, "release": 0.025},
		],
	},
	&"powder_blast": {
		# A Powder Mark explosion that is actually RESOLVED: a DRY powder crack
		# (fast-closing low-pass burst), a mid-bass body around 200 -> 70 Hz
		# instead of a long sub rumble, a gritty push, a short puff and a brief
		# metallic debris rattle; gone after ~0.27 s so it never masks a lava
		# or warning cue. Same group, limits and level as before (chains are
		# bundled per frame by the router and by this group).
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"skill_powder_blast", "max_voices": 2,
		"min_interval": 0.07, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 6500.0, "lp1": 900.0, "len": 0.09, "vol": 0.8, "attack": 0.004, "decay": 22.0, "release": 0.03, "seed": 0x6C3D},
			{"wave": "triangle", "f0": 210.0, "f1": 70.0, "len": 0.24, "vol": 0.85, "attack": 0.004, "release": 0.09},
			{"wave": "pulse", "duty": 0.5, "f0": 120.0, "f1": 55.0, "at": 0.01, "len": 0.16, "vol": 0.22, "attack": 0.006, "decay": 10.0, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 400.0, "at": 0.02, "len": 0.2, "vol": 0.35, "attack": 0.01, "release": 0.1, "seed": 0x2E91},
			{"wave": "noise", "short": true, "f0": 7000.0, "lp0": 5000.0, "lp1": 2500.0, "at": 0.12, "len": 0.14, "vol": 0.16, "attack": 0.004, "decay": 18.0, "release": 0.04},
		],
	},
	&"shrapnel_scatter": {
		# A shard GROUP lands (first ACCEPTED drop of one regular trigger;
		# the router bundles the rest of that trigger). Scattergunner pixel voicing (layers
		# only): a grainy metallic tinkle, short-mode noise plus three tiny
		# falling pings and a soft sand tick, ~0.1 s, far shorter than the blast.
		"volume_db": -16.0, "pitch_jitter": 0.05, "group": &"skill_shrapnel", "max_voices": 1,
		"min_interval": 0.08, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "lp0": 5200.0, "lp1": 2400.0, "len": 0.07, "vol": 0.45, "decay": 30.0, "attack": 0.004, "release": 0.03, "seed": 0x3D19},
			{"wave": "triangle", "note": 98, "at": 0.01, "len": 0.04, "vol": 0.3, "decay": 40.0, "attack": 0.002, "release": 0.02},
			{"wave": "triangle", "note": 104, "at": 0.03, "len": 0.035, "vol": 0.26, "decay": 45.0, "attack": 0.002, "release": 0.02},
			{"wave": "triangle", "note": 95, "at": 0.055, "len": 0.04, "vol": 0.22, "decay": 40.0, "attack": 0.002, "release": 0.02},
			{"wave": "noise", "f0": 22050.0, "lp0": 1400.0, "lp1": 600.0, "len": 0.05, "vol": 0.25, "attack": 0.004, "release": 0.025, "seed": 0x3D1A},
		],
	},
	&"shrapnel_sting": {
		# A shard actually STRIKES an enemy (ShrapnelField hit): a quiet, thin
		# sting. Scattergunner pixel voicing (layers only): a narrow metallic pulse glint,
		# the thin triangle sting and a short gritty prick; ~0.05 s.
		"volume_db": -19.0, "pitch_jitter": 0.06, "group": &"skill_shrapnel_hit", "max_voices": 1,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 2600.0, "f1": 1900.0, "len": 0.035, "vol": 0.2, "decay": 50.0, "attack": 0.004, "release": 0.015},
			{"wave": "triangle", "note": 93, "at": 0.004, "len": 0.05, "vol": 0.45, "decay": 30.0, "attack": 0.003, "release": 0.025},
			{"wave": "noise", "short": true, "f0": 7000.0, "lp0": 4200.0, "lp1": 1600.0, "len": 0.045, "vol": 0.3, "decay": 35.0, "attack": 0.004, "release": 0.02, "seed": 0x4A61},
		],
	},
	&"heavy_impact_collision": {
		# Scattergunner pixel effects (optional cue: it exists because a confirmed Heavy Impact body
		# collision has no other material sound of its own): a short low material
		# thump at a CONFIRMED collision only (ImpactContext.note_collision ->
		# CombatController; never at arming, a refused claim or cleanup).
		# Decorative: priority 0, own group (1 voice, 0.12 s), steal false and
		# steal_pool false; the router sends at most one request per physics
		# frame, so several targets never multiply its loudness.
		"volume_db": -15.0, "pitch_jitter": 0.06, "group": &"skill_heavy_impact", "max_voices": 1,
		"min_interval": 0.12, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 130.0, "f1": 58.0, "len": 0.11, "vol": 0.85, "attack": 0.004, "release": 0.04},
			{"wave": "noise", "f0": 22050.0, "lp0": 1600.0, "lp1": 380.0, "len": 0.08, "vol": 0.55, "decay": 18.0, "attack": 0.004, "release": 0.03, "seed": 0x4E1C},
			{"wave": "noise", "short": true, "f0": 5000.0, "lp0": 3000.0, "lp1": 1500.0, "at": 0.012, "len": 0.04, "vol": 0.14, "decay": 40.0, "attack": 0.003, "release": 0.015, "seed": 0x4E1D},
		],
	},
	&"bleed_rend": {
		# Bleeding Edge APPLICATION (an accepted new stack or an effective
		# replacement): a wet tearing rip (closing low-pass sweep), a grainy
		# torn texture, a falling squelch and a short low thud.
		# Reaper pixel voicing (layers only): a tighter PRIMARY rip (0.16 s) with a
		# brighter tear start (3.4 kHz) so it reads as the scythe's own cut,
		# clearly apart from the dull inherited seep below.
		"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"bleed_apply", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3400.0, "lp1": 420.0, "len": 0.16, "vol": 0.75, "attack": 0.004, "release": 0.06, "seed": 0x7B13},
			{"wave": "noise", "f0": 7000.0, "lp0": 2600.0, "lp1": 800.0, "at": 0.008, "len": 0.08, "vol": 0.28, "vib_rate": 40.0, "vib_depth": 0.4, "attack": 0.004, "release": 0.04, "seed": 0x2C5F},
			{"wave": "triangle", "f0": 460.0, "f1": 150.0, "len": 0.12, "vol": 0.42, "attack": 0.004, "release": 0.05},
			{"wave": "triangle", "f0": 130.0, "f1": 58.0, "at": 0.02, "len": 0.12, "vol": 0.42, "attack": 0.006, "release": 0.05},
		],
	},
	&"bleed_rend_inherited": {
		# INHERITED bleed received from a death spread: a softer wet seep,
		# quieter than bleed_rend and throttled by the same group.
		# Reaper pixel voicing (layers only): a dull low seep (closing from 1.5 kHz)
		# with ONE tiny glassy drip on top, the quiet "transfer" signature;
		# once per step with a real transfer (CombatController), never per tick.
		"volume_db": -21.0, "pitch_jitter": 0.08, "group": &"bleed_apply", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1500.0, "lp1": 300.0, "len": 0.12, "vol": 0.6, "attack": 0.008, "release": 0.06, "seed": 0x5E07},
			{"wave": "triangle", "f0": 260.0, "f1": 120.0, "len": 0.1, "vol": 0.35, "attack": 0.008, "release": 0.05},
			{"wave": "triangle", "note": 76, "at": 0.03, "len": 0.06, "vol": 0.08, "decay": 30.0, "attack": 0.004, "release": 0.03},
		],
	},
	&"steady_ready": {
		# Steady Hand becomes READY (false -> true only): a soft rising
		# two-note triangle chime, unlike the pulse blip of sand_step_ready.
		"volume_db": -20.0, "group": &"skill_steady_ready", "max_voices": 1,
		"min_interval": 0.3, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 84, "len": 0.07, "vol": 0.45, "attack": 0.004, "release": 0.03},
			{"wave": "triangle", "note": 91, "at": 0.06, "len": 0.12, "vol": 0.45, "decay": 10.0, "attack": 0.004, "release": 0.05},
			{"wave": "triangle", "note": 103, "at": 0.06, "len": 0.08, "vol": 0.08, "decay": 18.0, "attack": 0.004, "release": 0.04},
		],
	},
	&"steady_shot": {
		# The CONSUMED Steady Hand trigger: replaces the pistol's ordinary
		# report for that ONE trigger (with Hot Barrel it is played once at the
		# hot pitch instead of the hot gun_shot, never in addition). A heavier
		# report: a darker filtered crack, a falling body and a low thump.
		"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"gun", "max_voices": 3,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 5000.0, "lp1": 900.0, "len": 0.12, "vol": 0.6, "attack": 0.006, "release": 0.05, "seed": 0x3E21},
			{"wave": "triangle", "f0": 520.0, "f1": 110.0, "len": 0.13, "vol": 0.8, "attack": 0.004, "release": 0.04},
			{"wave": "triangle", "f0": 150.0, "f1": 55.0, "at": 0.005, "len": 0.18, "vol": 0.6, "attack": 0.006, "release": 0.07},
			{"wave": "pulse", "duty": 0.5, "f0": 900.0, "f1": 200.0, "len": 0.06, "vol": 0.15, "decay": 25.0, "attack": 0.006, "release": 0.02},
		],
	},
	&"harvest_charge": {
		# Harvest Swing STORED a charge: a short dark rising tone with a breath
		# of air and a small ring at the top.
		# Reaper pixel voicing (layers only): the same dark rise, a tighter air swell
		# and a small steel glint (narrow pulse) at the top, so the stored
		# charge sounds like the blade "setting"; ~0.31 s.
		"volume_db": -17.0, "group": &"skill_harvest_charge", "max_voices": 1,
		"min_interval": 0.3, "steal": false, "steal_pool": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 55, "note_to": 67, "len": 0.18, "vol": 0.45, "vib_rate": 9.0, "vib_depth": 0.012, "attack": 0.02, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 280.0, "lp1": 1300.0, "len": 0.18, "vol": 0.22, "attack": 0.05, "release": 0.06, "seed": 0x1B4D},
			{"wave": "triangle", "note": 79, "at": 0.15, "len": 0.14, "vol": 0.35, "decay": 12.0, "attack": 0.004, "release": 0.06},
			{"wave": "pulse", "duty": 0.125, "note": 91, "at": 0.16, "len": 0.08, "vol": 0.06, "decay": 25.0, "attack": 0.004, "release": 0.03},
		],
	},
	&"harvest_swing": {
		# The CONSUMED Harvest Swing charge: replaces the base swing sound of
		# that ONE swing (scythe_swing or whirlwind), hit or miss. A slower,
		# heavier sweep than scythe_swing with extra low weight and a dark ring.
		# Reaper pixel voicing (layers only): the heavy sweep plus a HEAVIER metallic
		# end than scythe_swing (narrow pulse ring + a low steel triangle at
		# the cut), still ONE report; ~0.33 s.
		"volume_db": -8.0, "pitch_jitter": 0.04, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 220.0, "lp1": 2800.0, "len": 0.28, "vol": 0.9, "attack": 0.06, "release": 0.13, "seed": 0x6D2B},
			{"wave": "triangle", "f0": 150.0, "f1": 65.0, "len": 0.26, "vol": 0.38, "attack": 0.02, "release": 0.08},
			{"wave": "triangle", "f0": 90.0, "f1": 42.0, "at": 0.11, "len": 0.2, "vol": 0.36, "attack": 0.01, "release": 0.08},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.16, "len": 0.14, "vol": 0.12, "decay": 14.0, "attack": 0.004, "release": 0.06},
			{"wave": "triangle", "note": 76, "at": 0.16, "len": 0.16, "vol": 0.12, "decay": 10.0, "attack": 0.004, "release": 0.06},
		],
	},

	# ---------------- REWARD PRESENTATION (scripts/rewards/) ----------------
	# Four original synthesized cues of the paused reward reveal, requested
	# ONLY by RewardRevealController's bounded cue plan (RewardPresentationModel
	# CUES): per chest reveal one open + one reveal chime + at most three card
	# ticks, per unlock notice one stinger. Never per frame, letter or mesh.
	# Each has its own group (1 voice), so they never steal the upgrade/oasis
	# jingles or each other's group, and a Skip never replays a missed cue.
	# Gameplay sounds: a new arena or the title cuts any tail (no old cue in
	# a new run). Options Music/SFX gain and mute apply through the SFX bus.
	&"reward_chest_open": {
		# Lid release: a soft low wooden knock, a short creak and a rising,
		# airy sand-hiss swell that builds toward the light burst (~0.6 s).
		"volume_db": -11.0, "group": &"reward_open", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 140.0, "f1": 70.0, "len": 0.14, "vol": 0.7, "attack": 0.003, "release": 0.06},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 300.0, "len": 0.08, "vol": 0.35, "attack": 0.002, "release": 0.04, "seed": 0x2C41},
			{"wave": "pulse", "duty": 0.125, "f0": 210.0, "f1": 260.0, "at": 0.06, "len": 0.16, "vol": 0.12, "vib_rate": 23.0, "vib_depth": 0.04, "attack": 0.01, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 400.0, "lp1": 4200.0, "at": 0.1, "len": 0.48, "vol": 0.3, "attack": 0.3, "release": 0.12, "seed": 0x7E11},
			{"wave": "triangle", "f0": 98.0, "f1": 147.0, "at": 0.12, "len": 0.45, "vol": 0.35, "attack": 0.2, "release": 0.15},
		],
	},
	&"reward_reveal": {
		# The gold light: a bright rising D major figure on soft triangles
		# over a held fifth and a thin, high sparkle (~0.8 s).
		"volume_db": -10.0, "group": &"reward_reveal", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 74, "at": 0.0, "len": 0.12, "vol": 0.42, "release": 0.05},
			{"wave": "triangle", "note": 78, "at": 0.06, "len": 0.12, "vol": 0.42, "release": 0.05},
			{"wave": "triangle", "note": 81, "at": 0.12, "len": 0.12, "vol": 0.42, "release": 0.05},
			{"wave": "triangle", "note": 86, "at": 0.18, "len": 0.55, "vol": 0.46, "vib_rate": 5.5, "vib_depth": 0.007, "release": 0.3},
			{"wave": "triangle", "note": 62, "at": 0.0, "len": 0.7, "vol": 0.3, "attack": 0.04, "release": 0.3},
			{"wave": "triangle", "note": 69, "at": 0.04, "len": 0.66, "vol": 0.22, "attack": 0.04, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 98, "at": 0.18, "len": 0.4, "vol": 0.05, "decay": 6.0, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 7000.0, "lp1": 3000.0, "at": 0.15, "len": 0.5, "vol": 0.05, "attack": 0.05, "release": 0.25, "seed": 0x60AD},
		],
	},
	&"reward_card": {
		# One revealed card: a short, quiet two-note glint (~0.12 s).
		"volume_db": -19.0, "group": &"reward_card", "max_voices": 1, "min_interval": 0.06,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 88, "len": 0.05, "vol": 0.45, "attack": 0.002, "release": 0.03},
			{"wave": "triangle", "note": 93, "at": 0.04, "len": 0.08, "vol": 0.4, "decay": 12.0, "attack": 0.002, "release": 0.04},
		],
	},
	&"reward_unlock": {
		# A permanent unlock: a restrained, solemn stinger. A low open fifth
		# swells under a slow rising D minor-to-major line that lands on a
		# sustained high D with gentle vibrato (~1.2 s). No fanfare stacking:
		# it replaces the banner chime of the same notice.
		"volume_db": -9.0, "group": &"reward_unlock", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 38, "len": 1.15, "vol": 0.42, "attack": 0.12, "release": 0.45},
			{"wave": "triangle", "note": 45, "at": 0.05, "len": 1.1, "vol": 0.3, "attack": 0.15, "release": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.18, "vol": 0.3, "release": 0.06},
			{"wave": "pulse", "duty": 0.25, "note": 65, "at": 0.16, "len": 0.18, "vol": 0.3, "release": 0.06},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.32, "len": 0.18, "vol": 0.32, "release": 0.06},
			{"wave": "triangle", "note": 78, "at": 0.46, "len": 0.2, "vol": 0.4, "release": 0.08},
			{"wave": "triangle", "note": 86, "at": 0.6, "len": 0.6, "vol": 0.45, "vib_rate": 5.0, "vib_depth": 0.008, "release": 0.35},
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 2400.0, "at": 0.42, "len": 0.6, "vol": 0.08, "attack": 0.1, "release": 0.3, "seed": 0x5E4A},
		],
	},
}

# ---------------------------------------------------------------------------
# TITLE THEME "Restless Sands" (original composition for this project)
# 8 bars of 4/4 at 120 BPM = exactly 16.0 s, looped seamlessly.
# Key: D Phrygian dominant (D Eb F# G A Bb C), a common "desert" color.
# Chords per bar: D | Eb | D | Cm | Gm | Eb | D | Eb (the final Eb leans back
# into the D of bar 1, so the loop point feels like a resolution).
# Voices: pulse lead (25% duty) + quiet echo, thin 12.5% pulse arpeggio,
# triangle bass, and triangle-kick / noise snare / short-noise hi-hat drums.
# Timing unit: one "step" = a sixteenth note = 0.125 s.
# ---------------------------------------------------------------------------
const TITLE_BPM := 120.0
const TITLE_BARS := 8
# [start step, length in steps, MIDI note]
const TITLE_LEAD := [
	[0, 4, 69], [4, 2, 66], [6, 2, 67], [8, 2, 69], [10, 2, 70], [12, 4, 69],
	[16, 6, 67], [22, 2, 66], [24, 4, 63], [28, 4, 62],
	[32, 2, 74], [34, 2, 72], [36, 2, 70], [38, 2, 69], [40, 2, 67], [42, 2, 69], [44, 4, 66],
	[48, 4, 67], [52, 2, 63], [54, 2, 67], [56, 8, 72],
	[64, 4, 70], [68, 2, 69], [70, 2, 67], [72, 4, 74], [76, 4, 70],
	[80, 2, 72], [82, 2, 70], [84, 4, 67], [88, 4, 75], [92, 4, 74],
	[96, 4, 69], [100, 2, 66], [102, 2, 69], [104, 6, 74], [110, 2, 72],
	[112, 2, 70], [114, 2, 69], [116, 2, 67], [118, 2, 66], [120, 4, 63],
]
# One chord (four MIDI notes) per bar for the arpeggio voice.
const TITLE_CHORDS := [
	[50, 54, 57, 62], [51, 55, 58, 63], [50, 54, 57, 62], [48, 51, 55, 60],
	[55, 58, 62, 67], [51, 55, 58, 63], [50, 54, 57, 62], [51, 55, 58, 63],
]
# Chord-tone index for each eighth note of a bar.
const ARP_PATTERN := [0, 1, 2, 3, 2, 1, 2, 3]
# Bass root per bar (octave 2) and its eighth-note offsets: root, fifth, octave.
const TITLE_BASS := [38, 39, 38, 36, 43, 39, 38, 39]
const BASS_PATTERN := [0, 0, 7, 0, 0, 7, 12, 7]

# ---------------------------------------------------------------------------
# ARENA THEME "Revenant Dunes" (original composition for this project)
# 36 bars of 4/4 at 150 BPM = exactly 57.6 s, looped seamlessly.
# One step (a sixteenth note) lasts 0.1 s = exactly 2205 samples at 22.05 kHz,
# so every note starts on a whole sample and the loop is 1,270,080 samples.
#
# KEY AND COLOR
# E Phrygian (E F G A B C D, the white keys from E): the half step E -> F is
# the "ominous desert" color. Turnarounds borrow the E MAJOR chord (G#) from
# E Phrygian dominant, the same family as the title's D Phrygian dominant.
# The title is slow (120 BPM) and moody; this cue is faster, has a minor
# tonic and a galloping bass, so it drives a fight without copying the title.
#
# FORM (bar numbers inside the loop; chords one per bar)
#   0-3    INTRO     Em F Em F            gallop bass, kick + hats, low riff
#   4-11   THEME     Em F Em Dm C F Em E  main hook (rising Em -> F sequence)
#   12-19  THEME II  same chords          hook + new answer, counter-line,
#                                         sixteenth-note arpeggios
#   20-27  MIRAGE    Am G F E Am G F E    descending "Andalusian" cadence,
#                                         half-time drums, then a snare build
#   28-35  SURGE     Em F G F Em F Dm F   climax: sequenced hook in diatonic
#                                         thirds, sixteenth hats, extra bass
# The loop ends on F (the flat second) and wraps to the intro's Em: an
# F -> Em "Phrygian cadence" resolves across the loop point.
#
# ROOM FOR SOUND EFFECTS
# The pistol is a bright 1.1 kHz downward chirp with a noise crack, the
# shotgun a noise burst over a 160 -> 45 Hz thump, the sabre a rising
# filtered-noise whoosh. The music therefore keeps its lead between B3 and
# D6 at a moderate level, has no sustained bright noise (hats are 30 ms
# ticks), keeps its kick short (80 ms), and is normalized to COMBAT_PEAK,
# a little below the title's MUSIC_PEAK, because combat SFX play on top.
#
# DATA FORMAT
# Melody phrases use [start step, length in steps, MIDI note] like the title;
# steps count from the first bar of their SECTION (16 steps per bar).
# ---------------------------------------------------------------------------
const COMBAT_CUE := &"desert_combat"
const COMBAT_BPM := 150.0
const COMBAT_BARS := 36
const COMBAT_STEP_FRAMES := 2205
const COMBAT_STEP_SECONDS := 0.1
const COMBAT_PEAK := 0.55

# Chord name -> [bass root (octave 2), four arpeggio tones (octaves 3-4)].
const COMBAT_CHORDS := {
	&"Em": [40, [52, 55, 59, 64]],
	&"E": [40, [52, 56, 59, 64]],
	&"F": [41, [53, 57, 60, 65]],
	&"G": [43, [55, 59, 62, 67]],
	&"Am": [45, [57, 60, 64, 69]],
	&"C": [36, [52, 55, 60, 64]],
	&"Dm": [38, [53, 57, 62, 65]],
}

# INTRO riff: low, square (50% duty) and syncopated; the rest on step 2 of
# each bar gives the "da . da-DA" kick. Bar 4 climbs F A C, F E D into the
# THEME's opening E5.
const COMBAT_INTRO_RIFF := [
	[0, 2, 64], [3, 1, 64], [4, 2, 67], [6, 2, 64], [8, 2, 65], [10, 2, 64], [12, 4, 59],
	[16, 2, 65], [19, 1, 65], [20, 2, 69], [22, 2, 65], [24, 2, 67], [26, 2, 65], [28, 4, 60],
	[32, 2, 64], [35, 1, 64], [36, 2, 67], [38, 2, 64], [40, 2, 65], [42, 2, 64], [44, 4, 59],
	[48, 2, 65], [50, 2, 69], [52, 2, 72], [54, 2, 69], [56, 4, 77], [60, 2, 76], [62, 2, 74],
]
# THEME hook (bars 1-4 of THEME and THEME II): E B E-F G, then the same
# figure a step higher over F, a falling answer and a held D over Dm.
const COMBAT_HOOK := [
	[0, 2, 76], [2, 2, 71], [4, 1, 76], [5, 1, 77], [6, 4, 79], [10, 2, 77], [12, 4, 76],
	[16, 2, 77], [18, 2, 72], [20, 1, 77], [21, 1, 79], [22, 4, 81], [26, 2, 79], [28, 4, 77],
	[32, 3, 79], [35, 3, 76], [38, 2, 71], [40, 2, 72], [42, 2, 71], [44, 4, 67],
	[48, 2, 69], [50, 2, 74], [52, 2, 77], [54, 2, 76], [56, 6, 74], [62, 2, 72],
]
# Answer for the first THEME pass (bars 5-8): low and settling, ends on E5
# over the borrowed E major chord.
const COMBAT_ANSWER_LOW := [
	[64, 2, 76], [66, 2, 72], [68, 1, 76], [69, 1, 77], [70, 4, 79], [74, 2, 76], [76, 4, 72],
	[80, 2, 77], [82, 2, 81], [84, 2, 84], [86, 2, 81], [88, 4, 77], [92, 2, 76], [94, 2, 77],
	[96, 4, 79], [100, 2, 77], [102, 2, 76], [104, 6, 71], [110, 2, 72],
	[112, 2, 71], [114, 2, 68], [116, 2, 71], [118, 2, 74], [120, 8, 76],
]
# Answer for THEME II (bars 5-8): climbs to C6, then F over E major (the
# Phrygian-dominant flat ninth) falls to E: tension before the MIRAGE.
const COMBAT_ANSWER_HIGH := [
	[64, 2, 79], [66, 2, 76], [68, 1, 79], [69, 1, 81], [70, 4, 84], [74, 2, 83], [76, 4, 79],
	[80, 3, 81], [83, 3, 77], [86, 2, 72], [88, 2, 77], [90, 2, 79], [92, 4, 81],
	[96, 2, 83], [98, 2, 79], [100, 2, 76], [102, 2, 79], [104, 4, 76], [108, 4, 71],
	[112, 4, 68], [116, 2, 71], [118, 2, 74], [120, 4, 77], [124, 4, 76],
]
# MIRAGE: long notes walking down the cadence, then a faster restatement an
# octave higher. The final F5 leans into the SURGE's opening E5.
const COMBAT_MIRAGE := [
	[0, 6, 76], [6, 2, 74], [8, 4, 72], [12, 4, 69],
	[16, 6, 74], [22, 2, 72], [24, 4, 71], [28, 4, 67],
	[32, 6, 72], [38, 2, 71], [40, 4, 69], [44, 2, 65], [46, 2, 69],
	[48, 6, 68], [54, 2, 69], [56, 8, 71],
	[64, 2, 81], [66, 2, 79], [68, 2, 77], [70, 2, 76], [72, 8, 76],
	[80, 2, 79], [82, 2, 77], [84, 2, 76], [86, 2, 74], [88, 8, 74],
	[96, 2, 77], [98, 2, 76], [100, 2, 74], [102, 2, 72], [104, 4, 72], [108, 2, 69], [110, 2, 72],
	[112, 4, 71], [116, 4, 68], [120, 2, 71], [122, 2, 74], [124, 4, 77],
]
# SURGE: one rising figure sequenced over Em, F and G (E G B, F A C, G B D),
# then a breathless descent. Ends holding F5 (flat second) into the loop.
const COMBAT_SURGE := [
	[0, 3, 76], [3, 3, 79], [6, 2, 83], [8, 2, 81], [10, 2, 79], [12, 4, 76],
	[16, 3, 77], [19, 3, 81], [22, 2, 84], [24, 2, 83], [26, 2, 81], [28, 4, 77],
	[32, 3, 79], [35, 3, 83], [38, 2, 86], [40, 2, 84], [42, 2, 83], [44, 4, 79],
	[48, 2, 81], [50, 2, 77], [52, 2, 72], [54, 2, 77], [56, 4, 81], [60, 2, 79], [62, 2, 77],
	[64, 2, 76], [66, 2, 79], [68, 2, 76], [70, 2, 71], [72, 4, 76], [76, 2, 79], [78, 2, 81],
	[80, 4, 84], [84, 2, 83], [86, 2, 81], [88, 4, 77], [92, 4, 72],
	[96, 2, 74], [98, 2, 77], [100, 2, 81], [102, 2, 77], [104, 4, 74], [108, 4, 69],
	[112, 2, 72], [114, 2, 77], [116, 2, 81], [118, 2, 77], [120, 8, 77],
]

# Bass patterns, one bar each: [step, length in steps, semitones above root].
# GALLOP (eighth + two sixteenths) is the engine of the cue; octave jumps on
# beats 2 and 4 and a fifth before the bar line keep it from droning.
const COMBAT_BASS_GALLOP := [
	[0, 2, 0], [2, 1, 0], [3, 1, 0], [4, 2, 12], [6, 1, 0], [7, 1, 0],
	[8, 2, 0], [10, 1, 0], [11, 1, 0], [12, 2, 12], [14, 1, 7], [15, 1, 0],
]
# OCTAVES: straight eighths bouncing root/octave, used under the MIRAGE so
# the half-time drums still feel fast.
const COMBAT_BASS_OCTAVES := [
	[0, 2, 0], [2, 2, 12], [4, 2, 0], [6, 2, 12], [8, 2, 0], [10, 2, 12], [12, 2, 7], [14, 2, 12],
]
# Chord-tone index for each arpeggio note (eighths use the first 8 entries).
const COMBAT_ARP := [0, 1, 2, 3, 2, 1, 3, 2]
# E Phrygian pitch classes (the white keys), for the SURGE's diatonic thirds.
const COMBAT_SCALE := [0, 2, 4, 5, 7, 9, 11]

# One dictionary per section, in loop order. Keys:
#   chords     chord names, one per bar (the section length in bars)
#   lead       melody phrases concatenated; lead_duty / lead_vol their tone
#   echo       dotted-eighth echo level relative to the lead (0 = none)
#   harmony    true: a quiet 12.5% pulse a diatonic third below the lead
#   counter    true: sustained half-note counter-line from the chord tones
#   arp        0 none, 8 eighths, 16 sixteenths; arp_shift transposes it
#   bass       "gallop" or "octaves"; bass_grit adds a buzzing pulse octave
#   drums      "intro", "drive", "halftime" or "surge" (see _add_combat_drums)
#   crash      true: noise crash on the section's first beat
const COMBAT_SECTIONS := [
	{
		"name": "INTRO", "chords": [&"Em", &"F", &"Em", &"F"],
		"lead": [COMBAT_INTRO_RIFF], "lead_duty": 0.5, "lead_vol": 0.13, "echo": 0.0,
		"harmony": false, "counter": false, "arp": 0, "arp_shift": 0,
		"bass": "gallop", "bass_grit": false, "drums": "intro", "crash": false,
	},
	{
		"name": "THEME", "chords": [&"Em", &"F", &"Em", &"Dm", &"C", &"F", &"Em", &"E"],
		"lead": [COMBAT_HOOK, COMBAT_ANSWER_LOW], "lead_duty": 0.25, "lead_vol": 0.17, "echo": 0.3,
		"harmony": false, "counter": false, "arp": 8, "arp_shift": 0,
		"bass": "gallop", "bass_grit": false, "drums": "drive", "crash": true,
	},
	{
		"name": "THEME II", "chords": [&"Em", &"F", &"Em", &"Dm", &"C", &"F", &"Em", &"E"],
		"lead": [COMBAT_HOOK, COMBAT_ANSWER_HIGH], "lead_duty": 0.25, "lead_vol": 0.17, "echo": 0.3,
		"harmony": false, "counter": true, "arp": 16, "arp_shift": 0,
		"bass": "gallop", "bass_grit": false, "drums": "drive", "crash": true,
	},
	{
		"name": "MIRAGE", "chords": [&"Am", &"G", &"F", &"E", &"Am", &"G", &"F", &"E"],
		"lead": [COMBAT_MIRAGE], "lead_duty": 0.125, "lead_vol": 0.16, "echo": 0.45,
		"harmony": false, "counter": false, "arp": 8, "arp_shift": 12,
		"bass": "octaves", "bass_grit": false, "drums": "halftime", "crash": true,
	},
	{
		"name": "SURGE", "chords": [&"Em", &"F", &"G", &"F", &"Em", &"F", &"Dm", &"F"],
		"lead": [COMBAT_SURGE], "lead_duty": 0.25, "lead_vol": 0.17, "echo": 0.3,
		"harmony": true, "counter": false, "arp": 16, "arp_shift": 0,
		"bass": "gallop", "bass_grit": true, "drums": "surge", "crash": true,
	},
]

# ---------------------------------------------------------------------------
# GAME OVER THEME "Bleached Bones" (original composition for this project)
# 8 bars of 4/4 at 90 BPM = 21.33 s, looped seamlessly behind the defeat
# screen. One step (a sixteenth note) lasts 60 / 90 / 4 = 1/6 s = exactly
# 3675 samples at 22.05 kHz, so every note starts on a whole sample and the
# loop is 470,400 samples (8 bars * 16 steps * 3675).
#
# ROLE AND HANDOVER
# The existing 1.6 s "defeat" stinger (A F D C#->G#, a falling diminished
# line) still plays first. arena.gd asks GameAudio to start this cue 1.35 s
# later with a 1.6 s fade-in, so the loop rises out of the stinger's last
# held note instead of cutting it. Victory never starts this cue.
#
# KEY AND COLOR ("retro desert horror")
# A minor with the Phrygian flat second (Bb) and the E major dominant (G#):
# the same Phrygian family as the title (D Phrygian dominant) and combat
# (E Phrygian) cues, but slower, sparser and darker. Over the Bb chord the
# lead passes through E, a tritone away (the "devil's interval"), and the
# high bells always answer each bar's root with its tritone.
#
# FORM (one chord per bar)
#   Am  Bb  Am  Gm | F  Dm  E  E7
# The bass climbs E -> G# in the last bar, a leading tone back into the
# A of bar 1, so the loop point resolves instead of restarting abruptly.
#
# VOICES (all RetroSynth; no samples, no quoted melodies)
#   lament lead   25% pulse, slow wide vibrato, dotted-eighth echo
#   organ pad     soft 50% pulse chord tones with slow swells
#   bass          triangle half notes
#   heartbeat     triangle "lub-dub" thumps, quickening in the last two bars
#   bells         thin 12.5% pulse pings: root, then its tritone
#   toll          deep triangle + pulse overtone on bars 1 and 5
#   wind          long low-passed noise swells sweeping up and down
# Mono 22.05 kHz like every other cue; normalized to GAME_OVER_PEAK.
# ---------------------------------------------------------------------------
const GAME_OVER_CUE := &"game_over"
const GAME_OVER_BPM := 90.0
const GAME_OVER_BARS := 8
const GAME_OVER_STEP_FRAMES := 3675
const GAME_OVER_STEP_SECONDS := 60.0 / 90.0 / 4.0
const GAME_OVER_PEAK := 0.5

# Chord name -> [bass root (octave 2), pad tones (octave 3-4)].
const GAME_OVER_CHORDS := {
	&"Am": [45, [57, 60, 64]],
	&"Bb": [46, [58, 62, 65]],
	&"Gm": [43, [55, 58, 62]],
	&"F": [41, [57, 60, 65]],
	&"Dm": [38, [57, 62, 65]],
	&"E": [40, [56, 59, 64]],
	&"E7": [40, [56, 62, 64]],
}
const GAME_OVER_PROGRESSION := [&"Am", &"Bb", &"Am", &"Gm", &"F", &"Dm", &"E", &"E7"]

# Lament lead, [start step, length in steps, MIDI note], steps from bar 1.
# Long notes on the downbeats, falling phrases; the last bar climbs
# G# B D F so the flat-ninth F resolves onto the E of bar 1 across the loop.
const GAME_OVER_LEAD := [
	[0, 8, 76], [8, 4, 74], [12, 4, 72],
	[16, 6, 74], [22, 2, 77], [24, 4, 76], [28, 4, 74],
	[32, 8, 72], [40, 4, 71], [44, 4, 69],
	[48, 8, 70], [56, 4, 69], [60, 4, 67],
	[64, 4, 69], [68, 4, 72], [72, 8, 77],
	[80, 4, 76], [84, 4, 74], [88, 4, 72], [92, 4, 69],
	[96, 8, 68], [104, 4, 69], [108, 4, 71],
	[112, 4, 68], [116, 4, 71], [120, 4, 74], [124, 4, 77],
]

# ---------------------------------------------------------------------------
# BOSS THEME "Colossus of the Dunes" (original composition)
# 28 bars of 4/4 at 175 BPM = exactly 38.4 s, looped seamlessly while a boss
# lives. One step (a sixteenth note) lasts 60 / 175 / 4 s = exactly 1890
# samples at 22.05 kHz (22050 x 60 / 700), so every note starts on a whole
# sample and the loop is 846,720 samples (28 bars x 16 steps x 1890).
#
# KEY AND COLOR
# B Phrygian dominant (B C D# E F# G A): the "snake charmer" flavour with the
# flat second (C) and the major third (D#). It is a different tonic and mode
# from every other cue (title D Phrygian dominant at 120 BPM, combat
# E Phrygian at 150 BPM, game over A minor at 90 BPM) and clearly faster and
# heavier: a relentless sixteenth-note bass ostinato, war-drum toms and a
# nasal 12.5% pulse lead with ornamental trills.
#
# FORM (bar numbers inside the loop; one chord per bar)
#   0-3    WAR DRUMS  B C B C        toms + ostinato, a wailing siren glide
#   4-11   RIFF A     B C B Am Em C B B   the snake-charmer hook (B C D# E)
#   12-19  RIFF B     Em C Am B Em C Am B hook a fourth higher, diatonic
#                                         thirds, sixteenth hats and arps
#   20-23  BREAK      B C B C        half-time slams, long wailing lead,
#                                    held pad, snare roll into the surge
#   24-27  SURGE      Am Em C C      sixteenth-note scale runs over a
#                                    double-time kick; ends on C
# The loop ends on C (the flat second) and wraps to the B of the intro: the
# Phrygian C -> B cadence resolves across the loop point, like the combat
# cue's F -> E.
#
# ROOM FOR SOUND EFFECTS
# Like the combat cue, the lead stays between A4 and C6, the kick is short,
# hats are 30 ms ticks and the mix is normalized to BOSS_PEAK (0.55), below
# the title's MUSIC_PEAK, because boss roars, slams and weapons play on top.
#
# DATA FORMAT
# Lead phrases use [start step, length in steps, MIDI note] like the other
# cues, optionally with a 4th entry: the note to glide to (siren wails).
# Steps count from the first bar of their SECTION (16 steps per bar).
# ---------------------------------------------------------------------------
const BOSS_CUE := &"boss_battle"
const BOSS_BPM := 175.0
const BOSS_BARS := 28
const BOSS_STEP_FRAMES := 1890
const BOSS_STEP_SECONDS := 1890.0 / 22050.0
const BOSS_PEAK := 0.55

# Chord name -> [bass root (octave 1-2), four arpeggio tones (octaves 3-4)].
const BOSS_CHORDS := {
	&"B": [35, [59, 63, 66, 71]],
	&"C": [36, [60, 64, 67, 72]],
	&"Am": [33, [57, 60, 64, 69]],
	&"Em": [40, [52, 55, 59, 64]],
}
# B Phrygian dominant pitch classes (B C D# E F# G A), for diatonic thirds.
const BOSS_SCALE := [11, 0, 3, 4, 6, 7, 9]

# WAR DRUMS: a siren that wails up and down a semitone, then climbs into
# RIFF A's opening B4.
const BOSS_INTRO_LEAD := [
	[0, 12, 71, 72], [12, 4, 71], [16, 12, 72, 71], [28, 4, 67],
	[32, 12, 71, 72], [44, 4, 75], [48, 6, 76], [54, 2, 75], [56, 4, 72], [60, 4, 75],
]
# RIFF A: the hook B C D# E D# C B, answered over C, then a falling Am / Em
# answer and a trilled B (B-C-B-C) to close the phrase.
const BOSS_RIFF_A := [
	[0, 2, 71], [2, 1, 72], [3, 1, 75], [4, 2, 76], [6, 2, 75], [8, 1, 72], [9, 1, 75], [10, 2, 72], [12, 4, 71],
	[16, 2, 72], [18, 1, 75], [19, 1, 76], [20, 2, 79], [22, 2, 78], [24, 1, 76], [25, 1, 78], [26, 2, 76], [28, 4, 75],
	[32, 2, 71], [34, 1, 72], [35, 1, 75], [36, 2, 76], [38, 2, 78], [40, 2, 79], [42, 2, 78], [44, 4, 76],
	[48, 2, 76], [50, 2, 72], [52, 2, 69], [54, 2, 72], [56, 6, 76], [62, 2, 75],
	[64, 2, 79], [66, 2, 76], [68, 1, 79], [69, 1, 81], [70, 4, 83], [74, 2, 81], [76, 4, 79],
	[80, 2, 79], [82, 2, 76], [84, 2, 72], [86, 2, 76], [88, 4, 79], [92, 2, 78], [94, 2, 76],
	[96, 3, 75], [99, 3, 76], [102, 2, 75], [104, 2, 72], [106, 2, 75], [108, 4, 71],
	[112, 1, 71], [113, 1, 72], [114, 1, 71], [115, 1, 72], [116, 4, 75], [120, 8, 71],
]
# RIFF B: the hook a fourth higher (from E5), peaking on C6, then a stepwise
# descent G F# E D# that leads into the BREAK.
const BOSS_RIFF_B := [
	[0, 2, 76], [2, 2, 79], [4, 1, 83], [5, 1, 84], [6, 4, 83], [10, 2, 79], [12, 4, 76],
	[16, 2, 76], [18, 2, 79], [20, 1, 84], [21, 1, 83], [22, 4, 84], [26, 2, 79], [28, 4, 76],
	[32, 3, 81], [35, 3, 79], [38, 2, 76], [40, 2, 72], [42, 2, 76], [44, 4, 81],
	[48, 2, 83], [50, 2, 78], [52, 2, 75], [54, 2, 78], [56, 6, 83], [62, 2, 84],
	[64, 2, 83], [66, 1, 84], [67, 1, 83], [68, 2, 79], [70, 2, 76], [72, 4, 79], [76, 4, 83],
	[80, 2, 84], [82, 2, 83], [84, 2, 79], [86, 2, 76], [88, 4, 72], [92, 4, 76],
	[96, 2, 76], [98, 2, 79], [100, 2, 81], [102, 2, 84], [104, 4, 83], [108, 4, 81],
	[112, 4, 79], [116, 4, 78], [120, 4, 76], [124, 4, 75],
]
# BREAK: long wailing notes between B5 and C6 over half-time slams.
const BOSS_BREAK_LEAD := [
	[0, 6, 83], [6, 2, 84], [8, 8, 83], [16, 6, 84], [22, 2, 83], [24, 8, 79],
	[32, 6, 83], [38, 2, 84], [40, 8, 84, 83], [48, 4, 83], [52, 4, 79], [56, 4, 78], [60, 4, 76],
]
# SURGE: two bars of sixteenth-note runs up and down the scale, then a
# falling answer that ends on C5 (the flat second) over the C chord.
const BOSS_SURGE := [
	[0, 1, 69], [1, 1, 71], [2, 1, 72], [3, 1, 75], [4, 1, 76], [5, 1, 78], [6, 1, 79], [7, 1, 81],
	[8, 1, 79], [9, 1, 78], [10, 1, 76], [11, 1, 75], [12, 1, 72], [13, 1, 71], [14, 1, 69], [15, 1, 71],
	[16, 1, 76], [17, 1, 78], [18, 1, 79], [19, 1, 81], [20, 1, 83], [21, 1, 84], [22, 1, 83], [23, 1, 81],
	[24, 1, 79], [25, 1, 78], [26, 1, 76], [27, 1, 75], [28, 1, 76], [29, 1, 78], [30, 1, 79], [31, 1, 81],
	[32, 4, 84], [36, 4, 83], [40, 4, 79], [44, 4, 76],
	[48, 2, 72], [50, 2, 75], [52, 2, 76], [54, 2, 79], [56, 8, 72],
]
# Sixteenth-note bass ostinato, semitones above the bar's root: the root
# hammers, jumps an octave, and keeps touching the flat second (+1) and the
# fifth (+7), which is what makes it sound menacing rather than heroic.
const BOSS_OSTINATO := [0, 0, 12, 0, 0, 1, 0, 0, 0, 0, 12, 0, 7, 0, 1, 0]

# One dictionary per section, in loop order. Keys like COMBAT_SECTIONS:
#   chords / lead / lead_duty / lead_vol / echo / harmony / arp
#   bass   "ostinato" (sixteenths) or "pedal" (two held notes per bar)
#   grit   adds a faint buzzing pulse an octave above the bass
#   drums  "war", "drive", "drive16", "slam" or "surge" (see _add_boss_drums)
#   pad    sustained quiet chord tones (BREAK only)
const BOSS_SECTIONS := [
	{
		"name": "WAR DRUMS", "chords": [&"B", &"C", &"B", &"C"],
		"lead": [BOSS_INTRO_LEAD], "lead_duty": 0.5, "lead_vol": 0.11, "echo": 0.35,
		"harmony": false, "arp": 0, "bass": "ostinato", "grit": false, "drums": "war",
		"pad": false, "crash": false,
	},
	{
		"name": "RIFF A", "chords": [&"B", &"C", &"B", &"Am", &"Em", &"C", &"B", &"B"],
		"lead": [BOSS_RIFF_A], "lead_duty": 0.125, "lead_vol": 0.16, "echo": 0.25,
		"harmony": false, "arp": 8, "bass": "ostinato", "grit": false, "drums": "drive",
		"pad": false, "crash": true,
	},
	{
		"name": "RIFF B", "chords": [&"Em", &"C", &"Am", &"B", &"Em", &"C", &"Am", &"B"],
		"lead": [BOSS_RIFF_B], "lead_duty": 0.25, "lead_vol": 0.16, "echo": 0.25,
		"harmony": true, "arp": 16, "bass": "ostinato", "grit": true, "drums": "drive16",
		"pad": false, "crash": true,
	},
	{
		"name": "BREAK", "chords": [&"B", &"C", &"B", &"C"],
		"lead": [BOSS_BREAK_LEAD], "lead_duty": 0.5, "lead_vol": 0.13, "echo": 0.45,
		"harmony": false, "arp": 0, "bass": "pedal", "grit": true, "drums": "slam",
		"pad": true, "crash": true,
	},
	{
		"name": "SURGE", "chords": [&"Am", &"Em", &"C", &"C"],
		"lead": [BOSS_SURGE], "lead_duty": 0.25, "lead_vol": 0.15, "echo": 0.0,
		"harmony": true, "arp": 16, "bass": "ostinato", "grit": true, "drums": "surge",
		"pad": false, "crash": true,
	},
]

# Background prefetch order: GameAudio renders these one after another at
# startup, so the title (needed on the very first screen) gets the CPU first
# and the arena loop is usually cached long before a run starts. The boss
# loop comes next: the first boss arrives after four or five
# minutes of play, long after it is cached. The short game-over loop comes
# last: it is only needed after a defeat, and if a run ends before it is
# cached, play_music() simply starts it when ready.
# The optional boss loop (&"thirsting_saint") is APPENDED last, so the
# prefetch order of every older cue is unchanged; it is only needed after a
# deliberate rank-3 summon, long after the background renders finished.
# The victory results theme (&"victory_results", see VICTORY RESULTS THEME
# below) is APPENDED after it for the same reason: no older cue moves, and a
# genuine victory result arrives at the earliest after the 5:00 finale.
# The Necropolis world loop and the Gravekeeper boss loop (NECROPOLIS THEMES
# below) are APPENDED after the victory theme, so no older cue moves either.
const MUSIC_CUES := [&"title", COMBAT_CUE, BOSS_CUE, GAME_OVER_CUE, &"cistern_depths", &"thirsting_saint",
	&"victory_results", &"necropolis", &"gravekeeper"]

# ---------------------------------------------------------------------------
# NECROPOLIS THEMES (original scores in scripts/audio/necropolis_scores.gd)
# &"necropolis" is the world loop (24 bars, 3675-sample steps, 64.0 s,
# ~2.8 MB cached); &"gravekeeper" is the world's regular boss loop (the same
# 24-bar form at 2250-sample steps, 39.18 s, ~1.7 MB). Both are whole-step
# loops rendered with wrap-around through mix_layers(), so the seam is an
# ordinary sample step. The boss loop sits a little hotter than the walk.
# The Necropolis map selects them through MapDefinition.music_cue and
# MapDefinition.regular_boss_music_cue; no other world references them.
# ---------------------------------------------------------------------------
const NecropolisScores := preload("res://scripts/audio/necropolis_scores.gd")
const NECROPOLIS_CUE := &"necropolis"
const GRAVEKEEPER_CUE := &"gravekeeper"
const NECROPOLIS_PEAK := 0.48
const GRAVEKEEPER_PEAK := 0.54

# ---------------------------------------------------------------------------
# CISTERN THEME "Cistern Depths" (original composition)
# 16 bars of 4/4. One step (a sixteenth) = 2940 samples = 0.1333 s at
# 22.05 kHz (112.5 BPM), so the loop is exactly 16 x 16 x 2940 = 752,640
# samples = 34.13 s and every note starts on a whole sample.
#
# MOOD
# Underground, damp and tense rather than driving: D natural minor with a
# borrowed A MAJOR dominant (C#) at the phrase ends. Held triangle bass, a quiet
# 50% pulse pad, thin dripping 12.5% arpeggios with a dotted echo, a sparse
# pulse lead with a long echo ("the vault answers"), high "water drop"
# glides, a soft two-beat kick, a rim tick and a slow filtered-noise wash.
# It is slower and darker than the desert loop and the boss loop, so the
# area change is audible at once, and it leaves room for weapon SFX (lead
# between F4 and F5, short percussion, peak CISTERN_PEAK).
#
# FORM (chords one per bar)
#   0-7    Dm Dm Bb C | Dm Am Bb A     the descending lead
#   8-15   Dm F C Gm  | Bb C A A        the higher answer; A -> Dm resolves
#                                       across the loop point
# Added to MUSIC_CUES LAST, so the background prefetch order of the title,
# desert, boss and game-over loops is unchanged; the first quicksand opens
# after 90 s, long after every render finished on normal machines, and a
# play_music() request for a cue still rendering starts it when ready.
# ---------------------------------------------------------------------------
const CISTERN_CUE := &"cistern_depths"
const CISTERN_BARS := 16
const CISTERN_STEP_FRAMES := 2940
const CISTERN_STEP_SECONDS := 2940.0 / 22050.0
const CISTERN_PEAK := 0.5
const CISTERN_CHORDS := {
	&"Dm": [38, [50, 53, 57, 62]],
	&"Bb": [34, [46, 50, 53, 58]],
	&"C": [36, [48, 52, 55, 60]],
	&"Am": [33, [45, 48, 52, 57]],
	&"A": [33, [45, 49, 52, 57]],
	&"F": [41, [53, 57, 60, 65]],
	&"Gm": [43, [55, 58, 62, 67]],
}
const CISTERN_PROGRESSION := [&"Dm", &"Dm", &"Bb", &"C", &"Dm", &"Am", &"Bb", &"A",
	&"Dm", &"F", &"C", &"Gm", &"Bb", &"C", &"A", &"A"]
# [start step, length in steps, MIDI note]; steps count from bar 0 / bar 8.
const CISTERN_LEAD_A := [
	[0, 6, 69], [6, 2, 72], [8, 8, 74], [16, 6, 72], [22, 2, 70], [24, 8, 69],
	[32, 4, 65], [36, 4, 67], [40, 8, 70], [48, 6, 72], [54, 2, 74], [56, 8, 76],
	[64, 6, 74], [70, 2, 72], [72, 8, 69], [80, 4, 72], [84, 4, 69], [88, 8, 64],
	[96, 6, 70], [102, 2, 69], [104, 8, 65], [112, 4, 64], [116, 4, 67], [120, 8, 73],
]
const CISTERN_LEAD_B := [
	[0, 4, 74], [4, 4, 72], [8, 8, 69], [16, 4, 72], [20, 4, 69], [24, 8, 65],
	[32, 8, 67], [40, 4, 64], [44, 4, 67], [48, 8, 70], [56, 8, 67],
	[64, 4, 70], [68, 4, 74], [72, 8, 77], [80, 8, 76], [88, 8, 72],
	[96, 4, 73], [100, 4, 76], [104, 8, 73], [112, 8, 71], [120, 8, 69],
]
# Steps (inside the 256-step loop) of the high water-drop glides.
const CISTERN_DROPS := [6, 27, 45, 70, 93, 118, 141, 166, 187, 205, 230, 251]
const CISTERN_DROP_NOTES := [93, 88, 96, 91, 89, 95, 92, 88, 94, 90, 96, 89]

# ---------------------------------------------------------------------------
# OPTIONAL BOSS THEME "Mirage Litany" (original composition)
# Plays only while the Thirsting Saint (the optional Insight boss) is alive;
# the BossDirector requests it at the spawn and restores the area cue after
# the fight through the same single music player as every other cue.
# 16 bars of 4/4. One step (a sixteenth) = 2520 samples = 0.1143 s at
# 22.05 kHz (131.25 BPM), so the loop is exactly 16 x 16 x 2520 = 645,120
# samples = 29.26 s (about 1.3 MB cached) and every note starts on a whole
# sample.
#
# MOOD
# A processional chant rather than a war march: F# harmonic minor (the E#
# leading tone gives the C# MAJOR dominant its pull), a hollow organ pad of
# two slightly detuned 50% pulses, a chanted lead doubled an octave lower by
# a triangle with a short "reflected" echo, a thin bell arpeggio that goes UP
# the chord in the first half of every bar and mirrors it back DOWN in the
# second (the "reflection" motif), a triangle bass on the strong beats, low
# tom strokes, a rim tick and a slow water wash every four bars. Slower and
# more spacious than the Abomination's B Phrygian-dominant theme, so the two
# bosses are instantly distinguishable.
#
# FORM (one chord per bar)
#   0-3   F#m D  E   C#      phrase A, the chant
#   4-7   F#m Bm C#  C#      phrase A', rising to G#5
#   8-11  D   E  F#m C#      phrase B, the answer up to A5
#   12-15 Bm  D  C#  C#      phrase B', ending on G#5 so the C# dominant
#                            resolves to F# minor across the loop point
# ROOM FOR SOUND EFFECTS: lead between G#4 and A5, short percussion, peak
# SAINT_PEAK (0.5), like the cistern loop.
# DATA FORMAT: lead entries are [start step, length in steps, MIDI note];
# steps count from the first bar of the PHRASE (64 steps per phrase).
# ---------------------------------------------------------------------------
const SAINT_CUE := &"thirsting_saint"
const SAINT_BARS := 16
const SAINT_STEP_FRAMES := 2520
const SAINT_STEP_SECONDS := 2520.0 / 22050.0
const SAINT_PEAK := 0.5
const SAINT_CHORDS := {
	&"F#m": [42, [54, 57, 61, 66]],
	&"D": [38, [50, 54, 57, 62]],
	&"E": [40, [52, 56, 59, 64]],
	&"C#": [37, [49, 53, 56, 61]],
	&"Bm": [35, [47, 50, 54, 59]],
}
const SAINT_PROGRESSION := [&"F#m", &"D", &"E", &"C#", &"F#m", &"Bm", &"C#", &"C#",
	&"D", &"E", &"F#m", &"C#", &"Bm", &"D", &"C#", &"C#"]
const SAINT_PHRASES := [
	# A
	[[0, 6, 73], [6, 2, 74], [8, 8, 73], [16, 4, 69], [20, 4, 71], [24, 8, 74],
		[32, 6, 76], [38, 2, 74], [40, 8, 73], [48, 4, 71], [52, 4, 69], [56, 8, 68]],
	# A'
	[[0, 6, 73], [6, 2, 74], [8, 8, 78], [16, 4, 74], [20, 4, 73], [24, 8, 71],
		[32, 4, 73], [36, 4, 77], [40, 8, 80], [48, 8, 77], [56, 8, 73]],
	# B
	[[0, 4, 78], [4, 4, 76], [8, 8, 74], [16, 4, 76], [20, 4, 78], [24, 8, 80],
		[32, 8, 81], [40, 4, 80], [44, 4, 78], [48, 8, 77], [56, 8, 73]],
	# B'
	[[0, 6, 74], [6, 2, 73], [8, 8, 71], [16, 4, 74], [20, 4, 78], [24, 8, 81],
		[32, 4, 80], [36, 4, 77], [40, 8, 73], [48, 8, 77], [56, 8, 80]],
]
# Up the chord, then mirrored back down (indices into the chord's tones).
const SAINT_MIRROR_ARP := [0, 1, 2, 3, 3, 2, 1, 0]

# ---------------------------------------------------------------------------
# VICTORY RESULTS THEME "Dawn Over the Dunes" (original composition)
# Plays behind the VICTORY result screen only. arena.gd requests it ONCE, at
# the accepted victory RESULT presentation (Arena._show_result), through the
# single GameAudio music player on the Music bus. It replaces the old victory
# SFX stinger at that moment: the stinger's motif is the first second of this
# cue, so the motif is heard once, never twice. The SFX entry &"victory" stays
# in SFX (callable for compatibility) but the arena no longer fires it.
#
# ONE STREAM: INTRO + LOOP
# The cue is ONE AudioStreamWAV: a 3-bar intro followed by a 12-bar loop.
# loop_begin = the first loop sample (get_music_loop_begin()), loop_end = the
# last sample + 1, so the engine plays the intro once and then repeats the
# loop body sample-accurately. No second player, no timer and no hand-over
# exist: the intro and the loop share the music generation of ONE request.
#
# TIMING (exact integer grid)
# One step (a sixteenth) = 3300 samples = 0.149660 s at 22.05 kHz
# (22050 * 60 / (4 * 3300) = 100.23 BPM); one bar = 16 steps = 52,800 samples.
#   intro   3 bars = 48 steps  = 158,400 samples =  7.184 s  (target 5-8 s)
#   loop   12 bars = 192 steps = 633,600 samples = 28.735 s  (target 24-32 s)
#   total                       792,000 samples = 35.918 s  (~1.58 MB PCM16)
# Every note starts on a whole sample (quarter-sample bias, like the others).
#
# KEY AND COLOR
# D major: the same tonic as the title's D Phrygian dominant, so the score
# "comes home" in the major mode. The dark undertone is borrowed from the
# minor side: bVI (Bb) and bVII (C) in the fanfare, F#m -> Bb -> A (the
# half-step fall Bb -> A) and the minor iv (Gm, its lead touching F natural)
# in the loop, a low distant toll under those two bars and a desert wind
# wash. The cadence is always Asus4 -> A -> D: earned, not triumphal.
#
# FORM
#   INTRO  bar 0  D        THE VICTORY MOTIF: D4 F#4 A4 (one step each,
#                          like the 0.15 s spacing of the old stinger), then
#                          the held D5 with the F#4 harmony, D3 -> D2 bass and
#                          the noise crash on the held note; then E5 F#5 A5
#          bar 1  Bb | C   the fanfare answer over the borrowed bVI/bVII
#                          (F5 over Bb is the dark twist), timpani-like kick
#                          and a rising snare roll into
#          bar 2  Asus4 | A  THE TURNAROUND (identical to loop bar 11)
#   LOOP   bars 0-3   D  Bm  G  A      "dawn" phrase, lead starts on D5
#          bars 4-7   D  F#m Bb A      answer up to A5, dark Bb -> A fall
#          bars 8-11  Em Gm  D  Asus4|A  minor iv, release to D, turnaround
# The loop's last bar resolves into its first (A -> D) across the seam.
#
# SEAM RULE (why intro -> loop and loop -> loop sound the same)
# The intro is rendered WITHOUT wrap-around and the loop WITH wrap-around.
# The last bar of both is built by the SAME function
# (_add_victory_turnaround), and no other event crosses its segment end, so
# the tail the intro truncates at its end is exactly the tail the loop folds
# onto its own first samples. Entering the loop from the intro and repeating
# it from its end are therefore the same signal (tests/audio/victory_music.gd
# checks the crossing events and the final samples).
#
# ROLES (all RetroSynth; no samples, no quoted melodies)
#   lead      25% pulse (fanfare louder; loop restrained) + dotted echo,
#             triangle octave doubling from bar 4 (loop only)
#   harmony   12.5% pulse thirds under the fanfare (intro only)
#   pad       quiet 50% pulse chord tones, one swell per half bar
#   strum     staggered 25% pulse chord "guitar" on beats 2 and 4
#   bass      triangle "boom" on beats 1 and 3 (root, then the fifth below)
#   drums     soft kick 1+3, rim 2+4, quiet shaker, tom pickup every 4th bar
#   undertone low toll (bars 6 and 9), long low-passed wind every four bars
# Normalized ONCE over intro + loop to VICTORY_PEAK, so the loop keeps its
# lower level relative to the fanfare (restrained enough to read the stats).
# ---------------------------------------------------------------------------
const VICTORY_CUE := &"victory_results"
const VICTORY_STEP_FRAMES := 3300
const VICTORY_STEP_SECONDS := 3300.0 / 22050.0
const VICTORY_INTRO_BARS := 3
const VICTORY_LOOP_BARS := 12
const VICTORY_INTRO_FRAMES := VICTORY_INTRO_BARS * 16 * VICTORY_STEP_FRAMES
const VICTORY_LOOP_FRAMES := VICTORY_LOOP_BARS * 16 * VICTORY_STEP_FRAMES
const VICTORY_PEAK := 0.5
# Chord name -> [bass root, four chord tones (octave 3-4)].
const VICTORY_CHORDS := {
	&"D": [38, [50, 54, 57, 62]],
	&"Bm": [35, [50, 54, 59, 62]],
	&"G": [43, [50, 55, 59, 62]],
	&"A": [45, [49, 52, 57, 61]],
	&"Asus4": [45, [50, 52, 57, 62]],
	&"F#m": [42, [49, 54, 57, 61]],
	&"Bb": [46, [50, 53, 58, 62]],
	&"C": [48, [52, 55, 60, 64]],
	&"Em": [40, [52, 55, 59, 64]],
	&"Gm": [43, [50, 55, 58, 62]],
}
# Two chords per bar (first half, second half) for loop bars 0-10; bar 11 is
# the shared turnaround (Asus4 | A).
const VICTORY_LOOP_PROGRESSION := [
	[&"D", &"D"], [&"Bm", &"Bm"], [&"G", &"G"], [&"A", &"A"],
	[&"D", &"D"], [&"F#m", &"F#m"], [&"Bb", &"Bb"], [&"A", &"A"],
	[&"Em", &"Em"], [&"Gm", &"Gm"], [&"D", &"D"],
]
const VICTORY_INTRO_PROGRESSION := [[&"D", &"D"], [&"Bb", &"C"]]
const VICTORY_TURNAROUND_CHORDS := [&"Asus4", &"A"]
# [start step, length in steps, MIDI note]; intro steps from intro bar 0.
# The first four notes are the victory stinger's motif (D4 F#4 A4 -> D5).
const VICTORY_FANFARE_LEAD := [
	[0, 1, 62], [1, 1, 66], [2, 1, 69], [3, 5, 74], [8, 2, 76], [10, 2, 78], [12, 4, 81],
	[16, 6, 77], [22, 2, 74], [24, 4, 76], [28, 4, 79],
]
const VICTORY_FANFARE_HARMONY := [
	[3, 5, 66], [8, 2, 67], [10, 2, 69], [12, 4, 74],
	[16, 6, 74], [22, 2, 70], [24, 4, 72], [28, 4, 76],
]
# Loop lead for bars 0-10 (absolute loop steps 0-175).
const VICTORY_LOOP_LEAD := [
	[0, 6, 74], [6, 2, 73], [8, 4, 69], [12, 4, 66],
	[16, 6, 71], [22, 2, 73], [24, 8, 74],
	[32, 4, 76], [36, 4, 74], [40, 6, 71], [46, 2, 69],
	[48, 6, 73], [54, 2, 71], [56, 8, 69],
	[64, 4, 74], [68, 4, 78], [72, 8, 81],
	[80, 6, 78], [86, 2, 76], [88, 8, 73],
	[96, 6, 77], [102, 2, 74], [104, 8, 70],
	[112, 8, 69], [120, 4, 73], [124, 4, 76],
	[128, 6, 79], [134, 2, 78], [136, 8, 76],
	[144, 6, 74], [150, 2, 77], [152, 8, 74],
	[160, 4, 78], [164, 4, 76], [168, 8, 74],
]
# The turnaround lead (steps from the turnaround bar): E5 D5 over Asus4, the
# leading tone C#5 over A, resolving to the loop's opening D5.
const VICTORY_TURNAROUND_LEAD := [[0, 4, 76], [4, 4, 74], [8, 8, 73]]
# Loop bars with the low toll (Bb and Gm), and with the wind wash.
const VICTORY_TOLL_BARS := [6, 9]
const VICTORY_WASH_BARS := [0, 4, 8]
# Strum stagger between chord tones, in whole samples (about 12 ms).
const VICTORY_STRUM_STAGGER_FRAMES := 265


# FILE-BACKED EFFECTS: an original synthesized sample stored as a WAV played through the SAME
# voice pool and playback fields as every synthesized entry (group, limits,
# priority, gameplay cut). "path" names the imported asset; GameAudio loads it
# once in _ready() instead of rendering layers. Kept apart from SFX so every
# synth-only helper (render_sfx, has_sfx and the recipe audits) is unchanged.
# A sample that is not imported yet is skipped with a warning (play_sfx then
# reports an unknown id, exactly like a missing synth entry).
const FILE_SFX := {
	# The Necropolis procession warning (scripts/director/
	# necropolis_horde_controller.gd): one toll per warning, never per Walker.
	&"procession_bell": {
		"path": "res://assets/audio/sfx/procession_bell.wav",
		"volume_db": -8.0, "group": &"procession_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
	},
}


static func has_sfx(id: StringName) -> bool:
	return SFX.has(id)


static func has_file_sfx(id: StringName) -> bool:
	return FILE_SFX.has(id)


static func get_sfx_spec(id: StringName) -> Dictionary:
	if SFX.has(id):
		return SFX[id]
	return FILE_SFX.get(id, {})


static func render_sfx(id: StringName) -> PackedFloat32Array:
	# Mix all layers of one effect into a buffer just long enough for the
	# latest-ending layer, then normalize and fade the edges.
	var spec: Dictionary = SFX[id]
	var layers: Array = spec["layers"]
	var length := 0.0
	for layer in layers:
		length = maxf(length, Synth.layer_end_time(layer))
	var buffer := Synth.new_buffer(length + 0.01)
	for layer in layers:
		buffer = Synth.add_layer(buffer, layer, false)
	buffer = Synth.normalize(buffer, SFX_PEAK)
	return Synth.fade_edges(buffer, 0.002)


static func has_music(cue: StringName) -> bool:
	return MUSIC_CUES.has(cue)


static func render_music(cue: StringName) -> PackedFloat32Array:
	# Runs on a WorkerThreadPool thread: pure computation only.
	if cue == &"title":
		return _render_title_theme()
	if cue == COMBAT_CUE:
		var buffer := mix_layers(build_combat_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(buffer, COMBAT_PEAK)
	if cue == GAME_OVER_CUE:
		var game_over := mix_layers(build_game_over_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(game_over, GAME_OVER_PEAK)
	if cue == BOSS_CUE:
		var boss := mix_layers(build_boss_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(boss, BOSS_PEAK)
	if cue == CISTERN_CUE:
		var cistern := mix_layers(build_cistern_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(cistern, CISTERN_PEAK)
	if cue == SAINT_CUE:
		var saint := mix_layers(build_saint_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(saint, SAINT_PEAK)
	if cue == VICTORY_CUE:
		return render_victory()
	if cue == NECROPOLIS_CUE or cue == GRAVEKEEPER_CUE:
		var keeper := cue == GRAVEKEEPER_CUE
		var scored := mix_layers(NecropolisScores.layers(keeper), get_music_loop_frames(cue), true)
		return Synth.normalize(scored, GRAVEKEEPER_PEAK if keeper else NECROPOLIS_PEAK)
	return PackedFloat32Array()


static func get_music_loop_begin(cue: StringName) -> int:
	# First sample frame of the repeating part. 0 for every cue that loops
	# from its first sample; the victory theme plays its intro once first.
	if cue == VICTORY_CUE:
		return VICTORY_INTRO_FRAMES
	return 0


static func get_music_total_frames(cue: StringName) -> int:
	# Rendered length in sample frames: the one-shot intro (if any) plus the
	# loop body. Equals get_music_loop_frames() for every intro-less cue.
	return get_music_loop_begin(cue) + get_music_loop_frames(cue)


static func get_music_loop_frames(cue: StringName) -> int:
	# Exact length of the REPEATING part in sample frames (0 for unknown
	# cues); see get_music_loop_begin()/get_music_total_frames() for a cue
	# with an intro. The arena loop
	# is counted in whole steps instead of seconds: 57.6 s is not exact in
	# binary floating point, and ceil(57.6 * 22050) could add a stray sample
	# that would shift the beat by one sample on every repeat.
	if cue == &"title":
		return roundi(TITLE_BARS * 16 * (60.0 / TITLE_BPM / 4.0) * Synth.SAMPLE_RATE)
	if cue == COMBAT_CUE:
		return COMBAT_BARS * 16 * COMBAT_STEP_FRAMES
	if cue == GAME_OVER_CUE:
		return GAME_OVER_BARS * 16 * GAME_OVER_STEP_FRAMES
	if cue == BOSS_CUE:
		return BOSS_BARS * 16 * BOSS_STEP_FRAMES
	if cue == CISTERN_CUE:
		return CISTERN_BARS * 16 * CISTERN_STEP_FRAMES
	if cue == SAINT_CUE:
		return SAINT_BARS * 16 * SAINT_STEP_FRAMES
	if cue == VICTORY_CUE:
		return VICTORY_LOOP_FRAMES
	if cue == NECROPOLIS_CUE or cue == GRAVEKEEPER_CUE:
		return NecropolisScores.loop_frames(cue == GRAVEKEEPER_CUE)
	return 0


static func mix_layers(layers: Array, frames: int, wrap_around: bool) -> PackedFloat32Array:
	# Sum layer dictionaries into a zeroed buffer of exactly `frames` samples.
	# wrap_around = true folds tails past the end back onto the start, which
	# makes a seamless loop (see retro_synth.gd). The validation scripts also
	# call this with wrap_around = false to build an "unrolled" reference.
	var buffer := PackedFloat32Array()
	buffer.resize(maxi(1, frames))
	buffer.fill(0.0)
	for layer in layers:
		buffer = Synth.add_layer(buffer, layer, wrap_around)
	return buffer


static func combat_step_time(step: float) -> float:
	# Seconds at which a step starts. add_layer() truncates at * rate to an
	# integer sample, and 0.1 s is not exact in binary, so 3 * 0.1 * 22050
	# might come out as 6614.9999 and land one sample early. A quarter-sample
	# bias makes the truncation always hit the intended sample exactly.
	return (step * COMBAT_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_combat_layers() -> Array:
	# Converts the section data above into RetroSynth layer dictionaries
	# (roughly two thousand short notes). Kept separate from rendering so validation
	# can inspect the event list and rebuild the loop without wrap-around.
	var layers: Array = []
	var bar := 0
	for section in COMBAT_SECTIONS:
		var chords: Array = section["chords"]
		_add_combat_lead(layers, section, bar * 16)
		for index in range(chords.size()):
			var chord: Array = COMBAT_CHORDS[chords[index]]
			var bar_step := (bar + index) * 16
			_add_combat_bass(layers, section, chord, bar_step)
			_add_combat_arp(layers, section, chord, bar_step)
			if bool(section["counter"]):
				_add_combat_counter(layers, chord, bar_step)
			_add_combat_drums(layers, section, index, chords.size(), bar_step)
		bar += chords.size()
	return layers


static func _add_combat_lead(layers: Array, section: Dictionary, first_step: int) -> void:
	var duty: float = section["lead_duty"]
	var volume: float = section["lead_vol"]
	var echo_level: float = section["echo"]
	for phrase in section["lead"]:
		for note in phrase:
			var start: int = first_step + int(note[0])
			var steps: int = int(note[1])
			# 90% gate: a short gap between notes keeps fast runs articulate.
			var lead := {
				"wave": "pulse", "duty": duty, "note": note[2], "at": combat_step_time(start),
				"len": steps * COMBAT_STEP_SECONDS * 0.9, "vol": volume, "attack": 0.004, "release": 0.04,
			}
			if steps >= 4:
				# Vibrato only on held notes, slightly faster than the title's.
				lead["vib_rate"] = 6.0
				lead["vib_depth"] = 0.007
			layers.append(lead)
			if echo_level > 0.0:
				# Dotted-eighth echo (3 steps), hollow 50% duty like the title.
				var echo := lead.duplicate()
				echo["at"] = combat_step_time(start + 3)
				echo["vol"] = volume * echo_level
				echo["duty"] = 0.5
				layers.append(echo)
			if bool(section["harmony"]):
				# Parallel diatonic thirds: thin and quiet so the lead stays on top.
				var third := lead.duplicate()
				third["note"] = _diatonic_below(int(note[2]), 2)
				third["duty"] = 0.125
				third["vol"] = volume * 0.45
				layers.append(third)


static func _diatonic_below(note: int, scale_steps: int) -> int:
	# Walk down the E Phrygian scale: two scale steps below E is C, below
	# F is D, and so on. Chromatic notes (G#) simply take the next lower
	# white keys, which still gives a consonant third.
	var result := note
	var moved := 0
	while moved < scale_steps:
		result -= 1
		if COMBAT_SCALE.has(posmod(result, 12)):
			moved += 1
	return result


static func _add_combat_bass(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var root: int = chord[0]
	var pattern: Array = COMBAT_BASS_GALLOP if section["bass"] == "gallop" else COMBAT_BASS_OCTAVES
	for hit in pattern:
		var note: int = root + int(hit[2])
		var at := combat_step_time(bar_step + int(hit[0]))
		var length: float = int(hit[1]) * COMBAT_STEP_SECONDS * 0.85
		# Triangle bass, detached (85% gate) so the gallop rhythm is audible.
		layers.append({
			"wave": "triangle", "note": note, "at": at, "len": length,
			"vol": 0.3, "attack": 0.003, "release": 0.02,
		})
		if bool(section["bass_grit"]):
			# SURGE only: a faint 50% pulse an octave up adds buzz without
			# adding low-end weight that would mask the shotgun's thump.
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": note + 12, "at": at, "len": length,
				"vol": 0.04, "attack": 0.003, "release": 0.02,
			})


static func _add_combat_arp(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var rate: int = section["arp"]
	if rate <= 0:
		return
	var tones: Array = chord[1]
	var shift: int = section["arp_shift"]
	# Steps between notes: 2 for eighths, 1 for sixteenths.
	var spacing: int = int(16.0 / float(rate))
	for index in range(rate):
		# Thin 12.5% pulse blips that decay quickly: rhythm and harmony
		# without covering the lead's register.
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": int(tones[COMBAT_ARP[index % 8]]) + shift,
			"at": combat_step_time(bar_step + index * spacing),
			"len": spacing * COMBAT_STEP_SECONDS * 0.85, "vol": 0.06, "decay": 6.0, "release": 0.03,
		})


static func _add_combat_counter(layers: Array, chord: Array, bar_step: int) -> void:
	# THEME II only: two soft half notes per bar from the chord's third and
	# fifth, an octave up (for example G4 then B4 over Em).
	var tones: Array = chord[1]
	for half in range(2):
		layers.append({
			"wave": "pulse", "duty": 0.5, "note": int(tones[1 + half]) + 12,
			"at": combat_step_time(bar_step + half * 8), "len": 8 * COMBAT_STEP_SECONDS * 0.95,
			"vol": 0.05, "attack": 0.03, "release": 0.08, "vib_rate": 5.0, "vib_depth": 0.006,
		})


static func _add_combat_drums(layers: Array, section: Dictionary, bar_index: int, bar_count: int, bar_step: int) -> void:
	# Default "drive" groove: kick on 1, the "and" of 2 and 3; snare on 2 and
	# 4; closed hats on every eighth, accented on the off-beats.
	var kicks: Array = [0, 6, 8]
	var snares: Array = [4, 12]
	var hats: Array = [0, 2, 4, 6, 8, 10, 12, 14]
	match section["drums"]:
		"intro":
			# Sparse start: no snare for the first two bars of the loop.
			kicks = [0, 8]
			hats = [2, 6, 10, 14]
			if bar_index < 2:
				snares = []
		"halftime":
			# First half of the MIRAGE: snare on beat 3 only feels half as
			# fast while the octave bass keeps the eighths moving.
			if bar_index < 4:
				kicks = [0, 10]
				snares = [8]
		"surge":
			kicks = [0, 6, 8, 10]
			hats = range(16)

	# Section fills: the last bar adds rising sixteenth snares. The MIRAGE
	# ends with a full two-beat roll that launches the SURGE.
	var fill: Array = []
	if bar_index == bar_count - 1:
		fill = [13, 14, 15]
		if section["drums"] == "halftime":
			fill = [8, 9, 10, 11, 12, 13, 14, 15]

	for kick in kicks:
		# Short triangle "thump": 80 ms, so it never smears the shotgun.
		layers.append({
			"wave": "triangle", "f0": 170.0, "f1": 48.0, "at": combat_step_time(bar_step + int(kick)),
			"len": 0.08, "vol": 0.45, "decay": 20.0, "attack": 0.001, "release": 0.015,
		})
	for snare in snares:
		if fill.has(snare):
			continue
		_add_combat_snare(layers, bar_step + int(snare), 1.0)
	for position in range(fill.size()):
		# Fill volume climbs from 40% to 100% of a normal snare.
		var gain := lerpf(0.4, 1.0, float(position + 1) / float(fill.size()))
		_add_combat_snare(layers, bar_step + int(fill[position]), gain)
	for hat in hats:
		var off_beat: bool = int(hat) % 4 == 2
		var level := 0.055 if off_beat else (0.035 if int(hat) % 2 == 0 else 0.025)
		layers.append({
			"wave": "noise", "short": true, "f0": 14000.0, "at": combat_step_time(bar_step + int(hat)),
			"len": 0.03, "vol": level, "decay": 80.0, "attack": 0.001,
		})
	if bar_index == 0 and bool(section["crash"]):
		# Soft long-noise crash marks each new section.
		layers.append({
			"wave": "noise", "f0": 11000.0, "at": combat_step_time(bar_step), "len": 0.6,
			"vol": 0.07, "decay": 5.0, "attack": 0.002, "release": 0.2, "seed": 0x3C21,
		})


static func _add_combat_snare(layers: Array, step: int, gain: float) -> void:
	# Noise burst plus a short triangle "body", like the title's snare.
	var at := combat_step_time(step)
	layers.append({
		"wave": "noise", "f0": 9000.0, "at": at, "len": 0.12, "vol": 0.18 * gain,
		"decay": 24.0, "attack": 0.001,
	})
	layers.append({
		"wave": "triangle", "f0": 230.0, "f1": 160.0, "at": at, "len": 0.05,
		"vol": 0.14 * gain, "attack": 0.001,
	})


static func _render_title_theme() -> PackedFloat32Array:
	var step := 60.0 / TITLE_BPM / 4.0
	var buffer := Synth.new_buffer(TITLE_BARS * 16 * step)

	# Lead melody plus a quiet dotted-eighth echo (3 steps later). wrap_around
	# lets the echo of the last notes continue at the start of the loop.
	for note in TITLE_LEAD:
		var start: float = float(note[0]) * step
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": note[2], "at": start,
			"len": steps * step * 0.92, "vol": 0.2, "attack": 0.004, "release": 0.05,
		}
		if steps >= 4:
			# Gentle vibrato only on held notes, like a hand-tuned chip track.
			lead["vib_rate"] = 5.5
			lead["vib_depth"] = 0.006
		buffer = Synth.add_layer(buffer, lead, true)
		var echo := lead.duplicate()
		echo["at"] = start + 3.0 * step
		echo["vol"] = 0.06
		echo["duty"] = 0.5
		buffer = Synth.add_layer(buffer, echo, true)

	for bar in range(TITLE_BARS):
		var bar_start := float(bar * 16) * step
		var chord: Array = TITLE_CHORDS[bar]
		var root: int = TITLE_BASS[bar]
		for eighth in range(8):
			var at := bar_start + float(eighth * 2) * step
			# Arpeggio: thin pulse, short decaying blips.
			buffer = Synth.add_layer(buffer, {
				"wave": "pulse", "duty": 0.125, "note": chord[ARP_PATTERN[eighth]], "at": at,
				"len": 0.18, "vol": 0.07, "decay": 5.0, "release": 0.04,
			}, true)
			# Bass: triangle eighth notes, slightly detached.
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "note": root + int(BASS_PATTERN[eighth]), "at": at,
				"len": 0.22, "vol": 0.34, "attack": 0.005, "release": 0.03,
			}, true)

		# Drums. Kick on beats 1 and 3 (plus a pickup in bars 4 and 8),
		# snare on 2 and 4, closed hats on the off-beats.
		var kicks := [0, 8]
		if bar == 3 or bar == 7:
			kicks = [0, 6, 8]
		for kick in kicks:
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "f0": 160.0, "f1": 50.0, "at": bar_start + float(kick) * step,
				"len": 0.1, "vol": 0.5, "decay": 18.0, "attack": 0.001, "release": 0.02,
			}, true)
		for snare in [4, 12]:
			var snare_at := bar_start + float(snare) * step
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "f0": 9000.0, "at": snare_at, "len": 0.13, "vol": 0.22,
				"decay": 22.0, "attack": 0.001,
			}, true)
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "f0": 240.0, "f1": 170.0, "at": snare_at, "len": 0.05,
				"vol": 0.18, "attack": 0.001,
			}, true)
		for hat in [2, 6, 10, 14]:
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "short": true, "f0": 14000.0, "at": bar_start + float(hat) * step,
				"len": 0.035, "vol": 0.07, "decay": 70.0, "attack": 0.001,
			}, true)
		if bar >= 4:
			# Second half: an extra open hat on the last off-beat adds drive.
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "f0": 12000.0, "at": bar_start + 15.0 * step, "len": 0.1,
				"vol": 0.05, "decay": 20.0, "attack": 0.001,
			}, true)

	return Synth.normalize(buffer, MUSIC_PEAK)


static func game_over_step_time(step: float) -> float:
	# Seconds at which a game-over step starts, with the same quarter-sample
	# bias as combat_step_time() so truncation lands exactly on the grid.
	return (step * GAME_OVER_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_game_over_layers() -> Array:
	# Converts the GAME OVER data above into RetroSynth layers (about 170
	# notes). Kept separate from rendering, like build_combat_layers(), so the
	# validation script can inspect the events and build an unrolled render.
	var layers: Array = []
	var step_seconds := GAME_OVER_STEP_SECONDS

	# Lament lead plus a hollow dotted-eighth echo. Slow, wide vibrato on every
	# held note makes the pulse "waver" like a voice failing in the heat.
	for note in GAME_OVER_LEAD:
		var start: int = int(note[0])
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": note[2], "at": game_over_step_time(start),
			"len": steps * step_seconds * 0.92, "vol": 0.16, "attack": 0.02, "release": 0.12,
		}
		if steps >= 4:
			lead["vib_rate"] = 4.5
			lead["vib_depth"] = 0.012
		layers.append(lead)
		var echo := lead.duplicate()
		echo["at"] = game_over_step_time(start + 3)
		echo["vol"] = 0.16 * 0.35
		echo["duty"] = 0.5
		layers.append(echo)

	for bar in range(GAME_OVER_BARS):
		var chord: Array = GAME_OVER_CHORDS[GAME_OVER_PROGRESSION[bar]]
		var root: int = chord[0]
		var bar_step := bar * 16

		# Bass: two triangle half notes. The final bar walks E -> G#, the
		# leading tone into bar 1's A.
		for half in range(2):
			var bass_note := root
			if bar == GAME_OVER_BARS - 1 and half == 1:
				bass_note = root + 4
			layers.append({
				"wave": "triangle", "note": bass_note, "at": game_over_step_time(bar_step + half * 8),
				"len": 8 * step_seconds * 0.9, "vol": 0.32, "attack": 0.01, "release": 0.1,
			})

		# Organ pad: each chord tone swells in and out across the bar.
		for tone in chord[1]:
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": int(tone), "at": game_over_step_time(bar_step),
				"len": 16 * step_seconds * 0.98, "vol": 0.032, "attack": 0.4, "release": 0.6,
				"vib_rate": 3.2, "vib_depth": 0.004,
			})

		# Heartbeat: "lub-dub" twice per bar, quickening to four in the last
		# two bars as the dread builds towards the loop point.
		var beats: Array = [0, 2, 8, 10]
		if bar >= GAME_OVER_BARS - 2:
			beats = [0, 2, 4, 6, 8, 10, 12, 14]
		for index in range(beats.size()):
			var lub: bool = index % 2 == 0
			layers.append({
				"wave": "triangle", "f0": 120.0 if lub else 100.0, "f1": 42.0,
				"at": game_over_step_time(bar_step + int(beats[index])), "len": 0.13,
				"vol": 0.42 if lub else 0.28, "decay": 16.0, "attack": 0.002, "release": 0.03,
			})

		# Bells: a thin high ping on the root, answered by its tritone.
		for bell in [[4, 36], [12, 42]]:
			layers.append({
				"wave": "pulse", "duty": 0.125, "note": root + int(bell[1]),
				"at": game_over_step_time(bar_step + int(bell[0])), "len": 1.0,
				"vol": 0.045, "decay": 3.5, "attack": 0.002, "release": 0.2,
			})

	# Funeral toll on bars 1 and 5: a deep triangle with a faint pulse
	# overtone, both decaying slowly.
	for bar in [0, 4]:
		var toll_root: int = int(GAME_OVER_CHORDS[GAME_OVER_PROGRESSION[bar]][0]) - 12
		var toll_at := game_over_step_time(bar * 16)
		layers.append({
			"wave": "triangle", "note": toll_root, "at": toll_at, "len": 2.4,
			"vol": 0.3, "decay": 1.2, "attack": 0.004, "release": 0.3,
		})
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": toll_root + 24, "at": toll_at, "len": 2.4,
			"vol": 0.08, "decay": 1.6, "attack": 0.004, "release": 0.3,
		})

	# Desert wind: four overlapping low-passed noise swells (6 s each, every
	# 5.33 s). The cutoff alternately rises and falls, so the bed breathes.
	# wrap_around folds the last swell's tail onto the loop start.
	for index in range(4):
		var rising: bool = index % 2 == 0
		layers.append({
			"wave": "noise", "f0": 22050.0, "lp0": 350.0 if rising else 1500.0, "lp1": 1500.0 if rising else 350.0,
			"at": game_over_step_time(index * 32), "len": 36 * step_seconds, "vol": 0.09,
			"attack": 1.6, "release": 2.2, "seed": 0x1F00 + index * 0x0123,
		})
	return layers


# ------------------------------------------------------------ boss theme --

static func boss_step_time(step: float) -> float:
	# Seconds at which a boss-theme step starts, with the same quarter-sample
	# bias as combat_step_time() so truncation lands exactly on the grid.
	return (step * BOSS_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_boss_layers() -> Array:
	# Converts the BOSS THEME data above into RetroSynth layer dictionaries
	# (about two thousand short notes). Kept separate from rendering, like
	# build_combat_layers(), so validation can inspect the event list and
	# build an unrolled (non-wrapped) reference render of the loop.
	var layers: Array = []
	var bar := 0
	for section in BOSS_SECTIONS:
		var chords: Array = section["chords"]
		_add_boss_lead(layers, section, bar * 16)
		for index in range(chords.size()):
			var chord: Array = BOSS_CHORDS[chords[index]]
			var bar_step := (bar + index) * 16
			_add_boss_bass(layers, section, chord, bar_step)
			_add_boss_arp(layers, section, chord, bar_step)
			if bool(section["pad"]):
				_add_boss_pad(layers, chord, bar_step)
			_add_boss_drums(layers, section, index, chords.size(), bar_step)
		bar += chords.size()
	return layers


static func _add_boss_lead(layers: Array, section: Dictionary, first_step: int) -> void:
	var duty: float = section["lead_duty"]
	var volume: float = section["lead_vol"]
	var echo_level: float = section["echo"]
	for phrase in section["lead"]:
		for note in phrase:
			var start: int = first_step + int(note[0])
			var steps: int = int(note[1])
			# 88% gate: the fast ornaments stay articulate at 175 BPM.
			var lead := {
				"wave": "pulse", "duty": duty, "note": note[2], "at": boss_step_time(start),
				"len": steps * BOSS_STEP_SECONDS * 0.88, "vol": volume, "attack": 0.003, "release": 0.03,
			}
			if note.size() > 3:
				# Siren wail: glide to the 4th entry over the whole note.
				lead["note_to"] = note[3]
			if steps >= 4:
				# A fast, slightly wide vibrato on held notes: a nervous wail.
				lead["vib_rate"] = 7.5
				lead["vib_depth"] = 0.01
			layers.append(lead)
			if echo_level > 0.0:
				# Dotted-eighth echo (3 steps), hollow 50% duty.
				var echo := lead.duplicate()
				echo["at"] = boss_step_time(start + 3)
				echo["vol"] = volume * echo_level
				echo["duty"] = 0.5
				layers.append(echo)
			if bool(section["harmony"]):
				# Diatonic third below in B Phrygian dominant, thin and quiet.
				var third := lead.duplicate()
				third["note"] = _boss_diatonic_below(int(note[2]), 2)
				if note.size() > 3:
					third["note_to"] = _boss_diatonic_below(int(note[3]), 2)
				third["duty"] = 0.125
				third["vol"] = volume * 0.45
				layers.append(third)


static func _boss_diatonic_below(note: int, scale_steps: int) -> int:
	# Walk down the B Phrygian dominant scale (see BOSS_SCALE). Bounded: the
	# scale has a member in every three semitones, so at most 6 steps per
	# scale step are needed.
	var result := note
	var moved := 0
	var guard := 0
	while moved < scale_steps and guard < 24:
		guard += 1
		result -= 1
		if BOSS_SCALE.has(posmod(result, 12)):
			moved += 1
	return result


static func _add_boss_bass(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var root: int = chord[0]
	var grit: bool = section["grit"]
	if section["bass"] == "pedal":
		# BREAK: two held notes per bar under the half-time slams.
		for half in range(2):
			var at := boss_step_time(bar_step + half * 8)
			var length := 8 * BOSS_STEP_SECONDS * 0.92
			layers.append({
				"wave": "triangle", "note": root, "at": at, "len": length,
				"vol": 0.34, "attack": 0.004, "release": 0.06,
			})
			if grit:
				layers.append({
					"wave": "pulse", "duty": 0.5, "note": root + 12, "at": at, "len": length,
					"vol": 0.035, "attack": 0.004, "release": 0.06, "vib_rate": 5.0, "vib_depth": 0.01,
				})
		return
	for step in range(16):
		var note: int = root + int(BOSS_OSTINATO[step])
		var at := boss_step_time(bar_step + step)
		# Detached sixteenths (80% gate) so the hammering is audible.
		layers.append({
			"wave": "triangle", "note": note, "at": at, "len": BOSS_STEP_SECONDS * 0.8,
			"vol": 0.28, "attack": 0.002, "release": 0.012,
		})
		if grit and step % 2 == 0:
			# A faint buzzing octave on the eighths adds bite without weight.
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": note + 12, "at": at, "len": BOSS_STEP_SECONDS * 0.8,
				"vol": 0.035, "attack": 0.002, "release": 0.012,
			})


static func _add_boss_arp(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var rate: int = section["arp"]
	if rate <= 0:
		return
	var tones: Array = chord[1]
	var spacing: int = int(16.0 / float(rate))
	for index in range(rate):
		# Thin 12.5% blips an octave above the chord tones, quick decay.
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": int(tones[COMBAT_ARP[index % 8]]) + 12,
			"at": boss_step_time(bar_step + index * spacing),
			"len": spacing * BOSS_STEP_SECONDS * 0.85, "vol": 0.045, "decay": 7.0, "release": 0.02,
		})


static func _add_boss_pad(layers: Array, chord: Array, bar_step: int) -> void:
	# BREAK only: three soft 50% pulse chord tones held for the whole bar.
	var tones: Array = chord[1]
	for index in range(3):
		layers.append({
			"wave": "pulse", "duty": 0.5, "note": int(tones[index]), "at": boss_step_time(bar_step),
			"len": 16 * BOSS_STEP_SECONDS * 0.97, "vol": 0.03, "attack": 0.15, "release": 0.3,
			"vib_rate": 4.0, "vib_depth": 0.005,
		})


static func _add_boss_drums(layers: Array, section: Dictionary, bar_index: int, bar_count: int, bar_step: int) -> void:
	# Grooves per section (steps within the bar, 16 per bar):
	#   war      kick 1 and 3, a low-tom war pattern and two high-tom answers
	#   drive    galloping kick (1, a, 3, a), snare 2 and 4, eighth hats
	#   drive16  drive + sixteenth hats + a metallic "anvil" tick
	#   slam     half-time: kick + low tom + crash on 1 and 3 only
	#   surge    double-time eighth kicks, snare 2 and 4, sixteenth hats
	var kicks: Array = [0, 3, 8, 11]
	var snares: Array = [4, 12]
	var hats: Array = [0, 2, 4, 6, 8, 10, 12, 14]
	var low_toms: Array = []
	var high_toms: Array = []
	var anvils: Array = []
	var slams: Array = []
	match section["drums"]:
		"war":
			kicks = [0, 8]
			snares = []
			low_toms = [0, 3, 6, 11, 14]
			high_toms = [10, 13]
			hats = [] if bar_index < 2 else [2, 6, 10, 14]
		"drive16":
			hats = range(16)
			anvils = [6, 14]
		"slam":
			kicks = []
			snares = []
			hats = [4, 12]
			slams = [0, 8]
		"surge":
			kicks = [0, 2, 4, 6, 8, 10, 12, 14]
			hats = range(16)
	# Fills: the last bar of each section adds rising snares; the BREAK ends
	# with a full one-bar sixteenth roll that launches the SURGE.
	var fill: Array = []
	if bar_index == bar_count - 1:
		fill = [12, 13, 14, 15]
		if section["drums"] == "slam":
			fill = range(16)
	for kick in kicks:
		# Short triangle thump (90 ms), never smearing the shotgun.
		layers.append({
			"wave": "triangle", "f0": 155.0, "f1": 45.0, "at": boss_step_time(bar_step + int(kick)),
			"len": 0.09, "vol": 0.45, "decay": 20.0, "attack": 0.001, "release": 0.015,
		})
	for slam in slams:
		# A heavy hit: kick, low tom and a short crash together.
		var at := boss_step_time(bar_step + int(slam))
		layers.append({
			"wave": "triangle", "f0": 150.0, "f1": 38.0, "at": at, "len": 0.16,
			"vol": 0.55, "decay": 12.0, "attack": 0.001, "release": 0.03,
		})
		layers.append({
			"wave": "noise", "f0": 11000.0, "at": at, "len": 0.45, "vol": 0.1,
			"decay": 7.0, "attack": 0.002, "release": 0.15, "seed": 0x2A61,
		})
		low_toms.append(int(slam))
	for tom in low_toms:
		layers.append({
			"wave": "triangle", "f0": 190.0, "f1": 85.0, "at": boss_step_time(bar_step + int(tom)),
			"len": 0.14, "vol": 0.32, "decay": 14.0, "attack": 0.001, "release": 0.03,
		})
	for tom in high_toms:
		layers.append({
			"wave": "triangle", "f0": 260.0, "f1": 135.0, "at": boss_step_time(bar_step + int(tom)),
			"len": 0.11, "vol": 0.26, "decay": 16.0, "attack": 0.001, "release": 0.025,
		})
	for snare in snares:
		if fill.has(snare):
			continue
		_add_boss_snare(layers, bar_step + int(snare), 1.0)
	for position in range(fill.size()):
		var gain := lerpf(0.35, 1.0, float(position + 1) / float(fill.size()))
		_add_boss_snare(layers, bar_step + int(fill[position]), gain)
	for hat in hats:
		var off_beat: bool = int(hat) % 4 == 2
		var level := 0.05 if off_beat else (0.032 if int(hat) % 2 == 0 else 0.022)
		layers.append({
			"wave": "noise", "short": true, "f0": 14000.0, "at": boss_step_time(bar_step + int(hat)),
			"len": 0.03, "vol": level, "decay": 80.0, "attack": 0.001,
		})
	for anvil in anvils:
		# A short metallic tick (short-mode noise + a thin high pulse).
		var anvil_at := boss_step_time(bar_step + int(anvil))
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": 84, "at": anvil_at, "len": 0.05,
			"vol": 0.035, "decay": 40.0, "attack": 0.001, "release": 0.01,
		})
	if bar_index == 0 and bool(section["crash"]):
		layers.append({
			"wave": "noise", "f0": 11000.0, "at": boss_step_time(bar_step), "len": 0.6,
			"vol": 0.07, "decay": 5.0, "attack": 0.002, "release": 0.2, "seed": 0x3C21,
		})


static func _add_boss_snare(layers: Array, step: int, gain: float) -> void:
	# Noise burst plus a short triangle body, a little drier than the combat
	# snare so the faster tempo stays clean.
	var at := boss_step_time(step)
	layers.append({
		"wave": "noise", "f0": 9000.0, "at": at, "len": 0.1, "vol": 0.17 * gain,
		"decay": 28.0, "attack": 0.001,
	})
	layers.append({
		"wave": "triangle", "f0": 240.0, "f1": 165.0, "at": at, "len": 0.045,
		"vol": 0.13 * gain, "attack": 0.001,
	})


# --------------------------------------------------------- cistern theme --

static func cistern_step_time(step: float) -> float:
	# Same quarter-sample bias as combat_step_time() (exact grid placement).
	return (step * CISTERN_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_cistern_layers() -> Array:
	# Converts the CISTERN THEME data into RetroSynth layers (a few hundred
	# notes). Pure computation: safe on a WorkerThreadPool thread, and kept
	# separate from rendering like the other loops so validation can inspect
	# the event list (loop length, note range, no events past the end).
	var layers: Array = []
	for bar in range(CISTERN_BARS):
		var chord: Array = CISTERN_CHORDS[CISTERN_PROGRESSION[bar]]
		var bar_step := bar * 16
		var root: int = chord[0]
		var tones: Array = chord[1]
		# Held triangle bass: root, then root again an octave up on beat 3.
		for half in range(2):
			layers.append({
				"wave": "triangle", "note": root + 12 * half, "at": cistern_step_time(bar_step + half * 8),
				"len": 8 * CISTERN_STEP_SECONDS * 0.95, "vol": 0.3, "attack": 0.02, "release": 0.12,
			})
		# Quiet 50% pulse pad (three chord tones, slow swell).
		for index in range(3):
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": int(tones[index + 1]), "at": cistern_step_time(bar_step),
				"len": 16 * CISTERN_STEP_SECONDS * 0.97, "vol": 0.022, "attack": 0.4, "release": 0.5,
				"vib_rate": 3.5, "vib_depth": 0.004,
			})
		# Dripping arpeggio on the eighths with a dotted (3-step) echo.
		for index in range(8):
			var tone: int = int(tones[ARP_PATTERN[index]]) + 12
			var arp := {
				"wave": "pulse", "duty": 0.125, "note": tone, "at": cistern_step_time(bar_step + index * 2),
				"len": 2 * CISTERN_STEP_SECONDS * 0.8, "vol": 0.04, "decay": 6.0, "release": 0.02,
			}
			layers.append(arp)
			var echo := arp.duplicate()
			# Keep event starts within the loop; only their release tails wrap.
			echo["at"] = cistern_step_time(posmod(bar_step + index * 2 + 3, CISTERN_BARS * 16))
			echo["vol"] = 0.016
			layers.append(echo)
		# Soft kick on beats 1 and the "and" of 3, a rim tick on beat 3,
		# quiet quarter hats.
		for kick in [0, 10]:
			layers.append({
				"wave": "triangle", "f0": 140.0, "f1": 45.0, "at": cistern_step_time(bar_step + int(kick)),
				"len": 0.1, "vol": 0.35, "decay": 16.0, "attack": 0.001, "release": 0.02,
			})
		layers.append({
			"wave": "noise", "short": true, "f0": 7000.0, "at": cistern_step_time(bar_step + 8),
			"len": 0.05, "vol": 0.06, "decay": 50.0, "attack": 0.001,
		})
		for hat in [2, 6, 10, 14]:
			layers.append({
				"wave": "noise", "short": true, "f0": 14000.0, "at": cistern_step_time(bar_step + int(hat)),
				"len": 0.025, "vol": 0.018, "decay": 90.0, "attack": 0.001,
			})
		if bar % 4 == 0:
			# A slow, dark water wash every four bars (wraps across the loop).
			layers.append({
				"wave": "noise", "f0": 22050.0, "lp0": 700.0, "lp1": 350.0, "at": cistern_step_time(bar_step),
				"len": 64 * CISTERN_STEP_SECONDS * 0.9, "vol": 0.03, "attack": 2.0, "release": 2.5,
				"seed": 0x2C1A + bar,
			})
	# Lead with a long echo ("the vault answers").
	for half in range(2):
		var phrase: Array = CISTERN_LEAD_A if half == 0 else CISTERN_LEAD_B
		for note in phrase:
			var start: int = half * 128 + int(note[0])
			var steps: int = int(note[1])
			var lead := {
				"wave": "pulse", "duty": 0.25, "note": note[2], "at": cistern_step_time(start),
				"len": steps * CISTERN_STEP_SECONDS * 0.9, "vol": 0.11, "attack": 0.01, "release": 0.08,
			}
			if steps >= 4:
				lead["vib_rate"] = 5.0
				lead["vib_depth"] = 0.007
			layers.append(lead)
			var echo := lead.duplicate()
			echo["at"] = cistern_step_time(posmod(start + 3, CISTERN_BARS * 16))
			echo["vol"] = 0.04
			echo["duty"] = 0.5
			layers.append(echo)
	# High water drops: a quick downward glide.
	for index in range(CISTERN_DROPS.size()):
		var drop_note: int = CISTERN_DROP_NOTES[index]
		layers.append({
			"wave": "triangle", "note": drop_note, "note_to": drop_note - 7,
			"at": cistern_step_time(int(CISTERN_DROPS[index])), "len": 0.07, "vol": 0.06,
			"attack": 0.001, "release": 0.03,
		})
	return layers


# ------------------------------------------------- optional boss theme --

static func saint_step_time(step: float) -> float:
	# Same quarter-sample bias as combat_step_time() (exact grid placement).
	return (step * SAINT_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_saint_layers() -> Array:
	# Converts the "Mirage Litany" data into RetroSynth layers (roughly five
	# hundred notes). Pure computation: safe on a WorkerThreadPool thread.
	# Every event STARTS inside the loop (echo starts wrap with posmod); only
	# release tails run past the end and are folded back by wrap_around.
	var layers: Array = []
	var loop_steps := SAINT_BARS * 16
	for bar in range(SAINT_BARS):
		var chord: Array = SAINT_CHORDS[SAINT_PROGRESSION[bar]]
		var bar_step := bar * 16
		var root: int = chord[0]
		var tones: Array = chord[1]
		# Triangle bass on beats 1 and 3, a short pickup on the last eighth.
		for hit in [[0, 7, 0], [8, 5, 0], [14, 2, 12]]:
			layers.append({
				"wave": "triangle", "note": root + int(hit[2]), "at": saint_step_time(bar_step + int(hit[0])),
				"len": int(hit[1]) * SAINT_STEP_SECONDS * 0.92, "vol": 0.3, "attack": 0.01, "release": 0.08,
			})
		# Hollow organ pad: three chord tones on two slightly detuned pulses.
		for index in range(3):
			var tone: int = int(tones[index + 1])
			for detune in [0.0, 0.08]:
				layers.append({
					"wave": "pulse", "duty": 0.5, "note": float(tone) + float(detune),
					"at": saint_step_time(bar_step), "len": 16 * SAINT_STEP_SECONDS * 0.97,
					"vol": 0.016, "attack": 0.3, "release": 0.4, "vib_rate": 4.0, "vib_depth": 0.003,
				})
		# The mirrored bell arpeggio on the eighths (see SAINT_MIRROR_ARP).
		for index in range(8):
			layers.append({
				"wave": "pulse", "duty": 0.125, "note": int(tones[SAINT_MIRROR_ARP[index]]) + 24,
				"at": saint_step_time(bar_step + index * 2), "len": 2 * SAINT_STEP_SECONDS * 0.7,
				"vol": 0.03, "decay": 7.0, "release": 0.02,
			})
		# Processional percussion: low tom strokes, a rim tick on 2 and 4 and
		# quiet off-beat shakers; a short tom fill closes every fourth bar.
		var toms := [0, 6, 8]
		if bar % 4 == 3:
			toms = [0, 6, 8, 12, 14]
		for tom in toms:
			layers.append({
				"wave": "triangle", "f0": 160.0, "f1": 62.0, "at": saint_step_time(bar_step + int(tom)),
				"len": 0.14, "vol": 0.32, "decay": 12.0, "attack": 0.001, "release": 0.03,
			})
		for rim in [4, 12]:
			layers.append({
				"wave": "noise", "short": true, "f0": 6500.0, "at": saint_step_time(bar_step + int(rim)),
				"len": 0.045, "vol": 0.07, "decay": 55.0, "attack": 0.001,
			})
		for shaker in [2, 6, 10, 14]:
			layers.append({
				"wave": "noise", "f0": 15000.0, "at": saint_step_time(bar_step + int(shaker)),
				"len": 0.03, "vol": 0.02, "decay": 80.0, "attack": 0.001,
			})
		if bar % 4 == 0:
			# A slow water wash every four bars (its tail wraps across the loop).
			layers.append({
				"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 400.0, "at": saint_step_time(bar_step),
				"len": 64 * SAINT_STEP_SECONDS * 0.85, "vol": 0.025, "attack": 1.5, "release": 2.0,
				"seed": 0x3D5E + bar,
			})
	# The chant: pulse lead, a triangle an octave below, and a short echo
	# three steps later (the "reflection" of every phrase note).
	for phrase_index in range(SAINT_PHRASES.size()):
		var phrase: Array = SAINT_PHRASES[phrase_index]
		for note in phrase:
			var start: int = phrase_index * 64 + int(note[0])
			var steps: int = int(note[1])
			var lead := {
				"wave": "pulse", "duty": 0.25, "note": note[2], "at": saint_step_time(start),
				"len": steps * SAINT_STEP_SECONDS * 0.9, "vol": 0.1, "attack": 0.02, "release": 0.08,
			}
			if steps >= 4:
				lead["vib_rate"] = 5.5
				lead["vib_depth"] = 0.008
			layers.append(lead)
			layers.append({
				"wave": "triangle", "note": int(note[2]) - 12, "at": saint_step_time(start),
				"len": steps * SAINT_STEP_SECONDS * 0.9, "vol": 0.08, "attack": 0.02, "release": 0.08,
			})
			var echo := lead.duplicate()
			echo["at"] = saint_step_time(posmod(start + 3, loop_steps))
			echo["vol"] = 0.035
			echo["duty"] = 0.5
			layers.append(echo)
	return layers


# ------------------------------------------------ victory results theme --

static func victory_step_time(step: float, extra_frames: int = 0) -> float:
	# Same quarter-sample bias as combat_step_time(). extra_frames shifts a
	# layer by WHOLE samples (the strum stagger), so the intro and the loop
	# place the shared turnaround on exactly the same relative samples.
	return (step * VICTORY_STEP_FRAMES + float(extra_frames) + 0.25) / Synth.SAMPLE_RATE


static func render_victory() -> PackedFloat32Array:
	# Runs on a WorkerThreadPool thread: pure computation only. The intro is
	# mixed WITHOUT wrap-around (the turnaround tail past its end is dropped;
	# see SEAM RULE), the loop WITH it. ONE gain for both keeps the loop's
	# lower level and the intro -> loop junction intact.
	var intro := mix_layers(build_victory_intro_layers(), VICTORY_INTRO_FRAMES, false)
	var body := mix_layers(build_victory_loop_layers(), VICTORY_LOOP_FRAMES, true)
	intro.append_array(body)
	return Synth.normalize(intro, VICTORY_PEAK)


static func build_victory_intro_layers() -> Array:
	# The 3-bar intro (steps 0-47): the victory motif fanfare over D, the
	# answer over Bb | C, then the shared turnaround (see VICTORY RESULTS
	# THEME). Pure computation; the validation suite inspects the events.
	var layers: Array = []
	for bar in range(VICTORY_INTRO_PROGRESSION.size()):
		var halves: Array = VICTORY_INTRO_PROGRESSION[bar]
		for half in range(2):
			_add_victory_pad(layers, VICTORY_CHORDS[halves[half]], bar * 16 + half * 8, 0.03)
	# Bass: the stinger's D3 pickup under the three quick notes, the held D2
	# under the long D5, then Bb2 and C3 (bVI, bVII) climbing to the A.
	for bass in [[0, 3, 50, 0.32, 0.03], [3, 13, 38, 0.45, 0.3], [16, 8, 46, 0.42, 0.08], [24, 8, 48, 0.42, 0.08]]:
		layers.append({
			"wave": "triangle", "note": int(bass[2]), "at": victory_step_time(int(bass[0])),
			"len": int(bass[1]) * VICTORY_STEP_SECONDS * 0.94, "vol": float(bass[3]),
			"attack": 0.004, "release": float(bass[4]),
		})
	# The stinger's noise crash on the held D5, and soft timpani-like kicks.
	layers.append({
		"wave": "noise", "f0": 9000.0, "at": victory_step_time(3), "len": 0.25, "vol": 0.2,
		"decay": 14.0, "attack": 0.001,
	})
	for kick in [3, 16, 24]:
		layers.append({
			"wave": "triangle", "f0": 150.0, "f1": 50.0, "at": victory_step_time(int(kick)),
			"len": 0.14, "vol": 0.32, "decay": 12.0, "attack": 0.001, "release": 0.03,
		})
	# A rising snare roll through the second half of bar 1 into the turnaround.
	for index in range(8):
		layers.append({
			"wave": "noise", "f0": 9000.0, "at": victory_step_time(24 + index), "len": 0.08,
			"vol": 0.03 + 0.012 * index, "decay": 30.0, "attack": 0.001, "seed": 0x5E01 + index,
		})
	# The fanfare lead (motif first) and its 12.5% pulse harmony. No echo:
	# the fanfare stays crisp; the loop gets the echo.
	for note in VICTORY_FANFARE_LEAD:
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": int(note[2]), "at": victory_step_time(int(note[0])),
			"len": steps * VICTORY_STEP_SECONDS * 0.93, "vol": 0.2, "attack": 0.004,
			"release": 0.25 if steps >= 4 else 0.04,
		}
		if steps >= 4:
			lead["vib_rate"] = 5.5
			lead["vib_depth"] = 0.008
		layers.append(lead)
	for note in VICTORY_FANFARE_HARMONY:
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": int(note[2]), "at": victory_step_time(int(note[0])),
			"len": int(note[1]) * VICTORY_STEP_SECONDS * 0.93, "vol": 0.1, "attack": 0.004, "release": 0.12,
		})
	# Bar 2: the turnaround (identical to loop bar 11) and a soft landing
	# that has died away long before the intro ends.
	var turnaround_step: int = VICTORY_INTRO_PROGRESSION.size() * 16
	_add_victory_turnaround(layers, turnaround_step, 0)
	layers.append({
		"wave": "triangle", "f0": 150.0, "f1": 50.0, "at": victory_step_time(turnaround_step), "len": 0.14,
		"vol": 0.22, "decay": 12.0, "attack": 0.001, "release": 0.03,
	})
	layers.append({
		"wave": "noise", "f0": 9000.0, "at": victory_step_time(turnaround_step), "len": 0.3, "vol": 0.07,
		"decay": 12.0, "attack": 0.001, "seed": 0x5E20,
	})
	return layers


static func build_victory_loop_layers() -> Array:
	# The 12-bar loop (steps 0-191), quieter than the fanfare. Every event
	# STARTS inside the loop (echo starts wrap with posmod); only the shared
	# turnaround's lead echo runs past the end and is folded back by
	# wrap_around (see SEAM RULE).
	var layers: Array = []
	var loop_steps := VICTORY_LOOP_BARS * 16
	for bar in range(VICTORY_LOOP_PROGRESSION.size()):
		var halves: Array = VICTORY_LOOP_PROGRESSION[bar]
		_add_victory_accompaniment(layers, bar * 16, StringName(halves[0]), StringName(halves[1]), bar % 4 == 3)
	# Restrained lead with echo; the triangle doubling joins at bar 4.
	_add_victory_lead(layers, VICTORY_LOOP_LEAD, 0, loop_steps, 64)
	_add_victory_turnaround(layers, (VICTORY_LOOP_BARS - 1) * 16, loop_steps)
	# The dark undertone: a low distant toll under Bb (bar 6) and Gm (bar 9).
	for bar in VICTORY_TOLL_BARS:
		var halves: Array = VICTORY_LOOP_PROGRESSION[int(bar)]
		var toll_root: int = int(VICTORY_CHORDS[halves[0]][0]) - 12
		var toll_at := victory_step_time(int(bar) * 16)
		layers.append({
			"wave": "triangle", "note": toll_root, "at": toll_at, "len": 2.0,
			"vol": 0.14, "decay": 1.3, "attack": 0.004, "release": 0.3,
		})
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": toll_root + 24, "at": toll_at, "len": 2.0,
			"vol": 0.03, "decay": 1.8, "attack": 0.004, "release": 0.3,
		})
	# Desert wind: three long washes, alternately rising and falling. Each
	# ends before the next starts and the last ends inside bar 11.
	for index in range(VICTORY_WASH_BARS.size()):
		var rising: bool = index % 2 == 0
		layers.append({
			"wave": "noise", "f0": 22050.0, "lp0": 300.0 if rising else 900.0, "lp1": 900.0 if rising else 300.0,
			"at": victory_step_time(int(VICTORY_WASH_BARS[index]) * 16), "len": 64 * VICTORY_STEP_SECONDS * 0.85,
			"vol": 0.022, "attack": 1.8, "release": 2.2, "seed": 0x7D00 + index * 0x0131,
		})
	return layers


static func _add_victory_turnaround(layers: Array, bar_step: int, wrap_steps: int) -> void:
	# THE shared last bar of the intro and of the loop (Asus4 | A, E5 D5 C#5).
	# Both callers build it here, so the events that cross the segment end
	# are identical relative to it (see SEAM RULE).
	_add_victory_accompaniment(layers, bar_step, StringName(VICTORY_TURNAROUND_CHORDS[0]),
		StringName(VICTORY_TURNAROUND_CHORDS[1]), true)
	_add_victory_lead(layers, VICTORY_TURNAROUND_LEAD, bar_step, wrap_steps, 0)


static func _add_victory_accompaniment(layers: Array, bar_step: int, first: StringName, second: StringName,
		fill: bool) -> void:
	# One loop-level bar: "boom" bass on beats 1 and 3, a pad swell and a
	# strum per half bar, soft kick/rim/shaker and (fill) a tom pickup.
	for half in range(2):
		var chord_name: StringName = first if half == 0 else second
		var chord: Array = VICTORY_CHORDS[chord_name]
		var half_step := bar_step + half * 8
		# Root on beat 1; on beat 3 the fifth below, unless the chord changes.
		var bass_note: int = int(chord[0])
		if half == 1 and second == first:
			bass_note -= 5
		layers.append({
			"wave": "triangle", "note": bass_note, "at": victory_step_time(half_step),
			"len": 6 * VICTORY_STEP_SECONDS * 0.92, "vol": 0.26, "attack": 0.005, "release": 0.06,
		})
		_add_victory_pad(layers, chord, half_step, 0.018)
		_add_victory_strum(layers, chord, half_step + 4)
	for kick in [0, 8]:
		layers.append({
			"wave": "triangle", "f0": 130.0, "f1": 45.0, "at": victory_step_time(bar_step + int(kick)),
			"len": 0.1, "vol": 0.2, "decay": 16.0, "attack": 0.001, "release": 0.02,
		})
	for rim in [4, 12]:
		layers.append({
			"wave": "noise", "short": true, "f0": 7000.0, "at": victory_step_time(bar_step + int(rim)),
			"len": 0.04, "vol": 0.035, "decay": 60.0, "attack": 0.001,
		})
	for shaker in [2, 6, 10, 14]:
		layers.append({
			"wave": "noise", "f0": 15000.0, "at": victory_step_time(bar_step + int(shaker)),
			"len": 0.03, "vol": 0.014, "decay": 80.0, "attack": 0.001,
		})
	if fill:
		for index in range(2):
			layers.append({
				"wave": "triangle", "f0": 180.0, "f1": 90.0, "at": victory_step_time(bar_step + 12 + index * 2),
				"len": 0.12, "vol": 0.1 + 0.03 * index, "decay": 14.0, "attack": 0.001, "release": 0.03,
			})


static func _add_victory_pad(layers: Array, chord: Array, step: int, volume: float) -> void:
	# Three upper chord tones on quiet 50% pulses, one swell per half bar.
	var tones: Array = chord[1]
	for index in range(3):
		layers.append({
			"wave": "pulse", "duty": 0.5, "note": int(tones[index + 1]), "at": victory_step_time(step),
			"len": 8 * VICTORY_STEP_SECONDS * 0.97, "vol": volume, "attack": 0.2, "release": 0.3,
			"vib_rate": 3.5, "vib_depth": 0.003,
		})


static func _add_victory_strum(layers: Array, chord: Array, step: int) -> void:
	# A down-strum: the four chord tones about 12 ms apart (whole samples),
	# short decaying 25% pulses like a muted guitar.
	var tones: Array = chord[1]
	for index in range(tones.size()):
		layers.append({
			"wave": "pulse", "duty": 0.25, "note": int(tones[index]),
			"at": victory_step_time(step, index * VICTORY_STRUM_STAGGER_FRAMES),
			"len": 0.32, "vol": 0.03, "decay": 7.0, "attack": 0.002, "release": 0.05,
		})


static func _add_victory_lead(layers: Array, notes: Array, offset_step: int, wrap_steps: int,
		double_from_step: int) -> void:
	# Loop-level lead: 25% pulse with vibrato on held notes, a 50% pulse echo
	# three steps later (start wrapped by posmod when wrap_steps > 0, so no
	# event STARTS past the loop end) and, from double_from_step on, a
	# triangle an octave below.
	for note in notes:
		var start: int = offset_step + int(note[0])
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": int(note[2]), "at": victory_step_time(start),
			"len": steps * VICTORY_STEP_SECONDS * 0.9, "vol": 0.1, "attack": 0.02, "release": 0.08,
		}
		if steps >= 4:
			lead["vib_rate"] = 5.0
			lead["vib_depth"] = 0.007
		layers.append(lead)
		var echo := lead.duplicate()
		var echo_step := start + 3
		if wrap_steps > 0:
			echo_step = posmod(echo_step, wrap_steps)
		echo["at"] = victory_step_time(echo_step)
		echo["vol"] = 0.035
		echo["duty"] = 0.5
		layers.append(echo)
		if int(note[0]) >= double_from_step:
			layers.append({
				"wave": "triangle", "note": int(note[2]) - 12, "at": victory_step_time(start),
				"len": steps * VICTORY_STEP_SECONDS * 0.9, "vol": 0.045, "attack": 0.02, "release": 0.08,
			})
