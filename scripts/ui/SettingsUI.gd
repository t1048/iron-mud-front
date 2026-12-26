class_name SettingsUI
extends Control

signal closed()
signal return_to_title_requested()
signal quit_game_requested()

enum ContextMode {
	TITLE = 0,
	MATCH = 1,
}

enum _ConfirmAction {
	NONE = 0,
	RETURN_TO_TITLE = 1,
	QUIT_GAME = 2,
}

const COLOR_CREAM := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 1.0)

const QUALITY_LABELS: Array[String] = [
	"低 / LOW",
	"中 / MEDIUM",
	"高 / HIGH",
]

var _context_mode: int = ContextMode.TITLE
var _pending_confirm_action: int = _ConfirmAction.NONE
var _syncing_controls: bool = false

var _master_volume_slider: HSlider = null
var _master_volume_value: Label = null
var _sfx_volume_slider: HSlider = null
var _sfx_volume_value: Label = null
var _ambient_volume_slider: HSlider = null
var _ambient_volume_value: Label = null
var _fullscreen_check: CheckButton = null
var _graphics_quality_option: OptionButton = null
var _vsync_check: CheckButton = null
var _mouse_sensitivity_slider: HSlider = null
var _mouse_sensitivity_value: Label = null

var _resume_button: Button = null
var _reset_button: Button = null
var _return_to_title_button: Button = null
var _quit_button: Button = null

var _confirm_overlay: Control = null
var _confirm_message_label: Label = null
var _confirm_cancel_button: Button = null
var _confirm_accept_button: Button = null


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_nodes()
	_ensure_quality_options()
	_connect_controls()
	_sync_from_settings()
	_update_context_ui()
	_hide_confirm_dialog()
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo:
			if key_event.keycode == KEY_ESCAPE or key_event.physical_keycode == KEY_ESCAPE:
				if is_confirm_dialog_open():
					_hide_confirm_dialog()
				else:
					close_menu()
				var vp := get_viewport()
				if vp != null:
					vp.set_input_as_handled()


func open_menu(mode: int = ContextMode.TITLE) -> void:
	_ensure_nodes()
	_ensure_quality_options()
	_connect_controls()
	_context_mode = ContextMode.MATCH if mode == ContextMode.MATCH else ContextMode.TITLE
	_hide_confirm_dialog()
	_sync_from_settings()
	_update_context_ui()
	visible = true


func close_menu() -> void:
	_hide_confirm_dialog()
	visible = false
	closed.emit()


func is_menu_open() -> bool:
	return visible


func get_context_mode() -> int:
	return _context_mode


func is_confirm_dialog_open() -> bool:
	_ensure_nodes()
	return _confirm_overlay != null and _confirm_overlay.visible


func _get_settings_manager() -> Node:
	var main_loop := Engine.get_main_loop()
	if main_loop is SceneTree:
		var tree := main_loop as SceneTree
		if tree.root != null:
			return tree.root.get_node_or_null("SettingsManager")
	return null


