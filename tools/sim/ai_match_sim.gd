extends SceneTree
## プレイヤー不在・AI のみの 5vs5 を headless で自動実行し、勝敗と統計を出力する計測ランナー。
##
## 実行例（godot.ps1 経由、ログは *> で保存）:
##   & "$skill\scripts\godot.ps1" --path $project --script res://tools/sim/ai_match_sim.gd '--' --matches=10 --max-sec=240 --time-scale=8 *> sim.log
##
## 引数（'--' の後ろ）または環境変数（AI_SIM_*）:
##   --matches=N        試合数（既定 3）                          AI_SIM_MATCHES
##   --max-sec=S        1試合の最大シミュレーション秒（既定 480）   AI_SIM_MAX_SEC
##                      MatchManager の制限(480秒)より短いと SIM_TIMEOUT の引き分け扱い
##   --time-scale=X     Engine.time_scale（既定 4）                AI_SIM_TIME_SCALE
##   --mirror=1|0       両チーム同一構成（敵側構成を採用）。既定 1  AI_SIM_MIRROR
##                      0 のとき味方は本番 FRIENDLY_ROLES + vanguard(5機目)
##   --seed=N           乱数シードの基準値（試合 i は N+i。既定 12345） AI_SIM_SEED
##   --tag=NAME         出力ファイル名の接頭辞に付ける識別子        AI_SIM_TAG
##   --wall-timeout=S   実時間の上限秒（既定 1800）。超えたら中断     AI_SIM_WALL_TIMEOUT
##
## 終了コード: 0 = 全試合を完走, 1 = 完走できなかった試合がある / 異常。

const MAP_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"
const RESULT_DIR := "res://tools/sim/results"

var matches: int = 3
var max_sec: float = 480.0
var time_scale: float = 4.0
var mirror: bool = true
var base_seed: int = 12345
var tag: String = ""
var wall_timeout: float = 1800.0

var _wall_start_ms: int = 0
var _tick_dt: float = 1.0 / 60.0

# 試合ごとの作業状態
var _world: Node3D = null
var _map: Node3D = null
var _mm: MatchManager = null
var _roster: SquadRosterManager = null
var _relay_plants: Array = []
var _nav_graph: Node = null
var _f_core: BaseCore = null
var _e_core: BaseCore = null
var _ticks: int = 0
var _stats: Dictionary = {}
var _last_goal: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func _arg(name: String, env_name: String, fallback: String) -> String:
	var all: Array = []
	all.append_array(OS.get_cmdline_user_args())
	all.append_array(OS.get_cmdline_args())
	var prefix := "--%s=" % name
	for a in all:
		if String(a).begins_with(prefix):
			return String(a).substr(prefix.length())
	var env := OS.get_environment(env_name)
	if env != "":
		return env
	return fallback


func _parse_args() -> void:
	matches = maxi(1, int(_arg("matches", "AI_SIM_MATCHES", "3")))
	max_sec = maxf(1.0, float(_arg("max-sec", "AI_SIM_MAX_SEC", "480")))
	time_scale = clampf(float(_arg("time-scale", "AI_SIM_TIME_SCALE", "4")), 0.1, 64.0)
	var m := _arg("mirror", "AI_SIM_MIRROR", "1").to_lower()
	mirror = not (m == "0" or m == "false" or m == "no")
	base_seed = int(_arg("seed", "AI_SIM_SEED", "12345"))
	tag = _arg("tag", "AI_SIM_TAG", "")
	wall_timeout = maxf(10.0, float(_arg("wall-timeout", "AI_SIM_WALL_TIMEOUT", "1800")))


