class_name RadioLogHUD
extends Control

const MAX_LOG_ENTRIES: int = 5

const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 1.0)
const COLOR_HEAVY := Color(0.42, 0.78, 0.88, 1.0)
const COLOR_SUPPORT := Color(0.42, 0.86, 0.62, 1.0)

var _log_labels: Array[Label] = []
var _entries: Array[Dictionary] = []
var _bound_radio_system: Node = null


func _ready() -> void:
	_ensure_nodes()
	_refresh_labels()


func add_log_entry(entry: Dictionary) -> void:
	_ensure_nodes()
	var callsign: String = str(entry.get("callsign", "")).strip_edges()
	var message: String = str(entry.get("message", "")).strip_edges()
	if message.is_empty():
		message = str(entry.get("label", "")).strip_edges()
	if callsign.is_empty() and message.is_empty():
		return

	var formatted: String = "[%s] %s" % [callsign, message] if not callsign.is_empty() else message
	var color: Color = _resolve_entry_color(entry)

	_entries.append({
		"text": formatted,
		"color": color,
	})
	while _entries.size() > MAX_LOG_ENTRIES:
		_entries.pop_front()

	_refresh_labels()


func clear_logs() -> void:
	_ensure_nodes()
	_entries.clear()
	_refresh_labels()


func get_log_count() -> int:
	return _entries.size()


func get_latest_text() -> String:
	if _entries.is_empty():
		return ""
	return str(_entries[_entries.size() - 1].get("text", ""))


func get_visible_texts() -> Array[String]:
	var result: Array[String] = []
	for item in _entries:
		result.append(str(item.get("text", "")))
	return result


func bind_radio_system(system: Node) -> void:
	_unbind_radio_system()
	_bound_radio_system = system
	if _bound_radio_system == null or not is_instance_valid(_bound_radio_system):
		_bound_radio_system = null
		return
	if _bound_radio_system.has_signal("radio_log_added"):
		_bound_radio_system.connect("radio_log_added", add_log_entry)


func _exit_tree() -> void:
	_unbind_radio_system()


func _unbind_radio_system() -> void:
	if _bound_radio_system == null or not is_instance_valid(_bound_radio_system):
		_bound_radio_system = null
		return
	if _bound_radio_system.has_signal("radio_log_added") and _bound_radio_system.is_connected("radio_log_added", add_log_entry):
		_bound_radio_system.disconnect("radio_log_added", add_log_entry)
	_bound_radio_system = null


func _resolve_entry_color(entry: Dictionary) -> Color:
	var is_ack: bool = bool(entry.get("is_ack", false))
	var role_id: String = str(entry.get("role_id", "")).strip_edges().to_lower()
	if not is_ack or role_id == "commander":
		return COLOR_AMBER
	if role_id == "support":
		return COLOR_SUPPORT
	if role_id == "heavy":
		return COLOR_HEAVY
	return COLOR_NORMAL


func _refresh_labels() -> void:
	for i in range(_log_labels.size()):
		var lbl: Label = _log_labels[i]
		if lbl == null:
			continue
		if i < _entries.size():
			var item: Dictionary = _entries[i]
			lbl.text = str(item.get("text", ""))
			lbl.add_theme_color_override("font_color", item.get("color", COLOR_NORMAL))
		else:
			lbl.text = ""
			lbl.add_theme_color_override("font_color", COLOR_MUTED)


func _ensure_nodes() -> void:
	if not _log_labels.is_empty():
		return
	for idx in range(MAX_LOG_ENTRIES):
		var lbl := get_node_or_null("Panel/VBox/LogList/LogLine%d" % (idx + 1)) as Label
		if lbl != null:
			_log_labels.append(lbl)
