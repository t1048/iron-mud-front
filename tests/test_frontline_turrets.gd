extends RefCounted

const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"
const TURRET_SCENE_PATH := "res://scenes/battlefield/DefenseTurret.tscn"


class FakeATTarget extends Node3D:
	var team_id: int = 1
	var destroyed: bool = false

	func _ready() -> void:
		add_to_group("mechs")

	func is_destroyed() -> bool:
		return destroyed


func test_vertical_frontline_layout_and_turret_density(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.process_frame

	var bounds: Dictionary = map.get_map_bounds()
	var min_xz: Vector2 = bounds["min_xz"]
	var max_xz: Vector2 = bounds["max_xz"]
	var width_x: float = max_xz.x - min_xz.x
	var length_z: float = max_xz.y - min_xz.y
	check.call(length_z > width_x * 2.0, "Map is vertical frontline (length %.0fm > 2x width %.0fm)" % [length_z, width_x])

	var f_core_z: float = map.get_core_transform(0).origin.z
	var f_spawn_z: float = map.get_base_spawn_transform(0).origin.z
	var plants: Dictionary = map.get_plant_transforms()
	var plant_a_z: float = (plants["A"] as Transform3D).origin.z
	var plant_b_z: float = (plants["B"] as Transform3D).origin.z
	var plant_c_z: float = (plants["C"] as Transform3D).origin.z
	var e_spawn_z: float = map.get_base_spawn_transform(1).origin.z
	var e_core_z: float = map.get_core_transform(1).origin.z

	check.call(
		f_core_z > f_spawn_z and f_spawn_z > plant_a_z and plant_a_z > plant_b_z and plant_b_z > plant_c_z and plant_c_z > e_spawn_z and e_spawn_z > e_core_z,
		"Frontline Z progression holds: FriendlyCore > Spawn > PlantA > PlantB > PlantC > EnemySpawn > EnemyCore"
	)

	var friendly_turrets: Array[DefenseTurret] = map.get_defense_turrets(0)
	var enemy_turrets: Array[DefenseTurret] = map.get_defense_turrets(1)
	check.call(friendly_turrets.size() == 2, "Friendly side has exactly 2 core-gate defense turrets (got %d)" % friendly_turrets.size())
	check.call(enemy_turrets.size() == 2, "Enemy side has exactly 2 core-gate defense turrets (got %d)" % enemy_turrets.size())

	var all_turrets: Array[DefenseTurret] = []
	all_turrets.append_array(friendly_turrets)
	all_turrets.append_array(enemy_turrets)
	check.call(all_turrets.size() == 4, "Map has exactly 4 total defense turrets (got %d)" % all_turrets.size())

	for turret in all_turrets:
		check.call(turret.is_in_group("defense_turret"), "%s is in defense_turret group" % turret.name)
		check.call(turret.is_in_group("lockable_target"), "%s is in lockable_target group" % turret.name)
		check.call(turret.is_operational(), "%s starts operational" % turret.name)
		check.call(turret.turret_tier == "heavy_cannon", "%s uses heavy_cannon tier (got %s)" % [turret.name, turret.turret_tier])
		var team_core_pos: Vector3 = map.get_core_transform(turret.team_id).origin
		var dist_to_core_xz: float = Vector2(turret.position.x, turret.position.z).distance_to(Vector2(team_core_pos.x, team_core_pos.z))
		check.call(dist_to_core_xz >= 12.0 and dist_to_core_xz <= 24.0, "%s is positioned near core fortress gate (dist_to_core=%.1fm)" % [turret.name, dist_to_core_xz])

	map.queue_free()
	await tree.process_frame


func test_turret_detection_tracking_and_firing(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(TURRET_SCENE_PATH) as PackedScene
	check.call(packed != null, "DefenseTurret.tscn loads")
	if packed == null:
		return

	var arena := Node3D.new()
	arena.name = "TurretFireTestArena"
	tree.root.add_child(arena)

	var turret := packed.instantiate() as DefenseTurret
	turret.team_id = 0
	turret.turret_tier = "autocannon"
	turret.detection_range = 50.0
	turret.fire_interval = 0.25
	turret.turn_speed_deg = 360.0
	turret.require_line_of_sight = false
	arena.add_child(turret)
	turret.global_position = Vector3.ZERO

	# Friendly target should be ignored
	var friendly := FakeATTarget.new()
	friendly.team_id = 0
	arena.add_child(friendly)
	friendly.global_position = Vector3(0.0, 0.0, -15.0)

	check.call(turret.find_best_target() == null, "Turret ignores same-team AT")

	# Hostile target in front-right quadrant
	var hostile := FakeATTarget.new()
	hostile.team_id = 1
	arena.add_child(hostile)
	hostile.global_position = Vector3(12.0, 0.0, -24.0)

	var fired_count := [0]
	turret.turret_fired.connect(func(_t: DefenseTurret, _target: Node3D) -> void:
		fired_count[0] = int(fired_count[0]) + 1
	)

	var found: Node3D = turret.find_best_target()
	check.call(found == hostile, "Turret acquires hostile AT within detection_range")

	# Step turret to rotate and fire
	for _i in range(20):
		turret.step_turret(0.05)

	check.call(int(fired_count[0]) >= 1, "Turret rotates toward hostile AT and fires BallisticProjectile (shots=%d)" % int(fired_count[0]))

	# Clean up any spawned projectiles in root
	for child in tree.root.get_children():
		if child is BallisticProjectile:
			child.queue_free()
	arena.queue_free()
	await tree.process_frame


func test_turret_destruction_and_75s_auto_rebuild(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(TURRET_SCENE_PATH) as PackedScene
	check.call(packed != null, "DefenseTurret.tscn loads for rebuild test")
	if packed == null:
		return

	var arena := Node3D.new()
	tree.root.add_child(arena)

	var turret := packed.instantiate() as DefenseTurret
	turret.team_id = 1
	turret.max_hp = 300.0
	arena.add_child(turret)

	check.call(is_equal_approx(turret.rebuild_duration, 75.0), "Default rebuild_duration is 75.0s")
	check.call(turret.is_operational(), "Turret starts operational")

	var destroyed_sig := [false]
	var rebuilt_sig := [false]
	turret.turret_destroyed.connect(func(_t: DefenseTurret, _attacker: Node) -> void:
		destroyed_sig[0] = true
	)
	turret.turret_rebuilt.connect(func(_t: DefenseTurret) -> void:
		rebuilt_sig[0] = true
	)

	var dealt1: float = turret.take_damage(120.0, null)
	check.call(is_equal_approx(dealt1, 120.0) and turret.is_operational(), "Partial damage leaves turret operational")

	var dealt2: float = turret.take_damage(250.0, null)
	check.call(is_equal_approx(dealt2, 180.0), "Lethal damage clamps to remaining HP")
	check.call(not turret.is_operational(), "Destroyed turret reports is_operational() == false")
	check.call(bool(destroyed_sig[0]), "turret_destroyed signal emitted")
	check.call(is_equal_approx(turret.get_rebuild_remaining(), 75.0), "Rebuild timer initializes to 75.0s")

	# Advance 74.0 seconds -> still offline
	turret.step_turret(74.0)
	check.call(not turret.is_operational(), "Turret remains offline at 74.0s (< 75.0s)")
	check.call(not bool(rebuilt_sig[0]), "turret_rebuilt not emitted before 75.0s")

	# Advance remaining 1.2 seconds -> auto-rebuilds to full HP
	turret.step_turret(1.2)
	check.call(turret.is_operational(), "Turret auto-rebuilds and becomes operational at 75.0s")
	check.call(bool(rebuilt_sig[0]), "turret_rebuilt signal emitted")
	check.call(is_equal_approx(turret.current_hp, turret.max_hp), "Rebuilt turret restores full HP")

	arena.queue_free()
	await tree.process_frame
