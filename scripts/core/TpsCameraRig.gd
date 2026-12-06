class_name TpsCameraRig
extends Node3D

@export var shoulder_offset: Vector3 = Vector3(1.25, 1.05, 0.0)
@export var mech_pivot_height: float = 1.8
@export var camera_distance: float = 5.8
@export var follow_smoothness: float = 14.0
@export var min_pitch_deg: float = -55.0
@export var max_pitch_deg: float = 60.0
@export var crosshair_screen_ratio: Vector2 = Vector2(0.5, 0.47)
@export var soft_aim_assist_enabled: bool = true
@export var soft_aim_assist_cone_deg: float = 5.5
@export var soft_aim_assist_max_range: float = 65.0
@export var soft_aim_assist_min_range: float = 1.5
@export var recoil_decay: float = 10.0
@export var max_recoil_pitch_rad: float = 0.28
@export var shake_decay: float = 2.4
@export var max_shake_offset: float = 0.24
@export var max_shake_roll_rad: float = 0.055
@export var pile_bunker_zoom_speed: float = 8.0
@export var spring_collision_mask: int = 1
@export var aim_collision_mask: int = 0xFFFFFFFF

const TARGET_POOL_REFRESH_INTERVAL: float = 1.0 / 15.0

var _target: Node3D = null
var _aim_yaw: float = 0.0
var _aim_pitch: float = -0.14
var _last_assist_target: Node3D = null
var _recoil_pitch: float = 0.0
var _recoil_yaw: float = 0.0
var _shake_trauma: float = 0.0
var _shake_time: float = 0.0
var _base_camera_fov: float = 68.0
var _pile_zoom_active: bool = false
var _pile_zoom_target_amount: float = 0.0
var _pile_zoom_blend: float = 0.0

var _yaw_pivot: Node3D = null
var _pitch_pivot: Node3D = null
var _spring_arm: SpringArm3D = null
var _camera: Camera3D = null

var _cached_excluded_rids: Array[RID] = []
var _excluded_rids_target: Node3D = null
var _cached_target_pool: Array[Node3D] = []
var _target_pool_refresh_timer: float = 0.0
var _target_pool_initialized: bool = false
var _aim_ray_query: PhysicsRayQueryParameters3D = null
var _los_ray_query: PhysicsRayQueryParameters3D = null


func _ready() -> void:
	_ensure_nodes()
	if _camera != null:
		_base_camera_fov = _camera.fov
	_configure_rig()
	_apply_pivot_transforms()
	_apply_shake()


func _process(delta: float) -> void:
	_ensure_nodes()
	_target_pool_refresh_timer += maxf(delta, 0.0)
	_update_follow(delta)
	_update_pile_bunker_zoom(delta)
	_decay_recoil(delta)
	_decay_shake(delta)
	_apply_pivot_transforms()
	_apply_shake()


func set_target(target_node: Node3D) -> void:
	_ensure_nodes()
	_target = target_node
	_excluded_rids_target = null
	_cached_excluded_rids.clear()
	_target_pool_initialized = false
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


func get_crosshair_screen_ratio() -> Vector2:
	return Vector2(
		clampf(crosshair_screen_ratio.x, 0.1, 0.9),
		clampf(crosshair_screen_ratio.y, 0.1, 0.9)
	)


func get_crosshair_pitch_offset_rad() -> float:
	_ensure_nodes()
	var fov_deg: float = _camera.fov if _camera != null else 68.0
	var ratio: Vector2 = get_crosshair_screen_ratio()
	var ndc_y: float = (0.5 - ratio.y) * 2.0
	var tan_half_v: float = tan(deg_to_rad(fov_deg) * 0.5)
	return atan(ndc_y * tan_half_v)


func get_soft_aim_target() -> Node3D:
	if _last_assist_target != null and is_instance_valid(_last_assist_target):
		return _last_assist_target
	return null


