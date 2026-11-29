extends RefCounted

const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"


func _instantiate_map() -> IndustrialRuinsMap:
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	if packed == null:
		return null
	return packed.instantiate() as IndustrialRuinsMap


func test_nav_graph_builds_and_nearest_lookup(check: Callable) -> void:
	var graph := TacticalNavGraph.new()
	graph.build_default_industrial_ruins_graph()

	check.call(graph.get_waypoint_count() >= 30, "Default industrial ruins graph has >= 30 waypoints (got %d)" % graph.get_waypoint_count())

	var id_friendly: int = graph.get_nearest_waypoint_id(Vector3(0.0, 0.0, 96.0))
	var id_enemy: int = graph.get_nearest_waypoint_id(Vector3(0.0, 0.0, -96.0))
	var id_plant_a: int = graph.get_nearest_waypoint_id(Vector3(-52.0, 0.0, 0.0))
	var id_plant_b: int = graph.get_nearest_waypoint_id(Vector3(0.0, 0.0, 0.0))
	var id_plant_c: int = graph.get_nearest_waypoint_id(Vector3(52.0, 3.5, 0.0))

	check.call(id_friendly >= 0 and id_enemy >= 0 and id_friendly != id_enemy, "Nearest waypoint IDs for bases are valid and distinct")
	check.call(id_plant_a >= 0 and id_plant_b >= 0 and id_plant_c >= 0, "Nearest waypoint IDs for Plants A/B/C are valid")
	check.call(graph.get_waypoint_position(id_plant_c).y >= 3.0, "Plant C nearest waypoint is on East Overpass (Y >= 3.0)")

	graph.free()


func test_nav_graph_paths_between_bases_and_plants(check: Callable) -> void:
	var graph := TacticalNavGraph.new()
	graph.build_default_industrial_ruins_graph()

	var friendly_base := Vector3(0.0, 0.0, 96.0)
	var enemy_base := Vector3(0.0, 0.0, -96.0)
	var plant_a := Vector3(-52.0, 0.0, 0.0)
	var plant_b := Vector3(0.0, 0.0, 0.0)
	var plant_c := Vector3(52.0, 3.5, 0.0)

	var routes: Array[Dictionary] = [
		{"name": "FriendlyBase->PlantA", "from": friendly_base, "to": plant_a},
		{"name": "FriendlyBase->PlantB", "from": friendly_base, "to": plant_b},
		{"name": "FriendlyBase->PlantC", "from": friendly_base, "to": plant_c},
		{"name": "FriendlyBase->EnemyBase", "from": friendly_base, "to": enemy_base},
		{"name": "PlantA->PlantC", "from": plant_a, "to": plant_c},
		{"name": "PlantC->EnemyBase", "from": plant_c, "to": enemy_base},
	]

	for route in routes:
		var from_pos: Vector3 = route["from"]
		var to_pos: Vector3 = route["to"]
		var path: PackedVector3Array = graph.compute_path(from_pos, to_pos)
		check.call(path.size() >= 3, "%s returns multi-point path (size=%d)" % [route["name"], path.size()])
		if path.size() >= 2:
			var end_dist: float = path[path.size() - 1].distance_to(to_pos)
			check.call(end_dist <= 2.0, "%s ends at destination (dist=%.2f)" % [route["name"], end_dist])

	# Verify Plant C path climbs the East Overpass (includes ramp entry/exit elevation)
	var path_to_c: PackedVector3Array = graph.compute_path(friendly_base, plant_c)
	var has_ground := false
	var has_elevated := false
	for pt in path_to_c:
		if pt.y <= 0.5:
			has_ground = true
		if pt.y >= 3.0:
			has_elevated = true
	check.call(has_ground and has_elevated, "FriendlyBase->PlantC transitions from ground level to East Overpass")

	# Verify determinism
	var path_a1: PackedVector3Array = graph.compute_path(friendly_base, enemy_base)
	var path_a2: PackedVector3Array = graph.compute_path(friendly_base, enemy_base)
	check.call(path_a1 == path_a2, "compute_path is deterministic across repeated calls")

	graph.free()


func test_obstacle_avoider_null_and_clear(check: Callable) -> void:
	var avoider := ObstacleAvoider.new()

	var dir_null: Vector3 = avoider.compute_avoidance_dir(null, Vector3.ZERO, Vector3(0.0, 0.0, -1.0))
	check.call(dir_null.is_equal_approx(Vector3(0.0, 0.0, -1.0)), "Null space_state gracefully returns normalized desired_dir")

	var dir_zero: Vector3 = avoider.compute_avoidance_dir(null, Vector3.ZERO, Vector3.ZERO)
	check.call(dir_zero == Vector3.ZERO, "Zero desired_dir returns Vector3.ZERO")


