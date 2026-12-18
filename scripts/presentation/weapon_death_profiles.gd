extends RefCounted

# ---------------------------------------------------------------------------
# WeaponDeathProfiles: the ONE shared, PURE presentation selector and the
# private frozen profile table of the weapon-dependent Walker deaths
# (docs/ARCHITECTURE.md "Weapon-dependent death presentation"). Preloaded,
# static only: no node, no autoload, no RNG, no clock, no damage, no reward.
#
# SELECTION (decide / select): a profile is chosen ONLY from the FROZEN
# DeathContext of a genuine death plus one frozen victim fact (walker_body,
# computed by Enemy at the lethal hit). Never from the player's current weapon
# or character, never from an earlier non-lethal hit (Enemy resets the visual
# attribution on EVERY accepted hit), never from the generic damage kind alone.
#   out of scope   not the ordinary base Walker (definition id &"walker" of the
#                  shipped walker.tres, the base enemy.gd body, not elite, not
#                  a cure carrier, not a boss): Runner / Tank / Bloated /
#                  Scarab / Jackal / Vulture / Scorpion / specialists / bosses
#                  keep their own death presentation untouched
#   PISTOL         killing kind PROJECTILE; the killing hit is a migrated
#                  PLAYER-source provenance (known id, not the legacy bridge)
#                  with weapon key &"pistol" and a bullet attack key; the hint
#                  repeats the SAME weapon / attack keys and flight id (the
#                  same physical bullet; a pierce / ricochet of that bullet
#                  keeps its honest shot identity)
#   SHOTGUN        the same with weapon key &"shotgun" (a pellet of a real
#                  shotgun trigger, primary or Double Blast follow-up)
#   SCYTHE         killing kind MELEE; the killing hit is the legacy PLAYER
#                  melee bridge (or a future migrated player-source melee with
#                  the same key) and the hint names the scythe's stable key
#                  &"saber" (the scythe resource keeps that file name) with a
#                  scythe swing / Whirlwind attack key, frozen at the swing
#   trial Runner   OPT-IN ONLY (decide / select `trial_runner`, default
#                  false): the ordinary base Runner (runner.tres) of the
#                  zombie variant trial (scripts/presentation/actors/
#                  zombie_variant.gd) whose AUTHORED death sheet is
#                  registered. Enemy passes true only for such a body; every
#                  source / provenance / hint check below applies unchanged.
#                  Without it a Runner stays out of scope exactly as before.
#   fallback NONE  everything else: unknown / legacy NONE, bleed, burn,
#                  passive, Ultimate, Powder blast, shrapnel, trail, impact,
#                  enemy / environment / death-poison kills, a missing or
#                  mismatching hint, an unknown weapon key. The victim keeps
#                  the EXISTING lethal flash + squash (enemy.gd).
#
# PRIVATE FROZEN PROFILES (constants; never data, never mutated)
#   profile   pieces  lifetime   look
#   PISTOL      5      0.80 s    short DIRECTED burst on the exit side, small
#                                visual recoil (0.12 m along the shot) and a
#                                collapse to a heap, 2 drops, a small pool
#   SHOTGUN    12      0.95 s    stronger WIDE burst (two sprays), a bursting
#                                silhouette (cracked body -> ragged stump), 5
#                                detached body fragments, 2 drops, a wide pool
#                                and a spatter streak along the shot
#   SCYTHE      8      1.00 s    a clear slash line + blood arc, the body SPLIT
#                                (upper half slides along the cut and falls,
#                                lower half buckles), 2 gush drops, a pool and
#                                a blood streak along the cut line
#   Every piece count <= MAX_PIECES_PER_DEATH (12); every lifetime <=
#   MAX_LIFETIME (1.0 active second). The last FADE_SECONDS show the dithered
#   FADE art; then the record retires (no permanent decal).
#
# RUN BOUNDS (enforced by WeaponDeathFx): MAX_RECORDS 32 live deaths and
# MAX_PIECES 256 reserved pieces; a full pool evicts its OLDEST decoration.
#
# MOTION (piece): every piece is a PURE function of (profile, index, age,
# seed, frozen direction, camera right / up). Recoil, slides, falls and
# fragment flights are visual offsets from the FROZEN ground point only; they
# never move, query or touch a gameplay actor, never cast a ray and never draw
# from a gameplay RNG. Cosmetic variation comes from noise(seed, n): an
# integer hash of frozen values (victim id, attack id, profile).
#
# DEATH ART (docs/ARCHITECTURE.md "Actor presentation", death art): which
# pieces of a selected profile match the victim's LOOK. The Walker resolves
# its art mode ONCE when its appearance is bound (spawn time, resolve_art):
#   ART_BUILT_IN      every piece, the built-in red Walker body pieces
#                     included (the shipped default; only while the built-in
#                     capsule body is shown)
#   ART_BLOOD_ONLY    art-free blood only (bursts, drops, pools, streaks,
#                     slash, arc); never a body or fragment piece, so no red
#                     capsule piece is ever drawn over custom art; the body
#                     keeps its regular death pose
#   ART_AUTHORED      body-family and fragment pieces from a REGISTERED
#                     ActorDeathArt sheet (WeaponDeathFx.register_death_art),
#                     blood from the shared atlas; a missing region skips
#                     that piece
#   ART_REGULAR_POSE  no weapon-dependent pieces; the regular death pose
# The mode (and the registered sheet key) are frozen into the admitted
# record, so a running effect keeps the look captured at the lethal hit.
# Profile selection, bounds, lifetimes and motion are identical for every
# mode; only drawing is filtered.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const Art := preload("res://scripts/presentation/weapon_death_art.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

