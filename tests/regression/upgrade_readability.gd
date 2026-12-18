extends SceneTree

# ---------------------------------------------------------------------------
# UPGRADE READABILITY: the readable level-up, oasis and mutation cards.
# Headless; pure presentation models first, then REAL composed arenas under
# all four persistence leases (the real input/locale/audio/progress files are
# compared by SHA-256 before and after).
#
#   numbers     LocText.format_number (decimal comma, grouping, trimming, no
#               "-0"), UpgradePresentation.percent_text (adaptive precision,
#               never a false "+0%")
#   catalog     EVERY shipped rank of exactly the ten own combat cards of
#               the Gunslinger, Scattergunner and Desert Reaper (eight before
#               the Character Skill Expansion), plus Dune
#               Mastery, plus the Insight card at separate Insight rank
#               0/1/2/MAX through RunState provenance + InsightState: rows come
#               from the real stats (before = stats, after = stats_after),
#               a benefit row, one primary row, no stat keys / "off" / raw
#               multipliers / generic fallback lines / placeholders, NEW and
#               "Next rank: r/max" correct, decrease-is-good tones; German and
#               Polish use the decimal comma
#   examples    the approved Soul Harvest / Long Reach / Sharpened Edge
#               cards (also with Infected Arm: 2.6 -> 2.91 per hit since the
#               mutation pool's approved +30%), relative
#               next-rank percentages, Quickdraw rate gain, a capped rank,
#               Split Shot / Extra Pellets volley sharing, Heavy Impact new and
#               derived, Deadeye points, Hot Barrel, Sand Step, Bleeding Edge,
#               Execution, Pierce, Ricochet, Breach Shot, Double Blast,
#               Tight Choke, Whirlwind, Dune Sight, a blessing-scaled card,
#               high-rank Mastery
#   artwork     empty by default for every stable id, an Inspector/test
#               texture bound by id (override wins), disjoint id families
#   characters  card titles without (Easy)/(Medium)/(Hard) in EN/DE/PL, the
#               two-line heading, ids and menu order unchanged
#   oasis       tones of Offering (cost + benefit), replacement vs refresh,
#               Resonant Water beside a blessing, full pouch, grouped XP,
#               localized previews without redraw
#   mutation    every benefit green, every downside red/orange with its sign,
#               real combined before/after values from hypothetical builds of
#               a frozen pool offer, Remain Human neutral, a card without real
#               benefit disabled with its reason (full pool coverage:
#               tests/regression/mutation_pool.gd)
#   real modals the level-up modal (header, whole-card input, empty frames,
#               marker, hidden reroll slot, live glyphs for keyboard /
#               PlayStation / Xbox, EN/DE/PL and 640x480/1280x720/1920x1080
#               re-render without reroll/re-arming, bounded layout, disabled
#               and fewer cards, held attack/confirm, rapid double click,
#               queued levels, ranks/XP/clock unaffected, a test texture); the
#               oasis modal (cost and replacement rows, full pouch with fewer
#               cards, same-blessing refresh, frozen token); the mutation
#               modal (four reachable cards incl. Remain Human, scroll follows
#               focus, held input across successive modal types, keyboard
#               Remain Human)
# Waits are fixed frame counts or the menus' own arming delays.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/upgrade_readability.gd
# Prints "UPGRADE READABILITY checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const UPGRADES := preload("res://scripts/upgrades/upgrade_catalog.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OASIS_RULES := "res://data/run/standard_oasis_reward_rules.tres"
const RUN_RULES := "res://data/run/standard_run_rules.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const MODE_ENDLESS := 0
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_OASIS := 5
const FLOW_MUTATION := 7
const SEED := 6262
const PAD := 4
const SIZES := [Vector2i(640, 480), Vector2i(1280, 720), Vector2i(1920, 1080)]
# Oasis catalogue (player health and damage, docs/ARCHITECTURE.md "Medkits"): mend_wounds is part
# of the pool now; listed so a test-only pool zeroes it like every other id.
const OASIS_IDS: Array[StringName] = [&"drink", &"supplies", &"fresh_insight", &"resonant_water",
	&"cleansing_spring", &"offering", &"swift_sands", &"suns_fury", &"desert_hunter", &"steady_pulse",
	&"oasis_ward", &"buried_talisman", &"mend_wounds"]
const GOOD := &"good"
const BAD := &"bad"
const NEUTRAL := &"neutral"
const CONDITION := &"condition"
const UNAVAILABLE := &"unavailable"
# Row key -> the WeaponStats field its before/after values must equal.
const FIELD_OF_KEY := {&"attack_rate": "interval", &"interval": "interval", &"damage_percent": "damage",
	&"damage": "damage", &"reach": "melee_reach", &"arc": "arc_degrees", &"range": "projectile_range",
	&"crit": "crit_chance", &"impact": "impact_damage", &"knockback": "knockback", &"projectiles": "projectile_count",
	&"dash_cooldown": "dash_cooldown", &"bleed": "bleed_fraction", &"whirlwind": "whirlwind_every",
	&"soul_trigger": "soul_harvest_every", &"hot_trigger": "hot_barrel_every", &"pierce": "pierce",
	&"ricochet": "ricochet", &"double_blast": "double_blast_chance", &"spread": "spread_degrees",
	&"execute": "execute_damage_mult", &"bleed_stacks": "bleed_stacks"}
# INSIGHT REWORK (deliberate expected-delta): the catalog walk describes
# EXACTLY these own combat cards per character, in catalog order. Dune Sight
# is the separate Insight rank, never an ordinary rank, and is covered by
# _check_insight_card_ranks().
# CHARACTER SKILL EXPANSION (deliberate expected-delta): ten own cards per
# character, 30 in total (formerly eight / 24): Steady Hand and Powder Mark
# (Gunslinger), Backpedal and Shrapnel Charge (Scattergunner), Blood Path and
# Harvest Swing (Desert Reaper) are appended to the catalog, so they follow
# the original eight. Same per-rank row/stat checks.
const COMBAT_CARD_IDS := {
	GUNSLINGER: [&"quickdraw", &"heavy_rounds", &"split_shot", &"deadeye", &"piercing_rounds", &"ricochet",
		&"long_barrel", &"execution", &"steady_hand", &"powder_mark"],
	REAPER: [&"swift_cuts", &"sharpened_edge", &"long_reach", &"wide_sweep", &"heavy_slash", &"bleeding_edge",
		&"whirlwind", &"sand_step", &"blood_path", &"harvest_swing"],
	SCATTERGUNNER: [&"fast_pump", &"buckshot", &"extra_pellets", &"tight_choke", &"long_shells", &"stopping_power",
		&"breach_shot", &"double_blast", &"backpedal", &"shrapnel_charge"],
}
const OWN_CARDS_PER_CHARACTER := 10
const INSIGHT_CARD := &"dune_sight"
# What the Insight card's next separate rank (index = current rank) reveals.
const INSIGHT_STAGE_TEXTS := ["Insight 1: follow the Lost Tracks of a vanished caravan",
	"Insight 2: open the Memory Cache the tracks lead to",
	"Insight 3: wake the Echo Shrine and reveal the Mirrored Oasis"]
# Row keys whose numbers improve when they DROP (fewer seconds / kills ...).
const LOWER_IS_BETTER := [&"interval", &"attack_rate", &"dash_cooldown", &"whirlwind", &"soul_trigger",
	&"hot_trigger", &"spread"]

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
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	# Pure presentation.
	_test_numbers()
	_test_catalog_walk()
	_test_catalog_locales()
	_test_examples()
	_test_artwork_binding()
	_test_character_titles()
	_test_oasis_model()
	_test_mutation_options()
	# Real modals.
	await _test_upgrade_modal()
	await _test_upgrade_input_safety()
	await _test_upgrade_edge_layouts()
	await _test_oasis_modal()
	await _test_oasis_full_pouch_and_refresh()
	await _test_mutation_modal()
	await _test_mutation_human_keyboard()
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
	print("UPGRADE READABILITY checks=%d failures=%d" % [checks, failures])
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


func state_for(character: int) -> UpgradeState:
	return UpgradeState.new(CHARACTERS.get_definition(character))


func texts(view: Dictionary) -> Array:
	var result: Array = []
	for row: Dictionary in view.get("rows", []):
		result.append(String(row.get("text", "")))
	return result


func tones(view: Dictionary) -> Array:
	var result: Array = []
	for row: Dictionary in view.get("rows", []):
		result.append(StringName(row.get("tone", &"")))
	return result


func row_with(view: Dictionary, key: StringName) -> Dictionary:
	for row: Dictionary in view.get("rows", []):
		if StringName(row.get("key", &"")) == key:
			return row
	return {}


func describe_text(view: Dictionary) -> String:
	return "%s | %s" % [str(view.get("title", "")), " / ".join(PackedStringArray(texts(view)))]


func meet_prerequisites(state: UpgradeState, definition: UpgradeDefinition) -> void:
	# CHARACTER SKILL EXPANSION (deliberate expected-delta): recursive, because
	# Blood Path needs Bleeding Edge 1, which itself needs Sharpened Edge 1.
	# Single-level prerequisites behave exactly as before.
	for key: Variant in definition.prerequisites.keys():
		var parent := state.get_definition(StringName(key))
		if parent != null:
			meet_prerequisites(state, parent)
		while state.get_rank(StringName(key)) < int(definition.prerequisites[key]):
			if not state.apply(StringName(key)):
				break


func mutated(character: int, mutation: StringName) -> UpgradeState:
	# MUTATION POOL: own exactly this mutation through the validated snapshot
	# adapter (seeded offers need not contain a specific card).
	var state := state_for(character)
	var identity := MutationState.new()
	identity.restore_snapshot({"version": 2, "owned": [String(mutation)]})
	state.bind_mutations(identity)
	return state


