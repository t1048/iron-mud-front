class_name RepairTorch
extends Node3D

signal repaired(target: Node, amount: float)
signal overheated()
signal beam_state_changed(active: bool)

@export var repair_range: float = 7.0
@export var heal_per_second: float = 28.0
@export var max_heat: float = 100.0
@export var heat_per_second: float = 22.0
@export var cool_per_second: float = 18.0
@export var overheat_cooldown: float = 2.5
@export var allow_self_repair: bool = false

var is_active: bool = false
var current_heat: float = 0.0
var is_overheated: bool = false

var _overheat_timer: float = 0.0
var _owner_body: Node = null
var _repaired_this_frame: bool = false
var _beam_mesh: MeshInstance3D = null
var _spark_particles: CPUParticles3D = null


func _ready() -> void:
	_ensure_visuals()
	_apply_visual_state(false)


func _process(delta: float) -> void:
	if _repaired_this_frame:
		_repaired_this_frame = false
		return
	if is_active:
		set_active(false)
	cool_down(delta)


func set_owner_body(body: Node) -> void:
	_owner_body = body


func set_active(active: bool) -> void:
	var next_active: bool = active and not is_overheated
	if is_active != next_active:
		is_active = next_active
		beam_state_changed.emit(is_active)
	_apply_visual_state(is_active)


func cool_down(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return
	if is_overheated:
		_overheat_timer = maxf(0.0, _overheat_timer - dt)
		current_heat = maxf(0.0, current_heat - cool_per_second * dt)
		if _overheat_timer <= 0.0 and current_heat <= max_heat * 0.5:
			is_overheated = false
	else:
		current_heat = maxf(0.0, current_heat - cool_per_second * dt)


func can_repair(target: Node) -> bool:
	if is_overheated:
		return false
	if target == null or not is_instance_valid(target):
		return false
	if not allow_self_repair and _owner_body != null and target == _owner_body:
		return false
	if not _is_within_range(target):
		return false
	return _resolve_repair_receiver(target) != null


func try_repair_target(target: Node, delta: float) -> float:
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0 or not can_repair(target):
		set_active(false)
		return 0.0

	var receiver: Object = _resolve_repair_receiver(target)
	if receiver == null:
		set_active(false)
		return 0.0

	var requested_amount: float = maxf(0.0, heal_per_second * dt)
	if requested_amount <= 0.0:
		set_active(false)
		return 0.0

	var raw_result: Variant = receiver.call("repair_all", requested_amount)
	var healed: float = requested_amount
	if raw_result is float or raw_result is int:
		healed = maxf(0.0, float(raw_result))

	_repaired_this_frame = true
	set_active(true)
	_update_beam_visual(target)

	if max_heat > 0.0 and heat_per_second > 0.0:
		current_heat = minf(max_heat, current_heat + heat_per_second * dt)
		if current_heat >= max_heat:
			is_overheated = true
			_overheat_timer = maxf(0.0, overheat_cooldown)
			set_active(false)
			overheated.emit()

	if healed > 0.0:
		repaired.emit(target, healed)
	return healed


func get_status() -> Dictionary:
	return {
		"is_active": is_active,
		"current_heat": current_heat,
		"max_heat": max_heat,
		"is_overheated": is_overheated,
		"repair_range": repair_range,
	}


func _is_within_range(target: Node) -> bool:
	if not (target is Node3D):
		return true
	var target_3d: Node3D = target as Node3D
	var my_pos: Vector3 = global_position if is_inside_tree() else position
	var target_pos: Vector3 = target_3d.global_position if target_3d.is_inside_tree() else target_3d.position
	return my_pos.distance_to(target_pos) <= repair_range


func _resolve_repair_receiver(target: Node) -> Object:
	if target.has_method("repair_all"):
		return target
	var pdc: Node = target.get_node_or_null("PartDamageComponent")
	if pdc != null and pdc.has_method("repair_all"):
		return pdc
	return null


func _ensure_visuals() -> void:
	_beam_mesh = get_node_or_null("BeamMesh") as MeshInstance3D
	if _beam_mesh == null:
		_beam_mesh = MeshInstance3D.new()
		_beam_mesh.name = "BeamMesh"
		_beam_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var beam_box := BoxMesh.new()
		beam_box.size = Vector3(0.06, 0.06, 1.0)
		var beam_mat := StandardMaterial3D.new()
		beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		beam_mat.albedo_color = Color(0.45, 0.92, 1.0, 1.0)
		beam_mat.emission_enabled = true
		beam_mat.emission = Color(0.3, 0.85, 1.0, 1.0)
		beam_mat.emission_energy_multiplier = 3.2
		beam_box.material = beam_mat
		_beam_mesh.mesh = beam_box
		add_child(_beam_mesh)

	_spark_particles = get_node_or_null("SparkParticles") as CPUParticles3D
	if _spark_particles == null:
		_spark_particles = CPUParticles3D.new()
		_spark_particles.name = "SparkParticles"
		_spark_particles.emitting = false
		_spark_particles.amount = 16
		_spark_particles.lifetime = 0.25
		_spark_particles.local_coords = false
		_spark_particles.spread = 70.0
		_spark_particles.gravity = Vector3(0.0, -9.8, 0.0)
		_spark_particles.initial_velocity_min = 2.0
		_spark_particles.initial_velocity_max = 5.0
		var spark_box := BoxMesh.new()
		spark_box.size = Vector3(0.05, 0.05, 0.12)
		var spark_mat := StandardMaterial3D.new()
		spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		spark_mat.albedo_color = Color(1.0, 0.76, 0.28, 1.0)
		spark_mat.emission_enabled = true
		spark_mat.emission = Color(1.0, 0.62, 0.16, 1.0)
		spark_mat.emission_energy_multiplier = 3.0
		spark_box.material = spark_mat
		_spark_particles.mesh = spark_box
		add_child(_spark_particles)


func _apply_visual_state(active: bool) -> void:
	if _beam_mesh != null:
		_beam_mesh.visible = active
	if _spark_particles != null:
		_spark_particles.emitting = active


func _update_beam_visual(target: Node) -> void:
	if _beam_mesh == null:
		return
	if not (target is Node3D) or not is_inside_tree():
		return
	var target_3d: Node3D = target as Node3D
	if not target_3d.is_inside_tree():
		return
	var origin: Vector3 = global_position
	var end_pos: Vector3 = target_3d.global_position
	var delta_vec: Vector3 = end_pos - origin
	var dist: float = maxf(0.1, delta_vec.length())
	var dir: Vector3 = delta_vec / dist
	var ref_up: Vector3 = Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var x_axis: Vector3 = dir.cross(ref_up).normalized()
	var y_axis: Vector3 = x_axis.cross(dir).normalized()
	_beam_mesh.global_basis = Basis(x_axis, y_axis, -dir)
	_beam_mesh.global_position = origin + dir * (dist * 0.5)
	_beam_mesh.scale = Vector3(1.0, 1.0, dist)
	if _spark_particles != null:
		_spark_particles.global_position = end_pos
