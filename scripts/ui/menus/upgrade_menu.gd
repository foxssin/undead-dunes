extends Control

# The run owns pause and rank changes (LevelUpController). This modal only
# displays choices and emits one ID, avoiding separate gameplay state inside
# the UI.
#
# RANDOM CARDS WITH STABLE IDS
# The controller passes up to three upgrade IDs it drew and STORED for this
# level-up (one choice per character level gained; several queued
# level-ups are presented one after another while the run stays paused).
# This menu never draws cards itself, so a redraw (present()
# again after a rejected click, a window resize, focus moving between
# cards) shows exactly the same offer. A click emits the card's stable
# upgrade ID, never its position; the controller validates that ID again
# against the stored offer, the rank cap and the prerequisites.
# With fewer than three eligible upgrades the unused card slots are hidden
# (never focusable), so there is no dead focus target.
#
# READABLE CARDS (upgrade readability patch)
# The layout is the shared ChoiceModalLayout (compact header: LEVEL UP, the
# "Level N / choose 1 upgrade" context, a PAUSED badge and the Skills N/5 or
# MAX LEVEL status; three compact stacked ChoiceCards; the live PromptBar
# footer whose middle RerollSlot holds the reroll button). Card content comes from
# UpgradePresentation.describe(), which reads the real UpgradeState stats
# (before vs stats_after) and never calculates balance itself. card_views
# keeps the last rendered views as the structured test seam.
# The secondary info line keeps the pending-choice count, the "build full"
# rule and the owned build (MilestoneLabel semantics of the old menu).
#
# ARTWORK
# Each card's left frame shows an optional texture looked up by the STABLE
# upgrade id: `artwork` (a ChoiceArtwork table, Inspector-assignable on this
# node; defaults to data/ui/choice_artwork.tres) first, then
# UpgradeDefinition.artwork. Without either, the frame stays EMPTY.
#
# LANGUAGE, HELD INPUT, RESIZE AND FOCUS
#   - Card text is rendered from the stored IDs and the live UpgradeState in
#     the CURRENT language; a language change re-renders the same offer
#     (_render) without touching the arming state or rerolling anything.
#   - A window resize only re-sizes the layout (fonts, artwork, the bounded
#     card scroll area); it never re-presents, re-arms or chooses.
#   - A confirm/attack button still HELD when the modal opens must be
#     released once before any card can be chosen (same rule as the oasis,
#     mutation and Insight modals), in addition to the arming delay.
#   - Disabled cards cannot take focus; Up/Down wrap between enabled cards.
#
# REROLL BUTTON AND VERSIONED CALLBACKS (level-up rerolls patch)
# present() receives offer + offer_version + reroll status from the
# LevelUpController in one call. Each card's `pressed` and the reroll
# button's `pressed` are (re)connected to callbacks BOUND to that version
# (_choose.bind(slot, version), _request_reroll.bind(version)); a callback of
# an older version is refused here (rejected_stale) and the controller checks
# the version again, so an old card or reroll callback can never act on a
# newer offer, even if that offer kept the same ID. The menu never draws.
#   - RerollButton ("Reroll (3)") is a real focusable Button in the footer's
#     middle RerollSlot. Enabled only when the controller says a reroll is
#     available; otherwise visibly disabled, unfocusable, and the info line
#     explains why (no free rerolls left / no other upgrade can be offered).
#   - Focus chain (MenuFocus.link_vertical): enabled cards, then the reroll
#     button when enabled, wrapping; left/right stay put; disabled or hidden
#     controls are skipped, so nothing behind the modal can take focus.
#   - A reroll request uses the SAME guards as a card: armed (delay + held
#     input released), one submission (every control locks until the
#     controller re-presents). The controller re-presents after success AND
#     rejection, which re-arms the new identity. Focus stays on the reroll
#     button while it remains enabled, otherwise it moves to the first card.
#   - Confirm/Navigate prompts stay the footer's live glyphs (PromptBar);
#     the button text never contains a bracketed button name.
signal upgrade_chosen(upgrade_id: StringName, offer_version: int)
signal reroll_requested(offer_version: int)

# Input arriving within this many milliseconds of the menu appearing is
# ignored. Space is both the dash key and the UI accept key, and the mouse
# button may still be held from shooting, so a choice must be deliberate.
const ARMING_DELAY_MSEC := 250
# Stable card node names (kept from the old scene for tools and tests).
const CARD_NAMES: PackedStringArray = ["ChoiceButton1", "ChoiceButton2", "ChoiceButton3"]

# Optional artwork overrides by stable upgrade id (see ARTWORK).
@export var artwork: ChoiceArtwork

