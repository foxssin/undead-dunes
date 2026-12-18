extends Node

const CharacterCatalog := preload("res://scripts/characters/character_catalog.gd")
const Options := preload("res://scripts/debug/debug_fixture_options.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
# Clock stepping: fixed CLOCK_STEP model steps (the spawn director's hitch
# guard), as many per rendered frame as fit FRAME_BUDGET_USEC, at most
# MAX_STEPS_PER_FRAME (20 s of run time per frame).
const CLOCK_STEP := 0.1
const MAX_STEPS_PER_FRAME := 200
const FRAME_BUDGET_USEC := 12000

# ---------------------------------------------------------------------------
# Developer fixture owner (F6 on scenes/debug/debug_arena.tscn, or a debug
# engine started with `-- --debug-arena`).
#
# This owner processes ALWAYS so Reset/Exit/inspection work in real paused
# upgrade, oasis, pause and result modals. The child Arena is explicitly
# PAUSABLE: inheriting this owner's process mode would break every modal.
# No gameplay is copied here. All actions go through its scoped DebugHooks.
#
# SELECTION: map (both starting worlds, independent of unlocks: the Arena's
# existing fixture-only lock bypass keeps a locked world and taints the run),
# mode (all three), start area, character, that character's Ultimate (equipped
# by the fixture even when locked), start clock and start level. Lists come
# from DebugFixtureOptions and the character/Ultimate catalogs. apply_selection()
# validates the whole selection first: an impossible combination changes
# nothing and the status names the fix. A world the entry gate refuses for
# readiness is refused here too, before the old arena is freed.
#
# A lifetime lease blocks preference writes while this scene exists. The
# original character, mode, map, Ultimate choices, last entry refusal, audio
# levels and Engine.time_scale are restored on _exit_tree, including external
# scene changes. GameProgress is leased too: fixture runs are tainted (they
# never count), and the lease keeps the real profile out of reach while the
# fixture is open. Reset preserves the fixture settings but frees the WHOLE
# old arena (never partially resets live models). A generation token cancels
# old startup/time-jump work after Reset or Exit.
# ---------------------------------------------------------------------------

var arena: Node3D
var generation := 0
var jumping := false
var arm_cursor := false
# True once a Reset finished its start clock and start level (tests wait on it).
var settled := false
# Seconds a stopped clock jump still owes (Continue clock).
var clock_left := 0.0
var _leased := false
var _saved: Dictionary = {}
var fields: Dictionary = {}
var panel: PanelContainer
var banner: Label
var status: Label
var live: Label
var inspector: TextEdit
var _inspect_at := 0
var _cursor_block_until := 0
var _consume_trigger := false
var _last_flow := -1
# Localization (debug.* keys). The overlay translates explicitly and turns
# Godot's automatic Control translation off for its canvas, so `.text` holds
# the shown text. A language change re-applies every registered label, tab,
# list entry and the arena's own status line in place: no rebuild, no Reset,
# no change of a selection or of the running fixture.
var _texts: Array = [] # [Control, key, args]
var _tabs: TabContainer
var _tab_keys: Array[String] = []
var _static_choices: Dictionary = {} # field key -> Options table
var _status_key := ""
var _status_args: Array = []
var fixture :={"character": 0, "mode": 0, "area": 0, "map": Options.DESERT, "ultimates": {}, "level": 1,
	"upgrade": 101, "loot": 202, "spawn": 303, "boss": 404, "oasis": 505, "area_seed": 606, "start": 0.0}


func _ready() -> void:
	if not OS.is_debug_build():
		# Release exports must never construct an arena or developer controls.
		get_tree().change_scene_to_file.call_deferred(TITLE_SCENE)
		return
	_saved = {"mode": RunSession.selected_mode, "character": RunSession.selected_character,
		"map": RunSession.selected_map_id, "ultimates": RunSession.selected_ultimates.duplicate(),
		"refusal": RunSession.last_entry_refusal,
		"scale": Engine.time_scale, "music": GameAudio.music_volume, "sfx": GameAudio.sfx_volume}
	# The fixture opens on the session's world (as before), Desert otherwise.
	fixture.map = Options.default_map(RunSession.selected_map_id)
	GameAudio.debug_persistence_leases += 1
	# The same no-write lease for input and language settings.
	# Both services snapshot their live settings now and restore them when
	# the last lease ends (see their begin/end_debug_lease).
	GameInput.begin_debug_lease()
	GameLocale.begin_debug_lease()
	GameProgress.begin_debug_lease()
	if OS.get_cmdline_user_args().has("--debug-arena"):
		RunSession.debug_cli_consumed = true
	_leased = true
	_build_ui()
	reset_fixture.call_deferred()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_instance_valid(status):
		_relocalize()


func _relocalize() -> void:
	# Live language switch: re-apply texts in place (selections, metadata,
	# fields, the inspector and the running fixture stay untouched).
	for entry: Array in _texts:
		var control: Variant = entry[0]
		if is_instance_valid(control):
			(control as Control).set("text", Options.text(String(entry[1]), entry[2]))
	if is_instance_valid(_tabs):
		for index in range(mini(_tabs.get_tab_count(), _tab_keys.size())):
			_tabs.set_tab_title(index, Options.text(_tab_keys[index]))
	for key: String in _static_choices:
		var option: OptionButton = fields[key]
		for index in range(option.item_count):
			for entry: Dictionary in _static_choices[key]:
				if entry.id == option.get_item_metadata(index):
					option.set_item_text(index, String(Options.display(entry.label)))
	_relabel_characters()
	var ultimate: OptionButton = fields.ultimate
	for index in range(ultimate.item_count):
		ultimate.set_item_text(index, Options.ultimate_label(StringName(ultimate.get_item_metadata(index))))
	_relabel_placeholder(fields.enemy, "debug.ui.no_enemies" if (fields.enemy as OptionButton).disabled else "debug.ui.loading_enemies")
	var upgrade: OptionButton = fields.upgrade_id
	if is_instance_valid(arena) and arena.get("player") != null:
		var selected := upgrade.selected
		_refresh_upgrades()
		if selected >= 0 and selected < upgrade.item_count:
			upgrade.select(selected)
	else:
		_relabel_placeholder(upgrade, "debug.ui.ready_after_reset")
	if not _status_key.is_empty():
		status.text = Options.text(_status_key, _status_args)
	if is_instance_valid(arena) and arena.get("debug_hooks") != null and panel.visible:
		live.text = arena.get("debug_hooks").call("live_line")


func _relabel_placeholder(option: OptionButton, key: String) -> void:
	# The single "" entry of a list that has no real items yet.
	for index in range(option.item_count):
		if String(option.get_item_metadata(index)).is_empty():
			option.set_item_text(index, Options.text(key))


func _character_label(id: int) -> String:
	var title: Variant = CharacterCatalog.get_definition(id).get_card_title()
	return String(Options.display(title)).replace("\n", " / ")


func _relabel_characters() -> void:
	var option: OptionButton = fields.character
	for index in range(option.item_count):
		option.set_item_text(index, _character_label(int(option.get_item_metadata(index))))


func _exit_tree() -> void:
	generation += 1
	_cancel_arena_fade()
	if not _leased:
		return
	get_tree().paused = false
	Engine.time_scale = _saved.scale
	RunSession.selected_mode = _saved.mode
	RunSession.selected_character = _saved.character
	RunSession.selected_map_id = _saved.map
	RunSession.selected_ultimates = _saved.ultimates
	RunSession.last_entry_refusal = _saved.refusal
	GameAudio.music_volume = _saved.music
	GameAudio.sfx_volume = _saved.sfx
	GameAudio.debug_persistence_leases = maxi(0, GameAudio.debug_persistence_leases - 1)
	GameInput.end_debug_lease()
	GameLocale.end_debug_lease()
	GameProgress.end_debug_lease()
	GameAudio.stop_music(0.0)
	GameAudio.stop_gameplay_sfx()
	GameAudio.set_music_ducked(false)
	_leased = false


func reset_fixture() -> void:
	# Called deferred from UI/navigation so no signal emitter is freed during
	# its own callback. Removing the old arena immediately neutralizes stale
	# deferred upgrade/result/fade callbacks, which all check is_inside_tree.
	# The selected world is checked with the run entry gate (debug bypass for
	# locks only) BEFORE the old arena goes, so a refusal keeps it playable.
	var entry: Dictionary = GameProgress.check_run_entry(StringName(fixture.map), &"", true)
	if not bool(entry.get("ok", false)):
		_say("debug.status.map_cannot_start", [Options.map_label_id(fixture.map), entry.get("reason", "")])
		settled = true
		return
	generation += 1
	var token := generation
	jumping = false
	arm_cursor = false
	settled = false
	clock_left = 0.0
	get_tree().paused = false
	if is_instance_valid(arena):
		_cancel_arena_fade()
		remove_child(arena)
		arena.queue_free()
	GameAudio.stop_music(0.0)
	GameAudio.stop_gameplay_sfx()
	GameAudio.set_music_ducked(false)
	# Keep fixture values as catalog IDs, not dropdown positions. Reordering
	# cards or appending a character must not silently select another survivor.
	fixture.character = clampi(int(fixture.character), 0, CharacterCatalog.count() - 1)
	RunSession.selected_character = fixture.character
	RunSession.selected_mode = fixture.mode
	# The map is a session field like the mode; the Arena's start gate keeps a
	# locked world for an explicit fixture (it never falls back to the Desert).
	RunSession.selected_map_id = StringName(fixture.map)
	RunSession.set_ultimate(fixture.character, StringName((fixture.ultimates as Dictionary).get(fixture.character, &"")))
	var packed: PackedScene = load(ARENA_SCENE)
	arena = packed.instantiate()
	arena.process_mode = Node.PROCESS_MODE_PAUSABLE
	arena.set("debug_fixture", true)
	for key in ["upgrade", "loot", "spawn", "boss", "oasis"]:
		arena.set(key + "_seed", fixture[key])
	arena.set("area_seed", fixture.area_seed)
	arena.connect("debug_navigation_requested", _navigate)
	add_child(arena)
	if bool(arena.get("entry_refused")):
		_say("debug.status.arena_refused", [Options.map_label_id(fixture.map), arena.get("entry_refusal")])
		settled = true
		return
	# Player normally randomizes combat independently in _ready(). For a
	# repeatable fixture derive its crit/proc stream from the upgrade seed
	# AFTER that callback and before the first gameplay physics frame.
	if int(fixture.upgrade) != 0:
		arena.get("player").get("combat_rng").seed = int(fixture.upgrade) * 7919 + 17
	arena.get("director").set("spawning_enabled", false)
	fields.no_damage.set_pressed_no_signal(false)
	fields.no_expiry.set_pressed_no_signal(false)
	fields.spawns.set_pressed_no_signal(false)
	_refresh_upgrades()
	_refresh_enemies()
	if int(fixture.area) == Options.AREA_CISTERN:
		arena.travel.debug_travel_now(true)
		for frame in range(600):
			if token != generation or not is_inside_tree():
				return
			if int(arena.get("flow_state")) == 0:
				break
			await get_tree().process_frame
	if token != generation or not is_inside_tree():
		return
	_say("debug.status.fresh_fixture", [Options.map_label_id(fixture.map), Options.mode_label_id(int(fixture.mode))])
	if float(fixture.start) > 0.0:
		await jump_clock(float(fixture.start))
		if token != generation or not is_inside_tree():
			return
	if int(fixture.level) > 1 and int(arena.get("flow_state")) == 0:
		_command(&"level_to", int(fixture.level))
	settled = true


func apply_selection(selection: Dictionary) -> String:
	# Validate a (partial) selection against the current one; on success store
	# it and Reset. Returns "" or the refusal (also shown in the status line).
	var character := int(selection.get("character", fixture.character))
	var merged := {"map": fixture.map, "mode": fixture.mode, "area": fixture.area, "character": character,
		"ultimate": (fixture.ultimates as Dictionary).get(character, &""), "start": fixture.start, "level": fixture.level}
	merged.merge(selection, true)
	var problem := Options.validate(merged)
	if not problem.is_empty():
		_say("debug.reply.refused", [problem])
		return problem
	fixture.map = StringName(merged.map)
	fixture.mode = int(merged.mode)
	fixture.area = int(merged.area)
	fixture.character = character
	fixture.start = float(merged.start)
	fixture.level = int(merged.level)
	(fixture.ultimates as Dictionary)[character] = StringName(merged.ultimate)
	for key in ["upgrade", "loot", "spawn", "boss", "oasis", "area_seed"]:
		if selection.has(key):
			fixture[key] = int(selection[key])
	# Keep the panel fields equal to the stored selection (a later Reset
	# button press applies the same fixture).
	for key in ["map", "mode", "area", "character"]:
		_select_value(key, fixture[key])
	_refresh_ultimate_choices()
	fields.start.value = fixture.start
	fields.level.value = fixture.level
	settled = false
	reset_fixture.call_deferred()
	return ""


func _select_value(key: String, value: Variant) -> void:
	var option: OptionButton = fields[key]
	for index in range(option.item_count):
		if option.get_item_metadata(index) == value:
			option.select(index)
			return


func _say(key: String, args: Array = []) -> void:
	# The arena's own status lines: remembered as key + raw args so a live
	# language change re-renders them (keys/descriptors in args included).
	_status_key = key
	_status_args = args
	status.text = Options.text(key, args)


static func _flag(value: bool) -> String:
	return Options.text("debug.common.true" if value else "debug.common.false")


func run_command(command: StringName, value: Variant = null) -> String:
	# The same path as a panel button; returns the status reply.
	_command(command, value)
	return status.text


func _navigate(restart: bool) -> void:
	if restart:
		reset_fixture.call_deferred()
	else:
		exit_fixture.call_deferred()


func exit_fixture() -> void:
	# _exit_tree owns restoration even when a caller changes scene directly.
	get_tree().paused = false
	get_tree().change_scene_to_file(TITLE_SCENE)


func _cancel_arena_fade() -> void:
	# The arena also cancels its travel fade when it leaves the tree; doing it
	# first keeps a Reset from racing a tween callback of the old arena.
	if is_instance_valid(arena) and arena.get("travel") != null:
		arena.travel.cancel_fade()


func _command(command: StringName, value: Variant = null) -> void:
	if jumping or not is_instance_valid(arena):
		_say("debug.status.busy")
		return
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return
	# Hook replies arrive already translated; they are not re-rendered.
	_status_key = ""
	status.text = hooks.call("execute", command, value)
	_refresh_upgrades()


func jump_clock(seconds: float) -> void:
	# Clock stepping is deliberately NOT a physics fast-forward. It pauses
	# the tree while manually advancing Arena.advance_frame in CLOCK_STEP
	# steps, as many per rendered frame as fit the frame budget (so even the
	# 3600 s maximum takes only seconds). No duplicate automatic tick,
	# movement, collision, or shooting runs during the batch. A mandatory
	# event STOPS the jump so it can be inspected: a boss warning/fight, a
	# modal (level-up, reward, site offer), travel or the result. The unused
	# rest stays in clock_left for Continue clock.
	if jumping or not is_instance_valid(arena) or int(arena.get("flow_state")) != 0 or not is_finite(seconds):
		_say("debug.status.clock_requires_play")
		return
	var remaining := clampf(seconds, 0.0, Options.MAX_START_CLOCK)
	var held: Variant = _clock_stop_reason()
	if held != null:
		clock_left = remaining
		_say("debug.status.clock_held", [held])
		return
	jumping = true
	var token := generation
	var completed := 0.0
	var stopped: Variant = null
	get_tree().paused = true
	while remaining > 0.00001:
		var frame_start := Time.get_ticks_usec()
		for step in range(MAX_STEPS_PER_FRAME):
			stopped = _clock_stop_reason()
			if stopped != null:
				break
			var delta := minf(CLOCK_STEP, remaining)
			arena.advance_frame(delta)
			remaining -= delta
			completed += delta
			if remaining <= 0.00001 or Time.get_ticks_usec() - frame_start > FRAME_BUDGET_USEC:
				break
		if stopped != null:
			break
		_say("debug.status.clock_only", [completed])
		await get_tree().process_frame
		if not is_inside_tree() or token != generation:
			return
	jumping = false
	clock_left = maxf(0.0, remaining) if stopped != null else 0.0
	# Deferred modal opening may still be queued. Its flow flag is already
	# changed, so do not unpause the frame preceding that opening.
	get_tree().paused = int(arena.get("flow_state")) != 0
	if stopped == null:
		_say("debug.status.clock_finished", [completed])
	else:
		_say("debug.status.clock_stopped", [completed, stopped, clock_left])


func continue_clock() -> void:
	if clock_left <= 0.0:
		_say("debug.status.nothing_to_continue")
		return
	jump_clock(clock_left)


func _clock_stop_reason() -> Variant:
	# null while the clock may run; otherwise a re-renderable descriptor.
	var flow := int(arena.get("flow_state"))
	if flow != 0:
		return LocText.msg("debug.status.stop_modal", {"flow": flow})
	if int(arena.get("bosses").get("phase")) != 0:
		return LocText.msg("debug.status.stop_boss")
	return null


func jump_to_timed_event(death_march_only: bool) -> void:
	if jumping or not is_instance_valid(arena) or arena.get("debug_hooks") == null:
		return
	var target: Dictionary = arena.get("debug_hooks").call("next_timed_event", death_march_only)
	if target.has("error"):
		_say("debug.reply.refused", [String(target.error)])
		return
	# Step just past the entry's time: the real timeline starts it.
	jump_clock(float(target.time) - float(arena.get("elapsed_time")) + 0.15)


func _process(_delta: float) -> void:
	_update_input_gate()
	if not is_instance_valid(arena) or not is_instance_valid(banner):
		return
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return
	var flow: int = arena.get("flow_state")
	if flow != _last_flow:
		_last_flow = flow
		if flow != 0:
			# Clear the product modal once on entry. Tools can still be
			# reopened while paused to inspect, Reset or toggle protection.
			panel.hide()
	banner.text = Options.text("debug.banner", [Options.map_label_id(fixture.map),
		Options.mode_label_id(int(fixture.mode)), _flag(bool(hooks.get("no_new_damage"))), _flag(bool(hooks.get("no_fatal_expiry")))])
	if Time.get_ticks_msec() >= _inspect_at:
		_inspect_at = Time.get_ticks_msec() + 200
		if panel.visible:
			live.text = hooks.call("live_line")
		if inspector.is_visible_in_tree():
			var scroll := inspector.scroll_vertical
			inspector.text = JSON.stringify(hooks.call("snapshot"), "  ")
			inspector.scroll_vertical = scroll


func _physics_process(_delta: float) -> void:
	_update_input_gate()


func _update_input_gate() -> void:
	if not is_instance_valid(arena) or not is_instance_valid(panel) or arena.get("player") == null:
		return
	var player: Node3D = arena.get("player")
	var focus := get_viewport().gui_get_focus_owner()
	# Keyboard navigation inside an OptionButton/inspector also owns arrows;
	# the same gate covers both typing and navigating developer controls.
	var typing := focus != null and panel.is_ancestor_of(focus)
	var mouse := get_viewport().get_mouse_position()
	if not Input.is_action_pressed("shoot"):
		_consume_trigger = false
	player.set("debug_typing", typing)
	player.set("debug_pointer_blocked", typing or arm_cursor or _consume_trigger or Time.get_ticks_msec() < _cursor_block_until or (panel.visible and panel.get_global_rect().has_point(mouse)) or mouse.y < 36.0)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and is_instance_valid(panel):
		if not panel.visible or not panel.get_global_rect().has_point(event.position):
			get_viewport().gui_release_focus()
	if not arm_cursor or not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if panel.visible and panel.get_global_rect().has_point(event.position):
		return
	if event.position.y < 36:
		return
	var camera: Camera3D = arena.get("player").get_node("Camera3D")
	var ray := camera.project_ray_normal(event.position)
	var origin := camera.project_ray_origin(event.position)
	var plane := Plane(Vector3.UP, arena.get("player").global_position.y)
	var point: Variant = plane.intersects_ray(origin, ray)
	arm_cursor = false
	_consume_trigger = true
	_cursor_block_until = Time.get_ticks_msec() + 250
	get_viewport().set_input_as_handled()
	if point is Vector3:
		_command(&"spawn", {"file": _selected("enemy"), "count": int(fields.count.value), "point": point})


# ------------------------------------------------------------------------- UI
# The overlay is built from standard Godot Controls. This keeps it separate
# from product menus and makes adding developer commands a small local edit.
# Scroll containers and wrapping labels keep every command reachable at the
# project's 640x480 minimum. The top banner stays visible when collapsed.
# Buttons never take keyboard focus; a focused list or the inspector blocks
# gameplay input through the gate above, so nothing bleeds into the run.

func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.layer = 100
	# Texts below are translated explicitly (see _relocalize); automatic
	# translation would translate shown text a second time.
	canvas.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(canvas)
	var top := HBoxContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 6
	top.offset_right = -6
	canvas.add_child(top)
	banner = Label.new()
	banner.add_theme_font_size_override("font_size", 14)
	banner.add_theme_color_override("font_color", Color.YELLOW)
	banner.add_theme_color_override("font_outline_color", Color.BLACK)
	banner.add_theme_constant_override("outline_size", 6)
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.clip_text = true
	top.add_child(banner)
	var toggle := Button.new()
	_bind_text(toggle, "debug.ui.tools")
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.pressed.connect(_toggle_panel)
	top.add_child(toggle)
	panel = PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	panel.offset_left = -378
	panel.offset_right = -6
	panel.offset_top = 38
	panel.offset_bottom = -8
	canvas.add_child(panel)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.045, 0.055, 0.98)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	panel.add_child(column)
	var nav := HBoxContainer.new()
	nav.name = "Nav"
	column.add_child(nav)
	_button(nav, "debug.ui.reset_fixture", _apply_fixture)
	_button(nav, "debug.ui.title", exit_fixture)
	_button(nav, "debug.ui.pause", _command.bind(&"pause", null))
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.add_theme_font_size_override("font_size", 13)
	column.add_child(status)
	live = Label.new()
	live.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	live.add_theme_font_size_override("font_size", 12)
	live.add_theme_color_override("font_color", Color(0.6, 0.9, 1.0))
	column.add_child(live)
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(tabs)
	_tabs = tabs
	_build_fixture_tab(_tab(tabs, "debug.tab.fixture"))
	_build_combat_tab(_tab(tabs, "debug.tab.combat"))
	_build_boss_tab(_tab(tabs, "debug.tab.bosses"))
	_build_hero_tab(_tab(tabs, "debug.tab.hero"))
	_build_world_tab(_tab(tabs, "debug.tab.world"))
	_build_necropolis_tab(_tab(tabs, "debug.tab.necropolis"))
	var details := _tab(tabs, "debug.tab.inspect")
	_label(details, "debug.ui.inspect_help")
	inspector = TextEdit.new()
	inspector.editable = false
	inspector.custom_minimum_size = Vector2(0, 850)
	inspector.add_theme_font_size_override("font_size", 12)
	details.add_child(inspector)


