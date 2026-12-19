class_name SaveBackup
extends RefCounted

## Backup / restore of all player progress via a copy-paste code.
##
## Bundles every save file into a single versioned JSON blob, Base64-encoded so
## it's a plain-text string the player can copy out (export) and paste back
## (import). No file picker / native plugin required — works on every platform.
##
## Restore is destructive: it overwrites all current save files, then the
## caller must reload the autoloads (see reload_all_autoloads()).

## v2 adds the marketplace account identity so backups carry the online account.
## v3 compresses the JSON before Base64-encoding it (save files are repetitive
## text, so codes shrink dramatically). v2 codes still import.
const BACKUP_VERSION := 3

## Compressed (v3+) codes look like "PHO3:<raw_byte_size>:<base64 gzip bytes>".
## The raw size is needed by FileAccess decompression. Older codes are plain
## Base64 JSON with no prefix.
const COMPRESSED_PREFIX := "PHO3:"
const COMPRESSION_MODE := FileAccess.COMPRESSION_GZIP
## Upper bound on a decompressed backup, to reject garbage sizes safely.
const MAX_RAW_SIZE := 256 * 1024 * 1024

## All save files that make up "progress". Keys are stable identifiers stored
## in the backup; values are the user:// paths.
const SAVE_FILES := {
	"player": "user://player_save.cfg",
	"garden": "user://garden_save.cfg",
	"orchard": "user://orchard_save.cfg",
	## Workshop (Saw + Foundry): in-progress queues, hourglass usage, qty prefs.
	## Prestige LEVELS live in the player save; this is the Workshop's own state.
	"workshop": "user://workshop_save.cfg",
	"missions": "user://missions.cfg",
	"achievements": "user://achievements.cfg",
	## Marketplace online identity (device id + account handle). Folding it into
	## the backup means restoring on a new device re-links the same account.
	"marketplace_account": "user://marketplace_account.cfg",
	## Business District shop deposits/levels + slot assignments.
	"business": "user://business_save.cfg",
	## Personal Deep Mine (grid size, dig state, pending gems, Excavator unlock).
	"deep_mine": "user://deep_mine_save.cfg",
	## Luck level.
	"luck": "user://luck_save.cfg",
	## Which horse-bet / cup-prize payouts were already credited, so a restore
	## can't pay the same winnings twice.
	"horse_bets": "user://horse_bets.cfg",
	## Profile settings: which sections are shown to The Crowd + stable picks.
	"profile": "user://profile_save.cfg",
	## Bank of Pho COIN investments (token investments live on the server).
	"bank_investments": "user://bank_investments.cfg",
	## Houses (Carl's Construction) + hired farmers and their stockpile.
	"population": "user://population_save.cfg",
}

## Files that "Delete All Progress" must NOT touch. The online marketplace
## account (identity, token balance, active listings — all server-side, keyed by
## this local identity file) is intentionally preserved: a local wipe never
## erases online data. Players who want their online account/listings removed
## must contact the developer. These are still included in backup/restore above.
## horse_bets is also kept: it records which server-side bet/cup winnings were
## already credited, so wiping it would pay those winnings out again.
const DELETE_EXEMPT_KEYS := ["marketplace_account", "horse_bets"]


static func _record_error(op: String, err: String, data: Dictionary = {}, severity: String = "error") -> void:
	var ml := Engine.get_main_loop() as SceneTree
	if ml and ml.root.has_node("DebugRecorder"):
		ml.root.get_node("DebugRecorder").record_subsystem_error("SaveBackup", op, err, data, severity)


## Produces a Base64 backup code capturing all existing save files.
## Returns "" if nothing could be read.
static func export_code() -> String:
	var files: Dictionary = {}
	for key in SAVE_FILES:
		var path: String = SAVE_FILES[key]
		if not FileAccess.file_exists(path):
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			_record_error("export_code", "Could not read save file: %s" % path, {"key": key, "path": path, "err": FileAccess.get_open_error()}, "warn")
			continue
		files[key] = f.get_as_text()
		f.close()

	if files.is_empty():
		_record_error("export_code", "No save files found to export.", {}, "warn")
		return ""

	var payload := {
		"version": BACKUP_VERSION,
		"created": TrustedClock.now(),
		"files": files,
		"checksum": _checksum(files),
	}
	var raw: PackedByteArray = JSON.stringify(payload).to_utf8_buffer()
	var packed: PackedByteArray = raw.compress(COMPRESSION_MODE)
	return "%s%d:%s" % [COMPRESSED_PREFIX, raw.size(), Marshalls.raw_to_base64(packed)]


