extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const HEAVY_PRESET_PATH := "res://data/mechs/heavy_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const SMOKE_SCENE_PATH := "res://scenes/vfx/SmokeCloud.tscn"
const PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const CORE_SCENE_PATH := "res://scenes/battlefield/BaseCore.tscn"


func _create_test_arena() -> Node3D:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var arena := Node3D.new()
	arena.name = "Phase4AITestArena"

	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(240.0, 2.0, 240.0)
	col.shape = box
	col.position = Vector3(0.0, -1.0, 0.0)
	ground.add_child(col)
	arena.add_child(ground)

	if tree != null and tree.root != null:
		tree.root.add_child(arena)
	return arena


func _spawn_mech(arena: Node3D, scene_path: String, preset_path: String, team_id: int, pos: Vector3) -> MechBase:
	var packed := ResourceLoader.load(scene_path) as PackedScene
	if packed == null:
		return null
	var mech := packed.instantiate() as MechBase
	if mech == null:
		return null
	mech.team_id = team_id
	arena.add_child(mech)
	mech.global_position = pos
	var preset := ResourceLoader.load(preset_path) as MechPresetData
	if preset != null:
		mech.apply_preset(preset)
	return mech


func _sync_physics_frame() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.physics_frame


func _cleanup_arena(arena: Node3D) -> void:
	if arena != null and is_instance_valid(arena):
		if arena.get_parent() != null:
			arena.get_parent().remove_child(arena)
		arena.free()


func test_assault_moves_to_plant_and_fires_at_enemy(check: Callable) -> void:
	var arena: Node3D = _create_test_arena()
	var assault := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.2, 40.0))
	var enemy := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, -80.0))
	check.call(assault != null and enemy != null, "Assault and enemy BipedRollerMech instantiate")
	if assault == null or enemy == null:
		_cleanup_arena(arena)
		return

	var plant_packed := ResourceLoader.load(PLANT_SCENE_PATH) as PackedScene
	var plant := plant_packed.instantiate() as RelayPlant
	plant.plant_id = "B"
	plant.owner_team = -1
	arena.add_child(plant)
	plant.global_position = Vector3(0.0, 0.0, 0.0)

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(assault, "assault", "ALLY-2")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.plants = [plant]
	bb.friendly_mechs = [assault]
	bb.enemy_mechs = [enemy]

	await _sync_physics_frame()

	var start_dist: float = assault.global_position.distance_to(plant.global_position)
	for _i in range(25):
		ai.step_ai(0.05, bb)
	var end_dist: float = assault.global_position.distance_to(plant.global_position)

	check.call(ai.get_current_goal() == "CAPTURE_PLANT", "Assault AI selects CAPTURE_PLANT goal for neutral plant")
	check.call(ai.get_target_position().distance_to(plant.global_position) < 0.1, "Assault AI targets uncaptured plant position")
	check.call(end_dist < start_dist - 1.5, "Assault AI moves closer to uncaptured plant (%.2f -> %.2f)" % [start_dist, end_dist])

	# Move enemy into engagement range and verify firing
	enemy.global_position = assault.global_position + Vector3(0.0, 0.0, -25.0)
	var ammo_before: int = int(assault.get_weapon_status().get("ammo_in_mag", 0))
	var fired_any: bool = false
	for _i in range(10):
		var inp: MechInputState = ai.step_ai(0.05, bb)
		if inp.fire_pressed:
			fired_any = true
	var ammo_after: int = int(assault.get_weapon_status().get("ammo_in_mag", 0))

	check.call(fired_any, "Assault AI sets fire_pressed when enemy is in range")
	check.call(ammo_after < ammo_before, "Assault AI actually fires weapon via MechBase (ammo %d -> %d)" % [ammo_before, ammo_after])

	_cleanup_arena(arena)


