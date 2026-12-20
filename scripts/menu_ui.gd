class_name MenuUI
extends CanvasLayer
## S13 Scandinavian Cockpit temalı Responsive Hangar Ana Menüsü (#060708 / #111317 / #252A33 / #D4AF37).

signal aircraft_selected(idx: int)
signal launch_requested(aircraft_idx: int, start_mode: int, assist_mode: int, weather_idx: int, time_idx: int)
signal preview_env_changed(weather_idx: int, time_idx: int)
signal update_requested
signal settings_requested

const C_PANEL := Color("111317e8")
const C_ELEV := Color("1a1d23")
const C_BORDER := Color("252a33")
const C_INK := Color("f2f4f7")
const C_MUTED := Color("8e96a4")
const C_GOLD := Color("d4af37")
const C_VOID := Color("060708")

var aircraft_idx := 1    # P-51D Mustang varsayılan!
var start_mode := 1      # 0: Pistte Kalkış, 1: Havada Başla
var assist_mode := 0     # 0: DCS SIM (HAM PFM), 1: EĞİTİM (ASSIST)
var weather_idx := 0     # 0: Açık, 1: Rüzgarlı, 2: Sisli
var time_idx := 0        # 0: Gündüz, 1: Gün Batımı, 2: Gece

var _root: Control
var _left_panel: PanelContainer
var _right_panel: PanelContainer
var _fleet_btns: Array[Button] = []
var _fleet_scroll: ScrollContainer
var _spec_name: Label
var _spec_role: Label
var _spec_nums: Label
var _stat_tracks: Array[ColorRect] = []
var _stat_bars: Array[ColorRect] = []
var _opt_start: OptionButton
var _opt_assist: Button
var _opt_weather: Button
var _opt_time: Button
var _btn_update: Button
var _btn_settings: Button
var _btn_quit: Button
var _btn_go: Button
var _sub_lbl: Label
var _is_mobile := false
var _track_w := 240.0

const ASSIST_LABELS := ["SIM 6-DOF", "ASSIST"]
const WEATHER_LABELS := ["AÇIK", "RÜZGARLI", "SİSLİ"]
const TIME_LABELS := ["GÜNDÜZ", "GÜN BATIMI", "GECE"]


func _ready() -> void:
	_is_mobile = OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile")
	_build_ui()
	_layout_responsive()
	_refresh()


func set_backend_label(name_: String) -> void:
	if _sub_lbl != null:
		var platform_tag := "ANDROID" if _is_mobile else "LIN / GL 3.3"
		_sub_lbl.text = "·  %s  ·  %s" % [name_, platform_tag]


