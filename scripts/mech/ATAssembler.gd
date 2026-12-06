class_name ATAssembler
extends Node3D

signal assembled(summary: Dictionary)
signal part_equipped(slot_name: String, part: ATPartData)

const ARMOR_SHADER_PATH := "res://assets/shaders/gritty_military_armor.gdshader"
const MUSCLE_NORMAL_PATH := "res://assets/textures/at_muscle_striation_normal.png"

const PART_CATALOG: Dictionary = {
	"torso": [
		"res://data/parts/torso_assault.tres",
		"res://data/parts/torso_heavy.tres",
		"res://data/parts/torso_support.tres",
		"res://data/parts/torso_striker.tres",
		"res://data/parts/torso_vanguard.tres",
	],
	"head": [
		"res://data/parts/head_visor.tres",
		"res://data/parts/head_heavy.tres",
		"res://data/parts/head_recon.tres",
		"res://data/parts/head_striker.tres",
		"res://data/parts/head_vanguard.tres",
	],
	"arm": [
		"res://data/parts/arm_assault.tres",
		"res://data/parts/arm_heavy.tres",
		"res://data/parts/arm_support.tres",
		"res://data/parts/arm_striker.tres",
		"res://data/parts/arm_vanguard.tres",
	],
	"leg": [
		"res://data/parts/leg_biped_standard.tres",
		"res://data/parts/leg_biped_reverse.tres",
		"res://data/parts/leg_quad_tank.tres",
		"res://data/parts/leg_biped_muscle.tres",
		"res://data/parts/leg_biped_heavy.tres",
	],
	"weapon": [
		"res://data/parts/weapon_heavy_mg.tres",
		"res://data/parts/weapon_auto_cannon.tres",
		"res://data/parts/weapon_smoothbore.tres",
		"res://data/parts/weapon_smg.tres",
		"res://data/parts/weapon_pile_bunker.tres",
		"res://data/parts/weapon_rotary_mg.tres",
		"res://data/parts/weapon_land_smoothbore.tres",
	],
}

const ROLE_DEFAULT_PARTS: Dictionary = {
	"assault": {
		"torso": "res://data/parts/torso_assault.tres",
		"head": "res://data/parts/head_visor.tres",
		"arm": "res://data/parts/arm_assault.tres",
		"leg": "res://data/parts/leg_biped_standard.tres",
		"weapon": "res://data/parts/weapon_heavy_mg.tres",
	},
	"heavy": {
		"torso": "res://data/parts/torso_heavy.tres",
		"head": "res://data/parts/head_heavy.tres",
		"arm": "res://data/parts/arm_heavy.tres",
		"leg": "res://data/parts/leg_quad_tank.tres",
		"weapon": "res://data/parts/weapon_smoothbore.tres",
	},
	"support": {
		"torso": "res://data/parts/torso_support.tres",
		"head": "res://data/parts/head_recon.tres",
		"arm": "res://data/parts/arm_support.tres",
		"leg": "res://data/parts/leg_biped_standard.tres",
		"weapon": "res://data/parts/weapon_smg.tres",
	},
	"recon": {
		"torso": "res://data/parts/torso_support.tres",
		"head": "res://data/parts/head_recon.tres",
		"arm": "res://data/parts/arm_support.tres",
		"leg": "res://data/parts/leg_biped_reverse.tres",
		"weapon": "res://data/parts/weapon_smg.tres",
	},
	"striker": {
		"torso": "res://data/parts/torso_striker.tres",
		"head": "res://data/parts/head_striker.tres",
		"arm": "res://data/parts/arm_striker.tres",
		"leg": "res://data/parts/leg_biped_muscle.tres",
		"weapon": "res://data/parts/weapon_rotary_mg.tres",
	},
	"vanguard": {
		"torso": "res://data/parts/torso_vanguard.tres",
		"head": "res://data/parts/head_vanguard.tres",
		"arm": "res://data/parts/arm_vanguard.tres",
		"leg": "res://data/parts/leg_biped_heavy.tres",
		"weapon": "res://data/parts/weapon_land_smoothbore.tres",
	},
}

const WEAPON_ID_TO_PART_PATH: Dictionary = {
	"heavy_mg": "res://data/parts/weapon_heavy_mg.tres",
	"auto_cannon": "res://data/parts/weapon_auto_cannon.tres",
	"smoothbore_cannon": "res://data/parts/weapon_smoothbore.tres",
	"smg": "res://data/parts/weapon_smg.tres",
	"pile_bunker": "res://data/parts/weapon_pile_bunker.tres",
	"rotary_mg": "res://data/parts/weapon_rotary_mg.tres",
	"land_smoothbore": "res://data/parts/weapon_land_smoothbore.tres",
}

const TEAM_COLORS: Dictionary = {
	0: Color(0.20, 0.56, 0.90, 1.0),
	1: Color(0.88, 0.24, 0.18, 1.0),
}

const LEG_JOINT_NAMES: Array[String] = [
	"Pelvis",
	"LeftLeg",
	"RightLeg",
	"ChassisHull",
	"FrontGlacis",
	"LegFL",
	"LegFR",
	"LegRL",
	"LegRR",
]

const LEG_SUBJOINT_BASES: Array[String] = [
	"UpperLeg",
	"KneePivot",
	"LowerLeg",
	"RollerFoot",
	"UpperStrut",
	"LowerStrut",
	"FootPad",
	"TurnPickSpike",
]

@export var auto_assemble_on_ready: bool = true
@export var torso_part_path: String = "res://data/parts/torso_assault.tres"
@export var head_part_path: String = "res://data/parts/head_visor.tres"
@export var arm_part_path: String = "res://data/parts/arm_assault.tres"
@export var leg_part_path: String = "res://data/parts/leg_biped_standard.tres"
@export var weapon_part_path: String = "res://data/parts/weapon_heavy_mg.tres"
@export var team_id: int = 0

