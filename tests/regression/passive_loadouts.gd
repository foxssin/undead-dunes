extends SceneTree

# ---------------------------------------------------------------------------
# PASSIVE LOADOUTS (docs/ARCHITECTURE.md "Passives"): ownership through the
# origin tree node, slot capacity, equipping, the schema-5 profile section,
# its codec / migration / future-section guard, store recovery, the
# GameProgress service gates and the frozen run build. Headless, no scenes;
# import the project in the editor first.
#
#   ownership  Warden Blades is owned exactly while desert_reaper.passive.
#              warden_blades is owned (6 Reaper SP, Walking Speed rank 1;
#              Last Harvest neither needed nor sufficient); no free copy
#   slots      1 free slot; Shared Passive Slots II (6) / III (10, needs II)
#   equip      per character, refusal reasons, never twice, empty allowed,
#              never automatic, the other characters untouched
#   respec     the Reaper respec refunds the 6 actually paid and clears the
#              passive from EVERY loadout in the same accepted mutation; the
#              shared respec clears slots beyond the new capacity; a frozen
#              build stays stable
#   codec      schema 5 round trip, strict rejections, newer section =
#              FUTURE_SCHEMA (read-only, never quarantined), unknown passive /
#              character ids preserved, schema 1..4 -> empty section + marker
#   store      failed / interrupted saves after an equip recover all-before
#              or all-after; a newer section in any copy stays read-only
#   service    read-only / active-run gates, accepted-pending-save, views
#
# Summary: "PASSIVE LOADOUTS checks=N failures=M sections=K/7"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/passive_loadouts.gd
# ---------------------------------------------------------------------------

