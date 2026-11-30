class_name JavelinMissile
extends Node3D

signal phase_changed(new_phase: String)
signal diverted_to_flare(flare: Node3D)
signal detonated(hit_pos: Vector3, direct_target: Node, affected_nodes: Array)

enum FlightPhase {
	CLIMB,
	APEX,
	DIVE,
}

const IMPACT_VFX_SCENE: PackedScene = preload("res://scenes/vfx/ImpactVFX.tscn")

@export var climb_speed: float = 36.0
@export var apex_speed: float = 30.0
@export var dive_speed: float = 58.0
@export var apex_height_offset: float = 22.0
@export var min_climb_time: float = 0.55
@export var apex_duration: float = 0.22
@export var turn_rate_rad: float = 6.5
@export var direct_damage: float = 100.0
@export var turret_damage_multiplier: float = 2.6
@export var splash_damage: float = 35.0
@export var splash_radius: float = 5.5
@export var proximity_detonate_radius: float = 2.3
@export var flare_distraction_radius: float = 30.0
@export var max_lifetime: float = 12.0
@export var team_id: int = -1

var owner_body: Node = null
var target_node: Node3D = null
var original_target: Node3D = null
var last_known_target_pos: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO
var phase: FlightPhase = FlightPhase.CLIMB
var is_diverted: bool = false
var peak_altitude: float = 0.0

var _age: float = 0.0
var _phase_time: float = 0.0
var _launch_pos: Vector3 = Vector3.ZERO
var _apex_altitude: float = 24.0
var _has_detonated: bool = false
var _exclude_rids: Array[RID] = []
var _exclude_rids_dirty: bool = true


func _ready() -> void:
	if not is_in_group("incoming_missiles"):
		add_to_group("incoming_missiles")
	_launch_pos = global_position if is_inside_tree() else position
	peak_altitude = _launch_pos.y
	if target_node != null and is_instance_valid(target_node):
		original_target = target_node
		last_known_target_pos = _get_target_aim_position(target_node)
	_compute_apex_altitude()
	if velocity.length_squared() < 0.01:
		velocity = _compute_initial_climb_velocity()
	_orient_to_velocity()
	_notify_target_warning()


func launch_toward(target: Node3D, launcher_owner: Node, launcher_team: int, damage_override: float = -1.0) -> void:
	owner_body = launcher_owner
	team_id = launcher_team
	target_node = target
	original_target = target
	_exclude_rids_dirty = true
	if damage_override > 0.0:
		direct_damage = damage_override
	_launch_pos = global_position if is_inside_tree() else position
	peak_altitude = _launch_pos.y
	if target_node != null and is_instance_valid(target_node):
		last_known_target_pos = _get_target_aim_position(target_node)
	_compute_apex_altitude()
	phase = FlightPhase.CLIMB
	_phase_time = 0.0
	velocity = _compute_initial_climb_velocity()
	_orient_to_velocity()
	_notify_target_warning()


func _physics_process(delta: float) -> void:
	step_flight(delta)


