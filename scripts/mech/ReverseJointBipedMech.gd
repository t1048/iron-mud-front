class_name ReverseJointBipedMech
extends BipedRollerMech


func _ready() -> void:
	super._ready()
	mech_type = "biped_reverse"
	if role_id == "assault":
		role_id = "recon"
	if mech_display_name == "Base Mech" or mech_display_name == "Biped Roller (Assault)":
		mech_display_name = "遊撃（逆関節）"
	upper_turn_speed = 14.0
	if leg_animator != null:
		leg_animator.mode = "reverse_joint"
		leg_animator.spring_stiffness = 64.0
		leg_animator.spring_damping = 11.2
		leg_animator.max_knee_bend_deg = 42.0
		leg_animator.bind_from_parent()
	if turn_pick != null:
		turn_pick.brake_deceleration = 26.5
		turn_pick.pivot_accel_boost = 18.5
		turn_pick.absorb_hold_duration = 0.07
		turn_pick.min_pivot_duration = 0.28
		turn_pick.max_pivot_duration = 0.78
		turn_pick.pivot_turn_boost = 2.3
		turn_pick.brace_compression_target = 0.94
		turn_pick.cooldown_duration = 0.36
		turn_pick.bind_from_parent()


func _apply_mobility_preset(move_speed: float, turn_speed: float) -> void:
	max_forward_speed = maxf(1.0, move_speed)
	max_strafe_speed = maxf(1.0, move_speed * 0.54)
	max_reverse_speed = maxf(1.0, move_speed * 0.46)
	lower_turn_speed = maxf(0.5, turn_speed)
