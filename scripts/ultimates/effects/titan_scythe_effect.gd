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
#   real reach x2.5 (playtest rework; was x1.8) and the visible model scaled
#   by the SAME x2.5 around the hands, so blade, slash sector and hit shape
#   keep the normal scythe's proportions; arc x1.35 capped at 300 degrees (a
#   Whirlwind stays 360), direct swing damage x1.25.
#
# ATTRIBUTION (CombatController.perform_melee; see the report's proc table)
#   - targets inside the NORMAL swing shape keep the normal swing semantics
#     exactly: the normal MELEE hit first (Harvest Swing included), then the
#     AMPLIFIED share (+25 %) as a separate ULTIMATE hit, then knockback and
#     the normal Bleeding Edge application from the UNBOOSTED amount. A kill
#     by the normal share is a regular MELEE kill (the normal swing would have
#     killed); a kill that needed the amplified share is an ULTIMATE kill and
#     never counts as a qualifying regular kill (no Soul Harvest, no spread,
#     no charge, no mastery kill).
#   - targets reachable ONLY through the enlarged reach/arc take the whole
#     amplified swing as ULTIMATE damage, get knockback but no bleed, and do
#     not count as Harvest Swing targets.
# No free invulnerability: nothing here touches contact protection.
# ---------------------------------------------------------------------------


func _init() -> void:
	super(Catalog.TITAN_SCYTHE)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	if ctx.player.has_method("set_ultimate_melee_modifier"):
		ctx.player.call("set_ultimate_melee_modifier", modifier())
	if ctx.player.has_method("set_ultimate_weapon_scale"):
		ctx.player.call("set_ultimate_weapon_scale", float(tuning["weapon_scale"]))
	ctx.play(Catalog.sfx(id))


func modifier() -> Dictionary:
	return {"reach_mult": float(tuning["reach_mult"]), "arc_mult": float(tuning["arc_mult"]),
		"arc_cap": float(tuning["arc_cap"]), "damage_mult": float(tuning["damage_mult"])}


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	if remaining <= 0.000001:
		finish(ctx)


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_restore(ctx)


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_restore(ctx)


func _restore(ctx: UltimateContext) -> void:
	if ctx == null or ctx.player == null or not is_instance_valid(ctx.player):
		return
	if ctx.player.has_method("set_ultimate_melee_modifier"):
		ctx.player.call("set_ultimate_melee_modifier", {})
	if ctx.player.has_method("set_ultimate_weapon_scale"):
		ctx.player.call("set_ultimate_weapon_scale", 1.0)
