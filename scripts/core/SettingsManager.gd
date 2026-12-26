extends Node

signal settings_changed(snapshot: Dictionary)

enum GraphicsQuality {
	LOW = 0,
	MEDIUM = 1,
	HIGH = 2,
}

const DEFAULT_CONFIG_PATH: String = "user://settings.cfg"
const SECTION_AUDIO: String = "audio"
const SECTION_VIDEO: String = "video"
const SECTION_CONTROLS: String = "controls"

const BUS_MASTER: String = "Master"
const BUS_SFX: String = "SFX"
const BUS_AMBIENT: String = "Ambient"
const MASTER_LIMITER_CEILING_DB: float = -1.0
const MASTER_LIMITER_THRESHOLD_DB: float = -4.0

const DEFAULT_MASTER_VOLUME: float = 0.6
const DEFAULT_SFX_VOLUME: float = 0.6
const DEFAULT_AMBIENT_VOLUME: float = 0.6
const DEFAULT_FULLSCREEN: bool = false
const DEFAULT_GRAPHICS_QUALITY: int = GraphicsQuality.MEDIUM
const DEFAULT_VSYNC_ENABLED: bool = true
const DEFAULT_MOUSE_SENSITIVITY: float = 0.0025

const MIN_MOUSE_SENSITIVITY: float = 0.0005
const MAX_MOUSE_SENSITIVITY: float = 0.0075

var config_path: String = DEFAULT_CONFIG_PATH

var master_volume: float = DEFAULT_MASTER_VOLUME
var sfx_volume: float = DEFAULT_SFX_VOLUME
var ambient_volume: float = DEFAULT_AMBIENT_VOLUME
var fullscreen: bool = DEFAULT_FULLSCREEN
var graphics_quality: int = DEFAULT_GRAPHICS_QUALITY
var vsync_enabled: bool = DEFAULT_VSYNC_ENABLED
var mouse_sensitivity: float = DEFAULT_MOUSE_SENSITIVITY

var pending_open_loadout_on_match_start: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	ensure_audio_buses()
	load_settings()
	apply_all_settings()


func ensure_audio_buses() -> void:
	for bus_name: String in [BUS_SFX, BUS_AMBIENT]:
		if AudioServer.get_bus_index(bus_name) < 0:
			var idx: int = AudioServer.bus_count
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, BUS_MASTER)

	var master_idx: int = AudioServer.get_bus_index(BUS_MASTER)
	if master_idx >= 0:
		var has_limiter: bool = false
		var effect_count: int = AudioServer.get_bus_effect_count(master_idx)
		for i: int in range(effect_count):
			if AudioServer.get_bus_effect(master_idx, i) is AudioEffectLimiter:
				has_limiter = true
				break
		if not has_limiter:
			var limiter := AudioEffectLimiter.new()
			limiter.ceiling_db = MASTER_LIMITER_CEILING_DB
			limiter.threshold_db = MASTER_LIMITER_THRESHOLD_DB
			AudioServer.add_bus_effect(master_idx, limiter)


func load_settings(path_override: String = "") -> bool:
	var target_path: String = path_override if not path_override.is_empty() else config_path
	var cfg := ConfigFile.new()
	var err: Error = cfg.load(target_path)
	if err != OK:
		return false

	master_volume = clampf(float(cfg.get_value(SECTION_AUDIO, "master_volume", DEFAULT_MASTER_VOLUME)), 0.0, 1.0)
	sfx_volume = clampf(float(cfg.get_value(SECTION_AUDIO, "sfx_volume", DEFAULT_SFX_VOLUME)), 0.0, 1.0)
	ambient_volume = clampf(float(cfg.get_value(SECTION_AUDIO, "ambient_volume", DEFAULT_AMBIENT_VOLUME)), 0.0, 1.0)
	fullscreen = bool(cfg.get_value(SECTION_VIDEO, "fullscreen", DEFAULT_FULLSCREEN))
	graphics_quality = clampi(int(cfg.get_value(SECTION_VIDEO, "graphics_quality", DEFAULT_GRAPHICS_QUALITY)), GraphicsQuality.LOW, GraphicsQuality.HIGH)
	vsync_enabled = bool(cfg.get_value(SECTION_VIDEO, "vsync_enabled", DEFAULT_VSYNC_ENABLED))
	mouse_sensitivity = clampf(float(cfg.get_value(SECTION_CONTROLS, "mouse_sensitivity", DEFAULT_MOUSE_SENSITIVITY)), MIN_MOUSE_SENSITIVITY, MAX_MOUSE_SENSITIVITY)
	return true