func pool_rules(weights: Dictionary) -> OasisRewardRules:
	# A TEST-ONLY copy of the shipped rules where only the given options can
	# be drawn. The shared file is untouched.
	var shipped: OasisRewardRules = load(OASIS_RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in OASIS_IDS:
		all[id] = 0.0
	# Insight choice sources: the appended Sharpened Sight option is also 0 unless a
	# test asks for it (a missing id would get its default weight).
	all[&"sharpened_sight"] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


func oasis_context() -> Dictionary:
	return {"interval": 0.45, "interval_floor": 0.25, "walk_speed": 8.0, "damage": 1.0, "can_deposit": true,
		"site": Vector3(3.0, 0.0, 4.0), "ground_cure_room": true, "resonance_ready": true, "resonance_remaining": 12.0}


func rendered_lines(option: Dictionary) -> Array:
	var result: Array = []
	for line: Variant in option.get("lines", []):
		result.append(LocText.render(line))
	return result


func line_with(option: Dictionary, needle: String) -> int:
	var lines := rendered_lines(option)
	for index in range(lines.size()):
		if String(lines[index]).contains(needle):
			return index
	return -1


func new_arena(character: int = GUNSLINGER, rules: OasisRewardRules = null) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = MODE_ENDLESS
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	if rules != null:
		arena.set("oasis_reward_rules", rules)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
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
	# deferred UPGRADE modal. A preset offer replaces the controller's draw
	# for representative cards (the controller presents the stored offer).
	if not offer.is_empty():
		var stored: Array[StringName] = []
		for id: Variant in offer:
			stored.append(StringName(id))
		arena.level_ups.current_offer = stored
	for index in range(levels):
		arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	return int(arena.flow_state) == FLOW_UPGRADE and bool(arena.upgrade_menu.visible)


func open_oasis(arena: Node) -> bool:
	paused = true
	if int(arena.flow_state) != FLOW_PLAYING:
		return false
	if not is_instance_valid(arena.oases.site) and not bool(arena.oases.debug_spawn_now()):
		return false
	arena.player.global_position = arena.oases.site.global_position + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(4)
	return int(arena.flow_state) == FLOW_OASIS and bool(arena.oasis_menu.visible)


func open_mutation(arena: Node, queued_levels: int = 0) -> bool:
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	if state.register_hit() != RunState.HIT_INFECTED:
		return false
	state.immunity_remaining = 9999.0
	state.collect_cure()
	for index in range(queued_levels):
		state.grant_bonus_level()
	arena.notify_infection_cleared()
	await frames(4)
	return int(arena.flow_state) == FLOW_MUTATION and bool(arena.mutation.menu.visible)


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
	await frames(2)


func visible_cards(menu: Control) -> Array:
	var result: Array = []
	for card: Variant in menu.choices:
		if card is ChoiceCard and (card as ChoiceCard).visible:
			result.append(card)
	return result


func check_cards_input_safe(menu: Control, label: String) -> void:
	# Whole-card input: every child of a card is mouse-transparent and
	# unfocusable, the card itself is the one focus/click target.
	var safe := true
	for card: Variant in menu.choices:
		if not (card is ChoiceCard):
			safe = false
			continue
		for node in _descendants(card as Node):
			var control := node as Control
			if control == null:
				continue
			if control.mouse_filter != Control.MOUSE_FILTER_IGNORE or control.focus_mode != Control.FOCUS_NONE:
				safe = false
				print("  input-capturing child: ", control.get_path())
	check(safe, "%s: card children never take mouse or focus input" % label)


func _descendants(node: Node) -> Array:
	var result: Array = []
	for child in node.get_children():
		result.append(child)
		result.append_array(_descendants(child))
	return result


func check_layout(menu: Control, label: String, expected_cards: int) -> void:
	# Bounded layout at the CURRENT window size: the panel lies inside the
	# logical canvas, header and footer are on screen, every visible card is
	# reachable (inside the scroll viewport once focused) and every text
	# control keeps its full wrapped height inside its card at a readable
	# physical font size.
	var layout: ChoiceModalLayout = menu.layout
	var canvas := Rect2(Vector2.ZERO, menu.get_viewport_rect().size)
	var panel: Control = menu.get_panel()
	check(canvas.grow(1.0).encloses(panel.get_global_rect()), "%s: the panel lies inside the canvas (%s in %s)"
		% [label, panel.get_global_rect(), canvas])
	check(canvas.grow(1.0).encloses(layout.header.get_global_rect()) and canvas.grow(1.0).encloses(layout.footer.get_global_rect()),
		"%s: header and prompt footer stay on screen" % label)
	check(layout.prompt_bar.is_visible_in_tree() and layout.confirm_bar.is_visible_in_tree(), "%s: live prompt bars shown" % label)
	# Level-up rerolls patch: ONLY the level-up menu fills the slot with its
	# real RerollButton; every other family keeps it empty and hidden.
	var reroll_button: Button = null
	if "reroll_button" in menu:
		reroll_button = menu.get("reroll_button") as Button
	if reroll_button != null:
		check(layout.reroll_slot.visible and layout.reroll_slot.get_child_count() == 1
			and layout.reroll_slot.get_child(0) == reroll_button and layout.reroll_slot.focus_mode == Control.FOCUS_NONE
			and reroll_button.is_visible_in_tree() and canvas.grow(1.0).encloses(reroll_button.get_global_rect())
			and (reroll_button.disabled == (reroll_button.focus_mode == Control.FOCUS_NONE)),
			"%s: the level-up reroll slot holds the visible reroll button (focusable only when enabled)" % label)
	else:
		check(not layout.reroll_slot.visible and layout.reroll_slot.get_child_count() == 0
			and layout.reroll_slot.focus_mode == Control.FOCUS_NONE, "%s: the reserved reroll slot is empty, hidden, unfocusable" % label)
	var cards := visible_cards(menu)
	check(cards.size() == expected_cards, "%s: %d visible cards (%d)" % [label, expected_cards, cards.size()])
	var shrink := float(root.size.y) / maxf(menu.get_viewport_rect().size.y, 1.0)
	var texts_ok := true
	var readable := true
	for card: ChoiceCard in cards:
		var card_rect := card.get_global_rect()
		for text_control: Label in card.get_text_controls():
			var rect := text_control.get_global_rect()
			if text_control.text.is_empty() or not card_rect.grow(1.0).encloses(rect) \
					or rect.size.y + 1.0 < text_control.get_combined_minimum_size().y:
				texts_ok = false
				print("  clipped text: ", text_control.text, " ", rect, " in ", card_rect)
			var font_size := text_control.get_theme_font_size("font_size")
			if float(font_size) * shrink < 9.5:
				readable = false
		var frame := card.art_frame.get_global_rect()
		if frame.size.x < 20.0 or not is_equal_approx(frame.size.x, frame.size.y):
			texts_ok = false
	check(texts_ok, "%s: every card line keeps its full height inside its card; artwork frames stay square" % label)
	check(readable, "%s: card text stays at least 9.5 physical px" % label)


func check_reachable(menu: Control, label: String) -> void:
	# Focus each enabled card in turn: the bounded scroll area brings it fully
	# into view (no dead or unreachable target).
	var layout: ChoiceModalLayout = menu.layout
	var reachable := true
	for card: ChoiceCard in visible_cards(menu):
		if card.disabled:
			continue
		card.grab_focus()
		await frames(3)
		var view_rect := layout.scroll.get_global_rect().grow(1.0)
		if not view_rect.encloses(card.get_global_rect()) or not card.is_selected_card():
			reachable = false
			print("  unreachable card: ", card.name, " ", card.get_global_rect(), " in ", view_rect)
	check(reachable, "%s: every enabled card scrolls fully into view when focused" % label)


func check_single_selection(menu: Control, label: String) -> void:
	var selected := 0
	for card: ChoiceCard in visible_cards(menu):
		if card.is_selected_card():
			selected += 1
	check(selected == 1, "%s: exactly one card carries the selection marker (%d)" % [label, selected])


# ------------------------------------------------------------------ numbers --

func _test_numbers() -> void:
	gl.set_locale_now("en")
	check(LocText.format_number(2.5, 1, 2) == "2.5" and LocText.format_number(3.0, 1, 2) == "3.0"
		and LocText.format_number(2.24, 1, 2) == "2.24" and LocText.format_number(1.5, 0, 2) == "1.5"
		and LocText.format_number(4.0, 0, 1) == "4", "English numbers trim zeros down to the minimum decimals")
	check(LocText.format_number(-0.001, 0, 2) == "0" and LocText.format_number(-1.25, 1, 2) == "-1.25", "no negative zero; real negatives keep the sign")
	check(LocText.format_number(1234.0, 0, 0) == "1234" and LocText.format_number(1234567.0, 0, 0) == "1,234,567",
		"English groups integers from five digits")
	gl.set_locale_now("de")
	check(LocText.format_number(2.5, 1, 2) == "2,5" and LocText.format_number(1234567.0, 0, 0) == "1.234.567",
		"German decimal comma and dot grouping")
	gl.set_locale_now("pl")
	# Polish groups with the real U+00A0 NO-BREAK SPACE (never an ASCII space,
	# which could wrap a number across two lines).
	var polish_grouped := LocText.format_number(12500.0, 0, 0)
	var nbsp := String.chr(0x00A0)
	check(LocText.format_number(0.3, 1, 2) == "0,3" and polish_grouped == "12" + nbsp + "500"
		and not polish_grouped.contains(String.chr(0x0020)) and polish_grouped.unicode_at(2) == 0x00A0,
		"Polish decimal comma and no-break-space (U+00A0) grouping (code point %d)"
		% (polish_grouped.unicode_at(2) if polish_grouped.length() > 2 else -1))
	# The same expectation written with a literal U+00A0 (byte-checked in
	# review); the explicit code-point check above is the authoritative one.
	check(polish_grouped == "12 500" and not polish_grouped.contains(" "),
		"Polish grouping equals the literal no-break-space expectation (never an ASCII space)")
	check(LocText.render(LocText.msg("{value} m", {"value": LocText.number(3.25, 1, 2)})).begins_with("3,25"),
		"a frozen number parameter renders in the current language")
	gl.set_locale_now("en")
	check(UpgradePresentation.percent_text(25.0) == "25" and UpgradePresentation.percent_text(10.71) == "11"
		and UpgradePresentation.percent_text(8.7) == "8.7" and UpgradePresentation.percent_text(0.5) == "0.5",
		"adaptive percent precision")
	var tiny := UpgradePresentation.percent_text(0.0045)
	check(not tiny.is_empty() and tiny != "0" and tiny.contains("0.00"), "a tiny valid gain keeps enough precision (%s)" % tiny)
	check(UpgradePresentation.percent_text(0.0000001).begins_with("<"), "a vanishing gain says '<' instead of 0")
	var pair := UpgradePresentation.pair_text(1.0, 1.004, 1, 2)
	check(pair[0] != pair[1], "a before/after pair gains precision until it differs (%s)" % str(pair))


# ------------------------------------------------------------------ catalog --

func _check_view(view: Dictionary, state: UpgradeState, definition: UpgradeDefinition, label: String) -> void:
	var rows: Array = view.get("rows", [])
	var rank := state.get_rank(definition.id)
	check(bool(view.get("enabled", false)) and not rows.is_empty(), "%s: enabled with rows" % label)
	var good := 0
	var primary := 0
	var clean := true
	var truthful := true
	var direction := true
	var before := state.stats
	var after := state.stats_after(definition.id)
	for row: Dictionary in rows:
		var text := String(row.get("text", ""))
		var tone := StringName(row.get("tone", &""))
		var key := StringName(row.get("key", &""))
		if tone == GOOD:
			good += 1
		if bool(row.get("primary", false)):
			primary += 1
		if text.is_empty() or text.contains("{") or text.contains("}") or text.contains(" off") or text.begins_with("off") \
				or RegEx.create_from_string("\\bx\\d").search(text) != null or text.contains("_mult") or text.contains("_every") \
				or not ChoiceCard.TONES.has(tone) or bool(row.get("generic", false)):
			clean = false
			print("  unclear row in %s: %s (%s)" % [label, text, tone])
		if FIELD_OF_KEY.has(key) and is_finite(float(row.get("after", NAN))):
			var field := String(FIELD_OF_KEY[key])
			if not is_equal_approx(float(row["after"]), after.get_field_value(field)) \
					or (is_finite(float(row.get("before", NAN))) and not is_equal_approx(float(row["before"]), before.get_field_value(field))):
				truthful = false
				print("  row %s in %s disagrees with stats (%s -> %s)" % [key, label, row.get("before"), row.get("after")])
		if LOWER_IS_BETTER.has(key) and tone != NEUTRAL and is_finite(float(row.get("after", NAN))) \
				and float(row["after"]) < float(row.get("before", INF)) and tone != GOOD:
			direction = false
	check(good >= 1 and primary == 1, "%s: at least one benefit and exactly one primary row" % label)
	check(clean, "%s: plain rows (no stat keys, 'off', raw multipliers, placeholders or generic lines)" % label)
	check(truthful, "%s: every number equals the real before/after stats" % label)
	check(direction, "%s: a smaller cooldown/interval/N is shown as a benefit" % label)
	var expected_rank := LocText.tr_format("Next rank: {rank}/{max}", {"rank": rank + 1, "max": definition.max_rank})
	check(bool(view.get("is_new", false)) == (rank == 0) and (String(view.get("badge", "")) == "NEW") == (rank == 0)
		and String(view.get("rank", "")) == expected_rank, "%s: NEW badge and '%s'" % [label, expected_rank])


func _test_catalog_walk() -> void:
	gl.set_locale_now("en")
	var covered := {}
	var walked_ids := {}
	for character in range(CHARACTERS.count()):
		var character_definition: CharacterDefinition = CHARACTERS.get_definition(character)
		var character_ids: Array = []
		walked_ids[character] = character_ids
		var pool := state_for(character).pool
		for definition: UpgradeDefinition in pool:
			if definition.is_uncapped():
				continue
			var state := state_for(character)
			meet_prerequisites(state, definition)
			for rank in range(definition.max_rank):
				if not state.is_eligible(definition.id):
					break
				var label := "%s %s r%d" % [character_definition.id, definition.id, rank + 1]
				_check_view(UpgradePresentation.describe(state, definition.id), state, definition, label)
				covered[String(character_definition.id) + "/" + String(definition.id)] = rank + 1
				if not character_ids.has(definition.id):
					character_ids.append(definition.id)
				check(state.apply(definition.id), "%s applies" % label)
	# INSIGHT REWORK (deliberate expected-delta): exactly the own combat cards
	# per character (see COMBAT_CARD_IDS); Dune Sight stays in the shared
	# catalog pool but is never an ordinary rank, so the walk skips it.
	# CHARACTER SKILL EXPANSION (deliberate expected-delta): ten per character
	# and 30 in total, formerly eight and 24. Same per-rank row/stat checks.
	for character in range(CHARACTERS.count()):
		var character_definition: CharacterDefinition = CHARACTERS.get_definition(character)
		var expected_ids: Array = COMBAT_CARD_IDS.get(character, [])
		var walked: Array = walked_ids.get(character, [])
		check(expected_ids.size() == OWN_CARDS_PER_CHARACTER and walked == expected_ids,
			"%s: the walk described exactly its ten own combat cards (%s)" % [character_definition.id, walked])
	check(covered.size() == OWN_CARDS_PER_CHARACTER * 3,
		"every shipped finite combat card of all three characters was described (%d)" % covered.size())
	_check_insight_card_ranks()
	# Mastery: alone in a test pool it is eligible at once (pool exhausted).
	var mastery: UpgradeDefinition = UPGRADES.get_definition(&"dune_mastery")
	for character in range(CHARACTERS.count()):
		var state := UpgradeState.new(CHARACTERS.get_definition(character), [mastery])
		var view := UpgradePresentation.describe(state, &"dune_mastery")
		check(texts(view).size() >= 1 and String(texts(view)[0]) == "+10% damage" and String(view.rank) == "Next rank: 1",
			"Mastery rank 1: +10%% damage, uncapped rank (%s)" % describe_text(view))
		state.ranks[&"dune_mastery"] = 10000
		state.refresh_stats()
		view = UpgradePresentation.describe(state, &"dune_mastery")
		var first := String(texts(view)[0]) if not texts(view).is_empty() else ""
		check(first.begins_with("+") and first != "+0% damage" and RegEx.create_from_string("[1-9]").search(first) != null
			and String(view.rank) == "Next rank: 10001" and not bool(view.is_new),
			"Mastery rank 10001: a tiny real gain is never '+0%%' (%s)" % first)
		var row := row_with(view, &"damage")
		check(is_equal_approx(float(row.get("after", 0.0)), state.stats_after(&"dune_mastery").damage),
			"Mastery per-hit value matches the real next-rank stats")


func insight_context(run_state: RunState) -> Dictionary:
	# The same shape LevelUpController.choice_context() freezes for the head
	# choice: provenance from RunState, rank from the run's separate
	# InsightState.
	var head := run_state.peek_choice()
	var qualifies: bool = head.get("insight", false) == true
	return {"source": head.get("source", &""), "insight": qualifies, "serial": run_state.choice_serial(),
		"insight_rank": run_state.insight.get_rank(), "insight_max": InsightState.MAX_RANK}


func _check_insight_card_ranks() -> void:
	# INSIGHT REWORK: the Insight card at separate rank 0, 1, 2 (and 3 = MAX)
	# for every character, through the REAL separate APIs: a RunState with
	# frozen choice provenance (grant_bonus_level), its InsightState raised
	# only by grant_rank(SOURCE_CHEST_CHOICE), and UpgradePresentation.describe
	# with that context. The UpgradeState never gains a rank or a skill slot.
	var run_rules: RunRules = load(RUN_RULES)
	for character in range(CHARACTERS.count()):
		var character_definition: CharacterDefinition = CHARACTERS.get_definition(character)
		var who := String(character_definition.id)
		var state := state_for(character)
		var stats_before := state.stats
		check(state.get_definition(INSIGHT_CARD) != null and not state.is_eligible(INSIGHT_CARD)
			and state.check_rank_up(INSIGHT_CARD) == UpgradeState.REASON_SOURCE_REQUIRED and not state.apply(INSIGHT_CARD),
			"%s: Dune Sight is in the shared pool but never an ordinary rank (source_required)" % who)
		var run_state := RunState.new(run_rules)
		# An ordinary (unqualified) bonus head: the card is shown disabled.
		check(run_state.grant_bonus_level() > 0, "%s: an unqualified bonus level is queued" % who)
		var plain_context := insight_context(run_state)
		var plain := UpgradePresentation.describe(state, INSIGHT_CARD, plain_context)
		check(not bool(plain_context.insight) and not bool(plain.get("enabled", true))
			and StringName(plain.get("reason", &"")) == UpgradeState.REASON_SOURCE_REQUIRED
			and not texts(plain).is_empty() and String(texts(plain)[0]) == "Only from a boss or Cistern reward chest choice",
			"%s: unqualified head -> disabled Insight card with its source rule (%s)" % [who, describe_text(plain)])
		check(run_state.consume_level_up(), "%s: the unqualified head is consumed" % who)
		# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): Insight is
		# the permanent shared node. A boss chest level that still asks for
		# Insight eligibility queues an UNQUALIFIED head, the card stays
		# disabled with its source rule and no chest-choice grant raises the
		# rank. The card's presentation per rank is still verified below with
		# an EXPLICIT presentation context (the rank set by the gated fixture
		# path), so its readability contract is kept for the shipped data.
		check(run_state.grant_bonus_level(RunState.CHOICE_SOURCE_BOSS_CHEST, true) > 0
			and not bool(insight_context(run_state).insight) and run_state.qualifying_choices() == 0,
			"%s: a legacy 'qualifying' boss chest level is queued UNQUALIFIED" % who)
		check(not run_state.insight.grant_rank(InsightState.SOURCE_CHEST_CHOICE)
			and not run_state.insight.grant_rank(InsightState.SOURCE_OASIS) and run_state.insight.get_rank() == 0,
			"%s: the retired chest / Oasis grant sources raise nothing" % who)
		check(run_state.consume_level_up(), "%s: that head is consumed" % who)
		for insight_rank in range(InsightState.MAX_RANK + 1):
			var label := "%s Insight rank %d" % [who, insight_rank]
			run_state.insight.set_rank(insight_rank)
			var context := insight_context(run_state)
			context["insight"] = true
			check(StringName(context.source) == &"" and int(context.insight_rank) == insight_rank
				and run_state.insight.get_rank() == insight_rank,
				"%s: explicit presentation context carries the separate rank" % label)
			var view := UpgradePresentation.describe(state, INSIGHT_CARD, context)
			var primary := 0
			for row: Dictionary in view.get("rows", []):
				if bool(row.get("primary", false)):
					primary += 1
			check(bool(view.get("insight", false)) and String(view.get("badge", "")) == "INSIGHT"
				and int(view.get("current_rank", -1)) == insight_rank and int(view.get("max_rank", -1)) == InsightState.MAX_RANK
				and bool(view.get("is_new", false)) == (insight_rank == 0),
				"%s: INSIGHT badge, separate current/max rank, NEW only at rank 0" % label)
			check(run_state.insight.get_rank() == insight_rank and state.ranks.is_empty() and state.get_selected_count() == 0,
				"%s: describing changes neither the Insight rank nor the build" % label)
			if insight_rank < InsightState.MAX_RANK:
				var expected_rank := LocText.tr_format("Insight rank: {rank}/{max}",
					{"rank": insight_rank + 1, "max": InsightState.MAX_RANK})
				check(bool(view.get("enabled", false)) and String(view.get("rank", "")) == expected_rank
					and texts(view) == [String(INSIGHT_STAGE_TEXTS[insight_rank]),
						"Separate Insight rank: no skill slot, no combat stats", "Takes this chest's level-up choice"]
					and tones(view) == [GOOD, NEUTRAL, CONDITION] and primary == 1,
					"%s: '%s', next stage, separate rank, choice cost (%s)" % [label, expected_rank, describe_text(view)])
				var stage := row_with(view, &"insight")
				check(is_equal_approx(float(stage.get("before", NAN)), float(insight_rank))
					and is_equal_approx(float(stage.get("after", NAN)), float(insight_rank + 1)),
					"%s: the stage row's before/after are the real separate ranks" % label)
				check(not run_state.insight.grant_rank(InsightState.SOURCE_CHEST_CHOICE)
					and run_state.insight.get_rank() == insight_rank,
					"%s: CHANGED CONTRACT: no chest-choice grant raises the rank any more" % label)
			else:
				check(not bool(view.get("enabled", true)) and String(view.get("rank", "")) == "MAX"
					and StringName(view.get("reason", &"")) == UpgradeState.REASON_INSIGHT_MAXED
					and texts(view) == ["Insight is already at its highest rank",
						"Separate Insight rank: no skill slot, no combat stats", "Takes this chest's level-up choice"]
					and tones(view) == [UNAVAILABLE, NEUTRAL, CONDITION] and primary == 0,
					"%s: MAX, disabled with its reason, no stage row (%s)" % [label, describe_text(view)])
				check(not run_state.insight.grant_rank(InsightState.SOURCE_CHEST_CHOICE)
					and run_state.insight.get_rank() == InsightState.MAX_RANK,
					"%s: no grant beyond the cap" % label)
		check(state.ranks.is_empty() and state.get_selected_count() == 0 and state.stats == stats_before,
			"%s: the Insight card never gave a combat rank, skill slot or stat change" % who)


func _test_catalog_locales() -> void:
	# First rank of every card in German and Polish: decimal commas only.
	var point_decimal := RegEx.create_from_string("\\d\\.\\d")
	for locale in ["de", "pl"]:
		gl.set_locale_now(locale)
		var clean := true
		for character in range(CHARACTERS.count()):
			for definition: UpgradeDefinition in state_for(character).pool:
				var state := state_for(character)
				meet_prerequisites(state, definition)
				if not state.is_eligible(definition.id):
					continue
				var view := UpgradePresentation.describe(state, definition.id)
				for text: String in texts(view):
					if point_decimal.search(text) != null or text.contains("{"):
						clean = false
						print("  %s row: %s" % [locale, text])
		check(clean, "%s: every first-rank row uses the decimal comma and resolves its placeholders" % locale)
	gl.set_locale_now("en")


func _test_examples() -> void:
	gl.set_locale_now("en")
	var reaper := state_for(REAPER)
	# Approved concept card 1: SOUL HARVEST, first rank.
	var soul := UpgradePresentation.describe(reaper, &"heavy_slash")
	check(texts(soul) == ["After 8 scythe kills", "+25% walking speed", "for 1.5s"]
		and tones(soul) == [CONDITION, GOOD, NEUTRAL] and bool(soul.rows[1].primary),
		"Soul Harvest: condition, +25%% walking speed, for 1.5s (%s)" % describe_text(soul))
	check(String(soul.title) == "SOUL HARVEST" and String(soul.badge) == "NEW" and String(soul.rank) == "Next rank: 1/3",
		"Soul Harvest: title, NEW, Next rank: 1/3")
	# Approved concept card 2: LONG REACH.
	var reach := UpgradePresentation.describe(reaper, &"long_reach")
	check(texts(reach) == ["+0.3 m reach", "3.0 m -> 3.3 m"] and tones(reach) == [GOOD, NEUTRAL]
		and String(reach.rank) == "Next rank: 1/5", "Long Reach: +0.3 m reach / 3.0 m -> 3.3 m (%s)" % describe_text(reach))
	check(not describe_text(reach).contains("reaches further"), "Long Reach: no redundant description paragraph")
	# Approved concept card 3: SHARPENED EDGE (base and with Infected Arm).
	# x100 ENEMY-HEALTH UNIT (docs/ARCHITECTURE.md "Enemy health unit x100"):
	# every per-hit number on a card is the legacy value x100 with the SAME
	# rounding rule (1..2 decimals): 2.0 -> 200.0, 2.24 -> 224.0, 2.6 -> 260.0,
	# 2.912 -> 291.2, 1.0 -> 100.0, 0.333 -> 33.33, 0.857 -> 85.71, 0.5 -> 50.0,
	# 0.6 -> 60.0, 1.25 -> 125.0. Percentages, counts and seconds unchanged.
	var edge := UpgradePresentation.describe(reaper, &"sharpened_edge")
	check(texts(edge) == ["+12% damage", "200.0 -> 224.0 per hit"] and tones(edge) == [GOOD, NEUTRAL],
		"Sharpened Edge: +12%% damage / 200.0 -> 224.0 per hit (%s)" % describe_text(edge))
	# MUTATION POOL (intentional change): Infected Arm is now +30% (200 ->
	# 260 per hit); Sharpened Edge's +12% then reads 260.0 -> 291.2 (291.2).
	var armed := mutated(REAPER, &"infected_arm")
	var armed_edge := UpgradePresentation.describe(armed, &"sharpened_edge")
	check(texts(armed_edge) == ["+12% damage", "260.0 -> 291.2 per hit"],
		"Sharpened Edge with Infected Arm: 260.0 -> 291.2 per hit (%s)" % describe_text(armed_edge))
	reaper.apply(&"sharpened_edge")
	var second := UpgradePresentation.describe(reaper, &"sharpened_edge")
	check(String(texts(second)[0]) == "+11% damage" and not describe_text(second).contains("24%")
		and String(second.badge).is_empty() and String(second.rank) == "Next rank: 2/5",
		"Sharpened Edge rank 2: the real relative +11%%, not the cumulative 24%% (%s)" % describe_text(second))
	# Owned ranks: only the real changes.
	reaper.apply(&"heavy_slash")
	var soul2 := UpgradePresentation.describe(reaper, &"heavy_slash")
	check(texts(soul2) == ["Triggers after 6 kills instead of 8"] and tones(soul2) == [GOOD],
		"Soul Harvest rank 2: fewer kills per proc is a benefit; unchanged speed/duration hidden (%s)" % describe_text(soul2))
	var gun := state_for(GUNSLINGER)
	var quick := UpgradePresentation.describe(gun, &"quickdraw")
	check(texts(quick) == ["+11% attack rate", "0.45s -> 0.405s between attacks"] and tones(quick) == [GOOD, NEUTRAL],
		"Quickdraw: the true rate gain (0.45 / 0.405 - 1), interval drop is good (%s)" % describe_text(quick))
	var split := UpgradePresentation.describe(gun, &"split_shot")
	check(texts(split) == ["+2 bullets per shot", "Same total damage, shared by 3 bullets", "100.0 -> 33.33 damage per bullet"]
		and tones(split) == [GOOD, CONDITION, BAD], "Split Shot: bullets, shared budget, weaker bullets (%s)" % describe_text(split))
	var deadeye := UpgradePresentation.describe(gun, &"deadeye")
	check(String(texts(deadeye)[0]) == "+6% critical hit chance" and String(texts(deadeye)[1]).begins_with("0% -> 6% chance")
		and String(texts(deadeye)[1]).contains("+100% damage"), "Deadeye: percentage points (%s)" % describe_text(deadeye))
	var hot := UpgradePresentation.describe(gun, &"long_barrel")
	check(texts(hot) == ["Every 12 trigger pulls", "One hot salvo: +100% total damage", "+100% bullet speed, same range"]
		and tones(hot) == [CONDITION, GOOD, GOOD], "Hot Barrel: trigger, salvo, same range (%s)" % describe_text(hot))
	var pierce := UpgradePresentation.describe(gun, &"piercing_rounds")
	check(texts(pierce) == ["Pierce +1: hits up to 2 enemies in a line", "Keeps 60% damage after each pierce",
		"Every pierce is used before any ricochet"], "Piercing Rounds: target, damage kept, order (%s)" % describe_text(pierce))
	var ricochet := UpgradePresentation.describe(gun, &"ricochet")
	check(texts(ricochet) == ["Ricochet +1: bounces to a new enemy within 7.0 m",
		"After every pierce is used; keeps 75% damage per bounce"], "Ricochet (%s)" % describe_text(ricochet))
	# INSIGHT REWORK (deliberate expected-delta): the Insight card describes
	# the separate Insight rank and its quest stage; without a qualifying
	# context it is shown disabled with the source rule first.
	var sight_context := {"insight": true, "insight_rank": 0, "insight_max": 3, "serial": 1}
	var sight := UpgradePresentation.describe(gun, &"dune_sight", sight_context)
	check(texts(sight) == ["Insight 1: follow the Lost Tracks of a vanished caravan",
		"Separate Insight rank: no skill slot, no combat stats", "Takes this chest's level-up choice"]
		and tones(sight) == [GOOD, NEUTRAL, CONDITION] and bool(sight.enabled) and String(sight.rank) == "Insight rank: 1/3",
		"Dune Sight: qualifying Insight card (%s)" % describe_text(sight))
	var sight_plain := UpgradePresentation.describe(gun, &"dune_sight")
	check(not bool(sight_plain.enabled) and String(texts(sight_plain)[0]) == "Only from a boss or Cistern reward chest choice",
		"Dune Sight: unqualified card is disabled with its source rule (%s)" % describe_text(sight_plain))
	gun.apply(&"heavy_rounds")
	var execution := UpgradePresentation.describe(gun, &"execution")
	check(texts(execution) == ["+50% damage to enemies below 50% health", "Never an instant kill"],
		"Execution (%s)" % describe_text(execution))
	gun.apply(&"long_barrel")
	var hot2 := UpgradePresentation.describe(gun, &"long_barrel")
	check(texts(hot2) == ["Hot salvo every 10 trigger pulls instead of 12"] and tones(hot2) == [GOOD], "Hot Barrel rank 2")
	# A capped rank shows the REAL, smaller change (Fevered Body + Quickdraw 4).
	var fevered := mutated(GUNSLINGER, &"fevered_body")
	for index in range(3):
		fevered.apply(&"quickdraw")
	var capped := UpgradePresentation.describe(fevered, &"quickdraw")
	var capped_row := row_with(capped, &"attack_rate")
	var real_gain := (fevered.stats.interval / fevered.stats_after(&"quickdraw").interval - 1.0) * 100.0
	check(is_equal_approx(fevered.stats_after(&"quickdraw").interval, 0.25)
		and String(capped_row.get("text", "")) == "+%s%% attack rate" % UpgradePresentation.percent_text(real_gain),
		"a capped Quickdraw rank shows its real gain (%s)" % describe_text(capped))
	# Shotgun: pellets share a GROWING volley; Heavy Impact new and derived.
	var shotgun := state_for(SCATTERGUNNER)
	var pellets := UpgradePresentation.describe(shotgun, &"extra_pellets")
	check(texts(pellets) == ["+2 pellets per shot", "+20% total volley damage", "100.0 -> 85.71 damage per pellet"]
		and tones(pellets) == [GOOD, GOOD, BAD], "Extra Pellets: count, real volley gain, weaker pellets (%s)" % describe_text(pellets))
	var impact := UpgradePresentation.describe(shotgun, &"stopping_power")
	check(texts(impact) == ["Shoves survivors back: +4.0 knockback", "A shoved enemy deals 50.0 damage to the first enemy it hits",
		"At most 3 impacts per shot"], "Heavy Impact new (%s)" % describe_text(impact))
	var choke := UpgradePresentation.describe(shotgun, &"tight_choke")
	check(texts(choke) == ["10% tighter spread: more pellets on one target", "50 deg -> 45 deg"], "Tight Choke (%s)" % describe_text(choke))
	var shells := UpgradePresentation.describe(shotgun, &"long_shells")
	check(String(texts(shells)[0]).begins_with("+0.9") and String(texts(shells)[0]).ends_with(" m range"), "Long Shells (%s)" % describe_text(shells))
	shotgun.apply(&"stopping_power")
	var buckshot := UpgradePresentation.describe(shotgun, &"buckshot")
	var derived := row_with(buckshot, &"impact")
	check(String(texts(buckshot)[0]) == "+20% damage" and String(derived.get("text", "")) == "Impact damage 50.0 -> 60.0"
		and is_equal_approx(float(derived.after), shotgun.stats_after(&"buckshot").impact_damage),
		"Buckshot: derived Heavy Impact damage matches the real next stats (%s)" % describe_text(buckshot))
	shotgun.apply(&"fast_pump")
	var double := UpgradePresentation.describe(shotgun, &"double_blast")
	check(texts(double) == ["+15% chance of a follow-up volley", "The follow-up fires 60% of the pellets"], "Double Blast (%s)" % describe_text(double))
	# A retention-only rank needs pellets above the chain floor (UpgradeState
	# rule; x100 unit: above 100 damage, the legacy 1).
	shotgun.apply(&"buckshot")
	shotgun.apply(&"breach_shot")
	var breach := UpgradePresentation.describe(shotgun, &"breach_shot")
	check(texts(breach) == ["Damage kept per pierce: 50% -> 70%"] and bool(breach.rows[0].primary), "Breach Shot rank 2 (%s)" % describe_text(breach))
	# Reaper abilities.
	var scythe := state_for(REAPER)
	var dash := UpgradePresentation.describe(scythe, &"sand_step")
	check(texts(dash) == ["Sand Step recharges 0.2s faster", "Cooldown 3.2s -> 3.0s"] and tones(dash) == [GOOD, NEUTRAL],
		"Sand Step rank 1 over the free base dash: only the real cooldown change (%s)" % describe_text(dash))
	scythe.apply(&"sand_step")
	var dash2 := UpgradePresentation.describe(scythe, &"sand_step")
	check(texts(dash2).has("+0.5 m Sand Step distance") and String(texts(dash2)[0]) == "Sand Step recharges 0.6s faster",
		"Sand Step rank 2: cooldown and distance (%s)" % describe_text(dash2))
	scythe.apply(&"sharpened_edge")
	var bleed := UpgradePresentation.describe(scythe, &"bleeding_edge")
	check(texts(bleed) == ["Survivors bleed 40% of the hit over 2s", "Bleed stack limit: 1",
		"A bleeding kill passes its remaining bleed to nearby enemies (up to 1, within 3.0 m)"], "Bleeding Edge (%s)" % describe_text(bleed))
	scythe.apply(&"wide_sweep")
	var whirl := UpgradePresentation.describe(scythe, &"whirlwind")
	check(texts(whirl) == ["Every 5 swings, one swing hits all around you"], "Whirlwind new (%s)" % describe_text(whirl))
	scythe.apply(&"whirlwind")
	var whirl2 := UpgradePresentation.describe(scythe, &"whirlwind")
	check(tones(whirl2) == [GOOD] and String(texts(whirl2)[0]) == "Whirlwind every 4 swings instead of 5", "Whirlwind rank 2")
	# A running Desert Hunter blessing: per-hit numbers are the live ones.
	var blessed := state_for(GUNSLINGER)
	blessed.set_blessing_damage_multiplier(1.25)
	var heavy := UpgradePresentation.describe(blessed, &"heavy_rounds")
	var heavy_row := row_with(heavy, &"damage")
	check(is_equal_approx(float(heavy_row.before), blessed.stats.damage) and is_equal_approx(float(heavy_row.before), 125.0)
		and String(texts(heavy)[0]) == "+25% damage", "a blessed run previews the live per-hit damage (%s)" % describe_text(heavy))
	# Localized concept cards.
	gl.set_locale_now("de")
	var reach_de := UpgradePresentation.describe(state_for(REAPER), &"long_reach")
	check(texts(reach_de) == ["+0,3 m Reichweite", "3,0 m -> 3,3 m"] and String(reach_de.rank) == "Nächster Rang: 1/5"
		and String(reach_de.badge) == "NEU", "German Long Reach (%s)" % describe_text(reach_de))
	check(texts(UpgradePresentation.describe(state_for(GUNSLINGER), &"quickdraw"))[1] == "0,45s -> 0,405s zwischen Angriffen",
		"German interval with decimal comma")
	gl.set_locale_now("pl")
	var reach_pl := UpgradePresentation.describe(state_for(REAPER), &"long_reach")
	check(texts(reach_pl) == ["+0,3 m zasięgu ataku", "3,0 m -> 3,3 m"], "Polish Long Reach (%s)" % describe_text(reach_pl))
	gl.set_locale_now("en")
	# Describing is pure: no rank, offer RNG or stats change.
	var pure := state_for(GUNSLINGER)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var rng_state := rng.state
	var stats_before := pure.stats
	for definition: UpgradeDefinition in pure.pool:
		UpgradePresentation.describe(pure, definition.id)
	check(pure.ranks.is_empty() and pure.history.is_empty() and pure.stats == stats_before and rng.state == rng_state,
		"describe() changes no rank, stats object or RNG")


# ------------------------------------------------------------------ artwork --

func _test_artwork_binding() -> void:
	var table := ChoiceArtwork.load_default()
	check(table != null and table.by_id.is_empty(), "the shipped artwork table is empty (no placeholder art)")
	var upgrade_ids := {}
	for definition: UpgradeDefinition in UPGRADES.all():
		upgrade_ids[definition.id] = true
		check(definition.artwork == null and table.texture_for(definition.id, definition.artwork) == null,
			"no artwork assigned yet: %s" % definition.id)
	var rules: OasisRewardRules = (load(OASIS_RULES) as OasisRewardRules).sanitized()
	for definition in rules.blessings:
		check(definition.artwork == null, "no blessing artwork yet: %s" % definition.id)
	var mutation_ids := {MutationState.DECLINE: true}
	for definition: MutationDefinition in MutationState.DEFINITIONS:
		mutation_ids[definition.id] = true
		check(definition.artwork == null, "no mutation artwork yet: %s" % definition.id)
	var disjoint := true
	for id in rules.option_ids():
		if upgrade_ids.has(id) or mutation_ids.has(id):
			disjoint = false
	for id: Variant in mutation_ids.keys():
		if upgrade_ids.has(id):
			disjoint = false
	check(disjoint, "upgrade, oasis and mutation ids never collide (one shared artwork table)")
	# An Inspector-style test texture bound by STABLE id.
	var image := Image.create(16, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.6, 0.9))
	var texture := ImageTexture.create_from_image(image)
	var other := ImageTexture.create_from_image(image)
	var test_table := ChoiceArtwork.new()
	test_table.by_id[&"long_reach"] = texture
	check(test_table.texture_for(&"long_reach") == texture and test_table.texture_for(&"sharpened_edge") == null,
		"a texture is found by its stable id only")
	check(test_table.texture_for(&"long_reach", other) == texture and test_table.texture_for(&"heavy_slash", other) == other,
		"the table overrides; otherwise the definition's own artwork is used")
	var copy := BlessingDefinition.new()
	copy.id = &"test_blessing"
	copy.artwork = texture
	check(copy.sanitized().artwork == texture, "a sanitized blessing keeps its artwork reference")


