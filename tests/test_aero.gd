extends SceneTree
## Headless Mini-BET aerodinamik doğrulama testleri: godot --headless --path . -s tests/test_aero.gd

var fails := 0

func check(name: String, ok: bool, info := "") -> void:
	print(("PASS  " if ok else "FAIL  ") + name + "  " + info)
	if not ok:
		fails += 1

func step_s(m: AeroModel, secs: float) -> void:
	for i in int(secs * 120):
		m.step(1.0 / 120.0)

func _init() -> void:
	# 1) 5 uçak stabil seyir
	check("filo 5 uçak", AircraftData.FLEET.size() == 5)
	for s in AircraftData.FLEET:
		var m := AeroModel.new()
		m.configure(s)
		m.reset(Vector3(0, 300, 0), 0.0, float(s["v_ref"]) * 0.90, 0.72)
		step_s(m, 6.0)
		var ok := not m.crashed and not is_nan(m.pos.y) and not is_nan(m.out_speed) and m.out_speed > 20.0 and m.pos.y > 220.0
		check("stabil seyir: " + str(s["id"]), ok, "spd=%.1f alt=%.1f aoa=%.1f° g=%.2f" % [m.out_speed, m.pos.y, m.out_aoa_deg, m.out_g])

	# 2) Statik boylamasına kararlılık (dCm/dα < 0)
	var st0 := AeroModel.new()
	st0.configure(AircraftData.FLEET[1]) # P-51
	st0.mode = AeroModel.Mode.SIM
	st0.reset(Vector3(0, 300, 0), 0.0, 90.0, 0.0)
	st0.vel = Vector3(0, 0, -90.0)
	st0.step(1.0 / 120.0)
	var m_level := st0.diag_torque.x
	st0.vel = Vector3(0, -10.0, -89.4) # AoA pozitif (~6.4° burun yukarı hava akışı)
	st0.step(1.0 / 120.0)
	var m_noseup := st0.diag_torque.x
	check("statik kararlılık dCm/dα < 0 (P-51)", m_noseup < m_level - 100.0, "level=%.0f noseup=%.0f Nm" % [m_level, m_noseup])

	# 3) Doğal roll damping (sağa dönerken +Z sol yatış direnç torku)
	var rd := AeroModel.new()
	rd.configure(AircraftData.FLEET[1])
	rd.mode = AeroModel.Mode.SIM
	rd.reset(Vector3(0, 300, 0), 0.0, 90.0, 0.0)
	rd.w_body = Vector3(0, 0, -1.5) # sağa dönüyor
	rd.step(1.0 / 120.0)
	check("doğal roll damping", rd.diag_torque.z > 500.0, "Mz=%.0f Nm" % rd.diag_torque.z)

	# 4) Doğal Adverse Yaw (sağ aileron -> sol kanat ekstra sürüklenme -> anlık sol yaw +My)
	var ay := AeroModel.new()
	ay.configure(AircraftData.FLEET[0]) # geniş kanatlı Cessna'da çok belirgin!
	ay.mode = AeroModel.Mode.SIM
	ay.reset(Vector3(0, 300, 0), 0.0, 48.0, 0.0)
	ay.in_roll = 1.0
	ay.vel = Vector3(0, -5.0, -48.0) # pozitif AoA altında
	step_s(ay, 0.12)
	check("doğal adverse yaw (+My)", ay.diag_torque.y > 0.0, "My=%.1f Nm (ail_surf=%.2f)" % [ay.diag_torque.y, ay._surf_ail])

	# 5) P-51 pervane torku & spiraling slipstream (kalkışta sola çekme!) vs Jet = 0
	var p51 := AeroModel.new()
	p51.configure(AircraftData.FLEET[1])
	p51.mode = AeroModel.Mode.SIM
	p51.reset(Vector3(0, 300, 0), 0.0, 22.0, 1.0)
	p51.step(1.0 / 120.0)
	var jet0 := AeroModel.new()
	jet0.configure(AircraftData.FLEET[2])
	jet0.mode = AeroModel.Mode.SIM
	jet0.reset(Vector3(0, 300, 0), 0.0, 22.0, 1.0)
	jet0.step(1.0 / 120.0)
	check("P-51 pervane torku sola yatırır (+tq)", p51.out_prop_torque > 1000.0 and jet0.out_prop_torque == 0.0, "P51=%.0f Nm Jet=%.0f Nm" % [p51.out_prop_torque, jet0.out_prop_torque])
	check("P-51 propwash burnu sola çeker (+My)", p51.diag_torque.y > 50.0, "My=%.0f Nm" % p51.diag_torque.y)

	# 6) Ground Effect yastığı
	var ge_lo := AeroModel.new()
	ge_lo.configure(AircraftData.FLEET[0])
	ge_lo.reset(Vector3(0, 2.0, 0), 0.0, 45.0, 0.5)
	ge_lo.step(1.0 / 120.0)
	var ge_hi := AeroModel.new()
	ge_hi.configure(AircraftData.FLEET[0])
	ge_hi.reset(Vector3(0, 100.0, 0), 0.0, 45.0, 0.5)
	ge_hi.step(1.0 / 120.0)
	check("ground effect lift artırır", ge_lo.out_ige > 1.08 and ge_hi.out_ige == 1.0 and ge_lo.out_lift > ge_hi.out_lift, "ige=%.2f lo=%.0f hi=%.0f" % [ge_lo.out_ige, ge_lo.out_lift, ge_hi.out_lift])

	# 7) Yüksek AoA stall + wing drop tespiti
	var stl := AeroModel.new()
	stl.configure(AircraftData.FLEET[1])
	stl.mode = AeroModel.Mode.SIM
	stl.reset(Vector3(0, 400, 0), 0.0, 48.0, 0.2)
	stl.in_pitch = 1.0
	step_s(stl, 1.8)
	var saw_stall := stl.out_stall or absf(stl.out_aoa_deg) > 14.0
	check("yüksek AoA stall gerçekleşir", saw_stall, "aoa=%.1f° stall=%s asym=%.1f" % [stl.out_aoa_deg, stl.out_stall, stl.out_stall_asym])

	# 8) Jet afterburner prop'tan çok hızlı
	var j := AeroModel.new()
	j.configure(AircraftData.FLEET[2])
	j.reset(Vector3(0, 400, 0), 0.0, 140.0, 1.0)
	j.boost = true
	step_s(j, 10.0)
	var p := AeroModel.new()
	p.configure(AircraftData.FLEET[0])
	p.reset(Vector3(0, 400, 0), 0.0, 50.0, 1.0)
	step_s(p, 10.0)
	check("jet afterburner prop'tan çok hızlı", j.out_speed > p.out_speed * 2.1, "jet=%.0f vs prop=%.0f" % [j.out_speed, p.out_speed])

	# 9) Cessna pistten kalkış
	var c := AeroModel.new()
	c.configure(AircraftData.FLEET[0])
	c.reset(Vector3(0, 0, 0), 0.0, 0.0, 1.0)
	c.flaps = 0.5
	step_s(c, 10.0)
	c.in_pitch = 0.45
	step_s(c, 7.0)
	check("pistte hızlanıp havalanır (Cessna)", c.pos.y > 6.0 and not c.crashed, "alt=%.1f spd=%.1f" % [c.pos.y, c.out_speed])

	# 10) Flap & Fren & Weathervane
	var f0 := AeroModel.new()
	f0.configure(AircraftData.FLEET[0])
	f0.reset(Vector3(0, 200, 0), 0.0, 32.0, 0.5)
	f0.step(1.0 / 120.0)
	var f1 := AeroModel.new()
	f1.configure(AircraftData.FLEET[0])
	f1.reset(Vector3(0, 200, 0), 0.0, 32.0, 0.5)
	f1.flaps = 1.0
	f1.step(1.0 / 120.0)
	check("flap lift artırır", f1.out_lift > f0.out_lift * 1.25, "%.0f > %.0f" % [f1.out_lift, f0.out_lift])

	var b0 := AeroModel.new()
	b0.configure(AircraftData.FLEET[0])
	b0.reset(Vector3(0, 0, 0), 0.0, 45.0, 0.0)
	step_s(b0, 4.0)
	var b1 := AeroModel.new()
	b1.configure(AircraftData.FLEET[0])
	b1.reset(Vector3(0, 0, 0), 0.0, 45.0, 0.0)
	b1.airbrake = true
	step_s(b1, 4.0)
	check("fren pistte yavaşlatır", b1.out_speed < b0.out_speed - 10.0, "%.1f vs %.1f" % [b1.out_speed, b0.out_speed])

	var w := AeroModel.new()
	w.configure(AircraftData.FLEET[0])
	w.mode = AeroModel.Mode.SIM
	w.reset(Vector3(0, 250, 0), 0.0, 50.0, 0.6)
	w.wind = Vector3(-12.0, 0, 0)
	step_s(w, 1.5)
	check("yan rüzgar weathervane", absf(w.out_beta_deg) > 0.5 or absf(w.yaw_angle()) > 0.02, "beta=%.1f° yaw=%.1f°" % [w.out_beta_deg, rad_to_deg(w.yaw_angle())])

	# 11) P-51 taildragger yerde burun yukarı oturur
	var td := AeroModel.new()
	td.configure(AircraftData.FLEET[1])
	td.reset(Vector3(0, 0.1, 0), 0.0, 0.0, 0.0)
	step_s(td, 3.0)
	check("P-51 taildragger yerde burun yukarı", rad_to_deg(td.pitch_angle()) > 2.0 and not td.crashed, "pitch=%.1f° y=%.2f" % [rad_to_deg(td.pitch_angle()), td.pos.y])

	# 12) Tüm GLB modelleri + sert çarpma
	for s in AircraftData.FLEET:
		check("glb yüklenir: " + str(s["id"]), load(str(s["model"])) != null)

	var cr := AeroModel.new()
	cr.configure(AircraftData.FLEET[0])
	cr.reset(Vector3(0, 10, 0), 0.0, 5.0, 0.0)
	cr.vel = Vector3(0, -25.0, 0)
	step_s(cr, 2.0)
	check("sert çarpma kaza algılanır", cr.crashed)

	print("---- FAILS: %d" % fails)
	quit(1 if fails > 0 else 0)
