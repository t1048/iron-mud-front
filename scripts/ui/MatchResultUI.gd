class_name MatchResultUI
extends Control

signal rematch_requested()
signal return_to_title_requested()

const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_VICTORY := Color(0.42, 0.82, 0.62, 1.0)
const COLOR_DEFEAT := Color(0.92, 0.28, 0.20, 1.0)
const COLOR_DRAW := Color(0.95, 0.68, 0.18, 1.0)

var _outcome_label: Label = null
var _subtitle_label: Label = null
var _reason_label: Label = null
var _ally_core_value: Label = null
var _enemy_core_value: Label = null
var _ally_gauge_value: Label = null
var _enemy_gauge_value: Label = null
var _time_value: Label = null
var _rematch_button: Button = null
var _return_title_button: Button = null
var _confirm_overlay: Control = null
var _confirm_yes_button: Button = null
var _confirm_cancel_button: Button = null

var _winner_team: int = -1
var _outcome_text: String = "DRAW"
var _reason_text: String = ""


func _ready() -> void:
	_ensure_nodes()
	_connect_buttons()
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo:
			if handle_hotkey(key_event.keycode):
				var vp := get_viewport()
				if vp != null:
					vp.set_input_as_handled()


func handle_hotkey(keycode: Key) -> bool:
	if not visible:
		return false
	if is_confirm_overlay_visible():
		match keycode:
			KEY_ESCAPE:
				cancel_return_to_title_confirm()
				return true
			KEY_ENTER, KEY_KP_ENTER:
				confirm_return_to_title()
				return true
			_:
				return false
	match keycode:
		KEY_ENTER, KEY_KP_ENTER, KEY_R:
			request_rematch()
			return true
		_:
			return false


func show_result(winner_team: int, reason: String, summary: Dictionary) -> void:
	_ensure_nodes()
	_connect_buttons()

	_winner_team = winner_team
	var outcome_color: Color = COLOR_DRAW
	var subtitle: String = "引き分け // STALEMATE"

	if winner_team == 0:
		_outcome_text = "VICTORY"
		subtitle = "作戦成功 // MISSION ACCOMPLISHED"
		outcome_color = COLOR_VICTORY
	elif winner_team == 1:
		_outcome_text = "DEFEAT"
		subtitle = "作戦失敗 // MISSION FAILED"
		outcome_color = COLOR_DEFEAT
	else:
		_outcome_text = "DRAW"
		subtitle = "引き分け // STALEMATE"
		outcome_color = COLOR_DRAW

	_reason_text = _format_reason_jp(winner_team, reason)

	if _outcome_label != null:
		_outcome_label.text = _outcome_text
		_outcome_label.add_theme_color_override("font_color", outcome_color)
	if _subtitle_label != null:
		_subtitle_label.text = subtitle
	if _reason_label != null:
		_reason_label.text = "勝敗理由: %s" % _reason_text

	var friendly_core_hp: float = maxf(float(summary.get("friendly_core_hp", 0.0)), 0.0)
	var friendly_core_max: float = maxf(float(summary.get("friendly_core_max_hp", 2000.0)), 1.0)
	var enemy_core_hp: float = maxf(float(summary.get("enemy_core_hp", 0.0)), 0.0)
	var enemy_core_max: float = maxf(float(summary.get("enemy_core_max_hp", 2000.0)), 1.0)
	var friendly_gauge: float = maxf(float(summary.get("friendly_gauge", 0.0)), 0.0)
	var enemy_gauge: float = maxf(float(summary.get("enemy_gauge", 0.0)), 0.0)
	var max_gauge: float = maxf(float(summary.get("max_gauge", 1000.0)), 1.0)
	var time_remaining: float = maxf(float(summary.get("time_remaining", 0.0)), 0.0)

	if _ally_core_value != null:
		_ally_core_value.text = "%d / %d (%d%%)" % [
			int(round(friendly_core_hp)),
			int(round(friendly_core_max)),
			int(round(clampf(friendly_core_hp / friendly_core_max, 0.0, 1.0) * 100.0)),
		]
	if _enemy_core_value != null:
		_enemy_core_value.text = "%d / %d (%d%%)" % [
			int(round(enemy_core_hp)),
			int(round(enemy_core_max)),
			int(round(clampf(enemy_core_hp / enemy_core_max, 0.0, 1.0) * 100.0)),
		]
	if _ally_gauge_value != null:
		_ally_gauge_value.text = "%d / %d" % [int(round(friendly_gauge)), int(round(max_gauge))]
	if _enemy_gauge_value != null:
		_enemy_gauge_value.text = "%d / %d" % [int(round(enemy_gauge)), int(round(max_gauge))]
	if _time_value != null:
		var total_sec: int = int(floor(time_remaining + 0.0001))
		_time_value.text = "%02d:%02d" % [int(total_sec / 60), total_sec % 60]

	_set_confirm_overlay_visible(false)
	visible = true


func hide_result() -> void:
	_set_confirm_overlay_visible(false)
	visible = false


func is_result_visible() -> bool:
	return visible


func request_rematch() -> void:
	_set_confirm_overlay_visible(false)
	visible = false
	rematch_requested.emit()


func open_return_to_title_confirm() -> void:
	_ensure_nodes()
	_connect_buttons()
	_set_confirm_overlay_visible(true)


