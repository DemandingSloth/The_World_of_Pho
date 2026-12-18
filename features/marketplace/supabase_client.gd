extends Node

## Autoload: SupabaseClient
## Thin networking layer for the online player marketplace. Wraps HTTPRequest
## with a serial request queue, JSON encode/decode, timeout + error handling,
## and an online/offline status signal.
##
## Config (URL + publishable key) comes from SupabaseConfigDefaults, a committed
## script that always ships in exports. Only the client-safe publishable key
## lives there; the secret/service_role key must NEVER be in the client.
##
## Usage:
##   var res := await SupabaseClient.request_json("GET", "/rest/v1/", {})
##   if res.ok: use res.data  else: show res.error
##
## Results are plain Dictionaries: { ok: bool, status: int, data: Variant, error: String }

const REQUEST_TIMEOUT := 15.0  ## seconds per request

## Emitted after any request completes, reflecting reachability. UI can gate the
## online tab on this. true = last request reached the server; false = offline.
signal online_status_changed(online: bool)

var _url: String = ""
var _anon_key: String = ""
var _http: HTTPRequest = null

## Serial queue: only one in-flight request at a time (Supabase calls are cheap
## and this keeps ordering + error handling simple). Each entry is a Dictionary
## describing the request plus a resume Callable.
var _queue: Array = []
var _busy := false

## Cached reachability from the most recent completed request. null = unknown yet.
var _online: Variant = null


func _ready() -> void:
	_load_config()
	_http = HTTPRequest.new()
	_http.timeout = REQUEST_TIMEOUT
	if OS.get_name() == "Web":
		_http.accept_gzip = false
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)


## ── Config ──────────────────────────────────────────────────────

func _load_config() -> void:
	## Single source of truth: the committed SupabaseConfigDefaults script, which
	## Godot always packs into every export (unlike a loose .cfg). Only the
	## publishable/anon key lives here — it's client-safe by design; security is
	## enforced server-side by Row Level Security.
	_url = SupabaseConfigDefaults.URL.strip_edges().rstrip("/")
	_anon_key = SupabaseConfigDefaults.ANON_KEY.strip_edges()
	if _url == "" or _anon_key == "":
		push_warning("SupabaseClient: URL/key not set in SupabaseConfigDefaults.")


## True if a URL + key are configured (does not imply reachability).
func is_configured() -> bool:
	return _url != "" and _anon_key != ""


## Last known reachability. Returns false until a request has succeeded at least
## once. Use for gating UI; it reflects the most recent request's outcome.
func is_online() -> bool:
	return _online == true


## Debug-only: short description of what config actually loaded, for diagnosing
## packaging issues on device (e.g. "url=set key=set" vs "url=EMPTY key=EMPTY").
func debug_status() -> String:
	var url_state := "set(%d)" % _url.length() if _url != "" else "EMPTY"
	var key_state := "set(%d)" % _anon_key.length() if _anon_key != "" else "EMPTY"
	return "url=%s key=%s" % [url_state, key_state]


## ── Public API ──────────────────────────────────────────────────

## Lightweight connectivity check. Uses the Auth health endpoint, which accepts
## the publishable/anon key and doesn't require any tables to exist. (The REST
## root /rest/v1/ can reject the newer sb_publishable_ keys, so we avoid it.)
func ping() -> Dictionary:
	return await request_json("GET", "/auth/v1/health", {})


## Performs an async JSON request. `path` is appended to the project URL (start
## with "/"). `body` is JSON-encoded for non-GET requests. `extra_headers` may
## add per-call headers (e.g. Prefer). Returns:
##   { ok: bool, status: int, data: Variant, error: String }
## Await this call. Requests are queued and run one at a time.
func request_json(method: String, path: String, body: Variant = null, extra_headers: Array = []) -> Dictionary:
	if not is_configured():
		return {"ok": false, "status": 0, "data": null,
			"error": "Marketplace not configured (SupabaseConfigDefaults empty)."}

	## Suspend until this request's turn comes up and it completes.
	var entry := {
		"method": method,
		"path": path,
		"body": body,
		"extra_headers": extra_headers,
		"result": {},
		"done": false,
	}
	_queue.append(entry)
	_pump()
	## Busy-wait cooperatively on the SceneTree until this entry finishes.
	while not entry["done"]:
		await get_tree().process_frame
	return entry["result"]


