class_name MaintenanceRobotArm
extends Node3D

enum MountMode {
	SIDE_LEFT = 0,
	SIDE_RIGHT = 1,
	CEILING_GANTRY = 2,
}

enum ArmState {
	MOVING = 0,
	APPROACHING = 1,
	WELDING = 2,
	COOLDOWN = 3,
}

const SHOULDER_OFFSET_Y := 0.42
const UPPER_ARM_LENGTH := 2.15
const FOREARM_TOTAL_LENGTH := 2.35

@export_enum("Side Left", "Side Right", "Ceiling Gantry") var mount_mode: int = MountMode.SIDE_LEFT:
	set(value):
		mount_mode = clampi(value, MountMode.SIDE_LEFT, MountMode.CEILING_GANTRY)
		if is_node_ready():
			_apply_mount_orientation()

@export var weld_targets: PackedVector3Array = PackedVector3Array():
	set(value):
		weld_targets = value
		if is_node_ready():
			_refresh_targets()
			_target_index = clampi(_target_index, 0, maxi(_resolved_targets.size() - 1, 0))
@export var use_global_targets: bool = true
@export var cycle_phase_offset: float = 0.0
@export var enable_audio: bool = true

@export var move_duration: float = 1.8
@export var approach_duration: float = 0.45
@export var weld_duration: float = 2.6
@export var cooldown_duration: float = 0.9
@export var approach_standoff: float = 0.32
@export var weld_jitter_amplitude: float = 0.035
@export var audio_volume_db: float = -16.0

@onready var _base_pivot: Node3D = $BasePivot
@onready var _yaw_turret: Node3D = $BasePivot/YawTurret
@onready var _shoulder_joint: Node3D = $BasePivot/YawTurret/ShoulderJoint
@onready var _elbow_joint: Node3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint
@onready var _nozzle_tip: Marker3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip
@onready var _vfx_root: Node3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/WeldingSparksVFX
@onready var _spark_particles: CPUParticles3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/WeldingSparksVFX/SparkParticles
@onready var _smoke_particles: CPUParticles3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/WeldingSparksVFX/SmokeParticles
@onready var _arc_light: OmniLight3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/WeldingSparksVFX/ArcLight
@onready var _arc_core_mesh: MeshInstance3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/WeldingSparksVFX/ArcCoreMesh
@onready var _arc_audio: AudioStreamPlayer3D = $BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/ArcAudioPlayer

var _state: int = ArmState.MOVING
var _state_timer: float = 0.0
var _target_index: int = 0
var _resolved_targets: PackedVector3Array = PackedVector3Array()
var _move_start_pos: Vector3 = Vector3.ZERO
var _current_effector_pos: Vector3 = Vector3.ZERO
var _last_yaw: float = 0.0
var _flicker_time: float = 0.0
var _is_headless: bool = false
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_is_headless = DisplayServer.get_name() == "headless"
	_rng.seed = absi(hash(name)) + int(round(cycle_phase_offset * 1000.0)) + 17
	_apply_mount_orientation()
	_setup_audio()
	_refresh_targets()
	_initialize_cycle_phase()
	_solve_ik_to_world(_current_effector_pos)
	_apply_vfx_and_audio_state(0.0)


func _exit_tree() -> void:
	stop_audio()


func stop_audio() -> void:
	if _arc_audio != null and is_instance_valid(_arc_audio) and _arc_audio.playing:
		_arc_audio.stop()