var layout: ChoiceModalLayout
# The secondary header line (pending choices, build rule, owned build).
var milestone_label: Label
var choices: Array[Button] = []
var selection_submitted := false
# The IDs currently shown, in card order. Index i belongs to choices[i].
var offer_ids: Array[StringName] = []
# The last rendered UpgradePresentation views, index i = choices[i].
var card_views: Array[Dictionary] = []
# How often present() ran (validation checks that redraws do not reroll).
var present_count: int = 0
# How often the cards were rendered (present, language, rejected redraw).
var render_count: int = 0
# Diagnostics: choices refused because the menu was not armed yet.
var rejected_unarmed: int = 0
var _armed_after_msec: int = 0
var _waiting_for_release := false
# The arguments of the last present(), kept for language re-rendering.
var _player: Node = null
var _reached_level: int = 1
var _choices_waiting: int = 0
var prompt_bar: PromptBar
# See REROLL BUTTON AND VERSIONED CALLBACKS.
var reroll_button: Button
# The offer identity currently shown (-1 = none yet).
var offer_version: int = -1
# The controller's reroll status for offer_version ({} = unavailable).
var reroll_status: Dictionary = {}
# The frozen provenance context of the shown choice ({} = ordinary).
var source_context: Dictionary = {}
# Diagnostics: callbacks of an older offer version that were refused, and
# reroll requests this menu actually emitted.
var rejected_stale: int = 0
var reroll_requests: int = 0
# The version the current callbacks are bound to, and those callbacks.
var _bound_version: int = -2
var _card_callbacks: Array[Callable] = []
var _reroll_callback: Callable = Callable()
# Focus the reroll button again after the controller re-presents.
var _refocus_reroll := false


func _ready() -> void:
	layout = ChoiceModalLayout.build(self, CARD_NAMES, ChoiceModalLayout.GOLD)
	milestone_label = layout.info_label
	for index in range(layout.cards.size()):
		choices.append(layout.cards[index])
		_card_callbacks.append(Callable())
	reroll_button = layout.create_reroll_button()
	reroll_button.disabled = true
	MenuFocus.sync_disabled([reroll_button])
	_bind_callbacks(offer_version)
	layout.set_prompts([[GameInput.PROMPT_NAVIGATE, LocText.mark("Choose")]],
		[[GameInput.PROMPT_CONFIRM, LocText.mark("Confirm")]])
	prompt_bar = layout.prompt_bar
	if artwork == null:
		artwork = ChoiceArtwork.load_default()
	GameLocale.locale_changed.connect(_on_locale_changed)
	get_viewport().size_changed.connect(_on_viewport_resized)
	# Hover/arrow-key blips only. present() redraws the cards and calls
	# grab_focus() programmatically, which GameAudio deliberately ignores,
	# so re-presenting after a burst of level-ups makes no extra noise.
	# The unlock jingle and the accepted-choice sound are played by
	# LevelUpController, which owns pausing and validates the choice.
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	var viewport := get_viewport()
	if viewport != null and viewport.size_changed.is_connected(_on_viewport_resized):
		viewport.size_changed.disconnect(_on_viewport_resized)


func _process(_delta: float) -> void:
	# Always-processing (scene setting): release detection while paused.
	if _waiting_for_release and not GameInput.is_confirm_or_attack_held():
		_waiting_for_release = false


func present(player: Node, offers: Array[StringName], reached_level: int, choices_waiting: int = 0,
		version: int = -1, reroll: Dictionary = {}, source: Dictionary = {}) -> void:
	# source: the controller's frozen provenance context of this choice
	# (LevelUpController CHOICE PROVENANCE); presentation only. It explains a
	# qualifying chest choice and renders the Insight card's separate rank;
	# the controller validates every submission again.
	# Rebuild the card texts every time: the previous choice may have raised
	# a rank. This root uses Process Mode Always, so buttons and keyboard
	# navigation work while gameplay below the modal is paused.
	# reached_level: the character level this choice belongs to.
	# choices_waiting: further level-ups queued after this one.
	# version / reroll: the controller's offer identity and reroll status
	# (see REROLL BUTTON AND VERSIONED CALLBACKS). version -1 (a direct view
	# fixture) keeps the shown identity; a missing status shows the reroll
	# button disabled (fail closed).
	var keep_reroll_focus := _refocus_reroll or (reroll_button != null and reroll_button.has_focus())
	_refocus_reroll = false
	selection_submitted = false
	offer_ids = offers.duplicate()
	present_count += 1
	_player = player
	_reached_level = reached_level
	_choices_waiting = choices_waiting
	if version >= 0:
		offer_version = version
	reroll_status = reroll.duplicate()
	source_context = source.duplicate()
	_bind_callbacks(offer_version)
	var first_available := _render()
	show()
	layout.update_responsive()
	# Focus links need visible controls (hidden ones are skipped).
	MenuFocus.link_vertical(_focus_chain())
	_armed_after_msec = Time.get_ticks_msec() + ARMING_DELAY_MSEC
	_waiting_for_release = GameInput.is_confirm_or_attack_held()
	if keep_reroll_focus and MenuFocus.can_focus(reroll_button):
		reroll_button.grab_focus()
	elif first_available != null:
		first_available.grab_focus()


