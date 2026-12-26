class_name PlantStationMechRig
extends Node3D

const TYPE_AMMO_LOADOUT := "ammo_loadout"
const TYPE_REPAIR := "repair"

const CLAMP_DEPLOY_SPEED := 2.8
const FEEDER_DEPLOY_SPEED := 3.0
const BEACON_IDLE_RAD_PER_SEC := 2.4
const BEACON_ACTIVE_RAD_PER_SEC := 8.8
const DRUM_CHAMBER_COUNT := 6
const DRUM_STEP_PERIOD := 0.45
const DRUM_STEP_MOVE_TIME := 0.16


class ClampUnit:
	extends RefCounted

	var root: Node3D = null
	var slide_carriage: Node3D = null
	var jaw_pivot: Node3D = null
	var piston_rod: MeshInstance3D = null


class BeaconUnit:
	extends RefCounted

	var root: Node3D = null
	var rotor: Node3D = null
	var emitter_mat: StandardMaterial3D = null
	var angle: float = 0.0


class WeldArmUnit:
	extends RefCounted

	enum ArmState {
		STOWED = 0,
		MOVING = 1,
		APPROACHING = 2,
		WELDING = 3,
		COOLDOWN = 4,
	}

	const UPPER_LEN := 1.65
	const FOREARM_LEN := 1.75
	const MOVE_DURATION := 0.85
	const APPROACH_DURATION := 0.28
	const WELD_DURATION := 1.65
	const COOLDOWN_DURATION := 0.45
	const APPROACH_STANDOFF := 0.30
	const WELD_JITTER_AMP := 0.032

	var side: int = -1
	var root: Node3D = null
	var yaw_turret: Node3D = null
	var shoulder_joint: Node3D = null
	var elbow_joint: Node3D = null
	var nozzle_tip: Marker3D = null
	var spark_particles: CPUParticles3D = null
	var smoke_particles: CPUParticles3D = null
	var arc_light: OmniLight3D = null
	var arc_core_mesh: MeshInstance3D = null

	var shoulder_offset: Vector3 = Vector3.ZERO
	var stowed_local: Vector3 = Vector3.ZERO
	var target_offsets: Array[Vector3] = []

	var state: int = ArmState.STOWED
	var state_timer: float = 0.0
	var target_index: int = 0
	var move_start_local: Vector3 = Vector3.ZERO
	var current_effector_local: Vector3 = Vector3.ZERO
	var flicker_time: float = 0.0
	var phase_seed: float = 0.0
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()

	func get_state_name() -> String:
		match state:
			ArmState.STOWED:
				return "STOWED"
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


class DrumUnit:
	extends RefCounted

	var root: Node3D = null
	var rotor: Node3D = null
	var phase_offset: float = 0.0
	var current_angle: float = 0.0


class ConveyorUnit:
	extends RefCounted

	var root: Node3D = null
	var side: int = -1
	var rollers: Array[MeshInstance3D] = []
	var crates: Array[Node3D] = []


class FeederUnit:
	extends RefCounted

	var root: Node3D = null
	var side: int = -1
	var piston_rod: MeshInstance3D = null
	var head: Node3D = null
	var nozzle: MeshInstance3D = null
	var phase_offset: float = 0.0


var _station_type: String = TYPE_AMMO_LOADOUT
var _built: bool = false
var _is_headless: bool = false

var _mat_steel: StandardMaterial3D = null
var _mat_steel_dark: StandardMaterial3D = null
var _mat_rust: StandardMaterial3D = null
var _mat_hazard: StandardMaterial3D = null
var _mat_concrete: StandardMaterial3D = null
var _mat_chrome: StandardMaterial3D = null
var _mat_copper: StandardMaterial3D = null
var _mat_scan_bar: StandardMaterial3D = null

var _common_rig: Node3D = null
var _repair_rig: Node3D = null
var _ammo_rig: Node3D = null
var _audio_root: Node3D = null

var _clamps: Array[ClampUnit] = []
var _beacons: Array[BeaconUnit] = []
var _exhaust_vents: Array[CPUParticles3D] = []

var _scanner_carriage: Node3D = null
var _scan_light_bar: MeshInstance3D = null
var _weld_arms: Array[WeldArmUnit] = []

var _crane_trolley: Node3D = null
var _winch_drum: MeshInstance3D = null
var _hoist_cable: MeshInstance3D = null
var _hoist_head: Node3D = null
var _drums: Array[DrumUnit] = []
var _conveyors: Array[ConveyorUnit] = []
var _feeders: Array[FeederUnit] = []
var _air_purge_vents: Array[CPUParticles3D] = []

var _clamp_audio: AudioStreamPlayer3D = null
var _repair_audio: AudioStreamPlayer3D = null
var _loader_audio: AudioStreamPlayer3D = null

var _clamp_deploy: float = 0.0
var _feeder_deploy: float = 0.0
var _beacon_rot_speed: float = 0.0
var _work_time: float = 0.0
var _conveyor_phase: float = 0.0
var _hoist_extension: float = 0.0
var _was_occupied: bool = false


func _ready() -> void:
	_is_headless = DisplayServer.get_name() == "headless"
	_ensure_built()
	_sync_type_visibility()


func _exit_tree() -> void:
	stop_all_effects()


func setup(station_type_val: String) -> void:
	_is_headless = DisplayServer.get_name() == "headless"
	_station_type = TYPE_REPAIR if station_type_val == TYPE_REPAIR else TYPE_AMMO_LOADOUT
	_ensure_built()
	_sync_type_visibility()


func set_station_type(station_type_val: String) -> void:
	var normalized: String = TYPE_REPAIR if station_type_val == TYPE_REPAIR else TYPE_AMMO_LOADOUT
	if _station_type == normalized and _built:
		return
	_station_type = normalized
	_ensure_built()
	_sync_type_visibility()
	if _station_type != TYPE_REPAIR:
		_stop_repair_vfx_and_audio()
	if _station_type != TYPE_AMMO_LOADOUT:
		_stop_ammo_vfx_and_audio()


func get_station_type() -> String:
	return _station_type


func update_rig(delta: float, owner_team: int, occupant: Node, status_color: Color) -> void:
	_ensure_built()
	_sync_type_visibility()

	var dt: float = maxf(0.0, delta)
	var is_owned: bool = owner_team >= 0
	var is_occupied: bool = is_owned and occupant != null and is_instance_valid(occupant)

	if is_occupied and not _was_occupied:
		_play_clamp_sound()
	_was_occupied = is_occupied

	if is_occupied:
		_work_time += dt

	_update_clamps(dt, is_occupied)
	_update_beacons(dt, is_owned, is_occupied, status_color)
	_update_common_exhaust(is_occupied)

	var target_local: Vector3 = _resolve_occupant_local_center(occupant)

	if _station_type == TYPE_REPAIR:
		_update_repair_rig(dt, is_occupied, target_local)
		_stop_ammo_vfx_and_audio()
	else:
		_update_ammo_rig(dt, is_occupied)
		_stop_repair_vfx_and_audio()


func stop_all_effects() -> void:
	for player in get_all_audio_players():
		if player != null and is_instance_valid(player) and player.playing:
			player.stop()
	for emitter in get_all_particle_emitters():
		if emitter != null and is_instance_valid(emitter):
			emitter.emitting = false
	for light in get_all_arc_lights():
		if light != null and is_instance_valid(light):
			light.light_energy = 0.0
	for arm in _weld_arms:
		if arm.arc_core_mesh != null and is_instance_valid(arm.arc_core_mesh):
			arm.arc_core_mesh.visible = false
	_was_occupied = false


func get_clamp_deploy() -> float:
	return _clamp_deploy


func get_beacon_rotation_speed() -> float:
	return _beacon_rot_speed


