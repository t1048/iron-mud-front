class_name MechWeatheringComponent
extends Node

signal weathering_changed(rust_level: float, mud_level: float, soot_level: float)

const ARMOR_SHADER_PATH := "res://assets/shaders/gritty_military_armor.gdshader"
const MAX_SCORCH_MARKS: int = 8

@export_group("Rust Accumulation")
@export var base_rust_amount: float = 0.02
@export var max_rust_amount: float = 0.65
@export var rust_per_second: float = 0.0005
@export var rust_per_damage: float = 0.0022
@export var rust_on_part_broken: float = 0.12

@export_group("Mud Accumulation")
@export var base_mud_amount: float = 0.02
@export var max_mud_amount: float = 0.72
@export var base_mud_height: float = 0.14
@export var max_mud_height: float = 0.98
@export var mud_per_meter: float = 0.00065
@export var drift_mud_multiplier: float = 1.8
@export var turnpick_mud_burst: float = 0.035

@export_group("Soot & Scorch Accumulation")
@export var base_grime_strength: float = 0.10
@export var max_grime_strength: float = 0.28
@export var max_soot_amount: float = 0.72
@export var soot_per_shot: float = 0.0024
@export var soot_per_damage: float = 0.0020
@export var soot_on_part_broken: float = 0.14

@export_group("Sync Throttling")
@export var uniform_update_interval: float = 0.2
@export var significant_level_delta: float = 0.015

var rust_level: float = 0.0
var mud_level: float = 0.0
var soot_level: float = 0.0

var _mech: Node3D = null
var _lower_body: Node3D = null
var _upper_body: Node3D = null
var _weapon_mount: Node3D = null
var _part_damage: PartDamageComponent = null
var _assembler: ATAssembler = null
var _turn_pick: TurnPickComponent = null

# Array of { "material": ShaderMaterial, "body_group": String, "slot_bias": String }
var _tracked_materials: Array[Dictionary] = []
var _scorch_upper: Array[Vector4] = []
var _scorch_lower: Array[Vector4] = []
var _scorch_upper_padded: Array[Vector4] = []
var _scorch_lower_padded: Array[Vector4] = []
var _scorch_upper_cursor: int = 0
var _scorch_lower_cursor: int = 0
var _materials_dirty: bool = true
var _uniform_sync_accum: float = 0.0
var _last_synced_rust: float = -1.0
var _last_synced_mud: float = -1.0
var _last_synced_soot: float = -1.0


func _init() -> void:
	_scorch_upper_padded.resize(MAX_SCORCH_MARKS)
	_scorch_lower_padded.resize(MAX_SCORCH_MARKS)
	for idx: int in range(MAX_SCORCH_MARKS):
		_scorch_upper_padded[idx] = Vector4.ZERO
		_scorch_lower_padded[idx] = Vector4.ZERO


func bind_to_mech(mech: Node3D) -> void:
	if mech == null or not is_instance_valid(mech):
		return
	_mech = mech
	_lower_body = mech.get_node_or_null("LowerBody") as Node3D
	_upper_body = mech.get_node_or_null("UpperBody") as Node3D
	_weapon_mount = _upper_body.get_node_or_null("WeaponMount") as Node3D if _upper_body != null else null

	_bind_signals()
	refresh_materials()


func _bind_signals() -> void:
	if _mech == null or not is_instance_valid(_mech):
		return

	if _mech.has_signal("weapon_fired"):
		if not _mech.is_connected("weapon_fired", _on_weapon_fired):
			_mech.connect("weapon_fired", _on_weapon_fired)

	var pdc: PartDamageComponent = _mech.get_node_or_null("PartDamageComponent") as PartDamageComponent
	if pdc != null and pdc != _part_damage:
		_part_damage = pdc
		if not _part_damage.part_damaged.is_connected(_on_part_damaged):
			_part_damage.part_damaged.connect(_on_part_damaged)
		if not _part_damage.part_broken.is_connected(_on_part_broken):
			_part_damage.part_broken.connect(_on_part_broken)

	var assembler: ATAssembler = _mech.get_node_or_null("ATAssembler") as ATAssembler
	if assembler != null and assembler != _assembler:
		_assembler = assembler
		if not _assembler.assembled.is_connected(_on_at_assembled):
			_assembler.assembled.connect(_on_at_assembled)

	var tp: TurnPickComponent = _mech.get_node_or_null("TurnPickComponent") as TurnPickComponent
	if tp != null and tp != _turn_pick:
		_turn_pick = tp
		if not _turn_pick.turnpick_planted.is_connected(_on_turnpick_planted):
			_turn_pick.turnpick_planted.connect(_on_turnpick_planted)


