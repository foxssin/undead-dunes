extends SceneTree

# ---------------------------------------------------------------------------
# REWARD PRESENTATION - GAMEPLAY: the REAL composed Arena, real input events
# (E key, controller A) dispatched to real reserved chests, the real REVEAL
# flow state, the real resume policy and the real cue pool.
#
#   transaction  E opens -> REVEAL entered BEFORE the payout effects; the
#                payout (level + Cure) is applied exactly once; no HUD toast /
#                claim chime duplicate; the held E neither skips nor
#                continues; echoes ignored; a fresh press after release
#                SKIPS (visual only), the next fresh press after the re-arm
#                CONTINUES ("Continue to upgrade") -> UPGRADE -> PLAYING;
#                nothing is paid again at any step
#   pad          the same with controller A (ui_accept on the focused button)
#   variants     heal + level (MUTATION does NOT open inside the chest
#                transaction; after Continue: MUTATION, then UPGRADE), full
#                pouch (Cure left nearby, never "stored"), second slot + level
#                + Cure (2/2), blessing gained / replaced / refreshed, merged
#                remainder (open-again hint, second opening pays the rest),
#                boss context
#   exclusion    a queued notice never overlays UPGRADE, MUTATION, PAUSED or
#                RESULT; it opens at the next safe boundary (frame start /
#                resume policy); a chest summary precedes waiting notices;
#                the call sites of the boundary are exactly the three safe ones
#   freeze       run clock, infection countdown, hazards and spawns frozen
#                during REVEAL while the reveal timeline advances only while
#                it owns the flow
#   escape       Escape skips while revealing, is ignored afterwards; the
#                pause overlay never opens over the reveal
#   disconnect   losing the active controller during REVEAL pauses through
#                the existing Arena policy the moment play resumes
#   secured      Timed Survival finale chest: REVEAL from SECURED, resume
#                ONLY to SECURED, a notice offered inside the finale frame
#                waits until the frame closed, auto-finish still happens
#   lifecycle    RESULT discards run summaries and hands notices to the
#                banner; Title/Restart unregister the presenter, release
#                notices, leave no pause, view or old cue in the next run
#   audio        one open + one reveal chime + bounded card ticks per chest,
#                one stinger per notice, Skip never replays a missed cue, no
#                legacy claim chime alongside the reveal
#
# All four persistence leases come first; every progress lease uses a
# MemoryProfileStore. Autoloads and autoload-dependent classes are reached at
# runtime (duck typing). Notices are built by the real RewardNoticeModel from
# the shipped catalog and offered through the real presenter callable; the
# GameProgress grant path itself is covered by reward_presentation_unlocks.gd.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/reward_presentation_gameplay.gd
# Prints "SECTION <name> checks=N" and "REWARD PRESENTATION GAMEPLAY checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/reward_reveal_fixture.gd")
const Notices := preload("res://scripts/rewards/reward_notice_model.gd")
const Model := preload("res://scripts/rewards/reward_presentation_model.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const FLOW_REVEAL := 11
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const PAD := 4
const SECTION_MINIMUMS := {
	"transaction": 34, "pad": 10, "variants": 31, "exclusion": 24, "freeze": 9, "escape": 7, "disconnect": 5,
	"secured": 13, "lifecycle": 16, "audio": 12,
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
var original_accumulated_input := true


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func wait_real(seconds: float) -> void:
	# Real time, also while the tree is paused (the arming gate is real time).
	await create_timer(seconds, true, false, true).timeout


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	await _test_transaction()
	await _test_pad()
	await _test_variants()
	await _test_exclusion()
	await _test_freeze()
	await _test_escape()
	await _test_disconnect()
	await _test_secured()
	await _test_lifecycle()
	await _test_audio()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await wait_real(0.3)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("REWARD PRESENTATION GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(notifications: bool) -> void:
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store, "notifications": notifications})


func new_arena(mode: int = MODE_ENDLESS, character: int = 0) -> Node:
	paused = false
	session.selected_mode = mode
	session.selected_character = character
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 0.0
	root.gui_release_focus()
	return arena


func force_chest(arena: Node, offset: Vector3, reward: Dictionary, key: String, source: StringName = &"test") -> int:
	# A READY chest through the real ledger and node builder (the placement
	# search itself is covered by tests/regression/reward_chests.gd).
	var chests: Node = arena.reward_chests
	var point: Vector3 = arena.player.global_position + offset
	var id: int = chests.model.reserve(key, source, arena.get_area_id(), point, reward)
	if id > 0 and chests.model.mark_placed(id, point):
		chests._build_node(id, point)
	return id


func ledger(arena: Node) -> Dictionary:
	var rs: Variant = arena.run_state
	return {"level": int(rs.level), "pending": int(rs.pending_level_ups), "cures": int(rs.cures),
		"capacity": int(rs.get_capacity()), "total_xp": int(rs.total_xp), "infected": bool(rs.is_infected()),
		"payouts": int(arena.reward_chests.model.payout_count), "opened": int(arena.reward_chests.model.opened_count),
		"opens": int(arena.reward_chests.opens), "pickups": (arena.cures.live_pickups() as Array).size(),
		"blessing": StringName(arena.oasis.blessings.get_active_id())}


func state_of(arena: Node, id: int) -> int:
	var record: Dictionary = arena.reward_chests.model.get_record(id)
	return int(record.state) if not record.is_empty() else -1


func key_event(physical: int, pressed: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	event.echo = echo
	Input.parse_input_event(event)


func pad_event(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button as JoyButton
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func tap_pad(button: int) -> void:
	pad_event(button, true)
	await frames(2)
	pad_event(button, false)
	await frames(2)


func resolve_modals(arena: Node) -> void:
	for attempt in range(60):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			return
		if state == FLOW_REVEAL:
			Fixture.settle(arena)
		elif state == FLOW_UPGRADE and not (arena.level_ups.current_offer as Array).is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
		await frames(2)


func notice_for(grants: Dictionary, ultimates: Array = []) -> Dictionary:
	var catalog: ProgressionCatalog = gp.get_catalog()
	var built: Dictionary = Notices.build(grants, ultimates, catalog)
	var notice: Dictionary = (built.notices as Array)[0]
	notice["store_token"] = int(gp.get("_store_token"))
	return notice


func world_notice() -> Dictionary:
	return notice_for({"achievements": [&"hunter_becomes_hunted"], "unlocks": [&"starting_map.necropolis"]})


func ultimate_notice(id: StringName) -> Dictionary:
	return notice_for({}, [id])


func card_controls_ignore_input(reveal: Object) -> bool:
	var view: Object = reveal.get("view")
	var ok := true
	for card: Variant in view.call("visible_cards"):
		var control := card as Control
		ok = ok and control.focus_mode == Control.FOCUS_NONE and control.mouse_filter == Control.MOUSE_FILTER_IGNORE
		var slot: Control = control.get("icon_slot")
		ok = ok and slot.focus_mode == Control.FOCUS_NONE and slot.mouse_filter == Control.MOUSE_FILTER_IGNORE
	var hero: Control = view.get("hero")
	ok = ok and hero.focus_mode == Control.FOCUS_NONE and hero.mouse_filter == Control.MOUSE_FILTER_IGNORE
	ok = ok and (hero.get("art") as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE
	return ok


# ------------------------------------------------------------ transaction --

func _test_transaction() -> void:
	begin("transaction")
	lease(false)
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	var view: Object = reveal.get("view")
	var chests: Node = arena.reward_chests
	check(reveal != null and arena._modals.has(reveal) and int(reveal.modal_state) == FLOW_REVEAL, "the REVEAL modal is registered")
	check(chests.begin_presentation.is_valid() and chests.opened.get_connections().size() == 1, "the chest is wired to the reveal once")
	var id := force_chest(arena, Vector3(1.5, 0.0, 0.0), {"levels": 1, "cures": 1, "cure_source": &"boss"}, "rp:e")
	await frames(2)
	var before := ledger(arena)
	var toast_before: String = arena.hud.get_toast_text()
	key_event(KEY_E, true)
	await frames(2)
	var after := ledger(arena)
	check(int(arena.flow_state) == FLOW_REVEAL, "a real E press entered REVEAL")
	check(state_of(arena, id) == RewardChestModel.State.OPENED and after.payouts == before.payouts + 1, "ONE payout taken from the ledger")
	check(after.level == before.level + 1 and after.pending == before.pending + 1, "exactly one bonus level, queued")
	check(after.cures == before.cures + 1, "exactly one Cure, stored")
	check(int(chests.presented_openings) == 1 and int(reveal.chest_reservations) == 1, "the outcome went to the reveal")
	check(arena.hud.get_toast_text() == toast_before, "no HUD toast duplicates the reveal")
	await frames(2)
	check(paused and bool(view.visible) and bool(reveal.is_revealing()), "the deferred open paused the tree and shows the reveal")
	check(String(reveal.current.get("kind", "")) == "chest", "the chest summary is on screen")
	var text: String = view.call("rendered_text")
	check(text.contains("REWARD CHEST") and text.contains("RELIC UNCOVERED"), "eyebrow and title")
	check(text.contains("+1 Level") and text.contains("Cure stored (1/1)"), "the ACTUAL outcome cards")
	check(not text.contains("Second Cure slot") and not text.contains("More rewards remain"), "nothing that was not paid")
	check(String(view.continue_button.text) == "Skip", "while revealing the action is Skip")
	check(bool(view.call("is_waiting_for_release")), "the held E is waiting for its release")
	check(root.gui_get_focus_owner() == view.continue_button, "the one Continue/Skip button has the focus")
	check(card_controls_ignore_input(reveal), "cards and art slots never take focus or the mouse")
	var hero: Object = view.get("hero")
	check(not bool(hero.call("has_artwork")) and hero.call("get_texture") == null, "the hero slot is EMPTY (no assigned art)")
	check((hero as Control).custom_minimum_size.x > 90.0, "the hero slot keeps its reserved size while empty")
	# Echo and held presses.
	key_event(KEY_E, true, true)
	await frames(1)
	check(bool(reveal.is_revealing()) and int(view.echo_refusals) >= 1, "an echo of the held E is ignored")
	check(ledger(arena) == after, "held/echo input pays nothing")
	key_event(KEY_E, false)
	await frames(2)
	check(not bool(view.call("is_waiting_for_release")), "released")
	await wait_real(0.36)
	await tap_key(KEY_E)
	check(not bool(reveal.is_revealing()) and int(reveal.skips) == 1 and int(arena.flow_state) == FLOW_REVEAL,
		"a fresh press SKIPS the visual reveal only")
	check(String(view.continue_button.text) == "Continue to upgrade", "a queued level-up is truly next")
	check(ledger(arena) == after, "Skip pays nothing")
	var rejected_before: int = view.rejected_unarmed
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_REVEAL and int(view.rejected_unarmed) > rejected_before,
		"the press right after Skip is refused by the re-arm gate (no double action)")
	await wait_real(0.3)
	await tap_key(KEY_E)
	await frames(2)
	check(int(reveal.continues) == 1 and int(arena.flow_state) == FLOW_UPGRADE, "Continue -> the queued upgrade choice")
	check(not bool(view.visible), "the reveal is hidden")
	check(ledger(arena) == after, "Continue pays nothing")
	check(not chests.try_open(), "nothing can be opened behind the upgrade modal")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING and int(arena.run_state.pending_level_ups) == 0, "back to PLAYING")
	var settled := ledger(arena)
	check(settled.level == after.level and settled.cures == after.cures and settled.payouts == after.payouts,
		"the whole presentation paid exactly once")
	check(not chests.try_open() and int(chests.model.payout_count) == after.payouts, "the opened chest never pays again")
	check(not paused, "the tree runs again")
	check(int(reveal.chests_presented) == 1 and String(reveal.last_text).contains("Cure stored (1/1)"), "diagnostics")


# -------------------------------------------------------------------- pad --

func _test_pad() -> void:
	begin("pad")
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	var view: Object = reveal.get("view")
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"cures": 1, "cure_source": &"boss"}, "rp:pad")
	await frames(2)
	var before := ledger(arena)
	# A synthetic, unconnected joypad dispatches GUI events but has no hardware
	# button state. Keep its held action explicit for the release-gate check.
	Input.action_press(&"ui_accept")
	pad_event(JOY_BUTTON_A, true)
	await frames(3)
	check(int(arena.flow_state) == FLOW_REVEAL and ledger(arena).payouts == before.payouts + 1, "controller A opened and paid once")
	check(bool(gi.uses_pad_prompts()), "controller prompts are live")
	check(bool(view.call("is_waiting_for_release")), "the held A neither skips nor continues")
	reveal.set_process(false)
	await wait_real(0.36)
	await tap_key(KEY_ENTER)
	check(int(reveal.skips) == 0 and int(reveal.continues) == 0, "even a fresh confirm cannot bypass the held-pad release gate")
	check(ledger(arena).payouts == before.payouts + 1, "held input across the arming delay cannot repeat payout")
	var entries: Array = view.prompt_bar.entries
	check(not entries.is_empty() and StringName((entries[0] as Array)[0]) == &"menu_confirm", "the live confirm glyph prompt")
	pad_event(JOY_BUTTON_A, false)
	Input.action_release(&"ui_accept")
	reveal.set_process(true)
	await frames(2)
	await wait_real(0.36)
	await tap_pad(JOY_BUTTON_A)
	check(not bool(reveal.is_revealing()) and int(reveal.skips) == 1, "a fresh A on the focused button skips")
	check(String(view.continue_button.text) == "Continue", "no level queued: plain Continue")
	await wait_real(0.3)
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and int(reveal.continues) == 1, "A continues back to PLAYING")
	var after := ledger(arena)
	check(after.cures == before.cures + 1 and after.payouts == before.payouts + 1, "one Cure, one payout")
	check(not arena.reward_chests.try_open(), "nothing reopens")
	await tap_key(KEY_LEFT)
	check(not bool(gi.uses_pad_prompts()), "a key press returns to keyboard prompts")


