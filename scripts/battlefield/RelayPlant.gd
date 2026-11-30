class_name RelayPlant
extends Area3D

signal capture_changed(plant_id: String, owner_team: int, progress: float, contested: bool)
signal plant_captured(plant_id: String, new_owner_team: int)
signal mech_resupplied(mech: Node, ratio: float)

const COLOR_NEUTRAL := Color(0.55, 0.58, 0.60, 1.0)
const COLOR_FRIENDLY := Color(0.24, 0.68, 0.88, 1.0)
const COLOR_ENEMY := Color(0.88, 0.28, 0.18, 1.0)
const COLOR_CONTESTED := Color(0.95, 0.72, 0.15, 1.0)

@export var plant_id: String = "A"
@export var owner_team: int = -1
@export var capture_time: float = 8.0
@export var ammo_refill_interval: float = 2.0
@export var ammo_refill_ratio: float = 0.25
@export var zone_radius: float = 9.0

var capture_progress: float = 0.0
var is_contested: bool = false

var _initial_owner_team: int = -1
var _mechs_in_zone: Array[Node] = []
var _ammo_accum: float = 0.0
var _ring_material: StandardMaterial3D = null
var _beacon_material: StandardMaterial3D = null

@onready var _collision_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
@onready var _status_ring: MeshInstance3D = get_node_or_null("StatusRing") as MeshInstance3D
@onready var _status_beacon: MeshInstance3D = get_node_or_null("StatusBeacon") as MeshInstance3D
@onready var _status_light: OmniLight3D = get_node_or_null("StatusLight") as OmniLight3D
@onready var _spawn_point: Marker3D = get_node_or_null("SpawnPoint") as Marker3D


func _ready() -> void:
	add_to_group("relay_plants")
	_initial_owner_team = owner_team
	_sync_progress_from_owner()
	_sync_zone_radius()
	_setup_visual_materials()
	_update_visuals()

	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)


func _physics_process(delta: float) -> void:
	step_plant(delta)


func reset_plant(new_owner_team: int = -99) -> void:
	if new_owner_team != -99:
		owner_team = new_owner_team
	else:
		owner_team = _initial_owner_team
	_sync_progress_from_owner()
	is_contested = false
	_ammo_accum = 0.0
	_update_visuals()
	capture_changed.emit(plant_id, owner_team, capture_progress, is_contested)


func register_mech(mech: Node) -> bool:
	if not _is_mech_node(mech):
		return false
	if _mechs_in_zone.has(mech):
		return false
	_mechs_in_zone.append(mech)
	return true


func unregister_mech(mech: Node) -> void:
	var idx: int = _mechs_in_zone.find(mech)
	if idx >= 0:
		_mechs_in_zone.remove_at(idx)


func get_mechs_in_zone() -> Array[Node]:
	_prune_invalid_mechs()
	return _mechs_in_zone.duplicate()


func step_plant(delta: float) -> void:
	_prune_invalid_mechs()
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return

	var friendly_count: int = 0
	var enemy_count: int = 0
	var owner_mechs: Array[Node] = []

	for mech in _mechs_in_zone:
		if not _is_mech_alive(mech):
			continue
		var t_id: int = _get_mech_team(mech)
		if t_id == 0:
			friendly_count += 1
		elif t_id == 1:
			enemy_count += 1
		if owner_team >= 0 and t_id == owner_team:
			owner_mechs.append(mech)

	var prev_progress: float = capture_progress
	var prev_owner: int = owner_team
	var prev_contested: bool = is_contested

	is_contested = friendly_count > 0 and enemy_count > 0

	if not is_contested:
		var rate: float = 1.0 / maxf(capture_time, 0.1)
		if friendly_count > 0 and enemy_count == 0:
			capture_progress = clampf(capture_progress + rate * dt, -1.0, 1.0)
			if owner_team == 1 and capture_progress >= 0.0:
				owner_team = -1
			if capture_progress >= 1.0 and owner_team != 0:
				owner_team = 0
				plant_captured.emit(plant_id, 0)
		elif enemy_count > 0 and friendly_count == 0:
			capture_progress = clampf(capture_progress - rate * dt, -1.0, 1.0)
			if owner_team == 0 and capture_progress <= 0.0:
				owner_team = -1
			if capture_progress <= -1.0 and owner_team != 1:
				owner_team = 1
				plant_captured.emit(plant_id, 1)

	var state_changed: bool = (
		not is_equal_approx(prev_progress, capture_progress)
		or prev_owner != owner_team
		or prev_contested != is_contested
	)
	if state_changed:
		_update_visuals()
		capture_changed.emit(plant_id, owner_team, capture_progress, is_contested)

	# Owner-team ammo resupply (ammo only, no hull/part repair)
	if owner_team >= 0 and not owner_mechs.is_empty():
		if ammo_refill_interval > 0.0:
			_ammo_accum += dt
			if _ammo_accum >= ammo_refill_interval:
				_ammo_accum -= ammo_refill_interval
				_resupply_owner_mechs(owner_mechs)
		else:
			_resupply_owner_mechs(owner_mechs)
	else:
		_ammo_accum = 0.0


func get_spawn_transform() -> Transform3D:
	if _spawn_point != null and is_instance_valid(_spawn_point):
		return _spawn_point.global_transform if _spawn_point.is_inside_tree() else _spawn_point.transform
	var base_tf: Transform3D = global_transform if is_inside_tree() else transform
	base_tf.origin += Vector3(0.0, 0.2, 4.5)
	return base_tf


