extends RefCounted

const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const HEAVY_PRESET_PATH := "res://data/mechs/heavy_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const PROJECTILE_SCENE_PATH := "res://scenes/weapons/BallisticProjectile.tscn"
const DT := 1.0 / 60.0


func _create_arena(tree: SceneTree) -> Node3D:
	var arena := Node3D.new()
	arena.name = "Phase2MechIntegrationArena"

	var floor_body := StaticBody3D.new()
	floor_body.name = "TestFloor"
	var floor_col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	floor_col.shape = box
	floor_body.add_child(floor_col)
	floor_body.position = Vector3(0.0, -1.0, 0.0)
	arena.add_child(floor_body)

	tree.root.add_child(arena)
	return arena


func _cleanup_arena(tree: SceneTree, arena: Node3D) -> void:
	if is_instance_valid(arena):
		arena.queue_free()
	await tree.process_frame


func _make_input(move_dir: Vector2 = Vector2.ZERO, aim_yaw: float = 0.0) -> MechInputState:
	var state := MechInputState.new()
	state.move_dir = move_dir
	state.aim_yaw = aim_yaw
	return state


func test_apply_preset_configures_hp_mobility_weapon_and_support_gear(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree)

	var assault_preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	var heavy_preset := ResourceLoader.load(HEAVY_PRESET_PATH) as MechPresetData
	var support_preset := ResourceLoader.load(SUPPORT_PRESET_PATH) as MechPresetData
	check.call(assault_preset != null and heavy_preset != null and support_preset != null, "All 3 mech presets load")
	if assault_preset == null or heavy_preset == null or support_preset == null:
		await _cleanup_arena(tree, arena)
		return

	# Assault preset
	var assault_scene := ResourceLoader.load(assault_preset.mech_scene_path) as PackedScene
	var assault := assault_scene.instantiate() as BipedRollerMech
	arena.add_child(assault)
	assault.apply_preset(assault_preset)
	var assault_pdc: PartDamageComponent = assault.get_part_damage_component()
	check.call(assault.get_role_id() == "assault", "Assault role_id applied")
	check.call(is_equal_approx(assault_pdc.get_part_max_hp("torso"), assault_preset.max_torso_hp), "Assault torso max HP applied")
	check.call(is_equal_approx(assault.max_forward_speed, assault_preset.move_speed), "Assault move speed applied")
	check.call(assault.repair_torch == null, "Assault has no repair_torch by default")
	check.call(assault.get_x_gadget() == GadgetLoadoutComponent.GADGET_FLARE, "Assault defaults X-slot to flare")

	# Heavy preset
	var heavy_scene := ResourceLoader.load(heavy_preset.mech_scene_path) as PackedScene
	var heavy := heavy_scene.instantiate() as QuadTankMech
	arena.add_child(heavy)
	heavy.apply_preset(heavy_preset)
	var heavy_pdc: PartDamageComponent = heavy.get_part_damage_component()
	check.call(heavy.get_role_id() == "heavy", "Heavy role_id applied")
	check.call(is_equal_approx(heavy_pdc.get_part_max_hp("torso"), heavy_preset.max_torso_hp), "Heavy torso max HP applied")
	check.call(is_equal_approx(heavy.max_speed, heavy_preset.move_speed), "Heavy max_speed applied")
	check.call(heavy.get_x_gadget() == GadgetLoadoutComponent.GADGET_AMMO_PACK, "Heavy defaults X-slot to ammo_pack")

	# Support preset
	var support_scene := ResourceLoader.load(support_preset.mech_scene_path) as PackedScene
	var support := support_scene.instantiate() as BipedRollerMech
	arena.add_child(support)
	support.apply_preset(support_preset)
	check.call(support.get_role_id() == "support", "Support role_id applied")
	check.call(support.repair_torch != null, "Support preset attaches RepairTorch")
	check.call(support.get_x_gadget() == GadgetLoadoutComponent.GADGET_SMOKE, "Support defaults X-slot to smoke")

	await _cleanup_arena(tree, arena)