# --------------------------------------------------------------- variants --

func _open_and_text(arena: Node) -> String:
	# The production opening path (try_open = Interact), then the summary.
	root.gui_release_focus()
	if not arena.reward_chests.try_open():
		return ""
	var reveal: Object = arena.reward_reveal
	if not Fixture.is_revealing(arena):
		return ""
	reveal.call("open_modal")
	return String(reveal.get("last_text"))


func _test_variants() -> void:
	begin("variants")
	# Heal + level: the independently reproduced mutation race.
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	arena.run_state.cures = 0
	check(arena.run_state.register_hit() == RunState.HIT_INFECTED, "the player is infected")
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"levels": 1, "cures": 1, "cure_source": &"boss"}, "rp:heal")
	var before := ledger(arena)
	var text := _open_and_text(arena)
	check(int(arena.flow_state) == FLOW_REVEAL, "the heal did NOT open MUTATION inside the chest transaction")
	check(bool(arena.mutation.has_pending_choice()), "the mutation choice is pending, not lost")
	check(not bool(arena.run_state.is_infected()) and int(arena.run_state.level) == before.level + 1, "healed and levelled once")
	check(text.contains("The Cure cleansed your infection") and text.contains("+1 Level"), "the summary shows the heal and the level")
	check(reveal.call("skip_reveal") and String(reveal.view.continue_button.text) == "Continue", "mutation next: plain Continue")
	check(reveal.call("resolve_current") and int(arena.flow_state) == FLOW_MUTATION, "after Continue: the MUTATION choice first")
	arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)
	check(int(arena.flow_state) == FLOW_UPGRADE and int(arena.run_state.pending_level_ups) == 1, "then the chest's level-up")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING and int(arena.reward_chests.model.payout_count) == before.payouts + 1,
		"PLAYING, one payout")
	# Full pouch.
	arena.reward_chests.advance(1.0)
	arena.run_state.cures = arena.run_state.get_capacity()
	force_chest(arena, Vector3(-1.5, 0.0, 0.0), {"cures": 1, "cure_source": &"boss"}, "rp:full")
	before = ledger(arena)
	text = _open_and_text(arena)
	check(text.contains("Cure pouch full (1/1) - the Cure was left on the ground") and not text.contains("stored"),
		"a full pouch: the Cure was left on the ground, never 'stored'")
	check(ledger(arena).pickups == before.pickups + 1 and ledger(arena).cures == before.cures, "exactly one ground pickup nearby")
	Fixture.settle(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "Continue -> PLAYING")
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): a LEGACY
	# slot + level + Cure spec on a full 1/1 pouch: the slot flag is dropped,
	# so the reveal shows the level and the ACTUAL full-pouch overflow only.
	arena.reward_chests.advance(1.0)
	force_chest(arena, Vector3(0.0, 0.0, 1.5), {"levels": 1, "cures": 1, "cure_slot": true, "cure_source": &"boss"}, "rp:slot")
	before = ledger(arena)
	text = _open_and_text(arena)
	check(not text.contains("Second Cure slot") and text.contains("Cure pouch full (1/1) - the Cure was left on the ground")
		and text.contains("+1 Level"), "no slot card: the level plus the actual full-pouch outcome")
	check(ledger(arena).capacity == 1 and ledger(arena).cures == 1 and ledger(arena).pickups == before.pickups + 1,
		"the real pouch stays 1/1; the Cure waits on the ground")
	Fixture.settle(arena)
	await resolve_modals(arena)
	# Blessings: gained, replaced, refreshed.
	var swift: BlessingDefinition = load("res://data/blessings/swift_sands.tres")
	var fury: BlessingDefinition = load("res://data/blessings/suns_fury.tres")
	var swift_name := LocText.translate(swift.display_name)
	arena.reward_chests.advance(1.0)
	force_chest(arena, Vector3(1.5, 0.0, 1.5), {"cures": 1, "cure_source": &"boss", "blessing": swift}, "rp:bless1")
	text = _open_and_text(arena)
	check(text.contains(swift_name) and text.contains("Blessing gained"), "blessing gained")
	check(ledger(arena).blessing == swift.id, "the run's one blessing slot holds it")
	Fixture.settle(arena)
	arena.reward_chests.advance(1.0)
	force_chest(arena, Vector3(-1.5, 0.0, 1.5), {"cures": 1, "cure_source": &"boss", "blessing": fury}, "rp:bless2")
	text = _open_and_text(arena)
	check(text.contains("Replaced " + swift_name), "a different blessing names the replaced one")
	Fixture.settle(arena)
	arena.reward_chests.advance(1.0)
	force_chest(arena, Vector3(1.5, 0.0, -1.5), {"cures": 1, "cure_source": &"boss", "blessing": fury}, "rp:bless3")
	text = _open_and_text(arena)
	check(text.contains("Blessing refreshed (no stacking)"), "the same blessing refreshes")
	check(int(arena.reward_chests.blessings_granted) == 3, "three blessings paid, one each")
	Fixture.settle(arena)
	# Merged remainder: two owed levels, one per opening.
	arena.reward_chests.advance(1.0)
	var merged := force_chest(arena, Vector3(-1.5, 0.0, -1.5), {"levels": 2}, "rp:merged", &"scheduled_boss")
	before = ledger(arena)
	text = _open_and_text(arena)
	check(text.contains("BOSS REWARD"), "a boss producer's chest says BOSS REWARD")
	check(text.contains("More rewards remain in this chest. Open it again.") and text.contains("+1 Level"),
		"one bounded payout and the truthful open-again hint")
	check(state_of(arena, merged) == RewardChestModel.State.READY and int(arena.run_state.level) == before.level + 1,
		"the chest keeps exactly the rest")
	Fixture.settle(arena)
	await resolve_modals(arena)
	arena.reward_chests.advance(1.0)
	text = _open_and_text(arena)
	check(not text.contains("More rewards remain") and state_of(arena, merged) == RewardChestModel.State.OPENED,
		"the second opening pays the remainder, no hint")
	check(int(arena.run_state.level) == before.level + 2, "two levels over two openings, never more")
	Fixture.settle(arena)
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "every queued choice resolved")
	check(int(arena.reward_chests.presented_openings) == int(arena.reward_chests.opens), "every opening was presented")
	check(int(reveal.chest_refusals) == 0, "no reservation was refused")
	# The view: every card inside the panel.
	force_chest(arena, Vector3(2.0, 0.0, 0.0), {"levels": 1, "cures": 1, "cure_slot": false, "cure_source": &"boss"}, "rp:layout")
	arena.reward_chests.advance(1.0)
	text = _open_and_text(arena)
	await frames(2)
	var view: Object = reveal.get("view")
	var panel_rect: Rect2 = (view.get("panel") as Control).get_global_rect()
	var inside := true
	for card: Variant in view.call("visible_cards"):
		inside = inside and panel_rect.grow(0.5).encloses((card as Control).get_global_rect())
	check(inside, "the cards lie inside the panel")
	check(Rect2(Vector2.ZERO, (view as Control).get_viewport_rect().size).grow(0.5).encloses(panel_rect), "the panel is on screen")
	check((view.continue_button as Control).is_visible_in_tree() and panel_rect.grow(0.5).encloses((view.continue_button as Control).get_global_rect()),
		"Continue is inside the panel")
	Fixture.settle(arena)
	await resolve_modals(arena)
	check(int(arena.reward_chests.model.payout_count) == int(arena.reward_chests.opens), "one payout per opening, overall")


