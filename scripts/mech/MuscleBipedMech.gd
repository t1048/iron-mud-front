class_name MuscleBipedMech
extends BipedRollerMech


func _ready() -> void:
	super._ready()
	mech_type = "biped_muscle"
	if role_id == "assault":
		role_id = "striker"
	if mech_display_name == "Base Mech" or mech_display_name == "Biped Roller (Assault)":
		mech_display_name = "強襲（人工筋脚）"
	upper_turn_speed = 15.0
	acceleration = 28.0
	normal_traction = 24.0
	coast_deceleration = 20.0
	drift_traction = 20.0
	drift_min_speed = 999.0
	if leg_animator != null:
		leg_animator.mode = "muscle_biped"
		leg_animator.spring_stiffness = 58.0
		leg_animator.spring_damping = 10.0
		leg_animator.max_knee_bend_deg = 38.0
		leg_animator.rest_knee_angle_deg = 26.0
		leg_animator.bind_from_parent()


func _ensure_turn_pick_setup() -> void:
	# Muscle-fiber bipedal legs walk/run directly without roller turn-pick spikes.
	turn_pick = null


func _apply_mobility_preset(move_speed: float, turn_speed: float) -> void:
	max_forward_speed = maxf(1.0, move_speed)
	max_strafe_speed = maxf(1.0, move_speed * 0.75)
	max_reverse_speed = maxf(1.0, move_speed * 0.66)
	lower_turn_speed = maxf(0.5, turn_speed)