func _build_fixture_tab(setup: VBoxContainer) -> void:
	_label(setup, "debug.ui.fixture_help")
	var map_ids := _static_choice(setup, "map", Options.MAPS)
	fields.map.select(maxi(0, map_ids.find(fixture.map)))
	_static_choice(setup, "mode", Options.MODES)
	_static_choice(setup, "area", Options.AREAS)
	# Use the same data and stable IDs as CharacterSelect. A fourth character
	# only needs its definition/catalog entry, not another hard-coded UI list.
	var character_labels: Array[String] = []
	var character_ids := CharacterCatalog.get_menu_order()
	for id in character_ids:
		character_labels.append(_character_label(id))
	_choice(setup, "character", character_labels, character_ids)
	fields.character.select(maxi(0, character_ids.find(int(fixture.character))))
	fields.character.item_selected.connect(_on_character_selected)
	_choice(setup, "ultimate", [Options.ultimate_label(&"")], [&""])
	_refresh_ultimate_choices()
	for key in ["upgrade", "loot", "spawn", "boss", "oasis", "area_seed"]:
		# The seed's field id is a technical name; only the wording translates.
		_number(setup, key, "debug.ui.seed", 0, 2147483647, fixture[key], 1.0, [key])
	_number(setup, "start", "debug.ui.start_clock", 0, Options.MAX_START_CLOCK, 0)
	_number(setup, "level", "debug.ui.start_level", 1, Options.MAX_START_LEVEL, 1)
	_label(setup, "debug.ui.time_help")
	var speed := HSlider.new()
	speed.min_value = 0.1
	speed.max_value = 1.0
	speed.step = 0.1
	speed.value = 1.0
	speed.value_changed.connect(_set_speed)
	setup.add_child(speed)
	for seconds in [10, 60, 300]:
		_button(setup, "debug.ui.clock_plus", jump_clock.bind(float(seconds)), [seconds])
	_button(setup, "debug.ui.continue_clock", continue_clock)


