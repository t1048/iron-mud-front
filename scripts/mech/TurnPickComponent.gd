class_name TurnPickComponent
extends Node

enum State {
	IDLE,
	PLANTING,
	PIVOTING,
	RETRACTING,
}

signal turnpick_planted(world_pos: Vector3, side: int)
signal turnpick_pivoting(intensity: float)
signal turnpick_retracted(world_pos: Vector3)
signal turnpick_state_changed(old_state: int, new_state: int)

@export var min_trigger_speed: float = 4.2
@export var reverse_dot_threshold: float = -0.35
@export var plant_duration: float = 0.11
@export var min_pivot_duration: float = 0.34
@export var max_pivot_duration: float = 0.92
@export var absorb_hold_duration: float = 0.10
@export var retract_duration: float = 0.18
@export var cooldown_duration: float = 0.45
@export var brake_deceleration: float = 22.0
@export var pivot_accel_boost: float = 15.0
@export var pivot_turn_boost: float = 1.9
@export var suspension_shock_strength: float = 0.85
@export var squat_drop_amount: float = 0.04
@export var brace_compression_target: float = 0.88
@export var brace_pitch_deg: float = 11.5
@export var brace_roll_deg: float = 5.5
@export var camera_shake_trauma: float = 0.24
@export var grind_camera_trauma_max: float = 0.20
@export var spike_deploy_length: float = 0.56
@export var skid_gouge_lifetime: float = 4.5
@export var skid_gouge_spacing: float = 0.42
@export var max_skid_gouges: int = 24

var _state: int = State.IDLE
var _state_timer: float = 0.0
var _absorb_hold_timer: float = 0.0
var _cooldown_timer: float = 0.0
var _deploy_ratio: float = 0.0
var _active_side: int = 1
var _activation_count: int = 0
var _initial_brake_dir: Vector3 = Vector3.ZERO
var _initial_brake_speed: float = 0.0
var _grind_audio_active: bool = false
var _last_gouge_pos: Vector3 = Vector3.ZERO
var _has_last_gouge_pos: bool = false
var _skid_gouges: Array[Dictionary] = []

var _mech: CharacterBody3D = null
var _lower_body: Node3D = null
var _leg_animator: LegSuspensionAnimator = null

var _visuals_bound: bool = false
var _using_procedural_spikes: bool = false
var _left_spikes: Array[Node3D] = []
var _right_spikes: Array[Node3D] = []
var _spike_base_y: Dictionary = {}
var _spark_particles: CPUParticles3D = null
var _mud_particles: CPUParticles3D = null
var _dust_particles: CPUParticles3D = null
var _impact_ring_particles: CPUParticles3D = null
var _gouge_material: StandardMaterial3D = null
var _gouge_mesh: BoxMesh = null
var _audio_manager_cache: Node = null


func _ready() -> void:
	bind_from_parent()


func _exit_tree() -> void:
	if _grind_audio_active:
		_grind_audio_active = false
		var audio_mgr: Node = _get_audio_manager(false)
		if audio_mgr != null and audio_mgr.has_method("set_turnpick_grind"):
			var src_id: int = _mech.get_instance_id() if (_mech != null and is_instance_valid(_mech)) else get_instance_id()
			audio_mgr.call("set_turnpick_grind", false, 0.0, src_id, 0.0)
	_audio_manager_cache = null
	_clear_all_skid_gouges()
	_clear_leg_bracing()


func bind_from_parent() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return
	_mech = parent_node as CharacterBody3D
	_lower_body = parent_node.get_node_or_null("LowerBody") as Node3D
	_leg_animator = parent_node.get_node_or_null("LegSuspensionAnimator") as LegSuspensionAnimator
	rebind_visuals()


func rebind_visuals() -> void:
	_left_spikes.clear()
	_right_spikes.clear()
	_spike_base_y.clear()
	_using_procedural_spikes = false

	if _lower_body == null or not is_instance_valid(_lower_body):
		_visuals_bound = false
		return

	_discover_model_spikes(_lower_body)
	if _left_spikes.is_empty() and _right_spikes.is_empty():
		_create_procedural_spikes()
		_using_procedural_spikes = true

	_ensure_vfx_nodes()
	_visuals_bound = true
	_update_spike_transforms()


