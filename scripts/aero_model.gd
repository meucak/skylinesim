class_name AeroModel
extends RefCounted
## DCS-seviyesi 13-Elemanlı PFM (Professional Flight Model) — 240 Hz (2x RK2/adım @ 120 Hz).
##  - 10 kanat istasyonu (5 sol + 5 sağ), eliptik veter + washout twist (kök önce stall olur)
##  - Tam -180°..+180° airfoil polar (spin, flat spin, inverted uçuş, tailslide doğal!)
##  - 2 yatay kuyruk + 1 dikey kuyruk (downwash + spiraling slipstream)
##  - Gerçek constant-speed pervane + governor + kompresör + termal model + 4 sol-dönüş eğilimi
##    (Torque Reaction, P-Factor, Spiraling Slipstream, Gyroscopic Precession)
##  - Jet türbin spool gecikmesi + afterburner
##  - Sıkıştırılabilirlik (Mach wave drag & Mach tuck) + Ground Effect + 3D türbülans/ridge lift
##  - Katlanır iniş takımı, oleo-pneumatic amortisör, Pacejka yanal lastik tutuşu, diferansiyel fren,
##    taildragger kuyruk tekeri kilidi
##  - Gövde-ekseni G-ölçer, pilot G-LOC (blackout/redout), buffet & yapısal limitler.

enum Mode { SIM, ASSIST }

const G := 9.80665
const RHO0 := 1.225
const T0 := 288.15
const P0 := 101325.0
const GAMMA_AIR := 1.4
const R_AIR := 287.05
const MS_TO_KT := 1.943844

# 5-istasyon yarı-kanat (sol/sağ için simetrik) — eliptik veter ağırlığı
const SPAN_FRACS: Array[float] = [0.16, 0.34, 0.52, 0.71, 0.90]
const AREA_WEIGHTS: Array[float] = [0.125, 0.120, 0.108, 0.088, 0.059]   # toplam = 0.500 (tek kanat)
const HAS_FLAP: Array[bool] = [true, true, false, false, false]
const HAS_AIL: Array[bool] = [false, false, false, true, true]

var spec: Dictionary = AircraftData.FLEET[1]
var mode := Mode.SIM
var terrain_height := Callable()
var turbulence_level := 0.35

# --- Durum ---
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var basis := Basis.IDENTITY
var w_body := Vector3.ZERO
var sim_time := 0.0

# --- Motor & Sistem Durumları ---
var throttle := 0.0            # pilot kol 0..1
var prop_lever := 1.0          # pervane devir kolu 0..1 (sadece piston/turboprop)
var rad_open := 0.5            # radyatör kapağı 0..1 (auto modda yönetilir)
var auto_radiator := true
var gear_cmd := true           # true = açık (down), false = kapalı (up)
var gear_pos := 1.0            # 0..1 animasyon & drag durumu
var gear_jammed := false
var flap_idx := 0
var flaps_deg := 0.0
var flaps_jammed := false
var airbrake := false
var boost := false             # WEP / Afterburner talebi
var fuel_kg := 500.0
var g_damage_enabled := true
var g_blackout_enabled := true
var infinite_fuel := false
var crashed := false
var crash_reason := ""
var wind := Vector3.ZERO

# --- İç Motor Değişkenleri ---
var rpm_cur := 1200.0          # piston RPM veya jet N1 %
var temp_c := 72.0             # soğutucu/yağ sıcaklığı °C
var _ab_level := 0.0           # 0..1 jet AB yanma düzeyi
var _overstress_t := 0.0

# --- 3-Eksen Trim (-1..+1 -> ±trim_max_deg) ---
var trim_elev := 0.0
var trim_ail := 0.0
var trim_rud := 0.0

# --- Ham Pilot Girdileri ---
var in_pitch := 0.0            # + burun yukarı (stick back)
var in_roll := 0.0             # + sağa yatış
var in_yaw := 0.0              # + sağ rudder
var brake_l := 0.0             # 0..1 sol tekerlek freni
var brake_r := 0.0             # 0..1 sağ tekerlek freni

# --- Yumuşatılmış Kontrol Yüzeyleri (-1..1) ---
var _surf_elev := 0.0
var _surf_ail := 0.0
var _surf_rud := 0.0

# --- Türetilmiş Çıktılar (HUD / ses / kamera / test) ---
var out_speed := 0.0           # TAS m/s
var out_tas_kt := 0.0
var out_ias_kt := 0.0
var out_mach := 0.0
var out_g := 1.0               # Gövde-ekseni (+Y pilot omurgası) ivmeölçer G
var out_g_peak := 1.0
var out_gloc := 0.0            # 0..1 blackout, -1..0 redout
var out_buffet := 0.0          # 0..1 yapısal sarsıntı
var out_aoa_deg := 0.0
var out_beta_deg := 0.0
var out_stall := false
var out_stall_asym := 0.0
var out_on_ground := false
var out_tw_locked := true
var out_agl := 0.0
var out_ige := 1.0
var out_thrust := 0.0
var out_power_w := 0.0
var out_mp_inhg := 12.0
var out_rpm := 1200.0
var out_rpm_norm := 0.5
var out_temp_c := 72.0
var out_ab_level := 0.0
var out_lift := 0.0
var out_wave_drag := 0.0
var out_impact := 0.0
var out_prop_torque := 0.0
var out_p_factor_my := 0.0
var out_slip_my := 0.0
var out_gyro_m := Vector3.ZERO
var out_fuel_pct := 1.0
var out_gear_speed_warn := false
var out_flap_speed_warn := false
var out_rho := RHO0
var out_temp_air := T0

