extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# TITAN SCYTHE (first Desert Reaper Ultimate). An 18 s swing modifier.
#
# A COMPOSITIONAL modifier, never a resource change: the Player copies it
# into each swing's AttackPayload SNAPSHOT (titan_reach / titan_arc /
# titan_damage_mult); WeaponStats, the WeaponDefinition and every shared
# resource stay untouched, and removing the modifier restores the normal
# swing at once (the next swing). The visible scythe model is scaled for the
# duration (presentation only).
#
#   real reach x2.5 (user-authorised) and the visible model scaled
#   by the SAME x2.5 around the hands, so shaft, slash shape and hit shape
#   keep the normal scythe's proportions; arc x1.35 capped at 300 degrees (a
#   Whirlwind stays 360), direct swing damage x1.25. The pixel presentation never
#   changes these numbers.
#
# ATTRIBUTION (CombatController.perform_melee; see DamageSource PROC POLICY)
#   - targets inside the NORMAL swing shape keep the normal swing semantics
#     exactly: the normal MELEE hit first (Harvest Swing included), then the
#     AMPLIFIED share (+25 %) as a separate ULTIMATE hit, then knockback and
#     the normal Bleeding Edge application from the UNBOOSTED amount. A kill
#     by the normal share is a regular MELEE kill (the normal swing would have
#     killed); a kill that needed the amplified share is an ULTIMATE kill and
#     never counts as a qualifying regular kill (no Soul Harvest, no spread,
#     no Ultimate charge; it still rolls for an ordinary Coin pickup).
#   - targets reachable ONLY through the enlarged reach/arc take the whole
#     amplified swing as ULTIMATE damage, get knockback but no bleed, and do
#     not count as Harvest Swing targets.
# No free invulnerability: nothing here touches contact protection.
#
# PRESENTATION AND AUDIO (Ultimate pixel effects; presentation only)
#   BLADE  for the window the plain steel blade is replaced by a giant
#          spectral pixel crescent with a violet eye, attached to the REAL
#          scythe head (Player.set_ultimate_weapon_overlay): the real shaft
#          and the hands stay, and it follows the real aim and swing. The
#          ordinary blade returns with the window's end and every cancel.
#   SWING  CombatController reports every Titan swing with its REAL enlarged
#          reach and arc (titan_swing_sink -> on_titan_swing): an OPEN stepped
#          cut arc on that reach, revealed the way the blade sweeps, and at
#          most two short stepped echoes of the blade's own recent positions.
#          It replaces the legacy filled sector of that swing (never a floor
#          carpet); the hit test is untouched.
#          SWEPT BAND: the swept angular band INSIDE that real reach / arc is
#          also covered by four rings of connected stepped SWEEP strokes,
#          revealed as the blade passes and fading over 0.3 s (one shared
#          batch; still at most two blade echoes). VISUAL ONLY: reach, arc,
#          damage, hits, timing and the window are unchanged.
#   CUE    the activation cue once. A REAL swing still plays its ONE weapon
#          report (Player), only deeper: the modifier carries swing_pitch and
#          the Player applies it to that one report (no second cue, no new cue
#          id). Nothing per frame or per target.
# ---------------------------------------------------------------------------

# Diagnostics.
var swings_seen: int = 0
var swings_drawn: int = 0
var blade_attached := false


func _init() -> void:
	super(Catalog.TITAN_SCYTHE)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	if ctx.player.has_method("set_ultimate_melee_modifier"):
		ctx.player.call("set_ultimate_melee_modifier", modifier())
	if ctx.player.has_method("set_ultimate_weapon_scale"):
		ctx.player.call("set_ultimate_weapon_scale", float(tuning["weapon_scale"]))
	var fx := pixel()
	blade_attached = fx != null and fx.attach_blade(ctx.player, float(tuning["weapon_scale"]))
	ctx.play(Catalog.sfx(id))


func modifier() -> Dictionary:
	return {"reach_mult": float(tuning["reach_mult"]), "arc_mult": float(tuning["arc_mult"]),
		"arc_cap": float(tuning["arc_cap"]), "damage_mult": float(tuning["damage_mult"]),
		"swing_pitch": float(tuning["swing_pitch"])}


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	if remaining <= 0.000001:
		finish(ctx)


func on_titan_swing(center: Vector3, direction: Vector3, reach: float, arc: float, _whirlwind: bool,
		ctx: UltimateContext) -> bool:
	# One REAL Titan swing (see PRESENTATION AND AUDIO). true = drawn here.
	if not active:
		return false
	swings_seen += 1
	var fx := pixel()
	if fx == null:
		return false
	swings_drawn += 1
	var seconds := 0.2
	var weapon: Variant = ctx.player.get("weapon") if ctx.player != null and is_instance_valid(ctx.player) else null
	if weapon is WeaponDefinition:
		seconds = (weapon as WeaponDefinition).swing_seconds
	fx.spawn_titan_swing(center, direction, reach, arc, seconds)
	return true


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_restore(ctx)
	_clear_visuals()


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_restore(ctx)


func _restore(ctx: UltimateContext) -> void:
	blade_attached = false
	var player: Node3D = ctx.player if ctx != null and ctx.player != null and is_instance_valid(ctx.player) else null
	var fx := pixel()
	if fx != null:
		# The ordinary steel blade returns with the overlay's removal.
		fx.detach_blade(player)
	if player == null:
		return
	if player.has_method("set_ultimate_melee_modifier"):
		player.call("set_ultimate_melee_modifier", {})
	if player.has_method("set_ultimate_weapon_scale"):
		player.call("set_ultimate_weapon_scale", 1.0)


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"swings_seen": swings_seen, "swings_drawn": swings_drawn, "blade_attached": blade_attached})
	return data
