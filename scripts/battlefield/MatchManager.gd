class_name MatchManager
extends Node

signal match_state_updated(snapshot: Dictionary)
signal match_ended(winner_team: int, reason: String, summary: Dictionary)
signal core_alert_triggered(team_id: int, attacker: Node, core_position: Vector3)
signal plant_captured_bonus(capturing_team: int, penalized_team: int, plant_id: String, penalty_amount: float)

const REASON_CORE_DESTROYED := "CORE_DESTROYED"
const REASON_GAUGE_DEPLETED := "GAUGE_DEPLETED"
const REASON_TIME_UP := "TIME_UP"

@export var match_duration: float = 480.0
@export var initial_gauge: float = 1000.0
@export var kill_gauge_penalty: float = 12.0
@export var plant_advantage_drain_per_sec: float = 1.0
@export var plant_capture_gauge_penalty: float = 25.0
@export var core_alert_duration: float = 8.0
@export var core_alert_radio_cooldown: float = 6.0
@export var plant_spawn_danger_radius: float = 26.0

var time_remaining: float = 480.0
var friendly_gauge: float = 1000.0
var enemy_gauge: float = 1000.0
var is_match_ended: bool = false
var winner_team: int = -1
var win_reason: String = ""

var _plants: Array[RelayPlant] = []
var _friendly_core: BaseCore = null
var _enemy_core: BaseCore = null
var _friendly_base_spawn: Transform3D = Transform3D.IDENTITY
var _enemy_base_spawn: Transform3D = Transform3D.IDENTITY
var _is_setup: bool = false
var _radio_system: Node = null
var _core_alert_state: Dictionary = {}
var _plant_last_owner: Dictionary = {}
var _is_resetting_match: bool = false
var _pre_match_waiting: bool = false


func _ready() -> void:
	add_to_group("match_managers")
	time_remaining = maxf(match_duration, 1.0)
	friendly_gauge = maxf(initial_gauge, 1.0)
	enemy_gauge = maxf(initial_gauge, 1.0)
	_reset_core_alert_states()


func set_radio_system(radio: Node) -> void:
	_radio_system = radio


func set_pre_match_waiting(waiting: bool) -> void:
	_pre_match_waiting = waiting
	if _is_setup:
		match_state_updated.emit(get_snapshot())


func is_pre_match_waiting() -> bool:
	return _pre_match_waiting


func _physics_process(delta: float) -> void:
	if _is_setup and not is_match_ended:
		step_match(delta)


func setup_match(
	plants: Array,
	friendly_core: BaseCore,
	enemy_core: BaseCore,
	friendly_base_spawn: Transform3D,
	enemy_base_spawn: Transform3D
) -> void:
	_disconnect_registered_signals()

	_plants.clear()
	for entry in plants:
		if is_instance_valid(entry) and entry is RelayPlant:
			var plant: RelayPlant = entry as RelayPlant
			_plants.append(plant)
			if not plant.capture_changed.is_connected(_on_plant_capture_changed):
				plant.capture_changed.connect(_on_plant_capture_changed)
			if not plant.plant_captured.is_connected(_on_plant_captured):
				plant.plant_captured.connect(_on_plant_captured)

	_friendly_core = friendly_core
	_enemy_core = enemy_core
	_friendly_base_spawn = friendly_base_spawn
	_enemy_base_spawn = enemy_base_spawn

	for plant in _plants:
		if plant != null and is_instance_valid(plant) and plant.has_method("set_team_base_position"):
			plant.call("set_team_base_position", 0, _friendly_base_spawn.origin)
			plant.call("set_team_base_position", 1, _enemy_base_spawn.origin)

	if _friendly_core != null and is_instance_valid(_friendly_core):
		if not _friendly_core.core_damaged.is_connected(_on_core_damaged):
			_friendly_core.core_damaged.connect(_on_core_damaged)
		if not _friendly_core.core_destroyed.is_connected(_on_core_destroyed):
			_friendly_core.core_destroyed.connect(_on_core_destroyed)
		if _friendly_core.has_signal("core_under_attack") and not _friendly_core.is_connected("core_under_attack", _on_core_under_attack):
			_friendly_core.connect("core_under_attack", _on_core_under_attack)

	if _enemy_core != null and is_instance_valid(_enemy_core):
		if not _enemy_core.core_damaged.is_connected(_on_core_damaged):
			_enemy_core.core_damaged.connect(_on_core_damaged)
		if not _enemy_core.core_destroyed.is_connected(_on_core_destroyed):
			_enemy_core.core_destroyed.connect(_on_core_destroyed)
		if _enemy_core.has_signal("core_under_attack") and not _enemy_core.is_connected("core_under_attack", _on_core_under_attack):
			_enemy_core.connect("core_under_attack", _on_core_under_attack)

	_is_setup = true
	reset_match()