# --- Teşhis (birim testleri için son adım anlık değerleri) ---
var diag_torque := Vector3.ZERO
var diag_force := Vector3.ZERO

var _wing_cl_avg := 0.0
var _asym_seed := 0.0


func configure(s: Dictionary) -> void:
	spec = s
	_asym_seed = 0.011 if str(s["engine"]) == "prop" else 0.004


func reset(p: Vector3, yaw_rad := 0.0, start_speed := 0.0, start_throttle := 0.0, start_gear_down := true) -> void:
	pos = p
	basis = Basis(Vector3.UP, yaw_rad)
	vel = (-basis.z) * start_speed
	w_body = Vector3.ZERO
	throttle = clampf(start_throttle, 0.0, 1.0)
	prop_lever = 1.0
	rad_open = 0.5
	gear_cmd = start_gear_down
	gear_pos = 1.0 if start_gear_down else 0.0
	gear_jammed = false
	flap_idx = 0
	flaps_deg = 0.0
	flaps_jammed = false
	airbrake = false
	boost = false
	fuel_kg = float(spec["fuel_max_kg"]) * 0.75
	crashed = false
	crash_reason = ""
	out_stall = false
	out_stall_asym = 0.0
	out_on_ground = false
	out_agl = 0.0
	out_speed = start_speed
	out_impact = 0.0
	out_g = 1.0
	out_g_peak = 1.0
	out_gloc = 0.0
	out_buffet = 0.0
	out_ige = 1.0
	out_wave_drag = 0.0
	out_gear_speed_warn = false
	out_flap_speed_warn = false
	_overstress_t = 0.0
	_ab_level = 0.0
	_surf_elev = 0.0
	_surf_ail = 0.0
	_surf_rud = 0.0
	temp_c = 78.0 if start_speed > 20.0 else 55.0
	var is_jet := str(spec["engine"]) == "jet"
	var r_min := float(spec["rpm_min"])
	var r_max := float(spec["rpm_max"])
	rpm_cur = lerpf(r_min, r_max, 0.78 if start_speed > 20.0 else 0.25) if is_jet else (lerpf(r_min, r_max, 0.85) if start_speed > 20.0 else r_min * 1.15)
	_wing_cl_avg = float(spec["cl0"])
	trim_ail = 0.0
	trim_rud = 0.0
	trim_elev = 0.0
	if start_speed > 15.0 and p.y > 5.0:
		# Yaklaşık düz seyir elevator trimi + piston sağ rudder trimi
		var q := 0.5 * RHO0 * start_speed * start_speed
		var cl_need := (total_mass() * G) / maxf(q * float(spec["wing_area"]), 100.0)
		var alpha_trim := (cl_need - float(spec["cl0"])) / maxf(float(spec["cl_alpha"]), 1.0)
		trim_elev = clampf(0.06 + alpha_trim * 0.45, -0.15, 0.30)
		if float(spec["prop_dir"]) != 0.0:
			trim_rud = 0.08


func total_mass() -> float:
	return float(spec["mass"]) - float(spec["fuel_max_kg"]) * 0.25 + fuel_kg * 0.25


func apply_takeoff_trim() -> void:
	# P-51D gerçek kalkış trimi (+6° sağ rudder, hafif sağ aileron, nötr elevator)
	trim_elev = 0.05
	trim_ail = 0.06 if float(spec["prop_dir"]) != 0.0 else 0.0
	trim_rud = 0.50 if float(spec["prop_dir"]) != 0.0 else 0.0


func reset_trim() -> void:
	trim_elev = 0.0
	trim_ail = 0.0
	trim_rud = 0.0


func step_flap(delta_idx: int) -> void:
	var stages: Array = spec["flap_stages"]
	if stages.size() <= 1 or flaps_jammed:
		return
	flap_idx = clampi(flap_idx + delta_idx, 0, stages.size() - 1)


func atmosphere(alt_m: float) -> Dictionary:
	var h := clampf(alt_m, 0.0, 11000.0)
	var t_air := T0 - 0.0065 * h
	var ratio := t_air / T0
	var rho := RHO0 * pow(ratio, 4.25588)
	var p := P0 * pow(ratio, 5.25588)
	var a_snd := sqrt(GAMMA_AIR * R_AIR * t_air)
	return {"rho": rho, "t": t_air, "p": p, "a": a_snd}


func density(alt_m: float) -> float:
	return float(atmosphere(alt_m)["rho"])


func _ground_h(x: float, z: float) -> float:
	return terrain_height.call(x, z) if terrain_height.is_valid() else 0.0