func _run() -> void:
	_parse_args()
	_wall_start_ms = Time.get_ticks_msec()
	# Engine.time_scale は物理ステップ数ではなく delta を伸ばす（大きいと刻みが粗くなり挙動が変わる）。
	# そこで物理レートを K 倍にして delta を 1/(60K) に保ち、time_scale=K と掛けて
	# 1ティックあたり 1/60 秒（本番と同じ刻み）のまま、実時間あたりのティック数だけを K 倍にする。
	var k: int = maxi(1, int(round(time_scale)))
	time_scale = float(k)
	Engine.physics_ticks_per_second = 60 * k
	Engine.time_scale = time_scale
	Engine.max_physics_steps_per_frame = maxi(8, k * 2)
	_tick_dt = 1.0 / 60.0
	print("AI_SIM start: matches=%d max_sec=%.0f time_scale=%.1f mirror=%s seed=%d" % [matches, max_sec, time_scale, str(mirror), base_seed])

	var results: Array = []
	var aborted: bool = false
	for i in range(matches):
		if _wall_elapsed() > wall_timeout:
			printerr("AI_SIM: wall-clock timeout reached before match %d" % (i + 1))
			aborted = true
			break
		var res: Dictionary = await _run_one_match(i)
		results.append(res)
		print("AI_SIM match %d/%d: winner=%s reason=%s sim_time=%.1fs kills(t0=%d,t1=%d) wall=%.1fs" % [
			i + 1, matches, str(res["winner_label"]), str(res["reason"]), float(res["duration_sec"]),
			int(res["teams"]["0"]["kills"]), int(res["teams"]["1"]["kills"]), float(res["wall_sec"])])
		if bool(res.get("error", false)):
			aborted = true
			break

	Engine.time_scale = 1.0
	var summary: Dictionary = _summarize(results)
	var payload: Dictionary = {
		"config": {
			"matches_requested": matches, "max_sec": max_sec, "time_scale": time_scale,
			"mirror": mirror, "seed": base_seed, "map": MAP_PATH,
		},
		"matches": results,
		"summary": summary,
		"aborted": aborted,
	}
	var path: String = _write_result(payload)
	print("AI_SIM_RESULT_JSON " + JSON.stringify(summary))
	_print_human_summary(summary)
	if path != "":
		print("AI_SIM result file: " + path)
	var ok: bool = (not aborted) and results.size() == matches
	quit(0 if ok else 1)


func _wall_elapsed() -> float:
	return float(Time.get_ticks_msec() - _wall_start_ms) / 1000.0


# ---------------------------------------------------------------- 1試合

func _new_team_stats() -> Dictionary:
	return {
		"kills": 0, "losses": 0, "retreat_repair": 0, "retreat_resupply": 0,
		"pile_hits": 0, "pile_misses": 0, "pile_dash_missed": 0, "pile_aborted": 0,
		"losses_by_role": {},
	}


func _run_one_match(index: int) -> Dictionary:
	var wall_begin: float = _wall_elapsed()
	seed(base_seed + index)
	_stats = {"0": _new_team_stats(), "1": _new_team_stats()}
	_last_goal.clear()
	_ticks = 0

	var ok: bool = _build_world()
	if not ok:
		return _make_result(index, wall_begin, -1, "SETUP_FAILED", {}, true)

	# 構築直後の1フレームを待ち、物理を回し始める
	await physics_frame
	var result_reason: String = ""
	var timed_out: bool = false
	while true:
		await physics_frame
		_ticks += 1
		if _mm.is_match_ended:
			result_reason = _mm.win_reason
			break
		_update_blackboards()
		_poll_retreats()
		if float(_ticks) * _tick_dt >= max_sec:
			timed_out = true
			break
		if _wall_elapsed() > wall_timeout:
			timed_out = true
			result_reason = "WALL_TIMEOUT"
			break

	var snapshot: Dictionary = _mm.get_snapshot()
	var winner: int = _mm.winner_team
	if timed_out:
		winner = -1
		if result_reason == "":
			result_reason = "SIM_TIMEOUT"
	var res: Dictionary = _make_result(index, wall_begin, winner, result_reason, snapshot, result_reason == "WALL_TIMEOUT")
	_teardown_world()
	await process_frame
	await process_frame
	return res


