class_name JavelinLauncher
extends Node3D

signal lock_started(target: Node3D)
signal lock_acquired(target: Node3D)
signal lock_lost()
signal missile_fired(missile: JavelinMissile, target: Node3D)

const JAVELIN_MISSILE_SCENE: PackedScene = preload("res://scenes/weapons/JavelinMissile.tscn")

@export var max_ammo: int = 1
@export var reload_cooldown: float = 16.0
@export var inter_shot_cooldown: float = 2.2
@export var lock_time: float = 1.0
@export var max_lock_range: float = 150.0
@export var lock_cone_deg: float = 20.0
@export var missile_damage: float = 165.0
@export var missile_scene: PackedScene = JAVELIN_MISSILE_SCENE

var current_ammo: int = 1
var cooldown_remaining: float = 0.0
var is_reloading: bool = false
var locked_target: Node3D = null
var lock_progress: float = 0.0
var is_player_controlled: bool = false

var _owner_body: Node = null
var _lock_beep_timer: float = 0.0
var _announced_lock_complete: bool = false


func _ready() -> void:
	current_ammo = clampi(current_ammo, 0, maxi(1, max_ammo))


func configure(ammo_capacity: int, damage_value: float, reload_sec: float = 16.0) -> void:
	max_ammo = maxi(1, ammo_capacity)
	current_ammo = max_ammo
	missile_damage = maxf(10.0, damage_value)
	reload_cooldown = maxf(1.0, reload_sec)
	cooldown_remaining = 0.0
	is_reloading = false


func set_owner_body(body: Node) -> void:
	_owner_body = body


func update_launcher(delta: float, aim_origin: Vector3, aim_direction: Vector3) -> void:
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return

	if cooldown_remaining > 0.0:
		cooldown_remaining = maxf(0.0, cooldown_remaining - dt)
		if cooldown_remaining <= 0.0 and is_reloading:
			is_reloading = false
			current_ammo = max_ammo

	if current_ammo <= 0:
		_clear_lock()
		return

	_update_passive_lock(dt, aim_origin, aim_direction)


func is_lock_ready() -> bool:
	return locked_target != null and is_instance_valid(locked_target) and lock_progress >= 1.0 and _is_target_valid(locked_target)


func can_fire() -> bool:
	return current_ammo > 0 and cooldown_remaining <= 0.0 and is_lock_ready()


func get_unavailable_reason() -> String:
	if is_reloading or (current_ammo <= 0 and cooldown_remaining > 0.0):
		return "RELOAD %.1fs" % cooldown_remaining
	if current_ammo <= 0:
		return "NO AMMO"
	if cooldown_remaining > 0.0:
		return "CD %.1fs" % cooldown_remaining
	if locked_target == null or not is_instance_valid(locked_target):
		return "NO LOCK"
	if lock_progress < 1.0:
		return "LOCK %d%%" % int(round(lock_progress * 100.0))
	return "LOCKED"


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
		is_reloading = true
		cooldown_remaining = reload_cooldown
		_clear_lock()
	else:
		cooldown_remaining = inter_shot_cooldown
		# Reset partial lock for follow-up shot
		lock_progress = 0.0
		_announced_lock_complete = false

	_play_launch_audio(spawn_pos)
	missile_fired.emit(missile, target)
	return missile


func get_lock_state() -> Dictionary:
	var valid_target: Node3D = locked_target if (locked_target != null and is_instance_valid(locked_target)) else null
	return {
		"lock_target": valid_target,
		"lock_target_name": _get_target_display_name(valid_target),
		"lock_progress": lock_progress if valid_target != null else 0.0,
		"lock_ready": is_lock_ready(),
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
		"can_fire": can_fire(),
		"status_text": get_unavailable_reason(),
	}


func _update_passive_lock(dt: float, aim_origin: Vector3, aim_direction: Vector3) -> void:
	var candidate: Node3D = _find_best_lock_target(aim_origin, aim_direction)
	if candidate == null:
		_clear_lock()
		return

	if candidate != locked_target:
		locked_target = candidate
		lock_progress = 0.0
		_lock_beep_timer = 0.0
		_announced_lock_complete = false
		lock_started.emit(locked_target)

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


func _find_best_lock_target(aim_origin: Vector3, aim_direction: Vector3) -> Node3D:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null

	var dir_norm: Vector3 = aim_direction.normalized() if aim_direction.length_squared() > 0.0001 else Vector3.FORWARD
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
		var target_pos: Vector3 = (cand.global_position if cand.is_inside_tree() else cand.position) + Vector3(0.0, 1.8, 0.0)
		var to_cand: Vector3 = target_pos - aim_origin
		var dist: float = to_cand.length()
		if dist < 2.0 or dist > max_lock_range:
			continue
		var alignment: float = (to_cand / dist).dot(dir_norm)
		if alignment < min_dot:
			continue
		# Slight stickiness bonus for currently tracked target
		var score: float = alignment + (0.04 if cand == locked_target else 0.0) - (dist / max_lock_range) * 0.05
		if score > best_score:
			best_score = score
			best_target = cand

	return best_target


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
