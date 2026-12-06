class_name ImpactVFX
extends Node3D

@export var lifetime: float = 0.75
@export var flash_duration: float = 0.07

var pool_return_callback: Callable = Callable()

var _default_lifetime: float = 0.75
var _elapsed: float = 0.0
var _is_pooled: bool = false
var _light_registered: bool = false
var _flash_light_allowed: bool = true
var _flash_mesh: MeshInstance3D = null
var _flash_light: OmniLight3D = null
var _initial_flash_scale: Vector3 = Vector3.ONE
var _initial_light_energy: float = 2.5
var _particle_nodes: Array[GPUParticles3D] = []


func _ready() -> void:
	_default_lifetime = lifetime
	_flash_mesh = get_node_or_null("FlashMesh") as MeshInstance3D
	if _flash_mesh != null:
		_initial_flash_scale = _flash_mesh.scale

	_flash_light = get_node_or_null("FlashLight") as OmniLight3D
	if _flash_light != null:
		_initial_light_energy = _flash_light.light_energy

	_collect_particles()

	if _is_pooled:
		stop_for_pool()
	else:
		_acquire_dynamic_light()
		_emit_particles(false)


func _exit_tree() -> void:
	_release_dynamic_light()


func prepare_for_pool(return_cb: Callable) -> void:
	_is_pooled = true
	pool_return_callback = return_cb
	visible = false
	set_process(false)
	if is_node_ready():
		stop_for_pool()


func stop_for_pool() -> void:
	_elapsed = 0.0
	_release_dynamic_light()
	if _flash_mesh != null and is_instance_valid(_flash_mesh):
		_flash_mesh.visible = false
	if _flash_light != null and is_instance_valid(_flash_light):
		_flash_light.visible = false
		_flash_light.light_energy = 0.0
	for particles: GPUParticles3D in _particle_nodes:
		if particles != null and is_instance_valid(particles):
			particles.emitting = false
	visible = false
	set_process(false)


func reset_and_play(params: Dictionary = {}) -> void:
	lifetime = float(params.get("lifetime", _default_lifetime))
	var normal_val: Variant = params.get("normal", Vector3.ZERO)
	var normal: Vector3 = normal_val as Vector3 if normal_val is Vector3 else Vector3.ZERO
	visible = true
	set_process(true)
	trigger(normal)


func trigger(normal: Vector3 = Vector3.ZERO) -> void:
	if normal.length_squared() >= 0.0001:
		configure_surface_normal(normal)
	_elapsed = 0.0
	set_process(true)
	if _flash_mesh != null and is_instance_valid(_flash_mesh):
		_flash_mesh.visible = true
		_flash_mesh.scale = _initial_flash_scale
	_acquire_dynamic_light()
	_emit_particles(true)


func configure_surface_normal(normal: Vector3) -> void:
	if normal.length_squared() < 0.0001:
		return
	var y_axis: Vector3 = normal.normalized()
	var ref_axis: Vector3 = Vector3.UP if absf(y_axis.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var x_axis: Vector3 = ref_axis.cross(y_axis).normalized()
	var z_axis: Vector3 = x_axis.cross(y_axis).normalized()
	var oriented_basis: Basis = Basis(x_axis, y_axis, z_axis)
	if is_inside_tree():
		global_basis = oriented_basis
	else:
		basis = oriented_basis


func _collect_particles() -> void:
	_particle_nodes.clear()
	for child: Node in get_children():
		if child is GPUParticles3D:
			_particle_nodes.append(child as GPUParticles3D)


func _emit_particles(should_restart: bool) -> void:
	if _particle_nodes.is_empty():
		_collect_particles()
	for particles: GPUParticles3D in _particle_nodes:
		if particles == null or not is_instance_valid(particles):
			continue
		particles.one_shot = true
		if should_restart:
			particles.restart()
		particles.emitting = true


func _acquire_dynamic_light() -> void:
	_release_dynamic_light()
	if _flash_light == null or not is_instance_valid(_flash_light):
		_flash_light_allowed = false
		return

	var light_pos: Vector3 = global_position if is_inside_tree() else position
	var pool_mgr: VfxPoolManager = VfxPoolManager.instance
	if pool_mgr != null and is_instance_valid(pool_mgr):
		if pool_mgr.can_use_dynamic_light(light_pos):
			pool_mgr.register_active_light()
			_light_registered = true
			_flash_light_allowed = true
			_flash_light.visible = true
			_flash_light.light_energy = _initial_light_energy
		else:
			_flash_light_allowed = false
			_flash_light.visible = false
			_flash_light.light_energy = 0.0
	else:
		_flash_light_allowed = true
		_flash_light.visible = true
		_flash_light.light_energy = _initial_light_energy


func _release_dynamic_light() -> void:
	if not _light_registered:
		return
	_light_registered = false
	var pool_mgr: VfxPoolManager = VfxPoolManager.instance
	if pool_mgr != null and is_instance_valid(pool_mgr):
		pool_mgr.unregister_active_light()


func _process(delta: float) -> void:
	_elapsed += delta

	var flash_active: bool = flash_duration > 0.0 and _elapsed < flash_duration
	var flash_t: float = 1.0
	if flash_active:
		flash_t = clampf(_elapsed / flash_duration, 0.0, 1.0)

	if _flash_mesh != null and is_instance_valid(_flash_mesh):
		if not flash_active:
			_flash_mesh.visible = false
		else:
			_flash_mesh.scale = _initial_flash_scale * (1.0 - flash_t)

	if _flash_light != null and is_instance_valid(_flash_light):
		if not flash_active or not _flash_light_allowed:
			_flash_light.visible = false
			_release_dynamic_light()
		else:
			_flash_light.light_energy = _initial_light_energy * (1.0 - flash_t)

	if _elapsed >= lifetime:
		_release_dynamic_light()
		if pool_return_callback.is_valid():
			stop_for_pool()
			pool_return_callback.call()
		else:
			queue_free()