func _make_box(bg: Color, border := C_BORDER, bw := 1, rad := 2, px := 12, py := 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(rad)
	sb.content_margin_left = px
	sb.content_margin_right = px
	sb.content_margin_top = py
	sb.content_margin_bottom = py
	return sb


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.resized.connect(_layout_responsive)
	add_child(_root)

	# Üst başlık şeridi
	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_bottom = 60
	top.add_theme_stylebox_override("panel", _make_box(Color("060708d4"), C_BORDER, 1, 0, 14, 8))
	_root.add_child(top)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 10)
	top.add_child(th)

	var title := Label.new()
	title.text = "SKYLINE SIM"
	title.add_theme_font_size_override("font_size", 22 if _is_mobile else 24)
	title.add_theme_color_override("font_color", C_INK)
	th.add_child(title)

	_sub_lbl = Label.new()
	_sub_lbl.text = "·  %s  ·  %s" % ["PFM 240Hz" if _is_mobile else "JSBSIM 1.3.3", "ANDROID" if _is_mobile else "LIN / GL 3.3"]
	_sub_lbl.add_theme_font_size_override("font_size", 11)
	_sub_lbl.add_theme_color_override("font_color", C_MUTED)
	_sub_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(_sub_lbl)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.add_child(spacer)

	if not _is_mobile:
		var hint := Label.new()
		hint.text = "F1 Kokpit · P Harita · W/S Pitch · A/D Roll · Shift/Ctrl Gaz"
		hint.add_theme_font_size_override("font_size", 11)
		hint.add_theme_color_override("font_color", C_MUTED)
		hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		th.add_child(hint)

	_btn_settings = Button.new()
	_btn_settings.text = "⚙ AYARLAR"
	_btn_settings.custom_minimum_size = Vector2(118 if _is_mobile else 112, 42)
	_btn_settings.add_theme_font_size_override("font_size", 12)
	_btn_settings.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2, 10, 6))
	_btn_settings.add_theme_stylebox_override("hover", _make_box(Color("262932"), C_GOLD, 1, 2, 10, 6))
	_btn_settings.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2, 10, 6))
	_btn_settings.add_theme_color_override("font_color", C_INK)
	_btn_settings.pressed.connect(func(): settings_requested.emit())
	th.add_child(_btn_settings)

	_btn_update = Button.new()
	_btn_update.text = "↻ v%s" % AppUpdater.CURRENT_NAME if _is_mobile else "↻ GÜNCELLE · v%s" % AppUpdater.CURRENT_NAME
	_btn_update.custom_minimum_size = Vector2(96 if _is_mobile else 154, 42)
	_btn_update.add_theme_font_size_override("font_size", 12)
	_btn_update.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_GOLD, 1, 2, 10, 6))
	_btn_update.add_theme_stylebox_override("hover", _make_box(Color("262932"), C_GOLD, 1, 2, 10, 6))
	_btn_update.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2, 10, 6))
	_btn_update.add_theme_color_override("font_color", C_GOLD)
	_btn_update.add_theme_color_override("font_hover_color", C_INK)
	_btn_update.pressed.connect(func(): update_requested.emit())
	th.add_child(_btn_update)

	# Sol uçak seçim listesi
	_left_panel = PanelContainer.new()
	_left_panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_left_panel.offset_top = 72
	_left_panel.offset_bottom = -84
	_left_panel.add_theme_stylebox_override("panel", _make_box(C_PANEL, C_BORDER, 1, 2, 10, 10))
	_root.add_child(_left_panel)

	var lv_outer := VBoxContainer.new()
	lv_outer.add_theme_constant_override("separation", 6)
	_left_panel.add_child(lv_outer)

	var lh := Label.new()
	lh.text = "FİLO SEÇİMİ (%d)" % AircraftData.FLEET.size()
	lh.add_theme_font_size_override("font_size", 11)
	lh.add_theme_color_override("font_color", C_MUTED)
	lv_outer.add_child(lh)

	_fleet_scroll = ScrollContainer.new()
	_fleet_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_fleet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lv_outer.add_child(_fleet_scroll)

	var lv := VBoxContainer.new()
	lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lv.add_theme_constant_override("separation", 5)
	_fleet_scroll.add_child(lv)

	for i in AircraftData.FLEET.size():
		var s: Dictionary = AircraftData.FLEET[i]
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 48)
		btn.text = "%s\n%s" % [str(s["name"]), str(s["role"])]
		btn.clip_text = true
		btn.add_theme_font_size_override("font_size", 12)
		btn.pressed.connect(func():
			aircraft_idx = i
			_refresh()
			aircraft_selected.emit(i))
		lv.add_child(btn)
		_fleet_btns.append(btn)

	# Sağ uçak teknik özellik paneli
	_right_panel = PanelContainer.new()
	_right_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	_right_panel.offset_top = 72
	_right_panel.offset_bottom = -84
	_right_panel.add_theme_stylebox_override("panel", _make_box(C_PANEL, C_BORDER, 1, 2, 14, 12))
	_root.add_child(_right_panel)

	var rscroll := ScrollContainer.new()
	rscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_right_panel.add_child(rscroll)

	var rv := VBoxContainer.new()
	rv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rv.add_theme_constant_override("separation", 8)
	rscroll.add_child(rv)

	_spec_role = Label.new()
	_spec_role.add_theme_font_size_override("font_size", 10)
	_spec_role.add_theme_color_override("font_color", C_GOLD)
	_spec_role.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rv.add_child(_spec_role)

	_spec_name = Label.new()
	_spec_name.add_theme_font_size_override("font_size", 22 if _is_mobile else 25)
	_spec_name.add_theme_color_override("font_color", C_INK)
	_spec_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rv.add_child(_spec_name)

	var sep := ColorRect.new()
	sep.color = C_BORDER
	sep.custom_minimum_size = Vector2(0, 1)
	rv.add_child(sep)

	_spec_nums = Label.new()
	_spec_nums.add_theme_font_size_override("font_size", 12)
	_spec_nums.add_theme_color_override("font_color", C_MUTED)
	rv.add_child(_spec_nums)

	for lbl_txt in ["HIZ", "ÇEVİKLİK", "TIRMANIŞ", "MENZİL"]:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 3)
		var lb := Label.new()
		lb.text = lbl_txt
		lb.add_theme_font_size_override("font_size", 10)
		lb.add_theme_color_override("font_color", C_MUTED)
		row.add_child(lb)
		var track := ColorRect.new()
		track.color = Color("252a33")
		track.custom_minimum_size = Vector2(_track_w, 3)
		var fill := ColorRect.new()
		fill.color = C_GOLD
		fill.position = Vector2.ZERO
		fill.size = Vector2(_track_w * 0.5, 3)
		track.add_child(fill)
		row.add_child(track)
		rv.add_child(row)
		_stat_tracks.append(track)
		_stat_bars.append(fill)

	# Alt dock kontrol şeridi
	var bot := PanelContainer.new()
	bot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot.offset_top = -72
	bot.add_theme_stylebox_override("panel", _make_box(Color("060708ee"), C_BORDER, 1, 0, 12, 8))
	_root.add_child(bot)

	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 8)
	bot.add_child(bh)

	_opt_start = OptionButton.new()
	_opt_start.custom_minimum_size = Vector2(180 if _is_mobile else 210, 48)
	_opt_start.clip_text = true
	_opt_start.add_theme_font_size_override("font_size", 12)
	_opt_start.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_GOLD, 1, 2, 10, 6))
	_opt_start.add_theme_stylebox_override("hover", _make_box(Color("232730"), C_GOLD, 1, 2, 10, 6))
	_opt_start.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2, 10, 6))
	_opt_start.add_theme_color_override("font_color", C_INK)
	for sp in WorldBuilder.SPAWNS:
		_opt_start.add_item(str(sp["label"]))
	_opt_start.selected = start_mode
	_opt_start.item_selected.connect(func(idx: int):
		start_mode = idx
		_refresh())
	bh.add_child(_opt_start)

	_opt_assist = _make_dock_btn(bh, func(): assist_mode = (assist_mode + 1) % ASSIST_LABELS.size(); _refresh())
	_opt_weather = _make_dock_btn(bh, func():
		weather_idx = (weather_idx + 1) % WEATHER_LABELS.size()
		_refresh()
		preview_env_changed.emit(weather_idx, time_idx))
	_opt_time = _make_dock_btn(bh, func():
		time_idx = (time_idx + 1) % TIME_LABELS.size()
		_refresh()
		preview_env_changed.emit(weather_idx, time_idx))

	var bsp := Control.new()
	bsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bh.add_child(bsp)

	_btn_quit = Button.new()
	_btn_quit.text = "ÇIKIŞ"
	_btn_quit.custom_minimum_size = Vector2(78 if _is_mobile else 92, 48)
	_btn_quit.add_theme_font_size_override("font_size", 12)
	_btn_quit.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2, 10, 6))
	_btn_quit.add_theme_stylebox_override("hover", _make_box(Color("252a33"), C_MUTED, 1, 2, 10, 6))
	_btn_quit.add_theme_color_override("font_color", C_MUTED)
	_btn_quit.pressed.connect(func(): get_tree().quit())
	bh.add_child(_btn_quit)

	_btn_go = Button.new()
	_btn_go.text = "UÇUŞA BAŞLA"
	_btn_go.custom_minimum_size = Vector2(158 if _is_mobile else 186, 48)
	_btn_go.add_theme_font_size_override("font_size", 14 if _is_mobile else 15)
	_btn_go.add_theme_stylebox_override("normal", _make_box(C_GOLD, C_GOLD, 1, 2, 12, 6))
	_btn_go.add_theme_stylebox_override("hover", _make_box(Color("e2c155"), C_GOLD, 1, 2, 12, 6))
	_btn_go.add_theme_stylebox_override("pressed", _make_box(Color("b89427"), C_GOLD, 1, 2, 12, 6))
	_btn_go.add_theme_color_override("font_color", C_VOID)
	_btn_go.add_theme_color_override("font_hover_color", C_VOID)
	_btn_go.add_theme_color_override("font_pressed_color", C_VOID)
	_btn_go.pressed.connect(func(): launch_requested.emit(aircraft_idx, start_mode, assist_mode, weather_idx, time_idx))
	bh.add_child(_btn_go)


