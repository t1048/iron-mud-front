class_name CombatHUD
extends CanvasLayer

const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 1.0)
const COLOR_RED := Color(0.92, 0.24, 0.18, 1.0)
const COLOR_GREEN := Color(0.32, 0.94, 0.56, 1.0)
const COLOR_ANCHOR := Color(0.42, 0.78, 0.88, 1.0)
const COLOR_CROSSHAIR := Color(0.92, 0.94, 0.82, 0.9)

const TICK_LENGTH: float = 12.0
const TICK_THICKNESS: float = 2.0
const MIN_SPREAD_GAP: float = 8.0
const MAX_SPREAD_GAP: float = 64.0
const SPREAD_PIXELS_PER_DEG: float = 6.0

var _status_label: Label = null
var _speed_label: Label = null
var _drift_badge: Label = null
var _anchor_badge: Label = null
var _weapon_name_label: Label = null
var _ammo_count_label: Label = null
var _ammo_state_label: Label = null
var _reload_container: Control = null
var _reload_label: Label = null
var _reload_bar: ProgressBar = null
var _out_of_ammo_label: Label = null
var _crosshair_root: Control = null
var _center_dot: ColorRect = null
var _crosshair_screen_ratio: Vector2 = Vector2(0.5, 0.47)
var _top_tick: ColorRect = null
var _bottom_tick: ColorRect = null
var _left_tick: ColorRect = null
var _right_tick: ColorRect = null
var _part_status_widget: PartStatusWidget = null
var _battle_status_hud: BattleStatusHUD = null
var _tactical_minimap: TacticalMinimap = null
var _radio_log_hud: RadioLogHUD = null
var _bound_part_component: Node = null

var _gadget_hotbar_panel: Panel = null
var _gadget_feedback_label: Label = null
var _gadget_slots_hbox: HBoxContainer = null
var _javelin_lock_container: Control = null
var _lock_label: Label = null
var _lock_bar: ProgressBar = null
var _missile_warning_panel: Panel = null
var _missile_warning_label: Label = null

var _slot_widgets: Array[Dictionary] = []
var _last_slots_data: Array = []
var _warning_blink_time: float = 0.0
var _missile_warning_active: bool = false
var _manual_gadget_update_this_frame: bool = false

var _lock_marker_overlay: Control = null
var _lock_marker_target: Node3D = null
var _lock_marker_target_name: String = ""
var _lock_marker_progress: float = 0.0
var _lock_marker_ready: bool = false
var _lock_marker_has_javelin: bool = false
var _lock_marker_visible: bool = false
var _lock_marker_color_state: String = "none"
var _lock_marker_screen_pos: Vector2 = Vector2.ZERO

var _muzzle_reticle_overlay: Control = null
var _muzzle_reticle_world_pos: Vector3 = Vector3.ZERO
var _muzzle_reticle_has_point: bool = false
var _muzzle_reticle_blocked: bool = false
var _muzzle_reticle_soft_assisted: bool = false
var _muzzle_reticle_visible: bool = false
var _muzzle_reticle_screen_pos: Vector2 = Vector2.ZERO

var _station_prompt_panel: Panel = null
var _station_prompt_label: Label = null
var _station_prompt_style: StyleBoxFlat = null
var _station_prompt_text: String = ""


func _ready() -> void:
	_ensure_nodes()
	_apply_crosshair_screen_ratio()
	_update_crosshair(1.0, false, false)


func set_crosshair_screen_ratio(ratio: Vector2) -> void:
	_ensure_nodes()
	_crosshair_screen_ratio = Vector2(
		clampf(ratio.x, 0.1, 0.9),
		clampf(ratio.y, 0.1, 0.9)
	)
	_apply_crosshair_screen_ratio()


func get_crosshair_screen_ratio() -> Vector2:
	return _crosshair_screen_ratio


func _apply_crosshair_screen_ratio() -> void:
	if _crosshair_root == null:
		return
	_crosshair_root.anchor_left = _crosshair_screen_ratio.x
	_crosshair_root.anchor_right = _crosshair_screen_ratio.x
	_crosshair_root.anchor_top = _crosshair_screen_ratio.y
	_crosshair_root.anchor_bottom = _crosshair_screen_ratio.y
	_crosshair_root.offset_left = 0.0
	_crosshair_root.offset_right = 0.0
	_crosshair_root.offset_top = 0.0
	_crosshair_root.offset_bottom = 0.0


func _process(delta: float) -> void:
	_ensure_nodes()
	if not _manual_gadget_update_this_frame:
		_poll_bound_mech_gadgets()
	_manual_gadget_update_this_frame = false

	if _missile_warning_active and _missile_warning_panel != null:
		_warning_blink_time += delta
		var pulse: float = 0.55 + 0.45 * sin(_warning_blink_time * 16.0)
		_missile_warning_panel.modulate = Color(1.0, 0.65 + 0.35 * pulse, 0.65 + 0.35 * pulse, 0.55 + 0.45 * pulse)
	else:
		_warning_blink_time = 0.0
		if _missile_warning_panel != null:
			_missile_warning_panel.modulate = Color(1.0, 1.0, 1.0, 1.0)

	_refresh_lock_marker_projection()
	_refresh_muzzle_reticle_projection()


