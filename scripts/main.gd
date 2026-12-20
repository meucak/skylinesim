extends Node3D
## SkylineSim — DCS-seviyesi ana kontrolcü:
## - Canlı Hangar Turntable Menüsü <-> PFM Uçuş Modu
## - Tam DCS Kontrolleri: G takım, F/Shift+F flap, Z/X/Space fren, [/] RPM, Ctrl+Ok/QE 3-eksen trim,
##   Ctrl+6 P-51 kalkış trimi, Ctrl+T trim sıfırla, Tab/Ctrl+Enter Controls Indicator, H mod, HOTAS joystick
## - DCS Kameralar: F1 Kokpit (mouse-look + FPV), F2 Harici Orbit, F3 Flyby, F4 Takip, F5 Burun.

enum State { MENU, FLY, PAUSE }

const CAM_NAMES := ["F1 KOKPİT", "F2 HARİCİ", "F3 FLYBY", "F4 TAKİP", "F5 BURUN"]

var state := State.MENU
var world := WorldBuilder.new()
var fm := JSBSimClient.new()
var rig := AircraftRig.new()
var menu := MenuUI.new()
var hud := CockpitHUD.new()
var touch := TouchControls.new()
var updater := AppUpdater.new()
var audio := AeroAudio.new()
var recorder := FlightRecorder.new()
var cam := Camera3D.new()
var blob_shadow: MeshInstance3D
var pause_layer: CanvasLayer
var _is_mobile := false
var _touch_override := false
var _trim_takeoff_on := false

var hangar_root := Node3D.new()
var turntable := Node3D.new()
var hangar_rig := AircraftRig.new()
var hangar_env := WorldEnvironment.new()

var _aircraft_idx := 1    # P-51D varsayılan!
var _start_mode := 1
var _weather_idx := 0
var _time_idx := 0
var _cam_mode := 3        # Başlangıçta F4 Takip (veya F1 kokpite anında geçiş)
var _cam_yaw := 0.0
var _invert_pitch := false
var _mouse_stick := false
var _shake_t := 0.0
var _prev_on_ground := false
var _td_shake := 0.0

# F1/F2/F3 kamera durumları
var _look_yaw := 0.0
var _look_pitch := 0.0
var _orbit_yaw := 0.55
var _orbit_pitch := 0.22
var _orbit_dist := 18.0
var _dragging := false
var _flyby_anchor := Vector3.ZERO
var _kb_pitch := 0.0
var _kb_roll := 0.0
var _kb_yaw := 0.0


func _ready() -> void:
	_is_mobile = OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
	_build_hangar()
	add_child(world)
	world.build()
	world.visible = false
	add_child(fm)
	fm.terrain_height = Callable(world, "height")

	add_child(rig)
	rig.visible = false
	blob_shadow = _make_shadow()
	add_child(blob_shadow)
	blob_shadow.visible = false

	cam.fov = 66.0
	cam.near = 0.8
	cam.far = 22000.0
	add_child(cam)
	cam.make_current()

	add_child(audio)

	add_child(menu)
	menu.set_backend_label(fm.backend_name)
	menu.aircraft_selected.connect(_on_aircraft_selected)
	menu.launch_requested.connect(_on_launch)
	menu.preview_env_changed.connect(func(w: int, t: int): _weather_idx = w; _time_idx = t; world.apply_time_of_day(t, w))
	menu.update_requested.connect(func(): updater.open_and_check())

	hud.fm = fm
	hud.world = world
	hud.recorder = recorder
	hud.cam = cam
	hud.visible = false
	add_child(hud)

	add_child(touch)
	touch.set_active(false)
	touch.pause_pressed.connect(_pause_flight)
	touch.cam_pressed.connect(func(): _set_cam((_cam_mode + 1) % CAM_NAMES.size()))
	touch.gear_pressed.connect(func():
		if bool(fm.spec["retractable_gear"]):
			fm.gear_cmd = not fm.gear_cmd)
	touch.flap_step_pressed.connect(func(d: int): fm.step_flap(d))
	touch.speedbrake_pressed.connect(func(): fm.speedbrake = not fm.speedbrake)
	touch.trim_pressed.connect(func():
		_trim_takeoff_on = not _trim_takeoff_on
		if _trim_takeoff_on:
			fm.apply_takeoff_trim()
		else:
			fm.reset_trim())
	touch.mode_pressed.connect(func():
		fm.mode = JSBSimClient.Mode.ASSIST if fm.mode == JSBSimClient.Mode.SIM else JSBSimClient.Mode.SIM)
	touch.hud_pressed.connect(func(): hud.cycle_declutter())

	add_child(updater)

	_build_pause_menu()

	_on_aircraft_selected(_aircraft_idx)
	_enter_menu()