static var _resource_cache: Dictionary = {}
static var _texture_cache: Dictionary = {}
static var _static_material_cache: Dictionary = {}

var current_parts: Dictionary = {}
var last_assembly_summary: Dictionary = {}

var _armor_shader: Shader = null
var _instance_armor_materials: Dictionary = {}
var _slot_containers: Dictionary = {}
var _promoted_leg_nodes: Array[Node] = []
var _team_marking_node: Node3D = null
var _legacy_lower_meshes: Array[MeshInstance3D] = []
var _legacy_upper_meshes: Array[MeshInstance3D] = []
var _legacy_weapon_meshes: Array[MeshInstance3D] = []
var _legacy_cached: bool = false
var _default_muzzle_pos: Vector3 = Vector3(0.0, 0.0, -2.0)
var _default_muzzle_recorded: bool = false
var _default_weapon_mount_pos: Vector3 = Vector3(0.96, 0.42, -0.2)
var _default_weapon_mount_recorded: bool = false


static func clear_caches() -> void:
	_resource_cache.clear()
	_texture_cache.clear()
	_static_material_cache.clear()


static func _load_resource_cached(path: String) -> Resource:
	if path.is_empty():
		return null
	if _resource_cache.has(path):
		return _resource_cache[path] as Resource
	if not ResourceLoader.exists(path):
		_resource_cache[path] = null
		return null
	var res: Resource = ResourceLoader.load(path)
	_resource_cache[path] = res
	return res


static func get_part_catalog() -> Dictionary:
	return PART_CATALOG


static func get_part_paths_for_slot(slot_name: String) -> Array[String]:
	var result: Array[String] = []
	var raw: Array = PART_CATALOG.get(slot_name, [])
	for item in raw:
		result.append(str(item))
	return result


static func get_role_default_part_paths(role_id: String, weapon_id: String = "") -> Dictionary:
	var key: String = role_id.to_lower().strip_edges()
	var base: Dictionary = ROLE_DEFAULT_PARTS.get(key, ROLE_DEFAULT_PARTS["assault"]).duplicate()
	var wid: String = weapon_id.to_lower().strip_edges()
	if not wid.is_empty() and WEAPON_ID_TO_PART_PATH.has(wid):
		base["weapon"] = str(WEAPON_ID_TO_PART_PATH[wid])
	return base


static func slot_name_for_part_type(part_type: ATPartData.PartType) -> String:
	match part_type:
		ATPartData.PartType.TORSO:
			return "torso"
		ATPartData.PartType.HEAD:
			return "head"
		ATPartData.PartType.ARM:
			return "arm"
		ATPartData.PartType.LEG:
			return "leg"
		ATPartData.PartType.WEAPON:
			return "weapon"
		_:
			return "torso"


func _ready() -> void:
	_armor_shader = _load_resource_cached(ARMOR_SHADER_PATH) as Shader
	var parent_node: Node = get_parent()
	if parent_node != null and "team_id" in parent_node:
		team_id = int(parent_node.get("team_id"))
	_cache_legacy_meshes()
	if auto_assemble_on_ready:
		assemble_default()


func assemble_default() -> Dictionary:
	return assemble_from_paths({
		"torso": torso_part_path,
		"head": head_part_path,
		"arm": arm_part_path,
		"leg": leg_part_path,
		"weapon": weapon_part_path,
	})


func assemble_from_paths(part_paths: Dictionary) -> Dictionary:
	_cache_legacy_meshes()
	if _armor_shader == null:
		_armor_shader = _load_resource_cached(ARMOR_SHADER_PATH) as Shader

	var loaded_parts: Dictionary = {}
	for slot_name: String in ["leg", "torso", "head", "arm", "weapon"]:
		var path: String = str(part_paths.get(slot_name, ""))
		if path.is_empty():
			path = _get_exported_path_for_slot(slot_name)
		var part_data: ATPartData = _load_part_data(path)
		if part_data != null:
			loaded_parts[slot_name] = part_data
			_set_exported_path_for_slot(slot_name, path)

	return assemble_from_parts(loaded_parts)


func assemble_from_parts(parts: Dictionary) -> Dictionary:
	_cache_legacy_meshes()
	if _armor_shader == null:
		_armor_shader = _load_resource_cached(ARMOR_SHADER_PATH) as Shader
	_instance_armor_materials.clear()

	for slot_name: String in ["leg", "torso", "head", "arm", "weapon"]:
		if parts.has(slot_name) and parts[slot_name] is ATPartData:
			current_parts[slot_name] = parts[slot_name]

	var summary: Dictionary = {
		"assembled_slots": [],
		"fallback_slots": [],
		"logo_materials_applied": 0,
		"armor_materials_applied": 0,
		"total_meshes": 0,
	}

	var torso_part: ATPartData = current_parts.get("torso", null) as ATPartData

	# 1. Leg (LowerBody)
	var leg_part: ATPartData = current_parts.get("leg", null) as ATPartData
	var leg_ok: bool = _rebuild_slot("leg", leg_part, torso_part, summary)
	_set_legacy_meshes_visible(_legacy_lower_meshes, not leg_ok)
	_sync_waist_and_leg_animator(leg_part, leg_ok)
	_rebind_turnpick_visuals()

	# 2. Torso / Head / Arms (UpperBody)
	var arm_part: ATPartData = current_parts.get("arm", null) as ATPartData
	var torso_ok: bool = _rebuild_slot("torso", torso_part, torso_part, summary)
	var head_ok: bool = _rebuild_slot("head", current_parts.get("head", null) as ATPartData, torso_part, summary)
	var arm_ok: bool = _rebuild_slot("arm", arm_part, torso_part, summary)
	var upper_any_ok: bool = torso_ok or head_ok or arm_ok
	_set_legacy_meshes_visible(_legacy_upper_meshes, not upper_any_ok)

	# 3. Weapon (WeaponMount)
	var weapon_part: ATPartData = current_parts.get("weapon", null) as ATPartData
	var weapon_ok: bool = _rebuild_slot("weapon", weapon_part, torso_part, summary)
	_set_legacy_meshes_visible(_legacy_weapon_meshes, not weapon_ok)
	_update_weapon_mount_position(torso_part, arm_part, leg_part, weapon_ok and arm_ok)
	_update_muzzle_point(weapon_part, weapon_ok)

	# 4. Team identification marking
	_rebuild_team_marking(torso_part)

	last_assembly_summary = summary
	assembled.emit(summary)
	return summary