func update_hud(data: Dictionary) -> void:
	_ensure_nodes()

	var mech_name: String = str(data.get("mech_name", "IRON MUD FRONT"))
	var status_message: String = str(data.get("status_message", ""))
	var speed_mps: float = float(data.get("speed_mps", 0.0))
	var is_drifting: bool = bool(data.get("is_drifting", false))
	var is_anchored: bool = bool(data.get("is_anchored", false))
	var weapon_id: String = str(data.get("weapon_id", ""))
	var weapon_name: String = str(data.get("weapon_name", "MAIN WEAPON"))
	var ammo_in_mag: int = int(data.get("ammo_in_mag", 0))
	var mag_size: int = maxi(int(data.get("mag_size", 1)), 1)
	var reserve_ammo: int = int(data.get("reserve_ammo", 0))
	var is_reloading: bool = bool(data.get("is_reloading", false))
	var reload_progress: float = clampf(float(data.get("reload_progress", 0.0)), 0.0, 1.0)
	var out_of_ammo: bool = bool(data.get("out_of_ammo", false))
	var spread_deg: float = maxf(float(data.get("spread_deg", 1.0)), 0.0)
	var is_melee: bool = bool(data.get("is_melee", false)) or weapon_id == "pile_bunker"
	var cooldown_remaining: float = maxf(float(data.get("cooldown_remaining", 0.0)), 0.0)
	var cooldown_max: float = maxf(float(data.get("cooldown_max", 0.0)), 0.0)
	var pile_state: String = str(data.get("pile_state", ""))

	if _status_label != null:
		if status_message.is_empty():
			_status_label.text = mech_name
		else:
			_status_label.text = "%s // %s" % [mech_name, status_message]

	if _speed_label != null:
		_speed_label.text = "SPD: %.1f m/s" % speed_mps

	if _drift_badge != null:
		_drift_badge.visible = is_drifting

	if _anchor_badge != null:
		_anchor_badge.visible = is_anchored

	if _weapon_name_label != null:
		_weapon_name_label.text = weapon_name

	if is_melee:
		var pile_integrity_locked: bool = bool(data.get("pile_integrity_locked", data.get("is_integrity_locked", false))) or _is_bound_pile_bunker_integrity_locked()
		var has_ready_flag: bool = data.has("pile_ready") or data.has("is_ready")
		var data_pile_ready: bool = bool(data.get("pile_ready", data.get("is_ready", true)))
		var pile_unusable: bool = (has_ready_flag and not data_pile_ready) or _is_bound_pile_bunker_unusable()
		var count_text: String = "READY"
		var count_color: Color = COLOR_GREEN
		var state_text: String = "PILE BUNKER: READY"
		var state_color: Color = COLOR_GREEN

		if pile_integrity_locked:
			count_text = "LOCKED (<30%)"
			count_color = COLOR_RED
			state_text = "PILE BUNKER: DISABLED (DMG <30%)"
			state_color = COLOR_RED
		else:
			match pile_state:
				"dashing":
					count_text = "DASHING"
					count_color = COLOR_AMBER
					state_text = "PILE BUNKER: DASHING"
					state_color = COLOR_AMBER
				"grabbing":
					count_text = "GRAB"
					count_color = COLOR_RED
					state_text = "PILE BUNKER: GRABBING"
					state_color = COLOR_RED
				"charging":
					count_text = "CHARGING"
					count_color = COLOR_AMBER
					state_text = "PILE BUNKER: CHARGING"
					state_color = COLOR_AMBER
				"striking":
					count_text = "IMPACT!"
					count_color = COLOR_RED
					state_text = "PILE BUNKER: IMPACT!"
					state_color = COLOR_RED
				"recovering", "miss_recovery":
					count_text = "RECOVER"
					count_color = COLOR_AMBER
					state_text = "PILE BUNKER: RECOVERING"
					state_color = COLOR_AMBER
				_:
					if cooldown_remaining > 0.0:
						var cd_display: float = maxf(cooldown_remaining, 0.1)
						count_text = "CD %.1fs" % cd_display
						count_color = COLOR_AMBER
						state_text = "PILE BUNKER: CD %.1fs" % cd_display
						state_color = COLOR_AMBER
					elif pile_unusable:
						count_text = "DISABLED"
						count_color = COLOR_RED
						state_text = "PILE BUNKER: DISABLED"
						state_color = COLOR_RED

		if _ammo_count_label != null:
			_ammo_count_label.text = count_text
			_ammo_count_label.add_theme_color_override("font_color", count_color)
		if _ammo_state_label != null:
			_ammo_state_label.text = state_text
			_ammo_state_label.add_theme_color_override("font_color", state_color)

		var show_cd_bar: bool = (not pile_integrity_locked) and cooldown_remaining > 0.0 and cooldown_max > 0.0
		if _reload_container != null:
			_reload_container.visible = show_cd_bar
		if _reload_bar != null:
			_reload_bar.value = clampf(1.0 - (cooldown_remaining / cooldown_max), 0.0, 1.0) if show_cd_bar else 1.0
		if _reload_label != null and show_cd_bar:
			_reload_label.text = "RECHARGING... %.1fs" % maxf(cooldown_remaining, 0.1)
		if _out_of_ammo_label != null:
			_out_of_ammo_label.visible = false

		_update_crosshair(spread_deg, show_cd_bar, pile_integrity_locked or pile_unusable)
	else:
		if _ammo_count_label != null:
			_ammo_count_label.text = "%d / %d" % [ammo_in_mag, reserve_ammo]
			var low_threshold: int = maxi(int(ceil(float(mag_size) * 0.25)), 1)
			if out_of_ammo or ammo_in_mag <= 0:
				_ammo_count_label.add_theme_color_override("font_color", COLOR_RED)
			elif ammo_in_mag <= low_threshold:
				_ammo_count_label.add_theme_color_override("font_color", COLOR_AMBER)
			else:
				_ammo_count_label.add_theme_color_override("font_color", COLOR_NORMAL)

		if _ammo_state_label != null:
			if out_of_ammo:
				_ammo_state_label.text = "OUT OF AMMO"
				_ammo_state_label.add_theme_color_override("font_color", COLOR_RED)
			elif is_reloading:
				_ammo_state_label.text = "RELOADING..."
				_ammo_state_label.add_theme_color_override("font_color", COLOR_AMBER)
			elif ammo_in_mag <= maxi(int(ceil(float(mag_size) * 0.25)), 1):
				_ammo_state_label.text = "LOW AMMO"
				_ammo_state_label.add_theme_color_override("font_color", COLOR_AMBER)
			else:
				_ammo_state_label.text = "READY"
				_ammo_state_label.add_theme_color_override("font_color", COLOR_MUTED)

		if _reload_container != null:
			_reload_container.visible = is_reloading and not out_of_ammo
		if _reload_bar != null:
			_reload_bar.value = reload_progress
		if _reload_label != null and is_reloading:
			_reload_label.text = "RELOADING... %d%%" % int(round(reload_progress * 100.0))

		if _out_of_ammo_label != null:
			_out_of_ammo_label.visible = out_of_ammo

		_update_crosshair(spread_deg, is_reloading, out_of_ammo)

	if data.has("gadget_slots") and data["gadget_slots"] is Array:
		update_gadget_hotbar(data["gadget_slots"] as Array)
	if data.has("missile_warning") and data["missile_warning"] is Dictionary:
		update_missile_warning(data["missile_warning"] as Dictionary)


