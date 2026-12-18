extends SceneTree

# ---------------------------------------------------------------------------
# FORGOTTEN KING: the Necropolis-only optional Insight quest and its boss on
# the REAL arena (scenes/run/arena.tscn) of an EARNED Necropolis (the verified
# progression path, MemoryProfileStore leases only; never a hotwired map).
# The permanent Insight rank is bought through the real shared-progression
# service (tests/support/shared_progression_fixture.gd) before the arena opens.
#
#   model       RoyalTombQuest (pure): rank 0 never arms; the same minimum
#               spacing for every rank (no rapid chain), better odds and an
#               earlier guarantee at higher ranks; nothing before the spacing,
#               certain at the guarantee; blocked time never rolls; a reveal
#               consumes the chance once; only the revealed, unopened tomb
#               opens, each tomb counts once; a fade keeps progress and
#               re-anchors; three tombs lead to the seal; awakening, retry and
#               victory only from their stages; seeded, reproducible streams
#   isolation   Insight 0: the tombs stay dormant and no Insight line shows;
#               Survive 5 / 15 Min bind no tomb and refuse the optional summon;
#               the Desert keeps the Saint, its reward profile and Dune Sight
#   progression Insight 3 on the earned Necropolis: the HUD shows the plain
#               Insight rank and the quest line; three SEPARATE sightings
#               (west loop / east loop / central yard), each on open floor
#               away from the player, with beam, status line (place and
#               distance), edge arrow and prompt; out of reach nothing opens;
#               each tomb is opened in person once; the spacing is claimed
#               while shown and released on use; nothing appears before the
#               minimum spacing even at Insight 3, while the shared gap frees
#               other events first; an ignored tomb fades, keeps progress and
#               frees the spacing; menus and repeated presses keep the area
#               playable
#   gates       a boss event, its relief, a boss due soon, another site's
#               spacing, a live event-protected elite and the pause each hold a
#               pending sighting (no reveal, nothing consumed), which appears
#               once they clear; the Catacombs (other area) never tick it
#   awaken      the seal after the third tomb; the first press only arms the
#               awakening; a boss due refuses it; a blocked spawn is given up
#               by the director, the seal returns (progress kept, no reward);
#               a removed King (clear_transient_actors(null)) returns it too;
#               the real awakening raises THE FORGOTTEN KING with the
#               Gravekeeper theme; the lit, armed seal and the cracked tombs
#               stand before it, every fight hides all of them (they must not
#               cover the safe path) and each retry restores them
#   fight       the supplied visual (+Z, yaw 180) floats with grouped arm and
#               crown pivots; ROYAL JUDGEMENT: staged ARC bands with one open
#               safe wedge, WARNING never hurts, the bands hurt, the wedge never
#               does; GOLDEN SEALS: converging lanes with a free corridor on
#               open floor, sliding seals, the lock point hurts, the corridor
#               never does; a lock inside solid scenery falls back; below half
#               health the wrath adds bands / lanes with fairness floors; a
#               regular slot due during the fight waits (never lost)
#   reward      the genuine kill: ONE chest (bonus level + Cure, the King's
#               own level source), no optional-boss milestone, no Saint or
#               scheduled-boss progress, a replay adds nothing, the area music
#               returns, the waiting regular boss then starts, the props stay
#               hidden mid-fight and only the cracked tombs return after the
#               victory (never the seal), the result names the King, the death
#               clears the quest
#   result      a death mid-fight and a Restart mid-quest clear everything
#   strings     every new player text exists in EN, DE and PL
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/forgotten_king.gd
# Prints "SECTION <name> checks=N" and "FORGOTTEN KING checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const RoyalTombQuest := preload("res://scripts/challenges/royal_tomb_quest.gd")
const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const FLOW_AREA_TRAVEL := 6
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 6262
const FAR := 100000.0
const OWNER := &"forgotten_king"
const CHEST_KEY := "necropolis.forgotten_king.victory"
const JUDGEMENT := 10
const SEALS := 11
const JUDGEMENT_ID := &"forgotten_king_judgement"
const SEAL_ID := &"forgotten_king_seal"
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const OPT_DORMANT := 0
const OPT_ACTIVE := 2
const OPT_VICTORY := 3
const THRONE := 3
const PLACE_SPOTS := [
	[Vector2(-29, -5), Vector2(-29, 5), Vector2(-29, -15), Vector2(-22, -20), Vector2(-22, 20)],
	[Vector2(29, 5), Vector2(29, -5), Vector2(29, 15), Vector2(22, 20), Vector2(22, -20)],
	[Vector2(0, -2), Vector2(0, 6), Vector2(0, -10), Vector2(-5, -20)],
]
const NEW_TEXTS := [
	"The Forgotten King", "THE FORGOTTEN KING", "{boss} RISES FROM HIS TOMB  {seconds}s\nHe floats up at the marked stone",
	"Royal Judgement", "Golden Seals", "THE KING RISES FROM HIS TOMB", "ROYAL JUDGEMENT - stand in the bright wedge",
	"GOLDEN SEALS - leave through the open path", "THE KING FALTERS - strike now", "THE KING FADES INTO SHADOW",
	"THE KING'S WRATH - wider judgement, more seals", "The Forgotten King awoke and fell",
	"Royal tombs opened: {count}/{total}", "All royal tombs opened. Awaken the Forgotten King.", "Defeat the Forgotten King.",
	"A marked elite still prowls. Defeat it first.", "A boss is coming. The King can wait.",
	"Insight reveals the Forgotten King's seal. Follow its beam.",
	"Insight reveals a royal tomb ({number}/{total}). Follow its golden beam.", "Central yard",
	"The King's seal sinks into the dark. It will rise again.", "The royal tomb fades. Insight will find it again.",
	"All three royal seals are broken. The Forgotten King stirs...",
	"Royal seal broken ({count}/{total}). Insight will reveal the next tomb.", "Press again to awaken the Forgotten King.",
	"The King's seal flickers. Try again in a moment.", "The Forgotten King awakens!",
	"The King did not rise. His seal awaits you again.", "Break seal", "Awaken", "Royal Tomb", "The King's Seal",
	"Press again to awaken him.", "Awaken the Forgotten King. Defeat him for a reward chest.",
	"Break its seal ({count}/{total} opened).", "The King's Seal: {place}, {distance}m - awaken him",
	"Royal tomb {number}/{total}: {place}, {distance}m", "ROYAL TOMB", "KING'S SEAL", "West loop", "East loop",
	"Insight rank: {rank}/{max}", "{label} {distance}m",
	"Permanent perception for every character. It reveals optional desert content in modes that have it, and the royal tombs of the Forgotten King in Necropolis Endless; quest stations still have to be found and completed in each run.",
]
const SECTION_MINIMUMS := {
	"model": 16, "isolation": 9, "progression": 22, "gates": 10, "awaken": 19, "fight": 24, "reward": 14,
	"result": 7, "strings": 3,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var store: MemoryProfileStore


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func _keyed(value: String, key: String, english: String) -> bool:
	# Exactly the stable message key, with its independent English en.po text.
	return value == key and LocText.is_key(key) and LocText.source(key) == english


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_model()
	await _test_isolation()
	await _test_campaign()
	await _test_result()
	_test_strings()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("FORGOTTEN KING checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(insight_rank: int) -> void:
	# An earned Necropolis (the verified service path) with `insight_rank`
	# ranks of the permanent shared Insight node bought through the service.
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 61)
	run.record_scheduled_boss(61)
	run.record_hunter_victory(61, &"gravebound_pursuer")
	run.abandon()
	if insight_rank > 0:
		var bought: bool = SharedFixture.grant_paid(gp, SharedFixture.NODE_INSIGHT, &"gunslinger", insight_rank)
		check(bought, "fixture: Insight %d bought through the shared-progression service" % insight_rank)


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func king_of(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/ForgottenKing")


func site_of(arena: Node, node_name: String) -> Node:
	return arena.get_node_or_null("Encounters/" + node_name)


func info(king: Node) -> Dictionary:
	var data: Dictionary = king.call("snapshot")
	return data


func quest_of(king: Node) -> RoyalTombQuest:
	var quest: RoyalTombQuest = king.get("quest")
	return quest


func isolate(arena: Node) -> void:
	# Fixture: the other world sites have spent their chances and the first
	# regular boss is far away, so only the King's quest claims the spacing.
	paused = true
	for site_name: String in ["CursedSarcophagus", "SoulAltar", "Catacombs"]:
		var site := site_of(arena, site_name)
		if site != null:
			(site.get("timer") as EncounterTimer).mark_consumed()
	arena.bosses.schedule.next_event_time = FAR


func park(arena: Node) -> void:
	# The player back at the graveyard start (at least 9 m from every spot).
	arena.player.global_position = Vector3(0.0, 0.05, 20.0)
	root.gui_release_focus()


func sight(arena: Node, king: Node, rank: int) -> bool:
	# The real sighting path: the clock reaches the guarantee after the
	# quest's anchor, one PLAYING frame places it (blockers still apply).
	paused = true
	park(arena)
	var quest := quest_of(king)
	var guarantee: float = RoyalTombQuest.policy_for_rank(rank).guarantee_seconds
	arena.elapsed_time = maxf(float(arena.elapsed_time), quest.anchor + guarantee + 0.5)
	arena.advance_frame(0.05)
	return quest.revealed != RoyalTombQuest.NONE


func approach(arena: Node, point: Vector3) -> void:
	arena.player.global_position = Vector3(point.x, 0.05, point.z + 1.6)
	root.gui_release_focus()


func open_revealed(arena: Node, king: Node) -> bool:
	var point: Vector3 = king.call("current_point")
	approach(arena, point)
	return bool(king.call("try_interaction"))


func reach_throne(arena: Node, king: Node, rank: int) -> bool:
	# Three real sightings and in-person openings, then the seal sighting.
	for index in range(RoyalTombQuest.TOMB_COUNT):
		if not sight(arena, king, rank) or not open_revealed(arena, king):
			return false
	return sight(arena, king, rank) and quest_of(king).revealed == THRONE


func awaken(arena: Node, king: Node) -> bool:
	# The deliberate two-press awakening at the revealed seal.
	var point: Vector3 = king.call("current_point")
	approach(arena, point)
	var armed: bool = king.call("try_interaction")
	var began: bool = king.call("try_interaction")
	return armed and began and quest_of(king).stage == RoyalTombQuest.Stage.FIGHT


func site_root(king: Node, index: int) -> Node3D:
	# The encounter's own site node (KingSeal or RoyalTomb<n>), null if unbuilt.
	var root_node: Node3D = king.get_node_or_null("KingSeal" if index == THRONE else "RoyalTomb%d" % index) as Node3D
	return root_node


func quest_props_hidden(king: Node) -> bool:
	# Fight clearance: neither the seal nor any tomb is drawn, by the query or
	# by the real node tree (the props must not cover the player).
	for index in range(THRONE + 1):
		var root_node := site_root(king, index)
		if bool(king.call("is_site_visible", index)) or (root_node != null and root_node.is_visible_in_tree()):
			return false
	return true


func cracked_tombs_shown(king: Node) -> bool:
	# Every opened tomb stands at its point, cracked (its Eye is dark), unlit.
	for tomb in range(RoyalTombQuest.TOMB_COUNT):
		var root_node := site_root(king, tomb)
		var eye: Node3D = root_node.get_node_or_null("Visual/Eye") as Node3D if root_node != null else null
		if root_node == null or not root_node.is_visible_in_tree() or eye == null or eye.visible \
				or bool(king.call("is_beam_visible", tomb)) or not quest_of(king).is_opened(tomb):
			return false
	return true


func seal_lit(king: Node) -> bool:
	var root_node := site_root(king, THRONE)
	return root_node != null and root_node.is_visible_in_tree() and bool(king.call("is_beam_visible", THRONE))


func raise_king(arena: Node) -> Node3D:
	# The director completes the arrival warning and spawns the King.
	arena.bosses.advance(4.0, arena.elapsed_time)
	var boss: Node3D = arena.bosses.get_boss()
	return boss


func ready_boss(arena: Node, boss: Node3D, spot: Vector3) -> void:
	# Out of EMERGE into APPROACH, driven manually (forced "off screen").
	boss.set_physics_process(false)
	boss.set("screen_check_override", 0)
	for index in range(8):
		if int(boss.get("state")) != S_EMERGE:
			break
		boss.call("_physics_process", 0.5)
	boss.global_position = Vector3(spot.x, boss.global_position.y, spot.z)
	arena.combat.clear_transient_actors(boss)


func step(boss: Node3D, seconds: float, dt: float = 0.1) -> void:
	for index in range(roundi(seconds / dt)):
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			return
		boss.call("_physics_process", dt)


func reset_boss(arena: Node, boss: Node3D) -> void:
	arena.hazards.clear_all()
	boss.call("clear_attack_presentation")
	boss.call("_set_state", S_APPROACH)
	boss.set("cooldown_remaining", 0.0)


func windup(arena: Node, boss: Node3D, kind: int) -> bool:
	var pattern: BossAttackPattern = boss.call("pattern_of_kind", kind)
	var to_player: Vector3 = arena.player.global_position - boss.global_position
	to_player.y = 0.0
	boss.call("_start_windup", pattern, to_player)
	arena.hazards.flush_now()
	return int(boss.get("state")) == S_WINDUP


func pieces(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		var definition := hazard.get("definition") as HazardDefinition
		if definition != null and definition.id == id:
			result.append(hazard)
	return result


func shapes_of(arena: Node, id: StringName) -> Array[HazardShape]:
	var result: Array[HazardShape] = []
	for hazard in pieces(arena, id):
		var shape: HazardShape = hazard.get("shape")
		if shape != null:
			result.append(shape)
	return result


func inside_any(shapes: Array[HazardShape], point: Vector3) -> bool:
	for shape in shapes:
		if shape.contains_point(point):
			return true
	return false


func damage_at(arena: Node, point: Vector3, fresh: bool = true) -> float:
	# One real contact poll with the player at `point`; HP lost by it.
	arena.player.global_position = point
	if fresh:
		arena.run_state.immunity_remaining = 0.0
		arena.run_state.hp = arena.run_state.max_hp
	var before := float(arena.run_state.hp)
	arena.combat.poll_contact_hits()
	return before - float(arena.run_state.hp)


func shield(arena: Node) -> void:
	arena.run_state.immunity_remaining = 1.0e6
	arena.run_state.hp = arena.run_state.max_hp


func ground(arena: Node) -> float:
	return float(arena.player.global_position.y)


func at(arena: Node, x: float, z: float) -> Vector3:
	return Vector3(x, ground(arena), z)


func count_prefix(arena: Node, prefix: String) -> int:
	var count := 0
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")).begins_with(prefix):
			count += 1
	return count


func chest_id(arena: Node, key: String) -> int:
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")) == key:
			return int(record.get("id", 0))
	return 0


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func open_floor(arena: Node, point: Vector3, margin: float) -> bool:
	return AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), point, margin)


func region_of(point: Vector3) -> int:
	for region in range(PLACE_SPOTS.size()):
		for spot: Vector2 in PLACE_SPOTS[region]:
			if Vector2(point.x, point.z).is_equal_approx(spot):
				return region
	return -1


func character_text(arena: Node) -> String:
	arena.call("refresh_hud")
	var label: Label = arena.hud.get("character_label")
	return label.text if label != null else ""


func milestone_keys(arena: Node, prefix: String) -> int:
	var count := 0
	var milestones: Dictionary = arena.progress_run.milestones
	for key: Variant in milestones:
		if String(key).begins_with(prefix):
			count += 1
	return count


# ------------------------------------------------------------------ model --

func _test_model() -> void:
	begin("model")
	var none := RoyalTombQuest.new(11)
	check(not none.tick(500.0, 1.0, 0, false) and none.timer == null and not none.is_pending(),
		"negative: Insight 0 never arms the quest timer")
	var p1: EncounterTimingPolicy = RoyalTombQuest.policy_for_rank(1)
	var p3: EncounterTimingPolicy = RoyalTombQuest.policy_for_rank(3)
	check(is_equal_approx(p1.earliest_seconds, p3.earliest_seconds) and is_equal_approx(p1.earliest_seconds, 90.0)
		and p1.clock == EncounterTimingPolicy.Clock.CALLER, "the minimum spacing (90 s) is the same at every rank")
	check(p3.base_chance > p1.base_chance and p3.guarantee_seconds < p1.guarantee_seconds
		and is_equal_approx(p1.guarantee_seconds, 180.0) and is_equal_approx(p3.guarantee_seconds, 140.0),
		"higher Insight raises the odds and brings the guarantee forward")
	var quest := RoyalTombQuest.new(42)
	quest.tick(0.0, 0.5, 3, false)
	quest.tick(89.0, 1.0, 3, false)
	check(quest.timer != null and int(quest.timer.rolls) == 0 and not quest.is_pending(),
		"negative: no roll before the minimum spacing, even at Insight 3")
	quest.tick(150.0, 1.0, 3, true)
	check(not quest.is_pending() and int(quest.timer.rolls) == 0 and int(quest.timer.blocked_ticks) > 0,
		"negative: blocked time never rolls (past the guarantee)")
	check(quest.tick(150.5, 0.5, 3, false) and quest.is_pending(), "the guarantee accepts the next free tick")
	check(not quest.record_reveal(THRONE) and not quest.record_reveal(7) and quest.is_pending(),
		"negative: no seal and no unknown tomb while seeking (the chance waits)")
	check(quest.record_reveal(1) and quest.revealed == 1 and not quest.record_reveal(2), "one reveal consumes the chance once")
	check(not quest.record_open(2, 160.0) and quest.opened_count() == 0, "negative: only the REVEALED tomb opens")
	check(quest.record_open(1, 160.0) and quest.opened_count() == 1 and is_equal_approx(quest.anchor, 160.0),
		"the revealed tomb opens and re-anchors the spacing")
	check(not quest.record_open(1, 161.0) and quest.opened_count() == 1, "negative: a tomb counts once")
	quest.tick(249.0, 1.0, 3, false)
	check(not quest.is_pending() and quest.spacing_left(249.0) > 0.0, "negative: the next sighting waits a full spacing")
	quest.tick(301.0, 1.0, 3, false)
	check(quest.is_pending() and quest.record_reveal(0) and quest.record_fade(320.0) and quest.opened_count() == 1
		and quest.revealed == RoyalTombQuest.NONE and is_equal_approx(quest.anchor, 320.0) and int(quest.fades) == 1,
		"an ignored tomb fades: progress kept, re-anchored")
	quest.tick(461.0, 1.0, 3, false)
	quest.record_reveal(0)
	quest.record_open(0, 470.0)
	quest.tick(611.0, 1.0, 3, false)
	quest.record_reveal(2)
	quest.record_open(2, 620.0)
	check(quest.stage == RoyalTombQuest.Stage.THRONE and quest.opened_count() == 3 and not quest.record_awakening(),
		"three unique tombs lead to the seal; no awakening before it is sighted")
	quest.tick(761.0, 1.0, 3, false)
	check(quest.record_reveal(THRONE) and quest.record_awakening() and quest.stage == RoyalTombQuest.Stage.FIGHT
		and not quest.tick(900.0, 1.0, 3, false), "the sighted seal awakens the King; nothing ticks during the fight")
	check(quest.record_retry() and quest.revealed == THRONE and quest.stage == RoyalTombQuest.Stage.THRONE
		and quest.opened_count() == 3 and not quest.record_victory(), "a retry returns to the seal with every tomb kept")
	check(quest.record_awakening() and quest.record_victory() and quest.is_complete() and not quest.record_retry(),
		"the victory ends the quest for good")
	var twin_a := RoyalTombQuest.new(77)
	var twin_b := RoyalTombQuest.new(77)
	var other := RoyalTombQuest.new(78)
	twin_a.tick(0.0, 0.1, 1, false)
	twin_b.tick(0.0, 0.1, 1, false)
	other.tick(0.0, 0.1, 1, false)
	check(twin_a.timer.rng_state() == twin_b.timer.rng_state() and twin_a.timer.rng_state() != other.timer.rng_state(),
		"seeded streams: the same seed reproduces, another seed differs")


# -------------------------------------------------------------- isolation --

func _test_isolation() -> void:
	begin("isolation")
	lease(0)
	var arena: Node = await new_arena(&"necropolis", 0)
	isolate(arena)
	var king := king_of(arena)
	check(king != null and arena.encounters.has(king) and bool(king.is_in_bound_area()),
		"Endless binds the royal tombs in the Necropolis area")
	arena.elapsed_time = 400.0
	arena.advance_frame(0.1)
	var quest := quest_of(king)
	check(quest != null and quest.timer == null and quest.revealed == RoyalTombQuest.NONE and king.call("insight_objective") == null,
		"negative: without Insight nothing is ever sighted")
	check(not character_text(arena).contains("Insight") and not character_text(arena).contains("Dune Sight"),
		"negative: no Insight line without Insight")
	check((arena.encounter_context.spacing as EncounterSpacing).holder() != OWNER and not bool(king.call("is_site_visible", 0)),
		"negative: a dormant quest never claims the shared spacing")
	paused = false
	lease(3)
	for mode in [1, 2]:
		var timed: Node = await new_arena(&"necropolis", mode)
		check(king_of(timed) == null and not bool(timed.bosses.optional_events_enabled)
			and not bool(timed.world_insight_encounters) and not character_text(timed).contains("Insight"),
			"mode %d: no royal tomb, no optional summon and no Insight line" % mode)
	var desert: Node = await new_arena(&"desert_dunes", 0)
	var saint: BossDefinition = desert.bosses.optional_boss
	check(king_of(desert) == null and saint != null and saint.id == &"thirsting_saint", "the Desert keeps the Saint, no royal tomb")
	check(StringName(desert.optional_boss.level_source) == &"saint_chest" and bool(desert.optional_boss.reports_milestone)
		and character_text(desert).contains("Dune Sight: 3 / 3"), "the Desert's reward profile and Dune Sight line are unchanged")
	await to_title()


# --------------------------------------------------------------- campaign --

func _test_campaign() -> void:
	# ONE earned Necropolis run walks the whole quest: progression, gates,
	# the awakening with its retries, the real fight and the reward.
	lease(3)
	var arena: Node = await new_arena(&"necropolis", 0)
	isolate(arena)
	var king := king_of(arena)
	if king == null:
		begin("progression")
		check(false, "the royal tombs are bound")
		await to_title()
		return
	_test_progression(arena, king)
	await _test_gates(arena, king)
	var boss := _test_awaken(arena, king)
	if boss == null:
		begin("fight")
		check(false, "the King rose for the fight")
		paused = false
		await to_title()
		return
	_test_fight(arena, boss)
	_test_reward(arena, king, boss)
	paused = false
	await to_title()


func _test_progression(arena: Node, king: Node) -> void:
	begin("progression")
	var quest := quest_of(king)
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	check(int(arena.run_state.insight.get_rank()) == 3 and bool(arena.world_insight_encounters), "Insight 3 is bound for this run")
	var text := character_text(arena)
	check(text.contains("Insight rank: 3/3") and text.contains("Royal tombs opened: 0/3") and not text.contains("Dune Sight"),
		"the HUD shows the plain Insight rank and the quest line")
	var regions := {}
	for index in range(RoyalTombQuest.TOMB_COUNT):
		var revealed := sight(arena, king, 3)
		var point: Vector3 = king.call("current_point")
		var tomb := quest.revealed
		check(revealed and tomb >= 0 and tomb < RoyalTombQuest.TOMB_COUNT and not quest.is_opened(tomb)
			and region_of(point) == tomb, "sighting %d: an unopened tomb at its own place (%s)" % [index + 1, point])
		regions[region_of(point)] = true
		check(open_floor(arena, point, 2.0) and flat(point, arena.player.global_position) >= 9.0
			and spacing.holder() == OWNER and (arena.call("_reserved_points") as Array).has(point),
			"sighting %d: open floor, away from the player, holds the spacing and reserves its space" % [index + 1])
		check(bool(king.call("is_beam_visible", tomb)) and String(arena.hud.get_status_text(OWNER)).contains("Royal tomb")
			and String(arena.hud.get_toast_text()).contains("royal tomb"), "sighting %d: beam, status line and toast" % [index + 1])
		if index == 0:
			check(arena.hud.get("site_locator") != null, "an edge arrow guides towards the tomb")
			check(not bool(king.call("try_interaction")) and quest.opened_count() == 0, "negative: out of reach nothing opens")
			var tomb_prompt: Node3D = king.call("get_prompt", tomb)
			approach(arena, point)
			arena.advance_frame(0.05)
			check(tomb_prompt != null and tomb_prompt.visible and String(king.call("get_hint_text", tomb)).contains("Royal Tomb"),
				"in reach: the name, next step and the prompt show")
		var released_at := float(arena.elapsed_time)
		check(open_revealed(arena, king) and quest.opened_count() == index + 1 and quest.is_opened(tomb)
			and spacing.holder() == &"" and is_equal_approx(spacing.free_at(), released_at + 45.0),
			"tomb %d opened in person; the spacing is released with its 45 s gap" % [index + 1])
		check(not bool(king.call("try_interaction")) and quest.opened_count() == index + 1
			and bool(king.call("is_site_visible", tomb)) and not bool(king.call("is_beam_visible", tomb)),
			"negative: a second press counts nothing; the opened seal stays without beam")
		if index == 0:
			# No rapid chain at Insight 3; the shared gap frees other events first.
			arena.elapsed_time = released_at + 60.0
			park(arena)
			arena.advance_frame(0.05)
			check(quest.revealed == RoyalTombQuest.NONE and quest.spacing_left(float(arena.elapsed_time)) > 0.0
				and spacing.is_free_for(&"cursed_sarcophagus", float(arena.elapsed_time)),
				"60 s later: other events may appear, the next tomb may not (minimum spacing)")
			# An ignored sighting fades, keeps progress and frees the spacing.
			check(sight(arena, king, 3), "fixture: the second sighting")
			king.set("site_left", 0.01)
			arena.advance_frame(0.05)
			check(quest.revealed == RoyalTombQuest.NONE and quest.opened_count() == 1 and int(quest.fades) == 1
				and spacing.holder() == &"" and String(arena.hud.get_status_text(OWNER)).is_empty()
				and String(arena.hud.get_toast_text()).contains("fades"), "an ignored tomb fades: progress kept, spacing freed")
	check(regions.size() == 3, "the three tombs lie on the west loop, the east loop and the central yard")
	check(quest.stage == RoyalTombQuest.Stage.THRONE and character_text(arena).contains("Awaken the Forgotten King"),
		"three unique tombs: the quest line points to the awakening")
	# Menus and repeated presses keep the real area playable.
	arena.call("toggle_pause")
	check(int(arena.flow_state) == FLOW_PAUSED and not bool(king.call("try_interaction")), "negative: nothing is used while paused")
	arena.call("toggle_pause")
	paused = true
	check(int(arena.flow_state) == FLOW_PLAYING and arena.areas.get_current_id() == &"necropolis", "the area stays playable")


func _test_gates(arena: Node, king: Node) -> void:
	begin("gates")
	var quest := quest_of(king)
	var spacing: EncounterSpacing = arena.encounter_context.spacing
	# A live, event-protected elite holds the pending seal.
	park(arena)
	var walker: EnemyDefinition = load(WALKER)
	var elite: Node3D = arena.director.spawn_definition(walker, {"elite": true,
		"setup": func(node: Node3D) -> void: node.set("is_event_protected", true)}, Vector3(-29.0, 0.05, 30.0))
	arena.elapsed_time = quest.anchor + 141.0
	arena.advance_frame(0.6)
	# A blocked tick never rolls or accepts: nothing is consumed or lost.
	check(elite != null and quest.revealed == RoyalTombQuest.NONE and StringName(king.get("last_block")) == &"elite"
		and not quest.is_pending(), "a live guardian elite holds the sighting past its guarantee")
	if elite != null:
		elite.get_parent().remove_child(elite)
		elite.queue_free()
	# Another site holds the spacing.
	spacing.claim(&"probe_site", float(arena.elapsed_time))
	arena.advance_frame(0.6)
	check(quest.revealed == RoyalTombQuest.NONE and StringName(king.get("last_block")) == &"spacing",
		"another site's spacing holds it")
	spacing.release(&"probe_site", float(arena.elapsed_time))
	arena.advance_frame(0.05)
	check(StringName(king.get("last_block")) == &"spacing", "and so does the gap after that site")
	arena.elapsed_time = spacing.free_at() + 0.1
	# A boss due soon holds it.
	arena.bosses.schedule.next_event_time = float(arena.elapsed_time) + 30.0
	arena.advance_frame(0.05)
	check(quest.revealed == RoyalTombQuest.NONE and StringName(king.get("last_block")) == &"boss_due", "a boss due soon holds it")
	# A boss event, then its relief, hold it.
	arena.bosses.schedule.next_event_time = FAR
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	arena.advance_frame(0.05)
	check(bool(arena.bosses.is_event_active()) and StringName(king.get("last_block")) == &"boss"
		and quest.revealed == RoyalTombQuest.NONE, "a boss event holds it")
	arena.bosses.advance(10.0, arena.elapsed_time)
	var regular: Node3D = arena.bosses.get_boss()
	check(regular != null and regular.definition.id == &"gravekeeper", "fixture: the regular Gravekeeper rose")
	if regular != null:
		regular.set_physics_process(false)
		for index in range(16):
			if bool(regular.call("can_take_damage")):
				break
			regular.call("_physics_process", 0.5)
		regular.call("take_hit", float(regular.get("health")) + 1.0)
	for index in range(40):
		if not bool(arena.bosses.is_event_active()) and not bool(arena.bosses.is_boss_alive()):
			break
		arena.advance_frame(0.1)
	arena.bosses.schedule.next_event_time = FAR
	arena.advance_frame(0.05)
	check(not bool(arena.bosses.is_boss_alive()) and StringName(king.get("last_block")) == &"boss_relief"
		and quest.revealed == RoyalTombQuest.NONE, "the relief after the boss holds it")
	arena.elapsed_time = float(arena.elapsed_time) + 21.0
	# The pause never ticks.
	arena.call("toggle_pause")
	arena.advance_frame(0.5)
	check(quest.revealed == RoyalTombQuest.NONE, "the pause never places it")
	arena.call("toggle_pause")
	paused = true
	park(arena)
	arena.advance_frame(0.05)
	check(quest.revealed == THRONE and spacing.holder() == OWNER, "once everything clears the pending seal appears")
	check(String(arena.hud.get_toast_text()).contains("seal") and bool(king.call("is_beam_visible", THRONE)),
		"the seal is announced and lit")


func _test_awaken(arena: Node, king: Node) -> Node3D:
	begin("awaken")
	var quest := quest_of(king)
	var bosses: Node3D = arena.bosses
	var point: Vector3 = king.call("current_point")
	var seal_spot := false
	for spot: Vector2 in [Vector2(0, -20), Vector2(0, -12), Vector2(0, -4), Vector2(0, 6)]:
		seal_spot = seal_spot or Vector2(point.x, point.z).is_equal_approx(spot)
	check(seal_spot and open_floor(arena, point, 2.0), "the seal rises in the central yard on open floor (%s)" % point)
	approach(arena, point)
	check(bool(king.call("try_interaction")) and quest.stage == RoyalTombQuest.Stage.THRONE
		and not bool(bosses.is_event_active()) and String(arena.hud.get_toast_text()).contains("Press again"),
		"the first press only arms the awakening (deliberate)")
	arena.advance_frame(0.05)
	var seal_prompt: Node3D = king.call("get_prompt", THRONE)
	check(seal_lit(king) and cracked_tombs_shown(king) and seal_prompt != null and seal_prompt.visible
		and String(king.call("get_hint_text", THRONE)).contains("Press again"),
		"before the fight: the lit, armed seal with its prompt and the three cracked tombs stand")
	bosses.schedule.next_event_time = float(arena.elapsed_time) + 30.0
	check(not bool(king.call("try_interaction")) and quest.stage == RoyalTombQuest.Stage.THRONE
		and not bool(bosses.is_event_active()) and String(arena.hud.get_toast_text()).contains("boss"),
		"negative: a boss due soon refuses the awakening")
	bosses.schedule.next_event_time = FAR
	# A blocked spawn: the director gives up, the seal returns.
	var cap: int = arena.director.max_enemies
	arena.director.max_enemies = 0
	check(bool(king.call("try_interaction")) == true and not bool(bosses.is_event_active()),
		"fixture: the confirm window was reset by the refusal (arming again)")
	check(bool(king.call("try_interaction")) and quest.stage == RoyalTombQuest.Stage.FIGHT and bool(bosses.is_optional_event_active()),
		"the second press begins the optional event")
	# The banner is the King's own key; the HUD formats it (English here).
	var banner_key := String(bosses.get_hud_state(arena.elapsed_time).get("optional_banner", ""))
	check(banner_key == "king.boss_rises_from_his_tomb" and LocText.is_key(banner_key)
		and LocText.source(banner_key).contains("RISES FROM HIS TOMB")
		and LocText.tr_format(banner_key, {"boss": "THE FORGOTTEN KING", "seconds": 3}).contains("RISES FROM HIS TOMB"),
		"the arrival banner is the King's own")
	arena.advance_frame(0.05)
	check(quest.stage == RoyalTombQuest.Stage.FIGHT and quest_props_hidden(king),
		"the arrival: the seal and every cracked tomb are hidden (nothing covers the safe path)")
	for index in range(4):
		bosses.advance(4.0, arena.elapsed_time)
	arena.advance_frame(0.05)
	check(int(bosses.optional_aborts) == 1 and quest.stage == RoyalTombQuest.Stage.THRONE and quest.revealed == THRONE
		and quest.opened_count() == 3 and count_prefix(arena, "necropolis.") == 0,
		"a spawn the director cannot place: back at the seal, progress kept, nothing paid")
	check(int(bosses.optional_status) == OPT_DORMANT and String(arena.hud.get_toast_text()).contains("did not rise")
		and bool(king.call("is_beam_visible", THRONE)), "the director is re-armed and the seal is lit again")
	check(seal_lit(king) and cracked_tombs_shown(king), "the retry restores the lit seal and the three cracked tombs")
	arena.director.max_enemies = cap
	# A removed King (no kill) returns the seal as well.
	check(awaken(arena, king), "the second awakening begins")
	var first: Node3D = raise_king(arena)
	check(first != null and first.definition.id == &"forgotten_king" and int(bosses.optional_status) == OPT_ACTIVE
		and ga.get_current_music_cue() == &"gravekeeper", "THE FORGOTTEN KING rises with the Gravekeeper theme")
	check(quest_props_hidden(king), "while the King fights, the seal and the cracked tombs stay hidden")
	arena.combat.clear_transient_actors(null)
	arena.advance_frame(0.05)
	check(int(bosses.optional_losses) == 1 and quest.stage == RoyalTombQuest.Stage.THRONE and quest.revealed == THRONE
		and count_prefix(arena, "necropolis.") == 0, "a removed King pays nothing and returns the seal")
	check(seal_lit(king) and cracked_tombs_shown(king), "the lost fight shows the lit seal and the cracked tombs again")
	arena.advance_frame(0.05)
	check(ga.get_current_music_cue() == &"necropolis", "the area music returns after the lost fight")
	check(awaken(arena, king), "the third awakening begins")
	var boss: Node3D = raise_king(arena)
	check(boss != null and boss != first and _keyed(String(bosses.get_event_display_name()), "king.forgotten_king_caps", "THE FORGOTTEN KING")
		and not bool(bosses.is_hunter_boss(boss)), "the King rises again (never the hunter)")
	check(quest_props_hidden(king), "the retried fight hides the seal and the cracked tombs again")
	return boss


func _test_fight(arena: Node, boss: Node3D) -> void:
	begin("fight")
	ready_boss(arena, boss, at(arena, 0.0, -6.0))
	var binding: Object = boss.get("visual_binding")
	var model: Node3D = binding.get("model") if binding != null else null
	check(model != null and model.name == "ForgottenKing" and absf(absf(model.rotation.y) - PI) < 0.01
		and is_equal_approx(model.scale.x, 1.0), "the supplied +Z model is turned by yaw 180 at scale 1")
	var west: Node3D = model.get_node_or_null("WestArmPivot") if model != null else null
	var crown: Node3D = model.get_node_or_null("CrownPivot") if model != null else null
	check(west != null and crown != null and model.get_node_or_null("EastArmPivot") != null
		and west.get_node_or_null("WestJudgeFlame") != null and crown.get_node_or_null("Ray3") != null
		and model.get_node_or_null("WestHand") == null, "the arms and the crown are grouped under their pivots")
	boss.call("_physics_process", 0.1)
	check(model != null and model.position.y > 0.25, "it floats above the ground")
	var heading := Vector3(1.0, 0.0, 1.0).normalized()
	boss.call("_face", heading)
	var forward := model.global_transform.basis.z if model != null else Vector3.ZERO
	forward.y = 0.0
	check(forward.length() > 0.5 and forward.normalized().dot(heading) > 0.99, "the model's +Z front faces its heading")
	check((boss.call("owned_hazard_ids") as Array) == [JUDGEMENT_ID, SEAL_ID] and not bool(boss.call("pixel_identity_ok"))
		and not bool(boss.call("escalation_identity_ok")), "it declares its two hazard ids; no Abomination identity")
	# ROYAL JUDGEMENT
	reset_boss(arena, boss)
	boss.global_position = Vector3(0.0, boss.global_position.y, -6.0)
	var near := at(arena, 0.0, -2.0)
	arena.player.global_position = near
	check(windup(arena, boss, JUDGEMENT), "the judgement windup starts")
	var bands := shapes_of(arena, JUDGEMENT_ID)
	var data: Dictionary = boss.call("king_snapshot")
	var earliest := INF
	var latest := -INF
	var arcs := true
	for band in bands:
		earliest = minf(earliest, band.extra_warning)
		latest = maxf(latest, band.extra_warning)
		arcs = arcs and band.kind == HazardShape.Kind.ARC and band.sight_check
	check(bands.size() == 4 and arcs and is_equal_approx(earliest, 0.0) and latest > 0.5,
		"four staged, sight-checked ARC bands expand from the King")
	var wedge_angle: float = data.wedge_angle
	var center := at(arena, 0.0, -6.0)
	var safe := center + Vector3(cos(wedge_angle), 0.0, sin(wedge_angle)) * 4.5
	check(not inside_any(bands, safe) and open_floor(arena, safe, 0.5) and bool(boss.call("is_point_in_safe_wedge", safe))
		and float(data.wedge_degrees) >= 55.0 and bool(boss.call("is_safe_marker_visible")),
		"one bright safe wedge on open floor is left out of every band")
	check(int(boss.get("wedges_on_bearing")) > 0 or inside_any(bands, near), "standing still on the bearing is inside a band")
	check(damage_at(arena, near) == 0.0, "WARNING never hurts")
	arena.hazards.advance(1.7)
	check(damage_at(arena, near) > 0.0, "ACTIVE: the expanding band hurts")
	check(damage_at(arena, safe) == 0.0, "negative: the safe wedge never hurts")
	shield(arena)
	# Windup (1.3 s) into ATTACK; the body holds until its bands resolved.
	step(boss, 1.5)
	check(int(boss.get("state")) == S_ATTACK and bool(boss.call("own_pieces_unresolved")), "planted while its bands still run")
	arena.hazards.advance(1.5)
	step(boss, 1.2)
	check(int(boss.get("state")) == S_RECOVERY
		and _keyed(String(boss.call("get_phase_text")), "king.king_falters_strike_now", "THE KING FALTERS - strike now"),
		"a clear RECOVERY window follows")
	step(boss, 1.0)
	check((boss.call("attack_fx_nodes") as Array).is_empty() and not bool(arena.hazards.has_unresolved_kind(JUDGEMENT_ID)),
		"the judgement leaves no wave, marker or piece behind")
	# GOLDEN SEALS
	reset_boss(arena, boss)
	boss.global_position = Vector3(0.0, boss.global_position.y, -6.0)
	var target := at(arena, 0.0, 2.0)
	arena.player.global_position = target
	check(windup(arena, boss, SEALS) and int(boss.get("planned_kind")) == SEALS, "the seals windup starts")
	var lanes := shapes_of(arena, SEAL_ID)
	data = boss.call("king_snapshot")
	var corridor_angle: float = data.corridor_angle
	var corridor := target + Vector3(cos(corridor_angle), 0.0, sin(corridor_angle)) * 3.0
	check(lanes.size() == 5 and lanes[0].kind == HazardShape.Kind.LANE and inside_any(lanes, target),
		"five converging lanes meet at the locked point")
	check(not inside_any(lanes, corridor) and open_floor(arena, corridor, 0.5), "one escape corridor on open floor stays free")
	check((boss.call("attack_fx_nodes") as Array).size() >= 6, "the golden seals and the corridor outline are shown")
	check(damage_at(arena, target) == 0.0, "WARNING never hurts")
	arena.hazards.advance(1.55)
	check(damage_at(arena, target) > 0.0, "ACTIVE: the seals slam the locked point")
	check(damage_at(arena, corridor) == 0.0, "negative: the corridor never hurts")
	shield(arena)
	check((boss.call("plan_seals", at(arena, -15.0, 0.0)) as Dictionary).is_empty(),
		"negative: a lock inside solid scenery has no open corridor (the King falls back)")
	# WRATH below half health.
	reset_boss(arena, boss)
	arena.hazards.clear_all()
	var speed_before := float((boss.call("king_snapshot") as Dictionary).approach_speed)
	boss.set("health", float(boss.get("max_health")) * 0.4)
	step(boss, 0.1)
	data = boss.call("king_snapshot")
	check(bool(data.enraged) and float(data.approach_speed) > speed_before
		and _keyed(String(boss.call("get_phase_text")), "king.kings_wrath_wider_judgement_more", "THE KING'S WRATH - wider judgement, more seals"),
		"below half health: the wrath")
	reset_boss(arena, boss)
	arena.player.global_position = near
	windup(arena, boss, JUDGEMENT)
	data = boss.call("king_snapshot")
	check(shapes_of(arena, JUDGEMENT_ID).size() == 5 and float(data.wedge_degrees) >= 55.0
		and float(data.wedge_degrees) < 75.0, "the wrathful judgement: one more band, a narrower (fair) wedge")
	reset_boss(arena, boss)
	arena.player.global_position = target
	windup(arena, boss, SEALS)
	check(shapes_of(arena, SEAL_ID).size() == 7, "the wrathful seals: seven lanes, still one corridor")
	reset_boss(arena, boss)
	shield(arena)


func _test_reward(arena: Node, king: Node, boss: Node3D) -> void:
	begin("reward")
	var bosses: Node3D = arena.bosses
	var quest := quest_of(king)
	var warnings: int = bosses.warnings_started
	var boss_kills: int = arena.boss_kills
	var profile: ProfileData = gp.get_profile()
	var optional_count := profile.get_counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES)
	# A regular slot falls due during the fight: it waits, never lost.
	bosses.schedule.next_event_time = float(arena.elapsed_time) - 1.0
	arena.advance_frame(0.05)
	check(int(bosses.warnings_started) == warnings and bool(bosses.schedule.is_due(arena.elapsed_time))
		and bool(bosses.is_optional_event_active()), "a regular slot due during the fight waits behind it")
	check(quest.stage == RoyalTombQuest.Stage.FIGHT and quest_props_hidden(king),
		"a PLAYING frame mid-fight keeps the seal and the cracked tombs hidden")
	boss.call("take_hit", float(boss.get("health")) + 1.0)
	check(int(bosses.optional_status) == OPT_VICTORY and quest.is_complete() and int(info(king).victories) == 1,
		"the genuine kill is the King's victory; the quest is complete")
	check(count_prefix(arena, CHEST_KEY) == 1 and int(arena.optional_boss.rewards_granted) == 1,
		"ONE reward chest is reserved under the completion id")
	var record: Dictionary = arena.reward_chests.model.get_record(chest_id(arena, CHEST_KEY))
	var reward: Dictionary = record.get("reward", {})
	check(int(reward.get("levels", 0)) == 1 and int(reward.get("cures", 0)) == 1
		and arena.reward_chests.model.provenance_of(chest_id(arena, CHEST_KEY))
		== [{"source": &"forgotten_king_chest", "insight": false, "count": 1}], "one bonus level + one Cure, the King's own source")
	check(milestone_keys(arena, String(ProgressMetrics.MILESTONE_OPTIONAL_BOSS)) == 0
		and gp.get_profile().get_counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == optional_count
		and not gp.get_profile().set_has(ProgressMetrics.OPTIONAL_BOSSES_DEFEATED, &"forgotten_king")
		and not gp.get_profile().set_has(ProgressMetrics.OPTIONAL_BOSSES_DEFEATED, &"thirsting_saint"),
		"no optional-boss milestone, no Saint progress")
	check(int(arena.boss_kills) == boss_kills, "no scheduled-boss progress")
	if is_instance_valid(boss):
		arena.call("on_enemy_defeated", boss)
	check(count_prefix(arena, CHEST_KEY) == 1 and int(arena.optional_boss.rewards_granted) == 1, "a replayed defeat adds nothing")
	arena.advance_frame(0.05)
	check(ga.get_current_music_cue() == &"necropolis", "the area music returns")
	arena.advance_frame(0.05)
	check(int(bosses.warnings_started) == warnings + 1 and not bool(bosses.is_optional_event_active()),
		"the waiting regular slot starts right after")
	check(not bool(king.call("is_site_visible", THRONE)) and String(arena.hud.get_status_text(OWNER)).is_empty()
		and (arena.encounter_context.spacing as EncounterSpacing).holder() != OWNER and king.call("insight_objective") == null,
		"the seal is gone, the spacing released, no quest line")
	var seal_node := site_root(king, THRONE)
	check(cracked_tombs_shown(king) and seal_node != null and not seal_node.is_visible_in_tree(),
		"after the victory the cracked tombs stand again; the finished seal never returns")
	var details: Dictionary = arena.get_result_details()
	check(String(details.get("optional_boss", "")) == "forgotten_king" and int(details.get("optional_bosses_defeated", 0)) == 1,
		"the result names the King")
	arena.call("finish_run", false, &"health")
	check(int(arena.flow_state) == FLOW_RESULT and bool(info(king).closed) and not bool(king.call("is_site_visible", 0)),
		"the death closes the quest and hides every tomb")


