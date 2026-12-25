extends RefCounted

const STATION_SCENE_PATH := "res://scenes/battlefield/PlantSupplyStation.tscn"


class Mock3DMech:
	extends Node3D

	var team_id: int = 0
	var destroyed: bool = false
	var repair_total: float = 0.0
	var resupply_calls: int = 0

	func is_destroyed() -> bool:
		return destroyed

	func repair_all(amount: float) -> float:
		repair_total += amount
		return amount

	func resupply_ammo(_ratio: float, _include_gadgets: bool = true) -> bool:
		resupply_calls += 1
		return true


class MockPlainNodeMech:
	extends Node

	var team_id: int = 0
	var destroyed: bool = false
	var repair_total: float = 0.0
	var resupply_calls: int = 0

	func is_destroyed() -> bool:
		return destroyed

	func repair_all(amount: float) -> float:
		repair_total += amount
		return amount

	func resupply_ammo(_ratio: float, _include_gadgets: bool = true) -> bool:
		resupply_calls += 1
		return true


func _get_tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


func _count_physics_bodies(root: Node) -> int:
	var count: int = 1 if root is PhysicsBody3D else 0
	for child in root.get_children():
		count += _count_physics_bodies(child)
	return count


func _collect_material_names(root: Node, out_names: Dictionary) -> void:
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		var mat: Material = mi.material_override
		if mat == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			mat = mi.get_active_material(0)
		if mat != null and not mat.resource_name.is_empty():
			out_names[mat.resource_name] = mat
	for child in root.get_children():
		_collect_material_names(child, out_names)


