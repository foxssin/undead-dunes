extends SceneTree

# ---------------------------------------------------------------------------
# SENTINEL REVOLVERS TRANSACTIONS (docs/ARCHITECTURE.md "Passives"): ownership,
# purchase, equip, respec, codec, store recovery, the GameProgress service
# gates (accepted-pending-save, read-only, active run, stale quotes) and the
# frozen run build, for Sentinel Revolvers ALONE and TOGETHER with Warden
# Blades (Shared Passive Slots II). Headless, pure models + the service on
# in-memory stores. Import the project in the editor first.
#
#   ownership  owned exactly while gunslinger.passive.sentinel_revolvers is
#              owned (6 Gunslinger SP, Walking Speed rank 1; Gravity Core
#              neither required nor sufficient; its own path unchanged);
#              other characters' points never pay; refusals change nothing
#   equip      every character, never twice, both passives in slots 1 + 2,
#              slot order, unknown ids preserved, never automatic
#   respec     the Gunslinger respec refunds the ACTUALLY paid ledger and
#              removes Sentinel from every loadout but keeps Warden Blades
#              (and vice versa); the shared respec trims slot 2 only
#   codec      schema-5 round trip with both, future section read-only,
#              older schemas never invent equipment
#   service    quotes, stale replay, gates, accepted-pending-save, disk
#              all-before / all-after
#   build      the frozen run build holds both in slot order, bounded by the
#              capacity; later changes never reach it
#
# Summary: "SENTINEL REVOLVERS TRANSACTIONS checks=N failures=M sections=K/6";
# exit 1 on any failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/sentinel_revolvers_transactions.gd
# The real progress / settings files are compared by SHA-256 at the end.
# ---------------------------------------------------------------------------

