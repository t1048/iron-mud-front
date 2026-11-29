class_name WeaponData
extends Resource

@export var weapon_id: String = ""
@export var display_name: String = ""
@export var role_tag: String = "assault"

@export_group("Ballistics")
@export var damage: float = 18.0
@export var fire_rate: float = 7.5
@export var muzzle_velocity: float = 110.0
@export var gravity_scale: float = 1.0
@export var spread_deg: float = 2.2

@export_group("Ammo & Reload")
@export var mag_size: int = 40
@export var reserve_ammo: int = 200
@export var reload_time: float = 2.2

@export_group("Recoil & Visuals")
@export var recoil_pitch: float = 0.35
@export var recoil_yaw: float = 0.12
@export var projectile_color: Color = Color(1.0, 0.72, 0.25, 1.0)

@export_group("Explosive")
@export var is_explosive: bool = false
@export var blast_radius: float = 0.0


func get_projectile_gravity(default_gravity: float = 9.8) -> float:
	return default_gravity * gravity_scale


func is_valid() -> bool:
	if weapon_id.is_empty() or display_name.is_empty():
		return false
	if damage <= 0.0 or fire_rate <= 0.0 or muzzle_velocity <= 0.0:
		return false
	if gravity_scale < 0.0 or spread_deg < 0.0:
		return false
	if mag_size <= 0 or reserve_ammo < 0 or reload_time <= 0.0:
		return false
	if recoil_pitch < 0.0 or recoil_yaw < 0.0:
		return false
	if is_explosive and blast_radius <= 0.0:
		return false
	if not is_explosive and blast_radius < 0.0:
		return false
	return true
