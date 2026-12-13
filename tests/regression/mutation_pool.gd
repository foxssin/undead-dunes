extends SceneTree

# ---------------------------------------------------------------------------
# MUTATION POOL (V2): permanent mutations until the run ends, at most three
# distinct, offered after HEALING infection episodes 1, 3 and 6.
#
#   definitions   eight stable IDs in catalog order, every approved value,
#                 a gain AND a cost per card, EN/DE/PL names, empty artwork
#   factors       every definition alone (healthy and infected), the approved
#                 additive examples and ALL 92 bounded sets of 1..3 against
#                 an independent sum, order and duplicate invariance
#   weapon        damage x (1 + sum) after split/caps, rate through the
#                 interval division and the existing floor, Desert Hunter
#                 afterwards (1.15 x 1.25 = 1.4375) without drift, near/far
#                 per-hit damages, Hot Barrel / Double Blast copies
#   run state     36 s and 6 s, 42 s above 30 s, minimum floor, Scar Armour
#                 immunity order with the Oasis Ward (exactly once, no
#                 stacking), running timers never rewritten, Plague Core
#                 condition signals
#   milestones    prophylaxis, worsened hits, episodes 1/3/6 only on HEAL,
#                 decline (Human) and later choice, mutated decline, frozen
#                 seeded offers (global RNG untouched), stale tokens, retained
#                 IDs, duplicates, shorter pools, no useful option without a
#                 lock, the cap, commit-time usefulness without reroll,
#                 identity signal once
#   usefulness    a temporary rate blessing never hides a permanent gain; a
#                 pure rate card at a DURABLE floor is not useful (test-only
#                 weapon copy, shared data untouched)
#   snapshot      version 2 round trip, version-1 adapter, malformed data
#   shards        Crystal Veins 1.75 -> 3.75 m, Resonance stays 7 m, no Cure
#                 attraction, +10% collected XP with exact fractional carry,
#                 composition with the Oasis perk (35%), 250,000 XP claims,
#                 conservation, bonus levels never boosted
#   real arena    the whole 1/3/6 flow through the real modal (arming, held
#                 input, locale/resize without reroll, stale tokens, decline,
#                 HUD lines, Skills N/5 and rerolls untouched, upgrade RNG
#                 untouched), travel keeps the pool, Restart resets it
#   real hits     Gunslinger near/far, moving player, Pierce, Ricochet,
#                 Plague snapshot in flight; Scattergunner pellets sharing the
#                 budget, Heavy Impact (Arm scales it, Predatory does not);
#                 Desert Reaper multi-target swing near/far with bleed
#                 inheritance
#   walking/rate  legs + crystal 1.15, blessing afterwards, the cooldown floor
#                 across a blessing's expiry
#   modal layout  first show, locale switches, repeated resizes both ways and
#                 all four focus targets keep the whole panel on the canvas
#   previews      truthful current before -> after with real Desert Hunter,
#                 Swift Sands, Soul Harvest (walking cap), Sun's Fury at the
#                 floor, owned Predatory and Plague scenarios; the permanent
#                 values only in a labelled row; redraws never reroll
#
# The Oasis XP key is a literal asserted against the composed Shard
# controller (no compile-time MutationShardController dependency here).
#
# All four persistence leases; the real input/locale/audio/profile files are
# compared by SHA-256 before and after. Fixed seeds everywhere.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/mutation_pool.gd
# Prints "MUTATION POOL checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DESERT_HUNTER := "res://data/blessings/desert_hunter.tres"
const SWIFT_SANDS := "res://data/blessings/swift_sands.tres"
const SUNS_FURY := "res://data/blessings/suns_fury.tres"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_MUTATION := 7
const SEED := 4242
const IDS: Array[StringName] = [&"infected_arm", &"mutated_legs", &"fevered_body", &"crystal_veins",
	&"scar_armour", &"unstable_metabolism", &"predatory_hunger", &"plague_core"]
const FIELDS := ["damage_delta", "attack_rate_delta", "move_delta", "infection_duration_delta", "hit_penalty_add",
	"hit_immunity_add", "shard_radius_add", "shard_xp_percent", "near_damage_delta", "far_damage_delta", "near_radius",
	"infected_damage_delta", "infected_move_delta", "healthy_attack_rate_delta"]
const APPROVED := {
	&"infected_arm": {"damage_delta": 0.3, "attack_rate_delta": -0.15},
	&"mutated_legs": {"move_delta": 0.25, "infection_duration_delta": -0.2},
	&"fevered_body": {"attack_rate_delta": 0.25, "damage_delta": -0.15},
	&"crystal_veins": {"shard_radius_add": 2.0, "shard_xp_percent": 10, "move_delta": -0.1},
	&"scar_armour": {"hit_immunity_add": 1.0, "hit_penalty_add": -2.0, "move_delta": -0.15},
	&"unstable_metabolism": {"infection_duration_delta": 0.4, "hit_penalty_add": 3.0},
	&"predatory_hunger": {"near_damage_delta": 0.3, "far_damage_delta": -0.15, "near_radius": 3.0},
	&"plague_core": {"infected_damage_delta": 0.25, "infected_move_delta": 0.15, "healthy_attack_rate_delta": -0.1},
}
# Test bootstrap seam: this --script entry point must NOT name the global
# MutationShardController class statically. Doing so compiles the controller
# before the GameAudio autoload symbol exists ("Identifier not found:
# GameAudio"), which then breaks Arena composition. The documented key is used
# as a literal and asserted against the composed runtime controller's own
# constant (see oasis_source()).
const OASIS_SOURCE_KEY := &"oasis_blessing"

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var captured: Array = []


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(duration_seconds: float) -> int:
	return int(ceilf(duration_seconds * float(Engine.physics_ticks_per_second)))


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var hashes := {}
	for path: String in PERSISTED:
		hashes[path] = FileAccess.get_sha256(path)
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_definitions()
	_test_individual_factors()
	_test_all_combinations()
	_test_weapon_factors()
	_test_run_state_rules()
	_test_milestones_model()
	_test_offer_purity()
	_test_shorter_pools_and_cap()
	_test_usefulness_rule()
	_test_snapshot()
	_test_shard_model()
	_test_presentation_model()
	await _test_arena_flow()
	await _test_travel_and_restart()
	await _test_gunslinger_hits()
	await _test_scattergunner_hits()
	await _test_reaper_hits()
	await _test_walk_rate_blessing()
	await _test_truthful_previews()
	await _test_shards_arena()
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	for path: String in PERSISTED:
		check(FileAccess.get_sha256(path) == String(hashes[path]), "real persisted file untouched: %s" % path)
	await create_timer(0.3, true, false, true).timeout
	print("MUTATION POOL checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"ui_accept", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func character(index: int) -> CharacterDefinition:
	return load("res://scripts/characters/character_catalog.gd").get_definition(index)


func owning(ids: Array) -> MutationState:
	var state := MutationState.new()
	var names: Array = []
	for id: Variant in ids:
		names.append(String(id))
	state.restore_snapshot({"version": 2, "owned": names})
	return state


func run_state_owning(ids: Array) -> RunState:
	var state := RunState.new()
	var names: Array = []
	for id: Variant in ids:
		names.append(String(id))
	state.mutations.restore_snapshot({"version": 2, "owned": names})
	return state


func same_factors(a: Dictionary, b: Dictionary) -> bool:
	# Summation order may change the last float bit; compare with tolerance.
	if a.size() != b.size():
		return false
	for key: Variant in a.keys():
		if not b.has(key) or not near(float(a[key]), float(b[key]), 0.000001):
			return false
	return true


func raw_sum(ids: Array, field: String) -> float:
	var total := 0.0
	for id: Variant in ids:
		total += float(MutationState.get_definition(StringName(id)).get(field))
	return total


func number_token_at(text: String, token: String) -> int:
	# Index of `token` as a WHOLE number in `text`, or -1: the character before
	# it is no digit / decimal separator, and after it comes neither a digit nor
	# a separator followed by a digit (so "1260,0", "260,05" or "260,0,5" never
	# count). Used for the localized decimal-comma damage previews.
	var at := text.find(token)
	while at >= 0:
		var end := at + token.length()
		var before_ok := at == 0 or not (text[at - 1] in "0123456789.,")
		var after_ok := end >= text.length() or not (text[end] in "0123456789")
		if after_ok and end + 1 < text.length() and text[end] in ".," and text[end + 1] in "0123456789":
			after_ok = false
		if before_ok and after_ok:
			return at
		at = text.find(token, at + 1)
	return -1


func heal_episode_model(state: RunState) -> void:
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 0.0
	state.collect_cure()


func new_arena(character_index: int, mode: int = 0) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 20.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path),
		{"health_multiplier": health_multiplier, "xp_reward": 0}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		if "screen_check_override" in enemy:
			enemy.set("screen_check_override", 0)
	return enemy


func runtime_constant(instance: Object, constant_name: String) -> Variant:
	# Reads a constant from an ALREADY COMPOSED runtime instance's script
	# (no compile-time dependency on its global class).
	if instance == null or instance.get_script() == null:
		return null
	var constants: Dictionary = (instance.get_script() as Script).get_script_constant_map()
	for key: Variant in constants.keys():
		if String(key) == constant_name:
			return constants[key]
	return null


func oasis_source(arena: Node) -> StringName:
	var runtime: Variant = runtime_constant(arena.shards, "OASIS_BONUS_SOURCE")
	check(runtime is StringName and runtime == OASIS_SOURCE_KEY,
		"the literal Oasis bonus key matches the composed Shard controller's OASIS_BONUS_SOURCE (%s)" % str(runtime))
	return OASIS_SOURCE_KEY


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func give(arena: Node, id: StringName, ranks: int) -> bool:
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func own_in_arena(arena: Node, ids: Array) -> void:
	var names: Array = []
	for id: Variant in ids:
		names.append(String(id))
	arena.run_state.mutations.restore_snapshot({"version": 2, "owned": names,
		"infected": arena.run_state.is_infected()})


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func fire(arena: Node, direction: Vector3, payload: AttackPayload) -> Node3D:
	var hero: Node3D = arena.player
	arena.combat.spawn_bullet(hero.global_position + Vector3.UP * 0.9, direction, payload, false)
	return arena.bullets.get_child(arena.bullets.get_child_count() - 1) as Node3D