func _build_combat_tab(combat: VBoxContainer) -> void:
	_check(combat, "no_damage", "debug.ui.godmode_no_damage", &"no_damage")
	_check(combat, "no_expiry", "debug.ui.godmode_no_expiry", &"no_expiry")
	_check(combat, "spawns", "debug.ui.normal_spawning", &"spawns")
	_number(combat, "spawn_rate", "debug.ui.spawn_rate", 0.25, 3.0, 1.0, 0.25)
	_button(combat, "debug.ui.set_spawn_rate", _number_command.bind(&"spawn_rate", "spawn_rate"))
	_number(combat, "enemy_cap", "debug.ui.enemy_cap", 1, 240, 240)
	_button(combat, "debug.ui.set_enemy_cap", _number_command.bind(&"enemy_cap", "enemy_cap"))
	_number(combat, "count", "debug.ui.enemy_count", 1, 12, 1)
	# Populate only after the actual arena exists, so menu and command can
	# consult the SAME configured BossDefinition, including legacy assets.
	_choice(combat, "enemy", [Options.text("debug.ui.loading_enemies")], [""])
	_button(combat, "debug.ui.spawn_offscreen", _spawn_offscreen)
	_button(combat, "debug.ui.spawn_at_click", _arm_spawn)
	_label(combat, "debug.ui.controlled_enemies_help")
	_button(combat, "debug.ui.specialist_attack", _command.bind(&"specialist_attack", null))
	_button(combat, "debug.ui.clear_enemies_guarded", _command.bind(&"clear_enemies", null))
	_number(combat, "stage", "debug.ui.boss_stage", 1, 100, 1)
	_button(combat, "debug.ui.start_boss_event", _number_command.bind(&"boss", "stage"))
	_button(combat, "debug.ui.relocate_boss", _command.bind(&"relocate_boss", null))
	_button(combat, "debug.ui.defeat_boss", _command.bind(&"defeat_boss", null))
	_number(combat, "xp", "debug.ui.grant_xp", 1, 100000, 20)
	_button(combat, "debug.ui.grant_xp_button", _number_command.bind(&"xp", "xp"))
	_button(combat, "debug.ui.gain_level", _command.bind(&"level", null))
	_choice(combat, "upgrade_id", [Options.text("debug.ui.ready_after_reset")], [""])
	_button(combat, "debug.ui.apply_upgrade", _upgrade)


