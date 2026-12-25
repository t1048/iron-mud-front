extends RefCounted

const SUPPLY_ZONE_SCENE_PATH := "res://scenes/battlefield/SupplyRepairZone.tscn"
const SupplyZoneMechRigScript = preload("res://scripts/battlefield/SupplyZoneMechRig.gd")


class MockMech3D extends Node3D:
	var team_id: int = 0
	var hp: float = 50.0
	var max_hp: float = 100.0
	var ammo_restored: float = 0.0

	func repair_all(amount: float) -> float:
		var before: float = hp
		hp = minf(max_hp, hp + amount)
		return hp - before

	func resupply_ammo(ratio: float) -> float:
		ammo_restored += ratio
		return ratio


class MockPlainNodeMech extends Node:
	var team_id: int = 0
	var repaired: float = 0.0

	func repair_all(amount: float) -> float:
		repaired += amount
		return amount


func _count_physics_nodes(root: Node) -> int:
	var count: int = 0
	if root is CollisionObject3D or root is CollisionShape3D or root is CollisionPolygon3D:
		count += 1
	for child in root.get_children():
		count += _count_physics_nodes(child)
	return count


func _collect_material_names(root: Node, out_names: Dictionary) -> void:
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var mat: Material = mi.get_active_material(0)
			if mat != null and not mat.resource_name.is_empty():
				out_names[mat.resource_name] = true
	for child in root.get_children():
		_collect_material_names(child, out_names)


func test_contract_rig_creation_no_collision_and_materials(check: Callable) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var packed: PackedScene = ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	check.call(packed != null, "SupplyRepairZone.tscn loads cleanly")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "SupplyRigContractTestContainer"
	tree.root.add_child(container)

	var zone: SupplyRepairZone = packed.instantiate() as SupplyRepairZone
	check.call(zone != null, "SupplyRepairZone instantiates")
	if zone == null:
		container.queue_free()
		await tree.process_frame
		return

	container.add_child(zone)
	await tree.process_frame

	# Verify existing scene contract nodes remain intact
	var col: CollisionShape3D = zone.get_node_or_null("CollisionShape3D") as CollisionShape3D
	check.call(col != null and col.shape is CylinderShape3D, "CollisionShape3D with CylinderShape3D preserved")
	if col != null and col.shape is CylinderShape3D:
		var cyl: CylinderShape3D = col.shape as CylinderShape3D
		check.call(is_equal_approx(cyl.radius, 8.0) and is_equal_approx(cyl.height, 4.0), "Zone cylinder radius=8.0 height=4.0 preserved")

	for required_root_name in ["PadMesh", "CrossBarA", "CrossBarB", "BeaconNE", "BeaconNW", "BeaconSE", "BeaconSW"]:
		check.call(zone.get_node_or_null(required_root_name) != null, "Root contract node %s preserved" % required_root_name)

	var details: Node3D = zone.get_node_or_null("IndustrialDetails") as Node3D
	check.call(details != null and details.get_child_count() >= 8, "IndustrialDetails preserved with >= 8 children")
	if details != null:
		for detail_name in [
			"HazardCurbN",
			"HazardCurbS",
			"HazardCurbE",
			"HazardCurbW",
			"RepairGantryPostW",
			"RepairGantryPostE",
			"RepairGantryBeam",
			"WorkLampW",
			"WorkLampE",
			"AmmoSupplyRack",
			"HydraulicTank",
		]:
			check.call(details.get_node_or_null(detail_name) != null, "IndustrialDetails/%s preserved" % detail_name)
		check.call(details.get_node_or_null("ServiceLight") is OmniLight3D, "IndustrialDetails/ServiceLight is OmniLight3D")

	# Verify MechRig creation and zero physics collisions inside rig
	var rig: SupplyZoneMechRigScript = zone.get_mech_rig()
	check.call(rig != null and rig.is_inside_tree(), "SupplyRepairZone creates and attaches SupplyZoneMechRig")
	if rig != null:
		check.call(_count_physics_nodes(rig) == 0, "SupplyZoneMechRig adds zero physics collision nodes")
		check.call(rig.get_arm_count() == 3, "SupplyZoneMechRig builds 3 welding arms (West, East, Ceiling)")

		var mat_names: Dictionary = {}
		_collect_material_names(rig, mat_names)
		for expected_mat in ["mat_env_steel", "mat_env_rust", "mat_env_hazard", "mat_env_concrete", "mat_mech_chrome"]:
			check.call(mat_names.has(expected_mat), "SupplyZoneMechRig uses material %s" % expected_mat)

		for light in rig.get_all_arc_lights():
			check.call(not light.shadow_enabled, "Welding ArcLight has shadow_enabled = false")

	container.queue_free()
	await tree.process_frame


