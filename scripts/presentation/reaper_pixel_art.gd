extends RefCounted

# ---------------------------------------------------------------------------
# ReaperPixelArt: the original, code-generated pixel art of the Desert
# Reaper's normal attacks and skills (Reaper pixel effects). No PNG, no package file: small
# palettes and hand-specified recipes (CureArt / GunslingerPixelArt /
# ScattergunnerPixelArt pattern). Presentation only: nothing here is read by
# contact, damage, timing, caps or audio routing. Names no autoload (tests may
# preload it freely).
#
# OWNERSHIP
# Player stamps AttackPayload.shot_style = STYLE_ID into a swing's snapshot
# when its weapon IS the Reaper's resource (WEAPON_PATH, the scythe that is
# still data/weapons/saber.tres). owns() is false for every other weapon and
# for payloads built without a Player (tests, from_stats): those keep the
# original MeleeSlash. A Titan Scythe swing is never drawn here either
# (the run's Titan Scythe effect presents it through UltimatePixelFx, or
# CombatController's enlarged MeleeSlash without it). Sand Step dust follows the Player's weapon resource
# (owns_weapon), so another character's dash is never restyled.
#
# GROUND SECTOR (the swing; flat, 0.10 m cells like PixelShadows)
# ONE shared Shader (SECTOR_SHADER_CODE) evaluated per fragment: the 0.1 m cell
# of the fragment (grid anchored at the REAL swing centre, world axes) is drawn
# when its CENTRE lies inside the exact MeleeArc sector of the resolved swing
# (uniforms = the real reach, half arc and aim; inner gap 0.3 x reach keeps the
# character visible, like the old slash). Cell-centre rule (06 Stilvorgabe,
# section 4): the drawn staircase deviates at most half a cell diagonal
# (0.071 m) from the exact edge; nothing is snapped to octants, nothing cached
# per value (continuous reaches/arcs cost no texture). Palette SECTOR_COLORS:
# tinted dark outline on the radial / inner edges, a PALE cutting rim on the
# outermost cell ring (the exact reach), light steel under it, a checkered
# slate body (cell cut-outs keep hazard rims / gaps legible) and dark trailing
# cells. Frames (CPU-picked from the swing's gameplay age, no TIME):
#   swing      0 full sector + rim (the moment damage resolves)
#              1 rim on the leading part, dark aftertrail on the trailing third
#              2 crescent: rim + light only on the leading third, dark trail
#              3 sparse dark remnant cells
#   harvest    the same with a 2-cell rim and blood-accent cells under it
#   afterimage an INSET copy (reach - AFTER_INSET, so it never leaves the real
#              sector) drawn one frame late for two frames: rim cells only
#   whirlwind  full ring: rim + checkered body + two opposite sickle accents
#              (tapered cell crescents) that step around the ring per frame
# Each live swing owns one of ReaperPixelFx's prewarmed slot materials; the
# blend is a fixed alpha per palette key (0.5 body .. 0.95 rim).
#
# BLOOD PATH BAND (BloodTrail strips keep their shared BoxMesh and nodes)
# BAND_SHADER_CODE draws the strip as 0.1 m cells in SEGMENT-local metres
# (width TRAIL_WIDTH = 9 cells, length from the strip's real scale): dark
# outline columns, dark-red body, a stamped 5-cell drop silhouette every 6
# rows (alternating sides) with a wet glint. Three shared stage materials:
# FRESH (newest part, no cut-outs), ACTIVE (a few cell cut-outs), FADING (last
# FADING_SECONDS: half the cells cut out). Nothing outside the real segment.
#
# UPRIGHT ATLAS (camera-facing, 0.055 m per texel like the drops; alpha 0/1,
# alpha-scissor through GunslingerArt's atlas shader; a one-texel dark tinted
# outline around every painted shape; <= 6 colours per family)
#   DROPS   2-3 dark blood drops on an ACCEPTED primary bleed, 3 frames
#   BEAD    a 2-texel blood bead along a REAL source -> recipient transfer
#   SPLASH  the small splash at the recipient, 2 frames
#   DUST    Sand Step sand puff (start / end), 3 frames, SIDE_RIGHT / LEFT
#   MOTE    a small sand mark at a real travelled path point, 2 frames
#   SOUL    Soul Harvest's pale foot wisp, 4 frames, foot pivot
#   CHARGE  a stored Harvest Swing charge: a small steel crescent, REST/GLINT
#
# CACHES: 1 atlas, 1 upright material, 1 quad, 1 sector shader + 1 plane,
# 1 band shader + 3 stage materials. Nothing per hit, swing or frame.
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

enum Kind { DROPS, BEAD, SPLASH, DUST, MOTE, SOUL, CHARGE }
# Short-lived effects of ReaperPixelFx (each with its own budget/timeline).
enum Effect { DROPS, TRANSFER, DUST, MOTE, SOUL }

const STYLE_ID := &"reaper"
const WEAPON_PATH := "res://data/weapons/saber.tres"