func update_gadget_hotbar(slots: Array) -> void:
	_ensure_nodes()
	_manual_gadget_update_this_frame = true
	_last_slots_data = slots.duplicate(true)

	if _gadget_hotbar_panel != null:
		_gadget_hotbar_panel.visible = not slots.is_empty()
	if _gadget_slots_hbox == null:
		return

	_ensure_slot_widgets(slots.size())
	for i in range(_slot_widgets.size()):
		var w: Dictionary = _slot_widgets[i]
		var panel: PanelContainer = w["panel"] as PanelContainer
		if i >= slots.size():
			panel.visible = false
			continue
		panel.visible = true
		var slot: Dictionary = slots[i] if slots[i] is Dictionary else {}
		var key_str: String = str(slot.get("key", "?"))
		var name_str: String = str(slot.get("name", ""))
		if name_str.is_empty():
			name_str = str(slot.get("short_name", "GADGET"))
		var ammo: int = int(slot.get("ammo", 0))
		var max_ammo: int = int(slot.get("max_ammo", 0))
		var cd_ratio: float = clampf(float(slot.get("cooldown_ratio", 0.0)), 0.0, 1.0)
		var is_ready: bool = bool(slot.get("ready", false))
		var is_active: bool = bool(slot.get("active", false))
		var is_empty: bool = max_ammo > 0 and ammo <= 0
		var status_text: String = str(slot.get("status_text", ""))
		if status_text.is_empty():
			if is_empty:
				status_text = "EMPTY"
			elif is_ready:
				status_text = "READY"
			else:
				status_text = "COOLDOWN"

		var header_lbl: Label = w["header"] as Label
		var ammo_lbl: Label = w["ammo"] as Label
		var bar: ProgressBar = w["bar"] as ProgressBar
		var status_lbl: Label = w["status"] as Label
		var style: StyleBoxFlat = w["style"] as StyleBoxFlat

		header_lbl.text = "[%s] %s" % [key_str, name_str]
		if max_ammo == 100 and str(slot.get("id", "")) == "repair_torch":
			ammo_lbl.text = "%d%%" % ammo
		else:
			ammo_lbl.text = "%d/%d" % [ammo, max_ammo]
		bar.value = 0.0 if (is_empty and not is_active) else (1.0 - cd_ratio)
		status_lbl.text = status_text

		if is_active:
			style.border_color = COLOR_GREEN
			style.bg_color = Color(0.10, 0.22, 0.14, 0.88)
			header_lbl.add_theme_color_override("font_color", COLOR_GREEN)
			status_lbl.add_theme_color_override("font_color", COLOR_GREEN)
		elif is_ready:
			style.border_color = Color(0.55, 0.62, 0.44, 0.92)
			style.bg_color = Color(0.09, 0.11, 0.08, 0.82)
			header_lbl.add_theme_color_override("font_color", COLOR_NORMAL)
			status_lbl.add_theme_color_override("font_color", COLOR_MUTED)
		else:
			style.border_color = COLOR_RED if is_empty else COLOR_AMBER
			style.bg_color = Color(0.14, 0.09, 0.08, 0.82)
			header_lbl.add_theme_color_override("font_color", COLOR_RED if is_empty else COLOR_AMBER)
			status_lbl.add_theme_color_override("font_color", COLOR_RED if is_empty else COLOR_AMBER)


func update_missile_warning(warning_state: Dictionary) -> void:
	_ensure_nodes()
	_manual_gadget_update_this_frame = true

	var lock_target_val: Variant = warning_state.get("lock_target", null)
	var lock_target: Node3D = lock_target_val as Node3D if (lock_target_val is Node3D and is_instance_valid(lock_target_val)) else null
	var lock_progress: float = clampf(float(warning_state.get("lock_progress", 0.0)), 0.0, 1.0)
	var lock_ready: bool = bool(warning_state.get("lock_ready", false))
	var has_javelin: bool = bool(warning_state.get("has_javelin", false))
	var target_name: String = str(warning_state.get("lock_target_name", ""))
	var incoming: bool = bool(warning_state.get("incoming_missile", false))
	var incoming_dist: float = float(warning_state.get("incoming_distance", 0.0))
	var feedback_msg: String = str(warning_state.get("feedback_message", ""))

	_lock_marker_target = lock_target
	_lock_marker_target_name = target_name
	_lock_marker_progress = lock_progress
	_lock_marker_ready = lock_ready
	_lock_marker_has_javelin = has_javelin
	_refresh_lock_marker_projection()
	_refresh_muzzle_reticle_projection()

	if _gadget_feedback_label != null:
		_gadget_feedback_label.visible = not feedback_msg.is_empty()
		_gadget_feedback_label.text = feedback_msg

	if _javelin_lock_container != null:
		var show_lock: bool = has_javelin and (lock_progress > 0.01 or lock_ready)
		_javelin_lock_container.visible = show_lock
		if show_lock:
			if _lock_bar != null:
				_lock_bar.value = 1.0 if lock_ready else lock_progress
			if _lock_label != null:
				if lock_ready:
					_lock_label.text = "[ LOCKED: %s — RELEASE Q TO FIRE ]" % (target_name if not target_name.is_empty() else "TARGET")
					_lock_label.add_theme_color_override("font_color", COLOR_RED)
				else:
					_lock_label.text = "LOCKING %s... %d%%" % [target_name if not target_name.is_empty() else "TARGET", int(round(lock_progress * 100.0))]
					_lock_label.add_theme_color_override("font_color", COLOR_GREEN)

	_missile_warning_active = incoming
	if _missile_warning_panel != null:
		_missile_warning_panel.visible = incoming
	if _missile_warning_label != null and incoming:
		var has_flare: bool = bool(warning_state.get("has_flare", _has_x_flare_equipped()))
		var action_hint: String = "PRESS [X] FLARE" if has_flare else "EVADE / TAKE COVER"
		if incoming_dist > 0.5:
			_missile_warning_label.text = "MISSILE INCOMING — %s (%dm)" % [action_hint, int(round(incoming_dist))]
		else:
			_missile_warning_label.text = "MISSILE INCOMING — %s" % action_hint


