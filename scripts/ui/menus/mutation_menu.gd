extends "res://scripts/ui/menus/oasis_reward_menu.gd"

# Reuse the proven paused-card input contract (release held fire/accept,
# 350 ms arming delay, one submission, keyboard/controller focus and UI
# sounds). Only the layout differs: up to FOUR choices (up to three offered
# mutations of the pool plus the decline card: "Remain Human" while Human,
# "No further mutation" once mutated), all visible and focusable, with no
# Escape shortcut and no reroll. A shorter offer simply hides the unused
# cards. MutationController validates the per-offer token and stable ID and
# owns every gameplay effect.
# Heading/info are source messages or LocText descriptors set by the
# controller before present() and rendered by the base class; the option
# rows from MutationState are rendered in the current language (a language
# change re-renders the SAME frozen choices, never a reroll).
#
# READABLE CARDS (upgrade readability patch): the shared ChoiceModalLayout
# with its original gold heading. Every benefit row is green with its "+" sign
# and every downside row is orange-red with its "-" sign or wording, at the
# SAME size, so a disadvantage is never smaller or hidden. The card column
# scrolls (bounded) at small windows and follows the focused card, so the
# fourth card never falls off the screen. The decline card shows only its real
# consequences (no gains, badge or rank).
const MAX_CARDS := MutationState.OFFER_SIZE + 1


func _build() -> void:
	heading_source = LocText.mark("ADAPT OR REMAIN HUMAN")
	info_source = LocText.mark("Mutations last until the run ends. Cures do not remove them.")
	_build_readable(MAX_CARDS, INFO_COLOR)


func update_options(options: Array) -> void:
	# Fresh live preview values for the SAME frozen offer (MutationController.
	# refresh_previews): the card slots, kinds and token stay; never a
	# present(), never re-arms, never counts as a new presentation.
	if not visible or options.size() != shown_options.size():
		return
	for index in range(options.size()):
		if StringName((options[index] as Dictionary).get("kind", &"")) \
				!= StringName((shown_options[index] as Dictionary).get("kind", &"")):
			return
	shown_options = options.duplicate()
	refresh_texts()


func _definition_artwork(option: Dictionary) -> Texture2D:
	var definition := MutationState.get_definition(StringName(option.get("kind", &"")))
	return definition.artwork if definition != null else null
