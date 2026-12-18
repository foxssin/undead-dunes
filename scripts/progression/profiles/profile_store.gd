class_name ProfileStore
extends RefCounted

# ---------------------------------------------------------------------------
# ProfileStore: crash-tolerant persistence of ONE owner's ProfileData.
#
# FILES (all inside root, by default user://profiles/<profile_id>/)
#   profile.json              primary copy
#   profile.json.tmp          the next copy while it is being written
#   profile.backup.json       last-known-good copy (the previous primary)
#   profile.unreadable.N.json up to MAX_QUARANTINE unreadable files kept aside
#                             (N = 1..3) instead of being overwritten
# Nothing is created while loading. The folder and the first file appear
# only with the first save, i.e. after the player earned something.
#
# SAVE PROTOCOL (save_profile)
#   0. Preserve a recovered/newer valid temp as primary before reusing its
#      filename. A subsequent failed write must not erase the only good copy.
#   1. Write the whole JSON to the temp file, flush, close.
#   2. Read the temp file back and decode it. A short or damaged write is
#      deleted and the save fails; primary and backup are untouched.
#   3. Rotate: a VALID primary is renamed to the backup (an unreadable old
#      backup is quarantined first). An UNREADABLE primary is quarantined so
#      the good backup is never replaced by damaged data.
#   4. Promote: rename the temp file to the primary.
# Godot's rename may delete the target before moving on some platforms, so
# every step is designed for an interruption at ANY point:
#   after 1-2   primary (old) valid, temp (new) valid
#   after 3     no primary, backup (old) valid, temp (new) valid
#   after 4     primary (new) valid, backup (old) valid
# A failed step returns an error; the caller keeps the profile in memory and
# may retry. A file written by a NEWER game version or for ANOTHER owner is
# never replaced (save refuses).
#
# LOAD / RECOVERY (load_profile)
# Primary, temp and backup are classified independently (missing, valid,
# unreadable, newer schema, foreign owner). The valid copy with the highest
# revision wins (ties: primary, temp, backup), so a completed temp write
# from an interrupted save is recovered. Results:
#   EMPTY          no file at all: a fresh profile, nothing written
#   LOADED         the primary was the newest valid copy
#   RECOVERED      temp or backup was used (primary missing or unreadable)
#   UNREADABLE     files exist but none is readable: fresh profile; the
#                  damaged files are quarantined by the next save
#   FUTURE_SCHEMA  a newer game wrote a file here: read-only (the newest
#                  older copy, if any, is shown; nothing is ever saved)
#   FOREIGN_OWNER  a file belongs to another owner: read-only, fresh view
#   ERASE_PENDING  a confirmed deletion was interrupted: fresh profile; the
#                  remaining files are never read (see ERASE)
#   ERASE_AMBIGUOUS staged deletion files exist WITHOUT a verified marker:
#                  read-only fresh view; nothing is revived, purged or
#                  overwritten, every byte stays for manual recovery
#
# ERASE (erase_profile; "Delete Savegame" on the Title's Controls page)
# Scope: ONLY the local offline owner (kind "local", id "local", no account)
# or a well-formed platform account owner (profile id exactly
# "<kind>_<account>" as ProfileOwner.for_account derives it, e.g. a bound
# Steam profile), in exactly default_root() (or, in debug builds only, an
# isolated fixture folder below res://tests/output/). Any other owner or
# folder, even user://profiles/<other> with a local owner object, is refused. Every folder
# from user://profiles down and every named file must not be a symbolic link,
# junction or other reparse point (DirAccess.is_link). Only these EXACT names
# are touched, never a folder or any other file (settings live elsewhere):
#   profile.json, profile.json.tmp, profile.backup.json,
#   profile.unreadable.1-3.json             the artifacts (ARTIFACTS)
#   erasing.<artifact>                      the staged artifacts
#   profile.erase.json                      the deletion marker (intent)
# There is no other or legacy save location: schema-1 data lives in the same
# files and is migrated in memory by ProfileCodec.
# Protocol:
#   1. Preflight: refuse when any artifact or staged file is FUTURE or
#      FOREIGN, a newer/foreign marker exists, or a file is read-only.
#      Runs at the moment of the final confirmation, so a protected file that
#      appeared while the prompt was open is still found.
#   2. Intent: write the marker and verify it. Failure: nothing changed.
#   3. Stage: rename each artifact to its staged name (reversible). Each
#      staged file is classified again; a FUTURE/FOREIGN file swapped in
#      during the transaction, or a failed rename, ROLLS BACK (renames undone,
#      marker removed): nothing was deleted.
#   4. Purge: remove the staged files (and any original left over), then the
#      marker LAST.
# AUTHORITY: ONLY a strictly VALID marker authorizes removing anything
# automatically: exactly the keys format/version/kind/account/profile_id,
# string fields, format "profile_erase", a numeric version EXACTLY equal to
# ERASE_VERSION (1.5 is not 1), and exactly this store's owner. finish_pending_erase()
# refuses at entry (removes nothing) without one, then preflights scope,
# FUTURE/FOREIGN content and read-only files (originals, staged, marker).
# Recovery:
#   VALID marker            the deletion was committed: load reports
#                           ERASE_PENDING with a fresh profile (nothing from
#                           those files is shown or revived) and
#                           finish_pending_erase() / the next save completes 4
#   torn/missing marker,    step 2 never completed: ignored, the progress
#     no staged file        loads normally, nothing is deleted
#   torn/missing marker,    AMBIGUOUS (the marker may be lost, or the staged
#     any staged file       file is foreign debris): load reports
#                           ERASE_AMBIGUOUS, a fresh READ-ONLY view; no
#                           automatic purge, save or deletion, no file
#                           revived; every byte is left for manual recovery
# If a rollback itself fails, the deletion rolls FORWARD instead (purge), so
# disk and memory never disagree about whether progress still exists.
#
# OVERRIDABLE I/O PRIMITIVES
# _file_exists, _read_text, _write_text, _rename, _remove, _ensure_root,
# _is_link and _is_read_only are the only methods that touch the file system.
# MemoryProfileStore overrides them for leases; test fixtures override them
# to inject failures.
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

