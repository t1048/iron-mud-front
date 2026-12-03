extends RefCounted

const MAIN_SCENE_PATH := "res://scenes/Main.tscn"
const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const COMBAT_HUD_PATH := "res://scenes/ui/CombatHUD.tscn"
const SUPPLY_ZONE_PATH := "res://scenes/battlefield/SupplyRepairZone.tscn"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const DT := 1.0 / 60.0


func _create_test_arena(tree: SceneTree, arena_name: String) -> Node3D:
	var arena := Node3D.new()
	arena.name = arena_name

	var floor_body := StaticBody3D.new()
	floor_body.name = "TestFloor"
	var floor_col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(500.0, 2.0, 500.0)
	floor_col.shape = box
	floor_body.add_child(floor_col)
	floor_body.position = Vector3(0.0, -1.0, 0.0)
	arena.add_child(floor_body)

	tree.root.add_child(arena)
	return arena


func _cleanup_nodes(tree: SceneTree, nodes: Array[Node]) -> void:
	for node in nodes:
		if node != null and is_instance_valid(node):
			node.queue_free()
	await tree.process_frame


func _collect_root_children_ids(tree: SceneTree) -> Dictionary:
	var ids: Dictionary = {}
	for child in tree.root.get_children():
		ids[child.get_instance_id()] = true
	return ids


func _cleanup_spawned_root_children(tree: SceneTree, before_ids: Dictionary) -> void:
	for child in tree.root.get_children():
		if not before_ids.has(child.get_instance_id()):
			if is_instance_valid(child):
				child.queue_free()
	await tree.process_frame


func _find_new_projectiles(tree: SceneTree, before_ids: Dictionary) -> Array[BallisticProjectile]:
	var result: Array[BallisticProjectile] = []
	for child in tree.root.get_children():
		if not before_ids.has(child.get_instance_id()) and child is BallisticProjectile:
			result.append(child as BallisticProjectile)
	return result


func _make_input(
	move_dir: Vector2 = Vector2.ZERO,
	aim_yaw: float = 0.0,
	aim_pitch: float = 0.0,
	fire_pressed: bool = false,
	reload_pressed: bool = false,
	anchor_pressed: bool = false
) -> MechInputState:
	var state := MechInputState.new()
	state.move_dir = move_dir
	state.aim_yaw = aim_yaw
	state.aim_pitch = aim_pitch
	state.fire_pressed = fire_pressed
	state.reload_pressed = reload_pressed
	state.anchor_pressed = anchor_pressed
	state.has_aim_point = false
	return state


func _step_mech(tree: SceneTree, mech: Node, input_state: MechInputState, frames: int) -> void:
	for _i in range(frames):
		mech.apply_input(input_state, DT)
		await tree.physics_frame