func test_projectile_hits_part_hitbox_and_respects_team_id(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree)

	var assault_preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	var mech_scene := ResourceLoader.load(assault_preset.mech_scene_path) as PackedScene
	var proj_scene := ResourceLoader.load(PROJECTILE_SCENE_PATH) as PackedScene
	check.call(mech_scene != null and proj_scene != null, "Mech and projectile scenes load")
	if mech_scene == null or proj_scene == null:
		await _cleanup_arena(tree, arena)
		return

	var enemy := mech_scene.instantiate() as BipedRollerMech
	enemy.team_id = 1
	arena.add_child(enemy)
	enemy.global_position = Vector3(0.0, 0.0, -10.0)
	enemy.apply_preset(assault_preset)

	var ally := mech_scene.instantiate() as BipedRollerMech
	ally.team_id = 0
	arena.add_child(ally)
	ally.global_position = Vector3(10.0, 0.0, -10.0)
	ally.apply_preset(assault_preset)

	await tree.physics_frame
	await tree.physics_frame

	# Fire projectile from team 0 straight into enemy LegsHitbox (y = 0.72)
	var enemy_pdc: PartDamageComponent = enemy.get_part_damage_component()
	var legs_max: float = enemy_pdc.get_part_max_hp("legs")
	var torso_before: float = enemy_pdc.get_part_hp("torso")

	var proj := proj_scene.instantiate() as BallisticProjectile
	proj.team_id = 0
	proj.damage = legs_max
	proj.gravity = 0.0
	proj.velocity = Vector3(0.0, 0.0, -120.0)
	arena.add_child(proj)
	proj.global_position = Vector3(0.0, 0.72, -3.0)

	for _i in range(20):
		await tree.physics_frame
		if enemy_pdc.is_part_broken("legs"):
			break

	check.call(enemy_pdc.is_part_broken("legs"), "Projectile hitting LegsHitbox breaks enemy legs")
	check.call(is_equal_approx(enemy_pdc.get_part_hp("torso"), torso_before), "Enemy torso HP untouched when legs are hit")

	# Fire projectile from team 0 at friendly mech torso -> should not deal friendly fire damage
	var ally_pdc: PartDamageComponent = ally.get_part_damage_component()
	var ally_torso_before: float = ally_pdc.get_part_hp("torso")

	var friendly_proj := proj_scene.instantiate() as BallisticProjectile
	friendly_proj.team_id = 0
	friendly_proj.damage = 120.0
	friendly_proj.gravity = 0.0
	friendly_proj.velocity = Vector3(0.0, 0.0, -120.0)
	arena.add_child(friendly_proj)
	friendly_proj.global_position = Vector3(10.0, 2.1, -3.0)

	for _i in range(15):
		await tree.physics_frame

	check.call(
		is_equal_approx(ally_pdc.get_part_hp("torso"), ally_torso_before),
		"Same-team projectile does not damage friendly mech"
	)

	await _cleanup_arena(tree, arena)


func test_broken_parts_apply_penalties_to_mech_and_weapon(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree)

	var assault_preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	var mech_scene := ResourceLoader.load(assault_preset.mech_scene_path) as PackedScene
	var mech := mech_scene.instantiate() as BipedRollerMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	mech.apply_preset(assault_preset)

	# Settle on floor
	for _i in range(8):
		mech.apply_input(_make_input(), DT)
		await tree.physics_frame

	# Measure intact forward cruise speed
	for _i in range(75):
		mech.apply_input(_make_input(Vector2(0.0, 1.0)), DT)
		await tree.physics_frame
	var intact_speed: float = mech.get_speed_mps()

	var intact_spread: float = mech.weapon_controller.get_current_spread_deg(false)
	var intact_reload: float = mech.weapon_controller.get_effective_reload_time()

	# Break legs and reset velocity to re-accelerate under broken legs penalty
	mech.apply_part_damage("legs", 999.0)
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	mech.velocity = Vector3.ZERO
	for _i in range(75):
		mech.apply_input(_make_input(Vector2(0.0, 1.0)), DT)
		await tree.physics_frame
	var broken_legs_speed: float = mech.get_speed_mps()

	check.call(
		broken_legs_speed > 1.0 and broken_legs_speed < intact_speed * 0.7,
		"Broken legs reduce cruise speed without hard-lock (broken=%.2f vs intact=%.2f)" % [broken_legs_speed, intact_speed]
	)
	check.call(mech.damage_vfx != null and mech.damage_vfx.is_sparks_emitting("legs"), "DamageStatusVFX emits legs sparks on mech")

	# Break arms -> spread and reload time worsen
	mech.apply_part_damage("arms", 999.0)
	var broken_spread: float = mech.weapon_controller.get_current_spread_deg(false)
	var broken_reload: float = mech.weapon_controller.get_effective_reload_time()
	check.call(broken_spread > intact_spread * 1.5, "Broken arms increase weapon spread (%.2f > %.2f)" % [broken_spread, intact_spread])
	check.call(broken_reload > intact_reload * 1.3, "Broken arms increase reload time (%.2f > %.2f)" % [broken_reload, intact_reload])

	# Repair restores multipliers and turns off damage VFX
	mech.repair_all(500.0)
	check.call(is_equal_approx(mech.weapon_controller.get_current_spread_deg(false), intact_spread), "Repair restores weapon spread")
	check.call(is_equal_approx(mech.weapon_controller.get_effective_reload_time(), intact_reload), "Repair restores reload time")
	check.call(not mech.damage_vfx.is_any_vfx_active(), "Repair clears DamageStatusVFX")

	await _cleanup_arena(tree, arena)


