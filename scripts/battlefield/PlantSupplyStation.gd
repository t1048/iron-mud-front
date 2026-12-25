class_name PlantSupplyStation
extends Area3D

signal occupant_changed(station: PlantSupplyStation, old_mech: Node, new_mech: Node)
signal station_owner_changed(station: PlantSupplyStation, new_owner: int)

const TYPE_AMMO_LOADOUT := "ammo_loadout"
const TYPE_REPAIR := "repair"

const COLOR_NEUTRAL := Color(0.55, 0.58, 0.60, 1.0)
const COLOR_AMMO_FREE := Color(0.20, 0.76, 0.96, 1.0)
const COLOR_REPAIR_FREE := Color(0.22, 0.85, 0.42, 1.0)
const COLOR_OCCUPIED := Color(0.96, 0.72, 0.14, 1.0)
const COLOR_ENEMY := Color(0.90, 0.24, 0.18, 1.0)

const AMMO_TICK_INTERVAL := 0.20
const GADGET_CHARGE_RATIO_THRESHOLD := 0.35
const PlantStationMechRigScript = preload("res://scripts/battlefield/PlantStationMechRig.gd")

@export_enum("ammo_loadout", "repair") var station_type: String = TYPE_AMMO_LOADOUT
@export var linked_plant_path: NodePath = NodePath()
@export var station_radius: float = 4.2
@export var supply_rate_per_sec: float = 0.35
@export var repair_rate_per_sec: float = 25.0

var _linked_plant: RelayPlant = null
var _cached_owner_team: int = -1
var _mechs_in_zone: Array[Node] = []
var _occupant: Node = null

var _ammo_tick_accum: float = 0.0
var _gadget_ratio_accum: float = 0.0

var _status_materials: Array[StandardMaterial3D] = []
var _accent_materials: Array[StandardMaterial3D] = []
var _ammo_bar_materials: Array[StandardMaterial3D] = []
var _mech_rig: PlantStationMechRig = null
var _pulse_time: float = 0.0
var _exiting_tree: bool = false

@onready var _collision_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
@onready var _status_ring: MeshInstance3D = get_node_or_null("StatusRing") as MeshInstance3D
@onready var _status_light: OmniLight3D = get_node_or_null("StatusLight") as OmniLight3D
@onready var _ammo_icon: Node3D = get_node_or_null("Visuals/AmmoIcon") as Node3D
@onready var _repair_icon: Node3D = get_node_or_null("Visuals/RepairIcon") as Node3D


func _enter_tree() -> void:
	_exiting_tree = false


func _exit_tree() -> void:
	_exiting_tree = true
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.stop_all_effects()
	_disconnect_linked_plant()
	_mechs_in_zone.clear()
	_occupant = null


func _ready() -> void:
	add_to_group("plant_supply_stations")
	_sync_station_radius()
	_resolve_linked_plant()
	_cached_owner_team = get_owner_team()
	_setup_visual_materials()
	_ensure_mech_rig()
	_sync_type_icon_visibility()
	_update_visuals()

	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)


func _process(delta: float) -> void:
	if _exiting_tree:
		return
	step_visuals(delta)


func _physics_process(delta: float) -> void:
	step_station(delta)


func get_mech_rig() -> PlantStationMechRig:
	return _mech_rig


