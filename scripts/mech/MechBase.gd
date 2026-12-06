class_name MechBase
extends CharacterBody3D

signal weapon_fired(recoil_strength: float)
signal mech_destroyed()
signal ammo_pack_deployed(pack: AmmoPack)

const AMMO_PACK_SCENE: PackedScene = preload("res://scenes/weapons/AmmoPack.tscn")
const GADGET_LOADOUT_SCRIPT_PATH: String = "res://scripts/weapons/GadgetLoadoutComponent.gd"

@export var team_id: int = 0
@export var role_id: String = "assault"
@export var mech_type: String = "base"
@export var mech_display_name: String = "Base Mech"
@export var gravity_scale: float = 1.0
@export var upper_turn_speed: float = 10.0
@export var weapon_pitch_speed: float = 12.0
@export var weapon_pitch_min_deg: float = -30.0
@export var weapon_pitch_max_deg: float = 60.0
@export var max_ammo_pack_charges: int = 2
@export var ammo_pack_cooldown_time: float = 12.0

var lower_body: Node3D = null
var upper_body: Node3D = null
var camera_pivot: Marker3D = null
var weapon_mount: Node3D = null
var weapon_controller: WeaponController = null
var muzzle_point: Marker3D = null
var dust_vfx: DustTrailVFX = null
var part_damage: PartDamageComponent = null
var damage_vfx: DamageStatusVFX = null
var repair_torch: RepairTorch = null
var at_assembler: ATAssembler = null
var weathering: MechWeatheringComponent = null
var gadget_loadout: Node = null
var pile_bunker: PileBunkerComponent = null
var current_preset: MechPresetData = null

var _current_input: MechInputState = null
var _gadget_ticked_this_frame: bool = false
var _pile_bunker_stepped_this_frame: bool = false
var _muzzle_flash_reveal_timer: float = 0.0
var _spawn_protection_timer: float = 0.0
var _grabbed_by: Node = null
var _shattered: bool = false
var _cached_collision_rids: Array[RID] = []
var _collision_rids_valid: bool = false

var has_ammo_pack_dispenser: bool = false
var ammo_pack_charges: int = 0
var ammo_pack_cooldown: float = 0.0


func _ready() -> void:
	add_to_group("mechs")
	add_to_group("lockable_target")
	lower_body = get_node_or_null("LowerBody") as Node3D
	upper_body = get_node_or_null("UpperBody") as Node3D
	camera_pivot = get_node_or_null("CameraPivot") as Marker3D
	if upper_body != null:
		weapon_mount = upper_body.get_node_or_null("WeaponMount") as Node3D
		weapon_controller = upper_body.get_node_or_null("WeaponController") as WeaponController
		if weapon_mount != null:
			muzzle_point = weapon_mount.get_node_or_null("MuzzlePoint") as Marker3D
		if muzzle_point == null:
			muzzle_point = upper_body.get_node_or_null("MuzzlePoint") as Marker3D
	if lower_body != null:
		dust_vfx = lower_body.get_node_or_null("DustTrailVFX") as DustTrailVFX

	_ensure_part_damage_setup()

	if weapon_controller != null:
		weapon_controller.set_owner_body(self)
		weapon_controller.set_part_damage_component(part_damage)
		if muzzle_point != null:
			weapon_controller.set_muzzle(muzzle_point)
		if not weapon_controller.fired.is_connected(_on_weapon_fired):
			weapon_controller.fired.connect(_on_weapon_fired)

	at_assembler = get_node_or_null("ATAssembler") as ATAssembler
	if at_assembler != null:
		at_assembler.set_team_id(team_id)

	_ensure_gadget_loadout_setup()
	_ensure_pile_bunker_setup()
	_ensure_weathering_setup()


func _ensure_pile_bunker_setup() -> void:
	pile_bunker = get_node_or_null("PileBunkerComponent") as PileBunkerComponent
	if pile_bunker == null:
		pile_bunker = PileBunkerComponent.new()
		pile_bunker.name = "PileBunkerComponent"
		add_child(pile_bunker)
	pile_bunker.setup(self)


func _ensure_weathering_setup() -> void:
	weathering = get_node_or_null("MechWeatheringComponent") as MechWeatheringComponent
	if weathering == null:
		weathering = MechWeatheringComponent.new()
		weathering.name = "MechWeatheringComponent"
		add_child(weathering)
	weathering.bind_to_mech(self)