func equip_part(part: ATPartData) -> bool:
	if part == null or not part.is_valid():
		return false
	var slot_name: String = slot_name_for_part_type(part.part_type)
	current_parts[slot_name] = part
	if not part.resource_path.is_empty():
		_set_exported_path_for_slot(slot_name, part.resource_path)
	assemble_from_parts(current_parts)
	part_equipped.emit(slot_name, part)
	return true


func equip_part_by_path(part_path: String) -> bool:
	var part: ATPartData = _load_part_data(part_path)
	if part == null:
		return false
	return equip_part(part)


func apply_role_and_weapon(role_id: String, weapon_id: String = "") -> Dictionary:
	var paths: Dictionary = get_role_default_part_paths(role_id, weapon_id)
	return assemble_from_paths(paths)


func set_team_id(new_team_id: int) -> void:
	if team_id == new_team_id and _team_marking_node != null:
		return
	team_id = new_team_id
	if not current_parts.is_empty():
		assemble_from_parts(current_parts)


func get_part(slot_name: String) -> ATPartData:
	return current_parts.get(slot_name, null) as ATPartData


func get_assembled_node(slot_name: String) -> Node3D:
	return _slot_containers.get(slot_name, null) as Node3D


func get_left_arm_node() -> Node3D:
	var arm_container: Node3D = _slot_containers.get("arm", null) as Node3D
	if arm_container == null or not is_instance_valid(arm_container):
		return null
	var left_arm: Node3D = arm_container.find_child("LeftArm", true, false) as Node3D
	if left_arm != null and is_instance_valid(left_arm):
		return left_arm
	var left_holder: Node3D = arm_container.get_node_or_null("LeftArmHolder") as Node3D
	if left_holder != null and is_instance_valid(left_holder):
		return left_holder
	return null


func get_right_arm_node() -> Node3D:
	var arm_container: Node3D = _slot_containers.get("arm", null) as Node3D
	if arm_container == null or not is_instance_valid(arm_container):
		return null
	var right_arm: Node3D = arm_container.find_child("RightArm", true, false) as Node3D
	if right_arm != null and is_instance_valid(right_arm):
		return right_arm
	var right_holder: Node3D = arm_container.get_node_or_null("RightArmHolder") as Node3D
	if right_holder != null and is_instance_valid(right_holder):
		return right_holder
	return null


func get_pile_spike_node() -> Node3D:
	var weapon_container: Node3D = _slot_containers.get("weapon", null) as Node3D
	if weapon_container == null or not is_instance_valid(weapon_container):
		return null
	var spike: Node3D = weapon_container.find_child("PileSpike", true, false) as Node3D
	if spike != null and is_instance_valid(spike):
		return spike
	return null


func get_total_weight() -> float:
	var total: float = 0.0
	for slot_name: String in ["torso", "head", "arm", "leg", "weapon"]:
		var p: ATPartData = current_parts.get(slot_name, null) as ATPartData
		if p != null:
			total += p.weight
	return total


func get_total_armor_bonus() -> float:
	var total: float = 0.0
	for slot_name: String in ["torso", "head", "arm", "leg", "weapon"]:
		var p: ATPartData = current_parts.get(slot_name, null) as ATPartData
		if p != null:
			total += p.armor_bonus
	return total


func get_combined_mobility_modifier() -> float:
	var mult: float = 1.0
	for slot_name: String in ["torso", "head", "arm", "leg", "weapon"]:
		var p: ATPartData = current_parts.get(slot_name, null) as ATPartData
		if p != null:
			mult *= clampf(p.mobility_modifier, 0.5, 1.5)
	return clampf(mult, 0.6, 1.4)


func get_team_color() -> Color:
	return TEAM_COLORS.get(team_id, Color(0.75, 0.75, 0.75, 1.0)) as Color