const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const Loadouts := preload("res://scripts/progression/profiles/profile_passive_loadouts.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"ownership": 14, "equip": 16, "respec": 14, "codec": 10, "service": 20, "build": 10}
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const SENTINEL := &"sentinel_revolvers"
const WARDEN := &"warden_blades"
const SENTINEL_NODE := &"gunslinger.passive.sentinel_revolvers"
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const GUN_WALK := &"gunslinger.walk_speed"
const REAPER_WALK := &"desert_reaper.walk_speed"
const GRAVITY := &"gunslinger.ultimate.gravity_core"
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
	begin_section("service")
	_test_service()
	end_section()
	begin_section("build")
	_test_build()
	end_section()
	gp.end_debug_lease()
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("SENTINEL REVOLVERS TRANSACTIONS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func _own_sentinel(profile: ProfileData) -> bool:
	return bool(TreeRules.purchase(profile, GUN, GUN_WALK).ok) and bool(TreeRules.purchase(profile, GUN, SENTINEL_NODE).ok)


func _own_warden(profile: ProfileData) -> bool:
	return bool(TreeRules.purchase(profile, REAPER, REAPER_WALK).ok) and bool(TreeRules.purchase(profile, REAPER, WARDEN_NODE).ok)


func _decode(text: String) -> ProfileData:
	var result := ProfileCodec.decode(text, local)
	return result.profile if int(result.status) == ProfileCodec.Status.OK else null


func _future(profile: ProfileData) -> String:
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	(data["passive_loadouts"] as Dictionary)["version"] = Loadouts.VERSION + 1
	return JSON.stringify(data, "\t", true) + "\n"


func _as_schema(profile: ProfileData, schema: int) -> String:
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	data.erase("passive_loadouts")
	data["schema_version"] = schema
	return JSON.stringify(data, "\t", true) + "\n"


func _both_equipped(character_id: StringName) -> ProfileData:
	# Both passives owned, Passive Slots II bought, slot 1 Warden, slot 2 Sentinel.
	var profile := _rich({GUN: 40, REAPER: 40, SCATTER: 40})
	_own_sentinel(profile)
	_own_warden(profile)
	SharedRules.purchase(profile, SCATTER, SLOTS)
	PassiveRules.equip(profile, character_id, 0, WARDEN)
	PassiveRules.equip(profile, character_id, 1, SENTINEL)
	return profile


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	check(PassiveCatalog.origin_node(SENTINEL) == SENTINEL_NODE and PassiveCatalog.origin_character(SENTINEL) == GUN
		and PassiveCatalog.passive_of_node(SENTINEL_NODE) == SENTINEL and PassiveCatalog.passive_of_node(GRAVITY) == &"",
		"sold in the Gunslinger's tree; the origin node maps back")
	var profile := _rich({GUN: 20, REAPER: 50, SCATTER: 50})
	profile.economy.credit_coins(999)
	check(not PassiveRules.is_owned(profile, SENTINEL), "a fresh profile owns nothing")
	var before := ProfileCodec.encode(profile)
	check(TreeRules.purchase(profile, GUN, SENTINEL_NODE).reason == TreeRules.REASON_PREREQUISITE and ProfileCodec.encode(profile) == before,
		"Walking Speed rank 1 first; the refusal changes nothing")
	profile.skill_trees.retained["ultimate.gravity_core"] = "imported"
	check(TreeRules.check_purchase(profile, GUN, SENTINEL_NODE) == TreeRules.REASON_PREREQUISITE, "owning Gravity Core does not unlock it")
	profile.skill_trees.retained.erase("ultimate.gravity_core")
	check(TreeRules.purchase(profile, REAPER, SENTINEL_NODE).reason == TreeRules.REASON_FOREIGN_NODE
		and TreeRules.purchase(profile, SCATTER, SENTINEL_NODE).reason == TreeRules.REASON_FOREIGN_NODE,
		"no other character can buy the Gunslinger's node")
	check(bool(TreeRules.purchase(profile, GUN, GUN_WALK).ok), "Walking Speed rank 1 for 1")
	var poor := _rich({GUN: 0, REAPER: 50, SCATTER: 50})
	poor.skill_trees.set_node(GUN, GUN_WALK, 1, 0)
	check(TreeRules.check_purchase(poor, GUN, SENTINEL_NODE) == TreeRules.REASON_INSUFFICIENT,
		"other characters' points never pay (no pooling)")
	var bought := TreeRules.purchase(profile, GUN, SENTINEL_NODE)
	check(bool(bought.ok) and int(bought.cost) == 6 and StringName(bought.passive) == SENTINEL
		and profile.economy.points(GUN) == 20 - 1 - 6, "costs exactly 6 Gunslinger SP")
	check(profile.skill_trees.paid(GUN, SENTINEL_NODE) == 6 and profile.skill_trees.rank(GUN, SENTINEL_NODE) == 1,
		"rank and paid ledger recorded together")
	check(profile.economy.points(REAPER) == 50 and profile.economy.points(SCATTER) == 50 and profile.economy.coins == 999,
		"other wallets and Coins untouched")
	check(PassiveRules.is_owned(profile, SENTINEL) and PassiveRules.owned_passives(profile) == [SENTINEL], "owned through its node")
	before = ProfileCodec.encode(profile)
	check(TreeRules.purchase(profile, GUN, SENTINEL_NODE).reason == TreeRules.REASON_OWNED and ProfileCodec.encode(profile) == before,
		"a second purchase is refused (owned), nothing changed")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(PassiveRules.run_loadout(profile, character_id).is_empty(), "%s: nothing equipped automatically" % character_id)
	# The Ultimate path is unchanged: Gravity Core still costs 8 after Walking Speed 1.
	check(TreeRules.check_purchase(profile, GUN, GRAVITY) == TreeRules.OK_REASON
		and int(TreeCatalog.total_cost(TreeCatalog.node(GRAVITY))) == 8
		and StringName(TreeCatalog.node(GRAVITY).requires) == GUN_WALK, "Gravity Core keeps its 8 SP price and prerequisite")
	check(bool(TreeRules.purchase(profile, GUN, GRAVITY).ok) and profile.economy.points(GUN) == 13 - 8
		and PassiveRules.is_owned(profile, SENTINEL), "Gravity Core and Sentinel Revolvers are independent siblings")
	_own_warden(profile)
	check(PassiveRules.owned_passives(profile) == [WARDEN, SENTINEL], "both owned, catalog order")


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	var profile := _rich({GUN: 40, REAPER: 40, SCATTER: 40})
	check(PassiveRules.check_equip(profile, SCATTER, 0, SENTINEL) == PassiveRules.REASON_NOT_OWNED, "unowned: refused")
	_own_sentinel(profile)
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		var result := PassiveRules.equip(profile, character_id, 0, SENTINEL)
		check(bool(result.ok) and PassiveRules.run_loadout(profile, character_id) == [SENTINEL], "%s equips it" % character_id)
	check(PassiveRules.equipped_by(profile, SENTINEL) == [GUN, REAPER, SCATTER], "all three have it")
	check(PassiveRules.check_equip(profile, GUN, 1, SENTINEL) == PassiveRules.REASON_SLOT_LOCKED, "slot 2 locked before Slots II")
	_own_warden(profile)
	var before := ProfileCodec.encode(profile)
	check(PassiveRules.equip(profile, GUN, 1, WARDEN).reason == PassiveRules.REASON_SLOT_LOCKED and ProfileCodec.encode(profile) == before,
		"Warden in slot 2 refused before Slots II; nothing changed")
	check(bool(SharedRules.purchase(profile, REAPER, SLOTS).ok) and PassiveRules.slot_capacity(profile) == 2, "Passive Slots II")
	check(bool(PassiveRules.equip(profile, GUN, 1, WARDEN).ok) and PassiveRules.run_loadout(profile, GUN) == [SENTINEL, WARDEN],
		"Sentinel + Warden together, slot order")
	check(PassiveRules.check_equip(profile, GUN, 1, SENTINEL) == PassiveRules.REASON_ALREADY_EQUIPPED, "never the same twice")
	before = ProfileCodec.encode(profile)
	check(PassiveRules.equip(profile, GUN, 0, WARDEN).reason == PassiveRules.REASON_ALREADY_EQUIPPED
		and ProfileCodec.encode(profile) == before, "no silent auto-move; nothing changed")
	check(bool(PassiveRules.equip(profile, GUN, 0, &"").ok) and bool(PassiveRules.equip(profile, GUN, 1, &"").ok)
		and bool(PassiveRules.equip(profile, GUN, 0, WARDEN).ok) and bool(PassiveRules.equip(profile, GUN, 1, SENTINEL).ok)
		and PassiveRules.run_loadout(profile, GUN) == [WARDEN, SENTINEL], "a deliberate swap through empty slots")
	check(PassiveRules.run_loadout(profile, REAPER) == [SENTINEL] and PassiveRules.run_loadout(profile, SCATTER) == [SENTINEL],
		"other characters untouched")
	profile.passive_loadouts.characters["scattergunner"] = ["sentinel_revolvers", "future_aura"]
	check(PassiveRules.run_loadout(profile, SCATTER) == [SENTINEL] and not (PassiveRules.sanitize(profile).cleared as Dictionary).has(SCATTER)
		and profile.passive_loadouts.slots(SCATTER) == [SENTINEL, &"future_aura"], "an unknown future id in slot 2 is preserved, not applied")
	check(PassiveRules.equip(profile, SCATTER, 1, WARDEN).ok and PassiveRules.run_loadout(profile, SCATTER) == [SENTINEL, WARDEN],
		"equipping over the unknown id replaces it deliberately")
	check(profile.economy.points(GUN) == 40 - 7 and profile.economy.points(REAPER) == 40 - 7 - 6,
		"equipping never costs points")
	# The shared respec trims slot 2 only; ownership stays.
	var reset := SharedRules.respec(profile)
	check(bool(reset.ok) and PassiveRules.run_loadout(profile, GUN) == [WARDEN] and PassiveRules.run_loadout(profile, SCATTER) == [SENTINEL],
		"capacity 1: only slot 1 still counts")
	var trimmed := PassiveRules.sanitize(profile)
	check(bool(trimmed.changed) and PassiveRules.is_owned(profile, SENTINEL) and PassiveRules.is_owned(profile, WARDEN),
		"sanitize clears slot 2 contents; both stay owned")


# ----------------------------------------------------------------- respec --

func _test_respec() -> void:
	var profile := _both_equipped(GUN)
	PassiveRules.equip(profile, SCATTER, 0, SENTINEL)
	PassiveRules.equip(profile, REAPER, 0, WARDEN)
	PassiveRules.equip(profile, REAPER, 1, SENTINEL)
	profile.economy.credit_coins(77)
	var frozen := TreeRules.build_for(profile, GUN) as TreeBuild
	var preview := TreeRules.respec_preview(profile, GUN)
	check(bool(preview.ok) and int(preview.refund) == 7 and (preview.passives as Array) == [SENTINEL],
		"the Gunslinger respec refunds 7 and names Sentinel Revolvers")
	var done := TreeRules.respec(profile, GUN)
	check(bool(done.ok) and profile.economy.points(GUN) == 40 and profile.economy.coins == 77, "refund = paid ledger; Coins unchanged")
	check(not PassiveRules.is_owned(profile, SENTINEL) and PassiveRules.is_owned(profile, WARDEN), "only Sentinel loses ownership")
	var cleared := PassiveRules.sanitize(profile)
	check(bool(cleared.changed) and (cleared.cleared as Dictionary).size() == 3, "every character's loadout loses Sentinel")
	check(PassiveRules.run_loadout(profile, GUN) == [WARDEN] and PassiveRules.run_loadout(profile, REAPER) == [WARDEN]
		and PassiveRules.run_loadout(profile, SCATTER).is_empty(), "Warden Blades stays equipped where it was")
	check(frozen.equipped_passives() == [WARDEN, SENTINEL], "a build captured before the respec stays stable")
	check(TreeRules.respec(profile, GUN).reason == TreeRules.REASON_NOTHING_TO_RESET, "a repeated respec pays nothing")
	check(TreeRules.check_purchase(profile, GUN, SENTINEL_NODE) == TreeRules.REASON_PREREQUISITE,
		"it must be bought again (Walking Speed first)")
	# The opposite: the Reaper respec removes Warden only.
	var other := _both_equipped(SCATTER)
	TreeRules.respec(other, REAPER)
	PassiveRules.sanitize(other)
	check(PassiveRules.run_loadout(other, SCATTER) == [SENTINEL] and PassiveRules.is_owned(other, SENTINEL)
		and not PassiveRules.is_owned(other, WARDEN), "the Reaper respec keeps Sentinel Revolvers")
	# Older prices refund what was ACTUALLY paid.
	var ledger := _rich({GUN: 20})
	ledger.skill_trees.set_node(GUN, GUN_WALK, 1, 1)
	ledger.economy.spend_points(GUN, 1)
	ledger.skill_trees.set_node(GUN, SENTINEL_NODE, 1, 3)
	ledger.economy.spend_points(GUN, 3)
	var paid := TreeRules.respec(ledger, GUN)
	check(int(paid.refund) == 4 and ledger.economy.points(GUN) == 20, "refunds 3 + 1 actually paid, not today's 6 + 1")
	# Gravity Core and Sentinel bought together: one refund, both removed.
	var full := _rich({GUN: 15})
	_own_sentinel(full)
	check(bool(TreeRules.purchase(full, GUN, GRAVITY).ok) and full.economy.points(GUN) == 0, "Walking Speed 1 + Sentinel 6 + Gravity Core 8")
	var whole := TreeRules.respec(full, GUN)
	check(bool(whole.ok) and int(whole.refund) == 15 and full.economy.points(GUN) == 15
		and not PassiveRules.is_owned(full, SENTINEL), "the whole refund is exact")
	check(TreeRules.spent_points(full, GUN) == 0 and full.economy.points_earned(GUN) == 15, "all-after: nothing spent, earned unchanged")
	var maxed := _rich({GUN: 38})
	var all_ok := true
	for node_id: StringName in [&"gunslinger.weapon_damage", &"gunslinger.weapon_damage", &"gunslinger.weapon_damage", GUN_WALK, GUN_WALK,
			GUN_WALK, &"gunslinger.shard_radius", &"gunslinger.shard_radius", &"gunslinger.shard_radius",
			&"gunslinger.ultimate.sun_lance", GRAVITY, SENTINEL_NODE]:
		all_ok = all_ok and bool(TreeRules.purchase(maxed, GUN, node_id).ok)
	# Character base stats append three base-stat nodes (18 SP, base_stats_core.gd); the
	# twelve purchases above are still exactly the 38 SP part without them.
	check(all_ok and maxed.economy.points(GUN) == 0 and TreeRules.spent_points(maxed, GUN) == 38,
		"the pre-step-8 Gunslinger tree (incl. Sentinel Revolvers) still costs exactly 38")


# ------------------------------------------------------------------ codec --

func _test_codec() -> void:
	var profile := _both_equipped(SCATTER)
	PassiveRules.equip(profile, GUN, 0, SENTINEL)
	profile.passive_loadouts.characters["future_hero"] = ["sentinel_revolvers", "future_aura"]
	var text := ProfileCodec.encode(profile)
	var parsed: Dictionary = JSON.parse_string(text)
	check(int(parsed.schema_version) == ProfileCodec.SCHEMA_VERSION and ProfileCodec.SCHEMA_VERSION == 5, "still schema 5 (no new section)")
	check(((parsed.passive_loadouts as Dictionary).characters as Dictionary).get("scattergunner") == ["warden_blades", "sentinel_revolvers"],
		"both ids stored in slot order")
	var copy := _decode(text)
	check(copy != null and copy.equals(profile) and ProfileCodec.encode(copy) == text, "an exact round trip")
	check(copy != null and PassiveRules.run_loadout(copy, SCATTER) == [WARDEN, SENTINEL] and PassiveRules.run_loadout(copy, GUN) == [SENTINEL],
		"the decoded loadouts are the same")
	check(copy != null and copy.passive_loadouts.slots(&"future_hero") == [SENTINEL, &"future_aura"], "unknown characters / ids preserved")
	var data: Dictionary = JSON.parse_string(text)
	((data.passive_loadouts as Dictionary).characters as Dictionary)["gunslinger"] = ["sentinel_revolvers", "sentinel_revolvers"]
	check(int(ProfileCodec.decode(JSON.stringify(data, "\t", true) + "\n", local).status) == ProfileCodec.Status.INVALID,
		"a duplicated Sentinel entry is INVALID (backup recovery)")
	check(int(ProfileCodec.decode(_future(profile), local).status) == ProfileCodec.Status.FUTURE_SCHEMA,
		"a newer loadout section stays read-only")
	# A schema-4 copy (written before passive loadouts existed) never invents equipment.
	var migrated := _decode(_as_schema(profile, 4))
	check(migrated != null and PassiveRules.is_owned(migrated, SENTINEL) and PassiveRules.run_loadout(migrated, GUN).is_empty()
		and PassiveRules.run_loadout(migrated, SCATTER).is_empty() and migrated.economy.equals(profile.economy),
		"schema 4: owned through the tree, nothing equipped, wallets exact")
	var dup := profile.duplicate_profile()
	PassiveRules.equip(dup, SCATTER, 1, &"")
	check(not dup.equals(profile) and PassiveRules.run_loadout(profile, SCATTER) == [WARDEN, SENTINEL], "the duplicate is deep")
	# Partially corrupt: ONE malformed slot value rejects the whole file (never
	# half-applied; backup recovery), even beside a valid Sentinel entry.
	var corrupt: Dictionary = JSON.parse_string(text)
	((corrupt.passive_loadouts as Dictionary).characters as Dictionary)["gunslinger"] = ["sentinel_revolvers", 7]
	check(int(ProfileCodec.decode(JSON.stringify(corrupt, "\t", true) + "\n", local).status) == ProfileCodec.Status.INVALID,
		"a malformed slot beside Sentinel is INVALID as a whole (nothing half-applied)")
	# A stale copy: written after a Gunslinger respec but before sanitize. It
	# still lists Sentinel, decodes unchanged, never applies it, and sanitize
	# clears only Sentinel.
	var stale := _both_equipped(SCATTER)
	TreeRules.respec(stale, GUN)
	var stale_copy := _decode(ProfileCodec.encode(stale))
	check(stale_copy != null and stale_copy.passive_loadouts.slots(SCATTER) == [WARDEN, SENTINEL]
		and PassiveRules.run_loadout(stale_copy, SCATTER) == [WARDEN] and not PassiveRules.is_owned(stale_copy, SENTINEL),
		"a stale stored Sentinel (origin no longer owned) is preserved on decode but never applied")
	check(stale_copy != null and bool(PassiveRules.sanitize(stale_copy).changed)
		and stale_copy.passive_loadouts.slots(SCATTER) == [WARDEN] and PassiveRules.is_owned(stale_copy, WARDEN),
		"sanitize clears only the stale Sentinel entry")
	# An unknown FUTURE passive ahead of Sentinel in a known character's slots.
	var future_first: Dictionary = JSON.parse_string(text)
	((future_first.passive_loadouts as Dictionary).characters as Dictionary)["gunslinger"] = ["future_aura", "sentinel_revolvers"]
	var future_copy := _decode(JSON.stringify(future_first, "\t", true) + "\n")
	check(future_copy != null and future_copy.passive_loadouts.slots(GUN) == [&"future_aura", SENTINEL]
		and PassiveRules.run_loadout(future_copy, GUN) == [SENTINEL]
		and _decode(ProfileCodec.encode(future_copy)) != null
		and _decode(ProfileCodec.encode(future_copy)).passive_loadouts.slots(GUN) == [&"future_aura", SENTINEL],
		"an unknown future id in slot 1 is preserved across a round trip; Sentinel in slot 2 still applies")


# ---------------------------------------------------------------- service --

func _test_service() -> void:
	var store := MemoryProfileStore.new(local)
	var seed_profile := _rich({GUN: 20, REAPER: 20, SCATTER: 20})
	seed_profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(seed_profile)
	gp.begin_debug_lease({"store": store})
	var tree: Dictionary = gp.get_skill_tree_view(GUN)
	var ids: Array = []
	for node_view: Dictionary in tree.nodes:
		ids.append(StringName(node_view.id))
	# CHANGED CONTRACT (character base stats): the truthful full tree total adds the three
	# base-stat nodes (38 + 18 = 56).
	check(ids.has(SENTINEL_NODE) and int(tree.tree_cost) == 56, "the Gunslinger view lists Sentinel Revolvers (56 SP tree since step 8)")
	var quote: Dictionary = gp.get_purchase_quote(&"character", GUN, SENTINEL_NODE)
	check(not bool(quote.ok) and StringName(quote.reason) == TreeRules.REASON_PREREQUISITE
		and String(quote.requires_name) == "Walking Speed", "the quote explains the prerequisite")
	check(bool(gp.purchase_skill_node(GUN, GUN_WALK, 1, 1).ok), "Walking Speed 1")
	quote = gp.get_purchase_quote(&"character", GUN, SENTINEL_NODE)
	check(bool(quote.ok) and int(quote.cost) == 6 and int(quote.points_before) == 19 and int(quote.points_after) == 13
		and StringName(quote.passive) == SENTINEL, "the live quote: 6 SP, 19 -> 13")
	var foreign: Dictionary = gp.purchase_skill_node(REAPER, SENTINEL_NODE)
	check(not bool(foreign.ok) and int(gp.get_wallet_view(REAPER).points) == 20, "the Reaper cannot buy it")
	var wrong_price: Dictionary = gp.purchase_skill_node(GUN, SENTINEL_NODE, 1, 5)
	check(not bool(wrong_price.ok) and StringName(wrong_price.reason) == &"stale" and int(gp.get_wallet_view(GUN).points) == 19,
		"a mismatched price is stale: nothing charged")
	var writes := store.writes
	var bought: Dictionary = gp.purchase_skill_node(GUN, SENTINEL_NODE, int(quote.target_rank), int(quote.cost))
	check(bool(bought.ok) and bool(bought.saved) and store.writes > writes and int(gp.get_wallet_view(GUN).points) == 13,
		"accepted and saved")
	var replay: Dictionary = gp.purchase_skill_node(GUN, SENTINEL_NODE, int(quote.target_rank), int(quote.cost))
	check(not bool(replay.ok) and int(gp.get_wallet_view(GUN).points) == 13, "a replayed quote never charges twice")
	check(gp.get_run_passives(GUN).is_empty() and gp.get_run_passives(SCATTER).is_empty(), "nothing equipped automatically")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		var equipped: Dictionary = gp.equip_passive(character_id, 0, SENTINEL)
		check(bool(equipped.ok) and bool(equipped.saved) and gp.get_run_passives(character_id) == [SENTINEL], "%s equips it (saved)" % character_id)
	var loadout: Dictionary = gp.get_passive_loadout_view(REAPER)
	check((loadout.owned as Array).size() == 1 and StringName((loadout.owned as Array)[0].id) == SENTINEL
		and bool((loadout.owned as Array)[0].equipped), "the loadout view lists it as owned and equipped")
	var run: ProgressRun = gp.begin_run({"character_id": SCATTER, "mode": &"endless", "starting_map_id": &"desert_dunes", "eligible": true})
	var text := ProfileCodec.encode(gp.get_profile())
	check(StringName(gp.equip_passive(SCATTER, 0, &"").reason) == &"run_active"
		and StringName(gp.purchase_skill_node(GUN, GRAVITY).reason) == &"run_active"
		and StringName(gp.respec_skill_tree(GUN).reason) == &"run_active" and ProfileCodec.encode(gp.get_profile()) == text,
		"during a run: equip, purchase and respec are refused unchanged")
	run.abandon()
	var reset: Dictionary = gp.respec_skill_tree(GUN)
	check(bool(reset.ok) and bool(reset.saved) and (reset.loadouts_cleared as Dictionary).size() == 3
		and int(gp.get_wallet_view(GUN).points) == 20, "the service respec refunds 7 and clears every loadout")
	var disk := _decode(String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)]))
	check(disk != null and not PassiveRules.is_owned(disk, SENTINEL) and PassiveRules.run_loadout(disk, REAPER).is_empty()
		and disk.economy.points(GUN) == 20, "on disk: all-after (refund, ownership, loadouts)")
	gp.end_debug_lease()
	# Accepted-pending-save, then a failed write leaves the disk all-before.
	var faulty := FaultyStore.new(local)
	var faulty_seed := _rich({GUN: 20})
	faulty_seed.revision = 2
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(faulty_seed)
	gp.begin_debug_lease({"store": faulty})
	faulty.fail_writes = true
	check(bool(gp.purchase_skill_node(GUN, GUN_WALK).ok), "Walking Speed accepted (pending)")
	var pending: Dictionary = gp.purchase_skill_node(GUN, SENTINEL_NODE)
	check(bool(pending.ok) and not bool(pending.saved) and PassiveRules.is_owned(gp.get_profile(), SENTINEL),
		"accepted, not saved yet: owned in memory")
	var before_disk := _decode(String(faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)]))
	check(before_disk != null and not PassiveRules.is_owned(before_disk, SENTINEL) and before_disk.economy.points(GUN) == 20,
		"the disk is all-before (never charged without the grant)")
	check(StringName(gp.purchase_skill_node(GUN, SENTINEL_NODE).reason) == TreeRules.REASON_OWNED
		and int(gp.get_wallet_view(GUN).points) == 13, "the pending purchase is never paid twice")
	faulty.fail_writes = false
	check(bool(gp.flush_now()), "the retry saves")
	var after_disk := _decode(String(faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)]))
	check(after_disk != null and PassiveRules.is_owned(after_disk, SENTINEL) and after_disk.economy.points(GUN) == 13
		and after_disk.skill_trees.paid(GUN, SENTINEL_NODE) == 6, "all-after on disk: owned, charged and ledgered together")
	gp.end_debug_lease()
	# Read-only.
	var guarded := MemoryProfileStore.new(local)
	var owner_profile := _rich({GUN: 20})
	_own_sentinel(owner_profile)
	guarded.files[guarded.path_of(ProfileStore.Copy.PRIMARY)] = _future(owner_profile)
	gp.begin_debug_lease({"store": guarded})
	check(bool(gp.is_read_only()) and StringName(gp.equip_passive(GUN, 0, SENTINEL).reason) == &"read_only"
		and guarded.writes == 0, "a read-only profile refuses equipping; nothing written")
	gp.end_debug_lease()


