class_name FlareDispenser
extends Node3D

signal flares_deployed(decoys: Array, origin: Vector3)

const FLARE_DECOY_SCENE: PackedScene = preload("res://scenes/vfx/FlareDecoy.tscn")

@export var max_charges: int = 3
@export var cooldown_time: float = 12.0
@export var flare_burst_count: int = 4
@export var flare_lifetime: float = 4.0
@export var decoy_radius: float = 28.0
@export var flare_scene: PackedScene = FLARE_DECOY_SCENE

var current_charges: int = 3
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


func deploy_flares() -> Array:
	if not can_deploy():
		return []

	var origin: Vector3 = _get_owner_origin()
	var owner_team: int = _get_owner_team()
	var spawn_parent: Node = _get_spawn_parent()
	var spawned_decoys: Array = []

	var burst_n: int = maxi(2, flare_burst_count)
	for i in range(burst_n):
		var angle: float = (TAU / float(burst_n)) * float(i)
		var radial_dir := Vector3(cos(angle), 0.0, sin(angle)).normalized()
		var decoy: Node3D = _instantiate_flare()
		if decoy == null:
			continue

		var spawn_pos: Vector3 = origin + radial_dir * 1.2 + Vector3(0.0, 1.6, 0.0)
		var launch_vel: Vector3 = radial_dir * 11.5 + Vector3(0.0, 7.2, 0.0)

		if "velocity" in decoy:
			decoy.set("velocity", launch_vel)
		if "lifetime" in decoy:
			decoy.set("lifetime", flare_lifetime)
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
	flares_deployed.emit(spawned_decoys, origin)
	return spawned_decoys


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