func test_idle_animation_and_vfx_off(check: Callable) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var packed: PackedScene = ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "SupplyRepairZone.tscn failed to load")
		return

	var container := Node3D.new()
	container.name = "SupplyRigIdleTestContainer"
	tree.root.add_child(container)

	var zone: SupplyRepairZone = packed.instantiate() as SupplyRepairZone
	container.add_child(zone)
	await tree.process_frame

	var rig: SupplyZoneMechRigScript = zone.get_mech_rig()
	check.call(rig != null, "MechRig available for idle test")
	if rig == null:
		container.queue_free()
		await tree.process_frame
		return

	var fan_before: float = rig.get_cooling_fan_angle()
	var crane_before: float = rig.get_crane_x()
	var turntable_before: float = rig.get_turntable_angle()
	var pylon_before: float = rig.get_pylon_rotor_angle(0)

	for _i in range(25):
		rig.step_animation(0.05)

	check.call(not rig.is_rig_active(), "Rig remains inactive when no AT is in zone")
	check.call(not is_equal_approx(rig.get_cooling_fan_angle(), fan_before), "Cooling fan rotates during idle")
	check.call(absf(rig.get_crane_x() - crane_before) > 0.15, "Overhead crane patrols along X during idle")
	check.call(not is_equal_approx(rig.get_turntable_angle(), turntable_before), "Turntable ring rotates slowly during idle")
	check.call(not is_equal_approx(rig.get_pylon_rotor_angle(0), pylon_before), "Corner patlight rotors spin during idle")
	check.call(is_equal_approx(rig.get_pylon_guard_deploy(), 0.0), "Pylon hydraulic guards stay stowed during idle")

	for arm_idx in range(rig.get_arm_count()):
		check.call(
			rig.get_arm_state(arm_idx) == SupplyZoneMechRigScript.ArmState.STOWED,
			"Arm %d stays STOWED during idle (state=%s)" % [arm_idx, rig.get_arm_state_name(arm_idx)]
		)

	var any_particle_on: bool = false
	for p in rig.get_all_particle_emitters():
		if p.emitting:
			any_particle_on = true
	check.call(not any_particle_on, "All welding/steam CPUParticles3D are off during idle")

	var any_light_on: bool = false
	for l in rig.get_all_arc_lights():
		if l.light_energy > 0.0:
			any_light_on = true
	check.call(not any_light_on, "All welding ArcLights have light_energy == 0.0 during idle")

	var any_audio_playing: bool = false
	for a in rig.get_all_audio_players():
		if a.playing:
			any_audio_playing = true
	check.call(not any_audio_playing, "All welding AudioStreamPlayer3D are stopped during idle")

	container.queue_free()
	await tree.process_frame


