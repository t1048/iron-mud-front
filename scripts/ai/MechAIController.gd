class_name MechAIController
extends Node

## Role-based AI controller that drives a MechBase exclusively through MechInputState
## and the mech's own support equipment methods (repair torch, smoke launcher, ammo pack).

const ROLE_ASSAULT := "assault"
const ROLE_HEAVY := "heavy"
const ROLE_SUPPORT := "support"

const CMD_ATTACK := "ATTACK"
const CMD_REGROUP := "REGROUP"
const CMD_REPAIR := "REPAIR"
const CMD_DEFEND := "DEFEND"

const SMOKE_CQB_VISIBLE_RANGE: float = 12.0
const SMOKE_DUPLICATE_GUARD_RADIUS: float = 12.0
const AMMO_PACK_ALLY_RANGE: float = 12.0
const RECON_ENGAGE_ENEMY_RANGE: float = 38.0
const RAYCAST_THROTTLE_INTERVAL: int = 4

@export_group("Balance Parameters")
@export var aim_inaccuracy_deg: float = 3.5
@export var smoke_return_fire_inaccuracy_deg: float = 9.5
@export var engage_range: float = 55.0
@export var decision_interval: float = 0.25
@export var retreat_hp_ratio: float = 0.25
@export var resupply_ammo_ratio: float = 0.20
@export var resupply_full_ratio: float = 0.85

@export_group("Role Tuning")
@export var heavy_preferred_min_range: float = 35.0
@export var heavy_preferred_max_range: float = 60.0
@export var heavy_anchor_min_range: float = 14.0
@export var assault_engage_distance: float = 16.0
@export var pile_bunker_dash_range: float = 11.0
@export var pile_bunker_aim_tolerance_deg: float = 22.0
@export var pile_bunker_chase_range: float = 36.0
@export var support_repair_distance: float = 5.5
@export var support_follow_distance: float = 10.0
@export var support_low_ammo_ratio: float = 0.35
@export var support_smoke_hp_ratio: float = 0.70
@export var waypoint_reach_distance: float = 3.5
@export var auto_step_in_physics: bool = true
@export var scramble_surround_radius: float = 10.0

@export_group("Gadget & Countermeasure AI")
@export var ai_flare_reaction_chance: float = 0.78
@export var ai_flare_cooldown: float = 8.0
@export var ai_flare_check_interval: float = 0.35
@export var ai_javelin_cooldown: float = 8.0

var _mech: MechBase = null
var _role_id: String = ROLE_ASSAULT
var _callsign: String = ""
var _blackboard: AIBlackboard = null

var _current_goal: String = "IDLE"
var _target_position: Vector3 = Vector3.ZERO
var _has_target_position: bool = false
var _combat_target: Node3D = null
var _repair_target: Node3D = null

var _path: PackedVector3Array = PackedVector3Array()
var _path_index: int = 0
var _path_destination: Vector3 = Vector3.INF

var _decision_timer: float = 0.0
var _aim_jitter_timer: float = 0.0
var _aim_jitter_offset: Vector2 = Vector2.ZERO
var _aim_jitter_norm: Vector2 = Vector2.ZERO
var _flare_cooldown_timer: float = 0.0
var _flare_check_timer: float = 0.0
var _x_gadget_cooldown_timer: float = 0.0
var _javelin_cooldown_timer: float = 0.0
var _firing_at_muzzle_flash_in_smoke: bool = false
var _local_radio_order: Dictionary = {}
var _last_input_state: MechInputState = MechInputState.new()
var _stance_active: bool = false
var _obstacle_avoider: RefCounted = null
var _avoider_checked: bool = false
var _stuck_timer: float = 0.0
var _stuck_anchor_pos: Vector3 = Vector3.INF
var _unstuck_timer: float = 0.0
var _unstuck_dir: Vector3 = Vector3.ZERO
var _unstuck_side: float = 1.0
var _blocking_barricade: Node3D = null
var _pile_bunker_prev_fire: bool = false
var _raycast_frame_counter: int = 0
var _raycast_phase: int = 0
var _avoidance_cache_valid: bool = false
var _avoidance_cached_dir: Vector3 = Vector3.ZERO
var _avoidance_last_desired: Vector3 = Vector3.ZERO
var _los_cache: Dictionary = {}
var _los_ray_query: PhysicsRayQueryParameters3D = null
var _combat_locked: bool = false


func _physics_process(delta: float) -> void:
	if not auto_step_in_physics:
		return
	if _mech == null or not is_instance_valid(_mech):
		return
	if _blackboard == null:
		return
	step_ai(delta, _blackboard, true)


func bind_mech(mech: MechBase, role_id: String = "", callsign: String = "") -> void:
	_mech = mech
	var resolved_role: String = role_id.strip_edges().to_lower()
	if resolved_role.is_empty() and mech != null:
		resolved_role = mech.get_role_id().strip_edges().to_lower()
	if resolved_role.is_empty():
		resolved_role = ROLE_ASSAULT
	_role_id = resolved_role

	if not callsign.strip_edges().is_empty():
		_callsign = callsign.strip_edges()
	elif _callsign.is_empty():
		_callsign = "AI-%s" % _role_id.to_upper()

	_decision_timer = 0.0
	_path = PackedVector3Array()
	_path_index = 0
	_path_destination = Vector3.INF
	_stuck_timer = 0.0
	_stuck_anchor_pos = Vector3.INF
	_unstuck_timer = 0.0
	_unstuck_dir = Vector3.ZERO
	_blocking_barricade = null
	_pile_bunker_prev_fire = false
	_raycast_phase = absi(get_instance_id()) % RAYCAST_THROTTLE_INTERVAL
	_raycast_frame_counter = 0
	_avoidance_cache_valid = false
	_avoidance_cached_dir = Vector3.ZERO
	_avoidance_last_desired = Vector3.ZERO
	_los_cache.clear()


func get_bound_mech() -> MechBase:
	return _mech


func set_blackboard(blackboard: AIBlackboard) -> void:
	_blackboard = blackboard


func set_combat_locked(locked: bool) -> void:
	_combat_locked = locked
	if _combat_locked:
		_current_goal = "PRE_MATCH_WAIT"
		_combat_target = null
		_repair_target = null
		_stance_active = false
		_pile_bunker_prev_fire = false
		_last_input_state = MechInputState.new()


func is_combat_locked() -> bool:
	return _combat_locked


func apply_radio_order(order: Dictionary) -> void:
	if order.is_empty():
		clear_radio_order()
		return
	var cmd: String = str(order.get("command_id", "")).strip_edges().to_upper()
	if cmd.is_empty():
		clear_radio_order()
		return
	_local_radio_order = order.duplicate(true)
	_local_radio_order["command_id"] = cmd
	_decision_timer = 0.0

	# Immediately reflect order goal & target position so callers querying getters
	# right after apply_radio_order() observe the updated tactical intent.
	_apply_order_preview(_local_radio_order, _blackboard)


func clear_radio_order() -> void:
	_local_radio_order = {}
	_decision_timer = 0.0


func step_ai(delta: float, blackboard: AIBlackboard, apply_to_mech: bool = true) -> MechInputState:
	var input_state := MechInputState.new()
	if _mech == null or not is_instance_valid(_mech):
		_last_input_state = input_state
		_stance_active = false
		return input_state

	var dt: float = maxf(0.0, delta)
	_raycast_frame_counter += 1
	if _los_cache.size() > 16:
		_los_cache.clear()
	var pdc: PartDamageComponent = _mech.get_part_damage_component()
	if pdc != null and pdc.is_destroyed():
		_current_goal = "DESTROYED"
		_combat_target = null
		_repair_target = null
		_stance_active = false
		_pile_bunker_prev_fire = false
		_last_input_state = input_state
		if apply_to_mech and dt > 0.0:
			_mech.apply_input(input_state, dt)
		return input_state

	if _combat_locked:
		_current_goal = "PRE_MATCH_WAIT"
		_combat_target = null
		_repair_target = null
		_stance_active = false
		_pile_bunker_prev_fire = false
		_last_input_state = input_state
		if apply_to_mech and dt > 0.0:
			_mech.apply_input(input_state, dt)
		return input_state

	var bb: AIBlackboard = blackboard if blackboard != null else _blackboard
	if bb == null:
		bb = AIBlackboard.new()
		bb.team_id = _mech.team_id

	var tree: SceneTree = _mech.get_tree() if _mech.is_inside_tree() else null
	bb.sync_from_world_state(tree)

	_flare_cooldown_timer = maxf(0.0, _flare_cooldown_timer - dt)
	_flare_check_timer = maxf(0.0, _flare_check_timer - dt)
	_x_gadget_cooldown_timer = maxf(0.0, _x_gadget_cooldown_timer - dt)
	_javelin_cooldown_timer = maxf(0.0, _javelin_cooldown_timer - dt)

	# Immediate reaction if scramble defense just activated for this mech
	if bb.is_mech_assigned_to_scramble(_mech) and _current_goal != "SCRAMBLE_DEFENSE":
		_decision_timer = 0.0

	_decision_timer -= dt
	if _decision_timer <= 0.0:
		_decision_timer = maxf(0.05, decision_interval)
		_evaluate_tactical_decision(bb)

	_update_aim_jitter(dt)
	_build_input_state(dt, bb, input_state)

	_stance_active = input_state.anchor_pressed
	_last_input_state = input_state

	if apply_to_mech and dt > 0.0:
		_mech.apply_input(input_state, dt)

	return input_state


func get_current_goal() -> String:
	return _current_goal


func get_target_position() -> Vector3:
	return _target_position


func get_role_id() -> String:
	return _role_id


func get_callsign() -> String:
	return _callsign


func get_last_input_state() -> MechInputState:
	return _last_input_state


func is_stance_active() -> bool:
	return _stance_active


func is_firing_through_smoke_at_muzzle_flash() -> bool:
	return _firing_at_muzzle_flash_in_smoke


func get_effective_aim_inaccuracy_deg() -> float:
	var base_deg: float = maxf(0.0, aim_inaccuracy_deg)
	if _firing_at_muzzle_flash_in_smoke:
		return base_deg + maxf(0.0, smoke_return_fire_inaccuracy_deg)
	return base_deg


