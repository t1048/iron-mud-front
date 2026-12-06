extends SceneTree
## パフォーマンス計測用ベンチマークランナー（headless / 通常描画の両対応）。
##
## 実行例（godot.ps1 経由、ログは *> で保存）:
##   & "$skill\scripts\godot.ps1" --path $project --script res://tools/bench/perf_benchmark.gd '--' --frames=180 --out=bench_before.json *> bench.log
##
## CLI 引数（'--' の後ろ、OS.get_cmdline_user_args() で受け取る）:
##   --frames=<int>     Phase 3 の計測フレーム数（既定: 180 = 3秒分の _physics_process 相当）
##   --out=<path>       JSON 出力先パス（未指定ならファイル出力しない）
##   --timeout=<float>  タイムアウト秒数（既定: 90.0。超過時は終了コード 2 で強制終了）
##
## 終了コード: 0 = 正常完了, 1 = ロード・初期化エラー, 2 = タイムアウト。

const TITLE_SCENE_PATH: String = "res://scenes/TitleScreen.tscn"
const MAIN_SCENE_PATH: String = "res://scenes/Main.tscn"
const DEFAULT_FRAMES: int = 180
const DEFAULT_TIMEOUT_SEC: float = 90.0
const BYTES_PER_MIB: float = 1048576.0
const MAX_TEARDOWN_WAIT_FRAMES: int = 120

var _target_frames: int = DEFAULT_FRAMES
var _out_path: String = ""
var _timeout_sec: float = DEFAULT_TIMEOUT_SEC
var _finished: bool = false
var _start_usec: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _get_cli_arg(prefix: String, fallback: String) -> String:
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	for i: int in range(user_args.size()):
		var arg: String = user_args[i]
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	var all_args: PackedStringArray = OS.get_cmdline_args()
	for i: int in range(all_args.size()):
		var arg: String = all_args[i]
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	return fallback


func _parse_args() -> void:
	var frames_str: String = _get_cli_arg("--frames=", str(DEFAULT_FRAMES))
	_target_frames = maxi(1, int(frames_str))
	_out_path = _get_cli_arg("--out=", "").strip_edges()
	var timeout_str: String = _get_cli_arg("--timeout=", str(DEFAULT_TIMEOUT_SEC))
	_timeout_sec = maxf(1.0, float(timeout_str))


func _on_timeout() -> void:
	if _finished:
		return
	_finished = true
	printerr("PERF_BENCH: timeout reached (%.1fs)" % _timeout_sec)
	_stop_all_audio(root)
	quit(2)


func _check_wall_timeout() -> bool:
	if _finished:
		return true
	var elapsed_sec: float = float(Time.get_ticks_usec() - _start_usec) / 1000000.0
	if elapsed_sec >= _timeout_sec:
		_on_timeout()
		return true
	return false


