extends SceneTree

# ---------------------------------------------------------------------------
# Delete Savegame: ProfileStore erase transaction and GameProgress reset
# (docs/ARCHITECTURE.md "Delete savegame"). No gameplay scenes.
#
#   scope        reserved device names, unsafe / foreign / user://profiles/
#                other roots (even with a local owner object), platform
#                owners, simulated links and reparse points on every folder
#                and file of the chain, a REAL directory link when the system
#                allows creating one
#   memory       MemoryProfileStore: every named artifact goes, every other
#                key (other folders, settings) stays
#   disk         isolated fixture folders below res://tests/output/ with
#                sentinels (unrelated files, a sibling folder, a sub folder):
#                exactly the named artifacts are removed, nothing else
#   protected    FUTURE / FOREIGN content in each slot (primary, temp,
#                backup, quarantine, staged), a newer / foreign marker, a
#                protected file that appeared after loading, one swapped in
#                during staging (rollback), read-only files
#   failures     marker write, staging rename (rollback), rollback failure
#                (roll forward), purge and marker removal (pending, restart)
#   restart      interruption layouts read by a NEW store instance: never a
#                revived profile; a torn marker means nothing was deleted;
#                the next save completes a pending deletion first
#   authority    ONLY a strictly valid marker authorizes removal. Direct
#                finish_pending_erase() calls on a plain valid profile, an
#                orphan staged file (even random text), orphan + torn
#                marker, fractional / mistyped / extra-key markers and a
#                read-only staged file remove NOTHING. "Marker lost" (staged
#                files, no valid marker) is ERASE_AMBIGUOUS: read-only, fresh
#                view, every byte unchanged after load, finish, save, erase
#                and a service startup + flush; never revived, never purged
#   service      GameProgress under a lease with a fixture store: fresh
#                profile, queued save dropped, nothing written on flush/exit,
#                RunSession choices reset, refusals (run, pause, read-only,
#                protected), failure keeps progress, restart stays fresh
# The real player profile and the real settings files are never read for
# assertions and never written: existence and modification time of every
# real path are compared before and after.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/profile_erase_store.gd
# Prints "PROFILE ERASE STORE checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const FAULTY_STORE := "res://tests/fixtures/faulty_profile_store.gd"
const FIXTURE_ROOT := "res://tests/output/profile_erase_store"
const REAL_ROOT := "user://profiles/local"
const REAL_SETTINGS := ["user://input_settings.cfg", "user://audio_settings.cfg", "user://locale_settings.cfg"]
const SENTINEL_TEXT := "sentinel: must survive a savegame deletion"
const UNRELATED_NAMES := ["notes.txt", "profile.json.bak", "profile.unreadable.4.json", "erasing.other.json",
	"input_settings.cfg", "profile.erase.json.old"]
const MIN_CHECKS := 400