func _process(delta: float) -> void:
	if _resolved_targets.is_empty():
		return

	_flicker_time += delta
	_state_timer += delta

	var active_target := _get_target_world_position(_target_index)
	var standoff_target := _compute_standoff_point(active_target)

	match _state:
		ArmState.MOVING:
			var dur := maxf(move_duration, 0.05)
			var t := clampf(_state_timer / dur, 0.0, 1.0)
			var eased := _ease_in_out_cubic(t)
			_current_effector_pos = _move_start_pos.lerp(standoff_target, eased)
			if _state_timer >= dur:
				_state = ArmState.APPROACHING
				_state_timer = 0.0
				_move_start_pos = _current_effector_pos
		ArmState.APPROACHING:
			var dur := maxf(approach_duration, 0.05)
			var t := clampf(_state_timer / dur, 0.0, 1.0)
			var eased := _ease_in_out_cubic(t)
			_current_effector_pos = _move_start_pos.lerp(active_target, eased)
			if _state_timer >= dur:
				_state = ArmState.WELDING
				_state_timer = 0.0
		ArmState.WELDING:
			var dur := maxf(weld_duration, 0.05)
			_current_effector_pos = active_target + _compute_weld_jitter(_flicker_time)
			if _state_timer >= dur:
				_state = ArmState.COOLDOWN
				_state_timer = 0.0
				_move_start_pos = _current_effector_pos
		ArmState.COOLDOWN:
			var dur := maxf(cooldown_duration, 0.05)
			var t := clampf(_state_timer / dur, 0.0, 1.0)
			var eased := _ease_in_out_cubic(t)
			_current_effector_pos = _move_start_pos.lerp(standoff_target, eased)
			if _state_timer >= dur:
				_target_index = (_target_index + 1) % _resolved_targets.size()
				_state = ArmState.MOVING
				_state_timer = 0.0
				_move_start_pos = _current_effector_pos

	_solve_ik_to_world(_current_effector_pos)
	_apply_vfx_and_audio_state(delta)


func is_welding() -> bool:
	return _state == ArmState.WELDING


func get_spark_emitter() -> CPUParticles3D:
	return _spark_particles


func get_arc_light() -> OmniLight3D:
	return _arc_light


func get_current_target_index() -> int:
	return _target_index


func get_nozzle_global_position() -> Vector3:
	if _nozzle_tip != null:
		return _nozzle_tip.global_position
	return global_position


func get_state_name() -> String:
	match _state:
		ArmState.MOVING:
			return "MOVING"
		ArmState.APPROACHING:
			return "APPROACHING"
		ArmState.WELDING:
			return "WELDING"
		ArmState.COOLDOWN:
			return "COOLDOWN"
		_:
			return "UNKNOWN"


func _apply_mount_orientation() -> void:
	if _base_pivot == null:
		return
	match mount_mode:
		MountMode.SIDE_LEFT:
			_base_pivot.rotation_degrees = Vector3(0.0, 0.0, -90.0)
		MountMode.SIDE_RIGHT:
			_base_pivot.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		MountMode.CEILING_GANTRY:
			_base_pivot.rotation_degrees = Vector3(180.0, 0.0, 0.0)


func _setup_audio() -> void:
	if _arc_audio == null:
		return
	_arc_audio.bus = _resolve_audio_bus(&"SFX")
	_arc_audio.volume_db = audio_volume_db
	_arc_audio.unit_size = 6.0
	_arc_audio.max_distance = 18.0
	if enable_audio and not _is_headless:
		_arc_audio.stream = ProceduralSfxFactory.create_welding_arc()


func _resolve_audio_bus(preferred_bus: StringName) -> StringName:
	if AudioServer.get_bus_index(String(preferred_bus)) >= 0:
		return preferred_bus
	return &"Master"


func _refresh_targets() -> void:
	if weld_targets.size() > 0:
		_resolved_targets = weld_targets.duplicate()
		return

	# Fallback targets in front of the mount so standalone previews still animate cleanly
	var base_forward := _base_pivot.global_transform.basis.y.normalized()
	var side_axis := _base_pivot.global_transform.basis.z.normalized()
	var up_axis := Vector3.UP if absf(base_forward.y) < 0.9 else Vector3.FORWARD
	var center := global_position + base_forward * 3.1
	_resolved_targets = PackedVector3Array([
		center + up_axis * 0.45 - side_axis * 0.35,
		center - up_axis * 0.25 + side_axis * 0.40,
		center + up_axis * 0.15 + side_axis * 0.10,
	])
	use_global_targets = true