func heal_episode(arena: Node) -> void:
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_INFECTED, "episode %d starts genuinely" % (state.infection_episode + 1))
	state.immunity_remaining = 1.0e6
	check(state.collect_cure() == RunState.PICKUP_HEALED, "episode %d healed by a real Cure pickup" % state.infection_episode)
	arena.notify_infection_cleared()
	await frames(4)


func visible_cards(menu: Control) -> Array:
	var result: Array = []
	for card: Variant in menu.choices:
		if card is ChoiceCard and (card as ChoiceCard).visible:
			result.append(card)
	return result


func check_modal_layout(menu: Control, label: String) -> void:
	# The REAL settled modal (coordinator item 2): the full panel rect, header
	# and footer inside the actual canvas WITH the outer margin, the panel
	# centred on the canvas (not on a stale container), every card line at its
	# full wrapped height and a readable physical size.
	var layout: ChoiceModalLayout = menu.layout
	var canvas_size: Vector2 = menu.get_viewport_rect().size
	var canvas := Rect2(Vector2.ZERO, canvas_size)
	var inner := canvas.grow(1.0 - ChoiceModalLayout.OUTER_MARGIN)
	var panel_rect: Rect2 = menu.get_panel().get_global_rect()
	check(canvas.grow(1.0).encloses(panel_rect) and inner.encloses(panel_rect),
		"%s: the whole panel lies inside the canvas with the outer margin (%s in %s)" % [label, panel_rect, canvas])
	check(canvas.grow(1.0).encloses(layout.header.get_global_rect()) and canvas.grow(1.0).encloses(layout.footer.get_global_rect())
		and layout.prompt_bar.is_visible_in_tree() and layout.confirm_bar.is_visible_in_tree(),
		"%s: header and prompt footer entirely on screen" % label)
	var centred := ChoiceModalLayout.panel_target_position(canvas_size, panel_rect.size)
	check(panel_rect.position.distance_to(centred) <= 1.0, "%s: the panel is centred on the canvas (%s vs %s)"
		% [label, panel_rect.position, centred])
	var shrink := float(root.size.y) / maxf(canvas_size.y, 1.0)
	var lines_ok := true
	var readable := true
	for card: ChoiceCard in visible_cards(menu):
		var card_rect := card.get_global_rect().grow(1.0)
		for text_control: Label in card.get_text_controls():
			var rect := text_control.get_global_rect()
			if text_control.text.is_empty() or not card_rect.encloses(rect) \
					or rect.size.y + 1.0 < text_control.get_combined_minimum_size().y:
				lines_ok = false
			if float(text_control.get_theme_font_size("font_size")) * shrink < 9.5:
				readable = false
	check(lines_ok and readable, "%s: every condition/drawback row is shown at full height and readable size" % label)


func check_all_focus(menu: Control, label: String) -> void:
	# Each of the four focus targets (three offers + the decline card) scrolls
	# fully into the bounded card column while the panel stays on screen.
	var layout: ChoiceModalLayout = menu.layout
	var reachable := true
	var cards := visible_cards(menu)
	for card: ChoiceCard in cards:
		card.grab_focus()
		await frames(3)
		if not layout.scroll.get_global_rect().grow(1.0).encloses(card.get_global_rect()) or not card.has_focus():
			reachable = false
	check(cards.size() == 4 and reachable, "%s: all four focus targets scroll fully into view" % label)
	check_modal_layout(menu, label + " after focus/scroll")
	if not cards.is_empty():
		(cards[0] as ChoiceCard).grab_focus()
		await frames(3)


# --------------------------------------------------------- definitions --

func _test_definitions() -> void:
	check(MutationState.DEFINITIONS.size() == 8, "eight mutation definitions")
	for index in range(IDS.size()):
		var definition: MutationDefinition = MutationState.DEFINITIONS[index]
		var id := IDS[index]
		check(definition.id == id and MutationState.get_definition(id) == definition, "stable id and catalog order: %s" % id)
		check(definition.artwork == null, "%s: no artwork (empty Inspector frame kept)" % id)
		var expected: Dictionary = APPROVED[id]
		var exact := true
		for field: String in FIELDS:
			if not near(float(definition.get(field)), float(expected.get(field, 0.0))):
				exact = false
		check(exact, "%s: exactly the approved values" % id)
		var lines: Array = []
		var tones: Array = []
		MutationState.effect_lines(definition, lines, tones)
		check(tones.has(MutationState.TONE_GOOD) and tones.has(MutationState.TONE_BAD) and lines.size() == tones.size(),
			"%s: shows at least one gain and one visible cost" % id)
		for locale in ["de", "pl"]:
			gl.set_locale_now(locale)
			check(LocText.translate(definition.display_name) != definition.display_name
				and LocText.translate(definition.description) != definition.description, "%s: %s name and description" % [id, locale])
		gl.set_locale_now("en")
	check(MutationState.MAX_OWNED == 3 and MutationState.MILESTONE_EPISODES == [1, 3, 6], "cap 3, milestones after episodes 1/3/6")
	check(MutationState.get_definition(&"plague_core").has_condition() and MutationState.get_definition(&"predatory_hunger").has_distance_rule()
		and not MutationState.get_definition(&"infected_arm").has_condition(), "conditional and distance rules are declared by data")


func _test_individual_factors() -> void:
	var table := {
		&"infected_arm": [{"damage": 1.3, "rate": 0.85}, {"damage": 1.3, "rate": 0.85}],
		&"mutated_legs": [{"move": 1.25, "duration": 0.8}, {"move": 1.25, "duration": 0.8}],
		&"fevered_body": [{"rate": 1.25, "damage": 0.85}, {"rate": 1.25, "damage": 0.85}],
		&"crystal_veins": [{"move": 0.9, "shard_radius_add": 2.0, "shard_xp_percent": 10}, {"move": 0.9}],
		&"scar_armour": [{"move": 0.85, "hit_penalty_add": -2.0, "hit_immunity_add": 1.0}, {"move": 0.85}],
		&"unstable_metabolism": [{"duration": 1.4, "hit_penalty_add": 3.0}, {"duration": 1.4}],
		&"predatory_hunger": [{"damage": 1.0, "damage_near": 1.3, "damage_far": 0.85, "near_radius": 3.0},
			{"damage": 1.0, "damage_near": 1.3, "damage_far": 0.85}],
		&"plague_core": [{"damage": 1.0, "move": 1.0, "rate": 0.9}, {"damage": 1.25, "move": 1.15, "rate": 1.0}],
	}
	for id: StringName in IDS:
		for condition in [false, true]:
			var combined := MutationState.combine([id], condition)
			var expected: Dictionary = (table[id] as Array)[1 if condition else 0]
			var ok := true
			for key: String in expected.keys():
				if not near(float(combined[key]), float(expected[key])):
					ok = false
			check(ok, "%s (%s): %s" % [id, "infected" if condition else "healthy", str(combined)])
	var neutral := MutationState.combine([], false)
	check(near(float(neutral.damage), 1.0) and near(float(neutral.rate), 1.0) and near(float(neutral.move), 1.0)
		and near(float(neutral.duration), 1.0) and near(float(neutral.hit_penalty_add), 0.0) and int(neutral.shard_xp_percent) == 0,
		"no mutation is neutral")


func _test_all_combinations() -> void:
	# All 8 + 28 + 56 = 92 bounded sets, both conditions, against an
	# independent raw-data sum (never sequential multiplication).
	var sets: Array = []
	for a in range(IDS.size()):
		sets.append([IDS[a]])
		for b in range(a + 1, IDS.size()):
			sets.append([IDS[a], IDS[b]])
			for c in range(b + 1, IDS.size()):
				sets.append([IDS[a], IDS[b], IDS[c]])
	check(sets.size() == 92, "92 bounded combinations")
	var bad := 0
	for ids: Array in sets:
		for condition in [false, true]:
			var combined := MutationState.combine(ids, condition)
			var damage := 1.0 + raw_sum(ids, "damage_delta") + (raw_sum(ids, "infected_damage_delta") if condition else 0.0)
			var rate := 1.0 + raw_sum(ids, "attack_rate_delta") + (0.0 if condition else raw_sum(ids, "healthy_attack_rate_delta"))
			var move := 1.0 + raw_sum(ids, "move_delta") + (raw_sum(ids, "infected_move_delta") if condition else 0.0)
			var duration := 1.0 + raw_sum(ids, "infection_duration_delta")
			var near_value := damage + raw_sum(ids, "near_damage_delta")
			var far_value := damage + raw_sum(ids, "far_damage_delta")
			var reversed: Array = ids.duplicate()
			reversed.reverse()
			var doubled: Array = ids.duplicate()
			doubled.append_array(ids)
			if not (near(float(combined.damage), damage) and near(float(combined.rate), rate) and near(float(combined.move), move)
					and near(float(combined.duration), duration) and near(float(combined.damage_near), near_value)
					and near(float(combined.damage_far), far_value)
					and near(float(combined.hit_penalty_add), raw_sum(ids, "hit_penalty_add"))
					and near(float(combined.hit_immunity_add), raw_sum(ids, "hit_immunity_add"))
					and near(float(combined.shard_radius_add), raw_sum(ids, "shard_radius_add"))
					and int(combined.shard_xp_percent) == int(raw_sum(ids, "shard_xp_percent"))
					and same_factors(MutationState.combine(reversed, condition), combined)
					and same_factors(MutationState.combine(doubled, condition), combined)):
				bad += 1
				print("  combination mismatch: %s infected=%s %s" % [str(ids), condition, str(combined)])
	check(bad == 0, "every bounded combination equals neutral 1 + summed deltas, order/duplicate independent")
	# The approved examples.
	check(near(float(MutationState.combine([&"mutated_legs", &"crystal_veins"], false).move), 1.15), "legs +25 and crystal -10 -> walking 1.15")
	var arm_fever := MutationState.combine([&"infected_arm", &"fevered_body"], false)
	check(near(float(arm_fever.damage), 1.15) and near(float(arm_fever.rate), 1.1), "arm +30 / fever -15 -> damage 1.15; rate 0.85 + 0.25 -> 1.10")
	check(near(float(MutationState.combine([&"mutated_legs", &"unstable_metabolism"], false).duration), 1.2), "legs -20 + metabolism +40 -> 1.2")
	check(near(float(MutationState.combine([&"scar_armour", &"unstable_metabolism"], false).hit_penalty_add), 1.0), "armour -2 + metabolism +3 -> +1")
	var hunter := MutationState.combine([&"infected_arm", &"predatory_hunger", &"plague_core"], true)
	check(near(float(hunter.damage), 1.55) and near(float(hunter.damage_near), 1.85) and near(float(hunter.damage_far), 1.4),
		"arm + plague (infected) + predatory: 1.55 neutral, 1.85 near, 1.40 far")


