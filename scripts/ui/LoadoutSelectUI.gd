class_name LoadoutSelectUI
extends Control

signal deploy_requested(role_id: String, weapon_id: String)
signal loadout_deployed(role_id: String, weapon_id: String, q_gadget_id: String, x_gadget_id: String)
signal assembly_changed(part_paths: Dictionary)
signal menu_closed()

const PART_SLOTS: Array[String] = ["torso", "head", "arm", "leg", "weapon"]
const PART_SLOT_TITLES: Dictionary = {
	"torso": "胴体",
	"head": "頭部",
	"arm": "腕部",
	"leg": "脚部",
	"weapon": "武装",
}
const BIPED_PILE_BUNKER_ROLES: Array[String] = ["assault", "recon", "support", "striker", "vanguard"]

const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 1.0)
const COLOR_DARK_TEXT := Color(0.08, 0.09, 0.07, 1.0)

var _presets: Array[Dictionary] = []
var _selected_role_id: String = "assault"
var _selected_weapon_id: String = "heavy_mg"
var _selected_gadget_id: String = GadgetLoadoutComponent.GADGET_ROLLER_BOOST
var _selected_x_gadget_id: String = GadgetLoadoutComponent.GADGET_FLARE
var _explicit_x_gadget: bool = false
var _spawn_points: Array[Dictionary] = []
var _selected_spawn_id: String = "BASE"
var _respawn_countdown: float = 0.0
var _pre_match_countdown: float = 0.0
var _in_place_mode: bool = false
var _deploy_button_default_text: String = "AT出撃 // DEPLOY AT [ENTER]"
var _in_place_button_text: String = "その場換装 // APPLY LOADOUT [ENTER]"

var _role_buttons_container: HBoxContainer = null
var _weapon_buttons_container: VBoxContainer = null
var _gadget_buttons_container: Container = null
var _gadget_stats_label: Label = null
var _x_gadget_buttons_container: Container = null
var _x_gadget_stats_label: Label = null
var _spawn_row: Control = null
var _spawn_buttons_container: HBoxContainer = null
var _role_title_label: Label = null
var _role_chassis_label: Label = null
var _role_summary_label: Label = null
var _role_stats_label: Label = null
var _role_equipment_label: Label = null
var _weapon_stats_label: Label = null
var _selection_summary_label: Label = null
var _pre_match_label: Label = null
var _deploy_button: Button = null
var _cancel_button: Button = null

var _role_buttons: Dictionary = {}
var _weapon_buttons: Dictionary = {}
var _gadget_buttons: Dictionary = {}
var _x_gadget_buttons: Dictionary = {}
var _spawn_buttons: Dictionary = {}

var _part_slot_list: VBoxContainer = null
var _assembly_stats_label: Label = null
var _selected_part_paths: Dictionary = {}
var _part_catalog_cache: Dictionary = {}
var _part_row_widgets: Dictionary = {}
var _logo_texture_cache: Dictionary = {}

var _style_card_normal: StyleBoxFlat = null
var _style_card_hover: StyleBoxFlat = null
var _style_card_selected: StyleBoxFlat = null
var _style_weapon_normal: StyleBoxFlat = null
var _style_weapon_hover: StyleBoxFlat = null
var _style_weapon_selected: StyleBoxFlat = null
var _style_deploy_disabled: StyleBoxFlat = null


func _ready() -> void:
	_ensure_styles()
	_ensure_nodes()
	_connect_static_buttons()
	if _presets.is_empty():
		_presets = _build_default_presets()
	_load_part_catalog()
	_rebuild_role_buttons()
	_rebuild_gadget_buttons()
	_rebuild_x_gadget_buttons()
	_rebuild_part_slot_rows()
	select_role(_selected_role_id)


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
	match keycode:
		KEY_1, KEY_KP_1:
			return _select_role_by_index(0)
		KEY_2, KEY_KP_2:
			return _select_role_by_index(1)
		KEY_3, KEY_KP_3:
			return _select_role_by_index(2)
		KEY_4, KEY_KP_4:
			return _select_role_by_index(3)
		KEY_5, KEY_KP_5:
			return _select_role_by_index(4)
		KEY_6, KEY_KP_6:
			return _select_role_by_index(5)
		KEY_ENTER, KEY_KP_ENTER:
			request_deploy()
			return true
		KEY_ESCAPE:
			close_menu()
			return true
		_:
			return false


func open_menu(current_role: String = "assault", in_place_mode: bool = false) -> void:
	_ensure_styles()
	_ensure_nodes()
	if _presets.is_empty():
		_presets = _build_default_presets()
		_rebuild_role_buttons()
	_in_place_mode = in_place_mode
	visible = true
	_explicit_x_gadget = false
	var target_role: String = current_role.to_lower().strip_edges()
	if _find_preset(target_role).is_empty() and not _presets.is_empty():
		target_role = str(_presets[0].get("role_id", "assault"))
	if _spawn_row != null:
		_spawn_row.visible = (not _in_place_mode) and (not _spawn_points.is_empty())
	select_role(target_role)
	_update_deploy_button_state()
	_update_pre_match_label()


func set_in_place_mode(enabled: bool) -> void:
	_ensure_styles()
	_ensure_nodes()
	_in_place_mode = enabled
	if _spawn_row != null:
		_spawn_row.visible = (not _in_place_mode) and (not _spawn_points.is_empty())
	_update_deploy_button_state()
	var preset: Dictionary = _find_preset(_selected_role_id)
	var chosen_weapon: Dictionary = _find_weapon_entry_for_summary(preset, _selected_weapon_id, get_selected_part_data("weapon"))
	_update_selection_summary(preset, chosen_weapon)


func is_in_place_mode() -> bool:
	return _in_place_mode


func set_respawn_countdown(remaining_sec: float) -> void:
	_respawn_countdown = maxf(0.0, remaining_sec)
	_update_deploy_button_state()


func get_respawn_countdown() -> float:
	return _respawn_countdown


func set_pre_match_countdown(remaining_sec: float) -> void:
	_pre_match_countdown = maxf(0.0, remaining_sec)
	_update_pre_match_label()


func get_pre_match_countdown() -> float:
	return _pre_match_countdown


func is_deploy_blocked_by_countdown() -> bool:
	return (not _in_place_mode) and _respawn_countdown > 0.0


func close_menu() -> void:
	if not visible:
		return
	visible = false
	menu_closed.emit()


func is_menu_open() -> bool:
	return visible


func set_presets(presets: Array) -> void:
	_ensure_styles()
	_ensure_nodes()
	var parsed: Array[Dictionary] = []
	for item in presets:
		var entry: Dictionary = _normalize_preset(item)
		if not entry.is_empty():
			parsed.append(entry)

	if parsed.is_empty():
		_presets = _build_default_presets()
	else:
		_presets = parsed

	_rebuild_role_buttons()

	if _find_preset(_selected_role_id).is_empty() and not _presets.is_empty():
		_selected_role_id = str(_presets[0].get("role_id", "assault"))
	select_role(_selected_role_id)


