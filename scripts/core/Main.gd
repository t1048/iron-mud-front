extends Node3D

const INDUSTRIAL_RUINS_MAP_PATH: String = "res://scenes/maps/IndustrialRuinsMap.tscn"
const TEST_FIELD_PATH: String = "res://scenes/maps/TestField.tscn"
const CAMERA_RIG_PATH: String = "res://scenes/ui/TpsCameraRig.tscn"
const COMBAT_HUD_PATH: String = "res://scenes/ui/CombatHUD.tscn"
const LOADOUT_UI_PATH: String = "res://scenes/ui/LoadoutSelectUI.tscn"
const MATCH_RESULT_UI_PATH: String = "res://scenes/ui/MatchResultUI.tscn"
const SETTINGS_UI_PATH: String = "res://scenes/ui/SettingsUI.tscn"
const TITLE_SCREEN_PATH: String = "res://scenes/TitleScreen.tscn"
const VFX_POOL_MANAGER_PATH: String = "res://scripts/vfx/VfxPoolManager.gd"
const AI_BLACKBOARD_UPDATE_INTERVAL: float = 0.1
const MINIMAP_UPDATE_INTERVAL: float = 0.08
const MECH_PATHS: Array[String] = [
	"res://scenes/mechs/BipedRollerMech.tscn",
	"res://scenes/mechs/QuadTankMech.tscn",
]
const PRESET_PATHS: Array[String] = [
	"res://data/mechs/assault_preset.tres",
	"res://data/mechs/heavy_preset.tres",
	"res://data/mechs/support_preset.tres",
	"res://data/mechs/reverse_joint_preset.tres",
	"res://data/mechs/striker_preset.tres",
	"res://data/mechs/vanguard_preset.tres",
]
const WEAPON_PATHS: Array[String] = [
	"res://data/weapons/heavy_mg.tres",
	"res://data/weapons/auto_cannon.tres",
	"res://data/weapons/smoothbore_cannon.tres",
	"res://data/weapons/smg.tres",
	"res://data/weapons/pile_bunker.tres",
	"res://data/weapons/rotary_mg.tres",
	"res://data/weapons/land_smoothbore.tres",
]

const RADIO_MESSAGES: Dictionary = {
	1: "RADIO [1]: ATTACK / CAPTURE OBJECTIVE",
	2: "RADIO [2]: REGROUP / COVER ME",
	3: "RADIO [3]: REQUESTING REPAIR SUPPORT",
	4: "RADIO [4]: DEFEND POSITION",
}

const RADIO_SLOT_COMMANDS: Dictionary = {
	1: "ATTACK",
	2: "REGROUP",
	3: "REPAIR",
	4: "DEFEND",
}

@export var player_respawn_delay: float = 6.0
@export var pre_match_wait_seconds: float = 20.0

@onready var fallback_camera: Camera3D = get_node_or_null("Camera3D") as Camera3D
@onready var fallback_hud: CanvasLayer = get_node_or_null("HUD") as CanvasLayer
@onready var fallback_status_label: Label = get_node_or_null("HUD/StatusLabel") as Label

var test_field: Node3D = null
var camera_rig: Node3D = null
var combat_hud: CanvasLayer = null
var loadout_ui: LoadoutSelectUI = null
var match_result_ui: MatchResultUI = null
var settings_ui: Control = null
var match_manager: MatchManager = null
var squad_roster: SquadRosterManager = null
var radio_system: RadioCommandSystem = null
var audio_manager: AudioManager = null
var vfx_pool_manager: Node = null
var input_provider: PlayerInputProvider = null
var active_mech: CharacterBody3D = null

var _mech_presets: Array[Resource] = []
var _preset_by_role: Dictionary = {}
var _weapon_by_id: Dictionary = {}
var _current_mech_index: int = 0
var _current_role_id: String = "assault"
var _current_weapon_id: String = ""
var _current_gadget_id: String = ""
var _current_x_gadget_id: String = ""
var _current_part_paths: Dictionary = {}
var _bound_part_component: Node = null
var _bound_pile_bunker: Node = null
var _status_message: String = ""
var _status_timer: float = 0.0
var _friendly_core: BaseCore = null
var _enemy_core: BaseCore = null
var _squad_mech_root: Node3D = null
const LOADOUT_DENIED_MESSAGE: String = "補給ステーションまたは自軍ベースでのみ変更可能"

var _relay_plants: Array = []
var _nav_graph: Node = null
var _player_respawn_remaining: float = 0.0
var _player_awaiting_respawn_deploy: bool = false
var _spawn_safety_refresh_timer: float = 0.0
var _pre_match_remaining: float = 0.0
var _loadout_in_place_mode: bool = false
var _loadout_opened_station: Node = null
var _loadout_denied_prompt_timer: float = 0.0
var _ai_blackboard_timer: float = 0.0
var _ai_blackboards_initialized: bool = false
var _bb_friendly: AIBlackboard = null
var _bb_enemy: AIBlackboard = null
var _minimap_update_timer: float = 0.0
var _minimap_initialized: bool = false
var _muzzle_reticle_ray_query: PhysicsRayQueryParameters3D = null


func _ready() -> void:
	_load_presets_and_weapons()
	_setup_audio_manager()
	_setup_vfx_pool_manager()
	_setup_test_field()
	_setup_input_provider()
	_setup_camera_rig()
	_setup_combat_hud()
	_setup_loadout_ui()
	_setup_match_result_ui()
	_setup_settings_ui()
	_setup_match_manager()
	_setup_radio_system()
	_setup_squad_roster()
	_configure_hud_minimap()
	_setup_settings_manager_bindings()

	if not _mech_presets.is_empty():
		var first_preset: Resource = _mech_presets[0]
		var initial_role: String = str(first_preset.get("role_id")) if first_preset.get("role_id") != null else "assault"
		deploy_loadout(initial_role, "", false)
	else:
		_spawn_mech(_current_mech_index, false)

	_update_ai_blackboards()
	_update_tactical_hud(0.0, 0.0, true)

	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_method("consume_pending_open_loadout") and bool(sm.call("consume_pending_open_loadout")):
		start_pre_match_wait(pre_match_wait_seconds)
		open_loadout_menu()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_prepare_shutdown()
		var tree: SceneTree = get_tree()
		if tree != null:
			tree.paused = false
			tree.quit()


func _exit_tree() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_signal("settings_changed") and sm.is_connected("settings_changed", _on_settings_changed):
		sm.disconnect("settings_changed", _on_settings_changed)


func _unhandled_input(event: InputEvent) -> void:
	if is_match_result_visible():
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo:
			if key_event.keycode == KEY_ESCAPE:
				if is_loadout_menu_open():
					return
				if not is_settings_menu_open():
					open_settings_menu()
					var vp_esc := get_viewport()
					if vp_esc != null:
						vp_esc.set_input_as_handled()
				return

			if is_settings_menu_open():
				return

			if key_event.keycode == KEY_B:
				toggle_loadout_menu()
				var vp := get_viewport()
				if vp != null:
					vp.set_input_as_handled()
				return

			if is_loadout_menu_open():
				return

			if key_event.keycode == KEY_E or (InputMap.has_action("gadget_e") and event.is_action_pressed("gadget_e")):
				if get_player_loadout_station() != null or is_player_in_friendly_supply_zone():
					try_open_loadout_menu()
					var vp_e := get_viewport()
					if vp_e != null:
						vp_e.set_input_as_handled()
					return

			if key_event.keycode == KEY_1:
				if not issue_player_radio_command("ATTACK").is_empty():
					var vp1 := get_viewport()
					if vp1 != null:
						vp1.set_input_as_handled()
			elif key_event.keycode == KEY_2:
				if not issue_player_radio_command("REGROUP").is_empty():
					var vp2 := get_viewport()
					if vp2 != null:
						vp2.set_input_as_handled()
			elif key_event.keycode == KEY_3:
				if not issue_player_radio_command("REPAIR").is_empty():
					var vp3 := get_viewport()
					if vp3 != null:
						vp3.set_input_as_handled()
			elif key_event.keycode == KEY_4:
				if not issue_player_radio_command("DEFEND").is_empty():
					var vp4 := get_viewport()
					if vp4 != null:
						vp4.set_input_as_handled()


func _physics_process(delta: float) -> void:
	if _status_timer > 0.0:
		_status_timer = maxf(0.0, _status_timer - delta)
		if _status_timer <= 0.0:
			_status_message = ""
	if _loadout_denied_prompt_timer > 0.0:
		_loadout_denied_prompt_timer = maxf(0.0, _loadout_denied_prompt_timer - delta)

	step_player_respawn_countdown(delta)
	step_pre_match_countdown(delta)
	_validate_in_place_loadout_menu()

	var overlay_open: bool = is_loadout_menu_open() or is_match_result_visible() or is_settings_menu_open()
	var match_ended: bool = is_instance_valid(match_manager) and match_manager.is_match_ended
	var pre_match_waiting: bool = is_pre_match_waiting()

	var aim_yaw: float = 0.0
	var aim_pitch: float = 0.0
	var aim_world_point: Vector3 = Vector3(0.0, 1.5, -100.0)
	var has_aim_point: bool = false

	if is_instance_valid(camera_rig):
		if camera_rig.has_method("get_aim_yaw"):
			aim_yaw = float(camera_rig.call("get_aim_yaw"))
		if camera_rig.has_method("get_aim_pitch"):
			aim_pitch = float(camera_rig.call("get_aim_pitch"))
		if camera_rig.has_method("get_aim_world_point"):
			aim_world_point = camera_rig.call("get_aim_world_point", 300.0)
			has_aim_point = true

	if not overlay_open and not pre_match_waiting and is_instance_valid(input_provider) and is_instance_valid(active_mech):
		var input_state: MechInputState = input_provider.build_input_state(
			aim_yaw,
			aim_pitch,
			aim_world_point,
			has_aim_point
		)
		if active_mech.has_method("apply_input"):
			active_mech.call("apply_input", input_state, delta)
	elif pre_match_waiting and not overlay_open and is_instance_valid(active_mech):
		if active_mech.has_method("apply_input"):
			active_mech.call("apply_input", MechInputState.new(), delta)

	if match_ended:
		_clear_ai_blackboards()
	else:
		_ai_blackboard_timer += delta
		if not _ai_blackboards_initialized or _ai_blackboard_timer >= AI_BLACKBOARD_UPDATE_INTERVAL:
			_ai_blackboard_timer = 0.0
			_update_ai_blackboards()

	_update_roller_audio(overlay_open or match_ended or pre_match_waiting)
	_update_hud()
	_update_station_hud_prompt()
	_update_muzzle_reticle(aim_world_point, has_aim_point and not overlay_open and not match_ended and not pre_match_waiting)
	_update_tactical_hud(aim_yaw, delta)