func step_turnpick(
	delta: float,
	current_horiz: Vector3,
	desired_horiz: Vector3,
	has_input: bool,
	is_grounded: bool,
	move_mult: float = 1.0,
	drift_mult: float = 1.0
) -> Dictionary:
	var dt: float = maxf(delta, 0.0)
	if not _visuals_bound or _has_invalid_spike_refs():
		rebind_visuals()

	if _cooldown_timer > 0.0:
		_cooldown_timer = maxf(0.0, _cooldown_timer - dt)

	var current_speed: float = current_horiz.length()
	var desired_speed: float = desired_horiz.length()
	var vel_dir: Vector3 = current_horiz / current_speed if current_speed > 0.001 else Vector3.ZERO
	var desired_dir: Vector3 = desired_horiz / desired_speed if desired_speed > 0.001 else Vector3.ZERO

	var result_horiz: Vector3 = current_horiz
	var turn_mult: float = 1.0
	var active: bool = false
	var speed_ratio: float = clampf(current_speed / maxf(_initial_brake_speed, 6.0), 0.0, 1.2)

	match _state:
		State.IDLE:
			_deploy_ratio = move_toward(_deploy_ratio, 0.0, dt * 8.0)
			if _should_trigger(current_speed, desired_speed, vel_dir, desired_dir, has_input, is_grounded):
				_enter_planting(vel_dir, desired_dir, current_speed)
				active = true
				result_horiz = _apply_turnpick_velocity(
					current_horiz,
					desired_horiz,
					desired_dir,
					dt,
					move_mult,
					drift_mult,
					0.82
				)
				turn_mult = pivot_turn_boost

		State.PLANTING:
			active = true
			_state_timer += dt
			var plant_t: float = clampf(_state_timer / maxf(0.01, plant_duration), 0.0, 1.0)
			_deploy_ratio = lerpf(0.25, 1.0, plant_t)
			result_horiz = _apply_turnpick_velocity(
				current_horiz,
				desired_horiz,
				desired_dir,
				dt,
				move_mult,
				drift_mult,
				0.88
			)
			turn_mult = pivot_turn_boost
			_set_audio_grind(true, 1.05, speed_ratio)

			if not is_grounded:
				_enter_retracting()
				active = false
			elif _state_timer >= plant_duration:
				_enter_pivoting()

		State.PIVOTING:
			active = true
			_state_timer += dt
			_deploy_ratio = 1.0
			result_horiz = _apply_turnpick_velocity(
				current_horiz,
				desired_horiz,
				desired_dir,
				dt,
				move_mult,
				drift_mult,
				1.0
			)
			turn_mult = pivot_turn_boost

			var slip_intensity: float = clampf(
				(current_horiz - desired_horiz).length() / 13.5,
				0.30,
				1.35
			)
			var remaining_brake_speed: float = maxf(0.0, current_horiz.dot(_initial_brake_dir))
			speed_ratio = clampf(remaining_brake_speed / maxf(_initial_brake_speed, 5.0), 0.0, 1.2)
			_set_audio_grind(true, slip_intensity, speed_ratio)
			_trigger_grind_camera_rumble(slip_intensity * (0.45 + 0.55 * speed_ratio))
			turnpick_pivoting.emit(slip_intensity)

			var new_proj: float = result_horiz.dot(desired_dir) if desired_speed > 0.01 else 0.0
			var hold_done: bool = _absorb_hold_timer >= absorb_hold_duration
			var reversed_enough: bool = hold_done and desired_speed > 0.01 and new_proj >= minf(desired_speed * 0.38, 1.9)
			var cancelled_by_input: bool = not has_input or (
				_state_timer >= min_pivot_duration
				and desired_speed > 0.01
				and _initial_brake_dir.dot(desired_dir) > 0.5
			)
			if not is_grounded or cancelled_by_input or (
				_state_timer >= min_pivot_duration and (reversed_enough or _state_timer >= max_pivot_duration)
			):
				_enter_retracting()

		State.RETRACTING:
			_state_timer += dt
			var retract_t: float = clampf(_state_timer / maxf(0.01, retract_duration), 0.0, 1.0)
			_deploy_ratio = 1.0 - retract_t
			if _state_timer >= retract_duration:
				_enter_idle()

	_update_spike_transforms()
	_update_leg_bracing(active and is_grounded, result_horiz, speed_ratio)
	_update_vfx(active and is_grounded, current_horiz)
	_update_skid_gouges(dt, active and is_grounded, current_horiz)

	var squat: float = squat_drop_amount * _deploy_ratio if (active or _state == State.RETRACTING) else 0.0
	return {
		"active": active,
		"velocity_horiz": result_horiz,
		"turn_rate_mult": turn_mult,
		"squat_drop": squat,
	}


func get_state() -> int:
	return _state


func get_state_name() -> String:
	match _state:
		State.IDLE:
			return "IDLE"
		State.PLANTING:
			return "PLANTING"
		State.PIVOTING:
			return "PIVOTING"
		State.RETRACTING:
			return "RETRACTING"
	return "UNKNOWN"


func is_active() -> bool:
	return _state == State.PLANTING or _state == State.PIVOTING


func is_deployed() -> bool:
	return _deploy_ratio > 0.05


func get_deploy_ratio() -> float:
	return _deploy_ratio


func get_active_side() -> int:
	return _active_side


func get_cooldown_remaining() -> float:
	return _cooldown_timer


func get_activation_count() -> int:
	return _activation_count


