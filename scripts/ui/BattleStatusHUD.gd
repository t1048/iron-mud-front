class_name BattleStatusHUD
extends Control

const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_ALLY := Color(0.36, 0.72, 0.66, 0.95)
const COLOR_ALLY_BG := Color(0.12, 0.24, 0.22, 0.92)
const COLOR_ENEMY := Color(0.88, 0.30, 0.22, 0.95)
const COLOR_ENEMY_BG := Color(0.28, 0.11, 0.09, 0.92)
const COLOR_NEUTRAL := Color(0.50, 0.52, 0.48, 0.90)
const COLOR_NEUTRAL_BG := Color(0.14, 0.15, 0.13, 0.88)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 1.0)
const COLOR_AMBER_DIM := Color(0.42, 0.28, 0.07, 0.92)
const COLOR_RED := Color(0.92, 0.24, 0.18, 1.0)
const COLOR_ALERT_BG_DIM := Color(0.42, 0.05, 0.04, 0.90)
const COLOR_ALERT_BG_BRIGHT := Color(0.86, 0.14, 0.10, 0.96)
const COLOR_ALERT_TEXT_DIM := Color(1.0, 0.78, 0.72, 1.0)
const COLOR_ALERT_TEXT_BRIGHT := Color(1.0, 1.0, 0.96, 1.0)
const COLOR_DEFENSE_SHIELDED := Color(0.38, 0.82, 0.96, 1.0)
const COLOR_DEFENSE_SHIELDED_BG := Color(0.08, 0.22, 0.30, 0.92)
const COLOR_DEFENSE_EXPOSED := Color(0.95, 0.68, 0.18, 1.0)
const COLOR_DEFENSE_EXPOSED_BG := Color(0.34, 0.23, 0.06, 0.92)
const COLOR_DEFENSE_VULNERABLE := Color(1.0, 0.32, 0.20, 1.0)
const COLOR_DEFENSE_VULNERABLE_BG := Color(0.44, 0.10, 0.06, 0.95)
const CORE_ALERT_SIREN_INTERVAL: float = 2.2
const CORE_ALERT_BANNER_TEXT := "WARNING: BASE CORE UNDER ATTACK!"
const PLANT_BONUS_DURATION: float = 2.8
const PLANT_BONUS_FADE_DURATION: float = 0.6

const PLANT_IDS: Array[String] = ["A", "B", "C"]

var _timer_label: Label = null
var _friendly_gauge_label: Label = null
var _enemy_gauge_label: Label = null
var _friendly_gauge_bar: ProgressBar = null
var _enemy_gauge_bar: ProgressBar = null
var _friendly_core_label: Label = null
var _enemy_core_label: Label = null
var _friendly_core_bar: ProgressBar = null
var _enemy_core_bar: ProgressBar = null
var _friendly_core_defense_panel: PanelContainer = null
var _friendly_core_defense_label: Label = null
var _friendly_core_defense_style: StyleBoxFlat = null
var _enemy_core_defense_panel: PanelContainer = null
var _enemy_core_defense_label: Label = null
var _enemy_core_defense_style: StyleBoxFlat = null
var _core_alert_banner: PanelContainer = null
var _core_alert_label: Label = null
var _core_alert_style: StyleBoxFlat = null
var _plant_bonus_banner: PanelContainer = null
var _plant_bonus_label: Label = null
var _plant_bonus_style: StyleBoxFlat = null
var _pre_match_banner: PanelContainer = null
var _pre_match_label: Label = null
var _pre_match_style: StyleBoxFlat = null

var _plant_panels: Dictionary = {}
var _plant_styles: Dictionary = {}
var _plant_labels: Dictionary = {}
var _plant_bars: Dictionary = {}
var _plant_bar_fills: Dictionary = {}
var _plant_states: Dictionary = {}

var _friendly_gauge_ratio: float = 1.0
var _enemy_gauge_ratio: float = 1.0
var _friendly_core_ratio: float = 1.0
var _enemy_core_ratio: float = 1.0
var _friendly_core_defense_state: String = "SHIELDED"
var _enemy_core_defense_state: String = "SHIELDED"
var _friendly_core_damage_mult: float = 0.5
var _enemy_core_damage_mult: float = 0.5
var _timer_text: String = "08:00"
var _flash_time: float = 0.0
var _core_alert_active: bool = false
var _core_alert_flash_time: float = 0.0
var _core_alert_siren_cooldown: float = 0.0
var _core_alert_siren_count: int = 0
var _plant_bonus_timer: float = 0.0
var _plant_bonus_text: String = ""
var _pre_match_countdown: float = 0.0
var _last_time_remaining: float = 480.0
var _match_manager: Node = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ensure_nodes()
	_init_default_plant_states()
	_ensure_match_manager_bound()
	update_match_state({
		"time_remaining": 480.0,
		"friendly_gauge": 1000.0,
		"enemy_gauge": 1000.0,
		"max_gauge": 1000.0,
		"friendly_core_hp": 2000.0,
		"friendly_core_max_hp": 2000.0,
		"enemy_core_hp": 2000.0,
		"enemy_core_max_hp": 2000.0,
		"plants": [
			{"id": "A", "owner_team": -1, "progress": 0.0, "contested": false},
			{"id": "B", "owner_team": -1, "progress": 0.0, "contested": false},
			{"id": "C", "owner_team": -1, "progress": 0.0, "contested": false},
		],
	})