# --------------------------------------------------------------- characters --

func _test_character_titles() -> void:
	var difficulty := RegEx.create_from_string("\\((Easy|Medium|Hard|Leicht|Mittel|Schwer|Łatwy|Średni|Trudny)\\)")
	var ids := PackedStringArray()
	# id -> [card title key, English name, English weapon] (en.po msgstr).
	var headings := {"gunslinger": ["character.gunslinger_pistol", "Gunslinger", "Pistol"],
		"desert_reaper": ["character.desert_reaper_scythe", "Desert Reaper", "Scythe"],
		"scattergunner": ["character.scattergunner_shotgun", "Scattergunner", "Shotgun"]}
	for index in range(CHARACTERS.count()):
		var definition: CharacterDefinition = CHARACTERS.get_definition(index)
		ids.append(String(definition.id))
		var title := definition.get_card_title()
		# The heading is a stable key whose English text is exactly the
		# character name and weapon name (both also keys) on two lines.
		var heading: Array = headings.get(String(definition.id), ["", "", ""])
		check(title == String(heading[0]) and LocText.is_key(title)
			and LocText.source(title) == "%s\n%s" % [heading[1], heading[2]]
			and LocText.source(definition.display_name) == String(heading[1])
			and LocText.source(definition.weapon.display_name) == String(heading[2]),
			"%s: the two-line heading is name + weapon only" % definition.id)
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			var rendered := LocText.translate(title)
			# English shows the exact English heading; German/Polish differ from it.
			var english_heading := "%s\n%s" % [heading[1], heading[2]]
			check(difficulty.search(rendered) == null and rendered.split("\n").size() == 2
				and (rendered == english_heading if locale == "en" else rendered != english_heading),
				"%s %s: translated two-line title without a difficulty label (%s)"
				% [definition.id, locale, rendered.replace("\n", " / ")])
	gl.set_locale_now("en")
	check(ids == PackedStringArray(["gunslinger", "desert_reaper", "scattergunner"]), "catalog ids/indices unchanged")
	check(CHARACTERS.get_menu_order() == [0, 2, 1], "menu order unchanged")
	for path in ["res://localization/en.po", "res://localization/de.po", "res://localization/pl.po"]:
		var text := FileAccess.get_file_as_string(path)
		check(not text.contains("Pistol (Easy)") and not text.contains("Scythe (Hard)") and not text.contains("Shotgun (Medium)"),
			"%s: no character difficulty msgids remain" % path.get_file())


