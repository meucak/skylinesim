class_name CockpitBuilder
extends Node3D
## Tüm 16 uçak için hafif (GL Compatibility / GeForce 315M & mobil dostu) 3B kokpit üretici.
## 4 özgün arketip:
##   - prop_classic : Kırlangıç 172P, Şahin P-51D, Akro T-6 (6 analog kadran + canlı ibre, nişangah, lövye)
##   - fighter_jet  : T-38, F-16, F-15, F-22, F-4, F-104, A-4, X-15 (3B HUD cam, 2 MFD, HOTAS, uyarı LED)
##   - airliner     : B747, Concorde, A320 (geniş çift koltuk kokpit, PFD/ND/ECAM, 2/4 gaz kolu)
##   - cargo_prop   : DHC-6, C-130 (yüksek görüşlü kargo kokpit, çift yoke, 2/4 gaz kolu)
## Yerel koordinat: (0, 0, 0) = pilot göz konumu, -Z = ileri, +Y = yukarı, +X = sağ.

const EYE_CLEARANCE_Y := -0.14

var _body: Node3D
var cockpit_type := "fighter_jet"
var stick_pv: Node3D
var yoke_wheel: Node3D
var throttle_pvs: Array[Node3D] = []
var rudder_l: Node3D
var rudder_r: Node3D

# Canlı analog ibreler
var needle_ias: Node3D
var needle_alt: Node3D
var needle_rpm: Node3D
var needle_vsi: Node3D
var attitude_ball: Node3D

# Uyarı LED materyalleri
var led_stall: StandardMaterial3D
var led_gear: StandardMaterial3D
var led_ab: StandardMaterial3D
var led_brk: StandardMaterial3D

var _mat_dark: StandardMaterial3D
var _mat_panel: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_glass: StandardMaterial3D
var _mat_hud_glass: StandardMaterial3D
var _mat_gold: StandardMaterial3D
var _mat_red: StandardMaterial3D
var _mat_mfd_l: StandardMaterial3D
var _mat_mfd_r: StandardMaterial3D
var _is_sidestick := false


static func resolve_type(spec: Dictionary) -> String:
	var t := str(spec.get("cockpit_type", ""))
	if t != "":
		return t
	var id := str(spec.get("id", ""))
	if id in ["b747_jumbo", "concorde_sst", "airbus_a320"]:
		return "airliner"
	if id in ["cargo_twin", "c130_hercules"]:
		return "cargo_prop"
	if str(spec.get("engine", "prop")) == "jet":
		return "fighter_jet"
	return "prop_classic"


func _init_mats() -> void:
	_mat_dark = _mk_mat(Color(0.06, 0.068, 0.078), 0.78, 0.12)
	_mat_panel = _mk_mat(Color(0.11, 0.125, 0.14), 0.65, 0.22)
	_mat_metal = _mk_mat(Color(0.28, 0.31, 0.35), 0.42, 0.68)
	_mat_gold = _mk_mat(Color(0.83, 0.69, 0.22), 0.35, 0.65)
	_mat_red = _mk_mat(Color(0.88, 0.22, 0.18), 0.45, 0.20)

	_mat_glass = StandardMaterial3D.new()
	_mat_glass.albedo_color = Color(0.55, 0.72, 0.85, 0.12)
	_mat_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_glass.roughness = 0.08

	_mat_hud_glass = StandardMaterial3D.new()
	_mat_hud_glass.albedo_color = Color(0.20, 1.0, 0.46, 0.16)
	_mat_hud_glass.emission_enabled = true
	_mat_hud_glass.emission = Color(0.16, 0.90, 0.40)
	_mat_hud_glass.emission_energy_multiplier = 0.35
	_mat_hud_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_hud_glass.cull_mode = BaseMaterial3D.CULL_DISABLED

	_mat_mfd_l = _mk_emissive_mfd(Color(0.06, 0.16, 0.10), Color(0.18, 0.92, 0.46))
	_mat_mfd_r = _mk_emissive_mfd(Color(0.05, 0.12, 0.18), Color(0.22, 0.78, 1.0))

	led_stall = _mk_led(Color(0.98, 0.18, 0.16))
	led_gear = _mk_led(Color(0.20, 0.95, 0.40))
	led_ab = _mk_led(Color(1.0, 0.60, 0.14))
	led_brk = _mk_led(Color(1.0, 0.78, 0.18))