func _exit_tree() -> void:
	_unbind_match_manager()


func _process(delta: float) -> void:
	_ensure_match_manager_bound()
	var has_contested: bool = false
	for pid in PLANT_IDS:
		var state: Dictionary = _plant_states.get(pid, {})
		if bool(state.get("contested", false)):
			has_contested = true
			break
	if has_contested:
		_flash_time += delta
		var pulse: float = 0.5 + 0.5 * sin(_flash_time * 9.0)
		for pid in PLANT_IDS:
			var state: Dictionary = _plant_states.get(pid, {})
			if bool(state.get("contested", false)):
				_apply_contested_flash(pid, pulse)

	if _core_alert_active:
		_core_alert_flash_time += delta
		var alert_pulse: float = 0.5 + 0.5 * sin(_core_alert_flash_time * 11.0)
		_apply_core_alert_flash(alert_pulse)
		_core_alert_siren_cooldown -= delta
		if _core_alert_siren_cooldown <= 0.0:
			_play_core_alert_siren()
			_core_alert_siren_cooldown = CORE_ALERT_SIREN_INTERVAL
	else:
		_core_alert_siren_cooldown = maxf(0.0, _core_alert_siren_cooldown - delta)

	if _plant_bonus_timer > 0.0:
		_plant_bonus_timer = maxf(0.0, _plant_bonus_timer - delta)
		if _plant_bonus_banner != null:
			if _plant_bonus_timer <= 0.0:
				_plant_bonus_banner.visible = false
				_plant_bonus_banner.modulate.a = 1.0
			elif _plant_bonus_timer < PLANT_BONUS_FADE_DURATION:
				_plant_bonus_banner.modulate.a = clampf(_plant_bonus_timer / PLANT_BONUS_FADE_DURATION, 0.0, 1.0)
			else:
				_plant_bonus_banner.modulate.a = 1.0


func update_match_state(snapshot: Dictionary) -> void:
	_ensure_nodes()
	_ensure_match_manager_bound()
	if _plant_states.is_empty():
		_init_default_plant_states()

	var time_remaining: float = maxf(float(snapshot.get("time_remaining", 0.0)), 0.0)
	var max_gauge: float = maxf(float(snapshot.get("max_gauge", 1000.0)), 1.0)
	var friendly_gauge: float = clampf(float(snapshot.get("friendly_gauge", max_gauge)), 0.0, max_gauge)
	var enemy_gauge: float = clampf(float(snapshot.get("enemy_gauge", max_gauge)), 0.0, max_gauge)

	var friendly_core_max: float = maxf(float(snapshot.get("friendly_core_max_hp", 2000.0)), 1.0)
	var friendly_core_hp: float = clampf(float(snapshot.get("friendly_core_hp", friendly_core_max)), 0.0, friendly_core_max)
	var enemy_core_max: float = maxf(float(snapshot.get("enemy_core_max_hp", 2000.0)), 1.0)
	var enemy_core_hp: float = clampf(float(snapshot.get("enemy_core_hp", enemy_core_max)), 0.0, enemy_core_max)

	_friendly_gauge_ratio = clampf(friendly_gauge / max_gauge, 0.0, 1.0)
	_enemy_gauge_ratio = clampf(enemy_gauge / max_gauge, 0.0, 1.0)
	_friendly_core_ratio = clampf(friendly_core_hp / friendly_core_max, 0.0, 1.0)
	_enemy_core_ratio = clampf(enemy_core_hp / enemy_core_max, 0.0, 1.0)

	var total_sec: int = int(floor(time_remaining + 0.0001))
	var mins: int = int(total_sec / 60)
	var secs: int = total_sec % 60
	_timer_text = "%02d:%02d" % [mins, secs]
	_last_time_remaining = time_remaining

	if _pre_match_countdown > 0.0:
		_refresh_pre_match_display()
	else:
		_apply_regular_timer_display()

	if _friendly_gauge_label != null:
		_friendly_gauge_label.text = "%d" % int(round(friendly_gauge))
	if _friendly_gauge_bar != null:
		_friendly_gauge_bar.value = _friendly_gauge_ratio

	if _enemy_gauge_label != null:
		_enemy_gauge_label.text = "%d" % int(round(enemy_gauge))
	if _enemy_gauge_bar != null:
		_enemy_gauge_bar.value = _enemy_gauge_ratio

	if _friendly_core_label != null:
		_friendly_core_label.text = "CORE %d%%" % int(round(_friendly_core_ratio * 100.0))
	if _friendly_core_bar != null:
		_friendly_core_bar.value = _friendly_core_ratio

	if _enemy_core_label != null:
		_enemy_core_label.text = "CORE %d%%" % int(round(_enemy_core_ratio * 100.0))
	if _enemy_core_bar != null:
		_enemy_core_bar.value = _enemy_core_ratio

	var plants_val: Variant = snapshot.get("plants", [])
	if plants_val is Array:
		var plants_arr: Array = plants_val
		for item in plants_arr:
			if item is Dictionary:
				var p: Dictionary = item
				var pid: String = str(p.get("id", "")).to_upper().strip_edges()
				if pid.is_empty():
					continue
				var owner_team: int = int(p.get("owner_team", -1))
				var progress: float = clampf(float(p.get("progress", 0.0)), -1.0, 1.0)
				var contested: bool = bool(p.get("contested", false))
				_update_plant_badge(pid, owner_team, progress, contested)

	_refresh_core_defense_badges(snapshot)

	var core_alert: bool = bool(snapshot.get("friendly_core_under_attack", false)) and not bool(snapshot.get("match_ended", false))
	set_core_alert(core_alert)


