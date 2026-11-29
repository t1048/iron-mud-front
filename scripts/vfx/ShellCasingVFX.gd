class_name ShellCasingVFX
extends Node3D

@export var lifetime: float = 1.1
@export var eject_speed_min: float = 2.6
@export var eject_speed_max: float = 4.8
@export var upward_loft: float = 0.45

var is_triggered: bool = false
var last_eject_dir: Vector3 = Vector3.RIGHT

var _elapsed: float = 0.0
var _pending_trigger: bool = false
var _casing_particles: CPUParticles3D = null


func _ready() -> void:
	_casing_particles = get_node_or_null("CasingParticles") as CPUParticles3D
	if _pending_trigger:
		_pending_trigger = false
		_emit_burst(last_eject_dir)


func trigger(eject_dir: Vector3 = Vector3.RIGHT) -> void:
	var dir: Vector3 = eject_dir
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	else:
		dir = dir.normalized()

	last_eject_dir = dir
	is_triggered = true
	_elapsed = 0.0

	if not is_node_ready():
		_pending_trigger = true
		return

	_emit_burst(dir)


func _emit_burst(eject_dir: Vector3) -> void:
	var local_dir: Vector3 = eject_dir
	if is_inside_tree():
		local_dir = (global_basis.inverse() * eject_dir).normalized()
	var launch_dir: Vector3 = (local_dir + Vector3(0.0, upward_loft, 0.0)).normalized()

	if _casing_particles != null and is_instance_valid(_casing_particles):
		_casing_particles.direction = launch_dir
		_casing_particles.initial_velocity_min = eject_speed_min
		_casing_particles.initial_velocity_max = maxf(eject_speed_min, eject_speed_max)
		_casing_particles.one_shot = true
		_casing_particles.restart()
		_casing_particles.emitting = true


func _process(delta: float) -> void:
	if not is_triggered:
		return
	_elapsed += delta
	if _elapsed >= lifetime:
		queue_free()
