class_name SettingsStore
extends RefCounted
## SkylineSim kalıcı ayarlar deposu (user://settings.cfg) + S13 Scandinavian Cockpit Ayarlar Modalı.

const SETTINGS_PATH := "user://settings.cfg"

const C_PANEL := Color("111317f6")
const C_ELEV := Color("1a1d23")
const C_BORDER := Color("252a33")
const C_INK := Color("f2f4f7")
const C_MUTED := Color("8e96a4")
const C_GOLD := Color("d4af37")
const C_VOID := Color("060708")

const QUALITY_NAMES := ["DÜŞÜK (HIZLI)", "DENGELİ", "YÜKSEK"]

var stick_scale := 1.0          # 0.65 .. 1.65
var ui_scale := 1.0             # 0.75 .. 1.45
var controls_opacity := 0.85    # 0.30 .. 1.0
var left_handed := false
var floating_stick := false
var invert_pitch := false
var stick_expo := 0.35          # 0.0 .. 0.7
var gyro_enabled := false
var graphics_quality := 1       # 0=LOW, 1=BALANCED, 2=HIGH
var vsync := true
var master_volume := 0.85       # 0.0 .. 1.0
var g_damage_enabled := true    # G kaynaklı yapısal aşırı yük / ölme
var g_blackout_enabled := true  # G kaynaklı ekran karartması (blackout/redout)
var infinite_fuel := false      # Sınırsız yakıt (yakıt bitmez)


static func detect_default_quality() -> int:
	if OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile"):
		return 0
	var adapter := ""
	if RenderingServer.get_rendering_device() != null or DisplayServer.get_name() != "headless":
		adapter = RenderingServer.get_video_adapter_name().to_lower()
	for weak_tag in ["315m", "nva8", "nv9", "nva", "llvmpipe", "softpipe", "mali-g5", "mali-4", "adreno 5", "adreno 4", "powervr", "intel hd graphics 3", "intel hd graphics 2"]:
		if weak_tag in adapter:
			return 0
	return 1


var settings_path := SETTINGS_PATH


func _init(path := SETTINGS_PATH) -> void:
	settings_path = path
	graphics_quality = detect_default_quality()
	load_cfg()


func clamp_all() -> void:
	stick_scale = clampf(stick_scale, 0.65, 1.65)
	ui_scale = clampf(ui_scale, 0.75, 1.45)
	controls_opacity = clampf(controls_opacity, 0.30, 1.0)
	stick_expo = clampf(stick_expo, 0.0, 0.70)
	graphics_quality = clampi(graphics_quality, 0, 2)
	master_volume = clampf(master_volume, 0.0, 1.0)


func reset_defaults() -> void:
	stick_scale = 1.0
	ui_scale = 1.0
	controls_opacity = 0.85
	left_handed = false
	floating_stick = false
	invert_pitch = false
	stick_expo = 0.35
	gyro_enabled = false
	graphics_quality = detect_default_quality()
	vsync = true
	master_volume = 0.85
	g_damage_enabled = true
	g_blackout_enabled = true
	infinite_fuel = false
	save_cfg()


func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(settings_path) != OK:
		return
	stick_scale = float(cf.get_value("controls", "stick_scale", stick_scale))
	ui_scale = float(cf.get_value("controls", "ui_scale", ui_scale))
	controls_opacity = float(cf.get_value("controls", "controls_opacity", controls_opacity))
	left_handed = bool(cf.get_value("controls", "left_handed", left_handed))
	floating_stick = bool(cf.get_value("controls", "floating_stick", floating_stick))
	invert_pitch = bool(cf.get_value("controls", "invert_pitch", invert_pitch))
	stick_expo = float(cf.get_value("controls", "stick_expo", stick_expo))
	gyro_enabled = bool(cf.get_value("controls", "gyro_enabled", gyro_enabled))
	graphics_quality = int(cf.get_value("graphics", "quality", graphics_quality))
	vsync = bool(cf.get_value("graphics", "vsync", vsync))
	master_volume = float(cf.get_value("audio", "master_volume", master_volume))
	var old_gloc := bool(cf.get_value("gameplay", "g_loc_enabled", true))
	g_damage_enabled = bool(cf.get_value("gameplay", "g_damage_enabled", old_gloc))
	g_blackout_enabled = bool(cf.get_value("gameplay", "g_blackout_enabled", old_gloc))
	infinite_fuel = bool(cf.get_value("gameplay", "infinite_fuel", infinite_fuel))
	clamp_all()


