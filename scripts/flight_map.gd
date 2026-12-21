class_name FlightMap
extends CanvasLayer
## Tam ekran açılır uydu haritası, pist/yaklaşma seçici ve interaktif uçuş planı (Flight Plan) çizim aracı.
## - Gerçek indirilen uydu görüntüleri: sat_base.jpg + yüksek çözünürlüklü sat_ltfj.jpg / sat_esk.jpg
## - Web-Mercator piksel-kusursuz hizalama (WorldBuilder.xz_to_sat_uv / sat_uv_to_xz)
## - Açık iniş/pist seçimi: 6 pist (LTFJ 06L/24R, LTBY 09/27, LTBI 09/27) için gerçek pist ekseni
##   ve 6 NM yaklaşma konileri. Haritadan veya İNİŞ menüsünden seç; otomatik/kör döngü yok!

signal closed

const C_PANEL := Color(0.035, 0.047, 0.066, 0.94)
const C_ELEV := Color("19202b")
const C_BORDER := Color("2a3444")
const C_GOLD := Color("00d4ff")       # G1000 Cyan
const C_CYAN := Color("00d4ff")
const C_MAGENTA := Color("ff2ef0")    # G1000 GPS Magenta
const C_GREEN := Color("00e054")      # G1000 Active Green
const C_AMBER := Color("f5a623")
const C_RED := Color("ff4d45")
const C_INK := Color("f0f4f8")
const C_MUTED := Color("8896ab")
const C_VOID := Color("0a0d12")
const NM_TO_M := 1852.0
const M_TO_NM := 1.0 / 1852.0

var world: WorldBuilder
var fm: JSBSimClient
var plan: FlightPlan
var ap: Autopilot

var _sat_base: Texture2D
var _patches: Array[Dictionary] = [] # {"tex": Texture2D, "uv_rect": Rect2}
var _canvas: Control
var _lbl_summary: Label
var _lbl_cursor: Label
var _btn_add_mode: Button
var _btn_wp_list: Button
var _btn_routes: MenuButton
var _btn_landing: MenuButton
var _wp_drawer: PanelContainer
var _wp_list_box: VBoxContainer
var _notice_bar: PanelContainer
var _lbl_notice: Label
var _rwy_card: PanelContainer
var _rwy_title: Label
var _rwy_meta: Label
var _rwy_status: Label
var _rwy_dir_box: HBoxContainer
var _rwy_detail: Label
var _btn_clear_target: Button
var _default_alt_spin: SpinBox
var _default_alt_ft := 3000.0

var _selected_airport := ""
var _selected_rwy_idx := -1
var _notice_text := ""

var _zoom := 1.4
var _center_uv := Vector2(0.45, 0.42)
var _add_mode := false
var _dragging := false
var _drag_btn := 0
var _drag_moved := 0.0
var _down_pos := Vector2.ZERO
var _touch_pts := {}
var _prev_pinch_d := -1.0
var _cursor_uv := Vector2(0.5, 0.5)
var _font: Font


func _ready() -> void:
	layer = 28
	visible = false
	_font = AvionicsTheme.font_mono_bold()
	_load_textures()
	_build_ui()


func _load_textures() -> void:
	var bp := WorldBuilder.MAP_DIR + "/sat_base.jpg"
	if ResourceLoader.exists(bp):
		_sat_base = load(bp) as Texture2D
	if _sat_base == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(bp))
		if img != null and not img.is_empty():
			_sat_base = ImageTexture.create_from_image(img)
	_load_patches()


func _load_patches() -> void:
	_patches.clear()
	if world == null:
		return
	for pr in world.get_patch_uv_rects():
		var ppath: String = pr["path"]
		var tex: Texture2D = null
		if ResourceLoader.exists(ppath):
			tex = load(ppath) as Texture2D
		if tex == null:
			var img := Image.load_from_file(ProjectSettings.globalize_path(ppath))
			if img != null and not img.is_empty():
				tex = ImageTexture.create_from_image(img)
		if tex != null:
			_patches.append({"tex": tex, "uv_rect": pr["uv_rect"]})


func setup(w: WorldBuilder, f: JSBSimClient, fp: FlightPlan, autopilot: Autopilot = null) -> void:
	world = w
	fm = f
	plan = fp
	ap = autopilot
	_load_patches()
	center_on_aircraft()


func has_base_texture() -> bool:
	return _sat_base != null


func get_base_texture() -> Texture2D:
	return _sat_base


func open_map() -> void:
	visible = true
	if _patches.is_empty() and world != null:
		_load_patches()
	center_on_aircraft()
	_refresh_map()


func open_for_runway_selection(msg := "Önce haritadan veya İNİŞ menüsünden bir pist seçin.") -> void:
	_notice_text = msg
	if not visible:
		open_map()
	else:
		_refresh_map()
	if _zoom > 1.8:
		_zoom = 1.4
	if _canvas != null:
		_canvas.queue_redraw()


func close_map() -> void:
	visible = false
	_dragging = false
	_touch_pts.clear()
	_prev_pinch_d = -1.0
	_notice_text = ""
	if _notice_bar != null:
		_notice_bar.visible = false
	closed.emit()


func center_on_aircraft() -> void:
	if world != null and fm != null:
		_center_uv = world.xz_to_sat_uv(fm.pos.x, fm.pos.z)
		_center_uv = _center_uv.clamp(Vector2(0.02, 0.02), Vector2(0.98, 0.98))
	if _canvas != null:
		_canvas.queue_redraw()


func _box(bg: Color, border := C_BORDER, bw := 1, rad := 2, px := 10, py := 6) -> StyleBoxFlat:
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


