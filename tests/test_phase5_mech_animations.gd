extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const REVERSE_JOINT_SCENE_PATH := "res://scenes/mechs/ReverseJointBipedMech.tscn"
const REVERSE_JOINT_PRESET_PATH := "res://data/mechs/reverse_joint_preset.tres"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const DT := 1.0 / 60.0


func _make_input(
	move_dir: Vector2 = Vector2.ZERO,
	aim_yaw: float = 0.0,
	aim_pitch: float = 0.0,
	fire_pressed: bool = false,
	anchor_pressed: bool = false
) -> MechInputState:
	var state := MechInputState.new()
	state.move_dir = move_dir
	state.aim_yaw = aim_yaw
	state.aim_pitch = aim_pitch
	state.fire_pressed = fire_pressed
	state.anchor_pressed = anchor_pressed
	return state


func _create_flat_arena(tree: SceneTree, arena_name: String) -> Node3D:
	var arena := Node3D.new()
	arena.name = arena_name
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(120.0, 2.0, 120.0)
	floor_col.shape = floor_box
	floor_body.add_child(floor_col)
	floor_body.position = Vector3(0.0, -1.0, 0.0)
	arena.add_child(floor_body)
	tree.root.add_child(arena)
	return arena


func _cleanup_node(tree: SceneTree, node: Node) -> void:
	if is_instance_valid(node):
		node.queue_free()
	await tree.process_frame


