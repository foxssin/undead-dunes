extends "res://scripts/ui/menus/oasis_reward_menu.gd"

# Reuse the proven paused-card input contract (release held fire/accept,
# arming delay, one submission, keyboard/controller focus and UI sounds).
# Only the layout differs: FOUR choices (the three mutations plus Remain
# Human, all visible and focusable) instead of three, with no Escape
# shortcut. MutationController validates the stable ID and owns every
# gameplay effect.
# Heading/info are source messages rendered by the base class, and the
# option rows from MutationState are rendered in the current language (a
# language change re-renders the same four choices).
#
# READABLE CARDS (upgrade readability patch): the shared ChoiceModalLayout
# with its original gold heading. Every benefit row is green with its "+" sign
# and every downside row is orange-red with its "-" sign or wording, at the
# SAME size, so a disadvantage is never smaller or hidden. The card column
# scrolls (bounded) at small windows and follows the focused card, so the
# fourth card never falls off the screen. Remain Human shows only its real
# consequences (no gains, badge or rank).
func _build() -> void:
	heading_source = LocText.mark("ADAPT OR REMAIN HUMAN")
	info_source = LocText.mark("You survived the infection. Choose once for this run.\nCures heal infection, but do not remove a mutation.")
	_build_readable(4, INFO_COLOR)


func _definition_artwork(option: Dictionary) -> Texture2D:
	var definition := MutationState.get_definition(StringName(option.get("kind", &"")))
	return definition.artwork if definition != null else null
