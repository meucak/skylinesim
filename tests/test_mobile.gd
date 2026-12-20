extends SceneTree
## Mobile smoke test: headless Godot verification for dual-backend FDM, TouchControls, AppUpdater, MenuUI.

var fails := 0

func ok(name_: String, cond: bool, info := "") -> void:
	print(("PASS  " if cond else "FAIL  ") + name_ + "  " + info)
	if not cond:
		fails += 1

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	# 1) JSBSimClient fallback -> PFM 240Hz
	var fm := JSBSimClient.new()
	root.add_child(fm)
	await process_frame
	ok("Fallback backend == PFM 240Hz", fm.use_native_pfm and fm.backend_name == "PFM 240Hz", fm.backend_name)

	# 2) All 12 aircraft via JSBSimClient PFM path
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
		ok("JSBSimClient PFM: " + str(s["id"]), good, "ias=%.0fkt ail=%.2f sb=%.2f" % [fm.out_ias_kt, fm.out_ail_l_rad, fm.out_sb_pos])

	# 3) TouchControls multi-touch + layout
	var tc := TouchControls.new()
	root.add_child(tc)
	await process_frame
	tc.set_active(true)
	tc.throttle_val = 0.42
	ok("TouchControls active & layout", tc.active and tc._thr_rect.size.x >= 48.0 and tc._stick_rad >= 60.0, "thr_w=%.0f stick_r=%.0f" % [tc._thr_rect.size.x, tc._stick_rad])

	# 4) AppUpdater
	var up := AppUpdater.new()
	root.add_child(up)
	await process_frame
	up.open_and_check()
	ok("AppUpdater opens cleanly", up.visible)

	# 5) MenuUI
	var mu := MenuUI.new()
	root.add_child(mu)
	await process_frame
	var fired := {"u": false}
	mu.update_requested.connect(func(): fired["u"] = true)
	mu._btn_update.emit_signal("pressed")
	ok("MenuUI GÜNCELLE button emits signal", fired["u"])

	# 6) Main scene loads cleanly
	var main_ps: PackedScene = load("res://scenes/main.tscn")
	ok("Main scene loads", main_ps != null)
	if main_ps != null:
		var m = main_ps.instantiate()
		root.add_child(m)
		await process_frame
		ok("Main scene has touch & updater", m.touch != null and m.updater != null)

	# 7) Generate Android 192x192 PNG icon from skylinesim.svg
	var svg := FileAccess.get_file_as_string("res://skylinesim.svg")
	var img := Image.new()
	if img.load_svg_from_string(svg, 1.5) == OK:
		img.save_png("res://assets/icon_192.png")
		ok("Android icon generated", img.get_width() == 192 and img.get_height() == 192, "%dx%d" % [img.get_width(), img.get_height()])
	else:
		ok("Android icon generated", false)

	print("---- MOBILE FAILS: %d" % fails)
	quit(0 if fails == 0 else 1)
