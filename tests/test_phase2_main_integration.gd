extends RefCounted

const MAIN_SCENE_PATH := "res://scenes/Main.tscn"


func test_main_loads_phase2_hud_loadout_and_supply_zone(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var hud := main.get_combat_hud() as CombatHUD
	check.call(hud != null, "Main instantiates CombatHUD")
	if hud != null:
		var part_widget := hud.get_part_status_widget()
		check.call(part_widget != null, "CombatHUD embeds PartStatusWidget")

	var loadout_ui := main.get_loadout_ui() as LoadoutSelectUI
	check.call(loadout_ui != null, "Main embeds LoadoutSelectUI")
	if loadout_ui != null:
		check.call(not loadout_ui.is_menu_open(), "LoadoutSelectUI starts hidden")
		check.call(loadout_ui.get_presets_count() >= 3, "LoadoutSelectUI loaded at least 3 role presets")

	var test_field := main.get_node_or_null("TestField")
	check.call(test_field != null, "Main spawns TestField")
	if test_field != null:
		var supply_zone: Node = null
		if test_field.has_method("get_primary_supply_zone"):
			supply_zone = test_field.call("get_primary_supply_zone") as Node
		check.call(supply_zone != null, "TestField contains friendly SupplyRepairZone")

	check.call(main.get_active_mech() != null, "Main spawns initial active mech")
	check.call(main.get_current_role_id() == "assault", "Initial deployed role is assault")

	main.queue_free()
	await tree.process_frame


func test_main_switches_all_three_roles_and_updates_hud_parts(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for role switch test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var loadout_ui := main.get_loadout_ui() as LoadoutSelectUI
	var hud := main.get_combat_hud() as CombatHUD
	check.call(loadout_ui != null and hud != null, "LoadoutSelectUI and CombatHUD available")
	if loadout_ui == null or hud == null:
		main.queue_free()
		await tree.process_frame
		return

	# Switch via LoadoutSelectUI to heavy
	main.open_loadout_menu()
	check.call(loadout_ui.is_menu_open(), "open_loadout_menu opens LoadoutSelectUI")
	loadout_ui.select_role("heavy")
	loadout_ui.request_deploy()
	await tree.process_frame
	check.call(main.get_current_role_id() == "heavy", "Deploying heavy updates current_role_id to heavy")
	check.call(main.get_active_mech() != null, "Heavy mech spawned")
	check.call(not loadout_ui.is_menu_open(), "LoadoutSelectUI closes after deploy")

	# Switch via deploy_loadout to support
	var deployed_support: bool = main.deploy_loadout("support", "smg", false)
	await tree.process_frame
	check.call(deployed_support, "deploy_loadout('support', 'smg') succeeds")
	check.call(main.get_current_role_id() == "support", "Current role is support")
	check.call(main.get_current_weapon_id() == "smg", "Current weapon is smg")

	# Switch back to assault
	var deployed_assault: bool = main.deploy_loadout("assault", "auto_cannon", false)
	await tree.process_frame
	check.call(deployed_assault, "deploy_loadout('assault', 'auto_cannon') succeeds")
	check.call(main.get_current_role_id() == "assault", "Current role is assault")
	check.call(main.get_current_weapon_id() == "auto_cannon", "Current weapon is auto_cannon")

	# Verify CombatHUD.bind_part_damage_component updates PartStatusWidget
	var part_comp := PartDamageComponent.new()
	part_comp.configure_max_hp(200.0, 100.0, 100.0, true)
	main.add_child(part_comp)
	hud.bind_part_damage_component(part_comp)

	part_comp.apply_damage("legs", 100.0)
	var part_widget := hud.get_part_status_widget()
	check.call(part_widget != null and part_widget.is_part_broken("legs"), "HUD PartStatusWidget reflects broken legs from PartDamageComponent")

	part_comp.repair_part("legs", 50.0)
	check.call(part_widget != null and not part_widget.is_part_broken("legs"), "HUD PartStatusWidget clears broken legs after repair")
	check.call(part_widget != null and is_equal_approx(part_widget.get_part_ratio("legs"), 0.5), "HUD PartStatusWidget reflects 50% legs HP")

	# Verify SupplyRepairZone signal wiring updates HUD supply status
	var test_field := main.get_node_or_null("TestField")
	if test_field != null and test_field.has_method("get_primary_supply_zone"):
		var zone := test_field.call("get_primary_supply_zone") as SupplyRepairZone
		var mech := main.get_active_mech() as Node
		if zone != null and mech != null:
			zone.mech_entered_zone.emit(mech)
			check.call(part_widget != null and part_widget.is_supply_active(), "SupplyRepairZone entry activates HUD supply status")
			zone.mech_exited_zone.emit(mech)
			check.call(part_widget != null and not part_widget.is_supply_active(), "SupplyRepairZone exit deactivates HUD supply status")

	main.queue_free()
	await tree.process_frame
