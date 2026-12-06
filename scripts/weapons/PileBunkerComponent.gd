class_name PileBunkerComponent
extends Node

signal dash_started(direction: Vector3)
signal dash_missed()
signal grab_started(target: Node3D)
signal charge_started(target: Node3D)
signal strike_impacted(target: Node3D, world_pos: Vector3, is_shatter: bool)
signal sequence_finished(hit_target: bool)
signal sequence_aborted(reason: String)
signal camera_zoom_changed(active: bool, zoom_amount: float)
signal camera_shake_requested(trauma: float)

const STATE_IDLE: String = "idle"
const STATE_DASHING: String = "dashing"
const STATE_MISS_RECOVERY: String = "miss_recovery"
const STATE_GRABBING: String = "grabbing"
const STATE_CHARGING: String = "charging"
const STATE_STRIKING: String = "striking"
const STATE_RECOVERING: String = "recovering"

const SHATTER_VFX_SCRIPT_PATH: String = "res://scripts/vfx/PileBunkerExplosionVFX.gd"
const IMPACT_VFX_SCENE_PATH: String = "res://scenes/vfx/ImpactVFX.tscn"
const INTEGRITY_EPSILON: float = 0.00001

@export var dash_duration: float = 0.35
@export var dash_speed: float = 24.0
@export var miss_recovery_duration: float = 0.25
@export var miss_cooldown: float = 4.0
@export var hit_cooldown: float = 6.0
@export var min_part_integrity_ratio: float = 0.30
@export var grab_duration: float = 0.40
@export var charge_duration: float = 0.45
@export var strike_duration: float = 0.25
@export var recover_duration: float = 0.30
@export var grab_hold_distance: float = 2.2
@export var contact_radius: float = 2.4
@export var contact_forward_offset: float = 1.4
@export var structure_damage: float = 220.0
@export var execution_camera_zoom: float = 0.22

var _owner_mech: CharacterBody3D = null
var _state: String = STATE_IDLE
var _state_timer: float = 0.0
var _cooldown_remaining: float = 0.0
var _cooldown_max: float = 0.0
var _dash_dir: Vector3 = Vector3.FORWARD
var _grabbed_target: Node3D = null
var _strike_impacted_in_seq: bool = false
var _camera_zoom_active: bool = false

var _poses_captured: bool = false
var _left_arm_node: Node3D = null
var _right_arm_node: Node3D = null
var _weapon_mount_node: Node3D = null
var _pile_spike_node: Node3D = null
var _left_arm_rest_pos: Vector3 = Vector3.ZERO
var _left_arm_rest_rot: Vector3 = Vector3.ZERO
var _right_arm_rest_pos: Vector3 = Vector3.ZERO
var _right_arm_rest_rot: Vector3 = Vector3.ZERO
var _weapon_mount_rest_pos: Vector3 = Vector3.ZERO
var _weapon_mount_rest_rot: Vector3 = Vector3.ZERO
var _pile_spike_rest_pos: Vector3 = Vector3.ZERO


func setup(owner_mech: CharacterBody3D) -> void:
	_owner_mech = owner_mech


func get_state() -> String:
	return _state


func is_busy() -> bool:
	return _state != STATE_IDLE


func is_dashing() -> bool:
	return _state == STATE_DASHING


func is_executing() -> bool:
	return (
		_state == STATE_GRABBING
		or _state == STATE_CHARGING
		or _state == STATE_STRIKING
		or _state == STATE_RECOVERING
	)


func is_ready() -> bool:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return false
	if _state != STATE_IDLE or _cooldown_remaining > 0.0:
		return false
	if _is_owner_destroyed() or _is_owner_grabbed():
		return false
	if is_integrity_locked():
		return false
	return true


func get_lowest_part_integrity_ratio() -> float:
	var pdc: Node = _get_owner_part_damage_component()
	if pdc == null or not is_instance_valid(pdc):
		return 1.0
	var lowest: float = 1.0
	for part_name: String in ["torso", "legs", "arms"]:
		var ratio: float = 1.0
		if pdc.has_method("get_part_hp") and pdc.has_method("get_part_max_hp"):
			var max_hp: float = float(pdc.call("get_part_max_hp", part_name))
			var cur_hp: float = float(pdc.call("get_part_hp", part_name))
			ratio = clampf(cur_hp / max_hp, 0.0, 1.0) if max_hp > 0.0 else 0.0
		elif pdc.has_method("get_part_hp_ratio"):
			ratio = clampf(float(pdc.call("get_part_hp_ratio", part_name)), 0.0, 1.0)
		lowest = minf(lowest, ratio)
	return lowest


