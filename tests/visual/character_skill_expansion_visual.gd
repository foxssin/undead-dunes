extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER SKILL EXPANSION VISUAL: rendered fixtures of the six new skills
# over REAL arenas (fixed seeds, all four persistence leases). Every scene
# also runs its assertions headless; PNG captures are only written with a
# rendering device.
#
#   cards   the real level-up modal with the new cards, per character at a
#           LOW rank (all NEW) and a HIGH rank (owned rank 2 -> the rank 3
#           deltas), in English, German, Polish and the pseudo locale (en_XA)
#           at 640x480 and 1280x720, with keyboard and PlayStation prompts,
#           plus Xbox at 1280x720 (English):
#             <character>-<low|high>-<locale>-<W>x<H>-<keyboard|playstation>
#             <character>-<low|high>-en-1280x720-xbox
#   hud     the run HUD ability lines of the new skills (Steady Hand READY and
#           Powder Marks, a running Backpedal burst, Harvest Swing READY) in
#           the four locales at both sizes: hud-<character>-<locale>-<W>x<H>
#   effects readable placeholder combat effects (no final art) at 1280x720:
#           effects-marks (rings over marked enemies), effects-blast (the
#           explosion ring at its real radius), effects-shards (ground
#           slivers), effects-trail (the Blood Path strip)
#
# Checks per card capture: the panel and footer on screen, the expected
# number of visible cards, every card line inside its card at full wrapped
# height, readable text size, square EMPTY artwork frames, exactly one
# selected card, live prompt glyphs, no placeholder or bracketed button text,
# and that the captures never rerolled, re-armed or applied anything. HUD:
# the ability label is visible inside the canvas and resolved. Effects: the
# visuals the MODEL OWNS (visual_nodes / mark_visuals / blast_visuals) are
# exactly the effect-root children carrying that kind's ownership metadata,
# as many as live entries, uniquely named, visible, on the shared mesh, with
# a real footprint and on screen; rings sit above their own enemy, slivers on
# their own shard, strips along their own segment at its real length. Node
# names alone are never trusted (Godot renames duplicate siblings).
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/character_skill_expansion_visual.gd [-- --out=<folder>]
# Prints "CAPTURE <name>" per capture and
# "CHARACTER SKILL EXPANSION VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ShrapnelField := preload("res://scripts/combat/shrapnel_field.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const OUTPUT := "character_skill_expansion_visual"
const SIZES := [Vector2i(640, 480), Vector2i(1280, 720)]
const LOCALES := ["en", "de", "pl", "en_XA"]
const PAD := 4
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const CARD_SCENES := [
	{"prefix": "gunslinger-low", "character": GUNSLINGER, "owned": [], "offer": [&"steady_hand", &"powder_mark", &"split_shot"]},
	{"prefix": "gunslinger-high", "character": GUNSLINGER, "owned": [[&"steady_hand", 2], [&"powder_mark", 2]],
		"offer": [&"steady_hand", &"powder_mark", &"quickdraw"]},
	{"prefix": "shotgun-low", "character": SCATTERGUNNER, "owned": [], "offer": [&"backpedal", &"shrapnel_charge", &"extra_pellets"]},
	{"prefix": "shotgun-high", "character": SCATTERGUNNER, "owned": [[&"backpedal", 2], [&"shrapnel_charge", 2]],
		"offer": [&"backpedal", &"shrapnel_charge", &"fast_pump"]},
	{"prefix": "reaper-low", "character": REAPER, "owned": [[&"sharpened_edge", 1], [&"bleeding_edge", 1]],
		"offer": [&"blood_path", &"harvest_swing", &"sand_step"]},
	{"prefix": "reaper-high", "character": REAPER, "owned": [[&"sharpened_edge", 1], [&"bleeding_edge", 1], [&"blood_path", 2],
		[&"harvest_swing", 2]], "offer": [&"blood_path", &"harvest_swing", &"sand_step"]},
]