func switch_mech() -> void:
	if not _mech_presets.is_empty():
		_current_mech_index = (_current_mech_index + 1) % _mech_presets.size()
		var preset: Resource = _mech_presets[_current_mech_index]
		var role_id: String = str(preset.get("role_id")) if preset.get("role_id") != null else "assault"
		deploy_loadout(role_id, "", true)
		return

	if MECH_PATHS.is_empty():
		return
	_current_mech_index = (_current_mech_index + 1) % MECH_PATHS.size()
	_spawn_mech(_current_mech_index, true)


func deploy_loadout(
	role_id: String,
	weapon_id: String = "",
	preserve_transform: bool = false,
	spawn_transform: Variant = null,
	gadget_id: String = "",
	x_gadget_id: String = "",
	part_paths: Dictionary = {},
	preserve_hp_ratios: Dictionary = {}
) -> bool:
	var target_role: String = role_id.to_lower().strip_edges()
	var preset: Resource = _preset_by_role.get(target_role, null) as Resource
	if preset == null and not _mech_presets.is_empty():
		preset = _mech_presets[0]
		target_role = str(preset.get("role_id")) if preset.get("role_id") != null else "assault"

	if preset == null:
		_spawn_mech(_current_mech_index, preserve_transform)
		return active_mech != null

	var mech_path: String = str(preset.get("mech_scene_path")) if preset.get("mech_scene_path") != null else ""
	if mech_path.is_empty():
		mech_path = MECH_PATHS[0]

	var weapon_data: Resource = _resolve_weapon_data(preset, weapon_id)
	var resolved_weapon_id: String = weapon_id.strip_edges()
	if weapon_data != null and weapon_data.get("weapon_id") != null:
		resolved_weapon_id = str(weapon_data.get("weapon_id"))

	var resolved_gadget_id: String = gadget_id.to_lower().strip_edges()
	if resolved_gadget_id.is_empty():
		resolved_gadget_id = GadgetLoadoutComponent.get_default_q_gadget_for_role(target_role)

	var resolved_x_gadget_id: String = x_gadget_id.to_lower().strip_edges()
	if resolved_x_gadget_id.is_empty():
		resolved_x_gadget_id = GadgetLoadoutComponent.get_default_x_gadget_for_role(target_role)

	var resolved_part_paths: Dictionary = ATAssembler.get_role_default_part_paths(target_role, resolved_weapon_id)
	for slot_key_var in part_paths.keys():
		var slot_key: String = str(slot_key_var).to_lower().strip_edges()
		var p_val: String = str(part_paths[slot_key_var]).strip_edges()
		if not p_val.is_empty():
			resolved_part_paths[slot_key] = p_val

	var spawned: bool = _spawn_mech_from_path(
		mech_path,
		preserve_transform,
		preset,
		weapon_data,
		spawn_transform,
		resolved_gadget_id,
		resolved_x_gadget_id,
		resolved_part_paths,
		preserve_hp_ratios
	)
	if spawned:
		_current_role_id = target_role
		_current_weapon_id = resolved_weapon_id
		_current_gadget_id = resolved_gadget_id
		_current_x_gadget_id = resolved_x_gadget_id
		_current_part_paths = resolved_part_paths.duplicate()
		for i in range(_mech_presets.size()):
			if _mech_presets[i] == preset:
				_current_mech_index = i
				break
	return spawned


func is_player_awaiting_respawn() -> bool:
	if _player_respawn_remaining > 0.0:
		return true
	if not is_instance_valid(active_mech):
		return true
	var pdc: PartDamageComponent = _get_active_mech_part_damage()
	if pdc != null and pdc.is_destroyed():
		return true
	return false


func is_player_in_friendly_supply_zone() -> bool:
	if not is_instance_valid(active_mech):
		return false
	var player_team: int = int(active_mech.get("team_id")) if "team_id" in active_mech else 0
	var zones: Array = _collect_all_supply_zones()
	var mech_pos: Vector3 = active_mech.global_position if active_mech.is_inside_tree() else active_mech.position
	for z in zones:
		var zone: Node = z as Node
		if zone == null or not is_instance_valid(zone):
			continue
		if "team_id" in zone and int(zone.get("team_id")) != player_team:
			continue
		if zone.has_method("is_mech_in_zone") and bool(zone.call("is_mech_in_zone", active_mech)):
			return true
		if zone is Node3D:
			var z3d: Node3D = zone as Node3D
			var z_pos: Vector3 = z3d.global_position if z3d.is_inside_tree() else z3d.position
			var z_radius: float = float(zone.get("zone_radius")) if "zone_radius" in zone else 8.0
			var horiz_dist: float = Vector2(mech_pos.x - z_pos.x, mech_pos.z - z_pos.z).length()
			if horiz_dist <= z_radius and absf(mech_pos.y - z_pos.y) <= 6.0:
				return true
	return false


func get_player_loadout_station() -> Node:
	if not is_instance_valid(active_mech) or not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	for station in tree.get_nodes_in_group("plant_supply_stations"):
		if station == null or not is_instance_valid(station):
			continue
		if station.has_method("can_mech_open_loadout") and bool(station.call("can_mech_open_loadout", active_mech)):
			return station
	return null


func can_open_loadout_menu() -> bool:
	return is_player_awaiting_respawn() or is_player_in_friendly_supply_zone() or get_player_loadout_station() != null


func is_loadout_in_place_mode() -> bool:
	return _loadout_in_place_mode


func try_open_loadout_menu() -> bool:
	if is_match_result_visible() or is_settings_menu_open():
		return false
	if is_player_awaiting_respawn():
		_loadout_opened_station = null
		open_loadout_menu(false)
		return true
	var station: Node = get_player_loadout_station()
	if station != null:
		_loadout_opened_station = station
		open_loadout_menu(true)
		return true
	if is_player_in_friendly_supply_zone():
		_loadout_opened_station = null
		open_loadout_menu(true)
		return true
	_show_loadout_denied_feedback()
	return false


func open_loadout_menu(in_place_mode: bool = false) -> void:
	if is_match_result_visible() or is_settings_menu_open():
		return
	if is_instance_valid(loadout_ui):
		_loadout_in_place_mode = in_place_mode
		if not in_place_mode:
			_refresh_loadout_spawn_points()
		loadout_ui.open_menu(_current_role_id, in_place_mode)
		if in_place_mode:
			loadout_ui.set_respawn_countdown(0.0)
		else:
			_sync_loadout_respawn_countdown()
		if not _current_part_paths.is_empty() and loadout_ui.has_method("apply_part_paths"):
			loadout_ui.call("apply_part_paths", _current_part_paths)
		if not _current_gadget_id.is_empty():
			loadout_ui.select_gadget(_current_gadget_id)
		if not _current_x_gadget_id.is_empty():
			loadout_ui.select_x_gadget(_current_x_gadget_id)
		_sync_pre_match_ui()
		if DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func start_pre_match_wait(duration: float = -1.0) -> void:
	var wait_sec: float = pre_match_wait_seconds if duration < 0.0 else duration
	_pre_match_remaining = maxf(0.0, wait_sec)
	var waiting: bool = _pre_match_remaining > 0.0
	_apply_pre_match_lock_state(waiting)
	_sync_pre_match_ui()


func is_pre_match_waiting() -> bool:
	return _pre_match_remaining > 0.0


func get_pre_match_remaining() -> float:
	return _pre_match_remaining


func step_pre_match_countdown(delta: float) -> void:
	if _pre_match_remaining <= 0.0:
		return
	_pre_match_remaining = maxf(0.0, _pre_match_remaining - maxf(0.0, delta))
	_sync_pre_match_ui()
	if _pre_match_remaining <= 0.0:
		_finish_pre_match_wait()


func _finish_pre_match_wait() -> void:
	_pre_match_remaining = 0.0
	_apply_pre_match_lock_state(false)
	_sync_pre_match_ui()
	if is_loadout_menu_open():
		if is_instance_valid(loadout_ui) and loadout_ui.has_method("request_deploy"):
			loadout_ui.call("request_deploy")
		else:
			close_loadout_menu()
		if DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_set_status_message("作戦開始 // MATCH START", 2.5)


func _apply_pre_match_lock_state(locked: bool) -> void:
	if is_instance_valid(squad_roster) and squad_roster.has_method("set_ai_locked"):
		squad_roster.call("set_ai_locked", locked)
	if is_instance_valid(match_manager) and match_manager.has_method("set_pre_match_waiting"):
		match_manager.call("set_pre_match_waiting", locked)


func _sync_pre_match_ui() -> void:
	if is_instance_valid(loadout_ui) and loadout_ui.has_method("set_pre_match_countdown"):
		loadout_ui.call("set_pre_match_countdown", _pre_match_remaining)
	if is_instance_valid(combat_hud) and combat_hud.has_method("set_pre_match_countdown"):
		combat_hud.call("set_pre_match_countdown", _pre_match_remaining)


func get_player_respawn_remaining() -> float:
	return _player_respawn_remaining


func step_player_respawn_countdown(delta: float) -> void:
	if _player_respawn_remaining > 0.0:
		_player_respawn_remaining = maxf(0.0, _player_respawn_remaining - maxf(0.0, delta))
		_sync_loadout_respawn_countdown()
	if is_loadout_menu_open() and not _loadout_in_place_mode:
		_spawn_safety_refresh_timer += maxf(0.0, delta)
		if _spawn_safety_refresh_timer >= 0.25:
			_spawn_safety_refresh_timer = 0.0
			_refresh_loadout_spawn_points()
	else:
		_spawn_safety_refresh_timer = 0.0


func _get_player_respawn_delay() -> float:
	if is_instance_valid(squad_roster) and "player_respawn_delay" in squad_roster:
		return maxf(0.0, float(squad_roster.get("player_respawn_delay")))
	return maxf(0.0, player_respawn_delay)


