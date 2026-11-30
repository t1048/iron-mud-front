class_name BallisticProjectile
extends Node3D

signal impacted(hit_pos: Vector3, hit_normal: Vector3, collider: Object)

const IMPACT_VFX_SCENE: PackedScene = preload("res://scenes/vfx/ImpactVFX.tscn")

@export var velocity: Vector3 = Vector3.ZERO
@export var gravity: float = 9.8
@export var damage: float = 15.0
@export var max_lifetime: float = 4.0
@export var team_id: int = -1

var owner_body: Node = null:
	set(value):
		owner_body = value
		_exclude_rids_dirty = true
		if team_id < 0 and owner_body != null and "team_id" in owner_body:
			team_id = int(owner_body.get("team_id"))

var _age: float = 0.0
var _has_impacted: bool = false
var _exclude_rids: Array[RID] = []
var _exclude_rids_dirty: bool = true


func _ready() -> void:
	orient_to_velocity()


func orient_to_velocity() -> void:
	if velocity.length_squared() < 0.0001:
		return
	var forward: Vector3 = velocity.normalized()
	var ref_up: Vector3 = Vector3.UP if absf(forward.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var x_axis: Vector3 = forward.cross(ref_up).normalized()
	var y_axis: Vector3 = x_axis.cross(forward).normalized()
	var oriented_basis: Basis = Basis(x_axis, y_axis, -forward)
	if is_inside_tree():
		global_basis = oriented_basis
	else:
		basis = oriented_basis


func _physics_process(delta: float) -> void:
	if _has_impacted:
		return

	_age += delta
	if _age >= max_lifetime:
		queue_free()
		return

	velocity.y -= gravity * delta

	var from_pos: Vector3 = global_position if is_inside_tree() else position
	var to_pos: Vector3 = from_pos + velocity * delta

	if is_inside_tree():
		var world_3d: World3D = get_world_3d()
		if world_3d != null:
			var space_state: PhysicsDirectSpaceState3D = world_3d.direct_space_state
			if space_state != null:
				if _exclude_rids_dirty:
					_rebuild_exclude_rids()
				var hit_result: Dictionary = _raycast_impact(space_state, from_pos, to_pos)
				if not hit_result.is_empty():
					var hit_pos: Vector3 = hit_result["position"]
					var hit_normal: Vector3 = hit_result["normal"]
					var collider: Object = hit_result["collider"]
					_handle_impact(hit_pos, hit_normal, collider)
					return

	if is_inside_tree():
		global_position = to_pos
	else:
		position = to_pos
	orient_to_velocity()


func _rebuild_exclude_rids() -> void:
	_exclude_rids.clear()
	_exclude_rids_dirty = false
	if owner_body == null or not is_instance_valid(owner_body):
		return
	if owner_body is CollisionObject3D:
		_exclude_rids.append((owner_body as CollisionObject3D).get_rid())
	for child: Node in owner_body.find_children("", "CollisionObject3D", true, false):
		if child is CollisionObject3D:
			var rid: RID = (child as CollisionObject3D).get_rid()
			if not _exclude_rids.has(rid):
				_exclude_rids.append(rid)


func _raycast_impact(
	space_state: PhysicsDirectSpaceState3D,
	from_pos: Vector3,
	to_pos: Vector3
) -> Dictionary:
	var hitbox_result: Dictionary = _raycast_part_hitbox(space_state, from_pos, to_pos)

	var body_query := PhysicsRayQueryParameters3D.create(from_pos, to_pos)
	body_query.collide_with_areas = false
	body_query.collide_with_bodies = true
	if not _exclude_rids.is_empty():
		body_query.exclude = _exclude_rids
	var body_result: Dictionary = space_state.intersect_ray(body_query)

	if hitbox_result.is_empty():
		return body_result
	if body_result.is_empty():
		return hitbox_result

	var hitbox_dist: float = from_pos.distance_to(hitbox_result["position"])
	var body_dist: float = from_pos.distance_to(body_result["position"])
	# Prefer PartHitbox when it is at or just behind a mech's outer capsule collider.
	if hitbox_dist <= body_dist + 0.45:
		return hitbox_result
	return body_result


func _raycast_part_hitbox(
	space_state: PhysicsDirectSpaceState3D,
	from_pos: Vector3,
	to_pos: Vector3
) -> Dictionary:
	var excluded: Array[RID] = _exclude_rids.duplicate()
	for _attempt in range(8):
		var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos)
		query.collide_with_areas = true
		query.collide_with_bodies = false
		query.hit_from_inside = true
		if not excluded.is_empty():
			query.exclude = excluded

		var result: Dictionary = space_state.intersect_ray(query)
		if result.is_empty():
			return {}

		var collider: Object = result.get("collider", null)
		if collider is PartHitbox:
			var hitbox: PartHitbox = collider as PartHitbox
			if not _is_same_team_node(hitbox):
				return result
		elif collider is Area3D:
			var area_parent: Node = (collider as Area3D).get_parent()
			if area_parent is BaseCore and not _is_same_team_node(area_parent):
				return result

		if collider is CollisionObject3D:
			var rid: RID = (collider as CollisionObject3D).get_rid()
			if not excluded.has(rid):
				excluded.append(rid)
				continue
		break
	return {}


