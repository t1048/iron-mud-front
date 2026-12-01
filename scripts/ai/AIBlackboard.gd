class_name AIBlackboard
extends RefCounted

## Tactical snapshot consumed by MechAIController each decision/physics step.

var team_id: int = 0
## RelayPlant nodes or state Dictionaries ({id, owner_team, progress, contested, position}).
var plants: Array = []
var friendly_core: Node = null
var enemy_core: Node = null
var friendly_mechs: Array = []
var enemy_mechs: Array = []
var friendly_supply_pos: Vector3 = Vector3.ZERO
var has_friendly_supply_pos: bool = false
## Active SmokeCloud nodes (or duck-typed objects with is_point_obscured / is_segment_obscured).
var smoke_clouds: Array = []
## Active ReconSensorBeacon nodes (in group "recon_sensors") with team_id, is_expired, is_alive(), is_point_detected().
var recon_sensors: Array = []
## Active radio order dictionary:
## { command_id: "ATTACK"|"REGROUP"|"REPAIR"|"DEFEND", target_position: Vector3,
##   issuer_position: Vector3, expires_at: float, team_id: int (optional), issuer_node: Node (optional) }
var active_radio_order: Dictionary = {}
## Optional tactical navigation graph supporting compute_path(from_pos: Vector3, to_pos: Vector3) -> PackedVector3Array.
var nav_graph: Node = null
## Optional match clock in seconds used to check radio order expiration.
var current_time: float = 0.0
## Defense turrets on the battlefield (DefenseTurret nodes in group "defense_turret").
var defense_turrets: Array = []
## Dynamic scramble defense state when friendly core is attacked or base is intruded.
var scramble_defense_active: bool = false
var scramble_target_node: Node3D = null
var scramble_target_pos: Vector3 = Vector3.ZERO
var scramble_assigned_mechs: Array = []
var _world_synced: bool = false


func set_friendly_supply_pos(pos: Vector3) -> void:
	friendly_supply_pos = pos
	has_friendly_supply_pos = true


func set_scramble_defense(
	active: bool,
	target_node: Node3D = null,
	target_pos: Vector3 = Vector3.ZERO,
	max_responders: int = 3
) -> void:
	scramble_defense_active = active
	scramble_target_node = target_node if is_instance_valid(target_node) else null
	if target_pos != Vector3.ZERO:
		scramble_target_pos = target_pos
	elif scramble_target_node != null:
		scramble_target_pos = _extract_pos(scramble_target_node)
	elif is_instance_valid(friendly_core) and friendly_core is Node3D:
		scramble_target_pos = _extract_pos(friendly_core as Node3D)
	else:
		scramble_target_pos = Vector3.ZERO

	scramble_assigned_mechs.clear()
	if not active:
		return
	scramble_assigned_mechs = compute_scramble_responders(maxi(max_responders, 2))


func compute_scramble_responders(max_responders: int = 3) -> Array:
	var anchor: Vector3 = Vector3.ZERO
	if is_instance_valid(friendly_core) and friendly_core is Node3D:
		anchor = _extract_pos(friendly_core as Node3D)
	elif scramble_target_pos != Vector3.ZERO:
		anchor = scramble_target_pos

	var candidates: Array[Dictionary] = []
	for item: Variant in friendly_mechs:
		if not is_instance_valid(item) or not (item is Node3D):
			continue
		var mech_node: Node3D = item as Node3D
		if not _is_unit_alive(mech_node):
			continue
		# Skip human player mech when counting AI scramble responders if identifiable,
		# while still allowing plain AI test mechs without controller children.
		var is_ai: bool = _is_ai_controlled_mech(mech_node)
		var dist_sq: float = _extract_pos(mech_node).distance_squared_to(anchor)
		candidates.append({
			"mech": mech_node,
			"dist_sq": dist_sq,
			"is_ai": is_ai,
		})

	# Prefer AI-controlled mechs first, then sort by nearest distance to friendly core.
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a["is_ai"]) != bool(b["is_ai"]):
			return bool(a["is_ai"])
		return float(a["dist_sq"]) < float(b["dist_sq"])
	)

	var assigned: Array = []
	var limit: int = mini(maxi(max_responders, 2), candidates.size())
	for i in range(limit):
		assigned.append(candidates[i]["mech"])
	return assigned


func is_mech_assigned_to_scramble(mech: Node) -> bool:
	if not scramble_defense_active or mech == null or not is_instance_valid(mech):
		return false
	if scramble_assigned_mechs.is_empty():
		scramble_assigned_mechs = compute_scramble_responders(3)
	return scramble_assigned_mechs.has(mech)


func get_scramble_responder_index(mech: Node) -> int:
	if not scramble_defense_active or mech == null:
		return -1
	if scramble_assigned_mechs.is_empty():
		scramble_assigned_mechs = compute_scramble_responders(3)
	return scramble_assigned_mechs.find(mech)


