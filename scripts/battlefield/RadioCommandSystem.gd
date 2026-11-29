class_name RadioCommandSystem
extends Node

signal radio_command_issued(order: Dictionary)
signal radio_log_added(entry: Dictionary)

const CMD_ATTACK := "ATTACK"
const CMD_REGROUP := "REGROUP"
const CMD_REPAIR := "REPAIR"
const CMD_DEFEND := "DEFEND"
const CMD_CORE_ALERT := "CORE_ALERT"

const CORE_ALERT_MESSAGE_FRIENDLY := "WARNING: 敵ATが自軍コアを攻撃中！至急迎撃せよ！"
const CORE_ALERT_MESSAGE_ENEMY := "敵軍ベースコアへ攻撃開始！前線を押し込め！"

const VALID_COMMANDS: Array[String] = [
	CMD_ATTACK,
	CMD_REGROUP,
	CMD_REPAIR,
	CMD_DEFEND,
]

const COMMAND_LABELS: Dictionary = {
	CMD_ATTACK: "攻撃/制圧",
	CMD_REGROUP: "集合/援護",
	CMD_REPAIR: "修理要請",
	CMD_DEFEND: "防衛",
}

const COMMAND_MESSAGES: Dictionary = {
	CMD_ATTACK: "攻撃・制圧開始！目標地点へ前進せよ！",
	CMD_REGROUP: "全機集合！自機周辺を援護せよ！",
	CMD_REPAIR: "修理要請！支援機は至急合流を頼む！",
	CMD_DEFEND: "防衛指示！現在地・防衛ラインを死守せよ！",
}

const ROLE_ACK_MESSAGES: Dictionary = {
	"assault": {
		CMD_ATTACK: "了解、前線をこじ開ける！突撃する！",
		CMD_REGROUP: "了解、ローラー全開でそちらへ合流する！",
		CMD_REPAIR: "了解、修理完了まで周囲の敵を牽制する。",
		CMD_DEFEND: "了解、防衛ラインに張り付いて迎撃する。",
	},
	"heavy": {
		CMD_ATTACK: "了解、射線を確保して目標を叩き潰す。",
		CMD_REGROUP: "了解、速度は遅いが援護に向かっている。",
		CMD_REPAIR: "了解、修理中の正面は俺が火力で抑える。",
		CMD_DEFEND: "了解、アンカー展開。ここは一歩も通さん。",
	},
	"support": {
		CMD_ATTACK: "了解、後衛からスモークと補給で支える。",
		CMD_REGROUP: "了解、直ちに合流して態勢を立て直す。",
		CMD_REPAIR: "了解！リペアトーチ準備、今すぐ修理に向かう！",
		CMD_DEFEND: "了解、防衛位置で修理・補給を維持する。",
	},
	"default": {
		CMD_ATTACK: "了解、目標地点へ進軍する。",
		CMD_REGROUP: "了解、そちらへ合流・援護する。",
		CMD_REPAIR: "了解、支援態勢に入る。",
		CMD_DEFEND: "了解、現在地の防衛に就く。",
	},
}

@export var command_cooldown: float = 1.5
@export var order_duration: float = 20.0
@export var max_log_history: int = 32

var _elapsed_time: float = 0.0
var _cooldown_remaining_by_team: Dictionary = {}
var _active_orders_by_team: Dictionary = {}
var _log_history: Array[Dictionary] = []
var _next_order_seq: int = 1


func _ready() -> void:
	add_to_group("radio_command_systems")


func _process(delta: float) -> void:
	step_time(delta)


func step_time(delta: float) -> void:
	if delta <= 0.0:
		return

	_elapsed_time += delta

	for team_key in _cooldown_remaining_by_team.keys():
		var remaining: float = maxf(float(_cooldown_remaining_by_team.get(team_key, 0.0)) - delta, 0.0)
		_cooldown_remaining_by_team[team_key] = remaining

	var expired_teams: Array = []
	for team_key in _active_orders_by_team.keys():
		var order: Dictionary = _active_orders_by_team[team_key]
		var expires_at: float = float(order.get("expires_at", 0.0))
		var remaining_order_time: float = expires_at - _elapsed_time
		if remaining_order_time <= 0.0:
			expired_teams.append(team_key)
		else:
			order["remaining_time"] = remaining_order_time
			_active_orders_by_team[team_key] = order

	for team_key in expired_teams:
		_active_orders_by_team.erase(team_key)


