class_name ProceduralSfxFactory
extends RefCounted

const SAMPLE_RATE := 22050
const MAX_AMPLITUDE := 0.7


static func create_gunshot(weapon_id: String = "heavy_mg") -> AudioStreamWAV:
	var id := weapon_id.to_lower()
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

	return _samples_to_wav(samples, target_peak, false)


static func create_shell_clink() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.45, false)


static func create_impact(is_metal: bool = false) -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.62 if is_metal else 0.58, false)


static func create_roller_loop() -> AudioStreamWAV:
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
	return _samples_to_wav(samples, 0.48, true)


static func create_drift_screech_loop() -> AudioStreamWAV:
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
	return _samples_to_wav(samples, 0.50, true)


static func create_radio_chirp() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.52, false)


static func create_alarm() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.55, false)


static func create_battlefield_ambience() -> AudioStreamWAV:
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
	return _samples_to_wav(samples, 0.38, true)


static func create_turnpick_plant() -> AudioStreamWAV:
	# Heavy metal pile-driver spike slamming into asphalt/bedrock ("ガツン！")
	var duration := 0.30
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 901
	var lp_low := 0.0
	var lp_mid := 0.0
	var thud_phase := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var progress := float(i) / float(max(count - 1, 1))
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.10 * (raw_noise - lp_low)
		lp_mid += 0.44 * (raw_noise - lp_mid)
		var crunch_band := lp_mid - lp_low

		var attack := clampf(t / 0.002, 0.0, 1.0)
		var thud_freq := lerpf(165.0, 42.0, pow(progress, 0.42))
		thud_phase += TAU * thud_freq / float(SAMPLE_RATE)
		var sub_thud := sin(thud_phase) * exp(-t * 14.5) * 0.92

		var steel_clang := (
			sin(TAU * 520.0 * t) * 0.44 +
			sin(TAU * 890.0 * t) * 0.34 +
			sin(TAU * 1370.0 * t) * 0.24 +
			sin(TAU * 2140.0 * t) * 0.16
		) * exp(-t * 16.5)

		var gravel_crunch := crunch_band * exp(-t * 24.0) * 0.85
		var bedrock_rumble := lp_low * exp(-t * 10.5) * 0.72
		var mixed := (sub_thud + steel_clang * 0.82 + gravel_crunch + bedrock_rumble) * attack
		samples[i] = tanh(mixed * 1.55)

	return _samples_to_wav(samples, 0.66, false)


static func create_turnpick_grind_loop() -> AudioStreamWAV:
	# Visceral metal-on-bedrock/asphalt torsion grind ("グギギギ！！！")
	# Duration 0.8s -> base frequency 1.25Hz; all harmonic/LFO frequencies are multiples of 1.25Hz.
	var duration := 0.8
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 902
	var lp_low := 0.0
	var lp_mid := 0.0
	var lp_high := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.07 * (raw_noise - lp_low)
		lp_mid += 0.28 * (raw_noise - lp_mid)
		lp_high += 0.62 * (raw_noise - lp_high)

		# Stick-slip rhythmic shudder ("グ・ギ・ギ・ギ！")
		var slip_lfo := 0.58 + 0.26 * sin(TAU * 15.0 * t) + 0.16 * sin(TAU * 22.5 * t + 0.9)
		var fm_wobble := 0.35 * sin(TAU * 15.0 * t) + 0.18 * sin(TAU * 35.0 * t)

		var groan := (
			sin(TAU * 105.0 * t + fm_wobble) * 0.42 +
			sin(TAU * 155.0 * t + fm_wobble * 1.3) * 0.36 +
			sin(TAU * 235.0 * t + fm_wobble * 1.7) * 0.28 +
			sin(TAU * 340.0 * t) * 0.22 +
			sin(TAU * 495.0 * t) * 0.18
		)
		var metallic_bite := (
			sin(TAU * 760.0 * t + fm_wobble * 2.0) * 0.16 +
			sin(TAU * 1140.0 * t) * 0.12 +
			sin(TAU * 1620.0 * t) * 0.08
		)
		var asphalt_scrape := (lp_mid - lp_low) * 0.95 + (lp_high - lp_mid) * 0.48
		var heavy_rumble := lp_low * 0.85

		var raw_mix := ((groan + metallic_bite) * 0.88 + asphalt_scrape * 0.72) * slip_lfo + heavy_rumble * 0.45
		samples[i] = tanh(raw_mix * 2.25)

	_apply_loop_crossfade(samples, 550)
	return _samples_to_wav(samples, 0.62, true)


static func create_turnpick_retract() -> AudioStreamWAV:
	# Hydraulic latch release & spike retraction clack ("ガシャッ！")
	var duration := 0.18
	var count := int(round(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 903
	var lp_low := 0.0
	var lp_high := 0.0
	var slide_phase := 0.0

	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var progress := float(i) / float(max(count - 1, 1))
		var raw_noise := rng.randf_range(-1.0, 1.0)
		lp_low += 0.14 * (raw_noise - lp_low)
		lp_high += 0.58 * (raw_noise - lp_high)

		var attack := clampf(t / 0.002, 0.0, 1.0)
		var latch := (
			sin(TAU * 980.0 * t) * 0.45 +
			sin(TAU * 1740.0 * t) * 0.30 +
			sin(TAU * 2820.0 * t) * 0.16
		) * exp(-t * 46.0)

		var slide_freq := lerpf(640.0, 1180.0, progress)
		slide_phase += TAU * slide_freq / float(SAMPLE_RATE)
		var slide_tone := sin(slide_phase) * exp(-t * 22.0) * 0.34

		var hiss_env := clampf((t - 0.012) / 0.015, 0.0, 1.0) * exp(-maxf(0.0, t - 0.012) * 18.0)
		var pneumatic_hiss := (lp_high - lp_low) * hiss_env * 0.68

		samples[i] = tanh((latch + slide_tone + pneumatic_hiss) * attack * 1.35)

	return _samples_to_wav(samples, 0.52, false)


static func create_javelin_lock() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.48, false)


static func create_javelin_launch() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.66, false)


static func create_missile_warning() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.56, false)


static func create_flare_launch() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.60, false)


static func create_core_alert() -> AudioStreamWAV:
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

	return _samples_to_wav(samples, 0.58, false)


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