const NONE := 0
const PISTOL := 1
const SHOTGUN := 2
const SCYTHE := 3
const PROFILE_NAMES := {NONE: &"fallback", PISTOL: &"pistol", SHOTGUN: &"shotgun", SCYTHE: &"scythe"}

# Scope (see SELECTION).
const WALKER_ID := &"walker"
const WALKER_DEFINITION_PATH := "res://data/enemies/walker.tres"
const BASE_ENEMY_SCRIPT_PATH := "res://scripts/enemies/enemy.gd"
# The opt-in trial Runner (see SELECTION, trial Runner).
const RUNNER_ID := &"runner"
const RUNNER_DEFINITION_PATH := "res://data/enemies/runner.tres"
# Stable weapon keys (HitProvenance.weapon_key_for: the resource file names).
const PISTOL_KEY := &"pistol"
const SHOTGUN_KEY := &"shotgun"
const SCYTHE_KEY := &"saber"
const PROJECTILE_ATTACKS := [HitProvenance.ATTACK_PRIMARY_SHOT, HitProvenance.ATTACK_FOLLOW_UP_SHOT]
const SCYTHE_ATTACKS := [DeathVisualHint.ATTACK_SCYTHE_SWING, DeathVisualHint.ATTACK_SCYTHE_WHIRLWIND]

# Decision reasons (diagnostics and tests only).
const REASON_SELECTED := &"selected"
const REASON_NO_CONTEXT := &"no_context"
const REASON_OUT_OF_SCOPE := &"out_of_scope"
const REASON_NO_KILLING_HIT := &"no_killing_hit"
const REASON_NO_VISUAL := &"no_visual"
const REASON_KIND_MISMATCH := &"kind_mismatch"
const REASON_NOT_PLAYER := &"not_player"
const REASON_IDENTITY_MISMATCH := &"identity_mismatch"
const REASON_UNKNOWN_WEAPON := &"unknown_weapon"
const REASON_INDIRECT := &"indirect_kind"

# Death art modes (see DEATH ART). ART_BUILT_IN is the shipped default.
const ART_BUILT_IN := 0
const ART_BLOOD_ONLY := 1
const ART_AUTHORED := 2
const ART_REGULAR_POSE := 3
const ART_NAMES := {ART_BUILT_IN: &"built_in", ART_BLOOD_ONLY: &"blood_only", ART_AUTHORED: &"authored",
	ART_REGULAR_POSE: &"regular_pose"}
