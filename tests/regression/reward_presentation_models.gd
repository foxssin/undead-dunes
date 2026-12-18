extends SceneTree

# ---------------------------------------------------------------------------
# REWARD PRESENTATION - PURE MODELS: the bounded queue (order, dedupe, bundle,
# overflow, run epoch, pending reservations, permanent drain), the permanent
# notice builder (world / Ultimate / character, bundled related achievement,
# exact legacy banner fallback, catalog untouched), the chest summary view
# (only ACTUAL outcomes: level/XP, Cure healed/stored n/capacity/full, slot,
# blessing gained/refreshed/replaced/refused, merged remainder hint, boss
# context, Continue label), the unlock view (IN DEVELOPMENT, no play action),
# the timing/cue plan bounds, the artwork binding (null-safe, empty shipped
# table, override order) and catalog coverage of every new source message in
# EN/DE/PL. No scene is created; the models are preloaded scripts without
# autoload identifiers (checked by a source scan).
# All four persistence leases are still taken first (no file may change).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/reward_presentation_models.gd
# Prints "SECTION <name> checks=N" lines and
# "REWARD PRESENTATION MODELS checks=N failures=M sections=K/K"; exits 1 on any
# failure or a section below its minimum ("FAIL: SECTION INCOMPLETE").
# ---------------------------------------------------------------------------

const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
const Model := preload("res://scripts/rewards/reward_presentation_model.gd")
const Notices := preload("res://scripts/rewards/reward_notice_model.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {
	"queue": 44, "notices": 32, "chest": 42, "unlock": 20, "timing": 38, "art": 12, "purity": 10, "strings": 40,
}
const MODEL_SCRIPTS := ["res://scripts/rewards/reward_presentation_queue.gd",
	"res://scripts/rewards/reward_presentation_model.gd", "res://scripts/rewards/reward_notice_model.gd"]