func set_pre_match_countdown(remaining_sec: float) -> void:
	_ensure_nodes()
	_pre_match_countdown = maxf(0.0, remaining_sec)
	_refresh_pre_match_display()


func is_pre_match_waiting() -> bool:
	return _pre_match_countdown > 0.0


func _apply_regular_timer_display() -> void:
	if _timer_label == null:
		return
	_timer_label.text = _timer_text
	if _last_time_remaining <= 15.0:
		_timer_label.add_theme_color_override("font_color", COLOR_RED)
	elif _last_time_remaining <= 60.0:
		_timer_label.add_theme_color_override("font_color", COLOR_AMBER)
	else:
		_timer_label.add_theme_color_override("font_color", COLOR_NORMAL)


func _refresh_pre_match_display() -> void:
	if _pre_match_countdown > 0.0:
		if _pre_match_banner != null:
			_pre_match_banner.visible = true
		if _pre_match_label != null:
			_pre_match_label.text = "作戦開始まで // MATCH START IN %.1fs" % _pre_match_countdown
		if _timer_label != null:
			_timer_label.text = "WAIT %.1fs" % _pre_match_countdown
			_timer_label.add_theme_color_override("font_color", COLOR_AMBER)
	else:
		if _pre_match_banner != null:
			_pre_match_banner.visible = false
		_apply_regular_timer_display()


func bind_match_manager(mm: Node) -> void:
	if mm == _match_manager and is_instance_valid(_match_manager):
		return
	_unbind_match_manager()
	if mm == null or not is_instance_valid(mm):
		return
	_match_manager = mm
	if _match_manager.has_signal("plant_captured_bonus") and not _match_manager.is_connected("plant_captured_bonus", _on_plant_captured_bonus):
		_match_manager.connect("plant_captured_bonus", _on_plant_captured_bonus)
	_refresh_core_defense_badges({})


func show_plant_capture_bonus(capturing_team: int, penalized_team: int, plant_id: String, penalty_amount: float) -> void:
	_ensure_nodes()
	var pid: String = plant_id.to_upper().strip_edges()
	if pid.is_empty():
		pid = "?"
	var pen: int = int(round(maxf(0.0, penalty_amount)))
	var is_friendly_capture: bool = (capturing_team == 0)
	var target_team_label: String = "ENEMY GAUGE" if penalized_team == 1 else "FRIENDLY GAUGE"
	if is_friendly_capture:
		_plant_bonus_text = "PLANT %s CAPTURED! %s -%d" % [pid, target_team_label, pen]
	else:
		_plant_bonus_text = "ENEMY CAPTURED PLANT %s! %s -%d" % [pid, target_team_label, pen]

	_plant_bonus_timer = PLANT_BONUS_DURATION
	if _plant_bonus_label != null:
		_plant_bonus_label.text = _plant_bonus_text
		_plant_bonus_label.add_theme_color_override("font_color", Color(0.86, 0.98, 0.95, 1.0) if is_friendly_capture else Color(1.0, 0.88, 0.84, 1.0))
	if _plant_bonus_style != null:
		_plant_bonus_style.bg_color = COLOR_ALLY_BG if is_friendly_capture else COLOR_ENEMY_BG
		_plant_bonus_style.border_color = COLOR_ALLY if is_friendly_capture else COLOR_ENEMY
	if _plant_bonus_banner != null:
		_update_plant_bonus_banner_position()
		_plant_bonus_banner.modulate.a = 1.0
		_plant_bonus_banner.visible = true