func select_role(role_id: String) -> void:
	_ensure_styles()
	_ensure_nodes()
	if _presets.is_empty():
		_presets = _build_default_presets()
		_rebuild_role_buttons()

	var target_id: String = role_id.to_lower().strip_edges()
	var preset: Dictionary = _find_preset(target_id)
	if preset.is_empty():
		if _presets.is_empty():
			return
		preset = _presets[0]
		target_id = str(preset.get("role_id", "assault"))

	_selected_role_id = target_id
	_update_role_button_visuals()
	_update_role_details(preset)
	_rebuild_weapon_buttons(preset)

	var default_weapon_id: String = str(preset.get("default_weapon_id", ""))
	var weapons: Array = preset.get("weapons", [])
	if default_weapon_id.is_empty() and not weapons.is_empty():
		var first_weapon: Dictionary = weapons[0]
		default_weapon_id = str(first_weapon.get("weapon_id", ""))
	_apply_role_default_parts(target_id, default_weapon_id)
	select_gadget(GadgetLoadoutComponent.get_default_q_gadget_for_role(target_id))
	if not _explicit_x_gadget:
		_select_x_gadget_internal(GadgetLoadoutComponent.get_default_x_gadget_for_role(target_id), false)
	select_weapon(default_weapon_id)


func select_weapon(weapon_id: String) -> void:
	_ensure_styles()
	_ensure_nodes()
	var preset: Dictionary = _find_preset(_selected_role_id)
	var weapons: Array = preset.get("weapons", [])
	var chosen: Dictionary = {}
	var target_id: String = weapon_id.strip_edges()

	for w in weapons:
		var wd: Dictionary = w
		if str(wd.get("weapon_id", "")) == target_id:
			chosen = wd
			break

	if chosen.is_empty() and not weapons.is_empty():
		chosen = weapons[0]
		target_id = str(chosen.get("weapon_id", ""))

	_selected_weapon_id = target_id
	_update_weapon_button_visuals()

	if _weapon_stats_label != null:
		var summary_text: String = str(chosen.get("summary", ""))
		_weapon_stats_label.text = summary_text if not summary_text.is_empty() else "AT実弾主武装"

	_sync_weapon_part_from_weapon_id(_selected_weapon_id)
	_update_selection_summary(preset, chosen)


func request_deploy() -> void:
	if not _in_place_mode and _respawn_countdown > 0.0:
		return
	if _selected_role_id.is_empty() and not _presets.is_empty():
		_selected_role_id = str(_presets[0].get("role_id", "assault"))
	visible = false
	deploy_requested.emit(_selected_role_id, _selected_weapon_id)
	loadout_deployed.emit(_selected_role_id, _selected_weapon_id, _selected_gadget_id, _selected_x_gadget_id)


func select_gadget(gadget_id: String) -> void:
	_ensure_styles()
	_ensure_nodes()
	if _gadget_buttons.is_empty():
		_rebuild_gadget_buttons()
	var target_id: String = gadget_id.to_lower().strip_edges()
	if not GadgetLoadoutComponent.is_valid_q_gadget(target_id):
		target_id = GadgetLoadoutComponent.get_default_q_gadget_for_role(_selected_role_id)
	_selected_gadget_id = target_id
	_update_gadget_button_visuals()

	var summary_text: String = ""
	for entry in GadgetLoadoutComponent.Q_GADGET_CATALOG:
		if str(entry.get("id", "")) == _selected_gadget_id:
			summary_text = str(entry.get("summary", ""))
			break
	if _gadget_stats_label != null:
		_gadget_stats_label.text = summary_text if not summary_text.is_empty() else "Qキー選択ガジェット"

	var preset: Dictionary = _find_preset(_selected_role_id)
	var chosen_weapon: Dictionary = {}
	for w in preset.get("weapons", []):
		if str((w as Dictionary).get("weapon_id", "")) == _selected_weapon_id:
			chosen_weapon = w as Dictionary
			break
	_update_selection_summary(preset, chosen_weapon)


func get_selected_gadget_id() -> String:
	return _selected_gadget_id


func get_selected_q_gadget_id() -> String:
	return _selected_gadget_id


func select_x_gadget(gadget_id: String) -> void:
	_select_x_gadget_internal(gadget_id, true)


func _select_x_gadget_internal(gadget_id: String, mark_explicit: bool) -> void:
	_ensure_styles()
	_ensure_nodes()
	if _x_gadget_buttons.is_empty():
		_rebuild_x_gadget_buttons()
	var target_id: String = gadget_id.to_lower().strip_edges()
	if not GadgetLoadoutComponent.ALL_X_GADGETS.has(target_id):
		target_id = GadgetLoadoutComponent.get_default_x_gadget_for_role(_selected_role_id)
	_selected_x_gadget_id = target_id
	if mark_explicit:
		_explicit_x_gadget = true
	_update_x_gadget_button_visuals()

	var summary_text: String = ""
	for entry in GadgetLoadoutComponent.X_GADGET_CATALOG:
		if str(entry.get("id", "")) == _selected_x_gadget_id:
			summary_text = str(entry.get("summary", ""))
			break
	if _x_gadget_stats_label != null:
		_x_gadget_stats_label.text = summary_text if not summary_text.is_empty() else "Xキー選択サポート装備"

	var preset: Dictionary = _find_preset(_selected_role_id)
	var chosen_weapon: Dictionary = {}
	for w in preset.get("weapons", []):
		if str((w as Dictionary).get("weapon_id", "")) == _selected_weapon_id:
			chosen_weapon = w as Dictionary
			break
	_update_selection_summary(preset, chosen_weapon)


func get_selected_x_gadget_id() -> String:
	return _selected_x_gadget_id


func get_selected_role_id() -> String:
	return _selected_role_id


func get_selected_weapon_id() -> String:
	return _selected_weapon_id


func get_presets_count() -> int:
	return _presets.size()


func select_part(slot_name: String, part_path: String) -> void:
	_ensure_styles()
	_ensure_nodes()
	_load_part_catalog()
	var key: String = slot_name.to_lower().strip_edges()
	if not PART_SLOTS.has(key):
		return
	var paths: Array = _part_catalog_cache.get(key, [])
	if paths.is_empty():
		return
	var chosen_path: String = part_path
	if not paths.has(chosen_path):
		chosen_path = str(paths[0])
	_selected_part_paths[key] = chosen_path
	_update_part_slot_visuals()
	if key == "weapon":
		var part_data: ATPartData = get_selected_part_data("weapon")
		if part_data != null and not part_data.weapon_id.is_empty():
			_selected_weapon_id = part_data.weapon_id
			_update_weapon_button_visuals()
			var preset: Dictionary = _find_preset(_selected_role_id)
			var chosen_weapon: Dictionary = _find_weapon_entry_for_summary(preset, _selected_weapon_id, part_data)
			if _weapon_stats_label != null:
				var summary_text: String = str(chosen_weapon.get("summary", ""))
				_weapon_stats_label.text = summary_text if not summary_text.is_empty() else "AT実弾主武装"
			_update_selection_summary(preset, chosen_weapon)
	assembly_changed.emit(_selected_part_paths.duplicate())


func apply_part_paths(part_paths: Dictionary) -> void:
	_ensure_styles()
	_ensure_nodes()
	_load_part_catalog()
	if part_paths.is_empty():
		return
	var weapon_updated: bool = false
	for slot_name: String in PART_SLOTS:
		if not part_paths.has(slot_name):
			continue
		var candidate: String = str(part_paths[slot_name]).strip_edges()
		var paths: Array = _part_catalog_cache.get(slot_name, [])
		if not candidate.is_empty() and paths.has(candidate):
			_selected_part_paths[slot_name] = candidate
			if slot_name == "weapon":
				weapon_updated = true
	_update_part_slot_visuals()
	if weapon_updated:
		var part_data: ATPartData = get_selected_part_data("weapon")
		if part_data != null and not part_data.weapon_id.is_empty():
			_selected_weapon_id = part_data.weapon_id
			_update_weapon_button_visuals()
			var preset: Dictionary = _find_preset(_selected_role_id)
			var chosen_weapon: Dictionary = _find_weapon_entry_for_summary(preset, _selected_weapon_id, part_data)
			if _weapon_stats_label != null:
				var summary_text: String = str(chosen_weapon.get("summary", ""))
				_weapon_stats_label.text = summary_text if not summary_text.is_empty() else "AT実弾主武装"
			_update_selection_summary(preset, chosen_weapon)


