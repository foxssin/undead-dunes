extends SceneTree

# ---------------------------------------------------------------------------
# RESONANCE ITEM PICKUPS VISUAL: a deterministic rendered fixture over REAL
# arenas (all four persistence leases, fixed seeds, no combat or loot RNG:
# every item is placed explicitly, the tree is paused and advanced in fixed
# steps; only settle() runs a few real physics steps so the Cure trigger
# overlap can collect, exactly like play).
#   mixed_before.png   Resonance active; three Mutation Shards, an ordinary
#                      Cure, a reward (boss-source) Cure and a Resonance Gland
#                      at known distances (4.5 - 6.5 m), two free pouch slots
#   mixed_during.png   three fixed steps later: every item visibly mid-flight,
#                      ampoule art and pixel shadows travelling with it
#   mixed_after.png    everything arrived and was collected (counters printed)
#   full_before.png    a FULL healthy pouch: two Cures 4 m away, a gland and
#                      shards around, Resonance active
#   full_during.png    shards and the gland fly; the Cures stay where they lay
#   full_after.png     shards/gland collected; both Cures still on the ground
#   paused.png         a flight frozen behind the pause menu (real frames ran)
#   expired.png        the buff expired mid-flight: items lie where they
#                      stopped, no magnet left
# A screenshot is no collection proof: every scene prints its real counters
# and asserts them headless as well; captures are only written with a
# rendering device. Captures go to res://tests/output/resonance_item_pickups_visual/
# unless -- --out=<folder> is given.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/resonance_item_pickups_visual.gd
# Prints "RESONANCE ITEM PICKUPS VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "resonance_item_pickups_visual"
const STEP := 0.05
const SEED := 4242
const EPS := 0.002
# mixed before/during/after, full before/during/after, paused, expired.
const EXPECTED_CAPTURES := 8

var checks := 0
var failures := 0
var captures := 0
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics_frames(count: int) -> void:
	for index in range(count):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _mixed_scene()
	await _full_pouch_scene()
	await _pause_and_expiry_scene()
	# With a rendering device every scene must reach its last capture (an
	# aborted scene would otherwise only show up as a missing file).
	if DisplayServer.get_name() != "headless":
		check(captures == EXPECTED_CAPTURES, "all %d captures were written (%d)" % [EXPECTED_CAPTURES, captures])
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("RESONANCE ITEM PICKUPS VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	arena.run_state.level = 5000
	arena.hud.hide()
	return arena


func capture(file_name: String) -> void:
	await frames(3)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name))
	captures += 1


func settle(count: int = 6) -> void:
	# A few REAL physics steps: the Arena's collect_touching overlap.
	paused = false
	await physics_frames(count)
	paused = true


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func feet_of(arena: Node) -> Vector3:
	var feet: Vector3 = arena.player.global_position
	return feet


func gland_at(arena: Node, point: Vector3) -> int:
	# The controller's real kill entry with a certain chance (own cooldown
	# cleared first: a test seam on the run-owned model, no Cure stream).
	arena.resonance.model.cooldown_remaining = 0.0
	var result: StringName = arena.resonance.on_enemy_killed(point, 1.0, false, false)
	var id: int = arena.resonance.model.last_drop_id
	return id if result == ResonanceGlandModel.DROP_SUCCESS else 0


func gland_pos(arena: Node, id: int) -> Vector3:
	var model: ResonanceGlandModel = arena.resonance.model
	var record := model.get_record(id)
	return record.pos if not record.is_empty() else Vector3.INF


# Item probes take a RAW Variant: a collected Cure is queue_free()d, and a
# freed object passed to a typed (Node3D) parameter raises a SCRIPT ERROR
# before any is_instance_valid() guard inside could run (this aborted the
# mixed scene before mixed_after.png). Validity is decided on the Variant
# first; only a valid object is cast and read.
func valid_item(cure: Variant) -> Node3D:
	if typeof(cure) != TYPE_OBJECT or not is_instance_valid(cure):
		return null
	var node: Node3D = cure as Node3D
	return node


func is_live(cure: Variant) -> bool:
	var node: Node3D = valid_item(cure)
	return node != null and not bool(node.get("consumed"))


func is_pulled(cure: Variant) -> bool:
	var node: Node3D = valid_item(cure)
	return node != null and bool(node.get("pulled"))