func test_obstacle_avoider_steers_around_obstacle(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	check.call(tree != null, "SceneTree is available for physics obstacle test")
	if tree == null:
		return

	var test_root := Node3D.new()
	tree.root.add_child(test_root)

	# Place an obstacle slightly to the right in front of the agent (heading -Z)
	var wall := StaticBody3D.new()
	wall.position = Vector3(1.0, 1.5, -3.0)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.5, 3.0, 1.0)
	col.shape = box
	wall.add_child(col)
	test_root.add_child(wall)

	await tree.physics_frame
	await tree.physics_frame

	var space_state: PhysicsDirectSpaceState3D = test_root.get_world_3d().direct_space_state
	check.call(space_state != null, "PhysicsDirectSpaceState3D is available")
	if space_state != null:
		var avoider := ObstacleAvoider.new()
		var origin := Vector3(0.0, 0.0, 0.0)
		var desired := Vector3(0.0, 0.0, -1.0)

		# Clear direction (+Z) should pass through unchanged
		var clear_dir: Vector3 = avoider.compute_avoidance_dir(space_state, origin, Vector3(0.0, 0.0, 1.0), [], 5.0)
		check.call(clear_dir.dot(Vector3(0.0, 0.0, 1.0)) > 0.99, "Unobstructed direction returns desired_dir unchanged")

		# Blocked direction (-Z, wall offset to +X) should steer away (toward -X)
		var avoid_dir: Vector3 = avoider.compute_avoidance_dir(space_state, origin, desired, [], 5.0)
		check.call(absf(avoid_dir.y) < 0.001, "Avoidance direction stays horizontal")
		check.call(is_equal_approx(avoid_dir.length(), 1.0), "Avoidance direction is normalized")
		check.call(avoid_dir.dot(desired) < 0.95, "Avoidance direction deflects away from obstacle (dot=%.3f)" % avoid_dir.dot(desired))
		check.call(avoid_dir.x < -0.1, "Avoidance direction steers left (-X) around right-offset obstacle (x=%.3f)" % avoid_dir.x)

		# Excluding the wall RID should treat path as clear
		var excluded_dir: Vector3 = avoider.compute_avoidance_dir(space_state, origin, desired, [wall.get_rid()], 5.0)
		check.call(excluded_dir.dot(desired) > 0.99, "Excluding obstacle RID restores clear desired_dir")

	test_root.queue_free()
	await tree.process_frame


func test_industrial_ruins_map_exposes_navigation(check: Callable) -> void:
	var map := _instantiate_map()
	check.call(map != null, "IndustrialRuinsMap.tscn instantiates")
	if map == null:
		return

	var nav_graph: TacticalNavGraph = map.get_nav_graph()
	check.call(nav_graph != null, "IndustrialRuinsMap.get_nav_graph() returns TacticalNavGraph")
	if nav_graph != null:
		check.call(nav_graph.get_waypoint_count() >= 30, "Map TacticalNavGraph is populated with waypoints")
		var path: PackedVector3Array = nav_graph.compute_path(
			map.get_base_spawn_transform(0).origin,
			(map.get_plant_transforms()["C"] as Transform3D).origin
		)
		check.call(path.size() >= 3, "Map TacticalNavGraph computes valid path from Friendly Spawn to Plant C")

	var nav_region: NavigationRegion3D = map.get_navigation_region()
	check.call(nav_region != null, "IndustrialRuinsMap.get_navigation_region() returns NavigationRegion3D")
	if nav_region != null:
		var nav_mesh: NavigationMesh = nav_region.navigation_mesh
		check.call(nav_mesh != null, "NavigationRegion3D has NavigationMesh resource")
		if nav_mesh != null:
			check.call(nav_mesh.agent_radius >= 1.2 and nav_mesh.agent_radius <= 1.8, "NavigationMesh agent_radius ~1.4m (got %.2f)" % nav_mesh.agent_radius)
			check.call(nav_mesh.agent_height >= 2.5 and nav_mesh.agent_height <= 3.5, "NavigationMesh agent_height ~3.0m (got %.2f)" % nav_mesh.agent_height)
			check.call(nav_mesh.agent_max_slope >= 30.0 and nav_mesh.agent_max_slope <= 40.0, "NavigationMesh agent_max_slope ~35 deg (got %.1f)" % nav_mesh.agent_max_slope)

	map.free()
