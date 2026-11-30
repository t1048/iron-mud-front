class_name ChaffSmokeDispenser
extends Node3D

signal smoke_deployed(clouds: Array, origin: Vector3)
signal chaff_smoke_deployed(clouds: Array, decoys: Array, origin: Vector3)

const SMOKE_CLOUD_SCENE: PackedScene = preload("res://scenes/vfx/SmokeCloud.tscn")

@export var max_charges: int = 2
@export var cooldown_time: float = 19.0
@export var smoke_duration: float = 6.5
@export var smoke_radius: float = 5.5
@export var ring_cloud_count: int = 0
@export var ring_offset_distance: float = 0.0
@export var smoke_scene: PackedScene = SMOKE_CLOUD_SCENE

var current_charges: int = 2
var cooldown_remaining: float = 0.0
var external_cooldown_tick: bool = false

var _owner_body: Node = null


func _ready() -> void:
	current_charges = clampi(current_charges, 0, maxi(0, max_charges))


func _process(delta: float) -> void:
	if not external_cooldown_tick:
		update_cooldown(delta)


func set_owner_body(body: Node) -> void:
	_owner_body = body


func update_cooldown(delta: float) -> void:
	cooldown_remaining = maxf(0.0, cooldown_remaining - maxf(0.0, delta))


func can_deploy() -> bool:
	return current_charges > 0 and cooldown_remaining <= 0.0


func get_unavailable_reason() -> String:
	if current_charges <= 0:
		return "EMPTY"
	if cooldown_remaining > 0.0:
		return "CD %.1fs" % cooldown_remaining
	return "READY"


func resupply(charges: int = -1) -> int:
	var before: int = current_charges
	if charges < 0:
		current_charges = max_charges
	else:
		current_charges = mini(max_charges, current_charges + charges)
	return current_charges - before


func deploy_smoke() -> Array:
	var res: Dictionary = deploy_chaff_smoke()
	return res.get("clouds", []) as Array


func deploy_chaff_smoke() -> Dictionary:
	if not can_deploy():
		return {"clouds": [], "decoys": []}

	var origin: Vector3 = _get_owner_origin()
	var owner_team: int = _get_owner_team()
	var spawn_parent: Node = _get_spawn_parent()

	var spawned_clouds: Array = []

	# Compact optical smoke cloud covering the AT (blocks optical LOS & minimap; does NOT affect missiles)
	var center_cloud: SmokeCloud = _spawn_optical_cloud(origin + Vector3(0.0, 1.0, 0.0), owner_team, spawn_parent, smoke_radius)
	if center_cloud != null:
		spawned_clouds.append(center_cloud)

	var ring_n: int = maxi(0, ring_cloud_count)
	if ring_n > 0 and ring_offset_distance > 0.0:
		for i in range(ring_n):
			var angle: float = (TAU / float(ring_n)) * float(i) + PI * 0.25
			var offset := Vector3(cos(angle) * ring_offset_distance, 0.8, sin(angle) * ring_offset_distance)
			var ring_cloud: SmokeCloud = _spawn_optical_cloud(origin + offset, owner_team, spawn_parent, smoke_radius * 0.8)
			if ring_cloud != null:
				spawned_clouds.append(ring_cloud)

	current_charges = maxi(0, current_charges - 1)
	cooldown_remaining = maxf(0.0, cooldown_time)
	_play_deploy_audio(origin)
	smoke_deployed.emit(spawned_clouds, origin)
	chaff_smoke_deployed.emit(spawned_clouds, [], origin)
	return {"clouds": spawned_clouds, "decoys": []}


func get_status() -> Dictionary:
	var cd_ratio: float = 0.0
	if cooldown_time > 0.0:
		cd_ratio = clampf(cooldown_remaining / cooldown_time, 0.0, 1.0)
	return {
		"current_charges": current_charges,
		"max_charges": max_charges,
		"cooldown_remaining": cooldown_remaining,
		"cooldown_ratio": cd_ratio,
		"can_deploy": can_deploy(),
		"status_text": get_unavailable_reason(),
	}


func _spawn_optical_cloud(world_pos: Vector3, owner_team: int, spawn_parent: Node, radius: float) -> SmokeCloud:
	var cloud: SmokeCloud = _instantiate_cloud()
	if cloud == null:
		return null
	cloud.duration = smoke_duration
	cloud.cloud_radius = radius
	cloud.set_disruptor_mode(false, owner_team, 0.0)

	if spawn_parent != null:
		spawn_parent.add_child(cloud)
		if cloud.is_inside_tree():
			cloud.global_position = world_pos
		else:
			cloud.position = world_pos
	else:
		cloud.position = world_pos
	return cloud


func _instantiate_cloud() -> SmokeCloud:
	if smoke_scene != null:
		var node: Node = smoke_scene.instantiate()
		if node is SmokeCloud:
			return node as SmokeCloud
		node.free()
	return SmokeCloud.new()


func _get_owner_origin() -> Vector3:
	if _owner_body is Node3D and is_instance_valid(_owner_body):
		var o3d: Node3D = _owner_body as Node3D
		return o3d.global_position if o3d.is_inside_tree() else o3d.position
	return global_position if is_inside_tree() else position


func _get_owner_team() -> int:
	if _owner_body != null and is_instance_valid(_owner_body) and "team_id" in _owner_body:
		return int(_owner_body.get("team_id"))
	return -1


func _play_deploy_audio(world_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_flare_launch"):
			node.call("play_flare_launch", world_pos)


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()
