extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const ASSAULT_PRESET_PATH := "res://data/mechs/assault_preset.tres"
const HEAVY_PRESET_PATH := "res://data/mechs/heavy_preset.tres"
const SUPPORT_PRESET_PATH := "res://data/mechs/support_preset.tres"
const RECON_PRESET_PATH := "res://data/mechs/recon_preset.tres"
const PILE_BUNKER_WEAPON_PATH := "res://data/weapons/pile_bunker.tres"
const PILE_BUNKER_PART_PATH := "res://data/parts/weapon_pile_bunker.tres"
const TURRET_SCENE_PATH := "res://scenes/battlefield/DefenseTurret.tscn"
const CORE_SCENE_PATH := "res://scenes/battlefield/BaseCore.tscn"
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
	scene_path: String,
	preset_path: String,
	team_id: int,
	pos: Vector3,
	weapon_override: WeaponData = null
) -> MechBase:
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


func _find_shatter_vfx(root: Node) -> PileBunkerExplosionVFX:
	if root == null or not is_instance_valid(root):
		return null
	if root is PileBunkerExplosionVFX:
		return root as PileBunkerExplosionVFX
	for child in root.get_children():
		var found := _find_shatter_vfx(child)
		if found != null:
			return found
	return null


func _has_any_visible_mech_mesh(mech: Node) -> bool:
	for body_name in ["LowerBody", "UpperBody"]:
		var body_node := mech.get_node_or_null(body_name)
		if body_node == null:
			continue
		if _subtree_has_visible_mesh(body_node):
			return true
	return false


func _subtree_has_visible_mesh(node: Node) -> bool:
	if node is Node3D and not (node as Node3D).visible:
		return false
	if node is MeshInstance3D:
		return (node as MeshInstance3D).visible
	for child in node.get_children():
		if _subtree_has_visible_mesh(child):
			return true
	return false


func _measure_wav_peak(wav: AudioStreamWAV) -> float:
	var pcm: PackedByteArray = wav.data
	var sample_count: int = pcm.size() / 2
	var max_abs := 0.0
	for i in range(sample_count):
		var s := absf(float(pcm.decode_s16(i * 2)) / 32767.0)
		if s > max_abs:
			max_abs = s
	return max_abs


func test_pile_bunker_data_and_loadout_eligibility(check: Callable) -> void:
	var weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData
	check.call(weapon != null, "pile_bunker.tres loads as WeaponData")
	if weapon != null:
		check.call(weapon.is_valid(), "pile_bunker WeaponData.is_valid() is true")
		check.call(weapon.weapon_id == "pile_bunker", "pile_bunker weapon_id == 'pile_bunker'")
		check.call(weapon.damage >= 200.0, "pile_bunker damage >= 200 (got %.1f)" % weapon.damage)

	var part := ResourceLoader.load(PILE_BUNKER_PART_PATH) as ATPartData
	check.call(part != null, "weapon_pile_bunker.tres loads as ATPartData")
	if part != null:
		check.call(part.model_path == "res://assets/models/at/weapon_pile_bunker.glb", "ATPartData points to weapon_pile_bunker.glb")

	check.call(ATAssembler.WEAPON_ID_TO_PART_PATH.has("pile_bunker"), "ATAssembler registers pile_bunker in WEAPON_ID_TO_PART_PATH")

	var tree := Engine.get_main_loop() as SceneTree
	var ui := LoadoutSelectUI.new()
	tree.root.add_child(ui)
	await tree.process_frame

	# Load real MechPresetData resources (creating a MechPresetData for recon if no .tres exists)
	var presets: Array = []
	for path in [ASSAULT_PRESET_PATH, RECON_PRESET_PATH, SUPPORT_PRESET_PATH, HEAVY_PRESET_PATH]:
		if ResourceLoader.exists(path):
			var p := ResourceLoader.load(path)
			if p != null:
				presets.append(p)
	var has_recon := false
	for p in presets:
		if p is Object and str((p as Object).get("role_id")).to_lower() == "recon":
			has_recon = true
			break
	if not has_recon:
		var recon_preset := MechPresetData.new()
		recon_preset.role_id = "recon"
		recon_preset.display_name = "偵察AT (RECON)"
		recon_preset.chassis_type = "biped_reverse"
		recon_preset.primary_weapon_paths = ["res://data/weapons/heavy_mg.tres"]
		recon_preset.default_weapon_path = "res://data/weapons/heavy_mg.tres"
		presets.append(recon_preset)
	ui.set_presets(presets)

	for biped_role in ["assault", "recon", "support"]:
		ui.select_role(biped_role)
		ui.select_weapon("pile_bunker")
		var selected_w: String = str(ui.get("_selected_weapon_id"))
		check.call(selected_w == "pile_bunker", "pile_bunker is selectable for biped role '%s' (got '%s')" % [biped_role, selected_w])

	ui.select_role("heavy")
	ui.select_weapon("pile_bunker")
	var heavy_selected: String = str(ui.get("_selected_weapon_id"))
	check.call(heavy_selected != "pile_bunker", "pile_bunker is NOT selectable for heavy quad tank role (got '%s')" % heavy_selected)

	ui.queue_free()
	await tree.process_frame


