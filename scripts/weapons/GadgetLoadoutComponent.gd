class_name GadgetLoadoutComponent
extends Node

signal gadget_activated(slot_key: String, gadget_id: String)
signal gadget_rejected(slot_key: String, gadget_id: String, reason: String)
signal missile_warning_changed(incoming: bool, distance: float)

# Q-slot primary gadgets (4)
const GADGET_ROLLER_BOOST := "roller_boost"
const GADGET_JAVELIN := "javelin"
const GADGET_SELF_REPAIR := "self_repair"
const GADGET_REPAIR_TORCH := "repair_torch"

# X-slot tactical support gadgets (4)
const GADGET_FLARE := "flare"
const GADGET_SMOKE := "smoke"
const GADGET_RECON_SENSOR := "recon_sensor"
const GADGET_AMMO_PACK := "ammo_pack"

const ALL_Q_GADGETS: Array[String] = [
	GADGET_ROLLER_BOOST,
	GADGET_JAVELIN,
	GADGET_SELF_REPAIR,
	GADGET_REPAIR_TORCH,
]

const Q_GADGET_CATALOG: Array[Dictionary] = [
	{
		"id": GADGET_ROLLER_BOOST,
		"name": "ローラー過給ブースター",
		"short_name": "OVERDRIVE",
		"summary": "5秒間、移動速度1.45倍＆旋回強化（CD 18s・回数無制限）",
	},
	{
		"id": GADGET_JAVELIN,
		"name": "ジャベリンミサイル",
		"short_name": "JAVELIN",
		"summary": "Q長押しで目視ロック→赤ロックで離して発射（2発・補給制・対タレット高倍率）",
	},
	{
		"id": GADGET_SELF_REPAIR,
		"name": "緊急修理キット",
		"short_name": "REPAIR KIT",
		"summary": "自機のHP回復＋部位破損を応急復旧（2回・補給制・CD 18s）",
	},
	{
		"id": GADGET_REPAIR_TORCH,
		"name": "リペアトーチ",
		"short_name": "REPAIR TORCH",
		"summary": "Q長押しで近距離の味方ATを修理・部位復旧（熱量制）",
	},
]

const ALL_X_GADGETS: Array[String] = [
	GADGET_FLARE,
	GADGET_SMOKE,
	GADGET_RECON_SENSOR,
	GADGET_AMMO_PACK,
]

const X_GADGET_CATALOG: Array[Dictionary] = [
	{
		"id": GADGET_FLARE,
		"name": "フレア・チャフ",
		"short_name": "FLARE",
		"summary": "ミサイルロック解除＆誘導かく乱（3回・CD 12s・視界遮断なし）",
	},
	{
		"id": GADGET_SMOKE,
		"name": "光学スモーク",
		"short_name": "SMOKE",
		"summary": "小型煙幕で視界・ミニマップを遮断（2回・CD 19s・持続6.5s・ミサイル無効）",
	},
	{
		"id": GADGET_RECON_SENSOR,
		"name": "索敵センサー",
		"short_name": "RECON SENSOR",
		"summary": "足元に設置し半径35m内の敵を14秒間探知（2個・CD 18s・破壊可能）",
	},
	{
		"id": GADGET_AMMO_PACK,
		"name": "弾薬サプライパック",
		"short_name": "AMMO PACK",
		"summary": "設置型。自機と味方の主兵装・Q/Xガジェットを補給（2個・補給制）",
	},
]

const SELF_REPAIR_MAX_CHARGES: int = 2
const SELF_REPAIR_DURATION: float = 3.5
const SELF_REPAIR_HEAL_PER_SEC: float = 48.0
const SELF_REPAIR_COOLDOWN: float = 18.0

const ROLLER_BOOST_DURATION: float = 5.0
const ROLLER_BOOST_COOLDOWN: float = 18.0
const ROLLER_BOOST_SPEED_MULT: float = 1.45
const ROLLER_BOOST_TURN_MULT: float = 1.35

const RECON_SENSOR_MAX_CHARGES: int = 2
const RECON_SENSOR_COOLDOWN: float = 18.0
const RECON_SENSOR_RADIUS: float = 35.0
const RECON_SENSOR_DURATION: float = 14.0
const RECON_SENSOR_MAX_HP: float = 70.0

var mech: Node3D = null
var configured_role: String = ""
var equipped_q_gadget: String = ""
var equipped_x_gadget: String = ""
var _explicit_q_gadget: bool = false
var _explicit_x_gadget: bool = false

# Q-slot components
var javelin_launcher: JavelinLauncher = null
var repair_torch: RepairTorch = null

# X-slot components
var flare_dispenser: FlareDispenser = null
var smoke_dispenser: ChaffSmokeDispenser = null
var chaff_smoke_dispenser: ChaffSmokeDispenser = null

# Self-repair kit state (Q)
var has_self_repair: bool = false
var self_repair_charges: int = 0
var self_repair_active_timer: float = 0.0
var self_repair_cooldown: float = 0.0
var _self_repair_vfx: CPUParticles3D = null

