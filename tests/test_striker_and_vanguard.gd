extends RefCounted

const MUSCLE_MECH_SCENE_PATH := "res://scenes/mechs/MuscleBipedMech.tscn"
const HEAVY_BIPED_SCENE_PATH := "res://scenes/mechs/HeavyBipedMech.tscn"
const STRIKER_PRESET_PATH := "res://data/mechs/striker_preset.tres"
const VANGUARD_PRESET_PATH := "res://data/mechs/vanguard_preset.tres"
const ROTARY_MG_PATH := "res://data/weapons/rotary_mg.tres"
const LAND_SMOOTHBORE_PATH := "res://data/weapons/land_smoothbore.tres"


func _build_flat_arena(tree: SceneTree) -> Node3D:
	var arena := Node3D.new()
	arena.name = "StrikerVanguardArena"
	tree.root.add_child(arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var floor_col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120.0, 2.0, 120.0)
	floor_col.shape = box
	floor_col.position = Vector3(0.0, -1.0, 0.0)
	floor_body.add_child(floor_col)
	arena.add_child(floor_body)
	return arena


func test_new_presets_and_weapons_load_and_validate(check: Callable) -> void:
	var striker_preset := ResourceLoader.load(STRIKER_PRESET_PATH) as MechPresetData
	var vanguard_preset := ResourceLoader.load(VANGUARD_PRESET_PATH) as MechPresetData
	check.call(striker_preset != null and striker_preset.is_valid(), "striker_preset.tres loads and passes is_valid()")
	check.call(vanguard_preset != null and vanguard_preset.is_valid(), "vanguard_preset.tres loads and passes is_valid()")

	var rotary := ResourceLoader.load(ROTARY_MG_PATH) as WeaponData
	var land_sb := ResourceLoader.load(LAND_SMOOTHBORE_PATH) as WeaponData
	check.call(rotary != null and rotary.is_valid() and rotary.weapon_id == "rotary_mg", "rotary_mg.tres loads and passes is_valid()")
	check.call(land_sb != null and land_sb.is_valid() and land_sb.weapon_id == "land_smoothbore", "land_smoothbore.tres loads and passes is_valid()")
	if land_sb != null and rotary != null:
		check.call(land_sb.is_explosive and land_sb.blast_radius > 0.0, "200mm land_smoothbore is explosive with positive blast_radius")
		check.call(rotary.fire_rate > 10.0, "25mm rotary_mg has high fire_rate (%.1f)" % rotary.fire_rate)


func test_muscle_biped_walking_animation_no_turnpick_and_rotary_fire(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _build_flat_arena(tree)

	var packed := ResourceLoader.load(MUSCLE_MECH_SCENE_PATH) as PackedScene
	check.call(packed != null, "MuscleBipedMech.tscn loads")
	if packed == null:
		arena.queue_free()
		await tree.process_frame
		return

	var mech := packed.instantiate() as MuscleBipedMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.05, 0.0)
	await tree.physics_frame
	await tree.physics_frame

	check.call(mech.mech_type == "biped_muscle", "MuscleBipedMech sets mech_type == 'biped_muscle'")
	check.call(mech.get_turn_pick() == null, "MuscleBipedMech has no TurnPickComponent (bipedal walking)")
	check.call(mech.max_strafe_speed >= mech.max_forward_speed * 0.70, "MuscleBipedMech has high strafe ratio")

	var leg_anim: LegSuspensionAnimator = mech.get_leg_animator()
	check.call(leg_anim != null and leg_anim.mode == "muscle_biped", "MuscleBipedMech LegSuspensionAnimator mode is 'muscle_biped'")

	# Simulate walking forward and verify opposite-phase thigh swing
	var rot_samples_diff: Array[float] = []
	for _i in range(28):
		var inp := MechInputState.new()
		inp.move_dir = Vector2(0.0, 1.0)
		inp.aim_yaw = 0.0
		mech.apply_input(inp, 1.0 / 60.0)
		await tree.physics_frame
		if leg_anim != null:
			rot_samples_diff.append(leg_anim.get_left_upper_angle_rad() - leg_anim.get_right_upper_angle_rad())

	var max_abs_diff: float = 0.0
	for d in rot_samples_diff:
		max_abs_diff = maxf(max_abs_diff, absf(d))
	check.call(mech.velocity.length() > 8.0, "MuscleBipedMech accelerates smoothly when walking (speed=%.2f)" % mech.velocity.length())
	check.call(max_abs_diff > 0.12, "MuscleBipedMech left and right legs swing in opposite phase during walk (max diff=%.3f rad)" % max_abs_diff)

	# Fire rotary_mg weapon
	var rotary := ResourceLoader.load(ROTARY_MG_PATH) as WeaponData
	if rotary != null and mech.weapon_controller != null:
		mech.weapon_controller.apply_weapon_data(rotary)
		var mag_before: int = mech.weapon_controller.ammo_in_mag
		var fire_inp := MechInputState.new()
		fire_inp.fire_pressed = true
		mech.apply_input(fire_inp, 1.0 / 60.0)
		await tree.physics_frame
		check.call(mech.weapon_controller.ammo_in_mag < mag_before, "MuscleBipedMech fires rotary_mg")

	arena.queue_free()
	await tree.process_frame