# -------------------------------------------------------------- weapon --

func _test_weapon_factors() -> void:
	for index in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var definition := character(index)
		var weapon := definition.weapon
		var interval_floor := maxf(weapon.minimum_interval, WeaponStats.HARD_MIN_INTERVAL)
		var upgrades := UpgradeState.new(definition)
		var base := WeaponStats.build(weapon, {}, upgrades.pool)
		var mixed := upgrades.build_stats_with_mutations([&"infected_arm", &"fevered_body"], false)
		check(near(mixed.damage, base.damage * 1.15) and near(mixed.interval, maxf(interval_floor, base.interval / 1.1)),
			"%s: arm + fever = damage x1.15 and interval / 1.10 with the floor" % definition.id)
		var arm := upgrades.build_stats_with_mutations([&"infected_arm"], false)
		check(near(arm.interval, base.interval / 0.85) and near(arm.damage, base.damage * 1.3), "%s: arm slows the RATE (interval / 0.85)" % definition.id)
		var hunter := upgrades.build_stats_with_mutations([&"predatory_hunger"], false)
		check(near(hunter.damage, base.damage) and near(hunter.near_damage, base.damage * 1.3) and near(hunter.far_damage, base.damage * 0.85)
			and near(hunter.near_radius, 3.0), "%s: Predatory near/far per-hit damages beside the neutral one" % definition.id)
		# Live stats: Desert Hunter is a SEPARATE multiplier afterwards and an
		# expiry/replacement rebuilds exactly (no divide-back drift).
		var mutations := owning([&"infected_arm", &"fevered_body"])
		upgrades.bind_mutations(mutations)
		var unblessed := upgrades.get_stats().damage
		var drift := false
		for step in range(50):
			upgrades.set_blessing_damage_multiplier(1.25)
			if not near(upgrades.get_stats().damage, base.damage * 1.4375, 0.000001):
				drift = true
			upgrades.set_blessing_damage_multiplier(1.0)
			if upgrades.get_stats().damage != unblessed:
				drift = true
		check(not drift and near(unblessed, base.damage * 1.15), "%s: 1.15 x 1.25 = 1.4375 while blessed, exactly 1.15 after 50 toggles" % definition.id)
	# Split / pellet budget: the factor applies once to the per-hit budget.
	var shotgun := character(SCATTERGUNNER)
	var shells := UpgradeState.new(shotgun)
	for rank in range(3):
		shells.apply(&"extra_pellets")
	var budget := shells.get_stats().damage * float(shells.get_stats().projectile_count)
	var hungry := shells.build_stats_with_mutations([&"predatory_hunger", &"infected_arm"], false)
	check(near(hungry.near_damage * float(hungry.projectile_count), budget * 1.6)
		and near(hungry.far_damage * float(hungry.projectile_count), budget * 1.15),
		"pellets share the mutated budget once (near 1.6, far 1.15)")
	# Payload copies keep the frozen factors; Hot Barrel scales them once.
	var payload := AttackPayload.from_stats(hungry)
	var follow := payload.make_follow_up(0.6)
	check(near(follow.near_damage, payload.near_damage) and near(follow.far_damage, payload.far_damage)
		and near(follow.near_radius, 3.0), "Double Blast follow-up inherits the frozen near/far damages")
	var pistol := character(GUNSLINGER)
	var gun := UpgradeState.new(pistol)
	gun.bind_mutations(owning([&"predatory_hunger"]))
	gun.apply(&"long_barrel")
	var ordinary := AttackPayload.from_stats(gun.get_stats())
	var hot := ordinary.make_empowered(gun.get_stats())
	var hot_mult := gun.get_stats().hot_damage_mult
	# Step 7 scale contract: the Pistol's 1.0 is 100 (near 1.3 -> 130).
	check(near(hot.near_damage, ordinary.near_damage * hot_mult) and near(hot.far_damage, ordinary.far_damage * hot_mult)
		and near(ordinary.near_damage, 130.0), "Hot Barrel scales near and far once (x%.1f)" % hot_mult)
	# Heavy Impact: the distance-neutral budget (Arm scales it, Predatory not).
	var impact_base := UpgradeState.new(shotgun)
	impact_base.apply(&"stopping_power")
	var reference := impact_base.get_stats().impact_damage
	check(near(impact_base.build_stats_with_mutations([&"infected_arm"], false).impact_damage, reference * 1.3)
		and near(impact_base.build_stats_with_mutations([&"predatory_hunger"], false).impact_damage, reference),
		"Heavy Impact follows the neutral factor once (arm x1.3; predatory none)")


# ----------------------------------------------------------- run state --

func _test_run_state_rules() -> void:
	check(near(run_state_owning([&"mutated_legs", &"unstable_metabolism"]).episode_duration(1), 36.0), "legs + metabolism: 30 -> 36 s")
	check(near(run_state_owning([&"mutated_legs"]).episode_duration(1), 24.0), "legs alone: 24 s")
	check(near(run_state_owning([&"unstable_metabolism"]).episode_duration(1), 42.0), "metabolism alone may exceed 30 s: 42 s")
	check(near(run_state_owning([&"mutated_legs"]).episode_duration(9), 5.0), "the minimum floor still holds (6 x 0.8 -> 5 s)")
	check(near(RunState.new().episode_duration(3), 24.0), "no mutation: the shrinking timer is unchanged")
	var state := run_state_owning([&"scar_armour", &"unstable_metabolism"])
	check(near(state.get_extra_hit_penalty(), 6.0), "armour + metabolism: 5 - 2 + 3 = 6 s hit loss")
	check(state.register_hit() == RunState.HIT_INFECTED and near(state.infection_duration, 42.0)
		and near(state.immunity_remaining, 3.0), "first hit: 42 s timer, 2 + 1 = 3 s immunity")
	check(state.register_hit() == RunState.HIT_IMMUNE and near(state.immunity_remaining, 3.0), "an immune contact neither hits nor stacks")
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_WORSENED and near(state.infection_remaining, 36.0) and state.infection_episode == 1,
		"a follow-up hit loses 6 s and starts no episode")
	check(near(state.extend_hit_immunity(4.0), 5.0), "Oasis Ward replaces the base: 4 + 1 = 5 s (never 2 + 1 + 4)")
	check(near(state.extend_hit_immunity(4.0), 5.0), "a repeated ward call never stacks")
	var plain := RunState.new()
	plain.register_hit()
	check(near(plain.immunity_remaining, 2.0) and near(plain.extend_hit_immunity(4.0), 4.0), "without armour: 2 s, ward 4 s unchanged")
	# A running timer is never rewritten by an ownership change.
	var running := RunState.new()
	running.register_hit()
	running.advance(5.0)
	running.mutations.restore_snapshot({"version": 2, "owned": ["unstable_metabolism", "mutated_legs"], "infected": true})
	check(near(running.infection_duration, 30.0) and near(running.infection_remaining, 25.0), "the running 30 s timer stays 25 s left")
	running.collect_cure()
	running.immunity_remaining = 0.0
	running.register_hit()
	check(near(running.infection_duration, 27.0 * 1.2), "the NEXT infection uses the new factor (27 x 1.2)")
	# Plague Core: condition pushes and rebuild signals (only when relevant).
	var plague := run_state_owning([&"plague_core"])
	var signals := [0]
	plague.mutations.modifiers_changed.connect(func() -> void: signals[0] += 1)
	plague.register_hit()
	check(plague.mutations.infected and signals[0] == 1 and near(plague.mutations.multiplier(&"move_multiplier"), 1.15),
		"infected: Plague Core turns on (+15% walking) with one rebuild signal")
	plague.immunity_remaining = 0.0
	plague.register_hit()
	check(signals[0] == 1, "a worsening hit changes no condition")
	plague.collect_cure()
	check(not plague.mutations.infected and signals[0] == 2 and near(plague.mutations.multiplier(&"attack_rate_multiplier"), 0.9),
		"healed: Plague Core healthy -10% rate, second signal")
	var quiet := RunState.new()
	var quiet_signals := [0]
	quiet.mutations.modifiers_changed.connect(func() -> void: quiet_signals[0] += 1)
	quiet.register_hit()
	quiet.collect_cure()
	check(quiet_signals[0] == 0, "without a conditional mutation infection changes rebuild nothing")


# ---------------------------------------------------------- milestones --