func _touch_enabled() -> bool:
	return _is_mobile or _touch_override


func _build_pause_menu() -> void:
	pause_layer = CanvasLayer.new()
	pause_layer.layer = 20
	pause_layer.visible = false
	add_child(pause_layer)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.02, 0.03, 0.04, 0.62)
	pause_layer.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	pause_layer.add_child(center)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.065, 0.94)
	sb.border_color = Color(0.23, 1.0, 0.45, 0.72)
	sb.set_border_width_all(1)
	sb.border_width_top = 3
	sb.content_margin_left = 28
	sb.content_margin_right = 28
	sb.content_margin_top = 24
	sb.content_margin_bottom = 24
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(490, 0)
	center.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	panel.add_child(vb)

	var title := Label.new()
	title.text = "DURAKLATILDI"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.95, 0.96, 0.97))
	vb.add_child(title)

	var sub := Label.new()
	sub.text = "Devam: ESC  ·  Telemetri Kayıt: 0  ·  Hızlı Havalimanı / Konum Işınlanma"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 11)
	sub.add_theme_color_override("font_color", Color(0.62, 0.68, 0.72))
	vb.add_child(sub)

	var sep := HSeparator.new()
	vb.add_child(sep)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	vb.add_child(grid)

	for i in WorldBuilder.SPAWNS.size():
		var sp: Dictionary = WorldBuilder.SPAWNS[i]
		var gb := Button.new()
		gb.text = str(sp["label"])
		gb.custom_minimum_size = Vector2(148, 36)
		gb.add_theme_font_size_override("font_size", 11)
		var is_rwy := str(sp["type"]) == "rwy"
		var bcol := Color(0.18, 0.16, 0.08, 0.95) if is_rwy else Color(0.10, 0.15, 0.20, 0.95)
		var gsb := StyleBoxFlat.new()
		gsb.bg_color = bcol
		gsb.border_color = Color(0.83, 0.69, 0.22, 0.65) if is_rwy else Color(0.28, 0.56, 0.78, 0.65)
		gsb.set_border_width_all(1)
		gb.add_theme_stylebox_override("normal", gsb)
		var gsb_h := gsb.duplicate() as StyleBoxFlat
		gsb_h.bg_color = bcol.lightened(0.20)
		gb.add_theme_stylebox_override("hover", gsb_h)
		gb.add_theme_color_override("font_color", Color(0.95, 0.96, 0.97))
		var idx := i
		gb.pressed.connect(func() -> void:
			_start_mode = idx
			_resume_flight()
			world.reset_gates()
			_spawn_flight(idx))
		grid.add_child(gb)

	var sep2 := HSeparator.new()
	vb.add_child(sep2)

	var btn_specs := [
		["Devam Et", func() -> void: _resume_flight(), Color(0.23, 1.0, 0.45, 0.20)],
		["Telemetri Kayıt Başlat / Durdur [0]", func() -> void: recorder.toggle(str(fm.spec["jsbsim_id"])); _resume_flight(), Color(0.32, 0.12, 0.10, 0.92)],
		["↻ Güncelle (Google Drive · v%s)" % AppUpdater.CURRENT_NAME, func() -> void: updater.open_and_check(), Color(0.24, 0.20, 0.08, 0.95)],
		["Ana Menüye Dön", func() -> void: _enter_menu(), Color(0.45, 0.12, 0.12, 0.85)],
	]
	for item in btn_specs:
		var btn := Button.new()
		btn.text = item[0]
		btn.custom_minimum_size = Vector2(240, 38)
		btn.add_theme_font_size_override("font_size", 14)
		btn.add_theme_color_override("font_color", Color(0.95, 0.96, 0.97))
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = item[2]
		bsb.border_color = Color(0.28, 0.34, 0.40, 0.90)
		bsb.set_border_width_all(1)
		btn.add_theme_stylebox_override("normal", bsb)
		var bsb_h := bsb.duplicate() as StyleBoxFlat
		bsb_h.bg_color = (item[2] as Color).lightened(0.16)
		bsb_h.border_color = Color(0.23, 1.0, 0.45, 0.85)
		btn.add_theme_stylebox_override("hover", bsb_h)
		btn.add_theme_stylebox_override("pressed", bsb_h)
		btn.pressed.connect(item[1])
		vb.add_child(btn)


