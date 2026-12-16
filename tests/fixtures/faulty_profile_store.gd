extends ProfileStore

# ---------------------------------------------------------------------------
# Test-only, DISK-backed ProfileStore with failure injection. It uses the
# real FileAccess/DirAccess primitives inside an isolated fixture folder
# below res://tests/output/ (ProfileStore refuses any other test root) and
# lets a suite simulate a crash or I/O error at a precise protocol step:
#
#   fail_writes          every temp write fails (disk full, permissions)
#   truncate_next_write  the next temp write stores only half of the text
#   fail_rename_call     the Nth rename from now on fails (1-based); with the
#                        save protocol, call 1 = primary -> backup rotation,
#                        call 2 = temp -> primary promotion
# Savegame deletion (ProfileStore ERASE):
#   fail_remove_call     the Nth remove from now on fails (1-based)
#   fail_remove_names    removing a file with one of these names always fails
#   fail_rename_names    renaming FROM a file with one of these names fails
#   link_paths           paths reported as a link / reparse point
#   read_only_paths      paths reported as read-only
#   swap_after_rename    target file name -> text written right after a
#                        successful rename to it (a file swapped in by
#                        another process during the transaction)
# Never referenced by production code. Not a model of any platform.
# ---------------------------------------------------------------------------

var fail_writes := false
var truncate_next_write := false
var fail_rename_call := -1
var rename_calls := 0
var fail_remove_call := -1
var remove_calls := 0
var fail_remove_names: PackedStringArray = PackedStringArray()
var fail_rename_names: PackedStringArray = PackedStringArray()
var link_paths: Dictionary = {}
var read_only_paths: Dictionary = {}
var swap_after_rename: Dictionary = {}


func _init(profile_owner: ProfileOwner = null, root_dir: String = "") -> void:
	super(profile_owner, root_dir)


func _write_text(path: String, text: String) -> Error:
	if fail_writes:
		return ERR_FILE_CANT_WRITE
	if truncate_next_write:
		truncate_next_write = false
		return super(path, text.substr(0, int(text.length() * 0.5)))
	return super(path, text)


func _rename(from_path: String, to_path: String) -> Error:
	rename_calls += 1
	if rename_calls == fail_rename_call or fail_rename_names.has(from_path.get_file()):
		return ERR_FILE_CANT_WRITE
	var error := super(from_path, to_path)
	if error == OK and swap_after_rename.has(to_path.get_file()):
		super._write_text(to_path, String(swap_after_rename[to_path.get_file()]))
	return error


func _remove(path: String) -> Error:
	if not _file_exists(path):
		return OK
	remove_calls += 1
	if remove_calls == fail_remove_call or fail_remove_names.has(path.get_file()):
		return ERR_FILE_CANT_WRITE
	return super(path)


func _is_link(path: String) -> bool:
	return link_paths.has(path) or super(path)


func _is_read_only(path: String) -> bool:
	return read_only_paths.has(path) or super(path)


func write_raw(file_name: String, text: String) -> void:
	# Seed a fixture file directly (bypassing the protocol).
	super._ensure_root()
	super._write_text(root.path_join(file_name), text)


func read_raw(file_name: String) -> String:
	var path := root.path_join(file_name)
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""


func wipe() -> void:
	# Delete every file in the fixture folder, then the folder itself.
	var absolute := ProjectSettings.globalize_path(root)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	for file_name in DirAccess.get_files_at(absolute):
		DirAccess.remove_absolute(absolute.path_join(file_name))
	DirAccess.remove_absolute(absolute)