func get_beacon_angles() -> Array[float]:
	var angles: Array[float] = []
	for beacon in _beacons:
		angles.append(beacon.angle)
	return angles


func get_weld_arm_states() -> Array[String]:
	var states: Array[String] = []
	for arm in _weld_arms:
		states.append(arm.get_state_name())
	return states


func is_any_arm_welding() -> bool:
	for arm in _weld_arms:
		if arm.state == WeldArmUnit.ArmState.WELDING:
			return true
	return false


func get_scanner_position_x() -> float:
	if _scanner_carriage != null and is_instance_valid(_scanner_carriage):
		return _scanner_carriage.position.x
	return 0.0


func get_crane_trolley_x() -> float:
	if _crane_trolley != null and is_instance_valid(_crane_trolley):
		return _crane_trolley.position.x
	return 0.0


func get_hoist_extension() -> float:
	return _hoist_extension


func get_drum_angles() -> Array[float]:
	var angles: Array[float] = []
	for drum in _drums:
		angles.append(drum.current_angle)
	return angles


func get_conveyor_phase() -> float:
	return _conveyor_phase


func get_feeder_deploy() -> float:
	return _feeder_deploy


func get_all_particle_emitters() -> Array[CPUParticles3D]:
	var list: Array[CPUParticles3D] = []
	for p in _exhaust_vents:
		if p != null and is_instance_valid(p):
			list.append(p)
	for arm in _weld_arms:
		if arm.spark_particles != null and is_instance_valid(arm.spark_particles):
			list.append(arm.spark_particles)
		if arm.smoke_particles != null and is_instance_valid(arm.smoke_particles):
			list.append(arm.smoke_particles)
	for p in _air_purge_vents:
		if p != null and is_instance_valid(p):
			list.append(p)
	return list


func get_all_audio_players() -> Array[AudioStreamPlayer3D]:
	var list: Array[AudioStreamPlayer3D] = []
	for player in [_clamp_audio, _repair_audio, _loader_audio]:
		if player != null and is_instance_valid(player):
			list.append(player)
	return list


func get_all_arc_lights() -> Array[OmniLight3D]:
	var list: Array[OmniLight3D] = []
	for arm in _weld_arms:
		if arm.arc_light != null and is_instance_valid(arm.arc_light):
			list.append(arm.arc_light)
	return list


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_create_materials()
	_build_common_rig()
	_build_repair_rig()
	_build_ammo_rig()
	_build_audio()
	_sync_type_visibility()


func _create_materials() -> void:
	_mat_steel = _make_env_material("mat_env_steel", Color(0.28, 0.30, 0.33, 1.0), 0.56, 0.65, 0.45)
	_mat_steel_dark = _make_env_material("mat_env_steel", Color(0.18, 0.20, 0.22, 1.0), 0.60, 0.68, 0.48)
	_mat_rust = _make_env_material("mat_env_rust", Color(0.56, 0.38, 0.28, 1.0), 0.84, 0.34, 0.40)
	_mat_hazard = _make_env_material("mat_env_hazard", Color(0.86, 0.64, 0.14, 1.0), 0.70, 0.18, 0.65)
	_mat_concrete = _make_env_material("mat_env_concrete", Color(0.32, 0.33, 0.30, 1.0), 0.90, 0.12, 0.28)

	_mat_chrome = StandardMaterial3D.new()
	_mat_chrome.resource_name = "mat_mech_chrome"
	_mat_chrome.albedo_color = Color(0.76, 0.80, 0.84, 1.0)
	_mat_chrome.metallic = 0.88
	_mat_chrome.roughness = 0.24

	_mat_copper = StandardMaterial3D.new()
	_mat_copper.resource_name = "mat_mech_copper"
	_mat_copper.albedo_color = Color(0.78, 0.46, 0.24, 1.0)
	_mat_copper.metallic = 0.84
	_mat_copper.roughness = 0.32

	_mat_scan_bar = StandardMaterial3D.new()
	_mat_scan_bar.resource_name = "mat_scan_bar"
	_mat_scan_bar.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_scan_bar.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_scan_bar.albedo_color = Color(0.24, 0.92, 0.56, 0.48)
	_mat_scan_bar.emission_enabled = true
	_mat_scan_bar.emission = Color(0.24, 0.92, 0.56, 1.0)
	_mat_scan_bar.emission_energy_multiplier = 2.6


