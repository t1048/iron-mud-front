class_name ObstacleAvoider
extends RefCounted

const DEFAULT_WHISKER_ANGLE_DEG: float = 30.0
const DEFAULT_RAY_HEIGHT_OFFSET: float = 0.95
const DEFAULT_COLLISION_MASK: int = 1
const DEFAULT_WALKABLE_SLOPE_NORMAL_Y: float = 0.65

var whisker_angle_deg: float = DEFAULT_WHISKER_ANGLE_DEG
var ray_height_offset: float = DEFAULT_RAY_HEIGHT_OFFSET
var collision_mask: int = DEFAULT_COLLISION_MASK
var walkable_slope_normal_y: float = DEFAULT_WALKABLE_SLOPE_NORMAL_Y
var _ray_query: PhysicsRayQueryParameters3D = null


func compute_avoidance_dir(
	space_state: PhysicsDirectSpaceState3D,
	origin: Vector3,
	desired_dir: Vector3,
	exclude_rids: Array = [],
	probe_distance: float = 5.0
) -> Vector3:
	var flat_desired := Vector3(desired_dir.x, 0.0, desired_dir.z)
	if flat_desired.length_squared() < 0.0001:
		return Vector3.ZERO
	var fwd: Vector3 = flat_desired.normalized()

	if space_state == null or probe_distance <= 0.0:
		return fwd

	var typed_exclude: Array[RID] = []
	for item in exclude_rids:
		if item is RID:
			typed_exclude.append(item)

	var ray_origin: Vector3 = origin + Vector3(0.0, ray_height_offset, 0.0)
	var angle_rad: float = deg_to_rad(whisker_angle_deg)
	var dir_left: Vector3 = fwd.rotated(Vector3.UP, angle_rad).normalized()
	var dir_right: Vector3 = fwd.rotated(Vector3.UP, -angle_rad).normalized()
	var side_dist: float = probe_distance * 0.9

	var hit_fwd: Dictionary = _cast_ray(space_state, ray_origin, fwd, probe_distance, typed_exclude)
	var hit_left: Dictionary = _cast_ray(space_state, ray_origin, dir_left, side_dist, typed_exclude)
	var hit_right: Dictionary = _cast_ray(space_state, ray_origin, dir_right, side_dist, typed_exclude)

	var has_fwd: bool = not hit_fwd.is_empty()
	var has_left: bool = not hit_left.is_empty()
	var has_right: bool = not hit_right.is_empty()

	if not has_fwd and not has_left and not has_right:
		return fwd

	var clear_fwd: float = 1.0 if not has_fwd else clampf(ray_origin.distance_to(hit_fwd["position"]) / probe_distance, 0.0, 1.0)
	var clear_left: float = 1.0 if not has_left else clampf(ray_origin.distance_to(hit_left["position"]) / side_dist, 0.0, 1.0)
	var clear_right: float = 1.0 if not has_right else clampf(ray_origin.distance_to(hit_right["position"]) / side_dist, 0.0, 1.0)

	if not has_fwd:
		if has_left and not has_right:
			var weight: float = clampf(1.0 - clear_left, 0.15, 0.85)
			return fwd.lerp(dir_right, weight).normalized()
		if has_right and not has_left:
			var weight: float = clampf(1.0 - clear_right, 0.15, 0.85)
			return fwd.lerp(dir_left, weight).normalized()
		# Both sides hit while forward is open: bias slightly toward clearer side.
		if clear_left > clear_right + 0.05:
			return fwd.lerp(dir_left, 0.25).normalized()
		if clear_right > clear_left + 0.05:
			return fwd.lerp(dir_right, 0.25).normalized()
		return fwd

	# Forward whisker hit an obstacle: steer toward the clearer side.
	var urgency: float = clampf(1.25 - clear_fwd, 0.45, 1.0)
	var steer_angle: float = deg_to_rad(65.0) * urgency

	if clear_left > clear_right + 0.05:
		return fwd.rotated(Vector3.UP, steer_angle).normalized()
	if clear_right > clear_left + 0.05:
		return fwd.rotated(Vector3.UP, -steer_angle).normalized()

	# Tight frontline corridor fallback: probe wider +/-60 deg whiskers when all 3 forward rays are blocked.
	var wide_rad: float = deg_to_rad(60.0)
	var wide_left: Vector3 = fwd.rotated(Vector3.UP, wide_rad).normalized()
	var wide_right: Vector3 = fwd.rotated(Vector3.UP, -wide_rad).normalized()
	var hit_wl: Dictionary = _cast_ray(space_state, ray_origin, wide_left, side_dist, typed_exclude)
	var hit_wr: Dictionary = _cast_ray(space_state, ray_origin, wide_right, side_dist, typed_exclude)
	var clear_wl: float = 1.0 if hit_wl.is_empty() else clampf(ray_origin.distance_to(hit_wl["position"]) / side_dist, 0.0, 1.0)
	var clear_wr: float = 1.0 if hit_wr.is_empty() else clampf(ray_origin.distance_to(hit_wr["position"]) / side_dist, 0.0, 1.0)
	if clear_wl > clear_wr + 0.08:
		return wide_left
	if clear_wr > clear_wl + 0.08:
		return wide_right

	# Symmetric blockage: slide along the obstacle surface normal tangent, or turn left.
	if hit_fwd.has("normal"):
		var normal: Vector3 = hit_fwd["normal"]
		var flat_normal := Vector3(normal.x, 0.0, normal.z)
		if flat_normal.length_squared() > 0.0001:
			flat_normal = flat_normal.normalized()
			var tangent_a := Vector3(-flat_normal.z, 0.0, flat_normal.x)
			var tangent_b := -tangent_a
			if tangent_a.dot(fwd) >= tangent_b.dot(fwd):
				return tangent_a.normalized()
			return tangent_b.normalized()

	return fwd.rotated(Vector3.UP, deg_to_rad(75.0)).normalized()


func _cast_ray(
	space_state: PhysicsDirectSpaceState3D,
	from: Vector3,
	dir: Vector3,
	distance: float,
	exclude_rids: Array[RID]
) -> Dictionary:
	if _ray_query == null:
		_ray_query = PhysicsRayQueryParameters3D.new()
		_ray_query.collide_with_areas = false
		_ray_query.collide_with_bodies = true
	_ray_query.from = from
	_ray_query.to = from + dir * distance
	_ray_query.collision_mask = collision_mask
	_ray_query.exclude = exclude_rids
	var hit: Dictionary = space_state.intersect_ray(_ray_query)
	if not hit.is_empty() and hit.has("normal"):
		var normal: Vector3 = hit["normal"]
		if normal.y >= walkable_slope_normal_y:
			return {}
	return hit