func _horiz_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# AC-01: 押しっぱなしの移動と慣性減速
func test_ac01_continuous_movement_and_inertia(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "AC-01: BipedRollerMech.tscn loads")
	if packed == null:
		return

	var arena := _create_test_arena(tree, "AC01Arena")
	var mech := packed.instantiate() as BipedRollerMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)

	await _step_mech(tree, mech, _make_input(), 10)
	var start_pos: Vector3 = mech.global_position
	var fwd_input := _make_input(Vector2(0.0, 1.0), 0.0)

	# Hold forward input across 3 consecutive intervals to confirm continuous movement without stalling
	await _step_mech(tree, mech, fwd_input, 20)
	var dist_1: float = _horiz_distance(mech.global_position, start_pos)
	var speed_1: float = mech.get_speed_mps()

	await _step_mech(tree, mech, fwd_input, 20)
	var dist_2: float = _horiz_distance(mech.global_position, start_pos)
	var speed_2: float = mech.get_speed_mps()

	await _step_mech(tree, mech, fwd_input, 20)
	var dist_3: float = _horiz_distance(mech.global_position, start_pos)
	var speed_3: float = mech.get_speed_mps()

	check.call(
		dist_1 > 0.2 and dist_2 > dist_1 + 0.5 and dist_3 > dist_2 + 1.0,
		"AC-01: BipedRollerMech moves continuously without stalling (d1=%.2f, d2=%.2f, d3=%.2f)" % [dist_1, dist_2, dist_3]
	)
	check.call(
		speed_1 > 1.0 and speed_2 >= speed_1 and speed_3 > 5.0,
		"AC-01: BipedRollerMech accelerates and sustains speed (v1=%.2f, v2=%.2f, v3=%.2f)" % [speed_1, speed_2, speed_3]
	)

	# Release input: inertia keeps mech gliding briefly before smoothly decelerating to near-stop
	var neutral_input := _make_input(Vector2.ZERO, 0.0)
	await _step_mech(tree, mech, neutral_input, 4)
	var coast_speed: float = mech.get_speed_mps()
	check.call(
		coast_speed > 0.5 and coast_speed < speed_3,
		"AC-01: Releasing input glides with inertia and begins decelerating (coast=%.2f < cruise=%.2f)" % [coast_speed, speed_3]
	)

	await _step_mech(tree, mech, neutral_input, 180)
	var stop_speed: float = mech.get_speed_mps()
	check.call(
		stop_speed < 0.5,
		"AC-01: BipedRollerMech decelerates smoothly to near-stop (stop=%.2f m/s)" % stop_speed
	)

	await _cleanup_nodes(tree, [arena])


# AC-02: 上半身・下半身独立照準と実弾発射方向
func test_ac02_independent_upper_lower_aim(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var before_ids := _collect_root_children_ids(tree)
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "AC-02: BipedRollerMech.tscn loads")
	if packed == null:
		return

	var arena := _create_test_arena(tree, "AC02Arena")
	var mech := packed.instantiate() as BipedRollerMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)

	var upper_body := mech.get_node_or_null("UpperBody") as Node3D
	var lower_body := mech.get_node_or_null("LowerBody") as Node3D
	check.call(upper_body != null and lower_body != null, "AC-02: UpperBody and LowerBody nodes exist")
	if upper_body == null or lower_body == null:
		await _cleanup_spawned_root_children(tree, before_ids)
		return

	await _step_mech(tree, mech, _make_input(), 10)
	# Establish forward travel along -Z (yaw = 0) so LowerBody aligns with -Z
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0), 0.0), 40)

	# Rotate aim 90 deg left (PI * 0.5 -> facing -X) while coasting so LowerBody stays near 0
	var aim_yaw: float = PI * 0.5
	await _step_mech(tree, mech, _make_input(Vector2.ZERO, aim_yaw), 35)

	var upper_yaw: float = upper_body.global_rotation.y
	var lower_yaw: float = lower_body.global_rotation.y
	var yaw_sep: float = absf(angle_difference(upper_yaw, lower_yaw))
	check.call(
		yaw_sep > 0.8,
		"AC-02: UpperBody rotates independently from LowerBody travel direction (sep=%.2f rad)" % yaw_sep
	)

	# Fire along aimed direction and inspect spawned BallisticProjectile velocity
	var pre_fire_ids := _collect_root_children_ids(tree)
	mech.apply_input(_make_input(Vector2.ZERO, aim_yaw, 0.0, true), DT)
	await tree.physics_frame

	var spawned_projs: Array[BallisticProjectile] = _find_new_projectiles(tree, pre_fire_ids)
	check.call(spawned_projs.size() >= 1, "AC-02: Firing spawns BallisticProjectile (count=%d)" % spawned_projs.size())
	if not spawned_projs.is_empty():
		var proj: BallisticProjectile = spawned_projs[0]
		var proj_horiz := Vector3(proj.velocity.x, 0.0, proj.velocity.z).normalized()
		var upper_fwd := Vector3(-upper_body.global_basis.z.x, 0.0, -upper_body.global_basis.z.z).normalized()
		var lower_fwd := Vector3(-lower_body.global_basis.z.x, 0.0, -lower_body.global_basis.z.z).normalized()

		var aim_alignment: float = proj_horiz.dot(upper_fwd)
		var travel_alignment: float = proj_horiz.dot(lower_fwd)
		check.call(
			aim_alignment > 0.9,
			"AC-02: Projectile fires along UpperBody aim direction (dot=%.3f)" % aim_alignment
		)
		check.call(
			travel_alignment < 0.5,
			"AC-02: Projectile direction is distinct from LowerBody travel direction (dot=%.3f)" % travel_alignment
		)

	await _cleanup_spawned_root_children(tree, before_ids)