func get_lock_marker_state() -> Dictionary:
	return {
		"visible": _lock_marker_visible,
		"color_state": _lock_marker_color_state,
		"screen_pos": _lock_marker_screen_pos,
		"progress": _lock_marker_progress,
		"lock_ready": _lock_marker_ready,
	}


func update_muzzle_reticle(
	world_point: Vector3,
	has_point: bool,
	is_blocked: bool = false,
	is_soft_assisted: bool = false
) -> void:
	_ensure_nodes()
	_muzzle_reticle_world_pos = world_point
	_muzzle_reticle_has_point = has_point
	_muzzle_reticle_blocked = is_blocked
	_muzzle_reticle_soft_assisted = is_soft_assisted
	if _center_dot != null:
		_center_dot.color = COLOR_GREEN if is_soft_assisted else COLOR_AMBER
	_refresh_muzzle_reticle_projection()


func get_muzzle_reticle_state() -> Dictionary:
	return {
		"visible": _muzzle_reticle_visible,
		"blocked": _muzzle_reticle_blocked,
		"soft_assisted": _muzzle_reticle_soft_assisted,
		"screen_pos": _muzzle_reticle_screen_pos,
		"world_pos": _muzzle_reticle_world_pos,
	}


func _refresh_muzzle_reticle_projection() -> void:
	_ensure_muzzle_reticle_overlay()
	if not _muzzle_reticle_has_point:
		_muzzle_reticle_visible = false
		if _muzzle_reticle_overlay != null:
			_muzzle_reticle_overlay.visible = false
		return

	var vp: Viewport = get_viewport()
	if vp == null:
		_muzzle_reticle_visible = false
		if _muzzle_reticle_overlay != null:
			_muzzle_reticle_overlay.visible = false
		return

	var cam: Camera3D = vp.get_camera_3d()
	if cam == null or cam.is_position_behind(_muzzle_reticle_world_pos):
		_muzzle_reticle_visible = false
		if _muzzle_reticle_overlay != null:
			_muzzle_reticle_overlay.visible = false
		return

	var vp_size: Vector2 = vp.get_visible_rect().size
	var crosshair_pos := Vector2(vp_size.x * _crosshair_screen_ratio.x, vp_size.y * _crosshair_screen_ratio.y)
	var screen_pos: Vector2 = cam.unproject_position(_muzzle_reticle_world_pos)
	var offset_px: float = screen_pos.distance_to(crosshair_pos)
	var min_show_px: float = 6.0 if _muzzle_reticle_blocked else 14.0
	var show: bool = offset_px >= min_show_px

	_muzzle_reticle_screen_pos = screen_pos
	_muzzle_reticle_visible = show
	if _muzzle_reticle_overlay != null:
		_muzzle_reticle_overlay.visible = show
		if show:
			_muzzle_reticle_overlay.queue_redraw()


func _ensure_muzzle_reticle_overlay() -> void:
	if _muzzle_reticle_overlay != null and is_instance_valid(_muzzle_reticle_overlay):
		return
	var existing: Control = get_node_or_null("MuzzleReticleOverlay") as Control
	if existing != null:
		_muzzle_reticle_overlay = existing
	else:
		_muzzle_reticle_overlay = Control.new()
		_muzzle_reticle_overlay.name = "MuzzleReticleOverlay"
		_muzzle_reticle_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_muzzle_reticle_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		_muzzle_reticle_overlay.visible = false
		add_child(_muzzle_reticle_overlay)
	if not _muzzle_reticle_overlay.draw.is_connected(_on_muzzle_reticle_overlay_draw):
		_muzzle_reticle_overlay.draw.connect(_on_muzzle_reticle_overlay_draw)


func _on_muzzle_reticle_overlay_draw() -> void:
	if _muzzle_reticle_overlay == null or not _muzzle_reticle_visible:
		return
	var c: Vector2 = _muzzle_reticle_screen_pos
	if _muzzle_reticle_blocked:
		var col := Color(COLOR_AMBER.r, COLOR_AMBER.g, COLOR_AMBER.b, 0.88)
		var r: float = 7.0
		_muzzle_reticle_overlay.draw_arc(c, r, 0.0, TAU, 16, col, 1.8)
		_muzzle_reticle_overlay.draw_line(c + Vector2(-4.5, -4.5), c + Vector2(4.5, 4.5), col, 1.6)
		_muzzle_reticle_overlay.draw_line(c + Vector2(4.5, -4.5), c + Vector2(-4.5, 4.5), col, 1.6)
	else:
		var base_col: Color = COLOR_GREEN if _muzzle_reticle_soft_assisted else COLOR_CROSSHAIR
		var col := Color(base_col.r, base_col.g, base_col.b, 0.65)
		_muzzle_reticle_overlay.draw_arc(c, 5.5, 0.0, TAU, 16, col, 1.5)
		_muzzle_reticle_overlay.draw_circle(c, 1.5, col)


func _refresh_lock_marker_projection() -> void:
	_ensure_lock_marker_overlay()
	var active: bool = _lock_marker_has_javelin and (_lock_marker_progress > 0.01 or _lock_marker_ready)
	if not active:
		_lock_marker_visible = false
		_lock_marker_color_state = "none"
		if _lock_marker_overlay != null:
			_lock_marker_overlay.visible = false
		return

	_lock_marker_color_state = "red" if _lock_marker_ready else "green"
	var vp: Viewport = get_viewport()
	var screen_pos: Vector2 = (vp.get_visible_rect().size * 0.5) if vp != null else Vector2(640.0, 360.0)
	var on_screen: bool = true

	if _lock_marker_target != null and is_instance_valid(_lock_marker_target) and vp != null:
		var cam: Camera3D = vp.get_camera_3d()
		if cam != null:
			var world_pos: Vector3 = (_lock_marker_target.global_position if _lock_marker_target.is_inside_tree() else _lock_marker_target.position) + Vector3(0.0, 2.0, 0.0)
			if cam.is_position_behind(world_pos):
				on_screen = false
			else:
				screen_pos = cam.unproject_position(world_pos)

	_lock_marker_visible = on_screen
	_lock_marker_screen_pos = screen_pos
	if _lock_marker_overlay != null:
		_lock_marker_overlay.visible = on_screen
		if on_screen:
			_lock_marker_overlay.queue_redraw()


