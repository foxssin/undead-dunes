extends "res://scripts/challenges/identity_encounter_modal.gd"

# ---------------------------------------------------------------------------
# SoulAltarModal: the ENCOUNTER-state card of the Necropolis Soul Altar. It
# is the identity encounter's modal (the same narrow callables, the paused
# card with keyboard, mouse and controller focus, Back = Leave, result
# cancellation) with the altar's own opening chime.
# ---------------------------------------------------------------------------

const OPEN_SOUND := &"oasis_reward_open"


func open_modal() -> void:
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_sfx(OPEN_SOUND)
	present()