func step_flight(delta: float) -> void:
	if _has_detonated:
		return
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return

	_age += dt
	_phase_time += dt
	if _age >= max_lifetime:
		_detonate(global_position if is_inside_tree() else position, null)
		return

	_check_flare_decoy()

	if target_node != null and is_instance_valid(target_node):
		last_known_target_pos = _get_target_aim_position(target_node)

	var current_pos: Vector3 = global_position if is_inside_tree() else position
	peak_altitude = maxf(peak_altitude, current_pos.y)

	_update_phase_and_steering(current_pos, dt)

	var next_pos: Vector3 = current_pos + velocity * dt

	# Check proximity detonation against current target
	if target_node != null and is_instance_valid(target_node):
		var target_pos: Vector3 = _get_target_aim_position(target_node)
		var closest_on_seg: Vector3 = _closest_point_on_segment(current_pos, next_pos, target_pos)
		if closest_on_seg.distance_to(target_pos) <= proximity_detonate_radius:
			_detonate(closest_on_seg, target_node)
			return

	# Raycast collision during dive (or if descending into terrain/obstacles)
	if is_inside_tree() and (phase == FlightPhase.DIVE or _age > 0.35):
		var world_3d: World3D = get_world_3d()
		if world_3d != null and world_3d.direct_space_state != null:
			if _exclude_rids_dirty:
				_rebuild_exclude_rids()
			var query := PhysicsRayQueryParameters3D.create(current_pos, next_pos)
			query.collide_with_bodies = true
			query.collide_with_areas = false
			if not _exclude_rids.is_empty():
				query.exclude = _exclude_rids
			var hit: Dictionary = world_3d.direct_space_state.intersect_ray(query)
			if not hit.is_empty():
				var hit_pos: Vector3 = hit.get("position", next_pos)
				var collider: Object = hit.get("collider", null)
				var hit_node: Node = collider as Node if collider is Node else null
				_detonate(hit_pos, hit_node)
				return

	# Ground plane fallback when diving
	if phase == FlightPhase.DIVE and next_pos.y <= 0.15:
		next_pos.y = 0.15
		_detonate(next_pos, target_node if (target_node != null and is_instance_valid(target_node) and next_pos.distance_to(last_known_target_pos) <= splash_radius) else null)
		return

	if is_inside_tree():
		global_position = next_pos
	else:
		position = next_pos
	peak_altitude = maxf(peak_altitude, next_pos.y)
	_orient_to_velocity()


func get_phase_name() -> String:
	match phase:
		FlightPhase.CLIMB:
			return "CLIMB"
		FlightPhase.APEX:
			return "APEX"
		FlightPhase.DIVE:
			return "DIVE"
	return "CLIMB"


func is_active() -> bool:
	return not _has_detonated


func is_targeting(node: Node) -> bool:
	if _has_detonated or node == null or not is_instance_valid(node):
		return false
	if is_diverted:
		return false
	return target_node == node


func get_distance_to_target() -> float:
	var pos: Vector3 = global_position if is_inside_tree() else position
	return pos.distance_to(last_known_target_pos)


func _compute_apex_altitude() -> void:
	var target_y: float = last_known_target_pos.y
	_apex_altitude = maxf(_launch_pos.y + apex_height_offset * 0.85, target_y + apex_height_offset)


func _compute_initial_climb_velocity() -> Vector3:
	var to_target: Vector3 = last_known_target_pos - _launch_pos
	var horiz := Vector3(to_target.x, 0.0, to_target.z)
	if horiz.length_squared() < 0.001:
		horiz = -global_basis.z if is_inside_tree() else Vector3.FORWARD
		horiz.y = 0.0
	if horiz.length_squared() < 0.001:
		horiz = Vector3.FORWARD
	horiz = horiz.normalized()
	# Launch steeply upward at ~55 degrees for classic Javelin lofted arc
	var climb_dir: Vector3 = (horiz * 0.58 + Vector3.UP * 0.82).normalized()
	return climb_dir * climb_speed


