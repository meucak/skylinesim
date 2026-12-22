extends Node3D
## SkylineSim — DCS-seviyesi ana kontrolcü:
## - Canlı Hangar Turntable Menüsü <-> PFM Uçuş Modu
## - Tam DCS Kontrolleri: G takım, F/Shift+F flap, Z/X/Space fren, [/] RPM, Ctrl+Ok/QE 3-eksen trim,
##   Ctrl+6 P-51 kalkış trimi, Ctrl+T trim sıfırla, Tab/Ctrl+Enter Controls Indicator, H mod, HOTAS joystick
## - DCS Kameralar: F1 Kokpit (mouse-look + FPV), F2 Harici Orbit, F3 Flyby, F4 Takip, F5 Burun.

enum State { MENU, FLY, PAUSE }

const CAM_NAMES := ["F1 KOKPİT", "F2 HARİCİ", "F3 FLYBY", "F4 TAKİP", "F5 BURUN"]
const TIME_WARPS: Array[int] = [1, 2, 4, 8, 16]

var state := State.MENU
var world := WorldBuilder.new()
var fm := JSBSimClient.new()
var rig := AircraftRig.new()
var menu := MenuUI.new()
var hud := CockpitHUD.new()
var touch := TouchControls.new()
var updater := AppUpdater.new()
var settings := SettingsStore.new()
var flight_plan := FlightPlan.new()
var flight_map := FlightMap.new()
var ap := Autopilot.new()
var ap_panel := AutopilotPanel.new()
var settings_layer: CanvasLayer
var crash_layer: CanvasLayer
var _crash_lbl_reason: Label
var _crash_lbl_stats: Label
var _crash_timer := -1.0
var _flight_time_s := 0.0
var _max_g_flight := 1.0
var _hangar_dragging := false
var _prev_flaps_deg := 0.0
var _flaps_snd_t := 0.0
var audio := AeroAudio.new()
var recorder := FlightRecorder.new()
var cam := Camera3D.new()
var blob_shadow: MeshInstance3D
var pause_layer: CanvasLayer
var _pause_page := "MAIN"
var _pause_title: Label
var _pause_pages := {}
var _pause_rec_btn: Button
var _btn_rule_dmg: Button
var _btn_rule_blk: Button
var _btn_rule_fuel: Button
var _time_warp_idx := 0
var _warp_frame_id := -1
var _warp_accum_dt := 0.0
var _hud_warp_t := 0.0
var _prev_pos := Vector3.ZERO
var _cur_pos := Vector3.ZERO
var _prev_basis := Basis.IDENTITY
var _cur_basis := Basis.IDENTITY
var _prev_cg_h := 0.0
var _cur_cg_h := 0.0
var _cam_off_smooth := Vector3.ZERO
var _cam_off_init := false
var _is_mobile := false
var _touch_override := false
var _trim_takeoff_on := false

var hangar_root := Node3D.new()
var turntable := Node3D.new()
var hangar_rig := AircraftRig.new()
var hangar_env := WorldEnvironment.new()

var _aircraft_idx := 1    # P-51D varsayılan!
var _start_mode := 1
var _weather_idx := 0
var _time_idx := 0
var _cam_mode := 3        # Başlangıçta F4 Takip (veya F1 kokpite anında geçiş)
var _cam_yaw := 0.0
var _invert_pitch := false
var _mouse_stick := false
var _shake_t := 0.0
var _prev_on_ground := false
var _td_shake := 0.0

# F1/F2/F3 kamera durumları
var _look_yaw := 0.0
var _look_pitch := 0.0
var _orbit_yaw := 0.55
var _orbit_pitch := 0.22
var _orbit_dist := 18.0
var _dragging := false
var _flyby_anchor := Vector3.ZERO
var _kb_pitch := 0.0
var _kb_roll := 0.0
var _kb_yaw := 0.0


func _ready() -> void:
	_is_mobile = OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
	_build_hangar()
	add_child(world)
	world.build(settings.graphics_quality)
	world.visible = false
	add_child(fm)
	fm.terrain_height = Callable(world, "height")

	add_child(rig)
	rig.visible = false
	blob_shadow = _make_shadow()
	add_child(blob_shadow)
	blob_shadow.visible = false

	cam.fov = 66.0
	cam.near = 0.8
	cam.far = 22000.0
	add_child(cam)
	cam.make_current()

	add_child(audio)

	add_child(menu)
	menu.set_backend_label(fm.backend_name)
	menu.aircraft_selected.connect(_on_aircraft_selected)
	menu.launch_requested.connect(_on_launch)
	menu.preview_env_changed.connect(func(w: int, t: int): _weather_idx = w; _time_idx = t; world.apply_time_of_day(t, w))
	menu.update_requested.connect(func(): updater.open_and_check())
	menu.settings_requested.connect(_open_settings)

	hud.fm = fm
	hud.world = world
	hud.recorder = recorder
	hud.flight_plan = flight_plan
	hud.ap = ap
	hud.cam = cam
	hud.visible = false
	hud.minimap_clicked.connect(_toggle_map)
	add_child(hud)

	add_child(ap_panel)
	ap_panel.setup(ap, fm, flight_plan, world)
	ap_panel.time_warp_clicked.connect(func(): _cycle_time_warp(1))
	ap_panel.visible = false
	ap.disconnected.connect(func(_r: String): audio.play_chime())
	ap.autoland_needs_runway.connect(func():
		audio.play_click()
		if hud != null and hud.has_method("show_msg"):
			hud.show_msg("İNİŞ PİSTİ SEÇİLMEDİ — HARİTADAN SEÇİN", 3.5)
		if state == State.FLY and flight_map != null:
			_open_map()
			flight_map.open_for_runway_selection("Önce haritadan veya İNİŞ menüsünden ineceğiniz pisti seçin."))

	add_child(touch)
	touch.set_active(false)
	touch.apply_settings(settings)
	touch.pause_pressed.connect(_pause_flight)
	touch.map_pressed.connect(_toggle_map)
	touch.settings_pressed.connect(_open_settings)
	touch.recenter_cam_pressed.connect(func(): _look_yaw = 0.0; _look_pitch = 0.0)
	touch.cam_pressed.connect(func(): _set_cam((_cam_mode + 1) % CAM_NAMES.size()))
	touch.gear_pressed.connect(func():
		if bool(fm.spec["retractable_gear"]):
			fm.gear_cmd = not fm.gear_cmd
			audio.play_click())
	touch.flap_step_pressed.connect(func(d: int): fm.step_flap(d); audio.play_click())
	touch.speedbrake_pressed.connect(func(): fm.speedbrake = not fm.speedbrake; audio.play_click())
	touch.trim_pressed.connect(func():
		_trim_takeoff_on = not _trim_takeoff_on
		if _trim_takeoff_on:
			fm.apply_takeoff_trim()
		else:
			fm.reset_trim()
		audio.play_click())
	touch.mode_pressed.connect(func():
		fm.mode = JSBSimClient.Mode.ASSIST if fm.mode == JSBSimClient.Mode.SIM else JSBSimClient.Mode.SIM
		audio.play_click())
	touch.hud_pressed.connect(func(): hud.cycle_declutter(); audio.play_click())

	add_child(updater)
	add_child(flight_map)
	flight_map.setup(world, fm, flight_plan, ap)
	flight_map.closed.connect(_on_map_closed)
	settings_layer = settings.build_settings_modal(_apply_settings, _on_settings_closed)
	add_child(settings_layer)

	_build_pause_menu()
	_build_crash_overlay()
	_apply_settings()

	_on_aircraft_selected(_aircraft_idx)
	_enter_menu()