func _layout_responsive() -> void:
	if _root == null or _left_panel == null or _right_panel == null:
		return
	var sz := _root.size
	if sz.x < 100.0:
		return
	var side_w := clampf(sz.x * 0.225, 210.0, 306.0)
	var edge := clampf(sz.x * 0.015, 12.0, 22.0)
	_left_panel.offset_left = edge
	_left_panel.offset_right = edge + side_w
	_right_panel.offset_right = -edge
	_right_panel.offset_left = -edge - side_w
	_track_w = maxf(side_w - 40.0, 140.0)
	for tr in _stat_tracks:
		tr.custom_minimum_size = Vector2(_track_w, 3)
	_update_stat_bars()


func _make_dock_btn(parent: Node, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(102 if _is_mobile else 132, 48)
	b.add_theme_font_size_override("font_size", 11 if _is_mobile else 12)
	b.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2, 8, 5))
	b.add_theme_stylebox_override("hover", _make_box(Color("232730"), C_GOLD, 1, 2, 8, 5))
	b.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2, 8, 5))
	b.add_theme_color_override("font_color", C_INK)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _update_stat_bars() -> void:
	if _stat_bars.size() < 4 or aircraft_idx < 0 or aircraft_idx >= AircraftData.FLEET.size():
		return
	var s: Dictionary = AircraftData.FLEET[aircraft_idx]
	var vals := [float(s["stat_speed"]), float(s["stat_agility"]), float(s["stat_climb"]), float(s["stat_range"])]
	for i in 4:
		_stat_bars[i].size = Vector2(_track_w * vals[i], 3.0)


