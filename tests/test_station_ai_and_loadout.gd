extends RefCounted

const MAIN_SCENE_PATH := "res://scenes/Main.tscn"
const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const PILE_BUNKER_WEAPON_PATH := "res://data/weapons/pile_bunker.tres"
const HEAVY_MG_WEAPON_PATH := "res://data/weapons/heavy_mg.tres"


func _make_station(parent: Node, station_type: String, plant: RelayPlant, pos: Vector3) -> PlantSupplyStation:
	var station := PlantSupplyStation.new()
	station.station_type = station_type
	station.position = pos
	parent.add_child(station)
	station.set_linked_plant(plant)
	return station


func test_loadout_restriction_and_in_place_swap_preserves_hp_ratios(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for station loadout test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var loadout_ui := main.get_loadout_ui() as LoadoutSelectUI
	var hud := main.get_combat_hud() as CombatHUD
	var mech := main.get_active_mech() as MechBase
	check.call(loadout_ui != null and hud != null and mech != null, "Main initializes UI, HUD, and active mech")
	if loadout_ui == null or hud == null or mech == null:
		main.queue_free()
		await tree.process_frame
		return

	# 1. Move to open field far from base supply zone and stations -> loadout menu denied
	mech.global_position = Vector3(10.0, 1.5, 45.0)
	var opened_in_field: bool = main.try_open_loadout_menu()
	check.call(not opened_in_field, "try_open_loadout_menu returns false in open field")
	check.call(not loadout_ui.is_menu_open(), "LoadoutSelectUI stays closed in open field")
	check.call(hud.is_station_prompt_visible(), "Denied loadout attempt displays CombatHUD station prompt")
	check.call(hud.get_station_prompt_text().contains("補給ステーションまたは自軍ベース"), "Denied prompt explains allowed locations")

	# 2. Place mech inside a friendly ammo_loadout PlantSupplyStation -> allowed in in-place mode
	var holder := Node3D.new()
	main.add_child(holder)
	var plant := RelayPlant.new()
	plant.plant_id = "T"
	plant.owner_team = 0
	plant.position = Vector3(12.0, 0.0, 45.0)
	holder.add_child(plant)

	var station: PlantSupplyStation = _make_station(holder, "ammo_loadout", plant, Vector3(10.0, 0.0, 45.0))
	mech.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(42.0)), Vector3(10.0, 1.5, 45.0))
	station.register_mech(mech)
	check.call(station.can_mech_open_loadout(mech), "Friendly ammo_loadout station allows occupant to open loadout")

	# Apply uneven damage across all 3 parts and deplete ammo
	var pdc: PartDamageComponent = mech.get_part_damage_component()
	pdc.apply_damage("torso", pdc.get_part_max_hp("torso") * 0.40) # 60% remaining
	pdc.apply_damage("legs", pdc.get_part_max_hp("legs") * 0.60)   # 40% remaining
	pdc.apply_damage("arms", pdc.get_part_max_hp("arms") * 0.80)   # 20% remaining
	if mech.weapon_controller != null:
		mech.weapon_controller.ammo_in_mag = 0
		mech.weapon_controller.reserve_ammo = 0

	var saved_tf: Transform3D = mech.global_transform
	var opened_at_station: bool = main.try_open_loadout_menu()
	check.call(opened_at_station, "try_open_loadout_menu succeeds when occupying friendly ammo_loadout station")
	check.call(loadout_ui.is_menu_open(), "LoadoutSelectUI opens at ammo_loadout station")
	check.call(loadout_ui.is_in_place_mode(), "LoadoutSelectUI opens in in-place swap mode")

	# Swap role & weapon in place
	loadout_ui.select_role("heavy")
	loadout_ui.select_weapon("smoothbore_cannon")
	loadout_ui.request_deploy()

	var new_mech := main.get_active_mech() as MechBase
	check.call(new_mech != null and new_mech != mech, "In-place swap spawns new mech instance")
	if new_mech != null:
		check.call(main.get_current_role_id() == "heavy", "In-place swap updates role to heavy")
		check.call(main.get_current_weapon_id() == "smoothbore_cannon", "In-place swap updates weapon to smoothbore_cannon")
		check.call(new_mech.global_position.distance_to(saved_tf.origin) < 0.05, "In-place swap preserves mech position")
		check.call(new_mech.global_basis.z.dot(saved_tf.basis.z) > 0.99, "In-place swap preserves mech facing")

		var new_pdc: PartDamageComponent = new_mech.get_part_damage_component()
		check.call(absf(new_pdc.get_part_hp_ratio("torso") - 0.60) < 0.02, "In-place swap preserves torso HP ratio (~60%)")
		check.call(absf(new_pdc.get_part_hp_ratio("legs") - 0.40) < 0.02, "In-place swap preserves legs HP ratio (~40%)")
		check.call(absf(new_pdc.get_part_hp_ratio("arms") - 0.20) < 0.02, "In-place swap preserves arms HP ratio (~20%)")

		var ws: Dictionary = new_mech.get_weapon_status()
		check.call(int(ws.get("ammo_in_mag", 0)) == int(ws.get("mag_size", 0)), "In-place swap refills magazine ammo")
		check.call(int(ws.get("reserve_ammo", 0)) == int(ws.get("max_reserve_ammo", 0)), "In-place swap refills reserve ammo")
	await tree.process_frame

	# 3. Auto-close loadout UI when plant ownership is lost while menu is open
	var reopened: bool = main.try_open_loadout_menu()
	check.call(reopened and loadout_ui.is_menu_open(), "Re-opening loadout menu at station succeeds after swap")
	plant.owner_team = 1
	station.step_station(0.1)
	main._validate_in_place_loadout_menu()
	check.call(not loadout_ui.is_menu_open(), "In-place loadout UI auto-closes when station ownership is lost")

	main.queue_free()
	await tree.process_frame