func set_core_alert(active: bool) -> void:
	_ensure_nodes()
	var was_active: bool = _core_alert_active
	_core_alert_active = active
	if _core_alert_banner != null:
		_core_alert_banner.visible = active
	if _core_alert_label != null:
		_core_alert_label.text = CORE_ALERT_BANNER_TEXT
	_update_plant_bonus_banner_position()
	if active:
		if not was_active:
			_core_alert_flash_time = 0.0
			_apply_core_alert_flash(1.0)
			if _core_alert_siren_cooldown <= 0.0:
				_play_core_alert_siren()
				_core_alert_siren_cooldown = CORE_ALERT_SIREN_INTERVAL
	else:
		_core_alert_flash_time = 0.0


func is_core_alert_active() -> bool:
	return _core_alert_active


func get_core_alert_banner() -> Control:
	_ensure_nodes()
	return _core_alert_banner


func get_core_alert_siren_count() -> int:
	return _core_alert_siren_count


func is_plant_bonus_visible() -> bool:
	return _plant_bonus_banner != null and _plant_bonus_banner.visible


func get_plant_bonus_text() -> String:
	return _plant_bonus_text


func get_plant_bonus_banner() -> Control:
	_ensure_nodes()
	return _plant_bonus_banner


func get_friendly_core_defense_state() -> String:
	return _friendly_core_defense_state


func get_enemy_core_defense_state() -> String:
	return _enemy_core_defense_state


func get_friendly_core_damage_multiplier() -> float:
	return _friendly_core_damage_mult


func get_enemy_core_damage_multiplier() -> float:
	return _enemy_core_damage_mult


func get_friendly_core_defense_label() -> Label:
	_ensure_nodes()
	return _friendly_core_defense_label


func get_enemy_core_defense_label() -> Label:
	_ensure_nodes()
	return _enemy_core_defense_label


func get_timer_text() -> String:
	return _timer_text


func get_friendly_gauge_ratio() -> float:
	return _friendly_gauge_ratio


func get_enemy_gauge_ratio() -> float:
	return _enemy_gauge_ratio


func get_friendly_core_ratio() -> float:
	return _friendly_core_ratio


func get_enemy_core_ratio() -> float:
	return _enemy_core_ratio


func get_plant_state(plant_id: String) -> Dictionary:
	var pid: String = plant_id.to_upper().strip_edges()
	var state: Variant = _plant_states.get(pid, {})
	if state is Dictionary:
		return state
	return {}


func _update_plant_badge(pid: String, owner_team: int, progress: float, contested: bool) -> void:
	_plant_states[pid] = {
		"id": pid,
		"owner_team": owner_team,
		"progress": progress,
		"contested": contested,
	}

	var style: StyleBoxFlat = _plant_styles.get(pid, null) as StyleBoxFlat
	var label: Label = _plant_labels.get(pid, null) as Label
	var bar: ProgressBar = _plant_bars.get(pid, null) as ProgressBar
	var fill: StyleBoxFlat = _plant_bar_fills.get(pid, null) as StyleBoxFlat

	var border_col: Color = COLOR_NEUTRAL
	var bg_col: Color = COLOR_NEUTRAL_BG
	var text_col: Color = COLOR_NORMAL
	var bar_col: Color = COLOR_NEUTRAL

	if contested:
		border_col = COLOR_AMBER
		bg_col = COLOR_AMBER_DIM
		text_col = COLOR_AMBER
		bar_col = COLOR_AMBER
	elif owner_team == 0:
		border_col = COLOR_ALLY
		bg_col = COLOR_ALLY_BG
		text_col = COLOR_ALLY
		bar_col = COLOR_ALLY
	elif owner_team == 1:
		border_col = COLOR_ENEMY
		bg_col = COLOR_ENEMY_BG
		text_col = COLOR_ENEMY
		bar_col = COLOR_ENEMY
	else:
		if progress > 0.05:
			bar_col = COLOR_ALLY
		elif progress < -0.05:
			bar_col = COLOR_ENEMY

	if style != null:
		style.border_color = border_col
		style.bg_color = bg_col
	if label != null:
		label.text = pid
		label.add_theme_color_override("font_color", text_col)
	if bar != null:
		bar.value = absf(progress)
	if fill != null:
		fill.bg_color = bar_col


func _apply_contested_flash(pid: String, pulse: float) -> void:
	var style: StyleBoxFlat = _plant_styles.get(pid, null) as StyleBoxFlat
	var label: Label = _plant_labels.get(pid, null) as Label
	if style != null:
		style.bg_color = COLOR_AMBER_DIM.lerp(Color(0.68, 0.44, 0.08, 0.95), pulse)
		style.border_color = COLOR_AMBER
	if label != null:
		label.add_theme_color_override("font_color", COLOR_AMBER.lerp(Color(1.0, 0.94, 0.72, 1.0), pulse))


