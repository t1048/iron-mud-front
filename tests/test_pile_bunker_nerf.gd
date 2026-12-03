extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const PILE_BUNKER_WEAPON_PATH := "res://data/weapons/pile_bunker.tres"
const COMBAT_HUD_SCENE_PATH := "res://scenes/ui/CombatHUD.tscn"
const DT := 1.0 / 60.0


func _create_arena(tree: SceneTree, arena_name: String) -> Node3D:
	var arena := Node3D.new()
	arena.name = arena_name

	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300.0, 2.0, 300.0)
	col.shape = box
	col.position = Vector3(0.0, -1.0, 0.0)
	ground.add_child(col)
	arena.add_child(ground)

	tree.root.add_child(arena)
	return arena


func _cleanup_arena(tree: SceneTree, arena: Node3D) -> void:
	if is_instance_valid(arena):
		arena.queue_free()
	await tree.process_frame


func _spawn_mech(
	arena: Node3D,
	team_id: int,
	pos: Vector3,
	weapon_override: WeaponData = null
) -> MechBase:
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	if packed == null:
		return null
	var mech := packed.instantiate() as MechBase
	if mech == null:
		return null
	mech.team_id = team_id
	arena.add_child(mech)
	mech.global_position = pos
	var preset := ResourceLoader.load(ASSAULT_PRESET_PATH) as MechPresetData
	if preset != null:
		mech.apply_preset(preset, weapon_override)
	elif weapon_override != null and mech.weapon_controller != null:
		mech.weapon_controller.equip_weapon(weapon_override)
	return mech


func _make_input(fire_pressed: bool = false, move_dir: Vector2 = Vector2.ZERO, aim_yaw: float = 0.0) -> MechInputState:
	var inp := MechInputState.new()
	inp.fire_pressed = fire_pressed
	inp.move_dir = move_dir
	inp.aim_yaw = aim_yaw
	return inp