func get_state_dict() -> Dictionary:
	return {
		"id": plant_id,
		"owner_team": owner_team,
		"progress": capture_progress,
		"contested": is_contested,
		"position": global_position if is_inside_tree() else position,
	}


func _on_body_entered(body: Node3D) -> void:
	register_mech(body)


func _on_body_exited(body: Node3D) -> void:
	unregister_mech(body)


func _resupply_owner_mechs(mechs: Array[Node]) -> void:
	if ammo_refill_ratio <= 0.0:
		return
	for mech in mechs:
		if mech == null or not is_instance_valid(mech):
			continue
		if _apply_ammo_resupply(mech, ammo_refill_ratio):
			mech_resupplied.emit(mech, ammo_refill_ratio)


func _apply_ammo_resupply(mech: Node, ratio: float) -> bool:
	if mech is MechBase:
		return (mech as MechBase).resupply_ammo(ratio, false)
	if mech.has_method("resupply_ammo"):
		var raw: Variant = mech.call("resupply_ammo", ratio, false) if _method_accepts_arg_count(mech, "resupply_ammo", 2) else mech.call("resupply_ammo", ratio)
		if raw is bool:
			return raw
		if raw is int or raw is float:
			return float(raw) > 0.0
		return true

	var wc: Object = _find_weapon_controller(mech)
	if wc != null:
		if wc.has_method("resupply_ammo"):
			var raw_wc: Variant = wc.call("resupply_ammo", ratio)
			if raw_wc is bool:
				return raw_wc
			return true
		if wc.has_method("resupply"):
			var raw_wc2: Variant = wc.call("resupply", ratio)
			if raw_wc2 is bool:
				return raw_wc2
			return true
	return false


func _method_accepts_arg_count(obj: Object, method_name: String, arg_count: int) -> bool:
	for m in obj.get_method_list():
		if str(m.get("name", "")) == method_name:
			var args: Array = m.get("args", []) as Array
			return args.size() >= arg_count
	return false


func _find_weapon_controller(mech: Node) -> Object:
	if "weapon_controller" in mech:
		var prop_wc: Variant = mech.get("weapon_controller")
		if is_instance_valid(prop_wc) and prop_wc is Object:
			return prop_wc as Object
	var child_wc: Node = mech.get_node_or_null("WeaponController")
	if child_wc != null:
		return child_wc
	return null


func _is_mech_node(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var t_id: int = _get_mech_team(node)
	if t_id != 0 and t_id != 1:
		return false
	if node.is_in_group("mechs"):
		return true
	if node.has_method("resupply_ammo") or node.has_method("get_part_damage_component"):
		return true
	return node.get_node_or_null("PartDamageComponent") != null


func _get_mech_team(mech: Node) -> int:
	if "team_id" in mech:
		return int(mech.get("team_id"))
	return -1


func _is_mech_alive(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if mech.has_method("is_destroyed"):
		return not bool(mech.call("is_destroyed"))
	if "is_destroyed" in mech:
		return not bool(mech.get("is_destroyed"))
	if mech.has_method("get_part_damage_component"):
		var pdc: Variant = mech.call("get_part_damage_component")
		if is_instance_valid(pdc) and pdc is Object and (pdc as Object).has_method("is_destroyed"):
			return not bool((pdc as Object).call("is_destroyed"))
	var child_pdc: Node = mech.get_node_or_null("PartDamageComponent")
	if child_pdc != null and child_pdc.has_method("is_destroyed"):
		return not bool(child_pdc.call("is_destroyed"))
	return true


func _prune_invalid_mechs() -> void:
	for i in range(_mechs_in_zone.size() - 1, -1, -1):
		if _mechs_in_zone[i] == null or not is_instance_valid(_mechs_in_zone[i]):
			_mechs_in_zone.remove_at(i)


func _sync_progress_from_owner() -> void:
	if owner_team == 0:
		capture_progress = 1.0
	elif owner_team == 1:
		capture_progress = -1.0
	else:
		capture_progress = 0.0


func _sync_zone_radius() -> void:
	if _collision_shape != null and _collision_shape.shape is CylinderShape3D:
		var cyl: CylinderShape3D = _collision_shape.shape as CylinderShape3D
		cyl.radius = zone_radius


func _setup_visual_materials() -> void:
	if _status_ring != null:
		var base_mat: Material = _status_ring.get_active_material(0)
		if base_mat is StandardMaterial3D:
			_ring_material = (base_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		else:
			_ring_material = StandardMaterial3D.new()
		_status_ring.material_override = _ring_material

	if _status_beacon != null:
		var beacon_mat: Material = _status_beacon.get_active_material(0)
		if beacon_mat is StandardMaterial3D:
			_beacon_material = (beacon_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		else:
			_beacon_material = StandardMaterial3D.new()
		_status_beacon.material_override = _beacon_material


func _update_visuals() -> void:
	var color: Color = _get_status_color()
	if _ring_material != null:
		_ring_material.albedo_color = color
		_ring_material.emission_enabled = true
		_ring_material.emission = color
		_ring_material.emission_energy_multiplier = 1.4 if is_contested else 0.9
	if _beacon_material != null:
		_beacon_material.albedo_color = color
		_beacon_material.emission_enabled = true
		_beacon_material.emission = color
		_beacon_material.emission_energy_multiplier = 2.0 if is_contested else 1.5
	if _status_light != null:
		_status_light.light_color = color
		_status_light.light_energy = 2.4 if is_contested else 1.6


func _get_status_color() -> Color:
	if is_contested:
		return COLOR_CONTESTED
	if owner_team == 0:
		return COLOR_FRIENDLY
	if owner_team == 1:
		return COLOR_ENEMY
	return COLOR_NEUTRAL
