extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER SKILL EXPANSION: the six new skills (two per character) through
# the shipped catalog, the real UpgradeState/LevelUpController and REAL
# composed arenas (real Player triggers, swings and dashes, real bullets in
# real physics frames, enemies spawned through the arena's SpawnDirector, the
# Arena's ONE kill pipeline). Headless.
#
#   data        ten own cards per character, ids/ranks/values of the approved
#               rank document, prerequisites, empty artwork, translations, no
#               hidden balance change to the earlier cards
#   pool        Blood Path waits for Bleeding Edge 1 in seeded offers AND
#               rerolls (model + the real level-up modal, crafted pick refused),
#               offers never shrink below min(3, candidates), five slots with
#               new skills, ranks after the limit, earlier endless fallback
#   steady      Steady Hand: 1 s of ACTIVE stillness (pause/modal freeze it),
#               movement discards, firing while charging keeps the charge,
#               +50 % of one trigger, Hot Barrel + Steady Hand rank 3 = 3x the
#               budget (not 4x) BEFORE Split Shot and BEFORE crit, real bullets
#               deal exactly that, reference budget unchanged, travel clears
#   powder      Powder Mark: real flights, three DIFFERENT triggers mark, one
#               count per target and trigger, pierce counts each target once,
#               renewal, expiry, stored damage, a NEW real bullet kills the
#               marked target (preconditions and "info: powder" diagnostics of
#               target, bullets, mark and flow printed) and it explodes
#               (radius, wall, flat damage), a blast kill never chains, removal
#               is no death, one kill/XP/drop, 32 marks, 32 queued blasts with
#               4 per step and an overflow that loses only the blast, travel
#   backpedal   Backpedal: desired movement vs aim (60 deg), regular trigger
#               only (Double Blast never triggers), 0.4 s active, 0.5 s lock,
#               forward ends it, real walking distance, additive walk cap,
#               unchanged collision mask, pause, travel
#   shrapnel    Shrapnel Charge: evenly selected pellets, 75 x 2 at rank 1
#               (500 volley damage, x100 unit), real range-end and first-hit shards on the
#               floor, a wall stops pellets without shards, one enemy once,
#               Double Blast has none, 32 shards, 2.5 s active, pause, travel
#   blood_path  Blood Path: Sand Step phasing confirmed (mask), activation by a
#               bleeding contact only (primary OR inherited from a real spread;
#               a healthy contact never), never retroactive, extension once per
#               dash at the same tick strength capped at duration + 2 s
#               (inherited stays inherited), trail damage once per enemy and
#               dash, no hit through a wall, no new bleed, secondary deaths
#               start no chain, a REAL wall-slide dash (bent trail on the real
#               path), the per-segment broadphase of a U polyline and the
#               rolling 12-segment cap (model level), 2 s active, pause, travel
#   Effect visuals are checked through the models' OWNED nodes and their
#   ownership metadata (count, unique names, shared mesh, visible, real
#   footprint, placement), never through node names alone.
#   harvest     Harvest Swing: three distinct direct targets, one stored charge
#               consumed by the next swing even on a miss, +40 % on direct
#               damage only (bleed unchanged), no self-recharge, Whirlwind is
#               one attack, travel clears
#   previews    every rank of the six cards: one primary benefit, numbers from
#               the real before/after stats, exact EN texts of the approved
#               preview lines, German/Polish decimal comma, pseudo locale
#   lifecycle   Restart frees every effect and visual, the secured-finale
#               cancellation, a result freezes everything
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "CHARACTER SKILL EXPANSION checks=N failures=M sections=10/10".
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/character_skill_expansion.gd
# GameInput, GameLocale, GameAudio and GameProgress leases are taken BEFORE
# the first scene; the real input/locale/audio/progress files are compared by
# SHA-256 before and after, and the shared upgrade resources are compared by
# value. Autoloads are fetched from /root at runtime.
# ---------------------------------------------------------------------------