func test_pile_bunker_cooldowns_and_arm_penalty(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerNerfCooldownArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var attacker := _spawn_mech(arena, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	await tree.physics_frame

	var pb: PileBunkerComponent = attacker.get_pile_bunker_component()
	check.call(pb != null, "PileBunkerComponent exists on mech")
	if pb == null:
		await _cleanup_arena(tree, arena)
		return

	check.call(is_equal_approx(pb.miss_cooldown, 4.0), "miss_cooldown is 4.0s (got %.2f)" % pb.miss_cooldown)
	check.call(is_equal_approx(pb.hit_cooldown, 6.0), "hit_cooldown is 6.0s (got %.2f)" % pb.hit_cooldown)
	check.call(is_equal_approx(pb.min_part_integrity_ratio, 0.30), "min_part_integrity_ratio is 0.30 (got %.2f)" % pb.min_part_integrity_ratio)
	check.call(is_equal_approx(pb.dash_duration, 0.35), "dash_duration remains 0.35s")
	check.call(is_equal_approx(pb.grab_duration, 0.40), "grab_duration remains 0.40s")
	check.call(is_equal_approx(pb.charge_duration, 0.45), "charge_duration remains 0.45s")
	check.call(is_equal_approx(pb.strike_duration, 0.25), "strike_duration remains 0.25s")
	check.call(is_equal_approx(pb.recover_duration, 0.30), "recover_duration remains 0.30s")

	# 1. Miss dash -> 4.0s cooldown
	attacker.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	for _i in range(45):
		attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		await tree.physics_frame

	check.call(pb.get_state() == PileBunkerComponent.STATE_IDLE, "Returns to STATE_IDLE after miss")
	check.call(is_equal_approx(pb.get_cooldown_max(), 4.0), "Miss cooldown_max is 4.0s (got %.2f)" % pb.get_cooldown_max())
	check.call(pb.get_cooldown_remaining() > 3.2 and pb.get_cooldown_remaining() <= 4.05, "Miss cooldown_remaining near 4.0s (got %.2f)" % pb.get_cooldown_remaining())

	# Drain cooldown
	pb.step(5.0)
	check.call(pb.is_ready(), "Pile bunker ready again after miss cooldown expires")

	# 2. Hit execution -> 6.0s cooldown
	attacker.global_position = Vector3(0.0, 0.1, 0.0)
	var victim := _spawn_mech(arena, 1, Vector3(0.0, 0.1, -4.5))
	await tree.physics_frame

	var hit_done := [false]
	pb.sequence_finished.connect(func(hit_target: bool) -> void:
		if hit_target:
			hit_done[0] = true
	)
	attacker.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	for _i in range(160):
		attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		if is_instance_valid(victim):
			victim.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		if bool(hit_done[0]):
			break
		await tree.physics_frame

	check.call(bool(hit_done[0]), "Execution sequence completed with hit_target=true")
	check.call(is_equal_approx(pb.get_cooldown_max(), 6.0), "Hit cooldown_max is 6.0s (got %.2f)" % pb.get_cooldown_max())
	check.call(pb.get_cooldown_remaining() > 5.0 and pb.get_cooldown_remaining() <= 6.05, "Hit cooldown_remaining near 6.0s (got %.2f)" % pb.get_cooldown_remaining())

	# 3. Broken arms still apply 1.6x reload/cooldown multiplier
	attacker.apply_part_damage("arms", 9999.0)
	check.call(is_equal_approx(pb.get_effective_cooldown(pb.miss_cooldown), 6.4), "Broken arms miss cooldown is 4.0 * 1.6 = 6.4s (got %.2f)" % pb.get_effective_cooldown(pb.miss_cooldown))
	check.call(is_equal_approx(pb.get_effective_cooldown(pb.hit_cooldown), 9.6), "Broken arms hit cooldown is 6.0 * 1.6 = 9.6s (got %.2f)" % pb.get_effective_cooldown(pb.hit_cooldown))

	await _cleanup_arena(tree, arena)


func test_pile_bunker_integrity_lock_below_30_percent_and_repair_unlock(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerIntegrityLockArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var mech := _spawn_mech(arena, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	await tree.physics_frame

	var pb: PileBunkerComponent = mech.get_pile_bunker_component()
	var pdc: PartDamageComponent = mech.get_part_damage_component()
	check.call(pb != null and pdc != null, "Mech has PileBunkerComponent and PartDamageComponent")
	if pb == null or pdc == null:
		await _cleanup_arena(tree, arena)
		return

	pdc.configure_max_hp(100.0, 100.0, 100.0, true)
	check.call(not pb.is_integrity_locked(), "Not integrity locked at 100% HP")
	check.call(is_equal_approx(pb.get_lowest_part_integrity_ratio(), 1.0), "Lowest part ratio is 1.0 at full HP")

	for part_name: String in ["torso", "legs", "arms"]:
		pdc.reset_full()
		# Damage to 29% (< 30%)
		pdc.apply_damage(part_name, 71.0)
		check.call(pb.is_integrity_locked(), "[%s @ 29%%] is_integrity_locked() is true" % part_name)
		check.call(not pb.is_ready(), "[%s @ 29%%] is_ready() is false" % part_name)
		check.call(pb.get_lowest_part_integrity_ratio() < 0.30, "[%s @ 29%%] lowest ratio < 0.30" % part_name)
		var triggered: bool = pb.try_trigger(0.0, false)
		check.call(not triggered, "[%s @ 29%%] try_trigger() rejected" % part_name)
		check.call(pb.get_state() == PileBunkerComponent.STATE_IDLE, "[%s @ 29%%] stays STATE_IDLE after rejected trigger" % part_name)

		# Repair back to exact 30% (>= 30%)
		pdc.repair_part(part_name, 1.0)
		check.call(not pb.is_integrity_locked(), "[%s @ 30%%] unlocked after repair to 30%%" % part_name)
		check.call(pb.is_ready(), "[%s @ 30%%] is_ready() becomes true after repair to 30%%" % part_name)
		var triggered_after_repair: bool = pb.try_trigger(0.0, false)
		check.call(triggered_after_repair, "[%s @ 30%%] try_trigger() succeeds after repair" % part_name)
		check.call(pb.get_state() == PileBunkerComponent.STATE_DASHING, "[%s @ 30%%] enters STATE_DASHING after repair" % part_name)
		pb.abort_sequence("test_reset")

	await _cleanup_arena(tree, arena)


func test_pile_bunker_abort_during_dash_and_execution_on_low_integrity(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerIntegrityAbortArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	# --- Subcase A: Abort during STATE_DASHING ---
	var dasher := _spawn_mech(arena, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	await tree.physics_frame
	var dash_pdc: PartDamageComponent = dasher.get_part_damage_component()
	dash_pdc.configure_max_hp(100.0, 100.0, 100.0, true)
	var dash_pb: PileBunkerComponent = dasher.get_pile_bunker_component()

	var dash_abort := {"count": 0, "reason": ""}
	dash_pb.sequence_aborted.connect(func(reason: String) -> void:
		dash_abort["count"] = int(dash_abort["count"]) + 1
		dash_abort["reason"] = reason
	)

	dasher.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	check.call(dash_pb.get_state() == PileBunkerComponent.STATE_DASHING, "Dasher enters STATE_DASHING")
	for _i in range(4):
		dasher.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		await tree.physics_frame

	# Drop legs below 30% mid-dash
	dash_pdc.apply_damage("legs", 75.0)
	dasher.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
	await tree.physics_frame

	check.call(int(dash_abort["count"]) == 1, "Mid-dash low integrity emits sequence_aborted once (got %d)" % int(dash_abort["count"]))
	check.call(str(dash_abort["reason"]) == "low_part_integrity", "Abort reason is 'low_part_integrity' (got '%s')" % str(dash_abort["reason"]))
	check.call(dash_pb.get_state() == PileBunkerComponent.STATE_IDLE, "Dasher reset to STATE_IDLE after abort")
	check.call(is_equal_approx(dash_pb.get_cooldown_max(), dash_pb.miss_cooldown), "Mid-dash abort applies miss_cooldown (4.0s)")

	# --- Subcase B: Abort during STATE_CHARGING (execution) releases victim ---
	var attacker := _spawn_mech(arena, 0, Vector3(20.0, 0.1, 0.0), pb_weapon)
	var victim := _spawn_mech(arena, 1, Vector3(20.0, 0.1, -4.5))
	await tree.physics_frame

	var att_pdc: PartDamageComponent = attacker.get_part_damage_component()
	att_pdc.configure_max_hp(100.0, 100.0, 100.0, true)
	var pb: PileBunkerComponent = attacker.get_pile_bunker_component()

	var ev := {"aborted": 0, "reason": "", "impacted": 0}
	pb.sequence_aborted.connect(func(reason: String) -> void:
		ev["aborted"] = int(ev["aborted"]) + 1
		ev["reason"] = reason
	)
	pb.strike_impacted.connect(func(_t: Node3D, _pos: Vector3, _s: bool) -> void:
		ev["impacted"] = int(ev["impacted"]) + 1
	)

	attacker.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	var reached_charge := false
	for _i in range(60):
		attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		victim.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		if pb.get_state() == PileBunkerComponent.STATE_CHARGING:
			reached_charge = true
			break
		await tree.physics_frame

	check.call(reached_charge, "Attacker reached STATE_CHARGING before low-integrity hit")
	check.call(victim.is_grabbed_by_pile_bunker(), "Victim is grabbed during STATE_CHARGING")

	# Non-lethal damage drops torso to 20% (< 30%) while attacker survives
	att_pdc.apply_damage("torso", 80.0)
	attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
	await tree.physics_frame

	check.call(not att_pdc.is_destroyed(), "Attacker is still alive at 20% torso HP")
	check.call(int(ev["aborted"]) == 1, "Execution aborted on <30%% part integrity")
	check.call(str(ev["reason"]) == "low_part_integrity", "Execution abort reason is 'low_part_integrity' (got '%s')" % str(ev["reason"]))
	check.call(pb.get_state() == PileBunkerComponent.STATE_IDLE, "Attacker state reset to STATE_IDLE")
	check.call(int(ev["impacted"]) == 0, "Strike did NOT impact after low-integrity abort")
	check.call(not victim.is_grabbed_by_pile_bunker(), "Victim grab released immediately on low-integrity abort")
	check.call(not victim.get_part_damage_component().is_destroyed(), "Released victim stays alive")
	check.call(not victim.is_shattered(), "Released victim is not shattered")
	check.call(is_equal_approx(pb.get_cooldown_max(), pb.miss_cooldown), "Execution abort applies miss_cooldown (4.0s)")

	# Cooldown ticks down while locked, still unusable until repaired
	pb.step(5.0)
	check.call(is_equal_approx(pb.get_cooldown_remaining(), 0.0), "Cooldown finishes ticking while locked")
	check.call(pb.is_integrity_locked() and not pb.is_ready(), "Still locked until repaired >= 30%%")

	# Repair torso from 20 -> 35 (>= 30%) -> usable again
	att_pdc.repair_part("torso", 15.0)
	check.call(not pb.is_integrity_locked(), "Unlocked after repairing torso to 35%%")
	check.call(pb.is_ready(), "Ready to fire again after repair and cooldown expiry")

	await _cleanup_arena(tree, arena)


func test_combat_hud_pile_bunker_lock_warning_and_station_prompt(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerHudNerfArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var mech := _spawn_mech(arena, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var hud_packed := ResourceLoader.load(COMBAT_HUD_SCENE_PATH) as PackedScene
	var hud := hud_packed.instantiate() as CombatHUD
	arena.add_child(hud)
	await tree.process_frame

	var pdc: PartDamageComponent = mech.get_part_damage_component()
	pdc.configure_max_hp(100.0, 100.0, 100.0, true)
	hud.bind_part_damage_component(pdc)

	var ammo_count_label := hud.get_node_or_null("AmmoPanel/AmmoVBox/AmmoCountLabel") as Label
	var ammo_state_label := hud.get_node_or_null("AmmoPanel/AmmoVBox/AmmoStateLabel") as Label
	check.call(ammo_count_label != null and ammo_state_label != null, "CombatHUD ammo count and state labels exist")

	var base_data := {
		"mech_name": "TEST AT",
		"weapon_id": "pile_bunker",
		"weapon_name": "PILE BUNKER",
		"is_melee": true,
		"pile_state": "idle",
		"cooldown_remaining": 0.0,
		"cooldown_max": 0.0,
	}

	hud.update_hud(base_data)
	check.call(ammo_count_label.text == "READY", "Full HP pile bunker HUD shows READY (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text == "PILE BUNKER: READY", "Full HP pile bunker HUD state shows PILE BUNKER: READY (got '%s')" % ammo_state_label.text)

	# Drop arms below 30% -> HUD shows locked warning
	pdc.apply_damage("arms", 75.0)
	hud.update_hud(base_data)
	check.call(ammo_count_label.text.find("LOCKED") != -1 and ammo_count_label.text.find("30%") != -1, "Damaged <30%% HUD count shows LOCKED (<30%%) (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text.find("DISABLED") != -1, "Damaged <30%% HUD state shows DISABLED warning (got '%s')" % ammo_state_label.text)

	# Repair arms to >= 30% -> HUD returns to READY
	pdc.repair_part("arms", 10.0)
	hud.update_hud(base_data)
	check.call(ammo_count_label.text == "READY", "Repaired >=30%% HUD returns to READY (got '%s')" % ammo_count_label.text)

	# Station prompt API
	check.call(not hud.is_station_prompt_visible(), "Station prompt hidden by default")
	hud.set_station_prompt("AMMO BAY: RESUPPLYING [TAB: LOADOUT]", Color(0.55, 0.9, 1.0))
	check.call(hud.is_station_prompt_visible(), "Station prompt visible after set_station_prompt()")
	check.call(hud.get_station_prompt_text() == "AMMO BAY: RESUPPLYING [TAB: LOADOUT]", "Station prompt text matches")
	hud.clear_station_prompt()
	check.call(not hud.is_station_prompt_visible(), "Station prompt hidden after clear_station_prompt()")
	check.call(hud.get_station_prompt_text().is_empty(), "Station prompt text cleared")

	await _cleanup_arena(tree, arena)


func _build_main_hud_data(mech: MechBase) -> Dictionary:
	var ws: Dictionary = mech.get_weapon_status()
	var hud_data: Dictionary = {
		"mech_name": mech.get_mech_display_name(),
		"speed_mps": mech.get_speed_mps(),
		"is_drifting": mech.is_drifting(),
		"is_anchored": mech.is_anchored(),
		"weapon_id": str(ws.get("weapon_id", "")),
		"weapon_name": str(ws.get("weapon_name", "UNARMED")),
		"ammo_in_mag": int(ws.get("ammo_in_mag", 0)),
		"mag_size": int(ws.get("mag_size", 0)),
		"reserve_ammo": int(ws.get("reserve_ammo", 0)),
		"is_reloading": bool(ws.get("is_reloading", false)),
		"reload_progress": float(ws.get("reload_progress", 0.0)),
		"out_of_ammo": bool(ws.get("out_of_ammo", false)),
		"spread_deg": float(ws.get("spread_deg", 0.0)),
		"is_melee": bool(ws.get("is_melee", false)),
		"cooldown_remaining": float(ws.get("cooldown_remaining", 0.0)),
		"cooldown_max": float(ws.get("cooldown_max", 0.0)),
		"pile_state": str(ws.get("pile_state", "")),
		"pile_integrity_locked": bool(ws.get("is_integrity_locked", false)),
		"status_message": "",
	}
	if ws.has("is_ready") or bool(ws.get("is_melee", false)):
		hud_data["pile_ready"] = bool(ws.get("is_ready", true))
	return hud_data


func test_combat_hud_pile_bunker_live_status_pipeline(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerHudLivePipelineArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var mech := _spawn_mech(arena, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var grabber := _spawn_mech(arena, 1, Vector3(25.0, 0.1, 0.0), pb_weapon)
	var hud_packed := ResourceLoader.load(COMBAT_HUD_SCENE_PATH) as PackedScene
	var hud := hud_packed.instantiate() as CombatHUD
	arena.add_child(hud)
	await tree.physics_frame

	var pb: PileBunkerComponent = mech.get_pile_bunker_component()
	var pdc: PartDamageComponent = mech.get_part_damage_component()
	var ammo_count_label := hud.get_node_or_null("AmmoPanel/AmmoVBox/AmmoCountLabel") as Label
	var ammo_state_label := hud.get_node_or_null("AmmoPanel/AmmoVBox/AmmoStateLabel") as Label
	var reload_container := hud.get_node_or_null("CrosshairRoot/ReloadContainer") as Control
	check.call(
		pb != null and pdc != null and ammo_count_label != null and ammo_state_label != null and reload_container != null,
		"Live pipeline prerequisites exist"
	)
	if pb == null or pdc == null or ammo_count_label == null or ammo_state_label == null or reload_container == null:
		await _cleanup_arena(tree, arena)
		return

	pdc.configure_max_hp(100.0, 100.0, 100.0, true)

	# 1. Full HP (even before binding PDC) -> weapon status & Main hud_data show READY
	var ws_full: Dictionary = mech.get_weapon_status()
	check.call(ws_full.has("is_integrity_locked") and not bool(ws_full.get("is_integrity_locked", true)), "get_weapon_status() reports is_integrity_locked=false at full HP")
	check.call(ws_full.has("is_ready") and bool(ws_full.get("is_ready", false)), "get_weapon_status() reports is_ready=true at full HP")
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "READY", "Live pipeline full HP count shows READY (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text == "PILE BUNKER: READY", "Live pipeline full HP state shows PILE BUNKER: READY (got '%s')" % ammo_state_label.text)

	# 2. Parts < 30% and broken (without PDC bound on HUD) -> Main hud_data still locks HUD
	pdc.apply_damage("legs", 80.0)
	var ws_low: Dictionary = mech.get_weapon_status()
	check.call(bool(ws_low.get("is_integrity_locked", false)), "get_weapon_status() reports is_integrity_locked=true when legs < 30%")
	check.call(not bool(ws_low.get("is_ready", true)), "get_weapon_status() reports is_ready=false when legs < 30%")
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "LOCKED (<30%)", "Unbound HUD with live <30%% legs shows LOCKED (<30%%) (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text == "PILE BUNKER: DISABLED (DMG <30%)", "Unbound HUD with live <30%% legs shows DISABLED (DMG <30%%) (got '%s')" % ammo_state_label.text)

	pdc.apply_damage("arms", 9999.0)
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "LOCKED (<30%)" and ammo_count_label.text != "READY", "Broken arms does NOT show READY (got '%s')" % ammo_count_label.text)

	# 3. Repair >= 30% -> returns to READY
	pdc.repair_part("legs", 10.0)
	pdc.repair_part("arms", 35.0)
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "READY", "Repaired >=30%% returns count to READY (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text == "PILE BUNKER: READY", "Repaired >=30%% returns state to PILE BUNKER: READY (got '%s')" % ammo_state_label.text)

	# Bind PDC like Main.gd does and re-verify lock/unlock
	hud.bind_part_damage_component(pdc)
	pdc.apply_damage("torso", 75.0)
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "LOCKED (<30%)", "Bound HUD with torso <30%% shows LOCKED (<30%%) (got '%s')" % ammo_count_label.text)
	pdc.repair_part("torso", 10.0)
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "READY", "Bound HUD returns to READY after torso repair (got '%s')" % ammo_count_label.text)

	# 4. Cooldown > 0.0 (including small 0.03s tail) -> shows CD, never READY
	mech.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	for _i in range(45):
		mech.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		await tree.physics_frame
	check.call(pb.get_state() == PileBunkerComponent.STATE_IDLE and pb.get_cooldown_remaining() > 0.5, "Miss dash entered idle cooldown")
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text.begins_with("CD "), "Cooldown > 0.05s shows CD (got '%s')" % ammo_count_label.text)
	check.call(reload_container.visible, "Cooldown bar visible during cooldown")

	var rem: float = pb.get_cooldown_remaining()
	if rem > 0.03:
		pb.step(rem - 0.03)
	check.call(pb.get_cooldown_remaining() > 0.0 and pb.get_cooldown_remaining() <= 0.05, "Cooldown tail is within (0.0, 0.05] (got %.4f)" % pb.get_cooldown_remaining())
	check.call(not pb.is_ready(), "Pile bunker still not ready during 0.03s cooldown tail")
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "CD 0.1s", "Small 0.03s cooldown shows CD 0.1s instead of READY (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text == "PILE BUNKER: CD 0.1s", "Small 0.03s cooldown state shows PILE BUNKER: CD 0.1s (got '%s')" % ammo_state_label.text)
	check.call(reload_container.visible, "Cooldown bar remains visible during 0.03s tail")

	pb.step(0.1)
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "READY", "Cooldown finished -> returns to READY (got '%s')" % ammo_count_label.text)

	# 5. Unusable while idle (grabbed by enemy pile bunker -> pile_ready = false) -> shows DISABLED, never READY
	mech.set_grabbed_by_pile_bunker(grabber)
	var ws_grabbed: Dictionary = mech.get_weapon_status()
	check.call(str(ws_grabbed.get("pile_state", "")) == PileBunkerComponent.STATE_IDLE, "Grabbed mech pile_state remains idle")
	check.call(not bool(ws_grabbed.get("is_integrity_locked", true)), "Grabbed mech is not integrity locked")
	check.call(not bool(ws_grabbed.get("is_ready", true)), "Grabbed mech get_weapon_status() reports is_ready=false")
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "DISABLED", "Grabbed idle mech HUD count shows DISABLED instead of READY (got '%s')" % ammo_count_label.text)
	check.call(ammo_state_label.text == "PILE BUNKER: DISABLED", "Grabbed idle mech HUD state shows PILE BUNKER: DISABLED (got '%s')" % ammo_state_label.text)

	mech.release_from_pile_bunker()
	hud.update_hud(_build_main_hud_data(mech))
	check.call(ammo_count_label.text == "READY", "Released mech returns to READY (got '%s')" % ammo_count_label.text)

	await _cleanup_arena(tree, arena)