## Performs a Supabase RPC POST call (`/rest/v1/rpc/<fn>`), checks
## `is_configured()` and `data.has("error")`, and logs unconfigured states and
## RPC-level errors to DebugRecorder (HTTP/transport failures are already logged
## by `request_json` via `_finish_active`).
## Returns:
##   { ok: true, data: Variant }
##   { ok: false, error: String, ... }
func call_rpc(subsystem: String, fn: String, body: Variant = null) -> Dictionary:
	if not is_configured():
		if has_node("/root/DebugRecorder"):
			DebugRecorder.record_subsystem_error(subsystem, fn, "SupabaseClient not configured.", {}, "warn")
		return {"ok": false, "error": "offline"}
	var res := await request_json("POST", "/rest/v1/rpc/%s" % fn, body)
	if not res.get("ok", false):
		return res
	var data = res.get("data", null)
	if data is Dictionary and data.has("error"):
		var err_code := str(data["error"])
		if has_node("/root/DebugRecorder"):
			DebugRecorder.record_subsystem_error(subsystem, fn, err_code, {"code": err_code}, "error")
		return {"ok": false, "error": err_code, "data": data}
	return {"ok": true, "data": data}


## ── Internal request pump ───────────────────────────────────────

var _active: Dictionary = {}

func _pump() -> void:
	if _busy or _queue.is_empty():
		return
	_busy = true
	_active = _queue.pop_front()

	var headers := PackedStringArray([
		"apikey: %s" % _anon_key,
		"Authorization: Bearer %s" % _anon_key,
		"Content-Type: application/json",
		"Accept: application/json",
	])
	for h in _active.get("extra_headers", []):
		headers.append(str(h))

	var method_enum := _method_enum(str(_active["method"]))
	var body_str := ""
	if _active.get("body") != null:
		body_str = JSON.stringify(_active["body"])

	var full_url: String = _url + str(_active["path"])
	if OS.get_name() == "Web":
		_web_fetch(full_url, str(_active["method"]), headers, body_str)
		return

	var err := _http.request(full_url, headers, method_enum, body_str)
	if err != OK:
		## Couldn't even start the request (bad URL, busy, etc.).
		_finish_active({
			"ok": false, "status": 0, "data": null,
			"error": "Request could not be started (err %d)." % err,
		}, false)