func _find_weapon_entry_for_summary(preset: Dictionary, weapon_id: String, part_data: ATPartData = null) -> Dictionary:
	for w in preset.get("weapons", []):
		if w is Dictionary and str((w as Dictionary).get("weapon_id", "")) == weapon_id:
			return w as Dictionary
	var weapon_res_path: String = "res://data/weapons/%s.tres" % weapon_id
	if ResourceLoader.exists(weapon_res_path):
		return _resolve_weapon_entry(weapon_res_path)
	return {
		"weapon_id": weapon_id,
		"display_name": part_data.display_name if part_data != null else weapon_id,
		"summary": part_data.description if part_data != null else "",
	}


func cycle_part(slot_name: String, step: int = 1) -> void:
	_load_part_catalog()
	var key: String = slot_name.to_lower().strip_edges()
	var paths: Array = _part_catalog_cache.get(key, [])
	if paths.is_empty():
		return
	var current: String = str(_selected_part_paths.get(key, paths[0]))
	var idx: int = paths.find(current)
	if idx < 0:
		idx = 0
	var next_idx: int = posmod(idx + step, paths.size())
	select_part(key, str(paths[next_idx]))


func get_selected_part_paths() -> Dictionary:
	return _selected_part_paths.duplicate()


func get_selected_part_data(slot_name: String) -> ATPartData:
	var key: String = slot_name.to_lower().strip_edges()
	var path: String = str(_selected_part_paths.get(key, ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return ResourceLoader.load(path) as ATPartData


func set_spawn_points(points: Array) -> void:
	_ensure_styles()
	_ensure_nodes()
	_spawn_points.clear()
	for item in points:
		if item is Dictionary:
			var d: Dictionary = item
			var sid: String = str(d.get("id", "")).strip_edges()
			if sid.is_empty():
				continue
			var label_text: String = str(d.get("label", sid)).strip_edges()
			_spawn_points.append({
				"id": sid,
				"label": label_text if not label_text.is_empty() else sid,
				"is_base": bool(d.get("is_base", sid == "BASE")),
				"is_safe": bool(d.get("is_safe", true)),
				"is_contested": bool(d.get("is_contested", false)),
				"transform": d.get("transform", Transform3D.IDENTITY),
				"position": d.get("position", Vector3.ZERO),
			})

	if _spawn_points.is_empty():
		_selected_spawn_id = "BASE"
		if _spawn_row != null:
			_spawn_row.visible = false
		_rebuild_spawn_buttons()
		return

	var selected_valid_and_safe: bool = false
	for sp in _spawn_points:
		if str(sp.get("id", "")) == _selected_spawn_id and bool(sp.get("is_safe", true)):
			selected_valid_and_safe = true
			break
	if not selected_valid_and_safe:
		var fallback_id: String = ""
		for sp in _spawn_points:
			if not bool(sp.get("is_base", false)) and bool(sp.get("is_safe", true)):
				fallback_id = str(sp.get("id", ""))
				break
		if fallback_id.is_empty():
			for sp in _spawn_points:
				if bool(sp.get("is_safe", true)):
					fallback_id = str(sp.get("id", ""))
					break
		if fallback_id.is_empty():
			fallback_id = str(_spawn_points[0].get("id", "BASE"))
		_selected_spawn_id = fallback_id

	if _spawn_row != null:
		_spawn_row.visible = not _in_place_mode
	_rebuild_spawn_buttons()
	_update_spawn_button_visuals()


func select_spawn_point(spawn_id: String) -> void:
	_ensure_styles()
	_ensure_nodes()
	var target_id: String = spawn_id.strip_edges()
	if _spawn_points.is_empty():
		_selected_spawn_id = target_id if not target_id.is_empty() else "BASE"
		return
	for sp in _spawn_points:
		if str(sp.get("id", "")) == target_id:
			if not bool(sp.get("is_safe", true)):
				return
			_selected_spawn_id = target_id
			_update_spawn_button_visuals()
			return


func get_selected_spawn_id() -> String:
	return _selected_spawn_id


func get_selected_spawn_point() -> Dictionary:
	for sp in _spawn_points:
		if str(sp.get("id", "")) == _selected_spawn_id:
			return sp
	if not _spawn_points.is_empty():
		return _spawn_points[0]
	return {}


func get_spawn_points_count() -> int:
	return _spawn_points.size()


func _select_role_by_index(index: int) -> bool:
	if index < 0 or index >= _presets.size():
		return false
	var role_id: String = str(_presets[index].get("role_id", ""))
	if role_id.is_empty():
		return false
	select_role(role_id)
	return true


func _find_preset(role_id: String) -> Dictionary:
	for preset in _presets:
		if str(preset.get("role_id", "")).to_lower() == role_id.to_lower():
			return preset
	return {}


func _rebuild_role_buttons() -> void:
	if _role_buttons_container == null:
		return
	for child in _role_buttons_container.get_children():
		child.queue_free()
	_role_buttons.clear()

	for i in range(_presets.size()):
		var preset: Dictionary = _presets[i]
		var role_id: String = str(preset.get("role_id", "role_%d" % i))
		var display_name: String = str(preset.get("display_name", role_id.to_upper()))
		var chassis_label: String = str(preset.get("chassis_label", ""))
		var short_role: String = str(preset.get("short_role", ""))

		var btn := Button.new()
		btn.name = "RoleButton_%s" % role_id
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 74)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.clip_text = true
		btn.add_theme_font_size_override("font_size", 11 if _presets.size() >= 5 else 13)
		btn.add_theme_color_override("font_color", COLOR_NORMAL)
		btn.add_theme_color_override("font_hover_color", COLOR_AMBER)
		btn.add_theme_color_override("font_pressed_color", COLOR_AMBER)

		var lines: PackedStringArray = PackedStringArray()
		lines.append("[%d] %s" % [i + 1, display_name])
		if not chassis_label.is_empty():
			lines.append(chassis_label)
		if not short_role.is_empty():
			lines.append(short_role)
		btn.text = "\n".join(lines)

		btn.pressed.connect(_on_role_button_pressed.bind(role_id))
		_role_buttons_container.add_child(btn)
		_role_buttons[role_id] = btn


func _rebuild_weapon_buttons(preset: Dictionary) -> void:
	if _weapon_buttons_container == null:
		return
	for child in _weapon_buttons_container.get_children():
		child.queue_free()
	_weapon_buttons.clear()

	var weapons: Array = preset.get("weapons", [])
	var btn_height: float = 30.0 if weapons.size() >= 3 else 34.0
	for w in weapons:
		var wd: Dictionary = w
		var weapon_id: String = str(wd.get("weapon_id", ""))
		var display_name: String = str(wd.get("display_name", weapon_id))
		var btn := Button.new()
		btn.name = "WeaponButton_%s" % weapon_id
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, btn_height)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.add_theme_font_size_override("font_size", 13)
		btn.add_theme_color_override("font_color", COLOR_NORMAL)
		btn.add_theme_color_override("font_hover_color", COLOR_AMBER)
		btn.add_theme_color_override("font_pressed_color", COLOR_AMBER)
		btn.text = "  %s" % display_name

		btn.pressed.connect(_on_weapon_button_pressed.bind(weapon_id))
		_weapon_buttons_container.add_child(btn)
		_weapon_buttons[weapon_id] = btn


