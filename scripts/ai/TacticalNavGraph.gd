class_name TacticalNavGraph
extends Node

@export var auto_build_default: bool = true

var _waypoints: Array[Dictionary] = []
var _name_to_id: Dictionary = {}
var _adjacency: Dictionary = {}
var _frontline_spine: Array[Vector3] = []


func _ready() -> void:
	if auto_build_default and _waypoints.is_empty():
		var parent_node: Node = get_parent()
		if parent_node != null and build_from_map(parent_node):
			return
		build_default_industrial_ruins_graph()


func clear() -> void:
	_waypoints.clear()
	_name_to_id.clear()
	_adjacency.clear()
	_frontline_spine.clear()


func get_frontline_spine() -> Array[Vector3]:
	return _frontline_spine.duplicate()


func build_from_map(map_node: Node) -> bool:
	if map_node == null or not is_instance_valid(map_node):
		return false
	if not map_node.has_method("get_core_transform") or not map_node.has_method("get_plant_transforms"):
		return false

	var f_core_tf: Variant = map_node.call("get_core_transform", 0)
	var e_core_tf: Variant = map_node.call("get_core_transform", 1)
	var plant_dict: Variant = map_node.call("get_plant_transforms")
	if not (f_core_tf is Transform3D) or not (e_core_tf is Transform3D) or not (plant_dict is Dictionary):
		return false

	var f_pos: Vector3 = (f_core_tf as Transform3D).origin
	var e_pos: Vector3 = (e_core_tf as Transform3D).origin
	var p_map: Dictionary = plant_dict as Dictionary
	var plant_positions: Array[Vector3] = []
	for key in ["A", "B", "C"]:
		if p_map.has(key) and p_map[key] is Transform3D:
			plant_positions.append((p_map[key] as Transform3D).origin)
	if plant_positions.is_empty():
		return false

	# Detect longitudinal frontline layout (plants spread along Z rather than only X).
	var min_z: float = INF
	var max_z: float = -INF
	var min_x: float = INF
	var max_x: float = -INF
	for p in plant_positions:
		min_z = minf(min_z, p.z)
		max_z = maxf(max_z, p.z)
		min_x = minf(min_x, p.x)
		max_x = maxf(max_x, p.x)

	var z_span: float = max_z - min_z
	var x_span: float = max_x - min_x
	if z_span <= 18.0 and x_span > 30.0:
		# Legacy 3-lane horizontal layout
		build_default_industrial_ruins_graph()
		return true

	if map_node.get_node_or_null("EastLane/OverpassDeck") != null:
		build_industrial_frontline_graph(f_pos, e_pos, plant_positions)
		return true

	var lane_half_width: float = 26.0
	if map_node.has_method("get_map_bounds"):
		var bounds_val: Variant = map_node.call("get_map_bounds")
		if bounds_val is Dictionary:
			var b: Dictionary = bounds_val as Dictionary
			var bmin: Variant = b.get("min_xz", Vector2(-45.0, -110.0))
			var bmax: Variant = b.get("max_xz", Vector2(45.0, 110.0))
			if bmin is Vector2 and bmax is Vector2:
				var half_w: float = absf((bmax as Vector2).x - (bmin as Vector2).x) * 0.5
				lane_half_width = clampf(half_w * 0.62, 16.0, 30.0)

	build_frontline_graph(f_pos, e_pos, plant_positions, lane_half_width)
	return true


const BEND_COS := 0.9659258262890683
const BEND_SIN := 0.25881904510252074


static func _south_pos(u: float, y: float, s: float) -> Vector3:
	return Vector3(u * BEND_COS - s * BEND_SIN, y, u * BEND_SIN + s * BEND_COS)


static func _north_pos(u: float, y: float, t: float) -> Vector3:
	return Vector3(u * BEND_COS - t * BEND_SIN, y, -(u * BEND_SIN + t * BEND_COS))