func _ensure_gadget_loadout_setup() -> void:
	gadget_loadout = get_node_or_null("GadgetLoadout")
	if gadget_loadout == null and ResourceLoader.exists(GADGET_LOADOUT_SCRIPT_PATH):
		var script_res: Resource = ResourceLoader.load(GADGET_LOADOUT_SCRIPT_PATH)
		if script_res is Script and (script_res as Script).can_instantiate():
			var inst: Variant = (script_res as Script).new()
			if inst is Node:
				gadget_loadout = inst as Node
				gadget_loadout.name = "GadgetLoadout"
				add_child(gadget_loadout)
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("setup"):
		gadget_loadout.call("setup", self)


func _ensure_part_damage_setup() -> void:
	part_damage = get_node_or_null("PartDamageComponent") as PartDamageComponent
	if part_damage == null:
		part_damage = PartDamageComponent.new()
		part_damage.name = "PartDamageComponent"
		add_child(part_damage)

	if not part_damage.mech_destroyed.is_connected(_on_part_damage_mech_destroyed):
		part_damage.mech_destroyed.connect(_on_part_damage_mech_destroyed)

	damage_vfx = get_node_or_null("DamageStatusVFX") as DamageStatusVFX
	if damage_vfx != null:
		damage_vfx.bind_damage_component(part_damage)

	for node: Node in find_children("", "PartHitbox", true, false):
		if node is PartHitbox:
			(node as PartHitbox).set_damage_component(part_damage)
	invalidate_collision_rids_cache()


func apply_preset(
	preset: MechPresetData,
	weapon_data: WeaponData = null,
	q_gadget_id: String = "",
	x_gadget_id: String = "",
	part_paths: Dictionary = {}
) -> void:
	if preset == null:
		return
	if _shattered:
		restore_visuals_from_shatter()
	current_preset = preset
	role_id = preset.role_id
	mech_display_name = preset.display_name

	if part_damage == null:
		_ensure_part_damage_setup()
	if part_damage != null:
		part_damage.configure_max_hp(
			preset.max_torso_hp,
			preset.max_legs_hp,
			preset.max_arms_hp,
			true
		)
		if damage_vfx != null:
			damage_vfx.sync_from_component(part_damage)

	_apply_mobility_preset(preset.move_speed, preset.turn_speed)

	var resolved_weapon: WeaponData = weapon_data
	if resolved_weapon == null and not preset.default_weapon_path.is_empty():
		resolved_weapon = ResourceLoader.load(preset.default_weapon_path) as WeaponData
	if resolved_weapon != null and weapon_controller != null:
		weapon_controller.apply_weapon_data(resolved_weapon)

	_configure_support_equipment(preset.support_equipment)

	if at_assembler == null:
		at_assembler = get_node_or_null("ATAssembler") as ATAssembler
	if at_assembler != null:
		at_assembler.set_team_id(team_id)
		var resolved_weapon_id: String = resolved_weapon.weapon_id if resolved_weapon != null else ""
		if not part_paths.is_empty():
			var merged_paths: Dictionary = ATAssembler.get_role_default_part_paths(preset.role_id, resolved_weapon_id)
			for slot_key_var in part_paths.keys():
				var slot_key: String = str(slot_key_var).to_lower().strip_edges()
				var p_val: String = str(part_paths[slot_key_var]).strip_edges()
				if not p_val.is_empty():
					merged_paths[slot_key] = p_val
			at_assembler.assemble_from_paths(merged_paths)
		else:
			at_assembler.apply_role_and_weapon(preset.role_id, resolved_weapon_id)

	_ensure_gadget_loadout_setup()
	if not q_gadget_id.is_empty():
		set_q_gadget(q_gadget_id)
	if not x_gadget_id.is_empty():
		set_x_gadget(x_gadget_id)
	invalidate_collision_rids_cache()


func set_q_gadget(gadget_id: String) -> void:
	if gadget_loadout == null or not is_instance_valid(gadget_loadout):
		_ensure_gadget_loadout_setup()
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("set_q_gadget"):
		gadget_loadout.call("set_q_gadget", gadget_id)


func get_q_gadget() -> String:
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("get_q_gadget"):
		return str(gadget_loadout.call("get_q_gadget"))
	return ""