# -------------------------------------------------------------- oasis model --

func _test_oasis_model() -> void:
	gl.set_locale_now("en")
	var run_rules: RunRules = load(RUN_RULES)
	# Offering: the stored Cure is the COST, the level the benefit.
	var state := RunState.new(run_rules)
	state.cures = state.get_capacity()
	var slot := BlessingState.new()
	var model := OasisRewardModel.new(pool_rules({&"offering": 100.0, &"fresh_insight": 100.0, &"steady_pulse": 100.0}), 17)
	model.create_offer(state, slot, oasis_context())
	var offering := model.get_option(&"offering")
	check(Array(offering.tones) == [BAD, GOOD] and String(rendered_lines(offering)[0]).begins_with("Give up 1 stored Cure")
		and String(rendered_lines(offering)[1]).begins_with("+1 level"), "Offering: cost line red, level line green")
	# Tones are parallel to lines on every card, and rendering is frozen.
	var all_parallel := true
	for option: Dictionary in model.options:
		if (option.get("tones", []) as Array).size() != (option.get("lines", []) as Array).size():
			all_parallel = false
	check(all_parallel, "every option carries one tone per line")
	var token := model.token
	var rng_state := model.rng.state
	var english := rendered_lines(offering)
	for locale in ["de", "pl", "en"]:
		gl.set_locale_now(locale)
		rendered_lines(model.get_option(&"offering"))
	check(model.token == token and model.rng.state == rng_state and rendered_lines(model.get_option(&"offering")) == english,
		"rendering in other languages never redraws or changes the frozen offer")
	# A different running blessing is REPLACED (a cost) ...
	var hunter := model.rules.get_blessing(&"desert_hunter")
	var replace_slot := BlessingState.new()
	replace_slot.apply(hunter)
	replace_slot.advance(13.0)
	var ward_model := OasisRewardModel.new(pool_rules({&"oasis_ward": 100.0, &"fresh_insight": 100.0, &"supplies": 100.0}), 5)
	ward_model.create_offer(RunState.new(run_rules), replace_slot, oasis_context())
	var ward := ward_model.get_option(&"oasis_ward")
	var replace_index := line_with(ward, "Replaces Desert Hunter (32s left)")
	check(replace_index >= 0 and StringName(ward.tones[replace_index]) == BAD and StringName(ward.tones[0]) == GOOD,
		"a new blessing names the one it replaces, with seconds left, as a cost")
	# ... while the SAME blessing only refreshes (a condition, not a loss).
	var pulse := model.rules.get_blessing(&"steady_pulse")
	var refresh_slot := BlessingState.new()
	refresh_slot.apply(pulse)
	refresh_slot.advance(20.0)
	var pulse_model := OasisRewardModel.new(pool_rules({&"steady_pulse": 100.0, &"fresh_insight": 100.0, &"supplies": 100.0}), 9)
	pulse_model.create_offer(RunState.new(run_rules), refresh_slot, oasis_context())
	var refresh := pulse_model.get_option(&"steady_pulse")
	var refresh_index := line_with(refresh, "Refreshes your blessing to 60s")
	check(refresh_index >= 0 and StringName(refresh.tones[refresh_index]) == CONDITION and line_with(refresh, "Replaces") < 0,
		"the same blessing refreshes (condition tone), never 'replaces'")
	# Resonant Water: its own timer beside the blessing slot.
	var water_model := OasisRewardModel.new(pool_rules({&"resonant_water": 100.0, &"fresh_insight": 100.0, &"supplies": 100.0}), 3)
	water_model.create_offer(RunState.new(run_rules), replace_slot, oasis_context())
	var water := water_model.get_option(&"resonant_water")
	var beside := line_with(water, "Separate from blessings: your Desert Hunter stays active")
	check(String(rendered_lines(water)[0]).contains("usable Cures") and String(rendered_lines(water)[0]).contains("Resonance Glands")
		and StringName(water.tones[0]) == GOOD and beside >= 0 and StringName(water.tones[beside]) == NEUTRAL
		and line_with(water, "Refreshes your Resonance (12s left)") >= 0, "Resonant Water: shards/Cures/glands, refresh, separate from the blessing")
	# Full healthy pouch: no Drink; the Spring's Cure waits on the ground.
	var full := RunState.new(run_rules)
	full.cures = full.get_capacity()
	var spring_model := OasisRewardModel.new(pool_rules({&"drink": 100.0, &"cleansing_spring": 100.0, &"supplies": 100.0}), 4)
	check(not spring_model.available_options(full, BlessingState.new(), oasis_context()).has(&"drink"), "full pouch: Drink is not offered (unchanged rule)")
	spring_model.create_offer(full, BlessingState.new(), oasis_context())
	var spring := spring_model.get_option(&"cleansing_spring")
	var full_index := line_with(spring, "Your pouch is full")
	check(full_index >= 0 and StringName(spring.tones[full_index]) == CONDITION, "full pouch: the ground Cure condition is shown")
	# Extreme XP bundle: the frozen integer is unchanged; the text is grouped.
	var late := RunState.new(run_rules)
	late.level = 400
	var supplies_model := OasisRewardModel.new(pool_rules({&"supplies": 100.0, &"fresh_insight": 100.0, &"steady_pulse": 100.0}), 8)
	supplies_model.create_offer(late, BlessingState.new(), oasis_context())
	var supplies := supplies_model.get_option(&"supplies")
	var xp := int(supplies.xp)
	check(xp == OasisRewardModel.supplies_xp_for(late, supplies_model.rules), "the Supplies XP stays the frozen authoritative integer")
	check(String(rendered_lines(supplies)[0]).contains(LocText.format_number(xp, 0, 0)), "the Supplies line shows the whole amount (%s)" % rendered_lines(supplies)[0])
	if xp >= 10000:
		gl.set_locale_now("de")
		check(String(rendered_lines(supplies)[0]).contains(LocText.format_number(xp, 0, 0)) and LocText.format_number(xp, 0, 0).contains("."),
			"German groups a large bundle with dots")
		gl.set_locale_now("en")
	# German previews use the decimal comma; English is unchanged ("%.2f").
	var fury := OasisRewardModel.preview_msg(model.rules.get_blessing(&"suns_fury"), oasis_context())
	check(LocText.render(fury) == "Attack interval 0.45s -> 0.38s", "English preview unchanged (%s)" % LocText.render(fury))
	gl.set_locale_now("de")
	check(LocText.render(fury).contains("0,45s -> 0,38s"), "German preview uses the decimal comma (%s)" % LocText.render(fury))
	gl.set_locale_now("en")


