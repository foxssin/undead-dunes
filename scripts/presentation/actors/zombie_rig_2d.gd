@tool
extends Node2D
## Skeletal rig (Skeleton2D + Bone2D + layered Sprite2D parts) for the desert zombie combinations.
##
## Each variant owns six parts on its sheet row (head, torso, upper arm, forearm, thigh, shin);
## the limb parts are reused for the far side with a shadow tint. The editable costume resources contain
## trimmed image regions and joint pivots for the
## supplied sheets. The feet pivot sits at (0, 0) and every pose keeps the art inside ART_LIMITS.
##
## pose(clip, phase) is a pure function of (runner, variant, clip, phase), so a baker can call
## set_process(false) and sample it directly. Clips: &"idle", &"move", &"attack"; phase 0..1 loops.

@export var runner: bool = false:
	set(value):
		runner = value
		_mark_dirty()
## Swap heads only within the matching body pair (0/1 or 2/3).
@export var alternate_head := false:
	set(value):
		alternate_head = value
		_mark_dirty()
@export_range(0, 3) var variant: int = 0:
	set(value):
		variant = value
		_mark_dirty()
## Preview only (ignored while processing is off): empty cycles idle -> move -> attack.
@export var preview_clip: StringName = &""
@export var preview_speed: float = 1.0

const Parts := preload("res://scripts/presentation/actors/zombie_parts.gd")
@export var walker_parts: Parts = preload("res://assets/sprites/zombies/walker.tres")
@export var runner_parts: Parts = preload("res://assets/sprites/zombies/runner.tres")
@export var cutout: ShaderMaterial = preload("res://assets/sprites/zombies/cutout.tres")
## Reflect the limb pose before export. The head has eight independent views.
@export var western_pose := false:
	set(value):
		western_pose = value
		_mark_dirty()
@export_enum("South", "South East", "East", "North East", "North") var direction := 2:
	set(value):
		direction = clampi(value, 0, 4)
		_mark_dirty()
@export var walker_angles: Texture2D = preload("res://assets/sprites/zombies/walker_angles.png")
@export var runner_angles: Texture2D = preload("res://assets/sprites/zombies/runner_angles.png")

enum { HEAD, TORSO, UPPER, FORE, THIGH, SHIN }

## Per part: [height in rig px, top joint (fraction of height), bottom joint (fraction)].
const LAYOUT := [
	[32.0, 0.0, 0.97],   # head, hung from the neck bottom
	[50.0, 0.0, 0.97],   # torso, stands on the belt
	[30.0, 0.08, 0.92],  # sleeve + upper arm: shoulder -> elbow
	[34.0, 0.06, 0.94],  # forearm: elbow -> claw
	[36.0, 0.07, 0.93],  # thigh: hip -> knee
	[36.0, 0.06, 1.0],   # shin: knee -> sole
]
const UPPER_LEN := 30.0 * 0.84
const FORE_LEN := 34.0 * 0.88
const THIGH_LEN := 36.0 * 0.86
const SHIN_LEN := 36.0 * 0.94
const COLLAR_Y := 42.0      # pelvis -> neck socket
const BELT_DROP := 3.0      # torso hangs below the pelvis to cover the hip joints
const NECK_TUCK := 3.0      # neck reaches into the collar
const FAR_TINT := Color(0.55, 0.52, 0.6)
const FOOT_CLEAR := 1.5
const ART_LIMITS := Rect2(-91.5, -171.5, 183.0, 170.0)
const PREVIEW_ORDER := [[&"idle", 2], [&"move", 4], [&"attack", 2], [&"move_attack", 2]]


var _dirty := true
var _clock := 0.0
var _skeleton: Skeleton2D
var _hip: Bone2D
var _torso: Bone2D
var _head: Bone2D
var _arms: Array[Bone2D] = []
var _fores: Array[Bone2D] = []
var _thighs: Array[Bone2D] = []
var _shins: Array[Bone2D] = []
var _sprites: Array[Sprite2D] = []
var _feet: Array[Sprite2D] = []