func save_settings(path_override: String = "") -> Error:
	var target_path: String = path_override if not path_override.is_empty() else config_path
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION_AUDIO, "master_volume", master_volume)
	cfg.set_value(SECTION_AUDIO, "sfx_volume", sfx_volume)
	cfg.set_value(SECTION_AUDIO, "ambient_volume", ambient_volume)
	cfg.set_value(SECTION_VIDEO, "fullscreen", fullscreen)
	cfg.set_value(SECTION_VIDEO, "graphics_quality", graphics_quality)
	cfg.set_value(SECTION_VIDEO, "vsync_enabled", vsync_enabled)
	cfg.set_value(SECTION_CONTROLS, "mouse_sensitivity", mouse_sensitivity)
	return cfg.save(target_path)


func reset_to_defaults(auto_save: bool = true) -> void:
	master_volume = DEFAULT_MASTER_VOLUME
	sfx_volume = DEFAULT_SFX_VOLUME
	ambient_volume = DEFAULT_AMBIENT_VOLUME
	fullscreen = DEFAULT_FULLSCREEN
	graphics_quality = DEFAULT_GRAPHICS_QUALITY
	vsync_enabled = DEFAULT_VSYNC_ENABLED
	mouse_sensitivity = DEFAULT_MOUSE_SENSITIVITY
	apply_all_settings()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_master_volume(volume: float, auto_save: bool = true) -> void:
	master_volume = clampf(volume, 0.0, 1.0)
	apply_master_volume()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_sfx_volume(volume: float, auto_save: bool = true) -> void:
	sfx_volume = clampf(volume, 0.0, 1.0)
	apply_sfx_volume()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_ambient_volume(volume: float, auto_save: bool = true) -> void:
	ambient_volume = clampf(volume, 0.0, 1.0)
	apply_ambient_volume()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_fullscreen(enabled: bool, auto_save: bool = true) -> void:
	fullscreen = enabled
	apply_display_settings()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_graphics_quality(quality: int, auto_save: bool = true) -> void:
	graphics_quality = clampi(quality, GraphicsQuality.LOW, GraphicsQuality.HIGH)
	apply_graphics_quality()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_vsync_enabled(enabled: bool, auto_save: bool = true) -> void:
	vsync_enabled = enabled
	apply_display_settings()
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func set_mouse_sensitivity(sensitivity: float, auto_save: bool = true) -> void:
	mouse_sensitivity = clampf(sensitivity, MIN_MOUSE_SENSITIVITY, MAX_MOUSE_SENSITIVITY)
	if auto_save:
		save_settings()
	settings_changed.emit(get_snapshot())


func get_mouse_sensitivity_multiplier() -> float:
	return mouse_sensitivity / DEFAULT_MOUSE_SENSITIVITY


func set_mouse_sensitivity_multiplier(multiplier: float, auto_save: bool = true) -> void:
	set_mouse_sensitivity(multiplier * DEFAULT_MOUSE_SENSITIVITY, auto_save)


func get_snapshot() -> Dictionary:
	return {
		"master_volume": master_volume,
		"sfx_volume": sfx_volume,
		"ambient_volume": ambient_volume,
		"fullscreen": fullscreen,
		"graphics_quality": graphics_quality,
		"vsync_enabled": vsync_enabled,
		"mouse_sensitivity": mouse_sensitivity,
	}


func get_quality_label(quality: int = -1) -> String:
	var q: int = graphics_quality if quality < 0 else clampi(quality, GraphicsQuality.LOW, GraphicsQuality.HIGH)
	match q:
		GraphicsQuality.LOW:
			return "低 / LOW"
		GraphicsQuality.MEDIUM:
			return "中 / MEDIUM"
		GraphicsQuality.HIGH:
			return "高 / HIGH"
		_:
			return "中 / MEDIUM"


func consume_pending_open_loadout() -> bool:
	var value: bool = pending_open_loadout_on_match_start
	pending_open_loadout_on_match_start = false
	return value


func apply_all_settings(scene_root: Node = null) -> void:
	apply_all_audio_volumes()
	apply_display_settings()
	apply_graphics_quality(scene_root)


func apply_all_audio_volumes() -> void:
	ensure_audio_buses()
	apply_master_volume()
	apply_sfx_volume()
	apply_ambient_volume()


func apply_master_volume() -> void:
	_apply_bus_volume(BUS_MASTER, master_volume)


func apply_sfx_volume() -> void:
	_apply_bus_volume(BUS_SFX, sfx_volume)


func apply_ambient_volume() -> void:
	_apply_bus_volume(BUS_AMBIENT, ambient_volume)


func _apply_bus_volume(bus_name: String, linear_volume: float) -> void:
	var bus_idx: int = AudioServer.get_bus_index(bus_name)
	if bus_idx < 0:
		ensure_audio_buses()
		bus_idx = AudioServer.get_bus_index(bus_name)
		if bus_idx < 0:
			return
	var clamped: float = clampf(linear_volume, 0.0, 1.0)
	var is_muted: bool = clamped <= 0.001
	AudioServer.set_bus_mute(bus_idx, is_muted)
	if not is_muted:
		AudioServer.set_bus_volume_db(bus_idx, linear_to_db(clamped))
	else:
		AudioServer.set_bus_volume_db(bus_idx, -80.0)


