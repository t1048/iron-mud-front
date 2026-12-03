extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const SMOKE_SCENE_PATH := "res://scenes/vfx/SmokeCloud.tscn"
const TURRET_SCENE_PATH := "res://scenes/battlefield/DefenseTurret.tscn"
const PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const SUPPLY_ZONE_SCENE_PATH := "res://scenes/battlefield/SupplyRepairZone.tscn"
const AMMO_PACK_SCENE_PATH := "res://scenes/weapons/AmmoPack.tscn"
const MINIMAP_SCENE_PATH := "res://scenes/ui/TacticalMinimap.tscn"


func _get_tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


func _spawn_biped(parent: Node3D, preset_path: String, team: int, pos: Vector3) -> BipedRollerMech:
	var scene := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var preset := ResourceLoader.load(preset_path) as MechPresetData
	if scene == null or preset == null:
		return null
	var mech := scene.instantiate() as BipedRollerMech
	mech.team_id = team
	parent.add_child(mech)
	mech.global_position = pos
	mech.apply_preset(preset)
	return mech


func _cleanup_group(tree: SceneTree, group_name: String) -> void:
	for n in tree.get_nodes_in_group(group_name):
		if is_instance_valid(n):
			n.queue_free()


func test_smoke_vision_cqb_muzzle_flash_and_recon_sensor_for_ai_and_turret(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "SmokeVisionReworkTest"
	tree.root.add_child(container)

	var ally := _spawn_biped(container, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.2, 20.0))
	var enemy := _spawn_biped(container, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, -10.0))
	check.call(ally != null and enemy != null, "Ally and enemy mechs spawned for smoke vision test")
	if ally == null or enemy == null:
		container.queue_free()
		await tree.process_frame
		return

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.aim_inaccuracy_deg = 3.0
	ai.bind_mech(ally, "assault", "ALLY-2")
	container.add_child(ai)

	var turret_scene := ResourceLoader.load(TURRET_SCENE_PATH) as PackedScene
	var turret := turret_scene.instantiate() as DefenseTurret
	turret.team_id = 0
	container.add_child(turret)
	turret.global_position = Vector3(0.0, 0.0, 20.0)

	# Place SmokeCloud at midpoint (distance ally->enemy = 30m > 12m)
	var smoke_scene := ResourceLoader.load(SMOKE_SCENE_PATH) as PackedScene
	var cloud := smoke_scene.instantiate() as SmokeCloud
	cloud.cloud_radius = 5.5
	cloud.duration = 6.5
	container.add_child(cloud)
	cloud.global_position = Vector3(0.0, 1.0, 5.0)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [ally]
	bb.enemy_mechs = [enemy]
	bb.smoke_clouds = [cloud]

	await tree.physics_frame

	# 1. Mid/long range (>12m) is obscured for both AI and DefenseTurret
	check.call(ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "AI cannot see enemy at 30m through smoke")
	check.call(turret.find_best_target() == null, "DefenseTurret cannot see enemy at 30m through smoke")

	# 2. CQB (<= 12m) is visible through smoke for both AI and DefenseTurret
	enemy.global_position = Vector3(0.0, 0.2, 10.0) # 10m from ally & turret, smoke at z=5 still near line
	cloud.global_position = Vector3(0.0, 1.0, 15.0) # directly between z=20 and z=10
	check.call(not ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "AI sees enemy through smoke at <= 12m CQB")
	check.call(turret.find_best_target() == enemy, "DefenseTurret sees enemy through smoke at <= 12m CQB")

	# Move enemy back to 30m away for muzzle-flash & recon sensor tests
	enemy.global_position = Vector3(0.0, 0.2, -10.0)
	cloud.global_position = Vector3(0.0, 1.0, 5.0)
	check.call(ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "Enemy obscured again at 30m")

	# 3. Muzzle-flash reveal exposes enemy through smoke with reduced AI accuracy
	enemy.notify_weapon_fired(2.0)
	check.call(enemy.is_muzzle_flash_revealed(), "MechBase.notify_weapon_fired sets is_muzzle_flash_revealed() == true")
	check.call(not ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "AI detects muzzle-flash-revealed enemy through smoke")
	check.call(turret.find_best_target() == enemy, "DefenseTurret detects muzzle-flash-revealed enemy through smoke")

	var muzzle_inp: MechInputState = ai.step_ai(0.05, bb)
	check.call(muzzle_inp.fire_pressed and muzzle_inp.has_aim_point, "AI returns fire at muzzle-flash-revealed enemy through smoke")
	check.call(ai.is_firing_through_smoke_at_muzzle_flash(), "AI marks firing through smoke at muzzle flash")
	check.call(ai.get_effective_aim_inaccuracy_deg() > ai.aim_inaccuracy_deg + 5.0, "AI applies reduced accuracy penalty when firing through smoke at muzzle flash (got %.1f)" % ai.get_effective_aim_inaccuracy_deg())

	# Clear muzzle flash reveal
	enemy.notify_weapon_fired(0.0)
	enemy._muzzle_flash_reveal_timer = 0.0
	check.call(not enemy.is_muzzle_flash_revealed(), "Muzzle-flash reveal clears when timer reaches 0")
	check.call(ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "Enemy is obscured again once muzzle-flash reveal expires")

	# 4. ReconSensorBeacon deployed via X-slot reveals through smoke and is destructible
	ally.set_x_gadget(GadgetLoadoutComponent.GADGET_RECON_SENSOR)
	var x_inp := MechInputState.new()
	x_inp.use_flare = true
	ally.gadget_loadout.process_input(x_inp, 0.05)

	var sensors := tree.get_nodes_in_group("recon_sensors")
	check.call(sensors.size() == 1, "X=recon_sensor deploys 1 ReconSensorBeacon into 'recon_sensors' group (got %d)" % sensors.size())
	if not sensors.is_empty() and sensors[0] is ReconSensorBeacon:
		var beacon: ReconSensorBeacon = sensors[0] as ReconSensorBeacon
		check.call(beacon.team_id == 0 and beacon.is_alive() and not beacon.is_expired, "ReconSensorBeacon initialized alive for team 0")
		check.call(is_equal_approx(beacon.sensor_radius, 35.0), "ReconSensorBeacon sensor_radius is 35m")
		check.call(beacon.is_point_detected(enemy.global_position), "ReconSensorBeacon detects enemy at 30m (<= 35m)")
		bb.recon_sensors = [beacon]
		check.call(not ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "ReconSensorBeacon reveals enemy through smoke to AI")
		check.call(turret.find_best_target() == enemy, "ReconSensorBeacon reveals enemy through smoke to DefenseTurret")

		# Verify TacticalMinimap accepts recon_sensors
		var mm_scene := ResourceLoader.load(MINIMAP_SCENE_PATH) as PackedScene
		var minimap := mm_scene.instantiate() as TacticalMinimap
		container.add_child(minimap)
		minimap.update_minimap(ally.global_position, 0.0, [], [], [], [beacon])
		check.call(minimap.get_recon_sensor_count() == 1, "TacticalMinimap tracks active friendly recon sensor")
		minimap.queue_free()

		# Verify beacon is destructible by damage
		var destroyed_flag := [false]
		beacon.beacon_destroyed.connect(func(_b: ReconSensorBeacon) -> void:
			destroyed_flag[0] = true
		)
		var dmg_applied: float = beacon.take_damage(beacon.max_hp + 10.0)
		check.call(dmg_applied > 0.0 and destroyed_flag[0] and not beacon.is_alive(), "ReconSensorBeacon is destructible by enemy damage")
		check.call(not beacon.is_point_detected(enemy.global_position), "Destroyed ReconSensorBeacon no longer detects points")
		check.call(ai.is_target_obscured(ally.global_position, enemy.global_position, bb, enemy), "Enemy obscured again after ReconSensorBeacon is destroyed")

	_cleanup_group(tree, "smoke_clouds")
	_cleanup_group(tree, "recon_sensors")
	container.queue_free()
	await tree.process_frame