func test_station_hud_prompts_reflect_ownership_and_occupancy(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "Main.tscn loads for station HUD prompt test")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var hud := main.get_combat_hud() as CombatHUD
	var mech := main.get_active_mech() as MechBase
	check.call(hud != null and mech != null, "HUD and active mech ready")
	if hud == null or mech == null:
		main.queue_free()
		await tree.process_frame
		return

	var holder := Node3D.new()
	main.add_child(holder)
	var plant := RelayPlant.new()
	plant.plant_id = "H"
	plant.owner_team = -1
	holder.add_child(plant)

	var ammo_station: PlantSupplyStation = _make_station(holder, "ammo_loadout", plant, Vector3(20.0, 0.0, 20.0))
	var repair_station: PlantSupplyStation = _make_station(holder, "repair", plant, Vector3(30.0, 0.0, 20.0))
	mech.global_position = Vector3(20.0, 1.5, 20.0)

	# Neutral/enemy station
	ammo_station.register_mech(mech)
	main._update_station_hud_prompt()
	check.call(hud.is_station_prompt_visible(), "Prompt visible inside neutral station")
	check.call(hud.get_station_prompt_text().contains("使用不可"), "Neutral station prompt reports unusable")

	# Friendly ammo_loadout occupied by player
	plant.owner_team = 0
	ammo_station.step_station(0.1)
	main._update_station_hud_prompt()
	check.call(hud.get_station_prompt_text().contains("[E] / [B]"), "Friendly ammo_loadout prompt displays loadout hotkey hint")

	# Occupied by another mech
	ammo_station.unregister_mech(mech)
	var ally_packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var ally_mech := ally_packed.instantiate() as MechBase
	ally_mech.team_id = 0
	holder.add_child(ally_mech)
	ammo_station.register_mech(ally_mech)
	ammo_station.register_mech(mech)
	main._update_station_hud_prompt()
	check.call(hud.get_station_prompt_text().contains("OCCUPIED"), "Occupied station prompt reports OCCUPIED")
	ammo_station.unregister_mech(mech)
	ammo_station.unregister_mech(ally_mech)

	# Friendly repair station occupied by player
	mech.global_position = Vector3(30.0, 1.5, 20.0)
	repair_station.register_mech(mech)
	main._update_station_hud_prompt()
	check.call(hud.get_station_prompt_text().contains("機体修理"), "Friendly repair station prompt reports repair status")

	# Leaving station clears prompt
	repair_station.unregister_mech(mech)
	main._update_station_hud_prompt()
	check.call(not hud.is_station_prompt_visible(), "Leaving station clears HUD station prompt")

	main.queue_free()
	await tree.process_frame


