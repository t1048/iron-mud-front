extends RefCounted


class MockAIController extends Node:
	var bound_mech: Node = null
	var role_id: String = ""
	var callsign: String = ""
	var team_id: int = -1
	var aim_inaccuracy_deg: float = 0.0

	func bind_mech(mech: Node, p_role_id: String, p_callsign: String = "") -> void:
		bound_mech = mech
		role_id = p_role_id
		callsign = p_callsign


class MockPlayerMech extends Node3D:
	var team_id: int = 0
	var role_id: String = "assault"
	var destroyed: bool = false

	func is_destroyed() -> bool:
		return destroyed


func _build_match_fixture(container: Node3D) -> Dictionary:
	var plant_a := RelayPlant.new()
	plant_a.plant_id = "A"
	plant_a.owner_team = -1
	container.add_child(plant_a)
	plant_a.global_position = Vector3(-40.0, 0.0, 0.0)

	var plant_b := RelayPlant.new()
	plant_b.plant_id = "B"
	plant_b.owner_team = -1
	container.add_child(plant_b)
	plant_b.global_position = Vector3(0.0, 0.0, 0.0)

	var f_core := BaseCore.new()
	f_core.team_id = 0
	f_core.max_hp = 2000.0
	container.add_child(f_core)

	var e_core := BaseCore.new()
	e_core.team_id = 1
	e_core.max_hp = 2000.0
	container.add_child(e_core)

	var mm := MatchManager.new()
	mm.match_duration = 480.0
	mm.initial_gauge = 1000.0
	mm.kill_gauge_penalty = 100.0
	container.add_child(mm)

	var f_base := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 90.0))
	var e_base := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, -90.0))
	mm.setup_match([plant_a, plant_b], f_core, e_core, f_base, e_base)

	var mech_parent := Node3D.new()
	mech_parent.name = "MechParent"
	container.add_child(mech_parent)

	return {
		"plant_a": plant_a,
		"plant_b": plant_b,
		"friendly_core": f_core,
		"enemy_core": e_core,
		"match_manager": mm,
		"mech_parent": mech_parent,
		"friendly_base": f_base,
		"enemy_base": e_base,
	}


