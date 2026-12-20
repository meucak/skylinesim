class_name TouchControls
extends CanvasLayer
## S13 Scandinavian Cockpit — Tam mobil uyarlamalı çoklu dokunmatik uçuş kontrolleri.
## - Safe-area (çentik / yuvarlatılmış köşe) korumalı dinamik yerleşim
## - Ayarlanabilir stick_scale (0.65..1.65), ui_scale (0.75..1.45), opaklık, sol el modu,
##   yüzer (floating) joystick, expo eğrisi, Gyro/Eğim modu
## - Üst bar: [☰ MENÜ] (ESC gibi), [MAP], [CAM], [EĞİM], [⚙] — minimap ile çakışmaz!
## - Alt şerit: [TAKIM], [F-], [F °], [H.FRN], [FREN], [TRİM], [MOD], [HUD]
## - Boş gökyüzü sürükleme: F1 Kokpit bakış / F2 Orbit · Çift parmak pinch: zoom · Çift tık: bakış ortala

signal pause_pressed
signal map_pressed
signal settings_pressed
signal cam_pressed
signal recenter_cam_pressed
signal gear_pressed
signal flap_step_pressed(delta: int)
signal speedbrake_pressed
signal trim_pressed
signal mode_pressed
signal hud_pressed

const C_BG_BASE := Color(0.03, 0.038, 0.048, 0.56)
const C_BG_ACT_BASE := Color(0.83, 0.69, 0.22, 0.30)
const C_BORDER_BASE := Color(0.28, 0.34, 0.42, 0.78)
const C_GOLD := Color(0.83, 0.69, 0.22, 0.95)
const C_INK := Color(0.95, 0.96, 0.97, 0.96)
const C_MUTED := Color(0.64, 0.70, 0.76, 0.92)
const C_AMBER := Color(1.0, 0.62, 0.14, 0.96)
const C_RED := Color(1.0, 0.28, 0.24, 0.96)
const C_GREEN := Color(0.23, 1.0, 0.45, 0.94)
const C_CYAN := Color(0.24, 0.88, 1.0, 0.94)

var active := false
var pitch := 0.0
var roll := 0.0
var yaw := 0.0
var brake_hold := false
var throttle_val := 0.0
var throttle_touched := false
var gyro_enabled := false

# Özelleştirilebilir kontrol ayarları (SettingsStore tarafından senkronlanır)
var stick_scale := 1.0
var ui_scale := 1.0
var controls_opacity := 0.85
var left_handed := false
var floating_stick := false
var stick_expo := 0.35

# Dışarıdan güncellenen durum yansımaları (label & renk için)
var gear_down := true
var gear_retractable := true
var flaps_deg := 0.0
var speedbrake_on := false
var assist_on := false
var cam_label := "F4"
var hud_label := "FULL"

# Gökyüzü sürükleme & pinch (kamera için)
var cam_drag_delta := Vector2.ZERO
var pinch_zoom_delta := 0.0

var _root: Control
var _thr_rect := Rect2()
var _rud_rect := Rect2()
var _stick_rect := Rect2()
var _stick_zone := Rect2()
var _stick_rest_center := Vector2.ZERO
var _stick_center := Vector2.ZERO
var _stick_rad := 82.0
var _btn_rects: Array[Dictionary] = []
var _safe_pad := Vector4(0.0, 0.0, 0.0, 0.0) # left, top, right, bottom

var _thr_finger := -1
var _rud_finger := -1
var _stick_finger := -1
var _brake_finger := -1
var _btn_fingers := {}   # finger_idx -> id
var _sky_fingers := {}   # finger_idx -> Vector2
var _prev_pinch_dist := -1.0
var _last_sky_tap_ms := 0
var _sky_down_pos := {}  # finger_idx -> Vector2

var _gyro_zero := Vector3.ZERO
var _stick_puck := Vector2.ZERO  # -1..+1 görsel
var _rud_raw := 0.0
var _dirty := true
var _font: Font


func _ready() -> void:
	layer = 12
	_font = ThemeDB.fallback_font
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.draw.connect(_draw_all)
	_root.resized.connect(_layout)
	add_child(_root)
	_layout()