func sync_from_world_state(tree: SceneTree = null) -> void:
	if _world_synced:
		return
	_world_synced = true

	# 1. Auto-discover defense turrets and recon sensors from SceneTree if not explicitly populated.
	if defense_turrets.is_empty() and tree != null:
		defense_turrets = tree.get_nodes_in_group("defense_turret")
	if recon_sensors.is_empty() and tree != null:
		recon_sensors = tree.get_nodes_in_group("recon_sensors")

	# 2. Auto-detect core attack / base intrusion from friendly_core or MatchManager.
	if not scramble_defense_active:
		var under_attack: bool = false
		var attacker_node: Node3D = null
		var core_pos: Vector3 = Vector3.ZERO

		if is_instance_valid(friendly_core) and friendly_core is Node3D:
			core_pos = _extract_pos(friendly_core as Node3D)
			if friendly_core.has_method("is_under_attack") and bool(friendly_core.call("is_under_attack")):
				under_attack = true
			if friendly_core.has_method("get_last_attacker"):
				var raw_att: Variant = friendly_core.call("get_last_attacker")
				if is_instance_valid(raw_att) and raw_att is Node3D:
					attacker_node = raw_att as Node3D

		if not under_attack and tree != null:
			var managers: Array = tree.get_nodes_in_group("match_managers")
			for mgr: Variant in managers:
				if not is_instance_valid(mgr) or not (mgr is Object):
					continue
				var obj: Object = mgr as Object
				if obj.has_method("get_core_alert_state"):
					var state_val: Variant = obj.call("get_core_alert_state", team_id)
					if state_val is Dictionary and bool((state_val as Dictionary).get("active", false)):
						under_attack = true
						var st: Dictionary = state_val as Dictionary
						var att_v: Variant = st.get("attacker", null)
						if is_instance_valid(att_v) and att_v is Node3D:
							attacker_node = att_v as Node3D
						var pos_v: Variant = st.get("core_position", Vector3.ZERO)
						if pos_v is Vector3 and (pos_v as Vector3) != Vector3.ZERO:
							core_pos = pos_v as Vector3
						break

		if under_attack:
			set_scramble_defense(true, attacker_node, core_pos, 3)


func get_ordered_frontline_plants() -> Array:
	if plants.size() <= 1:
		return plants.duplicate()
	var origin: Vector3 = Vector3.ZERO
	if is_instance_valid(friendly_core) and friendly_core is Node3D:
		origin = _extract_pos(friendly_core as Node3D)
	else:
		# Default team 0 starts south (+Z), team 1 starts north (-Z)
		origin = Vector3(-42.4463, 0.0, 158.4118 if team_id == 0 else -158.4118)

	var ordered: Array = plants.duplicate()
	ordered.sort_custom(func(a: Variant, b: Variant) -> bool:
		return get_plant_position(a).distance_squared_to(origin) < get_plant_position(b).distance_squared_to(origin)
	)
	return ordered


func get_frontline_push_plant() -> Variant:
	var ordered: Array = get_ordered_frontline_plants()
	if ordered.is_empty():
		return null
	# Prioritize any friendly-owned plant that is currently contested first (protect frontline),
	# otherwise push the nearest uncaptured plant along the frontline progression (A -> B -> C).
	for plant: Variant in ordered:
		if get_plant_owner_team(plant) == team_id and is_plant_contested(plant):
			return plant
	for plant: Variant in ordered:
		if get_plant_owner_team(plant) != team_id:
			return plant
	return null


func get_frontline_anchor_pos(back_offset: float = 18.0) -> Vector3:
	var push_plant: Variant = get_frontline_push_plant()
	if push_plant == null:
		return Vector3.INF
	var p_pos: Vector3 = get_plant_position(push_plant)
	var base_pos: Vector3 = Vector3(-42.4463, 0.0, 158.4118 if team_id == 0 else -158.4118)
	if is_instance_valid(friendly_core) and friendly_core is Node3D:
		base_pos = _extract_pos(friendly_core as Node3D)
	var to_base: Vector3 = base_pos - p_pos
	to_base.y = 0.0
	if to_base.length_squared() < 1.0:
		return p_pos
	return p_pos + to_base.normalized() * minf(back_offset, to_base.length() * 0.45)


func is_radio_order_active(now: float = -1.0) -> bool:
	if active_radio_order.is_empty():
		return false
	var cmd: String = str(active_radio_order.get("command_id", "")).strip_edges().to_upper()
	if cmd.is_empty():
		return false
	if active_radio_order.has("team_id") and int(active_radio_order.get("team_id", team_id)) != team_id:
		return false
	var check_time: float = now if now >= 0.0 else current_time
	var expires_at: float = float(active_radio_order.get("expires_at", 0.0))
	if expires_at > 0.0 and check_time > 0.0 and check_time > expires_at:
		return false
	return true


func get_friendly_plant_count() -> int:
	var count: int = 0
	for plant: Variant in plants:
		if get_plant_owner_team(plant) == team_id:
			count += 1
	return count


func get_total_plant_count() -> int:
	return plants.size()