# -------------------------------------------------------------- exclusion --

func _test_exclusion() -> void:
	begin("exclusion")
	lease(true)
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	# The safe-boundary call sites (source scan of the Arena).
	var source := FileAccess.get_file_as_string("res://scripts/run/arena.gd")
	check(source.count("_try_open_reveal()") == 4, "_try_open_reveal: 1 definition + 3 call sites (resume, frame start, secured start)")
	# PLAYING: queued, then opened at the next frame start.
	paused = true
	check(bool(reveal.call("offer_notice", world_notice())), "a notice is accepted while PLAYING")
	check(int(arena.flow_state) == FLOW_PLAYING, "nothing opens mid-frame")
	var clock: float = arena.elapsed_time
	arena.advance_frame(0.1)
	check(int(arena.flow_state) == FLOW_REVEAL and is_equal_approx(float(arena.elapsed_time), clock),
		"the next frame start opens it before the clock advances")
	await frames(2)
	check(String(reveal.current.get("kind", "")) == "world", "the world notice is shown")
	Fixture.settle(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "Continue -> PLAYING")
	# UPGRADE: never overlaid; opened by the resume policy.
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(int(arena.flow_state) == FLOW_UPGRADE, "an upgrade choice is open")
	check(bool(reveal.call("offer_notice", ultimate_notice(&"sun_lance"))), "a notice arrives during UPGRADE")
	arena.advance_frame(0.1)
	await frames(2)
	check(int(arena.flow_state) == FLOW_UPGRADE and not bool(reveal.view.visible), "it does NOT overlay the upgrade modal")
	arena.level_ups.choose(arena.level_ups.current_offer[0])
	check(int(arena.flow_state) == FLOW_REVEAL, "the resume policy opens it right after the choice (no combat frame)")
	Fixture.settle(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "then PLAYING")
	# MUTATION: a real heal (the same RunState policy a Cure pickup uses).
	arena.run_state.cures = 0
	arena.run_state.immunity_remaining = 0.0
	arena.run_state.register_hit()
	check(StringName(arena.run_state.collect_cure()) == RunState.PICKUP_HEALED, "healed through the Cure policy")
	arena.notify_infection_cleared()
	var mutation_open := int(arena.flow_state) == FLOW_MUTATION
	check(mutation_open, "a real heal opened the MUTATION choice")
	check(bool(reveal.call("offer_notice", ultimate_notice(&"gravity_core"))), "a notice arrives during MUTATION")
	arena.advance_frame(0.1)
	check(int(arena.flow_state) == FLOW_MUTATION, "it does NOT overlay the mutation choice")
	if mutation_open:
		arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	check(int(arena.flow_state) == FLOW_REVEAL, "the resume policy opens it after the choice")
	Fixture.settle(arena)
	await resolve_modals(arena)
	# PAUSED.
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "paused")
	check(bool(reveal.call("offer_notice", ultimate_notice(&"crossfire"))), "a notice arrives while PAUSED")
	arena.advance_frame(0.1)
	check(int(arena.flow_state) == FLOW_PAUSED and bool(arena.pause_menu.visible), "it never opens over the pause menu")
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PLAYING, "unpaused")
	arena.advance_frame(0.1)
	check(int(arena.flow_state) == FLOW_REVEAL, "the next frame start opens it")
	Fixture.settle(arena)
	# A chest summary precedes a waiting notice; then the level-up.
	arena.reward_chests.advance(0.1)
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"levels": 1}, "rp:order")
	check(bool(reveal.call("offer_notice", ultimate_notice(&"dragon_breath"))), "a notice is waiting")
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "a chest opens (PLAYING) while the notice waits")
	reveal.call("open_modal")
	check(String(reveal.current.get("kind", "")) == "chest", "the chest summary is shown first")
	reveal.call("skip_reveal")
	check(String(reveal.view.continue_button.text) == "Continue", "another reveal follows: plain Continue")
	reveal.call("resolve_current")
	check(int(arena.flow_state) == FLOW_REVEAL and String(reveal.current.get("kind", "")) == "ultimate",
		"then the notice, still inside REVEAL")
	reveal.call("resolve_current")
	check(int(arena.flow_state) == FLOW_UPGRADE, "then the chest's level-up")
	await resolve_modals(arena)
	# RESULT: never overlaid; the notice falls back to the compact banner.
	var notice := ultimate_notice(&"titan_scythe")
	check(bool(reveal.call("offer_notice", notice)), "a notice waits")
	arena.finish_run(false, &"hit")
	await frames(3)
	check(int(arena.flow_state) == FLOW_RESULT and int(arena.results_shown) == 1, "the result is shown once")
	check(not bool(reveal.view.visible) and int(reveal.notices_released) == 1, "the reveal closed and released the notice")
	check((gp.banner.announced as Dictionary).has(&"ultimate.titan_scythe"), "the compact banner announced it instead (not lost)")
	check(not bool(reveal.call("offer_notice", ultimate_notice(&"last_harvest"))), "nothing is accepted after RESULT")
	paused = false