func _run() -> void:
	_parse_args()
	_start_usec = Time.get_ticks_usec()
	create_timer(_timeout_sec, true, false, true).timeout.connect(_on_timeout)

	var display_driver: String = DisplayServer.get_name()
	var is_headless: bool = (display_driver == "headless")
	print("PERF_BENCH start: frames=%d timeout=%.1fs display=%s" % [
		_target_frames, _timeout_sec, display_driver
	])

	# ---------------------------------------------------------------- Phase 1: タイトル画面ロード & 解放
	var t1_load_start: int = Time.get_ticks_usec()
	var title_packed: PackedScene = ResourceLoader.load(TITLE_SCENE_PATH) as PackedScene
	if title_packed == null:
		_abort_with_error("failed to load TitleScreen: " + TITLE_SCENE_PATH)
		return
	var title_scene: Node = title_packed.instantiate()
	if title_scene == null:
		_abort_with_error("failed to instantiate TitleScreen")
		return
	root.add_child(title_scene)
	await process_frame
	if _check_wall_timeout():
		return
	var title_load_ms: float = float(Time.get_ticks_usec() - t1_load_start) / 1000.0

	var t1_teardown_start: int = Time.get_ticks_usec()
	title_scene.queue_free()
	await process_frame
	await process_frame
	if _check_wall_timeout():
		return
	var title_teardown_ms: float = float(Time.get_ticks_usec() - t1_teardown_start) / 1000.0
	title_scene = null

	# ---------------------------------------------------------------- Phase 2: 試合シーンロード
	var t2_load_start: int = Time.get_ticks_usec()
	var main_packed: PackedScene = ResourceLoader.load(MAIN_SCENE_PATH) as PackedScene
	if main_packed == null:
		_abort_with_error("failed to load Main: " + MAIN_SCENE_PATH)
		return
	var main_scene: Node = main_packed.instantiate()
	if main_scene == null:
		_abort_with_error("failed to instantiate Main")
		return
	root.add_child(main_scene)
	await process_frame
	await process_frame
	if _check_wall_timeout():
		return
	var main_load_ms: float = float(Time.get_ticks_usec() - t2_load_start) / 1000.0

	# ---------------------------------------------------------------- Phase 3: 5vs5 戦闘シミュレーション計測
	var overlay_adjusted: bool = _ensure_combat_active(main_scene)
	if overlay_adjusted:
		await physics_frame
		if _check_wall_timeout():
			return

	var frame_samples: Array[float] = []
	var physics_samples: Array[float] = []
	frame_samples.resize(_target_frames)
	physics_samples.resize(_target_frames)

	var t3_start: int = Time.get_ticks_usec()
	for i: int in range(_target_frames):
		var step_start: int = Time.get_ticks_usec()
		await physics_frame
		var step_end: int = Time.get_ticks_usec()
		if _check_wall_timeout():
			return
		frame_samples[i] = float(step_end - step_start) / 1000.0
		physics_samples[i] = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var combat_total_ms: float = float(Time.get_ticks_usec() - t3_start) / 1000.0

	var frame_stats: Dictionary = _compute_stats(frame_samples)
	var physics_stats: Dictionary = _compute_stats(physics_samples)
	var perf_monitors: Dictionary = _capture_performance_monitors()

	# ---------------------------------------------------------------- Phase 4: 試合シーン解放
	var t4_teardown_start: int = Time.get_ticks_usec()
	main_scene.queue_free()
	var wait_frames: int = 0
	while is_instance_valid(main_scene) and main_scene.is_inside_tree() and wait_frames < MAX_TEARDOWN_WAIT_FRAMES:
		await process_frame
		wait_frames += 1
		if _check_wall_timeout():
			return
	await process_frame
	await process_frame
	if _check_wall_timeout():
		return
	var main_teardown_ms: float = float(Time.get_ticks_usec() - t4_teardown_start) / 1000.0
	main_scene = null

	# ---------------------------------------------------------------- Phase 5: タイトル復帰シミュレーション
	var t5_reload_start: int = Time.get_ticks_usec()
	var title_packed_2: PackedScene = ResourceLoader.load(TITLE_SCENE_PATH) as PackedScene
	if title_packed_2 == null:
		_abort_with_error("failed to reload TitleScreen: " + TITLE_SCENE_PATH)
		return
	var title_scene_2: Node = title_packed_2.instantiate()
	if title_scene_2 == null:
		_abort_with_error("failed to re-instantiate TitleScreen")
		return
	root.add_child(title_scene_2)
	await process_frame
	if _check_wall_timeout():
		return
	var title_reload_ms: float = float(Time.get_ticks_usec() - t5_reload_start) / 1000.0

	# クリーンアップ（終了前のオーディオ停止を含む）
	title_scene_2.queue_free()
	await process_frame
	await process_frame
	title_scene_2 = null
	_stop_all_audio(root)

	var total_elapsed_ms: float = float(Time.get_ticks_usec() - _start_usec) / 1000.0
	var result: Dictionary = {
		"meta": {
			"display_driver": display_driver,
			"headless": is_headless,
			"frames": _target_frames,
			"timeout_sec": _timeout_sec,
			"timestamp": Time.get_datetime_string_from_system(),
			"total_elapsed_ms": _round3(total_elapsed_ms),
		},
		"phases": {
			"title_load_ms": _round3(title_load_ms),
			"title_teardown_ms": _round3(title_teardown_ms),
			"main_load_ms": _round3(main_load_ms),
			"combat_total_ms": _round3(combat_total_ms),
			"main_teardown_ms": _round3(main_teardown_ms),
			"title_reload_ms": _round3(title_reload_ms),
		},
		"combat": {
			"frames": _target_frames,
			"frame_ms": frame_stats,
			"physics_ms": physics_stats,
		},
		"performance": perf_monitors,
	}

	_print_summary(result)
	print("PERF_BENCH_JSON " + JSON.stringify(result))
	if not _out_path.is_empty():
		_write_json(_out_path, result)

	_finished = true
	quit(0)


func _ensure_combat_active(main_scene: Node) -> bool:
	var adjusted: bool = false
	if paused:
		paused = false
		adjusted = true

	if main_scene.has_method("is_settings_menu_open") and bool(main_scene.call("is_settings_menu_open")):
		if main_scene.has_method("close_settings_menu"):
			main_scene.call("close_settings_menu")
			adjusted = true

	if main_scene.has_method("is_loadout_menu_open") and bool(main_scene.call("is_loadout_menu_open")):
		if main_scene.has_method("close_loadout_menu"):
			main_scene.call("close_loadout_menu")
			adjusted = true

	var active_mech_var: Variant = main_scene.get("active_mech")
	if active_mech_var == null and main_scene.has_method("deploy_loadout"):
		main_scene.call("deploy_loadout", "assault", "", false)
		adjusted = true

	return adjusted