func test_heavy_engages_and_activates_anchor_stance(check: Callable) -> void:
	var arena: Node3D = _create_test_arena()
	var heavy := _spawn_mech(arena, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, 0, Vector3(0.0, 0.2, 42.0))
	var enemy_heavy := _spawn_mech(arena, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, 1, Vector3(0.0, 0.2, 2.0))
	check.call(heavy != null and enemy_heavy != null, "Heavy and enemy QuadTankMech instantiate")
	if heavy == null or enemy_heavy == null:
		_cleanup_arena(arena)
		return

	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var enemy_core := core_packed.instantiate() as BaseCore
	enemy_core.team_id = 1
	arena.add_child(enemy_core)
	enemy_core.global_position = Vector3(0.0, 0.0, -90.0)

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(heavy, "heavy", "ALLY-4")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [heavy]
	bb.enemy_mechs = [enemy_heavy]
	bb.enemy_core = enemy_core

	await _sync_physics_frame()

	var last_input: MechInputState = null
	for _i in range(10):
		last_input = ai.step_ai(0.05, bb)

	check.call(ai.get_role_id() == "heavy", "Heavy AI reports role_id 'heavy'")
	check.call(last_input != null and last_input.anchor_pressed, "Heavy AI enables anchor_pressed when engaging high-threat target at firing range")
	check.call(ai.is_stance_active(), "Heavy AI is_stance_active() is true when anchored")
	check.call(heavy.is_anchored(), "QuadTankMech enters anchored stance via MechInputState")
	check.call(last_input != null and last_input.fire_pressed, "Heavy AI fires at enemy Heavy in lane")

	_cleanup_arena(arena)


func test_support_repairs_wounded_ally_and_obeys_repair_order(check: Callable) -> void:
	var arena: Node3D = _create_test_arena()
	var support := _spawn_mech(arena, BIPED_SCENE_PATH, SUPPORT_PRESET_PATH, 0, Vector3(0.0, 0.2, 12.0))
	var ally := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.2, 0.0))
	check.call(support != null and ally != null, "Support and friendly Assault mechs instantiate")
	if support == null or ally == null:
		_cleanup_arena(arena)
		return

	# Wound ally and break its legs
	ally.apply_part_damage("torso", 100.0)
	ally.apply_part_damage("legs", 250.0)
	var ally_pdc: PartDamageComponent = ally.get_part_damage_component()
	var hp_before: float = ally_pdc.get_part_hp("torso")
	check.call(ally_pdc.is_part_broken("legs"), "Ally legs are broken before support repair")

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(support, "support", "ALLY-5")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [support, ally]
	bb.enemy_mechs = []

	await _sync_physics_frame()

	# Step support AI so it approaches ally and activates repair torch
	for _i in range(45):
		ai.step_ai(0.05, bb)

	var hp_after: float = ally_pdc.get_part_hp("torso")
	check.call(ai.get_current_goal() == "REPAIR_ALLY", "Support AI autonomously chooses REPAIR_ALLY")
	check.call(hp_after > hp_before, "Support AI heals wounded ally with repair torch (%.1f -> %.1f)" % [hp_before, hp_after])
	check.call(not ally_pdc.is_part_broken("legs"), "Support AI repair clears broken legs status on ally")

	# Damage ally again and verify REPAIR radio order compliance
	ally.apply_part_damage("torso", 60.0)
	var hp_before_order: float = ally_pdc.get_part_hp("torso")
	ai.apply_radio_order({
		"command_id": "REPAIR",
		"issuer_position": ally.global_position,
		"target_position": ally.global_position,
		"issuer_node": ally,
		"expires_at": 30.0,
	})
	for _i in range(10):
		ai.step_ai(0.05, bb)

	var hp_after_order: float = ally_pdc.get_part_hp("torso")
	check.call(ai.get_current_goal() == "ORDER_REPAIR", "Support AI sets goal ORDER_REPAIR on REPAIR radio command")
	check.call(hp_after_order > hp_before_order, "Support AI heals issuer on REPAIR radio command (%.1f -> %.1f)" % [hp_before_order, hp_after_order])

	_cleanup_arena(arena)


