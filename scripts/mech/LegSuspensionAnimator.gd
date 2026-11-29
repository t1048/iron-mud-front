class_name LegSuspensionAnimator
extends Node

@export_enum("standard_biped", "reverse_joint", "quad_tank") var mode: String = "standard_biped"
@export var spring_stiffness: float = 55.0
@export var spring_damping: float = 10.5
@export var max_pelvis_drop: float = 0.32
@export var landing_impact_scale: float = 0.30
@export var landing_min_speed: float = 1.0
@export var slope_bump_scale: float = 0.14
@export var recoil_impulse_scale: float = 0.75
@export var impulse_velocity_gain: float = 7.5
@export var max_knee_bend_deg: float = 36.0
@export var rest_knee_angle_deg: float = 12.0
@export var stride_bob_amount: float = 0.025

var compression: float = 0.0
var compression_velocity: float = 0.0

var _was_on_floor: bool = true
var _prev_vertical_vel: float = 0.0
var _airborne_max_fall_speed: float = 0.0
var _initialized: bool = false
var _motion_phase: float = 0.0
var _current_knee_bend_rad: float = 0.0
var _extra_body_drop: float = 0.0

# Cached scene nodes
var _lower_body: Node3D = null
var _upper_body: Node3D = null
var _pelvis: Node3D = null
var _chassis_hull: Node3D = null
var _front_glacis: Node3D = null

# Biped / reverse-joint leg joints
var _left_leg: Node3D = null
var _right_leg: Node3D = null
var _left_upper: Node3D = null
var _right_upper: Node3D = null
var _left_knee: Node3D = null
var _right_knee: Node3D = null
var _left_foot: Node3D = null
var _right_foot: Node3D = null

# Quad tank 4-leg joints
var _quad_legs: Array[Dictionary] = []

# Base positions recorded at bind time
var _base_upper_y: float = 1.55
var _base_pelvis_y: float = 1.35
var _base_left_leg_y: float = 1.24
var _base_right_leg_y: float = 1.24
var _base_hull_y: float = 1.05
var _base_glacis_y: float = 1.0
var _nodes_bound: bool = false


func _ready() -> void:
	bind_from_parent()
	_apply_pose(0.0, 0.0, true)


func bind_from_parent() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return
	_lower_body = parent_node.get_node_or_null("LowerBody") as Node3D
	_upper_body = parent_node.get_node_or_null("UpperBody") as Node3D
	if _upper_body != null:
		_base_upper_y = _upper_body.position.y

	if _lower_body == null:
		_nodes_bound = false
		return

	if mode == "quad_tank":
		_bind_quad_nodes()
	else:
		_bind_biped_nodes()
	_nodes_bound = true


func _bind_biped_nodes() -> void:
	_pelvis = _lower_body.get_node_or_null("Pelvis") as Node3D
	if _pelvis != null:
		_base_pelvis_y = _pelvis.position.y

	_left_leg = _lower_body.get_node_or_null("LeftLeg") as Node3D
	_right_leg = _lower_body.get_node_or_null("RightLeg") as Node3D

	if _left_leg != null:
		_base_left_leg_y = _left_leg.position.y
		_left_upper = _left_leg.get_node_or_null("UpperLeg") as Node3D
		if _left_upper != null:
			_left_knee = _left_upper.get_node_or_null("KneePivot") as Node3D
			if _left_knee != null:
				_left_foot = _left_knee.get_node_or_null("RollerFoot") as Node3D

	if _right_leg != null:
		_base_right_leg_y = _right_leg.position.y
		_right_upper = _right_leg.get_node_or_null("UpperLeg") as Node3D
		if _right_upper != null:
			_right_knee = _right_upper.get_node_or_null("KneePivot") as Node3D
			if _right_knee != null:
				_right_foot = _right_knee.get_node_or_null("RollerFoot") as Node3D


func _bind_quad_nodes() -> void:
	_chassis_hull = _lower_body.get_node_or_null("ChassisHull") as Node3D
	_front_glacis = _lower_body.get_node_or_null("FrontGlacis") as Node3D
	if _chassis_hull != null:
		_base_hull_y = _chassis_hull.position.y
	if _front_glacis != null:
		_base_glacis_y = _front_glacis.position.y

	_quad_legs.clear()
	for leg_name: String in ["LegFL", "LegFR", "LegRL", "LegRR"]:
		var leg_root: Node3D = _lower_body.get_node_or_null(leg_name) as Node3D
		if leg_root == null:
			continue
		var upper_strut: Node3D = leg_root.get_node_or_null("UpperStrut") as Node3D
		var knee_pivot: Node3D = null
		var foot_pad: Node3D = null
		if upper_strut != null:
			knee_pivot = upper_strut.get_node_or_null("KneePivot") as Node3D
			if knee_pivot != null:
				foot_pad = knee_pivot.get_node_or_null("FootPad") as Node3D
		_quad_legs.append({
			"root": leg_root,
			"base_y": leg_root.position.y,
			"upper": upper_strut,
			"knee": knee_pivot,
			"foot": foot_pad,
		})


