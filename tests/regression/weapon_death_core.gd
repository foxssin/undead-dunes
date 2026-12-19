extends SceneTree

# ---------------------------------------------------------------------------
# WEAPON DEATH CORE (docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"): the PURE models of the weapon-dependent Walker deaths and
# the bounded renderer's bookkeeping, WITHOUT an arena. No autoload state is
# written; no debug lease is needed. The renderer script is loaded at RUNTIME
# (a Node script is never preloaded by this SceneTree main script).
#
#   hint         DeathVisualHint: frozen value-only fields, sanitizing (flat
#                unit direction, non-finite / huge / vertical inputs, empty
#                keys, negative ids), refused writes, the two producer
#                factories (real bullet provenance; scythe swing / Whirlwind),
#                the legacy bridge refused, matches() and describe()
#   context      DeathContext's trailing visual hint: kept only when it matches
#                the killing kind, frozen, the EXACT golden describe() /
#                describe_provenance() keys, the separate describe_visual(),
#                a freed source, the enemy-interaction assist fact and derive unchanged
#   eligibility  the ONE selector: pistol / shotgun (primary + follow-up) /
#                scythe (swing + Whirlwind) positives; scope, missing context /
#                killing hit / hint, kind and identity mismatches, enemy /
#                anonymous / legacy projectile sources, unknown weapon keys and
#                every indirect kind (bleed, burn, passive, Ultimate, blast,
#                shard, trail, impact, NONE) with a FORGED same-kind hint all
#                fall back
#   request      value-only requests (exact keys, no Object), scythe direction
#                from the frozen swing centre with fallbacks, deterministic
#                seeds, sanitize_request on every malformed input
#   profiles     the private frozen table and the run bounds (32 / 256 / 12 /
#                1.0 s), read-only constants, deterministic noise, scope and
#                stable weapon keys
#   motion       piece(): lifetimes, start / end, per-death quotas, every drawn
#                cell exists, fade window, determinism, pistol recoil +
#                collapse, burst octants, sides, shotgun fragments land and
#                settle, scythe split / slash / streak geometry, flat decals,
#                body depth descending to the ground, invalid inputs
#   art          one cached atlas, crisp alpha, fade copies, palettes, DIRECTED
#                bursts (never a centred flat disc), the stronger shotgun burst,
#                the split halves, body / heap / stump silhouettes, mirrors, the
#                shared nearest atlas shader, local preloaded sheet
#   bounds       WeaponDeathFx without an arena: quotas, oldest eviction by
#                records and by pieces, peaks, lifetime retirement, the clock
#                (zero / negative / NaN / INF / long delta), the flow gate
#                (PAUSED / UPGRADE / AREA_TRAVEL / secured / RESULT), close,
#                invalid requests, accounting, no camera, no extra nodes,
#                teardown, no static state leak
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails as
# "FAIL: SECTION INCOMPLETE". Every minimum equals the section's full,
# unconditional check count (counted from the code).
# Summary: "WEAPON DEATH CORE checks=N failures=M sections=K/8"; exit 1 on any
# failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/weapon_death_core.gd
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const Art := preload("res://scripts/presentation/weapon_death_art.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const FX_PATH := "res://scripts/presentation/weapon_death_fx.gd"
const ART_PATH := "res://scripts/presentation/weapon_death_art.gd"
const SECTION_MINIMUMS := {"hint": 19, "context": 12, "eligibility": 35, "request": 18, "profiles": 12, "motion": 31,
	"art": 21, "bounds": 28}
# The shipped arena camera (scenes/run/arena.tscn: orthographic, pitched 55
# degrees): its right / up axes as the renderer reads them.
const CAM_RIGHT := Vector3(1.0, 0.0, 0.0)
const CAM_UP := Vector3(0.0, 0.57357645, -0.81915206)
const PLAYER_ID := 424242
const ENEMY_ID := 515151
const VICTIM_ID := 777001
const DEATH_POINT := Vector3(3.0, 0.0, 4.0)
const STEP := 1.0 / 60.0

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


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
	run.call_deferred()


func run() -> void:
	for entry: Array in [["hint", _test_hint], ["context", _test_context], ["eligibility", _test_eligibility],
			["request", _test_request], ["profiles", _test_profiles], ["motion", _test_motion], ["art", _test_art],
			["bounds", _test_bounds]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
	print("WEAPON DEATH CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func bullet(weapon: StringName, attack_name: StringName, attack_id: int, team: int = AttackContext.TEAM_PLAYER,
		source: int = PLAYER_ID) -> AttackContext:
	# A frozen bullet context exactly like bullet.gd configure() builds it.
	return AttackContext.new(team, source, attack_id, DamageSource.PROJECTILE, false, false, weapon, attack_name)


func shot_hint(context: AttackContext, travel: Vector3 = Vector3(0.0, 0.0, -1.0)) -> DeathVisualHint:
	return DeathVisualHint.for_projectile(context.get_hit_provenance(), travel) as DeathVisualHint


func swing_hint(weapon: StringName = &"saber", whirl: bool = false, aim: Vector3 = Vector3.RIGHT,
		centre: Vector3 = Vector3.ZERO) -> DeathVisualHint:
	return DeathVisualHint.for_melee_swing(weapon, 31, whirl, aim, centre) as DeathVisualHint


func death(cause: int, hit: HitProvenance, hint: DeathVisualHint, definition_id: StringName = &"walker",
		at: Vector3 = DEATH_POINT, victim: int = VICTIM_ID) -> DeathContext:
	return DeathContext.new(victim, at, cause, definition_id, hit, false, hint)


func legacy(kind: int) -> HitProvenance:
	return HitProvenance.legacy(kind) as HitProvenance


func near_vec(a: Vector3, b: Vector3, tolerance: float = 0.0001) -> bool:
	return a.distance_to(b) <= tolerance


func is_plain(values: Dictionary) -> bool:
	for key: Variant in values:
		if typeof(values[key]) == TYPE_OBJECT:
			return false
	return true


func sorted_keys(values: Dictionary) -> Array:
	var keys := values.keys()
	keys.sort()
	return keys


# ------------------------------------------------------------------ hint --

func _test_hint() -> void:
	var hint := DeathVisualHint.new(DamageSource.PROJECTILE, &"pistol", &"primary_shot", 7, 11, Vector3(3.0, 0.0, 4.0))
	check(hint.frozen and hint.damage_kind == DamageSource.PROJECTILE and hint.weapon_key == &"pistol"
		and hint.attack_key == &"primary_shot" and hint.attack_id == 7 and hint.flight_id == 11 and hint.is_valid(),
		"a hint freezes its values")
	check(near_vec(hint.direction, Vector3(0.6, 0.0, 0.8)), "the direction is the flat unit vector")
	var vertical := DeathVisualHint.new(DamageSource.PROJECTILE, &"pistol", &"primary_shot", 1, 1, Vector3(0.0, 5.0, 0.0))
	check(vertical.direction == Vector3.ZERO and not vertical.has_direction(), "a purely vertical direction is degenerate (ZERO)")
	var broken := DeathVisualHint.new(DamageSource.PROJECTILE, &"pistol", &"primary_shot", 1, 1, Vector3(NAN, 0.0, 1.0))
	check(broken.direction == Vector3.ZERO, "a non-finite direction is ZERO")
	check(not hint.has_origin and hint.origin == Vector3.ZERO, "no centre (INF) means no origin")
	var huge := DeathVisualHint.new(DamageSource.MELEE, &"saber", &"scythe_swing", 1, 0, Vector3.RIGHT, Vector3(1.0e9, 0.0, 0.0))
	check(not huge.has_origin and huge.origin == Vector3.ZERO, "a huge centre is refused")
	var centred := DeathVisualHint.new(DamageSource.MELEE, &"saber", &"scythe_swing", 1, 0, Vector3.RIGHT, Vector3(2.0, 1.5, -3.0))
	check(centred.has_origin and centred.origin == Vector3(2.0, 0.0, -3.0), "a finite centre is kept flat")
	hint.weapon_key = &"shotgun"
	hint.direction = Vector3.LEFT
	hint.set("attack_id", 99)
	hint.frozen = false
	check(hint.weapon_key == &"pistol" and near_vec(hint.direction, Vector3(0.6, 0.0, 0.8)) and hint.attack_id == 7
		and hint.frozen and hint.writes_refused == 4, "every later write is refused and counted (%d)" % hint.writes_refused)
	var blank := DeathVisualHint.new(DamageSource.PROJECTILE, &"", &"", -5, -9, Vector3.RIGHT)
	check(blank.weapon_key == DeathVisualHint.UNKNOWN_KEY and blank.attack_key == DeathVisualHint.UNKNOWN_KEY
		and not blank.is_valid(), "empty keys become UNKNOWN and the hint is not valid")
	check(blank.attack_id == 0 and blank.flight_id == 0, "negative ids clamp to 0")
	var context := bullet(&"pistol", &"primary_shot", 21)
	var built := shot_hint(context, Vector3(0.0, 0.0, -2.0))
	var provenance := context.get_hit_provenance()
	check(built != null and built.weapon_key == provenance.weapon_key and built.attack_key == provenance.attack_key
		and built.attack_id == provenance.attack_id and built.flight_id == provenance.flight_id
		and built.damage_kind == provenance.damage_kind and near_vec(built.direction, Vector3(0.0, 0.0, -1.0)),
		"for_projectile copies the bullet's own frozen identity and its travel direction")
	check(DeathVisualHint.for_projectile(legacy(DamageSource.PROJECTILE), Vector3.RIGHT) == null,
		"the legacy bridge never yields a hint")
	check(DeathVisualHint.for_projectile(null, Vector3.RIGHT) == null, "no provenance, no hint")
	var swing := swing_hint(&"saber", false, Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 1.0))
	check(swing.damage_kind == DamageSource.MELEE and swing.attack_key == DeathVisualHint.ATTACK_SCYTHE_SWING
		and swing.weapon_key == &"saber" and swing.attack_id == 31 and swing.has_origin and swing.flight_id == 0,
		"for_melee_swing freezes the scythe swing")
	check(swing_hint(&"saber", true).attack_key == DeathVisualHint.ATTACK_SCYTHE_WHIRLWIND, "a Whirlwind swing is keyed apart")
	check(DeathVisualHint.matches(built, DamageSource.PROJECTILE) and DeathVisualHint.matches(swing, DamageSource.MELEE),
		"matches() accepts a frozen hint of the transaction's own kind")
	check(not DeathVisualHint.matches(built, DamageSource.MELEE) and not DeathVisualHint.matches(null, DamageSource.MELEE)
		and not DeathVisualHint.matches(built, DamageSource.ULTIMATE) and not DeathVisualHint.matches(swing, DamageSource.NONE),
		"matches() refuses another kind, null and NONE")
	var described := built.describe()
	described["weapon_key"] = &"forged"
	check(built.describe()["weapon_key"] == &"pistol" and sorted_keys(described) == ["attack_id", "attack_key",
		"damage_kind", "direction", "flight_id", "frozen", "has_origin", "origin", "weapon_key"],
		"describe() hands out a NEW dictionary with the documented keys")
	check(built.has_direction() and not DeathVisualHint.new(DamageSource.PROJECTILE, &"pistol", &"primary_shot", 1, 1).has_direction(),
		"has_direction reports the frozen direction")


# --------------------------------------------------------------- context --

func _test_context() -> void:
	var shot := bullet(&"pistol", &"primary_shot", 4)
	var hint := shot_hint(shot)
	var context := death(DamageSource.PROJECTILE, shot.get_hit_provenance(), hint)
	check(context.get_visual_hint() == hint and context.has_visual_hint(), "the matching hint is frozen into the context")
	check(sorted_keys(context.describe()) == ["cause", "definition_id", "frozen", "position", "victim_id"],
		"describe() keeps its EXACT golden key set")
	check(sorted_keys(context.describe_provenance()) == ["cause", "killing_hit", "victim_id"],
		"describe_provenance() keeps its EXACT key set")
	var mismatch := death(DamageSource.PROJECTILE, shot.get_hit_provenance(), swing_hint())
	check(mismatch.get_visual_hint() == null, "a hint of another kind is never kept")
	var old_style := DeathContext.new(VICTIM_ID, DEATH_POINT, DamageSource.PROJECTILE, &"walker", shot.get_hit_provenance())
	check(old_style.get_visual_hint() == null and not old_style.has_visual_hint(), "the historical constructors carry no hint")
	var none_hint := DeathVisualHint.new(DamageSource.NONE, &"pistol", &"primary_shot", 1, 1, Vector3.RIGHT)
	check(death(DamageSource.NONE, legacy(DamageSource.NONE), none_hint).get_visual_hint() == null,
		"a NONE-kind hint is never kept")
	var refused_before := context.writes_refused
	context.set("_visual_hint", null)
	check(context.get_visual_hint() == hint and context.writes_refused == refused_before + 1,
		"the frozen hint cannot be replaced")
	var visual := context.describe_visual()
	check(sorted_keys(visual) == ["cause", "definition_id", "victim_id", "visual_hint"]
		and (visual["visual_hint"] as Dictionary).get("weapon_key") == &"pistol", "describe_visual() is the separate accessor")
	check(death(DamageSource.PROJECTILE, shot.get_hit_provenance(), null).get_visual_hint() == null,
		"no hint stays null")
	var temporary := Node3D.new()
	var temporary_id := temporary.get_instance_id()
	var freed_shot := bullet(&"shotgun", &"primary_shot", 9, AttackContext.TEAM_PLAYER, temporary_id)
	var freed_hint := shot_hint(freed_shot)
	temporary.free()
	var freed_context := death(DamageSource.PROJECTILE, freed_shot.get_hit_provenance(), freed_hint)
	check(freed_context.get_visual_hint().weapon_key == &"shotgun" and freed_context.get_killing_hit().source_id == temporary_id,
		"the frozen values survive the freed source (ids only)")
	var assist := DeathContext.new(VICTIM_ID, DEATH_POINT, DamageSource.PROJECTILE, &"walker", shot.get_hit_provenance(), true, hint)
	check(assist.player_assist_qualified() and assist.get_visual_hint() == hint, "the Step 9 assist fact is unchanged")
	check(context.derive_death_effect(CombatTeam.ENEMY, DamageSource.NONE) != null, "derive_death_effect is unchanged")


# ----------------------------------------------------------- eligibility --

func _test_eligibility() -> void:
	var pistol := bullet(&"pistol", &"primary_shot", 21)
	var shotgun := bullet(&"shotgun", &"primary_shot", 22)
	var follow := bullet(&"shotgun", &"follow_up_shot", 22)
	var p_hit := pistol.get_hit_provenance()
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(pistol)), true) == [Profiles.PISTOL, Profiles.REASON_SELECTED],
		"a real pistol bullet selects PISTOL")
	check(Profiles.select(death(DamageSource.PROJECTILE, shotgun.get_hit_provenance(), shot_hint(shotgun)), true) == Profiles.SHOTGUN,
		"a real shotgun pellet selects SHOTGUN")
	check(Profiles.select(death(DamageSource.PROJECTILE, follow.get_hit_provenance(), shot_hint(follow)), true) == Profiles.SHOTGUN,
		"a Double Blast follow-up pellet is still the shotgun")
	check(Profiles.decide(death(DamageSource.MELEE, legacy(DamageSource.MELEE), swing_hint()), true) == [Profiles.SCYTHE,
		Profiles.REASON_SELECTED], "a scythe swing (legacy MELEE bridge + frozen swing hint) selects SCYTHE")
	check(Profiles.select(death(DamageSource.MELEE, legacy(DamageSource.MELEE), swing_hint(&"saber", true)), true) == Profiles.SCYTHE,
		"a scythe Whirlwind selects SCYTHE")
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(pistol)), false)[1] == Profiles.REASON_OUT_OF_SCOPE,
		"an out-of-scope body (walker_body false) falls back")
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(pistol), &"runner"), true)[1] == Profiles.REASON_OUT_OF_SCOPE,
		"another definition falls back even with walker_body true")
	check(Profiles.decide(null, true) == [Profiles.NONE, Profiles.REASON_NO_CONTEXT], "no context falls back")
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(pistol), &"walker", DEATH_POINT, 0), true)[1]
		== Profiles.REASON_NO_CONTEXT, "an invalid context (victim id 0) falls back")
	check(Profiles.decide(DeathContext.new(VICTIM_ID, DEATH_POINT, DamageSource.PROJECTILE, &"walker"), true)[1]
		== Profiles.REASON_NO_KILLING_HIT, "a fixture context without a killing hit falls back")
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, null), true)[1] == Profiles.REASON_NO_VISUAL,
		"a killing hit without a frozen hint falls back (never guessed from the kind)")
	check(Profiles.decide(death(DamageSource.PROJECTILE, legacy(DamageSource.MELEE), shot_hint(pistol)), true)[1]
		== Profiles.REASON_KIND_MISMATCH, "a killing hit of another kind falls back")
	var enemy_shot := bullet(&"pistol", &"primary_shot", 5, AttackContext.TEAM_ENEMY, ENEMY_ID)
	check(Profiles.decide(death(DamageSource.PROJECTILE, enemy_shot.get_hit_provenance(), shot_hint(enemy_shot)), true)[1]
		== Profiles.REASON_NOT_PLAYER, "an enemy-owned projectile falls back")
	var anonymous := bullet(&"pistol", &"primary_shot", 6, AttackContext.TEAM_PLAYER, 0)
	check(Profiles.decide(death(DamageSource.PROJECTILE, anonymous.get_hit_provenance(), shot_hint(anonymous)), true)[1]
		== Profiles.REASON_NOT_PLAYER, "an anonymous player identity (id 0) falls back")
	var forged := DeathVisualHint.new(DamageSource.PROJECTILE, &"pistol", &"primary_shot", 21, p_hit.flight_id, Vector3.RIGHT)
	check(Profiles.decide(death(DamageSource.PROJECTILE, legacy(DamageSource.PROJECTILE), forged), true)[1]
		== Profiles.REASON_NOT_PLAYER, "a legacy PROJECTILE bridge never becomes a weapon even with a forged hint")
	var other := bullet(&"pistol", &"primary_shot", 21)
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(other)), true)[1] == Profiles.REASON_IDENTITY_MISMATCH,
		"a hint of ANOTHER bullet (flight id) falls back")
	check(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(bullet(&"shotgun", &"primary_shot", 21))), true)[1]
		== Profiles.REASON_IDENTITY_MISMATCH, "a hint naming another weapon falls back")
	var keyless := bullet(&"pistol", &"", 21)
	check(Profiles.decide(death(DamageSource.PROJECTILE, keyless.get_hit_provenance(), shot_hint(keyless)), true)[1]
		== Profiles.REASON_IDENTITY_MISMATCH, "an unknown attack key falls back")
	var odd := bullet(&"blunderbuss", &"primary_shot", 21)
	check(Profiles.decide(death(DamageSource.PROJECTILE, odd.get_hit_provenance(), shot_hint(odd)), true)[1]
		== Profiles.REASON_UNKNOWN_WEAPON, "an unknown weapon key falls back")
	check(Profiles.decide(death(DamageSource.MELEE, legacy(DamageSource.MELEE), swing_hint(&"pistol")), true)[1]
		== Profiles.REASON_UNKNOWN_WEAPON, "a melee hint naming the pistol falls back")
	var wrong_attack := DeathVisualHint.new(DamageSource.MELEE, &"saber", &"primary_shot", 1, 0, Vector3.RIGHT)
	check(Profiles.decide(death(DamageSource.MELEE, legacy(DamageSource.MELEE), wrong_attack), true)[1]
		== Profiles.REASON_UNKNOWN_WEAPON, "a melee hint with a bullet attack key falls back")
	var enemy_melee := AttackContext.new(AttackContext.TEAM_ENEMY, ENEMY_ID, 3, DamageSource.MELEE, false, false, &"saber",
		&"scythe_swing")
	check(Profiles.decide(death(DamageSource.MELEE, enemy_melee.get_hit_provenance(), swing_hint()), true)[1]
		== Profiles.REASON_NOT_PLAYER, "an enemy-owned MELEE identity falls back")
	check(Profiles.decide(death(DamageSource.MELEE, legacy(DamageSource.NONE), swing_hint()), true)[1]
		== Profiles.REASON_KIND_MISMATCH, "a legacy NONE killing hit never borrows a swing hint")
	# Every indirect / secondary kind falls back, even with a FORGED same-kind
	# hint naming the pistol (strict source / attack-kind eligibility).
	for kind: int in [DamageSource.NONE, DamageSource.PRIMARY_BLEED, DamageSource.INHERITED_BLEED, DamageSource.IMPACT,
			DamageSource.POWDER_BLAST, DamageSource.SHRAPNEL, DamageSource.BLOOD_TRAIL, DamageSource.ULTIMATE,
			DamageSource.ULTIMATE_BURN, DamageSource.ULTIMATE_FIELD, DamageSource.PASSIVE]:
		var fake := DeathVisualHint.new(kind, &"pistol", &"primary_shot", 21, p_hit.flight_id, Vector3.RIGHT)
		check(Profiles.select(death(kind, legacy(kind), fake), true) == Profiles.NONE,
			"the indirect kind %d falls back" % kind)
	check(Profiles.select(death(DamageSource.PROJECTILE, p_hit, shot_hint(pistol)), true)
		== int(Profiles.decide(death(DamageSource.PROJECTILE, p_hit, shot_hint(pistol)), true)[0]), "select() mirrors decide()")