func _ready() -> void:
	_clock = 0.37 * variant + (0.2 if runner else 0.0)
	pose(&"idle", 0.0)


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	_clock += delta * preview_speed
	if preview_clip != &"":
		var d := _clip_seconds(preview_clip)
		pose(preview_clip, fposmod(_clock, d) / d)
		return
	var total := 0.0
	for entry: Array in PREVIEW_ORDER:
		total += _clip_seconds(entry[0]) * float(entry[1])
	var t := fposmod(_clock, total)
	for entry: Array in PREVIEW_ORDER:
		var d := _clip_seconds(entry[0])
		var span := d * float(entry[1])
		if t < span or entry == PREVIEW_ORDER.back():
			pose(entry[0], fposmod(t, d) / d)
			return
		t -= span


## Poses the rig for clip (&"idle", &"move", &"attack") at normalized phase 0..1.
func pose(clip: StringName, phase: float) -> void:
	if _dirty or not is_instance_valid(_skeleton):
		_build()
	var p := clampf(phase, 0.0, 1.0)
	var k: Dictionary
	match clip:
		&"move":
			k = _move(p * TAU)
		&"attack":
			k = _attack(p)
		&"move_attack":
			# Preserve the gait and planted soles under the attack pose.
			k = _attack(p)
			var gait := _move(p * TAU)
			for key in ["thigh0", "thigh1", "knee0", "knee1", "air"]:
				k[key] = gait[key]
		_:
			k = _idle(p * TAU)
	_apply(k)


## Bounds of all part rectangles in rig space for the current pose.
func get_art_rect() -> Rect2:
	if _dirty or not is_instance_valid(_skeleton):
		_build()
	return _art_rect(_sprites)


func _clip_seconds(clip: StringName) -> float:
	match clip:
		&"move":
			return 0.5 if runner else 1.3
		&"attack", &"move_attack":
			return 0.9 if runner else 1.4
	return 1.6 if runner else 2.6


func _mark_dirty() -> void:
	_dirty = true
	if Engine.is_editor_hint() and is_node_ready():
		pose(&"idle", 0.0)


# --- clips -----------------------------------------------------------------------------------
# Angles: lean/head > 0 tip forward; arm/thigh are world swing (0 = hanging, + = forward);
# fore is elbow flex (+ = hand forward/up); knee > 0 bends the shin back.

func _idle(t: float) -> Dictionary:
	if runner:
		var tw := pow(absf(sin(t * 2.0)), 8.0) * signf(sin(t * 2.0))
		return _legs({
			"lean": 0.5 + 0.05 * sin(t * 2.0),
			"head": -0.28 + 0.04 * sin(t * 2.0 + 0.6) + 0.22 * tw,
			"arm0": 0.75 + 0.08 * sin(t * 2.0), "fore0": 0.75,
			"arm1": 0.45 + 0.08 * sin(t * 2.0 + 1.0), "fore1": 0.85,
		}, 0.9, 0.5, 50.0 + 1.2 * sin(t * 2.0))
	return _legs({
		"lean": 0.16 + 0.04 * sin(t),
		"head": 0.42 + 0.22 * sin(t) + 0.08 * sin(t * 3.0),
		"arm0": 0.25 + 0.1 * sin(t + 0.8), "fore0": 0.2 + 0.06 * sin(t + 1.4),
		"arm1": 0.1 + 0.08 * sin(t + 1.6), "fore1": 0.15,
	}, 0.28, 0.1, 63.0 + 0.8 * sin(t))