func are_vfx_emitting() -> bool:
	var sparks: bool = _spark_particles != null and is_instance_valid(_spark_particles) and _spark_particles.emitting
	var mud: bool = _mud_particles != null and is_instance_valid(_mud_particles) and _mud_particles.emitting
	var dust: bool = _dust_particles != null and is_instance_valid(_dust_particles) and _dust_particles.emitting
	return sparks or mud or dust


func get_skid_gouge_count() -> int:
	var count: int = 0
	for entry in _skid_gouges:
		var node: Node3D = entry.get("node", null) as Node3D
		if node != null and is_instance_valid(node):
			count += 1
	return count


func get_spike_nodes() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for s in _left_spikes:
		if is_instance_valid(s):
			out.append(s)
	for s in _right_spikes:
		if is_instance_valid(s):
			out.append(s)
	return out


func _should_trigger(
	current_speed: float,
	desired_speed: float,
	vel_dir: Vector3,
	desired_dir: Vector3,
	has_input: bool,
	is_grounded: bool
) -> bool:
	if not is_grounded or not has_input:
		return false
	if _cooldown_timer > 0.0:
		return false
	if current_speed < min_trigger_speed or desired_speed < 0.1:
		return false
	var alignment: float = vel_dir.dot(desired_dir)
	return alignment < reverse_dot_threshold


func _apply_turnpick_velocity(
	current_horiz: Vector3,
	desired_horiz: Vector3,
	desired_dir: Vector3,
	dt: float,
	move_mult: float,
	drift_mult: float,
	phase_scale: float
) -> Vector3:
	if desired_dir.length_squared() < 0.0001:
		return current_horiz.move_toward(Vector3.ZERO, brake_deceleration * phase_scale * dt)

	var leg_factor: float = clampf(0.55 + 0.45 * minf(move_mult, drift_mult), 0.45, 1.2)
	var along_desired: float = current_horiz.dot(desired_dir)
	if along_desired < -0.25:
		# Heavy metal spike gouges into the ground to bleed off opposing inertia
		var brake_rate: float = brake_deceleration * leg_factor * phase_scale
		return current_horiz.move_toward(Vector3.ZERO, brake_rate * dt)

	if _absorb_hold_timer < absorb_hold_duration:
		# Brief weighty beat while knees bottom out and absorb the last of the inertia
		_absorb_hold_timer += dt
		return current_horiz.move_toward(Vector3.ZERO, brake_deceleration * 0.65 * dt)

	# Heavy kick-off into the reversed direction after inertia is absorbed
	var kick_rate: float = pivot_accel_boost * maxf(0.5, move_mult) * phase_scale
	return current_horiz.move_toward(desired_horiz, kick_rate * dt)


func _enter_planting(vel_dir: Vector3, desired_dir: Vector3, entry_speed: float) -> void:
	var old_state: int = _state
	_state = State.PLANTING
	_state_timer = 0.0
	_absorb_hold_timer = 0.0
	_deploy_ratio = 0.25
	_activation_count += 1
	_initial_brake_dir = vel_dir
	_initial_brake_speed = maxf(entry_speed, min_trigger_speed)
	_has_last_gouge_pos = false

	# Choose pivot leg based on turn cross product, or alternate on straight reversal
	var cross_y: float = vel_dir.cross(desired_dir).y
	if absf(cross_y) > 0.15:
		_active_side = -1 if cross_y > 0.0 else 1
	else:
		_active_side = -_active_side

	var world_pos: Vector3 = _get_spike_world_position()
	_notify_audio_plant(world_pos)
	_set_audio_grind(true, 1.05, 1.0)
	_trigger_impact_ring()
	_spawn_skid_gouge(vel_dir, 0.55)

	if _leg_animator != null and is_instance_valid(_leg_animator):
		_leg_animator.apply_shock_impulse(suspension_shock_strength)

	_trigger_camera_shake(camera_shake_trauma)

	turnpick_state_changed.emit(old_state, _state)
	turnpick_planted.emit(world_pos, _active_side)


func _enter_pivoting() -> void:
	var old_state: int = _state
	_state = State.PIVOTING
	_state_timer = 0.0
	_deploy_ratio = 1.0
	turnpick_state_changed.emit(old_state, _state)


func _enter_retracting() -> void:
	var old_state: int = _state
	_state = State.RETRACTING
	_state_timer = 0.0
	_set_audio_grind(false, 0.0, 0.0)
	_has_last_gouge_pos = false
	var world_pos: Vector3 = _get_spike_world_position()
	_notify_audio_retract(world_pos)
	turnpick_state_changed.emit(old_state, _state)
	turnpick_retracted.emit(world_pos)


func _enter_idle() -> void:
	var old_state: int = _state
	_state = State.IDLE
	_state_timer = 0.0
	_absorb_hold_timer = 0.0
	_deploy_ratio = 0.0
	_cooldown_timer = cooldown_duration
	_set_audio_grind(false, 0.0, 0.0)
	_clear_leg_bracing()
	turnpick_state_changed.emit(old_state, _state)


