extends "res://scripts/challenges/necropolis_site_encounter.gd"

# ---------------------------------------------------------------------------
# CursedSarcophagusEncounter: the Necropolis CURSED SARCOPHAGUS (Endless,
# optional; scenes/encounters/cursed_sarcophagus_encounter.tscn with the
# authored scenes/areas/necropolis/cursed_sarcophagus.tscn). The shared site
# life (timing, spacing, placement on the loops, guidance, interaction) is
# NecropolisSiteEncounter; this script adds the guardian and its reward.
#
# TIMING: ODDS on the run clock from 150 s, one roll per 30 eligible s,
# 30 % + 15 points per miss, certain at 330 s (subject to every blocker).
# Besides the shared blockers it never appears while a boss is due within
# the opening window (fight_seconds + BOSS_MARGIN), so a fresh sarcophagus
# can always be opened at once.
#
# OPEN (interact): refused while a boss is due within fight_seconds plus
# BOSS_MARGIN (the fight would overlap it), besides the shared blockers. The
# guardian (`guardian`, the Tank) emerges GUARDIAN_SPAWN_RADIUS beside the
# casket, on open floor, at least GUARDIAN_MIN_PLAYER_DISTANCE from the player
# (the far side first; valid even with the player on the casket): elite, protected from distance
# cleanup and cap replacement (is_event_protected), health = the director's
# curve x the elite multiplier x guardian_health_multiplier, marked by a
# crimson ring and crown. Capacity: one SpawnDirector reservation (owner
# OWNER); at the cap make_room_for_special() frees one ordinary slot first,
# never exceeding the cap. A failed spawn (no point, no slot) keeps the
# sarcophagus SEALED and REVEALED (nothing consumed); the opening is the one
# successful use of the run.
#
# FIGHT (BUSY): fight_seconds of active time (waiting while a boss event
# runs), shown on the HUD. The guardian's GENUINE accepted death (its
# `defeated` signal while the flow accepts same-frame events) reserves ONE
# reward chest (key CHEST_KEY: 1 bonus level + 1 Cure, never Insight). A
# guardian that leaves WITHOUT that death (cleanup, clear, despawn) or a
# fight that times out (the guardian sinks back, removed without a death)
# ends the sarcophagus WITHOUT a reward. The result ends it the same way.
# A refused chest reservation is retried every frame (never lost, never
# doubled: the key is checked first).
# ---------------------------------------------------------------------------

const OWNER := &"cursed_sarcophagus"
const CHEST_KEY := "necropolis:cursed_sarcophagus"
const CHEST_SOURCE := &"cursed_sarcophagus"
const LEVEL_SOURCE := &"sarcophagus_chest"
const GUARDIAN_META := &"sarcophagus_guardian"
# The spawn ring must lie beyond the minimum player distance, so a player
# standing ON the casket (sites have no collision) still gets a valid point.
const GUARDIAN_SPAWN_RADIUS := 4.0
const GUARDIAN_MIN_PLAYER_DISTANCE := 3.5
const GUARDIAN_SAMPLES := 8
const GUARDIAN_MARGIN := 1.0
const BOSS_MARGIN := 10.0
const GUARDIAN_COLOR := Color(1.0, 0.18, 0.16, 0.85)
const OPEN_SOUND := &"gravekeeper_emerge"
# Lid parts of the authored scene that slide aside when it opens.
const LID_PARTS: Array[String] = ["Cover", "Relief", "Skull", "Teeth", "Eye0", "Eye2"]

enum Fight { NONE, FIGHTING, WON, FAILED }

@export var guardian: EnemyDefinition
@export var guardian_health_multiplier: float = 3.0
@export var fight_seconds: float = 75.0
@export var reward_levels: int = 1
@export var reward_cures: int = 1

var fight: int = Fight.NONE
var guardian_id: int = 0
var guardian_node: Node3D = null
var fight_left: float = 0.0
var chest_id: int = 0
var chest_pending := false
var reward_origin := Vector3.ZERO
var _ring_material: StandardMaterial3D

# Diagnostics.
var awakenings: int = 0
var spawn_failures: int = 0
var guardian_kills: int = 0
var guardian_losses: int = 0
var timeouts: int = 0
var rewards_granted: int = 0
var chest_retries: int = 0


func default_timing() -> EncounterTimingPolicy:
	return caller_odds(150.0, 30.0, 0.3, 0.15, 330.0)


func _on_site_bound() -> void:
	# A sarcophagus revealed while its opening is refused would sit unusable,
	# so the shared reveal lookahead covers at least the whole opening window
	# (the base keeps its blocker order: boss, relief, boss_due, activity,
	# spacing). A revealed one still freezes via _extra_block_reason.
	boss_lookahead_seconds = maxf(boss_lookahead_seconds, opening_window())
	_ring_material = StandardMaterial3D.new()
	_ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ring_material.albedo_color = GUARDIAN_COLOR