# AC-03: 実弾射撃・弾道落下・マガジン枯渇・リロード・HUD表示
func test_ac03_ballistic_fire_and_reload(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var before_ids := _collect_root_children_ids(tree)
	var mech_packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var hud_packed := ResourceLoader.load(COMBAT_HUD_PATH) as PackedScene
	check.call(mech_packed != null and hud_packed != null, "AC-03: BipedRollerMech and CombatHUD scenes load")
	if mech_packed == null or hud_packed == null:
		return

	var arena := _create_test_arena(tree, "AC03Arena")
	var mech := mech_packed.instantiate() as BipedRollerMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)

	var hud := hud_packed.instantiate() as CombatHUD
	arena.add_child(hud)
	await tree.process_frame

	var wc: WeaponController = mech.weapon_controller
	check.call(wc != null, "AC-03: Mech has WeaponController")
	if wc == null:
		await _cleanup_spawned_root_children(tree, before_ids)
		return

	# Configure short magazine and fast fire/reload to verify full cycle cleanly
	wc.mag_size = 3
	wc.ammo_in_mag = 3
	wc.reserve_ammo = 3
	wc.fire_rate = 25.0
	wc.reload_time = 0.4

	# Fire 1st shot and verify BallisticProjectile velocity and gravity drop
	var pre_fire_ids := _collect_root_children_ids(tree)
	mech.apply_input(_make_input(Vector2.ZERO, 0.0, 0.0, true), DT)
	var projs: Array[BallisticProjectile] = _find_new_projectiles(tree, pre_fire_ids)
	check.call(projs.size() == 1, "AC-03: Firing spawns a BallisticProjectile")
	if not projs.is_empty():
		var proj: BallisticProjectile = projs[0]
		var initial_speed: float = proj.velocity.length()
		var initial_vy: float = proj.velocity.y
		check.call(initial_speed > 20.0, "AC-03: Projectile has ballistic muzzle velocity (%.2f m/s)" % initial_speed)
		check.call(proj.gravity > 0.0, "AC-03: Projectile has positive gravity (%.2f)" % proj.gravity)
		for _i in range(4):
			await tree.physics_frame
		if is_instance_valid(proj):
			check.call(
				proj.velocity.y < initial_vy,
				"AC-03: Projectile velocity.y drops under gravity (%.2f -> %.2f)" % [initial_vy, proj.velocity.y]
			)

	# Deplete remaining rounds in magazine to 0 -> enters reloading state
	var fire_input := _make_input(Vector2.ZERO, 0.0, 0.0, true)
	for _i in range(25):
		if wc.ammo_in_mag == 0 and wc.is_reloading:
			break
		mech.apply_input(fire_input, DT)
		await tree.physics_frame

	check.call(wc.ammo_in_mag == 0, "AC-03: Magazine depletes to 0 (got %d)" % wc.ammo_in_mag)
	check.call(wc.is_reloading, "AC-03: WeaponController enters reloading state when mag reaches 0")

	# CombatHUD reflects reloading state
	hud.update_hud(mech.get_weapon_status())
	var ammo_state_label := hud.get_node_or_null("AmmoPanel/AmmoVBox/AmmoStateLabel") as Label
	var reload_container := hud.get_node_or_null("CrosshairRoot/ReloadContainer") as Control
	var out_of_ammo_label := hud.get_node_or_null("CrosshairRoot/OutOfAmmoLabel") as Label
	check.call(
		ammo_state_label != null and ammo_state_label.text == "RELOADING...",
		"AC-03: CombatHUD AmmoStateLabel displays RELOADING..."
	)
	check.call(
		reload_container != null and reload_container.visible,
		"AC-03: CombatHUD ReloadContainer is visible while reloading"
	)
	check.call(
		out_of_ammo_label != null and not out_of_ammo_label.visible,
		"AC-03: CombatHUD OutOfAmmoLabel stays hidden while reserve ammo remains"
	)

	# Complete reload, then empty all reserve ammo to verify OUT OF AMMO display
	await _step_mech(tree, mech, _make_input(), 35)
	check.call(not wc.is_reloading and wc.ammo_in_mag == 3 and wc.reserve_ammo == 0, "AC-03: Reload restores mag from reserve")

	for _i in range(30):
		if wc.ammo_in_mag == 0:
			break
		mech.apply_input(fire_input, DT)
		await tree.physics_frame

	var empty_status: Dictionary = mech.get_weapon_status()
	check.call(bool(empty_status.get("out_of_ammo", false)), "AC-03: Weapon reports out_of_ammo when mag and reserve are 0")
	hud.update_hud(empty_status)
	check.call(
		ammo_state_label != null and ammo_state_label.text == "OUT OF AMMO",
		"AC-03: CombatHUD AmmoStateLabel displays OUT OF AMMO when completely empty"
	)
	check.call(
		out_of_ammo_label != null and out_of_ammo_label.visible,
		"AC-03: CombatHUD OutOfAmmoLabel is visible when completely empty"
	)

	await _cleanup_spawned_root_children(tree, before_ids)


