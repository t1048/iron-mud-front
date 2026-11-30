extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"


func test_weathering_component_initializes_clean_and_tracks_armor_materials(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	for scene_path: String in [BIPED_SCENE_PATH, QUAD_SCENE_PATH]:
		var packed := ResourceLoader.load(scene_path) as PackedScene
		check.call(packed != null, "Scene loads for weathering init test: %s" % scene_path)
		if packed == null:
			continue

		var mech := packed.instantiate() as MechBase
		tree.root.add_child(mech)
		await tree.process_frame

		var comp: MechWeatheringComponent = mech.get_weathering_component()
		check.call(comp != null, "%s has MechWeatheringComponent" % mech.name)
		if comp != null:
			var state: Dictionary = comp.get_weathering_state()
			check.call(float(state["rust_level"]) <= 0.01, "%s starts nearly rust-free (got %.4f)" % [mech.name, float(state["rust_level"])])
			check.call(is_zero_approx(float(state["mud_level"])), "%s starts with mud_level == 0" % mech.name)
			check.call(is_zero_approx(float(state["soot_level"])), "%s starts with soot_level == 0" % mech.name)
			check.call(int(state["scorch_upper_count"]) == 0 and int(state["scorch_lower_count"]) == 0, "%s starts with 0 scorch marks" % mech.name)
			check.call(int(state["tracked_material_count"]) >= 5, "%s tracks >=5 armor ShaderMaterials (got %d)" % [mech.name, int(state["tracked_material_count"])])

			var mats: Array[ShaderMaterial] = comp.get_tracked_materials()
			if not mats.is_empty():
				var first_mat: ShaderMaterial = mats[0]
				check.call(float(first_mat.get_shader_parameter("rust_amount")) <= 0.10, "%s initial rust_amount is low" % mech.name)
				check.call(float(first_mat.get_shader_parameter("mud_amount")) <= 0.10, "%s initial mud_amount is low" % mech.name)
				check.call(is_zero_approx(float(first_mat.get_shader_parameter("soot_amount"))), "%s initial soot_amount is 0" % mech.name)

		mech.queue_free()
		await tree.process_frame


func test_combat_actions_accumulate_rust_mud_soot_and_scorch_marks(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for weathering accumulation test")
	if packed == null:
		return

	var mech := packed.instantiate() as MechBase
	tree.root.add_child(mech)
	await tree.process_frame

	var comp: MechWeatheringComponent = mech.get_weathering_component()
	check.call(comp != null, "MechWeatheringComponent available")
	if comp == null:
		mech.queue_free()
		await tree.process_frame
		return

	# 1. Ground travel accumulates rust (time) and mud (distance), and drifting accelerates mud.
	comp.step_weathering(2.0, 10.0, true, false)
	var mud_after_normal: float = comp.mud_level
	var rust_after_time: float = comp.rust_level
	check.call(rust_after_time > 0.0, "Time elapsed in combat increases rust_level (%.4f)" % rust_after_time)
	check.call(mud_after_normal > 0.0, "Ground travel increases mud_level (%.4f)" % mud_after_normal)

	comp.step_weathering(2.0, 10.0, true, true)
	var drift_mud_delta: float = comp.mud_level - mud_after_normal
	check.call(drift_mud_delta > mud_after_normal * 1.5, "Drifting accumulates mud faster than normal travel (drift=%.4f vs normal=%.4f)" % [drift_mud_delta, mud_after_normal])

	# 2. Turn-pick ground plant splashes extra mud.
	var mud_before_tp: float = comp.mud_level
	comp.record_turnpick_impact()
	check.call(comp.mud_level > mud_before_tp, "TurnPick impact adds mud burst")

	# 3. Weapon firing accumulates black carbon / gunpowder soot.
	var soot_before_fire: float = comp.soot_level
	mech.weapon_fired.emit(1.2)
	mech.weapon_fired.emit(1.2)
	mech.weapon_fired.emit(1.2)
	check.call(comp.soot_level > soot_before_fire, "Weapon firing accumulates soot_level (%.4f)" % comp.soot_level)

	# 4. Taking combat hits accumulates rust + soot and stamps localized scorch marks.
	var rust_before_hit: float = comp.rust_level
	var soot_before_hit: float = comp.soot_level
	mech.apply_part_damage(PartDamageComponent.PART_TORSO, 25.0)
	mech.record_combat_impact(PartDamageComponent.PART_TORSO, 25.0, mech.global_position + Vector3(0.3, 1.8, -0.5))
	mech.apply_part_damage(PartDamageComponent.PART_LEGS, 20.0)
	mech.record_combat_impact(PartDamageComponent.PART_LEGS, 20.0, mech.global_position + Vector3(-0.2, 0.7, -0.3))

	check.call(comp.rust_level > rust_before_hit, "Combat damage accelerates rust_level")
	check.call(comp.soot_level > soot_before_hit, "Combat damage accumulates soot_level")
	var state_after_hits: Dictionary = comp.get_weathering_state()
	check.call(int(state_after_hits["scorch_upper_count"]) == 1, "Upper body recorded 1 scorch mark")
	check.call(int(state_after_hits["scorch_lower_count"]) == 1, "Lower body recorded 1 scorch mark")

	# 5. Scorch mark ring buffer caps at MAX_SCORCH_MARKS (8).
	for i in range(10):
		mech.record_combat_impact(PartDamageComponent.PART_TORSO, 15.0, mech.global_position + Vector3(0.1 * float(i), 1.6, -0.4))
	check.call(int(comp.get_weathering_state()["scorch_upper_count"]) == MechWeatheringComponent.MAX_SCORCH_MARKS, "Upper scorch count caps at 8")

	# 6. Shader uniforms reflect accumulated rust, mud, mud_height, soot, and scorch_count,
	#    while keeping mud height capped to knee level (<= 1.0m) and rust/grime within restrained bounds.
	var mats: Array[ShaderMaterial] = comp.get_tracked_materials()
	check.call(not mats.is_empty(), "Tracked armor materials present after combat")
	var saw_upper_scorch: bool = false
	for mat: ShaderMaterial in mats:
		var r_amt: float = float(mat.get_shader_parameter("rust_amount"))
		var m_amt: float = float(mat.get_shader_parameter("mud_amount"))
		var m_h: float = float(mat.get_shader_parameter("mud_height"))
		var s_amt: float = float(mat.get_shader_parameter("soot_amount"))
		check.call(r_amt > comp.base_rust_amount and r_amt <= comp.max_rust_amount + 0.001, "Shader rust_amount increased within restrained cap")
		check.call(m_amt > 0.0 and m_amt <= comp.max_mud_amount + 0.001, "Shader mud_amount increased within cap")
		check.call(m_h > comp.base_mud_height and m_h <= 1.05, "Shader mud_height rose but stays below knee level (got %.2f)" % m_h)
		check.call(s_amt > 0.0, "Shader soot_amount increased above 0")
		if int(mat.get_shader_parameter("scorch_count")) == MechWeatheringComponent.MAX_SCORCH_MARKS:
			saw_upper_scorch = true
	check.call(saw_upper_scorch, "Upper armor ShaderMaterials received scorch_count == 8")

	# 6b. Passive time alone (60s without damage) must NOT heavily rust the mech.
	comp.reset_weathering()
	comp.step_weathering(60.0, 0.0, true, false)
	check.call(comp.rust_level < 0.05, "60s idle without damage stays nearly rust-free (got %.4f)" % comp.rust_level)
	# Re-apply some damage before repair check.
	comp.record_damage(PartDamageComponent.PART_TORSO, 40.0)
	comp.step_weathering(4.0, 10.0, true, false)
	comp.record_weapon_fired(1.0)

	# 7. Repairing the same mech preserves its accumulated battle weathering.
	var rust_before_repair: float = comp.rust_level
	var mud_before_repair: float = comp.mud_level
	var soot_before_repair: float = comp.soot_level
	mech.repair_all(50.0)
	check.call(is_equal_approx(comp.rust_level, rust_before_repair), "Repair preserves rust_level on the same mech")
	check.call(is_equal_approx(comp.mud_level, mud_before_repair), "Repair preserves mud_level on the same mech")
	check.call(is_equal_approx(comp.soot_level, soot_before_repair), "Repair preserves soot_level on the same mech")

	mech.queue_free()
	await tree.process_frame


func test_weathering_persists_across_part_reassembly_and_tracks_ground_y(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for reassembly test")
	if packed == null:
		return

	var mech := packed.instantiate() as MechBase
	tree.root.add_child(mech)
	await tree.process_frame

	var comp: MechWeatheringComponent = mech.get_weathering_component()
	comp.step_weathering(5.0, 12.0, true, true)
	comp.record_weapon_fired(2.0)
	comp.record_damage(PartDamageComponent.PART_TORSO, 30.0)
	mech.global_position = Vector3(2.0, 4.5, -3.0)
	comp.step_weathering(0.05, 0.0, true, false)

	var assembler: ATAssembler = mech.get_at_assembler()
	check.call(assembler != null, "ATAssembler exists for reassembly weathering test")
	if assembler != null:
		assembler.equip_part_by_path("res://data/parts/torso_heavy.tres")

	var mats: Array[ShaderMaterial] = comp.get_tracked_materials()
	check.call(mats.size() >= 5, "Weathering re-tracks >=5 materials after ATAssembler reassembly")
	if not mats.is_empty():
		var sample_mat: ShaderMaterial = mats[0]
		check.call(float(sample_mat.get_shader_parameter("rust_amount")) > comp.base_rust_amount, "Reassembled material retains rust_amount")
		check.call(float(sample_mat.get_shader_parameter("mud_amount")) > comp.base_mud_amount, "Reassembled material retains mud_amount")
		check.call(float(sample_mat.get_shader_parameter("soot_amount")) > 0.0, "Reassembled material retains soot_amount")
		check.call(is_equal_approx(float(sample_mat.get_shader_parameter("mech_ground_y")), 4.5), "Shader mech_ground_y tracks elevated mech position (4.5)")

	mech.queue_free()
	await tree.process_frame
