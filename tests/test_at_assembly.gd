extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const REVERSE_JOINT_SCENE_PATH := "res://scenes/mechs/ReverseJointBipedMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const LOADOUT_UI_SCENE_PATH := "res://scenes/ui/LoadoutSelectUI.tscn"

const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const HEAVY_PRESET_PATH := "res://data/mechs/heavy_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const RECON_PRESET_PATH := "res://data/mechs/reverse_joint_preset.tres"


func test_all_16_at_parts_load_and_validate(check: Callable) -> void:
	var catalog: Dictionary = ATAssembler.get_part_catalog()
	var expected_counts: Dictionary = {
		"torso": 5,
		"head": 5,
		"arm": 5,
		"leg": 5,
		"weapon": 7,
	}

	var total_loaded: int = 0
	var seen_manufacturers: Dictionary = {}

	for slot_name: String in expected_counts.keys():
		var paths: Array = catalog.get(slot_name, [])
		var expected: int = int(expected_counts[slot_name])
		check.call(paths.size() == expected, "Catalog slot '%s' has %d parts (got %d)" % [slot_name, expected, paths.size()])
		for p_var in paths:
			var p: String = str(p_var)
			var res: Resource = ResourceLoader.load(p)
			var part: ATPartData = res as ATPartData
			check.call(part != null, "Part resource loads as ATPartData: %s" % p)
			if part == null:
				continue
			check.call(part.is_valid(), "Part '%s' passes is_valid()" % part.part_id)
			check.call(ResourceLoader.exists(part.model_path), "Part '%s' .glb exists: %s" % [part.part_id, part.model_path])
			check.call(not part.get_manufacturer_display_name().is_empty(), "Part '%s' has manufacturer name" % part.part_id)
			check.call(part.get_resolved_logo_path().ends_with(".png"), "Part '%s' has PNG logo path" % part.part_id)
			seen_manufacturers[part.manufacturer_id] = true
			total_loaded += 1

	check.call(total_loaded == 27, "All 27 AT part definitions loaded (got %d)" % total_loaded)
	check.call(seen_manufacturers.size() == 4, "All 4 manufacturers represented in parts (got %d)" % seen_manufacturers.size())