func _apply_settings() -> void:
	_invert_pitch = settings.invert_pitch
	if touch != null:
		touch.apply_settings(settings)
	if audio != null:
		audio.set_master_volume(settings.master_volume)
	if world != null:
		world.apply_quality(settings.graphics_quality)
	if cam != null:
		cam.far = 28000.0 if settings.graphics_quality == 0 else (42000.0 if settings.graphics_quality == 1 else 65000.0)
	if fm != null:
		fm.g_damage_enabled = settings.g_damage_enabled
		fm.g_blackout_enabled = settings.g_blackout_enabled
		fm.infinite_fuel = settings.infinite_fuel
		fm.sync_rules()
	_refresh_rule_buttons()
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if settings.vsync else DisplayServer.VSYNC_DISABLED)


func _open_settings() -> void:
	if settings_layer == null:
		return
	var cbs: Array = settings_layer.get_meta("refresh_cbs", [])
	for cb in cbs:
		if cb is Callable and cb.is_valid():
			cb.call()
	if state == State.FLY:
		touch.set_active(false)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	settings_layer.visible = true


func _on_settings_closed() -> void:
	_apply_settings()
	if state == State.FLY and not fm.crashed and not (crash_layer != null and crash_layer.visible):
		touch.set_active(_touch_enabled())


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_handle_back_action()


func _open_map() -> void:
	if state == State.MENU or flight_map == null:
		return
	if state == State.FLY:
		touch.set_active(false)
		ap_panel.visible = false
		audio.active = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	flight_map.open_map()


func _on_map_closed() -> void:
	if state == State.FLY and not fm.crashed and not (crash_layer != null and crash_layer.visible):
		touch.set_active(_touch_enabled())
		ap_panel.visible = true
		audio.active = true


func _toggle_map() -> void:
	if flight_map == null:
		return
	if flight_map.visible:
		flight_map.close_map()
	else:
		_open_map()


func _handle_back_action() -> void:
	if updater != null and updater.visible:
		updater.visible = false
		return
	if flight_map != null and flight_map.visible:
		flight_map.close_map()
		return
	if settings_layer != null and settings_layer.visible:
		settings_layer.visible = false
		_on_settings_closed()
		return
	if state == State.FLY:
		# Android'de geri tuşu ile menü açılmaz; yalnızca ekrandaki menü tuşu kullanılır.
		if _is_mobile:
			return
		_pause_flight()
	elif state == State.PAUSE:
		if _pause_page != "MAIN":
			_set_pause_page("MAIN")
		else:
			_resume_flight()
	elif state == State.MENU:
		get_tree().quit()


func _build_crash_overlay() -> void:
	crash_layer = CanvasLayer.new()
	crash_layer.layer = 25
	crash_layer.visible = false
	add_child(crash_layer)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.08, 0.015, 0.015, 0.68)
	crash_layer.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	crash_layer.add_child(center)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.035, 0.04, 0.95)
	sb.border_color = Color(1.0, 0.28, 0.24, 0.90)
	sb.set_border_width_all(1)
	sb.border_width_top = 4
	sb.set_corner_radius_all(2)
	sb.content_margin_left = 28
	sb.content_margin_right = 28
	sb.content_margin_top = 22
	sb.content_margin_bottom = 22
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	panel.add_child(vb)

	var hdr := Label.new()
	hdr.text = "UÇUŞ SONLANDI · KAZA"
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hdr.add_theme_font_size_override("font_size", 22)
	hdr.add_theme_color_override("font_color", Color(1.0, 0.34, 0.30))
	vb.add_child(hdr)

	_crash_lbl_reason = Label.new()
	_crash_lbl_reason.text = "AĞIR ÇARPMA"
	_crash_lbl_reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_crash_lbl_reason.add_theme_font_size_override("font_size", 15)
	_crash_lbl_reason.add_theme_color_override("font_color", Color(0.96, 0.97, 0.98))
	vb.add_child(_crash_lbl_reason)

	_crash_lbl_stats = Label.new()
	_crash_lbl_stats.text = ""
	_crash_lbl_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_crash_lbl_stats.add_theme_font_size_override("font_size", 12)
	_crash_lbl_stats.add_theme_color_override("font_color", Color(0.72, 0.76, 0.80))
	vb.add_child(_crash_lbl_stats)

	var sep := HSeparator.new()
	vb.add_child(sep)

	var mk_btn := func(txt: String, bg_c: Color, bd_c: Color, fg_c: Color, cb: Callable) -> Button:
		var b := Button.new()
		b.text = txt
		b.custom_minimum_size = Vector2(0, 50)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 14)
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = bg_c
		bsb.border_color = bd_c
		bsb.set_border_width_all(1)
		bsb.set_corner_radius_all(2)
		b.add_theme_stylebox_override("normal", bsb)
		var hsb := bsb.duplicate() as StyleBoxFlat
		hsb.bg_color = bg_c.lightened(0.16)
		b.add_theme_stylebox_override("hover", hsb)
		b.add_theme_stylebox_override("pressed", hsb)
		b.add_theme_color_override("font_color", fg_c)
		b.pressed.connect(cb)
		return b

	vb.add_child(mk_btn.call("↺  PİSTTE YENİDEN BAŞLA", Color("d4af37"), Color("d4af37"), Color("060708"), func() -> void:
		_hide_crash_overlay()
		world.reset_gates()
		_spawn_flight(_start_mode)))
	vb.add_child(mk_btn.call("✈  HAVADA YENİDEN BAŞLA", Color(0.12, 0.22, 0.30, 0.96), Color(0.28, 0.68, 0.92), Color(0.95, 0.96, 0.97), func() -> void:
		_hide_crash_overlay()
		world.reset_gates()
		_spawn_flight(1)))
	vb.add_child(mk_btn.call("☰  DURAKLATMA MENÜSÜ / HANGAR", Color(0.14, 0.16, 0.20, 0.96), Color(0.45, 0.50, 0.56), Color(0.95, 0.96, 0.97), func() -> void:
		_hide_crash_overlay()
		_pause_flight()))


func _show_crash_overlay() -> void:
	if crash_layer == null or state != State.FLY:
		return
	var reason := fm.crash_reason if fm.crash_reason != "" else "KAZA"
	_crash_lbl_reason.text = reason
	var mins := int(_flight_time_s) / 60
	var secs := int(_flight_time_s) % 60
	_crash_lbl_stats.text = "Süre: %02d:%02d  ·  Hız: %.0f kt  ·  Maks G: %.1f G" % [mins, secs, fm.out_ias_kt, _max_g_flight]
	touch.set_active(false)
	crash_layer.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _hide_crash_overlay() -> void:
	_crash_timer = -1.0
	if crash_layer != null:
		crash_layer.visible = false
	if state == State.FLY:
		touch.set_active(_touch_enabled())


func _touch_enabled() -> bool:
	return _is_mobile or _touch_override


func _make_pause_btn(txt: String, cb: Callable, bg_c: Color, bd_c := Color(0.28, 0.34, 0.42, 0.90), h := 44) -> Button:
	var btn := Button.new()
	btn.text = txt
	btn.custom_minimum_size = Vector2(0, h)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_override("font", AvionicsTheme.font_bold())
	btn.add_theme_font_size_override("font_size", 13)
	btn.add_theme_color_override("font_color", AvionicsTheme.C_INK)
	btn.add_theme_stylebox_override("normal", AvionicsTheme.box(bg_c, bd_c, 1, 3, 14, 6))
	btn.add_theme_stylebox_override("hover", AvionicsTheme.box(bg_c.lightened(0.14), AvionicsTheme.C_CYAN, 1, 3, 14, 6))
	btn.add_theme_stylebox_override("pressed", AvionicsTheme.box(bg_c.darkened(0.12), AvionicsTheme.C_ACTIVE, 1, 3, 14, 6))
	btn.pressed.connect(cb)
	return btn