func _focus_chain() -> Array:
	# Enabled cards, then the reroll button (MenuFocus skips disabled ones).
	var chain: Array = []
	chain.append_array(choices)
	chain.append(reroll_button)
	return chain


func _bind_callbacks(version: int) -> void:
	# See REROLL BUTTON AND VERSIONED CALLBACKS: every input callback carries
	# the offer version it was created for.
	if version == _bound_version:
		return
	_bound_version = version
	for index in range(choices.size()):
		var card := choices[index]
		var old: Callable = _card_callbacks[index]
		if old.is_valid() and card.pressed.is_connected(old):
			card.pressed.disconnect(old)
		var bound := _choose.bind(index, version)
		_card_callbacks[index] = bound
		card.pressed.connect(bound)
	if _reroll_callback.is_valid() and reroll_button.pressed.is_connected(_reroll_callback):
		reroll_button.pressed.disconnect(_reroll_callback)
	_reroll_callback = _request_reroll.bind(version)
	reroll_button.pressed.connect(_reroll_callback)


func get_card_callback(slot: int) -> Callable:
	# The callback currently connected to a card's pressed (test seam).
	return _card_callbacks[slot] if slot >= 0 and slot < _card_callbacks.size() else Callable()


func get_reroll_callback() -> Callable:
	return _reroll_callback


func is_reroll_available() -> bool:
	return bool(reroll_status.get("available", false)) and int(reroll_status.get("version", -1)) == offer_version


func get_reroll_text() -> String:
	return reroll_button.text if reroll_button != null else ""


func is_armed() -> bool:
	return Time.get_ticks_msec() >= _armed_after_msec and not _waiting_for_release


func get_panel() -> Control:
	return layout.get_panel()


func get_header_text() -> String:
	# Everything the header shows (heading, context, badge, status, info).
	var lines := PackedStringArray()
	for label: Label in [layout.heading, layout.context_label, layout.paused_badge, layout.status_label, milestone_label]:
		if label.visible and not label.text.is_empty():
			lines.append(label.text)
	return "\n".join(lines)


func get_card_view(slot: int) -> Dictionary:
	return card_views[slot] if slot >= 0 and slot < card_views.size() else {}


func _render() -> Button:
	# Draws the stored offer in the current language. Returns the first
	# enabled card (focus target) or null.
	if _player == null or not is_instance_valid(_player):
		return null
	render_count += 1
	var upgrades: UpgradeState = _player.upgrades
	layout.heading.text = LocText.translate("LEVEL UP")
	layout.context_label.text = LocText.tr_format("Level {level} / choose 1 upgrade", {"level": _reached_level})
	layout.paused_badge.text = LocText.translate("PAUSED")
	# FIVE-SKILL BUILD status (UpgradeState): the slot count, or the exact
	# MAX LEVEL status (the offer then holds the endless Dune Mastery reward).
	var build := upgrades.get_build_status()
	var maximum := int(build.get("max", UpgradeState.MAX_SELECTED_SKILLS))
	if bool(build.get("complete", false)):
		layout.status_label.text = LocText.translate("MAX LEVEL")
	else:
		layout.status_label.text = LocText.tr_format("Skills: {count} / {max}",
			{"count": int(build.get("selected", 0)), "max": maximum})
	var lines := PackedStringArray()
	if _choices_waiting > 0:
		lines.append(LocText.tr_format("Level-up choices still waiting: {count}", {"count": _choices_waiting}))
	if offer_ids.size() < choices.size():
		lines.append(LocText.tr_format("Upgrades left to offer: {count}", {"count": offer_ids.size()}))
	if bool(build.get("full", false)) and not bool(build.get("complete", false)):
		lines.append(LocText.tr_format("Build full: only ranks of your {max} skills can appear.", {"max": maximum}))
	if int(build.get("selected", 0)) > 0:
		lines.append(LocText.tr_format("Your skills: {skills}", {"skills": upgrades.describe_selected_skills()}))
	# (Shared progression: the reward-chest "+1 Insight" hint is retired with the chest
	# Insight source; Insight is a permanent shared node now.)
	var reroll_reason := _render_reroll()
	if not reroll_reason.is_empty():
		lines.append(reroll_reason)
	milestone_label.text = "\n".join(lines)
	milestone_label.visible = not lines.is_empty()
	# No focus target exists until the first enabled offer has been found.
	var first_available: Button = null
	card_views.clear()
	for index in range(choices.size()):
		var card := choices[index] as ChoiceCard
		if index >= offer_ids.size():
			# Fewer eligible upgrades than card slots: hide the spare cards.
			card.disabled = true
			card.hide()
			continue
		var id := offer_ids[index]
		var view := UpgradePresentation.describe(upgrades, id, source_context)
		# A card that somehow became ineligible stays visible but disabled,
		# so the player can see why it cannot be taken.
		var enabled := bool(view.get("enabled", false)) and not selection_submitted
		view["enabled"] = enabled
		card_views.append(view)
		card.show()
		card.disabled = not enabled
		card.set_view(view)
		var definition := upgrades.get_definition(id)
		card.set_artwork(artwork.texture_for(id, definition.artwork if definition != null else null))
		if first_available == null and not card.disabled:
			first_available = card
	var chain := _focus_chain()
	MenuFocus.sync_disabled(chain)
	MenuFocus.link_vertical(chain)
	layout.queue_fit()
	return first_available