const Loadouts := preload("res://scripts/progression/profiles/profile_passive_loadouts.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"ownership": 12, "equip": 22, "respec": 16, "codec": 26, "store": 8, "service": 20, "build": 10}
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const WARDEN := &"warden_blades"
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const REAPER_WALK := &"desert_reaper.walk_speed"
const LAST_HARVEST := &"desert_reaper.ultimate.last_harvest"
const SLOTS := &"shared.passive_slots"
const POINT_UNITS := 1800

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var local: ProfileOwner
var gp: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	local = ProfileOwner.local_owner()
	gp = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gp.begin_debug_lease()
	begin_section("ownership")
	_test_ownership()
	end_section()
	begin_section("equip")
	_test_equip()
	end_section()
	begin_section("respec")
	_test_respec()
	end_section()
	begin_section("codec")
	_test_codec()
	end_section()
	begin_section("store")
	_test_store()
	end_section()
	begin_section("service")
	_test_service()
	end_section()
	begin_section("build")
	_test_build()
	end_section()
	gp.end_debug_lease()
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("PASSIVE LOADOUTS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _rich(points: Dictionary) -> ProfileData:
	var profile := ProfileData.create(local)
	for key: Variant in points:
		profile.economy.credit_units(StringName(key), int(points[key]) * POINT_UNITS)
	return profile


func _own_warden(profile: ProfileData) -> bool:
	# The genuine path: Walking Speed rank 1 (1 SP) then Warden Blades (6 SP).
	return bool(TreeRules.purchase(profile, REAPER, REAPER_WALK).ok) and bool(TreeRules.purchase(profile, REAPER, WARDEN_NODE).ok)


func _decode(text: String) -> ProfileData:
	var result := ProfileCodec.decode(text, local)
	return result.profile if int(result.status) == ProfileCodec.Status.OK else null


func _status(text: String) -> int:
	return int(ProfileCodec.decode(text, local).status)


func _patched_loadouts(profile: ProfileData, damage: String) -> String:
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	var section_data: Dictionary = data["passive_loadouts"]
	match damage:
		"missing section":
			data.erase("passive_loadouts")
		"not an object":
			data["passive_loadouts"] = []
		"version 0":
			section_data["version"] = 0
		"version string":
			section_data["version"] = "1"
		"version fraction":
			section_data["version"] = 1.5
		"characters not an object":
			section_data["characters"] = []
		"slots not an array":
			section_data["characters"] = {"gunslinger": "warden_blades"}
		"slot not a string":
			section_data["characters"] = {"gunslinger": [7]}
		"duplicate passive":
			section_data["characters"] = {"gunslinger": ["warden_blades", "warden_blades"]}
		"bad passive id":
			section_data["characters"] = {"gunslinger": ["Warden Blades"]}
		"bad character id":
			section_data["characters"] = {"Gun Slinger": ["warden_blades"]}
		"too many slots":
			section_data["characters"] = {"gunslinger": ["", "", "", "", "", "", "", "", "warden_blades"]}
		"bad migration marker":
			section_data["migration"] = {"from_schema": 5}
		"migration not an object":
			section_data["migration"] = []
		"future":
			section_data["version"] = Loadouts.VERSION + 1
	return JSON.stringify(data, "\t", true) + "\n"


func _as_schema(profile: ProfileData, schema: int) -> String:
	# The profile exactly as an older build wrote it.
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	data.erase("passive_loadouts")
	if schema < 4:
		data.erase("shared_progression")
	data["schema_version"] = schema
	return JSON.stringify(data, "\t", true) + "\n"


func _en(text: Variant, context: String = "") -> String:
	# English source (en.po msgstr) of a stored neutral key; "" for anything
	# else, so a legacy English literal (an in-memory alias) never passes.
	var key := String(text)
	return LocText.source(key, context) if LocText.is_key(key, context) else ""


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	# CHANGED CONTRACT (Sentinel Revolvers): the catalog holds more than one passive (Warden
	# Blades first, Sentinel Revolvers appended); multi-passive coverage lives
	# in tests/regression/sentinel_revolvers_transactions.gd.
	# CHANGED CONTRACT (Scrap Guardians): Scrap Guardians is appended as the third
	# passive (coverage: tests/regression/scrap_guardians.gd).
	# CHANGED CONTRACT (Thunder Totem): appended fourth (a shared-node origin;
	# coverage: tests/regression/thunder_totem.gd). The three earlier entries
	# keep their exact order.
	check(Contract.has_prefix(PassiveCatalog.ids(), [WARDEN, &"sentinel_revolvers", &"scrap_guardians"])
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids()[0] == WARDEN
		and PassiveCatalog.origin_node(WARDEN) == WARDEN_NODE and PassiveCatalog.origin_character(WARDEN) == REAPER,
		"Warden Blades is sold in the Reaper's tree (first catalog entry)")
	check(PassiveCatalog.passive_of_node(WARDEN_NODE) == WARDEN and PassiveCatalog.passive_of_node(LAST_HARVEST) == &"",
		"the origin node maps back to the passive; an Ultimate node does not")
	var profile := _rich({REAPER: 20})
	check(not PassiveRules.is_owned(profile, WARDEN) and PassiveRules.owned_passives(profile).is_empty(), "a fresh profile owns nothing")
	check(TreeRules.check_purchase(profile, REAPER, WARDEN_NODE) == TreeRules.REASON_PREREQUISITE,
		"Warden Blades needs Walking Speed rank 1 first")
	# Last Harvest is neither required nor sufficient.
	profile.skill_trees.retained["ultimate.last_harvest"] = "imported"
	check(TreeRules.check_purchase(profile, REAPER, WARDEN_NODE) == TreeRules.REASON_PREREQUISITE,
		"owning Last Harvest does not unlock Warden Blades")
	check(bool(TreeRules.purchase(profile, REAPER, REAPER_WALK).ok), "Walking Speed rank 1 for 1")
	var bought := TreeRules.purchase(profile, REAPER, WARDEN_NODE)
	check(bool(bought.ok) and int(bought.cost) == 6 and StringName(bought.passive) == WARDEN
		and profile.economy.points(REAPER) == 20 - 1 - 6, "Warden Blades costs exactly 6 Reaper SP")
	check(PassiveRules.is_owned(profile, WARDEN) and PassiveRules.owned_passives(profile) == [WARDEN], "owned through its origin node")
	check(TreeRules.purchase(profile, REAPER, WARDEN_NODE).reason == TreeRules.REASON_OWNED, "a second purchase is refused (owned)")
	check(TreeRules.purchase(profile, GUN, WARDEN_NODE).reason == TreeRules.REASON_FOREIGN_NODE,
		"no other character can buy the Reaper's node")
	check(PassiveRules.run_loadout(profile, REAPER).is_empty() and PassiveRules.run_loadout(profile, GUN).is_empty(),
		"nothing is equipped automatically after the purchase")
	var other := _rich({REAPER: 20})
	other.skill_trees.set_node(REAPER, REAPER_WALK, 1, 1)
	check(not PassiveRules.is_owned(other, WARDEN), "owning only the prerequisite never grants the passive")


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	var profile := _rich({REAPER: 30, GUN: 30})
	check(PassiveRules.slot_capacity(profile) == 1, "one free slot")
	check(PassiveRules.check_equip(profile, GUN, 0, WARDEN) == PassiveRules.REASON_NOT_OWNED, "an unowned passive is refused")
	_own_warden(profile)
	var before := ProfileCodec.encode(profile)
	var refusals := [
		[&"nobody", 0, WARDEN, PassiveRules.REASON_UNKNOWN_CHARACTER, "an unknown character"],
		[GUN, 1, WARDEN, PassiveRules.REASON_SLOT_LOCKED, "slot 2 before Passive Slots II"],
		[GUN, -1, WARDEN, PassiveRules.REASON_SLOT_LOCKED, "a negative slot"],
		[GUN, 0, &"thorn_aura", PassiveRules.REASON_UNKNOWN_PASSIVE, "an unknown passive"],
		[GUN, 0, &"", PassiveRules.REASON_UNCHANGED, "emptying an empty slot"],
	]
	for refusal: Array in refusals:
		var result := PassiveRules.equip(profile, StringName(refusal[0]), int(refusal[1]), StringName(refusal[2]))
		check(not bool(result.ok) and StringName(result.reason) == StringName(refusal[3]) and ProfileCodec.encode(profile) == before,
			"refused (%s), nothing changed: %s" % [refusal[3], refusal[4]])
	# Every character may equip the SAME owned passive.
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		var result := PassiveRules.equip(profile, character_id, 0, WARDEN)
		check(bool(result.ok) and PassiveRules.run_loadout(profile, character_id) == [WARDEN],
			"%s equips Warden Blades in slot 1" % character_id)
	check(PassiveRules.equipped_by(profile, WARDEN) == [GUN, REAPER, SCATTER], "all three characters have it equipped")
	check(PassiveRules.equip(profile, GUN, 0, WARDEN).reason == PassiveRules.REASON_UNCHANGED, "equipping the same again is unchanged")
	# Slot II: the same passive never twice for one character.
	SharedRules.purchase(profile, GUN, SLOTS)
	check(PassiveRules.slot_capacity(profile) == 2, "Passive Slots II opens slot 2 for EVERY character")
	check(PassiveRules.check_equip(profile, GUN, 1, WARDEN) == PassiveRules.REASON_ALREADY_EQUIPPED,
		"the same passive cannot fill a second slot")
	check(PassiveRules.effective_slots(profile, GUN) == [WARDEN, &""], "slot 2 stays empty (allowed)")
	# Unequip and move.
	var cleared := PassiveRules.equip(profile, GUN, 0, &"")
	check(bool(cleared.ok) and StringName(cleared.previous) == WARDEN and PassiveRules.run_loadout(profile, GUN).is_empty()
		and PassiveRules.run_loadout(profile, REAPER) == [WARDEN], "unequipping one character leaves the others untouched")
	check(bool(PassiveRules.equip(profile, GUN, 1, WARDEN).ok) and PassiveRules.effective_slots(profile, GUN) == [&"", WARDEN],
		"slot 2 can hold it while slot 1 is empty")
	check(profile.passive_loadouts.slots(GUN) == [&"", WARDEN], "the stored slots keep the gap (slot order)")
	# Equipping it into another slot while it is equipped is REFUSED (no
	# duplicate, no silent auto-move): the profile stays byte-identical.
	var held := ProfileCodec.encode(profile)
	var moved := PassiveRules.equip(profile, GUN, 0, WARDEN)
	check(not bool(moved.ok) and StringName(moved.reason) == PassiveRules.REASON_ALREADY_EQUIPPED
		and ProfileCodec.encode(profile) == held, "equipping it into slot 1 while it sits in slot 2 is refused; nothing changed")
	# A deliberate move: unequip slot 2 first (trailing empties are not stored)...
	var freed := PassiveRules.equip(profile, GUN, 1, &"")
	check(bool(freed.ok) and StringName(freed.previous) == WARDEN and profile.passive_loadouts.slots(GUN).is_empty(),
		"unequipping slot 2 removes the gap and the trailing empty slot")
	# ...then equip slot 1.
	check(bool(PassiveRules.equip(profile, GUN, 0, WARDEN).ok) and profile.passive_loadouts.slots(GUN) == [WARDEN]
		and PassiveRules.effective_slots(profile, GUN) == [WARDEN, &""], "then equipping slot 1 stores exactly [Warden Blades]")
	# A stored unknown id (a newer game) is preserved and simply not applied.
	profile.passive_loadouts.characters["scattergunner"] = ["future_aura"]
	check(PassiveRules.effective_slots(profile, SCATTER) == [&"", &""] and PassiveRules.run_loadout(profile, SCATTER).is_empty(),
		"an unknown stored passive is not applied")
	var sanitized := PassiveRules.sanitize(profile)
	check(profile.passive_loadouts.slots(SCATTER) == [&"future_aura"] and not (sanitized.cleared as Dictionary).has(SCATTER),
		"sanitize preserves unknown ids written by a newer game")
	check(PassiveRules.equip(profile, SCATTER, 0, WARDEN).ok and PassiveRules.run_loadout(profile, SCATTER) == [WARDEN],
		"equipping over an unknown id replaces it deliberately")
	check(profile.economy.points(REAPER) == 30 - 7 and profile.economy.points(GUN) == 30 - 6,
		"equipping never costs points; only the purchases were paid")


# ----------------------------------------------------------------- respec --

func _test_respec() -> void:
	var profile := _rich({REAPER: 20, GUN: 20})
	profile.economy.credit_coins(321)
	_own_warden(profile)
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		PassiveRules.equip(profile, character_id, 0, WARDEN)
	var frozen := TreeRules.build_for(profile, GUN) as TreeBuild
	var preview := TreeRules.respec_preview(profile, REAPER)
	check(bool(preview.ok) and int(preview.refund) == 7 and (preview.passives as Array) == [WARDEN],
		"the Reaper respec refunds the 7 actually paid and names Warden Blades")
	var done := TreeRules.respec(profile, REAPER)
	check(bool(done.ok) and profile.economy.points(REAPER) == 20 and profile.economy.coins == 321,
		"refund = actual payments; Coins unchanged")
	check(not PassiveRules.is_owned(profile, WARDEN), "the respec removes the passive's ownership (no free copy)")
	var cleared := PassiveRules.sanitize(profile)
	check(bool(cleared.changed) and (cleared.cleared as Dictionary).size() == 3, "every character's loadout loses it")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(PassiveRules.run_loadout(profile, character_id).is_empty() and profile.passive_loadouts.slots(character_id).is_empty(),
			"%s: nothing equipped before the next run" % character_id)
	check(frozen.equipped_passives() == [WARDEN], "a build captured before the respec stays stable")
	check(TreeRules.respec(profile, REAPER).reason == TreeRules.REASON_NOTHING_TO_RESET, "a repeated respec pays nothing")
	check(PassiveRules.check_equip(profile, GUN, 0, WARDEN) == PassiveRules.REASON_NOT_OWNED
		and TreeRules.check_purchase(profile, REAPER, WARDEN_NODE) == TreeRules.REASON_PREREQUISITE,
		"after the respec it cannot be equipped and must be bought again (Walking Speed first)")
	# A passive paid under an older price refunds that price.
	var ledger := _rich({REAPER: 20})
	ledger.skill_trees.set_node(REAPER, REAPER_WALK, 1, 1)
	ledger.economy.spend_points(REAPER, 1)
	ledger.skill_trees.set_node(REAPER, WARDEN_NODE, 1, 4)
	ledger.economy.spend_points(REAPER, 4)
	check(int(TreeRules.respec(ledger, REAPER).refund) == 5 and ledger.economy.points(REAPER) == 20,
		"the respec refunds what was ACTUALLY paid (4 + 1), not today's price")
	# Shared respec lowers the capacity: slot 2 / 3 contents are cleared.
	var shared := _rich({REAPER: 30, GUN: 30})
	_own_warden(shared)
	SharedRules.purchase(shared, GUN, SLOTS)
	PassiveRules.equip(shared, SCATTER, 1, WARDEN)
	PassiveRules.equip(shared, GUN, 0, WARDEN)
	check(PassiveRules.run_loadout(shared, SCATTER) == [WARDEN], "slot 2 holds it while Passive Slots II is owned")
	var shared_reset := SharedRules.respec(shared)
	check(bool(shared_reset.ok) and int((shared_reset.refunds as Dictionary).get("gunslinger", 0)) == 6,
		"the shared respec refunds the 6 to the original payer")
	check(PassiveRules.run_loadout(shared, SCATTER).is_empty() and PassiveRules.run_loadout(shared, GUN) == [WARDEN],
		"slot 2 is outside the capacity at once; slot 1 stays")
	var trimmed := PassiveRules.sanitize(shared)
	check(bool(trimmed.changed) and (trimmed.cleared as Dictionary).keys() == [SCATTER]
		and shared.passive_loadouts.slots(SCATTER).is_empty(), "sanitize clears only the slot beyond the capacity")
	check(PassiveRules.is_owned(shared, WARDEN), "the shared respec never touches passive ownership")


# ------------------------------------------------------------------ codec --

func _test_codec() -> void:
	var profile := _rich({REAPER: 30, GUN: 10})
	_own_warden(profile)
	PassiveRules.equip(profile, GUN, 0, WARDEN)
	profile.passive_loadouts.characters["future_hero"] = ["warden_blades", "future_aura"]
	var text := ProfileCodec.encode(profile)
	var parsed: Dictionary = JSON.parse_string(text)
	check(int(parsed.schema_version) == 5 and ProfileCodec.SCHEMA_VERSION == 5, "the writer is schema 5")
	check(parsed.passive_loadouts is Dictionary and int(parsed.passive_loadouts.version) == Loadouts.VERSION
		and (parsed.passive_loadouts.characters as Dictionary).has("gunslinger"), "a versioned passive_loadouts section")
	var copy := _decode(text)
	check(copy != null and copy.equals(profile) and ProfileCodec.encode(copy) == text, "a schema-5 round trip is exact")
	check(copy != null and copy.passive_loadouts.slots(&"future_hero") == [WARDEN, &"future_aura"],
		"unknown characters and passive ids survive the round trip")
	var dup := profile.duplicate_profile()
	PassiveRules.equip(dup, GUN, 0, &"")
	check(not dup.equals(profile) and PassiveRules.run_loadout(profile, GUN) == [WARDEN], "the duplicate is deep")
	for label: String in ["missing section", "not an object", "version 0", "version string", "version fraction",
			"characters not an object", "slots not an array", "slot not a string", "duplicate passive", "bad passive id",
			"bad character id", "too many slots", "bad migration marker", "migration not an object"]:
		check(_status(_patched_loadouts(profile, label)) == ProfileCodec.Status.INVALID,
			"a malformed passive loadout section is INVALID (%s)" % label)
	var future := _patched_loadouts(profile, "future")
	check(_status(future) == ProfileCodec.Status.FUTURE_SCHEMA, "a NEWER passive loadout section is FUTURE_SCHEMA (read-only)")
	var foreign := future.replace("\"account\": \"\"", "\"account\": \"someone_else\"").replace("\"kind\": \"local\"", "\"kind\": \"steam\"")
	check(_status(foreign) == ProfileCodec.Status.FOREIGN_OWNER, "the owner check comes before the future-section verdict")
	# Migration: schema 4 / 3 -> empty section + marker; nothing invented.
	for schema in [4, 3]:
		var migrated := _decode(_as_schema(profile, schema))
		check(migrated != null and migrated.passive_loadouts.characters.is_empty()
			and migrated.passive_loadouts.migration == {"from_schema": schema},
			"schema %d: an EMPTY loadout section with its marker" % schema)
		check(migrated != null and migrated.skill_trees.equals(profile.skill_trees) and migrated.economy.equals(profile.economy),
			"schema %d: the trees and wallets stay exact" % schema)
		check(migrated != null and PassiveRules.is_owned(migrated, WARDEN) and PassiveRules.run_loadout(migrated, GUN).is_empty(),
			"schema %d: ownership follows the tree; equipment is never invented" % schema)
	var once := _decode(_as_schema(profile, 4))
	check(once != null and _decode(ProfileCodec.encode(once)).equals(once), "a migrated profile saved as schema 5 decodes identically")
	check(Loadouts.migrated(9).migration.is_empty(), "an unknown source schema gets no marker")
	var fresh := ProfileData.create(local)
	check(fresh.passive_loadouts.is_empty() and fresh.is_empty_progress(), "a fresh profile has an empty section and no marker")


# ------------------------------------------------------------------ store --

func _test_store() -> void:
	var store := FaultyStore.new(local)
	var primary := store.path_of(ProfileStore.Copy.PRIMARY)
	var memory := _rich({REAPER: 20})
	_own_warden(memory)
	memory.revision = 3
	check(store.save_profile(memory) == OK, "the base copy is saved")
	PassiveRules.equip(memory, REAPER, 0, WARDEN)
	memory.revision += 1
	store.fail_writes = true
	check(store.save_profile(memory) != OK, "an injected write failure fails the save")
	var disk: ProfileData = store.load_profile().profile
	check(disk != null and PassiveRules.run_loadout(disk, REAPER).is_empty(), "after a failed write the disk is ALL-BEFORE")
	store.fail_writes = false
	memory.revision += 1
	check(store.save_profile(memory) == OK and PassiveRules.run_loadout(store.load_profile().profile, REAPER) == [WARDEN],
		"the retried save is ALL-AFTER")
	# A newer section in PRIMARY is read-only and never overwritten.
	var guarded := MemoryProfileStore.new(local)
	var guarded_primary := guarded.path_of(ProfileStore.Copy.PRIMARY)
	var newer := memory.duplicate_profile()
	newer.revision = 40
	guarded.files[guarded_primary] = _patched_loadouts(newer, "future")
	guarded.files[guarded.path_of(ProfileStore.Copy.BACKUP)] = ProfileCodec.encode(memory)
	var loaded := guarded.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.FUTURE_SCHEMA, "a newer loadout section opens read-only (FUTURE_SCHEMA)")
	check(String(guarded.files[guarded_primary]) == _patched_loadouts(newer, "future") and guarded.writes == 0,
		"the newer copy is never quarantined or overwritten")
	# A damaged PRIMARY recovers from the backup independently of other sections.
	var damaged := MemoryProfileStore.new(local)
	damaged.files[damaged.path_of(ProfileStore.Copy.PRIMARY)] = _patched_loadouts(newer, "duplicate passive")
	damaged.files[damaged.path_of(ProfileStore.Copy.BACKUP)] = ProfileCodec.encode(memory)
	var recovered := damaged.load_profile()
	check(int(recovered.status) == ProfileStore.LoadStatus.RECOVERED and recovered.profile != null
		and PassiveRules.run_loadout(recovered.profile, REAPER) == [WARDEN], "a malformed section recovers the verified backup")
	check(primary != "" and store.load_profile().profile.passive_loadouts.equals(memory.passive_loadouts), "memory and disk agree")


# ---------------------------------------------------------------- service --

func _test_service() -> void:
	var store := MemoryProfileStore.new(local)
	var seed_profile := _rich({REAPER: 20, GUN: 20})
	seed_profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(seed_profile)
	gp.begin_debug_lease({"store": store})
	var view: Dictionary = gp.get_passive_loadout_view(GUN)
	check(int(view.capacity) == 1 and int(view.max_slots) == 3 and (view.slots as Array).size() == 3
		and bool((view.slots as Array)[1].locked) and int((view.slots as Array)[1].unlock_cost) == 6
		and int((view.slots as Array)[2].unlock_cost) == 10, "the view: 1 open slot, slot 2 for 6, slot 3 for 10")
	# CHANGED CONTRACT (Scrap Guardians, additive over Sentinel Revolvers): three known passives in
	# stable catalog order - Warden Blades (Desert Reaper), Sentinel Revolvers
	# (Gunslinger), Scrap Guardians (Scattergunner) - each 6 SP, none owned.
	var expected_known := [[WARDEN, REAPER], [&"sentinel_revolvers", GUN], [&"scrap_guardians", SCATTER]]
	# CHANGED CONTRACT (Thunder Totem): a fourth known passive is appended
	# (shared origin, 8 SP); the three earlier entries are checked unchanged.
	var known_list: Array = view.known
	var known_ok := (view.owned as Array).is_empty() and known_list.size() == Contract.CATALOG_COUNT
	if known_ok:
		for index in expected_known.size():
			var entry: Dictionary = known_list[index]
			known_ok = known_ok and StringName(entry.get("id", &"")) == expected_known[index][0] \
				and StringName(entry.get("origin_character", &"")) == expected_known[index][1] \
				and int(entry.get("cost", -1)) == 6 and not bool(entry.get("owned", true))
	check(known_ok, "nothing owned; the three tree passives (catalog order) name their tree and 6 SP price")
	var totem_entry: Dictionary = known_list[3] if known_list.size() > 3 else {}
	check(StringName(totem_entry.get("id", &"")) == Contract.TOTEM and StringName(totem_entry.get("origin_kind", &"")) == &"shared_node"
		and int(totem_entry.get("cost", -1)) == Contract.TOTEM_COST and not bool(totem_entry.get("owned", true)),
		"the fourth known passive is Thunder Totem: shared origin, 8 SP, not owned")
	# CHANGED CONTRACT (Phantom Executioner): a fifth known passive is appended
	# (the Reaper's second tree passive, 8 SP); the four earlier entries above
	# are checked unchanged.
	var phantom_entry: Dictionary = known_list[4] if known_list.size() > 4 else {}
	check(StringName(phantom_entry.get("id", &"")) == Contract.PHANTOM
		and StringName(phantom_entry.get("origin_kind", &"")) == &"character_node"
		and StringName(phantom_entry.get("origin_character", &"")) == REAPER
		and int(phantom_entry.get("cost", -1)) == Contract.PHANTOM_COST and not bool(phantom_entry.get("owned", true)),
		"the fifth known passive is Phantom Executioner: Reaper tree origin, 8 SP, not owned")
	# CHANGED CONTRACT (risk traits): the three cardless traits are appended
	# after Carrion Swarm (achievement origins, no price, not owned on this
	# seed); the earlier entries above are checked unchanged.
	# CHANGED CONTRACT (combat traits): Berserker, Iron Skin and Predator
	# follow them (known 10-12, the same achievement-origin checks).
	# CHANGED CONTRACT (recovery traits): Vampirism, Second Wind and Soul
	# Collector follow them (known 13-15, the same achievement-origin checks).
	# CHANGED CONTRACT (fortune traits): Gambler, Purified Blood and Overdrive
	# follow them (known 16-18, the same achievement-origin checks).
	# CHANGED CONTRACT (survival traits): Executioner, Lone Survivor and
	# Heavyweight follow them (known 19-21, the same achievement-origin checks).
	var traits_ok := known_list.size() == Contract.CATALOG_COUNT and known_list.size() == 21 \
		and Contract.TRAIT_PASSIVES.size() == 15 and Contract.has_prefix(Contract.TRAIT_PASSIVES, Contract.TRAITS_BEFORE_SURVIVAL_TRAITS)
	for offset in range(Contract.TRAIT_PASSIVES.size()):
		var trait_id: StringName = Contract.TRAIT_PASSIVES[offset]
		var trait_entry: Dictionary = known_list[6 + offset] if known_list.size() > 6 + offset else {}
		traits_ok = traits_ok and StringName(trait_entry.get("id", &"")) == trait_id \
			and StringName(trait_entry.get("origin_kind", &"")) == &"achievement" \
			and StringName(trait_entry.get("origin_achievement", &"")) == StringName(Contract.TRAIT_ACHIEVEMENTS[trait_id]) \
			and int(trait_entry.get("cost", -1)) == 0 and not bool(trait_entry.get("owned", true))
	check(traits_ok, "known passives 7-21: the twelve earlier traits, then Executioner, Lone Survivor, Heavyweight (achievement origins, no price, not owned)")
	check(gp.get_run_passives(REAPER).is_empty() and gp.get_run_passives(GUN).is_empty()
		and gp.get_run_passives(SCATTER).is_empty(), "no known passive is auto-equipped for any character")
	var refused: Dictionary = gp.equip_passive(GUN, 0, WARDEN)
	check(not bool(refused.ok) and StringName(refused.reason) == PassiveRules.REASON_NOT_OWNED and not bool(refused.saved),
		"an unowned passive is refused")
	var quote: Dictionary = gp.get_purchase_quote(&"character", REAPER, WARDEN_NODE)
	check(not bool(quote.ok) and StringName(quote.reason) == TreeRules.REASON_PREREQUISITE
		and String(quote.requires_name) == "skill_tree.walking_speed" and _en(quote.requires_name) == "Walking Speed",
		"the quote explains the prerequisite")
	check(bool(gp.purchase_skill_node(REAPER, REAPER_WALK, 1, 1).ok), "Walking Speed 1 through the quoted purchase")
	quote = gp.get_purchase_quote(&"character", REAPER, WARDEN_NODE)
	check(bool(quote.ok) and int(quote.cost) == 6 and int(quote.target_rank) == 1 and int(quote.points_before) == 19
		and int(quote.points_after) == 13 and StringName(quote.passive) == WARDEN, "the live quote: 6 SP, 19 -> 13")
	var writes := store.writes
	var bought: Dictionary = gp.purchase_skill_node(REAPER, WARDEN_NODE, int(quote.target_rank), int(quote.cost))
	check(bool(bought.ok) and bool(bought.saved) and store.writes > writes, "the purchase is accepted and saved")
	check(gp.get_run_passives(REAPER).is_empty(), "no automatic equip after the purchase")
	var stale: Dictionary = gp.purchase_skill_node(REAPER, WARDEN_NODE, int(quote.target_rank), int(quote.cost))
	check(not bool(stale.ok) and StringName(stale.reason) == &"stale" and int(gp.get_wallet_view(REAPER).points) == 13,
		"a replayed quote is stale: never a second charge")
	var equipped: Dictionary = gp.equip_passive(GUN, 0, WARDEN)
	check(bool(equipped.ok) and bool(equipped.saved) and gp.get_run_passives(GUN) == [WARDEN], "the Gunslinger equips it (saved)")
	check(int(gp.passive_mutations) >= 1, "counted as an accepted mutation")
	# Active run gate.
	var run: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	var text := ProfileCodec.encode(gp.get_profile())
	var blocked: Dictionary = gp.equip_passive(GUN, 0, &"")
	check(StringName(blocked.reason) == &"run_active" and ProfileCodec.encode(gp.get_profile()) == text,
		"equipping is refused during an active run")
	check(StringName(gp.get_passive_loadout_view(GUN).block_reason) == &"run_active", "the view names the gate")
	run.abandon()
	# Respec through the service clears every loadout in the same mutation.
	var reset: Dictionary = gp.respec_skill_tree(REAPER)
	check(bool(reset.ok) and bool(reset.saved) and (reset.loadouts_cleared as Dictionary).has(GUN)
		and gp.get_run_passives(GUN).is_empty(), "the Reaper respec clears the Gunslinger's equipped Warden Blades")
	var reloaded := _decode(String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)]))
	check(reloaded != null and PassiveRules.run_loadout(reloaded, GUN).is_empty() and not PassiveRules.is_owned(reloaded, WARDEN)
		and reloaded.economy.points(REAPER) == 20, "on disk: refund, ownership and loadout together (all-after)")
	gp.end_debug_lease()
	# Accepted-pending-save.
	var faulty := FaultyStore.new(local)
	var faulty_seed := _rich({REAPER: 20})
	_own_warden(faulty_seed)
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(faulty_seed)
	gp.begin_debug_lease({"store": faulty})
	faulty.fail_writes = true
	var pending: Dictionary = gp.equip_passive(REAPER, 0, WARDEN)
	check(bool(pending.ok) and not bool(pending.saved) and int(gp.passive_unsaved) >= 1, "accepted but not saved: reported truthfully")
	check(bool(gp.get_passive_loadout_view(REAPER).save_failed) and gp.get_run_passives(REAPER) == [WARDEN],
		"the accepted change stays in memory; the view says it is unsaved")
	check(StringName(gp.equip_passive(REAPER, 0, WARDEN).reason) == PassiveRules.REASON_UNCHANGED,
		"repeating the pending equip is unchanged, not a second mutation")
	faulty.fail_writes = false
	check(bool(gp.flush_now()), "the retry saves")
	gp.end_debug_lease()
	# Read-only (newer section).
	var guarded := MemoryProfileStore.new(local)
	guarded.files[guarded.path_of(ProfileStore.Copy.PRIMARY)] = _patched_loadouts(faulty_seed, "future")
	gp.begin_debug_lease({"store": guarded})
	var ro: Dictionary = gp.equip_passive(REAPER, 0, WARDEN)
	check(bool(gp.is_read_only()) and StringName(ro.reason) == &"read_only" and guarded.writes == 0,
		"a read-only profile refuses equipping; nothing written")
	gp.end_debug_lease()


