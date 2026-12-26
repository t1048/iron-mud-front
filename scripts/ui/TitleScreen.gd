class_name TitleScreen
extends Node3D

const MAIN_SCENE_PATH: String = "res://scenes/Main.tscn"
const SETTINGS_UI_SCENE_PATH: String = "res://scenes/ui/SettingsUI.tscn"
const SETTINGS_MODE_TITLE: int = 0

const CAMERA_BOUNDS_MIN: Vector3 = Vector3(-3.5, 1.5, 4.5)
const CAMERA_BOUNDS_MAX: Vector3 = Vector3(6.5, 4.5, 9.5)

@export var orbit_target: Vector3 = Vector3(0.0, 1.85, 0.0)
@export var orbit_radius: float = 7.4
@export var orbit_height: float = 2.85
@export var pan_center_angle_deg: float = 20.0
@export var pan_half_arc_deg: float = 22.0
@export var pan_cycle_speed: float = 0.16
@export var orbit_bob_amplitude: float = 0.16
@export var orbit_bob_speed: float = 0.32
@export var look_left_offset: float = 1.55
@export var hangar_ambient_volume_db: float = -20.0

@onready var _backdrop_map: Node3D = get_node_or_null("World3D/MaintenanceDock") as Node3D
@onready var _showcase_biped: Node3D = get_node_or_null("World3D/ShowcaseATs/ShowcaseBipedAT") as Node3D
@onready var _showcase_quad: Node3D = get_node_or_null("World3D/ShowcaseATs/ShowcaseQuadAT") as Node3D
@onready var _robot_arms_root: Node3D = get_node_or_null("World3D/RobotArms") as Node3D
@onready var _camera: Camera3D = get_node_or_null("World3D/TitleCamera") as Camera3D
@onready var _settings_layer: CanvasLayer = get_node_or_null("SettingsLayer") as CanvasLayer
@onready var _controls_overlay: Control = get_node_or_null("UILayer/ControlsOverlay") as Control
@onready var _quit_confirm_overlay: Control = get_node_or_null("UILayer/QuitConfirmOverlay") as Control

@onready var _sortie_button: Button = get_node_or_null("UILayer/MenuRoot/LeftColumn/MenuPanel/MenuMargin/MenuVBox/ButtonList/SortieButton") as Button
@onready var _settings_button: Button = get_node_or_null("UILayer/MenuRoot/LeftColumn/MenuPanel/MenuMargin/MenuVBox/ButtonList/SettingsButton") as Button
@onready var _controls_button: Button = get_node_or_null("UILayer/MenuRoot/LeftColumn/MenuPanel/MenuMargin/MenuVBox/ButtonList/ControlsButton") as Button
@onready var _quit_button: Button = get_node_or_null("UILayer/MenuRoot/LeftColumn/MenuPanel/MenuMargin/MenuVBox/ButtonList/QuitButton") as Button
@onready var _controls_close_button: Button = get_node_or_null("UILayer/ControlsOverlay/CenterPanel/Margin/VBox/CloseControlsButton") as Button
@onready var _quit_confirm_button: Button = get_node_or_null("UILayer/QuitConfirmOverlay/CenterPanel/Margin/VBox/ButtonRow/ConfirmQuitButton") as Button
@onready var _quit_cancel_button: Button = get_node_or_null("UILayer/QuitConfirmOverlay/CenterPanel/Margin/VBox/ButtonRow/CancelQuitButton") as Button

var _settings_ui: Control = null
var _hangar_ambient_player: AudioStreamPlayer = null
var _orbit_time: float = 0.0
var _settings_closed_frame: int = -1


func _ready() -> void:
	var tree := get_tree()
	if tree != null:
		tree.paused = false

	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	if AudioManager.instance != null and is_instance_valid(AudioManager.instance):
		AudioManager.instance.stop_all()

	_configure_backdrop_map()
	_configure_showcase_mechs()
	_setup_hangar_ambient_audio()
	_ensure_settings_ui()
	_connect_ui_signals()

	if _controls_overlay != null:
		_controls_overlay.visible = false
	if _quit_confirm_overlay != null:
		_quit_confirm_overlay.visible = false

	_apply_settings_to_title_scene()
	var settings_mgr: Node = _get_settings_manager()
	if settings_mgr != null:
		if settings_mgr.has_signal("settings_changed") and not settings_mgr.is_connected("settings_changed", _on_settings_manager_changed):
			settings_mgr.connect("settings_changed", _on_settings_manager_changed)

	if _camera != null:
		_camera.current = true
		_update_camera_orbit()