func _sync_loadout_respawn_countdown() -> void:
	if is_instance_valid(loadout_ui) and loadout_ui.has_method("set_respawn_countdown"):
		loadout_ui.call("set_respawn_countdown", _player_respawn_remaining)


func close_loadout_menu() -> void:
	if is_instance_valid(loadout_ui):
		loadout_ui.close_menu()


func toggle_loadout_menu() -> bool:
	if is_loadout_menu_open():
		close_loadout_menu()
		return false
	return try_open_loadout_menu()


func is_loadout_menu_open() -> bool:
	return is_instance_valid(loadout_ui) and loadout_ui.is_menu_open()


func open_settings_menu() -> void:
	if is_match_result_visible() or is_loadout_menu_open():
		return
	if not is_instance_valid(settings_ui):
		return
	_update_roller_audio(true)
	if settings_ui.has_method("open_menu"):
		settings_ui.call("open_menu", 1)
	else:
		settings_ui.visible = true
	var tree := get_tree()
	if tree != null:
		tree.paused = true
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close_settings_menu() -> void:
	if is_instance_valid(settings_ui):
		if settings_ui.has_method("close_menu"):
			settings_ui.call("close_menu")
		else:
			settings_ui.visible = false
	var tree := get_tree()
	if tree != null and tree.paused:
		tree.paused = false


func toggle_settings_menu() -> void:
	if is_settings_menu_open():
		close_settings_menu()
	else:
		open_settings_menu()


func is_settings_menu_open() -> bool:
	if not is_instance_valid(settings_ui):
		return false
	if settings_ui.has_method("is_menu_open"):
		return bool(settings_ui.call("is_menu_open"))
	return settings_ui.visible


func get_settings_ui() -> Control:
	return settings_ui


func return_to_title() -> void:
	_prepare_shutdown()
	var tree := get_tree()
	if tree != null:
		tree.paused = false
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if tree != null:
		tree.change_scene_to_file(TITLE_SCREEN_PATH)


func _prepare_shutdown() -> void:
	set_physics_process(false)
	set_process(false)
	if is_instance_valid(audio_manager):
		if audio_manager.has_method("stop_all"):
			audio_manager.call("stop_all")
		else:
			audio_manager.update_roller_audio(0.0, false, false)


func is_match_result_visible() -> bool:
	return is_instance_valid(match_result_ui) and match_result_ui.is_result_visible()


func get_active_mech() -> CharacterBody3D:
	return active_mech


func get_battlefield_map() -> Node3D:
	return test_field


func get_camera_rig() -> Node3D:
	return camera_rig


func get_combat_hud() -> CanvasLayer:
	return combat_hud


func get_loadout_ui() -> LoadoutSelectUI:
	return loadout_ui


func get_match_manager() -> MatchManager:
	return match_manager


func get_match_result_ui() -> MatchResultUI:
	return match_result_ui


func get_squad_roster() -> SquadRosterManager:
	return squad_roster


func get_radio_system() -> RadioCommandSystem:
	return radio_system


func get_audio_manager() -> AudioManager:
	return audio_manager


func issue_player_radio_command(command_id: String) -> Dictionary:
	if is_loadout_menu_open() or is_match_result_visible() or is_settings_menu_open():
		return {}
	if not is_instance_valid(radio_system):
		return {}
	if is_instance_valid(match_manager) and match_manager.is_match_ended:
		return {}

	var cmd: String = command_id.strip_edges().to_upper()
	var issuer_pos: Vector3 = active_mech.global_position if is_instance_valid(active_mech) else _get_initial_spawn_transform().origin
	var target_pos: Vector3 = _compute_radio_target_position(cmd, issuer_pos)

	var order: Dictionary = radio_system.issue_command(cmd, issuer_pos, target_pos, 0)
	if order.is_empty():
		return {}

	var ai_order: Dictionary = _normalize_radio_order_for_ai(order)
	var ack_candidates: Array[Node] = []
	if is_instance_valid(squad_roster):
		var friendly_ctrls: Array[Node] = squad_roster.get_all_ai_controllers(0)
		for ctrl in friendly_ctrls:
			if ctrl == null or not is_instance_valid(ctrl):
				continue
			if ctrl.has_method("apply_radio_order"):
				ctrl.call("apply_radio_order", ai_order)
			ack_candidates.append(ctrl)

	_post_radio_acknowledgments(cmd, ack_candidates)

	var label: String = radio_system.get_command_label(cmd)
	_set_status_message("RADIO [%s]: %s" % [cmd, label], 3.0)
	_ai_blackboard_timer = AI_BLACKBOARD_UPDATE_INTERVAL
	return order


func get_current_role_id() -> String:
	return _current_role_id


func get_current_weapon_id() -> String:
	return _current_weapon_id


func get_current_gadget_id() -> String:
	return _current_gadget_id


func get_current_x_gadget_id() -> String:
	return _current_x_gadget_id


func get_current_part_paths() -> Dictionary:
	return _current_part_paths.duplicate()


func get_mech_presets() -> Array[Resource]:
	return _mech_presets.duplicate()


func _load_presets_and_weapons() -> void:
	_mech_presets.clear()
	_preset_by_role.clear()
	_weapon_by_id.clear()

	for w_path in WEAPON_PATHS:
		_index_weapon_path(w_path)

	for p_path in PRESET_PATHS:
		if not ResourceLoader.exists(p_path):
			continue
		var preset := ResourceLoader.load(p_path)
		if preset == null:
			continue
		var role_val: Variant = preset.get("role_id")
		if role_val == null or str(role_val).strip_edges().is_empty():
			continue
		var role_key: String = str(role_val).to_lower().strip_edges()
		_mech_presets.append(preset)
		_preset_by_role[role_key] = preset

		var primary_paths: Variant = preset.get("primary_weapon_paths")
		if primary_paths is Array:
			for wp in primary_paths:
				_index_weapon_path(str(wp))
		var def_wp: Variant = preset.get("default_weapon_path")
		if def_wp != null and not str(def_wp).is_empty():
			_index_weapon_path(str(def_wp))


func _index_weapon_path(weapon_path: String) -> void:
	if weapon_path.is_empty() or not ResourceLoader.exists(weapon_path):
		return
	var res := ResourceLoader.load(weapon_path)
	if res == null:
		return
	var wid_val: Variant = res.get("weapon_id")
	var wid: String = str(wid_val).strip_edges() if wid_val != null else weapon_path.get_file().get_basename()
	if not wid.is_empty():
		_weapon_by_id[wid] = res


func _resolve_weapon_data(preset: Resource, weapon_id: String) -> Resource:
	var key: String = weapon_id.strip_edges()
	if not key.is_empty() and _weapon_by_id.has(key):
		return _weapon_by_id[key] as Resource

	if preset != null:
		var def_path: Variant = preset.get("default_weapon_path")
		if def_path != null and not str(def_path).is_empty() and ResourceLoader.exists(str(def_path)):
			return ResourceLoader.load(str(def_path))
		var paths_val: Variant = preset.get("primary_weapon_paths")
		if paths_val is Array and not paths_val.is_empty():
			var first_path: String = str(paths_val[0])
			if ResourceLoader.exists(first_path):
				return ResourceLoader.load(first_path)
	return null


func _setup_test_field() -> void:
	var map_path: String = INDUSTRIAL_RUINS_MAP_PATH if ResourceLoader.exists(INDUSTRIAL_RUINS_MAP_PATH) else TEST_FIELD_PATH
	if not ResourceLoader.exists(map_path):
		return
	var packed := ResourceLoader.load(map_path) as PackedScene
	if packed == null:
		return
	var instance := packed.instantiate() as Node3D
	if instance == null:
		return
	# Keep node name "TestField" for backward compatibility with Phase 2 integration tests.
	instance.name = "TestField"
	add_child(instance)
	test_field = instance
	_connect_supply_zones()


func _connect_supply_zones() -> void:
	if not is_instance_valid(test_field):
		return
	var zones: Array = []
	if test_field.has_method("get_supply_repair_zones"):
		zones = test_field.call("get_supply_repair_zones")
	else:
		var single := test_field.get_node_or_null("SupplyRepairZone")
		if single != null:
			zones.append(single)

	for z in zones:
		var zone := z as Node
		if zone == null or not is_instance_valid(zone):
			continue
		if zone.has_signal("mech_entered_zone") and not zone.is_connected("mech_entered_zone", _on_supply_zone_entered):
			zone.connect("mech_entered_zone", _on_supply_zone_entered)
		if zone.has_signal("mech_exited_zone") and not zone.is_connected("mech_exited_zone", _on_supply_zone_exited):
			zone.connect("mech_exited_zone", _on_supply_zone_exited)
		if zone.has_signal("mech_serviced") and not zone.is_connected("mech_serviced", _on_supply_zone_serviced):
			zone.connect("mech_serviced", _on_supply_zone_serviced)


func _setup_input_provider() -> void:
	input_provider = PlayerInputProvider.new()
	input_provider.name = "PlayerInputProvider"
	add_child(input_provider)
	input_provider.look_delta.connect(_on_look_delta)
	input_provider.switch_mech_requested.connect(_on_switch_mech_requested)
	input_provider.radio_requested.connect(_on_radio_requested)


func _setup_camera_rig() -> void:
	if not ResourceLoader.exists(CAMERA_RIG_PATH):
		return
	var packed := ResourceLoader.load(CAMERA_RIG_PATH) as PackedScene
	if packed == null:
		return
	var instance := packed.instantiate() as Node3D
	if instance == null:
		return
	instance.name = "TpsCameraRig"
	add_child(instance)
	camera_rig = instance

	if camera_rig.has_method("get_camera"):
		var rig_cam := camera_rig.call("get_camera") as Camera3D
		if rig_cam != null:
			rig_cam.current = true
			if fallback_camera != null:
				fallback_camera.current = false


func _setup_combat_hud() -> void:
	if not ResourceLoader.exists(COMBAT_HUD_PATH):
		return
	var packed := ResourceLoader.load(COMBAT_HUD_PATH) as PackedScene
	if packed == null:
		return
	var instance := packed.instantiate() as CanvasLayer
	if instance == null:
		return
	instance.name = "CombatHUD"
	add_child(instance)
	combat_hud = instance

	if fallback_hud != null:
		fallback_hud.visible = false

	if is_instance_valid(camera_rig) and camera_rig.has_method("get_crosshair_screen_ratio") and combat_hud.has_method("set_crosshair_screen_ratio"):
		combat_hud.call("set_crosshair_screen_ratio", camera_rig.call("get_crosshair_screen_ratio"))