func info(arena: Node, label: String) -> void:
	# Real counters behind every capture (a screenshot is no proof).
	var model: ResonanceGlandModel = arena.resonance.model
	var shards: MutationShardModel = arena.shards.model
	print("info: %s | resonance %.2fs left, flights %d (glands %d, cures %d), gland pickups %d (pulled %d), ground glands %d | cures carried %d, collected %d, live pickups %d, pull starts %d / stops %d | shards live %d, moving %d, xp %d"
		% [label, float(arena.resonance.remaining_seconds()), int(arena.resonance.flight_count()), model.flying_count(),
		int(arena.cures.resonance_pull_count()), model.pickups, model.pulled_pickups, model.ground_count(),
		int(arena.run_state.cures), int(arena.run_state.cures_collected), int(arena.cures.live_pickups().size()),
		int(arena.cures.resonance_pull_starts), int(arena.cures.resonance_pull_stops), shards.live_count(),
		shards.moving_count(), int(arena.run_state.total_xp)])


func place_shards(arena: Node, distance: float, angles: Array) -> void:
	var feet := feet_of(arena)
	for angle: float in angles:
		arena.shards.drop(feet + Vector3(cos(angle), 0.0, sin(angle)) * distance, 6)


# ------------------------------------------------------------------- scenes --

func _mixed_scene() -> void:
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	# CHANGED CONTRACT (shared progression): the run Cistern slot is retired; explicit
	# fixture on THIS run's private sanitized rules copy (2-slot pouch).
	state.rules.cure_capacity = 2
	check(state.get_capacity() == 2, "two free pouch slots")
	place_shards(arena, 6.0, [0.4, 2.6, 4.4])
	var ordinary: Node3D = arena.cures.spawn_cure(feet + Vector3(-4.5, 0.0, -2.0), false)
	state.cures = state.get_capacity()
	var result: StringName = arena.cures.grant_reward_cure(feet + Vector3(4.0, 0.0, -3.0), CureEconomyModel.SOURCE_BOSS)
	state.cures = 0
	var live: Array = arena.cures.live_pickups()
	var reward: Node3D = live[live.size() - 1] if live.size() >= 2 else null
	var g := gland_at(arena, feet + Vector3(0.5, 0.0, -6.4))
	check(ordinary != null and result == RunState.PICKUP_FULL and reward != null and StringName(reward.get("source")) == &"boss"
		and g > 0, "an ordinary Cure, a reward Cure (boss source) and a gland lie around")
	check(bool(arena.resonance.grant_reward_buff()), "Resonance active (the shared reward entry)")
	await frames(1)
	var ordinary0: Vector3 = ordinary.global_position
	var reward0: Vector3 = reward.global_position
	var g0 := gland_pos(arena, g)
	check(ordinary.is_art_visible() and reward.is_art_visible() and int(arena.resonance.visible_count()) == 1
		and int(arena.shards.visible_count()) == 3, "before: two ampoules, one gland and three shards are drawn")
	info(arena, "mixed before")
	await capture("mixed_before.png")
	for index in range(3):
		arena.advance_frame(STEP)
	var hop := ResonanceGlandModel.PULL_SPEED * STEP * 3.0
	check(absf(flat(ordinary0, ordinary.global_position) - hop) < EPS and absf(flat(reward0, reward.global_position) - hop) < EPS
		and absf(flat(g0, gland_pos(arena, g)) - hop) < EPS, "during: each item moved exactly %.2f m in three steps" % hop)
	check(is_pulled(ordinary) and is_pulled(reward) and state.cures == 0 and is_live(ordinary) and is_live(reward),
		"during: both Cures in flight, nothing collected yet")
	var shadow: MeshInstance3D = ordinary.get_ground_shadow()
	check(shadow != null and shadow.get_parent() == ordinary and shadow.visible and ordinary.is_art_visible(),
		"during: the ampoule and its pixel shadow travel together")
	check(int(arena.resonance.visible_count()) == 1 and arena.resonance.is_slot_art_visible(0)
		and arena.resonance.get_slots()[0].position.is_equal_approx(gland_pos(arena, g)), "during: the gland slot is drawn at its pulled position")
	info(arena, "mixed during")
	await capture("mixed_during.png")
	for index in range(12):
		arena.advance_frame(STEP)
	await settle(6)
	await frames(1)
	paused = true
	var model: ResonanceGlandModel = arena.resonance.model
	check(not is_live(ordinary) and not is_live(reward) and state.cures == 2 and model.pulled_pickups == 1
		and model.ground_count() == 0 and arena.shards.model.live_count() == 0 and int(state.total_xp) > 0,
		"after: both Cures stored once, the gland taken on arrival, every shard paid")
	info(arena, "mixed after")
	await capture("mixed_after.png")
	paused = false


