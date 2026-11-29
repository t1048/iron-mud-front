class_name PartHitbox
extends Area3D

signal hit_received(part_name: String, final_damage: float)

@export_enum("torso", "legs", "arms") var part_name: String = PartDamageComponent.PART_TORSO
@export var damage_multiplier: float = 1.0
@export var damage_component_path: NodePath = NodePath()

var damage_component: PartDamageComponent = null


func _ready() -> void:
	if damage_component == null:
		damage_component = _resolve_damage_component()


func set_damage_component(component: PartDamageComponent) -> void:
	damage_component = component


func get_damage_component() -> PartDamageComponent:
	if damage_component != null and is_instance_valid(damage_component):
		return damage_component
	damage_component = _resolve_damage_component()
	return damage_component


func receive_hit(damage: float) -> float:
	if damage <= 0.0:
		return 0.0
	var comp: PartDamageComponent = get_damage_component()
	if comp == null:
		return 0.0
	var final_damage: float = damage * maxf(damage_multiplier, 0.0)
	if final_damage <= 0.0:
		return 0.0
	var applied: float = comp.apply_damage(part_name, final_damage)
	hit_received.emit(part_name, applied)
	return applied


func _resolve_damage_component() -> PartDamageComponent:
	if not damage_component_path.is_empty():
		var target: Node = get_node_or_null(damage_component_path)
		if target is PartDamageComponent:
			return target as PartDamageComponent

	var current: Node = get_parent()
	while current != null:
		if current is PartDamageComponent:
			return current as PartDamageComponent
		var direct: Node = current.get_node_or_null("PartDamageComponent")
		if direct is PartDamageComponent:
			return direct as PartDamageComponent
		for child: Node in current.get_children():
			if child is PartDamageComponent:
				return child as PartDamageComponent
		current = current.get_parent()
	return null