func _setup_loadout_ui() -> void:
	loadout_ui = get_node_or_null("LoadoutLayer/LoadoutSelectUI") as LoadoutSelectUI
	if loadout_ui == null and ResourceLoader.exists(LOADOUT_UI_PATH):
		var packed := ResourceLoader.load(LOADOUT_UI_PATH) as PackedScene
		if packed != null:
			var layer := CanvasLayer.new()
			layer.name = "LoadoutLayer"
			layer.layer = 20
			add_child(layer)
			loadout_ui = packed.instantiate() as LoadoutSelectUI
			if loadout_ui != null:
				layer.add_child(loadout_ui)

	if is_instance_valid(loadout_ui):
		loadout_ui.visible = false
		if not _mech_presets.is_empty():
			loadout_ui.set_presets(_mech_presets)
		if not loadout_ui.deploy_requested.is_connected(_on_loadout_deploy_requested):
			loadout_ui.deploy_requested.connect(_on_loadout_deploy_requested)
		if not loadout_ui.menu_closed.is_connected(_on_loadout_menu_closed):
			loadout_ui.menu_closed.connect(_on_loadout_menu_closed)


func _setup_match_result_ui() -> void:
	match_result_ui = get_node_or_null("ResultLayer/MatchResultUI") as MatchResultUI
	if match_result_ui == null and ResourceLoader.exists(MATCH_RESULT_UI_PATH):
		var packed := ResourceLoader.load(MATCH_RESULT_UI_PATH) as PackedScene
		if packed != null:
			var layer := CanvasLayer.new()
			layer.name = "ResultLayer"
			layer.layer = 25
			add_child(layer)
			match_result_ui = packed.instantiate() as MatchResultUI
			if match_result_ui != null:
				layer.add_child(match_result_ui)

	if is_instance_valid(match_result_ui):
		match_result_ui.hide_result()
		if not match_result_ui.rematch_requested.is_connected(_on_rematch_requested):
			match_result_ui.rematch_requested.connect(_on_rematch_requested)
		if match_result_ui.has_signal("return_to_title_requested") and not match_result_ui.is_connected("return_to_title_requested", return_to_title):
			match_result_ui.connect("return_to_title_requested", return_to_title)


func _setup_settings_ui() -> void:
	settings_ui = get_node_or_null("SettingsLayer/SettingsUI") as Control
	if settings_ui == null and ResourceLoader.exists(SETTINGS_UI_PATH):
		var packed := ResourceLoader.load(SETTINGS_UI_PATH) as PackedScene
		if packed != null:
			var layer := CanvasLayer.new()
			layer.name = "SettingsLayer"
			layer.layer = 30
			layer.process_mode = Node.PROCESS_MODE_ALWAYS
			add_child(layer)
			var instance := packed.instantiate() as Control
			if instance != null:
				instance.process_mode = Node.PROCESS_MODE_ALWAYS
				layer.add_child(instance)
				settings_ui = instance

	if is_instance_valid(settings_ui):
		settings_ui.visible = false
		if settings_ui.has_signal("closed") and not settings_ui.is_connected("closed", _on_settings_menu_closed):
			settings_ui.connect("closed", _on_settings_menu_closed)
		if settings_ui.has_signal("return_to_title_requested") and not settings_ui.is_connected("return_to_title_requested", return_to_title):
			settings_ui.connect("return_to_title_requested", return_to_title)
		if settings_ui.has_signal("quit_game_requested") and not settings_ui.is_connected("quit_game_requested", _on_quit_game_requested):
			settings_ui.connect("quit_game_requested", _on_quit_game_requested)


func _get_settings_manager() -> Node:
	return get_node_or_null("/root/SettingsManager")


func _setup_settings_manager_bindings() -> void:
	var sm: Node = _get_settings_manager()
	if sm == null:
		return
	if is_instance_valid(input_provider) and "mouse_sensitivity" in sm:
		input_provider.mouse_sensitivity = float(sm.get("mouse_sensitivity"))
	if sm.has_method("apply_graphics_quality"):
		sm.call("apply_graphics_quality", self)
	if sm.has_signal("settings_changed") and not sm.is_connected("settings_changed", _on_settings_changed):
		sm.connect("settings_changed", _on_settings_changed)


func _on_settings_changed(_snapshot: Dictionary) -> void:
	var sm: Node = _get_settings_manager()
	if sm == null:
		return
	if is_instance_valid(input_provider) and "mouse_sensitivity" in sm:
		input_provider.mouse_sensitivity = float(sm.get("mouse_sensitivity"))
	if sm.has_method("apply_graphics_quality"):
		sm.call("apply_graphics_quality", self)


func _on_settings_menu_closed() -> void:
	var tree := get_tree()
	if tree != null:
		tree.paused = false
	if DisplayServer.get_name() != "headless" and not is_loadout_menu_open() and not is_match_result_visible():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_quit_game_requested() -> void:
	_prepare_shutdown()
	var tree := get_tree()
	if tree != null:
		tree.paused = false
		tree.quit()


func _setup_match_manager() -> void:
	match_manager = get_node_or_null("MatchManager") as MatchManager
	if match_manager == null:
		match_manager = MatchManager.new()
		match_manager.name = "MatchManager"
		add_child(match_manager)

	var plants: Array = []
	var friendly_spawn: Transform3D = _get_initial_spawn_transform()
	var enemy_spawn: Transform3D = Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, -96.0))
	_friendly_core = null
	_enemy_core = null

	if is_instance_valid(test_field):
		if test_field.has_method("get_relay_plants"):
			var map_plants: Variant = test_field.call("get_relay_plants")
			if map_plants is Array:
				plants = map_plants
		if test_field.has_method("get_base_core"):
			_friendly_core = test_field.call("get_base_core", 0) as BaseCore
			_enemy_core = test_field.call("get_base_core", 1) as BaseCore
		if test_field.has_method("get_base_spawn_transform"):
			friendly_spawn = test_field.call("get_base_spawn_transform", 0)
			enemy_spawn = test_field.call("get_base_spawn_transform", 1)

	_relay_plants = plants.duplicate()
	_nav_graph = null
	if is_instance_valid(test_field) and test_field.has_method("get_nav_graph"):
		_nav_graph = test_field.call("get_nav_graph") as Node

	if not match_manager.match_state_updated.is_connected(_on_match_state_updated):
		match_manager.match_state_updated.connect(_on_match_state_updated)
	if not match_manager.match_ended.is_connected(_on_match_ended):
		match_manager.match_ended.connect(_on_match_ended)

	match_manager.setup_match(plants, _friendly_core, _enemy_core, friendly_spawn, enemy_spawn)
	_refresh_loadout_spawn_points()


func _setup_audio_manager() -> void:
	audio_manager = get_node_or_null("AudioManager") as AudioManager
	if audio_manager == null:
		audio_manager = AudioManager.new()
		audio_manager.name = "AudioManager"
		add_child(audio_manager)
	if not audio_manager.is_in_group("audio_manager"):
		audio_manager.add_to_group("audio_manager")
	audio_manager.start_ambience()


func _setup_vfx_pool_manager() -> void:
	vfx_pool_manager = get_node_or_null("VfxPoolManager")
	if vfx_pool_manager == null and ResourceLoader.exists(VFX_POOL_MANAGER_PATH):
		var pool_res: Resource = ResourceLoader.load(VFX_POOL_MANAGER_PATH)
		if pool_res is Script and (pool_res as Script).can_instantiate():
			var inst: Variant = (pool_res as Script).new()
			if inst is Node:
				vfx_pool_manager = inst as Node
				vfx_pool_manager.name = "VfxPoolManager"
				add_child(vfx_pool_manager)
			elif inst is Object and not (inst is RefCounted):
				(inst as Object).free()
	if is_instance_valid(vfx_pool_manager):
		if not vfx_pool_manager.is_in_group("vfx_pool_manager"):
			vfx_pool_manager.add_to_group("vfx_pool_manager")
		if vfx_pool_manager.has_method("warmup"):
			vfx_pool_manager.call("warmup")


func _setup_radio_system() -> void:
	radio_system = get_node_or_null("RadioCommandSystem") as RadioCommandSystem
	if radio_system == null:
		radio_system = RadioCommandSystem.new()
		radio_system.name = "RadioCommandSystem"
		add_child(radio_system)

	if not radio_system.radio_command_issued.is_connected(_on_radio_command_issued):
		radio_system.radio_command_issued.connect(_on_radio_command_issued)

	if is_instance_valid(combat_hud) and combat_hud.has_method("bind_radio_system"):
		combat_hud.call("bind_radio_system", radio_system)


func _setup_squad_roster() -> void:
	squad_roster = get_node_or_null("SquadRosterManager") as SquadRosterManager
	if squad_roster == null:
		squad_roster = SquadRosterManager.new()
		squad_roster.name = "SquadRosterManager"
		add_child(squad_roster)

	_squad_mech_root = get_node_or_null("SquadMechs") as Node3D
	if _squad_mech_root == null:
		_squad_mech_root = Node3D.new()
		_squad_mech_root.name = "SquadMechs"
		add_child(_squad_mech_root)

	squad_roster.setup_squads(_squad_mech_root, match_manager, _preset_by_role)


func _configure_hud_minimap() -> void:
	if not is_instance_valid(combat_hud) or not combat_hud.has_method("configure_minimap"):
		return
	var min_xz := Vector2(-80.0, -120.0)
	var max_xz := Vector2(80.0, 120.0)
	var obstacles: Array = []

	if is_instance_valid(test_field):
		if test_field.has_method("get_map_bounds"):
			var bounds_val: Variant = test_field.call("get_map_bounds")
			if bounds_val is Dictionary:
				var bounds: Dictionary = bounds_val
				var min_v: Variant = bounds.get("min_xz", min_xz)
				var max_v: Variant = bounds.get("max_xz", max_xz)
				if min_v is Vector2:
					min_xz = min_v
				if max_v is Vector2:
					max_xz = max_v
		if test_field.has_method("get_minimap_obstacles"):
			var obs_val: Variant = test_field.call("get_minimap_obstacles")
			if obs_val is Array:
				obstacles = obs_val

	combat_hud.call("configure_minimap", min_xz, max_xz, obstacles)