# ActorAppearance.DeathArt values (AUTO, BUILT_IN_WALKER, BLOOD_ONLY,
# REGULAR_POSE, AUTHORED), mirrored here so this file needs no class lookup.
const APPEARANCE_AUTO := 0
const APPEARANCE_BUILT_IN_WALKER := 1
const APPEARANCE_BLOOD_ONLY := 2
const APPEARANCE_REGULAR_POSE := 3
const APPEARANCE_AUTHORED := 4

# Run bounds (see RUN BOUNDS).
const MAX_RECORDS := 32
const MAX_PIECES := 256
const MAX_PIECES_PER_DEATH := 12
const MAX_LIFETIME := 1.0
const FADE_SECONDS := 0.25
# Private frozen profile table (see PRIVATE FROZEN PROFILES).
const PIECES := {PISTOL: 5, SHOTGUN: 12, SCYTHE: 8}
const LIFETIMES := {PISTOL: 0.8, SHOTGUN: 0.95, SCYTHE: 1.0}

# Shared geometry (metres). The base Walker capsule (walker.tres).
const WALKER_RADIUS := 0.45
const WALKER_HEIGHT := 1.8
# Stylized (snappy) pixel gravity: every thrown piece lands well before the
# FADE window (worst case about 0.56 s for a fragment).
const GRAVITY := 18.0
# Flat decals float this far above the frozen ground point (no z-fight).
const GROUND_LIFT := 0.04
# Sanitizing bound of a request point (any |coordinate| beyond is refused).
const MAX_COORDINATE := 1.0e6
# Pistol recoil / collapse.
const RECOIL := 0.12
const RECOIL_SECONDS := 0.1
const FALL_SLIDE := 0.22
const PISTOL_FRAMES := [0.07, 0.15, 0.26]
const PISTOL_DEPTH := [0.9, 0.8, 0.5, 0.2]
# Shotgun stump.
const STUMP_FRAMES := [0.05, 0.18, 0.36]
const STUMP_DEPTH := [0.9, 0.55, 0.4, 0.2]
const STUMP_RECOIL := 0.08
# Scythe halves.
const TOP_FRAMES := [0.08, 0.2, 0.34]
const TOP_DEPTH := [1.3, 1.1, 0.7, 0.25]
const BOTTOM_FRAMES := [0.16, 0.32]
const BOTTOM_DEPTH := [0.45, 0.35, 0.2]
const TOP_SLIDE := 0.12
const TOP_FALL := 0.5
# Burst / slash / arc timing (seconds per frame).
const FLASH_FRAME := 1.0 / 24.0
const SLASH_FRAME := 0.05
const ARC_FRAME := 0.07
const ARC_DELAY := 0.02
const SECONDARY_DELAY := 0.04
const STREAK_DELAY := 0.06
# Resting heights of natural pieces (their cell centre above the ground; see
# WeaponDeathArt: the lower texels meet the floor, nothing sinks into it).
const FRAGMENT_REST := 0.19
const DROP_REST := 0.11
# Fragment launch heights per shape (head, arm, torso, leg, gib).
const FRAGMENT_HEIGHTS := [1.55, 1.2, 1.1, 0.7, 1.0]


# One drawn piece of a death (a reusable out-parameter: the renderer keeps ONE
# instance and refills it per piece; nothing is allocated per frame).
class Piece:
	var kind: int = 0
	var variant: int = 0
	var frame: int = 0
	# Flat ground decal (basis on the floor, long axis = axis).
	var flat := false
	# true: the cell centre is the WORLD point ground + offset (a flying or
	# resting piece). false: screen-relative body piece: its centre sits at
	# `screen` metres up the camera's screen axis from ground + offset while
	# its depth is that of a body point `depth_y` metres above the ground.
	var natural := true
	var offset := Vector3.ZERO
	var depth_y: float = 0.0
	var screen: float = 0.0
	var axis := Vector3.RIGHT

	func reset() -> void:
		kind = 0
		variant = 0
		frame = 0
		flat = false
		natural = true
		offset = Vector3.ZERO
		depth_y = 0.0
		screen = 0.0
		axis = Vector3.RIGHT


# --------------------------------------------------------------- selector --

