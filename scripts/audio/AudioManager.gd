class_name AudioManager
extends Node

const POOL_2D_SIZE := 10
const POOL_3D_SIZE := 14

const MIN_SAFE_DB := -36.0
const MAX_SAFE_DB := -2.0

const BUS_SFX: StringName = &"SFX"
const BUS_AMBIENT: StringName = &"Ambient"
const BUS_MASTER: StringName = &"Master"

static var instance: AudioManager = null

var _initialized: bool = false
var _streams: Dictionary = {}
var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _pool_2d_index: int = 0
var _pool_3d_index: int = 0

var _roller_player: AudioStreamPlayer = null
var _drift_player: AudioStreamPlayer = null
var _ambience_player: AudioStreamPlayer = null
var _turnpick_grind_player: AudioStreamPlayer = null
var _turnpick_grind_sources: Dictionary = {}

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _play_counts: Dictionary = {}


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	stop_all()
	if instance == self:
		instance = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		stop_all()
		if instance == self:
			instance = null


func _ready() -> void:
	_ensure_initialized()


func _ensure_initialized() -> void:
	if _initialized:
		return
	_initialized = true
	_rng.seed = 19830401
	_reset_counts_dict()

	# Pre-generate and cache all procedural AudioStreamWAV streams
	_streams["gunshot_heavy_mg"] = ProceduralSfxFactory.create_gunshot("heavy_mg")
	_streams["gunshot_auto_cannon"] = ProceduralSfxFactory.create_gunshot("auto_cannon")
	_streams["gunshot_smoothbore_cannon"] = ProceduralSfxFactory.create_gunshot("smoothbore_cannon")
	_streams["gunshot_smg"] = ProceduralSfxFactory.create_gunshot("smg")
	_streams["shell_clink"] = ProceduralSfxFactory.create_shell_clink()
	_streams["impact_dirt"] = ProceduralSfxFactory.create_impact(false)
	_streams["impact_metal"] = ProceduralSfxFactory.create_impact(true)
	_streams["roller_loop"] = ProceduralSfxFactory.create_roller_loop()
	_streams["drift_loop"] = ProceduralSfxFactory.create_drift_screech_loop()
	_streams["radio_chirp"] = ProceduralSfxFactory.create_radio_chirp()
	_streams["alarm"] = ProceduralSfxFactory.create_alarm()
	_streams["ambience"] = ProceduralSfxFactory.create_battlefield_ambience()
	_streams["turnpick_plant"] = ProceduralSfxFactory.create_turnpick_plant()
	_streams["turnpick_grind_loop"] = ProceduralSfxFactory.create_turnpick_grind_loop()
	_streams["turnpick_retract"] = ProceduralSfxFactory.create_turnpick_retract()
	_streams["javelin_lock"] = ProceduralSfxFactory.create_javelin_lock()
	_streams["javelin_launch"] = ProceduralSfxFactory.create_javelin_launch()
	_streams["missile_warning"] = ProceduralSfxFactory.create_missile_warning()
	_streams["flare_launch"] = ProceduralSfxFactory.create_flare_launch()
	_streams["core_alert"] = ProceduralSfxFactory.create_core_alert()
	_streams["pile_bunker_dash"] = ProceduralSfxFactory.create_pile_bunker_dash()
	_streams["pile_bunker_grab"] = ProceduralSfxFactory.create_pile_bunker_grab()
	_streams["pile_bunker_charge"] = ProceduralSfxFactory.create_pile_bunker_charge()
	_streams["pile_bunker_impact"] = ProceduralSfxFactory.create_pile_bunker_impact()
	_streams["pile_bunker_shatter"] = ProceduralSfxFactory.create_pile_bunker_shatter()

	var sfx_bus: StringName = _resolve_audio_bus(BUS_SFX)
	var ambient_bus: StringName = _resolve_audio_bus(BUS_AMBIENT)

	# 2D one-shot pool (cockpit/HUD/origin fallback)
	for i in range(POOL_2D_SIZE):
		var p2d := AudioStreamPlayer.new()
		p2d.name = "Sfx2D_%02d" % i
		p2d.bus = sfx_bus
		p2d.volume_db = -8.0
		add_child(p2d)
		_pool_2d.append(p2d)

	# 3D one-shot pool (spatialized battlefield sounds)
	for i in range(POOL_3D_SIZE):
		var p3d := AudioStreamPlayer3D.new()
		p3d.name = "Sfx3D_%02d" % i
		p3d.bus = sfx_bus
		p3d.volume_db = -6.0
		p3d.unit_size = 18.0
		p3d.max_distance = 160.0
		p3d.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p3d)
		_pool_3d.append(p3d)

	# Dedicated loop players
	_roller_player = AudioStreamPlayer.new()
	_roller_player.name = "RollerLoopPlayer"
	_roller_player.bus = sfx_bus
	_roller_player.stream = _streams["roller_loop"]
	_roller_player.volume_db = -18.0
	add_child(_roller_player)

	_drift_player = AudioStreamPlayer.new()
	_drift_player.name = "DriftScreechLoopPlayer"
	_drift_player.bus = sfx_bus
	_drift_player.stream = _streams["drift_loop"]
	_drift_player.volume_db = -15.0
	add_child(_drift_player)

	_ambience_player = AudioStreamPlayer.new()
	_ambience_player.name = "BattlefieldAmbiencePlayer"
	_ambience_player.bus = ambient_bus
	_ambience_player.stream = _streams["ambience"]
	_ambience_player.volume_db = -16.0
	add_child(_ambience_player)

	_turnpick_grind_player = AudioStreamPlayer.new()
	_turnpick_grind_player.name = "TurnPickGrindLoopPlayer"
	_turnpick_grind_player.bus = sfx_bus
	_turnpick_grind_player.stream = _streams["turnpick_grind_loop"]
	_turnpick_grind_player.volume_db = -11.0
	add_child(_turnpick_grind_player)


