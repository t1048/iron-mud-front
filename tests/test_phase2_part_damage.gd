extends RefCounted

const SPARKS_VFX_PATH := "res://scenes/vfx/DamageSparksVFX.tscn"
const SMOKE_VFX_PATH := "res://scenes/vfx/DamageSmokeVFX.tscn"


func test_initial_state_and_default_multipliers(check: Callable) -> void:
	var comp := PartDamageComponent.new()
	check.call(is_equal_approx(comp.get_part_hp("torso"), 100.0), "Torso starts at 100 HP")
	check.call(is_equal_approx(comp.get_part_hp("legs"), 80.0), "Legs start at 80 HP")
	check.call(is_equal_approx(comp.get_part_hp("arms"), 70.0), "Arms start at 70 HP")
	check.call(not comp.is_part_broken("torso"), "Torso not broken initially")
	check.call(not comp.is_part_broken("legs"), "Legs not broken initially")
	check.call(not comp.is_part_broken("arms"), "Arms not broken initially")
	check.call(not comp.is_destroyed(), "Mech not destroyed initially")
	check.call(not comp.has_any_damage(), "No damage initially")

	check.call(is_equal_approx(comp.get_move_speed_multiplier(), 1.0), "Default move speed multiplier == 1.0")
	check.call(is_equal_approx(comp.get_turn_speed_multiplier(), 1.0), "Default turn speed multiplier == 1.0")
	check.call(is_equal_approx(comp.get_drift_control_multiplier(), 1.0), "Default drift control multiplier == 1.0")
	check.call(is_equal_approx(comp.get_spread_multiplier(), 1.0), "Default spread multiplier == 1.0")
	check.call(is_equal_approx(comp.get_reload_time_multiplier(), 1.0), "Default reload time multiplier == 1.0")
	check.call(is_equal_approx(comp.get_aim_speed_multiplier(), 1.0), "Default aim speed multiplier == 1.0")
	comp.free()


func test_legs_damage_and_broken_penalties(check: Callable) -> void:
	var comp := PartDamageComponent.new()
	var damaged_events: Array[Dictionary] = []
	var broken_parts: Array[String] = []
	var destroyed_count := [0]

	comp.part_damaged.connect(func(part_name: String, amount: float, cur_hp: float, max_hp: float) -> void:
		damaged_events.append({
			"part": part_name,
			"amount": amount,
			"current_hp": cur_hp,
			"max_hp": max_hp,
		})
	)
	comp.part_broken.connect(func(part_name: String) -> void:
		broken_parts.append(part_name)
	)
	comp.mech_destroyed.connect(func() -> void:
		destroyed_count[0] += 1
	)

	var applied1: float = comp.apply_damage("legs", 30.0)
	check.call(is_equal_approx(applied1, 30.0), "Applied 30 damage to legs")
	check.call(is_equal_approx(comp.get_part_hp("legs"), 50.0), "Legs HP reduced to 50")
	check.call(not comp.is_part_broken("legs"), "Legs not broken above 0 HP")
	check.call(is_equal_approx(comp.get_move_speed_multiplier(), 1.0), "Move speed unchanged while legs intact")

	# Break legs with overkill damage
	var applied2: float = comp.apply_damage("legs", 999.0)
	check.call(is_equal_approx(applied2, 50.0), "Overkill damage clamped to remaining HP (50)")
	check.call(is_equal_approx(comp.get_part_hp("legs"), 0.0), "Legs HP clamped to 0")
	check.call(comp.is_part_broken("legs"), "Legs marked broken at 0 HP")
	check.call(not comp.is_destroyed(), "Broken legs do not destroy mech")
	check.call(destroyed_count[0] == 0, "mech_destroyed not emitted when legs break")
	check.call(broken_parts == ["legs"], "part_broken emitted once for legs")
	check.call(damaged_events.size() == 2, "part_damaged emitted twice")

	# Severe penalty, not hard-lock (> 0 and < 1)
	check.call(
		comp.get_move_speed_multiplier() > 0.0 and comp.get_move_speed_multiplier() < 1.0,
		"Broken legs reduce move speed multiplier without hard-lock (got %.2f)" % comp.get_move_speed_multiplier()
	)
	check.call(
		comp.get_turn_speed_multiplier() > 0.0 and comp.get_turn_speed_multiplier() < 1.0,
		"Broken legs reduce turn speed multiplier without hard-lock (got %.2f)" % comp.get_turn_speed_multiplier()
	)
	check.call(
		comp.get_drift_control_multiplier() > 0.0 and comp.get_drift_control_multiplier() < 1.0,
		"Broken legs reduce drift control multiplier without hard-lock (got %.2f)" % comp.get_drift_control_multiplier()
	)
	# Arms multipliers remain unaffected
	check.call(is_equal_approx(comp.get_spread_multiplier(), 1.0), "Spread multiplier unaffected by broken legs")
	check.call(is_equal_approx(comp.get_reload_time_multiplier(), 1.0), "Reload multiplier unaffected by broken legs")
	check.call(is_equal_approx(comp.get_aim_speed_multiplier(), 1.0), "Aim speed multiplier unaffected by broken legs")
	comp.free()