func test_biped_standard_knee_landing_and_recoil_suspension(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads")
	if packed == null:
		return

	var arena := _create_flat_arena(tree, "BipedSuspensionArena")
	var mech := packed.instantiate() as BipedRollerMech
	arena.add_child(mech)
	await tree.physics_frame

	var anim: LegSuspensionAnimator = mech.get_leg_animator()
	check.call(anim != null, "BipedRollerMech has LegSuspensionAnimator")
	if anim == null:
		await _cleanup_node(tree, arena)
		return
	check.call(anim.mode == "standard_biped", "BipedRollerMech uses standard_biped mode")

	var left_knee := mech.get_node_or_null("LowerBody/LeftLeg/UpperLeg/KneePivot") as Node3D
	var right_knee := mech.get_node_or_null("LowerBody/RightLeg/UpperLeg/KneePivot") as Node3D
	check.call(left_knee != null and right_knee != null, "BipedRollerMech has articulated Left/Right KneePivot nodes")

	# Drop from height to test landing shock absorption
	mech.global_position = Vector3(0.0, 2.5, 0.0)
	mech.velocity = Vector3.ZERO
	var idle_input := _make_input()
	var peak_comp: float = 0.0
	var peak_knee_bend: float = 0.0
	var min_knee_rot_x: float = 0.0

	for _i in range(70):
		mech.apply_input(idle_input, DT)
		await tree.physics_frame
		peak_comp = maxf(peak_comp, anim.get_compression())
		if absf(anim.get_knee_bend_rad()) > absf(peak_knee_bend):
			peak_knee_bend = anim.get_knee_bend_rad()
		if left_knee != null:
			min_knee_rot_x = minf(min_knee_rot_x, left_knee.rotation.x)

	check.call(peak_comp > 0.05, "BipedRollerMech compresses suspension on landing (peak=%.3f > 0.05)" % peak_comp)
	check.call(absf(peak_knee_bend) > 0.05, "BipedRollerMech bends knees on landing (bend=%.3f rad)" % peak_knee_bend)
	check.call(min_knee_rot_x < -0.45, "BipedRollerMech LeftKneePivot flexes on landing (min_rot_x=%.3f)" % min_knee_rot_x)

	# Allow suspension to spring back toward 0
	for _i in range(90):
		mech.apply_input(idle_input, DT)
		await tree.physics_frame

	var settled_comp: float = anim.get_compression()
	check.call(settled_comp < 0.05, "BipedRollerMech suspension springs back toward 0 (settled=%.3f < 0.05)" % settled_comp)

	# Fire weapon and verify recoil shock absorption
	var fire_input := _make_input(Vector2.ZERO, 0.0, 0.0, true, false)
	var recoil_peak: float = 0.0
	var recoil_bend: float = 0.0
	for _i in range(25):
		mech.apply_input(fire_input, DT)
		await tree.physics_frame
		recoil_peak = maxf(recoil_peak, anim.get_compression())
		if absf(anim.get_knee_bend_rad()) > absf(recoil_bend):
			recoil_bend = anim.get_knee_bend_rad()

	check.call(recoil_peak > 0.05, "BipedRollerMech compresses suspension on weapon fire (peak=%.3f > 0.05)" % recoil_peak)
	check.call(absf(recoil_bend) > 0.02, "BipedRollerMech bends knees on weapon fire (bend=%.3f rad)" % recoil_bend)

	await _cleanup_node(tree, arena)


func test_reverse_joint_biped_preset_knee_damage_and_movement(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var preset := ResourceLoader.load(REVERSE_JOINT_PRESET_PATH) as MechPresetData
	check.call(preset != null, "reverse_joint_preset.tres loads as MechPresetData")
	if preset == null:
		return

	check.call(preset.role_id == "recon", "Reverse-joint preset role_id is recon")
	check.call(preset.chassis_type == "biped_reverse", "Reverse-joint preset chassis_type is biped_reverse")
	check.call(preset.mech_scene_path == REVERSE_JOINT_SCENE_PATH, "Reverse-joint preset points to ReverseJointBipedMech.tscn")

	var packed := ResourceLoader.load(preset.mech_scene_path) as PackedScene
	check.call(packed != null, "ReverseJointBipedMech.tscn loads")
	if packed == null:
		return

	var arena := _create_flat_arena(tree, "ReverseJointArena")
	var mech := packed.instantiate() as ReverseJointBipedMech
	arena.add_child(mech)
	await tree.physics_frame

	mech.apply_preset(preset)
	check.call(mech.get_role_id() == "recon", "ReverseJointBipedMech applies recon role_id")
	check.call(mech.get_mech_type() == "biped_reverse", "ReverseJointBipedMech mech_type is biped_reverse")

	var anim: LegSuspensionAnimator = mech.get_leg_animator()
	check.call(anim != null and anim.mode == "reverse_joint", "ReverseJointBipedMech uses reverse_joint LegSuspensionAnimator")
	if anim == null:
		await _cleanup_node(tree, arena)
		return

	var left_upper := mech.get_node_or_null("LowerBody/LeftLeg/UpperLeg") as Node3D
	var left_knee := mech.get_node_or_null("LowerBody/LeftLeg/UpperLeg/KneePivot") as Node3D
	check.call(left_upper != null and left_knee != null, "ReverseJointBipedMech has articulated UpperLeg and KneePivot")

	# Reverse-joint silhouette: thigh angles backward (-X) and knee bends forward (+X)
	if left_upper != null and left_knee != null:
		check.call(left_upper.rotation.x < -0.2, "ReverseJointBipedMech thigh angles backward (rot_x=%.3f < -0.2)" % left_upper.rotation.x)
		check.call(left_knee.rotation.x > 0.4, "ReverseJointBipedMech reverse knee angles forward (rot_x=%.3f > 0.4)" % left_knee.rotation.x)

	# Shock impulse bends reverse knee and rebounds
	var rest_knee_rot: float = left_knee.rotation.x if left_knee != null else 0.0
	anim.apply_shock_impulse(0.8)
	var peak_comp: float = 0.0
	var peak_bend: float = 0.0
	var max_knee_rot: float = rest_knee_rot
	var idle_input := _make_input()
	for _i in range(30):
		mech.apply_input(idle_input, DT)
		await tree.physics_frame
		peak_comp = maxf(peak_comp, anim.get_compression())
		peak_bend = maxf(peak_bend, anim.get_knee_bend_rad())
		if left_knee != null:
			max_knee_rot = maxf(max_knee_rot, left_knee.rotation.x)

	check.call(peak_comp > 0.15, "ReverseJointBipedMech compresses on shock impulse (peak=%.3f > 0.15)" % peak_comp)
	check.call(peak_bend > 0.05, "ReverseJointBipedMech bends reverse knee on shock (bend=%.3f rad)" % peak_bend)
	check.call(max_knee_rot > rest_knee_rot + 0.1, "ReverseJointBipedMech KneePivot increases positive flex on shock")

	# Movement check
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	mech.velocity = Vector3.ZERO
	var start_pos := mech.global_position
	var fwd_input := _make_input(Vector2(0.0, 1.0), 0.0)
	for _i in range(45):
		mech.apply_input(fwd_input, DT)
		await tree.physics_frame
	var travel_dist := start_pos.distance_to(mech.global_position)
	check.call(travel_dist > 5.0, "ReverseJointBipedMech moves agilely forward (dist=%.2f > 5.0)" % travel_dist)

	# Part damage check (3 hitboxes + legs damage penalty)
	var hitboxes: Array[Node] = mech.find_children("", "PartHitbox", true, false)
	check.call(hitboxes.size() >= 3, "ReverseJointBipedMech has 3 PartHitbox nodes (got %d)" % hitboxes.size())
	var pdc: PartDamageComponent = mech.get_part_damage_component()
	check.call(pdc != null, "ReverseJointBipedMech has PartDamageComponent")
	if pdc != null:
		mech.apply_part_damage("legs", preset.max_legs_hp + 50.0)
		check.call(pdc.is_part_broken("legs"), "ReverseJointBipedMech legs break at 0 HP")
		check.call(pdc.get_move_speed_multiplier() < 0.7, "Broken legs apply move speed penalty on ReverseJointBipedMech")

	await _cleanup_node(tree, arena)


func test_quad_tank_four_leg_shock_absorption(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(QUAD_SCENE_PATH) as PackedScene
	check.call(packed != null, "QuadTankMech.tscn loads")
	if packed == null:
		return

	var arena := _create_flat_arena(tree, "QuadSuspensionArena")
	var mech := packed.instantiate() as QuadTankMech
	arena.add_child(mech)
	await tree.physics_frame

	var anim: LegSuspensionAnimator = mech.get_leg_animator()
	check.call(anim != null and anim.mode == "quad_tank", "QuadTankMech has quad_tank LegSuspensionAnimator")
	if anim == null:
		await _cleanup_node(tree, arena)
		return

	var leg_names := ["LegFL", "LegFR", "LegRL", "LegRR"]
	var knees: Array[Node3D] = []
	var rest_rot_z: Array[float] = []
	for leg_name: String in leg_names:
		var knee := mech.get_node_or_null("LowerBody/%s/UpperStrut/KneePivot" % leg_name) as Node3D
		check.call(knee != null, "QuadTankMech has %s/UpperStrut/KneePivot" % leg_name)
		if knee != null:
			knees.append(knee)
			rest_rot_z.append(knee.rotation.z)

	# Drop from height to test 4-leg landing shock absorption
	mech.global_position = Vector3(0.0, 2.2, 0.0)
	mech.velocity = Vector3.ZERO
	var idle_input := _make_input()
	var peak_comp: float = 0.0
	var max_knee_delta: Array[float] = [0.0, 0.0, 0.0, 0.0]

	for _i in range(65):
		mech.apply_input(idle_input, DT)
		await tree.physics_frame
		peak_comp = maxf(peak_comp, anim.get_compression())
		for idx in range(knees.size()):
			var diff: float = absf(knees[idx].rotation.z - rest_rot_z[idx])
			max_knee_delta[idx] = maxf(max_knee_delta[idx], diff)

	check.call(peak_comp > 0.05, "QuadTankMech compresses suspension on landing (peak=%.3f > 0.05)" % peak_comp)
	for idx in range(knees.size()):
		check.call(
			max_knee_delta[idx] > 0.04,
			"QuadTankMech %s knee flexes on landing shock (delta_rot_z=%.3f > 0.04)" % [leg_names[idx], max_knee_delta[idx]]
		)

	# Settle back to rest
	for _i in range(85):
		mech.apply_input(idle_input, DT)
		await tree.physics_frame
	check.call(anim.get_compression() < 0.05, "QuadTankMech suspension springs back toward 0 (settled=%.3f)" % anim.get_compression())

	# Fire 105mm cannon and confirm recoil compresses 4-leg suspension
	var fire_input := _make_input(Vector2.ZERO, 0.0, 0.0, true, false)
	var recoil_peak: float = 0.0
	for _i in range(25):
		mech.apply_input(fire_input, DT)
		await tree.physics_frame
		recoil_peak = maxf(recoil_peak, anim.get_compression())

	check.call(recoil_peak > 0.05, "QuadTankMech compresses 4-leg suspension on cannon recoil (peak=%.3f > 0.05)" % recoil_peak)

	await _cleanup_node(tree, arena)
