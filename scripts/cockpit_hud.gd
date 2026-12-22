class_name CockpitHUD
extends CanvasLayer
## MIL-STD-1787 / DCS / Falcon BMS esintili Profesyonel Uçuş HUD'u:
## - Kırpılmış (clipped) merkez Pitch Ladder (pozitif düz, negatif kesikli, uçlar ufka döner)
## - Gerçek Flight Path Marker (Velocity Vector "kuş") + Waterline + AoA E-Bracket
## - Sol kayan IAS KT şeridi + stall bandı + 10 sn hızlanma oku (Energy Caret)
## - Sağ kayan ALT FT şeridi + RALT (AGL FT) + VS FPM
## - Üst kayan HDG pusula şeridi + canlı Turn-Rate barı
## - Alt yay Bank Angle (yatış) göstergesi
## - Spinde net yön + pedal komutu ("◄◄ SOL SPİN — [E] SAĞ PEDAL") ve PULL UP "X"
## - [U] Declutter (FULL / CLEAN / OFF) · [Y] HUD Rengi (YEŞİL / KEHRİBAR / CAMGÖBEĞİ)
## - Sağ üst Minimap + "R ●" telemetri kayıt rozeti · Sağ alt STICK & SURFACES silüeti

signal minimap_clicked

const C_PANEL := Color(0.025, 0.032, 0.040, 0.78)
const C_BORDER := Color(0.18, 0.22, 0.26, 0.85)
const C_INK := Color(0.95, 0.96, 0.97, 0.97)
const C_MUTED := Color(0.62, 0.68, 0.72, 0.90)
const C_SHADOW := Color(0.0, 0.0, 0.0, 0.62)
const C_AMBER := Color(1.00, 0.70, 0.16, 0.98)
const C_RED := Color(1.00, 0.24, 0.24, 0.98)
const HUD_COLORS: Array[Color] = [
	Color("00e054"),  # Garmin / MIL Fosfor Yeşili
	Color("ffb020"),  # Kehribar
	Color("00d4ff"),  # Cyan
]
const HUD_COLOR_NAMES: Array[String] = ["YEŞİL", "KEHRİBAR", "CYAN"]
const DECLUTTER_NAMES: Array[String] = ["FULL", "CLEAN", "OFF"]
const M_TO_FT := 3.28084
const MPS_TO_FPM := 196.8504
const MAP_RANGE := 22000.0

var gloc_rect: ColorRect
var glass_layer: Control
var pitch_box: Control
var meta_bar: Control
var msg_lbl: Label
var warn_lbl: Label
var spin_lbl: Label
var rec_badge: Control
var ctrl_ind: Control
var minimap: Control
var key_sheet: Control

var fm: JSBSimClient
var world: WorldBuilder
var recorder: FlightRecorder
var flight_plan: FlightPlan
var ap: Autopilot
var cam: Camera3D
var render_basis := Basis.IDENTITY
var _has_render_basis := false
var _hud_center := Vector2.ZERO
var _hud_in_front := true
var _sat_tex: Texture2D
var cam_mode := 3
var cam_name := "F4 TAKİP"
var plane_name := ""
var show_controls := true
var show_keys := false
var joy_name := ""
var declutter_mode := 0  # 0=FULL, 1=CLEAN, 2=OFF
var _last_on_mode := 0
var hud_color_idx := 0
var touch_active := false
var mcp_open := false

var _font: Font
var _map_t := 0.0
var _ctrl_t := 0.0
var _pulse_t := 0.0
var _prev_ias := 0.0
var _ias_accel := 0.0  # kt/s filtrelenmiş ivme
var _init_ias := false
var _last_meta_sig := ""
var _last_keys_vis := false
var _fps_t := 0.0
var _fps_shown := 0


func _set_rect_anchor(c: Control, ax: float, ay: float, ox: float, oy: float, w: float, h: float) -> void:
	c.anchor_left = ax
	c.anchor_right = ax
	c.anchor_top = ay
	c.anchor_bottom = ay
	c.offset_left = ox
	c.offset_right = ox + w
	c.offset_top = oy
	c.offset_bottom = oy + h


func _ready() -> void:
	_font = AvionicsTheme.font_mono_bold()
	gloc_rect = ColorRect.new()
	gloc_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	gloc_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gloc_rect.color = Color(0, 0, 0, 0)
	add_child(gloc_rect)

	# Kırpılmış merkez combiner (Pitch Ladder dış şeritlere taşmaz!)
	pitch_box = Control.new()
	pitch_box.clip_contents = true
	pitch_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pitch_box.draw.connect(_draw_pitch_ladder)
	add_child(pitch_box)

	# Tam ekran HUD cam katmanı (FPM, şeritler, pusula, bank yayı, corner telemetri)
	glass_layer = Control.new()
	glass_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	glass_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glass_layer.draw.connect(_draw_glass)
	add_child(glass_layer)

	# Sol üst ince meta satırı
	meta_bar = Control.new()
	_set_rect_anchor(meta_bar, 0.0, 0.0, 12.0, 10.0, 340.0, 24.0)
	meta_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_bar.draw.connect(_draw_meta_bar)
	add_child(meta_bar)

	# Sağ üstte minimap'in hemen solunda "R ●" telemetri kayıt rozeti
	rec_badge = Control.new()
	_set_rect_anchor(rec_badge, 1.0, 0.0, -296.0, 12.0, 126.0, 34.0)
	rec_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rec_badge.draw.connect(_draw_rec_badge)
	rec_badge.visible = false
	add_child(rec_badge)

	msg_lbl = Label.new()
	_set_rect_anchor(msg_lbl, 0.5, 0.0, -300.0, 92.0, 600.0, 32.0)
	msg_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg_lbl.add_theme_font_size_override("font_size", 20)
	msg_lbl.add_theme_color_override("font_color", C_AMBER)
	msg_lbl.add_theme_color_override("font_outline_color", Color.BLACK)
	msg_lbl.add_theme_constant_override("outline_size", 5)
	add_child(msg_lbl)

	spin_lbl = Label.new()
	_set_rect_anchor(spin_lbl, 0.5, 0.0, -300.0, 126.0, 600.0, 30.0)
	spin_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	spin_lbl.add_theme_font_size_override("font_size", 19)
	spin_lbl.add_theme_color_override("font_color", C_RED)
	spin_lbl.add_theme_color_override("font_outline_color", Color.BLACK)
	spin_lbl.add_theme_constant_override("outline_size", 5)
	add_child(spin_lbl)

	warn_lbl = Label.new()
	_set_rect_anchor(warn_lbl, 0.5, 1.0, -300.0, -52.0, 600.0, 22.0)
	warn_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	warn_lbl.add_theme_font_size_override("font_size", 12)
	warn_lbl.add_theme_color_override("font_color", C_AMBER)
	warn_lbl.add_theme_color_override("font_outline_color", Color.BLACK)
	warn_lbl.add_theme_constant_override("outline_size", 4)
	add_child(warn_lbl)

	ctrl_ind = Control.new()
	_set_rect_anchor(ctrl_ind, 1.0, 1.0, -246.0, -182.0, 234.0, 170.0)
	ctrl_ind.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl_ind.draw.connect(_draw_controls)
	add_child(ctrl_ind)

	minimap = Control.new()
	minimap.clip_contents = true
	_set_rect_anchor(minimap, 1.0, 0.0, -160.0, 12.0, 148.0, 148.0)
	minimap.mouse_filter = Control.MOUSE_FILTER_STOP
	minimap.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			minimap_clicked.emit()
		elif ev is InputEventScreenTouch and ev.pressed:
			minimap_clicked.emit())
	minimap.draw.connect(_draw_minimap)
	add_child(minimap)

	key_sheet = Control.new()
	_set_rect_anchor(key_sheet, 0.5, 0.5, -264.0, -180.0, 528.0, 360.0)
	key_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key_sheet.draw.connect(_draw_keysheet)
	key_sheet.visible = false
	add_child(key_sheet)


func cycle_declutter() -> void:
	declutter_mode = (declutter_mode + 1) % 3
	if declutter_mode < 2:
		_last_on_mode = declutter_mode


func toggle_hud() -> void:
	if declutter_mode < 2:
		_last_on_mode = declutter_mode
		declutter_mode = 2
	else:
		declutter_mode = _last_on_mode


func cycle_hud_color() -> void:
	hud_color_idx = (hud_color_idx + 1) % HUD_COLORS.size()


func _hud_col() -> Color:
	return HUD_COLORS[hud_color_idx]