func _compute_stats(samples: Array[float]) -> Dictionary:
	var count: int = samples.size()
	if count == 0:
		return {
			"avg_ms": 0.0,
			"p95_ms": 0.0,
			"max_ms": 0.0,
		}
	var sorted_samples: Array[float] = samples.duplicate()
	sorted_samples.sort()
	var total: float = 0.0
	for i: int in range(count):
		total += sorted_samples[i]
	var avg_val: float = total / float(count)
	var p95_idx: int = clampi(int(ceil(float(count) * 0.95)) - 1, 0, count - 1)
	var p95_val: float = sorted_samples[p95_idx]
	var max_val: float = sorted_samples[count - 1]
	return {
		"avg_ms": _round3(avg_val),
		"p95_ms": _round3(p95_val),
		"max_ms": _round3(max_val),
	}


func _capture_performance_monitors() -> Dictionary:
	return {
		"object_count": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"node_count": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphan_node_count": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"memory_static_mb": _round3(Performance.get_monitor(Performance.MEMORY_STATIC) / BYTES_PER_MIB),
		"physics_active_objects": int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
	}


func _stop_all_audio(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is AudioStreamPlayer:
		var player: AudioStreamPlayer = node as AudioStreamPlayer
		if player.playing:
			player.stop()
	elif node is AudioStreamPlayer3D:
		var player3d: AudioStreamPlayer3D = node as AudioStreamPlayer3D
		if player3d.playing:
			player3d.stop()
	elif node is AudioStreamPlayer2D:
		var player2d: AudioStreamPlayer2D = node as AudioStreamPlayer2D
		if player2d.playing:
			player2d.stop()
	var children: Array[Node] = node.get_children()
	for i: int in range(children.size()):
		_stop_all_audio(children[i])


func _write_json(out_path: String, payload: Dictionary) -> void:
	var resolved_path: String = out_path
	if out_path.begins_with("res://") or out_path.begins_with("user://"):
		resolved_path = ProjectSettings.globalize_path(out_path)
	var parent_dir: String = resolved_path.get_base_dir()
	if not parent_dir.is_empty():
		var mk_err: int = OK
		if parent_dir.is_relative_path():
			var cwd_dir: DirAccess = DirAccess.open(".")
			if cwd_dir != null:
				mk_err = cwd_dir.make_dir_recursive(parent_dir)
			else:
				mk_err = ERR_CANT_OPEN
		else:
			mk_err = DirAccess.make_dir_recursive_absolute(parent_dir)
		if mk_err != OK:
			printerr("PERF_BENCH: failed to create output directory: %s (err=%d)" % [parent_dir, mk_err])
			return
	var file: FileAccess = FileAccess.open(resolved_path, FileAccess.WRITE)
	if file == null:
		printerr("PERF_BENCH: failed to open output file: " + resolved_path)
		return
	file.store_string(JSON.stringify(payload, "\t") + "\n")
	file.close()
	print("PERF_BENCH wrote JSON: " + resolved_path)


func _print_summary(result: Dictionary) -> void:
	var phases: Dictionary = result["phases"] as Dictionary
	var combat: Dictionary = result["combat"] as Dictionary
	var frame_ms: Dictionary = combat["frame_ms"] as Dictionary
	var physics_ms: Dictionary = combat["physics_ms"] as Dictionary
	var perf: Dictionary = result["performance"] as Dictionary

	print("========== PERF_BENCH SUMMARY ==========")
	print("Phase 1  title_load_ms=%.3f  title_teardown_ms=%.3f" % [
		float(phases["title_load_ms"]), float(phases["title_teardown_ms"])
	])
	print("Phase 2  main_load_ms=%.3f" % [float(phases["main_load_ms"])])
	print("Phase 3  frames=%d  combat_total_ms=%.3f" % [
		int(combat["frames"]), float(phases["combat_total_ms"])
	])
	print("         frame_ms:   avg=%.3f  p95=%.3f  max=%.3f" % [
		float(frame_ms["avg_ms"]), float(frame_ms["p95_ms"]), float(frame_ms["max_ms"])
	])
	print("         physics_ms: avg=%.3f  p95=%.3f  max=%.3f" % [
		float(physics_ms["avg_ms"]), float(physics_ms["p95_ms"]), float(physics_ms["max_ms"])
	])
	print("         perf: obj=%d node=%d orphan=%d mem=%.2fMB phys_active=%d draw_calls=%d prims=%d" % [
		int(perf["object_count"]),
		int(perf["node_count"]),
		int(perf["orphan_node_count"]),
		float(perf["memory_static_mb"]),
		int(perf["physics_active_objects"]),
		int(perf["draw_calls"]),
		int(perf["primitives"]),
	])
	print("Phase 4  main_teardown_ms=%.3f" % [float(phases["main_teardown_ms"])])
	print("Phase 5  title_reload_ms=%.3f" % [float(phases["title_reload_ms"])])


func _round3(value: float) -> float:
	return snappedf(value, 0.001)


func _abort_with_error(message: String) -> void:
	if _finished:
		return
	_finished = true
	printerr("PERF_BENCH ERROR: " + message)
	_stop_all_audio(root)
	quit(1)
