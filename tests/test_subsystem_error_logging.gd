extends SceneTree

## Headless unit/integration tests for DebugRecorder.record_subsystem_error wiring
## across TrustedClock, SaveBackup, Profiles, DiscordBadges, and MoneyGun.

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _assert(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("  ✓ %s" % label)
	else:
		_failed += 1
		printerr("  ✗ %s" % label)


func _debug_recorder() -> Node:
	return root.get_node("DebugRecorder")


func _supabase() -> Node:
	return root.get_node("SupabaseClient")


func _marketplace_account() -> Node:
	return root.get_node("MarketplaceAccount")


func _trusted_clock() -> Node:
	return root.get_node("TrustedClock")


func _profiles() -> Node:
	return root.get_node("Profiles")


func _discord_badges() -> Node:
	return root.get_node("DiscordBadges")


func _clear_recorder() -> void:
	_debug_recorder().clear_log()


func _subsystem_entries(subsystem: String) -> Array:
	var out: Array = []
	for e in _debug_recorder().entries:
		var d: Dictionary = e.get("data", {})
		if str(d.get("subsystem", "")) == subsystem:
			out.append(e)
	return out


func _respond_next(status: int, payload: Variant) -> void:
	## Wait until SupabaseClient has an active request, then resolve it cleanly
	## without touching the network.
	var sb := _supabase()
	for _i in range(20):
		await process_frame
		if not sb._active.is_empty():
			var text := JSON.stringify(payload) if not (payload is String) else str(payload)
			sb._on_request_completed(
				HTTPRequest.RESULT_SUCCESS,
				status,
				PackedStringArray(),
				text.to_utf8_buffer()
			)
			return


func _run() -> void:
	print("\n========================================")
	print(" Subsystem Error Logging Tests")
	print("========================================")

	## Ensure user:// paths don't block; save original Supabase config.
	var sb := _supabase()
	var ma := _marketplace_account()
	var tc := _trusted_clock()
	var pr := _profiles()
	var db := _discord_badges()

	var orig_url: String = sb._url
	var orig_key: String = sb._anon_key
	var orig_acc: String = ma.account_id

	## 1. SaveBackup local & offline tests
	print("\nSaveBackup:")
	_clear_recorder()
	var imp_err := SaveBackup.import_code("not-valid-base64!!!")
	_assert(imp_err != "", "import_code returns error string on invalid code")
	_assert(_subsystem_entries("SaveBackup").size() == 1, "import_code records SaveBackup error")

	sb._url = ""
	sb._anon_key = ""
	_clear_recorder()
	var up_off: Dictionary = await SaveBackup.upload_cloud_backup()
	_assert(not up_off.get("ok", true) and "offline" in str(up_off.get("error", "")), "upload_cloud_backup preserves offline return")
	_assert(_subsystem_entries("SaveBackup").size() == 1, "upload_cloud_backup logs offline error")

	_clear_recorder()
	var dl_off: Dictionary = await SaveBackup.download_cloud_backup("PHO-TEST-0000")
	_assert(not dl_off.get("ok", true) and "offline" in str(dl_off.get("error", "")), "download_cloud_backup preserves offline return")
	_assert(_subsystem_entries("SaveBackup").size() == 1, "download_cloud_backup logs offline error")

	## Configured SupabaseClient for RPC / HTTP tests
	sb._url = "http://127.0.0.1:1"
	sb._anon_key = "test-anon-key"

	## SaveBackup RPC error & HTTP error (no duplicate)
	_clear_recorder()
	_respond_next(200, {"ok": false, "error": "not_found_on_server"})
	var dl_rpc: Dictionary = await SaveBackup.download_cloud_backup("PHO-MISS-0000")
	_assert(not dl_rpc.get("ok", true) and str(dl_rpc.get("error", "")) == "not_found_on_server", "download_cloud_backup preserves RPC error")
	_assert(_subsystem_entries("SaveBackup").size() == 1, "download_cloud_backup logs RPC error")

	_clear_recorder()
	_respond_next(500, {"message": "server down"})
	var dl_http: Dictionary = await SaveBackup.download_cloud_backup("PHO-HTTP-0500")
	_assert(not dl_http.get("ok", true), "download_cloud_backup returns ok=false on HTTP 500")
	_assert(_subsystem_entries("SaveBackup").is_empty(), "download_cloud_backup does NOT duplicate HTTP 500 error")

	## 2. TrustedClock tests
	print("\nTrustedClock:")
	sb._url = ""
	sb._anon_key = ""
	tc._syncing = false
	_clear_recorder()
	await tc.sync_now()
	_assert(not tc.is_synced(), "TrustedClock falls back when unconfigured")
	_assert(_subsystem_entries("TrustedClock").size() == 1, "TrustedClock logs unconfigured fallback")

	sb._url = "http://127.0.0.1:1"
	sb._anon_key = "test-anon-key"
	_clear_recorder()
	_respond_next(200, {"unexpected": true})
	await tc.sync_now()
	_assert(not tc.is_synced(), "TrustedClock falls back on unexpected response")
	_assert(_subsystem_entries("TrustedClock").size() == 1, "TrustedClock logs unexpected response")

	_clear_recorder()
	_respond_next(200, {"error": "clock_unavailable"})
	await tc.sync_now()
	_assert(_subsystem_entries("TrustedClock").size() == 1, "TrustedClock logs RPC error")

	_clear_recorder()
	_respond_next(500, {"message": "boom"})
	await tc.sync_now()
	_assert(_subsystem_entries("TrustedClock").is_empty(), "TrustedClock does NOT duplicate HTTP 500 error")

	## 3. Profiles tests
	print("\nProfiles:")
	sb._url = ""
	sb._anon_key = ""
	_clear_recorder()
	var pr_off: Dictionary = await pr.list_crowd("", "recent")
	_assert(not pr_off.get("ok", true) and str(pr_off.get("error", "")) == "offline", "Profiles.list_crowd preserves offline return")
	_assert(_subsystem_entries("Profiles").size() == 1, "Profiles.list_crowd logs offline warn")

	sb._url = "http://127.0.0.1:1"
	sb._anon_key = "test-anon-key"
	_clear_recorder()
	_respond_next(200, {"error": "rate_limited"})
	var pr_rpc: Dictionary = await pr.get_crowd_profile("acc-1")
	_assert(not pr_rpc.get("ok", true) and str(pr_rpc.get("error", "")) == "rate_limited", "Profiles.get_crowd_profile preserves RPC error")
	_assert(_subsystem_entries("Profiles").size() == 1, "Profiles.get_crowd_profile logs RPC error")

	_clear_recorder()
	_respond_next(200, {"wrong_key": 123})
	var pr_bad: Dictionary = await pr.get_crowd_profile("acc-1")
	_assert(not pr_bad.get("ok", true) and str(pr_bad.get("error", "")) == "not_found", "Profiles.get_crowd_profile preserves not_found return")
	_assert(_subsystem_entries("Profiles").size() == 1, "Profiles.get_crowd_profile logs unexpected response")

	_clear_recorder()
	_respond_next(500, {"message": "err"})
	var pr_http: Dictionary = await pr.list_crowd("", "recent")
	_assert(not pr_http.get("ok", true), "Profiles.list_crowd returns ok=false on HTTP 500")
	_assert(_subsystem_entries("Profiles").is_empty(), "Profiles.list_crowd does NOT duplicate HTTP 500 error")

	## 4. Badges (DiscordBadges) tests
	print("\nBadges:")
	ma.account_id = "test-account-id"
	sb._url = ""
	sb._anon_key = ""
	db._refreshing = false
	_clear_recorder()
	await db.refresh()
	_assert(_subsystem_entries("Badges").size() == 1, "DiscordBadges.refresh logs unconfigured warn")

	sb._url = "http://127.0.0.1:1"
	sb._anon_key = "test-anon-key"
	_clear_recorder()
	_respond_next(200, {"error": "badge_rpc_error"})
	await db.refresh()
	_assert(_subsystem_entries("Badges").size() == 1, "DiscordBadges.refresh logs RPC error")

	_clear_recorder()
	_respond_next(200, {"badges": "not-an-array"})
	await db.refresh()
	_assert(_subsystem_entries("Badges").size() == 1, "DiscordBadges.refresh logs unexpected response")

	_clear_recorder()
	_respond_next(500, {"message": "err"})
	await db.refresh()
	_assert(_subsystem_entries("Badges").is_empty(), "DiscordBadges.refresh does NOT duplicate HTTP 500 error")

	## 5. MoneyGun tests (both script copies)
	print("\nMoneyGun:")
	var mg_root = load("res://scripts/money_gun_data.gd").new()
	var mg_sub = load("res://scripts/money_gun/money_gun_data.gd").new()
	root.add_child(mg_root)
	root.add_child(mg_sub)

	for pair in [["root", mg_root], ["sub", mg_sub]]:
		var label: String = pair[0]
		var mg: Node = pair[1]

		sb._url = ""
		sb._anon_key = ""
		_clear_recorder()
		var mg_off: Dictionary = await mg.refresh()
		_assert(not mg_off.get("ok", true) and str(mg_off.get("error", "")) == "offline", "MoneyGun(%s).refresh preserves offline return" % label)
		_assert(_subsystem_entries("MoneyGun").size() == 1, "MoneyGun(%s).refresh logs offline warn" % label)

		sb._url = "http://127.0.0.1:1"
		sb._anon_key = "test-anon-key"
		_clear_recorder()
		_respond_next(200, {"error": "no_money_gun"})
		var mg_rpc: Dictionary = await mg.claim()
		_assert(not mg_rpc.get("ok", true) and str(mg_rpc.get("error", "")) == "no_money_gun", "MoneyGun(%s).claim preserves RPC error" % label)
		_assert(_subsystem_entries("MoneyGun").size() == 1, "MoneyGun(%s).claim logs RPC error" % label)

		_clear_recorder()
		_respond_next(200, [1, 2, 3])
		var mg_bad: Dictionary = await mg.refresh()
		_assert(mg_bad.get("ok", false), "MoneyGun(%s).refresh preserves return on non-dict data" % label)
		_assert(_subsystem_entries("MoneyGun").size() == 1, "MoneyGun(%s).refresh logs unexpected response" % label)

		_clear_recorder()
		_respond_next(500, {"message": "err"})
		var mg_http: Dictionary = await mg.claim()
		_assert(not mg_http.get("ok", true), "MoneyGun(%s).claim returns ok=false on HTTP 500" % label)
		_assert(_subsystem_entries("MoneyGun").is_empty(), "MoneyGun(%s).claim does NOT duplicate HTTP 500 error" % label)

	mg_root.queue_free()
	mg_sub.queue_free()

	## Restore globals
	sb._url = orig_url
	sb._anon_key = orig_key
	ma.account_id = orig_acc

	print("\n----------------------------------------")
	print(" Results: %d passed, %d failed, %d total" % [_passed, _failed, _passed + _failed])
	print("----------------------------------------")
	quit(1 if _failed > 0 else 0)