const Characters := preload("res://scripts/characters/character_catalog.gd")
const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ShrapnelContext := preload("res://scripts/combat/shrapnel_context.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ShrapnelField := preload("res://scripts/combat/shrapnel_field.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const EffectQueriesScript := preload("res://scripts/combat/effect_queries.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")
const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CHOICE_ARTWORK := "res://data/ui/choice_artwork.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const NEW_IDS := {
	GUNSLINGER: [&"steady_hand", &"powder_mark"],
	SCATTERGUNNER: [&"backpedal", &"shrapnel_charge"],
	REAPER: [&"blood_path", &"harvest_swing"],
}
const SECTION_MINIMUMS := {"data": 90, "pool": 45, "steady": 22, "powder": 38, "backpedal": 18, "shrapnel": 21,
	"blood_path": 52, "harvest": 15, "previews": 80, "lifecycle": 11}

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var captured: Array = []
var section := ""
var section_counts := {}
var sections_complete := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(name: String) -> void:
	section = name
	section_counts[name] = 0
	print("SECTION ", name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func sync_physics() -> void:
	# A known point: right BEFORE a physics step is processed (physics_frame is
	# emitted before Node._physics_process). From here, every further
	# `await physics_frame` covers exactly one processed physics step.
	await process_frame
	await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func seeded(value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = value
	return rng


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var shared_before := _shared_snapshot()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	# CHANGED CONTRACT (package 2b, docs/SHARED_PROGRESSION.md): rerolls are
	# the shared node; the reroll-assisted offer search below keeps its
	# intention through an explicit owned fixture.
	SharedFixture.own_legacy_rerolls(gp)
	gl.set_locale_now("en")
	begin_section("data")
	_test_data()
	end_section()
	begin_section("pool")
	_test_pool_model()
	await _test_pool_arena()
	end_section()
	begin_section("steady")
	await _test_steady_hand()
	end_section()
	begin_section("powder")
	await _test_powder_flight()
	await _test_powder_explosion()
	await _test_powder_bounds()
	end_section()
	begin_section("backpedal")
	await _test_backpedal()
	end_section()
	begin_section("shrapnel")
	await _test_shrapnel()
	end_section()
	begin_section("blood_path")
	await _test_blood_path()
	await _test_blood_path_inherited()
	await _test_blood_path_curve()
	end_section()
	begin_section("harvest")
	await _test_harvest_swing()
	end_section()
	begin_section("previews")
	_test_previews()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(_shared_snapshot() == shared_before, "the shared upgrade/weapon resources are unchanged")
	await create_timer(0.3, true, false, true).timeout
	print("CHARACTER SKILL EXPANSION checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _shared_snapshot() -> String:
	# Value snapshot of every shared resource a test could touch by mistake.
	var parts := PackedStringArray()
	for definition: UpgradeDefinition in Catalog.all():
		parts.append("%s|%s|%d|%s|%s|%s" % [definition.id, var_to_str(definition.rank_values), definition.max_rank,
			var_to_str(definition.prerequisites), str(definition.weight), str(definition.artwork)])
	for index in range(Characters.count()):
		var weapon: WeaponDefinition = Characters.get_definition(index).weapon
		parts.append("%s|%f|%f|%d|%f" % [weapon.display_name, weapon.damage, weapon.base_interval, weapon.projectiles,
			weapon.bleed_duration])
	return "\n".join(parts)


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func character(index: int) -> CharacterDefinition:
	return Characters.get_definition(index)


func new_arena(character_index: int, mode: int = 0) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 9393)
	arena.set("upgrade_seed", 6363)
	arena.set("area_seed", 77)
	# Every other stream fixed too (0 would randomize loot, bosses, oases and
	# mutations per run): a fixture result must be reproducible.
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	# The real director path; the actor stands still (instance speed 0) but
	# keeps its real physics step, collisions and bleed. XP 0 unless asked, so
	# kills never open a level-up modal by accident.
	var hero: Node3D = arena.player
	var at := hero.global_position + offset
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": xp}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func place(arena: Node, enemy: Node3D, offset: Vector3) -> void:
	# Put a (knocked-back) test actor back on its mark.
	var hero: Node3D = arena.player
	enemy.set("knockback_velocity", Vector3.ZERO)
	enemy.global_position = hero.global_position + offset


func give(arena: Node, id: StringName, ranks: int) -> bool:
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func raise_to(arena: Node, id: StringName, rank: int) -> bool:
	# Real Player boundary until the rank is reached (a level-up choice in
	# the same arena may already have bought a rank of it).
	var upgrades: UpgradeState = arena.player.upgrades
	var guard := 0
	while upgrades.get_rank(id) < rank and guard < 8:
		guard += 1
		if not bool(arena.player.apply_upgrade(id)):
			break
	return upgrades.get_rank(id) >= rank


func pin_aim(arena: Node, direction: Vector3) -> void:
	# Pad aim with the right stick at rest: Player keeps its last stick
	# direction (CONTROLLER AIM), so the live aim of every physics step is
	# exactly `direction` (headless has no meaningful mouse ray).
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = direction.normalized()


func unpin_aim() -> void:
	gi._on_keyboard_mouse_activity()


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func fire(arena: Node, direction: Vector3) -> void:
	# One REAL trigger/swing through Player._perform_attack (the same method
	# the held attack input calls), cooldown reset first.
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "TestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


func tagged_visuals(effects: Node, kind: StringName) -> Array[Node]:
	# Live effect-root children carrying this effect kind's ownership tag.
	# Never by name: Godot renames a duplicate sibling ("@Name@N").
	var result: Array[Node] = []
	for child in effects.get_children():
		if not child.is_queued_for_deletion() and StringName(child.get_meta(&"skill_effect", &"")) == kind:
			result.append(child)
	return result


func visual_problem(effects: Node, kind: StringName, owned: Array, mesh: Mesh, expected: int) -> String:
	# "" when the effect root shows EXACTLY the model's owned visuals: as many
	# as expected, each a tagged, uniquely named, visible MeshInstance3D child
	# of the effect root using the shared mesh with a real (non-degenerate)
	# footprint. Otherwise the first problem found.
	if owned.size() != expected:
		return "the model owns %d visuals, expected %d" % [owned.size(), expected]
	var tagged := tagged_visuals(effects, kind)
	if tagged.size() != owned.size():
		return "%d tagged nodes under the effect root, %d owned by the model" % [tagged.size(), owned.size()]
	var names := {}
	for item: Variant in owned:
		var visual := item as MeshInstance3D
		if visual == null or not is_instance_valid(visual) or not tagged.has(visual):
			return "an owned visual is not a tagged child of the effect root"
		if visual.mesh != mesh:
			return "%s does not use the shared mesh" % String(visual.name)
		if not visual.is_visible_in_tree():
			return "%s is hidden" % String(visual.name)
		var footprint := visual.get_aabb().size * visual.global_transform.basis.get_scale()
		if footprint.x < 0.03 or footprint.z < 0.03:
			return "%s has a degenerate footprint %s" % [String(visual.name), str(footprint)]
		if names.has(String(visual.name)):
			return "duplicate name %s" % String(visual.name)
		names[String(visual.name)] = true
	return ""


var deaths := {}


func record_death(enemy: Node3D) -> void:
	# `defeated` fires after death_cause is set (Enemy DAMAGE ATTRIBUTION).
	deaths[enemy.get_instance_id()] = int(enemy.get("death_cause"))


func watch_death(enemy: Node3D) -> int:
	enemy.connect(&"defeated", record_death)
	return enemy.get_instance_id()


func death_cause_of(id: int) -> int:
	return int(deaths.get(id, -1))


func flow_name(arena: Node) -> String:
	return str(RunFlow.State.find_key(int(arena.flow_state)))


func first_on_line(arena: Node, from: Vector3, to: Vector3) -> Object:
	# The first collider a bullet ray (layers 1 | 4) meets between the points.
	var hero: Node3D = arena.player
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 4)
	query.hit_from_inside = true
	var hit := hero.get_world_3d().direct_space_state.intersect_ray(query)
	return hit.get("collider", null) if not hit.is_empty() else null


func powder_diag(arena: Node, target: Variant, label: String) -> void:
	# Diagnostics of the target, live bullets, the mark and the flow.
	# target is Variant so an already freed corpse reaches the validity guard
	# instead of failing the typed-argument check at the call site.
	var hero: Node3D = arena.player
	var marks: PowderMarks = arena.combat.powder_marks
	var bullet_lines := PackedStringArray()
	for node: Node in arena.bullets.get_children():
		var bullet := node as Node3D
		bullet_lines.append("%s offset=%s life=%.3f hits=%s queued=%s" % [String(bullet.name),
			str(bullet.global_position - hero.global_position), float(bullet.get("lifetime")), str(bullet.get("hit_log")),
			str(bullet.is_queued_for_deletion())])
	var valid: bool = is_instance_valid(target) and target is Node3D
	var live: Node3D = null
	if valid:
		live = target
	print("info: powder %s flow=%s target_valid=%s offset=%s health=%s dead=%s cause=%s marked=%s mark_left=%.2f bullets_spawned=%d live_bullets=[%s] queued=%d done=%d kills=%d" % [
		label, flow_name(arena), str(valid), str(live.global_position - hero.global_position) if valid else "-",
		str(live.get("health")) if valid else "-", str(live.get("is_dead")) if valid else "-",
		str(live.get("death_cause")) if valid else "-", str(marks.is_marked(live)), marks.remaining_seconds(live),
		int(arena.combat.bullets_spawned), "; ".join(bullet_lines), marks.explosions_queued, marks.explosions_done,
		int(arena.kill_count)])


func kill_with_new_bullet(arena: Node, target: Node3D, direction: Vector3, max_steps: int) -> Dictionary:
	# ONE real trigger, then bounded waiting until the target died or every
	# bullet of that trigger is gone. Returns what really happened.
	var spawned_before: int = arena.combat.bullets_spawned
	var id := target.get_instance_id()
	fire(arena, direction)
	var spawned := int(arena.combat.bullets_spawned) - spawned_before
	var waited := 0
	while waited < max_steps and death_cause_of(id) < 0:
		await physics_frame
		waited += 1
		if arena.bullets.get_child_count() == 0 and death_cause_of(id) < 0:
			break
	return {"spawned": spawned, "steps": waited, "cause": death_cause_of(id)}


func travel(arena: Node) -> bool:
	arena.travel.debug_enabled = true
	var started := bool(arena.travel.debug_travel_now(true))
	await frames(8)
	return started


func own_ids(character_index: int) -> Array[StringName]:
	var result: Array[StringName] = []
	for definition in Catalog.for_character(character(character_index).id):
		if not definition.character_tags.has("*"):
			result.append(definition.id)
	return result


func meet_prerequisites(state: UpgradeState, id: StringName) -> void:
	var definition := state.get_definition(id)
	if definition == null:
		return
	for key: Variant in definition.prerequisites.keys():
		meet_prerequisites(state, StringName(key))
		while state.get_rank(StringName(key)) < int(definition.prerequisites[key]):
			if not state.apply(StringName(key)):
				break


# ----------------------------------------------------------------- data --

func _test_data() -> void:
	check(Catalog.validate().is_empty(), "the upgrade catalog validates (%s)" % str(Catalog.validate()))
	var artwork := load(CHOICE_ARTWORK) as ChoiceArtwork
	for index in [GUNSLINGER, SCATTERGUNNER, REAPER]:
		var owned := own_ids(index)
		check(owned.size() == 10, "%s: ten own skills (%d)" % [character(index).id, owned.size()])
		var state := UpgradeState.new(character(index))
		check(state.pool.size() == 12, "%s: ten own skills + Dune Mastery + Dune Sight in the pool" % character(index).id)
		for id: StringName in NEW_IDS[index]:
			var definition: UpgradeDefinition = Catalog.get_definition(id)
			check(definition != null and owned.has(id), "%s owns %s" % [character(index).id, id])
			check(definition.max_rank == 3 and definition.enabled_in_runs and not definition.requires_exhausted_pool,
				"%s: three ranks, enabled, a normal build skill" % id)
			check(UpgradeState.is_build_skill(definition), "%s takes a skill slot" % id)
			check(definition.artwork == null and (artwork == null or not artwork.by_id.has(id)),
				"%s: the artwork area stays empty (no texture, no override)" % id)
			check(definition.character_tags == PackedStringArray([String(character(index).id)]),
				"%s: offered to its character only, no meta unlock" % id)
			for other in [GUNSLINGER, SCATTERGUNNER, REAPER]:
				if other != index:
					check(not own_ids(other).has(id), "%s is not in the %s pool" % [id, character(other).id])
			for locale in ["de", "pl"]:
				var translation: Translation = TranslationServer.get_translation_object(locale)
				for message in [definition.display_name, definition.description]:
					var target := String(translation.get_message(message))
					check(not target.is_empty() and target != message, "%s translates %s" % [locale, message])
	check(Catalog.get_definition(&"blood_path").prerequisites == {"bleeding_edge": 1},
		"Blood Path's only prerequisite is Bleeding Edge rank 1")
	for id: StringName in [&"steady_hand", &"powder_mark", &"backpedal", &"shrapnel_charge", &"harvest_swing"]:
		check(Catalog.get_definition(id).prerequisites.is_empty(), "%s has no prerequisite" % id)
	# The approved starting values, read back through the ONE stat builder.
	_rank_values(GUNSLINGER, &"steady_hand", "steady_hand_bonus", [0.5, 0.75, 1.0])
	_rank_values(GUNSLINGER, &"powder_mark", "powder_mark_fraction", [0.6, 0.9, 1.2])
	_rank_values(GUNSLINGER, &"powder_mark", "powder_mark_radius", [1.5, 1.75, 2.0])
	_rank_values(SCATTERGUNNER, &"backpedal", "backpedal_speed_bonus", [0.2, 0.3, 0.4])
	_rank_values(SCATTERGUNNER, &"shrapnel_charge", "shrapnel_count", [2.0, 3.0, 4.0])
	_rank_values(SCATTERGUNNER, &"shrapnel_charge", "shrapnel_fraction", [0.3, 0.45, 0.6])
	var prereq := {&"sharpened_edge": 1, &"bleeding_edge": 1}
	_rank_values(REAPER, &"blood_path", "blood_path_seconds", [1.0, 1.5, 2.0], prereq)
	_rank_values(REAPER, &"blood_path", "blood_path_fraction", [0.3, 0.45, 0.6], prereq)
	_rank_values(REAPER, &"harvest_swing", "harvest_swing_bonus", [0.4, 0.6, 0.8])
	check(near(WeaponStats.STEADY_CHARGE_SECONDS, 1.0) and near(WeaponStats.BACKPEDAL_SECONDS, 0.4)
		and near(WeaponStats.BACKPEDAL_LOCK_SECONDS, 0.5) and near(WeaponStats.BACKPEDAL_MAX_ANGLE, 60.0)
		and WeaponStats.HARVEST_MIN_TARGETS == 3, "approved timing rules: 1 s, 0.4 s, 0.5 s, 60 deg, 3 targets")
	check(PowderMarks.MARK_HITS == 3 and near(PowderMarks.MARK_SECONDS, 4.0) and PowderMarks.MAX_MARKS == 32
		and PowderMarks.MAX_QUEUE == 32 and PowderMarks.MAX_EXPLOSIONS_PER_STEP == 4, "Powder Mark limits 3 / 4 s / 32 / 32 / 4")
	check(ShrapnelField.MAX_SHARDS == 32 and near(ShrapnelField.LIFETIME, 2.5), "Shrapnel limits 32 / 2.5 s")
	check(near(BloodTrail.TRAIL_SECONDS, 2.0) and near(BloodTrail.TRAIL_WIDTH, 0.9) and BloodTrail.MAX_SEGMENTS_PER_DASH == 12
		and BloodTrail.MAX_SEGMENTS == 24 and near(BloodTrail.MAX_EXTRA_SECONDS, 2.0), "Blood Path limits 2 s / 0.9 m / 12 / 24 / +2 s")
	# A skill only acts on its own weapon style; Blood Path needs bleed.
	var reaper := character(REAPER)
	var pistol := character(GUNSLINGER)
	var everything: Array = Catalog.all()
	check(near(WeaponStats.build(reaper.weapon, {&"steady_hand": 3, &"powder_mark": 3}, everything).steady_hand_bonus, 0.0)
		and near(WeaponStats.build(reaper.weapon, {&"powder_mark": 3}, everything).powder_mark_fraction, 0.0),
		"projectile skills do nothing on the scythe")
	check(near(WeaponStats.build(pistol.weapon, {&"harvest_swing": 3}, everything).harvest_swing_bonus, 0.0),
		"Harvest Swing does nothing on the pistol")
	check(near(WeaponStats.build(reaper.weapon, {&"blood_path": 3}, Catalog.for_character(&"desert_reaper")).blood_path_seconds, 0.0),
		"Blood Path without bleed has no effect (never a no-effect offer)")
	# Reference budgets: the noncritical normal trigger after ordinary upgrades.
	# Step 7 scale contract (Changed-Contracts-DE.md "Fix07"): reference_volley()
	# is absolute damage, x100 at the source (pistol 1 -> 100, shotgun 5 -> 500,
	# Extra Pellets 3 8 -> 800, scythe 2 -> 200). Tolerances are unchanged.
	check(near(WeaponStats.build(pistol.weapon, {}, everything).reference_volley(), 100.0)
		and near(WeaponStats.build(pistol.weapon, {&"split_shot": 3}, everything).reference_volley(), 100.0, 0.0001),
		"pistol reference 100, Split Shot shares (not multiplies) it")
	var shotgun := character(SCATTERGUNNER)
	check(near(WeaponStats.build(shotgun.weapon, {}, everything).reference_volley(), 500.0)
		and near(WeaponStats.build(shotgun.weapon, {&"extra_pellets": 3}, everything).reference_volley(), 800.0, 0.001),
		"shotgun reference 500 volley damage; Extra Pellets 3 -> 800")
	check(near(WeaponStats.build(reaper.weapon, {}, everything).reference_volley(), 200.0), "scythe reference: one 200 hit")
	# No hidden balance change: the earlier cards build identical stats with
	# and without the six new definitions in the pool.
	for index in [GUNSLINGER, SCATTERGUNNER, REAPER]:
		var full := Catalog.for_character(character(index).id)
		var old: Array = []
		for definition in full:
			if not NEW_IDS[index].has(definition.id):
				old.append(definition)
		var rng := seeded(4100 + index)
		var identical := true
		for sample in range(40):
			var ranks := {}
			for definition: UpgradeDefinition in old:
				if definition.is_uncapped() or UpgradeState.is_insight_card(definition):
					continue
				ranks[definition.id] = rng.randi_range(0, definition.max_rank)
			var with_new := WeaponStats.build(character(index).weapon, ranks, full)
			var without := WeaponStats.build(character(index).weapon, ranks, old)
			if not with_new.changed_fields(without).is_empty():
				identical = false
		check(identical, "%s: 40 random builds of the earlier cards are unchanged by the expansion" % character(index).id)
	for entry in WeaponStats.DISPLAY:
		var label := String(entry[1])
		if ["Steady Hand bonus", "Powder Mark blast", "Powder Mark radius", "Backpedal walk speed", "Shrapnel per shot",
				"Shrapnel damage", "Blood Path bleed extension", "Blood Path trail damage", "Harvest Swing bonus"].has(label):
			for locale in ["de", "pl"]:
				check(not String(TranslationServer.get_translation_object(locale).get_message(label)).is_empty(),
					"%s stat label translated: %s" % [locale, label])


func _rank_values(index: int, id: StringName, field: String, expected: Array, extra: Dictionary = {}) -> void:
	var definition := character(index)
	var pool := Catalog.for_character(definition.id)
	for rank in range(1, 4):
		var ranks := extra.duplicate()
		ranks[id] = rank
		var stats := WeaponStats.build(definition.weapon, ranks, pool)
		var value := stats.get_field_value(field)
		check(near(value, float(expected[rank - 1]), 0.0001), "%s rank %d: %s = %s (%.4f)" % [id, rank, field,
			str(expected[rank - 1]), value])


# ----------------------------------------------------------------- pool --

func _offers_never(state: UpgradeState, id: StringName, label: String) -> void:
	var never := true
	var sizes_ok := true
	var reroll_never := true
	var reroll_sizes_ok := true
	for value in range(1, 301):
		var candidates := state.get_offer_candidates()
		var offer := state.generate_offers(seeded(value), 3)
		if offer.has(id):
			never = false
		var unique := {}
		for card in offer:
			unique[card] = true
		if offer.size() != mini(3, candidates.size()) or unique.size() != offer.size():
			sizes_ok = false
		var drawn := state.generate_reroll(seeded(value + 7000), offer, 3)
		if drawn.has(id):
			reroll_never = false
		if not drawn.is_empty() and drawn.size() != mini(3, candidates.size()):
			reroll_sizes_ok = false
	check(never, "%s: %s is never offered (300 seeds)" % [label, id])
	check(sizes_ok, "%s: offers keep min(3, candidates) distinct cards (no empty slot)" % label)
	check(reroll_never, "%s: %s never appears in a reroll (300 seeds)" % [label, id])
	check(reroll_sizes_ok, "%s: rerolls keep the full offer size" % label)


func _test_pool_model() -> void:
	var state := UpgradeState.new(character(REAPER))
	check(state.check_rank_up(&"blood_path") == UpgradeState.REASON_PREREQUISITE, "a fresh Reaper cannot take Blood Path")
	check(not state.apply(&"blood_path") and state.get_rank(&"blood_path") == 0, "a crafted Blood Path is refused at apply()")
	_offers_never(state, &"blood_path", "fresh Reaper")
	check(state.apply(&"sharpened_edge"), "Sharpened Edge rank 1")
	check(state.check_rank_up(&"blood_path") == UpgradeState.REASON_PREREQUISITE, "Sharpened Edge alone is not Bleeding Edge")
	_offers_never(state, &"blood_path", "Sharpened Edge only")
	check(state.apply(&"bleeding_edge"), "Bleeding Edge rank 1")
	check(state.check_rank_up(&"blood_path") == UpgradeState.OK_REASON and state.get_offer_candidates().has(&"blood_path"),
		"after Bleeding Edge 1 Blood Path is a candidate")
	var offered := false
	var rerolled := false
	for value in range(1, 301):
		var offer := state.generate_offers(seeded(value), 3)
		if offer.has(&"blood_path"):
			offered = true
		elif state.generate_reroll(seeded(value + 9000), offer, 3).has(&"blood_path"):
			rerolled = true
	check(offered and rerolled, "Blood Path is offered and rerolled into once available")
	# Five slots per character, new skills included.
	_five_slots(GUNSLINGER, [&"steady_hand", &"powder_mark", &"quickdraw", &"heavy_rounds", &"deadeye"], &"split_shot")
	_five_slots(SCATTERGUNNER, [&"backpedal", &"shrapnel_charge", &"fast_pump", &"buckshot", &"tight_choke"], &"extra_pellets")
	_five_slots(REAPER, [&"sharpened_edge", &"bleeding_edge", &"blood_path", &"harvest_swing", &"sand_step"], &"swift_cuts")
	# A full build of OLD skills refuses every new skill (and vice versa above).
	var old_build := UpgradeState.new(character(GUNSLINGER))
	for id: StringName in [&"quickdraw", &"heavy_rounds", &"split_shot", &"deadeye", &"piercing_rounds"]:
		old_build.apply(id)
	check(old_build.check_rank_up(&"steady_hand") == UpgradeState.REASON_BUILD_FULL
		and old_build.check_rank_up(&"powder_mark") == UpgradeState.REASON_BUILD_FULL, "new skills need a free slot too")


func _five_slots(index: int, picks: Array[StringName], sixth: StringName) -> void:
	var name := String(character(index).id)
	var state := UpgradeState.new(character(index))
	var count := 0
	for id in picks:
		check(state.apply(id), "%s: %s selected" % [name, id])
		count += 1
		check(state.get_selected_count() == count, "%s: %s takes exactly one slot (%d)" % [name, id, count])
	check(state.is_build_full(), "%s: five skills selected" % name)
	check(state.check_rank_up(sixth) == UpgradeState.REASON_BUILD_FULL and not state.apply(sixth),
		"%s: a sixth skill (%s) is refused" % [name, sixth])
	var new_ranks_ok := true
	for id: StringName in NEW_IDS[index]:
		if picks.has(id) and not state.is_eligible(id):
			new_ranks_ok = false
	check(new_ranks_ok, "%s: the selected new skills stay upgradable after the slot limit" % name)
	var only_selected := true
	for value in range(1, 61):
		for id in state.generate_offers(seeded(value), 3):
			if not picks.has(id) and id != &"dune_mastery":
				only_selected = false
	check(only_selected, "%s: a full build is offered only its own ranks" % name)
	var guard := 0
	while not state.is_build_complete() and guard < 40:
		guard += 1
		var applied := false
		for id in picks:
			if state.is_eligible(id) and state.apply(id):
				applied = true
				break
		if not applied:
			break
	check(state.is_build_complete() and state.is_eligible(&"dune_mastery"),
		"%s: maxing the five (new skills included) opens Dune Mastery" % name)
	var unowned := 0
	for id in own_ids(index):
		if state.get_rank(id) == 0:
			unowned += 1
	check(unowned == 5, "%s: the endless fallback comes while five catalog skills stay unowned (%d)" % [name, unowned])


func _test_pool_arena() -> void:
	# The REAL level-up modal and its reroll for a Reaper without Bleeding Edge.
	var arena: Node = await new_arena(REAPER)
	var upgrades: UpgradeState = arena.player.upgrades
	for index in range(12):
		arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE, "queued real level-ups open the modal")
	var never := true
	var sizes_ok := true
	var rerolls := 0
	var seen_offers := 0
	for step in range(12):
		if int(arena.flow_state) != FLOW_UPGRADE or arena.level_ups.current_offer.is_empty():
			break
		var offer: Array[StringName] = arena.level_ups.current_offer.duplicate()
		seen_offers += 1
		var context: Dictionary = arena.level_ups.effective_context()
		var candidates := upgrades.get_offer_candidates(context)
		if upgrades.get_rank(&"bleeding_edge") == 0 and offer.has(&"blood_path"):
			never = false
		if offer.size() != mini(3, candidates.size()):
			sizes_ok = false
		if int(arena.level_ups.rerolls_left) > 0 and upgrades.get_rank(&"bleeding_edge") == 0:
			if bool(arena.level_ups.reroll(int(arena.level_ups.offer_version))):
				rerolls += 1
				offer = arena.level_ups.current_offer.duplicate()
				if offer.has(&"blood_path"):
					never = false
				if offer.size() != mini(3, upgrades.get_offer_candidates(context).size()):
					sizes_ok = false
		# Keep the prerequisite unmet as long as the offer allows it.
		var pick: StringName = offer[0]
		for id in offer:
			if id != &"bleeding_edge" and id != &"sharpened_edge":
				pick = id
				break
		arena.level_ups.choose(pick)
		await frames(2)
		if upgrades.get_rank(&"bleeding_edge") > 0:
			break
	check(seen_offers >= 3 and never, "real modal: no Blood Path card before Bleeding Edge 1 (%d offers)" % seen_offers)
	check(rerolls >= 1, "real modal: the reroll path was used (%d)" % rerolls)
	check(sizes_ok, "real modal: every offer and reroll shows min(3, candidates) cards")
	# A crafted Blood Path card in the frozen offer is refused at the boundary.
	var fresh: Node = await new_arena(REAPER)
	var state: UpgradeState = fresh.player.upgrades
	fresh.run_state.grant_bonus_level()
	fresh.run_state.grant_bonus_level()
	fresh.check_level_up()
	await frames(3)
	var crafted: Array[StringName] = [&"blood_path", &"swift_cuts", &"long_reach"]
	fresh.level_ups.current_offer = crafted
	var rejected_before: int = fresh.level_ups.rejected_choices
	fresh.level_ups.choose(&"blood_path")
	await frames(2)
	check(state.get_rank(&"blood_path") == 0 and int(fresh.level_ups.rejected_choices) == rejected_before + 1
		and int(fresh.flow_state) == FLOW_UPGRADE, "a crafted Blood Path choice without the prerequisite is refused, the modal stays")
	check(bool(fresh.player.apply_upgrade(&"sharpened_edge")) and bool(fresh.player.apply_upgrade(&"bleeding_edge")),
		"the prerequisite chain through the real Player boundary")
	var valid: Array[StringName] = [&"blood_path", &"swift_cuts", &"long_reach"]
	fresh.level_ups.current_offer = valid
	fresh.level_ups.choose(&"blood_path")
	await frames(2)
	check(state.get_rank(&"blood_path") == 1 and state.get_selected_count() == 3,
		"after Bleeding Edge 1 the real modal accepts Blood Path and it takes one slot")


