extends Node3D

# ---------------------------------------------------------------------------
# UltimatePixelFx: the run-owned, bounded pixel presentation of the ONE
# equipped Ultimate (Ultimate pixel effects). One instance per UltimateController with an
# equipped loadout (its child, so the effect-root clean-up of an area swap
# never frees it; a NONE run creates none); Restart and Title free it with the
# scene. Art: scripts/presentation/ultimate_pixel_art.gd. Presentation only:
# it never decides contact, damage, timing, caps or audio and plays no sound.
#
# WHAT IS DRAWN (everything except the Titan blade / echo and the Last
# Harvest afterimage nodes goes through ONE MultiMeshInstance3D = one draw
# call, one shared material, one shared quad)
#   LIVE layer        rebuilt by the running effect once per PLAYING physics
#                     step from its REAL records (begin_live / live_upright /
#                     live_flat): Sun Lance shots, the Gravity Core, body
#                     flames, the protective rim. At most MAX_LIVE items (pooled
#                     objects, never reallocated); extra items are refused and
#                     counted (live_refused), never a gameplay record
#   TRANSIENT layer   one-shot stepped flipbooks with a hard per-kind budget
#                     (BUDGETS) and MAX_TRANSIENT in total: muzzle fans, hit
#                     sparks, Crossfire tracers, Dragon flash / embers / smoke /
#                     death burst, Titan cut-arc dashes. A full kind (or a full
#                     layer) evicts its OLDEST entry (counted in overflowed):
#                     only decoration is ever dropped
#   RIBBONS           Last Harvest: at most MAX_RIBBONS shadow ribbons, each a
#                     continuous row of at most RIBBON_SEGMENTS tapering segments
#                     along the REAL dash path (open while the dash moves, then
#                     three stepped fade stages); the oldest is evicted
#   NODES             Titan Scythe: ONE blade (attached to the Player's scythe
#                     head through Player.set_ultimate_weapon_overlay) and at
#                     most MAX_ECHOES echo quads sampled from the blade's own
#                     transform history (12 fps steps). Last Harvest: at most
#                     MAX_AFTERIMAGES silhouettes sharing the player's actual
#                     body meshes (or its sprite frame) and the current frame
#                     of its drawn weapon look, in three stepped tones
#
# CLOCK
# advance(delta) is the ONLY clock: UltimateController.advance calls it once
# per PLAYING physics step, so pause, level-up and every modal, the result,
# travel and the secured finale freeze every frame. A long step shows the
# correct later frame or ends a flipbook (no catch-up). No tween, timer,
# shader TIME or RNG: every "random" placement is a hash of a serial number.
# _process() only copies positions and the camera basis into the instance
# buffer (it runs while paused so a paused capture or a clear() shows at once).
#
# COORDINATES AND CULLING
# The view node is moved to the anchor (the player) every sync and every quad
# is written in the view's LOCAL space, so instance transforms stay small and
# exact far from the world origin; the exact local box of every written quad
# plus BOUNDS_MARGIN becomes the view's custom_aabb (never a fixed range
# around the origin, never a huge always-visible box).
#
# PLAYTEST REFINEMENTS (user-requested: Sun Lance origin, Dragon shots and body fire, Crossfire cluster, Titan band)
#   HEAD MODE   live_head(): a flat head-pivot cell (Sun lance / trail, Dragon
#               projectile) drawn at most `behind` metres BEHIND its pivot; the
#               quad AND its UV are cropped from the tail side, so a newly
#               emitted shot never reaches back past its real muzzle origin.
#               (Why: uncropped, the 27-texel lance body and its trail would
#               hang 1.5 .. 2.4 m behind each head and, from heads starting at
#               the player's centre, read as a backwards Sun fan.)
#   MUZZLE      MUZZLE_FORWARD is the ONE barrel-tip offset shared by the Sun
#               muzzle flash and the Sun shot origin.
#   DRAGON      track_dragon_shot(): every REAL incendiary pellet is drawn here
#               at its LIVE position as a slim projectile with trailing embers
#               (bullet.gd hand_over_presentation hides its sphere / shell /
#               particles: never drawn twice); spawn_dragon_shot adds a fan of
#               gold spark streaks to the accepted flash, embers and smoke.
#   BODY FIRE   blaze_tongue(): the ENGULFING fire of a burning body: its core
#               FLAME plus BLAZE_TONGUES stepped BLAZE tongues laid around the
#               body's REAL capsule (radius / height of its definition). Each is
#               an ordinary depth-tested camera-facing quad shifted SIDEWAYS
#               along the camera's right axis (Item.side) and onto the plane
#               touching the capsule's camera side (body_front at its own lift),
#               so walls / nearer bodies still occlude it. Presentation only.
#   BODY FIRE LAYOUT (screen-space, verified against real renders): the
#               gameplay camera is orthographic and tilted 55 degrees, so an
#               upright body shows only 0.574 x its height on screen while a
#               camera-facing tongue shows its full size. WORLD lifts would
#               stack the tongues into tall detached candles floating
#               above the head, start the feet row 0.43 r above the
#               silhouette's real bottom and let the centred core flame (plus the
#               wide edge tongues) cover the whole torso. The layout is therefore
#               computed in the body's SCREEN silhouette (body_silhouette, from
#               the capsule and the LIVE camera's view_upright()): two foot
#               tongues on its lowest point, two stacked tongues straddling each
#               edge from the flank to just above the head, and a compact crown
#               (two tongues + the core FLAME) sunk into the head; the torso
#               WINDOW between them stays free (see the FIRE_* constants). Sizes
#               follow the silhouette (walker S, tank M, boss L).
#   CROSSFIRE   spawn_cross_cluster(): the crossing lines of one REAL impact
#               cluster (or of a fizzling miss) plus glints where they cross.
#   TITAN       spawn_titan_swing() also fills the REAL swept angular band with
#               connected stepped SWEEP strokes (three rings of tiles) revealed
#               as the blade sweeps; presentation only, the hit test is untouched.
#
# SKIN ACCENT (docs/ARCHITECTURE.md "Weapon looks and skin accents")
# set_accent(color) is called by UltimateEffect.begin with the player's
# cosmetic tint for this Ultimate (WeaponLook.accent_for). WHITE clears every
# override, so the shipped palette is drawn exactly as before. Any other colour
# multiplies the RGB of THIS renderer's art only: the atlas view gets a
# PER-INSTANCE ShaderMaterial (same atlas, same cells, same alpha scissor) and
# the Titan crescent / echoes a per-instance copy of the crescent material.
# The shared atlas, quad, shader material and crescent material are never
# written; positions, sizes, alpha and therefore every real boundary and
# telegraph shape stay exactly the same.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/ultimate_pixel_art.gd")

const GROUP := &"ultimate_pixel_fx"
const VISUAL_META := &"ultimate_effect"