var checks := 0
var failures := 0
var captures := 0
var session: Node
var gi: Node
var gl: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	check(bool(gl.enable_pseudo_locale()), "the developer pseudo locale is available")
	gl.set_locale_now("en")
	for scene: Dictionary in CARD_SCENES:
		await _card_scene(scene)
	for character in [GUNSLINGER, SCATTERGUNNER, REAPER]:
		await _hud_scene(int(character))
	await _effects_scene()
	set_window(Vector2i(1280, 720))
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	gl.disable_pseudo_locale()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("CHARACTER SKILL EXPANSION VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func capture(file_name: String) -> void:
	await frames(4)
	print("CAPTURE ", file_name)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func new_arena(character: int) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4646)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 9999.0
	arena.combat.clear_transient_actors(null)
	root.gui_release_focus()
	return arena


func leave() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func spawn(arena: Node, offset: Vector3, health_multiplier: float = 20.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func visible_cards(menu: Control) -> Array:
	var result: Array = []
	for card: Variant in menu.choices:
		if card is ChoiceCard and (card as ChoiceCard).visible:
			result.append(card)
	return result


func assert_cards(menu: Control, label: String, expected_cards: int) -> void:
	var layout: ChoiceModalLayout = menu.layout
	var canvas := Rect2(Vector2.ZERO, menu.get_viewport_rect().size).grow(1.0)
	check(canvas.encloses(menu.get_panel().get_global_rect()) and canvas.encloses(layout.footer.get_global_rect()),
		"%s: panel and prompt footer on screen" % label)
	var cards := visible_cards(menu)
	check(cards.size() == expected_cards, "%s: %d cards visible (%d)" % [label, expected_cards, cards.size()])
	var shrink := float(root.size.y) / maxf(menu.get_viewport_rect().size.y, 1.0)
	var lines_ok := true
	var readable := true
	var frames_ok := true
	var clean := true
	var selected := 0
	for card: ChoiceCard in cards:
		if card.is_selected_card():
			selected += 1
		var card_rect := card.get_global_rect().grow(1.0)
		for text_control: Label in card.get_text_controls():
			var rect := text_control.get_global_rect()
			if text_control.text.is_empty() or not card_rect.encloses(rect) \
					or rect.size.y + 1.0 < text_control.get_combined_minimum_size().y:
				lines_ok = false
				print("  %s clipped: %s" % [label, text_control.text])
			if float(text_control.get_theme_font_size("font_size")) * shrink < 9.5:
				readable = false
		var text := card.get_display_text()
		if text.contains("{") or text.contains("}") or text.contains("[Cross]") or text.contains("[A]") or text.contains("[Enter]"):
			clean = false
			print("  %s text: %s" % [label, text])
		var frame := card.art_frame.get_global_rect()
		if frame.size.x < 20.0 or not is_equal_approx(frame.size.x, frame.size.y) or card.get_artwork() != null:
			frames_ok = false
	check(lines_ok, "%s: every card line is inside its card at full wrapped height" % label)
	check(readable, "%s: card text >= 9.5 physical px" % label)
	check(clean, "%s: no placeholder or bracketed button text" % label)
	check(frames_ok, "%s: square artwork frames stay EMPTY (no new art)" % label)
	check(selected == 1, "%s: exactly one selected card (%d)" % [label, selected])
	var glyphs: Array = layout.prompt_bar.get_glyphs()
	glyphs.append_array(layout.confirm_bar.get_glyphs())
	var glyphs_ok := glyphs.size() >= 2
	for glyph: PromptGlyph in glyphs:
		if glyph.prompt.is_empty() or not glyph.is_visible_in_tree():
			glyphs_ok = false
	check(glyphs_ok, "%s: live navigate/confirm glyphs drawn" % label)


# ------------------------------------------------------------------- cards --

func _card_scene(scene: Dictionary) -> void:
	var prefix := String(scene["prefix"])
	var arena: Node = await new_arena(int(scene["character"]))
	for entry: Array in scene["owned"]:
		for rank in range(int(entry[1])):
			check(bool(arena.player.apply_upgrade(StringName(entry[0]))), "%s: fixture rank %s" % [prefix, entry[0]])
	var offer: Array[StringName] = []
	for id: StringName in scene["offer"]:
		offer.append(id)
	var upgrades: UpgradeState = arena.player.upgrades
	for id in offer:
		check(upgrades.is_eligible(id), "%s: %s is a valid card for this build" % [prefix, id])
	arena.level_ups.current_offer = offer.duplicate()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	var menu: Control = arena.upgrade_menu
	check(int(arena.flow_state) == 2 and menu.visible and menu.offer_ids == offer, "%s: the real modal shows the offer" % prefix)
	var ranks: Dictionary = upgrades.ranks.duplicate()
	var rng_state: int = arena.level_ups.rng.state
	var presents: int = menu.present_count
	gi._on_keyboard_mouse_activity()
	for size: Vector2i in SIZES:
		set_window(size)
		for family: StringName in [&"keyboard", &"playstation"]:
			if family == &"keyboard":
				gi.set_prompt_family(&"auto")
				gi._on_keyboard_mouse_activity()
			else:
				gi._on_pad_activity(PAD)
				gi.set_prompt_family(family)
			for locale: String in LOCALES:
				gl.set_locale_now(locale)
				menu.choices[0].grab_focus()
				await frames(4)
				var label := "%s-%s-%dx%d-%s" % [prefix, locale, size.x, size.y, family]
				assert_cards(menu, label, offer.size())
				if family == &"playstation":
					var confirm: PromptGlyph = menu.layout.confirm_bar.get_glyphs()[0]
					check(confirm.get_symbol() == "cross", "%s: the Cross glyph confirms" % label)
				await capture(label)
	set_window(Vector2i(1280, 720))
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"xbox")
	gl.set_locale_now("en")
	menu.choices[1].grab_focus()
	await frames(4)
	assert_cards(menu, "%s-en-1280x720-xbox" % prefix, offer.size())
	var xbox_confirm: PromptGlyph = menu.layout.confirm_bar.get_glyphs()[0]
	check(xbox_confirm.get_label_text() == "A", "%s: A confirms on Xbox" % prefix)
	await capture("%s-en-1280x720-xbox" % prefix)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	check(menu.offer_ids == offer and arena.level_ups.current_offer == offer and menu.present_count == presents
		and upgrades.ranks == ranks and arena.level_ups.rng.state == rng_state,
		"%s: captures never rerolled, re-presented or applied anything" % prefix)
	for index in range(offer.size()):
		var view: Dictionary = menu.get_card_view(index)
		print("info: %s card %d %s | %s" % [prefix, index, view.get("title", ""), UpgradePresentation.rows_text(view).replace("\n", " / ")])
	await leave()