func _style_popup(pm: PopupMenu) -> void:
	pm.add_theme_stylebox_override("panel", _box(C_PANEL, C_BORDER, 1, 3, 6, 6))
	pm.add_theme_stylebox_override("hover", _box(C_ELEV.lightened(0.18), C_CYAN, 1, 2, 6, 4))
	pm.add_theme_color_override("font_color", C_INK)
	pm.add_theme_color_override("font_hover_color", C_CYAN)
	pm.add_theme_font_size_override("font_size", 11)


func _mk_btn(txt: String, cb: Callable, border := C_BORDER, fg := C_INK, bg := C_ELEV, min_w := 68, min_h := 38) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = Vector2(min_w, min_h)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 11)
	b.add_theme_stylebox_override("normal", _box(bg, border, 1, 2, 8, 5))
	b.add_theme_stylebox_override("hover", _box(bg.lightened(0.16), C_CYAN, 1, 2, 8, 5))
	b.add_theme_stylebox_override("pressed", _box(bg.darkened(0.15), C_CYAN, 1, 2, 8, 5))
	b.add_theme_color_override("font_color", fg)
	b.pressed.connect(cb)
	return b


func _mk_menu_btn(txt: String, border := C_BORDER, fg := C_INK, bg := C_ELEV, min_w := 108) -> MenuButton:
	var mb := MenuButton.new()
	mb.text = txt
	mb.flat = false
	mb.custom_minimum_size = Vector2(min_w, 38)
	mb.focus_mode = Control.FOCUS_NONE
	mb.add_theme_font_size_override("font_size", 11)
	mb.add_theme_stylebox_override("normal", _box(bg, border, 1, 2, 10, 5))
	mb.add_theme_stylebox_override("hover", _box(bg.lightened(0.16), C_CYAN, 1, 2, 10, 5))
	mb.add_theme_stylebox_override("pressed", _box(bg.darkened(0.15), C_CYAN, 1, 2, 10, 5))
	mb.add_theme_color_override("font_color", fg)
	_style_popup(mb.get_popup())
	return mb


