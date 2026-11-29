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
@export var plant_duration: float = 0.08
@export var min_pivot_duration: float = 0.12
@export var max_pivot_duration: float = 0.42
@export var retract_duration: float = 0.14
@export var cooldown_duration: float = 0.35
@export var brake_deceleration: float = 52.0
@export var pivot_accel_boost: float = 34.0
@export var pivot_turn_boost: float = 2.6
@export var suspension_shock_strength: float = 0.52
@export var squat_drop_amount: float = 0.09
@export var camera_shake_trauma: float = 0.22
@export var spike_deploy_length: float = 0.52

var _state: int = State.IDLE
var _state_timer: float = 0.0
var _cooldown_timer: float = 0.0
var _deploy_ratio: float = 0.0
var _active_side: int = 1
var _activation_count: int = 0
var _initial_brake_dir: Vector3 = Vector3.ZERO
var _grind_audio_active: bool = false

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


func _ready() -> void:
	bind_from_parent()


func _exit_tree() -> void:
	_set_audio_grind(false, 0.0)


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

	match _state:
		State.IDLE:
			_deploy_ratio = move_toward(_deploy_ratio, 0.0, dt * 8.0)
			if _should_trigger(current_speed, desired_speed, vel_dir, desired_dir, has_input, is_grounded):
				_enter_planting(vel_dir, desired_dir)
				active = true
				result_horiz = _apply_turnpick_velocity(
					current_horiz,
					desired_horiz,
					desired_dir,
					dt,
					move_mult,
					drift_mult,
					0.85
				)
				turn_mult = pivot_turn_boost

		State.PLANTING:
			active = true
			_state_timer += dt
			var plant_t: float = clampf(_state_timer / maxf(0.01, plant_duration), 0.0, 1.0)
			_deploy_ratio = lerpf(0.2, 1.0, plant_t)
			result_horiz = _apply_turnpick_velocity(
				current_horiz,
				desired_horiz,
				desired_dir,
				dt,
				move_mult,
				drift_mult,
				0.90
			)
			turn_mult = pivot_turn_boost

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
				(current_horiz - desired_horiz).length() / 14.0,
				0.35,
				1.35
			)
			_set_audio_grind(true, slip_intensity)
			turnpick_pivoting.emit(slip_intensity)

			var new_proj: float = result_horiz.dot(desired_dir) if desired_speed > 0.01 else 0.0
			var reversed_enough: bool = desired_speed > 0.01 and new_proj >= minf(desired_speed * 0.45, 2.2)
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
	_update_vfx(active and is_grounded, current_horiz)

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
	return sparks or mud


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
	var rate: float
	if along_desired < 0.0:
		# Heavy metal spike bite kills opposing inertia rapidly
		rate = brake_deceleration * leg_factor * phase_scale
	else:
		# Pivot kick-off accelerates smoothly into the new direction
		rate = pivot_accel_boost * maxf(0.5, move_mult) * phase_scale

	return current_horiz.move_toward(desired_horiz, rate * dt)


func _enter_planting(vel_dir: Vector3, desired_dir: Vector3) -> void:
	var old_state: int = _state
	_state = State.PLANTING
	_state_timer = 0.0
	_deploy_ratio = 0.25
	_activation_count += 1
	_initial_brake_dir = vel_dir

	# Choose pivot leg based on turn cross product, or alternate on straight reversal
	var cross_y: float = vel_dir.cross(desired_dir).y
	if absf(cross_y) > 0.15:
		_active_side = -1 if cross_y > 0.0 else 1
	else:
		_active_side = -_active_side

	var world_pos: Vector3 = _get_spike_world_position()
	_notify_audio_plant(world_pos)
	_set_audio_grind(true, 1.0)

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
	_set_audio_grind(false, 0.0)
	var world_pos: Vector3 = _get_spike_world_position()
	_notify_audio_retract(world_pos)
	turnpick_state_changed.emit(old_state, _state)
	turnpick_retracted.emit(world_pos)


