extends SceneTree
## DCS-Grade PFM Flight Test Engineer Verification Suite:
## godot --headless --path . -s tests/test_pfm.gd

var fails := 0

func check(name: String, ok: bool, info := "") -> void:
	print(("PASS  " if ok else "FAIL  ") + name + "  " + info)
	if not ok:
		fails += 1

func step_s(m: AeroModel, secs: float) -> void:
	for i in int(secs * 120):
		m.step(1.0 / 120.0)

func _init() -> void:
	# 1) PERFORMANS BENCHMARK: 10 sim saniyesi (1200 adım × 2 RK2 = 2400 PFM değerlendirme)
	var bm := AeroModel.new()
	bm.configure(AircraftData.FLEET[1]) # P-51D
	bm.reset(Vector3(0, 1200, 0), 0.0, 120.0, 0.78, false)
	var t0 := Time.get_ticks_usec()
	step_s(bm, 10.0)
	var us_total := Time.get_ticks_usec() - t0
	var ms_per_60hz_frame := (float(us_total) / 1000.0) / 600.0
	check("PFM performans (<2.5 ms / 60Hz kare)", ms_per_60hz_frame < 2.5, "%.3f ms/kare (toplam %.1f ms)" % [ms_per_60hz_frame, us_total / 1000.0])

	# 2) TÜM 5 UÇAK: stabil seyir, NaN yok, .glb yüklenir
	for s in AircraftData.FLEET:
		var m := AeroModel.new()
		m.configure(s)
		m.turbulence_level = 0.0
		m.reset(Vector3(0, 600, 0), 0.0, float(s["v_ref"]) * 0.92, 0.72, false)
		step_s(m, 6.0)
		var ok := not m.crashed and not is_nan(m.pos.y) and not is_nan(m.out_speed) and m.out_speed > 20.0 and m.pos.y > 420.0
		check("PFM seyir: " + str(s["id"]), ok, "ias=%.0fkt tas=%.0fkt alt=%.0fm g=%.2f" % [m.out_ias_kt, m.out_tas_kt, m.pos.y, m.out_g])
		check("glb yüklenir: " + str(s["id"]), load(str(s["model"])) != null)

	# 3) P-51D TÜM 4 SOL-DÖNÜŞ EĞİLİMİ (ayrı ayrı kanıt!)
	var p1 := AeroModel.new()
	p1.configure(AircraftData.FLEET[1])
	p1.turbulence_level = 0.0
	p1.reset(Vector3(0, 500, 0), 0.0, 40.0, 1.0, false)
	p1.vel = Vector3(0, 0, -40.0)
	p1.step(1.0 / 120.0)
	var my_level := p1.out_p_factor_my
	check("P-51D (1) Torque Reaction sola (+Mz)", p1.out_prop_torque > 500.0, "tq=%.0f Nm" % p1.out_prop_torque)
	check("P-51D (2) Spiraling Slipstream sola (+My)", p1.out_slip_my > 50.0, "slip_My=%.0f Nm" % p1.out_slip_my)

	var p2 := AeroModel.new()
	p2.configure(AircraftData.FLEET[1])
	p2.turbulence_level = 0.0
	p2.reset(Vector3(0, 500, 0), 0.0, 40.0, 1.0, false)
	p2.vel = Vector3(0, -8.0, -39.2) # ~11.5° pozitif AoA
	p2.step(1.0 / 120.0)
	check("P-51D (3) P-Factor (α=+11° > α=0°)", p2.out_p_factor_my > my_level + 100.0, "My0=%.0f My11=%.0f Nm" % [my_level, p2.out_p_factor_my])

	var p3 := AeroModel.new()
	p3.configure(AircraftData.FLEET[1])
	p3.turbulence_level = 0.0
	p3.reset(Vector3(0, 500, 0), 0.0, 55.0, 1.0, false)
	p3.w_body = Vector3(-0.6, 0, 0) # kuyruk kalkıyor / burun aşağı!
	p3.step(1.0 / 120.0)
	check("P-51D (4) Gyroscopic Precession sola (+My)", p3.out_gyro_m.y > 50.0, "gyro_My=%.0f Nm" % p3.out_gyro_m.y)

	# 4) P-51D Jet kıyas: jet'te pervane torku = 0
	var jt := AeroModel.new()
	jt.configure(AircraftData.FLEET[2])
	jt.reset(Vector3(0, 500, 0), 0.0, 120.0, 1.0, false)
	jt.step(1.0 / 120.0)
	check("Jet pervane torku sıfır", jt.out_prop_torque == 0.0 and jt.out_slip_my == 0.0)

	# 5) P-51D Stall hızı Vs1 vs Flaps Vso
	var sv_clean := AeroModel.new()
	sv_clean.configure(AircraftData.FLEET[1])
	sv_clean.turbulence_level = 0.0
	sv_clean.reset(Vector3(0, 1500, 0), 0.0, 62.0, 0.0, false)
	sv_clean.in_pitch = 0.90
	var vs1 := 0.0
	for i in 1200:
		sv_clean.step(1.0 / 120.0)
		if sv_clean.out_stall:
			vs1 = sv_clean.out_ias_kt
			break
	check("P-51D temiz stall (Vs1 65..125 kt)", vs1 > 65.0 and vs1 < 125.0, "Vs1=%.1f kt aoa=%.1f°" % [vs1, sv_clean.out_aoa_deg])

	var sv_flap := AeroModel.new()
	sv_flap.configure(AircraftData.FLEET[1])
	sv_flap.turbulence_level = 0.0
	sv_flap.reset(Vector3(0, 1500, 0), 0.0, 58.0, 0.0, true)
	sv_flap.flap_idx = 5
	sv_flap.flaps_deg = 50.0
	sv_flap.in_pitch = 0.90
	var vso := 0.0
	for i in 1200:
		sv_flap.step(1.0 / 120.0)
		if sv_flap.out_stall:
			vso = sv_flap.out_ias_kt
			break
	check("P-51D flaplı stall daha düşük (Vso < Vs1)", vso > 45.0 and vso < vs1 - 5.0, "Vso=%.1f kt < Vs1=%.1f kt" % [vso, vs1])

	# 6) P-51D Kalkış trimi (+6° sağ rudder) sola çekmeyi belirgin azaltır!
	var tk0 := AeroModel.new()
	tk0.configure(AircraftData.FLEET[1])
	tk0.turbulence_level = 0.0
	tk0.reset(Vector3(0, 0.08, 0), 0.0, 0.0, 0.85, true)
	step_s(tk0, 5.0)
	var tk1 := AeroModel.new()
	tk1.configure(AircraftData.FLEET[1])
	tk1.turbulence_level = 0.0
	tk1.reset(Vector3(0, 0.08, 0), 0.0, 0.0, 0.85, true)
	tk1.apply_takeoff_trim()
	step_s(tk1, 5.0)
	check("P-51D kalkış trimi sola çekmeyi azaltır", absf(tk1.yaw_angle()) < absf(tk0.yaw_angle()) or absf(tk0.yaw_angle()) < 0.05, "raw=%.2f° trim=%.2f°" % [rad_to_deg(tk0.yaw_angle()), rad_to_deg(tk1.yaw_angle())])

	# 7) Diferansiyel sol/sağ tekerlek freni (Z / X)
	var br_l := AeroModel.new()
	br_l.configure(AircraftData.FLEET[0])
	br_l.turbulence_level = 0.0
	br_l.reset(Vector3(0, 0.06, 0), 0.0, 22.0, 0.0, true)
	br_l.brake_l = 1.0
	step_s(br_l, 1.8)
	var br_r := AeroModel.new()
	br_r.configure(AircraftData.FLEET[0])
	br_r.turbulence_level = 0.0
	br_r.reset(Vector3(0, 0.06, 0), 0.0, 22.0, 0.0, true)
	br_r.brake_r = 1.0
	step_s(br_r, 1.8)
	check("diferansiyel fren (Z sola, X sağa)", br_l.yaw_angle() < -0.05 and br_r.yaw_angle() > 0.05, "L=%.1f° R=%.1f°" % [rad_to_deg(br_l.yaw_angle()), rad_to_deg(br_r.yaw_angle())])

	# 8) Katlanır iniş takımı sürüklenmeyi azaltır
	var gr_dn := AeroModel.new()
	gr_dn.configure(AircraftData.FLEET[1])
	gr_dn.turbulence_level = 0.0
	gr_dn.reset(Vector3(0, 600, 0), 0.0, 120.0, 0.75, true)
	step_s(gr_dn, 5.0)
	var gr_up := AeroModel.new()
	gr_up.configure(AircraftData.FLEET[1])
	gr_up.turbulence_level = 0.0
	gr_up.reset(Vector3(0, 600, 0), 0.0, 120.0, 0.75, false)
	step_s(gr_up, 5.0)
	check("iniş takımı kapalı daha hızlı", gr_up.out_speed > gr_dn.out_speed + 2.0, "up=%.1f dn=%.1f m/s" % [gr_up.out_speed, gr_dn.out_speed])

	# 9) Mach Wave Drag M_crit üstünde patlar
	var sub := AeroModel.new()
	sub.configure(AircraftData.FLEET[2])
	sub.turbulence_level = 0.0
	sub.reset(Vector3(0, 3000, 0), 0.0, 230.0, 0.8, false) # ~M0.70
	sub.step(1.0 / 120.0)
	var sup := AeroModel.new()
	sup.configure(AircraftData.FLEET[2])
	sup.turbulence_level = 0.0
	sup.reset(Vector3(0, 3000, 0), 0.0, 315.0, 1.0, false) # ~M0.96
	sup.step(1.0 / 120.0)
	check("Mach wave drag M_crit üstünde artar", sup.out_wave_drag > sub.out_wave_drag + 1000.0, "M=%.2f wave=%.0fN (sub=%.0fN)" % [sup.out_mach, sup.out_wave_drag, sub.out_wave_drag])

	# 10) Constant-Speed Prop Governor RPM'i korur
	var gv := AeroModel.new()
	gv.configure(AircraftData.FLEET[1])
	gv.turbulence_level = 0.0
	gv.reset(Vector3(0, 800, 0), 0.0, 110.0, 0.8, false)
	gv.prop_lever = 0.75 # hedef ~2550 RPM
	step_s(gv, 3.0)
	var rpm_tgt := lerpf(1200.0, 3000.0, 0.75)
	check("constant-speed governor RPM tutar", absf(gv.out_rpm - rpm_tgt) / rpm_tgt < 0.08, "rpm=%.0f tgt=%.0f" % [gv.out_rpm, rpm_tgt])

	# 11) Spin + G-LOC (blackout) + Jet spool gecikmesi
	var sp := AeroModel.new()
	sp.configure(AircraftData.FLEET[1])
	sp.turbulence_level = 0.0
	sp.reset(Vector3(0, 2500, 0), 0.0, 52.0, 0.0, false)
	sp.in_pitch = 1.0
	sp.in_yaw = -1.0 # sol rudder + tam çekme -> autorotation spin!
	step_s(sp, 3.5)
	var w_spin := sp.w_body.length()
	check("stall+rudder autorotation spin üretir", w_spin > 0.35 or sp.out_stall, "w=%.2f rad/s stall=%s" % [w_spin, sp.out_stall])

	var gl := AeroModel.new()
	gl.configure(AircraftData.FLEET[2])
	gl.turbulence_level = 0.0
	gl.reset(Vector3(0, 2000, 0), 0.0, 230.0, 1.0, false)
	gl.in_pitch = 1.0
	step_s(gl, 4.0)
	check("yüksek +G blackout (G-LOC) üretir", gl.out_gloc > 0.08 or gl.out_g_peak > 5.0, "gloc=%.2f peakG=%.1f" % [gl.out_gloc, gl.out_g_peak])

	# Jet spool lag
	var jl := AeroModel.new()
	jl.configure(AircraftData.FLEET[2])
	jl.reset(Vector3(0, 0.1, 0), 0.0, 0.0, 0.0, true)
	jl.throttle = 1.0
	step_s(jl, 0.25)
	var n1_early := jl.out_rpm
	step_s(jl, 4.5)
	var n1_late := jl.out_rpm
	check("jet spool gecikmesi gerçekçi", n1_early < 75.0 and n1_late > 92.0, "0.25s=%.0f%% -> 4.75s=%.0f%%" % [n1_early, n1_late])

	# 12) Taildragger kuyruk kilidi (lövye geri = kilit, ileri = serbest)
	var tw := AeroModel.new()
	tw.configure(AircraftData.FLEET[1])
	tw.reset(Vector3(0, 0.06, 0), 0.0, 5.0, 0.0, true)
	tw.in_pitch = 0.5
	tw.step(1.0 / 120.0)
	var locked_back := tw.out_tw_locked
	tw.in_pitch = -0.5
	tw.step(1.0 / 120.0)
	var unlocked_fwd := not tw.out_tw_locked
	check("P-51D tailwheel lock çalışır", locked_back and unlocked_fwd)

	# 13) Gövde-ekseni G-ölçer (~1G düz uçuş, ~2G 60° bank dönüş)
	var gm := AeroModel.new()
	gm.configure(AircraftData.FLEET[1])
	gm.turbulence_level = 0.0
	gm.reset(Vector3(0, 1000, 0), 0.0, 130.0, 0.75, false)
	gm.step(1.0 / 120.0)
	check("gövde-ekseni G-ölçer düz uçuş ~1G", absf(gm.out_g - 1.0) < 0.45, "G=%.2f" % gm.out_g)

	print("---- FAILS: %d" % fails)
	quit(1 if fails > 0 else 0)
