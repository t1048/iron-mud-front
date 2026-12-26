class_name SupplyZoneMechRig
extends Node3D

const ProceduralSfxFactoryScript = preload("res://scripts/audio/ProceduralSfxFactory.gd")

enum ArmState {
	STOWED = 0,
	MOVING = 1,
	APPROACHING = 2,
	WELDING = 3,
	COOLDOWN = 4,
}

enum ArmMount {
	SIDE_WEST = 0,
	SIDE_EAST = 1,
	CEILING = 2,
}

const TURNTABLE_IDLE_SPEED := 0.14
const TURNTABLE_ACTIVE_SPEED := 0.72
const PYLON_IDLE_SPEED := 1.4
const PYLON_ACTIVE_SPEED := 7.6
const PYLON_GUARD_STOWED_Y := 0.28
const PYLON_GUARD_DEPLOYED_Y := 0.92
const CRANE_MIN_X := -3.35
const CRANE_MAX_X := 3.35
const CRANE_PATROL_AMPLITUDE := 2.85
const CRANE_PATROL_SPEED := 0.32
const HOIST_STOWED_LEN := 0.60
const HOIST_ACTIVE_BASE_LEN := 1.78
const FAN_IDLE_SPEED := 2.2
const FAN_ACTIVE_SPEED := 14.0
const PISTON_BASE_Y := 1.12
const PISTON_IDLE_SPEED := 1.1
const PISTON_ACTIVE_SPEED := 7.8
const PISTON_IDLE_AMP := 0.10
const PISTON_ACTIVE_AMP := 0.32
const AMMO_LIFT_BASE_Y := 0.24
const AMMO_LIFT_STROKE := 1.68
const AMMO_SHUTTLE_BASE_X := 0.85
const AMMO_SHUTTLE_STROKE := 1.42
const AMMO_DRUM_STEP_ANGLE := TAU / 6.0
const AMMO_DRUM_CYCLE_SEC := 0.85
const AMMO_DRUM_MOVE_SEC := 0.28
const STEAM_CYCLE_SEC := 2.60
const STEAM_BURST_START_SEC := 0.12
const STEAM_BURST_DURATION_SEC := 1.15
const MAX_SUBSTEP_DT := 0.1


class WeldingArmUnit extends RefCounted:
	var arm_id: String = ""
	var mount_type: int = ArmMount.SIDE_WEST
	var arm_root: Node3D = null
	var base_pivot: Node3D = null
	var yaw_turret: Node3D = null
	var shoulder_joint: Node3D = null
	var elbow_joint: Node3D = null
	var wrist_joint: Node3D = null
	var nozzle_tip: Marker3D = null
	var spark_particles: CPUParticles3D = null
	var smoke_particles: CPUParticles3D = null
	var arc_light: OmniLight3D = null
	var arc_core_mesh: MeshInstance3D = null
	var arc_audio: AudioStreamPlayer3D = null

	var turret_offset_y: float = 0.20
	var shoulder_offset_y: float = 0.38
	var upper_arm_length: float = 2.95
	var forearm_length: float = 3.05
	var pole_rig_dir: Vector3 = Vector3.UP
	var stowed_bp: Vector3 = Vector3(0.0, 0.88, -0.42)
	var weld_offsets: PackedVector3Array = PackedVector3Array()

	var move_duration: float = 0.80
	var approach_duration: float = 0.28
	var weld_duration: float = 2.0
	var cooldown_duration: float = 0.48
	var approach_standoff: float = 0.36
	var weld_jitter_amplitude: float = 0.04

	var state: int = ArmState.STOWED
	var state_timer: float = 0.0
	var point_index: int = 0
	var current_effector_bp: Vector3 = Vector3(0.0, 0.88, -0.42)
	var move_start_bp: Vector3 = Vector3(0.0, 0.88, -0.42)
	var last_yaw: float = 0.0
	var flicker_time: float = 0.0
	var assigned_mech: Node = null
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()


@export var auto_process: bool = true
@export var enable_audio: bool = true

var _built: bool = false
var _is_headless: bool = false
var _is_active: bool = false
var _active_blend: float = 0.0
var _sim_time: float = 0.0

var _active_mechs: Array[Node] = []

# Shared materials
var _mat_steel: StandardMaterial3D = null
var _mat_steel_dark: StandardMaterial3D = null
var _mat_rust: StandardMaterial3D = null
var _mat_olive_crate: StandardMaterial3D = null
var _mat_hazard: StandardMaterial3D = null
var _mat_concrete: StandardMaterial3D = null
var _mat_chrome: StandardMaterial3D = null
var _mat_copper: StandardMaterial3D = null
var _mat_turntable_led: StandardMaterial3D = null
var _mat_patrol_beacon: StandardMaterial3D = null
var _mat_ammo_leds: Array[StandardMaterial3D] = []
var _mat_arc_core: StandardMaterial3D = null
var _mat_spark: StandardMaterial3D = null
var _mat_smoke: StandardMaterial3D = null
var _mat_steam: StandardMaterial3D = null

# Subsystem 1: Turntable Ring
var _turntable_ring: Node3D = null
var _turntable_angle: float = 0.0
var _turntable_speed: float = TURNTABLE_IDLE_SPEED
var _turntable_led_energy: float = 0.45

# Subsystem 2: Four Corner Pylons
var _pylon_guards: Array[Node3D] = []
var _pylon_rotors: Array[Node3D] = []
var _pylon_guard_deploy: float = 0.0
var _pylon_rotor_angles: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _pylon_rotor_speed: float = PYLON_IDLE_SPEED

# Subsystem 3: Overhead Traveling Crane & Hoist
var _crane_trolley: Node3D = null
var _winch_drum: MeshInstance3D = null
var _hoist_cable: MeshInstance3D = null
var _hoist_hook_pivot: Node3D = null
var _crane_x: float = 0.0
var _crane_vel_x: float = 0.0
var _crane_patrol_phase: float = 0.0
var _hoist_extension: float = HOIST_STOWED_LEN
var _hoist_sway_phase: float = 0.0

# Subsystem 3 & 4: Welding Arms (0 = West, 1 = East, 2 = Ceiling)
var _arms: Array[WeldingArmUnit] = []

# Subsystem 5: Automated Ammo Supply Unit
var _ammo_lift_platform: Node3D = null
var _ammo_lift_rod: MeshInstance3D = null
var _ammo_drum_rotor: Node3D = null
var _ammo_shuttle_loader: Node3D = null
var _ammo_lift_phase: float = 0.0
var _ammo_lift_y: float = AMMO_LIFT_BASE_Y
var _ammo_drum_timer: float = 0.0
var _ammo_drum_base_steps: int = 0
var _ammo_drum_angle: float = 0.0
var _ammo_shuttle_phase: float = 0.0
var _ammo_shuttle_x: float = AMMO_SHUTTLE_BASE_X
var _ammo_led_phase: float = 0.0
var _ammo_active_led_index: int = -1

# Subsystem 6: Hydraulic & Cooling Plant
var _piston_rod_a: Node3D = null
var _piston_rod_b: Node3D = null
var _cooling_fan_rotor: Node3D = null
var _steam_particles: CPUParticles3D = null
var _piston_phase: float = 0.0
var _piston_a_y: float = PISTON_BASE_Y
var _piston_b_y: float = PISTON_BASE_Y
var _cooling_fan_angle: float = 0.0
var _cooling_fan_speed: float = FAN_IDLE_SPEED
var _steam_timer: float = 0.0

var _all_particles: Array[CPUParticles3D] = []
var _all_audio_players: Array[AudioStreamPlayer3D] = []
var _all_arc_lights: Array[OmniLight3D] = []


func _ready() -> void:
	_is_headless = DisplayServer.get_name() == "headless"
	ensure_built()
	set_process(auto_process)
	step_animation(0.0)


func _exit_tree() -> void:
	stop_all_effects()


func _process(delta: float) -> void:
	if not auto_process:
		return
	step_animation(minf(maxf(0.0, delta), MAX_SUBSTEP_DT))


func ensure_built() -> void:
	if _built:
		return
	_built = true
	_is_headless = DisplayServer.get_name() == "headless"
	_init_materials()
	_build_turntable_rig()
	_build_corner_pylons()
	_build_overhead_crane_and_ceiling_arm()
	_build_side_welding_arms()
	_build_ammo_supply_unit()
	_build_hydraulic_cooling_plant()


func set_active_mechs(mechs: Array[Node]) -> void:
	var was_active: bool = _is_active
	_active_mechs.clear()
	for mech in mechs:
		if mech != null and is_instance_valid(mech):
			_active_mechs.append(mech)
	_is_active = not _active_mechs.is_empty()

	if not _built:
		return

	if _is_active and not was_active:
		_steam_timer = 0.0
		_ammo_drum_timer = 0.0
		for i in range(_arms.size()):
			var arm: WeldingArmUnit = _arms[i]
			if arm.state == ArmState.STOWED:
				arm.state = ArmState.MOVING
				arm.state_timer = 0.0
				arm.move_start_bp = arm.current_effector_bp
	elif not _is_active and was_active:
		_steam_timer = 0.0
		if _steam_particles != null and is_instance_valid(_steam_particles):
			_steam_particles.emitting = false
		for arm in _arms:
			arm.assigned_mech = null
			arm.state = ArmState.STOWED
			arm.state_timer = 0.0
			arm.move_start_bp = arm.current_effector_bp
			_apply_arm_vfx_and_audio(arm, false)


func step_animation(delta: float) -> void:
	if not _built:
		ensure_built()
	_prune_invalid_active_mechs()

	if delta <= 0.0:
		_step_single(0.0)
		return

	var remaining: float = delta
	while remaining > 0.0:
		var dt: float = minf(remaining, MAX_SUBSTEP_DT)
		_step_single(dt)
		remaining -= dt


func stop_all_effects() -> void:
	for player in _all_audio_players:
		if player != null and is_instance_valid(player):
			if player.playing:
				player.stop()
	for emitter in _all_particles:
		if emitter != null and is_instance_valid(emitter):
			emitter.emitting = false
	for light in _all_arc_lights:
		if light != null and is_instance_valid(light):
			light.light_energy = 0.0
	for arm in _arms:
		if arm.arc_core_mesh != null and is_instance_valid(arm.arc_core_mesh):
			arm.arc_core_mesh.visible = false


