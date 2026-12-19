extends SceneTree

# ---------------------------------------------------------------------------
# ZOMBIE DEATH VARIANTS: the OPT-IN Walker / Runner variant visuals and their
# authored, weapon-specific death rows (scripts/presentation/actors/
# zombie_variant.gd, Enemy "ZOMBIE VARIANTS", WeaponDeathFx "ZOMBIE
# VARIANT ROWS", WeaponDeathProfiles trial Runner). Real enemies (the shipped
# enemy.tscn + walker.tres / runner.tres) opt in with the PER-INSTANCE flag
# zombie_rig_trial; the command-line flag must be ABSENT.
#
# After testing real startup and assets, this test puts its fixtures into the
# resource CACHE under the exact paths (Resource.take_over_path): a
# PlaceholderTexture2D atlas (20 x 48 by 36 x 44 texels, no image), an
# ActorDeathArt naming ROW ZERO, and a PackedScene whose root extends
# ActorVisual with ONE billboard Sprite3D and records configure_variant /
# set_motion. Nothing is written to disk, no setting and no autoload state is
# changed.
#
#   setup       no command-line flag, fixtures resolvable, shipped
#               appearances recognised as original, the shallow trial
#               appearance and the untouched original
#   mapping     documented seed mapping (base + mix(seed) % 18), all 36
#               indices reachable, kinds, row validation, no RNG draw
#   selector    trial Runner positives for pistol / shotgun / scythe; the
#               default scope unchanged; no bypass of source / provenance /
#               hint / kind / weapon checks
#   fx_rows     renderer rows: single registration, row frozen only for an
#               authored record on the zombie atlas, every invalid row
#               refused to 0, real offset drawn, one MultiMesh per sheet
#   variants    36 real enemies (Walker 0..17, Runner 18..35), each with the
#               per-instance flag: binding, configure_variant(index), death
#               art, lethal pistol / shotgun / scythe through the REAL hit
#               transaction, the frozen record row and the ACTUAL drawn atlas
#               offsets + dismemberment pieces (body / stump + 5 fragments /
#               top + bottom half), blood unchanged, ONE sheet for all
#   motion      set_motion(velocity, attacking) fed every live physics step
#   fallback    flag off (Walker / Runner), elite, carrier, duplicated
#               definition, Tank, trial Runner without a registered sheet;
#               gameplay stats parity; preview path draws no RNG
#   integrity   shipped appearances / definitions / fixtures unmodified
#
# Each section prints "SECTION <name> checks=N"; below its minimum it fails.
# Summary: "ZOMBIE DEATH VARIANTS checks=N failures=M sections=K/8"; exit 1 on
# any failure or incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#        --script res://tests/regression/zombie_death_variants.gd
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const ZombieVariant := preload("res://scripts/presentation/actors/zombie_variant.gd")
const FX_PATH := "res://scripts/presentation/weapon_death_fx.gd"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const WALKER_DEF := "res://data/enemies/walker.tres"
const RUNNER_DEF := "res://data/enemies/runner.tres"
const TANK_DEF := "res://data/enemies/tank.tres"
const SECTION_MINIMUMS := {"setup": 8, "mapping": 10, "selector": 14, "fx_rows": 11, "variants": 255, "motion": 4,
	"fallback": 13, "integrity": 5}

const ATLAS_SIZE := Vector2(20 * 48, 36 * 44)
const FRAGMENT_FIRST := 15
const FRAGMENT_Y := 10
const FIXTURE_PIXEL := 0.011
const PLAYER_ID := 424242
const LETHAL := 1.0e7
const WEAPONS := [Profiles.PISTOL, Profiles.SHOTGUN, Profiles.SCYTHE]
# Columns of the drawn FIGURE pieces at age 0 (fixture layout below).
const EXPECTED_COLUMNS := {Profiles.PISTOL: [0], Profiles.SHOTGUN: [4, 15, 16, 17, 18, 19], Profiles.SCYTHE: [8, 12]}
const VISUAL_SOURCE := "@tool\nextends \"res://scripts/presentation/actors/actor_visual.gd\"\n\n" \
	+ "var variant_index := -1\nvar configure_calls := 0\nvar motion_calls := 0\n" \
	+ "var last_velocity := Vector3.ZERO\nvar last_attacking := false\n\n\n" \
	+ "func configure_variant(index: int) -> void:\n\tvariant_index = index\n\tconfigure_calls += 1\n\n\n" \
	+ "func set_motion(motion: Vector3, attacking: bool) -> void:\n\tmotion_calls += 1\n" \
	+ "\tlast_velocity = motion\n\tlast_attacking = attacking\n"

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0

