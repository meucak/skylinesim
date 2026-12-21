class_name MenuUI
extends CanvasLayer
## FlyByWire flyPadOS (EFB) + Airbus B612 tasarım dilinde sade Hangar Ana Menüsü.
## Sol EFB rayı (kategorili filo seçici) · Ortada geniş 3B uçak sahnesi · Sade alt başlatma barı.

signal aircraft_selected(idx: int)
signal launch_requested(aircraft_idx: int, start_mode: int, assist_mode: int, weather_idx: int, time_idx: int)
signal preview_env_changed(weather_idx: int, time_idx: int)
signal update_requested
signal settings_requested

var aircraft_idx := 1    # P-51D Mustang varsayılan
var start_mode := 1      # 0: Pist, 1: Havada
var assist_mode := 0     # 0: SIM 6-DOF, 1: ASSIST
var weather_idx := 0     # 0: Açık, 1: Rüzgarlı, 2: Sisli
var time_idx := 0        # 0: Gündüz, 1: Gün Batımı, 2: Gece

var _cat_filter := "ALL"
var _root: Control
var _left_panel: PanelContainer
var _right_panel: PanelContainer
var _fleet_vb: VBoxContainer
var _fleet_btns: Array[Dictionary] = [] # {"idx": int, "btn": Button}
var _fleet_scroll: ScrollContainer
var _cat_btns: Dictionary = {}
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
var _sub_lbl: Label

const ASSIST_LABELS := ["SIM 6-DOF", "ASSIST"]
const WEATHER_LABELS := ["AÇIK", "RÜZGARLI", "SİSLİ"]
const TIME_LABELS := ["GÜNDÜZ", "GÜN BATIMI", "GECE"]
const CATS := [["ALL", "TÜM"], ["JET", "JET"], ["PROP", "PROP"], ["AIR", "YOLCU"], ["CGO", "KARGO"]]


func _ready() -> void:
	_build_ui()
	_layout_responsive()
	_rebuild_fleet_list()
	_refresh()


func set_backend_label(name_: String) -> void:
	if _sub_lbl != null:
		_sub_lbl.text = "%s  ·  LINUX OPENGL 3.3" % name_