func _refresh_loadout_spawn_points() -> void:
	if not is_instance_valid(loadout_ui) or not is_instance_valid(match_manager):
		return
	var points: Array[Dictionary] = match_manager.get_available_spawn_points(0)
	loadout_ui.set_spawn_points(points)


func _resolve_selected_spawn_transform() -> Transform3D:
	if is_instance_valid(match_manager) and is_instance_valid(loadout_ui):
		var chosen_id: String = loadout_ui.get_selected_spawn_id()
		var points: Array[Dictionary] = match_manager.get_available_spawn_points(0)
		for sp in points:
			if str(sp.get("id", "")) == chosen_id and bool(sp.get("is_safe", true)):
				var tf: Variant = sp.get("transform", null)
				if tf is Transform3D:
					return tf
		# Chosen plant is unsafe or unavailable; fall back to another safe plant, then BASE
		for sp in points:
			if not bool(sp.get("is_base", false)) and bool(sp.get("is_safe", true)):
				var safe_tf: Variant = sp.get("transform", null)
				if safe_tf is Transform3D:
					return safe_tf
		for sp in points:
			if bool(sp.get("is_base", false)):
				var base_tf: Variant = sp.get("transform", null)
				if base_tf is Transform3D:
					return base_tf
	return _get_initial_spawn_transform()


func _spawn_mech(index: int, preserve_transform: bool) -> void:
	if index < 0 or index >= MECH_PATHS.size():
		return
	_spawn_mech_from_path(MECH_PATHS[index], preserve_transform, null, null, null)


func _spawn_mech_from_path(
	mech_path: String,
	preserve_transform: bool,
	preset: Resource,
	weapon_data: Resource,
	explicit_spawn_transform: Variant = null,
	q_gadget_id: String = "",
	x_gadget_id: String = "",
	part_paths: Dictionary = {},
	preserve_hp_ratios: Dictionary = {}
) -> bool:
	var spawn_xform: Transform3D = _get_initial_spawn_transform()
	if explicit_spawn_transform is Transform3D:
		spawn_xform = explicit_spawn_transform
	elif preserve_transform and is_instance_valid(active_mech):
		spawn_xform = active_mech.global_transform
		spawn_xform.origin.y += 0.25

	_unbind_active_mech()

	if not ResourceLoader.exists(mech_path):
		_set_status_message("MECH SCENE MISSING: " + mech_path, 4.0)
		return false

	var packed := ResourceLoader.load(mech_path) as PackedScene
	if packed == null:
		_set_status_message("FAILED TO LOAD MECH: " + mech_path, 4.0)
		return false

	var instance := packed.instantiate() as CharacterBody3D
	if instance == null:
		_set_status_message("INVALID MECH ROOT: " + mech_path, 4.0)
		return false

	if "team_id" in instance:
		instance.set("team_id", 0)

	add_child(instance)
	instance.global_transform = spawn_xform
	active_mech = instance

	if preset != null and active_mech.has_method("apply_preset"):
		active_mech.call("apply_preset", preset, weapon_data, q_gadget_id, x_gadget_id, part_paths)
	else:
		if not q_gadget_id.is_empty() and active_mech.has_method("set_q_gadget"):
			active_mech.call("set_q_gadget", q_gadget_id)
		if not x_gadget_id.is_empty() and active_mech.has_method("set_x_gadget"):
			active_mech.call("set_x_gadget", x_gadget_id)
		if not part_paths.is_empty() and active_mech.has_method("apply_at_parts"):
			active_mech.call("apply_at_parts", part_paths)

	if not preserve_hp_ratios.is_empty():
		_apply_preserved_hp_ratios(active_mech, preserve_hp_ratios)
		if active_mech.has_method("resupply_ammo"):
			active_mech.call("resupply_ammo", 1.0, true)

	if active_mech.has_signal("weapon_fired"):
		active_mech.connect("weapon_fired", _on_mech_weapon_fired)

	if is_instance_valid(camera_rig) and camera_rig.has_method("set_target"):
		var pivot := active_mech.get_node_or_null("CameraPivot") as Node3D
		camera_rig.call("set_target", pivot if pivot != null else active_mech)

	_bind_active_mech_part_damage()
	_bind_active_mech_pile_bunker()

	if is_instance_valid(combat_hud) and combat_hud.has_method("set_supply_status"):
		combat_hud.call("set_supply_status", "", false)

	var mech_name: String = "MECH"
	if preset != null and preset.get("display_name") != null and not str(preset.get("display_name")).is_empty():
		mech_name = str(preset.get("display_name"))
	elif active_mech.has_method("get_mech_display_name"):
		mech_name = str(active_mech.call("get_mech_display_name"))
	_set_status_message("DEPLOYED: " + mech_name, 2.5)
	return true


func _unbind_active_mech() -> void:
	if _bound_pile_bunker != null and is_instance_valid(_bound_pile_bunker):
		if _bound_pile_bunker.has_signal("camera_zoom_changed") and _bound_pile_bunker.is_connected("camera_zoom_changed", _on_pile_bunker_camera_zoom_changed):
			_bound_pile_bunker.disconnect("camera_zoom_changed", _on_pile_bunker_camera_zoom_changed)
		if _bound_pile_bunker.has_signal("camera_shake_requested") and _bound_pile_bunker.is_connected("camera_shake_requested", _on_pile_bunker_camera_shake_requested):
			_bound_pile_bunker.disconnect("camera_shake_requested", _on_pile_bunker_camera_shake_requested)
	_bound_pile_bunker = null
	if is_instance_valid(camera_rig) and camera_rig.has_method("set_pile_bunker_zoom"):
		camera_rig.call("set_pile_bunker_zoom", false, 0.0)

	if _bound_part_component != null and is_instance_valid(_bound_part_component):
		if _bound_part_component.has_signal("part_broken") and _bound_part_component.is_connected("part_broken", _on_player_part_broken):
			_bound_part_component.disconnect("part_broken", _on_player_part_broken)
		if _bound_part_component.has_signal("mech_destroyed") and _bound_part_component.is_connected("mech_destroyed", _on_player_mech_destroyed):
			_bound_part_component.disconnect("mech_destroyed", _on_player_mech_destroyed)
	_bound_part_component = null

	if is_instance_valid(active_mech):
		if active_mech.has_signal("weapon_fired") and active_mech.is_connected("weapon_fired", _on_mech_weapon_fired):
			active_mech.disconnect("weapon_fired", _on_mech_weapon_fired)
		active_mech.queue_free()
		active_mech = null


func _bind_active_mech_part_damage() -> void:
	var part_comp: Node = null
	if is_instance_valid(active_mech):
		if active_mech.has_method("get_part_damage_component"):
			part_comp = active_mech.call("get_part_damage_component") as Node
		if part_comp == null:
			part_comp = active_mech.get_node_or_null("PartDamageComponent")

	_bound_part_component = part_comp
	if is_instance_valid(combat_hud) and combat_hud.has_method("bind_part_damage_component"):
		combat_hud.call("bind_part_damage_component", part_comp)

	if part_comp != null and is_instance_valid(part_comp):
		if part_comp.has_signal("part_broken") and not part_comp.is_connected("part_broken", _on_player_part_broken):
			part_comp.connect("part_broken", _on_player_part_broken)
		if part_comp.has_signal("mech_destroyed") and not part_comp.is_connected("mech_destroyed", _on_player_mech_destroyed):
			part_comp.connect("mech_destroyed", _on_player_mech_destroyed)


func _bind_active_mech_pile_bunker() -> void:
	var pb: Node = null
	if is_instance_valid(active_mech):
		if active_mech.has_method("get_pile_bunker_component"):
			pb = active_mech.call("get_pile_bunker_component") as Node
		if pb == null:
			pb = active_mech.get_node_or_null("PileBunkerComponent")

	_bound_pile_bunker = pb
	if pb != null and is_instance_valid(pb):
		if pb.has_signal("camera_zoom_changed") and not pb.is_connected("camera_zoom_changed", _on_pile_bunker_camera_zoom_changed):
			pb.connect("camera_zoom_changed", _on_pile_bunker_camera_zoom_changed)
		if pb.has_signal("camera_shake_requested") and not pb.is_connected("camera_shake_requested", _on_pile_bunker_camera_shake_requested):
			pb.connect("camera_shake_requested", _on_pile_bunker_camera_shake_requested)


func _on_pile_bunker_camera_zoom_changed(active: bool, zoom_amount: float) -> void:
	if is_instance_valid(camera_rig) and camera_rig.has_method("set_pile_bunker_zoom"):
		camera_rig.call("set_pile_bunker_zoom", active, zoom_amount)


func _on_pile_bunker_camera_shake_requested(trauma: float) -> void:
	if is_instance_valid(camera_rig) and camera_rig.has_method("add_shake"):
		camera_rig.call("add_shake", trauma)


func _get_initial_spawn_transform() -> Transform3D:
	if is_instance_valid(test_field):
		if test_field.has_method("get_base_spawn_transform"):
			return test_field.call("get_base_spawn_transform", 0)
		if test_field.has_method("get_spawn_transform"):
			return test_field.call("get_spawn_transform")
	return Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, 18.0))