func _test_milestones_model() -> void:
	var state := RunState.new()
	state.mutations.configure_seed(SEED)
	var identity_signals := [0]
	state.mutations.identity_changed.connect(func() -> void: identity_signals[0] += 1)
	state.collect_cure()
	check(state.register_hit() == RunState.HIT_CURED and state.infection_episode == 0 and not state.mutations.has_pending_choice(),
		"a prophylactic Cure prevents the episode: no milestone")
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_INFECTED and not state.mutations.has_pending_choice(), "contact alone grants nothing")
	state.immunity_remaining = 0.0
	check(state.register_hit() == RunState.HIT_WORSENED and state.infection_episode == 1, "a further hit is not a new episode")
	check(state.collect_cure() == RunState.PICKUP_HEALED and state.mutations.due == [0], "healing episode 1 reaches milestone 1")
	check(state.collect_cure() == RunState.PICKUP_STORED and state.mutations.due == [0], "a stored Cure while healthy adds nothing")
	# Drop the carried Cure so the next contacts start real episodes.
	state.cures = 0
	check(state.mutations.prepare_offer(), "the offer is frozen")
	var first_token := state.mutations.offer_token()
	var first_ids := state.mutations.offer_ids()
	check(first_token == 1 and first_ids.size() == 3, "three distinct cards, token 1")
	check(state.mutations.prepare_offer() and state.mutations.offer_token() == first_token and state.mutations.offer_ids() == first_ids
		and state.mutations.offers_generated == 1, "asking again never redraws")
	check(not state.mutations.commit(first_token + 1, first_ids[0]) and state.mutations.last_rejection == MutationState.REASON_STALE,
		"a wrong token is stale")
	var outsider := &""
	for id in IDS:
		if not first_ids.has(id):
			outsider = id
	check(not state.mutations.commit(first_token, outsider) and state.mutations.last_rejection == MutationState.REASON_NOT_OFFERED,
		"an ID outside THIS offer is refused")
	check(not state.mutations.commit(first_token, &"bogus"), "an unknown ID is refused")
	check(state.mutations.offer_ids() == first_ids and state.mutations.offer_token() == first_token, "rejections keep the same offer")
	# Remain Human declines ONLY milestone 1.
	check(state.mutations.commit(first_token, MutationState.DECLINE) and state.mutations.is_human()
		and state.mutations.resolved[0] == MutationState.DECLINE and not state.mutations.has_pending_choice(), "Remain Human declines milestone 1")
	check(not state.mutations.commit(first_token, MutationState.DECLINE) and state.mutations.last_rejection == MutationState.REASON_NO_OFFER,
		"a duplicate submission finds no offer")
	heal_episode_model(state)
	check(state.infection_episode == 2 and not state.mutations.has_pending_choice(), "episode 2 is not a milestone")
	heal_episode_model(state)
	check(state.mutations.due == [1] and state.mutations.prepare_offer() and state.mutations.offer_token() == 2,
		"healing episode 3 reaches milestone 2 with a NEW token")
	var second_ids := state.mutations.offer_ids()
	var retained := &""
	for id in second_ids:
		if first_ids.has(id):
			retained = id
	if retained != &"":
		check(not state.mutations.commit(first_token, retained), "a retained ID with the OLD token cannot consume milestone 2")
	var picked: StringName = second_ids[0]
	check(state.mutations.commit(2, picked) and not state.mutations.is_human() and state.mutations.get_id() == picked
		and identity_signals[0] == 1, "milestone 2 accepted: mutated (identity signal once)")
	check(not state.mutations.commit(2, second_ids[1]), "the same token cannot add a second mutation")
	heal_episode_model(state)
	heal_episode_model(state)
	check(not state.mutations.has_pending_choice(), "episodes 4 and 5 are no milestones")
	heal_episode_model(state)
	check(state.mutations.prepare_offer() and state.mutations.offer_token() == 3 and not state.mutations.offer_ids().has(picked),
		"episode 6 reaches milestone 3; owned mutations are never offered")
	var decline := state.mutations.decline_option()
	check(LocText.render(decline.title) == "No further mutation", "a mutated player sees No further mutation")
	var third_ids := state.mutations.offer_ids()
	check(state.mutations.commit(3, third_ids[0]) and state.mutations.get_owned().size() == 2 and identity_signals[0] == 1
		and state.mutations.get_id() == picked, "a second mutation keeps get_id() and emits no identity change")
	for episode in range(7, 12):
		heal_episode_model(state)
	check(not state.mutations.has_pending_choice() and state.mutations.milestones_resolved() == 3, "no milestone after episode 6")
	# Mutated decline keeps the identity.
	var later := run_state_owning([&"infected_arm"])
	later.mutations.note_episode_healed(3)
	later.mutations.prepare_offer()
	check(later.mutations.commit(later.mutations.offer_token(), MutationState.DECLINE) and not later.mutations.is_human()
		and later.mutations.get_id() == &"infected_arm", "No further mutation keeps the run mutated")
	check(not later.mutations.note_episode_healed(3) and not later.mutations.note_episode_healed(2), "an episode is never counted twice")


func _test_offer_purity() -> void:
	var a := MutationState.new()
	a.configure_seed(SEED)
	var b := MutationState.new()
	b.configure_seed(SEED)
	seed(12345)
	var expected_random := randi()
	seed(12345)
	a.note_episode_healed(1)
	a.prepare_offer()
	check(randi() == expected_random, "drawing an offer never touches the global RNG")
	for step in range(17):
		randi()
	b.note_episode_healed(1)
	b.prepare_offer()
	check(a.offer_ids() == b.offer_ids(), "the same seed and milestone give the same offer")
	check(a.draw_offer(0) == a.offer_ids() and a.draw_offer(0) == a.draw_offer(0), "the draw is pure")
	var distinct := true
	for milestone in range(3):
		for value in range(40):
			var model := MutationState.new()
			model.configure_seed(1000 + value)
			var ids := model.draw_offer(milestone)
			var seen := {}
			for id in ids:
				if seen.has(id) or MutationState.get_definition(id) == null:
					distinct = false
				seen[id] = true
			if ids.size() != 3:
				distinct = false
	check(distinct, "120 seeded draws: always three distinct known IDs")


func _test_shorter_pools_and_cap() -> void:
	var state := owning([&"infected_arm", &"plague_core"])
	state.note_episode_healed(6)
	var only_one := func(id: StringName) -> bool: return id == &"scar_armour"
	check(state.prepare_offer(only_one) and state.offer_ids() == [&"scar_armour"],
		"one useful candidate: a shorter offer of one card")
	check(state.options().size() == 2, "one card plus the decline card")
	var none := owning([])
	none.note_episode_healed(1)
	var nothing := func(_id: StringName) -> bool: return false
	check(not none.prepare_offer(nothing) and not none.has_pending_choice() and none.resolved[0] == MutationState.UNAVAILABLE,
		"no useful candidate: the milestone resolves without a modal (no soft lock)")
	var full := owning([&"infected_arm", &"mutated_legs", &"crystal_veins"])
	check(full.is_full() and full.eligible_ids().is_empty(), "three owned: nothing is eligible")
	full.note_episode_healed(1)
	check(not full.prepare_offer() and not full.has_pending_choice(), "the cap resolves a milestone silently")
	var five := MutationState.new()
	five.restore_snapshot({"version": 2, "owned": ["infected_arm", "infected_arm", "bogus", "mutated_legs", "crystal_veins", "scar_armour"]})
	check(five.get_owned() == [&"infected_arm", &"mutated_legs", &"crystal_veins"], "never more than three distinct")
	# Usefulness re-checked at commit; the pending offer survives.
	var pending := MutationState.new()
	pending.restore_snapshot({"version": 2, "offer_serial": 1, "pending": {"token": 1, "milestone": 0, "ids": ["fevered_body", "infected_arm"]}})
	var no_rate := func(id: StringName) -> bool: return id != &"fevered_body"
	check(not pending.commit(1, &"fevered_body", no_rate) and pending.last_rejection == MutationState.REASON_NOT_USEFUL
		and pending.offer_token() == 1 and pending.offer_ids() == [&"fevered_body", &"infected_arm"],
		"a card that lost its use is refused at commit; the offer is retained, no reroll")
	check(pending.commit(1, &"infected_arm", no_rate), "another card of the same offer still works")


func _test_usefulness_rule() -> void:
	var pistol := character(GUNSLINGER)
	var gun := UpgradeState.new(pistol)
	for rank in range(5):
		gun.apply(&"quickdraw")
	var builder := func(ids: Array, condition: bool) -> WeaponStats: return gun.build_stats_with_mutations(ids, condition)
	check(MutationState.is_useful_with(&"fevered_body", [], builder), "quickdraw 5 (0.27 s): Fevered Body still helps (-> 0.25 s floor)")
	check(near(BlessingState.blessed_interval(gun.get_stats().interval, 1.3, 0.25), 0.25),
		"fixture: a running rate blessing already sits at the floor (current gain 0)")
	# A DURABLE floor: a test-only copy of the weapon (shared data untouched).
	var capped := pistol.duplicate() as CharacterDefinition
	capped.weapon = pistol.weapon.duplicate() as WeaponDefinition
	capped.weapon.minimum_interval = capped.weapon.base_interval
	var durable := UpgradeState.new(capped)
	var durable_builder := func(ids: Array, condition: bool) -> WeaponStats: return durable.build_stats_with_mutations(ids, condition)
	check(not MutationState.is_useful_with(&"fevered_body", [], durable_builder), "a pure rate card at a durable floor is not useful")
	check(MutationState.is_useful_with(&"infected_arm", [], durable_builder) and MutationState.is_useful_with(&"plague_core", [], durable_builder),
		"other benefits (also conditional ones) stay meaningful at the floor")
	check(not MutationState.is_useful_with(&"infected_arm", [&"infected_arm"], builder), "an owned card is never useful again")
	check(near(pistol.weapon.minimum_interval, 0.25), "the shared pistol resource is untouched")
	var state := MutationState.new()
	state.note_episode_healed(1)
	var durable_useful := func(id: StringName) -> bool: return MutationState.is_useful_with(id, [], durable_builder)
	state.prepare_offer(durable_useful)
	check(not state.offer_ids().has(&"fevered_body") and state.offer_ids().size() == 3, "a durable no-benefit card is never drawn")


func _test_snapshot() -> void:
	var state := RunState.new()
	state.mutations.configure_seed(SEED)
	state.mutations.restore_snapshot({"version": 2, "owned": ["crystal_veins"], "offer_seed": SEED, "offer_serial": 1,
		"resolved": {"0": "crystal_veins"}, "last_healed_episode": 1})
	state.mutations.note_episode_healed(3)
	state.mutations.prepare_offer()
	var copy := RunState.new()
	check(copy.restore_snapshot(state.to_snapshot()), "the run snapshot restores")
	check(copy.mutations.get_owned() == state.mutations.get_owned() and copy.mutations.offer_ids() == state.mutations.offer_ids()
		and copy.mutations.offer_token() == state.mutations.offer_token() and copy.mutations.resolved == state.mutations.resolved
		and copy.mutations.offer_seed == SEED, "version 2 round trip keeps ownership, the frozen offer and its token")
	var legacy_arm := MutationState.new()
	legacy_arm.restore_snapshot({"recovered": true, "choice": "infected_arm", "human": true})
	check(legacy_arm.get_owned() == [&"infected_arm"] and legacy_arm.resolved[0] == &"infected_arm",
		"version 1: the single choice is owned (a stored human bit is ignored)")
	var legacy_human := MutationState.new()
	legacy_human.restore_snapshot({"recovered": true, "choice": "human"})
	check(legacy_human.is_human() and legacy_human.resolved[0] == MutationState.DECLINE and not legacy_human.has_pending_choice(),
		"version 1 Remain Human = a decline of milestone 1 only")
	legacy_human.note_episode_healed(3)
	check(legacy_human.has_pending_choice(), "the adapted Human run can still mutate at milestone 2")
	var legacy_open := MutationState.new()
	legacy_open.restore_snapshot({"recovered": true, "choice": ""})
	check(legacy_open.due == [0] and legacy_open.is_human(), "version 1 undecided: milestone 1 stays due")
	var broken := MutationState.new()
	broken.restore_snapshot({"version": 2, "owned": ["infected_arm"], "offer_serial": 1,
		"pending": {"token": 5, "milestone": 0, "ids": ["infected_arm"]}})
	check(not broken.has_offer(), "a pending offer with a future token or only owned IDs is dropped")
	var snap := legacy_arm.to_snapshot()
	check(String(snap.choice) == "infected_arm" and not bool(snap.human) and int(snap.version) == 2, "legacy keys keep their meaning")