# New values are only appended, so existing ordinals stay stable.
enum LoadStatus { EMPTY, LOADED, RECOVERED, UNREADABLE, FUTURE_SCHEMA, FOREIGN_OWNER, ERASE_PENDING, ERASE_AMBIGUOUS }
enum Copy { PRIMARY, TEMP, BACKUP }
enum FileState { MISSING, VALID, UNREADABLE, FUTURE, FOREIGN }
# erase_profile() outcomes. ERASED_PENDING: progress is gone for this game
# (marker committed) but some file could not be removed yet; it is removed by
# the next load or save. REFUSED_*: nothing was changed.
enum EraseStatus { ERASED, ERASED_PENDING, FAILED, REFUSED_SCOPE, REFUSED_PROTECTED, REFUSED_READ_ONLY }

const PROFILES_ROOT := "user://profiles"
# Test suites may only use isolated fixture folders below tests/output/.
const TEST_ROOT := "res://tests/output"
const PRIMARY_FILE := "profile.json"
const TEMP_FILE := "profile.json.tmp"
const BACKUP_FILE := "profile.backup.json"
const QUARANTINE_FILE := "profile.unreadable.%d.json"
const MAX_QUARANTINE := 3
const MAX_BYTES := 262144
const ERASE_MARKER_FILE := "profile.erase.json"
const ERASE_STAGED_PREFIX := "erasing."
const ERASE_FORMAT := "profile_erase"
const ERASE_VERSION := 1

var owner: ProfileOwner
var root: String = ""
var root_valid := false
# English developer text describing the last failure (never shown to players).
var last_error := ""
# Diagnostics for tests and the debug inspector.
var saves: int = 0
var save_failures: int = 0
var quarantined: int = 0
var last_load: Dictionary = {}
var erases: int = 0
var erase_failures: int = 0
var erased_files: int = 0


