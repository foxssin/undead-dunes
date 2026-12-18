extends SceneTree

# ---------------------------------------------------------------------------
# HEALTH DAMAGE CORE: player health, the x100 enemy-health unit and explicit
# hostile profiles (docs/ARCHITECTURE.md "Player health and damage") WITHOUT
# gameplay scenes. Headless.
#
#   vitality   RunState.apply_player_hit: 100/100 start, damage-only hits,
#              infecting hits (HP AND infection, Cures first), worsening only
#              by infecting hits, the lethal HP priority (no Cure, no episode,
#              no penalty), natural expiry stays an infection death, the
#              fatal penalty stays HIT_FATAL, the no-op profile, invalid /
#              non-finite damage, the ended run, the legacy register_hit()
#   heal       heal_hp: +25 capped, full / dead / ended / invalid gain 0,
#              never touches infection, Cures or immunity; no regeneration
#   immunity   ONE global immunity for HP and infection, Scar Armour and the
#              blessing addition exactly once, the ward replacement, arrival
#              protection blocks HP too, unchanged shrinking episodes
#   snapshot   version 8 round trip; versions 1..7 restore healthy at 100;
#              non-finite / non-number hp rejects the whole restore (nothing
#              changes); overflow clamps; alive with 0 HP rejects; a health
#              defeat restores at 0; a legacy lost run is an infection death
#   scale      the x100 PARITY PROOF: golden rows with the documented OLD
#              values and NEW = OLD x 100 for every enemy / elite / boss /
#              rescue base, every weapon, both passives, the chain floor and
#              the death epsilon, plus hits-to-kill / tick equality computed
#              with the real death rule, the chain falloff, Execution and the
#              Ultimate D multiples (never double-scaled)
#   profiles   every approved hostile attack key with its exact hp_damage /
#              infects in the SHIPPED data; script defaults are harmless; the
#              AttackContext freezes the profile (writes refused, describe()
#              golden keys unchanged), affects_player, the pool's launch
#              profile from the module data (never an invented default; only
#              a genuine bool true infects / is interceptable)
# Boundary rules: the player dies at ACTUAL zero HP (a 0.0001 HP remainder is
# alive and healable); profile_context compiles (explicit bool typing);
# positive / negative controls in heal, immunity, scale, profiles, medkit and
# oasis; minima = full counts.
#   medkit     MedkitDropModel: one roll per token (bounded ring), 4 per area,
#              8 areas, refusals counted, nearest erase-first, radius /
#              vertical tolerance, area isolation, close; the controller's own
#              salted stream, exactly ONE draw per roll, the fractional 0.5 %
#              rule (never truncated)
#   oasis      Mend Wounds: not offered at full health (a full-health draw is
#              IDENTICAL with and without the option: same cards, same RNG
#              state), offered when wounded, heals min(25, missing), a stale
#              card at full health is refused and greyed (no consumption)
#   texts      every new source message exists in EN / DE / PL
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". Summary:
# "HEALTH DAMAGE CORE checks=N failures=M sections=K/9".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/health_damage_core.gd
# The persistence leases are taken first; the real input / locale / audio /
# progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const HealthScale := preload("res://scripts/combat/health_scale.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const MedkitModel := preload("res://scripts/medkits/medkit_drop_model.gd")
const MedkitArt := preload("res://scripts/medkits/medkit_art.gd")
const MeleeAttack := preload("res://scripts/definitions/melee_attack.gd")
const FleshAttack := preload("res://scripts/definitions/flesh_throw_attack.gd")
const SpitAttack := preload("res://scripts/definitions/spit_attack.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
# Node-derived production scripts: loaded at runtime only.
const ENEMY_SCRIPT := "res://scripts/enemies/enemy.gd"
const MEDKIT_CONTROLLER := "res://scripts/medkits/medkit_drop_controller.gd"
const COIN_CONTROLLER := "res://scripts/coins/coin_drop_controller.gd"
const HOSTILE_POOL := "res://scripts/combat/hostile_projectiles.gd"
const RUN_RULES := "res://data/run/standard_run_rules.tres"
const OASIS_RULES := "res://data/run/standard_oasis_reward_rules.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Full-count minima: every minimum equals the section's FULL, unconditional
# check count (never lowered), so an aborted section can never pass short.
# Expected summary:
# "HEALTH DAMAGE CORE checks=252 failures=0 sections=9/9" (251 + teardown).
const SECTION_MINIMUMS := {"vitality": 44, "heal": 14, "immunity": 11, "snapshot": 19, "scale": 63, "profiles": 42,
	"medkit": 29, "oasis": 15, "texts": 14}
# The HUD health line's neutral message key (run_hud.gd renders it).
const HEALTH_LINE_KEY := "shared.health_hp_max"
# THE PARITY TABLE (docs/ARCHITECTURE.md "Enemy health unit x100"): every
# legacy enemy health in points (OLD) and its required NEW value (OLD x 100).
const ENEMY_HEALTH_OLD := {
	"res://data/enemies/walker.tres": 1, "res://data/enemies/runner.tres": 1, "res://data/enemies/jackal.tres": 2,
	"res://data/enemies/scarab.tres": 3, "res://data/enemies/carrion_vulture.tres": 4,
	"res://data/enemies/bloated.tres": 5, "res://data/enemies/burrowing_scorpion.tres": 5,
	"res://data/enemies/tank.tres": 6, "res://data/enemies/thirsting_saint.tres": 150,
	"res://data/enemies/dune_abomination.tres": 180, "res://data/enemies/gravebound_pursuer.tres": 900,
}
const WEAPON_DAMAGE_OLD := {"res://data/weapons/pistol.tres": 1.0, "res://data/weapons/saber.tres": 2.0,
	"res://data/weapons/shotgun.tres": 5.0}
# The user-approved hostile profiles (per attack key: hp_damage, infects).
const MELEE_PROFILES := {
	"res://data/enemies/walker.tres": [&"walker_melee", 25.0, true],
	"res://data/enemies/runner.tres": [&"runner_double_claw", 20.0, true],
	"res://data/enemies/tank.tres": [&"tank_arm_slam", 45.0, true],
	"res://data/enemies/scarab.tres": [&"scarab_bite", 15.0, false],
}
const HAZARD_PROFILES := {
	"res://data/hazards/boss_slam.tres": [&"abomination_plague_slam", 40.0, false],
	"res://data/hazards/boss_pulse.tres": [&"abomination_slam_pulse", 30.0, false],
	"res://data/hazards/saint_pool.tres": [&"saint_weeping_pool", 30.0, false],
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var death_epsilon := 0.0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


# ---------------------------------------------------- message key helpers --
# Stored text is a stable neutral KEY; localization/en.po msgstr is the
# authoritative English. Every check keeps its own independent English literal.

func _po_entries(language: String) -> Dictionary:
	# One shipped PO file as written on disk: "context\u0004key" -> msgstr
	# (header skipped). Parsed from the file, so the in-memory legacy English
	# aliases never count as catalog entries.
	var result := {}
	var entry := {}
	var field := ""
	var lines := FileAccess.get_file_as_string("res://localization/%s.po" % language).split("\n")
	lines.append("")
	for raw_line: String in lines:
		var line := raw_line.strip_edges()
		if line.begins_with("#"):
			continue
		if line.is_empty() or ((line.begins_with("msgctxt ") or line.begins_with("msgid ")) and entry.has("msgstr")):
			if entry.has("msgstr") and not String(entry.get("msgid", "")).is_empty():
				result[String(entry.get("msgctxt", "")) + "\u0004" + String(entry["msgid"])] = String(entry["msgstr"])
			entry = {}
			field = ""
			if line.is_empty():
				continue
		for field_name: String in ["msgctxt", "msgid", "msgstr"]:
			if line.begins_with(field_name + " "):
				field = field_name
				entry[field] = ""
				line = line.substr(field_name.length() + 1).strip_edges()
				break
		if not field.is_empty() and line.length() >= 2 and line.begins_with("\"") and line.ends_with("\""):
			entry[field] = String(entry[field]) + line.substr(1, line.length() - 2).c_unescape()
	return result


func _po_catalogs() -> Dictionary:
	# en / de / pl entries as written on disk.
	var catalogs := {}
	for language: String in ["en", "de", "pl"]:
		catalogs[language] = _po_entries(language)
	return catalogs


func _po_has(catalogs: Dictionary, language: String, english: String, context: String = "", translated: bool = false) -> bool:
	# true when en.po holds at least one neutral key (in `context`) whose msgstr
	# is exactly `english`, and `language` carries EVERY such key in the same
	# context with a non-empty msgstr keeping the English placeholders
	# (`translated`: DE / PL must also differ from the English text).
	var english_catalog: Dictionary = catalogs.get("en", {})
	var catalog: Dictionary = catalogs.get(language, {})
	var found := false
	for slot: String in english_catalog:
		var key := slot.get_slice("\u0004", 1)
		if slot.get_slice("\u0004", 0) != context or String(english_catalog[slot]) != english or key == english \
				or not LocText.is_key(key, context):
			continue
		found = true
		var text := String(catalog.get(slot, ""))
		if text.is_empty() or LocText.placeholders(text) != LocText.placeholders(english) \
				or (translated and language != "en" and text == english):
			return false
	return found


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
	death_epsilon = float((load(ENEMY_SCRIPT) as GDScript).get_script_constant_map().get("DEATH_EPSILON", -1.0))
	begin_section("vitality")
	_test_vitality()
	end_section()
	begin_section("heal")
	_test_heal()
	end_section()
	begin_section("immunity")
	_test_immunity()
	end_section()
	begin_section("snapshot")
	_test_snapshot()
	end_section()
	begin_section("scale")
	_test_scale()
	end_section()
	begin_section("profiles")
	_test_profiles()
	end_section()
	begin_section("medkit")
	_test_medkit()
	end_section()
	begin_section("oasis")
	_test_oasis()
	end_section()
	begin_section("texts")
	_test_texts()
	end_section()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("HEALTH DAMAGE CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func fresh() -> RunState:
	return RunState.new(load(RUN_RULES) as RunRules)


# --------------------------------------------------------------- vitality --

func _test_vitality() -> void:
	var state := fresh()
	check(near(state.max_hp, 100.0) and near(state.hp, 100.0) and state.is_alive() and not state.needs_healing(),
		"every run starts at 100 / 100 HP (no armour, no regeneration)")
	check(near((load(RUN_RULES) as RunRules).sanitized().player_max_hp, 100.0)
		and near((load(RUN_RULES) as RunRules).sanitized().medkit_heal_hp, 25.0)
		and is_equal_approx((load(RUN_RULES) as RunRules).sanitized().medkit_drop_percent, 0.5),
		"the shipped vitality rules: 100 HP, 25 HP kits, 0.5 %")
	for path: String in ["res://data/characters/gunslinger.tres", "res://data/characters/scattergunner.tres",
			"res://data/characters/desert_reaper.tres"]:
		check(ResourceLoader.exists(path) and near(fresh().max_hp, 100.0), "%s: the same 100 max HP (Step 8 differentiates)" % path.get_file())
	# Damage only (a non-infecting profile).
	var result := state.apply_player_hit(25.0, false)
	check(result == RunState.HIT_DAMAGED and near(state.hp, 75.0), "a 25 HP non-infecting hit: HIT_DAMAGED, 75 HP left")
	check(not state.is_infected() and state.infection_episode == 0 and state.cures == 0, "no infection, no episode, no Cure use")
	check(near(state.immunity_remaining, 2.0) and state.hits_taken == 1, "the ONE global immunity (2 s) and one accepted hit")
	check(state.apply_player_hit(25.0, false) == RunState.HIT_IMMUNE and near(state.hp, 75.0) and state.hits_ignored == 1,
		"inside the immunity: refused, nothing changes")
	check(state.apply_player_hit(25.0, true) == RunState.HIT_IMMUNE and not state.is_infected(),
		"an infecting hit inside the immunity changes nothing either (one shared timer)")
	state.immunity_remaining = 0.0
	# The no-op profile.
	var hits := state.hits_taken
	check(state.apply_player_hit(0.0, false) == RunState.HIT_NONE and state.hits_taken == hits and near(state.immunity_remaining, 0.0),
		"a profile that does nothing is no hit (no immunity, no statistic)")
	# Invalid / non-finite damage never heals and never invents damage.
	check(state.apply_player_hit(NAN, false) == RunState.HIT_NONE and near(state.hp, 75.0), "NaN damage without infection: no hit")
	check(state.apply_player_hit(-40.0, false) == RunState.HIT_NONE and near(state.hp, 75.0), "negative damage never heals")
	check(state.apply_player_hit(INF, false) == RunState.HIT_NONE and near(state.hp, 75.0), "INF damage is invalid: no hit")
	check(near(RunState.sanitized_hp_damage(5000.0), RunState.MAX_HIT_HP_DAMAGE) and near(RunState.sanitized_hp_damage(-1.0), 0.0),
		"one hit's damage is bounded (0..MAX_HIT_HP_DAMAGE)")
	# Infecting hit with a carried Cure: HP damage AND the Cure stops the infection.
	state.cures = 1
	result = state.apply_player_hit(15.0, true)
	check(result == RunState.HIT_CURED and near(state.hp, 60.0) and state.cures == 0 and state.cures_used == 1,
		"infecting hit + carried Cure: the HP damage lands, the Cure is used (HIT_CURED)")
	check(not state.is_infected() and state.infection_episode == 0, "the Cure stopped the infection: no episode")
	state.immunity_remaining = 0.0
	# A new infection.
	result = state.apply_player_hit(15.0, true)
	check(result == RunState.HIT_INFECTED and near(state.hp, 45.0) and state.is_infected() and state.infection_episode == 1,
		"infecting hit without a Cure: HP damage and a new infection (episode 1)")
	check(near(state.infection_remaining, 30.0) and near(state.infection_duration, 30.0), "the first episode is 30 s")
	state.immunity_remaining = 0.0
	# A non-infecting hit while infected leaves the timer alone.
	var remaining := state.infection_remaining
	result = state.apply_player_hit(10.0, false)
	check(result == RunState.HIT_DAMAGED and near(state.hp, 35.0) and near(state.infection_remaining, remaining)
		and state.infection_episode == 1 and state.cures == 0,
		"a non-infecting hit while infected: HP only (timer, episode and Cures unchanged)")
	state.immunity_remaining = 0.0
	# An infecting hit while infected costs the 5 s penalty.
	result = state.apply_player_hit(10.0, true)
	check(result == RunState.HIT_WORSENED and near(state.hp, 25.0) and near(state.infection_remaining, remaining - 5.0),
		"an infecting hit while infected: HP and the 5 s penalty (HIT_WORSENED)")
	# The natural countdown end stays an INFECTION death.
	var expiring := fresh()
	expiring.apply_player_hit(10.0, true)
	check(expiring.advance(31.0) == RunState.TICK_EXPIRED and expiring.expired and expiring.defeat_reason == RunState.DEFEAT_INFECTION
		and near(expiring.hp, 90.0) and not expiring.is_health_defeat(), "the natural countdown end is an infection death (HP untouched)")
	check(expiring.apply_player_hit(10.0, true) == RunState.HIT_ENDED and near(expiring.hp, 90.0), "a lost run accepts no hit")
	# The infection penalty emptying the countdown stays HIT_FATAL (legacy &"hit").
	var penalty := fresh()
	penalty.apply_player_hit(10.0, true)
	penalty.infection_remaining = 3.0
	penalty.immunity_remaining = 0.0
	check(penalty.apply_player_hit(10.0, true) == RunState.HIT_FATAL and penalty.defeat_reason == RunState.DEFEAT_HIT
		and near(penalty.hp, 80.0), "a fatal infection penalty with HP left: HIT_FATAL (the legacy hit death)")
	# LETHAL PRIORITY: HP death wins over a fatal penalty.
	var both := fresh()
	both.apply_player_hit(10.0, true)
	both.hp = 10.0
	both.infection_remaining = 3.0
	both.immunity_remaining = 0.0
	result = both.apply_player_hit(15.0, true)
	check(result == RunState.HIT_KILLED and both.defeat_reason == RunState.DEFEAT_HEALTH and near(both.hp, 0.0),
		"HP and penalty both fatal: the HEALTH death is the unambiguous cause")
	check(near(both.infection_remaining, 0.0) and both.infection_episode == 1 and both.expired and both.is_health_defeat(),
		"no penalty, no new episode, terminal")
	# A lethal infecting hit while healthy with a carried Cure keeps the Cure.
	var cured := fresh()
	cured.cures = 1
	cured.hp = 12.0
	result = cured.apply_player_hit(15.0, true)
	check(result == RunState.HIT_KILLED and cured.cures == 1 and cured.cures_used == 0 and cured.infection_episode == 0
		and not cured.infected, "a lethal infecting hit consumes NO Cure and starts no infection / episode")
	check(not cured.mutations.has_pending_choice(), "and no mutation milestone")
	# Exactly lethal (float safety).
	var exact := fresh()
	exact.hp = 15.0
	check(exact.apply_player_hit(15.0, false) == RunState.HIT_KILLED and near(exact.hp, 0.0), "exactly lethal damage kills")
	var survive := fresh()
	survive.hp = 15.0001
	check(survive.apply_player_hit(15.0, false) == RunState.HIT_DAMAGED and survive.hp > 0.0, "one ten-thousandth left survives")
	check(exact.apply_player_hit(5.0, false) == RunState.HIT_ENDED, "after the health death: HIT_ENDED")
	# The legacy pure-model helper is apply_player_hit(0, true) exactly.
	var legacy := fresh()
	check(legacy.register_hit() == RunState.HIT_INFECTED and near(legacy.hp, 100.0) and legacy.infection_episode == 1,
		"register_hit() is the legacy infection-only helper (no HP damage)")
	legacy.immunity_remaining = 0.0
	check(legacy.register_hit() == RunState.HIT_WORSENED and near(legacy.infection_remaining, 25.0), "legacy worsening unchanged")
	# Episodes shrink only for infections that START.
	var episodes := fresh()
	for index in range(1, 12):
		episodes.immunity_remaining = 0.0
		episodes.hp = 100.0
		check(episodes.apply_player_hit(10.0, true) == RunState.HIT_INFECTED
			and near(episodes.infection_duration, maxf(5.0, 30.0 - 3.0 * float(index - 1))), "episode %d: %.0f s" % [index,
			maxf(5.0, 30.0 - 3.0 * float(index - 1))])
		episodes.collect_cure()


# ------------------------------------------------------------------- heal --

func _test_heal() -> void:
	var state := fresh()
	check(near(state.heal_hp(25.0), 0.0) and near(state.hp, 100.0), "at full health a heal gains nothing")
	state.apply_player_hit(40.0, false)
	check(near(state.heal_hp(25.0), 25.0) and near(state.hp, 85.0) and state.hp_heals == 1, "+25 HP when 40 are missing")
	check(near(state.heal_hp(25.0), 15.0) and near(state.hp, 100.0), "capped at the maximum (+15 of 25)")
	check(near(state.heal_hp(25.0), 0.0) and state.hp_heals == 2, "full again: nothing")
	state.hp = 50.0
	check(near(state.heal_hp(NAN), 0.0) and near(state.heal_hp(-5.0), 0.0) and near(state.heal_hp(0.0), 0.0) and near(state.hp, 50.0),
		"invalid heals change nothing")
	state.immunity_remaining = 0.0
	state.apply_player_hit(5.0, true)
	var infected_remaining := state.infection_remaining
	var immunity := state.immunity_remaining
	state.cures = 0
	check(state.heal_hp(25.0) > 0.0 and state.is_infected() and near(state.infection_remaining, infected_remaining)
		and near(state.immunity_remaining, immunity) and state.cures == 0, "a heal never cures, never grants immunity, never touches Cures")
	check(state.collect_cure() == RunState.PICKUP_HEALED and near(state.hp, 70.0), "a Cure heals the infection but NO health")
	var dead := fresh()
	dead.hp = 5.0
	dead.apply_player_hit(10.0, false)
	check(near(dead.heal_hp(25.0), 0.0) and near(dead.hp, 0.0) and dead.expired, "0 HP: healing never revives")
	var lost := fresh()
	lost.hp = 50.0
	lost.apply_player_hit(10.0, true)
	lost.advance(40.0)
	check(lost.expired and near(lost.heal_hp(25.0), 0.0), "a lost run cannot be healed")
	var regen := fresh()
	regen.hp = 40.0
	for step in range(200):
		regen.advance(0.5)
	check(near(regen.hp, 40.0), "no passive regeneration over 100 s of play")
	# Boundary controls: non-finite / oversized heals, the full-health tolerance
	# and a tiny positive remainder (alive at actual > 0 HP) can be healed.
	var bounded := fresh()
	bounded.hp = 50.0
	check(near(bounded.heal_hp(INF), 0.0) and near(bounded.hp, 50.0) and bounded.hp_heals == 0,
		"an infinite heal changes nothing (no heal counted)")
	check(near(bounded.heal_hp(5000.0), 50.0) and near(bounded.hp, 100.0) and near(bounded.hp_healed, 50.0),
		"an oversized finite heal is capped at the missing 50 HP")
	var almost := fresh()
	almost.hp = 100.0 - RunState.FULL_HP_EPSILON * 0.5
	var slightly := fresh()
	slightly.hp = 99.9
	check(not almost.needs_healing() and near(almost.heal_hp(25.0), 0.0) and slightly.needs_healing()
		and near(slightly.heal_hp(25.0), 0.1) and near(slightly.hp, 100.0),
		"full-health tolerance: a float remainder is full, 0.1 HP missing is healed")
	var sliver := fresh()
	sliver.hp = 15.0001
	sliver.apply_player_hit(15.0, false)
	check(sliver.is_alive() and not sliver.expired and sliver.needs_healing() and near(sliver.heal_hp(25.0), 25.0)
		and sliver.hp > 25.0, "a sliver of HP left is alive and can be healed (death only at actual zero)")


# --------------------------------------------------------------- immunity --

func _test_immunity() -> void:
	var state := fresh()
	state.apply_player_hit(10.0, false)
	check(near(state.immunity_remaining, 2.0), "a damage-only hit grants the normal 2 s")
	state.advance(1.0)
	check(state.apply_player_hit(10.0, true) == RunState.HIT_IMMUNE and near(state.hp, 90.0) and not state.is_infected(),
		"the SAME timer blocks the infection and the HP")
	state.advance(1.0)
	check(state.apply_player_hit(10.0, true) == RunState.HIT_INFECTED, "after 2 s the next hit lands")
	var armoured := fresh()
	armoured.mutations.restore_snapshot({"version": 2, "owned": ["scar_armour"]})
	armoured.set_blessing_hit_immunity_add(1.0)
	armoured.apply_player_hit(10.0, false)
	check(near(armoured.immunity_remaining, 4.0), "Scar Armour +1 s and Kept Lantern +1 s apply exactly once (2 + 1 + 1)")
	armoured.immunity_remaining = 0.0
	armoured.apply_player_hit(10.0, true)
	armoured.immunity_remaining = 0.0
	var before := armoured.infection_remaining
	armoured.apply_player_hit(10.0, true)
	check(near(armoured.infection_remaining, before - 3.0), "Scar Armour's penalty offset still applies to infecting hits (5 - 2)")
	armoured.immunity_remaining = 0.0
	before = armoured.infection_remaining
	armoured.apply_player_hit(10.0, false)
	check(near(armoured.infection_remaining, before), "a damage-only hit never costs penalty seconds")
	var ward := fresh()
	ward.apply_player_hit(10.0, false)
	check(near(ward.extend_hit_immunity(4.0), 4.0), "the ward value replaces the normal immunity (max, never added)")
	var arrived := fresh()
	arrived.grant_arrival_protection(3.0)
	check(arrived.apply_player_hit(30.0, false) == RunState.HIT_IMMUNE and near(arrived.hp, 100.0),
		"arrival protection blocks HP damage too (the same immunity)")
	var timeline := fresh()
	timeline.apply_player_hit(10.0, false)
	timeline.advance(0.5)
	check(near(timeline.immunity_remaining, 1.5) and near(timeline.hp, 90.0), "the immunity counts down with play time only")
	# Boundary controls: the bookkeeping of refused hits and the no-op profile.
	var taken := timeline.hits_taken
	var ignored := timeline.hits_ignored
	check(timeline.apply_player_hit(25.0, false) == RunState.HIT_IMMUNE and timeline.hits_taken == taken
		and timeline.hits_ignored == ignored + 1 and near(timeline.hp, 90.0) and near(timeline.immunity_remaining, 1.5),
		"an immune hit is only counted as ignored: no HP, no stat, no timer refresh")
	var noop := fresh()
	check(noop.apply_player_hit(0.0, false) == RunState.HIT_NONE and near(noop.immunity_remaining, 0.0)
		and noop.hits_taken == 0 and noop.hits_ignored == 0, "a 0 HP non-infecting profile grants no immunity and counts nothing")


# --------------------------------------------------------------- snapshot --

func _test_snapshot() -> void:
	var state := fresh()
	state.apply_player_hit(35.0, true)
	var snapshot := state.to_snapshot()
	check(int(snapshot.get("version", 0)) == 8 and RunState.SNAPSHOT_VERSION == 8, "the snapshot is version 8")
	check(near(float(snapshot.get("hp", -1.0)), 65.0) and near(float(snapshot.get("max_hp", -1.0)), 100.0)
		and near(float(snapshot.get("hp_damage_taken", -1.0)), 35.0), "version 8 carries hp / max_hp / statistics")
	var copy := fresh()
	check(copy.restore_snapshot(snapshot) and near(copy.hp, 65.0) and copy.is_infected(), "a v8 snapshot round-trips")
	for version in [1, 2, 3, 4, 5, 6, 7]:
		var legacy := snapshot.duplicate(true)
		legacy["version"] = version
		legacy.erase("hp")
		legacy.erase("max_hp")
		var restored := fresh()
		check(restored.restore_snapshot(legacy) and near(restored.hp, 100.0) and restored.defeat_reason == RunState.DEFEAT_NONE,
			"a valid v%d snapshot without HP restores HEALTHY at 100" % version)
	var lost_legacy := {"version": 7, "expired": true, "infected": true, "infection_episode": 2}
	var lost := fresh()
	check(lost.restore_snapshot(lost_legacy) and lost.expired and lost.defeat_reason == RunState.DEFEAT_INFECTION,
		"a lost legacy run restores as an infection death")
	var guard := fresh()
	guard.apply_player_hit(20.0, false)
	for bad: Variant in [NAN, INF, "80", null]:
		var broken := snapshot.duplicate(true)
		broken["hp"] = bad
		check(not guard.restore_snapshot(broken) and near(guard.hp, 80.0), "hp = %s rejects the whole restore (nothing changes)" % str(bad))
	var overflow := snapshot.duplicate(true)
	overflow["hp"] = 1.0e9
	check(guard.restore_snapshot(overflow) and near(guard.hp, 100.0), "an overflowing hp is clamped to the live maximum")
	var zero := snapshot.duplicate(true)
	zero["hp"] = 0.0
	zero["expired"] = false
	check(not guard.restore_snapshot(zero), "alive with 0 HP is contradictory: refused")
	var killed := fresh()
	killed.hp = 5.0
	killed.apply_player_hit(10.0, false)
	var dead_copy := fresh()
	check(dead_copy.restore_snapshot(killed.to_snapshot()) and dead_copy.is_health_defeat() and near(dead_copy.hp, 0.0),
		"a health defeat restores at 0 HP")
	var raised := snapshot.duplicate(true)
	raised["max_hp"] = 500.0
	raised["hp"] = 300.0
	var capped := fresh()
	check(capped.restore_snapshot(raised) and near(capped.max_hp, 100.0) and near(capped.hp, 100.0),
		"the informational max_hp never raises the live maximum")


# ------------------------------------------------------------------ scale --

func _kills_after(health: float, damage: float, epsilon: float) -> int:
	# The REAL death rule of enemy.gd (_resolve_hit): health = max(0, h - d);
	# dead once health <= DEATH_EPSILON. Returns the hits needed (bounded).
	var left := health
	for hit in range(1, 100001):
		left = maxf(0.0, left - damage)
		if left <= epsilon:
			return hit
	return -1


func _test_scale() -> void:
	check(near(HealthScale.UNIT, 100.0) and near(HealthScale.from_legacy(1.0 / 3.0), 100.0 / 3.0)
		and near(HealthScale.to_legacy(250.0), 2.5), "HealthScale: UNIT 100, exact conversions both ways")
	check(near(death_epsilon, HealthScale.LEGACY_DEATH_EPSILON * HealthScale.UNIT) and near(death_epsilon, 0.1),
		"Enemy.DEATH_EPSILON is the legacy 0.001 x 100 (boundary hits kill in the same cases)")
	check(near(AttackPayload.CHAIN_DAMAGE_FLOOR, 1.0 * HealthScale.UNIT), "the chain floor is the legacy 1.0 x 100")
	check(HealthScale.display_amount(75.0) == "75" and HealthScale.display_amount(100.0 / 3.0) == "33.3"
		and HealthScale.display_amount(NAN) == "0", "display rounding only (the model keeps fractions)")
	# GOLDEN ROWS: OLD (documented legacy) and NEW = OLD x 100.
	for path: String in ENEMY_HEALTH_OLD:
		var definition := load(path) as EnemyDefinition
		var old_value := int(ENEMY_HEALTH_OLD[path])
		check(definition != null and definition.max_health == old_value * 100,
			"%s: max_health OLD %d -> NEW %d" % [path.get_file(), old_value, old_value * 100])
	check(EnemyDefinition.new().max_health == 100, "the EnemyDefinition default is one legacy point (100)")
	for path: String in WEAPON_DAMAGE_OLD:
		var weapon := load(path) as WeaponDefinition
		var old_damage := float(WEAPON_DAMAGE_OLD[path])
		check(weapon != null and near(weapon.damage, old_damage * 100.0),
			"%s: damage OLD %.1f -> NEW %.1f" % [path.get_file(), old_damage, old_damage * 100.0])
	check(near(WeaponDefinition.new().damage, 100.0) and near(AttackPayload.new().damage, 100.0) and near(WeaponStats.new().damage, 100.0),
		"defaults: one legacy point = 100 (weapon, payload, stats)")
	check(near(WardenRules.BASE_DAMAGE, 0.5 * 100.0) and WardenRules.RANK_TWO_DAMAGE == 100.0 / 3.0,
		"Warden Blades OLD 0.5 / 1/3 -> NEW 50 / 100/3 (exact float)")
	check(near(SentinelRules.BASE_DAMAGE, 0.5 * 100.0) and near(SentinelRules.RANK_THREE_DAMAGE, 0.25 * 100.0),
		"Sentinel Revolvers OLD 0.5 / 0.25 -> NEW 50 / 25")
	# Hits-to-kill parity with the real death rule (OLD unit vs NEW unit).
	var pairs := [
		["Pistol vs Walker", 1.0, 1.0], ["Pistol vs Tank", 1.0, 6.0], ["Saber vs Tank", 2.0, 6.0],
		["Shotgun volley vs Bloated", 5.0, 5.0], ["Heavy Rounds I vs Tank", 1.25, 6.0], ["Heavy Rounds II vs Tank", 1.5, 6.0],
		["Warden base vs Walker", 0.5, 1.0], ["Warden II vs Walker", 1.0 / 3.0, 1.0], ["Sentinel III vs Walker", 0.25, 1.0],
		["Split Shot pellet vs Scarab", 1.0 / 3.0, 3.0], ["Extra Pellets pellet vs Vulture", 6.0 / 7.0, 4.0],
		["Pistol vs Abomination", 1.0, 180.0], ["Shotgun vs Pursuer", 5.0, 900.0], ["Saber vs Saint", 2.0, 150.0],
		["Elite x1.75 Tank vs Pistol", 1.0, 6.0 * 1.75], ["Rescue x2 Tank vs Saber", 2.0, 6.0 * 2.0],
		["Stage x1.6 Abomination vs Shotgun", 5.0, 180.0 * 1.6], ["Bleed tick 0.2 vs Walker", 0.2, 1.0],
	]
	for row: Array in pairs:
		var old_hits := _kills_after(float(row[2]), float(row[1]), HealthScale.LEGACY_DEATH_EPSILON)
		var new_hits := _kills_after(float(row[2]) * 100.0, float(row[1]) * 100.0, death_epsilon)
		check(old_hits > 0 and old_hits == new_hits, "%s: %d hits OLD == %d hits NEW" % [String(row[0]), old_hits, new_hits])
	# Chain falloff parity (AttackPayload.hit_damage, the ONE damage formula).
	var legacy_payload := AttackPayload.new()
	legacy_payload.damage = 250.0
	check(near(legacy_payload.hit_damage(null, false, 0.6), 190.0), "chain falloff: Heavy Rounds 250 keep 0.6 -> 190 (legacy 1.9)")
	legacy_payload.damage = 100.0
	check(near(legacy_payload.hit_damage(null, false, 0.6), 100.0), "a base pistol keeps its 100 through any chain (legacy 1.0)")
	legacy_payload.damage = 100.0 / 3.0
	check(near(legacy_payload.hit_damage(null, false, 0.5), 100.0 / 3.0), "a sub-floor Split Shot share is never raised")
	legacy_payload.crit_multiplier = 2.0
	check(near(legacy_payload.hit_damage(null, true), 200.0 / 3.0), "crits multiply (never an absolute)")
	# Ultimates are multiples of D: never double-scaled.
	var pistol_stats := WeaponStats.build(load("res://data/weapons/pistol.tres") as WeaponDefinition, {}, [])
	check(pistol_stats != null and near(pistol_stats.damage, 100.0), "the live Pistol stats deal 100")
	check(UltimateCatalog.tuning(UltimateCatalog.LAST_HARVEST).has("damage_d")
		and near(float(UltimateCatalog.tuning(UltimateCatalog.LAST_HARVEST)["damage_d"]), 2.0),
		"Ultimate damage stays a multiple of D (2 D), so it scales with D once")
	# Fractions and relative values are NOT multiplied.
	var heavy := load("res://data/upgrades/heavy_rounds.tres") as UpgradeDefinition
	check(heavy != null and str(heavy.get("rank_values")).contains("1.25"), "upgrade multipliers stay relative (x1.25)")
	var director := (load("res://data/run/standard_director_rules.tres") as DirectorRules).sanitized()
	check(near(director.elite_health_multiplier, 1.75) and near(director.health_quantum, 0.25), "director multipliers unchanged")
	check(near((load(RUN_RULES) as RunRules).sanitized().rescue_health_multiplier, 2.0), "rescue multiplier unchanged (x2)")
	var tuning := (load("res://data/bosses/gravebound_pursuer_tuning.tres") as PursuerTuning).sanitized()
	check(near(tuning.phase2_health_fraction, 0.5), "phase-2 health FRACTION unchanged (0.5)")
	check(near((load("res://data/weapons/pistol.tres") as WeaponDefinition).pierce_damage_keep, 0.6), "pierce keep unchanged")
	# The NEW player HP unit is separate: hostile profiles are never x100.
	check(near((MeleeAttack.new().sanitized() as Resource).get("hp_damage"), 0.0)
		and near(float(((load("res://data/enemies/tank.tres") as EnemyDefinition).melee_attack.call("sanitized") as Resource).get("hp_damage")), 45.0),
		"the hostile profiles are player HP (Tank 45), never multiplied by the enemy unit")
	# Boundary controls: the remaining migrated defaults, more golden kill rows
	# and a negative control proving the parity rows detect a wrong scale.
	check(near(HealthScale.DEATH_EPSILON, death_epsilon), "HealthScale.DEATH_EPSILON and Enemy.DEATH_EPSILON are the same 0.1")
	var enemy_script := load(ENEMY_SCRIPT) as GDScript
	var enemy_probe := enemy_script.new() as Node
	check(enemy_probe != null and near(float(enemy_probe.get(&"max_health")), 100.0) and near(float(enemy_probe.get(&"health")), 100.0),
		"Enemy max_health / health default: one legacy point = 100")
	enemy_probe.free()
	var take_hit_default := -1.0
	for method: Dictionary in enemy_script.get_script_method_list():
		if StringName(method.get("name", &"")) == &"take_hit" and not (method.get("default_args", []) as Array).is_empty():
			take_hit_default = float((method["default_args"] as Array)[0])
	check(near(take_hit_default, 100.0), "Enemy.take_hit's default amount is one legacy point (100), not 1")
	var payload_defaults := AttackPayload.new()
	var stats_defaults := WeaponStats.new()
	check(near(payload_defaults.near_damage, 100.0) and near(payload_defaults.far_damage, 100.0)
		and near(stats_defaults.near_damage, 100.0) and near(stats_defaults.far_damage, 100.0),
		"near / far damage defaults (payload and stats) are 100")
	check(near(WeaponStats.HARD_MAX_EXECUTE_THRESHOLD, 0.75) and near(WeaponStats.HARD_MAX_BLEED_FRACTION, 1.0)
		and near(WeaponStats.HARD_MAX_EXECUTE_MULT, 3.0), "Execution threshold / bleed fraction / multiplier caps stay relative")
	check(near(float(enemy_script.get_script_constant_map().get("BLEED_TICK_INTERVAL", -1.0)), 0.5),
		"the bleed tick frequency is unchanged (0.5 s): tick counts stay equal")
	var extra_pairs := [
		["Pistol vs Jackal", 1.0, 2.0], ["Saber vs Scarab", 2.0, 3.0], ["Bleed tick 0.2 vs Elite Tank", 0.2, 6.0 * 1.75],
		["Chain floor 1.0 vs Bloated", 1.0, 5.0],
	]
	for row: Array in extra_pairs:
		var old_count := _kills_after(float(row[2]), float(row[1]), HealthScale.LEGACY_DEATH_EPSILON)
		var new_count := _kills_after(float(row[2]) * 100.0, float(row[1]) * 100.0, death_epsilon)
		check(old_count > 0 and old_count == new_count, "%s: %d hits OLD == %d hits NEW" % [String(row[0]), old_count, new_count])
	# NEGATIVE CONTROL: a one-sided (health only) or double (damage x 10000)
	# scale changes the hit count, so the rows above really detect mistakes.
	var legacy_tank := _kills_after(6.0, 1.0, HealthScale.LEGACY_DEATH_EPSILON)
	check(legacy_tank == 6 and _kills_after(600.0, 1.0, death_epsilon) != legacy_tank
		and _kills_after(600.0, 10000.0, death_epsilon) != legacy_tank,
		"one-sided or double scaling would change Pistol vs Tank (6 hits): the parity rows are sensitive")


# --------------------------------------------------------------- profiles --

func _test_profiles() -> void:
	for path: String in MELEE_PROFILES:
		var row: Array = MELEE_PROFILES[path]
		var module: Resource = (load(path) as EnemyDefinition).melee_attack.call("sanitized")
		check(StringName(module.get("attack_key")) == row[0] and near(float(module.get("hp_damage")), float(row[1]))
			and bool(module.get("infects")) == bool(row[2]), "%s: %s %.0f HP infects=%s" % [path.get_file(), String(row[0]),
			float(row[1]), str(row[2])])
	var walker := load("res://data/enemies/walker.tres") as EnemyDefinition
	var flesh: Resource = walker.flesh_throw.call("sanitized")
	check(StringName(flesh.get("attack_key")) == &"walker_flesh_throw" and near(float(flesh.get("hp_damage")), 15.0)
		and bool(flesh.get("infects")) and bool(flesh.get("interceptable")), "walker_flesh_throw: 15 HP + infects, interceptable")
	var bloated := load("res://data/enemies/bloated.tres") as EnemyDefinition
	var spit: Resource = bloated.spit_attack.call("sanitized")
	check(StringName(spit.get("attack_key")) == &"bloated_spit" and near(float(spit.get("hp_damage")), 15.0)
		and bool(spit.get("infects")) and bool(spit.get("interceptable")), "bloated_spit: 15 HP + infects, interceptable")
	var puddle := bloated.death_hazard.sanitized()
	check(puddle.attack_key == &"bloated_death_poison" and near(puddle.hp_damage, 15.0) and puddle.infects,
		"bloated_death_poison: 15 HP + infects")
	var jackal := (load("res://data/enemies/jackal.tres") as EnemyDefinition).charge_attack.sanitized()
	check(jackal.attack_key == &"jackal_charge" and near(jackal.hp_damage, 35.0) and not jackal.infects, "jackal_charge: 35 HP, no infection")
	var dive := (load("res://data/enemies/carrion_vulture.tres") as EnemyDefinition).special_attack.sanitized()
	check(dive.attack_key == &"vulture_dive" and near(dive.hp_damage, 30.0) and not dive.infects, "vulture_dive: 30 HP, no infection")
	var burrow := (load("res://data/enemies/burrowing_scorpion.tres") as EnemyDefinition).special_attack.sanitized()
	check(burrow.attack_key == &"scorpion_eruption" and near(burrow.hp_damage, 30.0) and not burrow.infects,
		"scorpion_eruption: 30 HP, no infection")
	for path: String in HAZARD_PROFILES:
		var row: Array = HAZARD_PROFILES[path]
		var hazard := (load(path) as HazardDefinition).sanitized()
		check(hazard.attack_key == row[0] and near(hazard.hp_damage, float(row[1])) and hazard.infects == bool(row[2]),
			"%s: %s %.0f HP infects=%s" % [path.get_file(), String(row[0]), float(row[1]), str(row[2])])
	var abomination := load("res://data/bosses/dune_abomination.tres") as BossDefinition
	var charge := abomination.patterns[0].sanitized()
	check(charge.kind == BossAttackPattern.Kind.CHARGE and charge.attack_key == &"abomination_burrowing_charge"
		and near(charge.hp_damage, 40.0) and not charge.infects, "abomination_burrowing_charge: 40 HP, no infection")
	var slam := abomination.patterns[1].sanitized()
	check(slam.kind == BossAttackPattern.Kind.SLAM and slam.slam_hazard != null and near(slam.slam_hazard.hp_damage, 40.0)
		and slam.pulse_hazard != null and near(slam.pulse_hazard.hp_damage, 30.0), "the Plague Slam pattern copies its hazard profiles")
	var lunge := (load("res://data/bosses/thirsting_saint.tres") as BossDefinition).patterns[0].sanitized()
	check(lunge.attack_key == &"saint_mirror_lunge" and near(lunge.hp_damage, 40.0) and not lunge.infects, "saint_mirror_lunge: 40 HP")
	var escalation := (load("res://data/bosses/dune_abomination_escalation.tres") as AbominationEscalation).sanitized()
	check(escalation.quake_attack_key == &"abomination_grave_quake" and near(escalation.quake_hp_damage, 40.0)
		and not escalation.quake_infects, "abomination_grave_quake: 40 HP, no infection")
	var pursuer := (load("res://data/bosses/gravebound_pursuer_tuning.tres") as PursuerTuning).sanitized()
	check(near(pursuer.cleave_hp_damage, 30.0) and near(pursuer.furrow_hp_damage, 30.0) and near(pursuer.ring_hp_damage, 30.0)
		and not pursuer.cleave_infects and not pursuer.furrow_infects and not pursuer.ring_infects,
		"pursuer cleave / furrow / ring: 30 HP each, none infecting")
	# Script defaults are harmless (no invented default attack).
	check(near(float(MeleeAttack.new().sanitized().get("hp_damage")), 0.0) and not bool(MeleeAttack.new().get("infects")),
		"MeleeAttack default: 0 HP, no infection")
	check(near(float(FleshAttack.new().sanitized().get("hp_damage")), 0.0) and not bool(FleshAttack.new().get("infects")),
		"FleshThrowAttack default: harmless")
	check(near(float(SpitAttack.new().sanitized().get("hp_damage")), 0.0) and not bool(SpitAttack.new().get("infects")),
		"SpitAttack default: harmless")
	check(near(HazardDefinition.new().sanitized().hp_damage, 0.0) and not HazardDefinition.new().sanitized().infects,
		"HazardDefinition default: harmless")
	check(near(ChargeAttack.new().sanitized().hp_damage, 0.0) and near(SpecialistAttack.new().sanitized().hp_damage, 0.0)
		and near(BossAttackPattern.new().sanitized().hp_damage, 0.0) and near(PursuerTuning.new().sanitized().cleave_hp_damage, 0.0)
		and near(AbominationEscalation.new().sanitized().quake_hp_damage, 0.0), "charge / specialist / boss / tuning defaults: harmless")
	var broken := HazardDefinition.new()
	broken.hp_damage = NAN
	check(near(broken.sanitized().hp_damage, 0.0), "an invalid profile value deals nothing")
	broken.hp_damage = 900.0
	check(near(broken.sanitized().hp_damage, 100.0), "a profile is bounded by the 100 HP maximum")
	# The AttackContext freezes the profile.
	var context := AttackContext.new(AttackContext.TEAM_ENEMY, 42, 1, 0, true, false, &"", &"walker_melee", null, 15.0)
	check(context.frozen and near(context.hp_damage, 15.0) and context.infects and context.affects_player(),
		"a frozen ENEMY context carries 15 HP + infects")
	context.hp_damage = 99.0
	check(near(context.hp_damage, 15.0) and context.writes_refused >= 1, "a write after creation is refused")
	check(context.hostile_attack_key() == &"walker_melee" and context.describe_player_hit().get("attack_key") == &"walker_melee",
		"the stable attack key travels with the provenance")
	var keys := context.describe().keys()
	keys.sort()
	check(keys == ["attack_id", "damage_kind", "flight_id", "frozen", "infects", "interceptable", "source_id", "team"],
		"describe() keeps its EXACT golden key set")
	var harmless := AttackContext.new(AttackContext.TEAM_ENEMY, 42, 1, 0, false, true)
	check(not harmless.affects_player() and harmless.may_be_intercepted(), "a 0 HP non-infecting flight is harmless (still interceptable)")
	var damaging := AttackContext.new(AttackContext.TEAM_ENEMY, 42, 1, 0, false, true, &"", &"probe", null, 20.0)
	check(damaging.affects_player() and damaging.may_be_intercepted() and not damaging.infects,
		"20 HP without infection is a REAL, interceptable damaging flight")
	var friendly := AttackContext.new(AttackContext.TEAM_PLAYER, 42, 1, 0, false, false, &"", &"", null, 50.0)
	check(near(friendly.hp_damage, 0.0) and not friendly.affects_player(), "a PLAYER flight never carries player damage")
	var invalid := AttackContext.new(AttackContext.TEAM_ENEMY, 42, 1, 0, false, false, &"", &"", null, NAN)
	check(near(invalid.hp_damage, 0.0) and not invalid.affects_player(), "a non-finite profile is a harmless context")
	var environment := AttackContext.new(AttackContext.TEAM_ENVIRONMENT, 7, 0, 0, true, false, &"", &"bloated_death_poison", null, 10.0)
	check(environment.affects_player() and not environment.may_be_intercepted(), "an ENVIRONMENT hazard profile hits, never intercepted")
	# The pool's launch profile comes from the module data only.
	var pool_script := load(HOSTILE_POOL) as GDScript
	var holder := Node.new()
	var spit_spec: Resource = bloated.spit_attack.call("sanitized")
	var launched: AttackContext = pool_script.call(&"profile_context", holder, spit_spec)
	check(launched != null and near(launched.hp_damage, 15.0) and launched.infects and launched.may_be_intercepted()
		and launched.source_id == holder.get_instance_id() and launched.hostile_attack_key() == &"bloated_spit",
		"a default-path spit launch freezes the Bloated's 15 HP + infects profile")
	var unconfigured: AttackContext = pool_script.call(&"profile_context", holder, SpitAttack.new().sanitized())
	check(unconfigured != null and not unconfigured.affects_player(), "an unconfigured spit module launches a harmless ball")
	var foreign: AttackContext = pool_script.call(&"profile_context", holder, Resource.new())
	check(foreign != null and not foreign.affects_player() and not foreign.infects, "a spec without profile fields invents nothing")
	# Boundary controls: the strict bool validation of profile_context (custom
	# module fields arrive as Variant). Positive control: the Walker's real
	# Flesh Throw module freezes its own profile through the same path.
	var flesh_launch: AttackContext = pool_script.call(&"profile_context", holder, flesh)
	check(flesh_launch != null and near(flesh_launch.hp_damage, 15.0) and flesh_launch.infects
		and flesh_launch.may_be_intercepted() and flesh_launch.hostile_attack_key() == &"walker_flesh_throw",
		"a Flesh Throw launch freezes walker_flesh_throw 15 HP + infects, interceptable")
	# A non-infecting damaging module stays a REAL interceptable damage flight.
	var plain_spit := SpitAttack.new()
	plain_spit.hp_damage = 20.0
	plain_spit.infects = false
	plain_spit.interceptable = true
	plain_spit.attack_key = &"probe_plain"
	var plain: AttackContext = pool_script.call(&"profile_context", holder, plain_spit)
	check(plain != null and near(plain.hp_damage, 20.0) and not plain.infects and plain.affects_player()
		and plain.may_be_intercepted(), "20 HP + infects=false launches a damaging, interceptable, non-infecting ball")
	# Negative control: Variant look-alikes (int 1, String "true") are NOT bool
	# true, so they neither infect nor become interceptable.
	var loose_script := GDScript.new()
	loose_script.source_code = "extends Resource\nvar hp_damage = 10.0\nvar infects = 1\nvar interceptable = \"true\"\nvar attack_key = \"loose\"\n"
	check(loose_script.reload() == OK, "the loose-typed probe module compiles")
	var loose_spec := loose_script.new() as Resource
	var loose: AttackContext = pool_script.call(&"profile_context", holder, loose_spec)
	check(loose != null and not loose.infects and not loose.may_be_intercepted() and near(loose.hp_damage, 10.0)
		and loose.hostile_attack_key() == &"loose", "int 1 / \"true\" are not bool true: no infection, not interceptable")
	# Non-finite module damage is neutral (0 HP), never an invented hit.
	var nan_spit := SpitAttack.new()
	nan_spit.hp_damage = INF
	nan_spit.infects = false
	var nan_launch: AttackContext = pool_script.call(&"profile_context", holder, nan_spit)
	check(nan_launch != null and near(nan_launch.hp_damage, 0.0) and not nan_launch.affects_player(),
		"a non-finite module damage launches a harmless ball")
	holder.free()


# ----------------------------------------------------------------- medkit --

func _test_medkit() -> void:
	var model := MedkitModel.new()
	check(model.admit_roll(1001) and not model.admit_roll(1001) and model.duplicate_tokens == 1, "ONE roll per kill token")
	check(not model.admit_roll(0), "a zero token is refused")
	for token in range(2000, 2000 + MedkitModel.TOKEN_MEMORY + 10):
		model.admit_roll(token)
	check(int(model.snapshot().get("token_memory", 0)) == MedkitModel.TOKEN_MEMORY, "the token memory is a bounded ring (64)")
	var home := &"home"
	var ledger := MedkitModel.new()
	var ids: Array[int] = []
	for index in range(MedkitModel.MAX_RECORDS_PER_AREA):
		ids.append(ledger.add_drop(home, Vector3(float(index) * 3.0, 0.0, 0.0), 25.0))
	check(MedkitModel.MAX_RECORDS_PER_AREA == 4 and ids.size() == 4 and not ids.has(0) and ledger.area_count(home) == 4,
		"four kits fit one area")
	check(ledger.add_drop(home, Vector3(50.0, 0.0, 0.0), 25.0) == 0 and ledger.cap_refused == 1 and ledger.live_count() == 4,
		"a fifth kit is refused and counted (no record, no overflow)")
	for area_index in range(1, MedkitModel.MAX_AREAS):
		ledger.add_drop(StringName("area_%d" % area_index), Vector3.ZERO, 25.0)
	check(ledger.area_total() == 8 and ledger.add_drop(&"ninth_area", Vector3.ZERO, 25.0) == 0 and ledger.area_cap_refused == 1,
		"at most eight areas hold kits")
	check(ledger.add_drop(home, Vector3(NAN, 0.0, 0.0), 25.0) == 0 and ledger.add_drop(&"area_1", Vector3.ZERO, 0.0) == 0
		and ledger.invalid_refused == 2, "invalid positions / heals are refused")
	var pick := MedkitModel.new()
	var far_id := pick.add_drop(home, Vector3(1.5, 0.0, 0.0), 25.0)
	var near_id := pick.add_drop(home, Vector3(0.5, 0.0, 0.0), 25.0)
	pick.add_drop(&"cistern", Vector3(0.1, 0.0, 0.0), 25.0)
	var taken := pick.take_near(Vector3.ZERO, home)
	check(int(taken.get("id", 0)) == near_id and pick.get_record(near_id).is_empty() and pick.live_count() == 2,
		"the NEAREST kit is erased first and returned (one per call)")
	check(int(pick.take_near(Vector3.ZERO, home).get("id", 0)) == far_id, "the next call takes the next one within 1.75 m")
	check(pick.take_near(Vector3.ZERO, home).is_empty() and pick.area_count(&"cistern") == 1,
		"another area's kit is never taken (no remote claim)")
	var radius := MedkitModel.new()
	radius.add_drop(home, Vector3(3.0, 0.0, 0.0), 25.0)
	check(radius.take_near(Vector3.ZERO, home).is_empty(), "3 m is outside the base 1.75 m radius")
	check(not radius.take_near(Vector3.ZERO, home, 7.0).is_empty(), "the Resonance radius (7 m) reaches it")
	check(near(MedkitModel.sanitized_radius(NAN), 1.75) and near(MedkitModel.sanitized_radius(-2.0), 1.75)
		and near(MedkitModel.sanitized_radius(999.0), MedkitModel.MAX_PICKUP_RADIUS), "radii are sanitized like Coins / Shards")
	var floors := MedkitModel.new()
	floors.add_drop(home, Vector3(0.3, 2.5, 0.0), 25.0)
	check(floors.take_near(Vector3.ZERO, home).is_empty(), "never through floors (vertical tolerance 1.25 m)")
	floors.close()
	check(floors.add_drop(home, Vector3.ZERO, 25.0) == 0 and floors.take_near(Vector3(0.3, 2.5, 0.0), home).is_empty()
		and not floors.admit_roll(77), "a closed ledger drops, rolls and pays nothing")
	# The controller's own salted stream and its ONE-draw roll.
	var controller_script := load(MEDKIT_CONTROLLER) as GDScript
	var coin_script := load(COIN_CONTROLLER) as GDScript
	var medkit_seed := int(controller_script.call(&"derive_seed", 6161))
	var coin_seed := int(coin_script.call(&"derive_seed", 6161))
	check(medkit_seed != 0 and medkit_seed != coin_seed and medkit_seed != 6161, "its own salted stream (never the Coin / loot seed)")
	check(int(controller_script.call(&"derive_seed", 0)) == 0, "seed 0 = randomized per run")
	var generator := RandomNumberGenerator.new()
	generator.seed = medkit_seed
	var mirror := RandomNumberGenerator.new()
	mirror.seed = medkit_seed
	var replicated := true
	for roll in range(40):
		var expected := mirror.randi_range(1, 100) <= 2
		replicated = replicated and bool(controller_script.call(&"roll_hits", generator, 2)) == expected
	check(replicated and generator.state == mirror.state,
		"a whole-number override: exactly ONE legacy draw per roll, 2 in 100, replicated deterministically")
	# The shipped fractional rate: ONE randf() < 0.005 per roll, never
	# truncated to 0 (or rounded to 1) in 100.
	var fractional := true
	for roll in range(40):
		var expected := mirror.randf() < 0.005
		fractional = fractional and bool(controller_script.call(&"roll_hits", generator, 0.5)) == expected
	check(fractional and generator.state == mirror.state, "0.5 %: exactly ONE randf() draw per roll, replicated deterministically")
	var lowest := RandomNumberGenerator.new()
	lowest.seed = 5
	var lowest_mirror := RandomNumberGenerator.new()
	lowest_mirror.seed = 5
	var sub_percent_hits := 0
	for roll in range(4000):
		if bool(controller_script.call(&"roll_hits", lowest, 0.5)):
			sub_percent_hits += 1
		lowest_mirror.randf()
	check(sub_percent_hits > 0 and sub_percent_hits < 60 and lowest.state == lowest_mirror.state,
		"0.5 %% is neither truncated to 0 nor rounded up (%d hits in 4000)" % sub_percent_hits)
	var always := RandomNumberGenerator.new()
	always.seed = 5
	check(bool(controller_script.call(&"roll_hits", always, 100)) and not bool(controller_script.call(&"roll_hits", always, 0)),
		"the percent bound is inclusive (100 always, 0 never)")
	check(MedkitArt.is_well_formed() and MedkitArt.red_pixels() >= 7 and MedkitArt.opaque_pixels() > 60
		and MedkitArt.world_size().x > 0.4, "the procedural bandage kit art is well formed (red cross, readable size)")
	# Boundary controls: shipped numbers, ledger edge cases and the controller's
	# roll admission (no RNG draw for refused rolls).
	var shipped_rules := (load(RUN_RULES) as RunRules).sanitized()
	check(near(shipped_rules.player_max_hp, 100.0) and near(shipped_rules.medkit_heal_hp, 25.0)
		and is_equal_approx(shipped_rules.medkit_drop_percent, 0.5), "shipped rules: 100 max HP, +25 HP kits, 0.5 % roll")
	check(not model.admit_roll(2000 + MedkitModel.TOKEN_MEMORY + 9) and model.duplicate_tokens == 2,
		"the newest remembered token is still refused (the ring only forgets the oldest)")
	var edge := MedkitModel.new()
	var edge_id := edge.add_drop(home, Vector3(0.2, 1.0, 0.0), 25.0)
	check(edge.take_near(Vector3(INF, 0.0, 0.0), home).is_empty() and edge.live_count() == 1,
		"non-finite feet claim nothing (the kit stays)")
	var edge_record := edge.take_near(Vector3.ZERO, home)
	check(int(edge_record.get("id", 0)) == edge_id and near(float(edge_record.get("heal", 0.0)), 25.0)
		and edge.live_count() == 0 and edge.taken == 1, "1.0 m above is within the step tolerance: claimed with its 25 HP")
	for area_index in range(MedkitModel.MAX_AREAS):
		edge.add_drop(StringName("slot_%d" % area_index), Vector3.ZERO, 25.0)
	check(edge.area_total() == MedkitModel.MAX_AREAS and edge.area_count(home) == 0
		and edge.add_drop(home, Vector3.ZERO, 25.0) > 0 and edge.add_drop(&"overflow", Vector3.ZERO, 25.0) == 0,
		"an emptied area keeps its bounded slot: it can refill, a further area cannot")
	var probe := controller_script.new() as Node
	probe.set(&"drop_percent", 0)
	var rng_before := int((probe.get(&"rng") as RandomNumberGenerator).state)
	var ineligible := StringName(probe.call(&"on_enemy_killed", Vector3.ZERO, 501, false))
	var rng_after_ineligible := int((probe.get(&"rng") as RandomNumberGenerator).state)
	var first_roll := StringName(probe.call(&"on_enemy_killed", Vector3.ZERO, 501, true))
	var rng_after_roll := int((probe.get(&"rng") as RandomNumberGenerator).state)
	var repeat_roll := StringName(probe.call(&"on_enemy_killed", Vector3.ZERO, 501, true))
	check(ineligible == &"ineligible" and rng_after_ineligible == rng_before and first_roll == &"miss"
		and rng_after_roll != rng_before and repeat_roll == &"refused"
		and int((probe.get(&"rng") as RandomNumberGenerator).state) == rng_after_roll and int(probe.get(&"rolls")) == 1,
		"ineligible and repeated kills draw nothing; the first eligible kill draws exactly once")
	probe.call(&"cancel_for_result")
	check(StringName(probe.call(&"on_enemy_killed", Vector3.ZERO, 502, true)) == &"refused"
		and int((probe.get(&"rng") as RandomNumberGenerator).state) == rng_after_roll and bool(probe.call(&"is_closed")),
		"after the result no roll happens (no draw, no record)")
	probe.free()


# ------------------------------------------------------------------ oasis --

func _context() -> Dictionary:
	return {"interval": 0.45, "interval_floor": 0.25, "walk_speed": 8.0, "damage": 100.0, "can_deposit": true,
		"site": Vector3(3.0, 0.0, 4.0), "ground_cure_room": true, "resonance_ready": true, "resonance_remaining": 0.0}


func _test_oasis() -> void:
	var shipped := (load(OASIS_RULES) as OasisRewardRules)
	var rules := shipped.sanitized()
	check(rules.option_ids().has(&"mend_wounds") and OasisRewardRules.INSTANT_OPTIONS[6] == &"mend_wounds"
		and near(rules.mend_hp, 25.0), "Mend Wounds is an appended instant option healing 25 HP")
	var blessings := BlessingState.new()
	var full := fresh()
	var model := OasisRewardModel.new(shipped, 3)
	check(not model.is_available(&"mend_wounds", full, blessings, _context()), "not offered at full health")
	var wounded := fresh()
	wounded.apply_player_hit(30.0, false)
	check(model.is_available(&"mend_wounds", wounded, blessings, _context()), "offered when wounded")
	# A full-health draw is IDENTICAL with and without the option.
	var without := shipped.duplicate() as OasisRewardRules
	var weights := (shipped.option_weights as Dictionary).duplicate()
	weights[&"mend_wounds"] = 0.0
	without.option_weights = weights
	for seed_value in [3, 17, 404, 9001]:
		var with_model := OasisRewardModel.new(shipped, seed_value)
		var without_model := OasisRewardModel.new(without, seed_value)
		with_model.create_offer(fresh(), BlessingState.new(), _context())
		without_model.create_offer(fresh(), BlessingState.new(), _context())
		check(with_model.option_ids() == without_model.option_ids() and with_model.rng.state == without_model.rng.state,
			"seed %d: a full-health draw is unchanged by the new option (same cards, same RNG state)" % seed_value)
	# Claim: heals min(25, missing), nothing else.
	var only := shipped.duplicate() as OasisRewardRules
	var focus := {}
	for option in OasisRewardRules.INSTANT_OPTIONS:
		focus[option] = 0.0
	focus[&"mend_wounds"] = 100.0
	only.option_weights = focus
	var mend := OasisRewardModel.new(only, 11)
	var token := mend.create_offer(wounded, blessings, _context())
	check(mend.option_ids().has(&"mend_wounds") and mend.option_ids().size() == 3, "a wounded draw can offer it among three cards")
	var card := mend.get_option(&"mend_wounds")
	check(LocText.render(card.get("title", "")) == "MEND WOUNDS" and str(LocText.render(card.get("lines", [])[0])).contains("70 -> 95"),
		"the card names the real 70 -> 95 of 100")
	var result := mend.claim(token, &"mend_wounds", wounded, blessings, _context(), {})
	check(bool(result.get("ok", false)) and result.get("outcome") == OasisRewardModel.OUTCOME_MENDED
		and near(float(result.get("healed", 0.0)), 25.0) and near(wounded.hp, 95.0), "the claim heals 25 HP")
	check(not wounded.is_infected() and wounded.cures == 0 and not mend.has_offer(), "no infection / Cure change; the offer clears")
	# A stale card at full health: refused, greyed, nothing consumed.
	var stale_state := fresh()
	stale_state.apply_player_hit(10.0, false)
	var stale := OasisRewardModel.new(only, 12)
	var stale_token := stale.create_offer(stale_state, blessings, _context())
	stale_state.heal_hp(25.0)
	var refused := stale.claim(stale_token, &"mend_wounds", stale_state, blessings, _context(), {})
	check(not bool(refused.get("ok", true)) and refused.get("outcome") == OasisRewardModel.REJECT_INVALID
		and not stale.is_kind_enabled(&"mend_wounds") and stale.has_offer() and near(stale_state.hp, 100.0),
		"healed to full before the claim: refused and greyed out (no consumption, no double heal)")
	var lost := fresh()
	lost.hp = 5.0
	lost.apply_player_hit(10.0, false)
	check(not model.is_available(&"mend_wounds", lost, blessings, _context()), "a lost run is never offered a heal")
	# Boundary controls: a small wound heals only what is missing (min(25, 10)).
	var scratched := fresh()
	scratched.apply_player_hit(10.0, false)
	var small := OasisRewardModel.new(only, 13)
	var small_token := small.create_offer(scratched, blessings, _context())
	var small_card := small.get_option(&"mend_wounds")
	check(not small_card.is_empty() and str(LocText.render(small_card.get("lines", [""])[0])).contains("90 -> 100"),
		"the card shows the capped 90 -> 100 of 100")
	var small_result := small.claim(small_token, &"mend_wounds", scratched, blessings, _context(), {})
	check(bool(small_result.get("ok", false)) and near(float(small_result.get("healed", 0.0)), 10.0) and near(scratched.hp, 100.0)
		and scratched.hp_heals == 1, "the claim heals only the missing 10 HP, once")


# ------------------------------------------------------------------ texts --

func _test_texts() -> void:
	# Each English message is the en.po msgstr of a neutral key that DE / PL
	# carry in the same context with the same placeholders.
	var catalogs := _po_catalogs()
	for message: String in ["Health: {hp} / {max}", "Your health ran out. The dunes claimed you. Try again?", "MEND WOUNDS",
			"+{heal} health now ({before} -> {after} of {max})", "Heals wounds only: the infection and your Cures are unchanged",
			"The oasis mended your wounds (+{heal} health)", "Infecting hits while infected cost {seconds}s more",
			"Infecting hits while infected cost {seconds}s less", "Infecting hits while infected cost {after}s instead of {before}s",
			"Infecting hits while infected still cost {seconds}s; also slows a later infection",
			"Health damage, infection and hit penalties still apply. No time limit.",
			"Only after hits that land; health damage, infection and hit penalties still apply"]:
		var present := true
		for language: String in catalogs:
			present = present and _po_has(catalogs, language, message)
		check(present, "EN/DE/PL have \"%s\"" % message.left(40))
	# The HUD line's neutral key (its en.po English checked), rendered in DE / PL.
	var hud_key_english := LocText.is_key(HEALTH_LINE_KEY) and LocText.source(HEALTH_LINE_KEY) == "Health: {hp} / {max}"
	gl.set_locale_now("de")
	check(hud_key_english and LocText.tr_format(HEALTH_LINE_KEY, {"hp": "75", "max": "100"}) == "Leben: 75 / 100",
		"German HUD line")
	gl.set_locale_now("pl")
	check(LocText.tr_format(HEALTH_LINE_KEY, {"hp": "75", "max": "100"}) == "Zdrowie: 75 / 100", "Polish HUD line")
	gl.set_locale_now("en")