func is_target_obscured(from_pos: Vector3, to_pos: Vector3, blackboard: AIBlackboard, target_node: Node3D = null) -> bool:
	if not _is_raw_smoke_obscured(from_pos, to_pos, blackboard):
		return false

	# Exception (a): Close-quarters <= 12.0m is NOT obscured by smoke.
	if from_pos.distance_to(to_pos) <= SMOKE_CQB_VISIBLE_RANGE:
		return false

	# Exception (b): Friendly ReconSensorBeacon reveals targets inside smoke.
	if _is_point_detected_by_friendly_recon(to_pos, blackboard):
		return false

	# Exception (c): Muzzle-flash reveal allows spotting/returning fire through smoke (with reduced accuracy).
	if _is_target_muzzle_flash_revealed(target_node):
		return false

	return true


func _is_muzzle_flash_only_through_smoke(from_pos: Vector3, to_pos: Vector3, blackboard: AIBlackboard, target_node: Node3D) -> bool:
	if not _is_target_muzzle_flash_revealed(target_node):
		return false
	if not _is_raw_smoke_obscured(from_pos, to_pos, blackboard):
		return false
	if from_pos.distance_to(to_pos) <= SMOKE_CQB_VISIBLE_RANGE:
		return false
	if _is_point_detected_by_friendly_recon(to_pos, blackboard):
		return false
	return true


func _is_raw_smoke_obscured(from_pos: Vector3, to_pos: Vector3, blackboard: AIBlackboard) -> bool:
	var from_eye: Vector3 = from_pos + Vector3(0.0, 1.5, 0.0)
	var to_eye: Vector3 = to_pos + Vector3(0.0, 1.5, 0.0)
	var midpoint: Vector3 = (from_pos + to_pos) * 0.5
	var mid_eye: Vector3 = (from_eye + to_eye) * 0.5

	var clouds: Array = _get_active_smoke_clouds(blackboard)
	for cloud: Variant in clouds:
		if not is_instance_valid(cloud) or not (cloud is Object):
			continue
		var obj: Object = cloud as Object
		if "is_expired" in obj and bool(obj.get("is_expired")):
			continue
		if obj.has_method("is_point_obscured"):
			if bool(obj.call("is_point_obscured", midpoint)):
				return true
			if bool(obj.call("is_point_obscured", mid_eye)):
				return true
			if bool(obj.call("is_point_obscured", to_pos)):
				return true
			if bool(obj.call("is_point_obscured", to_eye)):
				return true
		if obj.has_method("is_segment_obscured"):
			if bool(obj.call("is_segment_obscured", from_pos, to_pos)):
				return true
			if bool(obj.call("is_segment_obscured", from_eye, to_eye)):
				return true
	return false


func _get_active_smoke_clouds(blackboard: AIBlackboard) -> Array:
	if blackboard != null and not blackboard.smoke_clouds.is_empty():
		return blackboard.smoke_clouds
	if _mech != null and is_instance_valid(_mech) and _mech.is_inside_tree():
		var tree: SceneTree = _mech.get_tree()
		if tree != null:
			return tree.get_nodes_in_group("smoke_clouds")
	return []


func _is_point_detected_by_friendly_recon(point: Vector3, blackboard: AIBlackboard) -> bool:
	var observer_team: int = _mech.team_id if (_mech != null and is_instance_valid(_mech)) else (blackboard.team_id if blackboard != null else 0)
	var tree: SceneTree = _mech.get_tree() if (_mech != null and is_instance_valid(_mech) and _mech.is_inside_tree()) else null
	if blackboard != null:
		return blackboard.is_point_detected_by_recon(point, observer_team, tree)
	if tree == null:
		return false
	for sensor: Variant in tree.get_nodes_in_group("recon_sensors"):
		if not AIBlackboard._is_valid_recon_sensor(sensor):
			continue
		var obj: Object = sensor as Object
		if "team_id" in obj and int(obj.get("team_id")) != observer_team:
			continue
		if obj.has_method("is_point_detected") and bool(obj.call("is_point_detected", point)):
			return true
	return false


func _is_target_muzzle_flash_revealed(target_node: Node3D) -> bool:
	if target_node == null or not is_instance_valid(target_node):
		return false
	return target_node.has_method("is_muzzle_flash_revealed") and bool(target_node.call("is_muzzle_flash_revealed"))


func _evaluate_tactical_decision(bb: AIBlackboard) -> void:
	_combat_target = null
	_repair_target = null

	# Top tactical priority: Dynamic Scramble Defense when friendly core is attacked / intruded.
	if bb.is_mech_assigned_to_scramble(_mech):
		_evaluate_scramble_defense(bb)
		return

	var active_order: Dictionary = _resolve_active_radio_order(bb)
	if not active_order.is_empty():
		_evaluate_radio_order(active_order, bb)
		return

	# Survival check: retreat to nearest available repair station or base supply zone
	# when torso HP is critical or equipped Pile Bunker is integrity-locked (<30% part HP).
	var hp_ratio: float = _get_torso_hp_ratio(_mech)
	var pb_locked: bool = _is_pile_bunker_integrity_locked()
	if hp_ratio <= retreat_hp_ratio or pb_locked:
		var repair_pos: Vector3 = _resolve_repair_position(bb)
		if repair_pos.is_finite():
			_current_goal = "RETREAT_REPAIR"
			_set_move_target(repair_pos, bb)
			_combat_target = null if pb_locked else _find_best_combat_target(bb, engage_range, false)
			return

	# Ammo resupply check: visit nearest available friendly ammo_loadout station (or base) when low on ammo.
	if _should_retreat_for_ammo(bb):
		var ammo_pos: Vector3 = _resolve_ammo_resupply_position(bb)
		if ammo_pos.is_finite():
			_current_goal = "RETREAT_RESUPPLY"
			_set_move_target(ammo_pos, bb)
			_combat_target = _find_best_combat_target(bb, engage_range, false)
			return

	match _role_id:
		ROLE_HEAVY:
			_evaluate_heavy_role(bb)
		ROLE_SUPPORT:
			_evaluate_support_role(bb)
		_:
			_evaluate_assault_role(bb)


func _evaluate_scramble_defense(bb: AIBlackboard) -> void:
	_current_goal = "SCRAMBLE_DEFENSE"
	var core_pos: Vector3 = bb.scramble_target_pos
	if is_instance_valid(bb.friendly_core) and bb.friendly_core is Node3D:
		core_pos = _get_node_pos(bb.friendly_core as Node3D)

	# Identify the core attacker: explicit attacker node > nearest alive enemy to friendly core > any combat target
	var attacker: Node3D = null
	if bb.scramble_target_node != null and is_instance_valid(bb.scramble_target_node) and _is_combat_target_alive(bb.scramble_target_node):
		attacker = bb.scramble_target_node
	else:
		attacker = _find_nearest_enemy_to_point(bb, core_pos, 90.0)

	if attacker != null:
		_combat_target = attacker
		var att_pos: Vector3 = _get_node_pos(attacker)
		var responder_idx: int = bb.get_scramble_responder_index(_mech)
		var intercept_pos: Vector3 = att_pos
		if responder_idx > 0:
			# Fan out responders around the attacker to surround rather than stack.
			var dir_to_core: Vector3 = core_pos - att_pos
			dir_to_core.y = 0.0
			if dir_to_core.length_squared() < 0.01:
				dir_to_core = Vector3(0.0, 0.0, 1.0)
			else:
				dir_to_core = dir_to_core.normalized()
			var flank_sign: float = 1.0 if (responder_idx % 2 == 1) else -1.0
			var flank_dir: Vector3 = dir_to_core.rotated(Vector3.UP, deg_to_rad(55.0 * flank_sign))
			intercept_pos = att_pos + flank_dir * clampf(scramble_surround_radius, 5.0, 16.0)
		_set_move_target(intercept_pos, bb)
	else:
		_combat_target = _find_best_combat_target(bb, maxf(engage_range, heavy_preferred_max_range), _role_id == ROLE_HEAVY)
		_set_move_target(core_pos, bb)


func _evaluate_radio_order(order: Dictionary, bb: AIBlackboard) -> void:
	var cmd: String = str(order.get("command_id", "")).strip_edges().to_upper()
	var order_target: Vector3 = _dict_vec3(order, "target_position", Vector3.INF)
	var issuer_pos: Vector3 = _dict_vec3(order, "issuer_position", Vector3.INF)

	match cmd:
		CMD_ATTACK:
			var attack_pos: Vector3 = order_target
			if not attack_pos.is_finite() or attack_pos == Vector3.ZERO:
				var plant_pos: Vector3 = _find_best_uncaptured_plant_pos(bb)
				if plant_pos.is_finite():
					attack_pos = plant_pos
				elif is_instance_valid(bb.enemy_core) and bb.enemy_core is Node3D:
					attack_pos = _get_node_pos(bb.enemy_core as Node3D)
			if _role_id == ROLE_SUPPORT:
				_current_goal = "ORDER_ESCORT"
				var wounded: Node3D = _find_most_needy_ally(bb)
				if wounded != null:
					_repair_target = wounded
					_set_move_target(_get_node_pos(wounded), bb)
				elif attack_pos.is_finite():
					_set_move_target(attack_pos, bb)
				_combat_target = _find_best_combat_target(bb, engage_range * 0.75, false)
			else:
				_current_goal = "ORDER_ATTACK"
				if attack_pos.is_finite():
					_set_move_target(attack_pos, bb)
				var scan_range: float = maxf(engage_range, heavy_preferred_max_range) if _role_id == ROLE_HEAVY else engage_range
				_combat_target = _find_best_combat_target(bb, scan_range, _role_id == ROLE_HEAVY)

		CMD_REGROUP:
			_current_goal = "ORDER_REGROUP"
			var rally_pos: Vector3 = issuer_pos if issuer_pos.is_finite() else order_target
			if rally_pos.is_finite():
				_set_move_target(rally_pos, bb)
			if _role_id == ROLE_SUPPORT:
				_repair_target = _find_most_needy_ally(bb)
			_combat_target = _find_best_combat_target(bb, engage_range, _role_id == ROLE_HEAVY)

		CMD_REPAIR:
			var target_pos: Vector3 = issuer_pos if issuer_pos.is_finite() else order_target
			if _role_id == ROLE_SUPPORT:
				_current_goal = "ORDER_REPAIR"
				var issuer_ally: Node3D = _find_repair_order_target(order, bb)
				if issuer_ally != null:
					_repair_target = issuer_ally
					_set_move_target(_get_node_pos(issuer_ally), bb)
				elif target_pos.is_finite():
					_set_move_target(target_pos, bb)
				_combat_target = _find_best_combat_target(bb, engage_range * 0.7, false)
			else:
				_current_goal = "ORDER_COVER"
				if target_pos.is_finite():
					_set_move_target(target_pos, bb)
				_combat_target = _find_best_combat_target(bb, engage_range, _role_id == ROLE_HEAVY)

		CMD_DEFEND:
			_current_goal = "ORDER_DEFEND"
			var ref_pos: Vector3 = order_target if (order_target.is_finite() and order_target != Vector3.ZERO) else _get_node_pos(_mech)
			var defend_pos: Vector3 = _find_defend_position(ref_pos, bb)
			if not defend_pos.is_finite():
				defend_pos = order_target if order_target.is_finite() else (issuer_pos if issuer_pos.is_finite() else _get_node_pos(_mech))
			_set_move_target(defend_pos, bb)
			if _role_id == ROLE_SUPPORT:
				_repair_target = _find_most_needy_ally(bb)
			var scan_range: float = maxf(engage_range, heavy_preferred_max_range) if _role_id == ROLE_HEAVY else engage_range
			_combat_target = _find_best_combat_target(bb, scan_range, _role_id == ROLE_HEAVY)

		_:
			_evaluate_assault_role(bb)


