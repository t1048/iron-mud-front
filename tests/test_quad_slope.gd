extends RefCounted

const QUAD_SCENE_PATH := "res://scenes/mechs/QuadTankMech.tscn"
const TEST_FIELD_PATH := "res://scenes/maps/TestField.tscn"
const DT := 1.0 / 60.0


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


func _cleanup_node(tree: SceneTree, node: Node) -> void:
	if is_instance_valid(node):
		node.queue_free()
	await tree.process_frame


func _create_ramp_arena(tree: SceneTree, angle_deg: float, ramp_length: float = 16.0, step_lip: float = 0.0) -> Node3D:
	var arena := Node3D.new()
	arena.name = "QuadSlopeTestArena_%d" % int(angle_deg)

	# Flat ground with top surface at y = 0.0
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(120.0, 2.0, 120.0)
	floor_col.shape = floor_box
	floor_body.add_child(floor_col)
	floor_body.position = Vector3(0.0, -1.0, 0.0)
	arena.add_child(floor_body)

	# Sloped ramp ascending toward -Z
	var ramp_body := StaticBody3D.new()
	ramp_body.name = "Ramp"
	var ramp_col := CollisionShape3D.new()
	var ramp_box := BoxShape3D.new()
	var thickness := 0.6
	ramp_box.size = Vector3(10.0, thickness, ramp_length)
	ramp_col.shape = ramp_box
	ramp_body.add_child(ramp_col)

	var rad := deg_to_rad(angle_deg)
	ramp_body.rotation = Vector3(rad, 0.0, 0.0)
	var half_l := ramp_length * 0.5
	var half_t := thickness * 0.5
	var front_top_offset := Vector3(
		0.0,
		half_t * cos(rad) - half_l * sin(rad),
		half_t * sin(rad) + half_l * cos(rad)
	)
	ramp_body.position = Vector3(0.0, step_lip, 0.0) - front_top_offset
	arena.add_child(ramp_body)

	tree.root.add_child(arena)
	return arena


func test_quad_climbs_25deg_ramp_and_holds_position_when_anchored(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(QUAD_SCENE_PATH) as PackedScene
	check.call(packed != null, "QuadTankMech.tscn loads")
	if packed == null:
		return

	var arena := _create_ramp_arena(tree, 25.0, 16.0, 0.0)
	var mech := packed.instantiate() as CharacterBody3D
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 4.0)

	# Settle on flat ground
	await _step_mech(tree, mech, _make_input(), 15)
	var start_pos := mech.global_position

	# Drive forward (-Z) up the 25-degree ramp for 2 seconds (120 frames, ~12m travel, stays on ramp)
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0), 0.0), 120)
	var climb_pos := mech.global_position
	var delta_y := climb_pos.y - start_pos.y
	var delta_z := start_pos.z - climb_pos.z

	check.call(delta_y > 2.5, "QuadTankMech climbs 25-deg ramp in Y > 2.5m (got %.2f)" % delta_y)
	check.call(delta_z > 8.0, "QuadTankMech advances along 25-deg ramp in -Z > 8.0m (got %.2f)" % delta_z)
	check.call(mech.is_on_floor(), "QuadTankMech remains grounded while climbing 25-deg ramp")

	# Anchor on the 25-degree slope and confirm it holds position without sliding back down
	await _step_mech(tree, mech, _make_input(Vector2.ZERO, 0.0, 0.0, true), 45)
	var anchor_start := mech.global_position
	await _step_mech(tree, mech, _make_input(Vector2.ZERO, 0.0, 0.0, true), 45)
	var anchor_drift := mech.global_position.distance_to(anchor_start)
	check.call(anchor_drift < 0.05, "QuadTankMech holds position when anchored on 25-deg slope (drift=%.3f)" % anchor_drift)

	await _cleanup_node(tree, arena)


func test_quad_climbs_30deg_ramp_with_step_lip(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(QUAD_SCENE_PATH) as PackedScene
	check.call(packed != null, "QuadTankMech.tscn loads for 30-deg lip test")
	if packed == null:
		return

	var arena := _create_ramp_arena(tree, 30.0, 16.0, 0.05)
	var mech := packed.instantiate() as CharacterBody3D
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 4.0)

	await _step_mech(tree, mech, _make_input(), 15)
	var start_pos := mech.global_position

	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0), 0.0), 120)
	var end_pos := mech.global_position
	var delta_y := end_pos.y - start_pos.y
	var delta_z := start_pos.z - end_pos.z

	check.call(delta_y > 2.5, "QuadTankMech climbs 30-deg ramp with 5cm lip in Y > 2.5m (got %.2f)" % delta_y)
	check.call(delta_z > 7.5, "QuadTankMech advances along 30-deg ramp in -Z > 7.5m (got %.2f)" % delta_z)
	check.call(mech.is_on_floor(), "QuadTankMech stays grounded on 30-deg ramp")

	await _cleanup_node(tree, arena)


func test_quad_climbs_testfield_ramps(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var quad_packed := ResourceLoader.load(QUAD_SCENE_PATH) as PackedScene
	var field_packed := ResourceLoader.load(TEST_FIELD_PATH) as PackedScene
	check.call(quad_packed != null and field_packed != null, "QuadTankMech and TestField load")
	if quad_packed == null or field_packed == null:
		return

	var field := field_packed.instantiate() as Node3D
	tree.root.add_child(field)
	await tree.physics_frame

	# TestField Ramp15Deg (base z~10, top z~-1.7, ElevatedDeck z=-7.5 y=3.2)
	var mech := quad_packed.instantiate() as CharacterBody3D
	field.add_child(mech)
	mech.global_position = Vector3(-24.0, 0.1, 13.0)
	await _step_mech(tree, mech, _make_input(), 15)
	var start15 := mech.global_position

	# Drive up Ramp15Deg and onto ElevatedDeck (~18m travel over 180 frames)
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0), 0.0), 180)
	var end15 := mech.global_position
	check.call(end15.y > 3.0, "QuadTankMech climbs TestField Ramp15Deg onto ElevatedDeck (y=%.2f > 3.0)" % end15.y)
	check.call(start15.z - end15.z > 14.0, "QuadTankMech advances onto ElevatedDeck (dZ=%.2f > 14.0)" % (start15.z - end15.z))
	check.call(mech.is_on_floor(), "QuadTankMech stays grounded on ElevatedDeck after cresting Ramp15Deg")

	# TestField Ramp22Deg (base z~7, top z~-2.5, y~3.7)
	mech.global_position = Vector3(24.0, 0.1, 10.0)
	mech.velocity = Vector3.ZERO
	await _step_mech(tree, mech, _make_input(), 15)
	var start22 := mech.global_position
	await _step_mech(tree, mech, _make_input(Vector2(0.0, 1.0), 0.0), 100)
	var end22 := mech.global_position
	check.call(end22.y > 2.2, "QuadTankMech climbs TestField Ramp22Deg (y=%.2f > 2.2)" % end22.y)
	check.call(start22.z - end22.z > 7.0, "QuadTankMech advances along TestField Ramp22Deg (dZ=%.2f > 7.0)" % (start22.z - end22.z))

	await _cleanup_node(tree, field)