func _init(profile_owner: ProfileOwner = null, root_dir: String = "") -> void:
	owner = profile_owner if profile_owner != null else ProfileOwner.local_owner()
	root = root_dir if not root_dir.is_empty() else default_root(owner)
	root_valid = is_safe_root(root)
	if not root_valid:
		last_error = "unsafe profile folder rejected"


static func default_root(profile_owner: ProfileOwner) -> String:
	return PROFILES_ROOT.path_join(profile_owner.profile_id)


static func is_safe_root(path: String) -> bool:
	# Only user://profiles/<id>[/<id>...] or an isolated test fixture folder
	# below res://tests/output/. Every segment must be a plain lowercase id,
	# so "..", drive letters, separators and dots can never escape the root.
	if path.contains("\\") or path.contains("..") or path.ends_with("/"):
		return false
	for prefix: String in [PROFILES_ROOT + "/", TEST_ROOT + "/"]:
		if not path.begins_with(prefix):
			continue
		var rest := path.trim_prefix(prefix)
		if rest.is_empty():
			return false
		for part in rest.split("/"):
			if not ProfileOwner.is_valid_profile_id(part):
				return false
		return true
	return false


func path_of(copy: Copy) -> String:
	match copy:
		Copy.TEMP:
			return root.path_join(TEMP_FILE)
		Copy.BACKUP:
			return root.path_join(BACKUP_FILE)
	return root.path_join(PRIMARY_FILE)


func quarantine_path(slot: int) -> String:
	return root.path_join(QUARANTINE_FILE % slot)


# --------------------------------------------------------------------- load --

func load_profile() -> Dictionary:
	# Returns {"status": LoadStatus, "profile": ProfileData (never null),
	#          "source": Copy or -1, "rejected": int, "notes": PackedStringArray}.
	# Reading never creates, renames or deletes anything.
	var notes := PackedStringArray()
	var result := {"status": LoadStatus.EMPTY, "profile": ProfileData.create(owner), "source": -1,
		"rejected": 0, "notes": notes}
	if not root_valid:
		notes.append(last_error)
		result.notes = notes
		last_load = result
		return result
	var best: Dictionary = {}
	var best_copy := -1
	var any_file := false
	var future := false
	var foreign := false
	for copy: Copy in [Copy.PRIMARY, Copy.TEMP, Copy.BACKUP]:
		var info := classify(path_of(copy))
		var state := int(info.state)
		if state != FileState.MISSING:
			any_file = true
		if not String(info.reason).is_empty():
			notes.append("%s: %s" % [Copy.keys()[copy], info.reason])
		match state:
			FileState.FUTURE:
				future = true
			FileState.FOREIGN:
				foreign = true
			FileState.VALID:
				if best.is_empty() or int(info.revision) > int(best.revision):
					best = info
					best_copy = copy
	# ERASE: a committed (VALID marker) or ambiguous (staged files without a
	# verified marker) deletion hides every artifact: nothing is revived.
	# Its marker and staged files are still checked for protected content.
	var erase_pending := false
	var erase_ambiguous := false
	var erase_hidden := false
	if _erase_identity_ok():
		var marker := classify_erase_marker()
		if marker == FileState.FUTURE or marker == FileState.FOREIGN:
			future = future or marker == FileState.FUTURE
			foreign = foreign or marker == FileState.FOREIGN
			erase_hidden = true
		elif marker == FileState.VALID:
			erase_pending = true
			erase_hidden = true
		elif has_staged_file():
			erase_ambiguous = true
			erase_hidden = true
		if erase_pending:
			notes.append("a confirmed deletion is pending")
		elif erase_ambiguous:
			notes.append("staged deletion files without a verified marker are kept read-only")
		if erase_hidden:
			for file_name in erase_artifact_names():
				var staged_state := int(classify(staged_path(file_name)).state)
				future = future or staged_state == FileState.FUTURE
				foreign = foreign or staged_state == FileState.FOREIGN
	if future:
		result.status = LoadStatus.FUTURE_SCHEMA
		if not best.is_empty() and not erase_hidden:
			result.profile = best.profile
			result.source = best_copy
			result.rejected = best.rejected
	elif foreign:
		result.status = LoadStatus.FOREIGN_OWNER
	elif erase_ambiguous:
		result.status = LoadStatus.ERASE_AMBIGUOUS
	elif erase_pending:
		result.status = LoadStatus.ERASE_PENDING
	elif best.is_empty():
		result.status = LoadStatus.UNREADABLE if any_file else LoadStatus.EMPTY
	else:
		result.status = LoadStatus.LOADED if best_copy == Copy.PRIMARY else LoadStatus.RECOVERED
		result.profile = best.profile
		result.source = best_copy
		result.rejected = best.rejected
	result.notes = notes
	last_load = result
	return result


