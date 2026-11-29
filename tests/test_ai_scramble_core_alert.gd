extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const HEAVY_PRESET_PATH := "res://data/mechs/heavy_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const CORE_SCENE_PATH := "res://scenes/battlefield/BaseCore.tscn"
const PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const BATTLE_HUD_SCENE_PATH := "res://scenes/ui/BattleStatusHUD.tscn"


class MockTurret extends Node3D:
	var team_id: int = 1
	var operational: bool = true

	func _ready() -> void:
		add_to_group("defense_turret")
		add_to_group("lockable_target")

	func is_operational() -> bool:
		return operational


func _create_arena() -> Node3D:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var arena := Node3D.new()
	arena.name = "AIScrambleCoreAlertTestArena"

	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(260.0, 2.0, 280.0)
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


func _cleanup(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


func _sync_physics_frame() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.physics_frame


func test_base_core_lockable_and_intrusion_alert(check: Callable) -> void:
	var arena: Node3D = _create_arena()
	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var core := core_packed.instantiate() as BaseCore
	core.team_id = 0
	core.intrusion_radius = 24.0
	arena.add_child(core)
	core.global_position = Vector3(0.0, 0.0, 100.0)

	var enemy := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, 84.0))
	check.call(core.is_in_group("lockable_target"), "BaseCore is registered in lockable_target group")
	check.call(not core.is_under_attack(), "BaseCore starts without under_attack alert")

	var events: Array[Dictionary] = []
	core.core_under_attack.connect(func(t_id: int, att: Node, pos: Vector3) -> void:
		events.append({"team_id": t_id, "attacker": att, "pos": pos})
	)

	# 1. Base intrusion triggers core_under_attack
	core.step_base_defense_sensor(0.05, [enemy])
	check.call(core.is_under_attack(), "BaseCore sets is_under_attack() when enemy AT intrudes base radius")
	check.call(events.size() == 1, "BaseCore emits core_under_attack on enemy intrusion")
	if not events.is_empty():
		check.call(int(events[0]["team_id"]) == 0, "Intrusion alert reports defending team_id 0")
		check.call(events[0]["attacker"] == enemy, "Intrusion alert identifies intruding enemy AT")
	check.call(bool(core.get_state_dict().get("under_attack", false)), "BaseCore.get_state_dict() exposes under_attack=true")

	# 2. Direct core damage triggers core_under_attack with attacker
	core.reset_core()
	enemy.global_position = Vector3(0.0, 0.2, 40.0) # Outside intrusion radius
	events.clear()
	core.apply_damage(75.0, enemy)
	check.call(core.is_under_attack(), "BaseCore sets is_under_attack() when damaged")
	check.call(events.size() == 1, "BaseCore emits core_under_attack on damage")
	if not events.is_empty():
		check.call(events[0]["attacker"] == enemy, "Damage alert records attacker node")

	_cleanup(arena)