func _update_phase_and_steering(current_pos: Vector3, dt: float) -> void:
	var to_target: Vector3 = last_known_target_pos - current_pos
	var horiz_to_target := Vector3(to_target.x, 0.0, to_target.z)
	var horiz_dist: float = horiz_to_target.length()
	var horiz_dir: Vector3 = horiz_to_target / horiz_dist if horiz_dist > 0.001 else Vector3.FORWARD

	match phase:
		FlightPhase.CLIMB:
			var desired_dir: Vector3 = (horiz_dir * 0.56 + Vector3.UP * 0.83).normalized()
			var current_dir: Vector3 = velocity.normalized() if velocity.length_squared() > 0.001 else desired_dir
			var next_dir: Vector3 = current_dir.slerp(desired_dir, clampf(turn_rate_rad * dt, 0.0, 1.0)).normalized()
			velocity = next_dir * climb_speed

			var reached_apex: bool = current_pos.y >= _apex_altitude
			var close_horiz_climb: bool = _phase_time >= min_climb_time and horiz_dist <= 10.0 and current_pos.y >= last_known_target_pos.y + 10.0
			if reached_apex or close_horiz_climb or _phase_time >= 1.65:
				phase = FlightPhase.APEX
				_phase_time = 0.0
				phase_changed.emit("APEX")

		FlightPhase.APEX:
			var dive_aim: Vector3 = (last_known_target_pos + Vector3(0.0, 1.2, 0.0) - current_pos).normalized()
			var current_dir: Vector3 = velocity.normalized() if velocity.length_squared() > 0.001 else dive_aim
			var next_dir: Vector3 = current_dir.slerp(dive_aim, clampf(turn_rate_rad * 1.4 * dt, 0.0, 1.0)).normalized()
			velocity = next_dir * apex_speed
			if _phase_time >= apex_duration or next_dir.y < -0.25:
				phase = FlightPhase.DIVE
				_phase_time = 0.0
				phase_changed.emit("DIVE")

		FlightPhase.DIVE:
			var aim_point: Vector3 = last_known_target_pos
			var desired_dir: Vector3 = (aim_point - current_pos).normalized()
			var current_dir: Vector3 = velocity.normalized() if velocity.length_squared() > 0.001 else desired_dir
			var next_dir: Vector3 = current_dir.slerp(desired_dir, clampf(turn_rate_rad * 2.2 * dt, 0.0, 1.0)).normalized()
			velocity = next_dir * dive_speed


func _check_flare_decoy() -> void:
	if is_diverted or not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return

	# Only active flare/chaff decoys distract incoming missiles (optical smoke does not)
	var flares: Array = tree.get_nodes_in_group("flare_decoy")
	if flares.is_empty():
		return

	var missile_pos: Vector3 = global_position
	var best_flare: Node3D = null
	var best_score: float = INF

	for node in flares:
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var flare: Node3D = node as Node3D
		if flare.has_method("is_active_decoy") and not bool(flare.call("is_active_decoy")):
			continue
		# Ignore friendly flares launched by the shooter's own team
		if team_id >= 0 and "team_id" in flare:
			var f_team: int = int(flare.get("team_id"))
			if f_team >= 0 and f_team == team_id:
				continue

		var f_pos: Vector3 = flare.global_position if flare.is_inside_tree() else flare.position
		var dist_to_missile: float = missile_pos.distance_to(f_pos)
		var dist_to_target: float = last_known_target_pos.distance_to(f_pos)
		var flare_radius: float = flare_distraction_radius
		if "decoy_radius" in flare:
			flare_radius = maxf(flare_radius, float(flare.get("decoy_radius")))

		if dist_to_target <= flare_radius or dist_to_missile <= flare_radius:
			var score: float = minf(dist_to_target, dist_to_missile)
			if score < best_score:
				best_score = score
				best_flare = flare

	if best_flare != null:
		is_diverted = true
		target_node = best_flare
		last_known_target_pos = best_flare.global_position if best_flare.is_inside_tree() else best_flare.position
		diverted_to_flare.emit(best_flare)


func _detonate(hit_pos: Vector3, direct_target: Node) -> void:
	if _has_detonated:
		return
	_has_detonated = true
	if is_in_group("incoming_missiles"):
		remove_from_group("incoming_missiles")

	if is_inside_tree():
		global_position = hit_pos
	else:
		position = hit_pos

	var affected: Array = []

	# Direct hit damage (skip if we only hit a flare/smoke decoy)
	if direct_target != null and is_instance_valid(direct_target) and not direct_target.is_in_group("flare_decoy") and not direct_target.is_in_group("disruptor_smoke"):
		if not _is_same_team(direct_target):
			if _apply_damage_to_node(direct_target, direct_damage, true, hit_pos):
				affected.append(direct_target)

	# Splash damage in radius
	if is_inside_tree() and splash_radius > 0.0 and splash_damage > 0.0:
		var tree: SceneTree = get_tree()
		if tree != null:
			var candidates: Array = []
			for grp in ["lockable_target", "mechs", "defense_turret", "base_cores", "destructible_barricades", "recon_sensors"]:
				for n in tree.get_nodes_in_group(grp):
					if not candidates.has(n):
						candidates.append(n)
			for cand in candidates:
				if cand == null or not is_instance_valid(cand) or affected.has(cand):
					continue
				if not (cand is Node3D):
					continue
				if _is_same_team(cand):
					continue
				var c_pos: Vector3 = _get_target_aim_position(cand as Node3D)
				var dist: float = hit_pos.distance_to(c_pos)
				if dist <= splash_radius:
					var falloff: float = clampf(1.0 - (dist / splash_radius) * 0.7, 0.25, 1.0)
					if _apply_damage_to_node(cand, splash_damage * falloff, false, hit_pos):
						affected.append(cand)

	_spawn_explosion_vfx(hit_pos)
	_play_explosion_audio(hit_pos)
	detonated.emit(hit_pos, direct_target, affected)
	queue_free()


