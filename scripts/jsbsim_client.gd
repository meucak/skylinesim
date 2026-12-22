class_name JSBSimClient
extends Node
## Godot <-> C++ JSBSim 1.3.3 UDP lockstep istemcisi (~0.28 ms/adım).
## Masaüstünde fdm/jsbsim_bridge.py sürecini başlatır; Android / mobil veya Python venv
## bulunmayan ortamlarda dahili 240 Hz saf GDScript 13-elemanlı PFM (AeroModel) motoruna
## şeffaf ve kayıpsız geçiş yapar.

enum Mode { SIM, ASSIST }

const HOST := "127.0.0.1"
const SIM_DT := 1.0 / 120.0
const BASE_PORT := 45151

var _port := BASE_PORT

var spec: Dictionary = AircraftData.FLEET[1]
var mode := Mode.SIM
var terrain_height := Callable()
var backend_name := "JSBSIM"
var use_native_pfm := false

# --- Durum ---
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var basis := Basis.IDENTITY
var w_body := Vector3.ZERO
var cg_to_wheel_m := 1.0

# --- Pilot Girdileri ---
var throttle := 0.0
var prop_lever := 1.0
var gear_cmd := true
var gear_pos := 1.0
var gear_jammed := false
var flap_idx := 0
var flaps_deg := 0.0
var airbrake := false
var parking_brake := false
var boost := false
var wind := Vector3.ZERO
var crashed := false
var crash_reason := ""
var g_damage_enabled := true
var g_blackout_enabled := true
var infinite_fuel := false

var trim_elev := 0.0
var trim_ail := 0.0
var trim_rud := 0.0

var in_pitch := 0.0      # + burun yukarı (stick back)
var in_roll := 0.0       # + sağa yatış
var in_yaw := 0.0        # + sağ rudder
var brake_l := 0.0
var brake_r := 0.0

# --- Türetilmiş Çıktılar ---
var out_speed := 0.0
var out_tas_kt := 0.0
var out_ias_kt := 0.0
var out_mach := 0.0
var out_g := 1.0
var out_g_peak := 1.0
var out_gloc := 0.0
var out_buffet := 0.0
var out_aoa_deg := 0.0
var out_beta_deg := 0.0
var out_stall := false
var out_stall_asym := 0.0
var out_on_ground := false
var out_tw_locked := true
var out_agl := 0.0
var out_thrust := 0.0
var out_mp_inhg := 0.0
var out_rpm := 0.0
var out_rpm_norm := 0.5
var out_temp_c := 72.0
var out_ab_level := 0.0
var out_fuel_pct := 1.0
var out_impact := 0.0
var out_gear_speed_warn := false
var out_flap_speed_warn := false
var out_ail_l_rad := 0.0
var out_ail_r_rad := 0.0
var out_elev_rad := 0.0
var out_rud_rad := 0.0
var out_sb_pos := 0.0
var speedbrake := false
var rad_open := 0.5

var _udp := PacketPeerUDP.new()
var _bridge_pid := -1
var _started := false
var _flight_use_pfm := false
var _loaded := false
var _prev_on_ground := false
var _prev_vy := 0.0
var _overstress_t := 0.0
var _aero: AeroModel


func _ready() -> void:
	ensure_started()


func _enable_native_pfm() -> bool:
	if _aero == null:
		_aero = AeroModel.new()
	use_native_pfm = true
	backend_name = "PFM 240Hz"
	_started = true
	_aero.terrain_height = terrain_height
	return true


func _find_jsbsim_paths() -> Dictionary:
	var roots: Array[String] = [ProjectSettings.globalize_path("res://")]
	var exe_dir := OS.get_executable_path().get_base_dir()
	if exe_dir != "" and not roots.has(exe_dir):
		roots.append(exe_dir)
		roots.append(exe_dir.get_base_dir())
		roots.append(exe_dir.get_base_dir().get_base_dir())
	for r in roots:
		var py := r.path_join(".venv/bin/python")
		var br := r.path_join("fdm/jsbsim_bridge.py")
		if FileAccess.file_exists(py) and FileAccess.file_exists(br):
			return {"py": py, "bridge": br}
	return {}