func _test_shard_model() -> void:
	var model := MutationShardModel.new()
	model.set_collect_bonus_percent(10)
	for index in range(25):
		model.drop(&"a", Vector3(float(index) * 20.0, 0.0, 0.0), 1)
		model.collect_all()
	check(model.owed == 25 and model.bonus_earned_total == 2 and model.bonus_remainder == 50,
		"25 tiny Shards at +10%: exactly 2 bonus XP and 50 hundredths carried")
	for index in range(5):
		model.drop(&"a", Vector3(float(index) * 20.0, 0.0, 0.0), 1)
		model.collect_all()
	check(model.bonus_earned_total == 3 and model.bonus_remainder == 0, "the carry completes the third XP after 30 Shards")
	var state := RunState.new()
	var paid := 0
	for guard in range(100):
		if model.total_owed() <= 0:
			break
		paid += int(model.drain(state, 4).granted)
	check(paid == 33 and state.total_xp == 33 and model.is_conserved(), "base 30 + bonus 3 paid once, ledger conserved")
	var talisman := MutationShardModel.new()
	talisman.set_collect_bonus_percent(25 + 10)
	for index in range(20):
		talisman.drop(&"a", Vector3(float(index) * 20.0, 0.0, 0.0), 1)
		talisman.collect_all()
	check(talisman.bonus_earned_total == 7, "Talisman 25% + Crystal 10% = one 35% pipeline (20 XP -> 7)")
	var large := MutationShardModel.new()
	large.set_collect_bonus_percent(10)
	large.drop(&"a", Vector3.ZERO, 250000)
	large.collect_all()
	var big := RunState.new()
	var guard_steps := 0
	while large.total_owed() > 0 and guard_steps < 100:
		large.drain(big, 16)
		guard_steps += 1
	check(big.total_xp == 275000 and large.is_conserved() and large.bonus_paid_total == 25000, "a 250,000 XP claim pays 275,000 in bounded chunks")
	var bonus_level := RunState.new()
	var earned := bonus_level.grant_bonus_level()
	check(bonus_level.total_xp == earned, "a direct bonus level is never boosted (it is not a collected Shard)")


func _test_presentation_model() -> void:
	gl.set_locale_now("en")
	var state := owning([&"predatory_hunger"])
	state.restore_snapshot({"version": 2, "owned": ["predatory_hunger"], "offer_serial": 1,
		"pending": {"token": 1, "milestone": 1, "ids": ["infected_arm", "plague_core", "crystal_veins"]}})
	var reaper := UpgradeState.new(character(REAPER))
	var stats_for := func(ids: Array, condition: bool) -> WeaponStats: return reaper.build_stats_with_mutations(ids, condition)
	var context := {"stats_for": stats_for, "walk_speed": 8.0, "next_infection_base": 27.0, "minimum_infection": 5.0,
		"base_hit_penalty": 5.0, "base_immunity": 2.0, "shard_bonus_other": 25}
	var options := state.options(context)
	var texts := {}
	for option: Dictionary in options:
		var lines: Array = []
		for line: Variant in option.lines:
			lines.append(LocText.render(line))
		texts[StringName(option.kind)] = lines
		check((option.lines as Array).size() == (option.tones as Array).size(), "%s: one tone per line" % option.kind)
	var arm: Array = texts[&"infected_arm"]
	# STEP 7 SCALE CONTRACT (reports/Changed-Contracts-DE.md, "Einheit x100"): the
	# Reaper's 2.0 legacy damage is 200 now; every previewed damage is exactly
	# the old value x100 (2.6 -> 260.0, 3.2 -> 320.0, 1.7 -> 170.0, 2.3 -> 230.0,
	# 3.1 -> 310.0), same rows, same rounding rule (1..2 decimals).
	check(arm.has("Damage per hit (within 3m) 260.0 -> 320.0") and arm.has("Damage per hit (beyond 3m) 170.0 -> 230.0"),
		"owned Predatory: labelled near/far stacked previews (%s)" % str(arm))
	var plague: Array = texts[&"plague_core"]
	check(plague.has("While healthy: -10% attack rate") and plague.has("Now: healthy - infected effects inactive")
		and plague.has("Damage per hit (while infected, within 3m) 260.0 -> 310.0"),
		"Plague Core: its healthy drawback, the current condition and the infected scenario (%s)" % str(plague))
	var crystal: Array = texts[&"crystal_veins"]
	check(crystal.has("Shard pickup radius 1.75m -> 3.75m") and crystal.has("Collected Shard XP bonus +25% -> +35%")
		and crystal.has("-10% walking speed") and crystal.has("+2m Shard pickup radius (an active Resonance stays 7m in total)"),
		"Crystal Veins: radius, Resonance exception, composed XP bonus and its cost (%s)" % str(crystal))
	var decline: Array = texts[MutationState.DECLINE]
	check(decline.has("Owned mutations: 1/3"), "the decline card names the owned count")
	gl.set_locale_now("de")
	var german := LocText.render(options[0].lines[2])
	# STEP 7 SCALE CONTRACT (Changed-Contracts-DE.md, "Fix09"): the same frozen
	# near preview as the English "260.0 -> 320.0" above. Old legacy-unit
	# tokens 2,6 / 3,2 -> new absolute damage 260,0 / 320,0 (x100). The decimal
	# comma must sit INSIDE the damage number (whole-number token, never a
	# fragment of another number or an unrelated range/time value), the dot
	# form must be absent, and the order old -> new is kept.
	var de_old := number_token_at(german, "260,0")
	var de_new := number_token_at(german, "320,0")
	check(de_old >= 0 and de_new > de_old and not german.contains("260.0") and not german.contains("320.0"),
		"German renders the same frozen preview with a decimal comma (%s)" % german)
	gl.set_locale_now("pl")
	var polish := LocText.render(options[0].lines[2])
	check(number_token_at(polish, "260,0") >= 0 and not polish.contains("260.0"), "Polish uses the decimal comma too")
	gl.set_locale_now("en")
	var hud := owning([&"infected_arm", &"plague_core"])
	check(LocText.render(hud.hud_lines()) == "Mutated 2/3\nInfected Arm\nPlague Core (inactive)", "compact HUD lines")


# ----------------------------------------------------------- real arena --

func _test_arena_flow() -> void:
	root.size = Vector2i(1280, 720)
	var arena: Node = await new_arena(GUNSLINGER)
	var state: RunState = arena.run_state
	var upgrade_rng: int = arena.level_ups.rng.state
	var rerolls: int = arena.level_ups.rerolls_left
	var level := state.level
	var xp := state.xp
	check(state.mutations.offer_seed == SEED, "the arena seeds the pool from mutation_seed")
	Input.action_press(&"ui_accept")
	await heal_episode(arena)
	var menu: Control = arena.mutation.menu
	check(int(arena.flow_state) == FLOW_MUTATION and menu.visible, "healing episode 1 opens the real modal")
	var token: int = arena.mutation.get_offer_token()
	var ids: Array[StringName] = state.mutations.offer_ids()
	check(token == 1 and ids.size() == 3 and visible_cards(menu).size() == 4 and menu.offer_token == token,
		"three cards plus Remain Human with the offer's own token")
	check(LocText.render(menu.card_views[3].title) == "Remain Human" and not menu.has_signal("reroll_requested"), "decline card, no reroll")
	var presents: int = menu.present_count
	# Coordinator item 2: the settled first show, every locale switch, repeated
	# resizes both ways and all four focus targets keep the whole panel (and
	# its header/footer) on the real canvas.
	await frames(2)
	check_modal_layout(menu, "first show en 1280x720")
	for locale in ["de", "pl", "en"]:
		gl.set_locale_now(locale)
		await frames(4)
		check_modal_layout(menu, "locale %s 1280x720" % locale)
	for locale in ["de", "pl"]:
		gl.set_locale_now(locale)
		for size: Vector2i in [Vector2i(640, 480), Vector2i(1280, 720), Vector2i(640, 480), Vector2i(1280, 720)]:
			root.size = size
			await frames(4)
			check_modal_layout(menu, "%s resize %dx%d" % [locale, size.x, size.y])
		await check_all_focus(menu, "%s 1280x720" % locale)
		root.size = Vector2i(640, 480)
		await frames(4)
		await check_all_focus(menu, "%s 640x480" % locale)
		root.size = Vector2i(1280, 720)
		await frames(4)
	gl.set_locale_now("en")
	await frames(3)
	check(menu.present_count == presents and arena.mutation.get_offer_token() == token and state.mutations.offer_ids() == ids
		and state.mutations.offers_generated == 1, "locale and resize re-render the SAME frozen offer")
	(menu.choices[0] as ChoiceCard).pressed.emit()
	await frames(2)
	check(state.mutations.has_offer() and state.mutations.is_human(), "a held confirm before arming chooses nothing")
	Input.action_release(&"ui_accept")
	arena.mutation.choose(token + 7, ids[0])
	check(int(arena.mutation.rejections) == 1 and state.mutations.offer_token() == token and int(arena.flow_state) == FLOW_MUTATION,
		"a stale token is rejected and the same offer stays")
	await seconds(0.45)
	(menu.choices[0] as ChoiceCard).pressed.emit()
	await frames(4)
	check(state.mutations.get_owned() == [ids[0]] and int(arena.flow_state) == FLOW_PLAYING,
		"the armed click owns the first card and play resumes")
	arena.mutation.choose(token, ids[1])
	check(state.mutations.get_owned().size() == 1, "a late duplicate click owns nothing")
	check(arena.player.upgrades.get_selected_count() == 0 and int(arena.level_ups.rerolls_left) == rerolls
		and state.level == level and state.xp == xp and arena.level_ups.rng.state == upgrade_rng,
		"no XP, build slot, reroll or upgrade RNG is touched")
	arena.refresh_hud()
	var hud_text: String = arena.hud.character_label.text
	check(hud_text.contains("Mutated 1/3") and hud_text.contains(LocText.translate(MutationState.get_definition(ids[0]).display_name)),
		"the HUD lists Mutated 1/3 and the name (%s)" % hud_text.replace("\n", " | "))
	await heal_episode(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "episode 2: no modal")
	await heal_episode(arena)
	check(int(arena.flow_state) == FLOW_MUTATION and arena.mutation.get_offer_token() == 2, "episode 3: the second offer")
	check(LocText.render(menu.card_views[menu.card_views.size() - 1].title) == "No further mutation", "a mutated run sees No further mutation")
	arena.mutation.choose(1, state.mutations.offer_ids()[0])
	check(int(arena.flow_state) == FLOW_MUTATION and state.mutations.get_owned().size() == 1, "the first offer's token cannot consume milestone 2")
	arena.mutation.choose(2, MutationState.DECLINE)
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and not state.mutations.is_human() and state.mutations.resolved[1] == MutationState.DECLINE,
		"declining milestone 2 keeps the run mutated")
	await heal_episode(arena)
	await heal_episode(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "episodes 4 and 5: no modal")
	state.grant_bonus_level()
	await heal_episode(arena)
	check(int(arena.flow_state) == FLOW_MUTATION and arena.mutation.get_offer_token() == 3, "episode 6: the third offer wins over a queued level")
	arena.mutation.choose(3, state.mutations.offer_ids()[0])
	await frames(3)
	check(state.mutations.get_owned().size() == 2 and int(arena.flow_state) == FLOW_UPGRADE, "the queued level-up follows the accepted mutation")
	check(state.mutations.milestones_resolved() == 3 and not arena.mutation.has_pending_choice(), "all three milestones resolved once")