func _has_invalid_spike_refs() -> bool:
	for s in _left_spikes:
		if not is_instance_valid(s):
			return true
	for s in _right_spikes:
		if not is_instance_valid(s):
			return true
	return false


func _discover_model_spikes(root: Node) -> void:
	for child in root.get_children():
		if child is Node3D and str(child.name).contains("TurnPickSpike"):
			var spike_node: Node3D = child as Node3D
			var side: int = _infer_node_side(spike_node)
			if side < 0:
				_left_spikes.append(spike_node)
			else:
				_right_spikes.append(spike_node)
			_spike_base_y[spike_node.get_instance_id()] = spike_node.position.y
		_discover_model_spikes(child)


func _infer_node_side(node: Node3D) -> int:
	var cur: Node = node
	while cur != null and cur != _lower_body:
		var lower_name: String = str(cur.name).to_lower()
		if lower_name.contains("left"):
			return -1
		if lower_name.contains("right"):
			return 1
		cur = cur.get_parent()
	return -1 if node.position.x < 0.0 else 1


func _create_procedural_spikes() -> void:
	var left_parent: Node3D = _find_foot_parent("LeftLeg")
	var right_parent: Node3D = _find_foot_parent("RightLeg")

	var housing_mat := StandardMaterial3D.new()
	housing_mat.albedo_color = Color(0.18, 0.20, 0.22, 1.0)
	housing_mat.metallic = 0.68
	housing_mat.roughness = 0.52

	var spike_mat := StandardMaterial3D.new()
	spike_mat.albedo_color = Color(0.56, 0.58, 0.62, 1.0)
	spike_mat.metallic = 0.88
	spike_mat.roughness = 0.30

	var left_spike: Node3D = _build_spike_assembly(left_parent, -1, housing_mat, spike_mat)
	if left_spike != null:
		_left_spikes.append(left_spike)
		_spike_base_y[left_spike.get_instance_id()] = left_spike.position.y

	var right_spike: Node3D = _build_spike_assembly(right_parent, 1, housing_mat, spike_mat)
	if right_spike != null:
		_right_spikes.append(right_spike)
		_spike_base_y[right_spike.get_instance_id()] = right_spike.position.y


func _find_foot_parent(leg_name: String) -> Node3D:
	if _lower_body == null:
		return null
	var foot := _lower_body.get_node_or_null("%s/UpperLeg/KneePivot/RollerFoot" % leg_name) as Node3D
	if foot != null:
		return foot
	var leg := _lower_body.get_node_or_null(leg_name) as Node3D
	if leg != null:
		return leg
	return _lower_body


func _build_spike_assembly(
	parent_node: Node3D,
	side: int,
	housing_mat: Material,
	spike_mat: Material
) -> Node3D:
	if parent_node == null:
		return null
	var assembly_name: String = "TurnPickAssemblyLeft" if side < 0 else "TurnPickAssemblyRight"
	var existing: Node3D = parent_node.get_node_or_null(assembly_name) as Node3D
	if existing != null:
		var existing_spike: Node3D = existing.get_node_or_null("TurnPickSpike") as Node3D
		if existing_spike != null:
			return existing_spike

	var assembly := Node3D.new()
	assembly.name = assembly_name
	var is_foot: bool = str(parent_node.name) == "RollerFoot"
	if is_foot:
		assembly.position = Vector3(float(side) * 0.31, 0.24, 0.10)
	else:
		assembly.position = Vector3(float(side) * 0.58, 0.36, 0.12)
	parent_node.add_child(assembly)

	var housing := MeshInstance3D.new()
	housing.name = "TurnPickHousing"
	var housing_mesh := CylinderMesh.new()
	housing_mesh.top_radius = 0.068
	housing_mesh.bottom_radius = 0.062
	housing_mesh.height = 0.34
	housing_mesh.radial_segments = 10
	housing_mesh.material = housing_mat
	housing.mesh = housing_mesh
	housing.position = Vector3(0.0, 0.08, 0.0)
	assembly.add_child(housing)

	var spike_root := Node3D.new()
	spike_root.name = "TurnPickSpike"
	spike_root.position = Vector3(0.0, 0.02, 0.0)
	assembly.add_child(spike_root)

	var shaft := MeshInstance3D.new()
	shaft.name = "SpikeShaft"
	var shaft_mesh := CylinderMesh.new()
	shaft_mesh.top_radius = 0.044
	shaft_mesh.bottom_radius = 0.036
	shaft_mesh.height = 0.36
	shaft_mesh.radial_segments = 8
	shaft_mesh.material = spike_mat
	shaft.mesh = shaft_mesh
	shaft.position = Vector3(0.0, -0.04, 0.0)
	spike_root.add_child(shaft)

	var tip := MeshInstance3D.new()
	tip.name = "SpikeTip"
	var tip_mesh := CylinderMesh.new()
	tip_mesh.top_radius = 0.036
	tip_mesh.bottom_radius = 0.005
	tip_mesh.height = 0.22
	tip_mesh.radial_segments = 8
	tip_mesh.material = spike_mat
	tip.mesh = tip_mesh
	tip.position = Vector3(0.0, -0.32, 0.0)
	spike_root.add_child(tip)

	return spike_root