func get_aim_world_point(max_distance: float = 300.0) -> Vector3:
	_ensure_nodes()
	_last_assist_target = null
	var dist: float = maxf(max_distance, 1.0)
	var ratio: Vector2 = get_crosshair_screen_ratio()
	var ray_origin: Vector3
	var ray_forward: Vector3
	var used_camera_projection: bool = false

	if _camera != null and _camera.is_inside_tree():
		var vp: Viewport = _camera.get_viewport()
		if vp != null:
			var vp_size: Vector2 = vp.get_visible_rect().size
			if vp_size.x > 1.0 and vp_size.y > 1.0:
				var screen_pos := Vector2(vp_size.x * ratio.x, vp_size.y * ratio.y)
				ray_origin = _camera.project_ray_origin(screen_pos)
				ray_forward = _camera.project_ray_normal(screen_pos).normalized()
				used_camera_projection = true
		if not used_camera_projection:
			ray_origin = _camera.global_position
			ray_forward = _compute_crosshair_ray_direction(_camera.global_transform.basis, _camera.fov, ratio)
	else:
		var cam_xform: Transform3D = _compute_local_camera_transform()
		var fov_deg: float = _camera.fov if _camera != null else 68.0
		ray_origin = cam_xform.origin
		ray_forward = _compute_crosshair_ray_direction(cam_xform.basis, fov_deg, ratio)

	var fallback_point: Vector3 = ray_origin + ray_forward * dist
	var start_offset: float = _compute_ray_start_offset(ray_origin, ray_forward, dist)
	var ray_start: Vector3 = ray_origin + ray_forward * start_offset

	if is_inside_tree():
		var world: World3D = get_world_3d()
		if world != null:
			var space_state: PhysicsDirectSpaceState3D = world.direct_space_state
			if space_state != null:
				var excluded_rids: Array[RID] = _collect_excluded_rids()
				if _aim_ray_query == null:
					_aim_ray_query = PhysicsRayQueryParameters3D.new()
					_aim_ray_query.collide_with_bodies = true
					_aim_ray_query.collide_with_areas = false
				_aim_ray_query.from = ray_start
				_aim_ray_query.to = fallback_point
				_aim_ray_query.collision_mask = aim_collision_mask
				_aim_ray_query.exclude = excluded_rids
				var hit: Dictionary = space_state.intersect_ray(_aim_ray_query)

				var direct_hit_pos: Vector3 = fallback_point
				var direct_hit_enemy: bool = false
				if not hit.is_empty() and hit.has("position"):
					direct_hit_pos = hit["position"] as Vector3
					var collider_obj: Object = hit.get("collider", null)
					if collider_obj is Node and _is_enemy_node(collider_obj as Node):
						direct_hit_enemy = true

				if direct_hit_enemy:
					return direct_hit_pos

				if soft_aim_assist_enabled:
					var assist_res: Dictionary = _find_soft_aim_point(
						ray_start,
						ray_forward,
						space_state,
						excluded_rids
					)
					if not assist_res.is_empty():
						_last_assist_target = assist_res["target"] as Node3D
						return assist_res["point"] as Vector3

				return direct_hit_pos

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


func set_pile_bunker_zoom(active: bool, zoom_amount: float = 0.22) -> void:
	_ensure_nodes()
	_pile_zoom_active = active
	_pile_zoom_target_amount = clampf(zoom_amount, 0.0, 0.5) if active else 0.0


func is_pile_bunker_zoom_active() -> bool:
	return _pile_zoom_active


func _update_pile_bunker_zoom(delta: float) -> void:
	var dt: float = maxf(delta, 0.0)
	var weight: float = 1.0 - exp(-pile_bunker_zoom_speed * dt)
	_pile_zoom_blend = lerpf(_pile_zoom_blend, _pile_zoom_target_amount, clampf(weight, 0.0, 1.0))
	if absf(_pile_zoom_blend - _pile_zoom_target_amount) < 0.0005:
		_pile_zoom_blend = _pile_zoom_target_amount
	if _spring_arm != null:
		_spring_arm.spring_length = camera_distance * (1.0 - _pile_zoom_blend)
	if _camera != null:
		var fov_t: float = clampf(_pile_zoom_blend / 0.22, 0.0, 1.0)
		_camera.fov = lerpf(_base_camera_fov, _base_camera_fov * 0.86, fov_t)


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


