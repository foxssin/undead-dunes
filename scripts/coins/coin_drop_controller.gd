extends Node

const PickupAtlas := preload("res://scripts/presentation/pickup_atlas.gd")

# ---------------------------------------------------------------------------
# CoinDropController: the physical Coin pickups of ONE run (Coin rewards,
# docs/ARCHITECTURE.md "Coin rewards"). Created and wired by the Arena (composed right
# after the ResonanceGlandController), freed with the arena scene, so
# Restart and Title reset it. It never writes a file and never names an
# amount to the wallet: the run's ProgressRun owns every entitlement.
#
# OWNS
#   model    CoinDropModel: ground records, exact merging, the bounded cap,
#            proximity pickup (scripts/coins/coin_drop_model.gd)
#   rng      ONE independent RandomNumberGenerator derived from the run's
#            loot seed (salt "coin_drop"; 0 = randomized per run). It is
#            used for nothing but the Coin roll, so the XP / Cure / Resonance
#            streams are never consumed or reordered by it
#   visuals  ONE root ("CoinVisuals") with one MultiMeshInstance3D per value
#            tier (camera-facing quads, nearest-filtered procedural pixel art
#            from CoinArt, alpha scissor, unshaded, no shadow casting) plus
#            ONE MultiMesh of PixelShadows ground blots. Resources are created
#            once per run and never mutated; no node, Label3D, physics body,
#            Area3D, light or tween per Coin.
# USES (not owned): RunFlow, the Player (feet), the Camera (billboard
#   basis), the AreaController (area id, floor height, bounds), the run's
#   ProgressRun (authority) and a radius Callable (the Arena hands the
#   Resonance Gland's collection_radius: 1.75 m, 7.0 m while resonant; no new
#   magnet or radius stat; character Luck only scales the roll chance, DROPS 2).
#
# DROPS (on_enemy_killed, from the Arena's ONE kill pipeline)
#   Only for an ACCEPTED genuine death whose frozen killing-hit provenance and
#   spawn facts make RewardEligibility.coin_drop_eligible true (direct /
#   legacy-bridge player kill of a REGULAR, non-excluded, non-boss victim).
#   1. ProgressRun.begin_coin_roll(token): exactly ONE roll per accepted kill
#      token (a replayed or re-entrant death notice, a boss, a tainted or
#      ended run is refused BEFORE any random number is drawn)
#   2. ONE roll: COIN_DROP_PERCENT (5) in 100 on this controller's stream,
#      scaled by the run's character Luck (base stats, bind_luck / LuckRoll:
#      chance = min(1, 5 % x (1 + luck)); luck 0 is the exact legacy integer
#      draw; the Coin VALUE stays 20)
#   3. a hit asks the model where the pickup goes (merge / new / aggregate)
#      and the run for the entitlement (issue_coin_drop, merged into the
#      target's entitlement when it joins a record); only then the record
#      gets its fixed value (20). Placement is the FROZEN DeathContext
#      position on the current area's floor, clamped inside the area bounds.
#
# COLLECTION (advance; the Arena calls it ONLY in PLAYING and SECURED)
#   Proximity pickup in the CURRENT area with this step's radius (sanitized,
#   bounded) and the vertical floor tolerance; a collected record is erased
#   first and then claimed ONCE through ProgressRun.claim_coin_drop (the run
#   consumes the entitlement before the service credits it; a refusal pays
#   nothing and is counted). Pause, every choice and reveal, travel and its
#   fades, RESULT and TRANSITION never call it: flights, timers and pickups
#   freeze. There is no global magnet and no automatic payout anywhere.
#   Guarded as a WHOLE step: a listener re-entering advance() is refused.
#
# LIFECYCLE
#   set_area_context()  start and every completed travel: only the current
#                       area's Coins are drawn and collectable; flights of
#                       the area just left fall back to their ground point.
#                       Other areas keep their Coins (never carried, never
#                       paid from afar).
#   cancel_for_result() RESULT: closed; nothing drops or is collected again.
#   _exit_tree          (scene freed) nothing is pending: the only deferred
#                       call is the visual refresh, guarded by is_inside_tree.
# ---------------------------------------------------------------------------

signal changed

const Model := preload("res://scripts/coins/coin_drop_model.gd")
const Art := preload("res://scripts/coins/coin_art.gd")
const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const LuckRoll := preload("res://scripts/characters/luck_roll.gd")