func _update_spike_transforms() -> void:
	for s in _left_spikes:
		if not is_instance_valid(s):
			continue
		var base_y: float = float(_spike_base_y.get(s.get_instance_id(), s.position.y))
		var ext: float = _deploy_ratio if _active_side < 0 else (_deploy_ratio * 0.28)
		s.position.y = base_y - ext * spike_deploy_length

	for s in _right_spikes:
		if not is_instance_valid(s):
			continue
		var base_y: float = float(_spike_base_y.get(s.get_instance_id(), s.position.y))
		var ext: float = _deploy_ratio if _active_side > 0 else (_deploy_ratio * 0.28)
		s.position.y = base_y - ext * spike_deploy_length


func _ensure_vfx_nodes() -> void:
	if _lower_body == null or not is_instance_valid(_lower_body):
		return

	if _spark_particles == null or not is_instance_valid(_spark_particles):
		_spark_particles = _lower_body.get_node_or_null("TurnPickSparkParticles") as CPUParticles3D
	if _spark_particles == null:
		_spark_particles = CPUParticles3D.new()
		_spark_particles.name = "TurnPickSparkParticles"
		_spark_particles.emitting = false
		_spark_particles.amount = 56
		_spark_particles.lifetime = 0.34
		_spark_particles.one_shot = false
		_spark_particles.explosiveness = 0.16
		_spark_particles.direction = Vector3(0.0, 0.55, 0.95)
		_spark_particles.spread = 46.0
		_spark_particles.gravity = Vector3(0.0, -14.5, 0.0)
		_spark_particles.initial_velocity_min = 5.5
		_spark_particles.initial_velocity_max = 12.5
		_spark_particles.scale_amount_min = 0.50
		_spark_particles.scale_amount_max = 1.35
		var spark_mesh := BoxMesh.new()
		spark_mesh.size = Vector3(0.048, 0.048, 0.22)
		var spark_mat := StandardMaterial3D.new()
		spark_mat.albedo_color = Color(1.0, 0.86, 0.32, 1.0)
		spark_mat.emission_enabled = true
		spark_mat.emission = Color(1.0, 0.58, 0.10, 1.0)
		spark_mat.emission_energy_multiplier = 4.6
		spark_mesh.material = spark_mat
		_spark_particles.mesh = spark_mesh
		_spark_particles.position = Vector3(0.5, 0.08, 0.12)
		_lower_body.add_child(_spark_particles)

	if _mud_particles == null or not is_instance_valid(_mud_particles):
		_mud_particles = _lower_body.get_node_or_null("TurnPickMudParticles") as CPUParticles3D
	if _mud_particles == null:
		_mud_particles = CPUParticles3D.new()
		_mud_particles.name = "TurnPickMudParticles"
		_mud_particles.emitting = false
		_mud_particles.amount = 34
		_mud_particles.lifetime = 0.56
		_mud_particles.one_shot = false
		_mud_particles.explosiveness = 0.14
		_mud_particles.direction = Vector3(0.0, 0.82, 0.72)
		_mud_particles.spread = 54.0
		_mud_particles.gravity = Vector3(0.0, -7.8, 0.0)
		_mud_particles.initial_velocity_min = 2.8
		_mud_particles.initial_velocity_max = 6.8
		_mud_particles.scale_amount_min = 0.75
		_mud_particles.scale_amount_max = 1.85
		var mud_mesh := BoxMesh.new()
		mud_mesh.size = Vector3(0.18, 0.15, 0.20)
		var mud_mat := StandardMaterial3D.new()
		mud_mat.albedo_color = Color(0.24, 0.19, 0.14, 0.90)
		mud_mat.roughness = 0.96
		mud_mesh.material = mud_mat
		_mud_particles.mesh = mud_mesh
		_mud_particles.position = Vector3(0.5, 0.10, 0.12)
		_lower_body.add_child(_mud_particles)

	if _dust_particles == null or not is_instance_valid(_dust_particles):
		_dust_particles = _lower_body.get_node_or_null("TurnPickDustParticles") as CPUParticles3D
	if _dust_particles == null:
		_dust_particles = CPUParticles3D.new()
		_dust_particles.name = "TurnPickDustParticles"
		_dust_particles.emitting = false
		_dust_particles.amount = 28
		_dust_particles.lifetime = 0.72
		_dust_particles.one_shot = false
		_dust_particles.explosiveness = 0.10
		_dust_particles.direction = Vector3(0.0, 0.65, 0.75)
		_dust_particles.spread = 68.0
		_dust_particles.gravity = Vector3(0.0, 0.6, 0.0)
		_dust_particles.initial_velocity_min = 1.6
		_dust_particles.initial_velocity_max = 4.2
		_dust_particles.scale_amount_min = 1.2
		_dust_particles.scale_amount_max = 2.8
		var dust_mesh := BoxMesh.new()
		dust_mesh.size = Vector3(0.28, 0.24, 0.28)
		var dust_mat := StandardMaterial3D.new()
		dust_mat.albedo_color = Color(0.46, 0.42, 0.36, 0.48)
		dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dust_mat.roughness = 1.0
		dust_mesh.material = dust_mat
		_dust_particles.mesh = dust_mesh
		_dust_particles.position = Vector3(0.5, 0.14, 0.12)
		_lower_body.add_child(_dust_particles)

	if _impact_ring_particles == null or not is_instance_valid(_impact_ring_particles):
		_impact_ring_particles = _lower_body.get_node_or_null("TurnPickImpactRing") as CPUParticles3D
	if _impact_ring_particles == null:
		_impact_ring_particles = CPUParticles3D.new()
		_impact_ring_particles.name = "TurnPickImpactRing"
		_impact_ring_particles.emitting = false
		_impact_ring_particles.amount = 24
		_impact_ring_particles.lifetime = 0.45
		_impact_ring_particles.one_shot = true
		_impact_ring_particles.explosiveness = 0.92
		_impact_ring_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
		_impact_ring_particles.emission_ring_radius = 0.28
		_impact_ring_particles.emission_ring_inner_radius = 0.12
		_impact_ring_particles.emission_ring_height = 0.05
		_impact_ring_particles.emission_ring_axis = Vector3.UP
		_impact_ring_particles.direction = Vector3(0.0, 0.35, 0.0)
		_impact_ring_particles.spread = 180.0
		_impact_ring_particles.flatness = 0.72
		_impact_ring_particles.gravity = Vector3(0.0, -3.5, 0.0)
		_impact_ring_particles.initial_velocity_min = 3.2
		_impact_ring_particles.initial_velocity_max = 6.2
		_impact_ring_particles.scale_amount_min = 0.9
		_impact_ring_particles.scale_amount_max = 2.0
		var ring_mesh := BoxMesh.new()
		ring_mesh.size = Vector3(0.24, 0.16, 0.24)
		var ring_mat := StandardMaterial3D.new()
		ring_mat.albedo_color = Color(0.42, 0.37, 0.31, 0.62)
		ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring_mat.roughness = 0.98
		ring_mesh.material = ring_mat
		_impact_ring_particles.mesh = ring_mesh
		_impact_ring_particles.position = Vector3(0.5, 0.08, 0.12)
		_lower_body.add_child(_impact_ring_particles)


