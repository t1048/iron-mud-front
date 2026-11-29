class_name ChaffSmokeDispenser
extends Node3D

signal chaff_smoke_deployed(clouds: Array, decoys: Array, origin: Vector3)

const SMOKE_CLOUD_SCENE: PackedScene = preload("res://scenes/vfx/SmokeCloud.tscn")
const FLARE_DECOY_SCENE: PackedScene = preload("res://scenes/vfx/FlareDecoy.tscn")

@export var max_charges: int = 3
@export var cooldown_time: float = 14.0
@export var smoke_duration: float = 9.0
@export var smoke_radius: float = 7.5
@export var ring_cloud_count: int = 4
@export var ring_offset_distance: float = 4.2
@export var chaff_burst_count: int = 4
@export var chaff_lifetime: float = 3.5
@export var decoy_radius: float = 24.0
@export var smoke_scene: PackedScene = SMOKE_CLOUD_SCENE
@export var flare_scene: PackedScene = FLARE_DECOY_SCENE

var current_charges: int = 3
var cooldown_remaining: float = 0.0

var _owner_body: Node = null


func _ready() -> void:
	current_charges = clampi(current_charges, 0, maxi(0, max_charges))


func _process(delta: float) -> void:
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


func deploy_chaff_smoke() -> Dictionary:
	if not can_deploy():
		return {"clouds": [], "decoys": []}

	var origin: Vector3 = _get_owner_origin()
	var owner_team: int = _get_owner_team()
	var spawn_parent: Node = _get_spawn_parent()

	var spawned_clouds: Array = []
	var spawned_decoys: Array = []

	# 1. Center smoke cloud covering the AT itself (blocks LOS, radar, and re-locking)
	var center_cloud: SmokeCloud = _spawn_disruptor_cloud(origin + Vector3(0.0, 1.0, 0.0), owner_team, spawn_parent, smoke_radius, false)
	if center_cloud != null:
		spawned_clouds.append(center_cloud)

	# 2. Radial 360-degree ring of disruptor smoke canisters around the AT
	var ring_n: int = maxi(0, ring_cloud_count)
	for i in range(ring_n):
		var angle: float = (TAU / float(maxi(1, ring_n))) * float(i) + PI * 0.25
		var offset := Vector3(cos(angle) * ring_offset_distance, 0.8, sin(angle) * ring_offset_distance)
		var ring_cloud: SmokeCloud = _spawn_disruptor_cloud(origin + offset, owner_team, spawn_parent, smoke_radius * 0.85, true)
		if ring_cloud != null:
			spawned_clouds.append(ring_cloud)

	# 3. Radial chaff/thermal decoys ejected outward to pull incoming missiles away
	var burst_n: int = maxi(2, chaff_burst_count)
	for i in range(burst_n):
		var angle: float = (TAU / float(burst_n)) * float(i)
		var radial_dir := Vector3(cos(angle), 0.0, sin(angle)).normalized()
		var decoy: Node3D = _instantiate_flare()
		if decoy == null:
			continue

		var spawn_pos: Vector3 = origin + radial_dir * 1.2 + Vector3(0.0, 1.6, 0.0)
		var launch_vel: Vector3 = radial_dir * 11.0 + Vector3(0.0, 6.8, 0.0)

		if "velocity" in decoy:
			decoy.set("velocity", launch_vel)
		if "lifetime" in decoy:
			decoy.set("lifetime", chaff_lifetime)
		if "team_id" in decoy:
			decoy.set("team_id", owner_team)
		if "owner_body" in decoy:
			decoy.set("owner_body", _owner_body)
		if "decoy_radius" in decoy:
			decoy.set("decoy_radius", decoy_radius)
		if not decoy.is_in_group("flare_decoy"):
			decoy.add_to_group("flare_decoy")

		if spawn_parent != null:
			spawn_parent.add_child(decoy)
			if decoy.is_inside_tree():
				decoy.global_position = spawn_pos
			else:
				decoy.position = spawn_pos
		else:
			decoy.position = spawn_pos

		spawned_decoys.append(decoy)

	current_charges = maxi(0, current_charges - 1)
	cooldown_remaining = maxf(0.0, cooldown_time)
	_play_deploy_audio(origin)
	chaff_smoke_deployed.emit(spawned_clouds, spawned_decoys, origin)
	return {"clouds": spawned_clouds, "decoys": spawned_decoys}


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


func _spawn_disruptor_cloud(world_pos: Vector3, owner_team: int, spawn_parent: Node, radius: float, act_as_decoy: bool = true) -> SmokeCloud:
	var cloud: SmokeCloud = _instantiate_cloud()
	if cloud == null:
		return null
	cloud.duration = smoke_duration
	cloud.cloud_radius = radius
	cloud.set_disruptor_mode(act_as_decoy, owner_team, decoy_radius)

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


func _instantiate_flare() -> Node3D:
	if flare_scene != null:
		var node: Node = flare_scene.instantiate()
		if node is Node3D:
			return node as Node3D
		node.free()
	var fallback := Node3D.new()
	fallback.add_to_group("flare_decoy")
	return fallback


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