func set_extra_body_drop(drop_meters: float) -> void:
	_extra_body_drop = maxf(0.0, drop_meters)


func apply_shock_impulse(strength: float) -> void:
	if strength <= 0.0:
		return
	compression_velocity = clampf(compression_velocity + strength * impulse_velocity_gain, -14.0, 14.0)


func step_suspension(
	delta: float,
	vertical_vel: float,
	is_on_floor: bool,
	horizontal_speed: float,
	recoil_impulse: float = 0.0
) -> float:
	if delta <= 0.0:
		return compression
	if not _nodes_bound:
		bind_from_parent()

	var dt: float = minf(delta, 0.05)

	if not _initialized:
		_was_on_floor = is_on_floor
		_prev_vertical_vel = vertical_vel
		_initialized = true
	else:
		if not is_on_floor:
			_airborne_max_fall_speed = maxf(_airborne_max_fall_speed, maxf(0.0, -vertical_vel))
		else:
			if not _was_on_floor:
				var impact_speed: float = maxf(
					_airborne_max_fall_speed,
					maxf(maxf(0.0, -_prev_vertical_vel), maxf(0.0, -vertical_vel))
				)
				if impact_speed >= landing_min_speed:
					apply_shock_impulse(impact_speed * landing_impact_scale)
				_airborne_max_fall_speed = 0.0
			else:
				var dv_y: float = vertical_vel - _prev_vertical_vel
				if dv_y > 1.5:
					apply_shock_impulse(clampf((dv_y - 1.5) * slope_bump_scale, 0.0, 0.45))

	if recoil_impulse > 0.0:
		apply_shock_impulse(recoil_impulse * recoil_impulse_scale)

	var target_comp: float = 0.0
	if is_on_floor and horizontal_speed > 0.5:
		_motion_phase += dt * clampf(horizontal_speed * 0.9, 2.0, 14.0)
		target_comp = clampf(horizontal_speed * 0.003, 0.0, 0.04)
	else:
		_motion_phase = move_toward(_motion_phase, 0.0, dt * 2.0)

	var spring_accel: float = -spring_stiffness * (compression - target_comp) - spring_damping * compression_velocity
	compression_velocity += spring_accel * dt
	compression += compression_velocity * dt

	if compression < 0.0:
		compression = 0.0
		if compression_velocity < 0.0:
			compression_velocity = 0.0
	elif compression > 1.0:
		compression = 1.0
		if compression_velocity > 0.0:
			compression_velocity = 0.0

	_was_on_floor = is_on_floor
	_prev_vertical_vel = vertical_vel

	_apply_pose(dt, horizontal_speed, is_on_floor)
	return compression


func get_compression() -> float:
	return compression


func get_knee_bend_rad() -> float:
	return _current_knee_bend_rad


func _apply_pose(_delta: float, horizontal_speed: float, is_on_floor: bool) -> void:
	var stride_bob: float = 0.0
	if is_on_floor and horizontal_speed > 0.5:
		stride_bob = sin(_motion_phase) * stride_bob_amount * clampf(horizontal_speed / 10.0, 0.0, 1.0)

	match mode:
		"standard_biped":
			_apply_standard_biped_pose(stride_bob)
		"reverse_joint":
			_apply_reverse_joint_pose(stride_bob)
		"quad_tank":
			_apply_quad_tank_pose(stride_bob)