# Roller overdrive boost state (Q)
var has_roller_boost: bool = false
var roller_boost_active_timer: float = 0.0
var roller_boost_cooldown: float = 0.0
var _roller_boost_vfx: CPUParticles3D = null

# Recon sensor state (X)
var has_recon_sensor: bool = false
var recon_sensor_charges: int = 0
var recon_sensor_cooldown: float = 0.0

# Ammo pack state (X)
var has_ammo_pack: bool = false

# Active highlight flash timers per slot key
var _flash_timers: Dictionary = {}
var _feedback_message: String = ""
var _feedback_timer: float = 0.0

# Input edge detection
var _prev_q: bool = false
var _prev_x: bool = false

# Incoming missile tracking
var _incoming_missile: bool = false
var _incoming_distance: float = 0.0
var _warning_sound_timer: float = 0.0
var _notified_missiles: Array = []


static func get_default_q_gadget_for_role(role_id: String) -> String:
	match role_id.to_lower().strip_edges():
		"heavy", "vanguard":
			return GADGET_SELF_REPAIR
		"support":
			return GADGET_REPAIR_TORCH
		"striker":
			return GADGET_ROLLER_BOOST
		_:
			return GADGET_ROLLER_BOOST


static func get_default_x_gadget_for_role(role_id: String) -> String:
	match role_id.to_lower().strip_edges():
		"heavy":
			return GADGET_AMMO_PACK
		"support":
			return GADGET_SMOKE
		"striker", "vanguard":
			return GADGET_FLARE
		_:
			return GADGET_FLARE


static func is_valid_q_gadget(gadget_id: String) -> bool:
	return ALL_Q_GADGETS.has(gadget_id.to_lower().strip_edges())


static func is_valid_x_gadget(gadget_id: String) -> bool:
	return ALL_X_GADGETS.has(gadget_id.to_lower().strip_edges())


func setup(owner_mech: Node, q_gadget_override: String = "", x_gadget_override: String = "") -> void:
	mech = owner_mech as Node3D
	if mech == null:
		return
	var role: String = _resolve_role_id()
	configured_role = role if not role.is_empty() else "assault"

	var chosen_q: String = q_gadget_override.to_lower().strip_edges()
	if not chosen_q.is_empty() and is_valid_q_gadget(chosen_q):
		_explicit_q_gadget = true
		_configure_q_gadget(chosen_q)
	elif _explicit_q_gadget and is_valid_q_gadget(equipped_q_gadget):
		_configure_q_gadget(equipped_q_gadget)
	else:
		_explicit_q_gadget = false
		_configure_q_gadget(get_default_q_gadget_for_role(configured_role))

	var chosen_x: String = x_gadget_override.to_lower().strip_edges()
	if not chosen_x.is_empty() and is_valid_x_gadget(chosen_x):
		_explicit_x_gadget = true
		_configure_x_gadget(chosen_x)
	elif _explicit_x_gadget and is_valid_x_gadget(equipped_x_gadget):
		_configure_x_gadget(equipped_x_gadget)
	else:
		_explicit_x_gadget = false
		_configure_x_gadget(get_default_x_gadget_for_role(configured_role))


func configure_for_mech(owner_mech: Node, q_gadget_override: String = "", x_gadget_override: String = "") -> void:
	setup(owner_mech, q_gadget_override, x_gadget_override)


func reconfigure_for_role(role_id: String) -> void:
	configured_role = role_id.to_lower().strip_edges()
	if configured_role.is_empty():
		configured_role = "assault"
	if not _explicit_q_gadget:
		_configure_q_gadget(get_default_q_gadget_for_role(configured_role))
	if not _explicit_x_gadget:
		_configure_x_gadget(get_default_x_gadget_for_role(configured_role))


func set_q_gadget(gadget_id: String) -> void:
	var norm: String = gadget_id.to_lower().strip_edges()
	if not is_valid_q_gadget(norm):
		norm = get_default_q_gadget_for_role(_resolve_role_id())
	_explicit_q_gadget = true
	_configure_q_gadget(norm)


func get_q_gadget() -> String:
	return equipped_q_gadget


func set_x_gadget(gadget_id: String) -> void:
	var norm: String = gadget_id.to_lower().strip_edges()
	if not is_valid_x_gadget(norm):
		norm = get_default_x_gadget_for_role(_resolve_role_id())
	_explicit_x_gadget = true
	_configure_x_gadget(norm)


func get_x_gadget() -> String:
	return equipped_x_gadget


func is_roller_boost_active() -> bool:
	return has_roller_boost and roller_boost_active_timer > 0.0


func get_move_speed_multiplier() -> float:
	return ROLLER_BOOST_SPEED_MULT if is_roller_boost_active() else 1.0


func get_turn_speed_multiplier() -> float:
	return ROLLER_BOOST_TURN_MULT if is_roller_boost_active() else 1.0


