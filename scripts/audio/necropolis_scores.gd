extends RefCounted

# Two original 24-bar loops for RetroSynth. The fourth, flat second and
# descending minor third of the grave bell recur in the keeper's quick answer.
# Pitches are MIDI numbers. Time is counted in sixteenths at 22050 Hz.
const BARS := 24
const WALK_STEP := 3675
const BOSS_STEP := 2250
const HARMONY := [
	[38, 50, 57, 65, 69], [39, 51, 58, 63, 67], [34, 50, 58, 62, 65], [33, 49, 57, 61, 64],
	[38, 53, 57, 62, 65], [36, 51, 55, 60, 67], [31, 50, 55, 58, 62], [33, 52, 57, 61, 67],
]
const ROUTE := [0, 1, 0, 3, 4, 6, 2, 7, 6, 5, 4, 4, 2, 1, 6, 3, 0, 1, 2, 7, 4, 5, 1, 3]
const BELL := [
	[74, 81, 77, 76], [75, 74, 70, 67], [70, 74, 77, 74], [73, 76, 70, 69],
	[77, 76, 74, 69], [72, 75, 79, 75], [67, 74, 70, 69], [69, 73, 76, 73],
]


static func loop_frames(boss: bool) -> int:
	return BARS * 16 * (BOSS_STEP if boss else WALK_STEP)


static func _tone(score: Array, unit: float, tick: int, pitch: int, length: float, gain: float, duty: float = 0.0, decay: float = 1.5) -> void:
	score.append({
		"at": posmod(tick, 16 * BARS) * unit, "note": pitch, "len": length * unit,
		"wave": "triangle" if duty == 0.0 else "pulse", "duty": maxf(duty, 0.05),
		"attack": 0.008 if decay > 1.0 else 0.045, "release": minf(0.14, length * unit * 0.45),
		"decay": decay, "vol": gain,
	})


static func layers(boss: bool) -> Array:
	var score: Array = []
	var unit := float(BOSS_STEP if boss else WALK_STEP) / 22050.0
	for bar in range(BARS):
		var cue: int = ROUTE[bar]
		var chord: Array = HARMONY[cue]
		var voice: Array = BELL[cue]
		var first := bar * 16
		var bridge := bar >= 8 and bar < 16
		var final_phrase := bar >= 16
		# A dark pedal below an open fifth. The middle phrase drops the pulse.
		for index in [1, 3, 4]:
			_tone(score, unit, first, chord[index], 16.8, 0.023 if boss else 0.014, 0.5, 0.38)
		for beat: int in ([0, 3, 6, 8, 11, 14] if boss else [0, 8, 14]):
			var octave := 12 if (beat == 6 or beat == 14) else 0
			_tone(score, unit, first + beat, int(chord[0]) + octave, 2.8 if boss else 5.2, 0.29, 0.0, 2.2)
		# A single struck voice plus an attenuated echo across the bar line.
		for i in range(4):
			var tick := first + int([0, 6, 9, 12][i])
			var note: int = voice[i]
			if bridge:
				note = int(voice[3 - i]) - 12
			if not boss and i == 2 and bar % 2 == 0:
				continue
			_tone(score, unit, tick, note, 5.1, 0.15, 0.0, 3.8)
			_tone(score, unit, tick, note + 12, 1.7, 0.038, 0.25, 8.0)
			_tone(score, unit, tick + 3, note, 3.5, 0.045, 0.0, 4.0)
			if boss and (i % 2 == 0 or final_phrase):
				_tone(score, unit, tick + 2, note - 12, 1.4, 0.068, 0.25, 5.0)
		if boss or final_phrase or bridge:
			for i in range(8):
				if not boss and i % 2 == 0:
					continue
				var degree: int = [1, 2, 3, 2, 4, 3, 1, 2][i]
				_tone(score, unit, first + 2 * i, int(chord[degree]) + 12, 1.45, 0.030, 0.125, 6.0)
		for hit: int in ([0, 3, 8, 10, 14] if boss else [0, 10]):
			if bridge and not boss and bar % 2 == 1:
				continue
			score.append({"wave":"triangle", "f0":157.0, "f1":43.0, "at":(first + hit) * unit,
				"len":0.16, "attack":0.003, "release":0.04, "decay":14.0, "vol":0.36})
		for hit: int in ([2, 4, 7, 10, 12, 15] if boss else [4, 12]):
			var accent := hit == 4 or hit == 12
			score.append({"wave":"noise", "seed":17 + first + hit, "f0":5300.0, "f1":1200.0,
				"at":(first + hit) * unit, "len":0.16 if accent else 0.055, "attack":0.003,
				"release":0.02, "vol":0.104 if boss and accent else 0.045, "decay":19.0})
			if boss and accent:
				_tone(score, unit, first + hit, 51, 1.25, 0.12, 0.0, 21.0)
	return score