# AC-04: 部位破損ペナルティと修理（ベース補給エリア・リペアトーチ）
func test_ac04_part_damage_and_repair(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var mech_packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var zone_packed := ResourceLoader.load(SUPPLY_ZONE_PATH) as PackedScene
	var support_preset := ResourceLoader.load(SUPPORT_PRESET_PATH) as MechPresetData
	check.call(
		mech_packed != null and zone_packed != null and support_preset != null,
		"AC-04: BipedRollerMech, SupplyRepairZone, and support_preset load"
	)
	if mech_packed == null or zone_packed == null or support_preset == null:
		return

	var arena := _create_test_arena(tree, "AC04Arena")
	var target := mech_packed.instantiate() as BipedRollerMech
	target.team_id = 0
	arena.add_child(target)
	target.global_position = Vector3(0.0, 0.1, 0.0)

	var support := mech_packed.instantiate() as BipedRollerMech
	support.team_id = 0
	arena.add_child(support)
	support.global_position = Vector3(2.5, 0.1, 0.0)
	support.apply_preset(support_preset)

	var zone := zone_packed.instantiate() as SupplyRepairZone
	zone.team_id = 0
	arena.add_child(zone)
	zone.global_position = Vector3(100.0, 0.0, 0.0)
	await tree.process_frame

	var pdc: PartDamageComponent = target.get_part_damage_component()
	var wc: WeaponController = target.weapon_controller
	check.call(pdc != null and wc != null, "AC-04: Target mech has PartDamageComponent and WeaponController")
	check.call(support.repair_torch != null, "AC-04: Support mech has RepairTorch equipped")
	if pdc == null or wc == null or support.repair_torch == null:
		await _cleanup_nodes(tree, [arena])
		return

	var base_spread: float = wc.get_current_spread_deg(false)
	var base_reload: float = wc.get_effective_reload_time()

	# Break legs -> speed & turn penalties active on real mech
	target.apply_part_damage(PartDamageComponent.PART_LEGS, 9999.0)
	check.call(pdc.is_part_broken(PartDamageComponent.PART_LEGS), "AC-04: Legs enter broken state at 0 HP")
	check.call(pdc.get_move_speed_multiplier() < 1.0, "AC-04: Broken legs reduce move_speed_multiplier")
	check.call(pdc.get_turn_speed_multiplier() < 1.0, "AC-04: Broken legs reduce turn_speed_multiplier")

	await _step_mech(tree, target, _make_input(Vector2(0.0, 1.0)), 60)
	var broken_leg_speed: float = target.get_speed_mps()
	var expected_cap: float = target.max_forward_speed * pdc.get_move_speed_multiplier() + 0.5
	check.call(
		broken_leg_speed <= expected_cap,
		"AC-04: Real mech forward speed is capped by broken legs penalty (%.2f <= %.2f m/s)" % [broken_leg_speed, expected_cap]
	)

	# Break arms -> spread & reload penalties active on real weapon
	target.apply_part_damage(PartDamageComponent.PART_ARMS, 9999.0)
	check.call(pdc.is_part_broken(PartDamageComponent.PART_ARMS), "AC-04: Arms enter broken state at 0 HP")
	check.call(
		wc.get_current_spread_deg(false) > base_spread,
		"AC-04: Broken arms increase weapon spread (%.2f > %.2f)" % [wc.get_current_spread_deg(false), base_spread]
	)
	check.call(
		wc.get_effective_reload_time() > base_reload,
		"AC-04: Broken arms extend reload time (%.2f > %.2f)" % [wc.get_effective_reload_time(), base_reload]
	)

	# 1) SupplyRepairZone repairs HP and restores multipliers
	check.call(zone.register_mech(target), "AC-04: Target registers in friendly SupplyRepairZone")
	zone.step_service(1.0)
	zone.unregister_mech(target)
	check.call(
		pdc.get_part_hp(PartDamageComponent.PART_LEGS) > 0.0 and not pdc.is_part_broken(PartDamageComponent.PART_LEGS),
		"AC-04: SupplyRepairZone repairs broken legs"
	)
	check.call(
		pdc.get_part_hp(PartDamageComponent.PART_ARMS) > 0.0 and not pdc.is_part_broken(PartDamageComponent.PART_ARMS),
		"AC-04: SupplyRepairZone repairs broken arms"
	)
	check.call(
		is_equal_approx(pdc.get_move_speed_multiplier(), 1.0) and is_equal_approx(pdc.get_turn_speed_multiplier(), 1.0),
		"AC-04: SupplyRepairZone restores legs mobility multipliers to 1.0"
	)
	check.call(
		is_equal_approx(wc.get_current_spread_deg(false), base_spread) and is_equal_approx(wc.get_effective_reload_time(), base_reload),
		"AC-04: SupplyRepairZone restores weapon spread and reload time to baseline"
	)

	# 2) Re-break legs & arms, then repair with RepairTorch
	target.global_position = Vector3(0.0, 0.1, 0.0)
	target.velocity = Vector3.ZERO
	target.apply_part_damage(PartDamageComponent.PART_LEGS, 9999.0)
	target.apply_part_damage(PartDamageComponent.PART_ARMS, 9999.0)
	check.call(
		pdc.is_part_broken(PartDamageComponent.PART_LEGS) and pdc.is_part_broken(PartDamageComponent.PART_ARMS),
		"AC-04: Legs and arms re-broken before RepairTorch check"
	)

	var healed: float = support.use_repair_torch(0.5, target)
	check.call(healed > 0.0, "AC-04: RepairTorch heals damaged ally (healed=%.2f)" % healed)
	check.call(
		not pdc.is_part_broken(PartDamageComponent.PART_LEGS) and not pdc.is_part_broken(PartDamageComponent.PART_ARMS),
		"AC-04: RepairTorch clears broken state on legs and arms"
	)
	check.call(
		is_equal_approx(pdc.get_move_speed_multiplier(), 1.0) and is_equal_approx(wc.get_current_spread_deg(false), base_spread),
		"AC-04: RepairTorch restores mobility and weapon multipliers to baseline"
	)

	await _cleanup_nodes(tree, [arena])


# AC-05: プラント制圧（前線リスポーン・弾薬補給）と敵コア破壊による勝利遷移
func test_ac05_plant_capture_and_core_destruction(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var before_ids := _collect_root_children_ids(tree)
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "AC-05: Main.tscn loads")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame

	var map_node := main.get_battlefield_map() as IndustrialRuinsMap
	var match_mgr := main.get_match_manager() as MatchManager
	var result_ui := main.get_match_result_ui() as MatchResultUI
	var player := main.get_active_mech() as MechBase
	check.call(
		map_node != null and match_mgr != null and result_ui != null and player != null,
		"AC-05: Main exposes IndustrialRuinsMap, MatchManager, MatchResultUI, and player mech"
	)
	if map_node == null or match_mgr == null or result_ui == null or player == null:
		await _cleanup_spawned_root_children(tree, before_ids)
		return

	var plants: Array[RelayPlant] = map_node.get_relay_plants()
	check.call(plants.size() >= 3, "AC-05: Map has 3 RelayPlants (got %d)" % plants.size())
	if plants.is_empty():
		await _cleanup_spawned_root_children(tree, before_ids)
		return

	var plant: RelayPlant = plants[0]
	plant.reset_plant(-1)
	if player.weapon_controller != null:
		player.weapon_controller.reserve_ammo = 0

	# Capture plant for friendly team (0)
	check.call(plant.register_mech(player), "AC-05: Player registers inside RelayPlant %s" % plant.plant_id)
	plant.step_plant(plant.capture_time + 1.0)
	check.call(plant.owner_team == 0, "AC-05: RelayPlant %s captured by friendly team (owner=%d)" % [plant.plant_id, plant.owner_team])

	# Verify forward respawn point is enabled
	var spawn_points: Array[Dictionary] = match_mgr.get_available_spawn_points(0)
	var has_forward_plant_spawn := false
	for sp in spawn_points:
		if str(sp.get("id", "")) == plant.plant_id and not bool(sp.get("is_base", true)):
			has_forward_plant_spawn = true
			break
	check.call(has_forward_plant_spawn, "AC-05: Captured RelayPlant %s enables forward respawn point" % plant.plant_id)

	# Verify RelayPlant itself does not auto-resupply, and linked ammo_loadout station resupplies friendly ammo
	plant.step_plant(2.0)
	var after_plant_reserve: int = player.weapon_controller.reserve_ammo if player.weapon_controller != null else 0
	check.call(after_plant_reserve == 0, "AC-05: RelayPlant itself does not auto-resupply ammo (reserve=%d)" % after_plant_reserve)
	plant.unregister_mech(player)

	var linked_ammo_station: PlantSupplyStation = null
	for st in map_node.get_plant_supply_stations():
		if st.get_linked_plant() == plant and st.get_station_type() == PlantSupplyStation.TYPE_AMMO_LOADOUT:
			linked_ammo_station = st
			break
	check.call(linked_ammo_station != null, "AC-05: Captured RelayPlant %s has linked ammo_loadout PlantSupplyStation" % plant.plant_id)
	if linked_ammo_station != null:
		linked_ammo_station.register_mech(player)
		linked_ammo_station.step_station(1.0)
		var refilled_reserve: int = player.weapon_controller.reserve_ammo if player.weapon_controller != null else 0
		check.call(refilled_reserve > 0, "AC-05: Linked PlantSupplyStation resupplies friendly ammo (reserve=%d)" % refilled_reserve)
		linked_ammo_station.unregister_mech(player)

	# Destroy enemy BaseCore -> MatchManager.match_ended & MatchResultUI VICTORY
	var end_info: Dictionary = {"fired": false, "winner": -1, "reason": ""}
	match_mgr.match_ended.connect(func(winner_team: int, reason: String, _summary: Dictionary) -> void:
		end_info["fired"] = true
		end_info["winner"] = winner_team
		end_info["reason"] = reason
	)

	var enemy_core: BaseCore = map_node.get_base_core(1)
	check.call(enemy_core != null, "AC-05: Enemy BaseCore exists on map")
	if enemy_core != null:
		enemy_core.apply_damage(enemy_core.max_hp * 2.5)
		await tree.process_frame
		check.call(bool(end_info["fired"]), "AC-05: Destroying enemy BaseCore emits MatchManager.match_ended")
		check.call(int(end_info["winner"]) == 0, "AC-05: Winner team is friendly (0)")
		check.call(
			str(end_info["reason"]) == MatchManager.REASON_CORE_DESTROYED,
			"AC-05: Win reason is CORE_DESTROYED (got '%s')" % str(end_info["reason"])
		)
		check.call(result_ui.is_result_visible(), "AC-05: MatchResultUI becomes visible on victory")
		check.call(
			result_ui.get_outcome_text() == "VICTORY",
			"AC-05: MatchResultUI displays VICTORY (got '%s')" % result_ui.get_outcome_text()
		)

	await _cleanup_spawned_root_children(tree, before_ids)


# AC-06: 起動・シーン整合性・機体姿勢・HUDラベル・5vs5編成
func test_ac06_boot_hud_and_scene_sanity(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var before_ids := _collect_root_children_ids(tree)
	var packed := ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	check.call(packed != null, "AC-06: Main.tscn loads")
	if packed == null:
		return

	var main := packed.instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.physics_frame
	await tree.physics_frame

	var map_node: Node3D = main.get_battlefield_map() as Node3D
	check.call(map_node is IndustrialRuinsMap, "AC-06: Main instantiates IndustrialRuinsMap")

	var player := main.get_active_mech() as CharacterBody3D
	check.call(player != null, "AC-06: Player mech is spawned")
	if player != null:
		var up_y: float = player.global_transform.basis.y.y
		check.call(up_y > 0.9, "AC-06: Player mech is upright (basis.y.y=%.3f > 0.9)" % up_y)

	var hud := main.get_combat_hud() as CombatHUD
	check.call(hud != null, "AC-06: CombatHUD is instantiated")
	if hud != null:
		var label_paths: Array[String] = [
			"StatusLabel",
			"SpeedPanel/SpeedVBox/SpeedLabel",
			"AmmoPanel/AmmoVBox/WeaponNameLabel",
			"AmmoPanel/AmmoVBox/AmmoCountLabel",
			"AmmoPanel/AmmoVBox/AmmoStateLabel",
		]
		for path in label_paths:
			var lbl := hud.get_node_or_null(path) as Label
			check.call(
				lbl != null and not lbl.text.strip_edges().is_empty(),
				"AC-06: HUD label '%s' is non-empty (got '%s')" % [path, lbl.text if lbl != null else "<missing>"]
			)

	var roster := main.get_squad_roster() as SquadRosterManager
	check.call(roster != null, "AC-06: SquadRosterManager is active")
	if roster != null:
		var counts: Dictionary = roster.get_roster_counts()
		check.call(
			int(counts.get("friendly_ai", 0)) == 4 and int(counts.get("friendly_alive", 0)) == 4,
			"AC-06: 4 friendly AI squadmates active (total=%d, alive=%d)" % [int(counts.get("friendly_ai", 0)), int(counts.get("friendly_alive", 0))]
		)
		check.call(
			int(counts.get("enemy_ai", 0)) == 5 and int(counts.get("enemy_alive", 0)) == 5,
			"AC-06: 5 enemy AI squadmates active (total=%d, alive=%d)" % [int(counts.get("enemy_ai", 0)), int(counts.get("enemy_alive", 0))]
		)
		var minimap_units: Array[Dictionary] = roster.get_minimap_units(player)
		check.call(
			minimap_units.size() == 10,
			"AC-06: All 10 units (5vs5) active on battlefield (got %d)" % minimap_units.size()
		)

	await _cleanup_spawned_root_children(tree, before_ids)