func test_pile_bunker_dash_miss_cooldown_and_part_penalties(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerDashMissArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var mech := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	await tree.physics_frame

	check.call(mech != null and mech.has_pile_bunker(), "BipedRollerMech equips pile_bunker")
	var pb: PileBunkerComponent = mech.get_pile_bunker_component()
	check.call(pb != null and pb.is_ready(), "PileBunkerComponent starts ready")
	if pb == null:
		await _cleanup_arena(tree, arena)
		return

	var miss_count := [0]
	pb.dash_missed.connect(func() -> void:
		miss_count[0] += 1
	)

	var normal_speed: float = pb.get_effective_dash_speed()
	var start_z: float = mech.global_position.z

	# Single click triggers dash forward along -Z
	mech.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	check.call(pb.get_state() == PileBunkerComponent.STATE_DASHING, "fire_pressed enters STATE_DASHING (got %s)" % pb.get_state())
	check.call(mech.is_pile_bunker_busy(), "Mech reports is_pile_bunker_busy() during dash")

	# Step through dash (0.35s) + miss recovery (0.25s) = 0.60s -> run 45 frames (0.75s)
	var saw_miss_recovery := false
	for _i in range(45):
		mech.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		if pb.get_state() == PileBunkerComponent.STATE_MISS_RECOVERY:
			saw_miss_recovery = true
		await tree.physics_frame

	var forward_dist: float = start_z - mech.global_position.z
	check.call(forward_dist >= 3.0, "Pile bunker dash moves mech forward significantly (dist=%.2fm)" % forward_dist)
	check.call(miss_count[0] == 1, "Missing dash emits dash_missed once (got %d)" % miss_count[0])
	check.call(saw_miss_recovery, "Missing dash passes through STATE_MISS_RECOVERY")
	check.call(pb.get_state() == PileBunkerComponent.STATE_IDLE, "Returns to STATE_IDLE after miss recovery (got %s)" % pb.get_state())
	check.call(pb.get_cooldown_remaining() > 1.0 and pb.get_cooldown_remaining() <= pb.miss_cooldown + 0.05, "Miss enters ~1.8s cooldown (rem=%.2f, max=%.2f)" % [pb.get_cooldown_remaining(), pb.get_cooldown_max()])
	check.call(is_equal_approx(pb.get_cooldown_max(), pb.miss_cooldown), "Cooldown max equals miss_cooldown (%.2f)" % pb.get_cooldown_max())

	# Broken legs reduce dash speed
	mech.apply_part_damage("legs", 9999.0)
	var broken_leg_speed: float = pb.get_effective_dash_speed()
	check.call(broken_leg_speed < normal_speed, "Broken legs reduce effective dash speed (normal=%.2f, broken=%.2f)" % [normal_speed, broken_leg_speed])

	# Broken arms increase cooldown
	var normal_cd: float = pb.get_effective_cooldown(pb.miss_cooldown)
	mech.apply_part_damage("arms", 9999.0)
	var broken_arm_cd: float = pb.get_effective_cooldown(pb.miss_cooldown)
	check.call(broken_arm_cd > normal_cd, "Broken arms increase effective cooldown (normal=%.2f, broken=%.2f)" % [normal_cd, broken_arm_cd])

	await _cleanup_arena(tree, arena)


func _run_grab_shatter_scenario(
	check: Callable,
	target_scene_path: String,
	target_preset_path: String,
	label: String
) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerGrab_%s" % label)
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var attacker := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var victim := _spawn_mech(arena, target_scene_path, target_preset_path, 1, Vector3(0.0, 0.1, -4.5))
	await tree.physics_frame

	# Give victim huge HP to verify guaranteed instant destruction regardless of HP
	var victim_pdc: PartDamageComponent = victim.get_part_damage_component()
	victim_pdc.configure_max_hp(5000.0, 2000.0, 2000.0, true)

	var pb: PileBunkerComponent = attacker.get_pile_bunker_component()
	var states_seen: Array[String] = []
	var ev := {"grab": 0, "charge": 0, "impact": 0, "shatter_flag": false, "finished": 0, "hit_flag": false}
	pb.grab_started.connect(func(_t: Node3D) -> void:
		ev["grab"] = int(ev["grab"]) + 1
	)
	pb.charge_started.connect(func(_t: Node3D) -> void:
		ev["charge"] = int(ev["charge"]) + 1
	)
	pb.strike_impacted.connect(func(_t: Node3D, _pos: Vector3, is_shatter: bool) -> void:
		ev["impact"] = int(ev["impact"]) + 1
		ev["shatter_flag"] = is_shatter
	)
	pb.sequence_finished.connect(func(hit_target: bool) -> void:
		ev["finished"] = int(ev["finished"]) + 1
		ev["hit_flag"] = hit_target
	)

	attacker.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	var victim_immobilized_during_grab := false
	var exec_start_time := -1.0
	var exec_end_time := -1.0
	var elapsed := 0.0

	for _i in range(160):
		elapsed += DT
		attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		# Victim tries to run away sideways every tick
		victim.apply_input(_make_input(false, Vector2(1.0, 1.0), 0.0), DT)

		var st: String = pb.get_state()
		if not states_seen.has(st):
			states_seen.append(st)
		if st == PileBunkerComponent.STATE_GRABBING and exec_start_time < 0.0:
			exec_start_time = elapsed
		if st == PileBunkerComponent.STATE_GRABBING or st == PileBunkerComponent.STATE_CHARGING:
			if victim.is_grabbed_by_pile_bunker() and victim.velocity.length() < 0.5:
				victim_immobilized_during_grab = true
		if int(ev["finished"]) > 0 and exec_end_time < 0.0:
			exec_end_time = elapsed
			break
		await tree.physics_frame

	check.call(int(ev["grab"]) == 1, "[%s] grab_started emitted" % label)
	check.call(int(ev["charge"]) == 1, "[%s] charge_started emitted" % label)
	check.call(int(ev["impact"]) == 1 and bool(ev["shatter_flag"]), "[%s] strike_impacted emitted with is_shatter=true" % label)
	check.call(int(ev["finished"]) == 1 and bool(ev["hit_flag"]), "[%s] sequence_finished emitted with hit_target=true" % label)
	check.call(states_seen.has(PileBunkerComponent.STATE_GRABBING), "[%s] transitioned through STATE_GRABBING" % label)
	check.call(states_seen.has(PileBunkerComponent.STATE_CHARGING), "[%s] transitioned through STATE_CHARGING" % label)
	check.call(states_seen.has(PileBunkerComponent.STATE_STRIKING), "[%s] transitioned through STATE_STRIKING" % label)
	check.call(states_seen.has(PileBunkerComponent.STATE_RECOVERING), "[%s] transitioned through STATE_RECOVERING" % label)
	check.call(victim_immobilized_during_grab, "[%s] victim was immobilized during grab/charge" % label)

	if exec_start_time >= 0.0 and exec_end_time >= 0.0:
		var exec_dur: float = exec_end_time - exec_start_time
		check.call(exec_dur >= 1.15 and exec_dur <= 1.75, "[%s] execution sequence duration ~1.4s (got %.2fs)" % [label, exec_dur])

	check.call(victim_pdc.is_destroyed(), "[%s] victim guaranteed destroyed despite 5000 HP" % label)
	check.call(victim.is_shattered(), "[%s] victim marked is_shattered()" % label)
	check.call(not _has_any_visible_mech_mesh(victim), "[%s] shattered victim visual meshes are hidden" % label)

	var vfx: PileBunkerExplosionVFX = _find_shatter_vfx(arena)
	if vfx == null:
		vfx = _find_shatter_vfx(tree.root)
	check.call(vfx != null, "[%s] PileBunkerExplosionVFX spawned on shatter kill" % label)
	if vfx != null:
		check.call(vfx.get_debris_count() >= 12, "[%s] PileBunkerExplosionVFX spawned debris shards (count=%d)" % [label, vfx.get_debris_count()])

	await _cleanup_arena(tree, arena)


func test_pile_bunker_grab_and_guaranteed_shatter_kill_biped_and_quad(check: Callable) -> void:
	await _run_grab_shatter_scenario(check, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, "Biped")
	await _run_grab_shatter_scenario(check, QUAD_SCENE_PATH, HEAVY_PRESET_PATH, "QuadTank")


func test_pile_bunker_interrupted_on_attacker_death_releases_victim(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerInterruptArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	var attacker := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var victim := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.1, -4.5))
	await tree.physics_frame

	var pb: PileBunkerComponent = attacker.get_pile_bunker_component()
	var ev := {"aborted": 0, "reason": "", "impacted": 0}
	pb.sequence_aborted.connect(func(reason: String) -> void:
		ev["aborted"] = int(ev["aborted"]) + 1
		ev["reason"] = reason
	)
	pb.strike_impacted.connect(func(_t: Node3D, _pos: Vector3, _s: bool) -> void:
		ev["impacted"] = int(ev["impacted"]) + 1
	)

	# Trigger dash and advance until CHARGING (before strike impact)
	attacker.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	var reached_charge := false
	for _i in range(60):
		attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		victim.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		if pb.get_state() == PileBunkerComponent.STATE_CHARGING:
			reached_charge = true
			break
		await tree.physics_frame

	check.call(reached_charge, "Attacker reached STATE_CHARGING before interruption")
	check.call(victim.is_grabbed_by_pile_bunker(), "Victim is grabbed during STATE_CHARGING")
	check.call(int(ev["impacted"]) == 0, "Strike has not impacted yet before attacker death")

	# Deal lethal damage to attacker's torso during charge animation
	attacker.apply_part_damage("torso", 9999.0)
	attacker.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
	await tree.physics_frame

	check.call(attacker.get_part_damage_component().is_destroyed(), "Attacker is destroyed by lethal torso damage during charge")
	check.call(int(ev["aborted"]) >= 1, "PileBunkerComponent emitted sequence_aborted on attacker death (reason=%s)" % str(ev["reason"]))
	check.call(pb.get_state() == PileBunkerComponent.STATE_IDLE, "PileBunkerComponent returned to STATE_IDLE after abort")
	check.call(int(ev["impacted"]) == 0, "Strike impact did NOT occur after attacker died")
	check.call(not victim.is_grabbed_by_pile_bunker(), "Grabbed enemy AT is released immediately on attacker death")
	check.call(not victim.get_part_damage_component().is_destroyed(), "Released enemy AT stays ALIVE")
	check.call(not victim.is_shattered(), "Released enemy AT is NOT shattered")
	check.call(victim.get_part_damage_component().get_part_hp("torso") > 0.0, "Released enemy AT retains positive torso HP")

	# Verify victim can move freely again after release
	var pos_after_release: Vector3 = victim.global_position
	for _i in range(25):
		victim.apply_input(_make_input(false, Vector2(0.0, 1.0), 0.0), DT)
		await tree.physics_frame
	check.call(victim.global_position.distance_to(pos_after_release) > 0.5, "Released enemy AT regains mobility")

	await _cleanup_arena(tree, arena)


