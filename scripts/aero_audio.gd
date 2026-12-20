class_name AeroAudio
extends Node
## Prosedürel PFM ses motoru (0 KB): RPM pervane/Merlin homurtusu, jet spool + AB,
## buffet rumble, iniş takımı motor sesi, tekerlek dokunuş cırtı ve rüzgar.

var player := AudioStreamPlayer.new()
var gen := AudioStreamGenerator.new()
var pb: AudioStreamGeneratorPlayback

var rpm_norm := 0.5
var throttle := 0.0
var ias_kt := 0.0
var is_jet := false
var ab_level := 0.0
var buffet := 0.0
var gear_moving := false
var stall := false
var active := false

var _ph := 0.0
var _ph2 := 0.0
var _lp := 0.0
var _lp2 := 0.0
var _beep_t := 0.0
var _chirp_t := 0.0
const RATE := 22050.0


func _ready() -> void:
	gen.mix_rate = RATE
	gen.buffer_length = 0.12
	player.stream = gen
	player.volume_db = -8.0
	add_child(player)
	player.play()
	pb = player.get_stream_playback()


func trigger_touchdown(impact: float) -> void:
	_chirp_t = clampf(0.10 + impact * 0.04, 0.08, 0.32)


func _process(dt: float) -> void:
	if pb == null:
		return
	var n := pb.get_frames_available()
	if not active:
		for i in n:
			pb.push_frame(Vector2.ZERO)
		return
	_beep_t += dt
	_chirp_t = maxf(_chirp_t - dt, 0.0)
	var prop_hz := 28.0 + rpm_norm * 92.0
	var jet_hz := 175.0 + rpm_norm * 290.0 + ab_level * 65.0
	for i in n:
		var nz := randf() * 2.0 - 1.0
		_lp += (nz - _lp) * 0.10
		_lp2 += (nz - _lp2) * 0.022
		var s := 0.0
		if is_jet:
			_ph += jet_hz / RATE
			if _ph >= 1.0:
				_ph -= 1.0
			var whine := (sin(_ph * TAU) * 0.07 + sin(_ph * TAU * 2.0) * 0.03) * (0.25 + rpm_norm * 0.75)
			var roar := _lp2 * (0.10 + throttle * 0.30 + ab_level * 0.28)
			s = whine + roar
		else:
			_ph += prop_hz / RATE
			if _ph >= 1.0:
				_ph -= 1.0
			_ph2 += (prop_hz * 0.5) / RATE
			if _ph2 >= 1.0:
				_ph2 -= 1.0
			var buzz := sin(_ph * TAU) * 0.10 + sin(_ph * TAU * 2.0) * 0.04 + sin(_ph2 * TAU) * 0.09
			s = buzz * (0.22 + throttle * 0.55 + rpm_norm * 0.25) + _lp2 * 0.08
		# Hava hızı rüzgarı (IAS'e bağlı)
		s += _lp * clampf(ias_kt / 380.0, 0.0, 0.36)
		# Stall / high-G / Mach buffet uğultusu
		if buffet > 0.05:
			s += _lp2 * buffet * 0.45
		# İniş takımı hidrolik vızıltısı
		if gear_moving:
			s += sin(float(i) * 0.045) * 0.05
		# Tekerlek dokunuş cırtı
		if _chirp_t > 0.0:
			s += _lp * sin(float(i) * 0.32) * 0.24
		# Stall uyarı bipi
		if stall and fmod(_beep_t, 0.26) < 0.11:
			s += sin(float(i) * 0.27) * 0.13
		s = clampf(s, -0.88, 0.88)
		pb.push_frame(Vector2(s, s))