func _build_world() -> bool:
	_world = Node3D.new()
	_world.name = "SimWorld"
	root.add_child(_world)

	var packed := ResourceLoader.load(MAP_PATH) as PackedScene
	if packed == null:
		printerr("AI_SIM: map load failed: " + MAP_PATH)
		return false
	_map = packed.instantiate() as Node3D
	if _map == null:
		return false
	_map.name = "TestField"
	_world.add_child(_map)

	_relay_plants = []
	if _map.has_method("get_relay_plants"):
		var rp: Variant = _map.call("get_relay_plants")
		if rp is Array:
			_relay_plants = (rp as Array).duplicate()
	_f_core = _map.call("get_base_core", 0) as BaseCore if _map.has_method("get_base_core") else null
	_e_core = _map.call("get_base_core", 1) as BaseCore if _map.has_method("get_base_core") else null
	var f_spawn: Transform3D = _map.call("get_base_spawn_transform", 0)
	var e_spawn: Transform3D = _map.call("get_base_spawn_transform", 1)
	_nav_graph = _map.call("get_nav_graph") as Node if _map.has_method("get_nav_graph") else null

	_mm = MatchManager.new()
	_mm.name = "MatchManager"
	_mm.match_duration = maxf(max_sec, 480.0)
	_world.add_child(_mm)
	_mm.setup_match(_relay_plants, _f_core, _e_core, f_spawn, e_spawn)

	_roster = SquadRosterManager.new()
	_roster.name = "SquadRosterManager"
	_roster.player_slot_as_ai = true
	_roster.mirror_enemy_roster = mirror
	_world.add_child(_roster)
	var mech_root := Node3D.new()
	mech_root.name = "SquadMechs"
	_world.add_child(mech_root)
	_roster.ai_mech_spawned.connect(_on_ai_mech_spawned)
	_roster.ai_mech_destroyed.connect(_on_ai_mech_destroyed)
	_roster.setup_squads(mech_root, _mm, {})
	_update_blackboards()
	var counts: Dictionary = _roster.get_roster_counts()
	if int(counts["friendly_ai"]) != 5 or int(counts["enemy_ai"]) != 5:
		printerr("AI_SIM: unexpected roster counts: " + str(counts))
		return false
	return true


func _teardown_world() -> void:
	if _roster != null and is_instance_valid(_roster):
		_roster.clear_squads()
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	_world = null
	_map = null
	_mm = null
	_roster = null
	_nav_graph = null
	_f_core = null
	_e_core = null
	_relay_plants = []
	# 煙・フレア・弾薬パック等、ワールド外に追加された物が残らないよう念のため掃除
	for n in root.get_children():
		if n.name.begins_with("SimWorld") and n != _world:
			n.queue_free()


func _update_blackboards() -> void:
	if _roster == null or not is_instance_valid(_roster):
		return
	var smoke_clouds: Array = get_nodes_in_group("smoke_clouds")
	var recon_sensors: Array = get_nodes_in_group("recon_sensors")
	var t0: Array = _roster.get_team_mechs(0, true)
	var t1: Array = _roster.get_team_mechs(1, true)
	var bbs: Dictionary = {
		0: _build_blackboard(0, t0, t1, _f_core, _e_core, smoke_clouds, recon_sensors),
		1: _build_blackboard(1, t1, t0, _e_core, _f_core, smoke_clouds, recon_sensors),
	}
	for team in [0, 1]:
		for ctrl in _roster.get_all_ai_controllers(team):
			if is_instance_valid(ctrl) and ctrl.has_method("set_blackboard"):
				ctrl.call("set_blackboard", bbs[team])


func _build_blackboard(team_id: int, friendly: Array, enemy: Array, f_core: Node, e_core: Node, smoke_clouds: Array, recon_sensors: Array) -> AIBlackboard:
	var bb := AIBlackboard.new()
	bb.team_id = team_id
	bb.plants = _relay_plants
	bb.friendly_core = f_core
	bb.enemy_core = e_core
	bb.friendly_mechs = friendly
	bb.enemy_mechs = enemy
	bb.smoke_clouds = smoke_clouds
	if "recon_sensors" in bb:
		bb.set("recon_sensors", recon_sensors)
	bb.active_radio_order = {}
	bb.nav_graph = _nav_graph
	bb.current_time = float(_ticks) * _tick_dt
	if is_instance_valid(_map) and _map.has_method("get_primary_supply_zone"):
		var zone: Variant = _map.call("get_primary_supply_zone", team_id)
		if is_instance_valid(zone) and zone is Node3D:
			var z3d: Node3D = zone as Node3D
			bb.set_friendly_supply_pos(z3d.global_position if z3d.is_inside_tree() else z3d.position)
	return bb


