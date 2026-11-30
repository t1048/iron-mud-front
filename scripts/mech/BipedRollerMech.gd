class_name BipedRollerMech
extends MechBase

@export var max_forward_speed: float = 14.0
@export var max_strafe_speed: float = 7.0
@export var max_reverse_speed: float = 6.0
@export var acceleration: float = 16.0
@export var normal_traction: float = 13.0
@export var coast_deceleration: float = 7.5
@export var drift_traction: float = 5.5
@export var lower_turn_speed: float = 6.5
@export var drift_min_speed: float = 4.5
@export var drift_slip_angle_deg: float = 32.0
@export var drift_hold_time: float = 0.25

var leg_animator: LegSuspensionAnimator = null
var turn_pick: TurnPickComponent = null

var _drifting: bool = false
var _drift_timer: float = 0.0


func _ready() -> void:
	mech_type = "biped_roller"
	if mech_display_name == "Base Mech":
		mech_display_name = "Biped Roller (Assault)"
	upper_turn_speed = 12.0
	super._ready()
	leg_animator = get_node_or_null("LegSuspensionAnimator") as LegSuspensionAnimator
	_ensure_turn_pick_setup()
	if weathering != null and is_instance_valid(weathering):
		weathering.refresh_materials()


func _ensure_turn_pick_setup() -> void:
	turn_pick = get_node_or_null("TurnPickComponent") as TurnPickComponent
	if turn_pick == null:
		turn_pick = TurnPickComponent.new()
		turn_pick.name = "TurnPickComponent"
		add_child(turn_pick)
	turn_pick.bind_from_parent()


func _apply_mobility_preset(move_speed: float, turn_speed: float) -> void:
	max_forward_speed = maxf(1.0, move_speed)
	max_strafe_speed = maxf(1.0, move_speed * 0.5)
	max_reverse_speed = maxf(1.0, move_speed * 0.43)
	lower_turn_speed = maxf(0.5, turn_speed)


func _update_movement(input_state: MechInputState, delta: float) -> void:
	_apply_gravity(delta)

	var move_mult: float = _get_move_speed_multiplier()
	var turn_mult: float = _get_turn_speed_multiplier()
	var drift_mult: float = _get_drift_control_multiplier()

	var eff_forward_speed: float = max_forward_speed * move_mult
	var eff_strafe_speed: float = max_strafe_speed * move_mult
	var eff_reverse_speed: float = max_reverse_speed * move_mult

	var move_in: Vector2 = input_state.move_dir
	if move_in.length() > 1.0:
		move_in = move_in.normalized()

	var cam_forward := Vector3(-sin(input_state.aim_yaw), 0.0, -cos(input_state.aim_yaw))
	var cam_right := Vector3(cos(input_state.aim_yaw), 0.0, -sin(input_state.aim_yaw))

	var forward_limit: float = eff_forward_speed if move_in.y >= 0.0 else eff_reverse_speed
	var desired_horiz: Vector3 = (
		cam_right * (move_in.x * eff_strafe_speed)
		+ cam_forward * (move_in.y * forward_limit)
	)

	var current_horiz := Vector3(velocity.x, 0.0, velocity.z)
	var current_speed: float = current_horiz.length()
	var has_input: bool = move_in.length_squared() > 0.01
	var slip_threshold_rad: float = deg_to_rad(drift_slip_angle_deg)

	var trigger_drift: bool = false
	if has_input and current_speed >= drift_min_speed and desired_horiz.length_squared() > 0.01:
		var vel_dir: Vector3 = current_horiz / current_speed
		var desired_dir: Vector3 = desired_horiz.normalized()
		var slip_angle: float = vel_dir.angle_to(desired_dir)
		var projected_desired: float = desired_horiz.dot(vel_dir)
		if slip_angle >= slip_threshold_rad or (current_speed - projected_desired) >= 6.0:
			trigger_drift = true

	if trigger_drift:
		_drift_timer = drift_hold_time
	elif _drift_timer > 0.0:
		_drift_timer = maxf(0.0, _drift_timer - delta)

	_drifting = _drift_timer > 0.0 and current_speed >= 2.0

	var tp_active: bool = false
	var tp_turn_mult: float = 1.0
	var tp_squat: float = 0.0
	var new_horiz: Vector3

	if turn_pick != null:
		var tp_res: Dictionary = turn_pick.step_turnpick(
			delta,
			current_horiz,
			desired_horiz,
			has_input,
			is_on_floor(),
			move_mult,
			drift_mult
		)
		tp_active = bool(tp_res.get("active", false))
		tp_turn_mult = float(tp_res.get("turn_rate_mult", 1.0))
		tp_squat = float(tp_res.get("squat_drop", 0.0))
		if tp_active:
			_drift_timer = maxf(_drift_timer, drift_hold_time)
			_drifting = true
			new_horiz = tp_res.get("velocity_horiz", current_horiz) as Vector3
		else:
			var rate: float
			if not has_input:
				rate = coast_deceleration
			elif _drifting:
				rate = drift_traction * drift_mult
			elif desired_horiz.length() > current_speed:
				rate = acceleration * move_mult
			else:
				rate = normal_traction * drift_mult
			new_horiz = current_horiz.move_toward(desired_horiz, rate * delta)
	else:
		var rate: float
		if not has_input:
			rate = coast_deceleration
		elif _drifting:
			rate = drift_traction * drift_mult
		elif desired_horiz.length() > current_speed:
			rate = acceleration * move_mult
		else:
			rate = normal_traction * drift_mult
		new_horiz = current_horiz.move_toward(desired_horiz, rate * delta)

	velocity.x = new_horiz.x
	velocity.z = new_horiz.z

	if lower_body != null and new_horiz.length() > 0.35:
		var move_yaw: float = atan2(-new_horiz.x, -new_horiz.z)
		var target_lower_yaw: float = wrapf(move_yaw - global_rotation.y, -PI, PI)
		var turn_weight: float = clampf(lower_turn_speed * turn_mult * tp_turn_mult * delta, 0.0, 1.0)
		lower_body.rotation.y = lerp_angle(lower_body.rotation.y, target_lower_yaw, turn_weight)

	var pre_slide_vy: float = velocity.y
	move_and_slide()

	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()
	if leg_animator != null:
		leg_animator.set_extra_body_drop(tp_squat)
		var reported_vy: float = pre_slide_vy if (is_on_floor() and pre_slide_vy < -0.5) else velocity.y
		leg_animator.step_suspension(delta, reported_vy, is_on_floor(), horiz_speed)

	if dust_vfx != null:
		var emit_dust: bool = tp_active or _drifting or horiz_speed > 6.5
		var dust_intensity: float = 1.9 if tp_active else (1.6 if _drifting else clampf(horiz_speed / max_forward_speed, 0.4, 1.0))
		dust_vfx.set_emitting(emit_dust, dust_intensity)
		dust_vfx.set_drift_sparks(tp_active or _drifting)


func _on_weapon_fired(recoil_strength: float) -> void:
	super._on_weapon_fired(recoil_strength)
	if leg_animator != null:
		leg_animator.apply_shock_impulse(maxf(0.24, recoil_strength * 0.75))


func get_leg_animator() -> LegSuspensionAnimator:
	return leg_animator


func get_turn_pick() -> TurnPickComponent:
	return turn_pick


func is_drifting() -> bool:
	return _drifting


func is_turnpicking() -> bool:
	return turn_pick != null and turn_pick.is_active()