func _resolve_audio_bus(preferred_bus: StringName) -> StringName:
	if AudioServer.get_bus_index(String(preferred_bus)) >= 0:
		return preferred_bus
	return BUS_MASTER


func _reset_counts_dict() -> void:
	_play_counts = {
		"gunshot": 0,
		"shell_clink": 0,
		"impact": 0,
		"radio_chirp": 0,
		"alarm": 0,
		"roller_start": 0,
		"drift_start": 0,
		"ambience_start": 0,
		"turnpick_plant": 0,
		"turnpick_grind_start": 0,
		"turnpick_retract": 0,
		"javelin_lock": 0,
		"javelin_launch": 0,
		"missile_warning": 0,
		"flare_launch": 0,
		"core_alert": 0,
		"pile_bunker": 0,
		"pile_bunker_dash": 0,
		"pile_bunker_grab": 0,
		"pile_bunker_charge": 0,
		"pile_bunker_impact": 0,
		"pile_bunker_shatter": 0,
	}


func _increment_count(category: String) -> void:
	_play_counts[category] = int(_play_counts.get(category, 0)) + 1


func _next_2d_player() -> AudioStreamPlayer:
	for p in _pool_2d:
		if not p.playing:
			return p
	var chosen := _pool_2d[_pool_2d_index]
	_pool_2d_index = (_pool_2d_index + 1) % _pool_2d.size()
	return chosen


func _next_3d_player() -> AudioStreamPlayer3D:
	for p in _pool_3d:
		if not p.playing:
			return p
	var chosen := _pool_3d[_pool_3d_index]
	_pool_3d_index = (_pool_3d_index + 1) % _pool_3d.size()
	return chosen


func _play_spatial_or_2d(stream: AudioStreamWAV, world_pos: Vector3, volume_db: float, pitch_scale: float) -> void:
	if stream == null:
		return
	var safe_db := clampf(volume_db, MIN_SAFE_DB, MAX_SAFE_DB)
	var safe_pitch := clampf(pitch_scale, 0.5, 2.0)
	if world_pos != Vector3.ZERO and is_inside_tree():
		var p3d := _next_3d_player()
		p3d.stop()
		p3d.global_position = world_pos
		p3d.stream = stream
		p3d.volume_db = safe_db
		p3d.pitch_scale = safe_pitch
		p3d.play()
	else:
		var p2d := _next_2d_player()
		p2d.stop()
		p2d.stream = stream
		p2d.volume_db = safe_db
		p2d.pitch_scale = safe_pitch
		p2d.play()


