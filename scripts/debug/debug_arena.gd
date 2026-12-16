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
var fixture := {"character": 0, "mode": 0, "area": 0, "map": Options.DESERT, "ultimates": {}, "level": 1,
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
		status.text = "Refused: %s cannot start (%s). Choose another map." % [Options.map_label(fixture.map), entry.get("reason", "")]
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
		status.text = "Refused: the arena refused %s (%s)." % [Options.map_label(fixture.map), arena.get("entry_refusal")]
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
	status.text = "Fresh seeded fixture (%s, %s). Normal spawning and Godmode are OFF." \
		% [Options.map_label(fixture.map), Options.mode_label(int(fixture.mode))]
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
		status.text = "Refused: " + problem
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
		status.text = "Busy: wait for the clock jump, or Reset."
		return
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return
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
		status.text = "Clock jump requires active play (close the modal) and a finite duration."
		return
	var remaining := clampf(seconds, 0.0, Options.MAX_START_CLOCK)
	if not _clock_stop_reason().is_empty():
		clock_left = remaining
		status.text = "Clock held: %s is running. Defeat or Remove it (Bosses), then Continue clock." % _clock_stop_reason()
		return
	jumping = true
	var token := generation
	var completed := 0.0
	var stopped := ""
	get_tree().paused = true
	while remaining > 0.00001:
		var frame_start := Time.get_ticks_usec()
		for step in range(MAX_STEPS_PER_FRAME):
			stopped = _clock_stop_reason()
			if not stopped.is_empty():
				break
			var delta := minf(CLOCK_STEP, remaining)
			arena.advance_frame(delta)
			remaining -= delta
			completed += delta
			if remaining <= 0.00001 or Time.get_ticks_usec() - frame_start > FRAME_BUDGET_USEC:
				break
		if not stopped.is_empty():
			break
		status.text = "Clock only: advanced %.1fs; physics is frozen." % completed
		await get_tree().process_frame
		if not is_inside_tree() or token != generation:
			return
	jumping = false
	clock_left = maxf(0.0, remaining) if not stopped.is_empty() else 0.0
	# Deferred modal opening may still be queued. Its flow flag is already
	# changed, so do not unpause the frame preceding that opening.
	get_tree().paused = int(arena.get("flow_state")) != 0
	if stopped.is_empty():
		status.text = "Clock jump finished: +%.1fs (no physics simulation)." % completed
	else:
		status.text = "Clock stopped after +%.1fs at %s (a mandatory event). Resolve it, then Continue clock (%.0fs left)." \
			% [completed, stopped, clock_left]


func continue_clock() -> void:
	if clock_left <= 0.0:
		status.text = "Nothing to continue: no clock jump was stopped."
		return
	jump_clock(clock_left)


func _clock_stop_reason() -> String:
	var flow := int(arena.get("flow_state"))
	if flow != 0:
		return "a modal, travel or the result (flow %d)" % flow
	if int(arena.get("bosses").get("phase")) != 0:
		return "a boss warning or fight"
	return ""


func jump_to_timed_event(death_march_only: bool) -> void:
	if jumping or not is_instance_valid(arena) or arena.get("debug_hooks") == null:
		return
	var target: Dictionary = arena.get("debug_hooks").call("next_timed_event", death_march_only)
	if target.has("error"):
		status.text = "Refused: " + String(target.error)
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
	banner.text = "DEBUG RUN | %s %s | No damage: %s | No expiry: %s" % [Options.map_label(fixture.map),
		Options.mode_label(int(fixture.mode)), str(hooks.get("no_new_damage")).to_upper(), str(hooks.get("no_fatal_expiry")).to_upper()]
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
	toggle.text = "Tools"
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
	_button(nav, "Reset fixture", _apply_fixture)
	_button(nav, "Title", exit_fixture)
	_button(nav, "Pause", _command.bind(&"pause", null))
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
	_build_fixture_tab(_tab(tabs, "Fixture"))
	_build_combat_tab(_tab(tabs, "Combat"))
	_build_boss_tab(_tab(tabs, "Bosses"))
	_build_hero_tab(_tab(tabs, "Hero"))
	_build_world_tab(_tab(tabs, "World"))
	_build_necropolis_tab(_tab(tabs, "Necropolis"))
	var details := _tab(tabs, "Inspect")
	_label(details, "Live model snapshots (5 Hz): \"live\" first (enemies/cap, reservations, summons, spacing, timeline, Ultimate, abilities). No values here are editable.")
	inspector = TextEdit.new()
	inspector.editable = false
	inspector.custom_minimum_size = Vector2(0, 850)
	inspector.add_theme_font_size_override("font_size", 12)
	details.add_child(inspector)


func _build_fixture_tab(setup: VBoxContainer) -> void:
	_label(setup, "Pick fields, then Reset fixture. A combination this map or mode cannot host is refused, and the status line says which map, mode or area to choose. Locked worlds and Ultimates work here (the run is tainted, nothing is saved). Seeds 0 = random. Every Reset starts with Godmode/spawning OFF.")
	var map_labels: Array[String] = []
	var map_ids: Array = []
	for entry in Options.MAPS:
		map_labels.append(String(entry.label))
		map_ids.append(entry.id)
	_choice(setup, "map", map_labels, map_ids)
	fields.map.select(maxi(0, map_ids.find(fixture.map)))
	var mode_labels: Array[String] = []
	var mode_ids: Array = []
	for entry in Options.MODES:
		mode_labels.append(String(entry.label))
		mode_ids.append(entry.id)
	_choice(setup, "mode", mode_labels, mode_ids)
	var area_labels: Array[String] = []
	var area_ids: Array = []
	for entry in Options.AREAS:
		area_labels.append(String(entry.label))
		area_ids.append(entry.id)
	_choice(setup, "area", area_labels, area_ids)
	# Use the same data and stable IDs as CharacterSelect. A fourth character
	# only needs its definition/catalog entry, not another hard-coded UI list.
	var character_labels: Array[String] = []
	var character_ids := CharacterCatalog.get_menu_order()
	for id in character_ids:
		character_labels.append(CharacterCatalog.get_definition(id).get_card_title().replace("\n", " / "))
	_choice(setup, "character", character_labels, character_ids)
	fields.character.select(maxi(0, character_ids.find(int(fixture.character))))
	fields.character.item_selected.connect(_on_character_selected)
	_choice(setup, "ultimate", ["No Ultimate"], [&""])
	_refresh_ultimate_choices()
	for key in ["upgrade", "loot", "spawn", "boss", "oasis", "area_seed"]:
		_number(setup, key, key + " seed", 0, 2147483647, fixture[key])
	_number(setup, "start", "Start clock (s; stops at mandatory events)", 0, Options.MAX_START_CLOCK, 0)
	_number(setup, "level", "Start level (real level-up choices)", 1, Options.MAX_START_LEVEL, 1)
	_label(setup, "Time controls: slow motion changes simulation speed. Clock jumps freeze physics and advance only live clocks (up to 20 s per frame). They STOP at mandatory events: a boss warning/fight, a level-up or other modal, travel or the result. Resolve it, then Continue clock.")
	var speed := HSlider.new()
	speed.min_value = 0.1
	speed.max_value = 1.0
	speed.step = 0.1
	speed.value = 1.0
	speed.value_changed.connect(_set_speed)
	setup.add_child(speed)
	_button(setup, "Clock +10 s", jump_clock.bind(10.0))
	_button(setup, "Clock +60 s", jump_clock.bind(60.0))
	_button(setup, "Clock +300 s", jump_clock.bind(300.0))
	_button(setup, "Continue clock (after a stop)", continue_clock)


func _build_combat_tab(combat: VBoxContainer) -> void:
	_check(combat, "no_damage", "Godmode: no new damage", &"no_damage")
	_check(combat, "no_expiry", "Godmode: no fatal infection", &"no_expiry")
	_check(combat, "spawns", "Normal enemy spawning", &"spawns")
	_number(combat, "spawn_rate", "Spawn rate x (0.25-3)", 0.25, 3.0, 1.0, 0.25)
	_button(combat, "Set spawn rate", _number_command.bind(&"spawn_rate", "spawn_rate"))
	_number(combat, "enemy_cap", "Live enemy limit (1-240)", 1, 240, 240)
	_button(combat, "Set enemy limit", _number_command.bind(&"enemy_cap", "enemy_cap"))
	_number(combat, "count", "Enemy count (1-12)", 1, 12, 1)
	# Populate only after the actual arena exists, so menu and command can
	# consult the SAME configured BossDefinition, including legacy assets.
	_choice(combat, "enemy", ["Loading enemy definitions..."], [""])
	_button(combat, "Spawn off-screen", _spawn_offscreen)
	_button(combat, "Spawn at next floor click", _arm_spawn)
	_label(combat, "Necromancer / Demi-mutated Reaper arrive through the Necropolis controllers (raises, room, caps); on the Desert only their body exists. Specialists (carrion_vulture.tres, burrowing_scorpion.tres): Inspect > specialists.")
	_button(combat, "Specialists: attack at next legal moment", _command.bind(&"specialist_attack", null))
	_button(combat, "Clear ordinary enemies (no kills; refused during boss/scripted waves)", _command.bind(&"clear_enemies", null))
	_number(combat, "stage", "Boss stage", 1, 100, 1)
	_button(combat, "Start boss event", _number_command.bind(&"boss", "stage"))
	_button(combat, "Relocate boss", _command.bind(&"relocate_boss", null))
	_button(combat, "Defeat boss", _command.bind(&"defeat_boss", null))
	_number(combat, "xp", "Grant XP", 1, 100000, 20)
	_button(combat, "Grant XP (normal offers)", _number_command.bind(&"xp", "xp"))
	_button(combat, "Gain next level", _command.bind(&"level", null))
	_choice(combat, "upgrade_id", ["Ready after reset"], [""])
	_button(combat, "Apply selected upgrade rank", _upgrade)


func _build_boss_tab(box: VBoxContainer) -> void:
	_label(box, "Real bosses of their own world (and modes). Another map's boss is refused; the status line names the map and mode to choose before Reset.")
	var labels: Array[String] = []
	var ids: Array = []
	for entry in Options.BOSSES:
		labels.append(String(entry.label))
		ids.append(entry.id)
	_choice(box, "boss_id", labels, ids)
	_button(box, "Start selected boss", _boss_select)
	_button(box, "Boss to 45% (phase 2 / enrage on its next step)", _command.bind(&"boss_health", 0.45))
	_button(box, "Boss to 10%", _command.bind(&"boss_health", 0.1))
	_button(box, "Relocate boss", _command.bind(&"relocate_boss", null))
	_button(box, "Defeat boss (real kill, real reward)", _command.bind(&"defeat_boss", null))
	_button(box, "Remove boss (lost, no reward)", _command.bind(&"boss_remove", null))
	_button(box, "Clear ordinary enemies", _command.bind(&"clear_enemies", null))


func _build_hero_tab(box: VBoxContainer) -> void:
	_label(box, "Equip the Ultimate per character in Fixture, then Reset. These buttons use the run's real Ultimate controller; the live line shows its charge.")
	_button(box, "Charge Ultimate (fill to ready)", _command.bind(&"ultimate_charge", null))
	_button(box, "Trigger Ultimate (real activation gate)", _command.bind(&"ultimate_trigger", null))
	_button(box, "Reset Ultimate (end effect, empty charge)", _command.bind(&"ultimate_reset", null))
	_button(box, "Refresh abilities (dash and attack cooldowns)", _command.bind(&"skills_refresh", null))
	_number(box, "level_to", "Raise to level (real choices)", 1, Options.MAX_START_LEVEL, 5)
	_button(box, "Raise level", _number_command.bind(&"level_to", "level_to"))
	_label(box, "Upgrades and ranks: Combat > Apply selected upgrade rank. Inspect > live > skills lists ability state.")


func _build_world_tab(world: VBoxContainer) -> void:
	_label(world, "Desert Dunes content. Dune Sight reveals real discoveries. Probes remain visual-only developer samples.")
	_number(world, "insight", "Insight stage (0-3)", 0, 3, 0)
	_button(world, "Set Insight stage", _number_command.bind(&"insight", "insight"))
	_button(world, "Show / relocate Insight visibility probes", _command.bind(&"insight_probes", null))
	_button(world, "Visit memory cache (Insight 2)", _command.bind(&"insight_visit", &"memory_cache"))
	_button(world, "Visit echo shrine (Insight 3)", _command.bind(&"insight_visit", &"echo_shrine"))
	# The optional Thirsting Saint, through production paths only
	# (real site, real Summon/Leave modal, real BossDirector event and kill).
	_label(world, "Thirsting Saint (optional Insight boss, surface, Insight 3):")
	_button(world, "Visit mirrored oasis (opens the real Summon/Leave)", _command.bind(&"insight_visit", &"thirsting_saint"))
	_button(world, "Summon Saint (visit + real Summon click)", _command.bind(&"saint_summon", null))
	_button(world, "Saint: next legal attack = Mirror Lunge", _command.bind(&"saint_attack", &"saint_lunge"))
	_button(world, "Saint: next legal attack = Weeping Pools", _command.bind(&"saint_attack", &"saint_pools"))
	_button(world, "Defeat current boss (real kill, real reward)", _command.bind(&"defeat_boss", null))
	_button(world, "Lose Saint without a kill (no-reward test)", _command.bind(&"saint_despawn", null))
	_button(world, "Reset encounter (fresh seeded fixture run)", _apply_fixture)
	# The Abandoned Caravan (internal id forgotten_shelter; surface, no Insight
	# needed), production paths only: the route itself is played for real.
	_label(world, "Abandoned Caravan (surface, once per run; identity decides the route):")
	_button(world, "Reveal caravan now (real placement and blockers)", _command.bind(&"shelter_reveal", null))
	_button(world, "Visit caravan (opens the real card)", _command.bind(&"shelter_visit", null))
	_label(world, "Runner ring (Desert Endless; needs Normal enemy spawning ON):")
	_button(world, "Start Runner ring now (skips the roll only)", _command.bind(&"ring_start", null))
	_label(world, "Timed Survival (Survive 5/15 Min): steps the real clock to the next pending timeline entry.")
	_button(world, "Clock to next timed event", jump_to_timed_event.bind(false))
	_number(world, "cures", "Carried cures", 0, 1, 0)
	_button(world, "Set carried cures", _number_command.bind(&"cures", "cures"))
	for source in [&"normal", &"boss", &"rescue"]:
		_button(world, "Drop " + String(source) + " cure", _command.bind(&"drop", source))
	_button(world, "Simulate infection hit", _command.bind(&"infect", null))
	_button(world, "Clear infection (real cure)", _command.bind(&"heal", null))
	_button(world, "Clear current hit immunity", _command.bind(&"immunity", null))
	_number(world, "episode", "Completed infection episodes", 0, 10000, 0)
	_button(world, "Set episode counter", _number_command.bind(&"episode", "episode"))
	_number(world, "remaining", "Infection seconds remaining", 0.05, 30, 5, 0.05)
	_button(world, "Set infection countdown", _number_command.bind(&"remaining", "remaining"))
	_button(world, "Spawn oasis", _command.bind(&"oasis", null))
	_button(world, "Visit oasis / open real rewards", _command.bind(&"oasis_reward", null))
	# The oasis pool's six blessings (shared slot rules; see debug_hooks).
	var blessing_buttons := ["Flowing Sands blessing", "Sun's Fury blessing", "Desert Hunter blessing",
		"Steady Pulse blessing", "Oasis Ward blessing", "Buried Talisman blessing"]
	for index in range(blessing_buttons.size()):
		_button(world, blessing_buttons[index], _command.bind(&"blessing", index))
	_button(world, "Defeat current challenge wave", _command.bind(&"challenge_wave", null))
	for entry in [["Discover quicksand", &"discover"], ["Open portal", &"open"], ["Travel now (skip cooldown)", &"travel"], ["Fail next area load", &"fail_load"]]:
		_button(world, entry[0], _command.bind(entry[1], null))


func _build_necropolis_tab(box: VBoxContainer) -> void:
	_label(box, "Necropolis (sites, tombs and horde: Endless only). Shortcuts skip time gates only (rolls, the 45 s spacing gap, boss relief/look-ahead). ONE site owns the spacing at a time: use it or let it expire before revealing another.")
	for entry in Options.SITES:
		var site_id: StringName = entry.id
		_button(box, "%s: reveal on the west loop" % entry.label, _command.bind(&"site_reveal", {"site": site_id, "side": -1}))
		_button(box, "%s: reveal on the east loop" % entry.label, _command.bind(&"site_reveal", {"site": site_id, "side": 1}))
		_button(box, "%s: use it (walks there)" % entry.label, _command.bind(&"site_use", site_id))
	_button(box, "Catacombs: finish the trial (real clear and return)", _command.bind(&"catacombs_finish", null))
	_label(box, "Procession horde (starts its real warning now):")
	_button(box, "Horde from above", _command.bind(&"horde", -1))
	_button(box, "Horde from below", _command.bind(&"horde", 1))
	_label(box, "Forgotten King quest (Insight raised to 1 if needed):")
	_button(box, "Reveal royal tomb: west loop", _command.bind(&"king_reveal", 0))
	_button(box, "Reveal royal tomb: east loop", _command.bind(&"king_reveal", 1))
	_button(box, "Reveal royal tomb: central yard", _command.bind(&"king_reveal", 2))
	_button(box, "Reveal next royal site (tomb or King's seal)", _command.bind(&"king_reveal", -1))
	_button(box, "Use revealed tomb / awaken at the seal", _command.bind(&"king_use", null))
	_button(box, "Quick King fight (all tombs, seal, awaken)", _command.bind(&"king_fight", null))
	_label(box, "Death March (Necropolis Survive 5/15 Min timelines):")
	_button(box, "Clock to next Death March", jump_to_timed_event.bind(true))


func _tab(tabs: TabContainer, title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	return box


func _button(box: Container, title: String, action: Callable) -> void:
	# Column buttons wrap long labels to the panel width. In a row (the nav
	# HBox) a wrapping button reports no natural width and the row squeezes it
	# into a thin, tall strip, so row buttons keep one line, share the row
	# evenly from their natural minimum and stay at a fixed readable height.
	var button := Button.new()
	button.text = title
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


func _label(box: Container, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 13)
	box.add_child(label)


func _number(box: Container, key: String, title: String, minimum: float, maximum: float, initial: float, step: float = 1.0) -> void:
	_label(box, title)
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
	check.text = title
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
		status.text = "No ordinary enemy definition is available."
		return
	arm_cursor = true
	panel.hide()
	get_viewport().gui_release_focus()
	status.text = "Click the floor to place enemies. Tools reopens the panel."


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
		option.add_item("No ordinary enemies available")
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
		option.add_item("%s [%s]" % [definition.display_name, upgrades.call("check_rank_up", definition.id)])
		option.set_item_metadata(option.item_count - 1, definition.id)