# --------------------------------------------------------------- request --

func _test_request() -> void:
	var pistol := bullet(&"pistol", &"primary_shot", 41)
	var context := death(DamageSource.PROJECTILE, pistol.get_hit_provenance(), shot_hint(pistol, Vector3(0.0, 0.0, -3.0)))
	# (Named pistol_request, never shadowing the request() helper.)
	var pistol_request := Profiles.make_request(context, Profiles.PISTOL)
	check(sorted_keys(pistol_request) == ["attack_id", "direction", "point", "profile", "seed", "victim_id"],
		"a request has exactly the documented value keys")
	check(is_plain(pistol_request), "a request holds no Object (no node, no provenance)")
	check(pistol_request["point"] == DEATH_POINT and near_vec(pistol_request["direction"], Vector3(0.0, 0.0, -1.0))
		and int(pistol_request["attack_id"]) == 41 and int(pistol_request["victim_id"]) == VICTIM_ID,
		"the request copies the frozen facts")
	check(Profiles.make_request(context, Profiles.NONE).is_empty(), "NONE builds no request")
	check(Profiles.make_request(null, Profiles.PISTOL).is_empty(), "no context builds no request")
	var away := Profiles.make_request(death(DamageSource.MELEE, legacy(DamageSource.MELEE),
		swing_hint(&"saber", false, Vector3(0.0, 0.0, 1.0), Vector3.ZERO)), Profiles.SCYTHE)
	check(near_vec(away["direction"], Vector3(0.6, 0.0, 0.8)), "the scythe throws along centre -> frozen death point")
	var at_centre := Profiles.make_request(death(DamageSource.MELEE, legacy(DamageSource.MELEE),
		swing_hint(&"saber", false, Vector3(0.0, 0.0, 1.0), DEATH_POINT)), Profiles.SCYTHE)
	check(near_vec(at_centre["direction"], Vector3(0.0, 0.0, 1.0)), "a body at the swing centre falls back to the frozen aim")
	var bare := DeathVisualHint.new(DamageSource.MELEE, &"saber", &"scythe_swing", 1, 0, Vector3.ZERO)
	check(near_vec(Profiles.make_request(death(DamageSource.MELEE, legacy(DamageSource.MELEE), bare), Profiles.SCYTHE)["direction"],
		Vector3.RIGHT), "no centre and no aim falls back to +X")
	var still := DeathVisualHint.for_projectile(pistol.get_hit_provenance(), Vector3.ZERO) as DeathVisualHint
	check(near_vec(Profiles.make_request(death(DamageSource.PROJECTILE, pistol.get_hit_provenance(), still),
		Profiles.PISTOL)["direction"], Vector3.RIGHT), "a degenerate shot direction falls back to +X")
	check(int(Profiles.make_request(context, Profiles.PISTOL)["seed"]) == int(pistol_request["seed"]), "the seed is deterministic")
	var other := death(DamageSource.PROJECTILE, pistol.get_hit_provenance(), shot_hint(pistol), &"walker", DEATH_POINT, VICTIM_ID + 1)
	check(int(Profiles.make_request(other, Profiles.PISTOL)["seed"]) != int(pistol_request["seed"]), "another victim gets another seed")
	var big_seed := Profiles.seed_of(1 << 62, 1 << 40, Profiles.SCYTHE)
	check(big_seed >= 0 and big_seed < 2147483648, "huge ids never overflow the 31-bit seed (%d)" % big_seed)
	var clean := Profiles.sanitize_request(pistol_request)
	check(int(clean["profile"]) == Profiles.PISTOL and clean["point"] == DEATH_POINT
		and near_vec(clean["direction"], Vector3(0.0, 0.0, -1.0)), "a valid request survives sanitizing")
	check(Profiles.sanitize_request({"profile": 0, "point": DEATH_POINT}).is_empty()
		and Profiles.sanitize_request({"profile": 7, "point": DEATH_POINT}).is_empty()
		and Profiles.sanitize_request({"profile": "1", "point": DEATH_POINT}).is_empty(), "unknown / non-int profiles are refused")
	check(Profiles.sanitize_request({"profile": 1, "point": Vector3(NAN, 0.0, 0.0)}).is_empty()
		and Profiles.sanitize_request({"profile": 1, "point": Vector3(2.0e6, 0.0, 0.0)}).is_empty()
		and Profiles.sanitize_request({"profile": 1, "point": "here"}).is_empty()
		and Profiles.sanitize_request({"profile": 1}).is_empty(), "non-finite, huge, mistyped or missing points are refused")
	check(near_vec(Profiles.sanitize_request({"profile": 1, "point": DEATH_POINT, "direction": Vector3.UP})["direction"], Vector3.RIGHT)
		and near_vec(Profiles.sanitize_request({"profile": 1, "point": DEATH_POINT, "direction": 5})["direction"], Vector3.RIGHT),
		"a degenerate / mistyped direction becomes +X")
	var holder := RefCounted.new()
	var extra := Profiles.sanitize_request({"profile": 2, "point": DEATH_POINT, "node": holder})
	check(not extra.has("node") and is_plain(extra), "unknown keys (and any object) are dropped")
	var folded := Profiles.sanitize_request({"profile": 3, "point": DEATH_POINT, "seed": -1, "victim_id": "x", "attack_id": 2.5})
	check(int(folded["seed"]) == 0x7FFFFFFF and int(folded["victim_id"]) == 0 and int(folded["attack_id"]) == 0,
		"the seed folds into 31 bits and mistyped ids become 0")