# --------------------------------------------------------------- steady --

func _test_steady_hand() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	player.shot_requested.connect(capture)
	check(give(arena, &"steady_hand", 1), "Steady Hand rank 1 applies")
	await physics(steps(0.5))
	var half: float = player.steady_charge
	check(half > 0.35 and half < 0.65 and not bool(player.steady_ready), "0.5 s still: half charged, not ready (%.2f)" % half)
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var plain: AttackPayload = captured[0][0]
	# Step 7 scale contract (Fix07): the plain pistol shot is 100 (was 1.0).
	check(near(plain.damage, 100.0) and near(plain.steady_bonus, 0.0) and near(float(player.steady_charge), half),
		"firing while charging is a normal shot and keeps the charge")
	arena.toggle_pause()
	await frames(20)
	check(int(arena.flow_state) == FLOW_PAUSED and near(float(player.steady_charge), half), "pause freezes the charge")
	arena.toggle_pause()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(20)
	check(int(arena.flow_state) == FLOW_UPGRADE and near(float(player.steady_charge), half, 0.02), "a level-up choice freezes the charge")
	# Any card but Deadeye: the exact-damage checks below assume no crit roll.
	var pick: StringName = arena.level_ups.current_offer[0]
	for id: StringName in arena.level_ups.current_offer:
		if id != &"deadeye":
			pick = id
			break
	arena.level_ups.choose(pick)
	await frames(3)
	check(player.upgrades.get_rank(&"deadeye") == 0, "no critical chance in this fixture")
	Input.action_press(&"move_right")
	await physics(3)
	Input.action_release(&"move_right")
	check(not bool(player.steady_ready) and near(float(player.steady_charge), 0.0), "moving discards the charge")
	await physics(steps(1.1))
	check(bool(player.steady_ready) and bool(player.is_steady_hand_ready()), "1 s of active stillness: ready")
	arena.refresh_hud()
	check(String(arena.hud.ability_label.text).contains("Steady Hand: READY"), "the HUD shows Steady Hand READY (%s)" % String(arena.hud.ability_label.text))
	# The level-up choice above may have bought any Gunslinger card, so the
	# expectation is read from the LIVE stats (never a hard-coded 1.0).
	var live: WeaponStats = player.get_stats()
	var bonus := live.steady_hand_bonus
	player.hot_barrel_counter = 0
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var boosted: AttackPayload = captured[0][0]
	check(near(boosted.damage, live.damage * (1.0 + bonus), 0.0001) and near(boosted.steady_bonus, bonus) and not boosted.empowered,
		"the ready trigger deals +%d%% (%.3f), no hot salvo" % [roundi(bonus * 100.0), boosted.damage])
	check(near(boosted.reference_damage, live.reference_volley(), 0.0001) and near(boosted.crit_chance, live.crit_chance),
		"reference budget and crit chance unchanged")
	check(not bool(player.steady_ready) and near(float(player.steady_charge), 0.0) and int(player.steady_shots) == 1,
		"the empowered trigger consumes the charge; charging restarts")
	# Hot Barrel + Steady Hand rank 3 on a Split Shot fan, real bullets.
	check(raise_to(arena, &"steady_hand", 3) and raise_to(arena, &"long_barrel", 1) and raise_to(arena, &"split_shot", 3),
		"Steady Hand 3, Hot Barrel 1 and Split Shot 3 apply")
	var stats: WeaponStats = player.get_stats()
	var budget := stats.reference_volley()
	check(near(stats.steady_hand_bonus, 1.0) and near(stats.hot_damage_mult, 2.0), "rank 3 +100%, Hot Barrel x2")
	player.hot_barrel_counter = stats.hot_barrel_every - 1
	await physics(steps(1.1))
	check(bool(player.steady_ready), "ready again")
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var total := 0.0
	for entry: Array in captured:
		total += (entry[0] as AttackPayload).damage
	var salvo: AttackPayload = captured[0][0]
	check(captured.size() == 7 and salvo.empowered and near(salvo.steady_bonus, 1.0), "one hot + steady salvo of 7 projectiles")
	check(near(total, 3.0 * budget, 0.0005), "Hot Barrel +100%% and Steady Hand +100%% ADD: 3x budget, not 4x (%.4f vs %.4f)" % [total, 3.0 * budget])
	check(near(salvo.reference_damage, budget, 0.0001), "the salvo's reference budget stays the unboosted %.3f" % budget)
	check(near(salvo.hit_damage(null, true), salvo.damage * salvo.crit_multiplier, 0.0001),
		"a critical hit multiplies the already summed damage (crit after the overload)")
	var tank := spawn(arena, TANK, Vector3(0.0, 0.0, -6.0), 30.0)
	tank.set_physics_process(false)
	var real_bullets := 0
	for bullet: Node in arena.bullets.get_children():
		bullet.set_physics_process(false)
		bullet._strike(tank)
		real_bullets += 1
	check(real_bullets == 7 and near(health_lost(tank), 3.0 * budget, 0.0005),
		"seven real bullets deal exactly 3x the budget (%.4f)" % health_lost(tank))
	arena.combat.clear_transient_actors(null)
	# Travel discards the charge (Endless).
	await physics(steps(1.1))
	check(bool(player.steady_ready), "ready before travel")
	var travelled: bool = await travel(arena)
	check(travelled, "travel to the Cistern starts")
	check(arena.player == player and not (bool(player.steady_ready) and float(player.steady_charge) >= 1.0),
		"travel discarded the stored readiness")
	check(float(player.steady_charge) < 0.5, "after travel the charge restarts from zero (%.2f)" % float(player.steady_charge))


# --------------------------------------------------------------- powder --

func _test_powder_flight() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	var marks: PowderMarks = arena.combat.powder_marks
	player.shot_requested.connect(capture)
	check(give(arena, &"powder_mark", 1), "Powder Mark rank 1 applies")
	var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 50.0)
	for shot in range(2):
		fire(arena, Vector3.RIGHT)
		await physics(steps(0.35))
	check(marks.hits_counted(tank) == 2 and not marks.is_marked(tank), "two real triggers: counted 2, not marked")
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var third: AttackPayload = captured[0][0]
	await physics(steps(0.35))
	check(marks.is_marked(tank) and marks.mark_count() == 1, "the third real trigger marks the target")
	check(near(marks.stored_damage(tank), 0.6 * third.reference_damage, 0.0001), "stored blast = 60%% of the trigger's reference (%.3f)" % marks.stored_damage(tank))
	var ring_problem := visual_problem(arena.combat.effects, PowderMarks.MARK_KIND, marks.mark_visuals(),
		PowderMarks.shared_mark_mesh(), 1)
	check(ring_problem.is_empty(), "one readable mark ring owned by the registry (%s)" % ring_problem)
	var ring := marks.mark_visual_of(tank)
	var ring_offset := (ring.global_position - tank.global_position) if ring != null else Vector3.ZERO
	check(ring != null and Vector2(ring_offset.x, ring_offset.z).length() < 0.05 and ring_offset.y > 2.0,
		"the ring floats right above ITS target (offset %s)" % str(ring_offset))
	# Renewal and the unchanged stored damage.
	await physics(steps(2.0))
	var before_renew := marks.remaining_seconds(tank)
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.35))
	check(before_renew < 2.2 and marks.remaining_seconds(tank) > 3.5 and near(marks.stored_damage(tank), 0.6 * third.reference_damage, 0.0001),
		"a later direct hit renews the 4 s (%.2f -> %.2f) without changing the stored damage" % [before_renew, marks.remaining_seconds(tank)])
	# Expiry without an explosion.
	await physics(steps(4.2))
	check(not marks.is_marked(tank) and marks.marks_expired == 1 and marks.explosions_queued == 0, "an unrenewed mark expires after 4 s without a blast")
	# Once per target and trigger: the registry entry point the bullet uses.
	var walker := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 10.0)
	arena.combat.on_projectile_contact(walker, third)
	arena.combat.on_projectile_contact(walker, third)
	check(marks.hits_counted(walker) == 1 and marks.duplicate_contacts >= 1, "the same trigger counts a target once")
	# Pierce: one trigger, two targets in a line, each counted once.
	check(give(arena, &"piercing_rounds", 1), "Piercing Rounds 1 applies")
	var first := spawn(arena, WALKER, Vector3(-3.0, 0.0, 0.0), 20.0)
	var second := spawn(arena, WALKER, Vector3(-5.0, 0.0, 0.0), 20.0)
	fire(arena, Vector3.LEFT)
	await physics(steps(0.35))
	check(marks.hits_counted(first) == 1 and marks.hits_counted(second) == 1, "a piercing bullet counts each target once")
	# Pause freezes the mark timer.
	for shot in range(2):
		fire(arena, Vector3.LEFT)
		await physics(steps(0.35))
	check(marks.is_marked(first), "the piercing line's first target is marked after three triggers")
	var remaining := marks.remaining_seconds(first)
	arena.toggle_pause()
	await frames(20)
	check(near(marks.remaining_seconds(first), remaining), "pause freezes the mark")
	arena.toggle_pause()
	await physics(2)
	# Travel removes every mark (the kept rescue carrier included) without a blast.
	var travelled: bool = await travel(arena)
	check(travelled, "travel starts")
	check(marks.mark_count() == 0 and marks.progress_count() == 0 and marks.pending_count() == 0
		and marks.explosions_queued == 0, "travel cleared marks, counts and blasts without damage")
	check(marks.mark_visuals().is_empty() and tagged_visuals(arena.combat.effects, PowderMarks.MARK_KIND).is_empty(),
		"no mark ring survives travel")