func resolve_mech_world_position(mech: Node) -> Vector3:
	if mech != null and is_instance_valid(mech):
		if mech is Node3D and mech.is_inside_tree():
			return (mech as Node3D).global_position + Vector3(0.0, 2.0, 0.0)
	if is_inside_tree():
		return to_global(Vector3(0.0, 2.0, 0.0))
	return Vector3(0.0, 2.0, 0.0)


func is_rig_active() -> bool:
	return _is_active


func get_active_blend() -> float:
	return _active_blend


func get_turntable_angle() -> float:
	return _turntable_angle


func get_turntable_speed() -> float:
	return _turntable_speed


func get_turntable_led_energy() -> float:
	return _turntable_led_energy


func get_pylon_guard_deploy() -> float:
	return _pylon_guard_deploy


func get_pylon_rotor_angle(index: int = 0) -> float:
	if index < 0 or index >= _pylon_rotor_angles.size():
		return 0.0
	return _pylon_rotor_angles[index]


func get_pylon_rotor_speed() -> float:
	return _pylon_rotor_speed


func get_crane_x() -> float:
	return _crane_x


func get_hoist_extension() -> float:
	return _hoist_extension


func get_arm_count() -> int:
	return _arms.size()


func get_arm_state(index: int) -> int:
	if index < 0 or index >= _arms.size():
		return ArmState.STOWED
	return _arms[index].state


func get_arm_state_name(index: int) -> String:
	match get_arm_state(index):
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


func is_arm_welding(index: int) -> bool:
	return get_arm_state(index) == ArmState.WELDING


func is_any_arm_welding() -> bool:
	for arm in _arms:
		if arm.state == ArmState.WELDING:
			return true
	return false


func get_arm_assigned_mech(index: int) -> Node:
	if index < 0 or index >= _arms.size():
		return null
	var m: Node = _arms[index].assigned_mech
	if m != null and is_instance_valid(m):
		return m
	return null


func get_arm_nozzle_local_position(index: int) -> Vector3:
	if index < 0 or index >= _arms.size():
		return Vector3.ZERO
	var arm: WeldingArmUnit = _arms[index]
	if arm.nozzle_tip == null or not is_instance_valid(arm.nozzle_tip):
		return Vector3.ZERO
	var xform: Transform3D = _get_transform_in_rig(arm.nozzle_tip)
	return xform.origin


func get_arm_spark_particles(index: int) -> CPUParticles3D:
	if index < 0 or index >= _arms.size():
		return null
	return _arms[index].spark_particles


func get_arm_smoke_particles(index: int) -> CPUParticles3D:
	if index < 0 or index >= _arms.size():
		return null
	return _arms[index].smoke_particles


func get_arm_arc_light(index: int) -> OmniLight3D:
	if index < 0 or index >= _arms.size():
		return null
	return _arms[index].arc_light


func get_arm_audio_player(index: int) -> AudioStreamPlayer3D:
	if index < 0 or index >= _arms.size():
		return null
	return _arms[index].arc_audio


func get_ammo_lift_y() -> float:
	return _ammo_lift_y


func get_ammo_drum_angle() -> float:
	return _ammo_drum_angle


func get_ammo_shuttle_x() -> float:
	return _ammo_shuttle_x


func get_ammo_active_led_index() -> int:
	return _ammo_active_led_index


func get_piston_a_y() -> float:
	return _piston_a_y


func get_piston_b_y() -> float:
	return _piston_b_y


func get_cooling_fan_angle() -> float:
	return _cooling_fan_angle


func get_cooling_fan_speed() -> float:
	return _cooling_fan_speed


func get_steam_particles() -> CPUParticles3D:
	return _steam_particles


func get_all_particle_emitters() -> Array[CPUParticles3D]:
	return _all_particles.duplicate()


func get_all_audio_players() -> Array[AudioStreamPlayer3D]:
	return _all_audio_players.duplicate()


func get_all_arc_lights() -> Array[OmniLight3D]:
	return _all_arc_lights.duplicate()


func _step_single(dt: float) -> void:
	_sim_time += dt
	var target_blend: float = 1.0 if _is_active else 0.0
	if dt > 0.0:
		var blend_rate: float = 3.2 if _is_active else 2.6
		_active_blend = move_toward(_active_blend, target_blend, dt * blend_rate)

	_assign_arm_targets()
	_update_turntable(dt)
	_update_corner_pylons(dt)
	_update_overhead_crane(dt)
	_update_welding_arms(dt)
	_update_ammo_supply_unit(dt)
	_update_hydraulic_cooling_plant(dt)


func _prune_invalid_active_mechs() -> void:
	var changed: bool = false
	for i in range(_active_mechs.size() - 1, -1, -1):
		if _active_mechs[i] == null or not is_instance_valid(_active_mechs[i]):
			_active_mechs.remove_at(i)
			changed = true
	if changed:
		var now_active: bool = not _active_mechs.is_empty()
		if _is_active and not now_active:
			_is_active = false
			for arm in _arms:
				arm.assigned_mech = null
				arm.state = ArmState.STOWED
				arm.state_timer = 0.0
				_apply_arm_vfx_and_audio(arm, false)
			if _steam_particles != null and is_instance_valid(_steam_particles):
				_steam_particles.emitting = false


func _mech_to_rig_local(mech: Node) -> Vector3:
	var world_pos: Vector3 = resolve_mech_world_position(mech)
	if is_inside_tree():
		return to_local(world_pos)
	return world_pos


func _assign_arm_targets() -> void:
	if _arms.is_empty():
		return
	if _active_mechs.is_empty():
		for arm in _arms:
			arm.assigned_mech = null
		return

	var count: int = _active_mechs.size()
	if count == 1:
		var only_mech: Node = _active_mechs[0]
		for arm in _arms:
			arm.assigned_mech = only_mech
		return

	# Multiple mechs in zone: distribute West, East, and Ceiling arms across distinct mechs
	var indexed: Array[Dictionary] = []
	for i in range(count):
		var m: Node = _active_mechs[i]
		var loc: Vector3 = _mech_to_rig_local(m)
		indexed.append({
			"mech": m,
			"x": loc.x,
			"abs_x": absf(loc.x),
			"idx": i,
		})

	indexed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ax: float = float(a["x"])
		var bx: float = float(b["x"])
		if not is_equal_approx(ax, bx):
			return ax < bx
		return int(a["idx"]) < int(b["idx"])
	)

	var west_mech: Node = indexed[0]["mech"] as Node
	var east_mech: Node = indexed[indexed.size() - 1]["mech"] as Node
	var ceiling_mech: Node = west_mech
	if indexed.size() >= 3:
		ceiling_mech = indexed[indexed.size() / 2]["mech"] as Node
	else:
		# Pick whichever mech is closer to gantry centerline for ceiling arm
		var a_abs: float = float(indexed[0]["abs_x"])
		var b_abs: float = float(indexed[1]["abs_x"])
		ceiling_mech = west_mech if a_abs <= b_abs else east_mech

	if _arms.size() > 0:
		_arms[0].assigned_mech = west_mech
	if _arms.size() > 1:
		_arms[1].assigned_mech = east_mech
	if _arms.size() > 2:
		_arms[2].assigned_mech = ceiling_mech


func _init_materials() -> void:
	_mat_steel = _make_env_material("mat_env_steel", Color(0.26, 0.28, 0.30, 1.0), 0.58, 0.62, 0.45)
	_mat_steel_dark = _make_env_material("mat_env_steel", Color(0.16, 0.18, 0.20, 1.0), 0.52, 0.68, 0.45)
	_mat_rust = _make_env_material("mat_env_rust", Color(0.38, 0.31, 0.24, 1.0), 0.80, 0.32, 0.40)
	_mat_olive_crate = _make_env_material("mat_env_rust", Color(0.28, 0.34, 0.23, 1.0), 0.82, 0.25, 0.40)
	_mat_hazard = _make_env_material("mat_env_hazard", Color(0.86, 0.62, 0.12, 1.0), 0.66, 0.18, 0.65)
	_mat_concrete = _make_env_material("mat_env_concrete", Color(0.30, 0.31, 0.29, 1.0), 0.90, 0.12, 0.25)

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

	_mat_turntable_led = StandardMaterial3D.new()
	_mat_turntable_led.resource_name = "mat_turntable_led"
	_mat_turntable_led.albedo_color = Color(0.30, 0.88, 0.52, 1.0)
	_mat_turntable_led.roughness = 0.35
	_mat_turntable_led.emission_enabled = true
	_mat_turntable_led.emission = Color(0.28, 0.92, 0.50, 1.0)
	_mat_turntable_led.emission_energy_multiplier = 0.45

	_mat_patrol_beacon = StandardMaterial3D.new()
	_mat_patrol_beacon.resource_name = "mat_patrol_beacon"
	_mat_patrol_beacon.albedo_color = Color(1.0, 0.66, 0.12, 1.0)
	_mat_patrol_beacon.roughness = 0.25
	_mat_patrol_beacon.emission_enabled = true
	_mat_patrol_beacon.emission = Color(1.0, 0.58, 0.08, 1.0)
	_mat_patrol_beacon.emission_energy_multiplier = 0.65

	_mat_ammo_leds.clear()
	for i in range(4):
		var led_mat := StandardMaterial3D.new()
		led_mat.resource_name = "mat_ammo_led_%d" % i
		led_mat.albedo_color = Color(0.95, 0.76, 0.24, 1.0)
		led_mat.roughness = 0.3
		led_mat.emission_enabled = true
		led_mat.emission = Color(0.98, 0.72, 0.18, 1.0)
		led_mat.emission_energy_multiplier = 0.25
		_mat_ammo_leds.append(led_mat)

	_mat_arc_core = StandardMaterial3D.new()
	_mat_arc_core.resource_name = "mat_welding_arc_core"
	_mat_arc_core.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_arc_core.albedo_color = Color(0.88, 0.96, 1.0, 1.0)
	_mat_arc_core.emission_enabled = true
	_mat_arc_core.emission = Color(0.55, 0.84, 1.0, 1.0)
	_mat_arc_core.emission_energy_multiplier = 7.5

	_mat_spark = StandardMaterial3D.new()
	_mat_spark.resource_name = "mat_welding_spark"
	_mat_spark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_spark.vertex_color_use_as_albedo = true
	_mat_spark.albedo_color = Color(1.0, 0.92, 0.72, 1.0)
	_mat_spark.emission_enabled = true
	_mat_spark.emission = Color(1.0, 0.62, 0.16, 1.0)
	_mat_spark.emission_energy_multiplier = 4.5

	_mat_smoke = StandardMaterial3D.new()
	_mat_smoke.resource_name = "mat_welding_smoke"
	_mat_smoke.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_smoke.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_smoke.vertex_color_use_as_albedo = true
	_mat_smoke.albedo_color = Color(0.84, 0.88, 0.92, 0.34)
	_mat_smoke.roughness = 1.0

	_mat_steam = StandardMaterial3D.new()
	_mat_steam.resource_name = "mat_cooling_steam"
	_mat_steam.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_steam.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_steam.vertex_color_use_as_albedo = true
	_mat_steam.albedo_color = Color(0.90, 0.93, 0.96, 0.42)
	_mat_steam.roughness = 1.0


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
	mat.uv1_scale = Vector3(tri_scale, tri_scale, tri_scale)
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	return mat