func _get_hud_anchor() -> Dictionary:
	var vp := glass_layer.size
	var cc := vp * 0.5
	if cam != null and cam_mode == 0:
		var b := render_basis if _has_render_basis else fm.basis
		var fwd := -b.z
		var tgt := cam.global_position + fwd * 500.0
		if cam.is_position_behind(tgt):
			return {"visible": false, "center": cc}
		var p := cam.unproject_position(tgt)
		var margin := maxf(vp.x, vp.y) * 0.65
		var vis := p.x > -margin and p.x < vp.x + margin and p.y > -margin and p.y < vp.y + margin
		return {"visible": vis, "center": p}
	return {"visible": true, "center": cc}


func _px_per_deg(vp: Vector2) -> float:
	if cam != null and cam_mode == 0:
		var half_fov_r := deg_to_rad(clampf(cam.fov, 20.0, 120.0) * 0.5)
		return (vp.y * 0.5 / tan(half_fov_r)) * tan(deg_to_rad(1.0))
	return clampf(vp.y * 0.0115, 6.2, 10.5)


func refresh(dt := 0.016) -> void:
	if fm == null or world == null:
		return
	_pulse_t += dt

	if not _init_ias:
		_prev_ias = fm.out_ias_kt
		_ias_accel = 0.0
		_init_ias = true
	elif dt > 0.001:
		var inst_a := clampf((fm.out_ias_kt - _prev_ias) / dt, -40.0, 40.0)
		_ias_accel = lerpf(_ias_accel, inst_a, clampf(dt * 3.5, 0.0, 1.0))
		_prev_ias = fm.out_ias_kt

	# Combiner kutusunu F1 kokpitte uçağın burnuna (cam üzerine), dış kameralarda merkeze hizala
	var vp := glass_layer.size
	var anc := _get_hud_anchor()
	_hud_in_front = bool(anc["visible"])
	_hud_center = anc["center"] as Vector2
	var comb_w := clampf(vp.x * 0.34, 300.0, 470.0)
	var comb_h := clampf(vp.y * 0.56, 260.0, 440.0)
	pitch_box.position = Vector2(_hud_center.x - comb_w * 0.5, _hud_center.y - comb_h * 0.5)
	pitch_box.size = Vector2(comb_w, comb_h)

	# Üst durum mesajı
	if fm.crashed:
		var reason := fm.crash_reason if fm.crash_reason != "" else "KAZA"
		if touch_active:
			msg_lbl.text = "%s  ·  YENİDEN BAŞLAT SEÇİN" % reason
		else:
			msg_lbl.text = "%s  ·  [R] PİST  ·  [T] HAVADA  ·  [ESC] DURAKLAT" % reason
		msg_lbl.add_theme_color_override("font_color", C_RED)
	elif fm.out_stall:
		var side_txt := " · SOL KANAT" if fm.out_stall_asym < -0.4 else (" · SAĞ KANAT" if fm.out_stall_asym > 0.4 else "")
		msg_lbl.text = "STALL — BURNU İNDİR / GAZ VER" + side_txt
		msg_lbl.add_theme_color_override("font_color", C_RED)
	elif world.gates_passed == world.gates.size() and world.gates.size() > 0:
		msg_lbl.text = "PARKUR TAMAMLANDI" if touch_active else "PARKUR TAMAMLANDI · [R] TEKRAR"
		msg_lbl.add_theme_color_override("font_color", _hud_col())
	elif recorder != null and recorder.status_timer > 0.0:
		msg_lbl.text = recorder.last_status
		msg_lbl.add_theme_color_override("font_color", _hud_col() if not recorder.last_status.begins_with("KAYIT HATASI") else C_RED)
	else:
		msg_lbl.text = ""

	# Spin yönü ve pedal kurtarma uyarısı (JSBSim r_rad = -w_body.y)
	var r_rad := -fm.w_body.y
	if not fm.crashed and not fm.out_on_ground and absf(r_rad) > 0.72 and fm.out_ias_kt < 190.0:
		var blink_on := sin(_pulse_t * 10.0) > -0.25
		if r_rad < 0.0:
			if touch_active:
				spin_lbl.text = "◄◄ SOL SPİN — SAĞ RUDDER + BURUN AŞAĞI" if blink_on else "SOL SPİN — SAĞ RUDDER"
			else:
				spin_lbl.text = "◄◄ SOL SPİN — [E] SAĞ PEDAL + [W] BURUN" if blink_on else "SOL SPİN — [E] SAĞ PEDAL"
		else:
			if touch_active:
				spin_lbl.text = "SAĞ SPİN — SOL RUDDER + BURUN AŞAĞI ►►" if blink_on else "SAĞ SPİN — SOL RUDDER"
			else:
				spin_lbl.text = "SAĞ SPİN — [Q] SOL PEDAL + [W] BURUN ►►" if blink_on else "SAĞ SPİN — [Q] SOL PEDAL"
		spin_lbl.visible = declutter_mode < 2
	else:
		spin_lbl.visible = false

	# Alt ikaz şeridi
	var warns: Array[String] = []
	if fm.parking_brake and fm.out_on_ground and not fm.crashed:
		warns.append("PARK FRENİ")
	if bool(fm.spec["retractable_gear"]) and fm.gear_pos > 0.04 and fm.gear_pos < 0.96:
		warns.append(("TAKIM AÇILIYOR %d%%" if fm.gear_cmd else "TAKIM TOPLANIYOR %d%%") % int(fm.gear_pos * 100.0))
	if fm.out_gear_speed_warn:
		warns.append("TAKIM HIZ LİMİTİ")
	if fm.out_flap_speed_warn:
		warns.append("FLAP HIZ LİMİTİ")
	if fm.airbrake and fm.out_on_ground and not fm.crashed:
		warns.append("FREN")
	elif fm.speedbrake or fm.airbrake:
		warns.append("SPEEDBRAKE")
	if str(fm.spec["engine"]) == "prop" and fm.out_temp_c > 112.0:
		warns.append("SICAK %.0f°C" % fm.out_temp_c)
	if fm.out_ias_kt > float(fm.spec["vne_kt"]) * 0.95:
		warns.append("VNE AŞIRI HIZ")
	if absf(fm.out_g) > float(fm.spec["g_pos_max"]) * 0.9:
		warns.append("YÜKSEK G")
	warn_lbl.text = "   ·   ".join(warns)

	# G-LOC / Redout
	if fm.out_gloc > 0.01:
		gloc_rect.color = Color(0.0, 0.0, 0.0, clampf(fm.out_gloc * 0.92, 0.0, 0.94))
	elif fm.out_gloc < -0.01:
		gloc_rect.color = Color(0.58, 0.04, 0.04, clampf(-fm.out_gloc * 0.72, 0.0, 0.75))
	else:
		gloc_rect.color = Color(0, 0, 0, 0)

	var hud_on := declutter_mode < 2
	var is_full := declutter_mode == 0
	pitch_box.visible = hud_on and _hud_in_front
	glass_layer.visible = hud_on
	meta_bar.visible = hud_on
	warn_lbl.visible = hud_on
	var warn_oy := -148.0 if mcp_open else (-76.0 if touch_active else -52.0)
	_set_rect_anchor(warn_lbl, 0.5, 1.0, -300.0, warn_oy, 600.0, 22.0)
	minimap.visible = is_full
	var mm_sz := 132.0 if (touch_active or vp.x < 960.0) else 148.0
	_set_rect_anchor(minimap, 1.0, 0.0, -mm_sz - 12.0, 12.0, mm_sz, mm_sz)
	ctrl_ind.visible = is_full and show_controls and not touch_active
	key_sheet.visible = show_keys

	var is_rec := recorder != null and recorder.recording
	rec_badge.visible = is_rec
	_set_rect_anchor(rec_badge, 1.0, 0.0, -mm_sz - 148.0, 12.0, 126.0, 34.0)
	if is_rec:
		rec_badge.queue_redraw()
	_fps_t += dt
	if _fps_t >= 0.5:
		_fps_t = 0.0
		_fps_shown = int(Engine.get_frames_per_second())
	if hud_on:
		pitch_box.queue_redraw()
		glass_layer.queue_redraw()
		var meta_sig := "%s|%d|%s|%d|%d|%d|%d|%d" % [plane_name, int(fm.mode), cam_name, world.gates_passed, declutter_mode, hud_color_idx, _fps_shown, 1 if touch_active else 0]
		if meta_sig != _last_meta_sig:
			_last_meta_sig = meta_sig
			meta_bar.queue_redraw()
	if is_full:
		_map_t += dt
		if _map_t >= 0.05:
			_map_t = 0.0
			minimap.queue_redraw()
		if show_controls and not touch_active:
			_ctrl_t += dt
			if _ctrl_t >= 0.033:
				_ctrl_t = 0.0
				ctrl_ind.queue_redraw()
	if show_keys != _last_keys_vis:
		_last_keys_vis = show_keys
		if show_keys:
			key_sheet.queue_redraw()


