class_name MenuUI
extends CanvasLayer
## S13 Scandinavian Cockpit temalı Hangar Ana Menüsü (#060708 / #111317 / #252A33 / #D4AF37).

signal aircraft_selected(idx: int)
signal launch_requested(aircraft_idx: int, start_mode: int, assist_mode: int, weather_idx: int, time_idx: int)
signal preview_env_changed(weather_idx: int, time_idx: int)
signal update_requested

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

var _fleet_btns: Array[Button] = []
var _fleet_scroll: ScrollContainer
var _spec_name: Label
var _spec_role: Label
var _spec_nums: Label
var _stat_bars: Array[ColorRect] = []
var _opt_start: OptionButton
var _opt_assist: Button
var _opt_weather: Button
var _opt_time: Button
var _btn_update: Button
var _sub_lbl: Label
var _is_mobile := false

const ASSIST_LABELS := ["SIM 6-DOF (SAF)", "EĞİTİM (ASSIST)"]
const WEATHER_LABELS := ["AÇIK", "RÜZGARLI", "SİSLİ"]
const TIME_LABELS := ["GÜNDÜZ", "GÜN BATIMI", "GECE"]


func _ready() -> void:
	_is_mobile = OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile")
	_build_ui()
	_refresh()


func set_backend_label(name_: String) -> void:
	if _sub_lbl != null:
		var platform_tag := "ANDROID · DOKUNMATİK" if _is_mobile else "LIN / GL 3.3"
		_sub_lbl.text = "·  HANGAR  ·  %s  ·  %s" % [name_, platform_tag]


func _make_box(bg: Color, border := C_BORDER, bw := 1, rad := 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(rad)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	# Üst başlık şeridi
	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_bottom = 64
	top.add_theme_stylebox_override("panel", _make_box(Color("060708cc"), C_BORDER, 1, 0))
	root.add_child(top)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 18)
	top.add_child(th)
	var title := Label.new()
	title.text = "SKYLINE SIM"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", C_INK)
	th.add_child(title)
	var sub := Label.new()
	sub.text = "·  HANGAR  ·  %s  ·  %s" % ["PFM 240Hz" if _is_mobile else "JSBSIM 1.3.3", "ANDROID" if _is_mobile else "LIN / GL 3.3"]
	sub.add_theme_font_size_override("font_size", 11 if _is_mobile else 12)
	sub.add_theme_color_override("font_color", C_MUTED)
	sub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(sub)
	_sub_lbl = sub
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.add_child(spacer)
	if not _is_mobile:
		var hint := Label.new()
		hint.text = "W/S Pitch · A/D Roll · Q/E Rudder · Shift/Ctrl Gaz · G Takım · F/V Flap"
		hint.add_theme_font_size_override("font_size", 11)
		hint.add_theme_color_override("font_color", C_MUTED)
		hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		th.add_child(hint)

	_btn_update = Button.new()
	_btn_update.text = "↻ GÜNCELLE · v%s" % AppUpdater.CURRENT_NAME
	_btn_update.custom_minimum_size = Vector2(168 if _is_mobile else 156, 42)
	_btn_update.add_theme_font_size_override("font_size", 12)
	_btn_update.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_GOLD, 1, 2))
	_btn_update.add_theme_stylebox_override("hover", _make_box(Color("262932"), C_GOLD, 1, 2))
	_btn_update.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2))
	_btn_update.add_theme_color_override("font_color", C_GOLD)
	_btn_update.add_theme_color_override("font_hover_color", C_INK)
	_btn_update.pressed.connect(func(): update_requested.emit())
	th.add_child(_btn_update)

	# Sol uçak seçim listesi
	var left := PanelContainer.new()
	left.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	left.offset_left = 18 if _is_mobile else 24
	left.offset_right = 278 if _is_mobile else 330
	left.offset_top = 80 if _is_mobile else 88
	left.offset_bottom = -90 if _is_mobile else -96
	left.add_theme_stylebox_override("panel", _make_box(C_PANEL, C_BORDER, 1, 2))
	root.add_child(left)
	var lv_outer := VBoxContainer.new()
	lv_outer.add_theme_constant_override("separation", 8)
	left.add_child(lv_outer)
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
	lv.add_theme_constant_override("separation", 6)
	_fleet_scroll.add_child(lv)

	for i in AircraftData.FLEET.size():
		var s: Dictionary = AircraftData.FLEET[i]
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 52)
		btn.text = "%s\n%s" % [str(s["name"]), str(s["role"])]
		btn.add_theme_font_size_override("font_size", 13)
		btn.pressed.connect(func():
			aircraft_idx = i
			_refresh()
			aircraft_selected.emit(i))
		lv.add_child(btn)
		_fleet_btns.append(btn)

	# Sağ uçak teknik özellik paneli
	var right := PanelContainer.new()
	right.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	right.offset_left = -286 if _is_mobile else -332
	right.offset_right = -18 if _is_mobile else -24
	right.offset_top = 80 if _is_mobile else 88
	right.offset_bottom = -90 if _is_mobile else -96
	right.add_theme_stylebox_override("panel", _make_box(C_PANEL, C_BORDER, 1, 2))
	root.add_child(right)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 12)
	right.add_child(rv)

	_spec_role = Label.new()
	_spec_role.add_theme_font_size_override("font_size", 11)
	_spec_role.add_theme_color_override("font_color", C_GOLD)
	rv.add_child(_spec_role)

	_spec_name = Label.new()
	_spec_name.add_theme_font_size_override("font_size", 28)
	_spec_name.add_theme_color_override("font_color", C_INK)
	rv.add_child(_spec_name)

	var sep := ColorRect.new()
	sep.color = C_BORDER
	sep.custom_minimum_size = Vector2(0, 1)
	rv.add_child(sep)

	_spec_nums = Label.new()
	_spec_nums.add_theme_font_size_override("font_size", 13)
	_spec_nums.add_theme_color_override("font_color", C_MUTED)
	rv.add_child(_spec_nums)

	var track_w := 214.0 if _is_mobile else 256.0
	for lbl_txt in ["HIZ", "ÇEVİKLİK", "TIRMANIŞ", "MENZİL"]:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var lb := Label.new()
		lb.text = lbl_txt
		lb.add_theme_font_size_override("font_size", 10)
		lb.add_theme_color_override("font_color", C_MUTED)
		row.add_child(lb)
		var track := ColorRect.new()
		track.color = Color("252a33")
		track.custom_minimum_size = Vector2(track_w, 3)
		var fill := ColorRect.new()
		fill.color = C_GOLD
		fill.position = Vector2.ZERO
		fill.size = Vector2(track_w * 0.5, 3)
		track.add_child(fill)
		row.add_child(track)
		rv.add_child(row)
		_stat_bars.append(fill)

	# Alt dock kontrol şeridi
	var bot := PanelContainer.new()
	bot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot.offset_top = -76
	bot.add_theme_stylebox_override("panel", _make_box(Color("060708ea"), C_BORDER, 1, 0))
	root.add_child(bot)
	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 12)
	bot.add_child(bh)

	_opt_start = OptionButton.new()
	_opt_start.custom_minimum_size = Vector2(215, 46)
	_opt_start.add_theme_font_size_override("font_size", 12)
	_opt_start.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_GOLD, 1, 2))
	_opt_start.add_theme_stylebox_override("hover", _make_box(Color("232730"), C_GOLD, 1, 2))
	_opt_start.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2))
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

	var quit_btn := Button.new()
	quit_btn.text = "ÇIKIŞ"
	quit_btn.custom_minimum_size = Vector2(96, 46)
	quit_btn.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2))
	quit_btn.add_theme_stylebox_override("hover", _make_box(Color("252a33"), C_MUTED, 1, 2))
	quit_btn.add_theme_color_override("font_color", C_MUTED)
	quit_btn.pressed.connect(func(): get_tree().quit())
	bh.add_child(quit_btn)

	var go := Button.new()
	go.text = "UÇUŞA BAŞLA"
	go.custom_minimum_size = Vector2(190, 46)
	go.add_theme_font_size_override("font_size", 15)
	go.add_theme_stylebox_override("normal", _make_box(C_GOLD, C_GOLD, 1, 2))
	go.add_theme_stylebox_override("hover", _make_box(Color("e2c155"), C_GOLD, 1, 2))
	go.add_theme_stylebox_override("pressed", _make_box(Color("b89427"), C_GOLD, 1, 2))
	go.add_theme_color_override("font_color", C_VOID)
	go.add_theme_color_override("font_hover_color", C_VOID)
	go.add_theme_color_override("font_pressed_color", C_VOID)
	go.pressed.connect(func(): launch_requested.emit(aircraft_idx, start_mode, assist_mode, weather_idx, time_idx))
	bh.add_child(go)