func _initialize_cycle_phase() -> void:
	_target_index = 0
	_state = ArmState.MOVING
	_state_timer = 0.0

	var phase := maxf(cycle_phase_offset, 0.0)
	var step_durations := [
		maxf(move_duration, 0.05),
		maxf(approach_duration, 0.05),
		maxf(weld_duration, 0.05),
		maxf(cooldown_duration, 0.05),
	]
	var full_cycle: float = float(step_durations[0]) + float(step_durations[1]) + float(step_durations[2]) + float(step_durations[3])
	if full_cycle > 0.001 and _resolved_targets.size() > 0:
		var cycles_advanced := int(floor(phase / full_cycle))
		_target_index = cycles_advanced % _resolved_targets.size()
		var rem := fmod(phase, full_cycle)
		for s in range(4):
			var d: float = float(step_durations[s])
			if rem < d:
				_state = s
				_state_timer = rem
				break
			rem -= d

	var active_target := _get_target_world_position(_target_index)
	var prev_idx := (_target_index - 1 + _resolved_targets.size()) % _resolved_targets.size()
	var prev_standoff := _compute_standoff_point(_get_target_world_position(prev_idx))
	var curr_standoff := _compute_standoff_point(active_target)

	match _state:
		ArmState.MOVING:
			_move_start_pos = prev_standoff
			var t := clampf(_state_timer / maxf(move_duration, 0.05), 0.0, 1.0)
			_current_effector_pos = prev_standoff.lerp(curr_standoff, _ease_in_out_cubic(t))
		ArmState.APPROACHING:
			_move_start_pos = curr_standoff
			var t := clampf(_state_timer / maxf(approach_duration, 0.05), 0.0, 1.0)
			_current_effector_pos = curr_standoff.lerp(active_target, _ease_in_out_cubic(t))
		ArmState.WELDING:
			_move_start_pos = active_target
			_current_effector_pos = active_target
		ArmState.COOLDOWN:
			_move_start_pos = active_target
			var t := clampf(_state_timer / maxf(cooldown_duration, 0.05), 0.0, 1.0)
			_current_effector_pos = active_target.lerp(curr_standoff, _ease_in_out_cubic(t))

	_flicker_time = cycle_phase_offset


func _get_target_world_position(idx: int) -> Vector3:
	var raw := _resolved_targets[idx]
	if use_global_targets:
		return raw
	var parent_3d := get_parent() as Node3D
	if parent_3d != null:
		return parent_3d.to_global(raw)
	return to_global(raw)


func _compute_standoff_point(target_world: Vector3) -> Vector3:
	var shoulder_world := _base_pivot.to_global(Vector3(0.0, SHOULDER_OFFSET_Y, 0.0))
	var to_shoulder := shoulder_world - target_world
	if to_shoulder.length_squared() < 0.0001:
		return target_world + Vector3(0.0, approach_standoff, 0.0)
	return target_world + to_shoulder.normalized() * approach_standoff


func _compute_weld_jitter(t: float) -> Vector3:
	# Small organic weave along the weld seam
	var weave_x := sin(t * 23.0) * 0.65 + sin(t * 53.0) * 0.35
	var weave_y := cos(t * 19.0) * 0.55 + sin(t * 41.0) * 0.45
	var weave_z := sin(t * 31.0 + 1.2) * 0.50
	return Vector3(weave_x, weave_y, weave_z) * weld_jitter_amplitude


func _get_world_pole_direction() -> Vector3:
	match mount_mode:
		MountMode.SIDE_LEFT:
			return Vector3(-0.25, 0.90, -0.35).normalized()
		MountMode.SIDE_RIGHT:
			return Vector3(0.25, 0.90, -0.35).normalized()
		MountMode.CEILING_GANTRY:
			return Vector3(0.0, 0.35, -0.94).normalized()
		_:
			return Vector3(0.0, 0.85, -0.52).normalized()