var checks := 0
var failures := 0
var local: ProfileOwner


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	local = ProfileOwner.local_owner()
	var real_before := _real_stamps()
	_remove_tree(ProjectSettings.globalize_path(FIXTURE_ROOT))
	_test_reserved_names()
	_test_scope_refusals()
	_test_memory_erase()
	_test_disk_erase_with_sentinels()
	_test_real_link()
	_test_protected_slots()
	_test_protected_markers()
	_test_protected_after_load()
	_test_swapped_during_staging()
	_test_read_only()
	_test_marker_write_failure()
	_test_staging_failure_rollback()
	_test_rollback_failure_rolls_forward()
	_test_purge_failure_pending()
	_test_marker_removal_failure()
	_test_interruption_layouts()
	_test_save_completes_pending()
	_test_marker_strictness()
	_test_direct_finish_negatives()
	_test_marker_lost_ambiguous()
	await _test_service()
	await _test_service_ambiguous_startup()
	check(_real_stamps() == real_before, "the real profile files and settings were neither created nor changed")
	check(checks >= MIN_CHECKS, "suite ran its minimum number of checks (%d)" % checks)
	_remove_tree(ProjectSettings.globalize_path(FIXTURE_ROOT))
	print("PROFILE ERASE STORE checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- helpers --

func _real_stamps() -> Dictionary:
	var stamps := {}
	var paths: Array = REAL_SETTINGS.duplicate()
	paths.append(REAL_ROOT.path_join(ProfileStore.ERASE_MARKER_FILE))
	for file_name in ProfileStore.erase_artifact_names():
		paths.append(REAL_ROOT.path_join(file_name))
		paths.append(REAL_ROOT.path_join(ProfileStore.ERASE_STAGED_PREFIX + file_name))
	for path: String in paths:
		stamps[path] = "present:%d" % FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else "missing"
	return stamps


func _fixture_store(case_name: String):
	# Untyped on purpose: the fixture adds wipe/write_raw/failure switches.
	var store = load(FAULTY_STORE).new(local, FIXTURE_ROOT.path_join(case_name))
	store.wipe()
	return store


func _reopen(store):
	# A NEW store instance on the same folder: what the next game start sees.
	return load(FAULTY_STORE).new(local, store.root)


func _remove_tree(absolute: String) -> void:
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var parent := DirAccess.open(absolute.get_base_dir())
	if parent != null and parent.is_link(absolute.get_file()):
		# Never follow a link while cleaning up: remove only the link itself.
		DirAccess.remove_absolute(absolute)
		return
	for directory in DirAccess.get_directories_at(absolute):
		_remove_tree(absolute.path_join(directory))
	for file_name in DirAccess.get_files_at(absolute):
		DirAccess.remove_absolute(absolute.path_join(file_name))
	DirAccess.remove_absolute(absolute)


func _sample_profile(revision: int = 3) -> ProfileData:
	var profile := ProfileData.create(local)
	profile.add_counter(ProgressMetrics.RUNS_COMPLETED, 7)
	profile.add_counter(ProgressMetrics.ENEMIES_DEFEATED, 900)
	profile.raise_best(ProgressMetrics.ENDLESS_BEST_SECONDS, 611)
	profile.grant_achievement(&"first_run_completed")
	profile.grant_unlock(&"character.future_test")
	profile.revision = revision
	return profile


func _patched(text: String, key: String, value: Variant) -> String:
	var data: Dictionary = JSON.parse_string(text)
	data[key] = value
	return JSON.stringify(data)


func _future_text() -> String:
	return _patched(ProfileCodec.encode(_sample_profile(40)), "schema_version", ProfileCodec.SCHEMA_VERSION + 1)


func _foreign_text() -> String:
	return _patched(ProfileCodec.encode(_sample_profile(41)), "profile_id", "platform_42")


func _marker_text(version: int, profile_id: String = "local") -> String:
	return JSON.stringify({"format": ProfileStore.ERASE_FORMAT, "version": version, "kind": "local",
		"account": "", "profile_id": profile_id})


func _seed_all(store) -> Dictionary:
	# Every artifact slot holds data (valid copies and unreadable leftovers),
	# plus sentinels: unrelated files inside the folder, a sub folder and a
	# sibling folder with its own profile.json. Returns name -> text.
	check(store.save_profile(_sample_profile(3)) == OK, "seed: first save")
	check(store.save_profile(_sample_profile(4)) == OK, "seed: second save (backup rotated)")
	store.write_raw(ProfileStore.TEMP_FILE, ProfileCodec.encode(_sample_profile(2)))
	for slot in range(1, ProfileStore.MAX_QUARANTINE + 1):
		store.write_raw(ProfileStore.QUARANTINE_FILE % slot, "{broken %d" % slot)
	for file_name: String in UNRELATED_NAMES:
		store.write_raw(file_name, SENTINEL_TEXT + " " + file_name)
	var sub := ProjectSettings.globalize_path(store.root.path_join("keep"))
	DirAccess.make_dir_recursive_absolute(sub)
	_write_absolute(sub.path_join(ProfileStore.PRIMARY_FILE), SENTINEL_TEXT + " sub")
	var sibling := ProjectSettings.globalize_path(store.root + "_sibling")
	DirAccess.make_dir_recursive_absolute(sibling)
	_write_absolute(sibling.path_join(ProfileStore.PRIMARY_FILE), SENTINEL_TEXT + " sibling")
	return _snapshot(store)


func _write_absolute(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _snapshot(store) -> Dictionary:
	var result := {}
	var absolute := ProjectSettings.globalize_path(store.root)
	if DirAccess.dir_exists_absolute(absolute):
		for file_name in DirAccess.get_files_at(absolute):
			result[file_name] = FileAccess.get_file_as_string(absolute.path_join(file_name))
	return result


func _sentinels_intact(store, label: String) -> void:
	for file_name: String in UNRELATED_NAMES:
		check(store.read_raw(file_name) == SENTINEL_TEXT + " " + file_name, "%s: unrelated %s kept byte-identical" % [label, file_name])
	var sub := ProjectSettings.globalize_path(store.root.path_join("keep"))
	check(FileAccess.get_file_as_string(sub.path_join(ProfileStore.PRIMARY_FILE)) == SENTINEL_TEXT + " sub",
		"%s: a sub folder and its profile.json are untouched" % label)
	var sibling := ProjectSettings.globalize_path(store.root + "_sibling")
	check(FileAccess.get_file_as_string(sibling.path_join(ProfileStore.PRIMARY_FILE)) == SENTINEL_TEXT + " sibling",
		"%s: the sibling folder's profile.json is untouched" % label)


func _no_named_files(store, label: String) -> void:
	for file_name in ProfileStore.erase_artifact_names():
		check(store.read_raw(file_name).is_empty() and not FileAccess.file_exists(store.root.path_join(file_name)),
			"%s: %s removed" % [label, file_name])
		check(not FileAccess.file_exists(store.staged_path(file_name)), "%s: staged %s removed" % [label, file_name])
	check(not FileAccess.file_exists(store.erase_marker_path()), "%s: marker removed last" % label)


func _status(result: Dictionary) -> int:
	return int(result.get("status", -1))


# ------------------------------------------------------------------ scope --

func _test_reserved_names() -> void:
	for reserved in ["con", "prn", "aux", "nul", "com1", "com9", "lpt1", "lpt9"]:
		check(not ProfileOwner.is_valid_profile_id(reserved), "reserved device name refused as a folder: " + reserved)
		check(not ProfileStore.is_safe_root("user://profiles/" + reserved), "reserved profile folder refused: " + reserved)
		check(not ProfileStore.is_safe_root(FIXTURE_ROOT + "/" + reserved), "reserved fixture folder refused: " + reserved)
	for fine in ["local", "console", "com", "lpt", "nul_1", "platform_42"]:
		check(ProfileOwner.is_valid_profile_id(fine), "ordinary id still valid: " + fine)
	check(ProfileStore.is_safe_root("user://profiles/local"), "the local profile folder stays safe")


func _seed_memory(store: MemoryProfileStore) -> void:
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(_sample_profile(3))
	store.files[store.path_of(ProfileStore.Copy.BACKUP)] = ProfileCodec.encode(_sample_profile(2))


func _test_scope_refusals() -> void:
	# user://profiles/other with a LOCAL owner object: never erased.
	var other := MemoryProfileStore.new(local, "user://profiles/other")
	check(other.root_valid, "user://profiles/other is a syntactically safe folder")
	_seed_memory(other)
	var before: Dictionary = other.files.duplicate()
	var result := other.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.REFUSED_SCOPE and other.files == before,
		"user://profiles/other refused even with a local owner object")
	check(not other.is_erase_pending(), "a foreign folder never reports a pending deletion")
	# A platform account owner (a bound Steam profile) may erase ONLY as
	# exactly the owner ProfileOwner.for_account derives, in exactly its own
	# folder. Outside it, forged or malformed: refused, nothing touched.
	var account := ProfileOwner.for_account("platform", "42")
	var platform := MemoryProfileStore.new(account, "user://profiles/other")
	platform.files[platform.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(ProfileData.create(account))
	before = platform.files.duplicate()
	check(_status(platform.erase_profile()) == ProfileStore.EraseStatus.REFUSED_SCOPE and platform.files == before,
		"a platform owner's profile outside its own folder is refused")
	var in_local := MemoryProfileStore.new(account, "user://profiles/local")
	in_local.files[in_local.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(ProfileData.create(local))
	before = in_local.files.duplicate()
	check(_status(in_local.erase_profile()) == ProfileStore.EraseStatus.REFUSED_SCOPE and in_local.files == before,
		"a platform owner can never erase the local profile folder")
	var renamed := ProfileOwner.for_account("steam", "42")
	renamed.profile_id = "steam_43"
	var renamed_store := MemoryProfileStore.new(renamed)
	renamed_store.files[renamed_store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(ProfileData.create(renamed))
	before = renamed_store.files.duplicate()
	check(not renamed_store.erase_scope_problem().is_empty() and _status(renamed_store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_SCOPE
		and renamed_store.files == before, "an account owner whose profile id was changed is refused")
	var malformed := ProfileOwner.new()
	malformed.kind = "steam"
	malformed.account = "4x2"
	malformed.profile_id = "steam_4x2"
	check(not MemoryProfileStore.new(malformed).erase_scope_problem().is_empty(), "a malformed account id is refused")
	var steam := ProfileOwner.for_account("steam", "76561190000000042")
	var own := MemoryProfileStore.new(steam)
	own.files[own.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(ProfileData.create(steam))
	own.files[own.path_of(ProfileStore.Copy.BACKUP)] = ProfileCodec.encode(ProfileData.create(steam))
	own.files[own.root.path_join("unrelated.cfg")] = SENTINEL_TEXT
	check(own.erase_scope_problem().is_empty(), "a well-formed account owner in exactly its own folder may erase")
	var own_result := own.erase_profile()
	check(_status(own_result) == ProfileStore.EraseStatus.ERASED and not own.files.has(own.path_of(ProfileStore.Copy.PRIMARY))
		and not own.files.has(own.path_of(ProfileStore.Copy.BACKUP)) and not own.files.has(own.erase_marker_path())
		and String(own.files.get(own.root.path_join("unrelated.cfg"), "")) == SENTINEL_TEXT and own.files.size() == 1,
		"its own profile artifacts are erased with the same protocol; other files stay")
	var foreign_in_own := MemoryProfileStore.new(steam)
	foreign_in_own.files[foreign_in_own.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(ProfileData.create(ProfileOwner.for_account("steam", "77")))
	before = foreign_in_own.files.duplicate()
	check(_status(foreign_in_own.erase_profile()) == ProfileStore.EraseStatus.REFUSED_PROTECTED and foreign_in_own.files == before,
		"another account's file in that folder is protected")
	# A local-looking owner whose id was changed, in its default folder.
	var forged := ProfileOwner.local_owner()
	forged.profile_id = "other"
	var forged_store := MemoryProfileStore.new(forged)
	_seed_memory(forged_store)
	before = forged_store.files.duplicate()
	check(_status(forged_store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_SCOPE and forged_store.files == before,
		"a local owner object with another profile id is refused")
	var with_account := ProfileOwner.local_owner()
	with_account.account = "7"
	check(not MemoryProfileStore.new(with_account).erase_scope_problem().is_empty(), "a local owner with an account is refused")
	# Unsafe roots.
	for bad_root in ["user://profiles/../escape", "user://profiles", "user://other/local", "res://tests/output",
			"user://profiles/local/", "C:/profiles/local"]:
		var unsafe := MemoryProfileStore.new(local, bad_root)
		unsafe.files[bad_root + "/profile.json"] = "x"
		check(_status(unsafe.erase_profile()) == ProfileStore.EraseStatus.REFUSED_SCOPE and unsafe.files.size() == 1,
			"unsafe root refused: " + bad_root)
	# Links / reparse points anywhere in the chain.
	var probe := MemoryProfileStore.new(local)
	check(probe.erase_scope_problem().is_empty(), "the default local memory store is in scope")
	var chain: Array = ["user://profiles", "user://profiles/local", probe.path_of(ProfileStore.Copy.PRIMARY),
		probe.path_of(ProfileStore.Copy.TEMP), probe.path_of(ProfileStore.Copy.BACKUP), probe.quarantine_path(2),
		probe.erase_marker_path(), probe.staged_path(ProfileStore.PRIMARY_FILE)]
	for linked: String in chain:
		var store := MemoryProfileStore.new(local)
		_seed_memory(store)
		# A VALID marker: finishing must be stopped by the link gate itself.
		store.files[store.erase_marker_path()] = _marker_text(ProfileStore.ERASE_VERSION)
		store.links[linked] = true
		before = store.files.duplicate()
		var linked_result := store.erase_profile()
		check(_status(linked_result) == ProfileStore.EraseStatus.REFUSED_SCOPE and store.files == before,
			"a link / reparse point refuses the deletion: " + linked)
		check(store.finish_pending_erase() != OK and store.files == before, "finishing refuses a redirected path too: " + linked)


func _test_memory_erase() -> void:
	var store := MemoryProfileStore.new(local)
	_seed_memory(store)
	store.files[store.path_of(ProfileStore.Copy.TEMP)] = ProfileCodec.encode(_sample_profile(5))
	for slot in range(1, ProfileStore.MAX_QUARANTINE + 1):
		store.files[store.quarantine_path(slot)] = "{garbage"
	var unrelated := {"user://profiles/local/notes.txt": "a", "user://profiles/other/profile.json": "b",
		"user://input_settings.cfg": "c", "user://audio_settings.cfg": "d", "user://locale_settings.cfg": "e",
		"user://profiles/local/profile.unreadable.4.json": "f"}
	for key: String in unrelated:
		store.files[key] = unrelated[key]
	var result := store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.ERASED, "memory: erased")
	check(int(result.removed) == 6, "memory: exactly six artifacts removed (%s)" % result.removed)
	check(store.files == unrelated, "memory: only unrelated keys (settings, other folders) remain")
	var loaded := store.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.EMPTY, "memory: a fresh load is EMPTY")
	check((loaded.profile as ProfileData).equals(ProfileData.create(local)), "memory: the loaded profile is a fresh one")
	# Erasing an empty profile is a quiet success.
	var empty := MemoryProfileStore.new(local)
	check(_status(empty.erase_profile()) == ProfileStore.EraseStatus.ERASED and empty.files.is_empty(),
		"memory: erasing a never-saved profile changes nothing")


func _test_disk_erase_with_sentinels() -> void:
	var store = _fixture_store("full")
	_seed_all(store)
	var loaded: Dictionary = store.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and (loaded.profile as ProfileData).revision == 4,
		"disk: seeded profile loads (revision 4)")
	var result: Dictionary = store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.ERASED, "disk: erased (%s)" % result.reason)
	check(int(result.removed) == 6, "disk: primary, temp, backup and three quarantines removed (%s)" % result.removed)
	_no_named_files(store, "disk")
	_sentinels_intact(store, "disk")
	check(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(store.root)), "disk: the profile folder itself stays")
	var restarted = _reopen(store)
	var after: Dictionary = restarted.load_profile()
	check(int(after.status) == ProfileStore.LoadStatus.EMPTY, "disk restart: EMPTY")
	check((after.profile as ProfileData).is_empty_progress(), "disk restart: fresh progress only")
	var fresh := ProfileData.create(local)
	fresh.add_counter(ProgressMetrics.RUNS_COMPLETED, 1)
	fresh.revision = 1
	check(restarted.save_profile(fresh) == OK, "disk restart: the fresh profile saves")
	check(restarted.read_raw(ProfileStore.BACKUP_FILE).is_empty(), "disk restart: no old copy rotated into the backup")
	var reloaded: Dictionary = _reopen(store).load_profile()
	check((reloaded.profile as ProfileData).get_counter(ProgressMetrics.RUNS_COMPLETED) == 1,
		"disk restart: only the new progress is loaded")
	_sentinels_intact(store, "disk after new save")


func _test_real_link() -> void:
	# A REAL directory link as the profile folder. Creating links needs
	# privileges on some systems; then only the simulated cases above apply.
	var target := ProjectSettings.globalize_path(FIXTURE_ROOT.path_join("link_target"))
	var linked := ProjectSettings.globalize_path(FIXTURE_ROOT.path_join("linked"))
	DirAccess.make_dir_recursive_absolute(target)
	_write_absolute(target.path_join(ProfileStore.PRIMARY_FILE), ProfileCodec.encode(_sample_profile(9)))
	var base := DirAccess.open(ProjectSettings.globalize_path(FIXTURE_ROOT))
	if base == null or base.create_link(target, linked) != OK:
		print("NOTE: real link creation unavailable here; simulated links were checked instead")
		return
	var store = load(FAULTY_STORE).new(local, FIXTURE_ROOT.path_join("linked"))
	check(not String(store.erase_scope_problem()).is_empty(), "real link: the redirected folder is detected")
	check(_status(store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_SCOPE, "real link: deletion refused")
	check(FileAccess.file_exists(target.path_join(ProfileStore.PRIMARY_FILE)), "real link: the link target is untouched")
	DirAccess.remove_absolute(linked)


# -------------------------------------------------------------- protected --

func _test_protected_slots() -> void:
	var slots := [ProfileStore.PRIMARY_FILE, ProfileStore.TEMP_FILE, ProfileStore.BACKUP_FILE,
		ProfileStore.QUARANTINE_FILE % 2, ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE]
	var index := 0
	for slot: String in slots:
		for kind in ["future", "foreign"]:
			index += 1
			var store = _fixture_store("protected_%d" % index)
			check(store.save_profile(_sample_profile(3)) == OK, "protected seed %s/%s" % [slot, kind])
			store.write_raw(slot, _future_text() if kind == "future" else _foreign_text())
			var before := _snapshot(store)
			var result: Dictionary = store.erase_profile()
			check(_status(result) == ProfileStore.EraseStatus.REFUSED_PROTECTED, "%s %s file refuses the deletion" % [kind, slot])
			check(_snapshot(store) == before, "%s %s: every file unchanged, no marker" % [kind, slot])
			check(store.finish_pending_erase() != OK or _snapshot(store) == before, "%s %s: finishing never removes it" % [kind, slot])
			check(_snapshot(store) == before, "%s %s: still unchanged after a finish attempt" % [kind, slot])
			# Even WITH a valid marker the protected-content gate refuses.
			store.write_raw(ProfileStore.ERASE_MARKER_FILE, _marker_text(ProfileStore.ERASE_VERSION))
			var marked := _snapshot(store)
			check(store.finish_pending_erase() != OK and _snapshot(store) == marked,
				"%s %s: a valid marker never lets finishing remove protected content" % [kind, slot])


func _test_protected_markers() -> void:
	for case: Array in [["newer marker", _marker_text(ProfileStore.ERASE_VERSION + 1), ProfileStore.LoadStatus.FUTURE_SCHEMA],
			["foreign marker", _marker_text(ProfileStore.ERASE_VERSION, "platform_42"), ProfileStore.LoadStatus.FOREIGN_OWNER]]:
		var store = _fixture_store("marker_" + String(case[0]).replace(" ", "_"))
		check(store.save_profile(_sample_profile(3)) == OK, "%s: seed" % case[0])
		store.write_raw(ProfileStore.ERASE_MARKER_FILE, String(case[1]))
		var before := _snapshot(store)
		check(_status(store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_PROTECTED, "%s refuses the deletion" % case[0])
		check(_snapshot(store) == before, "%s: nothing changed" % case[0])
		var loaded: Dictionary = _reopen(store).load_profile()
		check(int(loaded.status) == int(case[2]), "%s: load is read-only (%s)" % [case[0], loaded.status])
		check((loaded.profile as ProfileData).is_empty_progress(), "%s: the pending deletion is never revived for display" % case[0])
		check(_reopen(store).save_profile(_sample_profile(5)) != OK and _snapshot(store) == before, "%s: saving refuses" % case[0])


func _test_protected_after_load() -> void:
	# The prompt was opened with a normal profile; a newer game wrote its
	# backup before the final confirmation. The preflight runs at confirm.
	var store = _fixture_store("appeared_later")
	check(store.save_profile(_sample_profile(3)) == OK and store.save_profile(_sample_profile(4)) == OK, "appeared: seed")
	check(int(store.load_profile().status) == ProfileStore.LoadStatus.LOADED, "appeared: loaded normally first")
	store.write_raw(ProfileStore.BACKUP_FILE, _future_text())
	var before := _snapshot(store)
	check(_status(store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_PROTECTED, "appeared: newer backup refuses at confirm")
	check(_snapshot(store) == before, "appeared: nothing changed")


func _test_swapped_during_staging() -> void:
	var store = _fixture_store("swapped")
	_seed_all(store)
	var primary_before: String = store.read_raw(ProfileStore.PRIMARY_FILE)
	store.swap_after_rename[ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE] = _future_text()
	var result: Dictionary = store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.REFUSED_PROTECTED, "swap: a newer file swapped in during staging refuses")
	check(store.read_raw(ProfileStore.PRIMARY_FILE) == primary_before, "swap: rollback restored the primary byte-identical")
	check(store.read_raw(ProfileStore.BACKUP_FILE) == _future_text(), "swap: the protected file is kept (back in its slot)")
	for file_name in ProfileStore.erase_artifact_names():
		check(not FileAccess.file_exists(store.staged_path(file_name)), "swap: no staged %s left" % file_name)
	check(not FileAccess.file_exists(store.erase_marker_path()), "swap: the marker was withdrawn")
	check(int(_reopen(store).load_profile().status) == ProfileStore.LoadStatus.FUTURE_SCHEMA, "swap: restart sees the protected file")
	_sentinels_intact(store, "swap")


func _test_read_only() -> void:
	var store = _fixture_store("read_only")
	_seed_all(store)
	store.read_only_paths[store.path_of(ProfileStore.Copy.BACKUP)] = true
	var before := _snapshot(store)
	check(_status(store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_READ_ONLY, "a read-only file refuses the deletion")
	check(_snapshot(store) == before, "read-only: nothing changed")
	var memory := MemoryProfileStore.new(local)
	_seed_memory(memory)
	memory.read_only[memory.path_of(ProfileStore.Copy.PRIMARY)] = true
	var memory_before: Dictionary = memory.files.duplicate()
	check(_status(memory.erase_profile()) == ProfileStore.EraseStatus.REFUSED_READ_ONLY and memory.files == memory_before,
		"memory read-only refuses too")


# --------------------------------------------------------------- failures --

func _test_marker_write_failure() -> void:
	var store = _fixture_store("marker_write")
	_seed_all(store)
	var before := _snapshot(store)
	store.fail_writes = true
	var result: Dictionary = store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.FAILED, "marker write failure: FAILED")
	check(_snapshot(store) == before, "marker write failure: nothing changed")
	store.fail_writes = false
	check(int(_reopen(store).load_profile().status) == ProfileStore.LoadStatus.LOADED, "marker write failure: progress loads after restart")


func _test_staging_failure_rollback() -> void:
	var store = _fixture_store("staging_rollback")
	_seed_all(store)
	var before := _snapshot(store)
	store.rename_calls = 0
	store.fail_rename_call = 3
	var result: Dictionary = store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.FAILED, "staging failure: FAILED (%s)" % result.reason)
	check(_snapshot(store) == before, "staging failure: rollback restored every file byte-identical")
	check(int(result.removed) == 0, "staging failure: nothing was removed")
	var loaded: Dictionary = _reopen(store).load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and (loaded.profile as ProfileData).revision == 4,
		"staging failure: the same progress loads after restart")


func _test_rollback_failure_rolls_forward() -> void:
	var store = _fixture_store("roll_forward")
	_seed_all(store)
	# Staging the backup fails, and undoing the staged primary fails too.
	store.fail_rename_names = PackedStringArray([ProfileStore.BACKUP_FILE, ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.PRIMARY_FILE])
	var result: Dictionary = store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.ERASED, "rollback failure: rolled forward to ERASED (%s)" % result.reason)
	_no_named_files(store, "roll forward")
	_sentinels_intact(store, "roll forward")
	check(int(_reopen(store).load_profile().status) == ProfileStore.LoadStatus.EMPTY, "roll forward: restart is EMPTY")


func _test_purge_failure_pending() -> void:
	var store = _fixture_store("purge_pending")
	_seed_all(store)
	store.fail_remove_names = PackedStringArray([ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE])
	var result: Dictionary = store.erase_profile()
	check(_status(result) == ProfileStore.EraseStatus.ERASED_PENDING, "purge failure: ERASED_PENDING")
	check(FileAccess.file_exists(store.erase_marker_path()), "purge failure: the marker stays committed")
	check(not FileAccess.file_exists(store.path_of(ProfileStore.Copy.PRIMARY)), "purge failure: no primary under its own name")
	var restarted = _reopen(store)
	restarted.fail_remove_names = store.fail_remove_names
	var loaded: Dictionary = restarted.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.ERASE_PENDING, "purge failure restart: ERASE_PENDING")
	check((loaded.profile as ProfileData).is_empty_progress() and int(loaded.source) == -1,
		"purge failure restart: the leftover is never revived")
	check(restarted.finish_pending_erase() != OK, "purge failure restart: finishing still fails while the file is stuck")
	restarted.fail_remove_names = PackedStringArray()
	check(restarted.finish_pending_erase() == OK, "purge failure restart: finishing succeeds once possible")
	_no_named_files(store, "purge pending finished")
	check(int(_reopen(store).load_profile().status) == ProfileStore.LoadStatus.EMPTY, "purge failure: finally EMPTY")
	_sentinels_intact(store, "purge pending")


func _test_marker_removal_failure() -> void:
	var store = _fixture_store("marker_removal")
	_seed_all(store)
	store.fail_remove_names = PackedStringArray([ProfileStore.ERASE_MARKER_FILE])
	check(_status(store.erase_profile()) == ProfileStore.EraseStatus.ERASED_PENDING, "marker removal failure: ERASED_PENDING")
	for file_name in ProfileStore.erase_artifact_names():
		check(not FileAccess.file_exists(store.root.path_join(file_name)), "marker removal failure: %s gone" % file_name)
	var loaded: Dictionary = _reopen(store).load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.ERASE_PENDING and (loaded.profile as ProfileData).is_empty_progress(),
		"marker removal failure restart: pending, fresh")
	check(_reopen(store).finish_pending_erase() == OK and not FileAccess.file_exists(store.erase_marker_path()),
		"marker removal failure: the next start removes the marker")


