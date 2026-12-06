class_name RelayPlant
extends Area3D

signal capture_changed(plant_id: String, owner_team: int, progress: float, contested: bool)
signal plant_captured(plant_id: String, new_owner_team: int)
signal owner_changed(plant_id: String, new_owner_team: int)

const COLOR_NEUTRAL := Color(0.55, 0.58, 0.60, 1.0)
const COLOR_FRIENDLY := Color(0.24, 0.68, 0.88, 1.0)
const COLOR_ENEMY := Color(0.88, 0.28, 0.18, 1.0)
const COLOR_CONTESTED := Color(0.95, 0.72, 0.15, 1.0)

@export var plant_id: String = "A"
@export var owner_team: int = -1
@export var capture_time: float = 8.0
@export var zone_radius: float = 9.0
@export var spawn_back_distance: float = 20.0

var capture_progress: float = 0.0
var is_contested: bool = false

var _initial_owner_team: int = -1
var _mechs_in_zone: Array[Node] = []
var _team_base_positions: Dictionary = {}
var _ring_material: StandardMaterial3D = null
var _beacon_material: StandardMaterial3D = null
var _exiting_tree: bool = false

@onready var _collision_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
@onready var _status_ring: MeshInstance3D = get_node_or_null("StatusRing") as MeshInstance3D
@onready var _status_beacon: MeshInstance3D = get_node_or_null("StatusBeacon") as MeshInstance3D
@onready var _status_light: OmniLight3D = get_node_or_null("StatusLight") as OmniLight3D
@onready var _spawn_point: Marker3D = get_node_or_null("SpawnPoint") as Marker3D


func _enter_tree() -> void:
	_exiting_tree = false


func _exit_tree() -> void:
	_exiting_tree = true
	_mechs_in_zone.clear()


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
	var prev_owner: int = owner_team
	if new_owner_team != -99:
		owner_team = new_owner_team
	else:
		owner_team = _initial_owner_team
	_sync_progress_from_owner()
	is_contested = false
	_update_visuals()
	if prev_owner != owner_team:
		owner_changed.emit(plant_id, owner_team)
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

	for mech in _mechs_in_zone:
		if not _is_mech_alive(mech):
			continue
		var t_id: int = _get_mech_team(mech)
		if t_id == 0:
			friendly_count += 1
		elif t_id == 1:
			enemy_count += 1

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

	if prev_owner != owner_team:
		owner_changed.emit(plant_id, owner_team)

	var state_changed: bool = (
		not is_equal_approx(prev_progress, capture_progress)
		or prev_owner != owner_team
		or prev_contested != is_contested
	)
	if state_changed:
		_update_visuals()
		capture_changed.emit(plant_id, owner_team, capture_progress, is_contested)


func set_team_base_position(team_id: int, base_pos: Vector3) -> void:
	_team_base_positions[team_id] = base_pos


func get_spawn_transform(team_id: int = 0) -> Transform3D:
	var plant_pos: Vector3 = global_position if is_inside_tree() else position
	var back_dir: Vector3 = Vector3.ZERO
	if _team_base_positions.has(team_id):
		var base_pos: Vector3 = _team_base_positions[team_id] as Vector3
		var to_base := Vector3(base_pos.x - plant_pos.x, 0.0, base_pos.z - plant_pos.z)
		if to_base.length_squared() > 0.01:
			back_dir = to_base.normalized()
	if back_dir == Vector3.ZERO:
		back_dir = Vector3(0.0, 0.0, 1.0) if team_id == 0 else Vector3(0.0, 0.0, -1.0)

	var forward_dir: Vector3 = -back_dir
	var facing_basis: Basis = Basis.looking_at(forward_dir, Vector3.UP)
	var right_dir: Vector3 = back_dir.cross(Vector3.UP)
	if right_dir.length_squared() > 0.0001:
		right_dir = right_dir.normalized()
	else:
		right_dir = Vector3.RIGHT

	var spawn_origin: Vector3 = _resolve_safe_spawn_origin(plant_pos, back_dir, right_dir)
	return Transform3D(facing_basis, spawn_origin)


