class_name TouchControls
extends CanvasLayer
## S13 Scandinavian Cockpit — Çoklu dokunmatik (multi-touch) mobil uçuş kontrolleri.
## - Sol: Dikey Gaz Quadrant'ı (WE/AB kademeli) + Altında yaylı Rudder pedalı şeridi
## - Sağ: Yaylı sanal Lövye (Pitch / Roll) + isteğe bağlı Gyro/Eğim modu
## - Üst: [❚❚] Duraklat, [CAM] Kamera, [GYRO] Eğim
## - Alt şerit: [TAKIM], [F-]/[F+], [H.FRN], [FREN], [TRİM], [MOD], [HUD]
## - Boş ekran sürükleme: F1 Kokpit bakış / F2 Orbit · Çift parmak pinch: F2 zoom

signal pause_pressed
signal cam_pressed
signal gear_pressed
signal flap_step_pressed(delta: int)
signal speedbrake_pressed
signal trim_pressed
signal mode_pressed
signal hud_pressed

const C_BG := Color(0.03, 0.038, 0.048, 0.56)
const C_BG_ACT := Color(0.83, 0.69, 0.22, 0.28)
const C_BORDER := Color(0.28, 0.34, 0.42, 0.72)
const C_GOLD := Color(0.83, 0.69, 0.22, 0.94)
const C_INK := Color(0.95, 0.96, 0.97, 0.95)
const C_MUTED := Color(0.62, 0.68, 0.74, 0.90)
const C_AMBER := Color(1.0, 0.62, 0.14, 0.95)
const C_RED := Color(1.0, 0.28, 0.24, 0.95)
const C_GREEN := Color(0.23, 1.0, 0.45, 0.92)

var active := false
var pitch := 0.0
var roll := 0.0
var yaw := 0.0
var brake_hold := false
var throttle_val := 0.0
var throttle_touched := false
var gyro_enabled := false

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
var _stick_center := Vector2.ZERO
var _stick_rad := 82.0
var _btn_rects: Array[Dictionary] = []

var _thr_finger := -1
var _rud_finger := -1
var _stick_finger := -1
var _brake_finger := -1
var _btn_fingers := {}   # finger_idx -> id
var _sky_fingers := {}   # finger_idx -> Vector2
var _prev_pinch_dist := -1.0

var _gyro_zero := Vector3.ZERO
var _stick_puck := Vector2.ZERO  # -1..+1 görsel
var _rud_raw := 0.0
var _dirty := true


func _ready() -> void:
	layer = 12
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.draw.connect(_draw_all)
	_root.resized.connect(_layout)
	add_child(_root)
	_layout()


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
	_thr_finger = -1
	_rud_finger = -1
	_stick_finger = -1
	_brake_finger = -1
	_btn_fingers.clear()
	_sky_fingers.clear()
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


func _layout() -> void:
	if _root == null:
		return
	var sz := _root.size
	if sz.x < 10.0 or sz.y < 10.0:
		return

	var pad := clampf(sz.x * 0.018, 14.0, 26.0)
	var bot_h := 50.0
	var bot_y := sz.y - bot_h - 10.0

	# Sol Dikey Gaz Quadrant'ı
	var thr_w := clampf(sz.x * 0.062, 62.0, 82.0)
	var thr_h := clampf(sz.y * 0.48, 210.0, 320.0)
	var thr_y := sz.y - thr_h - bot_h - 76.0
	_thr_rect = Rect2(pad, maxf(thr_y, 70.0), thr_w, thr_h)

	# Sol Alt Rudder Şeridi (yaylı < RUD >)
	var rud_w := clampf(sz.x * 0.165, 168.0, 224.0)
	var rud_h := 48.0
	_rud_rect = Rect2(pad, bot_y - rud_h - 12.0, rud_w, rud_h)

	# Sağ Virtual Stick (Pitch / Roll)
	_stick_rad = clampf(minf(sz.x * 0.105, sz.y * 0.19), 76.0, 108.0)
	_stick_center = Vector2(sz.x - pad - _stick_rad - 8.0, bot_y - _stick_rad - 18.0)
	_stick_rect = Rect2(_stick_center - Vector2(_stick_rad + 14.0, _stick_rad + 14.0), Vector2((_stick_rad + 14.0) * 2.0, (_stick_rad + 14.0) * 2.0))

	_btn_rects.clear()
	# Üst orta-sağ aksiyon hapları (minimap'in soluna, ekran taşmadan!)
	var top_y := 12.0
	var top_h := 42.0
	var rx := sz.x - 196.0
	_btn_rects.append({"id": "pause", "rect": Rect2(rx - 54.0, top_y, 48.0, top_h), "label": "II"})
	_btn_rects.append({"id": "cam", "rect": Rect2(rx - 124.0, top_y, 64.0, top_h), "label": cam_label})
	_btn_rects.append({"id": "gyro", "rect": Rect2(rx - 194.0, top_y, 64.0, top_h), "label": "GYRO"})

	# Alt merkez sistem şeridi
	var specs := [
		["gear", 74.0],
		["flap_dn", 48.0],
		["flap_up", 62.0],
		["sb", 72.0],
		["brake", 72.0],
		["trim", 62.0],
		["mode", 58.0],
		["hud", 62.0],
	]
	var gap := 6.0
	var total_w := -gap
	for sp in specs:
		total_w += float(sp[1]) + gap
	var bx := (sz.x - total_w) * 0.5
	for sp in specs:
		var bw := float(sp[1])
		_btn_rects.append({"id": str(sp[0]), "rect": Rect2(bx, bot_y, bw, bot_h), "label": ""})
		bx += bw + gap
	_dirty = true