func apply_settings(cfg: SettingsStore) -> void:
	if cfg == null:
		return
	stick_scale = clampf(cfg.stick_scale, 0.65, 1.65)
	ui_scale = clampf(cfg.ui_scale, 0.75, 1.45)
	controls_opacity = clampf(cfg.controls_opacity, 0.30, 1.0)
	left_handed = cfg.left_handed
	floating_stick = cfg.floating_stick
	stick_expo = clampf(cfg.stick_expo, 0.0, 0.70)
	if cfg.gyro_enabled != gyro_enabled:
		gyro_enabled = cfg.gyro_enabled
		if gyro_enabled:
			_gyro_zero = Input.get_accelerometer()
	_layout()
	if _root != null:
		_root.queue_redraw()


func set_active(on: bool) -> void:
	active = on
	visible = on
	if not on:
		_reset_inputs()
	else:
		_layout()
		if _root != null:
			_root.queue_redraw()


func _reset_inputs() -> void:
	pitch = 0.0
	roll = 0.0
	yaw = 0.0
	brake_hold = false
	_rud_raw = 0.0
	_stick_puck = Vector2.ZERO
	_stick_center = _stick_rest_center
	_thr_finger = -1
	_rud_finger = -1
	_stick_finger = -1
	_brake_finger = -1
	_btn_fingers.clear()
	_sky_fingers.clear()
	_sky_down_pos.clear()
	_prev_pinch_dist = -1.0
	cam_drag_delta = Vector2.ZERO
	pinch_zoom_delta = 0.0


func consume_cam_drag() -> Vector2:
	var d := cam_drag_delta
	cam_drag_delta = Vector2.ZERO
	return d


func consume_pinch_zoom() -> float:
	var z := pinch_zoom_delta
	pinch_zoom_delta = 0.0
	return z


func _compute_safe_insets(vp_sz: Vector2) -> Vector4:
	var scr := Vector2(DisplayServer.screen_get_size())
	if scr.x < 10.0 or scr.y < 10.0:
		return Vector4.ZERO
	var safe := Rect2(DisplayServer.get_display_safe_area())
	if safe.size.x < 10.0 or safe.size.y < 10.0:
		return Vector4.ZERO
	var sx := vp_sz.x / scr.x
	var sy := vp_sz.y / scr.y
	var il := clampf(safe.position.x * sx, 0.0, 56.0)
	var it := clampf(safe.position.y * sy, 0.0, 34.0)
	var ir := clampf((scr.x - safe.end.x) * sx, 0.0, 56.0)
	var ib := clampf((scr.y - safe.end.y) * sy, 0.0, 32.0)
	return Vector4(il, it, ir, ib)