func _update_hud() -> void:
	var mech_name: String = "NO MECH"
	var speed_mps: float = 0.0
	var is_drifting: bool = false
	var is_anchored: bool = false
	var weapon_status: Dictionary = {}

	if is_instance_valid(active_mech):
		if active_mech.has_method("get_mech_display_name"):
			mech_name = str(active_mech.call("get_mech_display_name"))
		if active_mech.has_method("get_speed_mps"):
			speed_mps = float(active_mech.call("get_speed_mps"))
		if active_mech.has_method("is_drifting"):
			is_drifting = bool(active_mech.call("is_drifting"))
		if active_mech.has_method("is_anchored"):
			is_anchored = bool(active_mech.call("is_anchored"))
		if active_mech.has_method("get_weapon_status"):
			var ws: Variant = active_mech.call("get_weapon_status")
			if ws is Dictionary:
				weapon_status = ws

	var hud_data: Dictionary = {
		"mech_name": mech_name,
		"speed_mps": speed_mps,
		"is_drifting": is_drifting,
		"is_anchored": is_anchored,
		"weapon_id": str(weapon_status.get("weapon_id", "")),
		"weapon_name": str(weapon_status.get("weapon_name", "UNARMED")),
		"ammo_in_mag": int(weapon_status.get("ammo_in_mag", 0)),
		"mag_size": int(weapon_status.get("mag_size", 0)),
		"reserve_ammo": int(weapon_status.get("reserve_ammo", 0)),
		"is_reloading": bool(weapon_status.get("is_reloading", false)),
		"reload_progress": float(weapon_status.get("reload_progress", 0.0)),
		"out_of_ammo": bool(weapon_status.get("out_of_ammo", false)),
		"spread_deg": float(weapon_status.get("spread_deg", 0.0)),
		"is_melee": bool(weapon_status.get("is_melee", false)),
		"cooldown_remaining": float(weapon_status.get("cooldown_remaining", 0.0)),
		"cooldown_max": float(weapon_status.get("cooldown_max", 0.0)),
		"pile_state": str(weapon_status.get("pile_state", "")),
		"pile_integrity_locked": bool(weapon_status.get("is_integrity_locked", false)),
		"status_message": _status_message,
	}
	if weapon_status.has("is_ready") or bool(weapon_status.get("is_melee", false)):
		hud_data["pile_ready"] = bool(weapon_status.get("is_ready", true))

	if is_instance_valid(combat_hud) and combat_hud.has_method("update_hud"):
		combat_hud.call("update_hud", hud_data)
	elif fallback_status_label != null:
		fallback_status_label.text = "%s | %.1f m/s" % [mech_name, speed_mps]


func _update_muzzle_reticle(aim_world_point: Vector3, enabled: bool) -> void:
	if not is_instance_valid(combat_hud) or not combat_hud.has_method("update_muzzle_reticle"):
		return
	if not enabled or not is_instance_valid(active_mech) or not active_mech.is_inside_tree():
		combat_hud.call("update_muzzle_reticle", Vector3.ZERO, false, false, false)
		return

	var muzzle: Node3D = null
	var wc_val: Variant = active_mech.get("weapon_controller")
	if wc_val is WeaponController and is_instance_valid(wc_val):
		muzzle = (wc_val as WeaponController).get_muzzle_node()
	if muzzle == null or not muzzle.is_inside_tree():
		combat_hud.call("update_muzzle_reticle", Vector3.ZERO, false, false, false)
		return

	var muzzle_pos: Vector3 = muzzle.global_position
	var to_aim: Vector3 = aim_world_point - muzzle_pos
	var aim_dist: float = to_aim.length()
	if aim_dist < 0.25:
		combat_hud.call("update_muzzle_reticle", Vector3.ZERO, false, false, false)
		return

	var impact_pos: Vector3 = aim_world_point
	var is_blocked: bool = false
	var world: World3D = get_world_3d()
	if world != null and world.direct_space_state != null:
		var excluded: Array[RID] = []
		if active_mech is MechBase:
			excluded = (active_mech as MechBase).get_collision_rids()
		elif active_mech.has_method("get_collision_rids"):
			var cached_rids: Variant = active_mech.call("get_collision_rids")
			if cached_rids is Array:
				excluded.assign(cached_rids)
		else:
			if active_mech is CollisionObject3D:
				excluded.append((active_mech as CollisionObject3D).get_rid())
			for child in active_mech.find_children("", "CollisionObject3D", true, false):
				if child is CollisionObject3D:
					var rid: RID = (child as CollisionObject3D).get_rid()
					if not excluded.has(rid):
						excluded.append(rid)

		if _muzzle_reticle_ray_query == null:
			_muzzle_reticle_ray_query = PhysicsRayQueryParameters3D.new()
			_muzzle_reticle_ray_query.collide_with_bodies = true
			_muzzle_reticle_ray_query.collide_with_areas = false
		_muzzle_reticle_ray_query.from = muzzle_pos
		_muzzle_reticle_ray_query.to = aim_world_point
		_muzzle_reticle_ray_query.exclude = excluded
		var hit: Dictionary = world.direct_space_state.intersect_ray(_muzzle_reticle_ray_query)
		if not hit.is_empty() and hit.has("position"):
			var hit_pos: Vector3 = hit["position"] as Vector3
			var hit_dist: float = muzzle_pos.distance_to(hit_pos)
			impact_pos = hit_pos
			if hit_dist < aim_dist - 1.5:
				is_blocked = true

	var is_soft_assisted: bool = false
	if is_instance_valid(camera_rig) and camera_rig.has_method("get_soft_aim_target"):
		is_soft_assisted = camera_rig.call("get_soft_aim_target") != null

	combat_hud.call("update_muzzle_reticle", impact_pos, true, is_blocked, is_soft_assisted)


func _update_tactical_hud(aim_yaw: float, delta: float = 0.0, force_minimap: bool = false) -> void:
	if not is_instance_valid(combat_hud):
		return

	var snapshot: Dictionary = {}
	if is_instance_valid(match_manager):
		snapshot = match_manager.get_snapshot()
		if combat_hud.has_method("update_match_state"):
			combat_hud.call("update_match_state", snapshot)

	if combat_hud.has_method("update_minimap"):
		_minimap_update_timer += maxf(0.0, delta)
		if not force_minimap and _minimap_initialized and _minimap_update_timer < MINIMAP_UPDATE_INTERVAL:
			return
		_minimap_update_timer = 0.0
		_minimap_initialized = true
		var player_pos: Vector3 = active_mech.global_position if is_instance_valid(active_mech) else Vector3.ZERO
		var player_yaw: float = aim_yaw
		if not is_instance_valid(camera_rig) and is_instance_valid(active_mech):
			player_yaw = active_mech.global_rotation.y

		var plants: Array = []
		var plants_val: Variant = snapshot.get("plants", [])
		if plants_val is Array:
			plants = plants_val

		var cores: Array = []
		if _friendly_core != null and is_instance_valid(_friendly_core):
			cores.append(_friendly_core.get_state_dict())
		if _enemy_core != null and is_instance_valid(_enemy_core):
			cores.append(_enemy_core.get_state_dict())

		var units: Array = []
		if is_instance_valid(squad_roster):
			units = squad_roster.get_minimap_units(active_mech)

		var recon_sensors: Array = _collect_minimap_recon_sensors()
		combat_hud.call("update_minimap", player_pos, player_yaw, plants, cores, units, recon_sensors)


func _collect_minimap_recon_sensors() -> Array:
	var sensors: Array = []
	if not is_inside_tree():
		return sensors
	var tree: SceneTree = get_tree()
	if tree == null:
		return sensors
	for node in tree.get_nodes_in_group("recon_sensors"):
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		if "is_expired" in node and bool(node.get("is_expired")):
			continue
		if node.has_method("is_alive") and not bool(node.call("is_alive")):
			continue
		var s3d := node as Node3D
		var s_team: int = int(node.get("team_id")) if "team_id" in node else -1
		var s_radius: float = float(node.get("sensor_radius")) if "sensor_radius" in node else 35.0
		sensors.append({
			"team_id": s_team,
			"position": s3d.global_position if s3d.is_inside_tree() else s3d.position,
			"radius": s_radius,
		})
	return sensors


func _set_status_message(msg: String, duration: float) -> void:
	_status_message = msg
	_status_timer = duration


func _trigger_ammo_pack() -> void:
	if not is_instance_valid(active_mech) or not active_mech.has_method("deploy_ammo_pack"):
		return
	var pack: Variant = active_mech.call("deploy_ammo_pack")
	if pack != null:
		_set_status_message("AMMO PACK DEPLOYED", 2.0)


func _on_look_delta(delta_yaw: float, delta_pitch: float) -> void:
	if is_loadout_menu_open() or is_match_result_visible() or is_settings_menu_open():
		return
	if is_instance_valid(camera_rig) and camera_rig.has_method("apply_look_delta"):
		camera_rig.call("apply_look_delta", delta_yaw, delta_pitch)


func _on_switch_mech_requested() -> void:
	if is_match_result_visible() or is_settings_menu_open():
		return
	toggle_loadout_menu()


func _on_radio_requested(slot: int) -> void:
	if is_loadout_menu_open() or is_match_result_visible() or is_settings_menu_open():
		return
	var cmd: String = str(RADIO_SLOT_COMMANDS.get(slot, ""))
	if not cmd.is_empty():
		issue_player_radio_command(cmd)
		return
	var msg: String = str(RADIO_MESSAGES.get(slot, "RADIO [%d]" % slot))
	_set_status_message(msg, 3.0)


func _on_mech_weapon_fired(recoil_strength: float) -> void:
	if is_instance_valid(camera_rig) and camera_rig.has_method("add_recoil"):
		camera_rig.call("add_recoil", recoil_strength)


func _on_loadout_deploy_requested(role_id: String, weapon_id: String) -> void:
	var gadget_id: String = loadout_ui.get_selected_gadget_id() if is_instance_valid(loadout_ui) and loadout_ui.has_method("get_selected_gadget_id") else ""
	var x_gadget_id: String = loadout_ui.get_selected_x_gadget_id() if is_instance_valid(loadout_ui) and loadout_ui.has_method("get_selected_x_gadget_id") else ""
	var part_paths: Dictionary = loadout_ui.get_selected_part_paths() if is_instance_valid(loadout_ui) and loadout_ui.has_method("get_selected_part_paths") else {}

	if _loadout_in_place_mode:
		if not is_player_in_friendly_supply_zone() and get_player_loadout_station() == null:
			_loadout_in_place_mode = false
			_loadout_opened_station = null
			_show_loadout_denied_feedback()
			if DisplayServer.get_name() != "headless":
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return
		var old_mech: Node = active_mech
		var saved_tf: Transform3D = active_mech.global_transform if is_instance_valid(active_mech) else _get_initial_spawn_transform()
		var saved_ratios: Dictionary = _capture_active_mech_hp_ratios()
		var station_ref: Node = _loadout_opened_station if is_instance_valid(_loadout_opened_station) else get_player_loadout_station()
		_loadout_in_place_mode = false
		_loadout_opened_station = null
		if station_ref != null and is_instance_valid(station_ref) and old_mech != null and is_instance_valid(old_mech):
			if station_ref.has_method("unregister_mech"):
				station_ref.call("unregister_mech", old_mech)
		deploy_loadout(role_id, weapon_id, false, saved_tf, gadget_id, x_gadget_id, part_paths, saved_ratios)
		if station_ref != null and is_instance_valid(station_ref) and is_instance_valid(active_mech):
			if station_ref.has_method("register_mech"):
				station_ref.call("register_mech", active_mech)
		if DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return

	if _player_respawn_remaining > 0.0:
		if is_instance_valid(loadout_ui):
			loadout_ui.visible = true
			_sync_loadout_respawn_countdown()
		return
	var spawn_tf: Transform3D = _resolve_selected_spawn_transform()
	var deployed: bool = deploy_loadout(role_id, weapon_id, false, spawn_tf, gadget_id, x_gadget_id, part_paths)
	if deployed and _player_awaiting_respawn_deploy:
		_player_awaiting_respawn_deploy = false
		if is_instance_valid(active_mech) and active_mech.has_method("set_spawn_protection"):
			active_mech.call("set_spawn_protection", 2.5)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_loadout_menu_closed() -> void:
	_loadout_in_place_mode = false
	_loadout_opened_station = null
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _collect_all_supply_zones() -> Array:
	var zones: Array = []
	if is_instance_valid(test_field) and test_field.has_method("get_supply_repair_zones"):
		var map_zones: Variant = test_field.call("get_supply_repair_zones")
		if map_zones is Array:
			for z in map_zones:
				if z != null and is_instance_valid(z) and not zones.has(z):
					zones.append(z)
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			for z in tree.get_nodes_in_group("supply_repair_zones"):
				if z != null and is_instance_valid(z) and not zones.has(z):
					zones.append(z)
	return zones