func _make_env_material(
	res_name: String,
	albedo: Color,
	rough: float,
	metal: float,
	tri_scale: float
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = res_name
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metal
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(tri_scale, tri_scale, tri_scale)
	return mat


func _build_common_rig() -> void:
	_common_rig = Node3D.new()
	_common_rig.name = "CommonRig"
	add_child(_common_rig)

	# 1. Four diagonal hydraulic lock clamps around the octagonal deck
	var clamps_root := Node3D.new()
	clamps_root.name = "HydraulicClamps"
	_common_rig.add_child(clamps_root)

	var clamp_specs: Array = [
		["ClampNE", Vector3(2.58, 0.16, -2.58), -45.0],
		["ClampNW", Vector3(-2.58, 0.16, -2.58), 45.0],
		["ClampSE", Vector3(2.58, 0.16, 2.58), -135.0],
		["ClampSW", Vector3(-2.58, 0.16, 2.58), 135.0],
	]
	for spec_var in clamp_specs:
		var spec: Array = spec_var as Array
		var unit := ClampUnit.new()
		var clamp_root := Node3D.new()
		clamp_root.name = String(spec[0])
		clamp_root.position = spec[1] as Vector3
		clamp_root.rotation_degrees = Vector3(0.0, float(spec[2]), 0.0)
		clamps_root.add_child(clamp_root)
		unit.root = clamp_root

		_add_box(clamp_root, "BaseHousing", Vector3(0.0, 0.16, -0.18), Vector3(0.76, 0.32, 0.68), _mat_steel_dark)
		_add_box(clamp_root, "RailGuideL", Vector3(-0.28, 0.08, 0.30), Vector3(0.10, 0.14, 0.96), _mat_steel)
		_add_box(clamp_root, "RailGuideR", Vector3(0.28, 0.08, 0.30), Vector3(0.10, 0.14, 0.96), _mat_steel)
		_add_box(clamp_root, "RearConcreteBlock", Vector3(0.0, 0.10, -0.54), Vector3(0.84, 0.22, 0.24), _mat_concrete)

		var piston := _add_cylinder(clamp_root, "PistonRod", Vector3(0.0, 0.18, 0.18), 0.055, 0.055, 0.72, _mat_chrome, 8)
		piston.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		unit.piston_rod = piston

		var slide := Node3D.new()
		slide.name = "SlideCarriage"
		clamp_root.add_child(slide)
		unit.slide_carriage = slide

		_add_box(slide, "CarriageBlock", Vector3(0.0, 0.16, 0.16), Vector3(0.56, 0.24, 0.34), _mat_steel)

		var jaw_pivot := Node3D.new()
		jaw_pivot.name = "JawPivot"
		jaw_pivot.position = Vector3(0.0, 0.22, 0.30)
		jaw_pivot.rotation_degrees = Vector3(-72.0, 0.0, 0.0)
		slide.add_child(jaw_pivot)
		unit.jaw_pivot = jaw_pivot

		_add_box(jaw_pivot, "JawBumper", Vector3(0.0, 0.34, 0.04), Vector3(0.62, 0.62, 0.14), _mat_hazard)
		_add_box(jaw_pivot, "JawBackPlate", Vector3(0.0, 0.30, -0.05), Vector3(0.50, 0.56, 0.10), _mat_steel_dark)
		_clamps.append(unit)

	# 2. Rotating warning patrol beacons with protective metal cages around StatusLampL / R
	var beacons_root := Node3D.new()
	beacons_root.name = "PatrolBeacons"
	_common_rig.add_child(beacons_root)

	var beacon_specs: Array = [
		["BeaconL", Vector3(-3.45, 6.02, 0.0), 0.0],
		["BeaconR", Vector3(3.45, 6.02, 0.0), PI],
	]
	for bspec_var in beacon_specs:
		var bspec: Array = bspec_var as Array
		var bunit := BeaconUnit.new()
		var broot := Node3D.new()
		broot.name = String(bspec[0])
		broot.position = bspec[1] as Vector3
		beacons_root.add_child(broot)
		bunit.root = broot
		bunit.angle = float(bspec[2])

		_add_cylinder(broot, "GuardBase", Vector3(0.0, -0.20, 0.0), 0.31, 0.33, 0.08, _mat_steel_dark, 10)
		_add_cylinder(broot, "GuardCap", Vector3(0.0, 0.22, 0.0), 0.29, 0.31, 0.06, _mat_steel_dark, 10)
		for bar_idx in range(4):
			var ang: float = float(bar_idx) * (PI * 0.5) + (PI * 0.25)
			var bar_pos := Vector3(cos(ang) * 0.28, 0.01, sin(ang) * 0.28)
			_add_cylinder(broot, "GuardBar%d" % bar_idx, bar_pos, 0.022, 0.022, 0.42, _mat_steel, 6)

		var rotor := Node3D.new()
		rotor.name = "BeaconRotor"
		rotor.rotation.y = bunit.angle
		broot.add_child(rotor)
		bunit.rotor = rotor

		var em_mat := StandardMaterial3D.new()
		em_mat.resource_name = "mat_beacon_emitter"
		em_mat.albedo_color = Color(0.55, 0.58, 0.60, 1.0)
		em_mat.roughness = 0.25
		em_mat.emission_enabled = true
		em_mat.emission = Color(0.55, 0.58, 0.60, 1.0)
		em_mat.emission_energy_multiplier = 0.0
		bunit.emitter_mat = em_mat

		_add_box(rotor, "ReflectorArm", Vector3(0.0, 0.0, 0.0), Vector3(0.32, 0.24, 0.08), _mat_chrome)
		_add_box(rotor, "EmitterHead", Vector3(0.0, 0.0, 0.14), Vector3(0.18, 0.22, 0.14), em_mat)
		_beacons.append(bunit)

	# 3. Common gantry exhaust vents & steam emitters on both posts
	var vents_root := Node3D.new()
	vents_root.name = "ExhaustVents"
	_common_rig.add_child(vents_root)

	for side_val in [-1, 1]:
		var side_f: float = float(side_val)
		var suffix: String = "L" if side_val < 0 else "R"
		var vent_pos := Vector3(side_f * 3.20, 1.35, 0.22)
		var pipe := _add_cylinder(vents_root, "VentPipe" + suffix, vent_pos, 0.09, 0.11, 0.36, _mat_rust, 8)
		pipe.rotation_degrees = Vector3(0.0, 0.0, side_f * 55.0)
		var steam := _create_steam_particles("ExhaustSteam" + suffix, 12, Vector3(-side_f * 0.7, 0.75, 0.15))
		steam.position = vent_pos + Vector3(-side_f * 0.18, 0.08, 0.0)
		vents_root.add_child(steam)
		_exhaust_vents.append(steam)


func _build_repair_rig() -> void:
	_repair_rig = Node3D.new()
	_repair_rig.name = "RepairRig"
	add_child(_repair_rig)

	# 1. Overhead scanner carriage & sweeping diagnostic light bar
	_scanner_carriage = Node3D.new()
	_scanner_carriage.name = "OverheadScannerCarriage"
	_scanner_carriage.position = Vector3(0.0, 5.26, 0.0)
	_repair_rig.add_child(_scanner_carriage)

	_add_box(_scanner_carriage, "CarriageFrame", Vector3(0.0, 0.08, 0.0), Vector3(1.15, 0.24, 0.68), _mat_steel_dark)
	_add_box(_scanner_carriage, "CarriageHazard", Vector3(0.0, 0.08, 0.36), Vector3(0.95, 0.14, 0.06), _mat_hazard)
	_add_box(_scanner_carriage, "CarriageHazardBack", Vector3(0.0, 0.08, -0.36), Vector3(0.95, 0.14, 0.06), _mat_hazard)
	_add_cylinder(_scanner_carriage, "ScannerPod", Vector3(0.0, -0.14, 0.0), 0.18, 0.24, 0.24, _mat_rust, 8)

	_scan_light_bar = _add_box(_scanner_carriage, "ScanLightBar", Vector3(0.0, -1.65, 0.0), Vector3(2.8, 0.06, 0.18), _mat_scan_bar)
	_scan_light_bar.visible = false

	# 2. Dual 2-joint IK welding robot arms mounted on left and right gantry posts
	_weld_arms.clear()
	var left_offsets: Array[Vector3] = [
		Vector3(-0.55, 0.36, 0.28),
		Vector3(-0.48, -0.05, -0.24),
		Vector3(-0.42, -0.76, 0.18),
		Vector3(-0.52, 0.16, 0.04),
	]
	var right_offsets: Array[Vector3] = [
		Vector3(0.55, 0.26, -0.26),
		Vector3(0.45, -0.68, 0.22),
		Vector3(0.50, 0.06, 0.26),
		Vector3(0.48, 0.42, -0.08),
	]
	_weld_arms.append(_create_weld_arm("WeldingArmL", -1, Vector3(-3.05, 3.25, 0.0), left_offsets, 0.0))
	_weld_arms.append(_create_weld_arm("WeldingArmR", 1, Vector3(3.05, 3.25, 0.0), right_offsets, 1.55))


func _create_weld_arm(
	arm_name: String,
	side_val: int,
	mount_pos: Vector3,
	offsets: Array[Vector3],
	phase_seed_val: float
) -> WeldArmUnit:
	var arm := WeldArmUnit.new()
	arm.side = side_val
	arm.target_offsets = offsets
	arm.phase_seed = phase_seed_val
	arm.rng.seed = 4100 + (17 if side_val < 0 else 73)
	arm.shoulder_offset = Vector3(-float(side_val) * 0.26, 0.0, 0.0)
	arm.stowed_local = mount_pos + Vector3(-float(side_val) * 0.85, -0.62, float(side_val) * 0.42)
	arm.current_effector_local = arm.stowed_local
	arm.move_start_local = arm.stowed_local

	var root := Node3D.new()
	root.name = arm_name
	root.position = mount_pos
	_repair_rig.add_child(root)
	arm.root = root

	_add_box(root, "MountPlate", Vector3(float(side_val) * 0.08, 0.0, 0.0), Vector3(0.24, 0.72, 0.62), _mat_steel_dark)
	_add_cylinder(root, "MountCollar", Vector3(-float(side_val) * 0.12, 0.0, 0.0), 0.22, 0.26, 0.20, _mat_hazard, 10).rotation_degrees = Vector3(0.0, 0.0, 90.0)

	var turret := Node3D.new()
	turret.name = "YawTurret"
	turret.position = arm.shoulder_offset
	root.add_child(turret)
	arm.yaw_turret = turret
	_add_box(turret, "TurretHousing", Vector3(0.0, 0.0, 0.0), Vector3(0.32, 0.34, 0.36), _mat_hazard)

	var shoulder := Node3D.new()
	shoulder.name = "ShoulderJoint"
	shoulder.position = arm.shoulder_offset
	root.add_child(shoulder)
	arm.shoulder_joint = shoulder

	_add_cylinder(shoulder, "ShoulderDrum", Vector3.ZERO, 0.16, 0.16, 0.38, _mat_steel_dark, 10).rotation_degrees = Vector3(0.0, 0.0, 90.0)
	_add_box(shoulder, "UpperArmBoom", Vector3(0.0, WeldArmUnit.UPPER_LEN * 0.5, 0.0), Vector3(0.16, WeldArmUnit.UPPER_LEN, 0.19), _mat_steel)
	_add_box(shoulder, "UpperArmHazard", Vector3(0.0, WeldArmUnit.UPPER_LEN * 0.76, 0.0), Vector3(0.19, 0.26, 0.22), _mat_hazard)
	_add_cylinder(shoulder, "UpperArmPiston", Vector3(0.0, WeldArmUnit.UPPER_LEN * 0.44, -0.14), 0.032, 0.032, 1.10, _mat_chrome, 8)

	var elbow := Node3D.new()
	elbow.name = "ElbowJoint"
	elbow.position = Vector3(0.0, WeldArmUnit.UPPER_LEN, 0.0)
	shoulder.add_child(elbow)
	arm.elbow_joint = elbow

	_add_cylinder(elbow, "ElbowDrum", Vector3.ZERO, 0.13, 0.13, 0.32, _mat_steel_dark, 10).rotation_degrees = Vector3(0.0, 0.0, 90.0)
	_add_box(elbow, "ForearmBoom", Vector3(0.0, 0.68, 0.0), Vector3(0.12, 1.30, 0.14), _mat_hazard)
	_add_cylinder(elbow, "ForearmCable", Vector3(0.0, 0.68, 0.10), 0.024, 0.024, 1.24, _mat_steel_dark, 6)
	_add_box(elbow, "WristHousing", Vector3(0.0, 1.40, 0.0), Vector3(0.14, 0.18, 0.15), _mat_steel_dark)
	_add_cylinder(elbow, "TorchBody", Vector3(0.0, 1.56, 0.0), 0.045, 0.062, 0.20, _mat_steel_dark, 8)
	_add_cylinder(elbow, "TorchNozzle", Vector3(0.0, 1.69, 0.0), 0.016, 0.036, 0.14, _mat_copper, 8)

	var tip := Marker3D.new()
	tip.name = "NozzleTip"
	tip.position = Vector3(0.0, WeldArmUnit.FOREARM_LEN, 0.0)
	elbow.add_child(tip)
	arm.nozzle_tip = tip

	arm.spark_particles = _create_spark_particles("SparkParticles")
	tip.add_child(arm.spark_particles)

	arm.smoke_particles = _create_weld_smoke_particles("SmokeParticles")
	tip.add_child(arm.smoke_particles)

	var arc_light := OmniLight3D.new()
	arc_light.name = "ArcLight"
	arc_light.light_color = Color(0.66, 0.86, 1.0, 1.0)
	arc_light.light_energy = 0.0
	arc_light.omni_range = 6.5
	arc_light.omni_attenuation = 1.45
	arc_light.shadow_enabled = false
	tip.add_child(arc_light)
	arm.arc_light = arc_light

	var core_mat := StandardMaterial3D.new()
	core_mat.resource_name = "mat_weld_arc_core"
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core_mat.albedo_color = Color(0.88, 0.96, 1.0, 1.0)
	core_mat.emission_enabled = true
	core_mat.emission = Color(0.55, 0.84, 1.0, 1.0)
	core_mat.emission_energy_multiplier = 7.0
	var core_mesh := SphereMesh.new()
	core_mesh.radius = 0.055
	core_mesh.height = 0.11
	core_mesh.radial_segments = 8
	core_mesh.rings = 4
	core_mesh.material = core_mat
	var core_mi := MeshInstance3D.new()
	core_mi.name = "ArcCoreMesh"
	core_mi.mesh = core_mesh
	core_mi.visible = false
	tip.add_child(core_mi)
	arm.arc_core_mesh = core_mi

	_solve_weld_arm_ik(arm, arm.stowed_local)
	return arm


func _build_ammo_rig() -> void:
	_ammo_rig = Node3D.new()
	_ammo_rig.name = "AmmoRig"
	add_child(_ammo_rig)

	# 1. Overhead ammo crane trolley & telescoping hoist with magnetic grapple + ammo pod
	_crane_trolley = Node3D.new()
	_crane_trolley.name = "AmmoCraneTrolley"
	_crane_trolley.position = Vector3(0.0, 5.24, 0.0)
	_ammo_rig.add_child(_crane_trolley)

	_add_box(_crane_trolley, "TrolleyChassis", Vector3(0.0, 0.08, 0.0), Vector3(1.24, 0.28, 0.72), _mat_steel_dark)
	_add_box(_crane_trolley, "TrolleyHazardStrip", Vector3(0.0, 0.08, 0.38), Vector3(1.08, 0.14, 0.06), _mat_hazard)
	_winch_drum = _add_cylinder(_crane_trolley, "WinchDrum", Vector3(0.0, -0.06, 0.0), 0.16, 0.16, 0.52, _mat_rust, 10)
	_winch_drum.rotation_degrees = Vector3(0.0, 0.0, 90.0)

	_hoist_cable = _add_cylinder(_crane_trolley, "HoistCable", Vector3(0.0, -0.35, 0.0), 0.028, 0.028, 1.0, _mat_chrome, 6)
	_hoist_head = Node3D.new()
	_hoist_head.name = "HoistHead"
	_hoist_head.position = Vector3(0.0, -0.62, 0.0)
	_crane_trolley.add_child(_hoist_head)

	_add_box(_hoist_head, "MagnetGrapple", Vector3(0.0, 0.0, 0.0), Vector3(0.74, 0.16, 0.48), _mat_hazard)
	_add_box(_hoist_head, "GrappleClawL", Vector3(-0.32, -0.18, 0.0), Vector3(0.08, 0.28, 0.32), _mat_steel_dark)
	_add_box(_hoist_head, "GrappleClawR", Vector3(0.32, -0.18, 0.0), Vector3(0.08, 0.28, 0.32), _mat_steel_dark)
	_add_box(_hoist_head, "SuspendedAmmoPod", Vector3(0.0, -0.32, 0.0), Vector3(0.62, 0.38, 0.42), _mat_rust)
	_add_box(_hoist_head, "AmmoPodBand", Vector3(0.0, -0.32, 0.0), Vector3(0.65, 0.09, 0.45), _mat_hazard)

	# 2. Dual 6-chamber rotating drum magazines
	_drums.clear()
	var drum_specs: Array = [
		["DrumMagazineL", Vector3(-2.82, 2.65, -0.58), 0.0, -1],
		["DrumMagazineR", Vector3(2.82, 2.65, 0.58), DRUM_STEP_PERIOD * 0.5, 1],
	]
	for dspec_var in drum_specs:
		var dspec: Array = dspec_var as Array
		var drum := DrumUnit.new()
		drum.phase_offset = float(dspec[2])
		var side_f: float = float(int(dspec[3]))
		var droot := Node3D.new()
		droot.name = String(dspec[0])
		droot.position = dspec[1] as Vector3
		_ammo_rig.add_child(droot)
		drum.root = droot

		_add_box(droot, "DrumMountBracket", Vector3(0.0, -0.52, 0.0), Vector3(0.52, 0.20, 0.68), _mat_steel_dark)
		_add_box(droot, "DrumGuardTop", Vector3(0.0, 0.56, 0.0), Vector3(0.56, 0.10, 0.72), _mat_hazard)
		# Heavy cantilever beams & post collar anchoring drum housing securely to FramePostL/R (x=+-3.45, z=0)
		_add_box(droot, "PostSupportBeam", Vector3(side_f * 0.34, -0.52, 0.0), Vector3(0.76, 0.20, 0.28), _mat_steel_dark)
		_add_box(droot, "PostBridgeArm", Vector3(side_f * 0.54, -0.52, -side_f * 0.30), Vector3(0.36, 0.24, 0.78), _mat_steel)
		_add_box(droot, "PostMountCollar", Vector3(side_f * 0.63, -0.52, -side_f * 0.58), Vector3(0.50, 0.44, 0.62), _mat_steel_dark)
		_add_box(droot, "TopSupportStrut", Vector3(side_f * 0.34, 0.56, 0.0), Vector3(0.76, 0.12, 0.24), _mat_steel)
		_add_box(droot, "TopBridgeArm", Vector3(side_f * 0.54, 0.56, -side_f * 0.30), Vector3(0.32, 0.14, 0.76), _mat_steel)
		_add_box(droot, "SupportGusset", Vector3(side_f * 0.54, -0.82, -side_f * 0.50), Vector3(0.28, 0.52, 0.26), _mat_steel_dark)

		var rotor := Node3D.new()
		rotor.name = "DrumRotor"
		droot.add_child(rotor)
		drum.rotor = rotor

		_add_cylinder(rotor, "DrumCoreShaft", Vector3.ZERO, 0.14, 0.14, 0.66, _mat_chrome, 10).rotation_degrees = Vector3(90.0, 0.0, 0.0)
		for idx in range(DRUM_CHAMBER_COUNT):
			var ang: float = float(idx) * (TAU / float(DRUM_CHAMBER_COUNT))
			var cpos := Vector3(cos(ang) * 0.30, sin(ang) * 0.30, 0.0)
			var cyl := _add_cylinder(rotor, "Chamber%d" % idx, cpos, 0.115, 0.115, 0.58, _mat_rust if idx % 2 == 0 else _mat_steel, 8)
			cyl.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		_drums.append(drum)

	# 3. Ammo conveyors & looping ammo crates on both sides
	_conveyors.clear()
	for side_val in [-1, 1]:
		var side_f: float = float(side_val)
		var suffix: String = "L" if side_val < 0 else "R"
		var conv := ConveyorUnit.new()
		conv.side = side_val
		var croot := Node3D.new()
		croot.name = "AmmoConveyor" + suffix
		croot.position = Vector3(side_f * 2.55, 0.92, 0.0)
		_ammo_rig.add_child(croot)
		conv.root = croot

		_add_box(croot, "ConveyorFrame", Vector3(0.0, 0.0, 0.0), Vector3(1.65, 0.16, 0.66), _mat_steel_dark)
		_add_box(croot, "ConveyorGuardF", Vector3(0.0, 0.10, 0.34), Vector3(1.62, 0.10, 0.05), _mat_hazard)
		_add_box(croot, "ConveyorGuardB", Vector3(0.0, 0.10, -0.34), Vector3(1.62, 0.10, 0.05), _mat_hazard)
		_add_box(croot, "ConveyorLegOuter", Vector3(side_f * 0.62, -0.42, 0.0), Vector3(0.18, 0.76, 0.56), _mat_steel)
		_add_box(croot, "ConveyorLegInner", Vector3(-side_f * 0.56, -0.42, 0.0), Vector3(0.18, 0.76, 0.56), _mat_steel)

		for r_idx in range(3):
			var rx: float = lerpf(-0.68, 0.68, float(r_idx) / 2.0)
			var roller := _add_cylinder(croot, "BeltRoller%d" % r_idx, Vector3(rx, 0.0, 0.0), 0.085, 0.085, 0.62, _mat_chrome, 8)
			roller.rotation_degrees = Vector3(90.0, 0.0, 0.0)
			conv.rollers.append(roller)

		for crate_idx in range(3):
			var crate := Node3D.new()
			crate.name = "AmmoCrate%d" % crate_idx
			croot.add_child(crate)
			_add_box(crate, "CrateBody", Vector3(0.0, 0.22, 0.0), Vector3(0.36, 0.24, 0.42), _mat_rust)
			_add_box(crate, "CrateStrap", Vector3(0.0, 0.24, 0.0), Vector3(0.38, 0.06, 0.44), _mat_hazard)
			conv.crates.append(crate)
		_conveyors.append(conv)

	# 4. Telescoping ammo feeder arms with reciprocating nozzles & air purge steam
	_feeders.clear()
	_air_purge_vents.clear()
	for side_val in [-1, 1]:
		var side_f: float = float(side_val)
		var suffix: String = "L" if side_val < 0 else "R"
		var feeder := FeederUnit.new()
		feeder.side = side_val
		feeder.phase_offset = 0.0 if side_val < 0 else PI * 0.5
		var froot := Node3D.new()
		froot.name = "FeederArm" + suffix
		froot.position = Vector3(side_f * 3.06, 1.92, -side_f * 0.20)
		_ammo_rig.add_child(froot)
		feeder.root = froot

		_add_box(froot, "FeederMount", Vector3(side_f * 0.22, 0.0, 0.0), Vector3(0.42, 0.40, 0.42), _mat_steel_dark)
		var rod := _add_cylinder(froot, "FeederPistonRod", Vector3(-side_f * 0.36, 0.0, 0.0), 0.048, 0.048, 0.72, _mat_chrome, 8)
		rod.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		feeder.piston_rod = rod

		var fhead := Node3D.new()
		fhead.name = "FeederHead"
		fhead.position = Vector3(-side_f * 0.28, 0.0, 0.0)
		froot.add_child(fhead)
		feeder.head = fhead

		_add_box(fhead, "FeederHousing", Vector3(0.0, 0.0, 0.0), Vector3(0.46, 0.26, 0.30), _mat_hazard)
		var nozzle := _add_box(fhead, "FeederNozzle", Vector3(-side_f * 0.32, 0.0, 0.0), Vector3(0.32, 0.14, 0.16), _mat_steel)
		feeder.nozzle = nozzle
		_feeders.append(feeder)

		var purge := _create_steam_particles("AirPurgeSteam" + suffix, 12, Vector3(-side_f * 0.9, 0.35, 0.0))
		purge.position = Vector3(-side_f * 0.20, 0.16, 0.0)
		fhead.add_child(purge)
		_air_purge_vents.append(purge)

	_update_ammo_rig(0.0, false)


func _build_audio() -> void:
	_audio_root = Node3D.new()
	_audio_root.name = "AudioNodes"
	add_child(_audio_root)

	_clamp_audio = _make_audio_player("ClampAudioPlayer", Vector3(0.0, 0.6, 0.0), -10.0)
	_repair_audio = _make_audio_player("RepairAudioPlayer", Vector3(0.0, 2.4, 0.0), -14.0)
	_loader_audio = _make_audio_player("LoaderAudioPlayer", Vector3(0.0, 2.2, 0.0), -13.0)

	if not _is_headless:
		_clamp_audio.stream = ProceduralSfxFactory.create_hydraulic_clamp()
		_repair_audio.stream = ProceduralSfxFactory.create_welding_arc()
		_loader_audio.stream = ProceduralSfxFactory.create_mech_loader_loop()


func _make_audio_player(player_name: String, pos: Vector3, vol_db: float) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.name = player_name
	player.position = pos
	player.bus = &"SFX" if AudioServer.get_bus_index("SFX") >= 0 else &"Master"
	player.volume_db = vol_db
	player.unit_size = 6.0
	player.max_distance = 18.0
	_audio_root.add_child(player)
	return player


func _sync_type_visibility() -> void:
	if _repair_rig != null:
		_repair_rig.visible = (_station_type == TYPE_REPAIR)
	if _ammo_rig != null:
		_ammo_rig.visible = (_station_type == TYPE_AMMO_LOADOUT)


func _update_clamps(dt: float, is_occupied: bool) -> void:
	var target: float = 1.0 if is_occupied else 0.0
	_clamp_deploy = move_toward(_clamp_deploy, target, dt * CLAMP_DEPLOY_SPEED)
	var eased: float = _ease_in_out_cubic(_clamp_deploy)

	for unit in _clamps:
		if unit.slide_carriage != null:
			unit.slide_carriage.position.z = lerpf(0.0, 0.72, eased)
		if unit.jaw_pivot != null:
			unit.jaw_pivot.rotation_degrees.x = lerpf(-72.0, 0.0, eased)
		if unit.piston_rod != null:
			unit.piston_rod.scale.y = lerpf(0.35, 1.18, eased)
			unit.piston_rod.position.z = lerpf(0.04, 0.34, eased)


func _update_beacons(dt: float, is_owned: bool, is_occupied: bool, status_color: Color) -> void:
	if not is_owned:
		_beacon_rot_speed = 0.0
	elif is_occupied:
		_beacon_rot_speed = BEACON_ACTIVE_RAD_PER_SEC
	else:
		_beacon_rot_speed = BEACON_IDLE_RAD_PER_SEC

	var energy: float = 0.0
	if is_owned:
		energy = 3.6 if is_occupied else 1.4

	for bunit in _beacons:
		bunit.angle = fmod(bunit.angle + _beacon_rot_speed * dt, TAU)
		if bunit.rotor != null:
			bunit.rotor.rotation.y = bunit.angle
		if bunit.emitter_mat != null:
			bunit.emitter_mat.albedo_color = status_color
			bunit.emitter_mat.emission = status_color
			bunit.emitter_mat.emission_energy_multiplier = energy


func _update_common_exhaust(is_occupied: bool) -> void:
	var vent_cycle: float = fmod(_work_time, 2.2)
	var emit_now: bool = is_occupied and vent_cycle < 0.55
	for p in _exhaust_vents:
		if p != null and is_instance_valid(p):
			p.emitting = emit_now


func _update_repair_rig(dt: float, is_occupied: bool, target_local: Vector3) -> void:
	# 1. Overhead scanner carriage & diagnostic light bar
	if _scanner_carriage != null:
		var target_x: float = clampf(target_local.x + sin(_work_time * 1.4) * 1.35, -1.65, 1.65) if is_occupied else 0.0
		if dt > 0.0:
			_scanner_carriage.position.x = lerpf(_scanner_carriage.position.x, target_x, clampf(dt * 4.5, 0.0, 1.0))

	if _scan_light_bar != null:
		_scan_light_bar.visible = is_occupied
		if is_occupied:
			var sweep_t: float = 0.5 + 0.5 * sin(_work_time * 2.6)
			_scan_light_bar.position.y = lerpf(-1.05, -4.15, sweep_t)
			var scan_col: Color = Color(0.22, 0.92, 0.48, 0.50).lerp(Color(0.96, 0.72, 0.16, 0.55), sweep_t)
			_mat_scan_bar.albedo_color = scan_col
			_mat_scan_bar.emission = Color(scan_col.r, scan_col.g, scan_col.b, 1.0)
			_mat_scan_bar.emission_energy_multiplier = 2.2 + 0.8 * absf(sin(_work_time * 6.0))

	# 2. Dual 2-joint IK welding robot arms
	var any_welding: bool = false
	for arm in _weld_arms:
		_step_weld_arm(arm, dt, is_occupied, target_local)
		if arm.state == WeldArmUnit.ArmState.WELDING:
			any_welding = true

	# 3. 3D welding arc loop audio
	if _repair_audio != null and is_instance_valid(_repair_audio):
		if any_welding and not _is_headless and _repair_audio.stream != null:
			if not _repair_audio.playing:
				_repair_audio.play()
		elif _repair_audio.playing:
			_repair_audio.stop()


func _step_weld_arm(arm: WeldArmUnit, dt: float, is_occupied: bool, target_center_local: Vector3) -> void:
	arm.flicker_time += dt

	if not is_occupied:
		arm.state = WeldArmUnit.ArmState.STOWED
		arm.state_timer = 0.0
		var retract_alpha: float = clampf(dt * 4.5, 0.0, 1.0)
		arm.current_effector_local = arm.current_effector_local.lerp(arm.stowed_local, retract_alpha) if dt > 0.0 else arm.current_effector_local
		arm.move_start_local = arm.current_effector_local
		_solve_weld_arm_ik(arm, arm.current_effector_local)
		_apply_weld_arm_vfx(arm, false)
		return

	if arm.state == WeldArmUnit.ArmState.STOWED:
		arm.state = WeldArmUnit.ArmState.MOVING
		arm.state_timer = arm.phase_seed
		arm.move_start_local = arm.current_effector_local
		if arm.state_timer >= WeldArmUnit.MOVE_DURATION:
			arm.state_timer = fmod(arm.state_timer, WeldArmUnit.MOVE_DURATION)

	arm.state_timer += dt
	var offset: Vector3 = arm.target_offsets[arm.target_index % arm.target_offsets.size()]
	var active_target: Vector3 = target_center_local + offset
	var shoulder_local: Vector3 = arm.root.position + arm.shoulder_offset
	var to_shoulder: Vector3 = shoulder_local - active_target
	var standoff_dir: Vector3 = to_shoulder.normalized() if to_shoulder.length_squared() > 0.0001 else Vector3(float(arm.side), 0.3, 0.0).normalized()
	var standoff_target: Vector3 = active_target + standoff_dir * WeldArmUnit.APPROACH_STANDOFF

	match arm.state:
		WeldArmUnit.ArmState.MOVING:
			var t: float = clampf(arm.state_timer / WeldArmUnit.MOVE_DURATION, 0.0, 1.0)
			arm.current_effector_local = arm.move_start_local.lerp(standoff_target, _ease_in_out_cubic(t))
			if arm.state_timer >= WeldArmUnit.MOVE_DURATION:
				arm.state = WeldArmUnit.ArmState.APPROACHING
				arm.state_timer = 0.0
				arm.move_start_local = arm.current_effector_local
		WeldArmUnit.ArmState.APPROACHING:
			var t: float = clampf(arm.state_timer / WeldArmUnit.APPROACH_DURATION, 0.0, 1.0)
			arm.current_effector_local = arm.move_start_local.lerp(active_target, _ease_in_out_cubic(t))
			if arm.state_timer >= WeldArmUnit.APPROACH_DURATION:
				arm.state = WeldArmUnit.ArmState.WELDING
				arm.state_timer = 0.0
		WeldArmUnit.ArmState.WELDING:
			var jitter := Vector3(
				sin(arm.flicker_time * 24.0) * 0.65 + sin(arm.flicker_time * 51.0) * 0.35,
				cos(arm.flicker_time * 19.0) * 0.55 + sin(arm.flicker_time * 43.0) * 0.45,
				sin(arm.flicker_time * 31.0 + 1.1) * 0.50
			) * WeldArmUnit.WELD_JITTER_AMP
			arm.current_effector_local = active_target + jitter
			if arm.state_timer >= WeldArmUnit.WELD_DURATION:
				arm.state = WeldArmUnit.ArmState.COOLDOWN
				arm.state_timer = 0.0
				arm.move_start_local = arm.current_effector_local
		WeldArmUnit.ArmState.COOLDOWN:
			var t: float = clampf(arm.state_timer / WeldArmUnit.COOLDOWN_DURATION, 0.0, 1.0)
			arm.current_effector_local = arm.move_start_local.lerp(standoff_target, _ease_in_out_cubic(t))
			if arm.state_timer >= WeldArmUnit.COOLDOWN_DURATION:
				arm.target_index = (arm.target_index + 1) % arm.target_offsets.size()
				arm.state = WeldArmUnit.ArmState.MOVING
				arm.state_timer = 0.0
				arm.move_start_local = arm.current_effector_local

	_solve_weld_arm_ik(arm, arm.current_effector_local)
	_apply_weld_arm_vfx(arm, arm.state == WeldArmUnit.ArmState.WELDING)


func _solve_weld_arm_ik(arm: WeldArmUnit, target_in_rig: Vector3) -> void:
	if arm.root == null or arm.shoulder_joint == null or arm.elbow_joint == null:
		return

	var shoulder_in_root: Vector3 = arm.shoulder_offset
	var target_in_root: Vector3 = target_in_rig - arm.root.position
	var to_target: Vector3 = target_in_root - shoulder_in_root
	var raw_dist: float = to_target.length()
	var dir: Vector3 = to_target / raw_dist if raw_dist > 0.0001 else Vector3(-float(arm.side), -0.2, 0.0).normalized()

	var l1: float = WeldArmUnit.UPPER_LEN
	var l2: float = WeldArmUnit.FOREARM_LEN
	var min_reach: float = absf(l1 - l2) + 0.12
	var max_reach: float = (l1 + l2) - 0.04
	var dist: float = clampf(raw_dist, min_reach, max_reach)
	var clamped_target: Vector3 = shoulder_in_root + dir * dist

	var pole := Vector3(float(arm.side) * 0.25, 0.92, -0.28).normalized()
	var bend_proj: Vector3 = pole - dir * pole.dot(dir)
	if bend_proj.length_squared() < 0.0001:
		bend_proj = Vector3.UP - dir * Vector3.UP.dot(dir)
		if bend_proj.length_squared() < 0.0001:
			bend_proj = Vector3(0.0, 0.0, -1.0) - dir * Vector3(0.0, 0.0, -1.0).dot(dir)
	var bend_dir: Vector3 = bend_proj.normalized()

	var cos_alpha: float = clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var sin_alpha: float = sqrt(maxf(0.0, 1.0 - cos_alpha * cos_alpha))
	var elbow_in_root: Vector3 = shoulder_in_root + dir * (l1 * cos_alpha) + bend_dir * (l1 * sin_alpha)

	var upper_dir: Vector3 = (elbow_in_root - shoulder_in_root).normalized()
	var forearm_vec: Vector3 = clamped_target - elbow_in_root
	var forearm_dir: Vector3 = forearm_vec.normalized() if forearm_vec.length_squared() > 0.000001 else upper_dir

	var hinge_x: Vector3 = upper_dir.cross(forearm_dir)
	if hinge_x.length_squared() < 0.000001:
		hinge_x = upper_dir.cross(bend_dir)
		if hinge_x.length_squared() < 0.000001:
			hinge_x = Vector3.RIGHT
	hinge_x = hinge_x.normalized()
	var plane_z: Vector3 = hinge_x.cross(upper_dir).normalized()

	var shoulder_basis := Basis(hinge_x, upper_dir, plane_z).orthonormalized()
	arm.shoulder_joint.transform = Transform3D(shoulder_basis, shoulder_in_root)

	var elbow_bend: float = acos(clampf(upper_dir.dot(forearm_dir), -1.0, 1.0))
	arm.elbow_joint.rotation = Vector3(elbow_bend, 0.0, 0.0)

	if arm.yaw_turret != null:
		var yaw_ang: float = atan2(float(arm.side) * to_target.z, -float(arm.side) * to_target.x)
		arm.yaw_turret.rotation = Vector3(0.0, clampf(yaw_ang, -1.2, 1.2), 0.0)


func _apply_weld_arm_vfx(arm: WeldArmUnit, welding: bool) -> void:
	if arm.spark_particles != null:
		arm.spark_particles.emitting = welding
	if arm.smoke_particles != null:
		arm.smoke_particles.emitting = welding
	if arm.arc_core_mesh != null:
		arm.arc_core_mesh.visible = welding
		if welding:
			var pulse: float = 0.85 + 0.45 * absf(sin(arm.flicker_time * 47.0))
			arm.arc_core_mesh.scale = Vector3.ONE * pulse
	if arm.arc_light != null:
		if welding:
			var wave: float = 0.5 + 0.5 * sin(arm.flicker_time * 62.0) * cos(arm.flicker_time * 37.0)
			var spike: float = arm.rng.randf_range(0.78, 1.32)
			var dropout: float = 0.35 if arm.rng.randf() < 0.08 else 1.0
			arm.arc_light.light_energy = (2.4 + 2.8 * wave) * spike * dropout
		else:
			arm.arc_light.light_energy = 0.0


func _update_ammo_rig(dt: float, is_occupied: bool) -> void:
	# 1. Overhead ammo crane trolley & telescoping hoist
	if _crane_trolley != null:
		var target_x: float = clampf(sin(_work_time * 1.15) * 1.55, -1.55, 1.55) if is_occupied else 0.0
		if dt > 0.0:
			_crane_trolley.position.x = lerpf(_crane_trolley.position.x, target_x, clampf(dt * 3.8, 0.0, 1.0))

	var target_hoist: float = (0.25 + 0.75 * (0.5 + 0.5 * sin(_work_time * 1.85))) if is_occupied else 0.0
	if dt > 0.0:
		_hoist_extension = move_toward(_hoist_extension, target_hoist, dt * 1.6)
	var cable_len: float = lerpf(0.55, 1.85, _hoist_extension)
	if _hoist_cable != null:
		_hoist_cable.scale.y = cable_len
		_hoist_cable.position.y = -0.10 - cable_len * 0.5
	if _hoist_head != null:
		_hoist_head.position.y = -0.10 - cable_len
		if is_occupied:
			_hoist_head.rotation.z = cos(_work_time * 1.15) * 0.11 + sin(_work_time * 3.4) * 0.03
			_hoist_head.rotation.x = sin(_work_time * 2.3) * 0.04
		elif dt > 0.0:
			_hoist_head.rotation = _hoist_head.rotation.lerp(Vector3.ZERO, clampf(dt * 5.0, 0.0, 1.0))
	if _winch_drum != null:
		_winch_drum.rotation.x = _hoist_extension * TAU * 1.8

	# 2. Dual 6-chamber rotating drum magazines (ratcheted intermittent step rotation)
	var step_angle: float = TAU / float(DRUM_CHAMBER_COUNT)
	for drum in _drums:
		if is_occupied:
			var t_drum: float = _work_time + drum.phase_offset
			var step_idx: float = floor(t_drum / DRUM_STEP_PERIOD)
			var rem: float = fmod(t_drum, DRUM_STEP_PERIOD)
			var sub_prog: float = clampf(rem / DRUM_STEP_MOVE_TIME, 0.0, 1.0)
			# Crisp mechanical ratchet curve with subtle settle
			var eased: float = _ease_in_out_cubic(sub_prog)
			var overshoot: float = sin(sub_prog * PI) * 0.06 if sub_prog < 1.0 else 0.0
			drum.current_angle = (step_idx + eased + overshoot) * step_angle
		if drum.rotor != null:
			drum.rotor.rotation.z = drum.current_angle

	# 3. Ammo conveyors & looping crates
	if is_occupied:
		_conveyor_phase = fmod(_conveyor_phase + dt * 0.65, 1.0)
	for conv in _conveyors:
		var side_f: float = float(conv.side)
		for roller in conv.rollers:
			if is_occupied and dt > 0.0:
				roller.rotate_object_local(Vector3.UP, -side_f * dt * 6.5)
		var crate_count: int = conv.crates.size()
		for idx in range(crate_count):
			var crate: Node3D = conv.crates[idx]
			var u: float = fmod(_conveyor_phase + float(idx) / float(crate_count), 1.0)
			# Convey from outer post side toward center AT
			var local_x: float = lerpf(side_f * 0.68, -side_f * 0.68, u)
			crate.position = Vector3(local_x, 0.04, 0.0)
			var edge_fade: float = minf(clampf(u / 0.12, 0.0, 1.0), clampf((1.0 - u) / 0.12, 0.0, 1.0))
			var sc: float = lerpf(0.25, 1.0, edge_fade)
			crate.scale = Vector3(sc, sc, sc)

	# 4. Telescoping feeder arms + reciprocating nozzles
	var target_feeder: float = 1.0 if is_occupied else 0.0
	_feeder_deploy = move_toward(_feeder_deploy, target_feeder, dt * FEEDER_DEPLOY_SPEED)
	var feeder_eased: float = _ease_in_out_cubic(_feeder_deploy)
	for feeder in _feeders:
		var side_f: float = float(feeder.side)
		var ext: float = lerpf(0.28, 1.15, feeder_eased)
		if feeder.head != null:
			feeder.head.position.x = -side_f * ext
		if feeder.piston_rod != null:
			feeder.piston_rod.scale.y = lerpf(0.45, 1.55, feeder_eased)
			feeder.piston_rod.position.x = -side_f * (ext * 0.5)
		if feeder.nozzle != null:
			var stroke: float = 0.0
			if is_occupied and _feeder_deploy > 0.6:
				stroke = (0.5 + 0.5 * sin(_work_time * 9.5 + feeder.phase_offset)) * 0.24
			feeder.nozzle.position.x = -side_f * (0.32 + stroke)

	# 5. Periodic compressed air purge steam puffs
	var purge_cycle: float = fmod(_work_time, 1.35)
	var purge_emit: bool = is_occupied and purge_cycle < 0.35
	for p in _air_purge_vents:
		if p != null and is_instance_valid(p):
			p.emitting = purge_emit

	# 6. 3D ammo loader loop audio
	if _loader_audio != null and is_instance_valid(_loader_audio):
		if is_occupied and not _is_headless and _loader_audio.stream != null:
			if not _loader_audio.playing:
				_loader_audio.play()
		elif _loader_audio.playing:
			_loader_audio.stop()


func _stop_repair_vfx_and_audio() -> void:
	if _scan_light_bar != null:
		_scan_light_bar.visible = false
	for arm in _weld_arms:
		arm.state = WeldArmUnit.ArmState.STOWED
		arm.state_timer = 0.0
		_apply_weld_arm_vfx(arm, false)
	if _repair_audio != null and is_instance_valid(_repair_audio) and _repair_audio.playing:
		_repair_audio.stop()


func _stop_ammo_vfx_and_audio() -> void:
	for p in _air_purge_vents:
		if p != null and is_instance_valid(p):
			p.emitting = false
	if _loader_audio != null and is_instance_valid(_loader_audio) and _loader_audio.playing:
		_loader_audio.stop()


func _play_clamp_sound() -> void:
	if _is_headless or _clamp_audio == null or not is_instance_valid(_clamp_audio):
		return
	if _clamp_audio.stream != null:
		_clamp_audio.play()


func _resolve_occupant_local_center(mech: Node) -> Vector3:
	if mech != null and is_instance_valid(mech) and mech is Node3D and mech.is_inside_tree():
		var world_pos: Vector3 = (mech as Node3D).global_position + Vector3(0.0, 1.65, 0.0)
		var local_pos: Vector3 = to_local(world_pos) if is_inside_tree() else Vector3(0.0, 1.8, 0.0)
		return Vector3(
			clampf(local_pos.x, -1.9, 1.9),
			clampf(local_pos.y, 0.7, 3.4),
			clampf(local_pos.z, -1.9, 1.9)
		)
	var fallback_world: Vector3 = to_global(Vector3(0.0, 1.8, 0.0)) if is_inside_tree() else Vector3(0.0, 1.8, 0.0)
	return to_local(fallback_world) if is_inside_tree() else Vector3(0.0, 1.8, 0.0)


func _create_spark_particles(node_name: String) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.name = node_name
	p.emitting = false
	p.amount = 28
	p.lifetime = 0.58
	p.lifetime_randomness = 0.42
	p.local_coords = false

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 0.92, 0.72, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.62, 0.16, 1.0)
	mat.emission_energy_multiplier = 4.2

	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.02, 0.14, 0.02)
	mesh.material = mat
	p.mesh = mesh

	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.03
	p.particle_flag_align_y = true
	p.direction = Vector3(0.0, -0.45, 0.75)
	p.spread = 82.0
	p.gravity = Vector3(0.0, -12.0, 0.0)
	p.initial_velocity_min = 2.8
	p.initial_velocity_max = 7.2
	p.damping_min = 0.6
	p.damping_max = 1.5
	p.scale_amount_min = 0.55
	p.scale_amount_max = 1.25

	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.25, 0.68, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 0.98, 0.86, 1.0),
		Color(1.0, 0.68, 0.18, 1.0),
		Color(0.95, 0.28, 0.04, 0.85),
		Color(0.20, 0.03, 0.0, 0.0),
	])
	p.color_ramp = grad
	return p


