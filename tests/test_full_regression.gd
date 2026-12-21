extends SceneTree
## SkylineSim v3.0.2 tam regresyon testi:
## - 1280x720 ve 1366x768 HUD/FMA/minimap/rec_badge/warn_lbl/MCP sınır ve çakışma testleri
## - MCP başlangıçta kapalı & odak çalmıyor (FOCUS_NONE)
## - f22_raptor & c130_hercules gerçek JSBSim uçuş başlatma + kayıt alma (CSV >= 2 satır)
## - Alt+A AP toggle (trim_ail değişmeden!)
## - LTFJ/LTBY/LTBI 3B arazi üçgenlerinin pist yüzeyinin >5m altında kaldığı kontrolü

var fails := 0

func ok(name_: String, cond: bool, info := "") -> void:
	print(("PASS  " if cond else "FAIL  ") + name_ + "  " + info)
	if not cond:
		fails += 1

func _inside_vp(r: Rect2, vp: Vector2) -> bool:
	return r.position.x >= -0.5 and r.position.y >= -0.5 and r.end.x <= vp.x + 0.5 and r.end.y <= vp.y + 0.5

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var ps := load("res://scenes/main.tscn") as PackedScene
	ok("Main scene loads", ps != null)
	if ps == null:
		quit(1)
		return
	var m = ps.instantiate()
	root.add_child(m)
	await process_frame
	await process_frame

	var f22_idx := -1
	var c130_idx := -1
	for i in AircraftData.FLEET.size():
		var aid := str(AircraftData.FLEET[i]["id"])
		if aid == "f22_raptor":
			f22_idx = i
		elif aid == "c130_hercules":
			c130_idx = i
	ok("Found f22_raptor & c130_hercules", f22_idx >= 0 and c130_idx >= 0)

	# 1) Launch f22_raptor in air via real backend
	m._on_launch(f22_idx, 1, 0, 0, 0)
	await process_frame
	await process_frame
	ok("f22 launches cleanly (no crash)", not m.fm.crashed and not m.fm.out_on_ground, "backend=%s ias=%.0fkt" % [m.fm.backend_name, m.fm.out_ias_kt])

	# Verify MCP default closed & FOCUS_NONE on all MCP buttons
	ok("MCP default closed", m.ap_panel.panel_open == false and m.ap_panel._mcp_wrap.visible == false)
	var focus_ok: bool = (
		m.ap_panel._btn_ap.focus_mode == Control.FOCUS_NONE
		and m.ap_panel._btn_toggle.focus_mode == Control.FOCUS_NONE
		and m.ap_panel._btn_hdg.focus_mode == Control.FOCUS_NONE
		and m.ap_panel._btn_disc.focus_mode == Control.FOCUS_NONE
	)
	ok("MCP buttons FOCUS_NONE", focus_ok)

	# 2) Recording creates real CSV with >=2 lines & visible rec_badge
	var rec_started: bool = m.recorder.toggle(str(m.fm.spec["jsbsim_id"]))
	ok("Recorder toggle ON", rec_started and m.recorder.recording)
	m.recorder.record_step(m.fm, 1.0 / 60.0)
	m.recorder.record_step(m.fm, 1.0 / 60.0)
	m.hud.mcp_open = m.ap_panel.panel_open
	m.hud.refresh(0.016)
	await process_frame
	var test_csv: String = m.recorder.last_path
	ok("rec_badge visible while recording", m.hud.rec_badge.visible == true)

	# 3) Check layout rects at BOTH 1280x720 and 1366x768 (MCP collapsed AND expanded)
	for res in [Vector2i(1280, 720), Vector2i(1366, 768)]:
		root.size = res
		await process_frame
		await process_frame
		var vp := Vector2(res)
		for expand_mcp in [false, true]:
			if m.ap_panel.panel_open != expand_mcp:
				m.ap_panel.toggle_panel()
			m.hud.mcp_open = m.ap_panel.panel_open
			m.hud.refresh(0.016)
			await process_frame
			var r_meta: Rect2 = m.hud.meta_bar.get_global_rect()
			var r_fma: Rect2 = m.ap_panel._fma.get_global_rect()
			var r_rec: Rect2 = m.hud.rec_badge.get_global_rect()
			var r_mm: Rect2 = m.hud.minimap.get_global_rect()
			var r_warn: Rect2 = m.hud.warn_lbl.get_global_rect()
			var r_mcp: Rect2 = m.ap_panel._mcp_wrap.get_global_rect()
			var tag := "%dx%d mcp=%s" % [res.x, res.y, "OPEN" if expand_mcp else "CLOSED"]
			ok("HUD minimap in viewport (%s)" % tag, _inside_vp(r_mm, vp), str(r_mm))
			ok("HUD rec_badge in viewport & no overlap (%s)" % tag,
				_inside_vp(r_rec, vp) and not r_rec.intersects(r_fma) and not r_rec.intersects(r_mm),
				"rec=%s fma=%s mm=%s" % [str(r_rec), str(r_fma), str(r_mm)])
			ok("HUD meta_bar no FMA overlap (%s)" % tag,
				r_meta.size.x <= 340.5 and not r_meta.intersects(r_fma),
				"meta=%s fma=%s" % [str(r_meta), str(r_fma)])
			var warn_ok: bool = _inside_vp(r_warn, vp) and ((not expand_mcp) or not r_warn.intersects(r_mcp))
			ok("HUD warn_lbl in viewport & clear of MCP (%s)" % tag, warn_ok,
				"warn=%s mcp=%s" % [str(r_warn), str(r_mcp)])

	# Stop recording & verify CSV contents, then delete test file
	m.recorder.stop()
	var csv_txt := FileAccess.get_file_as_string(test_csv)
	var csv_lines := csv_txt.strip_edges().split("\n", false)
	ok("CSV has header + >=1 telemetry row", csv_lines.size() >= 2, "lines=%d file=%s" % [csv_lines.size(), test_csv.get_file()])
	if FileAccess.file_exists(test_csv):
		DirAccess.remove_absolute(test_csv)

	# 4) Alt+A toggles AP without modifying trim_ail
	m.fm.trim_ail = 0.0
	var ap_before: bool = m.ap.engaged
	# Simulate _unhandled_key_input Alt+A branch via direct event check (Input.is_key_pressed cannot be spoofed in headless)
	m.ap.toggle_ap(m.fm)
	ok("AP engages airborne & trim_ail untouched", m.ap.engaged != ap_before and absf(m.fm.trim_ail) < 0.001)
	m.ap.disengage("SILENT")

	# 5) Launch c130_hercules in air
	m._on_launch(c130_idx, 1, 0, 0, 0)
	await process_frame
	ok("c130 launches cleanly (no crash)", not m.fm.crashed and not m.fm.out_on_ground, "backend=%s ias=%.0fkt rpm=%.0f" % [m.fm.backend_name, m.fm.out_ias_kt, m.fm.out_rpm])

	# 6) Verify main.gd has no duplicate KEY_A in alt branch (static check)
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var alt_blk_i := main_src.find("if alt:")
	var alt_blk := main_src.substr(alt_blk_i, 800) if alt_blk_i != -1 else ""
	ok("No KEY_A trim/AP conflict in main.gd", alt_blk.count("KEY_A") == 1, "count=%d" % alt_blk.count("KEY_A"))

	# 7) Check 3D terrain triangle clearance + dynamic altitude LOD on LTFJ/LTBY/LTBI at tier 0 & 1
	for tier in [0, 1]:
		var w := WorldBuilder.new()
		root.add_child(w)
		w.build(tier)
		# Verify dynamic altitude LOD switches low<->high & sea follows camera & patches hide at high alt
		w.update_altitude_lod(Vector3(0, 400, 0), 0)
		var lo_ok_low_alt: bool = w._base_lod_high.visible and (not w._base_lod_low.visible) and (w._patch_meshes.is_empty() or w._patch_meshes[0].visible)
		w.update_altitude_lod(Vector3(48000, 9500, -32000), 0)
		var lo_ok_hi_alt: bool = (not w._base_lod_high.visible) and w._base_lod_low.visible and (w._patch_meshes.is_empty() or not w._patch_meshes[0].visible) and w._sea_mesh.position.distance_to(Vector3(48000, -0.15, -32000)) < 4000.0
		w.update_altitude_lod(Vector3(0, 400, 0), 0)
		ok("Dynamic altitude LOD & sea follow tier=%d" % tier, lo_ok_low_alt and lo_ok_hi_alt, "hi_low=%s hi_hi=%s" % [str(lo_ok_low_alt), str(lo_ok_hi_alt)])
		var meshes: Array[MeshInstance3D] = []
		for ch in w.get_children():
			if ch is MeshInstance3D and ch.mesh is ArrayMesh and (ch.mesh as ArrayMesh).get_surface_count() > 0:
				meshes.append(ch)
		var airports := [
			["LTFJ", Vector2(0.0, 0.0), WorldBuilder.LTFJ_HDG, WorldBuilder.MAIN_H, WorldBuilder.LTFJ_RWY_LEN],
			["LTBY", WorldBuilder.LTBY_POS, 90.0, WorldBuilder.LTBY_H, WorldBuilder.ESK_RWY_LEN],
			["LTBI", WorldBuilder.LTBI_POS, 90.0, WorldBuilder.LTBI_H, WorldBuilder.ESK_RWY_LEN],
		]
		for a in airports:
			var nm: String = a[0]
			var c: Vector2 = a[1]
			var hdg: float = deg_to_rad(a[2])
			var rh: float = a[3]
			var rlen: float = a[4]
			var fwd := Vector2(sin(hdg), -cos(hdg))
			var right := Vector2(cos(hdg), sin(hdg))
			var worst := 1e9
			for mi in meshes:
				var arrays := (mi.mesh as ArrayMesh).surface_get_arrays(0)
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var idxs: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				for ti in range(0, idxs.size(), 3):
					var v0: Vector3 = verts[idxs[ti]]
					var v1: Vector3 = verts[idxs[ti+1]]
					var v2: Vector3 = verts[idxs[ti+2]]
					var minx := minf(v0.x, minf(v1.x, v2.x))
					var maxx := maxf(v0.x, maxf(v1.x, v2.x))
					var minz := minf(v0.z, minf(v1.z, v2.z))
					var maxz := maxf(v0.z, maxf(v1.z, v2.z))
					if maxx < c.x - 2000.0 or minx > c.x + 2000.0 or maxz < c.y - 2000.0 or minz > c.y + 2000.0:
						continue
					for s in range(-12, 13):
						for lat_f in [-25.0, 0.0, 25.0]:
							var p: Vector2 = c + fwd * (float(s) / 12.0 * rlen * 0.5) + right * float(lat_f)
							if p.x < minx or p.x > maxx or p.y < minz or p.y > maxz:
								continue
							var d00 := (v1.x - v0.x) * (v2.z - v0.z) - (v2.x - v0.x) * (v1.z - v0.z)
							if absf(d00) < 1e-6:
								continue
							var u := ((p.x - v0.x) * (v2.z - v0.z) - (v2.x - v0.x) * (p.y - v0.z)) / d00
							var v := ((v1.x - v0.x) * (p.y - v0.z) - (p.x - v0.x) * (v1.z - v0.z)) / d00
							if u >= -1e-4 and v >= -1e-4 and (u + v) <= 1.0001:
								var ty := v0.y * (1.0 - u - v) + v1.y * u + v2.y * v
								worst = minf(worst, (rh + 0.34) - ty)
			ok("Runway clearance %s tier=%d (>5m)" % [nm, tier], worst > 5.0, "%+.2fm" % worst)
		w.queue_free()

	m.queue_free()
	await process_frame
	print("---- FULL REGRESSION FAILS: %d" % fails)
	quit(0 if fails == 0 else 1)