func _rebuild_slot(slot_name: String, part: ATPartData, torso_part: ATPartData, summary: Dictionary) -> bool:
	_clear_slot_container(slot_name)

	if part == null:
		(summary["fallback_slots"] as Array).append(slot_name)
		return false

	var mech_root: Node = get_parent()
	if mech_root == null:
		(summary["fallback_slots"] as Array).append(slot_name)
		return false

	var lower_body: Node3D = mech_root.get_node_or_null("LowerBody") as Node3D
	var upper_body: Node3D = mech_root.get_node_or_null("UpperBody") as Node3D
	var weapon_mount: Node3D = upper_body.get_node_or_null("WeaponMount") as Node3D if upper_body != null else null

	if slot_name == "arm":
		if part.is_armless:
			var parent_node_armless: Node3D = upper_body if upper_body != null else self
			var empty_container := Node3D.new()
			empty_container.name = "ATArmAssembly"
			parent_node_armless.add_child(empty_container)
			_slot_containers[slot_name] = empty_container
			(summary["assembled_slots"] as Array).append(slot_name)
			return true

		var left_inst: Node3D = _instantiate_part_model(part)
		var right_inst: Node3D = _instantiate_part_model(part)
		if left_inst == null or right_inst == null:
			if left_inst != null:
				left_inst.free()
			if right_inst != null:
				right_inst.free()
			(summary["fallback_slots"] as Array).append(slot_name)
			return false

		var parent_node: Node3D = upper_body if upper_body != null else self
		var container := Node3D.new()
		container.name = "ATArmAssembly"

		var left_offset: Vector3 = _get_torso_socket_offset("Socket_Shoulder_L", torso_part.left_arm_mount_offset if torso_part != null else Vector3(-0.82, 0.80, 0.0))
		var right_offset: Vector3 = _get_torso_socket_offset("Socket_Shoulder_R", torso_part.right_arm_mount_offset if torso_part != null else Vector3(0.82, 0.80, 0.0))

		var left_holder := Node3D.new()
		left_holder.name = "LeftArmHolder"
		left_holder.position = left_offset + part.attach_offset
		left_holder.scale = Vector3(-1.0, 1.0, 1.0)
		left_inst.name = "LeftArm"
		left_holder.add_child(left_inst)
		container.add_child(left_holder)

		var right_holder := Node3D.new()
		right_holder.name = "RightArmHolder"
		right_holder.position = right_offset + part.attach_offset
		right_inst.name = "RightArm"
		right_holder.add_child(right_inst)
		container.add_child(right_holder)

		_apply_materials_recursive(container, part, summary, slot_name)
		parent_node.add_child(container)
		_slot_containers[slot_name] = container
		(summary["assembled_slots"] as Array).append(slot_name)
		return true

	var model_inst: Node3D = _instantiate_part_model(part)
	if model_inst == null:
		(summary["fallback_slots"] as Array).append(slot_name)
		return false

	var target_parent: Node3D = self
	var target_pos: Vector3 = part.attach_offset
	var container_name: String = "ATPartAssembly_%s" % slot_name

	match slot_name:
		"leg":
			target_parent = lower_body if lower_body != null else self
			container_name = "ATLegAssembly"
		"torso":
			target_parent = upper_body if upper_body != null else self
			container_name = "ATTorsoAssembly"
		"head":
			target_parent = upper_body if upper_body != null else self
			container_name = "ATHeadAssembly"
			var neck_fallback: Vector3 = torso_part.head_mount_offset if torso_part != null else Vector3(0.0, 1.02, -0.04)
			target_pos += _get_torso_socket_offset("Socket_Neck", neck_fallback)
		"weapon":
			target_parent = weapon_mount if weapon_mount != null else (upper_body if upper_body != null else self)
			container_name = "ATWeaponAssembly"

	var container := Node3D.new()
	container.name = container_name
	container.position = target_pos
	container.add_child(model_inst)
	_apply_materials_recursive(container, part, summary, slot_name)
	target_parent.add_child(container)
	_slot_containers[slot_name] = container

	if slot_name == "leg" and lower_body != null:
		_promote_leg_joint_nodes(model_inst, lower_body, target_pos)

	(summary["assembled_slots"] as Array).append(slot_name)
	return true


func _promote_leg_joint_nodes(model_inst: Node3D, lower_body: Node3D, offset: Vector3) -> void:
	# Rename legacy placeholder nodes with colliding joint names so LegSuspensionAnimator
	# binds directly to the assembled .glb leg hierarchy.
	for jname: String in LEG_JOINT_NAMES:
		var existing: Node = lower_body.get_node_or_null(jname)
		if existing != null and not _promoted_leg_nodes.has(existing):
			existing.name = "Legacy_%s" % jname

	var to_promote: Array[Node3D] = []
	for child: Node in model_inst.get_children():
		if child is Node3D and LEG_JOINT_NAMES.has(str(child.name)):
			to_promote.append(child as Node3D)

	for joint_node: Node3D in to_promote:
		var local_tf: Transform3D = joint_node.transform
		local_tf.origin += offset
		model_inst.remove_child(joint_node)
		lower_body.add_child(joint_node)
		joint_node.transform = local_tf
		_normalize_leg_subjoint_names(joint_node)
		_promoted_leg_nodes.append(joint_node)


func _normalize_leg_subjoint_names(root: Node) -> void:
	for child: Node in root.get_children():
		var cname: String = str(child.name)
		for base_name: String in LEG_SUBJOINT_BASES:
			if cname != base_name and cname.begins_with(base_name):
				var suffix: String = cname.substr(base_name.length())
				if suffix.begins_with("_"):
					suffix = suffix.substr(1)
				if suffix.is_valid_int():
					child.name = base_name
					break
		_normalize_leg_subjoint_names(child)


func _clear_slot_container(slot_name: String) -> void:
	if slot_name == "leg":
		for promoted: Node in _promoted_leg_nodes:
			if promoted != null and is_instance_valid(promoted):
				_clear_material_overrides_recursive(promoted)
				if promoted.get_parent() != null:
					promoted.get_parent().remove_child(promoted)
				promoted.queue_free()
		_promoted_leg_nodes.clear()
	if _slot_containers.has(slot_name):
		var old_node: Node = _slot_containers[slot_name] as Node
		if old_node != null and is_instance_valid(old_node):
			_clear_material_overrides_recursive(old_node)
			if old_node.get_parent() != null:
				old_node.get_parent().remove_child(old_node)
			old_node.queue_free()
		_slot_containers.erase(slot_name)