func _refresh_rule_buttons() -> void:
	var paint_rule := func(b: Button, lbl: String, on: bool, on_col: Color) -> void:
		if b == null:
			return
		b.text = "%s: %s" % [lbl, "AÇIK" if on else "KAPALI"]
		b.add_theme_color_override("font_color", on_col if on else AvionicsTheme.C_MUTED)
		b.add_theme_stylebox_override("normal", AvionicsTheme.box(Color("142419") if on else AvionicsTheme.C_ELEV, on_col if on else AvionicsTheme.C_BORDER, 1, 3, 14, 6))
	paint_rule.call(_btn_rule_dmg, "G ile Ölme / Hasar", settings.g_damage_enabled, AvionicsTheme.C_AMBER)
	paint_rule.call(_btn_rule_blk, "G Ekran Karartması", settings.g_blackout_enabled, AvionicsTheme.C_CYAN)
	paint_rule.call(_btn_rule_fuel, "Sınırsız Yakıt", settings.infinite_fuel, AvionicsTheme.C_ACTIVE)


func _cycle_time_warp(delta: int) -> void:
	if delta == 0:
		_time_warp_idx = 0
	else:
		_time_warp_idx = posmod(_time_warp_idx + delta, TIME_WARPS.size())
	_warp_accum_dt = 0.0
	_warp_frame_id = -1
	var m := TIME_WARPS[_time_warp_idx]
	if ap_panel != null:
		ap_panel.set_time_warp_display(m)
	if hud != null and hud.has_method("show_msg"):
		hud.call("show_msg", "ZAMAN HIZI: %dx" % m)


func _set_pause_page(page_id: String) -> void:
	_pause_page = page_id
	for k in _pause_pages.keys():
		(_pause_pages[k] as Control).visible = (str(k) == page_id)
	if _pause_title != null:
		match page_id:
			"RESTART": _pause_title.text = "YENİDEN BAŞLAT"
			"SPAWN": _pause_title.text = "KONUM IŞINLANMA"
			"SYSTEM": _pause_title.text = "KURALLAR & AYARLAR"
			_: _pause_title.text = "DURAKLATILDI"
	if _pause_rec_btn != null and recorder != null:
		_pause_rec_btn.text = "■  Kaydı Durdur" if recorder.recording else "●  Telemetri Kayıt"
	_refresh_rule_buttons()


func _build_pause_menu() -> void:
	pause_layer = CanvasLayer.new()
	pause_layer.layer = 20
	pause_layer.visible = false
	add_child(pause_layer)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.02, 0.03, 0.04, 0.68)
	pause_layer.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	pause_layer.add_child(center)

	var panel := PanelContainer.new()
	var sb := AvionicsTheme.box(AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER_HI, 1, 4, 22, 18)
	sb.border_width_top = 3
	sb.border_color = AvionicsTheme.C_CYAN
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(360, 0)
	center.add_child(panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	panel.add_child(outer)

	_pause_title = Label.new()
	_pause_title.text = "DURAKLATILDI"
	_pause_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_title.add_theme_font_override("font", AvionicsTheme.font_bold())
	_pause_title.add_theme_font_size_override("font_size", 17)
	_pause_title.add_theme_color_override("font_color", AvionicsTheme.C_INK)
	outer.add_child(_pause_title)

	var sep := ColorRect.new()
	sep.color = AvionicsTheme.C_BORDER
	sep.custom_minimum_size = Vector2(0, 1)
	outer.add_child(sep)

	_pause_pages.clear()

	# 1) ANA PAUSE SAYFASI (Sade & Temiz)
	var pg_main := VBoxContainer.new()
	pg_main.add_theme_constant_override("separation", 8)
	pg_main.add_child(_make_pause_btn("▶  Devam Et", func() -> void: _resume_flight(), Color("0f3320"), AvionicsTheme.C_ACTIVE, 46))
	pg_main.add_child(_make_pause_btn("↺  Yeniden Başlat  ▸", func() -> void: _set_pause_page("RESTART"), AvionicsTheme.C_ELEV))
	pg_main.add_child(_make_pause_btn("⌖  Konum Işınlanma  ▸", func() -> void: _set_pause_page("SPAWN"), AvionicsTheme.C_ELEV))
	pg_main.add_child(_make_pause_btn("🗺  Harita & Uçuş Planı", func() -> void: _open_map(), Color("102633")))
	_pause_rec_btn = _make_pause_btn("●  Telemetri Kayıt", func() -> void: recorder.toggle(str(fm.spec["jsbsim_id"])); _resume_flight(), Color("301816"))
	pg_main.add_child(_pause_rec_btn)
	pg_main.add_child(_make_pause_btn("⚙  Ayarlar & Sistem  ▸", func() -> void: _set_pause_page("SYSTEM"), AvionicsTheme.C_ELEV))
	pg_main.add_child(_make_pause_btn("⌂  Ana Menüye Dön", func() -> void: _enter_menu(), Color("3b1518"), Color("7a2c30")))
	outer.add_child(pg_main)
	_pause_pages["MAIN"] = pg_main

	# 2) YENİDEN BAŞLAT ALT MENÜSÜ
	var pg_restart := VBoxContainer.new()
	pg_restart.add_theme_constant_override("separation", 8)
	pg_restart.add_child(_make_pause_btn("↺  Pistte Yeniden Başlat", func() -> void: _resume_flight(); world.reset_gates(); _spawn_flight(_start_mode), Color("2b2410")))
	pg_restart.add_child(_make_pause_btn("✈  Havada Yeniden Başlat", func() -> void: _resume_flight(); world.reset_gates(); _spawn_flight(1), Color("102633")))
	pg_restart.add_child(_make_pause_btn("‹  Geri", func() -> void: _set_pause_page("MAIN"), AvionicsTheme.C_BG))
	outer.add_child(pg_restart)
	_pause_pages["RESTART"] = pg_restart

	# 3) KONUM IŞINLANMA ALT MENÜSÜ
	var pg_spawn := VBoxContainer.new()
	pg_spawn.add_theme_constant_override("separation", 8)
	var rscroll := ScrollContainer.new()
	rscroll.custom_minimum_size = Vector2(380 if not _is_mobile else 340, 250)
	rscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pg_spawn.add_child(rscroll)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	rscroll.add_child(grid)
	for i in WorldBuilder.SPAWNS.size():
		var sp: Dictionary = WorldBuilder.SPAWNS[i]
		var is_rwy := str(sp["type"]) == "rwy"
		var bcol := Color(0.18, 0.16, 0.08, 0.95) if is_rwy else Color(0.10, 0.15, 0.20, 0.95)
		var bd := Color(0.83, 0.69, 0.22, 0.65) if is_rwy else Color(0.28, 0.56, 0.78, 0.65)
		var idx := i
		var gb := _make_pause_btn(str(sp["label"]), func() -> void:
			_start_mode = idx
			_resume_flight()
			world.reset_gates()
			_spawn_flight(idx), bcol, bd, 42)
		gb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gb.add_theme_font_size_override("font_size", 11)
		grid.add_child(gb)
	pg_spawn.add_child(_make_pause_btn("‹  Geri", func() -> void: _set_pause_page("MAIN"), AvionicsTheme.C_BG))
	outer.add_child(pg_spawn)
	_pause_pages["SPAWN"] = pg_spawn

	# 4) KURALLAR, AYARLAR & SİSTEM ALT MENÜSÜ
	var pg_sys := VBoxContainer.new()
	pg_sys.add_theme_constant_override("separation", 8)
	_btn_rule_dmg = _make_pause_btn("G ile Ölme / Hasar: AÇIK", func() -> void:
		settings.g_damage_enabled = not settings.g_damage_enabled
		settings.save_cfg()
		_apply_settings(), AvionicsTheme.C_ELEV)
	pg_sys.add_child(_btn_rule_dmg)
	_btn_rule_blk = _make_pause_btn("G Ekran Karartması: AÇIK", func() -> void:
		settings.g_blackout_enabled = not settings.g_blackout_enabled
		settings.save_cfg()
		_apply_settings(), AvionicsTheme.C_ELEV)
	pg_sys.add_child(_btn_rule_blk)
	_btn_rule_fuel = _make_pause_btn("Sınırsız Yakıt: KAPALI", func() -> void:
		settings.infinite_fuel = not settings.infinite_fuel
		settings.save_cfg()
		_apply_settings(), AvionicsTheme.C_ELEV)
	pg_sys.add_child(_btn_rule_fuel)
	pg_sys.add_child(_make_pause_btn("⚙  Kontrol, Grafik & Ses", func() -> void: _open_settings(), AvionicsTheme.C_ELEV))
	pg_sys.add_child(_make_pause_btn("↻  Güncelle (v%s)" % AppUpdater.CURRENT_NAME, func() -> void: updater.open_and_check(), Color("2b2410")))
	pg_sys.add_child(_make_pause_btn("‹  Geri", func() -> void: _set_pause_page("MAIN"), AvionicsTheme.C_BG))
	outer.add_child(pg_sys)
	_pause_pages["SYSTEM"] = pg_sys
	_refresh_rule_buttons()

	_set_pause_page("MAIN")


func _pause_flight() -> void:
	if state != State.FLY:
		return
	state = State.PAUSE
	_dragging = false
	audio.active = false
	touch.set_active(false)
	ap_panel.visible = false
	_set_pause_page("MAIN")
	pause_layer.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _resume_flight() -> void:
	if state != State.PAUSE:
		return
	state = State.FLY
	pause_layer.visible = false
	ap_panel.visible = true
	touch.set_active(_touch_enabled())
	audio.active = true


func _build_hangar() -> void:
	add_child(hangar_root)
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color("080a0d")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.58, 0.65)
	e.ambient_light_energy = 0.55
	hangar_env.environment = e
	hangar_root.add_child(hangar_env)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, -35, 0)
	key.light_color = Color(1.0, 0.96, 0.90)
	key.light_energy = 1.4
	hangar_root.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, 145, 0)
	rim.light_color = Color(0.75, 0.84, 1.0)
	rim.light_energy = 0.75
	hangar_root.add_child(rim)

	var floor_m := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 12.0
	pm.bottom_radius = 12.4
	pm.height = 0.18
	pm.radial_segments = 48
	floor_m.mesh = pm
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color("111317")
	fmat.roughness = 0.65
	fmat.metallic = 0.25
	floor_m.material_override = fmat
	floor_m.position.y = -0.09
	hangar_root.add_child(floor_m)

	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 9.4
	tm.outer_radius = 9.52
	tm.rings = 48
	tm.ring_segments = 6
	ring.mesh = tm
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color("d4af37")
	rmat.emission_enabled = true
	rmat.emission = Color("d4af37")
	rmat.emission_energy_multiplier = 0.65
	ring.material_override = rmat
	ring.position.y = 0.02
	hangar_root.add_child(ring)

	hangar_root.add_child(turntable)
	turntable.add_child(hangar_rig)


