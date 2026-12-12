extends SceneTree

# ---------------------------------------------------------------------------
# META ECONOMY VISUAL: the rendered Coin / Skill Point readouts (Economy &
# Mastery Migration package) in the REAL scenes, EN / DE / PL at 1280x720 and
# the small 640x480 window:
#
#   select     CharacterSelect summary line and the Loadout dialog's wallet
#              column (real migrated profile: 57,400 Coins, per-character
#              points); no Mastery label, level, XP bar or carousel
#   result     the real Arena result screen after a real lost run: "Coins
#              earned" and "Skill Points earned" with the run receipt
#   progress   the real Progress screen wallet line
#
# Layout checks run headless too; PNG captures need a rendering device and go
# to `-- --out=<absolute folder>` (default tests/output/meta_economy/).
# Summary: "META ECONOMY VISUAL captures=N checks=N failures=M sections=3/3".
#
# Run: <godot_console.exe> --path . --audio-driver Dummy \
#          --script res://tests/visual/meta_economy_visual.gd -- --out=<absolute folder>
# All four persistence leases first; every profile is an in-memory store whose
# schema-1 fixture is migrated by the real codec (no manual profile hacks in
# product code); the real files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PROGRESS_SCENE := "res://scenes/ui/progression/progress_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl"]
# Headless-reachable minimums (a rendered run adds one size check per PNG).
const SECTION_MINIMUMS := {"select": 48, "result": 30, "progress": 18}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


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
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	begin_section("select")
	await _test_select()
	end_section()
	begin_section("result")
	await _test_result()
	end_section()
	begin_section("progress")
	await _test_progress()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("META ECONOMY VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size)
	root.size = size


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() \
		and root.get_visible_rect().grow(1.0).encloses(control.get_global_rect())


func capture(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_width() == root.size.x and image.get_height() == root.size.y,
		"%s: capture has the requested size" % name)
	image.save_png(Paths.output_file("meta_economy", name + ".png"))
	captures += 1


func migrated_lease() -> void:
	# A schema-1 veteran profile, migrated by the REAL codec on load:
	# Gunslinger 100 XP, Scattergunner 3000 XP, Reaper 54300 XP.
	gp.end_debug_lease()
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = JSON.stringify({"format": ProfileCodec.FORMAT,
		"schema_version": 1, "profile_id": "local", "owner": {"kind": "local", "account": ""}, "revision": 3,
		"grant_sequence": 0, "counters": {"mastery_xp.gunslinger": 100, "mastery_xp.scattergunner": 3000,
		"mastery_xp.desert_reaper": 54300}, "bests": {}, "sets": {}, "achievements": {}, "unlocks": {}})
	gp.begin_debug_lease({"store": store})


func no_mastery_text(node: Node, label: String) -> void:
	# No visible Label/Button anywhere in `node` still names Mastery levels/XP.
	var bad := ""
	for item: Node in node.find_children("*", "Label", true, false) + node.find_children("*", "Button", true, false):
		var text := String(item.get("text"))
		if (item as CanvasItem).is_visible_in_tree() and (text.contains("Mastery") or text.contains("Meisterschaft")
				or text.contains("mistrzostw")):
			bad = text
	check(bad.is_empty(), "%s: no Mastery wording is shown (%s)" % [label, bad])


# ----------------------------------------------------------------- select --

func _test_select() -> void:
	for size in SIZES:
		for locale: String in LOCALES:
			migrated_lease()
			set_window(size)
			gl.set_locale_now(locale)
			await frames()
			session.selected_character = 1
			session.set_ultimate(1, &"")
			paused = false
			change_scene_to_file(SELECT_SCENE)
			await frames(8)
			var select: Control = current_scene
			var name := "select-%s-%dx%d" % [locale, size.x, size.y]
			var summary := String(select.wallet_label.text)
			# Historical fixture repair (not a Coin contract change): since package 3a the
			# select summary appends a second row listing equipped passives. This fixture
			# equips none, so the exact expected text is the wallet/points row, a newline,
			# and the translated "none equipped" row. Built independently of the product's
			# passive_summary() so the check still catches regressions in either row.
			var expected_summary := LocText.tr_format("{ultimate} · Coins: {coins} · Skill Points: {points}",
				{"ultimate": LocText.translate("No Ultimate"), "coins": 57400, "points": 271}) \
				+ "\n" + LocText.translate("Passives: none equipped")
			check(summary == expected_summary,
				"%s: the summary shows the global wallet and the Reaper's points (%s)" % [name, summary])
			check(inside(select.wallet_label) and inside(select.play_button), "%s: summary and Play visible" % name)
			no_mastery_text(select, name)
			await capture(name)
			select.call("_open_loadout")
			await frames(6)
			var dialog: Control = select.loadout_modal
			check(String(dialog.coins_label.text) == LocText.tr_format("Coins: {coins}", {"coins": 57400}),
				"%s: the dialog shows 57400 Coins" % name)
			check(String(dialog.points_label.text).contains("271") and not String(dialog.points_label.text).contains("{"),
				"%s: the dialog shows 271 Skill Points" % name)
			check(inside(dialog.coins_label) and inside(dialog.points_label) and inside(dialog.wallet_label)
				and inside(dialog.done_button), "%s: the wallet column and Done fit the window" % name)
			no_mastery_text(dialog, name + " dialog")
			check(dialog.find_children("*", "ProgressBar", true, false).is_empty(), "%s: no fake XP bar" % name)
			await capture(name + "-loadout")
			select.call("_close_loadout")
			await frames(2)


# ----------------------------------------------------------------- result --

func _test_result() -> void:
	for size in SIZES:
		for locale: String in LOCALES:
			migrated_lease()
			set_window(size)
			gl.set_locale_now(locale)
			await frames()
			session.selected_character = 0
			session.selected_mode = 0
			session.set_ultimate(0, &"")
			paused = false
			var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
			change_scene_to_node(arena)
			await frames(5)
			arena.director.spawning_enabled = false
			arena.run_state.immunity_remaining = 1.0e6
			arena.combat.clear_transient_actors(null)
			for index in range(7):
				var victim: Node3D = arena.director.spawn_definition(load(WALKER), {"xp_reward": 0},
					arena.player.global_position + Vector3(6.0, 0.0, float(index)))
				if victim != null:
					victim.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
			await frames(3)
			arena.finish_run(false, &"hit")
			await frames(8)
			var name := "result-%s-%dx%d" % [locale, size.x, size.y]
			var summary: Label = arena.game_over.summary
			var text := String(summary.text)
			# CHANGED CONTRACT (Coin Rewards): the seven kills pay no automatic
			# Coins (their drops, if any, lie uncollected 6 m away), so the
			# readout is +0 on the migrated 57,400 (formerly +7 / 57,407).
			check(text.contains(LocText.tr_format("Coins earned: +{coins} (total {total})", {"coins": 0, "total": 57400})),
				"%s: the result shows +0 Coins and the unchanged total (%s)" % [name, text.replace("\n", " | ")])
			check(text.contains(LocText.tr_format("{character} Skill Points earned: +{points} (total {total})",
				{"character": LocText.translate(String(arena.player.character.display_name)), "points": 0, "total": 0})),
				"%s: the result shows the Gunslinger's Skill Points" % name)
			check(inside(summary) and inside(arena.game_over.restart_button) and inside(arena.game_over.title_button),
				"%s: the readout and the buttons fit the window" % name)
			no_mastery_text(arena.game_over, name)
			check(int(gp.get_wallet_view(&"gunslinger").coins) == 57400, "%s: the wallet matches the readout" % name)
			await capture(name)
			arena.toggle_pause()
			paused = false


# --------------------------------------------------------------- progress --

func _test_progress() -> void:
	for size in SIZES:
		for locale: String in LOCALES:
			migrated_lease()
			set_window(size)
			gl.set_locale_now(locale)
			paused = false
			change_scene_to_file(TITLE_SCENE)
			await frames(6)
			var screen: Control = (load(PROGRESS_SCENE) as PackedScene).instantiate()
			current_scene.add_child(screen)
			await frames(2)
			screen.call("present")
			await frames(6)
			var name := "progress-%s-%dx%d" % [locale, size.x, size.y]
			var wallet: Label = screen.wallet_label
			var text := String(wallet.text) if wallet != null else ""
			check(text.begins_with(LocText.tr_format("Coins: {coins}", {"coins": 57400})) and text.contains("271")
				and text.contains("15"), "%s: the wallet line lists Coins and every character's points (%s)" % [name, text])
			check(inside(wallet), "%s: the wallet line is visible" % name)
			no_mastery_text(screen, name)
			await capture(name)
			screen.call("close")
			await frames(2)
			screen.queue_free()
			await frames(2)