const PIXEL_SIZE := 0.055
const CELL_SIZE := 0.1
const ATLAS_WIDTH := 128
const GUTTER := 1

const SIDE_RIGHT := 0
const SIDE_LEFT := 1
const CHARGE_REST := 0
const CHARGE_GLINT := 1

const FAST := 1.0 / 24.0
const SLOW := 1.0 / 12.0
const CHARGE_GLINT_PERIOD := 0.75

# Sector variants and timing.
const SWING_NORMAL := 0
const SWING_HARVEST := 1
const SWING_AFTER := 2
const SWING_FRAME_SECONDS := 0.05
const WHIRL_FRAME_SECONDS := 0.065
const SWING_FRAMES := 4
const AFTER_FRAMES := 3
const INNER_FRACTION := 0.3
const AFTER_INSET := 0.3
# Half-size margin of the sector plane beyond the reach (encloses every cell
# whose centre lies inside the reach: half a cell diagonal is 0.071 m).
const SECTOR_MARGIN := 0.2
const SECTOR_LIFT := 0.05
const SECTOR_PRIORITY := -2
# Whirlwind sickle step per frame (radians, clockwise like the swing).
const SICKLE_STEP := -0.7

# Blood Path band stages.
const BAND_FRESH := 0
const BAND_ACTIVE := 1
const BAND_FADING := 2
const BAND_STAGES := 3
const BAND_FRESH_SECONDS := 0.25
const BAND_FADING_SECONDS := 0.5
const BAND_PRIORITY := -3

const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Reaper blood: dark red (never the toxic yellow-green, never the lava orange).
const BLOOD_COLORS := [CLEAR, Color(0.14, 0.02, 0.04), Color(0.32, 0.02, 0.04), Color(0.55, 0.04, 0.06),
	Color(0.76, 0.12, 0.12), Color(0.95, 0.45, 0.40), Color(0.32, 0.02, 0.04)]
const SAND_COLORS := [CLEAR, Color(0.24, 0.16, 0.08), Color(0.56, 0.42, 0.25), Color(0.80, 0.65, 0.42),
	Color(0.94, 0.84, 0.62), Color(1.0, 0.95, 0.80), Color(0.56, 0.42, 0.25)]
# Soul Harvest: the pale spirit tone of Player.SOUL_COLOR.
const SOUL_COLORS := [CLEAR, Color(0.10, 0.14, 0.24), Color(0.30, 0.44, 0.60), Color(0.55, 0.80, 0.95),
	Color(0.80, 0.94, 1.0), Color(0.97, 1.0, 1.0), Color(0.30, 0.44, 0.60)]
# Scythe steel with one blood accent (the stored charge).
const STEEL_COLORS := [CLEAR, Color(0.10, 0.06, 0.12), Color(0.30, 0.30, 0.38), Color(0.62, 0.66, 0.72),
	Color(0.88, 0.90, 0.90), Color(1.0, 1.0, 0.94), Color(0.55, 0.04, 0.06)]
# Ground sector: [outline, dark trail, slate body, light steel, pale rim, blood].
const SECTOR_COLORS := [Color(0.10, 0.06, 0.12), Color(0.20, 0.13, 0.20), Color(0.42, 0.44, 0.52),
	Color(0.74, 0.77, 0.80), Color(0.96, 0.96, 0.88), Color(0.55, 0.04, 0.06)]
const SECTOR_ALPHAS := [0.85, 0.8, 0.5, 0.85, 0.95, 0.9]
# Blood Path band: [outline, dark blot, body, wet light, glint, fresh body].
const BAND_COLORS := [Color(0.16, 0.02, 0.04), Color(0.30, 0.01, 0.03), Color(0.48, 0.03, 0.05),
	Color(0.66, 0.07, 0.08), Color(0.86, 0.30, 0.26), Color(0.56, 0.04, 0.06)]

const DROPS_SIZE := Vector2i(11, 13)
const BEAD_SIZE := Vector2i(5, 5)
const SPLASH_SIZE := Vector2i(9, 7)
const DUST_SIZE := Vector2i(13, 8)
const MOTE_SIZE := Vector2i(7, 5)
const SOUL_SIZE := Vector2i(15, 10)
const CHARGE_SIZE := Vector2i(11, 11)

const SECTOR_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Desert Reaper scythe sector (reaper_pixel_art.gd GROUND SECTOR). A 0.1 m
// cell is drawn when its CENTRE lies in the exact MeleeArc sector of the
// resolved swing. There is no TIME: the CPU picks `frame` from the swing's
// gameplay age (-1 = hidden).
uniform float extent = 1.0;
uniform float reach = 3.0;
uniform float inner = 0.9;
uniform vec2 aim = vec2(1.0, 0.0);
uniform float half_angle = 1.0472;
uniform bool whirl = false;
uniform int frame = -1;
uniform int variant = 0;
uniform float accent = 0.0;
uniform vec3 c_outline : source_color = vec3(0.10, 0.06, 0.12);
uniform vec3 c_dark : source_color = vec3(0.20, 0.13, 0.20);
uniform vec3 c_body : source_color = vec3(0.42, 0.44, 0.52);
uniform vec3 c_light : source_color = vec3(0.74, 0.77, 0.80);
uniform vec3 c_rim : source_color = vec3(0.96, 0.96, 0.88);
uniform vec3 c_blood : source_color = vec3(0.55, 0.04, 0.06);
uniform vec4 alphas = vec4(0.85, 0.8, 0.5, 0.85);
uniform vec2 alphas_hi = vec2(0.95, 0.9);
const float CELL = 0.1;
const float SICKLE = 0.6;
varying vec2 local_xz;