func _test_travel_and_restart() -> void:
	var arena: Node = await new_arena(REAPER)
	var state: RunState = arena.run_state
	await heal_episode(arena)
	arena.mutation.choose(arena.mutation.get_offer_token(), state.mutations.offer_ids()[0])
	await frames(3)
	var owned := state.mutations.get_owned()
	var damage: float = arena.player.get_stats().damage
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	await frames(10)
	check(arena.run_state == state and state.mutations.get_owned() == owned and near(float(arena.player.get_stats().damage), damage)
		and state.infection_episode == 1, "area travel keeps the pool, the episodes and the stats")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	if fresh.has_method("advance_frame"):
		var reset: RunState = fresh.run_state
		check(reset.mutations.is_human() and reset.mutations.due.is_empty() and reset.mutations.offer_serial == 0
			and reset.mutations.resolved.is_empty() and reset.infection_episode == 0, "Restart resets ownership, episodes and offers")


func _test_gunslinger_hits() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	own_in_arena(arena, [&"predatory_hunger"])
	var stats: WeaponStats = arena.player.get_stats()
	# STEP 7 SCALE CONTRACT (reports/Changed-Contracts-DE.md, "Einheit x100"):
	# every absolute damage / health loss below is the legacy value x100
	# (1.3 -> 130, 0.85 -> 85, 1.0 -> 100, 1.25 -> 125, 2.25 -> 225); the
	# absolute tolerances are unchanged (relatively 100x stricter).
	check(near(stats.near_damage, 130.0) and near(stats.far_damage, 85.0), "the live pistol stats carry near/far")
	var near_tank := spawn(arena, TANK, Vector3(2.0, 0.0, 0.0))
	var far_tank := spawn(arena, TANK, Vector3(0.0, 0.0, 7.0))
	await physics(2)
	fire(arena, Vector3.RIGHT, AttackPayload.from_stats(stats))
	fire(arena, Vector3.BACK, AttackPayload.from_stats(stats))
	await physics(steps(0.6))
	check(near(health_lost(near_tank), 130.0, 0.001) and near(health_lost(far_tank), 85.0, 0.001),
		"real bullets: 130 within 3 m, 85 beyond (%.3f / %.3f)" % [health_lost(near_tank), health_lost(far_tank)])
	# The origin is fixed when fired: moving next to the target changes nothing.
	arena.combat.clear_transient_actors(null)
	await physics(1)
	var moving_target := spawn(arena, TANK, Vector3(9.0, 0.0, 0.0))
	await physics(2)
	var bullet := fire(arena, Vector3.RIGHT, AttackPayload.from_stats(arena.player.get_stats()))
	var origin: Vector3 = bullet.get("attack_origin")
	arena.player.global_position = moving_target.global_position - Vector3(1.0, 0.0, 0.0)
	await physics(steps(0.6))
	check(near(health_lost(moving_target), 85.0, 0.001) and origin.is_finite(),
		"a moving player never re-buckets a projectile (%.3f)" % health_lost(moving_target))
	arena.player.global_position = origin - Vector3.UP * 0.9
	await physics(2)
	# Pierce: near then far from the SAME origin.
	arena.combat.clear_transient_actors(null)
	give(arena, &"piercing_rounds", 1)
	await physics(1)
	var first := spawn(arena, TANK, Vector3(2.5, 0.0, 0.0))
	var second := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0))
	await physics(2)
	fire(arena, Vector3.RIGHT, AttackPayload.from_stats(arena.player.get_stats()))
	await physics(steps(0.6))
	check(near(health_lost(first), 130.0, 0.001) and near(health_lost(second), 85.0, 0.001),
		"pierce: the first target near, the pierced one far (%.3f / %.3f)" % [health_lost(first), health_lost(second)])
	# Plague Core: a bullet in flight keeps its healthy snapshot.
	var plague_arena: Node = await new_arena(GUNSLINGER)
	own_in_arena(plague_arena, [&"plague_core"])
	var healthy: WeaponStats = plague_arena.player.get_stats()
	check(near(healthy.damage, 100.0) and near(healthy.interval, 0.5), "Plague Core healthy: 100 damage, 0.45 / 0.9 = 0.5 s")
	var target := spawn(plague_arena, TANK, Vector3(12.0, 0.0, 0.0))
	await physics(2)
	plague_arena.player.shot_cooldown = 0.3
	fire(plague_arena, Vector3.RIGHT, AttackPayload.from_stats(healthy))
	plague_arena.run_state.immunity_remaining = 0.0
	check(plague_arena.run_state.register_hit() == RunState.HIT_INFECTED, "infected while the bullet flies")
	plague_arena.run_state.immunity_remaining = 1.0e6
	var infected_stats: WeaponStats = plague_arena.player.get_stats()
	check(near(infected_stats.damage, 125.0) and near(infected_stats.interval, 0.45) and near(float(plague_arena.player.shot_cooldown), 0.3),
		"future attacks rebuild at once (125, 0.45 s); the running cooldown is untouched")
	check(near(float(plague_arena.player.get_walk_multiplier()), 1.15), "infected walking +15% at once")
	await physics(steps(0.6))
	check(near(health_lost(target), 100.0, 0.001), "the in-flight bullet keeps its healthy 100 (%.3f)" % health_lost(target))
	fire(plague_arena, Vector3.RIGHT, AttackPayload.from_stats(plague_arena.player.get_stats()))
	await physics(steps(0.6))
	check(near(health_lost(target), 225.0, 0.001), "the next bullet deals the infected 125")