func build_industrial_frontline_graph(
	friendly_core_pos: Vector3,
	enemy_core_pos: Vector3,
	plant_positions: Array[Vector3]
) -> void:
	clear()

	var sorted_plants: Array[Vector3] = plant_positions.duplicate()
	sorted_plants.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_squared_to(friendly_core_pos) < b.distance_squared_to(friendly_core_pos)
	)
	var pos_a: Vector3 = sorted_plants[0] if sorted_plants.size() > 0 else _south_pos(0.0, 0.0, 76.0)
	var pos_b: Vector3 = sorted_plants[1] if sorted_plants.size() > 1 else Vector3(0.0, 0.0, 0.0)
	var pos_c: Vector3 = sorted_plants[2] if sorted_plants.size() > 2 else _north_pos(0.0, 0.0, 76.0)

	var f_spawn_pos: Vector3 = _south_pos(0.0, 0.0, 147.0)
	var e_spawn_pos: Vector3 = _north_pos(0.0, 0.0, 147.0)

	# --- Center Spine (30-deg bent dogleg frontline: Friendly Base -> A -> B -> C -> Enemy Base) ---
	add_waypoint(friendly_core_pos, "friendly_core", "base", "core")
	add_waypoint(f_spawn_pos, "friendly_base_spawn", "base", "spawn")
	add_waypoint(_south_pos(-31.5, 0.0, 148.0), "friendly_base_west", "base", "staging")
	add_waypoint(_south_pos(31.5, 0.0, 148.0), "friendly_base_east", "base", "staging")
	add_waypoint(_south_pos(0.0, 0.0, 136.0), "center_gate_south", "center", "gate")
	add_waypoint(_south_pos(0.0, 0.0, 122.0), "center_south_hub", "center", "cross")
	add_waypoint(_south_pos(-2.0, 0.0, 96.0), "center_south_approach", "center", "corridor")
	add_waypoint(pos_a, "plant_a", "center", "plant")
	add_waypoint(_south_pos(2.0, 0.0, 58.0), "center_a_bypass_e", "center", "corridor")
	add_waypoint(_south_pos(-2.0, 0.0, 36.0), "center_south_mid", "center", "corridor")
	add_waypoint(Vector3(-6.0, 0.0, 14.0), "center_plaza_sw", "center", "plaza")
	add_waypoint(Vector3(6.0, 0.0, 14.0), "center_plaza_se", "center", "plaza")
	add_waypoint(pos_b, "plant_b", "center", "plant")
	add_waypoint(Vector3(-6.0, 0.0, -14.0), "center_plaza_nw", "center", "plaza")
	add_waypoint(Vector3(6.0, 0.0, -14.0), "center_plaza_ne", "center", "plaza")
	add_waypoint(_north_pos(-2.0, 0.0, 36.0), "center_north_mid", "center", "corridor")
	add_waypoint(_north_pos(2.0, 0.0, 58.0), "center_c_bypass_w", "center", "corridor")
	add_waypoint(pos_c, "plant_c", "center", "plant")
	add_waypoint(_north_pos(-2.0, 0.0, 96.0), "center_north_approach", "center", "corridor")
	add_waypoint(_north_pos(0.0, 0.0, 122.0), "center_north_hub", "center", "cross")
	add_waypoint(_north_pos(0.0, 0.0, 136.0), "center_gate_north", "center", "gate")
	add_waypoint(e_spawn_pos, "enemy_base_spawn", "base", "spawn")
	add_waypoint(_north_pos(-31.5, 0.0, 148.0), "enemy_base_west", "base", "staging")
	add_waypoint(_north_pos(31.5, 0.0, 148.0), "enemy_base_east", "base", "staging")
	add_waypoint(enemy_core_pos, "enemy_core", "base", "core")

	_frontline_spine = [
		friendly_core_pos,
		f_spawn_pos,
		_south_pos(0.0, 0.0, 136.0),
		pos_a,
		_south_pos(-2.0, 0.0, 36.0),
		pos_b,
		_north_pos(-2.0, 0.0, 36.0),
		pos_c,
		_north_pos(0.0, 0.0, 136.0),
		e_spawn_pos,
		enemy_core_pos,
	]

	# --- West Lane (Inner Bend: clears RuinOuter, AlleyBlock, and AlleyWalls) ---
	add_waypoint(_south_pos(-31.5, 0.0, 136.0), "west_gate_south", "west", "gate")
	add_waypoint(_south_pos(-28.0, 0.0, 122.0), "west_south_corridor", "west", "cross")
	add_waypoint(_south_pos(-28.0, 0.0, 96.0), "west_south_far", "west", "corridor")
	add_waypoint(_south_pos(-27.0, 0.0, 76.0), "west_south_plant_a", "west", "cross")
	add_waypoint(_south_pos(-30.0, 0.0, 52.0), "west_south_mid", "west", "corridor")
	add_waypoint(_south_pos(-36.5, 0.0, 26.0), "west_south_bypass", "west", "corridor")
	add_waypoint(Vector3(-31.5, 0.0, 0.0), "west_center", "west", "corridor")
	add_waypoint(_north_pos(-26.5, 0.0, 26.0), "west_north_bypass", "west", "corridor")
	add_waypoint(_north_pos(-30.0, 0.0, 52.0), "west_north_mid", "west", "corridor")
	add_waypoint(_north_pos(-27.0, 0.0, 76.0), "west_north_plant_c", "west", "cross")
	add_waypoint(_north_pos(-28.0, 0.0, 96.0), "west_north_far", "west", "corridor")
	add_waypoint(_north_pos(-28.0, 0.0, 122.0), "west_north_corridor", "west", "cross")
	add_waypoint(_north_pos(-31.5, 0.0, 136.0), "west_gate_north", "west", "gate")

	# --- East Lane & Overpass (Outer Bend: elevated Y=3.5 deck at X=30, strict ramp entry/exit) ---
	add_waypoint(_south_pos(31.5, 0.0, 136.0), "east_gate_south", "east", "gate")
	add_waypoint(_south_pos(28.0, 0.0, 122.0), "east_south_corridor", "east", "cross")
	add_waypoint(_south_pos(28.0, 0.0, 96.0), "east_south_far", "east", "corridor")
	add_waypoint(_south_pos(28.0, 0.0, 76.0), "east_south_plant_a", "east", "cross")
	add_waypoint(_south_pos(32.0, 0.0, 52.0), "east_south_mid", "east", "corridor")
	add_waypoint(Vector3(30.0, 0.0, 35.0), "east_ramp_south_entry", "east", "ramp_entry")
	add_waypoint(Vector3(30.0, 3.5, 16.0), "east_ramp_south_top", "east", "ramp_exit")
	add_waypoint(Vector3(30.0, 3.5, 0.0), "east_overpass_center", "east", "overpass")
	add_waypoint(Vector3(30.0, 3.5, -16.0), "east_ramp_north_top", "east", "ramp_exit")
	add_waypoint(Vector3(30.0, 0.0, -35.0), "east_ramp_north_entry", "east", "ramp_entry")
	add_waypoint(_north_pos(32.0, 0.0, 52.0), "east_north_mid", "east", "corridor")
	add_waypoint(_north_pos(28.0, 0.0, 76.0), "east_north_plant_c", "east", "cross")
	add_waypoint(_north_pos(28.0, 0.0, 96.0), "east_north_far", "east", "corridor")
	add_waypoint(_north_pos(28.0, 0.0, 122.0), "east_north_corridor", "east", "cross")
	add_waypoint(_north_pos(31.5, 0.0, 136.0), "east_gate_north", "east", "gate")

	# === Connections ===
	# Bases (route around rotated cylindrical core fortress solid front walls via local West/East gates)
	var f_right := Vector3(BEND_COS, 0.0, BEND_SIN)
	var f_front := Vector3(BEND_SIN, 0.0, -BEND_COS)
	_add_core_fortress_waypoints("friendly", friendly_core_pos, -1.0, "friendly_base_spawn", "friendly_base_west", "friendly_base_east", f_right, f_front)
	connect_by_name("friendly_base_spawn", "center_gate_south")
	connect_by_name("friendly_base_spawn", "friendly_base_west")
	connect_by_name("friendly_base_spawn", "friendly_base_east")
	connect_by_name("friendly_base_west", "west_gate_south")
	connect_by_name("friendly_base_east", "east_gate_south")

	var e_right := Vector3(BEND_COS, 0.0, -BEND_SIN)
	var e_front := Vector3(BEND_SIN, 0.0, BEND_COS)
	_add_core_fortress_waypoints("enemy", enemy_core_pos, 1.0, "enemy_base_spawn", "enemy_base_west", "enemy_base_east", e_right, e_front)
	connect_by_name("enemy_base_spawn", "center_gate_north")
	connect_by_name("enemy_base_spawn", "enemy_base_west")
	connect_by_name("enemy_base_spawn", "enemy_base_east")
	connect_by_name("enemy_base_west", "west_gate_north")
	connect_by_name("enemy_base_east", "east_gate_north")

	# Center Lane
	connect_by_name("center_gate_south", "center_south_hub")
	connect_by_name("center_south_hub", "center_south_approach")
	connect_by_name("center_south_approach", "plant_a")
	connect_by_name("plant_a", "center_a_bypass_e")
	connect_by_name("center_a_bypass_e", "center_south_mid")
	connect_by_name("center_south_mid", "center_plaza_sw")
	connect_by_name("center_south_mid", "center_plaza_se")
	connect_by_name("center_plaza_sw", "plant_b")
	connect_by_name("center_plaza_se", "plant_b")
	connect_by_name("plant_b", "center_plaza_nw")
	connect_by_name("plant_b", "center_plaza_ne")
	connect_by_name("center_plaza_nw", "center_north_mid")
	connect_by_name("center_plaza_ne", "center_north_mid")
	connect_by_name("center_north_mid", "center_c_bypass_w")
	connect_by_name("center_c_bypass_w", "plant_c")
	connect_by_name("plant_c", "center_north_approach")
	connect_by_name("center_north_approach", "center_north_hub")
	connect_by_name("center_north_hub", "center_gate_north")

	# West Lane
	connect_by_name("west_gate_south", "west_south_corridor")
	connect_by_name("west_south_corridor", "west_south_far")
	connect_by_name("west_south_far", "west_south_plant_a")
	connect_by_name("west_south_plant_a", "west_south_mid")
	connect_by_name("west_south_mid", "west_south_bypass")
	connect_by_name("west_south_bypass", "west_center")
	connect_by_name("west_center", "west_north_bypass")
	connect_by_name("west_north_bypass", "west_north_mid")
	connect_by_name("west_north_mid", "west_north_plant_c")
	connect_by_name("west_north_plant_c", "west_north_far")
	connect_by_name("west_north_far", "west_north_corridor")
	connect_by_name("west_north_corridor", "west_gate_north")

	# East Lane (Overpass: strict ramp entry -> elevated deck -> ramp exit)
	connect_by_name("east_gate_south", "east_south_corridor")
	connect_by_name("east_south_corridor", "east_south_far")
	connect_by_name("east_south_far", "east_south_plant_a")
	connect_by_name("east_south_plant_a", "east_south_mid")
	connect_by_name("east_south_mid", "east_ramp_south_entry", true, 1.15)
	connect_by_name("east_ramp_south_entry", "east_ramp_south_top", true, 1.15)
	connect_by_name("east_ramp_south_top", "east_overpass_center", true, 1.15)
	connect_by_name("east_overpass_center", "east_ramp_north_top", true, 1.15)
	connect_by_name("east_ramp_north_top", "east_ramp_north_entry", true, 1.15)
	connect_by_name("east_ramp_north_entry", "east_north_mid", true, 1.15)
	connect_by_name("east_north_mid", "east_north_plant_c")
	connect_by_name("east_north_plant_c", "east_north_far")
	connect_by_name("east_north_far", "east_north_corridor")
	connect_by_name("east_north_corridor", "east_gate_north")

	# Cross-lane connectors strictly through LaneDivider gaps
	connect_by_name("center_south_hub", "west_south_corridor", true, 1.05)
	connect_by_name("center_south_hub", "east_south_corridor", true, 1.1)
	connect_by_name("plant_a", "west_south_plant_a", true, 1.05)
	connect_by_name("plant_a", "east_south_plant_a", true, 1.1)
	connect_by_name("center_plaza_sw", "west_south_bypass", true, 1.05)
	connect_by_name("center_plaza_nw", "west_north_bypass", true, 1.05)
	connect_by_name("plant_c", "west_north_plant_c", true, 1.05)
	connect_by_name("plant_c", "east_north_plant_c", true, 1.1)
	connect_by_name("center_north_hub", "west_north_corridor", true, 1.05)
	connect_by_name("center_north_hub", "east_north_corridor", true, 1.1)