func reset_match() -> void:
	time_remaining = maxf(match_duration, 1.0)
	friendly_gauge = maxf(initial_gauge, 1.0)
	enemy_gauge = maxf(initial_gauge, 1.0)
	is_match_ended = false
	winner_team = -1
	win_reason = ""
	_reset_core_alert_states()

	_is_resetting_match = true
	if _friendly_core != null and is_instance_valid(_friendly_core):
		_friendly_core.reset_core()
	if _enemy_core != null and is_instance_valid(_enemy_core):
		_enemy_core.reset_core()
	for plant in _plants:
		if plant != null and is_instance_valid(plant):
			plant.reset_plant()
	_is_resetting_match = false

	_plant_last_owner.clear()
	for plant in _plants:
		if plant != null and is_instance_valid(plant):
			_plant_last_owner[plant.plant_id] = plant.owner_team
	_sync_core_damage_multipliers()

	match_state_updated.emit(get_snapshot())


func step_match(delta: float) -> void:
	if is_match_ended or _pre_match_waiting:
		return

	var dt: float = maxf(0.0, delta)
	time_remaining = maxf(0.0, time_remaining - dt)
	_step_core_alerts(dt)

	var friendly_plants: int = 0
	var enemy_plants: int = 0
	for plant in _plants:
		if plant == null or not is_instance_valid(plant):
			continue
		if plant.owner_team == 0:
			friendly_plants += 1
		elif plant.owner_team == 1:
			enemy_plants += 1

	if friendly_plants > enemy_plants:
		var diff: int = friendly_plants - enemy_plants
		enemy_gauge = maxf(0.0, enemy_gauge - plant_advantage_drain_per_sec * float(diff) * dt)
	elif enemy_plants > friendly_plants:
		var diff: int = enemy_plants - friendly_plants
		friendly_gauge = maxf(0.0, friendly_gauge - plant_advantage_drain_per_sec * float(diff) * dt)

	_sync_core_damage_multipliers()

	if _evaluate_win_conditions():
		return

	match_state_updated.emit(get_snapshot())


func on_mech_destroyed(team_id: int) -> void:
	if is_match_ended:
		return
	if team_id == 0:
		friendly_gauge = maxf(0.0, friendly_gauge - kill_gauge_penalty)
	elif team_id == 1:
		enemy_gauge = maxf(0.0, enemy_gauge - kill_gauge_penalty)
	else:
		return

	if _evaluate_win_conditions():
		return
	match_state_updated.emit(get_snapshot())


func get_available_spawn_points(team_id: int) -> Array[Dictionary]:
	var points: Array[Dictionary] = []
	var base_tf: Transform3D = _friendly_base_spawn if team_id == 0 else _enemy_base_spawn
	points.append({
		"id": "BASE",
		"label": "BASE",
		"is_base": true,
		"is_safe": true,
		"is_contested": false,
		"transform": base_tf,
		"position": base_tf.origin,
	})

	for plant in _plants:
		if plant == null or not is_instance_valid(plant):
			continue
		if plant.owner_team == team_id:
			var spawn_tf: Transform3D = plant.get_spawn_transform(team_id)
			var safe: bool = is_plant_spawn_safe(plant, team_id)
			points.append({
				"id": plant.plant_id,
				"label": "PLANT %s" % plant.plant_id,
				"is_base": false,
				"is_safe": safe,
				"is_contested": plant.is_contested,
				"transform": spawn_tf,
				"position": spawn_tf.origin,
			})
	return points