void vertex() {
	local_xz = VERTEX.xz * (extent * 2.0);
}

bool inside(vec2 c) {
	float r = length(c);
	if (r > reach || r < inner) {
		return false;
	}
	if (whirl) {
		return true;
	}
	return dot(c, aim) >= cos(half_angle) * r;
}

float cell_noise(vec2 cell) {
	uvec2 q = uvec2(ivec2(cell) + ivec2(32768));
	uint h = (q.x * 1597334677u) ^ (q.y * 3812015801u);
	h = (h ^ (h >> 15u)) * 2246822519u;
	h = h ^ (h >> 13u);
	return float(h & 1023u) / 1023.0;
}

void fragment() {
	vec2 cell = floor(local_xz / CELL);
	vec2 c = (cell + vec2(0.5)) * CELL;
	if (frame < 0 || !inside(c)) {
		discard;
	}
	float r = length(c);
	float depth = reach - r;
	bool edge = !inside(c + vec2(CELL, 0.0)) || !inside(c - vec2(CELL, 0.0))
		|| !inside(c + vec2(0.0, CELL)) || !inside(c - vec2(0.0, CELL));
	float h = cell_noise(cell);
	bool checker = mod(cell.x + cell.y, 2.0) < 0.5;
	float strong = variant == 1 ? 2.0 : 1.0;
	int key = 0;
	if (variant == 2) {
		if (frame == 1 && depth < 2.0 * CELL) {
			key = 4;
		} else if (frame == 2 && depth < CELL && h > 0.35) {
			key = 2;
		}
	} else if (whirl) {
		float a = atan(c.y, c.x);
		float d = abs(mod(a - accent + PI, TAU) - PI);
		d = min(d, PI - d);
		bool sickle = d < SICKLE && depth < CELL * (1.0 + 2.5 * (1.0 - d / SICKLE));
		if (frame == 0) {
			if (depth < CELL * strong) {
				key = 5;
			} else if (sickle) {
				key = 4;
			} else if (edge) {
				key = 1;
			} else if (checker) {
				key = 3;
			}
		} else if (frame == 1) {
			if (sickle) {
				key = depth < CELL ? 5 : 4;
			} else if (depth < CELL && h > 0.35) {
				key = 4;
			} else if (edge && h > 0.5) {
				key = 1;
			}
		} else if (frame == 2) {
			if (sickle) {
				key = 4;
			} else if (depth < 2.0 * CELL && h > 0.55) {
				key = 2;
			}
		} else if (depth < 2.0 * CELL && h > 0.75) {
			key = 2;
		}
	} else {
		// t = 1 on the side the swing starts from (+arc/2, trailing),
		// t = 0 on the side it ends at (-arc/2, leading).
		float side = aim.x * c.y - aim.y * c.x;
		float u = atan(-side, dot(c, aim));
		float t = clamp(u / max(half_angle, 0.001) * 0.5 + 0.5, 0.0, 1.0);
		if (frame == 0) {
			if (depth < CELL * strong) {
				key = 5;
			} else if (edge) {
				key = 1;
			} else if (depth < CELL * (strong + 1.0)) {
				key = variant == 1 ? 6 : 4;
			} else if (checker) {
				key = 3;
			}
		} else if (frame == 1) {
			if (depth < CELL * strong && t < 0.7) {
				key = 5;
			} else if (depth < 3.0 * CELL && t >= 0.55) {
				key = h > 0.25 ? 2 : 0;
			} else if (edge) {
				key = 1;
			} else if (depth < CELL * (strong + 1.0)) {
				key = variant == 1 ? 6 : 4;
			} else if (checker && h > 0.5) {
				key = 3;
			}
		} else if (frame == 2) {
			if (depth < CELL * strong && t < 0.35) {
				key = 5;
			} else if (depth < CELL * (strong + 1.0) && t < 0.35) {
				key = 4;
			} else if (depth < 3.0 * CELL && t >= 0.2 && h > 0.4) {
				key = 2;
			}
		} else if (depth < 2.0 * CELL && h > 0.7) {
			key = 2;
		}
	}
	if (key == 0) {
		discard;
	}
	vec3 color = c_body;
	float alpha = alphas.z;
	if (key == 1) {
		color = c_outline;
		alpha = alphas.x;
	} else if (key == 2) {
		color = c_dark;
		alpha = alphas.y;
	} else if (key == 4) {
		color = c_light;
		alpha = alphas.w;
	} else if (key == 5) {
		color = c_rim;
		alpha = alphas_hi.x;
	} else if (key == 6) {
		color = c_blood;
		alpha = alphas_hi.y;
	}
	ALBEDO = color;
	ALPHA = alpha;
}
"""

const BAND_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Blood Path cell band (reaper_pixel_art.gd BLOOD PATH BAND). Cells in the
// strip's own metres: x across the real TRAIL_WIDTH, y along the real segment
// length (the strip's z scale). No TIME: `stage` is set by BloodTrail.
uniform int stage = 1;
uniform float half_width = 0.45;
uniform vec3 c_outline : source_color = vec3(0.16, 0.02, 0.04);
uniform vec3 c_dark : source_color = vec3(0.30, 0.01, 0.03);
uniform vec3 c_body : source_color = vec3(0.48, 0.03, 0.05);
uniform vec3 c_light : source_color = vec3(0.66, 0.07, 0.08);
uniform vec3 c_glint : source_color = vec3(0.86, 0.30, 0.26);
uniform vec3 c_fresh : source_color = vec3(0.56, 0.04, 0.06);
const float CELL = 0.1;
varying vec2 band;

void vertex() {
	float span = length(MODEL_MATRIX[2].xyz);
	band = vec2(VERTEX.x + half_width, (0.5 - VERTEX.z) * span);
}

float cell_noise(vec2 cell) {
	uvec2 q = uvec2(ivec2(cell) + ivec2(32768));
	uint h = (q.x * 1597334677u) ^ (q.y * 3812015801u);
	h = (h ^ (h >> 15u)) * 2246822519u;
	h = h ^ (h >> 13u);
	return float(h & 1023u) / 1023.0;
}

void fragment() {
	float cols = floor(half_width * 2.0 / CELL + 0.5);
	float col = clamp(floor(band.x / CELL), 0.0, cols - 1.0);
	float row = floor(max(band.y, 0.0) / CELL);
	float h = cell_noise(vec2(col, row));
	int key = 3;
	if (col < 0.5 || col > cols - 1.5) {
		key = 1;
	} else {
		float block = floor(row / 6.0);
		float in_row = row - block * 6.0;
		float centre = mod(block, 2.0) < 0.5 ? 2.0 : cols - 3.0;
		vec2 off = vec2(col - centre, in_row - 2.0);
		if (abs(off.x) + abs(off.y) <= 1.0 || (off.x == 0.0 && off.y == 2.0)) {
			key = (off.x == 0.0 && off.y == 0.0) ? 5 : 2;
		} else if (abs(col - (cols - 1.0) * 0.5) < 1.0 && h > 0.6) {
			key = 4;
		}
	}
	if (stage == 2 && h < (key == 1 ? 0.3 : 0.55)) {
		discard;
	}
	if (stage == 1 && key == 3 && h < 0.12) {
		discard;
	}
	vec3 color = stage == 0 ? c_fresh : c_body;
	float alpha = 0.72;
	if (key == 1) {
		color = c_outline;
		alpha = 0.9;
	} else if (key == 2) {
		color = c_dark;
		alpha = 0.85;
	} else if (key == 4) {
		color = c_light;
		alpha = 0.8;
	} else if (key == 5) {
		color = c_glint;
		alpha = 0.85;
	}
	ALBEDO = color;
	ALPHA = alpha;
}
"""

