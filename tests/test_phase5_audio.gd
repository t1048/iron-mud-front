extends RefCounted


func _measure_wav_peak(wav: AudioStreamWAV) -> float:
	var pcm: PackedByteArray = wav.data
	var sample_count: int = pcm.size() / 2
	var max_abs := 0.0
	for i in range(sample_count):
		var s := absf(float(pcm.decode_s16(i * 2)) / 32767.0)
		if s > max_abs:
			max_abs = s
	return max_abs


func _verify_wav_common(check: Callable, wav: AudioStreamWAV, label: String, expect_loop: bool) -> void:
	check.call(wav != null, "%s stream is non-null" % label)
	if wav == null:
		return
	check.call(wav.format == AudioStreamWAV.FORMAT_16_BITS, "%s uses 16-bit PCM format" % label)
	check.call(wav.mix_rate == ProceduralSfxFactory.SAMPLE_RATE, "%s uses 22050Hz mix_rate" % label)
	check.call(not wav.stereo, "%s is mono" % label)
	check.call(wav.data.size() > 0 and wav.data.size() % 2 == 0, "%s has non-empty even PCM byte buffer (size=%d)" % [label, wav.data.size()])

	var peak := _measure_wav_peak(wav)
	check.call(peak > 0.02 and peak <= ProceduralSfxFactory.MAX_AMPLITUDE + 0.01, "%s peak amplitude is audible and <= 0.7 (peak=%.3f)" % [label, peak])

	if expect_loop:
		check.call(wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "%s uses LOOP_FORWARD" % label)
		check.call(wav.loop_begin == 0 and wav.loop_end == wav.data.size() / 2, "%s loop_begin/loop_end covers full sample buffer" % label)
	else:
		check.call(wav.loop_mode == AudioStreamWAV.LOOP_DISABLED, "%s uses LOOP_DISABLED" % label)


func test_procedural_factory_all_streams_valid(check: Callable) -> void:
	var heavy_mg := ProceduralSfxFactory.create_gunshot("heavy_mg")
	var auto_cannon := ProceduralSfxFactory.create_gunshot("auto_cannon")
	var smoothbore := ProceduralSfxFactory.create_gunshot("smoothbore_cannon")
	var smg := ProceduralSfxFactory.create_gunshot("smg")
	var shell_clink := ProceduralSfxFactory.create_shell_clink()
	var impact_dirt := ProceduralSfxFactory.create_impact(false)
	var impact_metal := ProceduralSfxFactory.create_impact(true)
	var roller_loop := ProceduralSfxFactory.create_roller_loop()
	var drift_loop := ProceduralSfxFactory.create_drift_screech_loop()
	var radio_chirp := ProceduralSfxFactory.create_radio_chirp()
	var alarm := ProceduralSfxFactory.create_alarm()
	var ambience := ProceduralSfxFactory.create_battlefield_ambience()

	_verify_wav_common(check, heavy_mg, "gunshot_heavy_mg", false)
	_verify_wav_common(check, auto_cannon, "gunshot_auto_cannon", false)
	_verify_wav_common(check, smoothbore, "gunshot_smoothbore_cannon", false)
	_verify_wav_common(check, smg, "gunshot_smg", false)
	_verify_wav_common(check, shell_clink, "shell_clink", false)
	_verify_wav_common(check, impact_dirt, "impact_dirt", false)
	_verify_wav_common(check, impact_metal, "impact_metal", false)
	_verify_wav_common(check, roller_loop, "roller_loop", true)
	_verify_wav_common(check, drift_loop, "drift_screech_loop", true)
	_verify_wav_common(check, radio_chirp, "radio_chirp", false)
	_verify_wav_common(check, alarm, "alarm", false)
	_verify_wav_common(check, ambience, "battlefield_ambience", true)

	check.call(smoothbore.data.size() > heavy_mg.data.size(), "smoothbore_cannon gunshot is longer than heavy_mg")
	check.call(heavy_mg.data.size() > smg.data.size(), "heavy_mg gunshot is longer than smg")
	check.call(impact_metal.data.size() != impact_dirt.data.size(), "metal impact differs from dirt impact")


