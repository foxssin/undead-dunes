extends RefCounted

# ---------------------------------------------------------------------------
# PursuerFixture: the shared, documented STAGING of the Pursuer pixel suites
# (tests/regression/pursuer_pixel.gd, tests/audio/pursuer_pixel_audio.gd,
# tests/visual/pursuer_pixel_visual.gd). Tests only, never referenced by
# production code.
#   hunter   the REAL BossDirector hunter slot of Desert Dunes Endless (the
#            accepted staging of tests/regression/gravebound_pursuer_gameplay.gd):
#            the pure schedule clock is moved to just before 900 s
#            (BossSchedule.next_event_time 1200 = the 300 / 600 fights are
#            over), ONE Arena.advance_frame(0.1) starts the real arrival
#            warning, BossDirector.advance(10 s) completes it and the director
#            spawns the hunter; real physics ticks walk it out of EMERGE.
#   prefer   debug_next_pattern prefers one pattern at the NEXT LEGAL attack;
#            the player stands at a range / bearing where that pattern fits,
#            the screen gate is forced on, the cooldown zeroed and the
#            on-screen clock aligned to its threshold. Every other gate (range
#            check, state machine, snapshot, hazard requests) is real.
#   phase 2  one attributed hit through Enemy.take_attributed_hit to just
#            below phase2_health_fraction (the real damage pipeline).
# Nothing here sets a boss state, plans a shape or creates a hazard.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const S_HIDDEN := 6
const S_DEATH := 7
const CLEAVE := &"pursuer_cleave"
const FURROW := &"pursuer_furrow"
const RING := &"pursuer_ring"
const IDS: Array[StringName] = [&"pursuer_cleave", &"pursuer_furrow", &"pursuer_ring"]
# Composition defaults (boss -> player bearing in degrees, atan2(z, x)): the
# boss lower-right / right of the player, away from the upper-left HUD.
const CLEAVE_RANGE := 3.0
const FURROW_RANGE := 8.0
const RING_RANGE := 6.0
const CLEAVE_BEARING := 200.0
const FURROW_BEARING := 200.0
const RING_BEARING := 180.0


static func begin_hunter(arena: Node) -> bool:
	# The real arrival warning of the hunter slot (see the header); no await.
	var bosses: Node = arena.get("bosses")
	var schedule: BossSchedule = bosses.get("schedule")
	schedule.next_event_time = 1200.0
	arena.set("elapsed_time", 899.95)
	arena.call("advance_frame", 0.1)
	return bool(bosses.call("is_hunter_event_active"))


static func finish_warning(arena: Node) -> void:
	var bosses: Node = arena.get("bosses")
	bosses.call("advance", 10.0, float(arena.get("elapsed_time")))


static func current_hunter(arena: Node) -> Node3D:
	var bosses: Node = arena.get("bosses")
	var boss := bosses.call("get_boss") as Node3D
	if boss != null:
		boss.set("screen_check_override", 1)
	return boss


static func spawn(tree: SceneTree, arena: Node) -> Node3D:
	# Headless suites: warning, spawn and the real EMERGE -> APPROACH ticks.
	if not begin_hunter(arena):
		return null
	finish_warning(arena)
	for index in range(2):
		await tree.process_frame
	var boss := current_hunter(arena)
	if boss == null:
		return null
	await wait_state(tree, boss, S_APPROACH, 400)
	return boss


static func wait_state(tree: SceneTree, boss: Node3D, wanted: int, max_ticks: int) -> bool:
	for index in range(max_ticks):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await tree.physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


static func place_player(arena: Node, boss: Node3D, distance: float, bearing_degrees: float) -> void:
	# The player stands `distance` from the boss along `bearing_degrees`.
	var hero: Node3D = arena.get("player")
	var angle := deg_to_rad(bearing_degrees)
	hero.global_position = Vector3(boss.global_position.x, hero.global_position.y, boss.global_position.z) \
		+ Vector3(cos(angle), 0.0, sin(angle)) * distance
	hero.set("velocity", Vector3.ZERO)


static func prepare(arena: Node, boss: Node3D, pattern_id: StringName, distance: float, bearing_degrees: float) -> void:
	# The staging of one decision (see the header); the boss still decides.
	place_player(arena, boss, distance, bearing_degrees)
	boss.set("debug_next_pattern", pattern_id)
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("visible_time", (boss.get("boss") as BossDefinition).min_visible_seconds)


static func force(tree: SceneTree, arena: Node, boss: Node3D, pattern_id: StringName, distance: float,
		bearing_degrees: float) -> bool:
	await wait_state(tree, boss, S_APPROACH, 600)
	prepare(arena, boss, pattern_id, distance, bearing_degrees)
	if not await wait_state(tree, boss, S_WINDUP, 240):
		return false
	var pattern := boss.get("active_pattern") as BossAttackPattern
	return pattern != null and pattern.id == pattern_id


static func enter_phase2(boss: Node3D) -> void:
	# One real attributed hit to just below the phase-2 threshold; the boss's
	# own next physics tick switches (see gravebound_pursuer.gd PHASE 2).
	var tune: PursuerTuning = boss.get("tune")
	var health := float(boss.get("health"))
	var target := float(boss.get("max_health")) * tune.phase2_health_fraction - 1.0
	if health > target:
		boss.call("take_attributed_hit", health - target, DamageSource.PROJECTILE)


static func pieces_of(arena: Node, hazard_id: StringName) -> Array[Node3D]:
	# Every hazard node of one id in the HazardField (any phase), field order.
	var result: Array[Node3D] = []
	var field: Node = arena.get("hazards")
	for hazard: Node in field.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == hazard_id:
			result.append(hazard as Node3D)
	return result


static func live_pieces(arena: Node, hazard_id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard in pieces_of(arena, hazard_id):
		if bool(hazard.call("is_live")):
			result.append(hazard)
	return result


static func view_of(hazard: Node) -> Node3D:
	if not is_instance_valid(hazard) or not hazard.has_method(&"get_pursuer_view"):
		return null
	return hazard.call("get_pursuer_view") as Node3D
