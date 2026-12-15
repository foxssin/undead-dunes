extends SceneTree

# ---------------------------------------------------------------------------
# LEVEL-UP REROLLS: three free successful rerolls per run on the ordinary
# level-up choice (LevelUpController + UpgradeState.generate_reroll + the
# upgrade menu's RerollButton). Headless; pure model checks first, then REAL
# composed arenas under all four persistence leases (the real input / locale /
# audio / profile files are compared by SHA-256 before and after).
#
#   model       generate_reroll(): all-new cards when enough alternatives
#               exist, minimal overlap in small pools, the offense guarantee
#               (fresh offensive first, else ONE kept offensive card), the
#               count-1 "new card wins" rule, no alternative / empty pool
#               without any RNG draw, weights, seed reproducibility, no global
#               RNG, no duplicates, earlier offers may recur, purity; the
#               shipped catalog (every character, Endless/Survival): Dune Sight
#               may appear in Endless exactly as shipped, never in Survival; a
#               full build never rerolls into a sixth skill; MAX LEVEL
#               (Mastery only) has no alternative
#   budget      three successful rerolls through the real button, a refused
#               fourth (disabled button, direct controller call), the localized
#               "Reroll (n)" count, the disabled reason line, focus moving to a
#               card, XP / level / pending / ranks / slots / offer stream /
#               combat RNG unchanged, then exactly one rank from the new offer
#   versions    a small pool that KEEPS two IDs: old card callbacks, the old
#               reroll callback, a stale (id, version) emission and a stale
#               controller reroll are refused although the ID is still shown;
#               the new callback picks it
#   no alt      exactly three candidates shown, and MAX LEVEL (Mastery only):
#               visible disabled button with its reason, no budget, no RNG
#   input       unarmed press, same-frame double press, held attack/confirm
#               across a reroll (no auto-pick of a new card), out-of-modal and
#               after-result requests, disabled-button emission
#   navigation  keyboard Down/Up wrap through cards and the button, locked
#               sides, Enter rerolls; controller D-pad/A; a mouse click; EN/DE/
#               PL text, PlayStation/Xbox glyphs, no bracketed button text
#   run scope   queued levels keep the shared budget and get new identities, a
#               reward chest's bonus level shares it, travel to the Cistern
#               keeps it, a fresh run resets it
#   survival    Timed Survival rerolls never offer Dune Sight
#   families    only the level-up menu owns a RerollButton; oasis, mutation,
#               discovery and encounter modals keep the slot empty and hidden
# Waits are fixed frame counts or the menu's own arming delay.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/level_up_rerolls.gd
# Prints "LEVEL-UP REROLLS checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const SEED := 6262
const PAD := 4
const MASTERY := &"dune_mastery"
const INSIGHT_CARD := &"dune_sight"
const FIVE: Array[StringName] = [&"quickdraw", &"heavy_rounds", &"deadeye", &"split_shot", &"piercing_rounds"]
const OFFER_SIZE := 3

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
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
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): rerolls are
	# the shared node shared.rerolls; a fresh profile is locked. This suite
	# keeps testing the three-reroll budget through an EXPLICIT owned fixture
	# (the free retained right an imported pre-shared-progression profile gets). Every budget,
	# RNG, stale and input assertion below is unchanged.
	check(SharedFixture.own_legacy_rerolls(gp), "fixture: the leased profile owns the shared reroll node")
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	# Pure model.
	_test_model_enough_new()
	_test_model_small_pools()
	_test_model_weights_and_seeds()
	_test_model_shipped_catalog()
	# Real arenas.
	await _test_budget_through_button()
	await _test_versioned_callbacks()
	await _test_no_alternative()
	await _test_mastery_only()
	await _test_input_safety()
	await _test_navigation_and_locales()
	await _test_run_scope()
	await _test_survival_mode()
	await _test_other_families()
	# Cleanup: no pause, no held input, settings restored, leases released.
	for action: StringName in [&"shoot", &"ui_accept", &"dash", &"interact"]:
		if InputMap.has_action(action):
			Input.action_release(action)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	set_window(Vector2i(1280, 720))
	gi.set_prompt_family(&"auto")
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	print("LEVEL-UP REROLLS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func ids_of(values: Array) -> Array[StringName]:
	var result: Array[StringName] = []
	for value: Variant in values:
		result.append(StringName(value))
	return result


func overlap(a: Array, b: Array) -> int:
	var count := 0
	for id: Variant in a:
		if b.has(id):
			count += 1
	return count


func has_duplicates(ids: Array) -> bool:
	var seen := {}
	for id: Variant in ids:
		if seen.has(id):
			return true
		seen[id] = true
	return false


func all_eligible(state: UpgradeState, ids: Array) -> bool:
	for id: Variant in ids:
		if not state.is_eligible(StringName(id)):
			return false
	return true


func has_offense(state: UpgradeState, ids: Array) -> bool:
	for id: Variant in ids:
		var definition := state.get_definition(StringName(id))
		if definition != null and (definition.is_offense() or definition.is_mastery()):
			return true
	return false


func expected_overlap(state: UpgradeState, previous: Array[StringName]) -> int:
	# The documented minimal overlap (UpgradeState REROLL steps 3-4).
	var candidates := state.get_offer_candidates()
	var size := mini(OFFER_SIZE, candidates.size())
	var fresh := state.get_reroll_alternatives(previous)
	var kept: Array[StringName] = []
	for id in candidates:
		if previous.has(id):
			kept.append(id)
	var minimum := maxi(0, size - fresh.size())
	if minimum == 0 and size >= 2 and not has_offense(state, fresh) and has_offense(state, kept):
		minimum = 1
	return minimum


func check_reroll_rules(state: UpgradeState, previous: Array[StringName], drawn: Array[StringName], label: String) -> void:
	var size := mini(OFFER_SIZE, state.get_offer_candidates().size())
	check(drawn.size() == size and not has_duplicates(drawn) and all_eligible(state, drawn),
		"%s: full-size offer, no duplicate, every card eligible (%s)" % [label, str(drawn)])
	check(overlap(drawn, previous) < drawn.size(), "%s: at least one card outside the previous offer" % label)
	check(not has_offense(state, state.get_offer_candidates()) or has_offense(state, drawn),
		"%s: the offense guarantee holds" % label)
	check(overlap(drawn, previous) == expected_overlap(state, previous),
		"%s: the smallest necessary overlap (%d, expected %d)" % [label, overlap(drawn, previous), expected_overlap(state, previous)])


# Hand-made pools (the shipped catalog is untouched).
func probe_character() -> CharacterDefinition:
	var weapon := WeaponDefinition.new()
	weapon.base_interval = 0.5
	weapon.minimum_interval = 0.25
	weapon.damage = 2.0
	var character := CharacterDefinition.new()
	character.id = &"probe"
	character.weapon = weapon
	return character


func probe(id: StringName, offense: bool, weight: float = 1.0) -> UpgradeDefinition:
	var definition := UpgradeDefinition.new()
	definition.id = id
	definition.display_name = String(id).to_upper()
	definition.character_tags = PackedStringArray(["*"])
	definition.category = UpgradeDefinition.Category.OFFENSE if offense else UpgradeDefinition.Category.UTILITY
	definition.max_rank = 3
	definition.weight = weight
	definition.rank_values = {"damage_mult": PackedFloat32Array([1.1, 1.2, 1.3])}
	return definition


func probe_state(definitions: Array) -> UpgradeState:
	return UpgradeState.new(probe_character(), definitions)


func seeded(value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = value
	return rng


func new_arena(character: int = GUNSLINGER, mode: int = MODE_ENDLESS, seed_value: int = SEED) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func open_level_up(arena: Node, offer: Array = [], levels: int = 1) -> bool:
	# The REAL path: bonus levels, then the arena's level-up check opens the
	# deferred UPGRADE modal. A preset offer replaces the controller's draw.
	if not offer.is_empty():
		arena.level_ups.current_offer = ids_of(offer)
	for index in range(levels):
		arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	return int(arena.flow_state) == FLOW_UPGRADE and bool(arena.upgrade_menu.visible)


func run_facts(arena: Node) -> Dictionary:
	# Everything a reroll must never change.
	var state: RunState = arena.run_state
	var upgrades: UpgradeState = arena.player.upgrades
	return {"xp": state.xp, "total_xp": state.total_xp, "level": state.level, "pending": state.pending_level_ups,
		"ranks": upgrades.ranks.duplicate(), "history": upgrades.history.size(), "selected": upgrades.get_selected_count(),
		"offer_rng": arena.level_ups.rng.state, "combat_rng": arena.player.combat_rng.state,
		"claimed": arena.level_ups.upgrades_claimed, "generated": arena.level_ups.offers_generated}


func controller_facts(arena: Node) -> Dictionary:
	var lu: Node = arena.level_ups
	return {"offer": lu.current_offer.duplicate(), "version": lu.offer_version, "left": lu.rerolls_left,
		"used": lu.rerolls_used, "reroll_rng": lu.reroll_rng.state}


func press_reroll(menu: Control) -> void:
	# The real button signal, after the arming delay.
	await seconds(0.3)
	menu.reroll_button.pressed.emit()
	await frames(2)


func focused_card(menu: Control) -> int:
	for index in range(menu.choices.size()):
		if (menu.choices[index] as Control).has_focus():
			return index
	return -1


func tap_key(code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)
	await frames(3)


func tap_pad(button: JoyButton) -> void:
	var press := InputEventJoypadButton.new()
	press.device = PAD
	press.button_index = button
	press.pressed = true
	Input.parse_input_event(press)
	await frames(2)
	var up := press.duplicate() as InputEventJoypadButton
	up.pressed = false
	Input.parse_input_event(up)
	await frames(3)


func click(control: Control) -> void:
	# A left click at the control's centre, delivered through the viewport's
	# GUI input (canvas coordinates).
	var center := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = center
	motion.global_position = center
	root.push_input(motion, true)
	await frames(1)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = center
	press.global_position = center
	press.pressed = true
	root.push_input(press, true)
	await frames(1)
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	root.push_input(release, true)
	await frames(3)


func select_fixture(arena: Node, candidates_wanted: int) -> Array[StringName]:
	# Five selected skills (full build), then max skills one by one until
	# exactly `candidates_wanted` IDs are eligible (real ranks, real rules).
	var upgrades: UpgradeState = arena.player.upgrades
	for id in FIVE:
		check(bool(arena.player.apply_upgrade(id)), "fixture: %s selected" % id)
	var index := 0
	while upgrades.get_offer_candidates().size() > candidates_wanted and index < FIVE.size():
		var definition := upgrades.get_definition(FIVE[index])
		upgrades.ranks[FIVE[index]] = definition.max_rank
		upgrades.refresh_stats()
		index += 1
	return upgrades.get_offer_candidates()


# -------------------------------------------------------------------- model --

func _test_model_enough_new() -> void:
	var pool: Array = [probe(&"o1", true), probe(&"o2", true), probe(&"o3", true), probe(&"o4", true),
		probe(&"u1", false), probe(&"u2", false), probe(&"u3", false), probe(&"u4", false)]
	var state := probe_state(pool)
	var previous: Array[StringName] = [&"o1", &"u1", &"u2"]
	var all_new := true
	var rules_ok := true
	for value in range(1, 201):
		var drawn := state.generate_reroll(seeded(value), previous, OFFER_SIZE)
		if overlap(drawn, previous) != 0:
			all_new = false
		if drawn.size() != 3 or has_duplicates(drawn) or not all_eligible(state, drawn) or not has_offense(state, drawn):
			rules_ok = false
	check(all_new, "enough alternatives: every reroll replaces ALL previous cards (200 seeds)")
	check(rules_ok, "enough alternatives: three distinct eligible cards with an offensive one (200 seeds)")
	# Purity: nothing but the caller's RNG changes.
	var stats_before := state.stats
	state.generate_reroll(seeded(5), previous, OFFER_SIZE)
	check(state.ranks.is_empty() and state.history.is_empty() and state.stats == stats_before,
		"generate_reroll() changes no rank, history or stats")
	# Earlier offers may recur (no banish): A -> B -> back to A's cards.
	var six := probe_state([probe(&"a1", true), probe(&"a2", false), probe(&"a3", false),
		probe(&"b1", true), probe(&"b2", false), probe(&"b3", false)])
	var first: Array[StringName] = [&"a1", &"a2", &"a3"]
	var second := six.generate_reroll(seeded(3), first, OFFER_SIZE)
	var third := six.generate_reroll(seeded(4), second, OFFER_SIZE)
	check(overlap(second, first) == 0 and overlap(third, first) == 3,
		"earlier cards may come back after another reroll (no permanent banish) %s -> %s -> %s" % [first, second, third])


func _test_model_small_pools() -> void:
	# Four candidates, three shown: one fresh card plus the smallest overlap.
	var small := probe_state([probe(&"o1", true), probe(&"u1", false), probe(&"u2", false), probe(&"u3", false)])
	var previous: Array[StringName] = [&"o1", &"u1", &"u2"]
	var small_ok := true
	for value in range(1, 101):
		var drawn := small.generate_reroll(seeded(value), previous, OFFER_SIZE)
		if drawn.size() != 3 or not drawn.has(&"u3") or overlap(drawn, previous) != 2 or not drawn.has(&"o1") \
				or has_duplicates(drawn):
			small_ok = false
			print("  small pool draw: ", drawn)
	check(small_ok, "small pool: the new card plus two kept cards, the kept offensive card guaranteed (100 seeds)")
	check_reroll_rules(small, previous, small.generate_reroll(seeded(9), previous, OFFER_SIZE), "small pool")
	# Offense conflict: all alternatives are utility, the only offensive card
	# was shown -> exactly ONE overlap (the offensive card), two new cards.
	var conflict := probe_state([probe(&"o1", true), probe(&"u1", false), probe(&"u2", false),
		probe(&"u3", false), probe(&"u4", false), probe(&"u5", false)])
	var conflict_ok := true
	for value in range(1, 101):
		var drawn := conflict.generate_reroll(seeded(value), previous, OFFER_SIZE)
		if drawn.size() != 3 or not drawn.has(&"o1") or overlap(drawn, previous) != 1 or has_duplicates(drawn):
			conflict_ok = false
			print("  conflict draw: ", drawn)
	check(conflict_ok, "offense guarantee vs all-new: exactly one kept offensive card, two new cards (100 seeds)")
	# Count 1: the new-card rule wins over a kept offensive card.
	var single := probe_state([probe(&"o1", true), probe(&"u1", false)])
	var one: Array[StringName] = [&"o1"]
	check(single.generate_reroll(seeded(1), one, 1) == ids_of([&"u1"]),
		"count 1: the only new card is kept even without offense (documented priority)")
	# No alternative: every candidate is shown -> [] without any RNG draw.
	var trio := probe_state([probe(&"o1", true), probe(&"u1", false), probe(&"u2", false)])
	var shown: Array[StringName] = [&"o1", &"u1", &"u2"]
	var rng := seeded(77)
	var rng_state := rng.state
	check(not trio.has_reroll_alternative(shown) and trio.generate_reroll(rng, shown, OFFER_SIZE).is_empty()
		and rng.state == rng_state, "no alternative: nothing drawn, RNG untouched")
	# Empty pool. UpgradeState.new(character, []) treats an EMPTY override as
	# "use the shipped catalog" (constructor semantics unchanged), so the
	# fixture clears the test state's public pool explicitly and rebuilds the
	# stats; the precondition proves there is truly no candidate.
	var empty := probe_state([])
	empty.pool.clear()
	empty.refresh_stats()
	check(empty.pool.is_empty() and empty.get_offer_candidates().is_empty(),
		"empty pool fixture: no definitions and no offer candidates")
	var nothing: Array[StringName] = []
	check(not empty.has_reroll_alternative(nothing) and empty.generate_reroll(rng, nothing, OFFER_SIZE).is_empty()
		and rng.state == rng_state, "empty pool: no alternative, RNG untouched")
	# A maxed card is not a candidate (caps preserved).
	var capped := probe_state([probe(&"o1", true), probe(&"u1", false), probe(&"u2", false), probe(&"u3", false)])
	capped.ranks[&"u3"] = 3
	capped.refresh_stats()
	check(not capped.has_reroll_alternative(previous), "a maxed card is never a reroll alternative")


func _test_model_weights_and_seeds() -> void:
	# Weights: heavy (9) vs light (1) as the two possible new cards.
	var state := probe_state([probe(&"heavy", true, 9.0), probe(&"light", true, 1.0), probe(&"shown", false)])
	var previous: Array[StringName] = [&"shown"]
	var heavy := 0
	for value in range(1, 401):
		var drawn := state.generate_reroll(seeded(value), previous, 1)
		if drawn == ids_of([&"heavy"]):
			heavy += 1
	check(heavy >= 320 and heavy <= 392, "weights are kept: the weight-9 card wins about 90%% (%d / 400)" % heavy)
	# Seed reproducibility and no global RNG.
	var shipped := UpgradeState.new(CHARACTERS.get_definition(GUNSLINGER))
	var first_offer := shipped.generate_offers(seeded(11), OFFER_SIZE)
	seed(1)
	var a := shipped.generate_reroll(seeded(4242), first_offer, OFFER_SIZE)
	seed(987654)
	randi()
	var b := shipped.generate_reroll(seeded(4242), first_offer, OFFER_SIZE)
	check(a == b and not a.is_empty(), "the same seed and offer give the same reroll; the global RNG plays no part")
	var distinct := {}
	for value in range(1, 41):
		distinct[str(shipped.generate_reroll(seeded(value), first_offer, OFFER_SIZE))] = true
	check(distinct.size() > 3, "different seeds give different rerolls (%d distinct of 40)" % distinct.size())


func _test_model_shipped_catalog() -> void:
	for character in range(CHARACTERS.count()):
		for mode in [MODE_ENDLESS, MODE_SURVIVAL]:
			var label := "%s/%s" % [String(CHARACTERS.get_definition(character).id), "survival" if mode == MODE_SURVIVAL else "endless"]
			var state := UpgradeState.new(CHARACTERS.get_definition(character))
			state.set_excluded_stats(RunModePolicy.for_mode(mode).excluded_upgrade_stats)
			var rules_ok := true
			var insight_seen := false
			for value in range(1, 121):
				var previous := state.generate_offers(seeded(value), OFFER_SIZE)
				var drawn := state.generate_reroll(seeded(value + 5000), previous, OFFER_SIZE)
				var size := mini(OFFER_SIZE, state.get_offer_candidates().size())
				if drawn.size() != size or has_duplicates(drawn) or not all_eligible(state, drawn) \
						or overlap(drawn, previous) != expected_overlap(state, previous) or not has_offense(state, drawn):
					rules_ok = false
				if drawn.has(INSIGHT_CARD):
					insight_seen = true
			check(rules_ok, "%s: 120 rerolls follow every rule (size, distinct, eligible, minimal overlap, offense)" % label)
			# INSIGHT REWORK (deliberate expected-delta): without a qualifying
			# provenance context Dune Sight is never a candidate, in either
			# mode (it used to be an ordinary Endless candidate). The qualifying
			# chest path is covered by tests/regression/insight_rework.gd.
			check(not insight_seen, "%s: Dune Sight is never rerolled into an unqualified offer" % label)
	# Full build: only the five skills' ranks, never a sixth skill.
	var full := UpgradeState.new(CHARACTERS.get_definition(GUNSLINGER))
	for id in FIVE:
		check(full.apply(id), "full-build fixture: %s" % id)
	var selected := full.get_selected_skills()
	var full_ok := true
	for value in range(1, 61):
		var previous := full.generate_offers(seeded(value), OFFER_SIZE)
		for id in full.generate_reroll(seeded(value + 900), previous, OFFER_SIZE):
			if not selected.has(id):
				full_ok = false
	check(full.is_build_full() and full_ok, "a full build never rerolls into a sixth skill or Dune Sight")
	check(not full.get_offer_candidates().has(INSIGHT_CARD), "Dune Sight is no unqualified candidate of a full build")
	# Insight choice sources: a QUALIFYING context may add Dune Sight to a full build
	# (no slot), while it never adds a sixth skill.
	var qualifying := {"insight": true, "insight_rank": 0, "insight_max": 3, "serial": 1}
	var with_insight := full.get_offer_candidates(qualifying)
	var only_selected := true
	for id in with_insight:
		if id != INSIGHT_CARD and not selected.has(id):
			only_selected = false
	check(with_insight.has(INSIGHT_CARD) and only_selected,
		"a qualifying context adds Dune Sight to a full build without any sixth skill")
	# MAX LEVEL: Mastery is the only candidate -> no alternative.
	var complete := UpgradeState.new(CHARACTERS.get_definition(GUNSLINGER))
	for id in FIVE:
		complete.ranks[id] = complete.get_definition(id).max_rank
		complete.history.append(id)
	complete.refresh_stats()
	var mastery_only: Array[StringName] = [MASTERY]
	check(complete.is_build_complete() and complete.get_offer_candidates() == mastery_only
		and not complete.has_reroll_alternative(mastery_only), "MAX LEVEL: Mastery alone, no reroll alternative")


# ------------------------------------------------------------------- budget --

func _test_budget_through_button() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	var upgrades: UpgradeState = arena.player.upgrades
	check(int(lu.rerolls_left) == 3 and int(lu.REROLLS_PER_RUN) == 3, "a fresh run starts with three free rerolls")
	check(await open_level_up(arena), "the level-up modal opens through the real path")
	var button: Button = menu.reroll_button
	check(button.text == "Reroll (3)" and not button.disabled and button.focus_mode == Control.FOCUS_ALL
		and menu.layout.reroll_slot.get_child(0) == button, "the footer slot shows an enabled 'Reroll (3)' button")
	check(not menu.get_header_text().contains("No free rerolls") and not menu.get_header_text().contains("Reroll unavailable"),
		"no disabled reason while a reroll is possible")
	var facts := run_facts(arena)
	var versions: Array[int] = [int(lu.offer_version)]
	for step in range(3):
		var before: Array[StringName] = lu.current_offer.duplicate()
		var reroll_state: int = lu.reroll_rng.state
		var presents: int = menu.present_count
		button.grab_focus()
		await press_reroll(menu)
		var after: Array[StringName] = lu.current_offer.duplicate()
		var label := "reroll %d" % (step + 1)
		check(int(lu.rerolls_left) == 2 - step and int(lu.rerolls_used) == step + 1, "%s: one reroll consumed" % label)
		check(int(lu.offer_version) > versions.back() and int(menu.offer_version) == int(lu.offer_version)
			and menu.offer_ids == after and int(menu.present_count) == presents + 1, "%s: new identity presented once" % label)
		check(int(lu.reroll_rng.state) != reroll_state, "%s: drawn from the controller's own reroll stream" % label)
		check_reroll_rules(upgrades, before, after, label)
		check(run_facts(arena) == facts, "%s: XP, level, pending, ranks, slots, offer stream and combat RNG unchanged" % label)
		check(button.text == "Reroll (%d)" % (2 - step), "%s: the button counts down (%s)" % [label, button.text])
		if step < 2:
			check(not button.disabled and button.has_focus(), "%s: the enabled button keeps the focus" % label)
		versions.append(int(lu.offer_version))
	check(button.disabled and button.focus_mode == Control.FOCUS_NONE and not button.has_focus(),
		"after three rerolls the button is visibly disabled and unfocusable")
	check(focused_card(menu) == 0 and (menu.choices[0] as ChoiceCard).is_selected_card(), "focus moved safely to the first card")
	check(menu.get_header_text().contains("No free rerolls left this run."), "the header explains the exhausted budget")
	# Fourth request: the disabled button, then a direct controller call.
	var frozen := controller_facts(arena)
	var requests: int = menu.reroll_requests
	await press_reroll(menu)
	check(controller_facts(arena) == frozen and int(menu.reroll_requests) == requests, "a fourth press on the disabled button does nothing")
	var rejected: int = lu.rejected_rerolls
	check(not bool(lu.reroll(int(lu.offer_version))) and StringName(lu.last_reroll_rejection) == &"exhausted"
		and int(lu.rejected_rerolls) == rejected + 1, "a fourth controller reroll is refused as exhausted")
	check(controller_facts(arena) == frozen and run_facts(arena) == facts, "the refusal changed no offer, version, budget, RNG or run fact")
	# Keyboard cannot reach the disabled button: Down from the last card wraps.
	menu.choices[2].grab_focus()
	await tap_key(KEY_DOWN)
	check(focused_card(menu) == 0 and not button.has_focus(), "Down from the last card wraps to the first (no disabled stop)")
	# A deliberate choice afterwards is the only rank award.
	await seconds(0.3)
	var pick: StringName = lu.current_offer[1]
	var rank_before := upgrades.get_rank(pick)
	menu.choices[1].pressed.emit()
	await frames(3)
	check(upgrades.get_rank(pick) == rank_before + 1 and upgrades.get_total_ranks() == 1 and int(lu.upgrades_claimed) == 1
		and int(arena.run_state.pending_level_ups) == 0 and int(arena.flow_state) == FLOW_PLAYING,
		"choosing after three rerolls applies exactly one rank from the new offer")
	check(int(arena.run_state.total_xp) == int(facts.total_xp) and int(arena.run_state.level) == int(facts.level),
		"rerolls and the choice never changed XP or the character level")
	check(int(lu.rerolls_left) == 0, "the spent budget is not refunded by choosing")
	await to_title()


# ----------------------------------------------------------------- versions --

func _test_versioned_callbacks() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	var upgrades: UpgradeState = arena.player.upgrades
	var candidates := select_fixture(arena, 4)
	check(candidates.size() == 4, "fixture: exactly four eligible ranks (%s)" % str(candidates))
	if candidates.size() != 4:
		await to_title()
		return
	var shown: Array[StringName] = [candidates[0], candidates[1], candidates[2]]
	check(await open_level_up(arena, shown), "the small-pool offer opens")
	var old_version: int = lu.offer_version
	var old_cards: Array[Callable] = []
	for slot in range(3):
		old_cards.append(menu.get_card_callback(slot))
	var old_reroll: Callable = menu.get_reroll_callback()
	await press_reroll(menu)
	var fresh: Array[StringName] = lu.current_offer.duplicate()
	check(int(lu.rerolls_left) == 2 and fresh.has(candidates[3]) and overlap(fresh, shown) == 2,
		"small pool: the new card plus two retained IDs (%s)" % str(fresh))
	var retained: StringName = &""
	for id in shown:
		if fresh.has(id):
			retained = id
			break
	var old_slot := shown.find(retained)
	var new_slot := fresh.find(retained)
	check(retained != &"" and int(lu.offer_version) > old_version, "a retained ID exists under a NEW version")
	await seconds(0.3)
	var facts := run_facts(arena)
	var frozen := controller_facts(arena)
	var stale: int = menu.rejected_stale
	var rejected: int = lu.rejected_choices
	for callback in old_cards:
		callback.call()
	await frames(2)
	check(int(menu.rejected_stale) == stale + 3 and run_facts(arena) == facts and controller_facts(arena) == frozen,
		"all three OLD card callbacks are refused (incl. the retained ID's slot %d)" % old_slot)
	old_reroll.call()
	old_reroll.call()
	await frames(2)
	check(int(menu.rejected_stale) == stale + 5 and controller_facts(arena) == frozen, "the OLD reroll callback cannot re-reroll")
	menu.upgrade_chosen.emit(retained, old_version)
	await frames(2)
	check(int(lu.rejected_choices) == rejected + 1 and run_facts(arena) == facts and int(lu.offer_version) == int(frozen.version),
		"the retained ID with the OLD version is refused by the controller (ID membership is not enough)")
	var rerolls_rejected: int = lu.rejected_rerolls
	check(not bool(lu.reroll(old_version)) and StringName(lu.last_reroll_rejection) == &"stale"
		and int(lu.rejected_rerolls) == rerolls_rejected + 1 and controller_facts(arena) == frozen,
		"a stale controller reroll is refused without budget or RNG")
	menu.upgrade_chosen.emit(retained)
	await frames(2)
	check(run_facts(arena) == facts, "an unversioned menu emission is refused")
	# The CURRENT callback of the same ID works.
	await seconds(0.3)
	var rank_before := upgrades.get_rank(retained)
	menu.get_card_callback(new_slot).call()
	await frames(3)
	check(upgrades.get_rank(retained) == rank_before + 1 and int(lu.upgrades_claimed) == 1,
		"the CURRENT callback of the retained card applies exactly one rank")
	await to_title()


func _test_no_alternative() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	var candidates := select_fixture(arena, 3)
	check(candidates.size() == 3, "fixture: exactly three eligible ranks (%s)" % str(candidates))
	check(await open_level_up(arena, candidates), "the complete-pool offer opens")
	var button: Button = menu.reroll_button
	check(button.disabled and button.visible and button.focus_mode == Control.FOCUS_NONE and button.text == "Reroll (3)",
		"no alternative: the button is visible, disabled, shows the untouched budget")
	check(menu.get_header_text().contains("Reroll unavailable: no other upgrade can be offered."),
		"no alternative: the header explains why")
	check(focused_card(menu) == 0, "no alternative: focus rests on a card")
	var facts := run_facts(arena)
	var frozen := controller_facts(arena)
	await press_reroll(menu)
	check(controller_facts(arena) == frozen and run_facts(arena) == facts, "pressing the disabled button changes nothing")
	check(not bool(lu.reroll(int(lu.offer_version))) and StringName(lu.last_reroll_rejection) == &"no_alternative"
		and controller_facts(arena) == frozen, "a direct reroll is refused before any random draw")
	await to_title()


func _test_mastery_only() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	var upgrades: UpgradeState = arena.player.upgrades
	for id in FIVE:
		upgrades.ranks[id] = upgrades.get_definition(id).max_rank
		upgrades.history.append(id)
	upgrades.refresh_stats()
	check(upgrades.is_build_complete(), "fixture: MAX LEVEL build")
	var reroll_state: int = lu.reroll_rng.state
	check(await open_level_up(arena), "the MAX LEVEL level-up opens")
	var mastery: Array[StringName] = [MASTERY]
	check(lu.current_offer == mastery and menu.layout.status_label.text == "MAX LEVEL", "the offer is Dune Mastery alone")
	check(menu.reroll_button.disabled and StringName(lu.get_reroll_status().reason) == &"no_alternative"
		and menu.get_header_text().contains("Reroll unavailable"), "Mastery-only: reroll disabled with its reason")
	check(not bool(lu.reroll(int(lu.offer_version))) and int(lu.rerolls_left) == 3 and int(lu.reroll_rng.state) == reroll_state
		and lu.current_offer == mastery, "Mastery-only: no budget and no RNG consumed")
	await to_title()


# -------------------------------------------------------------------- input --

func _test_input_safety() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	# Out of the modal (PLAYING): nothing, not even a redraw.
	var presents: int = menu.present_count
	var frozen := controller_facts(arena)
	check(not bool(lu.reroll(int(lu.offer_version))) and StringName(lu.last_reroll_rejection) == &"inactive"
		and controller_facts(arena) == frozen and int(menu.present_count) == presents, "PLAYING: a reroll request is ignored")
	menu.reroll_requested.emit(int(lu.offer_version))
	check(controller_facts(arena) == frozen, "PLAYING: a late menu reroll signal is ignored")
	# Held attack when the modal opens: no reroll until released.
	Input.action_press(&"shoot")
	check(await open_level_up(arena, [], 2), "two queued levels open the modal")
	var unarmed: int = menu.rejected_unarmed
	frozen = controller_facts(arena)
	await press_reroll(menu)
	check(controller_facts(arena) == frozen and int(menu.rejected_unarmed) > unarmed, "a held shot blocks the reroll even after the delay")
	Input.action_release(&"shoot")
	await frames(3)
	# Same-frame double press: exactly one reroll; the second is unarmed.
	await seconds(0.3)
	unarmed = menu.rejected_unarmed
	menu.reroll_button.pressed.emit()
	menu.reroll_button.pressed.emit()
	await frames(2)
	check(int(lu.rerolls_used) == 1 and int(menu.rejected_unarmed) == unarmed + 1, "a double press spends exactly one reroll")
	# Immediately after a reroll the new identity is not armed yet.
	frozen = controller_facts(arena)
	menu.reroll_button.pressed.emit()
	menu.choices[0].pressed.emit()
	await frames(2)
	check(controller_facts(arena) == frozen and int(lu.upgrades_claimed) == 0, "the re-armed offer refuses an instant reroll or pick")
	# Confirm held through a reroll: the NEW cards cannot be auto-picked.
	await seconds(0.3)
	Input.action_press(&"ui_accept")
	menu.reroll_button.pressed.emit()
	await frames(2)
	check(int(lu.rerolls_used) == 2, "the deliberate second reroll succeeds")
	await seconds(0.4)
	menu.choices[0].pressed.emit()
	await frames(2)
	check(int(lu.upgrades_claimed) == 0 and int(arena.run_state.pending_level_ups) == 2,
		"a confirm held across the reroll cannot pick a new card")
	Input.action_release(&"ui_accept")
	await frames(3)
	menu.choices[0].pressed.emit()
	await frames(3)
	check(int(lu.upgrades_claimed) == 1 and int(arena.run_state.pending_level_ups) == 1, "after release one card is chosen")
	check(int(arena.flow_state) == FLOW_UPGRADE and int(lu.rerolls_left) == 1, "the queued level keeps the shared budget (1 left)")
	# A result ends the modal: late requests are inert.
	arena.finish_run(false)
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and not menu.visible, "a result replaces the choice")
	frozen = controller_facts(arena)
	var facts := run_facts(arena)
	check(not bool(lu.reroll(int(lu.offer_version))) and controller_facts(arena) == frozen, "after the result a reroll is refused")
	menu.get_reroll_callback().call()
	menu.get_card_callback(0).call()
	await frames(2)
	check(controller_facts(arena) == frozen and run_facts(arena) == facts, "after the result menu callbacks award nothing")
	await to_title()


# --------------------------------------------------------------- navigation --

func _test_navigation_and_locales() -> void:
	var arena: Node = await new_arena(REAPER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	var offer: Array[StringName] = [&"heavy_slash", &"long_reach", &"sharpened_edge"]
	check(await open_level_up(arena, offer), "the Reaper offer opens")
	var button: Button = menu.reroll_button
	gi._on_keyboard_mouse_activity()
	await seconds(0.3)
	# Keyboard: cards -> button -> wrap; sides locked on the button.
	menu.choices[2].grab_focus()
	await tap_key(KEY_DOWN)
	check(button.has_focus(), "Down from the last card reaches the reroll button")
	await tap_key(KEY_DOWN)
	check(focused_card(menu) == 0, "Down from the button wraps to the first card")
	await tap_key(KEY_UP)
	check(button.has_focus(), "Up from the first card wraps to the button")
	await tap_key(KEY_LEFT)
	await tap_key(KEY_RIGHT)
	check(button.has_focus(), "Left/Right never leave the button (no focus behind the modal)")
	await tap_key(KEY_ENTER)
	check(int(lu.rerolls_used) == 1 and button.has_focus() and button.text == "Reroll (2)", "Enter on the button rerolls; focus stays")
	# Controller: D-pad and A.
	gi._on_pad_activity(PAD)
	await seconds(0.3)
	await tap_pad(JOY_BUTTON_DPAD_UP)
	check(focused_card(menu) == 2, "D-pad Up from the button reaches the last card")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(button.has_focus(), "D-pad Down returns to the button")
	await tap_pad(JOY_BUTTON_A)
	check(int(lu.rerolls_used) == 2 and button.text == "Reroll (1)", "controller A on the button rerolls")
	# Live prompt families: the footer glyphs, never bracketed text.
	var confirm: PromptGlyph = menu.layout.confirm_bar.get_glyphs()[0]
	gi.set_prompt_family(&"playstation")
	await frames(3)
	check(confirm.get_symbol() == "cross", "PlayStation: the Cross glyph confirms")
	gi.set_prompt_family(&"xbox")
	await frames(3)
	check(confirm.get_label_text() == "A", "Xbox: A confirms")
	for text in [button.text, button.tooltip_text, menu.get_header_text()]:
		check(not String(text).contains("[Cross]") and not String(text).contains("[A]") and not String(text).contains("[Enter]"),
			"no bracketed button name in '%s'" % String(text).left(40))
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	await frames(2)
	# Languages: same offer, version and budget; translated count.
	var frozen := controller_facts(arena)
	var presents: int = menu.present_count
	var expected := {"en": "Reroll (1)", "de": "Neu würfeln (1)", "pl": "Losuj ponownie (1)"}
	for locale: String in ["de", "pl", "en"]:
		gl.set_locale_now(locale)
		await frames(3)
		check(button.text == String(expected[locale]) and not button.tooltip_text.contains("{"),
			"%s: '%s' (%s)" % [locale, expected[locale], button.text])
	check(controller_facts(arena) == frozen and int(menu.present_count) == presents, "language switches never reroll or re-present")
	# Mouse: a real click on the button.
	await seconds(0.3)
	await click(button)
	check(int(lu.rerolls_used) == 3 and button.disabled and focused_card(menu) >= 0,
		"a mouse click rerolls; the exhausted button drops the focus to a card")
	for locale: String in ["de", "pl"]:
		gl.set_locale_now(locale)
		await frames(3)
		var reason: String = LocText.translate("No free rerolls left this run.")
		check(reason != "No free rerolls left this run." and menu.get_header_text().contains(reason),
			"%s: the exhausted reason is translated (%s)" % [locale, reason])
	gl.set_locale_now("en")
	await frames(2)
	await to_title()


# ---------------------------------------------------------------- run scope --

func _test_run_scope() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	var first_controller: int = lu.get_instance_id()
	check(await open_level_up(arena, [], 3), "three queued levels open")
	await press_reroll(menu)
	var version: int = lu.offer_version
	var generated: int = lu.offers_generated
	await seconds(0.3)
	menu.choices[0].pressed.emit()
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE and int(lu.offer_version) > version and int(lu.offers_generated) == generated + 1
		and int(menu.offer_version) == int(lu.offer_version), "the next queued level is a new draw with a new identity")
	check(int(lu.rerolls_left) == 2 and menu.reroll_button.text == "Reroll (2)", "queued levels share the run budget (2 left)")
	await press_reroll(menu)
	await seconds(0.3)
	menu.choices[0].pressed.emit()
	await frames(3)
	await seconds(0.3)
	menu.choices[0].pressed.emit()
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and int(lu.rerolls_left) == 1, "after the queue: one reroll left, PLAYING")
	# A reward chest's bonus level opens the SAME level-up modal and budget.
	paused = false
	var chests: Node = arena.reward_chests
	var point: Vector3 = arena.player.global_position + Vector3(1.5, 0.0, 0.0)
	var id: int = chests.model.reserve("reroll:chest", &"test", arena.get_area_id(), point, {"levels": 1})
	if id > 0 and chests.model.mark_placed(id, point):
		chests._build_node(id, point)
	root.gui_release_focus()
	check(bool(chests.try_open()), "a level chest opens")
	# REWARD PRESENTATION (flow change only): the chest's reveal comes first;
	# its real Continue opens the same level-up menu.
	RevealFixture.settle(arena)
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE and int(lu.rerolls_left) == 1 and menu.reroll_button.text == "Reroll (1)"
		and not menu.reroll_button.disabled, "the chest level-up shows the shared budget (1 left), not a new three")
	await press_reroll(menu)
	check(int(lu.rerolls_left) == 0 and menu.reroll_button.disabled, "the chest level-up spends the last shared reroll")
	await seconds(0.3)
	menu.choices[0].pressed.emit()
	await frames(3)
	# Travel to the Cistern keeps the controller and its (spent) budget.
	paused = false
	arena.travel.debug_enabled = true
	root.gui_release_focus()
	check(bool(arena.travel.debug_travel_now(true)), "travel to the Cistern starts")
	await frames(8)
	check(arena.get_area_id() == &"cistern" and arena.level_ups.get_instance_id() == first_controller and int(lu.rerolls_left) == 0,
		"travel keeps the same controller and budget")
	check(await open_level_up(arena), "a Cistern level-up opens")
	check(menu.reroll_button.disabled and menu.reroll_button.text == "Reroll (0)"
		and menu.get_header_text().contains("No free rerolls left this run."), "the Cistern level-up shows the exhausted budget")
	await seconds(0.3)
	menu.choices[0].pressed.emit()
	await frames(3)
	# A fresh run resets the budget.
	await to_title()
	var fresh: Node = await new_arena(GUNSLINGER)
	check(fresh.level_ups.get_instance_id() != first_controller and int(fresh.level_ups.rerolls_left) == 3
		and int(fresh.level_ups.rerolls_used) == 0,
		"a fresh run starts again with three rerolls")
	await to_title()


