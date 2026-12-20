class_name AeroAudio
extends Node
## Çok kanallı gerçek havacılık ses motoru (FlightGear GPLv2 örnekleri -> mono OGG Vorbis).
## - 4 motor profili: piston, turboprop, fighter_jet, airliner_jet
## - Ayrı kanallar: AB, rüzgar, buffet, iniş takımı, flap, stall ikaz, touchdown, click, chime
## - "Aircraft" ses veri yolu üzerinde LowPassFilter -> F1 kokpit içinde gerçekçi boğuk kabin akustiği!

const BUS_NAME := "Aircraft"

var _bus_idx := -1
var _lpf: AudioEffectLowPassFilter

var _streams := {}
var p_engine := AudioStreamPlayer.new()
var p_ab := AudioStreamPlayer.new()
var p_wind := AudioStreamPlayer.new()
var p_buffet := AudioStreamPlayer.new()
var p_gear := AudioStreamPlayer.new()
var p_flaps := AudioStreamPlayer.new()
var p_stall := AudioStreamPlayer.new()
var p_sfx := AudioStreamPlayer.new()
var p_ui := AudioStreamPlayer.new()

var profile := "piston"
var is_jet := false
var in_cockpit := false
var master_volume := 0.85
var rpm_norm := 0.5
var throttle := 0.0
var ias_kt := 0.0
var ab_level := 0.0
var buffet := 0.0
var gear_moving := false
var flaps_moving := false
var stall := false
var active := false

var _was_gear_moving := false
var _was_flaps_moving := false
var _ready_ok := false


func _ready() -> void:
	_setup_bus()
	_load_streams()
	for p in [p_engine, p_ab, p_wind, p_buffet, p_gear, p_flaps, p_stall, p_sfx]:
		p.bus = BUS_NAME
		p.volume_db = -60.0
		add_child(p)
	p_ui.bus = "Master"
	p_ui.volume_db = -8.0
	add_child(p_ui)

	p_ab.stream = _streams.get("afterburner")
	p_wind.stream = _streams.get("wind")
	p_buffet.stream = _streams.get("buffet")
	p_gear.stream = _streams.get("gear")
	p_flaps.stream = _streams.get("flaps")
	p_stall.stream = _streams.get("stall_horn")
	set_profile(profile)
	set_master_volume(master_volume)
	_ready_ok = true


func _setup_bus() -> void:
	_bus_idx = AudioServer.get_bus_index(BUS_NAME)
	if _bus_idx == -1:
		AudioServer.add_bus()
		_bus_idx = AudioServer.get_bus_count() - 1
		AudioServer.set_bus_name(_bus_idx, BUS_NAME)
		AudioServer.set_bus_send(_bus_idx, "Master")
	_lpf = null
	for i in AudioServer.get_bus_effect_count(_bus_idx):
		var fx := AudioServer.get_bus_effect(_bus_idx, i)
		if fx is AudioEffectLowPassFilter:
			_lpf = fx as AudioEffectLowPassFilter
			break
	if _lpf == null:
		_lpf = AudioEffectLowPassFilter.new()
		_lpf.cutoff_hz = 1650.0
		_lpf.resonance = 0.25
		AudioServer.add_bus_effect(_bus_idx, _lpf)
	AudioServer.set_bus_effect_enabled(_bus_idx, 0, false)


func _load_one(key: String, loop_on: bool) -> void:
	var path := "res://assets/audio/%s.ogg" % key
	if not ResourceLoader.exists(path) and not FileAccess.file_exists(path):
		return
	var st := load(path)
	if st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = loop_on
		_streams[key] = st
	elif st is AudioStream:
		_streams[key] = st


func _load_streams() -> void:
	for k in ["piston", "turboprop", "fighter_jet", "airliner_jet", "afterburner", "wind", "buffet", "gear", "flaps", "stall_horn"]:
		_load_one(k, true)
	for k in ["touchdown", "click", "chime"]:
		_load_one(k, false)


func loaded_count() -> int:
	return _streams.size()


func set_profile(new_profile: String) -> void:
	var p := new_profile
	if not _streams.has(p):
		p = "fighter_jet" if is_jet else "piston"
	profile = p
	is_jet = (p == "fighter_jet" or p == "airliner_jet")
	var st = _streams.get(p)
	if st != null and p_engine.stream != st:
		var was_playing := p_engine.playing
		p_engine.stream = st
		if was_playing and active:
			p_engine.play()


func set_master_volume(vol_01: float) -> void:
	master_volume = clampf(vol_01, 0.0, 1.0)
	var m_idx := AudioServer.get_bus_index("Master")
	if m_idx != -1:
		if master_volume <= 0.01:
			AudioServer.set_bus_mute(m_idx, true)
		else:
			AudioServer.set_bus_mute(m_idx, false)
			AudioServer.set_bus_volume_db(m_idx, linear_to_db(master_volume))