static var _atlas: ImageTexture = null
# The CPU copy of the atlas (headless-safe art checks).
static var _atlas_image: Image = null
# key -> [Rect2i atlas rect, Vector2 pivot (texels), Rect2 uv rect]
static var _cells: Dictionary = {}
static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null
static var _sector_shader: Shader = null
static var _sector_plane: PlaneMesh = null
static var _band_shader: Shader = null
static var _band_materials: Array[ShaderMaterial] = []
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0
static var sector_materials_made: int = 0
static var band_builds: int = 0


# ---------------------------------------------------------------- ownership --

static func style_for_weapon(weapon: Resource) -> StringName:
	# The Reaper's scythe resource itself (see OWNERSHIP); nothing else.
	if weapon != null and weapon.resource_path == WEAPON_PATH:
		return STYLE_ID
	return &""


static func owns(payload: AttackPayload) -> bool:
	return payload != null and payload.shot_style == STYLE_ID


static func owns_weapon(weapon: Resource) -> bool:
	return style_for_weapon(weapon) == STYLE_ID


# ------------------------------------------------------------------ sector --

static func sector_shader() -> Shader:
	if _sector_shader == null:
		_sector_shader = Shader.new()
		_sector_shader.code = SECTOR_SHADER_CODE
	return _sector_shader