func _pause_flight() -> void:
	if state != State.FLY:
		return
	state = State.PAUSE
	_dragging = false
	audio.active = false
	touch.set_active(false)
	pause_layer.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _resume_flight() -> void:
	if state != State.PAUSE:
		return
	state = State.FLY
	pause_layer.visible = false
	touch.set_active(_touch_enabled())
	audio.active = true


func _build_hangar() -> void:
	add_child(hangar_root)
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color("080a0d")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.58, 0.65)
	e.ambient_light_energy = 0.55
	hangar_env.environment = e
	hangar_root.add_child(hangar_env)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, -35, 0)
	key.light_color = Color(1.0, 0.96, 0.90)
	key.light_energy = 1.4
	hangar_root.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, 145, 0)
	rim.light_color = Color(0.75, 0.84, 1.0)
	rim.light_energy = 0.75
	hangar_root.add_child(rim)

	var floor_m := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 12.0
	pm.bottom_radius = 12.4
	pm.height = 0.18
	pm.radial_segments = 48
	floor_m.mesh = pm
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color("111317")
	fmat.roughness = 0.65
	fmat.metallic = 0.25
	floor_m.material_override = fmat
	floor_m.position.y = -0.09
	hangar_root.add_child(floor_m)

	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 9.4
	tm.outer_radius = 9.52
	tm.rings = 48
	tm.ring_segments = 6
	ring.mesh = tm
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color("d4af37")
	rmat.emission_enabled = true
	rmat.emission = Color("d4af37")
	rmat.emission_energy_multiplier = 0.65
	ring.material_override = rmat
	ring.position.y = 0.02
	hangar_root.add_child(ring)

	hangar_root.add_child(turntable)
	turntable.add_child(hangar_rig)


func _make_shadow() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 5.5
	cm.bottom_radius = 5.5
	cm.height = 0.04
	cm.radial_segments = 18
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.02, 0.03, 0.05, 0.45)
	mi.material_override = m
	return mi


func _on_aircraft_selected(idx: int) -> void:
	_aircraft_idx = idx
	var spec: Dictionary = AircraftData.FLEET[idx]
	hangar_rig.load_aircraft(spec)
	hangar_rig.position = Vector3.ZERO


func _exit_tree() -> void:
	if recorder.recording:
		recorder.stop()


func _enter_menu() -> void:
	if recorder.recording:
		recorder.stop()
	state = State.MENU
	menu.visible = true
	menu.set_backend_label(fm.backend_name)
	hud.visible = false
	touch.set_active(false)
	if pause_layer != null:
		pause_layer.visible = false
	hangar_root.visible = true
	world.visible = false
	rig.visible = false
	blob_shadow.visible = false
	audio.active = false