func _enter_idle() -> void:
	var old_state: int = _state
	_state = State.IDLE
	_state_timer = 0.0
	_deploy_ratio = 0.0
	_cooldown_timer = cooldown_duration
	_set_audio_grind(false, 0.0)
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
		_spark_particles.amount = 28
		_spark_particles.lifetime = 0.28
		_spark_particles.one_shot = false
		_spark_particles.explosiveness = 0.22
		_spark_particles.direction = Vector3(0.0, 0.72, 0.9)
		_spark_particles.spread = 58.0
		_spark_particles.gravity = Vector3(0.0, -13.5, 0.0)
		_spark_particles.initial_velocity_min = 4.5
		_spark_particles.initial_velocity_max = 9.5
		_spark_particles.scale_amount_min = 0.45
		_spark_particles.scale_amount_max = 1.15
		var spark_mesh := BoxMesh.new()
		spark_mesh.size = Vector3(0.045, 0.045, 0.16)
		var spark_mat := StandardMaterial3D.new()
		spark_mat.albedo_color = Color(1.0, 0.82, 0.28, 1.0)
		spark_mat.emission_enabled = true
		spark_mat.emission = Color(1.0, 0.62, 0.12, 1.0)
		spark_mat.emission_energy_multiplier = 4.0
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
		_mud_particles.amount = 18
		_mud_particles.lifetime = 0.48
		_mud_particles.one_shot = false
		_mud_particles.explosiveness = 0.18
		_mud_particles.direction = Vector3(0.0, 0.9, 0.5)
		_mud_particles.spread = 65.0
		_mud_particles.gravity = Vector3(0.0, -4.2, 0.0)
		_mud_particles.initial_velocity_min = 2.0
		_mud_particles.initial_velocity_max = 4.6
		_mud_particles.scale_amount_min = 0.7
		_mud_particles.scale_amount_max = 1.65
		var mud_mesh := BoxMesh.new()
		mud_mesh.size = Vector3(0.18, 0.18, 0.18)
		var mud_mat := StandardMaterial3D.new()
		mud_mat.albedo_color = Color(0.28, 0.22, 0.16, 0.85)
		mud_mat.roughness = 0.95
		mud_mesh.material = mud_mat
		_mud_particles.mesh = mud_mesh
		_mud_particles.position = Vector3(0.5, 0.10, 0.12)
		_lower_body.add_child(_mud_particles)


func _update_vfx(emitting: bool, current_horiz: Vector3) -> void:
	var local_x: float = float(_active_side) * 0.52
	if _spark_particles != null and is_instance_valid(_spark_particles):
		_spark_particles.position = Vector3(local_x, 0.08, 0.12)
		_spark_particles.emitting = emitting
		if emitting and current_horiz.length() > 1.0:
			var boost: float = clampf(current_horiz.length() / 12.0, 0.6, 1.4)
			_spark_particles.initial_velocity_max = 8.5 * boost
	if _mud_particles != null and is_instance_valid(_mud_particles):
		_mud_particles.position = Vector3(local_x, 0.10, 0.12)
		_mud_particles.emitting = emitting


func _get_spike_world_position() -> Vector3:
	var spikes: Array[Node3D] = _left_spikes if _active_side < 0 else _right_spikes
	for s in spikes:
		if is_instance_valid(s) and s.is_inside_tree():
			return s.global_position
	if _mech != null and is_instance_valid(_mech) and _mech.is_inside_tree():
		return _mech.global_position
	return Vector3.ZERO


func _notify_audio_plant(world_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_turnpick_plant"):
			node.call("play_turnpick_plant", world_pos)


func _set_audio_grind(active: bool, intensity: float) -> void:
	if not active and not _grind_audio_active:
		return
	_grind_audio_active = active
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var src_id: int = _mech.get_instance_id() if (_mech != null and is_instance_valid(_mech)) else get_instance_id()
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("set_turnpick_grind"):
			node.call("set_turnpick_grind", active, intensity, src_id)


func _notify_audio_retract(world_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_turnpick_retract"):
			node.call("play_turnpick_retract", world_pos)


func _trigger_camera_shake(trauma: float) -> void:
	if trauma <= 0.0 or not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null or tree.current_scene == null:
		return
	var scene: Node = tree.current_scene
	if scene.has_method("get_active_mech"):
		var active_mech: Variant = scene.call("get_active_mech")
		if active_mech != _mech:
			return
	var cam_rig: Node = null
	if scene.has_method("get_camera_rig"):
		cam_rig = scene.call("get_camera_rig") as Node
	if cam_rig == null:
		cam_rig = scene.get_node_or_null("TpsCameraRig")
	if cam_rig != null and is_instance_valid(cam_rig) and cam_rig.has_method("add_shake"):
		cam_rig.call("add_shake", trauma)
