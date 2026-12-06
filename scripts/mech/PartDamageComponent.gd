class_name PartDamageComponent
extends Node

signal part_damaged(part_name: String, amount: float, current_hp: float, max_hp: float)
signal part_broken(part_name: String)
signal part_repaired(part_name: String, current_hp: float, max_hp: float)
signal mech_destroyed()

enum PartType {
	TORSO,
	LEGS,
	ARMS,
}

const PART_TORSO := "torso"
const PART_LEGS := "legs"
const PART_ARMS := "arms"
const ALL_PARTS: Array[String] = [PART_TORSO, PART_LEGS, PART_ARMS]

@export_group("Max HP")
@export var max_torso_hp: float = 100.0
@export var max_legs_hp: float = 80.0
@export var max_arms_hp: float = 70.0

@export_group("Broken Legs Penalties")
@export var broken_legs_move_speed_multiplier: float = 0.45
@export var broken_legs_turn_speed_multiplier: float = 0.5
@export var broken_legs_drift_control_multiplier: float = 0.5

@export_group("Broken Arms Penalties")
@export var broken_arms_spread_multiplier: float = 2.2
@export var broken_arms_reload_time_multiplier: float = 1.6
@export var broken_arms_aim_speed_multiplier: float = 0.55

@export_group("Repair")
## Fraction of max HP required to clear the broken state (0.0 means any HP > 0 clears broken).
@export_range(0.0, 1.0, 0.05) var repair_clear_broken_ratio: float = 0.0

var _max_hp: Dictionary = {}
var _current_hp: Dictionary = {}
var _broken: Dictionary = {}
var _destroyed: bool = false
var _configured_externally: bool = false
var _has_state_changed: bool = false


func _init() -> void:
	_init_from_exports()


func _ready() -> void:
	if not _configured_externally and not _has_state_changed:
		_init_from_exports()


func _init_from_exports() -> void:
	_max_hp = {
		PART_TORSO: maxf(max_torso_hp, 1.0),
		PART_LEGS: maxf(max_legs_hp, 1.0),
		PART_ARMS: maxf(max_arms_hp, 1.0),
	}
	_current_hp = {
		PART_TORSO: _max_hp[PART_TORSO],
		PART_LEGS: _max_hp[PART_LEGS],
		PART_ARMS: _max_hp[PART_ARMS],
	}
	_broken = {
		PART_TORSO: false,
		PART_LEGS: false,
		PART_ARMS: false,
	}
	_destroyed = false


static func part_type_to_name(part_type: PartType) -> String:
	match part_type:
		PartType.TORSO:
			return PART_TORSO
		PartType.LEGS:
			return PART_LEGS
		PartType.ARMS:
			return PART_ARMS
	return PART_TORSO


static func is_valid_part(part_name: String) -> bool:
	return part_name == PART_TORSO or part_name == PART_LEGS or part_name == PART_ARMS


func configure_max_hp(torso_hp: float, legs_hp: float, arms_hp: float, reset_current: bool = true) -> void:
	_configured_externally = true
	max_torso_hp = maxf(torso_hp, 1.0)
	max_legs_hp = maxf(legs_hp, 1.0)
	max_arms_hp = maxf(arms_hp, 1.0)
	_max_hp[PART_TORSO] = max_torso_hp
	_max_hp[PART_LEGS] = max_legs_hp
	_max_hp[PART_ARMS] = max_arms_hp
	if reset_current:
		reset_full()
	else:
		for part_name: String in ALL_PARTS:
			_current_hp[part_name] = clampf(float(_current_hp.get(part_name, _max_hp[part_name])), 0.0, float(_max_hp[part_name]))


func reset_full() -> void:
	_has_state_changed = false
	_max_hp[PART_TORSO] = maxf(max_torso_hp, 1.0)
	_max_hp[PART_LEGS] = maxf(max_legs_hp, 1.0)
	_max_hp[PART_ARMS] = maxf(max_arms_hp, 1.0)
	for part_name: String in ALL_PARTS:
		_current_hp[part_name] = float(_max_hp[part_name])
		_broken[part_name] = false
	_destroyed = false