func _build_boss_tab(box: VBoxContainer) -> void:
	_label(box, "debug.ui.boss_help")
	_static_choice(box, "boss_id", Options.BOSSES)
	_button(box, "debug.ui.start_selected_boss", _boss_select)
	_button(box, "debug.ui.boss_to_45", _command.bind(&"boss_health", 0.45))
	_button(box, "debug.ui.boss_to_10", _command.bind(&"boss_health", 0.1))
	_button(box, "debug.ui.relocate_boss", _command.bind(&"relocate_boss", null))
	_button(box, "debug.ui.defeat_boss_real", _command.bind(&"defeat_boss", null))
	_button(box, "debug.ui.remove_boss", _command.bind(&"boss_remove", null))
	_button(box, "debug.ui.clear_enemies", _command.bind(&"clear_enemies", null))


func _build_hero_tab(box: VBoxContainer) -> void:
	_label(box, "debug.ui.hero_help")
	_button(box, "debug.ui.ultimate_charge", _command.bind(&"ultimate_charge", null))
	_button(box, "debug.ui.ultimate_trigger", _command.bind(&"ultimate_trigger", null))
	_button(box, "debug.ui.ultimate_reset", _command.bind(&"ultimate_reset", null))
	_button(box, "debug.ui.skills_refresh", _command.bind(&"skills_refresh", null))
	_number(box, "level_to", "debug.ui.raise_to_level", 1, Options.MAX_START_LEVEL, 5)
	_button(box, "debug.ui.raise_level", _number_command.bind(&"level_to", "level_to"))
	_label(box, "debug.ui.upgrades_help")


