extends RefCounted

const MAIN_SCENE_PATH := "res://scenes/Main.tscn"


func test_main_phase4_5v5_squads_ai_step_and_minimap(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for Phase 4 5vs5 test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var roster := main.get_squad_roster() as SquadRosterManager
	var radio := main.get_radio_system() as RadioCommandSystem
	var player := main.get_active_mech() as CharacterBody3D
	check.call(roster != null, "Main exposes SquadRosterManager via get_squad_roster()")
	check.call(radio != null, "Main exposes RadioCommandSystem via get_radio_system()")
	check.call(player != null, "Main spawns player mech alongside 5vs5 squads")
	if roster == null or radio == null or player == null:
		main.queue_free()
		await tree.process_frame
		return

	var counts: Dictionary = roster.get_roster_counts()
	check.call(int(counts.get("friendly_ai", 0)) == 4 and int(counts.get("friendly_alive", 0)) == 4, "Main spawns 4 alive friendly AI mechs")
	check.call(int(counts.get("enemy_ai", 0)) == 5 and int(counts.get("enemy_alive", 0)) == 5, "Main spawns 5 alive enemy AI mechs")

	var all_ctrls: Array[Node] = roster.get_all_ai_controllers(-1)
	check.call(all_ctrls.size() == 9, "All 9 AI mechs have attached MechAIController instances (got %d)" % all_ctrls.size())

	# Step several physics frames so AI controllers evaluate decisions & supply MechInputState
	for _i in range(4):
		await tree.physics_frame

	var active_goals: int = 0
	for ctrl in all_ctrls:
		if ctrl != null and is_instance_valid(ctrl) and ctrl.has_method("get_current_goal"):
			var goal: String = str(ctrl.call("get_current_goal"))
			if not goal.is_empty() and goal != "IDLE":
				active_goals += 1
	check.call(active_goals == 9, "All 9 AI controllers transition to active tactical goals after physics ticks (got %d)" % active_goals)

	var minimap_units: Array[Dictionary] = roster.get_minimap_units(player)
	check.call(minimap_units.size() == 10, "get_minimap_units(player) supplies all 10 5vs5 units (1 player + 9 AI)")

	var hud := main.get_combat_hud() as CombatHUD
	check.call(hud != null and hud.get_tactical_minimap() != null, "CombatHUD TacticalMinimap is active for 5vs5 units")

	main.queue_free()
	await tree.process_frame


func test_main_phase4_radio_commands_ai_goals_and_hud_ack(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for Phase 4 radio test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var roster := main.get_squad_roster() as SquadRosterManager
	var radio := main.get_radio_system() as RadioCommandSystem
	var hud := main.get_combat_hud() as CombatHUD
	check.call(roster != null and radio != null and hud != null, "SquadRoster, RadioCommandSystem, and CombatHUD ready")
	if roster == null or radio == null or hud == null:
		main.queue_free()
		await tree.process_frame
		return

	# 1. Issue ATTACK radio command
	var attack_order: Dictionary = main.issue_player_radio_command("ATTACK")
	check.call(not attack_order.is_empty() and str(attack_order.get("command_id", "")) == "ATTACK", "issue_player_radio_command('ATTACK') succeeds")

	var log_history: Array[Dictionary] = radio.get_log_history()
	var ack_count: int = 0
	for entry in log_history:
		if bool(entry.get("is_ack", false)):
			ack_count += 1
	check.call(log_history.size() >= 2, "Radio log records command plus AI acknowledgments (count=%d)" % log_history.size())
	check.call(ack_count >= 1 and ack_count <= 2, "Radio command emits 1-2 AI acknowledgments (got %d)" % ack_count)

	if hud.has_method("get_radio_log_hud"):
		var radio_hud: Node = hud.call("get_radio_log_hud") as Node
		check.call(radio_hud != null, "CombatHUD embeds RadioLogHUD")
		if radio_hud != null and radio_hud.has_method("get_log_count"):
			check.call(int(radio_hud.call("get_log_count")) >= 2, "RadioLogHUD receives command and AI ack log entries")

	# 2. Step cooldown and issue REPAIR -> support AI goal reflects radio repair
	radio.step_time(2.0)
	var repair_order: Dictionary = main.issue_player_radio_command("REPAIR")
	check.call(not repair_order.is_empty() and str(repair_order.get("command_id", "")) == "REPAIR", "issue_player_radio_command('REPAIR') succeeds after cooldown")

	var support_goal: String = ""
	for ctrl in roster.get_all_ai_controllers(0):
		if ctrl.has_method("get_role_id") and str(ctrl.call("get_role_id")) == "support":
			if ctrl.has_method("get_current_goal"):
				support_goal = str(ctrl.call("get_current_goal"))
	check.call(support_goal.contains("REPAIR"), "Friendly support AI updates goal for REPAIR radio order (got '%s')" % support_goal)

	# 3. Step cooldown and issue REGROUP & DEFEND
	radio.step_time(2.0)
	var regroup_order: Dictionary = main.issue_player_radio_command("REGROUP")
	check.call(str(regroup_order.get("command_id", "")) == "REGROUP", "REGROUP radio command succeeds")

	radio.step_time(2.0)
	var defend_order: Dictionary = main.issue_player_radio_command("DEFEND")
	check.call(str(defend_order.get("command_id", "")) == "DEFEND", "DEFEND radio command succeeds")

	# 4. Radio commands blocked while LoadoutSelectUI is open
	radio.step_time(2.0)
	main.open_loadout_menu()
	var blocked_order: Dictionary = main.issue_player_radio_command("ATTACK")
	check.call(blocked_order.is_empty(), "Radio commands are blocked while LoadoutSelectUI is open")
	main.close_loadout_menu()

	main.queue_free()
	await tree.process_frame


func test_main_phase4_rematch_resets_squads_and_radio(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for Phase 4 rematch test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var map_node: Node3D = main.get_battlefield_map() as Node3D
	var roster := main.get_squad_roster() as SquadRosterManager
	var radio := main.get_radio_system() as RadioCommandSystem
	var result_ui := main.get_match_result_ui() as MatchResultUI
	check.call(map_node != null and roster != null and radio != null and result_ui != null, "Rematch test nodes ready")
	if map_node == null or roster == null or radio == null or result_ui == null:
		main.queue_free()
		await tree.process_frame
		return

	# Issue radio command and destroy an enemy AI mech
	main.issue_player_radio_command("ATTACK")
	check.call(not radio.get_active_order(0).is_empty(), "Active radio order exists before rematch")

	var enemies: Array[Node] = roster.get_team_mechs(1, true)
	check.call(enemies.size() == 5, "5 enemy AI mechs alive before kill")
	if not enemies.is_empty() and enemies[0].has_method("apply_part_damage"):
		enemies[0].call("apply_part_damage", "torso", 9999.0)
	check.call(int(roster.get_roster_counts()["enemy_alive"]) == 4, "Enemy alive count drops to 4 after kill")

	# End match by destroying enemy BaseCore, then request rematch
	var enemy_core := map_node.call("get_base_core", 1) as BaseCore
	check.call(enemy_core != null, "Enemy BaseCore found for rematch trigger")
	if enemy_core != null:
		enemy_core.apply_damage(enemy_core.max_hp + 500.0)
		await tree.process_frame
		check.call(result_ui.is_result_visible(), "MatchResultUI visible after enemy core destruction")

		result_ui.request_rematch()
		await tree.process_frame

		var counts: Dictionary = roster.get_roster_counts()
		check.call(
			int(counts["friendly_alive"]) == 4 and int(counts["enemy_alive"]) == 5,
			"Rematch restores all 4 friendly AI and 5 enemy AI alive"
		)
		check.call(radio.get_active_order(0).is_empty(), "Rematch clears active radio order")
		check.call(radio.get_log_history().is_empty(), "Rematch clears radio log history")
		check.call(main.get_active_mech() != null, "Rematch respawns player mech")

	main.queue_free()
	await tree.process_frame