func _is_same_team_node(node: Node) -> bool:
	if team_id < 0 or node == null:
		return false
	var current: Node = node
	while current != null:
		if "team_id" in current:
			return int(current.get("team_id")) == team_id
		current = current.get_parent()
	return false


func _apply_impact_damage(collider: Object, hit_pos: Vector3 = Vector3.ZERO) -> void:
	if collider == null or damage <= 0.0:
		return
	if collider is PartHitbox:
		var hitbox: PartHitbox = collider as PartHitbox
		if not _is_same_team_node(hitbox):
			hitbox.receive_hit(damage)
			_notify_impact_weathering(hitbox, hitbox.part_name, damage, hit_pos)
		return
	if collider is BaseCore:
		var core: BaseCore = collider as BaseCore
		if not _is_same_team_node(core):
			core.receive_hit(damage)
		return
	if collider is Node:
		var node: Node = collider as Node
		if node.get_parent() is BaseCore:
			var parent_core: BaseCore = node.get_parent() as BaseCore
			if not _is_same_team_node(parent_core):
				parent_core.receive_hit(damage)
			return
		if not _is_same_team_node(node):
			if node.has_method("apply_part_damage"):
				node.call("apply_part_damage", PartDamageComponent.PART_TORSO, damage)
				_notify_impact_weathering(node, PartDamageComponent.PART_TORSO, damage, hit_pos)
			elif node.has_method("receive_hit"):
				node.call("receive_hit", damage)
			elif node.has_method("apply_damage"):
				node.call("apply_damage", damage)


func _notify_impact_weathering(node: Node, part_name: String, impact_damage: float, hit_pos: Vector3) -> void:
	var cur: Node = node
	while cur != null:
		if cur.has_method("record_combat_impact"):
			cur.call("record_combat_impact", part_name, impact_damage, hit_pos)
			return
		cur = cur.get_parent()


func _handle_impact(hit_pos: Vector3, hit_normal: Vector3, collider: Object) -> void:
	_has_impacted = true
	if is_inside_tree():
		global_position = hit_pos
	else:
		position = hit_pos
	_apply_impact_damage(collider, hit_pos)
	_spawn_impact_vfx(hit_pos, hit_normal)
	_notify_audio_impact(hit_pos, collider)
	impacted.emit(hit_pos, hit_normal, collider)
	queue_free()


func _notify_audio_impact(hit_pos: Vector3, collider: Object) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var is_metal: bool = _is_metal_collider(collider)
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_impact"):
			node.call("play_impact", hit_pos, is_metal)


func _is_metal_collider(collider: Object) -> bool:
	if collider == null:
		return false
	if collider is PartHitbox or collider is BaseCore:
		return true
	if collider is Node:
		var node: Node = collider as Node
		if node.get_parent() is BaseCore:
			return true
		if node is CharacterBody3D:
			return true
		if "mech_type" in node or node.has_method("apply_part_damage") or node.has_method("receive_hit"):
			return true
	return false


func _spawn_impact_vfx(hit_pos: Vector3, hit_normal: Vector3) -> void:
	if IMPACT_VFX_SCENE == null:
		return
	var parent_node: Node = _get_spawn_parent()
	if parent_node == null:
		return
	var vfx_node: Node = IMPACT_VFX_SCENE.instantiate()
	if vfx_node is Node3D:
		var vfx_3d: Node3D = vfx_node as Node3D
		parent_node.add_child(vfx_3d)
		if vfx_3d.is_inside_tree():
			vfx_3d.global_position = hit_pos
		else:
			vfx_3d.position = hit_pos
		if vfx_3d.has_method("configure_surface_normal"):
			vfx_3d.call("configure_surface_normal", hit_normal)
	else:
		vfx_node.free()


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()
