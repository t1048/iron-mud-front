extends RefCounted


func test_relay_plant_rear_spawn_toward_base(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "RelayPlantRearSpawnTest"
	tree.root.add_child(container)

	var plant := RelayPlant.new()
	plant.plant_id = "B"
	plant.spawn_back_distance = 20.0
	container.add_child(plant)
	plant.global_position = Vector3(10.0, 0.0, 0.0)
	plant.set_team_base_position(0, Vector3(10.0, 0.0, 120.0))
	plant.set_team_base_position(1, Vector3(10.0, 0.0, -120.0))

	var tf0: Transform3D = plant.get_spawn_transform(0)
	var tf1: Transform3D = plant.get_spawn_transform(1)
	check.call(absf(tf0.origin.z - 20.0) < 0.5, "Team 0 spawns ~20m toward friendly base (+Z), got z=%.2f" % tf0.origin.z)
	check.call(absf(tf1.origin.z - (-20.0)) < 0.5, "Team 1 spawns ~20m toward enemy base (-Z), got z=%.2f" % tf1.origin.z)

	var fwd0: Vector3 = -tf0.basis.z
	var fwd1: Vector3 = -tf1.basis.z
	check.call(fwd0.z < -0.9, "Team 0 faces forward toward front (-Z), got %s" % str(fwd0))
	check.call(fwd1.z > 0.9, "Team 1 faces forward toward front (+Z), got %s" % str(fwd1))

	container.queue_free()
	await tree.process_frame


func test_match_manager_plant_spawn_safety_and_ui_fallback(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "SpawnSafetyUITest"
	tree.root.add_child(container)

	var plant_a := RelayPlant.new()
	plant_a.plant_id = "A"
	plant_a.owner_team = 0
	container.add_child(plant_a)
	plant_a.global_position = Vector3(0.0, 0.0, 40.0)

	var plant_b := RelayPlant.new()
	plant_b.plant_id = "B"
	plant_b.owner_team = 0
	container.add_child(plant_b)
	plant_b.global_position = Vector3(0.0, 0.0, 0.0)

	var f_core := BaseCore.new()
	f_core.team_id = 0
	container.add_child(f_core)
	var e_core := BaseCore.new()
	e_core.team_id = 1
	container.add_child(e_core)

	var mm := MatchManager.new()
	container.add_child(mm)
	mm.setup_match(
		[plant_a, plant_b],
		f_core,
		e_core,
		Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 100.0)),
		Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, -100.0))
	)
	plant_a.owner_team = 0
	plant_b.owner_team = 0

	check.call(mm.is_plant_spawn_safe(plant_a, 0), "Plant A is safe with no enemies nearby")
	check.call(mm.is_plant_spawn_safe(plant_b, 0), "Plant B is safe with no enemies nearby")

	# Place enemy mech near Plant B
	var enemy_packed := ResourceLoader.load("res://scenes/mechs/BipedRollerMech.tscn") as PackedScene
	check.call(enemy_packed != null, "BipedRollerMech.tscn loads for safety test")
	if enemy_packed != null:
		var enemy := enemy_packed.instantiate() as MechBase
		enemy.team_id = 1
		container.add_child(enemy)
		enemy.global_position = Vector3(0.0, 0.0, 10.0)

		check.call(not mm.is_plant_spawn_safe(plant_b, 0), "Plant B becomes unsafe when enemy is within 26m")
		check.call(mm.is_plant_spawn_safe(plant_a, 0), "Plant A remains safe while enemy is only near Plant B")

		var ui_packed := ResourceLoader.load("res://scenes/ui/LoadoutSelectUI.tscn") as PackedScene
		if ui_packed != null:
			var ui := ui_packed.instantiate() as LoadoutSelectUI
			container.add_child(ui)
			# First give safe points and select B
			plant_b.is_contested = false
			enemy.global_position = Vector3(0.0, 0.0, -90.0)
			ui.set_spawn_points(mm.get_available_spawn_points(0))
			ui.select_spawn_point("B")
			check.call(ui.get_selected_spawn_id() == "B", "UI selects safe Plant B")

			# Now move enemy near Plant B -> UI should disable B and switch to safe Plant A
			enemy.global_position = Vector3(0.0, 0.0, 5.0)
			ui.set_spawn_points(mm.get_available_spawn_points(0))
			check.call(ui.get_selected_spawn_id() == "A", "UI auto-switches away from unsafe Plant B to safe Plant A (got %s)" % ui.get_selected_spawn_id())
			ui.select_spawn_point("B")
			check.call(ui.get_selected_spawn_id() == "A", "UI ignores manual selection of unsafe Plant B")

		# Contested plant is also unsafe
		plant_a.is_contested = true
		check.call(not mm.is_plant_spawn_safe(plant_a, 0), "Contested Plant A is marked unsafe")

	container.queue_free()
	await tree.process_frame


func test_mech_spawn_protection_blocks_damage_and_pile_bunker(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "SpawnProtectionTest"
	tree.root.add_child(container)

	var mech_packed := ResourceLoader.load("res://scenes/mechs/BipedRollerMech.tscn") as PackedScene
	check.call(mech_packed != null, "BipedRollerMech.tscn loads for spawn protection test")
	if mech_packed == null:
		container.queue_free()
		await tree.process_frame
		return

	var victim := mech_packed.instantiate() as MechBase
	victim.team_id = 0
	container.add_child(victim)

	var attacker := mech_packed.instantiate() as MechBase
	attacker.team_id = 1
	container.add_child(attacker)

	victim.set_spawn_protection(2.5)
	check.call(victim.is_spawn_protected(), "set_spawn_protection(2.5) enables spawn protection")

	var pdc: PartDamageComponent = victim.get_part_damage_component()
	var initial_hp: float = pdc.get_part_hp("torso")
	var dmg1: float = victim.apply_part_damage("torso", 100.0)
	var dmg2: float = pdc.apply_damage("torso", 100.0)
	check.call(is_equal_approx(dmg1, 0.0) and is_equal_approx(dmg2, 0.0), "Spawn protection blocks part damage")
	check.call(is_equal_approx(pdc.get_part_hp("torso"), initial_hp), "Torso HP unchanged while spawn protected")

	victim.set_grabbed_by_pile_bunker(attacker)
	check.call(not victim.is_grabbed_by_pile_bunker(), "Spawn protection blocks pile bunker grab")

	var pb: PileBunkerComponent = attacker.get_pile_bunker_component()
	check.call(not pb._is_valid_enemy_mech(victim, 1), "PileBunkerComponent rejects spawn-protected target")

	victim.shatter_destroy(attacker)
	check.call(not victim.is_shattered() and not pdc.is_destroyed(), "Spawn protection blocks shatter_destroy")

	# Firing clears spawn protection immediately
	victim.notify_weapon_fired()
	check.call(not victim.is_spawn_protected(), "Firing weapon clears spawn protection immediately")
	var dmg3: float = victim.apply_part_damage("torso", 25.0)
	check.call(is_equal_approx(dmg3, 25.0), "Damage applies normally after spawn protection is cleared")

	container.queue_free()
	await tree.process_frame