func _move(t: float) -> Dictionary:
	var s := sin(t)
	var c := cos(t)
	if runner:
		# Low sprint: deep lean, long strides, heels kicked high, pumping claws, flight phase.
		return {
			"lean": 0.72 + 0.05 * sin(t * 2.0),
			"head": -0.42 + 0.07 * sin(t * 2.0 + 0.5),
			"arm0": 0.2 - 0.95 * s, "fore0": 1.0 + 0.45 * maxf(0.0, -s),
			"arm1": 0.2 + 0.95 * s, "fore1": 1.0 + 0.45 * maxf(0.0, s),
			"thigh0": 0.35 + 0.8 * s, "knee0": 0.5 + 1.15 * maxf(0.0, c),
			"thigh1": 0.35 - 0.8 * s, "knee1": 0.5 + 1.15 * maxf(0.0, -c),
			"air": 4.0 * maxf(0.0, sin(t * 2.0 - 0.6)), "hip_x": 0.0,
		}
	# Shuffle: short near step, stiff dragged far leg, one arm groping forward, lolling head.
	return {
		"lean": 0.24 + 0.04 * sin(t * 2.0) + 0.04 * sin(t + 0.5),
		"head": 0.34 + 0.18 * sin(t - 0.9) + 0.06 * sin(t * 2.0),
		"arm0": 1.1 + 0.12 * sin(t + 1.2), "fore0": 0.3 + 0.1 * sin(t + 0.4),
		"arm1": 0.15 + 0.22 * sin(t + 2.2), "fore1": 0.1 + 0.08 * sin(t + 2.6),
		"thigh0": 0.06 + 0.32 * s, "knee0": 0.12 + 0.5 * maxf(0.0, c),
		"thigh1": 0.02 - 0.16 * s, "knee1": 0.06 + 0.1 * maxf(0.0, -c),
		"air": 0.0, "hip_x": 0.0,
	}


func _attack(p: float) -> Dictionary:
	var base := _idle(0.0)
	var wind_end := 0.36 if runner else 0.5
	var hit_end := wind_end + 0.12
	var w := 0.0
	var s := 0.0
	if p < wind_end:
		w = smoothstep(0.0, 1.0, p / wind_end)
	elif p < hit_end:
		var u := (p - wind_end) / (hit_end - wind_end)
		s = 1.0 - (1.0 - u) * (1.0 - u)
		w = 1.0 - s
	else:
		s = 1.0 - smoothstep(hit_end + 0.08, 1.0, p)
	var wind: Dictionary
	var hit: Dictionary
	if runner:
		wind = _legs({"lean": 0.28, "head": -0.4, "arm0": 2.6, "fore0": 1.0,
				"arm1": -0.6, "fore1": 0.8}, 0.95, 0.2, 46.0)
		hit = _legs({"lean": 0.85, "head": -0.5, "arm0": 1.35, "fore0": 0.02,
				"arm1": 0.9, "fore1": 0.35, "hip_x": 5.0}, 1.0, -0.5, 48.0)
	else:
		wind = _legs({"lean": -0.2, "head": -0.22 + 0.05 * sin(p * TAU * 7.0), "arm0": 2.5,
				"fore0": 0.9, "arm1": 1.6, "fore1": 0.7}, 0.2, -0.1, 62.0)
		hit = _legs({"lean": 0.5, "head": 0.32, "arm0": 1.5, "fore0": 0.05,
				"arm1": 1.15, "fore1": 0.3, "hip_x": 4.0}, 0.5, -0.25, 60.0)
	var out := {}
	for key: String in base:
		var b: float = base[key]
		out[key] = b + (float(wind.get(key, b)) - b) * w + (float(hit.get(key, b)) - b) * s
	return out


## Adds planted legs: thigh swings a0/a1 with knees solved so the hip sits h above the soles.
func _legs(d: Dictionary, a0: float, a1: float, h: float) -> Dictionary:
	d["thigh0"] = a0
	d["knee0"] = _knee(a0, h)
	d["thigh1"] = a1
	d["knee1"] = _knee(a1, h)
	if not d.has("air"):
		d["air"] = 0.0
	if not d.has("hip_x"):
		d["hip_x"] = 0.0
	return d


static func _knee(a: float, h: float) -> float:
	return maxf(0.0, a + acos(clampf((h - THIGH_LEN * cos(a)) / SHIN_LEN, -1.0, 1.0)))