# ------------------------------------------------------------------ build --

func _test_build() -> void:
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		var profile := _both_equipped(character_id)
		var build := TreeRules.build_for(profile, character_id) as TreeBuild
		check(build.equipped_passives() == [WARDEN, SENTINEL] and build.passive_slots() == 2,
			"%s: the build freezes both passives in slot order" % character_id)
		PassiveRules.equip(profile, character_id, 1, &"")
		check(build.equipped_passives() == [WARDEN, SENTINEL], "%s: a later unequip never reaches the frozen build" % character_id)
	var swapped := _both_equipped(GUN)
	PassiveRules.equip(swapped, GUN, 0, &"")
	PassiveRules.equip(swapped, GUN, 1, &"")
	PassiveRules.equip(swapped, GUN, 0, SENTINEL)
	PassiveRules.equip(swapped, GUN, 1, WARDEN)
	check((TreeRules.build_for(swapped, GUN) as TreeBuild).equipped_passives() == [SENTINEL, WARDEN], "slot order is kept")
	var forged := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {&"passive_slots": 1}, [SENTINEL, WARDEN, SENTINEL])
	check(forged.equipped_passives() == [SENTINEL], "capacity 1 keeps only the first; never twice")
	var wide := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {&"passive_slots": 3}, [SENTINEL, &"junk", SENTINEL, WARDEN])
	check(wide.equipped_passives() == [SENTINEL, WARDEN], "junk ignored, duplicates once")
	var only := _rich({GUN: 20})
	_own_sentinel(only)
	PassiveRules.equip(only, SCATTER, 0, SENTINEL)
	var single := TreeRules.build_for(only, SCATTER) as TreeBuild
	check(single.equipped_passives() == [SENTINEL] and is_equal_approx(single.damage_multiplier(), 1.0),
		"owning / equipping it adds no weapon stat to the Scattergunner")
	check((TreeRules.build_for(only, GUN) as TreeBuild).equipped_passives().is_empty(), "the owner without equipment gets nothing")
