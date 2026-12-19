extends SceneTree

# ---------------------------------------------------------------------------
# WEAPON LOOKS regression (docs/ARCHITECTURE.md "Weapon looks and skin
# accents"): the animated standard weapons (pistol, shotgun, scythe), the
# per-instance look resolution, the legacy weapon rules and the cosmetic
# Ultimate accent, through the REAL arena (scenes/run/arena.tscn), Player,
# CombatController and UltimateController. HEADLESS-SAFE: node / resource state
# and camera projections only, no GPU read-back.
#
#   data       the three shipped looks use the provided SpriteFrames (8 cells
#              of 96 x 56 along X, idle + attack), grips and pixel sizes; the
#              grip offset math for both mirror states; WHITE accents; invalid
#              looks are reported; the hand cover only matches the exact sheet;
#              the pure mirror rule with its deadband
#   instances  two Player instances resolve their look separately (one with a
#              QA override); no shared resource is written
#   weapons    Gunslinger and Scattergunner use directional body sheets with
#              separate firearm atlases, Desert Reaper uses a rig visual_scene
#              with the weapon on the moving hand (WeaponAnchor). Each character
#              shows its look on the swing node (nearest filter, alpha
#              scissor, no billboard, resting idle); only the code-built
#              MESHES are hidden; the scythe head sits on the drawn blade root
#   aim        both GUNS (pistol, shotgun), 8 real aim directions: the art
#              points along the aim on SCREEN, the grip stays in the hands,
#              the art faces the camera (never edge-on), no negative scale, the
#              weapon top stays up (mirror)
#   animation  one attack per real trigger (not per pellet), a clean restart,
#              a paused tree freezes it, it returns to idle, disarm / travel
#              rest it, a Double Blast follow-up never animates
#   scythe     the scythe never mirrors (any aim); the art follows the REAL
#              swing, Whirlwind and Harvest swings
#   titan      x2.5 applied once, a VISIBLE crescent on the moved head, one
#              crescent, no second blade; the end and a travel cancel restore
#   cover      (scoped opt-in to the baked sprite) the Gunslinger's
#              baked-pistol cells place the grip on the drawn hand (exact sheet
#              only); other cells keep the hands; the body art is unchanged;
#              the authored hand texels lie on the body
#   overrides  weapon_scene wins over a look; an explicit scene is seen with a
#              body sprite; the legacy hide rule without a replacement (scoped
#              hide_weapon_with_sprite = true); hide_weapon_with_sprite = false
#              keeps the weapon next to sprite art; the appearance
#              hide_weapon; an invalid override falls back
#   accents    all six Ultimates: the shipped look keeps the default palette;
#              a QA override tints that Ultimate's visible art through
#              per-instance materials (Last Harvest afterimages keep the drawn
#              weapon); cancel clears the art
#   lifetime   the run's end rests the art; a new arena / the title free the
#              old view and its pre-draw connection
#
# STAGING (test only): arenas from tests/support/ultimate_pixel_fixture.gd;
# "overrides" TEMPORARILY assigns an ActorAppearance to a cached character
# definition and restores it (teardown asserts every original is back);
# "cover" / "overrides" TEMPORARILY set a definition property
# (uses_scene_sprite, hide_weapon_with_sprite) BEFORE the Player's _ready
# (use_property) and restore it (restore_all; the teardown snapshot compares);
# Ultimate accents use an in-memory duplicate of a shipped look. Files on disk
# are never written (SHA-256 compared).
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/weapon_looks.gd
# Prints "SECTION <name> checks=N" and "WEAPON LOOKS checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section. Engine ERROR /
# SCRIPT ERROR lines must be treated as failures by the runner. The "cover"
# section prints "info:" lines (baked-pistol pixel boxes near each hand texel)
# for visual calibration.
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
const LookView := preload("res://scripts/presentation/actors/weapon_look_view.gd")
const Characters := preload("res://scripts/characters/character_catalog.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const MODEL_SCENE := "res://scenes/actors/visuals/templates/imported_model_visual.tscn"
const BODY_FRAMES := "res://assets/sprites/gunslinger/preview_frames.tres"
const SHEET := "res://assets/sprites/gunslinger/preview.png"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const LOOKS := {0: "res://data/appearances/weapon_looks/pistol_look.tres",
	1: "res://data/appearances/weapon_looks/scythe_look.tres", 2: "res://data/appearances/weapon_looks/shotgun_look.tres"}
const FRAMES := {0: "res://assets/sprites/weapons/pistol_frames.tres", 1: "res://assets/sprites/weapons/scythe_frames.tres",
	2: "res://assets/sprites/weapons/shotgun_frames.tres"}
const SHEETS := {0: "res://assets/sprites/weapons/pistol.png", 1: "res://assets/sprites/weapons/scythe.png",
	2: "res://assets/sprites/weapons/shotgun.png"}
const GRIPS := {0: Vector2(20, 31), 1: Vector2(15, 15), 2: Vector2(24, 27)}
const SIZES := {0: 0.025, 1: 0.025, 2: 0.025}
const ULTIMATES: Array[StringName] = [&"sun_lance", &"gravity_core", &"crossfire", &"dragon_breath", &"titan_scythe",
	&"last_harvest"]
const ACCENTS := {&"sun_lance": Color(0.25, 0.85, 1.0), &"gravity_core": Color(1.0, 0.5, 0.2),
	&"crossfire": Color(0.4, 1.0, 0.4), &"dragon_breath": Color(0.6, 0.4, 1.0), &"titan_scythe": Color(1.0, 0.85, 0.3),
	&"last_harvest": Color(1.0, 0.3, 0.5)}
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const ART_FILES := ["res://data/appearances/weapon_looks/pistol_look.tres", "res://data/appearances/weapon_looks/scythe_look.tres",
	"res://data/appearances/weapon_looks/shotgun_look.tres", "res://assets/sprites/weapons/pistol_frames.tres",
	"res://assets/sprites/weapons/scythe_frames.tres", "res://assets/sprites/weapons/shotgun_frames.tres",
	"res://assets/sprites/weapons/pistol.png", "res://assets/sprites/weapons/scythe.png", "res://assets/sprites/weapons/shotgun.png",
	"res://data/appearances/gunslinger.tres", "res://data/appearances/desert_reaper.tres",
	"res://data/appearances/scattergunner.tres", "res://assets/sprites/gunslinger/preview.png",
	"res://assets/sprites/gunslinger/preview_frames.tres", "res://scenes/player/player.tscn"]
# Checks a passing run executes per section (counted from the source).
const SECTION_MINIMUMS := {"data": 14, "instances": 2, "weapons": 13, "aim": 20, "animation": 7, "scythe": 5, "titan": 5,
	"cover": 14, "overrides": 7, "accents": 19, "lifetime": 3}
# The scythe's drawn blade root (texels along the art) = the previous 1.55 m.
const SCYTHE_HEAD_TEXELS := 62.0
const SCYTHE_HEAD_REACH := 1.55
# Distance (m) allowed between the weapon swing node and the rigged hand's grip.
const HAND_TOLERANCE := 0.08

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _originals := {}
# Resource -> {property: original value} (use_property / restore_all).
var _property_originals := {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(section_name: String) -> void:
	restore_all()
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func until_frames(condition: Callable, max_frames: int) -> bool:
	for index in range(max_frames):
		if bool(condition.call()):
			return true
		await process_frame
	return bool(condition.call())


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func same_color(value: Variant, expected: Color) -> bool:
	if not value is Color:
		return false
	var color: Color = value
	return absf(color.r - expected.r) < 0.002 and absf(color.g - expected.g) < 0.002 and absf(color.b - expected.b) < 0.002


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := Fixture.file_stamps(PERSISTED + ART_FILES)
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	var shared_before := shared_snapshot()
	_test_data()
	await _test_instances(shared_before)
	await _test_weapons()
	await _test_aim()
	await _test_animation()
	await _test_scythe()
	await _test_titan()
	await _test_cover()
	await _test_overrides()
	await _test_accents()
	await _test_lifetime()
	restore_all()
	Fixture.unpin_aim(gi)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	session.selected_map_id = &"desert_dunes"
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(shared_snapshot() == shared_before and Fixture.file_stamps(PERSISTED + ART_FILES) == stamps,
		"no shared look / frames / appearance / Ultimate material was written; the real files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("WEAPON LOOKS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func arena_for(character: int, ultimate_id: StringName = &"", seed_value: int = 4242) -> Node:
	return await Fixture.build_arena(self, gp, session, ultimate_id, seed_value, character)


func look_of(character: int) -> WeaponLook:
	return load(LOOKS[character]) as WeaponLook


func view_of(hero: Node) -> LookView:
	return hero.get("weapon_look_view") as LookView


func definition(character: int) -> CharacterDefinition:
	return Characters.get_definition(character)


func use_look(target: Resource, look: ActorAppearance) -> void:
	# STAGING: a temporary appearance of a cached definition (restore_all).
	if not _originals.has(target):
		_originals[target] = target.get(&"appearance")
	target.set(&"appearance", look)


func use_property(target: Resource, property: StringName, value: Variant) -> void:
	# STAGING: a temporary value of a cached definition property, set BEFORE
	# the Player's _ready reads it (restore_all puts the original back).
	if not _property_originals.has(target):
		_property_originals[target] = {}
	var saved: Dictionary = _property_originals[target]
	if not saved.has(property):
		saved[property] = target.get(property)
	target.set(property, value)


func restore_all() -> void:
	for target: Resource in _originals:
		target.set(&"appearance", _originals[target])
	_originals.clear()
	for target: Resource in _property_originals:
		var saved: Dictionary = _property_originals[target]
		for property: StringName in saved:
			target.set(property, saved[property])
	_property_originals.clear()


func hand_grip(hero: Node) -> Variant:
	# The rigged hand's grip (the weapon anchor's weapon_grip_world()), or null.
	var binding: Object = hero.get("visual_binding")
	if binding == null:
		return null
	var anchor := binding.call(&"anchor_node", &"weapon") as Node3D
	if anchor == null or not anchor.has_method(&"weapon_grip_world"):
		return null
	return anchor.call(&"weapon_grip_world")


func weapon_on_hand(hero: Node) -> bool:
	# The weapon swing node sits on the rigged hand's valid grip.
	var grip: Variant = hand_grip(hero)
	return grip is Vector3 and (hero.get("weapon_mesh") as Node3D).global_position.distance_to(grip) <= HAND_TOLERANCE


func reaper_sheet(hero: Node) -> bool:
	var holder := hero.get("visual_binding").model as Node3D
	if holder == null or not holder.find_children("*", "SubViewport", true, false).is_empty() \
			or not holder.find_children("*", "CollisionObject3D", true, false).is_empty():
		return false
	for part in ["Upper", "Lower"]:
		var sprite := holder.get_node_or_null(part) as Sprite3D
		if sprite == null or sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED \
				or sprite.texture != preload("res://assets/sprites/reaper/motion.png") \
				or not sprite.is_visible_in_tree() or not near(sprite.pixel_size, 0.05):
			return false
	return true


func frames_snapshot(sprite_frames: SpriteFrames) -> Array:
	var result := []
	if sprite_frames == null:
		return result
	for animation_name in sprite_frames.get_animation_names():
		result.append([animation_name, sprite_frames.get_animation_speed(animation_name),
			sprite_frames.get_animation_loop(animation_name), sprite_frames.get_frame_count(animation_name)])
		for index in range(sprite_frames.get_frame_count(animation_name)):
			var texture := sprite_frames.get_frame_texture(animation_name, index)
			result.append([texture, (texture as AtlasTexture).region if texture is AtlasTexture else Rect2(),
				sprite_frames.get_frame_duration(animation_name, index)])
	return result


func look_snapshot(look: WeaponLook) -> Array:
	return [look.sprite_frames, look.idle_animation, look.attack_animation, look.grip, look.pixel_size, look.anchor,
		look.camera_nudge, look.head_texels, look.hand_cover_sheet, look.hand_cover_sheet_size, look.hand_cover_cells.duplicate(),
		look.ultimate_accent, look.ultimate_accents.duplicate(), frames_snapshot(look.sprite_frames)]


func shared_snapshot() -> Array:
	# Everything production code must never write (compared by value / identity).
	var result := []
	for index in range(3):
		var character := definition(index)
		var look := character.appearance
		result.append([look, look.weapon_look, look.weapon_scene, look.hide_weapon, look.sprite_frames, look.visual_scene,
			character.hide_weapon_with_sprite, character.uses_scene_sprite, look_snapshot(look_of(index))])
	var scene := (load(PLAYER_SCENE) as PackedScene).instantiate()
	result.append(frames_snapshot((scene.get_node("AnimatedSprite3D") as AnimatedSprite3D).sprite_frames))
	scene.free()
	result.append([PixelArt.crescent_material().albedo_color, PixelArt.upright_quad().material == PixelArt.upright_material(),
		PixelArt.upright_material().get_shader_parameter(&"accent")])
	return result


func crescents(hero: Node) -> int:
	var count := 0
	for node in (hero.get("weapon_pivot") as Node3D).find_children("TitanCrescent", "", true, false):
		if not node.is_queued_for_deletion():
			count += 1
	return count


func legacy_hidden(weapon_node: Node3D) -> bool:
	# Every code-built MESH under the swing node is hidden (Box or scythe parts).
	var found := 0
	for path: String in ["Box", "Scythe/Shaft", "Scythe/Head/Collar", "Scythe/Head/Blade"]:
		var part := weapon_node.get_node_or_null(path) as Node3D
		if part != null:
			found += 1
			if part.is_visible_in_tree():
				return false
	return found > 0


func head_distance(hero: Node) -> float:
	var weapon_node := hero.get("weapon_mesh") as Node3D
	var head := weapon_node.get_node_or_null(^"Scythe/Head") as Node3D
	if head == null:
		return -1.0
	var span := head.global_position - weapon_node.global_position
	return Vector2(span.x, span.z).length()


func art_follows_swing(hero: Node, view: LookView, scale_value: float) -> bool:
	# The art's +X is the swing node's -Z (aim AND swing rotation), scaled once.
	view.sync_pose()
	var swing_axis := -(hero.get("weapon_mesh") as Node3D).global_basis.z
	return view.global_basis.x.normalized().dot(swing_axis.normalized()) > 0.9999 \
		and near(view.global_basis.x.length(), scale_value, 0.001)


func swing_settled(hero: Node) -> bool:
	# No swing tween of the Player is running.
	var tween := hero.get("weapon_tween") as Tween
	return tween == null or not tween.is_running()


func pre_draw_views() -> int:
	# Live WeaponLookView instances connected to RenderingServer.frame_pre_draw.
	var count := 0
	for connection: Dictionary in RenderingServer.frame_pre_draw.get_connections():
		var target: Object = (connection["callable"] as Callable).get_object()
		if target != null and is_instance_valid(target) and target.get_script() == LookView:
			count += 1
	return count


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	begin("data")
	for character in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var look := look_of(character)
		check(definition(character).appearance.weapon_look == look and look.sprite_frames == load(FRAMES[character])
			and look.problems().is_empty() and look.grip == GRIPS[character] and near(look.pixel_size, SIZES[character]),
			"%s: the shipped appearance uses the provided frames, grip %s and %.3f m per texel"
			% [definition(character).id, str(GRIPS[character]), SIZES[character]])
	for character in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var sprite_frames := look_of(character).sprite_frames
		var cells_ok := sprite_frames.get_frame_count(&"idle") == 1 and sprite_frames.get_frame_count(&"attack") == 7 \
			and not sprite_frames.get_animation_loop(&"attack") and look_of(character).cell_size() == Vector2(96, 56)
		var cells := [[&"idle", 0]]
		for index in range(7):
			cells.append([&"attack", index])
		for cell_index in range(cells.size()):
			var texture := sprite_frames.get_frame_texture(cells[cell_index][0], cells[cell_index][1]) as AtlasTexture
			cells_ok = cells_ok and texture != null and texture.atlas == load(SHEETS[character]) \
				and texture.region == Rect2(96 * cell_index, 0, 96, 56) and texture.atlas.get_size() == Vector2(768, 56)
		check(cells_ok, "%s: 8 cells of 96 x 56 along X (idle = cell 0, attack = cells 1..7 ending at rest)" % FRAMES[character])
	for character in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var look := look_of(character)
		var size := look.cell_size()
		var plain := look.sprite_offset(false)
		var mirrored := look.sprite_offset(true)
		# Local texel position of the grip (centred Sprite3D; see WeaponLook).
		check(near(-size.x * 0.5 + plain.x + look.grip.x, 0.0) and near(plain.y + size.y * 0.5 - look.grip.y, 0.0)
			and near(-size.x * 0.5 + mirrored.x + look.grip.x, 0.0) and near(mirrored.y - size.y * 0.5 + look.grip.y, 0.0),
			"%s: the grip texel sits on the node origin, plain and mirrored" % LOOKS[character])
	var white := true
	for character in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		for id: StringName in ULTIMATES:
			white = white and look_of(character).accent_for(id) == Color.WHITE
	check(white, "every shipped look keeps the default Ultimate palette (WHITE accents)")
	var empty := WeaponLook.new()
	var unnamed := WeaponLook.new()
	unnamed.sprite_frames = look_of(GUNSLINGER).sprite_frames
	unnamed.attack_animation = &"missing"
	var flat := WeaponLook.new()
	flat.sprite_frames = look_of(GUNSLINGER).sprite_frames
	flat.pixel_size = 0.0
	check(not empty.problems().is_empty() and not unnamed.problems().is_empty() and not flat.problems().is_empty(),
		"missing frames, a missing animation and a zero pixel size are reported")
	var qa := look_of(REAPER).duplicate() as WeaponLook
	qa.ultimate_accent = Color(0.5, 0.5, 0.5)
	qa.ultimate_accents = {&"titan_scythe": Color(1.0, 0.2, 0.1)}
	check(same_color(qa.accent_for(&"titan_scythe"), Color(1.0, 0.2, 0.1)) and same_color(qa.accent_for(&"last_harvest"),
		Color(0.5, 0.5, 0.5)) and look_of(REAPER).ultimate_accents.is_empty() and look_of(REAPER).ultimate_accent == Color.WHITE
		and WeaponLook.clean_accent(Color(NAN, 0.0, 0.0)) == Color.WHITE
		and WeaponLook.clean_accent(Color(2.0, -1.0, 0.5, 0.2)) == Color(1.0, 0.0, 0.5, 1.0),
		"per-Ultimate accents override the shared accent on an in-memory copy; the shipped look stays WHITE; bad colours clean up")
	var scene := (load(PLAYER_SCENE) as PackedScene).instantiate()
	var body_frames := (scene.get_node("AnimatedSprite3D") as AnimatedSprite3D).sprite_frames
	var side := body_frames.get_frame_texture(&"walk_right", 0) as AtlasTexture
	var front := body_frames.get_frame_texture(&"walk_down", 0) as AtlasTexture
	var fake := AtlasTexture.new()
	fake.atlas = ImageTexture.create_from_image(Image.create(256, 256, false, Image.FORMAT_RGBA8))
	fake.region = side.region
	var pistol := look_of(GUNSLINGER)
	check(pistol.hand_texel(side) == pistol.hand_cover_cells.get(Vector2i(side.region.position))
		and pistol.hand_texel(side) is Vector2 and pistol.hand_texel(front) == null and pistol.hand_texel(fake) == null
		and look_of(SCATTERGUNNER).hand_texel(side) == null,
		"the hand cover matches only listed cells of the exact original sheet (path and size)")
	scene.free()
	var right := Vector3.RIGHT
	check(not LookView.screen_flip(Vector3.RIGHT, right, true) and LookView.screen_flip(Vector3.LEFT, right, false)
		and LookView.screen_flip(Vector3.FORWARD, right, true) and not LookView.screen_flip(Vector3.FORWARD, right, false)
		and LookView.screen_flip(Vector3.ZERO, right, true) and not LookView.screen_flip(Vector3(0.05, 0.0, -1.0), right, false),
		"mirror rule: left of the screen mirrors, right does not, straight up / down (deadband) keeps the choice")


# -------------------------------------------------------------- instances --

func _test_instances(shared_before: Array) -> void:
	begin("instances")
	session.selected_character = GUNSLINGER
	var stage := Node3D.new()
	stage.name = "WeaponLookStage"
	root.add_child(stage)
	var scene := load(PLAYER_SCENE) as PackedScene
	var qa := look_of(GUNSLINGER).duplicate() as WeaponLook
	qa.ultimate_accents = {&"sun_lance": ACCENTS[&"sun_lance"], &"gravity_core": ACCENTS[&"gravity_core"]}
	var tinted := scene.instantiate()
	tinted.set("weapon_look_override", qa)
	var plain := scene.instantiate()
	for hero: Node3D in [tinted, plain]:
		stage.add_child(hero)
		hero.set_physics_process(false)
	await frames(2)
	var tinted_view := view_of(tinted)
	var plain_view := view_of(plain)
	check(tinted.get("weapon_look") == qa and plain.get("weapon_look") == look_of(GUNSLINGER) and tinted_view != null
		and plain_view != null and tinted_view != plain_view and tinted_view.look == qa and plain_view.look == look_of(GUNSLINGER)
		and same_color(tinted.call("ultimate_accent", &"sun_lance"), ACCENTS[&"sun_lance"])
		and same_color(tinted.call("ultimate_accent", &"gravity_core"), ACCENTS[&"gravity_core"])
		and plain.call("ultimate_accent", &"sun_lance") == Color.WHITE and plain.call("ultimate_accent", &"gravity_core") == Color.WHITE,
		"two Players resolve their looks separately (QA tinted override vs the shipped look)")
	stage.queue_free()
	await frames(2)
	check(shared_snapshot() == shared_before and look_of(GUNSLINGER).ultimate_accents.is_empty(),
		"neither instance wrote the shared look, its frames, the appearance or the Ultimate materials")


# ---------------------------------------------------------------- weapons --

func _test_weapons() -> void:
	begin("weapons")
	check(not definition(GUNSLINGER).uses_scene_sprite and not definition(GUNSLINGER).uses_sprite_art()
		and definition(GUNSLINGER).uses_custom_visual() and definition(REAPER).uses_custom_visual()
		and definition(SCATTERGUNNER).uses_custom_visual() and not definition(REAPER).hide_weapon_with_sprite
		and not definition(SCATTERGUNNER).hide_weapon_with_sprite,
		"defaults: custom body scenes with visible weapons"
		+ " and never hide the weapon with sprite art")
	for character in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var arena: Node = await arena_for(character)
		var hero: Node3D = arena.get("player")
		var view := view_of(hero)
		var weapon_node := hero.get("weapon_mesh") as Node3D
		var id := String(definition(character).id)
		check(view != null and view.get_parent() == weapon_node and view.is_visible_in_tree()
			and view.sprite_frames == (preload("res://scripts/presentation/actors/scythe_art.gd").DEFAULT if character == REAPER else load(FRAMES[character]))
			and near(view.pixel_size, 0.05 if character == REAPER else SIZES[character])
			and view.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST and view.alpha_cut == SpriteBase3D.ALPHA_CUT_DISCARD
			and view.billboard == BaseMaterial3D.BILLBOARD_DISABLED and not view.shaded and view.double_sided and view.top_level
			and view.is_resting() and hero.get("weapon_look") == view.look
			and (view.look != look_of(character) if character == REAPER else view.look == look_of(character)),
			"%s: the animated look is shown on the swing node (nearest, alpha scissor, resting idle)" % id)
		var scythe := weapon_node.get_node_or_null(^"Scythe") as Node3D
		check(weapon_node.visible and legacy_hidden(weapon_node) and near((hero.get("weapon_pivot") as Node3D).position.y, 0.95)
			and (scythe == null or (scythe.is_visible_in_tree() and (scythe.get_node(^"Head") as Node3D).is_visible_in_tree())),
			"%s: only the code-built meshes are hidden; WeaponModel / Scythe / Head stay; pivot unchanged" % id)
		var body_mesh := hero.get("body_mesh") as MeshInstance3D
		var scene_sprite := hero.get_node("AnimatedSprite3D") as AnimatedSprite3D
		if character in [GUNSLINGER, SCATTERGUNNER]:
			# Motion sheet with a separate firearm; the preview frames
			# stay on the (hidden) scene sprite (legacy art: see "cover").
			check(hero.get("body_sprite") == null and not scene_sprite.visible and not body_mesh.visible
				and view.sidearm_sprite != null and view.is_shotgun == (character == SCATTERGUNNER)
				and view.sidearm_sprite.texture == (LookView.Shotguns.ATLAS if view.is_shotgun else LookView.Sidearms.ATLAS)
				and hero.get("visual_binding").model.has_method(&"snap_shot") and weapon_node.visible and scene_sprite.sprite_frames != null
				and scene_sprite.sprite_frames.has_animation(&"walk_right") and near(scene_sprite.pixel_size, 0.035),
				"%s: directional body and separate weapon atlas with legacy frames intact" % id)
			if character == SCATTERGUNNER:
				var body: Node3D = hero.get("visual_binding").model
				var aligned := true
				for sample in 6:
					await process_frame
					var sector: int = body.get("facing")
					var pose: int = body.get("pose")
					var pixel := LookView.Shotguns.grip(sector, pose)
					var hand: Vector3 = body.call(&"cell_point", pixel)
					var cell := LookView.Shotguns.cell(view.sidearm_index, sector, LookView.Shotguns.phase(pose))
					aligned = aligned and view.sidearm_sprite.is_visible_in_tree() and view.sidearm_sprite.region_rect == cell \
						and near(view.sidearm_sprite.global_position.distance_to(hand), 0.035)
				check(aligned, "Scattergunner: carry follows the hand and facing over six frames")
		else:
			var binding: Object = hero.get("visual_binding")
			var model := binding.get("model") as Node3D if binding != null else null
			check(binding != null and bool(binding.call(&"is_bound")) and model != null and is_instance_valid(model)
				and model.is_visible_in_tree() and reaper_sheet(hero) and not body_mesh.visible and not scene_sprite.visible
				and hero.get("body_sprite") == null and weapon_node.visible,
				"%s: the motion sheet replaces capsule and scene sprite; the weapon stays visible" % id)
			var on_hand := true
			for sample in range(6):
				await process_frame
				on_hand = on_hand and weapon_on_hand(hero)
			check(on_hand and view.is_visible_in_tree() and near((hero.get("weapon_pivot") as Node3D).position.y, 0.95),
				"%s: the weapon follows the rigged hand (WeaponAnchor grip) over 6 frames; the pivot stays at 0.95 m" % id)
		if character == REAPER:
			var head := weapon_node.get_node(^"Scythe/Head") as Node3D
			var local := weapon_node.global_transform.affine_inverse() * head.global_position
			check(near(local.z, -look_of(REAPER).head_reach(), 0.001) and near(local.x, 0.0, 0.001) and near(local.y, 0.0, 0.001)
				and near(look_of(REAPER).head_texels, SCYTHE_HEAD_TEXELS, 0.0001)
				and near(look_of(REAPER).head_reach(), SCYTHE_HEAD_REACH, 0.0001),
				"Desert Reaper: Scythe/Head sits on the drawn blade root (%.3f m along the aim, %.6f texels)"
				% [look_of(REAPER).head_reach(), look_of(REAPER).head_texels])


# -------------------------------------------------------------------- aim --

func _test_aim() -> void:
	begin("aim")
	# The mirror rule is a GUN rule (the scythe never mirrors, see "scythe"):
	# both guns retain the same legacy mount under their directional layers.
	for character in [GUNSLINGER, SCATTERGUNNER]:
		await _aim_sweep(character)


func _aim_sweep(character: int) -> void:
	var arena: Node = await arena_for(character)
	var hero: Node3D = arena.get("player")
	var view := view_of(hero)
	var camera := arena.get("camera") as Camera3D
	var weapon_node := hero.get("weapon_mesh") as Node3D
	var id := String(definition(character).id)
	check(view != null and (hero.get("weapon") as WeaponDefinition).model_kind != WeaponDefinition.ModelKind.SCYTHE
		and view.look == look_of(character) and view.look != look_of(REAPER),
		"%s: the aim sweep runs on a gun look" % id)
	for index in range(8):
		var direction := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(index) / 8.0)
		Fixture.pin_aim(gi, arena, direction)
		await physics(2)
		view.sync_pose()
		var grip := camera.unproject_position(view.global_position)
		var tip := camera.unproject_position(view.global_position + view.global_basis.x.normalized())
		var hands := camera.unproject_position(weapon_node.global_position)
		var aimed := camera.unproject_position(weapon_node.global_position + direction)
		var along := (tip - grip).normalized().dot((aimed - hands).normalized())
		var side := direction.dot(camera.global_basis.x)
		var up_world := view.global_basis.y.normalized() * (-1.0 if view.flip_v else 1.0)
		var up_screen := camera.unproject_position(view.global_position + up_world) - grip
		var facing := absf(view.global_basis.z.normalized().dot(camera.global_basis.z.normalized()))
		var ok := along > 0.999 and grip.distance_to(hands) < 0.75 and view.global_basis.determinant() > 0.0 and facing > 0.5 \
			and view.is_visible_in_tree() and view.double_sided
		if absf(side) > 0.2:
			ok = ok and view.flip_v == (side < 0.0) and up_screen.y < 0.0 and view.offset == view.look.sprite_offset(view.flip_v)
		check(ok, "%s aim %d deg: on-screen direction %.4f, grip on the hands, faces the camera (%.2f), weapon top up"
			% [id, index * 45, along, facing])
	Fixture.pin_aim(gi, arena, Vector3.LEFT)
	await physics(2)
	view.sync_pose()
	var left_mirrored := view.flip_v
	Fixture.pin_aim(gi, arena, Vector3.FORWARD)
	await physics(2)
	view.sync_pose()
	var kept_mirrored := view.flip_v
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	await physics(2)
	view.sync_pose()
	var right_plain := not view.flip_v
	Fixture.pin_aim(gi, arena, Vector3.FORWARD)
	await physics(2)
	view.sync_pose()
	check(left_mirrored and kept_mirrored and right_plain and not view.flip_v,
		"%s: aiming straight up the screen keeps the previous mirror choice (no flicker)" % id)
	Fixture.unpin_aim(gi)


# -------------------------------------------------------------- animation --

func _test_animation() -> void:
	begin("animation")
	var arena: Node = await arena_for(SCATTERGUNNER)
	var hero: Node3D = arena.get("player")
	var view := view_of(hero)
	var bullets := arena.get("bullets") as Node
	var attack := view.look.attack_animation
	var before := view.attacks_started
	var shots_before := bullets.get_child_count()
	Fixture.fire(arena, Vector3.RIGHT)
	check(view.attacks_started == before + 1 and view.animation == attack and view.frame == 0 and view.is_playing()
		and bullets.get_child_count() - shots_before > 1,
		"one shotgun trigger (%d pellets) starts ONE attack animation" % (bullets.get_child_count() - shots_before))
	await until_frames(func() -> bool: return view.frame >= 2, 60)
	var advanced := view.frame >= 2
	hero.set("shot_cooldown", 0.0)
	Fixture.fire(arena, Vector3.RIGHT)
	check(advanced and view.attacks_started == before + 2 and view.animation == attack and view.frame == 0
		and near(view.frame_progress, 0.0) and view.is_playing(), "a retrigger restarts the attack cleanly from frame 0")
	await until_frames(func() -> bool: return view.frame >= 1, 60)
	paused = true
	var frozen_frame := view.frame
	var frozen_progress := view.frame_progress
	await frames(12)
	var frozen := view.frame == frozen_frame and near(view.frame_progress, frozen_progress) and view.animation == attack
	paused = false
	check(frozen and frozen_frame >= 1, "a paused tree freezes the attack frames")
	var rests_before := view.rests
	var settled: bool = await until_frames(func() -> bool: return view.is_resting(), 180)
	check(settled and view.animation == view.look.idle_animation and view.frame == 0 and view.rests == rests_before + 1,
		"the attack returns to the idle resting frame")
	Fixture.fire(arena, Vector3.RIGHT)
	var playing := view.is_playing()
	hero.set("combat_enabled", false)
	check(playing and view.is_resting(), "disarming (pause / modal / result / travel flow) rests the art at once")
	hero.set("combat_enabled", true)
	hero.set("shot_cooldown", 0.0)
	Fixture.fire(arena, Vector3.RIGHT)
	var travel_playing := view.is_playing()
	hero.call("cancel_transient_actions")
	check(travel_playing and view.is_resting(), "area travel (cancel_transient_actions) rests the art")
	var follow_before := view.attacks_started
	var blasts_before := int(hero.get("double_blast_count"))
	hero.set("pending_volley", AttackPayload.from_stats(hero.call("get_stats")).make_follow_up(0.6))
	hero.set("pending_volley_direction", Vector3.RIGHT)
	hero.set("pending_volley_remaining", 0.0)
	await physics(2)
	check(int(hero.get("double_blast_count")) == blasts_before + 1 and view.attacks_started == follow_before and view.is_resting(),
		"a Double Blast follow-up volley is not a trigger: no attack animation")


# ----------------------------------------------------------------- scythe --

func _test_scythe() -> void:
	begin("scythe")
	var arena: Node = await arena_for(REAPER)
	var hero: Node3D = arena.get("player")
	var view := view_of(hero)
	var never_mirrored := true
	for index in range(8):
		Fixture.pin_aim(gi, arena, Vector3.RIGHT.rotated(Vector3.UP, TAU * float(index) / 8.0))
		await physics(2)
		view.sync_pose()
		never_mirrored = never_mirrored and not view.flip_v and view.offset == view.look.sprite_offset(false)
	check(never_mirrored, "the scythe never mirrors (8 aim directions, left of the screen included); only guns mirror")
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	await physics(2)
	var before := view.attacks_started
	Fixture.fire(arena, Vector3.RIGHT)
	view.sync_pose()
	var art := view.global_basis.x.normalized()
	check(view.attacks_started == before + 1 and view.animation == view.look.attack_animation
		and art_follows_swing(hero, view, 1.0) and near(rad_to_deg(Vector3(art.x, 0.0, art.z).angle_to(Vector3.RIGHT)), 60.0, 0.5),
		"a swing plays the scythe attack and the art starts at +arc/2 (60 deg) with the real swing node")
	await frames(4)
	check(art_follows_swing(hero, view, 1.0), "mid-swing the art still follows the swing node exactly (one transform)")
	var upgraded := bool(hero.call("apply_upgrade", &"wide_sweep")) and bool(hero.call("apply_upgrade", &"whirlwind"))
	var every := int((hero.call("get_stats") as WeaponStats).whirlwind_every)
	await until_frames(func() -> bool: return swing_settled(hero), 60)
	hero.set("swing_counter", every - 1)
	var whirls := int(hero.get("whirlwind_count"))
	Fixture.fire(arena, Vector3.RIGHT)
	var quadrants := {}
	var following := true
	for sample in range(24):
		following = following and art_follows_swing(hero, view, 1.0) and not view.flip_v
		var axis := view.global_basis.x
		quadrants[int(floor(fposmod(atan2(-axis.z, axis.x), TAU) / (PI * 0.5)))] = true
		await process_frame
	check(upgraded and every > 0 and int(hero.get("whirlwind_count")) == whirls + 1 and following and quadrants.size() >= 3,
		"a Whirlwind spins the art with the swing node (%d quadrants) and never mirrors it" % quadrants.size())
	await frames(20)
	var harvest := bool(hero.call("apply_upgrade", &"harvest_swing"))
	hero.set("harvest_ready", true)
	var empowered := int(hero.get("harvest_swings_empowered"))
	var attacks := view.attacks_started
	Fixture.fire(arena, Vector3.RIGHT)
	check(harvest and int(hero.get("harvest_swings_empowered")) == empowered + 1 and view.attacks_started == attacks + 1
		and view.frame == 0 and art_follows_swing(hero, view, 1.0),
		"a Harvest swing animates once and the art follows its real swing")
	Fixture.unpin_aim(gi)


# ------------------------------------------------------------------ titan --

func _titan_ok(arena: Node, hero: Node3D, scale_value: float) -> bool:
	var view := view_of(hero)
	var weapon_node := hero.get("weapon_mesh") as Node3D
	var head := weapon_node.get_node(^"Scythe/Head") as Node3D
	var blade := Fixture.fx_of(arena).call("blade_node") as MeshInstance3D
	return near(weapon_node.scale.x, scale_value, 0.0001) and art_follows_swing(hero, view, scale_value) \
		and view.is_visible_in_tree() and blade != null and blade.get_parent() == head and blade.is_visible_in_tree() \
		and crescents(hero) == 1 and legacy_hidden(weapon_node)


func _restored_ok(arena: Node, hero: Node3D) -> bool:
	var view := view_of(hero)
	var weapon_node := hero.get("weapon_mesh") as Node3D
	return near(weapon_node.scale.x, 1.0) and art_follows_swing(hero, view, 1.0) and view.is_visible_in_tree() \
		and Fixture.fx_of(arena).call("blade_node") == null and crescents(hero) == 0 and legacy_hidden(weapon_node) \
		and not bool(hero.call("has_ultimate_weapon_overlay")) \
		and near(head_distance(hero), look_of(REAPER).head_reach(), 0.01)


func _test_titan() -> void:
	begin("titan")
	var arena: Node = await arena_for(REAPER, Catalog.TITAN_SCYTHE, 5151)
	var hero: Node3D = arena.get("player")
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	await physics(2)
	var activated: bool = await Fixture.activate(self, arena)
	check(activated and _titan_ok(arena, hero, 2.5),
		"Titan: the scythe art is scaled x2.5 ONCE, the crescent is VISIBLE on Scythe/Head, one crescent, no code-built blade")
	check(near(head_distance(hero), look_of(REAPER).head_reach() * 2.5, 0.01),
		"Titan: the crescent's head sits on the drawn blade root of the scaled art (%.2f m)" % head_distance(hero))
	await physics(2)
	Fixture.fire(arena, Vector3.RIGHT)
	check(_titan_ok(arena, hero, 2.5) and not near((hero.get("weapon_mesh") as Node3D).rotation.y, 0.0),
		"Titan swing: the scaled art follows the real (enlarged) swing")
	var effect := Fixture.effect_of(arena)
	effect.set("remaining", 0.02)
	await physics(3)
	await frames(2)
	check(not bool(Fixture.controller_of(arena).call("is_busy")) and _restored_ok(arena, hero),
		"Titan end: scale 1, the crescent removed, the code-built blade stays hidden (no second blade), head back")
	var again: bool = await Fixture.activate(self, arena)
	var attached := again and _titan_ok(arena, hero, 2.5)
	Fixture.controller_of(arena).call("cancel_for_travel")
	await frames(2)
	check(attached and _restored_ok(arena, hero), "a travel cancel restores the same way")
	Fixture.unpin_aim(gi)


# ------------------------------------------------------------------ cover --

func _test_cover() -> void:
	begin("cover")
	# LEGACY ART: the baked sprite is no longer the default
	# (uses_scene_sprite = false). Scoped opt-in BEFORE the Player's _ready,
	# restored at the end of this section.
	use_property(definition(GUNSLINGER).appearance, &"visual_scene", null)
	use_property(definition(GUNSLINGER), &"uses_scene_sprite", true)
	var arena: Node = await arena_for(GUNSLINGER)
	var hero: Node3D = arena.get("player")
	var view := view_of(hero)
	var look := look_of(GUNSLINGER)
	var camera := arena.get("camera") as Camera3D
	var body := hero.get("body_sprite") as AnimatedSprite3D
	check(body != null and body == hero.get_node("AnimatedSprite3D") and body.visible and near(body.pixel_size, 0.035)
		and hero.get("visual_binding") == null and view != null and view.body == body,
		"opt-in: the baked body sprite is shown (0.035 m per texel) and drives the pistol's hand cover")
	var sheet_digest := FileAccess.get_sha256(SHEET)
	var body_before := frames_snapshot(body.sprite_frames)
	var axes := camera.global_basis.orthonormalized()
	for animation_name: StringName in [&"walk_right", &"walk_left"]:
		for index in range(4):
			body.animation = animation_name
			body.frame = index
			view.sync_pose()
			var texture := body.sprite_frames.get_frame_texture(animation_name, index) as AtlasTexture
			var texel: Variant = look.hand_cover_cells.get(Vector2i(texture.region.position))
			var expected := Vector3.INF
			if texel is Vector2:
				var size := texture.get_size()
				expected = body.global_position + (axes.x * ((texel as Vector2).x - size.x * 0.5)
					+ axes.y * (size.y * 0.5 - (texel as Vector2).y)) * body.pixel_size
			var error := camera.unproject_position(view.global_position).distance_to(camera.unproject_position(expected)) \
				if expected.is_finite() else INF
			check(view.covered and error < 1.0, "%s frame %d: the grip covers the drawn hand (%.2f px)" % [animation_name, index, error])
	var at_hands := true
	for animation_name: StringName in [&"walk_up", &"walk_down"]:
		for index in range(4):
			body.animation = animation_name
			body.frame = index
			view.sync_pose()
			at_hands = at_hands and not view.covered and camera.unproject_position(view.global_position).distance_to(
				camera.unproject_position((hero.get("weapon_mesh") as Node3D).global_position)) < 0.75
	check(at_hands, "cells without a baked pistol keep the grip on the weapon pivot")
	check(body.visible and body.is_visible_in_tree() and frames_snapshot(body.sprite_frames) == body_before
		and FileAccess.get_sha256(SHEET) == sheet_digest and not (hero.get("body_mesh") as Node3D).visible,
		"the Gunslinger body sprite, its frames and its sheet are unchanged and shown")
	var image := Image.load_from_file(SHEET)
	var plausible := image != null and not image.is_empty() and Vector2i(image.get_size()) == look.hand_cover_sheet_size
	if plausible:
		for key: Vector2i in look.hand_cover_cells:
			var texel: Vector2 = look.hand_cover_cells[key]
			plausible = plausible and texel.x >= 0.0 and texel.y >= 0.0 and texel.x < 64.0 and texel.y < 64.0 \
				and _near_opaque(image, key + Vector2i(texel), key, 3)
			_report_baked(image, key, texel)
	check(plausible, "every authored hand texel lies inside its cell, on (or within 3 texels of) the drawn body")
	await physics(2)
	var before := view.attacks_started
	Fixture.fire(arena, Vector3.RIGHT)
	check(view.attacks_started == before + 1 and view.animation == look.attack_animation and view.is_playing(),
		"a Gunslinger trigger plays the pistol attack")
	restore_all()
	check(not definition(GUNSLINGER).uses_scene_sprite, "the scoped sprite opt-in is restored (default: no scene sprite)")


func _near_opaque(image: Image, point: Vector2i, cell: Vector2i, radius: int) -> bool:
	for y in range(point.y - radius, point.y + radius + 1):
		for x in range(point.x - radius, point.x + radius + 1):
			if x < cell.x or y < cell.y or x >= cell.x + 64 or y >= cell.y + 64:
				continue
			if image.get_pixel(x, y).a >= 0.5:
				return true
	return false


func _report_baked(image: Image, cell: Vector2i, texel: Vector2) -> void:
	# info only: the box of low-saturation metal-grey pixels (a likely baked
	# pistol) within 12 texels of the authored hand, for visual calibration.
	var low := Vector2i(999, 999)
	var high := Vector2i(-1, -1)
	var count := 0
	var hand := cell + Vector2i(texel)
	for y in range(maxi(cell.y, hand.y - 12), mini(cell.y + 64, hand.y + 13)):
		for x in range(maxi(cell.x, hand.x - 12), mini(cell.x + 64, hand.x + 13)):
			var color := image.get_pixel(x, y)
			if color.a >= 0.5 and color.s < 0.2 and color.v > 0.15 and color.v < 0.8:
				count += 1
				low = Vector2i(mini(low.x, x - cell.x), mini(low.y, y - cell.y))
				high = Vector2i(maxi(high.x, x - cell.x), maxi(high.y, y - cell.y))
	print("info: cell %s hand %s grey pixels %d box %s..%s" % [str(cell), str(texel), count, str(low), str(high)])


# -------------------------------------------------------------- overrides --

func _test_overrides() -> void:
	begin("overrides")
	var model := load(MODEL_SCENE) as PackedScene
	var both := ActorAppearance.new()
	both.weapon_scene = model
	both.weapon_look = look_of(REAPER)
	use_look(definition(REAPER), both)
	var arena: Node = await arena_for(REAPER)
	var hero: Node3D = arena.get("player")
	var weapon_node := hero.get("weapon_mesh") as Node3D
	var scene_weapon := hero.get("weapon_appearance") as Node3D
	check(scene_weapon != null and scene_weapon.is_visible_in_tree() and view_of(hero) == null and legacy_hidden(weapon_node)
		and (weapon_node.get_node(^"Scythe/Head") as Node3D).is_visible_in_tree() and hero.get("weapon_look") == look_of(REAPER),
		"an explicit weapon_scene wins over the weapon look (the look stays the accent source)")
	restore_all()
	var sprite_scene := ActorAppearance.new()
	sprite_scene.sprite_frames = load(BODY_FRAMES) as SpriteFrames
	sprite_scene.weapon_scene = model
	use_look(definition(GUNSLINGER), sprite_scene)
	# LEGACY RULE fixture: explicit, scoped (restored by restore_all below).
	use_property(definition(GUNSLINGER), &"hide_weapon_with_sprite", true)
	arena = await arena_for(GUNSLINGER)
	hero = arena.get("player")
	weapon_node = hero.get("weapon_mesh") as Node3D
	scene_weapon = hero.get("weapon_appearance") as Node3D
	var body := hero.get("body_sprite") as AnimatedSprite3D
	check(definition(GUNSLINGER).hide_weapon_with_sprite and body != null and body.visible and weapon_node.visible
		and scene_weapon != null and scene_weapon.is_visible_in_tree() and legacy_hidden(weapon_node),
		"an explicit weapon scene is SEEN with a body sprite (hide_weapon_with_sprite hides only the code-built box)")
	var sprite_only := ActorAppearance.new()
	sprite_only.sprite_frames = load(BODY_FRAMES) as SpriteFrames
	use_look(definition(GUNSLINGER), sprite_only)
	arena = await arena_for(GUNSLINGER)
	hero = arena.get("player")
	check(hero.get("body_sprite") != null and not (hero.get("weapon_mesh") as Node3D).visible and view_of(hero) == null
		and hero.get("weapon_appearance") == null, "without a replacement the legacy rule still hides the code-built weapon")
	restore_all()
	# New default: hide_weapon_with_sprite = false keeps the code-built weapon
	# next to sprite art even without a replacement.
	var rig_sprite_only := ActorAppearance.new()
	rig_sprite_only.sprite_frames = load(BODY_FRAMES) as SpriteFrames
	use_look(definition(SCATTERGUNNER), rig_sprite_only)
	arena = await arena_for(SCATTERGUNNER)
	hero = arena.get("player")
	weapon_node = hero.get("weapon_mesh") as Node3D
	check(not definition(SCATTERGUNNER).hide_weapon_with_sprite and hero.get("body_sprite") != null and weapon_node.visible
		and view_of(hero) == null and (weapon_node.get_node(^"Box") as Node3D).is_visible_in_tree(),
		"hide_weapon_with_sprite = false (Scattergunner default) keeps the code-built weapon visible next to sprite art")
	restore_all()
	var hidden := ActorAppearance.new()
	hidden.weapon_look = look_of(SCATTERGUNNER)
	hidden.hide_weapon = true
	use_look(definition(SCATTERGUNNER), hidden)
	arena = await arena_for(SCATTERGUNNER)
	hero = arena.get("player")
	check(not (hero.get("weapon_mesh") as Node3D).visible and view_of(hero) != null and not view_of(hero).is_visible_in_tree(),
		"appearance.hide_weapon hides a weapon look too")
	restore_all()
	arena = await arena_for(SCATTERGUNNER)
	hero = arena.get("player")
	weapon_node = hero.get("weapon_mesh") as Node3D
	var shipped_view := view_of(hero)
	hero.call("set_weapon_look_override", WeaponLook.new())
	var box := weapon_node.get_node(^"Box") as Node3D
	var problems := "\n".join(hero.get("appearance_problems") as PackedStringArray)
	check(view_of(hero) == null and box.is_visible_in_tree() and weapon_node.visible and problems.contains("weapon look")
		and (not is_instance_valid(shipped_view) or (shipped_view.is_queued_for_deletion() and shipped_view.get_parent() == null)),
		"an invalid look override falls back to the code-built weapon and reports why")
	hero.call("set_weapon_look_override", null)
	await frames(2)
	check(view_of(hero) != null and view_of(hero).is_visible_in_tree() and not box.is_visible_in_tree()
		and hero.get("weapon_look") == look_of(SCATTERGUNNER) and not is_instance_valid(shipped_view),
		"clearing the override shows the shipped look again (the old view freed)")


# ---------------------------------------------------------------- accents --

func _test_accents() -> void:
	begin("accents")
	var seed_value := 7300
	for id: StringName in ULTIMATES:
		seed_value += 1
		var character := Fixture.character_index(id)
		var arena: Node = await arena_for(character, id, seed_value)
		var hero: Node3D = arena.get("player")
		Fixture.pin_aim(gi, arena, Vector3.RIGHT)
		await physics(2)
		var fx: Node = Fixture.fx_of(arena)
		var view_node := fx.call("view_node") as MultiMeshInstance3D
		var shipped_ok: bool = await Fixture.activate(self, arena)
		await physics(2)
		var plain_blade := fx.call("blade_node") as MeshInstance3D
		check(shipped_ok and fx.get("accent") == Color.WHITE and int(fx.get("accent_sets")) >= 1 and view_node.material_override == null
			and (plain_blade == null or plain_blade.material_override == null),
			"%s: the shipped look keeps the default palette (no material override)" % id)
		Fixture.controller_of(arena).call("cancel_for_travel")
		await physics(2)
		var qa := look_of(character).duplicate() as WeaponLook
		qa.ultimate_accent = Color(0.5, 0.5, 0.5)
		qa.ultimate_accents = {id: ACCENTS[id]}
		hero.call("set_weapon_look_override", qa)
		var tinted_ok: bool = await Fixture.activate(self, arena)
		if id in [&"crossfire", &"dragon_breath", &"titan_scythe"]:
			Fixture.fire(arena, Vector3.RIGHT)
		await physics(4)
		fx.call("refresh")
		var material := view_node.material_override as ShaderMaterial
		var blade := fx.call("blade_node") as MeshInstance3D
		var tinted := material != null and same_color(material.get_shader_parameter(&"accent"), ACCENTS[id])
		tinted = tinted and material.get_shader_parameter(&"atlas") == PixelArt.atlas_texture() and same_color(fx.get("accent"), ACCENTS[id])
		if id == &"titan_scythe":
			var crescent := blade.material_override as StandardMaterial3D if blade != null else null
			tinted = tinted and crescent != null and crescent != PixelArt.crescent_material() and same_color(crescent.albedo_color, ACCENTS[id])
			for echo: MeshInstance3D in fx.call("echo_nodes"):
				tinted = tinted and echo.material_override == crescent
		var shared_ok := PixelArt.upright_quad().material == PixelArt.upright_material() \
			and PixelArt.upright_material().get_shader_parameter(&"accent") == null \
			and PixelArt.crescent_material().albedo_color == Color.WHITE
		var drawn := bool(fx.call("has_content")) and (int(fx.get("drawn_instances")) > 0 or (blade != null and blade.is_visible_in_tree()))
		check(tinted_ok and tinted and shared_ok and drawn,
			"%s: the QA override tints this Ultimate's VISIBLE art (per-instance materials, shared ones untouched)" % id)
		if id == &"last_harvest":
			var copied := false
			for slot: Object in fx.get("_afterimages"):
				var weapon := slot.get("weapon") as Sprite3D
				copied = copied or (weapon != null and weapon.visible and weapon.texture != null
					and near(weapon.pixel_size, look_of(REAPER).pixel_size))
			check(int(fx.call("afterimage_count")) > 0 and copied,
				"Last Harvest afterimages keep the drawn scythe look (the code-built meshes are hidden)")
		Fixture.controller_of(arena).call("cancel_for_travel")
		await physics(1)
		check(not bool(Fixture.controller_of(arena).call("is_busy")) and not bool(fx.call("has_content")),
			"%s: a cancel clears the accented art (nothing outlives the window)" % id)
		Fixture.unpin_aim(gi)


# --------------------------------------------------------------- lifetime --

func _test_lifetime() -> void:
	begin("lifetime")
	var arena: Node = await arena_for(SCATTERGUNNER)
	var hero: Node3D = arena.get("player")
	var view := view_of(hero)
	Fixture.fire(arena, Vector3.RIGHT)
	var playing := view.is_playing()
	arena.call("finish_run", false)
	await frames(3)
	check(playing and view.is_resting() and not bool(hero.get("combat_enabled")), "the run's end rests the weapon art at once")
	paused = false
	var fresh: Node = await arena_for(SCATTERGUNNER)
	var fresh_view := view_of(fresh.get("player"))
	check(not is_instance_valid(view) and fresh_view != null and fresh_view.is_resting() and pre_draw_views() == 1,
		"a new arena frees the old view; exactly one pre-draw connection remains")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(not is_instance_valid(fresh_view) and pre_draw_views() == 0, "the title frees the view and its pre-draw connection")