func classify(path: String) -> Dictionary:
	# {"state": FileState, "profile": ProfileData or null, "revision": int,
	#  "rejected": int, "reason": String}
	var info := {"state": FileState.MISSING, "profile": null, "revision": -1, "rejected": 0, "reason": ""}
	if not _file_exists(path):
		return info
	var read := _read_text(path)
	if not bool(read.get("ok", false)):
		info.state = FileState.UNREADABLE
		info.reason = String(read.get("reason", "unreadable"))
		return info
	var decoded := ProfileCodec.decode(String(read.get("text", "")), owner)
	info.revision = int(decoded.revision)
	info.reason = String(decoded.reason)
	match int(decoded.status):
		ProfileCodec.Status.OK:
			info.state = FileState.VALID
			info.profile = decoded.profile
			info.rejected = int(decoded.rejected)
		ProfileCodec.Status.FUTURE_SCHEMA:
			info.state = FileState.FUTURE
		ProfileCodec.Status.FOREIGN_OWNER:
			info.state = FileState.FOREIGN
		_:
			info.state = FileState.UNREADABLE
	return info


# --------------------------------------------------------------------- save --

func save_profile(profile: ProfileData) -> Error:
	if not root_valid:
		return _fail(ERR_FILE_BAD_PATH, last_error)
	if profile == null or not profile.belongs_to(owner):
		return _fail(ERR_UNAUTHORIZED, "profile owner does not match this store")
	var text := ProfileCodec.encode(profile)
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return _fail(ERR_OUT_OF_MEMORY, "profile exceeds %d bytes" % MAX_BYTES)
	var error := _ensure_root()
	if error != OK:
		return _fail(error, "cannot create the profile folder")
	# ERASE: a committed deletion is completed BEFORE anything new is written,
	# so the new copy can never sit next to (or rotate in) deleted progress.
	# Staged files without a verified marker are ambiguous: never purged and
	# never overwritten, so the save is refused (the state is read-only).
	if _erase_identity_ok():
		var marker := classify_erase_marker()
		if marker == FileState.FUTURE or marker == FileState.FOREIGN:
			return _fail(ERR_UNAUTHORIZED, "a newer or foreign deletion marker is protected")
		if marker == FileState.VALID:
			error = finish_pending_erase()
			if error != OK:
				return _fail(error, "a pending profile deletion could not be completed")
		elif has_staged_file():
			return _fail(ERR_UNAUTHORIZED, "staged deletion files without a verified marker are kept for recovery")
	var primary_path := path_of(Copy.PRIMARY)
	var temp_path := path_of(Copy.TEMP)
	var backup_path := path_of(Copy.BACKUP)
	# Never replace data this version cannot interpret.
	var primary := classify(primary_path)
	var backup := classify(backup_path)
	var temp_before := classify(temp_path)
	for info: Dictionary in [primary, backup, temp_before]:
		var state := int(info.state)
		if state == FileState.FUTURE or state == FileState.FOREIGN:
			return _fail(ERR_UNAUTHORIZED, "a newer or foreign profile file is protected")
	# Recovery may have loaded the ONLY/latest valid copy from temp. Preserve
	# it durably before a new write can truncate that filename or remove it
	# after an I/O failure. A failed promotion leaves temp available to recover.
	if int(temp_before.state) == FileState.VALID and (int(primary.state) != FileState.VALID \
			or int(temp_before.revision) > int(primary.revision)):
		if int(primary.state) == FileState.UNREADABLE:
			error = _quarantine(primary_path)
			if error != OK:
				return _fail(error, "cannot preserve the unreadable primary before recovery")
		error = _rename(temp_path, primary_path)
		if error != OK:
			return _fail(error, "cannot preserve the recovered temporary copy")
		primary = temp_before
	# 1-2. Write and verify the next copy.
	error = _write_text(temp_path, text)
	if error != OK:
		_remove(temp_path)
		return _fail(error, "writing the temporary copy failed")
	var written := classify(temp_path)
	if int(written.state) != FileState.VALID or int(written.rejected) != 0 \
			or not (written.profile as ProfileData).equals(profile):
		_remove(temp_path)
		return _fail(ERR_FILE_CORRUPT, "the temporary copy did not verify")
	# 3. Rotate the previous copy into the backup slot.
	if int(primary.state) == FileState.VALID:
		if int(backup.state) == FileState.UNREADABLE:
			error = _quarantine(backup_path)
			if error != OK:
				return _fail(error, "the unreadable backup could not be kept aside")
		error = _rename(primary_path, backup_path)
		if error != OK:
			return _fail(error, "moving the previous copy to the backup failed")
	elif int(primary.state) == FileState.UNREADABLE:
		error = _quarantine(primary_path)
		if error != OK:
			return _fail(error, "the unreadable primary could not be kept aside")
	# 4. Promote the verified copy.
	error = _rename(temp_path, primary_path)
	if error != OK:
		return _fail(error, "promoting the new copy failed")
	saves += 1
	last_error = ""
	return OK


