class_name AutopilotPanel
extends CanvasLayer
## Garmin G1000 FMA (üst tek şerit) + FlyByWire A32NX FCU / Boeing MCP (açılır otopilot paneli).
## Renk kuralı: Aktif=#00E054 (yeşil), Armed=#F0F4F8 (beyaz), Seçili=#00D4FF (cyan), DISC=#FF3B30 (kırmızı).

signal time_warp_clicked

var ap: Autopilot
var fm: JSBSimClient
var plan: FlightPlan
var panel_open := false
var time_warp := 1

var _fma: Control
var _mcp_wrap: PanelContainer
var _lbl_spd: Label
var _lbl_hdg: Label
var _lbl_alt: Label
var _lbl_vs: Label
var _btn_at: Button
var _btn_hdg: Button
var _btn_lnav: Button
var _btn_alt: Button
var _btn_vs: Button
var _btn_flch: Button
var _btn_vnav: Button
var _btn_apr: Button
var _btn_ils: Button
var _btn_ap: Button
var _btn_fd: Button
var _btn_disc: Button
var _btn_toggle: Button
var _btn_warp: Button
var _btn_autoland: Button
var _world: WorldBuilder


func _ready() -> void:
	layer = 14
	visible = false
	_build_fma()
	_build_mcp()


func setup(autopilot: Autopilot, client: JSBSimClient, flight_plan: FlightPlan, world: WorldBuilder = null) -> void:
	ap = autopilot
	fm = client
	plan = flight_plan
	_world = world


func toggle_panel() -> void:
	panel_open = not panel_open
	if _mcp_wrap != null:
		_mcp_wrap.visible = panel_open
	if _btn_toggle != null:
		_btn_toggle.text = "MCP ▾" if panel_open else "MCP ▴"


func _build_fma() -> void:
	# Garmin G1000 / Airbus FMA — ekranın en üst ortasında tek ince şerit (460x32)
	_fma = Control.new()
	_fma.anchor_left = 0.5
	_fma.anchor_right = 0.5
	_fma.anchor_top = 0.0
	_fma.anchor_bottom = 0.0
	_fma.offset_left = -230.0
	_fma.offset_right = 230.0
	_fma.offset_top = 6.0
	_fma.offset_bottom = 38.0
	_fma.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fma.draw.connect(_draw_fma)
	add_child(_fma)