# -------------------------------------------------------------- mutations --

func _test_mutation_options() -> void:
	gl.set_locale_now("en")
	# MUTATION POOL V2 (intentional change): the cards now belong to a FROZEN
	# pending offer of the pool (restored here with the three original IDs so
	# the expected rows stay explicit), show every effect line first (gains
	# green, ALL costs red) and then the REAL combined before -> after values
	# from hypothetical builds of the Desert Reaper (2.0 per hit, 0.65 s).
	var identity := MutationState.new()
	identity.restore_snapshot({"version": 2, "offer_serial": 1, "pending": {"token": 1, "milestone": 0,
		"ids": ["infected_arm", "mutated_legs", "fevered_body"]}})
	var reaper := state_for(REAPER)
	var stats_for := func(ids: Array, condition: bool) -> WeaponStats: return reaper.build_stats_with_mutations(ids, condition)
	var context := {"stats_for": stats_for,
		"walk_speed": 8.0, "next_infection_base": 30.0, "minimum_infection": 5.0,
		"base_hit_penalty": 5.0, "base_immunity": 2.0}
	var options := identity.options(context)
	check(options.size() == 4 and StringName(options[3].kind) == MutationState.DECLINE, "four choices: three mutations plus Remain Human")
	var by_id := {}
	for option: Dictionary in options:
		by_id[StringName(option.kind)] = option
		check((option.tones as Array).size() == (option.lines as Array).size(), "%s: one tone per line" % option.kind)
	var arm: Dictionary = by_id[&"infected_arm"]
	# x100 enemy-health unit: the Reaper's 2.0 per hit is 200 (x1.3 = 260, x0.85 = 170).
	check(rendered_lines(arm) == ["+30% weapon hit damage", "-15% attack rate", "Damage per hit 200.0 -> 260.0",
		"Attack interval 0.65s -> 0.765s"] and Array(arm.tones) == [GOOD, BAD, NEUTRAL, NEUTRAL],
		"Infected Arm: green gain, red cost, real before/after (%s)" % str(rendered_lines(arm)))
	var legs: Dictionary = by_id[&"mutated_legs"]
	check(rendered_lines(legs) == ["+25% walking speed", "New infection timers are 20% shorter",
		"Walk speed 8.0 -> 10.0 (Sand Step unchanged)", "Next new infection timer 30s -> 24s"]
		and Array(legs.tones) == [GOOD, BAD, NEUTRAL, NEUTRAL], "Mutated Legs (%s)" % str(rendered_lines(legs)))
	var fever: Dictionary = by_id[&"fevered_body"]
	check(rendered_lines(fever) == ["-15% weapon hit damage", "+25% attack rate", "Damage per hit 200.0 -> 170.0",
		"Attack interval 0.65s -> 0.52s"] and Array(fever.tones) == [BAD, GOOD, NEUTRAL, NEUTRAL],
		"Fevered Body: the damage loss is a visible downside (%s)" % str(rendered_lines(fever)))
	var human: Dictionary = by_id[MutationState.DECLINE]
	var human_tones := Array(human.tones)
	check(bool(human.enabled) and not human_tones.has(GOOD) and not human_tones.has(BAD) and not human.has("badge")
		and LocText.render(human.title) == "Remain Human" and not String(rendered_lines(human)[0]).begins_with("+"),
		"Remain Human: neutral consequences only, no gains, badge or rank")
	# Same font size for gains and costs is a card rule; equal prominence of
	# the downside lines is checked on the real modal below. A card without a
	# real benefit (the live usefulness rule says no) stays visible, disabled
	# and says why.
	context["useful"] = func(id: StringName) -> bool: return id != &"fevered_body"
	var at_floor := identity.options(context)
	check(not bool(at_floor[2].enabled) and Array(at_floor[2].tones).back() == UNAVAILABLE and bool(at_floor[0].enabled),
		"no real benefit: disabled with its reason")
	check(is_equal_approx(MutationState.get_definition(&"infected_arm").damage_delta, 0.3)
		and is_equal_approx(MutationState.get_definition(&"infected_arm").attack_rate_delta, -0.15)
		and is_equal_approx(MutationState.get_definition(&"mutated_legs").move_delta, 0.25)
		and is_equal_approx(MutationState.get_definition(&"mutated_legs").infection_duration_delta, -0.2)
		and is_equal_approx(MutationState.get_definition(&"fevered_body").attack_rate_delta, 0.25)
		and is_equal_approx(MutationState.get_definition(&"fevered_body").damage_delta, -0.15), "approved mutation values")