func has_any_file() -> bool:
	for copy: Copy in [Copy.PRIMARY, Copy.TEMP, Copy.BACKUP]:
		if _file_exists(path_of(copy)):
			return true
	return false


# -------------------------------------------------------------------- erase --

static func erase_artifact_names() -> PackedStringArray:
	# The exact file names a deletion removes (staged twins aside).
	var names := PackedStringArray([PRIMARY_FILE, TEMP_FILE, BACKUP_FILE])
	for slot in range(1, MAX_QUARANTINE + 1):
		names.append(QUARANTINE_FILE % slot)
	return names


func erase_marker_path() -> String:
	return root.path_join(ERASE_MARKER_FILE)


func staged_path(file_name: String) -> String:
	return root.path_join(ERASE_STAGED_PREFIX + file_name)


func _erase_identity_ok() -> bool:
	# No I/O: the local offline owner, or a well-formed platform account owner
	# exactly as ProfileOwner.for_account() derives it (a bound Steam
	# profile), in exactly its own folder (or, in debug builds, an isolated
	# fixture folder). Never another owner's folder, never
	# user://profiles/<other>, even with a local owner object.
	if not root_valid or owner == null:
		return false
	if owner.is_local():
		if owner.profile_id != ProfileOwner.LOCAL_PROFILE_ID or not owner.account.is_empty():
			return false
	else:
		var expected := ProfileOwner.for_account(owner.kind, owner.account)
		if expected == null or expected.profile_id != owner.profile_id:
			return false
	if root == default_root(owner):
		return true
	return OS.is_debug_build() and root.begins_with(TEST_ROOT + "/")


func erase_scope_problem() -> String:
	# Developer text; empty when this store may erase.
	if not root_valid:
		return "unsafe profile folder rejected"
	if not _erase_identity_ok():
		return "only the session owner's profile in its own folder can be erased"
	for path in _scope_chain():
		if _is_link(path):
			return "the profile path is redirected (link or reparse point)"
	return ""