func _build_world_tab(world: VBoxContainer) -> void:
	_label(world, "debug.ui.world_help")
	_number(world, "insight", "debug.ui.insight_stage", 0, 3, 0)
	_button(world, "debug.ui.set_insight_stage", _number_command.bind(&"insight", "insight"))
	_button(world, "debug.ui.insight_probes", _command.bind(&"insight_probes", null))
	_button(world, "debug.ui.visit_memory_cache", _command.bind(&"insight_visit", &"memory_cache"))
	_button(world, "debug.ui.visit_echo_shrine", _command.bind(&"insight_visit", &"echo_shrine"))
	# The optional Thirsting Saint, through production paths only
	# (real site, real Summon/Leave modal, real BossDirector event and kill).
	_label(world, "debug.ui.saint_heading")
	_button(world, "debug.ui.visit_mirrored_oasis", _command.bind(&"insight_visit", &"thirsting_saint"))
	_button(world, "debug.ui.summon_saint", _command.bind(&"saint_summon", null))
	_button(world, "debug.ui.saint_lunge", _command.bind(&"saint_attack", &"saint_lunge"))
	_button(world, "debug.ui.saint_pools", _command.bind(&"saint_attack", &"saint_pools"))
	_button(world, "debug.ui.defeat_current_boss", _command.bind(&"defeat_boss", null))
	_button(world, "debug.ui.saint_despawn", _command.bind(&"saint_despawn", null))
	_button(world, "debug.ui.reset_encounter", _apply_fixture)
	# The Abandoned Caravan (internal id forgotten_shelter; surface, no Insight
	# needed), production paths only: the route itself is played for real.
	_label(world, "debug.ui.caravan_heading")
	_button(world, "debug.ui.caravan_reveal", _command.bind(&"shelter_reveal", null))
	_button(world, "debug.ui.caravan_visit", _command.bind(&"shelter_visit", null))
	_label(world, "debug.ui.ring_heading")
	_button(world, "debug.ui.ring_start", _command.bind(&"ring_start", null))
	_label(world, "debug.ui.timed_heading")
	_button(world, "debug.ui.next_timed_event", jump_to_timed_event.bind(false))
	_number(world, "cures", "debug.ui.carried_cures", 0, 1, 0)
	_button(world, "debug.ui.set_carried_cures", _number_command.bind(&"cures", "cures"))
	for source in [&"normal", &"boss", &"rescue"]:
		_button(world, "debug.ui.drop_cure_" + String(source), _command.bind(&"drop", source))
	_button(world, "debug.ui.infect", _command.bind(&"infect", null))
	_button(world, "debug.ui.heal", _command.bind(&"heal", null))
	_button(world, "debug.ui.clear_immunity", _command.bind(&"immunity", null))
	_number(world, "episode", "debug.ui.episodes", 0, 10000, 0)
	_button(world, "debug.ui.set_episodes", _number_command.bind(&"episode", "episode"))
	_number(world, "remaining", "debug.ui.infection_remaining", 0.05, 30, 5, 0.05)
	_button(world, "debug.ui.set_infection_remaining", _number_command.bind(&"remaining", "remaining"))
	_button(world, "debug.ui.spawn_oasis", _command.bind(&"oasis", null))
	_button(world, "debug.ui.visit_oasis", _command.bind(&"oasis_reward", null))
	# The oasis pool's six blessings (shared slot rules; see debug_hooks).
	var blessing_buttons := ["debug.ui.blessing_flowing_sands", "debug.ui.blessing_suns_fury",
		"debug.ui.blessing_desert_hunter", "debug.ui.blessing_steady_pulse", "debug.ui.blessing_oasis_ward",
		"debug.ui.blessing_buried_talisman"]
	for index in range(blessing_buttons.size()):
		_button(world, blessing_buttons[index], _command.bind(&"blessing", index))
	_button(world, "debug.ui.challenge_wave", _command.bind(&"challenge_wave", null))
	for entry in [["debug.ui.discover_quicksand", &"discover"], ["debug.ui.open_portal", &"open"],
			["debug.ui.travel_now", &"travel"], ["debug.ui.fail_load", &"fail_load"]]:
		_button(world, entry[0], _command.bind(entry[1], null))