func _evaluate_assault_role(bb: AIBlackboard) -> void:
	_combat_target = _find_best_combat_target(bb, engage_range, false)

	if _has_pile_bunker() and not _is_pile_bunker_integrity_locked() and _combat_target != null:
		var dist_to_enemy: float = _get_node_pos(_mech).distance_to(_get_node_pos(_combat_target))
		if dist_to_enemy <= pile_bunker_chase_range:
			_current_goal = "ENGAGE_ENEMY"
			_set_move_target(_get_node_pos(_combat_target), bb)
			return

	var total_plants: int = bb.get_total_plant_count()
	var friendly_plants: int = bb.get_friendly_plant_count()
	var has_all_plants: bool = total_plants > 0 and friendly_plants >= total_plants
	var has_majority: bool = total_plants > 0 and friendly_plants > int(total_plants / 2)

	# In frontline push, advance sequentially through uncaptured frontline plants first unless all/majority secured.
	var frontline_plant: Variant = bb.get_frontline_push_plant()
	if frontline_plant != null and not has_all_plants:
		# If majority is held and enemy core is close, allow pushing core; otherwise push frontline plant.
		if not has_majority or not _is_valid_enemy_core(bb.enemy_core):
			_current_goal = "CAPTURE_PLANT"
			_set_move_target(AIBlackboard.get_plant_position(frontline_plant), bb)
			return

	if has_majority and _is_valid_enemy_core(bb.enemy_core):
		_current_goal = "PUSH_CORE"
		_set_move_target(_get_node_pos(bb.enemy_core as Node3D), bb)
		return

	var plant_pos: Vector3 = _find_best_uncaptured_plant_pos(bb)
	if plant_pos.is_finite():
		_current_goal = "CAPTURE_PLANT"
		_set_move_target(plant_pos, bb)
		return

	if _is_valid_enemy_core(bb.enemy_core):
		_current_goal = "PUSH_CORE"
		_set_move_target(_get_node_pos(bb.enemy_core as Node3D), bb)
		return

	if _combat_target != null:
		_current_goal = "ENGAGE_ENEMY"
		_set_move_target(_get_node_pos(_combat_target), bb)
		return

	_current_goal = "PATROL"
	_has_target_position = false


func _evaluate_heavy_role(bb: AIBlackboard) -> void:
	var scan_range: float = maxf(engage_range, heavy_preferred_max_range)
	_combat_target = _find_best_combat_target(bb, scan_range, true)

	if _combat_target != null:
		if _combat_target == bb.enemy_core:
			_current_goal = "SIEGE_CORE"
		elif _is_defense_turret(_combat_target):
			_current_goal = "DESTROY_TURRET"
		else:
			_current_goal = "ENGAGE_HEAVY"
		_set_move_target(_get_node_pos(_combat_target), bb)
		return

	var total_plants: int = bb.get_total_plant_count()
	var friendly_plants: int = bb.get_friendly_plant_count()
	var has_majority: bool = total_plants > 0 and friendly_plants > int(total_plants / 2)

	if has_majority and _is_valid_enemy_core(bb.enemy_core):
		_current_goal = "SIEGE_CORE"
		_set_move_target(_get_node_pos(bb.enemy_core as Node3D), bb)
		return

	var anchor_pos: Vector3 = bb.get_frontline_anchor_pos(16.0)
	if anchor_pos.is_finite():
		_current_goal = "HOLD_LANE"
		_set_move_target(anchor_pos, bb)
		return

	var lane_pos: Vector3 = _find_best_uncaptured_plant_pos(bb)
	if lane_pos.is_finite():
		_current_goal = "HOLD_LANE"
		_set_move_target(lane_pos, bb)
		return

	if _is_valid_enemy_core(bb.enemy_core):
		_current_goal = "SIEGE_CORE"
		_set_move_target(_get_node_pos(bb.enemy_core as Node3D), bb)
		return

	_current_goal = "HOLD_LANE"
	_has_target_position = false


func _evaluate_support_role(bb: AIBlackboard) -> void:
	_combat_target = _find_best_combat_target(bb, engage_range * 0.75, false)

	var needy_ally: Node3D = _find_most_needy_ally(bb)
	if needy_ally != null:
		_repair_target = needy_ally
		_current_goal = "REPAIR_ALLY"
		_set_move_target(_get_node_pos(needy_ally), bb)
		return

	var escort_ally: Node3D = _find_frontline_ally(bb)
	if escort_ally != null:
		_current_goal = "ESCORT_ALLY"
		_set_move_target(_get_node_pos(escort_ally), bb)
		return

	var plant_pos: Vector3 = _find_best_uncaptured_plant_pos(bb)
	if plant_pos.is_finite():
		_current_goal = "SUPPORT_ADVANCE"
		_set_move_target(plant_pos, bb)
		return

	_current_goal = "SUPPORT_STANDBY"
	_has_target_position = false