func trigger_touchdown(impact: float) -> void:
	var st = _streams.get("touchdown")
	if st == null or not active:
		return
	p_sfx.stream = st
	p_sfx.pitch_scale = clampf(0.92 + impact * 0.03, 0.85, 1.25)
	p_sfx.volume_db = clampf(-14.0 + impact * 2.2, -16.0, -2.0)
	p_sfx.play()


func play_click() -> void:
	var st = _streams.get("click")
	if st == null or master_volume <= 0.01:
		return
	p_ui.stream = st
	p_ui.pitch_scale = randf_range(0.96, 1.05)
	p_ui.volume_db = -10.0
	p_ui.play()


func play_chime() -> void:
	var st = _streams.get("chime")
	if st == null or master_volume <= 0.01:
		return
	p_ui.stream = st
	p_ui.pitch_scale = 1.0
	p_ui.volume_db = -6.0
	p_ui.play()


func _ensure_playing(p: AudioStreamPlayer, want: bool) -> void:
	if p.stream == null:
		return
	if want and not p.playing:
		p.play()
	elif not want and p.playing:
		p.stop()


func _process(dt: float) -> void:
	if not _ready_ok:
		return

	# Kokpit içi akustik alçak-geçiren filtre (F1'de dış sesleri gerçekçi boğuklaştırır!)
	if _bus_idx != -1 and _lpf != null:
		var want_lpf := in_cockpit and active
		AudioServer.set_bus_effect_enabled(_bus_idx, 0, want_lpf)
		if want_lpf:
			_lpf.cutoff_hz = lerpf(_lpf.cutoff_hz, 1650.0, clampf(dt * 8.0, 0.0, 1.0))

	if not active:
		for p in [p_engine, p_ab, p_wind, p_buffet, p_gear, p_flaps, p_stall]:
			_ensure_playing(p, false)
		_was_gear_moving = false
		_was_flaps_moving = false
		return

	var k := clampf(dt * 7.5, 0.0, 1.0)
	var eng_n := clampf(rpm_norm, 0.0, 1.25)
	var thr_n := clampf(throttle, 0.0, 1.0)

	# 1) Ana Motor
	_ensure_playing(p_engine, true)
	var eng_gain := clampf(0.16 + thr_n * 0.56 + eng_n * 0.28, 0.10, 1.0)
	if in_cockpit:
		eng_gain *= 0.82
	p_engine.volume_db = lerpf(p_engine.volume_db, linear_to_db(eng_gain) - 4.0, k)
	var pitch_target := (0.62 + eng_n * 0.78) if is_jet else (0.55 + eng_n * 0.92)
	p_engine.pitch_scale = lerpf(p_engine.pitch_scale, clampf(pitch_target, 0.45, 1.85), k)

	# 2) Afterburner
	var ab_on := ab_level > 0.04 and p_ab.stream != null
	_ensure_playing(p_ab, ab_on)
	if ab_on:
		var ab_g := clampf(ab_level * (0.65 if in_cockpit else 0.95), 0.05, 1.0)
		p_ab.volume_db = lerpf(p_ab.volume_db, linear_to_db(ab_g) - 2.0, k)
		p_ab.pitch_scale = lerpf(p_ab.pitch_scale, 0.88 + ab_level * 0.28, k)

	# 3) Hava hızı rüzgarı
	var wind_n := clampf(ias_kt / 380.0, 0.0, 1.0)
	_ensure_playing(p_wind, wind_n > 0.04)
	if wind_n > 0.04:
		var wg := wind_n * wind_n * (0.55 if in_cockpit else 0.72)
		p_wind.volume_db = lerpf(p_wind.volume_db, linear_to_db(maxf(wg, 0.005)) - 6.0, k)
		p_wind.pitch_scale = lerpf(p_wind.pitch_scale, 0.75 + wind_n * 0.55, k)

	# 4) Buffet / yüksek G / hız freni uğultusu
	var buf_on := buffet > 0.06
	_ensure_playing(p_buffet, buf_on)
	if buf_on:
		p_buffet.volume_db = lerpf(p_buffet.volume_db, linear_to_db(clampf(buffet * 0.85, 0.02, 1.0)) - 3.0, k)
		p_buffet.pitch_scale = 0.90 + buffet * 0.22

	# 5) İniş takımı hidroliği
	if gear_moving and not _was_gear_moving:
		p_gear.volume_db = -9.0
		_ensure_playing(p_gear, true)
	elif not gear_moving and _was_gear_moving:
		_ensure_playing(p_gear, false)
	_was_gear_moving = gear_moving

	# 6) Flap motoru
	if flaps_moving and not _was_flaps_moving:
		p_flaps.volume_db = -11.0
		_ensure_playing(p_flaps, true)
	elif not flaps_moving and _was_flaps_moving:
		_ensure_playing(p_flaps, false)
	_was_flaps_moving = flaps_moving

	# 7) Stall ikaz kornası
	_ensure_playing(p_stall, stall)
	if stall:
		p_stall.volume_db = -8.0