func _solve_ik_to_world(target_world: Vector3) -> void:
	if _base_pivot == null or _yaw_turret == null or _shoulder_joint == null or _elbow_joint == null:
		return

	var shoulder_world := _base_pivot.to_global(Vector3(0.0, SHOULDER_OFFSET_Y, 0.0))
	var to_target := target_world - shoulder_world
	var raw_dist := to_target.length()
	var dir := to_target / raw_dist if raw_dist > 0.0001 else _base_pivot.global_transform.basis.y.normalized()

	var l1 := UPPER_ARM_LENGTH
	var l2 := FOREARM_TOTAL_LENGTH
	var min_reach := absf(l1 - l2) + 0.08
	var max_reach := (l1 + l2) - 0.02
	var dist := clampf(raw_dist, min_reach, max_reach)
	var clamped_target := shoulder_world + dir * dist

	# World-space pole vector guarantees elbows arch upward (+Y) and rearward (-Z), never into +Z camera foreground
	var pole := _get_world_pole_direction()
	var bend_proj := pole - dir * pole.dot(dir)
	if bend_proj.length_squared() < 0.0001:
		var fallback := Vector3(0.0, 0.0, -1.0)
		bend_proj = fallback - dir * fallback.dot(dir)
		if bend_proj.length_squared() < 0.0001:
			bend_proj = Vector3.UP - dir * Vector3.UP.dot(dir)
	var bend_dir := bend_proj.normalized()

	var cos_alpha := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var sin_alpha := sqrt(maxf(0.0, 1.0 - cos_alpha * cos_alpha))
	var elbow_world := shoulder_world + dir * (l1 * cos_alpha) + bend_dir * (l1 * sin_alpha)

	# Align YawTurret housing smoothly toward the elbow projection in BasePivot's XZ plane
	var elbow_in_base := _base_pivot.to_local(elbow_world)
	var horiz := Vector2(elbow_in_base.x, elbow_in_base.z).length()
	if horiz > 0.002:
		_last_yaw = atan2(elbow_in_base.x, elbow_in_base.z)
	_yaw_turret.rotation = Vector3(0.0, _last_yaw, 0.0)

	# Build exact right-handed orthonormal basis for ShoulderJoint so +Y = upper_dir and +X = elbow hinge axis
	var upper_dir := (elbow_world - shoulder_world).normalized()
	var forearm_vec := clamped_target - elbow_world
	var forearm_dir := forearm_vec.normalized() if forearm_vec.length_squared() > 0.000001 else upper_dir

	var hinge_x := upper_dir.cross(forearm_dir)
	if hinge_x.length_squared() < 0.000001:
		hinge_x = upper_dir.cross(bend_dir)
		if hinge_x.length_squared() < 0.000001:
			hinge_x = Vector3.RIGHT
	hinge_x = hinge_x.normalized()
	var plane_z := hinge_x.cross(upper_dir).normalized()

	var shoulder_basis := Basis(hinge_x, upper_dir, plane_z).orthonormalized()
	_shoulder_joint.global_transform = Transform3D(shoulder_basis, shoulder_world)

	var elbow_bend := acos(clampf(upper_dir.dot(forearm_dir), -1.0, 1.0))
	_elbow_joint.rotation = Vector3(elbow_bend, 0.0, 0.0)


func _apply_vfx_and_audio_state(_delta: float) -> void:
	var welding := _state == ArmState.WELDING

	if _spark_particles != null:
		_spark_particles.emitting = welding
	if _smoke_particles != null:
		_smoke_particles.emitting = welding
	if _arc_core_mesh != null:
		_arc_core_mesh.visible = welding
		if welding:
			var pulse := 0.85 + 0.45 * absf(sin(_flicker_time * 47.0))
			_arc_core_mesh.scale = Vector3.ONE * pulse

	if _arc_light != null:
		if welding:
			var wave := 0.5 + 0.5 * sin(_flicker_time * 62.0) * cos(_flicker_time * 37.0)
			var spike := _rng.randf_range(0.75, 1.35)
			var dropout := 0.35 if _rng.randf() < 0.08 else 1.0
			_arc_light.light_energy = (2.8 + 3.4 * wave) * spike * dropout
		else:
			_arc_light.light_energy = 0.0

	if _arc_audio != null and enable_audio and not _is_headless:
		if welding:
			if not _arc_audio.playing and _arc_audio.stream != null:
				_arc_audio.play()
		else:
			if _arc_audio.playing:
				_arc_audio.stop()


func _ease_in_out_cubic(t: float) -> float:
	if t < 0.5:
		return 4.0 * t * t * t
	var f := -2.0 * t + 2.0
	return 1.0 - (f * f * f) * 0.5