# -------------------------------------------------------------- profiles --

func _test_profiles() -> void:
	check(Profiles.MAX_RECORDS == 32 and Profiles.MAX_PIECES == 256 and Profiles.MAX_PIECES_PER_DEATH == 12
		and Profiles.MAX_LIFETIME == 1.0, "the run bounds are 32 records / 256 pieces / 12 per death / 1.0 s")
	var counts_ok := true
	var lifetimes_ok := true
	var widest := 0
	for profile: int in [Profiles.PISTOL, Profiles.SHOTGUN, Profiles.SCYTHE]:
		var count := Profiles.piece_count(profile)
		counts_ok = counts_ok and count >= 1 and count <= Profiles.MAX_PIECES_PER_DEATH
		lifetimes_ok = lifetimes_ok and Profiles.lifetime(profile) > Profiles.FADE_SECONDS and Profiles.lifetime(profile) <= 1.0
		widest = maxi(widest, count)
	check(counts_ok, "every profile draws 1..12 pieces")
	check(lifetimes_ok, "every lifetime lies in (FADE, 1.0] active seconds")
	check(Profiles.piece_count(Profiles.SHOTGUN) > Profiles.piece_count(Profiles.PISTOL), "the shotgun is clearly stronger (more pieces)")
	check(Profiles.piece_count(Profiles.NONE) == 0 and Profiles.lifetime(Profiles.NONE) == 0.0 and not Profiles.is_profile(Profiles.NONE)
		and not Profiles.is_profile(4), "NONE and unknown profiles draw nothing")
	check(Profiles.profile_name(Profiles.PISTOL) == &"pistol" and Profiles.profile_name(Profiles.SHOTGUN) == &"shotgun"
		and Profiles.profile_name(Profiles.SCYTHE) == &"scythe" and Profiles.profile_name(9) == &"fallback", "profile names")
	check(Profiles.PIECES.is_read_only() and Profiles.LIFETIMES.is_read_only() and Profiles.PROJECTILE_ATTACKS.is_read_only(),
		"the private profile table is read-only")
	check(Profiles.MAX_RECORDS * widest > Profiles.MAX_PIECES and Profiles.MAX_RECORDS * Profiles.piece_count(Profiles.SCYTHE)
		<= Profiles.MAX_PIECES, "both bounds can saturate (pieces for shotguns, records for scythes)")
	var in_range := true
	var repeat := true
	var distinct := {}
	for index in range(200):
		var value := Profiles.noise(1234, index)
		in_range = in_range and value >= 0.0 and value < 1.0
		repeat = repeat and value == Profiles.noise(1234, index)
		distinct[snappedf(value, 0.001)] = true
	check(in_range and repeat, "noise() is deterministic and in [0, 1)")
	check(distinct.size() > 100, "noise() varies (%d distinct)" % distinct.size())
	check(Profiles.WALKER_ID == &"walker" and Profiles.WALKER_DEFINITION_PATH == "res://data/enemies/walker.tres"
		and Profiles.BASE_ENEMY_SCRIPT_PATH == "res://scripts/enemies/enemy.gd", "the scope names the base Walker only")
	check(HitProvenance.weapon_key_for(load("res://data/weapons/pistol.tres")) == Profiles.PISTOL_KEY
		and HitProvenance.weapon_key_for(load("res://data/weapons/shotgun.tres")) == Profiles.SHOTGUN_KEY
		and HitProvenance.weapon_key_for(load("res://data/weapons/saber.tres")) == Profiles.SCYTHE_KEY,
		"the stable keys are the weapon resources' own (the scythe keeps saber)")