func _on_revealed() -> void:
	_set_lid_open(false)


# ------------------------------------------------------------------- use --

func opening_window() -> float:
	# Seconds of boss-free time an opening needs (the fight plus a margin).
	return fight_seconds + BOSS_MARGIN


func _extra_block_reason() -> String:
	if phase == Phase.REVEALED and boss_due_within(context.elapsed(), opening_window()):
		return LocText.mark("A boss is coming. The sarcophagus can wait.")
	return ""


func _interact() -> bool:
	var now := context.elapsed()
	var enemy := _spawn_guardian(now)
	if enemy == null:
		spawn_failures += 1
		context.hud.show_toast(LocText.msg("The sarcophagus resists. Try again in a moment."))
		return false
	fight = Fight.FIGHTING
	phase = Phase.BUSY
	guardian_id = enemy.get_instance_id()
	guardian_node = enemy
	fight_left = fight_seconds
	awakenings += 1
	enemy.connect(&"defeated", _on_guardian_defeated)
	enemy.tree_exiting.connect(_on_guardian_exiting.bind(guardian_id), CONNECT_ONE_SHOT)
	_set_lid_open(true)
	GameAudio.play_sfx(OPEN_SOUND)
	context.hud.show_toast(LocText.msg("The guardian awakens! Defeat it for a reward chest."))
	return true


func _spawn_guardian(now: float) -> Node3D:
	var director := context.director
	if guardian == null or director == null:
		return null
	var point: Variant = guardian_point()
	if not (point is Vector3):
		return null
	if not director.reserve_slots(OWNER, 1):
		if not director.make_room_for_special() or not director.reserve_slots(OWNER, 1):
			return null
	var modifiers := {"reservation": OWNER, "elite": true, "setup": _mark_guardian}
	var budget: SpawnBudget = director.model
	if budget != null:
		modifiers["health_multiplier"] = budget.health_multiplier(now) * budget.rules.elite_health_multiplier \
			* guardian_health_multiplier
		modifiers["xp_reward"] = budget.xp_for(guardian.xp_reward, now, true)
	var enemy := director.spawn_definition(guardian, modifiers, point)
	director.release_slots(OWNER)
	return enemy


func guardian_point() -> Variant:
	# Beside the casket, on open floor, the side away from the player first.
	var feet := context.player.global_position
	var bounds := context.areas.get_bounds()
	var blocked: Array = context.areas.get_blocked_zones()
	var away := Vector2(site_point.x - feet.x, site_point.z - feet.z)
	var start := away.angle() if away.length() > 0.01 else 0.0
	for index in range(GUARDIAN_SAMPLES):
		# 0, +45, -45, +90, -90 ... degrees from the far side.
		var step := floorf(float(index + 1) * 0.5)
		var turn := step * (TAU / float(GUARDIAN_SAMPLES)) * (1.0 if index % 2 == 1 else -1.0)
		var angle := start + turn
		var point := Vector3(site_point.x + cos(angle) * GUARDIAN_SPAWN_RADIUS, feet.y,
			site_point.z + sin(angle) * GUARDIAN_SPAWN_RADIUS)
		if AreaBounds.is_placeable(bounds, blocked, point, GUARDIAN_MARGIN) \
				and _flat(point, feet) >= GUARDIAN_MIN_PLAYER_DISTANCE:
			return point
	return null


func _mark_guardian(enemy: Node3D) -> void:
	# Runs inside spawn_definition BEFORE the guardian is announced or added.
	enemy.set(&"is_event_protected", true)
	enemy.set_meta(GUARDIAN_META, true)
	var ring := RingTelegraph.torus(1.1, 0.14, _ring_material)
	ring.name = "GuardianRing"
	ring.position.y = 0.06
	enemy.add_child(ring)
	var crown := MeshInstance3D.new()
	crown.name = "GuardianCrown"
	var shape := CylinderMesh.new()
	shape.top_radius = 0.34
	shape.bottom_radius = 0.2
	shape.height = 0.22
	shape.radial_segments = 6
	shape.rings = 1
	crown.mesh = shape
	crown.material_override = _ring_material
	crown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	crown.position.y = 2.6
	enemy.add_child(crown)


# ----------------------------------------------------------------- fight --

func _advance_busy(delta: float, now: float) -> void:
	if fight != Fight.FIGHTING:
		return
	if not _boss_holds():
		fight_left -= delta
	if fight_left <= 0.0:
		timeouts += 1
		_fail(now, LocText.mark("The guardian sank back into its tomb. No reward."))
		return
	context.hud.update_status_line(site_id, LocText.msg("Sarcophagus Guardian: defeat it within {seconds}s",
		{"seconds": ceili(fight_left)}), clampf(fight_left / maxf(fight_seconds, 0.001), 0.0, 1.0), GUARDIAN_COLOR)


