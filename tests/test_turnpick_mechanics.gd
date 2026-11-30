extends RefCounted

const BIPED_SCENE_PATH := "res://scenes/mechs/BipedRollerMech.tscn"
const REVERSE_JOINT_SCENE_PATH := "res://scenes/mechs/ReverseJointBipedMech.tscn"
const DT := 1.0 / 60.0


func _create_test_arena(tree: SceneTree, arena_name: String) -> Node3D:
	var arena := Node3D.new()
	arena.name = arena_name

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


func _make_input(move_dir: Vector2 = Vector2.ZERO, aim_yaw: float = 0.0) -> MechInputState:
	var state := MechInputState.new()
	state.move_dir = move_dir
	state.aim_yaw = aim_yaw
	return state


func _measure_wav_peak(wav: AudioStreamWAV) -> float:
	var pcm: PackedByteArray = wav.data
	var sample_count: int = pcm.size() / 2
	var max_abs := 0.0
	for i in range(sample_count):
		var s := absf(float(pcm.decode_s16(i * 2)) / 32767.0)
		if s > max_abs:
			max_abs = s
	return max_abs


func test_turnpick_procedural_sfx_valid_and_audio_manager_playback(check: Callable) -> void:
	var plant_wav := ProceduralSfxFactory.create_turnpick_plant()
	var grind_wav := ProceduralSfxFactory.create_turnpick_grind_loop()
	var retract_wav := ProceduralSfxFactory.create_turnpick_retract()

	check.call(plant_wav != null and plant_wav.data.size() > 0, "turnpick_plant WAV generated")
	check.call(grind_wav != null and grind_wav.data.size() > 0, "turnpick_grind_loop WAV generated")
	check.call(retract_wav != null and retract_wav.data.size() > 0, "turnpick_retract WAV generated")

	if plant_wav != null and grind_wav != null and retract_wav != null:
		check.call(plant_wav.loop_mode == AudioStreamWAV.LOOP_DISABLED, "turnpick_plant is one-shot")
		check.call(grind_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "turnpick_grind_loop uses LOOP_FORWARD")
		check.call(retract_wav.loop_mode == AudioStreamWAV.LOOP_DISABLED, "turnpick_retract is one-shot")

		var plant_peak := _measure_wav_peak(plant_wav)
		var grind_peak := _measure_wav_peak(grind_wav)
		var retract_peak := _measure_wav_peak(retract_wav)
		check.call(plant_peak > 0.1 and plant_peak <= ProceduralSfxFactory.MAX_AMPLITUDE + 0.01, "turnpick_plant peak in audible safe range (%.3f)" % plant_peak)
		check.call(grind_peak > 0.1 and grind_peak <= ProceduralSfxFactory.MAX_AMPLITUDE + 0.01, "turnpick_grind_loop peak in audible safe range (%.3f)" % grind_peak)
		check.call(retract_peak > 0.1 and retract_peak <= ProceduralSfxFactory.MAX_AMPLITUDE + 0.01, "turnpick_retract peak in audible safe range (%.3f)" % retract_peak)

	var tree := Engine.get_main_loop() as SceneTree
	var mgr := AudioManager.new()
	tree.root.add_child(mgr)
	await tree.process_frame

	check.call(mgr.get_cached_stream("turnpick_plant") != null, "AudioManager caches turnpick_plant")
	check.call(mgr.get_cached_stream("turnpick_grind_loop") != null, "AudioManager caches turnpick_grind_loop")
	check.call(mgr.get_cached_stream("turnpick_retract") != null, "AudioManager caches turnpick_retract")

	mgr.play_turnpick_plant(Vector3(1.0, 0.0, -2.0))
	mgr.set_turnpick_grind(true, 1.0, 101)
	mgr.set_turnpick_grind(true, 0.7, 202)
	check.call(mgr.is_turnpick_grind_playing(), "Turn-pick grind loop plays when active")

	# Stopping one source keeps loop active while second source is grinding
	mgr.set_turnpick_grind(false, 0.0, 202)
	check.call(mgr.is_turnpick_grind_playing(), "Turn-pick grind loop stays active while another source grinds")

	mgr.set_turnpick_grind(false, 0.0, 101)
	check.call(not mgr.is_turnpick_grind_playing(), "Turn-pick grind loop stops when all sources stop")

	mgr.play_turnpick_retract(Vector3(1.0, 0.0, -2.0))

	var counts := mgr.get_play_counts()
	check.call(int(counts.get("turnpick_plant", 0)) == 1, "turnpick_plant play count == 1")
	check.call(int(counts.get("turnpick_grind_start", 0)) == 1, "turnpick_grind_start play count == 1")
	check.call(int(counts.get("turnpick_retract", 0)) == 1, "turnpick_retract play count == 1")

	mgr.set_turnpick_grind(true, 1.0, 303)
	mgr.stop_all()
	check.call(not mgr.is_turnpick_grind_playing(), "stop_all stops turnpick grind loop")

	mgr.queue_free()
	await tree.process_frame