func _exit_tree() -> void:
	_stop_title_audio()
	var settings_mgr: Node = _get_settings_manager()
	if settings_mgr != null and settings_mgr.has_signal("settings_changed") and settings_mgr.is_connected("settings_changed", _on_settings_manager_changed):
		settings_mgr.disconnect("settings_changed", _on_settings_manager_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_cleanup_before_quit()


func _process(delta: float) -> void:
	_orbit_time += delta
	_update_camera_orbit()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
			if Engine.get_process_frames() == _settings_closed_frame:
				return
			if handle_escape():
				var vp := get_viewport()
				if vp != null:
					vp.set_input_as_handled()


func handle_escape() -> bool:
	if is_quit_confirm_open():
		close_quit_confirm()
		return true
	if is_controls_guide_open():
		close_controls_guide()
		return true
	if is_settings_open():
		close_settings()
		return true
	open_settings()
	return true


func start_sortie() -> void:
	var settings_mgr: Node = _get_settings_manager()
	if settings_mgr != null and "pending_open_loadout_on_match_start" in settings_mgr:
		settings_mgr.set("pending_open_loadout_on_match_start", true)
	var tree := get_tree()
	if tree != null:
		tree.change_scene_to_file(MAIN_SCENE_PATH)


func open_settings() -> void:
	close_controls_guide()
	close_quit_confirm()
	_ensure_settings_ui()
	if _settings_ui != null and is_instance_valid(_settings_ui) and _settings_ui.has_method("open_menu"):
		_settings_ui.call("open_menu", SETTINGS_MODE_TITLE)


func close_settings() -> void:
	if _settings_ui != null and is_instance_valid(_settings_ui) and _settings_ui.has_method("close_menu"):
		_settings_ui.call("close_menu")


func is_settings_open() -> bool:
	if _settings_ui != null and is_instance_valid(_settings_ui):
		if _settings_ui.has_method("is_menu_open"):
			return bool(_settings_ui.call("is_menu_open"))
		return _settings_ui.visible
	return false


func get_settings_ui() -> Control:
	_ensure_settings_ui()
	return _settings_ui


func open_controls_guide() -> void:
	close_quit_confirm()
	if is_settings_open():
		close_settings()
	if _controls_overlay != null:
		_controls_overlay.visible = true


func close_controls_guide() -> void:
	if _controls_overlay != null:
		_controls_overlay.visible = false


func is_controls_guide_open() -> bool:
	return _controls_overlay != null and _controls_overlay.visible


func open_quit_confirm() -> void:
	close_controls_guide()
	if is_settings_open():
		close_settings()
	if _quit_confirm_overlay != null:
		_quit_confirm_overlay.visible = true


func close_quit_confirm() -> void:
	if _quit_confirm_overlay != null:
		_quit_confirm_overlay.visible = false


func is_quit_confirm_open() -> bool:
	return _quit_confirm_overlay != null and _quit_confirm_overlay.visible


func confirm_quit() -> void:
	_cleanup_before_quit()
	var tree := get_tree()
	if tree != null:
		tree.quit()


func _stop_title_audio() -> void:
	if _hangar_ambient_player != null and is_instance_valid(_hangar_ambient_player) and _hangar_ambient_player.playing:
		_hangar_ambient_player.stop()
	for arm: MaintenanceRobotArm in get_robot_arms():
		if arm != null and is_instance_valid(arm):
			arm.stop_audio()


func _cleanup_before_quit() -> void:
	set_process(false)
	set_physics_process(false)
	_stop_title_audio()
	for arm: MaintenanceRobotArm in get_robot_arms():
		if arm != null and is_instance_valid(arm):
			arm.set_process(false)
			arm.set_physics_process(false)
	if AudioManager.instance != null and is_instance_valid(AudioManager.instance):
		AudioManager.instance.stop_all()


func get_robot_arms() -> Array[MaintenanceRobotArm]:
	var arms: Array[MaintenanceRobotArm] = []
	var root: Node = _robot_arms_root
	if root == null:
		root = get_node_or_null("World3D/RobotArms")
	if root == null:
		return arms
	for child in root.get_children():
		if child is MaintenanceRobotArm:
			arms.append(child as MaintenanceRobotArm)
	return arms


func _setup_hangar_ambient_audio() -> void:
	if _hangar_ambient_player == null or not is_instance_valid(_hangar_ambient_player):
		_hangar_ambient_player = get_node_or_null("HangarAmbientPlayer") as AudioStreamPlayer
	if _hangar_ambient_player == null:
		_hangar_ambient_player = AudioStreamPlayer.new()
		_hangar_ambient_player.name = "HangarAmbientPlayer"
		add_child(_hangar_ambient_player)
	_hangar_ambient_player.bus = _resolve_audio_bus(&"Ambient")
	_hangar_ambient_player.volume_db = hangar_ambient_volume_db
	if DisplayServer.get_name() == "headless":
		return
	if _hangar_ambient_player.stream == null:
		_hangar_ambient_player.stream = ProceduralSfxFactory.create_hangar_ambient()
	if not _hangar_ambient_player.playing:
		_hangar_ambient_player.play()


func _resolve_audio_bus(preferred_bus: StringName) -> StringName:
	if AudioServer.get_bus_index(String(preferred_bus)) >= 0:
		return preferred_bus
	return &"Master"


func _update_camera_orbit() -> void:
	if _camera == null or not is_instance_valid(_camera):
		return
	var pan_angle_deg: float = pan_center_angle_deg + sin(_orbit_time * pan_cycle_speed) * pan_half_arc_deg
	var pan_angle_rad: float = deg_to_rad(pan_angle_deg)
	var bob_y: float = sin(_orbit_time * orbit_bob_speed) * orbit_bob_amplitude
	var cam_pos := Vector3(
		orbit_target.x + sin(pan_angle_rad) * orbit_radius,
		orbit_height + bob_y,
		orbit_target.z + cos(pan_angle_rad) * orbit_radius
	)
	cam_pos = cam_pos.clamp(CAMERA_BOUNDS_MIN, CAMERA_BOUNDS_MAX)
	_camera.global_position = cam_pos

	var flat_to_target := Vector3(orbit_target.x - cam_pos.x, 0.0, orbit_target.z - cam_pos.z)
	var look_pos: Vector3 = orbit_target
	if flat_to_target.length_squared() > 0.0001:
		var right_dir: Vector3 = flat_to_target.normalized().cross(Vector3.UP).normalized()
		look_pos = orbit_target - right_dir * look_left_offset
	_camera.look_at(look_pos, Vector3.UP)


func _configure_backdrop_map() -> void:
	if _backdrop_map == null or not is_instance_valid(_backdrop_map):
		return
	_disable_map_gameplay_recursive(_backdrop_map)


func _disable_map_gameplay_recursive(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.is_in_group("defense_turret") or node.is_in_group("relay_plants") or node.is_in_group("supply_repair_zones"):
		node.set_physics_process(false)
		node.set_process(false)
		if node is Area3D:
			var area := node as Area3D
			area.monitoring = false
			area.monitorable = false
	for child in node.get_children():
		_disable_map_gameplay_recursive(child)


func _configure_showcase_mechs() -> void:
	var showcase_nodes: Array[Node3D] = [_showcase_biped, _showcase_quad]
	for mech in showcase_nodes:
		if mech == null or not is_instance_valid(mech):
			continue
		_freeze_display_mech_recursive(mech)

	if _showcase_biped != null and is_instance_valid(_showcase_biped):
		var biped_upper := _showcase_biped.get_node_or_null("UpperBody") as Node3D
		if biped_upper != null:
			biped_upper.rotation_degrees.y = -12.0

	if _showcase_quad != null and is_instance_valid(_showcase_quad):
		var quad_upper := _showcase_quad.get_node_or_null("UpperBody") as Node3D
		if quad_upper != null:
			quad_upper.rotation_degrees.y = 14.0


func _freeze_display_mech_recursive(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	node.set_physics_process(false)
	node.set_process(false)
	node.set_process_input(false)
	node.set_process_unhandled_input(false)
	if node.is_in_group("mechs"):
		node.remove_from_group("mechs")
	if node.is_in_group("lockable_target"):
		node.remove_from_group("lockable_target")
	if node is Area3D:
		var area := node as Area3D
		area.monitoring = false
		area.monitorable = false
	for child in node.get_children():
		_freeze_display_mech_recursive(child)


func _ensure_settings_ui() -> void:
	if _settings_ui != null and is_instance_valid(_settings_ui):
		return
	if _settings_layer == null:
		_settings_layer = get_node_or_null("SettingsLayer") as CanvasLayer
	if _settings_layer == null:
		return

	var existing := _settings_layer.get_node_or_null("SettingsUI") as Control
	if existing != null:
		_settings_ui = existing
		_connect_settings_ui_signals()
		return

	if not ResourceLoader.exists(SETTINGS_UI_SCENE_PATH):
		return
	var packed: Resource = ResourceLoader.load(SETTINGS_UI_SCENE_PATH)
	if packed is PackedScene:
		var inst: Node = (packed as PackedScene).instantiate()
		if inst is Control:
			_settings_ui = inst as Control
			_settings_ui.name = "SettingsUI"
			_settings_layer.add_child(_settings_ui)
			_connect_settings_ui_signals()


func _connect_settings_ui_signals() -> void:
	if _settings_ui == null or not is_instance_valid(_settings_ui):
		return
	if _settings_ui.has_signal("closed") and not _settings_ui.is_connected("closed", _on_settings_closed):
		_settings_ui.connect("closed", _on_settings_closed)
	if _settings_ui.has_signal("quit_game_requested") and not _settings_ui.is_connected("quit_game_requested", _on_settings_quit_requested):
		_settings_ui.connect("quit_game_requested", _on_settings_quit_requested)


func _connect_ui_signals() -> void:
	if _sortie_button != null and not _sortie_button.pressed.is_connected(start_sortie):
		_sortie_button.pressed.connect(start_sortie)
	if _settings_button != null and not _settings_button.pressed.is_connected(open_settings):
		_settings_button.pressed.connect(open_settings)
	if _controls_button != null and not _controls_button.pressed.is_connected(open_controls_guide):
		_controls_button.pressed.connect(open_controls_guide)
	if _quit_button != null and not _quit_button.pressed.is_connected(open_quit_confirm):
		_quit_button.pressed.connect(open_quit_confirm)
	if _controls_close_button != null and not _controls_close_button.pressed.is_connected(close_controls_guide):
		_controls_close_button.pressed.connect(close_controls_guide)
	if _quit_confirm_button != null and not _quit_confirm_button.pressed.is_connected(confirm_quit):
		_quit_confirm_button.pressed.connect(confirm_quit)
	if _quit_cancel_button != null and not _quit_cancel_button.pressed.is_connected(close_quit_confirm):
		_quit_cancel_button.pressed.connect(close_quit_confirm)


func _on_settings_closed() -> void:
	_settings_closed_frame = Engine.get_process_frames()


func _on_settings_quit_requested() -> void:
	confirm_quit()


func _on_settings_manager_changed(_snapshot: Dictionary) -> void:
	_apply_settings_to_title_scene()


func _apply_settings_to_title_scene() -> void:
	var settings_mgr: Node = _get_settings_manager()
	if settings_mgr == null:
		return
	if settings_mgr.has_method("apply_graphics_quality"):
		settings_mgr.call("apply_graphics_quality", self)
		if _backdrop_map != null and is_instance_valid(_backdrop_map) and not is_ancestor_of(_backdrop_map):
			settings_mgr.call("apply_graphics_quality", _backdrop_map)


func _get_settings_manager() -> Node:
	return get_node_or_null("/root/SettingsManager")
