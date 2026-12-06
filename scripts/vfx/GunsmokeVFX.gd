class_name GunsmokeVFX
extends Node3D

@export var lifetime: float = 1.25
@export var forward_speed_min: float = 1.8
@export var forward_speed_max: float = 5.2

var pool_return_callback: Callable = Callable()
var is_triggered: bool = false
var last_forward_dir: Vector3 = Vector3.FORWARD

var _default_lifetime: float = 1.25
var _elapsed: float = 0.0
var _pending_trigger: bool = false
var _is_pooled: bool = false
var _particle_nodes: Array[GPUParticles3D] = []


func _ready() -> void:
	_default_lifetime = lifetime
	_collect_particles()
	if _is_pooled:
		stop_for_pool()
	elif _pending_trigger:
		_pending_trigger = false
		_emit_smoke(last_forward_dir)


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
	for particles: GPUParticles3D in _particle_nodes:
		if particles != null and is_instance_valid(particles):
			particles.emitting = false
	visible = false
	set_process(false)


func reset_and_play(params: Dictionary = {}) -> void:
	lifetime = float(params.get("lifetime", _default_lifetime))
	var dir_val: Variant = params.get("forward_dir", params.get("direction", Vector3.FORWARD))
	var forward_dir: Vector3 = dir_val as Vector3 if dir_val is Vector3 else Vector3.FORWARD
	visible = true
	set_process(true)
	trigger(forward_dir)


func trigger(forward_dir: Vector3 = Vector3.FORWARD) -> void:
	var dir: Vector3 = forward_dir
	if dir.length_squared() < 0.0001:
		dir = Vector3.FORWARD
	else:
		dir = dir.normalized()

	last_forward_dir = dir
	is_triggered = true
	_elapsed = 0.0
	set_process(true)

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
		if child is GPUParticles3D:
			var gp: GPUParticles3D = child as GPUParticles3D
			if gp.process_material != null:
				gp.process_material = gp.process_material.duplicate() as Material
			_particle_nodes.append(gp)


func _emit_smoke(forward_dir: Vector3) -> void:
	if _particle_nodes.is_empty():
		_collect_particles()

	var local_dir: Vector3 = forward_dir
	if is_inside_tree():
		local_dir = (global_basis.inverse() * forward_dir).normalized()
	var plume_dir: Vector3 = (local_dir + Vector3(0.0, 0.22, 0.0)).normalized()

	for particles: GPUParticles3D in _particle_nodes:
		if particles == null or not is_instance_valid(particles):
			continue
		var pmat: ParticleProcessMaterial = particles.process_material as ParticleProcessMaterial
		if pmat != null:
			pmat.direction = plume_dir
			if particles.name == "CoreSmokeParticles":
				pmat.initial_velocity_min = forward_speed_min
				pmat.initial_velocity_max = maxf(forward_speed_min, forward_speed_max)
		particles.one_shot = true
		particles.restart()
		particles.emitting = true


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