# ---------------------------------------------------------------- restart --

func _stage_raw(store, names: Array, with_marker: bool) -> void:
	# Reproduce the disk layout of an interrupted deletion: the named
	# artifacts were already renamed to their staged twins.
	if with_marker:
		store.write_raw(ProfileStore.ERASE_MARKER_FILE, _marker_text(ProfileStore.ERASE_VERSION))
	for file_name: String in names:
		var text: String = store.read_raw(file_name)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(store.root.path_join(file_name)))
		store.write_raw(ProfileStore.ERASE_STAGED_PREFIX + file_name, text)


func _test_interruption_layouts() -> void:
	# Layouts with a VALID marker only: "marker lost" (staged files without
	# a valid marker) is ambiguous and has its own stronger contract in
	# _test_marker_lost_ambiguous (nothing is ever removed automatically).
	var all_names: Array = Array(ProfileStore.erase_artifact_names())
	var layouts := {
		"after staging": [all_names, true],
		"mid staging": [[ProfileStore.TEMP_FILE], true],
		"before marker removal": [[], true],
	}
	for label: String in layouts:
		var store = _fixture_store("interrupted_" + label.replace(" ", "_"))
		_seed_all(store)
		if label == "before marker removal":
			for file_name in ProfileStore.erase_artifact_names():
				DirAccess.remove_absolute(ProjectSettings.globalize_path(store.root.path_join(file_name)))
		_stage_raw(store, layouts[label][0], layouts[label][1])
		var restarted = _reopen(store)
		var loaded: Dictionary = restarted.load_profile()
		check(int(loaded.status) == ProfileStore.LoadStatus.ERASE_PENDING, "%s: restart reports ERASE_PENDING" % label)
		check((loaded.profile as ProfileData).is_empty_progress() and int(loaded.source) == -1,
			"%s: restart never revives the deleted progress" % label)
		check(restarted.finish_pending_erase() == OK, "%s: the deletion is completed" % label)
		_no_named_files(store, label)
		_sentinels_intact(store, label)
		check(int(_reopen(store).load_profile().status) == ProfileStore.LoadStatus.EMPTY, "%s: then EMPTY" % label)
	# A torn marker (step 2 never completed) without staged files: nothing
	# was deleted, the progress is still the player's.
	var torn = _fixture_store("torn_marker")
	_seed_all(torn)
	torn.write_raw(ProfileStore.ERASE_MARKER_FILE, "{\"format\":\"profile_er")
	var loaded_torn: Dictionary = _reopen(torn).load_profile()
	check(int(loaded_torn.status) == ProfileStore.LoadStatus.LOADED and (loaded_torn.profile as ProfileData).revision == 4,
		"torn marker: ignored, progress loads")
	check(_status(torn.erase_profile()) == ProfileStore.EraseStatus.ERASED, "torn marker: a later deletion still works")
	_no_named_files(torn, "torn marker")
	# A staged FUTURE file during a pending deletion stays protected.
	var guarded = _fixture_store("pending_protected")
	_seed_all(guarded)
	_stage_raw(guarded, [ProfileStore.PRIMARY_FILE], true)
	guarded.write_raw(ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE, _future_text())
	var guarded_load: Dictionary = _reopen(guarded).load_profile()
	check(int(guarded_load.status) == ProfileStore.LoadStatus.FUTURE_SCHEMA and (guarded_load.profile as ProfileData).is_empty_progress(),
		"pending + staged newer file: read-only, nothing revived")
	check(_reopen(guarded).finish_pending_erase() != OK, "pending + staged newer file: finishing refuses")
	check(guarded.read_raw(ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE) == _future_text(),
		"pending + staged newer file: the newer file is kept")