func _get_active_mech_part_damage() -> PartDamageComponent:
	if not is_instance_valid(active_mech):
		return null
	if active_mech.has_method("get_part_damage_component"):
		return active_mech.call("get_part_damage_component") as PartDamageComponent
	return active_mech.get_node_or_null("PartDamageComponent") as PartDamageComponent


func _capture_active_mech_hp_ratios() -> Dictionary:
	var pdc: PartDamageComponent = _get_active_mech_part_damage()
	if pdc == null:
		return {}
	return {
		PartDamageComponent.PART_TORSO: pdc.get_part_hp_ratio(PartDamageComponent.PART_TORSO),
		PartDamageComponent.PART_LEGS: pdc.get_part_hp_ratio(PartDamageComponent.PART_LEGS),
		PartDamageComponent.PART_ARMS: pdc.get_part_hp_ratio(PartDamageComponent.PART_ARMS),
	}


func _apply_preserved_hp_ratios(mech: Node, ratios: Dictionary) -> void:
	if mech == null or not is_instance_valid(mech) or ratios.is_empty():
		return
	var pdc: PartDamageComponent = null
	if mech.has_method("get_part_damage_component"):
		pdc = mech.call("get_part_damage_component") as PartDamageComponent
	if pdc == null:
		pdc = mech.get_node_or_null("PartDamageComponent") as PartDamageComponent
	if pdc == null:
		return

	for part_name: String in PartDamageComponent.ALL_PARTS:
		if not ratios.has(part_name):
			continue
		var ratio: float = clampf(float(ratios[part_name]), 0.0, 1.0)
		var max_hp: float = pdc.get_part_max_hp(part_name)
		var target_hp: float = max_hp * ratio
		if part_name == PartDamageComponent.PART_TORSO and ratio > 0.0:
			target_hp = maxf(target_hp, 1.0)
		var dmg_needed: float = maxf(0.0, max_hp - target_hp)
		if dmg_needed > 0.001:
			pdc.apply_damage(part_name, dmg_needed)

	var vfx_node: Node = mech.get_node_or_null("DamageStatusVFX")
	if vfx_node != null and vfx_node.has_method("sync_from_component"):
		vfx_node.call("sync_from_component", pdc)


func _validate_in_place_loadout_menu() -> void:
	if not is_loadout_menu_open() or not _loadout_in_place_mode:
		return
	if is_player_in_friendly_supply_zone():
		return
	if get_player_loadout_station() != null:
		return
	close_loadout_menu()
	_set_status_message("補給エリアを離れたため換装メニューを閉じました", 2.5)


func _show_loadout_denied_feedback() -> void:
	_loadout_denied_prompt_timer = 2.5
	_set_status_message(LOADOUT_DENIED_MESSAGE, 2.5)
	if is_instance_valid(combat_hud) and combat_hud.has_method("set_station_prompt"):
		combat_hud.call("set_station_prompt", LOADOUT_DENIED_MESSAGE, Color(1.0, 0.55, 0.3))


func _update_station_hud_prompt() -> void:
	if not is_instance_valid(combat_hud):
		return
	if not combat_hud.has_method("set_station_prompt") or not combat_hud.has_method("clear_station_prompt"):
		return

	if is_instance_valid(active_mech) and is_inside_tree():
		var pdc: PartDamageComponent = _get_active_mech_part_damage()
		var mech_alive: bool = (pdc == null) or (not pdc.is_destroyed())
		if mech_alive:
			var tree: SceneTree = get_tree()
			var inside_station: Node = null
			if tree != null:
				for station in tree.get_nodes_in_group("plant_supply_stations"):
					if station == null or not is_instance_valid(station):
						continue
					if station.has_method("is_mech_inside") and bool(station.call("is_mech_inside", active_mech)):
						inside_station = station
						break
			if inside_station != null:
				_loadout_denied_prompt_timer = 0.0
				var player_team: int = int(active_mech.get("team_id")) if "team_id" in active_mech else 0
				var owner_team: int = int(inside_station.call("get_owner_team")) if inside_station.has_method("get_owner_team") else -1
				var stype: String = str(inside_station.call("get_station_type")) if inside_station.has_method("get_station_type") else "ammo_loadout"
				if owner_team != player_team:
					combat_hud.call("set_station_prompt", "未制圧 / 敵エリアのため使用不可", Color(1.0, 0.42, 0.32))
					return
				if inside_station.has_method("is_occupied_by_other") and bool(inside_station.call("is_occupied_by_other", active_mech)):
					combat_hud.call("set_station_prompt", "使用中 (OCCUPIED) - 1機ずつ利用可能", Color(1.0, 0.72, 0.25))
					return
				if inside_station.has_method("is_occupied_by") and bool(inside_station.call("is_occupied_by", active_mech)):
					if stype == "ammo_loadout":
						var ammo_label: String = "弾薬補給完了" if _is_player_ammo_full() else "弾薬補給中..."
						combat_hud.call("set_station_prompt", "%s  |  [E] / [B] ロードアウト変更" % ammo_label, Color(0.45, 0.92, 1.0))
						return
					else:
						var repair_label: String = "機体修理完了 (HP FULL)" if _is_player_hp_full() else "機体修理中... (REPAIRING)"
						combat_hud.call("set_station_prompt", repair_label, Color(0.45, 0.95, 0.55))
						return

			if is_player_in_friendly_supply_zone():
				_loadout_denied_prompt_timer = 0.0
				combat_hud.call("set_station_prompt", "自軍ベース補給エリア  |  [E] / [B] ロードアウト変更", Color(0.55, 0.9, 1.0))
				return

	if _loadout_denied_prompt_timer > 0.0:
		combat_hud.call("set_station_prompt", LOADOUT_DENIED_MESSAGE, Color(1.0, 0.55, 0.3))
		return

	combat_hud.call("clear_station_prompt")


func _is_player_ammo_full() -> bool:
	if not is_instance_valid(active_mech) or not active_mech.has_method("get_weapon_status"):
		return true
	var ws: Dictionary = active_mech.call("get_weapon_status")
	if bool(ws.get("is_melee", false)):
		return true
	var mag_size: int = int(ws.get("mag_size", 0))
	var max_reserve: int = int(ws.get("max_reserve_ammo", 0))
	var cur_mag: int = int(ws.get("ammo_in_mag", 0))
	var cur_res: int = int(ws.get("reserve_ammo", 0))
	if mag_size > 0 and cur_mag < mag_size:
		return false
	if max_reserve > 0 and cur_res < max_reserve:
		return false
	return true


func _is_player_hp_full() -> bool:
	var pdc: PartDamageComponent = _get_active_mech_part_damage()
	if pdc == null:
		return true
	return not pdc.has_any_damage()


func _update_roller_audio(suppress_audio: bool) -> void:
	if not is_instance_valid(audio_manager):
		return
	if suppress_audio or not is_instance_valid(active_mech):
		audio_manager.update_roller_audio(0.0, false, false)
		return
	var speed_mps: float = 0.0
	if active_mech.has_method("get_speed_mps"):
		speed_mps = float(active_mech.call("get_speed_mps"))
	else:
		speed_mps = Vector2(active_mech.velocity.x, active_mech.velocity.z).length()

	var max_speed: float = 15.0
	if "max_forward_speed" in active_mech:
		max_speed = maxf(float(active_mech.get("max_forward_speed")), 1.0)
	elif "move_speed" in active_mech:
		max_speed = maxf(float(active_mech.get("move_speed")), 1.0)

	var speed_ratio: float = clampf(speed_mps / max_speed, 0.0, 1.5)
	var is_drifting: bool = bool(active_mech.call("is_drifting")) if active_mech.has_method("is_drifting") else false
	var is_grounded: bool = active_mech.is_on_floor()
	audio_manager.update_roller_audio(speed_ratio, is_drifting, is_grounded)


func _on_radio_command_issued(_order: Dictionary) -> void:
	if is_instance_valid(audio_manager):
		audio_manager.play_radio_chirp()


func _on_player_part_broken(_part_name: String) -> void:
	if is_instance_valid(audio_manager):
		audio_manager.play_alarm("part_broken")


func _on_player_mech_destroyed() -> void:
	if is_instance_valid(audio_manager):
		audio_manager.play_alarm("critical")
	if is_instance_valid(match_manager):
		match_manager.on_mech_destroyed(0)
		if match_manager.is_match_ended:
			return
	_player_respawn_remaining = _get_player_respawn_delay()
	_player_awaiting_respawn_deploy = true
	_set_status_message("MECH DESTROYED // SELECT REDEPLOY LOADOUT", 5.0)
	open_loadout_menu()


func _on_match_state_updated(snapshot: Dictionary) -> void:
	if is_instance_valid(combat_hud) and combat_hud.has_method("update_match_state"):
		combat_hud.call("update_match_state", snapshot)