func _scope_chain() -> PackedStringArray:
	# Every folder from the storage base down to root, then every exact name
	# a deletion may touch. The user:// base itself is the platform's data
	# folder and is not judged here.
	var base := PROFILES_ROOT if root.begins_with(PROFILES_ROOT + "/") else TEST_ROOT
	var chain := PackedStringArray([base])
	var current := base
	for part in root.trim_prefix(base + "/").split("/"):
		current = current.path_join(part)
		chain.append(current)
	chain.append(erase_marker_path())
	for file_name in erase_artifact_names():
		chain.append(root.path_join(file_name))
		chain.append(staged_path(file_name))
	return chain


func classify_erase_marker() -> FileState:
	var path := erase_marker_path()
	if not _file_exists(path):
		return FileState.MISSING
	var read := _read_text(path)
	if not bool(read.get("ok", false)):
		return FileState.UNREADABLE
	var json := JSON.new()
	if json.parse(String(read.get("text", ""))) != OK or not (json.data is Dictionary):
		return FileState.UNREADABLE
	# Strict: no conversion may turn a damaged marker into an authority.
	var data: Dictionary = json.data
	var format: Variant = data.get("format", null)
	var version: Variant = data.get("version", null)
	if not (format is String) or format != ERASE_FORMAT:
		return FileState.UNREADABLE
	if not (version is float or version is int):
		return FileState.UNREADABLE
	var number := float(version)
	if is_nan(number) or is_inf(number) or number != floorf(number):
		# A fractional version (1.5) is never truncated to a valid one.
		return FileState.UNREADABLE
	if number > float(ERASE_VERSION):
		return FileState.FUTURE
	if number != float(ERASE_VERSION):
		return FileState.UNREADABLE
	var expected := ["format", "version", "kind", "account", "profile_id"]
	if data.size() != expected.size():
		return FileState.UNREADABLE
	for key: String in expected:
		if not data.has(key):
			return FileState.UNREADABLE
	for key: String in ["kind", "account", "profile_id"]:
		if not (data[key] is String):
			return FileState.UNREADABLE
	if not owner.matches(String(data["kind"]), String(data["account"])) or String(data["profile_id"]) != owner.profile_id:
		return FileState.FOREIGN
	return FileState.VALID


func is_erase_pending() -> bool:
	# A committed deletion: ONLY a strictly VALID marker. Staged files alone
	# never authorize anything (see is_erase_ambiguous).
	if not _erase_identity_ok():
		return false
	return classify_erase_marker() == FileState.VALID


func is_erase_ambiguous() -> bool:
	# Staged files without a verified marker (torn or missing): kept read-only.
	if not _erase_identity_ok():
		return false
	var marker := classify_erase_marker()
	return (marker == FileState.MISSING or marker == FileState.UNREADABLE) and has_staged_file()


func has_staged_file() -> bool:
	for file_name in erase_artifact_names():
		if _file_exists(staged_path(file_name)):
			return true
	return false