func _refresh() -> void:
	for i in _fleet_btns.size():
		var active := (i == aircraft_idx)
		var b := _fleet_btns[i]
		var sb := _make_box(C_ELEV if active else Color("0d0f13"), C_GOLD if active else C_BORDER, 1, 2, 10, 6)
		if active:
			sb.border_width_left = 3
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", _make_box(Color("22262f"), C_GOLD, 1, 2, 10, 6))
		b.add_theme_color_override("font_color", C_INK if active else C_MUTED)

	if _fleet_scroll != null and aircraft_idx >= 0 and aircraft_idx < _fleet_btns.size():
		_fleet_scroll.ensure_control_visible(_fleet_btns[aircraft_idx])

	var s: Dictionary = AircraftData.FLEET[aircraft_idx]
	_spec_role.text = str(s["role"])
	_spec_name.text = str(s["name"])
	var thrust_str := ""
	if str(s["engine"]) == "jet":
		if float(s["thrust_ab_n"]) > float(s["thrust_dry_n"]) + 1.0:
			thrust_str = "%.1f kN AB" % (float(s["thrust_ab_n"]) / 1000.0)
		else:
			thrust_str = "%.1f kN" % (float(s["thrust_dry_n"]) / 1000.0)
	else:
		thrust_str = "%d hp" % int(float(s["power_sl_w"]) / 745.7)
	_spec_nums.text = "AZAMİ HIZ   %d kt (M %.2f)\nKÜTLE       %d kg\nKANAT       %.1f m²\nİTKİ / GÜÇ  %s\nTAKIM       %s" % [
		int(s["v_max_kt"]), float(s["m_crit"]), int(s["mass"]), float(s["wing_area"]),
		thrust_str,
		"KATLANIR" if bool(s["retractable_gear"]) else "SABİT"
	]
	_update_stat_bars()

	if _opt_start.selected != start_mode:
		_opt_start.selected = clampi(start_mode, 0, WorldBuilder.SPAWNS.size() - 1)
	_opt_assist.text = "MOD\n" + ASSIST_LABELS[assist_mode]
	_opt_weather.text = "HAVA\n" + WEATHER_LABELS[weather_idx]
	_opt_time.text = "SAAT\n" + TIME_LABELS[time_idx]


func _unhandled_key_input(ev: InputEvent) -> void:
	if not visible or not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	match ev.keycode:
		KEY_UP:
			aircraft_idx = (aircraft_idx - 1 + AircraftData.FLEET.size()) % AircraftData.FLEET.size()
			_refresh()
			aircraft_selected.emit(aircraft_idx)
		KEY_DOWN:
			aircraft_idx = (aircraft_idx + 1) % AircraftData.FLEET.size()
			_refresh()
			aircraft_selected.emit(aircraft_idx)
		KEY_ENTER, KEY_KP_ENTER:
			launch_requested.emit(aircraft_idx, start_mode, assist_mode, weather_idx, time_idx)
		KEY_ESCAPE:
			get_tree().quit()
