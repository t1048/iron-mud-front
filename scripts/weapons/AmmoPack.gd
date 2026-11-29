class_name AmmoPack
extends Area3D

signal consumed(mech: Node, ratio: float, remaining_uses: int)
signal depleted(pack: AmmoPack)

@export var max_uses: int = 3
@export var resupply_ratio: float = 0.5
@export var lifetime: float = 45.0
@export var team_id: int = -1

var remaining_uses: int = 3
var elapsed_lifetime: float = 0.0
var is_depleted: bool = false


func _ready() -> void:
	remaining_uses = clampi(remaining_uses, 0, maxi(1, max_uses))
	add_to_group("ammo_packs")
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	step_lifetime(delta)


func step_lifetime(delta: float) -> void:
	if is_depleted or lifetime <= 0.0:
		return
	elapsed_lifetime += maxf(0.0, delta)
	if elapsed_lifetime >= lifetime:
		_mark_depleted()


func consume_by(mech: Node) -> bool:
	if is_depleted or remaining_uses <= 0:
		return false
	if mech == null or not is_instance_valid(mech):
		return false
	if not _is_team_allowed(mech):
		return false

	var restored: bool = _apply_resupply(mech, resupply_ratio)
	if not restored:
		return false

	remaining_uses = maxi(0, remaining_uses - 1)
	consumed.emit(mech, resupply_ratio, remaining_uses)
	if remaining_uses <= 0:
		_mark_depleted()
	return true


func get_status() -> Dictionary:
	return {
		"remaining_uses": remaining_uses,
		"max_uses": max_uses,
		"resupply_ratio": resupply_ratio,
		"is_depleted": is_depleted,
	}


func _on_body_entered(body: Node3D) -> void:
	consume_by(body)


func _is_team_allowed(mech: Node) -> bool:
	if team_id < 0:
		return true
	if "team_id" in mech:
		return int(mech.get("team_id")) == team_id
	return true


func _apply_resupply(mech: Node, ratio: float) -> bool:
	if mech.has_method("resupply_ammo"):
		var raw: Variant = mech.call("resupply_ammo", ratio)
		return _interpret_resupply_result(raw)

	var wc: Object = _find_weapon_controller(mech)
	if wc != null:
		if wc.has_method("resupply"):
			var raw_wc: Variant = wc.call("resupply", ratio)
			return _interpret_resupply_result(raw_wc)
		if "reserve_ammo" in wc and "mag_size" in wc:
			var mag: int = maxi(1, int(wc.get("mag_size")))
			var add_rounds: int = maxi(1, int(round(float(mag) * 4.0 * ratio)))
			wc.set("reserve_ammo", int(wc.get("reserve_ammo")) + add_rounds)
			return true

	return false


func _find_weapon_controller(mech: Node) -> Object:
	if "weapon_controller" in mech:
		var prop_wc: Variant = mech.get("weapon_controller")
		if is_instance_valid(prop_wc) and prop_wc is Object:
			return prop_wc as Object
	var child_wc: Node = mech.get_node_or_null("WeaponController")
	if child_wc != null:
		return child_wc
	return null


func _interpret_resupply_result(raw: Variant) -> bool:
	if raw is bool:
		return raw
	if raw is int or raw is float:
		return float(raw) > 0.0
	return true


func _mark_depleted() -> void:
	if is_depleted:
		return
	is_depleted = true
	if is_in_group("ammo_packs"):
		remove_from_group("ammo_packs")
	depleted.emit(self)
	queue_free()