func _resolve_safe_spawn_origin(plant_pos: Vector3, back_dir: Vector3, right_dir: Vector3) -> Vector3:
	var back_dist: float = maxf(spawn_back_distance, 0.0)
	var fallback_origin: Vector3 = plant_pos + back_dir * back_dist + Vector3(0.0, 0.2, 0.0)
	if not is_inside_tree():
		return fallback_origin
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return fallback_origin

	var space_state: PhysicsDirectSpaceState3D = world.direct_space_state
	var ray_query := PhysicsRayQueryParameters3D.new()
	ray_query.collide_with_bodies = true
	ray_query.collide_with_areas = false

	var clearance_shape := SphereShape3D.new()
	clearance_shape.radius = 1.4
	var shape_query := PhysicsShapeQueryParameters3D.new()
	shape_query.shape = clearance_shape
	shape_query.collide_with_bodies = true
	shape_query.collide_with_areas = false
	var excluded_rids: Array[RID] = []
	var tree_ref: SceneTree = get_tree()
	if tree_ref != null:
		for mech_node in tree_ref.get_nodes_in_group("mechs"):
			var col_obj := mech_node as CollisionObject3D
			if col_obj != null and is_instance_valid(col_obj):
				excluded_rids.append(col_obj.get_rid())
	if not excluded_rids.is_empty():
		shape_query.exclude = excluded_rids

	var candidates: Array = [
		[1.0, 0.0],
		[1.0, 4.0],
		[1.0, -4.0],
		[0.8, 0.0],
		[0.8, 5.0],
		[0.8, -5.0],
		[1.2, 0.0],
		[0.65, 0.0],
	]
	for cand_var in candidates:
		var cand: Array = cand_var as Array
		var dist_mult: float = float(cand[0])
		var lateral: float = float(cand[1])
		var cand_xz: Vector3 = plant_pos + back_dir * (back_dist * dist_mult) + right_dir * lateral

		ray_query.from = Vector3(cand_xz.x, plant_pos.y + 4.0, cand_xz.z)
		ray_query.to = Vector3(cand_xz.x, plant_pos.y - 6.0, cand_xz.z)
		var hit: Dictionary = space_state.intersect_ray(ray_query)
		var ground_y: float = plant_pos.y
		if not hit.is_empty():
			var hit_pos: Vector3 = hit["position"] as Vector3
			var hit_normal: Vector3 = hit.get("normal", Vector3.UP) as Vector3
			if hit_pos.y > plant_pos.y + 1.5 or hit_normal.y < 0.6:
				continue
			ground_y = hit_pos.y

		shape_query.transform = Transform3D(Basis.IDENTITY, Vector3(cand_xz.x, ground_y + 1.8, cand_xz.z))
		var hits: Array[Dictionary] = space_state.intersect_shape(shape_query, 1)
		if hits.is_empty():
			return Vector3(cand_xz.x, ground_y + 0.2, cand_xz.z)

	return fallback_origin


func get_state_dict() -> Dictionary:
	return {
		"id": plant_id,
		"owner_team": owner_team,
		"progress": capture_progress,
		"contested": is_contested,
		"position": global_position if is_inside_tree() else position,
	}


func _is_tearing_down() -> bool:
	if _exiting_tree or is_queued_for_deletion() or not is_inside_tree():
		return true
	var tree: SceneTree = get_tree()
	if tree == null:
		return true
	var root_scene: Node = tree.current_scene
	if root_scene != null and root_scene.is_queued_for_deletion():
		return true
	return false


func _on_body_entered(body: Node3D) -> void:
	if _is_tearing_down():
		return
	register_mech(body)


func _on_body_exited(body: Node3D) -> void:
	if _is_tearing_down():
		return
	unregister_mech(body)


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