func _sync_from_settings() -> void:
	_ensure_nodes()
	_ensure_quality_options()
	var manager := _get_settings_manager()
	if manager == null:
		return

	_syncing_controls = true

	var raw_master: Variant = manager.get("master_volume")
	var master_vol: float = clampf(float(raw_master) if raw_master != null else 0.6, 0.0, 1.0)
	if _master_volume_slider != null:
		_master_volume_slider.value = master_vol
	_update_master_volume_label(master_vol)

	var raw_sfx: Variant = manager.get("sfx_volume")
	var sfx_vol: float = clampf(float(raw_sfx) if raw_sfx != null else 0.6, 0.0, 1.0)
	if _sfx_volume_slider != null:
		_sfx_volume_slider.value = sfx_vol
	_update_sfx_volume_label(sfx_vol)

	var raw_ambient: Variant = manager.get("ambient_volume")
	var ambient_vol: float = clampf(float(raw_ambient) if raw_ambient != null else 0.6, 0.0, 1.0)
	if _ambient_volume_slider != null:
		_ambient_volume_slider.value = ambient_vol
	_update_ambient_volume_label(ambient_vol)

	var is_fullscreen: bool = bool(manager.get("fullscreen"))
	if _fullscreen_check != null:
		_fullscreen_check.button_pressed = is_fullscreen
		_fullscreen_check.text = "ON" if is_fullscreen else "OFF"

	var quality: int = clampi(int(manager.get("graphics_quality")), 0, QUALITY_LABELS.size() - 1)
	if _graphics_quality_option != null and _graphics_quality_option.item_count > 0:
		var item_idx: int = _graphics_quality_option.get_item_index(quality)
		if item_idx >= 0:
			_graphics_quality_option.select(item_idx)
		else:
			_graphics_quality_option.select(clampi(quality, 0, _graphics_quality_option.item_count - 1))

	var is_vsync: bool = bool(manager.get("vsync_enabled"))
	if _vsync_check != null:
		_vsync_check.button_pressed = is_vsync
		_vsync_check.text = "ON" if is_vsync else "OFF"

	var sens_mult: float = 1.0
	if manager.has_method("get_mouse_sensitivity_multiplier"):
		sens_mult = clampf(float(manager.call("get_mouse_sensitivity_multiplier")), 0.20, 3.00)
	if _mouse_sensitivity_slider != null:
		_mouse_sensitivity_slider.value = sens_mult
	_update_mouse_sensitivity_label(sens_mult)

	_syncing_controls = false


func _update_context_ui() -> void:
	_ensure_nodes()
	var in_match: bool = _context_mode == ContextMode.MATCH
	if _resume_button != null:
		_resume_button.text = "試合に戻る // RESUME [ESC]" if in_match else "閉じる // BACK [ESC]"
	if _return_to_title_button != null:
		_return_to_title_button.visible = in_match
	if _quit_button != null:
		_quit_button.visible = true


func _update_volume_label(label: Label, volume: float) -> void:
	if label == null:
		return
	var pct: int = int(round(clampf(volume, 0.0, 1.0) * 100.0))
	if volume <= 0.001 or pct <= 0:
		label.text = "MUTE"
		label.add_theme_color_override("font_color", COLOR_MUTED)
	else:
		label.text = "%d%%" % pct
		label.add_theme_color_override("font_color", COLOR_AMBER)


func _update_master_volume_label(volume: float) -> void:
	_update_volume_label(_master_volume_value, volume)


func _update_sfx_volume_label(volume: float) -> void:
	_update_volume_label(_sfx_volume_value, volume)


func _update_ambient_volume_label(volume: float) -> void:
	_update_volume_label(_ambient_volume_value, volume)


func _update_mouse_sensitivity_label(multiplier: float) -> void:
	if _mouse_sensitivity_value == null:
		return
	_mouse_sensitivity_value.text = "%.2fx" % clampf(multiplier, 0.20, 3.00)


func _open_confirm_dialog(action: int) -> void:
	_ensure_nodes()
	_pending_confirm_action = action
	if _confirm_message_label != null:
		match action:
			_ConfirmAction.RETURN_TO_TITLE:
				_confirm_message_label.text = "現在の試合を中断してタイトル画面に戻りますか？\nRETURN TO TITLE SCREEN?"
			_ConfirmAction.QUIT_GAME:
				_confirm_message_label.text = "ゲームを終了しますか？\nQUIT IRON MUD FRONT?"
			_:
				_confirm_message_label.text = ""
	if _confirm_accept_button != null:
		match action:
			_ConfirmAction.RETURN_TO_TITLE:
				_confirm_accept_button.text = "タイトルへ戻る // CONFIRM"
			_ConfirmAction.QUIT_GAME:
				_confirm_accept_button.text = "終了する // QUIT"
			_:
				_confirm_accept_button.text = "確定 // CONFIRM"
	if _confirm_overlay != null:
		_confirm_overlay.visible = true


func _hide_confirm_dialog() -> void:
	_pending_confirm_action = _ConfirmAction.NONE
	if _confirm_overlay != null:
		_confirm_overlay.visible = false