func _clear_material_overrides_recursive(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		mi.material_override = null
		mi.material_overlay = null
		if mi.mesh != null:
			var surf_count: int = mi.mesh.get_surface_count()
			for s in range(surf_count):
				mi.set_surface_override_material(s, null)
	elif root is GeometryInstance3D:
		var gi: GeometryInstance3D = root as GeometryInstance3D
		gi.material_override = null
		gi.material_overlay = null
	for child: Node in root.get_children():
		_clear_material_overrides_recursive(child)


func _instantiate_part_model(part: ATPartData) -> Node3D:
	if part == null or part.model_path.is_empty():
		return null
	var packed: Resource = _load_resource_cached(part.model_path)
	if not (packed is PackedScene):
		return null
	var inst: Node = (packed as PackedScene).instantiate()
	if inst is Node3D:
		return inst as Node3D
	if inst != null:
		inst.free()
	return null


func _apply_materials_recursive(root: Node, part: ATPartData, summary: Dictionary, slot_name: String = "") -> void:
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		summary["total_meshes"] = int(summary["total_meshes"]) + 1
		var mesh: Mesh = mi.mesh
		if mesh != null:
			var surf_count: int = mesh.get_surface_count()
			for s in range(surf_count):
				var orig_mat: Material = mi.get_active_material(s)
				var mat_name: String = ""
				if orig_mat != null and not orig_mat.resource_name.is_empty():
					mat_name = orig_mat.resource_name
				elif mesh.has_method("surface_get_name"):
					mat_name = str(mesh.call("surface_get_name", s))
				if mat_name.is_empty():
					mat_name = mi.name

				var new_mat: Material = _build_material_for_surface(mat_name, part, summary, slot_name)
				if new_mat != null:
					mi.set_surface_override_material(s, new_mat)

	for child: Node in root.get_children():
		_apply_materials_recursive(child, part, summary, slot_name)


func _weathering_group_for_slot(slot_name: String) -> String:
	match slot_name:
		"leg":
			return "leg"
		"arm":
			return "arm"
		"weapon":
			return "weapon"
		_:
			return "upper"


func _build_material_for_surface(mat_name: String, part: ATPartData, summary: Dictionary, slot_name: String = "") -> Material:
	var lower: String = mat_name.to_lower()

	if lower.contains("logodecal") or lower.contains("logo"):
		var logo_path: String = part.get_resolved_logo_path()
		var logo_key: String = "logo|%s|%s" % [part.manufacturer_id, logo_path]
		var logo_mat: StandardMaterial3D = _static_material_cache.get(logo_key, null) as StandardMaterial3D
		if logo_mat == null:
			logo_mat = StandardMaterial3D.new()
			logo_mat.resource_name = "LogoDecal_%s" % part.manufacturer_id
			logo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			logo_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			logo_mat.roughness = 0.52
			logo_mat.metallic = 0.08
			logo_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.94)
			var logo_tex: Texture2D = _load_texture_cached(logo_path)
			if logo_tex != null:
				logo_mat.albedo_texture = logo_tex
			else:
				logo_mat.albedo_color = Color(0.92, 0.72, 0.22, 0.85)
			logo_mat.set_meta("manufacturer_id", part.manufacturer_id)
			logo_mat.set_meta("is_logo_decal", true)
			_static_material_cache[logo_key] = logo_mat
		summary["logo_materials_applied"] = int(summary["logo_materials_applied"]) + 1
		return logo_mat

	if lower.contains("sensorglass") or lower.contains("sensor") or lower.contains("visor") or lower.contains("lens"):
		var sensor_key: String = "sensor|%s|%s" % [part.part_id, part.sensor_color.to_html()]
		var sensor_mat: StandardMaterial3D = _static_material_cache.get(sensor_key, null) as StandardMaterial3D
		if sensor_mat == null:
			sensor_mat = StandardMaterial3D.new()
			sensor_mat.resource_name = "SensorGlass_%s" % part.part_id
			sensor_mat.albedo_color = part.sensor_color
			sensor_mat.emission_enabled = true
			sensor_mat.emission = part.sensor_color
			sensor_mat.emission_energy_multiplier = 2.2
			sensor_mat.roughness = 0.16
			sensor_mat.metallic = 0.22
			_static_material_cache[sensor_key] = sensor_mat
		return sensor_mat

	if lower.contains("turnpick") or lower.contains("spike") or lower.contains("steel"):
		var steel_mat: StandardMaterial3D = _static_material_cache.get("turnpick_steel", null) as StandardMaterial3D
		if steel_mat == null:
			steel_mat = StandardMaterial3D.new()
			steel_mat.resource_name = "TurnPickSteel"
			steel_mat.albedo_color = Color(0.46, 0.48, 0.52, 1.0)
			steel_mat.metallic = 0.88
			steel_mat.roughness = 0.34
			_static_material_cache["turnpick_steel"] = steel_mat
		return steel_mat

	if lower.contains("muscletendon") or lower.contains("tendon"):
		var tendon_mat: StandardMaterial3D = _static_material_cache.get("muscle_tendon", null) as StandardMaterial3D
		if tendon_mat == null:
			tendon_mat = StandardMaterial3D.new()
			tendon_mat.resource_name = "MuscleTendon"
			tendon_mat.albedo_color = Color(0.46, 0.46, 0.41, 1.0)
			tendon_mat.metallic = 0.08
			tendon_mat.roughness = 0.32
			tendon_mat.clearcoat_enabled = true
			tendon_mat.clearcoat = 0.45
			tendon_mat.clearcoat_roughness = 0.22
			_static_material_cache["muscle_tendon"] = tendon_mat
		return tendon_mat

	if lower.contains("musclefiber") or lower.contains("muscle"):
		var muscle_mat: StandardMaterial3D = _static_material_cache.get("muscle_fiber", null) as StandardMaterial3D
		if muscle_mat == null:
			muscle_mat = StandardMaterial3D.new()
			muscle_mat.resource_name = "MuscleFiber"
			muscle_mat.albedo_color = Color(0.025, 0.028, 0.035, 1.0)
			muscle_mat.metallic = 0.06
			muscle_mat.roughness = 0.14
			muscle_mat.clearcoat_enabled = true
			muscle_mat.clearcoat = 0.96
			muscle_mat.clearcoat_roughness = 0.09
			muscle_mat.rim_enabled = true
			muscle_mat.rim = 0.32
			muscle_mat.rim_tint = 0.25
			var normal_tex: Texture2D = _load_texture_cached(MUSCLE_NORMAL_PATH)
			if normal_tex != null:
				muscle_mat.normal_enabled = true
				muscle_mat.normal_texture = normal_tex
				muscle_mat.normal_scale = 1.25
			_static_material_cache["muscle_fiber"] = muscle_mat
		return muscle_mat

	if lower.contains("accentorange") or lower.contains("orange"):
		var orange_mat: StandardMaterial3D = _static_material_cache.get("accent_orange", null) as StandardMaterial3D
		if orange_mat == null:
			orange_mat = StandardMaterial3D.new()
			orange_mat.resource_name = "AccentOrange"
			orange_mat.albedo_color = Color(0.84, 0.36, 0.09, 1.0)
			orange_mat.metallic = 0.15
			orange_mat.roughness = 0.55
			_static_material_cache["accent_orange"] = orange_mat
		return orange_mat

	var weathering_group: String = _weathering_group_for_slot(slot_name)

	if lower.contains("armorframe") or lower.contains("frame") or lower.contains("joint") or lower.contains("barrel"):
		var frame_mat: Material = _make_armor_shader_material(
			Color(0.22, 0.24, 0.26, 1.0),
			part.frame_texture_path,
			0.64,
			0.56,
			0.22,
			0.0,
			weathering_group
		)
		summary["armor_materials_applied"] = int(summary["armor_materials_applied"]) + 1
		return frame_mat

	# Default / ArmorMain
	var main_mat: Material = _make_armor_shader_material(
		part.base_albedo,
		part.armor_texture_path,
		0.80,
		0.26,
		0.28,
		0.07,
		weathering_group
	)
	summary["armor_materials_applied"] = int(summary["armor_materials_applied"]) + 1
	return main_mat


