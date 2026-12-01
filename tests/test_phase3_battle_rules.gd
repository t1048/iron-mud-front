extends RefCounted

const RELAY_PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const BASE_CORE_SCENE_PATH := "res://scenes/battlefield/BaseCore.tscn"


class MockBattleMech extends Node3D:
	var team_id: int = 0
	var destroyed: bool = false
	var ammo_resupplied_total: float = 0.0
	var repair_calls: int = 0

	func is_destroyed() -> bool:
		return destroyed

	func resupply_ammo(ratio: float) -> bool:
		ammo_resupplied_total += ratio
		return true

	func repair_all(_amount: float) -> float:
		repair_calls += 1
		return 0.0


func test_relay_plant_capture_contest_resupply_and_spawn(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(RELAY_PLANT_SCENE_PATH) as PackedScene
	check.call(packed != null, "RelayPlant.tscn loads cleanly")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "RelayPlantTestContainer"
	tree.root.add_child(container)

	var plant := packed.instantiate() as RelayPlant
	plant.plant_id = "A"
	plant.owner_team = -1
	plant.capture_time = 8.0
	plant.ammo_refill_interval = 2.0
	plant.ammo_refill_ratio = 0.25
	container.add_child(plant)
	plant.global_position = Vector3(10.0, 0.0, -5.0)

	var captured_events: Array = []
	var changed_count := [0]
	plant.plant_captured.connect(func(pid: String, new_owner: int) -> void:
		captured_events.append([pid, new_owner])
	)
	plant.capture_changed.connect(func(_pid: String, _owner: int, _prog: float, _cont: bool) -> void:
		changed_count[0] += 1
	)

	var friendly := MockBattleMech.new()
	friendly.team_id = 0
	container.add_child(friendly)

	var enemy := MockBattleMech.new()
	enemy.team_id = 1
	container.add_child(enemy)

	# 1. Friendly progresses capture halfway
	check.call(plant.register_mech(friendly), "RelayPlant registers friendly mech")
	plant.step_plant(4.0)
	check.call(is_equal_approx(plant.capture_progress, 0.5), "Capture progress reaches 0.5 after half capture_time (got %.2f)" % plant.capture_progress)
	check.call(plant.owner_team == -1, "Plant remains neutral before reaching 1.0")
	check.call(not plant.is_contested, "Plant is not contested with only friendly present")

	# 2. Enemy enters -> contested, capture paused
	check.call(plant.register_mech(enemy), "RelayPlant registers enemy mech")
	plant.step_plant(4.0)
	check.call(plant.is_contested, "Plant becomes contested when both teams are present")
	check.call(is_equal_approx(plant.capture_progress, 0.5), "Contested plant pauses capture progress")

	# 3. Destroyed enemy does not contest -> friendly finishes capture
	enemy.destroyed = true
	plant.step_plant(4.0)
	check.call(not plant.is_contested, "Destroyed enemy mech no longer contests plant")
	check.call(plant.owner_team == 0, "Friendly captures plant at progress 1.0")
	check.call(is_equal_approx(plant.capture_progress, 1.0), "Capture progress clamped at 1.0")
	check.call(captured_events.size() == 1 and captured_events[0][0] == "A" and captured_events[0][1] == 0, "plant_captured emitted for ('A', 0)")

	# 4. Ammo resupply only (no hull repair) for owner team
	plant.step_plant(2.0)
	check.call(is_equal_approx(friendly.ammo_resupplied_total, 0.25), "Owned plant resupplies ammo_refill_ratio (got %.2f)" % friendly.ammo_resupplied_total)
	check.call(friendly.repair_calls == 0, "RelayPlant does not call repair_all (ammo only)")

	# 5. Enemy recaptures (neutralize then capture)
	plant.unregister_mech(friendly)
	enemy.destroyed = false
	plant.step_plant(8.0)
	check.call(is_equal_approx(plant.capture_progress, 0.0) and plant.owner_team == -1, "Enemy neutralizes friendly plant after capture_time")
	plant.step_plant(8.0)
	check.call(is_equal_approx(plant.capture_progress, -1.0) and plant.owner_team == 1, "Enemy captures neutral plant after another capture_time")
	check.call(captured_events.size() == 2 and captured_events[1][1] == 1, "plant_captured emitted for enemy team 1")

	# 6. Spawn transform & state dict
	var spawn_tf: Transform3D = plant.get_spawn_transform()
	check.call(spawn_tf.origin.distance_to(plant.global_position) > 0.5, "get_spawn_transform returns offset forward spawn point")
	var state: Dictionary = plant.get_state_dict()
	check.call(state.get("id", "") == "A" and int(state.get("owner_team", -9)) == 1, "get_state_dict reports id and owner_team")
	check.call(state.has("progress") and state.has("contested") and state.has("position"), "get_state_dict includes progress, contested, and position")
	check.call(changed_count[0] >= 4, "capture_changed signal emitted on state transitions")

	container.queue_free()
	await tree.process_frame


func test_base_core_damage_destruction_and_reset(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BASE_CORE_SCENE_PATH) as PackedScene
	check.call(packed != null, "BaseCore.tscn loads cleanly")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "BaseCoreTestContainer"
	tree.root.add_child(container)

	var core := packed.instantiate() as BaseCore
	core.team_id = 1
	core.max_hp = 2000.0
	container.add_child(core)

	var damaged_events: Array = []
	var destroyed_events: Array = []
	core.core_damaged.connect(func(tid: int, cur: float, mx: float) -> void:
		damaged_events.append([tid, cur, mx])
	)
	core.core_destroyed.connect(func(tid: int) -> void:
		destroyed_events.append(tid)
	)

	check.call(is_equal_approx(core.get_hp_ratio(), 1.0) and not core.is_destroyed(), "BaseCore starts at full HP and alive")
	check.call(is_equal_approx(core.damage_multiplier, 0.5), "BaseCore starts with default damage_multiplier 0.5")
	check.call(core.get_node_or_null("CoreHitbox") is Area3D, "BaseCore.tscn includes child Area3D CoreHitbox")

	# Default 0.5x shielded multiplier
	var dmg1: float = core.apply_damage(500.0)
	check.call(is_equal_approx(dmg1, 250.0) and is_equal_approx(core.current_hp, 1750.0), "apply_damage scales by default 0.5x multiplier (500 -> 250, hp=1750)")
	check.call(is_equal_approx(core.get_hp_ratio(), 0.875), "get_hp_ratio returns 0.875")

	# Exposed 1.0x multiplier
	core.set_damage_multiplier(1.0)
	var dmg2: float = core.receive_hit(500.0)
	check.call(is_equal_approx(dmg2, 500.0) and is_equal_approx(core.current_hp, 1250.0), "receive_hit at 1.0x reduces core HP to 1250")

	var dmg3: float = core.apply_part_damage("torso", 1400.0)
	check.call(is_equal_approx(dmg3, 1250.0) and is_equal_approx(core.current_hp, 0.0), "apply_part_damage clamps HP at 0 and returns actual applied damage")
	check.call(core.is_destroyed(), "BaseCore reports is_destroyed() == true at 0 HP")
	check.call(destroyed_events.size() == 1 and destroyed_events[0] == 1, "core_destroyed emitted once for team 1")
	check.call(damaged_events.size() == 3, "core_damaged emitted 3 times")

	# Extra hits after destruction do nothing
	var dmg4: float = core.apply_damage(100.0)
	check.call(is_equal_approx(dmg4, 0.0) and destroyed_events.size() == 1, "Destroyed BaseCore ignores further damage")

	var state: Dictionary = core.get_state_dict()
	check.call(int(state.get("team_id", -1)) == 1 and bool(state.get("destroyed", false)), "get_state_dict reflects destroyed state")

	core.reset_core()
	check.call(not core.is_destroyed() and is_equal_approx(core.get_hp_ratio(), 1.0), "reset_core restores BaseCore to full HP")

	# Negative multiplier clamps to 0.0; 1.25x scales up
	core.set_damage_multiplier(-2.0)
	check.call(is_equal_approx(core.damage_multiplier, 0.0), "set_damage_multiplier clamps negative values to 0.0")
	check.call(is_equal_approx(core.apply_damage(100.0), 0.0), "0.0x damage_multiplier deals 0 damage")
	core.set_damage_multiplier(1.25)
	var dmg_vuln: float = core.apply_damage(200.0)
	check.call(is_equal_approx(dmg_vuln, 250.0) and is_equal_approx(core.current_hp, 1750.0), "1.25x damage_multiplier deals 250 damage from 200 raw")

	container.queue_free()
	await tree.process_frame


func test_match_manager_core_destroyed_plant_drain_and_spawns(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "MatchManagerTestContainer1"
	tree.root.add_child(container)

	var plant_a := RelayPlant.new()
	plant_a.plant_id = "A"
	plant_a.owner_team = -1
	container.add_child(plant_a)
	plant_a.global_position = Vector3(-30.0, 0.0, 0.0)

	var plant_b := RelayPlant.new()
	plant_b.plant_id = "B"
	plant_b.owner_team = -1
	container.add_child(plant_b)
	plant_b.global_position = Vector3(0.0, 0.0, 0.0)

	var plant_c := RelayPlant.new()
	plant_c.plant_id = "C"
	plant_c.owner_team = -1
	container.add_child(plant_c)
	plant_c.global_position = Vector3(30.0, 0.0, 0.0)

	var f_core := BaseCore.new()
	f_core.team_id = 0
	f_core.max_hp = 2000.0
	container.add_child(f_core)

	var e_core := BaseCore.new()
	e_core.team_id = 1
	e_core.max_hp = 2000.0
	container.add_child(e_core)

	var mm := MatchManager.new()
	check.call(is_equal_approx(mm.match_duration, 480.0), "Default match_duration is 480.0")
	check.call(is_equal_approx(mm.initial_gauge, 1000.0), "Default initial_gauge is 1000.0")
	check.call(is_equal_approx(mm.kill_gauge_penalty, 12.0), "Default kill_gauge_penalty is 12.0")
	check.call(is_equal_approx(mm.plant_advantage_drain_per_sec, 1.0), "Default plant_advantage_drain_per_sec is 1.0")
	check.call(is_equal_approx(mm.plant_capture_gauge_penalty, 25.0), "Default plant_capture_gauge_penalty is 25.0")
	container.add_child(mm)

	var f_base := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 80.0))
	var e_base := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -80.0))
	mm.setup_match([plant_a, plant_b, plant_c], f_core, e_core, f_base, e_base)

	var ended_events: Array = []
	mm.match_ended.connect(func(w: int, r: String, s: Dictionary) -> void:
		ended_events.append([w, r, s])
	)

	# Initial spawn points: only BASE
	var f_spawns_0: Array[Dictionary] = mm.get_available_spawn_points(0)
	check.call(f_spawns_0.size() == 1 and f_spawns_0[0]["id"] == "BASE", "Friendly initially has only BASE spawn point")

	# Friendly captures A & B
	plant_a.owner_team = 0
	plant_b.owner_team = 0
	var f_spawns_2: Array[Dictionary] = mm.get_available_spawn_points(0)
	var e_spawns_0: Array[Dictionary] = mm.get_available_spawn_points(1)
	check.call(f_spawns_2.size() == 3, "Friendly has BASE + Plant A + Plant B spawn points")
	check.call(e_spawns_0.size() == 1, "Enemy still has only BASE spawn point")

	# Plant advantage drain: 2 plant advantage * 1.0/sec * 10 sec = 20.0 enemy gauge drained
	mm.step_match(10.0)
	check.call(is_equal_approx(mm.time_remaining, 470.0), "step_match decrements match timer to 470.0")
	check.call(is_equal_approx(mm.enemy_gauge, 980.0), "Plant advantage drains enemy gauge by 20.0 (got %.2f)" % mm.enemy_gauge)
	check.call(is_equal_approx(mm.friendly_gauge, 1000.0), "Friendly gauge remains 1000.0 while holding plant advantage")

	# Enemy core destroyed -> friendly wins with CORE_DESTROYED
	e_core.apply_damage(2000.0)
	check.call(mm.is_match_ended and mm.winner_team == 0 and mm.win_reason == "CORE_DESTROYED", "Destroying enemy core ends match with team 0 CORE_DESTROYED")
	check.call(ended_events.size() == 1 and ended_events[0][0] == 0 and ended_events[0][1] == "CORE_DESTROYED", "match_ended signal emitted on core destruction")

	var snap: Dictionary = mm.get_snapshot()
	check.call(snap.has("time_remaining") and snap.has("friendly_gauge") and snap.has("enemy_gauge") and snap.has("max_gauge"), "Snapshot includes timer and gauge keys")
	check.call(snap.has("friendly_core_hp") and snap.has("enemy_core_hp") and snap.has("plants"), "Snapshot includes core HP and plants array")
	check.call(bool(snap["match_ended"]) and int(snap["winner_team"]) == 0 and String(snap["win_reason"]) == "CORE_DESTROYED", "Snapshot reflects ended match state")

	# Reset restores everything
	mm.reset_match()
	check.call(not mm.is_match_ended and is_equal_approx(mm.enemy_gauge, 1000.0) and not e_core.is_destroyed(), "reset_match restores gauges, cores, and active state")

	container.queue_free()
	await tree.process_frame


