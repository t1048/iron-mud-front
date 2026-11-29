class_name FlareDispenser
extends Node3D

signal flares_deployed(flares: Array, origin: Vector3)

const FLARE_DECOY_SCENE: PackedScene = preload("res://scenes/vfx/FlareDecoy.tscn")

@export var max_charges: int = 3
@export var cooldown_time: float = 12.0
@export var burst_count: int = 6
@export var flare_lifetime: float = 4.5
@export var eject_side_speed: float = 10.5
@export var eject_back_speed: float = 7.5
@export var eject_up_speed: float = 7.2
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
		return "NO FLARES"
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

	var origin: Vector3 = global_position if is_inside_tree() else position
	var basis_ref: Basis = global_basis if is_inside_tree() else basis
	if _owner_body is Node3D and is_instance_valid(_owner_body):
		var owner_3d: Node3D = _owner_body as Node3D
		basis_ref = owner_3d.global_basis if owner_3d.is_inside_tree() else owner_3d.basis

	var right_dir: Vector3 = basis_ref.x.normalized()
	var back_dir: Vector3 = basis_ref.z.normalized()
	var up_dir: Vector3 = Vector3.UP
	var owner_team: int = -1
	if _owner_body != null and is_instance_valid(_owner_body) and "team_id" in _owner_body:
		owner_team = int(_owner_body.get("team_id"))

	var spawn_parent: Node = _get_spawn_parent()
	var spawned_flares: Array = []
	var count: int = maxi(2, burst_count)

	for i in range(count):
		var side_sign: float = -1.0 if (i % 2 == 0) else 1.0
		var tier: float = float(i / 2)
		var fan_ratio: float = 0.72 + tier * 0.24
		var flare: Node3D = _instantiate_flare()
		if flare == null:
			continue

		var spawn_offset: Vector3 = right_dir * (side_sign * 0.95) + back_dir * 0.65 + up_dir * (0.4 + tier * 0.15)
		var spawn_pos: Vector3 = origin + spawn_offset
		var launch_vel: Vector3 = (
			right_dir * (side_sign * eject_side_speed * fan_ratio)
			+ back_dir * (eject_back_speed * (0.85 + tier * 0.22))
			+ up_dir * (eject_up_speed + tier * 1.1)
		)

		if "velocity" in flare:
			flare.set("velocity", launch_vel)
		if "lifetime" in flare:
			flare.set("lifetime", flare_lifetime)
		if "team_id" in flare:
			flare.set("team_id", owner_team)
		if "owner_body" in flare:
			flare.set("owner_body", _owner_body)
		if not flare.is_in_group("flare_decoy"):
			flare.add_to_group("flare_decoy")

		if spawn_parent != null:
			spawn_parent.add_child(flare)
			if flare.is_inside_tree():
				flare.global_position = spawn_pos
			else:
				flare.position = spawn_pos
		else:
			flare.position = spawn_pos

		spawned_flares.append(flare)

	current_charges = maxi(0, current_charges - 1)
	cooldown_remaining = maxf(0.0, cooldown_time)
	_play_flare_audio(origin)
	flares_deployed.emit(spawned_flares, origin)
	return spawned_flares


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


func _play_flare_audio(world_pos: Vector3) -> void:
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