func _mk_mat(col: Color, rough := 0.7, metal := 0.1) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


func _mk_emissive_mfd(bg: Color, fg: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = bg
	m.emission_enabled = true
	m.emission = fg
	m.emission_energy_multiplier = 0.42
	m.roughness = 0.18
	return m


func _mk_led(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col * 0.28
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 0.05
	m.roughness = 0.25
	return m


func _box(pos: Vector3, sz: Vector3, mat: Material, rot_deg := Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	(parent if parent != null else _body).add_child(mi)
	return mi


func _cyl(pos: Vector3, r: float, h: float, mat: Material, rot_deg := Vector3.ZERO, parent: Node3D = null, segs := 14) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = segs
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	(parent if parent != null else _body).add_child(mi)
	return mi


func _make_cockpit_tub(x_center: float, width: float, z_front: float, z_back: float, floor_y: float, wall_top_y: float, dash_bot_y: float) -> void:
	# Kapalı kokpit küveti: taban, ön alt firewall, yan duvarlar ve arka bölme (aşağıdan yer/gökyüzü görünmez!)
	var len_z := z_back - z_front
	var mid_z := (z_front + z_back) * 0.5
	var wall_h := maxf(wall_top_y - floor_y, 0.25)
	var fw_h := maxf(dash_bot_y - floor_y, 0.20)
	var mat_floor := _mk_mat(Color(0.045, 0.050, 0.058), 0.90, 0.08)
	var mat_wall := _mk_mat(Color(0.075, 0.082, 0.095), 0.82, 0.12)
	# Taban sacı
	_box(Vector3(x_center, floor_y - 0.025, mid_z), Vector3(width + 0.16, 0.05, len_z + 0.08), mat_floor)
	# Ön alt firewall (panel altından burun ucuna kadar)
	_box(Vector3(x_center, floor_y + fw_h * 0.5, z_front), Vector3(width + 0.16, fw_h + 0.06, 0.05), mat_wall)
	# Eğimli alt ön kapak (pedalların üstü, diz önü)
	_box(Vector3(x_center, dash_bot_y + 0.02, z_front + 0.14), Vector3(width + 0.12, 0.04, 0.34), mat_wall)
	# Sol ve sağ yan duvarlar
	_box(Vector3(x_center - width * 0.5 - 0.04, floor_y + wall_h * 0.5, mid_z), Vector3(0.08, wall_h, len_z + 0.08), mat_wall)
	_box(Vector3(x_center + width * 0.5 + 0.04, floor_y + wall_h * 0.5, mid_z), Vector3(0.08, wall_h, len_z + 0.08), mat_wall)
	# Arka bölme duvarı
	_box(Vector3(x_center, floor_y + wall_h * 0.55, z_back), Vector3(width + 0.16, wall_h * 1.15, 0.06), mat_wall)


func _make_analog_gauge(pos: Vector3, radius: float, label_txt: String, is_attitude := false) -> Node3D:
	var g := Node3D.new()
	g.position = pos
	_body.add_child(g)
	# Çerçeve + kadran yüzü
	_cyl(Vector3.ZERO, radius * 1.12, 0.018, _mat_metal, Vector3(90, 0, 0), g, 16)
	_cyl(Vector3(0, 0, 0.008), radius, 0.008, _mk_mat(Color(0.03, 0.035, 0.042), 0.5, 0.0), Vector3(90, 0, 0), g, 16)
	if is_attitude:
		var ball := Node3D.new()
		ball.position = Vector3(0, 0, 0.014)
		g.add_child(ball)
		_box(Vector3(0, radius * 0.34, 0), Vector3(radius * 1.32, radius * 0.68, 0.006), _mk_mat(Color(0.16, 0.44, 0.78), 0.3, 0.0), Vector3.ZERO, ball)
		_box(Vector3(0, -radius * 0.34, 0), Vector3(radius * 1.32, radius * 0.68, 0.006), _mk_mat(Color(0.46, 0.30, 0.16), 0.5, 0.0), Vector3.ZERO, ball)
		_box(Vector3(0, 0, 0.005), Vector3(radius * 1.35, 0.005, 0.004), _mk_mat(Color(0.95, 0.96, 0.98)), Vector3.ZERO, ball)
		# Sabit uçak referansı
		_box(Vector3(0, 0, 0.022), Vector3(radius * 0.7, 0.006, 0.004), _mat_gold, Vector3.ZERO, g)
		return ball
	# İbre pivotu
	var pv := Node3D.new()
	pv.position = Vector3(0, 0, 0.016)
	g.add_child(pv)
	_box(Vector3(0, radius * 0.36, 0), Vector3(0.007, radius * 0.76, 0.005), _mk_mat(Color(0.96, 0.96, 0.92), 0.3, 0.0), Vector3.ZERO, pv)
	_cyl(Vector3.ZERO, 0.010, 0.010, _mat_gold, Vector3(90, 0, 0), pv, 10)
	if label_txt != "":
		var lbl := Label3D.new()
		lbl.text = label_txt
		lbl.font_size = 22
		lbl.pixel_size = 0.0014
		lbl.modulate = Color(0.75, 0.80, 0.86)
		lbl.position = Vector3(0, -radius * 0.45, 0.014)
		g.add_child(lbl)
	return pv


func _make_mfd_screen(pos: Vector3, sz: Vector2, title_txt: String, mat: StandardMaterial3D) -> void:
	_box(pos + Vector3(0, 0, -0.008), Vector3(sz.x + 0.026, sz.y + 0.026, 0.018), _mat_metal)
	_box(pos, Vector3(sz.x, sz.y, 0.006), mat)
	# Küçük çerçeve çizgileri
	var lbl := Label3D.new()
	lbl.text = title_txt
	lbl.font_size = 20
	lbl.pixel_size = 0.0014
	lbl.modulate = Color(0.88, 0.96, 0.92)
	lbl.position = pos + Vector3(0, sz.y * 0.36, 0.008)
	_body.add_child(lbl)


func _make_annunciator(pos: Vector3, mat: StandardMaterial3D, txt: String) -> void:
	_box(pos, Vector3(0.056, 0.020, 0.010), mat)
	var lbl := Label3D.new()
	lbl.text = txt
	lbl.font_size = 16
	lbl.pixel_size = 0.0011
	lbl.modulate = Color(0.95, 0.96, 0.97)
	lbl.position = pos + Vector3(0, 0.0, 0.008)
	_body.add_child(lbl)


func _make_throttle_lever(base_pos: Vector3, count := 1) -> void:
	throttle_pvs.clear()
	_box(base_pos + Vector3(0, -0.06, 0), Vector3(0.08 + float(count - 1) * 0.04, 0.09, 0.24), _mat_dark)
	for i in count:
		var ox := (float(i) - float(count - 1) * 0.5) * 0.036
		var pv := Node3D.new()
		pv.position = base_pos + Vector3(ox, -0.04, 0.0)
		_body.add_child(pv)
		_box(Vector3(0, 0.075, 0), Vector3(0.010, 0.15, 0.016), _mat_metal, Vector3.ZERO, pv)
		_cyl(Vector3(0, 0.155, 0), 0.020, 0.046, _mat_dark if i % 2 == 0 else _mat_gold, Vector3(0, 0, 90), pv, 10)
		throttle_pvs.append(pv)


func _make_stick(base_pos: Vector3, sidestick := false) -> void:
	_is_sidestick = sidestick
	stick_pv = Node3D.new()
	stick_pv.position = base_pos
	_body.add_child(stick_pv)
	var h := 0.24 if sidestick else 0.36
	_cyl(Vector3(0, h * 0.5, 0), 0.018, h, _mat_dark, Vector3.ZERO, stick_pv, 10)
	_box(Vector3(0, h + 0.02, 0), Vector3(0.042, 0.08, 0.048), _mat_dark, Vector3(8, 0, 0), stick_pv)
	_box(Vector3(0, h + 0.055, -0.012), Vector3(0.016, 0.016, 0.016), _mat_red, Vector3.ZERO, stick_pv)


func _make_yoke(base_pos: Vector3) -> void:
	stick_pv = Node3D.new()
	stick_pv.position = base_pos
	_body.add_child(stick_pv)
	_cyl(Vector3(0, 0, -0.10), 0.022, 0.26, _mat_metal, Vector3(90, 0, 0), stick_pv, 12)
	yoke_wheel = Node3D.new()
	yoke_wheel.position = Vector3(0, 0, 0.03)
	stick_pv.add_child(yoke_wheel)
	_box(Vector3(0, -0.02, 0), Vector3(0.30, 0.030, 0.022), _mat_dark, Vector3.ZERO, yoke_wheel)
	_box(Vector3(-0.145, 0.055, 0), Vector3(0.030, 0.14, 0.026), _mat_dark, Vector3(0, 0, -8), yoke_wheel)
	_box(Vector3( 0.145, 0.055, 0), Vector3(0.030, 0.14, 0.026), _mat_dark, Vector3(0, 0, 8), yoke_wheel)


func _make_pedals(z_pos := -0.78, y_pos := -0.44) -> void:
	rudder_l = _box(Vector3(-0.14, y_pos, z_pos), Vector3(0.09, 0.12, 0.022), _mat_metal, Vector3(-18, 0, 0))
	rudder_r = _box(Vector3( 0.14, y_pos, z_pos), Vector3(0.09, 0.12, 0.022), _mat_metal, Vector3(-18, 0, 0))


func _make_seat_back(pos := Vector3(0, -0.10, 0.26), with_headrest := true) -> void:
	_box(pos, Vector3(0.46, 0.58, 0.08), _mat_dark)
	if with_headrest:
		_box(pos + Vector3(0, 0.36, -0.02), Vector3(0.24, 0.18, 0.10), _mat_dark)
		_box(pos + Vector3(0, 0.46, -0.03), Vector3(0.10, 0.03, 0.06), _mat_gold)


func build(spec: Dictionary) -> void:
	for c in get_children():
		c.queue_free()
	throttle_pvs.clear()
	_body = Node3D.new()
	_body.name = "cockpit_interior"
	# Gözü glareshield üstüne yükselt -> burun/pist görüşü tamamen açık!
	_body.position = Vector3(0.0, EYE_CLEARANCE_Y, 0.0)
	add_child(_body)
	_init_mats()
	cockpit_type = resolve_type(spec)
	var id := str(spec.get("id", ""))

	match cockpit_type:
		"prop_classic":
			_build_prop_classic(id)
		"airliner":
			_build_airliner(id)
		"cargo_prop":
			_build_cargo_prop(id)
		_:
			_build_fighter_jet(id)


func _build_prop_classic(id: String) -> void:
	# Gösterge paneli + glareshield (gözden 0.62 m önde)
	_box(Vector3(0, -0.20, -0.62), Vector3(0.96, 0.34, 0.06), _mat_panel)
	_box(Vector3(0, -0.02, -0.65), Vector3(1.00, 0.045, 0.24), _mat_dark)
	# 6'lı klasik analog uçuş göstergeleri
	needle_ias = _make_analog_gauge(Vector3(-0.20, -0.11, -0.585), 0.048, "IAS")
	attitude_ball = _make_analog_gauge(Vector3(-0.07, -0.11, -0.585), 0.052, "", true)
	needle_alt = _make_analog_gauge(Vector3( 0.07, -0.11, -0.585), 0.048, "ALT")
	needle_rpm = _make_analog_gauge(Vector3(-0.20, -0.23, -0.585), 0.046, "RPM")
	needle_vsi = _make_analog_gauge(Vector3( 0.07, -0.23, -0.585), 0.046, "VSI")
	# Uyarı LED şeridi
	_make_annunciator(Vector3(-0.09, -0.025, -0.57), led_stall, "STL")
	_make_annunciator(Vector3(-0.02, -0.025, -0.57), led_gear, "GER")
	_make_annunciator(Vector3( 0.05, -0.025, -0.57), led_brk, "BRK")
	# Yan duvarlar + taban
	_box(Vector3(-0.49, -0.34, -0.22), Vector3(0.05, 0.42, 0.92), _mat_panel)
	_box(Vector3( 0.49, -0.34, -0.22), Vector3(0.05, 0.42, 0.92), _mat_panel)
	# Kanopi dikmeleri (görüşü kapatmayacak ince çerçeveler)
	_box(Vector3(-0.42, 0.16, -0.44), Vector3(0.026, 0.48, 0.026), _mat_dark, Vector3(-22, 0, -14))
	_box(Vector3( 0.42, 0.16, -0.44), Vector3(0.026, 0.48, 0.026), _mat_dark, Vector3(-22, 0, 14))
	if id == "cessna_172":
		_box(Vector3(0, 0.34, -0.30), Vector3(0.92, 0.04, 0.18), _mat_dark)
		_make_yoke(Vector3(0, -0.25, -0.40))
	elif id == "mustang_p51":
		# İkonik P-51 reflektör nişangah camı
		_box(Vector3(0, 0.05, -0.54), Vector3(0.11, 0.08, 0.008), _mat_hud_glass, Vector3(-28, 0, 0))
		_make_stick(Vector3(0, -0.56, -0.38), false)
	else:
		_make_stick(Vector3(0, -0.56, -0.38), false)
	_make_throttle_lever(Vector3(-0.32, -0.32, -0.42), 2)
	_make_pedals(-0.78, -0.46)
	_make_seat_back(Vector3(0, -0.10, 0.28), false)
	_make_cockpit_tub(0.0, 1.00, -0.92, 0.44, -0.58, -0.10, -0.22)


func _build_fighter_jet(id: String) -> void:
	# Savaş jeti glareshield + eğimli yan konsollar
	_box(Vector3(0, -0.21, -0.60), Vector3(0.84, 0.32, 0.06), _mat_dark)
	_box(Vector3(0, -0.04, -0.64), Vector3(0.86, 0.045, 0.24), _mat_dark)
	# 3B şeffaf HUD glass combiner
	_box(Vector3(-0.085, 0.08, -0.56), Vector3(0.012, 0.20, 0.03), _mat_metal, Vector3(-24, 0, 0))
	_box(Vector3( 0.085, 0.08, -0.56), Vector3(0.012, 0.20, 0.03), _mat_metal, Vector3(-24, 0, 0))
	_box(Vector3(0, 0.09, -0.56), Vector3(0.165, 0.16, 0.006), _mat_hud_glass, Vector3(-24, 0, 0))
	# Sol ve sağ glowing MFD ekranları + merkez analog yedekler
	_make_mfd_screen(Vector3(-0.22, -0.19, -0.565), Vector2(0.17, 0.17), "RADAR / NAV", _mat_mfd_l)
	_make_mfd_screen(Vector3( 0.22, -0.19, -0.565), Vector2(0.17, 0.17), "ENG / FUEL", _mat_mfd_r)
	attitude_ball = _make_analog_gauge(Vector3(0, -0.13, -0.565), 0.044, "", true)
	needle_ias = _make_analog_gauge(Vector3(-0.07, -0.24, -0.565), 0.034, "IAS")
	needle_alt = _make_analog_gauge(Vector3( 0.00, -0.24, -0.565), 0.034, "ALT")
	needle_rpm = _make_analog_gauge(Vector3( 0.07, -0.24, -0.565), 0.034, "N1")
	# Uyarı LED şeridi
	_make_annunciator(Vector3(-0.11, -0.04, -0.555), led_stall, "STL")
	_make_annunciator(Vector3(-0.04, -0.04, -0.555), led_gear, "GER")
	_make_annunciator(Vector3( 0.04, -0.04, -0.555), led_ab, "AB")
	_make_annunciator(Vector3( 0.11, -0.04, -0.555), led_brk, "BRK")
	# Yan konsollar
	_box(Vector3(-0.39, -0.34, -0.22), Vector3(0.16, 0.24, 0.90), _mat_panel)
	_box(Vector3( 0.39, -0.34, -0.22), Vector3(0.16, 0.24, 0.90), _mat_panel)
	# Kanopi rayları + ince ön yay
	_box(Vector3(-0.42, -0.10, -0.20), Vector3(0.03, 0.03, 0.95), _mat_dark)
	_box(Vector3( 0.42, -0.10, -0.20), Vector3(0.03, 0.03, 0.95), _mat_dark)
	_box(Vector3(-0.38, 0.14, -0.44), Vector3(0.022, 0.44, 0.022), _mat_dark, Vector3(-28, 0, -18))
	_box(Vector3( 0.38, 0.14, -0.44), Vector3(0.022, 0.44, 0.022), _mat_dark, Vector3(-28, 0, 18))
	# F-16 & F-22 sağ sidestick, diğerleri center-stick
	var is_side := (id in ["f16_falcon", "f22_raptor"])
	_make_stick(Vector3(0.32, -0.34, -0.34) if is_side else Vector3(0, -0.56, -0.38), is_side)
	var eng_n := 2 if id in ["f15_eagle", "f22_raptor", "f4_phantom", "jet_trainer"] else 1
	_make_throttle_lever(Vector3(-0.34, -0.22, -0.36), eng_n)
	_make_pedals(-0.76, -0.44)
	_make_seat_back(Vector3(0, -0.10, 0.26), true)
	_make_cockpit_tub(0.0, 0.90, -0.90, 0.42, -0.58, -0.09, -0.20)


func _build_airliner(id: String) -> void:
	# Geniş yolcu uçağı flight deck (pilot sol koltuk perspektifi)
	_box(Vector3(0.32, -0.22, -0.68), Vector3(1.90, 0.36, 0.08), _mat_panel)
	_box(Vector3(0.32, -0.02, -0.72), Vector3(1.96, 0.055, 0.28), _mat_dark)
	# PFD + ND + ECAM ekranları
	_make_mfd_screen(Vector3(-0.14, -0.18, -0.635), Vector2(0.21, 0.20), "PFD", _mat_mfd_l)
	_make_mfd_screen(Vector3( 0.12, -0.18, -0.635), Vector2(0.21, 0.20), "ND", _mat_mfd_r)
	_make_mfd_screen(Vector3( 0.42, -0.18, -0.635), Vector2(0.22, 0.20), "ECAM", _mat_mfd_l)
	attitude_ball = _make_analog_gauge(Vector3(0.27, -0.14, -0.635), 0.040, "", true)
	needle_ias = _make_analog_gauge(Vector3(0.27, -0.24, -0.635), 0.032, "IAS")
	needle_alt = _make_analog_gauge(Vector3(0.60, -0.14, -0.635), 0.036, "ALT")
	needle_rpm = _make_analog_gauge(Vector3(0.60, -0.24, -0.635), 0.036, "N1")
	_make_annunciator(Vector3(-0.08, -0.025, -0.625), led_stall, "STL")
	_make_annunciator(Vector3( 0.00, -0.025, -0.625), led_gear, "GER")
	_make_annunciator(Vector3( 0.08, -0.025, -0.625), led_brk, "BRK")
	# Overhead panel + pencere dikmeleri
	_box(Vector3(0.32, 0.36, -0.34), Vector3(1.40, 0.05, 0.42), _mat_dark, Vector3(18, 0, 0))
	for px in [-0.54, 0.32, 1.18]:
		_box(Vector3(px, 0.14, -0.58), Vector3(0.045, 0.48, 0.05), _mat_dark, Vector3(-22, 0, 0))
	# Merkez pedestal + 2 veya 4 gaz kolu
	var eng_n := 4 if id in ["b747_jumbo", "concorde_sst"] else 2
	_make_throttle_lever(Vector3(0.34, -0.30, -0.44), eng_n)
	if id == "airbus_a320":
		_make_stick(Vector3(-0.34, -0.36, -0.36), true)
	else:
		_make_yoke(Vector3(0.0, -0.26, -0.42))
	_make_pedals(-0.82, -0.48)
	_make_seat_back(Vector3(0, -0.10, 0.28), false)
	_make_cockpit_tub(0.32, 1.94, -0.96, 0.46, -0.60, -0.06, -0.24)


func _build_cargo_prop(id: String) -> void:
	_box(Vector3(0.28, -0.20, -0.66), Vector3(1.78, 0.38, 0.08), _mat_panel)
	_box(Vector3(0.28, -0.01, -0.70), Vector3(1.84, 0.05, 0.26), _mat_dark)
	needle_ias = _make_analog_gauge(Vector3(-0.18, -0.12, -0.615), 0.048, "IAS")
	attitude_ball = _make_analog_gauge(Vector3(-0.04, -0.12, -0.615), 0.052, "", true)
	needle_alt = _make_analog_gauge(Vector3( 0.10, -0.12, -0.615), 0.048, "ALT")
	needle_rpm = _make_analog_gauge(Vector3(-0.18, -0.24, -0.615), 0.046, "RPM")
	needle_vsi = _make_analog_gauge(Vector3( 0.10, -0.24, -0.615), 0.046, "VSI")
	_make_mfd_screen(Vector3(0.36, -0.18, -0.615), Vector2(0.24, 0.20), "NAV / MAP", _mat_mfd_l)
	_make_annunciator(Vector3(-0.08, -0.02, -0.605), led_stall, "STL")
	_make_annunciator(Vector3( 0.00, -0.02, -0.605), led_gear, "GER")
	_make_annunciator(Vector3( 0.08, -0.02, -0.605), led_brk, "BRK")
	for px in [-0.52, 0.28, 1.08]:
		_box(Vector3(px, 0.16, -0.56), Vector3(0.042, 0.48, 0.045), _mat_dark, Vector3(-16, 0, 0))
	_box(Vector3(0.28, 0.36, -0.32), Vector3(1.50, 0.05, 0.38), _mat_dark, Vector3(14, 0, 0))
	var eng_n := 4 if id == "c130_hercules" else 2
	_make_throttle_lever(Vector3(0.30, -0.28, -0.44), eng_n)
	_make_yoke(Vector3(0.0, -0.25, -0.40))
	_make_pedals(-0.80, -0.48)
	_make_seat_back(Vector3(0, -0.10, 0.28), false)
	_make_cockpit_tub(0.28, 1.82, -0.94, 0.46, -0.60, -0.04, -0.22)


func update_instruments(fm: JSBSimClient, _dt: float) -> void:
	if fm == null:
		return
	# 1) Lövye / Yoke animasyonu
	if stick_pv != null:
		if yoke_wheel != null:
			stick_pv.position.z = -0.40 + clampf(fm.in_pitch, -1.0, 1.0) * 0.075
			yoke_wheel.rotation.z = clampf(-fm.in_roll * 1.15, -1.25, 1.25)
		else:
			stick_pv.rotation.x = clampf(fm.in_pitch * 0.34, -0.40, 0.40)
			stick_pv.rotation.z = clampf(-fm.in_roll * 0.34, -0.40, 0.40)

	# 2) Gaz kolları animasyonu
	for i in throttle_pvs.size():
		throttle_pvs[i].rotation.x = lerpf(0.42, -0.48, clampf(fm.throttle, 0.0, 1.0))

	# 3) Rudder pedalları
	if rudder_l != null and rudder_r != null:
		var yw := clampf(fm.in_yaw, -1.0, 1.0) * 0.055
		rudder_l.position.z = (-0.78 if cockpit_type != "fighter_jet" else -0.76) + yw
		rudder_r.position.z = (-0.78 if cockpit_type != "fighter_jet" else -0.76) - yw

	# 4) 3B Analog göstergeler
	if needle_ias != null:
		needle_ias.rotation.z = -deg_to_rad(clampf(fm.out_ias_kt, 0.0, 600.0) * 0.55)
	if needle_alt != null:
		var alt_ft := fm.pos.y * 3.28084
		needle_alt.rotation.z = -deg_to_rad(fmod(alt_ft, 1000.0) * 0.36)
	if needle_rpm != null:
		needle_rpm.rotation.z = -deg_to_rad(clampf(fm.out_rpm_norm, 0.0, 1.2) * 260.0)
	if needle_vsi != null:
		var vs_fpm := clampf(fm.vel.y * 196.8504, -3000.0, 3000.0)
		needle_vsi.rotation.z = deg_to_rad(vs_fpm * 0.055)
	if attitude_ball != null:
		attitude_ball.rotation.z = fm.roll_angle()
		attitude_ball.position.y = clampf(fm.pitch_angle() * 0.045, -0.022, 0.022)

	# 5) Uyarı LED'leri
	if led_stall != null:
		led_stall.emission_energy_multiplier = 2.4 if fm.out_stall else 0.04
	if led_gear != null:
		led_gear.emission_energy_multiplier = 1.6 if (fm.gear_pos > 0.92) else (0.7 if fm.gear_pos > 0.1 else 0.04)
	if led_ab != null:
		led_ab.emission_energy_multiplier = 2.2 if fm.out_ab_level > 0.05 else 0.04
	if led_brk != null:
		led_brk.emission_energy_multiplier = 1.9 if (fm.speedbrake or fm.airbrake) else 0.04
