extends RefCounted

const PROJECTILE_SCENE_PATH := "res://scenes/weapons/BallisticProjectile.tscn"
const WEAPON_SCRIPT_PATH := "res://scripts/weapons/WeaponController.gd"


func test_ac03_weapon_fire_reload_and_out_of_ammo(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var weapon_script := ResourceLoader.load(WEAPON_SCRIPT_PATH) as GDScript
	check.call(weapon_script != null, "WeaponController.gd loads")
	if weapon_script == null:
		return

	var container := Node3D.new()
	container.name = "Phase1WeaponTestContainer"
	var weapon: Node3D = weapon_script.new()
	weapon.mag_size = 3
	weapon.reserve_ammo = 2
	weapon.reload_time = 0.2
	weapon.fire_rate = 20.0
	weapon.base_spread_deg = 2.0
	weapon.anchored_spread_multiplier = 0.25

	var muzzle := Marker3D.new()
	muzzle.name = "MuzzlePoint"
	muzzle.position = Vector3(0.0, 2.0, -1.0)
	container.add_child(muzzle)
	container.add_child(weapon)
	tree.root.add_child(container)
	weapon.set_muzzle(muzzle)

	var fired_count := [0]
	var last_recoil := [0.0]
	weapon.fired.connect(func(recoil_strength: float) -> void:
		fired_count[0] += 1
		last_recoil[0] = recoil_strength
	)

	var aim_point := Vector3(0.0, 2.0, -100.0)

	# 1. Fire first shot
	weapon.update_weapon(0.1, true, false, aim_point, true, false)
	var status: Dictionary = weapon.get_status()
	check.call(fired_count[0] == 1, "WeaponController emits fired signal on shot 1")
	check.call(last_recoil[0] > 0.0, "WeaponController fired signal passes positive recoil")
	check.call(int(status.get("ammo_in_mag", -1)) == 2, "Mag ammo decrements to 2 after shot 1")
	check.call(not bool(status.get("out_of_ammo", true)), "Not out of ammo after shot 1")

	# Spread check: anchored spread < normal spread
	check.call(
		weapon.get_current_spread_deg(true) < weapon.get_current_spread_deg(false),
		"Anchored spread is strictly lower than unanchored spread"
	)

	# 2. Fire remaining 2 rounds in mag
	weapon.update_weapon(0.1, true, false, aim_point, true, false)
	weapon.update_weapon(0.1, true, false, aim_point, true, false)
	status = weapon.get_status()
	check.call(fired_count[0] == 3, "WeaponController fired all 3 rounds in mag")
	check.call(int(status.get("ammo_in_mag", -1)) == 0, "Mag ammo reaches 0")

	# Trigger reload if not already auto-reloading when mag hit 0
	if not bool(status.get("is_reloading", false)):
		weapon.update_weapon(0.05, true, false, aim_point, true, false)
		status = weapon.get_status()
	check.call(bool(status.get("is_reloading", false)), "WeaponController enters reload when mag is 0 and reserve > 0")

	# 3. Advance past reload_time (0.2s)
	weapon.update_weapon(0.12, false, false, aim_point, true, false)
	weapon.update_weapon(0.12, false, false, aim_point, true, false)
	status = weapon.get_status()
	check.call(not bool(status.get("is_reloading", true)), "Reload finishes after reload_time")
	check.call(int(status.get("ammo_in_mag", -1)) == 2, "Mag restores 2 rounds from reserve (got %d)" % int(status.get("ammo_in_mag", -1)))
	check.call(int(status.get("reserve_ammo", -1)) == 0, "Reserve ammo decrements to 0")

	# 4. Fire final 2 rounds until completely out of ammo
	weapon.update_weapon(0.1, true, false, aim_point, true, false)
	weapon.update_weapon(0.1, true, false, aim_point, true, false)
	status = weapon.get_status()
	check.call(fired_count[0] == 5, "WeaponController fired remaining 2 rounds")
	check.call(bool(status.get("out_of_ammo", false)), "WeaponController reports out_of_ammo == true when mag and reserve are 0")

	# 5. Attempting to fire while out of ammo does not emit fired
	weapon.update_weapon(0.1, true, false, aim_point, true, false)
	check.call(fired_count[0] == 5, "WeaponController cannot fire when out_of_ammo")

	container.queue_free()
	await tree.process_frame


func test_ballistic_projectile_velocity_and_gravity(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(PROJECTILE_SCENE_PATH) as PackedScene
	check.call(packed != null, "BallisticProjectile.tscn loads")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "Phase1ProjectileTestContainer"
	tree.root.add_child(container)

	var proj := packed.instantiate()
	proj.velocity = Vector3(0.0, 0.0, -100.0)
	proj.gravity = 9.8
	container.add_child(proj)
	proj.global_position = Vector3(0.0, 50.0, 0.0)

	for _i in range(15):
		await tree.physics_frame

	check.call(is_instance_valid(proj), "BallisticProjectile stays alive in open air")
	if is_instance_valid(proj):
		check.call(
			proj.global_position.z < -10.0,
			"BallisticProjectile advances along muzzle velocity (z=%.2f)" % proj.global_position.z
		)
		check.call(
			proj.global_position.y < 50.0,
			"BallisticProjectile drops under gravity (y=%.2f)" % proj.global_position.y
		)
		check.call(
			proj.velocity.y < -0.5,
			"BallisticProjectile vertical velocity decreases under gravity (vy=%.2f)" % proj.velocity.y
		)

	container.queue_free()
	await tree.process_frame
