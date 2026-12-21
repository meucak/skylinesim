extends SceneTree
## SkylineSim v3.0 — Tam Kademeli PID Otopilot & Open-Source Avionics UI Testi.

var fails := 0

func ok(name_: String, cond: bool, info := "") -> void:
	print(("PASS  " if cond else "FAIL  ") + name_ + "  " + info)
	if not cond:
		fails += 1

func _init() -> void:
	call_deferred("_run")

func _step_loop(fm: JSBSimClient, ap: Autopilot, w: WorldBuilder, fp: FlightPlan, secs: float) -> void:
	var dt := 1.0 / 60.0
	var steps := int(secs / dt)
	for _i in steps:
		var o := ap.step(fm, w, fp, dt, 0.0, 0.0)
		if bool(o.get("override", false)):
			fm.in_pitch = float(o["pitch"])
			fm.in_roll = float(o["roll"])
			fm.in_yaw = float(o["yaw"])
			fm.throttle = float(o["throttle"])
		fm.step(dt)

func _run() -> void:
	# 1) B612 fontları yükleniyor mu?
	ok("B612 UI & Mono fonts loaded", AvionicsTheme.font_ui() != null and AvionicsTheme.font_mono_bold() != null)

	var w := WorldBuilder.new()
	root.add_child(w)
	var fp := FlightPlan.new()
	fp.load_preset(w, "ist_esk")

	var fm := JSBSimClient.new()
	fm._enable_native_pfm()
	root.add_child(fm)
	await process_frame

	# 2) HDG + ALT + A/T testi (Cessna 172P)
	var ap := Autopilot.new()
	fm.configure(AircraftData.FLEET[0]) # cessna_172
	fm.reset(Vector3(0, 1200.0, 0), 0.0, 56.0, 0.65, false)
	ap.engage(fm)
	ap.set_at(true, fm)
	ap.target_ias_kt = 110.0
	ap.set_lat_mode(Autopilot.LatMode.HDG, fm)
	ap.target_hdg_deg = 45.0
	ap.set_vert_mode(Autopilot.VertMode.ALT, fm)
	ap.target_alt_ft = 4200.0
	_step_loop(fm, ap, w, fp, 18.0)
	var hdg_err := absf(wrapf(fm.heading_deg() - 45.0, -180.0, 180.0))
	var alt_err := absf(fm.pos.y * Autopilot.M_TO_FT - 4200.0)
	ok("C172 HDG 045° capture", hdg_err < 12.0, "hdg=%.1f err=%.1f" % [fm.heading_deg(), hdg_err])
	ok("C172 ALT 4200ft hold", alt_err < 260.0, "alt=%.0fft err=%.0f" % [fm.pos.y * Autopilot.M_TO_FT, alt_err])

	# 3) VS -> yumuşak ALTS capture testi (F-16C)
	fm.configure(AircraftData.FLEET[5]) # f16_falcon
	fm.reset(Vector3(0, 1000.0, 0), 0.0, 145.0, 0.60, false)
	ap.engage(fm)
	ap.set_at(true, fm)
	ap.target_ias_kt = 280.0
	ap.target_alt_ft = 3800.0
	ap.set_vert_mode(Autopilot.VertMode.VS, fm)
	ap.target_vs_fpm = 1800.0
	_step_loop(fm, ap, w, fp, 14.0)
	ok("F-16 VS climb & ALTS capture", fm.pos.y * Autopilot.M_TO_FT > 3500.0 and ap.vert_mode == Autopilot.VertMode.ALT, "alt=%.0fft mode=%s" % [fm.pos.y * Autopilot.M_TO_FT, ap.vert_label()])

	# 4) LNAV GPS rota takibi (Airbus A320neo)
	fm.configure(AircraftData.FLEET[13]) # airbus_a320
	fm.reset(Vector3(0, 1200.0, 0), -deg_to_rad(90.0), 130.0, 0.55, false)
	fp.reset_progress()
	fp.active_idx = 1 # İZMİT KRF bacağı
	ap.engage(fm)
	ap.set_lat_mode(Autopilot.LatMode.LNAV, fm)
	ap.set_vert_mode(Autopilot.VertMode.ALT, fm)
	ap.target_alt_ft = 4000.0
	_step_loop(fm, ap, w, fp, 8.0)
	ok("A320 LNAV steers toward waypoint", ap.engaged and absf(ap.fd_bank_cmd_deg) <= 25.1, "bank_cmd=%.1f xte=%.0fm" % [ap.fd_bank_cmd_deg, ap.active_xte_m])

	# 5) APR / ILS LTFJ 06L yakalama testi
	var ltfj_info := w.get_spawn_info(0)
	var hdg_r := deg_to_rad(60.0)
	var fwd := Vector2(sin(hdg_r), -cos(hdg_r))
	var app_p2 := Vector2(0, 0) - fwd * 9000.0
	fm.reset(Vector3(app_p2.x, 93.0 + 15.0 + 7520.0 * tan(deg_to_rad(3.0)), app_p2.y), -hdg_r, 80.0, 0.55, true)
	ap.ils_idx = 0
	ap.engage(fm)
	ap.apr_armed = true
	ap.step(fm, w, fp, 1.0 / 60.0, 0.0, 0.0)
	ok("APR/ILS LTFJ 06L captures LOC & GS", ap.lat_mode == Autopilot.LatMode.LOC and ap.vert_mode == Autopilot.VertMode.GS, "loc=%.2f gs=%.2f" % [ap.active_loc_dots, ap.active_gs_dots])

	# 6) Pilot lövye sert basınca otomatik AP Disconnect!
	var disc_fired := {"ok": false}
	ap.disconnected.connect(func(_r): disc_fired["ok"] = true)
	ap.step(fm, w, fp, 1.0 / 60.0, 0.80, 0.0)
	ok("Pilot override auto-disconnects AP", not ap.engaged and disc_fired["ok"] and ap.disconnect_warn_t > 0.0)

	# 7) AutopilotPanel UI instantiation
	var pnl := AutopilotPanel.new()
	root.add_child(pnl)
	await process_frame
	pnl.setup(ap, fm, fp)
	pnl.visible = true
	pnl.refresh_live()
	ok("AutopilotPanel FMA + MCP builds cleanly", pnl._fma != null and pnl._mcp_wrap != null)
	pnl.queue_free()

	fm.queue_free()
	w.queue_free()
	await process_frame

	print("---- AUTOPILOT FAILS: %d" % fails)
	quit(0 if fails == 0 else 1)
