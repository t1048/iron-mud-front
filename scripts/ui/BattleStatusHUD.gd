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
const CORE_ALERT_SIREN_INTERVAL: float = 2.2
const CORE_ALERT_BANNER_TEXT := "WARNING: BASE CORE UNDER ATTACK!"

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
var _core_alert_banner: PanelContainer = null
var _core_alert_label: Label = null
var _core_alert_style: StyleBoxFlat = null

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
var _timer_text: String = "08:00"
var _flash_time: float = 0.0
var _core_alert_active: bool = false
var _core_alert_flash_time: float = 0.0
var _core_alert_siren_cooldown: float = 0.0
var _core_alert_siren_count: int = 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ensure_nodes()
	_init_default_plant_states()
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


func _process(delta: float) -> void:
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


func update_match_state(snapshot: Dictionary) -> void:
	_ensure_nodes()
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

	if _timer_label != null:
		_timer_label.text = _timer_text
		if time_remaining <= 15.0:
			_timer_label.add_theme_color_override("font_color", COLOR_RED)
		elif time_remaining <= 60.0:
			_timer_label.add_theme_color_override("font_color", COLOR_AMBER)
		else:
			_timer_label.add_theme_color_override("font_color", COLOR_NORMAL)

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

	var core_alert: bool = bool(snapshot.get("friendly_core_under_attack", false)) and not bool(snapshot.get("match_ended", false))
	set_core_alert(core_alert)


func set_core_alert(active: bool) -> void:
	_ensure_nodes()
	var was_active: bool = _core_alert_active
	_core_alert_active = active
	if _core_alert_banner != null:
		_core_alert_banner.visible = active
	if _core_alert_label != null:
		_core_alert_label.text = CORE_ALERT_BANNER_TEXT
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