func _make_dock_btn(parent: Node, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(128 if _is_mobile else 150, 48 if _is_mobile else 46)
	b.add_theme_font_size_override("font_size", 12)
	b.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2))
	b.add_theme_stylebox_override("hover", _make_box(Color("232730"), C_GOLD, 1, 2))
	b.add_theme_stylebox_override("pressed", _make_box(Color("16191f"), C_GOLD, 1, 2))
	b.add_theme_color_override("font_color", C_INK)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _refresh() -> void:
	for i in _fleet_btns.size():
		var active := (i == aircraft_idx)
		var b := _fleet_btns[i]
		var sb := _make_box(C_ELEV if active else Color("0d0f13"), C_GOLD if active else C_BORDER, 1, 2)
		if active:
			sb.border_width_left = 3
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", _make_box(Color("22262f"), C_GOLD, 1, 2))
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
	_spec_nums.text = "AZAMİ HIZ     %d kt  (M %.2f)\nKÜTLE            %d kg\nKANAT ALANI   %.1f m²\nİTKİ / GÜÇ     %s\nİNİŞ TAKIMI    %s" % [
		int(s["v_max_kt"]), float(s["m_crit"]), int(s["mass"]), float(s["wing_area"]),
		thrust_str,
		"KATLANIR" if bool(s["retractable_gear"]) else "SABİT"
	]
	var vals := [float(s["stat_speed"]), float(s["stat_agility"]), float(s["stat_climb"]), float(s["stat_range"])]
	var bar_w := 214.0 if _is_mobile else 256.0
	for i in _stat_bars.size():
		_stat_bars[i].size = Vector2(bar_w * vals[i], 3.0)

	if _opt_start.selected != start_mode:
		_opt_start.selected = clampi(start_mode, 0, WorldBuilder.SPAWNS.size() - 1)
	_opt_assist.text = "UÇUŞ MODU\n" + ASSIST_LABELS[assist_mode]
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
