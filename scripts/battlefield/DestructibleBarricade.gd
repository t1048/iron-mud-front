class_name DestructibleBarricade
extends StaticBody3D

signal barricade_damaged(current_hp: float, max_hp: float)
signal barricade_destroyed(barricade: Node)

const IMPACT_VFX_SCENE: PackedScene = preload("res://scenes/vfx/ImpactVFX.tscn")

@export var max_hp: float = 200.0
@export var damaged_sink_offset: float = 0.16

var current_hp: float = 200.0
var is_destroyed: bool = false

var _initial_position: Vector3 = Vector3.ZERO
var _initial_position_captured: bool = false
var _detail_nodes: Array[Node3D] = []
var _is_damaged_visual: bool = false


func _ready() -> void:
	if not is_in_group("destructible_barricades"):
		add_to_group("destructible_barricades")
	_capture_initial_position()
	current_hp = maxf(max_hp, 1.0)
	is_destroyed = false


func register_detail_node(node: Node3D) -> void:
	if node == null or not is_instance_valid(node):
		return
	if not _detail_nodes.has(node):
		_detail_nodes.append(node)
	node.visible = not is_destroyed


func get_hp_ratio() -> float:
	if max_hp <= 0.0:
		return 0.0
	return clampf(current_hp / max_hp, 0.0, 1.0)


func is_intact() -> bool:
	return not is_destroyed and current_hp > 0.0


func receive_hit(amount: float) -> float:
	return apply_damage(amount)


func take_damage(amount: float, _attacker: Node = null) -> float:
	return apply_damage(amount)


func apply_damage(amount: float) -> float:
	if is_destroyed or amount <= 0.0:
		return 0.0

	_capture_initial_position()
	var prev_hp: float = current_hp
	current_hp = maxf(0.0, current_hp - amount)
	var dealt: float = prev_hp - current_hp
	if dealt <= 0.0:
		return 0.0

	barricade_damaged.emit(current_hp, max_hp)

	if current_hp <= 0.0:
		_destroy()
	elif not _is_damaged_visual and get_hp_ratio() <= 0.5:
		_apply_damaged_visual()

	return dealt


func reset_barricade() -> void:
	_capture_initial_position()
	current_hp = maxf(max_hp, 1.0)
	is_destroyed = false
	_is_damaged_visual = false
	position = _initial_position
	_set_collision_enabled(true)
	_set_visuals_visible(true)


func _capture_initial_position() -> void:
	if not _initial_position_captured:
		_initial_position = position
		_initial_position_captured = true


func _apply_damaged_visual() -> void:
	_is_damaged_visual = true
	position = _initial_position - Vector3(0.0, damaged_sink_offset, 0.0)
	for detail in _detail_nodes:
		if detail != null and is_instance_valid(detail):
			detail.position.y -= damaged_sink_offset


func _destroy() -> void:
	if is_destroyed:
		return
	is_destroyed = true
	_set_collision_enabled(false)
	_set_visuals_visible(false)
	_spawn_destruction_vfx()
	_play_destruction_audio()
	barricade_destroyed.emit(self)


func _set_collision_enabled(enabled: bool) -> void:
	for child in get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).disabled = not enabled


func _set_visuals_visible(vis: bool) -> void:
	for child in get_children():
		if child is MeshInstance3D:
			(child as MeshInstance3D).visible = vis
	for detail in _detail_nodes:
		if detail != null and is_instance_valid(detail):
			detail.visible = vis
			if vis and _initial_position_captured:
				detail.position.y = _initial_position.y


func _spawn_destruction_vfx() -> void:
	if not is_inside_tree() or IMPACT_VFX_SCENE == null:
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var parent_node: Node = tree.current_scene if tree.current_scene != null else tree.root
	if parent_node == null:
		return
	var vfx_node: Node = IMPACT_VFX_SCENE.instantiate()
	if vfx_node is Node3D:
		var vfx_3d := vfx_node as Node3D
		parent_node.add_child(vfx_3d)
		vfx_3d.global_position = global_position + Vector3(0.0, 0.4, 0.0)
		vfx_3d.scale = Vector3(2.8, 2.2, 2.8)
		if vfx_3d.has_method("configure_surface_normal"):
			vfx_3d.call("configure_surface_normal", Vector3.UP)
	else:
		vfx_node.free()


func _play_destruction_audio() -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var pos: Vector3 = global_position
	for node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_impact"):
			node.call("play_impact", pos, false)
