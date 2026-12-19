class_name ServiceHub
extends RefCounted

## Lightweight lazy-loading service locator for feature services.
## Allows features to expose singleton-like services without adding entries
## to project.godot's [autoload] section.
##
## Usage:
##   ServiceHub.register(&"MyFeature", func() -> MyFeatureService: return MyFeatureService.new())
##   var svc: MyFeatureService = ServiceHub.get_service(&"MyFeature") as MyFeatureService

static var _factories: Dictionary[StringName, Callable] = {}
static var _instances: Dictionary[StringName, Object] = {}

## Registers a lazy factory Callable for the named service.
## The factory is only called on the first get_service() call.
static func register(service_name: StringName, factory: Callable) -> void:
	if service_name.is_empty():
		push_error("ServiceHub.register: service_name cannot be empty")
		return
	if not factory.is_valid():
		push_error("ServiceHub.register: invalid factory Callable for '%s'" % service_name)
		return
	_factories[service_name] = factory

## Registers a pre-built instance directly (useful for mocks in unit tests).
static func register_instance(service_name: StringName, instance: Object) -> void:
	if service_name.is_empty():
		push_error("ServiceHub.register_instance: service_name cannot be empty")
		return
	if instance == null:
		push_error("ServiceHub.register_instance: instance is null for '%s'" % service_name)
		return
	_instances[service_name] = instance

## Returns the cached service instance, or creates and caches it via its factory.
static func get_service(service_name: StringName) -> Object:
	if _instances.has(service_name):
		var cached: Object = _instances[service_name]
		if is_instance_valid(cached):
			return cached
		_instances.erase(service_name)

	if not _factories.has(service_name):
		push_error("ServiceHub.get_service: service '%s' is not registered" % service_name)
		return null

	var factory: Callable = _factories[service_name]
	if not factory.is_valid():
		push_error("ServiceHub.get_service: factory for '%s' is no longer valid" % service_name)
		return null

	var created: Variant = factory.call()
	if not (created is Object) or not is_instance_valid(created):
		push_error("ServiceHub.get_service: factory for '%s' did not return a valid Object" % service_name)
		return null

	var instance: Object = created as Object
	_instances[service_name] = instance
	return instance

## Returns true if the service has a registered factory or a cached instance.
static func has_service(service_name: StringName) -> bool:
	return _factories.has(service_name) or is_loaded(service_name)

## Returns true if the service is already instantiated and valid.
static func is_loaded(service_name: StringName) -> bool:
	return _instances.has(service_name) and is_instance_valid(_instances[service_name])

## Removes a service's factory and cached instance from the hub.
static func unregister(service_name: StringName) -> void:
	_factories.erase(service_name)
	_instances.erase(service_name)

## Clears all registered factories and cached instances (primarily for test teardown).
static func clear() -> void:
	_factories.clear()
	_instances.clear()
