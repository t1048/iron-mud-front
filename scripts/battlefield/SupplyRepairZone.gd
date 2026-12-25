class_name SupplyRepairZone
extends Area3D

const SupplyZoneMechRigScript = preload("res://scripts/battlefield/SupplyZoneMechRig.gd")

signal mech_entered_zone(mech: Node)
signal mech_exited_zone(mech: Node)
signal mech_serviced(mech: Node, healed_amount: float, ammo_restored: float)

@export var team_id: int = 0
@export var repair_rate_per_sec: float = 25.0
@export var ammo_refill_rate_per_sec: float = 0.35
@export var service_interval: float = 0.25
@export var zone_radius: float = 8.0

var _mechs_in_zone: Array[Node] = []
var _service_accum: float = 0.0
var _exiting_tree: bool = false
var _mech_rig: SupplyZoneMechRigScript = null

@onready var _collision_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D


func _enter_tree() -> void:
	_exiting_tree = false


func _exit_tree() -> void:
	_exiting_tree = true
	_mechs_in_zone.clear()
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.set_active_mechs(_mechs_in_zone)
		_mech_rig.stop_all_effects()


func _ready() -> void:
	add_to_group("supply_repair_zones")
	_sync_zone_radius()
	_ensure_mech_rig()
	_sync_mech_rig_targets()
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)


func _process(delta: float) -> void:
	if _exiting_tree:
		return
	_prune_invalid_mechs()
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.set_active_mechs(_mechs_in_zone)
		_mech_rig.step_animation(minf(maxf(0.0, delta), 0.1))


func _physics_process(delta: float) -> void:
	step_service(delta)


func get_mech_rig() -> SupplyZoneMechRigScript:
	return _mech_rig


func register_mech(mech: Node) -> bool:
	if not _is_mech_eligible(mech):
		return false
	if _mechs_in_zone.has(mech):
		return false
	_mechs_in_zone.append(mech)
	_sync_mech_rig_targets()
	mech_entered_zone.emit(mech)
	return true


func unregister_mech(mech: Node) -> void:
	var idx: int = _mechs_in_zone.find(mech)
	if idx >= 0:
		_mechs_in_zone.remove_at(idx)
		_sync_mech_rig_targets()
		mech_exited_zone.emit(mech)


func get_mechs_in_zone() -> Array[Node]:
	_prune_invalid_mechs()
	return _mechs_in_zone.duplicate()


func is_mech_in_zone(mech: Node) -> bool:
	_prune_invalid_mechs()
	return _mechs_in_zone.has(mech)


func step_service(delta: float) -> void:
	_prune_invalid_mechs()
	var dt: float = maxf(0.0, delta)
	if _mechs_in_zone.is_empty() or dt <= 0.0:
		return

	if service_interval > 0.0:
		_service_accum += dt
		if _service_accum < service_interval:
			return
		var step_dt: float = _service_accum
		_service_accum = 0.0
		_service_all_mechs(step_dt)
	else:
		_service_all_mechs(dt)


func _is_tearing_down() -> bool:
	if _exiting_tree or is_queued_for_deletion() or not is_inside_tree():
		return true
	var tree: SceneTree = get_tree()
	if tree == null:
		return true
	var root_scene: Node = tree.current_scene
	if root_scene != null and root_scene.is_queued_for_deletion():
		return true
	return false


func _on_body_entered(body: Node3D) -> void:
	if _is_tearing_down():
		return
	register_mech(body)


func _on_body_exited(body: Node3D) -> void:
	if _is_tearing_down():
		return
	unregister_mech(body)


func _service_all_mechs(dt: float) -> void:
	for mech in _mechs_in_zone.duplicate():
		if mech == null or not is_instance_valid(mech):
			continue
		var healed: float = _apply_repair(mech, repair_rate_per_sec * dt)
		var ammo_restored: float = _apply_resupply(mech, ammo_refill_rate_per_sec * dt)
		if healed > 0.0 or ammo_restored > 0.0:
			mech_serviced.emit(mech, healed, ammo_restored)


