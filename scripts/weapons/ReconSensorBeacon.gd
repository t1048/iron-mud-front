class_name ReconSensorBeacon
extends StaticBody3D

signal beacon_expired(beacon: ReconSensorBeacon)
signal beacon_destroyed(beacon: ReconSensorBeacon)

@export var team_id: int = 0
@export var sensor_radius: float = 35.0
@export var duration: float = 14.0
@export var max_hp: float = 70.0

var current_hp: float = 70.0
var elapsed: float = 0.0
var is_expired: bool = false
var is_destroyed: bool = false
var owner_body: Node = null

var _pulse_ring: MeshInstance3D = null
var _led_mesh: MeshInstance3D = null
var _led_mat: StandardMaterial3D = null
var _pulse_phase: float = 0.0


func _ready() -> void:
	current_hp = clampf(current_hp, 0.0, maxf(1.0, max_hp))
	if current_hp <= 0.0:
		current_hp = maxf(1.0, max_hp)
	collision_layer = 1
	collision_mask = 0
	if not is_in_group("recon_sensors"):
		add_to_group("recon_sensors")
	_ensure_collision()
	_ensure_visuals()


func _process(delta: float) -> void:
	step_lifetime(delta)


func step_lifetime(delta: float) -> void:
	if is_expired or is_destroyed:
		return
	var dt: float = maxf(0.0, delta)
	elapsed += dt
	_pulse_phase += dt * 3.2
	_update_visual_pulse()
	if duration > 0.0 and elapsed >= duration:
		_expire()


func is_alive() -> bool:
	return not is_expired and not is_destroyed and current_hp > 0.0


func get_remaining_time() -> float:
	if not is_alive():
		return 0.0
	return maxf(0.0, duration - elapsed)


func is_point_detected(point: Vector3) -> bool:
	if not is_alive():
		return false
	var center: Vector3 = global_position if is_inside_tree() else position
	return center.distance_squared_to(point) <= sensor_radius * sensor_radius


func receive_hit(amount: float) -> float:
	return take_damage(amount, null)


func apply_damage(amount: float) -> float:
	return take_damage(amount, null)


func take_damage(amount: float, _attacker: Node = null) -> float:
	if not is_alive() or amount <= 0.0:
		return 0.0
	var applied: float = minf(current_hp, amount)
	current_hp = maxf(0.0, current_hp - applied)
	if current_hp <= 0.0:
		_destroy()
	return applied


func get_status() -> Dictionary:
	return {
		"team_id": team_id,
		"sensor_radius": sensor_radius,
		"remaining_time": get_remaining_time(),
		"hp": current_hp,
		"max_hp": max_hp,
		"is_alive": is_alive(),
		"is_expired": is_expired,
		"is_destroyed": is_destroyed,
	}


func _expire() -> void:
	if is_expired:
		return
	is_expired = true
	if is_in_group("recon_sensors"):
		remove_from_group("recon_sensors")
	beacon_expired.emit(self)
	queue_free()


func _destroy() -> void:
	if is_destroyed:
		return
	is_destroyed = true
	is_expired = true
	if is_in_group("recon_sensors"):
		remove_from_group("recon_sensors")
	beacon_destroyed.emit(self)
	queue_free()


func _ensure_collision() -> void:
	if get_node_or_null("CollisionShape3D") != null:
		return
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var shape := CylinderShape3D.new()
	shape.radius = 0.5
	shape.height = 1.2
	col.shape = shape
	col.position = Vector3(0.0, 0.6, 0.0)
	add_child(col)


func _ensure_visuals() -> void:
	if get_node_or_null("VisualRoot") != null:
		return
	var root := Node3D.new()
	root.name = "VisualRoot"
	add_child(root)

	var team_color := Color(0.24, 0.78, 1.0, 1.0) if team_id == 0 else Color(1.0, 0.34, 0.24, 1.0)

	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color(0.22, 0.25, 0.24, 1.0)
	base_mat.roughness = 0.78
	base_mat.metallic = 0.35

	var base_mesh := MeshInstance3D.new()
	base_mesh.name = "BasePod"
	var base_cyl := CylinderMesh.new()
	base_cyl.top_radius = 0.28
	base_cyl.bottom_radius = 0.42
	base_cyl.height = 0.32
	base_cyl.radial_segments = 8
	base_mesh.mesh = base_cyl
	base_mesh.material_override = base_mat
	base_mesh.position = Vector3(0.0, 0.16, 0.0)
	root.add_child(base_mesh)

	var mast_mesh := MeshInstance3D.new()
	mast_mesh.name = "AntennaMast"
	var mast_cyl := CylinderMesh.new()
	mast_cyl.top_radius = 0.05
	mast_cyl.bottom_radius = 0.08
	mast_cyl.height = 0.95
	mast_cyl.radial_segments = 6
	mast_mesh.mesh = mast_cyl
	mast_mesh.material_override = base_mat
	mast_mesh.position = Vector3(0.0, 0.72, 0.0)
	root.add_child(mast_mesh)

	_led_mat = StandardMaterial3D.new()
	_led_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_led_mat.albedo_color = team_color
	_led_mat.emission_enabled = true
	_led_mat.emission = team_color
	_led_mat.emission_energy_multiplier = 3.8

	_led_mesh = MeshInstance3D.new()
	_led_mesh.name = "BeaconHead"
	var head_sphere := SphereMesh.new()
	head_sphere.radius = 0.16
	head_sphere.height = 0.32
	head_sphere.radial_segments = 8
	head_sphere.rings = 5
	_led_mesh.mesh = head_sphere
	_led_mesh.material_override = _led_mat
	_led_mesh.position = Vector3(0.0, 1.24, 0.0)
	root.add_child(_led_mesh)

	var ring_mat := StandardMaterial3D.new()
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.albedo_color = Color(team_color.r, team_color.g, team_color.b, 0.45)
	ring_mat.emission_enabled = true
	ring_mat.emission = team_color
	ring_mat.emission_energy_multiplier = 1.6

	_pulse_ring = MeshInstance3D.new()
	_pulse_ring.name = "PulseRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.48
	torus.outer_radius = 0.58
	torus.rings = 12
	torus.ring_segments = 8
	_pulse_ring.mesh = torus
	_pulse_ring.material_override = ring_mat
	_pulse_ring.position = Vector3(0.0, 0.12, 0.0)
	root.add_child(_pulse_ring)


func _update_visual_pulse() -> void:
	if _led_mat != null:
		_led_mat.emission_energy_multiplier = 2.6 + 1.8 * (0.5 + 0.5 * sin(_pulse_phase))
	if _pulse_ring != null:
		var cycle: float = fmod(_pulse_phase * 0.45, 1.0)
		var s: float = lerpf(0.8, 3.2, cycle)
		_pulse_ring.scale = Vector3(s, 1.0, s)