func _button_text(id: String) -> String:
	match id:
		"pause": return "II"
		"cam": return cam_label
		"gyro": return "EĞİM ✓" if gyro_enabled else "EĞİM"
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
	# 1) Butonlar
	for b in _btn_rects:
		var r: Rect2 = b["rect"]
		if r.has_point(pos):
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

	# 2) Gaz quadrant'ı (cömert dokunma payı)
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

	# 4) Sağ Sanal Lövye
	if _stick_finger == -1 and _stick_rect.grow(14.0).has_point(pos):
		_stick_finger = idx
		_update_stick(pos)
		get_viewport().set_input_as_handled()
		return

	# 5) Boş gökyüzü — kamera sürükleme / pinch zoom
	_sky_fingers[idx] = pos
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
		_dirty = true
	if idx == _brake_finger:
		_brake_finger = -1
		brake_hold = false
		_dirty = true
	_btn_fingers.erase(idx)
	_sky_fingers.erase(idx)
	if _sky_fingers.size() < 2:
		_prev_pinch_dist = -1.0


func _fire_button(id: String) -> void:
	match id:
		"pause": pause_pressed.emit()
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
		target_r = _expo(sx, 0.35)
		target_p = _expo(sy, 0.35) # + aşağı çekmek = burun yukarı (flight stick)
	elif gyro_enabled:
		var acc := Input.get_accelerometer()
		if acc.length_squared() > 1.0:
			var dx := (acc.y - _gyro_zero.y) / 4.2   # landscape tilt left/right
			var dy := (acc.z - _gyro_zero.z) / 4.2   # landscape tilt fwd/back
			target_r = _expo(clampf(dx, -1.0, 1.0), 0.25)
			target_p = _expo(clampf(dy, -1.0, 1.0), 0.25)
			if absf(target_r) < 0.05: target_r = 0.0
			if absf(target_p) < 0.05: target_p = 0.0

	var rate := 9.0 if _stick_finger != -1 else 6.5
	roll = move_toward(roll, target_r, rate * dt)
	pitch = move_toward(pitch, target_p, rate * dt)
	yaw = move_toward(yaw, _rud_raw, 8.0 * dt)

	if _dirty:
		_dirty = false
		_root.queue_redraw()
	elif _stick_finger != -1 or _rud_finger != -1 or _thr_finger != -1:
		_root.queue_redraw()


