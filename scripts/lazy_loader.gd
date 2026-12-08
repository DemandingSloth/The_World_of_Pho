extends Node

signal resource_ready(path: String, resource: Resource)
signal resource_failed(path: String)

var _cache: Dictionary[String, Resource] = {}
var _inflight: Dictionary[String, bool] = {}
var _deferred_queue: Array[Dictionary] = []
var _initialized_keys: Dictionary[String, bool] = {}
var _processing_deferred := false

## Returns a cached resource immediately, or loads it asynchronously
## without freezing the main thread.
func fetch(path: String) -> Resource:
	if path.is_empty():
		return null

	if _cache.has(path) and is_instance_valid(_cache[path]):
		return _cache[path]

	if not ResourceLoader.exists(path):
		push_error("LazyLoader: path does not exist -> %s" % path)
		resource_failed.emit(path)
		return null

	# Fallback if threaded loading isn't available or fails to queue
	var err := ResourceLoader.load_threaded_request(path)
	if err != OK:
		var res := ResourceLoader.load(path)
		if res != null:
			_cache[path] = res
			resource_ready.emit(path, res)
		else:
			resource_failed.emit(path)
		return res

	_inflight[path] = true

	while true:
		var status := ResourceLoader.load_threaded_get_status(path)
		match status:
			ResourceLoader.THREAD_LOAD_LOADED:
				var res := ResourceLoader.load_threaded_get(path)
				_inflight.erase(path)
				if res != null:
					_cache[path] = res
					resource_ready.emit(path, res)
				return res
			ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				_inflight.erase(path)
				push_error("LazyLoader: threaded load failed -> %s" % path)
				resource_failed.emit(path)
				return null
		await get_tree().process_frame

	return null

## Queues a resource in the background before you actually need it
## (e.g., when opening a menu or hovering/approaching a new area).
func prefetch(path: String) -> void:
	if path.is_empty() or _cache.has(path) or _inflight.has(path):
		return
	if not ResourceLoader.exists(path):
		return
	if ResourceLoader.load_threaded_request(path) == OK:
		_inflight[path] = true

func is_cached(path: String) -> bool:
	return _cache.has(path) and is_instance_valid(_cache[path])

func evict(path: String) -> void:
	_cache.erase(path)

func clear_cache() -> void:
	_cache.clear()
	_inflight.clear()

## Queues a feature's heavy initialization to run one-per-frame after startup,
## keeping cold-start fast while still warming up features in the background.
func schedule_deferred(key: String, init_fn: Callable) -> void:
	if _initialized_keys.get(key, false):
		return
	for item in _deferred_queue:
		if item["key"] == key:
			return
	_deferred_queue.append({"key": key, "fn": init_fn})
	if not _processing_deferred:
		_processing_deferred = true
		_drain_deferred_queue.call_deferred()

## Runs a feature's initialization immediately if it hasn't run yet
## (e.g., when the player opens that screen before the background queue reaches it).
func ensure_initialized(key: String, init_fn: Callable) -> void:
	if _initialized_keys.get(key, false):
		return
	_initialized_keys[key] = true
	if init_fn.is_valid():
		init_fn.call()

func _drain_deferred_queue() -> void:
	# Wait one frame so the main scene renders first
	await get_tree().process_frame
	while not _deferred_queue.is_empty():
		var item: Dictionary = _deferred_queue.pop_front()
		var key: String = item["key"]
		if not _initialized_keys.get(key, false):
			_initialized_keys[key] = true
			var fn: Callable = item["fn"]
			if fn.is_valid():
				fn.call()
		await get_tree().process_frame
	_processing_deferred = false