func _apply_standard_biped_pose(stride_bob: float) -> void:
	var rest_rad: float = deg_to_rad(rest_knee_angle_deg)
	var extra_rad: float = deg_to_rad(max_knee_bend_deg) * compression
	var alpha: float = rest_rad + extra_rad
	var knee_bend: float = -2.0 * alpha
	_current_knee_bend_rad = -2.0 * extra_rad

	# Exact kinematic vertical drop for equal thigh/shin lengths (~0.58m each)
	var limb_len: float = 0.58
	var kinematic_drop: float = 2.0 * limb_len * (cos(rest_rad) - cos(alpha))
	var body_drop: float = clampf(kinematic_drop, 0.0, max_pelvis_drop + 0.12) + _extra_body_drop + stride_bob

	if _pelvis != null:
		_pelvis.position.y = _base_pelvis_y - body_drop
	if _upper_body != null:
		_upper_body.position.y = _base_upper_y - body_drop
	if _left_leg != null:
		_left_leg.position.y = _base_left_leg_y - body_drop
	if _right_leg != null:
		_right_leg.position.y = _base_right_leg_y - body_drop

	# Standard biped: thigh pitches forward (+X rotates downward limb toward -Z),
	# knee tucks shin backward (-2*alpha), roller foot counter-rotates (+alpha) to stay flat.
	if _left_upper != null:
		_left_upper.rotation.x = alpha
	if _left_knee != null:
		_left_knee.rotation.x = knee_bend
	if _left_foot != null:
		_left_foot.rotation.x = alpha

	if _right_upper != null:
		_right_upper.rotation.x = alpha
	if _right_knee != null:
		_right_knee.rotation.x = knee_bend
	if _right_foot != null:
		_right_foot.rotation.x = alpha


func _apply_reverse_joint_pose(stride_bob: float) -> void:
	var rest_rad: float = deg_to_rad(maxf(rest_knee_angle_deg, 24.0))
	var extra_rad: float = deg_to_rad(max_knee_bend_deg) * compression
	var alpha: float = rest_rad + extra_rad
	var beta: float = alpha * 0.85
	var rest_beta: float = rest_rad * 0.85

	# Reverse-joint: thigh angles backward-down (-X rotates downward limb toward +Z),
	# backward-pointing knee flexes forward (+alpha + beta), foot counter-rotates (-beta).
	var reverse_knee_angle: float = alpha + beta
	_current_knee_bend_rad = extra_rad * 1.85

	var l1: float = 0.62
	var l2: float = 0.74
	var rest_h: float = l1 * cos(rest_rad) + l2 * cos(rest_beta)
	var curr_h: float = l1 * cos(alpha) + l2 * cos(beta)
	var kinematic_drop: float = maxf(0.0, rest_h - curr_h)
	var body_drop: float = clampf(kinematic_drop, 0.0, max_pelvis_drop + 0.16) + _extra_body_drop + stride_bob

	if _pelvis != null:
		_pelvis.position.y = _base_pelvis_y - body_drop
	if _upper_body != null:
		_upper_body.position.y = _base_upper_y - body_drop
	if _left_leg != null:
		_left_leg.position.y = _base_left_leg_y - body_drop
	if _right_leg != null:
		_right_leg.position.y = _base_right_leg_y - body_drop

	if _left_upper != null:
		_left_upper.rotation.x = -alpha
	if _left_knee != null:
		_left_knee.rotation.x = reverse_knee_angle
	if _left_foot != null:
		_left_foot.rotation.x = -beta

	if _right_upper != null:
		_right_upper.rotation.x = -alpha
	if _right_knee != null:
		_right_knee.rotation.x = reverse_knee_angle
	if _right_foot != null:
		_right_foot.rotation.x = -beta


func _apply_quad_tank_pose(stride_bob: float) -> void:
	var comp_drop: float = compression * max_pelvis_drop
	var total_drop: float = comp_drop + _extra_body_drop + stride_bob
	var effective_ratio: float = clampf(compression + (_extra_body_drop / maxf(0.05, max_pelvis_drop)) * 0.85, 0.0, 1.35)

	var rest_hip_rad: float = deg_to_rad(12.0)
	var extra_bend: float = deg_to_rad(max_knee_bend_deg) * effective_ratio
	var hip_angle: float = rest_hip_rad + extra_bend
	var splay_angle: float = deg_to_rad(8.0) + extra_bend * 0.25
	_current_knee_bend_rad = deg_to_rad(max_knee_bend_deg) * compression

	if _chassis_hull != null:
		_chassis_hull.position.y = _base_hull_y - total_drop
	if _front_glacis != null:
		_front_glacis.position.y = _base_glacis_y - total_drop
	if _upper_body != null:
		_upper_body.position.y = _base_upper_y - total_drop

	for leg_entry: Dictionary in _quad_legs:
		var leg_root: Node3D = leg_entry["root"] as Node3D
		var upper_strut: Node3D = leg_entry["upper"] as Node3D
		var knee_pivot: Node3D = leg_entry["knee"] as Node3D
		var foot_pad: Node3D = leg_entry["foot"] as Node3D
		var base_y: float = float(leg_entry["base_y"])

		if leg_root != null:
			leg_root.position.y = base_y - total_drop
		if upper_strut != null:
			upper_strut.rotation.z = hip_angle
		if knee_pivot != null:
			knee_pivot.rotation.z = -hip_angle - splay_angle
		if foot_pad != null:
			foot_pad.rotation.z = splay_angle