func _apply_repair(mech: Node, amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	var receiver: Object = null
	if mech.has_method("repair_all"):
		receiver = mech
	else:
		var pdc: Node = mech.get_node_or_null("PartDamageComponent")
		if pdc != null and pdc.has_method("repair_all"):
			receiver = pdc
	if receiver == null:
		return 0.0
	var raw: Variant = receiver.call("repair_all", amount)
	if raw is float or raw is int:
		return maxf(0.0, float(raw))
	return amount


func _apply_resupply(mech: Node, ratio: float) -> float:
	if ratio <= 0.0:
		return 0.0
	if mech is MechBase:
		var ok: bool = (mech as MechBase).resupply_ammo(ratio, true)
		return ratio if ok else 0.0
	if mech.has_method("resupply_ammo"):
		var raw: Variant = mech.call("resupply_ammo", ratio, true) if _method_accepts_arg_count(mech, "resupply_ammo", 2) else mech.call("resupply_ammo", ratio)
		return _interpret_ammo_amount(raw, ratio)

	var wc: Object = _find_weapon_controller(mech)
	if wc != null:
		if wc.has_method("resupply"):
			var raw_wc: Variant = wc.call("resupply", ratio)
			return _interpret_ammo_amount(raw_wc, ratio)
		if "reserve_ammo" in wc and "mag_size" in wc:
			var mag: int = maxi(1, int(wc.get("mag_size")))
			var add_rounds: int = maxi(1, int(round(float(mag) * 4.0 * ratio)))
			wc.set("reserve_ammo", int(wc.get("reserve_ammo")) + add_rounds)
			return float(add_rounds)
	return 0.0


func _method_accepts_arg_count(obj: Object, method_name: String, arg_count: int) -> bool:
	for m in obj.get_method_list():
		if str(m.get("name", "")) == method_name:
			var args: Array = m.get("args", []) as Array
			return args.size() >= arg_count
	return false


func _interpret_ammo_amount(raw: Variant, fallback_ratio: float) -> float:
	if raw is bool:
		return fallback_ratio if raw else 0.0
	if raw is int or raw is float:
		return maxf(0.0, float(raw))
	return fallback_ratio


func _find_weapon_controller(mech: Node) -> Object:
	if "weapon_controller" in mech:
		var prop_wc: Variant = mech.get("weapon_controller")
		if is_instance_valid(prop_wc) and prop_wc is Object:
			return prop_wc as Object
	var child_wc: Node = mech.get_node_or_null("WeaponController")
	if child_wc != null:
		return child_wc
	return null


func _is_mech_eligible(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if team_id >= 0 and "team_id" in mech:
		if int(mech.get("team_id")) != team_id:
			return false
	if mech.has_method("repair_all") or mech.has_method("resupply_ammo"):
		return true
	if mech.get_node_or_null("PartDamageComponent") != null:
		return true
	if _find_weapon_controller(mech) != null:
		return true
	return mech.is_in_group("mechs")


func _prune_invalid_mechs() -> void:
	var pruned: bool = false
	for i in range(_mechs_in_zone.size() - 1, -1, -1):
		if _mechs_in_zone[i] == null or not is_instance_valid(_mechs_in_zone[i]):
			_mechs_in_zone.remove_at(i)
			pruned = true
	if pruned:
		_sync_mech_rig_targets()


func _sync_zone_radius() -> void:
	if _collision_shape != null and _collision_shape.shape is CylinderShape3D:
		var cyl: CylinderShape3D = _collision_shape.shape as CylinderShape3D
		cyl.radius = zone_radius


func _ensure_mech_rig() -> void:
	if _mech_rig != null and is_instance_valid(_mech_rig):
		return
	var existing: Node = get_node_or_null("MechRig")
	if existing is SupplyZoneMechRigScript:
		_mech_rig = existing as SupplyZoneMechRigScript
	else:
		_mech_rig = SupplyZoneMechRigScript.new()
		_mech_rig.name = "MechRig"
		_mech_rig.auto_process = false
		add_child(_mech_rig)
	_mech_rig.auto_process = false
	_mech_rig.set_process(false)
	_mech_rig.ensure_built()


func _sync_mech_rig_targets() -> void:
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.set_active_mechs(_mechs_in_zone)