func _apply(k: Dictionary) -> void:
	_skeleton.scale = Vector2.ONE
	var side := sin(direction * PI * 0.25)
	var depth := cos(direction * PI * 0.25)
	var lean: float = k["lean"] * side
	_hip.position = Vector2(float(k["hip_x"]), -THIGH_LEN - SHIN_LEN)
	_torso.rotation = lean
	_head.rotation = k["head"] * side
	if direction != 2:
		_torso.scale.y = 1.0 - absf(depth) * float(k["lean"]) * 0.17
		_head.position.y = -COLLAR_Y + depth * 4.0
	for i in 2:
		var sign_x := -1.0 if i == 0 else 1.0
		var reach := float(k["arm%d" % i])
		var stride := float(k["thigh%d" % i])
		var arm_turn := reach * side + sign_x * 0.23 * absf(depth)
		_arms[i].rotation = -arm_turn - lean
		_fores[i].rotation = -float(k["fore%d" % i]) * side
		_thighs[i].rotation = -stride * side + sign_x * depth * 0.04
		_shins[i].rotation = float(k["knee%d" % i]) * side
		if direction != 2:
			# Foreshorten reaching arms and offset the planted feet by stride.
			_arms[i].scale.y = 1.0 - absf(depth) * (0.23 + 0.38 * absf(sin(reach)))
			_arms[i].position.y = -COLLAR_Y + 5.0 + depth * 8.0 * sin(reach)
			_thighs[i].position.y = -2.0 + depth * 12.0 * sin(stride)
			_shins[i].scale.y = 1.0 - absf(depth) * 0.22 * absf(sin(float(k["knee%d" % i])))
	# Plant the lowest boot on the ground (minus any flight), then keep the art in its box.
	_hip.position.y += -FOOT_CLEAR - float(k["air"]) - _art_rect(_feet).end.y
	var art := _art_rect(_sprites)
	if art.end.y > -FOOT_CLEAR:
		_hip.position.y -= art.end.y + FOOT_CLEAR
		art = _art_rect(_sprites)
	var fit := 1.0
	if art.position.y < ART_LIMITS.position.y:
		fit = minf(fit, ART_LIMITS.position.y / art.position.y)
	if art.end.x > ART_LIMITS.end.x:
		fit = minf(fit, ART_LIMITS.end.x / art.end.x)
	if art.position.x < ART_LIMITS.position.x:
		fit = minf(fit, ART_LIMITS.position.x / art.position.x)
	_skeleton.scale = Vector2(-fit if western_pose else fit, fit)


func _art_rect(list: Array[Sprite2D]) -> Rect2:
	var out := Rect2()
	var first := true
	for sp in list:
		var xf := Transform2D.IDENTITY
		var n: Node = sp
		while n != self and n is Node2D:
			xf = (n as Node2D).transform * xf
			n = n.get_parent()
		var r := sp.get_rect()
		for corner in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
			var q: Vector2 = xf * corner
			if first:
				out = Rect2(q, Vector2.ZERO)
				first = false
			else:
				out = out.expand(q)
	return out


# --- construction ----------------------------------------------------------------------------