func set_x_gadget(gadget_id: String) -> void:
	if gadget_loadout == null or not is_instance_valid(gadget_loadout):
		_ensure_gadget_loadout_setup()
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("set_x_gadget"):
		gadget_loadout.call("set_x_gadget", gadget_id)


func get_x_gadget() -> String:
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("get_x_gadget"):
		return str(gadget_loadout.call("get_x_gadget"))
	return ""


func notify_weapon_fired(reveal_duration: float = 2.0) -> void:
	_muzzle_flash_reveal_timer = maxf(_muzzle_flash_reveal_timer, maxf(0.0, reveal_duration))
	clear_spawn_protection()


func is_muzzle_flash_revealed() -> bool:
	return _muzzle_flash_reveal_timer > 0.0


func set_spawn_protection(duration: float) -> void:
	_spawn_protection_timer = maxf(0.0, duration)


func clear_spawn_protection() -> void:
	_spawn_protection_timer = 0.0


func is_spawn_protected() -> bool:
	return _spawn_protection_timer > 0.0


func get_spawn_protection_remaining() -> float:
	return _spawn_protection_timer


func get_at_assembler() -> ATAssembler:
	if at_assembler == null:
		at_assembler = get_node_or_null("ATAssembler") as ATAssembler
	return at_assembler


func apply_at_parts(part_paths: Dictionary) -> Dictionary:
	var assembler: ATAssembler = get_at_assembler()
	if assembler == null:
		return {}
	assembler.set_team_id(team_id)
	var result: Dictionary = assembler.assemble_from_paths(part_paths)
	invalidate_collision_rids_cache()
	return result


func get_collision_rids() -> Array[RID]:
	if not _collision_rids_valid:
		_cached_collision_rids.clear()
		_cached_collision_rids.append(get_rid())
		for child: Node in find_children("", "CollisionObject3D", true, false):
			if child is CollisionObject3D:
				var rid: RID = (child as CollisionObject3D).get_rid()
				if not _cached_collision_rids.has(rid):
					_cached_collision_rids.append(rid)
		_collision_rids_valid = true
	return _cached_collision_rids


func invalidate_collision_rids_cache() -> void:
	_collision_rids_valid = false
	_cached_collision_rids.clear()


func _apply_mobility_preset(_move_speed: float, _turn_speed: float) -> void:
	pass


func _configure_support_equipment(equipment_ids: Array[String]) -> void:
	_clear_support_equipment()
	var mount_parent: Node3D = upper_body if upper_body != null else self

	if equipment_ids.has("repair_torch"):
		repair_torch = RepairTorch.new()
		repair_torch.name = "RepairTorch"
		repair_torch.position = Vector3(-0.7, 0.35, -0.45)
		repair_torch.set_owner_body(self)
		mount_parent.add_child(repair_torch)

	if equipment_ids.has("ammo_pack"):
		has_ammo_pack_dispenser = true
		ammo_pack_charges = max_ammo_pack_charges
		ammo_pack_cooldown = 0.0


func _clear_support_equipment() -> void:
	if repair_torch != null and is_instance_valid(repair_torch):
		repair_torch.queue_free()
	repair_torch = null

	has_ammo_pack_dispenser = false
	ammo_pack_charges = 0
	ammo_pack_cooldown = 0.0


func _physics_process(delta: float) -> void:
	if _muzzle_flash_reveal_timer > 0.0:
		_muzzle_flash_reveal_timer = maxf(0.0, _muzzle_flash_reveal_timer - maxf(0.0, delta))
	if _spawn_protection_timer > 0.0:
		_spawn_protection_timer = maxf(0.0, _spawn_protection_timer - maxf(0.0, delta))
	if weathering != null and is_instance_valid(weathering):
		weathering.step_weathering(delta, get_speed_mps(), is_on_floor(), is_drifting())
	if _pile_bunker_stepped_this_frame:
		_pile_bunker_stepped_this_frame = false
	elif pile_bunker != null and is_instance_valid(pile_bunker):
		pile_bunker.step(delta)
	if _gadget_ticked_this_frame:
		_gadget_ticked_this_frame = false
		return
	_tick_gadget_loadout(delta)


func _tick_gadget_loadout(delta: float) -> void:
	if delta <= 0.0:
		return
	if gadget_loadout == null or not is_instance_valid(gadget_loadout):
		return
	if not gadget_loadout.has_method("process_input"):
		return
	var effective_input: MechInputState = _current_input
	if (part_damage != null and part_damage.is_destroyed()) or is_grabbed_by_pile_bunker() or is_pile_bunker_busy():
		effective_input = null
	gadget_loadout.call("process_input", effective_input, delta)


