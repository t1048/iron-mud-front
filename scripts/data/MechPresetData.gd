class_name MechPresetData
extends Resource

@export var role_id: String = "assault"
@export var display_name: String = ""
@export var chassis_type: String = "biped"
@export_file("*.tscn") var mech_scene_path: String = ""

@export_group("Part Integrity")
@export var max_torso_hp: float = 300.0
@export var max_legs_hp: float = 180.0
@export var max_arms_hp: float = 160.0

@export_group("Mobility")
@export var move_speed: float = 14.0
@export var turn_speed: float = 6.5

@export_group("Loadout")
@export var primary_weapon_paths: Array[String] = []
@export_file("*.tres") var default_weapon_path: String = ""
@export var support_equipment: Array[String] = []


func is_valid() -> bool:
	if role_id not in ["assault", "heavy", "support", "recon", "striker", "vanguard"]:
		return false
	if display_name.is_empty():
		return false
	if chassis_type not in ["biped", "quad", "biped_reverse", "biped_muscle", "biped_heavy"]:
		return false
	if mech_scene_path.is_empty() or not ResourceLoader.exists(mech_scene_path):
		return false
	if max_torso_hp <= 0.0 or max_legs_hp <= 0.0 or max_arms_hp <= 0.0:
		return false
	if move_speed <= 0.0 or turn_speed <= 0.0:
		return false
	if primary_weapon_paths.is_empty():
		return false
	if default_weapon_path.is_empty() or not primary_weapon_paths.has(default_weapon_path):
		return false
	for weapon_path in primary_weapon_paths:
		if not ResourceLoader.exists(weapon_path):
			return false
	return true