func _compute_crosshair_ray_direction(cam_basis: Basis, fov_deg: float, ratio: Vector2, aspect: float = 16.0 / 9.0) -> Vector3:
	var tan_half_v: float = tan(deg_to_rad(fov_deg) * 0.5)
	var ndc_x: float = (ratio.x - 0.5) * 2.0
	var ndc_y: float = (0.5 - ratio.y) * 2.0
	var local_dir := Vector3(ndc_x * tan_half_v * aspect, ndc_y * tan_half_v, -1.0).normalized()
	return (cam_basis * local_dir).normalized()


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


func _compute_ray_start_offset(ray_origin: Vector3, ray_forward: Vector3, max_distance: float) -> float:
	if not is_instance_valid(_target) or not _target.is_inside_tree():
		return 0.0
	var pivot_pos: Vector3 = _get_target_pivot_position()
	var proj: float = (pivot_pos - ray_origin).dot(ray_forward)
	if proj <= 0.0:
		return 0.0
	return clampf(proj + 0.6, 0.0, maxf(0.0, max_distance - 1.0))


func _get_owner_team_id() -> int:
	if is_instance_valid(_target) and "team_id" in _target:
		return int(_target.get("team_id"))
	return -1


func _is_enemy_node(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var cur: Node = node
	while cur != null:
		if cur == _target:
			return false
		if cur.is_in_group("mechs") or cur.is_in_group("defense_turret") or cur.is_in_group("base_cores") or cur.is_in_group("lockable_target"):
			if cur.has_method("is_destroyed"):
				if bool(cur.call("is_destroyed")):
					return false
			elif "is_destroyed" in cur:
				var destroyed_val: Variant = cur.get("is_destroyed")
				if destroyed_val is bool and destroyed_val:
					return false
			var owner_team: int = _get_owner_team_id()
			if owner_team >= 0 and "team_id" in cur:
				var t_team: int = int(cur.get("team_id"))
				if t_team >= 0 and t_team == owner_team:
					return false
			return true
		cur = cur.get_parent()
	return false


func _get_soft_aim_target_center(target_node: Node3D) -> Vector3:
	var base_pos: Vector3 = target_node.global_position if target_node.is_inside_tree() else target_node.position
	if target_node.is_in_group("base_cores"):
		return base_pos + Vector3(0.0, 2.2, 0.0)
	if target_node.is_in_group("defense_turret"):
		return base_pos + Vector3(0.0, 1.4, 0.0)
	return base_pos + Vector3(0.0, 1.65, 0.0)


func _get_soft_aim_target_pool() -> Array[Node3D]:
	if _target_pool_initialized and not _cached_target_pool.is_empty() and _target_pool_refresh_timer < TARGET_POOL_REFRESH_INTERVAL:
		return _cached_target_pool
	_target_pool_refresh_timer = 0.0
	_target_pool_initialized = true
	_cached_target_pool.clear()
	var tree: SceneTree = get_tree()
	if tree == null:
		return _cached_target_pool
	var seen: Dictionary = {}
	for grp: String in ["mechs", "defense_turret", "base_cores", "lockable_target"]:
		for n: Node in tree.get_nodes_in_group(grp):
			if n is Node3D and is_instance_valid(n):
				var iid: int = n.get_instance_id()
				if not seen.has(iid):
					seen[iid] = true
					_cached_target_pool.append(n as Node3D)
	return _cached_target_pool


func _find_soft_aim_point(
	ray_start: Vector3,
	ray_forward: Vector3,
	space_state: PhysicsDirectSpaceState3D,
	excluded_rids: Array[RID]
) -> Dictionary:
	var pool: Array[Node3D] = _get_soft_aim_target_pool()
	if pool.is_empty():
		return {}

	var best_target: Node3D = null
	var best_point: Vector3 = Vector3.ZERO
	var best_score: float = -INF

	for cand: Node3D in pool:
		if not is_instance_valid(cand) or not cand.is_inside_tree() or not _is_enemy_node(cand):
			continue
		var center: Vector3 = _get_soft_aim_target_center(cand)
		var to_cand: Vector3 = center - ray_start
		var dist: float = to_cand.length()
		if dist < soft_aim_assist_min_range or dist > soft_aim_assist_max_range:
			continue

		var dir_to_cand: Vector3 = to_cand / dist
		var alignment: float = dir_to_cand.dot(ray_forward)
		# Slightly wider tolerance at close range to counter TPS parallax and reduce close-quarters aim fatigue
		var close_factor: float = clampf(1.0 - (dist / 18.0), 0.0, 1.0)
		var effective_cone_deg: float = soft_aim_assist_cone_deg * lerpf(1.0, 1.35, close_factor)
		var min_dot: float = cos(deg_to_rad(effective_cone_deg))
		if alignment < min_dot:
			continue

		# Verify line of sight from ray_start to candidate center
		if _los_ray_query == null:
			_los_ray_query = PhysicsRayQueryParameters3D.new()
			_los_ray_query.collide_with_bodies = true
			_los_ray_query.collide_with_areas = false
		_los_ray_query.from = ray_start
		_los_ray_query.to = center
		_los_ray_query.collision_mask = aim_collision_mask
		_los_ray_query.exclude = excluded_rids
		var los_hit: Dictionary = space_state.intersect_ray(_los_ray_query)
		if not los_hit.is_empty():
			var hit_col: Object = los_hit.get("collider", null)
			var hit_is_cand: bool = false
			if hit_col is Node:
				var c_node: Node = hit_col as Node
				hit_is_cand = (c_node == cand) or cand.is_ancestor_of(c_node)
			if not hit_is_cand:
				var hit_dist: float = ray_start.distance_to(los_hit["position"] as Vector3)
				if hit_dist < dist - 1.2:
					continue

		var score: float = alignment - (dist / maxf(soft_aim_assist_max_range, 1.0)) * 0.04
		if score > best_score:
			best_score = score
			best_target = cand
			best_point = center

	if best_target == null:
		return {}
	return {
		"target": best_target,
		"point": best_point,
	}


func _collect_excluded_rids() -> Array[RID]:
	if not is_instance_valid(_target):
		_excluded_rids_target = null
		_cached_excluded_rids.clear()
		return _cached_excluded_rids
	if _target is MechBase:
		return (_target as MechBase).get_collision_rids()
	if _target.has_method("get_collision_rids"):
		var cached_val: Variant = _target.call("get_collision_rids")
		if cached_val is Array:
			var typed_rids: Array[RID] = []
			typed_rids.assign(cached_val)
			return typed_rids
	var target_parent: Node = _target.get_parent()
	if target_parent is MechBase and is_instance_valid(target_parent):
		return (target_parent as MechBase).get_collision_rids()
	if target_parent != null and is_instance_valid(target_parent) and target_parent.has_method("get_collision_rids"):
		var parent_rids: Variant = target_parent.call("get_collision_rids")
		if parent_rids is Array:
			var typed_parent_rids: Array[RID] = []
			typed_parent_rids.assign(parent_rids)
			return typed_parent_rids
	if _excluded_rids_target == _target and not _cached_excluded_rids.is_empty():
		return _cached_excluded_rids
	_cached_excluded_rids.clear()
	_excluded_rids_target = _target
	if _target is CollisionObject3D:
		_cached_excluded_rids.append((_target as CollisionObject3D).get_rid())
	for child in _target.find_children("", "CollisionObject3D", true, false):
		if child is CollisionObject3D:
			var rid: RID = (child as CollisionObject3D).get_rid()
			if not _cached_excluded_rids.has(rid):
				_cached_excluded_rids.append(rid)
	return _cached_excluded_rids