func test_turnpick_triggers_on_high_speed_reverse_and_retracts(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for turn-pick test")
	if packed == null:
		return

	var arena := _create_test_arena(tree, "TurnPickTriggerArena")
	var audio_mgr := AudioManager.new()
	audio_mgr.add_to_group("audio_manager")
	arena.add_child(audio_mgr)

	var mech := packed.instantiate() as BipedRollerMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	await tree.physics_frame

	var tp: TurnPickComponent = mech.get_turn_pick()
	check.call(tp != null, "BipedRollerMech has TurnPickComponent")
	if tp == null:
		await _cleanup_arena(tree, arena)
		return

	var spikes := tp.get_spike_nodes()
	check.call(spikes.size() >= 2, "TurnPickComponent provides at least 2 metal spike nodes (got %d)" % spikes.size())
	var rest_spike_y: float = spikes[0].position.y if spikes.size() > 0 else 0.0

	var states_seen: Array[String] = []
	var planted_events := [0]
	var retracted_events := [0]
	tp.turnpick_state_changed.connect(func(_old_s: int, _new_s: int) -> void:
		states_seen.append(tp.get_state_name())
	)
	tp.turnpick_planted.connect(func(_pos: Vector3, _side: int) -> void:
		planted_events[0] += 1
	)
	tp.turnpick_retracted.connect(func(_pos: Vector3) -> void:
		retracted_events[0] += 1
	)

	# Settle on floor and accelerate forward
	for _i in range(10):
		mech.apply_input(_make_input(), DT)
		await tree.physics_frame

	var fwd := _make_input(Vector2(0.0, 1.0))
	for _i in range(70):
		mech.apply_input(fwd, DT)
		await tree.physics_frame

	check.call(mech.get_speed_mps() > 8.0, "Mech reaches high forward speed before reversal (got %.2f)" % mech.get_speed_mps())
	check.call(tp.get_state() == TurnPickComponent.State.IDLE, "Turn-pick remains IDLE during straight forward travel")

	# Reverse input triggers turn-pick
	var rev := _make_input(Vector2(0.0, -1.0))
	var leg_anim: LegSuspensionAnimator = mech.get_leg_animator()
	var max_deploy := 0.0
	var max_compression := 0.0
	var max_vibration := 0.0
	var max_gouges := 0
	var vfx_emitted := false
	var grind_played := false
	var min_spike_y := rest_spike_y

	for _i in range(105):
		mech.apply_input(rev, DT)
		await tree.physics_frame
		max_deploy = maxf(max_deploy, tp.get_deploy_ratio())
		if leg_anim != null:
			max_compression = maxf(max_compression, leg_anim.get_compression())
			max_vibration = maxf(max_vibration, leg_anim.get_vibration_intensity())
		max_gouges = maxi(max_gouges, tp.get_skid_gouge_count())
		if tp.are_vfx_emitting():
			vfx_emitted = true
		if audio_mgr.is_turnpick_grind_playing():
			grind_played = true
		for s in spikes:
			min_spike_y = minf(min_spike_y, s.position.y)

	check.call(planted_events[0] >= 1, "turnpick_planted signal emitted")
	check.call(retracted_events[0] >= 1, "turnpick_retracted signal emitted after reversal")
	check.call(states_seen.has("PLANTING"), "TurnPick transitioned through PLANTING")
	check.call(states_seen.has("PIVOTING"), "TurnPick transitioned through PIVOTING")
	check.call(states_seen.has("RETRACTING"), "TurnPick transitioned through RETRACTING")
	check.call(max_deploy >= 0.95, "TurnPick spike reached full deployment (max_deploy=%.2f)" % max_deploy)
	check.call(min_spike_y < rest_spike_y - 0.25, "Metal spike mesh physically extended downward (rest=%.2f, min=%.2f)" % [rest_spike_y, min_spike_y])
	check.call(max_compression >= 0.55, "Knees deeply compressed to absorb reversal inertia (max_comp=%.2f)" % max_compression)
	check.call(max_vibration >= 0.35, "Mechanical bracing vibration active during grind (max_vib=%.2f)" % max_vibration)
	check.call(max_gouges >= 1, "Ground skid gouge marks spawned during grind (max_gouges=%d)" % max_gouges)
	check.call(vfx_emitted, "TurnPick spark/mud/dust VFX emitted during pivot")
	check.call(grind_played, "TurnPick grind SE played during pivot")

	# After finishing reversal, spike retracts and grind stops
	check.call(tp.get_state() == TurnPickComponent.State.IDLE, "TurnPick returns to IDLE after retraction (state=%s)" % tp.get_state_name())
	check.call(tp.get_deploy_ratio() <= 0.05, "TurnPick spike retracts cleanly (deploy=%.2f)" % tp.get_deploy_ratio())
	check.call(not tp.are_vfx_emitting(), "TurnPick VFX stops after retraction")
	check.call(not audio_mgr.is_turnpick_grind_playing(), "TurnPick grind SE stops after retraction")

	var counts := audio_mgr.get_play_counts()
	check.call(int(counts.get("turnpick_plant", 0)) >= 1, "AudioManager played turnpick_plant SE")
	check.call(int(counts.get("turnpick_grind_start", 0)) >= 1, "AudioManager played turnpick_grind SE")
	check.call(int(counts.get("turnpick_retract", 0)) >= 1, "AudioManager played turnpick_retract SE")

	await _cleanup_arena(tree, arena)


func test_turnpick_reverses_faster_than_normal_deceleration(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(BIPED_SCENE_PATH) as PackedScene
	check.call(packed != null, "BipedRollerMech.tscn loads for reversal speed comparison")
	if packed == null:
		return

	var arena := _create_test_arena(tree, "TurnPickSpeedCompareArena")

	var mech_tp := packed.instantiate() as BipedRollerMech
	arena.add_child(mech_tp)
	mech_tp.global_position = Vector3(-8.0, 0.1, 0.0)

	var mech_no_tp := packed.instantiate() as BipedRollerMech
	arena.add_child(mech_no_tp)
	mech_no_tp.global_position = Vector3(8.0, 0.1, 0.0)
	await tree.physics_frame

	# Disable turn-pick on baseline mech to measure pure drift inertia
	var baseline_tp: TurnPickComponent = mech_no_tp.get_turn_pick()
	if baseline_tp != null:
		baseline_tp.min_trigger_speed = 999.0

	# Settle and accelerate both identically forward (-Z)
	var idle := _make_input()
	for _i in range(10):
		mech_tp.apply_input(idle, DT)
		mech_no_tp.apply_input(idle, DT)
		await tree.physics_frame

	var fwd := _make_input(Vector2(0.0, 1.0))
	for _i in range(70):
		mech_tp.apply_input(fwd, DT)
		mech_no_tp.apply_input(fwd, DT)
		await tree.physics_frame

	# Now reverse both (+Z) and count frames to reach +2.0 m/s in reverse
	var rev := _make_input(Vector2(0.0, -1.0))
	var tp_frames := -1
	var normal_frames := -1

	for frame_idx in range(1, 240):
		mech_tp.apply_input(rev, DT)
		mech_no_tp.apply_input(rev, DT)
		await tree.physics_frame
		if tp_frames < 0 and mech_tp.velocity.z >= 2.0:
			tp_frames = frame_idx
		if normal_frames < 0 and mech_no_tp.velocity.z >= 2.0:
			normal_frames = frame_idx
		if tp_frames > 0 and normal_frames > 0:
			break

	check.call(tp_frames > 0, "Turn-pick mech reverses to +2.0 m/s (frames=%d)" % tp_frames)
	check.call(normal_frames > 0, "Normal drift mech reverses to +2.0 m/s (frames=%d)" % normal_frames)
	check.call(tp_frames >= 28, "Turn-pick reversal has heavy inertia-killing feel, not instant snap (frames=%d >= 28)" % tp_frames)
	check.call(
		tp_frames < int(float(normal_frames) * 0.5),
		"Turn-pick reverses >2x faster than normal drift (tp=%d frames vs normal=%d frames)" % [tp_frames, normal_frames]
	)

	await _cleanup_arena(tree, arena)


func test_reverse_joint_mech_supports_turnpick(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(REVERSE_JOINT_SCENE_PATH) as PackedScene
	check.call(packed != null, "ReverseJointBipedMech.tscn loads for turn-pick test")
	if packed == null:
		return

	var arena := _create_test_arena(tree, "ReverseJointTurnPickArena")
	var mech := packed.instantiate() as ReverseJointBipedMech
	arena.add_child(mech)
	mech.global_position = Vector3(0.0, 0.1, 0.0)
	await tree.physics_frame

	var tp: TurnPickComponent = mech.get_turn_pick()
	check.call(tp != null, "ReverseJointBipedMech has TurnPickComponent")
	if tp == null:
		await _cleanup_arena(tree, arena)
		return

	for _i in range(10):
		mech.apply_input(_make_input(), DT)
		await tree.physics_frame

	var fwd := _make_input(Vector2(0.0, 1.0))
	for _i in range(60):
		mech.apply_input(fwd, DT)
		await tree.physics_frame

	var rev := _make_input(Vector2(0.0, -1.0))
	var activated := false
	for _i in range(95):
		mech.apply_input(rev, DT)
		await tree.physics_frame
		if mech.is_turnpicking():
			activated = true

	check.call(activated, "ReverseJointBipedMech activates turn-pick on reverse input")
	check.call(mech.velocity.z > 2.0, "ReverseJointBipedMech successfully reverses direction (vz=%.2f)" % mech.velocity.z)
	check.call(tp.get_state() == TurnPickComponent.State.IDLE, "ReverseJointBipedMech retracts turn-pick cleanly after reversal")

	await _cleanup_arena(tree, arena)