func build_frontline_graph(
	friendly_core_pos: Vector3,
	enemy_core_pos: Vector3,
	plant_positions: Array[Vector3],
	lane_half_width: float = 26.0
) -> void:
	clear()

	# Sort plants from friendly core toward enemy core so spine is ordered A -> B -> C.
	var sorted_plants: Array[Vector3] = plant_positions.duplicate()
	sorted_plants.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_squared_to(friendly_core_pos) < b.distance_squared_to(friendly_core_pos)
	)

	var fwd_dir: Vector3 = enemy_core_pos - friendly_core_pos
	fwd_dir.y = 0.0
	if fwd_dir.length_squared() < 0.01:
		fwd_dir = Vector3(0.0, 0.0, -1.0)
	else:
		fwd_dir = fwd_dir.normalized()
	var right_dir := Vector3(-fwd_dir.z, 0.0, fwd_dir.x).normalized()
	var flank_offset: float = clampf(lane_half_width, 14.0, 40.0)

	# Build spine stations: friendly core -> friendly staging -> plants -> enemy staging -> enemy core
	var friendly_staging: Vector3 = friendly_core_pos + fwd_dir * 14.0
	var enemy_staging: Vector3 = enemy_core_pos - fwd_dir * 14.0

	var spine_nodes: Array[Dictionary] = []
	spine_nodes.append({"name": "friendly_core", "pos": friendly_core_pos, "tag": "core", "flanks": false})
	spine_nodes.append({"name": "friendly_base_spawn", "pos": friendly_staging, "tag": "spawn", "flanks": true})

	var plant_letters: Array[String] = ["a", "b", "c", "d", "e"]
	var prev_anchor: Vector3 = friendly_staging
	for i in range(sorted_plants.size()):
		var p_pos: Vector3 = sorted_plants[i]
		var mid_pos: Vector3 = prev_anchor.lerp(p_pos, 0.5)
		mid_pos.y = minf(prev_anchor.y, p_pos.y)
		spine_nodes.append({
			"name": "sector_mid_%d" % i,
			"pos": mid_pos,
			"tag": "corridor",
			"flanks": true,
		})
		var p_name: String = "plant_%s" % (plant_letters[i] if i < plant_letters.size() else str(i))
		spine_nodes.append({
			"name": p_name,
			"pos": p_pos,
			"tag": "plant",
			"flanks": true,
		})
		prev_anchor = p_pos

	var final_mid: Vector3 = prev_anchor.lerp(enemy_staging, 0.5)
	final_mid.y = minf(prev_anchor.y, enemy_staging.y)
	spine_nodes.append({"name": "sector_mid_final", "pos": final_mid, "tag": "corridor", "flanks": true})
	spine_nodes.append({"name": "enemy_base_spawn", "pos": enemy_staging, "tag": "spawn", "flanks": true})
	spine_nodes.append({"name": "enemy_core", "pos": enemy_core_pos, "tag": "core", "flanks": false})

	var prev_center_id: int = -1
	var prev_west_id: int = -1
	var prev_east_id: int = -1

	for entry in spine_nodes:
		var wp_name: String = str(entry["name"])
		var wp_pos: Vector3 = entry["pos"] as Vector3
		var wp_tag: String = str(entry["tag"])
		var make_flanks: bool = bool(entry["flanks"])

		var center_id: int = add_waypoint(wp_pos, wp_name, "center", wp_tag)
		_frontline_spine.append(wp_pos)
		if prev_center_id >= 0:
			connect_waypoints(prev_center_id, center_id)

		if make_flanks:
			var west_pos: Vector3 = wp_pos - right_dir * flank_offset
			west_pos.y = 0.0
			var east_pos: Vector3 = wp_pos + right_dir * flank_offset
			east_pos.y = 0.0
			var west_id: int = add_waypoint(west_pos, wp_name + "_west", "west", "flank")
			var east_id: int = add_waypoint(east_pos, wp_name + "_east", "east", "flank")

			# Connect center <-> flanks so AIs can smoothly enter/exit flanking routes
			connect_waypoints(center_id, west_id, true, 1.05)
			connect_waypoints(center_id, east_id, true, 1.05)

			if prev_west_id >= 0:
				connect_waypoints(prev_west_id, west_id)
			elif prev_center_id >= 0:
				connect_waypoints(prev_center_id, west_id, true, 1.05)
			if prev_east_id >= 0:
				connect_waypoints(prev_east_id, east_id)
			elif prev_center_id >= 0:
				connect_waypoints(prev_center_id, east_id, true, 1.05)

			prev_west_id = west_id
			prev_east_id = east_id
		else:
			if prev_west_id >= 0:
				connect_waypoints(prev_west_id, center_id, true, 1.05)
			if prev_east_id >= 0:
				connect_waypoints(prev_east_id, center_id, true, 1.05)

		prev_center_id = center_id