func test_resupply_rules_relay_plant_vs_supply_zone_and_ammo_pack(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "ResupplyRulesReworkTest"
	tree.root.add_child(container)

	var mech := _spawn_biped(container, ASSAULT_PRESET_PATH, 0, Vector3.ZERO)
	check.call(mech != null, "Mech spawned for resupply rules test")
	if mech == null:
		container.queue_free()
		await tree.process_frame
		return

	mech.set_q_gadget(GadgetLoadoutComponent.GADGET_JAVELIN)
	mech.set_x_gadget(GadgetLoadoutComponent.GADGET_SMOKE)

	# Drain primary reserve ammo + Q javelin ammo + X smoke charges
	mech.weapon_controller.reserve_ammo = 0
	mech.gadget_loadout.javelin_launcher.current_ammo = 0
	mech.gadget_loadout.smoke_dispenser.current_charges = 0

	# 1. RelayPlant itself does NOT auto-resupply; linked PlantSupplyStation (ammo_loadout) resupplies primary + Q/X gadgets
	var plant_scene := ResourceLoader.load(PLANT_SCENE_PATH) as PackedScene
	var plant := plant_scene.instantiate() as RelayPlant
	plant.owner_team = 0
	container.add_child(plant)
	plant.register_mech(mech)
	plant.step_plant(2.0)

	check.call(mech.weapon_controller.reserve_ammo == 0, "RelayPlant does NOT auto-resupply primary weapon reserve_ammo")
	check.call(mech.gadget_loadout.javelin_launcher.current_ammo == 0, "RelayPlant does NOT resupply Q-slot gadget (javelin stays 0)")
	check.call(mech.gadget_loadout.smoke_dispenser.current_charges == 0, "RelayPlant does NOT resupply X-slot gadget (smoke stays 0)")
	plant.unregister_mech(mech)

	var station := PlantSupplyStation.new()
	station.station_type = PlantSupplyStation.TYPE_AMMO_LOADOUT
	station.supply_rate_per_sec = 0.5
	container.add_child(station)
	station.set_linked_plant(plant)
	station.register_mech(mech)
	for _step_i in range(6):
		station.step_station(0.25)
	check.call(mech.weapon_controller.reserve_ammo > 0, "PlantSupplyStation (ammo_loadout) resupplies primary weapon reserve_ammo")
	check.call(mech.gadget_loadout.javelin_launcher.current_ammo > 0, "PlantSupplyStation (ammo_loadout) resupplies Q-slot javelin ammo")
	check.call(mech.gadget_loadout.smoke_dispenser.current_charges > 0, "PlantSupplyStation (ammo_loadout) resupplies X-slot smoke charges")
	station.unregister_mech(mech)
	mech.gadget_loadout.javelin_launcher.current_ammo = 0
	mech.gadget_loadout.smoke_dispenser.current_charges = 0

	# 2. Base SupplyRepairZone resupplies primary ammo AND Q/X gadgets
	mech.weapon_controller.reserve_ammo = 0
	var zone_scene := ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	var zone := zone_scene.instantiate() as SupplyRepairZone
	zone.team_id = 0
	zone.service_interval = 0.2
	zone.ammo_refill_rate_per_sec = 2.0
	container.add_child(zone)
	zone.register_mech(mech)
	zone.step_service(0.5)

	check.call(mech.weapon_controller.reserve_ammo > 0, "SupplyRepairZone resupplies primary weapon ammo")
	check.call(mech.gadget_loadout.javelin_launcher.current_ammo == mech.gadget_loadout.javelin_launcher.max_ammo, "SupplyRepairZone resupplies Q-slot javelin ammo")
	check.call(mech.gadget_loadout.smoke_dispenser.current_charges == mech.gadget_loadout.smoke_dispenser.max_charges, "SupplyRepairZone resupplies X-slot smoke charges")

	# 3. AmmoPack resupplies primary ammo AND Q/X gadgets
	mech.weapon_controller.reserve_ammo = 0
	mech.gadget_loadout.javelin_launcher.current_ammo = 0
	mech.gadget_loadout.smoke_dispenser.current_charges = 0

	var pack_scene := ResourceLoader.load(AMMO_PACK_SCENE_PATH) as PackedScene
	var pack := pack_scene.instantiate() as AmmoPack
	pack.resupply_ratio = 1.0
	container.add_child(pack)
	var ok: bool = pack.consume_by(mech)

	check.call(ok, "AmmoPack consumed by mech")
	check.call(mech.weapon_controller.reserve_ammo > 0, "AmmoPack resupplies primary weapon ammo")
	check.call(mech.gadget_loadout.javelin_launcher.current_ammo == mech.gadget_loadout.javelin_launcher.max_ammo, "AmmoPack resupplies Q-slot javelin ammo")
	check.call(mech.gadget_loadout.smoke_dispenser.current_charges == mech.gadget_loadout.smoke_dispenser.max_charges, "AmmoPack resupplies X-slot smoke charges")

	container.queue_free()
	await tree.process_frame


func test_ai_smoke_no_duplicate_within_12m_and_max_one_per_team(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "AISmokeNoDupTest"
	tree.root.add_child(container)

	# 1. Verify SquadRosterManager constants have max 1 smoke per team
	var f_smoke: int = 0
	for g in SquadRosterManager.FRIENDLY_X_GADGETS:
		if g == GadgetLoadoutComponent.GADGET_SMOKE:
			f_smoke += 1
	var e_smoke: int = 0
	for g in SquadRosterManager.ENEMY_X_GADGETS:
		if g == GadgetLoadoutComponent.GADGET_SMOKE:
			e_smoke += 1
	check.call(f_smoke == 1, "FRIENDLY_X_GADGETS has exactly 1 smoke carrier (got %d)" % f_smoke)
	check.call(e_smoke == 1, "ENEMY_X_GADGETS has exactly 1 smoke carrier (got %d)" % e_smoke)

	# 2. AI with X=smoke and critical HP (< 35%) deploys smoke when clear, but skips when active smoke is within 12m
	var support := _spawn_biped(container, SUPPORT_PRESET_PATH, 0, Vector3(0.0, 0.2, 15.0))
	var enemy := _spawn_biped(container, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, -15.0))
	check.call(support != null and enemy != null, "Mechs spawned for AI duplicate-smoke test")
	if support == null or enemy == null:
		container.queue_free()
		await tree.process_frame
		return

	support.set_x_gadget(GadgetLoadoutComponent.GADGET_SMOKE)
	# Damage torso to critical (< 35%)
	var max_torso: float = support.get_part_damage_component().get_part_max_hp("torso")
	support.apply_part_damage("torso", max_torso * 0.72)

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(support, "support", "ALLY-5")
	container.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [support]
	bb.enemy_mechs = [enemy]

	# Place an active SmokeCloud 8m away (<= 12m) -> AI MUST NOT deploy duplicate smoke
	var smoke_scene := ResourceLoader.load(SMOKE_SCENE_PATH) as PackedScene
	var existing_cloud := smoke_scene.instantiate() as SmokeCloud
	existing_cloud.cloud_radius = 5.5
	existing_cloud.duration = 6.5
	container.add_child(existing_cloud)
	existing_cloud.global_position = support.global_position + Vector3(8.0, 1.0, 0.0)
	bb.smoke_clouds = [existing_cloud]

	check.call(bb.has_active_smoke_near(support.global_position, 12.0), "AIBlackboard.has_active_smoke_near detects cloud within 12m")
	var inp_blocked: MechInputState = ai.step_ai(0.05, bb)
	check.call(not inp_blocked.use_flare, "AI does NOT deploy duplicate smoke when active smoke exists within 12m")

	# Remove nearby smoke -> AI deploys smoke when critical & under threat
	bb.smoke_clouds = []
	existing_cloud.queue_free()
	await tree.process_frame
	var inp_allowed: MechInputState = ai.step_ai(0.05, bb)
	check.call(inp_allowed.use_flare, "AI deploys smoke when critical HP and no active smoke within 12m")

	_cleanup_group(tree, "smoke_clouds")
	container.queue_free()
	await tree.process_frame