# ----------------------------------------------------------------- freeze --

func _test_freeze() -> void:
	begin("freeze")
	lease(false)
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	arena.run_state.cures = 0
	arena.run_state.register_hit()
	check(bool(arena.run_state.is_infected()), "infected (a running countdown)")
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"levels": 1}, "rp:freeze")
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "opened")
	await frames(2)
	var clock: float = arena.elapsed_time
	var infection: float = arena.run_state.infection_remaining
	var spawned: int = arena.enemies.get_child_count()
	var timeline: float = reveal.elapsed
	await wait_real(0.5)
	check(is_equal_approx(float(arena.elapsed_time), clock), "the run clock is frozen")
	check(is_equal_approx(float(arena.run_state.infection_remaining), infection), "the infection countdown is frozen")
	check(paused and not bool(arena.flow.is_playing()), "the tree is paused and nothing PLAYING-gated runs")
	check(float(reveal.elapsed) > timeline + 0.2, "the reveal timeline advances while it owns the flow (%.2f)" % float(reveal.elapsed))
	await wait_real(0.8)
	check(not bool(reveal.is_revealing()) and String(reveal.view.continue_button.text) == "Continue to upgrade",
		"the natural end turns Skip into Continue")
	reveal.call("resolve_current")
	await frames(2)
	check(int(arena.flow_state) == FLOW_UPGRADE, "UPGRADE")
	var frozen: float = reveal.elapsed
	await wait_real(0.3)
	check(is_equal_approx(float(reveal.elapsed), frozen), "the reveal timeline stops once another modal owns the flow")
	check(is_equal_approx(float(arena.elapsed_time), clock) and arena.enemies.get_child_count() == spawned,
		"still frozen behind the upgrade modal")
	check(is_equal_approx(float(arena.run_state.infection_remaining), infection), "the infection countdown never moved")
	await resolve_modals(arena)