func refresh_materials() -> void:
	_tracked_materials.clear()
	if _mech == null or not is_instance_valid(_mech):
		return

	_bind_signals()

	var seen_mats: Dictionary = {}
	if _lower_body != null and is_instance_valid(_lower_body):
		_collect_armor_materials(_lower_body, "lower", "leg", seen_mats)
	if _weapon_mount != null and is_instance_valid(_weapon_mount):
		_collect_armor_materials(_weapon_mount, "upper", "weapon", seen_mats)
	if _upper_body != null and is_instance_valid(_upper_body):
		_collect_armor_materials(_upper_body, "upper", "upper", seen_mats)

	_materials_dirty = true
	_apply_weathering_to_materials(true)


func _collect_armor_materials(root: Node, body_group: String, default_slot: String, seen_mats: Dictionary) -> void:
	if root == null or not is_instance_valid(root):
		return
	var current_slot: String = default_slot
	var nname: String = str(root.name)
	if nname == "ATWeaponAssembly" or nname == "WeaponMount":
		current_slot = "weapon"
	elif nname == "ATArmAssembly":
		current_slot = "arm"
	elif nname == "ATLegAssembly":
		current_slot = "leg"

	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.material_override is ShaderMaterial:
			_register_shader_material(mi.material_override as ShaderMaterial, body_group, current_slot, seen_mats)
		if mi.mesh != null:
			var surf_count: int = mi.mesh.get_surface_count()
			for s in range(surf_count):
				var surf_mat: Material = mi.get_surface_override_material(s)
				if surf_mat == null:
					surf_mat = mi.get_active_material(s)
				if surf_mat is ShaderMaterial:
					_register_shader_material(surf_mat as ShaderMaterial, body_group, current_slot, seen_mats)

	for child: Node in root.get_children():
		_collect_armor_materials(child, body_group, current_slot, seen_mats)


func _register_shader_material(mat: ShaderMaterial, body_group: String, slot_bias: String, seen_mats: Dictionary) -> void:
	if mat == null or mat.shader == null:
		return
	var res_path: String = mat.shader.resource_path
	if res_path != ARMOR_SHADER_PATH and not res_path.ends_with("gritty_military_armor.gdshader"):
		return
	var id: int = mat.get_instance_id()
	if seen_mats.has(id):
		return
	seen_mats[id] = true
	_tracked_materials.append({
		"material": mat,
		"body_group": body_group,
		"slot_bias": slot_bias,
	})


func step_weathering(delta: float, speed_mps: float, is_grounded: bool, is_drifting: bool) -> void:
	if delta <= 0.0:
		return
	if _mech == null or not is_instance_valid(_mech):
		return

	if _part_damage != null and _part_damage.is_destroyed():
		_uniform_sync_accum += delta
		if _uniform_sync_accum >= uniform_update_interval:
			_uniform_sync_accum = 0.0
			_update_spatial_uniforms()
		return

	var prev_rust: float = rust_level
	var prev_mud: float = mud_level

	# 1. Gradual battlefield oxidation / rust over active combat time.
	rust_level = clampf(rust_level + rust_per_second * delta, 0.0, 1.0)

	# 2. Mud splatter accumulation from ground travel, boosted during drifts.
	if is_grounded and speed_mps > 0.25:
		var dist_m: float = speed_mps * delta
		var mult: float = drift_mud_multiplier if is_drifting else 1.0
		mud_level = clampf(mud_level + dist_m * mud_per_meter * mult, 0.0, 1.0)

	var changed: bool = not is_equal_approx(prev_rust, rust_level) or not is_equal_approx(prev_mud, mud_level)
	if changed:
		_materials_dirty = true

	_uniform_sync_accum += delta
	var has_significant_delta: bool = (
		absf(rust_level - _last_synced_rust) >= significant_level_delta
		or absf(mud_level - _last_synced_mud) >= significant_level_delta
		or absf(soot_level - _last_synced_soot) >= significant_level_delta
	)
	if _uniform_sync_accum >= uniform_update_interval or has_significant_delta:
		_uniform_sync_accum = 0.0
		if _materials_dirty or has_significant_delta:
			weathering_changed.emit(rust_level, mud_level, soot_level)
			_apply_weathering_to_materials(true)
		else:
			_update_spatial_uniforms()


func record_weapon_fired(recoil_strength: float = 1.0) -> void:
	var scale: float = clampf(recoil_strength, 0.35, 3.0)
	var prev_soot: float = soot_level
	soot_level = clampf(soot_level + soot_per_shot * scale, 0.0, 1.0)
	if not is_equal_approx(prev_soot, soot_level):
		_materials_dirty = true
		if absf(soot_level - _last_synced_soot) >= significant_level_delta:
			_uniform_sync_accum = 0.0
			weathering_changed.emit(rust_level, mud_level, soot_level)
			_apply_weathering_to_materials(true)