func _trigger_impact_ring() -> void:
	if _impact_ring_particles == null or not is_instance_valid(_impact_ring_particles):
		return
	var local_x: float = float(_active_side) * 0.52
	_impact_ring_particles.position = Vector3(local_x, 0.08, 0.12)
	_impact_ring_particles.restart()
	_impact_ring_particles.emitting = true


func _update_vfx(emitting: bool, current_horiz: Vector3) -> void:
	var local_x: float = float(_active_side) * 0.52
	var spray_local_dir := Vector3(0.0, 0.55, 0.95)
	var speed: float = current_horiz.length()
	if emitting and speed > 0.6 and _lower_body != null and is_instance_valid(_lower_body) and _lower_body.is_inside_tree():
		var world_slide_dir: Vector3 = current_horiz / speed
		var local_slide: Vector3 = _lower_body.global_transform.basis.inverse() * world_slide_dir
		local_slide.y = 0.0
		if local_slide.length_squared() > 0.001:
			local_slide = local_slide.normalized()
			spray_local_dir = Vector3(local_slide.x, 0.52, local_slide.z).normalized()

	var boost: float = clampf(speed / 11.0, 0.45, 1.45)

	if _spark_particles != null and is_instance_valid(_spark_particles):
		_spark_particles.position = Vector3(local_x, 0.08, 0.12)
		_spark_particles.direction = spray_local_dir
		_spark_particles.emitting = emitting
		if emitting:
			_spark_particles.initial_velocity_min = 4.5 * boost
			_spark_particles.initial_velocity_max = 11.5 * boost

	if _mud_particles != null and is_instance_valid(_mud_particles):
		_mud_particles.position = Vector3(local_x, 0.10, 0.12)
		_mud_particles.direction = Vector3(spray_local_dir.x * 0.85, 0.85, spray_local_dir.z * 0.85).normalized()
		_mud_particles.emitting = emitting
		if emitting:
			_mud_particles.initial_velocity_max = 6.2 * boost

	if _dust_particles != null and is_instance_valid(_dust_particles):
		_dust_particles.position = Vector3(local_x, 0.14, 0.12)
		_dust_particles.direction = Vector3(spray_local_dir.x * 0.75, 0.68, spray_local_dir.z * 0.75).normalized()
		_dust_particles.emitting = emitting


