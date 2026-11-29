class_name GadgetLoadoutComponent
extends Node

signal gadget_activated(slot_key: String, gadget_id: String)
signal gadget_rejected(slot_key: String, gadget_id: String, reason: String)
signal missile_warning_changed(incoming: bool, distance: float)

const SELF_REPAIR_MAX_CHARGES: int = 2
const SELF_REPAIR_DURATION: float = 3.5
const SELF_REPAIR_HEAL_PER_SEC: float = 48.0
const SELF_REPAIR_COOLDOWN: float = 18.0

var mech: Node3D = null
var configured_role: String = ""

var javelin_launcher: JavelinLauncher = null
var flare_dispenser: FlareDispenser = null
var smoke_launcher: SmokeLauncher = null
var repair_torch: RepairTorch = null

# Heavy self-repair kit state
var has_self_repair: bool = false
var self_repair_charges: int = 0
var self_repair_active_timer: float = 0.0
var self_repair_cooldown: float = 0.0
var _self_repair_vfx: CPUParticles3D = null

# Support ammo pack flag
var has_ammo_pack: bool = false

# Active highlight flash timers per slot key
var _flash_timers: Dictionary = {}
var _feedback_message: String = ""
var _feedback_timer: float = 0.0

# Input edge detection
var _prev_q: bool = false
var _prev_e: bool = false
var _prev_f: bool = false
var _prev_flare: bool = false

# Incoming missile tracking
var _incoming_missile: bool = false
var _incoming_distance: float = 0.0
var _warning_sound_timer: float = 0.0
var _notified_missiles: Array = []


func setup(owner_mech: Node) -> void:
	mech = owner_mech as Node3D
	if mech == null:
		return
	var role: String = _resolve_role_id()
	_configure_for_role(role)


func reconfigure_for_role(role_id: String) -> void:
	_configure_for_role(role_id.to_lower().strip_edges())