# --------------------------------------------------------------------- hud --

func _hud_scene(character: int) -> void:
	var arena: Node = await new_arena(character)
	var player: Node = arena.player
	var expected := ""
	match character:
		GUNSLINGER:
			arena.player.apply_upgrade(&"steady_hand")
			arena.player.apply_upgrade(&"powder_mark")
			await physics(int(ceilf(1.1 * float(Engine.physics_ticks_per_second))))
			player.shot_requested.connect(_collect)
			_collected.clear()
			for index in range(3):
				player.shot_cooldown = 0.0
				player._perform_attack(Vector3.BACK)
			var marked := spawn(arena, Vector3(4.0, 0.0, 2.0))
			for payload: AttackPayload in _collected:
				arena.combat.on_projectile_contact(marked, payload)
			await physics(int(ceilf(1.1 * float(Engine.physics_ticks_per_second))))
			expected = "Steady Hand"
		SCATTERGUNNER:
			arena.player.apply_upgrade(&"backpedal")
			player.backpedal_remaining = 0.4
			player.backpedal_bonus = float(player.get_stats().backpedal_speed_bonus)
			expected = "Backpedal"
		REAPER:
			arena.player.apply_upgrade(&"harvest_swing")
			player.harvest_ready = true
			expected = "Harvest Swing"
	paused = true
	arena.refresh_hud()
	for size: Vector2i in SIZES:
		set_window(size)
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			arena.refresh_hud()
			await frames(4)
			var label := "hud-%s-%s-%dx%d" % [["gunslinger", "reaper", "shotgun"][character], locale, size.x, size.y]
			var ability: Label = arena.hud.ability_label
			var text := String(ability.text)
			var canvas := Rect2(Vector2.ZERO, ability.get_viewport_rect().size).grow(1.0)
			check(ability.is_visible_in_tree() and canvas.encloses(ability.get_global_rect()), "%s: ability lines inside the canvas" % label)
			check(not text.is_empty() and not text.contains("{"), "%s: resolved text (%s)" % [label, text.replace("\n", " | ")])
			if locale == "en":
				check(text.contains(expected), "%s: shows %s" % [label, expected])
			await capture(label)
	gl.set_locale_now("en")
	await leave()