func _category_of(s: Dictionary) -> String:
	var ct := str(s.get("cockpit_type", ""))
	if ct == "airliner" or str(s["id"]) in ["b747_jumbo", "concorde_sst", "airbus_a320"]:
		return "AIR"
	if ct == "cargo_prop" or str(s["id"]) in ["cargo_twin", "c130_hercules"]:
		return "CGO"
	if str(s["engine"]) == "jet":
		return "JET"
	return "PROP"


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.resized.connect(_layout_responsive)
	add_child(_root)

	# Üst ince EFB başlık çubuğu
	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_bottom = 52
	top.add_theme_stylebox_override("panel", AvionicsTheme.box(AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER, 1, 0, 16, 6))
	_root.add_child(top)

	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 12)
	top.add_child(th)

	var badge := ColorRect.new()
	badge.color = AvionicsTheme.C_CYAN
	badge.custom_minimum_size = Vector2(4, 24)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(badge)

	var title := Label.new()
	title.text = "SKYLINESIM"
	title.add_theme_font_override("font", AvionicsTheme.font_bold())
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", AvionicsTheme.C_INK)
	th.add_child(title)

	_sub_lbl = Label.new()
	_sub_lbl.text = "JSBSIM 1.3.3  ·  LINUX OPENGL 3.3"
	_sub_lbl.add_theme_font_override("font", AvionicsTheme.font_mono())
	_sub_lbl.add_theme_font_size_override("font_size", 11)
	_sub_lbl.add_theme_color_override("font_color", AvionicsTheme.C_MUTED)
	_sub_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(_sub_lbl)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.add_child(sp)

	var hint := Label.new()
	hint.text = "F1 Kokpit · Alt+A Autopilot · Alt+M MCP · P Harita · 0 Kayıt"
	hint.add_theme_font_override("font", AvionicsTheme.font_mono())
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", AvionicsTheme.C_MUTED)
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(hint)

	_btn_settings = AvionicsTheme.make_button("AYARLAR", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(90, 34), 11)
	_btn_settings.pressed.connect(func(): settings_requested.emit())
	th.add_child(_btn_settings)

	_btn_update = AvionicsTheme.make_button("v%s" % AppUpdater.CURRENT_NAME, AvionicsTheme.C_ELEV, AvionicsTheme.C_CYAN, AvionicsTheme.C_CYAN, Vector2(78, 34), 11, true)
	_btn_update.pressed.connect(func(): update_requested.emit())
	th.add_child(_btn_update)

	# Sol EFB Filo Seçici (kategorili)
	_left_panel = PanelContainer.new()
	_left_panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_left_panel.offset_top = 64
	_left_panel.offset_bottom = -74
	_left_panel.add_theme_stylebox_override("panel", AvionicsTheme.box(AvionicsTheme.C_PANEL_ALPHA, AvionicsTheme.C_BORDER, 1, 4, 10, 10))
	_root.add_child(_left_panel)

	var lv := VBoxContainer.new()
	lv.add_theme_constant_override("separation", 8)
	_left_panel.add_child(lv)

	var lh := Label.new()
	lh.text = "AIRCRAFT FLEET (%d)" % AircraftData.FLEET.size()
	lh.add_theme_font_override("font", AvionicsTheme.font_bold())
	lh.add_theme_font_size_override("font_size", 10)
	lh.add_theme_color_override("font_color", AvionicsTheme.C_MUTED)
	lv.add_child(lh)

	# Kategori sekmeleri
	var ch := HBoxContainer.new()
	ch.add_theme_constant_override("separation", 3)
	lv.add_child(ch)
	for pair in CATS:
		var cid: String = pair[0]
		var cb := AvionicsTheme.make_button(pair[1], AvionicsTheme.C_BG, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(0, 26), 9, true)
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.pressed.connect(func():
			_cat_filter = cid
			_rebuild_fleet_list()
			_refresh())
		ch.add_child(cb)
		_cat_btns[cid] = cb

	_fleet_scroll = ScrollContainer.new()
	_fleet_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_fleet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lv.add_child(_fleet_scroll)

	_fleet_vb = VBoxContainer.new()
	_fleet_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fleet_vb.add_theme_constant_override("separation", 4)
	_fleet_scroll.add_child(_fleet_vb)

	# Sağ Minimalist Teknik Kart (sahneyi kapatmayacak ince kart!)
	_right_panel = PanelContainer.new()
	_right_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_right_panel.offset_top = 64
	_right_panel.offset_bottom = 350
	_right_panel.add_theme_stylebox_override("panel", AvionicsTheme.box(AvionicsTheme.C_PANEL_ALPHA, AvionicsTheme.C_BORDER, 1, 4, 14, 12))
	_root.add_child(_right_panel)

	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	_right_panel.add_child(rv)

	_spec_role = Label.new()
	_spec_role.add_theme_font_override("font", AvionicsTheme.font_mono())
	_spec_role.add_theme_font_size_override("font_size", 10)
	_spec_role.add_theme_color_override("font_color", AvionicsTheme.C_CYAN)
	_spec_role.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rv.add_child(_spec_role)

	_spec_name = Label.new()
	_spec_name.add_theme_font_override("font", AvionicsTheme.font_bold())
	_spec_name.add_theme_font_size_override("font_size", 21)
	_spec_name.add_theme_color_override("font_color", AvionicsTheme.C_INK)
	_spec_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rv.add_child(_spec_name)

	var sep := ColorRect.new()
	sep.color = AvionicsTheme.C_BORDER
	sep.custom_minimum_size = Vector2(0, 1)
	rv.add_child(sep)

	_spec_nums = Label.new()
	_spec_nums.add_theme_font_override("font", AvionicsTheme.font_mono())
	_spec_nums.add_theme_font_size_override("font_size", 11)
	_spec_nums.add_theme_color_override("font_color", AvionicsTheme.C_INK)
	rv.add_child(_spec_nums)

	for lbl_txt in ["SPEED", "AGILITY", "CLIMB", "RANGE"]:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		var lb := Label.new()
		lb.text = lbl_txt
		lb.add_theme_font_override("font", AvionicsTheme.font_mono())
		lb.add_theme_font_size_override("font_size", 9)
		lb.add_theme_color_override("font_color", AvionicsTheme.C_MUTED)
		row.add_child(lb)
		var track := ColorRect.new()
		track.color = AvionicsTheme.C_ELEV
		track.custom_minimum_size = Vector2(210, 4)
		var fill := ColorRect.new()
		fill.color = AvionicsTheme.C_ACTIVE
		fill.size = Vector2(100, 4)
		track.add_child(fill)
		row.add_child(track)
		rv.add_child(row)
		_stat_tracks.append(track)
		_stat_bars.append(fill)

	# Alt Başlatma Çubuğu
	var bot := PanelContainer.new()
	bot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot.offset_top = -62
	bot.add_theme_stylebox_override("panel", AvionicsTheme.box(AvionicsTheme.C_BAR, AvionicsTheme.C_BORDER, 1, 0, 14, 8))
	_root.add_child(bot)

	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 8)
	bot.add_child(bh)

	_opt_start = OptionButton.new()
	_opt_start.custom_minimum_size = Vector2(205, 40)
	_opt_start.focus_mode = Control.FOCUS_NONE
	_opt_start.add_theme_font_override("font", AvionicsTheme.font_mono())
	_opt_start.add_theme_font_size_override("font_size", 11)
	_opt_start.add_theme_stylebox_override("normal", AvionicsTheme.box(AvionicsTheme.C_ELEV, AvionicsTheme.C_CYAN, 1, 3, 10, 5))
	_opt_start.add_theme_stylebox_override("hover", AvionicsTheme.box(AvionicsTheme.C_ELEV.lightened(0.12), AvionicsTheme.C_CYAN, 1, 3, 10, 5))
	_opt_start.add_theme_color_override("font_color", AvionicsTheme.C_INK)
	for s_i in WorldBuilder.SPAWNS:
		_opt_start.add_item(str(s_i["label"]))
	_opt_start.selected = start_mode
	_opt_start.item_selected.connect(func(idx: int): start_mode = idx; _refresh())
	bh.add_child(_opt_start)

	_opt_assist = AvionicsTheme.make_button("", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(120, 40), 11, true)
	_opt_assist.pressed.connect(func(): assist_mode = (assist_mode + 1) % ASSIST_LABELS.size(); _refresh())
	bh.add_child(_opt_assist)

	_opt_weather = AvionicsTheme.make_button("", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(110, 40), 11, true)
	_opt_weather.pressed.connect(func():
		weather_idx = (weather_idx + 1) % WEATHER_LABELS.size()
		_refresh()
		preview_env_changed.emit(weather_idx, time_idx))
	bh.add_child(_opt_weather)

	_opt_time = AvionicsTheme.make_button("", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_INK, Vector2(116, 40), 11, true)
	_opt_time.pressed.connect(func():
		time_idx = (time_idx + 1) % TIME_LABELS.size()
		_refresh()
		preview_env_changed.emit(weather_idx, time_idx))
	bh.add_child(_opt_time)

	var bsp := Control.new()
	bsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bh.add_child(bsp)

	var btn_quit := AvionicsTheme.make_button("QUIT", AvionicsTheme.C_ELEV, AvionicsTheme.C_BORDER, AvionicsTheme.C_MUTED, Vector2(78, 40), 11, true)
	btn_quit.pressed.connect(func(): get_tree().quit())
	bh.add_child(btn_quit)

	var btn_go := AvionicsTheme.make_button("FLY NOW  ▸", Color("0d3a1f"), AvionicsTheme.C_ACTIVE, AvionicsTheme.C_ACTIVE, Vector2(168, 40), 13, true)
	btn_go.pressed.connect(func(): launch_requested.emit(aircraft_idx, start_mode, assist_mode, weather_idx, time_idx))
	bh.add_child(btn_go)


