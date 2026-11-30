class_name JavelinLauncher
extends Node3D

signal lock_started(target: Node3D)
signal lock_acquired(target: Node3D)
signal lock_lost()
signal missile_fired(missile: JavelinMissile, target: Node3D)

const JAVELIN_MISSILE_SCENE: PackedScene = preload("res://scenes/weapons/JavelinMissile.tscn")

@export var max_ammo: int = 2
@export var auto_reload: bool = false
@export var reload_cooldown: float = 16.0
@export var inter_shot_cooldown: float = 3.0
@export var lock_time: float = 2.0
@export var los_grace_time: float = 0.4
@export var max_lock_range: float = 110.0
@export var lock_cone_deg: float = 16.0
@export var missile_damage: float = 100.0
@export var missile_scene: PackedScene = JAVELIN_MISSILE_SCENE

var current_ammo: int = 2
var cooldown_remaining: float = 0.0
var is_reloading: bool = false
var locked_target: Node3D = null
var lock_progress: float = 0.0
var is_player_controlled: bool = false
var is_locking_active: bool = false

var _owner_body: Node = null
var _lock_beep_timer: float = 0.0
var _announced_lock_complete: bool = false
var _los_lost_timer: float = 0.0
var _exclude_rids: Array[RID] = []
var _exclude_rids_dirty: bool = true


func _ready() -> void:
	current_ammo = clampi(current_ammo, 0, maxi(1, max_ammo))


func configure(ammo_capacity: int, damage_value: float, reload_sec: float = 16.0, enable_auto_reload: bool = false) -> void:
	max_ammo = maxi(1, ammo_capacity)
	current_ammo = max_ammo
	missile_damage = maxf(10.0, damage_value)
	reload_cooldown = maxf(1.0, reload_sec)
	auto_reload = enable_auto_reload
	cooldown_remaining = 0.0
	is_reloading = false


func set_owner_body(body: Node) -> void:
	_owner_body = body
	_exclude_rids_dirty = true


func update_launcher(delta: float, aim_origin: Vector3, aim_direction: Vector3, is_lock_held: bool = false) -> void:
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return

	if cooldown_remaining > 0.0:
		cooldown_remaining = maxf(0.0, cooldown_remaining - dt)
		if cooldown_remaining <= 0.0 and is_reloading:
			is_reloading = false
			if auto_reload:
				current_ammo = max_ammo

	is_locking_active = is_lock_held and current_ammo > 0 and cooldown_remaining <= 0.0
	if not is_locking_active:
		_clear_lock()
		return

	_update_active_lock(dt, aim_origin, aim_direction)


func is_lock_ready() -> bool:
	return locked_target != null and is_instance_valid(locked_target) and lock_progress >= 1.0 and _is_target_valid(locked_target)


func can_fire() -> bool:
	return current_ammo > 0 and cooldown_remaining <= 0.0 and is_lock_ready()


func get_unavailable_reason() -> String:
	if is_reloading or (auto_reload and current_ammo <= 0 and cooldown_remaining > 0.0):
		return "RELOAD %.1fs" % cooldown_remaining
	if current_ammo <= 0:
		return "RESUPPLY"
	if cooldown_remaining > 0.0:
		return "CD %.1fs" % cooldown_remaining
	if locked_target == null or not is_instance_valid(locked_target):
		return "HOLD Q"
	if lock_progress < 1.0:
		return "LOCK %d%%" % int(round(lock_progress * 100.0))
	return "RELEASE Q!"


func resupply(rounds: int = -1) -> int:
	var before: int = current_ammo
	if rounds < 0:
		current_ammo = max_ammo
	else:
		current_ammo = mini(max_ammo, current_ammo + rounds)
	if current_ammo > 0 and is_reloading:
		is_reloading = false
		cooldown_remaining = 0.0
	return current_ammo - before