func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	# Uydu harita çizim alanı
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.clip_contents = true
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_map)
	_canvas.gui_input.connect(_on_canvas_input)
	root.add_child(_canvas)

	# Üst bar: Başlık | Rotalar | İniş Pist Seçici | WP Listesi | Kapat
	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_bottom = 54
	top.add_theme_stylebox_override("panel", _box(C_PANEL, C_BORDER, 1, 0, 10, 6))
	root.add_child(top)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 8)
	top.add_child(th)

	var title := Label.new()
	title.text = "UYDU HARİTA & İNİŞ PLANI"
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", C_GOLD)
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(title)

	var tsp := Control.new()
	tsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.add_child(tsp)

	# Rotalar dropdown (4 kalabalık buton yerine tek temiz menü)
	_btn_routes = _mk_menu_btn("ROTALAR ▾", C_BORDER, C_INK, C_ELEV, 106)
	var rpm := _btn_routes.get_popup()
	rpm.add_item("İST → ESK Koridoru", 0)
	rpm.add_item("LTFJ → LTBY Direkt", 1)
	rpm.add_item("Boğaz & Marmara Turu", 2)
	rpm.add_item("Uludağ Üzerinden LTBY", 3)
	rpm.id_pressed.connect(func(id: int):
		if plan == null or world == null:
			return
		var keys := ["ist_esk", "direct", "bosphorus", "uludag"]
		if id >= 0 and id < keys.size():
			plan.load_preset(world, keys[id])
			_refresh_map())
	th.add_child(_btn_routes)

	# İniş / Pist Seçici dropdown
	_btn_landing = _mk_menu_btn("İNİŞ: SEÇİLMEDİ ▾", C_AMBER, C_AMBER, C_ELEV, 178)
	var lpm := _btn_landing.get_popup()
	lpm.about_to_popup.connect(_populate_landing_menu)
	lpm.id_pressed.connect(_on_landing_menu_picked)
	th.add_child(_btn_landing)

	_btn_wp_list = _mk_btn("WP LİSTESİ", func():
		if _wp_drawer != null:
			_wp_drawer.visible = not _wp_drawer.visible
			if _wp_drawer.visible:
				_rebuild_wp_list(), C_MAGENTA, C_MAGENTA, C_ELEV, 92)
	th.add_child(_btn_wp_list)
	th.add_child(_mk_btn("✕ KAPAT", close_map, C_GOLD, C_VOID, C_GOLD, 80))

	# Üst orta uyarı şeridi (AUTOLAND seçilmemiş pist uyarısı vb.)
	_notice_bar = PanelContainer.new()
	_notice_bar.anchor_left = 0.5
	_notice_bar.anchor_right = 0.5
	_notice_bar.anchor_top = 0.0
	_notice_bar.anchor_bottom = 0.0
	_notice_bar.offset_left = -250.0
	_notice_bar.offset_right = 250.0
	_notice_bar.offset_top = 62.0
	_notice_bar.offset_bottom = 94.0
	_notice_bar.visible = false
	_notice_bar.add_theme_stylebox_override("panel", _box(Color(0.18, 0.12, 0.03, 0.95), C_AMBER, 1, 3, 12, 5))
	root.add_child(_notice_bar)
	_lbl_notice = Label.new()
	_lbl_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_notice.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_lbl_notice.add_theme_font_size_override("font_size", 11)
	_lbl_notice.add_theme_color_override("font_color", C_AMBER)
	_notice_bar.add_child(_lbl_notice)

	# Sol tarafta açılır Havalimanı / Pist Seçim Kartı
	_build_runway_card(root)

	# Sağ tarafta açılır Waypoint İrtifa Düzenleme Paneli
	_wp_drawer = PanelContainer.new()
	_wp_drawer.anchor_left = 1.0
	_wp_drawer.anchor_right = 1.0
	_wp_drawer.anchor_top = 0.0
	_wp_drawer.anchor_bottom = 1.0
	_wp_drawer.offset_left = -262.0
	_wp_drawer.offset_right = -8.0
	_wp_drawer.offset_top = 64.0
	_wp_drawer.offset_bottom = -68.0
	_wp_drawer.visible = false
	_wp_drawer.add_theme_stylebox_override("panel", _box(C_PANEL, C_BORDER, 1, 3, 10, 8))
	root.add_child(_wp_drawer)
	var dw_vb := VBoxContainer.new()
	dw_vb.add_theme_constant_override("separation", 6)
	_wp_drawer.add_child(dw_vb)
	var dw_hdr := Label.new()
	dw_hdr.text = "WAYPOINT İRTİFALARI (FT)"
	dw_hdr.add_theme_font_size_override("font_size", 11)
	dw_hdr.add_theme_color_override("font_color", C_MAGENTA)
	dw_vb.add_child(dw_hdr)
	var dw_scroll := ScrollContainer.new()
	dw_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dw_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dw_vb.add_child(dw_scroll)
	_wp_list_box = VBoxContainer.new()
	_wp_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wp_list_box.add_theme_constant_override("separation", 5)
	dw_scroll.add_child(_wp_list_box)

	# Alt bar: Araç Modu + Varsayılan WP İrtifa + Harita Kontrolleri + Özet
	var bot := PanelContainer.new()
	bot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot.offset_top = -58
	bot.add_theme_stylebox_override("panel", _box(C_PANEL, C_BORDER, 1, 0, 10, 6))
	root.add_child(bot)
	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 6)
	bot.add_child(bh)

	_btn_add_mode = _mk_btn("GEZ / SEÇ", func():
		_add_mode = not _add_mode
		_update_mode_button(),
		C_CYAN, C_CYAN, C_ELEV, 104)
	bh.add_child(_btn_add_mode)

	var alt_lbl := Label.new()
	alt_lbl.text = "ALT:"
	alt_lbl.add_theme_font_size_override("font_size", 10)
	alt_lbl.add_theme_color_override("font_color", C_MUTED)
	bh.add_child(alt_lbl)
	_default_alt_spin = SpinBox.new()
	_default_alt_spin.min_value = 500
	_default_alt_spin.max_value = 45000
	_default_alt_spin.step = 500
	_default_alt_spin.value = _default_alt_ft
	_default_alt_spin.suffix = " ft"
	_default_alt_spin.custom_minimum_size = Vector2(96, 36)
	_default_alt_spin.value_changed.connect(func(v: float): _default_alt_ft = v)
	bh.add_child(_default_alt_spin)

	bh.add_child(_mk_btn("GERİ AL", func(): if plan != null: plan.undo(); _refresh_map(), C_BORDER, C_INK, C_ELEV, 70))
	bh.add_child(_mk_btn("TEMİZLE", func(): if plan != null: plan.clear(); _refresh_map(), Color(0.65, 0.22, 0.20), C_INK, Color(0.22, 0.08, 0.08), 74))
	bh.add_child(_mk_btn("−", func(): _zoom = clampf(_zoom * 0.76, 1.0, 12.0); _refresh_map(), C_BORDER, C_INK, C_ELEV, 42))
	bh.add_child(_mk_btn("+", func(): _zoom = clampf(_zoom * 1.32, 1.0, 12.0); _refresh_map(), C_BORDER, C_INK, C_ELEV, 42))
	bh.add_child(_mk_btn("✈ ODAK", center_on_aircraft, C_CYAN, C_CYAN, C_ELEV, 78))

	var bsp := Control.new()
	bsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bh.add_child(bsp)

	var info_vb := VBoxContainer.new()
	info_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	bh.add_child(info_vb)
	_lbl_summary = Label.new()
	_lbl_summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lbl_summary.add_theme_font_size_override("font_size", 12)
	_lbl_summary.add_theme_color_override("font_color", C_INK)
	info_vb.add_child(_lbl_summary)
	_lbl_cursor = Label.new()
	_lbl_cursor.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lbl_cursor.add_theme_font_size_override("font_size", 10)
	_lbl_cursor.add_theme_color_override("font_color", C_MUTED)
	info_vb.add_child(_lbl_cursor)


func _build_runway_card(root: Control) -> void:
	_rwy_card = PanelContainer.new()
	_rwy_card.anchor_left = 0.0
	_rwy_card.anchor_right = 0.0
	_rwy_card.anchor_top = 0.0
	_rwy_card.anchor_bottom = 0.0
	_rwy_card.offset_left = 10.0
	_rwy_card.offset_right = 290.0
	_rwy_card.offset_top = 64.0
	_rwy_card.visible = false
	_rwy_card.add_theme_stylebox_override("panel", _box(C_PANEL, C_CYAN, 1, 3, 12, 10))
	root.add_child(_rwy_card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_rwy_card.add_child(vb)

	_rwy_title = Label.new()
	_rwy_title.add_theme_font_size_override("font_size", 13)
	_rwy_title.add_theme_color_override("font_color", C_CYAN)
	vb.add_child(_rwy_title)

	_rwy_meta = Label.new()
	_rwy_meta.add_theme_font_size_override("font_size", 10)
	_rwy_meta.add_theme_color_override("font_color", C_MUTED)
	vb.add_child(_rwy_meta)

	var dir_lbl := Label.new()
	dir_lbl.text = "PİST YÖNÜ"
	dir_lbl.add_theme_font_size_override("font_size", 9)
	dir_lbl.add_theme_color_override("font_color", C_MUTED)
	vb.add_child(dir_lbl)

	_rwy_dir_box = HBoxContainer.new()
	_rwy_dir_box.add_theme_constant_override("separation", 6)
	vb.add_child(_rwy_dir_box)

	_rwy_detail = Label.new()
	_rwy_detail.add_theme_font_size_override("font_size", 10)
	_rwy_detail.add_theme_color_override("font_color", C_INK)
	vb.add_child(_rwy_detail)

	_rwy_status = Label.new()
	_rwy_status.add_theme_font_size_override("font_size", 10)
	_rwy_status.add_theme_color_override("font_color", C_GREEN)
	vb.add_child(_rwy_status)

	vb.add_child(_mk_btn("HEDEF SEÇ (ILS / AUTOLAND)", _action_select_target, C_GREEN, C_GREEN, Color(0.06, 0.17, 0.10), 220, 34))
	vb.add_child(_mk_btn("DİREKT İNİŞ (ROTA KUR)", _action_direct_approach, C_CYAN, C_CYAN, Color(0.06, 0.14, 0.19), 220, 34))
	vb.add_child(_mk_btn("ROTAYA FİNAL EKLE (+3 NM)", _action_append_final, C_MAGENTA, C_MAGENTA, C_ELEV, 220, 34))

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 6)
	vb.add_child(foot)
	_btn_clear_target = _mk_btn("HEDEFİ KALDIR", func():
		if ap != null:
			ap.clear_ils_selection()
		_refresh_map(), C_RED, C_RED, Color(0.18, 0.06, 0.06), 120, 30)
	_btn_clear_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_btn_clear_target)
	var b_close := _mk_btn("KAPAT", func():
		_selected_airport = ""
		_selected_rwy_idx = -1
		_refresh_map(), C_BORDER, C_INK, C_ELEV, 74, 30)
	foot.add_child(b_close)