const SEED_SALT := "coin_drop"
const RESULT_INELIGIBLE := &"ineligible"
const RESULT_REFUSED := &"refused"
const RESULT_MISS := &"miss"
const RESULT_DROP := &"drop"
# Keep pickups this far inside the area bounds (same margin as shards).
const EDGE_MARGIN := 0.6
const RENDER_RADIUS := 48.0
const HOVER_HEIGHT := 0.22
const BOB_HEIGHT := 0.05
const BOB_SPEED := 2.8
# A single coin "spins" by narrowing its billboard (never below this width).
const SPIN_SPEED := 3.4
const MIN_SPIN_WIDTH := 0.35
const FLIGHT_TINT := Color(1.3, 1.25, 1.1, 1.0)
const SHADOW_SIZE := Vector2(0.5, 0.32)
const SHADOW_SCALES := [0.85, 1.15, 1.5]
const VISUAL_EXTENT := 64.0
const PICKUP_SOUND := &"shard_pickup"
const PICKUP_PITCH := 1.45
const SOUND_MIN_INTERVAL := 0.07

var flow: RunFlow
var player: Node3D
var camera: Camera3D
# The run's AreaController (current area's floor height). Typed as a plain
# Node on purpose: naming the scene-owned AreaController class here would
# eagerly compile it (and its autoload identifiers) whenever this script is
# preloaded standalone (pure core tests). Read dynamically in _ground_y().
var areas: Node
# The run's authority (ProgressRun); null = nothing can drop or be paid.
var authority: ProgressRun
# func() -> float: this step's horizontal pickup radius (Arena: Resonance).
var radius_provider: Callable
# Optional func(id: StringName, pitch: float) cue sink. When unset (the real
# Arena wiring) the pickup cue goes to the /root/GameAudio node, looked up at
# runtime (see _play_pickup_sound).
var sfx_sink: Callable = Callable()
var model := Model.new()
var rng := RandomNumberGenerator.new()
var seed_value: int = 0
var area: StringName = &""
var bounds := Rect2()
# Character base stats: the run's frozen character Luck (bind_luck, once; 0 = legacy roll).
var luck_bonus: float = 0.0
var _luck_bound := false

var _closed := false
var _advancing := false
var _refresh_queued := false
var _clock: float = 0.0
var _last_sound: float = -1.0
var _root: Node3D
var _tiers: Array[MultiMeshInstance3D] = []
var _shadow: MultiMeshInstance3D

# Diagnostics (validation and the debug inspector; never read by gameplay).
var ineligible_kills: int = 0
var rolls: int = 0
var misses: int = 0
var drops_made: int = 0
var drops_refused: int = 0
var duplicate_rolls_refused: int = 0
var coins_credited: int = 0
var claims_credited: int = 0
var claims_refused: int = 0
var reentry_refused: int = 0
var sound_requests: int = 0
var visual_refreshes: int = 0
var drawn_last: int = 0
var shadows_last: int = 0


static func derive_seed(loot_seed: int) -> int:
	# A separate, deterministic stream from the run's loot seed (0 = random).
	if loot_seed == 0:
		return 0
	var mixed := hash("%s:%d" % [SEED_SALT, loot_seed])
	return mixed if mixed != 0 else 1


static func roll_hits(generator: RandomNumberGenerator, luck: float = 0.0) -> bool:
	# THE Coin roll: exactly one random number, COIN_DROP_PERCENT in 100
	# scaled by the relative Luck (LuckRoll; luck 0 = the legacy integer draw).
	return LuckRoll.roll(generator, EconomyRules.COIN_DROP_PERCENT, luck)


func bind_luck(value: float) -> bool:
	# Character base stats: the Arena binds the run's character Luck ONCE, right after setup
	# and before any kill. A second bind or a bind after a roll is refused.
	if _luck_bound or rolls > 0 or _closed:
		return false
	_luck_bound = true
	luck_bonus = LuckRoll.sanitized_luck(value)
	return true


func setup(run_flow: RunFlow, actor: Node3D, view: Camera3D, area_controller: Node, loot_seed: int,
		run_authority: ProgressRun, radius_source: Callable = Callable()) -> void:
	flow = run_flow
	player = actor
	camera = view
	areas = area_controller
	authority = run_authority
	radius_provider = radius_source
	var derived := derive_seed(loot_seed)
	if derived != 0:
		rng.seed = derived
	else:
		rng.randomize()
	seed_value = int(rng.seed)
	_build_visuals()


# ------------------------------------------------------------------- drops --