func process_input(input_state: MechInputState, delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if mech == null or not is_instance_valid(mech):
		return

	# Auto-reconfigure default gadgets if role changed and no explicit override was set
	var current_role: String = _resolve_role_id()
	if current_role != configured_role:
		configured_role = current_role
		if not _explicit_q_gadget:
			_configure_q_gadget(get_default_q_gadget_for_role(configured_role))
		if not _explicit_x_gadget:
			_configure_x_gadget(get_default_x_gadget_for_role(configured_role))

	# Decay visual flash timers & feedback
	for k in _flash_timers.keys():
		_flash_timers[k] = maxf(0.0, float(_flash_timers[k]) - dt)
	if _feedback_timer > 0.0:
		_feedback_timer = maxf(0.0, _feedback_timer - dt)
		if _feedback_timer <= 0.0:
			_feedback_message = ""

	# Tick X-slot cooldowns
	if flare_dispenser != null and is_instance_valid(flare_dispenser):
		flare_dispenser.update_cooldown(dt)
	if smoke_dispenser != null and is_instance_valid(smoke_dispenser):
		smoke_dispenser.update_cooldown(dt)
	if recon_sensor_cooldown > 0.0:
		recon_sensor_cooldown = maxf(0.0, recon_sensor_cooldown - dt)

	_update_self_repair(dt)
	_update_roller_boost(dt)
	_update_incoming_missile_warning(dt)

	if _is_mech_destroyed():
		if repair_torch != null and is_instance_valid(repair_torch):
			repair_torch.set_active(false)
		if javelin_launcher != null and is_instance_valid(javelin_launcher):
			javelin_launcher.cancel_lock()
		_prev_q = false
		_prev_x = false
		return

	if input_state == null:
		if javelin_launcher != null and is_instance_valid(javelin_launcher):
			javelin_launcher.update_launcher(dt, _get_aim_origin(), _get_aim_direction(null), false)
		return

	var q_now: bool = input_state.use_gadget_q
	var x_now: bool = input_state.use_flare

	var q_just_pressed: bool = q_now and not _prev_q
	var q_just_released: bool = (not q_now) and _prev_q
	var x_just_pressed: bool = x_now and not _prev_x

	_prev_q = q_now
	_prev_x = x_now

	# [X] Selectable Tactical Support Slot (flare / smoke / recon_sensor / ammo_pack)
	if x_just_pressed:
		match equipped_x_gadget:
			GADGET_FLARE:
				_try_use_flare()
			GADGET_SMOKE:
				_try_use_smoke()
			GADGET_RECON_SENSOR:
				_try_use_recon_sensor()
			GADGET_AMMO_PACK:
				_try_use_ammo_pack()

	# [Q] Selectable Primary Gadget Slot (roller_boost / javelin / self_repair / repair_torch)
	match equipped_q_gadget:
		GADGET_JAVELIN:
			_handle_javelin_input(q_now, q_just_pressed, q_just_released, input_state, dt)
		GADGET_ROLLER_BOOST:
			if q_just_pressed:
				_try_use_roller_boost()
		GADGET_SELF_REPAIR:
			if q_just_pressed:
				_try_use_self_repair()
		GADGET_REPAIR_TORCH:
			_handle_repair_torch_input(q_now, q_just_pressed, dt)


func notify_incoming_missile(missile: Node3D) -> void:
	if missile != null and is_instance_valid(missile) and not _notified_missiles.has(missile):
		_notified_missiles.append(missile)


func resupply(ratio: float = 1.0) -> bool:
	return resupply_gadgets(ratio)


func resupply_gadgets(ratio: float = 1.0) -> bool:
	if ratio <= 0.0:
		return false
	var changed: bool = false
	var add_amount: int = 1 if ratio < 1.0 else -1

	# Q gadgets
	if javelin_launcher != null and is_instance_valid(javelin_launcher):
		if javelin_launcher.resupply(add_amount) > 0:
			changed = true
	if has_self_repair and self_repair_charges < SELF_REPAIR_MAX_CHARGES:
		self_repair_charges = mini(SELF_REPAIR_MAX_CHARGES, self_repair_charges + (1 if ratio < 1.0 else SELF_REPAIR_MAX_CHARGES))
		changed = true

	# X gadgets
	if flare_dispenser != null and is_instance_valid(flare_dispenser):
		if flare_dispenser.resupply(add_amount) > 0:
			changed = true
	if smoke_dispenser != null and is_instance_valid(smoke_dispenser):
		if smoke_dispenser.resupply(add_amount) > 0:
			changed = true
	if has_recon_sensor and recon_sensor_charges < RECON_SENSOR_MAX_CHARGES:
		recon_sensor_charges = mini(RECON_SENSOR_MAX_CHARGES, recon_sensor_charges + (1 if ratio < 1.0 else RECON_SENSOR_MAX_CHARGES))
		changed = true
	if has_ammo_pack and mech != null and is_instance_valid(mech) and "ammo_pack_charges" in mech:
		var cur_c: int = int(mech.get("ammo_pack_charges"))
		var max_c: int = int(mech.get("max_ammo_pack_charges")) if "max_ammo_pack_charges" in mech else 2
		if cur_c < max_c:
			mech.set("ammo_pack_charges", mini(max_c, cur_c + (1 if ratio < 1.0 else max_c)))
			changed = true

	return changed


func deploy_recon_sensor() -> ReconSensorBeacon:
	if not has_recon_sensor or recon_sensor_charges <= 0 or recon_sensor_cooldown > 0.0:
		return null
	if mech == null or not is_instance_valid(mech) or _is_mech_destroyed():
		return null

	var beacon := ReconSensorBeacon.new()
	beacon.name = "ReconSensorBeacon"
	beacon.team_id = int(mech.get("team_id")) if "team_id" in mech else 0
	beacon.sensor_radius = RECON_SENSOR_RADIUS
	beacon.duration = RECON_SENSOR_DURATION
	beacon.max_hp = RECON_SENSOR_MAX_HP
	beacon.current_hp = RECON_SENSOR_MAX_HP
	beacon.owner_body = mech

	var origin: Vector3 = mech.global_position if mech.is_inside_tree() else mech.position
	var spawn_pos: Vector3 = origin + Vector3(0.0, 0.05, 0.0)
	var spawn_parent: Node = _get_spawn_parent()
	if spawn_parent != null:
		spawn_parent.add_child(beacon)
		if beacon.is_inside_tree():
			beacon.global_position = spawn_pos
		else:
			beacon.position = spawn_pos
	else:
		beacon.position = spawn_pos

	recon_sensor_charges = maxi(0, recon_sensor_charges - 1)
	recon_sensor_cooldown = RECON_SENSOR_COOLDOWN
	return beacon


func get_gadget_hud_state() -> Array[Dictionary]:
	var slots: Array[Dictionary] = []

	match equipped_q_gadget:
		GADGET_JAVELIN:
			slots.append(_build_javelin_slot("Q", "JAVELIN"))
		GADGET_ROLLER_BOOST:
			slots.append(_build_roller_boost_slot("Q"))
		GADGET_SELF_REPAIR:
			slots.append(_build_self_repair_slot("Q"))
		GADGET_REPAIR_TORCH:
			slots.append(_build_repair_torch_slot("Q"))
		_:
			slots.append(_build_roller_boost_slot("Q"))

	match equipped_x_gadget:
		GADGET_FLARE:
			slots.append(_build_flare_slot("X"))
		GADGET_SMOKE:
			slots.append(_build_smoke_slot("X"))
		GADGET_RECON_SENSOR:
			slots.append(_build_recon_sensor_slot("X"))
		GADGET_AMMO_PACK:
			slots.append(_build_ammo_pack_slot("X"))
		_:
			slots.append(_build_flare_slot("X"))

	return slots


func get_missile_warning_state() -> Dictionary:
	var lock_target: Node3D = null
	var lock_target_name: String = ""
	var lock_progress: float = 0.0
	var lock_ready: bool = false
	var is_locking: bool = false
	var los_occluded: bool = false
	var has_javelin: bool = javelin_launcher != null and is_instance_valid(javelin_launcher)

	if has_javelin:
		var ls: Dictionary = javelin_launcher.get_lock_state()
		lock_target = ls.get("lock_target", null) as Node3D
		lock_target_name = str(ls.get("lock_target_name", ""))
		lock_progress = float(ls.get("lock_progress", 0.0))
		lock_ready = bool(ls.get("lock_ready", false))
		is_locking = bool(ls.get("is_locking", false))
		los_occluded = bool(ls.get("los_occluded", false))

	return {
		"lock_target": lock_target,
		"lock_target_name": lock_target_name,
		"lock_progress": lock_progress,
		"lock_ready": lock_ready,
		"is_locking": is_locking,
		"los_occluded": los_occluded,
		"has_javelin": has_javelin,
		"incoming_missile": _incoming_missile,
		"incoming_distance": _incoming_distance,
		"feedback_message": _feedback_message,
	}


func _configure_q_gadget(gadget_id: String) -> void:
	equipped_q_gadget = gadget_id if is_valid_q_gadget(gadget_id) else GADGET_ROLLER_BOOST
	var mount_parent: Node3D = _get_mount_parent()
	if mount_parent == null:
		return

	# Clean up previous Q-slot components
	if javelin_launcher != null and is_instance_valid(javelin_launcher):
		javelin_launcher.queue_free()
	javelin_launcher = null

	has_self_repair = false
	self_repair_charges = 0
	self_repair_active_timer = 0.0
	self_repair_cooldown = 0.0
	if _self_repair_vfx != null and is_instance_valid(_self_repair_vfx):
		_self_repair_vfx.emitting = false

	has_roller_boost = false
	roller_boost_active_timer = 0.0
	roller_boost_cooldown = 0.0
	if _roller_boost_vfx != null and is_instance_valid(_roller_boost_vfx):
		_roller_boost_vfx.emitting = false

	repair_torch = null
	_prev_q = false

	match equipped_q_gadget:
		GADGET_JAVELIN:
			javelin_launcher = JavelinLauncher.new()
			javelin_launcher.name = "JavelinLauncher"
			javelin_launcher.position = Vector3(0.55, 1.25, -0.15)
			javelin_launcher.set_owner_body(mech)
			javelin_launcher.configure(2, 100.0, 16.0, false)
			mount_parent.add_child(javelin_launcher)

		GADGET_ROLLER_BOOST:
			has_roller_boost = true
			_ensure_roller_boost_vfx()

		GADGET_SELF_REPAIR:
			has_self_repair = true
			self_repair_charges = SELF_REPAIR_MAX_CHARGES
			_ensure_self_repair_vfx()

		GADGET_REPAIR_TORCH:
			repair_torch = _acquire_or_create_repair_torch(mount_parent)


func _configure_x_gadget(gadget_id: String) -> void:
	equipped_x_gadget = gadget_id if is_valid_x_gadget(gadget_id) else GADGET_FLARE
	var mount_parent: Node3D = _get_mount_parent()
	if mount_parent == null:
		return

	# Clean up previous X-slot components
	if flare_dispenser != null and is_instance_valid(flare_dispenser):
		flare_dispenser.queue_free()
	flare_dispenser = null

	if smoke_dispenser != null and is_instance_valid(smoke_dispenser):
		smoke_dispenser.queue_free()
	smoke_dispenser = null
	chaff_smoke_dispenser = null

	has_recon_sensor = false
	recon_sensor_charges = 0
	recon_sensor_cooldown = 0.0

	has_ammo_pack = false
	if "has_ammo_pack_dispenser" in mech:
		mech.set("has_ammo_pack_dispenser", false)
		mech.set("ammo_pack_charges", 0)
		mech.set("ammo_pack_cooldown", 0.0)

	_prev_x = false

	match equipped_x_gadget:
		GADGET_FLARE:
			flare_dispenser = FlareDispenser.new()
			flare_dispenser.name = "FlareDispenser"
			flare_dispenser.position = Vector3(0.0, 1.1, 0.35)
			flare_dispenser.external_cooldown_tick = true
			flare_dispenser.set_owner_body(mech)
			mount_parent.add_child(flare_dispenser)

		GADGET_SMOKE:
			smoke_dispenser = ChaffSmokeDispenser.new()
			smoke_dispenser.name = "SmokeDispenser"
			smoke_dispenser.position = Vector3(0.0, 1.1, 0.35)
			smoke_dispenser.external_cooldown_tick = true
			smoke_dispenser.set_owner_body(mech)
			mount_parent.add_child(smoke_dispenser)
			chaff_smoke_dispenser = smoke_dispenser

		GADGET_RECON_SENSOR:
			has_recon_sensor = true
			recon_sensor_charges = RECON_SENSOR_MAX_CHARGES
			recon_sensor_cooldown = 0.0

		GADGET_AMMO_PACK:
			has_ammo_pack = true
			if "has_ammo_pack_dispenser" in mech:
				mech.set("has_ammo_pack_dispenser", true)
				var max_c: int = int(mech.get("max_ammo_pack_charges")) if "max_ammo_pack_charges" in mech else 2
				mech.set("ammo_pack_charges", max_c)
				mech.set("ammo_pack_cooldown", 0.0)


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
		gadget_rejected.emit("X", GADGET_FLARE, reason)
		return
	var decoys: Array = flare_dispenser.deploy_flares()
	if not decoys.is_empty():
		_flash_timers["X"] = 0.85
		_set_feedback("FLARES DEPLOYED!")
		gadget_activated.emit("X", GADGET_FLARE)


func _try_use_smoke() -> void:
	if smoke_dispenser == null or not is_instance_valid(smoke_dispenser):
		return
	if not smoke_dispenser.can_deploy():
		var reason: String = smoke_dispenser.get_unavailable_reason()
		_set_feedback("SMOKE: %s" % reason)
		gadget_rejected.emit("X", GADGET_SMOKE, reason)
		return
	var clouds: Array = smoke_dispenser.deploy_smoke()
	if not clouds.is_empty():
		_flash_timers["X"] = 0.85
		_set_feedback("OPTICAL SMOKE DEPLOYED!")
		gadget_activated.emit("X", GADGET_SMOKE)


func _try_use_recon_sensor() -> void:
	if not has_recon_sensor:
		return
	if recon_sensor_charges <= 0:
		_set_feedback("RECON SENSOR: EMPTY")
		gadget_rejected.emit("X", GADGET_RECON_SENSOR, "EMPTY")
		return
	if recon_sensor_cooldown > 0.0:
		var reason: String = "CD %.1fs" % recon_sensor_cooldown
		_set_feedback("RECON SENSOR: %s" % reason)
		gadget_rejected.emit("X", GADGET_RECON_SENSOR, reason)
		return
	var beacon: ReconSensorBeacon = deploy_recon_sensor()
	if beacon != null:
		_flash_timers["X"] = 0.75
		_play_audio("play_radio_chirp", Vector3.ZERO)
		_set_feedback("RECON SENSOR DEPLOYED!")
		gadget_activated.emit("X", GADGET_RECON_SENSOR)


func _try_use_ammo_pack() -> void:
	if not has_ammo_pack:
		return
	var charges: int = int(mech.get("ammo_pack_charges")) if "ammo_pack_charges" in mech else 0
	var cd: float = float(mech.get("ammo_pack_cooldown")) if "ammo_pack_cooldown" in mech else 0.0
	if charges <= 0:
		_set_feedback("AMMO PACK: EMPTY")
		gadget_rejected.emit("X", GADGET_AMMO_PACK, "EMPTY")
		return
	if cd > 0.0:
		var reason: String = "CD %.1fs" % cd
		_set_feedback("AMMO PACK: %s" % reason)
		gadget_rejected.emit("X", GADGET_AMMO_PACK, reason)
		return
	if mech.has_method("deploy_ammo_pack"):
		var pack: Variant = mech.call("deploy_ammo_pack")
		if pack != null:
			_flash_timers["X"] = 0.65
			_play_audio("play_shell_clink", mech.global_position if mech.is_inside_tree() else mech.position)
			_set_feedback("AMMO PACK DROPPED")
			gadget_activated.emit("X", GADGET_AMMO_PACK)


func _handle_javelin_input(q_now: bool, q_just_pressed: bool, q_just_released: bool, input_state: MechInputState, dt: float) -> void:
	if javelin_launcher == null or not is_instance_valid(javelin_launcher):
		return
	javelin_launcher.is_player_controlled = _is_player_controlled()

	# On release: fire if red-locked, otherwise cancel lock
	if q_just_released:
		if javelin_launcher.can_fire():
			_try_use_javelin()
		else:
			if javelin_launcher.locked_target != null:
				_set_feedback("JAVELIN: LOCK CANCELLED")
			javelin_launcher.cancel_lock()

	if q_just_pressed and javelin_launcher.current_ammo <= 0:
		_set_feedback("JAVELIN: RESUPPLY REQUIRED")
		gadget_rejected.emit("Q", GADGET_JAVELIN, "RESUPPLY")
	elif q_just_pressed and javelin_launcher.cooldown_remaining > 0.0:
		var reason: String = "CD %.1fs" % javelin_launcher.cooldown_remaining
		_set_feedback("JAVELIN: %s" % reason)
		gadget_rejected.emit("Q", GADGET_JAVELIN, reason)

	var aim_origin: Vector3 = _get_aim_origin()
	var aim_dir: Vector3 = _get_aim_direction(input_state)
	javelin_launcher.update_launcher(dt, aim_origin, aim_dir, q_now)


func _try_use_javelin() -> void:
	if javelin_launcher == null or not is_instance_valid(javelin_launcher):
		return
	if not javelin_launcher.can_fire():
		var reason: String = javelin_launcher.get_unavailable_reason()
		_set_feedback("JAVELIN: %s" % reason)
		gadget_rejected.emit("Q", GADGET_JAVELIN, reason)
		return
	var missile: JavelinMissile = javelin_launcher.fire_javelin()
	if missile != null:
		_flash_timers["Q"] = 0.75
		_set_feedback("JAVELIN LAUNCHED!")
		gadget_activated.emit("Q", GADGET_JAVELIN)


func _try_use_roller_boost() -> void:
	if not has_roller_boost:
		return
	if roller_boost_active_timer > 0.0:
		return
	if roller_boost_cooldown > 0.0:
		var reason: String = "CD %.1fs" % roller_boost_cooldown
		_set_feedback("OVERDRIVE: %s" % reason)
		gadget_rejected.emit("Q", GADGET_ROLLER_BOOST, reason)
		return
	roller_boost_active_timer = ROLLER_BOOST_DURATION
	roller_boost_cooldown = ROLLER_BOOST_COOLDOWN
	_flash_timers["Q"] = ROLLER_BOOST_DURATION
	_play_audio("play_turnpick_strike", mech.global_position if mech.is_inside_tree() else mech.position)
	_set_feedback("ROLLER OVERDRIVE ENGAGED!")
	gadget_activated.emit("Q", GADGET_ROLLER_BOOST)


func _try_use_self_repair() -> void:
	if not has_self_repair:
		return
	if self_repair_active_timer > 0.0:
		return
	if self_repair_charges <= 0:
		_set_feedback("REPAIR KIT: NO CHARGES")
		gadget_rejected.emit("Q", GADGET_SELF_REPAIR, "NO CHARGES")
		return
	if self_repair_cooldown > 0.0:
		var reason: String = "CD %.1fs" % self_repair_cooldown
		_set_feedback("REPAIR KIT: %s" % reason)
		gadget_rejected.emit("Q", GADGET_SELF_REPAIR, reason)
		return
	var pdc: PartDamageComponent = _get_part_damage()
	if pdc != null and not pdc.has_any_damage():
		_set_feedback("REPAIR KIT: FULL HP")
		gadget_rejected.emit("Q", GADGET_SELF_REPAIR, "FULL HP")
		return

	self_repair_charges = maxi(0, self_repair_charges - 1)
	self_repair_active_timer = SELF_REPAIR_DURATION
	self_repair_cooldown = SELF_REPAIR_COOLDOWN
	_flash_timers["Q"] = SELF_REPAIR_DURATION
	_play_audio("play_radio_chirp", Vector3.ZERO)
	_set_feedback("EMERGENCY REPAIR ACTIVE")
	gadget_activated.emit("Q", GADGET_SELF_REPAIR)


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
			gadget_rejected.emit("Q", GADGET_REPAIR_TORCH, "OVERHEATED")
		return
	var healed: float = 0.0
	if mech.has_method("use_repair_torch"):
		healed = float(mech.call("use_repair_torch", delta))
	if healed > 0.0:
		_flash_timers["Q"] = 0.2
		if just_pressed:
			gadget_activated.emit("Q", GADGET_REPAIR_TORCH)
	elif just_pressed:
		_set_feedback("REPAIR TORCH: NO DAMAGED ALLY IN RANGE")
		gadget_rejected.emit("Q", GADGET_REPAIR_TORCH, "NO ALLY")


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


func _update_roller_boost(dt: float) -> void:
	if not has_roller_boost:
		return
	if roller_boost_cooldown > 0.0 and roller_boost_active_timer <= 0.0:
		roller_boost_cooldown = maxf(0.0, roller_boost_cooldown - dt)
	if roller_boost_active_timer > 0.0:
		roller_boost_active_timer = maxf(0.0, roller_boost_active_timer - dt)
		if _roller_boost_vfx != null and is_instance_valid(_roller_boost_vfx):
			_roller_boost_vfx.emitting = true
	else:
		if _roller_boost_vfx != null and is_instance_valid(_roller_boost_vfx):
			_roller_boost_vfx.emitting = false


func _update_incoming_missile_warning(dt: float) -> void:
	var prev_incoming: bool = _incoming_missile
	var found: bool = false
	var closest_dist: float = INF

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
		return _empty_slot(key, GADGET_JAVELIN, label_name)
	var st: Dictionary = javelin_launcher.get_status()
	var has_ammo: bool = int(st.get("ammo", 0)) > 0
	var cd_rem: float = float(st.get("cooldown_remaining", 0.0))
	return {
		"key": key,
		"id": GADGET_JAVELIN,
		"name": label_name,
		"ammo": int(st.get("ammo", 0)),
		"max_ammo": int(st.get("max_ammo", 2)),
		"cooldown_ratio": float(st.get("cooldown_ratio", 0.0)),
		"ready": has_ammo and cd_rem <= 0.0,
		"active": float(_flash_timers.get(key, 0.0)) > 0.0 or bool(st.get("lock_ready", false)) or bool(st.get("is_locking", false)),
		"status_text": str(st.get("status_text", "HOLD Q")),
	}


func _build_roller_boost_slot(key: String) -> Dictionary:
	var active: bool = roller_boost_active_timer > 0.0
	var cd_ratio: float = 0.0
	var status_txt: String = "READY"
	if active:
		cd_ratio = clampf(roller_boost_active_timer / ROLLER_BOOST_DURATION, 0.0, 1.0)
		status_txt = "BOOST %.1fs" % roller_boost_active_timer
	elif roller_boost_cooldown > 0.0:
		cd_ratio = clampf(roller_boost_cooldown / ROLLER_BOOST_COOLDOWN, 0.0, 1.0)
		status_txt = "CD %.1fs" % roller_boost_cooldown
	return {
		"key": key,
		"id": GADGET_ROLLER_BOOST,
		"name": "OVERDRIVE",
		"ammo": 1 if (not active and roller_boost_cooldown <= 0.0) else 0,
		"max_ammo": 1,
		"cooldown_ratio": cd_ratio,
		"ready": not active and roller_boost_cooldown <= 0.0,
		"active": active,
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
		"id": GADGET_SELF_REPAIR,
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
		return _empty_slot(key, GADGET_REPAIR_TORCH, "REPAIR TORCH")
	var heat_ratio: float = clampf(repair_torch.current_heat / maxf(repair_torch.max_heat, 1.0), 0.0, 1.0)
	var status_txt: String = "HOLD Q"
	if repair_torch.is_overheated:
		status_txt = "OVERHEAT"
	elif repair_torch.is_active:
		status_txt = "REPAIRING"
	return {
		"key": key,
		"id": GADGET_REPAIR_TORCH,
		"name": "REPAIR TORCH",
		"ammo": int(round((1.0 - heat_ratio) * 100.0)),
		"max_ammo": 100,
		"cooldown_ratio": heat_ratio,
		"ready": not repair_torch.is_overheated,
		"active": repair_torch.is_active,
		"status_text": status_txt,
	}


func _build_flare_slot(key: String) -> Dictionary:
	if flare_dispenser == null or not is_instance_valid(flare_dispenser):
		return _empty_slot(key, GADGET_FLARE, "FLARE")
	var st: Dictionary = flare_dispenser.get_status()
	return {
		"key": key,
		"id": GADGET_FLARE,
		"name": "FLARE",
		"ammo": int(st.get("current_charges", 0)),
		"max_ammo": int(st.get("max_charges", 3)),
		"cooldown_ratio": float(st.get("cooldown_ratio", 0.0)),
		"ready": bool(st.get("can_deploy", false)),
		"active": float(_flash_timers.get(key, 0.0)) > 0.0 or _incoming_missile,
		"status_text": "DEPLOY!" if _incoming_missile and bool(st.get("can_deploy", false)) else str(st.get("status_text", "READY")),
	}


func _build_smoke_slot(key: String) -> Dictionary:
	if smoke_dispenser == null or not is_instance_valid(smoke_dispenser):
		return _empty_slot(key, GADGET_SMOKE, "SMOKE")
	var st: Dictionary = smoke_dispenser.get_status()
	return {
		"key": key,
		"id": GADGET_SMOKE,
		"name": "SMOKE",
		"ammo": int(st.get("current_charges", 0)),
		"max_ammo": int(st.get("max_charges", 2)),
		"cooldown_ratio": float(st.get("cooldown_ratio", 0.0)),
		"ready": bool(st.get("can_deploy", false)),
		"active": float(_flash_timers.get(key, 0.0)) > 0.0,
		"status_text": str(st.get("status_text", "READY")),
	}


func _build_recon_sensor_slot(key: String) -> Dictionary:
	var cd_ratio: float = clampf(recon_sensor_cooldown / maxf(RECON_SENSOR_COOLDOWN, 0.01), 0.0, 1.0)
	var status_txt: String = "READY"
	if recon_sensor_charges <= 0:
		status_txt = "EMPTY"
	elif recon_sensor_cooldown > 0.0:
		status_txt = "CD %.1fs" % recon_sensor_cooldown
	return {
		"key": key,
		"id": GADGET_RECON_SENSOR,
		"name": "RECON SENSOR",
		"ammo": recon_sensor_charges,
		"max_ammo": RECON_SENSOR_MAX_CHARGES,
		"cooldown_ratio": cd_ratio,
		"ready": recon_sensor_charges > 0 and recon_sensor_cooldown <= 0.0,
		"active": float(_flash_timers.get(key, 0.0)) > 0.0,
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
		"id": GADGET_AMMO_PACK,
		"name": "AMMO PACK",
		"ammo": charges,
		"max_ammo": max_charges,
		"cooldown_ratio": cd_ratio,
		"ready": charges > 0 and cd <= 0.0,
		"active": float(_flash_timers.get(key, 0.0)) > 0.0,
		"status_text": status_txt,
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


func _ensure_roller_boost_vfx() -> void:
	if _roller_boost_vfx != null and is_instance_valid(_roller_boost_vfx):
		return
	var mount_parent: Node3D = _get_mount_parent()
	_roller_boost_vfx = CPUParticles3D.new()
	_roller_boost_vfx.name = "RollerBoostVFX"
	_roller_boost_vfx.position = Vector3(0.0, -0.35, 0.85)
	_roller_boost_vfx.emitting = false
	_roller_boost_vfx.amount = 24
	_roller_boost_vfx.lifetime = 0.4
	_roller_boost_vfx.local_coords = false
	_roller_boost_vfx.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_roller_boost_vfx.emission_box_extents = Vector3(0.65, 0.2, 0.2)
	_roller_boost_vfx.direction = Vector3(0.0, 0.25, 1.0)
	_roller_boost_vfx.spread = 28.0
	_roller_boost_vfx.gravity = Vector3(0.0, 0.8, 0.0)
	_roller_boost_vfx.initial_velocity_min = 4.0
	_roller_boost_vfx.initial_velocity_max = 8.0
	var box := BoxMesh.new()
	box.size = Vector3(0.16, 0.16, 0.16)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.68, 0.20, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.52, 0.12, 1.0)
	mat.emission_energy_multiplier = 4.2
	box.material = mat
	_roller_boost_vfx.mesh = box
	mount_parent.add_child(_roller_boost_vfx)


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


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	if mech != null and is_instance_valid(mech):
		return mech.get_parent()
	return get_parent()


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