func test_smoke_cloud_obscures_ai_targeting(check: Callable) -> void:
	var arena: Node3D = _create_test_arena()
	var assault := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.2, 15.0))
	var enemy := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, -15.0))
	check.call(assault != null and enemy != null, "Mechs instantiate for smoke visibility test")
	if assault == null or enemy == null:
		_cleanup_arena(arena)
		return

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(assault, "assault", "ALLY-2")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [assault]
	bb.enemy_mechs = [enemy]

	# Clear line of sight: AI should fire
	var clear_input: MechInputState = ai.step_ai(0.05, bb)
	check.call(clear_input.fire_pressed and clear_input.has_aim_point, "AI locks and fires when line of sight is clear")

	# Place SmokeCloud at midpoint between assault and enemy
	var smoke_packed := ResourceLoader.load(SMOKE_SCENE_PATH) as PackedScene
	var cloud := smoke_packed.instantiate() as SmokeCloud
	cloud.cloud_radius = 6.5
	arena.add_child(cloud)
	cloud.global_position = Vector3(0.0, 1.0, 0.0)
	bb.smoke_clouds = [cloud]

	check.call(ai.is_target_obscured(assault.global_position, enemy.global_position, bb), "SmokeCloud at midpoint obscures target visibility")

	var obscured_input: MechInputState = ai.step_ai(0.05, bb)
	check.call(not obscured_input.fire_pressed and not obscured_input.has_aim_point, "AI does not lock or fire through SmokeCloud")

	_cleanup_arena(arena)


func test_radio_orders_update_goal_and_target(check: Callable) -> void:
	var arena: Node3D = _create_test_arena()
	var assault := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.2, 50.0))
	check.call(assault != null, "Assault mech instantiates for radio order test")
	if assault == null:
		_cleanup_arena(arena)
		return

	var plant_packed := ResourceLoader.load(PLANT_SCENE_PATH) as PackedScene
	var friendly_plant := plant_packed.instantiate() as RelayPlant
	friendly_plant.plant_id = "A"
	friendly_plant.owner_team = 0
	arena.add_child(friendly_plant)
	friendly_plant.global_position = Vector3(-40.0, 0.0, 10.0)

	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var friendly_core := core_packed.instantiate() as BaseCore
	friendly_core.team_id = 0
	arena.add_child(friendly_core)
	friendly_core.global_position = Vector3(0.0, 0.0, 95.0)

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(assault, "assault", "ALLY-3")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.plants = [friendly_plant]
	bb.friendly_core = friendly_core
	bb.friendly_mechs = [assault]

	# 1. ATTACK order
	var attack_pos := Vector3(50.0, 0.0, -20.0)
	ai.apply_radio_order({
		"command_id": "ATTACK",
		"target_position": attack_pos,
		"issuer_position": Vector3(0.0, 0.0, 40.0),
		"expires_at": 20.0,
	})
	ai.step_ai(0.05, bb)
	check.call(ai.get_current_goal() == "ORDER_ATTACK", "ATTACK order sets goal to ORDER_ATTACK")
	check.call(ai.get_target_position().distance_to(attack_pos) < 0.1, "ATTACK order sets target_position")

	# 2. REGROUP order
	var rally_pos := Vector3(12.0, 0.0, 35.0)
	ai.apply_radio_order({
		"command_id": "REGROUP",
		"target_position": Vector3.ZERO,
		"issuer_position": rally_pos,
		"expires_at": 20.0,
	})
	ai.step_ai(0.05, bb)
	check.call(ai.get_current_goal() == "ORDER_REGROUP", "REGROUP order sets goal to ORDER_REGROUP")
	check.call(ai.get_target_position().distance_to(rally_pos) < 0.1, "REGROUP order sets target_position to issuer_position")

	# 3. DEFEND order (with friendly plant -> defends friendly plant)
	ai.apply_radio_order({
		"command_id": "DEFEND",
		"target_position": Vector3.ZERO,
		"issuer_position": Vector3(0.0, 0.0, 40.0),
		"expires_at": 20.0,
	})
	ai.step_ai(0.05, bb)
	check.call(ai.get_current_goal() == "ORDER_DEFEND", "DEFEND order sets goal to ORDER_DEFEND")
	check.call(ai.get_target_position().distance_to(friendly_plant.global_position) < 0.1, "DEFEND order prioritizes nearest friendly plant")

	# 4. DEFEND order (no friendly plants -> defends friendly BaseCore)
	bb.plants = []
	ai.apply_radio_order({
		"command_id": "DEFEND",
		"target_position": Vector3.ZERO,
		"issuer_position": Vector3(0.0, 0.0, 40.0),
		"expires_at": 20.0,
	})
	ai.step_ai(0.05, bb)
	check.call(ai.get_target_position().distance_to(friendly_core.global_position) < 0.1, "DEFEND order falls back to friendly BaseCore when no friendly plants exist")

	_cleanup_arena(arena)