func _action_select_target() -> void:
	if ap == null or _selected_rwy_idx < 0:
		return
	ap.select_ils(_selected_rwy_idx)
	_notice_text = ""
	_refresh_map()


func _action_direct_approach() -> void:
	if world == null or plan == null or _selected_rwy_idx < 0:
		return
	var rwy: Dictionary = Autopilot.ILS_RUNWAYS[_selected_rwy_idx]
	plan.set_direct_approach(world, rwy)
	if ap != null:
		ap.select_ils(_selected_rwy_idx)
		if fm != null and not fm.out_on_ground and not fm.crashed:
			ap.engage(fm)
			ap.at_on = true
			ap.target_ias_kt = ap.get_vapp_kt(fm.spec)
			ap.set_lat_mode(Autopilot.LatMode.LNAV, fm)
			ap.set_vert_mode(Autopilot.VertMode.VNAV, fm)
			ap.apr_armed = true
	_notice_text = ""
	_refresh_map()


func _action_append_final() -> void:
	if world == null or plan == null or _selected_rwy_idx < 0:
		return
	var rwy: Dictionary = Autopilot.ILS_RUNWAYS[_selected_rwy_idx]
	plan.add_vfr_final(world, rwy)
	if ap != null:
		ap.select_ils(_selected_rwy_idx)
	_notice_text = ""
	_refresh_map()


func _populate_landing_menu() -> void:
	if _btn_landing == null:
		return
	var pm := _btn_landing.get_popup()
	pm.clear()
	for i in Autopilot.ILS_RUNWAYS.size():
		var rwy: Dictionary = Autopilot.ILS_RUNWAYS[i]
		var info := _runway_dist_brg(rwy)
		var mark := "✓ " if (ap != null and ap.ils_user_selected and ap.ils_idx == i) else "  "
		var elev_ft := int(round(float(rwy["elev_m"]) * FlightPlan.M_TO_FT))
		var lbl := "%s%s  ·  %s  ·  %.0f NM / %03d°  ·  %d ft" % [
			mark, str(rwy["id"]), str(rwy.get("airport_name", "")),
			float(info["nm"]), int(round(float(info["brg"]))) % 360, elev_ft
		]
		pm.add_item(lbl, i)
	if ap != null and ap.ils_user_selected:
		pm.add_separator()
		pm.add_item("✕ İniş Hedefini Temizle", 99)


func _on_landing_menu_picked(id: int) -> void:
	if id == 99:
		if ap != null:
			ap.clear_ils_selection()
		_refresh_map()
		return
	if id >= 0 and id < Autopilot.ILS_RUNWAYS.size():
		var rwy: Dictionary = Autopilot.ILS_RUNWAYS[id]
		_selected_rwy_idx = id
		_selected_airport = str(rwy.get("airport", ""))
		if world != null:
			var c := world.ll_to_xz(float(rwy["lon"]), float(rwy["lat"]))
			_center_uv = world.xz_to_sat_uv(c.x, c.y).clamp(Vector2(0.02, 0.02), Vector2(0.98, 0.98))
		_refresh_map()


func _runway_dist_brg(rwy: Dictionary) -> Dictionary:
	if world == null or fm == null:
		return {"nm": 0.0, "brg": float(rwy["hdg"])}
	var c := world.ll_to_xz(float(rwy["lon"]), float(rwy["lat"]))
	var rel := c - Vector2(fm.pos.x, fm.pos.z)
	return {
		"nm": rel.length() * M_TO_NM,
		"brg": fposmod(rad_to_deg(atan2(rel.x, -rel.y)), 360.0),
	}


func _update_mode_button() -> void:
	if _btn_add_mode == null:
		return
	if _add_mode:
		_btn_add_mode.text = "+ WP EKLE ✓"
		_btn_add_mode.add_theme_color_override("font_color", C_MAGENTA)
		_btn_add_mode.add_theme_stylebox_override("normal", _box(C_ELEV, C_MAGENTA, 1, 2, 8, 5))
	else:
		_btn_add_mode.text = "GEZ / SEÇ"
		_btn_add_mode.add_theme_color_override("font_color", C_CYAN)
		_btn_add_mode.add_theme_stylebox_override("normal", _box(C_ELEV, C_CYAN, 1, 2, 8, 5))