func test_rig_type_switching_hierarchy_and_zero_collision(check: Callable) -> void:
	var tree: SceneTree = _get_tree()
	var container := Node3D.new()
	container.name = "RigTypeSwitchTest"
	tree.root.add_child(container)

	var packed := ResourceLoader.load(STATION_SCENE_PATH) as PackedScene
	check.call(packed != null, "PlantSupplyStation.tscn loads cleanly")
	if packed == null:
		container.free()
		return

	var station := packed.instantiate() as PlantSupplyStation
	station.station_type = PlantSupplyStation.TYPE_REPAIR
	container.add_child(station)

	var col_shape := station.get_node_or_null("CollisionShape3D") as CollisionShape3D
	check.call(col_shape != null and col_shape.shape is CylinderShape3D, "Existing CollisionShape3D CylinderShape3D preserved")
	if col_shape != null and col_shape.shape is CylinderShape3D:
		var cyl: CylinderShape3D = col_shape.shape as CylinderShape3D
		check.call(is_equal_approx(cyl.radius, 4.2) and is_equal_approx(cyl.height, 5.0), "CylinderShape3D keeps r=4.2 h=5.0")

	for required_path in [
		"StatusRing",
		"StatusLight",
		"Visuals/AmmoIcon",
		"Visuals/RepairIcon",
		"Visuals/StatusLampL",
		"Visuals/StatusLampR",
		"Visuals/ArchStatusBar",
		"MechRig",
	]:
		check.call(station.get_node_or_null(required_path) != null, "Station preserves node: %s" % required_path)

	var rig: PlantStationMechRig = station.get_mech_rig()
	check.call(rig != null, "PlantSupplyStation builds PlantStationMechRig")
	if rig != null:
		var common_rig := rig.get_node_or_null("CommonRig") as Node3D
		var repair_rig := rig.get_node_or_null("RepairRig") as Node3D
		var ammo_rig := rig.get_node_or_null("AmmoRig") as Node3D
		check.call(common_rig != null and repair_rig != null and ammo_rig != null, "Rig builds CommonRig, RepairRig, and AmmoRig")
		check.call(repair_rig != null and repair_rig.visible, "RepairRig is visible for TYPE_REPAIR")
		check.call(ammo_rig != null and not ammo_rig.visible, "AmmoRig is hidden for TYPE_REPAIR")

		var clamps := rig.get_node_or_null("CommonRig/HydraulicClamps") as Node3D
		check.call(clamps != null and clamps.get_child_count() == 4, "CommonRig builds 4 hydraulic clamps")
		var beacons := rig.get_node_or_null("CommonRig/PatrolBeacons") as Node3D
		check.call(beacons != null and beacons.get_child_count() == 2, "CommonRig builds 2 rotating patrol beacons")

		check.call(rig.get_node_or_null("RepairRig/OverheadScannerCarriage") != null, "RepairRig builds OverheadScannerCarriage")
		check.call(rig.get_node_or_null("RepairRig/WeldingArmL") != null and rig.get_node_or_null("RepairRig/WeldingArmR") != null, "RepairRig builds dual IK welding arms")

		# Switch to ammo_loadout
		station.station_type = PlantSupplyStation.TYPE_AMMO_LOADOUT
		station.step_visuals(0.05)
		check.call(not repair_rig.visible and ammo_rig.visible, "Switching station_type to ammo_loadout swaps visible rig")
		check.call(rig.get_node_or_null("AmmoRig/AmmoCraneTrolley") != null, "AmmoRig builds AmmoCraneTrolley")
		check.call(rig.get_node_or_null("AmmoRig/DrumMagazineL") != null and rig.get_node_or_null("AmmoRig/DrumMagazineR") != null, "AmmoRig builds dual 6-chamber drum magazines")
		check.call(rig.get_node_or_null("AmmoRig/DrumMagazineL/PostMountCollar") != null and rig.get_node_or_null("AmmoRig/DrumMagazineR/PostMountCollar") != null, "Drum magazines have post-mounting collars anchored to FramePostL/R")
		check.call(rig.get_node_or_null("AmmoRig/AmmoConveyorL") != null and rig.get_node_or_null("AmmoRig/AmmoConveyorR") != null, "AmmoRig builds dual ammo conveyors")
		check.call(rig.get_node_or_null("AmmoRig/FeederArmL") != null and rig.get_node_or_null("AmmoRig/FeederArmR") != null, "AmmoRig builds dual feeder arms")

		check.call(_count_physics_bodies(rig) == 0, "PlantStationMechRig has zero PhysicsBody3D collisions")
		check.call(_count_physics_bodies(station.get_node("Visuals")) == 0, "Station Visuals has zero PhysicsBody3D collisions")

		var mat_names: Dictionary = {}
		_collect_material_names(rig, mat_names)
		for expected_mat in ["mat_env_steel", "mat_env_rust", "mat_env_hazard", "mat_env_concrete", "mat_mech_chrome"]:
			check.call(mat_names.has(expected_mat), "Rig defines material resource_name=%s" % expected_mat)
		if mat_names.has("mat_env_steel"):
			var steel: StandardMaterial3D = mat_names["mat_env_steel"] as StandardMaterial3D
			check.call(steel.uv1_triplanar and steel.uv1_world_triplanar, "mat_env_steel enables world triplanar UVs")
		if mat_names.has("mat_mech_chrome"):
			var chrome: StandardMaterial3D = mat_names["mat_mech_chrome"] as StandardMaterial3D
			check.call(chrome.metallic >= 0.85 and chrome.roughness <= 0.30, "mat_mech_chrome has chrome metallic/roughness")

	container.free()