# ENGULFING BODY FIRE (user request: "the complete enemy models
# enflamed"): a burning body is drawn with its ONE core FLAME plus BLAZE_TONGUES
# BLAZE tongues = BODY_QUADS live quads, a hard per-enemy cap. Dragon Breath
# holds at most MAX_BURNING_BODIES live burns (its catalog max_burns), so the
# live layer is sized for the worst case: 32 x 9 = 288.
const BLAZE_TONGUES := 8
const BODY_QUADS := 1 + BLAZE_TONGUES
# The core FLAME's extra camera-side shift over the crown tongues' plane.
const CORE_AHEAD := 0.03
# BODY FIRE LAYOUT (see the header). Fractions of the body's SCREEN silhouette
# height S (bottom = 0, top = 1) and of its radius r:
#   torso WINDOW   x in +-FIRE_WINDOW_SIDE r, from FIRE_WINDOW_LOW to
#                  FIRE_WINDOW_HIGH of S: no tongue or core cell covers it
#   edge tongues   inner cell edge >= FIRE_EDGE_CLEAR r from the axis (and the
#                  silhouette edge x = +-r always inside the cell); the flank
#                  starts at <= FIRE_FLANK_FROM of S, the shoulder ends
#                  FIRE_SHOULDER_OVER of a tongue above the head and overlaps the
#                  flank by the same share; body tongue class = the smallest whose
#                  height >= FIRE_EDGE_SHARE x S (two tongues then span the edge)
#   foot tongues   feet ON the silhouette's lowest screen point, x = +-FIRE_FOOT_SIDE r
#   crown          tongues at +-FIRE_CROWN_SIDE r plus the core FLAME on the axis,
#                  feet above the window and FIRE_CROWN_SINK of a tongue below
#                  the head's top
const FIRE_WINDOW_SIDE := 0.35
const FIRE_WINDOW_LOW := 0.5
const FIRE_WINDOW_HIGH := 0.74
const FIRE_EDGE_CLEAR := 0.55
const FIRE_FLANK_FROM := 0.15
const FIRE_SHOULDER_OVER := 0.1
const FIRE_EDGE_SHARE := 0.447
const FIRE_FOOT_SIDE := 0.6
const FIRE_CROWN_SIDE := 0.4
const FIRE_CROWN_SINK := 0.5
# A small vertical offset between mirrored tongues (no mirror-image look).
const FIRE_STAGGER := 0.04
# Below this |UP . camera up| (a near top-down view) the layout is clamped.
const MIN_UPRIGHT := 0.2
const MAX_BURNING_BODIES := 32
const MAX_LIVE := MAX_BURNING_BODIES * BODY_QUADS
const MAX_TRANSIENT := 160
const MAX_RIBBONS := 4
const RIBBON_SEGMENTS := 10
# Dragon Breath projectiles drawn from their live bullets (see PLAYTEST REFINEMENTS): at
# most MAX_DRAGON_SHOTS tracked, each one quad plus DRAGON_SHOT_EMBERS specks.
# LEGAL HEADROOM (measured from the shipped data, not a guess): the shotgun's
# trigger floor is minimum_interval 0.45 s; a pellet lives at most
# max_projectile_range / speed = 13.5 / 32 = 0.422 s (< 0.45 s, the shotgun
# never ricochets), so at most ONE trigger's pellets are alive: max_projectiles
# 11 plus the previous trigger's Double Blast follow-up (0.12 s later,
# ceil(0.6 x 11) = 7 pellets) = 18 concurrent incendiary pellets; even a
# one-step overlap of two triggers and two follow-ups is 36. 48 covers every
# legal build. Beyond it (configured non-legal payloads only) a pellet keeps
# its ordinary visible look (counted in dragon_shots_refused), never invisible
# and never drawn twice. Under instance pressure every shot HEAD is written
# before any decorative trailing ember, so embers are dropped first.
const MAX_DRAGON_SHOTS := 48
const DRAGON_SHOT_EMBERS := 2
const MAX_INSTANCES := MAX_LIVE + MAX_TRANSIENT + MAX_RIBBONS * RIBBON_SEGMENTS + MAX_DRAGON_SHOTS * (1 + DRAGON_SHOT_EMBERS)
const MAX_ECHOES := 2
const MAX_AFTERIMAGES := 4
const AFTERIMAGE_PARTS := 4
const HISTORY := 8
# Per-kind transient budgets (see TRANSIENT layer).
const BUDGETS := {Art.Kind.SUN_MUZZLE: 3, Art.Kind.SPARK: 28, Art.Kind.TRACER: 72, Art.Kind.DRAGON_FLASH: 3,
	Art.Kind.EMBER: 40, Art.Kind.SMOKE: 6, Art.Kind.BURST: 12, Art.Kind.ARC: 64, Art.Kind.FAN_SPARK: 36,
	Art.Kind.SWEEP: 96}
# The ONE barrel-tip offset (metres ahead of the eye point along the aim) of the
# Sun muzzle flash AND the Sun shot origin.
const MUZZLE_FORWARD := 0.9
# Dragon muzzle fan: spark streaks per trigger and their spread (degrees).
const FAN_SPARKS := 9
const FAN_HALF_ANGLE := 30.0
const DRAGON_EMBER_GAP := 0.35
# Crossfire cluster: at most this many crossing glints per cluster.
const CLUSTER_GLINTS := 6
# Titan swept band: ring fractions of the real reach and the tile overlap.
const SWEEP_RINGS: Array[float] = [0.46, 0.6, 0.74, 0.88]
const SWEEP_OVERLAP := 0.85
const SWEEP_LIFT := 0.012
const SPARKS_PER_FRAME := 6
# Gravity Core layout.
const RIM_DASHES := 40
const RIM_DASH_LENGTH := 0.3
const MOTES := 18
const MOTE_SECONDS := 1.4
const MOTE_CURL := 1.7
# Last Harvest.
const RIBBON_HEIGHT := 0.06
const RIBBON_STAGE_SECONDS := 1.0 / 6.0
const GUARD_DASHES := 10
const GUARD_RADIUS := 0.62
const AFTERIMAGE_STEP_SECONDS := 0.1
# Titan Scythe.
const ARC_SPACING := 0.55
const ARC_HEIGHT := 0.12
const ECHO_LAGS: Array[int] = [3, 6]
# Small shifts toward the camera so depth-tested upright accents are not
# swallowed by the body they belong to; they never move a gameplay position.
const SPARK_NUDGE := 0.35
const FLAME_NUDGE := 0.5
const CORE_NUDGE := 0.1
# BODY-ATTACHED accents (Dragon Breath body flame and death burst). A fixed
# nudge from a point ON the body's axis ends INSIDE a real capsule (a Tank is
# 0.7 m thick, the tilted camera turns 0.5 m into 0.29 m of horizontal travel),
# so the body's own depth swallowed the whole quad. body_front() returns the
# shift that puts the camera-facing quad on the plane TOUCHING the capsule's
# camera side: `nudge` (radius + BODY_MARGIN) plus `rise` x the camera's
# upward tilt (rise = the top cap's centre above the accent's point). The
# shift runs along the view axis, so the accent keeps its place over the body
# on screen and stays an ordinary depth-tested quad (walls and nearer bodies
# still cover it).
const BODY_MARGIN := 0.1
# The lethal squash widens a corpse to 1.35 x its radius while it still
# flashes (enemy.gd _play_hit_feedback); the death burst clears that width.
const CORPSE_SWELL := 1.35
const BURST_HEIGHT := 0.9
const BOUNDS_MARGIN := 0.25

const MODE_UPRIGHT := 0
const MODE_FLAT := 1
const MODE_STRETCH := 2
const MODE_CROP := 3
const MODE_HEAD := 4
const MODE_TILE := 5
const MODE_MUZZLE_TILE := 6

# Tests only: true keeps every instance out of the buffer (A/B proofs that
# the presentation never feeds back into gameplay).
static var suppress_drawing := false

# SKIN ACCENT: the atlas shader of ultimate_pixel_art.gd plus one RGB
# multiplier (no TIME; built once, shared code, per-instance materials).
const ACCENT_SHADER_CODE := "#define SKIN_ACCENT\n" + Art.SHADER_CODE
static var _accent_shader: Shader = null


class Item:
	var entry: Array = []
	var kind: int = 0
	var variant: int = 0
	var frame: int = 0
	var mode: int = 0
	var point := Vector3.ZERO
	var direction := Vector3.RIGHT
	var length: float = 0.0
	var nudge: float = 0.0
	var rise: float = 0.0
	# UPRIGHT only: metres along the camera's right axis (BODY FIRE tongues).
	var side: float = 0.0


class Burst:
	var kind: int = 0
	var variant: int = 0
	var age: float = 0.0
	var mode: int = 0
	var point := Vector3.ZERO
	var direction := Vector3.RIGHT
	var length: float = 0.0
	var nudge: float = 0.0
	var rise: float = 0.0
	var follow_id: int = 0
	var offset := Vector3.ZERO
	var order: int = 0


class Ribbon:
	var start := Vector3.ZERO
	var finish := Vector3.ZERO
	var open := true
	var age: float = 0.0
	var order: int = 0


class Afterimage:
	var root: Node3D = null
	var parts: Array[MeshInstance3D] = []
	var sprite: Sprite3D = null
	# The player's drawn weapon look frame (Player.weapon_look_view), if any.
	var weapon: Sprite3D = null
	var age: float = -1.0
	var order: int = 0


var loadout: StringName = &""
var _player_id: int = 0
var _clock: float = 0.0
var _order: int = 0
var _serial: int = 0
var _view: MultiMeshInstance3D
var _live: Array[Item] = []
var _live_count: int = 0
var _bursts: Array[Burst] = []
var _ribbons: Array[Ribbon] = []
var _afterimages: Array[Afterimage] = []
var _blade: MeshInstance3D = null
var _echoes: Array[MeshInstance3D] = []
var _history: Array[Transform3D] = []
var _swing_left: float = 0.0
var _echo_step: int = -1
var _spark_frame: int = -1
var _sparks_in_frame: int = 0
var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true
# Tracked Dragon projectiles: bullet instance ids and their REAL spawn points.
var _shot_ids: Array[int] = []
var _shot_origins: Array[Vector3] = []

# Diagnostics (tests / the load fixture; gameplay never reads them).
var spawned := {}
var overflowed := {}
var live_refused: int = 0
var throttled_sparks: int = 0
var peak_live: int = 0
var peak_transient: int = 0
var peak_ribbons: int = 0
var ribbons_started: int = 0
var ribbons_evicted: int = 0
var afterimages_spawned: int = 0
var drawn_instances: int = 0
var clears: int = 0
var bounds_updates: int = 0
var syncs: int = 0
var dragon_shots_tracked: int = 0
var dragon_shots_refused: int = 0
var drawn_dragon_shots: int = 0
var drawn_dragon_embers: int = 0
var clusters_spawned: int = 0
var sweep_tiles: int = 0
# SKIN ACCENT state (see the header); accent_sets counts set_accent calls.
var accent := Color.WHITE
var accent_sets: int = 0
var _accent_view: ShaderMaterial = null
var _accent_crescent: StandardMaterial3D = null


