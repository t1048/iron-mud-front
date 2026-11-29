extends RefCounted

const SMOKE_CLOUD_SCENE_PATH := "res://scenes/vfx/SmokeCloud.tscn"
const AMMO_PACK_SCENE_PATH := "res://scenes/weapons/AmmoPack.tscn"
const SUPPLY_ZONE_SCENE_PATH := "res://scenes/battlefield/SupplyRepairZone.tscn"


class MockDirectMech extends Node3D:
	var team_id: int = 0
	var hp: float = 40.0
	var max_hp: float = 100.0
	var ammo_ratio_total: float = 0.0

	func repair_all(amount: float) -> float:
		var before: float = hp
		hp = minf(max_hp, hp + amount)
		return hp - before

	func resupply_ammo(ratio: float) -> float:
		ammo_ratio_total += ratio
		return ratio


class MockPartDamageNode extends Node:
	var hp: float = 50.0
	var max_hp: float = 100.0

	func repair_all(amount: float) -> float:
		var before: float = hp
		hp = minf(max_hp, hp + amount)
		return hp - before


class MockWeaponControllerNode extends Node:
	var resupplied_total: float = 0.0

	func resupply(ratio: float) -> float:
		resupplied_total += ratio
		return ratio


class MockComponentMech extends Node3D:
	var team_id: int = 0
	var weapon_controller: MockWeaponControllerNode = null


