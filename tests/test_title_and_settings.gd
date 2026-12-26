extends RefCounted

const SETTINGS_MANAGER_SCRIPT_PATH := "res://scripts/core/SettingsManager.gd"
const SETTINGS_UI_SCENE_PATH := "res://scenes/ui/SettingsUI.tscn"
const TITLE_SCREEN_SCENE_PATH := "res://scenes/TitleScreen.tscn"
const MAIN_SCENE_PATH := "res://scenes/Main.tscn"
const MATCH_RESULT_UI_SCENE_PATH := "res://scenes/ui/MatchResultUI.tscn"
const TMP_CFG_PATH := "user://test_settings_tmp.cfg"
const TMP_CFG_FILE := "test_settings_tmp.cfg"


func _make_key_event(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	ev.echo = false
	return ev


func _cleanup_tmp_cfg() -> void:
	var dir := DirAccess.open("user://")
	if dir != null and dir.file_exists(TMP_CFG_FILE):
		dir.remove(TMP_CFG_FILE)


func _acquire_settings_manager(tree: SceneTree) -> Dictionary:
	var existing: Node = tree.root.get_node_or_null("SettingsManager")
	if existing != null:
		var prev_path: String = str(existing.get("config_path"))
		var prev_snapshot: Dictionary = existing.call("get_snapshot")
		var prev_pending: bool = bool(existing.get("pending_open_loadout_on_match_start"))
		existing.set("config_path", TMP_CFG_PATH)
		existing.set("pending_open_loadout_on_match_start", false)
		return {
			"node": existing,
			"owned": false,
			"prev_path": prev_path,
			"prev_snapshot": prev_snapshot,
			"prev_pending": prev_pending,
		}

	var script := ResourceLoader.load(SETTINGS_MANAGER_SCRIPT_PATH) as GDScript
	var sm: Node = script.new()
	sm.name = "SettingsManager"
	sm.set("config_path", TMP_CFG_PATH)
	tree.root.add_child(sm)
	return {
		"node": sm,
		"owned": true,
		"prev_path": "",
		"prev_snapshot": {},
		"prev_pending": false,
	}


func _release_settings_manager(ctx: Dictionary) -> void:
	var sm: Node = ctx.get("node", null) as Node
	if sm == null or not is_instance_valid(sm):
		_cleanup_tmp_cfg()
		return
	if bool(ctx.get("owned", false)):
		sm.queue_free()
	else:
		sm.set("config_path", str(ctx.get("prev_path", "user://settings.cfg")))
		var snap: Dictionary = ctx.get("prev_snapshot", {})
		if not snap.is_empty():
			sm.call("set_master_volume", float(snap.get("master_volume", 0.6)), false)
			sm.call("set_sfx_volume", float(snap.get("sfx_volume", 0.6)), false)
			sm.call("set_ambient_volume", float(snap.get("ambient_volume", 0.6)), false)
			sm.call("set_fullscreen", bool(snap.get("fullscreen", false)), false)
			sm.call("set_graphics_quality", int(snap.get("graphics_quality", 1)), false)
			sm.call("set_vsync_enabled", bool(snap.get("vsync_enabled", true)), false)
			sm.call("set_mouse_sensitivity", float(snap.get("mouse_sensitivity", 0.0025)), false)
		sm.set("pending_open_loadout_on_match_start", bool(ctx.get("prev_pending", false)))
	_cleanup_tmp_cfg()


func test_settings_manager_roundtrip_audio_graphics_and_defaults(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	_cleanup_tmp_cfg()

	var script := ResourceLoader.load(SETTINGS_MANAGER_SCRIPT_PATH) as GDScript
	check.call(script != null, "SettingsManager.gd loads")
	if script == null:
		return

	var sm: Node = script.new()
	sm.set("config_path", TMP_CFG_PATH)
	tree.root.add_child(sm)
	await tree.process_frame

	# 1. Audio buses, Master limiter, default 60% (0.6), clamping & mute
	var bus_idx: int = AudioServer.get_bus_index("Master")
	var sfx_bus_idx: int = AudioServer.get_bus_index("SFX")
	var ambient_bus_idx: int = AudioServer.get_bus_index("Ambient")
	check.call(bus_idx >= 0, "AudioServer has Master bus")
	check.call(sfx_bus_idx >= 0, "SettingsManager auto-creates SFX bus")
	check.call(ambient_bus_idx >= 0, "SettingsManager auto-creates Ambient bus")
	if sfx_bus_idx >= 0:
		check.call(String(AudioServer.get_bus_send(sfx_bus_idx)) == "Master", "SFX bus sends to Master")
	if ambient_bus_idx >= 0:
		check.call(String(AudioServer.get_bus_send(ambient_bus_idx)) == "Master", "Ambient bus sends to Master")

	var limiter_count: int = 0
	var limiter_params_ok: bool = false
	if bus_idx >= 0:
		for i: int in range(AudioServer.get_bus_effect_count(bus_idx)):
			var eff: AudioEffect = AudioServer.get_bus_effect(bus_idx, i)
			if eff is AudioEffectLimiter:
				limiter_count += 1
				var lim: AudioEffectLimiter = eff as AudioEffectLimiter
				if absf(lim.ceiling_db - (-1.0)) < 0.01 and absf(lim.threshold_db - (-4.0)) < 0.01:
					limiter_params_ok = true
	check.call(limiter_count == 1 and limiter_params_ok, "Master bus has AudioEffectLimiter (ceiling=-1.0dB, threshold=-4.0dB)")

	# Idempotent ensure_audio_buses does not duplicate buses or limiters
	var bus_count_before: int = AudioServer.bus_count
	sm.call("ensure_audio_buses")
	check.call(AudioServer.bus_count == bus_count_before, "ensure_audio_buses is idempotent for bus count")
	if bus_idx >= 0:
		var limiter_count_after: int = 0
		for i: int in range(AudioServer.get_bus_effect_count(bus_idx)):
			if AudioServer.get_bus_effect(bus_idx, i) is AudioEffectLimiter:
				limiter_count_after += 1
		check.call(limiter_count_after == 1, "ensure_audio_buses does not duplicate Master limiter")

	# Default 60% (0.6) across all 3 channels
	check.call(absf(float(sm.get("master_volume")) - 0.6) < 0.001, "Default master_volume is 0.6 (60%)")
	check.call(absf(float(sm.get("sfx_volume")) - 0.6) < 0.001, "Default sfx_volume is 0.6 (60%)")
	check.call(absf(float(sm.get("ambient_volume")) - 0.6) < 0.001, "Default ambient_volume is 0.6 (60%)")
	if bus_idx >= 0:
		check.call(not AudioServer.is_bus_mute(bus_idx), "Master bus unmuted at default 0.6")
		check.call(absf(AudioServer.get_bus_volume_db(bus_idx) - linear_to_db(0.6)) < 0.1, "Master bus dB matches linear_to_db(0.6)")
	if sfx_bus_idx >= 0:
		check.call(not AudioServer.is_bus_mute(sfx_bus_idx), "SFX bus unmuted at default 0.6")
		check.call(absf(AudioServer.get_bus_volume_db(sfx_bus_idx) - linear_to_db(0.6)) < 0.1, "SFX bus dB matches linear_to_db(0.6)")
	if ambient_bus_idx >= 0:
		check.call(not AudioServer.is_bus_mute(ambient_bus_idx), "Ambient bus unmuted at default 0.6")
		check.call(absf(AudioServer.get_bus_volume_db(ambient_bus_idx) - linear_to_db(0.6)) < 0.1, "Ambient bus dB matches linear_to_db(0.6)")

	sm.call("set_master_volume", 0.5, false)
	check.call(absf(float(sm.get("master_volume")) - 0.5) < 0.001, "master_volume updated to 0.5")
	if bus_idx >= 0:
		check.call(not AudioServer.is_bus_mute(bus_idx), "Master bus unmuted at 0.5")
		check.call(absf(AudioServer.get_bus_volume_db(bus_idx) - linear_to_db(0.5)) < 0.1, "Master bus dB matches linear_to_db(0.5)")

	sm.call("set_master_volume", 0.0, false)
	if bus_idx >= 0:
		check.call(AudioServer.is_bus_mute(bus_idx), "Master bus muted at 0.0")

	sm.call("set_sfx_volume", 1.8, false)
	check.call(absf(float(sm.get("sfx_volume")) - 1.0) < 0.001, "sfx_volume clamps upper bound to 1.0")
	sm.call("set_sfx_volume", -0.5, false)
	check.call(absf(float(sm.get("sfx_volume")) - 0.0) < 0.001, "sfx_volume clamps lower bound to 0.0")
	if sfx_bus_idx >= 0:
		check.call(AudioServer.is_bus_mute(sfx_bus_idx), "SFX bus muted at 0.0")

	sm.call("set_ambient_volume", 0.4, false)
	check.call(absf(float(sm.get("ambient_volume")) - 0.4) < 0.001, "ambient_volume updated to 0.4")
	if ambient_bus_idx >= 0:
		check.call(not AudioServer.is_bus_mute(ambient_bus_idx), "Ambient bus unmuted at 0.4")
		check.call(absf(AudioServer.get_bus_volume_db(ambient_bus_idx) - linear_to_db(0.4)) < 0.1, "Ambient bus dB matches linear_to_db(0.4)")
	sm.call("set_ambient_volume", -0.2, false)
	check.call(absf(float(sm.get("ambient_volume")) - 0.0) < 0.001, "ambient_volume clamps lower bound to 0.0")
	if ambient_bus_idx >= 0:
		check.call(AudioServer.is_bus_mute(ambient_bus_idx), "Ambient bus muted at 0.0")

	# 2. Mouse sensitivity clamping & multiplier
	sm.call("set_mouse_sensitivity", 99.0, false)
	check.call(absf(float(sm.get("mouse_sensitivity")) - 0.0075) < 0.00001, "mouse_sensitivity clamps to MAX_MOUSE_SENSITIVITY (0.0075)")
	sm.call("set_mouse_sensitivity", -1.0, false)
	check.call(absf(float(sm.get("mouse_sensitivity")) - 0.0005) < 0.00001, "mouse_sensitivity clamps to MIN_MOUSE_SENSITIVITY (0.0005)")
	sm.call("set_mouse_sensitivity_multiplier", 2.0, false)
	check.call(absf(float(sm.call("get_mouse_sensitivity_multiplier")) - 2.0) < 0.001, "mouse_sensitivity multiplier 2.0 round-trips")

	# 3. Graphics quality LOW / MEDIUM / HIGH -> Viewport MSAA/scale + WorldEnvironment + DirectionalLight3D
	var dummy_root := Node3D.new()
	var world_env := WorldEnvironment.new()
	world_env.environment = Environment.new()
	var dir_light := DirectionalLight3D.new()
	dummy_root.add_child(world_env)
	dummy_root.add_child(dir_light)
	tree.root.add_child(dummy_root)

	sm.call("set_graphics_quality", 0, false) # LOW
	sm.call("apply_graphics_quality", dummy_root)
	var vp: Viewport = sm.get_viewport()
	check.call(vp != null and vp.msaa_3d == Viewport.MSAA_DISABLED, "LOW quality disables Viewport MSAA")
	check.call(vp != null and absf(vp.scaling_3d_scale - 0.75) < 0.001, "LOW quality sets scaling_3d_scale to 0.75")
	check.call(not world_env.environment.ssao_enabled and not world_env.environment.glow_enabled, "LOW quality disables SSAO and Glow")
	check.call(not dir_light.shadow_enabled, "LOW quality disables DirectionalLight3D shadows")

	sm.call("set_graphics_quality", 1, false) # MEDIUM
	sm.call("apply_graphics_quality", dummy_root)
	check.call(vp != null and vp.msaa_3d == Viewport.MSAA_2X, "MEDIUM quality sets Viewport MSAA_2X")
	check.call(vp != null and absf(vp.scaling_3d_scale - 1.0) < 0.001, "MEDIUM quality sets scaling_3d_scale to 1.0")
	check.call(not world_env.environment.ssao_enabled and world_env.environment.glow_enabled, "MEDIUM quality enables Glow and disables SSAO")
	check.call(dir_light.shadow_enabled and dir_light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "MEDIUM quality enables 2-split shadows")

	sm.call("set_graphics_quality", 2, false) # HIGH
	sm.call("apply_graphics_quality", dummy_root)
	check.call(vp != null and vp.msaa_3d == Viewport.MSAA_4X, "HIGH quality sets Viewport MSAA_4X")
	check.call(vp != null and absf(vp.scaling_3d_scale - 1.0) < 0.001, "HIGH quality sets scaling_3d_scale to 1.0")
	check.call(world_env.environment.ssao_enabled and world_env.environment.glow_enabled, "HIGH quality enables SSAO and Glow")
	check.call(dir_light.shadow_enabled and dir_light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "HIGH quality enables 4-split shadows")

	dummy_root.queue_free()

	# 4. Save / Load round-trip using TMP_CFG_PATH
	sm.call("set_master_volume", 0.35, false)
	sm.call("set_sfx_volume", 0.25, false)
	sm.call("set_ambient_volume", 0.70, false)
	sm.call("set_fullscreen", true, false)
	sm.call("set_graphics_quality", 2, false)
	sm.call("set_vsync_enabled", false, false)
	sm.call("set_mouse_sensitivity_multiplier", 1.5, false)
	var save_err: Error = sm.call("save_settings", TMP_CFG_PATH)
	check.call(save_err == OK, "save_settings to temp path returns OK")

	var sm2: Node = script.new()
	sm2.set("config_path", TMP_CFG_PATH)
	tree.root.add_child(sm2)
	await tree.process_frame
	check.call(absf(float(sm2.get("master_volume")) - 0.35) < 0.001, "Loaded master_volume matches saved 0.35")
	check.call(absf(float(sm2.get("sfx_volume")) - 0.25) < 0.001, "Loaded sfx_volume matches saved 0.25")
	check.call(absf(float(sm2.get("ambient_volume")) - 0.70) < 0.001, "Loaded ambient_volume matches saved 0.70")
	check.call(bool(sm2.get("fullscreen")) == true, "Loaded fullscreen matches saved true")
	check.call(int(sm2.get("graphics_quality")) == 2, "Loaded graphics_quality matches saved HIGH (2)")
	check.call(bool(sm2.get("vsync_enabled")) == false, "Loaded vsync_enabled matches saved false")
	check.call(absf(float(sm2.call("get_mouse_sensitivity_multiplier")) - 1.5) < 0.001, "Loaded mouse_sensitivity multiplier matches saved 1.5")

	# 5. reset_to_defaults()
	sm2.call("reset_to_defaults", false)
	check.call(absf(float(sm2.get("master_volume")) - 0.6) < 0.001, "reset_to_defaults restores master_volume to 0.6")
	check.call(absf(float(sm2.get("sfx_volume")) - 0.6) < 0.001, "reset_to_defaults restores sfx_volume to 0.6")
	check.call(absf(float(sm2.get("ambient_volume")) - 0.6) < 0.001, "reset_to_defaults restores ambient_volume to 0.6")
	if bus_idx >= 0 and sfx_bus_idx >= 0 and ambient_bus_idx >= 0:
		check.call(absf(AudioServer.get_bus_volume_db(bus_idx) - linear_to_db(0.6)) < 0.1, "reset_to_defaults restores Master bus dB to 0.6")
		check.call(absf(AudioServer.get_bus_volume_db(sfx_bus_idx) - linear_to_db(0.6)) < 0.1, "reset_to_defaults restores SFX bus dB to 0.6")
		check.call(absf(AudioServer.get_bus_volume_db(ambient_bus_idx) - linear_to_db(0.6)) < 0.1, "reset_to_defaults restores Ambient bus dB to 0.6")
	check.call(bool(sm2.get("fullscreen")) == false, "reset_to_defaults restores fullscreen to false")
	check.call(int(sm2.get("graphics_quality")) == 1, "reset_to_defaults restores graphics_quality to MEDIUM (1)")
	check.call(bool(sm2.get("vsync_enabled")) == true, "reset_to_defaults restores vsync_enabled to true")
	check.call(absf(float(sm2.call("get_mouse_sensitivity_multiplier")) - 1.0) < 0.001, "reset_to_defaults restores mouse_sensitivity multiplier to 1.0")

	# 6. consume_pending_open_loadout()
	sm2.set("pending_open_loadout_on_match_start", true)
	check.call(bool(sm2.call("consume_pending_open_loadout")) == true, "consume_pending_open_loadout returns true when set")
	check.call(bool(sm2.call("consume_pending_open_loadout")) == false, "consume_pending_open_loadout resets flag to false after consumption")

	sm.queue_free()
	sm2.queue_free()
	await tree.process_frame
	_cleanup_tmp_cfg()


func test_settings_ui_modes_controls_and_confirm_dialog(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	var sm: Node = sm_ctx["node"]
	await tree.process_frame

	var packed := ResourceLoader.load(SETTINGS_UI_SCENE_PATH) as PackedScene
	check.call(packed != null, "SettingsUI.tscn loads")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	var ui := packed.instantiate() as SettingsUI
	check.call(ui != null, "SettingsUI instantiates as SettingsUI")
	if ui == null:
		_release_settings_manager(sm_ctx)
		return

	tree.root.add_child(ui)
	await tree.process_frame

	check.call(ui.process_mode == Node.PROCESS_MODE_ALWAYS, "SettingsUI process_mode is PROCESS_MODE_ALWAYS")
	check.call(not ui.is_menu_open(), "SettingsUI starts closed")

	sm.call("reset_to_defaults", false)

	var center_panel := ui.get_node_or_null("CenterPanel") as Control
	var return_btn := ui.get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/SecondaryRow/ReturnToTitleButton") as Button
	var quit_btn := ui.get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/QuitButton") as Button
	var reset_btn := ui.get_node_or_null("CenterPanel/Margin/MainVBox/ActionVBox/SecondaryRow/ResetButton") as Button
	var confirm_accept_btn := ui.get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ConfirmButtonsRow/ConfirmButton") as Button
	var vol_slider := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MasterVolumeRow/MasterVolumeSlider") as HSlider
	var vol_label := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MasterVolumeRow/MasterVolumeValue") as Label
	var sfx_slider := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/SfxVolumeRow/SfxVolumeSlider") as HSlider
	var sfx_label := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/SfxVolumeRow/SfxVolumeValue") as Label
	var ambient_slider := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/AmbientVolumeRow/AmbientVolumeSlider") as HSlider
	var ambient_label := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/AmbientVolumeRow/AmbientVolumeValue") as Label
	var fs_check := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/FullscreenRow/FullscreenCheck") as CheckButton
	var quality_opt := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/GraphicsQualityRow/GraphicsQualityOption") as OptionButton
	var vsync_check := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/VSyncRow/VSyncCheck") as CheckButton
	var sens_slider := ui.get_node_or_null("CenterPanel/Margin/MainVBox/SettingsPanel/SettingsMargin/SettingsVBox/MouseSensitivityRow/MouseSensitivitySlider") as HSlider

	check.call(center_panel != null and center_panel.size.x <= 1280.0 and center_panel.size.y <= 720.0, "SettingsUI CenterPanel fits within 1280x720")
	check.call(sfx_slider != null and sfx_label != null, "SettingsUI has SfxVolumeSlider and SfxVolumeValue")
	check.call(ambient_slider != null and ambient_label != null, "SettingsUI has AmbientVolumeSlider and AmbientVolumeValue")

	# TITLE mode hides Return to Title button
	ui.open_menu(SettingsUI.ContextMode.TITLE)
	check.call(ui.is_menu_open(), "SettingsUI opens in TITLE mode")
	check.call(ui.get_context_mode() == SettingsUI.ContextMode.TITLE, "Context mode is TITLE")
	check.call(return_btn != null and not return_btn.visible, "Return to Title button hidden in TITLE mode")
	if vol_slider != null and vol_label != null:
		check.call(absf(vol_slider.value - 0.6) < 0.01 and vol_label.text == "60%", "MasterVolumeSlider initializes to 0.6 / 60%")
	if sfx_slider != null and sfx_label != null:
		check.call(absf(sfx_slider.value - 0.6) < 0.01 and sfx_label.text == "60%", "SfxVolumeSlider initializes to 0.6 / 60%")
	if ambient_slider != null and ambient_label != null:
		check.call(absf(ambient_slider.value - 0.6) < 0.01 and ambient_label.text == "60%", "AmbientVolumeSlider initializes to 0.6 / 60%")

	# MATCH mode shows Return to Title button
	ui.open_menu(SettingsUI.ContextMode.MATCH)
	check.call(ui.get_context_mode() == SettingsUI.ContextMode.MATCH, "Context mode is MATCH")
	check.call(return_btn != null and return_btn.visible, "Return to Title button visible in MATCH mode")

	# Control changes immediately update SettingsManager
	if vol_slider != null:
		vol_slider.value = 0.45
		check.call(absf(float(sm.get("master_volume")) - 0.45) < 0.01, "Volume slider updates SettingsManager.master_volume")
		if vol_label != null:
			check.call(vol_label.text == "45%", "MasterVolumeValue displays 45%")
	if sfx_slider != null:
		sfx_slider.value = 0.30
		check.call(absf(float(sm.get("sfx_volume")) - 0.30) < 0.01, "SFX slider updates SettingsManager.sfx_volume")
		if sfx_label != null:
			check.call(sfx_label.text == "30%", "SfxVolumeValue displays 30%")
		sfx_slider.value = 0.0
		if sfx_label != null:
			check.call(sfx_label.text == "MUTE", "SfxVolumeValue displays MUTE at 0.0")
	if ambient_slider != null:
		ambient_slider.value = 0.85
		check.call(absf(float(sm.get("ambient_volume")) - 0.85) < 0.01, "Ambient slider updates SettingsManager.ambient_volume")
		if ambient_label != null:
			check.call(ambient_label.text == "85%", "AmbientVolumeValue displays 85%")
	if fs_check != null:
		fs_check.button_pressed = true
		check.call(bool(sm.get("fullscreen")) == true, "Fullscreen CheckButton updates SettingsManager.fullscreen")
	if quality_opt != null:
		quality_opt.select(2)
		quality_opt.item_selected.emit(2)
		check.call(int(sm.get("graphics_quality")) == 2, "Graphics Quality OptionButton updates SettingsManager.graphics_quality")
	if vsync_check != null:
		vsync_check.button_pressed = false
		check.call(bool(sm.get("vsync_enabled")) == false, "VSync CheckButton updates SettingsManager.vsync_enabled")
	if sens_slider != null:
		sens_slider.value = 1.75
		check.call(absf(float(sm.call("get_mouse_sensitivity_multiplier")) - 1.75) < 0.01, "Sensitivity slider updates SettingsManager mouse_sensitivity multiplier")

	# Reset button restores defaults (all 3 audio channels -> 0.6 / 60%)
	if reset_btn != null:
		reset_btn.pressed.emit()
		check.call(absf(float(sm.get("master_volume")) - 0.6) < 0.01, "Reset button restores default master_volume (0.6)")
		check.call(absf(float(sm.get("sfx_volume")) - 0.6) < 0.01, "Reset button restores default sfx_volume (0.6)")
		check.call(absf(float(sm.get("ambient_volume")) - 0.6) < 0.01, "Reset button restores default ambient_volume (0.6)")
		if vol_slider != null and vol_label != null:
			check.call(absf(vol_slider.value - 0.6) < 0.01 and vol_label.text == "60%", "Reset button restores Master slider and label to 60%")
		if sfx_slider != null and sfx_label != null:
			check.call(absf(sfx_slider.value - 0.6) < 0.01 and sfx_label.text == "60%", "Reset button restores SFX slider and label to 60%")
		if ambient_slider != null and ambient_label != null:
			check.call(absf(ambient_slider.value - 0.6) < 0.01 and ambient_label.text == "60%", "Reset button restores Ambient slider and label to 60%")
		check.call(int(sm.get("graphics_quality")) == 1, "Reset button restores default graphics_quality (MEDIUM)")

	# Confirm dialog opens on Quit; ESC closes confirm dialog first, then second ESC closes menu
	var closed_count: Array[int] = [0]
	var return_title_count: Array[int] = [0]
	var quit_count: Array[int] = [0]
	ui.closed.connect(func() -> void: closed_count[0] += 1)
	ui.return_to_title_requested.connect(func() -> void: return_title_count[0] += 1)
	ui.quit_game_requested.connect(func() -> void: quit_count[0] += 1)

	if quit_btn != null:
		quit_btn.pressed.emit()
		check.call(ui.is_confirm_dialog_open(), "Clicking Quit opens ConfirmOverlay")
		ui._unhandled_input(_make_key_event(KEY_ESCAPE))
		check.call(not ui.is_confirm_dialog_open() and ui.is_menu_open(), "First ESC closes ConfirmOverlay while keeping SettingsUI open")
		ui._unhandled_input(_make_key_event(KEY_ESCAPE))
		check.call(not ui.is_menu_open() and closed_count[0] == 1, "Second ESC closes SettingsUI and emits closed signal")

	# Return to Title confirm flow emits return_to_title_requested
	ui.open_menu(SettingsUI.ContextMode.MATCH)
	if return_btn != null and confirm_accept_btn != null:
		return_btn.pressed.emit()
		check.call(ui.is_confirm_dialog_open(), "Clicking Return to Title opens ConfirmOverlay")
		confirm_accept_btn.pressed.emit()
		check.call(return_title_count[0] == 1, "Confirming Return to Title emits return_to_title_requested")

	# Quit confirm flow emits quit_game_requested
	ui.open_menu(SettingsUI.ContextMode.TITLE)
	if quit_btn != null and confirm_accept_btn != null:
		quit_btn.pressed.emit()
		confirm_accept_btn.pressed.emit()
		check.call(quit_count[0] == 1, "Confirming Quit emits quit_game_requested")

	ui.queue_free()
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame


func test_title_screen_scene_overlays_and_sortie(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	var sm: Node = sm_ctx["node"]
	await tree.process_frame

	var packed := ResourceLoader.load(TITLE_SCREEN_SCENE_PATH) as PackedScene
	check.call(packed != null, "TitleScreen.tscn loads")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	var title := packed.instantiate() as TitleScreen
	check.call(title != null, "TitleScreen instantiates cleanly")
	if title == null:
		_release_settings_manager(sm_ctx)
		return

	tree.root.add_child(title)
	await tree.process_frame

	var dock := title.get_node_or_null("World3D/MaintenanceDock") as Node3D
	var biped := title.get_node_or_null("World3D/ShowcaseATs/ShowcaseBipedAT") as Node3D
	var quad := title.get_node_or_null("World3D/ShowcaseATs/ShowcaseQuadAT") as Node3D
	var robot_arms_root := title.get_node_or_null("World3D/RobotArms") as Node3D
	var cam := title.get_node_or_null("World3D/TitleCamera") as Camera3D
	check.call(dock != null, "TitleScreen has 3D live MaintenanceDock backdrop")
	check.call(biped != null and quad != null, "TitleScreen has both showcase mechs (Biped + Quad)")
	check.call(robot_arms_root != null and title.get_robot_arms().size() == 3, "TitleScreen has World3D/RobotArms with 3 MaintenanceRobotArm instances")
	check.call(cam != null and cam.current, "TitleScreen has active TitleCamera")
	check.call(title.get_settings_ui() != null, "TitleScreen instantiates SettingsUI")

	# Verify TitleScreen audio bus routing (HangarAmbientPlayer -> Ambient, RobotArm ArcAudioPlayer -> SFX)
	var hangar_ambient := title.get_node_or_null("HangarAmbientPlayer") as AudioStreamPlayer
	check.call(hangar_ambient != null and hangar_ambient.bus == &"Ambient", "TitleScreen HangarAmbientPlayer routes to Ambient bus")
	var arms_routed_sfx: bool = true
	for arm: MaintenanceRobotArm in title.get_robot_arms():
		var arc_audio := arm.get_node_or_null("BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip/ArcAudioPlayer") as AudioStreamPlayer3D
		if arc_audio == null or arc_audio.bus != &"SFX":
			arms_routed_sfx = false
	check.call(arms_routed_sfx, "All MaintenanceRobotArm ArcAudioPlayer nodes route to SFX bus")

	# ESC opens and closes SettingsUI
	check.call(not title.is_settings_open(), "SettingsUI starts closed on TitleScreen")
	title._unhandled_input(_make_key_event(KEY_ESCAPE))
	check.call(title.is_settings_open(), "ESC opens SettingsUI on TitleScreen")
	var settings_ui := title.get_settings_ui()
	if settings_ui != null:
		settings_ui._unhandled_input(_make_key_event(KEY_ESCAPE))
	check.call(not title.is_settings_open(), "ESC closes SettingsUI on TitleScreen")

	# Controls Guide opens and closes
	await tree.process_frame
	title.open_controls_guide()
	check.call(title.is_controls_guide_open(), "Controls Guide opens")
	title._unhandled_input(_make_key_event(KEY_ESCAPE))
	check.call(not title.is_controls_guide_open(), "ESC closes Controls Guide")

	# start_sortie sets pending_open_loadout_on_match_start
	sm.set("pending_open_loadout_on_match_start", false)
	title.start_sortie()
	check.call(bool(sm.get("pending_open_loadout_on_match_start")) == true, "start_sortie sets pending_open_loadout_on_match_start = true")

	# Clean up both title and any deferred scene change triggered by start_sortie
	title.queue_free()
	await tree.process_frame
	await tree.process_frame
	if tree.current_scene != null and is_instance_valid(tree.current_scene):
		tree.current_scene.queue_free()
		tree.current_scene = null
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame


func test_main_esc_pause_loadout_priority_and_match_result_return(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	var sm: Node = sm_ctx["node"]
	await tree.process_frame

	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for settings/pause integration test")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	# 1. pending_open_loadout_on_match_start = true auto-opens Loadout menu on Main._ready()
	sm.set("pending_open_loadout_on_match_start", true)
	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.physics_frame

	check.call(bool(main.call("is_loadout_menu_open")) == true, "pending_open_loadout_on_match_start auto-opens Loadout menu in Main._ready()")
	check.call(bool(sm.get("pending_open_loadout_on_match_start")) == false, "Main._ready() consumes pending_open_loadout_on_match_start flag")

	# 2. Loadout menu open takes priority on ESC (does NOT open SettingsUI or pause)
	main._unhandled_input(_make_key_event(KEY_ESCAPE))
	check.call(bool(main.call("is_settings_menu_open")) == false, "ESC does not open SettingsUI while Loadout menu is open")
	check.call(not tree.paused, "SceneTree stays unpaused when ESC is pressed with Loadout menu open")

	# Close loadout menu, then ESC opens SettingsUI and pauses SceneTree
	main.call("close_loadout_menu")
	check.call(bool(main.call("is_loadout_menu_open")) == false, "Loadout menu closes cleanly")

	main._unhandled_input(_make_key_event(KEY_ESCAPE))
	check.call(bool(main.call("is_settings_menu_open")) == true, "ESC opens SettingsUI in Main")
	check.call(tree.paused == true, "Opening SettingsUI in Main sets SceneTree.paused = true")

	# ESC inside SettingsUI closes menu and resumes SceneTree.paused = false
	var settings_ui: Control = main.call("get_settings_ui") as Control
	check.call(settings_ui != null, "Main exposes SettingsUI via get_settings_ui()")
	if settings_ui != null:
		settings_ui._unhandled_input(_make_key_event(KEY_ESCAPE))
	check.call(bool(main.call("is_settings_menu_open")) == false, "ESC closes SettingsUI in Main")
	check.call(tree.paused == false, "Closing SettingsUI resumes SceneTree.paused = false")

	# 3. MatchResultUI Return to Title button + confirm dialog emits return_to_title_requested
	var result_ui_packed := ResourceLoader.load(MATCH_RESULT_UI_SCENE_PATH) as PackedScene
	check.call(result_ui_packed != null, "MatchResultUI.tscn loads")
	if result_ui_packed != null:
		var result_ui := result_ui_packed.instantiate() as MatchResultUI
		tree.root.add_child(result_ui)
		await tree.process_frame
		result_ui.show_result(0, "CORE_DESTROYED", {})
		var return_title_btn := result_ui.get_node_or_null("CenterPanel/Margin/MainVBox/ReturnTitleButton") as Button
		var confirm_yes_btn := result_ui.get_node_or_null("ConfirmOverlay/ConfirmPanel/ConfirmMargin/ConfirmVBox/ButtonRow/ConfirmYesButton") as Button
		check.call(return_title_btn != null, "MatchResultUI has ReturnTitleButton")
		check.call(confirm_yes_btn != null, "MatchResultUI has ConfirmYesButton in ConfirmOverlay")
		var emitted: Array[int] = [0]
		result_ui.return_to_title_requested.connect(func() -> void: emitted[0] += 1)
		if return_title_btn != null and confirm_yes_btn != null:
			return_title_btn.pressed.emit()
			check.call(result_ui.is_confirm_overlay_visible(), "Clicking ReturnTitleButton opens ConfirmOverlay in MatchResultUI")
			confirm_yes_btn.pressed.emit()
			check.call(emitted[0] == 1, "Confirming Return to Title in MatchResultUI emits return_to_title_requested")
		result_ui.queue_free()

	tree.paused = false
	main.queue_free()
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame


func test_title_screen_robot_arms_welding_and_camera_bounds(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	var sm: Node = sm_ctx["node"]
	await tree.process_frame

	var packed := ResourceLoader.load(TITLE_SCREEN_SCENE_PATH) as PackedScene
	check.call(packed != null, "TitleScreen.tscn loads for dock & robot arm verification")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	var title := packed.instantiate() as TitleScreen
	check.call(title != null, "TitleScreen instantiates cleanly for dock verification")
	if title == null:
		_release_settings_manager(sm_ctx)
		return

	tree.root.add_child(title)
	await tree.process_frame

	var arms: Array[MaintenanceRobotArm] = title.get_robot_arms()
	check.call(arms.size() == 3, "TitleScreen exposes all 3 MaintenanceRobotArm instances via get_robot_arms()")

	var all_have_targets: bool = true
	var initial_welding_count: int = 0
	for arm in arms:
		if arm == null or arm.weld_targets.size() < 3:
			all_have_targets = false
		if arm != null and arm.is_welding():
			initial_welding_count += 1
	check.call(all_have_targets, "All 3 MaintenanceRobotArm instances have configured weld_targets")
	check.call(initial_welding_count >= 1, "At least one MaintenanceRobotArm is actively welding immediately on launch")

	# Step _process across a full welding cycle and verify every arm reaches WELDING with sparks & arc light
	var saw_welding: Array[bool] = [false, false, false]
	var saw_sparks: Array[bool] = [false, false, false]
	var saw_arc_light: Array[bool] = [false, false, false]
	for _step in range(120):
		var dt := 0.06
		for i in range(arms.size()):
			var arm: MaintenanceRobotArm = arms[i]
			arm._process(dt)
			if arm.is_welding():
				saw_welding[i] = true
				var sparks := arm.get_spark_emitter()
				var light := arm.get_arc_light()
				if sparks != null and sparks.emitting:
					saw_sparks[i] = true
				if light != null and light.light_energy > 0.0:
					saw_arc_light[i] = true

	var all_welded: bool = true
	var all_sparked: bool = true
	var all_lit: bool = true
	for i in range(arms.size()):
		all_welded = all_welded and saw_welding[i]
		all_sparked = all_sparked and saw_sparks[i]
		all_lit = all_lit and saw_arc_light[i]
	check.call(all_welded, "All 3 MaintenanceRobotArm instances enter WELDING state during cycle")
	check.call(all_sparked, "All 3 MaintenanceRobotArm SparkParticles emit while welding")
	check.call(all_lit, "All 3 MaintenanceRobotArm ArcLight have light_energy > 0.0 while welding")

	# Verify camera remains strictly inside safe hangar clearance volume over a full reciprocating pan cycle
	var cam := title.get_node_or_null("World3D/TitleCamera") as Camera3D
	check.call(cam != null, "TitleCamera exists for pan bounds verification")
	if cam != null:
		var pan_period: float = TAU / maxf(title.pan_cycle_speed, 0.01)
		var steps: int = 120
		var dt_pan: float = (pan_period * 1.1) / float(steps)
		var within_bounds: bool = true
		var min_x: float = INF
		var max_x: float = -INF
		for _i in range(steps):
			title._process(dt_pan)
			var p: Vector3 = cam.global_position
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
			if p.x < -3.5 or p.x > 6.5 or p.y < 1.5 or p.y > 4.5 or p.z < 4.5 or p.z > 9.5:
				within_bounds = false
		check.call(within_bounds, "TitleCamera stays inside safe hangar clearance volume X[-3.5,6.5] Y[1.5,4.5] Z[4.5,9.5] over full pan cycle")
		check.call((max_x - min_x) > 1.0, "TitleCamera smoothly pans across front arc")

	# Verify SettingsManager.apply_graphics_quality works cleanly with MaintenanceDock
	sm.call("set_graphics_quality", 2, false)
	sm.call("apply_graphics_quality", title)
	var dock_env := title.get_node_or_null("World3D/MaintenanceDock/Lighting/WorldEnvironment") as WorldEnvironment
	check.call(dock_env != null and dock_env.environment != null and dock_env.environment.glow_enabled, "SettingsManager.apply_graphics_quality applies cleanly to MaintenanceDock WorldEnvironment")

	title.queue_free()
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame


func test_procedural_hangar_and_welding_sfx(check: Callable) -> void:
	var hangar_wav: AudioStreamWAV = ProceduralSfxFactory.create_hangar_ambient()
	check.call(hangar_wav != null, "ProceduralSfxFactory.create_hangar_ambient() returns an AudioStreamWAV")
	if hangar_wav != null:
		check.call(hangar_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "Hangar ambient WAV has LOOP_FORWARD enabled")
		check.call(hangar_wav.data.size() > 0 and hangar_wav.loop_end > 0, "Hangar ambient WAV has non-empty PCM data and valid loop_end")

	var weld_wav: AudioStreamWAV = ProceduralSfxFactory.create_welding_arc()
	check.call(weld_wav != null, "ProceduralSfxFactory.create_welding_arc() returns an AudioStreamWAV")
	if weld_wav != null:
		check.call(weld_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "Welding arc WAV has LOOP_FORWARD enabled")
		check.call(weld_wav.data.size() > 0 and weld_wav.loop_end > 0, "Welding arc WAV has non-empty PCM data and valid loop_end")