func setup(player: Node3D, loadout_id: StringName) -> void:
	# Read the hand and animated barrel after the actor pose has settled.
	process_priority = 10
	# Call once after add_child (UltimateController.setup). The atlas, shader
	# and quad are built here, at run start (prewarmed, shared).
	_player_id = player.get_instance_id() if player != null else 0
	loadout = loadout_id
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group(GROUP)
	Art.prewarm()
	for kind: int in BUDGETS:
		spawned[kind] = 0
		overflowed[kind] = 0
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_INSTANCES
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "UltimateAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.set_meta(VISUAL_META, loadout_id)
	add_child(_view)


# ------------------------------------------------------------ skin accent --

func set_accent(color: Color) -> void:
	# See SKIN ACCENT. A non-finite colour counts as WHITE.
	var clean := Color.WHITE
	if is_finite(color.r) and is_finite(color.g) and is_finite(color.b):
		clean = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)
	accent = clean
	accent_sets += 1
	if clean.is_equal_approx(Color.WHITE):
		_accent_view = null
		_accent_crescent = null
	else:
		if _accent_shader == null:
			_accent_shader = Shader.new()
			_accent_shader.code = ACCENT_SHADER_CODE
		if _accent_view == null:
			_accent_view = ShaderMaterial.new()
			_accent_view.shader = _accent_shader
			_accent_view.set_shader_parameter(&"atlas", Art.atlas_texture())
		_accent_view.set_shader_parameter(&"accent", clean)
		if _accent_crescent == null:
			_accent_crescent = Art.crescent_material().duplicate() as StandardMaterial3D
		_accent_crescent.albedo_color = clean
	_apply_accent()


func _apply_accent() -> void:
	if _view != null:
		_view.material_override = _accent_view
	var blade := blade_node()
	if blade != null:
		blade.material_override = _accent_crescent
	for echo in _echoes:
		echo.material_override = _accent_crescent


# ------------------------------------------------------------- live layer --

func begin_live() -> void:
	# The running effect rebuilds its live items once per physics step.
	_live_count = 0


func live_upright(kind: int, variant: int, frame: int, point: Vector3, nudge: float = 0.0, rise: float = 0.0,
		side: float = 0.0) -> bool:
	# rise: see body_front() (0 for every accent that is not body-attached).
	# side: metres along the camera's right axis (see BODY FIRE; 0 elsewhere).
	return _add_live(kind, variant, frame, MODE_UPRIGHT, point, Vector3.RIGHT, 0.0, nudge, rise,
		side if is_finite(side) else 0.0)


static func body_silhouette(body_radius: float, body_height: float, upright: float) -> Vector2:
	# (bottom, top) of an upright capsule's SCREEN silhouette in metres along the
	# camera's up axis, relative to the screen position of its feet (see BODY
	# FIRE LAYOUT; upright = view_upright()). Its sides are +-radius.
	var radius := _fire_radius(body_radius)
	var height := _fire_height(radius, body_height)
	var squash := _fire_upright(upright)
	return Vector2(radius * squash - radius, (height - radius) * squash + radius)


static func blaze_class(body_radius: float, body_height: float, upright: float) -> int:
	# The body tongues' size class: the smallest whose two stacked edge tongues
	# span the silhouette's edge without a gap (capped at L; see LAYOUT).
	var silhouette := body_silhouette(body_radius, body_height, upright)
	var span := silhouette.y - silhouette.x
	for size_class in range(Art.BLAZE_SIZES.size()):
		if Art.blaze_height(size_class) >= FIRE_EDGE_SHARE * span:
			return size_class
	return Art.BLAZE_SIZES.size() - 1


static func blaze_slot(body_radius: float, body_height: float, index: int, upright: float) -> Vector3:
	# BODY FIRE LAYOUT of tongue `index` (0 .. BLAZE_TONGUES - 1) in SCREEN
	# metres: (side along the camera's right axis, foot along the camera's up
	# axis relative to the feet's screen point, size class 0 S / 1 M / 2 L).
	# Pure arithmetic (no allocation per frame).
	var radius := _fire_radius(body_radius)
	var silhouette := body_silhouette(body_radius, body_height, upright)
	var low := silhouette.x
	var top := silhouette.y
	var span := top - low
	var body_class := blaze_class(body_radius, body_height, upright)
	var foot_class := maxi(body_class - 1, 0)
	var body_rise := Art.blaze_height(body_class)
	var edge := maxf(FIRE_EDGE_CLEAR * radius + Art.blaze_width(body_class) * 0.5, radius)
	var shoulder := top + FIRE_SHOULDER_OVER * body_rise - body_rise
	var flank := maxf(low, minf(low + FIRE_FLANK_FROM * span, shoulder - (1.0 - FIRE_SHOULDER_OVER) * body_rise))
	match index:
		0, 1:
			var foot_side := FIRE_FOOT_SIDE * radius
			if Art.blaze_height(foot_class) > FIRE_WINDOW_LOW * span:
				# A tall foot tongue on a squat body would reach into the window:
				# its cell moves outward until it clears the window's sides.
				foot_side = maxf(foot_side, FIRE_WINDOW_SIDE * radius + Art.blaze_width(foot_class) * 0.5)
			return Vector3(foot_side if index == 1 else -foot_side, low, float(foot_class))
		2:
			return Vector3(-edge, flank, float(body_class))
		3:
			return Vector3(edge, flank + FIRE_STAGGER, float(body_class))
		4:
			return Vector3(-edge, shoulder + FIRE_STAGGER, float(body_class))
		5:
			return Vector3(edge, shoulder, float(body_class))
		6:
			return Vector3(-FIRE_CROWN_SIDE * radius, blaze_crown(body_radius, body_height, upright), float(foot_class))
	return Vector3(FIRE_CROWN_SIDE * radius, blaze_crown(body_radius, body_height, upright) + FIRE_STAGGER, float(foot_class))


static func blaze_crown(body_radius: float, body_height: float, upright: float) -> float:
	# Screen foot of the crown (tongues 6 / 7 and the core FLAME): above the
	# torso window, sunk half a crown tongue into the head.
	var silhouette := body_silhouette(body_radius, body_height, upright)
	var crown_rise := Art.blaze_height(maxi(blaze_class(body_radius, body_height, upright) - 1, 0))
	return maxf(silhouette.x + FIRE_WINDOW_HIGH * (silhouette.y - silhouette.x), silhouette.y - FIRE_CROWN_SINK * crown_rise)


static func blaze_tongue(body_radius: float, body_height: float, index: int, upright: float = 1.0) -> Vector3:
	# The WORLD placement of tongue `index`: (side along the camera's right
	# axis, lift of its foot above the feet, size class). lift = screen foot /
	# upright: a point that high above the feet shows exactly at that screen
	# height (the gameplay camera is orthographic; the camera-side shift of
	# body_front runs along the view axis and never moves it on screen).
	var slot := blaze_slot(body_radius, body_height, index, upright)
	return Vector3(slot.x, slot.y / _fire_upright(upright), slot.z)


static func blaze_core_lift(body_radius: float, body_height: float, upright: float = 1.0) -> float:
	# The core FLAME's foot (world lift, on the body's axis): it crowns the head
	# between the two crown tongues.
	return blaze_crown(body_radius, body_height, upright) / _fire_upright(upright)


static func _fire_radius(body_radius: float) -> float:
	return clampf(body_radius, 0.05, 4.0) if is_finite(body_radius) else 0.4


static func _fire_height(radius: float, body_height: float) -> float:
	return clampf(body_height, radius * 2.0, 12.0) if is_finite(body_height) else maxf(radius * 2.0, 1.8)


static func _fire_upright(upright: float) -> float:
	return clampf(upright, MIN_UPRIGHT, 1.0) if is_finite(upright) else 1.0


func view_upright() -> float:
	# How tall one metre of an upright body looks on screen: |world UP . the
	# camera's up axis| of the live viewport camera (0.574 for the gameplay
	# camera tilted 55 degrees; 1 = a side view, the fallback without a camera).
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return 1.0
	return _fire_upright(absf(camera.global_basis.orthonormalized().y.y))


static func body_front(body_radius: float, body_height: float, lift: float, swell: float = 1.0) -> Vector2:
	# (nudge, rise) for an upright accent whose point sits `lift` metres above
	# the feet ON the axis of an upright capsule body (see BODY-ATTACHED).
	var radius := clampf(body_radius, 0.05, 4.0) if is_finite(body_radius) else 0.4
	var height := clampf(body_height, radius * 2.0, 12.0) if is_finite(body_height) else maxf(radius * 2.0, 1.8)
	return Vector2(radius * maxf(swell, 1.0) + BODY_MARGIN, maxf(height - radius - lift, 0.0))