func _ensure_lock_marker_overlay() -> void:
	if _lock_marker_overlay != null and is_instance_valid(_lock_marker_overlay):
		return
	var existing: Control = get_node_or_null("LockMarkerOverlay") as Control
	if existing != null:
		_lock_marker_overlay = existing
	else:
		_lock_marker_overlay = Control.new()
		_lock_marker_overlay.name = "LockMarkerOverlay"
		_lock_marker_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_lock_marker_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		_lock_marker_overlay.visible = false
		add_child(_lock_marker_overlay)
	if not _lock_marker_overlay.draw.is_connected(_on_lock_marker_overlay_draw):
		_lock_marker_overlay.draw.connect(_on_lock_marker_overlay_draw)


func _on_lock_marker_overlay_draw() -> void:
	if _lock_marker_overlay == null or not _lock_marker_visible:
		return
	var c: Vector2 = _lock_marker_screen_pos
	var col: Color = COLOR_RED if _lock_marker_ready else COLOR_GREEN
	var half: float = 24.0 if _lock_marker_ready else lerpf(44.0, 26.0, clampf(_lock_marker_progress, 0.0, 1.0))
	var arm: float = 11.0 if _lock_marker_ready else 9.0
	var width: float = 3.0 if _lock_marker_ready else 2.2

	# Four corner lock brackets
	var tl := Vector2(c.x - half, c.y - half)
	var tr := Vector2(c.x + half, c.y - half)
	var bl := Vector2(c.x - half, c.y + half)
	var br := Vector2(c.x + half, c.y + half)

	_lock_marker_overlay.draw_line(tl, tl + Vector2(arm, 0.0), col, width)
	_lock_marker_overlay.draw_line(tl, tl + Vector2(0.0, arm), col, width)
	_lock_marker_overlay.draw_line(tr, tr + Vector2(-arm, 0.0), col, width)
	_lock_marker_overlay.draw_line(tr, tr + Vector2(0.0, arm), col, width)
	_lock_marker_overlay.draw_line(bl, bl + Vector2(arm, 0.0), col, width)
	_lock_marker_overlay.draw_line(bl, bl + Vector2(0.0, -arm), col, width)
	_lock_marker_overlay.draw_line(br, br + Vector2(-arm, 0.0), col, width)
	_lock_marker_overlay.draw_line(br, br + Vector2(0.0, -arm), col, width)

	# Inner diamond when red-locked (ready to fire)
	if _lock_marker_ready:
		var d: float = 12.0
		var pts := PackedVector2Array([
			c + Vector2(0.0, -d),
			c + Vector2(d, 0.0),
			c + Vector2(0.0, d),
			c + Vector2(-d, 0.0),
			c + Vector2(0.0, -d),
		])
		_lock_marker_overlay.draw_polyline(pts, col, 2.2)

	var font: Font = ThemeDB.fallback_font
	if font != null:
		var tag: String = "LOCKED [RELEASE Q]" if _lock_marker_ready else "LOCK %d%%" % int(round(_lock_marker_progress * 100.0))
		_lock_marker_overlay.draw_string(font, Vector2(c.x - half, c.y - half - 6.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)


func get_gadget_hotbar_slot_count() -> int:
	return _last_slots_data.size()


func get_last_gadget_slots() -> Array:
	return _last_slots_data.duplicate(true)


func get_gadget_slot_display(index: int) -> Dictionary:
	if index < 0 or index >= _slot_widgets.size():
		return {}
	var w: Dictionary = _slot_widgets[index]
	var header_lbl: Label = w.get("header", null) as Label
	var ammo_lbl: Label = w.get("ammo", null) as Label
	var status_lbl: Label = w.get("status", null) as Label
	var bar: ProgressBar = w.get("bar", null) as ProgressBar
	return {
		"header": header_lbl.text if header_lbl != null else "",
		"ammo": ammo_lbl.text if ammo_lbl != null else "",
		"status": status_lbl.text if status_lbl != null else "",
		"bar_value": bar.value if bar != null else 0.0,
	}


func _has_x_flare_equipped() -> bool:
	for item in _last_slots_data:
		if item is Dictionary:
			var slot: Dictionary = item as Dictionary
			if str(slot.get("key", "")).to_upper() == "X":
				var sid: String = str(slot.get("id", "")).to_lower()
				return sid == "flare" or sid == "chaff_smoke"
	return false


func is_missile_warning_visible() -> bool:
	_ensure_nodes()
	return _missile_warning_panel != null and _missile_warning_panel.visible


func is_javelin_lock_visible() -> bool:
	_ensure_nodes()
	return _javelin_lock_container != null and _javelin_lock_container.visible


func _poll_bound_mech_gadgets() -> void:
	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		return
	var owner_mech: Node = _bound_part_component.get_parent()
	if owner_mech == null or not is_instance_valid(owner_mech):
		return

	if owner_mech.has_method("get_gadget_hud_state"):
		var slots_val: Variant = owner_mech.call("get_gadget_hud_state")
		if slots_val is Array:
			update_gadget_hotbar(slots_val as Array)
	else:
		var gl: Node = owner_mech.get_node_or_null("GadgetLoadout")
		if gl != null and gl.has_method("get_gadget_hud_state"):
			var gl_slots: Variant = gl.call("get_gadget_hud_state")
			if gl_slots is Array:
				update_gadget_hotbar(gl_slots as Array)

	if owner_mech.has_method("get_missile_warning_state"):
		var warn_val: Variant = owner_mech.call("get_missile_warning_state")
		if warn_val is Dictionary:
			update_missile_warning(warn_val as Dictionary)
	else:
		var gl2: Node = owner_mech.get_node_or_null("GadgetLoadout")
		if gl2 != null and gl2.has_method("get_missile_warning_state"):
			var gl_warn: Variant = gl2.call("get_missile_warning_state")
			if gl_warn is Dictionary:
				update_missile_warning(gl_warn as Dictionary)


func _ensure_slot_widgets(needed: int) -> void:
	if _gadget_slots_hbox == null:
		return
	while _slot_widgets.size() < needed:
		var panel := PanelContainer.new()
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.09, 0.11, 0.08, 0.82)
		style.border_width_left = 2
		style.border_width_top = 1
		style.border_width_right = 2
		style.border_width_bottom = 2
		style.border_color = Color(0.55, 0.62, 0.44, 0.92)
		style.corner_radius_top_left = 2
		style.corner_radius_top_right = 2
		style.corner_radius_bottom_right = 2
		style.corner_radius_bottom_left = 2
		panel.add_theme_stylebox_override("panel", style)

		var vbox := VBoxContainer.new()
		vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_theme_constant_override("separation", 2)
		panel.add_child(vbox)

		var top_row := HBoxContainer.new()
		top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(top_row)

		var header_lbl := Label.new()
		header_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header_lbl.add_theme_font_size_override("font_size", 11)
		header_lbl.add_theme_color_override("font_color", COLOR_NORMAL)
		header_lbl.clip_text = true
		top_row.add_child(header_lbl)

		var ammo_lbl := Label.new()
		ammo_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ammo_lbl.add_theme_font_size_override("font_size", 11)
		ammo_lbl.add_theme_color_override("font_color", COLOR_AMBER)
		ammo_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		top_row.add_child(ammo_lbl)

		var bar := ProgressBar.new()
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.custom_minimum_size = Vector2(0, 6)
		bar.max_value = 1.0
		bar.value = 1.0
		bar.show_percentage = false
		vbox.add_child(bar)

		var status_lbl := Label.new()
		status_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		status_lbl.add_theme_font_size_override("font_size", 10)
		status_lbl.add_theme_color_override("font_color", COLOR_MUTED)
		status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vbox.add_child(status_lbl)

		_gadget_slots_hbox.add_child(panel)
		_slot_widgets.append({
			"panel": panel,
			"style": style,
			"header": header_lbl,
			"ammo": ammo_lbl,
			"bar": bar,
			"status": status_lbl,
		})


