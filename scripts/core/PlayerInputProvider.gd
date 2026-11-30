class_name PlayerInputProvider
extends Node

signal look_delta(delta_yaw: float, delta_pitch: float)
signal switch_mech_requested()
signal radio_requested(slot: int)

@export var mouse_sensitivity: float = 0.0025
@export var auto_capture_mouse: bool = true
@export var handle_escape_mouse_toggle: bool = false

var _mouse_captured: bool = false


func _ready() -> void:
	if auto_capture_mouse and not _is_headless():
		set_mouse_captured(true)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _is_mouse_currently_captured():
			var delta_yaw: float = -motion.relative.x * mouse_sensitivity
			var delta_pitch: float = -motion.relative.y * mouse_sensitivity
			look_delta.emit(delta_yaw, delta_pitch)
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var tree := get_tree()
		var is_paused: bool = tree != null and tree.paused
		if not is_paused and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not _is_mouse_currently_captured() and not _is_headless():
			set_mouse_captured(true)
			return

	if handle_escape_mouse_toggle and _is_event_action_pressed(event, "toggle_mouse_capture"):
		if not _is_headless():
			set_mouse_captured(not _is_mouse_currently_captured())
		return

	if _is_event_action_pressed(event, "switch_mech"):
		switch_mech_requested.emit()
		return

	if _is_event_action_pressed(event, "radio_1"):
		radio_requested.emit(1)
	elif _is_event_action_pressed(event, "radio_2"):
		radio_requested.emit(2)
	elif _is_event_action_pressed(event, "radio_3"):
		radio_requested.emit(3)
	elif _is_event_action_pressed(event, "radio_4"):
		radio_requested.emit(4)


func set_mouse_captured(captured: bool) -> void:
	_mouse_captured = captured
	if _is_headless():
		return
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE)


func is_mouse_captured() -> bool:
	return _is_mouse_currently_captured()


func build_input_state(
	aim_yaw: float,
	aim_pitch: float,
	aim_world_point: Vector3,
	has_aim_point: bool
) -> MechInputState:
	var state := MechInputState.new()

	var move_x: float = 0.0
	if _is_action_pressed("move_right"):
		move_x += 1.0
	if _is_action_pressed("move_left"):
		move_x -= 1.0

	var move_y: float = 0.0
	if _is_action_pressed("move_forward"):
		move_y += 1.0
	if _is_action_pressed("move_back"):
		move_y -= 1.0

	var move_vec := Vector2(move_x, move_y)
	if move_vec.length_squared() > 1.0:
		move_vec = move_vec.normalized()

	state.move_dir = move_vec
	state.aim_yaw = aim_yaw
	state.aim_pitch = aim_pitch
	state.aim_world_point = aim_world_point
	state.has_aim_point = has_aim_point
	state.fire_pressed = _is_action_pressed("fire")
	state.reload_pressed = _is_action_pressed("reload")
	state.anchor_pressed = _is_action_pressed("anchor_stance")
	state.use_gadget_q = _is_action_pressed("gadget_q")
	state.use_gadget_e = _is_action_pressed("gadget_e")
	state.use_gadget_f = _is_action_pressed("gadget_f")
	state.use_flare = _is_action_pressed("gadget_flare")
	return state


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _is_mouse_currently_captured() -> bool:
	if _is_headless():
		return false
	return Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED


func _is_action_pressed(action_name: StringName) -> bool:
	if not InputMap.has_action(action_name):
		return false
	return Input.is_action_pressed(action_name)


func _is_event_action_pressed(event: InputEvent, action_name: StringName) -> bool:
	if not InputMap.has_action(action_name):
		return false
	return event.is_action_pressed(action_name)