func record_turnpick_impact() -> void:
	var prev_mud: float = mud_level
	mud_level = clampf(mud_level + turnpick_mud_burst, 0.0, 1.0)
	if not is_equal_approx(prev_mud, mud_level):
		_materials_dirty = true
		_uniform_sync_accum = 0.0
		weathering_changed.emit(rust_level, mud_level, soot_level)
		_apply_weathering_to_materials(true)


func record_damage(_part_name: String, damage_amount: float) -> void:
	if damage_amount <= 0.0:
		return
	var prev_rust: float = rust_level
	var prev_soot: float = soot_level
	rust_level = clampf(rust_level + damage_amount * rust_per_damage, 0.0, 1.0)
	soot_level = clampf(soot_level + damage_amount * soot_per_damage, 0.0, 1.0)
	if not is_equal_approx(prev_rust, rust_level) or not is_equal_approx(prev_soot, soot_level):
		_materials_dirty = true
		_uniform_sync_accum = 0.0
		weathering_changed.emit(rust_level, mud_level, soot_level)
		_apply_weathering_to_materials(true)


func record_part_broken(_part_name: String) -> void:
	var prev_rust: float = rust_level
	var prev_soot: float = soot_level
	rust_level = clampf(rust_level + rust_on_part_broken, 0.0, 1.0)
	soot_level = clampf(soot_level + soot_on_part_broken, 0.0, 1.0)
	if not is_equal_approx(prev_rust, rust_level) or not is_equal_approx(prev_soot, soot_level):
		_materials_dirty = true
		_uniform_sync_accum = 0.0
		weathering_changed.emit(rust_level, mud_level, soot_level)
		_apply_weathering_to_materials(true)


func record_impact_scorch(part_name: String, damage_amount: float, hit_world_pos: Vector3) -> void:
	if _mech == null or not is_instance_valid(_mech):
		return
	var is_lower: bool = part_name.to_lower() == PartDamageComponent.PART_LEGS
	var ref_node: Node3D = _lower_body if is_lower else _upper_body
	if ref_node == null or not is_instance_valid(ref_node):
		ref_node = _mech

	var local_pos: Vector3
	if ref_node.is_inside_tree():
		local_pos = ref_node.to_local(hit_world_pos)
	else:
		local_pos = hit_world_pos - ref_node.position

	var radius: float = clampf(0.14 + damage_amount * 0.003, 0.14, 0.34)
	var mark := Vector4(local_pos.x, local_pos.y, local_pos.z, radius)

	if is_lower:
		if _scorch_lower.size() < MAX_SCORCH_MARKS:
			_scorch_lower.append(mark)
		else:
			_scorch_lower[_scorch_lower_cursor] = mark
			_scorch_lower_cursor = (_scorch_lower_cursor + 1) % MAX_SCORCH_MARKS
	else:
		if _scorch_upper.size() < MAX_SCORCH_MARKS:
			_scorch_upper.append(mark)
		else:
			_scorch_upper[_scorch_upper_cursor] = mark
			_scorch_upper_cursor = (_scorch_upper_cursor + 1) % MAX_SCORCH_MARKS

	_materials_dirty = true
	_uniform_sync_accum = 0.0
	_apply_weathering_to_materials(true)


func reset_weathering() -> void:
	rust_level = 0.0
	mud_level = 0.0
	soot_level = 0.0
	_scorch_upper.clear()
	_scorch_lower.clear()
	_scorch_upper_cursor = 0
	_scorch_lower_cursor = 0
	_materials_dirty = true
	_uniform_sync_accum = 0.0
	weathering_changed.emit(rust_level, mud_level, soot_level)
	_apply_weathering_to_materials(true)


func get_weathering_state() -> Dictionary:
	return {
		"rust_level": rust_level,
		"mud_level": mud_level,
		"soot_level": soot_level,
		"scorch_upper_count": _scorch_upper.size(),
		"scorch_lower_count": _scorch_lower.size(),
		"tracked_material_count": _tracked_materials.size(),
	}


func get_tracked_materials() -> Array[ShaderMaterial]:
	var result: Array[ShaderMaterial] = []
	for entry: Dictionary in _tracked_materials:
		var mat: ShaderMaterial = entry.get("material", null) as ShaderMaterial
		if mat != null and is_instance_valid(mat):
			result.append(mat)
	return result