func _build_mcp() -> void:
	# Alt ortada kompakt açılır/kapanır MCP / FCU çubuğu
	var anchor := Control.new()
	anchor.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	anchor.offset_top = -124
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(anchor)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor.add_child(center)

	var outer_vb := VBoxContainer.new()
	outer_vb.add_theme_constant_override("separation", 3)
	outer_vb.alignment = BoxContainer.ALIGNMENT_END
	outer_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(outer_vb)

	# Üst küçük açma/kapama sekmesi + Time Warp butonu
	var tab_hb := HBoxContainer.new()
	tab_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	tab_hb.add_theme_constant_override("separation", 6)
	tab_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_vb.add_child(tab_hb)
	_btn_toggle = AvionicsTheme.make_button("MCP ▾" if panel_open else "MCP ▴", AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(84, 22), 10, true)
	_btn_toggle.pressed.connect(toggle_panel)
	tab_hb.add_child(_btn_toggle)
	_btn_warp = AvionicsTheme.make_button("1x", AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER, AvionicsTheme.C_CYAN, Vector2(46, 22), 10, true)
	_btn_warp.pressed.connect(func(): time_warp_clicked.emit())
	tab_hb.add_child(_btn_warp)
	_btn_autoland = AvionicsTheme.make_button("AUTOLAND", AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER, AvionicsTheme.C_AMBER, Vector2(88, 22), 10, true)
	_btn_autoland.pressed.connect(func():
		if ap != null and fm != null:
			ap.toggle_autoland(fm, _world, plan)
			_refresh())
	tab_hb.add_child(_btn_autoland)

	_mcp_wrap = PanelContainer.new()
	_mcp_wrap.visible = panel_open
	_mcp_wrap.add_theme_stylebox_override("panel", AvionicsTheme.box(AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER_HI, 1, 4, 10, 8))
	outer_vb.add_child(_mcp_wrap)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	_mcp_wrap.add_child(hb)

	# 1) SPD / A/T
	var col_spd := _make_knob_col(hb, "IAS KT", func(): return "%03d" % int(round(ap.target_ias_kt)) if ap != null else "180",
		func(d: int): if ap != null: ap.target_ias_kt = clampf(ap.target_ias_kt + d * 5.0, 70.0, 620.0); _refresh())
	_lbl_spd = col_spd["val"]
	_btn_at = AvionicsTheme.make_button("A/T", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(68, 26), 10, true)
	_btn_at.pressed.connect(func(): if ap != null: ap.set_at(not ap.at_on, fm); _refresh())
	col_spd["box"].add_child(_btn_at)

	hb.add_child(_vsep())

	# 2) HDG / LNAV
	var col_hdg := _make_knob_col(hb, "HDG TRK", func(): return "%03d°" % (int(round(ap.target_hdg_deg)) % 360) if ap != null else "060°",
		func(d: int): if ap != null: ap.target_hdg_deg = fposmod(ap.target_hdg_deg + d * 5.0, 360.0); _refresh())
	_lbl_hdg = col_hdg["val"]
	var h_btns := HBoxContainer.new()
	h_btns.add_theme_constant_override("separation", 4)
	_btn_hdg = AvionicsTheme.make_button("HDG", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(46, 26), 10, true)
	_btn_hdg.pressed.connect(func():
		if ap != null:
			ap.set_lat_mode(Autopilot.LatMode.ROL if ap.lat_mode == Autopilot.LatMode.HDG else Autopilot.LatMode.HDG, fm)
			_refresh())
	_btn_lnav = AvionicsTheme.make_button("LNAV", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(48, 26), 10, true)
	_btn_lnav.pressed.connect(func():
		if ap != null:
			ap.set_lat_mode(Autopilot.LatMode.ROL if ap.lat_mode == Autopilot.LatMode.LNAV else Autopilot.LatMode.LNAV, fm)
			_refresh())
	h_btns.add_child(_btn_hdg)
	h_btns.add_child(_btn_lnav)
	col_hdg["box"].add_child(h_btns)

	hb.add_child(_vsep())

	# 3) ALT / FLCH / VNAV
	var col_alt := _make_knob_col(hb, "ALT FT", func(): return "%05d" % int(round(ap.target_alt_ft)) if ap != null else "03000",
		func(d: int): if ap != null: ap.target_alt_ft = clampf(ap.target_alt_ft + d * 500.0, 500.0, 45000.0); _refresh())
	_lbl_alt = col_alt["val"]
	var a_btns := HBoxContainer.new()
	a_btns.add_theme_constant_override("separation", 3)
	_btn_alt = AvionicsTheme.make_button("ALT", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(42, 26), 10, true)
	_btn_alt.pressed.connect(func():
		if ap != null:
			ap.set_vert_mode(Autopilot.VertMode.PIT if ap.vert_mode == Autopilot.VertMode.ALT else Autopilot.VertMode.ALT, fm)
			_refresh())
	_btn_flch = AvionicsTheme.make_button("FLCH", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(44, 26), 10, true)
	_btn_flch.pressed.connect(func():
		if ap != null:
			ap.set_vert_mode(Autopilot.VertMode.ALT if ap.vert_mode == Autopilot.VertMode.FLCH else Autopilot.VertMode.FLCH, fm)
			_refresh())
	_btn_vnav = AvionicsTheme.make_button("VNAV", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(44, 26), 10, true)
	_btn_vnav.pressed.connect(func():
		if ap != null:
			ap.set_vert_mode(Autopilot.VertMode.ALT if ap.vert_mode == Autopilot.VertMode.VNAV else Autopilot.VertMode.VNAV, fm)
			_refresh())
	a_btns.add_child(_btn_alt)
	a_btns.add_child(_btn_flch)
	a_btns.add_child(_btn_vnav)
	col_alt["box"].add_child(a_btns)

	hb.add_child(_vsep())

	# 4) VS FPM
	var col_vs := _make_knob_col(hb, "V/S FPM", func(): return "%+05d" % int(round(ap.target_vs_fpm)) if ap != null else "+0000",
		func(d: int): if ap != null: ap.target_vs_fpm = clampf(ap.target_vs_fpm + d * 200.0, -4000.0, 4000.0); _refresh())
	_lbl_vs = col_vs["val"]
	_btn_vs = AvionicsTheme.make_button("V/S", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(76, 26), 10, true)
	_btn_vs.pressed.connect(func():
		if ap != null:
			ap.set_vert_mode(Autopilot.VertMode.ALT if ap.vert_mode == Autopilot.VertMode.VS else Autopilot.VertMode.VS, fm)
			_refresh())
	col_vs["box"].add_child(_btn_vs)

	hb.add_child(_vsep())

	# 5) APR / ILS Pist Seçici
	var apr_vb := VBoxContainer.new()
	apr_vb.add_theme_constant_override("separation", 4)
	_btn_ils = AvionicsTheme.make_button("LTFJ 06L", AvionicsTheme.C_BG, AvionicsTheme.C_BORDER, AvionicsTheme.C_CYAN, Vector2(82, 26), 10, true)
	_btn_ils.pressed.connect(func(): if ap != null: ap.cycle_ils(); _refresh())
	_btn_apr = AvionicsTheme.make_button("APR ILS", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(82, 26), 10, true)
	_btn_apr.pressed.connect(func(): if ap != null: ap.toggle_apr(fm); _refresh())
	var apr_lbl := Label.new()
	apr_lbl.text = "APPROACH"
	apr_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	apr_lbl.add_theme_font_override("font", AvionicsTheme.font_bold())
	apr_lbl.add_theme_font_size_override("font_size", 9)
	apr_lbl.add_theme_color_override("font_color", AvionicsTheme.C_MUTED)
	apr_vb.add_child(apr_lbl)
	apr_vb.add_child(_btn_ils)
	apr_vb.add_child(_btn_apr)
	hb.add_child(apr_vb)

	hb.add_child(_vsep())

	# 6) Master AP / FD / Kırmızı AP DISC
	var m_vb := VBoxContainer.new()
	m_vb.add_theme_constant_override("separation", 4)
	var m_top := HBoxContainer.new()
	m_top.add_theme_constant_override("separation", 4)
	_btn_ap = AvionicsTheme.make_button("AP", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(54, 34), 12, true)
	_btn_ap.pressed.connect(func(): if ap != null: ap.toggle_ap(fm); _refresh())
	_btn_fd = AvionicsTheme.make_button("FD", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(46, 34), 11, true)
	_btn_fd.pressed.connect(func(): if ap != null: ap.set_fd(not ap.fd_on, fm); _refresh())
	m_top.add_child(_btn_ap)
	m_top.add_child(_btn_fd)
	_btn_disc = AvionicsTheme.make_button("AP DISC", Color("3a1212"), AvionicsTheme.C_RED, AvionicsTheme.C_RED, Vector2(104, 24), 10, true)
	_btn_disc.pressed.connect(func(): if ap != null: ap.disengage("PILOT"); _refresh())
	m_vb.add_child(m_top)
	m_vb.add_child(_btn_disc)
	hb.add_child(m_vb)


