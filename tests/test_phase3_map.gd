extends RefCounted

const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"


func _instantiate_map() -> IndustrialRuinsMap:
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	if packed == null:
		return null
	return packed.instantiate() as IndustrialRuinsMap


func test_map_instantiates_and_environment(check: Callable) -> void:
	var map := _instantiate_map()
	check.call(map != null, "IndustrialRuinsMap.tscn instantiates as IndustrialRuinsMap")
	if map == null:
		return

	var world_env := map.get_node_or_null("WorldEnvironment") as WorldEnvironment
	check.call(world_env != null, "Map has WorldEnvironment")
	if world_env != null:
		check.call(world_env.environment != null, "WorldEnvironment has Environment resource")
		if world_env.environment != null:
			check.call(world_env.environment.fog_enabled, "WorldEnvironment fog_enabled is true")
			check.call(world_env.environment.fog_density > 0.0, "WorldEnvironment fog_density > 0")

	var sun := map.get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	check.call(sun != null, "Map has DirectionalLight3D")
	if sun != null:
		check.call(sun.shadow_enabled, "DirectionalLight3D has shadow_enabled")

	map.free()


func test_map_bounds_ground_and_perimeter(check: Callable) -> void:
	var map := _instantiate_map()
	check.call(map != null, "IndustrialRuinsMap instantiates")
	if map == null:
		return

	var bounds: Dictionary = map.get_map_bounds()
	check.call(bounds.has("min_xz") and bounds.has("max_xz"), "get_map_bounds returns min_xz and max_xz")
	var min_xz: Vector2 = bounds.get("min_xz", Vector2.ZERO)
	var max_xz: Vector2 = bounds.get("max_xz", Vector2.ZERO)
	check.call(is_equal_approx(min_xz.x, -92.0) and is_equal_approx(min_xz.y, -184.0), "min_xz is (-92, -184)")
	check.call(is_equal_approx(max_xz.x, 50.0) and is_equal_approx(max_xz.y, 184.0), "max_xz is (50, 184)")

	var ground := map.get_node_or_null("Ground") as StaticBody3D
	var ground_north := map.get_node_or_null("GroundNorth") as StaticBody3D
	check.call(ground != null and ground_north != null, "Map has bent Ground and GroundNorth StaticBody3D segments")
	if ground != null:
		var col := ground.get_node_or_null("CollisionShape3D") as CollisionShape3D
		check.call(col != null and col.shape is BoxShape3D, "Ground has BoxShape3D collision")
		if col != null and col.shape is BoxShape3D:
			var size: Vector3 = (col.shape as BoxShape3D).size
			check.call(size.x >= 90.0 and size.z >= 180.0, "Ground half-segment spans at least 90m x 180m")

	for wall_name in ["WallNorth", "WallSouth", "WallEast", "WallEastNorth", "WallWest", "WallWestNorth"]:
		var wall := map.get_node_or_null("Perimeter/" + wall_name) as StaticBody3D
		check.call(wall != null, "Perimeter has " + wall_name)

	map.free()


func test_bases_spawns_cores_and_supply_zones(check: Callable) -> void:
	var map := _instantiate_map()
	check.call(map != null, "IndustrialRuinsMap instantiates")
	if map == null:
		return

	var friendly_spawn: Transform3D = map.get_base_spawn_transform(0)
	var enemy_spawn: Transform3D = map.get_base_spawn_transform(1)
	check.call(friendly_spawn.origin.z > 120.0 and friendly_spawn.origin.z < 170.0, "FriendlyBaseSpawn is in South base (Z ~ +142)")
	check.call(enemy_spawn.origin.z < -120.0 and enemy_spawn.origin.z > -170.0, "EnemyBaseSpawn is in North base (Z ~ -142)")

	var friendly_core: Transform3D = map.get_core_transform(0)
	var enemy_core: Transform3D = map.get_core_transform(1)
	check.call(friendly_core.origin.z > friendly_spawn.origin.z, "FriendlyCoreAnchor is behind FriendlyBaseSpawn")
	check.call(enemy_core.origin.z < enemy_spawn.origin.z, "EnemyCoreAnchor is behind EnemyBaseSpawn")

	var zones: Array[Node] = map.get_supply_repair_zones()
	check.call(zones.size() == 2, "Map has 2 SupplyRepairZone instances (friendly + enemy)")

	var friendly_zone: Node = map.get_primary_supply_zone(0)
	var enemy_zone: Node = map.get_primary_supply_zone(1)
	check.call(friendly_zone != null and int(friendly_zone.get("team_id")) == 0, "Friendly supply zone has team_id 0")
	check.call(enemy_zone != null and int(enemy_zone.get("team_id")) == 1, "Enemy supply zone has team_id 1")
	check.call(friendly_zone != enemy_zone, "Friendly and Enemy supply zones are distinct nodes")

	map.free()