func _apply_core_alert_flash(pulse: float) -> void:
	if _core_alert_style != null:
		_core_alert_style.bg_color = COLOR_ALERT_BG_DIM.lerp(COLOR_ALERT_BG_BRIGHT, pulse)
		_core_alert_style.border_color = COLOR_RED.lerp(Color(1.0, 0.65, 0.25, 1.0), pulse)
	if _core_alert_label != null:
		_core_alert_label.add_theme_color_override("font_color", COLOR_ALERT_TEXT_DIM.lerp(COLOR_ALERT_TEXT_BRIGHT, pulse))


func _play_core_alert_siren() -> void:
	var audio_mgr: Node = _resolve_audio_manager()
	if audio_mgr == null:
		return
	if audio_mgr.has_method("play_core_alert"):
		audio_mgr.call("play_core_alert")
		_core_alert_siren_count += 1
	elif audio_mgr.has_method("play_alarm"):
		audio_mgr.call("play_alarm", "core_damage")
		_core_alert_siren_count += 1


func _resolve_audio_manager() -> Node:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var nodes: Array = tree.get_nodes_in_group("audio_manager")
	for n: Variant in nodes:
		if is_instance_valid(n) and n is Node:
			return n as Node
	return null


func _ensure_match_manager_bound() -> void:
	if _match_manager != null and is_instance_valid(_match_manager):
		return
	_match_manager = null
	var mm: Node = _resolve_match_manager()
	if mm != null:
		bind_match_manager(mm)


func _unbind_match_manager() -> void:
	if _match_manager != null and is_instance_valid(_match_manager):
		if _match_manager.has_signal("plant_captured_bonus") and _match_manager.is_connected("plant_captured_bonus", _on_plant_captured_bonus):
			_match_manager.disconnect("plant_captured_bonus", _on_plant_captured_bonus)
	_match_manager = null


func _resolve_match_manager() -> Node:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var nodes: Array = tree.get_nodes_in_group("match_managers")
	for n: Variant in nodes:
		if is_instance_valid(n) and n is Node:
			return n as Node
	return null


func _on_plant_captured_bonus(capturing_team: int, penalized_team: int, plant_id: String, penalty_amount: float) -> void:
	show_plant_capture_bonus(capturing_team, penalized_team, plant_id, penalty_amount)
	_refresh_core_defense_badges({})


func _refresh_core_defense_badges(snapshot: Dictionary) -> void:
	var f_def: Dictionary = _resolve_core_defense(0, snapshot)
	_friendly_core_defense_state = str(f_def.get("state", "SHIELDED"))
	_friendly_core_damage_mult = float(f_def.get("multiplier", 0.5))
	_apply_core_defense_visual(
		_friendly_core_defense_label,
		_friendly_core_defense_style,
		_friendly_core_defense_state,
		_friendly_core_damage_mult
	)

	var e_def: Dictionary = _resolve_core_defense(1, snapshot)
	_enemy_core_defense_state = str(e_def.get("state", "SHIELDED"))
	_enemy_core_damage_mult = float(e_def.get("multiplier", 0.5))
	_apply_core_defense_visual(
		_enemy_core_defense_label,
		_enemy_core_defense_style,
		_enemy_core_defense_state,
		_enemy_core_damage_mult
	)


func _resolve_core_defense(target_team_id: int, snapshot: Dictionary) -> Dictionary:
	if _match_manager != null and is_instance_valid(_match_manager):
		var has_state: bool = _match_manager.has_method("get_core_defense_state")
		var has_mult: bool = _match_manager.has_method("get_core_damage_multiplier")
		if has_state or has_mult:
			var mult: float = float(_match_manager.call("get_core_damage_multiplier", target_team_id)) if has_mult else 0.5
			var state_str: String = str(_match_manager.call("get_core_defense_state", target_team_id)).to_upper().strip_edges() if has_state else _state_from_multiplier(mult)
			if not has_mult:
				mult = _multiplier_from_state(state_str)
			return {"state": state_str, "multiplier": mult}

	var prefix: String = "friendly" if target_team_id == 0 else "enemy"
	var state_key: String = "%s_core_defense_state" % prefix
	var mult_key: String = "%s_core_damage_multiplier" % prefix
	if snapshot.has(state_key) or snapshot.has(mult_key):
		var mult: float = float(snapshot.get(mult_key, 0.5))
		var state_str: String = str(snapshot.get(state_key, _state_from_multiplier(mult))).to_upper().strip_edges()
		if not snapshot.has(mult_key):
			mult = _multiplier_from_state(state_str)
		return {"state": state_str, "multiplier": mult}

	var attacker_team: int = 1 - target_team_id
	var attacker_plants: int = 0
	for pid in PLANT_IDS:
		var p_state: Dictionary = _plant_states.get(pid, {})
		if int(p_state.get("owner_team", -1)) == attacker_team:
			attacker_plants += 1
	if attacker_plants >= 3:
		return {"state": "VULNERABLE", "multiplier": 1.25}
	if attacker_plants == 2:
		return {"state": "EXPOSED", "multiplier": 1.0}
	return {"state": "SHIELDED", "multiplier": 0.5}