func _pick_free_port() -> int:
	var probe := PacketPeerUDP.new()
	if probe.bind(0, HOST) == OK:
		var p := probe.get_local_port()
		probe.close()
		if p > 1024:
			return p
	return BASE_PORT + (OS.get_process_id() % 9000)


func ensure_started() -> bool:
	if _started:
		return true
	# Mobil (Android / iOS) ortamlarda doğrudan saf GDScript 240 Hz PFM kullan.
	if OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile"):
		return _enable_native_pfm()
	var paths := _find_jsbsim_paths()
	if paths.is_empty():
		return _enable_native_pfm()
	var py_bin: String = paths["py"]
	var bridge_script: String = paths["bridge"]
	_port = _pick_free_port()

	_bridge_pid = OS.create_process(py_bin, [
		bridge_script,
		"--port", str(_port),
		"--parent-pid", str(OS.get_process_id()),
	], false)
	if _bridge_pid <= 0:
		return _enable_native_pfm()

	var err := _udp.connect_to_host(HOST, _port)
	if err != OK:
		return _enable_native_pfm()

	# PING/PONG el sıkışma (maks ~3.5 sn)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3500:
		_udp.put_packet("PING".to_utf8_buffer())
		OS.delay_msec(40)
		if _udp.get_available_packet_count() > 0:
			var pkt := _udp.get_packet()
			if pkt.get_string_from_utf8() == "PONG":
				_started = true
				use_native_pfm = false
				backend_name = "JSBSIM"
				return true
	push_warning("JSBSim bridge yanıt vermedi — dahili PFM 240Hz kullanılıyor.")
	return _enable_native_pfm()


func _exit_tree() -> void:
	if _started and not use_native_pfm:
		_udp.put_packet("QUIT".to_utf8_buffer())
	_started = false
	_udp.close()
	if _bridge_pid > 0:
		OS.delay_msec(60)
		if OS.is_process_running(_bridge_pid):
			OS.kill(_bridge_pid)
		_bridge_pid = -1


func configure(s: Dictionary) -> void:
	spec = s
	if _aero != null:
		_aero.configure(s)


func _sync_from_aero() -> void:
	pos = _aero.pos
	vel = _aero.vel
	basis = _aero.basis
	w_body = _aero.w_body
	cg_to_wheel_m = 0.0
	gear_pos = _aero.gear_pos
	gear_jammed = _aero.gear_jammed
	flaps_deg = _aero.flaps_deg
	crashed = _aero.crashed
	crash_reason = _aero.crash_reason
	out_speed = _aero.out_speed
	out_tas_kt = _aero.out_tas_kt
	out_ias_kt = _aero.out_ias_kt
	out_mach = _aero.out_mach
	out_g = _aero.out_g
	out_g_peak = _aero.out_g_peak
	out_gloc = _aero.out_gloc
	out_buffet = _aero.out_buffet
	out_aoa_deg = _aero.out_aoa_deg
	out_beta_deg = _aero.out_beta_deg
	out_stall = _aero.out_stall
	out_stall_asym = _aero.out_stall_asym
	out_on_ground = _aero.out_on_ground
	out_tw_locked = _aero.out_tw_locked
	out_agl = _aero.out_agl
	out_thrust = _aero.out_thrust
	out_mp_inhg = _aero.out_mp_inhg
	out_rpm = _aero.out_rpm
	out_rpm_norm = _aero.out_rpm_norm
	out_temp_c = _aero.out_temp_c
	out_ab_level = _aero.out_ab_level
	out_fuel_pct = _aero.out_fuel_pct
	out_impact = _aero.out_impact
	out_gear_speed_warn = _aero.out_gear_speed_warn
	out_flap_speed_warn = _aero.out_flap_speed_warn
	rad_open = _aero.rad_open
	# Hareketli kontrol yüzeyi açıları (radyan)
	var ail_max := deg_to_rad(float(spec["ail_max_deg"]))
	var elev_max := deg_to_rad(float(spec["elev_max_deg"]))
	var rud_max := deg_to_rad(float(spec["rud_max_deg"]))
	var ail_cmd := clampf(in_roll + trim_ail * 0.45, -1.0, 1.0)
	var elev_cmd := clampf(in_pitch + trim_elev * 0.45, -1.0, 1.0)
	var rud_cmd := clampf(in_yaw + trim_rud * 0.45, -1.0, 1.0)
	out_ail_l_rad = lerpf(out_ail_l_rad, ail_cmd * ail_max, 0.35)
	out_ail_r_rad = lerpf(out_ail_r_rad, -ail_cmd * ail_max, 0.35)
	out_elev_rad = lerpf(out_elev_rad, -elev_cmd * elev_max, 0.35)
	out_rud_rad = lerpf(out_rud_rad, rud_cmd * rud_max, 0.35)
	out_sb_pos = move_toward(out_sb_pos, 1.0 if (speedbrake or airbrake) else 0.0, 0.04)