func erase_profile() -> Dictionary:
	# Deletes this owner's profile progress (see ERASE). Returns
	# {"status": EraseStatus, "reason": developer text, "removed": int}.
	var removed_before := erased_files
	var problem := erase_scope_problem()
	if not problem.is_empty():
		return _erase_result(EraseStatus.REFUSED_SCOPE, problem, removed_before)
	# 1. Preflight, evaluated NOW (the final confirmation), never earlier.
	var marker := classify_erase_marker()
	if marker == FileState.FUTURE or marker == FileState.FOREIGN:
		return _erase_result(EraseStatus.REFUSED_PROTECTED, "a newer or foreign deletion marker is protected", removed_before)
	if marker != FileState.VALID and has_staged_file():
		# Ambiguous leftovers are kept byte-identical for manual recovery.
		return _erase_result(EraseStatus.REFUSED_PROTECTED, "staged deletion files without a verified marker are kept", removed_before)
	var originals := PackedStringArray()
	var present := PackedStringArray()
	for file_name in erase_artifact_names():
		if _file_exists(root.path_join(file_name)):
			originals.append(file_name)
			present.append(root.path_join(file_name))
		if _file_exists(staged_path(file_name)):
			present.append(staged_path(file_name))
	for path in present:
		var state := int(classify(path).state)
		if state == FileState.FUTURE or state == FileState.FOREIGN:
			return _erase_result(EraseStatus.REFUSED_PROTECTED, "a newer or foreign profile file is protected", removed_before)
	if marker != FileState.MISSING:
		present.append(erase_marker_path())
	for path in present:
		if _is_read_only(path):
			return _erase_result(EraseStatus.REFUSED_READ_ONLY, "a profile file is read-only", removed_before)
	if is_erase_pending():
		# An earlier confirmed deletion was interrupted: complete it.
		var resumed := finish_pending_erase()
		return _erase_result(EraseStatus.ERASED if resumed == OK else EraseStatus.ERASED_PENDING, last_error, removed_before)
	if originals.is_empty():
		# Nothing was ever saved. A torn marker (step 2 never completed) is
		# only tidied; it never meant anything.
		if marker == FileState.UNREADABLE:
			_remove(erase_marker_path())
		return _erase_result(EraseStatus.ERASED, "", removed_before)
	# 2. Durable intent.
	var error := _write_text(erase_marker_path(), _erase_marker_text())
	if error == OK and classify_erase_marker() != FileState.VALID:
		error = ERR_FILE_CORRUPT
	if error != OK:
		_remove(erase_marker_path())
		_erase_error(error, "the deletion marker could not be written")
		return _erase_result(EraseStatus.FAILED, last_error, removed_before)
	# 3. Stage every artifact (reversible).
	var staged := PackedStringArray()
	for file_name in originals:
		error = _rename(root.path_join(file_name), staged_path(file_name))
		var swapped := false
		if error == OK:
			staged.append(file_name)
			var state := int(classify(staged_path(file_name)).state)
			swapped = state == FileState.FUTURE or state == FileState.FOREIGN
		if error == OK and not swapped:
			continue
		var reason := "a newer or foreign file appeared during the deletion" if swapped \
			else "staging %s failed (%s)" % [file_name, error_string(error)]
		if _rollback_erase(staged):
			_erase_error(ERR_UNAUTHORIZED if swapped else error, reason)
			return _erase_result(EraseStatus.REFUSED_PROTECTED if swapped else EraseStatus.FAILED, last_error, removed_before)
		# The rollback failed too: the marker stays committed, so roll FORWARD
		# (a protected file is still never removed; finish refuses it).
		var forward := finish_pending_erase()
		return _erase_result(EraseStatus.ERASED if forward == OK else EraseStatus.ERASED_PENDING, last_error, removed_before)
	# 4. Purge, marker last.
	error = finish_pending_erase()
	return _erase_result(EraseStatus.ERASED if error == OK else EraseStatus.ERASED_PENDING, last_error, removed_before)


func finish_pending_erase() -> Error:
	# Step 4 of ERASE, also the recovery of an interrupted deletion. Removes
	# NOTHING unless every gate passes, in this order: the scope is safe, a
	# strictly VALID marker of this owner authorizes it (a plain profile, an
	# orphan staged file, a torn, fractional or foreign marker never does),
	# no named file is FUTURE or FOREIGN and none (originals, staged, marker)
	# is read-only. The marker is removed last, so an interruption resumes.
	var problem := erase_scope_problem()
	if not problem.is_empty():
		return _erase_error(ERR_UNAUTHORIZED, problem)
	var marker := classify_erase_marker()
	if marker == FileState.FUTURE or marker == FileState.FOREIGN:
		return _erase_error(ERR_UNAUTHORIZED, "a newer or foreign deletion marker is protected")
	if marker != FileState.VALID:
		return _erase_error(ERR_UNAUTHORIZED, "no verified deletion marker authorizes removing profile files")
	var present := PackedStringArray()
	for file_name in erase_artifact_names():
		for path: String in [staged_path(file_name), root.path_join(file_name)]:
			if not _file_exists(path):
				continue
			var state := int(classify(path).state)
			if state == FileState.FUTURE or state == FileState.FOREIGN:
				return _erase_error(ERR_UNAUTHORIZED, "a newer or foreign profile file is protected")
			present.append(path)
	for path in present + PackedStringArray([erase_marker_path()]):
		if _is_read_only(path):
			return _erase_error(ERR_FILE_NO_PERMISSION, "a profile file is read-only")
	var first_error := OK
	for path in present:
		var error := _remove(path)
		if error == OK:
			erased_files += 1
		elif first_error == OK:
			first_error = error
	if first_error != OK:
		return _erase_error(first_error, "a profile file could not be removed")
	var marker_error := _remove(erase_marker_path())
	if marker_error != OK:
		return _erase_error(marker_error, "the deletion marker could not be removed")
	last_error = ""
	return OK


