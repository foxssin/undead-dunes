extends Node

const PickupAtlas := preload("res://scripts/presentation/pickup_atlas.gd")

# ---------------------------------------------------------------------------
# MedkitDropController: the physical bandage kits of ONE run (player health,
# docs/ARCHITECTURE.md "Medkits"). Created and wired by the Arena (composed
# right after the CoinDropController), freed with the arena scene, so Restart
# and Title reset it. It heals HEALTH only: never the infection, never Cures,
# never immunity.
#
# OWNS
#   model    MedkitDropModel: ground records, caps, roll admission, nearest
#            pickup (scripts/medkits/medkit_drop_model.gd)
#   rng      ONE independent RandomNumberGenerator derived from the run's loot
#            seed (salt "medkit_drop"; 0 = randomized per run). It is used for
#            nothing but the medkit roll, so the XP / Cure / Resonance / Coin /
#            Oasis streams are never consumed or reordered by it
#   visuals  ONE root ("MedkitVisuals") with ONE MultiMeshInstance3D of
#            camera-facing quads (MedkitArt, nearest filter, alpha scissor,
#            unshaded, no shadow casting) plus ONE MultiMesh of PixelShadows
#            ground blots. Created once per run; no node, Area3D, body, label,
#            light or tween per kit.
# USES (not owned): RunFlow, the RunState (needs_healing / heal_hp), the
#   Player (feet), the Camera (billboard basis), the AreaController (floor
#   height) and a radius Callable (the Arena hands the Resonance Gland's
#   collection_radius: 1.75 m, 7.0 m while resonant; no new magnet or stat).
#
# DROPS (on_enemy_killed, from the Arena's ONE kill pipeline, right after the
# Coin roll and with the SAME frozen eligibility)
#   Only for an ACCEPTED genuine death that is RewardEligibility.
#   coin_drop_eligible (a direct / legacy-bridge player kill of a REGULAR,
#   non-excluded, non-boss victim: no boss, optional boss, summon, debug,
#   removal or replayed death).
#   1. the model admits ONE roll per kill token (a repeated notice is refused
#      before any random number is drawn)
#   2. ONE roll: RunRules.medkit_drop_percent (0.5 %, a float, never
#      truncated) on this stream, scaled by the run's character Luck (base
#      stats, LuckRoll.roll_fraction: chance = min(1, 0.5 % x (1 + luck));
#      0.7 % at the current 40 % maximum). The fractional rate is ONE
#      randf(); a whole-number override (0, 100) with luck 0 keeps the exact
#      legacy integer draw. Full health does NOT skip the roll (kits may lie
#      on the ground for later)
#   3. a hit places ONE kit at the FROZEN death point on the current area's
#      floor, clamped inside the area bounds; a full area (4 kits) or a ninth
#      area refuses it (counted, nothing else happens). No boss kit, no
#      chest kit, nothing guaranteed.
#
# EXPIRY (advance; MedkitDropModel EXPIRY)
#   Each accepted step first advances the model's ACTIVE play clock by the
#   step's delta and erases every kit, in EVERY area, whose age reached 30 s
#   (its area slot is free again, its instance is dropped from the next
#   draw). Pause, menus, choices, travel and RESULT never advance it. In the
#   last 5 s a kit blinks slowly (hard on/off, 0.5 s each, kit and its
#   shadow together) through the model's is_blink_visible; it stays
#   collectable until it expires.
#
# COLLECTION (advance; the Arena calls it ONLY in PLAYING and SECURED)
#   While the player is alive and BELOW full health: the nearest kit of the
#   CURRENT area within this step's radius (and one floor step vertically) is
#   claimed (erased) first, then healed atomically (+medkit_heal_hp, capped).
#   At full health nothing is taken: the kit stays. At most one kit per step;
#   guarded as a WHOLE step against reentry. Pause, choices, reveals, travel
#   and its fades, RESULT and TRANSITION never call it. In SECURED a kit may
#   still be taken by hand: it heals only (no result, achievement or Coin
#   window is touched).
#
# LIFECYCLE
#   set_area_context()  start and every completed travel: only the current
#                       area's kits are drawn and collectable; others wait in
#                       their area (never carried, swept or paid from afar)
#                       but keep ageing with the run's active play time.
#   cancel_for_result() RESULT: closed; nothing drops or is collected again.
# ---------------------------------------------------------------------------

signal changed