func _build_input_state(dt: float, bb: AIBlackboard, input_state: MechInputState) -> void:
	var my_pos: Vector3 = _get_node_pos(_mech)
	var actively_repairing: bool = false

	# While executing a Pile Bunker dash/grab/strike or being grabbed, avoid conflicting movement/aim spam.
	if _is_pile_bunker_busy() or _is_grabbed_by_pile_bunker():
		var hold_yaw: float = _mech.global_rotation.y if _mech.is_inside_tree() else _mech.rotation.y
		if _mech.upper_body != null:
			hold_yaw = wrapf(hold_yaw + _mech.upper_body.rotation.y, -PI, PI)
		input_state.aim_yaw = hold_yaw
		input_state.aim_pitch = 0.0
		input_state.has_aim_point = false
		input_state.fire_pressed = false
		input_state.reload_pressed = false
		input_state.anchor_pressed = false
		input_state.move_dir = Vector2.ZERO
		_stuck_timer = 0.0
		_stuck_anchor_pos = my_pos
		_pile_bunker_prev_fire = false
		return

	var using_pile_bunker: bool = _has_pile_bunker()

	# Support equipment execution (repair torch, smoke launcher, ammo pack)
	if _role_id == ROLE_SUPPORT:
		actively_repairing = _execute_support_actions(dt, bb, my_pos)

	# Validate combat target visibility & range every step (smoke + static geometry LOS)
	var valid_combat_target: Node3D = null
	if _combat_target != null and is_instance_valid(_combat_target) and _is_combat_target_alive(_combat_target):
		var target_pos: Vector3 = _get_node_pos(_combat_target)
		var max_fire_range: float = maxf(engage_range, heavy_preferred_max_range) if _role_id == ROLE_HEAVY else engage_range
		var dist_to_target: float = my_pos.distance_to(target_pos)
		if dist_to_target <= max_fire_range and not is_target_obscured(my_pos, target_pos, bb, _combat_target) and _has_line_of_sight(my_pos, _combat_target, bb):
			valid_combat_target = _combat_target

	# Clear invalid or destroyed blocking barricade reference
	if _blocking_barricade != null:
		if not is_instance_valid(_blocking_barricade) or not _is_barricade_intact(_blocking_barricade) or my_pos.distance_to(_get_node_pos(_blocking_barricade)) > 10.0:
			_blocking_barricade = null

	# Movement steering
	var desired_world_move: Vector3 = Vector3.ZERO
	var should_anchor: bool = false

	if using_pile_bunker and not _is_pile_bunker_integrity_locked() and _current_goal != "RETREAT_REPAIR" and valid_combat_target != null and not actively_repairing:
		var pb_target_pos: Vector3 = _get_node_pos(valid_combat_target)
		var pb_to_target: Vector3 = pb_target_pos - my_pos
		pb_to_target.y = 0.0
		var pb_dist: float = pb_to_target.length()
		if pb_dist > 1.8:
			if pb_dist > 14.0:
				desired_world_move = _compute_nav_direction(my_pos, pb_target_pos)
			else:
				desired_world_move = pb_to_target / pb_dist
			if desired_world_move.length_squared() > 0.001:
				desired_world_move = _apply_obstacle_avoidance(my_pos, desired_world_move)
	elif _role_id == ROLE_HEAVY and valid_combat_target != null:
		var target_pos: Vector3 = _get_node_pos(valid_combat_target)
		var to_target: Vector3 = target_pos - my_pos
		to_target.y = 0.0
		var dist: float = to_target.length()
		var high_threat: bool = _is_high_threat_target(valid_combat_target, bb)
		if dist > heavy_preferred_max_range:
			desired_world_move = _compute_nav_direction(my_pos, target_pos)
			if desired_world_move.length_squared() > 0.001:
				desired_world_move = _apply_obstacle_avoidance(my_pos, desired_world_move)
		elif dist < heavy_anchor_min_range and valid_combat_target != bb.enemy_core:
			# Back up gently to preserve firing lane distance instead of brawling CQB.
			if dist > 0.01:
				desired_world_move = -(to_target / dist) * 0.65
		elif high_threat:
			should_anchor = true
	elif _has_target_position:
		var has_core_los: bool = (valid_combat_target != null and valid_combat_target == bb.enemy_core)
		var stop_dist: float = _get_goal_stop_distance(has_core_los)
		var horiz_to_dest: Vector3 = _target_position - my_pos
		horiz_to_dest.y = 0.0
		if horiz_to_dest.length() > stop_dist:
			desired_world_move = _compute_nav_direction(my_pos, _target_position)
			if desired_world_move.length_squared() > 0.001:
				desired_world_move = _apply_obstacle_avoidance(my_pos, desired_world_move)

	# Stuck detection, automatic escape steering, and breaching blocking barricades
	if not should_anchor and not actively_repairing and desired_world_move.length_squared() > 0.001:
		desired_world_move = _update_stuck_recovery(dt, my_pos, desired_world_move)
	else:
		_stuck_timer = 0.0
		_stuck_anchor_pos = my_pos

	# Aiming
	var aim_yaw: float = _mech.global_rotation.y if _mech.is_inside_tree() else _mech.rotation.y
	if _mech.upper_body != null:
		aim_yaw = wrapf(aim_yaw + _mech.upper_body.rotation.y, -PI, PI)
	var current_facing_yaw: float = aim_yaw

	_firing_at_muzzle_flash_in_smoke = false
	var min_pitch_rad: float = deg_to_rad(_mech.weapon_pitch_min_deg)
	var max_pitch_rad: float = deg_to_rad(_mech.weapon_pitch_max_deg)
	if valid_combat_target != null and not actively_repairing:
		var aim_point: Vector3 = _get_aim_point_for_target(valid_combat_target, bb)
		var muzzle_origin: Vector3 = _get_muzzle_origin()
		_firing_at_muzzle_flash_in_smoke = _is_muzzle_flash_only_through_smoke(my_pos, _get_node_pos(valid_combat_target), bb, valid_combat_target)
		var extra_spread_deg: float = smoke_return_fire_inaccuracy_deg if _firing_at_muzzle_flash_in_smoke else 0.0
		var jittered_point: Vector3 = _apply_aim_inaccuracy(muzzle_origin, aim_point, extra_spread_deg)
		var to_aim: Vector3 = jittered_point - muzzle_origin
		var horiz_dist: float = Vector2(to_aim.x, to_aim.z).length()
		aim_yaw = atan2(-to_aim.x, -to_aim.z)
		input_state.aim_yaw = aim_yaw
		input_state.aim_pitch = clampf(atan2(to_aim.y, maxf(horiz_dist, 0.001)), min_pitch_rad, max_pitch_rad)
		input_state.aim_world_point = jittered_point
		input_state.has_aim_point = true
		if using_pile_bunker:
			var t_pos_pb: Vector3 = _get_node_pos(valid_combat_target)
			var dist_horiz_pb: float = Vector2(t_pos_pb.x - my_pos.x, t_pos_pb.z - my_pos.z).length()
			var yaw_err_pb: float = absf(wrapf(aim_yaw - current_facing_yaw, -PI, PI))
			input_state.fire_pressed = (
				dist_horiz_pb <= pile_bunker_dash_range
				and yaw_err_pb <= deg_to_rad(pile_bunker_aim_tolerance_deg)
				and _is_pile_bunker_ready()
				and not _pile_bunker_prev_fire
			)
		else:
			input_state.fire_pressed = true
	elif _blocking_barricade != null and is_instance_valid(_blocking_barricade) and not actively_repairing:
		var bar_point: Vector3 = _get_node_pos(_blocking_barricade) + Vector3(0.0, 0.6, 0.0)
		var muzzle_origin: Vector3 = _get_muzzle_origin()
		var to_bar: Vector3 = bar_point - muzzle_origin
		var horiz_dist: float = Vector2(to_bar.x, to_bar.z).length()
		aim_yaw = atan2(-to_bar.x, -to_bar.z)
		input_state.aim_yaw = aim_yaw
		input_state.aim_pitch = clampf(atan2(to_bar.y, maxf(horiz_dist, 0.001)), min_pitch_rad, max_pitch_rad)
		input_state.aim_world_point = bar_point
		input_state.has_aim_point = true
		if using_pile_bunker:
			var b_pos_pb: Vector3 = _get_node_pos(_blocking_barricade)
			var dist_horiz_bar: float = Vector2(b_pos_pb.x - my_pos.x, b_pos_pb.z - my_pos.z).length()
			var yaw_err_bar: float = absf(wrapf(aim_yaw - current_facing_yaw, -PI, PI))
			input_state.fire_pressed = (
				dist_horiz_bar <= pile_bunker_dash_range
				and yaw_err_bar <= deg_to_rad(pile_bunker_aim_tolerance_deg)
				and _is_pile_bunker_ready()
				and not _pile_bunker_prev_fire
			)
		else:
			input_state.fire_pressed = true
	elif actively_repairing and _repair_target != null and is_instance_valid(_repair_target):
		var ally_pos: Vector3 = _get_node_pos(_repair_target) + Vector3(0.0, 1.2, 0.0)
		var to_ally: Vector3 = ally_pos - _get_muzzle_origin()
		aim_yaw = atan2(-to_ally.x, -to_ally.z)
		input_state.aim_yaw = aim_yaw
		input_state.aim_pitch = 0.0
		input_state.has_aim_point = false
		input_state.fire_pressed = false
	elif desired_world_move.length_squared() > 0.001:
		aim_yaw = atan2(-desired_world_move.x, -desired_world_move.z)
		input_state.aim_yaw = aim_yaw
		input_state.aim_pitch = 0.0
		input_state.has_aim_point = false
		input_state.fire_pressed = false
	else:
		input_state.aim_yaw = aim_yaw
		input_state.aim_pitch = 0.0
		input_state.has_aim_point = false
		input_state.fire_pressed = false

	# Convert world horizontal move vector into MechInputState.move_dir relative to aim_yaw.
	if not should_anchor and desired_world_move.length_squared() > 0.001:
		var cam_forward := Vector3(-sin(input_state.aim_yaw), 0.0, -cos(input_state.aim_yaw))
		var cam_right := Vector3(cos(input_state.aim_yaw), 0.0, -sin(input_state.aim_yaw))
		var move_vec := Vector2(
			desired_world_move.dot(cam_right),
			desired_world_move.dot(cam_forward)
		)
		if move_vec.length() > 1.0:
			move_vec = move_vec.normalized()
		input_state.move_dir = move_vec
	else:
		input_state.move_dir = Vector2.ZERO

	input_state.anchor_pressed = should_anchor

	# Reload management
	var w_status: Dictionary = _mech.get_weapon_status()
	var is_melee_weapon: bool = using_pile_bunker or bool(w_status.get("is_melee", false))
	if not is_melee_weapon:
		var ammo_in_mag: int = int(w_status.get("ammo_in_mag", 0))
		var mag_size: int = int(w_status.get("mag_size", 0))
		var reserve_ammo: int = int(w_status.get("reserve_ammo", 0))
		var is_reloading: bool = bool(w_status.get("is_reloading", false))
		if not is_reloading and reserve_ammo > 0:
			if ammo_in_mag <= 0:
				input_state.reload_pressed = true
				input_state.fire_pressed = false
			elif not input_state.fire_pressed and mag_size > 0 and float(ammo_in_mag) / float(mag_size) < 0.3:
				input_state.reload_pressed = true

	_pile_bunker_prev_fire = input_state.fire_pressed if using_pile_bunker else false

	# Countermeasure chaff smoke & unified Q-gadget usage
	_apply_gadget_and_countermeasure_inputs(input_state, valid_combat_target, bb)


func _apply_gadget_and_countermeasure_inputs(input_state: MechInputState, valid_combat_target: Node3D, bb: AIBlackboard) -> void:
	if _mech == null or not is_instance_valid(_mech):
		return
	var warn: Dictionary = {}
	if _mech.has_method("get_missile_warning_state"):
		var raw_warn: Variant = _mech.call("get_missile_warning_state")
		if raw_warn is Dictionary:
			warn = raw_warn as Dictionary

	var my_pos: Vector3 = _get_node_pos(_mech)

	# 1. [X] Support / Countermeasure slot branched by equipped X-gadget
	var x_gadget: String = _mech.get_x_gadget() if _mech.has_method("get_x_gadget") else "flare"
	match x_gadget:
		"flare":
			var has_missile_threat: bool = (
				bool(warn.get("incoming_missile", false))
				or bool(warn.get("being_locked", false))
				or bool(warn.get("lock_warning", false))
			)
			if has_missile_threat and _flare_cooldown_timer <= 0.0 and _flare_check_timer <= 0.0:
				_flare_check_timer = maxf(0.1, ai_flare_check_interval)
				if randf() <= clampf(ai_flare_reaction_chance, 0.0, 1.0):
					input_state.use_flare = true
					_flare_cooldown_timer = maxf(1.5, ai_flare_cooldown)

		"smoke":
			if _x_gadget_cooldown_timer <= 0.0 and not _has_active_smoke_within(my_pos, SMOKE_DUPLICATE_GUARD_RADIUS, bb):
				var retreating_or_critical: bool = (_current_goal == "RETREAT_REPAIR" or _get_torso_hp_ratio(_mech) < 0.35)
				var covering_wounded_ally: bool = (
					_repair_target != null
					and is_instance_valid(_repair_target)
					and _is_ally_needs_repair(_repair_target)
					and my_pos.distance_to(_get_node_pos(_repair_target)) <= SMOKE_DUPLICATE_GUARD_RADIUS
					and (valid_combat_target != null or _has_nearby_enemy(bb, my_pos, engage_range))
				)
				if retreating_or_critical or covering_wounded_ally:
					input_state.use_flare = true
					_x_gadget_cooldown_timer = 2.5

		"recon_sensor":
			if _x_gadget_cooldown_timer <= 0.0:
				var enemy_in_smoke: bool = _has_smoke_obscured_enemy(my_pos, bb)
				var pushing_or_engaging: bool = (
					_current_goal in ["CAPTURE_PLANT", "PUSH_CORE", "ENGAGE_ENEMY", "ENGAGE_HEAVY", "ORDER_ATTACK", "SCRAMBLE_DEFENSE"]
					and _has_nearby_enemy(bb, my_pos, RECON_ENGAGE_ENEMY_RANGE)
					and not _is_point_detected_by_friendly_recon(my_pos, bb)
				)
				if enemy_in_smoke or pushing_or_engaging:
					input_state.use_flare = true
					_x_gadget_cooldown_timer = 3.0

		"ammo_pack":
			if _x_gadget_cooldown_timer <= 0.0:
				var needs_resupply: bool = _is_mech_low_ammo(_mech) or _is_mech_low_gadgets(_mech)
				if not needs_resupply and bb != null:
					for ally: Variant in bb.friendly_mechs:
						if is_instance_valid(ally) and ally != _mech and ally is Node3D and _is_mech_alive(ally as Node3D):
							var ally_node: Node3D = ally as Node3D
							if my_pos.distance_to(_get_node_pos(ally_node)) <= AMMO_PACK_ALLY_RANGE:
								if _is_mech_low_ammo(ally_node) or _is_mech_low_gadgets(ally_node):
									needs_resupply = true
									break
				if needs_resupply:
					input_state.use_flare = true
					_x_gadget_cooldown_timer = 2.0

	# 2. [Q] Unified Selectable Gadget behavior (shared rules with player)
	var q_gadget: String = _mech.get_q_gadget() if _mech.has_method("get_q_gadget") else ""
	match q_gadget:
		GadgetLoadoutComponent.GADGET_JAVELIN:
			# Hold Q to acquire visual lock, then release Q when red-locked to fire
			var gl: Node = _mech.get_gadget_loadout() if _mech.has_method("get_gadget_loadout") else null
			var has_ammo: bool = false
			if gl != null and "javelin_launcher" in gl:
				var jl: Variant = gl.get("javelin_launcher")
				if jl != null and is_instance_valid(jl) and "current_ammo" in jl:
					has_ammo = int(jl.get("current_ammo")) > 0 and float(jl.get("cooldown_remaining")) <= 0.0

			if bool(warn.get("lock_ready", false)):
				# Release Q on this tick to launch the locked missile
				input_state.use_gadget_q = false
				_javelin_cooldown_timer = maxf(4.0, ai_javelin_cooldown)
			elif has_ammo and _javelin_cooldown_timer <= 0.0 and valid_combat_target != null:
				var dist: float = my_pos.distance_to(_get_node_pos(valid_combat_target))
				if dist >= 18.0 and dist <= 105.0:
					input_state.use_gadget_q = true

		GadgetLoadoutComponent.GADGET_ROLLER_BOOST:
			if _has_target_position:
				var dist_to_goal: float = my_pos.distance_to(_target_position)
				if dist_to_goal >= 22.0 or _get_torso_hp_ratio(_mech) < 0.4:
					input_state.use_gadget_q = true

		GadgetLoadoutComponent.GADGET_SELF_REPAIR:
			var pdc: PartDamageComponent = _get_part_damage(_mech)
			if pdc != null and (_get_torso_hp_ratio(_mech) < 0.65 or pdc.is_part_broken(PartDamageComponent.PART_LEGS) or pdc.is_part_broken(PartDamageComponent.PART_ARMS)):
				input_state.use_gadget_q = true


