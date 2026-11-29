class_name MechInputState
extends RefCounted

## Shared input snapshot consumed by both player-controlled and AI-controlled mechs.
## move_dir.x: right (+1) / left (-1), move_dir.y: forward (+1) / back (-1).
var move_dir: Vector2 = Vector2.ZERO
var aim_yaw: float = 0.0
var aim_pitch: float = 0.0
var aim_world_point: Vector3 = Vector3.ZERO
var has_aim_point: bool = false
var fire_pressed: bool = false
var reload_pressed: bool = false
var anchor_pressed: bool = false
var use_gadget_q: bool = false
var use_gadget_e: bool = false
var use_gadget_f: bool = false
var use_flare: bool = false