func _make_shadow() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 5.5
	cm.bottom_radius = 5.5
	cm.height = 0.04
	cm.radial_segments = 18
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.02, 0.03, 0.05, 0.45)
	mi.material_override = m
	return mi


func _on_aircraft_selected(idx: int) -> void:
	_aircraft_idx = idx
	var spec: Dictionary = AircraftData.FLEET[idx]
	hangar_rig.load_aircraft(spec)
	hangar_rig.position = Vector3.ZERO


func _set_flight_env(is_flight: bool) -> void:
	# Godot 4'te parent Node3D.visible=false child WorldEnvironment'ı devre dışı bırakmaz!
	# Hangar'ın simsiyah (sissiz/gökyüzüsüz #080a0d) ortamı uçuş sırasında aktif kalıyordu.
	if is_flight:
		if hangar_env.get_parent() != null:
			hangar_env.get_parent().remove_child(hangar_env)
		if world.env_node != null and world.env_node.get_parent() == null:
			world.add_child(world.env_node)
	else:
		if world.env_node != null and world.env_node.get_parent() != null:
			world.env_node.get_parent().remove_child(world.env_node)
		if hangar_env.get_parent() == null:
			hangar_root.add_child(hangar_env)


func _exit_tree() -> void:
	if recorder.recording:
		recorder.stop()
	if hangar_env != null and hangar_env.get_parent() == null:
		hangar_env.free()
	if world != null and world.env_node != null and world.env_node.get_parent() == null:
		world.env_node.free()


func _enter_menu() -> void:
	if recorder.recording:
		recorder.stop()
	state = State.MENU
	menu.visible = true
	menu.set_backend_label(fm.backend_name)
	hud.visible = false
	ap_panel.visible = false
	ap.disengage("SILENT")
	touch.set_active(false)
	if pause_layer != null:
		pause_layer.visible = false
	_hide_crash_overlay()
	_set_flight_env(false)
	hangar_root.visible = true
	world.visible = false
	rig.visible = false
	blob_shadow.visible = false
	audio.active = false


func _on_launch(a_idx: int, s_mode: int, assist: int, w_idx: int, t_idx: int) -> void:
	_aircraft_idx = a_idx
	_start_mode = s_mode
	_weather_idx = w_idx
	_time_idx = t_idx
	var spec: Dictionary = AircraftData.FLEET[a_idx]
	fm.configure(spec)
	fm.mode = JSBSimClient.Mode.SIM if assist == 0 else JSBSimClient.Mode.ASSIST
	fm.wind = Vector3.ZERO if w_idx == 0 else (Vector3(-9.0, 0, -2.5) if w_idx == 1 else Vector3(-4.0, 0, 0))
	world.apply_time_of_day(t_idx, w_idx)
	world.reset_gates()
	rig.load_aircraft(spec)
	hud.plane_name = str(spec["name"])
	var aid := str(spec["id"])
	var audio_prof := str(spec.get("audio_profile", ""))
	if audio_prof == "":
		if aid in ["cargo_twin", "c130_hercules"]:
			audio_prof = "turboprop"
		elif aid in ["b747_jumbo", "concorde_sst", "airbus_a320"]:
			audio_prof = "airliner_jet"
		elif str(spec["engine"]) == "jet":
			audio_prof = "fighter_jet"
		else:
			audio_prof = "piston"
	audio.set_profile(audio_prof)
	audio.set_master_volume(settings.master_volume)
	audio.active = true
	_orbit_dist = float(spec["cam_dist"])

	state = State.FLY
	menu.visible = false
	hud.visible = true
	ap_panel.visible = true
	hud.touch_active = _touch_enabled()
	touch.set_active(_touch_enabled())
	if pause_layer != null:
		pause_layer.visible = false
	_set_flight_env(true)
	hangar_root.visible = false
	world.visible = true
	rig.visible = true
	blob_shadow.visible = true
	_cam_mode = 3   # F4 Takip varsayılan (F1 kokpite tek tuş)
	_spawn_flight(_start_mode)