func _execute_support_actions(dt: float, _bb: AIBlackboard, my_pos: Vector3) -> bool:
	var repaired_now: bool = false

	# Repair torch on wounded/broken ally (smoke & ammo_pack are handled via unified X-slot)
	if _repair_target != null and is_instance_valid(_repair_target) and _is_ally_needs_repair(_repair_target):
		var repair_range: float = 7.0
		if _mech.repair_torch != null and is_instance_valid(_mech.repair_torch):
			repair_range = _mech.repair_torch.repair_range
		var dist_to_ally: float = my_pos.distance_to(_get_node_pos(_repair_target))
		if dist_to_ally <= repair_range:
			var healed: float = _mech.use_repair_torch(dt, _repair_target)
			if healed > 0.0:
				repaired_now = true

	return repaired_now


func _apply_order_preview(order: Dictionary, bb: AIBlackboard) -> void:
	var cmd: String = str(order.get("command_id", "")).strip_edges().to_upper()
	var order_target: Vector3 = _dict_vec3(order, "target_position", Vector3.INF)
	var issuer_pos: Vector3 = _dict_vec3(order, "issuer_position", Vector3.INF)

	match cmd:
		CMD_ATTACK:
			_current_goal = "ORDER_ESCORT" if _role_id == ROLE_SUPPORT else "ORDER_ATTACK"
			if order_target.is_finite():
				_target_position = order_target
				_has_target_position = true
		CMD_REGROUP:
			_current_goal = "ORDER_REGROUP"
			if issuer_pos.is_finite():
				_target_position = issuer_pos
				_has_target_position = true
			elif order_target.is_finite():
				_target_position = order_target
				_has_target_position = true
		CMD_REPAIR:
			_current_goal = "ORDER_REPAIR" if _role_id == ROLE_SUPPORT else "ORDER_COVER"
			if issuer_pos.is_finite():
				_target_position = issuer_pos
				_has_target_position = true
			elif order_target.is_finite():
				_target_position = order_target
				_has_target_position = true
		CMD_DEFEND:
			_current_goal = "ORDER_DEFEND"
			if bb != null:
				var ref_pos: Vector3 = order_target if (order_target.is_finite() and order_target != Vector3.ZERO) else (_get_node_pos(_mech) if _mech != null else Vector3.ZERO)
				var defend_pos: Vector3 = _find_defend_position(ref_pos, bb)
				if defend_pos.is_finite():
					_target_position = defend_pos
					_has_target_position = true
					return
			if order_target.is_finite():
				_target_position = order_target
				_has_target_position = true
			elif issuer_pos.is_finite():
				_target_position = issuer_pos
				_has_target_position = true


func _resolve_active_radio_order(bb: AIBlackboard) -> Dictionary:
	var now: float = bb.current_time if bb != null else 0.0
	var local_valid: bool = _is_order_dict_active(_local_radio_order, bb.team_id, now)
	var bb_valid: bool = bb != null and bb.is_radio_order_active(now)

	if local_valid and bb_valid:
		var local_exp: float = float(_local_radio_order.get("expires_at", 0.0))
		var bb_exp: float = float(bb.active_radio_order.get("expires_at", 0.0))
		if bb_exp > local_exp:
			return bb.active_radio_order
		return _local_radio_order
	if local_valid:
		return _local_radio_order
	if not _local_radio_order.is_empty():
		_local_radio_order = {}
	if bb_valid:
		return bb.active_radio_order
	return {}


func _is_order_dict_active(order: Dictionary, my_team_id: int, now: float) -> bool:
	if order.is_empty():
		return false
	var cmd: String = str(order.get("command_id", "")).strip_edges().to_upper()
	if cmd.is_empty():
		return false
	if order.has("team_id") and int(order.get("team_id", my_team_id)) != my_team_id:
		return false
	var expires_at: float = float(order.get("expires_at", 0.0))
	if expires_at > 0.0 and now > 0.0 and now > expires_at:
		return false
	return true


func _find_best_combat_target(bb: AIBlackboard, max_range: float, prefer_high_threat: bool) -> Node3D:
	var my_pos: Vector3 = _get_node_pos(_mech)
	var best_target: Node3D = null
	var best_score: float = -INF

	for enemy: Variant in bb.enemy_mechs:
		if not is_instance_valid(enemy) or not (enemy is Node3D):
			continue
		var enemy_3d: Node3D = enemy as Node3D
		if enemy_3d == _mech or not _is_mech_alive(enemy_3d):
			continue
		var enemy_pos: Vector3 = _get_node_pos(enemy_3d)
		var dist: float = my_pos.distance_to(enemy_pos)
		if dist > max_range:
			continue
		if is_target_obscured(my_pos, enemy_pos, bb, enemy_3d):
			continue
		if not _has_line_of_sight(my_pos, enemy_3d, bb):
			continue

		var score: float = 100.0 - dist
		if prefer_high_threat:
			var enemy_role: String = _get_mech_role(enemy_3d)
			if enemy_role == ROLE_HEAVY:
				score += 35.0
			elif enemy_role == ROLE_SUPPORT:
				score += 12.0
		if score > best_score:
			best_score = score
			best_target = enemy_3d

	# Scan enemy defense turrets (prioritized by Heavy role to break defensive lines)
	var turrets: Array = bb.defense_turrets
	if turrets.is_empty() and _mech != null and _mech.is_inside_tree():
		var tree: SceneTree = _mech.get_tree()
		if tree != null:
			turrets = tree.get_nodes_in_group("defense_turret")

	for turret: Variant in turrets:
		if not is_instance_valid(turret) or not (turret is Node3D):
			continue
		var turret_3d: Node3D = turret as Node3D
		if "team_id" in turret_3d and int(turret_3d.get("team_id")) == bb.team_id:
			continue
		if not _is_combat_target_alive(turret_3d):
			continue
		var t_pos: Vector3 = _get_node_pos(turret_3d)
		var t_dist: float = my_pos.distance_to(t_pos)
		if t_dist > max_range:
			continue
		if is_target_obscured(my_pos, t_pos, bb, turret_3d):
			continue
		if not _has_line_of_sight(my_pos, turret_3d, bb):
			continue
		var t_score: float = 95.0 - t_dist + (40.0 if prefer_high_threat else 5.0)
		if t_score > best_score:
			best_score = t_score
			best_target = turret_3d

	if _is_valid_enemy_core(bb.enemy_core):
		var core_3d: Node3D = bb.enemy_core as Node3D
		var core_pos: Vector3 = _get_node_pos(core_3d)
		var core_dist: float = my_pos.distance_to(core_pos)
		if core_dist <= max_range and not is_target_obscured(my_pos, core_pos, bb, core_3d) and _has_line_of_sight(my_pos, core_3d, bb):
			var core_score: float = 90.0 - core_dist + (30.0 if prefer_high_threat else 0.0)
			if best_target == null or core_score > best_score:
				best_target = core_3d

	return best_target


func _find_nearest_enemy_to_point(bb: AIBlackboard, point: Vector3, max_radius: float) -> Node3D:
	if bb == null:
		return null
	var best: Node3D = null
	var best_dist_sq: float = max_radius * max_radius
	for enemy: Variant in bb.enemy_mechs:
		if not is_instance_valid(enemy) or not (enemy is Node3D):
			continue
		var enemy_3d: Node3D = enemy as Node3D
		if enemy_3d == _mech or not _is_mech_alive(enemy_3d):
			continue
		var d_sq: float = _get_node_pos(enemy_3d).distance_squared_to(point)
		if d_sq <= best_dist_sq:
			best_dist_sq = d_sq
			best = enemy_3d
	return best


func _is_high_threat_target(target: Node3D, bb: AIBlackboard) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if bb != null and target == bb.enemy_core:
		return true
	if _is_defense_turret(target):
		return true
	if target is MechBase or target.has_method("get_role_id"):
		return true
	return false


