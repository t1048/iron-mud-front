class_name QuadTankMech
extends MechBase

@export var max_speed: float = 7.5
@export var acceleration: float = 10.0
@export var deceleration: float = 14.0
@export var anchor_brake_decel: float = 36.0
@export var lower_turn_speed: float = 3.5
@export var anchored_hull_drop: float = 0.28
@export var anchor_transition_speed: float = 8.0

var leg_animator: LegSuspensionAnimator = null

var _anchored: bool = false
var _anchor_blend: float = 0.0
var _base_upper_y: float = 1.48
var _base_lower_y: float = 0.0


func _ready() -> void:
	mech_type = "quad_tank"
	if mech_display_name == "Base Mech":
		mech_display_name = "Quadruped Tank (Heavy)"
	upper_turn_speed = 6.5
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.6
	floor_stop_on_slope = true
	floor_constant_speed = true
	super._ready()
	if upper_body != null:
		_base_upper_y = upper_body.position.y
	if lower_body != null:
		_base_lower_y = lower_body.position.y
	leg_animator = get_node_or_null("LegSuspensionAnimator") as LegSuspensionAnimator


func _apply_mobility_preset(move_speed: float, turn_speed: float) -> void:
	max_speed = maxf(1.0, move_speed)
	lower_turn_speed = maxf(0.5, turn_speed)


func _update_movement(input_state: MechInputState, delta: float) -> void:
	_apply_gravity(delta)

	var move_mult: float = _get_move_speed_multiplier()
	var turn_mult: float = _get_turn_speed_multiplier()

	_anchored = input_state.anchor_pressed

	var current_horiz := Vector3(velocity.x, 0.0, velocity.z)
	var desired_horiz := Vector3.ZERO
	var rate: float = deceleration

	if _anchored:
		desired_horiz = Vector3.ZERO
		rate = anchor_brake_decel
	else:
		var move_in: Vector2 = input_state.move_dir
		if move_in.length() > 1.0:
			move_in = move_in.normalized()
		if move_in.length_squared() > 0.01:
			var cam_forward := Vector3(-sin(input_state.aim_yaw), 0.0, -cos(input_state.aim_yaw))
			var cam_right := Vector3(cos(input_state.aim_yaw), 0.0, -sin(input_state.aim_yaw))
			desired_horiz = (cam_right * move_in.x + cam_forward * move_in.y) * (max_speed * move_mult)
			rate = acceleration * move_mult

	var new_horiz: Vector3 = current_horiz.move_toward(desired_horiz, rate * delta)
	velocity.x = new_horiz.x
	velocity.z = new_horiz.z
	if is_on_floor():
		velocity.y = 0.0

	if lower_body != null and not _anchored and new_horiz.length() > 0.35:
		var move_yaw: float = atan2(-new_horiz.x, -new_horiz.z)
		var target_lower_yaw: float = wrapf(move_yaw - global_rotation.y, -PI, PI)
		var turn_weight: float = clampf(lower_turn_speed * turn_mult * delta, 0.0, 1.0)
		lower_body.rotation.y = lerp_angle(lower_body.rotation.y, target_lower_yaw, turn_weight)

	var pre_slide_vy: float = velocity.y
	move_and_slide()

	var target_blend: float = 1.0 if _anchored else 0.0
	_anchor_blend = move_toward(_anchor_blend, target_blend, anchor_transition_speed * delta)
	var drop: float = _anchor_blend * anchored_hull_drop

	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()
	if leg_animator != null:
		leg_animator.set_extra_body_drop(drop)
		var reported_vy: float = pre_slide_vy if (is_on_floor() and pre_slide_vy < -0.5) else velocity.y
		leg_animator.step_suspension(delta, reported_vy, is_on_floor(), horiz_speed)
	else:
		if upper_body != null:
			upper_body.position.y = _base_upper_y - drop
		if lower_body != null:
			lower_body.position.y = _base_lower_y - drop * 0.5

	if dust_vfx != null:
		var anchoring_now: bool = _anchored and _anchor_blend < 0.95
		dust_vfx.set_emitting(anchoring_now or horiz_speed > 4.5, 0.9)
		dust_vfx.set_drift_sparks(false)


func _on_weapon_fired(recoil_strength: float) -> void:
	super._on_weapon_fired(recoil_strength)
	if leg_animator != null:
		var anchor_mult: float = 0.75 if _anchored else 1.0
		leg_animator.apply_shock_impulse(maxf(0.28, recoil_strength * 0.85) * anchor_mult)


func get_leg_animator() -> LegSuspensionAnimator:
	return leg_animator


func is_anchored() -> bool:
	return _anchored