func test_freed_issuer_and_blackboard_nodes_do_not_error(check: Callable) -> void:
	var arena: Node3D = _create_test_arena()
	var support := _spawn_mech(arena, BIPED_SCENE_PATH, SUPPORT_PRESET_PATH, 0, Vector3(0.0, 0.2, 10.0))
	var survivor := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(2.0, 0.2, 0.0))
	var doomed_issuer := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.2, 0.0))
	check.call(support != null and survivor != null and doomed_issuer != null, "Mechs instantiate for freed-instance regression test")
	if support == null or survivor == null or doomed_issuer == null:
		_cleanup_arena(arena)
		return

	var freed_enemy := Node3D.new()
	var freed_cloud := Node3D.new()
	var freed_plant := Node3D.new()
	var freed_core := Node3D.new()

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(support, "support", "ALLY-5")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [support, doomed_issuer, survivor]
	bb.enemy_mechs = [freed_enemy]
	bb.smoke_clouds = [freed_cloud]
	bb.plants = [freed_plant]
	bb.friendly_core = freed_core
	bb.enemy_core = freed_core

	ai.apply_radio_order({
		"command_id": "REPAIR",
		"issuer_position": doomed_issuer.global_position,
		"target_position": doomed_issuer.global_position,
		"issuer_node": doomed_issuer,
		"expires_at": 30.0,
	})

	# Free the issuer and auxiliary nodes while still referenced by order & blackboard
	if doomed_issuer.get_parent() != null:
		doomed_issuer.get_parent().remove_child(doomed_issuer)
	doomed_issuer.free()
	freed_enemy.free()
	freed_cloud.free()
	freed_plant.free()
	freed_core.free()

	var inp: MechInputState = ai.step_ai(0.05, bb)
	check.call(inp != null, "Support AI step_ai succeeds when issuer_node and blackboard nodes are freed")
	check.call(ai.get_current_goal() == "ORDER_REPAIR", "Support AI keeps ORDER_REPAIR goal after issuer_node is freed")
	check.call(ai.get_target_position().distance_to(survivor.global_position) < 0.1, "Support AI falls back to nearest alive ally when issuer_node is freed")

	# Also verify AIBlackboard static helpers tolerate freed plant objects
	check.call(AIBlackboard.get_plant_owner_team(freed_plant) == -1, "AIBlackboard.get_plant_owner_team returns -1 for freed instance")
	check.call(not AIBlackboard.is_plant_contested(freed_plant), "AIBlackboard.is_plant_contested returns false for freed instance")
	check.call(AIBlackboard.get_plant_position(freed_plant) == Vector3.ZERO, "AIBlackboard.get_plant_position returns ZERO for freed instance")

	_cleanup_arena(arena)
