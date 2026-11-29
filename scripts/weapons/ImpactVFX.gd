class_name ImpactVFX
extends Node3D

@export var lifetime: float = 0.75
@export var flash_duration: float = 0.07

var _elapsed: float = 0.0
var _flash_mesh: MeshInstance3D = null
var _flash_light: OmniLight3D = null
var _initial_flash_scale: Vector3 = Vector3.ONE
var _initial_light_energy: float = 2.5


func _ready() -> void:
	_flash_mesh = get_node_or_null("FlashMesh") as MeshInstance3D
	if _flash_mesh != null:
		_initial_flash_scale = _flash_mesh.scale

	_flash_light = get_node_or_null("FlashLight") as OmniLight3D
	if _flash_light != null:
		_initial_light_energy = _flash_light.light_energy

	_emit_particles(false)


func trigger(normal: Vector3 = Vector3.ZERO) -> void:
	if normal.length_squared() >= 0.0001:
		configure_surface_normal(normal)
	_elapsed = 0.0
	if _flash_mesh != null and is_instance_valid(_flash_mesh):
		_flash_mesh.visible = true
		_flash_mesh.scale = _initial_flash_scale
	if _flash_light != null and is_instance_valid(_flash_light):
		_flash_light.visible = true
		_flash_light.light_energy = _initial_light_energy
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


func _emit_particles(should_restart: bool) -> void:
	for child: Node in get_children():
		if child is CPUParticles3D:
			var particles: CPUParticles3D = child as CPUParticles3D
			particles.one_shot = true
			if should_restart:
				particles.restart()
			particles.emitting = true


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
		if not flash_active:
			_flash_light.visible = false
		else:
			_flash_light.light_energy = _initial_light_energy * (1.0 - flash_t)

	if _elapsed >= lifetime:
		queue_free()
