class_name SmokeLauncher
extends Node3D

signal smoke_launched(cloud: SmokeCloud, spawn_position: Vector3)

const SMOKE_CLOUD_SCENE: PackedScene = preload("res://scenes/vfx/SmokeCloud.tscn")

@export var max_charges: int = 3
@export var cooldown_time: float = 8.0
@export var launch_distance: float = 8.0
@export var smoke_duration: float = 11.0
@export var smoke_radius: float = 6.5
@export var smoke_scene: PackedScene = SMOKE_CLOUD_SCENE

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


func can_fire() -> bool:
	return current_charges > 0 and cooldown_remaining <= 0.0


func resupply(charges: int = -1) -> int:
	var before: int = current_charges
	if charges < 0:
		current_charges = max_charges
	else:
		current_charges = mini(max_charges, current_charges + charges)
	return current_charges - before


func fire_smoke(target_position: Vector3 = Vector3.INF) -> SmokeCloud:
	if not can_fire():
		return null

	var spawn_pos: Vector3 = _resolve_spawn_position(target_position)
	var cloud: SmokeCloud = _instantiate_cloud()
	if cloud == null:
		return null

	cloud.duration = smoke_duration
	cloud.cloud_radius = smoke_radius

	var spawn_parent: Node = _get_spawn_parent()
	if spawn_parent != null:
		spawn_parent.add_child(cloud)
		if cloud.is_inside_tree():
			cloud.global_position = spawn_pos
		else:
			cloud.position = spawn_pos
	else:
		cloud.position = spawn_pos

	current_charges = maxi(0, current_charges - 1)
	cooldown_remaining = maxf(0.0, cooldown_time)
	smoke_launched.emit(cloud, spawn_pos)
	return cloud


func get_status() -> Dictionary:
	return {
		"current_charges": current_charges,
		"max_charges": max_charges,
		"cooldown_remaining": cooldown_remaining,
		"can_fire": can_fire(),
	}


func _resolve_spawn_position(target_position: Vector3) -> Vector3:
	if target_position.is_finite():
		return target_position
	var origin: Vector3 = global_position if is_inside_tree() else position
	var basis_ref: Basis = global_basis if is_inside_tree() else basis
	var forward: Vector3 = (-basis_ref.z).normalized()
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	return origin + forward * launch_distance


func _instantiate_cloud() -> SmokeCloud:
	if smoke_scene != null:
		var node: Node = smoke_scene.instantiate()
		if node is SmokeCloud:
			return node as SmokeCloud
		node.free()
	return SmokeCloud.new()


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()
