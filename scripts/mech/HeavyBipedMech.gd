class_name HeavyBipedMech
extends BipedRollerMech


func _ready() -> void:
	super._ready()
	mech_type = "biped_heavy"
	if role_id == "assault":
		role_id = "vanguard"
	if mech_display_name == "Base Mech" or mech_display_name == "Biped Roller (Assault)":
		mech_display_name = "重突撃（陸戦型）"
	upper_turn_speed = 8.5
	acceleration = 12.5
	normal_traction = 11.5
	coast_deceleration = 6.5
	drift_traction = 5.0
	if leg_animator != null:
		leg_animator.mode = "standard_biped"
		leg_animator.spring_stiffness = 48.0
		leg_animator.spring_damping = 11.5
		leg_animator.max_knee_bend_deg = 30.0
		leg_animator.bind_from_parent()
	if turn_pick != null:
		turn_pick.brake_deceleration = 20.0
		turn_pick.pivot_accel_boost = 13.0
		turn_pick.pivot_turn_boost = 1.75
		turn_pick.cooldown_duration = 0.55
		turn_pick.bind_from_parent()


func _apply_mobility_preset(move_speed: float, turn_speed: float) -> void:
	max_forward_speed = maxf(1.0, move_speed)
	max_strafe_speed = maxf(1.0, move_speed * 0.48)
	max_reverse_speed = maxf(1.0, move_speed * 0.42)
	lower_turn_speed = maxf(0.5, turn_speed)