# --- Koyu halo/gölge yardımcıları (parlak bulut/gökyüzünde net okunurluk) ---
func _hline(c: Control, a: Vector2, b: Vector2, col: Color, w := 1.6) -> void:
	c.draw_line(a, b, C_SHADOW, w + 2.0)
	c.draw_line(a, b, col, w)


func _hstr(c: Control, pos: Vector2, txt: String, fsz: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	c.draw_string(_font, pos + Vector2(1, 1), txt, align, width, fsz, C_SHADOW)
	c.draw_string(_font, pos, txt, align, width, fsz, col)


func _hrect_outline(c: Control, r: Rect2, col: Color, w := 1.4) -> void:
	c.draw_rect(r, C_SHADOW, false, w + 2.0)
	c.draw_rect(r, col, false, w)


func _harc(c: Control, ctr: Vector2, rad: float, a0: float, a1: float, segs: int, col: Color, w := 1.6) -> void:
	c.draw_arc(ctr, rad, a0, a1, segs, C_SHADOW, w + 2.0)
	c.draw_arc(ctr, rad, a0, a1, segs, col, w)


func _draw_meta_bar() -> void:
	if fm == null or world == null:
		return
	var hc := _hud_col()
	var mode_s := fm.backend_name if fm.mode == JSBSimClient.Mode.SIM else "ASSIST"
	var txt := "%s · %s · %s · %d/%d · %d FPS" % [
		plane_name, mode_s, cam_name, world.gates_passed, world.gates.size(), _fps_shown
	]
	var bw := minf(336.0, maxf(240.0, txt.length() * 6.4 + 16.0))
	meta_bar.draw_rect(Rect2(Vector2.ZERO, Vector2(bw, 24)), Color(0.035, 0.047, 0.066, 0.80))
	meta_bar.draw_rect(Rect2(0, 0, 3, 24), hc)
	_hstr(meta_bar, Vector2(9, 16), txt, 10, hc, HORIZONTAL_ALIGNMENT_LEFT, bw - 14.0)


func _draw_rec_badge() -> void:
	if recorder == null or not recorder.recording:
		return
	var f := _font if _font != null else ThemeDB.fallback_font
	var sz := rec_badge.size
	rec_badge.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.10, 0.02, 0.02, 0.88))
	rec_badge.draw_rect(Rect2(Vector2.ZERO, sz), C_RED, false, 1.2)
	rec_badge.draw_string(f, Vector2(12, 23), "R", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, C_INK)
	var blink := 0.55 + 0.45 * absf(sin(_pulse_t * 3.8))
	rec_badge.draw_circle(Vector2(34, 17), 6.2, Color(C_RED.r, C_RED.g, C_RED.b, blink))
	var sec := int(recorder.elapsed_s)
	var mm := sec / 60
	var ss := sec % 60
	rec_badge.draw_string(f, Vector2(49, 16), "%02d:%02d" % [mm, ss], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, C_INK)
	rec_badge.draw_string(f, Vector2(49, 29), "%d pt" % recorder.sample_count, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, C_MUTED)


func _hud_horizon_roll() -> float:
	if cam_mode == 0:
		return fm.roll_angle()
	if cam != null:
		var b := cam.global_transform.basis
		if b.x.y * b.x.y + b.y.y * b.y.y > 1e-6:
			return atan2(-b.x.y, b.y.y)
		return 0.0
	return fm.roll_angle()


func _draw_pitch_ladder() -> void:
	if fm == null or not _hud_in_front:
		return
	var hc := _hud_col()
	var sz := pitch_box.size
	var cc := sz * 0.5
	var px_per_deg := _px_per_deg(glass_layer.size)
	var p_deg := rad_to_deg(fm.pitch_angle())
	var rl := _hud_horizon_roll()
	# Ekran +Y aşağı: +roll (sağa yatış) -> sağ kanat iner, gerçek ufuk ekranda saat yönü tersine eğilir (sağ yukarı, sol aşağı)
	var n_down := Vector2(sin(rl), cos(rl))
	var t_right := Vector2(cos(rl), -sin(rl))
	var gap := 38.0
	var bar_len := 52.0
	var h_bar := 175.0

	# 0° kalın Ufuk Çizgisi (geniş bölünmüş)
	var h_c := cc + n_down * (p_deg * px_per_deg)
	if h_c.distance_to(cc) < maxf(sz.x, sz.y) * 0.85:
		_hline(pitch_box, h_c - t_right * h_bar, h_c - t_right * gap, hc, 2.0)
		_hline(pitch_box, h_c + t_right * gap, h_c + t_right * h_bar, hc, 2.0)

	# ±5° .. ±85° merdiven basamakları
	for d in range(-85, 90, 5):
		if d == 0:
			continue
		if absf(float(d) - p_deg) > 28.0:
			continue
		var lc := cc + n_down * ((p_deg - float(d)) * px_per_deg)
		var is_major := (d % 10 == 0)
		var hw := bar_len if is_major else bar_len * 0.65
		var tip_dir := n_down if d > 0 else -n_down  # Uçlar daima ufka döner!
		var tip_len := 8.0 if is_major else 5.0

		if d > 0:
			# Pozitif = Düz çizgi
			_hline(pitch_box, lc - t_right * hw, lc - t_right * gap, hc, 1.5)
			_hline(pitch_box, lc + t_right * gap, lc + t_right * hw, hc, 1.5)
		else:
			# Negatif = Kesikli çizgi (MIL-STD-1787)
			var dash_n := 3 if is_major else 2
			var span := (hw - gap) / float(dash_n)
			for k in dash_n:
				var s0 := gap + float(k) * span
				var s1 := s0 + span * 0.62
				_hline(pitch_box, lc - t_right * s1, lc - t_right * s0, hc, 1.4)
				_hline(pitch_box, lc + t_right * s0, lc + t_right * s1, hc, 1.4)

		# Ufka bakan köşe tırnakları
		_hline(pitch_box, lc - t_right * hw, lc - t_right * hw + tip_dir * tip_len, hc, 1.5)
		_hline(pitch_box, lc + t_right * hw, lc + t_right * hw + tip_dir * tip_len, hc, 1.5)

		if is_major:
			var lbl := "%d" % abs(d)
			_hstr(pitch_box, lc - t_right * (hw + 22.0) + Vector2(0, 4), lbl, 10, hc)
			_hstr(pitch_box, lc + t_right * (hw + 5.0) + Vector2(0, 4), lbl, 10, hc)