# ----------------------------------------------------------------- escape --

func _test_escape() -> void:
	begin("escape")
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"cures": 1, "cure_source": &"boss"}, "rp:esc")
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "opened")
	await frames(2)
	var paid := ledger(arena)
	await tap_key(KEY_ESCAPE)
	check(not bool(reveal.is_revealing()) and int(arena.flow_state) == FLOW_REVEAL, "Escape skips the visual reveal only")
	check(not bool(arena.pause_menu.visible), "the pause overlay did not open")
	await tap_key(KEY_ESCAPE)
	check(int(reveal.cancel_ignored) == 1 and int(arena.flow_state) == FLOW_REVEAL, "Escape after the reveal is ignored (no exit)")
	check(not bool(arena.pause_menu.visible) and ledger(arena) == paid, "no pause menu, nothing lost or paid")
	await wait_real(0.3)
	await tap_key(KEY_ENTER)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "Enter on the focused button continues")
	check(ledger(arena).cures == paid.cures, "the Cure stays paid")


# ------------------------------------------------------------- disconnect --

func _test_disconnect() -> void:
	begin("disconnect")
	var arena: Node = await new_arena()
	await tap_pad(JOY_BUTTON_DPAD_UP)
	check(bool(gi.uses_pad_prompts()), "the pad is the active device")
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"cures": 1, "cure_source": &"boss"}, "rp:lost")
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "opened")
	await frames(2)
	gi.call("notify_joy_connection", PAD, false)
	await frames(2)
	check(int(arena.flow_state) == FLOW_REVEAL and not bool(arena.pause_menu.visible), "no hidden overlay over the reveal")
	Fixture.settle(arena)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PAUSED and int(arena.controller_pauses) == 1,
		"the existing policy pauses the moment play would resume")
	check(bool(arena.pause_menu.visible), "the pause menu explains the lost controller")
	gi.call("notify_joy_connection", PAD, true)
	arena.toggle_pause()
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "resumed")
	await tap_key(KEY_LEFT)