func _build_necropolis_tab(box: VBoxContainer) -> void:
	_label(box, "debug.ui.necropolis_help")
	for entry in Options.SITES:
		var site_id: StringName = entry.id
		_button(box, "debug.ui.site_reveal_west", _command.bind(&"site_reveal", {"site": site_id, "side": -1}), [entry.label])
		_button(box, "debug.ui.site_reveal_east", _command.bind(&"site_reveal", {"site": site_id, "side": 1}), [entry.label])
		_button(box, "debug.ui.site_use", _command.bind(&"site_use", site_id), [entry.label])
	_button(box, "debug.ui.catacombs_finish", _command.bind(&"catacombs_finish", null))
	_label(box, "debug.ui.horde_heading")
	_button(box, "debug.ui.horde_above", _command.bind(&"horde", -1))
	_button(box, "debug.ui.horde_below", _command.bind(&"horde", 1))
	_label(box, "debug.ui.king_heading")
	_button(box, "debug.ui.king_tomb_west", _command.bind(&"king_reveal", 0))
	_button(box, "debug.ui.king_tomb_east", _command.bind(&"king_reveal", 1))
	_button(box, "debug.ui.king_tomb_central", _command.bind(&"king_reveal", 2))
	_button(box, "debug.ui.king_next_site", _command.bind(&"king_reveal", -1))
	_button(box, "debug.ui.king_use", _command.bind(&"king_use", null))
	_button(box, "debug.ui.king_fight", _command.bind(&"king_fight", null))
	_label(box, "debug.ui.death_march_heading")
	_button(box, "debug.ui.next_death_march", jump_to_timed_event.bind(true))