func _test_save_completes_pending() -> void:
	var store = _fixture_store("save_completes")
	_seed_all(store)
	_stage_raw(store, [ProfileStore.PRIMARY_FILE, ProfileStore.BACKUP_FILE], true)
	var restarted = _reopen(store)
	var fresh := ProfileData.create(local)
	fresh.add_counter(ProgressMetrics.ENEMIES_DEFEATED, 3)
	fresh.revision = 1
	check(restarted.save_profile(fresh) == OK, "pending + save: the save succeeds")
	check(not FileAccess.file_exists(store.erase_marker_path()), "pending + save: the deletion was completed first")
	check(store.read_raw(ProfileStore.BACKUP_FILE).is_empty(), "pending + save: no deleted copy became the backup")
	for slot in range(1, ProfileStore.MAX_QUARANTINE + 1):
		check(store.read_raw(ProfileStore.QUARANTINE_FILE % slot).is_empty(), "pending + save: quarantine %d gone" % slot)
	var loaded: Dictionary = _reopen(store).load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED
		and (loaded.profile as ProfileData).get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 3
		and (loaded.profile as ProfileData).get_counter(ProgressMetrics.RUNS_COMPLETED) == 0,
		"pending + save: only the new progress exists")
	# A failing completion makes the save fail; nothing old is rotated.
	var stuck = _fixture_store("save_stuck")
	_seed_all(stuck)
	_stage_raw(stuck, [ProfileStore.PRIMARY_FILE], true)
	var stuck_restart = _reopen(stuck)
	stuck_restart.fail_remove_names = PackedStringArray([ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.PRIMARY_FILE])
	check(stuck_restart.save_profile(fresh) != OK, "pending + stuck purge: the save fails instead of mixing old and new")
	check(int(_reopen(stuck).load_profile().status) == ProfileStore.LoadStatus.ERASE_PENDING, "pending + stuck purge: still pending")