static func decide(context: DeathContext, walker_body: bool, trial_runner: bool = false) -> Array:
	# [profile, reason] for ONE genuine death (see SELECTION). Pure.
	# `trial_runner` (opt-in) only ever admits the Runner definition id; the
	# Walker rule and every later check are unchanged.
	if context == null or not context.is_valid():
		return [NONE, REASON_NO_CONTEXT]
	var walker_scope := walker_body and context.definition_id == WALKER_ID
	var runner_scope := trial_runner and context.definition_id == RUNNER_ID
	if not walker_scope and not runner_scope:
		return [NONE, REASON_OUT_OF_SCOPE]
	var hit := context.get_killing_hit()
	if hit == null or not hit.is_valid():
		return [NONE, REASON_NO_KILLING_HIT]
	var hint := context.get_visual_hint()
	if hint == null or not hint.is_valid():
		return [NONE, REASON_NO_VISUAL]
	if hint.damage_kind != context.cause or hit.damage_kind != context.cause:
		return [NONE, REASON_KIND_MISMATCH]
	match context.cause:
		DamageSource.PROJECTILE:
			if not hit.is_player_source():
				return [NONE, REASON_NOT_PLAYER]
			if not hit.has_weapon_key() or not PROJECTILE_ATTACKS.has(hit.attack_key) or hit.weapon_key != hint.weapon_key \
					or hit.attack_key != hint.attack_key or hit.flight_id != hint.flight_id or hit.flight_id == 0:
				return [NONE, REASON_IDENTITY_MISMATCH]
			if hit.weapon_key == PISTOL_KEY:
				return [PISTOL, REASON_SELECTED]
			if hit.weapon_key == SHOTGUN_KEY:
				return [SHOTGUN, REASON_SELECTED]
			return [NONE, REASON_UNKNOWN_WEAPON]
		DamageSource.MELEE:
			var legacy_player := hit.legacy_bridge and hit.legacy_player_family
			if not legacy_player and not hit.is_player_source():
				return [NONE, REASON_NOT_PLAYER]
			if not hit.legacy_bridge and hit.has_weapon_key() and hit.weapon_key != hint.weapon_key:
				return [NONE, REASON_IDENTITY_MISMATCH]
			if hint.weapon_key != SCYTHE_KEY or not SCYTHE_ATTACKS.has(hint.attack_key):
				return [NONE, REASON_UNKNOWN_WEAPON]
			return [SCYTHE, REASON_SELECTED]
	return [NONE, REASON_INDIRECT]


static func select(context: DeathContext, walker_body: bool, trial_runner: bool = false) -> int:
	return int(decide(context, walker_body, trial_runner)[0])


static func is_profile(profile: int) -> bool:
	return profile == PISTOL or profile == SHOTGUN or profile == SCYTHE


static func piece_count(profile: int) -> int:
	return mini(int(PIECES.get(profile, 0)), MAX_PIECES_PER_DEATH)


static func lifetime(profile: int) -> float:
	return minf(float(LIFETIMES.get(profile, 0.0)), MAX_LIFETIME)


static func profile_name(profile: int) -> StringName:
	return PROFILE_NAMES.get(profile, &"fallback")


# --------------------------------------------------------------- death art --

static func is_art(art: int) -> bool:
	return art == ART_BUILT_IN or art == ART_BLOOD_ONLY or art == ART_AUTHORED or art == ART_REGULAR_POSE


static func art_name(art: int) -> StringName:
	return ART_NAMES.get(art, &"unknown")


static func resolve_art(appearance_mode: int, custom_body: bool, authored_usable: bool) -> int:
	# The ONE pure decision (see DEATH ART). Never yields ART_BUILT_IN for a
	# custom body: the built-in red pieces only ever decorate the built-in
	# capsule body.
	match appearance_mode:
		APPEARANCE_BLOOD_ONLY:
			return ART_BLOOD_ONLY
		APPEARANCE_REGULAR_POSE:
			return ART_REGULAR_POSE
		APPEARANCE_AUTHORED:
			if authored_usable:
				return ART_AUTHORED
	return ART_BLOOD_ONLY if custom_body else ART_BUILT_IN