func apply_input(input_state: MechInputState, delta: float) -> void:
	if input_state == null or delta <= 0.0:
		return
	_current_input = input_state
	ammo_pack_cooldown = maxf(0.0, ammo_pack_cooldown - delta)
	if part_damage != null and part_damage.is_destroyed():
		if pile_bunker != null and is_instance_valid(pile_bunker):
			pile_bunker.step(delta)
			_pile_bunker_stepped_this_frame = true
		_apply_gravity(delta)
		velocity.x = move_toward(velocity.x, 0.0, 12.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 12.0 * delta)
		move_and_slide()
		_tick_gadget_loadout(delta)
		_gadget_ticked_this_frame = true
		return
	if is_grabbed_by_pile_bunker():
		velocity = Vector3.ZERO
		if pile_bunker != null and is_instance_valid(pile_bunker):
			pile_bunker.step(delta)
			_pile_bunker_stepped_this_frame = true
		_tick_gadget_loadout(delta)
		_gadget_ticked_this_frame = true
		return
	if is_pile_bunker_busy():
		pile_bunker.step(delta)
		_pile_bunker_stepped_this_frame = true
		_tick_gadget_loadout(delta)
		_gadget_ticked_this_frame = true
		return
	_update_movement(input_state, delta)
	_update_upper_body_aim(input_state, delta)
	_update_weapon(input_state, delta)
	if pile_bunker != null and is_instance_valid(pile_bunker):
		pile_bunker.step(delta)
		_pile_bunker_stepped_this_frame = true
	_tick_gadget_loadout(delta)
	_gadget_ticked_this_frame = true


func _update_movement(_input_state: MechInputState, _delta: float) -> void:
	pass


func _update_upper_body_aim(input_state: MechInputState, delta: float) -> void:
	var aim_mult: float = _get_aim_speed_multiplier()
	if upper_body != null:
		var target_local_yaw: float = wrapf(input_state.aim_yaw - global_rotation.y, -PI, PI)
		var turn_weight: float = clampf(upper_turn_speed * aim_mult * delta, 0.0, 1.0)
		upper_body.rotation.y = lerp_angle(upper_body.rotation.y, target_local_yaw, turn_weight)
	if weapon_mount != null:
		var raw_pitch: float = input_state.aim_pitch
		if input_state.has_aim_point and weapon_mount.is_inside_tree():
			var to_target: Vector3 = input_state.aim_world_point - weapon_mount.global_position
			if to_target.length_squared() > 1.0:
				var horiz_dist: float = Vector2(to_target.x, to_target.z).length()
				raw_pitch = atan2(to_target.y, maxf(horiz_dist, 0.001))
		var target_pitch: float = clampf(
			raw_pitch,
			deg_to_rad(weapon_pitch_min_deg),
			deg_to_rad(weapon_pitch_max_deg)
		)
		var pitch_weight: float = clampf(weapon_pitch_speed * aim_mult * delta, 0.0, 1.0)
		weapon_mount.rotation.x = lerpf(weapon_mount.rotation.x, target_pitch, pitch_weight)


func _update_weapon(input_state: MechInputState, delta: float) -> void:
	if weapon_controller == null:
		return
	weapon_controller.update_weapon(
		delta,
		input_state.fire_pressed,
		input_state.reload_pressed,
		input_state.aim_world_point,
		input_state.has_aim_point,
		is_anchored()
	)


func _apply_gravity(delta: float) -> void:
	var default_gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	if not is_on_floor():
		velocity.y -= default_gravity * gravity_scale * delta
	elif velocity.y < 0.0:
		velocity.y = 0.0


func _get_move_speed_multiplier() -> float:
	var mult: float = part_damage.get_move_speed_multiplier() if part_damage != null else 1.0
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("get_move_speed_multiplier"):
		mult *= float(gadget_loadout.call("get_move_speed_multiplier"))
	return mult


func _get_turn_speed_multiplier() -> float:
	var mult: float = part_damage.get_turn_speed_multiplier() if part_damage != null else 1.0
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("get_turn_speed_multiplier"):
		mult *= float(gadget_loadout.call("get_turn_speed_multiplier"))
	return mult


