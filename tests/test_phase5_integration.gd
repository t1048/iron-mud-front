extends RefCounted

const MAIN_SCENE_PATH := "res://scenes/Main.tscn"


func test_main_audio_manager_ambience_roller_radio_and_alarms(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for Phase 5 integration test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.physics_frame

	var audio_mgr := main.get_audio_manager() as AudioManager
	check.call(audio_mgr != null, "Main exposes active AudioManager via get_audio_manager()")
	if audio_mgr == null:
		main.queue_free()
		await tree.process_frame
		return

	check.call(audio_mgr.is_in_group("audio_manager"), "AudioManager is registered in group 'audio_manager'")
	check.call(audio_mgr.is_ambience_playing(), "Battlefield ambience starts automatically on Main._ready()")

	# Radio command triggers radio_chirp
	var radio_before: int = int(audio_mgr.get_play_counts().get("radio_chirp", 0))
	var order: Dictionary = main.issue_player_radio_command("ATTACK")
	check.call(not order.is_empty(), "Player radio command ATTACK succeeds")
	var radio_after: int = int(audio_mgr.get_play_counts().get("radio_chirp", 0))
	check.call(radio_after == radio_before + 1, "Radio command triggers AudioManager.play_radio_chirp()")

	# Part break and mech destruction trigger cockpit alarms
	var mech: CharacterBody3D = main.get_active_mech()
	check.call(mech != null, "Active player mech is spawned")
	if mech != null:
		var part_comp: Node = mech.call("get_part_damage_component") as Node if mech.has_method("get_part_damage_component") else mech.get_node_or_null("PartDamageComponent")
		check.call(part_comp != null, "Active mech has PartDamageComponent")
		if part_comp != null:
			var alarm_before: int = int(audio_mgr.get_play_counts().get("alarm", 0))
			part_comp.call("apply_damage", "legs", 9999.0)
			var alarm_after_break: int = int(audio_mgr.get_play_counts().get("alarm", 0))
			check.call(alarm_after_break >= alarm_before + 1, "Breaking player mech legs triggers AudioManager.play_alarm()")

			part_comp.call("apply_damage", "torso", 9999.0)
			var alarm_after_destroy: int = int(audio_mgr.get_play_counts().get("alarm", 0))
			check.call(alarm_after_destroy >= alarm_after_break + 1, "Destroying player mech torso triggers critical alarm")
			main.close_loadout_menu()

	# Redeploy fresh mech and drive forward to verify roller audio updates during physics ticks
	var redeployed: bool = main.deploy_loadout("assault", "heavy_mg", false)
	check.call(redeployed, "Redeploy assault/heavy_mg succeeds")
	await tree.process_frame
	var fresh_mech: CharacterBody3D = main.get_active_mech()
	if fresh_mech != null:
		for _i in range(18):
			var st := MechInputState.new()
			st.move_dir = Vector2(0.0, 1.0)
			fresh_mech.call("apply_input", st, 1.0 / 60.0)
			await tree.physics_frame
		var roller_starts: int = int(audio_mgr.get_play_counts().get("roller_start", 0))
		check.call(roller_starts >= 1 or audio_mgr.is_roller_playing(), "Driving grounded player mech activates roller loop audio (starts=%d)" % roller_starts)

		# Firing triggers gunshot + shell_clink via WeaponController -> 'audio_manager' group
		var gunshot_before: int = int(audio_mgr.get_play_counts().get("gunshot", 0))
		var clink_before: int = int(audio_mgr.get_play_counts().get("shell_clink", 0))
		var fire_state := MechInputState.new()
		fire_state.fire_pressed = true
		fire_state.aim_world_point = fresh_mech.global_position + Vector3(0.0, 1.5, -50.0)
		fire_state.has_aim_point = true
		fresh_mech.call("apply_input", fire_state, 1.0 / 60.0)
		await tree.physics_frame
		var gunshot_after: int = int(audio_mgr.get_play_counts().get("gunshot", 0))
		var clink_after: int = int(audio_mgr.get_play_counts().get("shell_clink", 0))
		check.call(gunshot_after > gunshot_before, "Firing player weapon triggers AudioManager.play_gunshot() (before=%d, after=%d)" % [gunshot_before, gunshot_after])
		check.call(clink_after > clink_before, "Firing player weapon triggers AudioManager.play_shell_clink() (before=%d, after=%d)" % [clink_before, clink_after])

	main.queue_free()
	await tree.process_frame


func test_main_deploy_reverse_joint_recon_and_hotkey_4(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for reverse-joint recon test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var loadout_ui := main.get_loadout_ui() as LoadoutSelectUI
	check.call(loadout_ui != null, "LoadoutSelectUI present in Main")
	if loadout_ui != null:
		check.call(loadout_ui.get_presets_count() == 6, "Main loads 6 role presets including recon, striker, and vanguard")
		main.open_loadout_menu()
		var key_4 := InputEventKey.new()
		key_4.keycode = KEY_4
		key_4.pressed = true
		loadout_ui._unhandled_input(key_4)
		check.call(loadout_ui.get_selected_role_id() == "recon", "Hotkey 4 selects 4th preset ('recon')")
		main.close_loadout_menu()

	var deployed: bool = main.deploy_loadout("recon", "smg", false)
	await tree.process_frame
	check.call(deployed, "Main.deploy_loadout('recon', 'smg') succeeds")
	check.call(main.get_current_role_id() == "recon", "Current role_id updated to 'recon'")
	check.call(main.get_current_weapon_id() == "smg", "Current weapon_id updated to 'smg'")

	var mech: CharacterBody3D = main.get_active_mech()
	check.call(mech != null and mech is ReverseJointBipedMech, "Deployed 'recon' mech is a ReverseJointBipedMech instance")

	main.queue_free()
	await tree.process_frame