const NEW_SCRIPTS := ["res://scripts/rewards/reward_presentation_queue.gd",
	"res://scripts/rewards/reward_presentation_model.gd", "res://scripts/rewards/reward_notice_model.gd",
	"res://scripts/rewards/reward_reveal_controller.gd", "res://scripts/ui/rewards/reward_reveal_view.gd",
	"res://scripts/ui/rewards/reward_art_slot.gd", "res://scripts/definitions/reward_artwork.gd"]

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node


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


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_queue()
	_test_notices()
	_test_chest()
	_test_unlock()
	_test_timing()
	_test_art()
	_test_purity()
	_test_strings()
	gl.set_locale_now("en")
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.2, true, false, true).timeout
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
	print("REWARD PRESENTATION MODELS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _notice(key: String, kind: StringName = Queue.KIND_WORLD) -> Dictionary:
	return {"key": key, "scope": Queue.SCOPE_PERMANENT, "kind": kind, "name": key}


func _chest(queue: Queue, chest_id: int, payout: int = 1) -> Dictionary:
	return Model.chest_entry(chest_id, queue.epoch, payout)


func _render(value: Variant) -> String:
	return LocText.render(value)


func _keyed(value: Variant, key: String, english: String) -> bool:
	# A stored text field is EXACTLY the stable message key (not an English
	# alias) and en.po gives it the independently expected English text.
	return (value is String or value is StringName) and String(value) == key and LocText.is_key(key) \
		and LocText.source(key) == english


func _card_text(card: Dictionary) -> String:
	var parts := PackedStringArray([_render(card.get("title", ""))])
	for line: Variant in card.get("lines", []):
		parts.append(_render(line))
	return "\n".join(parts)


func _cards_text(cards: Array) -> String:
	var parts := PackedStringArray()
	for card: Variant in cards:
		parts.append(_card_text(card as Dictionary))
	return "\n".join(parts)


# ------------------------------------------------------------------ queue --

func _test_queue() -> void:
	begin("queue")
	var queue := Queue.new(7)
	check(queue.epoch == 7 and queue.is_empty() and not queue.has_ready(), "a new queue is empty, epoch 7")
	check(queue.offer({}) == Queue.OFFER_INVALID, "an empty entry is invalid")
	check(queue.offer({"key": "x", "scope": Queue.SCOPE_RUN, "kind": Queue.KIND_WORLD, "epoch": 7}) == Queue.OFFER_INVALID,
		"a run-scoped unlock is invalid (scope/kind mismatch)")
	check(queue.offer({"key": "y", "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_CHEST}) == Queue.OFFER_INVALID,
		"a permanent chest summary is invalid")
	check(queue.offer({"key": "z", "scope": Queue.SCOPE_PERMANENT, "kind": &"rarity"}) == Queue.OFFER_INVALID,
		"an unknown kind is invalid")
	check(queue.offer({"key": "a".repeat(200), "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_WORLD}) == Queue.OFFER_INVALID,
		"an oversized key is invalid")
	check(queue.offer(_notice("unlock:a")) == Queue.OFFER_ACCEPTED, "a permanent notice is accepted")
	check(queue.offer(_notice("unlock:b", Queue.KIND_ULTIMATE)) == Queue.OFFER_ACCEPTED, "a second notice is accepted")
	check(queue.offer(_notice("unlock:a")) == Queue.OFFER_DUPLICATE, "the same grant key is a duplicate")
	var stale := Model.chest_entry(3, 6, 1)
	check(queue.offer(stale) == Queue.OFFER_STALE, "a chest summary of another epoch is stale")
	var chest := _chest(queue, 3)
	check(String(chest.key) == "chest:7:3:1" and bool(chest.pending), "the reservation key names epoch, chest and payout")
	check(queue.offer(chest) == Queue.OFFER_ACCEPTED, "the chest reservation is accepted")
	check(queue.keys() == PackedStringArray(["chest:7:3:1", "unlock:a", "unlock:b"]),
		"run entries precede waiting permanent notices (deterministic order)")
	check(not queue.has_ready() and queue.current().is_empty(), "a pending reservation is never presented")
	check(not queue.complete("chest:7:9:1", {"outcome": {}}), "completing an unknown key does nothing")
	check(queue.complete("chest:7:3:1", {"outcome": {"levels": 1}}), "the actual outcome completes it")
	check(not queue.complete("chest:7:3:1", {"outcome": {"levels": 9}}), "only the first completion counts")
	check(queue.has_ready() and int((queue.current().outcome as Dictionary).levels) == 1, "the completed summary is ready with ITS outcome")
	var shown := queue.pop_current()
	check(String(shown.key) == "chest:7:3:1" and queue.size() == 2, "the chest summary is shown first")
	check(queue.offer(_chest(queue, 3)) == Queue.OFFER_DUPLICATE, "the same payout key is never shown again")
	check(queue.offer(_chest(queue, 3, 2)) == Queue.OFFER_ACCEPTED, "a merged chest's second payout has its own key")
	check(queue.cancel("chest:7:3:2") and queue.size() == 2, "a refused reservation is cancelled")
	check(not queue.cancel("unlock:a"), "a ready permanent notice cannot be cancelled")
	# Bounds.
	check(queue.offer(_notice("unlock:c")) == Queue.OFFER_ACCEPTED and queue.offer(_notice("unlock:d")) == Queue.OFFER_ACCEPTED,
		"up to four permanent notices wait")
	check(queue.offer(_notice("unlock:e")) == Queue.OFFER_OVERFLOW, "a fifth permanent notice overflows (caller falls back)")
	check(queue.offer(_chest(queue, 4)) == Queue.OFFER_ACCEPTED and queue.offer(_chest(queue, 5)) == Queue.OFFER_ACCEPTED,
		"two run summaries fit next to four notices (six in total)")
	check(queue.offer(_chest(queue, 6)) == Queue.OFFER_OVERFLOW, "a third run summary overflows")
	check(queue.size() == Queue.MAX_ENTRIES and queue.peak_size == Queue.MAX_ENTRIES, "never more than MAX_ENTRIES wait")
	check(queue.offer(_notice("unlock:e")) == Queue.OFFER_OVERFLOW, "an overflowed key was not remembered (a later offer may try again)")
	# Drain / discard.
	var released: Array[Dictionary] = queue.drain_permanent()
	check(released.size() == 4 and String(released[0].key) == "unlock:a" and String(released[3].key) == "unlock:d",
		"drain_permanent returns every unshown notice in acceptance order")
	check(queue.count(Queue.SCOPE_PERMANENT) == 0 and queue.count(Queue.SCOPE_RUN) == 2, "the run entries stay")
	check(queue.offer(_notice("unlock:a")) == Queue.OFFER_DUPLICATE, "a drained key is still remembered (no re-offer)")
	check(queue.discard_run() == 2 and queue.is_empty(), "discard_run drops the run summaries")
	check(queue.offer(_chest(queue, 8)) == Queue.OFFER_ACCEPTED, "a new reservation after discard")
	check(queue.advance_epoch() == 1 and queue.epoch == 8 and queue.is_empty(), "a new epoch drops older run entries")
	check(queue.offer(Model.chest_entry(9, 7, 1)) == Queue.OFFER_STALE, "the old epoch is stale now")
	queue.close()
	check(queue.offer(_notice("unlock:z")) == Queue.OFFER_CLOSED and queue.is_empty(), "a closed queue accepts nothing")
	var snapshot := queue.snapshot()
	check(bool(snapshot.closed) and int(snapshot.duplicates) >= 3 and int(snapshot.overflow) >= 3 and int(snapshot.stale) == 2,
		"diagnostics count duplicates, overflow and stale offers")
	check(int(snapshot.released_permanent) == 4 and int(snapshot.discarded_run) == 3 and int(snapshot.shown) == 1,
		"diagnostics count released, discarded and shown entries")
	# Pending head is dropped defensively, never presented.
	var defensive := Queue.new(1)
	defensive.offer(Model.chest_entry(1, 1, 1))
	defensive.offer(_notice("unlock:w"))
	check(not defensive.has_ready() and defensive.drop_head_if_pending() and defensive.has_ready()
		and String(defensive.current().key) == "unlock:w", "an orphaned reservation is dropped, the notice follows")
	check(not defensive.drop_head_if_pending(), "a ready head is not dropped")
	# Churn: bounded key memory, bounded size.
	var churn := Queue.new(2)
	var accepted := 0
	for index in range(500):
		if churn.offer(_notice("unlock:churn%d" % index)) == Queue.OFFER_ACCEPTED:
			accepted += 1
		if churn.has_ready():
			churn.pop_current()
	check(accepted == 500 and churn.is_empty(), "500 notices pass one by one")
	check(churn.remembered_keys() == Queue.KEY_HISTORY, "the key memory stays bounded at KEY_HISTORY")
	check(churn.offer(_notice("unlock:churn499")) == Queue.OFFER_DUPLICATE, "a recent key is still a duplicate")
	check(churn.peak_size == 1, "one at a time never grows the queue")
	check(Queue.is_valid_entry(_notice("unlock:ok")) and not Queue.is_valid_entry({"key": 5}), "is_valid_entry is a pure check")
	var isolated := Queue.new(3)
	var entry := {"key": "unlock:snapshot", "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_WORLD, "related": [{"name": "Original"}]}
	isolated.offer(entry)
	entry.related[0].name = "Changed"
	check(String(isolated.current().related[0].name) == "Original", "offer isolates nested related data")
	var exposed := isolated.current()
	exposed.related[0].name = "Changed again"
	check(String(isolated.current().related[0].name) == "Original", "current is a read-only container snapshot")


# ---------------------------------------------------------------- notices --

func _test_notices() -> void:
	begin("notices")
	# The in-development notice is built from an UNREADY fixture copy of the
	# Necropolis (same rule, name and reason); the shipped, ready Necropolis
	# is checked below with the plain world banner.
	var shipped: ProgressionCatalog = load("res://data/progression/progression_catalog.tres")
	var catalog := UnreadyWorld.catalog_with_unready(shipped)
	var hunter := catalog.get_achievement(&"hunter_becomes_hunted")
	var rule := catalog.get_unlock(&"starting_map.necropolis")
	var necropolis := catalog.get_starting_map(&"necropolis")
	check(hunter != null and rule != null and necropolis != null and not necropolis.content_ready, "fixture hunter/unready Necropolis data")
	var before := [hunter.display_name, hunter.description, hunter.icon, rule.required_achievements.duplicate(),
		necropolis.display_name, necropolis.content_ready]
	var grants := {"achievements": [&"abomination_slain", &"hunter_becomes_hunted"], "unlocks": [&"starting_map.necropolis"]}
	var built := Notices.build(grants, [], catalog)
	var notices: Array = built.notices
	check(notices.size() == 1, "one rich notice for the world unlock")
	var world: Dictionary = notices[0]
	check(String(world.key) == "unlock:starting_map.necropolis" and StringName(world.kind) == Queue.KIND_WORLD
		and StringName(world.scope) == Queue.SCOPE_PERMANENT, "stable key, world kind, permanent scope")
	check(Queue.is_valid_entry(world), "the notice is a valid queue entry")
	check(_keyed(world.name, "pursuer.necropolis", "Necropolis") and bool(world.in_development), "the unready Necropolis is IN DEVELOPMENT")
	check(StringName(world.art_key) == &"unlock.world.necropolis" and world.definition_art == null, "hero art slot id, no art")
	check(_render(world.reason) == "The Gravebound Pursuer has fallen.", "the authored reason line")
	var related: Array = world.related
	check(related.size() == 1 and StringName((related[0] as Dictionary).id) == &"hunter_becomes_hunted",
		"ONLY the required hunter achievement is bundled (not the unrelated one)")
	check((related[0] as Dictionary).icon == hunter.display_icon(true) and hunter.achieved_icon != null
		and (related[0] as Dictionary).icon == hunter.achieved_icon, "the related strip uses the achievement's own ACHIEVED art")
	check((built.bundled as Array) == [&"hunter_becomes_hunted"], "bundled lists the hunter achievement only")
	var fallback: Array = world.fallback
	check(fallback.size() == 2, "the fallback holds two banner announcements")
	# Banner entries: [id, name key, template key]; the keys carry the exact
	# legacy English wording in en.po.
	var first: Array = fallback[0]
	check(first.size() == 3 and first[0] == &"hunter_becomes_hunted"
		and _keyed(first[1], "pursuer.hunter_becomes_hunted", "The Hunter Becomes the Hunted")
		and _keyed(first[2], "progress.achievement_earned_name", "Achievement earned: {name}"),
		"fallback 1: the legacy achievement banner")
	var second: Array = fallback[1]
	check(second.size() == 3 and second[0] == &"starting_map.necropolis" and _keyed(second[1], "pursuer.necropolis", "Necropolis")
		and _keyed(second[2], "pursuer.new_world_unlocked_name_in", "New world unlocked: {name} (in development)"),
		"fallback 2: the legacy world banner (in development)")
	check([hunter.display_name, hunter.description, hunter.icon, rule.required_achievements.duplicate(),
		necropolis.display_name, necropolis.content_ready] == before, "the shared catalog data is untouched")
	check(Notices.build(grants, [], catalog) == built, "deterministic: the same grants build the same notices")
	# A READY world (test copy; shared data untouched).
	var ready_catalog := ProgressionCatalog.new()
	var ready_map := necropolis.duplicate() as MapDefinition
	ready_map.content_ready = true
	ready_catalog.starting_maps = [ready_map]
	ready_catalog.unlocks = [rule.duplicate()]
	ready_catalog.achievements = [hunter.duplicate()]
	var ready: Dictionary = (Notices.build({"achievements": [], "unlocks": [&"starting_map.necropolis"]}, [], ready_catalog).notices as Array)[0]
	check(not bool(ready.in_development) and (ready.fallback as Array).size() == 1
		and _keyed((ready.fallback as Array)[0][2], "pursuer.new_world_unlocked_name", "New world unlocked: {name}"),
		"a ready world uses the plain world banner")
	check(not necropolis.content_ready, "the fixture Necropolis stays unready")
	var shipped_world: Dictionary = (Notices.build({"achievements": [], "unlocks": [&"starting_map.necropolis"]}, [],
		shipped).notices as Array)[0]
	check(shipped.get_starting_map(&"necropolis").content_ready and not bool(shipped_world.in_development)
		and _keyed((shipped_world.fallback as Array)[0][2], "pursuer.new_world_unlocked_name", "New world unlocked: {name}"),
		"the shipped, ready Necropolis uses the plain world banner")
	# Ultimates.
	var boss_ultimate: Dictionary = (Notices.build({}, [UltimateCatalog.SUN_LANCE], catalog).notices as Array)[0]
	check(String(boss_ultimate.key) == "unlock:ultimate.sun_lance" and StringName(boss_ultimate.kind) == Queue.KIND_ULTIMATE,
		"an Ultimate notice keyed by its grant id")
	check(_keyed(boss_ultimate.name, "skill.sun_lance", "Sun Lance") and StringName(boss_ultimate.character_id) == &"gunslinger",
		"name and character")
	check(_render(boss_ultimate.reason) == "First regular boss defeated with Gunslinger.", "the boss-victory reason")
	var ultimate_fallback: Array = boss_ultimate.fallback
	check(ultimate_fallback.size() == 1 and (ultimate_fallback[0] as Array).size() == 3
		and (ultimate_fallback[0] as Array)[0] == &"ultimate.sun_lance"
		and _keyed((ultimate_fallback[0] as Array)[1], "skill.sun_lance", "Sun Lance")
		and _keyed((ultimate_fallback[0] as Array)[2], "skill.ultimate_unlocked_name", "Ultimate unlocked: {name}"),
		"the exact legacy Ultimate banner as fallback")
	# CHANGED CONTRACT (Economy & Mastery Migration): the second option has no
	# live mastery rule; a grant of it only comes from retained progress.
	var retained: Dictionary = (Notices.build({}, [UltimateCatalog.GRAVITY_CORE], catalog).notices as Array)[0]
	check(_render(retained.reason) == "Kept from Gunslinger's earlier progress.",
		"the second option's reason names retained progress, never a mastery level")
	check((Notices.build({}, [&"future_option"], catalog).notices as Array).is_empty(), "an unknown Ultimate builds nothing")
	check((Notices.build({"unlocks": [&"no_such_unlock"]}, [], catalog).notices as Array).is_empty(), "an unknown unlock builds nothing")
	check((Notices.build({"achievements": [&"abomination_slain"]}, [], catalog).notices as Array).is_empty(),
		"an ordinary achievement alone never becomes a rich notice")
	check((Notices.build({"unlocks": [&"starting_map.necropolis"]}, [], null).notices as Array).is_empty(), "no catalog, no notice")
	# A future CHARACTER unlock (test catalog; the shipped game has none).
	var character_catalog := ProgressionCatalog.new()
	var locked := UnlockDefinition.new()
	locked.id = &"character.desert_reaper"
	locked.target_kind = UnlockDefinition.TargetKind.CHARACTER
	locked.target_id = &"desert_reaper"
	locked.default_available = false
	locked.required_achievements = [&"hunter_becomes_hunted"]
	character_catalog.unlocks = [locked]
	character_catalog.achievements = [hunter.duplicate()]
	var character_built := Notices.build({"achievements": [&"hunter_becomes_hunted"], "unlocks": [&"character.desert_reaper"]}, [],
		character_catalog)
	var character: Dictionary = (character_built.notices as Array)[0]
	check(StringName(character.kind) == Queue.KIND_CHARACTER and _keyed(character.name, "character.desert_reaper", "Desert Reaper"),
		"a supported future character unlock")
	check(StringName(character.art_key) == &"unlock.character.desert_reaper", "its hero slot id")
	var reaper: CharacterDefinition = load("res://data/characters/desert_reaper.tres")
	check(character.definition_art == reaper.portrait, "the character's existing portrait field is reused (null today)")
	check((character.fallback as Array).size() == 2
		and _keyed((character.fallback as Array)[0][2], "progress.achievement_earned_name", "Achievement earned: {name}")
		and _keyed((character.fallback as Array)[1][1], "character.desert_reaper", "Desert Reaper")
		and _keyed((character.fallback as Array)[1][2], "pursuer.new_character_unlocked_name", "New character unlocked: {name}"),
		"related achievement + character banner fallback")
	check(_render(character.reason) == "Requirement met: " + LocText.translate(hunter.description), "a derived reason line")
	check((character_built.bundled as Array) == [&"hunter_becomes_hunted"], "the requirement is bundled")
	check(Notices.notice_key(&"x") == "unlock:x", "notice_key")
	# Several grants: world first, then Ultimates, all distinct keys.
	var multi := Notices.build(grants, [UltimateCatalog.SUN_LANCE, UltimateCatalog.CROSSFIRE], catalog)
	var keys := PackedStringArray()
	for item: Variant in multi.notices:
		keys.append(String((item as Dictionary).key))
	check(keys == PackedStringArray(["unlock:starting_map.necropolis", "unlock:ultimate.sun_lance", "unlock:ultimate.crossfire"]),
		"deterministic order: unlocks in grant order, then Ultimates")


# ------------------------------------------------------------------ chest --

func _test_chest() -> void:
	begin("chest")
	var level := Model.chest_cards({"levels": 1, "xp": 57})
	check(level.size() == 1 and StringName(level[0].art_key) == Model.ART_CARD_LEVEL, "one level card")
	check(_card_text(level[0]) == "+1 Level\nBonus level gained\n+57 XP", "level card text (actual XP)")
	check(_card_text(Model.chest_cards({"levels": 3, "xp": 0})[0]) == "+3 Levels\n3 bonus levels gained",
		"several levels, no invented XP line for 0")
	check(Model.chest_cards({}).is_empty() and Model.chest_cards({"levels": 0}).is_empty(), "nothing paid, no card")
	var healed := Model.chest_cards({"cure_details": [{"result": &"healed", "cures": 0, "capacity": 1}]})
	check(healed.size() == 1 and _card_text(healed[0]) == "Cure\nThe Cure cleansed your infection"
		and StringName(healed[0].art_key) == Model.ART_CARD_CURE_HEALED, "a healing Cure")
	var stored := Model.chest_cards({"cure_details": [{"result": &"stored", "cures": 1, "capacity": 1}]})
	check(_card_text(stored[0]) == "Cure\nCure stored (1/1)" and StringName(stored[0].tone) == Model.TONE_GOOD, "a stored Cure with real counts")
	var full := Model.chest_cards({"cure_details": [{"result": &"full", "cures": 1, "capacity": 1}]})
	var full_text := _card_text(full[0])
	check(full_text == "Cure\nCure pouch full (1/1) - the Cure was left on the ground", "a full pouch says the Cure was left")
	check(not full_text.contains("stored") and StringName(full[0].tone) == Model.TONE_WARN, "never a false 'stored'")
	check(Model.chest_cards({"cure_details": [{"result": &"ended", "cures": 0, "capacity": 1}]}).is_empty(), "an ENDED result shows nothing")
	var legacy := Model.chest_cards({"cures": [&"stored"]})
	check(_card_text(legacy[0]) == "Cure\nCure stored", "an outcome without counts invents none")
	var legacy_full := Model.chest_cards({"cures": [&"full"]})
	check(_card_text(legacy_full[0]) == "Cure\nCure pouch full - the Cure was left on the ground", "legacy full without counts")
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): the Cistern
	# chest no longer grants a run Cure slot; it pays level, Cure and the
	# actually credited trial currency. A legacy "slot" outcome flag renders
	# no slot card.
	var bundle := Model.chest_cards({"slot": true, "levels": 1, "xp": 20,
		"cure_details": [{"result": &"stored", "cures": 2, "capacity": 2}], "coins": 100, "points": 2})
	check(bundle.size() == 3, "level + Cure + currency: three cards (no slot card)")
	check(StringName(bundle[0].art_key) == Model.ART_CARD_LEVEL and _card_text(bundle[1]) == "Cure\nCure stored (2/2)",
		"order: level, Cure (2/2)")
	check(StringName(bundle[2].art_key) == Model.ART_CARD_CURRENCY
		and _card_text(bundle[2]) == "Cistern Spoils\n+100 Coins, +2 Skill Points", "the actually credited currency card")
	check(not _cards_text(Model.chest_cards({"levels": 1})).contains("slot")
		and not _cards_text(Model.chest_cards({"levels": 1, "coins": 0, "points": 0})).contains("Coins"),
		"no slot card ever; no currency card without an actual credit")
	# Blessings.
	var swift: BlessingDefinition = load("res://data/blessings/swift_sands.tres")
	var fury: BlessingDefinition = load("res://data/blessings/suns_fury.tres")
	var swift_name := LocText.translate(swift.display_name)
	var granted := Model.chest_cards({"blessing_definition": swift, "blessing_result": &"granted"})
	check(granted.size() == 1 and StringName(granted[0].art_key) == Model.ART_CARD_BLESSING, "a blessing card")
	check(_card_text(granted[0]).begins_with(swift_name + "\n") and _card_text(granted[0]).ends_with("Blessing gained"),
		"name, effect and 'Blessing gained'")
	check(_card_text(granted[0]).contains(_render(swift.describe_effect_msg())), "the real effect line")
	check(granted[0].definition_art == swift.artwork, "the blessing's own artwork field is used (null today)")
	check(_card_text(Model.chest_cards({"blessing_definition": swift, "blessing_result": &"refreshed"})[0])
		.ends_with("Blessing refreshed (no stacking)"), "refreshed")
	var replaced := _card_text(Model.chest_cards({"blessing_definition": swift, "blessing_result": &"replaced",
		"blessing_replaced": fury.display_name})[0])
	check(replaced.ends_with("Replaced " + LocText.translate(fury.display_name)), "replaced names the old blessing")
	var refused := Model.chest_cards({"blessing_definition": swift, "blessing_result": &"rejected"})
	check(_card_text(refused[0]).ends_with("This blessing could not be granted.") and StringName(refused[0].tone) == Model.TONE_WARN,
		"a refused blessing is said so")
	check(Model.chest_cards({"blessing_definition": null}).is_empty(), "no blessing, no card")
	# Views.
	var entry := {"kind": Queue.KIND_CHEST, "outcome": {"source": &"scheduled_boss", "levels": 1, "xp": 9,
		"cure_details": [{"result": &"stored", "cures": 1, "capacity": 1}], "remaining": false}}
	var view := Model.chest_view(entry, Model.NEXT_UPGRADE)
	check(_render(view.eyebrow) == "BOSS REWARD" and _render(view.title) == "RELIC UNCOVERED", "boss context and title")
	check(StringName(view.hero_art_key) == Model.ART_CHEST_BOSS and view.hero_definition_art == null, "the boss chest hero slot")
	check((view.cards as Array).size() == 2 and _render(view.hint).is_empty(), "two cards, no remainder hint")
	check(_render(view.continue) == "Continue to upgrade", "Continue to upgrade only because a level-up is next")
	for source: StringName in [&"cistern_trial", &"timed_obelisk", &"identity_route", &""]:
		var plain := Model.chest_view({"kind": Queue.KIND_CHEST, "outcome": {"source": source, "levels": 1}}, Model.NEXT_RESUME)
		check(_render(plain.eyebrow) == "REWARD CHEST" and StringName(plain.hero_art_key) == Model.ART_CHEST_REWARD,
			"non-boss source %s: REWARD CHEST" % source)
	for source: StringName in Model.BOSS_SOURCES:
		var boss := Model.chest_view({"kind": Queue.KIND_CHEST, "outcome": {"source": source, "cures": [&"stored"]}}, Model.NEXT_RESUME)
		check(_render(boss.eyebrow) == "BOSS REWARD", "boss source %s: BOSS REWARD" % source)
	var merged := Model.chest_view({"kind": Queue.KIND_CHEST, "outcome": {"source": &"scheduled_boss", "levels": 1, "remaining": true}},
		Model.NEXT_MUTATION)
	check(_render(merged.hint) == "More rewards remain in this chest. Open it again.", "a merged remainder says open it again")
	check(_render(merged.continue) == "Continue", "a mutation next: plain Continue")
	check(_render(Model.continue_label(Model.NEXT_REVEAL)) == "Continue" and _render(Model.continue_label(Model.NEXT_RESUME)) == "Continue",
		"another reveal or play next: plain Continue")
	var all_text := _cards_text(view.cards) + _render(view.eyebrow) + _render(view.title)
	for banned in ["Rare", "Epic", "Legendary", "Common", "Claimed", "?"]:
		check(not all_text.contains(banned), "no invented rarity/claim text: " + banned)


# ----------------------------------------------------------------- unlock --

func _test_unlock() -> void:
	begin("unlock")
	# IN DEVELOPMENT presentation: the UNREADY fixture copy of the Necropolis.
	var catalog := UnreadyWorld.catalog_with_unready(load("res://data/progression/progression_catalog.tres") as ProgressionCatalog)
	var world: Dictionary = (Notices.build({"achievements": [&"hunter_becomes_hunted"], "unlocks": [&"starting_map.necropolis"]},
		[], catalog).notices as Array)[0]
	var view := Model.unlock_view(world, Model.NEXT_RESUME)
	# The title is the world's stored name key; the view renders it at display.
	check(_render(view.eyebrow) == "WORLD UNLOCKED" and _keyed(view.title, "pursuer.necropolis", "Necropolis")
		and _render(view.title) == "Necropolis", "WORLD UNLOCKED / Necropolis")
	check(_render(view.badge) == "IN DEVELOPMENT", "the IN DEVELOPMENT badge")
	check(_render(view.notes) == "Unlocked for a future update.", "the future-update line")
	check(_render(view.subtitle) == "The Gravebound Pursuer has fallen.", "the reason")
	check((view.cards as Array).is_empty(), "an unlock has no reward cards")
	var related: Array = view.related
	check(related.size() == 1 and _render(Model.related_line(related[0])) == "Achievement earned: The Hunter Becomes the Hunted",
		"the bundled related achievement strip")
	check(StringName((related[0] as Dictionary).art_key) == &"achievement.hunter_becomes_hunted", "its art slot id")
	check(StringName(view.hero_art_key) == &"unlock.world.necropolis", "the hero slot id")
	check(view.hero_definition_art == null, "unready world has an empty hero artwork slot")
	var everything := _render(view.eyebrow) + _render(view.title) + _render(view.badge) + _render(view.subtitle) + _render(view.notes) \
		+ _render(view.continue)
	for banned in ["Play", "Start", "Enter", "Travel"]:
		check(not everything.contains(banned), "no play/entry action text: " + banned)
	check(_render(view.continue) == "Continue", "one Continue")
	var ultimate: Dictionary = (Notices.build({}, [UltimateCatalog.CROSSFIRE], catalog).notices as Array)[0]
	var ultimate_view := Model.unlock_view(ultimate, Model.NEXT_UPGRADE)
	check(_render(ultimate_view.eyebrow) == "ULTIMATE UNLOCKED" and _keyed(ultimate_view.title, "skill.crossfire", "Crossfire")
		and _render(ultimate_view.title) == "Crossfire", "ULTIMATE UNLOCKED / Crossfire")
	check(_render(ultimate_view.notes) == "Ultimate for Scattergunner\nEquip it in Character Select before a run.",
		"for whom, and that nothing was equipped")
	check(_render(ultimate_view.badge).is_empty() and (ultimate_view.related as Array).is_empty(), "no badge, no related strip")
	check(_render(ultimate_view.continue) == "Continue to upgrade", "Continue to upgrade when a level-up follows")
	check(StringName(ultimate_view.hero_art_key) == &"unlock.ultimate.crossfire", "its hero slot id")
	var future := {"kind": Queue.KIND_CHARACTER, "name": "character.desert_reaper", "reason": "", "related": []}
	var character_view := Model.unlock_view(future, Model.NEXT_RESUME)
	check(_render(character_view.eyebrow) == "CHARACTER UNLOCKED" and _render(character_view.notes) == "Now available in Character Select.",
		"CHARACTER UNLOCKED")
	var ready_world := {"kind": Queue.KIND_WORLD, "name": "Oasis", "in_development": false, "reason": "", "related": []}
	check(_render(Model.unlock_view(ready_world, Model.NEXT_RESUME).notes) == "Now available as a starting world."
		and _render(Model.unlock_view(ready_world, Model.NEXT_RESUME).badge).is_empty(), "a ready world: no badge")
	check(StringName(Model.view_for(world, Model.NEXT_RESUME).kind) == Queue.KIND_WORLD
		and StringName(Model.view_for({"kind": Queue.KIND_CHEST, "outcome": {}}, Model.NEXT_RESUME).kind) == Queue.KIND_CHEST,
		"view_for dispatches by kind")


# ----------------------------------------------------------------- timing --

func _test_timing() -> void:
	begin("timing")
	for count in range(0, 9):
		var times := Model.card_times(count)
		check(times.size() == count, "card_times(%d) size" % count)
		var total := Model.reveal_seconds(Queue.KIND_CHEST, count)
		check(total >= Model.MIN_REVEAL_SECONDS - 0.0001 and total <= Model.MAX_REVEAL_SECONDS + 0.0001,
			"chest with %d cards completes within 1.0..1.3 s (%.2f)" % [count, total])
		if count > 0:
			var ordered := true
			for index in range(1, times.size()):
				ordered = ordered and times[index] > times[index - 1]
			check(ordered and times[0] >= Model.CHEST_BUILDUP_SECONDS and times[times.size() - 1] + Model.CARD_FADE_SECONDS
				<= Model.MAX_REVEAL_SECONDS + 0.0001, "cards after the light burst, staggered, faded in by the bound (%d)" % count)
		var plan := Model.cue_plan(Queue.KIND_CHEST, count)
		var ticks := 0
		var sorted := true
		for index in range(plan.size()):
			if StringName(plan[index].id) == Model.CUE_CARD:
				ticks += 1
			if index > 0 and float(plan[index].at) < float(plan[index - 1].at):
				sorted = false
		check(plan.size() == 2 + ticks and ticks == mini(maxi(count - 1, 0), Model.MAX_CARD_CUES) and sorted,
			"bounded, ordered cue plan for %d cards (%d ticks)" % [count, ticks])
	var chest_plan := Model.cue_plan(Queue.KIND_CHEST, 3)
	check(StringName(chest_plan[0].id) == Model.CUE_CHEST_OPEN and is_zero_approx(float(chest_plan[0].at))
		and StringName(chest_plan[1].id) == Model.CUE_REVEAL and is_equal_approx(float(chest_plan[1].at), Model.CHEST_BUILDUP_SECONDS),
		"open cue at 0, reveal chime at the light burst")
	var unlock_plan := Model.cue_plan(Queue.KIND_WORLD, 0)
	check(unlock_plan.size() == 1 and StringName(unlock_plan[0].id) == Model.CUE_UNLOCK, "an unlock has exactly one stinger")
	check(is_equal_approx(Model.reveal_seconds(Queue.KIND_ULTIMATE, 0), Model.UNLOCK_REVEAL_SECONDS), "unlock reveal length")
	var bounded := true
	var peak := 0.0
	for step in range(0, 200):
		var value := Model.light_at(float(step) * 0.01, Model.CHEST_BUILDUP_SECONDS)
		bounded = bounded and value >= 0.0 and value <= 1.0
		peak = maxf(peak, value)
	check(bounded and is_equal_approx(peak, 1.0), "the hero light stays within 0..1 and peaks at the burst")
	check(Model.light_at(-1.0, 0.5) == 0.0 and Model.light_at(NAN, 0.5) == 0.0, "invalid times give no light")


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	var table := RewardArtwork.load_default()
	check(table != null and table.by_id.is_empty(), "the shipped reward artwork table is EMPTY (placeholders only)")
	check(table.texture_for(&"chest.reward") == null and table.texture_for(&"unlock.world.necropolis") == null,
		"empty slots resolve to null")
	var image := Image.create(4, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.4, 0.6, 1.0))
	var test_texture := ImageTexture.create_from_image(image)
	var other := ImageTexture.create_from_image(image)
	check(table.texture_for(&"card.blessing", test_texture) == test_texture, "a definition's own art is used when no override exists")
	var custom := RewardArtwork.new()
	custom.by_id = {&"card.level": test_texture, "chest.boss": other}
	check(custom.texture_for(&"card.level") == test_texture, "a StringName override")
	check(custom.texture_for(&"chest.boss") == other, "a String key works too")
	check(custom.texture_for(&"card.level", other) == test_texture, "the table override wins over definition art")
	check(custom.texture_for(&"card.cure_full") == null, "an unlisted id stays empty")
	custom.by_id[&"card.cure_full"] = "not a texture"
	check(custom.texture_for(&"card.cure_full") == null, "a non-texture value is ignored")
	var source := FileAccess.get_file_as_string(RewardArtwork.DEFAULT_PATH)
	check(not source.contains("Texture") and not source.contains(".png") and not source.contains(".svg"),
		"the shipped table references no texture file")
	check(ResourceLoader.exists(RewardArtwork.DEFAULT_PATH), "the table exists at its documented path")
	var dir := DirAccess.open("res://assets")
	var generated := false
	if dir != null:
		for file_name in DirAccess.get_files_at("res://assets/ui"):
			if file_name.begins_with("reward_") or file_name.begins_with("relic") or file_name.begins_with("chest"):
				generated = true
	check(not generated, "no generated reward/chest image files were added")
	check(Model.ART_CHEST_REWARD != Model.ART_CHEST_BOSS and Model.ART_CARD_LEVEL != Model.ART_CARD_BLESSING, "distinct stable ids")
	check(String(Model.ART_CARD_CURE_HEALED).begins_with("card.") and String(Model.ART_CHEST_BOSS).begins_with("chest."),
		"documented id prefixes")
	check(custom.texture_for(&"unknown", test_texture) == test_texture, "unknown stable id preserves assigned definition art")


# ----------------------------------------------------------------- purity --

func _test_purity() -> void:
	begin("purity")
	for path: String in MODEL_SCRIPTS:
		var text := FileAccess.get_file_as_string(path)
		check(not text.is_empty(), "readable: " + path)
		var code := _strip_comments(text)
		var free_of_autoloads := true
		for word in ["GameProgress", "GameAudio", "GameInput", "GameLocale", "RunSession", "get_node", "get_tree"]:
			if code.contains(word):
				free_of_autoloads = false
		check(free_of_autoloads, "%s has no autoload or scene dependencies" % path.get_file())
		check(not code.contains("class_name"), "%s is a preloaded model (no global class)" % path.get_file())
		check(not code.contains("randi") and not code.contains("randf"), "%s uses no RNG" % path.get_file())
	check(Queue.new() is RefCounted and Model.new() is RefCounted and Notices.new() is RefCounted, "plain RefCounted models")


func _strip_comments(text: String) -> String:
	var lines := PackedStringArray()
	for line in text.split("\n"):
		var cut := line.find("#")
		lines.append(line if cut < 0 else line.substr(0, cut))
	return "\n".join(lines)


# ---------------------------------------------------------------- strings --

func _test_strings() -> void:
	begin("strings")
	var regex := RegEx.create_from_string('LocText\\.(?:mark|msg|tr_format|translate)\\(\\s*"((?:[^"\\\\]|\\\\.)*)"')
	var messages := PackedStringArray()
	for path: String in NEW_SCRIPTS:
		for found in regex.search_all(FileAccess.get_file_as_string(path)):
			var literal := found.get_string(1).c_unescape()
			if not literal.is_empty() and not messages.has(literal):
				messages.append(literal)
	for literal in Notices.source_messages():
		if not messages.has(literal):
			messages.append(literal)
	check(messages.size() >= 40, "the new scripts declare their source messages (%d)" % messages.size())
	# Every declared message is a neutral key (never English source text).
	var not_keys := PackedStringArray()
	for message in messages:
		if not LocText.is_key(message):
			not_keys.append(message)
	check(not_keys.is_empty(), "every declared message is a neutral catalog key %s" % str(not_keys))
	# Placeholders are compared against the authoritative English text
	# (en.po msgstr), never against the placeholder-free key.
	for locale in ["en", "de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		check(translation != null, "catalog loaded: " + locale)
		if translation == null:
			continue
		var missing := PackedStringArray()
		var mismatched := PackedStringArray()
		for message in messages:
			var target := String(translation.get_message(message))
			if target.is_empty():
				missing.append(message)
			elif LocText.placeholders(target) != LocText.placeholders(LocText.source(message)):
				mismatched.append(message)
		check(missing.is_empty(), "%s has every new message %s" % [locale, str(missing)])
		check(mismatched.is_empty(), "%s keeps every placeholder %s" % [locale, str(mismatched)])
	for message in messages:
		var english := LocText.source(message)
		if english in ["Continue", "Cure", "+{xp} XP"]:
			continue
		var german := String(TranslationServer.get_translation_object("de").get_message(message))
		check(german != english or english.contains("{") or english == "Ultimate", "German differs from English: " + message)
	gl.set_locale_now("de")
	check(_render(Model.chest_view({"kind": Queue.KIND_CHEST, "outcome": {"source": &"hunter_boss", "levels": 1}}, Model.NEXT_UPGRADE).title)
		== "RELIQUIE ENTDECKT", "German title renders at display time")
	gl.set_locale_now("pl")
	check(LocText.source("combat.cure_stored_cures_capacity") == "Cure stored ({cures}/{capacity})"
		and _render(LocText.msg("combat.cure_stored_cures_capacity", {"cures": 2, "capacity": 2})) == "Lek schowany (2/2)",
		"Polish counts render")
	gl.set_locale_now("en")