func _test_survival_mode() -> void:
	var arena: Node = await new_arena(GUNSLINGER, MODE_SURVIVAL)
	var lu: Node = arena.level_ups
	var menu: Control = arena.upgrade_menu
	check(await open_level_up(arena), "Timed Survival level-up opens")
	var offers_ok: bool = not bool(lu.current_offer.has(INSIGHT_CARD))
	for step in range(3):
		await press_reroll(menu)
		if lu.current_offer.has(INSIGHT_CARD) or not all_eligible(arena.player.upgrades, lu.current_offer):
			offers_ok = false
	check(int(lu.rerolls_used) == 3 and offers_ok, "Timed Survival: three rerolls, never Dune Sight, always eligible")
	await to_title()


func _test_other_families() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var buttons: Array = arena.find_children("RerollButton", "", true, false)
	check(buttons.size() == 1 and arena.upgrade_menu.is_ancestor_of(buttons[0]), "exactly one RerollButton: the level-up menu's")
	var slots_ok := true
	var slot_count := 0
	for slot: Node in arena.find_children("RerollSlot", "", true, false):
		slot_count += 1
		if arena.upgrade_menu.is_ancestor_of(slot):
			continue
		var control := slot as Control
		if control == null or control.visible or control.get_child_count() != 0 or control.focus_mode != Control.FOCUS_NONE:
			slots_ok = false
			print("  reroll slot in use: ", slot.get_path())
	check(slot_count >= 3 and slots_ok, "oasis, mutation and other modal slots stay empty, hidden, unfocusable (%d slots)" % slot_count)
	check(not arena.oasis_menu.has_signal("reroll_requested") and not arena.mutation.menu.has_signal("reroll_requested")
		and not arena.discovery.menu.has_signal("reroll_requested"), "oasis, mutation and discovery menus offer no reroll request")
	await to_title()