func _drain_udp() -> void:
	while _udp.get_available_packet_count() > 0:
		_udp.get_packet()


func _wait_stat(timeout_ms: int) -> PackedByteArray:
	var t0_us := Time.get_ticks_usec()
	var lim_us := timeout_ms * 1000
	while Time.get_ticks_usec() - t0_us < lim_us:
		if _udp.get_available_packet_count() > 0:
			return _udp.get_packet()
		# İlk 800 us uyutmadan bekle -> UDP gecikmesinde Linux scheduler overhead'i yok!
		if Time.get_ticks_usec() - t0_us > 800:
			OS.delay_usec(40)
	return PackedByteArray()


func reset(p: Vector3, yaw_rad := 0.0, start_speed := 0.0, start_throttle := 0.0, start_gear_down := true) -> void:
	if not ensure_started():
		return
	var th: float = float(terrain_height.call(p.x, p.z)) if terrain_height.is_valid() else 6.0
	var start_mode := 0 if start_speed < 5.0 else 1
	crashed = false
	crash_reason = ""
	flap_idx = 0
	flaps_deg = 0.0
	gear_cmd = start_gear_down
	gear_pos = 1.0 if start_gear_down else 0.0
	gear_jammed = false
	airbrake = false
	parking_brake = (start_mode == 0)
	speedbrake = false
	boost = false
	out_gloc = 0.0
	out_g_peak = 1.0
	out_buffet = 0.0
	out_ail_l_rad = 0.0
	out_ail_r_rad = 0.0
	out_elev_rad = 0.0
	out_rud_rad = 0.0
	out_sb_pos = 0.0
	_overstress_t = 0.0
	trim_elev = 0.0
	trim_ail = 0.0
	trim_rud = 0.0
	throttle = clampf(start_throttle, 0.0, 1.0)
	if start_mode == 1:
		match str(spec["jsbsim_id"]):
			"c172p": throttle = 0.75
			"p51d": throttle = 0.56
			"T38": throttle = 0.42
			"t6texan2": throttle = 0.65
			"DHC6": throttle = 0.90
			"f16": throttle = 0.28
			"f15": throttle = 0.56
			"X15": throttle = 0.42
			"B747": throttle = 0.48
			"Concorde": throttle = 0.62
			"f104": throttle = 0.65
			"A4": throttle = 0.45
			"f22": throttle = 0.43
			"A320": throttle = 0.54
			"C130": throttle = 0.70
			"F4N": throttle = 0.54
			_: throttle = 0.72
	prop_lever = 1.0
	_prev_on_ground = (start_mode == 0)
	_prev_vy = 0.0
	_flight_use_pfm = use_native_pfm

	if _flight_use_pfm:
		_aero.terrain_height = terrain_height
		_aero.configure(spec)
		_aero.mode = AeroModel.Mode.SIM if mode == Mode.SIM else AeroModel.Mode.ASSIST
		_aero.wind = wind
		_aero.g_damage_enabled = g_damage_enabled
		_aero.g_blackout_enabled = g_blackout_enabled
		_aero.infinite_fuel = infinite_fuel
		var rp := p
		if start_mode == 0:
			rp.y = float(th) + 0.08
		_aero.reset(rp, yaw_rad, start_speed, throttle, start_gear_down)
		trim_elev = _aero.trim_elev
		trim_ail = _aero.trim_ail
		trim_rud = _aero.trim_rud
		_sync_from_aero()
		_loaded = true
		return

	_drain_udp()
	var alt_agl := maxf(p.y - float(th), 0.0) if start_mode == 1 else 0.0
	var cruise_kt := float(spec.get("cruise_kt", 140.0))
	var cfg := {
		"model": str(spec["jsbsim_id"]),
		"start_mode": start_mode,
		"x": p.x,
		"z": p.z,
		"terrain_h": float(th),
		"alt_agl": alt_agl,
		"cruise_kt": cruise_kt,
		"heading_deg": rad_to_deg(-yaw_rad),
	}
	var payload := ("LOAD" + JSON.stringify(cfg)).to_utf8_buffer()
	_udp.put_packet(payload)
	var pkt := _wait_stat(5000)
	if pkt.size() >= 144 and pkt.slice(0, 4).get_string_from_ascii() == "STAT":
		_apply_stat(pkt)
		_loaded = true
		sync_rules()
	else:
		push_warning("JSBSim LOAD yaniti alinamadi — bu ucus icin dahili PFM 240Hz devreye alindi!")
		if _aero == null:
			_aero = AeroModel.new()
		_flight_use_pfm = true
		_aero.terrain_height = terrain_height
		_aero.configure(spec)
		_aero.mode = AeroModel.Mode.SIM if mode == Mode.SIM else AeroModel.Mode.ASSIST
		_aero.wind = wind
		var rp := p
		if start_mode == 0:
			rp.y = float(th) + 0.08
		_aero.reset(rp, yaw_rad, start_speed, throttle, start_gear_down)
		_sync_from_aero()
		_loaded = true


