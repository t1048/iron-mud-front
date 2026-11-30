extends RefCounted

const WEAPON_PATHS := {
	"heavy_mg": "res://data/weapons/heavy_mg.tres",
	"auto_cannon": "res://data/weapons/auto_cannon.tres",
	"smoothbore_cannon": "res://data/weapons/smoothbore_cannon.tres",
	"smg": "res://data/weapons/smg.tres",
}

const MECH_PRESET_PATHS := {
	"assault": "res://data/mechs/assault_preset.tres",
	"heavy": "res://data/mechs/heavy_preset.tres",
	"support": "res://data/mechs/support_preset.tres",
}


func test_weapon_data_resources_load_and_valid(check: Callable) -> void:
	var loaded: Dictionary = {}
	var seen_ids: Dictionary = {}

	for expected_id in WEAPON_PATHS.keys():
		var path: String = WEAPON_PATHS[expected_id]
		check.call(ResourceLoader.exists(path), "Weapon resource exists: %s" % path)
		var res := ResourceLoader.load(path)
		check.call(res != null, "Weapon resource loads: %s" % path)
		check.call(res is WeaponData, "Weapon resource is WeaponData: %s" % path)
		if not (res is WeaponData):
			continue

		var w := res as WeaponData
		loaded[expected_id] = w
		check.call(w.is_valid(), "WeaponData.is_valid() true for %s" % path)
		check.call(w.weapon_id == expected_id, "weapon_id matches %s (got %s)" % [expected_id, w.weapon_id])
		check.call(not seen_ids.has(w.weapon_id), "weapon_id is unique: %s" % w.weapon_id)
		seen_ids[w.weapon_id] = true

		check.call(not w.display_name.is_empty(), "%s has non-empty display_name" % expected_id)
		check.call(w.role_tag in ["assault", "heavy", "support"], "%s has valid role_tag (%s)" % [expected_id, w.role_tag])
		check.call(w.damage > 0.0, "%s damage > 0" % expected_id)
		check.call(w.fire_rate > 0.0, "%s fire_rate > 0" % expected_id)
		check.call(w.muzzle_velocity > 0.0, "%s muzzle_velocity > 0" % expected_id)
		check.call(w.gravity_scale >= 0.0, "%s gravity_scale >= 0" % expected_id)
		check.call(w.spread_deg >= 0.0, "%s spread_deg >= 0" % expected_id)
		check.call(w.mag_size > 0, "%s mag_size > 0" % expected_id)
		check.call(w.reserve_ammo > 0, "%s reserve_ammo > 0" % expected_id)
		check.call(w.reload_time > 0.0, "%s reload_time > 0" % expected_id)
		check.call(w.recoil_pitch > 0.0, "%s recoil_pitch > 0" % expected_id)
		check.call(w.recoil_yaw >= 0.0, "%s recoil_yaw >= 0" % expected_id)
		check.call(w.projectile_color.a > 0.0, "%s projectile_color has positive alpha" % expected_id)
		if w.is_explosive:
			check.call(w.blast_radius > 0.0, "Explosive weapon %s has blast_radius > 0" % expected_id)
		else:
			check.call(w.blast_radius == 0.0, "Non-explosive weapon %s has blast_radius == 0" % expected_id)

	if loaded.has("smoothbore_cannon") and loaded.has("heavy_mg") and loaded.has("smg"):
		var cannon: WeaponData = loaded["smoothbore_cannon"]
		var hmg: WeaponData = loaded["heavy_mg"]
		var smg: WeaponData = loaded["smg"]
		check.call(cannon.damage > hmg.damage, "Smoothbore cannon deals more damage per shot than heavy MG")
		check.call(cannon.fire_rate < hmg.fire_rate, "Smoothbore cannon fires slower than heavy MG")
		check.call(smg.fire_rate > hmg.fire_rate, "SMG fires faster than heavy MG")


func test_mech_preset_resources_load_and_valid(check: Callable) -> void:
	var loaded: Dictionary = {}

	for expected_role in MECH_PRESET_PATHS.keys():
		var path: String = MECH_PRESET_PATHS[expected_role]
		check.call(ResourceLoader.exists(path), "Mech preset exists: %s" % path)
		var res := ResourceLoader.load(path)
		check.call(res != null, "Mech preset loads: %s" % path)
		check.call(res is MechPresetData, "Mech preset is MechPresetData: %s" % path)
		if not (res is MechPresetData):
			continue

		var p := res as MechPresetData
		loaded[expected_role] = p
		check.call(p.is_valid(), "MechPresetData.is_valid() true for %s" % path)
		check.call(p.role_id == expected_role, "role_id matches %s (got %s)" % [expected_role, p.role_id])
		check.call(not p.display_name.is_empty(), "%s has non-empty display_name" % expected_role)
		check.call(p.chassis_type in ["biped", "quad"], "%s has valid chassis_type (%s)" % [expected_role, p.chassis_type])

		var scene_res := ResourceLoader.load(p.mech_scene_path)
		check.call(scene_res is PackedScene, "%s mech_scene_path loads as PackedScene (%s)" % [expected_role, p.mech_scene_path])

		check.call(p.max_torso_hp > 0.0, "%s max_torso_hp > 0" % expected_role)
		check.call(p.max_legs_hp > 0.0, "%s max_legs_hp > 0" % expected_role)
		check.call(p.max_arms_hp > 0.0, "%s max_arms_hp > 0" % expected_role)
		check.call(p.move_speed > 0.0, "%s move_speed > 0" % expected_role)
		check.call(p.turn_speed > 0.0, "%s turn_speed > 0" % expected_role)

		check.call(p.primary_weapon_paths.size() >= 1, "%s has at least 1 primary weapon" % expected_role)
		check.call(p.primary_weapon_paths.has(p.default_weapon_path), "%s default_weapon_path is in primary_weapon_paths" % expected_role)
		for w_path in p.primary_weapon_paths:
			var w_res := ResourceLoader.load(w_path)
			check.call(w_res is WeaponData, "%s weapon loads as WeaponData: %s" % [expected_role, w_path])

	if loaded.has("assault") and loaded.has("heavy") and loaded.has("support"):
		var assault: MechPresetData = loaded["assault"]
		var heavy: MechPresetData = loaded["heavy"]
		var support: MechPresetData = loaded["support"]
		check.call(assault.chassis_type == "biped", "Assault uses biped chassis")
		check.call(heavy.chassis_type == "quad", "Heavy uses quad chassis")
		check.call(support.chassis_type == "biped", "Support uses biped chassis")
		check.call(heavy.max_torso_hp > assault.max_torso_hp, "Heavy has more torso HP than Assault")
		check.call(heavy.move_speed < assault.move_speed, "Heavy is slower than Assault")
		check.call(support.support_equipment.has("repair_torch"), "Support has repair_torch")
		check.call(not support.support_equipment.has("smoke_launcher"), "Support retired legacy smoke_launcher (moved to X-slot)")
		check.call(not support.support_equipment.has("ammo_pack"), "Support retired legacy ammo_pack preset flag (moved to X-slot)")