func add_waypoint(pos: Vector3, wp_name: String = "", lane: String = "", tag: String = "") -> int:
	var id: int = _waypoints.size()
	var entry := {
		"id": id,
		"name": wp_name,
		"position": pos,
		"lane": lane,
		"tag": tag,
	}
	_waypoints.append(entry)
	_adjacency[id] = []
	if not wp_name.is_empty():
		_name_to_id[wp_name] = id
	return id


func connect_waypoints(id_a: int, id_b: int, bidirectional: bool = true, cost_multiplier: float = 1.0) -> void:
	if id_a < 0 or id_a >= _waypoints.size() or id_b < 0 or id_b >= _waypoints.size():
		return
	if id_a == id_b:
		return
	var pos_a: Vector3 = _waypoints[id_a]["position"]
	var pos_b: Vector3 = _waypoints[id_b]["position"]
	var cost: float = maxf(0.01, pos_a.distance_to(pos_b) * maxf(0.01, cost_multiplier))
	_add_directed_edge(id_a, id_b, cost)
	if bidirectional:
		_add_directed_edge(id_b, id_a, cost)


func connect_by_name(name_a: String, name_b: String, bidirectional: bool = true, cost_multiplier: float = 1.0) -> void:
	if not _name_to_id.has(name_a) or not _name_to_id.has(name_b):
		return
	connect_waypoints(int(_name_to_id[name_a]), int(_name_to_id[name_b]), bidirectional, cost_multiplier)