func _update_crosshair(spread_deg: float, is_reloading: bool, out_of_ammo: bool) -> void:
	var gap: float = clampf(MIN_SPREAD_GAP + spread_deg * SPREAD_PIXELS_PER_DEG, MIN_SPREAD_GAP, MAX_SPREAD_GAP)
	var half_thick: float = TICK_THICKNESS * 0.5
	var tick_color: Color = COLOR_CROSSHAIR
	if out_of_ammo:
		tick_color = COLOR_RED
	elif is_reloading:
		tick_color = COLOR_AMBER

	if _top_tick != null:
		_top_tick.position = Vector2(-half_thick, -gap - TICK_LENGTH)
		_top_tick.size = Vector2(TICK_THICKNESS, TICK_LENGTH)
		_top_tick.color = tick_color
	if _bottom_tick != null:
		_bottom_tick.position = Vector2(-half_thick, gap)
		_bottom_tick.size = Vector2(TICK_THICKNESS, TICK_LENGTH)
		_bottom_tick.color = tick_color
	if _left_tick != null:
		_left_tick.position = Vector2(-gap - TICK_LENGTH, -half_thick)
		_left_tick.size = Vector2(TICK_LENGTH, TICK_THICKNESS)
		_left_tick.color = tick_color
	if _right_tick != null:
		_right_tick.position = Vector2(gap, -half_thick)
		_right_tick.size = Vector2(TICK_LENGTH, TICK_THICKNESS)
		_right_tick.color = tick_color


func get_part_status_widget() -> PartStatusWidget:
	_ensure_nodes()
	return _part_status_widget


func get_battle_status_hud() -> BattleStatusHUD:
	_ensure_nodes()
	return _battle_status_hud


func get_tactical_minimap() -> TacticalMinimap:
	_ensure_nodes()
	return _tactical_minimap


func get_radio_log_hud() -> RadioLogHUD:
	_ensure_nodes()
	return _radio_log_hud


func bind_radio_system(system: Node) -> void:
	_ensure_nodes()
	if _radio_log_hud != null:
		_radio_log_hud.bind_radio_system(system)


func add_radio_log(entry: Dictionary) -> void:
	_ensure_nodes()
	if _radio_log_hud != null:
		_radio_log_hud.add_log_entry(entry)


func update_match_state(snapshot: Dictionary) -> void:
	_ensure_nodes()
	if _battle_status_hud != null:
		_battle_status_hud.update_match_state(snapshot)


func set_pre_match_countdown(remaining_sec: float) -> void:
	_ensure_nodes()
	if _battle_status_hud != null and _battle_status_hud.has_method("set_pre_match_countdown"):
		_battle_status_hud.call("set_pre_match_countdown", remaining_sec)


func configure_minimap(min_xz: Vector2, max_xz: Vector2, obstacles: Array = []) -> void:
	_ensure_nodes()
	if _tactical_minimap != null:
		_tactical_minimap.configure_bounds(min_xz, max_xz)
		_tactical_minimap.set_obstacles(obstacles)


func update_minimap(
	player_pos: Vector3,
	player_yaw: float,
	plants: Array,
	cores: Array,
	units: Array = [],
	recon_sensors: Array = []
) -> void:
	_ensure_nodes()
	if _tactical_minimap != null:
		_tactical_minimap.update_minimap(player_pos, player_yaw, plants, cores, units, recon_sensors)