# ------------------------------------------------------------------ result --

func _test_result() -> void:
	begin("result")
	lease(3)
	var arena: Node = await new_arena(&"necropolis", 0)
	isolate(arena)
	var king := king_of(arena)
	check(king != null and reach_throne(arena, king, 3) and awaken(arena, king), "fixture: a second run reaches the fight")
	var boss: Node3D = raise_king(arena)
	check(boss != null, "the King rose")
	arena.call("finish_run", false, &"health")
	var quest := quest_of(king)
	check(int(arena.flow_state) == FLOW_RESULT and quest.is_complete() and not bool(info(king).retry_pending)
		and count_prefix(arena, "necropolis.") == 0, "a death mid-fight pays nothing and never retries")
	check(String(arena.hud.get_status_text(OWNER)).is_empty() and not bool(king.call("is_site_visible", THRONE))
		and (arena.encounter_context.spacing as EncounterSpacing).holder() != OWNER, "everything of the quest is cleared")
	# A Restart mid-quest starts a fresh, empty quest.
	var again: Node = await new_arena(&"necropolis", 0)
	isolate(again)
	var first_king := king_of(again)
	check(sight(again, first_king, 3) and open_revealed(again, first_king), "fixture: one tomb opened")
	var first_id := again.get_instance_id()
	paused = false
	again.call("toggle_pause")
	await frames(2)
	again.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	var fresh_king: Node = king_of(fresh) if fresh != null else null
	check(fresh != null and fresh.get_instance_id() != first_id and fresh_king != null
		and quest_of(fresh_king).opened_count() == 0 and quest_of(fresh_king).revealed == RoyalTombQuest.NONE
		and not bool(fresh_king.call("is_site_visible", 0)), "Restart: a new arena with an empty quest")
	await to_title()


# ----------------------------------------------------------------- strings --

func _test_strings() -> void:
	begin("strings")
	for locale: String in ["en", "de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		var missing: Array[String] = []
		for text: String in NEW_TEXTS:
			if translation == null or String(translation.get_message(text)).is_empty():
				missing.append(text)
		check(missing.is_empty(), "%s has every new text (missing: %s)" % [locale, missing])