func test_repair_station_state_transitions_and_ik_welding(check: Callable) -> void:
	var tree: SceneTree = _get_tree()
	var container := Node3D.new()
	container.name = "RepairRigMotionTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "A"
	plant.owner_team = -1
	container.add_child(plant)

	var packed := ResourceLoader.load(STATION_SCENE_PATH) as PackedScene
	var station := packed.instantiate() as PlantSupplyStation
	station.station_type = PlantSupplyStation.TYPE_REPAIR
	container.add_child(station)
	station.set_linked_plant(plant)

	var rig: PlantStationMechRig = station.get_mech_rig()
	check.call(rig != null, "Repair station has MechRig")
	if rig == null:
		container.free()
		return

	# 1. Neutral state: beacons stopped, clamps retracted, arms stowed
	var neutral_angles_before: Array[float] = rig.get_beacon_angles()
	station.step_visuals(0.5)
	var neutral_angles_after: Array[float] = rig.get_beacon_angles()
	check.call(is_equal_approx(rig.get_beacon_rotation_speed(), 0.0), "Neutral station stops patrol beacon rotation")
	check.call(is_equal_approx(neutral_angles_before[0], neutral_angles_after[0]), "Neutral beacon angle stays static")
	check.call(is_equal_approx(rig.get_clamp_deploy(), 0.0), "Neutral clamps stay retracted")
	check.call(not rig.is_any_arm_welding(), "Neutral arms are not welding")

	# 2. Owned idle state: beacons rotate slowly, clamps still retracted
	plant.reset_plant(0)
	var idle_angle_before: float = rig.get_beacon_angles()[0]
	station.step_visuals(0.4)
	var idle_speed: float = rig.get_beacon_rotation_speed()
	check.call(idle_speed > 0.0, "Owned idle station rotates patrol beacons slowly")
	check.call(not is_equal_approx(rig.get_beacon_angles()[0], idle_angle_before), "Owned idle beacon angle advances")
	check.call(is_equal_approx(rig.get_clamp_deploy(), 0.0), "Owned idle clamps remain retracted")

	# 3. Occupied active state: clamps deploy, beacons speed up, IK arms weld with sparks & arc light
	var mech := Mock3DMech.new()
	mech.team_id = 0
	container.add_child(mech)
	mech.global_position = Vector3(0.3, 0.0, -0.2)
	station.register_mech(mech)

	var saw_welding: bool = false
	var saw_sparks: bool = false
	var saw_arc_light: bool = false
	var saw_scanner_move: bool = false
	var initial_scanner_x: float = rig.get_scanner_position_x()
	for _i in range(25):
		station.step_visuals(0.1)
		if rig.is_any_arm_welding():
			saw_welding = true
		for p in rig.get_all_particle_emitters():
			if p.name == "SparkParticles" and p.emitting:
				saw_sparks = true
		for light in rig.get_all_arc_lights():
			if light.light_energy > 0.0:
				saw_arc_light = true
		if absf(rig.get_scanner_position_x() - initial_scanner_x) > 0.05:
			saw_scanner_move = true

	check.call(rig.get_clamp_deploy() >= 0.99, "Occupied repair station deploys clamps to 1.0")
	check.call(rig.get_beacon_rotation_speed() > idle_speed, "Occupied repair station increases beacon rotation speed")
	check.call(saw_welding, "Occupied repair station advances IK welding arms into WELDING state")
	check.call(saw_sparks, "Welding arm activates SparkParticles during WELDING")
	check.call(saw_arc_light, "Welding arm energizes non-shadow ArcLight during WELDING")
	check.call(saw_scanner_move, "Overhead scanner carriage slides along rail while repairing")
	var scan_bar := rig.get_node_or_null("RepairRig/OverheadScannerCarriage/ScanLightBar") as MeshInstance3D
	check.call(scan_bar != null and scan_bar.visible, "ScanLightBar is visible during active repair")

	# 4. Ownership loss immediately stops VFX and retracts clamps/arms
	plant.reset_plant(-1)
	check.call(not rig.is_any_arm_welding(), "Ownership loss immediately stops welding state")
	var any_emitting_after_loss: bool = false
	for p in rig.get_all_particle_emitters():
		if p.emitting:
			any_emitting_after_loss = true
	check.call(not any_emitting_after_loss, "Ownership loss stops all CPUParticles3D immediately")
	var any_arc_after_loss: bool = false
	for light in rig.get_all_arc_lights():
		if light.light_energy > 0.0:
			any_arc_after_loss = true
	check.call(not any_arc_after_loss, "Ownership loss sets all arc lights to 0.0 immediately")

	for _i in range(10):
		station.step_visuals(0.1)
	check.call(rig.get_clamp_deploy() <= 0.01, "Clamps retract back to 0.0 after ownership loss")
	var states_after: Array[String] = rig.get_weld_arm_states()
	check.call(states_after.size() == 2 and states_after[0] == "STOWED" and states_after[1] == "STOWED", "Both welding arms return to STOWED")

	container.free()