func bind_part_damage_component(component: Node) -> void:
	_ensure_nodes()
	_unbind_part_damage_component()
	_bound_part_component = component

	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		_bound_part_component = null
		if _part_status_widget != null:
			_part_status_widget.reset_all()
		return

	if _bound_part_component.has_signal("part_damaged"):
		_bound_part_component.connect("part_damaged", _on_part_damaged)
	if _bound_part_component.has_signal("part_broken"):
		_bound_part_component.connect("part_broken", _on_part_broken)
	if _bound_part_component.has_signal("part_repaired"):
		_bound_part_component.connect("part_repaired", _on_part_repaired)
	if _bound_part_component.has_signal("mech_destroyed"):
		_bound_part_component.connect("mech_destroyed", _on_mech_destroyed)

	_sync_all_parts_from_bound_component()


func update_part_status(part_name: String, current_hp: float, max_hp: float, is_broken: bool) -> void:
	_ensure_nodes()
	if _part_status_widget != null:
		_part_status_widget.update_part_status(part_name, current_hp, max_hp, is_broken)


func set_supply_status(text: String, active: bool) -> void:
	_ensure_nodes()
	if _part_status_widget != null:
		_part_status_widget.set_supply_status(text, active)


func set_station_prompt(text: String, accent_color: Color = Color(0.55, 0.9, 1.0)) -> void:
	_ensure_nodes()
	_ensure_station_prompt_nodes()
	var trimmed: String = text.strip_edges()
	if trimmed.is_empty():
		clear_station_prompt()
		return
	_station_prompt_text = trimmed
	if _station_prompt_label != null:
		_station_prompt_label.text = trimmed
		_station_prompt_label.add_theme_color_override("font_color", accent_color)
	if _station_prompt_style != null:
		_station_prompt_style.border_color = accent_color
	if _station_prompt_panel != null:
		_station_prompt_panel.visible = true


func clear_station_prompt() -> void:
	_ensure_nodes()
	_station_prompt_text = ""
	if _station_prompt_label != null:
		_station_prompt_label.text = ""
	if _station_prompt_panel != null:
		_station_prompt_panel.visible = false


func get_station_prompt_text() -> String:
	return _station_prompt_text


func is_station_prompt_visible() -> bool:
	_ensure_nodes()
	return _station_prompt_panel != null and _station_prompt_panel.visible


func _is_bound_pile_bunker_integrity_locked() -> bool:
	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		return false
	var owner_mech: Node = _bound_part_component.get_parent()
	if owner_mech != null and is_instance_valid(owner_mech):
		var pb: Node = null
		if owner_mech.has_method("get_pile_bunker_component"):
			pb = owner_mech.call("get_pile_bunker_component") as Node
		else:
			pb = owner_mech.get_node_or_null("PileBunkerComponent")
		if pb != null and is_instance_valid(pb) and pb.has_method("is_integrity_locked"):
			return bool(pb.call("is_integrity_locked"))
	for part_name: String in ["torso", "legs", "arms"]:
		var ratio: float = 1.0
		if _bound_part_component.has_method("get_part_hp_ratio"):
			ratio = float(_bound_part_component.call("get_part_hp_ratio", part_name))
		elif _bound_part_component.has_method("get_part_hp") and _bound_part_component.has_method("get_part_max_hp"):
			var max_hp: float = float(_bound_part_component.call("get_part_max_hp", part_name))
			ratio = (float(_bound_part_component.call("get_part_hp", part_name)) / max_hp) if max_hp > 0.0 else 0.0
		if ratio + 0.00001 < 0.30:
			return true
	return false


func _is_bound_pile_bunker_unusable() -> bool:
	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		return false
	if _bound_part_component.has_method("is_destroyed") and bool(_bound_part_component.call("is_destroyed")):
		return true
	var owner_mech: Node = _bound_part_component.get_parent()
	if owner_mech != null and is_instance_valid(owner_mech):
		if owner_mech.has_method("is_destroyed") and bool(owner_mech.call("is_destroyed")):
			return true
		if owner_mech.has_method("is_grabbed_by_pile_bunker") and bool(owner_mech.call("is_grabbed_by_pile_bunker")):
			return true
	return false


func _ensure_station_prompt_nodes() -> void:
	if _station_prompt_panel != null and is_instance_valid(_station_prompt_panel):
		return
	var existing_panel: Panel = get_node_or_null("StationPromptPanel") as Panel
	if existing_panel != null:
		_station_prompt_panel = existing_panel
		_station_prompt_label = existing_panel.get_node_or_null("StationPromptLabel") as Label
		var existing_sb: StyleBox = existing_panel.get_theme_stylebox("panel")
		if existing_sb is StyleBoxFlat:
			_station_prompt_style = existing_sb as StyleBoxFlat
		return

	var panel := Panel.new()
	panel.name = "StationPromptPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.visible = false
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -270.0
	panel.offset_right = 270.0
	panel.offset_top = -194.0
	panel.offset_bottom = -156.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.08, 0.86)
	style.border_width_left = 2
	style.border_width_top = 1
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.55, 0.9, 1.0, 0.95)
	style.corner_radius_top_left = 3
	style.corner_radius_top_right = 3
	style.corner_radius_bottom_right = 3
	style.corner_radius_bottom_left = 3
	panel.add_theme_stylebox_override("panel", style)

	var label := Label.new()
	label.name = "StationPromptLabel"
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.offset_left = 10.0
	label.offset_top = 4.0
	label.offset_right = -10.0
	label.offset_bottom = -4.0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color(0.55, 0.9, 1.0, 1.0))
	panel.add_child(label)

	add_child(panel)
	_station_prompt_panel = panel
	_station_prompt_label = label
	_station_prompt_style = style


func _unbind_part_damage_component() -> void:
	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		_bound_part_component = null
		return
	if _bound_part_component.has_signal("part_damaged") and _bound_part_component.is_connected("part_damaged", _on_part_damaged):
		_bound_part_component.disconnect("part_damaged", _on_part_damaged)
	if _bound_part_component.has_signal("part_broken") and _bound_part_component.is_connected("part_broken", _on_part_broken):
		_bound_part_component.disconnect("part_broken", _on_part_broken)
	if _bound_part_component.has_signal("part_repaired") and _bound_part_component.is_connected("part_repaired", _on_part_repaired):
		_bound_part_component.disconnect("part_repaired", _on_part_repaired)
	if _bound_part_component.has_signal("mech_destroyed") and _bound_part_component.is_connected("mech_destroyed", _on_mech_destroyed):
		_bound_part_component.disconnect("mech_destroyed", _on_mech_destroyed)
	_bound_part_component = null