func process_input(input_state: MechInputState, delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if mech == null or not is_instance_valid(mech):
		return

	# Auto-reconfigure if preset changed role_id after _ready()
	var current_role: String = _resolve_role_id()
	if current_role != configured_role:
		_configure_for_role(current_role)

	# Decay visual flash timers & feedback
	for k in _flash_timers.keys():
		_flash_timers[k] = maxf(0.0, float(_flash_timers[k]) - dt)
	if _feedback_timer > 0.0:
		_feedback_timer = maxf(0.0, _feedback_timer - dt)
		if _feedback_timer <= 0.0:
			_feedback_message = ""

	# Tick cooldowns & passive lock-on
	if flare_dispenser != null and is_instance_valid(flare_dispenser):
		flare_dispenser.update_cooldown(dt)

	if smoke_launcher != null and is_instance_valid(smoke_launcher):
		smoke_launcher.update_cooldown(dt)

	_update_self_repair(dt)
	_update_incoming_missile_warning(dt)

	if _is_mech_destroyed():
		if repair_torch != null and is_instance_valid(repair_torch):
			repair_torch.set_active(false)
		return

	# Passive Javelin lock-on update
	if javelin_launcher != null and is_instance_valid(javelin_launcher):
		javelin_launcher.is_player_controlled = _is_player_controlled()
		var aim_origin: Vector3 = _get_aim_origin()
		var aim_dir: Vector3 = _get_aim_direction(input_state)
		javelin_launcher.update_launcher(dt, aim_origin, aim_dir)

	if input_state == null:
		return

	var q_now: bool = input_state.use_gadget_q
	var e_now: bool = input_state.use_gadget_e
	var f_now: bool = input_state.use_gadget_f
	var x_now: bool = input_state.use_flare

	var q_just_pressed: bool = q_now and not _prev_q
	var e_just_pressed: bool = e_now and not _prev_e
	var f_just_pressed: bool = f_now and not _prev_f
	var x_just_pressed: bool = x_now and not _prev_flare

	_prev_q = q_now
	_prev_e = e_now
	_prev_f = f_now
	_prev_flare = x_now

	# [X] Common Flare Dispenser (all roles)
	if x_just_pressed:
		_try_use_flare()

	# Role-specific Q / E / F slots
	match configured_role:
		"heavy":
			if q_just_pressed:
				_try_use_javelin()
			if e_just_pressed:
				_try_use_self_repair()
		"support":
			_handle_repair_torch_input(q_now, q_just_pressed, dt)
			if e_just_pressed:
				_try_use_smoke()
			if f_just_pressed:
				_try_use_ammo_pack()
		_:
			# assault / recon / default
			if q_just_pressed:
				_try_use_javelin()
			if e_just_pressed:
				_try_use_smoke()


func notify_incoming_missile(missile: Node3D) -> void:
	if missile != null and is_instance_valid(missile) and not _notified_missiles.has(missile):
		_notified_missiles.append(missile)


func resupply_gadgets(ratio: float = 1.0) -> bool:
	var changed: bool = false
	if flare_dispenser != null and is_instance_valid(flare_dispenser):
		if flare_dispenser.resupply(1 if ratio < 1.0 else -1) > 0:
			changed = true
	if javelin_launcher != null and is_instance_valid(javelin_launcher):
		if javelin_launcher.resupply(1 if ratio < 1.0 else -1) > 0:
			changed = true
	if smoke_launcher != null and is_instance_valid(smoke_launcher):
		if smoke_launcher.resupply(1 if ratio < 1.0 else -1) > 0:
			changed = true
	if has_self_repair and self_repair_charges < SELF_REPAIR_MAX_CHARGES:
		self_repair_charges = mini(SELF_REPAIR_MAX_CHARGES, self_repair_charges + (1 if ratio < 1.0 else SELF_REPAIR_MAX_CHARGES))
		changed = true
	return changed


func get_gadget_hud_state() -> Array[Dictionary]:
	var slots: Array[Dictionary] = []

	match configured_role:
		"heavy":
			slots.append(_build_javelin_slot("Q", "JAVELIN x2"))
			slots.append(_build_self_repair_slot("E"))
		"support":
			slots.append(_build_repair_torch_slot("Q"))
			slots.append(_build_smoke_slot("E"))
			slots.append(_build_ammo_pack_slot("F"))
		_:
			slots.append(_build_javelin_slot("Q", "JAVELIN"))
			slots.append(_build_smoke_slot("E"))

	slots.append(_build_flare_slot("X"))
	return slots


func get_missile_warning_state() -> Dictionary:
	var lock_target: Node3D = null
	var lock_target_name: String = ""
	var lock_progress: float = 0.0
	var lock_ready: bool = false
	var has_javelin: bool = javelin_launcher != null and is_instance_valid(javelin_launcher)

	if has_javelin:
		var ls: Dictionary = javelin_launcher.get_lock_state()
		lock_target = ls.get("lock_target", null) as Node3D
		lock_target_name = str(ls.get("lock_target_name", ""))
		lock_progress = float(ls.get("lock_progress", 0.0))
		lock_ready = bool(ls.get("lock_ready", false))

	return {
		"lock_target": lock_target,
		"lock_target_name": lock_target_name,
		"lock_progress": lock_progress,
		"lock_ready": lock_ready,
		"has_javelin": has_javelin,
		"incoming_missile": _incoming_missile,
		"incoming_distance": _incoming_distance,
		"feedback_message": _feedback_message,
	}


func _configure_for_role(role: String) -> void:
	configured_role = role if not role.is_empty() else "assault"
	var mount_parent: Node3D = _get_mount_parent()

	# Clean up component-owned JavelinLauncher when switching roles
	if javelin_launcher != null and is_instance_valid(javelin_launcher):
		javelin_launcher.queue_free()
	javelin_launcher = null

	has_self_repair = false
	self_repair_charges = 0
	self_repair_active_timer = 0.0
	self_repair_cooldown = 0.0
	has_ammo_pack = false
	smoke_launcher = null
	repair_torch = null

	# All ATs get FlareDispenser [X]
	if flare_dispenser == null or not is_instance_valid(flare_dispenser):
		flare_dispenser = FlareDispenser.new()
		flare_dispenser.name = "FlareDispenser"
		flare_dispenser.position = Vector3(0.0, 1.1, 0.5)
		flare_dispenser.set_owner_body(mech)
		mount_parent.add_child(flare_dispenser)
	else:
		flare_dispenser.set_owner_body(mech)

	match configured_role:
		"heavy":
			javelin_launcher = JavelinLauncher.new()
			javelin_launcher.name = "JavelinLauncher"
			javelin_launcher.position = Vector3(0.65, 1.35, -0.15)
			javelin_launcher.set_owner_body(mech)
			javelin_launcher.configure(2, 240.0, 18.0)
			mount_parent.add_child(javelin_launcher)

			has_self_repair = true
			self_repair_charges = SELF_REPAIR_MAX_CHARGES
			_ensure_self_repair_vfx()

		"support":
			repair_torch = _acquire_or_create_repair_torch(mount_parent)
			smoke_launcher = _acquire_or_create_smoke_launcher(mount_parent)
			has_ammo_pack = true
			if "has_ammo_pack_dispenser" in mech and not bool(mech.get("has_ammo_pack_dispenser")):
				mech.set("has_ammo_pack_dispenser", true)
				var max_c: int = int(mech.get("max_ammo_pack_charges")) if "max_ammo_pack_charges" in mech else 2
				mech.set("ammo_pack_charges", max_c)

		_:
			# assault / recon
			javelin_launcher = JavelinLauncher.new()
			javelin_launcher.name = "JavelinLauncher"
			javelin_launcher.position = Vector3(0.55, 1.25, -0.15)
			javelin_launcher.set_owner_body(mech)
			javelin_launcher.configure(1, 165.0, 15.0)
			mount_parent.add_child(javelin_launcher)

			smoke_launcher = _acquire_or_create_smoke_launcher(mount_parent)


func _acquire_or_create_smoke_launcher(mount_parent: Node3D) -> SmokeLauncher:
	if "smoke_launcher" in mech:
		var existing: Variant = mech.get("smoke_launcher")
		if existing is SmokeLauncher and is_instance_valid(existing):
			return existing as SmokeLauncher
	var child_smoke: SmokeLauncher = mount_parent.get_node_or_null("SmokeLauncher") as SmokeLauncher
	if child_smoke != null:
		return child_smoke
	var created := SmokeLauncher.new()
	created.name = "SmokeLauncher"
	created.position = Vector3(0.0, 0.85, -0.35)
	created.set_owner_body(mech)
	mount_parent.add_child(created)
	if "smoke_launcher" in mech:
		mech.set("smoke_launcher", created)
	return created


func _acquire_or_create_repair_torch(mount_parent: Node3D) -> RepairTorch:
	if "repair_torch" in mech:
		var existing: Variant = mech.get("repair_torch")
		if existing is RepairTorch and is_instance_valid(existing):
			return existing as RepairTorch
	var child_torch: RepairTorch = mount_parent.get_node_or_null("RepairTorch") as RepairTorch
	if child_torch != null:
		return child_torch
	var created := RepairTorch.new()
	created.name = "RepairTorch"
	created.position = Vector3(-0.7, 0.35, -0.45)
	created.set_owner_body(mech)
	mount_parent.add_child(created)
	if "repair_torch" in mech:
		mech.set("repair_torch", created)
	return created


func _try_use_flare() -> void:
	if flare_dispenser == null or not is_instance_valid(flare_dispenser):
		return
	if not flare_dispenser.can_deploy():
		var reason: String = flare_dispenser.get_unavailable_reason()
		_set_feedback("FLARE: %s" % reason)
		gadget_rejected.emit("X", "flare", reason)
		return
	var flares: Array = flare_dispenser.deploy_flares()
	if not flares.is_empty():
		_flash_timers["X"] = 0.65
		_set_feedback("FLARES DEPLOYED!")
		gadget_activated.emit("X", "flare")


func _try_use_javelin() -> void:
	if javelin_launcher == null or not is_instance_valid(javelin_launcher):
		return
	if not javelin_launcher.can_fire():
		var reason: String = javelin_launcher.get_unavailable_reason()
		_set_feedback("JAVELIN: %s" % reason)
		gadget_rejected.emit("Q", "javelin", reason)
		return
	var missile: JavelinMissile = javelin_launcher.fire_javelin()
	if missile != null:
		_flash_timers["Q"] = 0.75
		_set_feedback("JAVELIN LAUNCHED!")
		gadget_activated.emit("Q", "javelin")


func _try_use_smoke() -> void:
	if smoke_launcher == null or not is_instance_valid(smoke_launcher):
		return
	if not smoke_launcher.can_fire():
		var reason: String = "NO AMMO" if smoke_launcher.current_charges <= 0 else "CD %.1fs" % smoke_launcher.cooldown_remaining
		_set_feedback("SMOKE: %s" % reason)
		gadget_rejected.emit("E", "smoke", reason)
		return
	var cloud: SmokeCloud = smoke_launcher.fire_smoke()
	if cloud != null:
		_flash_timers["E"] = 0.65
		_play_audio("play_turnpick_retract", mech.global_position if mech.is_inside_tree() else mech.position)
		_set_feedback("SMOKE DEPLOYED")
		gadget_activated.emit("E", "smoke")


func _try_use_self_repair() -> void:
	if not has_self_repair:
		return
	if self_repair_active_timer > 0.0:
		return
	if self_repair_charges <= 0:
		_set_feedback("REPAIR KIT: NO CHARGES")
		gadget_rejected.emit("E", "self_repair", "NO CHARGES")
		return
	if self_repair_cooldown > 0.0:
		var reason: String = "CD %.1fs" % self_repair_cooldown
		_set_feedback("REPAIR KIT: %s" % reason)
		gadget_rejected.emit("E", "self_repair", reason)
		return
	var pdc: PartDamageComponent = _get_part_damage()
	if pdc != null and not pdc.has_any_damage():
		_set_feedback("REPAIR KIT: FULL HP")
		gadget_rejected.emit("E", "self_repair", "FULL HP")
		return

	self_repair_charges = maxi(0, self_repair_charges - 1)
	self_repair_active_timer = SELF_REPAIR_DURATION
	self_repair_cooldown = SELF_REPAIR_COOLDOWN
	_flash_timers["E"] = SELF_REPAIR_DURATION
	_play_audio("play_radio_chirp", Vector3.ZERO)
	_set_feedback("EMERGENCY REPAIR ACTIVE")
	gadget_activated.emit("E", "self_repair")


func _handle_repair_torch_input(is_held: bool, just_pressed: bool, delta: float) -> void:
	if repair_torch == null or not is_instance_valid(repair_torch):
		return
	if not is_held:
		if repair_torch.is_active:
			repair_torch.set_active(false)
		return
	if repair_torch.is_overheated:
		if just_pressed:
			_set_feedback("REPAIR TORCH: OVERHEATED")
			gadget_rejected.emit("Q", "repair_torch", "OVERHEATED")
		return
	var healed: float = 0.0
	if mech.has_method("use_repair_torch"):
		healed = float(mech.call("use_repair_torch", delta))
	if healed > 0.0:
		_flash_timers["Q"] = 0.2
		if just_pressed:
			gadget_activated.emit("Q", "repair_torch")
	elif just_pressed:
		_set_feedback("REPAIR TORCH: NO DAMAGED ALLY IN RANGE")
		gadget_rejected.emit("Q", "repair_torch", "NO ALLY")


func _try_use_ammo_pack() -> void:
	if not has_ammo_pack:
		return
	var charges: int = int(mech.get("ammo_pack_charges")) if "ammo_pack_charges" in mech else 0
	var cd: float = float(mech.get("ammo_pack_cooldown")) if "ammo_pack_cooldown" in mech else 0.0
	if charges <= 0:
		_set_feedback("AMMO PACK: EMPTY")
		gadget_rejected.emit("F", "ammo_pack", "EMPTY")
		return
	if cd > 0.0:
		var reason: String = "CD %.1fs" % cd
		_set_feedback("AMMO PACK: %s" % reason)
		gadget_rejected.emit("F", "ammo_pack", reason)
		return
	if mech.has_method("deploy_ammo_pack"):
		var pack: Variant = mech.call("deploy_ammo_pack")
		if pack != null:
			_flash_timers["F"] = 0.65
			_play_audio("play_shell_clink", mech.global_position if mech.is_inside_tree() else mech.position)
			_set_feedback("AMMO PACK DROPPED")
			gadget_activated.emit("F", "ammo_pack")


func _update_self_repair(dt: float) -> void:
	if not has_self_repair:
		return
	if self_repair_cooldown > 0.0 and self_repair_active_timer <= 0.0:
		self_repair_cooldown = maxf(0.0, self_repair_cooldown - dt)
	if self_repair_active_timer > 0.0:
		self_repair_active_timer = maxf(0.0, self_repair_active_timer - dt)
		if mech.has_method("repair_all"):
			mech.call("repair_all", SELF_REPAIR_HEAL_PER_SEC * dt)
		if _self_repair_vfx != null and is_instance_valid(_self_repair_vfx):
			_self_repair_vfx.emitting = true
	else:
		if _self_repair_vfx != null and is_instance_valid(_self_repair_vfx):
			_self_repair_vfx.emitting = false


func _update_incoming_missile_warning(dt: float) -> void:
	var prev_incoming: bool = _incoming_missile
	var found: bool = false
	var closest_dist: float = INF

	# Clean up invalid notified missiles
	for i in range(_notified_missiles.size() - 1, -1, -1):
		if not is_instance_valid(_notified_missiles[i]):
			_notified_missiles.remove_at(i)

	var candidates: Array = _notified_missiles.duplicate()
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			for m in tree.get_nodes_in_group("incoming_missiles"):
				if not candidates.has(m):
					candidates.append(m)

	var my_pos: Vector3 = mech.global_position if mech.is_inside_tree() else mech.position
	for m in candidates:
		if not (m is Node3D) or not is_instance_valid(m):
			continue
		if m.has_method("is_targeting") and bool(m.call("is_targeting", mech)):
			found = true
			var m_pos: Vector3 = (m as Node3D).global_position if (m as Node3D).is_inside_tree() else (m as Node3D).position
			closest_dist = minf(closest_dist, my_pos.distance_to(m_pos))

	_incoming_missile = found
	_incoming_distance = closest_dist if found else 0.0

	if _incoming_missile != prev_incoming:
		missile_warning_changed.emit(_incoming_missile, _incoming_distance)

	if _incoming_missile and _is_player_controlled():
		_warning_sound_timer -= dt
		if _warning_sound_timer <= 0.0:
			_warning_sound_timer = 0.55
			_play_audio("play_missile_warning", Vector3.ZERO)
	else:
		_warning_sound_timer = 0.0


func _build_javelin_slot(key: String, label_name: String) -> Dictionary:
	if javelin_launcher == null or not is_instance_valid(javelin_launcher):
		return _empty_slot(key, "javelin", label_name)
	var st: Dictionary = javelin_launcher.get_status()
	return {
		"key": key,
		"id": "javelin",
		"name": label_name,
		"ammo": int(st.get("ammo", 0)),
		"max_ammo": int(st.get("max_ammo", 1)),
		"cooldown_ratio": float(st.get("cooldown_ratio", 0.0)),
		"ready": bool(st.get("can_fire", false)),
		"active": float(_flash_timers.get(key, 0.0)) > 0.0 or bool(st.get("lock_ready", false)),
		"status_text": str(st.get("status_text", "NO LOCK")),
	}


func _build_smoke_slot(key: String) -> Dictionary:
	if smoke_launcher == null or not is_instance_valid(smoke_launcher):
		return _empty_slot(key, "smoke", "SMOKE")
	var cd_ratio: float = clampf(smoke_launcher.cooldown_remaining / maxf(smoke_launcher.cooldown_time, 0.01), 0.0, 1.0)
	var status_txt: String = "READY"
	if smoke_launcher.current_charges <= 0:
		status_txt = "EMPTY"
	elif smoke_launcher.cooldown_remaining > 0.0:
		status_txt = "CD %.1fs" % smoke_launcher.cooldown_remaining
	return {
		"key": key,
		"id": "smoke",
		"name": "SMOKE",
		"ammo": smoke_launcher.current_charges,
		"max_ammo": smoke_launcher.max_charges,
		"cooldown_ratio": cd_ratio,
		"ready": smoke_launcher.can_fire(),
		"active": float(_flash_timers.get(key, 0.0)) > 0.0,
		"status_text": status_txt,
	}


func _build_self_repair_slot(key: String) -> Dictionary:
	var active: bool = self_repair_active_timer > 0.0
	var cd_ratio: float = 0.0
	var status_txt: String = "READY"
	if active:
		cd_ratio = clampf(self_repair_active_timer / SELF_REPAIR_DURATION, 0.0, 1.0)
		status_txt = "REPAIRING %.1fs" % self_repair_active_timer
	elif self_repair_charges <= 0:
		status_txt = "EMPTY"
	elif self_repair_cooldown > 0.0:
		cd_ratio = clampf(self_repair_cooldown / SELF_REPAIR_COOLDOWN, 0.0, 1.0)
		status_txt = "CD %.1fs" % self_repair_cooldown
	return {
		"key": key,
		"id": "self_repair",
		"name": "REPAIR KIT",
		"ammo": self_repair_charges,
		"max_ammo": SELF_REPAIR_MAX_CHARGES,
		"cooldown_ratio": cd_ratio,
		"ready": not active and self_repair_charges > 0 and self_repair_cooldown <= 0.0,
		"active": active,
		"status_text": status_txt,
	}


func _build_repair_torch_slot(key: String) -> Dictionary:
	if repair_torch == null or not is_instance_valid(repair_torch):
		return _empty_slot(key, "repair_torch", "REPAIR TORCH")
	var heat_ratio: float = clampf(repair_torch.current_heat / maxf(repair_torch.max_heat, 1.0), 0.0, 1.0)
	var status_txt: String = "HOLD"
	if repair_torch.is_overheated:
		status_txt = "OVERHEAT"
	elif repair_torch.is_active:
		status_txt = "REPAIRING"
	return {
		"key": key,
		"id": "repair_torch",
		"name": "REPAIR TORCH",
		"ammo": int(round((1.0 - heat_ratio) * 100.0)),
		"max_ammo": 100,
		"cooldown_ratio": heat_ratio,
		"ready": not repair_torch.is_overheated,
		"active": repair_torch.is_active,
		"status_text": status_txt,
	}


func _build_ammo_pack_slot(key: String) -> Dictionary:
	var charges: int = int(mech.get("ammo_pack_charges")) if "ammo_pack_charges" in mech else 0
	var max_charges: int = int(mech.get("max_ammo_pack_charges")) if "max_ammo_pack_charges" in mech else 2
	var cd: float = float(mech.get("ammo_pack_cooldown")) if "ammo_pack_cooldown" in mech else 0.0
	var cd_max: float = float(mech.get("ammo_pack_cooldown_time")) if "ammo_pack_cooldown_time" in mech else 12.0
	var cd_ratio: float = clampf(cd / maxf(cd_max, 0.01), 0.0, 1.0)
	var status_txt: String = "READY"
	if charges <= 0:
		status_txt = "EMPTY"
	elif cd > 0.0:
		status_txt = "CD %.1fs" % cd
	return {
		"key": key,
		"id": "ammo_pack",
		"name": "AMMO PACK",
		"ammo": charges,
		"max_ammo": max_charges,
		"cooldown_ratio": cd_ratio,
		"ready": charges > 0 and cd <= 0.0,
		"active": float(_flash_timers.get(key, 0.0)) > 0.0,
		"status_text": status_txt,
	}


func _build_flare_slot(key: String) -> Dictionary:
	if flare_dispenser == null or not is_instance_valid(flare_dispenser):
		return _empty_slot(key, "flare", "FLARE")
	var st: Dictionary = flare_dispenser.get_status()
	return {
		"key": key,
		"id": "flare",
		"name": "FLARE",
		"ammo": int(st.get("current_charges", 0)),
		"max_ammo": int(st.get("max_charges", 3)),
		"cooldown_ratio": float(st.get("cooldown_ratio", 0.0)),
		"ready": bool(st.get("can_deploy", false)),
		"active": float(_flash_timers.get(key, 0.0)) > 0.0 or _incoming_missile,
		"status_text": "DEPLOY!" if _incoming_missile and bool(st.get("can_deploy", false)) else str(st.get("status_text", "READY")),
	}


func _empty_slot(key: String, id: String, label_name: String) -> Dictionary:
	return {
		"key": key,
		"id": id,
		"name": label_name,
		"ammo": 0,
		"max_ammo": 0,
		"cooldown_ratio": 0.0,
		"ready": false,
		"active": false,
		"status_text": "N/A",
	}


func _ensure_self_repair_vfx() -> void:
	if _self_repair_vfx != null and is_instance_valid(_self_repair_vfx):
		return
	var mount_parent: Node3D = _get_mount_parent()
	_self_repair_vfx = CPUParticles3D.new()
	_self_repair_vfx.name = "SelfRepairVFX"
	_self_repair_vfx.emitting = false
	_self_repair_vfx.amount = 20
	_self_repair_vfx.lifetime = 0.65
	_self_repair_vfx.local_coords = false
	_self_repair_vfx.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_self_repair_vfx.emission_sphere_radius = 1.4
	_self_repair_vfx.direction = Vector3(0.0, 1.0, 0.0)
	_self_repair_vfx.spread = 45.0
	_self_repair_vfx.gravity = Vector3(0.0, 1.5, 0.0)
	_self_repair_vfx.initial_velocity_min = 0.8
	_self_repair_vfx.initial_velocity_max = 2.4
	var box := BoxMesh.new()
	box.size = Vector3(0.12, 0.12, 0.12)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.32, 0.96, 0.62, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.22, 0.92, 0.56, 1.0)
	mat.emission_energy_multiplier = 3.6
	box.material = mat
	_self_repair_vfx.mesh = box
	mount_parent.add_child(_self_repair_vfx)