func play_gunshot(weapon_id: String = "heavy_mg", world_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_initialized()
	var id := weapon_id.to_lower()
	var key := "gunshot_" + id
	if not _streams.has(key):
		key = "gunshot_heavy_mg"

	var vol_db := -4.3
	if id == "smoothbore_cannon":
		vol_db = -3.8
	elif id == "auto_cannon":
		vol_db = -4.3
	elif id == "smg":
		vol_db = -4.5

	var pitch := _rng.randf_range(0.94, 1.06)
	var stream: AudioStreamWAV = _streams[key]
	_play_spatial_or_2d(stream, world_pos, vol_db, pitch)
	_increment_count("gunshot")


func play_shell_clink(world_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_initialized()
	var pitch := _rng.randf_range(0.90, 1.12)
	var stream: AudioStreamWAV = _streams["shell_clink"]
	_play_spatial_or_2d(stream, world_pos, -7.5, pitch)
	_increment_count("shell_clink")


func play_impact(world_pos: Vector3 = Vector3.ZERO, is_metal: bool = false) -> void:
	_ensure_initialized()
	var key := "impact_metal" if is_metal else "impact_dirt"
	var vol_db := -5.0 if is_metal else -7.8
	var pitch := _rng.randf_range(0.90, 1.10)
	var stream: AudioStreamWAV = _streams[key]
	_play_spatial_or_2d(stream, world_pos, vol_db, pitch)
	_increment_count("impact")


func play_radio_chirp() -> void:
	_ensure_initialized()
	var p2d := _next_2d_player()
	p2d.stop()
	p2d.stream = _streams["radio_chirp"]
	p2d.volume_db = clampf(-7.5, MIN_SAFE_DB, MAX_SAFE_DB)
	p2d.pitch_scale = _rng.randf_range(0.96, 1.04)
	p2d.play()
	_increment_count("radio_chirp")


func play_alarm(kind: String = "warning") -> void:
	_ensure_initialized()
	var k := kind.to_lower()
	var vol_db := -8.2
	var pitch := 1.0
	if k == "critical" or k == "core_damage":
		vol_db = -6.7
		pitch = 1.16
	elif k == "part_broken" or k == "damage":
		vol_db = -7.2
		pitch = 0.94

	var p2d := _next_2d_player()
	p2d.stop()
	p2d.stream = _streams["alarm"]
	p2d.volume_db = clampf(vol_db, MIN_SAFE_DB, MAX_SAFE_DB)
	p2d.pitch_scale = pitch
	p2d.play()
	_increment_count("alarm")


func update_roller_audio(speed_ratio: float, is_drifting: bool, is_grounded: bool) -> void:
	_ensure_initialized()
	var clamped_speed := clampf(speed_ratio, 0.0, 1.5)
	var should_roll := is_grounded and clamped_speed >= 0.05

	if not should_roll:
		if _roller_player.playing:
			_roller_player.stop()
		if _drift_player.playing:
			_drift_player.stop()
		return

	var norm_speed := clampf(clamped_speed, 0.0, 1.0)
	_roller_player.volume_db = clampf(lerpf(-17.0, -9.0, norm_speed), MIN_SAFE_DB, MAX_SAFE_DB)
	_roller_player.pitch_scale = clampf(lerpf(0.75, 1.35, clamped_speed / 1.5), 0.5, 2.0)
	if not _roller_player.playing:
		_roller_player.play()
		_increment_count("roller_start")

	var should_drift := is_drifting and clamped_speed >= 0.10 and _turnpick_grind_sources.is_empty()
	if should_drift:
		_drift_player.volume_db = clampf(lerpf(-15.7, -7.7, norm_speed), MIN_SAFE_DB, MAX_SAFE_DB)
		_drift_player.pitch_scale = clampf(lerpf(0.90, 1.25, norm_speed), 0.5, 2.0)
		if not _drift_player.playing:
			_drift_player.play()
			_increment_count("drift_start")
	else:
		if _drift_player.playing:
			_drift_player.stop()


func start_ambience() -> void:
	_ensure_initialized()
	_ambience_player.volume_db = clampf(-12.0, MIN_SAFE_DB, MAX_SAFE_DB)
	_ambience_player.pitch_scale = 1.0
	if not _ambience_player.playing:
		_ambience_player.play()
		_increment_count("ambience_start")


func stop_ambience() -> void:
	_ensure_initialized()
	if _ambience_player.playing:
		_ambience_player.stop()


func play_turnpick_plant(world_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_initialized()
	var pitch := _rng.randf_range(0.90, 1.02)
	var stream: AudioStreamWAV = _streams["turnpick_plant"]
	_play_spatial_or_2d(stream, world_pos, -3.6, pitch)
	_increment_count("turnpick_plant")


func set_turnpick_grind(active: bool, intensity: float = 1.0, source_id: int = 0, speed_ratio: float = 1.0) -> void:
	_ensure_initialized()
	if active:
		_turnpick_grind_sources[source_id] = {
			"intensity": clampf(intensity, 0.1, 1.5),
			"speed_ratio": clampf(speed_ratio, 0.0, 1.2),
		}
	else:
		_turnpick_grind_sources.erase(source_id)

	if _turnpick_grind_sources.is_empty():
		if _turnpick_grind_player != null and _turnpick_grind_player.playing:
			_turnpick_grind_player.stop()
		return

	var max_intensity := 0.0
	var max_speed_ratio := 0.0
	for val in _turnpick_grind_sources.values():
		if val is Dictionary:
			var d: Dictionary = val
			max_intensity = maxf(max_intensity, float(d.get("intensity", 0.5)))
			max_speed_ratio = maxf(max_speed_ratio, float(d.get("speed_ratio", 0.5)))
		else:
			max_intensity = maxf(max_intensity, float(val))
			max_speed_ratio = maxf(max_speed_ratio, float(val))

	var norm := clampf(max_intensity, 0.0, 1.0)
	var speed_norm := clampf(max_speed_ratio, 0.0, 1.0)
	# Suppress normal roller drift screech while the metal spike is gouging the road
	if _drift_player != null and _drift_player.playing:
		_drift_player.stop()
	var effective_gain := clampf(norm * (0.45 + 0.55 * speed_norm), 0.0, 1.0)
	_turnpick_grind_player.volume_db = clampf(lerpf(-14.5, -6.5, effective_gain), MIN_SAFE_DB, MAX_SAFE_DB)
	# Pitch lowers naturally as scraping slows and gets coarser
	_turnpick_grind_player.pitch_scale = clampf(lerpf(0.72, 1.12, speed_norm), 0.5, 2.0)
	if not _turnpick_grind_player.playing:
		_turnpick_grind_player.play()
		_increment_count("turnpick_grind_start")


func play_turnpick_retract(world_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_initialized()
	var pitch := _rng.randf_range(0.94, 1.06)
	var stream: AudioStreamWAV = _streams["turnpick_retract"]
	_play_spatial_or_2d(stream, world_pos, -6.9, pitch)
	_increment_count("turnpick_retract")


func play_javelin_lock(locked_complete: bool = false) -> void:
	_ensure_initialized()
	var p2d := _next_2d_player()
	p2d.stop()
	p2d.stream = _streams["javelin_lock"]
	p2d.volume_db = clampf(-7.5 if locked_complete else -10.5, MIN_SAFE_DB, MAX_SAFE_DB)
	p2d.pitch_scale = 1.32 if locked_complete else 0.96
	p2d.play()
	_increment_count("javelin_lock")


func play_javelin_launch(world_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_initialized()
	var pitch := _rng.randf_range(0.95, 1.05)
	var stream: AudioStreamWAV = _streams["javelin_launch"]
	_play_spatial_or_2d(stream, world_pos, -4.2, pitch)
	_increment_count("javelin_launch")


func play_missile_warning() -> void:
	_ensure_initialized()
	var p2d := _next_2d_player()
	p2d.stop()
	p2d.stream = _streams["missile_warning"]
	p2d.volume_db = clampf(-6.2, MIN_SAFE_DB, MAX_SAFE_DB)
	p2d.pitch_scale = 1.0
	p2d.play()
	_increment_count("missile_warning")


func play_flare_launch(world_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_initialized()
	var pitch := _rng.randf_range(0.94, 1.08)
	var stream: AudioStreamWAV = _streams["flare_launch"]
	_play_spatial_or_2d(stream, world_pos, -5.3, pitch)
	_increment_count("flare_launch")


func play_core_alert() -> void:
	_ensure_initialized()
	var p2d := _next_2d_player()
	p2d.stop()
	p2d.stream = _streams["core_alert"]
	p2d.volume_db = clampf(-6.0, MIN_SAFE_DB, MAX_SAFE_DB)
	p2d.pitch_scale = 1.0
	p2d.play()
	_increment_count("core_alert")


func play_pile_bunker_sfx(event_name: String, world_pos: Vector3 = Vector3.ZERO) -> bool:
	_ensure_initialized()
	var ev := event_name.strip_edges().to_lower()
	var key := "pile_bunker_" + ev
	if not _streams.has(key):
		return false

	var vol_db := -5.0
	var pitch := 1.0
	match ev:
		"dash":
			vol_db = -5.6
			pitch = _rng.randf_range(0.95, 1.05)
		"grab":
			vol_db = -5.0
			pitch = _rng.randf_range(0.94, 1.04)
		"charge":
			vol_db = -5.8
			pitch = _rng.randf_range(0.97, 1.03)
		"impact":
			vol_db = -6.3
			pitch = _rng.randf_range(0.94, 1.02)
		"shatter":
			vol_db = -5.7
			pitch = _rng.randf_range(0.93, 1.04)
		_:
			return false

	var stream: AudioStreamWAV = _streams[key]
	_play_spatial_or_2d(stream, world_pos, vol_db, pitch)
	_increment_count("pile_bunker")
	_increment_count(key)
	return true


func stop_all() -> void:
	_turnpick_grind_sources.clear()
	if not _initialized:
		return
	for p2d: AudioStreamPlayer in _pool_2d:
		if p2d != null and is_instance_valid(p2d) and p2d.playing:
			p2d.stop()
	for p3d: AudioStreamPlayer3D in _pool_3d:
		if p3d != null and is_instance_valid(p3d) and p3d.playing:
			p3d.stop()
	if _roller_player != null and is_instance_valid(_roller_player) and _roller_player.playing:
		_roller_player.stop()
	if _drift_player != null and is_instance_valid(_drift_player) and _drift_player.playing:
		_drift_player.stop()
	if _ambience_player != null and is_instance_valid(_ambience_player) and _ambience_player.playing:
		_ambience_player.stop()
	if _turnpick_grind_player != null and is_instance_valid(_turnpick_grind_player) and _turnpick_grind_player.playing:
		_turnpick_grind_player.stop()


func get_play_counts() -> Dictionary:
	_ensure_initialized()
	return _play_counts.duplicate()


func reset_play_counts() -> void:
	_ensure_initialized()
	_reset_counts_dict()


func is_roller_playing() -> bool:
	return _roller_player != null and _roller_player.playing


func is_drift_playing() -> bool:
	return _drift_player != null and _drift_player.playing


func is_ambience_playing() -> bool:
	return _ambience_player != null and _ambience_player.playing


func is_turnpick_grind_playing() -> bool:
	return _turnpick_grind_player != null and _turnpick_grind_player.playing


func get_cached_stream(key: String) -> AudioStreamWAV:
	_ensure_initialized()
	return _streams.get(key, null) as AudioStreamWAV
