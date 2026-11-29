extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const DT := 1.0 / 60.0


func _create_test_arena(tree: SceneTree) -> Node3D:
	var arena := Node3D.new()
	arena.name = "Phase1MechTestArena"

	var floor_body := StaticBody3D.new()
	floor_body.name = "TestFloor"
	var floor_col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(500.0, 2.0, 500.0)
	floor_col.shape = box
	floor_body.add_child(floor_col)
	floor_body.position = Vector3(0.0, -1.0, 0.0)
	arena.add_child(floor_body)

	tree.root.add_child(arena)
	return arena


func _cleanup_arena(tree: SceneTree, arena: Node3D) -> void:
	if is_instance_valid(arena):
		arena.queue_free()
	await tree.process_frame


func _make_input(
	move_dir: Vector2 = Vector2.ZERO,
	aim_yaw: float = 0.0,
	aim_pitch: float = 0.0,
	anchor_pressed: bool = false
) -> MechInputState:
	var state := MechInputState.new()
	state.move_dir = move_dir
	state.aim_yaw = aim_yaw
	state.aim_pitch = aim_pitch
	state.anchor_pressed = anchor_pressed
	return state


func _step_mech(tree: SceneTree, mech: Node, input_state: MechInputState, frames: int) -> void:
	for _i in range(frames):
		mech.apply_input(input_state, DT)
		await tree.physics_frame


func test_input_map_actions_exist(check: Callable) -> void:
	var required_actions: Array[String] = [
		"move_forward",
		"move_back",
		"move_left",
		"move_right",
		"fire",
		"reload",
		"anchor_stance",
		"switch_mech",
		"radio_1",
		"radio_2",
		"radio_3",
		"radio_4",
	]
	for action in required_actions:
		check.call(InputMap.has_action(action), "InputMap has action: " + action)
		if InputMap.has_action(action):
			check.call(
				InputMap.action_get_events(action).size() > 0,
				"InputMap action has events: " + action
			)


func test_ac01_biped_forward_accel_inertia_and_stop(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads")
	if packed == null:
		return

	var arena := _create_test_arena(tree)
	var mech := packed.instantiate()
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)

	await _step_mech(tree, mech, _make_input(), 12)
	var start_pos: Vector3 = mech.global_position

	# Continuous forward input accelerates and maintains roller movement
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0)), 60)
	var cruise_speed: float = mech.get_speed_mps()
	var moved_dist: float = Vector2(
		mech.global_position.x - start_pos.x,
		mech.global_position.z - start_pos.z
	).length()
	check.call(cruise_speed > 5.0, "BipedRollerMech reaches forward speed > 5 m/s (got %.2f)" % cruise_speed)
	check.call(moved_dist > 3.0, "BipedRollerMech travels > 3m under continuous forward input (got %.2f)" % moved_dist)

	# Releasing input glides with inertia (does not stop instantaneously)
	await _step_mech(tree, mech, _make_input(Vector2.ZERO), 3)
	var coast_speed: float = mech.get_speed_mps()
	check.call(coast_speed > 0.5, "BipedRollerMech retains inertia after releasing input (got %.2f)" % coast_speed)

	# Decelerates smoothly to stop
	await _step_mech(tree, mech, _make_input(Vector2.ZERO), 180)
	var stop_speed: float = mech.get_speed_mps()
	check.call(stop_speed < 0.5, "BipedRollerMech decelerates to stop < 0.5 m/s (got %.2f)" % stop_speed)

	await _cleanup_arena(tree, arena)


func test_ac01_biped_forward_faster_than_strafe_and_reverse(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for speed bias test")
	if packed == null:
		return

	var arena := _create_test_arena(tree)
	var mech := packed.instantiate()
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	await _step_mech(tree, mech, _make_input(), 10)

	# Measure forward speed
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0)), 90)
	var forward_speed: float = mech.get_speed_mps()

	# Reset position & velocity
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	mech.velocity = Vector3.ZERO
	await _step_mech(tree, mech, _make_input(), 5)

	# Measure strafe speed
	await _step_mech(tree, mech, _make_input(Vector2(1.0, 0.0)), 90)
	var strafe_speed: float = mech.get_speed_mps()

	# Reset position & velocity
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	mech.velocity = Vector3.ZERO
	await _step_mech(tree, mech, _make_input(), 5)

	# Measure reverse speed
	await _step_mech(tree, mech, _make_input(Vector2(0.0, -1.0)), 90)
	var reverse_speed: float = mech.get_speed_mps()

	check.call(
		forward_speed > strafe_speed,
		"Forward speed (%.2f) > strafe speed (%.2f)" % [forward_speed, strafe_speed]
	)
	check.call(
		forward_speed > reverse_speed,
		"Forward speed (%.2f) > reverse speed (%.2f)" % [forward_speed, reverse_speed]
	)

	await _cleanup_arena(tree, arena)