func _wind_at(p: Vector3, t: float) -> Vector3:
	if wind.length_squared() < 0.01 and turbulence_level <= 0.001:
		return Vector3.ZERO
	var w := wind
	var gh := _ground_h(p.x, p.z)
	var agl := maxf(p.y - gh, 0.0)
	# Sınır tabakası (yere yakın rüzgar hafif azalır)
	var bl := clampf(0.45 + 0.55 * (agl / 60.0), 0.45, 1.0)
	w *= bl
	# Orografik yamaç kaldırması (ridge lift)
	if terrain_height.is_valid() and wind.length_squared() > 1.0:
		var dhx := (_ground_h(p.x + 25.0, p.z) - _ground_h(p.x - 25.0, p.z)) / 50.0
		var dhz := (_ground_h(p.x, p.z + 25.0) - _ground_h(p.x, p.z - 25.0)) / 50.0
		var slope_up := -(w.x * dhx + w.z * dhz)
		var ridge_fade := exp(-agl / 240.0)
		w.y += clampf(slope_up * 1.15 * ridge_fade, -5.0, 7.0)
	# 3B deterministik türbülans (düşük CPU)
	if turbulence_level > 0.001 and agl > 2.0:
		var amp := turbulence_level * (0.4 + wind.length() * 0.08) * clampf(agl / 30.0, 0.2, 1.0)
		w.x += sin(t * 1.7 + p.x * 0.012) * cos(t * 0.9 + p.z * 0.01) * amp
		w.y += sin(t * 2.3 + p.z * 0.015) * amp * 0.75
		w.z += cos(t * 1.4 + p.x * 0.011) * amp
	return w


func pitch_angle() -> float:
	return asin(clampf((-basis.z).y, -1.0, 1.0))


func roll_angle() -> float:
	return atan2(-basis.x.y, basis.y.y)


func yaw_angle() -> float:
	var f := -basis.z
	return atan2(f.x, -f.z)


func heading_deg() -> float:
	return fmod(rad_to_deg(yaw_angle()) + 360.0, 360.0)


func _expo(v: float, e := 1.35) -> float:
	return signf(v) * pow(absf(v), e)


## Tam -180°..+180° airfoil polar (düz levha post-stall -> spin, flat spin, inverted uçuş gerçek!).
func _eval_panel(
	v_local_b: Vector3,
	normal_b: Vector3,
	area: float,
	rho: float,
	cl0: float,
	cl_alpha: float,
	cl_max: float,
	stall_rad: float,
	cd0: float,
	ar: float,
	ige_lift: float,
	ige_drag: float,
	wave_cd: float
) -> Dictionary:
	var spd2 := v_local_b.length_squared()
	if spd2 < 0.25:
		return {"force": Vector3.ZERO, "cl": 0.0, "aoa": 0.0, "stalled": false}
	var spd := sqrt(spd2)
	var v_dir := v_local_b / spd

	var sin_a := clampf(-v_dir.dot(normal_b), -1.0, 1.0)
	var alpha := asin(sin_a)
	var a_abs := absf(alpha)

	var cl := 0.0
	var stalled := false
	if a_abs <= stall_rad:
		cl = clampf(cl0 + cl_alpha * alpha, -cl_max, cl_max)
	else:
		stalled = true
		var sgn := signf(alpha)
		var peak := clampf(cl0 + cl_alpha * sgn * stall_rad, -cl_max, cl_max)
		# Yumuşak düz-levha post-stall (90°'de sıfır lift, 45°/135° pik)
		var plate := sgn * 1.15 * sin(2.0 * a_abs) * 0.52
		var blend := smoothstep(stall_rad, stall_rad + deg_to_rad(14.0), a_abs)
		cl = lerpf(peak, plate, blend)
	cl *= ige_lift

	var cd_ind := ((cl * cl) / (PI * maxf(ar, 1.5) * 0.82)) * ige_drag
	var cd_stall := 1.45 * sin_a * sin_a if stalled else 0.0
	var cd := cd0 + cd_ind + cd_stall + wave_cd

	var lift_dir := normal_b - v_dir * v_dir.dot(normal_b)
	if lift_dir.length_squared() > 1e-6:
		lift_dir = lift_dir.normalized()
	else:
		lift_dir = normal_b

	var q := 0.5 * rho * spd2 * area
	var f := lift_dir * (q * cl) - v_dir * (q * cd)
	return {"force": f, "cl": cl, "aoa": alpha, "stalled": stalled}