# ---------------------------------------------------------------- motion --

func sweep(profile: int, direction: Vector3) -> Array:
	# Every piece at every 60 Hz age up to past the lifetime: [age, index, kind,
	# variant, frame, flat, natural, offset, depth_y, screen, axis].
	var result: Array = []
	var piece := Profiles.Piece.new()
	var steps := ceili(Profiles.lifetime(profile) / STEP) + 6
	for step_index in range(-2, steps):
		var age := float(step_index) * STEP
		for index in range(Profiles.piece_count(profile) + 1):
			if Profiles.piece(profile, index, age, 4321, direction, CAM_RIGHT, CAM_UP, piece):
				result.append([age, index, piece.kind, piece.variant, piece.frame, piece.flat, piece.natural, piece.offset,
					piece.depth_y, piece.screen, piece.axis])
	return result


func _test_motion() -> void:
	var direction := Vector3(0.0, 0.0, -1.0)
	for profile: int in [Profiles.PISTOL, Profiles.SHOTGUN, Profiles.SCYTHE]:
		var rows := sweep(profile, direction)
		var timing_ok := not rows.is_empty()
		var finite_ok := true
		var per_age := {}
		var cells_ok := true
		var fade_ok := true
		var faded := 0
		for row: Array in rows:
			var age := float(row[0])
			timing_ok = timing_ok and age >= 0.0 and age < Profiles.lifetime(profile)
			finite_ok = finite_ok and (row[7] as Vector3).is_finite()
			per_age[age] = int(per_age.get(age, 0)) + 1
			cells_ok = cells_ok and Art.has_cell(int(row[2]), int(row[3]), int(row[4]))
			var fading := (int(row[3]) & Art.FADE) != 0
			if fading:
				faded += 1
				fade_ok = fade_ok and age >= Profiles.lifetime(profile) - Profiles.FADE_SECONDS - 0.0001
		var most := 0
		for age: float in per_age:
			most = maxi(most, int(per_age[age]))
		var tag := String(Profiles.profile_name(profile))
		check(timing_ok and finite_ok, "%s: pieces exist only in [0, lifetime) with finite offsets" % tag)
		check(most <= Profiles.piece_count(profile) and most <= Profiles.MAX_PIECES_PER_DEATH,
			"%s: at most %d pieces at once (%d)" % [tag, Profiles.piece_count(profile), most])
		check(cells_ok, "%s: every drawn kind / variant / frame exists in the atlas" % tag)
		check(fade_ok and faded > 0, "%s: the FADE art appears only in the last %.2f s (%d samples)" % [tag,
			Profiles.FADE_SECONDS, faded])
	var first := sweep(Profiles.SHOTGUN, direction)
	check(first == sweep(Profiles.SHOTGUN, direction), "piece() is a pure function (identical sweeps)")
	# Pistol: recoil along the shot, collapse to a heap.
	var piece := Profiles.Piece.new()
	var frames: Array[int] = []
	var offsets_ok := true
	for step_index in range(0, 48):
		var age := float(step_index) * STEP
		Profiles.piece(Profiles.PISTOL, 0, age, 99, direction, CAM_RIGHT, CAM_UP, piece)
		frames.append(piece.frame)
		offsets_ok = offsets_ok and piece.offset.dot(direction) >= -0.0001 and piece.offset.length() <= Profiles.RECOIL \
			+ Profiles.FALL_SLIDE + 0.0001 and absf(piece.offset.y) < 0.0001
	var ascending := true
	for index in range(1, frames.size()):
		ascending = ascending and frames[index] >= frames[index - 1]
	check(ascending and frames[0] == 0 and frames[frames.size() - 1] == 3, "pistol: the body leans, sags and ends as a heap %s" % str(frames))
	check(offsets_ok, "pistol: the recoil is a bounded VISUAL offset along the shot (flat)")
	Profiles.piece(Profiles.PISTOL, 0, 0.5, 99, direction, CAM_RIGHT, CAM_UP, piece)
	check(not piece.natural and piece.kind == Art.Kind.BODY and piece.depth_y <= 0.25,
		"pistol: the heap is a screen-anchored body piece at ground depth")
	check(Profiles.piece(Profiles.PISTOL, 1, 0.0, 1, Vector3.RIGHT, CAM_RIGHT, CAM_UP, piece) and piece.variant == 0
		and Profiles.piece(Profiles.PISTOL, 1, 0.0, 1, Vector3.LEFT, CAM_RIGHT, CAM_UP, piece) and piece.variant == 4
		and Profiles.piece(Profiles.PISTOL, 1, 0.0, 1, Vector3(0.0, 0.0, -1.0), CAM_RIGHT, CAM_UP, piece) and piece.variant == 2,
		"pistol: the burst points along the shot's screen octant (right 0, left 4, up-screen 2)")
	check(Profiles.piece(Profiles.PISTOL, 1, 0.12, 1, Vector3.RIGHT, CAM_RIGHT, CAM_UP, piece)
		and not Profiles.piece(Profiles.PISTOL, 1, 0.13, 1, Vector3.RIGHT, CAM_RIGHT, CAM_UP, piece), "pistol: the burst is SHORT (< 0.125 s)")
	Profiles.piece(Profiles.PISTOL, 0, 0.0, 1, Vector3.RIGHT, CAM_RIGHT, CAM_UP, piece)
	var right_side := piece.variant
	Profiles.piece(Profiles.PISTOL, 0, 0.0, 1, Vector3.LEFT, CAM_RIGHT, CAM_UP, piece)
	check(right_side == Art.SIDE_RIGHT and piece.variant == Art.SIDE_LEFT, "the body falls to the shot's screen side")
	# Shotgun: five fragments land at their rest height (worst case ~0.56 s with
	# the stylized gravity) and stay.
	var landed_ok := true
	var along_ok := true
	var settled_ok := true
	for index in range(3, 8):
		Profiles.piece(Profiles.SHOTGUN, index, 0.62, 77, direction, CAM_RIGHT, CAM_UP, piece)
		var rest := piece.offset
		landed_ok = landed_ok and piece.kind == Art.Kind.FRAGMENT and absf(rest.y - Profiles.FRAGMENT_REST) < 0.0001 and piece.frame == 1
		along_ok = along_ok and Vector3(rest.x, 0.0, rest.z).dot(direction) > 0.0
		Profiles.piece(Profiles.SHOTGUN, index, 0.9, 77, direction, CAM_RIGHT, CAM_UP, piece)
		settled_ok = settled_ok and near_vec(piece.offset, rest)
	check(landed_ok, "shotgun: five detached fragments land at their rest height (settled frame)")
	check(along_ok, "shotgun: the fragments are thrown along the shot")
	check(settled_ok, "shotgun: a settled fragment stays where it landed")
	check(not Profiles.piece(Profiles.SHOTGUN, 2, 0.03, 77, direction, CAM_RIGHT, CAM_UP, piece)
		and Profiles.piece(Profiles.SHOTGUN, 2, 0.05, 77, direction, CAM_RIGHT, CAM_UP, piece) and piece.kind == Art.Kind.BURST_WIDE,
		"shotgun: a second wide spray follows 0.04 s later")
	# Scythe: the split.
	Profiles.piece(Profiles.SCYTHE, 2, 0.9, 5, direction, CAM_RIGHT, CAM_UP, piece)
	var top_offset := piece.offset
	var top_kind := piece.kind
	Profiles.piece(Profiles.SCYTHE, 3, 0.9, 5, direction, CAM_RIGHT, CAM_UP, piece)
	check(top_kind == Art.Kind.TOP_HALF and top_offset.dot(direction) >= 0.5 and piece.kind == Art.Kind.BOTTOM_HALF
		and piece.offset == Vector3.ZERO, "scythe: the upper half slides away along the cut, the lower half stays")
	check(Profiles.piece(Profiles.SCYTHE, 0, 0.0, 5, direction, CAM_RIGHT, CAM_UP, piece) and piece.kind == Art.Kind.SLASH
		and not Profiles.piece(Profiles.SCYTHE, 0, 0.16, 5, direction, CAM_RIGHT, CAM_UP, piece), "scythe: a clear, short slash line")
	check(Profiles.piece(Profiles.SCYTHE, 7, 0.4, 5, direction, CAM_RIGHT, CAM_UP, piece) and piece.flat
		and absf(piece.axis.dot(direction)) < 0.0001 and piece.kind == Art.Kind.STREAK,
		"scythe: the ground streak lies along the cut line")
	var flats_ok := true
	for row: Array in sweep(Profiles.SHOTGUN, direction) + sweep(Profiles.SCYTHE, direction):
		if bool(row[5]):
			var axis := row[10] as Vector3
			flats_ok = flats_ok and bool(row[6]) and absf((row[7] as Vector3).y - Profiles.GROUND_LIFT) < 0.0001 \
				and absf(axis.length() - 1.0) < 0.001 and absf(axis.y) < 0.0001
	check(flats_ok, "flat decals lie on the frozen ground point (lift %.2f m) with a flat axis" % Profiles.GROUND_LIFT)
	var depth_ok := true
	var screen_ok := true
	for profile: int in [Profiles.PISTOL, Profiles.SHOTGUN, Profiles.SCYTHE]:
		for row: Array in sweep(profile, direction):
			if not bool(row[6]):
				screen_ok = screen_ok and absf(float(row[9]) - Profiles.body_screen_centre(CAM_UP.y)) < 0.0001
				if float(row[0]) > Profiles.lifetime(profile) - 0.1:
					depth_ok = depth_ok and float(row[8]) <= 0.45
	check(depth_ok and screen_ok, "body pieces keep the body's screen anchor while their depth ends near the ground")
	check(absf(Profiles.body_screen_centre(CAM_UP.y) - (0.45 * (CAM_UP.y - 1.0) + 27.0 * 0.055 * 0.5)) < 0.0001,
		"the body canvas bottom meets the capsule's lowest screen point")
	check(not Profiles.piece(Profiles.PISTOL, 5, 0.1, 1, direction, CAM_RIGHT, CAM_UP, piece)
		and not Profiles.piece(Profiles.NONE, 0, 0.1, 1, direction, CAM_RIGHT, CAM_UP, piece)
		and not Profiles.piece(Profiles.PISTOL, 0, NAN, 1, direction, CAM_RIGHT, CAM_UP, piece)
		and not Profiles.piece(Profiles.PISTOL, -1, 0.1, 1, direction, CAM_RIGHT, CAM_UP, piece), "invalid inputs draw nothing")
	var degenerate_ok := true
	for row: Array in sweep(Profiles.SHOTGUN, Vector3.ZERO):
		degenerate_ok = degenerate_ok and (row[7] as Vector3).is_finite()
	check(degenerate_ok, "a degenerate direction is treated as +X (no NaN)")


