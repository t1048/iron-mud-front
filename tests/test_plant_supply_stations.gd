extends RefCounted

const STATION_SCENE_PATH := "res://scenes/battlefield/PlantSupplyStation.tscn"
const PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"
const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"


class MockStationMech:
	extends Node3D

	var team_id: int = 0
	var destroyed: bool = false
	var repair_total: float = 0.0
	var ammo_resupplied_total: float = 0.0
	var resupply_calls: int = 0
	var repair_calls: int = 0

	func is_destroyed() -> bool:
		return destroyed

	func repair_all(amount: float) -> float:
		repair_calls += 1
		repair_total += amount
		return amount

	func resupply_ammo(ratio: float, _include_gadgets: bool = true) -> bool:
		resupply_calls += 1
		ammo_resupplied_total += ratio
		return true


func _get_tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


func _spawn_biped(parent: Node3D, team: int, pos: Vector3) -> BipedRollerMech:
	var scene := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	if scene == null or preset == null:
		return null
	var mech := scene.instantiate() as BipedRollerMech
	mech.team_id = team
	parent.add_child(mech)
	mech.global_position = pos
	mech.apply_preset(preset)
	return mech


func test_neutral_and_enemy_station_inaccessible(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "StationAccessTest"
	tree.root.add_child(container)

	var plant_scene := ResourceLoader.load(PLANT_SCENE_PATH) as PackedScene
	var station_scene := ResourceLoader.load(STATION_SCENE_PATH) as PackedScene
	check.call(plant_scene != null and station_scene != null, "RelayPlant and PlantSupplyStation scenes load cleanly")
	if plant_scene == null or station_scene == null:
		container.queue_free()
		await tree.process_frame
		return

	var plant := plant_scene.instantiate() as RelayPlant
	plant.owner_team = -1
	container.add_child(plant)

	var station := station_scene.instantiate() as PlantSupplyStation
	station.station_type = PlantSupplyStation.TYPE_AMMO_LOADOUT
	container.add_child(station)
	station.set_linked_plant(plant)

	var friendly := MockStationMech.new()
	friendly.team_id = 0
	container.add_child(friendly)

	check.call(station.is_in_group("plant_supply_stations"), "Station joins 'plant_supply_stations' group")
	check.call(station.get_owner_team() == -1, "Neutral plant gives owner_team == -1")
	check.call(not station.is_available_for(friendly), "Neutral station is not available for friendly mech")

	station.register_mech(friendly)
	station.step_station(1.0)
	check.call(station.get_occupant() == null, "Neutral station does not grant occupancy")
	check.call(not station.can_mech_open_loadout(friendly), "Neutral station denies loadout access")
	check.call(friendly.resupply_calls == 0, "Neutral station does not resupply mech")

	# Enemy owns plant -> still inaccessible to friendly
	plant.reset_plant(1)
	station.step_station(1.0)
	check.call(station.get_owner_team() == 1, "Enemy-owned plant updates station owner_team to 1")
	check.call(not station.is_available_for(friendly), "Enemy station is not available for friendly mech")
	check.call(station.get_occupant() == null, "Enemy station does not grant occupancy to friendly mech")
	check.call(friendly.resupply_calls == 0, "Enemy station does not resupply friendly mech")

	container.queue_free()
	await tree.process_frame


func test_fifo_single_occupant_and_handover_on_exit_and_destroy(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "StationFifoTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "A"
	plant.owner_team = 0
	container.add_child(plant)

	var station := PlantSupplyStation.new()
	station.station_type = PlantSupplyStation.TYPE_AMMO_LOADOUT
	station.supply_rate_per_sec = 0.5
	container.add_child(station)
	station.set_linked_plant(plant)

	var occ_events: Array = []
	station.occupant_changed.connect(func(_st: PlantSupplyStation, old_m: Node, new_m: Node) -> void:
		occ_events.append([old_m, new_m])
	)

	var m1 := MockStationMech.new()
	m1.team_id = 0
	container.add_child(m1)
	var m2 := MockStationMech.new()
	m2.team_id = 0
	container.add_child(m2)
	var m3 := MockStationMech.new()
	m3.team_id = 0
	container.add_child(m3)

	# 1. m1 enters first -> occupies; m2 enters second -> waiting, no effect
	station.register_mech(m1)
	station.register_mech(m2)
	station.register_mech(m3)

	check.call(station.is_occupied_by(m1), "First mech m1 becomes sole occupant")
	check.call(station.is_occupied_by_other(m2), "Second mech m2 sees station occupied by other")
	check.call(station.is_available_for(m1), "Station is available for current occupant m1")
	check.call(not station.is_available_for(m2), "Station is NOT available for second mech m2")
	check.call(station.can_mech_open_loadout(m1), "Occupant m1 can open loadout on ammo_loadout station")
	check.call(not station.can_mech_open_loadout(m2), "Non-occupant m2 cannot open loadout")

	station.step_station(0.5)
	check.call(m1.resupply_calls > 0, "Occupant m1 receives ammo resupply")
	check.call(m2.resupply_calls == 0 and m3.resupply_calls == 0, "Waiting mechs m2/m3 receive zero resupply")

	# 2. m1 exits -> m2 inherits occupancy in FIFO order
	station.unregister_mech(m1)
	check.call(station.is_occupied_by(m2), "After m1 exits, m2 inherits occupancy first (FIFO)")
	check.call(not station.is_occupied_by(m1), "Exited m1 is no longer occupant")
	check.call(occ_events.size() >= 2 and occ_events[-1][0] == m1 and occ_events[-1][1] == m2, "occupant_changed emitted (m1 -> m2)")

	station.step_station(0.5)
	check.call(m2.resupply_calls > 0, "New occupant m2 receives resupply")
	check.call(m3.resupply_calls == 0, "m3 still waiting and receives zero resupply")

	# 3. m2 is destroyed -> m3 inherits occupancy immediately
	m2.destroyed = true
	station.step_station(0.5)
	check.call(station.is_occupied_by(m3), "After m2 is destroyed, m3 inherits occupancy")
	check.call(m3.resupply_calls > 0, "m3 receives resupply after inheriting occupancy")

	container.queue_free()
	await tree.process_frame


func test_ownership_loss_releases_occupant_immediately(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "StationOwnerLossTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "B"
	plant.owner_team = 0
	container.add_child(plant)

	var station := PlantSupplyStation.new()
	station.station_type = PlantSupplyStation.TYPE_REPAIR
	station.repair_rate_per_sec = 30.0
	container.add_child(station)
	station.set_linked_plant(plant)

	var owner_events: Array[int] = []
	var occ_events: Array = []
	station.station_owner_changed.connect(func(_st: PlantSupplyStation, new_owner: int) -> void:
		owner_events.append(new_owner)
	)
	station.occupant_changed.connect(func(_st: PlantSupplyStation, old_m: Node, new_m: Node) -> void:
		occ_events.append([old_m, new_m])
	)

	var friendly := MockStationMech.new()
	friendly.team_id = 0
	container.add_child(friendly)
	var enemy := MockStationMech.new()
	enemy.team_id = 1
	container.add_child(enemy)

	station.register_mech(friendly)
	station.register_mech(enemy)
	check.call(station.is_occupied_by(friendly), "Friendly occupies team-0 station")

	# Neutralize plant -> immediate release
	plant.reset_plant(-1)
	check.call(station.get_occupant() == null, "Neutralizing plant immediately releases occupant")
	check.call(owner_events.has(-1), "station_owner_changed emitted for neutral (-1)")
	check.call(not occ_events.is_empty() and occ_events[-1][0] == friendly and occ_events[-1][1] == null, "occupant_changed emitted (friendly -> null)")

	var repair_before: float = friendly.repair_total
	station.step_station(1.0)
	check.call(is_equal_approx(friendly.repair_total, repair_before), "No repair occurs while plant is neutral")

	# Enemy captures plant -> waiting enemy mech immediately becomes occupant
	plant.reset_plant(1)
	check.call(station.is_occupied_by(enemy), "When enemy captures plant, waiting enemy mech immediately becomes occupant")
	station.step_station(0.5)
	check.call(enemy.repair_total > 0.0, "Enemy occupant receives repair after capturing plant")

	container.queue_free()
	await tree.process_frame


func test_continuous_ammo_gadget_resupply_and_repair_and_no_plant_auto_resupply(check: Callable) -> void:
	var tree := _get_tree()
	var container := Node3D.new()
	container.name = "StationContinuousServiceTest"
	tree.root.add_child(container)

	var mech := _spawn_biped(container, 0, Vector3.ZERO)
	check.call(mech != null, "BipedRollerMech spawned for continuous station test")
	if mech == null:
		container.queue_free()
		await tree.process_frame
		return

	mech.set_q_gadget(GadgetLoadoutComponent.GADGET_JAVELIN)
	mech.set_x_gadget(GadgetLoadoutComponent.GADGET_SMOKE)

	var plant := RelayPlant.new()
	plant.plant_id = "C"
	plant.owner_team = 0
	container.add_child(plant)

	# 1. Existing RelayPlant must NOT auto-resupply ammo
	mech.weapon_controller.reserve_ammo = 0
	mech.gadget_loadout.javelin_launcher.current_ammo = 0
	mech.gadget_loadout.smoke_dispenser.current_charges = 0
	plant.register_mech(mech)
	plant.step_plant(5.0)
	check.call(mech.weapon_controller.reserve_ammo == 0, "RelayPlant does NOT auto-resupply primary ammo")
	check.call(mech.gadget_loadout.javelin_launcher.current_ammo == 0, "RelayPlant does NOT auto-resupply Q gadget")
	check.call(mech.gadget_loadout.smoke_dispenser.current_charges == 0, "RelayPlant does NOT auto-resupply X gadget")
	plant.unregister_mech(mech)

	# 2. ammo_loadout station continuously resupplies primary ammo + Q/X gadgets over time
	var ammo_station := PlantSupplyStation.new()
	ammo_station.station_type = PlantSupplyStation.TYPE_AMMO_LOADOUT
	ammo_station.supply_rate_per_sec = 0.35
	container.add_child(ammo_station)
	ammo_station.set_linked_plant(plant)

	ammo_station.register_mech(mech)
	check.call(ammo_station.can_mech_open_loadout(mech), "Occupant can open loadout on ammo_loadout station")

	# Short time (0.4s): partial primary ammo refill, not instant full
	for _i in range(4):
		ammo_station.step_station(0.1)
	var mid_reserve: int = mech.weapon_controller.reserve_ammo
	var cap: int = maxi(mech.weapon_controller.max_reserve_ammo, mech.weapon_controller.mag_size * 4)
	check.call(mid_reserve > 0 and mid_reserve < cap, "Primary ammo refills progressively over time (mid=%d, cap=%d)" % [mid_reserve, cap])

	# Longer time (3.0s): reaches full primary + Q javelin + X smoke
	for _i in range(30):
		ammo_station.step_station(0.1)
	check.call(mech.weapon_controller.reserve_ammo == cap, "Primary reserve ammo reaches cap after continuous resupply")
	check.call(
		mech.gadget_loadout.javelin_launcher.current_ammo == mech.gadget_loadout.javelin_launcher.max_ammo,
		"Q-slot javelin refills to max"
	)
	check.call(
		mech.gadget_loadout.smoke_dispenser.current_charges == mech.gadget_loadout.smoke_dispenser.max_charges,
		"X-slot smoke refills to max"
	)
	ammo_station.unregister_mech(mech)

	# 3. repair station continuously heals all parts & clears broken status, denies loadout
	var repair_station := PlantSupplyStation.new()
	repair_station.station_type = PlantSupplyStation.TYPE_REPAIR
	repair_station.repair_rate_per_sec = 25.0
	container.add_child(repair_station)
	repair_station.set_linked_plant(plant)

	var pdc: PartDamageComponent = mech.get_part_damage_component()
	var max_torso: float = pdc.get_part_max_hp("torso")
	var max_legs: float = pdc.get_part_max_hp("legs")
	var max_arms: float = pdc.get_part_max_hp("arms")
	pdc.apply_damage("torso", max_torso * 0.5)
	pdc.apply_damage("legs", max_legs + 10.0) # Break legs
	pdc.apply_damage("arms", max_arms * 0.5)
	check.call(pdc.is_part_broken("legs"), "Legs broken prior to entering repair station")

	mech.weapon_controller.reserve_ammo = 0
	repair_station.register_mech(mech)
	check.call(repair_station.is_occupied_by(mech), "Mech occupies repair station")
	check.call(not repair_station.can_mech_open_loadout(mech), "Repair station does NOT allow opening loadout")

	var torso_before: float = pdc.get_part_hp("torso")
	repair_station.step_station(0.5)
	var torso_mid: float = pdc.get_part_hp("torso")
	check.call(torso_mid > torso_before and torso_mid < max_torso, "Repair station heals continuously (%.1f -> %.1f / %.1f)" % [torso_before, torso_mid, max_torso])
	check.call(not pdc.is_part_broken("legs"), "Repair station clears broken legs state")
	check.call(mech.weapon_controller.reserve_ammo == 0, "Repair station does NOT resupply ammo")

	var max_part_hp: float = maxf(max_torso, maxf(max_legs, max_arms))
	var steps_to_full: int = int(ceil((max_part_hp / repair_station.repair_rate_per_sec) / 0.1)) + 5
	for _i in range(steps_to_full):
		repair_station.step_station(0.1)
	check.call(is_equal_approx(pdc.get_part_hp("torso"), max_torso), "Torso reaches full HP")
	check.call(is_equal_approx(pdc.get_part_hp("legs"), max_legs), "Legs reach full HP")
	check.call(is_equal_approx(pdc.get_part_hp("arms"), max_arms), "Arms reach full HP")

	container.queue_free()
	await tree.process_frame


func test_industrial_ruins_map_places_six_linked_stations(check: Callable) -> void:
	var tree := _get_tree()
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads cleanly")
	if packed == null:
		return

	var map_node := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map_node)
	await tree.process_frame

	var stations: Array[PlantSupplyStation] = map_node.get_plant_supply_stations()
	check.call(stations.size() == 6, "IndustrialRuinsMap has exactly 6 PlantSupplyStations (got %d)" % stations.size())

	var per_plant := {}
	for st in stations:
		check.call(st.is_in_group("plant_supply_stations"), "%s is in 'plant_supply_stations' group" % st.name)
		var linked: RelayPlant = st.get_linked_plant()
		check.call(linked != null, "%s has valid linked RelayPlant" % st.name)
		if linked == null:
			continue
		var pid: String = linked.plant_id
		if not per_plant.has(pid):
			per_plant[pid] = {"ammo_loadout": 0, "repair": 0}
		var stype: String = st.get_station_type()
		if per_plant[pid].has(stype):
			per_plant[pid][stype] = int(per_plant[pid][stype]) + 1

		var dist: float = st.get_station_world_position().distance_to(linked.global_position)
		check.call(dist >= 10.0 and dist <= 20.0, "%s is placed beside RelayPlant %s (dist=%.1fm)" % [st.name, pid, dist])

	for pid in ["A", "B", "C"]:
		check.call(
			per_plant.has(pid) and int(per_plant[pid]["ammo_loadout"]) == 1 and int(per_plant[pid]["repair"]) == 1,
			"RelayPlant %s has 1 ammo_loadout and 1 repair station" % pid
		)

	map_node.queue_free()
	await tree.process_frame