func apply_takeoff_trim() -> void:
	trim_elev = 0.04
	trim_ail = 0.04 if float(spec["prop_dir"]) != 0.0 else 0.0
	trim_rud = 0.28 if float(spec["prop_dir"]) != 0.0 else 0.0


func sync_rules() -> void:
	if _aero != null:
		_aero.g_damage_enabled = g_damage_enabled
		_aero.g_blackout_enabled = g_blackout_enabled
		_aero.infinite_fuel = infinite_fuel
	if _started and not _flight_use_pfm and not use_native_pfm:
		_udp.put_packet(("INF1" if infinite_fuel else "INF0").to_ascii_buffer())


func reset_trim() -> void:
	trim_elev = 0.0
	trim_ail = 0.0
	trim_rud = 0.0


func step_flap(delta_idx: int) -> void:
	var stages: Array = spec["flap_stages"]
	if stages.size() <= 1:
		return
	flap_idx = clampi(flap_idx + delta_idx, 0, stages.size() - 1)


func pitch_angle() -> float:
	return asin(clampf((-basis.z).y, -1.0, 1.0))


func roll_angle() -> float:
	return atan2(-basis.x.y, basis.y.y)


func yaw_angle() -> float:
	var f := -basis.z
	return atan2(f.x, -f.z)


func heading_deg() -> float:
	return fmod(rad_to_deg(yaw_angle()) + 360.0, 360.0)