func is_integrity_locked() -> bool:
	if min_part_integrity_ratio <= 0.0:
		return false
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return false
	return get_lowest_part_integrity_ratio() + INTEGRITY_EPSILON < min_part_integrity_ratio


func get_cooldown_remaining() -> float:
	return _cooldown_remaining


func get_cooldown_max() -> float:
	return _cooldown_max


func get_effective_dash_speed() -> float:
	return maxf(1.0, dash_speed * _get_leg_speed_multiplier())


func get_effective_cooldown(base_cooldown: float) -> float:
	return maxf(0.1, base_cooldown * _get_arm_cooldown_multiplier())


func get_grabbed_target() -> Node3D:
	if _grabbed_target != null and is_instance_valid(_grabbed_target):
		return _grabbed_target
	return null


func get_status() -> Dictionary:
	return {
		"state": _state,
		"is_busy": is_busy(),
		"is_ready": is_ready(),
		"is_integrity_locked": is_integrity_locked(),
		"lowest_part_integrity_ratio": get_lowest_part_integrity_ratio(),
		"min_part_integrity_ratio": min_part_integrity_ratio,
		"cooldown_remaining": _cooldown_remaining,
		"cooldown_max": _cooldown_max,
		"effective_dash_speed": get_effective_dash_speed(),
		"grabbed_target": get_grabbed_target(),
	}


func try_trigger(aim_yaw: float = 0.0, use_aim_yaw: bool = false) -> bool:
	if is_integrity_locked():
		return false
	if not is_ready():
		return false
	if _owner_mech != null and is_instance_valid(_owner_mech) and _owner_mech.has_method("clear_spawn_protection"):
		_owner_mech.call("clear_spawn_protection")

	_dash_dir = _resolve_dash_direction(aim_yaw, use_aim_yaw)
	_state = STATE_DASHING
	_state_timer = maxf(0.05, dash_duration)
	_strike_impacted_in_seq = false
	_grabbed_target = null

	_align_owner_to_dash_dir()
	_play_sfx("dash", _get_owner_world_pos())
	dash_started.emit(_dash_dir)
	return true


func abort_sequence(reason: String = "aborted") -> void:
	if _grabbed_target != null and is_instance_valid(_grabbed_target):
		if _grabbed_target.has_method("release_from_pile_bunker"):
			_grabbed_target.call("release_from_pile_bunker")
	_grabbed_target = null
	_restore_arm_poses()
	_set_camera_zoom(false)
	_stop_dash_vfx()

	var was_busy: bool = (_state != STATE_IDLE)
	_state = STATE_IDLE
	_state_timer = 0.0
	_strike_impacted_in_seq = false
	if was_busy:
		sequence_aborted.emit(reason)


