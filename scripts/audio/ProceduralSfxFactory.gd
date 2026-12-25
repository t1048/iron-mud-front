class_name ProceduralSfxFactory
extends RefCounted

const SAMPLE_RATE := 22050
const MAX_AMPLITUDE := 0.7

static var _wav_cache: Dictionary = {}


static func clear_cache() -> void:
	_wav_cache.clear()


static func create_gunshot(weapon_id: String = "heavy_mg") -> AudioStreamWAV:
	var id := weapon_id.to_lower()
	var cache_key: String = "gunshot:" + id
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 0.17
	var freq_start := 185.0
	var freq_end := 58.0
	var body_decay := 18.0
	var crack_decay := 42.0
	var rumble_decay := 14.0
	var lowpass_alpha := 0.34
	var target_peak := 0.62
	var seed_val := 101

	if id == "smoothbore_cannon":
		duration = 0.44
		freq_start = 120.0
		freq_end = 30.0
		body_decay = 7.2
		crack_decay = 24.0
		rumble_decay = 5.5
		lowpass_alpha = 0.18
		target_peak = 0.68
		seed_val = 102
	elif id == "auto_cannon":
		duration = 0.26
		freq_start = 155.0
		freq_end = 44.0
		body_decay = 11.5
		crack_decay = 30.0
		rumble_decay = 9.5
		lowpass_alpha = 0.26
		target_peak = 0.65
		seed_val = 103
	elif id == "smg":
		duration = 0.11
		freq_start = 245.0
		freq_end = 95.0
		body_decay = 28.0
		crack_decay = 62.0
		rumble_decay = 26.0
		lowpass_alpha = 0.48
		target_peak = 0.58
		seed_val = 104

	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var phase := 0.0
	var lp_state := 0.0
	var bp_state := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var progress := float(i) / float(max(count - 1, 1))
		var freq := lerpf(freq_start, freq_end, pow(progress, 0.45))
		phase += TAU * freq / float(SAMPLE_RATE)

		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_state += lowpass_alpha * (raw_noise - lp_state)
		bp_state += 0.55 * ((raw_noise - lp_state) - bp_state)

		var attack := clampf(t / 0.0025, 0.0, 1.0)
		var body := sin(phase) * exp(-t * body_decay) * 0.72
		var crack := bp_state * exp(-t * crack_decay) * 0.85
		var blast := lp_state * exp(-t * rumble_decay) * 0.90

		# Brief mechanical bolt clack near start
		var bolt := 0.0
		if t >= 0.012 and t <= 0.035:
			var bt := t - 0.012
			bolt = sin(TAU * 1450.0 * bt) * exp(-bt * 110.0) * 0.18

		var mixed := (body + crack + blast + bolt) * attack
		samples[i] = tanh(mixed * 1.45)

	var wav: AudioStreamWAV = _samples_to_wav(samples, target_peak, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_shell_clink() -> AudioStreamWAV:
	var cache_key: String = "shell_clink"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 0.16
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 202

	var bounces := [
		[0.0, 1.0],
		[0.048, 0.55],
		[0.092, 0.28],
	]
	var partials := [2940.0, 4180.0, 5620.0, 7120.0]

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var val := 0.0
		for b in bounces:
			var start_t: float = float(b[0])
			var gain: float = float(b[1])
			if t >= start_t:
				var dt := t - start_t
				var env := exp(-dt * 58.0) * clampf(dt / 0.001, 0.0, 1.0)
				var ring := 0.0
				for p_idx in range(partials.size()):
					var freq: float = float(partials[p_idx])
					ring += sin(TAU * freq * dt) * (1.0 / float(p_idx + 1))
				var ping_noise := rng.randf_range(-1.0, 1.0) * exp(-dt * 260.0) * 0.25
				val += (ring * 0.45 + ping_noise) * env * gain
		samples[i] = val

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.45, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_impact(is_metal: bool = false) -> AudioStreamWAV:
	var cache_key: String = "impact:metal" if is_metal else "impact:dirt"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 0.26 if is_metal else 0.20
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 304 if is_metal else 303
	var lp_state := 0.0
	var phase := 0.0
	var whine_phase := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var progress := float(i) / float(max(count - 1, 1))
		var raw_noise := rng.randf_range(-1.0, 1.0)
		var attack := clampf(t / 0.002, 0.0, 1.0)

		if is_metal:
			lp_state += 0.35 * (raw_noise - lp_state)
			var clang := (
				sin(TAU * 880.0 * t) * 0.40 +
				sin(TAU * 1425.0 * t) * 0.32 +
				sin(TAU * 2310.0 * t) * 0.22 +
				sin(TAU * 3490.0 * t) * 0.14
			) * exp(-t * 14.0)
			var whine_freq := lerpf(2550.0, 1280.0, progress)
			whine_phase += TAU * whine_freq / float(SAMPLE_RATE)
			var ricochet := sin(whine_phase) * exp(-t * 19.0) * 0.26
			var hit_crack := (raw_noise - lp_state) * exp(-t * 55.0) * 0.75
			samples[i] = tanh((clang + ricochet + hit_crack) * attack * 1.3)
		else:
			lp_state += 0.14 * (raw_noise - lp_state)
			var thud_freq := lerpf(115.0, 38.0, pow(progress, 0.5))
			phase += TAU * thud_freq / float(SAMPLE_RATE)
			var thud := sin(phase) * exp(-t * 16.0) * 0.80
			var dirt := lp_state * exp(-t * 12.0) * 0.85
			samples[i] = tanh((thud + dirt) * attack * 1.25)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.62 if is_metal else 0.58, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_roller_loop() -> AudioStreamWAV:
	var cache_key: String = "roller_loop"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 1.0
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 401
	var lp_rumble := 0.0
	var lp_grit := 0.0

	# Integer cycle counts over 1.0s guarantee seamless harmonic wrap
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_rumble += 0.06 * (raw_noise - lp_rumble)
		lp_grit += 0.22 * (raw_noise - lp_grit)

		var hum := (
			sin(TAU * 52.0 * t) * 0.36 +
			sin(TAU * 104.0 * t) * 0.24 +
			sin(TAU * 156.0 * t) * 0.14 +
			sin(TAU * 208.0 * t) * 0.08
		)
		var mod := 0.85 + 0.15 * sin(TAU * 6.0 * t)
		var grit := (lp_grit - lp_rumble) * 0.45 + lp_rumble * 0.95
		samples[i] = tanh((hum * mod * 0.62 + grit * 0.72) * 1.15)

	_apply_loop_crossfade(samples, 600)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.48, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_drift_screech_loop() -> AudioStreamWAV:
	var cache_key: String = "drift_screech_loop"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 0.8
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 501
	var lp_low := 0.0
	var lp_mid := 0.0

	# Frequencies chosen as integer multiples of 1.25Hz (1 / 0.8s) for seamless loop
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.09 * (raw_noise - lp_low)
		lp_mid += 0.42 * (raw_noise - lp_mid)
		var band_grit := lp_mid - lp_low

		var wobble := 0.78 + 0.22 * sin(TAU * 5.0 * t)
		var scrape := (
			sin(TAU * 425.0 * t) * 0.22 +
			sin(TAU * 685.0 * t) * 0.18 +
			sin(TAU * 1140.0 * t) * 0.15 +
			sin(TAU * 1890.0 * t) * 0.10
		) * wobble

		samples[i] = tanh((band_grit * 0.90 + scrape * 0.55) * 1.25)

	_apply_loop_crossfade(samples, 500)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.50, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_radio_chirp() -> AudioStreamWAV:
	var cache_key: String = "radio_chirp"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 0.14
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 601
	var lp_low := 0.0
	var lp_high := 0.0
	var phase := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.12 * (raw_noise - lp_low)
		lp_high += 0.55 * (raw_noise - lp_high)
		var static_band := lp_high - lp_low

		var env := clampf(t / 0.004, 0.0, 1.0) * clampf((duration - t) / 0.012, 0.0, 1.0)

		var tone := 0.0
		if t >= 0.018 and t <= 0.082:
			var tone_t := (t - 0.018) / 0.064
			var freq := 1360.0 if tone_t < 0.5 else 1120.0
			phase += TAU * freq / float(SAMPLE_RATE)
			tone = sin(phase) * 0.55

		samples[i] = tanh((static_band * 0.75 + tone) * env * 1.2)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.52, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_alarm() -> AudioStreamWAV:
	var cache_key: String = "alarm"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 0.32
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var pulse_env := 0.0
		if t >= 0.005 and t <= 0.125:
			var pt := t - 0.005
			pulse_env = clampf(pt / 0.005, 0.0, 1.0) * clampf((0.120 - pt) / 0.010, 0.0, 1.0)
		elif t >= 0.165 and t <= 0.295:
			var pt2 := t - 0.165
			pulse_env = clampf(pt2 / 0.005, 0.0, 1.0) * clampf((0.130 - pt2) / 0.012, 0.0, 1.0)

		var base_wave := (
			sin(TAU * 880.0 * t) * 0.65 +
			sin(TAU * 1320.0 * t) * 0.25 +
			sin(TAU * 2640.0 * t) * 0.10
		)
		samples[i] = tanh(base_wave * 1.35) * pulse_env

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.55, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_battlefield_ambience() -> AudioStreamWAV:
	var cache_key: String = "battlefield_ambience"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	var duration := 1.5
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 801
	var lp_sub := 0.0
	var lp_wind := 0.0

	# Integer multiples of 1 / 1.5s (= 2/3 Hz): 36Hz, 54Hz, 2Hz
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.025 * (raw_noise - lp_sub)
		lp_wind += 0.10 * (raw_noise - lp_wind)

		var wind_sway := 0.72 + 0.28 * sin(TAU * 2.0 * t)
		var wind := (lp_wind - lp_sub) * wind_sway * 0.85
		var distant_rumble := lp_sub * 1.35
		var low_drone := (sin(TAU * 36.0 * t) * 0.16 + sin(TAU * 54.0 * t) * 0.10)
		samples[i] = tanh((wind + distant_rumble + low_drone) * 1.1)

	_apply_loop_crossfade(samples, 900)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.38, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_turnpick_plant() -> AudioStreamWAV:
	var cache_key: String = "turnpick_plant"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Dry heavy steel spike slamming into asphalt/concrete ("ガツン！")
	# Built from broadband impact crunch + short damped inharmonic steel ring + ground thud.
	var duration := 0.28
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 901
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_low := 0.0
	var lp_mid := 0.0
	var lp_high := 0.0

	# Resonant bandpass state for dry forged-steel impact ring (2-pole SVF)
	var steel_f1 := 2.0 * sin(PI * 1180.0 / sr)
	var steel_f2 := 2.0 * sin(PI * 2340.0 / sr)
	var s1_low := 0.0
	var s1_band := 0.0
	var s2_low := 0.0
	var s2_band := 0.0

	for i in range(count):
		var t := float(i) / sr
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.045 * (raw_noise - lp_sub)
		lp_low += 0.14 * (raw_noise - lp_low)
		lp_mid += 0.45 * (raw_noise - lp_mid)
		lp_high += 0.78 * (raw_noise - lp_high)

		var attack := clampf(t / 0.0015, 0.0, 1.0)
		# Sharp initial hammer impulse exciting the steel spike resonance
		var exciter := raw_noise * exp(-t * 95.0)
		s1_low += steel_f1 * s1_band
		var s1_high := exciter - s1_low - 0.14 * s1_band
		s1_band += steel_f1 * s1_high

		s2_low += steel_f2 * s2_band
		var s2_high := exciter - s2_low - 0.18 * s2_band
		s2_band += steel_f2 * s2_high

		var steel_strike := (s1_band * 1.15 + s2_band * 0.85) * exp(-t * 18.0)

		# Dry concrete/asphalt cracking & gravel burst on entry
		var crack_burst := (lp_mid - lp_low) * exp(-t * 28.0) * 1.35 + (lp_high - lp_mid) * exp(-t * 48.0) * 0.95
		# Secondary micro-fractures of shattered pavement (10ms-60ms)
		var shard := 0.0
		if t > 0.008 and t < 0.085 and rng.randf() < 0.035:
			shard = rng.randf_range(-1.0, 1.0) * exp(-t * 24.0) * 0.75

		# Non-tonal heavy ground-borne thump
		var ground_thud := lp_sub * exp(-t * 12.0) * 2.2 + lp_low * exp(-t * 18.0) * 0.9

		var mixed := (steel_strike + crack_burst + shard + ground_thud) * attack
		samples[i] = tanh(mixed * 1.65)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.66, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_turnpick_grind_loop() -> AudioStreamWAV:
	var cache_key: String = "turnpick_grind_loop"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Heavy excavator claw / bulldozer blade gouging dry asphalt & concrete.
	# Purely physical noise + resonant metal scrape + irregular aggregate stone fractures.
	# Zero sine oscillators or periodic LFO wobble.
	var duration := 1.2
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 907
	var sr := float(SAMPLE_RATE)

	# Multi-band noise filters for asphalt drag, dry grit, and sub-ground rumble
	var lp_sub := 0.0
	var lp_low := 0.0
	var lp_mid := 0.0
	var lp_hi := 0.0

	# Irregular random-walk friction pressure (natural non-periodic catch & tear)
	var pressure := 0.75
	var pressure_target := 0.75
	var pressure_hold := 0

	# Irregular rock/asphalt fracture crackle envelope ("ガリッ・バキッ")
	var crack_env := 0.0
	var crack_decay := 0.985
	var crack_bright := 0.5
	var catch_env := 0.0

	# 4 damped inharmonic steel-blade resonance filters (SVF bandpass) driven by grit/cracks
	var f1 := 2.0 * sin(PI * 940.0 / sr)
	var f2 := 2.0 * sin(PI * 1610.0 / sr)
	var f3 := 2.0 * sin(PI * 2490.0 / sr)
	var f4 := 2.0 * sin(PI * 3680.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0
	var b3_l := 0.0
	var b3_b := 0.0
	var b4_l := 0.0
	var b4_b := 0.0

	for i in range(count):
		var raw := rng.randf_range(-1.0, 1.0)
		var raw2 := rng.randf_range(-1.0, 1.0)

		# Slowly varying non-periodic friction load
		pressure_hold -= 1
		if pressure_hold <= 0:
			pressure_hold = rng.randi_range(380, 1650)
			pressure_target = rng.randf_range(0.55, 1.15)
		pressure += 0.004 * (pressure_target - pressure)

		# Random stone/concrete fracture impulses (Poisson-like)
		if rng.randf() < 0.0048:
			crack_env = maxf(crack_env, rng.randf_range(0.45, 1.0))
			crack_decay = rng.randf_range(0.955, 0.988)
			crack_bright = rng.randf_range(0.25, 0.95)
		else:
			crack_env *= crack_decay

		# Occasional heavier snag / bite on pavement edge ("ガッ！")
		if rng.randf() < 0.00075:
			catch_env = rng.randf_range(0.65, 1.0)
		else:
			catch_env *= 0.9945

		# Filter broadband noise into physical ground-gouge bands
		lp_sub += 0.032 * (raw - lp_sub)
		lp_low += 0.12 * (raw - lp_low)
		lp_mid += 0.36 * (raw - lp_mid)
		lp_hi += 0.72 * (raw - lp_hi)

		var gravel_body := (lp_mid - lp_low) * (0.90 + 0.55 * pressure)
		var dry_rasp := (lp_hi - lp_mid) * (0.65 + 0.45 * pressure)
		var fine_spark_grit := (raw - lp_hi) * (0.28 + 0.35 * pressure)

		# Stone fracture pops & pavement crumbling
		var crack_sig := (
			raw2 * crack_bright * 0.65
			+ (lp_mid - lp_low) * (1.0 - crack_bright) * 1.15
		) * crack_env * 1.25

		# Exciter for steel spike/blade structural scrape resonance
		var metal_in := (dry_rasp * 0.65 + crack_sig * 0.90 + raw2 * catch_env * 0.85)

		b1_l += f1 * b1_b
		b1_b += f1 * (metal_in - b1_l - 0.16 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (metal_in - b2_l - 0.14 * b2_b)
		b3_l += f3 * b3_b
		b3_b += f3 * (metal_in - b3_l - 0.18 * b3_b)
		b4_l += f4 * b4_b
		b4_b += f4 * (metal_in - b4_l - 0.22 * b4_b)

		var steel_scrape := (
			b1_b * 0.58 +
			b2_b * 0.54 +
			b3_b * 0.44 +
			b4_b * 0.28
		)

		# Physical low-end ground vibration from gouging + snags (pure filtered noise)
		var earth_rumble := lp_sub * (1.55 + 1.25 * catch_env) + lp_low * (0.45 + 0.40 * catch_env)

		var mixed := (
			gravel_body * 0.95
			+ dry_rasp * 0.75
			+ fine_spark_grit * 0.40
			+ crack_sig * 0.85
			+ steel_scrape * 0.82
			+ earth_rumble * 0.78
		)
		samples[i] = tanh(mixed * 1.45)

	_apply_loop_crossfade(samples, 1100)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.64, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_turnpick_retract() -> AudioStreamWAV:
	var cache_key: String = "turnpick_retract"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Subtle dry mechanical metal click/clack when spike pulls free ("カチャッ")
	var duration := 0.16
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 903
	var sr := float(SAMPLE_RATE)
	var lp_low := 0.0
	var lp_mid := 0.0

	var f1 := 2.0 * sin(PI * 1420.0 / sr)
	var f2 := 2.0 * sin(PI * 2680.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0

	for i in range(count):
		var t := float(i) / sr
		var raw := rng.randf_range(-1.0, 1.0)
		lp_low += 0.12 * (raw - lp_low)
		lp_mid += 0.48 * (raw - lp_mid)

		# Subtle initial unseat grit + clean mechanical latch click at t = 0.045s
		var unseat := (lp_mid - lp_low) * exp(-t * 42.0) * 0.35
		var click_exc := 0.0
		if t >= 0.042:
			var ct := t - 0.042
			click_exc = raw * exp(-ct * 130.0) * 1.2

		b1_l += f1 * b1_b
		b1_b += f1 * (click_exc - b1_l - 0.16 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (click_exc - b2_l - 0.20 * b2_b)

		var latch_clack := (b1_b * 0.75 + b2_b * 0.55) + lp_low * (exp(-maxf(0.0, t - 0.042) * 55.0) if t >= 0.042 else 0.0) * 0.45
		samples[i] = tanh((unseat + latch_clack) * 1.35)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.42, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_javelin_lock() -> AudioStreamWAV:
	var cache_key: String = "javelin_lock"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Crisp military IR seeker lock-on tone (chirp-beep)
	var duration := 0.14
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var env := clampf(t / 0.004, 0.0, 1.0) * clampf((duration - t) / 0.015, 0.0, 1.0)
		var wave := (
			sin(TAU * 1320.0 * t) * 0.65 +
			sin(TAU * 2640.0 * t) * 0.25 +
			sin(TAU * 1980.0 * t) * 0.10
		)
		samples[i] = tanh(wave * 1.2) * env

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.48, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_javelin_launch() -> AudioStreamWAV:
	var cache_key: String = "javelin_launch"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Soft-launch tube pop + roaring rocket booster ignition whoosh
	var duration := 0.65
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 911
	var lp_low := 0.0
	var lp_mid := 0.0
	var pop_phase := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.10 * (raw_noise - lp_low)
		lp_mid += 0.42 * (raw_noise - lp_mid)

		# Initial eject charge pop (0.0 - 0.10s)
		var pop_freq := lerpf(190.0, 52.0, clampf(t / 0.09, 0.0, 1.0))
		pop_phase += TAU * pop_freq / float(SAMPLE_RATE)
		var pop := sin(pop_phase) * exp(-t * 22.0) * 0.85

		# Rocket motor ignition whoosh (ramps up around 0.05s)
		var rocket_env := clampf((t - 0.03) / 0.08, 0.0, 1.0) * exp(-maxf(0.0, t - 0.12) * 3.8)
		var roar := (lp_low * 1.15 + (lp_mid - lp_low) * 0.95) * rocket_env
		var hiss := (raw_noise - lp_mid) * rocket_env * 0.35

		samples[i] = tanh((pop + roar + hiss) * 1.45)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.66, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_missile_warning() -> AudioStreamWAV:
	var cache_key: String = "missile_warning"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Urgent rapid triple-beep cockpit RWR missile incoming warning
	var duration := 0.36
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var pulse := 0.0
		var freq := 1680.0
		for p_idx in range(3):
			var start_t := float(p_idx) * 0.115 + 0.005
			var end_t := start_t + 0.075
			if t >= start_t and t <= end_t:
				var dt := t - start_t
				pulse = clampf(dt / 0.004, 0.0, 1.0) * clampf((end_t - t) / 0.008, 0.0, 1.0)
				freq = 1680.0 if (p_idx % 2 == 0) else 2120.0
				break

		var tone := sin(TAU * freq * t) * 0.72 + sin(TAU * freq * 2.0 * t) * 0.22
		samples[i] = tanh(tone * 1.35) * pulse

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.56, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_flare_launch() -> AudioStreamWAV:
	var cache_key: String = "flare_launch"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Rapid pyrotechnic dispenser pops + sizzling magnesium flare hiss
	var duration := 0.42
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 913
	var lp_low := 0.0
	var lp_high := 0.0
	var pop_times := [0.0, 0.06, 0.12, 0.18]

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.14 * (raw_noise - lp_low)
		lp_high += 0.60 * (raw_noise - lp_high)

		var pops := 0.0
		for pt_val in pop_times:
			var pt: float = float(pt_val)
			if t >= pt:
				var dt := t - pt
				var p_env := exp(-dt * 42.0) * clampf(dt / 0.002, 0.0, 1.0)
				pops += (sin(TAU * 210.0 * dt) * 0.65 + lp_low * 0.9) * p_env

		var sizzle_env := clampf(t / 0.03, 0.0, 1.0) * exp(-t * 5.2)
		var sizzle := (raw_noise - lp_high) * sizzle_env * 0.85
		samples[i] = tanh((pops + sizzle) * 1.4)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.60, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_core_alert() -> AudioStreamWAV:
	var cache_key: String = "core_alert"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Deep industrial klaxon siren for base core under attack
	var duration := 0.72
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var phase := 0.0
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var half := fmod(t, 0.36) / 0.36
		var freq := lerpf(420.0, 740.0, half) if half < 0.55 else lerpf(740.0, 390.0, (half - 0.55) / 0.45)
		phase += TAU * freq / float(SAMPLE_RATE)
		var env := clampf(t / 0.015, 0.0, 1.0) * clampf((duration - t) / 0.03, 0.0, 1.0)
		var klaxon := (
			sin(phase) * 0.62 +
			sin(phase * 2.0) * 0.28 +
			sin(phase * 3.0) * 0.14
		)
		samples[i] = tanh(klaxon * 1.65) * env

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.58, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_pile_bunker_dash() -> AudioStreamWAV:
	var cache_key: String = "pile_bunker_dash"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Heavy hydraulic/roller surge whoosh
	var duration := 0.42
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 921
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_mid := 0.0
	var lp_hi := 0.0
	var motor_phase := 0.0
	var kick_phase := 0.0

	for i in range(count):
		var t := float(i) / sr
		var progress := float(i) / float(max(count - 1, 1))
		var raw := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.055 * (raw - lp_sub)
		lp_mid += lerpf(0.18, 0.48, progress) * (raw - lp_mid)
		lp_hi += 0.72 * (raw - lp_hi)

		# Initial hydraulic valve kick + sub thump
		var kick_freq := lerpf(135.0, 44.0, clampf(t / 0.14, 0.0, 1.0))
		kick_phase += TAU * kick_freq / sr
		var kick := sin(kick_phase) * exp(-t * 15.0) * 0.78

		# Rising roller/hydraulic turbine surge
		var motor_freq := lerpf(92.0, 235.0, pow(progress, 0.65))
		motor_phase += TAU * motor_freq / sr
		var motor := (sin(motor_phase) * 0.55 + sin(motor_phase * 2.0) * 0.25) * clampf(t / 0.03, 0.0, 1.0) * exp(-t * 4.2)

		# Pressurized air & roller rush whoosh
		var whoosh_env := clampf(t / 0.025, 0.0, 1.0) * exp(-maxf(0.0, t - 0.08) * 6.5)
		var whoosh := ((lp_mid - lp_sub) * 1.15 + (lp_hi - lp_mid) * 0.55 + lp_sub * 1.05) * whoosh_env

		samples[i] = tanh((kick + motor * 0.55 + whoosh) * 1.45)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.64, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_pile_bunker_grab() -> AudioStreamWAV:
	var cache_key: String = "pile_bunker_grab"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Heavy steel clamp/crunch lock
	var duration := 0.34
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 922
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_mid := 0.0
	var thud_phase := 0.0

	var f1 := 2.0 * sin(PI * 780.0 / sr)
	var f2 := 2.0 * sin(PI * 1520.0 / sr)
	var f3 := 2.0 * sin(PI * 2650.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0
	var b3_l := 0.0
	var b3_b := 0.0

	for i in range(count):
		var t := float(i) / sr
		var raw := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.06 * (raw - lp_sub)
		lp_mid += 0.38 * (raw - lp_mid)

		var attack := clampf(t / 0.002, 0.0, 1.0)
		var thud_freq := lerpf(125.0, 38.0, clampf(t / 0.12, 0.0, 1.0))
		thud_phase += TAU * thud_freq / sr
		var clamp_thud := sin(thud_phase) * exp(-t * 18.0) * 0.88 + lp_sub * exp(-t * 14.0) * 1.35

		# Primary jaw slam + secondary steel pin lock click at t = 0.075s
		var exciter := raw * exp(-t * 85.0) * 1.35
		if t >= 0.072:
			var lt := t - 0.072
			exciter += raw * exp(-lt * 120.0) * 1.15

		b1_l += f1 * b1_b
		b1_b += f1 * (exciter - b1_l - 0.15 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (exciter - b2_l - 0.16 * b2_b)
		b3_l += f3 * b3_b
		b3_b += f3 * (exciter - b3_l - 0.20 * b3_b)

		var steel_clamp := (b1_b * 1.05 + b2_b * 0.82 + b3_b * 0.55) * exp(-t * 11.0)
		var armor_crunch := (lp_mid - lp_sub) * exp(-t * 19.0) * 1.10

		samples[i] = tanh((clamp_thud + steel_clamp + armor_crunch) * attack * 1.55)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.66, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_pile_bunker_charge() -> AudioStreamWAV:
	var cache_key: String = "pile_bunker_charge"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Hydraulic whine + pressurized build-up + breech lock click
	var duration := 0.62
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 923
	var sr := float(SAMPLE_RATE)
	var lp_low := 0.0
	var lp_hi := 0.0
	var whine_phase := 0.0

	var f1 := 2.0 * sin(PI * 1340.0 / sr)
	var f2 := 2.0 * sin(PI * 2520.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0

	for i in range(count):
		var t := float(i) / sr
		var raw := rng.randf_range(-1.0, 1.0)
		lp_low += 0.10 * (raw - lp_low)
		lp_hi += 0.62 * (raw - lp_hi)

		# Hydraulic pump whine rising until breech lock (0.0s - 0.46s)
		var charge_prog := clampf(t / 0.46, 0.0, 1.0)
		var whine_freq := lerpf(240.0, 910.0, pow(charge_prog, 1.25))
		whine_phase += TAU * whine_freq / sr
		var whine_env := clampf(t / 0.035, 0.0, 1.0) * (1.0 if t < 0.46 else exp(-(t - 0.46) * 24.0))
		var whine := (
			sin(whine_phase) * 0.52 +
			sin(whine_phase * 2.0) * 0.24 +
			sin(whine_phase * 3.0) * 0.12
		) * whine_env * (0.45 + 0.55 * charge_prog)

		# Pressurized steam / hydraulic hiss ramping up
		var hiss := (raw - lp_hi) * whine_env * (0.20 + 0.45 * charge_prog)
		var pump_hum := lp_low * whine_env * 0.65

		# Heavy metallic breech lock click at t = 0.455s
		var click_exc := 0.0
		var lock_thump := 0.0
		if t >= 0.455:
			var ct := t - 0.455
			click_exc = raw * exp(-ct * 115.0) * 1.85
			lock_thump = sin(TAU * 165.0 * ct) * exp(-ct * 38.0) * 0.72

		b1_l += f1 * b1_b
		b1_b += f1 * (click_exc - b1_l - 0.14 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (click_exc - b2_l - 0.18 * b2_b)
		var breech_lock := b1_b * 1.15 + b2_b * 0.85 + lock_thump

		samples[i] = tanh((whine + hiss + pump_hum + breech_lock) * 1.4)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.60, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_pile_bunker_impact() -> AudioStreamWAV:
	var cache_key: String = "pile_bunker_impact"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Massive sub-bass metallic pile drive punch
	var duration := 0.58
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 924
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_mid := 0.0
	var sub_phase := 0.0

	var f1 := 2.0 * sin(PI * 620.0 / sr)
	var f2 := 2.0 * sin(PI * 1290.0 / sr)
	var f3 := 2.0 * sin(PI * 2180.0 / sr)
	var f4 := 2.0 * sin(PI * 3420.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0
	var b3_l := 0.0
	var b3_b := 0.0
	var b4_l := 0.0
	var b4_b := 0.0

	for i in range(count):
		var t := float(i) / sr
		var progress := float(i) / float(max(count - 1, 1))
		var raw := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.042 * (raw - lp_sub)
		lp_mid += 0.34 * (raw - lp_mid)

		var attack := clampf(t / 0.0015, 0.0, 1.0)
		# Massive sub-bass kinetic punch sweep
		var sub_freq := lerpf(145.0, 27.0, pow(progress, 0.38))
		sub_phase += TAU * sub_freq / sr
		var sub_punch := sin(sub_phase) * exp(-t * 6.5) * 1.25 + lp_sub * exp(-t * 7.5) * 1.85

		# Explosive propellant crack
		var crack := (raw - lp_mid) * exp(-t * 36.0) * 1.15
		# Armor tearing / penetration crunch
		var tear := (lp_mid - lp_sub) * exp(-t * 11.5) * 1.10

		# Forged steel spike ring excited by hammer impact
		var exc := raw * exp(-t * 70.0) * 1.65
		b1_l += f1 * b1_b
		b1_b += f1 * (exc - b1_l - 0.12 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (exc - b2_l - 0.14 * b2_b)
		b3_l += f3 * b3_b
		b3_b += f3 * (exc - b3_l - 0.16 * b3_b)
		b4_l += f4 * b4_b
		b4_b += f4 * (exc - b4_l - 0.20 * b4_b)

		var steel_ring := (b1_b * 1.10 + b2_b * 0.90 + b3_b * 0.65 + b4_b * 0.42) * exp(-t * 8.5)

		samples[i] = tanh((sub_punch + crack + tear + steel_ring) * attack * 1.75)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.70, false)
	_wav_cache[cache_key] = wav
	return wav


static func create_pile_bunker_shatter() -> AudioStreamWAV:
	var cache_key: String = "pile_bunker_shatter"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Layered big detonation + secondary cook-off + scattering metal debris
	var duration := 1.35
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 925
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_low := 0.0
	var lp_mid := 0.0
	var boom_phase := 0.0
	var boom2_phase := 0.0

	# Deterministic debris shard clang impact times & pitches
	var debris_hits := [
		[0.19, 1180.0, 0.70],
		[0.29, 1740.0, 0.58],
		[0.41, 940.0, 0.64],
		[0.54, 2260.0, 0.48],
		[0.68, 1380.0, 0.45],
		[0.83, 1920.0, 0.36],
		[1.01, 1120.0, 0.30],
		[1.16, 2480.0, 0.22],
	]

	for i in range(count):
		var t := float(i) / sr
		var progress := float(i) / float(max(count - 1, 1))
		var raw := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.032 * (raw - lp_sub)
		lp_low += 0.12 * (raw - lp_low)
		lp_mid += 0.42 * (raw - lp_mid)

		var attack := clampf(t / 0.003, 0.0, 1.0)

		# Primary massive detonation boom
		var boom_freq := lerpf(98.0, 22.0, pow(progress, 0.42))
		boom_phase += TAU * boom_freq / sr
		var primary_boom := (
			sin(boom_phase) * exp(-t * 3.4) * 1.10 +
			lp_sub * exp(-t * 2.8) * 2.15 +
			lp_low * exp(-t * 4.2) * 1.35 +
			(lp_mid - lp_low) * exp(-t * 8.0) * 1.15
		)

		# Secondary internal ammo/reactor blast around t = 0.14s
		var secondary := 0.0
		if t >= 0.14:
			var st := t - 0.14
			var b2_freq := lerpf(112.0, 28.0, clampf(st / 0.45, 0.0, 1.0))
			boom2_phase += TAU * b2_freq / sr
			var s_att := clampf(st / 0.004, 0.0, 1.0)
			secondary = (
				sin(boom2_phase) * exp(-st * 4.8) * 0.72 +
				lp_low * exp(-st * 5.2) * 0.95 +
				(raw - lp_mid) * exp(-st * 18.0) * 0.55
			) * s_att

		# Scattering metal armor debris clatter/pings
		var debris := 0.0
		for hit in debris_hits:
			var ht: float = float(hit[0])
			if t >= ht and t <= ht + 0.16:
				var dt := t - ht
				var freq: float = float(hit[1])
				var gain: float = float(hit[2])
				var env := exp(-dt * 34.0) * clampf(dt / 0.0015, 0.0, 1.0)
				var clang := (
					sin(TAU * freq * dt) * 0.52 +
					sin(TAU * freq * 1.63 * dt) * 0.30 +
					sin(TAU * freq * 2.41 * dt) * 0.18 +
					raw * exp(-dt * 120.0) * 0.40
				)
				debris += clang * env * gain

		# Crackling shrapnel/fire tail
		var shrapnel := (raw - lp_mid) * exp(-t * 4.5) * 0.32

		samples[i] = tanh((primary_boom + secondary + debris + shrapnel) * attack * 1.55)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.70, false)
	_wav_cache[cache_key] = wav
	return wav


static func _apply_loop_crossfade(samples: PackedFloat32Array, fade_len: int) -> void:
	var n := samples.size()
	var span := mini(fade_len, n / 4)
	if span <= 1:
		return
	for i in range(span):
		var alpha := float(i) / float(span)
		var tail_idx := n - span + i
		var blended := lerpf(samples[tail_idx], samples[i], alpha)
		samples[i] = blended
		samples[tail_idx] = lerpf(samples[tail_idx], blended, alpha)


static func _samples_to_wav(samples: PackedFloat32Array, target_peak: float = 0.65, loop_forward: bool = false) -> AudioStreamWAV:
	var count := samples.size()
	var clamped_peak := clampf(target_peak, 0.05, MAX_AMPLITUDE)

	# Apply tiny fade-out on one-shots to guarantee zero-click tail
	if not loop_forward and count > 64:
		var fade_samples := mini(64, count / 8)
		for i in range(fade_samples):
			var idx := count - fade_samples + i
			var factor := 1.0 - (float(i) / float(fade_samples))
			samples[idx] = samples[idx] * factor

	var max_abs := 0.0
	for i in range(count):
		var a := absf(samples[i])
		if a > max_abs:
			max_abs = a

	var scale := 1.0
	if max_abs > 0.0001:
		scale = clamped_peak / max_abs

	var pcm := PackedByteArray()
	pcm.resize(count * 2)
	for i in range(count):
		var s := clampf(samples[i] * scale, -MAX_AMPLITUDE, MAX_AMPLITUDE)
		var int_sample := int(round(s * 32767.0))
		pcm.encode_s16(i * 2, clampi(int_sample, -32768, 32767))

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = pcm
	if loop_forward:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = count
	else:
		wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
		wav.loop_begin = 0
		wav.loop_end = 0
	return wav


static func create_hangar_ambient() -> AudioStreamWAV:
	var cache_key: String = "hangar_ambient"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Seamless loopable low-frequency hangar ventilation & distant machinery hum
	var duration := 2.0
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 941
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_duct := 0.0
	var lp_air := 0.0

	# Integer multiples of 0.5 Hz (1 / 2.0s) guarantee seamless harmonic wrap
	for i in range(count):
		var t := float(i) / sr
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.018 * (raw_noise - lp_sub)
		lp_duct += 0.075 * (raw_noise - lp_duct)
		lp_air += 0.22 * (raw_noise - lp_air)

		var breath := 0.86 + 0.14 * sin(TAU * 0.5 * t)
		var fan_mod := 0.90 + 0.10 * sin(TAU * 1.5 * t)

		var transformer_hum := (
			sin(TAU * 48.0 * t) * 0.22 +
			sin(TAU * 96.0 * t) * 0.11 +
			sin(TAU * 144.0 * t) * 0.04
		) * breath
		var duct_rumble := lp_sub * 1.45 + (lp_duct - lp_sub) * 0.85 * fan_mod
		var soft_air := (lp_air - lp_duct) * 0.26 * breath

		samples[i] = tanh((transformer_hum + duct_rumble + soft_air) * 0.95)

	_apply_loop_crossfade(samples, 1400)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.30, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_welding_arc() -> AudioStreamWAV:
	var cache_key: String = "welding_arc"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Loopable electric arc welding crackle, molten sizzle, and AC transformer buzz
	var duration := 1.2
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 947
	var sr := float(SAMPLE_RATE)
	var lp_low := 0.0
	var lp_mid := 0.0
	var lp_hi := 0.0

	var crackle_env := 0.0
	var crackle_decay := 0.95
	var arc_stability := 0.8
	var arc_target := 0.8
	var arc_hold := 0

	# Integer multiples of 1 / 1.2s (= 5/6 Hz): 60Hz, 120Hz, 180Hz, 240Hz wrap seamlessly
	for i in range(count):
		var t := float(i) / sr
		var raw := rng.randf_range(-1.0, 1.0)
		var raw2 := rng.randf_range(-1.0, 1.0)

		arc_hold -= 1
		if arc_hold <= 0:
			arc_hold = rng.randi_range(90, 460)
			arc_target = rng.randf_range(0.45, 1.15)
		arc_stability += 0.025 * (arc_target - arc_stability)

		if rng.randf() < 0.014:
			crackle_env = maxf(crackle_env, rng.randf_range(0.55, 1.0))
			crackle_decay = rng.randf_range(0.915, 0.972)
		else:
			crackle_env *= crackle_decay

		lp_low += 0.08 * (raw - lp_low)
		lp_mid += 0.34 * (raw - lp_mid)
		lp_hi += 0.76 * (raw - lp_hi)

		var buzz := (
			sin(TAU * 60.0 * t) * 0.24 +
			sin(TAU * 120.0 * t) * 0.36 +
			sin(TAU * 180.0 * t) * 0.16 +
			sin(TAU * 240.0 * t) * 0.12
		) * arc_stability
		var sizzle := ((lp_hi - lp_mid) * 0.85 + (raw - lp_hi) * 0.95) * (0.55 + 0.55 * arc_stability)
		var crackle := (raw2 * 0.85 + (lp_mid - lp_low) * 0.45) * crackle_env * 1.45

		samples[i] = tanh((buzz * 0.62 + sizzle * 0.78 + crackle * 0.92) * 1.35)

	_apply_loop_crossfade(samples, 900)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.52, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_mech_loader_loop() -> AudioStreamWAV:
	var cache_key: String = "mech_loader_loop"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# Loopable heavy ammo conveyor drive, intermittent 6-chamber drum ratchet, and pneumatic hiss
	var duration := 1.2
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 953
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_mid := 0.0
	var lp_hi := 0.0

	# 2-pole SVF bandpass resonators for metallic drum ratchet clacks
	var f1 := 2.0 * sin(PI * 1080.0 / sr)
	var f2 := 2.0 * sin(PI * 2140.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0

	# Integer multiples of 1 / 1.2s (= 5/6 Hz): 60Hz, 120Hz, 180Hz, 2.5Hz wrap seamlessly
	for i in range(count):
		var t := float(i) / sr
		var raw := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.055 * (raw - lp_sub)
		lp_mid += 0.30 * (raw - lp_mid)
		lp_hi += 0.72 * (raw - lp_hi)

		# Conveyor electric drive & gear train rumble
		var belt_mod := 0.84 + 0.16 * sin(TAU * 2.5 * t)
		var motor := (
			sin(TAU * 60.0 * t) * 0.28 +
			sin(TAU * 120.0 * t) * 0.22 +
			sin(TAU * 180.0 * t) * 0.12
		) * belt_mod
		var chain_grit := ((lp_mid - lp_sub) * 0.65 + lp_sub * 0.90) * belt_mod

		# Ratchet click impulses every 0.30s (4 steps per 1.2s loop)
		var step_t := fmod(t, 0.30)
		var ratchet_exc := 0.0
		var ratchet_thud := 0.0
		if step_t < 0.045:
			ratchet_exc = raw * exp(-step_t * 95.0) * 1.65
			ratchet_thud = sin(TAU * 135.0 * step_t) * exp(-step_t * 36.0) * 0.55
		elif step_t >= 0.095 and step_t < 0.135:
			var lock_t := step_t - 0.095
			ratchet_exc = raw * exp(-lock_t * 125.0) * 1.25

		b1_l += f1 * b1_b
		b1_b += f1 * (ratchet_exc - b1_l - 0.16 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (ratchet_exc - b2_l - 0.20 * b2_b)
		var ratchet := b1_b * 0.95 + b2_b * 0.65 + ratchet_thud

		# Pneumatic feeder air purge puff every 0.60s (2 puffs per 1.2s loop)
		var puff_t := fmod(t + 0.15, 0.60)
		var puff_env := 0.0
		if puff_t < 0.18:
			puff_env = clampf(puff_t / 0.015, 0.0, 1.0) * exp(-puff_t * 16.0)
		var air_puff := ((raw - lp_hi) * 0.75 + (lp_hi - lp_mid) * 0.55) * puff_env * 0.85

		samples[i] = tanh((motor * 0.52 + chain_grit * 0.58 + ratchet * 0.85 + air_puff) * 1.30)

	_apply_loop_crossfade(samples, 900)
	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.50, true)
	_wav_cache[cache_key] = wav
	return wav


static func create_hydraulic_clamp() -> AudioStreamWAV:
	var cache_key: String = "hydraulic_clamp"
	if _wav_cache.has(cache_key):
		return _wav_cache[cache_key] as AudioStreamWAV
	# One-shot heavy hydraulic clamp slide, steel jaw lock impact, and pressurized air bleed
	var duration := 0.42
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 959
	var sr := float(SAMPLE_RATE)
	var lp_sub := 0.0
	var lp_mid := 0.0
	var lp_hi := 0.0
	var hyd_phase := 0.0
	var thud_phase := 0.0

	var f1 := 2.0 * sin(PI * 860.0 / sr)
	var f2 := 2.0 * sin(PI * 1640.0 / sr)
	var f3 := 2.0 * sin(PI * 2720.0 / sr)
	var b1_l := 0.0
	var b1_b := 0.0
	var b2_l := 0.0
	var b2_b := 0.0
	var b3_l := 0.0
	var b3_b := 0.0

	for i in range(count):
		var t := float(i) / sr
		var raw := rng.randf_range(-1.0, 1.0)
		lp_sub += 0.055 * (raw - lp_sub)
		lp_mid += 0.36 * (raw - lp_mid)
		lp_hi += 0.74 * (raw - lp_hi)

		# Initial hydraulic cylinder actuation whine (0.0s - 0.11s)
		var hyd_prog := clampf(t / 0.11, 0.0, 1.0)
		var hyd_freq := lerpf(195.0, 96.0, hyd_prog)
		hyd_phase += TAU * hyd_freq / sr
		var hyd_env := clampf(t / 0.008, 0.0, 1.0) * (1.0 if t < 0.095 else exp(-(t - 0.095) * 30.0))
		var hyd_slide := (sin(hyd_phase) * 0.48 + sin(hyd_phase * 2.0) * 0.22 + lp_mid * 0.45) * hyd_env

		# Heavy steel clamp jaws slamming shut at t = 0.085s
		var clamp_exc := 0.0
		var clamp_thud := 0.0
		if t >= 0.085:
			var ct := t - 0.085
			clamp_exc = raw * exp(-ct * 88.0) * 1.75
			if ct >= 0.032:
				var pin_t := ct - 0.032
				clamp_exc += raw * exp(-pin_t * 140.0) * 1.10
			var thud_freq := lerpf(118.0, 40.0, clampf(ct / 0.10, 0.0, 1.0))
			thud_phase += TAU * thud_freq / sr
			clamp_thud = (sin(thud_phase) * 0.92 + lp_sub * 1.35) * exp(-ct * 17.0)

		b1_l += f1 * b1_b
		b1_b += f1 * (clamp_exc - b1_l - 0.15 * b1_b)
		b2_l += f2 * b2_b
		b2_b += f2 * (clamp_exc - b2_l - 0.17 * b2_b)
		b3_l += f3 * b3_b
		b3_b += f3 * (clamp_exc - b3_l - 0.21 * b3_b)
		var steel_lock := b1_b * 1.05 + b2_b * 0.80 + b3_b * 0.52

		# High-pressure pneumatic exhaust bleed (0.14s - 0.42s)
		var exhaust := 0.0
		if t >= 0.14:
			var et := t - 0.14
			var ex_env := clampf(et / 0.018, 0.0, 1.0) * exp(-et * 10.5)
			exhaust = ((raw - lp_hi) * 0.95 + (lp_hi - lp_mid) * 0.65) * ex_env * 0.82

		var mixed := hyd_slide * 0.72 + clamp_thud + steel_lock + exhaust
		samples[i] = tanh(mixed * 1.48)

	var wav: AudioStreamWAV = _samples_to_wav(samples, 0.58, false)
	_wav_cache[cache_key] = wav
	return wav