func _apply_weathering_to_materials(force_levels: bool) -> void:
	if _tracked_materials.is_empty():
		return

	var update_levels: bool = force_levels or _materials_dirty
	_materials_dirty = false
	if update_levels:
		_last_synced_rust = rust_level
		_last_synced_mud = mud_level
		_last_synced_soot = soot_level
		_fill_scorch_padded_array(_scorch_upper, _scorch_upper_padded)
		_fill_scorch_padded_array(_scorch_lower, _scorch_lower_padded)

	var ground_y: float = _get_mech_ground_y()
	var lower_inv: Transform3D = _get_body_inv_transform(_lower_body)
	var upper_inv: Transform3D = _get_body_inv_transform(_upper_body)

	var combined_grime: float = clampf((soot_level + mud_level * 0.5 + rust_level * 0.5) * 0.55, 0.0, 1.0)
	var grime_val: float = lerpf(base_grime_strength, max_grime_strength, combined_grime)
	var mud_h_val: float = lerpf(base_mud_height, max_mud_height, mud_level)

	var i: int = _tracked_materials.size() - 1
	while i >= 0:
		var entry: Dictionary = _tracked_materials[i]
		var mat: ShaderMaterial = entry.get("material", null) as ShaderMaterial
		if mat == null or not is_instance_valid(mat):
			_tracked_materials.remove_at(i)
			i -= 1
			continue

		var body_group: String = str(entry.get("body_group", "upper"))
		var slot_bias: String = str(entry.get("slot_bias", "upper"))

		mat.set_shader_parameter("mech_ground_y", ground_y)
		mat.set_shader_parameter("body_inv_transform", lower_inv if body_group == "lower" else upper_inv)

		if update_levels:
			var rust_val: float = lerpf(base_rust_amount, max_rust_amount, rust_level)
			var mud_slot_mult: float = 1.0 if slot_bias == "leg" else 0.15
			var mud_val: float = clampf(lerpf(base_mud_amount, max_mud_amount, mud_level) * mud_slot_mult, 0.0, 1.0)
			var soot_slot_mult: float = 0.70
			if slot_bias == "weapon":
				soot_slot_mult = 1.15
			elif slot_bias == "arm":
				soot_slot_mult = 0.95
			elif slot_bias == "leg":
				soot_slot_mult = 0.45
			var soot_val: float = clampf(soot_level * max_soot_amount * soot_slot_mult, 0.0, 1.0)

			mat.set_shader_parameter("rust_amount", rust_val)
			mat.set_shader_parameter("mud_amount", mud_val)
			mat.set_shader_parameter("mud_height", mud_h_val)
			mat.set_shader_parameter("soot_amount", soot_val)
			mat.set_shader_parameter("grime_strength", grime_val)
			if body_group == "lower":
				mat.set_shader_parameter("scorch_count", _scorch_lower.size())
				mat.set_shader_parameter("scorch_points", _scorch_lower_padded)
			else:
				mat.set_shader_parameter("scorch_count", _scorch_upper.size())
				mat.set_shader_parameter("scorch_points", _scorch_upper_padded)

		i -= 1


func _update_spatial_uniforms() -> void:
	if _tracked_materials.is_empty():
		return
	var ground_y: float = _get_mech_ground_y()
	var lower_inv: Transform3D = _get_body_inv_transform(_lower_body)
	var upper_inv: Transform3D = _get_body_inv_transform(_upper_body)
	for entry: Dictionary in _tracked_materials:
		var mat: ShaderMaterial = entry.get("material", null) as ShaderMaterial
		if mat == null or not is_instance_valid(mat):
			continue
		var body_group: String = str(entry.get("body_group", "upper"))
		mat.set_shader_parameter("mech_ground_y", ground_y)
		mat.set_shader_parameter("body_inv_transform", lower_inv if body_group == "lower" else upper_inv)


func _get_mech_ground_y() -> float:
	if _mech == null or not is_instance_valid(_mech):
		return 0.0
	return _mech.global_position.y if _mech.is_inside_tree() else _mech.position.y


func _get_body_inv_transform(body_node: Node3D) -> Transform3D:
	var node: Node3D = body_node if (body_node != null and is_instance_valid(body_node)) else _mech
	if node == null or not is_instance_valid(node):
		return Transform3D.IDENTITY
	var tf: Transform3D = node.global_transform if node.is_inside_tree() else node.transform
	return tf.affine_inverse()


func _fill_scorch_padded_array(source: Array[Vector4], dest: Array[Vector4]) -> void:
	if dest.size() != MAX_SCORCH_MARKS:
		dest.resize(MAX_SCORCH_MARKS)
	var src_size: int = source.size()
	for idx: int in range(MAX_SCORCH_MARKS):
		if idx < src_size:
			dest[idx] = source[idx]
		else:
			dest[idx] = Vector4.ZERO


func _on_weapon_fired(recoil_strength: float) -> void:
	record_weapon_fired(recoil_strength)


func _on_part_damaged(part_name: String, amount: float, _current_hp: float, _max_hp: float) -> void:
	record_damage(part_name, amount)


func _on_part_broken(part_name: String) -> void:
	record_part_broken(part_name)


func _on_turnpick_planted(_world_pos: Vector3, _side: int) -> void:
	record_turnpick_impact()


func _on_at_assembled(_summary: Dictionary) -> void:
	refresh_materials()