static func new_sector_material() -> ShaderMaterial:
	# ONE per ReaperPixelFx slot, made once at setup (bounded by its slots).
	var material := ShaderMaterial.new()
	material.shader = sector_shader()
	material.render_priority = SECTOR_PRIORITY
	material.set_shader_parameter(&"c_outline", SECTOR_COLORS[0])
	material.set_shader_parameter(&"c_dark", SECTOR_COLORS[1])
	material.set_shader_parameter(&"c_body", SECTOR_COLORS[2])
	material.set_shader_parameter(&"c_light", SECTOR_COLORS[3])
	material.set_shader_parameter(&"c_rim", SECTOR_COLORS[4])
	material.set_shader_parameter(&"c_blood", SECTOR_COLORS[5])
	material.set_shader_parameter(&"alphas", Vector4(SECTOR_ALPHAS[0], SECTOR_ALPHAS[1], SECTOR_ALPHAS[2], SECTOR_ALPHAS[3]))
	material.set_shader_parameter(&"alphas_hi", Vector2(SECTOR_ALPHAS[4], SECTOR_ALPHAS[5]))
	material.set_shader_parameter(&"frame", -1)
	sector_materials_made += 1
	return material


static func sector_plane() -> PlaneMesh:
	# The shared unit plane every sector slot scales to 2 x its extent.
	if _sector_plane == null:
		_sector_plane = PlaneMesh.new()
		_sector_plane.size = Vector2.ONE
	return _sector_plane


static func sector_extent(reach: float) -> float:
	return maxf(reach, 0.0) + SECTOR_MARGIN


static func inner_radius(reach: float) -> float:
	return maxf(reach, 0.0) * INNER_FRACTION


static func after_reach(reach: float) -> float:
	# The afterimage is an INSET copy: never outside the real sector.
	return maxf(reach - AFTER_INSET, inner_radius(reach) + 2.0 * CELL_SIZE)


static func sector_timeline(variant: int, whirlwind: bool) -> Array[float]:
	var result: Array[float] = []
	var seconds := WHIRL_FRAME_SECONDS if whirlwind else SWING_FRAME_SECONDS
	var count := AFTER_FRAMES if variant == SWING_AFTER else SWING_FRAMES
	for index in range(count):
		result.append(seconds)
	return result


static func sector_seconds(variant: int, whirlwind: bool) -> float:
	var total := 0.0
	for seconds in sector_timeline(variant, whirlwind):
		total += seconds
	return total


static func sickle_angle(direction: Vector3, frame: int) -> float:
	# Whirlwind accents: start on the aim, step clockwise per frame (the
	# shader draws this angle and the opposite one).
	return atan2(direction.z, direction.x) + SICKLE_STEP * float(maxi(frame, 0))


# -------------------------------------------------------------------- band --

static func band_material(stage: int) -> ShaderMaterial:
	if _band_materials.is_empty():
		_band_shader = Shader.new()
		_band_shader.code = BAND_SHADER_CODE
		for index in range(BAND_STAGES):
			var material := ShaderMaterial.new()
			material.shader = _band_shader
			material.render_priority = BAND_PRIORITY
			material.set_shader_parameter(&"stage", index)
			material.set_shader_parameter(&"c_outline", BAND_COLORS[0])
			material.set_shader_parameter(&"c_dark", BAND_COLORS[1])
			material.set_shader_parameter(&"c_body", BAND_COLORS[2])
			material.set_shader_parameter(&"c_light", BAND_COLORS[3])
			material.set_shader_parameter(&"c_glint", BAND_COLORS[4])
			material.set_shader_parameter(&"c_fresh", BAND_COLORS[5])
			_band_materials.append(material)
		band_builds += 1
	return _band_materials[clampi(stage, 0, BAND_STAGES - 1)]


static func band_stage(remaining: float, lifetime: float) -> int:
	# A pure function of the segment's remaining ACTIVE seconds.
	if remaining > lifetime - BAND_FRESH_SECONDS:
		return BAND_FRESH
	if remaining <= BAND_FADING_SECONDS:
		return BAND_FADING
	return BAND_ACTIVE


# ------------------------------------------------------------ upright atlas --

static func key_of(kind: int, variant: int, frame: int) -> int:
	return (kind * 8 + variant) * 8 + frame


static func variant_count(kind: int) -> int:
	return 2 if kind == Kind.DUST else 1


static func frame_count(kind: int) -> int:
	match kind:
		Kind.DROPS, Kind.DUST:
			return 3
		Kind.SPLASH, Kind.MOTE, Kind.CHARGE:
			return 2
		Kind.SOUL:
			return 4
	return 1


static func is_foot_pivot(kind: int) -> bool:
	return kind == Kind.DUST or kind == Kind.MOTE or kind == Kind.SOUL


static func effect_timeline(effect: int) -> Array[float]:
	# Seconds per frame on the gameplay clock (ReaperPixelFx.advance).
	var result: Array[float] = []
	var count := 3
	var seconds := SLOW
	match effect:
		Effect.TRANSFER:
			count = 5
			seconds = FAST
		Effect.MOTE:
			count = 2
		Effect.SOUL:
			count = 4
	for index in range(count):
		result.append(seconds)
	return result


static func effect_seconds(effect: int) -> float:
	var total := 0.0
	for seconds in effect_timeline(effect):
		total += seconds
	return total


static func frame_at(durations: Array[float], age: float) -> int:
	return GunArt.frame_at(durations, age)