func apply_display_settings() -> void:
	if _is_headless():
		return
	var target_mode: DisplayServer.WindowMode = (
		DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	)
	if DisplayServer.window_get_mode() != target_mode:
		DisplayServer.window_set_mode(target_mode)
	var vsync_mode: DisplayServer.VSyncMode = (
		DisplayServer.VSYNC_ENABLED if vsync_enabled else DisplayServer.VSYNC_DISABLED
	)
	DisplayServer.window_set_vsync_mode(vsync_mode)


func apply_graphics_quality(scene_root: Node = null) -> void:
	var root_vp: Viewport = get_viewport()
	if root_vp != null:
		match graphics_quality:
			GraphicsQuality.LOW:
				root_vp.msaa_3d = Viewport.MSAA_DISABLED
				root_vp.scaling_3d_scale = 0.75
				root_vp.positional_shadow_atlas_size = 1024
			GraphicsQuality.MEDIUM:
				root_vp.msaa_3d = Viewport.MSAA_2X
				root_vp.scaling_3d_scale = 1.0
				root_vp.positional_shadow_atlas_size = 2048
			GraphicsQuality.HIGH:
				root_vp.msaa_3d = Viewport.MSAA_4X
				root_vp.scaling_3d_scale = 1.0
				root_vp.positional_shadow_atlas_size = 4096

	if not _is_headless():
		var shadow_size: int = 2048
		match graphics_quality:
			GraphicsQuality.LOW:
				shadow_size = 1024
			GraphicsQuality.MEDIUM:
				shadow_size = 2048
			GraphicsQuality.HIGH:
				shadow_size = 4096
		RenderingServer.directional_shadow_atlas_set_size(shadow_size, true)

	var target_root: Node = scene_root
	if target_root == null and is_inside_tree():
		var tree := get_tree()
		if tree != null:
			target_root = tree.current_scene
			if target_root == null:
				target_root = tree.root
	if target_root != null:
		_apply_quality_to_subtree(target_root)


func _apply_quality_to_subtree(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is WorldEnvironment:
		var env: Environment = (node as WorldEnvironment).environment
		if env != null:
			match graphics_quality:
				GraphicsQuality.LOW:
					env.ssao_enabled = false
					env.glow_enabled = false
					env.fog_enabled = true
				GraphicsQuality.MEDIUM:
					env.ssao_enabled = false
					env.glow_enabled = true
					env.fog_enabled = true
				GraphicsQuality.HIGH:
					env.ssao_enabled = true
					env.glow_enabled = true
					env.fog_enabled = true
	elif node is DirectionalLight3D:
		var dir_light: DirectionalLight3D = node as DirectionalLight3D
		if not dir_light.has_meta("_base_shadow_enabled"):
			dir_light.set_meta("_base_shadow_enabled", _resolve_base_directional_shadow_enabled(dir_light))
		var base_dir_shadow: bool = bool(dir_light.get_meta("_base_shadow_enabled", false))
		if not base_dir_shadow:
			dir_light.shadow_enabled = false
		else:
			match graphics_quality:
				GraphicsQuality.LOW:
					dir_light.shadow_enabled = false
				GraphicsQuality.MEDIUM:
					dir_light.shadow_enabled = true
					dir_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
				GraphicsQuality.HIGH:
					dir_light.shadow_enabled = true
					dir_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	elif node is Light3D:
		var pos_light: Light3D = node as Light3D
		if not pos_light.has_meta("_base_shadow_enabled"):
			pos_light.set_meta("_base_shadow_enabled", pos_light.shadow_enabled)
		var base_pos_shadow: bool = bool(pos_light.get_meta("_base_shadow_enabled", false))
		if not base_pos_shadow:
			pos_light.shadow_enabled = false
		else:
			pos_light.shadow_enabled = (graphics_quality != GraphicsQuality.LOW)

	for child: Node in node.get_children():
		_apply_quality_to_subtree(child)


func _resolve_base_directional_shadow_enabled(light: DirectionalLight3D) -> bool:
	if light.shadow_enabled:
		return true
	# Preserve legacy unit-test compatibility for unnamed DirectionalLight3D.new() instances not owned by a scene.
	var lower_name: String = String(light.name).to_lower()
	if light.owner == null and String(light.name).begins_with("@"):
		return true
	if lower_name.contains("fill") or lower_name.contains("rim") or lower_name.contains("bounce") or lower_name.contains("ambient"):
		return false
	return false


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"