func fire_javelin() -> JavelinMissile:
	if not can_fire():
		return null

	var target: Node3D = locked_target
	var missile: JavelinMissile = _instantiate_missile()
	if missile == null:
		return null

	var owner_team: int = _get_owner_team()
	var spawn_pos: Vector3 = (global_position if is_inside_tree() else position) + Vector3(0.0, 0.65, 0.0)
	var spawn_parent: Node = _get_spawn_parent()
	if spawn_parent != null:
		spawn_parent.add_child(missile)
		if missile.is_inside_tree():
			missile.global_position = spawn_pos
		else:
			missile.position = spawn_pos
	else:
		missile.position = spawn_pos

	missile.launch_toward(target, _owner_body, owner_team, missile_damage)

	current_ammo = maxi(0, current_ammo - 1)
	if current_ammo <= 0:
		if auto_reload:
			is_reloading = true
			cooldown_remaining = reload_cooldown
		else:
			is_reloading = false
			cooldown_remaining = 0.0
		_clear_lock()
	else:
		cooldown_remaining = inter_shot_cooldown
		_clear_lock()

	_play_launch_audio(spawn_pos)
	missile_fired.emit(missile, target)
	return missile


func cancel_lock() -> void:
	_clear_lock()


func get_lock_state() -> Dictionary:
	var valid_target: Node3D = locked_target if (locked_target != null and is_instance_valid(locked_target)) else null
	return {
		"lock_target": valid_target,
		"lock_target_name": _get_target_display_name(valid_target),
		"lock_progress": lock_progress if valid_target != null else 0.0,
		"lock_ready": is_lock_ready(),
		"is_locking": is_locking_active and valid_target != null,
		"los_occluded": _los_lost_timer > 0.0,
	}


func get_status() -> Dictionary:
	var cd_max: float = reload_cooldown if is_reloading else inter_shot_cooldown
	var cd_ratio: float = clampf(cooldown_remaining / maxf(cd_max, 0.01), 0.0, 1.0) if cooldown_remaining > 0.0 else 0.0
	return {
		"ammo": current_ammo,
		"max_ammo": max_ammo,
		"cooldown_remaining": cooldown_remaining,
		"cooldown_ratio": cd_ratio,
		"is_reloading": is_reloading,
		"lock_progress": lock_progress,
		"lock_ready": is_lock_ready(),
		"is_locking": is_locking_active and locked_target != null and is_instance_valid(locked_target),
		"can_fire": can_fire(),
		"status_text": get_unavailable_reason(),
	}


func _update_active_lock(dt: float, aim_origin: Vector3, aim_direction: Vector3) -> void:
	var dir_norm: Vector3 = aim_direction.normalized() if aim_direction.length_squared() > 0.0001 else Vector3.FORWARD
	var min_dot: float = cos(deg_to_rad(lock_cone_deg))

	# 1. Maintain existing lock if still in cone/range (with 0.4s obstacle grace, instant break on flares)
	if locked_target != null and is_instance_valid(locked_target) and _is_target_valid(locked_target):
		var target_pos: Vector3 = _get_target_aim_point(locked_target)
		var to_cur: Vector3 = target_pos - aim_origin
		var dist: float = to_cur.length()
		var in_cone: bool = dist >= 2.0 and dist <= max_lock_range and (to_cur / maxf(dist, 0.001)).dot(dir_norm) >= min_dot
		if in_cone:
			var los: Dictionary = _check_line_of_sight(aim_origin, locked_target)
			if bool(los.get("flare_blocked", false)):
				# Active flare/chaff decoys immediately break lock
				_clear_lock()
				return
			if not bool(los.get("visible", false)):
				_los_lost_timer += dt
				if _los_lost_timer <= los_grace_time:
					# Brief occlusion grace: hold current lock progress without advancing
					return
				_clear_lock()
			else:
				_los_lost_timer = 0.0
				_advance_lock_progress(dt)
				return
		else:
			_clear_lock()
	elif locked_target != null:
		_clear_lock()

	# 2. Acquire new visible target (strict LOS required to start locking)
	var candidate: Node3D = _find_best_lock_target(aim_origin, dir_norm)
	if candidate == null:
		_clear_lock()
		return

	locked_target = candidate
	lock_progress = 0.0
	_los_lost_timer = 0.0
	_lock_beep_timer = 0.0
	_announced_lock_complete = false
	lock_started.emit(locked_target)
	_advance_lock_progress(dt)