func test_arms_damage_and_broken_penalties(check: Callable) -> void:
	var comp := PartDamageComponent.new()
	var broken_parts: Array[String] = []
	comp.part_broken.connect(func(part_name: String) -> void:
		broken_parts.append(part_name)
	)

	comp.apply_damage("arms", 70.0)
	check.call(comp.is_part_broken("arms"), "Arms broken at 0 HP")
	check.call(not comp.is_destroyed(), "Broken arms do not destroy mech")
	check.call(broken_parts == ["arms"], "part_broken emitted once for arms")

	check.call(
		comp.get_spread_multiplier() > 1.0,
		"Broken arms worsen spread multiplier > 1.0 (got %.2f)" % comp.get_spread_multiplier()
	)
	check.call(
		comp.get_reload_time_multiplier() > 1.0,
		"Broken arms extend reload time multiplier > 1.0 (got %.2f)" % comp.get_reload_time_multiplier()
	)
	check.call(
		comp.get_aim_speed_multiplier() > 0.0 and comp.get_aim_speed_multiplier() < 1.0,
		"Broken arms slow aim speed without hard-lock (got %.2f)" % comp.get_aim_speed_multiplier()
	)
	# Legs multipliers remain unaffected
	check.call(is_equal_approx(comp.get_move_speed_multiplier(), 1.0), "Move speed unaffected by broken arms")
	comp.free()


func test_torso_zero_triggers_mech_destroyed(check: Callable) -> void:
	var comp := PartDamageComponent.new()
	var broken_parts: Array[String] = []
	var destroyed_count := [0]

	comp.part_broken.connect(func(part_name: String) -> void:
		broken_parts.append(part_name)
	)
	comp.mech_destroyed.connect(func() -> void:
		destroyed_count[0] += 1
	)

	comp.apply_damage("torso", 100.0)
	check.call(comp.is_part_broken("torso"), "Torso broken at 0 HP")
	check.call(comp.is_destroyed(), "Torso reaching 0 destroys mech")
	check.call(destroyed_count[0] == 1, "mech_destroyed emitted once")
	check.call(broken_parts == ["torso"], "part_broken emitted for torso")

	# Further damage and repair are ignored while destroyed
	var extra_dmg: float = comp.apply_damage("legs", 25.0)
	var extra_heal: float = comp.repair_all(50.0)
	check.call(is_equal_approx(extra_dmg, 0.0), "Destroyed mech ignores further damage")
	check.call(is_equal_approx(extra_heal, 0.0), "Destroyed mech ignores repair until reset_full")
	check.call(destroyed_count[0] == 1, "mech_destroyed not emitted again")

	# reset_full restores destroyed mech
	comp.reset_full()
	check.call(not comp.is_destroyed(), "reset_full clears destroyed flag")
	check.call(not comp.is_part_broken("torso"), "reset_full clears broken torso")
	check.call(is_equal_approx(comp.get_part_hp("torso"), 100.0), "reset_full restores torso HP")
	comp.free()