func is_plant_spawn_safe(plant: Node, team_id: int) -> bool:
	if plant == null or not is_instance_valid(plant):
		return false
	if "is_contested" in plant and bool(plant.get("is_contested")):
		return false
	if not is_inside_tree():
		return true
	var tree: SceneTree = get_tree()
	if tree == null:
		return true

	var plant_pos: Vector3 = Vector3.ZERO
	if plant is Node3D:
		var p3d: Node3D = plant as Node3D
		plant_pos = p3d.global_position if p3d.is_inside_tree() else p3d.position
	var spawn_pos: Vector3 = plant_pos
	if plant.has_method("get_spawn_transform"):
		spawn_pos = (plant.call("get_spawn_transform", team_id) as Transform3D).origin

	var danger_r: float = maxf(plant_spawn_danger_radius, 0.0)
	for node in tree.get_nodes_in_group("mechs"):
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		if not ("team_id" in node):
			continue
		var mech_team: int = int(node.get("team_id"))
		if mech_team == team_id or (mech_team != 0 and mech_team != 1):
			continue
		if not _is_mech_node_alive(node):
			continue
		var m3d: Node3D = node as Node3D
		var mech_pos: Vector3 = m3d.global_position if m3d.is_inside_tree() else m3d.position
		if plant_pos.distance_to(mech_pos) <= danger_r or spawn_pos.distance_to(mech_pos) <= danger_r:
			return false
	return true