func live_flat(kind: int, variant: int, frame: int, point: Vector3, direction: Vector3, length: float = 0.0) -> bool:
	# length > 0 stretches a hairline cell to `length` metres centred on point.
	return _add_live(kind, variant, frame, MODE_STRETCH if length > 0.0 else MODE_FLAT, point, direction, length, 0.0)


func live_head(kind: int, variant: int, frame: int, point: Vector3, direction: Vector3, behind: float) -> bool:
	# HEAD MODE (see PLAYTEST REFINEMENTS): the pivot (head tip) on `point`, at most
	# `behind` metres of the cell drawn behind it (cropped quad and UV).
	return _add_live(kind, variant, frame, MODE_HEAD, point, direction, maxf(behind, 0.0) if is_finite(behind) else 0.0, 0.0)


func _add_live(kind: int, variant: int, frame: int, mode: int, point: Vector3, direction: Vector3, length: float,
		nudge: float, rise: float = 0.0, side: float = 0.0) -> bool:
	if _live_count >= MAX_LIVE or not point.is_finite():
		live_refused += 1
		return false
	if _live_count >= _live.size():
		_live.append(Item.new())
	var item := _live[_live_count]
	item.entry = Art.cell(kind, variant, frame)
	item.kind = kind
	item.variant = variant
	item.frame = frame
	item.mode = mode
	item.point = point
	item.direction = _flat(direction)
	item.length = length
	item.nudge = nudge
	item.rise = rise
	item.side = side
	_live_count += 1
	peak_live = maxi(peak_live, _live_count)
	return true


func show_gravity(center: Vector3, height: float, radius: float, effect_clock: float) -> void:
	# GRAVITY CORE: the small dark core, the open hairline outline of the TRUE
	# radius and dust motes on inward spirals (curved streaks trail them).
	# Positions step at 12 fps on the effect's own clock; nothing is random.
	begin_live()
	live_upright(Art.Kind.CORE, 0, Art.loop_frame(Art.Kind.CORE, effect_clock, Art.SLOW_FPS), center + Vector3.UP * height, CORE_NUDGE)
	var rim_step := floori(maxf(effect_clock, 0.0) * Art.SLOW_FPS)
	var rim_radius := maxf(radius - Art.PIXEL_SIZE * 0.5, 0.1)
	for index in range(RIM_DASHES):
		var slot := posmod(index + rim_step, 4)
		if slot >= 2:
			continue
		var angle := TAU * float(index) / float(RIM_DASHES)
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		live_flat(Art.Kind.RIM, slot, 0, center + radial * rim_radius + Vector3.UP * 0.05,
			Vector3(-radial.z, 0.0, radial.x), RIM_DASH_LENGTH)
	var stepped := floorf(maxf(effect_clock, 0.0) * Art.FPS) / Art.FPS
	for index in range(MOTES):
		var u := fposmod(stepped / MOTE_SECONDS + float(index) * 0.618034, 1.0)
		var at := _mote_point(center, height, radius, index, u)
		var before := _mote_point(center, height, radius, index, maxf(u - 0.07, 0.0))
		live_upright(Art.Kind.MOTE, 2 if u < 0.4 else (1 if u < 0.75 else 0), 0, at)
		if u > 0.07 and u < 0.9:
			var travel := at - before
			live_flat(Art.Kind.STREAK, 0, index % 2, Vector3(before.x, at.y, before.z), travel)


static func _mote_point(center: Vector3, height: float, radius: float, index: int, u: float) -> Vector3:
	# One mote's inward spiral: from the rim to the core, curling as it falls.
	var eased := u * u * (3.0 - 2.0 * u)
	var distance := lerpf(maxf(radius * 0.95, 0.6), 0.45, eased)
	var angle := TAU * float(index) / float(MOTES) + float(index % 3) * 0.4 + MOTE_CURL * eased
	return center + Vector3(cos(angle) * distance, lerpf(0.12, height, eased), sin(angle) * distance)


func show_guard(feet: Vector3, effect_clock: float) -> void:
	# LAST HARVEST: the tight protective rim (appended to the live layer).
	var guard_step := floori(maxf(effect_clock, 0.0) * Art.FPS)
	for index in range(GUARD_DASHES):
		if posmod(index + guard_step, 5) == 0:
			continue
		var angle := TAU * float(index) / float(GUARD_DASHES)
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		live_flat(Art.Kind.GUARD, posmod(index + guard_step, 2), 0, feet + radial * GUARD_RADIUS + Vector3.UP * 0.07,
			Vector3(-radial.z, 0.0, radial.x), 0.26)


# -------------------------------------------------------- transient layer --

func spawn_spark(point: Vector3, variant: int) -> bool:
	# One REAL hit; false when this physics frame's accent quota is used.
	var frame := Engine.get_physics_frames()
	if frame != _spark_frame:
		_spark_frame = frame
		_sparks_in_frame = 0
	if _sparks_in_frame >= SPARKS_PER_FRAME:
		throttled_sparks += 1
		return false
	_sparks_in_frame += 1
	_push(_burst(Art.Kind.SPARK, variant, MODE_UPRIGHT, point, Vector3.RIGHT, 0.0, 0.0, SPARK_NUDGE))
	return true


func spawn_sun_muzzle(origin: Vector3, direction: Vector3) -> void:
	# One per REAL volley, at the barrel tip; follows the shooter.
	var burst := _burst(Art.Kind.SUN_MUZZLE, 0, MODE_FLAT, origin + _flat(direction) * MUZZLE_FORWARD, direction, 0.0, 0.0, 0.0)
	_follow(burst)
	_push(burst)


func spawn_tracer(from: Vector3, to: Vector3, muzzle_aim := Vector3.ZERO) -> void:
	# CROSSFIRE: one tiled strip along a REAL resolved shot line (world fixed).
	var span := to - from
	span.y = 0.0
	var length := span.length()
	if length < 0.05 or not from.is_finite() or not to.is_finite():
		return
	var tracer := _burst(Art.Kind.TRACER, 0, MODE_TILE, (from + to) * 0.5, span, length, 0.0, 0.0)
	if not muzzle_aim.is_zero_approx():
		# The weapon pose is committed after the instant hit. Sample it once
		# on the first draw. Ricochets and impact rays have no barrel offset.
		tracer.mode = MODE_MUZZLE_TILE
		tracer.offset = muzzle_aim
	_push(tracer)


func spawn_dragon_shot(origin: Vector3, direction: Vector3) -> void:
	# DRAGON BREATH: one per REAL trigger. A broad white-hot wedge that turns
	# into a gold spark fan, darker embers left in the cone, two smoke puffs.
	var aim := _flat(direction)
	var side := Vector3(-aim.z, 0.0, aim.x)
	var flash := _burst(Art.Kind.DRAGON_FLASH, 0, MODE_FLAT, origin, aim, 0.0, 0.0, 0.0)
	_follow(flash)
	_push(flash)
	_serial += 1
	for index in range(6):
		var spread := deg_to_rad(-28.0 + 56.0 * float(Art._hash(_serial, index, 5) % 100) / 99.0)
		var reach := 2.2 + 0.7 * float(index)
		var at := origin + aim.rotated(Vector3.UP, spread) * reach
		at.y = origin.y - 0.25 - 0.08 * float(index % 3)
		_push(_burst(Art.Kind.EMBER, 0, MODE_UPRIGHT, at, aim, 0.0, 2.0 / Art.FPS + float(index % 3) / Art.FPS, 0.0))
	for index in range(2):
		var puff := origin + aim * 0.9 + side * (0.45 if index == 0 else -0.45)
		puff.y = origin.y - 0.2
		_push(_burst(Art.Kind.SMOKE, 0, MODE_UPRIGHT, puff, aim, 0.0, 1.0 / Art.FPS + 0.5 * float(index) / Art.SLOW_FPS, 0.0))
	# Dragon shot accent: the GOLDEN FAN. Spark streaks along deterministic rays of the
	# fan, released in three stepped waves so the white-hot flash visibly
	# progresses outward (decoration; the pellets are the only real shots).
	for index in range(FAN_SPARKS):
		var angle := deg_to_rad(-FAN_HALF_ANGLE + 2.0 * FAN_HALF_ANGLE * float(index) / float(FAN_SPARKS - 1))
		var ray := aim.rotated(Vector3.UP, angle)
		var wave := index % 3
		var reach := 1.3 + 0.9 * float(wave) + 0.25 * float(Art._hash(_serial, index, 13) % 3)
		var at := origin + ray * reach
		at.y = origin.y - 0.05 * float(index % 2)
		_push(_burst(Art.Kind.FAN_SPARK, 0, MODE_FLAT, at, ray, 0.0, float(wave) / 24.0, 0.0))