func test_ac01_biped_sharp_direction_change_triggers_drift(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for drift test")
	if packed == null:
		return

	var arena := _create_test_arena(tree)
	var mech := packed.instantiate()
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	await _step_mech(tree, mech, _make_input(), 10)

	# Build up high forward velocity
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0)), 75)

	# Sharp reverse/turn input should trigger drift state
	var drifted := false
	var turn_input := _make_input(Vector2(1.0, -1.0).normalized())
	for _i in range(25):
		mech.apply_input(turn_input, DT)
		await tree.physics_frame
		if mech.is_drifting():
			drifted = true
			break

	check.call(drifted, "BipedRollerMech enters drift state on sharp direction change")

	await _cleanup_arena(tree, arena)


func test_ac02_upper_body_independent_from_lower_body(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for upper/lower body test")
	if packed == null:
		return

	var arena := _create_test_arena(tree)
	var mech := packed.instantiate()
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)

	var upper_body := mech.get_node_or_null("UpperBody") as Node3D
	var lower_body := mech.get_node_or_null("LowerBody") as Node3D
	check.call(upper_body != null, "BipedRollerMech has UpperBody Node3D")
	check.call(lower_body != null, "BipedRollerMech has LowerBody Node3D")
	if upper_body == null or lower_body == null:
		await _cleanup_arena(tree, arena)
		return

	await _step_mech(tree, mech, _make_input(), 10)
	# Move forward with aim_yaw = 0 so LowerBody aligns with forward heading
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0), 0.0), 40)

	# Aim 90 degrees away while coasting (no lateral movement input)
	var target_yaw := PI * 0.5
	await _step_mech(tree, mech, _make_input(Vector2.ZERO, target_yaw), 25)

	var upper_yaw := upper_body.global_rotation.y
	var lower_yaw := lower_body.global_rotation.y
	var separation := absf(angle_difference(upper_yaw, lower_yaw))
	check.call(
		separation > 0.5,
		"UpperBody tracks aim_yaw independently from LowerBody (sep=%.2f rad)" % separation
	)

	await _cleanup_arena(tree, arena)


func test_quad_tank_slower_and_anchor_locks_movement_and_reduces_spread(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var biped_packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	var quad_packed := ResourceLoader.load(QUAD_SCENE_PATH) as PackedScene
	check.call(biped_packed != null, "BipedRollerMech.tscn loads for comparison")
	check.call(quad_packed != null, "QuadTankMech.tscn loads")
	if biped_packed == null or quad_packed == null:
		return

	var arena := _create_test_arena(tree)

	var biped := biped_packed.instantiate()
	arena.add_child(biped)
	biped.global_position = Vector3(-10.0, 0.1, 0.0)

	var quad := quad_packed.instantiate()
	arena.add_child(quad)
	quad.global_position = Vector3(10.0, 0.1, 0.0)

	check.call(quad.get_mech_type() == "quad_tank", "QuadTankMech get_mech_type() == 'quad_tank'")

	# Settle both on floor
	for _i in range(10):
		biped.apply_input(_make_input(), DT)
		quad.apply_input(_make_input(), DT)
		await tree.physics_frame

	# Accelerate both forward
	var fwd := _make_input(Vector2(0.0, 1.0))
	for _i in range(90):
		biped.apply_input(fwd, DT)
		quad.apply_input(fwd, DT)
		await tree.physics_frame

	var biped_speed: float = biped.get_speed_mps()
	var quad_speed: float = quad.get_speed_mps()
	check.call(quad_speed > 2.0, "QuadTankMech moves forward > 2.0 m/s (got %.2f)" % quad_speed)
	check.call(
		quad_speed < biped_speed,
		"QuadTankMech (%.2f m/s) is slower than BipedRollerMech (%.2f m/s)" % [quad_speed, biped_speed]
	)

	var unanchored_status: Dictionary = quad.get_weapon_status()
	var unanchored_spread: float = float(unanchored_status.get("spread_deg", 0.0))

	# Engage anchor stance while still pressing forward
	var anchored_fwd := _make_input(Vector2(0.0, 1.0), 0.0, 0.0, true)
	await _step_mech(tree, quad, anchored_fwd, 45)

	check.call(quad.is_anchored(), "QuadTankMech is_anchored() == true when anchor_pressed")
	var anchored_speed: float = quad.get_speed_mps()
	check.call(
		anchored_speed < 0.5,
		"QuadTankMech anchor locks horizontal movement < 0.5 m/s (got %.2f)" % anchored_speed
	)

	var anchored_status: Dictionary = quad.get_weapon_status()
	var anchored_spread: float = float(anchored_status.get("spread_deg", 999.0))
	check.call(
		anchored_spread < unanchored_spread,
		"QuadTankMech anchor reduces weapon spread (%.2f < %.2f)" % [anchored_spread, unanchored_spread]
	)

	await _cleanup_arena(tree, arena)