func cancel_return_to_title_confirm() -> void:
	_set_confirm_overlay_visible(false)


func confirm_return_to_title() -> void:
	_set_confirm_overlay_visible(false)
	visible = false
	return_to_title_requested.emit()


func is_confirm_overlay_visible() -> bool:
	return _confirm_overlay != null and _confirm_overlay.visible


func get_outcome_text() -> String:
	return _outcome_text


func get_reason_text() -> String:
	return _reason_text


func get_winner_team() -> int:
	return _winner_team


func _format_reason_jp(winner_team: int, reason: String) -> String:
	var key: String = reason.strip_edges().to_upper()
	match key:
		"CORE_DESTROYED":
			if winner_team == 0:
				return "敵コア破壊"
			if winner_team == 1:
				return "自軍コア破壊"
			return "コア破壊"
		"ENEMY_CORE_DESTROYED":
			return "敵コア破壊"
		"FRIENDLY_CORE_DESTROYED", "ALLY_CORE_DESTROYED":
			return "自軍コア破壊"
		"GAUGE_DEPLETED":
			if winner_team == 0:
				return "敵戦力ゲージ枯渇"
			if winner_team == 1:
				return "自軍戦力ゲージ枯渇"
			return "戦力ゲージ枯渇"
		"ENEMY_GAUGE_DEPLETED":
			return "敵戦力ゲージ枯渇"
		"FRIENDLY_GAUGE_DEPLETED", "ALLY_GAUGE_DEPLETED":
			return "自軍戦力ゲージ枯渇"
		"TIME_UP", "TIMEOUT":
			return "タイムアップ"
		_:
			var trimmed: String = reason.strip_edges()
			return trimmed if not trimmed.is_empty() else "作戦終了"


func _on_rematch_button_pressed() -> void:
	request_rematch()


func _on_return_title_button_pressed() -> void:
	open_return_to_title_confirm()


func _on_confirm_yes_button_pressed() -> void:
	confirm_return_to_title()


func _on_confirm_cancel_button_pressed() -> void:
	cancel_return_to_title_confirm()


func _set_confirm_overlay_visible(shown: bool) -> void:
	if _confirm_overlay != null:
		_confirm_overlay.visible = shown


func _connect_buttons() -> void:
	if _rematch_button != null and not _rematch_button.pressed.is_connected(_on_rematch_button_pressed):
		_rematch_button.pressed.connect(_on_rematch_button_pressed)
	if _return_title_button != null and not _return_title_button.pressed.is_connected(_on_return_title_button_pressed):
		_return_title_button.pressed.connect(_on_return_title_button_pressed)
	if _confirm_yes_button != null and not _confirm_yes_button.pressed.is_connected(_on_confirm_yes_button_pressed):
		_confirm_yes_button.pressed.connect(_on_confirm_yes_button_pressed)
	if _confirm_cancel_button != null and not _confirm_cancel_button.pressed.is_connected(_on_confirm_cancel_button_pressed):
		_confirm_cancel_button.pressed.connect(_on_confirm_cancel_button_pressed)


func _ensure_nodes() -> void:
	if _outcome_label == null:
		_outcome_label = get_node_or_null("CenterPanel/Margin/MainVBox/OutcomeLabel") as Label
	if _subtitle_label == null:
		_subtitle_label = get_node_or_null("CenterPanel/Margin/MainVBox/SubtitleLabel") as Label
	if _reason_label == null:
		_reason_label = get_node_or_null("CenterPanel/Margin/MainVBox/ReasonLabel") as Label
	if _ally_core_value == null:
		_ally_core_value = get_node_or_null("CenterPanel/Margin/MainVBox/StatsPanel/StatsMargin/StatsGrid/AllyCoreValue") as Label
	if _enemy_core_value == null:
		_enemy_core_value = get_node_or_null("CenterPanel/Margin/MainVBox/StatsPanel/StatsMargin/StatsGrid/EnemyCoreValue") as Label
	if _ally_gauge_value == null:
		_ally_gauge_value = get_node_or_null("CenterPanel/Margin/MainVBox/StatsPanel/StatsMargin/StatsGrid/AllyGaugeValue") as Label
	if _enemy_gauge_value == null:
		_enemy_gauge_value = get_node_or_null("CenterPanel/Margin/MainVBox/StatsPanel/StatsMargin/StatsGrid/EnemyGaugeValue") as Label
	if _time_value == null:
		_time_value = get_node_or_null("CenterPanel/Margin/MainVBox/StatsPanel/StatsMargin/StatsGrid/TimeValue") as Label
	if _rematch_button == null:
		_rematch_button = get_node_or_null("CenterPanel/Margin/MainVBox/RematchButton") as Button
	if _return_title_button == null:
		_return_title_button = get_node_or_null("CenterPanel/Margin/MainVBox/ReturnTitleButton") as Button
	if _confirm_overlay == null:
		_confirm_overlay = get_node_or_null("ConfirmOverlay") as Control
	if _confirm_yes_button == null:
		_confirm_yes_button = get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ButtonRow/ConfirmYesButton") as Button
	if _confirm_cancel_button == null:
		_confirm_cancel_button = get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ButtonRow/ConfirmCancelButton") as Button