# ------------------------------------------------------------------- art --

func opaque_points(image: Image) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if image == null:
		return result
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			if image.get_pixel(x, y).a > 0.5:
				result.append(Vector2i(x, y))
	return result


func row_span(image: Image) -> Vector2i:
	var low := 999
	var high := -1
	for point in opaque_points(image):
		low = mini(low, point.y)
		high = maxi(high, point.y)
	return Vector2i(low, high)


func col_span(image: Image) -> Vector2i:
	var low := 999
	var high := -1
	for point in opaque_points(image):
		low = mini(low, point.x)
		high = maxi(high, point.x)
	return Vector2i(low, high)


func _test_art() -> void:
	var builds_before := Art.atlas_builds
	Art.atlas_texture()
	Art.atlas_texture()
	check(Art.atlas_builds <= builds_before + 1 and Art.atlas_texture() != null, "the atlas is built at most once (cached)")
	var expected := 0
	for kind in range(Art.Kind.STREAK + 1):
		expected += Art.variant_count(kind) * Art.frame_count(kind) * (2 if Art.has_fade(kind) else 1)
	var atlas := Art.atlas_image()
	check(atlas.get_width() == Art.ATLAS_WIDTH and atlas.get_height() > 0 and Art.cell_count() == expected,
		"one %dx%d atlas with %d cells (expected %d)" % [atlas.get_width(), atlas.get_height(), Art.cell_count(), expected])
	var inside := true
	var filled := true
	var crisp := true
	var fades := true
	var thinner := true
	for kind in range(Art.Kind.STREAK + 1):
		for variant in range(Art.variant_count(kind)):
			for frame in range(Art.frame_count(kind)):
				var entry := Art.cell(kind, variant, frame)
				var rect: Rect2i = entry[0] if entry.size() == 3 else Rect2i()
				inside = inside and entry.size() == 3 and Rect2i(0, 0, atlas.get_width(), atlas.get_height()).encloses(rect)
				var image := Art.cell_image(kind, variant, frame)
				var points := opaque_points(image)
				filled = filled and not points.is_empty()
				if image != null:
					for y in range(image.get_height()):
						for x in range(image.get_width()):
							var alpha := image.get_pixel(x, y).a
							crisp = crisp and (alpha < 0.01 or alpha > 0.99)
				fades = fades and Art.has_cell(kind, variant | Art.FADE, frame) == Art.has_fade(kind)
				if Art.has_fade(kind):
					var faded := opaque_points(Art.cell_image(kind, variant | Art.FADE, frame)).size()
					thinner = thinner and faded > 0 and faded < points.size()
	check(inside, "every cell lies inside the atlas")
	check(filled, "every cell has opaque texels")
	check(crisp, "every texel is fully opaque or fully clear (alpha scissor art)")
	check(fades, "settling kinds have FADE copies, short flashes do not")
	check(thinner, "every FADE copy is a thinned (dithered) version of its cell")
	var body := Art.cell_image(Art.Kind.BODY, Art.SIDE_RIGHT, 0)
	var red := 0
	var body_points := opaque_points(body)
	for point in body_points:
		var color := body.get_pixel(point.x, point.y)
		if color.r > color.g * 2.0 and color.r > color.b * 2.0:
			red += 1
	check(float(red) >= 0.85 * float(body_points.size()), "the body pieces wear the Walker's red (%d/%d)" % [red, body_points.size()])
	check(opaque_points(Art.cell_image(Art.Kind.BURST_WIDE, 0, 0)).size() > opaque_points(Art.cell_image(Art.Kind.BURST_SMALL, 0, 0)).size()
		and Art.BURST_WIDE_SIZE.x > Art.BURST_SMALL_SIZE.x, "the shotgun burst is stronger and wider than the pistol's")
	var directed := true
	var not_disc := true
	for kind: int in [Art.Kind.BURST_SMALL, Art.Kind.BURST_WIDE]:
		for octant in range(8):
			var image := Art.cell_image(kind, octant, 0)
			var points := opaque_points(image)
			var centre := Vector2(float(image.get_width()) * 0.5, float(image.get_height()) * 0.5)
			var mass := Vector2.ZERO
			for point in points:
				mass += Vector2(point) + Vector2(0.5, 0.5) - centre
			mass /= float(maxi(points.size(), 1))
			var angle := float(octant) * PI * 0.25
			directed = directed and mass.dot(Vector2(cos(angle), -sin(angle))) >= 1.5
			var radius := float(image.get_width()) * 0.5
			not_disc = not_disc and float(points.size()) < 0.6 * PI * radius * radius
	check(directed, "every burst is DIRECTED along its octant (mass centre >= 1.5 texels ahead)")
	check(not_disc, "no burst is a filled disc (< 60 % of its circle)")
	var slash := Art.cell_image(Art.Kind.SLASH, Art.SIDE_RIGHT, 0)
	var bright := 0
	for point in opaque_points(slash):
		if slash.get_pixel(point.x, point.y).get_luminance() > 0.8:
			bright += 1
	check(bright >= 20, "the slash line is a clear bright steel line (%d bright texels)" % bright)
	var shapes := {}
	for shape in range(Art.FRAGMENT_SHAPES):
		shapes[Marshalls.raw_to_base64(Art.cell_image(Art.Kind.FRAGMENT, shape, 0).get_data())] = true
	check(shapes.size() == Art.FRAGMENT_SHAPES, "five distinct fragment shapes")
	var top := row_span(Art.cell_image(Art.Kind.TOP_HALF, Art.SIDE_RIGHT, 0))
	var bottom := row_span(Art.cell_image(Art.Kind.BOTTOM_HALF, Art.SIDE_RIGHT, 0))
	check(top.y <= 15 and bottom.x >= 11 and top.x < bottom.x and top.y < bottom.y,
		"the split halves cover the upper (%s) and lower (%s) body rows" % [str(top), str(bottom)])
	var whole_rows := row_span(body)
	var whole_cols := col_span(body)
	check(whole_rows.y - whole_rows.x >= 24 and whole_cols.y - whole_cols.x >= 15, "the whole body covers the capsule footprint")
	var heap := Art.cell_image(Art.Kind.BODY, Art.SIDE_RIGHT, 3)
	check(row_span(heap).y - row_span(heap).x <= 9 and col_span(heap).y - col_span(heap).x >= 18, "the heap is low and wide (collapsed)")
	# Real transparent holes INSIDE the silhouette (rows 4..12 where the
	# uncut stadium is fully painted between columns 9 and 17).
	var stump := Art.cell_image(Art.Kind.STUMP, Art.SIDE_RIGHT, 0)
	var whole := Art.cell_image(Art.Kind.BODY, Art.SIDE_RIGHT, 0)
	var gaps := 0
	for y in range(4, 13):
		for x in range(9, 18):
			if stump.get_pixel(x, y).a < 0.5 and whole.get_pixel(x, y).a > 0.5:
				gaps += 1
	check(gaps >= 6, "the bursting silhouette has real holes through the upper body (%d)" % gaps)
	var right_image := Art.cell_image(Art.Kind.BODY, Art.SIDE_RIGHT, 1)
	var left_image := Art.cell_image(Art.Kind.BODY, Art.SIDE_LEFT, 1)
	var mirrored := right_image.get_size() == left_image.get_size()
	if mirrored:
		for y in range(right_image.get_height()):
			for x in range(right_image.get_width()):
				mirrored = mirrored and (right_image.get_pixel(x, y).a > 0.5) == (left_image.get_pixel(right_image.get_width() - 1 - x, y).a > 0.5)
	check(mirrored, "SIDE_LEFT is the mirrored silhouette of SIDE_RIGHT")
	var material := Art.upright_material()
	check(material.shader.code == GunArt.SHADER_CODE and material.shader.code.contains("filter_nearest")
		and material.shader.code.contains("ALPHA_SCISSOR_THRESHOLD"), "the shared nearest / alpha-scissor atlas shader")
	check(Art.quad() == Art.quad() and Art.upright_material() == material and Art.quad().material == material,
		"one cached quad and material")
	var source := FileAccess.get_file_as_string(ART_PATH)
	check(Art.atlas_texture().resource_path == "res://assets/sprites/effects/weapon_death.png"
		and not source.contains("http") and not source.contains("Image.create("),
		"uses the packaged death sheet without downloads or runtime painting")


