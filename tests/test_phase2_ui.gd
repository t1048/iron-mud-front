extends RefCounted

const LOADOUT_UI_SCENE_PATH := "res://scenes/ui/LoadoutSelectUI.tscn"
const PART_WIDGET_SCENE_PATH := "res://scenes/ui/PartStatusWidget.tscn"


func test_loadout_select_ui_instantiates_switches_and_deploys(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(LOADOUT_UI_SCENE_PATH) as PackedScene
	check.call(packed != null, "LoadoutSelectUI.tscn loads")
	if packed == null:
		return

	var ui := packed.instantiate() as LoadoutSelectUI
	check.call(ui != null, "LoadoutSelectUI instantiates as LoadoutSelectUI")
	if ui == null:
		return

	tree.root.add_child(ui)
	await tree.process_frame

	check.call(ui.get_presets_count() == 5, "Default presets contain 5 roles (assault, heavy, support, striker, vanguard)")

	ui.open_menu("heavy")
	check.call(ui.is_menu_open(), "open_menu makes LoadoutSelectUI visible")
	check.call(ui.get_selected_role_id() == "heavy", "open_menu('heavy') selects heavy role")
	check.call(ui.get_selected_weapon_id() == "smoothbore_cannon", "Heavy role defaults to smoothbore_cannon")

	ui.select_role("support")
	check.call(ui.get_selected_role_id() == "support", "select_role('support') updates selected role")
	check.call(ui.get_selected_weapon_id() == "smg", "Support role defaults to smg")

	ui.select_weapon("heavy_mg")
	check.call(ui.get_selected_weapon_id() == "heavy_mg", "select_weapon('heavy_mg') updates selected weapon")

	# Verify Q (4) & X (4) gadget selection and role-switch default X behavior
	check.call(ui.get_selected_x_gadget_id() == GadgetLoadoutComponent.GADGET_SMOKE, "Support role defaults X-slot to smoke")
	ui.select_role("assault")
	check.call(ui.get_selected_x_gadget_id() == GadgetLoadoutComponent.GADGET_FLARE, "Switching to assault updates default X-slot to flare")
	ui.select_role("heavy")
	check.call(ui.get_selected_x_gadget_id() == GadgetLoadoutComponent.GADGET_AMMO_PACK, "Switching to heavy updates default X-slot to ammo_pack")
	ui.select_x_gadget(GadgetLoadoutComponent.GADGET_RECON_SENSOR)
	check.call(ui.get_selected_x_gadget_id() == GadgetLoadoutComponent.GADGET_RECON_SENSOR, "select_x_gadget('recon_sensor') updates X-slot")
	ui.select_role("support")
	check.call(ui.get_selected_x_gadget_id() == GadgetLoadoutComponent.GADGET_RECON_SENSOR, "Explicit X-slot selection persists across role switch")
	ui.select_weapon("heavy_mg")
	ui.select_gadget(GadgetLoadoutComponent.GADGET_JAVELIN)
	check.call(ui.get_selected_q_gadget_id() == GadgetLoadoutComponent.GADGET_JAVELIN, "select_gadget('javelin') updates Q-slot")

	var emitted: Array = []
	ui.deploy_requested.connect(func(role_id: String, weapon_id: String) -> void:
		emitted.append({"role_id": role_id, "weapon_id": weapon_id})
	)
	var emitted_full: Array = []
	ui.loadout_deployed.connect(func(role_id: String, weapon_id: String, q_id: String, x_id: String) -> void:
		emitted_full.append({"role_id": role_id, "weapon_id": weapon_id, "q_id": q_id, "x_id": x_id})
	)

	ui.request_deploy()
	check.call(emitted.size() == 1, "request_deploy emits deploy_requested once")
	check.call(emitted_full.size() == 1, "request_deploy emits loadout_deployed once")
	if emitted.size() == 1:
		var payload: Dictionary = emitted[0]
		check.call(str(payload.get("role_id", "")) == "support", "deploy_requested role_id matches 'support'")
		check.call(str(payload.get("weapon_id", "")) == "heavy_mg", "deploy_requested weapon_id matches 'heavy_mg'")
	if emitted_full.size() == 1:
		var full_payload: Dictionary = emitted_full[0]
		check.call(str(full_payload.get("q_id", "")) == GadgetLoadoutComponent.GADGET_JAVELIN, "loadout_deployed q_gadget_id matches 'javelin'")
		check.call(str(full_payload.get("x_id", "")) == GadgetLoadoutComponent.GADGET_RECON_SENSOR, "loadout_deployed x_gadget_id matches 'recon_sensor'")
	check.call(not ui.is_menu_open(), "request_deploy closes menu overlay")

	ui.open_menu("assault")
	var closed_flags: Array = []
	ui.menu_closed.connect(func() -> void:
		closed_flags.append(true)
	)
	ui.close_menu()
	check.call(not ui.is_menu_open(), "close_menu hides LoadoutSelectUI")
	check.call(closed_flags.size() == 1, "close_menu emits menu_closed")

	ui.queue_free()
	await tree.process_frame


func test_loadout_select_ui_hotkeys_and_custom_presets(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(LOADOUT_UI_SCENE_PATH) as PackedScene
	check.call(packed != null, "LoadoutSelectUI.tscn loads for hotkey test")
	if packed == null:
		return

	var ui := packed.instantiate() as LoadoutSelectUI
	tree.root.add_child(ui)
	await tree.process_frame

	var custom_presets: Array = [
		{
			"role_id": "assault",
			"display_name": "突撃 (TEST)",
			"default_weapon_id": "heavy_mg",
			"weapons": [
				{"weapon_id": "heavy_mg", "display_name": "Heavy MG"},
				{"weapon_id": "auto_cannon", "display_name": "Auto Cannon"},
			],
		},
		{
			"role_id": "heavy",
			"display_name": "重火力 (TEST)",
			"default_weapon_id": "smoothbore_cannon",
			"weapons": [
				{"weapon_id": "smoothbore_cannon", "display_name": "Smoothbore"},
			],
		},
		{
			"role_id": "support",
			"display_name": "支援 (TEST)",
			"default_weapon_id": "smg",
			"weapons": [
				{"weapon_id": "smg", "display_name": "SMG"},
			],
		},
	]
	ui.set_presets(custom_presets)
	ui.open_menu("assault")
	check.call(ui.get_selected_role_id() == "assault", "set_presets keeps assault selected")

	var emitted: Array = []
	ui.deploy_requested.connect(func(role_id: String, weapon_id: String) -> void:
		emitted.append({"role_id": role_id, "weapon_id": weapon_id})
	)

	var key_2 := InputEventKey.new()
	key_2.keycode = KEY_2
	key_2.pressed = true
	ui._unhandled_input(key_2)
	check.call(ui.get_selected_role_id() == "heavy", "Hotkey 2 switches to heavy preset")

	var key_3 := InputEventKey.new()
	key_3.keycode = KEY_3
	key_3.pressed = true
	ui._unhandled_input(key_3)
	check.call(ui.get_selected_role_id() == "support", "Hotkey 3 switches to support preset")

	var key_enter := InputEventKey.new()
	key_enter.keycode = KEY_ENTER
	key_enter.pressed = true
	ui._unhandled_input(key_enter)
	check.call(emitted.size() == 1, "Enter hotkey triggers deploy_requested")
	if emitted.size() == 1:
		var payload: Dictionary = emitted[0]
		check.call(str(payload.get("role_id", "")) == "support", "Enter deploys selected support role")
		check.call(str(payload.get("weapon_id", "")) == "smg", "Enter deploys default smg weapon")

	ui.open_menu("assault")
	var key_esc := InputEventKey.new()
	key_esc.keycode = KEY_ESCAPE
	key_esc.pressed = true
	ui._unhandled_input(key_esc)
	check.call(not ui.is_menu_open(), "Escape hotkey closes menu")

	ui.queue_free()
	await tree.process_frame


func test_loadout_select_ui_fits_within_1280x720_frame(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(LOADOUT_UI_SCENE_PATH) as PackedScene
	check.call(packed != null, "LoadoutSelectUI.tscn loads for layout bounds test")
	if packed == null:
		return

	var host := Control.new()
	host.size = Vector2(1280.0, 720.0)
	tree.root.add_child(host)

	var ui := packed.instantiate() as LoadoutSelectUI
	host.add_child(ui)
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await tree.process_frame

	# Load realistic 4-role presets + spawn points (densest state)
	var presets: Array = []
	for p in [
		"res://data/mechs/assault_preset.tres",
		"res://data/mechs/heavy_preset.tres",
		"res://data/mechs/support_preset.tres",
		"res://data/mechs/recon_preset.tres",
	]:
		if ResourceLoader.exists(p):
			presets.append(ResourceLoader.load(p))
	if not presets.is_empty():
		ui.set_presets(presets)
	ui.set_spawn_points([
		{"id": "BASE", "label": "味方本拠点 (BASE)", "is_base": true},
		{"id": "A", "label": "プラントA", "is_base": false},
		{"id": "B", "label": "プラントB", "is_base": false},
	])
	ui.open_menu("support")
	await tree.process_frame
	await tree.process_frame

	var center_panel := ui.get_node_or_null("CenterPanel") as Control
	var margin := ui.get_node_or_null("CenterPanel/Margin") as Control
	var main_vbox := ui.get_node_or_null("CenterPanel/Margin/MainVBox") as Control
	check.call(center_panel != null and margin != null and main_vbox != null, "LoadoutSelectUI core layout nodes exist")
	if center_panel == null or margin == null or main_vbox == null:
		host.queue_free()
		await tree.process_frame
		return

	var root_rect := Rect2(Vector2.ZERO, Vector2(1280.0, 720.0))
	var panel_rect := center_panel.get_global_rect()
	check.call(
		root_rect.encloses(panel_rect.grow(-0.5)),
		"CenterPanel fits within 1280x720 viewport (got %s)" % [panel_rect]
	)

	var main_min := main_vbox.get_combined_minimum_size()
	check.call(
		main_min.x <= margin.size.x + 1.0 and main_min.y <= margin.size.y + 1.0,
		"MainVBox minimum size (%s) fits inside CenterPanel/Margin (%s)" % [main_min, margin.size]
	)

	var sub_panels: Array[Dictionary] = [
		{
			"name": "RoleInfoPanel",
			"panel": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel") as Control,
			"margin": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin") as Control,
			"vbox": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/RoleInfoPanel/InfoMargin/InfoVBox") as Control,
		},
		{
			"name": "AssemblyPanel",
			"panel": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/AssemblyPanel") as Control,
			"margin": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/AssemblyPanel/AssemblyMargin") as Control,
			"vbox": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/AssemblyPanel/AssemblyMargin/AssemblyVBox") as Control,
		},
		{
			"name": "GadgetPanel",
			"panel": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel") as Control,
			"margin": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel/GadgetMargin") as Control,
			"vbox": ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/GadgetPanel/GadgetMargin/GadgetVBox") as Control,
		},
	]
	for entry in sub_panels:
		var pname: String = str(entry["name"])
		var pctrl: Control = entry["panel"] as Control
		var mctrl: Control = entry["margin"] as Control
		var vctrl: Control = entry["vbox"] as Control
		check.call(pctrl != null and mctrl != null and vctrl != null, "%s layout nodes exist" % pname)
		if pctrl == null or mctrl == null or vctrl == null:
			continue
		var vmin := vctrl.get_combined_minimum_size()
		check.call(
			vmin.x <= mctrl.size.x + 1.0 and vmin.y <= mctrl.size.y + 1.0,
			"%s content min size (%s) fits inside its margin (%s)" % [pname, vmin, mctrl.size]
		)
		check.call(
			panel_rect.encloses(pctrl.get_global_rect().grow(-0.5)),
			"%s rect (%s) stays inside CenterPanel (%s)" % [pname, pctrl.get_global_rect(), panel_rect]
		)

	var deploy_btn := ui.get_node_or_null("CenterPanel/Margin/MainVBox/FooterBar/DeployButton") as Control
	var cancel_btn := ui.get_node_or_null("CenterPanel/Margin/MainVBox/FooterBar/CancelButton") as Control
	if deploy_btn != null and cancel_btn != null:
		check.call(
			panel_rect.encloses(deploy_btn.get_global_rect().grow(-0.5)),
			"DeployButton stays inside CenterPanel"
		)
		check.call(
			panel_rect.encloses(cancel_btn.get_global_rect().grow(-0.5)),
			"CancelButton stays inside CenterPanel"
		)

	# Verify all roles fit cleanly at 1280x720
	for role_id in ["assault", "heavy", "support", "recon", "striker", "vanguard"]:
		ui.select_role(role_id)
		await tree.process_frame
		var cur_min := main_vbox.get_combined_minimum_size()
		check.call(
			cur_min.x <= margin.size.x + 1.0 and cur_min.y <= margin.size.y + 1.0,
			"Role '%s' fits inside CenterPanel/Margin (%s <= %s)" % [role_id, cur_min, margin.size]
		)

	# Verify anchor-based resize scaling at 1920x1080
	host.size = Vector2(1920.0, 1080.0)
	await tree.process_frame
	var wide_panel_rect := center_panel.get_global_rect()
	check.call(
		is_equal_approx(wide_panel_rect.size.x, 1920.0 - 48.0) and is_equal_approx(wide_panel_rect.size.y, 1080.0 - 36.0),
		"CenterPanel scales with viewport anchors at 1920x1080 (got %s)" % [wide_panel_rect.size]
	)

	host.queue_free()
	await tree.process_frame


func test_part_status_widget_instantiates_and_updates_states(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(PART_WIDGET_SCENE_PATH) as PackedScene
	check.call(packed != null, "PartStatusWidget.tscn loads")
	if packed == null:
		return

	var widget := packed.instantiate() as PartStatusWidget
	check.call(widget != null, "PartStatusWidget instantiates as PartStatusWidget")
	if widget == null:
		return

	tree.root.add_child(widget)
	await tree.process_frame

	# Healthy state
	widget.update_part_status("torso", 300.0, 300.0, false)
	check.call(is_equal_approx(widget.get_part_ratio("torso"), 1.0), "Torso ratio is 1.0 at full HP")
	check.call(not widget.is_part_broken("torso"), "Torso is not broken at full HP")

	# Damaged (amber) state
	widget.update_part_status("legs", 90.0, 180.0, false)
	check.call(is_equal_approx(widget.get_part_ratio("legs"), 0.5), "Legs ratio is 0.5 at half HP")
	check.call(not widget.is_part_broken("legs"), "Legs is not broken at half HP")

	# Broken (red warning) state
	widget.update_part_status("arms", 0.0, 160.0, true)
	check.call(is_equal_approx(widget.get_part_ratio("arms"), 0.0), "Arms ratio is 0.0 when broken")
	check.call(widget.is_part_broken("arms"), "Arms is marked broken")

	var arms_value_label := widget.get_node_or_null("Panel/VBox/ArmsRow/Header/PartValueLabel") as Label
	check.call(arms_value_label != null, "Arms PartValueLabel exists")
	if arms_value_label != null:
		check.call(arms_value_label.text.contains("BROKEN"), "Arms label shows BROKEN warning")

	# Repaired recovery
	widget.update_part_status("arms", 80.0, 160.0, false)
	check.call(not widget.is_part_broken("arms"), "Arms broken flag clears after repair")
	if arms_value_label != null:
		check.call(arms_value_label.text == "50%", "Arms label updates to 50% after repair")

	# Unknown part name ignored gracefully
	widget.update_part_status("unknown_part", 10.0, 100.0, false)
	check.call(is_equal_approx(widget.get_part_ratio("unknown_part"), 0.0), "Unknown part name handled safely")

	# Supply / repair zone indicator
	widget.set_supply_status("REPAIR & RESUPPLY ACTIVE", true)
	check.call(widget.is_supply_active(), "Supply indicator reports active")
	check.call(widget.get_supply_text() == "REPAIR & RESUPPLY ACTIVE", "Supply text stored accurately")
	var supply_label := widget.get_node_or_null("Panel/VBox/SupplyStatusLabel") as Label
	check.call(supply_label != null and supply_label.visible, "SupplyStatusLabel becomes visible when active")

	widget.set_supply_status("", false)
	check.call(not widget.is_supply_active(), "Supply indicator reports inactive")
	if supply_label != null:
		check.call(not supply_label.visible, "SupplyStatusLabel hides when inactive with empty text")

	widget.queue_free()
	await tree.process_frame