# ---------------------------------------------------------------- 統計収集

func _on_ai_mech_spawned(mech: Node, team_id: int, _role_id: String, _callsign: String) -> void:
	if mech == null or not mech.has_method("get_pile_bunker_component"):
		return
	var pb: Variant = mech.call("get_pile_bunker_component")
	if pb == null or not is_instance_valid(pb):
		return
	var key := str(team_id)
	(pb as Object).connect("sequence_finished", func(hit: bool) -> void:
		if _stats.has(key):
			_stats[key]["pile_hits" if hit else "pile_misses"] += 1)
	(pb as Object).connect("dash_missed", func() -> void:
		if _stats.has(key):
			_stats[key]["pile_dash_missed"] += 1)
	(pb as Object).connect("sequence_aborted", func(_reason: String) -> void:
		if _stats.has(key):
			_stats[key]["pile_aborted"] += 1)


func _on_ai_mech_destroyed(team_id: int, role_id: String, _callsign: String) -> void:
	var own := str(team_id)
	var opp := str(1 - team_id)
	if not _stats.has(own):
		return
	_stats[own]["losses"] += 1
	_stats[opp]["kills"] += 1
	var by_role: Dictionary = _stats[own]["losses_by_role"]
	by_role[role_id] = int(by_role.get(role_id, 0)) + 1


func _poll_retreats() -> void:
	if _roster == null:
		return
	for team in [0, 1]:
		for ctrl in _roster.get_all_ai_controllers(team):
			if not is_instance_valid(ctrl) or not ctrl.has_method("get_current_goal"):
				continue
			var goal: String = str(ctrl.call("get_current_goal"))
			var id: int = ctrl.get_instance_id()
			var prev: String = str(_last_goal.get(id, ""))
			if goal != prev:
				if goal == "RETREAT_REPAIR":
					_stats[str(team)]["retreat_repair"] += 1
				elif goal == "RETREAT_RESUPPLY":
					_stats[str(team)]["retreat_resupply"] += 1
				_last_goal[id] = goal


func _make_result(index: int, wall_begin: float, winner: int, reason: String, snapshot: Dictionary, error: bool) -> Dictionary:
	var label: String = "draw"
	if winner == 0:
		label = "team0"
	elif winner == 1:
		label = "team1"
	var f_ratio: float = 0.0
	var e_ratio: float = 0.0
	if snapshot.has("friendly_core_max_hp") and float(snapshot["friendly_core_max_hp"]) > 0.0:
		f_ratio = float(snapshot["friendly_core_hp"]) / float(snapshot["friendly_core_max_hp"])
		e_ratio = float(snapshot["enemy_core_hp"]) / float(snapshot["enemy_core_max_hp"])
	var plants0: int = 0
	var plants1: int = 0
	for p in snapshot.get("plants", []):
		var o: int = int((p as Dictionary).get("owner_team", -1))
		if o == 0:
			plants0 += 1
		elif o == 1:
			plants1 += 1
	var teams: Dictionary = {}
	for k in ["0", "1"]:
		var s: Dictionary = (_stats[k] as Dictionary).duplicate(true) if _stats.has(k) else _new_team_stats()
		teams[k] = s
	teams["0"]["core_hp_ratio"] = f_ratio
	teams["1"]["core_hp_ratio"] = e_ratio
	teams["0"]["gauge"] = float(snapshot.get("friendly_gauge", 0.0))
	teams["1"]["gauge"] = float(snapshot.get("enemy_gauge", 0.0))
	teams["0"]["plants"] = plants0
	teams["1"]["plants"] = plants1
	return {
		"index": index,
		"seed": base_seed + index,
		"winner": winner,
		"winner_label": label,
		"reason": reason,
		"duration_sec": float(_ticks) * _tick_dt,
		"wall_sec": _wall_elapsed() - wall_begin,
		"teams": teams,
		"error": error,
	}


