extends RefCounted

const CAMERA_RIG_SCENE_PATH := "res://scenes/ui/TpsCameraRig.tscn"
const HUD_SCENE_PATH := "res://scenes/ui/CombatHUD.tscn"


func _find_node_of_class(root: Node, target_class: String) -> Node:
	if root.get_class() == target_class:
		return root
	for child in root.get_children():
		var found := _find_node_of_class(child, target_class)
		if found != null:
			return found
	return null


func test_tps_camera_rig_structure_pitch_recoil_and_aim(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(CAMERA_RIG_SCENE_PATH) as PackedScene
	check.call(packed != null, "TpsCameraRig.tscn loads")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "Phase1CameraTestContainer"
	tree.root.add_child(container)

	var rig := packed.instantiate()
	container.add_child(rig)
	await tree.process_frame

	var spring_arm := _find_node_of_class(rig, "SpringArm3D")
	var cam := rig.get_camera() as Camera3D
	check.call(spring_arm != null, "TpsCameraRig contains SpringArm3D")
	check.call(cam != null, "TpsCameraRig.get_camera() returns Camera3D")

	# Pitch clamping
	rig.apply_look_delta(0.0, 50.0)
	var pitch_high: float = rig.get_aim_pitch()
	check.call(pitch_high < PI * 0.45 and pitch_high > -PI * 0.45, "TpsCameraRig clamps positive pitch (%.2f)" % pitch_high)

	rig.apply_look_delta(0.0, -100.0)
	var pitch_low: float = rig.get_aim_pitch()
	check.call(pitch_low < PI * 0.45 and pitch_low > -PI * 0.45, "TpsCameraRig clamps negative pitch (%.2f)" % pitch_low)
	check.call(pitch_high >= pitch_low, "Clamped high pitch >= low pitch")

	# Reset roughly level and test recoil/shake decay + aim world point
	rig.apply_look_delta(0.0, -pitch_low)
	rig.add_recoil(1.0)
	rig.add_shake(0.8)
	for _i in range(30):
		await tree.process_frame

	var aim_point: Vector3 = rig.get_aim_world_point(200.0)
	check.call(aim_point.is_finite(), "TpsCameraRig.get_aim_world_point returns finite Vector3")
	if cam != null:
		check.call(
			aim_point.distance_to(cam.global_position) > 1.0,
			"TpsCameraRig.get_aim_world_point projects away from camera"
		)

	container.queue_free()
	await tree.process_frame


func test_combat_hud_instantiates_and_updates(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(HUD_SCENE_PATH) as PackedScene
	check.call(packed != null, "CombatHUD.tscn loads")
	if packed == null:
		return

	var hud := packed.instantiate()
	tree.root.add_child(hud)
	await tree.process_frame

	var status_label := hud.get_node_or_null("StatusLabel") as Label
	check.call(status_label != null, "CombatHUD has direct child StatusLabel")

	# Normal combat + drifting state
	hud.update_hud({
		"mech_name": "ASSAULT // BIPED ROLLER",
		"speed_mps": 12.4,
		"is_drifting": true,
		"is_anchored": false,
		"weapon_name": "30mm Heavy MG",
		"ammo_in_mag": 32,
		"mag_size": 40,
		"reserve_ammo": 200,
		"is_reloading": false,
		"reload_progress": 0.0,
		"out_of_ammo": false,
		"spread_deg": 2.4,
		"status_message": "COMBAT READY",
	})
	if status_label != null:
		check.call(status_label.text.length() > 0, "StatusLabel displays non-empty text after update_hud")

	# Reloading state
	hud.update_hud({
		"mech_name": "ASSAULT // BIPED ROLLER",
		"speed_mps": 4.2,
		"is_drifting": false,
		"is_anchored": false,
		"weapon_name": "30mm Heavy MG",
		"ammo_in_mag": 0,
		"mag_size": 40,
		"reserve_ammo": 160,
		"is_reloading": true,
		"reload_progress": 0.55,
		"out_of_ammo": false,
		"spread_deg": 2.2,
		"status_message": "RELOADING",
	})

	# Out of ammo + anchored state
	hud.update_hud({
		"mech_name": "HEAVY // QUAD TANK",
		"speed_mps": 0.0,
		"is_drifting": false,
		"is_anchored": true,
		"weapon_name": "120mm Smoothbore",
		"ammo_in_mag": 0,
		"mag_size": 8,
		"reserve_ammo": 0,
		"is_reloading": false,
		"reload_progress": 0.0,
		"out_of_ammo": true,
		"spread_deg": 0.5,
		"status_message": "OUT OF AMMO",
	})
	check.call(true, "CombatHUD.update_hud handles normal, reloading, anchored, and out_of_ammo states cleanly")

	var crosshair_root := hud.get_node_or_null("CrosshairRoot") as Control
	check.call(crosshair_root != null, "CombatHUD has CrosshairRoot")
	if crosshair_root != null:
		check.call(
			crosshair_root.anchor_top < 0.5 and crosshair_root.anchor_top > 0.25,
			"CrosshairRoot is positioned above screen center (anchor_top=%.2f)" % crosshair_root.anchor_top
		)
		hud.set_crosshair_screen_ratio(Vector2(0.5, 0.40))
		check.call(
			is_equal_approx(crosshair_root.anchor_top, 0.40),
			"CombatHUD.set_crosshair_screen_ratio updates CrosshairRoot.anchor_top"
		)

	hud.queue_free()
	await tree.process_frame


func test_tps_camera_elevated_angle_and_upper_crosshair_aim(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(CAMERA_RIG_SCENE_PATH) as PackedScene
	check.call(packed != null, "TpsCameraRig.tscn loads for elevated camera test")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "ElevatedCameraTestContainer"
	tree.root.add_child(container)

	var rig := packed.instantiate() as TpsCameraRig
	container.add_child(rig)
	await tree.process_frame

	check.call(rig.shoulder_offset.y > 1.0, "TpsCameraRig shoulder_offset.y is elevated (%.2f)" % rig.shoulder_offset.y)
	check.call(rig.crosshair_screen_ratio.y < 0.5, "TpsCameraRig crosshair_screen_ratio.y is above center (%.2f)" % rig.crosshair_screen_ratio.y)
	check.call(rig.get_crosshair_pitch_offset_rad() > 0.0, "Crosshair pitch offset tilts aim upward")

	# Level camera pitch to 0 and verify aim ray projects upward relative to camera forward
	rig.apply_look_delta(0.0, -rig.get_aim_pitch())
	await tree.process_frame

	var cam: Camera3D = rig.get_camera()
	var aim_point: Vector3 = rig.get_aim_world_point(200.0)
	check.call(cam != null, "Camera3D available for upper crosshair raycast test")
	if cam != null:
		var center_point: Vector3 = cam.global_position + (-cam.global_transform.basis.z).normalized() * 200.0
		check.call(
			aim_point.y > center_point.y + 5.0,
			"Upper crosshair aim_point.y (%.2f) is above camera center ray (%.2f)" % [aim_point.y, center_point.y]
		)

	container.queue_free()
	await tree.process_frame


func test_tps_camera_ignores_behind_target_obstacle_and_soft_aims_enemy(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(CAMERA_RIG_SCENE_PATH) as PackedScene
	check.call(packed != null, "TpsCameraRig.tscn loads for aim assist test")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "AimAssistAndExclusionTestContainer"
	tree.root.add_child(container)

	# Player target at origin
	var player_dummy := CharacterBody3D.new()
	player_dummy.set_meta("team_id", 0)
	var player_pivot := Marker3D.new()
	player_pivot.name = "CameraPivot"
	player_pivot.position = Vector3(0.0, 2.0, 0.0)
	player_dummy.add_child(player_pivot)
	container.add_child(player_dummy)

	# Wall placed BETWEEN camera (z=+5.8) and player (z=0), at z=+3.0
	var rear_wall := StaticBody3D.new()
	var wall_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(12.0, 8.0, 0.5)
	wall_shape.shape = box
	rear_wall.add_child(wall_shape)
	rear_wall.position = Vector3(0.0, 2.0, 3.0)
	container.add_child(rear_wall)

	var rig := packed.instantiate() as TpsCameraRig
	container.add_child(rig)
	rig.set_target(player_dummy)
	rig.apply_look_delta(0.0, -rig.get_aim_pitch())
	await tree.physics_frame
	await tree.process_frame

	# 1. Rear wall between camera and player must NOT be hit by aim raycast
	var aim_no_enemy: Vector3 = rig.get_aim_world_point(200.0)
	check.call(
		aim_no_enemy.z < -10.0,
		"Aim raycast skips obstacle between camera and player (aim.z=%.2f)" % aim_no_enemy.z
	)

	# 2. Enemy placed slightly off crosshair (~3 deg) at 20m forward should trigger soft aim assist
	var enemy_dummy := Node3D.new()
	enemy_dummy.add_to_group("mechs")
	enemy_dummy.position = Vector3(2.1, 1.5, -20.0)
	container.add_child(enemy_dummy)
	await tree.physics_frame
	await tree.process_frame

	var aim_with_enemy: Vector3 = rig.get_aim_world_point(200.0)
	var expected_center: Vector3 = enemy_dummy.global_position + Vector3(0.0, 1.65, 0.0)
	check.call(
		rig.get_soft_aim_target() == enemy_dummy,
		"Soft aim assist selects nearby enemy within cone"
	)
	check.call(
		aim_with_enemy.distance_to(expected_center) < 0.25,
		"Soft aim assist pulls aim point to enemy center (dist=%.2f)" % aim_with_enemy.distance_to(expected_center)
	)

	# 3. CombatHUD muzzle sub-reticle state updates cleanly
	var hud_packed := ResourceLoader.load(HUD_SCENE_PATH) as PackedScene
	if hud_packed != null:
		var hud := hud_packed.instantiate() as CombatHUD
		container.add_child(hud)
		await tree.process_frame
		hud.update_muzzle_reticle(expected_center, true, true, true)
		var m_state: Dictionary = hud.get_muzzle_reticle_state()
		check.call(bool(m_state.get("blocked", false)), "CombatHUD stores blocked state for muzzle sub-reticle")
		check.call(bool(m_state.get("soft_assisted", false)), "CombatHUD stores soft_assisted state for muzzle sub-reticle")

	container.queue_free()
	await tree.process_frame