func _advance_lock_progress(dt: float) -> void:
	var step: float = dt / maxf(lock_time, 0.05)
	lock_progress = clampf(lock_progress + step, 0.0, 1.0)

	if lock_progress >= 1.0:
		if not _announced_lock_complete:
			_announced_lock_complete = true
			if is_player_controlled:
				_play_lock_audio(true)
			lock_acquired.emit(locked_target)
	else:
		_lock_beep_timer -= dt
		if _lock_beep_timer <= 0.0:
			_lock_beep_timer = 0.28
			if is_player_controlled:
				_play_lock_audio(false)


func _find_best_lock_target(aim_origin: Vector3, dir_norm: Vector3) -> Node3D:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null

	var min_dot: float = cos(deg_to_rad(lock_cone_deg))

	var pool: Array = []
	for grp in ["lockable_target", "mechs", "defense_turret", "base_cores"]:
		for n in tree.get_nodes_in_group(grp):
			if not pool.has(n):
				pool.append(n)

	var best_target: Node3D = null
	var best_score: float = -INF

	for node in pool:
		if not (node is Node3D):
			continue
		var cand: Node3D = node as Node3D
		if not _is_target_valid(cand):
			continue
		var target_pos: Vector3 = _get_target_aim_point(cand)
		var to_cand: Vector3 = target_pos - aim_origin
		var dist: float = to_cand.length()
		if dist < 2.0 or dist > max_lock_range:
			continue
		var alignment: float = (to_cand / dist).dot(dir_norm)
		if alignment < min_dot:
			continue
		# Must have direct line of sight (not occluded by terrain/buildings or smoke)
		var los: Dictionary = _check_line_of_sight(aim_origin, cand)
		if not bool(los.get("visible", false)):
			continue
		var score: float = alignment - (dist / max_lock_range) * 0.05
		if score > best_score:
			best_score = score
			best_target = cand

	return best_target


func _check_line_of_sight(aim_origin: Vector3, target: Node3D) -> Dictionary:
	var target_pos: Vector3 = _get_target_aim_point(target)

	# 1. Active flare/chaff decoy disruption check (optical smoke does NOT block Javelin lock-on)
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			var owner_team: int = _get_owner_team()
			for flare_node in tree.get_nodes_in_group("flare_decoy"):
				if not (flare_node is Node3D) or not is_instance_valid(flare_node):
					continue
				if flare_node.has_method("is_active_decoy") and not bool(flare_node.call("is_active_decoy")):
					continue
				if owner_team >= 0 and "team_id" in flare_node:
					var f_team: int = int(flare_node.get("team_id"))
					if f_team >= 0 and f_team == owner_team:
						continue
				var flare_3d: Node3D = flare_node as Node3D
				var f_pos: Vector3 = flare_3d.global_position if flare_3d.is_inside_tree() else flare_3d.position
				var flare_radius: float = 24.0
				if "decoy_radius" in flare_node:
					flare_radius = maxf(6.0, float(flare_node.get("decoy_radius")))
				if f_pos.distance_squared_to(target_pos) <= flare_radius * flare_radius:
					return {"visible": false, "flare_blocked": true}

	# 2. Physics raycast check against obstacles/buildings
	if is_inside_tree():
		var world_3d: World3D = get_world_3d()
		if world_3d != null and world_3d.direct_space_state != null:
			if _exclude_rids_dirty:
				_rebuild_exclude_rids()
			var query := PhysicsRayQueryParameters3D.create(aim_origin, target_pos)
			query.collide_with_bodies = true
			query.collide_with_areas = false
			if not _exclude_rids.is_empty():
				query.exclude = _exclude_rids
			var hit: Dictionary = world_3d.direct_space_state.intersect_ray(query)
			if not hit.is_empty():
				var collider: Object = hit.get("collider", null)
				if collider is Node and not _is_node_part_of(collider as Node, target):
					return {"visible": false, "flare_blocked": false}

	return {"visible": true, "flare_blocked": false}