func step(dt: float) -> void:
	if not _started or not _loaded:
		return
	if _flight_use_pfm:
		if throttle > 0.12 or (not out_on_ground and out_agl > 2.5):
			parking_brake = false
		elif out_on_ground and not crashed and throttle < 0.04 and out_speed < 1.2 and (brake_l > 0.05 or brake_r > 0.05 or airbrake or parking_brake):
			parking_brake = true
		var pk_pfm := 1.0 if parking_brake else 0.0
		_aero.terrain_height = terrain_height
		_aero.mode = AeroModel.Mode.SIM if mode == Mode.SIM else AeroModel.Mode.ASSIST
		_aero.g_damage_enabled = g_damage_enabled
		_aero.g_blackout_enabled = g_blackout_enabled
		_aero.infinite_fuel = infinite_fuel
		_aero.throttle = throttle
		_aero.prop_lever = prop_lever
		_aero.gear_cmd = gear_cmd
		_aero.flap_idx = flap_idx
		_aero.airbrake = airbrake or speedbrake
		_aero.boost = boost
		_aero.wind = wind
		_aero.trim_elev = trim_elev
		_aero.trim_ail = trim_ail
		_aero.trim_rud = trim_rud
		_aero.in_pitch = in_pitch
		_aero.in_roll = in_roll
		_aero.in_yaw = in_yaw
		_aero.brake_l = maxf(maxf(brake_l, 1.0 if airbrake else 0.0), pk_pfm)
		_aero.brake_r = maxf(maxf(brake_r, 1.0 if airbrake else 0.0), pk_pfm)
		_aero.step(dt)
		_sync_from_aero()
		return
	var th: float = float(terrain_height.call(pos.x, pos.z)) if terrain_height.is_valid() else 6.0
	var stages: Array = spec["flap_stages"]
	var flap_norm := float(flap_idx) / maxf(float(stages.size() - 1), 1.0)

	# İsteğe bağlı hafif Assist sönümlemesi (varsayılan SIM'de %100 saf JSBSim!)
	var el := in_pitch
	var al := in_roll
	var rd := in_yaw
	if mode == Mode.ASSIST and not out_on_ground:
		el = clampf(el - w_body.x * 0.16, -1.0, 1.0)
		al = clampf(al + w_body.z * 0.12, -1.0, 1.0)
		rd = clampf(rd + w_body.y * 0.18, -1.0, 1.0)

	var thr_eff := throttle
	if boost and throttle > 0.85:
		thr_eff = clampf(throttle + 0.08, 0.0, 1.0)

	if throttle > 0.12 or (not out_on_ground and out_agl > 2.5):
		parking_brake = false
	elif out_on_ground and not crashed and throttle < 0.04 and out_speed < 1.2 and (brake_l > 0.05 or brake_r > 0.05 or airbrake or parking_brake):
		parking_brake = true
	var pk := 1.0 if parking_brake else 0.0
	var bl_eff := maxf(maxf(brake_l, 1.0 if airbrake else 0.0), pk)
	var br_eff := maxf(maxf(brake_r, 1.0 if airbrake else 0.0), pk)

	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	buf.put_data("STEP".to_ascii_buffer())
	buf.put_float(thr_eff)
	buf.put_float(prop_lever)
	buf.put_float(el)
	buf.put_float(al)
	buf.put_float(rd)
	buf.put_float(trim_elev)
	buf.put_float(trim_ail)
	buf.put_float(trim_rud)
	buf.put_float(flap_norm)
	buf.put_float(1.0 if gear_cmd else 0.0)
	buf.put_float(bl_eff)
	buf.put_float(br_eff)
	buf.put_float(1.0 if (speedbrake or airbrake) else 0.0)
	# Godot wind (-Z north, +X east) -> JSBSim NED (wind_n, wind_e, wind_d)
	buf.put_float(-wind.z)
	buf.put_float(wind.x)
	buf.put_float(-wind.y)
	buf.put_float(float(th))
	buf.put_float(dt)
	_drain_udp()
	_udp.put_packet(buf.data_array)

	var wait_ms := 120 if dt > 0.05 else 40
	var pkt := _wait_stat(wait_ms)
	if pkt.size() >= 144 and pkt.slice(0, 4).get_string_from_ascii() == "STAT":
		_apply_stat(pkt)

	# G-LOC & yapısal aşırı yük uyarıları
	if not g_blackout_enabled:
		out_gloc = 0.0
	elif out_g > 5.5:
		out_gloc = minf(out_gloc + (out_g - 5.2) * 0.12 * dt, 1.0)
	elif out_g < -2.0:
		out_gloc = maxf(out_gloc + (out_g + 1.8) * 0.22 * dt, -1.0)
	else:
		out_gloc = move_toward(out_gloc, 0.0, 0.35 * dt)

	var stall_deg := float(spec["stall_deg"])
	if crashed:
		out_stall = false
		out_stall_asym = 0.0
		out_buffet = 0.0
		out_gloc = 0.0
		out_gear_speed_warn = false
		out_flap_speed_warn = false
		out_ab_level = 0.0
	else:
		out_stall = absf(out_aoa_deg) > stall_deg and out_ias_kt > 35.0 and not out_on_ground
		out_stall_asym = clampf(w_body.z * 0.6, -1.0, 1.0) if out_stall else 0.0
		var stall_b := 0.75 if out_stall else smoothstep(stall_deg - 3.0, stall_deg, absf(out_aoa_deg)) * 0.45
		var mach_b := clampf((out_mach - float(spec["m_crit"])) * 5.0, 0.0, 0.6) if out_mach > float(spec["m_crit"]) else 0.0
		var g_b := clampf((absf(out_g) - 4.0) * 0.14, 0.0, 0.5)
		out_buffet = clampf(maxf(stall_b, maxf(mach_b, g_b)), 0.0, 1.0)
		out_gear_speed_warn = (bool(spec["retractable_gear"]) and gear_pos > 0.15 and out_ias_kt > float(spec["gear_limit_kt"]))
		out_flap_speed_warn = (flaps_deg > 5.0 and out_ias_kt > float(spec["flap_limit_kt"]))
		var engine_lit := (out_thrust > 100.0 and out_rpm_norm > 0.05)
		out_ab_level = clampf((thr_eff - 0.85) / 0.15, 0.0, 1.0) if (str(spec["engine"]) == "jet" and engine_lit) else 0.0
	out_tw_locked = (in_pitch >= -0.15)