# ---------------------------------------------------------------- secured --

func _finale(arena: Node) -> Node3D:
	paused = true
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	for index in range(35):
		if int(arena.flow_state) != FLOW_PLAYING:
			break
		arena.advance_frame(0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss == null:
		return null
	boss.set_physics_process(false)
	for step in range(16):
		if bool(boss.call("can_take_damage")):
			break
		boss.call("_physics_process", 0.5)
	return boss


func _settle_secured(arena: Node) -> void:
	for attempt in range(400):
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			return
		if state == FLOW_SECURED:
			if bool(arena.shards.is_settled()) and int(arena.run_state.pending_level_ups) == 0 \
					and not bool(arena.mutation.has_pending_choice()) and not bool(arena.reward_reveal.has_pending()):
				return
			arena.advance_secured(0.05)
		else:
			await resolve_modals(arena)
			paused = true


func _test_secured() -> void:
	begin("secured")
	lease(true)
	var arena: Node = await new_arena(MODE_SURVIVAL)
	var reveal: Object = arena.reward_reveal
	var boss := _finale(arena)
	check(boss != null, "the real Timed finale boss emerged")
	if boss == null:
		return
	boss.call("take_hit", float(boss.get("health")) + 1.0)
	check(bool(arena.victory_secured) and bool(arena.flow.secured), "the finale kill secured the victory")
	check(bool(arena.flow.is_secure_window_open()), "inside the finale frame")
	# A genuine grant of this very kill (the Gunslinger's first regular boss
	# victory -> Sun Lance) is queued for the reveal, never bannered twice.
	var granted: bool = gp.get_profile().has_unlock(&"ultimate.sun_lance")
	check(not granted or (bool((reveal.queue as Object).call("has_key", "unlock:ultimate.sun_lance"))
		and not (gp.banner.announced as Dictionary).has(&"ultimate.sun_lance")), "a genuine finale grant waits for the reveal")
	check(bool(reveal.call("offer_notice", ultimate_notice(&"crossfire"))), "a notice is offered inside the finale frame")
	check(not bool(arena.call("_try_open_reveal")), "it never opens inside the finale frame (same-frame acceptance intact)")
	check(int(arena.flow_state) != FLOW_REVEAL and bool(arena.flow.accepts_same_frame_events()),
		"the finale frame still accepts its own genuine deaths")
	await frames(2)
	check(not bool(arena.flow.is_secure_window_open()), "the finale frame closed")
	await _settle_secured(arena)
	check(int(arena.flow_state) == FLOW_SECURED and int(reveal.notices_presented) >= 1, "the notice was revealed and resumed SECURED")
	check(not bool(arena.flow.can_enter(RunFlow.State.PLAYING)), "PLAYING stays refused")
	# The finale chest.
	paused = true
	for index in range(12):
		arena.advance_secured(0.05)
		if arena.reward_chests.get_chest_point(arena.finale_chest_id) is Vector3:
			break
	var point: Variant = arena.reward_chests.get_chest_point(arena.finale_chest_id)
	check(point is Vector3, "the finale chest was placed")
	if not (point is Vector3):
		return
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
	var cures_before: int = arena.run_state.cures
	root.gui_release_focus()
	check(arena.reward_chests.try_open() and int(arena.flow_state) == FLOW_REVEAL, "REVEAL from SECURED")
	check(int(arena.run_state.cures) + (arena.cures.live_pickups() as Array).size() >= cures_before + 1, "the finale Cure was paid once")
	var payouts: int = arena.reward_chests.model.payout_count
	reveal.call("open_modal")
	check(String(reveal.last_text).contains("BOSS REWARD") and String(reveal.last_text).contains("Cure"),
		"the finale chest is a boss reward showing its Cure")
	Fixture.settle(arena)
	check(int(arena.flow_state) == FLOW_SECURED, "Continue resumes ONLY to SECURED")
	var chest_opened: int = int((arena.timed_events.get_script() as Script).get_script_constant_map().get("CHEST_OPENED", -1))
	check(int(arena.finale_chest_state()) == chest_opened, "the finale chest counts as opened")
	check(int(arena.reward_chests.model.payout_count) == payouts and not arena.reward_chests.try_open(), "paid exactly once")
	for index in range(80):
		if int(arena.flow_state) != FLOW_SECURED:
			break
		arena.advance_secured(0.05)
	check(int(arena.flow_state) == FLOW_RESULT, "the run still finishes by itself after the settle time")
	paused = false
	await frames(3)


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	lease(true)
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	check(bool(gp.has_notice_presenter()), "the live Arena registered its presenter")
	# RESULT while a chest summary is shown: discarded, never shown again.
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"levels": 1}, "rp:result")
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "opened")
	var paid := ledger(arena)
	arena.finish_run(false, &"hit")
	await frames(3)
	check(int(arena.flow_state) == FLOW_RESULT and int(arena.results_shown) == 1, "REVEAL -> RESULT, shown once")
	check(not bool(reveal.view.visible) and int(reveal.run_entries_discarded) + int(reveal.chests_presented) >= 1,
		"the run summary is closed with the run")
	check(ledger(arena).level == paid.level, "the payout stays as paid (never undone, never repeated)")
	# Title while a notice waits behind PAUSED.
	arena = await new_arena()
	reveal = arena.reward_reveal
	paused = true
	check(bool(reveal.call("offer_notice", ultimate_notice(&"sun_lance"))), "a notice waits")
	paused = false
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "paused before it could open")
	arena.leave_paused_run(false)
	await frames(6)
	check(not paused, "no stuck pause at the title")
	check(not bool(gp.has_notice_presenter()), "the presenter was unregistered")
	check((gp.banner.announced as Dictionary).has(&"ultimate.sun_lance"), "the unshown notice fell back to the banner")
	check(int(gp.notices_released) >= 1, "counted as released")
	# Restart: the new run starts clean.
	arena = await new_arena()
	reveal = arena.reward_reveal
	paused = true
	reveal.call("offer_notice", ultimate_notice(&"crossfire"))
	paused = false
	arena.toggle_pause()
	ga.reset_stats()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and is_instance_valid(fresh) and fresh.get("reward_reveal") != null, "Restart built a new arena")
	var fresh_reveal: Object = fresh.reward_reveal
	check((fresh_reveal.queue as Object).call("is_empty") and String(fresh_reveal.current.get("key", "")).is_empty(),
		"the new run's queue is empty (no old summary or notice)")
	check(int(fresh.flow_state) == FLOW_PLAYING and not paused, "PLAYING, unpaused")
	var views := 0
	for child in fresh.game_ui.get_children():
		if String(child.name).begins_with("RewardRevealView"):
			views += 1
	check(bool(gp.has_notice_presenter()) and views == 1 and not bool(fresh_reveal.view.visible), "one presenter, one hidden reveal view")
	var playing: Array = ga.get_playing_sfx()
	check(not playing.has(&"reward_unlock") and not playing.has(&"reward_reveal") and not playing.has(&"reward_chest_open"),
		"no old reveal cue plays in the new run")
	check((gp.banner.announced as Dictionary).has(&"ultimate.crossfire"), "the restarted run's old notice fell back to the banner")
	fresh.toggle_pause()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(not bool(gp.has_notice_presenter()), "Title: no presenter")
	check(not paused, "not paused")