func _render_reroll() -> String:
	# The button in the current language; returns the explanatory info line
	# for a disabled button ("" while enabled or without a reason to show).
	var remaining := maxi(0, int(reroll_status.get("remaining", 0)))
	var maximum := int(reroll_status.get("max", remaining))
	var reason := StringName(reroll_status.get("reason", &"inactive"))
	var enabled := is_reroll_available() and not selection_submitted
	# Shared progression: a run without the shared reroll node shows a LOCKED button
	# (never a count) and says where to unlock it; locked / exhausted / no
	# alternative are three different lines.
	if bool(reroll_status.get("locked", false)):
		reroll_button.text = LocText.translate("Reroll (locked)")
		reroll_button.disabled = true
		reroll_button.tooltip_text = LocText.translate("Unlock level-up rerolls in the Shared Skill Tree.")
		return LocText.translate("Rerolls are locked: unlock them in the Shared Skill Tree.")
	reroll_button.text = LocText.tr_format("Reroll ({count})", {"count": remaining})
	reroll_button.disabled = not enabled
	reroll_button.tooltip_text = LocText.tr_format("Replace these cards with a new draw. Free rerolls left this run: {count} / {max}",
		{"count": remaining, "max": maximum})
	if enabled or selection_submitted:
		return ""
	match reason:
		&"exhausted":
			return LocText.translate("No free rerolls left this run.")
		&"no_alternative":
			return LocText.translate("Reroll unavailable: no other upgrade can be offered.")
	return ""


func _on_locale_changed(_locale: String) -> void:
	if not visible:
		return
	var had_focus: Control = get_viewport().gui_get_focus_owner()
	var first_available := _render()
	if (had_focus == null or not had_focus.is_visible_in_tree() or not MenuFocus.can_focus(had_focus)) \
			and first_available != null:
		first_available.grab_focus()


func _on_viewport_resized() -> void:
	# Layout only: same offer, same arming, same focus (see header).
	if layout != null:
		layout.update_responsive()


func _choose(slot: int, version: int = -1) -> void:
	# Connected as _choose.bind(slot, version) (see REROLL BUTTON AND
	# VERSIONED CALLBACKS); a direct call without a version means "the
	# identity on screen" (view fixtures).
	if version >= 0 and version != offer_version:
		rejected_stale += 1
		return
	# Guard double clicks before emitting: listeners execute immediately
	# and may unpause or present the next queued level-up in this call.
	if selection_submitted or slot < 0 or slot >= offer_ids.size() or choices[slot].disabled:
		return
	if not is_armed():
		rejected_unarmed += 1
		return
	_lock()
	upgrade_chosen.emit(offer_ids[slot], offer_version)


func _request_reroll(version: int = -1) -> void:
	# Connected as _request_reroll.bind(version). Same guards as a card.
	if version >= 0 and version != offer_version:
		rejected_stale += 1
		return
	if selection_submitted or reroll_button.disabled or not is_reroll_available() or not visible:
		return
	if not is_armed():
		rejected_unarmed += 1
		return
	_refocus_reroll = reroll_button.has_focus()
	_lock()
	reroll_requests += 1
	# The controller re-presents synchronously (new identity on success, the
	# same one after a refusal), which unlocks and re-arms the menu.
	reroll_requested.emit(offer_version)


func _lock() -> void:
	# One submission per presented identity: every control is disabled until
	# the controller presents again (focus stays where it was until then).
	selection_submitted = true
	for button in choices:
		button.disabled = true
	reroll_button.disabled = true