func _layout() -> void:
	if _root == null:
		return
	var sz := _root.size
	if sz.x < 10.0 or sz.y < 10.0:
		return

	_safe_pad = _compute_safe_insets(sz)
	var sl := _safe_pad.x
	var st := _safe_pad.y
	var sr := _safe_pad.z
	var sb := _safe_pad.w

	var us := clampf(ui_scale, 0.75, 1.45)
	var ss := clampf(stick_scale, 0.65, 1.65)
	var pad := clampf(sz.x * 0.016, 12.0, 24.0)
	var usable_w := sz.x - sl - sr - pad * 2.0

	var bot_h := clampf(48.0 * us, 38.0, 66.0)
	var bot_y := sz.y - sb - bot_h - 10.0

	# Lövye (Virtual Stick) boyutu — kullanıcı tarafından tam ölçeklenebilir!
	var base_rad := clampf(minf(sz.x * 0.10, sz.y * 0.185), 68.0, 102.0)
	_stick_rad = clampf(base_rad * ss, 48.0, minf(sz.y * 0.28, 165.0))

	# Gaz Quadrant'ı
	var thr_w := clampf(sz.x * 0.058 * us, 52.0, 92.0)
	var thr_h := clampf(sz.y * 0.44 * lerpf(1.0, us, 0.45), 165.0, sz.y * 0.62)
	var rud_h := clampf(46.0 * us, 36.0, 62.0)
	var rud_w := clampf(sz.x * 0.155 * lerpf(1.0, us, 0.35), 140.0, 240.0)
	var thr_y := maxf(bot_y - rud_h - 26.0 - thr_h, st + 68.0)

	if left_handed:
		# Sol El: Lövye solda, Gaz & Rudder sağda
		_stick_rest_center = Vector2(sl + pad + _stick_rad + 8.0, bot_y - _stick_rad - 16.0)
		_thr_rect = Rect2(sz.x - sr - pad - thr_w, thr_y, thr_w, thr_h)
		_rud_rect = Rect2(sz.x - sr - pad - rud_w, bot_y - rud_h - 10.0, rud_w, rud_h)
		_stick_zone = Rect2(sl, st + 64.0, sz.x * 0.46, bot_y - (st + 64.0))
	else:
		# Standart: Gaz & Rudder solda, Lövye sağda
		_thr_rect = Rect2(sl + pad, thr_y, thr_w, thr_h)
		_rud_rect = Rect2(sl + pad, bot_y - rud_h - 10.0, rud_w, rud_h)
		_stick_rest_center = Vector2(sz.x - sr - pad - _stick_rad - 8.0, bot_y - _stick_rad - 16.0)
		_stick_zone = Rect2(sz.x * 0.54, st + 64.0, sz.x * 0.46 - sr, bot_y - (st + 64.0))

	if _stick_finger == -1:
		_stick_center = _stick_rest_center
	_stick_rect = Rect2(_stick_center - Vector2(_stick_rad + 14.0, _stick_rad + 14.0), Vector2((_stick_rad + 14.0) * 2.0, (_stick_rad + 14.0) * 2.0))

	_btn_rects.clear()
	# Üst orta-sağ aksiyon barı (minimap'in soluna, ekran taşmadan!)
	var top_y := st + 10.0
	var top_h := clampf(40.0 * lerpf(1.0, us, 0.5), 36.0, 52.0)
	var minimap_reserve := 162.0 + sr if sz.x >= 900.0 else 138.0 + sr
	var rx := sz.x - minimap_reserve
	var top_specs := [
		["pause", clampf(72.0 * us, 62.0, 96.0)],
		["map", clampf(56.0 * us, 48.0, 74.0)],
		["cam", clampf(54.0 * us, 46.0, 72.0)],
		["gyro", clampf(58.0 * us, 48.0, 78.0)],
		["cfg", clampf(42.0 * us, 38.0, 56.0)],
	]
	var tgap := 5.0
	var cur_x := rx
	for tsp in top_specs:
		var bw := float(tsp[1])
		cur_x -= bw
		_btn_rects.append({"id": str(tsp[0]), "rect": Rect2(cur_x, top_y, bw, top_h), "label": ""})
		cur_x -= tgap

	# Alt merkez sistem şeridi (otomatik sığdırma — rud/stick ile çakışmaz!)
	var specs := [
		["gear", 74.0],
		["flap_dn", 46.0],
		["flap_up", 60.0],
		["sb", 68.0],
		["brake", 68.0],
		["trim", 58.0],
		["mode", 54.0],
		["hud", 56.0],
	]
	var gap := 5.0
	var base_total := -gap
	for sp in specs:
		base_total += float(sp[1]) + gap
	var desired_w := base_total * us
	var max_bar_w := maxf(usable_w - 20.0, 320.0)
	var fit_scale := minf(us, max_bar_w / maxf(base_total, 1.0))
	if desired_w > max_bar_w:
		fit_scale = max_bar_w / base_total
	var total_w := base_total * fit_scale
	var bx := sl + pad + (usable_w - total_w) * 0.5
	for sp in specs:
		var bw := float(sp[1]) * fit_scale
		_btn_rects.append({"id": str(sp[0]), "rect": Rect2(bx, bot_y, bw, bot_h), "label": ""})
		bx += bw + gap * fit_scale
	_dirty = true


func _button_text(id: String) -> String:
	match id:
		"pause": return "☰ MENÜ"
		"map": return "MAP"
		"cam": return cam_label
		"gyro": return "EĞİM ✓" if gyro_enabled else "EĞİM"
		"cfg": return "⚙"
		"gear":
			if not gear_retractable:
				return "SABİT"
			return "TAKIM ▼" if gear_down else "TAKIM ▲"
		"flap_dn": return "F-"
		"flap_up": return "F %d°" % int(flaps_deg)
		"sb": return "H.FRN ✓" if speedbrake_on else "H.FRN"
		"brake": return "FREN"
		"trim": return "TRİM"
		"mode": return "AST" if assist_on else "SIM"
		"hud": return hud_label
	return id