func is_point_obscured_by_smoke(point: Vector3) -> bool:
	for cloud: Variant in smoke_clouds:
		if not _is_valid_smoke_cloud(cloud):
			continue
		var obj: Object = cloud as Object
		if obj.has_method("is_point_obscured") and bool(obj.call("is_point_obscured", point)):
			return true
	return false


func is_line_obscured_by_smoke(from_pos: Vector3, to_pos: Vector3) -> bool:
	var midpoint: Vector3 = (from_pos + to_pos) * 0.5
	for cloud: Variant in smoke_clouds:
		if not _is_valid_smoke_cloud(cloud):
			continue
		var obj: Object = cloud as Object
		if obj.has_method("is_point_obscured"):
			if bool(obj.call("is_point_obscured", midpoint)):
				return true
			if bool(obj.call("is_point_obscured", to_pos)):
				return true
		if obj.has_method("is_segment_obscured"):
			if bool(obj.call("is_segment_obscured", from_pos, to_pos)):
				return true
	return false


func is_point_detected_by_recon(point: Vector3, observer_team: int = -1, tree: SceneTree = null) -> bool:
	var check_team: int = observer_team if observer_team >= 0 else team_id
	var sensors: Array = recon_sensors
	if sensors.is_empty() and tree != null:
		sensors = tree.get_nodes_in_group("recon_sensors")
	for sensor: Variant in sensors:
		if not _is_valid_recon_sensor(sensor):
			continue
		var obj: Object = sensor as Object
		if "team_id" in obj and int(obj.get("team_id")) != check_team:
			continue
		if obj.has_method("is_point_detected") and bool(obj.call("is_point_detected", point)):
			return true
	return false


func has_active_smoke_near(point: Vector3, radius: float = 12.0, tree: SceneTree = null) -> bool:
	var clouds: Array = smoke_clouds
	if clouds.is_empty() and tree != null:
		clouds = tree.get_nodes_in_group("smoke_clouds")
	var radius_sq: float = maxf(0.0, radius) * maxf(0.0, radius)
	for cloud: Variant in clouds:
		if not _is_valid_smoke_cloud(cloud):
			continue
		var obj: Object = cloud as Object
		if obj.has_method("is_point_obscured") and bool(obj.call("is_point_obscured", point)):
			return true
		if cloud is Node3D:
			var cloud_pos: Vector3 = _extract_pos(cloud as Node3D)
			if cloud_pos.distance_squared_to(point) <= radius_sq:
				return true
	return false


static func _is_valid_recon_sensor(sensor: Variant) -> bool:
	if not is_instance_valid(sensor) or not (sensor is Object):
		return false
	var obj: Object = sensor as Object
	if "is_expired" in obj and bool(obj.get("is_expired")):
		return false
	if obj.has_method("is_alive") and not bool(obj.call("is_alive")):
		return false
	return true


static func get_plant_owner_team(plant: Variant) -> int:
	if typeof(plant) == TYPE_DICTIONARY:
		return int((plant as Dictionary).get("owner_team", -1))
	if is_instance_valid(plant) and plant is Object:
		var obj: Object = plant as Object
		if "owner_team" in obj:
			return int(obj.get("owner_team"))
	return -1


static func is_plant_contested(plant: Variant) -> bool:
	if typeof(plant) == TYPE_DICTIONARY:
		return bool((plant as Dictionary).get("contested", false))
	if is_instance_valid(plant) and plant is Object:
		var obj: Object = plant as Object
		if "is_contested" in obj:
			return bool(obj.get("is_contested"))
	return false


static func get_plant_position(plant: Variant) -> Vector3:
	if typeof(plant) == TYPE_DICTIONARY:
		var raw: Variant = (plant as Dictionary).get("position", Vector3.ZERO)
		if raw is Vector3:
			return raw as Vector3
		return Vector3.ZERO
	if is_instance_valid(plant) and plant is Node3D:
		var node_3d: Node3D = plant as Node3D
		return node_3d.global_position if node_3d.is_inside_tree() else node_3d.position
	return Vector3.ZERO


static func _is_valid_smoke_cloud(cloud: Variant) -> bool:
	if not is_instance_valid(cloud) or not (cloud is Object):
		return false
	var obj: Object = cloud as Object
	if "is_expired" in obj and bool(obj.get("is_expired")):
		return false
	return true


static func _extract_pos(node: Node3D) -> Vector3:
	if node == null or not is_instance_valid(node):
		return Vector3.ZERO
	return node.global_position if node.is_inside_tree() else node.position


static func _is_unit_alive(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.has_method("is_destroyed"):
		return not bool(node.call("is_destroyed"))
	if node.has_method("get_part_damage_component"):
		var pdc: Variant = node.call("get_part_damage_component")
		if is_instance_valid(pdc) and pdc is Object and (pdc as Object).has_method("is_destroyed"):
			return not bool((pdc as Object).call("is_destroyed"))
	return true


static func _is_ai_controlled_mech(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.get_node_or_null("MechAIController") != null:
		return true
	for child in node.get_children():
		if child is MechAIController:
			return true
	return false