func track_dragon_shot(bullet: Node3D, origin: Vector3) -> bool:
	# DRAGON BREATH: one REAL incendiary pellet, drawn at its LIVE position as a
	# slim glowing projectile (see PLAYTEST REFINEMENTS). The bullet hands its own
	# sphere / shell / particle trail over, so it is never drawn twice.
	if bullet == null or not is_instance_valid(bullet) or not origin.is_finite():
		return false
	_prune_dragon_shots()
	if _shot_ids.size() >= MAX_DRAGON_SHOTS:
		dragon_shots_refused += 1
		return false
	if bullet.has_method(&"hand_over_presentation"):
		bullet.call(&"hand_over_presentation")
	_shot_ids.append(bullet.get_instance_id())
	_shot_origins.append(origin)
	dragon_shots_tracked += 1
	return true


func _prune_dragon_shots() -> void:
	for index in range(_shot_ids.size() - 1, -1, -1):
		var node := instance_from_id(_shot_ids[index]) as Node3D
		if node == null or not node.is_inside_tree() or node.is_queued_for_deletion():
			_shot_ids.remove_at(index)
			_shot_origins.remove_at(index)


func dragon_shot_count() -> int:
	_prune_dragon_shots()
	return _shot_ids.size()


func dragon_shot_records() -> Array[Dictionary]:
	# Tests: {point (live head), origin, direction, behind} of every tracked shot.
	_prune_dragon_shots()
	var result: Array[Dictionary] = []
	for index in range(_shot_ids.size()):
		var node := instance_from_id(_shot_ids[index]) as Node3D
		var raw: Vector3 = node.get("direction")
		var heading := _flat(raw)
		var travelled := maxf((node.global_position - _shot_origins[index]).dot(heading), 0.0)
		result.append({"point": node.global_position, "origin": _shot_origins[index], "direction": heading,
			"behind": minf(travelled, Art.head_reach(Art.Kind.DRAGON_SHOT)), "travelled": travelled})
	return result


func spawn_cross_cluster(impact: Vector3, lines: Array[Dictionary], fizzle: bool) -> void:
	# CROSSFIRE: the crossing lines of ONE real impact cluster ({from, to}, wall
	# clipped by the effect) in stepped layers, a glint on the impact and glints
	# where lines cross near it. A fizzling miss shows the same lines, no hit.
	if not impact.is_finite():
		return
	clusters_spawned += 1
	for index in range(lines.size()):
		var from: Vector3 = lines[index]["from"]
		var to: Vector3 = lines[index]["to"]
		var span := to - from
		span.y = 0.0
		if span.length() < 0.05 or not from.is_finite() or not to.is_finite():
			continue
		_push(_burst(Art.Kind.TRACER, 0, MODE_TILE, (from + to) * 0.5, span, span.length(), float(index % 3) / 96.0, 0.0))
	# The large star belongs exclusively to a confirmed impact.
	var spark := Art.SPARK_CROSS if fizzle else Art.SPARK_IMPACT
	_push(_burst(Art.Kind.SPARK, spark, MODE_UPRIGHT, impact, Vector3.RIGHT, 0.0, 0.0, SPARK_NUDGE))
	if fizzle:
		return
	var glints := 0
	for a in range(lines.size()):
		for b in range(a + 1, lines.size()):
			if glints >= CLUSTER_GLINTS:
				return
			var crossing: Variant = _crossing(lines[a], lines[b])
			if crossing is Vector3 and Vector2((crossing as Vector3).x - impact.x, (crossing as Vector3).z - impact.z).length() > 0.3:
				glints += 1
				_push(_burst(Art.Kind.SPARK, Art.SPARK_CROSS, MODE_UPRIGHT, crossing as Vector3, Vector3.RIGHT, 0.0,
					float(1 + glints % 2) / 24.0, SPARK_NUDGE))


static func _crossing(a: Dictionary, b: Dictionary) -> Variant:
	# The horizontal crossing point of two finite segments, or null.
	var p: Vector3 = a["from"]
	var r: Vector3 = (a["to"] as Vector3) - p
	var q: Vector3 = b["from"]
	var s: Vector3 = (b["to"] as Vector3) - q
	var denominator := r.x * s.z - r.z * s.x
	if absf(denominator) < 0.0001:
		return null
	var t := ((q.x - p.x) * s.z - (q.z - p.z) * s.x) / denominator
	var u := ((q.x - p.x) * r.z - (q.z - p.z) * r.x) / denominator
	if t < 0.0 or t > 1.0 or u < 0.0 or u > 1.0:
		return null
	return p + r * t


func spawn_dragon_burst(center: Vector3, radius: float, reached: Array[Vector3], body_radius: float = 0.0,
		body_height: float = 0.0) -> void:
	# DRAGON BREATH death burst: a small burst at the death point, embers ON
	# the real death radius, and detached ember links to every ignited target.
	# body_radius / body_height = the dead body's REAL capsule (snapshotted with
	# the death point): the burst is drawn in front of the corpse, which still
	# flashes and squashes there for its first frame (see BODY-ATTACHED).
	var burst := _burst(Art.Kind.BURST, 0, MODE_UPRIGHT, center + Vector3.UP * BURST_HEIGHT, Vector3.RIGHT, 0.0, 0.0, SPARK_NUDGE)
	if body_radius > 0.0 and is_finite(body_radius):
		var front := body_front(body_radius, body_height, BURST_HEIGHT, CORPSE_SWELL)
		burst.nudge = maxf(SPARK_NUDGE, front.x)
		burst.rise = front.y
	_push(burst)
	for index in range(12):
		var angle := TAU * float(index) / 12.0
		_push(_burst(Art.Kind.EMBER, 0, MODE_UPRIGHT, center + Vector3(cos(angle), 0.0, sin(angle)) * radius + Vector3.UP * 0.25,
			Vector3.RIGHT, 0.0, 1.0 / Art.FPS, 0.0))
	for target in reached:
		for index in range(3):
			var weight := 0.25 + 0.25 * float(index)
			_push(_burst(Art.Kind.EMBER, 0, MODE_UPRIGHT, center.lerp(target, weight) + Vector3.UP * 0.9, Vector3.RIGHT, 0.0,
				float(index) / Art.FPS, SPARK_NUDGE))


func spawn_titan_swing(center: Vector3, direction: Vector3, reach: float, arc_degrees: float, seconds: float) -> void:
	# TITAN SCYTHE: an OPEN cut arc on the real reach across the real arc,
	# revealed in 12 fps steps the way the blade sweeps (+arc/2 -> -arc/2), and
	# the echo window of this swing. Never a filled floor sector.
	var aim := _flat(direction)
	var half := deg_to_rad(clampf(arc_degrees, 10.0, 360.0) * 0.5)
	var radius := maxf(reach - 0.15, 0.3)
	var count := clampi(ceili(radius * half * 2.0 / ARC_SPACING), 6, int(BUDGETS[Art.Kind.ARC]))
	for index in range(count):
		var angle := half - 2.0 * half * (float(index) + 0.5) / float(count)
		var radial := aim.rotated(Vector3.UP, angle)
		var delay := floorf(clampf(seconds, 0.05, 0.4) * float(index) / float(count) * Art.FPS) / Art.FPS
		_push(_burst(Art.Kind.ARC, 0, MODE_FLAT, Vector3(center.x, center.y + ARC_HEIGHT, center.z) + radial * radius,
			aim.rotated(Vector3.UP, angle - PI * 0.5), 0.0, delay, 0.0))
	# Titan swing: the SWEPT BAND. Three rings of connected stepped stroke
	# tiles inside the same real reach and arc (never beyond either), each tile
	# revealed when the blade passes its angle and fading over 0.3 s, so the
	# band trails the blade through the whole swing. Rings alternate a tiny
	# lift so overlapping tile ends never depth-fight.
	var tile_rect: Rect2i = Art.cell(Art.Kind.SWEEP, 0, 0)[0]
	var tile := float(tile_rect.size.x) * Art.PIXEL_SIZE * SWEEP_OVERLAP
	var sweep_budget := int(BUDGETS[Art.Kind.SWEEP])
	var per_ring := floori(float(sweep_budget) / float(SWEEP_RINGS.size()))
	var placed := 0
	for ring in range(SWEEP_RINGS.size()):
		var ring_radius := radius * SWEEP_RINGS[ring]
		var tiles := clampi(ceili(ring_radius * half * 2.0 / tile), 3, per_ring)
		for index in range(tiles):
			if placed >= sweep_budget:
				break
			var angle := half - 2.0 * half * (float(index) + 0.5) / float(tiles)
			var radial := aim.rotated(Vector3.UP, angle)
			var delay := floorf(clampf(seconds, 0.05, 0.4) * (float(index) + 0.5) / float(tiles) * Art.FPS) / Art.FPS
			var lift := ARC_HEIGHT - 0.04 + SWEEP_LIFT * float((index + ring) % 2)
			placed += 1
			_push(_burst(Art.Kind.SWEEP, 0 if ring == SWEEP_RINGS.size() - 1 else 1, MODE_FLAT,
				Vector3(center.x, center.y + lift, center.z) + radial * ring_radius, aim.rotated(Vector3.UP, angle - PI * 0.5), 0.0,
				delay, 0.0))
	sweep_tiles += placed
	_swing_left = clampf(seconds, 0.05, 0.4) * 1.4 + 0.1