static func charge_frame(clock_seconds: float) -> int:
	# A brief deterministic glint on the fx clock (no RNG, no TIME).
	return CHARGE_GLINT if fposmod(clock_seconds, CHARGE_GLINT_PERIOD) < SLOW else CHARGE_REST


static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func atlas_image() -> Image:
	atlas_texture()
	return _atlas_image


static func has_cell(kind: int, variant: int, frame: int) -> bool:
	atlas_texture()
	return _cells.has(key_of(kind, variant, frame))


static func cell(kind: int, variant: int, frame: int) -> Array:
	# [Rect2i atlas rect, Vector2 pivot in texels, Rect2 uv].
	atlas_texture()
	var entry: Variant = _cells.get(key_of(kind, variant, frame))
	return entry as Array if entry is Array else []


static func cell_image(kind: int, variant: int, frame: int) -> Image:
	var entry := cell(kind, variant, frame)
	if entry.size() < 3:
		return null
	var rect: Rect2i = entry[0]
	return atlas_image().get_region(rect)


static func cell_count() -> int:
	atlas_texture()
	return _cells.size()


static func colors_for(kind: int) -> Array:
	match kind:
		Kind.DROPS, Kind.BEAD, Kind.SPLASH:
			return BLOOD_COLORS
		Kind.DUST, Kind.MOTE:
			return SAND_COLORS
		Kind.SOUL:
			return SOUL_COLORS
	return STEEL_COLORS


static func upright_material() -> ShaderMaterial:
	if _material == null:
		var shader := Shader.new()
		# The same CPU-driven atlas shader as the Gunslinger (no TIME).
		shader.code = GunArt.SHADER_CODE
		_material = ShaderMaterial.new()
		_material.shader = shader
		_material.set_shader_parameter(&"atlas", atlas_texture())
	return _material


static func upright_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
		_quad.material = upright_material()
	return _quad


static func prewarm() -> void:
	atlas_texture()
	upright_quad()
	sector_shader()
	sector_plane()
	band_material(BAND_ACTIVE)


# ------------------------------------------------------------- canvases --