func _vsep() -> ColorRect:
	var r := ColorRect.new()
	r.color = AvionicsTheme.C_BORDER
	r.custom_minimum_size = Vector2(1, 62)
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return r


func _make_knob_col(parent: Node, title_txt: String, _fmt: Callable, step_cb: Callable) -> Dictionary:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	parent.add_child(vb)

	var tl := Label.new()
	tl.text = title_txt
	tl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tl.add_theme_font_override("font", AvionicsTheme.font_bold())
	tl.add_theme_font_size_override("font_size", 9)
	tl.add_theme_color_override("font_color", AvionicsTheme.C_MUTED)
	vb.add_child(tl)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(row)

	var bm := AvionicsTheme.make_button("−", AvionicsTheme.C_BG, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(24, 24), 12, true)
	bm.pressed.connect(func(): step_cb.call(-4 if Input.is_key_pressed(KEY_SHIFT) else -1))
	row.add_child(bm)

	var val_panel := PanelContainer.new()
	val_panel.add_theme_stylebox_override("panel", AvionicsTheme.box(Color("05070a"), AvionicsTheme.C_BORDER, 1, 2, 6, 2))
	var vl := Label.new()
	vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vl.add_theme_font_override("font", AvionicsTheme.font_mono_bold())
	vl.add_theme_font_size_override("font_size", 13)
	vl.add_theme_color_override("font_color", AvionicsTheme.C_CYAN)
	vl.custom_minimum_size = Vector2(46, 0)
	val_panel.add_child(vl)
	row.add_child(val_panel)

	var bp := AvionicsTheme.make_button("+", AvionicsTheme.C_BG, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(24, 24), 12, true)
	bp.pressed.connect(func(): step_cb.call(4 if Input.is_key_pressed(KEY_SHIFT) else 1))
	row.add_child(bp)

	return {"box": vb, "val": vl}


func set_time_warp_display(mult: int) -> void:
	time_warp = mult
	if _btn_warp != null:
		_btn_warp.text = "%dx" % mult
		var hi := (mult > 1)
		_btn_warp.add_theme_color_override("font_color", AvionicsTheme.C_AMBER if mult >= 8 else (AvionicsTheme.C_ACTIVE if hi else AvionicsTheme.C_CYAN))
		_btn_warp.add_theme_stylebox_override("normal", AvionicsTheme.box(Color("262010") if mult >= 8 else AvionicsTheme.C_BAR, AvionicsTheme.C_AMBER if mult >= 8 else (AvionicsTheme.C_ACTIVE if hi else AvionicsTheme.C_BORDER), 1, 3, 6, 2))