func test_active_single_and_multi_mech_operation(check: Callable) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var packed: PackedScene = ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "SupplyRepairZone.tscn failed to load")
		return

	var container := Node3D.new()
	container.name = "SupplyRigActiveTestContainer"
	tree.root.add_child(container)

	var zone: SupplyRepairZone = packed.instantiate() as SupplyRepairZone
	zone.team_id = 0
	container.add_child(zone)
	await tree.process_frame

	var rig: SupplyZoneMechRigScript = zone.get_mech_rig()
	check.call(rig != null, "MechRig available for active test")
	if rig == null:
		container.queue_free()
		await tree.process_frame
		return

	var idle_fan_speed: float = rig.get_cooling_fan_speed()
	var idle_pylon_speed: float = rig.get_pylon_rotor_speed()
	var idle_turntable_speed: float = rig.get_turntable_speed()
	var drum_initial: float = rig.get_ammo_drum_angle()

	var mech_east := MockMech3D.new()
	mech_east.team_id = 0
	container.add_child(mech_east)
	mech_east.global_position = Vector3(2.4, 0.0, 0.4)

	check.call(zone.register_mech(mech_east), "Friendly AT registers in SupplyRepairZone")
	check.call(rig.is_rig_active(), "MechRig switches to active on AT entry")

	var saw_west_weld: bool = false
	var saw_east_weld: bool = false
	var saw_ceiling_weld: bool = false
	var saw_sparks: bool = false
	var saw_smoke: bool = false
	var saw_arc_light: bool = false
	var saw_steam_burst: bool = false
	var min_lift_y: float = INF
	var max_lift_y: float = -INF
	var min_shuttle_x: float = INF
	var max_shuttle_x: float = -INF
	var max_piston_sep: float = 0.0
	var pistons_anti_phase: bool = true
	var seen_leds: Dictionary = {}

	for _i in range(60):
		rig.step_animation(0.05)

		if rig.is_arm_welding(0):
			saw_west_weld = true
		if rig.is_arm_welding(1):
			saw_east_weld = true
		if rig.is_arm_welding(2):
			saw_ceiling_weld = true

		for arm_idx in range(rig.get_arm_count()):
			var sp: CPUParticles3D = rig.get_arm_spark_particles(arm_idx)
			var sm: CPUParticles3D = rig.get_arm_smoke_particles(arm_idx)
			var al: OmniLight3D = rig.get_arm_arc_light(arm_idx)
			if sp != null and sp.emitting:
				saw_sparks = true
			if sm != null and sm.emitting:
				saw_smoke = true
			if al != null and al.light_energy > 0.5:
				saw_arc_light = true

		var steam: CPUParticles3D = rig.get_steam_particles()
		if steam != null and steam.emitting:
			saw_steam_burst = true

		min_lift_y = minf(min_lift_y, rig.get_ammo_lift_y())
		max_lift_y = maxf(max_lift_y, rig.get_ammo_lift_y())
		min_shuttle_x = minf(min_shuttle_x, rig.get_ammo_shuttle_x())
		max_shuttle_x = maxf(max_shuttle_x, rig.get_ammo_shuttle_x())

		var led_idx: int = rig.get_ammo_active_led_index()
		if led_idx >= 0:
			seen_leds[led_idx] = true

		var pa: float = rig.get_piston_a_y() - SupplyZoneMechRigScript.PISTON_BASE_Y
		var pb: float = rig.get_piston_b_y() - SupplyZoneMechRigScript.PISTON_BASE_Y
		if not is_equal_approx(pa + pb, 0.0):
			pistons_anti_phase = false
		max_piston_sep = maxf(max_piston_sep, absf(pa - pb))

	# Crane tracking & hoist deployment
	check.call(absf(rig.get_crane_x() - 2.4) < 0.35, "Overhead crane tracks AT X=2.4 (got %.2f)" % rig.get_crane_x())
	check.call(rig.get_hoist_extension() > 1.25, "Crane hoist extends during active service (got %.2f)" % rig.get_hoist_extension())

	# All 3 IK welding arms & VFX
	check.call(saw_west_weld and saw_east_weld and saw_ceiling_weld, "West, East, and Ceiling IK arms all reach WELDING state")
	check.call(saw_sparks and saw_smoke and saw_arc_light, "Welding activates sparks, white smoke, and flicker arc light")

	# Ammo supply unit
	check.call((max_lift_y - min_lift_y) > 0.8, "Ammo lift platform cycles vertically (range %.2f)" % (max_lift_y - min_lift_y))
	check.call(absf(rig.get_ammo_drum_angle() - drum_initial) > 1.5, "Ammo 6-chamber drum performs stepped rotation")
	check.call((max_shuttle_x - min_shuttle_x) > 0.8, "Ammo shuttle loader reciprocates (range %.2f)" % (max_shuttle_x - min_shuttle_x))
	check.call(seen_leds.size() >= 3, "Ammo feed chase LEDs cycle through indicators (seen %d)" % seen_leds.size())

	# Hydraulic & cooling plant + turntable + corner pylons
	check.call(pistons_anti_phase and max_piston_sep > 0.45, "Hydraulic twin pistons stroke in anti-phase (sep %.2f)" % max_piston_sep)
	check.call(rig.get_cooling_fan_speed() > idle_fan_speed * 4.0, "Cooling fan accelerates during active service")
	check.call(rig.get_pylon_rotor_speed() > idle_pylon_speed * 3.5, "Corner patlight rotors accelerate during active service")
	check.call(rig.get_pylon_guard_deploy() > 0.9, "Corner pylon hydraulic guards deploy during active service")
	check.call(rig.get_turntable_speed() > idle_turntable_speed * 3.0, "Turntable ring accelerates during active service")
	check.call(saw_steam_burst, "High-pressure steam vent emits periodic bursts during active service")

	# Multi-mech assignment distribution (2 mechs -> West and East split targets)
	var mech_west := MockMech3D.new()
	mech_west.team_id = 0
	container.add_child(mech_west)
	mech_west.global_position = Vector3(-2.6, 0.0, -0.5)
	check.call(zone.register_mech(mech_west), "Second friendly AT registers in zone")
	rig.step_animation(0.1)
	check.call(
		rig.get_arm_assigned_mech(0) == mech_west and rig.get_arm_assigned_mech(1) == mech_east,
		"With 2 ATs, West arm tracks western AT and East arm tracks eastern AT"
	)

	# 3 mechs -> West, East, and Ceiling track 3 distinct ATs
	var mech_center := MockMech3D.new()
	mech_center.team_id = 0
	container.add_child(mech_center)
	mech_center.global_position = Vector3(0.1, 0.0, 1.0)
	check.call(zone.register_mech(mech_center), "Third friendly AT registers in zone")
	rig.step_animation(0.1)
	check.call(
		rig.get_arm_assigned_mech(0) == mech_west
		and rig.get_arm_assigned_mech(1) == mech_east
		and rig.get_arm_assigned_mech(2) == mech_center,
		"With 3 ATs, West, East, and Ceiling arms distribute across all 3 distinct ATs"
	)

	container.queue_free()
	await tree.process_frame