## Belirli (vel, basis, w_body, pos) durumunda toplam kuvvet [dünya], moment [yerel] ve teşhis.
func _compute_forces(st_pos: Vector3, st_vel: Vector3, st_basis: Basis, st_w: Vector3, dt_sys: float, update_outputs: bool) -> Dictionary:
	var mass := total_mass()
	var inertia: Vector3 = spec["inertia"]
	var wing_s: float = spec["wing_area"]
	var span: float = spec["wing_span"]
	var mac: float = spec["wing_mac"]
	var ar: float = spec["aspect"]
	var wing_z: float = spec["wing_z"]
	var wing_y: float = spec["wing_y"]
	var dih_rad := deg_to_rad(float(spec["dihedral_deg"]))
	var wash_rad := deg_to_rad(float(spec["washout_deg"]))
	var tail_arm: float = spec["tail_arm"]
	var h_tail_s: float = spec["h_tail_area"]
	var v_tail_s: float = spec["v_tail_area"]
	var cd0: float = spec["cd0"]
	var cl0: float = spec["cl0"]
	var cl_alpha: float = spec["cl_alpha"]
	var cl_max: float = spec["cl_max"]
	var cm0: float = spec["cm0"]
	var stall_rad := deg_to_rad(float(spec["stall_deg"]))
	var m_crit: float = spec["m_crit"]
	var is_jet := str(spec["engine"]) == "jet"
	var prop_dir: float = spec["prop_dir"]
	var prop_d: float = spec["prop_diam"]
	var elev_a: float = spec["elev_auth"]
	var ail_a: float = spec["ail_auth"]
	var rud_a: float = spec["rud_auth"]
	var v_ref: float = spec["v_ref"]

	var atm := atmosphere(st_pos.y)
	var rho: float = atm["rho"]
	var a_snd: float = atm["a"]
	var gh := _ground_h(st_pos.x, st_pos.z)
	var agl := st_pos.y - gh

	var w_air := _wind_at(st_pos, sim_time)
	var air_w := st_vel - w_air
	var speed := air_w.length()
	var mach := speed / maxf(a_snd, 200.0)
	var ias_kt := speed * sqrt(rho / RHO0) * MS_TO_KT
	var v_b := st_basis.inverse() * air_w

	# Sıkıştırılabilirlik: Mach dalga sürüklenmesi & Mach tuck (burun aşağı eğilimi)
	var wave_cd := 0.0
	var mach_tuck := 0.0
	var mach_ctrl := 1.0
	if mach > m_crit:
		var dm := mach - m_crit
		wave_cd = minf(20.0 * dm * dm * dm, 0.35)
		mach_tuck = -minf(dm * 3.2, 0.45)
		mach_ctrl = clampf(1.0 - dm * 2.2, 0.35, 1.0)

	# Ground Effect (Prandtl/Wieselsberger: h < span)
	var h_ratio := clampf(agl / maxf(span, 4.0), 0.0, 1.0)
	var ge_f := (1.0 - h_ratio) * (1.0 - h_ratio)
	var ige_lift := 1.0 + 0.14 * ge_f
	var ige_drag := 1.0 - 0.36 * ge_f

	# İtki, Constant-Speed Prop Governor & 4 Sol-Dönüş Eğilimi
	var thrust := 0.0
	var power_w := 0.0
	var propwash := 0.0
	var mp_inhg := float(spec["mp_min_inhg"])
	var ab_lvl := 0.0

	if not crashed and fuel_kg > 0.0:
		var dens_ratio := rho / RHO0
		if is_jet:
			var ab_req := clampf((throttle - 0.85) / 0.15, 0.0, 1.0) if (boost or throttle > 0.90) else 0.0
			var tgt_n1 := lerpf(float(spec["rpm_min"]), float(spec["rpm_max"]), throttle)
			var sp_tau := float(spec["spool_tau"])
			if update_outputs:
				rpm_cur += (tgt_n1 - rpm_cur) * (1.0 - exp(-dt_sys / sp_tau))
				_ab_level += (ab_req - _ab_level) * (1.0 - exp(-dt_sys / 0.45))
			ab_lvl = _ab_level
			var n1_frac := clampf((rpm_cur - float(spec["rpm_min"])) / maxf(float(spec["rpm_max"]) - float(spec["rpm_min"]), 1.0), 0.0, 1.0)
			var dry_t := float(spec["thrust_dry_n"]) * pow(n1_frac, 1.65)
			var ab_t := (float(spec["thrust_ab_n"]) - float(spec["thrust_dry_n"])) * ab_lvl * pow(n1_frac, 2.0)
			thrust = (dry_t + ab_t) * pow(dens_ratio, 0.72) * (1.0 - 0.08 * clampf(mach, 0.0, 1.2))
			mp_inhg = rpm_cur
		else:
			var p_sl := float(spec["wep_power_w"]) if (boost and throttle > 0.85) else float(spec["power_sl_w"])
			var sc_alt := float(spec["supercharger_alt_m"])
			var alt_eff := 1.0 if st_pos.y <= sc_alt else pow(density(st_pos.y) / maxf(density(sc_alt), 0.2), 1.05)
			var overheat_pen := clampf(1.0 - maxf(temp_c - 122.0, 0.0) * 0.025, 0.35, 1.0)
			var mp_hi := float(spec["mp_wep_inhg"]) if (boost and throttle > 0.85) else float(spec["mp_max_inhg"])
			mp_inhg = lerpf(float(spec["mp_min_inhg"]), mp_hi, throttle)

			# Constant-speed governor: RPM hedefi prop_lever'a göre
			var rpm_tgt := lerpf(float(spec["rpm_min"]), float(spec["rpm_max"]), prop_lever)
			if throttle < 0.12 and speed < 25.0:
				rpm_tgt = minf(rpm_tgt, float(spec["rpm_min"]) * 1.15)
			if update_outputs:
				var p_tau := float(spec["spool_tau"])
				rpm_cur += (rpm_tgt - rpm_cur) * (1.0 - exp(-dt_sys / p_tau))
				rpm_cur = clampf(rpm_cur, float(spec["rpm_min"]) * 0.5, float(spec["rpm_max"]) * 1.12)
				# Termal model (soğutucu/yağ sıcaklığı °C)
				var heat := 45.0 + throttle * 56.0 + (22.0 if (boost and throttle > 0.85) else 0.0)
				if auto_radiator:
					rad_open = clampf((temp_c - 82.0) / 35.0, 0.12, 1.0)
				var cool := (12.0 + ias_kt * 0.14) * (0.4 + 0.6 * rad_open)
				var t_eq := clampf(heat - cool * 0.48 + 38.0, 40.0, 145.0)
				temp_c += (t_eq - temp_c) * (1.0 - exp(-dt_sys / 14.0))

			power_w = p_sl * pow(throttle, 1.15) * alt_eff * overheat_pen * clampf(rpm_cur / float(spec["rpm_max"]), 0.35, 1.05)
			# Pervane ilerleme oranı J = V / (n·D) ve verim eğrisi η(J)
			var n_rps := maxf(rpm_cur / 60.0, 3.0)
			var j_adv := maxf(-v_b.z, 0.0) / maxf(n_rps * prop_d, 1.0)
			var eta := clampf(0.84 - 0.10 * (j_adv - 0.95) * (j_adv - 0.95), 0.38, 0.86)
			if throttle > 0.05:
				thrust = (power_w * eta) / maxf(maxf(-v_b.z, 0.0), 18.0)
				thrust = minf(thrust, power_w / 14.0)
			else:
				# Gaz kapalıyken yel değirmeni (windmill) frenleme sürüklenmesi!
				var wm_cd := 0.06 * prop_d * prop_d * 0.25
				thrust = -0.5 * rho * maxf(-v_b.z, 0.0) * absf(v_b.z) * wm_cd
			propwash = sqrt(maxf(maxf(thrust, 0.0) / (maxf(rho, 0.2) * maxf(PI * prop_d * prop_d * 0.25, 1.0)), 0.0)) * 0.65

	# --- 1) 10-İSTASYONLU KANAT (5 sol + 5 sağ) ---
	var f_b := Vector3(0.0, 0.0, -thrust)
	var m_b := Vector3.ZERO
	var lift_total := 0.0
	var cl_sum := 0.0
	var stall_l := 0
	var stall_r := 0
	var flap_rad := deg_to_rad(flaps_deg)
	var flap_norm := flap_rad / deg_to_rad(45.0)
	var trim_ail_rad := trim_ail * 0.22
	var trim_elev_rad := trim_elev * 0.32
	var trim_rud_rad := trim_rud * 0.35

	var half_span := span * 0.5
	for side_i in 2:
		var side := -1.0 if side_i == 0 else 1.0
		var n_p := Vector3(-side * sin(dih_rad), cos(dih_rad), 0.0)
		for k in SPAN_FRACS.size():
			var arm_x := side * SPAN_FRACS[k] * half_span
			var p_area := AREA_WEIGHTS[k] * wing_s
			var has_fl := HAS_FLAP[k]
			var has_al := HAS_AIL[k]
			# Kök +1° -> uç -washout_deg (kök önce stall olur, kanat uçları kontrolü korur!)
			var twist_rad := lerpf(deg_to_rad(1.0), -wash_rad, SPAN_FRACS[k])
			var r_p := Vector3(arm_x, wing_y + absf(arm_x) * sin(dih_rad), wing_z)
			var v_p := v_b + st_w.cross(r_p)
			if has_fl and not is_jet:
				v_p.z -= propwash * 0.35

			# Diferansiyel aileron (aşağı inen taraf daha az açılır -> adverse yaw kontrol altında)
			var ail_d := 0.0
			if has_al:
				var raw_a := _surf_ail + trim_ail_rad
				var up_dn := -side * raw_a  # sol(+): sağa yatışta aşağı -> +CL
				ail_d = up_dn * ail_a * (0.72 if up_dn > 0.0 else 1.05)

			var cl0_p := cl0 + cl_alpha * twist_rad + (flap_norm * 0.72 if has_fl else 0.0) + ail_d
			var clmax_p := cl_max + (flap_norm * 0.45 if has_fl else 0.0)
			var cd0_p := cd0 * 0.52 + (flap_norm * 0.055 if has_fl else 0.0) + absf(ail_d) * 0.015
			var sr_p := stall_rad + side * _asym_seed * (0.6 + SPAN_FRACS[k])
			var res := _eval_panel(v_p, n_p, p_area, rho, cl0_p, cl_alpha, clmax_p, sr_p, cd0_p, ar, ige_lift, ige_drag, wave_cd)
			var fp: Vector3 = res["force"]
			f_b += fp
			m_b += r_p.cross(fp)
			lift_total += fp.y
			cl_sum += float(res["cl"]) * AREA_WEIGHTS[k]
			if res["stalled"]:
				if side < 0.0:
					stall_l += 1
				else:
					stall_r += 1

	# Zero-lift airfoil pitching moment + Mach tuck
	var q_dyn := 0.5 * rho * speed * speed
	m_b.x += q_dyn * wing_s * mac * (cm0 + mach_tuck)

	# --- 2) 2 YATAY KUYRUK ELEMANI (Kanat Downwash + Propwash + Elevator/Trim) ---
	var dw_angle := (2.0 * cl_sum) / (PI * maxf(ar, 1.5)) * 0.44
	var ht_span := span * 0.33
	for side_h in [-1.0, 1.0]:
		var sh: float = side_h
		var r_h := Vector3(sh * ht_span * 0.28, 0.25, tail_arm)
		var v_h := v_b + st_w.cross(r_h)
		v_h.z -= propwash * 0.68
		v_h.y -= maxf(-v_h.z, 0.0) * sin(dw_angle)
		var cl0_h := -0.08 - (_surf_elev + trim_elev_rad) * elev_a * 2.10 * mach_ctrl
		var rh := _eval_panel(v_h, Vector3.UP, h_tail_s * 0.5, rho, cl0_h, 3.1, 1.48, deg_to_rad(23.0), 0.014, 4.2, 1.0, 1.0, wave_cd * 0.4)
		var fh: Vector3 = rh["force"]
		f_b += fh
		m_b += r_h.cross(fh)

	# --- 3) 1 DİKEY KUYRUK ELEMANI (Spiraling Slipstream + Rudder/Trim + Weathervane) ---
	var r_v := Vector3(0.0, 0.85, tail_arm)
	var v_v := v_b + st_w.cross(r_v)
	v_v.z -= propwash * 0.88
	var slip_lat := propwash * 0.13 * prop_dir if not is_jet else 0.0
	v_v.x -= slip_lat   # Soldan sağa vuran pervane sarmalı -> burnu SOLA çevirir (+My)
	var cl0_v := -(_surf_rud + trim_rud_rad) * rud_a * 1.15 * mach_ctrl
	var rv := _eval_panel(v_v, Vector3.RIGHT, v_tail_s, rho, cl0_v, 3.5, 1.25, deg_to_rad(24.0), 0.014, 2.2, 1.0, 1.0, wave_cd * 0.4)
	var fv: Vector3 = rv["force"]
	f_b += fv
	m_b += r_v.cross(fv)

	# --- 4) GÖVDE, İNİŞ TAKIMI & HAVA FRENİ SÜRÜKLENMESİ ---
	if speed > 0.5:
		var v_dir := v_b / speed
		var gear_cd := gear_pos * float(spec["gear_drag"])
		var brake_cd := 0.14 if airbrake else 0.0
		var fuse_cd := cd0 * 0.48 + gear_cd + brake_cd + wave_cd * 0.65
		f_b += -v_dir * (q_dyn * wing_s * fuse_cd)
		# Gövde yanal sürüklenmesi (slip hissiyatı)
		f_b.x += -0.5 * rho * wing_s * 0.30 * v_b.x * absf(v_b.x)
		# İniş takımı açıkken hafif burun aşağı pitch momenti
		m_b.x -= q_dyn * wing_s * gear_cd * 0.45

	# --- 5) DİĞER 3 SOL-DÖNÜŞ EĞİLİMİ (Torque, P-Factor, Gyroscopic Precession) ---
	var fwd_spd := maxf(-v_b.z, 0.5)
	var alpha_body := atan2(-v_b.y, fwd_spd)
	var beta_body := atan2(v_b.x, fwd_spd)
	var prop_tq := 0.0
	var p_fac_my := 0.0
	var slip_my := 0.0
	var gyro_m := Vector3.ZERO
	if not is_jet and prop_dir != 0.0 and thrust > 0.0:
		var omega_p := maxf(rpm_cur * TAU / 60.0, 20.0)
		# (a) Torque reaction (gövdeyi sola yatırır +Mz)
		prop_tq = prop_dir * (power_w / omega_p) * 0.45
		m_b.z += prop_tq
		# (b) P-Factor (pozitif AoA'da sağa inen pal daha çok itki üretir -> burun sola +My)
		p_fac_my = prop_dir * thrust * prop_d * 0.22 * sin(alpha_body)
		m_b.y += p_fac_my
		# (c) Gyroscopic Precession: τ_gyro = -ω × L = L × ω (kuyruk kalkıp burun inerken SOLA +My!)
		var h_prop := Vector3(0.0, 0.0, -prop_dir * float(spec["prop_inertia"]) * omega_p)
		gyro_m = h_prop.cross(st_w)
		m_b += gyro_m
		slip_my = r_v.cross(fv).y

	# Çok hafif aerodinamik viskoz sönüm (nümerik stabilite, yapay rayda tutma yok!)
	var q_ratio := clampf(speed / maxf(v_ref, 30.0), 0.0, 2.0)
	m_b -= inertia * st_w * (0.09 + 0.03 * q_ratio)

	# Gövde-ekseni saf aerodinamik kuvvet (G-ölçer için yerçekimi hariç özgül kuvvet!)
	var f_aero_b := f_b

	var f_w := Vector3(0.0, -mass * G, 0.0) + st_basis * f_b

	# --- 6) OLEO-PNEUMATIC İNİŞ TAKIMI, PACEJKA LASTİK, DİFERANSİYEL FREN, TAILWHEEL LOCK ---
	var on_gnd := false
	var impact := 0.0
	var tw_locked := true
	var gear_pts: Array = spec["gear_pts"]
	var is_td := str(spec["gear_type"]) == "taildragger"
	if is_td:
		tw_locked = (in_pitch >= -0.15) # Lövye ileri itilirse kuyruk tekeri serbest (dönüş)

	if gear_pos > 0.72:
		var k_oleo := mass * 48.0
		var c_comp := mass * 12.0   # Sıkışmada sert sönüm
		var c_reb := mass * 6.5     # Açılmada yumuşak sönüm (lastik top zıplamasını yok eder!)
		for gi in gear_pts.size():
			var r_local: Vector3 = gear_pts[gi]
			var rw: Vector3 = st_basis * r_local
			var wp := st_pos + rw
			var wgh := _ground_h(wp.x, wp.z)
			var pen := wgh - wp.y
			if pen > 0.0:
				var vp := st_vel + (st_basis * st_w).cross(rw)
				var c_use := c_comp if vp.y < 0.0 else c_reb
				var fn := maxf(k_oleo * (pen + 3.0 * pen * pen) - c_use * vp.y, 0.0)
				fn = minf(fn, mass * G * 14.0)
				var fg := Vector3(0.0, fn, 0.0)
				# Diferansiyel sol/sağ tekerlek freni (gi 0 = sol, gi 1 = sağ)
				var brk := 0.0
				if gi == 0:
					brk = maxf(brake_l, 1.0 if airbrake else 0.0)
				elif gi == 1:
					brk = maxf(brake_r, 1.0 if airbrake else 0.0)
				elif airbrake:
					brk = 0.65
				var max_mu := 0.55 if is_td else 0.85
				var roll_mu := lerpf(0.015, max_mu, brk)
				var vt := Vector3(vp.x, 0.0, vp.z)
				var vl := vt.length()
				if vl > 1e-4:
					fg += -vt / vl * minf(vl * mass * 12.0, roll_mu * fn)
				# Pacejka-ilhamlı yanal lastik tutuşu (yüksek kayma açısında kayar -> gerçek ground loop!)
				var rw_raw := Vector3(st_basis.x.x, 0.0, st_basis.x.z)
				var right_w := rw_raw.normalized() if rw_raw.length_squared() > 1e-4 else Vector3.RIGHT
				var v_lat := vt.dot(right_w)
				var lat_gain := 1.0 if (not is_td or gi != 2 or tw_locked) else 0.15
				var lat_f := fn * 0.85 * sin(1.65 * atan(clampf(v_lat * 0.35, -6.0, 6.0))) * lat_gain
				fg += -right_w * lat_f
				f_w += fg
				var fg_b := st_basis.inverse() * fg
				f_aero_b += fg_b
				var m_g: Vector3 = r_local.cross(fg_b)
				m_b += m_g * 0.55
				on_gnd = true
				impact = maxf(impact, -vp.y)

	# Yerde burun/kuyruk tekeri direksiyonu (Q/E rudder)
	if on_gnd and speed > 0.8:
		var steer_k := clampf(speed / 10.0, 0.15, 1.0)
		var td_free := 1.55 if (is_td and not tw_locked) else 1.0
		m_b.y -= _surf_rud * inertia.y * 0.85 * steer_k * td_free

	if update_outputs:
		_wing_cl_avg = cl_sum
		out_rho = rho
		out_temp_air = float(atm["t"])
		out_speed = speed
		out_tas_kt = speed * MS_TO_KT
		out_ias_kt = ias_kt
		out_mach = mach
		out_aoa_deg = rad_to_deg(alpha_body)
		out_beta_deg = rad_to_deg(beta_body)
		out_ige = ige_lift
		out_thrust = thrust
		out_power_w = power_w
		out_mp_inhg = mp_inhg
		out_rpm = rpm_cur
		out_rpm_norm = clampf((rpm_cur - float(spec["rpm_min"])) / maxf(float(spec["rpm_max"]) - float(spec["rpm_min"]), 1.0), 0.0, 1.0)
		out_temp_c = temp_c
		out_ab_level = ab_lvl
		out_lift = lift_total
		out_wave_drag = q_dyn * wing_s * wave_cd
		out_stall = (stall_l + stall_r) > 0
		out_stall_asym = float(stall_r - stall_l) * 0.5
		out_on_ground = on_gnd
		out_tw_locked = tw_locked
		out_agl = agl
		out_impact = impact
		out_prop_torque = prop_tq
		out_p_factor_my = p_fac_my
		out_slip_my = slip_my
		out_gyro_m = gyro_m
		out_fuel_pct = fuel_kg / maxf(float(spec["fuel_max_kg"]), 1.0)
		# Gövde-ekseni gerçek ivmeölçer G (pilotun omurgasındaki yük!)
		out_g = lerpf(out_g, clampf((f_aero_b.y / mass) / G, -5.0, 12.0), clampf(dt_sys * 16.0, 0.0, 1.0))
		if absf(out_g) > absf(out_g_peak) or (out_g > out_g_peak):
			out_g_peak = maxf(out_g_peak, out_g)
		# Buffet: stall, yüksek G, veya yüksek Mach sarsıntısı
		var stall_b := 0.75 if out_stall else smoothstep(float(spec["stall_deg"]) - 3.0, float(spec["stall_deg"]), absf(out_aoa_deg)) * 0.45
		var mach_b := clampf((mach - m_crit) * 5.0, 0.0, 0.6) if mach > m_crit else 0.0
		var g_b := clampf((absf(out_g) - 4.0) * 0.14, 0.0, 0.5)
		out_buffet = clampf(maxf(stall_b, maxf(mach_b, g_b)), 0.0, 1.0)
		diag_force = f_b
		diag_torque = m_b

	return {"acc": f_w / mass, "dw": (m_b - st_w.cross(inertia * st_w)) / inertia, "on_gnd": on_gnd, "impact": impact}


