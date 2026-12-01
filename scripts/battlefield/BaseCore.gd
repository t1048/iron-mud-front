class_name BaseCore
extends StaticBody3D

signal core_damaged(team_id: int, current_hp: float, max_hp: float)
signal core_destroyed(team_id: int)
signal core_under_attack(team_id: int, attacker: Node, core_position: Vector3)

const COLOR_FRIENDLY_GLOW := Color(0.22, 0.72, 0.92, 1.0)
const COLOR_ENEMY_GLOW := Color(0.92, 0.30, 0.16, 1.0)
const COLOR_DEAD_GLOW := Color(0.14, 0.12, 0.12, 1.0)

@export var team_id: int = 0
@export var max_hp: float = 2000.0
@export var intrusion_radius: float = 26.0
@export var alert_duration: float = 6.0
@export var alert_reemit_interval: float = 1.5

var current_hp: float = 2000.0
var damage_multiplier: float = 0.5
var _destroyed: bool = false
var _glow_material: StandardMaterial3D = null
var _under_attack_timer: float = 0.0
var _alert_emit_cooldown: float = 0.0
var _last_attacker: Node = null
var _intruder_detected: bool = false

@onready var _reactor_glow_mesh: MeshInstance3D = get_node_or_null("ReactorGlowMesh") as MeshInstance3D
@onready var _core_light: OmniLight3D = get_node_or_null("CoreLight") as OmniLight3D


func _ready() -> void:
	add_to_group("base_cores")
	add_to_group("lockable_target")
	current_hp = maxf(max_hp, 1.0)
	_destroyed = false
	_under_attack_timer = 0.0
	_alert_emit_cooldown = 0.0
	_last_attacker = null
	_intruder_detected = false
	_setup_visual_materials()
	_update_core_visuals()


func _physics_process(delta: float) -> void:
	step_base_defense_sensor(delta)


func step_base_defense_sensor(delta: float, candidate_mechs: Array = []) -> void:
	var dt: float = maxf(0.0, delta)
	if _under_attack_timer > 0.0:
		_under_attack_timer = maxf(0.0, _under_attack_timer - dt)
	if _alert_emit_cooldown > 0.0:
		_alert_emit_cooldown = maxf(0.0, _alert_emit_cooldown - dt)

	if is_destroyed():
		_under_attack_timer = 0.0
		_intruder_detected = false
		return

	var intruder: Node = detect_enemy_intruder(candidate_mechs)
	_intruder_detected = intruder != null
	if intruder != null:
		_trigger_under_attack(intruder, false)
	elif _under_attack_timer <= 0.0:
		_last_attacker = null


func detect_enemy_intruder(candidate_mechs: Array = []) -> Node:
	if is_destroyed() or intrusion_radius <= 0.0:
		return null

	var candidates: Array = candidate_mechs
	if candidates.is_empty() and is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			candidates = tree.get_nodes_in_group("mechs")

	var core_pos: Vector3 = get_core_position()
	var radius_sq: float = intrusion_radius * intrusion_radius
	var nearest_intruder: Node = null
	var nearest_dist_sq: float = INF

	for item: Variant in candidates:
		if not is_instance_valid(item) or not (item is Node3D):
			continue
		var unit: Node3D = item as Node3D
		if unit == self:
			continue
		if not ("team_id" in unit):
			continue
		var unit_team: int = int(unit.get("team_id"))
		if unit_team < 0 or unit_team == team_id:
			continue
		if not _is_unit_alive(unit):
			continue

		var unit_pos: Vector3 = unit.global_position if unit.is_inside_tree() else unit.position
		var dx: float = unit_pos.x - core_pos.x
		var dz: float = unit_pos.z - core_pos.z
		var dist_sq: float = dx * dx + dz * dz
		if dist_sq <= radius_sq and dist_sq < nearest_dist_sq:
			nearest_dist_sq = dist_sq
			nearest_intruder = unit

	return nearest_intruder


func set_damage_multiplier(mult: float) -> void:
	damage_multiplier = maxf(0.0, mult)