func test_non_node3d_dummy_mech_safety(check: Callable) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var packed: PackedScene = ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "SupplyRepairZone.tscn failed to load")
		return

	var container := Node3D.new()
	container.name = "SupplyRigDummyNodeTestContainer"
	tree.root.add_child(container)

	var zone: SupplyRepairZone = packed.instantiate() as SupplyRepairZone
	zone.team_id = 0
	container.add_child(zone)
	zone.global_position = Vector3(12.0, 0.0, -8.0)
	await tree.process_frame

	var rig: SupplyZoneMechRigScript = zone.get_mech_rig()
	check.call(rig != null, "MechRig available for non-Node3D dummy test")
	if rig == null:
		container.queue_free()
		await tree.process_frame
		return

	var dummy := MockPlainNodeMech.new()
	dummy.team_id = 0
	container.add_child(dummy)

	check.call(zone.register_mech(dummy), "Plain Node dummy mech registers cleanly")
	var expected_fallback: Vector3 = zone.to_global(Vector3(0.0, 2.0, 0.0))
	var resolved: Vector3 = rig.resolve_mech_world_position(dummy)
	check.call(
		resolved.is_equal_approx(expected_fallback),
		"Plain Node dummy falls back to facility local center overhead (got %s, expected %s)" % [str(resolved), str(expected_fallback)]
	)

	var saw_welding: bool = false
	for _i in range(40):
		rig.step_animation(0.05)
		if rig.is_any_arm_welding():
			saw_welding = true

	check.call(rig.is_rig_active(), "MechRig operates cleanly with non-Node3D dummy mech")
	check.call(saw_welding, "Welding arms cycle to WELDING safely with non-Node3D dummy mech")
	check.call(absf(rig.get_crane_x()) < 0.5, "Overhead crane centers over pad for non-Node3D dummy mech")

	zone.unregister_mech(dummy)
	container.queue_free()
	await tree.process_frame


