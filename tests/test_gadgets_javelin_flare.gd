extends RefCounted

const COMBAT_HUD_SCENE: PackedScene = preload("res://scenes/ui/CombatHUD.tscn")


func _get_tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


func _make_test_mech(role: String, team: int, pos: Vector3) -> MechBase:
	var m := MechBase.new()
	m.name = "TestMech_%s_%d" % [role, team]
	m.role_id = role
	m.team_id = team
	m.position = pos
	m.add_to_group("lockable_target")
	var ub := Node3D.new()
	ub.name = "UpperBody"
	m.add_child(ub)
	return m


func _get_or_setup_loadout(m: MechBase) -> GadgetLoadoutComponent:
	var existing := m.get_node_or_null("GadgetLoadout") as GadgetLoadoutComponent
	if existing != null:
		return existing
	var gl := GadgetLoadoutComponent.new()
	gl.name = "GadgetLoadout"
	m.add_child(gl)
	gl.setup(m)
	return gl


func test_input_map_and_state(check: Callable) -> void:
	check.call(InputMap.has_action("gadget_flare"), "InputMap has gadget_flare action")
	check.call(InputMap.has_action("gadget_q"), "InputMap has gadget_q action")
	check.call(InputMap.has_action("gadget_e"), "InputMap has gadget_e action")
	check.call(InputMap.has_action("gadget_f"), "InputMap has gadget_f action")

	var state := MechInputState.new()
	state.use_flare = true
	state.use_gadget_q = true
	state.use_gadget_e = true
	state.use_gadget_f = true
	check.call(state.use_flare and state.use_gadget_q and state.use_gadget_e and state.use_gadget_f, "MechInputState exposes gadget flags")


func test_audio_sfx_generation_and_playback(check: Callable) -> void:
	var tree := _get_tree()
	var audio := AudioManager.new()
	tree.root.add_child(audio)

	for key in ["javelin_lock", "javelin_launch", "missile_warning", "flare_launch", "core_alert"]:
		var stream := audio.get_cached_stream(key)
		check.call(stream != null and stream.data.size() > 0, "AudioManager cached non-empty stream: " + key)

	audio.play_javelin_lock(true)
	audio.play_javelin_launch(Vector3(1.0, 2.0, 3.0))
	audio.play_missile_warning()
	audio.play_flare_launch(Vector3(-2.0, 1.0, 0.0))
	audio.play_core_alert()

	var counts := audio.get_play_counts()
	check.call(int(counts.get("javelin_lock", 0)) == 1, "play_javelin_lock incremented count")
	check.call(int(counts.get("javelin_launch", 0)) == 1, "play_javelin_launch incremented count")
	check.call(int(counts.get("missile_warning", 0)) == 1, "play_missile_warning incremented count")
	check.call(int(counts.get("flare_launch", 0)) == 1, "play_flare_launch incremented count")
	check.call(int(counts.get("core_alert", 0)) == 1, "play_core_alert incremented count")

	audio.stop_all()
	audio.queue_free()
	await tree.process_frame


func test_role_loadouts_and_hud_state(check: Callable) -> void:
	var tree := _get_tree()
	var root := Node3D.new()
	tree.root.add_child(root)

	# Assault: Q=Javelin(1), E=Smoke, X=Flare
	var assault := _make_test_mech("assault", 0, Vector3.ZERO)
	root.add_child(assault)
	var assault_gl := _get_or_setup_loadout(assault)

	var assault_slots := assault_gl.get_gadget_hud_state()
	check.call(assault_slots.size() == 3, "Assault has 3 gadget slots (Q, E, X)")
	check.call(str(assault_slots[0]["key"]) == "Q" and int(assault_slots[0]["max_ammo"]) == 1, "Assault Q is Javelin with 1 ammo")
	check.call(str(assault_slots[1]["key"]) == "E" and str(assault_slots[1]["id"]) == "smoke", "Assault E is Smoke")
	check.call(str(assault_slots[2]["key"]) == "X" and str(assault_slots[2]["id"]) == "flare", "Assault X is Flare")
	for slot in assault_slots:
		for req_key in ["key", "name", "ammo", "max_ammo", "cooldown_ratio", "ready", "active", "status_text"]:
			check.call(slot.has(req_key), "HUD slot has required key: " + req_key)

	# Heavy: Q=Javelin(2), E=Self-Repair Kit, X=Flare
	var heavy := _make_test_mech("heavy", 0, Vector3(10.0, 0.0, 0.0))
	root.add_child(heavy)
	var heavy_gl := _get_or_setup_loadout(heavy)

	var heavy_slots := heavy_gl.get_gadget_hud_state()
	check.call(heavy_slots.size() == 3, "Heavy has 3 gadget slots (Q, E, X)")
	check.call(str(heavy_slots[0]["key"]) == "Q" and int(heavy_slots[0]["max_ammo"]) == 2, "Heavy Q is Javelin with 2 ammo")
	check.call(str(heavy_slots[1]["key"]) == "E" and str(heavy_slots[1]["id"]) == "self_repair", "Heavy E is Self-Repair Kit")

	# Verify Heavy self-repair actually heals torso damage
	heavy.apply_part_damage("torso", 50.0)
	var hp_before: float = heavy.get_part_damage_component().get_part_hp("torso")
	var inp := MechInputState.new()
	inp.use_gadget_e = true
	heavy_gl.process_input(inp, 0.05)
	inp.use_gadget_e = false
	for _i in range(20):
		heavy_gl.process_input(inp, 0.1)
	var hp_after: float = heavy.get_part_damage_component().get_part_hp("torso")
	check.call(hp_after > hp_before + 20.0, "Heavy self-repair kit heals damaged AT")

	# Support: Q=Repair Torch, E=Smoke, F=Ammo Pack, X=Flare
	var support := _make_test_mech("support", 0, Vector3(20.0, 0.0, 0.0))
	root.add_child(support)
	var support_gl := _get_or_setup_loadout(support)

	var support_slots := support_gl.get_gadget_hud_state()
	check.call(support_slots.size() == 4, "Support has 4 gadget slots (Q, E, F, X)")
	check.call(str(support_slots[0]["key"]) == "Q" and str(support_slots[0]["id"]) == "repair_torch", "Support Q is Repair Torch")
	check.call(str(support_slots[1]["key"]) == "E" and str(support_slots[1]["id"]) == "smoke", "Support E is Smoke")
	check.call(str(support_slots[2]["key"]) == "F" and str(support_slots[2]["id"]) == "ammo_pack", "Support F is Ammo Pack")
	check.call(str(support_slots[3]["key"]) == "X" and str(support_slots[3]["id"]) == "flare", "Support X is Flare")

	root.queue_free()
	await tree.process_frame