func _draw_glass() -> void:
	if fm == null:
		return
	var hc := _hud_col()
	var sz := glass_layer.size
	var anc := _get_hud_anchor()
	_hud_in_front = bool(anc["visible"])
	_hud_center = anc["center"] as Vector2
	var cc := _hud_center
	var px_per_deg := _px_per_deg(sz)
	var tape_dx := clampf(sz.x * 0.215, 196.0, 290.0)
	var tape_h := clampf(sz.y * 0.42, 230.0, 320.0)

	# 3B dünya üzerinde işaretçi ve köşe NAV kutusu her zaman doğru konumda kalsın
	_draw_wp_marker_3d()
	_draw_nav_box(sz)

	if not _hud_in_front:
		return

	# 1) Boresight / Waterline ("-w-")
	_hline(glass_layer, cc - Vector2(18, 0), cc - Vector2(7, 0), hc, 1.8)
	_hline(glass_layer, cc + Vector2(7, 0), cc + Vector2(18, 0), hc, 1.8)
	_hline(glass_layer, cc - Vector2(7, 0), cc - Vector2(4, 5), hc, 1.8)
	_hline(glass_layer, cc - Vector2(4, 5), cc, hc, 1.8)
	_hline(glass_layer, cc, cc + Vector2(4, 5), hc, 1.8)
	_hline(glass_layer, cc + Vector2(4, 5), cc + Vector2(7, 0), hc, 1.8)

	# 2) Flight Path Marker / Velocity Vector ("Kuş") + AoA E-Bracket
	var fpm := cc
	var clamped_fpm := false
	if fm.vel.length() > 8.0:
		if cam != null and cam_mode == 0:
			var tgt := cam.global_position + fm.vel.normalized() * 500.0
			if not cam.is_position_behind(tgt):
				fpm = cam.unproject_position(tgt)
			else:
				clamped_fpm = true
		else:
			# Gövde ekseninde gerçek AoA/beta sapması (-Z ileri, +X sağ, +Y yukarı)
			var vb := fm.basis.inverse() * fm.vel
			var fwd_v := maxf(-vb.z, 2.0)
			var aoa_off_deg := rad_to_deg(atan2(-vb.y, fwd_v))
			var beta_off_deg := rad_to_deg(atan2(vb.x, fwd_v))
			fpm = cc + Vector2(beta_off_deg * px_per_deg, aoa_off_deg * px_per_deg)

		var lim_x := tape_dx - 34.0
		var lim_y := tape_h * 0.48
		if absf(fpm.x - cc.x) > lim_x or absf(fpm.y - cc.y) > lim_y:
			clamped_fpm = true
			fpm.x = clampf(fpm.x, cc.x - lim_x, cc.x + lim_x)
			fpm.y = clampf(fpm.y, cc.y - lim_y, cc.y + lim_y)

		var fpm_col := C_RED if fm.out_stall else hc
		if clamped_fpm:
			_harc(glass_layer, fpm, 7.5, 0.2, 1.4, 8, fpm_col, 1.7)
			_harc(glass_layer, fpm, 7.5, 1.8, 3.0, 8, fpm_col, 1.7)
			_harc(glass_layer, fpm, 7.5, 3.4, 4.6, 8, fpm_col, 1.7)
			_harc(glass_layer, fpm, 7.5, 4.9, 6.1, 8, fpm_col, 1.7)
		else:
			_harc(glass_layer, fpm, 7.5, 0.0, TAU, 20, fpm_col, 1.8)
		_hline(glass_layer, fpm - Vector2(18, 0), fpm - Vector2(7.5, 0), fpm_col, 1.8)
		_hline(glass_layer, fpm + Vector2(7.5, 0), fpm + Vector2(18, 0), fpm_col, 1.8)
		_hline(glass_layer, fpm - Vector2(0, 7.5), fpm - Vector2(0, 14), fpm_col, 1.8)

		# AoA E-Bracket (yaklaşma / flap / takım / yüksek AoA'da FPM yanında!)
		var show_aoa_br := (fm.gear_pos > 0.1 and bool(fm.spec["retractable_gear"])) or fm.flaps_deg > 1.0 or absf(fm.out_aoa_deg) > 6.5 or fm.out_ias_kt < float(fm.spec["cruise_kt"]) * 0.78
		if show_aoa_br and not fm.out_on_ground:
			var opt_aoa := float(fm.spec["stall_deg"]) * 0.62
			var br_y := fpm.y + (opt_aoa - fm.out_aoa_deg) * px_per_deg
			br_y = clampf(br_y, cc.y - lim_y + 18.0, cc.y + lim_y - 18.0)
			var bx := fpm.x - 27.0
			var bh := 14.0
			var br_col := hc if absf(fm.out_aoa_deg - opt_aoa) < 2.2 else C_AMBER
			_hline(glass_layer, Vector2(bx, br_y - bh), Vector2(bx, br_y + bh), br_col, 1.8)
			_hline(glass_layer, Vector2(bx, br_y - bh), Vector2(bx + 7, br_y - bh), br_col, 1.8)
			_hline(glass_layer, Vector2(bx, br_y), Vector2(bx + 5, br_y), br_col, 1.6)
			_hline(glass_layer, Vector2(bx, br_y + bh), Vector2(bx + 7, br_y + bh), br_col, 1.8)

	# 3) Sol Hareketli IAS KT Şeridi + Energy Caret + Stall Bandı
	_draw_speed_tape(Vector2(cc.x - tape_dx, cc.y), tape_h, hc)

	# 4) Sağ Hareketli ALT FT Şeridi + RALT + VS FPM
	_draw_alt_tape(Vector2(cc.x + tape_dx, cc.y), tape_h, hc)

	# 5) Üst Hareketli HDG Pusula Şeridi + Turn-Rate Barı
	_draw_heading_tape(Vector2(cc.x, maxf(70.0, cc.y - tape_h * 0.5 - 38.0)), clampf(sz.x * 0.28, 250.0, 360.0), hc)

	# 6) Alt Yay Yatış Açısı (Bank Scale) + Flight Director + ILS LOC/GS
	_draw_bank_scale(cc, minf(tape_h * 0.5 + 24.0, sz.y * 0.43), hc)
	_draw_fd_and_ils(cc, px_per_deg)

	# 7) Ground Proximity / Pull-Up Breakaway "X"
	var agl_ft := maxf(fm.out_agl * M_TO_FT, 0.0)
	if not fm.crashed and not fm.out_on_ground and fm.vel.y < -8.0 and agl_ft < 1200.0:
		var tti := maxf(fm.out_agl, 0.0) / maxf(-fm.vel.y, 0.1)
		if tti < 5.0 and sin(_pulse_t * 14.0) > -0.15:
			_hline(glass_layer, cc + Vector2(-42, 46), cc + Vector2(42, 118), C_RED, 3.0)
			_hline(glass_layer, cc + Vector2(42, 46), cc + Vector2(-42, 118), C_RED, 3.0)
			_hstr(glass_layer, cc + Vector2(-56, 40), "PULL UP", 16, C_RED, HORIZONTAL_ALIGNMENT_CENTER, 112.0)

	# 8) Sol Alt & Sağ Alt HUD Sayısal Blokları (FULL/CLEAN için sade, kutusuz)
	_draw_hud_corners(cc, tape_dx, tape_h, hc)


func _draw_speed_tape(center: Vector2, h: float, hc: Color) -> void:
	var spd := maxf(fm.out_ias_kt, 0.0)
	var half_h := h * 0.5
	var px_per_kt := 2.4
	var x_edge := center.x
	var vne := float(fm.spec["vne_kt"])
	var v_stall := float(fm.spec.get("v_stall_kt", 55.0))
	if v_stall < 10.0:
		v_stall = maxf(45.0, float(fm.spec["cruise_kt"]) * 0.42)

	# Sağ sınır çizgisi
	_hline(glass_layer, Vector2(x_edge, center.y - half_h), Vector2(x_edge, center.y + half_h), hc, 1.4)

	# Stall (kırmızı alt) & VNE (üst) bandı
	var stall_y := center.y + (spd - v_stall) * px_per_kt
	if stall_y < center.y + half_h:
		var y0 := maxf(stall_y, center.y - half_h)
		var y1 := center.y + half_h
		glass_layer.draw_rect(Rect2(x_edge - 6, y0, 4, y1 - y0), Color(C_RED.r, C_RED.g, C_RED.b, 0.72))
	var vne_y := center.y + (spd - vne) * px_per_kt
	if vne_y > center.y - half_h:
		var y0 := center.y - half_h
		var y1 := minf(vne_y, center.y + half_h)
		glass_layer.draw_rect(Rect2(x_edge - 6, y0, 4, y1 - y0), Color(C_RED.r, C_RED.g, C_RED.b, 0.72))

	# Kayan hız çentikleri
	var first_kt := int(floor((spd - half_h / px_per_kt) / 10.0)) * 10
	var last_kt := int(ceil((spd + half_h / px_per_kt) / 10.0)) * 10
	for k in range(max(0, first_kt), last_kt + 1, 10):
		var y := center.y + (spd - float(k)) * px_per_kt
		if y < center.y - half_h + 2.0 or y > center.y + half_h - 2.0:
			continue
		if absf(y - center.y) < 16.0:
			continue  # Sabit kutunun üstünü örtme
		var is_maj := (k % 20 == 0)
		_hline(glass_layer, Vector2(x_edge - (10.0 if is_maj else 6.0), y), Vector2(x_edge, y), hc, 1.3)
		if is_maj:
			_hstr(glass_layer, Vector2(x_edge - 52, y + 4), "%3d" % k, 11, hc, HORIZONTAL_ALIGNMENT_RIGHT, 38.0)

	# 10 sn Energy Caret / Trend Oku (sağ kenarda)
	var trend_px := clampf(-_ias_accel * 10.0 * px_per_kt, -half_h + 8.0, half_h - 8.0)
	var ty := center.y + trend_px
	var tr_col := hc if _ias_accel >= -0.3 else C_AMBER
	_hline(glass_layer, Vector2(x_edge + 2, center.y), Vector2(x_edge + 2, ty), tr_col, 2.0)
	_hline(glass_layer, Vector2(x_edge + 2, ty), Vector2(x_edge + 8, ty + (4.0 if trend_px >= 0.0 else -4.0)), tr_col, 1.8)

	# Garmin G1000 Cyan Autopilot Speed Bug
	if ap != null and (ap.at_on or ap.vert_mode == Autopilot.VertMode.FLCH):
		var bug_y := clampf(center.y + (spd - ap.target_ias_kt) * px_per_kt, center.y - half_h + 2.0, center.y + half_h - 2.0)
		var cc_col := AvionicsTheme.C_CYAN
		glass_layer.draw_rect(Rect2(x_edge - 6, bug_y - 5, 10, 10), cc_col)
		_hstr(glass_layer, Vector2(x_edge - 50, center.y + half_h + 16), "SPD %03d" % int(round(ap.target_ias_kt)), 10, cc_col)

	# Sabit merkez IAS kutusu
	var bx := Rect2(x_edge - 56, center.y - 14, 52, 28)
	glass_layer.draw_rect(bx, C_PANEL)
	_hrect_outline(glass_layer, bx, hc, 1.6)
	_hstr(glass_layer, Vector2(bx.position.x + 2, bx.position.y + 20), "%3d" % int(round(spd)), 16, hc, HORIZONTAL_ALIGNMENT_CENTER, bx.size.x - 4)
	_hstr(glass_layer, Vector2(x_edge - 46, center.y - half_h - 6), "IAS KT", 10, hc)

	# Yüksek irtifada IAS düşük görünür (düşük hava yoğunluğu) -> belirgin TAS & Mach!
	var alt_ft_chk := fm.pos.y * M_TO_FT
	if alt_ft_chk > 15000.0 or fm.out_tas_kt > maxf(spd, 1.0) * 1.35:
		var hy := center.y + half_h + (30.0 if (ap != null and (ap.at_on or ap.vert_mode == Autopilot.VertMode.FLCH)) else 14.0)
		_hstr(glass_layer, Vector2(x_edge - 68, hy), "TAS %d" % int(round(fm.out_tas_kt)), 11, AvionicsTheme.C_CYAN, HORIZONTAL_ALIGNMENT_RIGHT, 68.0)
		_hstr(glass_layer, Vector2(x_edge - 68, hy + 14.0), "M %.2f" % fm.out_mach, 10, C_AMBER, HORIZONTAL_ALIGNMENT_RIGHT, 68.0)