func issue_command(command_id: String, issuer_pos: Vector3, target_pos: Vector3, team_id: int = 0) -> Dictionary:
	var cmd: String = command_id.strip_edges().to_upper()
	if not VALID_COMMANDS.has(cmd):
		return {}

	if get_cooldown_remaining(team_id) > 0.0:
		return {}

	var seq: int = _next_order_seq
	_next_order_seq += 1

	var duration: float = maxf(order_duration, 0.0)
	var issued_at: float = _elapsed_time
	var label: String = get_command_label(cmd)

	var order: Dictionary = {
		"id": seq,
		"command_id": cmd,
		"label": label,
		"issuer_pos": issuer_pos,
		"target_pos": target_pos,
		"team_id": team_id,
		"issued_at": issued_at,
		"expires_at": issued_at + duration,
		"remaining_time": duration,
	}

	_active_orders_by_team[team_id] = order
	_cooldown_remaining_by_team[team_id] = maxf(command_cooldown, 0.0)

	var entry: Dictionary = {
		"callsign": "CMD-01" if team_id == 0 else "ENM-CMD",
		"role_id": "commander",
		"command_id": cmd,
		"label": label,
		"message": str(COMMAND_MESSAGES.get(cmd, label)),
		"team_id": team_id,
		"is_ack": false,
		"timestamp": issued_at,
	}
	_append_log(entry)

	radio_command_issued.emit(order.duplicate(true))
	radio_log_added.emit(entry.duplicate(true))
	return order.duplicate(true)


func post_ai_ack(callsign: String, role_id: String, command_id: String) -> Dictionary:
	var cmd: String = command_id.strip_edges().to_upper()
	if not VALID_COMMANDS.has(cmd):
		return {}

	var role: String = role_id.strip_edges().to_lower()
	var tag: String = callsign.strip_edges()
	if tag.is_empty():
		tag = "ALLY-AI"

	var role_table: Dictionary = ROLE_ACK_MESSAGES.get(role, ROLE_ACK_MESSAGES["default"])
	var message: String = str(role_table.get(cmd, ROLE_ACK_MESSAGES["default"].get(cmd, "了解。")))

	var entry: Dictionary = {
		"callsign": tag,
		"role_id": role,
		"command_id": cmd,
		"label": get_command_label(cmd),
		"message": message,
		"team_id": 0,
		"is_ack": true,
		"timestamp": _elapsed_time,
	}
	_append_log(entry)

	radio_log_added.emit(entry.duplicate(true))
	return entry.duplicate(true)


func post_core_alert(team_id: int = 0, custom_message: String = "") -> Dictionary:
	var msg: String = custom_message.strip_edges()
	if msg.is_empty():
		msg = CORE_ALERT_MESSAGE_FRIENDLY if team_id == 0 else CORE_ALERT_MESSAGE_ENEMY

	var entry: Dictionary = {
		"callsign": "HQ-ALERT",
		"role_id": "command",
		"command_id": CMD_CORE_ALERT,
		"label": "緊急警報",
		"message": msg,
		"team_id": team_id,
		"is_ack": false,
		"is_alert": true,
		"timestamp": _elapsed_time,
	}
	_append_log(entry)

	radio_log_added.emit(entry.duplicate(true))
	return entry.duplicate(true)


func get_active_order(team_id: int = 0) -> Dictionary:
	if not _active_orders_by_team.has(team_id):
		return {}

	var order: Dictionary = _active_orders_by_team[team_id]
	var remaining_order_time: float = float(order.get("expires_at", 0.0)) - _elapsed_time
	if remaining_order_time <= 0.0:
		_active_orders_by_team.erase(team_id)
		return {}

	order["remaining_time"] = remaining_order_time
	_active_orders_by_team[team_id] = order
	return order.duplicate(true)


func get_cooldown_remaining(team_id: int = 0) -> float:
	return maxf(float(_cooldown_remaining_by_team.get(team_id, 0.0)), 0.0)


func is_on_cooldown(team_id: int = 0) -> bool:
	return get_cooldown_remaining(team_id) > 0.0


func get_command_label(command_id: String) -> String:
	var cmd: String = command_id.strip_edges().to_upper()
	return str(COMMAND_LABELS.get(cmd, cmd))


func get_log_history() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry in _log_history:
		result.append(entry.duplicate(true))
	return result


func reset() -> void:
	_elapsed_time = 0.0
	_cooldown_remaining_by_team.clear()
	_active_orders_by_team.clear()
	_log_history.clear()
	_next_order_seq = 1


func _append_log(entry: Dictionary) -> void:
	_log_history.append(entry)
	var cap: int = maxi(max_log_history, 1)
	while _log_history.size() > cap:
		_log_history.pop_front()
