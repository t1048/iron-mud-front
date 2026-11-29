class_name TpsCameraRig
extends Node3D

@export var shoulder_offset: Vector3 = Vector3(1.2, 0.6, 0.0)
@export var mech_pivot_height: float = 1.8
@export var camera_distance: float = 5.5
@export var follow_smoothness: float = 14.0
@export var min_pitch_deg: float = -45.0
@export var max_pitch_deg: float = 35.0
@export var recoil_decay: float = 10.0
@export var max_recoil_pitch_rad: float = 0.28
@export var shake_decay: float = 2.4
@export var max_shake_offset: float = 0.24
@export var max_shake_roll_rad: float = 0.055
@export var spring_collision_mask: int = 1
@export var aim_collision_mask: int = 0xFFFFFFFF

var _target: Node3D = null
var _aim_yaw: float = 0.0
var _aim_pitch: float = -0.12
var _recoil_pitch: float = 0.0
var _recoil_yaw: float = 0.0
var _shake_trauma: float = 0.0
var _shake_time: float = 0.0

var _yaw_pivot: Node3D = null
var _pitch_pivot: Node3D = null
var _spring_arm: SpringArm3D = null
var _camera: Camera3D = null


func _ready() -> void:
	_ensure_nodes()
	_configure_rig()
	_apply_pivot_transforms()
	_apply_shake()


func _process(delta: float) -> void:
	_ensure_nodes()
	_update_follow(delta)
	_decay_recoil(delta)
	_decay_shake(delta)
	_apply_pivot_transforms()
	_apply_shake()


func set_target(target_node: Node3D) -> void:
	_ensure_nodes()
	_target = target_node
	if _spring_arm != null:
		_spring_arm.clear_excluded_objects()
		if is_instance_valid(_target):
			for rid in _collect_excluded_rids():
				_spring_arm.add_excluded_object(rid)
	if is_inside_tree() and is_instance_valid(_target) and _target.is_inside_tree():
		global_position = _get_target_pivot_position()


func apply_look_delta(delta_yaw: float, delta_pitch: float) -> void:
	_ensure_nodes()
	_aim_yaw = wrapf(_aim_yaw + delta_yaw, -PI, PI)
	var min_pitch_rad: float = deg_to_rad(min_pitch_deg)
	var max_pitch_rad: float = deg_to_rad(max_pitch_deg)
	_aim_pitch = clampf(_aim_pitch + delta_pitch, min_pitch_rad, max_pitch_rad)
	_apply_pivot_transforms()


func get_aim_yaw() -> float:
	return _aim_yaw


func get_aim_pitch() -> float:
	return _aim_pitch


func get_aim_world_point(max_distance: float = 300.0) -> Vector3:
	_ensure_nodes()
	var dist: float = maxf(max_distance, 1.0)
	var ray_origin: Vector3
	var ray_forward: Vector3

	if _camera != null and _camera.is_inside_tree():
		ray_origin = _camera.global_position
		ray_forward = (-_camera.global_transform.basis.z).normalized()
	else:
		var cam_xform: Transform3D = _compute_local_camera_transform()
		ray_origin = cam_xform.origin
		ray_forward = (-cam_xform.basis.z).normalized()

	var fallback_point: Vector3 = ray_origin + ray_forward * dist

	if is_inside_tree():
		var world: World3D = get_world_3d()
		if world != null:
			var space_state: PhysicsDirectSpaceState3D = world.direct_space_state
			if space_state != null:
				var query := PhysicsRayQueryParameters3D.create(ray_origin, fallback_point)
				query.collision_mask = aim_collision_mask
				query.exclude = _collect_excluded_rids()
				var hit: Dictionary = space_state.intersect_ray(query)
				if not hit.is_empty() and hit.has("position"):
					return hit["position"] as Vector3

	return fallback_point


func add_recoil(strength: float) -> void:
	_ensure_nodes()
	var s: float = maxf(strength, 0.0)
	if s <= 0.0:
		return
	_recoil_pitch = clampf(_recoil_pitch + s * 0.05, 0.0, max_recoil_pitch_rad)
	_recoil_yaw = clampf(_recoil_yaw + randf_range(-0.35, 0.35) * s * 0.03, -0.12, 0.12)
	add_shake(s * 0.25)
	_apply_pivot_transforms()


func add_shake(trauma: float) -> void:
	_ensure_nodes()
	var t: float = maxf(trauma, 0.0)
	if t <= 0.0:
		return
	_shake_trauma = clampf(_shake_trauma + t, 0.0, 1.0)
	_apply_shake()


func get_camera() -> Camera3D:
	_ensure_nodes()
	return _camera


func get_recoil_pitch() -> float:
	return _recoil_pitch


func get_shake_trauma() -> float:
	return _shake_trauma