func save_cfg() -> void:
	clamp_all()
	var cf := ConfigFile.new()
	cf.set_value("controls", "stick_scale", stick_scale)
	cf.set_value("controls", "ui_scale", ui_scale)
	cf.set_value("controls", "controls_opacity", controls_opacity)
	cf.set_value("controls", "left_handed", left_handed)
	cf.set_value("controls", "floating_stick", floating_stick)
	cf.set_value("controls", "invert_pitch", invert_pitch)
	cf.set_value("controls", "stick_expo", stick_expo)
	cf.set_value("controls", "gyro_enabled", gyro_enabled)
	cf.set_value("graphics", "quality", graphics_quality)
	cf.set_value("graphics", "vsync", vsync)
	cf.set_value("audio", "master_volume", master_volume)
	cf.set_value("gameplay", "g_damage_enabled", g_damage_enabled)
	cf.set_value("gameplay", "g_blackout_enabled", g_blackout_enabled)
	cf.set_value("gameplay", "infinite_fuel", infinite_fuel)
	cf.save(settings_path)


static func _make_box(bg: Color, border := C_BORDER, bw := 1, rad := 2, px := 14, py := 10) -> StyleBoxFlat:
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


func build_settings_modal(on_changed: Callable, on_close: Callable) -> CanvasLayer:
	var layer := CanvasLayer.new()
	layer.layer = 35
	layer.visible = false

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.025, 0.032, 0.72)
	layer.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)

	var panel := PanelContainer.new()
	var is_mob := OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile")
	panel.custom_minimum_size = Vector2(540 if is_mob else 600, 0)
	var psb := _make_box(C_PANEL, C_GOLD, 1, 2, 22, 18)
	psb.border_width_top = 3
	panel.add_theme_stylebox_override("panel", psb)
	center.add_child(panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	panel.add_child(outer)

	var hdr_row := HBoxContainer.new()
	outer.add_child(hdr_row)
	var title := Label.new()
	title.text = "KONTROL, GRAFİK & SES AYARLARI"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", C_GOLD)
	hdr_row.add_child(title)

	var btn_x := Button.new()
	btn_x.text = "✕"
	btn_x.custom_minimum_size = Vector2(44, 38)
	btn_x.focus_mode = Control.FOCUS_NONE
	btn_x.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2, 8, 4))
	btn_x.add_theme_stylebox_override("hover", _make_box(Color("252a33"), C_GOLD, 1, 2, 8, 4))
	btn_x.add_theme_color_override("font_color", C_INK)
	btn_x.pressed.connect(func():
		layer.visible = false
		if on_close.is_valid():
			on_close.call())
	hdr_row.add_child(btn_x)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 340 if is_mob else 380)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)

	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 10)
	scroll.add_child(list)

	var refresh_cbs: Array[Callable] = []

	var add_section := func(txt: String) -> void:
		var lbl := Label.new()
		lbl.text = txt
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.add_theme_color_override("font_color", C_GOLD)
		list.add_child(lbl)
		var sep := ColorRect.new()
		sep.color = C_BORDER
		sep.custom_minimum_size = Vector2(0, 1)
		list.add_child(sep)

	var add_slider := func(label_txt: String, min_v: float, max_v: float, step_v: float, getter: Callable, setter: Callable, fmt: Callable) -> void:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		row.custom_minimum_size = Vector2(0, 42)
		var lb := Label.new()
		lb.text = label_txt
		lb.custom_minimum_size = Vector2(185, 0)
		lb.add_theme_font_size_override("font_size", 13)
		lb.add_theme_color_override("font_color", C_INK)
		row.add_child(lb)
		var sl := HSlider.new()
		sl.min_value = min_v
		sl.max_value = max_v
		sl.step = step_v
		sl.value = float(getter.call())
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sl.custom_minimum_size = Vector2(160, 32)
		row.add_child(sl)
		var vl := Label.new()
		vl.custom_minimum_size = Vector2(64, 0)
		vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		vl.add_theme_font_size_override("font_size", 12)
		vl.add_theme_color_override("font_color", C_GOLD)
		vl.text = str(fmt.call(sl.value))
		row.add_child(vl)
		sl.value_changed.connect(func(v: float) -> void:
			setter.call(v)
			vl.text = str(fmt.call(v))
			save_cfg()
			if on_changed.is_valid():
				on_changed.call())
		refresh_cbs.append(func() -> void:
			var cv := float(getter.call())
			sl.set_value_no_signal(cv)
			vl.text = str(fmt.call(cv)))
		list.add_child(row)

	var add_toggle := func(label_txt: String, getter: Callable, setter: Callable) -> void:
		var cb := CheckButton.new()
		cb.text = label_txt
		cb.custom_minimum_size = Vector2(0, 42)
		cb.button_pressed = bool(getter.call())
		cb.add_theme_font_size_override("font_size", 13)
		cb.add_theme_color_override("font_color", C_INK)
		cb.toggled.connect(func(on: bool) -> void:
			setter.call(on)
			save_cfg()
			if on_changed.is_valid():
				on_changed.call())
		refresh_cbs.append(func() -> void:
			cb.set_pressed_no_signal(bool(getter.call())))
		list.add_child(cb)

	add_section.call("DOKUNMATİK KONTROLLER & LÖVYE")
	add_slider.call("Joystick (Lövye) Boyutu", 0.65, 1.65, 0.05,
		func(): return stick_scale,
		func(v: float): stick_scale = v,
		func(v: float): return "%d%%" % int(round(v * 100.0)))
	add_slider.call("Buton & UI Ölçeği", 0.75, 1.45, 0.05,
		func(): return ui_scale,
		func(v: float): ui_scale = v,
		func(v: float): return "%d%%" % int(round(v * 100.0)))
	add_slider.call("Kontrol Opaklığı", 0.30, 1.0, 0.05,
		func(): return controls_opacity,
		func(v: float): controls_opacity = v,
		func(v: float): return "%d%%" % int(round(v * 100.0)))
	add_slider.call("Lövye Hassasiyeti (Expo)", 0.0, 0.70, 0.05,
		func(): return stick_expo,
		func(v: float): stick_expo = v,
		func(v: float): return "%.2f" % v)
	add_toggle.call("Yüzer Joystick (Parmağın dokunduğu yerde açılır)",
		func(): return floating_stick,
		func(on: bool): floating_stick = on)
	add_toggle.call("Sol El Modu (Gaz sağda, Lövye solda)",
		func(): return left_handed,
		func(on: bool): left_handed = on)
	add_toggle.call("Eğim / Gyro Kontrolü",
		func(): return gyro_enabled,
		func(on: bool): gyro_enabled = on)
	add_toggle.call("Pitch Eksenini Ters Çevir",
		func(): return invert_pitch,
		func(on: bool): invert_pitch = on)

	add_section.call("GRAFİK & PERFORMANS")
	var q_row := HBoxContainer.new()
	q_row.add_theme_constant_override("separation", 8)
	q_row.custom_minimum_size = Vector2(0, 44)
	var ql := Label.new()
	ql.text = "Grafik Kalitesi"
	ql.custom_minimum_size = Vector2(140, 0)
	ql.add_theme_font_size_override("font_size", 13)
	ql.add_theme_color_override("font_color", C_INK)
	q_row.add_child(ql)
	var q_btns: Array[Button] = []
	var paint_q := func() -> void:
		for qi in q_btns.size():
			var act := (qi == graphics_quality)
			q_btns[qi].add_theme_stylebox_override("normal", _make_box(Color("262932") if act else C_ELEV, C_GOLD if act else C_BORDER, 1, 2, 10, 6))
			q_btns[qi].add_theme_color_override("font_color", C_GOLD if act else C_MUTED)
	for qi in QUALITY_NAMES.size():
		var qb := Button.new()
		qb.text = QUALITY_NAMES[qi]
		qb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		qb.custom_minimum_size = Vector2(0, 40)
		qb.focus_mode = Control.FOCUS_NONE
		qb.add_theme_font_size_override("font_size", 11)
		var qidx := qi
		qb.pressed.connect(func() -> void:
			graphics_quality = qidx
			paint_q.call()
			save_cfg()
			if on_changed.is_valid():
				on_changed.call())
		q_row.add_child(qb)
		q_btns.append(qb)
	paint_q.call()
	refresh_cbs.append(paint_q)
	list.add_child(q_row)

	add_toggle.call("V-Sync (Ekran Yırtılmasını Önle)",
		func(): return vsync,
		func(on: bool): vsync = on)

	add_section.call("SES")
	add_slider.call("Ana Ses Düzeyi", 0.0, 1.0, 0.05,
		func(): return master_volume,
		func(v: float): master_volume = v,
		func(v: float): return "%d%%" % int(round(v * 100.0)))

	add_section.call("GERÇEKÇİLİK & UÇUŞ KURALLARI")
	add_toggle.call("G ile Ölme / Yapısal Hasar",
		func(): return g_damage_enabled,
		func(on: bool): g_damage_enabled = on)
	add_toggle.call("G Ekran Karartması (Blackout / Redout)",
		func(): return g_blackout_enabled,
		func(on: bool): g_blackout_enabled = on)
	add_toggle.call("Sınırsız Yakıt (Yakıt Bitmez)",
		func(): return infinite_fuel,
		func(on: bool): infinite_fuel = on)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	outer.add_child(foot)

	var note := Label.new()
	note.text = "Not: Kalite kademesi arazi çözünürlüğü için sonraki uçuşta tam uygulanır."
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 10)
	note.add_theme_color_override("font_color", C_MUTED)
	foot.add_child(note)

	var btn_reset := Button.new()
	btn_reset.text = "VARSAYILAN"
	btn_reset.custom_minimum_size = Vector2(118, 44)
	btn_reset.focus_mode = Control.FOCUS_NONE
	btn_reset.add_theme_font_size_override("font_size", 12)
	btn_reset.add_theme_stylebox_override("normal", _make_box(C_ELEV, C_BORDER, 1, 2))
	btn_reset.add_theme_stylebox_override("hover", _make_box(Color("252a33"), C_MUTED, 1, 2))
	btn_reset.add_theme_color_override("font_color", C_MUTED)
	btn_reset.pressed.connect(func() -> void:
		reset_defaults()
		for rcb in refresh_cbs:
			rcb.call()
		if on_changed.is_valid():
			on_changed.call())
	foot.add_child(btn_reset)

	var btn_done := Button.new()
	btn_done.text = "TAMAM"
	btn_done.custom_minimum_size = Vector2(124, 44)
	btn_done.focus_mode = Control.FOCUS_NONE
	btn_done.add_theme_font_size_override("font_size", 13)
	btn_done.add_theme_stylebox_override("normal", _make_box(C_GOLD, C_GOLD, 1, 2))
	btn_done.add_theme_stylebox_override("hover", _make_box(Color("e2c155"), C_GOLD, 1, 2))
	btn_done.add_theme_color_override("font_color", C_VOID)
	btn_done.add_theme_color_override("font_hover_color", C_VOID)
	btn_done.pressed.connect(func() -> void:
		save_cfg()
		layer.visible = false
		if on_close.is_valid():
			on_close.call())
	foot.add_child(btn_done)

	layer.set_meta("refresh_cbs", refresh_cbs)
	return layer