func _bind_text(control: Control, key: String, args: Array = []) -> void:
	# Shows a debug.* text now and re-applies it on a language change.
	control.set("text", Options.text(key, args))
	_texts.append([control, key, args])


func _tab(tabs: TabContainer, key: String) -> VBoxContainer:
	# The node name stays a stable technical id; the tab shows the text.
	var scroll := ScrollContainer.new()
	scroll.name = key.get_extension().capitalize()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	tabs.set_tab_title(tabs.get_tab_count() - 1, Options.text(key))
	_tab_keys.append(key)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	return box


func _static_choice(box: Container, key: String, table: Array[Dictionary]) -> Array:
	# A list built from an Options table: label keys shown, ids as metadata.
	var labels: Array[String] = []
	var ids: Array = []
	for entry in table:
		labels.append(String(Options.display(entry.label)))
		ids.append(entry.id)
	_choice(box, key, labels, ids)
	_static_choices[key] = table
	return ids


func _button(box: Container, key: String, action: Callable, args: Array = []) -> void:
	# Column buttons wrap long labels to the panel width. In a row (the nav
	# HBox) a wrapping button reports no natural width and the row squeezes it
	# into a thin, tall strip, so row buttons keep one line, share the row
	# evenly from their natural minimum and stay at a fixed readable height.
	var button := Button.new()
	_bind_text(button, key, args)
	button.focus_mode = Control.FOCUS_NONE
	if box is HBoxContainer:
		button.autowrap_mode = TextServer.AUTOWRAP_OFF
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_stretch_ratio = 1.0
		button.custom_minimum_size = Vector2(0, 32)
	else:
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.pressed.connect(action)
	box.add_child(button)