func test_audio_manager_one_shots_counts_and_safe_levels(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var mgr := AudioManager.new()
	tree.root.add_child(mgr)
	await tree.process_frame

	check.call(mgr.get_cached_stream("gunshot_heavy_mg") != null, "AudioManager caches gunshot_heavy_mg on _ready")
	check.call(mgr.get_cached_stream("ambience") != null, "AudioManager caches ambience on _ready")

	mgr.play_gunshot("heavy_mg", Vector3(5.0, 1.0, -10.0))
	mgr.play_gunshot("smoothbore_cannon", Vector3(-12.0, 2.0, 8.0))
	mgr.play_gunshot("auto_cannon", Vector3(0.0, 0.0, 0.0))
	mgr.play_gunshot("smg", Vector3(2.0, 1.0, 2.0))
	mgr.play_gunshot("unknown_weapon_fallback", Vector3.ZERO)
	mgr.play_shell_clink(Vector3(1.0, 0.5, 1.0))
	mgr.play_impact(Vector3(10.0, 0.0, -5.0), false)
	mgr.play_impact(Vector3(12.0, 1.0, -5.0), true)
	mgr.play_radio_chirp()
	mgr.play_alarm("warning")
	mgr.play_alarm("part_broken")
	mgr.play_alarm("critical")

	var counts := mgr.get_play_counts()
	check.call(int(counts.get("gunshot", 0)) == 5, "gunshot play count is 5")
	check.call(int(counts.get("shell_clink", 0)) == 1, "shell_clink play count is 1")
	check.call(int(counts.get("impact", 0)) == 2, "impact play count is 2")
	check.call(int(counts.get("radio_chirp", 0)) == 1, "radio_chirp play count is 1")
	check.call(int(counts.get("alarm", 0)) == 3, "alarm play count is 3")

	# Verify safe dB range across all child audio players
	var all_safe_db := true
	for child in mgr.get_children():
		if child is AudioStreamPlayer:
			var p2d := child as AudioStreamPlayer
			if p2d.volume_db > AudioManager.MAX_SAFE_DB or p2d.volume_db < AudioManager.MIN_SAFE_DB:
				all_safe_db = false
		elif child is AudioStreamPlayer3D:
			var p3d := child as AudioStreamPlayer3D
			if p3d.volume_db > AudioManager.MAX_SAFE_DB or p3d.volume_db < AudioManager.MIN_SAFE_DB:
				all_safe_db = false
	check.call(all_safe_db, "All pooled AudioStreamPlayer/3D nodes stay within safe dB bounds")

	mgr.stop_all()
	var any_playing := false
	for child in mgr.get_children():
		if child is AudioStreamPlayer and (child as AudioStreamPlayer).playing:
			any_playing = true
		elif child is AudioStreamPlayer3D and (child as AudioStreamPlayer3D).playing:
			any_playing = true
	check.call(not any_playing, "stop_all stops every active audio player")

	mgr.queue_free()
	await tree.process_frame


func test_audio_manager_roller_drift_and_ambience_modulation(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var mgr := AudioManager.new()
	tree.root.add_child(mgr)
	await tree.process_frame

	# Stopped on ground -> no roller or drift audio
	mgr.update_roller_audio(0.0, false, true)
	check.call(not mgr.is_roller_playing(), "Roller loop is silent at speed 0")
	check.call(not mgr.is_drift_playing(), "Drift loop is silent at speed 0")

	# Moving grounded -> roller plays, drift silent
	mgr.update_roller_audio(0.4, false, true)
	check.call(mgr.is_roller_playing(), "Roller loop plays when grounded and moving")
	check.call(not mgr.is_drift_playing(), "Drift loop stays off when not drifting")

	var roller_node := mgr.get_node("RollerLoopPlayer") as AudioStreamPlayer
	var slow_pitch := roller_node.pitch_scale
	var slow_db := roller_node.volume_db

	# Faster + drifting -> pitch/volume increase and drift plays
	mgr.update_roller_audio(1.0, true, true)
	check.call(mgr.is_roller_playing(), "Roller loop stays active at high speed")
	check.call(mgr.is_drift_playing(), "Drift loop starts when drifting on ground")
	check.call(roller_node.pitch_scale > slow_pitch, "Roller pitch increases with speed_ratio")
	check.call(roller_node.volume_db > slow_db, "Roller volume increases with speed_ratio")

	# Airborne -> both stop cleanly
	mgr.update_roller_audio(0.9, true, false)
	check.call(not mgr.is_roller_playing(), "Roller loop stops cleanly when airborne")
	check.call(not mgr.is_drift_playing(), "Drift loop stops cleanly when airborne")

	# Ambience start / stop
	mgr.start_ambience()
	check.call(mgr.is_ambience_playing(), "start_ambience starts battlefield ambience loop")
	mgr.stop_ambience()
	check.call(not mgr.is_ambience_playing(), "stop_ambience stops battlefield ambience loop")

	# stop_all stops active loops
	mgr.start_ambience()
	mgr.update_roller_audio(0.8, true, true)
	mgr.stop_all()
	check.call(not mgr.is_ambience_playing(), "stop_all stops ambience")
	check.call(not mgr.is_roller_playing(), "stop_all stops roller loop")
	check.call(not mgr.is_drift_playing(), "stop_all stops drift loop")

	var counts := mgr.get_play_counts()
	check.call(int(counts.get("roller_start", 0)) >= 2, "roller_start tracked in play counts")
	check.call(int(counts.get("drift_start", 0)) >= 2, "drift_start tracked in play counts")
	check.call(int(counts.get("ambience_start", 0)) >= 2, "ambience_start tracked in play counts")

	mgr.queue_free()
	await tree.process_frame


func test_audio_manager_bus_routing_and_safe_fallback(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var settings_script := ResourceLoader.load("res://scripts/core/SettingsManager.gd") as GDScript
	check.call(settings_script != null, "SettingsManager.gd loads for audio bus routing check")
	if settings_script == null:
		return

	var sm: Node = settings_script.new()
	sm.set("config_path", "user://test_phase5_audio_settings_tmp.cfg")
	tree.root.add_child(sm)
	await tree.process_frame

	var mgr := AudioManager.new()
	tree.root.add_child(mgr)
	await tree.process_frame

	check.call(mgr._resolve_audio_bus(&"NonExistentBusForTest") == &"Master", "AudioManager safely falls back to Master for missing bus")

	var all_sfx_routed := true
	for child in mgr.get_children():
		if child.name == "BattlefieldAmbiencePlayer":
			check.call((child as AudioStreamPlayer).bus == &"Ambient", "BattlefieldAmbiencePlayer routes to Ambient bus")
		elif child is AudioStreamPlayer:
			if (child as AudioStreamPlayer).bus != &"SFX":
				all_sfx_routed = false
		elif child is AudioStreamPlayer3D:
			if (child as AudioStreamPlayer3D).bus != &"SFX":
				all_sfx_routed = false
	check.call(all_sfx_routed, "All 2D/3D SE pools and roller/drift/turnpick loops route to SFX bus")

	mgr.queue_free()
	sm.queue_free()
	await tree.process_frame