# ------------------------------------------------------------ real upgrade --

func _test_upgrade_modal() -> void:
	var arena: Node = await new_arena(REAPER)
	var offer: Array[StringName] = [&"heavy_slash", &"long_reach", &"sharpened_edge"]
	var menu: Control = arena.upgrade_menu
	# The deliberate grant_bonus_level() inside open_level_up() legitimately
	# fills the rest of the current XP bar (RunState rule, unchanged). That
	# grant is checked explicitly here; the invariant baseline (XP, RNG,
	# pending choices, ranks, clock, offer, present_count, arming) is taken
	# AFTER the modal opened, so only locale/resize/focus is measured below.
	var state: RunState = arena.run_state
	var xp_before_grant: int = state.total_xp
	var expected_grant: int = maxi(1, state.xp_required(state.level) - state.xp)
	var rng_before_open: int = arena.level_ups.rng.state
	check(await open_level_up(arena, offer), "the level-up modal opens through the real path")
	check(state.total_xp == xp_before_grant + expected_grant and state.xp == 0,
		"the intentional bonus level awarded exactly the rest of the XP bar (+%d)" % expected_grant)
	check(arena.level_ups.rng.state == rng_before_open, "a preset offer is presented without drawing from the offer RNG")
	var rng_state: int = arena.level_ups.rng.state
	var xp: int = state.total_xp
	var elapsed: float = arena.elapsed_time
	check(arena.level_ups.current_offer == offer and menu.offer_ids == offer, "the stored offer is shown in order")
	var header: String = menu.get_header_text()
	check(menu.layout.heading.text == "LEVEL UP" and menu.layout.context_label.text.contains("choose 1 upgrade")
		and menu.layout.paused_badge.text == "PAUSED" and menu.layout.status_label.text == "Skills: 0 / 5",
		"compact header: LEVEL UP, level context, PAUSED badge, Skills 0/5 (%s)" % header.replace("\n", " | "))
	check_cards_input_safe(menu, "upgrade")
	for index in range(3):
		var card: ChoiceCard = menu.choices[index]
		var view: Dictionary = UpgradePresentation.describe(arena.player.upgrades, offer[index])
		check(texts(menu.get_card_view(index)) == texts(view) and card.get_display_text().contains(String(view.title)),
			"card %d shows the real presentation of %s" % [index, offer[index]])
		check(card.get_artwork() == null and card.art_frame.size.x > 0.0, "card %d: the artwork frame is reserved and EMPTY" % index)
	check(menu.choices[0].is_selected_card() and menu.choices[0].marker != null, "the first card is focused with its marker")
	check_single_selection(menu, "upgrade")
	# Live glyphs: keyboard, PlayStation, Xbox.
	var nav: PromptGlyph = menu.layout.prompt_bar.get_glyphs()[0]
	var confirm: PromptGlyph = menu.layout.confirm_bar.get_glyphs()[0]
	# GameInput.PROMPT_NAVIGATE / PROMPT_CONFIRM (autoload constants are not
	# named in SceneTree scripts).
	check(nav.action == &"navigate" and confirm.action == &"menu_confirm", "footer glyphs follow navigate/confirm")
	check(String(confirm.prompt.get("shape", "")) in ["key", "mouse"] and not confirm.get_label_text().is_empty(), "keyboard: a key cap")
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(3)
	check(confirm.get_symbol() == "cross", "PlayStation: the real Cross glyph confirms")
	check(String(nav.prompt.get("shape", "")) == "dpad", "controller: the D-pad navigates")
	gi.set_prompt_family(&"xbox")
	await frames(3)
	check(confirm.get_label_text() == "A", "Xbox: A confirms")
	check(not menu.get_header_text().contains("[Cross]") and not menu.choices[0].get_display_text().contains("["),
		"no literal bracketed button text anywhere on the modal")
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	await frames(2)
	# Locale and window size: same offer, same arming, same focus, no choice.
	var presents: int = menu.present_count
	var armed_at: int = menu._armed_after_msec
	var pending: int = arena.run_state.pending_level_ups
	menu.choices[1].grab_focus()
	for size: Vector2i in SIZES:
		set_window(size)
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			await frames(4)
			var label := "upgrade %s %dx%d" % [locale, size.x, size.y]
			check_layout(menu, label, 3)
			check(menu.choices[1].is_selected_card(), "%s: focus stays on the selected card" % label)
		await check_reachable(menu, "upgrade %dx%d" % [size.x, size.y])
		menu.choices[1].grab_focus()
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	await frames(3)
	# Approved readable mockup: the panel uses about 80% of the 1280x720
	# canvas, and the primary benefit is the largest card text (above the
	# title and the body rows).
	var canvas_width: float = menu.get_viewport_rect().size.x
	var panel_width: float = menu.get_panel().get_global_rect().size.x
	check(panel_width >= canvas_width * 0.72 and panel_width <= canvas_width * 0.9,
		"1280x720: the level-up panel uses about 80 percent of the canvas width (%.0f of %.0f px)" % [panel_width, canvas_width])
	var primary_font := 0
	var body_font := 1000
	var title_font: int = (menu.choices[0] as ChoiceCard).title_label.get_theme_font_size("font_size")
	for card: ChoiceCard in visible_cards(menu):
		for label: Label in card.get_row_labels():
			var font_size := label.get_theme_font_size("font_size")
			if bool(label.get_meta(&"primary", false)):
				primary_font = maxi(primary_font, font_size)
			elif StringName(label.get_meta(&"tone", NEUTRAL)) in [NEUTRAL, CONDITION]:
				body_font = mini(body_font, font_size)
	check(primary_font > title_font and primary_font > body_font and body_font < 1000,
		"the primary benefit is larger than the title and the body rows (%d vs %d / %d)" % [primary_font, title_font, body_font])
	check(menu.offer_ids == offer and arena.level_ups.current_offer == offer and menu.present_count == presents
		and menu._armed_after_msec == armed_at and arena.run_state.pending_level_ups == pending
		and arena.level_ups.rng.state == rng_state, "language/resize/focus never reroll, re-arm or choose")
	check(arena.run_state.total_xp == xp and is_equal_approx(arena.elapsed_time, elapsed)
		and arena.player.upgrades.ranks.is_empty(), "the open modal changes no XP, run clock or rank")
	# Optional Inspector texture by STABLE id (the slot does not matter).
	var image := Image.create(32, 16, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.8, 0.4, 0.2))
	var texture := ImageTexture.create_from_image(image)
	var empty_frame: Vector2 = menu.choices[1].art_frame.size
	var saved_artwork: ChoiceArtwork = menu.artwork
	var test_table := ChoiceArtwork.new()
	test_table.by_id[&"long_reach"] = texture
	menu.artwork = test_table
	gl.set_locale_now("de")
	await frames(3)
	check(menu.choices[1].get_artwork() == texture and menu.choices[0].get_artwork() == null and menu.choices[2].get_artwork() == null,
		"a test texture appears only on the Long Reach card")
	check(menu.choices[1].art_frame.size == empty_frame, "the frame keeps its reserved geometry with a texture")
	menu.artwork = saved_artwork
	gl.set_locale_now("en")
	await frames(3)
	check(menu.choices[1].get_artwork() == null and menu.offer_ids == offer and arena.player.upgrades.ranks.is_empty(),
		"removing it restores the empty frame; no gameplay changed")
	# A deliberate choice after the arming delay applies exactly one rank.
	await seconds(0.3)
	menu.choices[1].pressed.emit()
	await frames(3)
	check(arena.player.upgrades.get_rank(&"long_reach") == 1 and int(arena.flow_state) == FLOW_PLAYING
		and is_equal_approx(arena.player.get_stats().melee_reach, 3.3), "Long Reach applied once: 3.3 m as previewed")
	await to_title()