func _state_from_multiplier(mult: float) -> String:
	if mult >= 1.2:
		return "VULNERABLE"
	if mult >= 0.9:
		return "EXPOSED"
	return "SHIELDED"


func _multiplier_from_state(state_str: String) -> float:
	match state_str:
		"VULNERABLE":
			return 1.25
		"EXPOSED":
			return 1.0
		_:
			return 0.5


func _apply_core_defense_visual(label: Label, style: StyleBoxFlat, state_str: String, mult: float) -> void:
	var pct: int = int(round(maxf(0.0, mult) * 100.0))
	var badge_text: String = "SHIELD %d%%" % pct
	var fg_col: Color = COLOR_DEFENSE_SHIELDED
	var bg_col: Color = COLOR_DEFENSE_SHIELDED_BG

	match state_str:
		"EXPOSED":
			badge_text = "OPEN %d%%" % pct
			fg_col = COLOR_DEFENSE_EXPOSED
			bg_col = COLOR_DEFENSE_EXPOSED_BG
		"VULNERABLE":
			badge_text = "BREAK %d%%" % pct
			fg_col = COLOR_DEFENSE_VULNERABLE
			bg_col = COLOR_DEFENSE_VULNERABLE_BG
		_:
			badge_text = "SHIELD %d%%" % pct
			fg_col = COLOR_DEFENSE_SHIELDED
			bg_col = COLOR_DEFENSE_SHIELDED_BG

	if label != null:
		label.text = badge_text
		label.add_theme_color_override("font_color", fg_col)
	if style != null:
		style.bg_color = bg_col
		style.border_color = fg_col


func _update_plant_bonus_banner_position() -> void:
	if _plant_bonus_banner == null:
		return
	var top_y: float = 120.0 if _core_alert_active else 88.0
	_plant_bonus_banner.offset_top = top_y
	_plant_bonus_banner.offset_bottom = top_y + 30.0