func on_enemy_killed(origin: Vector3, event_token: int, eligible: bool) -> StringName:
	# See DROPS. `eligible` is RewardEligibility.coin_drop_eligible of this
	# death, decided by the Arena from frozen facts. Returns RESULT_*.
	if not eligible:
		ineligible_kills += 1
		return RESULT_INELIGIBLE
	if _closed or authority == null or not origin.is_finite():
		drops_refused += 1
		return RESULT_REFUSED
	if not authority.begin_coin_roll(event_token):
		duplicate_rolls_refused += 1
		return RESULT_REFUSED
	rolls += 1
	if not roll_hits(rng, luck_bonus):
		misses += 1
		return RESULT_MISS
	var point := Vector3(origin.x, _ground_y(), origin.z)
	point = AreaBounds.clamp_point(bounds, point, EDGE_MARGIN)
	var plan: Dictionary = model.plan_drop(area, point)
	if not bool(plan.ok):
		drops_refused += 1
		return RESULT_REFUSED
	var target := int(plan.target)
	var placed := false
	if target > 0:
		var record: Dictionary = model.get_record(target)
		var merged_id := authority.issue_coin_drop(event_token, int(record.get("drop", 0)))
		placed = merged_id > 0 and model.merge_into(target, EconomyRules.COIN_DROP_VALUE,
			StringName(plan.kind) == &"aggregate")
	else:
		var drop_id := authority.issue_coin_drop(event_token)
		placed = drop_id > 0 and model.add_drop(area, point, EconomyRules.COIN_DROP_VALUE, drop_id) > 0
	if not placed:
		drops_refused += 1
		return RESULT_REFUSED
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
	if _closed or flow == null or not flow.allows_world_interaction() or not is_finite(delta) or delta < 0.0:
		return
	if not is_instance_valid(player) or not player.is_inside_tree():
		return
	_advancing = true
	var step := minf(delta, Model.MAX_STEP)
	_clock += step
	var collected: Array = model.advance(step, player.global_position, area, current_radius())
	var credited_now := 0
	for raw: Variant in collected:
		var entry: Dictionary = raw
		var answer: Dictionary = {}
		if authority != null:
			answer = authority.claim_coin_drop(int(entry.get("drop", 0)))
		if bool(answer.get("ok", false)) and int(answer.get("coins", 0)) > 0:
			claims_credited += 1
			credited_now += int(answer.get("coins", 0))
		else:
			claims_refused += 1
	coins_credited += credited_now
	if not collected.is_empty():
		_play_pickup_sound()
		changed.emit()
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
	# RESULT: nothing is dropped or collected after the outcome. Uncollected
	# Coins stay unpaid (no automatic payout).
	_closed = true
	model.close()


func is_closed() -> bool:
	return _closed


# ------------------------------------------------------------------- areas --

func set_area_context(current_id: StringName, area_bounds: Rect2) -> void:
	# Arena._apply_area_context (start and every completed travel).
	if current_id != area:
		model.settle_area_change(current_id)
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


func tier_instance_count(tier: int) -> int:
	if tier < 0 or tier >= _tiers.size():
		return 0
	return _tiers[tier].multimesh.visible_instance_count


func get_visual_root() -> Node3D:
	return _root


func get_tier_node(tier: int) -> MultiMeshInstance3D:
	return _tiers[tier] if tier >= 0 and tier < _tiers.size() else null


func get_shadow_node() -> MultiMeshInstance3D:
	return _shadow


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["area"] = area
	data["seed"] = seed_value
	data["luck"] = luck_bonus
	data["chance"] = LuckRoll.chance(float(EconomyRules.COIN_DROP_PERCENT), luck_bonus)
	data["rolls"] = rolls
	data["misses"] = misses
	data["drops_made"] = drops_made
	data["drops_refused"] = drops_refused
	data["duplicate_rolls_refused"] = duplicate_rolls_refused
	data["ineligible_kills"] = ineligible_kills
	data["credited"] = coins_credited
	data["claims_credited"] = claims_credited
	data["claims_refused"] = claims_refused
	data["reentry_refused"] = reentry_refused
	data["drawn"] = drawn_last
	data["shadows"] = shadows_last
	data["closed"] = _closed
	return data


# ----------------------------------------------------------------- visuals --

func _build_visuals() -> void:
	_root = Node3D.new()
	_root.name = "CoinVisuals"
	add_child(_root)
	var cull := AABB(Vector3(-VISUAL_EXTENT, -8.0, -VISUAL_EXTENT), Vector3(VISUAL_EXTENT * 2.0, 16.0, VISUAL_EXTENT * 2.0))
	for tier in range(Art.tier_count()):
		var quad := QuadMesh.new()
		quad.size = Art.world_size(tier)
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		material.alpha_scissor_threshold = 0.5
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		PickupAtlas.bind(material, Art.texture_for(tier))
		material.vertex_color_use_as_albedo = true
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		quad.material = material
		var instance := MultiMeshInstance3D.new()
		instance.name = "CoinTier%d" % tier
		instance.multimesh = _make_multimesh(quad, true)
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.custom_aabb = cull
		_root.add_child(instance)
		_tiers.append(instance)
	var plane := SharedGeometry.plane(SHADOW_SIZE)
	var shadow_material := StandardMaterial3D.new()
	shadow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	shadow_material.albedo_texture = PixelShadows.texture_for(Vector2i(6, 4))
	shadow_material.albedo_color = PixelShadows.SHADOW_COLOR
	shadow_material.render_priority = PixelShadows.DRAW_PRIORITY
	_shadow = MultiMeshInstance3D.new()
	_shadow.name = "CoinShadows"
	_shadow.multimesh = _make_multimesh(plane, false)
	_shadow.material_override = shadow_material
	_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shadow.custom_aabb = cull
	_root.add_child(_shadow)