func test_heavy_biped_armor_turnpick_and_land_smoothbore(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _build_flat_arena(tree)

	var packed := ResourceLoader.load(HEAVY_BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "HeavyBipedMech.tscn loads")
	if packed == null:
		arena.queue_free()
		await tree.process_frame
		return

	var mech := packed.instantiate() as HeavyBipedMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.05, 0.0)
	await tree.physics_frame
	await tree.physics_frame

	check.call(mech.mech_type == "biped_heavy", "HeavyBipedMech sets mech_type == 'biped_heavy'")
	check.call(mech.get_turn_pick() != null, "HeavyBipedMech keeps TurnPickComponent for heavy roller pivot")
	var pdc: PartDamageComponent = mech.get_part_damage_component()
	check.call(pdc != null and pdc.max_torso_hp >= 400.0, "HeavyBipedMech has high torso armor HP (%.0f)" % (pdc.max_torso_hp if pdc != null else 0.0))

	# Roller sprint then trigger Turn-Pick reverse brake
	for _i in range(25):
		var fwd := MechInputState.new()
		fwd.move_dir = Vector2(0.0, 1.0)
		mech.apply_input(fwd, 1.0 / 60.0)
		await tree.physics_frame

	var tp_triggered: bool = false
	for _i in range(12):
		var rev := MechInputState.new()
		rev.move_dir = Vector2(0.4, -1.0)
		mech.apply_input(rev, 1.0 / 60.0)
		await tree.physics_frame
		if mech.is_turnpicking():
			tp_triggered = true
			break
	check.call(tp_triggered, "HeavyBipedMech triggers Turn-Pick on sharp reverse maneuver")

	# Fire 200mm land_smoothbore
	var land_sb := ResourceLoader.load(LAND_SMOOTHBORE_PATH) as WeaponData
	if land_sb != null and mech.weapon_controller != null:
		mech.weapon_controller.apply_weapon_data(land_sb)
		var mag_before: int = mech.weapon_controller.ammo_in_mag
		var fire_inp := MechInputState.new()
		fire_inp.fire_pressed = true
		mech.apply_input(fire_inp, 1.0 / 60.0)
		await tree.physics_frame
		check.call(mech.weapon_controller.ammo_in_mag == mag_before - 1, "HeavyBipedMech fires 200mm land_smoothbore")

	arena.queue_free()
	await tree.process_frame


func test_cross_assembly_vanguard_torso_with_muscle_legs(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(HEAVY_BIPED_SCENE_PATH) as PackedScene
	if packed == null:
		check.call(false, "HeavyBipedMech.tscn loads for cross-assembly")
		return

	var mech := packed.instantiate() as MechBase
	tree.root.add_child(mech)
	await tree.process_frame

	var assembler: ATAssembler = mech.get_at_assembler()
	check.call(assembler != null, "HeavyBipedMech has ATAssembler")
	if assembler != null:
		var ok_t: bool = assembler.equip_part_by_path("res://data/parts/torso_vanguard.tres")
		var ok_l: bool = assembler.equip_part_by_path("res://data/parts/leg_biped_muscle.tres")
		check.call(ok_t and ok_l, "Cross-assembly swaps torso_vanguard + leg_biped_muscle")
		var leg_anim: LegSuspensionAnimator = mech.get_node_or_null("LegSuspensionAnimator") as LegSuspensionAnimator
		check.call(leg_anim != null and leg_anim.mode == "muscle_biped", "ATAssembler switches LegSuspensionAnimator mode to 'muscle_biped'")

	mech.queue_free()
	await tree.process_frame