func _rollback_erase(staged: PackedStringArray) -> bool:
	# Undo step 3 in reverse order, then withdraw the intent. False when any
	# part failed (the caller then rolls forward).
	var ok := true
	for index in range(staged.size() - 1, -1, -1):
		var file_name := staged[index]
		if _rename(staged_path(file_name), root.path_join(file_name)) != OK:
			ok = false
	if ok:
		ok = _remove(erase_marker_path()) == OK
	return ok


func _erase_marker_text() -> String:
	return JSON.stringify({"format": ERASE_FORMAT, "version": ERASE_VERSION, "kind": owner.kind,
		"account": owner.account, "profile_id": owner.profile_id}, "", true)


func _erase_error(error: Error, reason: String) -> Error:
	erase_failures += 1
	last_error = "%s (%s)" % [reason, error_string(error)]
	return error


func _erase_result(status: EraseStatus, reason: String, removed_before: int) -> Dictionary:
	if status == EraseStatus.ERASED or status == EraseStatus.ERASED_PENDING:
		erases += 1
	elif reason != last_error:
		last_error = reason
	return {"status": status, "reason": reason, "removed": erased_files - removed_before}


func _quarantine(path: String) -> Error:
	# Keep the first MAX_QUARANTINE unreadable files for manual recovery.
	# When every slot is taken the newest unreadable file is removed.
	for slot in range(1, MAX_QUARANTINE + 1):
		var target := quarantine_path(slot)
		if not _file_exists(target):
			var error := _rename(path, target)
			if error == OK:
				quarantined += 1
			return error
	return _remove(path)


func _fail(error: Error, reason: String) -> Error:
	save_failures += 1
	last_error = "%s (%s)" % [reason, error_string(error)]
	return error


# ------------------------------------------------------- I/O primitives --

func _file_exists(path: String) -> bool:
	return FileAccess.file_exists(path)


func _read_text(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "reason": "cannot open (%s)" % error_string(FileAccess.get_open_error())}
	var length := file.get_length()
	if length > MAX_BYTES:
		file.close()
		return {"ok": false, "reason": "oversized (%d bytes)" % length}
	var bytes := file.get_buffer(length)
	file.close()
	if bytes.size() != length:
		return {"ok": false, "reason": "short read"}
	return {"ok": true, "text": bytes.get_string_from_utf8()}


func _write_text(path: String, text: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	return OK if error == OK or error == ERR_FILE_EOF else error


func _rename(from_path: String, to_path: String) -> Error:
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(from_path), ProjectSettings.globalize_path(to_path))


func _remove(path: String) -> Error:
	if not _file_exists(path):
		return OK
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _ensure_root() -> Error:
	var absolute := ProjectSettings.globalize_path(root)
	if DirAccess.dir_exists_absolute(absolute):
		return OK
	return DirAccess.make_dir_recursive_absolute(absolute)


func _is_link(path: String) -> bool:
	# A symbolic link, junction or other reparse point (Godot reports all of
	# them through DirAccess.is_link). A missing path is not a link.
	var absolute := ProjectSettings.globalize_path(path)
	var parent := DirAccess.open(absolute.get_base_dir())
	return parent != null and parent.is_link(absolute.get_file())


func _is_read_only(path: String) -> bool:
	return FileAccess.file_exists(path) and FileAccess.get_read_only_attribute(path)