static func art_draws(art: int, kind: int) -> bool:
	# Whether a piece of `kind` is drawn at all for this art mode (the
	# authored mode draws body / fragment kinds from its own sheet).
	match art:
		ART_BUILT_IN, ART_AUTHORED:
			return true
		ART_BLOOD_ONLY:
			return not is_figure_kind(kind)
	return false


static func is_figure_kind(kind: int) -> bool:
	# Pieces that depict the victim's body (never drawn over unknown art).
	return Art.is_body(kind) or kind == Art.Kind.FRAGMENT


static func hides_body(art: int) -> bool:
	# An admitted death hides the actor's own body only when its pieces draw
	# the body (built-in or authored); blood-only keeps the regular pose.
	return art == ART_BUILT_IN or art == ART_AUTHORED


# ---------------------------------------------------------------- request --

static func make_request(context: DeathContext, profile: int) -> Dictionary:
	# The VALUE-only admission request of a selected death (no node, no
	# reference beyond plain values). Empty for NONE / an invalid context.
	if context == null or not context.is_valid() or not is_profile(profile):
		return {}
	var hint := context.get_visual_hint()
	var attack := hint.attack_id if hint != null else 0
	var aim := Vector3.ZERO
	if profile == SCYTHE:
		aim = scythe_away(context.position, hint)
	elif hint != null:
		aim = hint.direction
	return {"profile": profile, "point": context.position, "direction": flat_or_default(aim),
		"seed": seed_of(context.victim_id, attack, profile), "victim_id": context.victim_id, "attack_id": attack}


static func sanitize_request(request: Dictionary) -> Dictionary:
	# A private, value-only copy of an admission request, or {} when invalid
	# (unknown profile, non-finite / huge point). A degenerate direction falls
	# back to +X; the seed is folded into 31 bits.
	var profile_value: Variant = request.get("profile", NONE)
	var point_value: Variant = request.get("point", Vector3.INF)
	var direction_value: Variant = request.get("direction", Vector3.ZERO)
	if not (profile_value is int) or not is_profile(int(profile_value)):
		return {}
	if not (point_value is Vector3):
		return {}
	var point := point_value as Vector3
	if not point.is_finite() or absf(point.x) > MAX_COORDINATE or absf(point.y) > MAX_COORDINATE \
			or absf(point.z) > MAX_COORDINATE:
		return {}
	var aim: Vector3 = (direction_value as Vector3) if direction_value is Vector3 else Vector3.ZERO
	var seed_raw: Variant = request.get("seed", 0)
	var victim: Variant = request.get("victim_id", 0)
	var attack: Variant = request.get("attack_id", 0)
	return {"profile": int(profile_value), "point": point, "direction": flat_or_default(aim),
		"seed": (int(seed_raw) if seed_raw is int else 0) & 0x7FFFFFFF,
		"victim_id": int(victim) if victim is int else 0, "attack_id": int(attack) if attack is int else 0}


static func flat_or_default(value: Vector3) -> Vector3:
	var flat := DeathVisualHint.flat_unit(value)
	return flat if flat != Vector3.ZERO else Vector3.RIGHT


static func scythe_away(point: Vector3, hint: DeathVisualHint) -> Vector3:
	# The direction the cut throws the upper half: from the FROZEN swing centre
	# to the FROZEN death point (the blade passes through the body), else the
	# frozen aim (a body at the centre / no centre), else +X.
	if hint == null:
		return Vector3.RIGHT
	if hint.has_origin:
		var radial := DeathVisualHint.flat_unit(point - hint.origin)
		if radial != Vector3.ZERO:
			return radial
	return flat_or_default(hint.direction)


static func seed_of(victim_id: int, attack_id: int, profile: int) -> int:
	# Deterministic cosmetic seed from FROZEN values only (no RNG stream). Each
	# input is masked first, so a large 64-bit instance id can never overflow.
	return _mix(((victim_id & 0x7FFFFFFF) * 31 + (attack_id & 0xFFFFFF) * 131 + (profile & 0xFF) * 7919) & 0x7FFFFFFF)


