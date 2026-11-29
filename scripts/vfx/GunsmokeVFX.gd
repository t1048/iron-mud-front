class_name GunsmokeVFX
extends Node3D

@export var lifetime: float = 1.25
@export var forward_speed_min: float = 1.8
@export var forward_speed_max: float = 5.2

var is_triggered: bool = false
var last_forward_dir: Vector3 = Vector3.FORWARD

var _elapsed: float = 0.0
var _pending_trigger: bool = false
var _particle_nodes: Array[CPUParticles3D] = []


func _ready() -> void:
	_collect_particles()
	if _pending_trigger:
		_pending_trigger = false
		_emit_smoke(last_forward_dir)


func trigger(forward_dir: Vector3 = Vector3.FORWARD) -> void:
	var dir: Vector3 = forward_dir
	if dir.length_squared() < 0.0001:
		dir = Vector3.FORWARD
	else:
		dir = dir.normalized()

	last_forward_dir = dir
	is_triggered = true
	_elapsed = 0.0

	if not is_node_ready():
		_pending_trigger = true
		return

	_emit_smoke(dir)


func get_fade_alpha() -> float:
	if not is_triggered:
		return 0.0
	if lifetime <= 0.0:
		return 0.0
	return clampf(1.0 - (_elapsed / lifetime), 0.0, 1.0)


func _collect_particles() -> void:
	_particle_nodes.clear()
	for child: Node in get_children():
		if child is CPUParticles3D:
			_particle_nodes.append(child as CPUParticles3D)


func _emit_smoke(forward_dir: Vector3) -> void:
	if _particle_nodes.is_empty():
		_collect_particles()

	var local_dir: Vector3 = forward_dir
	if is_inside_tree():
		local_dir = (global_basis.inverse() * forward_dir).normalized()
	var plume_dir: Vector3 = (local_dir + Vector3(0.0, 0.22, 0.0)).normalized()

	for particles: CPUParticles3D in _particle_nodes:
		if particles == null or not is_instance_valid(particles):
			continue
		particles.direction = plume_dir
		if particles.name == "CoreSmokeParticles":
			particles.initial_velocity_min = forward_speed_min
			particles.initial_velocity_max = maxf(forward_speed_min, forward_speed_max)
		particles.one_shot = true
		particles.restart()
		particles.emitting = true


func _process(delta: float) -> void:
	if not is_triggered:
		return
	_elapsed += delta
	if _elapsed >= lifetime:
		queue_free()