func _update_landing_button() -> void:
	if _btn_landing == null:
		return
	if ap != null and ap.ils_user_selected:
		var rwy: Dictionary = Autopilot.ILS_RUNWAYS[ap.ils_idx]
		var info := _runway_dist_brg(rwy)
		_btn_landing.text = "İNİŞ: %s · %.0f NM ▾" % [str(rwy["id"]), float(info["nm"])]
		_btn_landing.add_theme_color_override("font_color", C_GREEN)
		_btn_landing.add_theme_stylebox_override("normal", _box(Color(0.06, 0.16, 0.10), C_GREEN, 1, 2, 10, 5))
	else:
		_btn_landing.text = "İNİŞ: SEÇİLMEDİ ▾"
		_btn_landing.add_theme_color_override("font_color", C_AMBER)
		_btn_landing.add_theme_stylebox_override("normal", _box(C_ELEV, C_AMBER, 1, 2, 10, 5))


func _rebuild_runway_card() -> void:
	if _rwy_card == null:
		return
	if _selected_rwy_idx < 0 or _selected_rwy_idx >= Autopilot.ILS_RUNWAYS.size():
		_rwy_card.visible = false
		return
	_rwy_card.visible = true
	var rwy: Dictionary = Autopilot.ILS_RUNWAYS[_selected_rwy_idx]
	var apt := str(rwy.get("airport", ""))
	var info := _runway_dist_brg(rwy)
	var elev_ft := int(round(float(rwy["elev_m"]) * FlightPlan.M_TO_FT))
	_rwy_title.text = "%s · %s" % [apt, str(rwy.get("airport_name", ""))]
	_rwy_meta.text = "%.1f NM  ·  BRG %03d°  ·  RAKIM %d ft" % [
		float(info["nm"]), int(round(float(info["brg"]))) % 360, elev_ft
	]
	_rwy_detail.text = "Seçili pist: %s  ·  HDG %03d°  ·  GS %.1f°" % [
		str(rwy["id"]), int(round(float(rwy["hdg"]))) % 360, float(rwy["gs_deg"])
	]
	var is_active_target := (ap != null and ap.ils_user_selected and ap.ils_idx == _selected_rwy_idx)
	_rwy_status.text = "✓ AKTİF İNİŞ / AUTOLAND HEDEFİ" if is_active_target else "Henüz hedef olarak kilitlenmedi"
	_rwy_status.add_theme_color_override("font_color", C_GREEN if is_active_target else C_MUTED)
	_btn_clear_target.visible = (ap != null and ap.ils_user_selected)

	for ch in _rwy_dir_box.get_children():
		ch.queue_free()
	for i in Autopilot.ILS_RUNWAYS.size():
		var item: Dictionary = Autopilot.ILS_RUNWAYS[i]
		if str(item.get("airport", "")) != apt:
			continue
		var ridx := i
		var is_sel := (i == _selected_rwy_idx)
		var is_tgt := (ap != null and ap.ils_user_selected and ap.ils_idx == i)
		var b_lbl := "RWY %s%s" % [str(item.get("rwy", "")), " ✓" if is_tgt else ""]
		var b_col := C_GREEN if is_tgt else (C_CYAN if is_sel else C_BORDER)
		var fg_col := C_GREEN if is_tgt else (C_CYAN if is_sel else C_INK)
		var bg_col := Color(0.06, 0.16, 0.10) if is_tgt else (Color(0.06, 0.14, 0.19) if is_sel else C_ELEV)
		var db := _mk_btn(b_lbl, func():
			_selected_rwy_idx = ridx
			_refresh_map(), b_col, fg_col, bg_col, 108, 34)
		db.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rwy_dir_box.add_child(db)