func step_visuals(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	_pulse_time += dt
	_apply_dynamic_visual_pulse()
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.set_station_type(station_type)
		_mech_rig.update_rig(dt, get_owner_team(), _occupant, _get_status_color())


func set_linked_plant(plant: RelayPlant) -> void:
	_disconnect_linked_plant()
	_linked_plant = plant
	if _linked_plant != null and is_instance_valid(_linked_plant):
		if is_inside_tree() and _linked_plant.is_inside_tree():
			linked_plant_path = get_path_to(_linked_plant)
		_connect_linked_plant()
	_sync_owner_change()
	_refresh_occupant()
	_update_visuals()


func get_linked_plant() -> RelayPlant:
	if _linked_plant == null or not is_instance_valid(_linked_plant):
		_resolve_linked_plant()
	return _linked_plant


func get_owner_team() -> int:
	var plant: RelayPlant = get_linked_plant()
	if plant != null and is_instance_valid(plant):
		return plant.owner_team
	return -1


func get_station_type() -> String:
	return station_type


func get_occupant() -> Node:
	_sync_owner_change()
	_refresh_occupant()
	return _occupant


func is_mech_inside(mech: Node) -> bool:
	_prune_invalid_mechs()
	return mech != null and is_instance_valid(mech) and _mechs_in_zone.has(mech)


func is_occupied_by(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	return get_occupant() == mech


func is_occupied_by_other(mech: Node) -> bool:
	var occ: Node = get_occupant()
	return occ != null and occ != mech


func is_available_for(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if not _is_mech_alive(mech):
		return false
	var owner: int = get_owner_team()
	if owner < 0:
		return false
	if _get_mech_team(mech) != owner:
		return false
	var occ: Node = get_occupant()
	return occ == null or occ == mech


func can_mech_open_loadout(mech: Node) -> bool:
	return station_type == TYPE_AMMO_LOADOUT and is_occupied_by(mech)


func get_station_world_position() -> Vector3:
	return global_position if is_inside_tree() else position


func register_mech(mech: Node) -> bool:
	if not _is_mech_node(mech):
		return false
	_prune_invalid_mechs()
	if _mechs_in_zone.has(mech):
		_sync_owner_change()
		_refresh_occupant()
		return false
	_mechs_in_zone.append(mech)
	_sync_owner_change()
	_refresh_occupant()
	return true


func unregister_mech(mech: Node) -> void:
	var idx: int = _mechs_in_zone.find(mech)
	if idx >= 0:
		_mechs_in_zone.remove_at(idx)
	_sync_owner_change()
	_refresh_occupant()


func step_station(delta: float) -> void:
	_sync_owner_change()
	_refresh_occupant()

	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return
	if _occupant == null or not is_instance_valid(_occupant):
		return

	if station_type == TYPE_REPAIR:
		_service_repair(_occupant, dt)
	else:
		_service_ammo_loadout(_occupant, dt)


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


func _resolve_linked_plant() -> void:
	if _linked_plant != null and is_instance_valid(_linked_plant):
		_connect_linked_plant()
		return
	if linked_plant_path.is_empty():
		return
	var node: Node = get_node_or_null(linked_plant_path)
	if node is RelayPlant:
		_linked_plant = node as RelayPlant
		_connect_linked_plant()


func _connect_linked_plant() -> void:
	if _linked_plant == null or not is_instance_valid(_linked_plant):
		return
	if _linked_plant.has_signal("owner_changed") and not _linked_plant.owner_changed.is_connected(_on_plant_owner_changed):
		_linked_plant.owner_changed.connect(_on_plant_owner_changed)
	if _linked_plant.has_signal("capture_changed") and not _linked_plant.capture_changed.is_connected(_on_plant_capture_changed):
		_linked_plant.capture_changed.connect(_on_plant_capture_changed)


func _disconnect_linked_plant() -> void:
	if _linked_plant == null or not is_instance_valid(_linked_plant):
		return
	if _linked_plant.has_signal("owner_changed") and _linked_plant.owner_changed.is_connected(_on_plant_owner_changed):
		_linked_plant.owner_changed.disconnect(_on_plant_owner_changed)
	if _linked_plant.has_signal("capture_changed") and _linked_plant.capture_changed.is_connected(_on_plant_capture_changed):
		_linked_plant.capture_changed.disconnect(_on_plant_capture_changed)


func _on_plant_owner_changed(_plant_id: String, _new_owner: int) -> void:
	if _is_tearing_down():
		return
	_sync_owner_change()
	_refresh_occupant()


func _on_plant_capture_changed(_plant_id: String, _owner_team: int, _progress: float, _contested: bool) -> void:
	if _is_tearing_down():
		return
	_sync_owner_change()
	_refresh_occupant()


func _sync_owner_change() -> void:
	var current_owner: int = get_owner_team()
	if current_owner != _cached_owner_team:
		_cached_owner_team = current_owner
		station_owner_changed.emit(self, current_owner)
		_update_visuals()


func _refresh_occupant() -> void:
	_prune_invalid_mechs()
	var owner: int = get_owner_team()
	var old_occupant: Node = _occupant
	var next_occupant: Node = null

	if owner >= 0:
		if _occupant != null and is_instance_valid(_occupant) and _mechs_in_zone.has(_occupant):
			if _is_mech_alive(_occupant) and _get_mech_team(_occupant) == owner:
				next_occupant = _occupant

		if next_occupant == null:
			for mech in _mechs_in_zone:
				if mech == null or not is_instance_valid(mech):
					continue
				if not _is_mech_alive(mech):
					continue
				if _get_mech_team(mech) == owner:
					next_occupant = mech
					break

	if next_occupant != old_occupant:
		_occupant = next_occupant
		_ammo_tick_accum = 0.0
		_gadget_ratio_accum = 0.0
		_update_visuals()
		occupant_changed.emit(self, old_occupant, _occupant)


func _service_repair(mech: Node, dt: float) -> void:
	var amount: float = repair_rate_per_sec * dt
	if amount <= 0.0:
		return
	var receiver: Object = null
	if mech.has_method("repair_all"):
		receiver = mech
	else:
		var pdc: Node = mech.get_node_or_null("PartDamageComponent")
		if pdc != null and pdc.has_method("repair_all"):
			receiver = pdc
	if receiver != null:
		receiver.call("repair_all", amount)


func _service_ammo_loadout(mech: Node, dt: float) -> void:
	if supply_rate_per_sec <= 0.0:
		return

	if mech is MechBase:
		var m: MechBase = mech as MechBase
		_ammo_tick_accum += dt
		if _ammo_tick_accum >= AMMO_TICK_INTERVAL:
			var primary_ratio: float = clampf(supply_rate_per_sec * _ammo_tick_accum, 0.0, 1.0)
			_ammo_tick_accum = 0.0
			_apply_primary_ammo_step(m, primary_ratio)

		if _mech_needs_gadget_resupply(m):
			_gadget_ratio_accum += supply_rate_per_sec * dt
			while _gadget_ratio_accum >= GADGET_CHARGE_RATIO_THRESHOLD:
				_gadget_ratio_accum -= GADGET_CHARGE_RATIO_THRESHOLD
				if not _apply_gadget_resupply_step(m):
					_gadget_ratio_accum = 0.0
					break
		else:
			_gadget_ratio_accum = 0.0
		return

	# Generic / test double mech fallback
	_ammo_tick_accum += dt
	if _ammo_tick_accum >= AMMO_TICK_INTERVAL:
		var ratio: float = clampf(supply_rate_per_sec * _ammo_tick_accum, 0.0, 1.0)
		_ammo_tick_accum = 0.0
		_apply_generic_resupply(mech, ratio)


func _apply_primary_ammo_step(mech: MechBase, ratio: float) -> void:
	if ratio <= 0.0:
		return
	var wc: WeaponController = mech.weapon_controller
	if wc == null or not is_instance_valid(wc):
		return
	if wc.weapon_id == "pile_bunker":
		return
	var cap: int = maxi(wc.max_reserve_ammo, wc.mag_size * 4)
	if wc.reserve_ammo < cap:
		wc.resupply_ammo(ratio)
	elif wc.ammo_in_mag < wc.mag_size:
		var add_mag: int = maxi(1, int(ceil(float(wc.mag_size) * ratio)))
		wc.ammo_in_mag = mini(wc.mag_size, wc.ammo_in_mag + add_mag)


func _mech_needs_gadget_resupply(mech: MechBase) -> bool:
	var gl: Node = mech.gadget_loadout
	if gl != null and is_instance_valid(gl):
		if "javelin_launcher" in gl:
			var jav: Variant = gl.get("javelin_launcher")
			if is_instance_valid(jav) and jav is Object and "current_ammo" in jav and "max_ammo" in jav:
				if int(jav.get("current_ammo")) < int(jav.get("max_ammo")):
					return true
		if "has_self_repair" in gl and bool(gl.get("has_self_repair")):
			if int(gl.get("self_repair_charges")) < GadgetLoadoutComponent.SELF_REPAIR_MAX_CHARGES:
				return true
		if "flare_dispenser" in gl:
			var fl: Variant = gl.get("flare_dispenser")
			if is_instance_valid(fl) and fl is Object and "current_charges" in fl and "max_charges" in fl:
				if int(fl.get("current_charges")) < int(fl.get("max_charges")):
					return true
		if "smoke_dispenser" in gl:
			var sm: Variant = gl.get("smoke_dispenser")
			if is_instance_valid(sm) and sm is Object and "current_charges" in sm and "max_charges" in sm:
				if int(sm.get("current_charges")) < int(sm.get("max_charges")):
					return true
		if "has_recon_sensor" in gl and bool(gl.get("has_recon_sensor")):
			if int(gl.get("recon_sensor_charges")) < GadgetLoadoutComponent.RECON_SENSOR_MAX_CHARGES:
				return true
		if "has_ammo_pack" in gl and bool(gl.get("has_ammo_pack")):
			if mech.ammo_pack_charges < mech.max_ammo_pack_charges:
				return true
	elif mech.has_ammo_pack_dispenser and mech.ammo_pack_charges < mech.max_ammo_pack_charges:
		return true
	return false


func _apply_gadget_resupply_step(mech: MechBase) -> bool:
	var gl: Node = mech.gadget_loadout
	if gl != null and is_instance_valid(gl) and gl.has_method("resupply"):
		return bool(gl.call("resupply", 0.5))
	if mech.has_ammo_pack_dispenser and mech.ammo_pack_charges < mech.max_ammo_pack_charges:
		mech.ammo_pack_charges = mini(mech.max_ammo_pack_charges, mech.ammo_pack_charges + 1)
		return true
	return false


func _apply_generic_resupply(mech: Node, ratio: float) -> void:
	if mech.has_method("resupply_ammo"):
		if _method_accepts_arg_count(mech, "resupply_ammo", 2):
			mech.call("resupply_ammo", ratio, true)
		else:
			mech.call("resupply_ammo", ratio)
		return
	var wc: Object = _find_weapon_controller(mech)
	if wc != null:
		if wc.has_method("resupply_ammo"):
			wc.call("resupply_ammo", ratio)
		elif wc.has_method("resupply"):
			wc.call("resupply", ratio)


func _method_accepts_arg_count(obj: Object, method_name: String, arg_count: int) -> bool:
	for m in obj.get_method_list():
		if str(m.get("name", "")) == method_name:
			var args: Array = m.get("args", []) as Array
			return args.size() >= arg_count
	return false


func _find_weapon_controller(mech: Node) -> Object:
	if "weapon_controller" in mech:
		var prop_wc: Variant = mech.get("weapon_controller")
		if is_instance_valid(prop_wc) and prop_wc is Object:
			return prop_wc as Object
	return mech.get_node_or_null("WeaponController")


func _is_mech_node(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var t_id: int = _get_mech_team(node)
	if t_id != 0 and t_id != 1:
		return false
	if node.is_in_group("mechs"):
		return true
	if node.has_method("resupply_ammo") or node.has_method("repair_all") or node.has_method("get_part_damage_component"):
		return true
	return node.get_node_or_null("PartDamageComponent") != null


func _get_mech_team(mech: Node) -> int:
	if "team_id" in mech:
		return int(mech.get("team_id"))
	return -1


func _is_mech_alive(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if mech.has_method("is_destroyed"):
		return not bool(mech.call("is_destroyed"))
	if "is_destroyed" in mech:
		return not bool(mech.get("is_destroyed"))
	if mech.has_method("get_part_damage_component"):
		var pdc: Variant = mech.call("get_part_damage_component")
		if is_instance_valid(pdc) and pdc is Object and (pdc as Object).has_method("is_destroyed"):
			return not bool((pdc as Object).call("is_destroyed"))
	var child_pdc: Node = mech.get_node_or_null("PartDamageComponent")
	if child_pdc != null and child_pdc.has_method("is_destroyed"):
		return not bool(child_pdc.call("is_destroyed"))
	return true


func _prune_invalid_mechs() -> void:
	for i in range(_mechs_in_zone.size() - 1, -1, -1):
		if _mechs_in_zone[i] == null or not is_instance_valid(_mechs_in_zone[i]):
			_mechs_in_zone.remove_at(i)


func _sync_station_radius() -> void:
	if _collision_shape != null and _collision_shape.shape is CylinderShape3D:
		var cyl: CylinderShape3D = _collision_shape.shape as CylinderShape3D
		cyl.radius = station_radius


func _setup_visual_materials() -> void:
	_status_materials.clear()
	_accent_materials.clear()
	_ammo_bar_materials.clear()

	var status_nodes: Array[Node] = []
	if _status_ring != null:
		status_nodes.append(_status_ring)
	for path in [
		"Visuals/StatusLampL",
		"Visuals/StatusLampR",
		"Visuals/ArchStatusBar",
	]:
		var n: Node = get_node_or_null(path)
		if n != null:
			status_nodes.append(n)

	for node in status_nodes:
		if node is MeshInstance3D:
			var mi: MeshInstance3D = node as MeshInstance3D
			var mat := StandardMaterial3D.new()
			mat.roughness = 0.35
			mat.emission_enabled = true
			mi.material_override = mat
			_status_materials.append(mat)

	var ammo_bar_map: Dictionary = {}
	for icon_root in [_ammo_icon, _repair_icon]:
		if icon_root == null:
			continue
		for child in icon_root.get_children():
			if child is MeshInstance3D:
				var mi: MeshInstance3D = child as MeshInstance3D
				var mat := StandardMaterial3D.new()
				mat.roughness = 0.4
				mat.metallic = 0.25
				mat.emission_enabled = true
				mi.material_override = mat
				_accent_materials.append(mat)
				if icon_root == _ammo_icon and (mi.name == "ShellBarL" or mi.name == "ShellBarC" or mi.name == "ShellBarR"):
					ammo_bar_map[String(mi.name)] = mat

	for bar_name in ["ShellBarL", "ShellBarC", "ShellBarR"]:
		if ammo_bar_map.has(bar_name):
			var bar_mat: StandardMaterial3D = ammo_bar_map[bar_name] as StandardMaterial3D
			if bar_mat != null:
				_ammo_bar_materials.append(bar_mat)


func _ensure_mech_rig() -> void:
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.set_station_type(station_type)
		return
	var existing: Node = get_node_or_null("MechRig")
	if existing is PlantStationMechRig:
		_mech_rig = existing as PlantStationMechRig
		_mech_rig.setup(station_type)
		return
	var rig: PlantStationMechRig = PlantStationMechRigScript.new() as PlantStationMechRig
	rig.name = "MechRig"
	add_child(rig)
	rig.setup(station_type)
	_mech_rig = rig


func _sync_type_icon_visibility() -> void:
	if _ammo_icon != null:
		_ammo_icon.visible = (station_type == TYPE_AMMO_LOADOUT)
	if _repair_icon != null:
		_repair_icon.visible = (station_type == TYPE_REPAIR)


func _get_status_color() -> Color:
	var owner: int = get_owner_team()
	if owner < 0:
		return COLOR_NEUTRAL
	if owner != 0:
		return COLOR_ENEMY
	if _occupant != null and is_instance_valid(_occupant):
		return COLOR_OCCUPIED
	return COLOR_REPAIR_FREE if station_type == TYPE_REPAIR else COLOR_AMMO_FREE


func _get_type_accent_color() -> Color:
	return COLOR_REPAIR_FREE if station_type == TYPE_REPAIR else COLOR_AMMO_FREE


func _apply_dynamic_visual_pulse() -> void:
	var color: Color = _get_status_color()
	var owner: int = get_owner_team()
	var is_occ: bool = owner >= 0 and _occupant != null and is_instance_valid(_occupant)

	var idle_pulse: float = 0.5 + 0.5 * sin(_pulse_time * 2.2)
	var active_pulse: float = 0.5 + 0.5 * sin(_pulse_time * 6.5)

	var status_energy: float = 0.85
	var light_energy: float = 0.90
	if owner >= 0:
		if is_occ:
			status_energy = lerpf(1.55, 2.55, active_pulse)
			light_energy = lerpf(1.75, 2.65, active_pulse)
		else:
			status_energy = lerpf(0.95, 1.35, idle_pulse)
			light_energy = lerpf(1.10, 1.45, idle_pulse)

	for mat in _status_materials:
		mat.albedo_color = color
		mat.emission = color
		mat.emission_energy_multiplier = status_energy

	var accent: Color = _get_type_accent_color()
	var accent_col: Color = accent if owner >= 0 else COLOR_NEUTRAL
	var accent_energy: float = 0.35
	if owner >= 0:
		accent_energy = lerpf(1.25, 2.05, active_pulse) if is_occ else lerpf(0.80, 1.15, idle_pulse)

	for mat in _accent_materials:
		mat.albedo_color = accent_col
		mat.emission = accent_col
		mat.emission_energy_multiplier = accent_energy

	if station_type == TYPE_AMMO_LOADOUT and is_occ and _ammo_bar_materials.size() == 3:
		var chase_step: int = int(floor(_pulse_time * 4.5)) % 4
		var highlight_col: Color = accent.lerp(COLOR_OCCUPIED, 0.55)
		for idx in range(3):
			var bar_mat: StandardMaterial3D = _ammo_bar_materials[idx]
			var lit: bool = (chase_step == idx) or (chase_step == 3)
			bar_mat.albedo_color = highlight_col if lit else accent
			bar_mat.emission = highlight_col if lit else accent
			bar_mat.emission_energy_multiplier = 3.2 if lit else 0.55

	if _status_light != null:
		_status_light.light_color = color
		_status_light.light_energy = light_energy


func _update_visuals() -> void:
	_sync_type_icon_visibility()
	_apply_dynamic_visual_pulse()
	if _mech_rig != null and is_instance_valid(_mech_rig):
		_mech_rig.set_station_type(station_type)
		_mech_rig.update_rig(0.0, get_owner_team(), _occupant, _get_status_color())