func _is_defense_turret(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	return node.is_in_group("defense_turret") or node.has_method("is_operational")


func _find_best_uncaptured_plant_pos(bb: AIBlackboard) -> Vector3:
	if bb == null or bb.plants.is_empty():
		return Vector3.INF
	var my_pos: Vector3 = _get_node_pos(_mech)
	var best_pos: Vector3 = Vector3.INF
	var best_score: float = INF

	for plant: Variant in bb.plants:
		var owner_team: int = AIBlackboard.get_plant_owner_team(plant)
		var contested: bool = AIBlackboard.is_plant_contested(plant)
		if owner_team == bb.team_id and not contested:
			continue
		var pos: Vector3 = AIBlackboard.get_plant_position(plant)
		var dist: float = my_pos.distance_to(pos)
		# Slightly prefer neutral or contested plants to contest/secure quickly.
		var weight: float = dist - (8.0 if contested else 0.0)
		if weight < best_score:
			best_score = weight
			best_pos = pos
	return best_pos


func _find_defend_position(ref_pos: Vector3, bb: AIBlackboard) -> Vector3:
	if bb == null:
		return Vector3.INF
	var best_plant_pos: Vector3 = Vector3.INF
	var best_dist: float = INF
	for plant: Variant in bb.plants:
		if AIBlackboard.get_plant_owner_team(plant) != bb.team_id:
			continue
		var pos: Vector3 = AIBlackboard.get_plant_position(plant)
		var dist: float = ref_pos.distance_to(pos)
		if dist < best_dist:
			best_dist = dist
			best_plant_pos = pos
	if best_plant_pos.is_finite():
		return best_plant_pos
	if is_instance_valid(bb.friendly_core) and bb.friendly_core is Node3D:
		return _get_node_pos(bb.friendly_core as Node3D)
	return Vector3.INF


func _find_most_needy_ally(bb: AIBlackboard) -> Node3D:
	if bb == null:
		return null
	var my_pos: Vector3 = _get_node_pos(_mech)
	var best_ally: Node3D = null
	var best_urgency: float = -INF

	for ally: Variant in bb.friendly_mechs:
		if not is_instance_valid(ally) or ally == _mech or not (ally is Node3D):
			continue
		var ally_3d: Node3D = ally as Node3D
		if not _is_ally_needs_repair(ally_3d):
			continue
		var urgency: float = 0.0
		var pdc: PartDamageComponent = _get_part_damage(ally_3d)
		if pdc != null:
			urgency += (1.0 - pdc.get_part_hp_ratio(PartDamageComponent.PART_TORSO)) * 100.0
			if pdc.is_part_broken(PartDamageComponent.PART_LEGS):
				urgency += 45.0
			if pdc.is_part_broken(PartDamageComponent.PART_ARMS):
				urgency += 35.0
		var dist: float = my_pos.distance_to(_get_node_pos(ally_3d))
		urgency -= dist * 0.4
		if urgency > best_urgency:
			best_urgency = urgency
			best_ally = ally_3d
	return best_ally


func _find_repair_order_target(order: Dictionary, bb: AIBlackboard) -> Node3D:
	var issuer_node: Variant = order.get("issuer_node", null)
	if is_instance_valid(issuer_node) and issuer_node is Node3D and issuer_node != _mech:
		if _is_mech_alive(issuer_node as Node3D):
			return issuer_node as Node3D

	var issuer_pos: Vector3 = _dict_vec3(order, "issuer_position", Vector3.INF)
	if not issuer_pos.is_finite():
		issuer_pos = _dict_vec3(order, "target_position", Vector3.INF)
	if issuer_pos.is_finite() and bb != null:
		var closest: Node3D = null
		var closest_dist: float = INF
		for ally: Variant in bb.friendly_mechs:
			if not is_instance_valid(ally) or ally == _mech or not (ally is Node3D):
				continue
			var ally_3d: Node3D = ally as Node3D
			if not _is_mech_alive(ally_3d):
				continue
			var d: float = issuer_pos.distance_to(_get_node_pos(ally_3d))
			if d < closest_dist:
				closest_dist = d
				closest = ally_3d
		if closest != null:
			return closest

	return _find_most_needy_ally(bb)


func _find_nearest_alive_ally(bb: AIBlackboard) -> Node3D:
	if bb == null:
		return null
	var my_pos: Vector3 = _get_node_pos(_mech)
	var nearest: Node3D = null
	var nearest_dist: float = INF
	for ally: Variant in bb.friendly_mechs:
		if not is_instance_valid(ally) or ally == _mech or not (ally is Node3D):
			continue
		var ally_3d: Node3D = ally as Node3D
		if not _is_mech_alive(ally_3d):
			continue
		var d: float = my_pos.distance_to(_get_node_pos(ally_3d))
		if d < nearest_dist:
			nearest_dist = d
			nearest = ally_3d
	return nearest


func _find_frontline_ally(bb: AIBlackboard) -> Node3D:
	if bb == null:
		return null
	if not (is_instance_valid(bb.enemy_core) and bb.enemy_core is Node3D):
		return _find_nearest_alive_ally(bb)
	var enemy_core_pos: Vector3 = _get_node_pos(bb.enemy_core as Node3D)
	var best_ally: Node3D = null
	var best_dist_sq: float = INF
	for ally: Variant in bb.friendly_mechs:
		if not is_instance_valid(ally) or ally == _mech or not (ally is Node3D):
			continue
		var ally_3d: Node3D = ally as Node3D
		if not _is_mech_alive(ally_3d):
			continue
		var d_sq: float = _get_node_pos(ally_3d).distance_squared_to(enemy_core_pos)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best_ally = ally_3d
	return best_ally


func _resolve_supply_position(bb: AIBlackboard) -> Vector3:
	if bb == null:
		return Vector3.INF
	if bb.has_friendly_supply_pos or bb.friendly_supply_pos != Vector3.ZERO:
		return bb.friendly_supply_pos
	if is_instance_valid(bb.friendly_core) and bb.friendly_core is Node3D:
		return _get_node_pos(bb.friendly_core as Node3D)
	return Vector3.INF


func _find_nearest_available_station(station_type: String) -> Node3D:
	if _mech == null or not is_instance_valid(_mech) or not _mech.is_inside_tree():
		return null
	var tree: SceneTree = _mech.get_tree()
	if tree == null:
		return null
	var my_pos: Vector3 = _get_node_pos(_mech)
	var best_station: Node3D = null
	var best_dist_sq: float = INF
	for node in tree.get_nodes_in_group("plant_supply_stations"):
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		var stype: String = str(node.call("get_station_type")) if node.has_method("get_station_type") else str(node.get("station_type"))
		if stype != station_type:
			continue
		if node.has_method("is_available_for"):
			if not bool(node.call("is_available_for", _mech)):
				continue
		else:
			continue
		var s_pos: Vector3 = node.call("get_station_world_position") as Vector3 if node.has_method("get_station_world_position") else _get_node_pos(node as Node3D)
		var d_sq: float = my_pos.distance_squared_to(s_pos)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best_station = node as Node3D
	return best_station


func _resolve_repair_position(bb: AIBlackboard) -> Vector3:
	var base_pos: Vector3 = _resolve_supply_position(bb)
	var station: Node3D = _find_nearest_available_station("repair")
	if station == null:
		return base_pos
	var station_pos: Vector3 = station.call("get_station_world_position") as Vector3 if station.has_method("get_station_world_position") else _get_node_pos(station)
	if not base_pos.is_finite():
		return station_pos
	var my_pos: Vector3 = _get_node_pos(_mech)
	if my_pos.distance_squared_to(station_pos) <= my_pos.distance_squared_to(base_pos):
		return station_pos
	return base_pos


func _resolve_ammo_resupply_position(bb: AIBlackboard) -> Vector3:
	var base_pos: Vector3 = _resolve_supply_position(bb)
	var station: Node3D = _find_nearest_available_station("ammo_loadout")
	if station == null:
		return base_pos
	var station_pos: Vector3 = station.call("get_station_world_position") as Vector3 if station.has_method("get_station_world_position") else _get_node_pos(station)
	if not base_pos.is_finite():
		return station_pos
	var my_pos: Vector3 = _get_node_pos(_mech)
	if my_pos.distance_squared_to(station_pos) <= my_pos.distance_squared_to(base_pos):
		return station_pos
	return base_pos


func _should_retreat_for_ammo(bb: AIBlackboard) -> bool:
	if _mech == null or not is_instance_valid(_mech) or not _mech.has_method("get_weapon_status"):
		return false
	var status: Dictionary = _mech.call("get_weapon_status")
	if bool(status.get("is_melee", false)) or str(status.get("weapon_id", "")) == "pile_bunker":
		return false
	var is_out: bool = bool(status.get("out_of_ammo", false))
	if is_out:
		return true
	var mag_size: int = int(status.get("mag_size", 0))
	var max_reserve: int = int(status.get("max_reserve_ammo", 0))
	var total_cap: int = mag_size + max_reserve
	if total_cap <= 0:
		return false
	var current_total: int = int(status.get("ammo_in_mag", 0)) + int(status.get("reserve_ammo", 0))
	var ratio: float = float(current_total) / float(total_cap)
	var threshold: float = resupply_full_ratio if _current_goal == "RETREAT_RESUPPLY" else resupply_ammo_ratio
	if ratio > threshold:
		return false
	# When still holding some rounds and an enemy is right in close-quarters combat, keep fighting.
	if _current_goal != "RETREAT_RESUPPLY" and _has_nearby_enemy(bb, _get_node_pos(_mech), 14.0):
		return false
	return true


func _set_move_target(destination: Vector3, bb: AIBlackboard) -> void:
	_target_position = destination
	_has_target_position = true

	if bb != null and bb.nav_graph != null and is_instance_valid(bb.nav_graph) and bb.nav_graph.has_method("compute_path"):
		if _path.is_empty() or _path_destination.distance_to(destination) > 6.0:
			var raw_path: Variant = bb.nav_graph.call("compute_path", _get_node_pos(_mech), destination)
			if raw_path is PackedVector3Array and (raw_path as PackedVector3Array).size() > 0:
				_path = raw_path as PackedVector3Array
				_path_index = 0
				_path_destination = destination
			else:
				_path = PackedVector3Array()
				_path_index = 0
				_path_destination = destination
	else:
		_path = PackedVector3Array()
		_path_index = 0
		_path_destination = destination


func _compute_nav_direction(my_pos: Vector3, fallback_dest: Vector3) -> Vector3:
	var waypoint: Vector3 = fallback_dest
	while _path_index < _path.size():
		var wp: Vector3 = _path[_path_index]
		var horiz_dist: float = Vector2(wp.x - my_pos.x, wp.z - my_pos.z).length()
		if horiz_dist <= waypoint_reach_distance and _path_index < _path.size() - 1:
			_path_index += 1
			continue
		if _path_index < _path.size() - 1:
			var next_wp: Vector3 = _path[_path_index + 1]
			var next_horiz_dist: float = Vector2(next_wp.x - my_pos.x, next_wp.z - my_pos.z).length()
			var seg_len: float = Vector2(next_wp.x - wp.x, next_wp.z - wp.z).length()
			# Skip past an already-overshot waypoint when the next waypoint is closer, on the same elevation,
			# and within the segment span (prevents cutting corners through fortress walls).
			if absf(next_wp.y - wp.y) < 1.0 and next_horiz_dist < seg_len and next_horiz_dist + 1.5 < horiz_dist:
				_path_index += 1
				continue
		waypoint = wp
		break
	var delta_vec: Vector3 = waypoint - my_pos
	delta_vec.y = 0.0
	if delta_vec.length_squared() < 0.0001:
		return Vector3.ZERO
	return delta_vec.normalized()


func _apply_obstacle_avoidance(my_pos: Vector3, desired_dir: Vector3) -> Vector3:
	if _mech == null or not _mech.is_inside_tree():
		return desired_dir
	var is_my_tick: bool = ((_raycast_frame_counter + _raycast_phase) % RAYCAST_THROTTLE_INTERVAL) == 0
	if _avoidance_cache_valid and not is_my_tick and desired_dir.dot(_avoidance_last_desired) > 0.85:
		return _avoidance_cached_dir
	var world_3d: World3D = _mech.get_world_3d()
	if world_3d == null:
		return desired_dir
	var space_state: PhysicsDirectSpaceState3D = world_3d.direct_space_state
	if space_state == null:
		return desired_dir
	var avoider: RefCounted = _get_obstacle_avoider()
	if avoider == null or not avoider.has_method("compute_avoidance_dir"):
		return desired_dir
	var exclude: Array = _mech.get_collision_rids() if _mech.has_method("get_collision_rids") else [_mech.get_rid()]
	# Pass ground-level my_pos directly; ObstacleAvoider applies its own ray_height_offset (0.95m)
	# so low barricades (1.8m) and overpass parapets (1.1m) are reliably detected.
	var steered: Variant = avoider.call("compute_avoidance_dir", space_state, my_pos, desired_dir, exclude, 5.0)
	var result_dir: Vector3 = desired_dir
	if steered is Vector3 and (steered as Vector3).length_squared() > 0.001:
		var v: Vector3 = steered as Vector3
		v.y = 0.0
		if v.length_squared() > 0.001:
			result_dir = v.normalized()
	_avoidance_cached_dir = result_dir
	_avoidance_last_desired = desired_dir
	_avoidance_cache_valid = true
	return result_dir


func _update_stuck_recovery(dt: float, my_pos: Vector3, desired_dir: Vector3) -> Vector3:
	if _unstuck_timer > 0.0:
		_unstuck_timer = maxf(0.0, _unstuck_timer - dt)
		if _unstuck_dir.length_squared() > 0.001:
			return _unstuck_dir

	if not _stuck_anchor_pos.is_finite():
		_stuck_anchor_pos = my_pos
		_stuck_timer = 0.0
		return desired_dir

	var moved_horiz: float = Vector2(my_pos.x - _stuck_anchor_pos.x, my_pos.z - _stuck_anchor_pos.z).length()
	if moved_horiz >= 0.8:
		_stuck_anchor_pos = my_pos
		_stuck_timer = 0.0
		return desired_dir

	_stuck_timer += dt
	if _stuck_timer < 0.9:
		return desired_dir

	_stuck_timer = 0.0
	_stuck_anchor_pos = my_pos

	# Check if a destructible barricade is directly blocking our path and target it to breach.
	var blocker: Node3D = _find_blocking_barricade(my_pos, desired_dir, 4.8)
	if blocker != null:
		_blocking_barricade = blocker

	# Trigger brief lateral-back escape steering and force nav path refresh.
	_unstuck_side = -_unstuck_side
	var side_vec: Vector3 = desired_dir.rotated(Vector3.UP, deg_to_rad(105.0 * _unstuck_side))
	var escape_vec: Vector3 = side_vec - desired_dir * 0.25
	escape_vec.y = 0.0
	_unstuck_dir = escape_vec.normalized() if escape_vec.length_squared() > 0.001 else side_vec.normalized()
	_unstuck_timer = 0.8
	_path = PackedVector3Array()
	_path_index = 0
	return _unstuck_dir


func _find_blocking_barricade(my_pos: Vector3, desired_dir: Vector3, probe_distance: float) -> Node3D:
	if _mech == null or not _mech.is_inside_tree():
		return null
	var world_3d: World3D = _mech.get_world_3d()
	if world_3d == null:
		return null
	var space_state: PhysicsDirectSpaceState3D = world_3d.direct_space_state
	if space_state == null:
		return null
	var flat_dir := Vector3(desired_dir.x, 0.0, desired_dir.z)
	if flat_dir.length_squared() < 0.001:
		return null
	flat_dir = flat_dir.normalized()
	var origin: Vector3 = my_pos + Vector3(0.0, 0.95, 0.0)
	var exclude: Array[RID] = [_mech.get_rid()]
	for angle_deg in [0.0, 22.0, -22.0]:
		var dir: Vector3 = flat_dir.rotated(Vector3.UP, deg_to_rad(angle_deg))
		var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * probe_distance, 1, exclude)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit: Dictionary = space_state.intersect_ray(query)
		if hit.is_empty():
			continue
		var collider: Object = hit.get("collider", null)
		if collider is Node3D and _is_barricade_intact(collider as Node):
			return collider as Node3D
	return null