# ---------------------------------------------------------------- 集計・出力

func _summarize(results: Array) -> Dictionary:
	var n: int = results.size()
	var wins0: int = 0
	var wins1: int = 0
	var draws: int = 0
	var reasons: Dictionary = {}
	var dur: float = 0.0
	var sums: Dictionary = {"0": {}, "1": {}}
	var keys := ["kills", "losses", "retreat_repair", "retreat_resupply", "pile_hits", "pile_misses", "pile_dash_missed", "pile_aborted", "core_hp_ratio", "gauge", "plants"]
	for k in ["0", "1"]:
		for key in keys:
			sums[k][key] = 0.0
	for r in results:
		match int(r["winner"]):
			0: wins0 += 1
			1: wins1 += 1
			_: draws += 1
		reasons[r["reason"]] = int(reasons.get(r["reason"], 0)) + 1
		dur += float(r["duration_sec"])
		for k in ["0", "1"]:
			for key in keys:
				sums[k][key] += float(r["teams"][k].get(key, 0.0))
	var avg: Dictionary = {"0": {}, "1": {}}
	for k in ["0", "1"]:
		for key in keys:
			avg[k][key] = (sums[k][key] / float(n)) if n > 0 else 0.0
	var denom: float = float(maxi(n, 1))
	return {
		"matches": n,
		"team0_wins": wins0, "team1_wins": wins1, "draws": draws,
		"team0_win_rate": float(wins0) / denom,
		"team1_win_rate": float(wins1) / denom,
		"draw_rate": float(draws) / denom,
		"reasons": reasons,
		"avg_duration_sec": (dur / float(n)) if n > 0 else 0.0,
		"avg_per_team": avg,
		"mirror": mirror,
	}


func _print_human_summary(s: Dictionary) -> void:
	print("========== AI_SIM 要約 ==========")
	print("試合数: %d  (構成: %s)" % [int(s["matches"]), "両チーム同一(敵側構成)" if bool(s["mirror"]) else "味方=本番編成+vanguard / 敵=本番編成"])
	print("team0 勝ち: %d (%.0f%%)  team1 勝ち: %d (%.0f%%)  引き分け: %d (%.0f%%)" % [
		int(s["team0_wins"]), float(s["team0_win_rate"]) * 100.0,
		int(s["team1_wins"]), float(s["team1_win_rate"]) * 100.0,
		int(s["draws"]), float(s["draw_rate"]) * 100.0])
	print("終了理由: " + str(s["reasons"]))
	print("平均所要時間: %.1f 秒" % float(s["avg_duration_sec"]))
	for k in ["0", "1"]:
		var a: Dictionary = s["avg_per_team"][k]
		print("team%s 平均: 撃破 %.2f / 被撃破 %.2f / 撤退(修理) %.2f / 撤退(補給) %.2f / パイル命中 %.2f / ミス %.2f / コアHP率 %.2f / ゲージ %.0f / プラント %.2f" % [
			k, a["kills"], a["losses"], a["retreat_repair"], a["retreat_resupply"],
			a["pile_hits"], a["pile_misses"], a["core_hp_ratio"], a["gauge"], a["plants"]])


func _write_result(payload: Dictionary) -> String:
	var dir_abs: String = ProjectSettings.globalize_path(RESULT_DIR)
	var err: int = DirAccess.make_dir_recursive_absolute(dir_abs)
	if err != OK:
		printerr("AI_SIM: cannot create result dir: " + dir_abs)
		return ""
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "").replace("-", "")
	var prefix: String = ("%s_" % tag) if tag != "" else ""
	var file_path: String = dir_abs.path_join("%ssim_%s_m%d.json" % [prefix, stamp, matches])
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		printerr("AI_SIM: cannot write result file: " + file_path)
		return ""
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
	return file_path