func _draw_alt_tape(center: Vector2, h: float, hc: Color) -> void:
	var alt_ft := fm.pos.y * M_TO_FT
	var half_h := h * 0.5
	var px_per_ft := 0.145  # ~14.5 px / 100 ft
	var x_edge := center.x

	# Sol sınır çizgisi
	_hline(glass_layer, Vector2(x_edge, center.y - half_h), Vector2(x_edge, center.y + half_h), hc, 1.4)

	# Kayan irtifa çentikleri (100 ft / 500 ft)
	var min_ft := int(floor((alt_ft - half_h / px_per_ft) / 100.0)) * 100
	var max_ft := int(ceil((alt_ft + half_h / px_per_ft) / 100.0)) * 100
	for ft_v in range(min_ft, max_ft + 1, 100):
		var y := center.y + (alt_ft - float(ft_v)) * px_per_ft
		if y < center.y - half_h + 2.0 or y > center.y + half_h - 2.0:
			continue
		if absf(y - center.y) < 16.0:
			continue
		var is_maj := (ft_v % 500 == 0)
		_hline(glass_layer, Vector2(x_edge, y), Vector2(x_edge + (10.0 if is_maj else 6.0), y), hc, 1.3)
		if is_maj:
			_hstr(glass_layer, Vector2(x_edge + 14, y + 4), "%d" % ft_v, 11, hc)

	# Sabit merkez ALT FT kutusu
	var bx := Rect2(x_edge + 4, center.y - 14, 68, 28)
	glass_layer.draw_rect(bx, C_PANEL)
	_hrect_outline(glass_layer, bx, hc, 1.6)
	_hstr(glass_layer, Vector2(bx.position.x + 2, bx.position.y + 20), "%d" % int(round(alt_ft)), 16, hc, HORIZONTAL_ALIGNMENT_CENTER, bx.size.x - 4)
	_hstr(glass_layer, Vector2(x_edge + 6, center.y - half_h - 6), "ALT FT", 10, hc)

	# Garmin G1000 Cyan Autopilot Altitude Bug + Üst Hedef Etiketi
	if ap != null and (ap.engaged or ap.fd_on):
		var ab_y := clampf(center.y + (alt_ft - ap.target_alt_ft) * px_per_ft, center.y - half_h + 2.0, center.y + half_h - 2.0)
		glass_layer.draw_rect(Rect2(x_edge - 4, ab_y - 6, 10, 12), AvionicsTheme.C_CYAN)
		_hstr(glass_layer, Vector2(x_edge + 4, center.y - half_h - 19), "▲ %d" % int(round(ap.target_alt_ft)), 10, AvionicsTheme.C_CYAN)

	# Radar Altimeter (RALT / AGL FT) — 300 ft altında kehribar!
	var agl_ft := maxf(fm.out_agl * M_TO_FT, 0.0)
	var ralt_col := C_AMBER if (agl_ft < 300.0 and not fm.out_on_ground) else hc
	var rx := Rect2(x_edge + 4, center.y + half_h + 6, 68, 20)
	glass_layer.draw_rect(rx, C_PANEL)
	_hrect_outline(glass_layer, rx, ralt_col, 1.2)
	_hstr(glass_layer, Vector2(rx.position.x + 4, rx.position.y + 14), "R %d" % int(round(agl_ft)), 11, ralt_col, HORIZONTAL_ALIGNMENT_CENTER, rx.size.x - 8)

	# VS (Dikey Hız) FPM göstergesi (sol kenarda küçük dikey ok + değer)
	var vs_fpm := fm.vel.y * MPS_TO_FPM
	var vs_px := clampf(-vs_fpm / 4000.0 * (half_h - 14.0), -(half_h - 14.0), half_h - 14.0)
	var vs_col := hc if vs_fpm >= -800.0 else (C_AMBER if vs_fpm >= -2000.0 else C_RED)
	_hline(glass_layer, Vector2(x_edge - 4, center.y), Vector2(x_edge - 4, center.y + vs_px), vs_col, 2.2)
	var vs_round := int(round(vs_fpm / 10.0) * 10.0)
	_hstr(glass_layer, Vector2(x_edge - 62, center.y + vs_px + 4), "%+d" % vs_round, 10, vs_col, HORIZONTAL_ALIGNMENT_RIGHT, 52.0)


func _draw_heading_tape(center: Vector2, width: float, hc: Color) -> void:
	var hdg := fm.heading_deg()
	var half_w := width * 0.5
	var px_per_deg := width / 64.0  # ±32° görünür

	# Yatay taban çizgisi
	_hline(glass_layer, Vector2(center.x - half_w, center.y), Vector2(center.x + half_w, center.y), hc, 1.3)
	var start_d := int(floor((hdg - 32.0) / 5.0)) * 5
	var end_d := int(ceil((hdg + 32.0) / 5.0)) * 5
	for d in range(start_d, end_d + 1, 5):
		var diff := float(d) - hdg
		var x := center.x + diff * px_per_deg
		if x < center.x - half_w + 2.0 or x > center.x + half_w - 2.0:
			continue
		if absf(x - center.x) < 24.0:
			continue
		var is_maj := (d % 10 == 0)
		_hline(glass_layer, Vector2(x, center.y), Vector2(x, center.y - (8.0 if is_maj else 4.5)), hc, 1.2)
		if is_maj:
			var norm_d := ((d % 360) + 360) % 360
			var lbl := "N" if norm_d == 0 else ("E" if norm_d == 90 else ("S" if norm_d == 180 else ("W" if norm_d == 270 else "%02d" % (norm_d / 10))))
			_hstr(glass_layer, Vector2(x - 14, center.y - 11), lbl, 10, hc, HORIZONTAL_ALIGNMENT_CENTER, 28.0)

	# Sabit merkez HDG kutusu + alt üçgen
	var bx := Rect2(center.x - 24, center.y - 26, 48, 22)
	glass_layer.draw_rect(bx, C_PANEL)
	_hrect_outline(glass_layer, bx, hc, 1.5)
	_hstr(glass_layer, Vector2(bx.position.x + 2, bx.position.y + 16), "%03d" % (int(round(hdg)) % 360), 13, hc, HORIZONTAL_ALIGNMENT_CENTER, bx.size.x - 4)
	_hline(glass_layer, Vector2(center.x - 5, center.y + 5), Vector2(center.x, center.y + 1), hc, 1.5)
	_hline(glass_layer, Vector2(center.x + 5, center.y + 5), Vector2(center.x, center.y + 1), hc, 1.5)

	# Canlı Turn-Rate Barı (spin yönünü anında gösterir!)
	var r_rad := -fm.w_body.y
	var tr_half := 64.0
	var tr_y := center.y + 12.0
	_hline(glass_layer, Vector2(center.x - tr_half, tr_y), Vector2(center.x + tr_half, tr_y), Color(hc.r, hc.g, hc.b, 0.35), 1.0)
	_hline(glass_layer, Vector2(center.x, tr_y - 3), Vector2(center.x, tr_y + 3), hc, 1.4)
	var tr_px := clampf(r_rad / 1.5 * tr_half, -tr_half, tr_half)
	var tr_col := C_RED if absf(r_rad) > 0.72 else (C_AMBER if absf(r_rad) > 0.35 else hc)
	if absf(tr_px) > 1.5:
		_hline(glass_layer, Vector2(center.x, tr_y), Vector2(center.x + tr_px, tr_y), tr_col, 3.0)

	# Uçuş Planı Bearing Bug (pusula üzerinde aktif WP yönü — G1000 Magenta!)
	if flight_plan != null and fm != null:
		var nav := flight_plan.get_nav_info(fm.pos, fm.out_speed)
		if bool(nav.get("has_wp", false)):
			var diff := wrapf(float(nav["brg_deg"]) - hdg, -180.0, 180.0)
			var bx_wp := center.x + clampf(diff, -32.0, 32.0) * px_per_deg
			var mc := AvionicsTheme.C_MAGENTA
			glass_layer.draw_colored_polygon(PackedVector2Array([
				Vector2(bx_wp, center.y - 2),
				Vector2(bx_wp - 6, center.y - 10),
				Vector2(bx_wp + 6, center.y - 10),
			]), mc)

	# Garmin G1000 Cyan Autopilot Heading Bug
	if ap != null and (ap.engaged or ap.fd_on or ap.lat_mode == Autopilot.LatMode.HDG):
		var hdiff := wrapf(ap.target_hdg_deg - hdg, -180.0, 180.0)
		var bx_hdg := center.x + clampf(hdiff, -32.0, 32.0) * px_per_deg
		glass_layer.draw_rect(Rect2(bx_hdg - 6, center.y - 8, 12, 8), AvionicsTheme.C_CYAN, false, 1.8)