func test_at_assembler_builds_swaps_and_applies_logo_materials(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for ATAssembler test")
	if packed == null:
		return

	var mech := packed.instantiate() as MechBase
	tree.root.add_child(mech)
	await tree.process_frame

	var assembler: ATAssembler = mech.get_at_assembler()
	check.call(assembler != null, "BipedRollerMech has ATAssembler node")
	if assembler == null:
		mech.queue_free()
		await tree.process_frame
		return

	check.call(assembler.get_part("torso") != null, "Default torso part loaded")
	check.call(assembler.get_part("head") != null, "Default head part loaded")
	check.call(assembler.get_part("arm") != null, "Default arm part loaded")
	check.call(assembler.get_part("leg") != null, "Default leg part loaded")
	check.call(assembler.get_part("weapon") != null, "Default weapon part loaded")

	var initial_weight: float = assembler.get_total_weight()
	check.call(initial_weight > 20.0, "Initial AT total weight is positive (%.1f)" % initial_weight)

	# Swap parts to verify runtime re-assembly
	var swap_ok: bool = assembler.equip_part_by_path("res://data/parts/torso_heavy.tres")
	check.call(swap_ok, "equip_part_by_path succeeds for torso_heavy.tres")
	check.call(assembler.get_part("torso").part_id == "torso_heavy", "Torso part swapped to torso_heavy")
	check.call(assembler.get_total_weight() > initial_weight, "Heavier torso increases total AT weight")

	var swap_head_ok: bool = assembler.equip_part_by_path("res://data/parts/head_recon.tres")
	check.call(swap_head_ok and assembler.get_part("head").part_id == "head_recon", "Head part swapped to head_recon")

	var swap_weapon_ok: bool = assembler.equip_part_by_path("res://data/parts/weapon_auto_cannon.tres")
	check.call(swap_weapon_ok and assembler.get_part("weapon").part_id == "weapon_auto_cannon", "Weapon part swapped to weapon_auto_cannon")

	# Team identification color switching
	assembler.set_team_id(0)
	var team0_color: Color = assembler.get_team_color()
	assembler.set_team_id(1)
	var team1_color: Color = assembler.get_team_color()
	check.call(team0_color != team1_color, "Team 0 and Team 1 have distinct identification colors")
	check.call(mech.get_node_or_null("UpperBody/ATTeamMarking") != null, "ATTeamMarking node is mounted on UpperBody")

	# Verify logo material builder directly (always works even before .glb exists)
	var summary_probe: Dictionary = {"logo_materials_applied": 0, "armor_materials_applied": 0}
	var heavy_torso: ATPartData = assembler.get_part("torso")
	var logo_mat: Material = assembler._build_material_for_surface("LogoDecal", heavy_torso, summary_probe)
	check.call(logo_mat is StandardMaterial3D, "LogoDecal surface builds StandardMaterial3D")
	check.call(int(summary_probe["logo_materials_applied"]) == 1, "LogoDecal counter incremented")
	if logo_mat is StandardMaterial3D:
		var std_logo := logo_mat as StandardMaterial3D
		check.call(std_logo.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA, "LogoDecal enables alpha transparency")
		check.call(std_logo.get_meta("manufacturer_id", "") == "valkyria", "LogoDecal carries manufacturer_id metadata")

	var armor_mat: Material = assembler._build_material_for_surface("ArmorMain", heavy_torso, summary_probe)
	check.call(armor_mat is ShaderMaterial, "ArmorMain surface builds ShaderMaterial")

	var muscle_mat: Material = assembler._build_material_for_surface("MuscleFiber", heavy_torso, summary_probe)
	check.call(muscle_mat is StandardMaterial3D and muscle_mat.resource_name == "MuscleFiber", "MuscleFiber surface builds MuscleFiber StandardMaterial3D")
	var tendon_mat: Material = assembler._build_material_for_surface("MuscleTendon", heavy_torso, summary_probe)
	check.call(tendon_mat is StandardMaterial3D and tendon_mat.resource_name == "MuscleTendon", "MuscleTendon surface builds MuscleTendon StandardMaterial3D")

	# Verify real 3D .glb assembly across all 5 slots and logo/armor material application
	var assembled_slots: Array = assembler.last_assembly_summary.get("assembled_slots", [])
	check.call(assembled_slots.size() == 5, "All 5 AT part slots assembled from real .glb models (got %d)" % assembled_slots.size())
	check.call(int(assembler.last_assembly_summary.get("total_meshes", 0)) >= 5, "Assembled .glb contains >=5 MeshInstance3D nodes")
	check.call(int(assembler.last_assembly_summary.get("logo_materials_applied", 0)) >= 5, "Assembled .glb parts received LogoDecal materials (got %d)" % int(assembler.last_assembly_summary.get("logo_materials_applied", 0)))
	check.call(int(assembler.last_assembly_summary.get("armor_materials_applied", 0)) >= 5, "Assembled .glb parts received Armor shader materials")
	if logo_mat is StandardMaterial3D:
		check.call((logo_mat as StandardMaterial3D).albedo_texture != null, "LogoDecal material bound actual PNG logo texture")

	mech.queue_free()
	await tree.process_frame


func test_all_three_mech_presets_boot_with_at_assembler(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var cases: Array[Dictionary] = [
		{"scene": BIPED_SCENE_PATH, "preset": ASSAULT_PRESET_PATH, "expected_leg": "leg_biped_standard"},
		{"scene": REVERSE_JOINT_SCENE_PATH, "preset": RECON_PRESET_PATH, "expected_leg": "leg_biped_reverse"},
		{"scene": QUAD_SCENE_PATH, "preset": HEAVY_PRESET_PATH, "expected_leg": "leg_quad_tank"},
	]

	for entry: Dictionary in cases:
		var packed := ResourceLoader.load(str(entry["scene"])) as PackedScene
		var preset := ResourceLoader.load(str(entry["preset"])) as MechPresetData
		check.call(packed != null and preset != null, "Scene and preset load: %s" % str(entry["scene"]))
		if packed == null or preset == null:
			continue

		var mech := packed.instantiate() as MechBase
		tree.root.add_child(mech)
		await tree.process_frame
		mech.apply_preset(preset)

		var assembler: ATAssembler = mech.get_at_assembler()
		check.call(assembler != null, "ATAssembler exists on %s" % mech.name)
		if assembler != null:
			var leg_part: ATPartData = assembler.get_part("leg")
			check.call(
				leg_part != null and leg_part.part_id == str(entry["expected_leg"]),
				"%s equips expected leg part %s" % [mech.name, str(entry["expected_leg"])]
			)

		var hitboxes: Array[Node] = mech.find_children("", "PartHitbox", true, false)
		check.call(hitboxes.size() >= 3, "%s retains >=3 PartHitbox nodes after assembly" % mech.name)
		check.call(mech.muzzle_point != null, "%s retains valid MuzzlePoint after assembly" % mech.name)

		mech.queue_free()
		await tree.process_frame


func test_loadout_ui_at_parts_selection_and_manufacturer_logos(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(LOADOUT_UI_SCENE_PATH) as PackedScene
	check.call(packed != null, "LoadoutSelectUI.tscn loads for AT parts UI test")
	if packed == null:
		return

	var ui := packed.instantiate() as LoadoutSelectUI
	tree.root.add_child(ui)
	await tree.process_frame

	ui.open_menu("assault")
	var initial_parts: Dictionary = ui.get_selected_part_paths()
	check.call(initial_parts.size() == 5, "LoadoutSelectUI tracks all 5 AT part slots")
	check.call(str(initial_parts.get("torso", "")).ends_with("torso_assault.tres"), "Assault role selects torso_assault by default")

	var before_torso: String = str(initial_parts.get("torso", ""))
	ui.cycle_part("torso", 1)
	var after_torso: String = str(ui.get_selected_part_paths().get("torso", ""))
	check.call(after_torso != before_torso, "cycle_part('torso', 1) switches to next torso part")

	var torso_data: ATPartData = ui.get_selected_part_data("torso")
	check.call(torso_data != null and not torso_data.get_manufacturer_short_name().is_empty(), "Selected torso part exposes manufacturer name")

	var row := ui.get_node_or_null("CenterPanel/Margin/MainVBox/ContentRow/AssemblyPanel/AssemblyMargin/AssemblyVBox/PartSlotList/PartSlotRow_torso")
	check.call(row != null, "PartSlotRow_torso widget exists in LoadoutSelectUI")
	if row != null:
		var logo_rect := row.get_node_or_null("ManufacturerLogo") as TextureRect
		var mfg_lbl := row.get_node_or_null("PartInfoBox/ManufacturerLabel") as Label
		check.call(logo_rect != null, "ManufacturerLogo TextureRect exists on part row")
		check.call(mfg_lbl != null and not mfg_lbl.text.is_empty(), "ManufacturerLabel displays manufacturer info")

	ui.select_role("heavy")
	check.call(str(ui.get_selected_part_paths().get("leg", "")).ends_with("leg_quad_tank.tres"), "Switching to heavy role selects leg_quad_tank.tres")

	ui.queue_free()
	await tree.process_frame


func test_glb_leg_suspension_turnpick_and_gadget_contract(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for suspension/turnpick/gadget test")
	if packed == null:
		return

	var mech := packed.instantiate() as MechBase
	tree.root.add_child(mech)
	await tree.process_frame

	# 1. lockable_target group & gadget delegation contract
	check.call(mech.is_in_group("mechs"), "MechBase is in 'mechs' group")
	check.call(mech.is_in_group("lockable_target"), "MechBase is in 'lockable_target' group")

	var hud_state: Array = mech.get_gadget_hud_state()
	check.call(hud_state is Array, "get_gadget_hud_state() returns Array")
	var warn_state: Dictionary = mech.get_missile_warning_state()
	check.call(warn_state.has("lock_progress") and warn_state.has("incoming_missile"), "get_missile_warning_state() returns expected keys")

	if ResourceLoader.exists("res://scripts/weapons/GadgetLoadoutComponent.gd"):
		check.call(mech.get_node_or_null("GadgetLoadout") != null, "GadgetLoadout child mounted dynamically when script exists")

	# 2. LegSuspensionAnimator binds to promoted .glb leg joints (not hidden Legacy_ placeholders)
	var lower_body: Node3D = mech.get_node_or_null("LowerBody") as Node3D
	check.call(lower_body != null, "LowerBody exists")
	if lower_body != null:
		var left_leg: Node3D = lower_body.get_node_or_null("LeftLeg") as Node3D
		var legacy_left: Node3D = lower_body.get_node_or_null("Legacy_LeftLeg") as Node3D
		check.call(left_leg != null and left_leg.visible, "Promoted .glb LeftLeg is mounted and visible on LowerBody")
		check.call(legacy_left != null, "Legacy_LeftLeg placeholder was renamed out of the way")
		var leg_anim: LegSuspensionAnimator = mech.get_node_or_null("LegSuspensionAnimator") as LegSuspensionAnimator
		check.call(leg_anim != null, "LegSuspensionAnimator exists")
		if leg_anim != null and left_leg != null:
			var upper_leg: Node3D = left_leg.get_node_or_null("UpperLeg") as Node3D
			var before_rot: float = upper_leg.rotation.x if upper_leg != null else 0.0
			leg_anim.apply_shock_impulse(0.8)
			leg_anim.step_suspension(0.05, 0.0, true, 6.0)
			var after_rot: float = upper_leg.rotation.x if upper_leg != null else 0.0
			check.call(absf(after_rot - before_rot) > 0.001, "LegSuspensionAnimator drives real .glb UpperLeg joint rotation")

	# 3. TurnPickComponent binds directly to .glb TurnPickSpike nodes
	var turn_pick: TurnPickComponent = mech.get_node_or_null("TurnPickComponent") as TurnPickComponent
	check.call(turn_pick != null, "TurnPickComponent exists on BipedRollerMech")
	if turn_pick != null:
		var spikes: Array[Node3D] = turn_pick.get_spike_nodes()
		check.call(spikes.size() >= 2, "TurnPickComponent bound >=2 .glb TurnPickSpike nodes (got %d)" % spikes.size())
		check.call(not turn_pick._using_procedural_spikes, "TurnPickComponent uses real .glb spikes instead of procedural fallback")

	mech.queue_free()
	await tree.process_frame


func test_loadout_assembly_parts_reflect_on_spawned_mech(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var main_packed := ResourceLoader.load("res://scenes/Main.tscn") as PackedScene
	check.call(main_packed != null, "Main.tscn loads for assembly deploy integration test")
	if main_packed == null:
		return

	var main := main_packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.process_frame

	main.call("open_loadout_menu")
	var ui: LoadoutSelectUI = main.call("get_loadout_ui") as LoadoutSelectUI
	check.call(ui != null and ui.is_menu_open(), "LoadoutSelectUI opens from Main")
	if ui == null:
		main.queue_free()
		await tree.process_frame
		return

	ui.select_role("assault")
	ui.select_part("torso", "res://data/parts/torso_heavy.tres")
	ui.select_part("head", "res://data/parts/head_recon.tres")
	ui.select_part("arm", "res://data/parts/arm_heavy.tres")
	ui.select_part("leg", "res://data/parts/leg_quad_tank.tres")
	ui.select_part("weapon", "res://data/parts/weapon_smoothbore.tres")

	ui.request_deploy()
	await tree.process_frame

	var mech: MechBase = main.call("get_active_mech") as MechBase
	check.call(mech != null, "Active mech spawned after loadout deploy")
	if mech != null:
		var assembler: ATAssembler = mech.get_at_assembler()
		check.call(assembler != null, "Spawned mech has ATAssembler")
		if assembler != null:
			check.call(assembler.get_part("torso") != null and assembler.get_part("torso").part_id == "torso_heavy", "Spawned mech reflects selected torso_heavy")
			check.call(assembler.get_part("head") != null and assembler.get_part("head").part_id == "head_recon", "Spawned mech reflects selected head_recon")
			check.call(assembler.get_part("arm") != null and assembler.get_part("arm").part_id == "arm_heavy", "Spawned mech reflects selected arm_heavy")
			check.call(assembler.get_part("leg") != null and assembler.get_part("leg").part_id == "leg_quad_tank", "Spawned mech reflects selected leg_quad_tank")
			check.call(assembler.get_part("weapon") != null and assembler.get_part("weapon").part_id == "weapon_smoothbore", "Spawned mech reflects selected weapon_smoothbore")
			var assembled_slots: Array = assembler.last_assembly_summary.get("assembled_slots", [])
			check.call(assembled_slots.size() == 5, "All 5 customized slots assembled on spawned mech (got %d)" % assembled_slots.size())

		var lower_body: Node3D = mech.get_node_or_null("LowerBody") as Node3D
		check.call(lower_body != null and lower_body.get_node_or_null("LegFL") != null, "Quad leg swap promotes LegFL onto LowerBody")
		var leg_anim: LegSuspensionAnimator = mech.get_node_or_null("LegSuspensionAnimator") as LegSuspensionAnimator
		check.call(leg_anim != null and leg_anim.mode == "quad_tank", "LegSuspensionAnimator switches mode to quad_tank for quad leg part")
		if mech.weapon_controller != null:
			check.call(mech.weapon_controller.weapon_id == "smoothbore_cannon", "WeaponController reflects weapon_smoothbore selection")

	# Re-opening loadout menu preserves customized part selection
	main.call("open_loadout_menu")
	var restored_parts: Dictionary = ui.get_selected_part_paths()
	check.call(str(restored_parts.get("torso", "")).ends_with("torso_heavy.tres"), "Re-opened loadout menu preserves torso_heavy")
	check.call(str(restored_parts.get("leg", "")).ends_with("leg_quad_tank.tres"), "Re-opened loadout menu preserves leg_quad_tank")

	main.queue_free()
	await tree.process_frame