func _create_core_defense_badge(node_name: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.name = node_name
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_DEFENSE_SHIELDED_BG
	style.border_color = COLOR_DEFENSE_SHIELDED
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 2
	style.corner_radius_top_right = 2
	style.corner_radius_bottom_right = 2
	style.corner_radius_bottom_left = 2
	style.content_margin_left = 5
	style.content_margin_right = 5
	style.content_margin_top = 1
	style.content_margin_bottom = 1
	panel.add_theme_stylebox_override("panel", style)

	var lbl := Label.new()
	lbl.name = "DefenseLabel"
	lbl.text = "SHIELD 50%"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", COLOR_DEFENSE_SHIELDED)
	panel.add_child(lbl)

	return {"panel": panel, "label": lbl, "style": style}


func _init_default_plant_states() -> void:
	for pid in PLANT_IDS:
		_plant_states[pid] = {
			"id": pid,
			"owner_team": -1,
			"progress": 0.0,
			"contested": false,
		}


func _ensure_nodes() -> void:
	if _timer_label == null:
		_timer_label = get_node_or_null("Panel/MainHBox/CenterVBox/TimerLabel") as Label
	if _friendly_gauge_label == null:
		_friendly_gauge_label = get_node_or_null("Panel/MainHBox/FriendlyVBox/GaugeHeader/FriendlyGaugeLabel") as Label
	if _friendly_gauge_bar == null:
		_friendly_gauge_bar = get_node_or_null("Panel/MainHBox/FriendlyVBox/FriendlyGaugeBar") as ProgressBar
	if _friendly_core_label == null:
		_friendly_core_label = get_node_or_null("Panel/MainHBox/FriendlyVBox/CoreRow/FriendlyCoreLabel") as Label
	if _friendly_core_bar == null:
		_friendly_core_bar = get_node_or_null("Panel/MainHBox/FriendlyVBox/CoreRow/FriendlyCoreBar") as ProgressBar

	if _enemy_gauge_label == null:
		_enemy_gauge_label = get_node_or_null("Panel/MainHBox/EnemyVBox/GaugeHeader/EnemyGaugeLabel") as Label
	if _enemy_gauge_bar == null:
		_enemy_gauge_bar = get_node_or_null("Panel/MainHBox/EnemyVBox/EnemyGaugeBar") as ProgressBar
	if _enemy_core_label == null:
		_enemy_core_label = get_node_or_null("Panel/MainHBox/EnemyVBox/CoreRow/EnemyCoreLabel") as Label
	if _enemy_core_bar == null:
		_enemy_core_bar = get_node_or_null("Panel/MainHBox/EnemyVBox/CoreRow/EnemyCoreBar") as ProgressBar

	if _friendly_core_defense_panel == null:
		var f_core_row: HBoxContainer = get_node_or_null("Panel/MainHBox/FriendlyVBox/CoreRow") as HBoxContainer
		if f_core_row != null:
			_friendly_core_defense_panel = f_core_row.get_node_or_null("FriendlyCoreDefenseBadge") as PanelContainer
			if _friendly_core_defense_panel == null:
				var f_badge: Dictionary = _create_core_defense_badge("FriendlyCoreDefenseBadge")
				_friendly_core_defense_panel = f_badge["panel"] as PanelContainer
				_friendly_core_defense_label = f_badge["label"] as Label
				_friendly_core_defense_style = f_badge["style"] as StyleBoxFlat
				f_core_row.add_child(_friendly_core_defense_panel)
			else:
				_friendly_core_defense_label = _friendly_core_defense_panel.get_node_or_null("DefenseLabel") as Label
				_friendly_core_defense_style = _friendly_core_defense_panel.get_theme_stylebox("panel") as StyleBoxFlat

	if _enemy_core_defense_panel == null:
		var e_core_row: HBoxContainer = get_node_or_null("Panel/MainHBox/EnemyVBox/CoreRow") as HBoxContainer
		if e_core_row != null:
			_enemy_core_defense_panel = e_core_row.get_node_or_null("EnemyCoreDefenseBadge") as PanelContainer
			if _enemy_core_defense_panel == null:
				var e_badge: Dictionary = _create_core_defense_badge("EnemyCoreDefenseBadge")
				_enemy_core_defense_panel = e_badge["panel"] as PanelContainer
				_enemy_core_defense_label = e_badge["label"] as Label
				_enemy_core_defense_style = e_badge["style"] as StyleBoxFlat
				e_core_row.add_child(_enemy_core_defense_panel)
				e_core_row.move_child(_enemy_core_defense_panel, 0)
			else:
				_enemy_core_defense_label = _enemy_core_defense_panel.get_node_or_null("DefenseLabel") as Label
				_enemy_core_defense_style = _enemy_core_defense_panel.get_theme_stylebox("panel") as StyleBoxFlat

	if _plant_panels.is_empty():
		for pid in PLANT_IDS:
			var base_path: String = "Panel/MainHBox/CenterVBox/PlantRow/PlantBadge%s" % pid
			var panel: PanelContainer = get_node_or_null(base_path) as PanelContainer
			var label: Label = get_node_or_null(base_path + "/VBox/PlantLabel") as Label
			var bar: ProgressBar = get_node_or_null(base_path + "/VBox/CaptureBar") as ProgressBar
			if panel != null:
				_plant_panels[pid] = panel
				var style := StyleBoxFlat.new()
				style.bg_color = COLOR_NEUTRAL_BG
				style.border_color = COLOR_NEUTRAL
				style.border_width_left = 2
				style.border_width_top = 1
				style.border_width_right = 2
				style.border_width_bottom = 2
				style.corner_radius_top_left = 2
				style.corner_radius_top_right = 2
				style.corner_radius_bottom_right = 2
				style.corner_radius_bottom_left = 2
				panel.add_theme_stylebox_override("panel", style)
				_plant_styles[pid] = style
			if label != null:
				_plant_labels[pid] = label
			if bar != null:
				_plant_bars[pid] = bar
				var fill := StyleBoxFlat.new()
				fill.bg_color = COLOR_NEUTRAL
				bar.add_theme_stylebox_override("fill", fill)
				_plant_bar_fills[pid] = fill

	if _core_alert_banner == null:
		_core_alert_banner = get_node_or_null("CoreAlertBanner") as PanelContainer
		if _core_alert_banner == null:
			_core_alert_banner = PanelContainer.new()
			_core_alert_banner.name = "CoreAlertBanner"
			_core_alert_banner.visible = false
			_core_alert_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_core_alert_banner.anchor_left = 0.5
			_core_alert_banner.anchor_right = 0.5
			_core_alert_banner.offset_left = -240.0
			_core_alert_banner.offset_top = 84.0
			_core_alert_banner.offset_right = 240.0
			_core_alert_banner.offset_bottom = 114.0
			add_child(_core_alert_banner)
			var lbl := Label.new()
			lbl.name = "CoreAlertLabel"
			lbl.text = CORE_ALERT_BANNER_TEXT
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_core_alert_banner.add_child(lbl)

	if _core_alert_banner != null:
		if _core_alert_label == null:
			_core_alert_label = _core_alert_banner.get_node_or_null("CoreAlertLabel") as Label
		if _core_alert_style == null:
			var style := StyleBoxFlat.new()
			style.bg_color = COLOR_ALERT_BG_DIM
			style.border_color = COLOR_RED
			style.border_width_left = 2
			style.border_width_top = 2
			style.border_width_right = 2
			style.border_width_bottom = 2
			style.corner_radius_top_left = 2
			style.corner_radius_top_right = 2
			style.corner_radius_bottom_right = 2
			style.corner_radius_bottom_left = 2
			_core_alert_banner.add_theme_stylebox_override("panel", style)
			_core_alert_style = style

	if _plant_bonus_banner == null:
		_plant_bonus_banner = get_node_or_null("PlantBonusBanner") as PanelContainer
		if _plant_bonus_banner == null:
			_plant_bonus_banner = PanelContainer.new()
			_plant_bonus_banner.name = "PlantBonusBanner"
			_plant_bonus_banner.visible = false
			_plant_bonus_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_plant_bonus_banner.anchor_left = 0.5
			_plant_bonus_banner.anchor_right = 0.5
			_plant_bonus_banner.offset_left = -220.0
			_plant_bonus_banner.offset_top = 88.0
			_plant_bonus_banner.offset_right = 220.0
			_plant_bonus_banner.offset_bottom = 118.0
			add_child(_plant_bonus_banner)
			var p_lbl := Label.new()
			p_lbl.name = "PlantBonusLabel"
			p_lbl.text = ""
			p_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			p_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			p_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			p_lbl.add_theme_font_size_override("font_size", 13)
			_plant_bonus_banner.add_child(p_lbl)

	if _plant_bonus_banner != null:
		if _plant_bonus_label == null:
			_plant_bonus_label = _plant_bonus_banner.get_node_or_null("PlantBonusLabel") as Label
		if _plant_bonus_style == null:
			var p_style := StyleBoxFlat.new()
			p_style.bg_color = COLOR_ALLY_BG
			p_style.border_color = COLOR_ALLY
			p_style.border_width_left = 2
			p_style.border_width_top = 1
			p_style.border_width_right = 2
			p_style.border_width_bottom = 2
			p_style.corner_radius_top_left = 2
			p_style.corner_radius_top_right = 2
			p_style.corner_radius_bottom_right = 2
			p_style.corner_radius_bottom_left = 2
			p_style.content_margin_left = 12
			p_style.content_margin_right = 12
			p_style.content_margin_top = 4
			p_style.content_margin_bottom = 4
			_plant_bonus_banner.add_theme_stylebox_override("panel", p_style)
			_plant_bonus_style = p_style

	if _pre_match_banner == null:
		_pre_match_banner = get_node_or_null("PreMatchBanner") as PanelContainer
		if _pre_match_banner == null:
			_pre_match_banner = PanelContainer.new()
			_pre_match_banner.name = "PreMatchBanner"
			_pre_match_banner.visible = false
			_pre_match_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_pre_match_banner.anchor_left = 0.5
			_pre_match_banner.anchor_right = 0.5
			_pre_match_banner.offset_left = -240.0
			_pre_match_banner.offset_top = 122.0
			_pre_match_banner.offset_right = 240.0
			_pre_match_banner.offset_bottom = 156.0
			add_child(_pre_match_banner)
			var pm_lbl := Label.new()
			pm_lbl.name = "PreMatchLabel"
			pm_lbl.text = ""
			pm_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			pm_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			pm_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			pm_lbl.add_theme_font_size_override("font_size", 15)
			pm_lbl.add_theme_color_override("font_color", COLOR_AMBER)
			_pre_match_banner.add_child(pm_lbl)

	if _pre_match_banner != null:
		if _pre_match_label == null:
			_pre_match_label = _pre_match_banner.get_node_or_null("PreMatchLabel") as Label
		if _pre_match_style == null:
			var pm_style := StyleBoxFlat.new()
			pm_style.bg_color = COLOR_AMBER_DIM
			pm_style.border_color = COLOR_AMBER
			pm_style.border_width_left = 2
			pm_style.border_width_top = 1
			pm_style.border_width_right = 2
			pm_style.border_width_bottom = 2
			pm_style.corner_radius_top_left = 2
			pm_style.corner_radius_top_right = 2
			pm_style.corner_radius_bottom_right = 2
			pm_style.corner_radius_bottom_left = 2
			pm_style.content_margin_left = 14
			pm_style.content_margin_right = 14
			pm_style.content_margin_top = 6
			pm_style.content_margin_bottom = 6
			_pre_match_banner.add_theme_stylebox_override("panel", pm_style)
			_pre_match_style = pm_style