func _make_armor_shader_material(
	albedo: Color,
	tex_path: String,
	roughness_val: float,
	metallic_val: float,
	rust_val: float,
	team_strength: float,
	weathering_group: String = "upper"
) -> Material:
	if _armor_shader == null:
		var fallback_key: String = "armor_fallback|%s|%s|%.3f|%.3f" % [albedo.to_html(), tex_path, roughness_val, metallic_val]
		var cached_std: StandardMaterial3D = _static_material_cache.get(fallback_key, null) as StandardMaterial3D
		if cached_std != null:
			return cached_std
		var std := StandardMaterial3D.new()
		std.albedo_color = albedo
		std.roughness = roughness_val
		std.metallic = metallic_val
		var fallback_tex: Texture2D = _load_texture_cached(tex_path)
		if fallback_tex != null:
			std.albedo_texture = fallback_tex
		_static_material_cache[fallback_key] = std
		return std

	# Share ShaderMaterial across meshes within the same mech and weathering group
	# while keeping separate instances across different mechs and weathering groups.
	var inst_key: String = "%s|%s|%s|%.3f|%.3f|%.3f|%.3f|%d" % [
		weathering_group,
		albedo.to_html(),
		tex_path,
		roughness_val,
		metallic_val,
		rust_val,
		team_strength,
		team_id,
	]
	if _instance_armor_materials.has(inst_key):
		return _instance_armor_materials[inst_key] as ShaderMaterial

	var mat := ShaderMaterial.new()
	mat.shader = _armor_shader
	mat.set_shader_parameter("base_albedo", albedo)
	mat.set_shader_parameter("base_roughness", roughness_val)
	mat.set_shader_parameter("base_metallic", metallic_val)
	mat.set_shader_parameter("rust_amount", rust_val)
	mat.set_shader_parameter("grime_strength", 0.30)
	mat.set_shader_parameter("mud_height", 0.90)
	mat.set_shader_parameter("team_accent_color", get_team_color())
	mat.set_shader_parameter("team_accent_strength", team_strength)

	var tex: Texture2D = _load_texture_cached(tex_path)
	if tex != null:
		mat.set_shader_parameter("albedo_texture", tex)
		mat.set_shader_parameter("use_albedo_texture", true)
		mat.set_shader_parameter("uv_scale", Vector2(1.0, 1.0))
	else:
		mat.set_shader_parameter("use_albedo_texture", false)

	_instance_armor_materials[inst_key] = mat
	return mat