func _ensure_nodes() -> void:
	if _yaw_pivot == null:
		_yaw_pivot = get_node_or_null("YawPivot") as Node3D
	if _pitch_pivot == null and _yaw_pivot != null:
		_pitch_pivot = _yaw_pivot.get_node_or_null("PitchPivot") as Node3D
	if _spring_arm == null and _pitch_pivot != null:
		_spring_arm = _pitch_pivot.get_node_or_null("SpringArm3D") as SpringArm3D
	if _camera == null and _spring_arm != null:
		_camera = _spring_arm.get_node_or_null("Camera3D") as Camera3D


func _configure_rig() -> void:
	if _pitch_pivot != null:
		_pitch_pivot.position = shoulder_offset
	if _spring_arm != null:
		_spring_arm.spring_length = camera_distance
		_spring_arm.collision_mask = spring_collision_mask
		if _spring_arm.shape == null:
			var sphere := SphereShape3D.new()
			sphere.radius = 0.3
			_spring_arm.shape = sphere


func _update_follow(delta: float) -> void:
	if not is_inside_tree():
		return
	if not is_instance_valid(_target) or not _target.is_inside_tree():
		return
	var desired_pos: Vector3 = _get_target_pivot_position()
	var weight: float = 1.0 - exp(-follow_smoothness * maxf(delta, 0.0))
	global_position = global_position.lerp(desired_pos, clampf(weight, 0.0, 1.0))


func _get_target_pivot_position() -> Vector3:
	if not is_instance_valid(_target):
		return global_position
	var pivot_node := _target.get_node_or_null("CameraPivot") as Node3D
	if pivot_node != null and pivot_node.is_inside_tree():
		return pivot_node.global_position
	var base_pos: Vector3 = _target.global_position
	if _target is CharacterBody3D:
		return base_pos + Vector3(0.0, mech_pivot_height, 0.0)
	return base_pos


func _decay_recoil(delta: float) -> void:
	var dt: float = maxf(delta, 0.0)
	if dt <= 0.0:
		return
	var blend: float = 1.0 - exp(-recoil_decay * dt)
	_recoil_pitch = lerpf(_recoil_pitch, 0.0, blend)
	_recoil_yaw = lerpf(_recoil_yaw, 0.0, blend)
	if absf(_recoil_pitch) < 0.0001:
		_recoil_pitch = 0.0
	if absf(_recoil_yaw) < 0.0001:
		_recoil_yaw = 0.0


func _decay_shake(delta: float) -> void:
	var dt: float = maxf(delta, 0.0)
	if _shake_trauma > 0.0:
		_shake_time += dt * 28.0
		_shake_trauma = maxf(0.0, _shake_trauma - shake_decay * dt)
	else:
		_shake_time = 0.0


func _apply_pivot_transforms() -> void:
	if _yaw_pivot != null:
		_yaw_pivot.rotation = Vector3(0.0, _aim_yaw + _recoil_yaw, 0.0)
	if _pitch_pivot != null:
		_pitch_pivot.position = shoulder_offset
		var total_pitch: float = clampf(
			_aim_pitch + _recoil_pitch,
			deg_to_rad(min_pitch_deg),
			deg_to_rad(max_pitch_deg) + max_recoil_pitch_rad
		)
		_pitch_pivot.rotation = Vector3(total_pitch, 0.0, 0.0)


func _apply_shake() -> void:
	if _camera == null:
		return
	if _shake_trauma <= 0.0:
		_camera.h_offset = 0.0
		_camera.v_offset = 0.0
		_camera.rotation.z = 0.0
		return
	var intensity: float = _shake_trauma * _shake_trauma
	_camera.h_offset = sin(_shake_time * 1.37 + 0.7) * max_shake_offset * intensity
	_camera.v_offset = cos(_shake_time * 1.93 + 1.4) * max_shake_offset * intensity
	_camera.rotation.z = sin(_shake_time * 2.41 + 2.1) * max_shake_roll_rad * intensity


func _compute_local_camera_transform() -> Transform3D:
	var xform: Transform3D = transform
	if _yaw_pivot != null:
		xform = xform * _yaw_pivot.transform
	if _pitch_pivot != null:
		xform = xform * _pitch_pivot.transform
	if _spring_arm != null:
		xform = xform * _spring_arm.transform
		xform = xform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, _spring_arm.spring_length))
	if _camera != null:
		xform = xform * _camera.transform
	return xform


func _collect_excluded_rids() -> Array[RID]:
	var rids: Array[RID] = []
	if not is_instance_valid(_target):
		return rids
	if _target is CollisionObject3D:
		rids.append((_target as CollisionObject3D).get_rid())
	for child in _target.get_children():
		if child is CollisionObject3D:
			rids.append((child as CollisionObject3D).get_rid())
	return rids