func test_exit_and_tree_cleanup_stops_vfx_and_audio(check: Callable) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var packed: PackedScene = ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "SupplyRepairZone.tscn failed to load")
		return

	var container := Node3D.new()
	container.name = "SupplyRigCleanupTestContainer"
	tree.root.add_child(container)

	var zone: SupplyRepairZone = packed.instantiate() as SupplyRepairZone
	zone.team_id = 0
	container.add_child(zone)
	await tree.process_frame

	var rig: SupplyZoneMechRigScript = zone.get_mech_rig()
	check.call(rig != null, "MechRig available for cleanup test")
	if rig == null:
		container.queue_free()
		await tree.process_frame
		return

	var mech := MockMech3D.new()
	mech.team_id = 0
	container.add_child(mech)
	mech.global_position = Vector3(0.0, 0.0, 0.0)

	zone.register_mech(mech)
	for _i in range(30):
		rig.step_animation(0.05)
	check.call(rig.is_any_arm_welding(), "At least one arm is welding before exit")

	# 1. Unregister mech -> VFX/audio stop immediately and arms stow
	zone.unregister_mech(mech)
	rig.step_animation(0.05)
	check.call(not rig.is_rig_active(), "Rig deactivates after mech exits")
	for arm_idx in range(rig.get_arm_count()):
		check.call(
			rig.get_arm_state(arm_idx) == SupplyZoneMechRigScript.ArmState.STOWED,
			"Arm %d returns to STOWED after exit" % arm_idx
		)
	var all_particles_off: bool = true
	for p in rig.get_all_particle_emitters():
		if p.emitting:
			all_particles_off = false
	var all_lights_off: bool = true
	for l in rig.get_all_arc_lights():
		if l.light_energy > 0.0:
			all_lights_off = false
	var all_audio_off: bool = true
	for a in rig.get_all_audio_players():
		if a.playing:
			all_audio_off = false
	check.call(all_particles_off and all_lights_off and all_audio_off, "All VFX and audio stop immediately when mech exits")

	# 2. Re-activate until welding, then remove from tree -> _exit_tree() stops everything cleanly
	zone.register_mech(mech)
	for _i in range(30):
		rig.step_animation(0.05)
	check.call(rig.is_any_arm_welding(), "Arm welds again before tree exit")

	container.remove_child(zone)
	var post_exit_particles_off: bool = true
	for p in rig.get_all_particle_emitters():
		if p.emitting:
			post_exit_particles_off = false
	var post_exit_lights_off: bool = true
	for l in rig.get_all_arc_lights():
		if l.light_energy > 0.0:
			post_exit_lights_off = false
	var post_exit_audio_off: bool = true
	for a in rig.get_all_audio_players():
		if a.playing:
			post_exit_audio_off = false
	check.call(
		post_exit_particles_off and post_exit_lights_off and post_exit_audio_off,
		"_exit_tree() disables all particles, lights, and audio players"
	)

	# 3. Free zone cleanly and verify rig is freed with zero leak
	zone.free()
	check.call(not is_instance_valid(rig), "Freeing SupplyRepairZone frees MechRig cleanly (no leak)")

	container.queue_free()
	await tree.process_frame


