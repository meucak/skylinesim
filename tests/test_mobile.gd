extends SceneTree
## SkylineSim v2.0 tam regresyon testi (headless Godot):
## 16 uçak PFM 240Hz + 16 3B kokpit + SettingsStore + TouchControls ölçekleme +
## AeroAudio gerçek ses + FlightPlan/FlightMap uydu + Main sahne entegrasyonu.

var fails := 0

func ok(name_: String, cond: bool, info := "") -> void:
	print(("PASS  " if cond else "FAIL  ") + name_ + "  " + info)
	if not cond:
		fails += 1

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	# 1) Native PFM 240Hz yolu (toshi'de .venv JSBSim olsa bile açıkça test edilir)
	var fm := JSBSimClient.new()
	fm._enable_native_pfm()
	root.add_child(fm)
	await process_frame
	ok("PFM backend active", fm.use_native_pfm and fm.backend_name == "PFM 240Hz", fm.backend_name)
	ok("Fleet size == 16", AircraftData.FLEET.size() == 16, str(AircraftData.FLEET.size()))

	# 2) Tüm 16 uçak PFM stabilitesi + kontrol yüzeyi + hız freni
	for i in AircraftData.FLEET.size():
		var s: Dictionary = AircraftData.FLEET[i]
		fm.configure(s)
		fm.reset(Vector3(0, 800, 0), 0.0, float(s["v_ref"]) * 0.92, 0.72, false)
		fm.in_roll = 0.25
		fm.in_pitch = 0.1
		fm.speedbrake = true
		for k in 24:
			fm.step(1.0 / 120.0)
		var good := (not is_nan(fm.pos.y)) and (not is_nan(fm.out_ias_kt)) and fm.out_ias_kt > 40.0 and absf(fm.out_ail_l_rad) > 0.01 and fm.out_sb_pos > 0.1
		ok("PFM: " + str(s["id"]), good, "ias=%.0fkt ail=%.2f sb=%.2f" % [fm.out_ias_kt, fm.out_ail_l_rad, fm.out_sb_pos])

	# 3) Tüm 16 uçakta 3B Kokpit & animasyon
	var rig := AircraftRig.new()
	root.add_child(rig)
	var cockpit_ok := 0
	for s in AircraftData.FLEET:
		fm.configure(s)
		fm.in_pitch = 0.4
		fm.in_roll = 0.3
		fm.throttle = 0.8
		rig.load_aircraft(s)
		rig.set_cockpit_hidden(true)
		rig.update_cockpit(fm, 0.016)
		if rig.cockpit_root != null and rig.cockpit_root.visible and rig.cockpit_root.stick_pv != null and rig.cockpit_root.throttle_pvs.size() >= 1:
			cockpit_ok += 1
	ok("All 16 3D cockpits build & animate", cockpit_ok == 16, "%d/16" % cockpit_ok)
	rig.queue_free()

	# 4) SettingsStore kaydet/yükle/sıfırla + TouchControls boyut ölçekleme + sol el modu
	var tmp_cfg := "user://test_settings_tmp.cfg"
	var cfg := SettingsStore.new(tmp_cfg)
	cfg.stick_scale = 1.45
	cfg.ui_scale = 1.25
	cfg.left_handed = true
	cfg.floating_stick = true
	cfg.save_cfg()
	var cfg2 := SettingsStore.new(tmp_cfg)
	ok("SettingsStore persist", absf(cfg2.stick_scale - 1.45) < 0.01 and cfg2.left_handed and cfg2.floating_stick)

	var tc := TouchControls.new()
	root.add_child(tc)
	await process_frame
	tc.set_active(true)
	cfg2.stick_scale = 0.65
	cfg2.left_handed = false
	tc.apply_settings(cfg2)
	var r_small := tc._stick_rad
	cfg2.stick_scale = 1.65
	cfg2.left_handed = true
	tc.apply_settings(cfg2)
	var r_big := tc._stick_rad
	ok("TouchControls resize & left-handed", r_big > r_small * 1.6 and tc.left_handed and tc._stick_rest_center.x < tc._thr_rect.position.x, "small=%.0f big=%.0f" % [r_small, r_big])
	if FileAccess.file_exists(tmp_cfg):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_cfg))
	tc.queue_free()

	# 5) Gerçek ses motoru + kokpit alçak-geçiren filtre
	var aud := AeroAudio.new()
	root.add_child(aud)
	await process_frame
	aud.set_profile("fighter_jet")
	aud.in_cockpit = true
	aud.active = true
	aud._process(0.016)
	var bidx := AudioServer.get_bus_index("Aircraft")
	ok("AeroAudio real OGG & cockpit LPF", aud.loaded_count() >= 13 and bidx != -1 and AudioServer.is_bus_effect_enabled(bidx, 0), "streams=%d" % aud.loaded_count())
	aud.queue_free()

	# 6) Uydu harita & Uçuş Planı (Mercator round-trip + sıralı WP geçişi)
	var w := WorldBuilder.new()
	root.add_child(w)
	var fp := FlightPlan.new()
	fp.load_preset(w, "ist_esk")
	var p_ltfj := w.ll_to_xz(29.3092, 40.8986)
	var uv := w.xz_to_sat_uv(p_ltfj.x, p_ltfj.y)
	var back := w.sat_uv_to_xz(uv.x, uv.y)
	var err_m := p_ltfj.distance_to(back)
	var cap := fp.update_progress(Vector3(p_ltfj.x, 300.0, p_ltfj.y))
	var fmap := FlightMap.new()
	root.add_child(fmap)
	await process_frame
	fmap.setup(w, null, fp)
	ok("FlightPlan & FlightMap satellite", fmap.has_base_texture() and fmap._patches.size() == 2 and err_m < 10.0 and cap and fp.active_idx == 1, "err=%.2fm nm=%.1f" % [err_m, fp.get_total_distance_nm()])
	fmap.queue_free()
	w.queue_free()

	# 7) AppUpdater & MenuUI
	var up := AppUpdater.new()
	root.add_child(up)
	await process_frame
	up.open_and_check()
	ok("AppUpdater opens cleanly", up.visible)
	up.queue_free()

	var mu := MenuUI.new()
	root.add_child(mu)
	await process_frame
	var fired := {"u": false, "s": false}
	mu.update_requested.connect(func(): fired["u"] = true)
	mu.settings_requested.connect(func(): fired["s"] = true)
	mu._btn_update.emit_signal("pressed")
	mu._btn_settings.emit_signal("pressed")
	ok("MenuUI update & settings signals", fired["u"] and fired["s"])
	mu.queue_free()

	# UDP port çakışmasını önlemek için test fm'i temizle
	fm.queue_free()
	await process_frame

	# 8) Main sahne tam entegrasyon
	var main_ps: PackedScene = load("res://scenes/main.tscn")
	ok("Main scene loads", main_ps != null)
	if main_ps != null:
		var m = main_ps.instantiate()
		root.add_child(m)
		await process_frame
		ok("Main scene v2.0 nodes present",
			m.touch != null and m.updater != null and m.settings_layer != null and
			m.crash_layer != null and m.flight_map != null and m.flight_plan != null)
		m.queue_free()
		await process_frame

	print("---- MOBILE FAILS: %d" % fails)
	quit(0 if fails == 0 else 1)