func step(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return

	# CRITICAL: Attacker remains vulnerable during dash & execution; death before strike aborts and frees target.
	if _is_owner_destroyed():
		if _state != STATE_IDLE:
			abort_sequence("attacker_destroyed")
		return

	if _is_owner_grabbed():
		if _state != STATE_IDLE:
			abort_sequence("attacker_grabbed")
		return

	if is_integrity_locked() and _is_interruptible_by_integrity_loss():
		abort_sequence("low_part_integrity")
		_enter_cooldown(miss_cooldown)
		return

	if _state == STATE_IDLE:
		if _cooldown_remaining > 0.0:
			_cooldown_remaining = maxf(0.0, _cooldown_remaining - dt)
		return

	match _state:
		STATE_DASHING:
			_step_dashing(dt)
		STATE_MISS_RECOVERY:
			_step_miss_recovery(dt)
		STATE_GRABBING:
			_step_grabbing(dt)
		STATE_CHARGING:
			_step_charging(dt)
		STATE_STRIKING:
			_step_striking(dt)
		STATE_RECOVERING:
			_step_recovering(dt)


func _step_dashing(dt: float) -> void:
	_apply_owner_gravity(dt)
	var eff_speed: float = get_effective_dash_speed()
	_owner_mech.velocity.x = _dash_dir.x * eff_speed
	_owner_mech.velocity.z = _dash_dir.z * eff_speed
	_owner_mech.move_and_slide()
	_set_dash_vfx_active(true)

	var contact: Dictionary = _detect_dash_contact()
	if not contact.is_empty():
		var target_node: Node3D = contact["node"] as Node3D
		var target_kind: String = str(contact["kind"])
		if target_kind == "mech":
			_begin_grab_sequence(target_node)
			return
		elif target_kind == "structure":
			_execute_structure_strike(target_node)
			return

	_state_timer -= dt
	if _state_timer <= 0.0:
		_stop_dash_vfx()
		_state = STATE_MISS_RECOVERY
		_state_timer = maxf(0.01, miss_recovery_duration)
		dash_missed.emit()


func _step_miss_recovery(dt: float) -> void:
	_apply_owner_gravity(dt)
	_owner_mech.velocity.x = move_toward(_owner_mech.velocity.x, 0.0, 28.0 * dt)
	_owner_mech.velocity.z = move_toward(_owner_mech.velocity.z, 0.0, 28.0 * dt)
	_owner_mech.move_and_slide()

	_state_timer -= dt
	if _state_timer <= 0.0:
		_enter_cooldown(miss_cooldown)
		_state = STATE_IDLE
		sequence_finished.emit(false)


func _begin_grab_sequence(target_mech: Node3D) -> void:
	_stop_dash_vfx()
	_owner_mech.velocity.x = 0.0
	_owner_mech.velocity.z = 0.0

	_grabbed_target = target_mech
	if target_mech.has_method("set_grabbed_by_pile_bunker"):
		target_mech.call("set_grabbed_by_pile_bunker", _owner_mech)

	var owner_pos: Vector3 = _get_owner_world_pos()
	var target_pos: Vector3 = _get_node_world_pos(target_mech)
	var to_target := Vector3(target_pos.x - owner_pos.x, 0.0, target_pos.z - owner_pos.z)
	if to_target.length_squared() > 0.01:
		_dash_dir = to_target.normalized()
		_align_owner_to_dash_dir()

	_capture_arm_poses()
	_state = STATE_GRABBING
	_state_timer = maxf(0.05, grab_duration)
	_set_camera_zoom(true)
	_play_sfx("grab", target_pos)
	grab_started.emit(target_mech)


func _step_grabbing(dt: float) -> void:
	if not _is_grabbed_target_valid_and_alive():
		abort_sequence("target_lost")
		return

	_hold_owner_stationary(dt)
	var progress: float = 1.0 - clampf(_state_timer / maxf(grab_duration, 0.001), 0.0, 1.0)
	_position_grabbed_target(dt, clampf(progress * 1.5, 0.2, 1.0))
	_animate_grab_pose(progress)

	_state_timer -= dt
	if _state_timer <= 0.0:
		_state = STATE_CHARGING
		_state_timer = maxf(0.05, charge_duration)
		_play_sfx("charge", _get_owner_world_pos())
		charge_started.emit(_grabbed_target)


func _step_charging(dt: float) -> void:
	if not _is_grabbed_target_valid_and_alive():
		abort_sequence("target_lost")
		return

	_hold_owner_stationary(dt)
	_position_grabbed_target(dt, 1.0)
	var progress: float = 1.0 - clampf(_state_timer / maxf(charge_duration, 0.001), 0.0, 1.0)
	_animate_charge_pose(progress)

	_state_timer -= dt
	if _state_timer <= 0.0:
		_state = STATE_STRIKING
		_state_timer = maxf(0.05, strike_duration)
		_perform_shatter_strike()


func _perform_shatter_strike() -> void:
	_strike_impacted_in_seq = true
	var target: Node3D = get_grabbed_target()
	if target == null:
		return

	var target_pos: Vector3 = _get_node_world_pos(target)
	var impact_center: Vector3 = target_pos + Vector3(0.0, 1.6, 0.0)
	var armor_color: Color = _extract_target_armor_color(target)

	if target.has_method("shatter_destroy"):
		target.call("shatter_destroy", _owner_mech)
	elif target.has_method("apply_part_damage"):
		target.call("apply_part_damage", "torso", 99999.0)

	_spawn_shatter_vfx(impact_center, armor_color)
	_play_sfx("impact", impact_center)
	_play_sfx("shatter", impact_center)
	camera_shake_requested.emit(0.95)
	strike_impacted.emit(target, impact_center, true)
	_grabbed_target = null


func _step_striking(dt: float) -> void:
	_hold_owner_stationary(dt)
	var progress: float = 1.0 - clampf(_state_timer / maxf(strike_duration, 0.001), 0.0, 1.0)
	_animate_strike_pose(progress)

	_state_timer -= dt
	if _state_timer <= 0.0:
		_state = STATE_RECOVERING
		_state_timer = maxf(0.05, recover_duration)
		_set_camera_zoom(false)


func _step_recovering(dt: float) -> void:
	_hold_owner_stationary(dt)
	var progress: float = 1.0 - clampf(_state_timer / maxf(recover_duration, 0.001), 0.0, 1.0)
	_animate_recover_pose(progress)

	_state_timer -= dt
	if _state_timer <= 0.0:
		_restore_arm_poses()
		_enter_cooldown(hit_cooldown)
		_state = STATE_IDLE
		sequence_finished.emit(true)


func _execute_structure_strike(target_structure: Node3D) -> void:
	_stop_dash_vfx()
	_owner_mech.velocity.x = 0.0
	_owner_mech.velocity.z = 0.0

	var target_pos: Vector3 = _get_node_world_pos(target_structure)
	var impact_pos: Vector3 = target_pos + Vector3(0.0, 1.4, 0.0)

	if target_structure.has_method("take_damage"):
		target_structure.call("take_damage", structure_damage, _owner_mech)
	elif target_structure.has_method("apply_damage"):
		target_structure.call("apply_damage", structure_damage)

	_spawn_structure_impact_vfx(impact_pos)
	_play_sfx("impact", impact_pos)
	camera_shake_requested.emit(0.65)
	strike_impacted.emit(target_structure, impact_pos, false)

	_enter_cooldown(hit_cooldown)
	_state = STATE_IDLE
	sequence_finished.emit(true)


func _detect_dash_contact() -> Dictionary:
	var owner_team: int = _get_owner_team_id()

	# 1. Check direct slide collisions first so large bodies (QuadTank, BaseCore, Barricades) trigger immediately.
	var slide_count: int = _owner_mech.get_slide_collision_count()
	for i in range(slide_count):
		var col: KinematicCollision3D = _owner_mech.get_slide_collision(i)
		if col == null:
			continue
		var collider_obj: Object = col.get_collider()
		if collider_obj is Node:
			var resolved: Dictionary = _classify_contact_node(collider_obj as Node, owner_team)
			if not resolved.is_empty():
				return resolved

	# 2. Forward sphere / proximity check across combat groups.
	if not is_inside_tree():
		return {}
	var tree: SceneTree = get_tree()
	if tree == null:
		return {}

	var owner_pos: Vector3 = _get_owner_world_pos()
	var probe_pos: Vector3 = owner_pos + _dash_dir * contact_forward_offset

	var best_mech: Node3D = null
	var best_mech_dist: float = INF
	for node: Node in tree.get_nodes_in_group("mechs"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var cand: Node3D = node as Node3D
		if not _is_valid_enemy_mech(cand, owner_team):
			continue
		var d: float = _contact_distance_xz(owner_pos, probe_pos, _get_node_world_pos(cand), 3.5)
		if d <= contact_radius and d < best_mech_dist:
			best_mech_dist = d
			best_mech = cand

	if best_mech != null:
		return {"node": best_mech, "kind": "mech"}

	var best_struct: Node3D = null
	var best_struct_dist: float = INF
	var structure_groups: Array[Dictionary] = [
		{"group": "defense_turret", "extra_radius": 0.8},
		{"group": "destructible_barricades", "extra_radius": 0.9},
		{"group": "base_cores", "extra_radius": 2.0},
	]
	for entry: Dictionary in structure_groups:
		var grp: String = str(entry["group"])
		var max_r: float = contact_radius + float(entry["extra_radius"])
		for node: Node in tree.get_nodes_in_group(grp):
			if not (node is Node3D) or not is_instance_valid(node):
				continue
			var cand: Node3D = node as Node3D
			if not _is_valid_structure_target(cand, owner_team):
				continue
			var d: float = _contact_distance_xz(owner_pos, probe_pos, _get_node_world_pos(cand), 4.5)
			if d <= max_r and d < best_struct_dist:
				best_struct_dist = d
				best_struct = cand

	if best_struct != null:
		return {"node": best_struct, "kind": "structure"}

	return {}


func _classify_contact_node(node: Node, owner_team: int) -> Dictionary:
	var cur: Node = node
	while cur != null:
		if cur == _owner_mech:
			return {}
		if cur is Node3D:
			var n3d: Node3D = cur as Node3D
			if cur.is_in_group("mechs"):
				if _is_valid_enemy_mech(n3d, owner_team):
					return {"node": n3d, "kind": "mech"}
				return {}
			if cur.is_in_group("defense_turret") or cur.is_in_group("destructible_barricades") or cur.is_in_group("base_cores"):
				if _is_valid_structure_target(n3d, owner_team):
					return {"node": n3d, "kind": "structure"}
				return {}
		cur = cur.get_parent()
	return {}


func _is_valid_enemy_mech(cand: Node3D, owner_team: int) -> bool:
	if cand == null or not is_instance_valid(cand) or cand == _owner_mech:
		return false
	if owner_team >= 0 and "team_id" in cand:
		var cand_team: int = int(cand.get("team_id"))
		if cand_team == owner_team:
			return false
	if cand.has_method("is_grabbed_by_pile_bunker") and bool(cand.call("is_grabbed_by_pile_bunker")):
		return false
	if cand.has_method("is_spawn_protected") and bool(cand.call("is_spawn_protected")):
		return false
	if not _is_mech_node_alive(cand):
		return false
	return true


func _is_valid_structure_target(cand: Node3D, owner_team: int) -> bool:
	if cand == null or not is_instance_valid(cand):
		return false
	if cand.is_in_group("destructible_barricades"):
		if cand.has_method("is_intact"):
			return bool(cand.call("is_intact"))
		if "is_destroyed" in cand:
			return not bool(cand.get("is_destroyed"))
		return true
	if owner_team >= 0 and "team_id" in cand:
		var cand_team: int = int(cand.get("team_id"))
		if cand_team == owner_team:
			return false
	if cand.has_method("is_operational"):
		return bool(cand.call("is_operational"))
	if cand.has_method("is_destroyed"):
		return not bool(cand.call("is_destroyed"))
	return true


func _contact_distance_xz(owner_pos: Vector3, probe_pos: Vector3, target_pos: Vector3, max_dy: float) -> float:
	if absf(target_pos.y - owner_pos.y) > max_dy:
		return INF
	var d_probe: float = Vector2(target_pos.x - probe_pos.x, target_pos.z - probe_pos.z).length()
	var d_owner: float = Vector2(target_pos.x - owner_pos.x, target_pos.z - owner_pos.z).length()
	return minf(d_probe, d_owner)


func _position_grabbed_target(dt: float, snap_strength: float) -> void:
	var target: Node3D = get_grabbed_target()
	if target == null:
		return
	var owner_pos: Vector3 = _get_owner_world_pos()
	var desired_pos: Vector3 = owner_pos + _dash_dir * grab_hold_distance
	desired_pos.y = owner_pos.y

	if target is CharacterBody3D:
		(target as CharacterBody3D).velocity = Vector3.ZERO

	var cur_pos: Vector3 = _get_node_world_pos(target)
	var blend: float = clampf(snap_strength if snap_strength >= 0.99 else (1.0 - exp(-18.0 * dt)), 0.0, 1.0)
	var next_pos: Vector3 = cur_pos.lerp(desired_pos, blend)
	if target.is_inside_tree():
		target.global_position = next_pos
	else:
		target.position = next_pos

	# Face grabbed victim toward attacker
	var face_yaw: float = atan2(_dash_dir.x, _dash_dir.z)
	if target.is_inside_tree():
		target.global_rotation.y = face_yaw
	else:
		target.rotation.y = face_yaw


func _hold_owner_stationary(dt: float) -> void:
	_apply_owner_gravity(dt)
	_owner_mech.velocity.x = 0.0
	_owner_mech.velocity.z = 0.0
	_owner_mech.move_and_slide()


func _apply_owner_gravity(dt: float) -> void:
	var default_gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var g_scale: float = float(_owner_mech.get("gravity_scale")) if "gravity_scale" in _owner_mech else 1.0
	if not _owner_mech.is_on_floor():
		_owner_mech.velocity.y -= default_gravity * g_scale * dt
	elif _owner_mech.velocity.y < 0.0:
		_owner_mech.velocity.y = 0.0


func _resolve_dash_direction(aim_yaw: float, use_aim_yaw: bool) -> Vector3:
	if use_aim_yaw:
		var aim_fwd := Vector3(-sin(aim_yaw), 0.0, -cos(aim_yaw))
		if aim_fwd.length_squared() > 0.0001:
			return aim_fwd.normalized()

	var upper_body: Node3D = _owner_mech.get("upper_body") as Node3D if "upper_body" in _owner_mech else null
	if upper_body != null and is_instance_valid(upper_body):
		var b: Basis = upper_body.global_basis if upper_body.is_inside_tree() else upper_body.basis
		var fwd := Vector3(-b.z.x, 0.0, -b.z.z)
		if fwd.length_squared() > 0.0001:
			return fwd.normalized()

	var owner_b: Basis = _owner_mech.global_basis if _owner_mech.is_inside_tree() else _owner_mech.basis
	var fallback_fwd := Vector3(-owner_b.z.x, 0.0, -owner_b.z.z)
	if fallback_fwd.length_squared() > 0.0001:
		return fallback_fwd.normalized()
	return Vector3.FORWARD


func _align_owner_to_dash_dir() -> void:
	var dash_yaw: float = atan2(-_dash_dir.x, -_dash_dir.z)
	var owner_yaw: float = _owner_mech.global_rotation.y if _owner_mech.is_inside_tree() else _owner_mech.rotation.y
	var local_yaw: float = wrapf(dash_yaw - owner_yaw, -PI, PI)

	var lower_body: Node3D = _owner_mech.get("lower_body") as Node3D if "lower_body" in _owner_mech else null
	if lower_body != null and is_instance_valid(lower_body):
		lower_body.rotation.y = local_yaw

	var upper_body: Node3D = _owner_mech.get("upper_body") as Node3D if "upper_body" in _owner_mech else null
	if upper_body != null and is_instance_valid(upper_body):
		upper_body.rotation.y = local_yaw


func _enter_cooldown(base_cooldown: float) -> void:
	_cooldown_max = get_effective_cooldown(base_cooldown)
	_cooldown_remaining = _cooldown_max


func _capture_arm_poses() -> void:
	_restore_arm_poses()
	_left_arm_node = null
	_right_arm_node = null
	_weapon_mount_node = null
	_pile_spike_node = null

	var assembler: Node = _owner_mech.call("get_at_assembler") as Node if _owner_mech.has_method("get_at_assembler") else _owner_mech.get_node_or_null("ATAssembler")
	var upper_body: Node3D = _owner_mech.get("upper_body") as Node3D if "upper_body" in _owner_mech else null
	_weapon_mount_node = _owner_mech.get("weapon_mount") as Node3D if "weapon_mount" in _owner_mech else null

	if assembler != null and is_instance_valid(assembler):
		if assembler.has_method("get_left_arm_node"):
			_left_arm_node = assembler.call("get_left_arm_node") as Node3D
		if assembler.has_method("get_right_arm_node"):
			_right_arm_node = assembler.call("get_right_arm_node") as Node3D
		if assembler.has_method("get_pile_spike_node"):
			_pile_spike_node = assembler.call("get_pile_spike_node") as Node3D

	if _left_arm_node == null and upper_body != null:
		_left_arm_node = upper_body.find_child("LeftArmHolder", true, false) as Node3D
	if _right_arm_node == null and upper_body != null:
		_right_arm_node = upper_body.find_child("RightArmHolder", true, false) as Node3D
	if _pile_spike_node == null and _weapon_mount_node != null:
		_pile_spike_node = _weapon_mount_node.find_child("PileSpike", true, false) as Node3D

	if _left_arm_node != null:
		_left_arm_rest_pos = _left_arm_node.position
		_left_arm_rest_rot = _left_arm_node.rotation
	if _right_arm_node != null:
		_right_arm_rest_pos = _right_arm_node.position
		_right_arm_rest_rot = _right_arm_node.rotation
	if _weapon_mount_node != null:
		_weapon_mount_rest_pos = _weapon_mount_node.position
		_weapon_mount_rest_rot = _weapon_mount_node.rotation
	if _pile_spike_node != null:
		_pile_spike_rest_pos = _pile_spike_node.position

	_poses_captured = true


func _animate_grab_pose(t: float) -> void:
	if not _poses_captured:
		return
	var e: float = clampf(t, 0.0, 1.0)
	if _left_arm_node != null and is_instance_valid(_left_arm_node):
		_left_arm_node.position = _left_arm_rest_pos.lerp(_left_arm_rest_pos + Vector3(0.0, 0.05, -0.32), e)
		_left_arm_node.rotation = _left_arm_rest_rot.lerp(_left_arm_rest_rot + Vector3(0.95, 0.15, 0.0), e)


func _animate_charge_pose(t: float) -> void:
	if not _poses_captured:
		return
	var e: float = clampf(t, 0.0, 1.0)
	if _left_arm_node != null and is_instance_valid(_left_arm_node):
		_left_arm_node.position = _left_arm_rest_pos + Vector3(0.0, 0.05, -0.32)
		_left_arm_node.rotation = _left_arm_rest_rot + Vector3(0.95, 0.15, 0.0)
	if _right_arm_node != null and is_instance_valid(_right_arm_node):
		_right_arm_node.position = _right_arm_rest_pos.lerp(_right_arm_rest_pos + Vector3(0.08, 0.06, 0.32), e)
		_right_arm_node.rotation = _right_arm_rest_rot.lerp(_right_arm_rest_rot + Vector3(-0.32, -0.12, 0.0), e)
	if _weapon_mount_node != null and is_instance_valid(_weapon_mount_node):
		_weapon_mount_node.position = _weapon_mount_rest_pos.lerp(_weapon_mount_rest_pos + Vector3(0.08, 0.06, 0.34), e)


func _animate_strike_pose(t: float) -> void:
	if not _poses_captured:
		return
	var e: float = clampf(t * 2.4, 0.0, 1.0)
	if _right_arm_node != null and is_instance_valid(_right_arm_node):
		_right_arm_node.position = (_right_arm_rest_pos + Vector3(0.08, 0.06, 0.32)).lerp(_right_arm_rest_pos + Vector3(0.0, 0.0, -0.45), e)
		_right_arm_node.rotation = (_right_arm_rest_rot + Vector3(-0.32, -0.12, 0.0)).lerp(_right_arm_rest_rot + Vector3(0.45, 0.0, 0.0), e)
	if _weapon_mount_node != null and is_instance_valid(_weapon_mount_node):
		_weapon_mount_node.position = (_weapon_mount_rest_pos + Vector3(0.08, 0.06, 0.34)).lerp(_weapon_mount_rest_pos + Vector3(0.0, 0.0, -0.52), e)
	if _pile_spike_node != null and is_instance_valid(_pile_spike_node):
		_pile_spike_node.position = _pile_spike_rest_pos.lerp(_pile_spike_rest_pos + Vector3(0.0, 0.0, -0.85), e)


func _animate_recover_pose(t: float) -> void:
	if not _poses_captured:
		return
	var e: float = clampf(t, 0.0, 1.0)
	if _left_arm_node != null and is_instance_valid(_left_arm_node):
		_left_arm_node.position = (_left_arm_rest_pos + Vector3(0.0, 0.05, -0.32)).lerp(_left_arm_rest_pos, e)
		_left_arm_node.rotation = (_left_arm_rest_rot + Vector3(0.95, 0.15, 0.0)).lerp(_left_arm_rest_rot, e)
	if _right_arm_node != null and is_instance_valid(_right_arm_node):
		_right_arm_node.position = (_right_arm_rest_pos + Vector3(0.0, 0.0, -0.45)).lerp(_right_arm_rest_pos, e)
		_right_arm_node.rotation = (_right_arm_rest_rot + Vector3(0.45, 0.0, 0.0)).lerp(_right_arm_rest_rot, e)
	if _weapon_mount_node != null and is_instance_valid(_weapon_mount_node):
		_weapon_mount_node.position = (_weapon_mount_rest_pos + Vector3(0.0, 0.0, -0.52)).lerp(_weapon_mount_rest_pos, e)
		_weapon_mount_node.rotation = _weapon_mount_node.rotation.lerp(_weapon_mount_rest_rot, e)
	if _pile_spike_node != null and is_instance_valid(_pile_spike_node):
		_pile_spike_node.position = (_pile_spike_rest_pos + Vector3(0.0, 0.0, -0.85)).lerp(_pile_spike_rest_pos, e)


func _restore_arm_poses() -> void:
	if not _poses_captured:
		return
	if _left_arm_node != null and is_instance_valid(_left_arm_node):
		_left_arm_node.position = _left_arm_rest_pos
		_left_arm_node.rotation = _left_arm_rest_rot
	if _right_arm_node != null and is_instance_valid(_right_arm_node):
		_right_arm_node.position = _right_arm_rest_pos
		_right_arm_node.rotation = _right_arm_rest_rot
	if _weapon_mount_node != null and is_instance_valid(_weapon_mount_node):
		_weapon_mount_node.position = _weapon_mount_rest_pos
		_weapon_mount_node.rotation = _weapon_mount_rest_rot
	if _pile_spike_node != null and is_instance_valid(_pile_spike_node):
		_pile_spike_node.position = _pile_spike_rest_pos
	_poses_captured = false


func _set_camera_zoom(active: bool) -> void:
	if _camera_zoom_active == active:
		return
	_camera_zoom_active = active
	camera_zoom_changed.emit(active, execution_camera_zoom if active else 0.0)


func _set_dash_vfx_active(active: bool) -> void:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return
	var dust: Variant = _owner_mech.get("dust_vfx") if "dust_vfx" in _owner_mech else null
	if dust != null and is_instance_valid(dust):
		if dust.has_method("set_emitting"):
			dust.call("set_emitting", active, 1.5 if active else 0.0)
		if dust.has_method("set_drift_sparks"):
			dust.call("set_drift_sparks", active)


func _stop_dash_vfx() -> void:
	_set_dash_vfx_active(false)


func _spawn_shatter_vfx(world_pos: Vector3, armor_color: Color) -> void:
	var spawn_parent: Node = _get_spawn_parent()
	if spawn_parent == null:
		return
	PileBunkerExplosionVFX.spawn_at(spawn_parent, world_pos, armor_color)


func _spawn_structure_impact_vfx(world_pos: Vector3) -> void:
	var spawn_parent: Node = _get_spawn_parent()
	if spawn_parent == null:
		return
	if not ResourceLoader.exists(IMPACT_VFX_SCENE_PATH):
		return
	var packed: PackedScene = ResourceLoader.load(IMPACT_VFX_SCENE_PATH) as PackedScene
	if packed == null:
		return
	var vfx_node: Node = packed.instantiate()
	if vfx_node is Node3D:
		var vfx_3d: Node3D = vfx_node as Node3D
		spawn_parent.add_child(vfx_3d)
		if vfx_3d.is_inside_tree():
			vfx_3d.global_position = world_pos
		else:
			vfx_3d.position = world_pos
		vfx_3d.scale = Vector3(2.2, 2.2, 2.2)
		if vfx_3d.has_method("configure_surface_normal"):
			vfx_3d.call("configure_surface_normal", -_dash_dir)
	else:
		vfx_node.free()


func _play_sfx(event_name: String, world_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node != null and is_instance_valid(node) and node.has_method("play_pile_bunker_sfx"):
			node.call("play_pile_bunker_sfx", event_name, world_pos)


func _extract_target_armor_color(target: Node3D) -> Color:
	var fallback := Color(0.35, 0.38, 0.32, 1.0)
	if target == null or not is_instance_valid(target):
		return fallback
	var assembler: Node = target.call("get_at_assembler") as Node if target.has_method("get_at_assembler") else target.get_node_or_null("ATAssembler")
	if assembler != null and is_instance_valid(assembler) and assembler.has_method("get_part"):
		var torso_part: Variant = assembler.call("get_part", "torso")
		if torso_part != null and "base_albedo" in torso_part:
			var col_val: Variant = torso_part.get("base_albedo")
			if col_val is Color:
				return col_val as Color
	return fallback


func _is_grabbed_target_valid_and_alive() -> bool:
	var target: Node3D = get_grabbed_target()
	if target == null:
		return false
	return _is_mech_node_alive(target)


func _is_mech_node_alive(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.has_method("get_part_damage_component"):
		var pdc: Variant = node.call("get_part_damage_component")
		if pdc != null and is_instance_valid(pdc) and pdc.has_method("is_destroyed"):
			if bool(pdc.call("is_destroyed")):
				return false
	if node.has_method("is_destroyed") and bool(node.call("is_destroyed")):
		return false
	return true


func _is_owner_destroyed() -> bool:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return true
	return not _is_mech_node_alive(_owner_mech)


func _is_owner_grabbed() -> bool:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return false
	if _owner_mech.has_method("is_grabbed_by_pile_bunker"):
		return bool(_owner_mech.call("is_grabbed_by_pile_bunker"))
	return false


func _is_interruptible_by_integrity_loss() -> bool:
	return (
		_state == STATE_DASHING
		or _state == STATE_GRABBING
		or _state == STATE_CHARGING
		or _state == STATE_STRIKING
		or _state == STATE_RECOVERING
	)


func _get_owner_part_damage_component() -> Node:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return null
	if _owner_mech.has_method("get_part_damage_component"):
		return _owner_mech.call("get_part_damage_component") as Node
	return _owner_mech.get_node_or_null("PartDamageComponent")


func _get_owner_team_id() -> int:
	if _owner_mech != null and is_instance_valid(_owner_mech) and "team_id" in _owner_mech:
		return int(_owner_mech.get("team_id"))
	return -1


func _get_leg_speed_multiplier() -> float:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return 1.0
	if _owner_mech.has_method("get_part_damage_component"):
		var pdc: Variant = _owner_mech.call("get_part_damage_component")
		if pdc != null and is_instance_valid(pdc) and pdc.has_method("get_move_speed_multiplier"):
			return clampf(float(pdc.call("get_move_speed_multiplier")), 0.2, 2.0)
	return 1.0


func _get_arm_cooldown_multiplier() -> float:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return 1.0
	if _owner_mech.has_method("get_part_damage_component"):
		var pdc: Variant = _owner_mech.call("get_part_damage_component")
		if pdc != null and is_instance_valid(pdc) and pdc.has_method("get_reload_time_multiplier"):
			return clampf(float(pdc.call("get_reload_time_multiplier")), 0.5, 3.0)
	return 1.0


func _get_owner_world_pos() -> Vector3:
	if _owner_mech == null or not is_instance_valid(_owner_mech):
		return Vector3.ZERO
	return _owner_mech.global_position if _owner_mech.is_inside_tree() else _owner_mech.position


func _get_node_world_pos(node: Node3D) -> Vector3:
	if node == null or not is_instance_valid(node):
		return Vector3.ZERO
	return node.global_position if node.is_inside_tree() else node.position


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	if _owner_mech != null and is_instance_valid(_owner_mech):
		return _owner_mech.get_parent()
	return get_parent()
