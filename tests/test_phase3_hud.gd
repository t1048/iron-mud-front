extends RefCounted

const BATTLE_STATUS_SCENE_PATH := "res://scenes/ui/BattleStatusHUD.tscn"
const MINIMAP_SCENE_PATH := "res://scenes/ui/TacticalMinimap.tscn"
const MATCH_RESULT_SCENE_PATH := "res://scenes/ui/MatchResultUI.tscn"


func test_battle_status_hud_instantiates_and_updates(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BATTLE_STATUS_SCENE_PATH) as PackedScene
	check.call(packed != null, "BattleStatusHUD.tscn loads")
	if packed == null:
		return

	var hud := packed.instantiate() as BattleStatusHUD
	check.call(hud != null, "BattleStatusHUD instantiates as BattleStatusHUD")
	if hud == null:
		return

	tree.root.add_child(hud)
	await tree.process_frame

	check.call(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "BattleStatusHUD uses mouse_filter = IGNORE (2)")

	hud.update_match_state({
		"time_remaining": 125.0,
		"friendly_gauge": 750.0,
		"enemy_gauge": 500.0,
		"max_gauge": 1000.0,
		"friendly_core_hp": 1500.0,
		"friendly_core_max_hp": 2000.0,
		"enemy_core_hp": 1000.0,
		"enemy_core_max_hp": 2000.0,
		"plants": [
			{"id": "A", "owner_team": 0, "progress": 1.0, "contested": false},
			{"id": "B", "owner_team": -1, "progress": 0.35, "contested": true},
			{"id": "C", "owner_team": 1, "progress": -1.0, "contested": false},
		],
	})

	check.call(hud.get_timer_text() == "02:05", "Timer formats 125s as 02:05")
	check.call(is_equal_approx(hud.get_friendly_gauge_ratio(), 0.75), "Friendly gauge ratio is 0.75")
	check.call(is_equal_approx(hud.get_enemy_gauge_ratio(), 0.50), "Enemy gauge ratio is 0.50")
	check.call(is_equal_approx(hud.get_friendly_core_ratio(), 0.75), "Friendly core ratio is 0.75")
	check.call(is_equal_approx(hud.get_enemy_core_ratio(), 0.50), "Enemy core ratio is 0.50")

	var timer_label := hud.get_node_or_null("Panel/MainHBox/CenterVBox/TimerLabel") as Label
	check.call(timer_label != null and timer_label.text == "02:05", "TimerLabel displays 02:05")

	var fg_label := hud.get_node_or_null("Panel/MainHBox/FriendlyVBox/GaugeHeader/FriendlyGaugeLabel") as Label
	check.call(fg_label != null and fg_label.text == "750", "FriendlyGaugeLabel displays 750")

	var eg_label := hud.get_node_or_null("Panel/MainHBox/EnemyVBox/GaugeHeader/EnemyGaugeLabel") as Label
	check.call(eg_label != null and eg_label.text == "500", "EnemyGaugeLabel displays 500")

	var fc_bar := hud.get_node_or_null("Panel/MainHBox/FriendlyVBox/CoreRow/FriendlyCoreBar") as ProgressBar
	check.call(fc_bar != null and is_equal_approx(fc_bar.value, 0.75), "FriendlyCoreBar value is 0.75")

	var ec_bar := hud.get_node_or_null("Panel/MainHBox/EnemyVBox/CoreRow/EnemyCoreBar") as ProgressBar
	check.call(ec_bar != null and is_equal_approx(ec_bar.value, 0.50), "EnemyCoreBar value is 0.50")

	var plant_a: Dictionary = hud.get_plant_state("A")
	var plant_b: Dictionary = hud.get_plant_state("B")
	var plant_c: Dictionary = hud.get_plant_state("C")
	check.call(int(plant_a.get("owner_team", -1)) == 0, "Plant A owner is friendly (0)")
	check.call(bool(plant_b.get("contested", false)), "Plant B is contested")
	check.call(int(plant_c.get("owner_team", -1)) == 1, "Plant C owner is enemy (1)")

	# Step one frame with contested plant active to verify _process flash runs cleanly
	await tree.process_frame

	hud.queue_free()
	await tree.process_frame