func test_geometry_alignment_rotated_ik_winch_crane_and_turntable(check: Callable) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var packed: PackedScene = ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "SupplyRepairZone.tscn failed to load")
		return

	var container := Node3D.new()
	container.name = "SupplyRigGeometryTestContainer"
	tree.root.add_child(container)

	var zone: SupplyRepairZone = packed.instantiate() as SupplyRepairZone
	zone.team_id = 0
	container.add_child(zone)
	zone.global_position = Vector3(-24.0, 0.0, 128.0)
	zone.rotation_degrees = Vector3(0.0, -15.0, 0.0)
	await tree.process_frame

	var rig: SupplyZoneMechRigScript = zone.get_mech_rig()
	check.call(rig != null, "MechRig available for rotated geometry test")
	if rig == null:
		container.queue_free()
		await tree.process_frame
		return

	# 1. Verify TurntableRing outer mesh corner radius < 4.50m and clears ShuttleLegE & CompressorBase
	var turntable_ring: Node3D = rig.get_node_or_null("TurntableRig/TurntableRing") as Node3D
	check.call(turntable_ring != null, "TurntableRig/TurntableRing exists")
	if turntable_ring != null:
		var max_outer_r: float = 0.0
		var corner_signs: PackedFloat32Array = PackedFloat32Array([-0.5, 0.5])
		for child in turntable_ring.get_children():
			if child is MeshInstance3D:
				var mi: MeshInstance3D = child as MeshInstance3D
				if mi.mesh is BoxMesh:
					var bsize: Vector3 = (mi.mesh as BoxMesh).size
					for sx in corner_signs:
						for sz in corner_signs:
							var corner_local := Vector3(bsize.x * sx, 0.0, bsize.z * sz)
							var corner_ring: Vector3 = mi.transform * corner_local
							max_outer_r = maxf(max_outer_r, Vector2(corner_ring.x, corner_ring.z).length())
		check.call(
			max_outer_r > 3.5 and max_outer_r < 4.50,
			"TurntableRing outer corner radius < 4.50m (got %.3fm)" % max_outer_r
		)

		var shuttle_leg_e: MeshInstance3D = rig.get_node_or_null("AmmoSupplyUnit/ShuttleLegE") as MeshInstance3D
		var compressor_base: MeshInstance3D = rig.get_node_or_null("HydraulicCoolingPlant/PistonCompressor/CompressorBase") as MeshInstance3D
		check.call(shuttle_leg_e != null and compressor_base != null, "ShuttleLegE and CompressorBase exist for clearance check")
		if shuttle_leg_e != null and shuttle_leg_e.mesh is BoxMesh:
			var leg_min_r: float = INF
			var leg_size: Vector3 = (shuttle_leg_e.mesh as BoxMesh).size
			for sx in corner_signs:
				for sz in corner_signs:
					var pt_world: Vector3 = shuttle_leg_e.to_global(Vector3(leg_size.x * sx, 0.0, leg_size.z * sz))
					var pt_rig: Vector3 = rig.to_local(pt_world)
					leg_min_r = minf(leg_min_r, Vector2(pt_rig.x, pt_rig.z).length())
			check.call(
				max_outer_r < leg_min_r,
				"TurntableRing outer radius (%.3fm) clears ShuttleLegE inner distance (%.3fm)" % [max_outer_r, leg_min_r]
			)
		if compressor_base != null and compressor_base.mesh is BoxMesh:
			var comp_min_r: float = INF
			var comp_size: Vector3 = (compressor_base.mesh as BoxMesh).size
			for sx in corner_signs:
				for sz in corner_signs:
					var pt_world: Vector3 = compressor_base.to_global(Vector3(comp_size.x * sx, 0.0, comp_size.z * sz))
					var pt_rig: Vector3 = rig.to_local(pt_world)
					comp_min_r = minf(comp_min_r, Vector2(pt_rig.x, pt_rig.z).length())
			check.call(
				max_outer_r < comp_min_r,
				"TurntableRing outer radius (%.3fm) clears CompressorBase inner distance (%.3fm)" % [max_outer_r, comp_min_r]
			)

	# 2. Verify WorkLampW/E sit above OverheadTrolley sweep envelope (max trolley Y ~= 7.13m)
	var lamp_w: Node3D = zone.get_node_or_null("IndustrialDetails/WorkLampW") as Node3D
	var lamp_e: Node3D = zone.get_node_or_null("IndustrialDetails/WorkLampE") as Node3D
	check.call(
		lamp_w != null and lamp_e != null and (lamp_w.position.y - 0.08) > 7.15 and (lamp_e.position.y - 0.08) > 7.15,
		"WorkLampW/E clear OverheadTrolley sweep envelope"
	)

	# 3. Rotated zone (-15 deg Y): verify all 3 IK arms converge nozzle_tip.global_position near target AT
	var mech := MockMech3D.new()
	mech.team_id = 0
	container.add_child(mech)
	mech.global_position = zone.to_global(Vector3(0.5, 0.0, -0.6))
	var mech_world_center: Vector3 = mech.global_position + Vector3(0.0, 2.0, 0.0)

	check.call(zone.register_mech(mech), "AT registers in -15 deg rotated SupplyRepairZone")

	var nozzle_nodes: Array[Marker3D] = [
		rig.get_node_or_null("SideArmWest/BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip") as Marker3D,
		rig.get_node_or_null("SideArmEast/BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip") as Marker3D,
		rig.get_node_or_null("OverheadCraneRig/OverheadTrolley/CeilingWeldingArm/BasePivot/YawTurret/ShoulderJoint/ElbowJoint/WristJoint/NozzleTip") as Marker3D,
	]
	var min_weld_dists: PackedFloat32Array = PackedFloat32Array([INF, INF, INF])
	var winch_drum: MeshInstance3D = rig.get_node_or_null("OverheadCraneRig/OverheadTrolley/WinchDrum") as MeshInstance3D
	var winch_axis_ok: bool = winch_drum != null
	var winch_rotated: bool = false
	var initial_winch_x: Vector3 = winch_drum.transform.basis.x.normalized() if winch_drum != null else Vector3.RIGHT

	for _i in range(60):
		rig.step_animation(0.05)
		for arm_idx in range(3):
			if rig.is_arm_welding(arm_idx) and nozzle_nodes[arm_idx] != null:
				var tip_world: Vector3 = nozzle_nodes[arm_idx].global_position
				var dist: float = tip_world.distance_to(mech_world_center)
				min_weld_dists[arm_idx] = minf(min_weld_dists[arm_idx], dist)
		if winch_drum != null:
			var shaft_axis: Vector3 = winch_drum.transform.basis.y.normalized()
			if absf(shaft_axis.dot(Vector3.BACK)) < 0.999:
				winch_axis_ok = false
			if winch_drum.transform.basis.x.normalized().dot(initial_winch_x) < 0.99:
				winch_rotated = true

	for arm_idx in range(3):
		check.call(
			min_weld_dists[arm_idx] < 1.6,
			"Rotated zone (-15 deg): Arm %d nozzle converges on AT world position (min dist=%.2fm)" % [arm_idx, min_weld_dists[arm_idx]]
		)

	check.call(
		winch_axis_ok and winch_rotated,
		"WinchDrum spins cleanly around its Z shaft axis without tilting/flipping"
	)

	# 4. Verify OverheadTrolley X stays strictly clamped within [-3.35, 3.35] for extreme AT positions
	var trolley: Node3D = rig.get_node_or_null("OverheadCraneRig/OverheadTrolley") as Node3D
	check.call(trolley != null, "OverheadTrolley node exists")
	mech.global_position = zone.to_global(Vector3(7.0, 0.0, 0.0))
	var max_crane_seen: float = -INF
	var clamp_ok: bool = true
	for _i in range(60):
		rig.step_animation(0.05)
		var cx: float = rig.get_crane_x()
		max_crane_seen = maxf(max_crane_seen, cx)
		if cx < -3.3501 or cx > 3.3501:
			clamp_ok = false
	check.call(
		clamp_ok and max_crane_seen > 3.0 and max_crane_seen <= 3.3501,
		"OverheadTrolley clamps positive X within [-3.35, 3.35] (max=%.3f)" % max_crane_seen
	)

	mech.global_position = zone.to_global(Vector3(-7.0, 0.0, 0.0))
	var min_crane_seen: float = INF
	for _i in range(60):
		rig.step_animation(0.05)
		var cx: float = rig.get_crane_x()
		min_crane_seen = minf(min_crane_seen, cx)
		if cx < -3.3501 or cx > 3.3501:
			clamp_ok = false
	check.call(
		clamp_ok and min_crane_seen < -3.0 and min_crane_seen >= -3.3501,
		"OverheadTrolley clamps negative X within [-3.35, 3.35] (min=%.3f)" % min_crane_seen
	)
	if trolley != null:
		check.call(
			absf(trolley.position.x) <= 3.3501,
			"OverheadTrolley node position.x stays within [-3.35, 3.35] (got %.3f)" % trolley.position.x
		)

	zone.unregister_mech(mech)
	container.queue_free()
	await tree.process_frame