func _spawn_flight(mode_start: int) -> void:
	var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
	var info := world.get_spawn_info(mode_start)
	var p: Vector3 = info["pos"]
	var yaw_r: float = float(info["yaw_rad"])
	if bool(info["airborne"]):
		fm.reset(p, yaw_r, float(spec["v_ref"]) * 0.90, 0.72, false)
	else:
		fm.reset(p, yaw_r, 0.0, 0.0, true)
	_prev_on_ground = fm.out_on_ground
	_flight_time_s = 0.0
	_max_g_flight = 1.0
	flight_plan.clear_trail()
	if flight_plan.waypoints.is_empty():
		flight_plan.load_preset(world, "ist_esk")
	else:
		flight_plan.reset_progress()
	if bool(info["airborne"]) and flight_plan.waypoints.size() >= 2:
		var w0_name := str(flight_plan.waypoints[0].get("name", ""))
		# Yaklaşma fix'ini (6NM / 3NM / FIN) asla otomatik atlama!
		if not w0_name.contains("6NM") and not w0_name.contains("3NM") and not w0_name.contains("FIN"):
			var w0: Vector2 = flight_plan.waypoints[0]["pos"]
			var p2 := Vector2(p.x, p.z)
			var f2 := Vector2(sin(-yaw_r), -cos(-yaw_r))
			if p2.distance_to(w0) < 8000.0 or (w0 - p2).dot(f2) < 0.0:
				flight_plan.waypoints[0]["passed"] = true
				flight_plan.active_idx = 1
	ap.disengage("SILENT")
	ap.sync_targets_from_aircraft(fm)
	_time_warp_idx = 0
	_warp_accum_dt = 0.0
	_warp_frame_id = -1
	if ap_panel != null:
		ap_panel.set_time_warp_display(1)
	_prev_pos = fm.pos
	_cur_pos = fm.pos
	_prev_basis = fm.basis
	_cur_basis = fm.basis
	_prev_cg_h = maxf(fm.cg_to_wheel_m, 0.0)
	_cur_cg_h = _prev_cg_h
	_hide_crash_overlay()
	_look_yaw = 0.0
	_look_pitch = 0.0
	_cam_off_init = false
	_snap_camera()


func _set_cam(m: int) -> void:
	_cam_mode = clampi(m, 0, CAM_NAMES.size() - 1)
	_cam_off_init = false
	if _cam_mode == 2:
		# F3 Flyby: uçağın önüne konumlandır, geçerken takip et!
		var fwd := (-fm.basis.z)
		var right := fm.basis.x
		_flyby_anchor = fm.pos + fwd * maxf(fm.out_speed * 2.8, 130.0) + right * 28.0 + Vector3(0, 6.0, 0)
		var gh := maxf(world.height(_flyby_anchor.x, _flyby_anchor.z), WorldBuilder.SEA_LEVEL) + 4.0
		_flyby_anchor.y = maxf(_flyby_anchor.y, gh)


func _key(k: Key) -> float:
	return 1.0 if Input.is_key_pressed(k) else 0.0