func test_ammo_station_loader_crane_drums_conveyor_feeder_and_led_chase(check: Callable) -> void:
	var tree: SceneTree = _get_tree()
	var container := Node3D.new()
	container.name = "AmmoRigMotionTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "B"
	plant.owner_team = 0
	container.add_child(plant)

	var packed := ResourceLoader.load(STATION_SCENE_PATH) as PackedScene
	var station := packed.instantiate() as PlantSupplyStation
	station.station_type = PlantSupplyStation.TYPE_AMMO_LOADOUT
	container.add_child(station)
	station.set_linked_plant(plant)

	var rig: PlantStationMechRig = station.get_mech_rig()
	var mech := Mock3DMech.new()
	mech.team_id = 0
	container.add_child(mech)
	station.register_mech(mech)

	var drum_before: Array[float] = rig.get_drum_angles()
	var conv_before: float = rig.get_conveyor_phase()
	var saw_crane_move: bool = false
	var saw_hoist_extend: bool = false
	var saw_led_chase_variation: bool = false

	var bar_l := station.get_node_or_null("Visuals/AmmoIcon/ShellBarL") as MeshInstance3D
	var bar_c := station.get_node_or_null("Visuals/AmmoIcon/ShellBarC") as MeshInstance3D
	var bar_r := station.get_node_or_null("Visuals/AmmoIcon/ShellBarR") as MeshInstance3D

	for _i in range(20):
		station.step_visuals(0.1)
		if absf(rig.get_crane_trolley_x()) > 0.15:
			saw_crane_move = true
		if rig.get_hoist_extension() > 0.20:
			saw_hoist_extend = true
		if bar_l != null and bar_c != null and bar_r != null:
			var ml: StandardMaterial3D = bar_l.material_override as StandardMaterial3D
			var mc: StandardMaterial3D = bar_c.material_override as StandardMaterial3D
			var mr: StandardMaterial3D = bar_r.material_override as StandardMaterial3D
			if ml != null and mc != null and mr != null:
				var e_min: float = minf(ml.emission_energy_multiplier, minf(mc.emission_energy_multiplier, mr.emission_energy_multiplier))
				var e_max: float = maxf(ml.emission_energy_multiplier, maxf(mc.emission_energy_multiplier, mr.emission_energy_multiplier))
				if e_max - e_min > 1.5:
					saw_led_chase_variation = true

	var drum_after: Array[float] = rig.get_drum_angles()
	check.call(rig.get_clamp_deploy() >= 0.99, "Ammo station deploys hydraulic clamps on occupancy")
	check.call(rig.get_feeder_deploy() >= 0.99, "Ammo station deploys telescoping feeder arms")
	check.call(drum_after.size() == 2 and drum_after[0] > drum_before[0] + 0.5 and drum_after[1] > drum_before[1] + 0.5, "Dual 6-chamber drum magazines step-rotate during resupply")
	check.call(not is_equal_approx(rig.get_conveyor_phase(), conv_before), "Ammo conveyor phase advances during resupply")
	check.call(saw_crane_move, "Overhead ammo crane trolley traverses rail during resupply")
	check.call(saw_hoist_extend, "Telescoping hoist extends during resupply")
	check.call(saw_led_chase_variation, "AmmoIcon ShellBarL/C/R exhibits LED chase pulsing during resupply")

	# Verify conveyor rollers spin strictly around their cylinder axis (local +Y aligned with conveyor Z)
	var rollers_aligned: bool = true
	var rollers_spun: bool = false
	for conv_name in ["AmmoRig/AmmoConveyorL", "AmmoRig/AmmoConveyorR"]:
		var conv_node := rig.get_node_or_null(conv_name) as Node3D
		if conv_node == null:
			rollers_aligned = false
			continue
		for r_idx in range(3):
			var roller := conv_node.get_node_or_null("BeltRoller%d" % r_idx) as MeshInstance3D
			if roller == null:
				rollers_aligned = false
				continue
			var cyl_axis: Vector3 = roller.transform.basis.y.normalized()
			if absf(cyl_axis.dot(Vector3.BACK)) < 0.999:
				rollers_aligned = false
			if roller.transform.basis.x.normalized().distance_to(Vector3.RIGHT) > 0.05:
				rollers_spun = true
	check.call(rollers_aligned, "Conveyor rollers keep cylinder axis aligned with Z without propeller tilt")
	check.call(rollers_spun, "Conveyor rollers visibly spin around their cylinder axis during resupply")

	# Exit mech -> dt == 0.0 immediate sync does not teleport trolley/hoist; subsequent frames smoothly retract
	var trolley_x_before_exit: float = rig.get_crane_trolley_x()
	var hoist_before_exit: float = rig.get_hoist_extension()
	station.unregister_mech(mech)
	check.call(is_equal_approx(rig.get_crane_trolley_x(), trolley_x_before_exit), "Exit sync (dt=0) does not snap crane trolley to 0")
	check.call(is_equal_approx(rig.get_hoist_extension(), hoist_before_exit), "Exit sync (dt=0) does not snap hoist extension to 0")
	for _i in range(12):
		station.step_visuals(0.1)
	check.call(rig.get_clamp_deploy() <= 0.01, "Clamps retract after mech exits ammo station")
	check.call(rig.get_feeder_deploy() <= 0.01, "Feeder arms retract after mech exits ammo station")
	var any_emitting_after_exit: bool = false
	for p in rig.get_all_particle_emitters():
		if p.emitting:
			any_emitting_after_exit = true
	check.call(not any_emitting_after_exit, "All ammo station particles stop after mech exits")

	container.free()