func apply_damage(amount: float, attacker: Node = null) -> float:
	if _destroyed or amount <= 0.0:
		return 0.0
	var scaled_amount: float = amount * maxf(0.0, damage_multiplier)
	if scaled_amount <= 0.0:
		return 0.0
	var before: float = current_hp
	current_hp = maxf(0.0, current_hp - scaled_amount)
	var applied: float = before - current_hp
	_update_core_visuals()
	if applied > 0.0:
		core_damaged.emit(team_id, current_hp, max_hp)
		var resolved_attacker: Node = attacker if is_instance_valid(attacker) else detect_enemy_intruder()
		_trigger_under_attack(resolved_attacker, true)
	if current_hp <= 0.0 and not _destroyed:
		_destroyed = true
		_under_attack_timer = 0.0
		_intruder_detected = false
		_update_core_visuals()
		core_destroyed.emit(team_id)
	return applied


func take_damage(amount: float, attacker: Node = null) -> float:
	return apply_damage(amount, attacker)


func receive_hit(damage: float, attacker: Node = null) -> float:
	return apply_damage(damage, attacker)


func apply_part_damage(_part_name: String, amount: float, attacker: Node = null) -> float:
	return apply_damage(amount, attacker)


func get_hp_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 0.001), 0.0, 1.0)


func is_destroyed() -> bool:
	return _destroyed or current_hp <= 0.0


func is_under_attack() -> bool:
	return not is_destroyed() and (_under_attack_timer > 0.0 or _intruder_detected)


func get_last_attacker() -> Node:
	if _last_attacker != null and is_instance_valid(_last_attacker):
		return _last_attacker
	return null


func get_core_position() -> Vector3:
	return global_position if is_inside_tree() else position


func reset_core() -> void:
	current_hp = maxf(max_hp, 1.0)
	_destroyed = false
	_under_attack_timer = 0.0
	_alert_emit_cooldown = 0.0
	_last_attacker = null
	_intruder_detected = false
	_update_core_visuals()


func get_state_dict() -> Dictionary:
	return {
		"team_id": team_id,
		"hp": current_hp,
		"max_hp": max_hp,
		"hp_ratio": get_hp_ratio(),
		"destroyed": is_destroyed(),
		"under_attack": is_under_attack(),
		"damage_multiplier": damage_multiplier,
		"position": get_core_position(),
	}


func _trigger_under_attack(attacker: Node, force_emit: bool) -> void:
	if is_destroyed():
		return
	var was_alert: bool = _under_attack_timer > 0.0
	_under_attack_timer = maxf(alert_duration, 0.5)
	if attacker != null and is_instance_valid(attacker):
		_last_attacker = attacker
	if force_emit or not was_alert or _alert_emit_cooldown <= 0.0:
		_alert_emit_cooldown = maxf(alert_reemit_interval, 0.25)
		core_under_attack.emit(team_id, get_last_attacker(), get_core_position())


func _is_unit_alive(unit: Node) -> bool:
	if unit == null or not is_instance_valid(unit):
		return false
	if unit.has_method("is_destroyed"):
		return not bool(unit.call("is_destroyed"))
	if unit.has_method("get_part_damage_component"):
		var pdc: Variant = unit.call("get_part_damage_component")
		if is_instance_valid(pdc) and pdc is Object and (pdc as Object).has_method("is_destroyed"):
			return not bool((pdc as Object).call("is_destroyed"))
	return true


func _setup_visual_materials() -> void:
	if _reactor_glow_mesh != null:
		var base_mat: Material = _reactor_glow_mesh.get_active_material(0)
		if base_mat is StandardMaterial3D:
			_glow_material = (base_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		else:
			_glow_material = StandardMaterial3D.new()
		_reactor_glow_mesh.material_override = _glow_material


func _update_core_visuals() -> void:
	var ratio: float = get_hp_ratio()
	var team_color: Color = COLOR_FRIENDLY_GLOW if team_id == 0 else COLOR_ENEMY_GLOW
	var blended_color: Color = COLOR_DEAD_GLOW.lerp(team_color, ratio)
	if _glow_material != null:
		_glow_material.albedo_color = blended_color
		_glow_material.emission_enabled = true
		_glow_material.emission = blended_color
		_glow_material.emission_energy_multiplier = 0.05 if is_destroyed() else lerpf(0.2, 2.2, ratio)
	if _core_light != null:
		_core_light.light_color = blended_color
		_core_light.light_energy = 0.0 if is_destroyed() else lerpf(0.25, 3.0, ratio)
