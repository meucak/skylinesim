class_name FlightMap
extends CanvasLayer
## Tam ekran açılır uydu haritası ve interaktif uçuş planı (Flight Plan) çizim aracı.
## - Gerçek indirilen uydu görüntüleri: sat_base.jpg + yüksek çözünürlüklü sat_ltfj.jpg / sat_esk.jpg
## - Web-Mercator piksel-kusursuz hizalama (WorldBuilder.xz_to_sat_uv / sat_uv_to_xz)
## - Fare + çoklu dokunmatik (multi-touch) pan, zoom, pinch-zoom ve tek dokunuş/tıkla waypoint ekleme!

signal closed

const C_PANEL := Color(0.035, 0.047, 0.066, 0.94)
const C_ELEV := Color("19202b")
const C_BORDER := Color("2a3444")
const C_GOLD := Color("00d4ff")       # G1000 Cyan (eski altın kalktı)
const C_CYAN := Color("00d4ff")
const C_MAGENTA := Color("ff2ef0")    # G1000 GPS Magenta
const C_GREEN := Color("00e054")      # G1000 Active Green
const C_INK := Color("f0f4f8")
const C_MUTED := Color("8896ab")
const C_VOID := Color("0a0d12")

var world: WorldBuilder
var fm: JSBSimClient
var plan: FlightPlan

var _sat_base: Texture2D
var _patches: Array[Dictionary] = [] # {"tex": Texture2D, "uv_rect": Rect2}
var _canvas: Control
var _lbl_summary: Label
var _lbl_cursor: Label
var _btn_add_mode: Button
var _btn_wp_list: Button
var _wp_drawer: PanelContainer
var _wp_list_box: VBoxContainer
var _default_alt_spin: SpinBox
var _default_alt_ft := 3000.0
var _vfr_rwy_idx := 0

var _zoom := 1.4
var _center_uv := Vector2(0.45, 0.42)
var _add_mode := true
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


func setup(w: WorldBuilder, f: JSBSimClient, fp: FlightPlan) -> void:
	world = w
	fm = f
	plan = fp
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
	_rebuild_wp_list()
	_update_labels()
	if _canvas != null:
		_canvas.queue_redraw()


func close_map() -> void:
	visible = false
	_dragging = false
	_touch_pts.clear()
	_prev_pinch_d = -1.0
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


func _mk_btn(txt: String, cb: Callable, border := C_BORDER, fg := C_INK, bg := C_ELEV, min_w := 68) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = Vector2(min_w, 40)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 11)
	b.add_theme_stylebox_override("normal", _box(bg, border, 1, 2, 8, 5))
	b.add_theme_stylebox_override("hover", _box(bg.lightened(0.16), C_GOLD, 1, 2, 8, 5))
	b.add_theme_stylebox_override("pressed", _box(bg.darkened(0.15), C_GOLD, 1, 2, 8, 5))
	b.add_theme_color_override("font_color", fg)
	b.pressed.connect(cb)
	return b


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

	# Üst bar: Başlık, Zoom, Rota Presetleri, Kapat
	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_bottom = 56
	top.add_theme_stylebox_override("panel", _box(C_PANEL, C_BORDER, 1, 0, 10, 6))
	root.add_child(top)
	var th := HBoxContainer.new()
	th.add_theme_constant_override("separation", 6)
	top.add_child(th)

	var title := Label.new()
	title.text = "UYDU HARİTA & UÇUŞ PLANI"
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", C_GOLD)
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(title)

	var tsp := Control.new()
	tsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.add_child(tsp)

	th.add_child(_mk_btn("İST→ESK", func(): if plan != null: plan.load_preset(world, "ist_esk"); _refresh_map(), C_BORDER, C_INK, C_ELEV, 74))
	th.add_child(_mk_btn("DİREKT", func(): if plan != null: plan.load_preset(world, "direct"); _refresh_map(), C_BORDER, C_INK, C_ELEV, 64))
	th.add_child(_mk_btn("BOĞAZ", func(): if plan != null: plan.load_preset(world, "bosphorus"); _refresh_map(), C_BORDER, C_INK, C_ELEV, 60))
	th.add_child(_mk_btn("ULUDAĞ", func(): if plan != null: plan.load_preset(world, "uludag"); _refresh_map(), C_BORDER, C_INK, C_ELEV, 64))
	th.add_child(_mk_btn("VFR FİNAL", func():
		if plan != null and world != null:
			var rwy: Dictionary = Autopilot.ILS_RUNWAYS[_vfr_rwy_idx % Autopilot.ILS_RUNWAYS.size()]
			_vfr_rwy_idx = (_vfr_rwy_idx + 1) % Autopilot.ILS_RUNWAYS.size()
			plan.add_vfr_final(world, rwy)
			_refresh_map(), C_GREEN, C_GREEN, C_ELEV, 82))
	_btn_wp_list = _mk_btn("WP İRTİFA", func():
		if _wp_drawer != null:
			_wp_drawer.visible = not _wp_drawer.visible
			if _wp_drawer.visible:
				_rebuild_wp_list(), C_MAGENTA, C_MAGENTA, C_ELEV, 82)
	th.add_child(_btn_wp_list)
	th.add_child(_mk_btn("✕ KAPAT", close_map, C_GOLD, C_VOID, C_GOLD, 80))

	# Sağ tarafta açılır Waypoint İrtifa Düzenleme Paneli
	_wp_drawer = PanelContainer.new()
	_wp_drawer.anchor_left = 1.0
	_wp_drawer.anchor_right = 1.0
	_wp_drawer.anchor_top = 0.0
	_wp_drawer.anchor_bottom = 1.0
	_wp_drawer.offset_left = -258.0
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

	# Alt bar: Araçlar + Varsayılan WP İrtifa + Rota Özeti + İmleç Koordinatları
	var bot := PanelContainer.new()
	bot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot.offset_top = -60
	bot.add_theme_stylebox_override("panel", _box(C_PANEL, C_BORDER, 1, 0, 10, 6))
	root.add_child(bot)
	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 6)
	bot.add_child(bh)

	_btn_add_mode = _mk_btn("+ WP EKLE ✓", func():
		_add_mode = not _add_mode
		_btn_add_mode.text = "+ WP EKLE ✓" if _add_mode else "PAN MODU"
		_btn_add_mode.add_theme_color_override("font_color", C_MAGENTA if _add_mode else C_MUTED),
		C_MAGENTA, C_MAGENTA, C_ELEV, 104)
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