## Turns a pasted code back into the JSON text. Handles compressed v3 codes and
## legacy plain-Base64 (v1/v2) codes. Returns "" if it can't be decoded.
static func _decode_to_json(code: String) -> String:
	## Clipboards and chat apps sometimes insert line breaks or spaces.
	var cleaned := code.strip_edges().replace("\n", "").replace("\r", "").replace(" ", "")
	if cleaned.begins_with(COMPRESSED_PREFIX):
		var rest := cleaned.substr(COMPRESSED_PREFIX.length())
		var sep := rest.find(":")
		if sep <= 0:
			return ""
		var size_text := rest.substr(0, sep)
		if not size_text.is_valid_int():
			return ""
		var raw_size := int(size_text)
		if raw_size <= 0 or raw_size > MAX_RAW_SIZE:
			return ""
		var packed: PackedByteArray = Marshalls.base64_to_raw(rest.substr(sep + 1))
		if packed.is_empty():
			return ""
		var raw: PackedByteArray = packed.decompress(raw_size, COMPRESSION_MODE)
		if raw.size() != raw_size:
			return ""
		return raw.get_string_from_utf8()
	## Legacy uncompressed code.
	return Marshalls.base64_to_utf8(cleaned)


## SHA-256 hex digest of the files payload, used to detect a corrupted or
## truncated backup code on import.
static func _checksum(files: Dictionary) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	## Hash the file contents in a stable key order so the digest is reproducible.
	var keys := files.keys()
	keys.sort()
	for key in keys:
		ctx.update(str(key).to_utf8_buffer())
		ctx.update(str(files[key]).to_utf8_buffer())
	return ctx.finish().hex_encode()


## Restores save files from a backup code. Returns "" on success, or a
## human-readable error message on failure. On success the files are written
## but NOT yet loaded — call reload_all_autoloads() afterward.
static func import_code(code: String) -> String:
	var trimmed := code.strip_edges()
	if trimmed.is_empty():
		return "Paste a backup code first."

	var json_text := _decode_to_json(trimmed)
	if json_text == "":
		_record_error("import_code", "Invalid backup code (could not decode).", {}, "warn")
		return "Invalid backup code (could not decode). Make sure the whole code was pasted."

	var parsed = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		_record_error("import_code", "Invalid backup code (bad format).", {}, "warn")
		return "Invalid backup code (bad format)."

	var payload: Dictionary = parsed
	var version := int(payload.get("version", 0))
	if version <= 0 or version > BACKUP_VERSION:
		_record_error("import_code", "Unsupported backup version (%d)." % version, {"version": version}, "warn")
		return "Unsupported backup version (%d)." % version

	var files = payload.get("files", null)
	if not (files is Dictionary) or (files as Dictionary).is_empty():
		_record_error("import_code", "Backup contains no save data.", {}, "warn")
		return "Backup contains no save data."

	## Verify integrity: the embedded checksum must match the files payload.
	var expected := str(payload.get("checksum", ""))
	if expected == "":
		_record_error("import_code", "Backup code is missing its integrity checksum.", {}, "warn")
		return "Backup code is missing its integrity checksum."
	if _checksum(files) != expected:
		_record_error("import_code", "Backup code is corrupted (checksum mismatch).", {}, "warn")
		return "Backup code is corrupted (checksum mismatch)."

	## Only accept known keys; ignore anything unexpected.
	var to_write: Dictionary = {}
	for key in files:
		if SAVE_FILES.has(key) and files[key] is String:
			to_write[key] = files[key]

	if to_write.is_empty():
		_record_error("import_code", "Backup contains no recognizable save data.", {}, "warn")
		return "Backup contains no recognizable save data."

	## Write each recognized file. Player save is required to be present.
	if not to_write.has("player"):
		_record_error("import_code", "Backup is missing the main player save.", {}, "warn")
		return "Backup is missing the main player save."

	for key in to_write:
		var path: String = SAVE_FILES[key]
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			_record_error("import_code", "Could not write save file: %s" % path, {"key": key, "path": path, "err": FileAccess.get_open_error()}, "error")
			return "Could not write save file: %s" % path
		f.store_string(to_write[key])
		f.close()

	var ml := Engine.get_main_loop() as SceneTree
	if ml and ml.root.has_node("DebugRecorder"):
		ml.root.get_node("DebugRecorder").record_event(
			"save",
			"Imported backup code (%d files)" % to_write.size(),
			{"keys": to_write.keys()},
			"warn"
		)

	return ""


## Deletes ALL progress by overwriting every save file with a blank template,
## then reloading the autoloads. Each autoload's load_data() reads the empty
## (but valid) ConfigFile and falls back to its defaults, giving a clean slate.
## This avoids file-deletion quirks and guarantees in-memory state is reset.
## Irreversible unless the player has a backup code.
static func delete_all_progress() -> void:
	## Overwrite each save with an empty ConfigFile — EXCEPT the online account
	## identity, which is preserved so a local wipe never touches online data
	## (tokens, listings, account). Includes the Workshop (saw/foundry) save.
	for key in SAVE_FILES:
		if DELETE_EXEMPT_KEYS.has(key):
			continue
		var path: String = SAVE_FILES[key]
		var blank := ConfigFile.new()
		var err := blank.save(path)
		if err != OK:
			_record_error("delete_all_progress", "Failed to clear save file: %s" % path, {"key": key, "path": path, "err": err}, "error")
	## Clear the transient Android quick-resume state so a stale session can't
	## repopulate anything on the next launch.
	var quick := "user://quick_save.cfg"
	var blank_quick := ConfigFile.new()
	var quick_err := blank_quick.save(quick)
	if quick_err != OK:
		_record_error("delete_all_progress", "Failed to clear quick_save.cfg", {"path": quick, "err": quick_err}, "error")
	## Reload local autoloads from the blanked saves. The marketplace account is
	## intentionally left alone (its file was not touched, and we don't reload it)
	## so the player's online identity/tokens/listings remain intact.
	reload_all_autoloads(false)