func _button_active(id: String) -> bool:
	match id:
		"gyro": return gyro_enabled
		"gear": return gear_retractable and gear_down
		"flap_up": return flaps_deg > 1.0
		"sb": return speedbrake_on
		"brake": return brake_hold
		"mode": return assist_on
	return false


func _input(ev: InputEvent) -> void:
	if not active:
		return
	if ev is InputEventScreenTouch:
		var st := ev as InputEventScreenTouch
		if st.pressed:
			_handle_down(st.index, st.position)
		else:
			_handle_up(st.index)
	elif ev is InputEventScreenDrag:
		var sd := ev as InputEventScreenDrag
		_handle_drag(sd.index, sd.position, sd.relative)


func _handle_down(idx: int, pos: Vector2) -> void:
	# 1) Butonlar (küçük taşma payı)
	for b in _btn_rects:
		var r: Rect2 = b["rect"]
		if r.grow(4.0).has_point(pos):
			var id: String = b["id"]
			_btn_fingers[idx] = id
			if id == "brake":
				brake_hold = true
				_brake_finger = idx
			else:
				_fire_button(id)
			_dirty = true
			get_viewport().set_input_as_handled()
			return

	# 2) Gaz quadrant'ı
	if _thr_finger == -1 and _thr_rect.grow(16.0).has_point(pos):
		_thr_finger = idx
		_update_throttle(pos.y)
		get_viewport().set_input_as_handled()
		return

	# 3) Rudder şeridi
	if _rud_finger == -1 and _rud_rect.grow(12.0).has_point(pos):
		_rud_finger = idx
		_update_rudder(pos.x)
		get_viewport().set_input_as_handled()
		return

	# 4) Sanal Lövye (sabit veya yüzer!)
	if _stick_finger == -1:
		if floating_stick and _stick_zone.has_point(pos):
			_stick_finger = idx
			_stick_center = pos
			_stick_rect = Rect2(_stick_center - Vector2(_stick_rad + 14.0, _stick_rad + 14.0), Vector2((_stick_rad + 14.0) * 2.0, (_stick_rad + 14.0) * 2.0))
			_stick_puck = Vector2.ZERO
			_dirty = true
			get_viewport().set_input_as_handled()
			return
		elif _stick_rect.grow(14.0).has_point(pos):
			_stick_finger = idx
			_update_stick(pos)
			get_viewport().set_input_as_handled()
			return

	# 5) Boş gökyüzü — kamera sürükleme / pinch zoom / çift tık ortala
	_sky_fingers[idx] = pos
	_sky_down_pos[idx] = pos
	if _sky_fingers.size() == 2:
		var vals := _sky_fingers.values()
		_prev_pinch_dist = (vals[0] as Vector2).distance_to(vals[1] as Vector2)


func _handle_drag(idx: int, pos: Vector2, rel: Vector2) -> void:
	if idx == _thr_finger:
		_update_throttle(pos.y)
		get_viewport().set_input_as_handled()
		return
	if idx == _rud_finger:
		_update_rudder(pos.x)
		get_viewport().set_input_as_handled()
		return
	if idx == _stick_finger:
		_update_stick(pos)
		get_viewport().set_input_as_handled()
		return
	if _btn_fingers.has(idx):
		get_viewport().set_input_as_handled()
		return
	if _sky_fingers.has(idx):
		_sky_fingers[idx] = pos
		if _sky_fingers.size() == 1:
			cam_drag_delta += rel
		elif _sky_fingers.size() >= 2:
			var vals := _sky_fingers.values()
			var d := (vals[0] as Vector2).distance_to(vals[1] as Vector2)
			if _prev_pinch_dist > 0.0:
				pinch_zoom_delta += (_prev_pinch_dist - d) * 0.045
			_prev_pinch_dist = d