func _draw_all() -> void:
	var f := ThemeDB.fallback_font

	# 1) Gaz Quadrant'ı
	var tr := _thr_rect
	_root.draw_rect(tr, C_BG)
	_root.draw_rect(tr, C_GOLD if _thr_finger != -1 else C_BORDER, false, 1.5)
	var pad_in := 12.0
	var inner_h := tr.size.y - pad_in * 2.0
	var ab_y := tr.position.y + pad_in + inner_h * 0.15
	# AB/WE bölgesi işareti
	_root.draw_rect(Rect2(tr.position.x + 2, tr.position.y + 2, tr.size.x - 4, ab_y - tr.position.y), Color(1.0, 0.52, 0.12, 0.18))
	_root.draw_line(Vector2(tr.position.x + 4, ab_y), Vector2(tr.end.x - 4, ab_y), C_AMBER, 1.2)
	for i in 5:
		var ty := tr.position.y + pad_in + inner_h * (float(i) / 4.0)
		_root.draw_line(Vector2(tr.position.x + 6, ty), Vector2(tr.position.x + 16, ty), C_MUTED, 1.0)
	# Dolum barı + kol topuzu
	var knob_y := tr.end.y - pad_in - inner_h * clampf(throttle_val, 0.0, 1.0)
	var fill_col := C_AMBER if throttle_val > 0.85 else C_GOLD
	_root.draw_rect(Rect2(tr.get_center().x - 5, knob_y, 10, (tr.end.y - pad_in) - knob_y), Color(fill_col.r, fill_col.g, fill_col.b, 0.55))
	_root.draw_rect(Rect2(tr.position.x + 8, knob_y - 9, tr.size.x - 16, 18), fill_col)
	_root.draw_rect(Rect2(tr.position.x + 8, knob_y - 9, tr.size.x - 16, 18), Color(0.05, 0.06, 0.08), false, 1.2)
	_root.draw_string(f, Vector2(tr.position.x, tr.position.y - 8), "GAZ", HORIZONTAL_ALIGNMENT_CENTER, tr.size.x, 11, C_MUTED)
	var t_lbl := "AB" if throttle_val > 0.94 else ("%d%%" % int(round(throttle_val * 100.0)))
	_root.draw_string(f, Vector2(tr.position.x, tr.end.y + 15), t_lbl, HORIZONTAL_ALIGNMENT_CENTER, tr.size.x, 12, fill_col)

	# 2) Rudder Pedalları Şeridi
	var rr := _rud_rect
	_root.draw_rect(rr, C_BG)
	_root.draw_rect(rr, C_GOLD if _rud_finger != -1 else C_BORDER, false, 1.4)
	var rcx := rr.get_center().x
	_root.draw_line(Vector2(rcx, rr.position.y + 6), Vector2(rcx, rr.end.y - 6), C_MUTED, 1.2)
	var r_knob_x := rcx + _rud_raw * (rr.size.x * 0.5 - 14.0)
	_root.draw_rect(Rect2(r_knob_x - 11, rr.position.y + 6, 22, rr.size.y - 12), C_GOLD if _rud_finger != -1 else Color(0.83, 0.69, 0.22, 0.72))
	_root.draw_string(f, Vector2(rr.position.x + 8, rr.position.y + 29), "◄", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, C_MUTED)
	_root.draw_string(f, Vector2(rr.end.x - 20, rr.position.y + 29), "►", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, C_MUTED)
	_root.draw_string(f, Vector2(rr.position.x, rr.position.y - 6), "RUDDER", HORIZONTAL_ALIGNMENT_CENTER, rr.size.x, 10, C_MUTED)

	# 3) Sağ Sanal Lövye
	var sc := _stick_center
	var sr := _stick_rad
	_root.draw_circle(sc, sr, C_BG)
	_root.draw_arc(sc, sr, 0, TAU, 48, C_GOLD if _stick_finger != -1 else C_BORDER, 1.6)
	_root.draw_arc(sc, sr * 0.5, 0, TAU, 36, Color(0.55, 0.62, 0.70, 0.28), 1.0)
	_root.draw_line(sc - Vector2(sr - 8, 0), sc + Vector2(sr - 8, 0), Color(0.55, 0.62, 0.70, 0.24), 1.0)
	_root.draw_line(sc - Vector2(0, sr - 8), sc + Vector2(0, sr - 8), Color(0.55, 0.62, 0.70, 0.24), 1.0)
	var puck_pos := sc + _stick_puck * sr
	if _stick_finger == -1 and gyro_enabled:
		puck_pos = sc + Vector2(roll, pitch) * sr
	_root.draw_line(sc, puck_pos, Color(0.83, 0.69, 0.22, 0.45), 2.0)
	_root.draw_circle(puck_pos, 22.0, C_GOLD if _stick_finger != -1 else Color(0.83, 0.69, 0.22, 0.78))
	_root.draw_circle(puck_pos, 22.0, Color(0.05, 0.06, 0.08), false, 1.6)
	_root.draw_circle(puck_pos, 6.0, Color(0.05, 0.06, 0.08))
	_root.draw_string(f, Vector2(sc.x - 44, sc.y - sr - 8), "EĞİM" if gyro_enabled else "LÖVYE", HORIZONTAL_ALIGNMENT_CENTER, 88.0, 10, C_GOLD if gyro_enabled else C_MUTED)

	# 4) Butonlar
	for b in _btn_rects:
		var id: String = b["id"]
		var r: Rect2 = b["rect"]
		var is_act := _button_active(id)
		var is_down := _btn_fingers.values().has(id)
		var bg := Color(0.83, 0.69, 0.22, 0.42) if is_down else (C_BG_ACT if is_act else C_BG)
		var bd := C_GOLD if (is_act or is_down) else C_BORDER
		if id == "brake" and brake_hold:
			bg = Color(0.95, 0.24, 0.20, 0.42)
			bd = C_RED
		elif id == "sb" and speedbrake_on:
			bg = Color(1.0, 0.52, 0.14, 0.34)
			bd = C_AMBER
		elif id == "gear" and gear_retractable and gear_down:
			bd = C_GREEN
		_root.draw_rect(r, bg)
		_root.draw_rect(r, bd, false, 1.3)
		var txt := _button_text(id)
		var col := C_INK if (is_act or is_down) else C_MUTED
		if id == "gear" and gear_retractable and gear_down:
			col = C_GREEN
		elif id == "sb" and speedbrake_on:
			col = C_AMBER
		elif id == "brake" and brake_hold:
			col = C_INK
		_root.draw_string(f, Vector2(r.position.x, r.get_center().y + 4), txt, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 11, col)