func _get_drift_control_multiplier() -> float:
	if part_damage != null:
		return part_damage.get_drift_control_multiplier()
	return 1.0


func _get_aim_speed_multiplier() -> float:
	if part_damage != null:
		return part_damage.get_aim_speed_multiplier()
	return 1.0


func _on_weapon_fired(recoil_strength: float) -> void:
	clear_spawn_protection()
	weapon_fired.emit(recoil_strength)


func _on_part_damage_mech_destroyed() -> void:
	if pile_bunker != null and is_instance_valid(pile_bunker) and pile_bunker.is_busy():
		pile_bunker.abort_sequence("attacker_destroyed")
	_grabbed_by = null
	mech_destroyed.emit()


func get_pile_bunker_component() -> PileBunkerComponent:
	if pile_bunker == null or not is_instance_valid(pile_bunker):
		_ensure_pile_bunker_setup()
	return pile_bunker


func has_pile_bunker() -> bool:
	return weapon_controller != null and weapon_controller.weapon_id == "pile_bunker"


func is_pile_bunker_busy() -> bool:
	return pile_bunker != null and is_instance_valid(pile_bunker) and pile_bunker.is_busy()


func is_grabbed_by_pile_bunker() -> bool:
	return _grabbed_by != null and is_instance_valid(_grabbed_by)


func set_grabbed_by_pile_bunker(grabber: MechBase) -> void:
	if is_spawn_protected():
		return
	_grabbed_by = grabber
	velocity = Vector3.ZERO
	if pile_bunker != null and is_instance_valid(pile_bunker) and pile_bunker.is_busy():
		pile_bunker.abort_sequence("grabbed_by_enemy")


func release_from_pile_bunker() -> void:
	_grabbed_by = null


func shatter_destroy(_attacker: Node = null) -> void:
	if is_spawn_protected():
		return
	_grabbed_by = null
	_shattered = true
	_set_mech_visuals_visible(false)
	var comp: PartDamageComponent = get_part_damage_component()
	if comp != null and not comp.is_destroyed():
		comp.apply_damage("torso", 99999.0)


func is_shattered() -> bool:
	return _shattered


func restore_visuals_from_shatter() -> void:
	_shattered = false
	_set_mech_visuals_visible(true)


func _set_mech_visuals_visible(vis: bool) -> void:
	if lower_body != null and is_instance_valid(lower_body):
		lower_body.visible = vis
	if upper_body != null and is_instance_valid(upper_body):
		upper_body.visible = vis


func get_part_damage_component() -> PartDamageComponent:
	if part_damage == null:
		_ensure_part_damage_setup()
	return part_damage


func get_weathering_component() -> MechWeatheringComponent:
	if weathering == null or not is_instance_valid(weathering):
		_ensure_weathering_setup()
	return weathering


func record_combat_impact(part_name: String, damage: float, hit_world_pos: Vector3) -> void:
	if is_spawn_protected():
		return
	var comp: MechWeatheringComponent = get_weathering_component()
	if comp != null:
		comp.record_impact_scorch(part_name, damage, hit_world_pos)


func apply_part_damage(part_name: String, amount: float) -> float:
	if is_spawn_protected():
		return 0.0
	var comp: PartDamageComponent = get_part_damage_component()
	if comp == null:
		return 0.0
	return comp.apply_damage(part_name, amount)


func repair_all(amount: float) -> float:
	var comp: PartDamageComponent = get_part_damage_component()
	if comp == null:
		return 0.0
	return comp.repair_all(amount)


func resupply_ammo(ratio: float = 1.0, include_gadgets: bool = true) -> bool:
	var changed: bool = false
	if weapon_controller != null:
		if weapon_controller.resupply_ammo(ratio):
			changed = true
	if include_gadgets:
		if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("resupply"):
			if bool(gadget_loadout.call("resupply", ratio)):
				changed = true
		elif has_ammo_pack_dispenser and ammo_pack_charges < max_ammo_pack_charges:
			ammo_pack_charges = mini(max_ammo_pack_charges, ammo_pack_charges + (1 if ratio < 1.0 else max_ammo_pack_charges))
			changed = true
	return changed


func use_repair_torch(delta: float, target: Node = null) -> float:
	if repair_torch == null or not is_instance_valid(repair_torch):
		return 0.0
	if part_damage != null and part_damage.is_destroyed():
		repair_torch.set_active(false)
		return 0.0

	var resolved_target: Node = target
	if resolved_target == null:
		resolved_target = _find_nearest_repair_target(repair_torch.repair_range)
	if resolved_target == null:
		repair_torch.set_active(false)
		return 0.0
	return repair_torch.try_repair_target(resolved_target, delta)