static func _mix(value: int) -> int:
	var h := value & 0x7FFFFFFF
	h = ((h >> 15) ^ h) & 0x7FFFFFFF
	h = (h * 0x2C1B3C6D) & 0x7FFFFFFF
	h = ((h >> 12) ^ h) & 0x7FFFFFFF
	h = (h * 0x297A2D39) & 0x7FFFFFFF
	h = ((h >> 15) ^ h) & 0x7FFFFFFF
	return h


static func noise(seed_value: int, index: int) -> float:
	# A deterministic value in [0, 1) for (seed, index); never an RNG draw.
	return float(_mix((seed_value ^ ((index + 1) * 0x9E3779B1)) & 0x7FFFFFFF) & 0xFFFFFF) / 16777216.0


# ----------------------------------------------------------------- motion --

static func _ease_out(t: float) -> float:
	var x := clampf(t, 0.0, 1.0)
	return 1.0 - (1.0 - x) * (1.0 - x)


static func _ease_in(t: float) -> float:
	var x := clampf(t, 0.0, 1.0)
	return x * x


static func _stage(age: float, thresholds: Array) -> int:
	# The first threshold the age has not reached (thresholds ascending).
	for index in range(thresholds.size()):
		if age < float(thresholds[index]):
			return index
	return thresholds.size()


static func side_of(direction: Vector3, right: Vector3) -> int:
	return Art.SIDE_RIGHT if direction.dot(right) >= 0.0 else Art.SIDE_LEFT


static func body_screen_centre(up_dot: float) -> float:
	# Screen-up position (metres) of the 27-texel body canvas centre relative
	# to the ground point: its bottom row meets the base Walker capsule's
	# lowest screen point (radius x (up.y - 1)), so frame 0 covers the capsule.
	return WALKER_RADIUS * (up_dot - 1.0) + float(Art.BODY_CANVAS) * Art.PIXEL_SIZE * 0.5


static func is_fading(profile: int, age: float) -> bool:
	return age >= lifetime(profile) - FADE_SECONDS


static func _fade_bit(profile: int, age: float) -> int:
	return Art.FADE if is_fading(profile, age) else 0


static func _body(out: Piece, kind: int, variant: int, frame: int, offset: Vector3, depth_y: float, up_dot: float) -> void:
	out.kind = kind
	out.variant = variant
	out.frame = frame
	out.flat = false
	out.natural = false
	out.offset = offset
	out.depth_y = depth_y
	out.screen = body_screen_centre(up_dot)


static func _natural(out: Piece, kind: int, variant: int, frame: int, at: Vector3) -> void:
	out.kind = kind
	out.variant = variant
	out.frame = frame
	out.flat = false
	out.natural = true
	out.offset = at


static func _flat(out: Piece, kind: int, variant: int, frame: int, at: Vector3, axis: Vector3) -> void:
	out.kind = kind
	out.variant = variant
	out.frame = frame
	out.flat = true
	out.natural = true
	out.offset = at + Vector3.UP * GROUND_LIFT
	out.axis = axis


static func _ballistic(out: Piece, kind: int, variant: int, start: Vector3, velocity: Vector3, rest: float, age: float,
		fade: int) -> void:
	# A thrown piece: flies from `start` with `velocity`, lands at `rest` height
	# and stays there (frame 1 = settled). Visual only.
	var vy := velocity.y
	var drop := maxf(start.y - rest, 0.0)
	var land := (vy + sqrt(vy * vy + 2.0 * GRAVITY * drop)) / GRAVITY
	var flat_velocity := Vector3(velocity.x, 0.0, velocity.z)
	if age < land:
		var y := start.y + vy * age - 0.5 * GRAVITY * age * age
		_natural(out, kind, variant | fade, 0, Vector3(start.x, 0.0, start.z) + flat_velocity * age + Vector3.UP * y)
		return
	_natural(out, kind, variant | fade, 1, Vector3(start.x, 0.0, start.z) + flat_velocity * land + Vector3.UP * rest)