func _rebuild_team_marking(torso_part: ATPartData) -> void:
	if _team_marking_node != null and is_instance_valid(_team_marking_node):
		_clear_material_overrides_recursive(_team_marking_node)
		if _team_marking_node.get_parent() != null:
			_team_marking_node.get_parent().remove_child(_team_marking_node)
		_team_marking_node.queue_free()
	_team_marking_node = null

	var mech_root: Node = get_parent()
	if mech_root == null:
		return
	var upper_body: Node3D = mech_root.get_node_or_null("UpperBody") as Node3D
	if upper_body == null:
		return

	var marking_root := Node3D.new()
	marking_root.name = "ATTeamMarking"
	upper_body.add_child(marking_root)
	_team_marking_node = marking_root

	var tc: Color = get_team_color()
	var team_mat_key: String = "team_marking|%d|%s" % [team_id, tc.to_html()]
	var team_mat: StandardMaterial3D = _static_material_cache.get(team_mat_key, null) as StandardMaterial3D
	if team_mat == null:
		team_mat = StandardMaterial3D.new()
		team_mat.resource_name = "TeamMarking_T%d" % team_id
		team_mat.albedo_color = tc
		team_mat.emission_enabled = true
		team_mat.emission = tc
		team_mat.emission_energy_multiplier = 0.85
		team_mat.roughness = 0.45
		_static_material_cache[team_mat_key] = team_mat

	var arm_part: ATPartData = current_parts.get("arm", null) as ATPartData
	var is_armless_build: bool = (arm_part != null and arm_part.is_armless)

	var stripe_mesh := BoxMesh.new()
	stripe_mesh.material = team_mat

	var left_stripe := MeshInstance3D.new()
	left_stripe.name = "TeamStripeLeft"
	left_stripe.mesh = stripe_mesh

	var right_stripe := MeshInstance3D.new()
	right_stripe.name = "TeamStripeRight"
	right_stripe.mesh = stripe_mesh

	if is_armless_build:
		stripe_mesh.size = Vector3(0.06, 0.10, 0.38)
		left_stripe.position = Vector3(-0.44, 0.44, 0.0)
		right_stripe.position = Vector3(0.44, 0.44, 0.0)
	else:
		var left_shoulder_pos: Vector3 = torso_part.left_arm_mount_offset if torso_part != null else Vector3(-0.88, 0.72, 0.0)
		var right_shoulder_pos: Vector3 = torso_part.right_arm_mount_offset if torso_part != null else Vector3(0.88, 0.72, 0.0)
		stripe_mesh.size = Vector3(0.24, 0.06, 0.52)
		left_stripe.position = left_shoulder_pos + Vector3(-0.08, 0.28, 0.0)
		right_stripe.position = right_shoulder_pos + Vector3(0.08, 0.28, 0.0)

	marking_root.add_child(left_stripe)
	marking_root.add_child(right_stripe)


func _update_weapon_mount_position(
	torso_part: ATPartData,
	arm_part: ATPartData,
	leg_part: ATPartData,
	align_to_arm: bool
) -> void:
	var mech_root: Node = get_parent()
	if mech_root == null:
		return
	var upper_body: Node3D = mech_root.get_node_or_null("UpperBody") as Node3D
	if upper_body == null:
		return
	var weapon_mount: Node3D = upper_body.get_node_or_null("WeaponMount") as Node3D
	if weapon_mount == null:
		return

	if not _default_weapon_mount_recorded:
		_default_weapon_mount_pos = weapon_mount.position
		_default_weapon_mount_recorded = true

	var is_quad: bool = false
	if leg_part != null:
		is_quad = (leg_part.chassis_type == "quad")
	elif "mech_type" in mech_root and str(mech_root.get("mech_type")) == "quad_tank":
		is_quad = true

	if align_to_arm and not is_quad and arm_part != null and arm_part.is_armless:
		var neck_fallback: Vector3 = torso_part.head_mount_offset if torso_part != null else Vector3(0.0, 0.88, -0.18)
		var neck_pos: Vector3 = _get_torso_socket_offset("Socket_Neck", neck_fallback)
		var turret_fallback: Vector3 = neck_pos + Vector3(0.0, 0.34, -0.10)
		weapon_mount.position = _get_head_socket_offset("Socket_Weapon", turret_fallback)
	elif align_to_arm and not is_quad and torso_part != null and arm_part != null:
		var shoulder_r: Vector3 = _get_torso_socket_offset("Socket_Shoulder_R", torso_part.right_arm_mount_offset)
		var weapon_sock: Vector3 = _get_arm_socket_offset("Socket_Weapon", arm_part.weapon_mount_offset)
		weapon_mount.position = shoulder_r + weapon_sock
	else:
		weapon_mount.position = _default_weapon_mount_pos


func _sync_waist_and_leg_animator(leg_part: ATPartData, leg_assembled: bool) -> void:
	var mech_root: Node = get_parent()
	if mech_root == null:
		return
	var upper_body: Node3D = mech_root.get_node_or_null("UpperBody") as Node3D
	if leg_assembled and upper_body != null and leg_part != null:
		var waist_y: float = leg_part.waist_height
		var leg_container: Node3D = _slot_containers.get("leg", null) as Node3D
		if leg_container != null and is_instance_valid(leg_container):
			var waist_sock: Node3D = leg_container.find_child("Socket_Waist", true, false) as Node3D
			if waist_sock != null:
				waist_y = waist_sock.position.y + leg_part.attach_offset.y
		if waist_y > 0.1:
			upper_body.position.y = waist_y

	var leg_anim: Node = mech_root.get_node_or_null("LegSuspensionAnimator")
	if leg_anim != null and is_instance_valid(leg_anim):
		if leg_assembled and leg_part != null:
			var target_mode: String = "standard_biped"
			if leg_part.chassis_type == "quad":
				target_mode = "quad_tank"
			elif leg_part.chassis_type == "biped_reverse":
				target_mode = "reverse_joint"
			elif leg_part.chassis_type == "biped_muscle":
				target_mode = "muscle_biped"
			if "mode" in leg_anim:
				leg_anim.set("mode", target_mode)
		if leg_anim.has_method("bind_from_parent"):
			leg_anim.call("bind_from_parent")


func _get_torso_socket_offset(socket_name: String, fallback: Vector3) -> Vector3:
	var torso_container: Node3D = _slot_containers.get("torso", null) as Node3D
	if torso_container != null and is_instance_valid(torso_container):
		var sock: Node3D = torso_container.find_child(socket_name, true, false) as Node3D
		if sock != null:
			return torso_container.position + sock.position
	return fallback


