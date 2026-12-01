class_name ATPartData
extends Resource

enum PartType {
	TORSO = 0,
	HEAD = 1,
	ARM = 2,
	LEG = 3,
	WEAPON = 4,
}

const MANUFACTURER_NAMES: Dictionary = {
	"kurogane": "黒鉄重工 (KUROGANE HEAVY INDUSTRIES)",
	"valkyria": "ヴァルキリア重機 (VALKYRIA ORDNANCE WORKS)",
	"strider": "ストライダー技研 (STRIDER DYNAMICS)",
	"ironclad": "アイアンクラッド兵器廠 (IRONCLAD ARSENAL)",
}

const MANUFACTURER_SHORT_NAMES: Dictionary = {
	"kurogane": "黒鉄重工",
	"valkyria": "ヴァルキリア重機",
	"strider": "ストライダー技研",
	"ironclad": "アイアンクラッド兵器廠",
}

const PART_TYPE_LABELS: Dictionary = {
	PartType.TORSO: "胴体 / TORSO",
	PartType.HEAD: "頭部 / HEAD",
	PartType.ARM: "腕部 / ARM",
	PartType.LEG: "脚部 / LEG",
	PartType.WEAPON: "武装 / WEAPON",
}

@export var part_id: String = ""
@export var display_name: String = ""
@export var part_type: PartType = PartType.TORSO
@export_enum("kurogane", "valkyria", "strider", "ironclad") var manufacturer_id: String = "kurogane"
@export var manufacturer_name: String = ""
@export_multiline var description: String = ""

@export_group("Assets")
@export var model_path: String = ""
@export var armor_texture_path: String = "res://assets/textures/at_armor_olive.png"
@export var frame_texture_path: String = "res://assets/textures/at_armor_gunmetal.png"
@export var logo_texture_path: String = "res://assets/textures/logos/logo_kurogane.png"
@export var base_albedo: Color = Color(0.32, 0.36, 0.25, 1.0)
@export var sensor_color: Color = Color(0.95, 0.48, 0.1, 1.0)

@export_group("Stats")
@export var weight: float = 10.0
@export var armor_bonus: float = 0.0
@export var mobility_modifier: float = 1.0

@export_group("Attachment & Compatibility")
@export var attach_offset: Vector3 = Vector3.ZERO
@export var head_mount_offset: Vector3 = Vector3(0.0, 1.02, -0.04)
@export var left_arm_mount_offset: Vector3 = Vector3(-0.82, 0.80, 0.0)
@export var right_arm_mount_offset: Vector3 = Vector3(0.82, 0.80, 0.0)
@export var weapon_mount_offset: Vector3 = Vector3(0.04, -0.48, -0.56)
@export var muzzle_offset: Vector3 = Vector3(0.0, 0.10, -1.66)
@export var waist_height: float = 1.52
@export var weapon_id: String = ""
@export var chassis_type: String = "biped"
@export var is_armless: bool = false


func get_manufacturer_display_name() -> String:
	if not manufacturer_name.is_empty():
		return manufacturer_name
	return str(MANUFACTURER_NAMES.get(manufacturer_id, manufacturer_id.to_upper()))


func get_manufacturer_short_name() -> String:
	return str(MANUFACTURER_SHORT_NAMES.get(manufacturer_id, get_manufacturer_display_name()))


func get_part_type_label() -> String:
	return str(PART_TYPE_LABELS.get(part_type, "PART"))


func get_resolved_logo_path() -> String:
	if not logo_texture_path.is_empty():
		return logo_texture_path
	return "res://assets/textures/logos/logo_%s.png" % manufacturer_id


func is_valid() -> bool:
	if part_id.is_empty() or display_name.is_empty():
		return false
	if manufacturer_id not in ["kurogane", "valkyria", "strider", "ironclad"]:
		return false
	if model_path.is_empty():
		return false
	if weight <= 0.0 or mobility_modifier <= 0.0:
		return false
	return true