func _on_request_completed(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _active.is_empty():
		return

	## Transport-level failure (no connection, timeout, DNS, etc.).
	if result != HTTPRequest.RESULT_SUCCESS:
		_finish_active({
			"ok": false, "status": 0, "data": null,
			"error": "Network error (result %d). Check your connection." % result,
		}, false)
		return

	## Parse JSON body (may be empty for some 2xx responses).
	var text := body.get_string_from_utf8()
	var parsed: Variant = null
	if text.strip_edges() != "":
		var json := JSON.new()
		if json.parse(text) == OK:
			parsed = json.data
		else:
			## Reached the server but got non-JSON — still "online".
			_finish_active({
				"ok": false, "status": status, "data": text,
				"error": "Server returned invalid JSON (status %d)." % status,
			}, true)
			return

	var ok := status >= 200 and status < 300
	var error_msg := ""
	if not ok:
		## Supabase errors are usually JSON with a message/hint.
		if parsed is Dictionary:
			error_msg = str(parsed.get("message", parsed.get("error", "Request failed (%d)." % status)))
		else:
			error_msg = "Request failed (status %d)." % status

	_finish_active({
		"ok": ok, "status": status, "data": parsed, "error": error_msg,
	}, true)


## Browser fetch() path for Web exports: avoids Godot's HTTPRequest/StreamPeerGZIP
## double-decompression bug (RESULT_BODY_DECOMPRESS_FAILED / result 8) when
## the browser automatically decompresses gzip/br responses.
func _web_fetch(full_url: String, method: String, headers: PackedStringArray, body_str: String) -> void:
	var header_dict := {}
	for h in headers:
		var idx := h.find(":")
		if idx > 0:
			header_dict[h.substr(0, idx).strip_edges()] = h.substr(idx + 1).strip_edges()

	var opts := {
		"method": method.to_upper(),
		"headers": header_dict,
	}
	if body_str != "" and opts["method"] != "GET" and opts["method"] != "HEAD":
		opts["body"] = body_str

	var timeout_ms := int(REQUEST_TIMEOUT * 1000.0)
	var js := """
	(function() {
		window.__godot_sb_res = null;
		const ctrl = new AbortController();
		const timer = setTimeout(() => ctrl.abort(), %d);
		const opts = %s;
		opts.signal = ctrl.signal;
		fetch(%s, opts)
			.then(async (r) => {
				clearTimeout(timer);
				const txt = await r.text();
				window.__godot_sb_res = JSON.stringify({ done: true, transport_ok: true, status: r.status, text: txt });
			})
			.catch((e) => {
				clearTimeout(timer);
				window.__godot_sb_res = JSON.stringify({ done: true, transport_ok: false, status: 0, text: String(e) });
			});
	})();
	""" % [timeout_ms, JSON.stringify(opts), JSON.stringify(full_url)]

	JavaScriptBridge.eval(js, true)

	while true:
		await get_tree().process_frame
		if _active.is_empty():
			return
		var raw: Variant = JavaScriptBridge.eval("window.__godot_sb_res", true)
		if raw is String and raw != "":
			JavaScriptBridge.eval("window.__godot_sb_res = null;", true)
			var res: Variant = JSON.parse_string(raw)
			if not (res is Dictionary) or not bool(res.get("transport_ok", false)):
				var err_txt := str(res.get("text", "fetch failed")) if res is Dictionary else "fetch failed"
				_finish_active({
					"ok": false, "status": 0, "data": null,
					"error": "Network error (%s). Check your connection." % err_txt,
				}, false)
				return

			var status := int(res.get("status", 0))
			var text := str(res.get("text", ""))
			_on_request_completed(HTTPRequest.RESULT_SUCCESS, status, PackedStringArray(), text.to_utf8_buffer())
			return


## Completes the active request: stores its result, updates online status, frees
## the pump, and starts the next queued request. `reached_server` updates the
## online/offline signal.
func _finish_active(result: Dictionary, reached_server: bool) -> void:
	var entry := _active
	_active = {}
	_busy = false

	if not entry.is_empty():
		entry["result"] = result
		entry["done"] = true
		if not bool(result.get("ok", false)) and has_node("/root/DebugRecorder"):
			var status := int(result.get("status", 0))
			var err_msg := str(result.get("error", "Unknown error"))
			DebugRecorder.record_event(
				"net",
				"Supabase %s %s failed (HTTP %d): %s" % [str(entry.get("method", "?")), str(entry.get("path", "?")), status, err_msg],
				{"status": status},
				"error" if status >= 500 or status == 0 else "warn"
			)

	_set_online(reached_server)

	## Process the next queued request (deferred to avoid deep recursion).
	if not _queue.is_empty():
		call_deferred("_pump")


func _set_online(online: bool) -> void:
	if _online != online:
		_online = online
		online_status_changed.emit(online)


func _method_enum(method: String) -> int:
	match method.to_upper():
		"GET": return HTTPClient.METHOD_GET
		"POST": return HTTPClient.METHOD_POST
		"PUT": return HTTPClient.METHOD_PUT
		"PATCH": return HTTPClient.METHOD_PATCH
		"DELETE": return HTTPClient.METHOD_DELETE
		_: return HTTPClient.METHOD_GET