func _update_leg_bracing(active: bool, current_horiz: Vector3, speed_ratio: float) -> void:
	if _leg_animator == null or not is_instance_valid(_leg_animator):
		return
	if not active:
		if _state == State.RETRACTING:
			# Ease out knee compression smoothly as the spike pulls out
			_leg_animator.set_bracing_state(brace_compression_target * _deploy_ratio * 0.35, 0.0, 0.0, 0.0)
		else:
			_leg_animator.set_bracing_state(0.0, 0.0, 0.0, 0.0)
		return

	var load_factor: float = clampf(0.45 + 0.55 * speed_ratio, 0.45, 1.0)
	var target_comp: float = brace_compression_target * clampf(_deploy_ratio, 0.4, 1.0) * (0.72 + 0.28 * load_factor)
	# Pitch forward into the direction of inertia, roll slightly into the planted spike leg
	var pitch_rad: float = -deg_to_rad(brace_pitch_deg) * (0.5 + 0.5 * load_factor)
	var roll_rad: float = deg_to_rad(brace_roll_deg) * float(_active_side) * _deploy_ratio
	var vib: float = clampf(0.55 + 0.65 * load_factor, 0.35, 1.25)
	if current_horiz.length() < 0.8 and _absorb_hold_timer > 0.0:
		# Deepest squat & low tremor right as inertia bottoms out
		target_comp = minf(1.0, brace_compression_target * 1.06)
		vib = 0.65
	_leg_animator.set_bracing_state(target_comp, pitch_rad, roll_rad, vib)


func _clear_leg_bracing() -> void:
	if _leg_animator != null and is_instance_valid(_leg_animator):
		_leg_animator.set_bracing_state(0.0, 0.0, 0.0, 0.0)


func _update_skid_gouges(dt: float, active: bool, current_horiz: Vector3) -> void:
	# Age and fade out existing gouge marks
	var idx: int = _skid_gouges.size() - 1
	while idx >= 0:
		var entry: Dictionary = _skid_gouges[idx]
		var node: Node3D = entry.get("node", null) as Node3D
		if node == null or not is_instance_valid(node):
			_skid_gouges.remove_at(idx)
			idx -= 1
			continue
		var age: float = float(entry.get("age", 0.0)) + dt
		var life: float = float(entry.get("lifetime", skid_gouge_lifetime))
		entry["age"] = age
		if age >= life:
			node.queue_free()
			_skid_gouges.remove_at(idx)
		elif age > life * 0.65:
			var fade_t: float = clampf((age - life * 0.65) / maxf(0.01, life * 0.35), 0.0, 1.0)
			node.scale.y = lerpf(1.0, 0.05, fade_t)
			node.scale.x = lerpf(1.0, 0.35, fade_t)
		idx -= 1

	if not active:
		return

	var speed: float = current_horiz.length()
	if speed < 0.75:
		return

	var ground_pos: Vector3 = _get_spike_ground_position()
	if not _has_last_gouge_pos:
		_spawn_skid_gouge(current_horiz / speed, 0.45)
		return

	var dist: float = ground_pos.distance_to(_last_gouge_pos)
	if dist >= skid_gouge_spacing:
		var seg_dir: Vector3 = (ground_pos - _last_gouge_pos)
		seg_dir.y = 0.0
		if seg_dir.length_squared() > 0.0001:
			seg_dir = seg_dir.normalized()
		else:
			seg_dir = current_horiz / speed
		_spawn_skid_gouge(seg_dir, clampf(dist + 0.14, 0.40, 1.35))


func _spawn_skid_gouge(slide_dir: Vector3, seg_length: float) -> void:
	var vfx_parent: Node = _get_world_vfx_parent()
	if vfx_parent == null:
		return

	if _gouge_material == null:
		_gouge_material = StandardMaterial3D.new()
		_gouge_material.albedo_color = Color(0.11, 0.09, 0.07, 1.0)
		_gouge_material.roughness = 0.98
		_gouge_material.metallic = 0.05
	if _gouge_mesh == null:
		_gouge_mesh = BoxMesh.new()
		_gouge_mesh.size = Vector3(0.22, 0.028, 1.0)
		_gouge_mesh.material = _gouge_material

	var ground_pos: Vector3 = _get_spike_ground_position()
	var mid_pos: Vector3 = ground_pos
	if _has_last_gouge_pos:
		mid_pos = _last_gouge_pos.lerp(ground_pos, 0.5)
	mid_pos.y = ground_pos.y

	var gouge := MeshInstance3D.new()
	gouge.name = "TurnPickSkidGouge"
	gouge.mesh = _gouge_mesh
	gouge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vfx_parent.add_child(gouge)
	gouge.global_position = mid_pos
	gouge.scale = Vector3(1.0, 1.0, maxf(0.35, seg_length))
	if slide_dir.length_squared() > 0.0001:
		gouge.rotation.y = atan2(-slide_dir.x, -slide_dir.z)

	_last_gouge_pos = ground_pos
	_has_last_gouge_pos = true

	_skid_gouges.append({
		"node": gouge,
		"age": 0.0,
		"lifetime": skid_gouge_lifetime,
	})
	while _skid_gouges.size() > max_skid_gouges:
		var oldest: Dictionary = _skid_gouges.pop_front()
		var old_node: Node3D = oldest.get("node", null) as Node3D
		if old_node != null and is_instance_valid(old_node):
			old_node.queue_free()