func _draw_fd_and_ils(cc: Vector2, px_per_deg: float) -> void:
	if ap == null or fm == null:
		return
	# Flight Director Guidance Crosshair (Magenta — AP kapalıyken elle takip edilebilir!)
	if ap.fd_on:
		var dp := (ap.fd_pitch_cmd_deg - rad_to_deg(fm.pitch_angle())) * px_per_deg
		var dr := (ap.fd_bank_cmd_deg - rad_to_deg(fm.roll_angle())) * 2.2
		var fx := clampf(cc.x + dr, cc.x - 140.0, cc.x + 140.0)
		var fy := clampf(cc.y - dp, cc.y - 120.0, cc.y + 120.0)
		var mc := AvionicsTheme.C_MAGENTA
		_hline(glass_layer, Vector2(fx - 26, fy), Vector2(fx + 26, fy), mc, 2.2)
		_hline(glass_layer, Vector2(fx, fy - 22), Vector2(fx, fy + 22), mc, 2.2)

	# ILS Localizer (alt) & Glideslope (sağ) deviation elmasları
	if ap.apr_armed or ap.lat_mode == Autopilot.LatMode.LOC or ap.vert_mode == Autopilot.VertMode.GS:
		var loc_y := cc.y + 122.0
		for d in [-2, -1, 0, 1, 2]:
			glass_layer.draw_circle(Vector2(cc.x + d * 22.0, loc_y), 3.0 if d != 0 else 4.0, AvionicsTheme.C_ARMED)
		var lx := cc.x + clampf(-ap.active_loc_dots, -2.2, 2.2) * 22.0
		glass_layer.draw_colored_polygon(PackedVector2Array([
			Vector2(lx, loc_y - 7), Vector2(lx + 7, loc_y), Vector2(lx, loc_y + 7), Vector2(lx - 7, loc_y)
		]), AvionicsTheme.C_MAGENTA)

		var gs_x := cc.x + 165.0
		for d in [-2, -1, 0, 1, 2]:
			glass_layer.draw_circle(Vector2(gs_x, cc.y + d * 22.0), 3.0 if d != 0 else 4.0, AvionicsTheme.C_ARMED)
		var gy := cc.y + clampf(ap.active_gs_dots, -2.2, 2.2) * 22.0
		glass_layer.draw_colored_polygon(PackedVector2Array([
			Vector2(gs_x, gy - 7), Vector2(gs_x + 7, gy), Vector2(gs_x, gy + 7), Vector2(gs_x - 7, gy)
		]), AvionicsTheme.C_MAGENTA)


func _draw_wp_marker_3d() -> void:
	if flight_plan == null or fm == null or cam == null:
		return
	var nav := flight_plan.get_nav_info(fm.pos, fm.out_speed)
	if not bool(nav.get("has_wp", false)):
		return
	var wp3: Vector3 = nav["wp_pos_3d"]
	if cam.is_position_behind(wp3):
		return
	var p := cam.unproject_position(wp3)
	var sz := glass_layer.size
	if p.x < 12.0 or p.x > sz.x - 12.0 or p.y < 12.0 or p.y > sz.y - 12.0:
		return
	var mc := Color(1.0, 0.36, 0.90, 0.92)
	var r := 8.0
	glass_layer.draw_polyline(PackedVector2Array([
		p + Vector2(0, -r), p + Vector2(r, 0), p + Vector2(0, r), p + Vector2(-r, 0), p + Vector2(0, -r)
	]), mc, 1.8)
	_hstr(glass_layer, p + Vector2(11, 4), "%s %.1fNM" % [str(nav["name"]), float(nav["dist_nm"])], 10, mc)


func _draw_nav_box(_sz: Vector2) -> void:
	if flight_plan == null or fm == null:
		return
	var nav := flight_plan.get_nav_info(fm.pos, fm.out_speed)
	if not bool(nav.get("has_wp", false)):
		return
	var ete_s := float(nav["ete_s"])
	var ete_txt := "--:--" if ete_s < 0.0 else ("%02d:%02d" % [int(ete_s) / 60, int(ete_s) % 60])
	var txt := "NAV %s · %.1f NM · BRG %03d° · ETE %s" % [
		str(nav["name"]), float(nav["dist_nm"]), int(round(float(nav["brg_deg"]))) % 360, ete_txt
	]
	var y := 40.0 if not touch_active else 58.0
	var bw := minf(336.0, maxf(240.0, txt.length() * 6.4 + 16.0))
	glass_layer.draw_rect(Rect2(12, y, bw, 22), Color(0.025, 0.032, 0.042, 0.68))
	glass_layer.draw_rect(Rect2(12, y, 3, 22), Color(1.0, 0.36, 0.90, 0.95))
	_hstr(glass_layer, Vector2(20, y + 15), txt, 10, Color(1.0, 0.68, 0.95, 0.98), HORIZONTAL_ALIGNMENT_LEFT, bw - 12.0)


func _draw_bank_scale(cc: Vector2, rad: float, hc: Color) -> void:
	# Alt yarım yay (-60° .. +60° yatış)
	var a_min := PI * 0.5 - deg_to_rad(60.0)
	var a_max := PI * 0.5 + deg_to_rad(60.0)
	_harc(glass_layer, cc, rad, a_min, a_max, 24, Color(hc.r, hc.g, hc.b, 0.75), 1.3)
	for td in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		var a := PI * 0.5 - deg_to_rad(float(td))
		var ln := 9.0 if td % 30 == 0 else 5.0
		_hline(glass_layer, cc + Vector2(cos(a), sin(a)) * rad, cc + Vector2(cos(a), sin(a)) * (rad + ln), hc, 1.3)
	# Yatış ibresi
	var rl_deg := clampf(rad_to_deg(fm.roll_angle()), -60.0, 60.0)
	var pa := PI * 0.5 - deg_to_rad(rl_deg)
	var tip := cc + Vector2(cos(pa), sin(pa)) * (rad - 2.0)
	var tg := Vector2(-sin(pa), cos(pa))
	var out := Vector2(cos(pa), sin(pa))
	_hline(glass_layer, tip, tip - out * 9.0 - tg * 5.0, hc, 1.8)
	_hline(glass_layer, tip, tip - out * 9.0 + tg * 5.0, hc, 1.8)