func test_scramble_defense_pulls_nearest_defenders_to_core_attacker(check: Callable) -> void:
	var arena: Node3D = _create_arena()
	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var friendly_core := core_packed.instantiate() as BaseCore
	friendly_core.team_id = 0
	friendly_core.intrusion_radius = 26.0
	arena.add_child(friendly_core)
	friendly_core.global_position = Vector3(0.0, 0.0, 100.0)

	var enemy_core := core_packed.instantiate() as BaseCore
	enemy_core.team_id = 1
	arena.add_child(enemy_core)
	enemy_core.global_position = Vector3(0.0, 0.0, -100.0)

	var plant_packed := ResourceLoader.load(PLANT_SCENE_PATH) as PackedScene
	var plant_b := plant_packed.instantiate() as RelayPlant
	plant_b.plant_id = "B"
	plant_b.owner_team = -1
	arena.add_child(plant_b)
	plant_b.global_position = Vector3(0.0, 0.0, 0.0)

	# 4 defending friendly AIs at staggered distances from friendly core (Z=100)
	var def1 := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(-12.0, 0.2, 55.0))
	var def2 := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(14.0, 0.2, 40.0))
	var def3 := _spawn_mech(arena, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, 0, Vector3(-6.0, 0.2, 20.0))
	var def4 := _spawn_mech(arena, BIPED_SCENE_PATH, SUPPORT_PRESET_PATH, 0, Vector3(8.0, 0.2, -50.0))
	# Enemy attacker hitting friendly core
	var attacker := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, 86.0))

	var ctrls: Array[MechAIController] = []
	var mechs: Array[MechBase] = [def1, def2, def3, def4]
	var roles: Array[String] = ["assault", "assault", "heavy", "support"]
	for i in range(mechs.size()):
		var ai := MechAIController.new()
		ai.name = "MechAIController"
		ai.auto_step_in_physics = false
		ai.decision_interval = 0.05
		mechs[i].add_child(ai)
		ai.bind_mech(mechs[i], roles[i], "ALLY-%d" % (i + 2))
		ctrls.append(ai)

	await _sync_physics_frame()

	# Trigger core attack
	friendly_core.apply_damage(100.0, attacker)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_core = friendly_core
	bb.enemy_core = enemy_core
	bb.plants = [plant_b]
	bb.friendly_mechs = [def1, def2, def3, def4]
	bb.enemy_mechs = [attacker]

	var start_dist_1: float = def1.global_position.distance_to(attacker.global_position)
	var start_dist_2: float = def2.global_position.distance_to(attacker.global_position)

	for _step in range(20):
		for ai in ctrls:
			ai.step_ai(0.05, bb)

	var scramble_count: int = 0
	for ai in ctrls:
		if ai.get_current_goal() == "SCRAMBLE_DEFENSE":
			scramble_count += 1

	var end_dist_1: float = def1.global_position.distance_to(attacker.global_position)
	var end_dist_2: float = def2.global_position.distance_to(attacker.global_position)

	check.call(scramble_count >= 2 and scramble_count <= 3, "2 to 3 nearest defenders transition to SCRAMBLE_DEFENSE (got %d)" % scramble_count)
	check.call(ctrls[0].get_current_goal() == "SCRAMBLE_DEFENSE", "Nearest AI (def1) enters SCRAMBLE_DEFENSE")
	check.call(ctrls[1].get_current_goal() == "SCRAMBLE_DEFENSE", "Second nearest AI (def2) enters SCRAMBLE_DEFENSE")
	check.call(ctrls[3].get_current_goal() != "SCRAMBLE_DEFENSE", "Furthest 4th AI stays on normal tactical role instead of over-pulling")
	check.call(end_dist_1 < start_dist_1 - 1.0, "Scramble defender def1 rushes back toward core attacker (%.2f -> %.2f)" % [start_dist_1, end_dist_1])
	check.call(end_dist_2 < start_dist_2 - 1.0, "Scramble defender def2 rushes back toward core attacker (%.2f -> %.2f)" % [start_dist_2, end_dist_2])

	_cleanup(arena)


func test_core_alert_hud_minimap_radio_and_siren(check: Callable) -> void:
	var arena: Node3D = _create_arena()

	var audio_mgr := AudioManager.new()
	audio_mgr.name = "AudioManager"
	audio_mgr.add_to_group("audio_manager")
	arena.add_child(audio_mgr)

	var radio := RadioCommandSystem.new()
	radio.name = "RadioCommandSystem"
	arena.add_child(radio)

	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var friendly_core := core_packed.instantiate() as BaseCore
	friendly_core.team_id = 0
	arena.add_child(friendly_core)
	friendly_core.global_position = Vector3(0.0, 0.0, 100.0)

	var enemy_core := core_packed.instantiate() as BaseCore
	enemy_core.team_id = 1
	arena.add_child(enemy_core)
	enemy_core.global_position = Vector3(0.0, 0.0, -100.0)

	var attacker := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, 85.0))

	var mm := MatchManager.new()
	mm.name = "MatchManager"
	arena.add_child(mm)
	mm.set_radio_system(radio)
	mm.setup_match([], friendly_core, enemy_core, Transform3D.IDENTITY, Transform3D.IDENTITY)

	var hud_packed := ResourceLoader.load(BATTLE_HUD_SCENE_PATH) as PackedScene
	var hud := hud_packed.instantiate() as BattleStatusHUD
	arena.add_child(hud)

	var minimap := TacticalMinimap.new()
	arena.add_child(minimap)

	var mm_alert_events: Array = []
	mm.core_alert_triggered.connect(func(t: int, a: Node, p: Vector3) -> void:
		mm_alert_events.append({"team_id": t, "attacker": a, "pos": p})
	)

	# Attack friendly core
	friendly_core.apply_damage(120.0, attacker)
	var snap: Dictionary = mm.get_snapshot()

	check.call(mm_alert_events.size() >= 1, "MatchManager emits core_alert_triggered on friendly core attack")
	check.call(bool(snap.get("friendly_core_under_attack", false)), "MatchManager snapshot flags friendly_core_under_attack=true")

	# Radio notification
	var logs: Array[Dictionary] = radio.get_log_history()
	var found_alert_log: bool = false
	for entry in logs:
		if str(entry.get("command_id", "")) == RadioCommandSystem.CMD_CORE_ALERT:
			found_alert_log = true
			break
	check.call(found_alert_log, "RadioCommandSystem records emergency CORE_ALERT radio message")

	# BattleStatusHUD red warning banner + siren SE
	hud.update_match_state(snap)
	var banner: Control = hud.get_core_alert_banner()
	check.call(hud.is_core_alert_active(), "BattleStatusHUD activates core alert state")
	check.call(banner != null and banner.visible, "BattleStatusHUD displays CoreAlertBanner when friendly core is under attack")
	check.call(hud.get_core_alert_siren_count() >= 1, "BattleStatusHUD triggers emergency siren SE via AudioManager")

	# TacticalMinimap flashing red ring flag
	minimap.update_minimap(Vector3.ZERO, 0.0, [], [friendly_core.get_state_dict(), enemy_core.get_state_dict()], [])
	check.call(minimap.is_core_alert_flashing(0), "TacticalMinimap enables flashing red ring for friendly base core")
	check.call(not minimap.is_core_alert_flashing(1), "TacticalMinimap does not flash enemy core when only friendly core is attacked")

	_cleanup(arena)


