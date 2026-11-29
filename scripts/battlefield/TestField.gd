class_name TestField
extends Node3D

@onready var spawn_point: Marker3D = get_node_or_null("SpawnPoint") as Marker3D


func _ready() -> void:
	var targets_root := get_node_or_null("Targets")
	if targets_root != null:
		for child in targets_root.get_children():
			if child is StaticBody3D and not child.is_in_group("shootable_targets"):
				child.add_to_group("shootable_targets")


func get_spawn_transform() -> Transform3D:
	if spawn_point != null:
		return spawn_point.global_transform
	return Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, 18.0))


func get_shootable_targets() -> Array[Node]:
	var result: Array[Node] = []
	var targets_root := get_node_or_null("Targets")
	if targets_root == null:
		return result
	for child in targets_root.get_children():
		if child is StaticBody3D:
			result.append(child)
	return result


func get_supply_repair_zones() -> Array[Node]:
	var result: Array[Node] = []
	for child in get_children():
		if child is SupplyRepairZone or child.is_in_group("supply_repair_zones"):
			result.append(child)
	return result


func get_primary_supply_zone() -> Node:
	var zones := get_supply_repair_zones()
	if not zones.is_empty():
		return zones[0]
	return get_node_or_null("SupplyRepairZone")
