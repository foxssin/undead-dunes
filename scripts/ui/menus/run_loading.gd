extends Control

# ---------------------------------------------------------------------------
# RunLoading: the ONE run-entry loading phase (Character Select Play -> here
# -> Arena). It runs the bounded, presentation-only RenderWarmup
# (scripts/presentation/render_warmup.gd, docs/ARCHITECTURE.md "Run entry and render preparation") and then
# changes to the arena exactly once.
#
#   - Already prepared for this renderer configuration (Restart reloads the
#     arena directly; a later Play from the Title lands here): REUSED, no
#     staging, straight on to the arena.
#   - Headless / dummy renderer: UNSUPPORTED, straight on to the arena.
#   - Otherwise: the starting world's loading line ("Preparing the dunes...",
#     "Preparing the necropolis...", EN/DE/PL) while the staging runs,
#     then the arena. Timed out or failed preparation still continues to the
#     arena (only the cache stays unprepared); the cost is reported, not hidden.
#   - Back / Escape / controller B while preparing: CANCELLED, staging freed,
#     cache untouched, back to Character Select. No run was created.
# This scene owns no run state: RunSession choices were already made and
# validated by Character Select; the Arena re-validates them at entry.
# ---------------------------------------------------------------------------

const RenderWarmup := preload("res://scripts/presentation/render_warmup.gd")
const ARENA_PATH := "res://scenes/run/arena.tscn"
const SELECT_PATH := "res://scenes/ui/menus/character_select.tscn"

var warmup: RenderWarmup = null
var outcome: Dictionary = {}
var leaving := false
var status_label: Label
var prompt_bar: PromptBar
var feedback: Control
# Diagnostics (tests; never read by gameplay).
var arena_requests: int = 0
var cancel_requests: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_feedback()
	warmup = RenderWarmup.new()
	warmup.name = "RenderWarmup"
	add_child(warmup)
	warmup.finished.connect(_on_warmup_finished)
	warmup.start(get_tree().root)
	# Feedback only while real preparation runs (never for REUSED/UNSUPPORTED).
	feedback.visible = warmup.is_running()


func _build_feedback() -> void:
	var background := ColorRect.new()
	background.color = Color(0.06, 0.045, 0.03)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 18)
	center.add_child(column)
	feedback = column
	status_label = Label.new()
	status_label.name = "Status"
	status_label.text = loading_message()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.add_theme_font_size_override("font_size", 26)
	status_label.add_theme_color_override("font_color", Color(0.95, 0.88, 0.74))
	column.add_child(status_label)
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_BACK, LocText.mark("Back")]])
	column.add_child(prompt_bar)


func loading_message() -> String:
	# The confirmed starting world's own loading line (MapDefinition
	# loading_message, an English source message translated by the Label);
	# the Desert default otherwise.
	var catalog: ProgressionCatalog = GameProgress.get_catalog()
	var map: MapDefinition = catalog.get_starting_map(RunSession.selected_map_id) if catalog != null else null
	if map != null and not map.loading_message.is_empty():
		return map.loading_message
	return LocText.mark("Preparing the dunes...")


func _unhandled_input(event: InputEvent) -> void:
	if leaving or warmup == null or not warmup.is_running() or event.is_echo():
		return
	if event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		cancel_to_selection()


func cancel_to_selection() -> bool:
	# Interrupt the preparation and return to Character Select (no run made).
	if leaving or warmup == null or not warmup.is_running():
		return false
	leaving = true
	cancel_requests += 1
	warmup.cancel()
	GameAudio.play_sfx(&"ui_back")
	if get_tree().change_scene_to_file(SELECT_PATH) != OK:
		push_error("RunLoading: could not return to the character selection.")
		leaving = false
		return false
	return true


func _on_warmup_finished(result: Dictionary) -> void:
	outcome = result
	if leaving:
		return
	_enter_arena()


func _enter_arena() -> void:
	leaving = true
	arena_requests += 1
	var error := get_tree().change_scene_to_file(ARENA_PATH)
	if error != OK:
		push_error("RunLoading: could not start the run. Error: %s" % error)
		get_tree().change_scene_to_file(SELECT_PATH)