## Reloads every local-progress autoload from the freshly written save files so
## the running game reflects restored/reset progress without an app restart.
## reload_marketplace: reload the online account identity too. Restore passes
## true (the backup may re-link a different account); delete passes false so the
## online account is never touched by a local wipe.
static func reload_all_autoloads(reload_marketplace: bool = true) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var root := tree.root if tree else null
	if root == null:
		return
	for name in ["PlayerData", "Garden", "Orchard", "Workshop", "MissionBoard",
			"Achievements", "BusinessDistrict", "DeepMine", "Luck"]:
		var node := root.get_node_or_null(name)
		if node != null and node.has_method("load_data"):
			node.load_data()
	## Horse-bet payout ledger (separate loader; clear first so a restore
	## replaces rather than merges it).
	var horses := (World.horse_racing if root.get_node_or_null("World") != null else null)
	if horses != null and horses.has_method("_load_applied_bets"):
		horses._applied_bet_ids.clear()
		if "_applied_prize_ids" in horses:
			horses._applied_prize_ids.clear()
		horses._load_applied_bets()
	## Marketplace identity uses reload_local() (not load_data()). Only reload it
	## when explicitly requested (restore) — never on a delete wipe.
	if reload_marketplace:
		var market := root.get_node_or_null("MarketplaceAccount")
		if market != null and market.has_method("reload_local"):
			market.reload_local()


## Returns true when SupabaseClient is available and configured for cloud backups.
static func is_cloud_available() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var root := tree.root if tree else null
	if root == null:
		return false
	var client := root.get_node_or_null("SupabaseClient")
	return client != null and client.is_configured()


## Returns true if the input looks like a short cloud backup code (PHO-XXXX-XXXX)
## rather than an offline compressed/Base64 payload.
static func is_short_cloud_code(code: String) -> bool:
	var cleaned := code.strip_edges().to_upper()
	return cleaned.begins_with("PHO-")


## Uploads the current save files to Supabase and returns
## {"ok": true, "code": "PHO-XXXX-XXXX"} or {"ok": false, "error": "..."}.
static func upload_cloud_backup() -> Dictionary:
	if not is_cloud_available():
		_record_error("upload_save_backup", "Cloud backup is unavailable (offline).", {}, "warn")
		return {"ok": false, "error": "Cloud backup is unavailable (offline)."}
	var payload := export_code()
	if payload == "":
		return {"ok": false, "error": "Nothing to export yet."}
	var body := {"p_payload": payload}
	var tree := Engine.get_main_loop() as SceneTree
	var market := tree.root.get_node_or_null("MarketplaceAccount") if tree and tree.root else null
	if market != null:
		body["p_account_id"] = str(market.account_id)
		body["p_username"] = str(market.username)
	var res: Dictionary = await SupabaseClient.request_json(
		"POST", "/rest/v1/rpc/upload_save_backup", body)
	if not res.get("ok", false):
		## SupabaseClient._finish_active already logged the HTTP/transport failure.
		return {"ok": false, "error": str(res.get("error", "Cloud upload failed."))}
	var data = res.get("data", {})
	if not (data is Dictionary) or not data.get("ok", false):
		var err := str(data.get("error", "Cloud upload failed.")) if data is Dictionary else "Cloud upload failed."
		_record_error("upload_save_backup", err, {"unexpected_type": not (data is Dictionary)}, "error")
		return {"ok": false, "error": err}
	return {"ok": true, "code": str(data.get("code", ""))}


## Downloads a cloud backup by its short code and imports it into local save files.
## Returns {"ok": true} or {"ok": false, "error": "..."}.
## Caller must call reload_all_autoloads() on success.
static func download_cloud_backup(code: String) -> Dictionary:
	if not is_cloud_available():
		_record_error("download_save_backup", "Cloud restore is unavailable (offline).", {}, "warn")
		return {"ok": false, "error": "Cloud restore is unavailable (offline)."}
	var res: Dictionary = await SupabaseClient.request_json(
		"POST", "/rest/v1/rpc/download_save_backup", {"p_code": code.strip_edges()})
	if not res.get("ok", false):
		## SupabaseClient._finish_active already logged the HTTP/transport failure.
		return {"ok": false, "error": str(res.get("error", "Cloud restore failed."))}
	var data = res.get("data", {})
	if not (data is Dictionary) or not data.get("ok", false):
		var err := str(data.get("error", "Backup code not found.")) if data is Dictionary else "Backup code not found."
		_record_error("download_save_backup", err, {"unexpected_type": not (data is Dictionary)}, "error")
		return {"ok": false, "error": err}
	var payload := str(data.get("payload", ""))
	var import_err := import_code(payload)
	if import_err != "":
		return {"ok": false, "error": import_err}
	return {"ok": true}