var _collected: Array = []


func _collect(_origin: Vector3, _direction: Vector3, payload: AttackPayload, _critical: bool) -> void:
	_collected.append(payload)


# ----------------------------------------------------------------- effects --

func _on_screen(camera: Camera3D, point: Vector3) -> bool:
	if camera == null or camera.is_position_behind(point):
		return false
	var at := camera.unproject_position(point)
	return Rect2(Vector2.ZERO, root.get_visible_rect().size).has_point(at)


func _visual_problem(effects: Node, kind: StringName, owned: Array, mesh: Mesh, expected: int, camera: Camera3D) -> String:
	# "" when the effect root shows EXACTLY the model's owned visuals: as many
	# as expected, each a child of the effect root carrying the kind's
	# ownership metadata, uniquely named, visible, using the shared mesh, with
	# a real footprint, projecting on screen. Never by node name alone: Godot
	# renames duplicate siblings ("@Name@N").
	if owned.size() != expected:
		return "the model owns %d visuals, expected %d" % [owned.size(), expected]
	var tagged: Array[Node] = []
	for child in effects.get_children():
		if not child.is_queued_for_deletion() and StringName(child.get_meta(&"skill_effect", &"")) == kind:
			tagged.append(child)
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
		if not _on_screen(camera, visual.global_position):
			return "%s does not project on screen" % String(visual.name)
	return ""


