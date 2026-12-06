class_name DefenseTurret
extends StaticBody3D

signal turret_damaged(turret: DefenseTurret, current_hp: float, max_hp: float, attacker: Node)
signal turret_destroyed(turret: DefenseTurret, attacker: Node)
signal turret_rebuilt(turret: DefenseTurret)
signal turret_fired(turret: DefenseTurret, target: Node3D)

const PROJECTILE_SCENE: PackedScene = preload("res://scenes/weapons/BallisticProjectile.tscn")

const COLOR_FRIENDLY := Color(0.22, 0.72, 0.92, 1.0)
const COLOR_ENEMY := Color(0.92, 0.28, 0.16, 1.0)
const COLOR_REBUILDING := Color(0.95, 0.64, 0.12, 1.0)
const COLOR_OFFLINE := Color(0.18, 0.16, 0.15, 1.0)
const SMOKE_CQB_VISIBLE_RANGE: float = 12.0
const TARGET_SCAN_INTERVAL: float = 0.1

@export var team_id: int = 0
@export_enum("autocannon", "heavy_mg", "heavy_cannon") var turret_tier: String = "autocannon"
@export var max_hp: float = 280.0
@export var detection_range: float = 48.0
@export var fire_interval: float = 0.45
@export var projectile_speed: float = 95.0
@export var projectile_damage: float = 14.0
@export var turn_speed_deg: float = 115.0
@export var rebuild_duration: float = 75.0
@export var require_line_of_sight: bool = true
@export var smoke_return_fire_spread_deg: float = 8.5

var current_hp: float = 280.0
var _destroyed: bool = false
var _rebuild_timer: float = 0.0
var _fire_cooldown: float = 0.0
var _current_target: Node3D = null
var _status_material: StandardMaterial3D = null
var _tier_applied: bool = false
var _last_shot_smoke_muzzle_flash: bool = false
var _scan_timer: float = 0.0
var _has_scanned_once: bool = false
var _los_ray_query: PhysicsRayQueryParameters3D = null

@onready var _turret_head: Node3D = get_node_or_null("TurretHead") as Node3D
@onready var _gun_pitch_pivot: Node3D = get_node_or_null("TurretHead/GunPitchPivot") as Node3D
@onready var _muzzle_marker: Marker3D = get_node_or_null("TurretHead/GunPitchPivot/MuzzleMarker") as Marker3D
@onready var _status_beacon: MeshInstance3D = get_node_or_null("TurretHead/StatusBeacon") as MeshInstance3D
@onready var _status_light: OmniLight3D = get_node_or_null("TurretHead/StatusLight") as OmniLight3D


func _ready() -> void:
	add_to_group("defense_turret")
	add_to_group("lockable_target")
	_apply_tier_defaults_if_needed()
	current_hp = maxf(max_hp, 1.0)
	_destroyed = false
	_rebuild_timer = 0.0
	_fire_cooldown = 0.0
	_scan_timer = fmod(float(absi(get_instance_id() % 10)) * (TARGET_SCAN_INTERVAL * 0.1), TARGET_SCAN_INTERVAL)
	_has_scanned_once = false
	_setup_visual_materials()
	_update_visuals()


func _physics_process(delta: float) -> void:
	step_turret(delta)


func is_operational() -> bool:
	return not _destroyed and current_hp > 0.0


func get_hp_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 0.001), 0.0, 1.0)


func get_rebuild_remaining() -> float:
	return maxf(0.0, _rebuild_timer) if _destroyed else 0.0


func get_rebuild_progress() -> float:
	if not _destroyed:
		return 1.0
	if rebuild_duration <= 0.0:
		return 1.0
	return clampf(1.0 - (_rebuild_timer / rebuild_duration), 0.0, 1.0)


func get_current_target() -> Node3D:
	if _current_target != null and not is_instance_valid(_current_target):
		_current_target = null
	return _current_target