# -------------------------------------------------------------- authority --

func _marker_raw(version_json: String, extra: String = "") -> String:
	# A marker with a literal JSON version (exact text, no float formatting).
	return "{\"format\":\"profile_erase\",\"version\":%s,\"kind\":\"local\",\"account\":\"\",\"profile_id\":\"local\"%s}" \
		% [version_json, extra]


func _fresh_save_candidate() -> ProfileData:
	var fresh := ProfileData.create(local)
	fresh.add_counter(ProgressMetrics.RUNS_COMPLETED, 1)
	fresh.revision = 1
	return fresh


func _test_marker_strictness() -> void:
	# Only an exact, well-typed, current, local marker is VALID. Each other
	# marker is a direct negative: no removal with or without staged files.
	var valid_cases := {"integer 1": _marker_raw("1"), "float 1.0": _marker_raw("1.0"),
		"writer output": _marker_text(ProfileStore.ERASE_VERSION)}
	for label: String in valid_cases:
		var store := MemoryProfileStore.new(local)
		_seed_memory(store)
		store.files["user://profiles/local/notes.txt"] = "keep"
		store.files[store.erase_marker_path()] = String(valid_cases[label])
		check(store.classify_erase_marker() == ProfileStore.FileState.VALID and store.is_erase_pending(),
			"marker %s: VALID and pending" % label)
		check(store.finish_pending_erase() == OK and store.files == {"user://profiles/local/notes.txt": "keep"},
			"marker %s: an authorized finish removes exactly the named files" % label)
	var body := "\"kind\":\"local\",\"account\":\"\",\"profile_id\":\"local\""
	var unreadable_cases := {
		"fractional 1.5": _marker_raw("1.5"),
		"fractional 0.5": _marker_raw("0.5"),
		"fractional 1.0001": _marker_raw("1.0001"),
		"fractional newer 2.5": _marker_raw("2.5"),
		"version 0": _marker_raw("0"),
		"version -1": _marker_raw("-1"),
		"version string": _marker_raw("\"1\""),
		"version bool": _marker_raw("true"),
		"version null": _marker_raw("null"),
		"version array": _marker_raw("[1]"),
		"extra key": _marker_raw("1", ",\"purge\":true"),
		"missing version": "{\"format\":\"profile_erase\",%s}" % body,
		"missing profile_id": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":\"local\",\"account\":\"\"}",
		"format number": "{\"format\":7,\"version\":1,%s}" % body,
		"other format": "{\"format\":\"profile_wipe\",\"version\":1,%s}" % body,
		"kind number": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":0,\"account\":\"\",\"profile_id\":\"local\"}",
		"account null": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":\"local\",\"account\":null,\"profile_id\":\"local\"}",
		"profile_id number": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":\"local\",\"account\":\"\",\"profile_id\":1}",
		"top-level array": "[\"profile_erase\",1]",
		"truncated": "{\"format\":\"profile_er",
		"random text": "Zq#9 random unreadable text {",
		"empty": "",
	}
	for label: String in unreadable_cases:
		_marker_negative(label, String(unreadable_cases[label]), ProfileStore.FileState.UNREADABLE,
			ProfileStore.LoadStatus.LOADED, ProfileStore.LoadStatus.ERASE_AMBIGUOUS)
	for label: String in ["version 2", "version 3.0"]:
		_marker_negative(label, _marker_raw(label.trim_prefix("version ")), ProfileStore.FileState.FUTURE,
			ProfileStore.LoadStatus.FUTURE_SCHEMA, ProfileStore.LoadStatus.FUTURE_SCHEMA)
	var foreign_cases := {
		"foreign profile_id": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":\"local\",\"account\":\"\",\"profile_id\":\"platform_42\"}",
		"foreign kind": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":\"platform\",\"account\":\"\",\"profile_id\":\"local\"}",
		"foreign account": "{\"format\":\"profile_erase\",\"version\":1,\"kind\":\"local\",\"account\":\"42\",\"profile_id\":\"local\"}",
	}
	for label: String in foreign_cases:
		_marker_negative(label, String(foreign_cases[label]), ProfileStore.FileState.FOREIGN,
			ProfileStore.LoadStatus.FOREIGN_OWNER, ProfileStore.LoadStatus.FOREIGN_OWNER)