func _build() -> void:
	_dirty = false
	if is_instance_valid(_skeleton):
		remove_child(_skeleton)
		_skeleton.free()
	for list: Array in [_arms, _fores, _thighs, _shins, _sprites, _feet]:
		list.clear()
	var costume := runner_parts if runner else walker_parts
	var tex: Texture2D = costume.sheet
	var parts := costume.parts_at(clampi(variant, 0, 3))

	var angle_art := runner_angles if runner else walker_angles
	var front := direction == 0 or direction == 4
	var rear := direction > 2
	var head_row := variant ^ int(alternate_head)
	var head_column: int = [0, 9, 8, 7, 1][direction] if western_pose else [0, 4, 5, 6, 1][direction]
	parts[HEAD] = {"rect": Rect2(4 + 64 * head_column, 4 + 64 * head_row, 46, 50),
		"top_x": 23.0, "bot_x": 23.0}
	if direction != 2:
		parts[TORSO] = {"rect": Rect2(196 if rear else 132, 4 + 64 * variant, 50, 56),
			"top_x": 25.0, "bot_x": 25.0}
	var torso_rect: Rect2 = parts[TORSO]["rect"]
	var ts: float = float(LAYOUT[TORSO][0]) / torso_rect.size.y
	var tw := torso_rect.size.x * ts
	var neck_x := clampf((float(parts[TORSO]["top_x"]) - float(parts[TORSO]["bot_x"])) * ts,
			-0.25 * tw, 0.25 * tw)

	_skeleton = Skeleton2D.new()
	_skeleton.name = "Skeleton"
	_skeleton.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_skeleton)
	_hip = _bone(_skeleton, "Hip", Vector2(0.0, -THIGH_LEN - SHIN_LEN), -PI / 2.0, 8.0)
	_torso = _bone(_hip, "Torso", Vector2.ZERO, -PI / 2.0, COLLAR_Y)
	_part(_torso, tex if direction == 2 else angle_art, parts[TORSO], TORSO, Vector2(0.0, BELT_DROP), 6, false)
	_head = _bone(_torso, "Head", Vector2(neck_x, -COLLAR_Y), -PI / 2.0,
			float(LAYOUT[HEAD][0]) - NECK_TUCK)
	var face := _part(_head, angle_art, parts[HEAD], HEAD, Vector2(0.0, NECK_TUCK), 7, false)
	face.flip_h = western_pose
	for i in 2:
		var far := i == 1
		var tag := "Far" if far else "Near"
		var shoulder := Vector2(neck_x * 0.7 + (0.16 if far else -0.14) * tw, -COLLAR_Y + 5.0)
		if direction != 2:
			shoulder.x = (1.0 if far else -1.0) * tw * (0.42 if front else 0.31)
		var arm := _bone(_torso, "Arm" + tag, shoulder, PI / 2.0, UPPER_LEN)
		_part(arm, tex, parts[UPPER], UPPER, Vector2.ZERO, 1 if far else 9, far)
		var fore := _bone(arm, "Forearm" + tag, Vector2(0.0, UPPER_LEN), PI / 2.0, FORE_LEN)
		_part(fore, tex, parts[FORE], FORE, Vector2.ZERO, 0 if far else 8, far)
		var hip_joint := Vector2((0.12 if far else -0.14) * tw, -2.0)
		if direction != 2:
			hip_joint.x = (1.0 if far else -1.0) * tw * (0.21 if front else 0.17)
		var thigh := _bone(_hip, "Thigh" + tag, hip_joint, PI / 2.0, THIGH_LEN)
		_part(thigh, tex, parts[THIGH], THIGH, Vector2.ZERO, 3 if far else 5, far)
		var shin := _bone(thigh, "Shin" + tag, Vector2(0.0, THIGH_LEN), PI / 2.0, SHIN_LEN)
		_feet.append(_part(shin, tex, parts[SHIN], SHIN, Vector2.ZERO, 2 if far else 4, far))
		_arms.append(arm)
		_fores.append(fore)
		_thighs.append(thigh)
		_shins.append(shin)


func _bone(parent: Node, bone_name: String, pos: Vector2, angle: float, length: float) -> Bone2D:
	var bone := Bone2D.new()
	bone.name = bone_name
	bone.set_autocalculate_length_and_angle(false)
	bone.set_length(length)
	bone.set_bone_angle(angle)
	bone.position = pos
	bone.rest = Transform2D(0.0, pos)
	parent.add_child(bone)
	return bone


func _part(bone: Bone2D, tex: Texture2D, info: Dictionary, c: int, pos: Vector2, z: int,
		far: bool) -> Sprite2D:
	var lay: Array = LAYOUT[c]
	var r: Rect2 = info["rect"]
	var top_y: float = float(lay[1]) * r.size.y
	var bot_y: float = float(lay[2]) * r.size.y
	var top_x: float = info["top_x"]
	var bot_x: float = info["bot_x"]
	var sp := Sprite2D.new()
	sp.name = String(bone.name) + "Art"
	sp.texture = tex
	sp.region_enabled = true
	sp.region_rect = r
	sp.centered = false
	sp.material = cutout
	sp.scale = Vector2.ONE * (float(lay[0]) / r.size.y)
	if c >= UPPER:
		# Limbs hang from their top joint; arm/leg art is straightened along the bone.
		sp.offset = -Vector2(top_x, top_y)
		if c != SHIN:
			sp.rotation = clampf(atan2(bot_x - top_x, bot_y - top_y), -0.35, 0.35)
	else:
		sp.offset = -Vector2(bot_x, bot_y)
	sp.position = pos
	sp.z_index = z
	if direction != 2 and c in [UPPER, FORE]:
		sp.z_index = (2 if direction > 2 else 8) + (1 if c == FORE else 0)
	if direction != 2 and c == SHIN and far:
		sp.flip_h = true
	if far:
		sp.modulate = FAR_TINT
	bone.add_child(sp)
	_sprites.append(sp)
	return sp


# --- shared art data -------------------------------------------------------------------------