# ------------------------------------------------------------------ audio --

func _test_audio() -> void:
	begin("audio")
	lease(true)
	var arena: Node = await new_arena()
	var reveal: Object = arena.reward_reveal
	force_chest(arena, Vector3(1.5, 0.0, 0.0), {"levels": 1, "cures": 1, "cure_source": &"boss"}, "rp:audio")
	ga.reset_stats()
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "opened")
	await wait_real(1.6)
	var counts: Dictionary = ga.sfx_counts
	check(int(counts.get(&"reward_chest_open", 0)) == 1 and int(counts.get(&"reward_reveal", 0)) == 1, "one open, one reveal chime")
	check(int(counts.get(&"reward_card", 0)) == 1, "two cards: exactly one tick (none on the chime)")
	check(int(counts.get(&"insight_claim", 0)) == 0, "no legacy claim chime alongside the reveal")
	check(int(reveal.cues_played) + int(reveal.cues_refused) == 3, "the bounded plan of three cues")
	Fixture.settle(arena)
	await resolve_modals(arena)
	# Skip at once: the reveal chime and ticks were not due yet -> never played.
	arena.reward_chests.advance(1.0)
	force_chest(arena, Vector3(-1.5, 0.0, 0.0), {"levels": 1, "cures": 1, "cure_source": &"boss"}, "rp:audio2")
	ga.reset_stats()
	root.gui_release_focus()
	check(arena.reward_chests.try_open(), "opened again")
	reveal.call("open_modal")
	check(reveal.call("skip_reveal"), "skipped at t = 0")
	await wait_real(1.6)
	counts = ga.sfx_counts
	check(int(counts.get(&"reward_chest_open", 0)) == 1, "the open cue (due at 0) played once")
	check(int(counts.get(&"reward_reveal", 0)) == 0 and int(counts.get(&"reward_card", 0)) == 0, "Skip never replays missed cues")
	check(int(reveal.cues_skipped) >= 2, "the skipped cues were dropped")
	Fixture.settle(arena)
	await resolve_modals(arena)
	# An unlock notice: one stinger, no banner chime/notice for it.
	ga.reset_stats()
	paused = true
	reveal.call("offer_notice", ultimate_notice(&"sun_lance"))
	arena.advance_frame(0.05)
	await frames(2)
	check(int(ga.sfx_counts.get(&"reward_unlock", 0)) == 1, "one unlock stinger")
	var queued_banner := false
	for entry: Dictionary in gp.banner.queue:
		queued_banner = queued_banner or StringName(entry.get("id", &"")) == &"ultimate.sun_lance"
	check(not queued_banner and not String(gp.banner.get_text()).contains("Sun Lance"),
		"no second (banner) notice of the same unlock")
	check((gp.banner.announced as Dictionary).has(&"ultimate.sun_lance"), "the shown notice counts as announced (no later duplicate)")
	Fixture.settle(arena)
	paused = false
	check((ga.get_sfx_voice_buses() as Array).has(&"SFX"), "the cues use the existing SFX voice pool")
