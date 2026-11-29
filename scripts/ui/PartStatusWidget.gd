class_name PartStatusWidget
extends Control

const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_HEALTHY := Color(0.38, 0.76, 0.34, 0.95)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 0.95)
const COLOR_CRITICAL := Color(0.92, 0.36, 0.18, 0.95)
const COLOR_BROKEN := Color(0.92, 0.24, 0.18, 1.0)
const COLOR_SUPPLY_ACTIVE := Color(0.42, 0.86, 0.62, 1.0)

const PART_ORDER: Array[String] = ["torso", "legs", "arms"]

var _part_bars: Dictionary = {}
var _part_fill_styles: Dictionary = {}
var _part_value_labels: Dictionary = {}
var _part_name_labels: Dictionary = {}
var _part_states: Dictionary = {
	"torso": {"ratio": 1.0, "broken": false, "current_hp": 100.0, "max_hp": 100.0},
	"legs": {"ratio": 1.0, "broken": false, "current_hp": 100.0, "max_hp": 100.0},
	"arms": {"ratio": 1.0, "broken": false, "current_hp": 100.0, "max_hp": 100.0},
}

var _supply_label: Label = null
var _supply_active: bool = false
var _supply_text: String = ""


func _ready() -> void:
	_ensure_nodes()
	reset_all()


func update_part_status(part_name: String, current_hp: float, max_hp: float, is_broken: bool) -> void:
	_ensure_nodes()
	var key: String = part_name.to_lower().strip_edges()
	if not _part_states.has(key):
		return

	var safe_max: float = maxf(max_hp, 0.001)
	var safe_cur: float = clampf(current_hp, 0.0, safe_max)
	var ratio: float = clampf(safe_cur / safe_max, 0.0, 1.0)
	var broken_state: bool = is_broken or safe_cur <= 0.0

	_part_states[key] = {
		"ratio": ratio,
		"broken": broken_state,
		"current_hp": safe_cur,
		"max_hp": safe_max,
	}

	var bar: ProgressBar = _part_bars.get(key, null) as ProgressBar
	var fill_style: StyleBoxFlat = _part_fill_styles.get(key, null) as StyleBoxFlat
	var value_label: Label = _part_value_labels.get(key, null) as Label
	var title_label: Label = _part_name_labels.get(key, null) as Label

	var state_color: Color = _resolve_state_color(ratio, broken_state)

	if bar != null:
		bar.value = ratio

	if fill_style != null:
		fill_style.bg_color = state_color

	if value_label != null:
		if broken_state:
			value_label.text = "BROKEN"
			value_label.add_theme_color_override("font_color", COLOR_BROKEN)
		else:
			value_label.text = "%d%%" % int(round(ratio * 100.0))
			value_label.add_theme_color_override("font_color", state_color)

	if title_label != null:
		title_label.add_theme_color_override("font_color", COLOR_BROKEN if broken_state else COLOR_NORMAL)


func set_supply_status(text: String, active: bool) -> void:
	_ensure_nodes()
	_supply_active = active
	_supply_text = text.strip_edges()

	if _supply_label == null:
		return

	if _supply_active:
		_supply_label.visible = true
		_supply_label.text = _supply_text if not _supply_text.is_empty() else "補給・修理エリア稼働中"
		_supply_label.add_theme_color_override("font_color", COLOR_SUPPLY_ACTIVE)
	elif not _supply_text.is_empty():
		_supply_label.visible = true
		_supply_label.text = _supply_text
		_supply_label.add_theme_color_override("font_color", COLOR_MUTED)
	else:
		_supply_label.text = ""
		_supply_label.visible = false


func reset_all() -> void:
	for key in PART_ORDER:
		update_part_status(key, 100.0, 100.0, false)
	set_supply_status("", false)


func get_part_ratio(part_name: String) -> float:
	var key: String = part_name.to_lower().strip_edges()
	if not _part_states.has(key):
		return 0.0
	var state: Dictionary = _part_states[key]
	return float(state.get("ratio", 0.0))


func is_part_broken(part_name: String) -> bool:
	var key: String = part_name.to_lower().strip_edges()
	if not _part_states.has(key):
		return false
	var state: Dictionary = _part_states[key]
	return bool(state.get("broken", false))


func is_supply_active() -> bool:
	return _supply_active


func get_supply_text() -> String:
	return _supply_text


func _resolve_state_color(ratio: float, is_broken: bool) -> Color:
	if is_broken or ratio <= 0.0:
		return COLOR_BROKEN
	if ratio <= 0.25:
		return COLOR_CRITICAL
	if ratio <= 0.60:
		return COLOR_AMBER
	return COLOR_HEALTHY


func _ensure_nodes() -> void:
	if _part_bars.is_empty():
		_bind_part_row("torso", "Panel/VBox/TorsoRow")
		_bind_part_row("legs", "Panel/VBox/LegsRow")
		_bind_part_row("arms", "Panel/VBox/ArmsRow")
	if _supply_label == null:
		_supply_label = get_node_or_null("Panel/VBox/SupplyStatusLabel") as Label


func _bind_part_row(part_key: String, row_path: String) -> void:
	var title_label: Label = get_node_or_null(row_path + "/Header/PartNameLabel") as Label
	var value_label: Label = get_node_or_null(row_path + "/Header/PartValueLabel") as Label
	var bar: ProgressBar = get_node_or_null(row_path + "/HPBar") as ProgressBar

	if title_label != null:
		_part_name_labels[part_key] = title_label
	if value_label != null:
		_part_value_labels[part_key] = value_label
	if bar != null:
		_part_bars[part_key] = bar
		var fill_style := StyleBoxFlat.new()
		fill_style.bg_color = COLOR_HEALTHY
		bar.add_theme_stylebox_override("fill", fill_style)
		_part_fill_styles[part_key] = fill_style