static func piece(profile: int, index: int, age: float, seed_value: int, direction: Vector3, right: Vector3, up: Vector3,
		out: Piece) -> bool:
	# Fills `out` with piece `index` of a death `age` seconds old; false when it
	# is not drawn right now (not started, ended, out of range). `direction` is
	# the frozen flat hit direction, `right` / `up` the live camera axes.
	out.reset()
	if not is_profile(profile) or index < 0 or index >= piece_count(profile) or not is_finite(age) or age < 0.0 \
			or age >= lifetime(profile):
		return false
	var d := flat_or_default(direction)
	var side_axis := Vector3(-d.z, 0.0, d.x)
	var up_dot := clampf(up.y, -1.0, 1.0)
	var fade := _fade_bit(profile, age)
	match profile:
		PISTOL:
			return _pistol(index, age, seed_value, d, side_axis, right, up, up_dot, fade, out)
		SHOTGUN:
			return _shotgun(index, age, seed_value, d, side_axis, right, up, up_dot, fade, out)
		SCYTHE:
			return _scythe(index, age, seed_value, d, side_axis, right, up, up_dot, fade, out)
	return false


static func _pistol(index: int, age: float, seed_value: int, d: Vector3, side_axis: Vector3, right: Vector3, up: Vector3,
		up_dot: float, fade: int, out: Piece) -> bool:
	match index:
		0:
			# Recoil (visual only) then the collapse to a heap along the shot.
			var frame := _stage(age, PISTOL_FRAMES)
			var push := RECOIL * _ease_out(age / RECOIL_SECONDS)
			if frame >= 2:
				push += FALL_SLIDE * _ease_out((age - float(PISTOL_FRAMES[1])) / 0.2)
			_body(out, Art.Kind.BODY, side_of(d, right) | fade, frame, d * push, float(PISTOL_DEPTH[frame]), up_dot)
			return true
		1:
			# The short directed burst on the exit side.
			if age >= FLASH_FRAME * 3.0:
				return false
			_natural(out, Art.Kind.BURST_SMALL, GunArt.octant_of(d, right, up), mini(floori(age / FLASH_FRAME), 2),
				d * 0.32 + Vector3.UP * 0.95)
			return true
		2, 3:
			var n := index * 7
			var velocity := d * (1.4 + 1.0 * noise(seed_value, n)) + side_axis * ((noise(seed_value, n + 1) - 0.5) * 1.2) \
				+ Vector3.UP * (1.0 + 1.2 * noise(seed_value, n + 2))
			_ballistic(out, Art.Kind.DROP, 0, d * 0.3 + Vector3.UP * 0.95, velocity, DROP_REST, age, fade)
			return true
		4:
			_flat(out, Art.Kind.POOL, Art.POOL_SMALL | fade, _stage(age, [0.12, 0.3]), d * 0.3, d)
			return true
	return false