func _rebuild_wp_list() -> void:
	if _wp_list_box == null:
		return
	for ch in _wp_list_box.get_children():
		ch.queue_free()
	if plan == null or plan.waypoints.is_empty():
		var el := Label.new()
		el.text = "Sol tıkla waypoint ekleyin.\nSağ tık sürükleyip gezinin."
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
				_refresh_map(), C_BORDER, Color("ff6666"), C_ELEV, 28)
		db.custom_minimum_size = Vector2(28, 28)
		row.add_child(db)
		_wp_list_box.add_child(row)


func _refresh_map() -> void:
	_rebuild_wp_list()
	_update_labels()
	if _canvas != null:
		_canvas.queue_redraw()


func _map_rect() -> Rect2:
	var sz := _canvas.size
	var base := minf(sz.x, sz.y - 116.0) * _zoom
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
	if plan == null or plan.waypoints.is_empty():
		_lbl_summary.text = "ROTA YOK · Sol tık: WP ekle · Sağ tık sürükle: Gez"
	else:
		var tot_nm := plan.get_total_distance_nm()
		var gs := maxf(fm.out_speed if fm != null else 0.0, 90.0)
		var ete_s := (tot_nm * 1852.0) / gs
		var mm := int(ete_s) / 60
		var ss := int(ete_s) % 60
		_lbl_summary.text = "%s · %d WP · %.1f NM · ETE %02d:%02d" % [plan.route_name, plan.waypoints.size(), tot_nm, mm, ss]
	if world != null and _lbl_cursor != null:
		var xz := world.sat_uv_to_xz(_cursor_uv.x, _cursor_uv.y)
		var ll := world.xz_to_ll(xz.x, xz.y)
		var el := maxf(world.height(xz.x, xz.y), 0.0)
		_lbl_cursor.text = "%.4f°N  %.4f°E  ·  RAKIM %.0f m  ·  ZOOM %.1fx" % [ll.y, ll.x, el, _zoom]


func _try_add_wp_at_screen(p: Vector2) -> void:
	if not _add_mode or world == null or plan == null:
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
					_try_add_wp_at_screen(mb.position)
			else:
				if _drag_btn == MOUSE_BUTTON_LEFT:
					_dragging = false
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
				_try_add_wp_at_screen(st.position)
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

	# 3) Havalimanları / Yer işaretleri
	for lm in world.landmarks:
		var lp: Vector2 = lm["pos"]
		var uv := world.xz_to_sat_uv(lp.x, lp.y)
		var sp := _uv_to_scr(uv)
		var col: Color = lm["col"]
		_canvas.draw_rect(Rect2(sp - Vector2(4, 4), Vector2(8, 8)), col)
		_canvas.draw_rect(Rect2(sp - Vector2(4, 4), Vector2(8, 8)), Color.BLACK, false, 1.0)
		_canvas.draw_string(_font, sp + Vector2(8, 4), str(lm["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)

	# 4) Uçuş İzi (Breadcrumb trail)
	if plan != null and plan.trail.size() >= 2:
		var tpts := PackedVector2Array()
		for tp in plan.trail:
			tpts.append(_uv_to_scr(world.xz_to_sat_uv(tp.x, tp.y)))
		_canvas.draw_polyline(tpts, Color(0.22, 0.90, 1.0, 0.78), 2.0)

	# 5) Uçuş Planı Rotası ve Waypoint'ler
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

	# 6) Uçağın canlı konumu ve yönü
	if fm != null:
		var ap := _uv_to_scr(world.xz_to_sat_uv(fm.pos.x, fm.pos.z))
		var fwd := -fm.basis.z
		var f2 := Vector2(fwd.x, fwd.z)
		if f2.length_squared() < 1e-4:
			f2 = Vector2(0, -1)
		else:
			f2 = f2.normalized()
		var rt := Vector2(-f2.y, f2.x)
		# Aktif WP'ye kesikli yön çizgisi
		if plan != null and not plan.waypoints.is_empty() and plan.active_idx < plan.waypoints.size() and not bool(plan.waypoints[plan.active_idx]["passed"]):
			var aw2: Vector2 = plan.waypoints[plan.active_idx]["pos"]
			_canvas.draw_line(ap, _uv_to_scr(world.xz_to_sat_uv(aw2.x, aw2.y)), Color(0.83, 0.69, 0.22, 0.55), 1.4)
		var tri := PackedVector2Array([ap + f2 * 14.0, ap - f2 * 9.0 - rt * 8.0, ap - f2 * 5.0, ap - f2 * 9.0 + rt * 8.0])
		_canvas.draw_colored_polygon(tri, C_INK)
		_canvas.draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[3], tri[0]]), Color.BLACK, 1.5)