func test_rotated_station_ik_convergence_and_scanner_bounds(check: Callable) -> void:
	var tree: SceneTree = _get_tree()
	var container := Node3D.new()
	container.name = "RotatedStationIKTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "A"
	plant.owner_team = 0
	container.add_child(plant)

	var packed := ResourceLoader.load(STATION_SCENE_PATH) as PackedScene
	var station := packed.instantiate() as PlantSupplyStation
	station.station_type = PlantSupplyStation.TYPE_REPAIR
	station.position = Vector3(12.0, 0.0, -7.5)
	station.rotation_degrees = Vector3(0.0, 165.0, 0.0)
	container.add_child(station)
	station.set_linked_plant(plant)

	var rig: PlantStationMechRig = station.get_mech_rig()
	var mech := Mock3DMech.new()
	mech.team_id = 0
	container.add_child(mech)
	mech.global_position = station.to_global(Vector3(0.25, 0.0, -0.30))
	station.register_mech(mech)

	var nozzle_l := rig.get_node_or_null("RepairRig/WeldingArmL/ShoulderJoint/ElbowJoint/NozzleTip") as Marker3D
	var nozzle_r := rig.get_node_or_null("RepairRig/WeldingArmR/ShoulderJoint/ElbowJoint/NozzleTip") as Marker3D
	check.call(nozzle_l != null and nozzle_r != null, "Rotated station has both welding arm NozzleTip markers")

	var target_world_center: Vector3 = mech.global_position + Vector3(0.0, 1.65, 0.0)
	var min_dist_while_welding: float = INF
	var saw_welding: bool = false
	for _i in range(24):
		station.step_visuals(0.1)
		var states: Array[String] = rig.get_weld_arm_states()
		if states.size() == 2:
			if states[0] == "WELDING" and nozzle_l != null:
				saw_welding = true
				min_dist_while_welding = minf(min_dist_while_welding, nozzle_l.global_position.distance_to(target_world_center))
			if states[1] == "WELDING" and nozzle_r != null:
				saw_welding = true
				min_dist_while_welding = minf(min_dist_while_welding, nozzle_r.global_position.distance_to(target_world_center))

	check.call(saw_welding, "Rotated station (165 deg) enters WELDING state")
	check.call(min_dist_while_welding < 1.35, "Rotated station IK nozzle converges near occupant world position (dist=%.2fm)" % min_dist_while_welding)

	# Extreme lateral mech positions must keep OverheadScannerCarriage strictly within [-1.65, 1.65] (no KneeBrace penetration)
	var scanner_within_bounds: bool = true
	for extreme_local_x in [3.8, -3.8]:
		mech.global_position = station.to_global(Vector3(float(extreme_local_x), 0.0, 0.0))
		for _j in range(18):
			station.step_visuals(0.1)
			var sx: float = rig.get_scanner_position_x()
			if sx < -1.651 or sx > 1.651:
				scanner_within_bounds = false
	check.call(scanner_within_bounds, "OverheadScannerCarriage stays within [-1.65, 1.65] even for extreme lateral occupant positions")

	container.free()