func step(dt: float) -> void:
	# 1) Kontrol yüzeyi yumuşatma (sadece klavyede hız sınırı; analog HOTAS doğrudan geçer)
	var ias := out_ias_kt
	var v_ref_kt := float(spec["v_ref"]) * MS_TO_KT
	var stiff := 1.0 / (1.0 + 0.45 * pow(clampf(ias / maxf(v_ref_kt * 1.15, 50.0), 0.0, 2.2), 2.0))
	var p_cmd := _expo(in_pitch, 1.30) * stiff
	var r_cmd := _expo(in_roll, 1.35) * stiff
	var y_cmd := _expo(in_yaw, 1.30) * (0.95 if out_on_ground else stiff)

	if mode == Mode.ASSIST and not out_on_ground:
		p_cmd += clampf(-w_body.x * 0.14, -0.35, 0.35)
		r_cmd += clampf(w_body.z * 0.10, -0.30, 0.30)
		y_cmd += clampf(w_body.y * 0.22, -0.35, 0.35)

	var sa := 1.0 - exp(-dt / 0.048)
	_surf_elev += (clampf(p_cmd, -1.0, 1.0) - _surf_elev) * sa
	_surf_ail += (clampf(r_cmd, -1.0, 1.0) - _surf_ail) * sa
	_surf_rud += (clampf(y_cmd, -1.0, 1.0) - _surf_rud) * sa

	# 2) İniş takımı & flap hareketleri + hız limiti hasar/uyarı
	var stages: Array = spec["flap_stages"]
	var tgt_flap_deg: float = stages[clampi(flap_idx, 0, stages.size() - 1)]
	flaps_deg = move_toward(flaps_deg, tgt_flap_deg, 18.0 * dt)
	out_flap_speed_warn = (flaps_deg > 5.0 and out_ias_kt > float(spec["flap_limit_kt"]))
	if out_flap_speed_warn and out_ias_kt > float(spec["flap_limit_kt"]) + 35.0:
		flaps_jammed = true
		flaps_deg = move_toward(flaps_deg, 10.0, 40.0 * dt)

	if bool(spec["retractable_gear"]):
		var tgt_g := 1.0 if gear_cmd else 0.0
		if not gear_jammed:
			gear_pos = move_toward(gear_pos, tgt_g, dt / 3.5)
		out_gear_speed_warn = (gear_pos > 0.15 and out_ias_kt > float(spec["gear_limit_kt"]))
		if out_gear_speed_warn and out_ias_kt > float(spec["gear_limit_kt"]) + 45.0:
			gear_jammed = true

	# 3) Yakıt tüketimi
	if not crashed:
		if infinite_fuel:
			fuel_kg = maxf(float(spec["fuel_max_kg"]), 1.0)
		elif fuel_kg > 0.0:
			var burn := (0.045 + throttle * 0.14 + _ab_level * 0.28) if str(spec["engine"]) == "jet" else (0.012 + throttle * 0.065)
			fuel_kg = maxf(fuel_kg - burn * dt, 0.0)

	# 4) 240 Hz Sub-step RK2 (Midpoint) İntegrasyon (2x @ 120 Hz; warp'ta otomatik ölçeklenir)
	var sub_n := maxi(2, int(ceil(dt * 240.0)))
	var h := dt / float(sub_n)
	if not crashed:
		for si in sub_n:
			sim_time += h
			var k1 := _compute_forces(pos, vel, basis, w_body, h, si == sub_n - 1)
			var acc1: Vector3 = k1["acc"]
			var dw1: Vector3 = k1["dw"]
			var mid_v := vel + acc1 * (0.5 * h)
			var mid_w := (w_body + dw1 * (0.5 * h)).limit_length(14.0)
			var mid_p := pos + vel * (0.5 * h)
			var mid_ww := basis * mid_w
			var mid_b := basis
			var mang := mid_ww.length() * (0.5 * h)
			if mang > 1e-9:
				mid_b = (Basis(mid_ww.normalized(), mang) * basis).orthonormalized()

			var k2 := _compute_forces(mid_p, mid_v, mid_b, mid_w, h, false)
			vel += (k2["acc"] as Vector3) * h
			pos += mid_v * h
			w_body = (w_body + (k2["dw"] as Vector3) * h).limit_length(14.0)
			var ww := basis * w_body
			var ang := ww.length() * h
			if ang > 1e-9:
				basis = (Basis(ww.normalized(), ang) * basis).orthonormalized()

			if k1["on_gnd"] and float(k1["impact"]) > 12.5:
				crashed = true
				crash_reason = "SERT İNİŞ ÇARPMASI"
				throttle = 0.0
				break
			var gh_chk := _ground_h(pos.x, pos.z)
			if gear_pos < 0.35 and pos.y < gh_chk + 0.45 and not crashed:
				# Gövde üstü (belly) temas -> kıvılcım/sürünme kazası
				crashed = true
				crash_reason = "GÖVDE ÜSTÜ İNİŞ"
				throttle = 0.0
				break
			if pos.y < gh_chk - 0.5:
				pos.y = gh_chk
				if vel.y < 0.0:
					vel.y = 0.0
	else:
		vel *= exp(-3.5 * dt)
		pos += vel * dt
		var cgh := _ground_h(pos.x, pos.z)
		if pos.y < cgh:
			pos.y = cgh
			vel = Vector3.ZERO

	# 5) Pilot G-LOC (Blackout / Redout) & Yapısal Aşırı Yük
	if not g_blackout_enabled:
		out_gloc = 0.0
	elif out_g > 5.5:
		out_gloc = minf(out_gloc + (out_g - 5.2) * 0.12 * dt, 1.0)
	elif out_g < -2.0:
		out_gloc = maxf(out_gloc + (out_g + 1.8) * 0.22 * dt, -1.0)
	else:
		out_gloc = move_toward(out_gloc, 0.0, 0.35 * dt)

	var over_g := g_damage_enabled and ((out_g > float(spec["g_pos_max"]) * 1.25) or (out_g < float(spec["g_neg_max"]) * 1.25))
	var over_v := out_ias_kt > float(spec["vne_kt"]) * 1.15
	if (over_g or over_v) and not crashed:
		_overstress_t += dt
		if _overstress_t > 0.6:
			crashed = true
			crash_reason = "YAPISAL AŞIRI YÜK (G)" if over_g else "AŞIRI HIZ (VNE)"
			throttle = 0.0
	else:
		_overstress_t = maxf(_overstress_t - dt * 1.5, 0.0)