func test_repair_torch_heals_duck_typed_and_pdc_targets(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var container := Node3D.new()
	container.name = "RepairTorchTestContainer"
	tree.root.add_child(container)

	var torch := RepairTorch.new()
	torch.repair_range = 7.0
	torch.heal_per_second = 30.0
	torch.max_heat = 50.0
	torch.heat_per_second = 25.0
	torch.cool_per_second = 25.0
	torch.overheat_cooldown = 1.0
	container.add_child(torch)
	torch.global_position = Vector3.ZERO

	# 1. Direct duck-typed target within range
	var direct_mech := MockDirectMech.new()
	direct_mech.hp = 40.0
	container.add_child(direct_mech)
	direct_mech.global_position = Vector3(0.0, 0.0, -4.0)

	var healed: float = torch.try_repair_target(direct_mech, 0.5)
	check.call(is_equal_approx(healed, 15.0), "RepairTorch heals direct target by heal_per_second * delta (got %.2f)" % healed)
	check.call(is_equal_approx(direct_mech.hp, 55.0), "Direct target HP increases to 55.0")
	check.call(torch.is_active, "RepairTorch activates beam visual state while repairing")

	# 2. Target with child PartDamageComponent
	var comp_mech := MockComponentMech.new()
	var pdc := MockPartDamageNode.new()
	pdc.name = "PartDamageComponent"
	pdc.hp = 60.0
	comp_mech.add_child(pdc)
	container.add_child(comp_mech)
	comp_mech.global_position = Vector3(3.0, 0.0, 0.0)

	var healed_pdc: float = torch.try_repair_target(comp_mech, 0.5)
	check.call(is_equal_approx(healed_pdc, 15.0), "RepairTorch heals child PartDamageComponent target")
	check.call(is_equal_approx(pdc.hp, 75.0), "PartDamageComponent HP increases to 75.0")

	# 3. Out-of-range target is rejected
	direct_mech.global_position = Vector3(0.0, 0.0, -20.0)
	var out_of_range_heal: float = torch.try_repair_target(direct_mech, 0.5)
	check.call(is_equal_approx(out_of_range_heal, 0.0), "RepairTorch does not heal target outside repair_range")
	check.call(not torch.is_active, "RepairTorch deactivates when target is out of range")

	# 4. Overheat & cooldown recovery
	var overheated_flag := [false]
	torch.overheated.connect(func() -> void:
		overheated_flag[0] = true
	)
	torch.try_repair_target(comp_mech, 1.5)
	check.call(torch.is_overheated and overheated_flag[0], "RepairTorch overheats when heat reaches max_heat")
	var blocked_heal: float = torch.try_repair_target(comp_mech, 0.5)
	check.call(is_equal_approx(blocked_heal, 0.0), "Overheated RepairTorch cannot repair")

	torch.cool_down(2.0)
	check.call(not torch.is_overheated, "RepairTorch recovers from overheat after cooling down")

	container.queue_free()
	await tree.process_frame


func test_smoke_launcher_spawns_cloud_obscuration_and_expiry(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var cloud_packed := ResourceLoader.load(SMOKE_CLOUD_SCENE_PATH) as PackedScene
	check.call(cloud_packed != null, "SmokeCloud.tscn loads cleanly")
	if cloud_packed == null:
		return

	var container := Node3D.new()
	container.name = "SmokeLauncherTestContainer"
	tree.root.add_child(container)

	var launcher := SmokeLauncher.new()
	launcher.max_charges = 2
	launcher.current_charges = 2
	launcher.cooldown_time = 5.0
	launcher.smoke_duration = 10.0
	launcher.smoke_radius = 6.0
	container.add_child(launcher)
	launcher.global_position = Vector3(0.0, 1.0, 0.0)

	var spawn_target := Vector3(0.0, 1.0, -10.0)
	var cloud: SmokeCloud = launcher.fire_smoke(spawn_target)
	check.call(cloud != null, "SmokeLauncher spawns SmokeCloud")
	if cloud == null:
		container.queue_free()
		await tree.process_frame
		return

	check.call(cloud.is_in_group("smoke_clouds"), "SmokeCloud registers itself in group 'smoke_clouds'")
	check.call(cloud.is_point_obscured(spawn_target + Vector3(2.0, 0.0, 0.0)), "Point inside radius is obscured")
	check.call(not cloud.is_point_obscured(spawn_target + Vector3(15.0, 0.0, 0.0)), "Point outside radius is not obscured")
	check.call(launcher.current_charges == 1, "SmokeLauncher decrements charges after firing")
	check.call(not launcher.can_fire(), "SmokeLauncher respects cooldown immediately after firing")
	check.call(launcher.fire_smoke(spawn_target) == null, "SmokeLauncher returns null while on cooldown")

	# Advance cooldown and verify second shot
	launcher.update_cooldown(5.5)
	check.call(launcher.can_fire(), "SmokeLauncher can fire again after cooldown elapses")

	# Verify expiry
	var expired_flag := [false]
	cloud.cloud_expired.connect(func(_c: SmokeCloud) -> void:
		expired_flag[0] = true
	)
	cloud.step_lifetime(10.5)
	check.call(expired_flag[0] and cloud.is_expired, "SmokeCloud emits cloud_expired when duration elapses")
	check.call(not cloud.is_in_group("smoke_clouds"), "Expired SmokeCloud removes itself from 'smoke_clouds'")
	check.call(not cloud.is_point_obscured(spawn_target), "Expired SmokeCloud no longer obscures points")

	container.queue_free()
	await tree.process_frame


func test_ammo_pack_restores_ammo_and_depletes_uses(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var pack_packed := ResourceLoader.load(AMMO_PACK_SCENE_PATH) as PackedScene
	check.call(pack_packed != null, "AmmoPack.tscn loads cleanly")
	if pack_packed == null:
		return

	var container := Node3D.new()
	container.name = "AmmoPackTestContainer"
	tree.root.add_child(container)

	var pack := pack_packed.instantiate() as AmmoPack
	pack.max_uses = 2
	pack.remaining_uses = 2
	pack.resupply_ratio = 0.5
	container.add_child(pack)

	var depleted_flag := [false]
	pack.depleted.connect(func(_p: AmmoPack) -> void:
		depleted_flag[0] = true
	)

	# 1. Duck-typed resupply_ammo(ratio) mech
	var direct_mech := MockDirectMech.new()
	container.add_child(direct_mech)
	var first_ok: bool = pack.consume_by(direct_mech)
	check.call(first_ok, "AmmoPack.consume_by succeeds for mech with resupply_ammo()")
	check.call(is_equal_approx(direct_mech.ammo_ratio_total, 0.5), "Direct mech receives 0.5 ammo ratio")
	check.call(pack.remaining_uses == 1, "AmmoPack decrements remaining_uses to 1")
	check.call(not pack.is_depleted, "AmmoPack is not depleted with 1 use left")

	# 2. Duck-typed weapon_controller.resupply(ratio) mech
	var comp_mech := MockComponentMech.new()
	var wc := MockWeaponControllerNode.new()
	wc.name = "WeaponController"
	comp_mech.weapon_controller = wc
	comp_mech.add_child(wc)
	container.add_child(comp_mech)

	var second_ok: bool = pack.consume_by(comp_mech)
	check.call(second_ok, "AmmoPack.consume_by succeeds for mech with weapon_controller.resupply()")
	check.call(is_equal_approx(wc.resupplied_total, 0.5), "WeaponController receives 0.5 resupply ratio")
	check.call(pack.remaining_uses == 0 and pack.is_depleted and depleted_flag[0], "AmmoPack depletes on final use")

	# 3. Further consumption fails
	var third_ok: bool = pack.consume_by(direct_mech)
	check.call(not third_ok, "Depleted AmmoPack rejects further consumption")

	container.queue_free()
	await tree.process_frame


func test_supply_repair_zone_heals_and_resupplies_inside_zone(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var zone_packed := ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	check.call(zone_packed != null, "SupplyRepairZone.tscn loads cleanly")
	if zone_packed == null:
		return

	var container := Node3D.new()
	container.name = "SupplyRepairZoneTestContainer"
	tree.root.add_child(container)

	var zone := zone_packed.instantiate() as SupplyRepairZone
	zone.team_id = 0
	zone.repair_rate_per_sec = 20.0
	zone.ammo_refill_rate_per_sec = 0.4
	zone.service_interval = 0.25
	container.add_child(zone)

	var entered_list: Array[Node] = []
	var exited_list: Array[Node] = []
	var serviced_count := [0]
	var last_healed := [0.0]
	var last_ammo := [0.0]

	zone.mech_entered_zone.connect(func(m: Node) -> void:
		entered_list.append(m)
	)
	zone.mech_exited_zone.connect(func(m: Node) -> void:
		exited_list.append(m)
	)
	zone.mech_serviced.connect(func(_m: Node, healed: float, ammo: float) -> void:
		serviced_count[0] += 1
		last_healed[0] = healed
		last_ammo[0] = ammo
	)

	var friendly := MockDirectMech.new()
	friendly.team_id = 0
	friendly.hp = 50.0
	container.add_child(friendly)

	var enemy := MockDirectMech.new()
	enemy.team_id = 1
	enemy.hp = 50.0
	container.add_child(enemy)

	# Enemy mech should be rejected by team_id filter
	var enemy_added: bool = zone.register_mech(enemy)
	check.call(not enemy_added, "SupplyRepairZone ignores mech from opposing team")

	# Friendly mech enters and gets serviced
	var friendly_added: bool = zone.register_mech(friendly)
	check.call(friendly_added and entered_list.size() == 1, "SupplyRepairZone emits mech_entered_zone for friendly mech")

	zone.step_service(0.5)
	check.call(serviced_count[0] == 1, "SupplyRepairZone emits mech_serviced after service_interval")
	check.call(is_equal_approx(last_healed[0], 10.0), "SupplyRepairZone heals repair_rate_per_sec * dt (got %.2f)" % last_healed[0])
	check.call(is_equal_approx(last_ammo[0], 0.2), "SupplyRepairZone restores ammo_refill_rate_per_sec * dt (got %.2f)" % last_ammo[0])
	check.call(is_equal_approx(friendly.hp, 60.0), "Friendly mech HP increased to 60.0")
	check.call(is_equal_approx(friendly.ammo_ratio_total, 0.2), "Friendly mech ammo ratio increased to 0.2")

	# Mech exits zone
	zone.unregister_mech(friendly)
	check.call(exited_list.size() == 1 and not zone.is_mech_in_zone(friendly), "SupplyRepairZone emits mech_exited_zone on exit")

	container.queue_free()
	await tree.process_frame