func _mark_with_triggers(arena: Node, enemy: Node3D, payloads: Array) -> void:
	for payload: AttackPayload in payloads:
		arena.combat.on_projectile_contact(enemy, payload)


func _test_powder_explosion() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	var marks: PowderMarks = arena.combat.powder_marks
	check(give(arena, &"powder_mark", 1), "Powder Mark rank 1 applies")
	var hero: Node3D = arena.player
	# The WHOLE layout stands before the first real shot, so the three
	# marking bullets already prove the line to the target is clear. The
	# bullet flies +X at z = 0 from the muzzle (single pistol projectile: no
	# spread, no RNG, pistol knockback 0). Only the target touches that line
	# (Tank radius 0.7, Walker 0.45; nothing overlaps):
	#   target   Tank   (5, 0)       marked by 3 real triggers, killed by a 4th
	#   inside   Walker (5, 1.45)    1.45 m from the blast: inside 1.5 m + 0.45
	#   chained  Walker (6.35, 0.95) 1.65 m, marked, 0.5 health: blast victim
	#   walled   Walker (5, -1.5)    1.5 m but behind a wall (z -1.0 .. -0.9)
	#   outside  Walker (5, 3.8)     3.8 m: beyond 1.5 m + 0.45 m
	var target := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 50.0, 1)
	var inside := spawn(arena, WALKER, Vector3(5.0, 0.0, 1.45), 10.0)
	var chained := spawn(arena, WALKER, Vector3(6.35, 0.0, 0.95), 1.0)
	var walled := spawn(arena, WALKER, Vector3(5.0, 0.0, -1.5), 10.0)
	var outside := spawn(arena, WALKER, Vector3(5.0, 0.0, 3.8), 10.0)
	add_wall(arena, hero.global_position + Vector3(5.0, 1.5, -0.95), Vector3(2.0, 3.0, 0.1))
	check(target != null and inside != null and chained != null and walled != null and outside != null,
		"the explosion layout spawned through the real director")
	var target_id := watch_death(target)
	var chained_id := watch_death(chained)
	await physics(2)
	powder_diag(arena, target, "layout")
	# Three REAL triggers; each waits (bounded) for its own contact.
	var marking_steps: Array[int] = []
	for trigger in range(3):
		var counted := marks.hits_counted(target)
		fire(arena, Vector3.RIGHT)
		var waited := 0
		while waited < steps(0.4) and marks.hits_counted(target) <= counted and not marks.is_marked(target):
			await physics_frame
			waited += 1
		marking_steps.append(waited)
		await physics(2)
	check(marks.is_marked(target), "the target is marked by three real triggers (steps %s)" % str(marking_steps))
	# The chained neighbour is marked too (registry entry point with three
	# real trigger payloads): it must NOT explode when the blast kills it.
	var payloads: Array = []
	player.shot_requested.connect(capture)
	for index in range(3):
		captured.clear()
		fire(arena, Vector3.BACK)
		payloads.append(captured[0][0])
	# Only the payloads are needed; those three bullets never fly.
	for bullet: Node in arena.bullets.get_children():
		bullet.queue_free()
	_mark_with_triggers(arena, chained, payloads)
	check(marks.is_marked(chained), "the neighbour is marked too")
	chained.set("health", 0.5)
	await physics(2)
	# Preconditions of the killing shot, diagnosed instead of assumed.
	var muzzle := hero.global_position + Vector3.UP * 0.9
	var first := first_on_line(arena, muzzle, target.global_position + Vector3.UP * 0.9)
	var target_offset := target.global_position - hero.global_position
	powder_diag(arena, target, "before-kill")
	check(int(arena.flow_state) == FLOW_PLAYING, "the run is PLAYING before the killing shot (%s)" % flow_name(arena))
	check(first == target and Vector2(target_offset.x - 5.0, target_offset.z).length() < 0.05,
		"the target still stands on its mark and is the first collider on the bullet line (%s, offset %s)" % [
		String((first as Node).name) if first is Node else "nothing", str(target_offset)])
	var kills_before: int = arena.kill_count
	var xp_before: int = arena.shards.model.dropped_total
	var drops_before: int = arena.shards.model.drops
	target.set("health", 0.5)
	var kill_shot: Dictionary = await kill_with_new_bullet(arena, target, Vector3.RIGHT, steps(0.5))
	powder_diag(arena, target, "after-kill-shot")
	check(int(kill_shot["spawned"]) == 1, "the killing trigger spawned exactly one NEW real bullet (%d)" % int(kill_shot["spawned"]))
	check(int(kill_shot["cause"]) == DamageSource.PROJECTILE,
		"that new real bullet killed the marked target (cause %d after %d steps)" % [int(kill_shot["cause"]),
		int(kill_shot["steps"])])
	# The blast resolves in the next PLAYING step (at most four per step).
	var blast_wait := 0
	while blast_wait < 6 and marks.explosions_done < 1:
		await physics_frame
		blast_wait += 1
	await physics(2)
	powder_diag(arena, target, "after-blast")
	check(marks.explosions_done == 1 and marks.explosions_queued == 1, "exactly one blast for the marked projectile kill")
	# Step 7 scale contract (Changed-Contracts-DE.md, "Einheit x100"): flat 0.6 -> 60.
	check(near(health_lost(inside), 60.0, 0.0001), "inside the 1.5 m radius: flat 60 damage (%.3f)" % health_lost(inside))
	check(near(health_lost(outside), 0.0) and near(health_lost(walled), 0.0), "outside the radius and behind a wall: nothing")
	check(death_cause_of(chained_id) == DamageSource.POWDER_BLAST,
		"the blast kills the marked neighbour (POWDER_BLAST, cause %d)" % death_cause_of(chained_id))
	check(marks.explosions_queued == 1 and marks.marks_consumed_without_blast == 1, "a blast kill never detonates another mark (no chain)")
	check(int(arena.kill_count) == kills_before + 2, "two genuine kills, each counted once (%d)" % (int(arena.kill_count) - kills_before))
	check(int(arena.shards.model.dropped_total) == xp_before + 1 and int(arena.shards.model.drops) == drops_before + 1,
		"the XP-carrying kill dropped its one shard of XP exactly once")
	check(death_cause_of(target_id) >= 0 and int(arena.combat.death_procs_handled) >= 2
		and (not is_instance_valid(target) or bool(target.get("death_procs_claimed")))
		and (not is_instance_valid(chained) or bool(chained.get("death_procs_claimed"))), "every death proc was claimed once")
	# Removal is no death.
	var removed := spawn(arena, WALKER, Vector3(-4.0, 0.0, 0.0), 10.0)
	_mark_with_triggers(arena, removed, payloads)
	check(marks.is_marked(removed), "a third target is marked")
	var queued_before := marks.explosions_queued
	# Exactly what distance cleanup does: remove + free, no `defeated`.
	arena.combat.enemies.remove_child(removed)
	removed.queue_free()
	await physics(2)
	check(marks.marks_dropped >= 1 and marks.explosions_queued == queued_before and int(arena.kill_count) == kills_before + 2,
		"a despawned marked enemy drops its mark: no blast, no kill")
	# A secondary kind never detonates: unattributed (hazard/debug) damage.
	var hazard_victim := spawn(arena, WALKER, Vector3(-4.0, 0.0, 3.0), 1.0)
	_mark_with_triggers(arena, hazard_victim, payloads)
	# Step 7 scale contract (Fix07): 5.0 -> 500.0 so this stays a real KILL of
	# the 100 HP Walker (5.0 would leave it alive and pass vacuously).
	hazard_victim.call("take_hit", 500.0)
	await physics(2)
	check(marks.explosions_queued == queued_before, "an unattributed kill of a marked enemy never explodes")


func _test_powder_bounds() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	var marks: PowderMarks = arena.combat.powder_marks
	check(give(arena, &"powder_mark", 1), "Powder Mark rank 1 applies")
	player.shot_requested.connect(capture)
	var payloads: Array = []
	for index in range(3):
		captured.clear()
		fire(arena, Vector3.BACK)
		payloads.append(captured[0][0])
	for bullet: Node in arena.bullets.get_children():
		bullet.queue_free()
	var crowd: Array[Node3D] = []
	for index in range(34):
		var at := Vector3(3.0 + float(index % 6) * 1.6, 0.0, -4.0 + floorf(float(index) / 6.0) * 1.6)
		var walker := spawn(arena, WALKER, at, 1.0)
		if walker != null:
			crowd.append(walker)
	check(crowd.size() == 34, "34 real walkers")
	for index in range(33):
		_mark_with_triggers(arena, crowd[index], payloads)
	check(marks.mark_count() == 32 and marks.marks_replaced == 1 and not marks.is_marked(crowd[0]),
		"at most 32 marks: the 33rd replaces the oldest without a blast")
	check(marks.max_marks_seen <= PowderMarks.MAX_MARKS, "never more than 32 marks at once")
	var kills_before: int = arena.kill_count
	# Step 7 scale contract (Fix07): lethal 5.0 -> 500.0 against 100 HP Walkers.
	for index in range(1, 33):
		crowd[index].call("take_attributed_hit", 500.0, DamageSource.PROJECTILE)
	check(marks.pending_count() == 32, "32 marked projectile kills queue 32 blasts")
	_mark_with_triggers(arena, crowd[33], payloads)
	crowd[33].call("take_attributed_hit", 500.0, DamageSource.PROJECTILE)
	check(marks.overflowed == 1 and marks.pending_count() == 32, "the 33rd blast overflows: only the secondary effect is lost")
	check(int(arena.kill_count) == kills_before + 33 and bool(crowd[33].get("death_procs_claimed")),
		"every one of the 33 kills (the overflowed one included) went through the kill pipeline once")
	var initial_done := marks.explosions_done
	# Exactly one processed physics step between two samples (sync_physics).
	await sync_physics()
	var done_before := marks.explosions_done
	await physics_frame
	var per_step := marks.explosions_done - done_before
	check(per_step <= PowderMarks.MAX_EXPLOSIONS_PER_STEP and per_step > 0,
		"one physics step resolves at most four blasts (%d)" % per_step)
	await physics(10)
	check(marks.pending_count() == 0 and marks.explosions_done == initial_done + 32, "the bounded queue drains four per step")
	check(marks.max_queue_seen <= PowderMarks.MAX_QUEUE, "the queue never exceeded 32")


# ------------------------------------------------------------ backpedal --

func _test_backpedal() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node = arena.player
	check(give(arena, &"backpedal", 1), "Backpedal rank 1 applies")
	# The live aim of every step is RIGHT (see pin_aim); moving LEFT backs away.
	pin_aim(arena, Vector3.RIGHT)
	var mask_before: int = player.collision_mask
	var base_speed: float = player.get_walk_speed()
	Input.action_press(&"move_left")
	await physics(3)
	check(Vector3(player.current_aim_direction).distance_to(Vector3.RIGHT) < 0.001, "the live aim is pinned to the right")
	await sync_physics()
	fire(arena, Vector3.RIGHT)
	check(bool(player.is_backpedal_active()) and near(float(player.backpedal_remaining), 0.4) and near(float(player.backpedal_lock_remaining), 0.5)
		and int(player.backpedal_procs) == 1, "a regular trigger while moving straight away from the aim starts 0.4 s (lock 0.5 s)")
	check(near(float(player.get_walk_multiplier()), 1.2, 0.0001), "+20% walking speed")
	var start: Vector3 = player.global_position
	for index in range(6):
		await physics_frame
	var moved: float = start.x - float(player.global_position.x)
	var expected := base_speed * 1.2 * 6.0 / float(Engine.physics_ticks_per_second)
	check(absf(moved - expected) < 0.05 and moved > base_speed * 6.0 / float(Engine.physics_ticks_per_second) + 0.08,
		"six real walking steps covered %.3f m (expected %.3f at +20%%, %.3f without)" % [moved, expected,
		base_speed * 6.0 / float(Engine.physics_ticks_per_second)])
	check(int(player.collision_mask) == mask_before, "the burst changes no collision bit")
	fire(arena, Vector3.RIGHT)
	check(int(player.backpedal_procs) == 1, "no second burst inside the 0.5 s lock (no stacking)")
	Input.action_release(&"move_left")
	Input.action_press(&"move_right")
	# physics_frame is emitted BEFORE a step's _physics_process: two awaits
	# guarantee one fully processed step.
	await physics(2)
	check(not bool(player.is_backpedal_active()), "walking forward ends the burst at once")
	Input.action_release(&"move_right")
	await physics(steps(0.6))
	# 90 degrees is not backing away; 45 degrees is.
	Input.action_press(&"move_back")
	await physics(2)
	fire(arena, Vector3.RIGHT)
	check(int(player.backpedal_procs) == 1 and not bool(player.is_backpedal_active()), "sideways (90 deg) does not trigger")
	Input.action_press(&"move_left")
	await physics(2)
	fire(arena, Vector3.RIGHT)
	check(int(player.backpedal_procs) == 2 and bool(player.is_backpedal_active()), "diagonally away (45 deg) triggers")
	# Pause freezes the burst.
	var remaining: float = player.backpedal_remaining
	arena.toggle_pause()
	await frames(20)
	check(near(float(player.backpedal_remaining), remaining), "pause freezes the burst")
	arena.toggle_pause()
	await physics(steps(0.5))
	check(not bool(player.is_backpedal_active()), "the burst lasts at most 0.4 active seconds")
	# Walk composition: additive with Soul Harvest's bonus, capped as before.
	player.backpedal_remaining = 0.3
	player.backpedal_bonus = 0.2
	player.set_blessing_modifiers(1.3, 1.0)
	check(near(float(player.get_walk_multiplier()), 1.5, 0.0001), "blessing 1.3 x (1 + 0.2) is capped at the existing 1.5")
	player.set_blessing_modifiers(1.0, 1.0)
	player.soul_buff_remaining = 1.0
	player.soul_buff_multiplier = 1.25
	check(near(float(player.walk_multiplier_for(1.0)), 1.45, 0.0001), "Soul Harvest +25% and Backpedal +20% add up (1.45)")
	player.soul_buff_remaining = 0.0
	player.soul_buff_multiplier = 1.0
	player.combat_enabled = false
	check(near(float(player.get_walk_multiplier()), 1.0), "a disarmed player (secured finale) gets no burst")
	player.combat_enabled = true
	player.backpedal_remaining = 0.0
	player.backpedal_bonus = 0.0
	# Double Blast never triggers a burst.
	check(give(arena, &"fast_pump", 1) and give(arena, &"double_blast", 3), "Fast Pump 1 and Double Blast 3 apply")
	player.combat_rng.seed = 12
	var follow_ups_seen := 0
	var procs_by_follow_up := 0
	for attempt in range(60):
		player.backpedal_lock_remaining = 0.0
		fire(arena, Vector3.RIGHT)
		if player.pending_volley == null:
			await physics(1)
			continue
		player.backpedal_remaining = 0.0
		player.backpedal_bonus = 0.0
		player.backpedal_lock_remaining = 0.0
		var procs_before: int = player.backpedal_procs
		var blasts_before: int = player.double_blast_count
		await physics(steps(0.2))
		if int(player.double_blast_count) > blasts_before:
			follow_ups_seen += 1
			procs_by_follow_up += int(player.backpedal_procs) - procs_before
		if follow_ups_seen >= 2:
			break
	check(follow_ups_seen >= 1 and procs_by_follow_up == 0, "Double Blast follow-ups (%d) start no burst" % follow_ups_seen)
	# Travel ends the burst and keeps the lock.
	player.backpedal_lock_remaining = 0.0
	fire(arena, Vector3.RIGHT)
	var lock: float = player.backpedal_lock_remaining
	check(bool(player.is_backpedal_active()) and lock > 0.0, "a burst before travel")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	check(near(float(player.backpedal_remaining), 0.0) and near(float(player.backpedal_lock_remaining), lock),
		"travel ends the burst at once; the lock keeps its value")
	release_inputs()
	await frames(8)
	unpin_aim()