static func _shotgun(index: int, age: float, seed_value: int, d: Vector3, side_axis: Vector3, right: Vector3, up: Vector3,
		up_dot: float, fade: int, out: Piece) -> bool:
	match index:
		0:
			# The bursting silhouette: cracked body, ragged stump, slump.
			var frame := _stage(age, STUMP_FRAMES)
			_body(out, Art.Kind.STUMP, side_of(d, right) | fade, frame, d * (STUMP_RECOIL * _ease_out(age / 0.08)),
				float(STUMP_DEPTH[frame]), up_dot)
			return true
		1:
			if age >= FLASH_FRAME * 4.0:
				return false
			_natural(out, Art.Kind.BURST_WIDE, GunArt.octant_of(d, right, up), mini(floori(age / FLASH_FRAME), 3),
				d * 0.4 + Vector3.UP * 1.0)
			return true
		2:
			# A second, offset spray (the wider spread of the pellets).
			var local := age - SECONDARY_DELAY
			if local < 0.0 or local >= FLASH_FRAME * 4.0:
				return false
			var sign_value := 1.0 if noise(seed_value, 3) >= 0.5 else -1.0
			var turned := d.rotated(Vector3.UP, 0.5 * sign_value)
			_natural(out, Art.Kind.BURST_WIDE, GunArt.octant_of(turned, right, up), mini(floori(local / FLASH_FRAME), 3),
				d * 0.6 + side_axis * (0.3 * sign_value) + Vector3.UP * 1.2)
			return true
		3, 4, 5, 6, 7:
			# Five detached body fragments thrown along the shot (+-34 deg).
			var shape := index - 3
			var n := 20 + shape * 5
			var heading := d.rotated(Vector3.UP, (noise(seed_value, n) - 0.5) * 1.2)
			var velocity := heading * (2.6 + 2.2 * noise(seed_value, n + 1)) + Vector3.UP * (1.4 + 1.2 * noise(seed_value, n + 2))
			_ballistic(out, Art.Kind.FRAGMENT, shape, Vector3.UP * float(FRAGMENT_HEIGHTS[shape]), velocity, FRAGMENT_REST, age,
				fade)
			return true
		8, 9:
			var n := 60 + index * 7
			var velocity := d * (2.0 + 1.5 * noise(seed_value, n)) + side_axis * ((noise(seed_value, n + 1) - 0.5) * 2.0) \
				+ Vector3.UP * (1.2 + 1.2 * noise(seed_value, n + 2))
			_ballistic(out, Art.Kind.DROP, 0, d * 0.35 + Vector3.UP * 1.0, velocity, DROP_REST, age, fade)
			return true
		10:
			_flat(out, Art.Kind.POOL, Art.POOL_WIDE | fade, _stage(age, [0.1, 0.28]), d * 0.45, d)
			return true
		11:
			if age < STREAK_DELAY:
				return false
			_flat(out, Art.Kind.STREAK, Art.STREAK_SPATTER | fade, _stage(age, [0.3]), d * 1.3, d)
			return true
	return false


static func _scythe(index: int, age: float, seed_value: int, d: Vector3, side_axis: Vector3, right: Vector3, _up: Vector3,
		up_dot: float, fade: int, out: Piece) -> bool:
	# d = the direction the cut throws the upper half (scythe_away); the cut
	# line itself runs along side_axis.
	var side := side_of(d, right)
	match index:
		0:
			if age >= SLASH_FRAME * 3.0:
				return false
			_natural(out, Art.Kind.SLASH, side, mini(floori(age / SLASH_FRAME), 2), Vector3.UP * 0.92)
			return true
		1:
			var local := age - ARC_DELAY
			if local < 0.0 or local >= ARC_FRAME * 3.0:
				return false
			_natural(out, Art.Kind.ARC, side, mini(floori(local / ARC_FRAME), 2), d * 0.25 + Vector3.UP * 1.05)
			return true
		2:
			# The upper half slides along the cut, tilts and falls (visual only).
			var frame := _stage(age, TOP_FRAMES)
			var slide := TOP_SLIDE * _ease_out(age / float(TOP_FRAMES[0])) \
				+ TOP_FALL * _ease_in((age - float(TOP_FRAMES[0])) / (float(TOP_FRAMES[2]) - float(TOP_FRAMES[0])))
			_body(out, Art.Kind.TOP_HALF, side | fade, frame, d * slide, float(TOP_DEPTH[frame]), up_dot)
			return true
		3:
			var frame := _stage(age, BOTTOM_FRAMES)
			_body(out, Art.Kind.BOTTOM_HALF, side | fade, frame, Vector3.ZERO, float(BOTTOM_DEPTH[frame]), up_dot)
			return true
		4, 5:
			var n := 90 + index * 7
			var velocity := d * (0.8 + 0.8 * noise(seed_value, n)) + side_axis * ((noise(seed_value, n + 1) - 0.5) * 1.6) \
				+ Vector3.UP * (1.4 + 1.0 * noise(seed_value, n + 2))
			_ballistic(out, Art.Kind.DROP, 0, Vector3.UP * 0.92, velocity, DROP_REST, age, fade)
			return true
		6:
			_flat(out, Art.Kind.POOL, Art.POOL_SMALL | fade, _stage(age, [0.14, 0.32]), d * 0.2, d)
			return true
		7:
			if age < STREAK_DELAY:
				return false
			_flat(out, Art.Kind.STREAK, Art.STREAK_CUT | fade, _stage(age, [0.3]), Vector3.ZERO, side_axis)
			return true
	return false