func _on_master_volume_changed(value: float) -> void:
	_update_master_volume_label(value)
	if _syncing_controls:
		return
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_master_volume"):
		manager.call("set_master_volume", value)


func _on_sfx_volume_changed(value: float) -> void:
	_update_sfx_volume_label(value)
	if _syncing_controls:
		return
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_sfx_volume"):
		manager.call("set_sfx_volume", value)


func _on_ambient_volume_changed(value: float) -> void:
	_update_ambient_volume_label(value)
	if _syncing_controls:
		return
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_ambient_volume"):
		manager.call("set_ambient_volume", value)


func _on_fullscreen_toggled(toggled_on: bool) -> void:
	if _fullscreen_check != null:
		_fullscreen_check.text = "ON" if toggled_on else "OFF"
	if _syncing_controls:
		return
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_fullscreen"):
		manager.call("set_fullscreen", toggled_on)


func _on_graphics_quality_selected(index: int) -> void:
	if _syncing_controls:
		return
	var quality_id: int = index
	if _graphics_quality_option != null and index >= 0 and index < _graphics_quality_option.item_count:
		quality_id = _graphics_quality_option.get_item_id(index)
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_graphics_quality"):
		manager.call("set_graphics_quality", quality_id)


func _on_vsync_toggled(toggled_on: bool) -> void:
	if _vsync_check != null:
		_vsync_check.text = "ON" if toggled_on else "OFF"
	if _syncing_controls:
		return
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_vsync_enabled"):
		manager.call("set_vsync_enabled", toggled_on)


func _on_mouse_sensitivity_changed(value: float) -> void:
	_update_mouse_sensitivity_label(value)
	if _syncing_controls:
		return
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("set_mouse_sensitivity_multiplier"):
		manager.call("set_mouse_sensitivity_multiplier", value)


func _on_resume_button_pressed() -> void:
	close_menu()


func _on_reset_button_pressed() -> void:
	var manager := _get_settings_manager()
	if manager != null and manager.has_method("reset_to_defaults"):
		manager.call("reset_to_defaults")
	_sync_from_settings()


func _on_return_to_title_button_pressed() -> void:
	_open_confirm_dialog(_ConfirmAction.RETURN_TO_TITLE)


func _on_quit_button_pressed() -> void:
	_open_confirm_dialog(_ConfirmAction.QUIT_GAME)


func _on_confirm_cancel_pressed() -> void:
	_hide_confirm_dialog()


func _on_confirm_accept_pressed() -> void:
	var action: int = _pending_confirm_action
	_hide_confirm_dialog()
	visible = false
	match action:
		_ConfirmAction.RETURN_TO_TITLE:
			return_to_title_requested.emit()
		_ConfirmAction.QUIT_GAME:
			quit_game_requested.emit()


func _ensure_quality_options() -> void:
	if _graphics_quality_option == null:
		return
	if _graphics_quality_option.item_count == QUALITY_LABELS.size():
		return
	_graphics_quality_option.clear()
	for i in range(QUALITY_LABELS.size()):
		_graphics_quality_option.add_item(QUALITY_LABELS[i], i)