func _marker_negative(label: String, text: String, state: int, plain_status: int, staged_status: int) -> void:
	var store := MemoryProfileStore.new(local)
	_seed_memory(store)
	store.files[store.erase_marker_path()] = text
	check(int(store.classify_erase_marker()) == state, "marker %s: classified %d (%d)" % [label, state, store.classify_erase_marker()])
	check(not store.is_erase_pending(), "marker %s: never a pending deletion" % label)
	var before: Dictionary = store.files.duplicate()
	check(store.finish_pending_erase() != OK and store.files == before, "marker %s: a direct finish removes nothing" % label)
	var plain := store.load_profile()
	check(int(plain.status) == plain_status, "marker %s without staged files: load %d (%d)" % [label, plain_status, plain.status])
	if plain_status == ProfileStore.LoadStatus.LOADED:
		check((plain.profile as ProfileData).revision == 3, "marker %s without staged files: the progress loads normally" % label)
	# Add an orphan staged file: still no authority, everything kept.
	store.files[store.staged_path(ProfileStore.PRIMARY_FILE)] = ProfileCodec.encode(_sample_profile(5))
	before = store.files.duplicate()
	var staged := store.load_profile()
	check(int(staged.status) == staged_status and (staged.profile as ProfileData).is_empty_progress(),
		"marker %s + staged file: load %d, nothing revived (%d)" % [label, staged_status, staged.status])
	check(store.finish_pending_erase() != OK and store.files == before, "marker %s + staged file: a direct finish removes nothing" % label)
	check(store.save_profile(_fresh_save_candidate()) != OK and store.files == before,
		"marker %s + staged file: a save neither purges nor overwrites" % label)
	check(_status(store.erase_profile()) == ProfileStore.EraseStatus.REFUSED_PROTECTED and store.files == before,
		"marker %s + staged file: an erase is refused, nothing removed" % label)


func _ambiguous_contract(store, label: String) -> void:
	# Staged files without a valid marker: read-only fresh view, every byte
	# unchanged through load, direct finish, save, erase and a restart.
	var before := _snapshot(store)
	check(not before.is_empty(), "%s: the fixture has files" % label)
	var restarted = _reopen(store)
	check(restarted.is_erase_ambiguous() and not restarted.is_erase_pending(), "%s: ambiguous, never pending" % label)
	var loaded: Dictionary = restarted.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.ERASE_AMBIGUOUS, "%s: startup load is ERASE_AMBIGUOUS (%s)" % [label, loaded.status])
	check((loaded.profile as ProfileData).is_empty_progress() and int(loaded.source) == -1,
		"%s: no possibly deleted progress is resurrected" % label)
	check(_snapshot(store) == before, "%s: loading changed nothing" % label)
	check(restarted.finish_pending_erase() != OK, "%s: a direct finish is refused" % label)
	check(_snapshot(store) == before and int(restarted.erased_files) == 0, "%s: the direct finish removed nothing" % label)
	check(restarted.save_profile(_fresh_save_candidate()) != OK, "%s: a save is refused (no purge, no overwrite)" % label)
	check(_snapshot(store) == before, "%s: the refused save changed nothing" % label)
	var erased: Dictionary = restarted.erase_profile()
	check(_status(erased) == ProfileStore.EraseStatus.REFUSED_PROTECTED and int(erased.removed) == 0,
		"%s: an erase is refused" % label)
	check(_snapshot(store) == before, "%s: the refused erase changed nothing" % label)
	check(int(_reopen(store).load_profile().status) == ProfileStore.LoadStatus.ERASE_AMBIGUOUS,
		"%s: the next startup is still ambiguous" % label)
	check(_snapshot(store) == before, "%s: every byte is unchanged at the end" % label)