func _apply_stat(pkt: PackedByteArray) -> void:
	var sp := StreamPeerBuffer.new()
	sp.big_endian = false
	sp.data_array = pkt
	sp.seek(4) # skip "STAT"
	var x := sp.get_float()
	var y := sp.get_float()
	var z := sp.get_float()
	cg_to_wheel_m = sp.get_float()
	var phi := sp.get_float()
	var theta := sp.get_float()
	var psi := sp.get_float()
	var vx := sp.get_float()
	var vy := sp.get_float()
	var vz := sp.get_float()
	var p_rad := sp.get_float()
	var q_rad := sp.get_float()
	var r_rad := sp.get_float()
	out_ias_kt = sp.get_float()
	out_tas_kt = sp.get_float()
	out_mach = sp.get_float()
	out_aoa_deg = sp.get_float()
	out_beta_deg = sp.get_float()
	var g_z := sp.get_float()
	out_rpm = sp.get_float()
	out_rpm_norm = sp.get_float()
	out_mp_inhg = sp.get_float()
	out_thrust = sp.get_float()
	out_fuel_pct = sp.get_float()
	gear_pos = sp.get_float()
	flaps_deg = sp.get_float()
	out_temp_c = sp.get_float()
	out_agl = sp.get_float()
	var on_gnd := sp.get_float() > 0.5
	var cr := sp.get_float() > 0.5
	out_ail_l_rad = sp.get_float()
	out_ail_r_rad = sp.get_float()
	out_elev_rad = sp.get_float()
	out_rud_rad = sp.get_float()
	out_sb_pos = sp.get_float()

	pos = Vector3(x, y - cg_to_wheel_m, z)
	vel = Vector3(vx, vy, vz)
	out_speed = vel.length()
	basis = (Basis(Vector3.UP, -psi) * Basis(Vector3.RIGHT, theta) * Basis(Vector3.BACK, -phi)).orthonormalized()
	# JSBSim body rates (p=roll right, q=pitch up, r=yaw right) -> Godot (wx=q, wy=-r, wz=-p)
	w_body = Vector3(q_rad, -r_rad, -p_rad)
	out_g = clampf(g_z, -12.0, 15.0)
	if out_g > out_g_peak:
		out_g_peak = out_g
	out_impact = maxf(-_prev_vy, 0.0) if (on_gnd and not _prev_on_ground) else 0.0
	_prev_on_ground = on_gnd
	_prev_vy = vy
	out_on_ground = on_gnd
	if cr and not crashed:
		crashed = true
		crash_reason = "SERT ÇARPMA / KAZA"
	if crashed:
		vel = Vector3.ZERO
		w_body = Vector3.ZERO
		out_buffet = 0.0
		out_gloc = 0.0
		out_stall = false