func take_damage(amount: float, attacker: Node = null) -> float:
	if _destroyed or amount <= 0.0:
		return 0.0
	var before: float = current_hp
	current_hp = maxf(0.0, current_hp - amount)
	var applied: float = before - current_hp
	if applied > 0.0:
		turret_damaged.emit(self, current_hp, max_hp, attacker)
	if current_hp <= 0.0 and not _destroyed:
		_enter_destroyed_state(attacker)
	else:
		_update_visuals()
	return applied


func receive_hit(damage: float) -> float:
	return take_damage(damage, null)


func apply_damage(amount: float) -> float:
	return take_damage(amount, null)


func apply_part_damage(_part_name: String, amount: float) -> float:
	return take_damage(amount, null)


func force_rebuild() -> void:
	_destroyed = false
	_rebuild_timer = 0.0
	current_hp = maxf(max_hp, 1.0)
	_fire_cooldown = 0.0
	_has_scanned_once = false
	if _gun_pitch_pivot != null:
		_gun_pitch_pivot.rotation.x = 0.0
	_update_visuals()
	turret_rebuilt.emit(self)


func step_turret(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return

	if _destroyed:
		_rebuild_timer = maxf(0.0, _rebuild_timer - dt)
		if _rebuild_timer <= 0.0:
			force_rebuild()
		return

	if _fire_cooldown > 0.0:
		_fire_cooldown = maxf(0.0, _fire_cooldown - dt)

	if _current_target != null and (not is_instance_valid(_current_target) or not _is_hostile_alive_target(_current_target)):
		_current_target = null

	_scan_timer += dt
	if not _has_scanned_once or _scan_timer >= TARGET_SCAN_INTERVAL:
		_scan_timer = fmod(_scan_timer, TARGET_SCAN_INTERVAL)
		_has_scanned_once = true
		_current_target = find_best_target()

	if _current_target == null:
		return

	var aligned: bool = _track_target(_current_target, dt)
	if aligned and _fire_cooldown <= 0.0:
		fire_at_target(_current_target)
		_fire_cooldown = maxf(0.08, fire_interval)


func find_best_target() -> Node3D:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null

	var origin: Vector3 = _get_muzzle_position()
	var max_dist_sq: float = detection_range * detection_range
	var best_node: Node3D = null
	var best_dist_sq: float = INF

	for candidate in tree.get_nodes_in_group("mechs"):
		if not (candidate is Node3D) or not is_instance_valid(candidate):
			continue
		var target_3d := candidate as Node3D
		if not _is_hostile_alive_target(target_3d):
			continue
		var target_pos: Vector3 = _get_target_aim_position(target_3d)
		var dist_sq: float = origin.distance_squared_to(target_pos)
		if dist_sq > max_dist_sq:
			continue
		if require_line_of_sight and not _has_line_of_sight(origin, target_pos, target_3d):
			continue
		if dist_sq < best_dist_sq:
			best_dist_sq = dist_sq
			best_node = target_3d

	return best_node


func fire_at_target(target: Node3D) -> BallisticProjectile:
	if not is_operational() or target == null or not is_instance_valid(target):
		return null
	if PROJECTILE_SCENE == null:
		return null

	var spawn_parent: Node = _get_projectile_parent()
	if spawn_parent == null:
		return null

	var muzzle_pos: Vector3 = _get_muzzle_position()
	var aim_pos: Vector3 = _get_target_aim_position(target)
	var to_target: Vector3 = aim_pos - muzzle_pos
	if to_target.length_squared() < 0.0001:
		return null
	var dir: Vector3 = to_target.normalized()

	var is_smoke_flash_shot: bool = _is_muzzle_flash_only_through_smoke(muzzle_pos, aim_pos, target)
	_last_shot_smoke_muzzle_flash = is_smoke_flash_shot
	if is_smoke_flash_shot and smoke_return_fire_spread_deg > 0.001:
		dir = _apply_spread_to_direction(dir, smoke_return_fire_spread_deg)

	var proj_node: Node = PROJECTILE_SCENE.instantiate()
	if not (proj_node is BallisticProjectile):
		if proj_node != null:
			proj_node.free()
		return null

	var projectile := proj_node as BallisticProjectile
	projectile.owner_body = self
	projectile.team_id = team_id
	projectile.damage = projectile_damage
	projectile.velocity = dir * projectile_speed
	projectile.gravity = 3.5 if turret_tier == "heavy_cannon" else 4.5
	projectile.max_lifetime = clampf((detection_range / maxf(projectile_speed, 10.0)) * 1.5, 1.2, 4.0)

	spawn_parent.add_child(projectile)
	if projectile.is_inside_tree():
		projectile.global_position = muzzle_pos
	else:
		projectile.position = muzzle_pos
	projectile.orient_to_velocity()

	turret_fired.emit(self, target)
	return projectile


func get_state_dict() -> Dictionary:
	return {
		"name": name,
		"team_id": team_id,
		"tier": turret_tier,
		"operational": is_operational(),
		"hp": current_hp,
		"max_hp": max_hp,
		"rebuild_remaining": get_rebuild_remaining(),
		"position": global_position if is_inside_tree() else position,
	}


func _apply_tier_defaults_if_needed() -> void:
	if _tier_applied:
		return
	_tier_applied = true
	if turret_tier == "heavy_mg":
		if is_equal_approx(max_hp, 280.0):
			max_hp = 340.0
		if is_equal_approx(detection_range, 48.0):
			detection_range = 52.0
		if is_equal_approx(fire_interval, 0.45):
			fire_interval = 0.24
		if is_equal_approx(projectile_damage, 14.0):
			projectile_damage = 9.0
	elif turret_tier == "heavy_cannon":
		if is_equal_approx(max_hp, 280.0):
			max_hp = 450.0
		if is_equal_approx(detection_range, 48.0):
			detection_range = 62.0
		if is_equal_approx(fire_interval, 0.45):
			fire_interval = 1.45
		if is_equal_approx(projectile_damage, 14.0):
			projectile_damage = 42.0
		if is_equal_approx(projectile_speed, 95.0):
			projectile_speed = 115.0


func _enter_destroyed_state(attacker: Node) -> void:
	_destroyed = true
	_current_target = null
	_rebuild_timer = maxf(0.1, rebuild_duration)
	if _gun_pitch_pivot != null:
		_gun_pitch_pivot.rotation.x = deg_to_rad(-28.0)
	_update_visuals()
	turret_destroyed.emit(self, attacker)


func _track_target(target: Node3D, dt: float) -> bool:
	var origin: Vector3 = _turret_head.global_position if (_turret_head != null and is_inside_tree()) else global_position + Vector3(0.0, 2.2, 0.0)
	var target_pos: Vector3 = _get_target_aim_position(target)
	var local_dir: Vector3 = global_basis.inverse() * (target_pos - origin)
	var horiz := Vector2(local_dir.x, local_dir.z)
	if horiz.length_squared() < 0.0001:
		return true

	# -Z is forward in Godot
	var desired_yaw: float = atan2(-local_dir.x, -local_dir.z)
	var max_step: float = deg_to_rad(maxf(15.0, turn_speed_deg)) * dt
	var yaw_diff: float = 0.0

	if _turret_head != null:
		yaw_diff = wrapf(desired_yaw - _turret_head.rotation.y, -PI, PI)
		_turret_head.rotation.y += clampf(yaw_diff, -max_step, max_step)
		yaw_diff = wrapf(desired_yaw - _turret_head.rotation.y, -PI, PI)

	if _gun_pitch_pivot != null:
		var flat_dist: float = maxf(0.1, horiz.length())
		var desired_pitch: float = clampf(atan2(local_dir.y, flat_dist), deg_to_rad(-20.0), deg_to_rad(32.0))
		var pitch_diff: float = desired_pitch - _gun_pitch_pivot.rotation.x
		_gun_pitch_pivot.rotation.x += clampf(pitch_diff, -max_step, max_step)

	return absf(yaw_diff) <= deg_to_rad(14.0)


func was_last_shot_smoke_flash_suppressed() -> bool:
	return _last_shot_smoke_muzzle_flash


func is_target_obscured_by_smoke(origin: Vector3, target_pos: Vector3, target_node: Node3D = null) -> bool:
	if not _is_smoke_obscured_raw(origin, target_pos):
		return false

	# Exception (a): Close-quarters <= 12.0m is NOT obscured by smoke.
	var dist: float = origin.distance_to(target_pos)
	var target_base_pos: Vector3 = target_pos
	if target_node != null and is_instance_valid(target_node):
		var my_base_pos: Vector3 = global_position if is_inside_tree() else position
		target_base_pos = target_node.global_position if target_node.is_inside_tree() else target_node.position
		dist = minf(dist, my_base_pos.distance_to(target_base_pos))
	if dist <= SMOKE_CQB_VISIBLE_RANGE:
		return false

	# Exception (b): Friendly ReconSensorBeacon reveals target through smoke.
	if _is_point_detected_by_friendly_recon(target_base_pos) or _is_point_detected_by_friendly_recon(target_pos):
		return false

	# Exception (c): Muzzle-flash reveal allows spotting/returning fire through smoke (with reduced accuracy).
	if _is_target_muzzle_flash_revealed(target_node):
		return false

	return true


func _is_muzzle_flash_only_through_smoke(origin: Vector3, target_pos: Vector3, target_node: Node3D) -> bool:
	if not _is_target_muzzle_flash_revealed(target_node):
		return false
	if not _is_smoke_obscured_raw(origin, target_pos):
		return false
	var dist: float = origin.distance_to(target_pos)
	var target_base_pos: Vector3 = target_pos
	if target_node != null and is_instance_valid(target_node):
		var my_base_pos: Vector3 = global_position if is_inside_tree() else position
		target_base_pos = target_node.global_position if target_node.is_inside_tree() else target_node.position
		dist = minf(dist, my_base_pos.distance_to(target_base_pos))
	if dist <= SMOKE_CQB_VISIBLE_RANGE:
		return false
	if _is_point_detected_by_friendly_recon(target_base_pos) or _is_point_detected_by_friendly_recon(target_pos):
		return false
	return true


func _is_smoke_obscured_raw(origin: Vector3, target_pos: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var tree: SceneTree = get_tree()
	if tree == null:
		return false
	for cloud_node in tree.get_nodes_in_group("smoke_clouds"):
		if not is_instance_valid(cloud_node):
			continue
		if "is_expired" in cloud_node and bool(cloud_node.get("is_expired")):
			continue
		if cloud_node.has_method("is_point_obscured") and bool(cloud_node.call("is_point_obscured", target_pos)):
			return true
		if cloud_node.has_method("is_segment_obscured") and bool(cloud_node.call("is_segment_obscured", origin, target_pos)):
			return true
	return false


func _is_point_detected_by_friendly_recon(world_pos: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var tree: SceneTree = get_tree()
	if tree == null:
		return false
	for sensor in tree.get_nodes_in_group("recon_sensors"):
		if not is_instance_valid(sensor):
			continue
		if "is_expired" in sensor and bool(sensor.get("is_expired")):
			continue
		if sensor.has_method("is_alive") and not bool(sensor.call("is_alive")):
			continue
		if "team_id" in sensor and int(sensor.get("team_id")) != team_id:
			continue
		if sensor.has_method("is_point_detected") and bool(sensor.call("is_point_detected", world_pos)):
			return true
	return false


func _is_target_muzzle_flash_revealed(target_node: Node3D) -> bool:
	if target_node == null or not is_instance_valid(target_node):
		return false
	return target_node.has_method("is_muzzle_flash_revealed") and bool(target_node.call("is_muzzle_flash_revealed"))


func _apply_spread_to_direction(dir: Vector3, max_spread_deg: float) -> Vector3:
	var max_rad: float = deg_to_rad(maxf(0.0, max_spread_deg))
	if max_rad <= 0.0001:
		return dir
	var fwd: Vector3 = dir.normalized()
	var ref_up: Vector3 = Vector3.UP if absf(fwd.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var right: Vector3 = fwd.cross(ref_up).normalized()
	var up: Vector3 = right.cross(fwd).normalized()
	var theta: float = randf_range(0.0, TAU)
	var phi: float = randf_range(max_rad * 0.35, max_rad)
	var offset: Vector3 = (right * cos(theta) + up * sin(theta)) * tan(phi)
	return (fwd + offset).normalized()


func _has_line_of_sight(origin: Vector3, target_pos: Vector3, target_node: Node3D) -> bool:
	if not is_inside_tree():
		return true

	# Smoke blocks mid/long-range turret sensors unless <= 12m, recon-detected, or muzzle-flash revealed
	if is_target_obscured_by_smoke(origin, target_pos, target_node):
		return false

	var world: World3D = get_world_3d()
	if world == null:
		return true
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	if space == null:
		return true

	if _los_ray_query == null:
		_los_ray_query = PhysicsRayQueryParameters3D.new()
		_los_ray_query.collide_with_areas = false
		_los_ray_query.collide_with_bodies = true
		_los_ray_query.exclude = [get_rid()]
	_los_ray_query.from = origin
	_los_ray_query.to = target_pos
	var hit: Dictionary = space.intersect_ray(_los_ray_query)
	if hit.is_empty():
		return true
	var collider: Object = hit.get("collider", null)
	if collider == target_node:
		return true
	if collider is Node and target_node.is_ancestor_of(collider as Node):
		return true
	return false


func _is_hostile_alive_target(node: Node3D) -> bool:
	if not ("team_id" in node):
		return false
	var target_team: int = int(node.get("team_id"))
	if target_team < 0 or target_team == team_id:
		return false
	if node.has_method("is_destroyed"):
		return not bool(node.call("is_destroyed"))
	var raw_destroyed: Variant = node.get("is_destroyed")
	if raw_destroyed is bool and raw_destroyed:
		return false
	return true


func _get_target_aim_position(target: Node3D) -> Vector3:
	var pos: Vector3 = target.global_position if target.is_inside_tree() else target.position
	return pos + Vector3(0.0, 1.8, 0.0)


func _get_muzzle_position() -> Vector3:
	if _muzzle_marker != null:
		return _muzzle_marker.global_position if _muzzle_marker.is_inside_tree() else _muzzle_marker.position
	var base_pos: Vector3 = global_position if is_inside_tree() else position
	return base_pos + Vector3(0.0, 2.35, 0.0)


func _get_projectile_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()


func _setup_visual_materials() -> void:
	if _status_beacon != null:
		var base_mat: Material = _status_beacon.get_active_material(0)
		if base_mat is StandardMaterial3D:
			_status_material = (base_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		else:
			_status_material = StandardMaterial3D.new()
		_status_beacon.material_override = _status_material


func _update_visuals() -> void:
	var color: Color = COLOR_FRIENDLY if team_id == 0 else COLOR_ENEMY
	var energy: float = 2.0
	if _destroyed:
		var progress: float = get_rebuild_progress()
		color = COLOR_OFFLINE.lerp(COLOR_REBUILDING, progress)
		energy = lerpf(0.15, 1.4, progress)

	if _status_material != null:
		_status_material.albedo_color = color
		_status_material.emission_enabled = true
		_status_material.emission = color
		_status_material.emission_energy_multiplier = energy
	if _status_light != null:
		_status_light.light_color = color
		_status_light.light_energy = 0.25 if _destroyed else 1.8
