extends RefCounted

const SETTINGS_MANAGER_SCRIPT_PATH := "res://scripts/core/SettingsManager.gd"
const MAIN_SCENE_PATH := "res://scenes/Main.tscn"
const TMP_CFG_PATH := "user://test_pre_match_wait_tmp.cfg"
const TMP_CFG_FILE := "test_pre_match_wait_tmp.cfg"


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


func test_pre_match_wait_starts_from_pending_loadout_flag(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	var sm: Node = sm_ctx["node"]
	await tree.process_frame

	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for pre-match wait pending flag test")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	sm.set("pending_open_loadout_on_match_start", true)
	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.physics_frame

	check.call(bool(main.call("is_pre_match_waiting")) == true, "Pre-match wait starts when pending_open_loadout_on_match_start is true")
	var remaining: float = float(main.call("get_pre_match_remaining"))
	check.call(remaining >= 19.5 and remaining <= 20.0, "Pre-match remaining starts near 20.0s (got %.3f)" % remaining)
	check.call(bool(main.call("is_loadout_menu_open")) == true, "Loadout menu opens automatically with pre-match wait")

	var match_manager: MatchManager = main.get("match_manager") as MatchManager
	var squad_roster: SquadRosterManager = main.get("squad_roster") as SquadRosterManager
	check.call(match_manager != null, "Main exposes match_manager")
	check.call(squad_roster != null, "Main exposes squad_roster")

	var initial_time: float = match_manager.time_remaining if match_manager != null else 0.0
	var ai_controllers: Array[Node] = squad_roster.get_all_ai_controllers() if squad_roster != null else []
	check.call(not ai_controllers.is_empty(), "SquadRosterManager has AI controllers to verify lock state")

	var initial_positions: Dictionary = {}
	for ctrl in ai_controllers:
		var ai_ctrl := ctrl as MechAIController
		if ai_ctrl != null and is_instance_valid(ai_ctrl.get_bound_mech()):
			initial_positions[ai_ctrl.get_instance_id()] = ai_ctrl.get_bound_mech().global_position

	for _i in range(6):
		await tree.physics_frame

	if match_manager != null:
		check.call(is_equal_approx(match_manager.time_remaining, initial_time), "MatchManager.time_remaining does not decrease during pre-match wait (before=%.3f, after=%.3f)" % [initial_time, match_manager.time_remaining])

	var all_locked := true
	var all_stationary := true
	for ctrl in ai_controllers:
		var ai_ctrl := ctrl as MechAIController
		if ai_ctrl == null:
			continue
		if not ai_ctrl.is_combat_locked():
			all_locked = false
		var mech: MechBase = ai_ctrl.get_bound_mech()
		if mech != null and is_instance_valid(mech) and initial_positions.has(ai_ctrl.get_instance_id()):
			var start_pos: Vector3 = initial_positions[ai_ctrl.get_instance_id()]
			var dist_xz: float = Vector2(mech.global_position.x - start_pos.x, mech.global_position.z - start_pos.z).length()
			if dist_xz > 0.05:
				all_stationary = false

	check.call(all_locked, "All AI controllers remain combat-locked during pre-match wait")
	check.call(all_stationary, "All AI mechs remain at initial spawn positions during pre-match wait")

	tree.paused = false
	main.queue_free()
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame


func test_pre_match_wait_early_deploy_waits_and_auto_releases_on_zero(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	await tree.process_frame

	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for early deploy pre-match wait test")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.physics_frame

	main.call("open_loadout_menu", false)
	main.call("start_pre_match_wait", 0.4)

	var loadout_ui: LoadoutSelectUI = main.get("loadout_ui") as LoadoutSelectUI
	check.call(loadout_ui != null, "Main exposes loadout_ui")
	if loadout_ui != null:
		loadout_ui.request_deploy()

	check.call(bool(main.call("is_loadout_menu_open")) == false, "Early deploy closes Loadout menu")
	check.call(bool(main.call("is_pre_match_waiting")) == true, "Early deploy keeps pre-match wait active until countdown ends")

	var match_manager: MatchManager = main.get("match_manager") as MatchManager
	var squad_roster: SquadRosterManager = main.get("squad_roster") as SquadRosterManager
	var time_before: float = match_manager.time_remaining if match_manager != null else 0.0
	if match_manager != null:
		check.call(match_manager.is_pre_match_waiting() == true, "MatchManager stays in pre-match wait after early deploy")

	await tree.create_timer(0.55).timeout
	for _i in range(6):
		await tree.physics_frame

	check.call(bool(main.call("is_pre_match_waiting")) == false, "Pre-match wait releases automatically after countdown reaches zero")

	var all_unlocked := true
	if squad_roster != null:
		for ctrl in squad_roster.get_all_ai_controllers():
			var ai_ctrl := ctrl as MechAIController
			if ai_ctrl != null and ai_ctrl.is_combat_locked():
				all_unlocked = false
	check.call(all_unlocked, "All AI controllers unlock after pre-match wait finishes")

	if match_manager != null:
		check.call(match_manager.is_pre_match_waiting() == false, "MatchManager.is_pre_match_waiting() becomes false after countdown")
		check.call(match_manager.time_remaining < time_before, "MatchManager.time_remaining starts counting down after pre-match wait ends")

	tree.paused = false
	main.queue_free()
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame


func test_pre_match_wait_auto_deploys_loadout_on_countdown_end(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sm_ctx := _acquire_settings_manager(tree)
	await tree.process_frame

	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for auto-deploy on countdown end test")
	if packed == null:
		_release_settings_manager(sm_ctx)
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.physics_frame

	main.call("open_loadout_menu", false)
	main.call("start_pre_match_wait", 0.3)
	check.call(bool(main.call("is_loadout_menu_open")) == true, "Loadout menu is open at start of countdown")
	check.call(bool(main.call("is_pre_match_waiting")) == true, "Pre-match wait is active after start_pre_match_wait(0.3)")

	await tree.create_timer(0.45).timeout
	await tree.physics_frame

	check.call(bool(main.call("is_pre_match_waiting")) == false, "Pre-match wait ends after 0.45s")
	check.call(bool(main.call("is_loadout_menu_open")) == false, "Loadout menu auto-deploys and closes on countdown end")

	tree.paused = false
	main.queue_free()
	await tree.process_frame
	_release_settings_manager(sm_ctx)
	await tree.process_frame