func _rebuild_gadget_buttons() -> void:
	if _gadget_buttons_container == null:
		return
	for child in _gadget_buttons_container.get_children():
		child.queue_free()
	_gadget_buttons.clear()

	for entry in GadgetLoadoutComponent.Q_GADGET_CATALOG:
		var gid: String = str(entry.get("id", ""))
		var gname: String = str(entry.get("name", gid))
		var btn := Button.new()
		btn.name = "GadgetButton_%s" % gid
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 36)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.add_theme_font_size_override("font_size", 12)
		btn.add_theme_color_override("font_color", COLOR_NORMAL)
		btn.add_theme_color_override("font_hover_color", COLOR_AMBER)
		btn.add_theme_color_override("font_pressed_color", COLOR_AMBER)
		btn.text = " [Q] %s" % gname
		btn.pressed.connect(select_gadget.bind(gid))
		_gadget_buttons_container.add_child(btn)
		_gadget_buttons[gid] = btn


func _rebuild_x_gadget_buttons() -> void:
	if _x_gadget_buttons_container == null:
		return
	for child in _x_gadget_buttons_container.get_children():
		child.queue_free()
	_x_gadget_buttons.clear()

	for entry in GadgetLoadoutComponent.X_GADGET_CATALOG:
		var xid: String = str(entry.get("id", ""))
		var xname: String = str(entry.get("name", xid))
		var btn := Button.new()
		btn.name = "XGadgetButton_%s" % xid
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 36)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.add_theme_font_size_override("font_size", 12)
		btn.add_theme_color_override("font_color", COLOR_NORMAL)
		btn.add_theme_color_override("font_hover_color", COLOR_AMBER)
		btn.add_theme_color_override("font_pressed_color", COLOR_AMBER)
		btn.text = " [X] %s" % xname
		btn.pressed.connect(select_x_gadget.bind(xid))
		_x_gadget_buttons_container.add_child(btn)
		_x_gadget_buttons[xid] = btn


func _update_x_gadget_button_visuals() -> void:
	for xid_var in _x_gadget_buttons.keys():
		var xid: String = str(xid_var)
		var btn: Button = _x_gadget_buttons[xid] as Button
		if btn == null or not is_instance_valid(btn):
			continue
		var selected: bool = (xid == _selected_x_gadget_id)
		btn.button_pressed = selected
		btn.add_theme_stylebox_override("normal", _style_weapon_selected if selected else _style_weapon_normal)
		btn.add_theme_stylebox_override("hover", _style_weapon_selected if selected else _style_weapon_hover)
		btn.add_theme_stylebox_override("pressed", _style_weapon_selected)
		btn.add_theme_color_override("font_color", COLOR_AMBER if selected else COLOR_NORMAL)


func _update_gadget_button_visuals() -> void:
	for gid_var in _gadget_buttons.keys():
		var gid: String = str(gid_var)
		var btn: Button = _gadget_buttons[gid] as Button
		if btn == null or not is_instance_valid(btn):
			continue
		var selected: bool = (gid == _selected_gadget_id)
		btn.button_pressed = selected
		btn.add_theme_stylebox_override("normal", _style_weapon_selected if selected else _style_weapon_normal)
		btn.add_theme_stylebox_override("hover", _style_weapon_selected if selected else _style_weapon_hover)
		btn.add_theme_stylebox_override("pressed", _style_weapon_selected)
		btn.add_theme_color_override("font_color", COLOR_AMBER if selected else COLOR_NORMAL)


func _update_role_button_visuals() -> void:
	for role_id_var in _role_buttons.keys():
		var role_id: String = str(role_id_var)
		var btn: Button = _role_buttons[role_id] as Button
		if btn == null or not is_instance_valid(btn):
			continue
		var selected: bool = (role_id == _selected_role_id)
		btn.button_pressed = selected
		btn.add_theme_stylebox_override("normal", _style_card_selected if selected else _style_card_normal)
		btn.add_theme_stylebox_override("hover", _style_card_selected if selected else _style_card_hover)
		btn.add_theme_stylebox_override("pressed", _style_card_selected)
		btn.add_theme_color_override("font_color", COLOR_AMBER if selected else COLOR_NORMAL)


func _update_weapon_button_visuals() -> void:
	for weapon_id_var in _weapon_buttons.keys():
		var weapon_id: String = str(weapon_id_var)
		var btn: Button = _weapon_buttons[weapon_id] as Button
		if btn == null or not is_instance_valid(btn):
			continue
		var selected: bool = (weapon_id == _selected_weapon_id)
		btn.button_pressed = selected
		btn.add_theme_stylebox_override("normal", _style_weapon_selected if selected else _style_weapon_normal)
		btn.add_theme_stylebox_override("hover", _style_weapon_selected if selected else _style_weapon_hover)
		btn.add_theme_stylebox_override("pressed", _style_weapon_selected)
		btn.add_theme_color_override("font_color", COLOR_AMBER if selected else COLOR_NORMAL)


func _update_role_details(preset: Dictionary) -> void:
	if _role_title_label != null:
		_role_title_label.text = str(preset.get("display_name", "UNKNOWN"))
	if _role_chassis_label != null:
		_role_chassis_label.text = "脚部形式: %s" % str(preset.get("chassis_label", "-"))
	if _role_summary_label != null:
		_role_summary_label.text = str(preset.get("summary", ""))
	if _role_stats_label != null:
		_role_stats_label.text = str(preset.get("stats_text", ""))
	if _role_equipment_label != null:
		var equip: Array = preset.get("support_equipment", [])
		if equip.is_empty():
			_role_equipment_label.text = "固有装備: なし（標準実弾戦仕様）"
		else:
			var parts: PackedStringArray = PackedStringArray()
			for e in equip:
				parts.append(str(e))
			_role_equipment_label.text = "固有装備: %s" % " / ".join(parts)


func _update_selection_summary(preset: Dictionary, weapon: Dictionary) -> void:
	if _selection_summary_label == null:
		return
	var role_name: String = str(preset.get("display_name", _selected_role_id))
	var weapon_name: String = str(weapon.get("display_name", _selected_weapon_id))
	var gadget_name: String = _selected_gadget_id
	for entry in GadgetLoadoutComponent.Q_GADGET_CATALOG:
		if str(entry.get("id", "")) == _selected_gadget_id:
			gadget_name = str(entry.get("name", _selected_gadget_id))
			break
	var x_gadget_name: String = _selected_x_gadget_id
	for entry in GadgetLoadoutComponent.X_GADGET_CATALOG:
		if str(entry.get("id", "")) == _selected_x_gadget_id:
			x_gadget_name = str(entry.get("name", _selected_x_gadget_id))
			break
	var prefix: String = "ATその場換装" if _in_place_mode else "AT出撃構成"
	_selection_summary_label.text = "%s: %s  //  %s  //  [Q] %s  //  [X] %s" % [prefix, role_name, weapon_name, gadget_name, x_gadget_name]


func _on_role_button_pressed(role_id: String) -> void:
	select_role(role_id)


func _on_weapon_button_pressed(weapon_id: String) -> void:
	select_weapon(weapon_id)


func _on_spawn_button_pressed(spawn_id: String) -> void:
	select_spawn_point(spawn_id)