var _walker_def: Resource = null
var _runner_def: Resource = null
var _walker_app: Resource = null
var _runner_app: Resource = null
var _walker_state: Array = []
var _runner_state: Array = []
var _atlas: PlaceholderTexture2D = null
var _art: ActorDeathArt = null
var _art_state: Array = []
var _scene: PackedScene = null
var _camera: Camera3D = null
var _fx: Node3D = null
var _attack := 100
var _spawned: Array[Node] = []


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
	for entry: Array in [["setup", _test_setup], ["mapping", _test_mapping], ["selector", _test_selector],
			["fx_rows", _test_fx_rows], ["variants", _test_variants], ["motion", _test_motion],
			["fallback", _test_fallback], ["integrity", _test_integrity]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		end_section()
	for node in _spawned:
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			node.queue_free()
	for node: Node in [_fx, _camera]:
		if node != null and is_instance_valid(node):
			node.queue_free()
	await process_frame
	print("ZOMBIE DEATH VARIANTS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func regions(first_column: int, count: int, inset: int = 0, top: int = 0, size: int = 0) -> Array[Rect2i]:
	var list: Array[Rect2i] = []
	for index in range(count):
		var column := first_column + index
		if size > 0:
			list.append(Rect2i(column * ZombieVariant.CELL_WIDTH + inset, top, size, size))
		else:
			list.append(Rect2i(column * ZombieVariant.CELL_WIDTH, 0, ZombieVariant.CELL_WIDTH, ZombieVariant.ROW_HEIGHT))
	return list


func appearance_state(app: Resource) -> Array:
	return [app.get(&"visual_scene"), app.get(&"sprite_frames"), int(app.get(&"death_art")), app.get(&"authored_death_art"),
		bool(app.get(&"face_movement")), bool(app.get(&"procedural_pose")), app.get(&"default_visual"), app.resource_path]


func art_state(art: ActorDeathArt) -> Array:
	return [art.atlas, art.pixel_size, art.body_regions.duplicate(), art.stump_regions.duplicate(),
		art.top_half_regions.duplicate(), art.bottom_half_regions.duplicate(), art.fragment_regions.duplicate(),
		art.atlas.resource_path, art.atlas.get_size()]


func bullet(weapon: StringName, attack_name: StringName, attack_id: int, team: int = AttackContext.TEAM_PLAYER,
		source: int = PLAYER_ID) -> AttackContext:
	return AttackContext.new(team, source, attack_id, DamageSource.PROJECTILE, false, false, weapon, attack_name)


func shot_hint(context: AttackContext) -> DeathVisualHint:
	return DeathVisualHint.for_projectile(context.get_hit_provenance(), Vector3(0.0, 0.0, -1.0)) as DeathVisualHint


func death(cause: int, hit: HitProvenance, hint: DeathVisualHint, definition_id: StringName) -> DeathContext:
	return DeathContext.new(777001, Vector3(3.0, 0.0, 4.0), cause, definition_id, hit, false, hint)


func weapon_context(profile: int, definition_id: StringName) -> DeathContext:
	_attack += 1
	if profile == Profiles.SCYTHE:
		return death(DamageSource.MELEE, HitProvenance.legacy(DamageSource.MELEE) as HitProvenance,
			DeathVisualHint.for_melee_swing(&"saber", _attack, false, Vector3.RIGHT, Vector3.ZERO) as DeathVisualHint,
			definition_id)
	var shot := bullet(&"pistol" if profile == Profiles.PISTOL else &"shotgun", &"primary_shot", _attack)
	return death(DamageSource.PROJECTILE, shot.get_hit_provenance(), shot_hint(shot), definition_id)


func new_fx() -> Node3D:
	var fx: Node3D = (load(FX_PATH) as GDScript).new()
	root.add_child(fx)
	fx.call(&"setup", RunFlow.new())
	return fx


func spawn(definition: Resource, seed_value: int, trial: bool, sink: Node3D, at: Vector3, elite: bool = false,
		carrier: bool = false) -> Node3D:
	# The SpawnDirector / CombatController order: configure, bind, then add.
	var enemy := (load(ENEMY_SCENE) as PackedScene).instantiate() as Node3D
	enemy.set(&"definition", definition)
	enemy.call(&"configure_spawn", 1.0, elite, -1, seed_value)
	enemy.set(&"zombie_rig_trial", trial)
	if carrier:
		enemy.set(&"is_cure_carrier", true)
	if sink != null:
		enemy.call(&"bind_weapon_death", Callable(sink, &"admit"))
	enemy.position = at
	root.add_child(enemy)
	_spawned.append(enemy)
	return enemy


func kill(enemy: Node3D, profile: int) -> bool:
	# The REAL lethal transaction with the producers' own frozen facts.
	_attack += 1
	if profile == Profiles.SCYTHE:
		return bool(enemy.call(&"take_attributed_visual_hit", LETHAL, DamageSource.MELEE,
			DeathVisualHint.for_melee_swing(&"saber", _attack, false, Vector3.RIGHT, Vector3.ZERO)))
	var shot := bullet(&"pistol" if profile == Profiles.PISTOL else &"shotgun", &"primary_shot", _attack)
	return bool(enemy.call(&"take_provenanced_hit", LETHAL, shot.get_hit_provenance(), shot_hint(shot)))


func seed_for(kind: int, index: int) -> int:
	for value in range(1, 4096):
		if ZombieVariant.index_for(kind, value) == index:
			return value
	return 0


func model_of(enemy: Node) -> Node:
	var binding: Object = enemy.get(&"visual_binding")
	return binding.get(&"model") as Node if binding != null else null


func variant_of(enemy: Node) -> int:
	return int(enemy.get(&"zombie_variant_index"))


func custom(enemy: Node) -> bool:
	return bool(enemy.call(&"uses_custom_visual"))


func art_mode(enemy: Node) -> int:
	return int(enemy.call(&"death_art_mode"))


func last_record(fx: Node3D) -> Dictionary:
	var list := fx.call(&"records") as Array
	return list[list.size() - 1] as Dictionary if not list.is_empty() else {}


func fxi(fx: Node3D, property: String) -> int:
	return int(fx.get(property))


func with_row(profile: int, row: Variant, index: int) -> Dictionary:
	var request := {"profile": profile, "point": Vector3(float(index), 0.0, 0.0), "direction": Vector3.RIGHT,
		"seed": index, "victim_id": 5000 + index, "attack_id": index}
	if row != null:
		request["variant_row"] = row
	return request


func drawn_ok(fx: Node3D, profile: int, row: int) -> bool:
	# The drawn FIGURE pieces of the ONE live record: rebuilt with the
	# renderer's OWN cell function (_sheet_cell on its registered sheet, the
	# record's frozen row, the live camera axes, in _sync's order). Their atlas
	# columns must be exactly the profile's dismemberment pieces, each at
	# row * ROW_HEIGHT (+ its row-zero y), and their count the renderer's
	# actual sheet draw count. The instance buffer's uv is compared as well
	# whenever the rendering server keeps it (the headless dummy keeps none).
	var view := fx.get_node_or_null("DeathArtSheet1") as MultiMeshInstance3D
	var sheets: Array = fx.get("_sheets")
	var record := last_record(fx)
	if view == null or sheets.is_empty() or record.is_empty() or int(record["row"]) != row:
		return false
	var axes := _camera.global_basis.orthonormalized()
	var piece := Profiles.Piece.new()
	var rects: Array[Rect2i] = []
	for index in range(Profiles.piece_count(profile)):
		if not Profiles.piece(profile, index, float(record["age"]), int(record["seed"]), record["direction"], axes.x, axes.y,
				piece) or not Profiles.is_figure_kind(piece.kind):
			continue
		var cell: Array = fx.call(&"_sheet_cell", sheets[0], piece.kind, piece.variant, piece.frame, row)
		if cell.size() < 3:
			return false
		rects.append(cell[0] as Rect2i)
	var columns: Array = []
	var offsets_ok := not rects.is_empty()
	for rect in rects:
		var column := floori(float(rect.position.x) / float(ZombieVariant.CELL_WIDTH))
		var fragment := column >= FRAGMENT_FIRST
		offsets_ok = offsets_ok and rect.position.y == (FRAGMENT_Y if fragment else 0) + row * ZombieVariant.ROW_HEIGHT \
			and rect.size.y == (24 if fragment else ZombieVariant.ROW_HEIGHT) and rect.end.y <= int(ATLAS_SIZE.y)
		columns.append(column)
	columns.sort()
	var multimesh := view.multimesh
	# The dummy rendering server returns opaque black for all instance data.
	var kept := DisplayServer.get_name() != "headless"
	if kept and multimesh.visible_instance_count == rects.size():
		for index in range(rects.size()):
			var data := multimesh.get_instance_custom_data(index)
			offsets_ok = offsets_ok and absf(data.g * ATLAS_SIZE.y - float(rects[index].position.y)) < 0.5
	return offsets_ok and columns == EXPECTED_COLUMNS[profile] and multimesh.visible_instance_count == rects.size() \
		and int(fx.get("sheet_drawn_pieces")) == rects.size()


func stats(enemy: Node) -> Array:
	var melee_copy := enemy.get(&"melee") as Resource
	var body := (enemy.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	var contact := (enemy.get_node("ContactArea/CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	var melee_facts: Array = []
	if melee_copy != null:
		melee_facts = [melee_copy.get(&"windup_seconds"), melee_copy.get(&"active_seconds"),
			melee_copy.get(&"recovery_seconds"), melee_copy.get(&"cooldown_seconds"), melee_copy.get(&"reach"),
			str(melee_copy.get(&"hit_windows"))]
	return [enemy.get(&"max_health"), enemy.get(&"health"), enemy.get(&"movement_speed"), enemy.call(&"get_xp_reward"),
		enemy.call(&"get_cure_drop_chance"), enemy.get(&"collision_layer"), enemy.get(&"collision_mask"),
		enemy.call(&"get_body_radius"), enemy.call(&"get_hit_radius_bonus"), body.radius, body.height, contact.radius,
		contact.height, melee_copy != null, melee_facts, enemy.call(&"uses_flesh_throw"), enemy.get(&"is_elite")]


# ------------------------------------------------------------------- setup --

func _test_setup() -> void:
	check(not ZombieVariant.enabled(false), "unconfigured isolated tests use base visuals")
	_walker_def = load(WALKER_DEF)
	_runner_def = load(RUNNER_DEF)
	_walker_app = _walker_def.get(&"appearance") as Resource
	_runner_app = _runner_def.get(&"appearance") as Resource
	_walker_state = appearance_state(_walker_app)
	_runner_state = appearance_state(_runner_app)
	# Use the actual main scene and no per-enemy debug flag.
	var boot := (load(ProjectSettings.get_setting("application/run/main_scene")) as PackedScene).instantiate()
	root.add_child(boot)
	check(ZombieVariant.enabled(false), "normal startup enables the roster")
	var live_fx := new_fx()
	for kind in 2:
		var live := spawn(_walker_def if kind == 0 else _runner_def, 77, false, live_fx, Vector3.ZERO)
		check(live.zombie_variant_index == ZombieVariant.index_for(kind, 77) and live.zombie_variant_body(),
			"normal spawn binds the correct body and authored death row")
		var playback: Node = live.visual_binding.model
		var seen := {}
		for direction in 8:
			var heading := Vector3(sin(direction * PI / 4.0), 0, cos(direction * PI / 4.0))
			playback.set_combat_motion(heading, false, Vector3.ZERO)
			var body := playback.get_node("Body") as Sprite3D
			var key := "%s/%s" % [body.texture.resource_path, body.frame_coords.y]
			seen[key] = true
			check(not body.flip_h, "asymmetric features use their own view")
			playback.set_combat_motion(-heading, true, heading)
			check(playback.facing == direction and playback.state == 3 and body.texture.get_size() == Vector2(1344, 3744)
				and key == "%s/%s" % [body.texture.resource_path, body.frame_coords.y], "attack facing wins over retreat")
		check(seen.size() == 8, "eight independent headings")
		check(kill(live, Profiles.SCYTHE), "normal variant accepts a lethal scythe hit")
	boot.free()
	live_fx.free()
	# Before any fixture: a trial exists exactly when both shipped resources do.
	check(ZombieVariant.configure(load("res://data/appearances/zombies/walker.tres"),
		load("res://data/appearances/zombies/runner.tres"), false), "real art profiles are usable")
	var shipped := ResourceLoader.exists(ZombieVariant.VISUAL_SCENE_PATH) and ResourceLoader.exists(ZombieVariant.DEATH_ART_PATH)
	check((ZombieVariant.variant_appearance(_walker_app) != null) == shipped,
		"without the coordinator's resources the trial falls back (shipped=%s)" % shipped)
	# Fixtures (cache only, see header).
	_atlas = PlaceholderTexture2D.new()
	_atlas.size = ATLAS_SIZE
	_atlas.take_over_path(ZombieVariant.DEATH_ATLAS_PATH)
	_art = ActorDeathArt.new()
	_art.atlas = _atlas
	_art.pixel_size = FIXTURE_PIXEL
	_art.body_regions = regions(0, 4)
	_art.stump_regions = regions(4, 4)
	_art.top_half_regions = regions(8, 4)
	_art.bottom_half_regions = regions(12, 3)
	_art.fragment_regions = regions(FRAGMENT_FIRST, 5, 12, FRAGMENT_Y, 24)
	_art.take_over_path(ZombieVariant.DEATH_ART_PATH)
	_art_state = art_state(_art)
	var fixture_script := GDScript.new()
	fixture_script.source_code = VISUAL_SOURCE
	var compiled := fixture_script.reload()
	var visual := Node3D.new()
	visual.name = "ZombieVariantFixture"
	visual.set_script(fixture_script)
	var sprite := Sprite3D.new()
	sprite.name = "Body"
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	visual.add_child(sprite)
	sprite.owner = visual
	_scene = PackedScene.new()
	var packed := _scene.pack(visual)
	visual.free()
	_scene.take_over_path(ZombieVariant.VISUAL_SCENE_PATH)
	check(compiled == OK and packed == OK and load(ZombieVariant.VISUAL_SCENE_PATH) == _scene
		and load(ZombieVariant.DEATH_ART_PATH) == _art and ResourceLoader.exists(ZombieVariant.VISUAL_SCENE_PATH)
		and ResourceLoader.exists(ZombieVariant.DEATH_ART_PATH), "the fixtures resolve at the exact resource paths")
	check(_art.is_usable() and ZombieVariant.is_variant_art(_art) and ZombieVariant.is_variant_texture(_atlas),
		"the fixture death art is usable and on the zombie atlas")
	check(ZombieVariant.original_appearance(ZombieVariant.KIND_WALKER, _walker_app)
		and ZombieVariant.original_appearance(ZombieVariant.KIND_RUNNER, _runner_app),
		"the shipped Walker / Runner appearances are recognised as original")
	check(not ZombieVariant.original_appearance(ZombieVariant.KIND_WALKER, _runner_app)
		and not ZombieVariant.original_appearance(ZombieVariant.KIND_RUNNER, _walker_app)
		and not ZombieVariant.original_appearance(ZombieVariant.KIND_WALKER, _walker_app.duplicate(false))
		and not ZombieVariant.original_appearance(ZombieVariant.NONE, _walker_app),
		"another kind's look, a custom copy and an unknown kind are not original")
	var fixtures: Array[Resource] = [_walker_app.duplicate(false), _runner_app.duplicate(false)]
	for app in fixtures:
		app.set(&"visual_scene", _scene)
		app.set(&"death_art", ZombieVariant.APPEARANCE_AUTHORED)
		app.set(&"authored_death_art", _art)
		app.set(&"face_movement", false)
		app.set(&"procedural_pose", false)
	check(ZombieVariant.configure(fixtures[0], fixtures[1], false), "isolated trial profiles")
	var trial := ZombieVariant.variant_appearance(_walker_app)
	check(trial != null and trial != _walker_app and trial.resource_path == "" and trial.get(&"visual_scene") == _scene
		and int(trial.get(&"death_art")) == ZombieVariant.APPEARANCE_AUTHORED and trial.get(&"authored_death_art") == _art
		and not bool(trial.get(&"face_movement")) and not bool(trial.get(&"procedural_pose"))
		and trial.get(&"default_visual") == _walker_app.get(&"default_visual"),
		"the trial appearance is a SHALLOW copy with the variant scene, authored death art, no facing, no pose")
	check(appearance_state(_walker_app) == _walker_state and appearance_state(_runner_app) == _runner_state,
		"building a trial never writes the shipped appearance")
	_camera = Camera3D.new()
	root.add_child(_camera)
	_camera.look_at_from_position(Vector3(0.0, 14.0, 10.0), Vector3.ZERO)
	_camera.make_current()


# ----------------------------------------------------------------- mapping --

func _test_mapping() -> void:
	var walker_ok := true
	var runner_ok := true
	var seen := {}
	for value in range(1, 257):
		var w := ZombieVariant.index_for(ZombieVariant.KIND_WALKER, value)
		var r := ZombieVariant.index_for(ZombieVariant.KIND_RUNNER, value)
		walker_ok = walker_ok and w == ZombieVariant.WALKER_FIRST + ZombieVariant.mix(value) % 18 and w >= 0 and w <= 17
		runner_ok = runner_ok and r == ZombieVariant.RUNNER_FIRST + ZombieVariant.mix(value) % 18 and r >= 18 and r <= 35
		seen[w] = true
		seen[r] = true
	check(walker_ok, "Walker index = mix(seed) % 18, always 0..17")
	check(runner_ok, "Runner index = 18 + mix(seed) % 18, always 18..35")
	check(seen.size() == ZombieVariant.VARIANT_COUNT, "all 36 variant indices are reachable from seeds")
	var stable := true
	for value: int in [0, -1, -987654321, 0x7FFFFFFFFFFFFFFF, 1 << 40]:
		var first := ZombieVariant.index_for(ZombieVariant.KIND_RUNNER, value)
		stable = stable and first == ZombieVariant.index_for(ZombieVariant.KIND_RUNNER, value) and first >= 18 and first <= 35
	check(stable, "the mapping is deterministic and bounded for zero, negative and 64-bit seeds")
	check(ZombieVariant.index_for(ZombieVariant.NONE, 5) == ZombieVariant.NONE and ZombieVariant.index_for(2, 5) == ZombieVariant.NONE,
		"an unknown kind has no variant")
	var kinds_ok := ZombieVariant.kind_of_index(-1) == ZombieVariant.NONE and ZombieVariant.kind_of_index(36) == ZombieVariant.NONE
	for index in range(36):
		kinds_ok = kinds_ok and ZombieVariant.kind_of_index(index) == (ZombieVariant.KIND_WALKER if index < 18 else ZombieVariant.KIND_RUNNER)
	check(kinds_ok, "0..17 are Walker variants, 18..35 Runner variants, anything else none")
	var rows_ok := true
	for index in range(36):
		rows_ok = rows_ok and ZombieVariant.sanitize_row(index) == index
	for bad: Variant in [-1, 36, 99, "3", 3.0, null, Vector2i(1, 1)]:
		rows_ok = rows_ok and ZombieVariant.sanitize_row(bad) == ZombieVariant.NONE
	check(rows_ok, "sanitize_row accepts int 0..35 only")
	check(ZombieVariant.row_count(ATLAS_SIZE.y) == 36 and ZombieVariant.row_count(44.0 * 3.0) == 3
		and ZombieVariant.row_count(43.0) == 0 and ZombieVariant.row_count(5000.0) == 36 and ZombieVariant.row_count(NAN) == 0,
		"row_count: whole 44-texel rows, bounded by 36")
	check(ZombieVariant.row_offset(35) == 1540 and ZombieVariant.row_offset(1) == 44 and ZombieVariant.row_offset(36) == 0
		and ZombieVariant.row_offset(-1) == 0, "row_offset = row * 44 for a valid row only")
	seed(99)
	var expected := randi()
	seed(99)
	for value in range(64):
		ZombieVariant.index_for(ZombieVariant.KIND_WALKER, value)
	check(randi() == expected, "variant selection never draws from the global RNG")


# ---------------------------------------------------------------- selector --

func _test_selector() -> void:
	check(Profiles.decide(weapon_context(Profiles.PISTOL, &"runner"), false, true) == [Profiles.PISTOL, Profiles.REASON_SELECTED],
		"a trial Runner killed by a real pistol bullet selects PISTOL")
	check(Profiles.select(weapon_context(Profiles.SHOTGUN, &"runner"), false, true) == Profiles.SHOTGUN,
		"a trial Runner killed by a shotgun pellet selects SHOTGUN")
	check(Profiles.select(weapon_context(Profiles.SCYTHE, &"runner"), false, true) == Profiles.SCYTHE,
		"a trial Runner killed by a scythe swing selects SCYTHE")
	check(Profiles.decide(weapon_context(Profiles.PISTOL, &"runner"), true, false)[1] == Profiles.REASON_OUT_OF_SCOPE,
		"without the trial a Runner stays out of scope (walker_body alone never admits it)")
	check(Profiles.decide(weapon_context(Profiles.PISTOL, &"runner"), false)[1] == Profiles.REASON_OUT_OF_SCOPE,
		"the two-argument decide() is unchanged for a Runner")
	check(Profiles.decide(weapon_context(Profiles.PISTOL, &"walker"), false, true)[1] == Profiles.REASON_OUT_OF_SCOPE,
		"trial_runner never admits a Walker without its own walker_body fact")
	check(Profiles.decide(weapon_context(Profiles.PISTOL, &"tank"), true, true)[1] == Profiles.REASON_OUT_OF_SCOPE,
		"trial_runner never admits another definition")
	check(Profiles.decide(weapon_context(Profiles.PISTOL, &"walker"), true) == [Profiles.PISTOL, Profiles.REASON_SELECTED],
		"the default Walker scope is unchanged")
	var enemy_shot := bullet(&"pistol", &"primary_shot", 61, AttackContext.TEAM_ENEMY, 515151)
	check(Profiles.decide(death(DamageSource.PROJECTILE, enemy_shot.get_hit_provenance(), shot_hint(enemy_shot), &"runner"),
		false, true)[1] == Profiles.REASON_NOT_PLAYER, "trial Runner: an enemy-owned projectile still falls back")
	var real := bullet(&"pistol", &"primary_shot", 62)
	var forged := DeathVisualHint.new(DamageSource.PROJECTILE, &"pistol", &"primary_shot", 62,
		real.get_hit_provenance().flight_id, Vector3.RIGHT)
	check(Profiles.decide(death(DamageSource.PROJECTILE, HitProvenance.legacy(DamageSource.PROJECTILE) as HitProvenance, forged,
		&"runner"), false, true)[1] == Profiles.REASON_NOT_PLAYER, "trial Runner: a legacy bridge with a forged hint falls back")
	check(Profiles.decide(death(DamageSource.PROJECTILE, real.get_hit_provenance(), null, &"runner"), false, true)[1]
		== Profiles.REASON_NO_VISUAL, "trial Runner: no frozen hint falls back")
	var other := bullet(&"pistol", &"primary_shot", 62)
	check(Profiles.decide(death(DamageSource.PROJECTILE, real.get_hit_provenance(), shot_hint(other), &"runner"), false, true)[1]
		== Profiles.REASON_IDENTITY_MISMATCH, "trial Runner: another bullet's hint falls back")
	var burn_hint := DeathVisualHint.new(DamageSource.ULTIMATE_BURN, &"pistol", &"primary_shot", 63, 1, Vector3.RIGHT)
	check(Profiles.select(death(DamageSource.ULTIMATE_BURN, HitProvenance.legacy(DamageSource.ULTIMATE_BURN) as HitProvenance,
		burn_hint, &"runner"), false, true) == Profiles.NONE, "trial Runner: an indirect kind with a forged hint falls back")
	var unknown := bullet(&"revolver", &"primary_shot", 64)
	check(Profiles.decide(death(DamageSource.PROJECTILE, unknown.get_hit_provenance(), shot_hint(unknown), &"runner"), false, true)[1]
		== Profiles.REASON_UNKNOWN_WEAPON, "trial Runner: an unknown weapon key falls back")


# ----------------------------------------------------------------- fx_rows --

func _test_fx_rows() -> void:
	var fx := new_fx()
	check(int(fx.call(&"register_death_art", _art)) == 1 and int(fx.call(&"register_death_art", _art)) == 1
		and int(fx.call(&"sheet_count")) == 1, "the shared death art registers ONCE (key 1)")
	var plain_atlas := PlaceholderTexture2D.new()
	plain_atlas.size = ATLAS_SIZE
	var plain := ActorDeathArt.new()
	plain.atlas = plain_atlas
	plain.body_regions = regions(0, 1)
	check(int(fx.call(&"register_death_art", plain)) == 2 and int(fx.call(&"sheet_count")) == 2,
		"another authored sheet registers separately (not row-capable)")
	check(bool(fx.call(&"admit", with_row(Profiles.PISTOL, 5, 1), Profiles.ART_AUTHORED, 1))
		and int(last_record(fx).get("row", -1)) == 5 and fxi(fx, "variant_rows_admitted") == 1,
		"a valid row on the zombie atlas is frozen into the record")
	check(bool(fx.call(&"admit", with_row(Profiles.PISTOL, 36, 2), Profiles.ART_AUTHORED, 1))
		and int(last_record(fx)["row"]) == 0 and fxi(fx, "variant_rows_refused") == 1, "row 36 is refused to row 0")
	check(bool(fx.call(&"admit", with_row(Profiles.SHOTGUN, "3", 3), Profiles.ART_AUTHORED, 1))
		and int(last_record(fx)["row"]) == 0 and fxi(fx, "variant_rows_refused") == 2, "a non-int row is refused to row 0")
	check(bool(fx.call(&"admit", with_row(Profiles.PISTOL, 5, 4), Profiles.ART_BUILT_IN, 0))
		and int(last_record(fx)["row"]) == 0 and int(last_record(fx)["art"]) == Profiles.ART_BUILT_IN
		and fxi(fx, "variant_rows_refused") == 3, "a built-in record never takes a row")
	check(bool(fx.call(&"admit", with_row(Profiles.PISTOL, 5, 5), Profiles.ART_AUTHORED, 2))
		and int(last_record(fx)["row"]) == 0 and fxi(fx, "variant_rows_refused") == 4,
		"a sheet that is not the zombie atlas never takes a row")
	check(bool(fx.call(&"admit", with_row(Profiles.PISTOL, null, 6), Profiles.ART_AUTHORED, 1))
		and int(last_record(fx)["row"]) == 0 and fxi(fx, "variant_rows_refused") == 4,
		"a request without variant_row keeps row 0 silently (unchanged behaviour)")
	check(bool(fx.call(&"admit", with_row(Profiles.PISTOL, 3, 7), Profiles.ART_AUTHORED, 7))
		and int(last_record(fx)["row"]) == 0 and int(last_record(fx)["art"]) == Profiles.ART_BLOOD_ONLY
		and fxi(fx, "variant_rows_refused") == 5, "an unknown sheet downgrades to blood only, row 0")
	fx.call(&"clear")
	fx.call(&"admit", with_row(Profiles.PISTOL, 7, 8), Profiles.ART_AUTHORED, 1)
	fx.call(&"refresh")
	check(drawn_ok(fx, Profiles.PISTOL, 7), "row 7 draws the body cell 7 x 44 texels down the shared atlas")
	var sheet_view := fx.get_node_or_null("DeathArtSheet1") as MultiMeshInstance3D
	check(sheet_view != null and sheet_view.multimesh.instance_count == Profiles.MAX_PIECES and fx.get_child_count() == 3,
		"one pooled MultiMesh per registered sheet, none per row")
	fx.queue_free()


# ---------------------------------------------------------------- variants --

func _test_variants() -> void:
	_fx = new_fx()
	var pairs := {}
	for index in range(ZombieVariant.VARIANT_COUNT):
		var runner := index >= ZombieVariant.RUNNER_FIRST
		var kind := ZombieVariant.KIND_RUNNER if runner else ZombieVariant.KIND_WALKER
		var definition := _runner_def if runner else _walker_def
		var profile: int = WEAPONS[index % 3]
		var label := "%s variant %d (%s)" % ["Runner" if runner else "Walker", index, Profiles.profile_name(profile)]
		var enemy := spawn(definition, seed_for(kind, index), true, _fx, Vector3(4.0 * float(index + 1), 0.0, 0.0))
		var app := enemy.get(&"appearance") as Resource
		check(variant_of(enemy) == index and custom(enemy) and app != definition.get(&"appearance")
			and app.get(&"visual_scene") == _scene and app.get(&"authored_death_art") == _art
			and not bool(app.get(&"face_movement")) and not bool(app.get(&"procedural_pose")),
			"%s: the per-instance flag binds the shallow trial appearance" % label)
		var model := model_of(enemy)
		check(model != null and int(model.get(&"variant_index")) == index and int(model.get(&"configure_calls")) == 1,
			"%s: configure_variant(index) is called once at binding" % label)
		check(art_mode(enemy) == Profiles.ART_AUTHORED and not (enemy.get(&"mesh") as MeshInstance3D).visible
			and bool(enemy.call(&"zombie_variant_body")), "%s: authored death art, built-in capsule hidden" % label)
		_fx.call(&"clear")
		var killed := kill(enemy, profile)
		check(killed and int(enemy.get(&"weapon_death_profile")) == profile and bool(enemy.get(&"weapon_death_presented"))
			and int(enemy.get(&"weapon_death_art")) == Profiles.ART_AUTHORED and bool(enemy.get(&"weapon_death_hides_body")),
			"%s: the real lethal hit admits the weapon death" % label)
		var record := last_record(_fx)
		check(int(record.get("row", -1)) == index and int(record.get("art", -1)) == Profiles.ART_AUTHORED
			and int(record.get("sheet", -1)) == 1 and int(record.get("profile", -1)) == profile,
			"%s: the record freezes row %d of the shared sheet" % [label, index])
		_fx.call(&"refresh")
		check(drawn_ok(_fx, profile, index), "%s: the drawn dismemberment pieces sit at the row's atlas offset" % label)
		check(int(_fx.get("drawn_pieces")) > 0, "%s: the shared blood pieces are still drawn" % label)
		pairs["%d:%d" % [kind, profile]] = true
	check(int(_fx.call(&"sheet_count")) == 1 and fxi(_fx, "sheets_refused") == 0,
		"all thirty-six variants of both kinds share ONE registered sheet")
	check(_fx.get_child_count() == 2, "the renderer holds its view + one sheet view (no per-variant MultiMesh)")
	check(pairs.size() == 6, "both kinds were killed by all three weapons")
	check(fxi(_fx, "variant_rows_admitted") == 35 and fxi(_fx, "variant_rows_refused") == 0,
		"rows 1..35 were admitted (row 0 is the base row), none refused")


# ------------------------------------------------------------------ motion --

func _test_motion() -> void:
	var target := Node3D.new()
	root.add_child(target)
	_spawned.append(target)
	target.position = Vector3(10.0, 0.0, 40.0)
	var walker := spawn(_walker_def, seed_for(ZombieVariant.KIND_WALKER, 2), true, _fx, Vector3(0.0, 0.0, 40.0))
	var runner := spawn(_runner_def, seed_for(ZombieVariant.KIND_RUNNER, 19), true, _fx, Vector3(0.0, 0.0, 44.0))
	var plain := spawn(_walker_def, 3, false, _fx, Vector3(0.0, 0.0, 48.0))
	for enemy: Node3D in [walker, runner, plain]:
		enemy.set(&"player", target)
	for _step in range(4):
		await physics_frame
	await process_frame
	for enemy: Node3D in [walker, runner]:
		var model := model_of(enemy)
		check(model != null and int(model.get(&"motion_calls")) >= 1
			and model.get(&"last_velocity") == enemy.get(&"velocity")
			and bool(model.get(&"last_attacking")) == bool(enemy.call(&"zombie_variant_attacking")),
			"%s: set_motion(velocity, attacking) mirrors the live physics step" % String(enemy.get(&"definition").get(&"id")))
	var w_model := model_of(walker)
	check(w_model != null and int(w_model.get(&"configure_calls")) == 1, "the motion feed never re-configures the variant")
	check(variant_of(plain) == ZombieVariant.NONE and not custom(plain) and (plain.get(&"mesh") as MeshInstance3D).visible,
		"a default Walker beside them keeps its built-in body and gets no feed")


# ---------------------------------------------------------------- fallback --

func _test_fallback() -> void:
	var sheets_before := int(_fx.call(&"sheet_count"))
	var walker := spawn(_walker_def, 11, false, _fx, Vector3(0.0, 0.0, -10.0))
	check(variant_of(walker) == ZombieVariant.NONE and not custom(walker) and walker.get(&"appearance") == _walker_app
		and (walker.get(&"mesh") as MeshInstance3D).visible and art_mode(walker) == Profiles.ART_BUILT_IN,
		"flag off: the Walker keeps its shipped look and built-in death art")
	_fx.call(&"clear")
	var refused_before := fxi(_fx, "variant_rows_refused")
	check(kill(walker, Profiles.PISTOL) and bool(walker.get(&"weapon_death_presented"))
		and int(last_record(_fx).get("art", -1)) == Profiles.ART_BUILT_IN and int(last_record(_fx).get("row", -1)) == 0
		and fxi(_fx, "variant_rows_refused") == refused_before, "flag off: the Walker's pistol death is the exact default")
	var runner := spawn(_runner_def, 12, false, _fx, Vector3(4.0, 0.0, -10.0))
	var admitted_before := fxi(_fx, "admitted")
	check(variant_of(runner) == ZombieVariant.NONE and not custom(runner) and kill(runner, Profiles.PISTOL)
		and int(runner.get(&"weapon_death_profile")) == Profiles.NONE and fxi(_fx, "admitted") == admitted_before,
		"flag off: the Runner keeps its look and stays out of the weapon death scope")
	var elite_walker := spawn(_walker_def, 13, true, _fx, Vector3(8.0, 0.0, -10.0), true)
	check(variant_of(elite_walker) == ZombieVariant.NONE and not custom(elite_walker)
		and art_mode(elite_walker) == Profiles.ART_BUILT_IN, "trial: an elite Walker is never a variant")
	var elite_runner := spawn(_runner_def, 14, true, _fx, Vector3(12.0, 0.0, -10.0), true)
	check(variant_of(elite_runner) == ZombieVariant.NONE and not custom(elite_runner), "trial: an elite Runner is never a variant")
	var carrier := spawn(_walker_def, 15, true, _fx, Vector3(16.0, 0.0, -10.0), false, true)
	check(variant_of(carrier) == ZombieVariant.NONE and not custom(carrier), "trial: a rescue carrier is never a variant")
	var copy := spawn(_walker_def.duplicate(false), 16, true, _fx, Vector3(20.0, 0.0, -10.0))
	check(variant_of(copy) == ZombieVariant.NONE and not custom(copy), "trial: a duplicated (non-shipped) definition is never a variant")
	var tank := spawn(load(TANK_DEF), 17, true, _fx, Vector3(24.0, 0.0, -10.0))
	check(variant_of(tank) == ZombieVariant.NONE and custom(tank)
		and model_of(tank).scene_file_path == "res://scenes/actors/visuals/tank_motion.tscn", "trial: a Tank is never a variant")
	var unbound := spawn(_runner_def, seed_for(ZombieVariant.KIND_RUNNER, 20), true, null, Vector3(28.0, 0.0, -10.0))
	check(variant_of(unbound) == 20 and custom(unbound) and art_mode(unbound) == Profiles.ART_BLOOD_ONLY
		and not bool(unbound.call(&"zombie_variant_body")) and kill(unbound, Profiles.PISTOL)
		and int(unbound.get(&"weapon_death_profile")) == Profiles.NONE,
		"trial Runner WITHOUT a registered sheet keeps the visual but never enters the weapon death scope")
	check(int(_fx.call(&"sheet_count")) == sheets_before, "no fallback body registered another sheet")
	var w_off := spawn(_walker_def, 21, false, _fx, Vector3(0.0, 0.0, -20.0))
	var w_on := spawn(_walker_def, 21, true, _fx, Vector3(4.0, 0.0, -20.0))
	check(variant_of(w_on) >= 0 and stats(w_off) == stats(w_on), "Walker: the variant changes no gameplay value")
	var r_off := spawn(_runner_def, 22, false, _fx, Vector3(8.0, 0.0, -20.0))
	var r_on := spawn(_runner_def, 22, true, _fx, Vector3(12.0, 0.0, -20.0))
	check(variant_of(r_on) >= 18 and stats(r_off) == stats(r_on), "Runner: the variant changes no gameplay value")
	# The out-of-tree preview path builds the variant without any RNG draw.
	var shell := (load(ENEMY_SCENE) as PackedScene).instantiate() as Node3D
	shell.set(&"definition", _walker_def)
	shell.call(&"configure_spawn", 1.0, false, -1, seed_for(ZombieVariant.KIND_WALKER, 3))
	shell.set(&"zombie_rig_trial", true)
	seed(4242)
	var expected := randi()
	seed(4242)
	var built := bool(shell.call(&"build_presentation_preview"))
	var drawn := randi()
	check(built and drawn == expected and variant_of(shell) == 3 and custom(shell),
		"binding a variant (preview path) draws nothing from the global RNG")
	shell.free()


# --------------------------------------------------------------- integrity --

func _test_integrity() -> void:
	check(appearance_state(_walker_app) == _walker_state, "the shipped Walker appearance is unmodified")
	check(appearance_state(_runner_app) == _runner_state, "the shipped Runner appearance is unmodified")
	check(_walker_def.get(&"appearance") == _walker_app and _runner_def.get(&"appearance") == _runner_app
		and _walker_def.resource_path == WALKER_DEF and _runner_def.resource_path == RUNNER_DEF,
		"the shipped definitions still reference their shipped appearances")
	check(art_state(_art) == _art_state, "the shared death art (regions, atlas, pixel size) is unmodified")
	check(load(ZombieVariant.DEATH_ART_PATH) == _art and load(ZombieVariant.VISUAL_SCENE_PATH) == _scene
		and _atlas.resource_path == ZombieVariant.DEATH_ATLAS_PATH and _atlas.size == ATLAS_SIZE,
		"no variant replaced or resized a shared resource")