func _test_direct_finish_negatives() -> void:
	# A perfectly valid profile with NO marker: a direct call removes nothing.
	var plain = _fixture_store("direct_plain")
	_seed_all(plain)
	var before := _snapshot(plain)
	check(plain.finish_pending_erase() != OK, "plain profile: a direct finish is refused")
	check(_snapshot(plain) == before and int(plain.erased_files) == 0, "plain profile: every file unchanged")
	_sentinels_intact(plain, "plain profile")
	var plain_load: Dictionary = _reopen(plain).load_profile()
	check(int(plain_load.status) == ProfileStore.LoadStatus.LOADED and (plain_load.profile as ProfileData).revision == 4,
		"plain profile: the progress still loads")
	var single = _fixture_store("direct_single")
	check(single.save_profile(_sample_profile(3)) == OK, "single save: seed")
	var single_before := _snapshot(single)
	check(single.finish_pending_erase() != OK and _snapshot(single) == single_before, "single save: a direct finish removes nothing")
	var memory := MemoryProfileStore.new(local)
	_seed_memory(memory)
	var memory_before: Dictionary = memory.files.duplicate()
	check(memory.finish_pending_erase() != OK and memory.files == memory_before, "memory plain profile: a direct finish removes nothing")
	# An orphan staged file (random unreadable text) next to a valid profile.
	var orphan = _fixture_store("direct_orphan")
	check(orphan.save_profile(_sample_profile(3)) == OK, "orphan: seed")
	orphan.write_raw(ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.PRIMARY_FILE, "Zq#9 random unreadable text {")
	_ambiguous_contract(orphan, "orphan staged file")
	# An orphan staged file alone.
	var lonely = _fixture_store("direct_orphan_only")
	lonely.write_raw(ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE, "not json at all")
	_ambiguous_contract(lonely, "lonely orphan")
	# An orphan staged file and a torn marker.
	var torn = _fixture_store("direct_orphan_torn")
	check(torn.save_profile(_sample_profile(3)) == OK, "orphan + torn marker: seed")
	torn.write_raw(ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.PRIMARY_FILE, "Zq#9 random unreadable text {")
	torn.write_raw(ProfileStore.ERASE_MARKER_FILE, "{\"format\":\"profile_er")
	_ambiguous_contract(torn, "orphan + torn marker")
	# A fractional marker without staged files: ignored like a torn one.
	var fractional = _fixture_store("direct_fractional")
	check(fractional.save_profile(_sample_profile(3)) == OK and fractional.save_profile(_sample_profile(4)) == OK,
		"fractional marker: seed")
	fractional.write_raw(ProfileStore.ERASE_MARKER_FILE, _marker_raw("1.5"))
	var fractional_before := _snapshot(fractional)
	var fractional_load: Dictionary = _reopen(fractional).load_profile()
	check(int(fractional_load.status) == ProfileStore.LoadStatus.LOADED and (fractional_load.profile as ProfileData).revision == 4,
		"fractional marker: never truncated to version 1, progress loads")
	check(_reopen(fractional).finish_pending_erase() != OK and _snapshot(fractional) == fractional_before,
		"fractional marker: a direct finish removes nothing")
	# A fractional marker WITH staged files: ambiguous.
	var fractional_staged = _fixture_store("direct_fractional_staged")
	_seed_all(fractional_staged)
	_stage_raw(fractional_staged, [ProfileStore.PRIMARY_FILE], false)
	fractional_staged.write_raw(ProfileStore.ERASE_MARKER_FILE, _marker_raw("1.5"))
	_ambiguous_contract(fractional_staged, "fractional marker + staged")
	_sentinels_intact(fractional_staged, "fractional marker + staged")
	# A VALID marker, but a read-only staged file or marker: preflight refuses
	# before anything is removed; it completes once the attribute is gone.
	for read_only_name: String in [ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.BACKUP_FILE, ProfileStore.ERASE_MARKER_FILE,
			ProfileStore.TEMP_FILE]:
		var guarded = _fixture_store("direct_read_only_" + read_only_name.replace(".", "_"))
		_seed_all(guarded)
		_stage_raw(guarded, [ProfileStore.PRIMARY_FILE, ProfileStore.BACKUP_FILE], true)
		guarded.read_only_paths[guarded.root.path_join(read_only_name)] = true
		var guarded_before := _snapshot(guarded)
		check(guarded.finish_pending_erase() != OK, "read-only %s: finishing is refused" % read_only_name)
		check(_snapshot(guarded) == guarded_before and int(guarded.erased_files) == 0,
			"read-only %s: the preflight removed nothing" % read_only_name)
		guarded.read_only_paths.clear()
		check(guarded.finish_pending_erase() == OK, "read-only %s: completes once writable" % read_only_name)
		_no_named_files(guarded, "read-only %s cleared" % read_only_name)
		_sentinels_intact(guarded, "read-only %s cleared" % read_only_name)


func _test_marker_lost_ambiguous() -> void:
	# "Marker lost": the stronger contract for staged files without a valid
	# marker. Never purged automatically (not by load, finish, save or
	# startup), never revived, never overwritten: every byte stays.
	var all_names: Array = Array(ProfileStore.erase_artifact_names())
	var layouts := {
		"marker lost (primary staged)": [[ProfileStore.PRIMARY_FILE], ""],
		"marker lost (all staged)": [all_names, ""],
		"marker lost (temp staged)": [[ProfileStore.TEMP_FILE], ""],
		"torn marker + staged": [[ProfileStore.PRIMARY_FILE, ProfileStore.BACKUP_FILE], "{\"format\":\"profile_er"],
	}
	var index := 0
	for label: String in layouts:
		index += 1
		var store = _fixture_store("marker_lost_%d" % index)
		_seed_all(store)
		_stage_raw(store, layouts[label][0], false)
		if not String(layouts[label][1]).is_empty():
			store.write_raw(ProfileStore.ERASE_MARKER_FILE, String(layouts[label][1]))
		_ambiguous_contract(store, label)
		_sentinels_intact(store, label)


# ---------------------------------------------------------------- service --