func _draw_hud_corners(cc: Vector2, tape_dx: float, tape_h: float, hc: Color) -> void:
	var is_jet := str(fm.spec["engine"]) == "jet"
	var tape_bot := cc.y + tape_h * 0.5
	var base_ly := tape_bot + 46.0
	var show_spd_bug := ap != null and (ap.at_on or ap.vert_mode == Autopilot.VertMode.FLCH)
	var show_tas_mach := (fm.pos.y * M_TO_FT) > 15000.0 or fm.out_tas_kt > maxf(fm.out_ias_kt, 1.0) * 1.35
	# Sol alt blok: G, PK G, MACH, AOA, THR, RPM/N1 (SPD/TAS/M etiketlerinin altında)
	var lx := cc.x - tape_dx - 54.0
	var ly := base_ly + (16.0 if (show_spd_bug and show_tas_mach) else 0.0)
	var g_col := C_RED if absf(fm.out_g) > 5.0 else hc
	_hstr(glass_layer, Vector2(lx, ly), "G  %+.1f  (PK %.1f)" % [fm.out_g, fm.out_g_peak], 11, g_col)
	_hstr(glass_layer, Vector2(lx, ly + 15), "M  %.2f   AOA %+.1f°" % [fm.out_mach, fm.out_aoa_deg], 11, hc)
	_hstr(glass_layer, Vector2(lx, ly + 30), "THR %3d%%  %s %s" % [
		int(round(fm.throttle * 100.0)),
		"N1" if is_jet else "RPM",
		("%d%%" % int(round(fm.out_rpm))) if is_jet else ("%d" % int(round(fm.out_rpm)))
	], 11, hc)

	# Sağ alt blok: TAKIM, FLAP, SB, FUEL, TRM (RALT kutusunun altında ve STICK panelinden temiz)
	var gear_s := "FIX" if not bool(fm.spec["retractable_gear"]) else ("UP" if fm.gear_pos < 0.05 else ("DN" if fm.gear_pos > 0.95 else "%d%%" % int(fm.gear_pos * 100.0)))
	var g_st_col := hc if (not bool(fm.spec["retractable_gear"]) or fm.gear_pos > 0.95) else (C_MUTED if fm.gear_pos < 0.05 else C_AMBER)
	var gear_txt := "GEAR %s  FLP %.0f°" % [gear_s, fm.flaps_deg]
	var fuel_txt := "FUEL %d%%  SB %d%%" % [int(round(fm.out_fuel_pct * 100.0)), int(round(fm.out_sb_pos * 100.0))]
	var trm_txt := "TRM %+02d/%+02d/%+02d" % [int(fm.trim_elev * 100.0), int(fm.trim_ail * 100.0), int(fm.trim_rud * 100.0)]
	var rx := cc.x + tape_dx + 4.0
	if ctrl_ind.visible and _font != null:
		var max_w := maxf(
			_font.get_string_size(gear_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x,
			_font.get_string_size(fuel_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		)
		var ctrl_left := glass_layer.size.x - 246.0
		if rx + max_w > ctrl_left - 8.0:
			rx = maxf(cc.x + 8.0, ctrl_left - max_w - 8.0)
	_hstr(glass_layer, Vector2(rx, base_ly), gear_txt, 11, g_st_col)
	_hstr(glass_layer, Vector2(rx, base_ly + 15), fuel_txt, 11, hc)
	_hstr(glass_layer, Vector2(rx, base_ly + 30), trm_txt, 10, C_MUTED)


func _draw_controls() -> void:
	if fm == null:
		return
	var f := _font if _font != null else ThemeDB.fallback_font
	var hc := _hud_col()
	var sz := ctrl_ind.size
	ctrl_ind.draw_rect(Rect2(Vector2.ZERO, sz), C_PANEL)
	ctrl_ind.draw_rect(Rect2(Vector2.ZERO, sz), C_BORDER, false, 1.0)
	ctrl_ind.draw_rect(Rect2(0, 0, sz.x, 2), hc)
	ctrl_ind.draw_string(f, Vector2(10, 14), "STICK & SURFACES", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, C_MUTED)

	var bx := 32.0
	var by := 22.0
	var bw := 84.0
	var bh := 84.0
	var cx := bx + bw * 0.5
	var cy := by + bh * 0.5
	ctrl_ind.draw_rect(Rect2(bx, by, bw, bh), Color(0, 0, 0, 0.36))
	ctrl_ind.draw_rect(Rect2(bx, by, bw, bh), C_BORDER, false, 1.0)
	ctrl_ind.draw_line(Vector2(cx, by), Vector2(cx, by + bh), Color(1, 1, 1, 0.14), 1.0)
	ctrl_ind.draw_line(Vector2(bx, cy), Vector2(bx + bw, cy), Color(1, 1, 1, 0.14), 1.0)
	ctrl_ind.draw_circle(Vector2(cx + clampf(fm.trim_ail, -1.0, 1.0) * (bw * 0.44), cy + clampf(fm.trim_elev, -1.0, 1.0) * (bh * 0.44)), 2.8, C_AMBER)
	ctrl_ind.draw_circle(Vector2(cx + clampf(fm.in_roll, -1.0, 1.0) * (bw * 0.45), cy + clampf(fm.in_pitch, -1.0, 1.0) * (bh * 0.45)), 4.2, C_RED)

	# Gaz & RPM bar
	ctrl_ind.draw_rect(Rect2(10, by, 7, bh), Color(1, 1, 1, 0.14))
	ctrl_ind.draw_rect(Rect2(10, by + bh * (1.0 - fm.throttle), 7, bh * fm.throttle), hc)
	ctrl_ind.draw_rect(Rect2(21, by, 5, bh), Color(1, 1, 1, 0.14))
	ctrl_ind.draw_rect(Rect2(21, by + bh * (1.0 - fm.prop_lever), 5, bh * fm.prop_lever), C_INK)

	# Rudder + Trim
	var ry := 116.0
	ctrl_ind.draw_rect(Rect2(bx, ry, bw, 6), Color(1, 1, 1, 0.16))
	var rtx := cx + clampf(fm.trim_rud, -1.0, 1.0) * (bw * 0.45)
	ctrl_ind.draw_line(Vector2(rtx, ry - 2), Vector2(rtx, ry + 8), C_AMBER, 2.0)
	ctrl_ind.draw_circle(Vector2(cx + clampf(fm.in_yaw, -1.0, 1.0) * (bw * 0.45), ry + 3), 3.4, C_RED)

	# L/R Fren
	var bl := maxf(fm.brake_l, 1.0 if fm.airbrake else 0.0)
	var br := maxf(fm.brake_r, 1.0 if fm.airbrake else 0.0)
	ctrl_ind.draw_rect(Rect2(bx, 130, 38, 5), Color(1, 1, 1, 0.12))
	ctrl_ind.draw_rect(Rect2(bx, 130, 38 * bl, 5), C_RED)
	ctrl_ind.draw_rect(Rect2(bx + 46, 130, 38, 5), Color(1, 1, 1, 0.12))
	ctrl_ind.draw_rect(Rect2(bx + 46, 130, 38 * br, 5), C_RED)

	# Mini uçak kontrol yüzeyi şeması
	var sx := 176.0
	var sy := 72.0
	ctrl_ind.draw_line(Vector2(sx, sy - 42), Vector2(sx, sy + 40), C_MUTED, 3.0)
	ctrl_ind.draw_line(Vector2(sx - 42, sy - 8), Vector2(sx + 42, sy - 8), C_MUTED, 3.5)
	ctrl_ind.draw_line(Vector2(sx - 18, sy + 30), Vector2(sx + 18, sy + 30), C_MUTED, 2.6)
	var al_d := clampf(fm.out_ail_l_rad * 16.0, -7.0, 7.0)
	var ar_d := clampf(fm.out_ail_r_rad * 16.0, -7.0, 7.0)
	ctrl_ind.draw_line(Vector2(sx - 40, sy - 4), Vector2(sx - 20, sy - 4 + al_d * 0.5), hc if absf(al_d) > 0.6 else C_INK, 3.0)
	ctrl_ind.draw_line(Vector2(sx + 20, sy - 4 + ar_d * 0.5), Vector2(sx + 40, sy - 4), hc if absf(ar_d) > 0.6 else C_INK, 3.0)
	var fl_c := C_AMBER if fm.flaps_deg > 1.0 else C_MUTED
	var fl_off := clampf(fm.flaps_deg / 50.0, 0.0, 1.0) * 6.0
	ctrl_ind.draw_rect(Rect2(sx - 19, sy - 5, 14, 3 + fl_off), fl_c)
	ctrl_ind.draw_rect(Rect2(sx + 5, sy - 5, 14, 3 + fl_off), fl_c)
	var el_off := clampf(fm.out_elev_rad * 16.0, -6.0, 6.0)
	ctrl_ind.draw_line(Vector2(sx - 16, sy + 34 + el_off * 0.6), Vector2(sx + 16, sy + 34 + el_off * 0.6), hc if absf(el_off) > 0.5 else C_INK, 3.0)
	var rd_off := clampf(-fm.out_rud_rad * 18.0, -8.0, 8.0)
	ctrl_ind.draw_line(Vector2(sx, sy + 30), Vector2(sx + rd_off, sy + 44), hc if absf(rd_off) > 0.6 else C_INK, 3.0)
	if fm.out_sb_pos > 0.05:
		var sbo := 6.0 + fm.out_sb_pos * 10.0
		ctrl_ind.draw_line(Vector2(sx - 5, sy + 8), Vector2(sx - sbo, sy + 14), C_RED, 3.0)
		ctrl_ind.draw_line(Vector2(sx + 5, sy + 8), Vector2(sx + sbo, sy + 14), C_RED, 3.0)

	var surf_txt := "A%+.0f°  E%+.0f°  R%+.0f°  F%.0f°  SB%d%%" % [
		rad_to_deg(fm.out_ail_l_rad),
		rad_to_deg(fm.out_elev_rad),
		rad_to_deg(fm.out_rud_rad),
		fm.flaps_deg,
		int(fm.out_sb_pos * 100.0),
	]
	ctrl_ind.draw_string(f, Vector2(12, 158), surf_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, C_MUTED)


func _draw_keysheet() -> void:
	var f := _font if _font != null else ThemeDB.fallback_font
	var hc := _hud_col()
	var sz := key_sheet.size
	key_sheet.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.025, 0.032, 0.042, 0.94))
	key_sheet.draw_rect(Rect2(Vector2.ZERO, sz), hc, false, 1.2)
	key_sheet.draw_string(f, Vector2(20, 28), "UÇUŞ KONTROL REHBERİ  ([K] KAPAT)", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, hc)
	var rows := [
		["W / S  veya  ↑ / ↓", "Pitch (W burun aşağı · S çek / I ters)"],
		["A / D  veya  ← / →", "Roll (sola / sağa yatış)"],
		["Q / E", "Rudder (sol / sağ pedal)"],
		["SHIFT / CTRL", "Gaz Artır / Azalt (PageUp / PageDown da olur)"],
		["G", "İniş Takımı Aç / Kapat (1.0 sn)"],
		["F / V", "Flap İndir (+1) / Topla (-1)"],
		["B", "Hava Freni (Speedbrake) Aç / Kapat"],
		["SPACE  ·  Z / X", "Teker Freni  ·  Sol / Sağ Diferansiyel Fren"],
		["[ / ]", "Pervane RPM Governor Kolu"],
		["ALT + OK / WS / QE", "3-Eksen Trim · ALT+T Sıfır · ALT+6 P-51 Kalkış"],
		["O  ·  U  ·  Y", "HUD Aç/Kapat · Declutter · Renk (G/A/C)"],
		["0 (SIFIR)", "Kara Kutu Telemetri Kaydı Başlat / Durdur (CSV)"],
		["F1 – F5  /  C", "Kamera (Kokpit FPV · Orbit · Flyby · Takip · Burun)"],
		["P  ·  HOME", "Uydu Harita & Uçuş Planı  ·  Kokpit Bakış Ortala"],
		["ALT+A · ALT+M · ALT+L", "Otopilot (AP) · MCP Panel · LNAV Rota"],
		["M · H · N · R/T/L", "Fare Lövye · Sim/Assist · Hava · LTFJ / Havada / LTBY"],
	]
	for i in rows.size():
		var y := 56.0 + i * 18.0
		key_sheet.draw_string(f, Vector2(20, y), rows[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, C_INK)
		key_sheet.draw_string(f, Vector2(198, y), rows[i][1], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, C_MUTED)


func _world_to_map(wx: float, wz: float, c: Vector2, r: float) -> Vector2:
	var rel := Vector2(wx - fm.pos.x, wz - fm.pos.z)
	return c + rel * ((r - 2.0) / MAP_RANGE)


func _ensure_sat_tex() -> void:
	if _sat_tex != null:
		return
	var p := WorldBuilder.MAP_DIR + "/sat_base.jpg"
	if ResourceLoader.exists(p):
		_sat_tex = load(p) as Texture2D
	if _sat_tex == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(p))
		if img != null and not img.is_empty():
			_sat_tex = ImageTexture.create_from_image(img)