func _make_multimesh(mesh: Mesh, colors: bool) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = colors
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
	# Bounded: at most MAX_RECORDS_PER_AREA instances per tier, records of the
	# current area only, within RENDER_RADIUS of the player. The animation
	# phase is this controller's model clock, so it freezes with the run.
	if _root == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	visual_refreshes += 1
	var feet := player.global_position
	var anchor := Vector3(feet.x, 0.0, feet.z)
	_root.global_position = anchor
	var facing := Basis.IDENTITY
	if is_instance_valid(camera) and camera.is_inside_tree():
		facing = camera.global_transform.basis.orthonormalized()
	var counts: Array[int] = []
	counts.resize(_tiers.size())
	counts.fill(0)
	var shadows := 0
	var limit := Model.MAX_RECORDS_PER_AREA
	var radius_sq := RENDER_RADIUS * RENDER_RADIUS
	var drawn := 0
	for id: int in model.area_ids(area):
		var record: Dictionary = model.get_record(id)
		if record.is_empty():
			continue
		var point: Vector3 = record.pos
		if Vector2(point.x - feet.x, point.z - feet.z).length_squared() > radius_sq:
			continue
		var tier := Art.tier_of(int(record.coins))
		if counts[tier] >= limit:
			continue
		var flying := int(record.state) != Model.State.GROUND
		var local := point - anchor
		var lift := HOVER_HEIGHT + Art.world_size(tier).y * 0.5
		var width := 1.0
		var tint := Color.WHITE
		if flying:
			tint = FLIGHT_TINT
			width = 0.85
		else:
			var phase := _clock * BOB_SPEED + float(id) * 1.3
			lift += BOB_HEIGHT * sin(phase)
			if tier == 0:
				# A single coin turns on its edge and back (never vanishes).
				width = maxf(MIN_SPIN_WIDTH, absf(cos(_clock * SPIN_SPEED + float(id) * 0.7)))
		var xform := Transform3D(facing * Basis.from_scale(Vector3(width, 1.0, 1.0)), local + Vector3(0.0, lift, 0.0))
		var multimesh := _tiers[tier].multimesh
		multimesh.set_instance_transform(counts[tier], xform)
		multimesh.set_instance_color(counts[tier], tint)
		counts[tier] += 1
		drawn += 1
		if not flying and shadows < limit:
			var size := float(SHADOW_SCALES[tier])
			var ground := Vector3(local.x, point.y + PixelShadows.GROUND_LIFT, local.z)
			_shadow.multimesh.set_instance_transform(shadows,
				Transform3D(Basis.IDENTITY.scaled(Vector3(size, 1.0, size)), ground))
			shadows += 1
	for tier in range(_tiers.size()):
		_tiers[tier].multimesh.visible_instance_count = counts[tier]
	_shadow.multimesh.visible_instance_count = shadows
	drawn_last = drawn
	shadows_last = shadows


# ---------------------------------------------------------------- helpers --

func _play_pickup_sound() -> void:
	# Coalesced: one request per collecting frame, throttled; the existing
	# pickup cue, pitched up (no new audio asset).
	if _last_sound >= 0.0 and _clock - _last_sound < SOUND_MIN_INTERVAL:
		return
	_last_sound = _clock
	sound_requests += 1
	# The audio owner is resolved at RUNTIME, never named as an autoload
	# identifier: this script is also preloaded standalone (pure core tests),
	# where an unresolved global identifier would fail compilation.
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
	# areas.current.floor_y of the real AreaController, resolved dynamically
	# (see the `areas` field); a missing or non-numeric value falls through.
	if is_instance_valid(areas):
		var current: Variant = areas.get(&"current")
		if current is Object and is_instance_valid(current):
			var floor_value: Variant = (current as Object).get(&"floor_y")
			if floor_value is float or floor_value is int:
				return float(floor_value)
	if is_instance_valid(player) and player.is_inside_tree():
		return player.global_position.y
	return 0.0