func _apply_damage_to_node(node: Node, amount: float, is_direct: bool, hit_pos: Vector3 = Vector3.ZERO) -> bool:
	if node == null or not is_instance_valid(node) or amount <= 0.0:
		return false

	# DefenseTurret contract: take_damage(amount, attacker)
	if node.is_in_group("defense_turret") and node.has_method("take_damage"):
		var mult: float = turret_damage_multiplier if is_direct else 1.15
		node.call("take_damage", amount * mult, owner_body)
		return true

	# BaseCore
	if node is BaseCore:
		(node as BaseCore).receive_hit(amount)
		return true
	if node.get_parent() is BaseCore:
		(node.get_parent() as BaseCore).receive_hit(amount)
		return true

	# MechBase (top-attack roof hit primarily damages torso + secondary arm/leg splash)
	if node.has_method("apply_part_damage"):
		node.call("apply_part_damage", PartDamageComponent.PART_TORSO, amount)
		if is_direct:
			node.call("apply_part_damage", PartDamageComponent.PART_ARMS, amount * 0.25)
		if node.has_method("record_combat_impact"):
			node.call("record_combat_impact", PartDamageComponent.PART_TORSO, amount, hit_pos)
		return true

	if node.has_method("take_damage"):
		node.call("take_damage", amount, owner_body)
		return true
	if node.has_method("receive_hit"):
		node.call("receive_hit", amount)
		return true
	if node.has_method("apply_damage"):
		node.call("apply_damage", amount)
		return true
	return false


func _is_same_team(node: Node) -> bool:
	if team_id < 0 or node == null:
		return false
	var cur: Node = node
	while cur != null:
		if "team_id" in cur:
			return int(cur.get("team_id")) == team_id
		cur = cur.get_parent()
	return false


func _notify_target_warning() -> void:
	if target_node == null or not is_instance_valid(target_node):
		return
	var gadget_node: Node = target_node.get_node_or_null("GadgetLoadout")
	if gadget_node != null and gadget_node.has_method("notify_incoming_missile"):
		gadget_node.call("notify_incoming_missile", self)


func _get_target_aim_position(target: Node3D) -> Vector3:
	if target == null or not is_instance_valid(target):
		return last_known_target_pos
	var base_pos: Vector3 = target.global_position if target.is_inside_tree() else target.position
	if target.is_in_group("flare_decoy"):
		return base_pos
	return base_pos + Vector3(0.0, 2.0, 0.0)


func _orient_to_velocity() -> void:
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


func _closest_point_on_segment(a: Vector3, b: Vector3, p: Vector3) -> Vector3:
	var ab: Vector3 = b - a
	var len_sq: float = ab.length_squared()
	if len_sq < 0.00001:
		return a
	var t: float = clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return a + ab * t


func _spawn_explosion_vfx(hit_pos: Vector3) -> void:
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
		vfx_3d.scale = Vector3(2.4, 2.4, 2.4)
		if vfx_3d.has_method("configure_surface_normal"):
			vfx_3d.call("configure_surface_normal", Vector3.UP)
	else:
		vfx_node.free()


func _play_explosion_audio(hit_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_gunshot"):
			node.call("play_gunshot", "smoothbore_cannon", hit_pos)
		if node.has_method("play_impact"):
			node.call("play_impact", hit_pos, true)


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()
