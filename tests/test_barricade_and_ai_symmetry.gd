extends RefCounted

const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"
const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const HEAVY_PRESET_PATH := "res://data/mechs/heavy_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const CORE_SCENE_PATH := "res://scenes/battlefield/BaseCore.tscn"


func _create_arena() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := Node3D.new()
	arena.name = "BarricadeAISymmetryTestArena"

	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(260.0, 2.0, 260.0)
	col.shape = box
	col.position = Vector3(0.0, -1.0, 0.0)
	ground.add_child(col)
	arena.add_child(ground)

	if tree != null and tree.root != null:
		tree.root.add_child(arena)
	return arena


func _spawn_mech(arena: Node3D, scene_path: String, preset_path: String, team_id: int, pos: Vector3) -> MechBase:
	var packed := ResourceLoader.load(scene_path) as PackedScene
	if packed == null:
		return null
	var mech := packed.instantiate() as MechBase
	if mech == null:
		return null
	mech.team_id = team_id
	arena.add_child(mech)
	mech.global_position = pos
	var preset := ResourceLoader.load(preset_path) as MechPresetData
	if preset != null:
		mech.apply_preset(preset)
	return mech


func test_barricades_have_durability_destroy_and_reset(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.process_frame

	var barricades: Array[DestructibleBarricade] = map.get_destructible_barricades()
	check.call(barricades.size() == 4, "IndustrialRuinsMap has 4 DestructibleBarricade nodes (got %d)" % barricades.size())

	if not barricades.is_empty():
		var bar: DestructibleBarricade = barricades[0]
		check.call(bar.max_hp > 0.0 and is_equal_approx(bar.current_hp, bar.max_hp), "Barricade initializes with full HP")
		check.call(bar.is_intact(), "Barricade starts intact")

		var destroyed_flag := [false]
		bar.barricade_destroyed.connect(func(_b: Node) -> void:
			destroyed_flag[0] = true
		)

		var dealt1: float = bar.receive_hit(bar.max_hp * 0.6)
		check.call(dealt1 > 0.0 and bar.is_intact(), "Partial damage reduces HP while keeping barricade intact")

		bar.receive_hit(bar.max_hp)
		check.call(not bar.is_intact() and bar.is_destroyed, "Lethal damage destroys barricade")
		check.call(bool(destroyed_flag[0]), "barricade_destroyed signal emitted")

		var col := bar.get_node_or_null("CollisionShape3D") as CollisionShape3D
		var mesh := bar.get_node_or_null("MeshInstance3D") as MeshInstance3D
		check.call(col != null and col.disabled, "Destroyed barricade disables CollisionShape3D so ATs can pass")
		check.call(mesh != null and not mesh.visible, "Destroyed barricade hides MeshInstance3D")

		map.reset_barricades()
		check.call(bar.is_intact() and is_equal_approx(bar.current_hp, bar.max_hp), "reset_barricades restores HP and intact state")
		check.call(col != null and not col.disabled, "reset_barricades re-enables CollisionShape3D")
		check.call(mesh != null and mesh.visible, "reset_barricades restores MeshInstance3D visibility")

	map.queue_free()
	await tree.process_frame


func test_obstacle_avoider_detects_barricade_and_ignores_ramp(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena()

	# 1. Low sandbag barricade (height 1.8m) directly ahead
	var bar := DestructibleBarricade.new()
	bar.position = Vector3(0.5, 0.9, -3.0)
	var bcol := CollisionShape3D.new()
	var bbox := BoxShape3D.new()
	bbox.size = Vector3(8.0, 1.8, 1.6)
	bcol.shape = bbox
	bar.add_child(bcol)
	arena.add_child(bar)

	# 2. Gentle 14-deg overpass ramp in opposite direction (+Z)
	var ramp := StaticBody3D.new()
	ramp.transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-14.0)), Vector3(0.0, 1.1, 4.0))
	var rcol := CollisionShape3D.new()
	var rbox := BoxShape3D.new()
	rbox.size = Vector3(12.0, 0.8, 16.0)
	rcol.shape = rbox
	ramp.add_child(rcol)
	arena.add_child(ramp)

	await tree.physics_frame
	await tree.physics_frame

	var space_state: PhysicsDirectSpaceState3D = arena.get_world_3d().direct_space_state
	var avoider := ObstacleAvoider.new()

	var avoid_bar: Vector3 = avoider.compute_avoidance_dir(space_state, Vector3.ZERO, Vector3(0.0, 0.0, -1.0), [], 5.0)
	check.call(avoid_bar.dot(Vector3(0.0, 0.0, -1.0)) < 0.9, "ObstacleAvoider detects 1.8m barricade from ground-level origin and steers around it")

	var climb_ramp: Vector3 = avoider.compute_avoidance_dir(space_state, Vector3.ZERO, Vector3(0.0, 0.0, 1.0), [], 5.0)
	check.call(climb_ramp.dot(Vector3(0.0, 0.0, 1.0)) > 0.98, "ObstacleAvoider ignores walkable 14-deg ramp surface instead of steering off bridge")

	arena.queue_free()
	await tree.process_frame