func _handle_up(idx: int) -> void:
	if idx == _thr_finger:
		_thr_finger = -1
		_dirty = true
	if idx == _rud_finger:
		_rud_finger = -1
		_rud_raw = 0.0
		_dirty = true
	if idx == _stick_finger:
		_stick_finger = -1
		_stick_puck = Vector2.ZERO
		if floating_stick:
			_stick_center = _stick_rest_center
			_stick_rect = Rect2(_stick_center - Vector2(_stick_rad + 14.0, _stick_rad + 14.0), Vector2((_stick_rad + 14.0) * 2.0, (_stick_rad + 14.0) * 2.0))
		_dirty = true
	if idx == _brake_finger:
		_brake_finger = -1
		brake_hold = false
		_dirty = true
	_btn_fingers.erase(idx)
	if _sky_fingers.has(idx) and _sky_down_pos.has(idx):
		var moved := (_sky_fingers[idx] as Vector2).distance_to(_sky_down_pos[idx] as Vector2)
		if moved < 14.0:
			var now := Time.get_ticks_msec()
			if now - _last_sky_tap_ms < 320:
				recenter_cam_pressed.emit()
				_last_sky_tap_ms = 0
			else:
				_last_sky_tap_ms = now
	_sky_down_pos.erase(idx)
	_sky_fingers.erase(idx)
	if _sky_fingers.size() < 2:
		_prev_pinch_dist = -1.0


func _fire_button(id: String) -> void:
	match id:
		"pause": pause_pressed.emit()
		"map": map_pressed.emit()
		"settings", "cfg": settings_pressed.emit()
		"cam": cam_pressed.emit()
		"gyro":
			gyro_enabled = not gyro_enabled
			if gyro_enabled:
				_gyro_zero = Input.get_accelerometer()
		"gear": gear_pressed.emit()
		"flap_dn": flap_step_pressed.emit(-1)
		"flap_up": flap_step_pressed.emit(1)
		"sb": speedbrake_pressed.emit()
		"trim": trim_pressed.emit()
		"mode": mode_pressed.emit()
		"hud": hud_pressed.emit()


func _update_throttle(y: float) -> void:
	var pad_in := 12.0
	var top := _thr_rect.position.y + pad_in
	var bot := _thr_rect.end.y - pad_in
	throttle_val = clampf(1.0 - (y - top) / maxf(bot - top, 1.0), 0.0, 1.0)
	throttle_touched = true
	_dirty = true


func _update_rudder(x: float) -> void:
	var cx := _rud_rect.get_center().x
	var hw := maxf(_rud_rect.size.x * 0.5 - 12.0, 1.0)
	_rud_raw = clampf((x - cx) / hw, -1.0, 1.0)
	if absf(_rud_raw) < 0.08:
		_rud_raw = 0.0
	_dirty = true


func _update_stick(pos: Vector2) -> void:
	var d := (pos - _stick_center) / maxf(_stick_rad, 1.0)
	var m := d.length()
	if m > 1.0:
		d /= m
	_stick_puck = d
	_dirty = true


func _expo(v: float, e := 0.35) -> float:
	return v * (1.0 - e) + v * absf(v) * e


func _process(dt: float) -> void:
	if not active:
		return
	var target_r := 0.0
	var target_p := 0.0
	if _stick_finger != -1:
		var sx := _stick_puck.x
		var sy := _stick_puck.y
		if absf(sx) < 0.06: sx = 0.0
		if absf(sy) < 0.06: sy = 0.0
		target_r = _expo(sx, stick_expo)
		target_p = _expo(sy, stick_expo)
	elif gyro_enabled:
		var acc := Input.get_accelerometer()
		if acc.length_squared() > 1.0:
			var dx := (acc.y - _gyro_zero.y) / 4.2
			var dy := (acc.z - _gyro_zero.z) / 4.2
			target_r = _expo(clampf(dx, -1.0, 1.0), stick_expo * 0.7)
			target_p = _expo(clampf(dy, -1.0, 1.0), stick_expo * 0.7)
			if absf(target_r) < 0.05: target_r = 0.0
			if absf(target_p) < 0.05: target_p = 0.0

	var rate := 9.0 if _stick_finger != -1 else 6.5
	roll = move_toward(roll, target_r, rate * dt)
	pitch = move_toward(pitch, target_p, rate * dt)
	yaw = move_toward(yaw, _rud_raw, 8.0 * dt)

	if _dirty:
		_dirty = false
		_root.queue_redraw()
	elif _stick_finger != -1 or _rud_finger != -1 or _thr_finger != -1 or gyro_enabled:
		_root.queue_redraw()