func _draw_minimap() -> void:
	if fm == null or world == null:
		return
	_ensure_sat_tex()
	var hc := _hud_col()
	var sz := minimap.size
	var c := sz * 0.5
	var r := sz.x * 0.5
	var inner := Rect2(Vector2(2, 2), sz - Vector2(4, 4))
	minimap.draw_rect(Rect2(Vector2.ZERO, sz), C_PANEL)

	# Gerçek uydu görüntüsü altlık (uçağın etrafında ±MAP_RANGE penceresi, güvenli kırpma!)
	if _sat_tex != null:
		var uv0 := world.xz_to_sat_uv(fm.pos.x - MAP_RANGE, fm.pos.z - MAP_RANGE)
		var uv1 := world.xz_to_sat_uv(fm.pos.x + MAP_RANGE, fm.pos.z + MAP_RANGE)
		var tw := float(_sat_tex.get_width())
		var th := float(_sat_tex.get_height())
		var x0 := clampf(uv0.x * tw, 0.0, tw - 1.0)
		var y0 := clampf(uv0.y * th, 0.0, th - 1.0)
		var x1 := clampf(uv1.x * tw, x0 + 1.0, tw)
		var y1 := clampf(uv1.y * th, y0 + 1.0, th)
		var src := Rect2(x0, y0, x1 - x0, y1 - y0)
		minimap.draw_texture_rect_region(_sat_tex, inner, src, Color(0.85, 0.92, 0.88, 0.88))

	minimap.draw_arc(c, (r - 2.0) * 0.5, 0, TAU, 32, Color(hc.r, hc.g, hc.b, 0.28), 1.0)

	# Uçuş Planı izi ve rotası (kenara yapıştırma yok — clip_contents dışını temiz kırpar!)
	if flight_plan != null and flight_plan.trail.size() >= 2:
		var tpts := PackedVector2Array()
		for tp in flight_plan.trail:
			tpts.append(_world_to_map(tp.x, tp.y, c, r))
		minimap.draw_polyline(tpts, Color(0.22, 0.90, 1.0, 0.65), 1.5)
	if flight_plan != null and not flight_plan.waypoints.is_empty():
		var wpts := PackedVector2Array()
		for wp in flight_plan.waypoints:
			var wp2: Vector2 = wp["pos"]
			wpts.append(_world_to_map(wp2.x, wp2.y, c, r))
		if wpts.size() >= 2:
			minimap.draw_polyline(wpts, Color(1.0, 0.36, 0.90, 0.92), 2.0)
		for i in flight_plan.waypoints.size():
			if not inner.has_point(wpts[i]):
				continue
			var wp: Dictionary = flight_plan.waypoints[i]
			var col := Color(0.23, 1.0, 0.45) if bool(wp["passed"]) else (Color(0.83, 0.69, 0.22) if i == flight_plan.active_idx else Color(1.0, 0.36, 0.90))
			minimap.draw_circle(wpts[i], 3.2, col)

	for i in world.gates.size():
		var g0: Vector3 = world.gates[i]["pos"]
		var g1: Vector3 = world.gates[(i + 1) % world.gates.size()]["pos"]
		var p0 := _world_to_map(g0.x, g0.z, c, r)
		var p1 := _world_to_map(g1.x, g1.z, c, r)
		if inner.has_point(p0) or inner.has_point(p1):
			minimap.draw_line(p0, p1, Color(1, 1, 1, 0.14), 1.0)
	for g in world.gates:
		var gp: Vector3 = g["pos"]
		var mp := _world_to_map(gp.x, gp.z, c, r)
		if not inner.has_point(mp):
			continue
		var col := hc if g["passed"] else C_AMBER
		minimap.draw_circle(mp, 2.6, col)
	for lm in world.landmarks:
		var pv: Vector2 = lm["pos"]
		var mp := _world_to_map(pv.x, pv.y, c, r)
		if not inner.has_point(mp):
			continue
		minimap.draw_rect(Rect2(mp - Vector2(3, 3), Vector2(6, 6)), lm["col"])
		_hstr(minimap, mp + Vector2(5, 3), str(lm["name"]), 8, lm["col"])

	var fwd := -fm.basis.z
	var f2 := Vector2(fwd.x, fwd.z)
	if f2.length_squared() < 1e-4:
		f2 = Vector2(0, -1)
	else:
		f2 = f2.normalized()
	var rt := Vector2(-f2.y, f2.x)
	var tri := PackedVector2Array([c + f2 * 9.0, c - f2 * 6.0 - rt * 5.0, c - f2 * 6.0 + rt * 5.0])
	minimap.draw_colored_polygon(tri, C_INK)

	minimap.draw_rect(Rect2(Vector2.ZERO, sz), Color(hc.r, hc.g, hc.b, 0.72), false, 1.5)
	_hstr(minimap, Vector2(c.x - 4, 14), "K", 10, hc)
	_hstr(minimap, Vector2(6, sz.y - 6), "HARİTA", 8, Color(0.24, 0.88, 1.0, 0.92))