func _burst(kind: int, variant: int, mode: int, point: Vector3, direction: Vector3, length: float, delay: float,
		nudge: float) -> Burst:
	var burst := Burst.new()
	burst.kind = kind
	burst.variant = variant
	burst.mode = mode
	burst.point = point
	burst.direction = _flat(direction)
	burst.length = length
	burst.age = -maxf(delay, 0.0)
	burst.nudge = nudge
	return burst


func _follow(burst: Burst) -> void:
	var shooter := instance_from_id(_player_id) as Node3D
	if shooter != null and shooter.is_inside_tree():
		burst.follow_id = _player_id
		burst.offset = burst.point - shooter.global_position


func _push(burst: Burst) -> void:
	if not burst.point.is_finite():
		return
	var same := 0
	var oldest := -1
	var oldest_any := -1
	for index in range(_bursts.size()):
		if oldest_any < 0 or _bursts[index].order < _bursts[oldest_any].order:
			oldest_any = index
		if _bursts[index].kind != burst.kind:
			continue
		same += 1
		if oldest < 0 or _bursts[index].order < _bursts[oldest].order:
			oldest = index
	if same >= int(BUDGETS.get(burst.kind, 0)) and oldest >= 0:
		_bursts.remove_at(oldest)
		overflowed[burst.kind] = int(overflowed.get(burst.kind, 0)) + 1
	elif _bursts.size() >= MAX_TRANSIENT and oldest_any >= 0:
		var evicted := _bursts[oldest_any].kind
		_bursts.remove_at(oldest_any)
		overflowed[evicted] = int(overflowed.get(evicted, 0)) + 1
	_order += 1
	burst.order = _order
	_bursts.append(burst)
	spawned[burst.kind] = int(spawned.get(burst.kind, 0)) + 1
	peak_transient = maxi(peak_transient, _bursts.size())


# ---------------------------------------------------------------- ribbons --

func ribbon_begin(start: Vector3) -> void:
	# LAST HARVEST: one ribbon per REAL dash, from its real start point.
	ribbon_end()
	if _ribbons.size() >= MAX_RIBBONS:
		_ribbons.remove_at(0)
		ribbons_evicted += 1
	var ribbon := Ribbon.new()
	ribbon.start = start
	ribbon.finish = start
	_order += 1
	ribbon.order = _order
	_ribbons.append(ribbon)
	ribbons_started += 1
	peak_ribbons = maxi(peak_ribbons, _ribbons.size())


func ribbon_extend(to: Vector3) -> void:
	# The body's ACTUAL position after one dash step (walls already applied).
	if not _ribbons.is_empty() and _ribbons[_ribbons.size() - 1].open and to.is_finite():
		_ribbons[_ribbons.size() - 1].finish = to


func ribbon_end() -> void:
	if not _ribbons.is_empty() and _ribbons[_ribbons.size() - 1].open:
		_ribbons[_ribbons.size() - 1].open = false
		_ribbons[_ribbons.size() - 1].age = 0.0


func spawn_afterimage(player: Node3D) -> void:
	# LAST HARVEST: a transient silhouette of the player's ACTUAL visible body
	# (its sprite frame, or its body / weapon meshes) where it stands now.
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	var slot: Afterimage = null
	if _afterimages.size() < MAX_AFTERIMAGES:
		slot = _make_afterimage()
		_afterimages.append(slot)
	else:
		for candidate in _afterimages:
			if slot == null or candidate.order < slot.order:
				slot = candidate
	_order += 1
	slot.order = _order
	slot.age = 0.0
	afterimages_spawned += 1
	var body_sprite := player.get("body_sprite") as AnimatedSprite3D
	for part in slot.parts:
		part.visible = false
	slot.sprite.visible = false
	if body_sprite != null and body_sprite.is_visible_in_tree() and body_sprite.sprite_frames != null:
		slot.sprite.texture = body_sprite.sprite_frames.get_frame_texture(body_sprite.animation, body_sprite.frame)
		slot.sprite.pixel_size = body_sprite.pixel_size
		slot.sprite.offset = body_sprite.offset
		slot.sprite.flip_h = body_sprite.flip_h
		slot.sprite.global_transform = body_sprite.global_transform
		slot.sprite.visible = true
	else:
		var sources: Array[MeshInstance3D] = []
		var body := player.get("body_mesh") as MeshInstance3D
		if body != null and body.is_visible_in_tree() and body.mesh != null:
			sources.append(body)
		var weapon := player.get("weapon_mesh") as Node3D
		if weapon != null and weapon.is_visible_in_tree():
			for node: Node in weapon.find_children("*", "MeshInstance3D", true, false):
				var mesh_node := node as MeshInstance3D
				if mesh_node.mesh != null and mesh_node.is_visible_in_tree() and mesh_node != _blade \
						and sources.size() < AFTERIMAGE_PARTS:
					sources.append(mesh_node)
		for index in range(sources.size()):
			var part := slot.parts[index]
			part.mesh = sources[index].mesh
			part.global_transform = sources[index].global_transform
			part.visible = true
	# A weapon look replaces the code-built weapon meshes: copy its CURRENT
	# frame and pose so the silhouette still holds the weapon actually drawn.
	slot.weapon.visible = false
	var drawn := player.get("weapon_look_view") as AnimatedSprite3D
	if drawn != null and drawn.is_visible_in_tree() and drawn.sprite_frames != null \
			and drawn.sprite_frames.has_animation(drawn.animation):
		slot.weapon.texture = drawn.sprite_frames.get_frame_texture(drawn.animation, drawn.frame)
		slot.weapon.pixel_size = drawn.pixel_size
		slot.weapon.offset = drawn.offset
		slot.weapon.flip_v = drawn.flip_v
		slot.weapon.global_transform = drawn.global_transform
		slot.weapon.visible = true
	_tint_afterimage(slot)


func _make_afterimage() -> Afterimage:
	var slot := Afterimage.new()
	slot.root = Node3D.new()
	slot.root.name = "HarvestAfterimage%d" % _afterimages.size()
	slot.root.set_meta(VISUAL_META, loadout)
	add_child(slot.root)
	for index in range(AFTERIMAGE_PARTS):
		var part := MeshInstance3D.new()
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		part.visible = false
		part.top_level = true
		slot.root.add_child(part)
		slot.parts.append(part)
	slot.sprite = Sprite3D.new()
	slot.sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	slot.sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	slot.sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	slot.sprite.shaded = false
	slot.sprite.top_level = true
	slot.sprite.visible = false
	slot.root.add_child(slot.sprite)
	slot.weapon = Sprite3D.new()
	slot.weapon.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	slot.weapon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	slot.weapon.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	slot.weapon.shaded = false
	slot.weapon.top_level = true
	slot.weapon.visible = false
	slot.root.add_child(slot.weapon)
	return slot


func _tint_afterimage(slot: Afterimage) -> void:
	var step := floori(slot.age / AFTERIMAGE_STEP_SECONDS) if slot.age >= 0.0 else Art.SILHOUETTE_STEPS.size()
	var shown := step < Art.SILHOUETTE_STEPS.size()
	if not shown:
		# Parts are top-level nodes: hide each one explicitly.
		for part in slot.parts:
			part.visible = false
		slot.sprite.visible = false
		slot.weapon.visible = false
		return
	for part in slot.parts:
		part.material_override = Art.silhouette_material(step)
	slot.sprite.modulate = Art.SILHOUETTE_STEPS[step]
	slot.weapon.modulate = Art.SILHOUETTE_STEPS[step]


# ------------------------------------------------------------ titan blade --

func attach_blade(player: Node3D, weapon_scale: float) -> bool:
	# TITAN SCYTHE: the giant spectral crescent on the REAL scythe head. The
	# Player scales its weapon model by weapon_scale; the blade undoes that
	# scale so its texels keep 0.055 m.
	detach_blade(player)
	if player == null or not is_instance_valid(player) or not player.has_method(&"set_ultimate_weapon_overlay"):
		return false
	var blade := MeshInstance3D.new()
	blade.name = "TitanCrescent"
	blade.mesh = Art.crescent_mesh(Art.Kind.CRESCENT, 0, 0)
	blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	blade.scale = Vector3.ONE / maxf(weapon_scale, 0.1)
	blade.set_meta(VISUAL_META, loadout)
	if not bool(player.call(&"set_ultimate_weapon_overlay", blade)):
		return false
	_blade = blade
	_history.clear()
	_swing_left = 0.0
	for index in range(MAX_ECHOES):
		if index >= _echoes.size():
			var echo := MeshInstance3D.new()
			echo.name = "TitanEcho%d" % index
			echo.mesh = Art.crescent_mesh(Art.Kind.ECHO, index, 0)
			echo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			echo.top_level = true
			echo.visible = false
			echo.set_meta(VISUAL_META, loadout)
			add_child(echo)
			_echoes.append(echo)
	_apply_accent()
	return true