func _add_box(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	size: Vector3,
	mat: Material,
	rot_deg: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _add_cyl(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	top_r: float,
	bottom_r: float,
	height: float,
	mat: Material,
	radial_segments: int = 10,
	rot_deg: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bottom_r
	mesh.height = height
	mesh.radial_segments = radial_segments
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


# ==============================================================================
# Subsystem 1: Heavy Maintenance Turntable Ring & Guide LEDs
# ==============================================================================
func _build_turntable_rig() -> void:
	var root := Node3D.new()
	root.name = "TurntableRig"
	add_child(root)

	_turntable_ring = Node3D.new()
	_turntable_ring.name = "TurntableRing"
	_turntable_ring.position = Vector3(0.0, 0.165, 0.0)
	root.add_child(_turntable_ring)

	var seg_count: int = 16
	var ring_radius: float = 3.95
	for i in range(seg_count):
		var angle: float = (float(i) / float(seg_count)) * TAU
		var dir_x: float = sin(angle)
		var dir_z: float = cos(angle)
		var rot_y: float = rad_to_deg(angle)

		# Heavy steel outer turntable arc segment (clears pads, ShuttleLegE, CompressorBase, GantryFoot)
		_add_box(
			_turntable_ring,
			"RingSegment_%d" % i,
			Vector3(dir_x * ring_radius, 0.0, dir_z * ring_radius),
			Vector3(1.56, 0.06, 0.38),
			_mat_steel_dark if (i % 2 == 0) else _mat_steel,
			Vector3(0.0, rot_y, 0.0)
		)

		# Gear-tooth index tab protruding outward (outer corner r ~= 4.384m < 4.50m)
		var tab_r: float = 4.25
		var tab_mat: Material = _mat_hazard if (i % 4 == 0) else _mat_steel
		_add_box(
			_turntable_ring,
			"GearTab_%d" % i,
			Vector3(dir_x * tab_r, 0.02, dir_z * tab_r),
			Vector3(0.38, 0.09, 0.26),
			tab_mat,
			Vector3(0.0, rot_y, 0.0)
		)

		# Recessed glowing guide LED bar on alternating segments
		if i % 2 == 0:
			var led_r: float = 3.60
			_add_box(
				_turntable_ring,
				"GuideLed_%d" % (i / 2),
				Vector3(dir_x * led_r, 0.025, dir_z * led_r),
				Vector3(0.80, 0.035, 0.12),
				_mat_turntable_led,
				Vector3(0.0, rot_y, 0.0)
			)


func _update_turntable(dt: float) -> void:
	_turntable_speed = lerpf(TURNTABLE_IDLE_SPEED, TURNTABLE_ACTIVE_SPEED, _active_blend)
	_turntable_angle = fmod(_turntable_angle + _turntable_speed * dt, TAU)
	if _turntable_ring != null:
		_turntable_ring.rotation.y = _turntable_angle

	var idle_pulse: float = 0.45 + 0.14 * sin(_sim_time * 2.2)
	var active_pulse: float = 2.50 + 0.85 * sin(_sim_time * 7.5)
	_turntable_led_energy = lerpf(idle_pulse, active_pulse, _active_blend)
	if _mat_turntable_led != null:
		_mat_turntable_led.emission_energy_multiplier = _turntable_led_energy
		var idle_col := Color(0.24, 0.84, 0.48, 1.0)
		var active_col := Color(0.98, 0.74, 0.18, 1.0)
		var blended_col: Color = idle_col.lerp(active_col, _active_blend)
		_mat_turntable_led.albedo_color = blended_col
		_mat_turntable_led.emission = blended_col


# ==============================================================================
# Subsystem 2: Four Corner Rotating Patlight Hydraulic Pylons
# ==============================================================================
func _build_corner_pylons() -> void:
	var root := Node3D.new()
	root.name = "CornerPylons"
	add_child(root)

	_pylon_guards.clear()
	_pylon_rotors.clear()
	_pylon_rotor_angles = PackedFloat32Array([0.0, 0.8, 1.6, 2.4])

	var specs: Array[Dictionary] = [
		{"name": "PylonNE", "pos": Vector3(5.4, 0.0, 5.4)},
		{"name": "PylonNW", "pos": Vector3(-5.4, 0.0, 5.4)},
		{"name": "PylonSE", "pos": Vector3(5.4, 0.0, -5.4)},
		{"name": "PylonSW", "pos": Vector3(-5.4, 0.0, -5.4)},
	]

	for i in range(specs.size()):
		var spec: Dictionary = specs[i]
		var pos: Vector3 = spec["pos"] as Vector3
		var pylon := Node3D.new()
		pylon.name = String(spec["name"])
		pylon.position = pos
		# Orient pylon local +Z toward pad center (0, 0, 0)
		var to_center: Vector3 = Vector3(-pos.x, 0.0, -pos.z).normalized()
		pylon.rotation.y = atan2(to_center.x, to_center.z)
		root.add_child(pylon)

		# Reinforced footing collar around existing Beacon* base
		_add_box(pylon, "BasePlinth", Vector3(0.0, 0.16, 0.0), Vector3(0.86, 0.32, 0.86), _mat_concrete)
		_add_box(pylon, "BaseCollar", Vector3(0.0, 0.34, 0.0), Vector3(0.68, 0.12, 0.68), _mat_steel_dark)

		# Elevating hydraulic lock guard on the inward face
		var guard := Node3D.new()
		guard.name = "HydraulicGuard"
		guard.position = Vector3(0.0, PYLON_GUARD_STOWED_Y, 0.34)
		pylon.add_child(guard)

		_add_box(guard, "GuardShield", Vector3(0.0, 0.22, 0.06), Vector3(0.62, 0.44, 0.12), _mat_hazard, Vector3(-12.0, 0.0, 0.0))
		_add_box(guard, "GuardFrame", Vector3(0.0, 0.22, -0.02), Vector3(0.66, 0.48, 0.08), _mat_steel_dark)
		_add_cyl(guard, "HydraulicRodL", Vector3(-0.20, -0.20, -0.04), 0.032, 0.032, 0.68, _mat_chrome, 8)
		_add_cyl(guard, "HydraulicRodR", Vector3(0.20, -0.20, -0.04), 0.032, 0.032, 0.68, _mat_chrome, 8)
		_pylon_guards.append(guard)

		# Top rotating patlight assembly mounted atop existing Beacon* (top at Y=1.80)
		var patlight_base := Node3D.new()
		patlight_base.name = "PatlightHead"
		patlight_base.position = Vector3(0.0, 1.82, 0.0)
		pylon.add_child(patlight_base)

		_add_cyl(patlight_base, "MountPlate", Vector3(0.0, 0.04, 0.0), 0.25, 0.28, 0.08, _mat_steel_dark, 10)
		# 4-bar steel guard cage
		for c in range(4):
			var ca: float = float(c) * (TAU * 0.25) + PI * 0.25
			_add_cyl(
				patlight_base,
				"CageBar_%d" % c,
				Vector3(cos(ca) * 0.21, 0.24, sin(ca) * 0.21),
				0.022,
				0.022,
				0.38,
				_mat_steel,
				6
			)
		_add_cyl(patlight_base, "CageCap", Vector3(0.0, 0.44, 0.0), 0.24, 0.24, 0.06, _mat_steel_dark, 10)

		var rotor := Node3D.new()
		rotor.name = "BeaconRotor"
		rotor.position = Vector3(0.0, 0.23, 0.0)
		rotor.rotation.y = _pylon_rotor_angles[i]
		patlight_base.add_child(rotor)

		_add_cyl(rotor, "RotorSpindle", Vector3(0.0, 0.0, 0.0), 0.055, 0.055, 0.26, _mat_steel_dark, 8)
		_add_box(rotor, "ReflectorDish", Vector3(0.0, 0.02, -0.04), Vector3(0.18, 0.20, 0.06), _mat_chrome)
		_add_box(rotor, "BeaconLensFront", Vector3(0.0, 0.02, 0.09), Vector3(0.16, 0.22, 0.10), _mat_patrol_beacon)
		_add_box(rotor, "BeaconLensSide", Vector3(0.0, 0.02, -0.10), Vector3(0.12, 0.16, 0.06), _mat_patrol_beacon)
		_pylon_rotors.append(rotor)


func _update_corner_pylons(dt: float) -> void:
	_pylon_guard_deploy = _active_blend
	_pylon_rotor_speed = lerpf(PYLON_IDLE_SPEED, PYLON_ACTIVE_SPEED, _active_blend)

	var guard_y: float = lerpf(PYLON_GUARD_STOWED_Y, PYLON_GUARD_DEPLOYED_Y, _pylon_guard_deploy)
	for i in range(_pylon_guards.size()):
		var guard: Node3D = _pylon_guards[i]
		if guard != null:
			guard.position.y = guard_y

	for i in range(_pylon_rotors.size()):
		var next_angle: float = fmod(_pylon_rotor_angles[i] + _pylon_rotor_speed * dt, TAU)
		_pylon_rotor_angles[i] = next_angle
		var rotor: Node3D = _pylon_rotors[i]
		if rotor != null:
			rotor.rotation.y = next_angle

	if _mat_patrol_beacon != null:
		var idle_e: float = 0.65 + 0.15 * sin(_sim_time * 3.0)
		var active_e: float = 3.25 + 0.85 * sin(_sim_time * 12.0)
		_mat_patrol_beacon.emission_energy_multiplier = lerpf(idle_e, active_e, _active_blend)


# ==============================================================================
# Subsystem 3: Large Overhead Traveling Crane & Ceiling Welding Arm
# ==============================================================================
func _build_overhead_crane_and_ceiling_arm() -> void:
	var crane_root := Node3D.new()
	crane_root.name = "OverheadCraneRig"
	add_child(crane_root)

	_crane_trolley = Node3D.new()
	_crane_trolley.name = "OverheadTrolley"
	_crane_trolley.position = Vector3(0.0, 6.72, 0.0)
	crane_root.add_child(_crane_trolley)

	# Heavy bridge trolley carriage gripping the underside of RepairGantryBeam (Y=7.2)
	_add_box(_crane_trolley, "TrolleyChassis", Vector3(0.0, 0.0, 0.0), Vector3(1.68, 0.36, 1.02), _mat_steel_dark)
	_add_box(_crane_trolley, "TrolleyHazardFront", Vector3(0.0, -0.02, 0.52), Vector3(1.62, 0.18, 0.06), _mat_hazard)
	_add_box(_crane_trolley, "TrolleyHazardRear", Vector3(0.0, -0.02, -0.52), Vector3(1.62, 0.18, 0.06), _mat_hazard)
	_add_box(_crane_trolley, "DriveMotorBox", Vector3(-0.56, 0.24, 0.36), Vector3(0.54, 0.34, 0.36), _mat_rust)

	# 4 crane roller bogies straddling the overhead beam
	var wheel_xs: PackedFloat32Array = PackedFloat32Array([-0.62, 0.62])
	var wheel_zs: PackedFloat32Array = PackedFloat32Array([-0.42, 0.42])
	for wx in wheel_xs:
		for wz in wheel_zs:
			_add_cyl(
				_crane_trolley,
				"BogieWheel_%d_%d" % [int(signf(wx)), int(signf(wz))],
				Vector3(wx, 0.26, wz),
				0.14,
				0.14,
				0.12,
				_mat_steel,
				10,
				Vector3(90.0, 0.0, 0.0)
			)

	# Electric cable winch drum
	_winch_drum = _add_cyl(
		_crane_trolley,
		"WinchDrum",
		Vector3(0.48, -0.04, 0.0),
		0.18,
		0.18,
		0.56,
		_mat_steel,
		12,
		Vector3(90.0, 0.0, 0.0)
	)

	# Telescoping hoist cable & swinging grapple hook
	var hoist_root := Node3D.new()
	hoist_root.name = "HoistAssembly"
	hoist_root.position = Vector3(0.48, -0.22, 0.0)
	_crane_trolley.add_child(hoist_root)

	_hoist_cable = _add_cyl(hoist_root, "HoistCable", Vector3(0.0, -0.5 * HOIST_STOWED_LEN, 0.0), 0.028, 0.028, 1.0, _mat_chrome, 8)
	_hoist_cable.scale = Vector3(1.0, HOIST_STOWED_LEN, 1.0)

	_hoist_hook_pivot = Node3D.new()
	_hoist_hook_pivot.name = "HoistHookPivot"
	_hoist_hook_pivot.position = Vector3(0.0, -HOIST_STOWED_LEN, 0.0)
	hoist_root.add_child(_hoist_hook_pivot)

	_add_box(_hoist_hook_pivot, "PulleyBlock", Vector3(0.0, -0.14, 0.0), Vector3(0.32, 0.28, 0.24), _mat_hazard)
	_add_cyl(_hoist_hook_pivot, "HookShank", Vector3(0.0, -0.34, 0.0), 0.045, 0.045, 0.18, _mat_chrome, 8)
	_add_box(_hoist_hook_pivot, "HookJawL", Vector3(-0.14, -0.48, 0.0), Vector3(0.09, 0.24, 0.12), _mat_steel_dark, Vector3(0.0, 0.0, -24.0))
	_add_box(_hoist_hook_pivot, "HookJawR", Vector3(0.14, -0.48, 0.0), Vector3(0.09, 0.24, 0.12), _mat_steel_dark, Vector3(0.0, 0.0, 24.0))
	_add_box(_hoist_hook_pivot, "HookCross", Vector3(0.0, -0.58, 0.0), Vector3(0.28, 0.08, 0.12), _mat_steel_dark)

	# Ceiling 2-joint IK welding arm is created after side arms so indices are: 0=West, 1=East, 2=Ceiling


func _update_overhead_crane(dt: float) -> void:
	var prev_x: float = _crane_x
	if _is_active and not _active_mechs.is_empty():
		var track_mech: Node = _arms[2].assigned_mech if (_arms.size() > 2 and _arms[2].assigned_mech != null) else _active_mechs[0]
		var mech_local: Vector3 = _mech_to_rig_local(track_mech)
		var target_x: float = clampf(mech_local.x, CRANE_MIN_X, CRANE_MAX_X)
		var track_alpha: float = 1.0 - exp(-dt * 2.8) if dt > 0.0 else 0.0
		_crane_x = lerpf(_crane_x, target_x, track_alpha)
	else:
		_crane_patrol_phase += dt * CRANE_PATROL_SPEED
		var patrol_x: float = sin(_crane_patrol_phase) * CRANE_PATROL_AMPLITUDE
		var patrol_alpha: float = 1.0 - exp(-dt * 2.2) if dt > 0.0 else 0.0
		_crane_x = lerpf(_crane_x, patrol_x, patrol_alpha)

	if dt > 0.0001:
		_crane_vel_x = (_crane_x - prev_x) / dt
	else:
		_crane_vel_x = 0.0

	if _crane_trolley != null:
		_crane_trolley.position.x = _crane_x

	# Telescoping hoist extension & winch drum rotation
	var prev_ext: float = _hoist_extension
	var active_target_ext: float = HOIST_ACTIVE_BASE_LEN + 0.24 * sin(_sim_time * 1.45)
	var target_ext: float = lerpf(HOIST_STOWED_LEN, active_target_ext, _active_blend)
	var ext_alpha: float = 1.0 - exp(-dt * 3.0) if dt > 0.0 else 1.0
	_hoist_extension = lerpf(_hoist_extension, target_ext, ext_alpha)

	if _hoist_cable != null:
		_hoist_cable.scale = Vector3(1.0, _hoist_extension, 1.0)
		_hoist_cable.position.y = -0.5 * _hoist_extension
	if _hoist_hook_pivot != null:
		_hoist_hook_pivot.position.y = -_hoist_extension
		_hoist_sway_phase += dt * (1.8 + 1.4 * _active_blend)
		var vel_sway: float = clampf(-_crane_vel_x * 0.08, -0.24, 0.24)
		var idle_sway: float = sin(_hoist_sway_phase) * (0.04 + 0.05 * _active_blend)
		_hoist_hook_pivot.rotation.z = vel_sway + idle_sway
		_hoist_hook_pivot.rotation.x = cos(_hoist_sway_phase * 0.78) * (0.025 + 0.03 * _active_blend)
	if _winch_drum != null:
		var delta_ext: float = _hoist_extension - prev_ext
		if absf(delta_ext) > 0.000001:
			_winch_drum.rotate_object_local(Vector3.UP, delta_ext * 5.2)


# ==============================================================================
# Subsystem 4: Heavy Side Maintenance Robot Arms x2 + Ceiling IK Welding Arm
# ==============================================================================
func _build_side_welding_arms() -> void:
	_arms.clear()

	# Index 0: West gantry post side arm (flush against RepairGantryPostW inner face x=-5.375)
	var west_arm: WeldingArmUnit = _create_welding_arm(
		self,
		"SideArmWest",
		ArmMount.SIDE_WEST,
		Vector3(-5.38, 3.45, 0.0),
		Vector3(0.0, 0.0, -90.0),
		2.95,
		3.05,
		Vector3(-0.22, 0.92, -0.32).normalized(),
		Vector3(0.0, 0.92, -0.45),
		PackedVector3Array([
			Vector3(-0.82, 0.52, 0.28),
			Vector3(-0.74, -0.22, -0.30),
			Vector3(-0.88, 0.14, 0.04),
		]),
		0.72,
		0.28,
		2.05,
		0.45,
		28,
		12,
		101
	)
	_arms.append(west_arm)

	# Index 1: East gantry post side arm (flush against RepairGantryPostE inner face x=+5.375)
	var east_arm: WeldingArmUnit = _create_welding_arm(
		self,
		"SideArmEast",
		ArmMount.SIDE_EAST,
		Vector3(5.38, 3.45, 0.0),
		Vector3(0.0, 0.0, 90.0),
		2.95,
		3.05,
		Vector3(0.22, 0.92, -0.32).normalized(),
		Vector3(0.0, 0.92, -0.45),
		PackedVector3Array([
			Vector3(0.82, 0.48, -0.26),
			Vector3(0.74, -0.28, 0.30),
			Vector3(0.88, 0.12, -0.05),
		]),
		0.92,
		0.30,
		2.15,
		0.50,
		28,
		12,
		202
	)
	_arms.append(east_arm)

	# Index 2: Ceiling gantry crane welding arm (mounted under OverheadTrolley)
	var ceiling_arm: WeldingArmUnit = _create_welding_arm(
		_crane_trolley,
		"CeilingWeldingArm",
		ArmMount.CEILING,
		Vector3(-0.36, -0.18, 0.0),
		Vector3(180.0, 0.0, 0.0),
		2.25,
		2.35,
		Vector3(0.0, 0.35, -0.94).normalized(),
		Vector3(0.0, 0.85, -0.42),
		PackedVector3Array([
			Vector3(0.0, 1.10, 0.18),
			Vector3(-0.48, 0.92, -0.22),
			Vector3(0.48, 0.92, -0.18),
		]),
		1.02,
		0.32,
		1.95,
		0.55,
		24,
		10,
		303
	)
	_arms.append(ceiling_arm)

	for arm in _arms:
		arm.current_effector_bp = arm.stowed_bp
		arm.move_start_bp = arm.stowed_bp
		_solve_arm_ik(arm, arm.current_effector_bp)
		_apply_arm_vfx_and_audio(arm, false)


func _create_welding_arm(
	parent_node: Node3D,
	arm_id: String,
	mount_type: int,
	mount_pos: Vector3,
	base_rot_deg: Vector3,
	l1: float,
	l2: float,
	pole_dir: Vector3,
	stowed_bp: Vector3,
	offsets: PackedVector3Array,
	move_dur: float,
	approach_dur: float,
	weld_dur: float,
	cooldown_dur: float,
	spark_amount: int,
	smoke_amount: int,
	rng_seed: int
) -> WeldingArmUnit:
	var unit := WeldingArmUnit.new()
	unit.arm_id = arm_id
	unit.mount_type = mount_type
	unit.upper_arm_length = l1
	unit.forearm_length = l2
	unit.pole_rig_dir = pole_dir
	unit.stowed_bp = stowed_bp
	unit.weld_offsets = offsets
	unit.move_duration = move_dur
	unit.approach_duration = approach_dur
	unit.weld_duration = weld_dur
	unit.cooldown_duration = cooldown_dur
	unit.rng.seed = rng_seed

	var arm_root := Node3D.new()
	arm_root.name = arm_id
	arm_root.position = mount_pos
	parent_node.add_child(arm_root)
	unit.arm_root = arm_root

	var base_pivot := Node3D.new()
	base_pivot.name = "BasePivot"
	base_pivot.rotation_degrees = base_rot_deg
	arm_root.add_child(base_pivot)
	unit.base_pivot = base_pivot

	_add_box(base_pivot, "MountBase", Vector3(0.0, 0.08, 0.0), Vector3(0.76, 0.16, 0.76), _mat_steel_dark)
	_add_cyl(base_pivot, "MountCollar", Vector3(0.0, 0.18, 0.0), 0.28, 0.32, 0.14, _mat_hazard, 12)

	var yaw_turret := Node3D.new()
	yaw_turret.name = "YawTurret"
	yaw_turret.position = Vector3(0.0, unit.turret_offset_y, 0.0)
	base_pivot.add_child(yaw_turret)
	unit.yaw_turret = yaw_turret

	_add_box(yaw_turret, "TurretHousing", Vector3(0.0, 0.16, 0.0), Vector3(0.42, 0.32, 0.46), _mat_hazard)
	_add_box(yaw_turret, "TurretCounterweight", Vector3(0.0, 0.17, -0.32), Vector3(0.34, 0.26, 0.30), _mat_steel_dark)

	var shoulder_joint := Node3D.new()
	shoulder_joint.name = "ShoulderJoint"
	shoulder_joint.position = Vector3(0.0, unit.shoulder_offset_y - unit.turret_offset_y, 0.0)
	yaw_turret.add_child(shoulder_joint)
	unit.shoulder_joint = shoulder_joint

	_add_cyl(shoulder_joint, "ShoulderDrum", Vector3(0.0, 0.0, 0.0), 0.19, 0.19, 0.44, _mat_steel_dark, 10, Vector3(0.0, 0.0, 90.0))
	_add_box(shoulder_joint, "UpperArmBoom", Vector3(0.0, l1 * 0.5, 0.0), Vector3(0.20, l1 - 0.10, 0.22), _mat_steel)
	_add_box(shoulder_joint, "UpperArmHazardBand", Vector3(0.0, l1 * 0.78, 0.0), Vector3(0.23, 0.30, 0.25), _mat_hazard)
	_add_cyl(shoulder_joint, "UpperArmPiston", Vector3(0.0, l1 * 0.42, -0.16), 0.036, 0.036, l1 * 0.65, _mat_chrome, 8)

	var elbow_joint := Node3D.new()
	elbow_joint.name = "ElbowJoint"
	elbow_joint.position = Vector3(0.0, l1, 0.0)
	shoulder_joint.add_child(elbow_joint)
	unit.elbow_joint = elbow_joint

	var wrist_y: float = maxf(0.4, l2 - 0.58)
	_add_cyl(elbow_joint, "ElbowDrum", Vector3(0.0, 0.0, 0.0), 0.15, 0.15, 0.38, _mat_steel_dark, 10, Vector3(0.0, 0.0, 90.0))
	_add_box(elbow_joint, "ForearmBoom", Vector3(0.0, wrist_y * 0.5, 0.0), Vector3(0.14, wrist_y - 0.08, 0.16), _mat_hazard)
	_add_cyl(elbow_joint, "ForearmConduit", Vector3(0.0, wrist_y * 0.5, 0.11), 0.028, 0.028, wrist_y * 0.85, _mat_steel_dark, 8)
	_add_cyl(elbow_joint, "ForearmPiston", Vector3(0.0, wrist_y * 0.44, -0.11), 0.026, 0.026, wrist_y * 0.60, _mat_chrome, 8)

	var wrist_joint := Node3D.new()
	wrist_joint.name = "WristJoint"
	wrist_joint.position = Vector3(0.0, wrist_y, 0.0)
	elbow_joint.add_child(wrist_joint)
	unit.wrist_joint = wrist_joint

	_add_box(wrist_joint, "WristHousing", Vector3(0.0, 0.11, 0.0), Vector3(0.16, 0.22, 0.18), _mat_steel_dark)
	_add_cyl(wrist_joint, "TorchBody", Vector3(0.0, 0.31, 0.0), 0.05, 0.07, 0.24, _mat_steel_dark, 8)
	_add_cyl(wrist_joint, "TorchNozzle", Vector3(0.0, 0.49, 0.0), 0.018, 0.042, 0.16, _mat_copper, 8)

	var nozzle_tip := Marker3D.new()
	nozzle_tip.name = "NozzleTip"
	nozzle_tip.position = Vector3(0.0, 0.58, 0.0)
	wrist_joint.add_child(nozzle_tip)
	unit.nozzle_tip = nozzle_tip

	# Spark particles (24..32)
	var sparks := CPUParticles3D.new()
	sparks.name = "SparkParticles"
	sparks.emitting = false
	sparks.amount = spark_amount
	sparks.lifetime = 0.58
	sparks.lifetime_randomness = 0.45
	sparks.local_coords = false
	var spark_mesh := BoxMesh.new()
	spark_mesh.size = Vector3(0.022, 0.16, 0.022)
	spark_mesh.material = _mat_spark
	sparks.mesh = spark_mesh
	sparks.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	sparks.emission_sphere_radius = 0.03
	sparks.particle_flag_align_y = true
	sparks.direction = Vector3(0.0, 0.45, 0.85)
	sparks.spread = 78.0
	sparks.gravity = Vector3(0.0, -12.0, 0.0)
	sparks.initial_velocity_min = 3.0
	sparks.initial_velocity_max = 7.8
	sparks.damping_min = 0.6
	sparks.damping_max = 1.5
	sparks.scale_amount_min = 0.6
	sparks.scale_amount_max = 1.3
	var spark_grad := Gradient.new()
	spark_grad.offsets = PackedFloat32Array([0.0, 0.22, 0.65, 1.0])
	spark_grad.colors = PackedColorArray([
		Color(1.0, 0.98, 0.86, 1.0),
		Color(1.0, 0.68, 0.18, 1.0),
		Color(0.95, 0.28, 0.04, 0.85),
		Color(0.2, 0.03, 0.0, 0.0),
	])
	sparks.color_ramp = spark_grad
	nozzle_tip.add_child(sparks)
	unit.spark_particles = sparks
	_all_particles.append(sparks)

	# White weld smoke particles (10..14)
	var smoke := CPUParticles3D.new()
	smoke.name = "SmokeParticles"
	smoke.emitting = false
	smoke.amount = smoke_amount
	smoke.lifetime = 1.45
	smoke.lifetime_randomness = 0.30
	smoke.local_coords = false
	var smoke_mesh := SphereMesh.new()
	smoke_mesh.radius = 0.08
	smoke_mesh.height = 0.16
	smoke_mesh.radial_segments = 8
	smoke_mesh.rings = 4
	smoke_mesh.material = _mat_smoke
	smoke.mesh = smoke_mesh
	smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	smoke.emission_sphere_radius = 0.04
	smoke.direction = Vector3(0.0, 1.0, 0.0)
	smoke.spread = 28.0
	smoke.gravity = Vector3(0.0, 0.55, 0.0)
	smoke.initial_velocity_min = 0.22
	smoke.initial_velocity_max = 0.62
	smoke.damping_min = 0.3
	smoke.damping_max = 0.6
	smoke.scale_amount_min = 0.55
	smoke.scale_amount_max = 1.55
	var smoke_grad := Gradient.new()
	smoke_grad.offsets = PackedFloat32Array([0.0, 0.22, 0.72, 1.0])
	smoke_grad.colors = PackedColorArray([
		Color(0.90, 0.94, 0.98, 0.0),
		Color(0.84, 0.88, 0.92, 0.34),
		Color(0.72, 0.75, 0.78, 0.16),
		Color(0.60, 0.62, 0.65, 0.0),
	])
	smoke.color_ramp = smoke_grad
	nozzle_tip.add_child(smoke)
	unit.smoke_particles = smoke
	_all_particles.append(smoke)

	# Blue-white flickering arc light (no shadows, 0 energy when idle)
	var arc_light := OmniLight3D.new()
	arc_light.name = "ArcLight"
	arc_light.light_color = Color(0.65, 0.86, 1.0, 1.0)
	arc_light.light_energy = 0.0
	arc_light.omni_range = 7.5
	arc_light.omni_attenuation = 1.4
	arc_light.shadow_enabled = false
	nozzle_tip.add_child(arc_light)
	unit.arc_light = arc_light
	_all_arc_lights.append(arc_light)

	# Glowing arc core mesh
	var arc_core := MeshInstance3D.new()
	arc_core.name = "ArcCoreMesh"
	var core_sphere := SphereMesh.new()
	core_sphere.radius = 0.055
	core_sphere.height = 0.11
	core_sphere.radial_segments = 8
	core_sphere.rings = 6
	core_sphere.material = _mat_arc_core
	arc_core.mesh = core_sphere
	arc_core.visible = false
	nozzle_tip.add_child(arc_core)
	unit.arc_core_mesh = arc_core

	# 3D positional welding audio (disabled in headless mode)
	var arc_audio := AudioStreamPlayer3D.new()
	arc_audio.name = "ArcAudioPlayer"
	arc_audio.bus = &"SFX" if AudioServer.get_bus_index("SFX") >= 0 else &"Master"
	arc_audio.volume_db = -14.0
	arc_audio.unit_size = 6.0
	arc_audio.max_distance = 22.0
	if enable_audio and not _is_headless:
		arc_audio.stream = ProceduralSfxFactoryScript.create_welding_arc()
	nozzle_tip.add_child(arc_audio)
	unit.arc_audio = arc_audio
	_all_audio_players.append(arc_audio)

	return unit


func _update_welding_arms(dt: float) -> void:
	for arm in _arms:
		_step_single_arm(arm, dt)


func _step_single_arm(arm: WeldingArmUnit, dt: float) -> void:
	arm.flicker_time += dt

	if not _is_active or arm.assigned_mech == null or not is_instance_valid(arm.assigned_mech):
		arm.state = ArmState.STOWED
		arm.state_timer = 0.0
		var stow_alpha: float = 1.0 - exp(-dt * 4.5) if dt > 0.0 else 1.0
		arm.current_effector_bp = arm.current_effector_bp.lerp(arm.stowed_bp, stow_alpha)
		_solve_arm_ik(arm, arm.current_effector_bp)
		_apply_arm_vfx_and_audio(arm, false)
		return

	if arm.state == ArmState.STOWED:
		arm.state = ArmState.MOVING
		arm.state_timer = 0.0
		arm.move_start_bp = arm.current_effector_bp

	arm.state_timer += dt

	var bp_in_rig: Transform3D = _get_transform_in_rig(arm.base_pivot)
	var mech_rig_local: Vector3 = _mech_to_rig_local(arm.assigned_mech)
	var offset: Vector3 = Vector3.ZERO
	if not arm.weld_offsets.is_empty():
		offset = arm.weld_offsets[arm.point_index % arm.weld_offsets.size()]
	var target_rig_local: Vector3 = mech_rig_local + offset
	var active_target_bp: Vector3 = bp_in_rig.affine_inverse() * target_rig_local
	var standoff_bp: Vector3 = _compute_standoff_bp(arm, active_target_bp)

	match arm.state:
		ArmState.MOVING:
			var dur: float = maxf(arm.move_duration, 0.05)
			var t: float = clampf(arm.state_timer / dur, 0.0, 1.0)
			arm.current_effector_bp = arm.move_start_bp.lerp(standoff_bp, _ease_in_out_cubic(t))
			if arm.state_timer >= dur:
				arm.state = ArmState.APPROACHING
				arm.state_timer = 0.0
				arm.move_start_bp = arm.current_effector_bp
		ArmState.APPROACHING:
			var dur: float = maxf(arm.approach_duration, 0.05)
			var t: float = clampf(arm.state_timer / dur, 0.0, 1.0)
			arm.current_effector_bp = arm.move_start_bp.lerp(active_target_bp, _ease_in_out_cubic(t))
			if arm.state_timer >= dur:
				arm.state = ArmState.WELDING
				arm.state_timer = 0.0
		ArmState.WELDING:
			var dur: float = maxf(arm.weld_duration, 0.05)
			arm.current_effector_bp = active_target_bp + _compute_weld_jitter(arm.flicker_time, arm.weld_jitter_amplitude)
			if arm.state_timer >= dur:
				arm.state = ArmState.COOLDOWN
				arm.state_timer = 0.0
				arm.move_start_bp = arm.current_effector_bp
		ArmState.COOLDOWN:
			var dur: float = maxf(arm.cooldown_duration, 0.05)
			var t: float = clampf(arm.state_timer / dur, 0.0, 1.0)
			arm.current_effector_bp = arm.move_start_bp.lerp(standoff_bp, _ease_in_out_cubic(t))
			if arm.state_timer >= dur:
				arm.point_index = (arm.point_index + 1) % maxi(arm.weld_offsets.size(), 1)
				arm.state = ArmState.MOVING
				arm.state_timer = 0.0
				arm.move_start_bp = arm.current_effector_bp

	_solve_arm_ik(arm, arm.current_effector_bp)
	_apply_arm_vfx_and_audio(arm, arm.state == ArmState.WELDING)


func _compute_standoff_bp(arm: WeldingArmUnit, target_bp: Vector3) -> Vector3:
	var shoulder_bp := Vector3(0.0, arm.shoulder_offset_y, 0.0)
	var to_shoulder: Vector3 = shoulder_bp - target_bp
	if to_shoulder.length_squared() < 0.0001:
		return target_bp + Vector3(0.0, arm.approach_standoff, 0.0)
	return target_bp + to_shoulder.normalized() * arm.approach_standoff


func _solve_arm_ik(arm: WeldingArmUnit, target_bp: Vector3) -> void:
	if arm.base_pivot == null or arm.yaw_turret == null or arm.shoulder_joint == null or arm.elbow_joint == null:
		return

	var shoulder_bp := Vector3(0.0, arm.shoulder_offset_y, 0.0)
	var to_target: Vector3 = target_bp - shoulder_bp
	var raw_dist: float = to_target.length()
	var dir: Vector3 = to_target / raw_dist if raw_dist > 0.0001 else Vector3.UP

	var l1: float = arm.upper_arm_length
	var l2: float = arm.forearm_length
	var min_reach: float = absf(l1 - l2) + 0.12
	var max_reach: float = (l1 + l2) - 0.04
	var dist: float = clampf(raw_dist, min_reach, max_reach)
	var clamped_target_bp: Vector3 = shoulder_bp + dir * dist

	var bp_in_rig: Transform3D = _get_transform_in_rig(arm.base_pivot)
	var pole_bp: Vector3 = (bp_in_rig.basis.inverse() * arm.pole_rig_dir).normalized()
	var bend_proj: Vector3 = pole_bp - dir * pole_bp.dot(dir)
	if bend_proj.length_squared() < 0.0001:
		var fallback := Vector3(0.0, 0.0, -1.0)
		bend_proj = fallback - dir * fallback.dot(dir)
		if bend_proj.length_squared() < 0.0001:
			bend_proj = Vector3.RIGHT - dir * Vector3.RIGHT.dot(dir)
	var bend_dir: Vector3 = bend_proj.normalized()

	var cos_alpha: float = clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var sin_alpha: float = sqrt(maxf(0.0, 1.0 - cos_alpha * cos_alpha))
	var elbow_bp: Vector3 = shoulder_bp + dir * (l1 * cos_alpha) + bend_dir * (l1 * sin_alpha)

	var horiz: float = Vector2(elbow_bp.x, elbow_bp.z).length()
	if horiz > 0.002:
		arm.last_yaw = atan2(elbow_bp.x, elbow_bp.z)
	arm.yaw_turret.rotation = Vector3(0.0, arm.last_yaw, 0.0)

	var upper_dir: Vector3 = (elbow_bp - shoulder_bp).normalized()
	var forearm_vec: Vector3 = clamped_target_bp - elbow_bp
	var forearm_dir: Vector3 = forearm_vec.normalized() if forearm_vec.length_squared() > 0.000001 else upper_dir

	var hinge_x: Vector3 = upper_dir.cross(forearm_dir)
	if hinge_x.length_squared() < 0.000001:
		hinge_x = upper_dir.cross(bend_dir)
		if hinge_x.length_squared() < 0.000001:
			hinge_x = Vector3.RIGHT
	hinge_x = hinge_x.normalized()
	var plane_z: Vector3 = hinge_x.cross(upper_dir).normalized()

	var shoulder_basis_bp: Basis = Basis(hinge_x, upper_dir, plane_z).orthonormalized()
	var local_shoulder_basis: Basis = (arm.yaw_turret.basis.inverse() * shoulder_basis_bp).orthonormalized()
	arm.shoulder_joint.transform = Transform3D(local_shoulder_basis, Vector3(0.0, arm.shoulder_offset_y - arm.turret_offset_y, 0.0))

	var elbow_bend: float = acos(clampf(upper_dir.dot(forearm_dir), -1.0, 1.0))
	arm.elbow_joint.rotation = Vector3(elbow_bend, 0.0, 0.0)


func _apply_arm_vfx_and_audio(arm: WeldingArmUnit, welding: bool) -> void:
	if arm.spark_particles != null and is_instance_valid(arm.spark_particles):
		arm.spark_particles.emitting = welding
	if arm.smoke_particles != null and is_instance_valid(arm.smoke_particles):
		arm.smoke_particles.emitting = welding
	if arm.arc_core_mesh != null and is_instance_valid(arm.arc_core_mesh):
		arm.arc_core_mesh.visible = welding
		if welding:
			var pulse: float = 0.85 + 0.45 * absf(sin(arm.flicker_time * 47.0))
			arm.arc_core_mesh.scale = Vector3.ONE * pulse
	if arm.arc_light != null and is_instance_valid(arm.arc_light):
		if welding:
			var wave: float = 0.5 + 0.5 * sin(arm.flicker_time * 62.0) * cos(arm.flicker_time * 37.0)
			var spike: float = arm.rng.randf_range(0.75, 1.35)
			var dropout: float = 0.35 if arm.rng.randf() < 0.08 else 1.0
			arm.arc_light.light_energy = (2.6 + 3.2 * wave) * spike * dropout
		else:
			arm.arc_light.light_energy = 0.0
	if arm.arc_audio != null and is_instance_valid(arm.arc_audio):
		if welding and enable_audio and not _is_headless:
			if arm.arc_audio.stream == null:
				arm.arc_audio.stream = ProceduralSfxFactoryScript.create_welding_arc()
			if not arm.arc_audio.playing and arm.arc_audio.stream != null:
				arm.arc_audio.play()
		else:
			if arm.arc_audio.playing:
				arm.arc_audio.stop()


func _compute_weld_jitter(t: float, amp: float) -> Vector3:
	var jx: float = sin(t * 23.0) * 0.65 + sin(t * 53.0) * 0.35
	var jy: float = cos(t * 19.0) * 0.55 + sin(t * 41.0) * 0.45
	var jz: float = sin(t * 31.0 + 1.2) * 0.50
	return Vector3(jx, jy, jz) * amp


# ==============================================================================
# Subsystem 5: Automated Ammo Supply Unit (West AmmoSupplyRack @ (-6.2, 0, -3.4))
# ==============================================================================
func _build_ammo_supply_unit() -> void:
	var unit_root := Node3D.new()
	unit_root.name = "AmmoSupplyUnit"
	unit_root.position = Vector3(-6.2, 0.0, -3.4)
	add_child(unit_root)

	# Heavy cradle frame rising over existing AmmoSupplyRack
	_add_box(unit_root, "DrumFramePostL", Vector3(-0.95, 1.35, -0.52), Vector3(0.18, 2.55, 0.18), _mat_steel_dark)
	_add_box(unit_root, "DrumFramePostR", Vector3(0.95, 1.35, -0.52), Vector3(0.18, 2.55, 0.18), _mat_steel_dark)
	_add_box(unit_root, "DrumFrameCross", Vector3(0.0, 2.58, -0.52), Vector3(2.10, 0.18, 0.22), _mat_steel)

	# Center axle hanger & front/rear pillow-block bearing cradles anchored to AmmoSupplyRack top (y=1.295)
	_add_box(unit_root, "DrumRearHanger", Vector3(0.0, 2.24, -0.58), Vector3(0.26, 0.72, 0.20), _mat_steel_dark)
	_add_box(unit_root, "DrumBearingRear", Vector3(0.0, 1.92, -0.59), Vector3(0.34, 0.34, 0.16), _mat_steel)
	_add_box(unit_root, "DrumBearingFront", Vector3(0.0, 1.92, 0.59), Vector3(0.34, 0.34, 0.16), _mat_steel)
	_add_box(unit_root, "DrumCradleRear", Vector3(0.0, 1.56, -0.59), Vector3(0.28, 0.64, 0.14), _mat_steel_dark)
	_add_box(unit_root, "DrumCradleFront", Vector3(0.0, 1.56, 0.59), Vector3(0.28, 0.64, 0.14), _mat_steel_dark)
	_add_box(unit_root, "DrumCradleFootRear", Vector3(0.0, 1.28, -0.52), Vector3(0.46, 0.12, 0.28), _mat_steel_dark)
	_add_box(unit_root, "DrumCradleFootFront", Vector3(0.0, 1.28, 0.52), Vector3(0.46, 0.12, 0.28), _mat_steel_dark)

	# 6-chamber rotating ammo drum mounted above the rack
	_ammo_drum_rotor = Node3D.new()
	_ammo_drum_rotor.name = "AmmoDrumRotor"
	_ammo_drum_rotor.position = Vector3(0.0, 1.92, 0.0)
	unit_root.add_child(_ammo_drum_rotor)

	_add_cyl(_ammo_drum_rotor, "DrumAxle", Vector3(0.0, 0.0, 0.0), 0.12, 0.12, 1.36, _mat_steel_dark, 10, Vector3(90.0, 0.0, 0.0))
	_add_cyl(_ammo_drum_rotor, "DrumFlangeF", Vector3(0.0, 0.0, 0.48), 0.54, 0.54, 0.08, _mat_hazard, 12, Vector3(90.0, 0.0, 0.0))
	_add_cyl(_ammo_drum_rotor, "DrumFlangeR", Vector3(0.0, 0.0, -0.48), 0.54, 0.54, 0.08, _mat_steel_dark, 12, Vector3(90.0, 0.0, 0.0))
	for c in range(6):
		var ca: float = float(c) * AMMO_DRUM_STEP_ANGLE
		var cx: float = cos(ca) * 0.34
		var cy: float = sin(ca) * 0.34
		_add_cyl(
			_ammo_drum_rotor,
			"ShellCanister_%d" % c,
			Vector3(cx, cy, 0.0),
			0.12,
			0.12,
			0.88,
			_mat_olive_crate if (c % 2 == 0) else _mat_rust,
			8,
			Vector3(90.0, 0.0, 0.0)
		)

	# Vertical elevating ammo lift tower on pad-facing east side
	_add_box(unit_root, "LiftRailA", Vector3(1.68, 1.40, -0.48), Vector3(0.14, 2.80, 0.14), _mat_steel_dark)
	_add_box(unit_root, "LiftRailB", Vector3(1.68, 1.40, 0.48), Vector3(0.14, 2.80, 0.14), _mat_steel_dark)
	_add_box(unit_root, "LiftTopCap", Vector3(1.68, 2.82, 0.0), Vector3(0.32, 0.14, 1.16), _mat_hazard)

	_ammo_lift_rod = _add_cyl(unit_root, "LiftHydraulicRod", Vector3(1.68, 0.12, 0.0), 0.055, 0.055, 1.0, _mat_chrome, 8)
	_ammo_lift_rod.scale = Vector3(1.0, AMMO_LIFT_BASE_Y, 1.0)

	_ammo_lift_platform = Node3D.new()
	_ammo_lift_platform.name = "AmmoLiftPlatform"
	_ammo_lift_platform.position = Vector3(1.68, AMMO_LIFT_BASE_Y, 0.0)
	unit_root.add_child(_ammo_lift_platform)

	_add_box(_ammo_lift_platform, "PalletDeck", Vector3(0.0, 0.0, 0.0), Vector3(0.96, 0.12, 0.98), _mat_steel)
	_add_box(_ammo_lift_platform, "PalletHazardTrim", Vector3(0.49, 0.0, 0.0), Vector3(0.06, 0.14, 0.96), _mat_hazard)
	_add_box(_ammo_lift_platform, "AmmoCrateA", Vector3(-0.08, 0.24, -0.20), Vector3(0.68, 0.36, 0.40), _mat_olive_crate)
	_add_box(_ammo_lift_platform, "AmmoCrateB", Vector3(0.06, 0.24, 0.22), Vector3(0.64, 0.36, 0.38), _mat_rust)

	# Reciprocating horizontal shuttle loader, support legs to floor pad, lift brace & chase feed LEDs
	_add_box(unit_root, "ShuttleRail", Vector3(1.58, 1.30, 0.92), Vector3(2.15, 0.14, 0.32), _mat_steel_dark)
	_add_box(unit_root, "ShuttleLegW", Vector3(0.72, 0.69, 0.92), Vector3(0.18, 1.22, 0.24), _mat_steel_dark)
	_add_box(unit_root, "ShuttleLegFootW", Vector3(0.72, 0.14, 0.92), Vector3(0.34, 0.12, 0.36), _mat_steel)
	_add_box(unit_root, "ShuttleLegE", Vector3(1.92, 0.69, 0.92), Vector3(0.18, 1.22, 0.24), _mat_steel_dark)
	_add_box(unit_root, "ShuttleLegFootE", Vector3(1.92, 0.14, 0.92), Vector3(0.34, 0.12, 0.36), _mat_steel)
	_add_box(unit_root, "ShuttleLiftBrace", Vector3(1.68, 1.30, 0.70), Vector3(0.18, 0.14, 0.48), _mat_steel)
	for i in range(4):
		var led_x: float = 0.78 + float(i) * 0.52
		_add_box(unit_root, "AmmoLed_%d" % i, Vector3(led_x, 1.39, 1.07), Vector3(0.28, 0.08, 0.06), _mat_ammo_leds[i])

	_ammo_shuttle_loader = Node3D.new()
	_ammo_shuttle_loader.name = "AmmoShuttleLoader"
	_ammo_shuttle_loader.position = Vector3(AMMO_SHUTTLE_BASE_X, 1.46, 0.92)
	unit_root.add_child(_ammo_shuttle_loader)

	_add_box(_ammo_shuttle_loader, "ShuttleBody", Vector3(0.0, 0.0, 0.0), Vector3(0.58, 0.24, 0.44), _mat_steel)
	_add_box(_ammo_shuttle_loader, "ShuttleBumper", Vector3(0.32, 0.0, 0.0), Vector3(0.08, 0.22, 0.42), _mat_hazard)
	_add_cyl(_ammo_shuttle_loader, "ShuttleRamL", Vector3(-0.36, 0.0, -0.12), 0.032, 0.032, 0.65, _mat_chrome, 8, Vector3(0.0, 0.0, 90.0))
	_add_cyl(_ammo_shuttle_loader, "ShuttleRamR", Vector3(-0.36, 0.0, 0.12), 0.032, 0.032, 0.65, _mat_chrome, 8, Vector3(0.0, 0.0, 90.0))


func _update_ammo_supply_unit(dt: float) -> void:
	if _is_active:
		# Elevating lift cycles smoothly between base and upper bay
		_ammo_lift_phase += dt * 1.85
		var lift_wave: float = 0.5 - 0.5 * cos(_ammo_lift_phase)
		_ammo_lift_y = AMMO_LIFT_BASE_Y + AMMO_LIFT_STROKE * lift_wave

		# 6-chamber drum intermittent stepped indexing (ratchet cycle)
		_ammo_drum_timer += dt
		while _ammo_drum_timer >= AMMO_DRUM_CYCLE_SEC:
			_ammo_drum_timer -= AMMO_DRUM_CYCLE_SEC
			_ammo_drum_base_steps = (_ammo_drum_base_steps + 1) % 6
		var step_frac: float = clampf(_ammo_drum_timer / AMMO_DRUM_MOVE_SEC, 0.0, 1.0)
		var eased_step: float = _ease_in_out_cubic(step_frac)
		_ammo_drum_angle = (float(_ammo_drum_base_steps) + eased_step) * AMMO_DRUM_STEP_ANGLE

		# Reciprocating shuttle loader
		_ammo_shuttle_phase += dt * 3.1
		var shuttle_wave: float = 0.5 - 0.5 * cos(_ammo_shuttle_phase)
		_ammo_shuttle_x = AMMO_SHUTTLE_BASE_X + AMMO_SHUTTLE_STROKE * shuttle_wave

		# Sequential chase feed LEDs
		_ammo_led_phase += dt * 5.2
		_ammo_active_led_index = int(floor(_ammo_led_phase)) % 4
		for i in range(_mat_ammo_leds.size()):
			var is_lit: bool = (i == _ammo_active_led_index)
			_mat_ammo_leds[i].emission_energy_multiplier = 3.2 if is_lit else 0.45
	else:
		var retract_alpha: float = 1.0 - exp(-dt * 3.2) if dt > 0.0 else 1.0
		_ammo_lift_y = lerpf(_ammo_lift_y, AMMO_LIFT_BASE_Y, retract_alpha)
		_ammo_shuttle_x = lerpf(_ammo_shuttle_x, AMMO_SHUTTLE_BASE_X, retract_alpha)
		_ammo_active_led_index = -1
		for i in range(_mat_ammo_leds.size()):
			_mat_ammo_leds[i].emission_energy_multiplier = 0.25

	if _ammo_lift_platform != null:
		_ammo_lift_platform.position.y = _ammo_lift_y
	if _ammo_lift_rod != null:
		var rod_len: float = maxf(0.18, _ammo_lift_y)
		_ammo_lift_rod.scale = Vector3(1.0, rod_len, 1.0)
		_ammo_lift_rod.position.y = rod_len * 0.5
	if _ammo_drum_rotor != null:
		_ammo_drum_rotor.rotation.z = _ammo_drum_angle
	if _ammo_shuttle_loader != null:
		_ammo_shuttle_loader.position.x = _ammo_shuttle_x


# ==============================================================================
# Subsystem 6: Hydraulic & Cooling Plant (East HydraulicTank @ (6.2, 0, -3.4))
# ==============================================================================
func _build_hydraulic_cooling_plant() -> void:
	var plant_root := Node3D.new()
	plant_root.name = "HydraulicCoolingPlant"
	plant_root.position = Vector3(6.2, 0.0, -3.4)
	add_child(plant_root)

	# Twin reciprocating hydraulic piston compressor block
	var comp := Node3D.new()
	comp.name = "PistonCompressor"
	comp.position = Vector3(-1.58, 0.0, 0.42)
	plant_root.add_child(comp)

	_add_box(comp, "CompressorBase", Vector3(0.0, 0.36, 0.0), Vector3(0.86, 0.72, 1.26), _mat_steel_dark)
	_add_cyl(comp, "CylinderSleeveA", Vector3(0.0, 0.88, -0.32), 0.18, 0.20, 0.64, _mat_rust, 10)
	_add_cyl(comp, "CylinderSleeveB", Vector3(0.0, 0.88, 0.32), 0.18, 0.20, 0.64, _mat_rust, 10)

	_piston_rod_a = Node3D.new()
	_piston_rod_a.name = "PistonRodA"
	_piston_rod_a.position = Vector3(0.0, PISTON_BASE_Y, -0.32)
	comp.add_child(_piston_rod_a)
	_add_cyl(_piston_rod_a, "ChromeShaftA", Vector3(0.0, 0.20, 0.0), 0.068, 0.068, 1.16, _mat_chrome, 10)
	_add_box(_piston_rod_a, "PistonHeadA", Vector3(0.0, 0.78, 0.0), Vector3(0.32, 0.14, 0.32), _mat_hazard)

	_piston_rod_b = Node3D.new()
	_piston_rod_b.name = "PistonRodB"
	_piston_rod_b.position = Vector3(0.0, PISTON_BASE_Y, 0.32)
	comp.add_child(_piston_rod_b)
	_add_cyl(_piston_rod_b, "ChromeShaftB", Vector3(0.0, 0.20, 0.0), 0.068, 0.068, 1.16, _mat_chrome, 10)
	_add_box(_piston_rod_b, "PistonHeadB", Vector3(0.0, 0.78, 0.0), Vector3(0.32, 0.14, 0.32), _mat_hazard)

	# Large rotating cooling fan cowling mounted atop east hydraulic plant
	var fan_unit := Node3D.new()
	fan_unit.name = "CoolingFanUnit"
	fan_unit.position = Vector3(0.32, 2.02, -0.22)
	plant_root.add_child(fan_unit)

	_add_box(fan_unit, "RadiatorHousing", Vector3(0.18, 0.0, 0.0), Vector3(0.82, 1.56, 1.56), _mat_steel)
	_add_cyl(fan_unit, "IntakeShroud", Vector3(-0.26, 0.0, 0.0), 0.72, 0.76, 0.24, _mat_steel_dark, 14, Vector3(0.0, 0.0, 90.0))
	_add_box(fan_unit, "FanSupportL", Vector3(0.18, -1.29, -0.58), Vector3(0.36, 1.18, 0.24), _mat_steel_dark)
	_add_box(fan_unit, "FanSupportR", Vector3(0.18, -1.12, 0.58), Vector3(0.36, 0.85, 0.24), _mat_steel_dark)

	_cooling_fan_rotor = Node3D.new()
	_cooling_fan_rotor.name = "CoolingFanRotor"
	_cooling_fan_rotor.position = Vector3(-0.28, 0.0, 0.0)
	fan_unit.add_child(_cooling_fan_rotor)

	_add_cyl(_cooling_fan_rotor, "FanHub", Vector3(0.0, 0.0, 0.0), 0.16, 0.18, 0.18, _mat_hazard, 10, Vector3(0.0, 0.0, 90.0))
	for b in range(6):
		var ba: float = float(b) * (TAU / 6.0)
		var blade_holder := Node3D.new()
		blade_holder.name = "FanBlade_%d" % b
		blade_holder.rotation.x = ba
		_cooling_fan_rotor.add_child(blade_holder)
		_add_box(blade_holder, "BladeMesh", Vector3(0.0, 0.38, 0.0), Vector3(0.06, 0.54, 0.18), _mat_steel_dark, Vector3(0.0, 24.0, 0.0))

	# High-pressure steam release vent stack anchored directly into HydraulicTank top hull + CPUParticles3D
	_add_cyl(plant_root, "SteamVentFlange", Vector3(-0.24, 1.22, 0.22), 0.21, 0.22, 0.12, _mat_steel_dark, 10)
	_add_cyl(plant_root, "SteamVentPipe", Vector3(-0.24, 1.80, 0.22), 0.13, 0.16, 1.64, _mat_rust, 10)
	_add_cyl(plant_root, "SteamVentNozzle", Vector3(-0.24, 2.62, 0.22), 0.17, 0.13, 0.16, _mat_steel_dark, 10)

	_steam_particles = CPUParticles3D.new()
	_steam_particles.name = "SteamParticles"
	_steam_particles.position = Vector3(-0.24, 2.74, 0.22)
	_steam_particles.emitting = false
	_steam_particles.amount = 14
	_steam_particles.lifetime = 1.35
	_steam_particles.lifetime_randomness = 0.25
	_steam_particles.local_coords = false
	var steam_mesh := SphereMesh.new()
	steam_mesh.radius = 0.14
	steam_mesh.height = 0.28
	steam_mesh.radial_segments = 8
	steam_mesh.rings = 4
	steam_mesh.material = _mat_steam
	_steam_particles.mesh = steam_mesh
	_steam_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_steam_particles.emission_sphere_radius = 0.08
	_steam_particles.direction = Vector3(-0.18, 1.0, 0.12)
	_steam_particles.spread = 22.0
	_steam_particles.gravity = Vector3(0.0, 0.9, 0.0)
	_steam_particles.initial_velocity_min = 1.4
	_steam_particles.initial_velocity_max = 2.8
	_steam_particles.damping_min = 0.7
	_steam_particles.damping_max = 1.3
	_steam_particles.scale_amount_min = 0.55
	_steam_particles.scale_amount_max = 1.9
	var steam_grad := Gradient.new()
	steam_grad.offsets = PackedFloat32Array([0.0, 0.18, 0.68, 1.0])
	steam_grad.colors = PackedColorArray([
		Color(0.92, 0.95, 0.98, 0.0),
		Color(0.88, 0.92, 0.96, 0.44),
		Color(0.78, 0.82, 0.86, 0.18),
		Color(0.68, 0.72, 0.76, 0.0),
	])
	_steam_particles.color_ramp = steam_grad
	plant_root.add_child(_steam_particles)
	_all_particles.append(_steam_particles)


func _update_hydraulic_cooling_plant(dt: float) -> void:
	# Twin anti-phase pistons
	var piston_speed: float = lerpf(PISTON_IDLE_SPEED, PISTON_ACTIVE_SPEED, _active_blend)
	var piston_amp: float = lerpf(PISTON_IDLE_AMP, PISTON_ACTIVE_AMP, _active_blend)
	_piston_phase = fmod(_piston_phase + piston_speed * dt, TAU)
	var stroke: float = sin(_piston_phase) * piston_amp
	_piston_a_y = PISTON_BASE_Y + stroke
	_piston_b_y = PISTON_BASE_Y - stroke
	if _piston_rod_a != null:
		_piston_rod_a.position.y = _piston_a_y
	if _piston_rod_b != null:
		_piston_rod_b.position.y = _piston_b_y

	# Large cooling fan (idle slow -> active high speed)
	_cooling_fan_speed = lerpf(FAN_IDLE_SPEED, FAN_ACTIVE_SPEED, _active_blend)
	_cooling_fan_angle = fmod(_cooling_fan_angle + _cooling_fan_speed * dt, TAU)
	if _cooling_fan_rotor != null:
		_cooling_fan_rotor.rotation.x = _cooling_fan_angle

	# High-pressure steam vent periodic bursts when active
	if _steam_particles != null and is_instance_valid(_steam_particles):
		if _is_active:
			_steam_timer = fmod(_steam_timer + dt, STEAM_CYCLE_SEC)
			var in_burst: bool = (
				_steam_timer >= STEAM_BURST_START_SEC
				and _steam_timer < (STEAM_BURST_START_SEC + STEAM_BURST_DURATION_SEC)
			)
			_steam_particles.emitting = in_burst
		else:
			_steam_particles.emitting = false


func _get_transform_in_rig(node: Node3D) -> Transform3D:
	var xform: Transform3D = Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != self:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


func _ease_in_out_cubic(t: float) -> float:
	if t < 0.5:
		return 4.0 * t * t * t
	var f: float = -2.0 * t + 2.0
	return 1.0 - (f * f * f) * 0.5