func _rebuild_wp_list() -> void:
	if _wp_list_box == null:
		return
	for ch in _wp_list_box.get_children():
		ch.queue_free()
	if plan == null or plan.waypoints.is_empty():
		var el := Label.new()
		el.text = "Rota boş.\n+ WP EKLE modunda sol tıkla WP ekleyin.\nPist seçmek için havalimanına tıklayın."
		el.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		el.add_theme_font_size_override("font_size", 10)
		el.add_theme_color_override("font_color", C_MUTED)
		_wp_list_box.add_child(el)
		return
	for i in plan.waypoints.size():
		var wp: Dictionary = plan.waypoints[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var nl := Label.new()
		nl.text = "%d %s" % [i + 1, str(wp["name"])]
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nl.clip_text = true
		nl.add_theme_font_size_override("font_size", 10)
		nl.add_theme_color_override("font_color", C_GOLD if (i == plan.active_idx and not bool(wp["passed"])) else C_INK)
		row.add_child(nl)
		var sb := SpinBox.new()
		sb.min_value = 200
		sb.max_value = 45000
		sb.step = 250
		sb.value = roundf(float(wp["alt_m"]) * FlightPlan.M_TO_FT / 50.0) * 50.0
		sb.suffix = "ft"
		sb.custom_minimum_size = Vector2(88, 28)
		var widx := i
		sb.value_changed.connect(func(v: float):
			if plan != null:
				plan.set_waypoint_alt_ft(widx, v)
				if _canvas != null:
					_canvas.queue_redraw())
		row.add_child(sb)
		var db := _mk_btn("✕", func():
			if plan != null:
				plan.remove_waypoint(widx)
				_refresh_map(), C_BORDER, Color("ff6666"), C_ELEV, 28, 28)
		row.add_child(db)
		_wp_list_box.add_child(row)


func _refresh_map() -> void:
	_update_mode_button()
	_update_landing_button()
	_rebuild_runway_card()
	_rebuild_wp_list()
	if _notice_bar != null:
		_notice_bar.visible = (_notice_text != "")
		_lbl_notice.text = "⚠  " + _notice_text
	_update_labels()
	if _canvas != null:
		_canvas.queue_redraw()


func _map_rect() -> Rect2:
	var sz := _canvas.size
	var base := minf(sz.x, sz.y - 112.0) * _zoom
	if base < 200.0:
		base = 200.0
	var top_left := sz * 0.5 - _center_uv * base
	return Rect2(top_left, Vector2(base, base))


func _uv_to_scr(uv: Vector2) -> Vector2:
	var r := _map_rect()
	return r.position + uv * r.size


func _scr_to_uv(p: Vector2) -> Vector2:
	var r := _map_rect()
	return (p - r.position) / r.size


func _update_labels() -> void:
	if _lbl_summary == null:
		return
	var hint := "Piste tıkla: İniş seç"
	if plan == null or plan.waypoints.is_empty():
		_lbl_summary.text = "ROTA YOK · %s" % hint
	else:
		var tot_nm := plan.get_total_distance_nm()
		var gs := maxf(fm.out_speed if fm != null else 0.0, 90.0)
		var ete_s := (tot_nm * NM_TO_M) / gs
		var mm := int(ete_s) / 60
		var ss := int(ete_s) % 60
		_lbl_summary.text = "%s · %d WP · %.1f NM · ETE %02d:%02d" % [plan.route_name, plan.waypoints.size(), tot_nm, mm, ss]
	if world != null and _lbl_cursor != null:
		var xz := world.sat_uv_to_xz(_cursor_uv.x, _cursor_uv.y)
		var ll := world.xz_to_ll(xz.x, xz.y)
		var el := maxf(world.height(xz.x, xz.y), 0.0)
		_lbl_cursor.text = "%.4f°N  %.4f°E  ·  RAKIM %.0f m  ·  ZOOM %.1fx" % [ll.y, ll.x, el, _zoom]


func _rwy_geom_screen(rwy: Dictionary) -> Dictionary:
	var c_xz := world.ll_to_xz(float(rwy["lon"]), float(rwy["lat"]))
	var hdg_r := deg_to_rad(float(rwy["hdg"]))
	var fwd := Vector2(sin(hdg_r), -cos(hdg_r))
	var thr_xz := c_xz - fwd * float(rwy.get("thr_back_m", 1480.0))
	var opp_xz := c_xz + fwd * float(rwy.get("thr_back_m", 1480.0))
	var cone3_xz := thr_xz - fwd * (3.0 * NM_TO_M)
	var cone6_xz := thr_xz - fwd * (6.0 * NM_TO_M)
	var c_sp := _uv_to_scr(world.xz_to_sat_uv(c_xz.x, c_xz.y))
	var thr_sp := _uv_to_scr(world.xz_to_sat_uv(thr_xz.x, thr_xz.y))
	var opp_sp := _uv_to_scr(world.xz_to_sat_uv(opp_xz.x, opp_xz.y))
	var dir := thr_sp - opp_sp
	var d_len := dir.length()
	var dir_n := dir / d_len if d_len > 0.5 else Vector2(-fwd.x, -fwd.y)
	# Uzaktan da rahat görünsün/tıklansın diye en az piksel uzunluğu koru
	var cone3_sp := _uv_to_scr(world.xz_to_sat_uv(cone3_xz.x, cone3_xz.y))
	var cone6_sp := _uv_to_scr(world.xz_to_sat_uv(cone6_xz.x, cone6_xz.y))
	if c_sp.distance_to(cone6_sp) < 42.0:
		cone3_sp = c_sp + dir_n * 24.0
		cone6_sp = c_sp + dir_n * 42.0
	var rt_n := Vector2(-dir_n.y, dir_n.x)
	return {
		"c": c_sp,
		"thr": thr_sp,
		"opp": opp_sp,
		"cone3": cone3_sp,
		"cone6": cone6_sp,
		"dir_n": dir_n,
		"rt_n": rt_n,
	}


func _pick_runway_at_screen(p: Vector2) -> int:
	if world == null:
		return -1
	var best_idx := -1
	var best_d := 22.0
	# 1) Önce yaklaşma konilerine bak (06L / 24R veya 09 / 27 doğrudan seçilsin)
	for i in Autopilot.ILS_RUNWAYS.size():
		var g := _rwy_geom_screen(Autopilot.ILS_RUNWAYS[i])
		var closest := Geometry2D.get_closest_point_to_segment(p, g["thr"] as Vector2, g["cone6"] as Vector2)
		var d := p.distance_to(closest)
		if d < best_d:
			best_d = d
			best_idx = i
	if best_idx >= 0:
		return best_idx
	# 2) Havalimanı merkez ikonlarına bak
	var best_c_d := 24.0
	for i in Autopilot.ILS_RUNWAYS.size():
		var rwy: Dictionary = Autopilot.ILS_RUNWAYS[i]
		var g := _rwy_geom_screen(rwy)
		var d := p.distance_to(g["c"] as Vector2)
		if d < best_c_d:
			best_c_d = d
			best_idx = i
			# Aynı meydanda aktif hedef varsa o yönü aç
			var apt := str(rwy.get("airport", ""))
			if ap != null and ap.ils_user_selected and str(Autopilot.ILS_RUNWAYS[ap.ils_idx].get("airport", "")) == apt:
				best_idx = ap.ils_idx
	return best_idx


func _handle_tap_at_screen(p: Vector2) -> void:
	if world == null:
		return
	var rwy_hit := _pick_runway_at_screen(p)
	if rwy_hit >= 0:
		_selected_rwy_idx = rwy_hit
		_selected_airport = str(Autopilot.ILS_RUNWAYS[rwy_hit].get("airport", ""))
		_refresh_map()
		return
	if not _add_mode or plan == null:
		return
	var uv := _scr_to_uv(p)
	if uv.x < 0.0 or uv.x > 1.0 or uv.y < 0.0 or uv.y > 1.0:
		return
	var xz := world.sat_uv_to_xz(uv.x, uv.y)
	var ground_ft := maxf(world.height(xz.x, xz.y), WorldBuilder.SEA_LEVEL) * FlightPlan.M_TO_FT
	var alt_m := maxf(_default_alt_ft, ground_ft + 300.0) / FlightPlan.M_TO_FT
	plan.add_waypoint_xz(world, xz.x, xz.y, "", alt_m)
	_refresh_map()


func _on_canvas_input(ev: InputEvent) -> void:
	if not visible:
		return
	var mr := _map_rect()
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			var before := _scr_to_uv(mb.position)
			_zoom = clampf(_zoom * 1.22, 1.0, 12.0)
			var after_r := _map_rect()
			_center_uv += before - (mb.position - after_r.position) / after_r.size
			_center_uv = _center_uv.clamp(Vector2(0.0, 0.0), Vector2(1.0, 1.0))
			_refresh_map()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom = clampf(_zoom * 0.82, 1.0, 12.0)
			_refresh_map()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = not _add_mode
				_drag_btn = MOUSE_BUTTON_LEFT
				_drag_moved = 0.0
				_down_pos = mb.position
				if _add_mode:
					_handle_tap_at_screen(mb.position)
			else:
				if _drag_btn == MOUSE_BUTTON_LEFT:
					_dragging = false
					if not _add_mode and _drag_moved < 8.0:
						_handle_tap_at_screen(mb.position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed:
				_dragging = true
				_drag_btn = mb.button_index
				_drag_moved = 0.0
				_down_pos = mb.position
			elif _drag_btn == mb.button_index:
				_dragging = false
	elif ev is InputEventMouseMotion:
		var mm := ev as InputEventMouseMotion
		_cursor_uv = _scr_to_uv(mm.position).clamp(Vector2.ZERO, Vector2.ONE)
		if _dragging:
			_drag_moved += mm.relative.length()
			_center_uv -= mm.relative / maxf(mr.size.x, 1.0)
			_center_uv = _center_uv.clamp(Vector2(0.0, 0.0), Vector2(1.0, 1.0))
			_canvas.queue_redraw()
		_update_labels()
	elif ev is InputEventScreenTouch:
		var st := ev as InputEventScreenTouch
		if st.pressed:
			_touch_pts[st.index] = st.position
			if _touch_pts.size() == 1:
				_down_pos = st.position
				_drag_moved = 0.0
			elif _touch_pts.size() == 2:
				var vals := _touch_pts.values()
				_prev_pinch_d = (vals[0] as Vector2).distance_to(vals[1] as Vector2)
		else:
			if _touch_pts.size() == 1 and _drag_moved < 14.0:
				_handle_tap_at_screen(st.position)
			_touch_pts.erase(st.index)
			if _touch_pts.size() < 2:
				_prev_pinch_d = -1.0
	elif ev is InputEventScreenDrag:
		var sd := ev as InputEventScreenDrag
		_touch_pts[sd.index] = sd.position
		if _touch_pts.size() == 1:
			_drag_moved += sd.relative.length()
			_center_uv -= sd.relative / maxf(mr.size.x, 1.0)
			_center_uv = _center_uv.clamp(Vector2(0.0, 0.0), Vector2(1.0, 1.0))
			_canvas.queue_redraw()
		elif _touch_pts.size() >= 2:
			var vals := _touch_pts.values()
			var d := (vals[0] as Vector2).distance_to(vals[1] as Vector2)
			if _prev_pinch_d > 5.0:
				_zoom = clampf(_zoom * (d / _prev_pinch_d), 1.0, 12.0)
				_canvas.queue_redraw()
			_prev_pinch_d = d
		_cursor_uv = _scr_to_uv(sd.position).clamp(Vector2.ZERO, Vector2.ONE)
		_update_labels()


func _draw_map() -> void:
	var sz := _canvas.size
	_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color("050911"))
	var mr := _map_rect()

	# 1) Ana uydu görüntüsü (Sentinel-2 İstanbul–Eskişehir)
	if _sat_base != null:
		_canvas.draw_texture_rect(_sat_base, mr, false)
	else:
		_canvas.draw_rect(mr, Color("16261d"))

	# 2) Yüksek çözünürlüklü havalimanı yamaları (sat_ltfj.jpg, sat_esk.jpg)
	for p in _patches:
		var uvr: Rect2 = p["uv_rect"]
		var dr := Rect2(mr.position + uvr.position * mr.size, uvr.size * mr.size)
		_canvas.draw_texture_rect(p["tex"] as Texture2D, dr, false)

	_canvas.draw_rect(mr, Color(0.83, 0.69, 0.22, 0.45), false, 1.5)

	if world == null:
		return

	# 3) Pist eksenleri ve 6 NM yaklaşma (ILS localizer) konileri
	var drawn_rwy_bars := {}
	for i in Autopilot.ILS_RUNWAYS.size():
		var rwy: Dictionary = Autopilot.ILS_RUNWAYS[i]
		var apt := str(rwy.get("airport", ""))
		var g := _rwy_geom_screen(rwy)
		var is_target := (ap != null and ap.ils_user_selected and ap.ils_idx == i)
		var is_preview := (i == _selected_rwy_idx)
		var c_cone := C_GREEN if is_target else (C_CYAN if is_preview else Color(0.90, 0.94, 0.98, 0.42))
		var thr_sp: Vector2 = g["thr"]
		var opp_sp: Vector2 = g["opp"]
		var cone3_sp: Vector2 = g["cone3"]
		var cone6_sp: Vector2 = g["cone6"]
		var rt_n: Vector2 = g["rt_n"]
		var spread := clampf(thr_sp.distance_to(cone6_sp) * 0.14, 5.0, 14.0)

		# Koniyi çiz (yaklaşma tarafı)
		var poly := PackedVector2Array([thr_sp, cone6_sp + rt_n * spread, cone6_sp - rt_n * spread])
		var fill_a := 0.24 if is_target else (0.18 if is_preview else 0.06)
		_canvas.draw_colored_polygon(poly, Color(c_cone.r, c_cone.g, c_cone.b, fill_a))
		_canvas.draw_line(thr_sp, cone6_sp, c_cone, 2.2 if (is_target or is_preview) else 1.2)
		_canvas.draw_line(cone3_sp - rt_n * 4.5, cone3_sp + rt_n * 4.5, c_cone, 1.4)

		# Pist şeridini her meydan için bir kez çiz
		if not drawn_rwy_bars.has(apt):
			drawn_rwy_bars[apt] = true
			var bar_half := maxf(thr_sp.distance_to(opp_sp) * 0.5, 9.0)
			var dir_n: Vector2 = g["dir_n"]
			var c_sp: Vector2 = g["c"]
			var p1 := c_sp - dir_n * bar_half
			var p2 := c_sp + dir_n * bar_half
			_canvas.draw_line(p1, p2, Color.BLACK, 6.0)
			var rwy_hi := (ap != null and ap.ils_user_selected and str(Autopilot.ILS_RUNWAYS[ap.ils_idx].get("airport", "")) == apt)
			_canvas.draw_line(p1, p2, C_GREEN if rwy_hi else C_INK, 3.2)

		# Yaklaşma ucu pist numarası etiketi (06L / 24R / 09 / 27)
		var lbl_pos := cone6_sp + (g["dir_n"] as Vector2) * 8.0 + Vector2(-10, 4)
		_canvas.draw_string(_font, lbl_pos, str(rwy.get("rwy", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, 10 if (is_target or is_preview) else 9, c_cone)

	# 4) Havalimanları / Yer işaretleri
	for lm in world.landmarks:
		var lp: Vector2 = lm["pos"]
		var uv := world.xz_to_sat_uv(lp.x, lp.y)
		var sp := _uv_to_scr(uv)
		var lm_name := str(lm["name"])
		var col: Color = lm["col"]
		var is_apt_tgt := (ap != null and ap.ils_user_selected and str(Autopilot.ILS_RUNWAYS[ap.ils_idx].get("airport", "")) == lm_name)
		if is_apt_tgt:
			col = C_GREEN
			_canvas.draw_circle(sp, 11.0, Color(C_GREEN.r, C_GREEN.g, C_GREEN.b, 0.25))
		_canvas.draw_rect(Rect2(sp - Vector2(4, 4), Vector2(8, 8)), col)
		_canvas.draw_rect(Rect2(sp - Vector2(4, 4), Vector2(8, 8)), Color.BLACK, false, 1.0)
		_canvas.draw_string(_font, sp + Vector2(8, -6), lm_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)

	# 5) Uçuş İzi (Breadcrumb trail)
	if plan != null and plan.trail.size() >= 2:
		var tpts := PackedVector2Array()
		for tp in plan.trail:
			tpts.append(_uv_to_scr(world.xz_to_sat_uv(tp.x, tp.y)))
		_canvas.draw_polyline(tpts, Color(0.22, 0.90, 1.0, 0.78), 2.0)

	# 6) Uçuş Planı Rotası ve Waypoint'ler
	if plan != null and not plan.waypoints.is_empty():
		var wpts := PackedVector2Array()
		for wp in plan.waypoints:
			var wp2: Vector2 = wp["pos"]
			wpts.append(_uv_to_scr(world.xz_to_sat_uv(wp2.x, wp2.y)))
		if wpts.size() >= 2:
			_canvas.draw_polyline(wpts, Color(0, 0, 0, 0.75), 5.0)
			_canvas.draw_polyline(wpts, C_MAGENTA, 2.5)
		for i in plan.waypoints.size():
			var wp: Dictionary = plan.waypoints[i]
			var sp := wpts[i]
			var is_act := (i == plan.active_idx and not bool(wp["passed"]))
			var col := C_GREEN if bool(wp["passed"]) else (C_GOLD if is_act else C_MAGENTA)
			var r := 9.0 if is_act else 6.5
			_canvas.draw_circle(sp, r + 1.5, Color.BLACK)
			_canvas.draw_circle(sp, r, col)
			var lbl := "%d %s" % [i + 1, str(wp["name"])]
			_canvas.draw_string(_font, sp + Vector2(12, 4), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
			var alt_lbl_txt := "%d ft" % int(round(float(wp["alt_m"]) * FlightPlan.M_TO_FT))
			_canvas.draw_string(_font, sp + Vector2(12, 16), alt_lbl_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, C_CYAN)

	# 7) Uçağın canlı konumu ve yönü
	if fm != null:
		var ap_scr := _uv_to_scr(world.xz_to_sat_uv(fm.pos.x, fm.pos.z))
		var fwd := -fm.basis.z
		var f2 := Vector2(fwd.x, fwd.z)
		if f2.length_squared() < 1e-4:
			f2 = Vector2(0, -1)
		else:
			f2 = f2.normalized()
		var rt := Vector2(-f2.y, f2.x)
		# Aktif WP'ye ince yön çizgisi
		if plan != null and not plan.waypoints.is_empty() and plan.active_idx < plan.waypoints.size() and not bool(plan.waypoints[plan.active_idx]["passed"]):
			var aw2: Vector2 = plan.waypoints[plan.active_idx]["pos"]
			_canvas.draw_line(ap_scr, _uv_to_scr(world.xz_to_sat_uv(aw2.x, aw2.y)), Color(0.83, 0.69, 0.22, 0.55), 1.4)
		var tri := PackedVector2Array([ap_scr + f2 * 14.0, ap_scr - f2 * 9.0 - rt * 8.0, ap_scr - f2 * 5.0, ap_scr - f2 * 9.0 + rt * 8.0])
		_canvas.draw_colored_polygon(tri, C_INK)
		_canvas.draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[3], tri[0]]), Color.BLACK, 1.5)