static func _disc(canvas: GunArt.Canvas, center: Vector2, radius: float, key: int) -> void:
	var span := ceili(radius) + 1
	for y in range(floori(center.y) - span, floori(center.y) + span + 1):
		for x in range(floori(center.x) - span, floori(center.x) + span + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dx * dx + dy * dy <= radius * radius:
				canvas.put(Vector2i(x, y), key)


static func _ellipse(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float, key: int) -> void:
	var span := ceili(maxf(rx, ry)) + 1
	for y in range(floori(center.y) - span, floori(center.y) + span + 1):
		for x in range(floori(center.x) - span, floori(center.x) + span + 1):
			var dx := (float(x) + 0.5 - center.x) / rx
			var dy := (float(y) + 0.5 - center.y) / ry
			if dx * dx + dy * dy <= 1.0:
				canvas.put(Vector2i(x, y), key)


static func _drop(canvas: GunArt.Canvas, head: Vector2i, tail_key: int) -> void:
	# A falling teardrop: bright head, body, darker tail (2-3 texels tall).
	canvas.put(head, K_LIGHT)
	canvas.put(head + Vector2i(0, 1), K_BODY)
	if tail_key != K_EMPTY:
		canvas.put(head + Vector2i(0, 2), tail_key)


static func _outline(canvas: GunArt.Canvas) -> void:
	# One tinted outline texel around every painted shape (4-neighbourhood).
	var marks: Array[int] = []
	for y in range(canvas.height):
		for x in range(canvas.width):
			if canvas.at(x, y) != K_EMPTY:
				continue
			for offset in GunArt.NEIGHBOURS:
				var key := canvas.at(x + offset.x, y + offset.y)
				if key != K_EMPTY and key != K_OUTLINE:
					marks.append(y * canvas.width + x)
					break
	for index in marks:
		canvas.keys[index] = K_OUTLINE


static func _mirror(canvas: GunArt.Canvas) -> GunArt.Canvas:
	var result := GunArt.Canvas.new(canvas.width, canvas.height)
	for y in range(canvas.height):
		for x in range(canvas.width):
			result.keys[y * canvas.width + (canvas.width - 1 - x)] = canvas.keys[y * canvas.width + x]
	return result


static func _drops_canvas(frame: int) -> GunArt.Canvas:
	# 2-3 small dark drops thrown off the struck body (centre pivot).
	var canvas := GunArt.Canvas.new(DROPS_SIZE.x, DROPS_SIZE.y)
	match frame:
		0:
			canvas.put(Vector2i(5, 6), K_CORE)
			canvas.put(Vector2i(4, 6), K_BODY)
			canvas.put(Vector2i(6, 6), K_BODY)
			canvas.put(Vector2i(5, 5), K_LIGHT)
			canvas.put(Vector2i(5, 7), K_DARK)
			canvas.put(Vector2i(2, 4), K_BODY)
			canvas.put(Vector2i(8, 3), K_BODY)
		1:
			_drop(canvas, Vector2i(2, 5), K_DARK)
			_drop(canvas, Vector2i(5, 4), K_DARK)
			_drop(canvas, Vector2i(8, 6), K_EMPTY)
		_:
			_drop(canvas, Vector2i(2, 8), K_DARK)
			canvas.put(Vector2i(5, 9), K_DARK)
			canvas.put(Vector2i(5, 8), K_BODY)
			canvas.put(Vector2i(8, 10), K_DARK)
	_outline(canvas)
	return canvas


static func _bead_canvas() -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(BEAD_SIZE.x, BEAD_SIZE.y)
	canvas.put(Vector2i(2, 1), K_LIGHT)
	canvas.put(Vector2i(2, 2), K_BODY)
	canvas.put(Vector2i(2, 3), K_DARK)
	_outline(canvas)
	return canvas


static func _splash_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(SPLASH_SIZE.x, SPLASH_SIZE.y)
	if frame == 0:
		canvas.put(Vector2i(4, 3), K_CORE)
		canvas.put(Vector2i(3, 3), K_LIGHT)
		canvas.put(Vector2i(5, 3), K_LIGHT)
		canvas.put(Vector2i(4, 2), K_BODY)
		canvas.put(Vector2i(4, 4), K_DARK)
		canvas.put(Vector2i(2, 4), K_BODY)
		canvas.put(Vector2i(6, 4), K_BODY)
	else:
		canvas.put(Vector2i(2, 4), K_DARK)
		canvas.put(Vector2i(6, 4), K_DARK)
		canvas.put(Vector2i(4, 5), K_DARK)
		canvas.put(Vector2i(3, 2), K_BODY)
		canvas.put(Vector2i(5, 2), K_BODY)
	_outline(canvas)
	return canvas


static func _dust_canvas(frame: int) -> GunArt.Canvas:
	# Sand Step kick: foot on the bottom edge, thrown to the right.
	var canvas := GunArt.Canvas.new(DUST_SIZE.x, DUST_SIZE.y)
	match frame:
		0:
			for x in range(2, 9):
				canvas.put(Vector2i(x, 6), K_DARK if x % 2 == 0 else K_BODY)
			_disc(canvas, Vector2(10.0, 4.6), 1.6, K_BODY)
			canvas.put(Vector2i(10, 4), K_LIGHT)
			canvas.put(Vector2i(6, 5), K_LIGHT)
		1:
			for x in range(2, 5):
				canvas.put(Vector2i(x, 6), K_DARK)
			_disc(canvas, Vector2(9.0, 4.0), 2.0, K_BODY)
			canvas.put(Vector2i(8, 3), K_LIGHT)
			canvas.put(Vector2i(9, 3), K_CORE)
			_disc(canvas, Vector2(4.6, 5.2), 1.3, K_BODY)
		_:
			canvas.put(Vector2i(10, 2), K_DARK)
			canvas.put(Vector2i(7, 4), K_BODY)
			canvas.put(Vector2i(4, 6), K_DARK)
			canvas.put(Vector2i(6, 5), K_DARK)
	_outline(canvas)
	return canvas


static func _mote_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(MOTE_SIZE.x, MOTE_SIZE.y)
	if frame == 0:
		canvas.put(Vector2i(2, 3), K_BODY)
		canvas.put(Vector2i(3, 3), K_LIGHT)
		canvas.put(Vector2i(4, 3), K_DARK)
		canvas.put(Vector2i(3, 2), K_BODY)
	else:
		canvas.put(Vector2i(2, 3), K_DARK)
		canvas.put(Vector2i(4, 2), K_DARK)
	_outline(canvas)
	return canvas


static func _soul_canvas(frame: int) -> GunArt.Canvas:
	# Soul Harvest: a pale flat ring at the feet, then two wisps rising.
	var canvas := GunArt.Canvas.new(SOUL_SIZE.x, SOUL_SIZE.y)
	match frame:
		0:
			_ellipse(canvas, Vector2(7.5, 7.5), 5.0, 1.2, K_BODY)
			_ellipse(canvas, Vector2(7.5, 7.5), 2.5, 0.7, K_LIGHT)
			canvas.put(Vector2i(7, 7), K_CORE)
		1:
			_ellipse(canvas, Vector2(7.5, 7.8), 4.0, 0.9, K_DARK)
			for y in range(4, 7):
				canvas.put(Vector2i(4, y), K_LIGHT)
			canvas.put(Vector2i(4, 7), K_BODY)
			for y in range(3, 6):
				canvas.put(Vector2i(11, y), K_LIGHT)
			canvas.put(Vector2i(11, 6), K_BODY)
			canvas.put(Vector2i(7, 5), K_CORE)
		2:
			_ellipse(canvas, Vector2(7.5, 7.8), 2.5, 0.7, K_DARK)
			canvas.put(Vector2i(4, 2), K_BODY)
			canvas.put(Vector2i(4, 3), K_BODY)
			canvas.put(Vector2i(11, 1), K_BODY)
			canvas.put(Vector2i(11, 2), K_BODY)
			canvas.put(Vector2i(7, 3), K_LIGHT)
		_:
			canvas.put(Vector2i(4, 1), K_DARK)
			canvas.put(Vector2i(11, 1), K_DARK)
			canvas.put(Vector2i(7, 7), K_DARK)
	_outline(canvas)
	return canvas


static func _charge_canvas(frame: int) -> GunArt.Canvas:
	# A small steel crescent (the stored Harvest Swing charge).
	var canvas := GunArt.Canvas.new(CHARGE_SIZE.x, CHARGE_SIZE.y)
	var outer := Vector2(5.5, 5.5)
	var bite := Vector2(6.9, 4.3)
	for y in range(CHARGE_SIZE.y):
		for x in range(CHARGE_SIZE.x):
			var at := Vector2(float(x) + 0.5, float(y) + 0.5)
			if at.distance_to(outer) <= 3.7 and at.distance_to(bite) > 3.0:
				canvas.put(Vector2i(x, y), K_LIGHT if at.distance_to(outer) > 2.7 else K_BODY)
	canvas.put(Vector2i(3, 7), K_DARK)
	if frame == CHARGE_GLINT:
		canvas.put(Vector2i(2, 5), K_CORE)
		canvas.put(Vector2i(4, 8), K_ACCENT)
	_outline(canvas)
	return canvas


static func _center_pivot(canvas: GunArt.Canvas) -> Vector2:
	return Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)