func _is_barricade_intact(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if not node.is_in_group("destructible_barricades"):
		return false
	if node.has_method("is_intact"):
		return bool(node.call("is_intact"))
	return true


func _has_line_of_sight(from_pos: Vector3, target: Node3D, bb: AIBlackboard = null) -> bool:
	if _mech == null or not _mech.is_inside_tree() or target == null or not is_instance_valid(target):
		return true
	var target_id: int = target.get_instance_id()
	var is_my_tick: bool = ((_raycast_frame_counter + _raycast_phase) % RAYCAST_THROTTLE_INTERVAL) == 0
	if _los_cache.has(target_id):
		var cached_entry: Dictionary = _los_cache[target_id] as Dictionary
		var age: int = _raycast_frame_counter - int(cached_entry.get("tick", -999))
		if age > 0 and age < RAYCAST_THROTTLE_INTERVAL and not is_my_tick:
			return bool(cached_entry.get("result", true))

	var world_3d: World3D = _mech.get_world_3d()
	if world_3d == null:
		return true
	var space_state: PhysicsDirectSpaceState3D = world_3d.direct_space_state
	if space_state == null:
		return true
	var resolved_bb: AIBlackboard = bb if bb != null else _blackboard
	var start: Vector3 = from_pos + Vector3(0.0, 1.6, 0.0)
	var target_y_offset: float = 2.75 if _is_base_core(target, resolved_bb) else 1.5
	var end: Vector3 = _get_node_pos(target) + Vector3(0.0, target_y_offset, 0.0)
	if start.distance_squared_to(end) < 0.25:
		_los_cache[target_id] = {"result": true, "tick": _raycast_frame_counter}
		return true
	if _los_ray_query == null:
		_los_ray_query = PhysicsRayQueryParameters3D.new()
		_los_ray_query.collision_mask = 1
		_los_ray_query.collide_with_areas = false
		_los_ray_query.collide_with_bodies = true
	_los_ray_query.from = start
	_los_ray_query.to = end
	_los_ray_query.exclude = [_mech.get_rid()]
	var hit: Dictionary = space_state.intersect_ray(_los_ray_query)
	var has_los: bool = false
	if hit.is_empty():
		has_los = true
	else:
		var collider: Object = hit.get("collider", null)
		if collider == target:
			has_los = true
		elif collider is Node:
			var col_node := collider as Node
			if target.is_ancestor_of(col_node) or col_node.is_ancestor_of(target):
				has_los = true
			# Allow shooting through/breaking destructible barricades and past other mechs
			elif col_node.is_in_group("destructible_barricades") or col_node is MechBase:
				has_los = true
	_los_cache[target_id] = {"result": has_los, "tick": _raycast_frame_counter}
	return has_los


func _get_obstacle_avoider() -> RefCounted:
	if not _avoider_checked:
		_avoider_checked = true
		if ResourceLoader.exists("res://scripts/ai/ObstacleAvoider.gd"):
			var script_res: Resource = ResourceLoader.load("res://scripts/ai/ObstacleAvoider.gd")
			if script_res is GDScript and (script_res as GDScript).can_instantiate():
				var inst: Variant = (script_res as GDScript).new()
				if inst is RefCounted:
					_obstacle_avoider = inst as RefCounted
	return _obstacle_avoider


func _get_goal_stop_distance(has_core_los: bool = false) -> float:
	match _current_goal:
		"REPAIR_ALLY", "ORDER_REPAIR":
			return support_repair_distance
		"ESCORT_ALLY", "ORDER_ESCORT", "ORDER_COVER":
			return support_follow_distance
		"ORDER_REGROUP":
			return 6.0
		"HOLD_LANE":
			return 5.0
		"CAPTURE_PLANT", "ORDER_DEFEND":
			return 3.5
		"SCRAMBLE_DEFENSE":
			return 6.0
		"RETREAT_REPAIR", "RETREAT_RESUPPLY":
			return 2.0
		"PUSH_CORE", "SIEGE_CORE":
			return 7.0 if has_core_los else 3.5
		_:
			return 4.0


func _update_aim_jitter(dt: float) -> void:
	_aim_jitter_timer -= dt
	if _aim_jitter_timer <= 0.0:
		_aim_jitter_timer = 0.3
		_aim_jitter_norm = Vector2(
			randf_range(-1.0, 1.0),
			randf_range(-0.5, 0.5)
		)
		var max_rad: float = deg_to_rad(maxf(0.0, aim_inaccuracy_deg))
		_aim_jitter_offset = _aim_jitter_norm * max_rad


func _apply_aim_inaccuracy(origin: Vector3, target_point: Vector3, extra_inaccuracy_deg: float = 0.0) -> Vector3:
	var effective_deg: float = maxf(0.0, aim_inaccuracy_deg) + maxf(0.0, extra_inaccuracy_deg)
	if effective_deg <= 0.001:
		return target_point
	var to_target: Vector3 = target_point - origin
	var dist: float = to_target.length()
	if dist <= 0.1:
		return target_point
	var fwd: Vector3 = to_target / dist
	var ref_up: Vector3 = Vector3.UP if absf(fwd.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var right: Vector3 = fwd.cross(ref_up).normalized()
	var up: Vector3 = right.cross(fwd).normalized()
	var norm_x: float = _aim_jitter_norm.x
	var norm_y: float = _aim_jitter_norm.y
	if extra_inaccuracy_deg > 0.001 and absf(norm_x) < 0.25:
		norm_x = 0.25 if norm_x >= 0.0 else -0.25
	var max_rad: float = deg_to_rad(effective_deg)
	var lateral: float = tan(norm_x * max_rad) * dist
	var vertical: float = tan(norm_y * max_rad) * dist
	return target_point + right * lateral + up * vertical


func _is_base_core(target: Node3D, bb: AIBlackboard = null) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target is BaseCore or target.is_in_group("base_cores"):
		return true
	if bb != null and (target == bb.enemy_core or target == bb.friendly_core):
		return true
	return false


func _get_aim_point_for_target(target: Node3D, bb: AIBlackboard) -> Vector3:
	var base_pos: Vector3 = _get_node_pos(target)
	if _is_base_core(target, bb):
		return base_pos + Vector3(0.0, 2.75, 0.0)
	return base_pos + Vector3(0.0, 1.4, 0.0)


func _get_muzzle_origin() -> Vector3:
	if _mech != null and _mech.muzzle_point != null and is_instance_valid(_mech.muzzle_point):
		return _get_node_pos(_mech.muzzle_point)
	return _get_node_pos(_mech) + Vector3(0.0, 1.6, 0.0)


func _get_node_pos(node: Variant) -> Vector3:
	if not is_instance_valid(node) or not (node is Node3D):
		return Vector3.ZERO
	var n3d: Node3D = node as Node3D
	return n3d.global_position if n3d.is_inside_tree() else n3d.position


func _get_part_damage(node: Node) -> PartDamageComponent:
	if node == null or not is_instance_valid(node):
		return null
	if node.has_method("get_part_damage_component"):
		return node.call("get_part_damage_component") as PartDamageComponent
	return node.get_node_or_null("PartDamageComponent") as PartDamageComponent


func _get_torso_hp_ratio(node: Node) -> float:
	var pdc: PartDamageComponent = _get_part_damage(node)
	if pdc == null:
		return 1.0
	return pdc.get_part_hp_ratio(PartDamageComponent.PART_TORSO)


func _is_mech_alive(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var pdc: PartDamageComponent = _get_part_damage(node)
	if pdc != null:
		return not pdc.is_destroyed()
	if node.has_method("is_destroyed"):
		return not bool(node.call("is_destroyed"))
	return true


func _is_combat_target_alive(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.has_method("is_operational"):
		return bool(node.call("is_operational"))
	if node.has_method("is_destroyed"):
		return not bool(node.call("is_destroyed"))
	return _is_mech_alive(node)


func _is_valid_enemy_core(core: Variant) -> bool:
	if not is_instance_valid(core) or not (core is Node3D):
		return false
	var core_node: Node3D = core as Node3D
	if core_node.has_method("is_destroyed") and bool(core_node.call("is_destroyed")):
		return false
	return true


func _is_ally_needs_repair(ally: Node) -> bool:
	var pdc: PartDamageComponent = _get_part_damage(ally)
	if pdc == null:
		return false
	return not pdc.is_destroyed() and pdc.has_any_damage()


func _is_mech_low_ammo(mech_node: Node) -> bool:
	if mech_node == null or not is_instance_valid(mech_node):
		return false
	if not mech_node.has_method("get_weapon_status"):
		return false
	var status: Dictionary = mech_node.call("get_weapon_status")
	if bool(status.get("is_melee", false)) or str(status.get("weapon_id", "")) == "pile_bunker":
		return false
	if bool(status.get("out_of_ammo", false)):
		return true
	var mag_size: int = int(status.get("mag_size", 0))
	var max_reserve: int = int(status.get("max_reserve_ammo", 0))
	var total_cap: int = mag_size + max_reserve
	if total_cap <= 0:
		return false
	var current_total: int = int(status.get("ammo_in_mag", 0)) + int(status.get("reserve_ammo", 0))
	return float(current_total) / float(total_cap) <= support_low_ammo_ratio


func _is_mech_low_gadgets(mech_node: Node) -> bool:
	if mech_node == null or not is_instance_valid(mech_node):
		return false
	if not mech_node.has_method("get_gadget_loadout"):
		return false
	var gl: Variant = mech_node.call("get_gadget_loadout")
	if gl == null or not is_instance_valid(gl) or not (gl is Object):
		return false
	var gl_obj: Object = gl as Object
	if "javelin_launcher" in gl_obj:
		var jl: Variant = gl_obj.get("javelin_launcher")
		if jl != null and is_instance_valid(jl) and "current_ammo" in jl and int(jl.get("current_ammo")) <= 0:
			return true
	if "has_self_repair" in gl_obj and bool(gl_obj.get("has_self_repair")):
		if "self_repair_charges" in gl_obj and int(gl_obj.get("self_repair_charges")) <= 0:
			return true
	if gl_obj.has_method("get_gadget_hud_state"):
		var entries: Variant = gl_obj.call("get_gadget_hud_state")
		if entries is Array:
			for entry: Variant in entries:
				if not (entry is Dictionary):
					continue
				var d: Dictionary = entry as Dictionary
				var max_c: int = int(d.get("max_charges", 0))
				var cur_c: int = int(d.get("charges", 0))
				var gid: String = str(d.get("id", ""))
				if max_c > 0 and cur_c <= 0 and not (mech_node == _mech and gid == "ammo_pack"):
					return true
	return false


func _has_active_smoke_within(point: Vector3, radius: float, bb: AIBlackboard) -> bool:
	var tree: SceneTree = _mech.get_tree() if (_mech != null and is_instance_valid(_mech) and _mech.is_inside_tree()) else null
	if bb != null:
		return bb.has_active_smoke_near(point, radius, tree)
	var clouds: Array = _get_active_smoke_clouds(bb)
	var radius_sq: float = maxf(0.0, radius) * maxf(0.0, radius)
	for cloud: Variant in clouds:
		if not is_instance_valid(cloud) or not (cloud is Object):
			continue
		var obj: Object = cloud as Object
		if "is_expired" in obj and bool(obj.get("is_expired")):
			continue
		if obj.has_method("is_point_obscured") and bool(obj.call("is_point_obscured", point)):
			return true
		if cloud is Node3D and _get_node_pos(cloud as Node3D).distance_squared_to(point) <= radius_sq:
			return true
	return false


func _has_smoke_obscured_enemy(my_pos: Vector3, bb: AIBlackboard) -> bool:
	if bb == null:
		return false
	for enemy: Variant in bb.enemy_mechs:
		if not is_instance_valid(enemy) or not (enemy is Node3D):
			continue
		var enemy_3d: Node3D = enemy as Node3D
		if enemy_3d == _mech or not _is_mech_alive(enemy_3d):
			continue
		var enemy_pos: Vector3 = _get_node_pos(enemy_3d)
		var dist: float = my_pos.distance_to(enemy_pos)
		if dist <= engage_range and dist > SMOKE_CQB_VISIBLE_RANGE and _is_raw_smoke_obscured(my_pos, enemy_pos, bb) and not _is_point_detected_by_friendly_recon(enemy_pos, bb):
			return true
	return false


func _has_nearby_enemy(bb: AIBlackboard, pos: Vector3, max_range: float) -> bool:
	if bb == null:
		return false
	var max_dist_sq: float = maxf(0.0, max_range) * maxf(0.0, max_range)
	for enemy: Variant in bb.enemy_mechs:
		if not is_instance_valid(enemy) or not (enemy is Node3D):
			continue
		var enemy_3d: Node3D = enemy as Node3D
		if enemy_3d == _mech or not _is_mech_alive(enemy_3d):
			continue
		if _get_node_pos(enemy_3d).distance_squared_to(pos) <= max_dist_sq:
			return true
	return false


func _get_mech_role(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	if node.has_method("get_role_id"):
		return str(node.call("get_role_id")).strip_edges().to_lower()
	if "role_id" in node:
		return str(node.get("role_id")).strip_edges().to_lower()
	return ""


func _dict_vec3(d: Dictionary, key: String, fallback: Vector3) -> Vector3:
	if d.has(key):
		var v: Variant = d.get(key)
		if v is Vector3:
			return v as Vector3
	return fallback


func _has_pile_bunker() -> bool:
	if _mech == null or not is_instance_valid(_mech):
		return false
	if _mech.has_method("has_pile_bunker") and bool(_mech.call("has_pile_bunker")):
		return true
	if _mech.has_method("get_weapon_status"):
		var status: Dictionary = _mech.call("get_weapon_status")
		if str(status.get("weapon_id", "")) == "pile_bunker":
			return true
	return false


func _is_pile_bunker_busy() -> bool:
	if _mech == null or not is_instance_valid(_mech):
		return false
	if _mech.has_method("is_pile_bunker_busy"):
		return bool(_mech.call("is_pile_bunker_busy"))
	return false


func _is_grabbed_by_pile_bunker() -> bool:
	if _mech == null or not is_instance_valid(_mech):
		return false
	if _mech.has_method("is_grabbed_by_pile_bunker"):
		return bool(_mech.call("is_grabbed_by_pile_bunker"))
	return false


func _is_pile_bunker_integrity_locked() -> bool:
	if not _has_pile_bunker():
		return false
	if _mech.has_method("get_pile_bunker_component"):
		var pb: Variant = _mech.call("get_pile_bunker_component")
		if pb != null and is_instance_valid(pb) and pb.has_method("is_integrity_locked"):
			return bool(pb.call("is_integrity_locked"))
	if _mech.has_method("get_weapon_status"):
		var status: Dictionary = _mech.call("get_weapon_status")
		if bool(status.get("is_integrity_locked", false)):
			return true
	return false


func _is_pile_bunker_ready() -> bool:
	if _mech == null or not is_instance_valid(_mech):
		return false
	if _is_pile_bunker_busy() or _is_grabbed_by_pile_bunker() or _is_pile_bunker_integrity_locked():
		return false
	if _mech.has_method("get_weapon_status"):
		var status: Dictionary = _mech.call("get_weapon_status")
		if float(status.get("cooldown_remaining", 0.0)) > 0.001:
			return false
	return true