const Model := preload("res://scripts/medkits/medkit_drop_model.gd")
const Art := preload("res://scripts/medkits/medkit_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const LuckRoll := preload("res://scripts/characters/luck_roll.gd")

const SEED_SALT := "medkit_drop"
const RESULT_INELIGIBLE := &"ineligible"
const RESULT_REFUSED := &"refused"
const RESULT_MISS := &"miss"
const RESULT_DROP := &"drop"
const RESULT_CAPPED := &"capped"
# Keep pickups this far inside the area bounds (same margin as Coins).
const EDGE_MARGIN := 0.6
const RENDER_RADIUS := 48.0
const HOVER_HEIGHT := 0.2
const BOB_HEIGHT := 0.04
const BOB_SPEED := 2.2
const SHADOW_SIZE := Vector2(0.62, 0.38)
const VISUAL_EXTENT := 64.0
# The existing shard pickup cue, lowered (no new audio asset; never the Cure
# heal cue: a medkit is no infection cure).
const PICKUP_SOUND := &"shard_pickup"
const PICKUP_PITCH := 0.72

var flow: RunFlow
var state: RunState
var player: Node3D
var camera: Camera3D
# The run's AreaController (floor height), read dynamically (see _ground_y).
var areas: Node
# func() -> float: this step's horizontal pickup radius (Arena: Resonance).
var radius_provider: Callable
# Optional func(id: StringName, pitch: float) cue sink (tests); otherwise the
# /root/GameAudio node, resolved at runtime.
var sfx_sink: Callable = Callable()
# Optional func(kind: StringName) HUD flash sink (the Arena hands hud.flash).
var flash_sink: Callable = Callable()
var model := Model.new()
var rng := RandomNumberGenerator.new()
var seed_value: int = 0
var drop_percent: float = 0.5
# Character base stats: the run's frozen character Luck (RunState.get_luck_bonus at setup;
# 0 = the exact legacy roll). Never changes heal_amount.
var luck_bonus: float = 0.0
var heal_amount: float = 25.0
var area: StringName = &""
var bounds := Rect2()

var _closed := false
var _advancing := false
var _refresh_queued := false
var _clock: float = 0.0
var _root: Node3D
var _kits: MultiMeshInstance3D
var _shadow: MultiMeshInstance3D

# Diagnostics (validation and the debug inspector; never read by gameplay).
var ineligible_kills: int = 0
var rolls: int = 0
var misses: int = 0
var drops_made: int = 0
var drops_refused: int = 0
var capped_drops: int = 0
var duplicate_rolls_refused: int = 0
var kits_used: int = 0
var hp_restored: float = 0.0
var kits_expired: int = 0
var blink_hidden_last: int = 0
var full_health_skips: int = 0
var reentry_refused: int = 0
var sound_requests: int = 0
var drawn_last: int = 0
var shadows_last: int = 0


static func derive_seed(loot_seed: int) -> int:
	# A separate, deterministic stream from the run's loot seed (0 = random).
	if loot_seed == 0:
		return 0
	var mixed := hash("%s:%d" % [SEED_SALT, loot_seed])
	return mixed if mixed != 0 else 1


static func roll_hits(generator: RandomNumberGenerator, percent: float, luck: float = 0.0) -> bool:
	# THE medkit roll: exactly one random number, `percent` (fractional, never
	# truncated) scaled by the relative Luck (LuckRoll.roll_fraction; a whole
	# percent with luck 0 = the legacy integer draw).
	return LuckRoll.roll_fraction(generator, percent, luck)


func setup(run_flow: RunFlow, run_state: RunState, actor: Node3D, view: Camera3D, area_controller: Node,
		loot_seed: int, radius_source: Callable = Callable()) -> void:
	flow = run_flow
	state = run_state
	player = actor
	camera = view
	areas = area_controller
	radius_provider = radius_source
	if state != null:
		# The sanitized run rules; base stats: the run's bound character Luck
		# (the Arena binds RunState.bind_character_stats BEFORE this setup).
		drop_percent = state.rules.medkit_drop_percent
		heal_amount = state.rules.medkit_heal_hp
		luck_bonus = LuckRoll.sanitized_luck(state.get_luck_bonus())
	var derived := derive_seed(loot_seed)
	if derived != 0:
		rng.seed = derived
	else:
		rng.randomize()
	seed_value = int(rng.seed)
	_build_visuals()


# ------------------------------------------------------------------- drops --

func on_enemy_killed(origin: Vector3, event_token: int, eligible: bool) -> StringName:
	# See DROPS. `eligible` is the SAME frozen RewardEligibility decision the
	# Coin roll used for this death. Returns RESULT_*.
	if not eligible:
		ineligible_kills += 1
		return RESULT_INELIGIBLE
	if _closed or not origin.is_finite():
		drops_refused += 1
		return RESULT_REFUSED
	if not model.admit_roll(event_token):
		duplicate_rolls_refused += 1
		return RESULT_REFUSED
	rolls += 1
	if not roll_hits(rng, drop_percent, luck_bonus):
		misses += 1
		return RESULT_MISS
	var point := Vector3(origin.x, _ground_y(), origin.z)
	point = AreaBounds.clamp_point(bounds, point, EDGE_MARGIN)
	if model.add_drop(area, point, heal_amount) <= 0:
		# A cap (4 per area / 8 areas): diagnostic only, no overflow record.
		capped_drops += 1
		return RESULT_CAPPED
	drops_made += 1
	_queue_refresh()
	changed.emit()
	return RESULT_DROP


# ---------------------------------------------------------------- per frame --

func advance(delta: float) -> void:
	# See COLLECTION. PLAYING or SECURED frames only (the Arena's choice; the
	# flow check below is defence in depth).
	if _advancing:
		reentry_refused += 1
		return
	if _closed or flow == null or state == null or not flow.allows_world_interaction() \
			or not is_finite(delta) or delta < 0.0:
		return
	if not is_instance_valid(player) or not player.is_inside_tree():
		return
	_advancing = true
	_clock += minf(delta, 0.25)
	# EXPIRY first (active play only), so a kit that reached 30 s this step can
	# never be taken by it. The lifetime uses the step's full delta (like the
	# Cure pickups); only the cosmetic bob clock above is capped.
	var gone := model.advance_time(delta)
	if gone > 0:
		kits_expired += gone
		changed.emit()
	if state.needs_healing():
		var record := model.take_near(player.global_position, area, current_radius())
		if not record.is_empty():
			# Claimed (erased) FIRST, then healed: one kit, one heal.
			var gained := state.heal_hp(float(record.get("heal", heal_amount)))
			kits_used += 1
			hp_restored += gained
			_play_pickup_feedback()
			changed.emit()
	elif model.area_count(area) > 0:
		full_health_skips += 1
	_refresh_visuals()
	_advancing = false


func current_radius() -> float:
	# This step's sanitized horizontal radius (Resonance-consistent).
	var radius := Model.PICKUP_RADIUS
	if radius_provider.is_valid():
		var value: Variant = radius_provider.call()
		if value is float or value is int:
			radius = float(value)
	return Model.sanitized_radius(radius)


func cancel_for_result() -> void:
	# RESULT: nothing is dropped or collected after the outcome.
	_closed = true
	model.close()


func is_closed() -> bool:
	return _closed


# ------------------------------------------------------------------- areas --

func set_area_context(current_id: StringName, area_bounds: Rect2) -> void:
	# Arena._apply_area_context (start and every completed travel).
	area = current_id
	bounds = area_bounds
	_queue_refresh()


# ------------------------------------------------------------- inspection --

func live_count() -> int:
	return model.live_count()


func visible_count() -> int:
	return drawn_last


func shadow_count() -> int:
	return shadows_last


func get_visual_root() -> Node3D:
	return _root


func get_kit_node() -> MultiMeshInstance3D:
	return _kits


func get_shadow_node() -> MultiMeshInstance3D:
	return _shadow


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["area"] = area
	data["seed"] = seed_value
	data["percent"] = drop_percent
	data["luck"] = luck_bonus
	data["chance"] = LuckRoll.chance(drop_percent, luck_bonus)
	data["heal"] = heal_amount
	data["rolls"] = rolls
	data["misses"] = misses
	data["drops_made"] = drops_made
	data["drops_refused"] = drops_refused
	data["capped_drops"] = capped_drops
	data["duplicate_rolls_refused"] = duplicate_rolls_refused
	data["ineligible_kills"] = ineligible_kills
	data["kits_used"] = kits_used
	data["hp_restored"] = hp_restored
	data["kits_expired"] = kits_expired
	data["blink_hidden"] = blink_hidden_last
	data["full_health_skips"] = full_health_skips
	data["reentry_refused"] = reentry_refused
	data["drawn"] = drawn_last
	data["shadows"] = shadows_last
	data["closed"] = _closed
	return data


# ----------------------------------------------------------------- visuals --

func _build_visuals() -> void:
	_root = Node3D.new()
	_root.name = "MedkitVisuals"
	add_child(_root)
	var cull := AABB(Vector3(-VISUAL_EXTENT, -8.0, -VISUAL_EXTENT), Vector3(VISUAL_EXTENT * 2.0, 16.0, VISUAL_EXTENT * 2.0))
	var quad := QuadMesh.new()
	quad.size = Art.world_size()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	PickupAtlas.bind(material, Art.texture())
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = material
	_kits = MultiMeshInstance3D.new()
	_kits.name = "MedkitKits"
	_kits.multimesh = _make_multimesh(quad)
	_kits.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_kits.custom_aabb = cull
	_root.add_child(_kits)
	var plane := SharedGeometry.plane(SHADOW_SIZE)
	var shadow_material := StandardMaterial3D.new()
	shadow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	shadow_material.albedo_texture = PixelShadows.texture_for(Vector2i(6, 4))
	shadow_material.albedo_color = PixelShadows.SHADOW_COLOR
	shadow_material.render_priority = PixelShadows.DRAW_PRIORITY
	_shadow = MultiMeshInstance3D.new()
	_shadow.name = "MedkitShadows"
	_shadow.multimesh = _make_multimesh(plane)
	_shadow.material_override = shadow_material
	_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shadow.custom_aabb = cull
	_root.add_child(_shadow)


func _make_multimesh(mesh: Mesh) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = Model.MAX_RECORDS_PER_AREA
	multimesh.visible_instance_count = 0
	return multimesh


func _queue_refresh() -> void:
	# Drops arrive inside physics/bullet callbacks: draw them once, deferred
	# (also while the tree is paused behind a modal).
	if _refresh_queued:
		return
	_refresh_queued = true
	_deferred_refresh.call_deferred()


func _deferred_refresh() -> void:
	_refresh_queued = false
	if is_inside_tree():
		_refresh_visuals()


func _refresh_visuals() -> void:
	# Bounded: at most MAX_RECORDS_PER_AREA instances, current area only,
	# within RENDER_RADIUS of the player. The bob phase is this controller's
	# model clock, so it freezes with the run. A kit in the hidden half of its
	# expiry blink (model.is_blink_visible) is skipped, kit and shadow alike;
	# an expired kit has no record any more, so it can never linger.
	if _root == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	var feet := player.global_position
	var anchor := Vector3(feet.x, 0.0, feet.z)
	_root.global_position = anchor
	var facing := Basis.IDENTITY
	if is_instance_valid(camera) and camera.is_inside_tree():
		facing = camera.global_transform.basis.orthonormalized()
	var drawn := 0
	var hidden := 0
	var limit := Model.MAX_RECORDS_PER_AREA
	var radius_sq := RENDER_RADIUS * RENDER_RADIUS
	for id: int in model.area_ids(area):
		if drawn >= limit:
			break
		var record: Dictionary = model.get_record(id)
		if record.is_empty():
			continue
		if not Model.is_blink_visible(model.age_of(id)):
			hidden += 1
			continue
		var point: Vector3 = record.pos
		if Vector2(point.x - feet.x, point.z - feet.z).length_squared() > radius_sq:
			continue
		var local := point - anchor
		var lift := HOVER_HEIGHT + Art.world_size().y * 0.5 + BOB_HEIGHT * sin(_clock * BOB_SPEED + float(id) * 1.1)
		_kits.multimesh.set_instance_transform(drawn, Transform3D(facing, local + Vector3(0.0, lift, 0.0)))
		_shadow.multimesh.set_instance_transform(drawn,
			Transform3D(Basis.IDENTITY, Vector3(local.x, point.y + PixelShadows.GROUND_LIFT, local.z)))
		drawn += 1
	_kits.multimesh.visible_instance_count = drawn
	_shadow.multimesh.visible_instance_count = drawn
	drawn_last = drawn
	shadows_last = drawn
	blink_hidden_last = hidden


# ---------------------------------------------------------------- helpers --

func _play_pickup_feedback() -> void:
	# One cue + one warm HUD flash per kit used (never per frame; a kit is
	# used at most once per step). Resolved at RUNTIME, never an autoload
	# identifier: this script is also preloaded standalone (pure core tests).
	sound_requests += 1
	if flash_sink.is_valid():
		flash_sink.call(&"heal")
	if sfx_sink.is_valid():
		sfx_sink.call(PICKUP_SOUND, PICKUP_PITCH)
		return
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	var audio := tree.root.get_node_or_null(^"GameAudio")
	if is_instance_valid(audio) and audio.has_method(&"play_sfx"):
		audio.call(&"play_sfx", PICKUP_SOUND, PICKUP_PITCH)


func _ground_y() -> float:
	# areas.current.floor_y of the real AreaController, resolved dynamically;
	# a missing or non-numeric value falls through.
	if is_instance_valid(areas):
		var current: Variant = areas.get(&"current")
		if current is Object and is_instance_valid(current):
			var floor_value: Variant = (current as Object).get(&"floor_y")
			if floor_value is float or floor_value is int:
				return float(floor_value)
	if is_instance_valid(player) and player.is_inside_tree():
		return player.global_position.y
	return 0.0