func _is_mech_node_alive(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if mech.has_method("is_destroyed") and bool(mech.call("is_destroyed")):
		return false
	if "is_destroyed" in mech and bool(mech.get("is_destroyed")):
		return false
	if mech.has_method("get_part_damage_component"):
		var pdc: Variant = mech.call("get_part_damage_component")
		if is_instance_valid(pdc) and pdc is Object and (pdc as Object).has_method("is_destroyed"):
			if bool((pdc as Object).call("is_destroyed")):
				return false
	var child_pdc: Node = mech.get_node_or_null("PartDamageComponent")
	if child_pdc != null and child_pdc.has_method("is_destroyed"):
		if bool(child_pdc.call("is_destroyed")):
			return false
	return true


func get_core_damage_multiplier(target_team_id: int) -> float:
	if target_team_id != 0 and target_team_id != 1:
		return 0.5
	var attacking_team: int = 1 - target_team_id
	var owned_plants: int = 0
	for plant in _plants:
		if plant != null and is_instance_valid(plant) and plant.owner_team == attacking_team:
			owned_plants += 1
	if owned_plants >= 3:
		return 1.25
	if owned_plants == 2:
		return 1.0
	return 0.5


func get_core_defense_state(target_team_id: int) -> String:
	var mult: float = get_core_damage_multiplier(target_team_id)
	if mult >= 1.2:
		return "VULNERABLE"
	if mult >= 0.9:
		return "EXPOSED"
	return "SHIELDED"


func get_snapshot() -> Dictionary:
	var f_hp: float = _friendly_core.current_hp if (_friendly_core != null and is_instance_valid(_friendly_core)) else 0.0
	var f_max: float = _friendly_core.max_hp if (_friendly_core != null and is_instance_valid(_friendly_core)) else 0.0
	var e_hp: float = _enemy_core.current_hp if (_enemy_core != null and is_instance_valid(_enemy_core)) else 0.0
	var e_max: float = _enemy_core.max_hp if (_enemy_core != null and is_instance_valid(_enemy_core)) else 0.0

	var plant_states: Array[Dictionary] = []
	for plant in _plants:
		if plant != null and is_instance_valid(plant):
			plant_states.append(plant.get_state_dict())

	return {
		"time_remaining": time_remaining,
		"friendly_gauge": friendly_gauge,
		"enemy_gauge": enemy_gauge,
		"max_gauge": initial_gauge,
		"friendly_core_hp": f_hp,
		"friendly_core_max_hp": f_max,
		"enemy_core_hp": e_hp,
		"enemy_core_max_hp": e_max,
		"friendly_core_damage_multiplier": get_core_damage_multiplier(0),
		"enemy_core_damage_multiplier": get_core_damage_multiplier(1),
		"friendly_core_defense_state": get_core_defense_state(0),
		"enemy_core_defense_state": get_core_defense_state(1),
		"friendly_core_under_attack": is_core_under_attack(0),
		"enemy_core_under_attack": is_core_under_attack(1),
		"friendly_core_alert_remaining": float(_get_alert_entry(0).get("remaining_time", 0.0)),
		"enemy_core_alert_remaining": float(_get_alert_entry(1).get("remaining_time", 0.0)),
		"plants": plant_states,
		"pre_match_waiting": _pre_match_waiting,
		"match_ended": is_match_ended,
		"winner_team": winner_team,
		"win_reason": win_reason,
	}


func is_core_under_attack(team_id: int) -> bool:
	if is_match_ended:
		return false
	var entry: Dictionary = _get_alert_entry(team_id)
	if bool(entry.get("active", false)) and float(entry.get("remaining_time", 0.0)) > 0.0:
		return true
	var core: BaseCore = _friendly_core if team_id == 0 else (_enemy_core if team_id == 1 else null)
	if core != null and is_instance_valid(core) and core.has_method("is_under_attack"):
		return bool(core.call("is_under_attack"))
	return false


func get_core_alert_state(team_id: int) -> Dictionary:
	var entry: Dictionary = _get_alert_entry(team_id)
	var active: bool = is_core_under_attack(team_id)
	var attacker_val: Variant = entry.get("attacker", null)
	var attacker_node: Node = attacker_val as Node if is_instance_valid(attacker_val) and attacker_val is Node else null
	var core_pos: Vector3 = entry.get("core_position", Vector3.ZERO) as Vector3
	var core: BaseCore = _friendly_core if team_id == 0 else (_enemy_core if team_id == 1 else null)
	if core != null and is_instance_valid(core):
		if core_pos == Vector3.ZERO:
			core_pos = core.get_core_position()
		if attacker_node == null and core.has_method("get_last_attacker"):
			var raw_att: Variant = core.call("get_last_attacker")
			if is_instance_valid(raw_att) and raw_att is Node:
				attacker_node = raw_att as Node
	return {
		"team_id": team_id,
		"active": active,
		"attacker": attacker_node,
		"core_position": core_pos,
		"remaining_time": float(entry.get("remaining_time", 0.0)),
	}


func _evaluate_win_conditions() -> bool:
	if is_match_ended:
		return true

	# 1. Base core destruction
	var friendly_dead: bool = _friendly_core != null and is_instance_valid(_friendly_core) and _friendly_core.is_destroyed()
	var enemy_dead: bool = _enemy_core != null and is_instance_valid(_enemy_core) and _enemy_core.is_destroyed()
	if friendly_dead or enemy_dead:
		var win: int = -1
		if enemy_dead and not friendly_dead:
			win = 0
		elif friendly_dead and not enemy_dead:
			win = 1
		_end_match(win, REASON_CORE_DESTROYED)
		return true

	# 2. Force gauge depletion
	if friendly_gauge <= 0.0 or enemy_gauge <= 0.0:
		var win: int = -1
		if enemy_gauge <= 0.0 and friendly_gauge > 0.0:
			win = 0
		elif friendly_gauge <= 0.0 and enemy_gauge > 0.0:
			win = 1
		_end_match(win, REASON_GAUGE_DEPLETED)
		return true

	# 3. Timer expiration
	if time_remaining <= 0.0:
		var f_ratio: float = _friendly_core.get_hp_ratio() if (_friendly_core != null and is_instance_valid(_friendly_core)) else 1.0
		var e_ratio: float = _enemy_core.get_hp_ratio() if (_enemy_core != null and is_instance_valid(_enemy_core)) else 1.0
		var win: int = -1
		if absf(f_ratio - e_ratio) > 0.0001:
			win = 0 if f_ratio > e_ratio else 1
		elif absf(friendly_gauge - enemy_gauge) > 0.001:
			win = 0 if friendly_gauge > enemy_gauge else 1
		_end_match(win, REASON_TIME_UP)
		return true

	return false


func _end_match(winner: int, reason: String) -> void:
	if is_match_ended:
		return
	is_match_ended = true
	winner_team = winner
	win_reason = reason
	var summary: Dictionary = get_snapshot()
	match_state_updated.emit(summary)
	match_ended.emit(winner_team, win_reason, summary)


func _on_core_damaged(_team_id: int, _current_hp: float, _max_hp: float) -> void:
	if not is_match_ended:
		match_state_updated.emit(get_snapshot())


func _on_core_under_attack(team_id: int, attacker: Node, core_position: Vector3) -> void:
	if is_match_ended:
		return
	var entry: Dictionary = _get_alert_entry(team_id)
	entry["active"] = true
	if attacker != null and is_instance_valid(attacker):
		entry["attacker"] = attacker
	entry["core_position"] = core_position
	entry["remaining_time"] = maxf(core_alert_duration, 1.0)
	_core_alert_state[team_id] = entry

	if team_id == 0 and float(entry.get("radio_cooldown", 0.0)) <= 0.0:
		var radio: Node = _resolve_radio_system()
		if radio != null and radio.has_method("post_core_alert"):
			radio.call("post_core_alert", 0)
		entry["radio_cooldown"] = maxf(core_alert_radio_cooldown, 1.0)
		_core_alert_state[team_id] = entry

	core_alert_triggered.emit(team_id, attacker if is_instance_valid(attacker) else null, core_position)
	match_state_updated.emit(get_snapshot())


func _on_core_destroyed(_team_id: int) -> void:
	if not is_match_ended:
		_evaluate_win_conditions()


func _on_plant_captured(plant_id: String, new_owner_team: int) -> void:
	_handle_plant_owner_transition(plant_id, new_owner_team)


func _on_plant_capture_changed(plant_id: String, owner_team: int, _progress: float, _contested: bool) -> void:
	if _is_resetting_match or is_match_ended:
		return
	var ended_by_capture: bool = _handle_plant_owner_transition(plant_id, owner_team)
	if not ended_by_capture and not is_match_ended:
		match_state_updated.emit(get_snapshot())


func _handle_plant_owner_transition(plant_id: String, new_owner_team: int) -> bool:
	if _is_resetting_match or is_match_ended:
		return false
	var prev_owner: int = int(_plant_last_owner.get(plant_id, -1))
	if prev_owner == new_owner_team:
		_sync_core_damage_multipliers()
		return false

	_plant_last_owner[plant_id] = new_owner_team
	_sync_core_damage_multipliers()

	if new_owner_team == 0 or new_owner_team == 1:
		var penalized_team: int = 1 - new_owner_team
		var penalty: float = maxf(0.0, plant_capture_gauge_penalty)
		if penalized_team == 0:
			friendly_gauge = maxf(0.0, friendly_gauge - penalty)
		else:
			enemy_gauge = maxf(0.0, enemy_gauge - penalty)
		plant_captured_bonus.emit(new_owner_team, penalized_team, plant_id, penalty)
		if _evaluate_win_conditions():
			return true
		match_state_updated.emit(get_snapshot())
	return false


func _sync_core_damage_multipliers() -> void:
	if _friendly_core != null and is_instance_valid(_friendly_core):
		_friendly_core.set_damage_multiplier(get_core_damage_multiplier(0))
	if _enemy_core != null and is_instance_valid(_enemy_core):
		_enemy_core.set_damage_multiplier(get_core_damage_multiplier(1))


func _reset_core_alert_states() -> void:
	_core_alert_state = {
		0: {"active": false, "attacker": null, "core_position": Vector3.ZERO, "remaining_time": 0.0, "radio_cooldown": 0.0},
		1: {"active": false, "attacker": null, "core_position": Vector3.ZERO, "remaining_time": 0.0, "radio_cooldown": 0.0},
	}


func _get_alert_entry(team_id: int) -> Dictionary:
	if not _core_alert_state.has(team_id):
		_core_alert_state[team_id] = {
			"active": false,
			"attacker": null,
			"core_position": Vector3.ZERO,
			"remaining_time": 0.0,
			"radio_cooldown": 0.0,
		}
	return _core_alert_state[team_id] as Dictionary


func _step_core_alerts(dt: float) -> void:
	for team_key in [0, 1]:
		var entry: Dictionary = _get_alert_entry(team_key)
		var radio_cd: float = maxf(0.0, float(entry.get("radio_cooldown", 0.0)) - dt)
		entry["radio_cooldown"] = radio_cd
		if bool(entry.get("active", false)):
			var rem: float = maxf(0.0, float(entry.get("remaining_time", 0.0)) - dt)
			entry["remaining_time"] = rem
			if rem <= 0.0:
				entry["active"] = false
				entry["attacker"] = null
		_core_alert_state[team_key] = entry


func _resolve_radio_system() -> Node:
	if _radio_system != null and is_instance_valid(_radio_system):
		return _radio_system
	var parent_node: Node = get_parent()
	if parent_node != null:
		var sibling: Node = parent_node.get_node_or_null("RadioCommandSystem")
		if sibling != null and is_instance_valid(sibling):
			_radio_system = sibling
			return _radio_system
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			var nodes: Array = tree.get_nodes_in_group("radio_command_systems")
			for n: Variant in nodes:
				if is_instance_valid(n) and n is Node:
					_radio_system = n as Node
					return _radio_system
	return null


func _disconnect_registered_signals() -> void:
	for plant in _plants:
		if plant != null and is_instance_valid(plant):
			if plant.capture_changed.is_connected(_on_plant_capture_changed):
				plant.capture_changed.disconnect(_on_plant_capture_changed)
			if plant.plant_captured.is_connected(_on_plant_captured):
				plant.plant_captured.disconnect(_on_plant_captured)
	if _friendly_core != null and is_instance_valid(_friendly_core):
		if _friendly_core.core_damaged.is_connected(_on_core_damaged):
			_friendly_core.core_damaged.disconnect(_on_core_damaged)
		if _friendly_core.core_destroyed.is_connected(_on_core_destroyed):
			_friendly_core.core_destroyed.disconnect(_on_core_destroyed)
		if _friendly_core.has_signal("core_under_attack") and _friendly_core.is_connected("core_under_attack", _on_core_under_attack):
			_friendly_core.disconnect("core_under_attack", _on_core_under_attack)
	if _enemy_core != null and is_instance_valid(_enemy_core):
		if _enemy_core.core_damaged.is_connected(_on_core_damaged):
			_enemy_core.core_damaged.disconnect(_on_core_damaged)
		if _enemy_core.core_destroyed.is_connected(_on_core_destroyed):
			_enemy_core.core_destroyed.disconnect(_on_core_destroyed)
		if _enemy_core.has_signal("core_under_attack") and _enemy_core.is_connected("core_under_attack", _on_core_under_attack):
			_enemy_core.disconnect("core_under_attack", _on_core_under_attack)