func test_squad_5v5_initial_spawn_roster_roles_and_scatter(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "Squad5v5SpawnTest"
	tree.root.add_child(container)

	var fx: Dictionary = _build_match_fixture(container)
	var mm: MatchManager = fx["match_manager"] as MatchManager
	var mech_parent: Node3D = fx["mech_parent"] as Node3D

	var roster := SquadRosterManager.new()
	roster.ai_respawn_delay = 7.0
	roster.player_respawn_delay = 6.0
	roster.ai_aim_inaccuracy_deg = 4.0
	roster.ai_damage_scale = 0.85
	roster.spawn_scatter_radius = 4.5
	roster.set_ai_controller_factory(func(_m: Node, _t: int, _r: String, _c: String) -> Node:
		return MockAIController.new()
	)
	container.add_child(roster)

	var spawned_events: Array = []
	roster.ai_mech_spawned.connect(func(mech: Node, team_id: int, role_id: String, callsign: String) -> void:
		spawned_events.append({
			"mech": mech,
			"team_id": team_id,
			"role_id": role_id,
			"callsign": callsign,
		})
	)

	roster.setup_squads(mech_parent, mm)

	var counts: Dictionary = roster.get_roster_counts()
	check.call(int(counts.get("friendly_ai", -1)) == 4, "Roster spawns 4 friendly AI slots")
	check.call(int(counts.get("enemy_ai", -1)) == 5, "Roster spawns 5 enemy AI slots")
	check.call(int(counts.get("friendly_alive", -1)) == 4, "All 4 friendly AI are alive initially")
	check.call(int(counts.get("enemy_alive", -1)) == 5, "All 5 enemy AI are alive initially")
	check.call(spawned_events.size() == 9, "ai_mech_spawned emitted 9 times (got %d)" % spawned_events.size())

	var friendly_mechs: Array[Node] = roster.get_team_mechs(0, true)
	var enemy_mechs: Array[Node] = roster.get_team_mechs(1, true)
	check.call(friendly_mechs.size() == 4, "get_team_mechs(0) returns 4 friendly mechs")
	check.call(enemy_mechs.size() == 5, "get_team_mechs(1) returns 5 enemy mechs")

	# Verify roles, teams, and chassis types
	var friendly_roles: Array[String] = []
	for m in friendly_mechs:
		check.call(int(m.get("team_id")) == 0, "Friendly mech has team_id == 0 (%s)" % m.name)
		var r: String = str(m.get("role_id"))
		friendly_roles.append(r)
		if r == "heavy":
			check.call(m is QuadTankMech, "Heavy AI uses QuadTankMech (%s)" % m.name)
		elif r == "striker":
			check.call(m is MuscleBipedMech, "Striker AI uses MuscleBipedMech (%s)" % m.name)
		else:
			check.call(m is BipedRollerMech, "Assault/Support AI uses BipedRollerMech (%s)" % m.name)
	check.call(friendly_roles == ["assault", "striker", "heavy", "support"], "Friendly AI roles match 5vs5 spec")

	var enemy_roles: Array[String] = []
	for m in enemy_mechs:
		check.call(int(m.get("team_id")) == 1, "Enemy mech has team_id == 1 (%s)" % m.name)
		var er: String = str(m.get("role_id"))
		enemy_roles.append(er)
		if er == "vanguard":
			check.call(m is HeavyBipedMech, "Vanguard AI uses HeavyBipedMech (%s)" % m.name)
		elif er == "striker":
			check.call(m is MuscleBipedMech, "Enemy Striker AI uses MuscleBipedMech (%s)" % m.name)
	check.call(enemy_roles == ["assault", "vanguard", "striker", "heavy", "support"], "Enemy AI roles match 5vs5 spec")

	# Verify 5vs5 X-slot distribution (max 1 smoke per team)
	var friendly_x: Array[String] = []
	var friendly_smoke_count: int = 0
	for m in friendly_mechs:
		var x_id: String = str(m.call("get_x_gadget")) if m.has_method("get_x_gadget") else ""
		friendly_x.append(x_id)
		if x_id == GadgetLoadoutComponent.GADGET_SMOKE:
			friendly_smoke_count += 1
	check.call(friendly_x == SquadRosterManager.FRIENDLY_X_GADGETS, "Friendly AI X-gadgets match SquadRosterManager.FRIENDLY_X_GADGETS")
	check.call(friendly_smoke_count <= 1, "Friendly AI team has at most 1 smoke carrier (got %d)" % friendly_smoke_count)

	var enemy_x: Array[String] = []
	var enemy_smoke_count: int = 0
	for m in enemy_mechs:
		var x_id: String = str(m.call("get_x_gadget")) if m.has_method("get_x_gadget") else ""
		enemy_x.append(x_id)
		if x_id == GadgetLoadoutComponent.GADGET_SMOKE:
			enemy_smoke_count += 1
	check.call(enemy_x == SquadRosterManager.ENEMY_X_GADGETS, "Enemy AI X-gadgets match SquadRosterManager.ENEMY_X_GADGETS")
	check.call(enemy_smoke_count <= 1, "Enemy AI team has at most 1 smoke carrier (got %d)" % enemy_smoke_count)

	# Verify callsigns and AI controllers
	var all_ctrls: Array[Node] = roster.get_all_ai_controllers()
	var friendly_ctrls: Array[Node] = roster.get_all_ai_controllers(0)
	var enemy_ctrls: Array[Node] = roster.get_all_ai_controllers(1)
	check.call(all_ctrls.size() == 9, "get_all_ai_controllers() returns 9 controllers")
	check.call(friendly_ctrls.size() == 4, "get_all_ai_controllers(0) returns 4 friendly controllers")
	check.call(enemy_ctrls.size() == 5, "get_all_ai_controllers(1) returns 5 enemy controllers")

	var first_ctrl: MockAIController = friendly_ctrls[0] as MockAIController
	check.call(first_ctrl != null and first_ctrl.callsign == "ALLY-2", "First friendly AI callsign is ALLY-2")
	check.call(first_ctrl != null and is_equal_approx(first_ctrl.aim_inaccuracy_deg, 4.0), "AI controller receives ai_aim_inaccuracy_deg")

	# Verify scatter prevents stacking at exact same position
	var min_enemy_sep: float = INF
	for i in range(enemy_mechs.size()):
		for j in range(i + 1, enemy_mechs.size()):
			var d: float = (enemy_mechs[i] as Node3D).global_position.distance_to((enemy_mechs[j] as Node3D).global_position)
			min_enemy_sep = minf(min_enemy_sep, d)
	check.call(min_enemy_sep > 1.0, "Enemy mechs spawn scattered without stacking (min sep=%.2fm)" % min_enemy_sep)

	# Verify ai_damage_scale applied to weapon_controller (check striker slot 1 which uses preset default weapon)
	var striker_preset: MechPresetData = ResourceLoader.load("res://data/mechs/striker_preset.tres") as MechPresetData
	var default_weapon: WeaponData = ResourceLoader.load(striker_preset.default_weapon_path) as WeaponData
	var striker_mech: MechBase = friendly_mechs[1] as MechBase
	if striker_mech != null and striker_mech.weapon_controller != null and default_weapon != null:
		check.call(
			is_equal_approx(striker_mech.weapon_controller.damage, default_weapon.damage * 0.85),
			"AI weapon damage is scaled by ai_damage_scale (expected %.2f, got %.2f)" % [
				default_weapon.damage * 0.85,
				striker_mech.weapon_controller.damage,
			]
		)

	container.queue_free()
	await tree.process_frame


func test_squad_death_match_notification_and_forward_plant_respawn(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "Squad5v5RespawnTest"
	tree.root.add_child(container)

	var fx: Dictionary = _build_match_fixture(container)
	var mm: MatchManager = fx["match_manager"] as MatchManager
	var plant_a: RelayPlant = fx["plant_a"] as RelayPlant
	var mech_parent: Node3D = fx["mech_parent"] as Node3D

	var roster := SquadRosterManager.new()
	roster.ai_respawn_delay = 7.0
	roster.spawn_scatter_radius = 3.0
	roster.set_ai_controller_factory(func(_m: Node, _t: int, _r: String, _c: String) -> Node:
		return MockAIController.new()
	)
	container.add_child(roster)

	var destroyed_events: Array = []
	var respawn_events: Array = []
	roster.ai_mech_destroyed.connect(func(team_id: int, role_id: String, callsign: String) -> void:
		destroyed_events.append([team_id, role_id, callsign])
	)

	roster.setup_squads(mech_parent, mm)

	roster.ai_mech_spawned.connect(func(mech: Node, team_id: int, role_id: String, callsign: String) -> void:
		respawn_events.append([mech, team_id, role_id, callsign])
	)

	var enemy_mechs: Array[Node] = roster.get_team_mechs(1, true)
	var victim: MechBase = enemy_mechs[0] as MechBase
	check.call(victim != null, "First enemy mech exists for kill test")
	if victim == null:
		container.queue_free()
		await tree.process_frame
		return

	# Kill ENEMY-1 via PartDamageComponent
	victim.apply_part_damage("torso", 9999.0)

	check.call(destroyed_events.size() == 1, "ai_mech_destroyed emitted once on kill")
	check.call(destroyed_events[0][0] == 1 and destroyed_events[0][2] == "ENEMY-1", "ai_mech_destroyed reports team 1 and ENEMY-1")
	check.call(is_equal_approx(mm.enemy_gauge, 900.0), "MatchManager enemy_gauge dropped by kill_gauge_penalty to 900.0 (got %.1f)" % mm.enemy_gauge)

	var counts_after_kill: Dictionary = roster.get_roster_counts()
	check.call(int(counts_after_kill["enemy_alive"]) == 4, "enemy_alive drops to 4 after kill")
	check.call(roster.get_team_mechs(1, true).size() == 4, "get_team_mechs(1, true) returns 4 alive enemies")

	# Capture Plant A for enemy team so respawn selects forward plant
	plant_a.owner_team = 1

	# Advance 6.0s (< 7.0s delay) -> should not respawn yet
	roster.step_respawns(6.0)
	check.call(respawn_events.is_empty(), "No respawn before ai_respawn_delay elapses")
	check.call(int(roster.get_roster_counts()["enemy_alive"]) == 4, "enemy_alive still 4 before delay completes")

	# Advance remaining 1.5s -> should respawn near Plant A
	roster.step_respawns(1.5)
	check.call(respawn_events.size() == 1, "Respawn triggers after ai_respawn_delay elapses")
	check.call(int(roster.get_roster_counts()["enemy_alive"]) == 5, "enemy_alive restored to 5 after respawn")

	var respawned_mech: Node3D = respawn_events[0][0] as Node3D
	check.call(respawned_mech != null and respawned_mech != victim, "Respawn creates a fresh mech instance")
	var dist_to_plant_a: float = respawned_mech.global_position.distance_to(plant_a.get_spawn_transform(1).origin)
	check.call(dist_to_plant_a <= 5.0, "Respawned enemy spawns at forward owned Plant A (dist=%.2fm)" % dist_to_plant_a)

	container.queue_free()
	await tree.process_frame


func test_squad_minimap_units_and_reset(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "Squad5v5MinimapResetTest"
	tree.root.add_child(container)

	var fx: Dictionary = _build_match_fixture(container)
	var mm: MatchManager = fx["match_manager"] as MatchManager
	var mech_parent: Node3D = fx["mech_parent"] as Node3D

	var roster := SquadRosterManager.new()
	roster.set_ai_controller_factory(func(_m: Node, _t: int, _r: String, _c: String) -> Node:
		return MockAIController.new()
	)
	container.add_child(roster)
	roster.setup_squads(mech_parent, mm)

	var ai_only_units: Array[Dictionary] = roster.get_minimap_units()
	check.call(ai_only_units.size() == 9, "get_minimap_units() without player returns 9 AI units")

	var player := MockPlayerMech.new()
	player.team_id = 0
	player.role_id = "assault"
	container.add_child(player)
	player.global_position = Vector3(5.0, 0.5, 85.0)

	var all_units: Array[Dictionary] = roster.get_minimap_units(player)
	check.call(all_units.size() == 10, "get_minimap_units(player) returns all 10 active 5vs5 units")

	var player_found: bool = false
	for u in all_units:
		check.call(
			u.has("position") and u.has("team_id") and u.has("role_id") and u.has("is_player") and u.has("alive") and u.has("callsign"),
			"Minimap unit dict includes required keys"
		)
		if bool(u["is_player"]):
			player_found = true
			check.call(str(u["callsign"]) == "ALLY-1", "Player minimap unit has callsign ALLY-1")
	check.call(player_found, "Player unit is present in get_minimap_units(player)")

	# Kill one friendly AI -> active minimap units drop from 10 to 9
	var friendly_mechs: Array[Node] = roster.get_team_mechs(0, true)
	var first_ally: MechBase = friendly_mechs[0] as MechBase
	first_ally.apply_part_damage("torso", 9999.0)
	check.call(roster.get_minimap_units(player).size() == 9, "Dead AI mech is excluded from active minimap units")

	# Reset squads -> restores all 9 AI mechs alive with fresh instances
	roster.reset_squads()
	await tree.process_frame
	var counts_after_reset: Dictionary = roster.get_roster_counts()
	check.call(
		int(counts_after_reset["friendly_ai"]) == 4
		and int(counts_after_reset["enemy_ai"]) == 5
		and int(counts_after_reset["friendly_alive"]) == 4
		and int(counts_after_reset["enemy_alive"]) == 5,
		"reset_squads restores full 4v5 AI roster with all alive"
	)
	check.call(roster.get_minimap_units(player).size() == 10, "After reset_squads, get_minimap_units(player) returns all 10 units")

	container.queue_free()
	await tree.process_frame