func _on_launch(a_idx: int, s_mode: int, assist: int, w_idx: int, t_idx: int) -> void:
	_aircraft_idx = a_idx
	_start_mode = s_mode
	_weather_idx = w_idx
	_time_idx = t_idx
	var spec: Dictionary = AircraftData.FLEET[a_idx]
	fm.configure(spec)
	fm.mode = JSBSimClient.Mode.SIM if assist == 0 else JSBSimClient.Mode.ASSIST
	fm.wind = Vector3.ZERO if w_idx == 0 else (Vector3(-9.0, 0, -2.5) if w_idx == 1 else Vector3(-4.0, 0, 0))
	world.apply_time_of_day(t_idx, w_idx)
	world.reset_gates()
	rig.load_aircraft(spec)
	hud.plane_name = str(spec["name"])
	audio.is_jet = str(spec["engine"]) == "jet"
	audio.active = true
	_orbit_dist = float(spec["cam_dist"])

	state = State.FLY
	menu.visible = false
	hud.visible = true
	hud.touch_active = _touch_enabled()
	touch.set_active(_touch_enabled())
	if pause_layer != null:
		pause_layer.visible = false
	hangar_root.visible = false
	world.visible = true
	rig.visible = true
	blob_shadow.visible = true
	_cam_mode = 3   # F4 Takip varsayılan (F1 kokpite tek tuş)
	_spawn_flight(_start_mode)


func _spawn_flight(mode_start: int) -> void:
	var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
	var info := world.get_spawn_info(mode_start)
	var p: Vector3 = info["pos"]
	var yaw_r: float = float(info["yaw_rad"])
	if bool(info["airborne"]):
		fm.reset(p, yaw_r, float(spec["v_ref"]) * 0.90, 0.72, false)
	else:
		fm.reset(p, yaw_r, 0.0, 0.0, true)
	_prev_on_ground = fm.out_on_ground
	_look_yaw = 0.0
	_look_pitch = 0.0
	_snap_camera()


func _set_cam(m: int) -> void:
	_cam_mode = clampi(m, 0, CAM_NAMES.size() - 1)
	if _cam_mode == 2:
		# F3 Flyby: uçağın önüne konumlandır, geçerken takip et!
		var fwd := (-fm.basis.z)
		var right := fm.basis.x
		_flyby_anchor = fm.pos + fwd * maxf(fm.out_speed * 2.8, 130.0) + right * 28.0 + Vector3(0, 6.0, 0)
		var gh := maxf(world.height(_flyby_anchor.x, _flyby_anchor.z), WorldBuilder.SEA_LEVEL) + 4.0
		_flyby_anchor.y = maxf(_flyby_anchor.y, gh)


func _key(k: Key) -> float:
	return 1.0 if Input.is_key_pressed(k) else 0.0


