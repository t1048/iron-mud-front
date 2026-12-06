class_name ShellCasingVFX
extends Node3D

@export var lifetime: float = 1.1
@export var eject_speed_min: float = 2.6
@export var eject_speed_max: float = 4.8
@export var upward_loft: float = 0.45

var pool_return_callback: Callable = Callable()
var is_triggered: bool = false
var last_eject_dir: Vector3 = Vector3.RIGHT

var _default_lifetime: float = 1.1
var _elapsed: float = 0.0
var _pending_trigger: bool = false
var _is_pooled: bool = false
var _casing_particles: GPUParticles3D = null


func _ready() -> void:
	_default_lifetime = lifetime
	_casing_particles = get_node_or_null("CasingParticles") as GPUParticles3D
	if _casing_particles != null and _casing_particles.process_material != null:
		_casing_particles.process_material = _casing_particles.process_material.duplicate() as Material
	if _is_pooled:
		stop_for_pool()
	elif _pending_trigger:
		_pending_trigger = false
		_emit_burst(last_eject_dir)


func prepare_for_pool(return_cb: Callable) -> void:
	_is_pooled = true
	pool_return_callback = return_cb
	visible = false
	set_process(false)
	if is_node_ready():
		stop_for_pool()


func stop_for_pool() -> void:
	is_triggered = false
	_pending_trigger = false
	_elapsed = 0.0
	if _casing_particles != null and is_instance_valid(_casing_particles):
		_casing_particles.emitting = false
	visible = false
	set_process(false)


func reset_and_play(params: Dictionary = {}) -> void:
	lifetime = float(params.get("lifetime", _default_lifetime))
	var dir_val: Variant = params.get("eject_dir", params.get("direction", Vector3.RIGHT))
	var eject_dir: Vector3 = dir_val as Vector3 if dir_val is Vector3 else Vector3.RIGHT
	visible = true
	set_process(true)
	trigger(eject_dir)


func trigger(eject_dir: Vector3 = Vector3.RIGHT) -> void:
	var dir: Vector3 = eject_dir
	if dir.length_squared() < 0.0001:
		dir = Vector3.RIGHT
	else:
		dir = dir.normalized()

	last_eject_dir = dir
	is_triggered = true
	_elapsed = 0.0
	set_process(true)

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
		var pmat: ParticleProcessMaterial = _casing_particles.process_material as ParticleProcessMaterial
		if pmat != null:
			pmat.direction = launch_dir
			pmat.initial_velocity_min = eject_speed_min
			pmat.initial_velocity_max = maxf(eject_speed_min, eject_speed_max)
		_casing_particles.one_shot = true
		_casing_particles.restart()
		_casing_particles.emitting = true


func _process(delta: float) -> void:
	if not is_triggered:
		return
	_elapsed += delta
	if _elapsed >= lifetime:
		if pool_return_callback.is_valid():
			stop_for_pool()
			pool_return_callback.call()
		else:
			queue_free()