func _get_arm_socket_offset(socket_name: String, fallback: Vector3) -> Vector3:
	var arm_container: Node3D = _slot_containers.get("arm", null) as Node3D
	if arm_container != null and is_instance_valid(arm_container):
		var right_holder: Node3D = arm_container.get_node_or_null("RightArmHolder") as Node3D
		if right_holder != null:
			var sock: Node3D = right_holder.find_child(socket_name, true, false) as Node3D
			if sock != null:
				return sock.position
	return fallback


func _get_head_socket_offset(socket_name: String, fallback: Vector3) -> Vector3:
	var head_container: Node3D = _slot_containers.get("head", null) as Node3D
	if head_container != null and is_instance_valid(head_container):
		var sock: Node3D = head_container.find_child(socket_name, true, false) as Node3D
		if sock != null:
			var pos: Vector3 = sock.position
			var cur: Node = sock.get_parent()
			while cur != null and cur != head_container:
				if cur is Node3D:
					pos = (cur as Node3D).transform * pos
				cur = cur.get_parent()
			return head_container.position + pos
	return fallback


func _rebind_turnpick_visuals() -> void:
	var mech_root: Node = get_parent()
	if mech_root == null:
		return
	var turnpick: Node = mech_root.get_node_or_null("TurnPickComponent")
	if turnpick != null and turnpick.has_method("rebind_visuals"):
		turnpick.call("rebind_visuals")


func _update_muzzle_point(weapon_part: ATPartData, weapon_assembled: bool) -> void:
	var mech_root: Node = get_parent()
	if mech_root == null:
		return
	var upper_body: Node3D = mech_root.get_node_or_null("UpperBody") as Node3D
	if upper_body == null:
		return
	var weapon_mount: Node3D = upper_body.get_node_or_null("WeaponMount") as Node3D
	if weapon_mount == null:
		return
	var muzzle: Marker3D = weapon_mount.get_node_or_null("MuzzlePoint") as Marker3D
	if muzzle == null:
		return

	if not _default_muzzle_recorded:
		_default_muzzle_pos = muzzle.position
		_default_muzzle_recorded = true

	if weapon_assembled and weapon_part != null:
		var resolved_muzzle: Vector3 = weapon_part.muzzle_offset
		var weapon_container: Node3D = _slot_containers.get("weapon", null) as Node3D
		if weapon_container != null and is_instance_valid(weapon_container):
			var muzzle_sock: Node3D = weapon_container.find_child("Socket_Muzzle", true, false) as Node3D
			if muzzle_sock != null:
				resolved_muzzle = weapon_container.position + muzzle_sock.position
		if resolved_muzzle.length_squared() > 0.01:
			muzzle.position = resolved_muzzle
		else:
			muzzle.position = _default_muzzle_pos
	else:
		muzzle.position = _default_muzzle_pos


func _cache_legacy_meshes() -> void:
	if _legacy_cached:
		return
	_legacy_cached = true
	_legacy_lower_meshes.clear()
	_legacy_upper_meshes.clear()
	_legacy_weapon_meshes.clear()

	var mech_root: Node = get_parent()
	if mech_root == null:
		return

	var lower_body: Node = mech_root.get_node_or_null("LowerBody")
	if lower_body != null:
		_collect_legacy_meshes(lower_body, _legacy_lower_meshes, [])

	var upper_body: Node = mech_root.get_node_or_null("UpperBody")
	if upper_body != null:
		var weapon_mount: Node = upper_body.get_node_or_null("WeaponMount")
		_collect_legacy_meshes(upper_body, _legacy_upper_meshes, [weapon_mount])
		if weapon_mount != null:
			_collect_legacy_meshes(weapon_mount, _legacy_weapon_meshes, [])


func _collect_legacy_meshes(root: Node, out_list: Array[MeshInstance3D], skip_nodes: Array) -> void:
	for child: Node in root.get_children():
		if skip_nodes.has(child):
			continue
		var cname: String = child.name
		if cname.begins_with("AT") or cname.contains("VFX") or cname.contains("TurnPick") or cname.contains("Spike") or cname.contains("Hitbox"):
			continue
		if child is MeshInstance3D:
			out_list.append(child as MeshInstance3D)
		_collect_legacy_meshes(child, out_list, skip_nodes)


func _set_legacy_meshes_visible(list: Array[MeshInstance3D], is_visible: bool) -> void:
	for mi: MeshInstance3D in list:
		if mi != null and is_instance_valid(mi):
			mi.visible = is_visible


func _load_part_data(path: String) -> ATPartData:
	return _load_resource_cached(path) as ATPartData


func _load_texture_cached(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _texture_cache.has(path):
		return _texture_cache[path] as Texture2D

	var tex: Texture2D = _load_resource_cached(path) as Texture2D

	if tex == null:
		var abs_path: String = ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(abs_path):
			var img := Image.new()
			if img.load(abs_path) == OK:
				tex = ImageTexture.create_from_image(img)

	_texture_cache[path] = tex
	return tex


func _get_exported_path_for_slot(slot_name: String) -> String:
	match slot_name:
		"torso":
			return torso_part_path
		"head":
			return head_part_path
		"arm":
			return arm_part_path
		"leg":
			return leg_part_path
		"weapon":
			return weapon_part_path
		_:
			return ""


func _set_exported_path_for_slot(slot_name: String, path: String) -> void:
	match slot_name:
		"torso":
			torso_part_path = path
		"head":
			head_part_path = path
		"arm":
			arm_part_path = path
		"leg":
			leg_part_path = path
		"weapon":
			weapon_part_path = path