static func _foot_pivot(canvas: GunArt.Canvas) -> Vector2:
	return Vector2(float(canvas.width) * 0.5, float(canvas.height))


static func _build_atlas() -> void:
	# [key, Canvas, colours, pivot]
	var entries: Array = []
	for frame in range(frame_count(Kind.DROPS)):
		var drops := _drops_canvas(frame)
		entries.append([key_of(Kind.DROPS, 0, frame), drops, BLOOD_COLORS, _center_pivot(drops)])
	var bead := _bead_canvas()
	entries.append([key_of(Kind.BEAD, 0, 0), bead, BLOOD_COLORS, _center_pivot(bead)])
	for frame in range(frame_count(Kind.SPLASH)):
		var splash := _splash_canvas(frame)
		entries.append([key_of(Kind.SPLASH, 0, frame), splash, BLOOD_COLORS, _center_pivot(splash)])
	for frame in range(frame_count(Kind.DUST)):
		var dust := _dust_canvas(frame)
		entries.append([key_of(Kind.DUST, SIDE_RIGHT, frame), dust, SAND_COLORS, _foot_pivot(dust)])
		entries.append([key_of(Kind.DUST, SIDE_LEFT, frame), _mirror(dust), SAND_COLORS, _foot_pivot(dust)])
	for frame in range(frame_count(Kind.MOTE)):
		var mote := _mote_canvas(frame)
		entries.append([key_of(Kind.MOTE, 0, frame), mote, SAND_COLORS, _foot_pivot(mote)])
	for frame in range(frame_count(Kind.SOUL)):
		var soul := _soul_canvas(frame)
		entries.append([key_of(Kind.SOUL, 0, frame), soul, SOUL_COLORS, _foot_pivot(soul)])
	for frame in range(frame_count(Kind.CHARGE)):
		var charge := _charge_canvas(frame)
		entries.append([key_of(Kind.CHARGE, 0, frame), charge, STEEL_COLORS, _center_pivot(charge)])
	# Shelf packing, one transparent gutter texel between cells.
	var places: Array[Vector2i] = []
	var cursor := Vector2i.ZERO
	var row := 0
	for entry: Array in entries:
		var canvas: GunArt.Canvas = entry[1]
		if cursor.x + canvas.width > ATLAS_WIDTH:
			cursor = Vector2i(0, cursor.y + row + GUTTER)
			row = 0
		places.append(cursor)
		cursor.x += canvas.width + GUTTER
		row = maxi(row, canvas.height)
	var height := cursor.y + row
	var image := Image.create(ATLAS_WIDTH, height, false, Image.FORMAT_RGBA8)
	image.fill(CLEAR)
	_cells.clear()
	for index in range(entries.size()):
		var entry: Array = entries[index]
		var canvas: GunArt.Canvas = entry[1]
		var colors: Array = entry[2]
		var origin := places[index]
		for y in range(canvas.height):
			for x in range(canvas.width):
				var key := canvas.at(x, y)
				if key != K_EMPTY:
					var color: Color = colors[key]
					image.set_pixel(origin.x + x, origin.y + y, Color(color.r, color.g, color.b, 1.0))
		var rect := Rect2i(origin, Vector2i(canvas.width, canvas.height))
		var uv := Rect2(Vector2(origin) / Vector2(ATLAS_WIDTH, height), Vector2(rect.size) / Vector2(ATLAS_WIDTH, height))
		_cells[int(entry[0])] = [rect, entry[3], uv]
	_atlas_image = image
	_atlas = ImageTexture.create_from_image(image)
	atlas_builds += 1