func _test_scattergunner_hits() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER)
	own_in_arena(arena, [&"predatory_hunger"])
	var stats: WeaponStats = arena.player.get_stats()
	arena.player.shot_requested.connect(capture)
	captured.clear()
	arena.player._perform_attack(Vector3.RIGHT)
	arena.player.shot_requested.disconnect(capture)
	var shared := captured.size() == stats.projectile_count
	for entry: Array in captured:
		var payload: AttackPayload = entry[0]
		if not near(payload.near_damage, stats.damage * 1.3) or not near(payload.far_damage, stats.damage * 0.85):
			shared = false
	# Step 7 scale contract: the Shotgun budget 5.0 is 500 (x1.3 = 650).
	check(shared and near(stats.near_damage * float(stats.projectile_count), 500.0 * 1.3),
		"every pellet carries the shared budget's near/far share once (500 x 1.3 = 650)")
	arena.combat.clear_transient_actors(null)
	await physics(1)
	var close := spawn(arena, TANK, Vector3(2.0, 0.0, 0.0))
	await physics(2)
	fire(arena, Vector3.RIGHT, AttackPayload.from_stats(stats))
	await physics(steps(0.5))
	check(near(health_lost(close), 130.0, 0.001), "one real pellet within 3 m deals 130 (%.3f)" % health_lost(close))
	# Heavy Impact: Infected Arm scales the trigger budget once.
	var impact_arena: Node = await new_arena(SCATTERGUNNER)
	give(impact_arena, &"stopping_power", 3)
	own_in_arena(impact_arena, [&"infected_arm"])
	var source := spawn(impact_arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var slammed := spawn(impact_arena, WALKER, Vector3(3.5, 0.0, 0.0), 50.0)
	await physics(3)
	impact_arena.player.shot_requested.connect(capture)
	captured.clear()
	impact_arena.player._perform_attack(Vector3.RIGHT)
	impact_arena.player.shot_requested.disconnect(capture)
	var context: RefCounted = (captured[0][0] as AttackPayload).impact
	await physics(steps(0.8))
	# Step 7 scale contract: the Heavy Impact budget 1.0 is 100 (x1.3 = 130).
	check(context != null and near(float(context.get("damage")), 130.0) and near(health_lost(slammed), 130.0, 0.001)
		and int(source.get("impact_procs_dealt")) == 1, "Heavy Impact 100 x 1.3 = 130 exactly once (%.3f)" % health_lost(slammed))


func _test_reaper_hits() -> void:
	var arena: Node = await new_arena(REAPER)
	for rank in range(5):
		give(arena, &"long_reach", 1)
	give(arena, &"sharpened_edge", 1)
	give(arena, &"bleeding_edge", 1)
	own_in_arena(arena, [&"predatory_hunger"])
	var stats: WeaponStats = arena.player.get_stats()
	var reach := stats.melee_reach
	check(reach > 3.6, "fixture: Long Reach extends the scythe beyond 3 m (%.2f m)" % reach)
	var far_distance := minf(reach - 0.3, 4.2)
	var close := spawn(arena, WALKER, Vector3(1.5, 0.0, 0.0), 50.0)
	var distant := spawn(arena, WALKER, Vector3(far_distance, 0.0, 0.4), 50.0)
	await physics(2)
	var hero: Node3D = arena.player
	var payload := AttackPayload.from_stats(stats)
	arena.combat.perform_melee(hero.global_position + Vector3.UP * 0.9, Vector3.RIGHT, payload, false)
	var base := stats.damage
	check(near(health_lost(close), base * 1.3, 0.001) and near(health_lost(distant), base * 0.85, 0.001),
		"one swing judges each target: near %.3f, far %.3f (base %.2f)" % [health_lost(close), health_lost(distant), base])
	var near_bleed := 0.0
	for stack: Dictionary in (close.get("bleed_stacks") as Array):
		near_bleed += float(stack["per_tick"]) * float(stack["ticks_left"])
	var far_bleed := 0.0
	for stack: Dictionary in (distant.get("bleed_stacks") as Array):
		far_bleed += float(stack["per_tick"]) * float(stack["ticks_left"])
	check(near(near_bleed, base * 1.3 * stats.bleed_fraction, 0.001) and near(far_bleed, base * 0.85 * stats.bleed_fraction, 0.001),
		"bleed inherits each ORIGINATING hit amount once (%.3f / %.3f)" % [near_bleed, far_bleed])


func _test_walk_rate_blessing() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	own_in_arena(arena, [&"mutated_legs", &"crystal_veins"])
	check(near(float(player.get_walk_multiplier()), 1.15), "legs + crystal: walking x1.15")
	player.set_blessing_modifiers(1.25, 1.0)
	check(near(float(player.get_walk_multiplier()), 1.4375), "a walking blessing multiplies afterwards: 1.4375")
	player.set_blessing_modifiers(1.0, 1.0)
	check(float(player.get_walk_multiplier()) == float(MutationState.combine([&"mutated_legs", &"crystal_veins"], false).move),
		"the blessing's end restores 1.15 exactly")
	var rate_arena: Node = await new_arena(GUNSLINGER)
	var gun: Node = rate_arena.player
	for rank in range(5):
		give(rate_arena, &"quickdraw", 1)
	gun.set_blessing_modifiers(1.0, 1.3)
	check(near(float(gun.get_attack_interval()), 0.25), "quickdraw 5 + a rate blessing: already the 0.25 s floor")
	check(rate_arena.mutation.is_useful(&"fevered_body"), "the temporary blessing never hides Fevered Body's permanent gain")
	own_in_arena(rate_arena, [&"fevered_body"])
	check(near(float(gun.get_attack_interval()), 0.25), "with the blessing: still the floor (current gain 0)")
	gun.set_blessing_modifiers(1.0, 1.0)
	check(near(float(gun.get_attack_interval()), 0.25) and near(float(gun.get_stats().interval), 0.25),
		"after the blessing ends the mutation keeps the true 0.25 s floor (0.27 / 1.25 -> 0.25)")


# ------------------------------------------------- truthful previews --
# Coordinator item 3: the unlabelled before -> after rows show the ACTUAL
# current values (live authoritative value before, the same-pipeline
# hypothetical build after) with an active Desert Hunter, Swift Sands, a real
# Soul Harvest burst under its walking cap, a rate blessing at the floor, an
# owned mutation and the conditional/Predatory scenarios; the permanent
# values appear only in an explicitly labelled row. Previews and their
# redraws grant nothing and never reroll, re-arm or touch any RNG.

func open_pending(arena: Node, owned_ids: Array, ids: Array, milestone: int) -> bool:
	var names: Array = []
	for id: Variant in owned_ids:
		names.append(String(id))
	var resolved := {}
	for index in range(milestone):
		resolved[str(index)] = names[index] if index < names.size() else "decline"
	arena.run_state.mutations.restore_snapshot({"version": 2, "owned": names, "resolved": resolved,
		"last_healed_episode": int(MutationState.MILESTONE_EPISODES[milestone]), "offer_serial": milestone + 1,
		"offer_seed": SEED, "infected": arena.run_state.is_infected(),
		"pending": {"token": milestone + 1, "milestone": milestone, "ids": ids}})
	var opened := bool(arena._try_open_mutation())
	await frames(4)
	return opened and int(arena.flow_state) == FLOW_MUTATION and bool(arena.mutation.menu.visible)


func card_rows(menu: Control, id: StringName) -> Array:
	for view: Dictionary in menu.card_views:
		if StringName(view.get("id", &"")) == id:
			var rows: Array = []
			for row: Dictionary in view.get("rows", []):
				rows.append(String(row.get("text", "")))
			return rows
	return []


func row_text(kind: StringName, scenario: Variant, before: float, after: float) -> String:
	# Formatting only (numbers come from the live/hypothetical pipeline).
	return LocText.render(MutationState._preview_row(kind, scenario, before, after))


func after_bonus(text: String) -> String:
	return "After the temporary bonuses end: " + text


func has_labelled_row(rows: Array, prefix: String) -> bool:
	for text: Variant in rows:
		if String(text).begins_with("After the temporary bonuses end: " + prefix):
			return true
	return false


func preview_fingerprint(arena: Node) -> Array:
	var menu: Control = arena.mutation.menu
	var state: MutationState = arena.run_state.mutations
	var hero: Node = arena.player
	return [state.offer_token(), state.offer_ids(), state.offers_generated, state.get_owned(), menu.present_count,
		menu.get("_armed_after_msec"), menu.get("_waiting_for_release"), menu.offer_token, arena.level_ups.rng.state,
		hero.get_blessing_damage_multiplier(), hero.blessing_move_multiplier, hero.blessing_attack_rate_multiplier,
		hero.soul_buff_remaining, hero.soul_buff_multiplier, hero.upgrades.get_total_ranks()]


func _test_truthful_previews() -> void:
	gl.set_locale_now("en")
	# A) Desert Reaper (200 per hit, 0.65 s) under Desert Hunter (+25%).
	# STEP 7 SCALE CONTRACT (reports/Changed-Contracts-DE.md, "Einheit x100"):
	# every damage value below is exactly the legacy value x100 (2.0 -> 200,
	# 2.5 -> 250, 2.6 -> 260, 3.25 -> 325); rates and walk speeds unchanged.
	var arena: Node = await new_arena(REAPER)
	var hero: Node = arena.player
	arena.oasis.apply_blessing(load(DESERT_HUNTER))
	check(near(float(hero.get_stats().damage), 250.0), "fixture: a real Desert Hunter makes the Reaper's live damage 250")
	check(await open_pending(arena, [], [&"infected_arm", &"mutated_legs", &"fevered_body"], 0), "preview offer opens")
	var menu: Control = arena.mutation.menu
	var live_stats: WeaponStats = hero.get_stats()
	var arm_now: WeaponStats = hero.upgrades.build_stats_with_mutations([&"infected_arm"], false, true)
	var arm_rows := card_rows(menu, &"infected_arm")
	check(arm_rows.has("Damage per hit 250.0 -> 325.0") and near(arm_now.damage, 325.0)
		and arm_rows.has(row_text(&"damage", null, live_stats.damage, arm_now.damage)),
		"Arm under Desert Hunter: the unlabelled row is the real current 250 -> 325 (%s)" % str(arm_rows))
	check(arm_rows.has(after_bonus("Damage per hit 200.0 -> 260.0")) and not arm_rows.has("Damage per hit 200.0 -> 260.0"),
		"the permanent 200 -> 260 appears ONLY as the labelled after-bonus row")
	check(arm_rows.has("Attack interval 0.65s -> 0.765s") and not has_labelled_row(arm_rows, "Attack interval"),
		"no rate blessing: one interval row, no labelled duplicate")
	var fever_now: WeaponStats = hero.upgrades.build_stats_with_mutations([&"fevered_body"], false, true)
	check(card_rows(menu, &"fevered_body").has(row_text(&"damage", null, live_stats.damage, fever_now.damage))
		and near(fever_now.damage, 250.0 * 0.85), "Fevered Body: current 250 -> %.4f (its cost under the blessing)" % fever_now.damage)
	var speed := float(hero.movement_speed)
	var legs_rows := card_rows(menu, &"mutated_legs")
	check(legs_rows.has(row_text(&"walk", null, hero.get_walk_speed(), speed * 1.25)) and not has_labelled_row(legs_rows, "Walk"),
		"no walking bonus: the plain walk row (%s)" % str(legs_rows))
	# The preview granted nothing.
	check(arena.run_state.mutations.get_owned().is_empty() and hero.get_stats() == live_stats
		and near(float(hero.get_blessing_damage_multiplier()), 1.25), "rendering previews owns nothing and rebuilds nothing")
	# Replacement: Swift Sands (+20% walking) replaces Desert Hunter; the SAME
	# offer is redrawn with fresh values (no reroll, no re-arm, no RNG).
	arena.oasis.apply_blessing(load(SWIFT_SANDS))
	var fingerprint := preview_fingerprint(arena)
	seed(777)
	var expected_random := randi()
	seed(777)
	check(bool(arena.mutation.refresh_previews()), "the redraw runs while the modal is shown")
	check(randi() == expected_random, "a preview redraw never touches the global RNG")
	check(preview_fingerprint(arena) == fingerprint, "the redraw keeps token, IDs, arming, ownership and every buff/RNG state")
	legs_rows = card_rows(menu, &"mutated_legs")
	check(near(float(hero.get_walk_speed()), speed * 1.2) and legs_rows.has(row_text(&"walk", null, hero.get_walk_speed(), speed * 1.5))
		and legs_rows.has(after_bonus(row_text(&"walk", null, speed, speed * 1.25))),
		"Swift Sands: current %.2f -> %.2f, permanent only labelled (%s)" % [hero.get_walk_speed(), speed * 1.5, str(legs_rows)])
	arm_rows = card_rows(menu, &"infected_arm")
	check(arm_rows.has("Damage per hit 200.0 -> 260.0") and not has_labelled_row(arm_rows, "Damage"),
		"after Desert Hunter ended the damage row is the plain current 200 -> 260")
	# Expiry through the real blessing clock: neutral again, same offer.
	arena.oasis.advance_blessing(60.0)
	arena.mutation.refresh_previews()
	legs_rows = card_rows(menu, &"mutated_legs")
	check(near(float(hero.get_walk_speed()), speed) and legs_rows.has(row_text(&"walk", null, speed, speed * 1.25))
		and not has_labelled_row(legs_rows, "Walk") and arena.run_state.mutations.offers_generated == int(fingerprint[2])
		and arena.mutation.get_offer_token() == 1 and menu.present_count == int(fingerprint[4]),
		"expiry redraw: plain rows, same frozen offer, no new presentation")
	# Accept under Desert Hunter: the real result equals the shown "after".
	arena.oasis.apply_blessing(load(DESERT_HUNTER))
	arena.mutation.refresh_previews()
	check(card_rows(menu, &"infected_arm").has("Damage per hit 250.0 -> 325.0"), "Desert Hunter again: 250 -> 325")
	await seconds(0.45)
	arena.mutation.choose(1, &"infected_arm")
	await frames(3)
	check(arena.run_state.mutations.get_owned() == [&"infected_arm"] and near(float(hero.get_stats().damage), 325.0),
		"the accepted Arm really deals the previewed 325 while Desert Hunter runs (%.4f)" % float(hero.get_stats().damage))

	# B) A REAL Soul Harvest burst (8 scythe kills) and its walking cap.
	var reaper: Node = await new_arena(REAPER)
	var soul: Node = reaper.player
	check(give(reaper, &"heavy_slash", 1), "fixture: Soul Harvest rank 1")
	check(await open_pending(reaper, [], [&"mutated_legs", &"infected_arm", &"fevered_body"], 0), "Soul Harvest offer opens")
	var every := int(soul.get_stats().soul_harvest_every)
	for kill in range(every):
		soul.register_scythe_kill()
	check(bool(soul.is_soul_harvest_active()), "fixture: a real Soul Harvest burst runs (frozen while paused)")
	var walk_speed := float(soul.movement_speed)
	var soul_menu: Control = reaper.mutation.menu
	reaper.mutation.refresh_previews()
	var soul_rows := card_rows(soul_menu, &"mutated_legs")
	var capped_after := float(soul.walk_speed_for(1.25))
	check(near(float(soul.get_walk_speed()), walk_speed * 1.25) and near(capped_after, walk_speed * 1.5)
		and soul_rows.has(row_text(&"walk", null, soul.get_walk_speed(), capped_after))
		and soul_rows.has(after_bonus(row_text(&"walk", null, walk_speed, walk_speed * 1.25))),
		"Soul Harvest: current x1.25 -> x1.5 under the walking cap (not x1.5625) (%s)" % str(soul_rows))
	reaper.oasis.apply_blessing(load(SWIFT_SANDS))
	reaper.mutation.refresh_previews()
	soul_rows = card_rows(soul_menu, &"mutated_legs")
	check(near(float(soul.get_walk_speed()), walk_speed * 1.5)
		and soul_rows.has(row_text(&"walk", null, walk_speed * 1.5, walk_speed * 1.5))
		and soul_rows.has(after_bonus(row_text(&"walk", null, walk_speed, walk_speed * 1.25))),
		"Swift Sands + Soul Harvest already at the cap: the honest current row shows no walking gain (%s)" % str(soul_rows))

	# C) Rate blessing at the floor (temporary cap) never hides the card.
	var gun_arena: Node = await new_arena(GUNSLINGER)
	var gun: Node = gun_arena.player
	for rank in range(5):
		give(gun_arena, &"quickdraw", 1)
	gun_arena.oasis.apply_blessing(load(SUNS_FURY))
	check(await open_pending(gun_arena, [], [&"fevered_body", &"infected_arm", &"mutated_legs"], 0), "rate-cap offer opens")
	var fever_rows := card_rows(gun_arena.mutation.menu, &"fevered_body")
	var permanent_before := float(gun.get_stats().interval)
	var permanent_after := float(gun.upgrades.build_stats_with_mutations([&"fevered_body"], false).interval)
	var now_after := float(gun.get_attack_interval(gun.upgrades.build_stats_with_mutations([&"fevered_body"], false, true)))
	check(near(float(gun.get_attack_interval()), 0.25) and near(now_after, 0.25) and near(permanent_before, 0.27, 0.001)
		and fever_rows.has(row_text(&"interval", null, gun.get_attack_interval(), now_after))
		and fever_rows.has(after_bonus(row_text(&"interval", null, permanent_before, permanent_after))),
		"rate blessing at the floor: current 0.25 -> 0.25, permanent 0.27 -> 0.25 labelled (%s)" % str(fever_rows))
	check(bool((gun_arena.mutation.menu.card_views[0] as Dictionary).get("enabled", false)),
		"the temporary cap never disables the durable rate gain")

	# D) Owned Predatory Hunger + conditional Plague Core under Desert Hunter.
	var hunt: Node = await new_arena(GUNSLINGER)
	var pistol: Node = hunt.player
	hunt.oasis.apply_blessing(load(DESERT_HUNTER))
	check(await open_pending(hunt, [&"predatory_hunger"], [&"plague_core", &"infected_arm", &"crystal_veins"], 1),
		"owned-mutation offer opens")
	var hunt_menu: Control = hunt.mutation.menu
	var owned_now: WeaponStats = pistol.get_stats()
	var with_arm: WeaponStats = pistol.upgrades.build_stats_with_mutations([&"predatory_hunger", &"infected_arm"], false, true)
	var near_scenario := LocText.msg("within {meters}m", {"meters": LocText.number(3.0, 0, 1)})
	var far_scenario := LocText.msg("beyond {meters}m", {"meters": LocText.number(3.0, 0, 1)})
	var hunt_arm := card_rows(hunt_menu, &"infected_arm")
	# Step 7 scale contract: the Pistol's near 1.3 / 1.6 are 130 / 160.
	check(near(owned_now.near_damage, 130.0 * 1.25) and near(with_arm.near_damage, 160.0 * 1.25)
		and hunt_arm.has(row_text(&"damage", near_scenario, owned_now.near_damage, with_arm.near_damage))
		and hunt_arm.has(row_text(&"damage", far_scenario, owned_now.far_damage, with_arm.far_damage))
		and hunt_arm.has(after_bonus(row_text(&"damage", near_scenario, 130.0, 160.0))),
		"owned Predatory: near/far current rows from the live stats, permanent labelled (%s)" % str(hunt_arm))
	var infected_word := LocText.msg("while infected")
	var infected_near := LocText.msg("{condition}, {distance}", {"condition": infected_word, "distance": near_scenario})
	var plague_before: WeaponStats = pistol.upgrades.build_stats_with_mutations([&"predatory_hunger"], true, true)
	var plague_after: WeaponStats = pistol.upgrades.build_stats_with_mutations([&"predatory_hunger", &"plague_core"], true, true)
	var plague_rows := card_rows(hunt_menu, &"plague_core")
	check(near(plague_after.near_damage, 155.0 * 1.25)
		and plague_rows.has(row_text(&"damage", infected_near, plague_before.near_damage, plague_after.near_damage))
		and plague_rows.has(row_text(&"walk", infected_word, pistol.walk_speed_for(1.0), pistol.walk_speed_for(1.15))),
		"Plague Core: the infected/near scenario with the active blessing and the infected walk (%s)" % str(plague_rows))
	await seconds(0.45)
	hunt.mutation.choose(2, &"plague_core")
	await frames(3)
	hunt.run_state.immunity_remaining = 0.0
	check(hunt.run_state.register_hit() == RunState.HIT_INFECTED, "fixture: infected after accepting Plague Core")
	hunt.run_state.immunity_remaining = 1.0e6
	check(near(float(pistol.get_stats().near_damage), plague_after.near_damage)
		and near(float(pistol.get_walk_speed()), float(pistol.walk_speed_for(1.15))),
		"the real infected near damage and walk equal the previewed scenario (%.4f)" % float(pistol.get_stats().near_damage))


func _test_shards_arena() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	check(near(float(arena.shard_collection_radius()), 1.75), "no mutation: the normal 1.75 m radius")
	own_in_arena(arena, [&"crystal_veins"])
	check(near(float(arena.shard_collection_radius()), 3.75) and int(arena.shards.get_xp_bonus_percent()) == 10,
		"Crystal Veins: 3.75 m and +10% through the central bonus pipeline")
	var oasis_key := oasis_source(arena)
	arena.shards.set_xp_bonus_source(oasis_key, 25)
	check(int(arena.shards.get_xp_bonus_percent()) == 35, "Oasis perk 25% + Crystal 10% = 35% once")
	arena.shards.set_xp_bonus_source(oasis_key, 0)
	check(bool(arena.resonance.grant_reward_buff()) and near(float(arena.shard_collection_radius()), 7.0),
		"an active Resonance stays 7 m TOTAL (never 9 m)")
	var hero: Node3D = arena.player
	var total_before: int = arena.run_state.total_xp
	var bonus_before: int = arena.shards.model.bonus_earned_total
	arena.shards.drop(hero.global_position + Vector3(3.0, 0.0, 0.0), 40)
	# Explicit bounded model time (headless frame deltas are tiny).
	for step in range(20):
		arena.advance_frame(0.05)
	var gained: int = arena.run_state.total_xp - total_before
	check(gained == 44 and arena.shards.model.bonus_earned_total == bonus_before + 4,
		"a collected 40 XP Shard pays 40 + 4 bonus (%d)" % gained)
	var plain: Node = await new_arena(GUNSLINGER)
	var cure: Node3D = plain.cures.spawn_cure(plain.player.global_position + Vector3(3.0, 0.0, 0.0), false)
	own_in_arena(plain, [&"crystal_veins"])
	var cure_position: Vector3 = cure.global_position if cure != null else Vector3.ZERO
	plain.shards.drop(plain.player.global_position + Vector3(0.0, 0.0, 5.0), 3)
	for step in range(20):
		plain.advance_frame(0.05)
	await physics(2)
	var cure_moved := true
	if cure != null and is_instance_valid(cure):
		cure_moved = Vector2(cure.global_position.x - cure_position.x, cure.global_position.z - cure_position.z).length() > 0.001
	check(not cure_moved and int(plain.cures.resonance_pull_count()) == 0, "Crystal Veins never attracts a physical Cure")
	check(plain.shards.model.live_count() == 1, "a Shard 5 m away stays outside 3.75 m")