func test_javelin_lock_climb_dive_hit(check: Callable) -> void:
	var tree := _get_tree()
	var root := Node3D.new()
	tree.root.add_child(root)

	var shooter := _make_test_mech("assault", 0, Vector3(0.0, 0.0, 0.0))
	var target := _make_test_mech("heavy", 1, Vector3(0.0, 0.0, -55.0))
	root.add_child(shooter)
	root.add_child(target)

	var pdc := target.get_part_damage_component()
	pdc.configure_max_hp(400.0, 250.0, 200.0, true)
	var hp_before: float = pdc.get_part_hp("torso")

	var gl := _get_or_setup_loadout(shooter)

	var inp := MechInputState.new()
	inp.aim_world_point = target.global_position + Vector3(0.0, 2.0, 0.0)
	inp.has_aim_point = true

	# Passive lock-on over ~1.1 seconds
	for _i in range(22):
		gl.process_input(inp, 0.05)

	var warn := gl.get_missile_warning_state()
	check.call(bool(warn.get("lock_ready", false)), "Javelin achieves passive lock-on after ~1s")
	check.call(warn.get("lock_target", null) == target, "Javelin locked onto enemy target")

	var ev := {"missile": null, "saw_dive": false, "detonated": false}
	gl.javelin_launcher.missile_fired.connect(func(m: JavelinMissile, _t: Node3D) -> void:
		ev["missile"] = m
	)

	inp.use_gadget_q = true
	gl.process_input(inp, 0.05)
	var fired_missile: JavelinMissile = ev["missile"] as JavelinMissile
	check.call(fired_missile != null, "Pressing Q launches JavelinMissile when locked")

	if fired_missile != null:
		fired_missile.phase_changed.connect(func(p: String) -> void:
			if p == "DIVE":
				ev["saw_dive"] = true
		)
		fired_missile.detonated.connect(func(_pos: Vector3, _direct: Node, _affected: Array) -> void:
			ev["detonated"] = true
		)
		var peak_y: float = 0.0
		for _step in range(180):
			if not is_instance_valid(fired_missile) or bool(ev["detonated"]):
				break
			fired_missile.step_flight(0.05)
			if is_instance_valid(fired_missile):
				peak_y = maxf(peak_y, fired_missile.peak_altitude)

		check.call(peak_y >= 12.0, "Javelin climbs high for top-attack arc (peak_y=%.1f)" % peak_y)
		check.call(bool(ev["saw_dive"]), "Javelin transitions into terminal DIVE phase")
		check.call(bool(ev["detonated"]), "Javelin reaches target and detonates")

	var hp_after: float = pdc.get_part_hp("torso")
	check.call(hp_after < hp_before - 100.0, "Top-attack Javelin deals heavy torso damage (before=%.1f, after=%.1f)" % [hp_before, hp_after])

	root.queue_free()
	await tree.process_frame