func _paint_btn(b: Button, is_active: bool, is_armed := false, custom_active := AvionicsTheme.C_ACTIVE) -> void:
	if b == null:
		return
	var bd := custom_active if is_active else (AvionicsTheme.C_ARMED if is_armed else AvionicsTheme.C_BORDER)
	var bg := Color(custom_active.r, custom_active.g, custom_active.b, 0.22) if is_active else (Color(0.20, 0.24, 0.30, 0.9) if is_armed else AvionicsTheme.C_ELEV)
	var fg := custom_active if is_active else (AvionicsTheme.C_ARMED if is_armed else AvionicsTheme.C_MUTED)
	b.add_theme_stylebox_override("normal", AvionicsTheme.box(bg, bd, 1, 3, 6, 3))
	b.add_theme_color_override("font_color", fg)


func _refresh() -> void:
	if ap == null:
		return
	_lbl_spd.text = "%03d" % int(round(ap.target_ias_kt))
	_lbl_hdg.text = "%03d°" % (int(round(ap.target_hdg_deg)) % 360)
	_lbl_alt.text = "%05d" % int(round(ap.target_alt_ft))
	_lbl_vs.text = "%+04d" % int(round(ap.target_vs_fpm))
	_btn_ils.text = ap.get_ils_name() if ap.ils_user_selected else "PİST SEÇ"
	_btn_ils.add_theme_color_override("font_color", AvionicsTheme.C_ACTIVE if ap.ils_user_selected else AvionicsTheme.C_AMBER)

	_paint_btn(_btn_at, ap.at_on)
	_paint_btn(_btn_hdg, ap.lat_mode == Autopilot.LatMode.HDG)
	_paint_btn(_btn_lnav, ap.lat_mode == Autopilot.LatMode.LNAV, false, AvionicsTheme.C_MAGENTA)
	_paint_btn(_btn_alt, ap.vert_mode == Autopilot.VertMode.ALT, ap.alt_armed)
	_paint_btn(_btn_flch, ap.vert_mode == Autopilot.VertMode.FLCH)
	_paint_btn(_btn_vnav, ap.vert_mode == Autopilot.VertMode.VNAV, false, AvionicsTheme.C_MAGENTA)
	_paint_btn(_btn_vs, ap.vert_mode == Autopilot.VertMode.VS)
	_paint_btn(_btn_apr, ap.lat_mode == Autopilot.LatMode.LOC and ap.vert_mode in [Autopilot.VertMode.GS, Autopilot.VertMode.FLARE, Autopilot.VertMode.ROLLOUT], ap.apr_armed)
	if _btn_autoland != null:
		var al_active := ap.engaged and (ap.vert_mode in [Autopilot.VertMode.GS, Autopilot.VertMode.FLARE, Autopilot.VertMode.ROLLOUT] or ap.lat_mode == Autopilot.LatMode.LOC)
		var al_armed := ap.engaged and ap.apr_armed and not al_active
		_paint_btn(_btn_autoland, al_active, al_armed)
		_btn_autoland.text = "RLOUT" if ap.vert_mode == Autopilot.VertMode.ROLLOUT else ("FLARE" if ap.vert_mode == Autopilot.VertMode.FLARE else ("AUTOLAND ✓" if (al_active or al_armed) else "AUTOLAND"))
	_paint_btn(_btn_ap, ap.engaged)
	_paint_btn(_btn_fd, ap.fd_on)


func refresh_live() -> void:
	if not visible or ap == null:
		return
	_refresh()
	if _fma != null:
		_fma.queue_redraw()