func _rebuild_fleet_list() -> void:
	for c in _fleet_vb.get_children():
		c.queue_free()
	_fleet_btns.clear()
	for i in AircraftData.FLEET.size():
		var s: Dictionary = AircraftData.FLEET[i]
		if _cat_filter != "ALL" and _category_of(s) != _cat_filter:
			continue
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 42)
		btn.focus_mode = Control.FOCUS_NONE
		btn.clip_text = true
		btn.add_theme_font_override("font", AvionicsTheme.font_bold())
		btn.add_theme_font_size_override("font_size", 12)
		btn.text = "%s" % str(s["name"])
		var idx := i
		btn.pressed.connect(func():
			aircraft_idx = idx
			_refresh()
			aircraft_selected.emit(idx))
		_fleet_vb.add_child(btn)
		_fleet_btns.append({"idx": idx, "btn": btn})


func _layout_responsive() -> void:
	if _root == null or _left_panel == null or _right_panel == null:
		return
	var sz := _root.size
	if sz.x < 100.0:
		return
	var lw := clampf(sz.x * 0.21, 220.0, 276.0)
	var rw := clampf(sz.x * 0.20, 210.0, 260.0)
	_left_panel.offset_left = 14
	_left_panel.offset_right = 14 + lw
	_right_panel.offset_right = -14
	_right_panel.offset_left = -14 - rw
	var tw := maxf(rw - 30.0, 140.0)
	for tr in _stat_tracks:
		tr.custom_minimum_size = Vector2(tw, 4)
	_update_stat_bars()