func test_frontline_nav_graph_and_heavy_turret_targeting(check: Callable) -> void:
	var graph := TacticalNavGraph.new()
	graph.build_frontline_graph(
		Vector3(0.0, 0.0, 100.0),
		Vector3(0.0, 0.0, -100.0),
		[Vector3(0.0, 0.0, 48.0), Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.0, -48.0)],
		24.0
	)
	check.call(graph.get_waypoint_count() >= 20, "Frontline TacticalNavGraph generates >= 20 dynamic waypoints (got %d)" % graph.get_waypoint_count())
	var path: PackedVector3Array = graph.compute_path(Vector3(0.0, 0.0, 95.0), Vector3(0.0, 0.0, -95.0))
	check.call(path.size() >= 5, "Frontline TacticalNavGraph computes multi-sector path from Friendly Base to Enemy Base (size=%d)" % path.size())
	graph.free()

	# Heavy AI prioritizes operational enemy defense turret and ignores destroyed turret
	var arena: Node3D = _create_arena()
	var heavy := _spawn_mech(arena, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, 0, Vector3(0.0, 0.2, 40.0))
	var turret := MockTurret.new()
	turret.team_id = 1
	turret.operational = true
	arena.add_child(turret)
	turret.global_position = Vector3(0.0, 0.0, 0.0)

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.bind_mech(heavy, "heavy", "ALLY-4")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [heavy]
	bb.defense_turrets = [turret]

	var inp: MechInputState = ai.step_ai(0.05, bb)
	check.call(ai.get_current_goal() == "DESTROY_TURRET", "Heavy AI targets operational enemy defense turret with DESTROY_TURRET goal")
	check.call(inp.fire_pressed and inp.anchor_pressed, "Heavy AI anchors and fires at operational enemy defense turret")

	# Destroy turret -> Heavy AI stops targeting it
	turret.operational = false
	ai.decision_interval = 0.01
	var inp_after: MechInputState = ai.step_ai(0.05, bb)
	check.call(ai.get_current_goal() != "DESTROY_TURRET", "Heavy AI stops targeting non-operational turret")
	check.call(not inp_after.fire_pressed, "Heavy AI ceases fire after turret is disabled")

	_cleanup(arena)


class MockWarningMech extends MechBase:
	var mock_warning_state: Dictionary = {}

	func get_missile_warning_state() -> Dictionary:
		return mock_warning_state.duplicate()


func test_ai_flare_evasion_and_javelin_lock_inputs(check: Callable) -> void:
	var arena: Node3D = _create_arena()
	var mech := MockWarningMech.new()
	mech.team_id = 0
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.2, 20.0)

	var enemy := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.2, -10.0))

	var ai := MechAIController.new()
	ai.auto_step_in_physics = false
	ai.decision_interval = 0.05
	ai.ai_flare_reaction_chance = 1.0
	ai.ai_flare_cooldown = 5.0
	ai.ai_javelin_cooldown = 1.0
	ai.bind_mech(mech, "assault", "ALLY-2")
	arena.add_child(ai)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [mech]
	bb.enemy_mechs = [enemy]

	# 1. Incoming missile triggers use_flare = true, then respects cooldown
	mech.mock_warning_state = {
		"incoming_missile": true,
		"incoming_distance": 35.0,
		"lock_ready": false,
		"lock_target": null,
	}
	var inp1: MechInputState = ai.step_ai(0.05, bb, false)
	check.call(bool(inp1.get("use_flare")), "AI sets use_flare=true on incoming missile warning")

	var inp2: MechInputState = ai.step_ai(0.05, bb, false)
	check.call(not bool(inp2.get("use_flare")), "AI respects flare cooldown immediately after deploying flares")

	# 2. Javelin lock_ready triggers use_gadget_q = true
	mech.mock_warning_state = {
		"incoming_missile": false,
		"incoming_distance": -1.0,
		"lock_ready": true,
		"lock_target": enemy,
	}
	var inp3: MechInputState = ai.step_ai(0.05, bb, false)
	check.call(bool(inp3.get("use_gadget_q")), "AI sets use_gadget_q=true when Javelin lock_ready is true")

	_cleanup(arena)