func _full_pouch_scene() -> void:
	var arena: Node = await new_arena()
	var state: RunState = arena.run_state
	var feet := feet_of(arena)
	var a: Node3D = arena.cures.spawn_cure(feet + Vector3(4.0, 0.0, -1.5), false)
	var b: Node3D = arena.cures.spawn_cure(feet + Vector3(-4.0, 0.0, -1.5), false)
	state.cures = state.get_capacity()
	place_shards(arena, 5.5, [1.2, 2.0])
	var g := gland_at(arena, feet + Vector3(0.0, 0.0, -5.5))
	check(a != null and b != null and g > 0 and bool(arena.resonance.grant_reward_buff()), "a full pouch, two Cures, a gland, Resonance")
	await frames(1)
	var a0: Vector3 = a.global_position
	var b0: Vector3 = b.global_position
	info(arena, "full before")
	await capture("full_before.png")
	for index in range(3):
		arena.advance_frame(STEP)
	check(a.global_position == a0 and b.global_position == b0 and not is_pulled(a) and not is_pulled(b)
		and bool(arena.resonance.model.get_record(g).get("flying", false)), "during: the gland flies, the unusable Cures stay")
	info(arena, "full during")
	await capture("full_during.png")
	for index in range(12):
		arena.advance_frame(STEP)
	check(a.global_position == a0 and b.global_position == b0 and is_live(a) and is_live(b) and a.is_art_visible()
		and b.is_art_visible() and arena.resonance.model.ground_count() == 0 and int(arena.cures.resonance_pull_starts) == 0,
		"after: the gland was taken; both Cures still lie where they fell")
	info(arena, "full after")
	await capture("full_after.png")
	paused = false


func _pause_and_expiry_scene() -> void:
	var arena: Node = await new_arena()
	var feet := feet_of(arena)
	var cure: Node3D = arena.cures.spawn_cure(feet + Vector3(5.5, 0.0, -2.0), false)
	var g := gland_at(arena, feet + Vector3(-5.5, 0.0, -2.0))
	place_shards(arena, 6.0, [4.2, 5.2])
	check(cure != null and g > 0 and bool(arena.resonance.grant_reward_buff()), "a Cure, a gland and shards; Resonance active")
	arena.advance_frame(STEP)
	arena.advance_frame(STEP)
	var cure0: Vector3 = cure.global_position
	var g0 := gland_pos(arena, g)
	var left: float = arena.resonance.remaining_seconds()
	arena.toggle_pause()
	paused = false
	await frames(6)
	await physics_frames(3)
	check(int(arena.flow_state) == 1 and cure.global_position == cure0 and gland_pos(arena, g) == g0
		and is_equal_approx(float(arena.resonance.remaining_seconds()), left), "paused: real frames ran, every flight and the buff froze")
	info(arena, "paused")
	await capture("paused.png")
	arena.toggle_pause()
	paused = true
	# Test seam: 0.05 s of buff left, then a 0.25 s step straddling expiry.
	arena.resonance.model.buff_remaining = 0.05
	arena.advance_frame(0.25)
	var cure1: Vector3 = cure.global_position
	var g1 := gland_pos(arena, g)
	check(absf(flat(cure0, cure1) - ResonanceGlandModel.PULL_SPEED * 0.05) < EPS and not is_pulled(cure)
		and not bool(arena.resonance.is_active()) and int(arena.resonance.flight_count()) == 0,
		"expiry: only the active share moved them; every flight landed")
	for index in range(8):
		arena.advance_frame(STEP)
	check(cure.global_position == cure1 and gland_pos(arena, g) == g1 and is_live(cure), "after expiry they lie where they stopped")
	info(arena, "expired")
	await capture("expired.png")
	paused = false