func test_pile_bunker_structure_targets_direct_damage_no_grab(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	# 1. DefenseTurret
	var arena_t := _create_arena(tree, "PileBunkerTurretArena")
	var att_t := _spawn_mech(arena_t, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var turret_packed := ResourceLoader.load(TURRET_SCENE_PATH) as PackedScene
	var turret := turret_packed.instantiate() as DefenseTurret
	turret.team_id = 1
	turret.max_hp = 280.0
	arena_t.add_child(turret)
	turret.global_position = Vector3(0.0, 0.0, -4.5)
	await tree.physics_frame

	var pb_t := att_t.get_pile_bunker_component()
	var turret_grabbed := [false]
	pb_t.grab_started.connect(func(_n: Node3D) -> void:
		turret_grabbed[0] = true
	)
	var turret_hp_before: float = turret.current_hp
	att_t.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	for _i in range(30):
		att_t.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		await tree.physics_frame
	var turret_dealt: float = turret_hp_before - turret.current_hp
	check.call(not bool(turret_grabbed[0]), "Dashing into DefenseTurret does NOT enter grab sequence")
	check.call(turret_dealt >= 200.0, "Dashing into DefenseTurret deals direct high damage ~220 (dealt=%.1f)" % turret_dealt)
	await _cleanup_arena(tree, arena_t)

	# 2. DestructibleBarricade
	var arena_b := _create_arena(tree, "PileBunkerBarricadeArena")
	var att_b := _spawn_mech(arena_b, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var bar := DestructibleBarricade.new()
	bar.max_hp = 200.0
	var bcol := CollisionShape3D.new()
	var bbox := BoxShape3D.new()
	bbox.size = Vector3(4.0, 1.8, 1.4)
	bcol.shape = bbox
	bar.add_child(bcol)
	arena_b.add_child(bar)
	bar.global_position = Vector3(0.0, 0.9, -4.5)
	await tree.physics_frame

	var pb_b := att_b.get_pile_bunker_component()
	var bar_grabbed := [false]
	pb_b.grab_started.connect(func(_n: Node3D) -> void:
		bar_grabbed[0] = true
	)
	att_b.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	for _i in range(30):
		att_b.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		await tree.physics_frame
	check.call(not bool(bar_grabbed[0]), "Dashing into DestructibleBarricade does NOT enter grab sequence")
	check.call(bar.is_destroyed, "Dashing into 200 HP DestructibleBarricade destroys it with ~220 damage (hp=%.1f)" % bar.current_hp)
	await _cleanup_arena(tree, arena_b)

	# 3. BaseCore
	var arena_c := _create_arena(tree, "PileBunkerBaseCoreArena")
	var att_c := _spawn_mech(arena_c, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 0.0), pb_weapon)
	var core_packed := ResourceLoader.load(CORE_SCENE_PATH) as PackedScene
	var core := core_packed.instantiate() as BaseCore
	core.team_id = 1
	core.max_hp = 2000.0
	core.set_damage_multiplier(1.0)
	arena_c.add_child(core)
	core.global_position = Vector3(0.0, 0.0, -5.0)
	await tree.physics_frame

	var pb_c := att_c.get_pile_bunker_component()
	var core_grabbed := [false]
	pb_c.grab_started.connect(func(_n: Node3D) -> void:
		core_grabbed[0] = true
	)
	var core_hp_before: float = core.current_hp
	att_c.apply_input(_make_input(true, Vector2.ZERO, 0.0), DT)
	for _i in range(35):
		att_c.apply_input(_make_input(false, Vector2.ZERO, 0.0), DT)
		await tree.physics_frame
	var core_dealt: float = core_hp_before - core.current_hp
	check.call(not bool(core_grabbed[0]), "Dashing into BaseCore does NOT enter grab sequence")
	check.call(core_dealt >= 200.0, "Dashing into BaseCore deals direct high damage ~220 (dealt=%.1f)" % core_dealt)
	await _cleanup_arena(tree, arena_c)


func test_pile_bunker_ai_behavior_and_squad_5v5_roster(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var arena := _create_arena(tree, "PileBunkerAIRosterArena")
	var pb_weapon := ResourceLoader.load(PILE_BUNKER_WEAPON_PATH) as WeaponData

	# 1. AI with pile_bunker aggressively closes distance and triggers dash
	var ai_mech := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 0, Vector3(0.0, 0.1, 20.0), pb_weapon)
	var target_mech := _spawn_mech(arena, BIPED_SCENE_PATH, ASSAULT_PRESET_PATH, 1, Vector3(0.0, 0.1, 0.0))
	await tree.physics_frame

	var ai_ctrl := MechAIController.new()
	ai_ctrl.auto_step_in_physics = false
	ai_ctrl.decision_interval = 0.05
	ai_ctrl.aim_inaccuracy_deg = 0.0
	ai_ctrl.bind_mech(ai_mech, "assault", "ALLY-PB")
	arena.add_child(ai_ctrl)

	var bb := AIBlackboard.new()
	bb.team_id = 0
	bb.friendly_mechs = [ai_mech]
	bb.enemy_mechs = [target_mech]

	var start_dist: float = ai_mech.global_position.distance_to(target_mech.global_position)
	var min_dist: float = start_dist
	var triggered_dash := false

	for _i in range(120):
		var inp: MechInputState = ai_ctrl.step_ai(0.05, bb, true)
		var d: float = ai_mech.global_position.distance_to(target_mech.global_position)
		min_dist = minf(min_dist, d)
		if inp.fire_pressed or ai_mech.is_pile_bunker_busy():
			triggered_dash = true
			break
		await tree.physics_frame

	check.call(min_dist < 11.5, "Pile Bunker AI aggressively closes distance below dash range (start=%.1fm, min=%.1fm)" % [start_dist, min_dist])
	check.call(triggered_dash, "Pile Bunker AI triggers dash when within range and facing target")

	# 2. SquadRosterManager spawns 1 pile bunker AI per team
	var mm := MatchManager.new()
	arena.add_child(mm)
	var f_core := BaseCore.new()
	f_core.team_id = 0
	arena.add_child(f_core)
	var e_core := BaseCore.new()
	e_core.team_id = 1
	arena.add_child(e_core)
	mm.setup_match([], f_core, e_core, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 90)), Transform3D(Basis.IDENTITY, Vector3(0, 0.5, -90)))

	var mech_parent := Node3D.new()
	arena.add_child(mech_parent)

	var roster := SquadRosterManager.new()
	arena.add_child(roster)
	roster.setup_squads(mech_parent, mm)
	await tree.process_frame

	var friendly_pb_count := 0
	for m in roster.get_team_mechs(0, true):
		if m.has_method("has_pile_bunker") and bool(m.call("has_pile_bunker")):
			friendly_pb_count += 1
	var enemy_pb_count := 0
	for m in roster.get_team_mechs(1, true):
		if m.has_method("has_pile_bunker") and bool(m.call("has_pile_bunker")):
			enemy_pb_count += 1

	check.call(friendly_pb_count == 1, "SquadRosterManager spawns exactly 1 friendly pile bunker AI (got %d)" % friendly_pb_count)
	check.call(enemy_pb_count == 1, "SquadRosterManager spawns exactly 1 enemy pile bunker AI (got %d)" % enemy_pb_count)

	roster.clear_squads()
	await _cleanup_arena(tree, arena)