func _test_upgrade_input_safety() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var menu: Control = arena.upgrade_menu
	var upgrades: UpgradeState = arena.player.upgrades
	# Held attack (shoot) when the modal opens: nothing can be chosen.
	Input.action_press(&"shoot")
	check(await open_level_up(arena, [], 2), "two queued levels open the modal")
	await seconds(0.4)
	var claimed: int = arena.level_ups.upgrades_claimed
	menu.choices[0].pressed.emit()
	await frames(2)
	check(int(arena.level_ups.upgrades_claimed) == claimed and int(menu.rejected_unarmed) >= 1,
		"a held shot cannot pick a card, even after the arming delay")
	Input.action_release(&"shoot")
	await frames(3)
	# Rapid double click: one choice; the queued level opens re-armed.
	var pending: int = arena.run_state.pending_level_ups
	var rejected: int = menu.rejected_unarmed
	menu.choices[0].pressed.emit()
	menu.choices[1].pressed.emit()
	menu.choices[0].pressed.emit()
	await frames(3)
	check(int(arena.level_ups.upgrades_claimed) == claimed + 1 and int(arena.run_state.pending_level_ups) == pending - 1
		and upgrades.get_total_ranks() == 1, "a rapid double click applies exactly one rank")
	check(int(arena.flow_state) == FLOW_UPGRADE and menu.visible and int(menu.present_count) >= 2,
		"the queued level presents its own choice")
	menu.choices[0].pressed.emit()
	await frames(2)
	check(int(arena.level_ups.upgrades_claimed) == claimed + 1 and int(menu.rejected_unarmed) > rejected,
		"a click right after the next level opens is refused (deliberate choice)")
	# Held confirm on the queued level: refused until released.
	Input.action_press(&"ui_accept")
	menu.present(arena.player, arena.level_ups.current_offer, arena.run_state.get_choice_level(), 0)
	await seconds(0.4)
	menu.choices[0].pressed.emit()
	await frames(2)
	check(int(arena.level_ups.upgrades_claimed) == claimed + 1, "a held confirm cannot pick the queued card")
	Input.action_release(&"ui_accept")
	await frames(3)
	var xp: int = arena.run_state.total_xp
	var level: int = arena.run_state.level
	menu.choices[0].pressed.emit()
	await frames(3)
	check(int(arena.level_ups.upgrades_claimed) == claimed + 2 and int(arena.run_state.pending_level_ups) == 0
		and int(arena.flow_state) == FLOW_PLAYING and upgrades.get_total_ranks() == 2, "the released choice resolves the queue")
	check(int(arena.run_state.total_xp) == xp and int(arena.run_state.level) == level, "choices never change XP or the character level")
	await to_title()


func _test_upgrade_edge_layouts() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var menu: Control = arena.upgrade_menu
	var upgrades: UpgradeState = arena.player.upgrades
	check(await open_level_up(arena), "modal for the edge layouts")
	var real_offer: Array[StringName] = arena.level_ups.current_offer.duplicate()
	# A maxed (ineligible) card plus a valid one: disabled look, reason, no
	# focus; the unused third slot is hidden (no dead focus target).
	upgrades.ranks[&"quickdraw"] = 5
	upgrades.refresh_stats()
	var custom: Array[StringName] = [&"quickdraw", &"deadeye"]
	menu.present(arena.player, custom, arena.run_state.get_choice_level(), 0)
	await frames(4)
	var disabled_card: ChoiceCard = menu.choices[0]
	check(disabled_card.disabled and disabled_card.focus_mode == Control.FOCUS_NONE and not disabled_card.is_selected_card()
		and disabled_card.get_row_tones().has(UNAVAILABLE) and disabled_card.get_display_text().contains("Already at its highest rank"),
		"an ineligible card is visibly disabled with its reason and cannot take focus")
	check(not menu.choices[2].visible and menu.choices[2].focus_mode == Control.FOCUS_NONE and menu.choices[1].is_selected_card(),
		"fewer offers: two cards, the hidden slot is no focus target")
	check(String(menu.get_header_text()).contains("Upgrades left to offer: 2"), "the header states the shorter offer")
	check_layout(menu, "two cards", 2)
	menu._choose(0)
	check(int(arena.level_ups.upgrades_claimed) == 0, "the disabled card cannot be chosen")
	# MAX LEVEL / Mastery keeps a clean layout. Two SEPARATE cases:
	#  (a) a realistic late-Endless Mastery rank (400): ELIGIBLE, focusable,
	#      and its tiny but real next-rank gain (about +0.08%) is displayed
	#      with enough precision, never "+0%";
	#  (b) an extreme rank (250000), kept only for presentation coverage.
	#      Mastery scales as 1 + 0.1 * sqrt(rank), so one more rank there
	#      changes damage by ~2e-6 relative, inside the 1e-5 relative
	#      tolerance of the EXISTING WeaponStats.changed_fields() comparison
	#      (is_equal_approx). UpgradeState therefore truthfully reports
	#      "no_effect", and the card must show exactly that: disabled, with the
	#      reason, no focus and no fake gain. Eligibility and balance are not
	#      changed by this UI patch.
	upgrades.ranks.clear()
	for id: StringName in [&"quickdraw", &"heavy_rounds", &"deadeye", &"split_shot", &"piercing_rounds"]:
		var definition := upgrades.get_definition(id)
		upgrades.ranks[id] = definition.max_rank
		upgrades.history.append(id)
	upgrades.ranks[&"dune_mastery"] = 400
	upgrades.refresh_stats()
	check(upgrades.is_build_complete() and upgrades.is_eligible(&"dune_mastery"),
		"fixture: a complete build with Mastery rank 400 eligible (%s)" % upgrades.check_rank_up(&"dune_mastery"))
	var mastery_offer: Array[StringName] = [&"dune_mastery"]
	menu.present(arena.player, mastery_offer, 999, 12)
	await frames(4)
	var mastery_card: ChoiceCard = menu.choices[0]
	var mastery_text: String = mastery_card.get_display_text()
	check(menu.layout.status_label.text == "MAX LEVEL" and menu.get_header_text().contains("Level-up choices still waiting: 12"),
		"MAX LEVEL status and waiting choices in the header")
	check(mastery_text.contains("Next rank: 401") and not mastery_text.contains("NEW") and not mastery_card.disabled
		and mastery_card.is_selected_card(), "eligible Mastery rank 401: next rank, no NEW badge, enabled and selected")
	var gain_row: Dictionary = row_with(menu.get_card_view(0), &"damage_percent")
	var gain_text := String(gain_row.get("text", ""))
	check(gain_text.begins_with("+") and gain_text.ends_with("% damage") and gain_text != "+0% damage"
		and RegEx.create_from_string("[1-9]").search(gain_text) != null and bool(gain_row.get("primary", false))
		and mastery_card.get_row_tones().has(GOOD), "the tiny real Mastery gain is a readable primary benefit (%s)" % gain_text)
	for size: Vector2i in SIZES:
		set_window(size)
		await frames(4)
		check_layout(menu, "mastery r400 %dx%d" % [size.x, size.y], 1)
	set_window(Vector2i(1280, 720))
	await frames(3)
	# (b) Extreme rank: truthful disabled presentation.
	upgrades.ranks[&"dune_mastery"] = 250000
	upgrades.refresh_stats()
	check(upgrades.check_rank_up(&"dune_mastery") == UpgradeState.REASON_NO_EFFECT,
		"rank 250000: the existing approximate stat comparison reports no_effect (%s)" % upgrades.check_rank_up(&"dune_mastery"))
	menu.present(arena.player, mastery_offer, 999, 12)
	await frames(4)
	var extreme_text: String = mastery_card.get_display_text()
	check(mastery_card.disabled and mastery_card.focus_mode == Control.FOCUS_NONE and not mastery_card.is_selected_card()
		and mastery_card.get_row_tones().has(UNAVAILABLE) and not mastery_card.get_row_tones().has(GOOD)
		and extreme_text.contains("No effect at the current limits") and extreme_text.contains("Next rank: 250001")
		and not extreme_text.contains("NEW"), "rank 250000: a disabled card with its reason and no invented gain")
	var claimed_before: int = arena.level_ups.upgrades_claimed
	menu._choose(0)
	check(int(arena.level_ups.upgrades_claimed) == claimed_before and upgrades.get_rank(&"dune_mastery") == 250000,
		"the disabled extreme Mastery card cannot be chosen")
	for size: Vector2i in SIZES:
		set_window(size)
		await frames(4)
		check_layout(menu, "mastery r250000 %dx%d" % [size.x, size.y], 1)
	set_window(Vector2i(1280, 720))
	upgrades.ranks.clear()
	upgrades.history.clear()
	upgrades.refresh_stats()
	menu.present(arena.player, real_offer, arena.run_state.get_choice_level(), 0)
	await frames(3)
	check(arena.level_ups.current_offer == real_offer, "the controller's frozen offer was never touched by the view fixture")
	await to_title()


# -------------------------------------------------------------- real oasis --