func _resolve_role_id() -> String:
	if mech == null or not is_instance_valid(mech):
		return "assault"
	if mech.has_method("get_role_id"):
		return str(mech.call("get_role_id")).to_lower().strip_edges()
	if "role_id" in mech:
		return str(mech.get("role_id")).to_lower().strip_edges()
	return "assault"


func _get_mount_parent() -> Node3D:
	if mech != null and is_instance_valid(mech):
		var ub: Node3D = mech.get_node_or_null("UpperBody") as Node3D
		if ub != null:
			return ub
		return mech
	return null


func _get_aim_origin() -> Vector3:
	var base_pos: Vector3 = mech.global_position if mech.is_inside_tree() else mech.position
	return base_pos + Vector3(0.0, 2.2, 0.0)


func _get_aim_direction(input_state: MechInputState) -> Vector3:
	if input_state != null and input_state.has_aim_point:
		var delta_vec: Vector3 = input_state.aim_world_point - _get_aim_origin()
		if delta_vec.length_squared() > 0.01:
			return delta_vec.normalized()
	if input_state != null:
		var yaw_basis: Basis = Basis(Vector3.UP, input_state.aim_yaw) * Basis(Vector3.RIGHT, input_state.aim_pitch)
		return (-yaw_basis.z).normalized()
	var ref_node: Node3D = _get_mount_parent()
	if ref_node != null:
		var b: Basis = ref_node.global_basis if ref_node.is_inside_tree() else ref_node.basis
		return (-b.z).normalized()
	return Vector3.FORWARD


func _get_part_damage() -> PartDamageComponent:
	if mech != null and is_instance_valid(mech) and mech.has_method("get_part_damage_component"):
		return mech.call("get_part_damage_component") as PartDamageComponent
	return null


func _is_mech_destroyed() -> bool:
	var pdc: PartDamageComponent = _get_part_damage()
	return pdc != null and pdc.is_destroyed()


func _is_player_controlled() -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if "team_id" in mech and int(mech.get("team_id")) != 0:
		return false
	if mech.get_node_or_null("MechAIController") != null:
		return false
	for child in mech.get_children():
		if child is MechAIController:
			return false
	return true


func _set_feedback(msg: String) -> void:
	_feedback_message = msg
	_feedback_timer = 1.8


func _play_audio(method_name: String, world_pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group("audio_manager"):
		if node.has_method(method_name):
			if method_name == "play_missile_warning" or method_name == "play_radio_chirp":
				node.call(method_name)
			else:
				node.call(method_name, world_pos)