func get_waypoint_count() -> int:
	return _waypoints.size()


func get_waypoint_position(id: int) -> Vector3:
	if id < 0 or id >= _waypoints.size():
		return Vector3.ZERO
	return _waypoints[id]["position"] as Vector3


func get_waypoint_id_by_name(wp_name: String) -> int:
	if _name_to_id.has(wp_name):
		return int(_name_to_id[wp_name])
	return -1


func get_waypoints() -> Array[Dictionary]:
	return _waypoints.duplicate(true)


func get_nearest_waypoint_id(pos: Vector3) -> int:
	if _waypoints.is_empty():
		return -1
	var best_id: int = -1
	var best_score: float = INF
	for i in range(_waypoints.size()):
		var wp_pos: Vector3 = _waypoints[i]["position"]
		var dx: float = pos.x - wp_pos.x
		var dy: float = pos.y - wp_pos.y
		var dz: float = pos.z - wp_pos.z
		# Weight vertical separation so ground and overpass levels stay distinct.
		var score: float = dx * dx + dz * dz + (dy * 3.0) * (dy * 3.0)
		if score < best_score:
			best_score = score
			best_id = i
	return best_id


func compute_path(from_pos: Vector3, to_pos: Vector3) -> PackedVector3Array:
	var path := PackedVector3Array()
	if _waypoints.is_empty():
		path.append(to_pos)
		return path

	var start_id: int = get_nearest_waypoint_id(from_pos)
	var goal_id: int = get_nearest_waypoint_id(to_pos)
	if start_id < 0 or goal_id < 0:
		path.append(to_pos)
		return path

	if start_id == goal_id:
		var wp_pos: Vector3 = _waypoints[start_id]["position"]
		if from_pos.distance_to(to_pos) > 8.0 and wp_pos.distance_to(to_pos) > 1.0:
			path.append(wp_pos)
		path.append(to_pos)
		return path

	var goal_pos: Vector3 = _waypoints[goal_id]["position"]
	var g_score: Dictionary = {start_id: 0.0}
	var f_score: Dictionary = {start_id: (_waypoints[start_id]["position"] as Vector3).distance_to(goal_pos)}
	var came_from: Dictionary = {}
	var open_set: Array[int] = [start_id]
	var closed_set: Dictionary = {}

	var found := false
	while not open_set.is_empty():
		# Deterministic selection: lowest f_score, tie-broken by lowest waypoint id.
		var best_idx: int = 0
		var current: int = open_set[0]
		var current_f: float = float(f_score.get(current, INF))
		for i in range(1, open_set.size()):
			var candidate: int = open_set[i]
			var candidate_f: float = float(f_score.get(candidate, INF))
			if candidate_f < current_f - 0.0001 or (absf(candidate_f - current_f) <= 0.0001 and candidate < current):
				best_idx = i
				current = candidate
				current_f = candidate_f

		if current == goal_id:
			found = true
			break

		open_set.remove_at(best_idx)
		closed_set[current] = true

		var edges: Array = _adjacency.get(current, [])
		for edge in edges:
			var neighbor: int = int(edge["to"])
			if closed_set.has(neighbor):
				continue
			var tentative_g: float = float(g_score.get(current, INF)) + float(edge["cost"])
			if tentative_g < float(g_score.get(neighbor, INF)) - 0.0001:
				came_from[neighbor] = current
				g_score[neighbor] = tentative_g
				var h: float = (_waypoints[neighbor]["position"] as Vector3).distance_to(goal_pos)
				f_score[neighbor] = tentative_g + h
				if not open_set.has(neighbor):
					open_set.append(neighbor)

	if not found:
		path.append(to_pos)
		return path

	var rev_ids: Array[int] = []
	var cursor: int = goal_id
	while cursor != start_id:
		rev_ids.append(cursor)
		if not came_from.has(cursor):
			break
		cursor = int(came_from[cursor])
	rev_ids.append(start_id)
	rev_ids.reverse()

	for wp_id in rev_ids:
		path.append(_waypoints[wp_id]["position"] as Vector3)

	if path.is_empty() or path[path.size() - 1].distance_to(to_pos) > 1.0:
		path.append(to_pos)

	return path


