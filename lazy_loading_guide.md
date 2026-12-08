# Lazy Loading for Godot v4.7

Long load times and sudden hitches usually come from two things: **`preload()` / `load()` chains** that pull huge resource trees into memory up front or block the main thread all at once, and **re-loading or re-instantiating heavy scenes/resources** on demand without caching or background prefetching.

You can drop in a lightweight **autoload** (`LazyLoader`) that wraps Godot 4's `ResourceLoader` threaded API, caches loaded resources by path, and lets you swap existing `load()` / `preload()` calls one file at a time.

---

## 1. Create the `LazyLoader` Autoload

Save this as `res://autoloads/lazy_loader.gd` and register it as an Autoload named `LazyLoader` in **Project Settings → Globals → Autoload**.

```gdscript
extends Node

signal resource_ready(path: String, resource: Resource)
signal resource_failed(path: String)

var _cache: Dictionary[String, Resource] = {}
var _inflight: Dictionary[String, bool] = {}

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

```

---

### 2. Plug It Into Existing Scripts

You don't have to refactor your whole project at once. Target the slowest scripts or heaviest scenes first:

- **Replace blocking `load()` calls inside `async` / `_ready()` / event handlers:**

```gdscript
# Before:
# var popup_scene: PackedScene = load("res://ui/workshop_modal.tscn")

# After:
var popup_scene: PackedScene = await LazyLoader.fetch("res://ui/workshop_modal.tscn")
if popup_scene:
    var instance := popup_scene.instantiate()
    add_child(instance)

```

- **Trim top-level `const ... = preload(...)` chains:** Every `preload()` at the top of a script forces Godot to load that asset and everything it references before the script is even used. Move non-essential `preload()` constants to `LazyLoader.fetch(...)` when the feature is actually opened.
- **Prefetch right before transitions:** Call `LazyLoader.prefetch("res://scenes/orchard.tscn")` slightly before the player triggers a transition so `await LazyLoader.fetch(...)` finishes almost instantly.

---

### 3. Watch Out for These Quick Lag Traps

- **Polling is required for threaded loads:** Godot's `ResourceLoader` advances threaded progress cooperatively as status is checked, so keep `await get_tree().process_frame` loops running rather than calling `load_threaded_get()` early (which blocks the main thread until done).
- **Cache growth vs. frame lag:** Caching prevents repeated disk/parse hitches, but keeping every heavy scene or texture forever can push memory up over long sessions. Call `LazyLoader.evict(path)` or `LazyLoader.clear_cache()` when leaving big areas or returning to a title/hub screen.
- **Spawning lots of nodes in one frame:** Even after a `PackedScene` is cached in memory, calling `.instantiate()` and `add_child()` on dozens or hundreds of nodes on a single frame can still cause a spike—stagger heavy spawns across a couple of `process_frame` ticks if needed.