func _is_node_part_of(node: Node, target: Node) -> bool:
	var cur: Node = node
	while cur != null:
		if cur == target:
			return true
		cur = cur.get_parent()
	return false


func _get_target_aim_point(target: Node3D) -> Vector3:
	return (target.global_position if target.is_inside_tree() else target.position) + Vector3(0.0, 1.8, 0.0)


func _rebuild_exclude_rids() -> void:
	_exclude_rids.clear()
	_exclude_rids_dirty = false
	if _owner_body == null or not is_instance_valid(_owner_body):
		return
	if _owner_body is CollisionObject3D:
		_exclude_rids.append((_owner_body as CollisionObject3D).get_rid())
	for child: Node in _owner_body.find_children("", "CollisionObject3D", true, false):
		if child is CollisionObject3D:
			var rid: RID = (child as CollisionObject3D).get_rid()
			if not _exclude_rids.has(rid):
				_exclude_rids.append(rid)


func _is_target_valid(cand: Node3D) -> bool:
	if cand == null or not is_instance_valid(cand):
		return false
	if cand == _owner_body:
		return false
	if cand.is_in_group("flare_decoy"):
		return false

	var owner_team: int = _get_owner_team()
	if owner_team >= 0 and "team_id" in cand:
		if int(cand.get("team_id")) == owner_team:
			return false

	# Skip destroyed mechs
	if cand.has_method("get_part_damage_component"):
		var pdc: Variant = cand.call("get_part_damage_component")
		if pdc != null and pdc.has_method("is_destroyed") and bool(pdc.call("is_destroyed")):
			return false
	# Skip non-operational turrets
	if cand.has_method("is_operational") and not bool(cand.call("is_operational")):
		return false
	# Skip destroyed base cores
	if cand.has_method("is_destroyed"):
		if bool(cand.call("is_destroyed")):
			return false
	elif "is_destroyed" in cand:
		var destroyed_val: Variant = cand.get("is_destroyed")
		if destroyed_val is bool and destroyed_val:
			return false

	return true


func _clear_lock() -> void:
	var had_lock: bool = locked_target != null or lock_progress > 0.0
	locked_target = null
	lock_progress = 0.0
	_los_lost_timer = 0.0
	_announced_lock_complete = false
	_lock_beep_timer = 0.0
	if had_lock:
		lock_lost.emit()


func _get_owner_team() -> int:
	if _owner_body != null and is_instance_valid(_owner_body) and "team_id" in _owner_body:
		return int(_owner_body.get("team_id"))
	return -1


func _get_target_display_name(target: Node3D) -> String:
	if target == null or not is_instance_valid(target):
		return ""
	if target.has_method("get_mech_display_name"):
		return str(target.call("get_mech_display_name"))
	if target.is_in_group("defense_turret"):
		return "DEFENSE TURRET"
	if target is BaseCore or target.is_in_group("base_cores"):
		return "ENEMY CORE"
	return target.name


func _instantiate_missile() -> JavelinMissile:
	if missile_scene != null:
		var node: Node = missile_scene.instantiate()
		if node is JavelinMissile:
			return node as JavelinMissile
		node.free()
	return JavelinMissile.new()


func _play_lock_audio(complete: bool) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_javelin_lock"):
			node.call("play_javelin_lock", complete)


func _play_launch_audio(world_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method("play_javelin_launch"):
			node.call("play_javelin_launch", world_pos)


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()