func _effects_scene() -> void:
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	# Marks and a blast (Gunslinger).
	var gun: Node = await new_arena(GUNSLINGER)
	var camera: Camera3D = gun.camera
	gun.player.apply_upgrade(&"powder_mark")
	gun.player.apply_upgrade(&"powder_mark")
	var marks: PowderMarks = gun.combat.powder_marks
	gun.player.shot_requested.connect(_collect)
	_collected.clear()
	for index in range(3):
		gun.player.shot_cooldown = 0.0
		gun.player._perform_attack(Vector3.BACK)
	for bullet: Node in gun.bullets.get_children():
		bullet.queue_free()
	var targets: Array[Node3D] = []
	for offset: Vector3 in [Vector3(3.5, 0.0, -1.0), Vector3(4.5, 0.0, 0.6), Vector3(3.2, 0.0, 1.8)]:
		var enemy := spawn(gun, offset)
		targets.append(enemy)
		for payload: AttackPayload in _collected:
			gun.combat.on_projectile_contact(enemy, payload)
	await physics(2)
	paused = true
	var ring_problem := _visual_problem(gun.combat.effects, PowderMarks.MARK_KIND, marks.mark_visuals(),
		PowderMarks.shared_mark_mesh(), 3, camera)
	check(marks.mark_count() == 3 and ring_problem.is_empty(), "effects-marks: three readable mark rings owned by the registry (%s)" % ring_problem)
	var rings_over_targets := true
	for enemy: Node3D in targets:
		var ring := marks.mark_visual_of(enemy)
		if ring == null:
			rings_over_targets = false
			continue
		var ring_offset := ring.global_position - enemy.global_position
		if Vector2(ring_offset.x, ring_offset.z).length() > 0.05 or ring_offset.y < 1.5:
			rings_over_targets = false
	check(rings_over_targets, "effects-marks: every ring floats right above ITS marked enemy")
	await capture("effects-marks")
	paused = false
	# A marked enemy dies by direct weapon damage: its explosion ring shows.
	targets[1].call("take_attributed_hit", 1000.0, DamageSource.PROJECTILE)
	var done := marks.explosions_done
	for index in range(6):
		await physics_frame
		if marks.explosions_done > done:
			break
	paused = true
	var blast_problem := _visual_problem(gun.combat.effects, PowderMarks.BLAST_KIND, marks.blast_visuals(),
		PowderMarks.shared_blast_mesh(), 1, camera)
	check(marks.explosions_done == done + 1 and blast_problem.is_empty(), "effects-blast: one explosion ring (%s)" % blast_problem)
	await capture("effects-blast")
	await leave()
	# Shards (Scattergunner).
	var shotgun: Node = await new_arena(SCATTERGUNNER)
	camera = shotgun.camera
	shotgun.player.apply_upgrade(&"shrapnel_charge")
	shotgun.player.apply_upgrade(&"shrapnel_charge")
	shotgun.player.apply_upgrade(&"shrapnel_charge")
	var field: ShrapnelField = shotgun.combat.shrapnel
	for angle in [0.0, 0.45, -0.45]:
		shotgun.player.shot_cooldown = 0.0
		shotgun.player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, float(angle)))
	# Past the pellets' 0.28 s range end, well inside the shards' 2.5 s.
	await physics(int(ceilf(0.4 * float(Engine.physics_ticks_per_second))))
	paused = true
	var sliver_problem := _visual_problem(shotgun.combat.effects, ShrapnelField.VISUAL_KIND, field.visual_nodes(),
		ShrapnelField.shared_shard_mesh(), field.live_count(), camera)
	check(field.live_count() > 0 and sliver_problem.is_empty(),
		"effects-shards: one readable sliver per live shard (%d; %s)" % [field.live_count(), sliver_problem])
	var shards_on_screen := true
	var slivers := field.visual_nodes()
	var spots := field.shard_positions()
	for index in range(spots.size()):
		if not _on_screen(camera, spots[index]) or index >= slivers.size() \
				or slivers[index].global_position.distance_to(spots[index]) > 0.1:
			shards_on_screen = false
	check(shards_on_screen, "effects-shards: every shard projects on screen with its sliver on it")
	print("info: effects-shards live=%d damages=%s" % [field.live_count(), str(field.shard_damages())])
	await capture("effects-shards")
	await leave()
	# Blood Path trail (Desert Reaper).
	var reaper: Node = await new_arena(REAPER)
	camera = reaper.camera
	for id: StringName in [&"sharpened_edge", &"bleeding_edge", &"blood_path"]:
		reaper.player.apply_upgrade(id)
	var bleeder := spawn(reaper, Vector3(2.0, 0.0, 0.0))
	bleeder.call("apply_bleed", 2.0, 2.0, 1)
	reaper.player.dash_cooldown_remaining = 0.0
	reaper.player.request_dash(Vector3.RIGHT)
	await physics(int(ceilf(0.25 * float(Engine.physics_ticks_per_second))))
	paused = true
	var trail: BloodTrail = reaper.combat.blood_trail
	var strip_problem := _visual_problem(reaper.combat.effects, BloodTrail.VISUAL_KIND, trail.visual_nodes(),
		BloodTrail.shared_segment_mesh(), trail.segment_count(), camera)
	check(trail.segment_count() > 0 and strip_problem.is_empty(),
		"effects-trail: one readable strip per live segment (%d; %s)" % [trail.segment_count(), strip_problem])
	# Each strip lies ALONG its segment at the real length (a near-zero
	# activation stub follows the dash heading, never a crosswise bar), and
	# both segment ends project on screen.
	var strips_along := true
	var strips := trail.visual_nodes()
	var pieces := trail.all_segments()
	for index in range(mini(strips.size(), pieces.size())):
		var a: Vector3 = pieces[index][0]
		var b: Vector3 = pieces[index][1]
		var flat := Vector3(b.x - a.x, 0.0, b.z - a.z)
		var along := strips[index].global_transform.basis.z
		if absf(along.length() - maxf(flat.length(), BloodTrail.MIN_VISUAL_LENGTH)) > 0.01:
			strips_along = false
		var heading := flat.normalized() if flat.length() >= BloodTrail.MIN_VISUAL_LENGTH else Vector3.RIGHT
		if absf(along.normalized().dot(heading)) < 0.999:
			strips_along = false
		if not _on_screen(camera, a) or not _on_screen(camera, b):
			strips_along = false
	check(strips_along and strips.size() == pieces.size(), "effects-trail: every strip lies along its segment and projects on screen")
	await capture("effects-trail")
	await leave()