func test_flare_decoy_diverts_javelin(check: Callable) -> void:
	var tree := _get_tree()
	var root := Node3D.new()
	tree.root.add_child(root)

	var shooter := _make_test_mech("assault", 0, Vector3(0.0, 0.0, 0.0))
	var target := _make_test_mech("assault", 1, Vector3(0.0, 0.0, -50.0))
	root.add_child(shooter)
	root.add_child(target)

	var pdc := target.get_part_damage_component()
	pdc.configure_max_hp(300.0, 200.0, 180.0, true)
	var hp_before: float = pdc.get_part_hp("torso")

	var shooter_gl := _get_or_setup_loadout(shooter)
	var target_gl := _get_or_setup_loadout(target)

	# Lock & launch from shooter
	var s_inp := MechInputState.new()
	s_inp.aim_world_point = target.global_position + Vector3(0.0, 2.0, 0.0)
	s_inp.has_aim_point = true
	for _i in range(22):
		shooter_gl.process_input(s_inp, 0.05)

	var ev := {"missile": null, "diverted": false, "detonated": false}
	shooter_gl.javelin_launcher.missile_fired.connect(func(m: JavelinMissile, _t: Node3D) -> void:
		ev["missile"] = m
	)
	s_inp.use_gadget_q = true
	shooter_gl.process_input(s_inp, 0.05)
	var fired_missile: JavelinMissile = ev["missile"] as JavelinMissile
	check.call(fired_missile != null, "Missile launched at enemy AT")

	# Verify target receives incoming missile warning
	var t_inp := MechInputState.new()
	target_gl.process_input(t_inp, 0.05)
	var target_warn := target_gl.get_missile_warning_state()
	check.call(bool(target_warn.get("incoming_missile", false)), "Target receives incoming missile warning")

	# Target deploys flares with [X]
	t_inp.use_flare = true
	target_gl.process_input(t_inp, 0.05)
	var flares := tree.get_nodes_in_group("flare_decoy")
	check.call(flares.size() >= 4, "FlareDispenser spawns multiple flares in flare_decoy group")

	# Step flares out away from mech, then step missile
	if fired_missile != null:
		fired_missile.diverted_to_flare.connect(func(_f: Node3D) -> void:
			ev["diverted"] = true
		)
		fired_missile.detonated.connect(func(_pos: Vector3, _direct: Node, _affected: Array) -> void:
			ev["detonated"] = true
		)
		for _step in range(180):
			for f in tree.get_nodes_in_group("flare_decoy"):
				if is_instance_valid(f) and f.has_method("step_flare"):
					f.call("step_flare", 0.05)
			if is_instance_valid(fired_missile) and not bool(ev["detonated"]):
				fired_missile.step_flight(0.05)
			else:
				break

	check.call(bool(ev["diverted"]), "Incoming Javelin is diverted by deployed flare decoys")
	check.call(bool(ev["detonated"]), "Diverted Javelin detonates on flare decoy")
	var hp_after: float = pdc.get_part_hp("torso")
	check.call(is_equal_approx(hp_after, hp_before), "Target takes zero damage after flare diversion (before=%.1f, after=%.1f)" % [hp_before, hp_after])

	# Cleanup any remaining flares
	for f in tree.get_nodes_in_group("flare_decoy"):
		if is_instance_valid(f):
			f.queue_free()
	root.queue_free()
	await tree.process_frame


func test_combat_hud_hotbar_and_warnings(check: Callable) -> void:
	var tree := _get_tree()
	var hud := COMBAT_HUD_SCENE.instantiate() as CombatHUD
	tree.root.add_child(hud)
	await tree.process_frame

	var sample_slots: Array = [
		{"key": "Q", "id": "javelin", "name": "JAVELIN", "ammo": 1, "max_ammo": 1, "cooldown_ratio": 0.0, "ready": true, "active": true, "status_text": "LOCKED"},
		{"key": "E", "id": "smoke", "name": "SMOKE", "ammo": 3, "max_ammo": 3, "cooldown_ratio": 0.0, "ready": true, "active": false, "status_text": "READY"},
		{"key": "X", "id": "flare", "name": "FLARE", "ammo": 3, "max_ammo": 3, "cooldown_ratio": 0.0, "ready": true, "active": false, "status_text": "READY"},
	]
	hud.update_gadget_hotbar(sample_slots)
	check.call(hud.get_gadget_hotbar_slot_count() == 3, "CombatHUD renders 3 gadget hotbar slots")

	hud.update_missile_warning({
		"has_javelin": true,
		"lock_progress": 1.0,
		"lock_ready": true,
		"lock_target_name": "ENEMY TURRET",
		"incoming_missile": true,
		"incoming_distance": 38.0,
		"feedback_message": "JAVELIN: LOCKED",
	})
	check.call(hud.is_javelin_lock_visible(), "CombatHUD shows Javelin lock-on indicator")
	check.call(hud.is_missile_warning_visible(), "CombatHUD shows MISSILE INCOMING warning banner")

	hud.update_missile_warning({
		"has_javelin": true,
		"lock_progress": 0.0,
		"lock_ready": false,
		"incoming_missile": false,
		"incoming_distance": 0.0,
		"feedback_message": "",
	})
	check.call(not hud.is_javelin_lock_visible(), "CombatHUD hides Javelin lock-on when lock lost")
	check.call(not hud.is_missile_warning_visible(), "CombatHUD hides MISSILE INCOMING warning when clear")

	hud.queue_free()
	await tree.process_frame