func build_default_industrial_ruins_graph() -> void:
	clear()

	# --- Friendly Base (South, Z > 76, cylindrical core fortress centered at Z = +98) ---
	var f_core_pos := Vector3(0.0, 4.6, 98.0)
	add_waypoint(f_core_pos, "friendly_core", "base", "core")
	add_waypoint(Vector3(0.0, 0.0, 81.0), "friendly_base_spawn", "base", "spawn")
	add_waypoint(Vector3(-26.0, 0.0, 84.0), "friendly_supply", "base", "supply")
	add_waypoint(Vector3(-52.0, 0.0, 84.0), "friendly_base_west", "base", "staging")
	add_waypoint(Vector3(52.0, 0.0, 84.0), "friendly_base_east", "base", "staging")

	# --- South Base Gates (Blast Wall Gaps at Z = 76) ---
	add_waypoint(Vector3(-52.0, 0.0, 76.0), "west_gate_south", "west", "gate")
	add_waypoint(Vector3(0.0, 0.0, 76.0), "center_gate_south", "center", "gate")
	add_waypoint(Vector3(52.0, 0.0, 76.0), "east_gate_south", "east", "gate")

	# --- Enemy Base (North, Z < -76, cylindrical core fortress centered at Z = -98) ---
	var e_core_pos := Vector3(0.0, 4.6, -98.0)
	add_waypoint(e_core_pos, "enemy_core", "base", "core")
	add_waypoint(Vector3(0.0, 0.0, -81.0), "enemy_base_spawn", "base", "spawn")
	add_waypoint(Vector3(26.0, 0.0, -84.0), "enemy_supply", "base", "supply")
	add_waypoint(Vector3(-52.0, 0.0, -84.0), "enemy_base_west", "base", "staging")
	add_waypoint(Vector3(52.0, 0.0, -84.0), "enemy_base_east", "base", "staging")

	# --- North Base Gates (Blast Wall Gaps at Z = -76) ---
	add_waypoint(Vector3(-52.0, 0.0, -76.0), "west_gate_north", "west", "gate")
	add_waypoint(Vector3(0.0, 0.0, -76.0), "center_gate_north", "center", "gate")
	add_waypoint(Vector3(52.0, 0.0, -76.0), "east_gate_north", "east", "gate")

	# --- West Lane (Plant A at -52, 0, 0) ---
	add_waypoint(Vector3(-52.0, 0.0, 62.0), "west_south_corridor", "west", "corridor")
	add_waypoint(Vector3(-44.0, 0.0, 46.0), "west_south_alley", "west", "corridor")
	add_waypoint(Vector3(-44.0, 0.0, 23.0), "west_cross_south", "west", "cross")
	add_waypoint(Vector3(-58.0, 0.0, 16.0), "west_alley_south_bypass", "west", "corridor")
	add_waypoint(Vector3(-52.0, 0.0, 0.0), "plant_a", "west", "plant")
	add_waypoint(Vector3(-44.0, 0.0, -16.0), "west_alley_north_bypass", "west", "corridor")
	add_waypoint(Vector3(-44.0, 0.0, -23.0), "west_cross_north", "west", "cross")
	add_waypoint(Vector3(-58.0, 0.0, -46.0), "west_north_alley", "west", "corridor")
	add_waypoint(Vector3(-52.0, 0.0, -62.0), "west_north_corridor", "west", "corridor")

	# --- Center Lane (Plant B at 0, 0, 0) ---
	add_waypoint(Vector3(0.0, 0.0, 62.0), "center_south_corridor", "center", "corridor")
	add_waypoint(Vector3(-6.0, 0.0, 42.0), "center_south_mid", "center", "corridor")
	add_waypoint(Vector3(0.0, 0.0, 23.0), "center_plaza_south", "center", "cross")
	add_waypoint(Vector3(-8.0, 0.0, 15.0), "center_plaza_sw", "center", "plaza")
	add_waypoint(Vector3(8.0, 0.0, 15.0), "center_plaza_se", "center", "plaza")
	add_waypoint(Vector3(0.0, 0.0, 0.0), "plant_b", "center", "plant")
	add_waypoint(Vector3(-8.0, 0.0, -15.0), "center_plaza_nw", "center", "plaza")
	add_waypoint(Vector3(8.0, 0.0, -15.0), "center_plaza_ne", "center", "plaza")
	add_waypoint(Vector3(0.0, 0.0, -23.0), "center_plaza_north", "center", "cross")
	add_waypoint(Vector3(6.0, 0.0, -42.0), "center_north_mid", "center", "corridor")
	add_waypoint(Vector3(0.0, 0.0, -62.0), "center_north_corridor", "center", "corridor")

	# --- East Lane & Overpass (Plant C at 52, 3.5, 0) ---
	add_waypoint(Vector3(52.0, 0.0, 62.0), "east_south_corridor", "east", "corridor")
	add_waypoint(Vector3(56.0, 0.0, 50.0), "east_south_approach", "east", "corridor")
	add_waypoint(Vector3(38.0, 0.0, 32.0), "east_cross_south", "east", "cross")
	add_waypoint(Vector3(52.0, 0.0, 32.0), "east_ramp_south_entry", "east", "ramp_entry")
	add_waypoint(Vector3(52.0, 3.5, 16.0), "east_ramp_south_exit", "east", "ramp_exit")
	add_waypoint(Vector3(52.0, 3.5, 0.0), "plant_c", "east", "plant")
	add_waypoint(Vector3(52.0, 3.5, -16.0), "east_ramp_north_entry", "east", "ramp_exit")
	add_waypoint(Vector3(52.0, 0.0, -32.0), "east_ramp_north_exit", "east", "ramp_entry")
	add_waypoint(Vector3(38.0, 0.0, -32.0), "east_cross_north", "east", "cross")
	add_waypoint(Vector3(48.0, 0.0, -50.0), "east_north_approach", "east", "corridor")
	add_waypoint(Vector3(52.0, 0.0, -62.0), "east_north_corridor", "east", "corridor")

	# --- Cross-Lane Connectors (Lane Divider Gaps at X = -30 and X = +30) ---
	add_waypoint(Vector3(-30.0, 0.0, 62.0), "cross_wc_south", "cross", "connector")
	add_waypoint(Vector3(-30.0, 0.0, 23.0), "cross_wc_mid_south", "cross", "connector")
	add_waypoint(Vector3(-30.0, 0.0, -23.0), "cross_wc_mid_north", "cross", "connector")
	add_waypoint(Vector3(-30.0, 0.0, -62.0), "cross_wc_north", "cross", "connector")

	add_waypoint(Vector3(30.0, 0.0, 62.0), "cross_ce_south", "cross", "connector")
	add_waypoint(Vector3(30.0, 0.0, 23.0), "cross_ce_mid_south", "cross", "connector")
	add_waypoint(Vector3(30.0, 0.0, -23.0), "cross_ce_mid_north", "cross", "connector")
	add_waypoint(Vector3(30.0, 0.0, -62.0), "cross_ce_north", "cross", "connector")

	# === Edges ===
	# Friendly Base internal & gates (route around core fortress front wall via West/East gates)
	_add_core_fortress_waypoints("friendly", f_core_pos, -1.0, "friendly_base_spawn", "friendly_base_west", "friendly_base_east")
	connect_by_name("friendly_base_spawn", "friendly_supply")
	connect_by_name("friendly_supply", "friendly_fortress_approach_w")
	connect_by_name("friendly_base_spawn", "friendly_base_west")
	connect_by_name("friendly_supply", "friendly_base_west")
	connect_by_name("friendly_base_spawn", "friendly_base_east")
	connect_by_name("friendly_base_west", "west_gate_south")
	connect_by_name("friendly_base_spawn", "center_gate_south")
	connect_by_name("friendly_base_east", "east_gate_south")

	# Enemy Base internal & gates (route around core fortress front wall via West/East gates)
	_add_core_fortress_waypoints("enemy", e_core_pos, 1.0, "enemy_base_spawn", "enemy_base_west", "enemy_base_east")
	connect_by_name("enemy_base_spawn", "enemy_supply")
	connect_by_name("enemy_supply", "enemy_fortress_approach_e")
	connect_by_name("enemy_base_spawn", "enemy_base_west")
	connect_by_name("enemy_base_spawn", "enemy_base_east")
	connect_by_name("enemy_supply", "enemy_base_east")
	connect_by_name("enemy_base_west", "west_gate_north")
	connect_by_name("enemy_base_spawn", "center_gate_north")
	connect_by_name("enemy_base_east", "east_gate_north")

	# West Lane spine
	connect_by_name("west_gate_south", "west_south_corridor")
	connect_by_name("west_south_corridor", "west_south_alley")
	connect_by_name("west_south_alley", "west_cross_south")
	connect_by_name("west_cross_south", "west_alley_south_bypass")
	connect_by_name("west_alley_south_bypass", "plant_a")
	connect_by_name("plant_a", "west_alley_north_bypass")
	connect_by_name("west_alley_north_bypass", "west_cross_north")
	connect_by_name("west_cross_north", "west_north_alley")
	connect_by_name("west_north_alley", "west_north_corridor")
	connect_by_name("west_north_corridor", "west_gate_north")

	# Center Lane spine
	connect_by_name("center_gate_south", "center_south_corridor")
	connect_by_name("center_south_corridor", "center_south_mid")
	connect_by_name("center_south_mid", "center_plaza_south")
	connect_by_name("center_plaza_south", "center_plaza_sw")
	connect_by_name("center_plaza_south", "center_plaza_se")
	connect_by_name("center_plaza_sw", "plant_b")
	connect_by_name("center_plaza_se", "plant_b")
	connect_by_name("plant_b", "center_plaza_nw")
	connect_by_name("plant_b", "center_plaza_ne")
	connect_by_name("center_plaza_nw", "center_plaza_north")
	connect_by_name("center_plaza_ne", "center_plaza_north")
	connect_by_name("center_plaza_north", "center_north_mid")
	connect_by_name("center_north_mid", "center_north_corridor")
	connect_by_name("center_north_corridor", "center_gate_north")

	# East Lane & Overpass spine
	connect_by_name("east_gate_south", "east_south_corridor")
	connect_by_name("east_south_corridor", "east_south_approach")
	connect_by_name("east_south_approach", "east_ramp_south_entry")
	connect_by_name("east_cross_south", "east_ramp_south_entry")
	connect_by_name("east_ramp_south_entry", "east_ramp_south_exit")
	connect_by_name("east_ramp_south_exit", "plant_c")
	connect_by_name("plant_c", "east_ramp_north_entry")
	connect_by_name("east_ramp_north_entry", "east_ramp_north_exit")
	connect_by_name("east_ramp_north_exit", "east_cross_north")
	connect_by_name("east_ramp_north_exit", "east_north_approach")
	connect_by_name("east_north_approach", "east_north_corridor")
	connect_by_name("east_north_corridor", "east_gate_north")

	# Cross-Lane Connectors: West <-> Center
	connect_by_name("west_south_corridor", "cross_wc_south")
	connect_by_name("cross_wc_south", "center_south_corridor")
	connect_by_name("west_cross_south", "cross_wc_mid_south")
	connect_by_name("cross_wc_mid_south", "center_plaza_south")
	connect_by_name("west_cross_north", "cross_wc_mid_north")
	connect_by_name("cross_wc_mid_north", "center_plaza_north")
	connect_by_name("west_north_corridor", "cross_wc_north")
	connect_by_name("cross_wc_north", "center_north_corridor")

	# Cross-Lane Connectors: Center <-> East
	connect_by_name("center_south_corridor", "cross_ce_south")
	connect_by_name("cross_ce_south", "east_south_corridor")
	connect_by_name("center_plaza_south", "cross_ce_mid_south")
	connect_by_name("cross_ce_mid_south", "east_cross_south")
	connect_by_name("center_plaza_north", "cross_ce_mid_north")
	connect_by_name("cross_ce_mid_north", "east_cross_north")
	connect_by_name("center_north_corridor", "cross_ce_north")
	connect_by_name("cross_ce_north", "east_north_corridor")