func _draw_fma() -> void:
	if ap == null:
		return
	var fm_font := AvionicsTheme.font_mono_bold()
	var sz := _fma.size
	_fma.draw_rect(Rect2(Vector2.ZERO, sz), AvionicsTheme.C_BAR)
	_fma.draw_rect(Rect2(Vector2.ZERO, sz), AvionicsTheme.C_BORDER_HI, false, 1.0)
	# 4 Sütun ayıracı: [ A/T 100 ] | [ LAT 110 ] | [ AP / FD 120 ] | [ VERT 130 ] (460px)
	for x in [100.0, 210.0, 330.0]:
		_fma.draw_line(Vector2(x, 4), Vector2(x, sz.y - 4), AvionicsTheme.C_BORDER, 1.0)

	var flash_box := (ap.last_flash_t > 0.0 and fmod(ap.last_flash_t, 0.5) > 0.25)

	# 1) A/T Sütunu
	if ap.at_on:
		_fma.draw_string(fm_font, Vector2(0, 20), "SPD %d" % int(round(ap.target_ias_kt)), HORIZONTAL_ALIGNMENT_CENTER, 100, 11, AvionicsTheme.C_ACTIVE)
	else:
		_fma.draw_string(fm_font, Vector2(0, 20), "A/T OFF", HORIZONTAL_ALIGNMENT_CENTER, 100, 10, AvionicsTheme.C_MUTED)

	# 2) Yatay (LAT) Sütunu
	var lat_txt := ap.lat_label()
	var lat_col := AvionicsTheme.C_ACTIVE if ap.engaged or ap.fd_on else AvionicsTheme.C_MUTED
	if ap.lat_mode == Autopilot.LatMode.LNAV:
		lat_col = AvionicsTheme.C_MAGENTA if ap.engaged else AvionicsTheme.C_ARMED
	_fma.draw_string(fm_font, Vector2(100, 18), lat_txt, HORIZONTAL_ALIGNMENT_CENTER, 110, 12, lat_col)
	if ap.apr_armed and ap.lat_mode != Autopilot.LatMode.LOC:
		_fma.draw_string(fm_font, Vector2(100, 29), "LOC", HORIZONTAL_ALIGNMENT_CENTER, 110, 9, AvionicsTheme.C_ARMED)
	if flash_box and ap.engaged:
		_fma.draw_rect(Rect2(104, 3, 102, 19), AvionicsTheme.C_ACTIVE, false, 1.2)

	# 3) Master AP / FD / DISC
	if ap.disconnect_warn_t > 0.0:
		var blink := fmod(ap.disconnect_warn_t, 0.35) > 0.14
		if blink:
			_fma.draw_rect(Rect2(212, 2, 116, sz.y - 4), AvionicsTheme.C_RED)
		_fma.draw_string(fm_font, Vector2(210, 21), "AP DISC!", HORIZONTAL_ALIGNMENT_CENTER, 120, 12, AvionicsTheme.C_INK if blink else AvionicsTheme.C_RED)
	elif ap.engaged:
		_fma.draw_string(fm_font, Vector2(210, 18), "AP  FD", HORIZONTAL_ALIGNMENT_CENTER, 120, 12, AvionicsTheme.C_ACTIVE)
		_fma.draw_string(fm_font, Vector2(210, 29), "YD ON", HORIZONTAL_ALIGNMENT_CENTER, 120, 9, AvionicsTheme.C_ACTIVE)
	elif ap.fd_on:
		_fma.draw_string(fm_font, Vector2(210, 20), "FD", HORIZONTAL_ALIGNMENT_CENTER, 120, 12, AvionicsTheme.C_ACTIVE)
	else:
		_fma.draw_string(fm_font, Vector2(210, 20), "MANUAL", HORIZONTAL_ALIGNMENT_CENTER, 120, 10, AvionicsTheme.C_MUTED)

	# 4) Dikey (VERT) Sütunu
	var v_txt := ap.vert_label()
	if ap.vert_mode == Autopilot.VertMode.VS:
		v_txt = "VS %+d" % int(round(ap.target_vs_fpm))
	elif ap.vert_mode == Autopilot.VertMode.ALT:
		v_txt = "ALT %d" % int(round(ap.target_alt_ft))
	var v_col := AvionicsTheme.C_ACTIVE if ap.engaged or ap.fd_on else AvionicsTheme.C_MUTED
	if ap.vert_mode == Autopilot.VertMode.VNAV:
		v_col = AvionicsTheme.C_MAGENTA if ap.engaged else AvionicsTheme.C_ARMED
	_fma.draw_string(fm_font, Vector2(330, 18), v_txt, HORIZONTAL_ALIGNMENT_CENTER, 130, 11, v_col)
	var arm_s := ""
	if ap.apr_armed and ap.vert_mode != Autopilot.VertMode.GS:
		arm_s = "GS"
	elif ap.alt_armed:
		arm_s = "ALTS %d" % int(round(ap.target_alt_ft))
	if arm_s != "":
		_fma.draw_string(fm_font, Vector2(330, 29), arm_s, HORIZONTAL_ALIGNMENT_CENTER, 130, 9, AvionicsTheme.C_ARMED)
	if flash_box and ap.engaged:
		_fma.draw_rect(Rect2(334, 3, 122, 19), AvionicsTheme.C_ACTIVE, false, 1.2)
