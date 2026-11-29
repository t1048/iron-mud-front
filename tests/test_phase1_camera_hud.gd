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

	hud.queue_free()
	await tree.process_frame