func detach_blade(player: Node3D) -> void:
	if player != null and is_instance_valid(player) and player.has_method(&"set_ultimate_weapon_overlay") and _blade != null:
		player.call(&"set_ultimate_weapon_overlay", null)
	_blade = null
	_history.clear()
	_swing_left = 0.0
	for echo in _echoes:
		echo.visible = false


func _advance_blade(step_seconds: float) -> void:
	if _blade == null or not is_instance_valid(_blade) or not _blade.is_inside_tree():
		return
	_blade.mesh = Art.crescent_mesh(Art.Kind.CRESCENT, 0, Art.loop_frame(Art.Kind.CRESCENT, _clock, Art.SLOW_FPS))
	_history.push_front(_blade.global_transform)
	if _history.size() > HISTORY:
		_history.resize(HISTORY)
	_swing_left = maxf(0.0, _swing_left - step_seconds)
	var step := floori(_clock * Art.FPS)
	if step == _echo_step and _swing_left > 0.0:
		return
	_echo_step = step
	for index in range(_echoes.size()):
		var lag: int = ECHO_LAGS[index]
		var shown := _swing_left > 0.0 and lag < _history.size()
		_echoes[index].visible = shown
		if shown:
			_echoes[index].global_transform = _history[lag]


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step (see CLOCK).
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	for index in range(_bursts.size() - 1, -1, -1):
		var burst := _bursts[index]
		burst.age += step_seconds
		if burst.age >= Art.transient_seconds(burst.kind):
			_bursts.remove_at(index)
	for index in range(_ribbons.size() - 1, -1, -1):
		var ribbon := _ribbons[index]
		if ribbon.open:
			continue
		ribbon.age += step_seconds
		if ribbon.age >= RIBBON_STAGE_SECONDS * float(Art.RIBBON_STAGES):
			_ribbons.remove_at(index)
	for slot in _afterimages:
		if slot.age >= 0.0:
			slot.age += step_seconds
			if slot.age >= AFTERIMAGE_STEP_SECONDS * float(Art.SILHOUETTE_STEPS.size()):
				slot.age = -1.0
			_tint_afterimage(slot)
	_advance_blade(step_seconds)


func clear() -> void:
	# Travel, secured finale, run result and the natural end of an effect:
	# every live item, flipbook, ribbon, afterimage and echo ends now.
	_live_count = 0
	_bursts.clear()
	_ribbons.clear()
	_swing_left = 0.0
	for slot in _afterimages:
		slot.age = -1.0
		_tint_afterimage(slot)
	for echo in _echoes:
		echo.visible = false
	_spark_frame = -1
	_sparks_in_frame = 0
	_shot_ids.clear()
	_shot_origins.clear()
	clears += 1
	_sync()


func clear_live() -> void:
	_live_count = 0


# ------------------------------------------------------------------- draw --

func _process(_delta: float) -> void:
	_sync()


func refresh() -> void:
	# Tests / fixtures: copy the current state into the instance buffer now.
	_sync()


func _sync() -> void:
	if _view == null:
		return
	syncs += 1
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or suppress_drawing:
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		return
	var facing := camera.global_basis.orthonormalized()
	var anchor := instance_from_id(_player_id) as Node3D
	if anchor != null and anchor.is_inside_tree():
		_view.global_transform = Transform3D(Basis.IDENTITY, anchor.global_position)
	var world_to_view := _view.global_transform.affine_inverse()
	var index := 0
	_box_empty = true
	# How far the view axis points upward: the share of a body's height that
	# stands between a body-attached accent and the camera (see BODY-ATTACHED).
	var tilt := maxf(facing.z.y, 0.0)
	for live_index in range(_live_count):
		var item := _live[live_index]
		_write(multimesh, index, item.entry, item.mode, item.point, item.direction, item.length, item.nudge + item.rise * tilt,
			facing, world_to_view, item.side)
		index += 1
	var sampled_aim := Vector3.ZERO
	var tip := Vector3.ZERO
	for burst in _bursts:
		var frame := Art.frame_at(burst.kind, burst.age)
		if frame < 0 or index >= MAX_INSTANCES:
			continue
		var point := burst.point
		if burst.mode == MODE_MUZZLE_TILE:
			burst.mode = MODE_TILE
			if anchor != null and anchor.has_method(&"visual_muzzle") and tilt > 0.01:
				var half_leg := burst.direction * (0.5 * burst.length)
				var start := point - half_leg
				if sampled_aim != burst.offset:
					sampled_aim = burst.offset
					tip = anchor.call(&"visual_muzzle", sampled_aim, Vector3.INF)
				if tip.is_finite():
					# Project onto the shot plane along the orthographic camera.
					# Keep the real endpoint and never reverse a point-blank leg.
					var muzzle := tip + facing.z * ((start.y - tip.y) / tilt)
					var span := point + half_leg - muzzle
					if span.dot(burst.direction) > 0.05:
						burst.point = muzzle + span * 0.5
						burst.length = span.length()
						burst.direction = span / burst.length
						point = burst.point
		if burst.follow_id != 0:
			var shooter := instance_from_id(burst.follow_id) as Node3D
			if shooter != null and shooter.is_inside_tree():
				point = shooter.global_position + burst.offset
				if burst.kind in [Art.Kind.SUN_MUZZLE, Art.Kind.DRAGON_FLASH] and shooter.has_method(&"visual_muzzle"):
					point = shooter.call(&"visual_muzzle", burst.direction, point)
		_write(multimesh, index, Art.cell(burst.kind, burst.variant, frame), burst.mode, point, burst.direction, burst.length,
			burst.nudge + burst.rise * tilt, facing, world_to_view)
		index += 1
	for ribbon in _ribbons:
		index = _write_ribbon(multimesh, index, ribbon, facing, world_to_view)
	index = _write_dragon_shots(multimesh, index, facing, world_to_view)
	multimesh.visible_instance_count = index
	drawn_instances = index
	_apply_bounds()


func ribbon_stage(ribbon: Ribbon) -> int:
	if ribbon.open:
		return 0
	return clampi(floori(ribbon.age / RIBBON_STAGE_SECONDS), 0, Art.RIBBON_STAGES - 1)


func _write_ribbon(multimesh: MultiMesh, index: int, ribbon: Ribbon, facing: Basis, world_to_view: Transform3D) -> int:
	# A continuous row of segments from the dash start to its current end; the
	# width grows from the tail (start) to the head. The last segment is CROPPED
	# (quad and UV) so texels are never stretched.
	var span := ribbon.finish - ribbon.start
	span.y = 0.0
	var total := span.length()
	if total < 0.02:
		return index
	var heading := span / total
	var segment := float(Art.RIBBON_LENGTH) * Art.PIXEL_SIZE
	var count := mini(ceili(total / segment), RIBBON_SEGMENTS)
	var stage := ribbon_stage(ribbon)
	for part in range(count):
		if index >= MAX_INSTANCES:
			break
		var from := segment * float(part)
		var length := minf(segment, total - from)
		var width_index := clampi(floori(float(Art.RIBBON_WIDTHS) * (float(part) + 1.0) / float(maxi(count, 1))), 0,
			Art.RIBBON_WIDTHS - 1)
		var at := ribbon.start + heading * from
		at.y = ribbon.start.y + RIBBON_HEIGHT
		_write(multimesh, index, Art.cell(Art.Kind.RIBBON, width_index, stage), MODE_CROP, at, heading, length, 0.0, facing,
			world_to_view)
		index += 1
	return index


