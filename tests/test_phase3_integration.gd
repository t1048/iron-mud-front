extends RefCounted

const MAIN_SCENE_PATH := "res://scenes/Main.tscn"


func test_main_phase3_map_match_manager_and_tactical_hud(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var map_node: Node3D = main.get_battlefield_map() as Node3D
	check.call(map_node != null, "Main instantiates battlefield map")
	check.call(map_node is IndustrialRuinsMap, "Main battlefield map is IndustrialRuinsMap")

	var match_manager := main.get_match_manager() as MatchManager
	check.call(match_manager != null, "Main has MatchManager")

	var result_ui := main.get_match_result_ui() as MatchResultUI
	check.call(result_ui != null, "Main has MatchResultUI")
	if result_ui != null:
		check.call(not result_ui.is_result_visible(), "MatchResultUI starts hidden")

	var hud := main.get_combat_hud() as CombatHUD
	check.call(hud != null, "Main has CombatHUD")
	if hud != null:
		var battle_hud := hud.get_battle_status_hud()
		var minimap := hud.get_tactical_minimap()
		check.call(battle_hud != null, "CombatHUD embeds BattleStatusHUD")
		check.call(minimap != null, "CombatHUD embeds TacticalMinimap")
		if minimap != null:
			check.call(minimap.get_obstacle_count() > 0, "TacticalMinimap received obstacle footprints from IndustrialRuinsMap")
		if battle_hud != null:
			check.call(battle_hud.get_friendly_gauge_ratio() > 0.99, "BattleStatusHUD reflects initial friendly gauge")
			check.call(battle_hud.get_enemy_core_ratio() > 0.99, "BattleStatusHUD reflects initial enemy core HP")

	main.queue_free()
	await tree.process_frame


func test_main_plant_capture_unlocks_forward_respawn(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for forward respawn test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var map_node: Node3D = main.get_battlefield_map() as Node3D
	var match_manager := main.get_match_manager() as MatchManager
	var loadout_ui := main.get_loadout_ui() as LoadoutSelectUI
	check.call(map_node != null and match_manager != null and loadout_ui != null, "Map, MatchManager, and LoadoutSelectUI exist")
	if map_node == null or match_manager == null or loadout_ui == null:
		main.queue_free()
		await tree.process_frame
		return

	check.call(map_node.has_method("get_relay_plants"), "IndustrialRuinsMap exposes get_relay_plants()")
	if not map_node.has_method("get_relay_plants"):
		main.queue_free()
		await tree.process_frame
		return

	var plants: Array = map_node.call("get_relay_plants")
	check.call(plants.size() == 3, "IndustrialRuinsMap provides 3 RelayPlants")
	if plants.is_empty():
		main.queue_free()
		await tree.process_frame
		return

	# Capture Plant A for friendly team (team 0)
	var plant_a: RelayPlant = null
	for p in plants:
		if p is RelayPlant and (p as RelayPlant).plant_id == "A":
			plant_a = p as RelayPlant
			break
	check.call(plant_a != null, "Found RelayPlant A")
	if plant_a == null:
		main.queue_free()
		await tree.process_frame
		return

	plant_a.owner_team = 0
	plant_a.capture_progress = 1.0
	var spawn_points: Array[Dictionary] = match_manager.get_available_spawn_points(0)
	check.call(spawn_points.size() == 2, "Capturing Plant A unlocks 2 spawn points (BASE + A)")

	# Initial spawn has 0.0 respawn countdown
	check.call(is_equal_approx(main.get_player_respawn_remaining(), 0.0), "Initial spawn has 0.0s respawn countdown")

	# Destroy player mech to trigger death penalty + loadout respawn menu + 6.0s countdown
	var initial_gauge: float = match_manager.friendly_gauge
	var mech: CharacterBody3D = main.get_active_mech()
	check.call(mech != null, "Active mech exists before destruction")
	if mech != null:
		var part_comp: Node = mech.call("get_part_damage_component") as Node if mech.has_method("get_part_damage_component") else null
		check.call(part_comp != null, "Active mech has PartDamageComponent")
		if part_comp != null and part_comp.has_method("apply_damage"):
			part_comp.call("apply_damage", "torso", 9999.0)

	await tree.process_frame
	check.call(match_manager.friendly_gauge < initial_gauge, "Player mech destruction reduces friendly force gauge")
	check.call(loadout_ui.is_menu_open(), "Player mech destruction opens LoadoutSelectUI")
	check.call(loadout_ui.get_spawn_points_count() == 2, "LoadoutSelectUI lists BASE and captured Plant A")
	check.call(main.get_player_respawn_remaining() > 5.0, "Player mech destruction starts ~6.0s respawn countdown (got %.2f)" % main.get_player_respawn_remaining())

	# Select Plant A forward spawn while waiting (allowed), but deploy is blocked until countdown finishes
	loadout_ui.select_spawn_point("A")
	check.call(loadout_ui.get_selected_spawn_id() == "A", "LoadoutSelectUI selects Plant A spawn point")
	loadout_ui.request_deploy()
	await tree.process_frame
	check.call(loadout_ui.is_menu_open(), "Deploy is blocked while respawn countdown > 0.0")
	check.call(main.get_active_mech() == mech, "Active mech is not replaced while respawn countdown > 0.0")

	# Advance respawn countdown to 0.0 and deploy
	main.step_player_respawn_countdown(6.5)
	check.call(is_equal_approx(main.get_player_respawn_remaining(), 0.0), "Respawn countdown reaches 0.0 after delay")
	loadout_ui.request_deploy()
	await tree.process_frame

	var new_mech: CharacterBody3D = main.get_active_mech()
	check.call(new_mech != null, "New mech deployed at Plant A")
	if new_mech != null:
		var expected_pos: Vector3 = plant_a.get_spawn_transform().origin
		var dist_xz: float = Vector2(new_mech.global_position.x - expected_pos.x, new_mech.global_position.z - expected_pos.z).length()
		check.call(dist_xz < 2.5, "Redeployed mech spawns at Plant A forward spawn (dist_xz=%.2f)" % dist_xz)

	main.queue_free()
	await tree.process_frame


func test_main_enemy_core_destruction_victory_and_rematch_reset(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for victory/rematch test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var map_node: Node3D = main.get_battlefield_map() as Node3D
	var match_manager := main.get_match_manager() as MatchManager
	var result_ui := main.get_match_result_ui() as MatchResultUI
	check.call(map_node != null and match_manager != null and result_ui != null, "Map, MatchManager, MatchResultUI ready")
	if map_node == null or match_manager == null or result_ui == null:
		main.queue_free()
		await tree.process_frame
		return

	check.call(map_node.has_method("get_base_core"), "IndustrialRuinsMap exposes get_base_core()")
	if not map_node.has_method("get_base_core"):
		main.queue_free()
		await tree.process_frame
		return

	var enemy_core := map_node.call("get_base_core", 1) as BaseCore
	check.call(enemy_core != null, "Enemy BaseCore exists on map")
	if enemy_core == null:
		main.queue_free()
		await tree.process_frame
		return

	# Destroy enemy core -> VICTORY (accounts for 0.5x shielded multiplier at 0 plants)
	enemy_core.apply_damage(enemy_core.max_hp * 2.5)
	await tree.process_frame

	check.call(match_manager.is_match_ended, "Destroying enemy core ends match")
	check.call(match_manager.winner_team == 0, "Friendly team (0) wins on enemy core destruction")
	check.call(result_ui.is_result_visible(), "MatchResultUI becomes visible on match end")
	check.call(result_ui.get_outcome_text() == "VICTORY", "MatchResultUI shows VICTORY")
	check.call(result_ui.get_reason_text() == "敵コア破壊", "MatchResultUI shows 敵コア破壊")

	# Trigger rematch -> full reset + respawn at friendly base
	result_ui.request_rematch()
	await tree.process_frame

	check.call(not result_ui.is_result_visible(), "Rematch hides MatchResultUI")
	check.call(not match_manager.is_match_ended, "Rematch resets MatchManager is_match_ended")
	check.call(not enemy_core.is_destroyed(), "Rematch resets enemy BaseCore")
	check.call(is_equal_approx(enemy_core.get_hp_ratio(), 1.0), "Enemy BaseCore restored to 100% HP")
	check.call(is_equal_approx(match_manager.friendly_gauge, match_manager.initial_gauge), "Friendly gauge reset to initial")

	var respawned_mech: CharacterBody3D = main.get_active_mech()
	check.call(respawned_mech != null, "Rematch respawns player mech")
	if respawned_mech != null and map_node.has_method("get_base_spawn_transform"):
		var base_pos: Vector3 = map_node.call("get_base_spawn_transform", 0).origin
		var dist_xz: float = Vector2(respawned_mech.global_position.x - base_pos.x, respawned_mech.global_position.z - base_pos.z).length()
		check.call(dist_xz < 2.5, "Rematch respawns player at Friendly Base (dist_xz=%.2f)" % dist_xz)

	main.queue_free()
	await tree.process_frame