func test_pile_bunker_procedural_sfx_generation_and_audio_manager(check: Callable) -> void:
	var sfx_streams := {
		"dash": ProceduralSfxFactory.create_pile_bunker_dash(),
		"grab": ProceduralSfxFactory.create_pile_bunker_grab(),
		"charge": ProceduralSfxFactory.create_pile_bunker_charge(),
		"impact": ProceduralSfxFactory.create_pile_bunker_impact(),
		"shatter": ProceduralSfxFactory.create_pile_bunker_shatter(),
	}

	for key in sfx_streams.keys():
		var wav: AudioStreamWAV = sfx_streams[key] as AudioStreamWAV
		check.call(wav != null and wav.data.size() > 0, "ProceduralSfxFactory generated non-empty WAV for pile_bunker_%s" % key)
		if wav != null and wav.data.size() > 0:
			var peak := _measure_wav_peak(wav)
			check.call(peak > 0.05 and peak <= ProceduralSfxFactory.MAX_AMPLITUDE + 0.02, "pile_bunker_%s peak amplitude in audible safe range (%.3f)" % [key, peak])

	var tree := Engine.get_main_loop() as SceneTree
	var audio := AudioManager.new()
	tree.root.add_child(audio)
	await tree.process_frame

	var event_names: Array[String] = ["dash", "grab", "charge", "impact", "shatter"]
	for event_name: String in event_names:
		var cache_key: String = "pile_bunker_" + event_name
		var cached: AudioStreamWAV = audio.get_cached_stream(cache_key)
		check.call(cached != null and cached.data.size() > 0, "AudioManager cached %s" % cache_key)
		var played: bool = audio.play_pile_bunker_sfx(event_name, Vector3(0.0, 1.0, -3.0))
		check.call(played, "AudioManager.play_pile_bunker_sfx('%s') returned true" % event_name)

	var counts: Dictionary = audio.get_play_counts()
	for event_name: String in event_names:
		var cache_key: String = "pile_bunker_" + event_name
		check.call(int(counts.get(cache_key, 0)) >= 1, "AudioManager play count incremented for %s" % cache_key)

	audio.stop_all()
	audio.queue_free()
	await tree.process_frame