# ------------------------------------------------------------- shrapnel --

func _test_shrapnel() -> void:
	check(ShrapnelContext.selection(5, 2) == PackedInt32Array([1, 3]) and ShrapnelContext.selection(5, 3) == PackedInt32Array([0, 2, 4])
		and ShrapnelContext.selection(5, 4) == PackedInt32Array([0, 1, 3, 4]) and ShrapnelContext.selection(11, 4).size() == 4,
		"selected pellets are spread evenly over the fan")
	var arena: Node = await new_arena(SCATTERGUNNER)
	var player: Node = arena.player
	var field: ShrapnelField = arena.combat.shrapnel
	player.shot_requested.connect(capture)
	check(give(arena, &"shrapnel_charge", 1), "Shrapnel Charge rank 1 applies")
	captured.clear()
	fire(arena, Vector3.RIGHT)
	var context: ShrapnelContext = (captured[0][0] as AttackPayload).shrapnel
	check(captured.size() == 5 and context != null and context.selected == PackedInt32Array([1, 3]),
		"a regular trigger selects 2 of its 5 real pellets")
	# Step 7 scale contract (Changed-Contracts-DE.md, "Fix08"): per_shard is
	# absolute damage: 30% of the x100 volley 500 over 2 shards = 75 (was 0.75
	# of 5). The 30% fraction and the 2 tickets are unchanged.
	check(near(context.per_shard, 75.0, 0.0001) and context.tickets_granted == 2, "500 volley damage x 30% = two shards of 75")
	var armed := 0
	for bullet: Node in arena.bullets.get_children():
		if bool(bullet.has_pending_shrapnel()):
			armed += 1
	check(armed == 2, "exactly the two selected real bullets carry a shard")
	await physics(steps(0.45))
	var damages := field.shard_damages()
	var total := 0.0
	for value in damages:
		total += value
	# Step 7 scale contract (Fix07): 30% of the x100 shotgun volley 500 = 150 (was 1.5 of 5).
	check(field.live_count() == 2 and near(total, 150.0, 0.0001), "range end: two shards worth 150 together (budget 30%% of 500)")
	var hero: Node3D = arena.player
	var on_floor := true
	for at in field.shard_positions():
		if absf(at.y - hero.global_position.y) > 0.4 or at.x < hero.global_position.x + 4.0:
			on_floor = false
	check(on_floor, "the shards lie on the walkable floor along the real flight path")
	var sliver_problem := visual_problem(arena.combat.effects, ShrapnelField.VISUAL_KIND, field.visual_nodes(),
		ShrapnelField.shared_shard_mesh(), 2)
	check(sliver_problem.is_empty(), "two readable shard slivers owned by the field (%s)" % sliver_problem)
	var slivers_on_shards := field.visual_nodes().size() == field.live_count()
	var sliver_nodes := field.visual_nodes()
	var shard_spots := field.shard_positions()
	for index in range(mini(sliver_nodes.size(), shard_spots.size())):
		if sliver_nodes[index].global_position.distance_to(shard_spots[index]) > 0.1:
			slivers_on_shards = false
	check(slivers_on_shards, "each sliver lies on ITS shard's floor point")
	# One shard, one enemy, once.
	var spot: Vector3 = field.shard_positions()[0]
	var twin_a := spawn(arena, WALKER, spot - hero.global_position + Vector3(0.15, 0.0, 0.0), 10.0)
	var twin_b := spawn(arena, WALKER, spot - hero.global_position + Vector3(-0.15, 0.0, 0.0), 10.0)
	await physics(4)
	var lost := health_lost(twin_a) + health_lost(twin_b)
	# Step 7 scale contract (Changed-Contracts-DE.md, "Einheit x100"): one shard 0.75 -> 75.
	check(near(lost, 75.0, 0.0001) and (near(health_lost(twin_a), 0.0) or near(health_lost(twin_b), 0.0)),
		"a shard hits exactly ONE enemy once (%.2f / %.2f)" % [health_lost(twin_a), health_lost(twin_b)])
	check(field.live_count() == 1 and field.hits == 1, "the used shard disappeared")
	# First contact: pellets striking a wall of tanks drop their shards there.
	arena.combat.clear_transient_actors(null)
	var tanks: Array[Node3D] = []
	for z in [-1.4, 0.0, 1.4]:
		tanks.append(spawn(arena, TANK, Vector3(3.0, 0.0, z), 20.0))
	var dropped_before := field.dropped
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.2))
	check(field.dropped == dropped_before + 2, "the two selected pellets dropped their shard at the first enemy contact")
	var near_tanks := true
	for at in field.shard_positions():
		if at.x > hero.global_position.x + 3.2:
			near_tanks = false
	check(near_tanks, "first-contact shards lie at the impact, never behind the struck enemy")
	await physics(4)
	var tank_damage := 0.0
	for tank in tanks:
		tank_damage += health_lost(tank)
	# Step 7 scale contract (Fix07): x100 -> 500 + 150 (was 5.0 + 1.5); Tank x20 = 12000 HP survives.
	check(near(tank_damage, 500.0 + 150.0, 0.001), "five pellets + two shards: 650 damage in total (%.3f)" % tank_damage)
	# A wall stops every pellet without a shard.
	arena.combat.clear_transient_actors(null)
	var wall := add_wall(arena, hero.global_position + Vector3(1.6, 1.5, 0.0), Vector3(0.4, 3.0, 9.0))
	dropped_before = field.dropped
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.45))
	check(field.dropped == dropped_before and field.live_count() == 0, "pellets stopped by a wall leave no shard (budget not moved)")
	wall.queue_free()
	await physics(2)
	# Double Blast never leaves shards.
	check(give(arena, &"fast_pump", 1) and give(arena, &"double_blast", 3), "Fast Pump 1 and Double Blast 3 apply")
	player.combat_rng.seed = 21
	var follow_up_checked := false
	for attempt in range(60):
		captured.clear()
		fire(arena, Vector3.RIGHT)
		if player.pending_volley == null:
			await physics(1)
			continue
		var follow: AttackPayload = player.pending_volley
		check(follow.shrapnel == null and follow.is_follow_up, "the Double Blast follow-up carries no shard selection")
		var primary: AttackPayload = captured[0][0]
		var primary_tickets := primary.shrapnel.tickets_granted if primary.shrapnel != null else -1
		await physics(steps(0.2))
		var follow_seen := false
		var follow_armed := false
		for entry: Array in captured:
			var payload: AttackPayload = entry[0]
			if payload.is_follow_up:
				follow_seen = true
				if payload.shrapnel != null:
					follow_armed = true
		check(follow_seen and not follow_armed and primary_tickets == 2,
			"the follow-up volley fired without any shard ticket; the primary kept its two")
		follow_up_checked = true
		break
	check(follow_up_checked, "a seeded Double Blast follow-up was observed")
	# 32 shards at most, 2.5 active seconds, pause.
	arena.combat.clear_transient_actors(null)
	var replaced_before := field.replaced
	for index in range(20):
		fire(arena, Vector3.RIGHT.rotated(Vector3.UP, TAU * float(index) / 20.0))
	await physics(steps(0.45))
	check(field.live_count() <= ShrapnelField.MAX_SHARDS and field.max_alive_seen <= ShrapnelField.MAX_SHARDS
		and field.replaced > replaced_before, "never more than 32 shards; the oldest are removed without damage")
	check(field.max_queries_seen <= ShrapnelField.MAX_QUERIES_PER_STEP, "at most 16 shard queries per step (%d)" % field.max_queries_seen)
	var lifetimes := field.remaining_lifetimes()
	arena.toggle_pause()
	await frames(20)
	check(field.remaining_lifetimes() == lifetimes, "pause freezes every shard")
	arena.toggle_pause()
	await physics(steps(2.6))
	check(field.live_count() == 0 and tagged_visuals(arena.combat.effects, ShrapnelField.VISUAL_KIND).is_empty(),
		"every shard and its sliver are gone after 2.5 active seconds")
	# Travel: pellets in flight never drop on the way out, nothing survives.
	fire(arena, Vector3.RIGHT)
	dropped_before = field.dropped
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts with pellets in flight")
	await frames(8)
	check(field.dropped == dropped_before and field.live_count() == 0, "travel creates no shard and keeps none")


# ----------------------------------------------------------- blood path --