func _label(box: Container, key: String, args: Array = []) -> void:
	var label := Label.new()
	_bind_text(label, key, args)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 13)
	box.add_child(label)


func _number(box: Container, key: String, title: String, minimum: float, maximum: float, initial: float, step: float = 1.0,
		title_args: Array = []) -> void:
	_label(box, title, title_args)
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = step
	spin.value = initial
	fields[key] = spin
	box.add_child(spin)


func _choice(box: Container, key: String, labels: Array, values: Array) -> void:
	var option := OptionButton.new()
	option.clip_text = true
	for index in range(labels.size()):
		option.add_item(str(labels[index]))
		option.set_item_metadata(index, values[index])
	fields[key] = option
	box.add_child(option)


func _check(box: Container, key: String, title: String, command: StringName) -> void:
	var check := CheckButton.new()
	_bind_text(check, title)
	check.focus_mode = Control.FOCUS_NONE
	check.toggled.connect(_toggle_command.bind(command))
	fields[key] = check
	box.add_child(check)


func _toggle_command(value: bool, command: StringName) -> void:
	_command(command, value)


func _selected(key: String) -> Variant:
	var option: OptionButton = fields[key]
	return option.get_item_metadata(option.selected)


func _number_command(command: StringName, key: String) -> void:
	_command(command, fields[key].value)


func _boss_select() -> void:
	_command(&"boss_select", _selected("boss_id"))


func _on_character_selected(_index: int) -> void:
	_refresh_ultimate_choices()


func _refresh_ultimate_choices() -> void:
	# Only the selected character's own Ultimates are offered (plus none).
	var character := int(_selected("character"))
	var wanted := StringName((fixture.ultimates as Dictionary).get(character, &""))
	var option: OptionButton = fields.ultimate
	option.clear()
	for id in Options.ultimate_choices(character):
		option.add_item(Options.ultimate_label(id))
		option.set_item_metadata(option.item_count - 1, id)
		if id == wanted:
			option.select(option.item_count - 1)


func _apply_fixture() -> void:
	var selection := {"map": _selected("map"), "mode": _selected("mode"), "area": _selected("area"),
		"character": _selected("character"), "ultimate": _selected("ultimate"),
		"start": fields.start.value, "level": fields.level.value}
	for key in ["upgrade", "loot", "spawn", "boss", "oasis", "area_seed"]:
		selection[key] = fields[key].value
	apply_selection(selection)


func _toggle_panel() -> void:
	arm_cursor = false
	panel.visible = not panel.visible
	get_viewport().gui_release_focus()


func _set_speed(value: float) -> void:
	Engine.time_scale = clampf(value, 0.1, 1.0)


func _spawn_offscreen() -> void:
	_command(&"spawn", {"file": _selected("enemy"), "count": int(fields.count.value)})


func _arm_spawn() -> void:
	if String(_selected("enemy")).is_empty():
		_say("debug.status.no_enemy_definition")
		return
	arm_cursor = true
	panel.hide()
	get_viewport().gui_release_focus()
	_say("debug.status.click_floor")


func _refresh_enemies() -> void:
	# Reset rescans the directory and preserves the selected filename when
	# it is still eligible. Non-enemy resources (plans) and explicitly marked
	# bosses stay out of this ordinary-spawn list, irrespective of filenames.
	var option: OptionButton = fields.enemy
	var previous := String(option.get_item_metadata(option.selected)) if option.selected >= 0 else ""
	option.clear()
	var files := DirAccess.get_files_at("res://data/enemies")
	files.sort()
	var boss: BossDefinition = arena.get("bosses").get("boss_definition")
	var configured: EnemyDefinition = boss.enemy if boss != null else null
	for file in files:
		if not file.ends_with(".tres"):
			continue
		var resource: Resource = load("res://data/enemies/" + file)
		if not resource is EnemyDefinition:
			continue
		var definition := resource as EnemyDefinition
		if definition.is_boss_definition(configured):
			continue
		option.add_item(file)
		option.set_item_metadata(option.item_count - 1, file)
		if file == previous:
			option.select(option.item_count - 1)
	option.disabled = option.item_count == 0
	if option.disabled:
		option.add_item(Options.text("debug.ui.no_enemies"))
		option.set_item_metadata(0, "")


func _upgrade() -> void:
	_command(&"upgrade", _selected("upgrade_id"))


func _refresh_upgrades() -> void:
	if not is_instance_valid(arena) or arena.get("player") == null:
		return
	var option: OptionButton = fields.upgrade_id
	option.clear()
	var upgrades: RefCounted = arena.get("player").get("upgrades")
	for definition in upgrades.get("pool"):
		# display_name is a neutral key: resolved here, at display time.
		option.add_item("%s [%s]" % [Options.display(definition.display_name),
			Options.display(upgrades.call("check_rank_up", definition.id))])
		option.set_item_metadata(option.item_count - 1, definition.id)