func test_three_lanes_plant_anchors_and_overpass_ramps(check: Callable) -> void:
	var map := _instantiate_map()
	check.call(map != null, "IndustrialRuinsMap instantiates")
	if map == null:
		return

	var plants: Dictionary = map.get_plant_transforms()
	check.call(plants.has("A") and plants.has("B") and plants.has("C"), "get_plant_transforms returns A, B, C")

	var pos_a: Vector3 = (plants["A"] as Transform3D).origin
	var pos_b: Vector3 = (plants["B"] as Transform3D).origin
	var pos_c: Vector3 = (plants["C"] as Transform3D).origin
	var f_spawn_pos: Vector3 = map.get_base_spawn_transform(0).origin
	var e_spawn_pos: Vector3 = map.get_base_spawn_transform(1).origin

	check.call(pos_a.z >= 65.0 and pos_a.z <= 85.0, "Plant A is on Friendly Frontline (Z ~ +73.4)")
	check.call(absf(pos_b.x) < 5.0 and absf(pos_b.z) < 5.0, "Plant B is in Center Contested Square (X ~ 0, Z ~ 0)")
	check.call(pos_c.z <= -65.0 and pos_c.z >= -85.0, "Plant C is on Enemy Frontline (Z ~ -73.4)")
	check.call(pos_a.z > pos_b.z and pos_b.z > pos_c.z, "Frontline order along Z: Plant A > Plant B > Plant C")

	# Verify expanded objective spacing (~70-85m) and 30-deg bend at Plant B
	var d_spawn_a: float = Vector2(f_spawn_pos.x, f_spawn_pos.z).distance_to(Vector2(pos_a.x, pos_a.z))
	var d_a_b: float = Vector2(pos_a.x, pos_a.z).distance_to(Vector2(pos_b.x, pos_b.z))
	var d_b_c: float = Vector2(pos_b.x, pos_b.z).distance_to(Vector2(pos_c.x, pos_c.z))
	var d_c_spawn: float = Vector2(pos_c.x, pos_c.z).distance_to(Vector2(e_spawn_pos.x, e_spawn_pos.z))
	check.call(d_spawn_a >= 68.0 and d_spawn_a <= 85.0, "FriendlyBaseSpawn <-> Plant A distance in 70-85m range (%.1fm)" % d_spawn_a)
	check.call(d_a_b >= 70.0 and d_a_b <= 85.0, "Plant A <-> Plant B distance in 70-85m range (%.1fm)" % d_a_b)
	check.call(d_b_c >= 70.0 and d_b_c <= 85.0, "Plant B <-> Plant C distance in 70-85m range (%.1fm)" % d_b_c)
	check.call(d_c_spawn >= 68.0 and d_c_spawn <= 85.0, "Plant C <-> EnemyBaseSpawn distance in 70-85m range (%.1fm)" % d_c_spawn)
	check.call(absf(d_spawn_a - d_c_spawn) < 0.5 and absf(d_a_b - d_b_c) < 0.5, "Bent map objective distances are symmetric")

	var v_ab := Vector2(pos_b.x - pos_a.x, pos_b.z - pos_a.z).normalized()
	var v_bc := Vector2(pos_c.x - pos_b.x, pos_c.z - pos_b.z).normalized()
	var bend_deg: float = rad_to_deg(acos(clampf(v_ab.dot(v_bc), -1.0, 1.0)))
	check.call(absf(bend_deg - 30.0) < 1.0, "Frontline bends ~30 deg at Plant B (got %.2f deg)" % bend_deg)

	var deck := map.get_node_or_null("EastLane/OverpassDeck") as StaticBody3D
	check.call(deck != null, "EastLane has OverpassDeck")

	for ramp_name in ["RampSouth", "RampNorth"]:
		var ramp := map.get_node_or_null("EastLane/" + ramp_name) as StaticBody3D
		check.call(ramp != null, "EastLane has " + ramp_name)
		if ramp != null:
			var up_normal: Vector3 = ramp.transform.basis.y.normalized()
			var slope_deg: float = rad_to_deg(acos(clampf(up_normal.dot(Vector3.UP), -1.0, 1.0)))
			check.call(slope_deg > 5.0 and slope_deg <= 20.0, "%s slope (%.1f deg) is gentle (<= 20 deg)" % [ramp_name, slope_deg])

	map.free()


func test_minimap_obstacles_footprints(check: Callable) -> void:
	var map := _instantiate_map()
	check.call(map != null, "IndustrialRuinsMap instantiates")
	if map == null:
		return

	var obstacles: Array[Rect2] = map.get_minimap_obstacles()
	check.call(obstacles.size() >= 20, "get_minimap_obstacles returns major structures (>= 20), got %d" % obstacles.size())

	var bounds: Dictionary = map.get_map_bounds()
	var min_xz: Vector2 = bounds["min_xz"]
	var max_xz: Vector2 = bounds["max_xz"]
	var all_valid := true
	for rect in obstacles:
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			all_valid = false
			break
		if rect.position.x < min_xz.x - 1.0 or rect.end.x > max_xz.x + 1.0:
			all_valid = false
			break
		if rect.position.y < min_xz.y - 1.0 or rect.end.y > max_xz.y + 1.0:
			all_valid = false
			break
	check.call(all_valid, "All minimap obstacle footprints have positive area and lie within map bounds")

	map.free()