func _test_blood_path() -> void:
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	var trail: BloodTrail = arena.combat.blood_trail
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1) and give(arena, &"blood_path", 1),
		"Sharpened Edge 1, Bleeding Edge 1 and Blood Path 1 apply")
	var hero: Node3D = arena.player
	var normal_mask: int = player.collision_mask
	check((normal_mask & BODY.ENEMY_PRESENT) != 0 and (normal_mask & BODY.WORLD) != 0, "walking: enemy bodies and walls block")
	# The first target bleeds from a REAL swing (reach 3 m), then stands 3.2 m
	# ahead. `behind` stands ON the dash line before that contact, `ahead`
	# beside the line after it, and a wall 4 m ahead stops the dash with a
	# Tank right behind it. Sand Step's capsule (radius 0.45) can never pass
	# close enough to a wall for anything behind it to be within the trail's
	# reach (0.45 + body radius), so "no hit through walls" means: the wall
	# stops the dash and the trail never extends past it.
	var bleeder := spawn(arena, WALKER, Vector3(2.0, 0.0, 0.0), 30.0)
	fire(arena, Vector3.RIGHT)
	await physics(1)
	place(arena, bleeder, Vector3(3.2, 0.0, 0.0))
	check(bool(bleeder.call("has_primary_bleed")), "a real swing made the first target bleed")
	var stack: Dictionary = (bleeder.get("bleed_stacks") as Array)[0]
	var per_tick := float(stack["per_tick"])
	var behind := spawn(arena, WALKER, Vector3(1.0, 0.0, 0.3), 30.0)
	var ahead := spawn(arena, WALKER, Vector3(2.6, 0.0, -0.8), 30.0)
	var walled := spawn(arena, TANK, Vector3(4.8, 0.0, 0.0), 20.0)
	var wall := add_wall(arena, hero.global_position + Vector3(4.0, 1.5, 0.0), Vector3(0.1, 3.0, 4.0))
	await physics(1)
	var before := float(bleeder.call("get_primary_bleed_remaining"))
	var start := hero.global_position
	player.dash_cooldown_remaining = 0.0
	check(not bool(behind.call("has_active_bleed")) and not bool(ahead.call("has_active_bleed")),
		"the other enemies are healthy (no primary, no inherited bleed)")
	check(bool(player.request_dash(Vector3.RIGHT)), "Sand Step starts")
	var dash_id: int = player.current_dash_id
	var dash_mask := -1
	for index in range(steps(0.3)):
		await physics_frame
		if bool(player.is_dashing()):
			dash_mask = int(player.collision_mask)
	check(dash_mask >= 0 and (dash_mask & BODY.ENEMY_PRESENT) == 0 and (dash_mask & BODY.WORLD) != 0,
		"Sand Step still phases through enemy bodies but never walls (mask %d)" % dash_mask)
	var travelled := hero.global_position.x - start.x
	check(travelled > 3.0 and travelled < 3.7, "the wall stopped the dash as before (%.2f m of 4.5)" % travelled)
	check(trail.activations == 1 and trail.is_active(dash_id), "contact with the bleeding enemy activated the trail")
	var segments: Array = trail.segments_of(dash_id)
	var first_segment: Array = segments[0]
	var trail_start: Vector3 = first_segment[0]
	check(trail_start.x > start.x + 1.8, "the trail starts at the bleeding contact, not over the earlier path (%.2f m)" % (trail_start.x - start.x))
	var never_past_wall := true
	for segment: Array in segments:
		var end_point: Vector3 = segment[1]
		if end_point.x > start.x + 3.95:
			never_past_wall = false
	check(never_past_wall, "no trail segment reaches past the wall")
	check(segments.size() <= BloodTrail.MAX_SEGMENTS_PER_DASH, "at most 12 segments per dash")
	var strip_problem := visual_problem(arena.combat.effects, BloodTrail.VISUAL_KIND, trail.visual_nodes(),
		BloodTrail.shared_segment_mesh(), trail.segment_count())
	check(strip_problem.is_empty(), "one readable strip per live segment, owned by the trail (%s)" % strip_problem)
	check(_strips_follow_segments(trail), "every strip lies along ITS segment (centre, heading, real length)")
	var after := float(bleeder.call("get_primary_bleed_remaining"))
	check(after > before + 0.4 and after <= 2.0 + BloodTrail.MAX_EXTRA_SECONDS + 0.001,
		"the bleed was extended once (%.2f -> %.2f s), never beyond 4 s" % [before, after])
	var stacks_after: Array = bleeder.get("bleed_stacks")
	check(near(float((stacks_after[0] as Dictionary)["per_tick"]), per_tick), "the normal tick strength is kept (no restart)")
	await physics(4)
	var trail_damage := 0.3 * float(player.get_stats().reference_volley())
	check(near(health_lost(ahead), trail_damage, 0.0001), "an enemy on the trail takes 30%% of a scythe hit (%.3f)" % health_lost(ahead))
	check(near(health_lost(behind), 0.0), "an enemy on the path before the bleeding contact is never damaged (not retroactive)")
	check(near(health_lost(walled), 0.0), "no trail damage behind the wall")
	check(not bool(ahead.call("has_primary_bleed")) and (ahead.get("inherited_bleed") as Array).is_empty(),
		"the trail applies no bleed")
	var lifetimes := trail.remaining_lifetimes()
	arena.toggle_pause()
	await frames(20)
	check(trail.remaining_lifetimes() == lifetimes, "pause freezes the trail")
	arena.toggle_pause()
	await physics(steps(1.0))
	check(near(health_lost(ahead), trail_damage, 0.0001), "still exactly one trail hit per enemy and dash")
	await physics(steps(1.2))
	check(trail.segment_count() == 0 and trail.dash_count() == 0
		and tagged_visuals(arena.combat.effects, BloodTrail.VISUAL_KIND).is_empty(),
		"after 2 active seconds the trail, its strips and its per-dash hit lists are gone")
	# Repeated dashes (no wall) never push the bleed beyond duration + 2 s,
	# and Blood Path never changes the dash itself.
	wall.queue_free()
	await physics(2)
	var capped := true
	var dashes := 0
	var full_length := 0.0
	for repeat in range(3):
		hero.global_position = start
		player.velocity = Vector3.ZERO
		place(arena, bleeder, Vector3(2.0, 0.0, 0.0))
		await physics(steps(0.3))
		player.dash_cooldown_remaining = 0.0
		if bool(player.request_dash(Vector3.RIGHT)):
			dashes += 1
		await physics(steps(0.3))
		if repeat == 0:
			full_length = hero.global_position.x - start.x
		if float(bleeder.call("get_primary_bleed_remaining")) > 2.0 + BloodTrail.MAX_EXTRA_SECONDS + 0.001:
			capped = false
	check(dashes == 3 and capped, "three more dashes: the remaining bleed stays <= 4 s")
	check(absf(full_length - 4.5) < 0.25, "Blood Path changes no movement: an open dash still covers 4.5 m (%.2f)" % full_length)
	check(trail.max_segments_seen <= BloodTrail.MAX_SEGMENTS, "never more than 24 segments alive (%d)" % trail.max_segments_seen)
	# A non-bleeding contact never activates; bleeding that starts after the dash does not count.
	await physics(steps(2.2))
	var calm := spawn(arena, WALKER, Vector3(-2.0, 0.0, 0.0), 30.0)
	var activations := trail.activations
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3.LEFT)), "a dash past a non-bleeding enemy")
	await physics(steps(0.3))
	check(trail.activations == activations, "no bleeding contact: no trail")
	fire(arena, Vector3.LEFT)
	await physics(2)
	check(trail.activations == activations and trail.segment_count() == 0, "bleeding applied after the dash is never retroactive")
	check(calm != null, "the calm target existed")
	# Travel clears trails.
	player.dash_cooldown_remaining = 0.0
	place(arena, bleeder, Vector3(2.0, 0.0, 0.0))
	bleeder.call("apply_bleed", 1.0, 2.0, 1)
	player.request_dash(Vector3.RIGHT)
	await physics(steps(0.2))
	check(trail.segment_count() > 0, "a live trail before travel")
	var arrived: bool = await travel(arena)
	check(arrived, "travel starts")
	check(trail.segment_count() == 0 and trail.dash_count() == 0, "travel removed every trail and hit list")


func _strips_follow_segments(trail: BloodTrail) -> bool:
	# visual_nodes() and all_segments() walk the same live segments in order.
	var strips := trail.visual_nodes()
	var segments := trail.all_segments()
	if strips.size() != segments.size():
		return false
	for index in range(strips.size()):
		var a: Vector3 = segments[index][0]
		var b: Vector3 = segments[index][1]
		var flat := Vector3(b.x - a.x, 0.0, b.z - a.z)
		var middle := (a + b) * 0.5
		var strip := strips[index]
		if Vector2(strip.global_position.x - middle.x, strip.global_position.z - middle.z).length() > 0.02:
			return false
		var along := strip.global_transform.basis.z
		if absf(along.length() - maxf(flat.length(), BloodTrail.MIN_VISUAL_LENGTH)) > 0.01:
			return false
		if flat.length() >= BloodTrail.MIN_VISUAL_LENGTH and absf(along.normalized().dot(flat.normalized())) < 0.999:
			return false
	return true


var dash_steps: Array = []


func record_dash_step(_dash_id: int, from: Vector3, to: Vector3) -> void:
	dash_steps.append([from, to])


func _test_blood_path_inherited() -> void:
	# INHERITED bleed (a real Bleeding Edge death spread) activates Blood Path
	# and is extended at the same tick strength, but stays INHERITED; a
	# healthy enemy never activates; secondary deaths (trail, inherited bleed)
	# start no chain.
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	var trail: BloodTrail = arena.combat.blood_trail
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1) and give(arena, &"blood_path", 1),
		"inherited fixture: Sharpened Edge 1, Bleeding Edge 1 (one spread target), Blood Path 1")
	# The source stands in the swing (aimed +Z); the recipient is 2.6 m from
	# it, outside the 120 degree arc (70 degrees off the aim).
	var source := spawn(arena, WALKER, Vector3(0.0, 0.0, 2.2), 30.0)
	var recipient := spawn(arena, WALKER, Vector3(2.2, 0.0, 0.8), 30.0)
	await physics(2)
	fire(arena, Vector3.BACK)
	await physics(2)
	check(bool(source.call("has_primary_bleed")) and not bool(recipient.call("has_active_bleed")),
		"a real swing made the source bleed and missed the recipient")
	place(arena, source, Vector3(0.0, 0.0, 2.2))
	place(arena, recipient, Vector3(2.2, 0.0, 0.8))
	source.set("health", 0.01)
	var source_id := watch_death(source)
	var transfers_before: int = arena.combat.bleed_spread.transfers
	player.shot_cooldown = 0.0
	fire(arena, Vector3.BACK)
	var waited := 0
	while waited < 10 and not bool(recipient.call("has_inherited_bleed")):
		await physics_frame
		waited += 1
	check(death_cause_of(source_id) == DamageSource.MELEE and int(arena.combat.bleed_spread.transfers) == transfers_before + 1,
		"a real MELEE kill spread the remaining bleed once")
	check(bool(recipient.call("has_inherited_bleed")) and int(recipient.call("get_bleed_stack_count")) == 0,
		"the recipient bleeds INHERITED only (no primary stack)")
	# A healthy low-health enemy beside the later path (dies to the trail) and
	# a bystander inside the spread radius of both deaths (never receives).
	var victim := spawn(arena, WALKER, Vector3(3.4, 0.0, -0.6), 1.0)
	victim.set("health", 0.1)
	var victim_id := watch_death(victim)
	var bystander := spawn(arena, WALKER, Vector3(2.8, 0.0, 2.3), 30.0)
	await physics(1)
	place(arena, recipient, Vector3(2.2, 0.0, 0.8))
	var inherited_now: Array = recipient.get("inherited_bleed")
	var entries_before := inherited_now.size()
	var seconds_before := float(recipient.call("get_inherited_bleed_seconds"))
	var entry: Dictionary = inherited_now[0] if not inherited_now.is_empty() else {}
	var schedule_before: PackedFloat64Array = entry.get("schedule", PackedFloat64Array())
	var last_tick := schedule_before[schedule_before.size() - 1] if not schedule_before.is_empty() else -1.0
	var activations := trail.activations
	var inherited_activations := trail.inherited_activations
	var kills_before: int = arena.kill_count
	var spread_before: int = arena.combat.bleed_spread.transfers
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3.RIGHT)), "inherited fixture: Sand Step starts")
	await physics(steps(0.3))
	check(trail.activations == activations + 1 and trail.inherited_activations == inherited_activations + 1,
		"contact with INHERITED bleed activates the trail")
	var seconds_after := float(recipient.call("get_inherited_bleed_seconds"))
	check(seconds_after > seconds_before + 0.4 and seconds_after <= 2.0 + BloodTrail.MAX_EXTRA_SECONDS + 0.001,
		"the inherited bleed was extended once (%.2f -> %.2f s), never beyond 4 s" % [seconds_before, seconds_after])
	var entries: Array = recipient.get("inherited_bleed")
	var extended_entry: Dictionary = entries[0] if not entries.is_empty() else {}
	var schedule_after: PackedFloat64Array = extended_entry.get("schedule", PackedFloat64Array())
	check(entries.size() == entries_before and int(recipient.call("get_bleed_stack_count")) == 0
		and not schedule_after.is_empty() and near(schedule_after[schedule_after.size() - 1], last_tick, 0.00001),
		"it stays ONE inherited entry at the same tick strength (%.3f); no primary stack was created" % last_tick)
	check(trail.inherited_extensions >= 1, "the trail counted the inherited extension")
	await physics(4)
	check(death_cause_of(victim_id) == DamageSource.BLOOD_TRAIL and int(arena.kill_count) == kills_before + 1,
		"a healthy enemy on the trail dies to it (BLOOD_TRAIL), counted once")
	check(int(arena.combat.bleed_spread.transfers) == spread_before and not bool(bystander.call("has_active_bleed")),
		"the trail kill started no spread and no bleed")
	# The extended inherited bleed now kills its carrier: INHERITED_BLEED,
	# proc-free, no spread, no new trail.
	recipient.set("health", 0.002)
	var recipient_id := watch_death(recipient)
	waited = 0
	while waited < steps(0.8) and death_cause_of(recipient_id) < 0:
		await physics_frame
		waited += 1
	await physics(3)
	check(death_cause_of(recipient_id) == DamageSource.INHERITED_BLEED and int(arena.kill_count) == kills_before + 2,
		"the extended inherited bleed kills as INHERITED_BLEED, counted once (cause %d)" % death_cause_of(recipient_id))
	check(int(arena.combat.bleed_spread.transfers) == spread_before and int(arena.combat.bleed_spread.pending_count()) == 0
		and not bool(bystander.call("has_active_bleed")) and trail.activations == activations + 1,
		"no chain: no spread, no new bleed, no new trail")