func test_non_node3d_dummy_occupant_safe_fallback(check: Callable) -> void:
	var tree: SceneTree = _get_tree()
	var container := Node3D.new()
	container.name = "NonNode3DDummyTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "C"
	plant.owner_team = 0
	container.add_child(plant)

	var station := PlantSupplyStation.new()
	station.station_type = PlantSupplyStation.TYPE_REPAIR
	container.add_child(station)
	station.set_linked_plant(plant)

	var plain_mech := MockPlainNodeMech.new()
	plain_mech.team_id = 0
	container.add_child(plain_mech)

	var registered: bool = station.register_mech(plain_mech)
	check.call(registered and station.is_occupied_by(plain_mech), "Non-Node3D test double can occupy PlantSupplyStation")

	var rig: PlantStationMechRig = station.get_mech_rig()
	check.call(rig != null, "Script-only PlantSupplyStation.new() also constructs MechRig")
	for _i in range(16):
		station.step_visuals(0.1)
	check.call(rig.get_clamp_deploy() >= 0.99, "Non-Node3D occupant safely deploys clamps via fallback center")
	check.call(rig.is_any_arm_welding() or rig.get_weld_arm_states()[0] != "STOWED", "Non-Node3D occupant safely drives IK welding arms without error")

	# Headless audio must not play and _exit_tree cleanup must succeed cleanly
	for player in rig.get_all_audio_players():
		check.call(not player.playing, "AudioStreamPlayer3D does not play in headless mode (%s)" % player.name)

	container.free()


func test_procedural_sfx_factory_new_station_sounds(check: Callable) -> void:
	var loader_wav: AudioStreamWAV = ProceduralSfxFactory.create_mech_loader_loop()
	var loader_wav_cached: AudioStreamWAV = ProceduralSfxFactory.create_mech_loader_loop()
	check.call(loader_wav != null, "create_mech_loader_loop() returns AudioStreamWAV")
	check.call(loader_wav == loader_wav_cached, "create_mech_loader_loop() uses _wav_cache")
	if loader_wav != null:
		check.call(loader_wav.data.size() > 1000, "create_mech_loader_loop() generates non-empty PCM data")
		check.call(loader_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "create_mech_loader_loop() configures LOOP_FORWARD")
		check.call(loader_wav.loop_end > 0, "create_mech_loader_loop() sets positive loop_end")

	var clamp_wav: AudioStreamWAV = ProceduralSfxFactory.create_hydraulic_clamp()
	var clamp_wav_cached: AudioStreamWAV = ProceduralSfxFactory.create_hydraulic_clamp()
	check.call(clamp_wav != null, "create_hydraulic_clamp() returns AudioStreamWAV")
	check.call(clamp_wav == clamp_wav_cached, "create_hydraulic_clamp() uses _wav_cache")
	if clamp_wav != null:
		check.call(clamp_wav.data.size() > 1000, "create_hydraulic_clamp() generates non-empty PCM data")
		check.call(clamp_wav.loop_mode == AudioStreamWAV.LOOP_DISABLED, "create_hydraulic_clamp() configures one-shot LOOP_DISABLED")