# ------------------------------------------------------------------ build --

func _test_build() -> void:
	var profile := _rich({REAPER: 40, GUN: 40})
	_own_warden(profile)
	PassiveRules.equip(profile, SCATTER, 0, WARDEN)
	var build := TreeRules.build_for(profile, SCATTER) as TreeBuild
	check(build.equipped_passives() == [WARDEN] and build.has_passive(WARDEN) and build.passive_slots() == 1,
		"the run build freezes the valid loadout")
	check(TreeRules.build_for(profile, GUN).equipped_passives().is_empty(), "a character without equipment gets nothing")
	PassiveRules.equip(profile, SCATTER, 0, &"")
	check(build.equipped_passives() == [WARDEN], "a later unequip never reaches the frozen build")
	var copy := build.equipped_passives()
	copy.append(&"forged")
	check(build.equipped_passives() == [WARDEN], "the getter returns a copy")
	var forged := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {&"passive_slots": 1}, [WARDEN, WARDEN, &"unknown", 7])
	check(forged.equipped_passives() == [WARDEN], "the build keeps known passives once, ignores junk")
	var capped := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {&"passive_slots": 0}, [WARDEN])
	check(capped.passive_slots() == 1 and capped.equipped_passives() == [WARDEN], "capacity is never below the free slot")
	check(TreeBuild.neutral(GUN).equipped_passives().is_empty(), "a neutral build has no passive")
	var neutral_stats := TreeRules.build_for(profile, REAPER) as TreeBuild
	check(is_equal_approx(neutral_stats.damage_multiplier(), 1.0), "owning Warden Blades adds no weapon stat")
	# CHANGED CONTRACT (character base stats): all_nodes_for() also lists the three base-stat
	# nodes (6 + 3 = 9); the passive is still outside the core five-node shape.
	# CHANGED CONTRACT (Phantom Executioner): the Reaper sells TWO passives
	# (Warden Blades first, then Phantom Executioner after the base stats), so
	# its tree lists 10 nodes; both stay outside the core five-node shape.
	var reaper_passives: Array[StringName] = []
	for entry in TreeCatalog.passive_nodes_for(REAPER):
		reaper_passives.append(StringName(entry.id))
	check(TreeCatalog.nodes_for(REAPER).size() == 5 and TreeCatalog.all_nodes_for(REAPER).size() == Contract.ALL_NODE_COUNTS[REAPER]
		and TreeCatalog.passive_nodes_for(REAPER).size() == 2 and reaper_passives == Contract.passive_node_ids(REAPER)
		and reaper_passives[0] == WARDEN_NODE and StringName(TreeCatalog.all_nodes_for(REAPER)[5].id) == WARDEN_NODE,
		"both passive nodes are outside the core five-node shape; Warden Blades keeps index 5 (ten nodes in all)")
	# Passive Slots II: the build freezes the larger capacity and a slot-2 item.
	check(bool(SharedRules.purchase(profile, GUN, SLOTS).ok) and bool(PassiveRules.equip(profile, GUN, 1, WARDEN).ok),
		"Passive Slots II bought; the Gunslinger equips slot 2 with slot 1 empty")
	var wide := TreeRules.build_for(profile, GUN) as TreeBuild
	check(wide.passive_slots() == 2 and wide.passive_slots() == PassiveRules.slot_capacity(profile)
		and wide.equipped_passives() == [WARDEN], "the build freezes capacity 2 and the slot-2 passive (gap ignored)")