func _on_match_ended(winner_team: int, reason: String, summary: Dictionary) -> void:
	_pre_match_remaining = 0.0
	_apply_pre_match_lock_state(false)
	_sync_pre_match_ui()
	_player_respawn_remaining = 0.0
	_player_awaiting_respawn_deploy = false
	_sync_loadout_respawn_countdown()
	if is_settings_menu_open():
		close_settings_menu()
	if is_loadout_menu_open():
		close_loadout_menu()
	if is_instance_valid(match_result_ui):
		match_result_ui.show_result(winner_team, reason, summary)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _on_rematch_requested() -> void:
	_pre_match_remaining = 0.0
	_apply_pre_match_lock_state(false)
	_sync_pre_match_ui()
	_player_respawn_remaining = 0.0
	_player_awaiting_respawn_deploy = false
	_sync_loadout_respawn_countdown()
	var tree := get_tree()
	if tree != null:
		tree.paused = false
	if is_instance_valid(match_result_ui):
		match_result_ui.hide_result()
	if is_instance_valid(match_manager):
		match_manager.reset_match()
	if is_instance_valid(test_field) and test_field.has_method("reset_barricades"):
		test_field.call("reset_barricades")
	if is_instance_valid(radio_system):
		radio_system.reset()
	if is_instance_valid(combat_hud) and combat_hud.has_method("get_radio_log_hud"):
		var radio_hud: Variant = combat_hud.call("get_radio_log_hud")
		if radio_hud != null and is_instance_valid(radio_hud) and radio_hud.has_method("clear_logs"):
			radio_hud.call("clear_logs")
	if is_instance_valid(squad_roster):
		squad_roster.reset_squads()
	_refresh_loadout_spawn_points()
	deploy_loadout(_current_role_id, _current_weapon_id, false, _get_initial_spawn_transform(), _current_gadget_id, _current_x_gadget_id, _current_part_paths)
	_ai_blackboard_timer = 0.0
	_ai_blackboards_initialized = false
	_minimap_update_timer = 0.0
	_minimap_initialized = false
	_update_ai_blackboards()
	_update_tactical_hud(0.0, 0.0, true)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _update_ai_blackboards() -> void:
	if not is_instance_valid(squad_roster):
		return

	var smoke_clouds: Array = []
	var recon_sensors: Array = []
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			smoke_clouds = tree.get_nodes_in_group("smoke_clouds")
			recon_sensors = tree.get_nodes_in_group("recon_sensors")

	var friendly_mechs: Array = []
	if is_instance_valid(active_mech):
		friendly_mechs.append(active_mech)
	for m in squad_roster.get_team_mechs(0, true):
		friendly_mechs.append(m)

	var enemy_mechs: Array = []
	for m in squad_roster.get_team_mechs(1, true):
		enemy_mechs.append(m)

	var team0_radio: Dictionary = {}
	var team0_clock: float = 0.0
	if is_instance_valid(radio_system):
		var raw_order: Dictionary = radio_system.get_active_order(0)
		if not raw_order.is_empty():
			team0_radio = _normalize_radio_order_for_ai(raw_order)
			team0_clock = maxf(0.0, float(raw_order.get("expires_at", 0.0)) - float(raw_order.get("remaining_time", 0.0)))

	_bb_friendly = _build_team_blackboard(
		0,
		friendly_mechs,
		enemy_mechs,
		_friendly_core,
		_enemy_core,
		smoke_clouds,
		team0_radio,
		team0_clock,
		recon_sensors,
		_bb_friendly
	)
	_bb_enemy = _build_team_blackboard(
		1,
		enemy_mechs,
		friendly_mechs,
		_enemy_core,
		_friendly_core,
		smoke_clouds,
		{},
		0.0,
		recon_sensors,
		_bb_enemy
	)
	_ai_blackboards_initialized = true

	for ctrl in squad_roster.get_all_ai_controllers(0):
		if ctrl != null and is_instance_valid(ctrl) and ctrl.has_method("set_blackboard"):
			ctrl.call("set_blackboard", _bb_friendly)
	for ctrl in squad_roster.get_all_ai_controllers(1):
		if ctrl != null and is_instance_valid(ctrl) and ctrl.has_method("set_blackboard"):
			ctrl.call("set_blackboard", _bb_enemy)


func _clear_ai_blackboards() -> void:
	_ai_blackboards_initialized = false
	if not is_instance_valid(squad_roster):
		return
	for ctrl in squad_roster.get_all_ai_controllers(-1):
		if ctrl != null and is_instance_valid(ctrl) and ctrl.has_method("set_blackboard"):
			ctrl.call("set_blackboard", null)


func _build_team_blackboard(
	team_id: int,
	friendly_mechs: Array,
	enemy_mechs: Array,
	friendly_core: Node,
	enemy_core: Node,
	smoke_clouds: Array,
	active_order: Dictionary,
	clock_time: float,
	recon_sensors: Array = [],
	reuse_bb: AIBlackboard = null
) -> AIBlackboard:
	var bb: AIBlackboard = reuse_bb if reuse_bb != null else AIBlackboard.new()
	bb.team_id = team_id
	bb.plants = _relay_plants
	bb.friendly_core = friendly_core
	bb.enemy_core = enemy_core
	bb.friendly_mechs = friendly_mechs
	bb.enemy_mechs = enemy_mechs
	bb.smoke_clouds = smoke_clouds
	if "recon_sensors" in bb:
		bb.set("recon_sensors", recon_sensors)
	bb.active_radio_order = active_order
	bb.nav_graph = _nav_graph
	bb.current_time = clock_time
	bb.defense_turrets = []
	bb.scramble_defense_active = false
	bb.scramble_target_node = null
	bb.scramble_target_pos = Vector3.ZERO
	bb.scramble_assigned_mechs.clear()
	bb._world_synced = false

	if is_instance_valid(test_field) and test_field.has_method("get_primary_supply_zone"):
		var zone: Variant = test_field.call("get_primary_supply_zone", team_id)
		if is_instance_valid(zone) and zone is Node3D:
			var z3d: Node3D = zone as Node3D
			bb.set_friendly_supply_pos(z3d.global_position if z3d.is_inside_tree() else z3d.position)
	return bb


func _compute_radio_target_position(command_id: String, issuer_pos: Vector3) -> Vector3:
	match command_id:
		"REGROUP", "REPAIR":
			return issuer_pos
		"ATTACK":
			var best_pos: Vector3 = issuer_pos
			var best_dist: float = INF
			for p in _relay_plants:
				if p == null or not is_instance_valid(p) or not (p is Node3D):
					continue
				var owner_team: int = int(p.get("owner_team")) if "owner_team" in p else -1
				if owner_team == 0:
					continue
				var pos: Vector3 = (p as Node3D).global_position
				var d: float = issuer_pos.distance_squared_to(pos)
				if d < best_dist:
					best_dist = d
					best_pos = pos
			if best_dist < INF:
				return best_pos
			if _enemy_core != null and is_instance_valid(_enemy_core):
				return _enemy_core.global_position
			return issuer_pos + Vector3(0.0, 0.0, -40.0)
		"DEFEND":
			var best_def_pos: Vector3 = issuer_pos
			var best_def_dist: float = INF
			for p in _relay_plants:
				if p == null or not is_instance_valid(p) or not (p is Node3D):
					continue
				var owner_team: int = int(p.get("owner_team")) if "owner_team" in p else -1
				if owner_team != 0:
					continue
				var pos: Vector3 = (p as Node3D).global_position
				var d: float = issuer_pos.distance_squared_to(pos)
				if d < best_def_dist:
					best_def_dist = d
					best_def_pos = pos
			if best_def_dist < INF:
				return best_def_pos
			if _friendly_core != null and is_instance_valid(_friendly_core):
				return _friendly_core.global_position
			return issuer_pos
		_:
			return issuer_pos


func _normalize_radio_order_for_ai(order: Dictionary) -> Dictionary:
	var target_pos: Vector3 = order.get("target_pos", Vector3.ZERO) as Vector3
	var issuer_pos: Vector3 = order.get("issuer_pos", Vector3.ZERO) as Vector3
	var ai_order: Dictionary = order.duplicate(true)
	ai_order["target_position"] = target_pos
	ai_order["issuer_position"] = issuer_pos
	if is_instance_valid(active_mech):
		ai_order["issuer_node"] = active_mech
	return ai_order


func _post_radio_acknowledgments(command_id: String, controllers: Array[Node]) -> void:
	if not is_instance_valid(radio_system) or controllers.is_empty():
		return

	var ordered: Array[Node] = []
	if command_id == "REPAIR":
		for ctrl in controllers:
			if ctrl.has_method("get_role_id") and str(ctrl.call("get_role_id")) == "support":
				ordered.append(ctrl)
		for ctrl in controllers:
			if not ordered.has(ctrl):
				ordered.append(ctrl)
	else:
		ordered = controllers.duplicate()

	var ack_limit: int = mini(2, ordered.size())
	for i in range(ack_limit):
		var ctrl: Node = ordered[i]
		var cs: String = str(ctrl.call("get_callsign")) if ctrl.has_method("get_callsign") else "ALLY-AI"
		var role: String = str(ctrl.call("get_role_id")) if ctrl.has_method("get_role_id") else "assault"
		radio_system.post_ai_ack(cs, role, command_id)


func _on_supply_zone_entered(mech: Node) -> void:
	if mech != active_mech:
		return
	if is_instance_valid(combat_hud) and combat_hud.has_method("set_supply_status"):
		combat_hud.call("set_supply_status", "補給・修理エリア稼働中 // REPAIR & RESUPPLY", true)


func _on_supply_zone_exited(mech: Node) -> void:
	if mech != active_mech:
		return
	if is_instance_valid(combat_hud) and combat_hud.has_method("set_supply_status"):
		combat_hud.call("set_supply_status", "", false)


func _on_supply_zone_serviced(mech: Node, healed_amount: float, ammo_restored: float) -> void:
	if mech != active_mech:
		return
	if is_instance_valid(combat_hud) and combat_hud.has_method("set_supply_status"):
		var label_text: String = "修理/補給中 (+%.0f HP / +%.0f%% AMMO)" % [healed_amount, ammo_restored * 100.0]
		combat_hud.call("set_supply_status", label_text, true)