func _add_core_fortress_waypoints(
	prefix: String,
	core_pos: Vector3,
	front_sign: float,
	base_spawn_name: String,
	base_west_name: String,
	base_east_name: String,
	right_dir: Vector3 = Vector3.RIGHT,
	front_dir: Vector3 = Vector3.ZERO
) -> void:
	var r_dir: Vector3 = right_dir.normalized() if right_dir.length_squared() > 0.001 else Vector3.RIGHT
	var f_dir: Vector3 = front_dir.normalized() if front_dir.length_squared() > 0.001 else Vector3(0.0, 0.0, front_sign)
	var base_core_xz := Vector3(core_pos.x, 0.0, core_pos.z)
	var outer_x: float = 20.0
	var gate_x: float = 10.7
	var inner_r: float = 6.8

	var core_name: String = prefix + "_core"
	var app_w: String = prefix + "_fortress_approach_w"
	var app_e: String = prefix + "_fortress_approach_e"
	var gate_out_w: String = prefix + "_fortress_gate_outer_w"
	var gate_out_e: String = prefix + "_fortress_gate_outer_e"
	var gate_w: String = prefix + "_fortress_gate_w"
	var gate_e: String = prefix + "_fortress_gate_e"
	var inner_w: String = prefix + "_fortress_inner_w"
	var inner_e: String = prefix + "_fortress_inner_e"
	var inner_front: String = prefix + "_fortress_inner_front"
	var inner_back: String = prefix + "_fortress_inner_back"

	add_waypoint(base_core_xz + f_dir * 14.0 - r_dir * outer_x, app_w, "base", "fortress_approach")
	add_waypoint(base_core_xz + f_dir * 14.0 + r_dir * outer_x, app_e, "base", "fortress_approach")
	add_waypoint(base_core_xz - r_dir * outer_x, gate_out_w, "base", "fortress_gate_outer")
	add_waypoint(base_core_xz + r_dir * outer_x, gate_out_e, "base", "fortress_gate_outer")
	add_waypoint(base_core_xz - r_dir * gate_x, gate_w, "base", "fortress_gate")
	add_waypoint(base_core_xz + r_dir * gate_x, gate_e, "base", "fortress_gate")
	add_waypoint(base_core_xz - r_dir * inner_r, inner_w, "base", "fortress_inner")
	add_waypoint(base_core_xz + r_dir * inner_r, inner_e, "base", "fortress_inner")
	add_waypoint(base_core_xz + f_dir * inner_r, inner_front, "base", "fortress_inner")
	add_waypoint(base_core_xz - f_dir * inner_r, inner_back, "base", "fortress_inner")

	# Route around solid front wall from base spawn & flanks to West/East gates
	connect_by_name(base_spawn_name, app_w)
	connect_by_name(base_spawn_name, app_e)
	connect_by_name(base_west_name, app_w)
	connect_by_name(base_east_name, app_e)
	connect_by_name(app_w, gate_out_w)
	connect_by_name(app_e, gate_out_e)
	connect_by_name(gate_out_w, gate_w)
	connect_by_name(gate_out_e, gate_e)
	connect_by_name(gate_w, inner_w)
	connect_by_name(gate_e, inner_e)

	# Interior walkable ring around the central pedestal (clear of pedestal & inner wall)
	connect_by_name(inner_w, inner_front)
	connect_by_name(inner_e, inner_front)
	connect_by_name(inner_w, inner_back)
	connect_by_name(inner_e, inner_back)

	# Core is reachable only from interior firing positions
	connect_by_name(inner_w, core_name)
	connect_by_name(inner_e, core_name)
	connect_by_name(inner_front, core_name)
	connect_by_name(inner_back, core_name)


func _add_directed_edge(from_id: int, to_id: int, cost: float) -> void:
	var list: Array = _adjacency.get(from_id, [])
	for existing in list:
		if int(existing["to"]) == to_id:
			existing["cost"] = cost
			return
	list.append({"to": to_id, "cost": cost})
	_adjacency[from_id] = list