func _test_service() -> void:
	var gp: Node = root.get_node_or_null("/root/GameProgress")
	var session: Node = root.get_node_or_null("/root/RunSession")
	check(gp != null and session != null, "service: autoloads present")
	if gp == null or session == null:
		return
	var saved_choices := {"mode": session.selected_mode, "character": session.selected_character,
		"map": session.selected_map_id, "ultimates": session.selected_ultimates.duplicate()}
	var store = _fixture_store("service")
	_seed_all(store)
	gp.begin_debug_lease({"store": store})
	var platform_before: int = int(gp.platform_requests)
	check((gp.get_profile() as ProfileData).get_counter(ProgressMetrics.RUNS_COMPLETED) == 7, "service: seeded progress loaded")
	# Unsaved progress with a queued save that must never land.
	gp.get_profile().add_counter(ProgressMetrics.ENEMIES_DEFEATED, 5)
	gp.dirty = true
	gp._request_save()
	check(bool(gp._save_queued), "service: a save is queued before the deletion")
	session.selected_mode = 1
	session.selected_character = 2
	session.selected_map_id = &"necropolis"
	session.set_ultimate(1, &"some_ultimate")
	var erased_signals := [0]
	var on_erased := func() -> void: erased_signals[0] += 1
	gp.progress_erased.connect(on_erased)
	var outcome: Dictionary = gp.erase_local_progress()
	check(StringName(outcome.result) == &"erased" and bool(outcome.ok), "service: erased (%s)" % outcome.result)
	check(erased_signals[0] == 1, "service: progress_erased emitted once")
	var profile: ProfileData = gp.get_profile()
	check(profile.is_empty_progress() and profile.revision == 0, "service: the live profile is fresh immediately")
	check(not gp.dirty and not bool(gp._save_queued) and int(gp.state) == 1, "service: READY, nothing dirty or queued")
	check(int(gp.load_status) == ProfileStore.LoadStatus.EMPTY, "service: load status is that of a fresh start")
	check(int(session.selected_mode) == 0 and int(session.selected_character) == 0
		and session.selected_map_id == &"desert_dunes" and session.selected_ultimates.is_empty(),
		"service: RunSession menu choices reset")
	await process_frame
	await process_frame
	check(not FileAccess.file_exists(store.path_of(ProfileStore.Copy.PRIMARY)), "service: the old queued save was dropped")
	check(bool(gp.flush_now()) and not FileAccess.file_exists(store.path_of(ProfileStore.Copy.PRIMARY)),
		"service: flushing (as on exit) writes nothing back")
	_no_named_files(store, "service")
	_sentinels_intact(store, "service")
	check(int(gp.platform_requests) == platform_before, "service: no platform operation")
	# Restart: a new lease on a NEW store instance over the same folder.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": _reopen(store)})
	check(int(gp.load_status) == ProfileStore.LoadStatus.EMPTY and (gp.get_profile() as ProfileData).equals(profile),
		"service restart: the same fresh profile")
	gp.end_debug_lease()
	# A pending deletion found while loading is completed by the load.
	var pending = _fixture_store("service_pending")
	_seed_all(pending)
	_stage_raw(pending, [ProfileStore.PRIMARY_FILE, ProfileStore.BACKUP_FILE], true)
	gp.begin_debug_lease({"store": _reopen(pending)})
	check((gp.get_profile() as ProfileData).is_empty_progress(), "service pending: fresh profile after load")
	check(not FileAccess.file_exists(pending.erase_marker_path()), "service pending: the load completed the deletion")
	_no_named_files(pending, "service pending")
	gp.end_debug_lease()
	# Refusals keep everything.
	var kept = _fixture_store("service_refusals")
	_seed_all(kept)
	var kept_before := _snapshot(kept)
	gp.begin_debug_lease({"store": kept})
	var run: Object = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": false, "taint_reason": "erase_test"})
	check(bool(run.call("is_active")), "service: a (tainted) run is active")
	check(StringName(gp.erase_local_progress().result) == &"refused_context", "service: refused during a run")
	run.call("abandon")
	paused = true
	check(StringName(gp.erase_local_progress().result) == &"refused_context", "service: refused while paused")
	paused = false
	check(_snapshot(kept) == kept_before and (gp.get_profile() as ProfileData).get_counter(ProgressMetrics.RUNS_COMPLETED) == 7,
		"service refusals: files and progress kept")
	kept.fail_writes = true
	var failed: Dictionary = gp.erase_local_progress()
	kept.fail_writes = false
	check(StringName(failed.result) == &"failed" and not bool(failed.ok), "service: an I/O failure is reported")
	check(_snapshot(kept) == kept_before and (gp.get_profile() as ProfileData).get_counter(ProgressMetrics.RUNS_COMPLETED) == 7,
		"service failure: files and live progress kept")
	kept.write_raw(ProfileStore.TEMP_FILE, _foreign_text())
	var protected_before := _snapshot(kept)
	check(StringName(gp.erase_local_progress().result) == &"refused_protected", "service: a foreign file appearing later refuses")
	check(int(gp.state) == 3 and int(gp.load_status) == ProfileStore.LoadStatus.FOREIGN_OWNER, "service: now read-only like a load")
	check(StringName(gp.erase_local_progress().result) == &"refused_read_only", "service: read-only refuses")
	check(_snapshot(kept) == protected_before, "service protected: nothing changed")
	gp.end_debug_lease()
	gp.progress_erased.disconnect(on_erased)
	check(int(gp.erase_attempts) >= 6 and int(gp.erases_completed) >= 1, "service: diagnostics counted")
	session.selected_mode = saved_choices.mode
	session.selected_character = saved_choices.character
	session.selected_map_id = saved_choices.map
	session.selected_ultimates = saved_choices.ultimates


func _test_service_ambiguous_startup() -> void:
	# A normal GameProgress startup over "marker lost" leftovers (and over an
	# orphan staged file next to a valid profile): read-only fresh view, no
	# purge after the load, nothing written by flush, deletion or lease end.
	var gp: Node = root.get_node_or_null("/root/GameProgress")
	check(gp != null, "service ambiguous: autoload present")
	if gp == null:
		return
	for label: String in ["service marker lost", "service orphan"]:
		var store = _fixture_store(label.replace(" ", "_"))
		_seed_all(store)
		if label == "service marker lost":
			_stage_raw(store, [ProfileStore.PRIMARY_FILE, ProfileStore.BACKUP_FILE], false)
		else:
			store.write_raw(ProfileStore.ERASE_STAGED_PREFIX + ProfileStore.PRIMARY_FILE, "Zq#9 random unreadable text {")
		var before := _snapshot(store)
		gp.begin_debug_lease({"store": _reopen(store)})
		var profile: ProfileData = gp.get_profile()
		check(int(gp.load_status) == ProfileStore.LoadStatus.ERASE_AMBIGUOUS, "%s: load status ERASE_AMBIGUOUS" % label)
		check(bool(gp.is_read_only()) and int(gp.state) == 3, "%s: the service is read-only" % label)
		check(profile.is_empty_progress(), "%s: no possibly deleted progress is resurrected" % label)
		check(bool(gp.get_status().warning), "%s: the status screen warns" % label)
		check(_snapshot(store) == before, "%s: startup removed nothing" % label)
		gp.dirty = true
		gp.flush_now()
		gp.dirty = false
		await process_frame
		await process_frame
		check(_snapshot(store) == before, "%s: a flush wrote nothing" % label)
		check(StringName(gp.erase_local_progress().result) == &"refused_read_only", "%s: deletion refused" % label)
		check(_snapshot(store) == before, "%s: the refused deletion changed nothing" % label)
		gp.end_debug_lease()
		check(_snapshot(store) == before, "%s: every byte unchanged after the session" % label)
		_sentinels_intact(store, label)