func _rebuild_spawn_buttons() -> void:
	if _spawn_buttons_container == null:
		return
	for child in _spawn_buttons_container.get_children():
		child.queue_free()
	_spawn_buttons.clear()

	for sp in _spawn_points:
		var sid: String = str(sp.get("id", "BASE"))
		var slabel: String = str(sp.get("label", sid))
		var is_safe: bool = bool(sp.get("is_safe", true))
		var btn := Button.new()
		btn.name = "SpawnButton_%s" % sid
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(96, 30)
		btn.add_theme_font_size_override("font_size", 12)
		btn.add_theme_color_override("font_color", COLOR_NORMAL)
		btn.add_theme_color_override("font_hover_color", COLOR_AMBER)
		btn.add_theme_color_override("font_pressed_color", COLOR_AMBER)
		btn.add_theme_color_override("font_disabled_color", COLOR_MUTED)
		if _style_deploy_disabled != null:
			btn.add_theme_stylebox_override("disabled", _style_deploy_disabled)
		btn.disabled = not is_safe
		btn.text = slabel if is_safe else "%s [DANGER]" % slabel
		btn.pressed.connect(_on_spawn_button_pressed.bind(sid))
		_spawn_buttons_container.add_child(btn)
		_spawn_buttons[sid] = btn


func _update_spawn_button_visuals() -> void:
	var safe_map: Dictionary = {}
	for sp in _spawn_points:
		safe_map[str(sp.get("id", ""))] = bool(sp.get("is_safe", true))
	for sid_var in _spawn_buttons.keys():
		var sid: String = str(sid_var)
		var btn: Button = _spawn_buttons[sid] as Button
		if btn == null or not is_instance_valid(btn):
			continue
		var is_safe: bool = bool(safe_map.get(sid, true))
		var selected: bool = is_safe and (sid == _selected_spawn_id)
		btn.disabled = not is_safe
		btn.button_pressed = selected
		btn.add_theme_stylebox_override("normal", _style_weapon_selected if selected else _style_weapon_normal)
		btn.add_theme_stylebox_override("hover", _style_weapon_selected if selected else _style_weapon_hover)
		btn.add_theme_stylebox_override("pressed", _style_weapon_selected)
		btn.add_theme_color_override("font_color", COLOR_AMBER if selected else COLOR_NORMAL)


func _on_deploy_button_pressed() -> void:
	request_deploy()


func _on_cancel_button_pressed() -> void:
	close_menu()


func _connect_static_buttons() -> void:
	if _deploy_button != null and not _deploy_button.pressed.is_connected(_on_deploy_button_pressed):
		_deploy_button.pressed.connect(_on_deploy_button_pressed)
	if _cancel_button != null and not _cancel_button.pressed.is_connected(_on_cancel_button_pressed):
		_cancel_button.pressed.connect(_on_cancel_button_pressed)


func _ensure_nodes() -> void:
	if _role_buttons_container == null:
		_role_buttons_container = get_node_or_null("CenterPanel/Margin/MainVBox/RoleButtons") as HBoxContainer
	if _weapon_buttons_container == null:
		_weapon_buttons_container = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/WeaponList") as VBoxContainer
	if _spawn_row == null:
		_spawn_row = get_node_or_null("CenterPanel/Margin/MainVBox/SpawnRow") as Control
	if _spawn_buttons_container == null:
		_spawn_buttons_container = get_node_or_null("CenterPanel/Margin/MainVBox/SpawnRow/SpawnButtons") as HBoxContainer
	if _role_title_label == null:
		_role_title_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/RoleTitleLabel") as Label
	if _role_chassis_label == null:
		_role_chassis_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/RoleChassisLabel") as Label
	if _role_summary_label == null:
		_role_summary_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/RoleSummaryLabel") as Label
	if _role_stats_label == null:
		_role_stats_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/RoleStatsLabel") as Label
	if _role_equipment_label == null:
		_role_equipment_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/RoleEquipmentLabel") as Label
	if _weapon_stats_label == null:
		_weapon_stats_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox/WeaponStatsLabel") as Label
	if _gadget_buttons_container == null:
		_gadget_buttons_container = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel/GadgetMargin/GadgetVBox/GadgetList") as Container
	if _gadget_stats_label == null:
		_gadget_stats_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel/GadgetMargin/GadgetVBox/GadgetStatsLabel") as Label
	if _x_gadget_buttons_container == null:
		_x_gadget_buttons_container = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel/GadgetMargin/GadgetVBox/XGadgetList") as Container
	if _x_gadget_stats_label == null:
		_x_gadget_stats_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel/GadgetMargin/GadgetVBox/XGadgetStatsLabel") as Label
	if _selection_summary_label == null:
		_selection_summary_label = get_node_or_null("CenterPanel/Margin/MainVBox/FooterBar/SelectionSummaryLabel") as Label
	if _pre_match_label == null:
		_pre_match_label = get_node_or_null("CenterPanel/Margin/MainVBox/HeaderBar/PreMatchCountdownLabel") as Label
		if _pre_match_label == null:
			var header_bar: HBoxContainer = get_node_or_null("CenterPanel/Margin/MainVBox/HeaderBar") as HBoxContainer
			if header_bar != null:
				_pre_match_label = Label.new()
				_pre_match_label.name = "PreMatchCountdownLabel"
				_pre_match_label.visible = false
				_pre_match_label.add_theme_color_override("font_color", COLOR_AMBER)
				_pre_match_label.add_theme_font_size_override("font_size", 14)
				_pre_match_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				_pre_match_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				_pre_match_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				header_bar.add_child(_pre_match_label)
				header_bar.move_child(_pre_match_label, mini(1, header_bar.get_child_count() - 1))
	if _deploy_button == null:
		_deploy_button = get_node_or_null("CenterPanel/Margin/MainVBox/FooterBar/DeployButton") as Button
		if _deploy_button != null:
			if not _deploy_button.text.strip_edges().is_empty():
				_deploy_button_default_text = _deploy_button.text
			if _style_deploy_disabled != null:
				_deploy_button.add_theme_stylebox_override("disabled", _style_deploy_disabled)
			_deploy_button.add_theme_color_override("font_disabled_color", COLOR_MUTED)
	if _cancel_button == null:
		_cancel_button = get_node_or_null("CenterPanel/Margin/MainVBox/FooterBar/CancelButton") as Button
	if _part_slot_list == null:
		_part_slot_list = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/AssemblyPanel/AssemblyMargin/AssemblyVBox/PartSlotList") as VBoxContainer
	if _assembly_stats_label == null:
		_assembly_stats_label = get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/AssemblyPanel/AssemblyMargin/AssemblyVBox/AssemblyStatsLabel") as Label


func _load_part_catalog() -> void:
	if not _part_catalog_cache.is_empty():
		return
	for slot_name: String in PART_SLOTS:
		var paths: Array[String] = ATAssembler.get_part_paths_for_slot(slot_name)
		_part_catalog_cache[slot_name] = paths


func _apply_role_default_parts(role_id: String, weapon_id: String) -> void:
	_load_part_catalog()
	var defaults: Dictionary = ATAssembler.get_role_default_part_paths(role_id, weapon_id)
	for slot_name: String in PART_SLOTS:
		if defaults.has(slot_name):
			_selected_part_paths[slot_name] = str(defaults[slot_name])
	_update_part_slot_visuals()