func _create_weld_smoke_particles(node_name: String) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.name = node_name
	p.emitting = false
	p.amount = 12
	p.lifetime = 1.45
	p.lifetime_randomness = 0.30
	p.local_coords = false

	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.84, 0.88, 0.92, 0.34)
	mat.roughness = 1.0

	var mesh := SphereMesh.new()
	mesh.radius = 0.075
	mesh.height = 0.15
	mesh.radial_segments = 6
	mesh.rings = 4
	mesh.material = mat
	p.mesh = mesh

	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.04
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.spread = 28.0
	p.gravity = Vector3(0.0, 0.55, 0.0)
	p.initial_velocity_min = 0.22
	p.initial_velocity_max = 0.58
	p.damping_min = 0.3
	p.damping_max = 0.6
	p.scale_amount_min = 0.55
	p.scale_amount_max = 1.55

	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.22, 0.72, 1.0])
	grad.colors = PackedColorArray([
		Color(0.90, 0.94, 0.98, 0.0),
		Color(0.84, 0.88, 0.92, 0.34),
		Color(0.72, 0.75, 0.78, 0.16),
		Color(0.60, 0.62, 0.65, 0.0),
	])
	p.color_ramp = grad
	return p


func _create_steam_particles(node_name: String, amount_val: int, dir_vec: Vector3) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.name = node_name
	p.emitting = false
	p.amount = amount_val
	p.lifetime = 0.95
	p.lifetime_randomness = 0.25
	p.local_coords = false

	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.88, 0.90, 0.92, 0.32)
	mat.roughness = 1.0

	var mesh := SphereMesh.new()
	mesh.radius = 0.09
	mesh.height = 0.18
	mesh.radial_segments = 6
	mesh.rings = 4
	mesh.material = mat
	p.mesh = mesh

	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.05
	p.direction = dir_vec.normalized() if dir_vec.length_squared() > 0.0001 else Vector3.UP
	p.spread = 24.0
	p.gravity = Vector3(0.0, 0.9, 0.0)
	p.initial_velocity_min = 0.85
	p.initial_velocity_max = 1.65
	p.damping_min = 0.6
	p.damping_max = 1.2
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.75

	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.18, 0.70, 1.0])
	grad.colors = PackedColorArray([
		Color(0.94, 0.96, 0.98, 0.0),
		Color(0.88, 0.91, 0.94, 0.32),
		Color(0.76, 0.79, 0.82, 0.14),
		Color(0.65, 0.68, 0.70, 0.0),
	])
	p.color_ramp = grad
	return p


func _add_box(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	size: Vector3,
	mat: Material
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	parent.add_child(mi)
	return mi


func _add_cylinder(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	top_r: float,
	bot_r: float,
	h: float,
	mat: Material,
	segments: int = 8
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bot_r
	mesh.height = h
	mesh.radial_segments = segments
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	parent.add_child(mi)
	return mi


func _ease_in_out_cubic(t: float) -> float:
	if t < 0.5:
		return 4.0 * t * t * t
	var f: float = -2.0 * t + 2.0
	return 1.0 - (f * f * f) * 0.5