func _input(ev: InputEvent) -> void:
	if state == State.MENU:
		if (settings_layer != null and settings_layer.visible) or (updater != null and updater.visible):
			return
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
			_hangar_dragging = ev.pressed
		elif ev is InputEventMouseMotion and _hangar_dragging:
			turntable.rotation.y += (ev as InputEventMouseMotion).relative.x * 0.008
		elif ev is InputEventScreenDrag:
			turntable.rotation.y += (ev as InputEventScreenDrag).relative.x * 0.008
		return
	if state != State.FLY:
		return
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT or (mb.button_index == MOUSE_BUTTON_LEFT and _cam_mode == 1):
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_orbit_dist = clampf(_orbit_dist - 1.8, 6.0, 75.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_orbit_dist = clampf(_orbit_dist + 1.8, 6.0, 75.0)
	elif ev is InputEventMouseMotion and _dragging and not _mouse_stick:
		var mm := ev as InputEventMouseMotion
		if _cam_mode == 0:
			_look_yaw = clampf(_look_yaw - mm.relative.x * 0.004, -1.65, 1.65)
			_look_pitch = clampf(_look_pitch - mm.relative.y * 0.004, -0.75, 0.95)
		elif _cam_mode == 1:
			_orbit_yaw -= mm.relative.x * 0.006
			_orbit_pitch = clampf(_orbit_pitch + mm.relative.y * 0.005, -0.35, 1.25)


func _unhandled_key_input(ev: InputEvent) -> void:
	if not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	if flight_map != null and flight_map.visible:
		if ev.keycode == KEY_ESCAPE or ev.keycode == KEY_P:
			flight_map.close_map()
		return
	if state == State.PAUSE:
		if ev.keycode == KEY_ESCAPE:
			if _pause_page != "MAIN":
				_set_pause_page("MAIN")
			else:
				_resume_flight()
		elif ev.keycode == KEY_P:
			_open_map()
		return
	if state != State.FLY:
		return
	var alt := Input.is_key_pressed(KEY_ALT)

	# Alt + Ok / WASD / QE: 3-Eksen Trim · Alt+M: MCP Paneli (Ctrl artık Throttle Down!)
	if alt:
		match ev.keycode:
			KEY_UP, KEY_W: fm.trim_elev = clampf(fm.trim_elev - 0.05, -1.0, 1.0); return
			KEY_DOWN, KEY_S: fm.trim_elev = clampf(fm.trim_elev + 0.05, -1.0, 1.0); return
			KEY_LEFT, KEY_A: fm.trim_ail = clampf(fm.trim_ail - 0.05, -1.0, 1.0); return
			KEY_RIGHT, KEY_D: fm.trim_ail = clampf(fm.trim_ail + 0.05, -1.0, 1.0); return
			KEY_Q: fm.trim_rud = clampf(fm.trim_rud - 0.05, -1.0, 1.0); return
			KEY_E: fm.trim_rud = clampf(fm.trim_rud + 0.05, -1.0, 1.0); return
			KEY_T: fm.reset_trim(); return
			KEY_6: fm.apply_takeoff_trim(); return
			KEY_M: ap_panel.toggle_panel(); return
			KEY_ENTER, KEY_KP_ENTER: hud.show_controls = not hud.show_controls; return

	if ev.keycode == KEY_0 or ev.keycode == KEY_KP_0 or ev.physical_keycode == KEY_0:
		recorder.toggle(str(fm.spec["jsbsim_id"]))
		return

	match ev.keycode:
		KEY_ESCAPE: _pause_flight()
		KEY_F1: _set_cam(0)
		KEY_F2: _set_cam(1)
		KEY_F3: _set_cam(2)
		KEY_F4: _set_cam(3)
		KEY_F5: _set_cam(4)
		KEY_F10:
			_touch_override = not _touch_override
			hud.touch_active = _touch_enabled()
			touch.set_active(_touch_enabled())
		KEY_C: _set_cam((_cam_mode + 1) % CAM_NAMES.size())
		KEY_P: _toggle_map()
		KEY_HOME:
			_look_yaw = 0.0
			_look_pitch = 0.0
		KEY_G:
			if bool(fm.spec["retractable_gear"]):
				fm.gear_cmd = not fm.gear_cmd
		KEY_H:
			fm.mode = JSBSimClient.Mode.ASSIST if fm.mode == JSBSimClient.Mode.SIM else JSBSimClient.Mode.SIM
		KEY_F:
			fm.step_flap(1)    # Flap İNDİR (+1 kademe)
		KEY_V:
			fm.step_flap(-1)   # Flap TOPLA (-1 kademe)
		KEY_B:
			fm.speedbrake = not fm.speedbrake
		KEY_0, KEY_KP_0:
			recorder.toggle(str(fm.spec["jsbsim_id"]))
		KEY_K:
			hud.show_keys = not hud.show_keys
		KEY_TAB:
			hud.show_controls = not hud.show_controls
		KEY_O:
			hud.toggle_hud()
		KEY_U:
			hud.cycle_declutter()
		KEY_Y:
			hud.cycle_hud_color()
		KEY_M:
			_mouse_stick = not _mouse_stick
		KEY_PERIOD:
			_cycle_time_warp(1)
		KEY_COMMA:
			_cycle_time_warp(-1)
		KEY_BACKSLASH:
			_cycle_time_warp(0)
		KEY_I:
			_invert_pitch = not _invert_pitch
		KEY_R:
			world.reset_gates()
			_spawn_flight(_start_mode)
		KEY_T:
			world.reset_gates()
			_spawn_flight(1)
		KEY_L:
			_spawn_flight(7)
		KEY_N:
			_weather_idx = (_weather_idx + 1) % 3
			fm.wind = Vector3.ZERO if _weather_idx == 0 else (Vector3(-9.0, 0, -2.5) if _weather_idx == 1 else Vector3(-4.0, 0, 0))
			world.apply_time_of_day(_time_idx, _weather_idx)


func _read_hotas(raw_out: Dictionary) -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		hud.joy_name = ""
		return
	var jid := pads[0]
	hud.joy_name = Input.get_joy_name(jid)
	var ax := Input.get_joy_axis(jid, JOY_AXIS_LEFT_X)
	var ay := Input.get_joy_axis(jid, JOY_AXIS_LEFT_Y)
	var az := Input.get_joy_axis(jid, JOY_AXIS_RIGHT_X)
	var dead := 0.05
	if absf(ax) > dead: raw_out["roll"] = clampf(float(raw_out["roll"]) + ax, -1.0, 1.0)
	if absf(ay) > dead: raw_out["pitch"] = clampf(float(raw_out["pitch"]) + ay, -1.0, 1.0)
	if absf(az) > dead: raw_out["yaw"] = clampf(float(raw_out["yaw"]) + az, -1.0, 1.0)
	var tl := Input.get_joy_axis(jid, JOY_AXIS_TRIGGER_LEFT)
	var tr := Input.get_joy_axis(jid, JOY_AXIS_TRIGGER_RIGHT)
	if tl > 0.05: raw_out["brake_l"] = maxf(float(raw_out["brake_l"]), tl)
	if tr > 0.05: raw_out["brake_r"] = maxf(float(raw_out["brake_r"]), tr)


func _physics_process(dt: float) -> void:
	if state != State.FLY or (flight_map != null and flight_map.visible):
		return
	# Dokunmatik gaz & kamera sürükleme/pinch uyumu
	if _touch_enabled():
		if touch.throttle_touched:
			fm.throttle = touch.throttle_val
			touch.throttle_touched = false
		else:
			touch.throttle_val = fm.throttle
		var cd := touch.consume_cam_drag()
		if cd != Vector2.ZERO:
			if _cam_mode == 0:
				_look_yaw = clampf(_look_yaw - cd.x * 0.005, -1.65, 1.65)
				_look_pitch = clampf(_look_pitch - cd.y * 0.005, -0.75, 0.95)
			elif _cam_mode == 1:
				_orbit_yaw -= cd.x * 0.007
				_orbit_pitch = clampf(_orbit_pitch + cd.y * 0.006, -0.35, 1.25)
		var pz := touch.consume_pinch_zoom()
		if absf(pz) > 0.001:
			_orbit_dist = clampf(_orbit_dist + pz, 6.0, 75.0)

	# Yeni ergonomik tuş düzeni: Shift / PageUp = Gaz ARTIR, Ctrl / PageDown = Gaz AZALT
	var th_delta := (_key(KEY_SHIFT) + _key(KEY_PAGEUP)) - (_key(KEY_CTRL) + _key(KEY_PAGEDOWN))
	if absf(th_delta) > 0.01:
		fm.throttle = clampf(fm.throttle + th_delta * 0.55 * dt, 0.0, 1.0)
	var rpm_delta := _key(KEY_BRACKETRIGHT) - _key(KEY_BRACKETLEFT)
	fm.prop_lever = clampf(fm.prop_lever + rpm_delta * 0.55 * dt, 0.0, 1.0)

	# W / S ve Yukarı / Aşağı Ok = Pitch (W burun aşağı, S çek/burun yukarı; Alt trim için ayrıldı)
	var alt := Input.is_key_pressed(KEY_ALT)
	var p_tgt := 0.0 if alt else ((_key(KEY_S) + _key(KEY_DOWN)) - (_key(KEY_W) + _key(KEY_UP)))
	var r_tgt := 0.0 if alt else ((_key(KEY_RIGHT) - _key(KEY_LEFT)) + (_key(KEY_D) - _key(KEY_A)))
	var y_tgt := 0.0 if alt else (_key(KEY_E) - _key(KEY_Q))
	p_tgt = clampf(p_tgt, -1.0, 1.0)
	r_tgt = clampf(r_tgt, -1.0, 1.0)
	# Yumuşak ergonomik klavye lövyesi (küçük dokunuşlarda hassas düzeltme, bırakınca toplar)
	_kb_pitch = move_toward(_kb_pitch, p_tgt, (2.1 if absf(p_tgt) > 0.01 else 3.4) * dt)
	_kb_roll = move_toward(_kb_roll, r_tgt, (2.1 if absf(r_tgt) > 0.01 else 3.4) * dt)
	_kb_yaw = move_toward(_kb_yaw, y_tgt, (2.4 if absf(y_tgt) > 0.01 else 3.6) * dt)
	var p_in := _kb_pitch + (touch.pitch if _touch_enabled() else 0.0)
	var r_in := _kb_roll + (touch.roll if _touch_enabled() else 0.0)
	var y_in := _kb_yaw + (touch.yaw if _touch_enabled() else 0.0)

	if _mouse_stick:
		var vp := get_viewport().get_visible_rect().size
		if vp.x > 10.0 and vp.y > 10.0:
			var mp := get_viewport().get_mouse_position()
			var nx := clampf((mp.x / vp.x - 0.5) * 2.4, -1.0, 1.0)
			var ny := clampf((mp.y / vp.y - 0.5) * 2.4, -1.0, 1.0)
			if absf(nx) < 0.06: nx = 0.0
			if absf(ny) < 0.06: ny = 0.0
			r_in += nx
			p_in += ny

	var bl := _key(KEY_Z)
	var br := _key(KEY_X)
	var inp := {"pitch": p_in, "roll": r_in, "yaw": y_in, "brake_l": bl, "brake_r": br}
	_read_hotas(inp)

	var final_p: float = inp["pitch"]
	if _invert_pitch:
		final_p = -final_p
	var warp_n := TIME_WARPS[_time_warp_idx]
	var ticks_to_run := 1
	if warp_n > 1:
		_warp_accum_dt += dt
		var fid := Engine.get_frames_drawn()
		if fid == _warp_frame_id:
			return  # Catch-up sarmalını kes ama geçen süreyi biriktir!
		_warp_frame_id = fid
		var real_ticks := maxi(1, int(round(_warp_accum_dt / dt)))
		ticks_to_run = mini(real_ticks * warp_n, 48)
		_warp_accum_dt = 0.0
	else:
		_warp_accum_dt = 0.0
	var batch_n := 8 if warp_n >= 8 else (4 if warp_n >= 4 else 1)
	var rem := ticks_to_run
	var steps_done := 0
	while rem > 0:
		var cur_n := mini(rem, batch_n)
		var sub_dt := dt * float(cur_n)
		rem -= cur_n
		steps_done += cur_n
		var ap_out := ap.step(fm, world, flight_plan, sub_dt, final_p, float(inp["roll"]))
		if bool(ap_out.get("override", false)):
			fm.in_pitch = clampf(float(ap_out["pitch"]), -1.0, 1.0)
			fm.in_roll = clampf(float(ap_out["roll"]), -1.0, 1.0)
			fm.in_yaw = clampf(float(ap_out["yaw"]), -1.0, 1.0)
			fm.throttle = clampf(float(ap_out["throttle"]), 0.0, 1.0)
			if ap_out.has("brake"):
				var ab := clampf(float(ap_out["brake"]), 0.0, 1.0)
				fm.brake_l = maxf(float(inp["brake_l"]), ab)
				fm.brake_r = maxf(float(inp["brake_r"]), ab)
			else:
				fm.brake_l = clampf(float(inp["brake_l"]), 0.0, 1.0)
				fm.brake_r = clampf(float(inp["brake_r"]), 0.0, 1.0)
			if ap_out.has("speedbrake"):
				fm.speedbrake = bool(ap_out["speedbrake"])
			if bool(ap_out.get("gear_down", false)) and bool(fm.spec["retractable_gear"]):
				fm.gear_cmd = true
			if ap_out.has("flap_idx"):
				fm.flap_idx = int(ap_out["flap_idx"])
		else:
			fm.in_pitch = clampf(final_p, -1.0, 1.0)
			fm.in_roll = clampf(float(inp["roll"]), -1.0, 1.0)
			fm.in_yaw = clampf(float(inp["yaw"]), -1.0, 1.0)
			fm.brake_l = clampf(float(inp["brake_l"]), 0.0, 1.0)
			fm.brake_r = clampf(float(inp["brake_r"]), 0.0, 1.0)
		fm.airbrake = Input.is_key_pressed(KEY_SPACE) or (_touch_enabled() and touch.brake_hold)
		fm.boost = (fm.throttle > 0.94)

		fm.step(sub_dt)
		if flight_plan.update_progress(fm.pos, fm.out_speed, fm.heading_deg()):
			audio.play_chime()
		if not fm.crashed:
			_flight_time_s += sub_dt
			_max_g_flight = maxf(_max_g_flight, absf(fm.out_g))
			_crash_timer = -1.0
		elif _crash_timer < 0.0 and not (crash_layer != null and crash_layer.visible):
			_crash_timer = 0.55
		# Time Warp güvenlik freni: sadece gerçek kaza/stall durumunda 1x'e dön!
		if _time_warp_idx > 0 and (fm.crashed or fm.out_stall):
			_time_warp_idx = 0
			_warp_accum_dt = 0.0
			if ap_panel != null:
				ap_panel.set_time_warp_display(1)
			break
	recorder.record_step(fm, dt * float(maxi(steps_done, 1)))
	if fm.out_on_ground and not _prev_on_ground and fm.out_impact > 0.8:
		_td_shake = clampf(fm.out_impact * 0.08, 0.05, 0.45)
		audio.trigger_touchdown(fm.out_impact)
	_prev_on_ground = fm.out_on_ground
	_td_shake = maxf(_td_shake - dt * 1.4, 0.0)

	if warp_n > 1:
		_cur_pos = fm.pos
		_cur_basis = fm.basis
		_cur_cg_h = maxf(fm.cg_to_wheel_m, 0.0)
		_prev_pos = _cur_pos
		_prev_basis = _cur_basis
		_prev_cg_h = _cur_cg_h
	else:
		_prev_pos = _cur_pos
		_prev_basis = _cur_basis
		_prev_cg_h = _cur_cg_h
		_cur_pos = fm.pos
		_cur_basis = fm.basis
		_cur_cg_h = maxf(fm.cg_to_wheel_m, 0.0)

	if warp_n < 8:
		rig.animate(
			fm.out_rpm_norm, fm.out_ab_level, fm.gear_pos, dt * float(maxi(steps_done, 1)),
			fm.out_ail_l_rad, fm.out_ail_r_rad, fm.out_elev_rad, fm.out_rud_rad, fm.flaps_deg, fm.out_sb_pos
		)
	else:
		rig.sync_gear(fm.gear_pos)


func _process(dt: float) -> void:
	if state == State.PAUSE:
		return
	if state == State.MENU:
		turntable.rotation.y += dt * 0.34
		hangar_rig.animate(0.35, 0.15, 1.0, dt)
		var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
		var dist := float(spec["turntable_dist"])
		cam.fov = 58.0
		cam.global_position = Vector3(0.0, 3.6, dist)
		cam.look_at(Vector3(0.0, 1.45, 0.0), Vector3.UP)
		return

	var warp_cur := TIME_WARPS[_time_warp_idx]
	var alpha := 1.0 if warp_cur > 1 else clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var ren_pos := _prev_pos.lerp(_cur_pos, alpha)
	var ren_basis := Basis(_prev_basis.get_rotation_quaternion().slerp(_cur_basis.get_rotation_quaternion(), alpha)).orthonormalized()
	var ren_cg_h := lerpf(_prev_cg_h, _cur_cg_h, alpha)
	var ren_cg_world := ren_pos + Vector3(0.0, ren_cg_h, 0.0)
	var ren_rig_origin := ren_cg_world + ren_basis * Vector3(0.0, -ren_cg_h, 0.0)
	rig.global_transform = Transform3D(ren_basis, ren_rig_origin)
	if warp_cur < 8:
		var hg := maxf(world.height(ren_pos.x, ren_pos.z), WorldBuilder.SEA_LEVEL)
		blob_shadow.visible = true
		blob_shadow.global_position = Vector3(ren_pos.x, hg + 0.16, ren_pos.z)
		var sc := clampf(1.0 - maxf(ren_pos.y - hg, 0.0) / 140.0, 0.25, 1.0)
		blob_shadow.scale = Vector3(sc, 1.0, sc)
	else:
		blob_shadow.visible = false

	world.set_warp_lod(warp_cur)
	if warp_cur < 8:
		world.update_props(dt, fm.wind, ren_pos)
	if _crash_timer > 0.0:
		_crash_timer -= dt
		if _crash_timer <= 0.0 and fm.crashed and state == State.FLY:
			_show_crash_overlay()
	_update_camera(dt, ren_pos, ren_basis, ren_cg_h, ren_rig_origin)
	world.update_altitude_lod(cam.global_position, _weather_idx)
	if absf(fm.flaps_deg - _prev_flaps_deg) > 0.15:
		_flaps_snd_t = 0.25
		_prev_flaps_deg = fm.flaps_deg
	_flaps_snd_t = maxf(_flaps_snd_t - dt, 0.0)
	audio.in_cockpit = (_cam_mode == 0)
	audio.rpm_norm = fm.out_rpm_norm
	audio.throttle = fm.throttle
	audio.ias_kt = fm.out_ias_kt
	audio.ab_level = fm.out_ab_level
	audio.buffet = fm.out_buffet
	audio.gear_moving = bool(fm.spec["retractable_gear"]) and not fm.gear_jammed and fm.gear_pos > 0.03 and fm.gear_pos < 0.97
	audio.flaps_moving = _flaps_snd_t > 0.0
	audio.stall = fm.out_stall
	recorder.tick_status(dt)
	hud.cam_mode = _cam_mode
	hud.cam_name = CAM_NAMES[_cam_mode]
	hud.render_basis = ren_basis
	hud._has_render_basis = true
	hud.touch_active = _touch_enabled()
	hud.mcp_open = ap_panel.panel_open
	_hud_warp_t += dt
	if warp_cur < 8 or _hud_warp_t >= 0.066:
		hud.refresh(_hud_warp_t)
		_hud_warp_t = 0.0
		ap_panel.refresh_live()
	if _touch_enabled():
		touch.gear_down = fm.gear_cmd
		touch.gear_retractable = bool(fm.spec["retractable_gear"])
		touch.flaps_deg = fm.flaps_deg
		touch.speedbrake_on = fm.speedbrake
		touch.assist_on = (fm.mode == JSBSimClient.Mode.ASSIST)
		touch.cam_label = ["F1", "F2", "F3", "F4", "F5"][_cam_mode]
		touch.hud_label = CockpitHUD.DECLUTTER_NAMES[hud.declutter_mode]
		touch.throttle_val = fm.throttle


func _snap_camera() -> void:
	var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
	_cam_yaw = fm.yaw_angle()
	var back := Vector3(-sin(_cam_yaw), 0.0, cos(_cam_yaw))
	cam.global_position = fm.pos + back * float(spec["cam_dist"]) + Vector3(0, float(spec["cam_height"]), 0)
	cam.look_at(fm.pos + Vector3(0, 1.4, 0), Vector3.UP)


func _update_camera(dt: float, ren_pos: Vector3, ren_basis: Basis, h_cg: float, rig_origin: Vector3) -> void:
	var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
	_shake_t += dt * 32.0
	rig.set_cockpit_hidden(_cam_mode == 0)

	var v_ratio := clampf(fm.out_speed / maxf(float(spec["v_ref"]) * 1.2, 40.0), 0.0, 1.3)
	var target_fov := 64.0 + v_ratio * 10.0 + fm.out_ab_level * 5.0
	if _cam_mode == 2:
		# Flyby hafif telefoto
		target_fov = 46.0
	cam.fov = lerpf(cam.fov, target_fov, 1.0 - exp(-4.0 * dt))

	var vib := fm.out_buffet * 0.11 + _td_shake
	var shake := Vector3(sin(_shake_t * 1.3), cos(_shake_t * 1.7), 0.0) * vib

	# Dinamik görüş mesafesi: irtifaya göre ufuk çizgisi (ön taraftaki arazi ASLA kesilmez!)
	var base_far := 28000.0 if settings.graphics_quality == 0 else (42000.0 if settings.graphics_quality == 1 else 65000.0)
	var alt_m := maxf(ren_pos.y, 0.0)
	var horizon_m := sqrt(2.0 * 6371000.0 * maxf(alt_m, 40.0))
	cam.far = clampf(maxf(base_far, horizon_m * 0.72 + 18000.0), base_far, 160000.0)
	var ext_near := 2.4 if alt_m > 1800.0 else 0.8

	var look_h := h_cg if h_cg > 0.05 else 1.2
	var fwd_r := -ren_basis.z
	var yaw := atan2(fwd_r.x, -fwd_r.z)
	var pitch_r := asin(clampf(fwd_r.y, -1.0, 1.0))

	match _cam_mode:
		0: # F1 3B Kokpit + mouse-look + G-kuvveti kafa ataleti
			cam.near = 0.25
			var head_g := Vector3(
				clampf(-fm.in_roll * 0.025, -0.04, 0.04),
				clampf(-(fm.out_g - 1.0) * 0.018, -0.055, 0.045),
				clampf(fm.throttle * 0.012, 0.0, 0.025)
			)
			var head_b := Basis(Vector3.UP, _look_yaw) * Basis(Vector3.RIGHT, _look_pitch)
			cam.global_transform = Transform3D(ren_basis * head_b, rig_origin + ren_basis * (Vector3(spec["cockpit_pos"]) + head_g + shake * 0.10))
			rig.update_cockpit(fm, dt)
		1: # F2 Serbest Harici Orbit (ofset yumuşatma -> hızda sıfır titreme!)
			cam.near = ext_near
			var ox := cos(_orbit_pitch) * sin(_orbit_yaw) * _orbit_dist
			var oy := sin(_orbit_pitch) * _orbit_dist
			var oz := cos(_orbit_pitch) * cos(_orbit_yaw) * _orbit_dist
			var want_off := Vector3(ox, maxf(oy, -2.0), oz)
			if not _cam_off_init:
				_cam_off_smooth = want_off
				_cam_off_init = true
			else:
				_cam_off_smooth = _cam_off_smooth.lerp(want_off, 1.0 - exp(-12.0 * dt))
			var want := ren_pos + _cam_off_smooth
			var gh := maxf(world.height(want.x, want.z), WorldBuilder.SEA_LEVEL) + 1.5
			want.y = maxf(want.y, gh)
			cam.global_position = want
			cam.look_at(ren_pos + Vector3(0, look_h, 0), Vector3.UP)
		2: # F3 Flyby
			cam.near = ext_near
			cam.global_position = _flyby_anchor
			if ren_pos.distance_squared_to(_flyby_anchor) > 1.0:
				cam.look_at(ren_pos + Vector3(0, look_h, 0), Vector3.UP)
		4: # F5 Burun
			cam.near = 0.25
			cam.global_transform = Transform3D(ren_basis, rig_origin + ren_basis * (Vector3(spec["nose_pos"]) + shake * 0.14))
		_: # F4 Dinamik Takip (ofset yumuşatmalı, hız-gecikme titremesi sıfır!)
			cam.near = ext_near
			_cam_yaw = lerp_angle(_cam_yaw, yaw, 1.0 - exp(-3.8 * dt))
			var back := Vector3(-sin(_cam_yaw), 0.0, cos(_cam_yaw))
			var g_lag := clampf((fm.out_g - 1.0) * 0.35, -0.8, 1.6)
			var climb_off := clampf(pitch_r * 2.2, -1.6, 2.2)
			var want_off := back * (float(spec["cam_dist"]) + g_lag * 1.1) + Vector3(0, float(spec["cam_height"]) - g_lag * 0.6 - climb_off * 0.35, 0)
			if not _cam_off_init:
				_cam_off_smooth = want_off
				_cam_off_init = true
			else:
				_cam_off_smooth = _cam_off_smooth.lerp(want_off, 1.0 - exp(-8.0 * dt))
			var want := ren_pos + _cam_off_smooth + shake
			var gh := maxf(world.height(want.x, want.z), WorldBuilder.SEA_LEVEL) + 2.5
			want.y = maxf(want.y, gh)
			cam.global_position = want
			var lead := ren_pos + fwd_r * (2.5 + v_ratio * 2.0) + Vector3(0, look_h, 0)
			cam.look_at(lead, Vector3.UP)