func _clear_all_skid_gouges() -> void:
	for entry in _skid_gouges:
		var node: Node3D = entry.get("node", null) as Node3D
		if node != null and is_instance_valid(node):
			node.queue_free()
	_skid_gouges.clear()
	_has_last_gouge_pos = false


func _get_world_vfx_parent() -> Node:
	if _mech != null and is_instance_valid(_mech) and _mech.get_parent() != null:
		return _mech.get_parent()
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null and tree.current_scene != null:
			return tree.current_scene
	return null


func _get_spike_ground_position() -> Vector3:
	var pos: Vector3 = _get_spike_world_position()
	if _mech != null and is_instance_valid(_mech) and _mech.is_inside_tree():
		pos.y = _mech.global_position.y + 0.015
	return pos


func _get_spike_world_position() -> Vector3:
	var spikes: Array[Node3D] = _left_spikes if _active_side < 0 else _right_spikes
	for s in spikes:
		if is_instance_valid(s) and s.is_inside_tree():
			return s.global_position
	if _mech != null and is_instance_valid(_mech) and _mech.is_inside_tree():
		return _mech.global_position
	return Vector3.ZERO


func _get_audio_manager(allow_tree_lookup: bool = true) -> Node:
	if AudioManager.instance != null and is_instance_valid(AudioManager.instance):
		_audio_manager_cache = AudioManager.instance
		return _audio_manager_cache
	if _audio_manager_cache != null and is_instance_valid(_audio_manager_cache):
		return _audio_manager_cache
	if not allow_tree_lookup or not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var found: Node = tree.get_first_node_in_group("audio_manager")
	if found != null and is_instance_valid(found):
		_audio_manager_cache = found
		return _audio_manager_cache
	return null


func _notify_audio_plant(world_pos: Vector3) -> void:
	var audio_mgr: Node = _get_audio_manager(true)
	if audio_mgr != null and audio_mgr.has_method("play_turnpick_plant"):
		audio_mgr.call("play_turnpick_plant", world_pos)


func _set_audio_grind(active: bool, intensity: float, speed_ratio: float = 1.0) -> void:
	if not active and not _grind_audio_active:
		return
	_grind_audio_active = active
	var audio_mgr: Node = _get_audio_manager(true)
	if audio_mgr == null or not audio_mgr.has_method("set_turnpick_grind"):
		return
	var src_id: int = _mech.get_instance_id() if (_mech != null and is_instance_valid(_mech)) else get_instance_id()
	audio_mgr.call("set_turnpick_grind", active, intensity, src_id, speed_ratio)


func _notify_audio_retract(world_pos: Vector3) -> void:
	var audio_mgr: Node = _get_audio_manager(true)
	if audio_mgr != null and audio_mgr.has_method("play_turnpick_retract"):
		audio_mgr.call("play_turnpick_retract", world_pos)


func _get_active_camera_rig() -> Node:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null or tree.current_scene == null:
		return null
	var scene: Node = tree.current_scene
	if scene.has_method("get_active_mech"):
		var active_mech: Variant = scene.call("get_active_mech")
		if active_mech != _mech:
			return null
	var cam_rig: Node = null
	if scene.has_method("get_camera_rig"):
		cam_rig = scene.call("get_camera_rig") as Node
	if cam_rig == null:
		cam_rig = scene.get_node_or_null("TpsCameraRig")
	if cam_rig != null and is_instance_valid(cam_rig):
		return cam_rig
	return null


func _trigger_camera_shake(trauma: float) -> void:
	if trauma <= 0.0:
		return
	var cam_rig: Node = _get_active_camera_rig()
	if cam_rig != null and cam_rig.has_method("add_shake"):
		cam_rig.call("add_shake", trauma)


func _trigger_grind_camera_rumble(intensity: float) -> void:
	if grind_camera_trauma_max <= 0.0:
		return
	var cam_rig: Node = _get_active_camera_rig()
	if cam_rig == null or not cam_rig.has_method("add_shake"):
		return
	var target_trauma: float = clampf(grind_camera_trauma_max * clampf(intensity, 0.35, 1.15), 0.06, grind_camera_trauma_max)
	var current_trauma: float = float(cam_rig.call("get_shake_trauma")) if cam_rig.has_method("get_shake_trauma") else 0.0
	if target_trauma > current_trauma:
		cam_rig.call("add_shake", target_trauma - current_trauma)