func _write_dragon_shots(multimesh: MultiMesh, index: int, facing: Basis, world_to_view: Transform3D) -> int:
	# Every tracked incendiary pellet at its LIVE position (HEAD MODE: never
	# drawn behind its real spawn point) plus trailing ember specks that also
	# stay on the travelled segment.
	# Pass 1 = every shot HEAD, pass 2 = the decorative embers (dropped FIRST
	# when the buffer is short; see LEGAL HEADROOM).
	_prune_dragon_shots()
	drawn_dragon_shots = 0
	drawn_dragon_embers = 0
	var reach := Art.head_reach(Art.Kind.DRAGON_SHOT)
	var flicker := Art.loop_frame(Art.Kind.DRAGON_SHOT, _clock)
	for slot in range(_shot_ids.size()):
		if index >= MAX_INSTANCES:
			break
		var node := instance_from_id(_shot_ids[slot]) as Node3D
		var raw: Vector3 = node.get("direction")
		var heading := _flat(raw)
		var head := node.global_position
		var travelled := maxf((head - _shot_origins[slot]).dot(heading), 0.0)
		var frame := posmod(flicker + _shot_ids[slot], 2)
		_write(multimesh, index, Art.cell(Art.Kind.DRAGON_SHOT, 0, frame), MODE_HEAD, head, heading, travelled, 0.0, facing,
			world_to_view)
		index += 1
		drawn_dragon_shots += 1
	for slot in range(_shot_ids.size()):
		if index >= MAX_INSTANCES:
			break
		var node := instance_from_id(_shot_ids[slot]) as Node3D
		var raw: Vector3 = node.get("direction")
		var heading := _flat(raw)
		var head := node.global_position
		var travelled := maxf((head - _shot_origins[slot]).dot(heading), 0.0)
		var frame := posmod(flicker + _shot_ids[slot], 2)
		for ember in range(DRAGON_SHOT_EMBERS):
			var back := reach + DRAGON_EMBER_GAP * float(ember + 1)
			if index >= MAX_INSTANCES or travelled < back + 0.1:
				break
			var side := Vector3(-heading.z, 0.0, heading.x) * (0.08 if (ember + frame) % 2 == 0 else -0.08)
			_write(multimesh, index, Art.cell(Art.Kind.EMBER, 0, (ember + frame) % 2), MODE_UPRIGHT,
				head - heading * back + side + Vector3.DOWN * 0.1 * float(ember), heading, 0.0, 0.0, facing, world_to_view)
			index += 1
			drawn_dragon_embers += 1
	return index


func _write(multimesh: MultiMesh, index: int, entry: Array, mode: int, point: Vector3, direction: Vector3, length: float,
		nudge: float, facing: Basis, world_to_view: Transform3D, side: float = 0.0) -> void:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv] (Art.cell). UPRIGHT:
	# a camera-facing quad with its pivot texel on `point`. FLAT: the cell's +x
	# along `direction` in the horizontal plane (STRETCH: `length` metres centred
	# on point; CROP: `length` metres from point, UV cropped to match).
	if entry.size() < 3:
		var hidden := world_to_view * Transform3D(Basis.from_scale(Vector3.ZERO), point)
		multimesh.set_instance_transform(index, hidden)
		_grow_box(hidden.origin, Vector3.ZERO)
		return
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * Art.PIXEL_SIZE
	var height := float(rect.size.y) * Art.PIXEL_SIZE
	var right := facing.x
	var up := facing.y
	var normal := facing.z
	var center := point
	if mode == MODE_UPRIGHT:
		center += right * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE + side) \
			+ up * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE) + normal * nudge
	else:
		right = direction
		up = Vector3.UP.cross(direction)
		normal = Vector3.UP
		match mode:
			MODE_TILE:
				width = maxf(length, 0.01)
				uv.size.x = -uv.size.x
			MODE_STRETCH:
				width = maxf(length, 0.01)
			MODE_CROP:
				var natural := width
				width = clampf(length, 0.01, natural)
				uv.size.x *= width / natural
				center += right * (width * 0.5)
			MODE_HEAD:
				# Pivot = head tip; only `length` metres behind it are drawn (the
				# TAIL side of quad and UV is cropped), the texels ahead stay.
				var full := width
				var ahead := maxf(float(rect.size.x) - pivot.x, 0.0) * Art.PIXEL_SIZE
				var behind := clampf(length, 0.0, pivot.x * Art.PIXEL_SIZE)
				width = maxf(behind + ahead, 0.001)
				var keep := clampf(width / full, 0.0, 1.0)
				uv.position.x += uv.size.x * (1.0 - keep)
				uv.size.x *= keep
				center += right * ((ahead - behind) * 0.5) + up * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE)
			_:
				center += right * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE) \
					+ up * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE)
	var local := world_to_view * Transform3D(Basis(right * width, up * height, normal), center)
	multimesh.set_instance_transform(index, local)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	_grow_box(local.origin, (local.basis.x * 0.5).abs() + (local.basis.y * 0.5).abs())


func _grow_box(center: Vector3, extent: Vector3) -> void:
	var low := center - extent
	var high := center + extent
	if _box_empty:
		_box_min = low
		_box_max = high
		_box_empty = false
		return
	_box_min = _box_min.min(low)
	_box_max = _box_max.max(high)


func _apply_bounds() -> void:
	if _box_empty or not _box_min.is_finite() or not _box_max.is_finite():
		return
	var box := AABB(_box_min, _box_max - _box_min).grow(BOUNDS_MARGIN)
	if box != _view.custom_aabb:
		_view.custom_aabb = box
		bounds_updates += 1


static func _flat(direction: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	return flat.normalized() if flat.length_squared() > 0.000001 and flat.is_finite() else Vector3.RIGHT


# ------------------------------------------------------------ diagnostics --

func clock() -> float:
	return _clock


func live_count(kind: int = -1) -> int:
	if kind < 0:
		return _live_count
	var count := 0
	for index in range(_live_count):
		if _live[index].kind == kind:
			count += 1
	return count


func transient_count(kind: int = -1) -> int:
	if kind < 0:
		return _bursts.size()
	var count := 0
	for burst in _bursts:
		if burst.kind == kind:
			count += 1
	return count


func ribbon_count() -> int:
	return _ribbons.size()


func afterimage_count() -> int:
	var count := 0
	for slot in _afterimages:
		if slot.age >= 0.0:
			count += 1
	return count


func echo_count() -> int:
	var count := 0
	for echo in _echoes:
		if echo.visible:
			count += 1
	return count


func has_content() -> bool:
	return _live_count > 0 or not _bursts.is_empty() or not _ribbons.is_empty() or afterimage_count() > 0 \
		or (_blade != null and is_instance_valid(_blade)) or dragon_shot_count() > 0


func live_items() -> Array[Dictionary]:
	# Plain copies of the live layer (tests).
	var result: Array[Dictionary] = []
	for index in range(_live_count):
		var item := _live[index]
		result.append({"kind": item.kind, "variant": item.variant, "frame": item.frame, "mode": item.mode, "point": item.point,
			"direction": item.direction, "length": item.length, "side": item.side, "nudge": item.nudge, "rise": item.rise})
	return result


func transients() -> Array[Dictionary]:
	# Plain copies of the one-shot flipbooks with their current frame (tests).
	var result: Array[Dictionary] = []
	for burst in _bursts:
		result.append({"kind": burst.kind, "variant": burst.variant, "age": burst.age, "mode": burst.mode, "point": burst.point,
			"direction": burst.direction, "length": burst.length, "order": burst.order, "frame": Art.frame_at(burst.kind, burst.age)})
	return result


func ribbons() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for ribbon in _ribbons:
		result.append({"start": ribbon.start, "finish": ribbon.finish, "open": ribbon.open, "age": ribbon.age,
			"stage": ribbon_stage(ribbon), "order": ribbon.order})
	return result


func afterimages() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for slot in _afterimages:
		if slot.age < 0.0:
			continue
		var at := slot.sprite.global_position if slot.sprite.visible else slot.parts[0].global_position
		result.append({"age": slot.age, "step": floori(slot.age / AFTERIMAGE_STEP_SECONDS), "order": slot.order, "point": at,
			"node": slot.root})
	return result


func blade_node() -> MeshInstance3D:
	return _blade if _blade != null and is_instance_valid(_blade) and not _blade.is_queued_for_deletion() else null


func echo_nodes() -> Array[MeshInstance3D]:
	return _echoes


func view_node() -> MultiMeshInstance3D:
	return _view


func visual_nodes() -> Array[Node3D]:
	# Every node that currently shows something of this Ultimate.
	var result: Array[Node3D] = []
	if _view != null and (_live_count > 0 or not _bursts.is_empty() or not _ribbons.is_empty() or dragon_shot_count() > 0):
		result.append(_view)
	var blade := blade_node()
	if blade != null:
		result.append(blade)
	for echo in _echoes:
		if echo.visible:
			result.append(echo)
	for slot in _afterimages:
		if slot.age >= 0.0:
			result.append(slot.root)
	return result


func snapshot() -> Dictionary:
	return {"loadout": loadout, "live": _live_count, "transient": _bursts.size(), "ribbons": _ribbons.size(),
		"afterimages": afterimage_count(), "echoes": echo_count(), "blade": blade_node() != null, "spawned": spawned.duplicate(),
		"overflowed": overflowed.duplicate(), "live_refused": live_refused, "throttled_sparks": throttled_sparks,
		"peak_live": peak_live, "peak_transient": peak_transient, "peak_ribbons": peak_ribbons,
		"ribbons_started": ribbons_started, "ribbons_evicted": ribbons_evicted, "afterimages_spawned": afterimages_spawned,
		"drawn": drawn_instances, "clears": clears, "clock": _clock, "dragon_shots": _shot_ids.size(),
		"dragon_shots_tracked": dragon_shots_tracked, "dragon_shots_refused": dragon_shots_refused,
		"drawn_dragon_shots": drawn_dragon_shots, "drawn_dragon_embers": drawn_dragon_embers,
		"clusters": clusters_spawned, "sweep_tiles": sweep_tiles}