func _test_blood_path_curve() -> void:
	# A REAL Sand Step that slides along a wall: the trail follows the bent
	# path, hits beside its second leg, never past the wall.
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	var trail: BloodTrail = arena.combat.blood_trail
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1) and give(arena, &"blood_path", 1),
		"curve fixture: Blood Path 1")
	var hero: Node3D = arena.player
	var start := hero.global_position
	# A long wall whose face is 1.0 m to -Z; the dash heads 26.6 degrees into
	# it, so the capsule (radius 0.45) meets it after ~1.2 m and slides along
	# +X for the rest of the 4.5 m.
	add_wall(arena, start + Vector3(2.0, 1.5, -1.2), Vector3(10.0, 3.0, 0.4))
	var bleeder := spawn(arena, WALKER, Vector3(1.0, 0.0, 0.2), 30.0)
	bleeder.call("apply_bleed", 1.0, 2.0, 1)
	# The enemy BESIDE the slide leg is placed only AFTER the dash, from the
	# recorded leg (see below): anything inside the trail footprint (half
	# width 0.45 + Walker radius 0.45 = 0.9 m) also overlaps the passing
	# player capsule (0.45 + 0.45 = 0.9 m), so a pre-placed one is shoved
	# out of the footprint by real body physics (coordinator QA, round 1:
	# placed at 0.8 m, found at 1.148 m, correctly not hit).
	var behind := spawn(arena, WALKER, Vector3(2.0, 0.0, -1.9), 30.0)
	await physics(2)
	dash_steps.clear()
	player.connect(&"dash_step", record_dash_step)
	player.dash_cooldown_remaining = 0.0
	check(bool(player.request_dash(Vector3(2.0, 0.0, -1.0))), "curve fixture: Sand Step starts into the wall")
	var dash_id: int = player.current_dash_id
	await physics(steps(0.3))
	player.disconnect(&"dash_step", record_dash_step)
	var end := hero.global_position - start
	check(absf(end.z + 0.55) < 0.1 and end.x > 2.5, "the wall stopped the -Z part and the dash slid along it (end %s)" % str(end))
	var segments: Array = trail.segments_of(dash_id)
	check(trail.is_active(dash_id) and segments.size() >= 2, "the bent dash left a multi-segment trail (%d)" % segments.size())
	var first_heading := Vector2.ZERO
	var last_heading := Vector2.ZERO
	if segments.size() >= 2:
		var head: Array = segments[0]
		var tail: Array = segments[segments.size() - 1]
		first_heading = Vector2((head[1] as Vector3).x - (head[0] as Vector3).x, (head[1] as Vector3).z - (head[0] as Vector3).z)
		last_heading = Vector2((tail[1] as Vector3).x - (tail[0] as Vector3).x, (tail[1] as Vector3).z - (tail[0] as Vector3).z)
	var bend := rad_to_deg(absf(first_heading.angle_to(last_heading))) if first_heading != Vector2.ZERO and last_heading != Vector2.ZERO else 0.0
	check(bend > 15.0, "the trail really bends with the slide (%.1f deg)" % bend)
	# Every real dash step after the activation lies ON the trail polyline
	# (no first-to-last chord), and no trail point is past the wall face.
	var on_path := dash_steps.size() >= 3
	var activation_seen := false
	for step: Array in dash_steps:
		var to: Vector3 = step[1]
		var nearest := INF
		for segment: Array in segments:
			nearest = minf(nearest, EffectQueriesScript.flat_distance_to_segment(to, segment[0], segment[1]))
		# Merged straight runs stay within 2 x MERGE_MAX_OFFSET of every step.
		if nearest < 0.05:
			activation_seen = true
		elif activation_seen:
			on_path = false
	check(on_path and activation_seen, "every dash step after the activation lies on the trail (%d steps)" % dash_steps.size())
	var past_wall := false
	for segment: Array in segments:
		for point: Vector3 in [segment[0], segment[1]]:
			if point.z - start.z < -1.0 + 0.45 - 0.03:
				past_wall = true
	check(not past_wall, "no trail point lies closer to the wall than the body radius")
	# BESIDE THE ACTUAL SLIDE LEG. The leg is the longest RECORDED segment of
	# this dash (the wall slide); a fresh real Walker is spawned through the
	# director 0.5 m beside it on the side AWAY from the wall and 1.6 m back
	# from the leg's end (where the player now stands), so no body or wall
	# overlaps it and nothing shoves it out of the footprint. Production
	# widths, collisions and damage are untouched.
	var trail_damage := 0.3 * float(player.get_stats().reference_volley())
	var wall_face_z := start.z - 1.0
	var leg_from := Vector3.ZERO
	var leg_to := Vector3.ZERO
	var leg_length := 0.0
	for segment: Array in segments:
		var seg_a: Vector3 = segment[0]
		var seg_b: Vector3 = segment[1]
		var seg_length := Vector2(seg_b.x - seg_a.x, seg_b.z - seg_a.z).length()
		if seg_length > leg_length:
			leg_length = seg_length
			leg_from = seg_a
			leg_to = seg_b
	var leg_dir := Vector2(leg_to.x - leg_from.x, leg_to.z - leg_from.z).normalized() if leg_length > 0.0001 else Vector2.RIGHT
	check(trail.is_active(dash_id) and leg_length >= 1.5 and leg_dir.x > 0.96,
		"the slide leg is a live recorded segment along the wall (%s -> %s, %.3f m)" % [str(leg_from - start), str(leg_to - start), leg_length])
	var lateral := Vector2(-leg_dir.y, leg_dir.x)
	if lateral.y < 0.0:
		lateral = -lateral
	var back := minf(1.6, leg_length * 0.6)
	var mark := leg_to - Vector3(leg_dir.x, 0.0, leg_dir.y) * back + Vector3(lateral.x, 0.0, lateral.y) * 0.5
	# The bleeder (shoved by the passing body somewhere near the leg's start)
	# steps aside so it cannot touch the new target; the dash is over, so this
	# changes nothing about the trail.
	place(arena, bleeder, start + Vector3(-2.5, 0.0, 2.5) - hero.global_position)
	await physics(1)
	var beside := spawn(arena, WALKER, Vector3(mark.x - hero.global_position.x, 0.0, mark.z - hero.global_position.z), 30.0)
	check(beside != null and EffectQueriesScript.usable_target(beside, leg_from.y, BloodTrail.MAX_VERTICAL_GAP)
		and near(health_lost(beside), 0.0), "a real, full-health, damageable Walker spawned beside the slide leg")
	var beside_radius := float(beside.call("get_body_radius")) if beside != null else 0.45
	var footprint := BloodTrail.TRAIL_WIDTH * 0.5 + beside_radius
	var placed_at: Vector3 = beside.global_position if beside != null else mark
	var player_gap := Vector2(placed_at.x - hero.global_position.x, placed_at.z - hero.global_position.z).length() \
		- beside_radius - float(player.get_body_radius())
	var enemy_gap := INF
	for child: Node in arena.enemies.get_children():
		var other := child as Node3D
		if other == null or other == beside or not other.has_method("get_body_radius") or bool(other.get("is_dead")):
			continue
		enemy_gap = minf(enemy_gap, Vector2(placed_at.x - other.global_position.x, placed_at.z - other.global_position.z).length()
			- beside_radius - float(other.call("get_body_radius")))
	var wall_gap := (placed_at.z - wall_face_z) - beside_radius
	print("info: curve placement leg=%s->%s length=%.3f mark=%s placed=%s radius=%.3f footprint=%.3f player=%s player_gap=%.3f enemy_gap=%.3f wall_gap=%.3f" % [
		str(leg_from - start), str(leg_to - start), leg_length, str(mark - start), str(placed_at - start), beside_radius,
		footprint, str(hero.global_position - start), player_gap, enemy_gap, wall_gap])
	check(player_gap > 0.25 and enemy_gap > 0.25 and wall_gap > 0.25,
		"the beside target has free space: player %.3f, enemies %.3f, wall %.3f m (> 0.25)" % [player_gap, enemy_gap, wall_gap])
	# Wait (bounded) for the REAL trail step to resolve it; record where it
	# stood right before and right after the resolving step.
	var hit_step := -1
	var before_hit := placed_at
	var at_hit := placed_at
	if beside != null:
		for index in range(steps(0.5)):
			before_hit = beside.global_position
			await physics_frame
			at_hit = beside.global_position
			if health_lost(beside) > 0.0:
				hit_step = index + 1
				break
	var before_distance := INF
	var hit_distance := INF
	var hit_touch := at_hit
	for segment: Array in segments:
		before_distance = minf(before_distance, EffectQueriesScript.flat_distance_to_segment(before_hit, segment[0], segment[1]))
		var distance := EffectQueriesScript.flat_distance_to_segment(at_hit, segment[0], segment[1])
		if distance < hit_distance:
			hit_distance = distance
			hit_touch = EffectQueriesScript.closest_on_segment(at_hit, segment[0], segment[1])
	var los_query := PhysicsRayQueryParameters3D.create(hit_touch + Vector3.UP * 0.5, at_hit + Vector3.UP * 0.5, BODY.WORLD)
	var los_hit := hero.get_world_3d().direct_space_state.intersect_ray(los_query)
	print("info: curve resolve step=%d before=%s at=%s distance_before=%.3f distance_at=%.3f footprint=%.3f los=%s health_lost=%.4f expected=%.4f trail_active=%s" % [
		hit_step, str(before_hit - start), str(at_hit - start), before_distance, hit_distance, footprint,
		"clear" if los_hit.is_empty() else str(los_hit.get("collider")), health_lost(beside) if beside != null else -1.0,
		trail_damage, str(trail.is_active(dash_id))])
	check(before_distance < footprint - 0.15 and hit_distance < footprint - 0.15,
		"the beside target stood inside the trail footprint at resolution (%.3f / %.3f < %.3f)" % [before_distance, hit_distance, footprint - 0.15])
	check(los_hit.is_empty(), "a clear world line from the slide leg to the beside target")
	check(hit_step > 0 and beside != null and near(health_lost(beside), trail_damage, 0.0001),
		"an enemy beside the slide leg takes the trail damage once (%.3f of %.3f, step %d)" % [
		health_lost(beside) if beside != null else -1.0, trail_damage, hit_step])
	# Once per dash: still standing inside the live trail, never hit again.
	await physics(steps(0.5))
	var still_distance := INF
	if beside != null:
		for segment: Array in segments:
			still_distance = minf(still_distance, EffectQueriesScript.flat_distance_to_segment(beside.global_position, segment[0], segment[1]))
	check(trail.is_active(dash_id) and still_distance < footprint - 0.15 and beside != null
		and near(health_lost(beside), trail_damage, 0.0001),
		"0.5 s later, still inside the live trail (%.3f m), it was hit only once by this dash (%.3f)" % [still_distance,
		health_lost(beside) if beside != null else -1.0])
	var behind_distance := INF
	for segment: Array in segments:
		behind_distance = minf(behind_distance, EffectQueriesScript.flat_distance_to_segment(behind.global_position, segment[0], segment[1]))
	print("info: curve behind offset=%s distance=%.3f health_lost=%.4f" % [str(behind.global_position - start), behind_distance,
		health_lost(behind)])
	check(near(health_lost(behind), 0.0), "the enemy behind the wall at the bend takes nothing")
	check(trail.max_trail_queries_seen <= BloodTrail.MAX_SEGMENTS, "at most 24 trail queries per step (%d)" % trail.max_trail_queries_seen)
	var strip_problem := visual_problem(arena.combat.effects, BloodTrail.VISUAL_KIND, trail.visual_nodes(),
		BloodTrail.shared_segment_mesh(), trail.segment_count())
	check(strip_problem.is_empty() and _strips_follow_segments(trail), "the bent trail draws one strip along each segment (%s)" % strip_problem)
	# MODEL LEVEL (the real trail model, real physics queries, steps fed
	# through CombatController.on_dash_step; no dash can draw a U): the
	# per-segment broadphase encloses the WHOLE polyline. A first-to-last box
	# of this U would end near x = -2 and miss `corner` at x = 2.7.
	arena.combat.clear_transient_actors(null)
	# Back to the start: spawn() offsets are relative to the player.
	hero.global_position = start
	player.velocity = Vector3.ZERO
	await physics(steps(0.3))
	var u_bleeder := spawn(arena, WALKER, Vector3(-1.6, 0.0, 2.5), 30.0)
	u_bleeder.call("apply_bleed", 1.0, 2.0, 1)
	var corner := spawn(arena, WALKER, Vector3(2.7, 0.0, 4.0), 30.0)
	var both := spawn(arena, WALKER, Vector3(2.5, 0.0, 2.0), 30.0)
	var inner := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 30.0)
	await physics(2)
	var u_points: Array[Vector3] = []
	for index in range(9):
		u_points.append(Vector3(-2.0 + 0.5 * float(index), 0.0, 2.5))
	for index in range(1, 7):
		u_points.append(Vector3(2.0, 0.0, 2.5 + 0.5 * float(index)))
	for index in range(1, 9):
		u_points.append(Vector3(2.0 - 0.5 * float(index), 0.0, 5.5))
	var u_id := 1000001
	for index in range(u_points.size() - 1):
		arena.combat.on_dash_step(u_id, start + u_points[index], start + u_points[index + 1])
	check(trail.is_active(u_id) and trail.segments_of(u_id).size() == 3,
		"collinear steps merge exactly: the U is three segments (%d)" % trail.segments_of(u_id).size())
	await physics(3)
	check(near(health_lost(corner), trail_damage, 0.0001), "an enemy beside the U's far leg is found and hit once (%.3f)" % health_lost(corner))
	check(near(health_lost(both), trail_damage, 0.0001), "an enemy beside two legs is hit ONCE for the dash (%.3f)" % health_lost(both))
	check(near(health_lost(inner), 0.0), "an enemy inside the U, far from every leg, takes nothing")
	# The 12-segment cap rolls: a zig-zag of 15 bent steps keeps the 12
	# newest real segments; nothing is stretched into a chord.
	var zig_id := 1000002
	var zig_from := start + Vector3(-3.5, 0.0, 7.0)
	var zig_bleeder := spawn(arena, WALKER, Vector3(-3.3, 0.0, 7.0), 30.0)
	zig_bleeder.call("apply_bleed", 1.0, 2.0, 1)
	await physics(1)
	var rolled_before := trail.segments_rolled
	var zig_last := zig_from
	for index in range(15):
		var zig_to := zig_last + Vector3(0.5, 0.0, 0.35 if index % 2 == 0 else -0.35)
		arena.combat.on_dash_step(zig_id, zig_last, zig_to)
		zig_last = zig_to
	var zig: Array = trail.segments_of(zig_id)
	var longest := 0.0
	for segment: Array in zig:
		longest = maxf(longest, (segment[1] as Vector3).distance_to(segment[0] as Vector3))
	check(zig.size() == BloodTrail.MAX_SEGMENTS_PER_DASH and trail.segments_rolled > rolled_before
		and longest <= Vector2(0.5, 0.35).length() + 0.001 and not zig.is_empty()
		and (zig[zig.size() - 1][1] as Vector3).distance_to(zig_last) < 0.001,
		"a 13th bent segment drops the dash's oldest; no chord (%d segments, longest %.2f m)" % [zig.size(), longest])
	check(trail.max_segments_seen <= BloodTrail.MAX_SEGMENTS, "never more than 24 segments alive (%d)" % trail.max_segments_seen)


# -------------------------------------------------------------- harvest --

func _harvest_targets(arena: Node, offsets: Array) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for offset: Vector3 in offsets:
		result.append(spawn(arena, WALKER, offset, 40.0))
	return result


func _reset_targets(arena: Node, targets: Array[Node3D], offsets: Array) -> void:
	for index in range(targets.size()):
		place(arena, targets[index], offsets[index])