func _update_stat_bars() -> void:
	if _stat_bars.size() < 4 or _stat_tracks.is_empty():
		return
	var tw := _stat_tracks[0].custom_minimum_size.x
	var s: Dictionary = AircraftData.FLEET[aircraft_idx]
	var vals := [float(s["stat_speed"]), float(s["stat_agility"]), float(s["stat_climb"]), float(s["stat_range"])]
	for i in 4:
		_stat_bars[i].size = Vector2(tw * vals[i], 4.0)


func _refresh() -> void:
	for cid in _cat_btns.keys():
		var act: bool = (str(cid) == _cat_filter)
		var cb: Button = _cat_btns[cid]
		cb.add_theme_stylebox_override("normal", AvionicsTheme.box(Color("162a36") if act else AvionicsTheme.C_BG, AvionicsTheme.C_CYAN if act else AvionicsTheme.C_BORDER, 1, 2, 4, 3))
		cb.add_theme_color_override("font_color", AvionicsTheme.C_CYAN if act else AvionicsTheme.C_MUTED)

	for item in _fleet_btns:
		var idx: int = item["idx"]
		var b: Button = item["btn"]
		var act := (idx == aircraft_idx)
		var sb := AvionicsTheme.box(AvionicsTheme.C_ELEV if act else Color("0d1218"), AvionicsTheme.C_ACTIVE if act else AvionicsTheme.C_BORDER, 1, 3, 10, 6)
		if act:
			sb.border_width_left = 3
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_color_override("font_color", AvionicsTheme.C_ACTIVE if act else AvionicsTheme.C_INK)

	var s: Dictionary = AircraftData.FLEET[aircraft_idx]
	_spec_role.text = str(s["role"])
	_spec_name.text = str(s["name"])
	var thrust_str := ("%.1f kN" % (float(s["thrust_ab_n"]) / 1000.0)) if str(s["engine"]) == "jet" else ("%d hp" % int(float(s["power_sl_w"]) / 745.7))
	_spec_nums.text = "VMAX   %4d kt (M %.2f)\nMASS   %5d kg\nWING   %5.1f m²\nPWR    %s\nGEAR   %s" % [
		int(s["v_max_kt"]), float(s["m_crit"]), int(s["mass"]), float(s["wing_area"]),
		thrust_str,
		"RETRACTABLE" if bool(s["retractable_gear"]) else "FIXED"
	]
	_update_stat_bars()

	if _opt_start.selected != start_mode:
		_opt_start.selected = clampi(start_mode, 0, WorldBuilder.SPAWNS.size() - 1)
	_opt_assist.text = ASSIST_LABELS[assist_mode]
	_opt_weather.text = WEATHER_LABELS[weather_idx]
	_opt_time.text = TIME_LABELS[time_idx]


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