func test_tactical_minimap_instantiates_and_maps_coords(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MINIMAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "TacticalMinimap.tscn loads")
	if packed == null:
		return

	var minimap := packed.instantiate() as TacticalMinimap
	check.call(minimap != null, "TacticalMinimap instantiates as TacticalMinimap")
	if minimap == null:
		return

	tree.root.add_child(minimap)
	await tree.process_frame

	check.call(minimap.mouse_filter == Control.MOUSE_FILTER_IGNORE, "TacticalMinimap uses mouse_filter = IGNORE (2)")

	minimap.configure_bounds(Vector2(-80.0, -120.0), Vector2(80.0, 120.0))
	var obstacles: Array = [
		Rect2(Vector2(-60.0, -20.0), Vector2(12.0, 24.0)),
		Rect2(Vector2(10.0, -10.0), Vector2(16.0, 16.0)),
	]
	minimap.set_obstacles(obstacles)
	check.call(minimap.get_obstacle_count() == 2, "set_obstacles stores 2 Rect2 footprints")

	var radar_rect: Rect2 = minimap.get_radar_rect()
	var center_pt: Vector2 = minimap.world_to_minimap(Vector3(0.0, 0.0, 0.0))
	var expected_center: Vector2 = radar_rect.position + radar_rect.size * 0.5
	check.call(center_pt.distance_to(expected_center) < 0.5, "World origin (0,0,0) maps to radar center")

	var north_pt: Vector2 = minimap.world_to_minimap(Vector3(0.0, 0.0, -120.0))
	var south_pt: Vector2 = minimap.world_to_minimap(Vector3(0.0, 0.0, 120.0))
	check.call(north_pt.y < south_pt.y, "North (-Z) maps above South (+Z) on minimap")

	var west_pt: Vector2 = minimap.world_to_minimap(Vector3(-80.0, 0.0, 0.0))
	var east_pt: Vector2 = minimap.world_to_minimap(Vector3(80.0, 0.0, 0.0))
	check.call(west_pt.x < east_pt.x, "West (-X) maps left of East (+X) on minimap")

	minimap.update_minimap(
		Vector3(0.0, 0.0, 40.0),
		0.25,
		[
			{"id": "A", "owner_team": 0, "progress": 1.0, "contested": false, "position": Vector3(-52.0, 0.0, 0.0)},
			{"id": "B", "owner_team": -1, "progress": 0.0, "contested": true, "position": Vector3(0.0, 0.0, 0.0)},
			{"id": "C", "owner_team": 1, "progress": -1.0, "contested": false, "position": Vector3(52.0, 0.0, 0.0)},
		],
		[
			{"team_id": 0, "hp_ratio": 1.0, "destroyed": false, "position": Vector3(0.0, 0.0, 96.0)},
			{"team_id": 1, "hp_ratio": 0.6, "destroyed": false, "position": Vector3(0.0, 0.0, -96.0)},
		],
		[
			{"team_id": 0, "position": Vector3(-20.0, 0.0, 50.0), "alive": true},
			{"team_id": 1, "position": Vector3(25.0, 0.0, -45.0), "alive": true},
		]
	)
	await tree.process_frame

	minimap.queue_free()
	await tree.process_frame


func test_match_result_ui_victory_defeat_draw_and_rematch(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MATCH_RESULT_SCENE_PATH) as PackedScene
	check.call(packed != null, "MatchResultUI.tscn loads")
	if packed == null:
		return

	var ui := packed.instantiate() as MatchResultUI
	check.call(ui != null, "MatchResultUI instantiates as MatchResultUI")
	if ui == null:
		return

	tree.root.add_child(ui)
	await tree.process_frame

	check.call(not ui.is_result_visible(), "MatchResultUI starts hidden")

	var summary := {
		"friendly_core_hp": 1800.0,
		"friendly_core_max_hp": 2000.0,
		"enemy_core_hp": 0.0,
		"enemy_core_max_hp": 2000.0,
		"friendly_gauge": 820.0,
		"enemy_gauge": 410.0,
		"max_gauge": 1000.0,
		"time_remaining": 215.0,
	}

	# Victory via enemy core destroyed
	ui.show_result(0, "CORE_DESTROYED", summary)
	check.call(ui.is_result_visible(), "show_result makes MatchResultUI visible")
	check.call(ui.get_outcome_text() == "VICTORY", "winner_team=0 shows VICTORY")
	check.call(ui.get_reason_text() == "敵コア破壊", "CORE_DESTROYED with winner=0 maps to 敵コア破壊")

	# Defeat via friendly gauge depleted
	ui.show_result(1, "GAUGE_DEPLETED", summary)
	check.call(ui.get_outcome_text() == "DEFEAT", "winner_team=1 shows DEFEAT")
	check.call(ui.get_reason_text() == "自軍戦力ゲージ枯渇", "GAUGE_DEPLETED with winner=1 maps to 自軍戦力ゲージ枯渇")

	# Draw via time up
	ui.show_result(-1, "TIME_UP", summary)
	check.call(ui.get_outcome_text() == "DRAW", "winner_team=-1 shows DRAW")
	check.call(ui.get_reason_text() == "タイムアップ", "TIME_UP maps to タイムアップ")

	# Rematch signal via button/hotkey
	var rematch_count: Array = [0]
	ui.rematch_requested.connect(func() -> void:
		rematch_count[0] = int(rematch_count[0]) + 1
	)

	var key_r := InputEventKey.new()
	key_r.keycode = KEY_R
	key_r.pressed = true
	ui._unhandled_input(key_r)
	check.call(int(rematch_count[0]) == 1, "R hotkey emits rematch_requested")
	check.call(not ui.is_result_visible(), "rematch hides MatchResultUI")

	ui.show_result(0, "GAUGE_DEPLETED", summary)
	check.call(ui.get_reason_text() == "敵戦力ゲージ枯渇", "GAUGE_DEPLETED with winner=0 maps to 敵戦力ゲージ枯渇")
	var key_enter := InputEventKey.new()
	key_enter.keycode = KEY_ENTER
	key_enter.pressed = true
	ui._unhandled_input(key_enter)
	check.call(int(rematch_count[0]) == 2, "Enter hotkey emits rematch_requested")

	ui.show_result(1, "CORE_DESTROYED", summary)
	check.call(ui.get_reason_text() == "自軍コア破壊", "CORE_DESTROYED with winner=1 maps to 自軍コア破壊")
	ui.hide_result()
	check.call(not ui.is_result_visible(), "hide_result hides MatchResultUI")

	ui.queue_free()
	await tree.process_frame