func _test_harvest_swing() -> void:
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	check(give(arena, &"harvest_swing", 1), "Harvest Swing rank 1 applies")
	var front := [Vector3(1.6, 0.0, -0.5), Vector3(1.9, 0.0, 0.0), Vector3(1.6, 0.0, 0.5)]
	var targets := _harvest_targets(arena, front)
	var base: float = player.get_stats().damage
	fire(arena, Vector3.RIGHT)
	check(bool(player.harvest_ready) and int(player.harvest_charges_stored) == 1, "three distinct direct targets store one charge")
	arena.refresh_hud()
	check(String(arena.hud.ability_label.text).contains("Harvest Swing: READY"), "the HUD shows Harvest Swing READY")
	await physics(2)
	_reset_targets(arena, targets, front)
	var lost_before: Array[float] = []
	for target in targets:
		lost_before.append(health_lost(target))
	fire(arena, Vector3.RIGHT)
	var boosted_ok := true
	for index in range(targets.size()):
		if not near(health_lost(targets[index]) - lost_before[index], base * 1.4, 0.0001):
			boosted_ok = false
	check(boosted_ok, "the empowered swing deals +40%% direct damage (%.2f per target)" % (base * 1.4))
	check(not bool(player.harvest_ready) and int(player.harvest_swings_empowered) == 1 and int(player.harvest_charges_stored) == 1,
		"the empowered swing consumed the charge and did not recharge itself")
	await physics(2)
	_reset_targets(arena, targets, front)
	fire(arena, Vector3.RIGHT)
	check(bool(player.harvest_ready) and int(player.harvest_charges_stored) == 2, "an ordinary three-target swing charges again")
	check(not bool(player.register_harvest_swing(3, false)) and int(player.harvest_charges_stored) == 2, "one stored charge, no stacking")
	await physics(2)
	fire(arena, Vector3.LEFT)
	check(not bool(player.harvest_ready) and int(player.harvest_swings_empowered) == 2, "the next swing consumes the charge even on a miss")
	# Two targets are not enough.
	_reset_targets(arena, targets, front)
	place(arena, targets[2], Vector3(-6.0, 0.0, 6.0))
	await physics(2)
	fire(arena, Vector3.RIGHT)
	check(not bool(player.harvest_ready), "two direct targets store nothing")
	# Bleed strength stays unboosted.
	check(give(arena, &"sharpened_edge", 1) and give(arena, &"bleeding_edge", 1), "Bleeding Edge for the bleed check")
	await physics(2)
	_reset_targets(arena, targets, front)
	fire(arena, Vector3.RIGHT)
	check(bool(player.harvest_ready), "charged again")
	await physics(2)
	_reset_targets(arena, targets, front)
	var lone := targets[0]
	place(arena, targets[1], Vector3(-6.0, 0.0, -6.0))
	place(arena, targets[2], Vector3(-6.0, 0.0, 6.0))
	(lone.get("bleed_stacks") as Array).clear()
	var stats: WeaponStats = player.get_stats()
	fire(arena, Vector3.RIGHT)
	var stacks: Array = lone.get("bleed_stacks")
	var bleed_total := 0.0
	if not stacks.is_empty():
		var newest: Dictionary = stacks[stacks.size() - 1]
		bleed_total = float(newest["per_tick"]) * float(newest["ticks_left"])
	check(near(bleed_total, stats.damage * stats.bleed_fraction, 0.0001),
		"the empowered swing's bleed uses the UNBOOSTED hit (%.3f)" % bleed_total)
	# Whirlwind (needs Wide Sweep 1): one attack, each target once.
	check(give(arena, &"wide_sweep", 1) and give(arena, &"whirlwind", 1), "Wide Sweep 1 and Whirlwind apply")
	var around := [Vector3(-1.5, 0.0, 0.0), Vector3(0.0, 0.0, 1.6), Vector3(0.0, 0.0, -1.6)]
	_reset_targets(arena, targets, around)
	player.harvest_ready = false
	player.swing_counter = int(player.get_stats().whirlwind_every) - 1
	var charges: int = player.harvest_charges_stored
	fire(arena, Vector3.RIGHT)
	check(int(player.whirlwind_count) >= 1 and bool(player.harvest_ready) and int(player.harvest_charges_stored) == charges + 1,
		"a Whirlwind hitting three enemies around counts as ONE attack and stores one charge")
	# Travel discards the stored charge.
	var travelled: bool = await travel(arena)
	check(travelled, "travel starts")
	check(not bool(player.harvest_ready), "travel discards the stored charge")


# ------------------------------------------------------------- previews --

func _texts(view: Dictionary) -> PackedStringArray:
	var result := PackedStringArray()
	for row: Dictionary in view.get("rows", []):
		result.append(String(row.get("text", "")))
	return result


func _test_previews() -> void:
	gl.set_locale_now("en")
	# The card's own stat fields: the primary row must carry one of them.
	var fields := {&"steady_hand": ["steady_hand_bonus"], &"powder_mark": ["powder_mark_fraction", "powder_mark_radius"],
		&"backpedal": ["backpedal_speed_bonus"], &"shrapnel_charge": ["shrapnel_count", "shrapnel_fraction"],
		&"blood_path": ["blood_path_seconds", "blood_path_fraction"], &"harvest_swing": ["harvest_swing_bonus"]}
	for index in [GUNSLINGER, SCATTERGUNNER, REAPER]:
		for id: StringName in NEW_IDS[index]:
			var state := UpgradeState.new(character(index))
			meet_prerequisites(state, id)
			for rank in range(3):
				var view := UpgradePresentation.describe(state, id)
				var rows: Array = view.get("rows", [])
				var primary := 0
				var good := 0
				var clean := true
				var truthful := false
				for row: Dictionary in rows:
					var text := String(row.get("text", ""))
					if bool(row.get("primary", false)):
						primary += 1
						var after := float(row.get("after", NAN))
						for field: String in fields[id]:
							if near(after, state.stats_after(id).get_field_value(field), 0.0001):
								truthful = true
					if StringName(row.get("tone", &"")) == ChoiceCard.TONE_GOOD:
						good += 1
					if text.is_empty() or text.contains("{") or text.contains("_") or bool(row.get("generic", false)):
						clean = false
				var label := "%s rank %d" % [id, rank + 1]
				check(bool(view.get("enabled", false)) and primary == 1 and good >= 1, "%s: enabled, one primary benefit" % label)
				check(clean, "%s: plain rows (%s)" % [label, " / ".join(_texts(view))])
				check(truthful, "%s: the primary number is the real next-rank stat" % label)
				check(String(view.get("rank", "")) == "Next rank: %d/3" % (rank + 1) and bool(view.get("is_new", false)) == (rank == 0),
					"%s: badge and rank line" % label)
				check(state.apply(id), "%s applies" % label)
			check(String(UpgradePresentation.describe(state, id).get("rank", "")) == "MAX", "%s: MAX after rank 3" % id)
	# The approved preview lines (rank 1, English).
	var gun := UpgradeState.new(character(GUNSLINGER))
	var steady := _texts(UpgradePresentation.describe(gun, &"steady_hand"))
	check(steady.size() >= 1 and steady[0] == "Stand still 1s: next shot +50% damage", "Steady Hand: %s" % str(steady))
	var powder := _texts(UpgradePresentation.describe(gun, &"powder_mark"))
	# Step 7 scale contract (Changed-Contracts-DE.md, "Fix08"): the blast line
	# shows absolute damage 60% x 100 = "60.0" (was "0.6"); the "60%" fraction,
	# the 4s mark and the 1.5 m radius are unchanged. One decimal is the
	# documented LocText.format_number(value, 1, 2) precision (the same call
	# as the Heavy Rounds preview check below).
	check(powder.has("3 hits from different shots mark an enemy for 4s")
		and powder.has("Marked enemy killed: explosion for 60% of shot damage") and powder.has("60.0 damage within 1.5 m"),
		"Powder Mark: %s" % str(powder))
	gun.apply(&"steady_hand")
	var steady_two := _texts(UpgradePresentation.describe(gun, &"steady_hand"))
	check(steady_two.size() == 1 and steady_two[0] == "Steady shot: +50% -> +75% damage", "Steady Hand rank 2: %s" % str(steady_two))
	var shotgun := UpgradeState.new(character(SCATTERGUNNER))
	var backpedal := _texts(UpgradePresentation.describe(shotgun, &"backpedal"))
	check(backpedal.size() >= 1 and backpedal[0] == "Shoot while backing away: +20% walking speed for 0.4s", "Backpedal: %s" % str(backpedal))
	var shrapnel := _texts(UpgradePresentation.describe(shotgun, &"shrapnel_charge"))
	# Step 7 scale contract (Changed-Contracts-DE.md, "Fix08"): 75 per shard
	# (30% of the x100 volley 500 over 2 shards), shown as "75.0" (was "0.75").
	check(shrapnel.has("2 ground shards: together up to +30% volley damage") and shrapnel.has("75.0 damage per shard; each hits one enemy once"),
		"Shrapnel Charge: %s" % str(shrapnel))
	var reaper := UpgradeState.new(character(REAPER))
	meet_prerequisites(reaper, &"blood_path")
	var blood := _texts(UpgradePresentation.describe(reaper, &"blood_path"))
	check(blood.has("Sand Step past an enemy that is already bleeding")
		and blood.has("Bleed +1s and a damaging trail for the rest of the dash"), "Blood Path: %s" % str(blood))
	var harvest := _texts(UpgradePresentation.describe(UpgradeState.new(character(REAPER)), &"harvest_swing"))
	check(harvest.has("Hit 3 enemies with one swing") and harvest.has("Next swing: +40% damage"), "Harvest Swing: %s" % str(harvest))
	# Previews follow ordinary upgrades (reference budget), never temporary ones.
	var heavy := UpgradeState.new(character(GUNSLINGER))
	heavy.apply(&"heavy_rounds")
	var reference := heavy.stats.reference_volley()
	var heavy_powder := _texts(UpgradePresentation.describe(heavy, &"powder_mark"))
	check(heavy_powder.has("%s damage within 1.5 m" % LocText.format_number(0.6 * reference, 1, 2)),
		"the explosion number follows Heavy Rounds (%s)" % str(heavy_powder))
	# German, Polish and the pseudo locale.
	for locale in ["de", "pl"]:
		gl.set_locale_now(locale)
		var localized := _texts(UpgradePresentation.describe(UpgradeState.new(character(SCATTERGUNNER)), &"shrapnel_charge"))
		check(localized.size() == 3 and not localized.has("2 ground shards: together up to +30% volley damage"),
			"%s: Shrapnel Charge is translated (%s)" % [locale, str(localized)])
		# Step 7 scale contract (Changed-Contracts-DE.md, "Fix08"): the shard
		# number 75 is rendered "75,0" in de/pl (was "0,75"). The assertion still
		# requires the decimal comma INSIDE the damage number, not the "2,5s".
		check(" ".join(localized).contains("75,0"), "%s: decimal comma (%s)" % [locale, str(localized)])
		for index in [GUNSLINGER, SCATTERGUNNER, REAPER]:
			for id: StringName in NEW_IDS[index]:
				var state := UpgradeState.new(character(index))
				meet_prerequisites(state, id)
				var view := UpgradePresentation.describe(state, id)
				var joined := " ".join(_texts(view))
				check(not joined.is_empty() and not joined.contains("{") and String(view.get("title", "")) != String(Catalog.get_definition(id).display_name),
					"%s: %s title and rows resolved" % [locale, id])
	check(bool(gl.enable_pseudo_locale()), "the developer pseudo locale is available")
	gl.set_locale_now("en_XA")
	var pseudo := " ".join(_texts(UpgradePresentation.describe(UpgradeState.new(character(GUNSLINGER)), &"steady_hand")))
	check(not pseudo.is_empty() and not pseudo.contains("{") and pseudo != "Stand still 1s: next shot +50% damage",
		"pseudo locale renders the new rows (%s)" % pseudo)
	gl.disable_pseudo_locale()
	gl.set_locale_now("en")


# ------------------------------------------------------------ lifecycle --

func _test_lifecycle() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	check(give(arena, &"powder_mark", 1), "Powder Mark for the lifecycle")
	player.shot_requested.connect(capture)
	var payloads: Array = []
	for index in range(3):
		captured.clear()
		fire(arena, Vector3.BACK)
		payloads.append(captured[0][0])
	var marked := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.0), 10.0)
	_mark_with_triggers(arena, marked, payloads)
	var marks: PowderMarks = arena.combat.powder_marks
	check(marks.mark_count() == 1, "a live mark before the secured-finale cancellation")
	arena.combat.cancel_pending_effects()
	check(marks.mark_count() == 0 and marks.pending_count() == 0 and arena.combat.shrapnel.live_count() == 0
		and arena.combat.blood_trail.segment_count() == 0, "the secured-finale cancellation removes every effect without damage")
	check(near(health_lost(marked), 0.0), "no damage from the cancellation")
	# A result freezes the effects (no advance outside PLAYING).
	_mark_with_triggers(arena, marked, payloads)
	var remaining := marks.remaining_seconds(marked)
	arena.finish_run(false, &"hit")
	await frames(10)
	check(int(arena.flow_state) == FLOW_RESULT, "the run reached its result")
	await physics(10)
	check(near(marks.remaining_seconds(marked), remaining), "after the result no effect ages or acts")
	# Restart: a fresh Player and CombatController, old visuals freed.
	var reaper: Node = await new_arena(REAPER)
	check(give(reaper, &"sharpened_edge", 1) and give(reaper, &"bleeding_edge", 1) and give(reaper, &"blood_path", 1)
		and give(reaper, &"harvest_swing", 1), "a Reaper build for Restart")
	var bleeder := spawn(reaper, WALKER, Vector3(2.0, 0.0, 0.0), 30.0)
	bleeder.call("apply_bleed", 2.0, 2.0, 1)
	reaper.player.dash_cooldown_remaining = 0.0
	reaper.player.request_dash(Vector3.RIGHT)
	await physics(steps(0.25))
	var old_trail: BloodTrail = reaper.combat.blood_trail
	var old_nodes: Array = old_trail.visual_nodes()
	check(old_trail.segment_count() > 0 and not old_nodes.is_empty(), "a live trail before Restart")
	reaper.player.harvest_ready = true
	reaper.toggle_pause()
	reaper.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != reaper and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	var all_freed := true
	for node: Variant in old_nodes:
		if is_instance_valid(node):
			all_freed = false
	check(all_freed, "every old trail visual was freed with the scene")
	if fresh.has_method("advance_frame"):
		check(fresh.combat.blood_trail != old_trail and fresh.combat.blood_trail.segment_count() == 0
			and fresh.combat.powder_marks.mark_count() == 0 and fresh.combat.shrapnel.live_count() == 0,
			"the new run starts with empty effect ledgers")
		check(not bool(fresh.player.harvest_ready) and not bool(fresh.player.steady_ready) and int(fresh.player.action_serial) <= 1,
			"no stored charge survives Restart")