# ---------------------------------------------------------------- bounds --

func request(profile: int, index: int) -> Dictionary:
	return {"profile": profile, "point": Vector3(float(index), 0.0, 0.0), "direction": Vector3.RIGHT, "seed": index,
		"victim_id": 1000 + index, "attack_id": index}


func new_fx(flow: RunFlow) -> Node3D:
	var fx: Node3D = (load(FX_PATH) as GDScript).new()
	root.add_child(fx)
	fx.call(&"setup", flow)
	return fx


func live(fx: Node3D) -> int:
	return int(fx.call(&"live_count"))


func reserved(fx: Node3D) -> int:
	return int(fx.call(&"reserved_pieces"))


func admit(fx: Node3D, profile: int, index: int) -> bool:
	return bool(fx.call(&"admit", request(profile, index)))


func _test_bounds() -> void:
	var flow := RunFlow.new()
	var fx := new_fx(flow)
	var view := fx.call(&"view_node") as MultiMeshInstance3D
	check(live(fx) == 0 and reserved(fx) == 0 and fx.get_child_count() == 1 and view != null
		and view.multimesh.instance_count == Profiles.MAX_PIECES and view.multimesh.visible_instance_count == 0,
		"a fresh renderer: no record, one view with 256 pooled instances")
	check(admit(fx, Profiles.PISTOL, 0) and live(fx) == 1 and reserved(fx) == Profiles.piece_count(Profiles.PISTOL),
		"one admission reserves its profile's pieces")
	var copies: Array = fx.call(&"records")
	var plain := copies.size() == 1
	for entry: Dictionary in copies:
		plain = plain and is_plain(entry) and entry.has("point") and entry.has("profile")
	check(plain, "records() hands out plain value copies (no node or provenance)")
	for index in range(1, 32):
		admit(fx, Profiles.PISTOL, index)
	check(live(fx) == 32 and int(fx.get("evicted")) == 0, "32 live records, nothing evicted")
	check(admit(fx, Profiles.PISTOL, 32) and live(fx) == 32 and int(fx.get("evicted")) == 1
		and int((fx.call(&"records") as Array)[0]["victim_id"]) == 1001
		and int((fx.call(&"records") as Array)[31]["victim_id"]) == 1032, "the 33rd death evicts exactly the OLDEST record")
	var epoch_before := int(fx.call(&"epoch"))
	fx.call(&"clear")
	check(live(fx) == 0 and reserved(fx) == 0 and int(fx.call(&"epoch")) == epoch_before + 1 and int(fx.get("cleared_records")) == 32,
		"clear() drops every record and moves the epoch")
	fx.call(&"clear")
	check(live(fx) == 0 and int(fx.get("cleared_records")) == 32 and int(fx.get("clears")) == 2, "clear() is idempotent")
	for index in range(21):
		admit(fx, Profiles.SHOTGUN, 100 + index)
	check(live(fx) == 21 and reserved(fx) == 252, "21 shotgun deaths reserve 252 pieces")
	var evicted_before := int(fx.get("evicted"))
	admit(fx, Profiles.SHOTGUN, 121)
	check(int(fx.get("evicted")) == evicted_before + 1 and reserved(fx) <= Profiles.MAX_PIECES and live(fx) == 21,
		"the 22nd shotgun evicts the oldest to stay within 256 pieces (%d)" % reserved(fx))
	admit(fx, Profiles.PISTOL, 122)
	check(reserved(fx) <= Profiles.MAX_PIECES and int(fx.get("evicted")) == evicted_before + 2, "a mixed admission evicts only as needed")
	check(int(fx.get("peak_reserved")) <= Profiles.MAX_PIECES and int(fx.get("peak_records")) <= Profiles.MAX_RECORDS,
		"the high-water marks never exceed the bounds")
	fx.call(&"clear")
	admit(fx, Profiles.PISTOL, 200)
	fx.call(&"advance", 0.79)
	var alive_late := live(fx) == 1
	fx.call(&"advance", 0.02)
	check(alive_late and live(fx) == 0 and int(fx.get("retired")) == 1, "a pistol death retires after 0.8 active seconds")
	admit(fx, Profiles.SCYTHE, 201)
	for index in range(59):
		fx.call(&"advance", STEP)
	var before_end := live(fx) == 1
	fx.call(&"advance", STEP)
	fx.call(&"advance", STEP)
	check(before_end and live(fx) == 0, "a scythe death lives at most 1.0 active second")
	admit(fx, Profiles.SHOTGUN, 202)
	for bad: float in [0.0, -1.0, NAN, INF]:
		fx.call(&"advance", bad)
	check(live(fx) == 1 and float((fx.call(&"records") as Array)[0]["age"]) == 0.0,
		"zero / negative / NaN / INF deltas never age a record")
	fx.call(&"advance", 5.0)
	check(live(fx) == 0, "one long step simply ends the effect (no catch-up, no backlog)")
	flow.request(RunFlow.State.PAUSED)
	var refused_before := int(fx.get("refused_flow"))
	check(not admit(fx, Profiles.PISTOL, 300) and int(fx.get("refused_flow")) == refused_before + 1, "PAUSED refuses admission")
	flow.request(RunFlow.State.PLAYING)
	flow.request(RunFlow.State.UPGRADE)
	check(admit(fx, Profiles.PISTOL, 301), "a same-frame UPGRADE still admits the genuine death")
	flow.request(RunFlow.State.PLAYING)
	flow.request(RunFlow.State.AREA_TRAVEL)
	check(not admit(fx, Profiles.PISTOL, 302), "AREA_TRAVEL refuses admission")
	var secured_flow := RunFlow.new()
	var secured_fx := new_fx(secured_flow)
	secured_flow.secure()
	check(not admit(secured_fx, Profiles.PISTOL, 303), "a secured run refuses admission")
	var result_flow := RunFlow.new()
	var result_fx := new_fx(result_flow)
	result_flow.request(RunFlow.State.RESULT)
	check(not admit(result_fx, Profiles.PISTOL, 304), "RESULT refuses admission")
	flow.request(RunFlow.State.PLAYING)
	fx.call(&"close")
	check(bool(fx.call(&"is_closed")) and live(fx) == 0 and not admit(fx, Profiles.PISTOL, 305)
		and int(fx.get("refused_closed")) == 1, "close() clears and refuses every later admission")
	fx.call(&"clear")
	fx.call(&"advance", STEP)
	check(not admit(fx, Profiles.SCYTHE, 306) and bool(fx.call(&"is_closed")), "nothing reopens a closed renderer")
	var fresh := new_fx(RunFlow.new())
	var invalid_before := int(fresh.get("refused_invalid"))
	check(not bool(fresh.call(&"admit", {"profile": 9, "point": Vector3.ZERO}))
		and not bool(fresh.call(&"admit", {"profile": 1, "point": Vector3(NAN, 0.0, 0.0)})) and live(fresh) == 0
		and int(fresh.get("refused_invalid")) == invalid_before + 2, "invalid requests are refused and counted")
	for index in range(40):
		admit(fresh, [Profiles.PISTOL, Profiles.SHOTGUN, Profiles.SCYTHE][index % 3], 400 + index)
	for index in range(30):
		fresh.call(&"advance", STEP)
	fresh.call(&"clear")
	check(int(fresh.get("admitted")) == live(fresh) + int(fresh.get("evicted")) + int(fresh.get("retired"))
		+ int(fresh.get("cleared_records")), "every admitted record is accounted for (live + evicted + retired + cleared)")
	admit(fresh, Profiles.PISTOL, 500)
	fresh.call(&"refresh")
	var fresh_view := fresh.call(&"view_node") as MultiMeshInstance3D
	check(int(fresh.get("drawn_pieces")) == 0 and fresh_view.multimesh.visible_instance_count == 0,
		"without a camera nothing is drawn")
	check(fresh.get_child_count() == 1, "no node is created per death (one view only)")
	fx.queue_free()
	secured_fx.queue_free()
	result_fx.queue_free()
	await process_frame
	await process_frame
	check(not is_instance_valid(fx) and not is_instance_valid(secured_fx) and not is_instance_valid(result_fx),
		"freed renderers are gone (teardown)")
	var another := new_fx(RunFlow.new())
	check(live(another) == 0 and int(another.get("admitted")) == 0 and int(another.get("evicted")) == 0,
		"a new renderer shares no record state (no static leak)")
	fresh.queue_free()
	another.queue_free()
	await process_frame