func _advance_owned(_delta: float, _now: float) -> void:
	if chest_pending:
		_reserve_chest()


func activity_block_reason() -> String:
	# A running guardian fight is a scripted combat activity: the procession
	# horde and the other sites wait for it.
	if _closed or fight != Fight.FIGHTING:
		return ""
	return LocText.mark("Defeat the Sarcophagus Guardian first.")


func _on_guardian_defeated(enemy: Node3D) -> void:
	# The Arena's kill pipeline is connected first; only a GENUINE accepted
	# death of THIS guardian during the fight counts.
	if _closed or fight != Fight.FIGHTING or enemy == null or enemy.get_instance_id() != guardian_id:
		return
	if not context.flow.accepts_same_frame_events():
		return
	fight = Fight.WON
	guardian_kills += 1
	reward_origin = enemy.global_position
	guardian_node = null
	_reserve_chest()
	_mark_spent(context.elapsed())
	context.hud.update_status_line(site_id, null)
	context.hud.show_toast(LocText.msg("The guardian is destroyed! A reward chest appeared."))


func _on_guardian_exiting(id: int) -> void:
	# Left the tree WITHOUT the accepted death (a genuine kill already ended
	# the fight): despawned, cleared or removed. No reward.
	if _closed or not is_inside_tree() or fight != Fight.FIGHTING or id != guardian_id:
		return
	guardian_losses += 1
	guardian_node = null
	_fail(context.elapsed(), LocText.mark("The guardian vanished. The sarcophagus lies empty."))


func _fail(now: float, message: String) -> void:
	fight = Fight.FAILED
	var node := guardian_node
	guardian_node = null
	guardian_id = 0
	if is_instance_valid(node) and not bool(node.get(&"is_dead")):
		var parent := node.get_parent()
		if parent != null:
			parent.remove_child(node)
		node.queue_free()
	_mark_spent(now)
	context.hud.update_status_line(site_id, null)
	context.hud.show_toast(LocText.msg(message))


func _reserve_chest() -> void:
	# ONE reservation under CHEST_KEY; retried while refused.
	var chests := context.reward_chests
	if chests == null or _closed:
		chest_pending = false
		return
	if chests.model.has_key(CHEST_KEY):
		chest_pending = false
		return
	var id := chests.request_chest({"key": CHEST_KEY, "source": CHEST_SOURCE, "origin": reward_origin,
		"area": area_id if area_id != &"" else context.current_area(),
		"reward": {"levels": reward_levels, "cures": reward_cures, "cure_source": CureEconomyModel.SOURCE_CHALLENGE,
			"level_source": LEVEL_SOURCE, "insight_eligible": false}})
	if id > 0:
		chest_id = id
		chest_pending = false
		rewards_granted += 1
	else:
		chest_pending = true
		chest_retries += 1


func _on_result() -> void:
	# The result ends a running fight without a reward (the guardian stays
	# with the arena and is freed with it).
	if fight == Fight.FIGHTING:
		fight = Fight.FAILED
	guardian_node = null
	chest_pending = false


func _on_teardown() -> void:
	_closed = true
	if context != null and context.director != null and is_instance_valid(context.director):
		context.director.release_slots(OWNER)


# ---------------------------------------------------------- presentation --

func _set_lid_open(opened: bool) -> void:
	if not is_instance_valid(site_visual):
		return
	for part_name in LID_PARTS:
		var part := site_visual.get_node_or_null(NodePath(part_name)) as Node3D
		if part == null:
			continue
		if not part.has_meta(&"closed_position"):
			part.set_meta(&"closed_position", part.position)
		var closed: Vector3 = part.get_meta(&"closed_position")
		part.position = closed + (Vector3(1.5, -0.35, 0.0) if opened else Vector3.ZERO)
		part.rotation.z = -0.3 if opened else 0.0


func _hint_detail() -> Variant:
	return LocText.msg("Open it to awaken its guardian. Defeat it for a reward chest.")


func _reveal_message() -> String:
	return LocText.mark("A Cursed Sarcophagus has surfaced. Follow its beam.")


func _expire_message() -> String:
	return LocText.mark("The Cursed Sarcophagus sinks back into the earth.")


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"fight": Fight.keys()[fight], "guardian_id": guardian_id, "fight_left": fight_left, "chest_id": chest_id,
		"chest_pending": chest_pending, "awakenings": awakenings, "spawn_failures": spawn_failures,
		"kills": guardian_kills, "losses": guardian_losses, "timeouts": timeouts, "rewards": rewards_granted})
	return data