func test_nav_graph_overpass_elevation_and_no_off_bridge_shortcuts(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "IndustrialRuinsMap.tscn loads")
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.process_frame

	var graph: TacticalNavGraph = map.get_nav_graph()
	check.call(graph != null and graph.get_waypoint_count() >= 30, "Industrial frontline nav graph has >= 30 waypoints")
	if graph != null:
		var overpass_id: int = graph.get_waypoint_id_by_name("east_overpass_center")
		check.call(overpass_id >= 0, "Nav graph defines east_overpass_center waypoint")
		if overpass_id >= 0:
			var op_pos: Vector3 = graph.get_waypoint_position(overpass_id)
			check.call(op_pos.y >= 3.0, "east_overpass_center is at deck height Y >= 3.0 (got %.2f)" % op_pos.y)

		# Path from bridge center to Plant B must descend a ramp rather than jumping sideways off the bridge
		var bridge_to_b: PackedVector3Array = graph.compute_path(Vector3(32.0, 3.5, 0.0), Vector3(0.0, 0.0, 0.0))
		var descends_via_ramp: bool = false
		for pt in bridge_to_b:
			if absf(pt.z) >= 30.0 and pt.y <= 0.5:
				descends_via_ramp = true
				break
		check.call(descends_via_ramp, "Path from OverpassDeck to Plant B exits via ramp (|Z| >= 30) instead of dropping off side")

	map.queue_free()
	await tree.process_frame


func test_friendly_and_enemy_ai_advance_symmetrically(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena()

	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var f_core := core_packed.instantiate() as BaseCore
	f_core.team_id = 0
	arena.add_child(f_core)
	f_core.global_position = Vector3(0.0, 0.0, 98.0)

	var e_core := core_packed.instantiate() as BaseCore
	e_core.team_id = 1
	arena.add_child(e_core)
	e_core.global_position = Vector3(0.0, 0.0, -98.0)

	var plant_packed := ResourceLoader.load(PLANT_SCENE_PATH) as PackedScene
	var plant_a := plant_packed.instantiate() as RelayPlant
	plant_a.plant_id = "A"
	plant_a.owner_team = -1
	arena.add_child(plant_a)
	plant_a.global_position = Vector3(-6.0, 0.0, 44.0)

	var plant_b := plant_packed.instantiate() as RelayPlant
	plant_b.plant_id = "B"
	plant_b.owner_team = -1
	arena.add_child(plant_b)
	plant_b.global_position = Vector3(0.0, 0.0, 0.0)

	var plant_c := plant_packed.instantiate() as RelayPlant
	plant_c.plant_id = "C"
	plant_c.owner_team = -1
	arena.add_child(plant_c)
	plant_c.global_position = Vector3(6.0, 0.0, -44.0)

	var f_heavy := _spawn_mech(arena, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, 0, Vector3(0.0, 0.2, 86.0))
	var e_heavy := _spawn_mech(arena, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, 1, Vector3(0.0, 0.2, -86.0))

	var f_ai := MechAIController.new()
	f_ai.auto_step_in_physics = false
	f_ai.decision_interval = 0.05
	f_ai.bind_mech(f_heavy, "heavy", "ALLY-4")
	arena.add_child(f_ai)

	var e_ai := MechAIController.new()
	e_ai.auto_step_in_physics = false
	e_ai.decision_interval = 0.05
	e_ai.bind_mech(e_heavy, "heavy", "ENEMY-3")
	arena.add_child(e_ai)

	var bb_f := AIBlackboard.new()
	bb_f.team_id = 0
	bb_f.friendly_core = f_core
	bb_f.enemy_core = e_core
	bb_f.plants = [plant_a, plant_b, plant_c]
	bb_f.friendly_mechs = [f_heavy]
	bb_f.enemy_mechs = [e_heavy]

	var bb_e := AIBlackboard.new()
	bb_e.team_id = 1
	bb_e.friendly_core = e_core
	bb_e.enemy_core = f_core
	bb_e.plants = [plant_a, plant_b, plant_c]
	bb_e.friendly_mechs = [e_heavy]
	bb_e.enemy_mechs = [f_heavy]

	await tree.physics_frame

	var f_start_z: float = f_heavy.global_position.z
	var e_start_z: float = e_heavy.global_position.z
	for _i in range(30):
		f_ai.step_ai(0.05, bb_f)
		e_ai.step_ai(0.05, bb_e)

	var f_progress: float = f_start_z - f_heavy.global_position.z
	var e_progress: float = e_heavy.global_position.z - e_start_z

	check.call(f_ai.get_current_goal() == e_ai.get_current_goal(), "Friendly and Enemy Heavy AI choose identical tactical goal (%s vs %s)" % [f_ai.get_current_goal(), e_ai.get_current_goal()])
	check.call(f_progress > 2.0, "Friendly Heavy advances out of base toward frontline (dz=%.2f)" % f_progress)
	check.call(e_progress > 2.0, "Enemy Heavy advances out of base toward frontline (dz=%.2f)" % e_progress)
	check.call(absf(f_progress - e_progress) < 1.5, "Friendly and Enemy Heavy advance symmetrically (%.2f vs %.2f)" % [f_progress, e_progress])

	arena.queue_free()
	await tree.process_frame