func test_ai_pile_bunker_locked_retreats_for_repair_without_triggering(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var root := Node3D.new()
	tree.root.add_child(root)

	var biped_packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var assault_preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData
	check.call(biped_packed != null and assault_preset != null and pb_weapon != null, "Assets load for AI pile bunker lock test")
	if biped_packed == null or assault_preset == null or pb_weapon == null:
		root.queue_free()
		await tree.process_frame
		return

	var ai_mech := biped_packed.instantiate() as MechBase
	ai_mech.team_id = 0
	ai_mech.position = Vector3(0.0, 0.0, 0.0)
	root.add_child(ai_mech)
	ai_mech.apply_preset(assault_preset, pb_weapon)

	var enemy_mech := biped_packed.instantiate() as MechBase
	enemy_mech.team_id = 1
	enemy_mech.position = Vector3(0.0, 0.0, -6.0)
	root.add_child(enemy_mech)
	enemy_mech.apply_preset(assault_preset)

	var ctrl := MechAIController.new()
	ctrl.auto_step_in_physics = false
	root.add_child(ctrl)
	ctrl.bind_mech(ai_mech, "assault", "PB-AI")

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [ai_mech]
	bb.enemy_mechs = [enemy_mech]
	bb.set_friendly_supply_pos(Vector3(0.0, 0.0, 80.0))

	# Damage legs below 30% while torso remains 100% -> triggers pile bunker integrity lock
	var pdc: PartDamageComponent = ai_mech.get_part_damage_component()
	pdc.apply_damage("legs", pdc.get_part_max_hp("legs") * 0.75) # 25% remaining
	var pb: PileBunkerComponent = ai_mech.get_pile_bunker_component()
	check.call(pb != null and pb.is_integrity_locked(), "PileBunkerComponent reports integrity locked when legs < 30%")

	var input_state: MechInputState = ctrl.step_ai(0.1, bb, false)
	check.call(ctrl.get_current_goal() == "RETREAT_REPAIR", "Locked Pile Bunker AI transitions to RETREAT_REPAIR (got '%s')" % ctrl.get_current_goal())
	check.call(not input_state.fire_pressed, "Locked Pile Bunker AI does not attempt to trigger pile bunker")

	root.queue_free()
	await tree.process_frame


func test_ai_prefers_available_friendly_stations_and_reroutes_when_occupied(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var root := Node3D.new()
	tree.root.add_child(root)

	var biped_packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var assault_preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	var mg_weapon := ResourceLoader.load(HEAVY_MG_WEAPON_PATH) as WeaponData
	check.call(biped_packed != null and assault_preset != null and mg_weapon != null, "Assets load for AI station routing test")
	if biped_packed == null or assault_preset == null or mg_weapon == null:
		root.queue_free()
		await tree.process_frame
		return

	var ai_mech := biped_packed.instantiate() as MechBase
	ai_mech.team_id = 0
	ai_mech.position = Vector3(0.0, 0.0, 0.0)
	root.add_child(ai_mech)
	ai_mech.apply_preset(assault_preset, mg_weapon)

	var other_ally := biped_packed.instantiate() as MechBase
	other_ally.team_id = 0
	other_ally.position = Vector3(40.0, 0.0, 40.0)
	root.add_child(other_ally)
	other_ally.apply_preset(assault_preset, mg_weapon)

	var plant := RelayPlant.new()
	plant.plant_id = "S"
	plant.owner_team = 0
	root.add_child(plant)

	var repair_pos := Vector3(0.0, 0.0, 22.0)
	var ammo_pos := Vector3(14.0, 0.0, 18.0)
	var base_pos := Vector3(0.0, 0.0, 110.0)

	var repair_station: PlantSupplyStation = _make_station(root, "repair", plant, repair_pos)
	var ammo_station: PlantSupplyStation = _make_station(root, "ammo_loadout", plant, ammo_pos)

	var ctrl := MechAIController.new()
	ctrl.auto_step_in_physics = false
	root.add_child(ctrl)
	ctrl.bind_mech(ai_mech, "assault", "STATION-AI")

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [ai_mech, other_ally]
	bb.enemy_mechs = []
	bb.set_friendly_supply_pos(base_pos)

	# 1. Low torso HP -> chooses nearer available friendly repair station over base
	var pdc: PartDamageComponent = ai_mech.get_part_damage_component()
	pdc.apply_damage("torso", pdc.get_part_max_hp("torso") * 0.80)
	ctrl.step_ai(0.3, bb, false)
	check.call(ctrl.get_current_goal() == "RETREAT_REPAIR", "Damaged AI enters RETREAT_REPAIR")
	check.call(ctrl.get_target_position().distance_to(repair_pos) < 0.5, "Damaged AI targets nearest available friendly repair station")

	# 2. Another mech occupies the repair station -> AI switches to base fallback
	repair_station.register_mech(other_ally)
	ctrl.step_ai(0.3, bb, false)
	check.call(ctrl.get_current_goal() == "RETREAT_REPAIR", "AI stays in RETREAT_REPAIR when station occupied")
	check.call(ctrl.get_target_position().distance_to(base_pos) < 0.5, "AI switches to base supply zone when repair station is occupied")
	repair_station.unregister_mech(other_ally)

	# 3. Full HP + low ammo -> chooses nearer available friendly ammo_loadout station
	pdc.reset_full()
	if ai_mech.weapon_controller != null:
		ai_mech.weapon_controller.ammo_in_mag = 0
		ai_mech.weapon_controller.reserve_ammo = 0
	ctrl.step_ai(0.3, bb, false)
	check.call(ctrl.get_current_goal() == "RETREAT_RESUPPLY", "Low-ammo AI enters RETREAT_RESUPPLY")
	check.call(ctrl.get_target_position().distance_to(ammo_pos) < 0.5, "Low-ammo AI targets nearest available friendly ammo_loadout station")

	# 4. Another mech occupies ammo station -> AI switches to base fallback
	ammo_station.register_mech(other_ally)
	ctrl.step_ai(0.3, bb, false)
	check.call(ctrl.get_current_goal() == "RETREAT_RESUPPLY", "AI stays in RETREAT_RESUPPLY when ammo station occupied")
	check.call(ctrl.get_target_position().distance_to(base_pos) < 0.5, "AI switches to base supply zone when ammo station is occupied")

	root.queue_free()
	await tree.process_frame