func _sync_all_parts_from_bound_component() -> void:
	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		return
	for part_name in ["torso", "legs", "arms"]:
		_sync_part_from_bound_component(part_name)


func _sync_part_from_bound_component(part_name: String) -> void:
	if _bound_part_component == null or not is_instance_valid(_bound_part_component):
		return
	var cur_hp: float = 100.0
	var max_hp: float = 100.0
	var broken: bool = false
	if _bound_part_component.has_method("get_part_hp"):
		cur_hp = float(_bound_part_component.call("get_part_hp", part_name))
	if _bound_part_component.has_method("get_part_max_hp"):
		max_hp = float(_bound_part_component.call("get_part_max_hp", part_name))
	if _bound_part_component.has_method("is_part_broken"):
		broken = bool(_bound_part_component.call("is_part_broken", part_name))
	update_part_status(part_name, cur_hp, max_hp, broken)


func _on_part_damaged(part_name: String, _amount: float, current_hp: float, max_hp: float) -> void:
	var broken: bool = current_hp <= 0.0
	if _bound_part_component != null and is_instance_valid(_bound_part_component) and _bound_part_component.has_method("is_part_broken"):
		broken = bool(_bound_part_component.call("is_part_broken", part_name))
	update_part_status(part_name, current_hp, max_hp, broken)


func _on_part_broken(part_name: String) -> void:
	_sync_part_from_bound_component(part_name)


func _on_part_repaired(part_name: String, current_hp: float, max_hp: float) -> void:
	var broken: bool = false
	if _bound_part_component != null and is_instance_valid(_bound_part_component) and _bound_part_component.has_method("is_part_broken"):
		broken = bool(_bound_part_component.call("is_part_broken", part_name))
	update_part_status(part_name, current_hp, max_hp, broken)


func _on_mech_destroyed() -> void:
	_sync_all_parts_from_bound_component()


func _ensure_nodes() -> void:
	if _status_label == null:
		_status_label = get_node_or_null("StatusLabel") as Label
	if _speed_label == null:
		_speed_label = get_node_or_null("SpeedPanel/SpeedVBox/SpeedLabel") as Label
	if _drift_badge == null:
		_drift_badge = get_node_or_null("SpeedPanel/SpeedVBox/StateBadges/DriftBadge") as Label
	if _anchor_badge == null:
		_anchor_badge = get_node_or_null("SpeedPanel/SpeedVBox/StateBadges/AnchorBadge") as Label
	if _weapon_name_label == null:
		_weapon_name_label = get_node_or_null("AmmoPanel/AmmoVBox/WeaponNameLabel") as Label
	if _ammo_count_label == null:
		_ammo_count_label = get_node_or_null("AmmoPanel/AmmoVBox/AmmoCountLabel") as Label
	if _ammo_state_label == null:
		_ammo_state_label = get_node_or_null("AmmoPanel/AmmoVBox/AmmoStateLabel") as Label
	if _reload_container == null:
		_reload_container = get_node_or_null("CrosshairRoot/ReloadContainer") as Control
	if _reload_label == null:
		_reload_label = get_node_or_null("CrosshairRoot/ReloadContainer/ReloadLabel") as Label
	if _reload_bar == null:
		_reload_bar = get_node_or_null("CrosshairRoot/ReloadContainer/ReloadBar") as ProgressBar
	if _out_of_ammo_label == null:
		_out_of_ammo_label = get_node_or_null("CrosshairRoot/OutOfAmmoLabel") as Label
	if _crosshair_root == null:
		_crosshair_root = get_node_or_null("CrosshairRoot") as Control
	if _center_dot == null:
		_center_dot = get_node_or_null("CrosshairRoot/CenterDot") as ColorRect
	if _top_tick == null:
		_top_tick = get_node_or_null("CrosshairRoot/TopTick") as ColorRect
	if _bottom_tick == null:
		_bottom_tick = get_node_or_null("CrosshairRoot/BottomTick") as ColorRect
	if _left_tick == null:
		_left_tick = get_node_or_null("CrosshairRoot/LeftTick") as ColorRect
	if _right_tick == null:
		_right_tick = get_node_or_null("CrosshairRoot/RightTick") as ColorRect
	if _part_status_widget == null:
		_part_status_widget = get_node_or_null("PartStatusWidget") as PartStatusWidget
	if _battle_status_hud == null:
		_battle_status_hud = get_node_or_null("BattleStatusHUD") as BattleStatusHUD
	if _tactical_minimap == null:
		_tactical_minimap = get_node_or_null("TacticalMinimap") as TacticalMinimap
	if _radio_log_hud == null:
		_radio_log_hud = get_node_or_null("RadioLogHUD") as RadioLogHUD
	if _gadget_hotbar_panel == null:
		_gadget_hotbar_panel = get_node_or_null("GadgetHotbarPanel") as Panel
	if _gadget_feedback_label == null:
		_gadget_feedback_label = get_node_or_null("GadgetHotbarPanel/HotbarVBox/GadgetFeedbackLabel") as Label
	if _gadget_slots_hbox == null:
		_gadget_slots_hbox = get_node_or_null("GadgetHotbarPanel/HotbarVBox/GadgetSlotsHBox") as HBoxContainer
	if _javelin_lock_container == null:
		_javelin_lock_container = get_node_or_null("CrosshairRoot/JavelinLockContainer") as Control
	if _lock_label == null:
		_lock_label = get_node_or_null("CrosshairRoot/JavelinLockContainer/LockLabel") as Label
	if _lock_bar == null:
		_lock_bar = get_node_or_null("CrosshairRoot/JavelinLockContainer/LockBar") as ProgressBar
	if _missile_warning_panel == null:
		_missile_warning_panel = get_node_or_null("MissileWarningPanel") as Panel
	if _missile_warning_label == null:
		_missile_warning_label = get_node_or_null("MissileWarningPanel/MissileWarningLabel") as Label
	_ensure_station_prompt_nodes()