func test_support_mech_gear_and_resupply(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree)

	var support_preset := ResourceLoader.load(SUPPORT_PRESET_PATH) as MechPresetData
	var assault_preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	var biped_scene := ResourceLoader.load(support_preset.mech_scene_path) as PackedScene

	var support := biped_scene.instantiate() as BipedRollerMech
	support.team_id = 0
	arena.add_child(support)
	support.global_position = Vector3(0.0, 0.1, 0.0)
	support.apply_preset(support_preset)

	var ally := biped_scene.instantiate() as BipedRollerMech
	ally.team_id = 0
	arena.add_child(ally)
	ally.global_position = Vector3(0.0, 0.1, -3.5)
	ally.apply_preset(assault_preset)

	await tree.process_frame

	# Repair torch heals nearby damaged ally
	ally.apply_part_damage("legs", 100.0)
	var ally_legs_before: float = ally.get_part_damage_component().get_part_hp("legs")
	var healed: float = support.use_repair_torch(0.5)
	var ally_legs_after: float = ally.get_part_damage_component().get_part_hp("legs")
	check.call(healed > 0.0 and ally_legs_after > ally_legs_before, "Support RepairTorch heals nearby friendly mech")

	# X-slot optical smoke spawns compact SmokeCloud
	var smoke_disp: ChaffSmokeDispenser = support.gadget_loadout.smoke_dispenser as ChaffSmokeDispenser
	check.call(smoke_disp != null, "Support default X-slot attaches smoke_dispenser")
	var cloud: SmokeCloud = null
	if smoke_disp != null:
		var charges_before: int = smoke_disp.current_charges
		var clouds: Array = smoke_disp.deploy_smoke()
		cloud = clouds[0] as SmokeCloud if not clouds.is_empty() else null
		check.call(cloud != null and is_instance_valid(cloud), "Support X-slot smoke_dispenser spawns SmokeCloud")
		check.call(smoke_disp.current_charges == charges_before - 1, "deploy_smoke consumes 1 smoke charge")

	# Equip X-slot ammo_pack and verify deployment & resupply on ally
	support.set_x_gadget(GadgetLoadoutComponent.GADGET_AMMO_PACK)
	ally.weapon_controller.reserve_ammo = 10
	var pack: AmmoPack = support.deploy_ammo_pack()
	check.call(pack != null and is_instance_valid(pack), "Support deploy_ammo_pack spawns AmmoPack when X=ammo_pack")
	var consumed: bool = pack.consume_by(ally)
	check.call(consumed, "Friendly mech consumes deployed AmmoPack")
	check.call(ally.weapon_controller.reserve_ammo > 10, "AmmoPack restores ally reserve_ammo via resupply_ammo")

	if is_instance_valid(cloud):
		cloud.queue_free()
	if is_instance_valid(pack):
		pack.queue_free()
	await _cleanup_arena(tree, arena)