func _sc(c: Color) -> Color:
	return Color(c.r, c.g, c.b, c.a * controls_opacity)


func _draw_all() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	var c_bg := _sc(C_BG_BASE)
	var c_bg_act := _sc(C_BG_ACT_BASE)
	var c_bd := _sc(C_BORDER_BASE)
	var c_gold := _sc(C_GOLD)
	var c_ink := _sc(C_INK)
	var c_muted := _sc(C_MUTED)
	var c_amber := _sc(C_AMBER)
	var c_red := _sc(C_RED)
	var c_green := _sc(C_GREEN)
	var c_cyan := _sc(C_CYAN)

	var fsz := int(clampf(11.0 * lerpf(1.0, ui_scale, 0.45), 10.0, 15.0))

	# 1) Gaz Quadrant'ı
	var tr := _thr_rect
	_root.draw_rect(tr, c_bg)
	_root.draw_rect(tr, c_gold if _thr_finger != -1 else c_bd, false, 1.5)
	var pad_in := 12.0
	var inner_h := tr.size.y - pad_in * 2.0
	var ab_y := tr.position.y + pad_in + inner_h * 0.15
	_root.draw_rect(Rect2(tr.position.x + 2, tr.position.y + 2, tr.size.x - 4, ab_y - tr.position.y), Color(1.0, 0.52, 0.12, 0.18 * controls_opacity))
	_root.draw_line(Vector2(tr.position.x + 4, ab_y), Vector2(tr.end.x - 4, ab_y), c_amber, 1.2)
	for i in 5:
		var ty := tr.position.y + pad_in + inner_h * (float(i) / 4.0)
		_root.draw_line(Vector2(tr.position.x + 6, ty), Vector2(tr.position.x + 16, ty), c_muted, 1.0)
	var knob_y := tr.end.y - pad_in - inner_h * clampf(throttle_val, 0.0, 1.0)
	var fill_col := c_amber if throttle_val > 0.85 else c_gold
	_root.draw_rect(Rect2(tr.get_center().x - 5, knob_y, 10, (tr.end.y - pad_in) - knob_y), Color(fill_col.r, fill_col.g, fill_col.b, 0.55 * controls_opacity))
	_root.draw_rect(Rect2(tr.position.x + 7, knob_y - 9, tr.size.x - 14, 18), fill_col)
	_root.draw_rect(Rect2(tr.position.x + 7, knob_y - 9, tr.size.x - 14, 18), Color(0.05, 0.06, 0.08, controls_opacity), false, 1.2)
	_root.draw_string(_font, Vector2(tr.position.x, tr.position.y - 7), "GAZ", HORIZONTAL_ALIGNMENT_CENTER, tr.size.x, fsz, c_muted)
	var t_lbl := "AB" if throttle_val > 0.94 else ("%d%%" % int(round(throttle_val * 100.0)))
	_root.draw_string(_font, Vector2(tr.position.x, tr.end.y + 14), t_lbl, HORIZONTAL_ALIGNMENT_CENTER, tr.size.x, fsz, fill_col)

	# 2) Rudder Pedalları Şeridi
	var rr := _rud_rect
	_root.draw_rect(rr, c_bg)
	_root.draw_rect(rr, c_gold if _rud_finger != -1 else c_bd, false, 1.4)
	var rcx := rr.get_center().x
	_root.draw_line(Vector2(rcx, rr.position.y + 6), Vector2(rcx, rr.end.y - 6), c_muted, 1.2)
	var r_knob_x := rcx + _rud_raw * (rr.size.x * 0.5 - 14.0)
	_root.draw_rect(Rect2(r_knob_x - 11, rr.position.y + 6, 22, rr.size.y - 12), c_gold if _rud_finger != -1 else Color(0.83, 0.69, 0.22, 0.72 * controls_opacity))
	_root.draw_string(_font, Vector2(rr.position.x + 8, rr.get_center().y + 5), "◄", HORIZONTAL_ALIGNMENT_LEFT, -1, fsz + 2, c_muted)
	_root.draw_string(_font, Vector2(rr.end.x - 20, rr.get_center().y + 5), "►", HORIZONTAL_ALIGNMENT_LEFT, -1, fsz + 2, c_muted)
	_root.draw_string(_font, Vector2(rr.position.x, rr.position.y - 5), "RUDDER", HORIZONTAL_ALIGNMENT_CENTER, rr.size.x, fsz - 1, c_muted)

	# 3) Sanal Lövye (Joystick)
	var sc := _stick_center
	var sr := _stick_rad
	_root.draw_circle(sc, sr, c_bg)
	_root.draw_arc(sc, sr, 0, TAU, 48, c_gold if _stick_finger != -1 else c_bd, 1.6)
	_root.draw_arc(sc, sr * 0.5, 0, TAU, 36, Color(0.55, 0.62, 0.70, 0.28 * controls_opacity), 1.0)
	_root.draw_line(sc - Vector2(sr - 8, 0), sc + Vector2(sr - 8, 0), Color(0.55, 0.62, 0.70, 0.24 * controls_opacity), 1.0)
	_root.draw_line(sc - Vector2(0, sr - 8), sc + Vector2(0, sr - 8), Color(0.55, 0.62, 0.70, 0.24 * controls_opacity), 1.0)
	var puck_pos := sc + _stick_puck * sr
	if _stick_finger == -1 and gyro_enabled:
		puck_pos = sc + Vector2(roll, pitch) * sr
	var puck_r := clampf(sr * 0.25, 16.0, 32.0)
	_root.draw_line(sc, puck_pos, Color(0.83, 0.69, 0.22, 0.45 * controls_opacity), 2.0)
	_root.draw_circle(puck_pos, puck_r, c_gold if _stick_finger != -1 else Color(0.83, 0.69, 0.22, 0.78 * controls_opacity))
	_root.draw_circle(puck_pos, puck_r, Color(0.05, 0.06, 0.08, controls_opacity), false, 1.6)
	_root.draw_circle(puck_pos, maxf(puck_r * 0.28, 4.5), Color(0.05, 0.06, 0.08, controls_opacity))
	var st_lbl := "EĞİM" if gyro_enabled else ("LÖVYE · YÜZER" if floating_stick else "LÖVYE")
	_root.draw_string(_font, Vector2(sc.x - 60, sc.y - sr - 7), st_lbl, HORIZONTAL_ALIGNMENT_CENTER, 120.0, fsz - 1, c_gold if gyro_enabled else c_muted)

	# 4) Butonlar
	for b in _btn_rects:
		var id: String = b["id"]
		var r: Rect2 = b["rect"]
		var is_act := _button_active(id)
		var is_down := _btn_fingers.values().has(id)
		var bg := Color(0.83, 0.69, 0.22, 0.45 * controls_opacity) if is_down else (c_bg_act if is_act else c_bg)
		var bd := c_gold if (is_act or is_down) else c_bd
		var col := c_ink if (is_act or is_down) else c_muted
		if id == "pause":
			bd = c_gold
			col = c_ink
			bg = Color(0.14, 0.12, 0.06, 0.78 * controls_opacity) if not is_down else Color(0.83, 0.69, 0.22, 0.55)
		elif id == "map":
			bd = c_cyan
			col = c_cyan if not is_down else c_ink
		elif id == "brake" and brake_hold:
			bg = Color(0.95, 0.24, 0.20, 0.48 * controls_opacity)
			bd = c_red
			col = c_ink
		elif id == "sb" and speedbrake_on:
			bg = Color(1.0, 0.52, 0.14, 0.36 * controls_opacity)
			bd = c_amber
			col = c_amber
		elif id == "gear" and gear_retractable and gear_down:
			bd = c_green
			col = c_green
		_root.draw_rect(r, bg)
		_root.draw_rect(r, bd, false, 1.3)
		var txt := _button_text(id)
		var bfsz := int(clampf(r.size.y * 0.25, 10.0, 14.0))
		if id == "cfg":
			bfsz += 3
		_root.draw_string(_font, Vector2(r.position.x, r.get_center().y + bfsz * 0.35), txt, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, bfsz, col)
