extends RefCounted

const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"
const CAMERA_RIG_SCENE_PATH := "res://scenes/ui/TpsCameraRig.tscn"
const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"


func _raycast(space_state: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	return space_state.intersect_ray(query)


func test_core_fortress_turrets_and_elevated_cores(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.process_frame

	# a) Exactly 2 DefenseTurret nodes per team (4 total), heavy_cannon tier, near fortress gates
	var friendly_turrets: Array[DefenseTurret] = map.get_defense_turrets(0)
	var enemy_turrets: Array[DefenseTurret] = map.get_defense_turrets(1)
	check.call(friendly_turrets.size() == 2, "Friendly team has exactly 2 DefenseTurret nodes (got %d)" % friendly_turrets.size())
	check.call(enemy_turrets.size() == 2, "Enemy team has exactly 2 DefenseTurret nodes (got %d)" % enemy_turrets.size())

	var f_fort_tf: Transform3D = (map.get_node("Bases/FriendlyCoreFortress") as Node3D).global_transform
	var f_has_w := false
	var f_has_e := false
	for t in friendly_turrets:
		check.call(t.turret_tier == "heavy_cannon", "Friendly turret %s is heavy_cannon" % t.name)
		var local_p: Vector3 = f_fort_tf.affine_inverse() * t.global_position
		check.call(local_p.z >= -12.0 and local_p.z <= 6.0, "Friendly turret %s near fortress front/flank (local_z=%.1f)" % [t.name, local_p.z])
		if local_p.x < -10.0:
			f_has_w = true
		elif local_p.x > 10.0:
			f_has_e = true
	check.call(f_has_w and f_has_e, "Friendly turrets flank both West and East fortress approaches")

	var e_fort_tf: Transform3D = (map.get_node("Bases/EnemyCoreFortress") as Node3D).global_transform
	var e_has_w := false
	var e_has_e := false
	for t in enemy_turrets:
		check.call(t.turret_tier == "heavy_cannon", "Enemy turret %s is heavy_cannon" % t.name)
		var local_p: Vector3 = e_fort_tf.affine_inverse() * t.global_position
		check.call(local_p.z >= -6.0 and local_p.z <= 12.0, "Enemy turret %s near fortress front/flank (local_z=%.1f)" % [t.name, local_p.z])
		if local_p.x < -10.0:
			e_has_w = true
		elif local_p.x > 10.0:
			e_has_e = true
	check.call(e_has_w and e_has_e, "Enemy turrets flank both West and East fortress approaches")

	# b) Both BaseCore nodes are elevated on pedestals (position.y >= 4.0)
	var f_core: BaseCore = map.get_base_core(0)
	var e_core: BaseCore = map.get_base_core(1)
	check.call(f_core != null and e_core != null, "Both FriendlyBaseCore and EnemyBaseCore exist")
	if f_core != null and e_core != null:
		check.call(f_core.position.y >= 4.0, "FriendlyBaseCore is elevated on pedestal (Y=%.2f >= 4.0)" % f_core.position.y)
		check.call(e_core.position.y >= 4.0, "EnemyBaseCore is elevated on pedestal (Y=%.2f >= 4.0)" % e_core.position.y)
		check.call(map.get_core_transform(0).origin.y >= 4.0, "Friendly core anchor transform Y >= 4.0")
		check.call(map.get_core_transform(1).origin.y >= 4.0, "Enemy core anchor transform Y >= 4.0")

	map.queue_free()
	await tree.process_frame


func test_core_fortress_physics_raycast_blocking_and_interior_los(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads for physics raycast test")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.physics_frame
	await tree.physics_frame

	var space_state: PhysicsDirectSpaceState3D = map.get_world_3d().direct_space_state
	check.call(space_state != null, "PhysicsDirectSpaceState3D is available")
	if space_state == null:
		map.queue_free()
		await tree.process_frame
		return

	for team_id in [0, 1]:
		var core: BaseCore = map.get_base_core(team_id)
		var label: String = "Friendly" if team_id == 0 else "Enemy"
		var fort_node := map.get_node_or_null("Bases/%sCoreFortress" % label) as Node3D
		check.call(core != null and fort_node != null, "%s BaseCore and CoreFortress exist for raycast checks" % label)
		if core == null or fort_node == null:
			continue

		var fort_tf: Transform3D = fort_node.global_transform
		var front_z: float = -1.0 if team_id == 0 else 1.0
		var core_aim: Vector3 = core.global_position + Vector3(0.0, 2.75, 0.0)

		# c1) Long range from center gate (28m in front of fortress) -> MUST be blocked by fortress front wall
		var from_gate: Vector3 = fort_tf * Vector3(0.0, 2.5, front_z * 28.0)
		var hit_gate: Dictionary = _raycast(space_state, from_gate, core_aim)
		check.call(
			not hit_gate.is_empty() and hit_gate.get("collider") != core,
			"%s core LOS from center gate is BLOCKED by fortress wall (hit=%s)" % [label, str(hit_gate.get("collider"))]
		)

		# c2) Long range from mid-field (Plant B at 0,3,0) -> MUST be blocked
		var from_mid := Vector3(0.0, 3.0, 0.0)
		var hit_mid: Dictionary = _raycast(space_state, from_mid, core_aim)
		check.call(
			not hit_mid.is_empty() and hit_mid.get("collider") != core,
			"%s core LOS from mid-field Z=0 is BLOCKED (hit=%s)" % [label, str(hit_mid.get("collider"))]
		)

		# c3) Directly overhead (top-attack / Javelin angle) -> MUST be blocked by solid roof/dome
		var from_overhead: Vector3 = fort_tf * Vector3(0.0, 45.0, 0.0)
		var hit_overhead: Dictionary = _raycast(space_state, from_overhead, core_aim)
		check.call(
			not hit_overhead.is_empty() and hit_overhead.get("collider") != core,
			"%s core LOS from directly overhead (top-attack) is BLOCKED by fortress roof (hit=%s)" % [label, str(hit_overhead.get("collider"))]
		)

		# c4) Angled top-attack from outside -> MUST be blocked by roof/walls
		var from_angled_top: Vector3 = fort_tf * Vector3(12.0, 35.0, front_z * 16.0)
		var hit_angled: Dictionary = _raycast(space_state, from_angled_top, core_aim)
		check.call(
			not hit_angled.is_empty() and hit_angled.get("collider") != core,
			"%s core LOS from angled top-attack is BLOCKED (hit=%s)" % [label, str(hit_angled.get("collider"))]
		)

		# c5) From outside West/East gate (local X = -18, Y = 2.5) -> MUST be blocked by gate lintel
		var from_outside_west: Vector3 = fort_tf * Vector3(-18.0, 2.5, 0.0)
		var hit_out_w: Dictionary = _raycast(space_state, from_outside_west, core_aim)
		check.call(
			not hit_out_w.is_empty() and hit_out_w.get("collider") != core,
			"%s core LOS from outside West gate is BLOCKED by upper lintel (hit=%s)" % [label, str(hit_out_w.get("collider"))]
		)

		# d) From inside the cylindrical fortress (entered via West/East gates) looking upward -> MUST HIT core
		var interior_origins: Array[Vector3] = [
			fort_tf * Vector3(-6.8, 2.2, 0.0),
			fort_tf * Vector3(6.8, 2.2, 0.0),
			fort_tf * Vector3(0.0, 2.2, front_z * 6.8),
		]
		for origin in interior_origins:
			var hit_inside: Dictionary = _raycast(space_state, origin, core_aim)
			check.call(
				not hit_inside.is_empty() and hit_inside.get("collider") == core,
				"%s core LOS from interior %s looking upward HITS BaseCore (hit=%s)" % [label, str(origin), str(hit_inside.get("collider"))]
			)

	map.queue_free()
	await tree.process_frame


func test_camera_and_mech_upward_pitch_limits(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree

	# e1) TpsCameraRig.max_pitch_deg >= 55.0
	var rig_packed := ResourceLoader.load(CAMERA_RIG_SCENE_PATH) as PackedScene
	check.call(rig_packed != null, "TpsCameraRig.tscn loads")
	if rig_packed != null:
		var rig := rig_packed.instantiate() as TpsCameraRig
		tree.root.add_child(rig)
		await tree.process_frame
		check.call(rig.max_pitch_deg >= 55.0, "TpsCameraRig.max_pitch_deg >= 55.0 (got %.1f)" % rig.max_pitch_deg)
		rig.apply_look_delta(0.0, 100.0)
		var clamped_deg: float = rad_to_deg(rig.get_aim_pitch())
		check.call(clamped_deg >= 55.0, "TpsCameraRig allows upward pitch >= 55 deg (got %.1f)" % clamped_deg)
		rig.queue_free()
		await tree.process_frame

	# e2) MechBase.weapon_pitch_max_deg >= 55.0 (verified on both Biped and Quad mech scenes)
	for scene_path in [BIPED_SCENE_PATH, QUAD_SCENE_PATH]:
		var mech_packed := ResourceLoader.load(scene_path) as PackedScene
		check.call(mech_packed != null, "%s loads" % scene_path)
		if mech_packed != null:
			var mech := mech_packed.instantiate() as MechBase
			check.call(
				mech != null and mech.weapon_pitch_max_deg >= 55.0,
				"%s weapon_pitch_max_deg >= 55.0 (got %.1f)" % [scene_path, mech.weapon_pitch_max_deg if mech != null else -1.0]
			)
			if mech != null:
				mech.free()


func test_nav_graph_routes_into_fortress_without_passing_front_wall(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads for nav fortress routing test")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.physics_frame
	await tree.physics_frame

	var nav_graph: TacticalNavGraph = map.get_nav_graph()
	var space_state: PhysicsDirectSpaceState3D = map.get_world_3d().direct_space_state
	check.call(nav_graph != null and space_state != null, "Map TacticalNavGraph and PhysicsDirectSpaceState3D available")
	if nav_graph != null and space_state != null:
		for team_id in [0, 1]:
			var label: String = "Friendly" if team_id == 0 else "Enemy"
			var fort_node := map.get_node_or_null("Bases/%sCoreFortress" % label) as Node3D
			var fort_tf: Transform3D = fort_node.global_transform
			var front_z: float = -1.0 if team_id == 0 else 1.0
			var spawn_pos: Vector3 = map.get_base_spawn_transform(team_id).origin
			var interior_target: Vector3 = fort_tf * Vector3(0.0, 0.0, front_z * 6.8)
			var path: PackedVector3Array = nav_graph.compute_path(spawn_pos, interior_target)

			check.call(path.size() >= 4, "%s spawn->fortress interior path has >= 4 points via gate (got %d)" % [label, path.size()])

			# Path must flank out around the front wall through local West or East gate (|local_x| >= 10.0)
			var flanks_via_gate := false
			for pt in path:
				var lpt: Vector3 = fort_tf.affine_inverse() * pt
				if absf(lpt.x) >= 10.0 and absf(lpt.z) <= 6.0:
					flanks_via_gate = true
					break
			check.call(flanks_via_gate, "%s nav path routes through West/East fortress gate (path=%s)" % [label, str(path)])

			# Every consecutive segment along the nav path at mech chest height (Y=1.8) must be clear of fortress walls
			var all_segments_clear := true
			var blocked_detail := ""
			for i in range(path.size() - 1):
				var seg_a := Vector3(path[i].x, 1.8, path[i].z)
				var seg_b := Vector3(path[i + 1].x, 1.8, path[i + 1].z)
				if seg_a.distance_to(seg_b) < 0.2:
					continue
				var hit: Dictionary = _raycast(space_state, seg_a, seg_b)
				if not hit.is_empty():
					all_segments_clear = false
					blocked_detail = "seg %d (%s -> %s) hit %s" % [i, str(seg_a), str(seg_b), str(hit.get("collider"))]
					break
			check.call(all_segments_clear, "%s nav path segments into fortress are unobstructed by walls (%s)" % [label, blocked_detail])

	map.queue_free()
	await tree.process_frame