func _sync_weapon_part_from_weapon_id(weapon_id: String) -> void:
	_load_part_catalog()
	var wid: String = weapon_id.to_lower().strip_edges()
	if ATAssembler.WEAPON_ID_TO_PART_PATH.has(wid):
		_selected_part_paths["weapon"] = str(ATAssembler.WEAPON_ID_TO_PART_PATH[wid])
		_update_part_slot_visuals()


func _rebuild_part_slot_rows() -> void:
	if _part_slot_list == null:
		return
	for child in _part_slot_list.get_children():
		child.queue_free()
	_part_row_widgets.clear()

	for slot_name: String in PART_SLOTS:
		var row := HBoxContainer.new()
		row.name = "PartSlotRow_%s" % slot_name
		row.add_theme_constant_override("separation", 6)

		var slot_label := Label.new()
		slot_label.name = "SlotLabel"
		slot_label.custom_minimum_size = Vector2(36, 0)
		slot_label.text = str(PART_SLOT_TITLES.get(slot_name, slot_name.to_upper()))
		slot_label.add_theme_font_size_override("font_size", 12)
		slot_label.add_theme_color_override("font_color", COLOR_MUTED)
		slot_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(slot_label)

		var prev_btn := Button.new()
		prev_btn.name = "PrevButton"
		prev_btn.text = "<"
		prev_btn.focus_mode = Control.FOCUS_NONE
		prev_btn.custom_minimum_size = Vector2(26, 36)
		prev_btn.add_theme_stylebox_override("normal", _style_weapon_normal)
		prev_btn.add_theme_stylebox_override("hover", _style_weapon_hover)
		prev_btn.add_theme_color_override("font_color", COLOR_NORMAL)
		prev_btn.pressed.connect(cycle_part.bind(slot_name, -1))
		row.add_child(prev_btn)

		var logo_rect := TextureRect.new()
		logo_rect.name = "ManufacturerLogo"
		logo_rect.custom_minimum_size = Vector2(28, 28)
		logo_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		logo_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(logo_rect)

		var info_box := VBoxContainer.new()
		info_box.name = "PartInfoBox"
		info_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_box.add_theme_constant_override("separation", 1)

		var name_label := Label.new()
		name_label.name = "PartNameLabel"
		name_label.text = "-"
		name_label.clip_text = true
		name_label.add_theme_font_size_override("font_size", 12)
		name_label.add_theme_color_override("font_color", COLOR_NORMAL)
		info_box.add_child(name_label)

		var mfg_label := Label.new()
		mfg_label.name = "ManufacturerLabel"
		mfg_label.text = "-"
		mfg_label.clip_text = true
		mfg_label.add_theme_font_size_override("font_size", 10)
		mfg_label.add_theme_color_override("font_color", COLOR_AMBER)
		info_box.add_child(mfg_label)

		row.add_child(info_box)

		var next_btn := Button.new()
		next_btn.name = "NextButton"
		next_btn.text = ">"
		next_btn.focus_mode = Control.FOCUS_NONE
		next_btn.custom_minimum_size = Vector2(26, 36)
		next_btn.add_theme_stylebox_override("normal", _style_weapon_normal)
		next_btn.add_theme_stylebox_override("hover", _style_weapon_hover)
		next_btn.add_theme_color_override("font_color", COLOR_NORMAL)
		next_btn.pressed.connect(cycle_part.bind(slot_name, 1))
		row.add_child(next_btn)

		_part_slot_list.add_child(row)
		_part_row_widgets[slot_name] = {
			"logo": logo_rect,
			"name": name_label,
			"mfg": mfg_label,
		}


func _update_part_slot_visuals() -> void:
	var total_weight: float = 0.0
	var total_armor: float = 0.0
	var mob_mult: float = 1.0

	for slot_name: String in PART_SLOTS:
		var part_data: ATPartData = get_selected_part_data(slot_name)
		var widgets: Dictionary = _part_row_widgets.get(slot_name, {})
		var name_lbl: Label = widgets.get("name", null) as Label
		var mfg_lbl: Label = widgets.get("mfg", null) as Label
		var logo_rect: TextureRect = widgets.get("logo", null) as TextureRect

		if part_data != null:
			total_weight += part_data.weight
			total_armor += part_data.armor_bonus
			mob_mult *= clampf(part_data.mobility_modifier, 0.5, 1.5)
			if name_lbl != null:
				name_lbl.text = part_data.display_name
			if mfg_lbl != null:
				mfg_lbl.text = "%s  (%.1ft)" % [part_data.get_manufacturer_short_name(), part_data.weight]
			if logo_rect != null:
				logo_rect.texture = _load_logo_texture(part_data.get_resolved_logo_path())
		else:
			if name_lbl != null:
				name_lbl.text = "未設定"
			if mfg_lbl != null:
				mfg_lbl.text = "-"
			if logo_rect != null:
				logo_rect.texture = null

	if _assembly_stats_label != null:
		var armor_sign: String = "+" if total_armor >= 0.0 else ""
		_assembly_stats_label.text = "AT総重量: %.1f t  |  装甲補正: %s%d  |  機動倍率: %.2fx" % [
			total_weight,
			armor_sign,
			int(round(total_armor)),
			clampf(mob_mult, 0.6, 1.4),
		]


func _load_logo_texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _logo_texture_cache.has(path):
		return _logo_texture_cache[path] as Texture2D
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = ResourceLoader.load(path) as Texture2D
	if tex == null:
		var abs_path: String = ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(abs_path):
			var img := Image.new()
			if img.load(abs_path) == OK:
				tex = ImageTexture.create_from_image(img)
	_logo_texture_cache[path] = tex
	return tex


func _ensure_styles() -> void:
	if _style_card_normal == null:
		_style_card_normal = _make_box(Color(0.11, 0.12, 0.09, 0.9), Color(0.42, 0.45, 0.34, 0.8), 1, 10, 6)
	if _style_card_hover == null:
		_style_card_hover = _make_box(Color(0.16, 0.17, 0.12, 0.95), Color(0.70, 0.72, 0.54, 0.95), 2, 10, 6)
	if _style_card_selected == null:
		_style_card_selected = _make_box(Color(0.20, 0.18, 0.10, 0.96), COLOR_AMBER, 2, 10, 6)
	if _style_weapon_normal == null:
		_style_weapon_normal = _make_box(Color(0.11, 0.12, 0.09, 0.88), Color(0.40, 0.43, 0.33, 0.75), 1, 8, 4)
	if _style_weapon_hover == null:
		_style_weapon_hover = _make_box(Color(0.16, 0.17, 0.12, 0.95), Color(0.70, 0.72, 0.54, 0.9), 1, 8, 4)
	if _style_weapon_selected == null:
		_style_weapon_selected = _make_box(Color(0.21, 0.18, 0.10, 0.96), COLOR_AMBER, 2, 8, 4)
	if _style_deploy_disabled == null:
		_style_deploy_disabled = _make_box(Color(0.11, 0.12, 0.09, 0.85), Color(0.36, 0.39, 0.30, 0.70), 2, 10, 6)


func _update_pre_match_label() -> void:
	if _pre_match_label == null:
		return
	if _pre_match_countdown > 0.0:
		_pre_match_label.visible = true
		_pre_match_label.text = "作戦開始まで %.1fs（選択して出撃待機できます）" % _pre_match_countdown
	else:
		_pre_match_label.visible = false
		_pre_match_label.text = ""