func deploy_ammo_pack() -> AmmoPack:
	if not has_ammo_pack_dispenser or ammo_pack_charges <= 0 or ammo_pack_cooldown > 0.0:
		return null
	if part_damage != null and part_damage.is_destroyed():
		return null

	var pack: AmmoPack = null
	if AMMO_PACK_SCENE != null:
		var node: Node = AMMO_PACK_SCENE.instantiate()
		if node is AmmoPack:
			pack = node as AmmoPack
		else:
			node.free()
	if pack == null:
		pack = AmmoPack.new()

	pack.team_id = team_id

	var ref_node: Node3D = upper_body if upper_body != null else self
	var basis_ref: Basis = ref_node.global_basis if ref_node.is_inside_tree() else ref_node.basis
	var forward: Vector3 = (-basis_ref.z)
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	else:
		forward = forward.normalized()

	var origin: Vector3 = global_position if is_inside_tree() else position
	var spawn_pos: Vector3 = origin + forward * 2.2 + Vector3(0.0, 0.35, 0.0)

	var spawn_parent: Node = _get_support_spawn_parent()
	if spawn_parent != null:
		spawn_parent.add_child(pack)
		if pack.is_inside_tree():
			pack.global_position = spawn_pos
		else:
			pack.position = spawn_pos
	else:
		pack.position = spawn_pos

	ammo_pack_charges = maxi(0, ammo_pack_charges - 1)
	ammo_pack_cooldown = maxf(0.0, ammo_pack_cooldown_time)
	ammo_pack_deployed.emit(pack)
	return pack


func _find_nearest_repair_target(max_range: float) -> Node:
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null

	var best_target: Node = null
	var best_dist: float = max_range + 0.001
	var my_pos: Vector3 = global_position

	for candidate: Node in tree.get_nodes_in_group("mechs"):
		if candidate == self or not is_instance_valid(candidate):
			continue
		if not (candidate is Node3D):
			continue
		if "team_id" in candidate and int(candidate.get("team_id")) != team_id:
			continue
		var cand_pdc: PartDamageComponent = null
		if candidate.has_method("get_part_damage_component"):
			cand_pdc = candidate.call("get_part_damage_component") as PartDamageComponent
		if cand_pdc != null and (cand_pdc.is_destroyed() or not cand_pdc.has_any_damage()):
			continue
		var dist: float = my_pos.distance_to((candidate as Node3D).global_position)
		if dist <= max_range and dist < best_dist:
			best_dist = dist
			best_target = candidate
	return best_target


func _get_support_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()


func get_mech_type() -> String:
	return mech_type


func get_mech_display_name() -> String:
	return mech_display_name


func get_role_id() -> String:
	return role_id


func get_speed_mps() -> float:
	return Vector2(velocity.x, velocity.z).length()


func is_drifting() -> bool:
	return false


func is_anchored() -> bool:
	return false


func get_gadget_loadout() -> Node:
	return gadget_loadout


func get_gadget_hud_state() -> Array:
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("get_gadget_hud_state"):
		var res: Variant = gadget_loadout.call("get_gadget_hud_state")
		if res is Array:
			return res as Array
	return []


func get_missile_warning_state() -> Dictionary:
	if gadget_loadout != null and is_instance_valid(gadget_loadout) and gadget_loadout.has_method("get_missile_warning_state"):
		var res: Variant = gadget_loadout.call("get_missile_warning_state")
		if res is Dictionary:
			return res as Dictionary
	return {
		"lock_target": null,
		"lock_progress": 0.0,
		"lock_ready": false,
		"incoming_missile": false,
		"incoming_distance": -1.0,
	}


func get_weapon_status() -> Dictionary:
	if weapon_controller != null:
		return weapon_controller.get_status()
	return {
		"weapon_id": "",
		"weapon_name": "None",
		"ammo_in_mag": 0,
		"mag_size": 0,
		"reserve_ammo": 0,
		"max_reserve_ammo": 0,
		"is_reloading": false,
		"reload_progress": 0.0,
		"effective_reload_time": 0.0,
		"out_of_ammo": true,
		"spread_deg": 0.0,
	}