func _input(ev: InputEvent) -> void:
	if state != State.FLY:
		return
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT or (mb.button_index == MOUSE_BUTTON_LEFT and _cam_mode == 1):
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_orbit_dist = clampf(_orbit_dist - 1.8, 6.0, 75.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_orbit_dist = clampf(_orbit_dist + 1.8, 6.0, 75.0)
	elif ev is InputEventMouseMotion and _dragging and not _mouse_stick:
		var mm := ev as InputEventMouseMotion
		if _cam_mode == 0:
			_look_yaw = clampf(_look_yaw - mm.relative.x * 0.004, -1.65, 1.65)
			_look_pitch = clampf(_look_pitch - mm.relative.y * 0.004, -0.75, 0.95)
		elif _cam_mode == 1:
			_orbit_yaw -= mm.relative.x * 0.006
			_orbit_pitch = clampf(_orbit_pitch + mm.relative.y * 0.005, -0.35, 1.25)


func _unhandled_key_input(ev: InputEvent) -> void:
	if not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	if state == State.PAUSE:
		if ev.keycode == KEY_ESCAPE:
			_resume_flight()
		return
	if state != State.FLY:
		return
	var alt := Input.is_key_pressed(KEY_ALT)

	# Alt + WASD / Ok / QE: 3-Eksen Trim (Ctrl artık Throttle Down!)
	if alt:
		match ev.keycode:
			KEY_UP, KEY_W: fm.trim_elev = clampf(fm.trim_elev - 0.05, -1.0, 1.0); return
			KEY_DOWN, KEY_S: fm.trim_elev = clampf(fm.trim_elev + 0.05, -1.0, 1.0); return
			KEY_LEFT, KEY_A: fm.trim_ail = clampf(fm.trim_ail - 0.05, -1.0, 1.0); return
			KEY_RIGHT, KEY_D: fm.trim_ail = clampf(fm.trim_ail + 0.05, -1.0, 1.0); return
			KEY_Q: fm.trim_rud = clampf(fm.trim_rud - 0.05, -1.0, 1.0); return
			KEY_E: fm.trim_rud = clampf(fm.trim_rud + 0.05, -1.0, 1.0); return
			KEY_T: fm.reset_trim(); return
			KEY_6: fm.apply_takeoff_trim(); return
			KEY_ENTER, KEY_KP_ENTER: hud.show_controls = not hud.show_controls; return

	match ev.keycode:
		KEY_ESCAPE: _pause_flight()
		KEY_F1: _set_cam(0)
		KEY_F2: _set_cam(1)
		KEY_F3: _set_cam(2)
		KEY_F4: _set_cam(3)
		KEY_F5: _set_cam(4)
		KEY_F10:
			_touch_override = not _touch_override
			hud.touch_active = _touch_enabled()
			touch.set_active(_touch_enabled())
		KEY_C: _set_cam((_cam_mode + 1) % CAM_NAMES.size())
		KEY_G:
			if bool(fm.spec["retractable_gear"]):
				fm.gear_cmd = not fm.gear_cmd
		KEY_H:
			fm.mode = JSBSimClient.Mode.ASSIST if fm.mode == JSBSimClient.Mode.SIM else JSBSimClient.Mode.SIM
		KEY_F:
			fm.step_flap(1)    # Flap İNDİR (+1 kademe)
		KEY_V:
			fm.step_flap(-1)   # Flap TOPLA (-1 kademe)
		KEY_B:
			fm.speedbrake = not fm.speedbrake
		KEY_0, KEY_KP_0:
			recorder.toggle(str(fm.spec["jsbsim_id"]))
		KEY_K:
			hud.show_keys = not hud.show_keys
		KEY_TAB:
			hud.show_controls = not hud.show_controls
		KEY_U:
			hud.cycle_declutter()
		KEY_Y:
			hud.cycle_hud_color()
		KEY_M:
			_mouse_stick = not _mouse_stick
		KEY_I:
			_invert_pitch = not _invert_pitch
		KEY_R:
			world.reset_gates()
			_spawn_flight(_start_mode)
		KEY_T:
			world.reset_gates()
			_spawn_flight(1)
		KEY_L:
			_spawn_flight(7)
		KEY_N:
			_weather_idx = (_weather_idx + 1) % 3
			fm.wind = Vector3.ZERO if _weather_idx == 0 else (Vector3(-9.0, 0, -2.5) if _weather_idx == 1 else Vector3(-4.0, 0, 0))
			world.apply_time_of_day(_time_idx, _weather_idx)


func _read_hotas(raw_out: Dictionary) -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		hud.joy_name = ""
		return
	var jid := pads[0]
	hud.joy_name = Input.get_joy_name(jid)
	var ax := Input.get_joy_axis(jid, JOY_AXIS_LEFT_X)
	var ay := Input.get_joy_axis(jid, JOY_AXIS_LEFT_Y)
	var az := Input.get_joy_axis(jid, JOY_AXIS_RIGHT_X)
	var dead := 0.05
	if absf(ax) > dead: raw_out["roll"] = clampf(float(raw_out["roll"]) + ax, -1.0, 1.0)
	if absf(ay) > dead: raw_out["pitch"] = clampf(float(raw_out["pitch"]) + ay, -1.0, 1.0)
	if absf(az) > dead: raw_out["yaw"] = clampf(float(raw_out["yaw"]) + az, -1.0, 1.0)
	var tl := Input.get_joy_axis(jid, JOY_AXIS_TRIGGER_LEFT)
	var tr := Input.get_joy_axis(jid, JOY_AXIS_TRIGGER_RIGHT)
	if tl > 0.05: raw_out["brake_l"] = maxf(float(raw_out["brake_l"]), tl)
	if tr > 0.05: raw_out["brake_r"] = maxf(float(raw_out["brake_r"]), tr)


func _physics_process(dt: float) -> void:
	if state != State.FLY:
		return
	# Dokunmatik gaz & kamera sürükleme/pinch uyumu
	if _touch_enabled():
		if touch.throttle_touched:
			fm.throttle = touch.throttle_val
			touch.throttle_touched = false
		else:
			touch.throttle_val = fm.throttle
		var cd := touch.consume_cam_drag()
		if cd != Vector2.ZERO:
			if _cam_mode == 0:
				_look_yaw = clampf(_look_yaw - cd.x * 0.005, -1.65, 1.65)
				_look_pitch = clampf(_look_pitch - cd.y * 0.005, -0.75, 0.95)
			elif _cam_mode == 1:
				_orbit_yaw -= cd.x * 0.007
				_orbit_pitch = clampf(_orbit_pitch + cd.y * 0.006, -0.35, 1.25)
		var pz := touch.consume_pinch_zoom()
		if absf(pz) > 0.001:
			_orbit_dist = clampf(_orbit_dist + pz, 6.0, 75.0)

	# Yeni ergonomik tuş düzeni: Shift / PageUp = Gaz ARTIR, Ctrl / PageDown = Gaz AZALT
	var th_delta := (_key(KEY_SHIFT) + _key(KEY_PAGEUP)) - (_key(KEY_CTRL) + _key(KEY_PAGEDOWN))
	if absf(th_delta) > 0.01:
		fm.throttle = clampf(fm.throttle + th_delta * 0.55 * dt, 0.0, 1.0)
	var rpm_delta := _key(KEY_BRACKETRIGHT) - _key(KEY_BRACKETLEFT)
	fm.prop_lever = clampf(fm.prop_lever + rpm_delta * 0.55 * dt, 0.0, 1.0)

	# W / S ve Yukarı / Aşağı Ok = Pitch (W burun aşağı, S çek/burun yukarı; Alt trim için ayrıldı)
	var alt := Input.is_key_pressed(KEY_ALT)
	var p_tgt := 0.0 if alt else ((_key(KEY_S) + _key(KEY_DOWN)) - (_key(KEY_W) + _key(KEY_UP)))
	var r_tgt := 0.0 if alt else ((_key(KEY_RIGHT) - _key(KEY_LEFT)) + (_key(KEY_D) - _key(KEY_A)))
	var y_tgt := 0.0 if alt else (_key(KEY_E) - _key(KEY_Q))
	p_tgt = clampf(p_tgt, -1.0, 1.0)
	r_tgt = clampf(r_tgt, -1.0, 1.0)
	# Yumuşak ergonomik klavye lövyesi (küçük dokunuşlarda hassas düzeltme, bırakınca toplar)
	_kb_pitch = move_toward(_kb_pitch, p_tgt, (2.1 if absf(p_tgt) > 0.01 else 3.4) * dt)
	_kb_roll = move_toward(_kb_roll, r_tgt, (2.1 if absf(r_tgt) > 0.01 else 3.4) * dt)
	_kb_yaw = move_toward(_kb_yaw, y_tgt, (2.4 if absf(y_tgt) > 0.01 else 3.6) * dt)
	var p_in := _kb_pitch + (touch.pitch if _touch_enabled() else 0.0)
	var r_in := _kb_roll + (touch.roll if _touch_enabled() else 0.0)
	var y_in := _kb_yaw + (touch.yaw if _touch_enabled() else 0.0)

	if _mouse_stick:
		var vp := get_viewport().get_visible_rect().size
		if vp.x > 10.0 and vp.y > 10.0:
			var mp := get_viewport().get_mouse_position()
			var nx := clampf((mp.x / vp.x - 0.5) * 2.4, -1.0, 1.0)
			var ny := clampf((mp.y / vp.y - 0.5) * 2.4, -1.0, 1.0)
			if absf(nx) < 0.06: nx = 0.0
			if absf(ny) < 0.06: ny = 0.0
			r_in += nx
			p_in += ny

	var bl := _key(KEY_Z)
	var br := _key(KEY_X)
	var inp := {"pitch": p_in, "roll": r_in, "yaw": y_in, "brake_l": bl, "brake_r": br}
	_read_hotas(inp)

	var final_p: float = inp["pitch"]
	if _invert_pitch:
		final_p = -final_p
	fm.in_pitch = clampf(final_p, -1.0, 1.0)
	fm.in_roll = clampf(float(inp["roll"]), -1.0, 1.0)
	fm.in_yaw = clampf(float(inp["yaw"]), -1.0, 1.0)
	fm.brake_l = clampf(float(inp["brake_l"]), 0.0, 1.0)
	fm.brake_r = clampf(float(inp["brake_r"]), 0.0, 1.0)
	fm.airbrake = Input.is_key_pressed(KEY_SPACE) or (_touch_enabled() and touch.brake_hold)
	fm.boost = (fm.throttle > 0.94)

	fm.step(dt)
	recorder.record_step(fm, dt)
	if fm.out_on_ground and not _prev_on_ground and fm.out_impact > 0.8:
		_td_shake = clampf(fm.out_impact * 0.08, 0.05, 0.45)
		audio.trigger_touchdown(fm.out_impact)
	_prev_on_ground = fm.out_on_ground
	_td_shake = maxf(_td_shake - dt * 1.4, 0.0)

	rig.global_transform = Transform3D(fm.basis, fm.pos)
	rig.animate(
		fm.out_rpm_norm, fm.out_ab_level, fm.gear_pos, dt,
		fm.out_ail_l_rad, fm.out_ail_r_rad, fm.out_elev_rad, fm.out_rud_rad, fm.flaps_deg, fm.out_sb_pos
	)
	var hg := maxf(world.height(fm.pos.x, fm.pos.z), WorldBuilder.SEA_LEVEL)
	blob_shadow.global_position = Vector3(fm.pos.x, hg + 0.16, fm.pos.z)
	var sc := clampf(1.0 - maxf(fm.pos.y - hg, 0.0) / 140.0, 0.25, 1.0)
	blob_shadow.scale = Vector3(sc, 1.0, sc)


func _process(dt: float) -> void:
	if state == State.PAUSE:
		return
	if state == State.MENU:
		turntable.rotation.y += dt * 0.34
		hangar_rig.animate(0.35, 0.15, 1.0, dt)
		var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
		var dist := float(spec["turntable_dist"])
		cam.fov = 58.0
		cam.global_position = Vector3(0.0, 3.6, dist)
		cam.look_at(Vector3(0.0, 1.45, 0.0), Vector3.UP)
		return

	world.update_props(dt, fm.wind, fm.pos)
	_update_camera(dt)
	audio.rpm_norm = fm.out_rpm_norm
	audio.throttle = fm.throttle
	audio.ias_kt = fm.out_ias_kt
	audio.ab_level = fm.out_ab_level
	audio.buffet = fm.out_buffet
	audio.gear_moving = bool(fm.spec["retractable_gear"]) and not fm.gear_jammed and fm.gear_pos > 0.03 and fm.gear_pos < 0.97
	audio.stall = fm.out_stall
	recorder.tick_status(dt)
	hud.cam_mode = _cam_mode
	hud.cam_name = CAM_NAMES[_cam_mode]
	hud.touch_active = _touch_enabled()
	hud.refresh(dt)
	if _touch_enabled():
		touch.gear_down = fm.gear_cmd
		touch.gear_retractable = bool(fm.spec["retractable_gear"])
		touch.flaps_deg = fm.flaps_deg
		touch.speedbrake_on = fm.speedbrake
		touch.assist_on = (fm.mode == JSBSimClient.Mode.ASSIST)
		touch.cam_label = ["F1", "F2", "F3", "F4", "F5"][_cam_mode]
		touch.hud_label = CockpitHUD.DECLUTTER_NAMES[hud.declutter_mode]
		touch.throttle_val = fm.throttle


func _snap_camera() -> void:
	var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
	_cam_yaw = fm.yaw_angle()
	var back := Vector3(-sin(_cam_yaw), 0.0, cos(_cam_yaw))
	cam.global_position = fm.pos + back * float(spec["cam_dist"]) + Vector3(0, float(spec["cam_height"]), 0)
	cam.look_at(fm.pos + Vector3(0, 1.4, 0), Vector3.UP)


func _update_camera(dt: float) -> void:
	var spec: Dictionary = AircraftData.FLEET[_aircraft_idx]
	_shake_t += dt * 44.0
	rig.set_cockpit_hidden(_cam_mode == 0)

	var v_ratio := clampf(fm.out_speed / maxf(float(spec["v_ref"]) * 1.2, 40.0), 0.0, 1.3)
	var target_fov := 64.0 + v_ratio * 10.0 + fm.out_ab_level * 5.0
	if _cam_mode == 2:
		# Flyby hafif telefoto
		target_fov = 46.0
	cam.fov = lerpf(cam.fov, target_fov, 1.0 - exp(-4.0 * dt))

	var vib := fm.out_buffet * 0.16 + _td_shake
	var shake := Vector3(sin(_shake_t * 1.3), cos(_shake_t * 1.7), 0.0) * vib

	match _cam_mode:
		0: # F1 Kokpit + mouse-look
			var head_b := Basis(Vector3.UP, _look_yaw) * Basis(Vector3.RIGHT, _look_pitch)
			cam.global_transform = Transform3D(fm.basis * head_b, fm.pos + fm.basis * (Vector3(spec["cockpit_pos"]) + shake * 0.28))
		1: # F2 Serbest Harici Orbit
			var ox := cos(_orbit_pitch) * sin(_orbit_yaw) * _orbit_dist
			var oy := sin(_orbit_pitch) * _orbit_dist
			var oz := cos(_orbit_pitch) * cos(_orbit_yaw) * _orbit_dist
			var want := fm.pos + Vector3(ox, maxf(oy, -2.0), oz)
			var gh := maxf(world.height(want.x, want.z), WorldBuilder.SEA_LEVEL) + 1.5
			want.y = maxf(want.y, gh)
			cam.global_position = cam.global_position.lerp(want, 1.0 - exp(-10.0 * dt))
			cam.look_at(fm.pos + Vector3(0, 1.2, 0), Vector3.UP)
		2: # F3 Flyby
			cam.global_position = _flyby_anchor
			if fm.pos.distance_squared_to(_flyby_anchor) > 1.0:
				cam.look_at(fm.pos + Vector3(0, 1.0, 0), Vector3.UP)
		4: # F5 Burun
			cam.global_transform = Transform3D(fm.basis, fm.pos + fm.basis * (Vector3(spec["nose_pos"]) + shake * 0.18))
		_: # F4 Dinamik Takip (hafif yatış ve hız vektörü bağlantılı — ağırlık hissi!)
			var yaw := fm.yaw_angle()
			_cam_yaw = lerp_angle(_cam_yaw, yaw, 1.0 - exp(-3.4 * dt))
			var back := Vector3(-sin(_cam_yaw), 0.0, cos(_cam_yaw))
			var g_lag := clampf((fm.out_g - 1.0) * 0.35, -0.8, 1.6)
			var climb_off := clampf(fm.pitch_angle() * 2.2, -1.6, 2.2)
			var want := fm.pos + back * (float(spec["cam_dist"]) + g_lag * 1.1) + Vector3(0, float(spec["cam_height"]) - g_lag * 0.6 - climb_off * 0.35, 0) + shake
			var gh := maxf(world.height(want.x, want.z), WorldBuilder.SEA_LEVEL) + 2.5
			want.y = maxf(want.y, gh)
			cam.global_position = cam.global_position.lerp(want, 1.0 - exp(-6.2 * dt))
			var lead := fm.pos + (-fm.basis.z) * (2.5 + v_ratio * 2.0) + Vector3(0, 1.2, 0)
			var up_blend := Vector3.UP.lerp(fm.basis.y, 0.18).normalized()
			cam.look_at(lead, up_blend)