func _update_deploy_button_state() -> void:
	_ensure_styles()
	_ensure_nodes()
	if _deploy_button == null:
		return
	if _style_deploy_disabled != null:
		_deploy_button.add_theme_stylebox_override("disabled", _style_deploy_disabled)
	_deploy_button.add_theme_color_override("font_disabled_color", COLOR_MUTED)
	if not _in_place_mode and _respawn_countdown > 0.0:
		_deploy_button.disabled = true
		_deploy_button.text = "出撃待機 // DEPLOY IN %.1fs" % _respawn_countdown
	elif _in_place_mode:
		_deploy_button.disabled = false
		_deploy_button.text = _in_place_button_text
	else:
		_deploy_button.disabled = false
		_deploy_button.text = _deploy_button_default_text


func _make_box(bg: Color, border: Color, border_w: int, pad_x: int, pad_y: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.border_width_left = border_w
	box.border_width_top = border_w
	box.border_width_right = border_w
	box.border_width_bottom = border_w
	box.corner_radius_top_left = 2
	box.corner_radius_top_right = 2
	box.corner_radius_bottom_right = 2
	box.corner_radius_bottom_left = 2
	box.content_margin_left = pad_x
	box.content_margin_right = pad_x
	box.content_margin_top = pad_y
	box.content_margin_bottom = pad_y
	return box


func _normalize_preset(item: Variant) -> Dictionary:
	if item is Dictionary:
		var d: Dictionary = item
		var role_id: String = str(d.get("role_id", "")).to_lower().strip_edges()
		if role_id.is_empty():
			return {}
		var weapons_in: Array = d.get("weapons", [])
		var normalized_weapons: Array = []
		for w in weapons_in:
			if w is Dictionary:
				normalized_weapons.append(w)
			elif w is String:
				var wid: String = str(w)
				normalized_weapons.append({
					"weapon_id": wid,
					"display_name": wid.replace("_", " ").capitalize(),
					"summary": "",
				})
		var default_wid: String = str(d.get("default_weapon_id", ""))
		if default_wid.is_empty() and not normalized_weapons.is_empty():
			var first_w: Dictionary = normalized_weapons[0]
			default_wid = str(first_w.get("weapon_id", ""))
		return {
			"role_id": role_id,
			"display_name": str(d.get("display_name", role_id.to_upper())),
			"chassis_label": str(d.get("chassis_label", "")),
			"short_role": str(d.get("short_role", "")),
			"summary": str(d.get("summary", "")),
			"stats_text": str(d.get("stats_text", "")),
			"support_equipment": d.get("support_equipment", []),
			"weapons": normalized_weapons,
			"default_weapon_id": default_wid,
		}

	if item is Object:
		var obj: Object = item
		var role_id_val: Variant = obj.get("role_id")
		if role_id_val == null or str(role_id_val).strip_edges().is_empty():
			return {}
		var role_id: String = str(role_id_val).to_lower().strip_edges()
		var display_name: String = str(obj.get("display_name")) if obj.get("display_name") != null else role_id.to_upper()
		var chassis_type: String = str(obj.get("chassis_type")) if obj.get("chassis_type") != null else "biped"
		var chassis_label: String = "二足ローラー (BIPED ROLLER)"
		if chassis_type == "quad":
			chassis_label = "四脚戦車 (QUAD TANK)"
		elif chassis_type == "biped_reverse":
			chassis_label = "逆関節二足ローラー (REVERSE-JOINT BIPED)"
		elif chassis_type == "biped_muscle":
			chassis_label = "人工筋繊維二足 (MUSCLE BIPED)"
		elif chassis_type == "biped_heavy":
			chassis_label = "重装甲二足ローラー (HEAVY BIPED)"

		var torso_hp: float = float(obj.get("max_torso_hp")) if obj.get("max_torso_hp") != null else 300.0
		var legs_hp: float = float(obj.get("max_legs_hp")) if obj.get("max_legs_hp") != null else 180.0
		var arms_hp: float = float(obj.get("max_arms_hp")) if obj.get("max_arms_hp") != null else 160.0
		var move_spd: float = float(obj.get("move_speed")) if obj.get("move_speed") != null else 12.0
		var stats_text: String = "胴体: %d | 脚部: %d | 腕部: %d | 速度: %.1f m/s" % [
			int(round(torso_hp)), int(round(legs_hp)), int(round(arms_hp)), move_spd
		]

		var weapons: Array = []
		var has_pile_bunker: bool = false
		var paths_val: Variant = obj.get("primary_weapon_paths")
		if paths_val is Array:
			for p in paths_val:
				var entry: Dictionary = _resolve_weapon_entry(str(p))
				if str(entry.get("weapon_id", "")) == "pile_bunker":
					has_pile_bunker = true
				weapons.append(entry)
		if not has_pile_bunker and _is_pile_bunker_allowed_for_preset(role_id, chassis_type):
			weapons.append(_build_pile_bunker_weapon_entry())

		var default_path: String = str(obj.get("default_weapon_path")) if obj.get("default_weapon_path") != null else ""
		var default_wid: String = ""
		if not default_path.is_empty():
			var def_entry: Dictionary = _resolve_weapon_entry(default_path)
			default_wid = str(def_entry.get("weapon_id", ""))
		if default_wid.is_empty() and not weapons.is_empty():
			var first_weapon: Dictionary = weapons[0]
			default_wid = str(first_weapon.get("weapon_id", ""))

		var equip: Array = []
		var equip_val: Variant = obj.get("support_equipment")
		if equip_val is Array:
			equip = equip_val

		return {
			"role_id": role_id,
			"display_name": display_name,
			"chassis_label": chassis_label,
			"short_role": _default_short_role(role_id),
			"summary": _default_role_summary(role_id),
			"stats_text": stats_text,
			"support_equipment": equip,
			"weapons": weapons,
			"default_weapon_id": default_wid,
		}

	return {}


func _resolve_weapon_entry(weapon_path: String) -> Dictionary:
	var fallback_id: String = weapon_path.get_file().get_basename()
	if ResourceLoader.exists(weapon_path):
		var res: Resource = ResourceLoader.load(weapon_path)
		if res != null:
			var wid_val: Variant = res.get("weapon_id")
			var name_val: Variant = res.get("display_name")
			var dmg_val: Variant = res.get("damage")
			var rate_val: Variant = res.get("fire_rate")
			var mag_val: Variant = res.get("mag_size")
			var wid: String = str(wid_val) if wid_val != null and not str(wid_val).is_empty() else fallback_id
			var dname: String = str(name_val) if name_val != null and not str(name_val).is_empty() else wid
			var summary: String = ""
			if wid == "pile_bunker":
				summary = "黒鉄重工製。前方突進で敵ATを捕捉し装甲ごと粉砕する近接撃発兵器。"
			elif dmg_val != null and rate_val != null and mag_val != null:
				summary = "威力: %.0f  |  連射: %.1f/s  |  装弾数: %d" % [float(dmg_val), float(rate_val), int(mag_val)]
			return {
				"weapon_id": wid,
				"display_name": dname,
				"summary": summary,
			}
	return {
		"weapon_id": fallback_id,
		"display_name": fallback_id.replace("_", " ").capitalize(),
		"summary": "",
	}


func _default_short_role(role_id: String) -> String:
	match role_id:
		"assault":
			return "前線制圧 / 中量級"
		"heavy":
			return "移動砲台 / 重量級"
		"support":
			return "修理・補給 / 軽量級"
		"recon":
			return "高機動遊撃 / 逆関節"
		"striker":
			return "人工筋歩行 / 強襲"
		"vanguard":
			return "重装甲陸戦 / 重突撃"
		_:
			return "標準兵科"


func _default_role_summary(role_id: String) -> String:
	match role_id:
		"assault":
			return "黒鉄重工製の主力突撃AT。前線押し上げ・プラント制圧・近〜中距離の実弾戦に特化。"
		"heavy":
			return "ヴァルキリア重機製の高耐久四脚AT。アンカー固定による高精度・大口径砲撃が可能。"
		"support":
			return "ストライダー技研製の前線支援AT。修理・弾薬補給・スモーク展開で戦線維持を担う。"
		"recon":
			return "ストライダー技研製の高機動逆関節AT。高衝撃吸収と側面展開・近距離奇襲に優れる。"
		"striker":
			return "ストライダー技研製の人工筋脚強襲AT。カーボンナノチューブ筋繊維による二足歩行・走行と連装機関砲の高速制圧に特化。"
		"vanguard":
			return "黒鉄重工製の陸戦型重突撃AT。厚板圧延装甲・肩シールド・大型膝装甲と200mm陸戦滑腔砲で前線を突破する。"
		_:
			return ""


func _is_pile_bunker_allowed_for_preset(role_id: String, chassis_type: String = "") -> bool:
	var rid: String = role_id.to_lower().strip_edges()
	if rid == "heavy" or chassis_type.to_lower().strip_edges() == "quad":
		return false
	return BIPED_PILE_BUNKER_ROLES.has(rid)


func _build_pile_bunker_weapon_entry() -> Dictionary:
	return {
		"weapon_id": "pile_bunker",
		"display_name": "パイルバンカー (Pile Bunker)",
		"summary": "黒鉄重工製。前方突進で敵ATを捕捉し装甲ごと粉砕する近接撃発兵器。",
	}


func _build_default_presets() -> Array[Dictionary]:
	return [
		{
			"role_id": "assault",
			"display_name": "突撃AT (ASSAULT)",
			"chassis_label": "二足ローラー (BIPED ROLLER)",
			"short_role": "前線制圧 / 中量級AT",
			"summary": "黒鉄重工製の主力突撃AT。前線押し上げ・プラント制圧・近〜中距離の実弾戦に特化。",
			"stats_text": "胴体: 300 | 脚部: 180 | 腕部: 160 | 機動: 中",
			"support_equipment": [],
			"default_weapon_id": "heavy_mg",
			"weapons": [
				{
					"weapon_id": "heavy_mg",
					"display_name": "30mm 重機関銃 (Heavy MG)",
					"summary": "アイアンクラッド兵器廠製。バランスの良い連射実弾兵器。",
				},
				{
					"weapon_id": "auto_cannon",
					"display_name": "短砲身オートキャノン (Auto Cannon)",
					"summary": "アイアンクラッド兵器廠製。中距離制圧向け高威力機関砲。",
				},
				_build_pile_bunker_weapon_entry(),
			],
		},
		{
			"role_id": "heavy",
			"display_name": "重火力AT (HEAVY)",
			"chassis_label": "四脚戦車 (QUAD TANK)",
			"short_role": "移動砲台 / 重量級AT",
			"summary": "ヴァルキリア重機製の高耐久四脚AT。アンカー固定による高精度・大口径砲撃が可能。",
			"stats_text": "胴体: 450 | 脚部: 300 | 腕部: 240 | 機動: 低",
			"support_equipment": [],
			"default_weapon_id": "smoothbore_cannon",
			"weapons": [
				{
					"weapon_id": "smoothbore_cannon",
					"display_name": "120mm 滑腔砲 (Smoothbore Cannon)",
					"summary": "ヴァルキリア重機製。大口径単発高火力・爆発範囲ダメージ。",
				},
				{
					"weapon_id": "auto_cannon",
					"display_name": "短砲身オートキャノン (Auto Cannon)",
					"summary": "アイアンクラッド兵器廠製。継続火力重視の重機関砲。",
				},
			],
		},
		{
			"role_id": "support",
			"display_name": "支援AT (SUPPORT)",
			"chassis_label": "二足ローラー (BIPED ROLLER)",
			"short_role": "修理・補給 / 軽量級AT",
			"summary": "ストライダー技研製の前線支援AT。修理・弾薬補給・スモーク展開で戦線維持を担う。",
			"stats_text": "胴体: 240 | 脚部: 160 | 腕部: 140 | 機動: 高",
			"support_equipment": ["リペアトーチ", "弾薬パック"],
			"default_weapon_id": "smg",
			"weapons": [
				{
					"weapon_id": "smg",
					"display_name": "サブマシンガン (SMG)",
					"summary": "アイアンクラッド兵器廠製。軽量高レート・近距離自衛用。",
				},
				{
					"weapon_id": "heavy_mg",
					"display_name": "30mm 重機関銃 (Heavy MG)",
					"summary": "アイアンクラッド兵器廠製。中距離援護射撃向け。",
				},
				_build_pile_bunker_weapon_entry(),
			],
		},
		{
			"role_id": "striker",
			"display_name": "強襲（人工筋脚）",
			"chassis_label": "人工筋繊維二足 (MUSCLE BIPED)",
			"short_role": "人工筋歩行 / 強襲",
			"summary": "ストライダー技研製の人工筋脚強襲AT。カーボンナノチューブ筋繊維による二足歩行・走行と連装機関砲の高速制圧に特化。",
			"stats_text": "胴体: 290 | 脚部: 210 | 腕部: 160 | 速度: 15.8 m/s",
			"support_equipment": [],
			"default_weapon_id": "rotary_mg",
			"weapons": [
				{
					"weapon_id": "rotary_mg",
					"display_name": "25mm 連装機首機関砲",
					"summary": "ストライダー技研製。高連射サイクルと素早い取り回しで近〜中距離を制圧。",
				},
				{
					"weapon_id": "heavy_mg",
					"display_name": "30mm 重機関銃 (Heavy MG)",
					"summary": "アイアンクラッド兵器廠製。バランスの良い連射実弾兵器。",
				},
				{
					"weapon_id": "smg",
					"display_name": "サブマシンガン (SMG)",
					"summary": "アイアンクラッド兵器廠製。軽量高レート・近距離向け。",
				},
				_build_pile_bunker_weapon_entry(),
			],
		},
		{
			"role_id": "vanguard",
			"display_name": "重突撃（陸戦型）",
			"chassis_label": "重装甲二足ローラー (HEAVY BIPED)",
			"short_role": "重装甲陸戦 / 重突撃",
			"summary": "黒鉄重工製の陸戦型重突撃AT。厚板圧延装甲・肩シールド・大型膝装甲と200mm陸戦滑腔砲で前線を突破する。",
			"stats_text": "胴体: 430 | 脚部: 270 | 腕部: 230 | 速度: 11.5 m/s",
			"support_equipment": [],
			"default_weapon_id": "land_smoothbore",
			"weapons": [
				{
					"weapon_id": "land_smoothbore",
					"display_name": "200mm 陸戦滑腔砲",
					"summary": "黒鉄重工製。二足携行型の大口径滑腔砲。高威力榴弾で敵装甲とタレットを破砕。",
				},
				{
					"weapon_id": "auto_cannon",
					"display_name": "短砲身オートキャノン (Auto Cannon)",
					"summary": "アイアンクラッド兵器廠製。中距離制圧向け高威力機関砲。",
				},
				{
					"weapon_id": "heavy_mg",
					"display_name": "30mm 重機関銃 (Heavy MG)",
					"summary": "アイアンクラッド兵器廠製。継続火力重視。",
				},
				_build_pile_bunker_weapon_entry(),
			],
		},
	]