func apply_damage(part_name: String, amount: float) -> float:
	var key: String = part_name.to_lower()
	if not is_valid_part(key) or amount <= 0.0 or _destroyed:
		return 0.0
	var owner_node: Node = get_parent()
	if owner_node != null and owner_node.has_method("is_spawn_protected") and bool(owner_node.call("is_spawn_protected")):
		return 0.0

	var prev_hp: float = float(_current_hp[key])
	var max_hp: float = float(_max_hp[key])
	var new_hp: float = maxf(prev_hp - amount, 0.0)
	var actual_damage: float = prev_hp - new_hp
	_current_hp[key] = new_hp
	_has_state_changed = true

	part_damaged.emit(key, actual_damage, new_hp, max_hp)

	if new_hp <= 0.0 and not bool(_broken[key]):
		_broken[key] = true
		part_broken.emit(key)

	if key == PART_TORSO and new_hp <= 0.0 and not _destroyed:
		_destroyed = true
		mech_destroyed.emit()

	return actual_damage


func repair_part(part_name: String, amount: float) -> float:
	var key: String = part_name.to_lower()
	if not is_valid_part(key) or amount <= 0.0 or _destroyed:
		return 0.0

	var prev_hp: float = float(_current_hp[key])
	var max_hp: float = float(_max_hp[key])
	var new_hp: float = minf(prev_hp + amount, max_hp)
	var actual_healed: float = new_hp - prev_hp
	_current_hp[key] = new_hp

	var was_broken: bool = bool(_broken[key])
	if was_broken and _meets_repair_clear_threshold(new_hp, max_hp):
		_broken[key] = false

	if actual_healed > 0.0 or (was_broken and not bool(_broken[key])):
		_has_state_changed = true
		part_repaired.emit(key, new_hp, max_hp)

	return actual_healed


func repair_all(amount: float) -> float:
	if amount <= 0.0 or _destroyed:
		return 0.0
	var total_healed: float = 0.0
	for part_name: String in ALL_PARTS:
		total_healed += repair_part(part_name, amount)
	return total_healed


func _meets_repair_clear_threshold(current_hp: float, max_hp: float) -> bool:
	if repair_clear_broken_ratio <= 0.0:
		return current_hp > 0.0
	return current_hp >= max_hp * repair_clear_broken_ratio


func get_part_hp(part_name: String) -> float:
	var key: String = part_name.to_lower()
	if not is_valid_part(key):
		return 0.0
	return float(_current_hp.get(key, 0.0))


func get_part_max_hp(part_name: String) -> float:
	var key: String = part_name.to_lower()
	if not is_valid_part(key):
		return 0.0
	return float(_max_hp.get(key, 0.0))


func get_part_hp_ratio(part_name: String) -> float:
	var max_hp: float = get_part_max_hp(part_name)
	if max_hp <= 0.0:
		return 0.0
	return clampf(get_part_hp(part_name) / max_hp, 0.0, 1.0)


func is_part_broken(part_name: String) -> bool:
	var key: String = part_name.to_lower()
	if not is_valid_part(key):
		return false
	return bool(_broken.get(key, false))


func is_destroyed() -> bool:
	return _destroyed


func has_any_damage() -> bool:
	for part_name: String in ALL_PARTS:
		if float(_current_hp[part_name]) < float(_max_hp[part_name]) or bool(_broken[part_name]):
			return true
	return false


func get_move_speed_multiplier() -> float:
	return broken_legs_move_speed_multiplier if is_part_broken(PART_LEGS) else 1.0


func get_turn_speed_multiplier() -> float:
	return broken_legs_turn_speed_multiplier if is_part_broken(PART_LEGS) else 1.0


func get_drift_control_multiplier() -> float:
	return broken_legs_drift_control_multiplier if is_part_broken(PART_LEGS) else 1.0


func get_spread_multiplier() -> float:
	return broken_arms_spread_multiplier if is_part_broken(PART_ARMS) else 1.0


func get_reload_time_multiplier() -> float:
	return broken_arms_reload_time_multiplier if is_part_broken(PART_ARMS) else 1.0


func get_aim_speed_multiplier() -> float:
	return broken_arms_aim_speed_multiplier if is_part_broken(PART_ARMS) else 1.0


func get_status() -> Dictionary:
	var parts_status: Dictionary = {}
	for part_name: String in ALL_PARTS:
		parts_status[part_name] = {
			"current_hp": get_part_hp(part_name),
			"max_hp": get_part_max_hp(part_name),
			"ratio": get_part_hp_ratio(part_name),
			"is_broken": is_part_broken(part_name),
		}
	return {
		"parts": parts_status,
		"destroyed": _destroyed,
		"move_speed_multiplier": get_move_speed_multiplier(),
		"turn_speed_multiplier": get_turn_speed_multiplier(),
		"drift_control_multiplier": get_drift_control_multiplier(),
		"spread_multiplier": get_spread_multiplier(),
		"reload_time_multiplier": get_reload_time_multiplier(),
		"aim_speed_multiplier": get_aim_speed_multiplier(),
	}