func test_part_hitbox_forwards_damage_with_multiplier(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var mech_root := Node3D.new()
	mech_root.name = "MockMechRoot"

	var comp := PartDamageComponent.new()
	comp.name = "PartDamageComponent"
	mech_root.add_child(comp)

	var upper_body := Node3D.new()
	upper_body.name = "UpperBody"
	mech_root.add_child(upper_body)

	var arms_hitbox := PartHitbox.new()
	arms_hitbox.name = "ArmsHitbox"
	arms_hitbox.part_name = "arms"
	arms_hitbox.damage_multiplier = 1.5
	upper_body.add_child(arms_hitbox)

	var legs_hitbox := PartHitbox.new()
	legs_hitbox.name = "LegsHitbox"
	legs_hitbox.part_name = "legs"
	legs_hitbox.damage_multiplier = 0.8
	mech_root.add_child(legs_hitbox)

	tree.root.add_child(mech_root)
	await tree.process_frame

	var hit_log: Array[Dictionary] = []
	arms_hitbox.hit_received.connect(func(part_name: String, final_dmg: float) -> void:
		hit_log.append({"part": part_name, "damage": final_dmg})
	)

	var applied_arms: float = arms_hitbox.receive_hit(20.0)
	check.call(is_equal_approx(applied_arms, 30.0), "ArmsHitbox applies 20 * 1.5 = 30 damage")
	check.call(is_equal_approx(comp.get_part_hp("arms"), 40.0), "Arms HP reduced from 70 to 40 via hitbox")
	check.call(hit_log.size() == 1 and hit_log[0]["part"] == "arms", "ArmsHitbox emits hit_received")

	var applied_legs: float = legs_hitbox.receive_hit(100.0)
	check.call(is_equal_approx(applied_legs, 80.0), "LegsHitbox applies 100 * 0.8 = 80 damage")
	check.call(comp.is_part_broken("legs"), "Legs broken via LegsHitbox forwarding")

	# Explicit set_damage_component on standalone hitbox
	var standalone_hitbox := PartHitbox.new()
	standalone_hitbox.part_name = "torso"
	standalone_hitbox.damage_multiplier = 1.0
	standalone_hitbox.set_damage_component(comp)
	var applied_torso: float = standalone_hitbox.receive_hit(25.0)
	check.call(is_equal_approx(applied_torso, 25.0), "Explicitly bound PartHitbox forwards damage")
	check.call(is_equal_approx(comp.get_part_hp("torso"), 75.0), "Torso HP reduced from 100 to 75")

	standalone_hitbox.free()
	mech_root.queue_free()
	await tree.process_frame


func test_repair_restores_broken_parts_and_penalties(check: Callable) -> void:
	var comp := PartDamageComponent.new()
	var repaired_parts: Array[String] = []
	comp.part_repaired.connect(func(part_name: String, _cur: float, _max: float) -> void:
		repaired_parts.append(part_name)
	)

	comp.apply_damage("legs", 80.0)
	comp.apply_damage("arms", 70.0)
	comp.apply_damage("torso", 40.0)
	check.call(comp.is_part_broken("legs") and comp.is_part_broken("arms"), "Legs and arms broken before repair")
	check.call(comp.get_move_speed_multiplier() < 1.0, "Move speed penalized before repair")
	check.call(comp.get_spread_multiplier() > 1.0, "Spread penalized before repair")

	# Repair legs via repair_part -> clears broken state (> 0 HP) and restores legs multipliers
	var healed_legs: float = comp.repair_part("legs", 25.0)
	check.call(is_equal_approx(healed_legs, 25.0), "repair_part heals 25 HP on legs")
	check.call(is_equal_approx(comp.get_part_hp("legs"), 25.0), "Legs HP is 25 after repair")
	check.call(not comp.is_part_broken("legs"), "Broken legs cleared once repaired > 0")
	check.call(is_equal_approx(comp.get_move_speed_multiplier(), 1.0), "Move speed multiplier restored to 1.0")
	check.call(is_equal_approx(comp.get_turn_speed_multiplier(), 1.0), "Turn speed multiplier restored to 1.0")
	check.call(is_equal_approx(comp.get_drift_control_multiplier(), 1.0), "Drift control multiplier restored to 1.0")
	check.call(comp.is_part_broken("arms"), "Arms still broken before repair_all")

	# Repair all -> clears arms broken state and heals torso + legs + arms
	var total_healed: float = comp.repair_all(100.0)
	check.call(total_healed > 100.0, "repair_all heals multiple parts")
	check.call(not comp.is_part_broken("arms"), "repair_all clears broken arms")
	check.call(is_equal_approx(comp.get_spread_multiplier(), 1.0), "Spread multiplier restored to 1.0")
	check.call(is_equal_approx(comp.get_reload_time_multiplier(), 1.0), "Reload multiplier restored to 1.0")
	check.call(is_equal_approx(comp.get_aim_speed_multiplier(), 1.0), "Aim speed multiplier restored to 1.0")
	check.call(not comp.has_any_damage(), "All parts full HP after large repair_all")
	check.call(repaired_parts.has("legs") and repaired_parts.has("arms") and repaired_parts.has("torso"), "part_repaired emitted for all repaired parts")

	# Verify optional non-zero repair_clear_broken_ratio threshold
	comp.repair_clear_broken_ratio = 0.25
	comp.apply_damage("legs", 80.0)
	comp.repair_part("legs", 10.0)  # 10 / 80 = 0.125 < 0.25
	check.call(comp.is_part_broken("legs"), "Legs stay broken below repair_clear_broken_ratio")
	comp.repair_part("legs", 10.0)  # 20 / 80 = 0.25 >= 0.25
	check.call(not comp.is_part_broken("legs"), "Legs clear broken state at repair_clear_broken_ratio")
	comp.free()


func test_damage_status_vfx_toggles_with_part_damage(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var sparks_packed := ResourceLoader.load(SPARKS_VFX_PATH) as PackedScene
	var smoke_packed := ResourceLoader.load(SMOKE_VFX_PATH) as PackedScene
	check.call(sparks_packed != null, "DamageSparksVFX.tscn loads")
	check.call(smoke_packed != null, "DamageSmokeVFX.tscn loads")
	if sparks_packed == null or smoke_packed == null:
		return

	var host := Node3D.new()
	host.name = "DamageVFXTestHost"
	var comp := PartDamageComponent.new()
	var vfx := DamageStatusVFX.new()
	host.add_child(comp)
	host.add_child(vfx)
	tree.root.add_child(host)
	await tree.process_frame

	vfx.bind_damage_component(comp)
	check.call(not vfx.is_any_vfx_active(), "DamageStatusVFX inactive when undamaged")

	# Break legs -> legs sparks + smoke turn on
	comp.apply_damage("legs", 80.0)
	check.call(vfx.is_sparks_emitting("legs"), "Legs sparks emit when legs break")
	check.call(vfx.is_smoke_emitting("legs"), "Legs smoke emits when legs break")
	check.call(not vfx.is_sparks_emitting("arms"), "Arms sparks stay off while arms intact")

	# Break arms -> arms sparks + smoke turn on
	comp.apply_damage("arms", 70.0)
	check.call(vfx.is_sparks_emitting("arms"), "Arms sparks emit when arms break")
	check.call(vfx.is_smoke_emitting("arms"), "Arms smoke emits when arms break")

	# Repair all -> sparks and smoke turn off
	comp.repair_all(100.0)
	check.call(not vfx.is_any_vfx_active(), "DamageStatusVFX turns off after full repair")

	# Torso critical -> torso smoke turns on
	comp.apply_damage("torso", 70.0)  # 30% remaining <= 35% threshold
	check.call(vfx.is_smoke_emitting("torso"), "Torso black smoke emits at critical HP")

	# Torso destroyed -> torso sparks + smoke active
	comp.apply_damage("torso", 30.0)
	check.call(vfx.is_sparks_emitting("torso"), "Torso sparks emit when destroyed")
	check.call(vfx.is_smoke_emitting("torso"), "Torso smoke emits when destroyed")

	host.queue_free()
	await tree.process_frame