func _connect_controls() -> void:
	if _master_volume_slider != null and not _master_volume_slider.value_changed.is_connected(_on_master_volume_changed):
		_master_volume_slider.value_changed.connect(_on_master_volume_changed)
	if _sfx_volume_slider != null and not _sfx_volume_slider.value_changed.is_connected(_on_sfx_volume_changed):
		_sfx_volume_slider.value_changed.connect(_on_sfx_volume_changed)
	if _ambient_volume_slider != null and not _ambient_volume_slider.value_changed.is_connected(_on_ambient_volume_changed):
		_ambient_volume_slider.value_changed.connect(_on_ambient_volume_changed)
	if _fullscreen_check != null and not _fullscreen_check.toggled.is_connected(_on_fullscreen_toggled):
		_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	if _graphics_quality_option != null and not _graphics_quality_option.item_selected.is_connected(_on_graphics_quality_selected):
		_graphics_quality_option.item_selected.connect(_on_graphics_quality_selected)
	if _vsync_check != null and not _vsync_check.toggled.is_connected(_on_vsync_toggled):
		_vsync_check.toggled.connect(_on_vsync_toggled)
	if _mouse_sensitivity_slider != null and not _mouse_sensitivity_slider.value_changed.is_connected(_on_mouse_sensitivity_changed):
		_mouse_sensitivity_slider.value_changed.connect(_on_mouse_sensitivity_changed)

	if _resume_button != null and not _resume_button.pressed.is_connected(_on_resume_button_pressed):
		_resume_button.pressed.connect(_on_resume_button_pressed)
	if _reset_button != null and not _reset_button.pressed.is_connected(_on_reset_button_pressed):
		_reset_button.pressed.connect(_on_reset_button_pressed)
	if _return_to_title_button != null and not _return_to_title_button.pressed.is_connected(_on_return_to_title_button_pressed):
		_return_to_title_button.pressed.connect(_on_return_to_title_button_pressed)
	if _quit_button != null and not _quit_button.pressed.is_connected(_on_quit_button_pressed):
		_quit_button.pressed.connect(_on_quit_button_pressed)

	if _confirm_cancel_button != null and not _confirm_cancel_button.pressed.is_connected(_on_confirm_cancel_pressed):
		_confirm_cancel_button.pressed.connect(_on_confirm_cancel_pressed)
	if _confirm_accept_button != null and not _confirm_accept_button.pressed.is_connected(_on_confirm_accept_pressed):
		_confirm_accept_button.pressed.connect(_on_confirm_accept_pressed)


func _ensure_nodes() -> void:
	if _master_volume_slider == null:
		_master_volume_slider = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MasterVolumeRow/MasterVolumeSlider") as HSlider
	if _master_volume_value == null:
		_master_volume_value = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MasterVolumeRow/MasterVolumeValue") as Label
	if _sfx_volume_slider == null:
		_sfx_volume_slider = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/SfxVolumeRow/SfxVolumeSlider") as HSlider
	if _sfx_volume_value == null:
		_sfx_volume_value = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/SfxVolumeRow/SfxVolumeValue") as Label
	if _ambient_volume_slider == null:
		_ambient_volume_slider = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/AmbientVolumeRow/AmbientVolumeSlider") as HSlider
	if _ambient_volume_value == null:
		_ambient_volume_value = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/AmbientVolumeRow/AmbientVolumeValue") as Label
	if _fullscreen_check == null:
		_fullscreen_check = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/FullscreenRow/FullscreenCheck") as CheckButton
	if _graphics_quality_option == null:
		_graphics_quality_option = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/GraphicsQualityRow/GraphicsQualityOption") as OptionButton
	if _vsync_check == null:
		_vsync_check = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/VSyncRow/VSyncCheck") as CheckButton
	if _mouse_sensitivity_slider == null:
		_mouse_sensitivity_slider = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MouseSensitivityRow/MouseSensitivitySlider") as HSlider
	if _mouse_sensitivity_value == null:
		_mouse_sensitivity_value = get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MouseSensitivityRow/MouseSensitivityValue") as Label

	if _resume_button == null:
		_resume_button = get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/ResumeButton") as Button
	if _reset_button == null:
		_reset_button = get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/SecondaryRow/ResetButton") as Button
	if _return_to_title_button == null:
		_return_to_title_button = get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/SecondaryRow/ReturnToTitleButton") as Button
	if _quit_button == null:
		_quit_button = get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/QuitButton") as Button

	if _confirm_overlay == null:
		_confirm_overlay = get_node_or_null("ConfirmOverlay") as Control
	if _confirm_message_label == null:
		_confirm_message_label = get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ConfirmMessageLabel") as Label
	if _confirm_cancel_button == null:
		_confirm_cancel_button = get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ConfirmButtonsRow/CancelButton") as Button
	if _confirm_accept_button == null:
		_confirm_accept_button = get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ConfirmButtonsRow/ConfirmButton") as Button