func test_match_manager_gauge_depleted_and_time_up_rules(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "MatchManagerTestContainer2"
	tree.root.add_child(container)

	var f_core := BaseCore.new()
	f_core.team_id = 0
	f_core.max_hp = 2000.0
	container.add_child(f_core)

	var e_core := BaseCore.new()
	e_core.team_id = 1
	e_core.max_hp = 2000.0
	container.add_child(e_core)

	var mm := MatchManager.new()
	mm.match_duration = 60.0
	mm.initial_gauge = 300.0
	mm.kill_gauge_penalty = 100.0
	mm.plant_advantage_drain_per_sec = 3.0
	container.add_child(mm)
	mm.setup_match([], f_core, e_core, Transform3D.IDENTITY, Transform3D.IDENTITY)

	# 1. Gauge depletion via mech kills
	mm.on_mech_destroyed(0)
	mm.on_mech_destroyed(0)
	check.call(is_equal_approx(mm.friendly_gauge, 100.0) and not mm.is_match_ended, "Two friendly kills drop friendly gauge to 100")
	mm.on_mech_destroyed(0)
	check.call(mm.is_match_ended and mm.winner_team == 1 and mm.win_reason == "GAUGE_DEPLETED", "Depleting friendly gauge awards win to enemy (GAUGE_DEPLETED)")

	# 2. Time up decided by remaining core HP ratio
	mm.reset_match()
	e_core.apply_damage(400.0)
	mm.step_match(61.0)
	check.call(mm.is_match_ended and mm.winner_team == 0 and mm.win_reason == "TIME_UP", "Time up with higher friendly core HP ratio awards win to team 0")

	# 3. Time up tiebreaker by force gauge when core HP ratios are equal
	mm.reset_match()
	mm.on_mech_destroyed(1)
	mm.step_match(61.0)
	check.call(mm.is_match_ended and mm.winner_team == 0 and mm.win_reason == "TIME_UP", "Time up with equal core HP awards win to higher force gauge")

	# 4. Time up draw when both core HP and force gauge are equal
	mm.reset_match()
	mm.step_match(61.0)
	check.call(mm.is_match_ended and mm.winner_team == -1 and mm.win_reason == "TIME_UP", "Time up with equal core HP and gauge results in draw (-1)")

	container.queue_free()
	await tree.process_frame


func test_match_manager_rebalance_kill_penalty_and_plant_capture_bonus(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "MatchRebalanceTestContainer"
	tree.root.add_child(container)

	var plant_a := RelayPlant.new()
	plant_a.plant_id = "A"
	plant_a.owner_team = -1
	plant_a.capture_time = 8.0
	container.add_child(plant_a)

	var plant_b := RelayPlant.new()
	plant_b.plant_id = "B"
	plant_b.owner_team = -1
	plant_b.capture_time = 8.0
	container.add_child(plant_b)

	var f_core := BaseCore.new()
	f_core.team_id = 0
	f_core.max_hp = 2000.0
	container.add_child(f_core)

	var e_core := BaseCore.new()
	e_core.team_id = 1
	e_core.max_hp = 2000.0
	container.add_child(e_core)

	var mm := MatchManager.new()
	container.add_child(mm)
	mm.setup_match([plant_a, plant_b], f_core, e_core, Transform3D.IDENTITY, Transform3D.IDENTITY)

	var bonus_events: Array = []
	mm.plant_captured_bonus.connect(func(cap_team: int, pen_team: int, pid: String, amount: float) -> void:
		bonus_events.append([cap_team, pen_team, pid, amount])
	)

	# 1. Default kill penalty is 12.0
	mm.on_mech_destroyed(0)
	check.call(is_equal_approx(mm.friendly_gauge, 988.0), "Friendly kill reduces gauge by 12.0 to 988.0 (got %.2f)" % mm.friendly_gauge)
	mm.on_mech_destroyed(1)
	check.call(is_equal_approx(mm.enemy_gauge, 988.0), "Enemy kill reduces gauge by 12.0 to 988.0 (got %.2f)" % mm.enemy_gauge)

	# 2. Capturing neutral plant A by team 0 deducts 25.0 from enemy gauge & emits signal once
	var friendly := MockBattleMech.new()
	friendly.team_id = 0
	container.add_child(friendly)
	var enemy := MockBattleMech.new()
	enemy.team_id = 1
	container.add_child(enemy)

	plant_a.register_mech(friendly)
	plant_a.step_plant(8.0)
	check.call(plant_a.owner_team == 0, "Friendly captures plant A")
	check.call(is_equal_approx(mm.enemy_gauge, 963.0), "Plant A capture deducts 25.0 from enemy gauge (988 -> 963, got %.2f)" % mm.enemy_gauge)
	check.call(bonus_events.size() == 1, "plant_captured_bonus emitted once on capture")
	if bonus_events.size() == 1:
		check.call(
			int(bonus_events[0][0]) == 0 and int(bonus_events[0][1]) == 1 and str(bonus_events[0][2]) == "A" and is_equal_approx(float(bonus_events[0][3]), 25.0),
			"plant_captured_bonus payload matches (0, 1, 'A', 25.0)"
		)

	# 3. Enemy neutralizes plant A -> no capture bonus yet; enemy captures plant A -> deducts 25.0 from friendly
	plant_a.unregister_mech(friendly)
	plant_a.register_mech(enemy)
	plant_a.step_plant(8.0)
	check.call(plant_a.owner_team == -1, "Enemy neutralizes plant A")
	check.call(is_equal_approx(mm.friendly_gauge, 988.0) and bonus_events.size() == 1, "Neutralization does not trigger plant_captured_bonus")

	plant_a.step_plant(8.0)
	check.call(plant_a.owner_team == 1, "Enemy captures plant A")
	check.call(is_equal_approx(mm.friendly_gauge, 963.0), "Enemy plant A capture deducts 25.0 from friendly gauge (got %.2f)" % mm.friendly_gauge)
	check.call(bonus_events.size() == 2 and int(bonus_events[1][0]) == 1 and int(bonus_events[1][1]) == 0, "plant_captured_bonus emitted for enemy capture")

	# 4. Plant capture bonus depleting gauge clamps at 0 and triggers GAUGE_DEPLETED match end
	mm.enemy_gauge = 10.0
	plant_b.register_mech(friendly)
	plant_b.step_plant(8.0)
	check.call(is_equal_approx(mm.enemy_gauge, 0.0), "Plant capture bonus clamps opposing gauge at 0.0")
	check.call(mm.is_match_ended and mm.winner_team == 0 and mm.win_reason == MatchManager.REASON_GAUGE_DEPLETED, "Depleting gauge via plant capture ends match with GAUGE_DEPLETED")

	container.queue_free()
	await tree.process_frame


func test_match_manager_plant_to_core_defense_link(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "CoreDefenseLinkTestContainer"
	tree.root.add_child(container)

	var plant_a := RelayPlant.new()
	plant_a.plant_id = "A"
	plant_a.capture_time = 8.0
	container.add_child(plant_a)

	var plant_b := RelayPlant.new()
	plant_b.plant_id = "B"
	plant_b.capture_time = 8.0
	container.add_child(plant_b)

	var plant_c := RelayPlant.new()
	plant_c.plant_id = "C"
	plant_c.capture_time = 8.0
	container.add_child(plant_c)

	var f_core := BaseCore.new()
	f_core.team_id = 0
	f_core.max_hp = 2000.0
	container.add_child(f_core)

	var e_core := BaseCore.new()
	e_core.team_id = 1
	e_core.max_hp = 2000.0
	container.add_child(e_core)

	var mm := MatchManager.new()
	container.add_child(mm)
	mm.setup_match([plant_a, plant_b, plant_c], f_core, e_core, Transform3D.IDENTITY, Transform3D.IDENTITY)

	# 0 plants owned -> both cores 0.5x SHIELDED
	check.call(is_equal_approx(mm.get_core_damage_multiplier(0), 0.5) and mm.get_core_defense_state(0) == "SHIELDED", "Friendly core starts SHIELDED (0.5x)")
	check.call(is_equal_approx(mm.get_core_damage_multiplier(1), 0.5) and mm.get_core_defense_state(1) == "SHIELDED", "Enemy core starts SHIELDED (0.5x)")
	check.call(is_equal_approx(f_core.damage_multiplier, 0.5) and is_equal_approx(e_core.damage_multiplier, 0.5), "Both BaseCore nodes synced to 0.5x at match start")

	var friendly := MockBattleMech.new()
	friendly.team_id = 0
	container.add_child(friendly)
	var enemy := MockBattleMech.new()
	enemy.team_id = 1
	container.add_child(enemy)

	# 1 plant owned by friendly -> enemy core still 0.5x SHIELDED
	plant_a.register_mech(friendly)
	plant_a.step_plant(8.0)
	check.call(is_equal_approx(mm.get_core_damage_multiplier(1), 0.5) and mm.get_core_defense_state(1) == "SHIELDED", "1 friendly plant keeps enemy core SHIELDED (0.5x)")
	var d1: float = e_core.apply_damage(100.0)
	check.call(is_equal_approx(d1, 50.0), "SHIELDED enemy core takes 50 damage from 100 raw (got %.1f)" % d1)

	# 2 plants owned by friendly -> enemy core 1.0x EXPOSED
	plant_b.register_mech(friendly)
	plant_b.step_plant(8.0)
	check.call(is_equal_approx(mm.get_core_damage_multiplier(1), 1.0) and mm.get_core_defense_state(1) == "EXPOSED", "2 friendly plants set enemy core EXPOSED (1.0x)")
	check.call(is_equal_approx(e_core.damage_multiplier, 1.0), "Enemy BaseCore synced to 1.0x")
	var d2: float = e_core.apply_damage(100.0)
	check.call(is_equal_approx(d2, 100.0), "EXPOSED enemy core takes 100 damage from 100 raw (got %.1f)" % d2)

	# 3 plants owned by friendly -> enemy core 1.25x VULNERABLE
	plant_c.register_mech(friendly)
	plant_c.step_plant(8.0)
	check.call(is_equal_approx(mm.get_core_damage_multiplier(1), 1.25) and mm.get_core_defense_state(1) == "VULNERABLE", "3 friendly plants set enemy core VULNERABLE (1.25x)")
	check.call(is_equal_approx(e_core.damage_multiplier, 1.25), "Enemy BaseCore synced to 1.25x")
	var d3: float = e_core.apply_damage(100.0)
	check.call(is_equal_approx(d3, 125.0), "VULNERABLE enemy core takes 125 damage from 100 raw (got %.1f)" % d3)

	var snap: Dictionary = mm.get_snapshot()
	check.call(str(snap.get("enemy_core_defense_state", "")) == "VULNERABLE" and is_equal_approx(float(snap.get("enemy_core_damage_multiplier", 0.0)), 1.25), "Snapshot reports enemy core VULNERABLE / 1.25x")
	check.call(str(snap.get("friendly_core_defense_state", "")) == "SHIELDED" and is_equal_approx(float(snap.get("friendly_core_damage_multiplier", 0.0)), 0.5), "Snapshot reports friendly core SHIELDED / 0.5x")

	# Neutralizing plant C drops enemy core back to 1.0x EXPOSED
	plant_c.unregister_mech(friendly)
	plant_c.register_mech(enemy)
	plant_c.step_plant(8.0)
	check.call(plant_c.owner_team == -1, "Plant C neutralized")
	check.call(is_equal_approx(mm.get_core_damage_multiplier(1), 1.0) and mm.get_core_defense_state(1) == "EXPOSED", "Losing 3rd plant reverts enemy core to EXPOSED (1.0x)")
	check.call(is_equal_approx(e_core.damage_multiplier, 1.0), "Enemy BaseCore synced back to 1.0x after neutralization")

	container.queue_free()
	await tree.process_frame