func _test_oasis_modal() -> void:
	var arena: Node = await new_arena(GUNSLINGER, pool_rules({&"offering": 100.0, &"oasis_ward": 100.0, &"resonant_water": 100.0}))
	var state: RunState = arena.run_state
	state.cures = state.get_capacity()
	var rules: OasisRewardRules = arena.oasis.rewards.rules
	arena.oasis.apply_blessing(rules.get_blessing(&"desert_hunter"))
	arena.oasis.blessings.advance(13.0)
	check(await open_oasis(arena), "the oasis modal opens")
	var menu: Control = arena.oasis_menu
	var token: int = arena.oasis.rewards.token
	var rng_state: int = arena.oasis.rewards.rng.state
	check(menu.layout != null and menu.layout.heading.text == "THE OASIS OFFERS A GIFT" and menu.layout.paused_badge.text == "PAUSED",
		"oasis: readable frame, own heading, PAUSED badge")
	check_cards_input_safe(menu, "oasis")
	var ids: Array[StringName] = arena.oasis.rewards.option_ids()
	for index in range(ids.size()):
		var view: Dictionary = menu.card_views[index]
		var card: ChoiceCard = menu.choices[index]
		check(card.get_artwork() == null and String(view.rank).is_empty() and String(view.badge).is_empty(),
			"oasis %s: empty frame, no invented rank or badge" % ids[index])
		if ids[index] == &"offering":
			check(tones(view) == [BAD, GOOD] and card.get_row_tones() == [BAD, GOOD], "Offering: cost first (red), level (green)")
		elif ids[index] == &"oasis_ward":
			check(tones(view).has(BAD) and describe_text(view).contains("Replaces Desert Hunter"), "Ward: the replaced blessing is a visible cost")
		elif ids[index] == &"resonant_water":
			check(describe_text(view).contains("Desert Hunter stays active"), "Resonant Water: separate from the running blessing")
	# The cost line is exactly as large as the benefit it pays for.
	var offering_slot := ids.find(&"offering")
	check(offering_slot >= 0, "fixture: the Offering is in the offer")
	if offering_slot >= 0:
		var rows: Array[Label] = (menu.choices[offering_slot] as ChoiceCard).get_row_labels()
		check(rows.size() == 2 and rows[0].get_theme_font_size("font_size") >= rows[1].get_theme_font_size("font_size"),
			"the cost line is never smaller than the benefit line")
	for size: Vector2i in SIZES:
		set_window(size)
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			await frames(4)
			check_layout(menu, "oasis %s %dx%d" % [locale, size.x, size.y], 3)
		await check_reachable(menu, "oasis %dx%d" % [size.x, size.y])
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	await frames(3)
	check(arena.oasis.rewards.token == token and arena.oasis.rewards.rng.state == rng_state and menu.offer_token == token
		and arena.oasis.rewards.option_ids() == ids, "oasis: language and size never redraw the frozen offer")
	# Held confirm guard, then a deliberate claim of the Offering.
	Input.action_press(&"ui_accept")
	arena.oasis.hide_modal()
	arena.oasis.open_modal()
	await seconds(0.45)
	var claims: int = arena.oasis.claims
	if offering_slot >= 0:
		menu.choices[offering_slot].pressed.emit()
	await frames(2)
	check(int(arena.oasis.claims) == claims, "a held confirm cannot claim an oasis card")
	Input.action_release(&"ui_accept")
	await frames(3)
	var cures_before: int = state.cures
	var level_before: int = state.level
	var pending_before: int = state.pending_level_ups
	if offering_slot >= 0:
		menu.choices[offering_slot].pressed.emit()
	await frames(2)
	check(int(arena.oasis.claims) == claims + 1 and state.cures == cures_before - 1 and state.level == level_before + 1
		and state.pending_level_ups == pending_before + 1, "the Offering trades exactly one Cure for one level")
	await to_title()


func _test_oasis_full_pouch_and_refresh() -> void:
	# Full healthy pouch: Drink is filtered, so only two cards exist.
	var arena: Node = await new_arena(SCATTERGUNNER, pool_rules({&"drink": 100.0, &"cleansing_spring": 100.0, &"supplies": 100.0}))
	arena.run_state.cures = arena.run_state.get_capacity()
	arena.run_state.level = 40
	check(await open_oasis(arena), "full pouch oasis opens")
	var menu: Control = arena.oasis_menu
	var ids: Array[StringName] = arena.oasis.rewards.option_ids()
	check(not ids.has(&"drink") and ids.size() == 2, "full pouch: Drink is never drawn (%s)" % str(ids))
	check(not menu.choices[2].visible and menu.choices[2].focus_mode == Control.FOCUS_NONE, "the empty third slot is no focus target")
	var spring_slot := ids.find(&"cleansing_spring")
	check(spring_slot >= 0 and describe_text(menu.card_views[spring_slot]).contains("Your pouch is full")
		and tones(menu.card_views[spring_slot]).has(CONDITION), "the Spring explains that its Cure waits on the ground")
	for size: Vector2i in SIZES:
		set_window(size)
		await frames(4)
		check_layout(menu, "full pouch %dx%d" % [size.x, size.y], 2)
	set_window(Vector2i(1280, 720))
	await to_title()
	# The same blessing again: refresh, not replace.
	var refresh_arena: Node = await new_arena(REAPER, pool_rules({&"steady_pulse": 100.0, &"fresh_insight": 100.0, &"supplies": 100.0}))
	var rules: OasisRewardRules = refresh_arena.oasis.rewards.rules
	refresh_arena.oasis.apply_blessing(rules.get_blessing(&"steady_pulse"))
	refresh_arena.oasis.blessings.advance(20.0)
	check(await open_oasis(refresh_arena), "refresh oasis opens")
	var refresh_menu: Control = refresh_arena.oasis_menu
	var slot: int = refresh_arena.oasis.rewards.option_ids().find(&"steady_pulse")
	check(slot >= 0 and describe_text(refresh_menu.card_views[slot]).contains("Refreshes your blessing to 60s")
		and not describe_text(refresh_menu.card_views[slot]).contains("Replaces"), "the same blessing shows a refresh line")
	await to_title()


# ----------------------------------------------------------- real mutation --

func _test_mutation_modal() -> void:
	var arena: Node = await new_arena(REAPER)
	var menu: Control = arena.mutation.menu
	var damage_before: float = arena.player.get_stats().damage
	# Held confirm BEFORE the identity choice opens.
	Input.action_press(&"ui_accept")
	check(await open_mutation(arena, 1), "the mutation modal opens (a level-up is queued behind it)")
	check(menu.layout != null and visible_cards(menu).size() == 4, "four cards, Remain Human included")
	var human: ChoiceCard = menu.choices[3]
	check(not human.disabled and human.focus_mode == Control.FOCUS_ALL and human.get_artwork() == null
		and not human.get_row_tones().has(GOOD) and not human.get_row_tones().has(BAD) and not human.badge_label.visible
		and not human.rank_label.visible, "Remain Human: focusable, neutral, no badge/rank, empty frame")
	# MUTATION POOL: the first card is whatever the seeded offer froze; every
	# pool mutation has at least one gain and one cost.
	var arm: ChoiceCard = menu.choices[0]
	var first_id: StringName = menu.offer_kinds[0]
	var arm_tones := arm.get_row_tones()
	check(arm_tones.has(GOOD) and arm_tones.has(BAD), "the first offered mutation shows its gain and its cost")
	var largest_gain := 0
	var smallest_cost := 1000
	for card: ChoiceCard in visible_cards(menu):
		for label: Label in card.get_row_labels():
			var tone := StringName(label.get_meta(&"tone", NEUTRAL))
			var font_size := label.get_theme_font_size("font_size")
			if tone == GOOD:
				largest_gain = maxi(largest_gain, font_size)
			elif tone == BAD:
				smallest_cost = mini(smallest_cost, font_size)
	check(largest_gain > 0 and smallest_cost < 1000 and smallest_cost >= largest_gain,
		"every downside is at least as large as the largest benefit (%d vs %d)" % [smallest_cost, largest_gain])
	check_cards_input_safe(menu, "mutation")
	# Focus chain: Down wraps through all four enabled cards.
	var chain_ok := true
	var current: Control = menu.choices[0]
	for step in range(4):
		var next_path: NodePath = current.focus_neighbor_bottom
		var next := current.get_node_or_null(next_path) as Control
		if next == null:
			chain_ok = false
			break
		current = next
	check(chain_ok and current == menu.choices[0], "Down cycles through all four cards (no dead target)")
	for size: Vector2i in SIZES:
		set_window(size)
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			await frames(4)
			check_layout(menu, "mutation %s %dx%d" % [locale, size.x, size.y], 4)
		await check_reachable(menu, "mutation %dx%d" % [size.x, size.y])
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	await frames(3)
	await seconds(0.45)
	arm.pressed.emit()
	await frames(2)
	check(arena.run_state.mutations.has_pending_choice() and int(menu.rejected_unarmed) >= 1,
		"the confirm held since before the modal cannot choose a mutation")
	Input.action_release(&"ui_accept")
	await frames(3)
	# The player presses and HOLDS confirm again, then clicks the card: the
	# mutation is chosen and the queued level-up opens while confirm is
	# still held. That held button must not carry over into the next modal.
	Input.action_press(&"ui_accept")
	await frames(2)
	arm.pressed.emit()
	await frames(4)
	var expected_damage := damage_before * float(MutationState.combine([first_id], false)["damage"])
	check(arena.run_state.mutations.get_id() == first_id and is_equal_approx(arena.player.get_stats().damage, expected_damage),
		"the deliberate click applies the first offered mutation with its real damage factor")
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.upgrade_menu.visible, "the queued level-up follows")
	await seconds(0.4)
	var claimed: int = arena.level_ups.upgrades_claimed
	arena.upgrade_menu.choices[0].pressed.emit()
	await frames(2)
	check(int(arena.level_ups.upgrades_claimed) == claimed and int(arena.run_state.pending_level_ups) == 1,
		"a confirm held across successive modal types picks nothing in the next modal")
	Input.action_release(&"ui_accept")
	await frames(3)
	arena.upgrade_menu.choices[0].pressed.emit()
	await frames(3)
	check(int(arena.level_ups.upgrades_claimed) == claimed + 1, "after the release the level-up choice works normally")
	await to_title()


func _test_mutation_human_keyboard() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER)
	gi._on_keyboard_mouse_activity()
	check(await open_mutation(arena), "mutation modal for the keyboard")
	var menu: Control = arena.mutation.menu
	var stats_before: WeaponStats = arena.player.get_stats()
	var damage_before: float = stats_before.damage
	var walk_before: float = arena.player.get_walk_speed()
	set_window(Vector2i(640, 480))
	await seconds(0.45)
	menu.choices[3].grab_focus()
	await frames(3)
	check(menu.layout.scroll.get_global_rect().grow(1.0).encloses(menu.choices[3].get_global_rect()),
		"640x480: the focused Remain Human card is scrolled into view")
	await tap_key(KEY_ENTER)
	await frames(3)
	check(arena.run_state.mutations.get_id() == MutationState.HUMAN and not arena.run_state.mutations.has_pending_choice()
		and arena.run_state.mutations.resolved.get(0, &"") == MutationState.DECLINE,
		"Enter on the fourth card chooses Remain Human (declines milestone 1 only)")
	check(is_equal_approx(arena.player.get_stats().damage, damage_before) and is_equal_approx(arena.player.get_walk_speed(), walk_before),
		"Remain Human changes no weapon or walking value")
	set_window(Vector2i(1280, 720))
	await to_title()
