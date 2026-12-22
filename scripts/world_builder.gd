class_name WorldBuilder
extends Node3D
## Gerçek dünya İstanbul–Eskişehir (236x238 km) haritası:
## - AWS Terrarium DEM (512x512, Uludağ 2496 m dahil) + EOX Sentinel-2 bulutsuz uydu (2048x2048 base)
## - LTFJ Sabiha Gökçen + LTBY/LTBI Eskişehir için yüksek çözünürlüklü z=13 uydu yamaları (1024x1024)
## - 3 tam 3B havalimanı: LTFJ (İstanbul), LTBY (Hasan Polatkan), LTBI (1. Ana Jet Üssü)
## - GeForce 315M (NVA8, 1 GB VRAM) dostu: ~40k üçgen, sıfır saydam bulut overdraw!

const SEA_LEVEL := 0.0
const MAIN_H := 93.0                 # LTFJ Sabiha Gökçen gerçek rakım (~95 m)
const LTBY_H := 788.0                # Eskişehir Hasan Polatkan gerçek rakım
const LTBI_H := 783.0                # Eskişehir 1. Ana Jet Üssü gerçek rakım
const EARTH_R := 6371000.0
const MAP_DIR := "res://assets/maps/ist_esk"

# Dünya (0, 0) = LTFJ Sabiha Gökçen (40.8986 N, 29.3092 E)
const ORIGIN_LON := 29.3092
const ORIGIN_LAT := 40.8986
const LTFJ_HDG := 60.0               # Pist 06/24 gerçek yön
const LTFJ_RWY_LEN := 3000.0
const LTFJ_RWY_W := 60.0
const LTBY_POS := Vector2(101716.0, 121058.0)
const LTBI_POS := Vector2(106986.0, 123927.0)
const ESK_RWY_LEN := 3000.0
const ESK_RWY_W := 45.0

# Tek kaynak başlangıç noktaları (Menü dropdown + Pause hızlı ışınlanma + R/T/L)
const SPAWNS: Array[Dictionary] = [
	{"label": "LTFJ 06L · PİST",  "type": "rwy", "lon": 29.3092, "lat": 40.8986, "hdg": 60.0,  "back_m": 1250.0, "alt": MAIN_H},
	{"label": "LTFJ · HAVADA",    "type": "air", "lon": 29.3092, "lat": 40.8986, "hdg": 60.0,  "back_m": 2200.0, "agl": 260.0},
	{"label": "BOĞAZ / LTFM",     "type": "air", "lon": 29.0450, "lat": 41.0750, "hdg": 125.0, "back_m": 0.0,    "alt": 850.0},
	{"label": "İZMİT KÖRFEZİ",    "type": "air", "lon": 29.6000, "lat": 40.7450, "hdg": 92.0,  "back_m": 0.0,    "alt": 900.0},
	{"label": "SAPANCA GÖLÜ",     "type": "air", "lon": 30.2200, "lat": 40.7150, "hdg": 128.0, "back_m": 0.0,    "alt": 1200.0},
	{"label": "ULUDAĞ ZİRVE",     "type": "air", "lon": 29.1600, "lat": 40.0700, "hdg": 78.0,  "back_m": 0.0,    "alt": 2950.0},
	{"label": "LTBY 09 · PİST",   "type": "rwy", "lon": 30.5194, "lat": 39.8099, "hdg": 90.0,  "back_m": 1250.0, "alt": LTBY_H},
	{"label": "LTBY 09 · FINAL",  "type": "air", "lon": 30.5194, "lat": 39.8099, "hdg": 90.0,  "back_m": 3600.0, "agl": 240.0, "base_alt": LTBY_H},
	{"label": "LTBI 09 · PİST",   "type": "rwy", "lon": 30.5821, "lat": 39.7841, "hdg": 90.0,  "back_m": 1250.0, "alt": LTBI_H},
	{"label": "LTBI 09 · HAVADA", "type": "air", "lon": 30.5821, "lat": 39.7841, "hdg": 90.0,  "back_m": 3600.0, "agl": 240.0, "base_alt": LTBI_H},
	{"label": "ESKİŞEHİR · HAVADA", "type": "air", "lon": 30.5250, "lat": 39.7767, "hdg": 90.0, "back_m": 0.0, "agl": 600.0, "base_alt": LTBY_H},
]

var _cos0 := 1.0
var _meta: Dictionary = {}
var _lon_w := 28.4766
var _lon_e := 31.2891
var _lat_n := 41.5086
var _lat_s := 39.3683
var _my_n := 0.0
var _my_s := 0.0
var _dw := 0
var _dh := 0
var _dem := PackedFloat32Array()

var gates: Array[Dictionary] = []
var gates_passed := 0
var landmarks: Array[Dictionary] = []
var boats: Array[Node3D] = []
var windsock: Node3D
var env_node: WorldEnvironment
var sun: DirectionalLight3D
var _sea_mat: Material
var _sea_mesh: MeshInstance3D
var _sea_mat_fast: StandardMaterial3D
var _base_lod_high: MeshInstance3D
var _base_lod_low: MeshInstance3D
var _patch_meshes: Array[MeshInstance3D] = []
var _is_high_alt_lod := false
var _warp_lod := 1
var _dem_normal_tex: Texture2D
var _patch_normal_tex: Texture2D
var _cloud_mm: MultiMeshInstance3D
var _quality_tier := 1
var _time_t := 0.0

# Eski API uyumu için
var world_min_x := -70000.0
var world_max_x := 166000.0
var world_min_z := -68000.0
var world_max_z := 170000.0


func _init() -> void:
	_cos0 = cos(deg_to_rad(ORIGIN_LAT))
	_load_dem_and_meta()


func _merc_y(lat_deg: float) -> float:
	return log(tan(PI * 0.25 + deg_to_rad(lat_deg) * 0.5))


func ll_to_xz(lon_deg: float, lat_deg: float) -> Vector2:
	var x := deg_to_rad(lon_deg - ORIGIN_LON) * EARTH_R * _cos0
	var z := -deg_to_rad(lat_deg - ORIGIN_LAT) * EARTH_R
	return Vector2(x, z)


func xz_to_ll(x: float, z: float) -> Vector2:
	var lon := ORIGIN_LON + rad_to_deg(x / (EARTH_R * _cos0))
	var lat := ORIGIN_LAT - rad_to_deg(z / EARTH_R)
	return Vector2(lon, lat)


func xz_to_sat_uv(x: float, z: float) -> Vector2:
	var ll := xz_to_ll(x, z)
	var u := (ll.x - _lon_w) / maxf(_lon_e - _lon_w, 1e-6)
	var v := (_my_n - _merc_y(ll.y)) / maxf(_my_n - _my_s, 1e-6)
	return Vector2(u, v)


func sat_uv_to_xz(u: float, v: float) -> Vector2:
	var lon := lerpf(_lon_w, _lon_e, u)
	var my := lerpf(_my_n, _my_s, v)
	var lat := rad_to_deg(2.0 * atan(exp(my)) - PI * 0.5)
	return ll_to_xz(lon, lat)


func get_patch_uv_rects() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _meta.has("patches"):
		return out
	for p in _meta["patches"]:
		var pname: String = p["name"]
		var pw: float = float(p["lon_w"])
		var pe: float = float(p["lon_e"])
		var pn: float = float(p["lat_n"])
		var ps: float = float(p["lat_s"])
		var u0 := (pw - _lon_w) / maxf(_lon_e - _lon_w, 1e-6)
		var u1 := (pe - _lon_w) / maxf(_lon_e - _lon_w, 1e-6)
		var v0 := (_my_n - _merc_y(pn)) / maxf(_my_n - _my_s, 1e-6)
		var v1 := (_my_n - _merc_y(ps)) / maxf(_my_n - _my_s, 1e-6)
		out.append({
			"name": pname,
			"path": "%s/sat_%s.jpg" % [MAP_DIR, pname],
			"uv_rect": Rect2(u0, v0, u1 - u0, v1 - v0),
		})
	return out


func _load_dem_and_meta() -> void:
	var meta_txt := FileAccess.get_file_as_string(MAP_DIR + "/meta.json")
	if meta_txt != "":
		_meta = JSON.parse_string(meta_txt)
		_lon_w = float(_meta["lon_w"])
		_lon_e = float(_meta["lon_e"])
		_lat_n = float(_meta["lat_n"])
		_lat_s = float(_meta["lat_s"])
	_my_n = _merc_y(_lat_n)
	_my_s = _merc_y(_lat_s)

	var p_nw := ll_to_xz(_lon_w, _lat_n)
	var p_se := ll_to_xz(_lon_e, _lat_s)
	world_min_x = p_nw.x
	world_max_x = p_se.x
	world_min_z = p_nw.y
	world_max_z = p_se.y

	var f := FileAccess.open(MAP_DIR + "/dem_512.bin", FileAccess.READ)
	if f == null:
		push_error("DEM bulunamadi: " + MAP_DIR + "/dem_512.bin")
		return
	_dw = f.get_32()
	_dh = f.get_32()
	var cnt := _dw * _dh
	_dem.resize(cnt)
	for i in cnt:
		var u16 := f.get_16()
		# Signed int16 decode
		var s16 := u16 - 65536 if u16 >= 32768 else u16
		_dem[i] = float(s16)
	f.close()


func _sample_dem_raw(x: float, z: float) -> float:
	if _dem.is_empty():
		return 0.0
	var ll := xz_to_ll(x, z)
	if ll.x < _lon_w or ll.x > _lon_e or ll.y > _lat_n or ll.y < _lat_s:
		return -18.0
	var u := (ll.x - _lon_w) / (_lon_e - _lon_w)
	var v := (_my_n - _merc_y(ll.y)) / (_my_n - _my_s)
	var fx := clampf(u * float(_dw - 1), 0.0, float(_dw - 1) - 0.001)
	var fy := clampf(v * float(_dh - 1), 0.0, float(_dh - 1) - 0.001)
	var i0 := int(fx)
	var j0 := int(fy)
	var tx := fx - float(i0)
	var ty := fy - float(j0)
	var h00 := _dem[j0 * _dw + i0]
	var h10 := _dem[j0 * _dw + i0 + 1]
	var h01 := _dem[(j0 + 1) * _dw + i0]
	var h11 := _dem[(j0 + 1) * _dw + i0 + 1]
	var h0 := lerpf(h00, h10, tx)
	var h1 := lerpf(h01, h11, tx)
	return lerpf(h0, h1, ty)


func _flatten_rect(x: float, z: float, cx: float, cz: float, hdg_deg: float, half_l: float, half_w: float, margin: float, target_h: float, cur_h: float) -> float:
	var dx := x - cx
	var dz := z - cz
	# Dızlı ön eleme
	var max_r := half_l + margin
	if absf(dx) > max_r or absf(dz) > max_r:
		return cur_h
	var r := deg_to_rad(hdg_deg)
	var cr := cos(r)
	var sr := sin(r)
	# Yerel pist ekseni: local_fwd = (sr, -cr), local_right = (cr, sr)
	var lf := absf(dx * sr - dz * cr)
	var lr := absf(dx * cr + dz * sr)
	var d_out := Vector2(maxf(lr - half_w, 0.0), maxf(lf - half_l, 0.0)).length()
	if d_out >= margin:
		return cur_h
	var t := smoothstep(0.0, margin, d_out)
	return lerpf(target_h, cur_h, t)


func _airport_pad_bias(x: float, z: float) -> float:
	# Pist/apron/taksiyolu altındaki arazi meshini kesin olarak aşağı çek -> ASLA yerin altına gömülmez!
	var b := 0.0
	b = _flatten_rect(x, z, 0.0, 0.0, LTFJ_HDG, 2400.0, 1200.0, 1600.0, -14.0, b)
	b = _flatten_rect(x, z, LTBY_POS.x, LTBY_POS.y, 90.0, 2400.0, 1100.0, 1600.0, -14.0, b)
	b = _flatten_rect(x, z, LTBI_POS.x, LTBI_POS.y, 90.0, 2400.0, 1100.0, 1600.0, -14.0, b)
	return b


func height(x: float, z: float) -> float:
	var h := _sample_dem_raw(x, z)
	# Deniz tabanı yumuşatma (su yüzeyi y=0'da parlasın)
	if h < 0.0:
		h = maxf(h, -18.0)
	# 3 gerçek havalimanını düzgün düzleştir (sıfır tümsek, sıfır Z-fighting)
	h = _flatten_rect(x, z, 0.0, 0.0, LTFJ_HDG, 1850.0, 620.0, 950.0, MAIN_H, h)
	h = _flatten_rect(x, z, LTBY_POS.x, LTBY_POS.y, 90.0, 1800.0, 480.0, 900.0, LTBY_H, h)
	h = _flatten_rect(x, z, LTBI_POS.x, LTBI_POS.y, 90.0, 1800.0, 520.0, 900.0, LTBI_H, h)
	return h


func build(quality_tier := 1) -> void:
	_quality_tier = clampi(quality_tier, 0, 2)
	env_node = WorldEnvironment.new()
	env_node.environment = Environment.new()
	add_child(env_node)

	sun = DirectionalLight3D.new()
	sun.shadow_enabled = false
	add_child(sun)

	apply_time_of_day(0, 0)
	_build_normal_maps()
	_build_base_terrain()
	_build_patch_overlays()
	_build_sea()
	_build_airport_ltfj()
	_build_airport_ltby()
	_build_airport_ltbi()
	_populate_clouds()
	_populate_boats()
	_build_course()

	landmarks = [
		{"name": "LTFJ",    "pos": Vector2(0, 0),            "col": Color(0.95, 0.78, 0.22)},
		{"name": "İZMİT",   "pos": Vector2(51000, 15000),    "col": Color(0.28, 0.82, 0.96)},
		{"name": "SAPANCA", "pos": Vector2(80000, 20000),    "col": Color(0.22, 0.86, 0.65)},
		{"name": "BİLECİK", "pos": Vector2(61000, 84000),    "col": Color(0.88, 0.62, 0.34)},
		{"name": "LTBY",    "pos": LTBY_POS,                 "col": Color(0.95, 0.78, 0.22)},
		{"name": "LTBI",    "pos": LTBI_POS,                 "col": Color(0.95, 0.32, 0.28)},
	]


func apply_quality(tier: int) -> void:
	_quality_tier = clampi(tier, 0, 2)
	if _sea_mesh != null:
		_sea_mesh.material_override = _make_sea_material(_quality_tier)
	if _cloud_mm != null and _cloud_mm.multimesh != null:
		var vis_c := 16 if _quality_tier == 0 else (22 if _quality_tier == 1 else 28)
		_cloud_mm.multimesh.visible_instance_count = vis_c


func apply_time_of_day(time_idx: int, weather_idx: int) -> void:
	var e := env_node.environment
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.fog_enabled = true

	match time_idx:
		1:
			sm.sky_top_color = Color(0.16, 0.22, 0.42)
			sm.sky_horizon_color = Color(0.95, 0.56, 0.30)
			sm.ground_horizon_color = Color(0.75, 0.42, 0.28)
			sun.light_color = Color(1.0, 0.72, 0.46)
			sun.light_energy = 1.2
			sun.rotation_degrees = Vector3(-16, -55, 0)
			e.fog_light_color = Color(0.88, 0.56, 0.38)
		2:
			sm.sky_top_color = Color(0.02, 0.03, 0.07)
			sm.sky_horizon_color = Color(0.07, 0.11, 0.18)
			sm.ground_horizon_color = Color(0.05, 0.07, 0.12)
			sun.light_color = Color(0.42, 0.55, 0.78)
			sun.light_energy = 0.42
			sun.rotation_degrees = Vector3(-42, 40, 0)
			e.fog_light_color = Color(0.06, 0.09, 0.15)
		_:
			sm.sky_top_color = Color(0.18, 0.44, 0.80)
			sm.sky_horizon_color = Color(0.72, 0.84, 0.96)
			sm.ground_horizon_color = Color(0.65, 0.78, 0.90)
			sun.light_color = Color(1.0, 0.97, 0.92)
			sun.light_energy = 1.15
			sun.rotation_degrees = Vector3(-48, -32, 0)
			e.fog_light_color = Color(0.72, 0.84, 0.96)

	sky.sky_material = sm
	e.sky = sky
	e.fog_density = 0.00032 if weather_idx == 2 else 0.000085


func _load_tex(path: String) -> Texture2D:
	var res := load(path)
	if res is Texture2D:
		return res as Texture2D
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img != null and not img.is_empty():
		img.generate_mipmaps()
		return ImageTexture.create_from_image(img)
	push_error("Doku yuklenemedi: " + path)
	return null


func get_spawn_info(idx: int) -> Dictionary:
	var i := clampi(idx, 0, SPAWNS.size() - 1)
	var sp: Dictionary = SPAWNS[i]
	var hdg := float(sp["hdg"])
	var yaw_rad := -deg_to_rad(hdg)
	var fwd := Vector3(sin(deg_to_rad(hdg)), 0.0, -cos(deg_to_rad(hdg)))
	var xz := ll_to_xz(float(sp["lon"]), float(sp["lat"]))
	var pos := Vector3(xz.x, 0.0, xz.y) - fwd * float(sp.get("back_m", 0.0))
	var is_rwy := str(sp["type"]) == "rwy"
	if is_rwy:
		pos.y = float(sp["alt"]) + 0.08
	elif sp.has("base_alt"):
		pos.y = float(sp["base_alt"]) + float(sp["agl"])
	elif sp.has("agl"):
		pos.y = maxf(height(pos.x, pos.z), SEA_LEVEL) + float(sp["agl"])
	else:
		pos.y = maxf(float(sp["alt"]), maxf(height(pos.x, pos.z), SEA_LEVEL) + 250.0)
	return {"pos": pos, "yaw_rad": yaw_rad, "airborne": not is_rwy, "label": str(sp["label"])}


func _build_normal_maps() -> void:
	# Önceden pişirilmiş normal haritaları yükle (başlangıç donmasını tamamen kaldırır!)
	var pre_dem := MAP_DIR + "/dem_normal.png"
	if ResourceLoader.exists(pre_dem) or FileAccess.file_exists(pre_dem):
		_dem_normal_tex = _load_tex(pre_dem)
	var pre_patch := MAP_DIR + "/patch_normal.png"
	if ResourceLoader.exists(pre_patch) or FileAccess.file_exists(pre_patch):
		_patch_normal_tex = _load_tex(pre_patch)
	if _dem_normal_tex != null and _patch_normal_tex != null:
		return

	# Yedek: çalışma zamanı üretimi (sadece PNG yoksa)
	if _dem_normal_tex == null and not _dem.is_empty() and _dw > 2 and _dh > 2:
		var img := Image.create(_dw, _dh, false, Image.FORMAT_RGB8)
		var cell_m := 236000.0 / float(_dw)
		var strength := 3.2
		var rng := RandomNumberGenerator.new()
		rng.seed = 1337
		for j in _dh:
			var jm := maxi(j - 1, 0)
			var jp := mini(j + 1, _dh - 1)
			for i in _dw:
				var im := maxi(i - 1, 0)
				var ip := mini(i + 1, _dw - 1)
				var h_l := _dem[j * _dw + im]
				var h_r := _dem[j * _dw + ip]
				var h_u := _dem[jm * _dw + i]
				var h_d := _dem[jp * _dw + i]
				var hc := _dem[j * _dw + i]
				var nx := -(h_r - h_l) / (2.0 * cell_m) * strength
				var nz := -(h_d - h_u) / (2.0 * cell_m) * strength
				if hc > 2.0:
					nx += rng.randf_range(-0.08, 0.08)
					nz += rng.randf_range(-0.08, 0.08)
				var n := Vector3(nx, nz, 1.0).normalized()
				img.set_pixel(i, j, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
		img.generate_mipmaps()
		_dem_normal_tex = ImageTexture.create_from_image(img)

	if _patch_normal_tex == null:
		var pimg := Image.create(128, 128, false, Image.FORMAT_RGB8)
		var prng := RandomNumberGenerator.new()
		prng.seed = 4242
		for y in 128:
			for x in 128:
				var nx := sin(float(x) * 0.35 + cos(float(y) * 0.25)) * 0.08 + prng.randf_range(-0.06, 0.06)
				var nz := cos(float(y) * 0.35 - sin(float(x) * 0.22)) * 0.08 + prng.randf_range(-0.06, 0.06)
				var n := Vector3(nx, nz, 1.0).normalized()
				pimg.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
		pimg.generate_mipmaps()
		_patch_normal_tex = ImageTexture.create_from_image(pimg)


func set_warp_lod(warp_n: int) -> void:
	_warp_lod = maxi(warp_n, 1)
	if _warp_lod >= 8:
		if _sea_mesh != null and _sea_mat_fast != null:
			_sea_mesh.material_override = _sea_mat_fast
		if _cloud_mm != null:
			_cloud_mm.visible = false
		for b in boats:
			if b != null:
				b.visible = false
		for g in gates:
			var n: Node3D = g.get("node")
			if n != null:
				n.visible = false
	elif _warp_lod >= 2:
		if _sea_mesh != null and _sea_mat != null:
			_sea_mesh.material_override = _sea_mat
		if _cloud_mm != null:
			_cloud_mm.visible = true
		for b in boats:
			if b != null:
				b.visible = false
		for g in gates:
			var n: Node3D = g.get("node")
			if n != null:
				n.visible = true
	else:
		if _sea_mesh != null and _sea_mat != null:
			_sea_mesh.material_override = _sea_mat
		if _cloud_mm != null:
			_cloud_mm.visible = true
		for b in boats:
			if b != null:
				b.visible = true
		for g in gates:
			var n: Node3D = g.get("node")
			if n != null:
				n.visible = true


func update_altitude_lod(cam_pos: Vector3, weather_idx: int) -> void:
	# Dinamik irtifa tabanlı çözünürlük (LOD):
	# - Alçakta (<= 2600 m): yüksek çözünürlüklü arazi + yüksek çözünürlüklü havalimanı uydu yamaları
	# - Yüksekte (> 3200 m): düşük poligonlu hafif arazi (tüm 236 km harita kesintisiz görünür!)
	# - Çok yüksekte (> 5500 m): mikro yama dokuları gizlenir (GPU tasarrufu)
	# - Time Warp (>= 2x): zorla hafif arazi & uydu yamaları kapalı!
	var alt_m := maxf(cam_pos.y, 0.0)
	if _warp_lod >= 2:
		_is_high_alt_lod = true
		if _base_lod_high != null:
			_base_lod_high.visible = false
		if _base_lod_low != null:
			_base_lod_low.visible = true
	elif not _is_high_alt_lod and alt_m > 3200.0:
		_is_high_alt_lod = true
		if _base_lod_high != null:
			_base_lod_high.visible = false
		if _base_lod_low != null:
			_base_lod_low.visible = true
	elif _is_high_alt_lod and alt_m < 2600.0:
		_is_high_alt_lod = false
		if _base_lod_high != null:
			_base_lod_high.visible = true
		if _base_lod_low != null:
			_base_lod_low.visible = false

	var show_patches := (alt_m <= 5500.0) and (_warp_lod < 2)
	for pm in _patch_meshes:
		if pm.visible != show_patches:
			pm.visible = show_patches

	# Deniz düzlemi kamerayı takip etsin -> haritanın ucuna gidince deniz ASLA bitmez!
	if _sea_mesh != null:
		_sea_mesh.position.x = roundf(cam_pos.x / 4000.0) * 4000.0
		_sea_mesh.position.z = roundf(cam_pos.z / 4000.0) * 4000.0

	# Sis yoğunluğunu irtifaya göre yumuşat (yüksekte ufuk kesilmez, alçakta doğal atmosfer)
	if env_node != null and env_node.environment != null:
		if weather_idx == 2:
			env_node.environment.fog_density = 0.00032
		else:
			var hi_t := smoothstep(600.0, 14000.0, alt_m)
			env_node.environment.fog_density = lerpf(0.000075, 0.000014, hi_t)


func _build_terrain_patch(x0: float, x1: float, z0: float, z1: float, n: int, tex_path: String, lon_w: float, lon_e: float, lat_n: float, lat_s: float, y_bias: float, normal_tex: Texture2D = null, normal_scale := 1.0) -> MeshInstance3D:
	var my_n := _merc_y(lat_n)
	var my_s := _merc_y(lat_s)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var stride := n + 1
	verts.resize(stride * stride)
	uvs.resize(stride * stride)
	for j in stride:
		var tz := float(j) / float(n)
		var z := lerpf(z0, z1, tz)
		for i in stride:
			var tx := float(i) / float(n)
			var x := lerpf(x0, x1, tx)
			var h := height(x, z) + y_bias + _airport_pad_bias(x, z)
			verts[j * stride + i] = Vector3(x, h, z)
			var ll := xz_to_ll(x, z)
			var u := clampf((ll.x - lon_w) / (lon_e - lon_w), 0.0, 1.0)
			var v := clampf((my_n - _merc_y(ll.y)) / (my_n - my_s), 0.0, 1.0)
			uvs[j * stride + i] = Vector2(u, v)
	for j in n:
		for i in n:
			var a := j * stride + i
			var b := a + 1
			var c := a + stride
			var d := c + 1
			idx.append_array([a, b, c, b, d, c])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var st := SurfaceTool.new()
	st.create_from(m, 0)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	var tex := _load_tex(tex_path)
	if tex != null:
		mat.albedo_texture = tex
	else:
		mat.albedo_color = Color(0.32, 0.42, 0.28)
	if normal_tex != null:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex
		mat.normal_scale = normal_scale
	mat.roughness = 0.94
	mat.metallic = 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	mi.material_override = mat
	mi.extra_cull_margin = 5000.0
	add_child(mi)
	return mi


func _build_base_terrain() -> void:
	var n_hi := 96 if _quality_tier == 0 else (120 if _quality_tier == 1 else 140)
	var n_lo := 52 if _quality_tier == 0 else 64
	_base_lod_high = _build_terrain_patch(
		world_min_x, world_max_x, world_min_z, world_max_z,
		n_hi, MAP_DIR + "/sat_base.jpg",
		_lon_w, _lon_e, _lat_n, _lat_s, -0.55, _dem_normal_tex, 1.85
	)
	_base_lod_low = _build_terrain_patch(
		world_min_x, world_max_x, world_min_z, world_max_z,
		n_lo, MAP_DIR + "/sat_base.jpg",
		_lon_w, _lon_e, _lat_n, _lat_s, -10.0, _dem_normal_tex, 1.45
	)
	_base_lod_low.visible = false
	_is_high_alt_lod = false


func _build_patch_overlays() -> void:
	_patch_meshes.clear()
	if not _meta.has("patches"):
		return
	var pn_seg := 32 if _quality_tier == 0 else (40 if _quality_tier == 1 else 48)
	for p in _meta["patches"]:
		var pname: String = p["name"]
		var pw: float = float(p["lon_w"])
		var pe: float = float(p["lon_e"])
		var pn: float = float(p["lat_n"])
		var ps: float = float(p["lat_s"])
		var nw := ll_to_xz(pw, pn)
		var se := ll_to_xz(pe, ps)
		var pmi := _build_terrain_patch(
			nw.x, se.x, nw.y, se.y,
			pn_seg, "%s/sat_%s.jpg" % [MAP_DIR, pname],
			pw, pe, pn, ps, 0.02, _patch_normal_tex, 0.55
		)
		_patch_meshes.append(pmi)


func _make_sea_material(tier: int) -> Material:
	if tier == 0:
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.03, 0.16, 0.28)
		sm.roughness = 0.28
		sm.metallic = 0.12
		return sm
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
uniform vec3 shallow_col : source_color = vec3(0.05, 0.24, 0.36);
uniform vec3 deep_col : source_color = vec3(0.02, 0.10, 0.20);
void fragment() {
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float wave = sin(wp.x * 0.03 + TIME * 0.9) * 0.5 + 0.5;
	float f = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = mix(deep_col, shallow_col, wave * 0.3 + f * f * 0.7);
	ROUGHNESS = 0.22;
	METALLIC = 0.16;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	return mat


func _build_sea() -> void:
	_sea_mat = _make_sea_material(_quality_tier)
	_sea_mat_fast = StandardMaterial3D.new()
	_sea_mat_fast.albedo_color = Color(0.025, 0.11, 0.21)
	_sea_mat_fast.roughness = 0.45
	_sea_mat_fast.metallic = 0.08
	var pm := PlaneMesh.new()
	pm.size = Vector2(440000.0, 440000.0)
	_sea_mesh = MeshInstance3D.new()
	_sea_mesh.mesh = pm
	_sea_mesh.position.y = SEA_LEVEL - 0.15
	_sea_mesh.extra_cull_margin = 5000.0
	_sea_mesh.material_override = _sea_mat
	add_child(_sea_mesh)


func _add_box_to(parent: Node3D, pos: Vector3, size: Vector3, col: Color, emissive := false, rough := 0.78, metal := 0.05) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	if emissive:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = 2.2
	mi.material_override = m
	mi.position = pos
	parent.add_child(mi)
	return mi


func _add_cyl_to(parent: Node3D, pos: Vector3, r: float, h: float, col: Color, segs := 10) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = segs
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.65
	mi.material_override = m
	mi.position = pos
	parent.add_child(mi)
	return mi


func _batch_boxes(parent: Node3D, items: Array[Transform3D], col: Color, emissive := false, rough := 0.78, metal := 0.05) -> MultiMeshInstance3D:
	if items.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	mm.mesh = bm
	mm.instance_count = items.size()
	for i in items.size():
		mm.set_instance_transform(i, items[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	if emissive:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(minf(col.r * 1.15, 1.0), minf(col.g * 1.15, 1.0), minf(col.b * 1.15, 1.0))
	mmi.material_override = m
	parent.add_child(mmi)
	return mmi


func _bx_xf(pos: Vector3, size: Vector3) -> Transform3D:
	return Transform3D(Basis.IDENTITY.scaled(size), pos)


func _add_runway_strip(root: Node3D, offset: Vector3, rwy_w: float, rwy_len: float, num_a: String, num_b: String) -> void:
	# Asfalt pist + stopway/blast pad (2 draw call)
	_add_box_to(root, offset + Vector3(0, 0.22, 0), Vector3(rwy_w, 0.24, rwy_len), Color(0.14, 0.15, 0.17), false, 0.92, 0.0)
	var stop_items: Array[Transform3D] = []
	for sz in [-1.0, 1.0]:
		stop_items.append(_bx_xf(offset + Vector3(0, 0.18, sz * (rwy_len * 0.5 + 45.0)), Vector3(rwy_w * 0.9, 0.16, 90.0)))
	_batch_boxes(root, stop_items, Color(0.28, 0.29, 0.30))

	# Tüm beyaz boyalar (kenar + orta kesik + piyano + TDZ) -> TEK MultiMesh draw call!
	var paint_items: Array[Transform3D] = []
	for sx in [-1.0, 1.0]:
		paint_items.append(_bx_xf(offset + Vector3(sx * (rwy_w * 0.5 - 2.0), 0.36, 0), Vector3(1.1, 0.03, rwy_len - 18.0)))
	var dashes := int(rwy_len / 56.0)
	for i in range(-dashes / 2, dashes / 2 + 1):
		paint_items.append(_bx_xf(offset + Vector3(0, 0.36, float(i) * 56.0), Vector3(1.2, 0.03, 24.0)))
	var n_keys := 6 if rwy_w >= 55.0 else 4
	for sz in [-1.0, 1.0]:
		for k in n_keys:
			var kx := (float(k) - float(n_keys - 1) * 0.5) * 6.5
			if absf(kx) < 2.0:
				continue
			paint_items.append(_bx_xf(offset + Vector3(kx, 0.36, sz * (rwy_len * 0.5 - 28.0)), Vector3(2.4, 0.03, 30.0)))
		for sx in [-1.0, 1.0]:
			paint_items.append(_bx_xf(offset + Vector3(sx * (rwy_w * 0.24), 0.36, sz * (rwy_len * 0.5 - 300.0)), Vector3(8.5, 0.03, 46.0)))
	_batch_boxes(root, paint_items, Color(0.94, 0.94, 0.92), false, 0.90, 0.0)

	# Pist numaraları (Label3D asfalt üzerinde!)
	var lbl_a := Label3D.new()
	lbl_a.text = num_a
	lbl_a.font_size = 96
	lbl_a.pixel_size = 0.20
	lbl_a.modulate = Color(0.95, 0.95, 0.93)
	lbl_a.rotation_degrees = Vector3(-90, 0, 0)
	lbl_a.position = offset + Vector3(0, 0.40, rwy_len * 0.5 - 110.0)
	root.add_child(lbl_a)

	var lbl_b := Label3D.new()
	lbl_b.text = num_b
	lbl_b.font_size = 96
	lbl_b.pixel_size = 0.20
	lbl_b.modulate = Color(0.95, 0.95, 0.93)
	lbl_b.rotation_degrees = Vector3(-90, 180, 0)
	lbl_b.position = offset + Vector3(0, 0.40, -rwy_len * 0.5 + 110.0)
	root.add_child(lbl_b)

	# Tüm pist ışıkları renk başına MultiMesh -> 120+ yerine sadece 4 draw call!
	var l_white: Array[Transform3D] = []
	var l_amber: Array[Transform3D] = []
	var l_green: Array[Transform3D] = []
	var l_red: Array[Transform3D] = []
	var step_l := 120.0
	var half_n := int(rwy_len * 0.5 / step_l)
	for i in range(-half_n, half_n + 1):
		var lz := float(i) * step_l
		for sx in [-1.0, 1.0]:
			var xf := _bx_xf(offset + Vector3(sx * (rwy_w * 0.5 + 2.4), 0.70, lz), Vector3(0.9, 1.1, 0.9))
			if absf(lz) > rwy_len * 0.34:
				l_amber.append(xf)
			else:
				l_white.append(xf)
	for sz in [-1.0, 1.0]:
		for k in [-2, -1, 0, 1, 2]:
			var xf := _bx_xf(offset + Vector3(float(k) * 8.0, 0.65, sz * (rwy_len * 0.5 + 2.0)), Vector3(1.1, 0.9, 1.1))
			if sz > 0.0:
				l_green.append(xf)
			else:
				l_red.append(xf)
		for pk in 4:
			var pxf := _bx_xf(offset + Vector3(-(rwy_w * 0.5 + 12.0 + float(pk) * 5.0), 0.75, sz * (rwy_len * 0.5 - 280.0)), Vector3(1.4, 0.9, 1.4))
			if pk < 2:
				l_red.append(pxf)
			else:
				l_white.append(pxf)
		for ak in 5:
			l_amber.append(_bx_xf(offset + Vector3(0, 0.9, sz * (rwy_len * 0.5 + 110.0 + float(ak) * 75.0)), Vector3(16.0 if ak == 2 else 6.0, 0.7, 1.4)))
	_batch_boxes(root, l_white, Color(0.96, 0.98, 1.0), true)
	_batch_boxes(root, l_amber, Color(1.0, 0.82, 0.30), true)
	_batch_boxes(root, l_green, Color(0.20, 1.0, 0.44), true)
	_batch_boxes(root, l_red, Color(1.0, 0.22, 0.18), true)


func _add_tower(root: Node3D, pos: Vector3, h: float, glass_col: Color) -> void:
	_add_box_to(root, pos + Vector3(0, h * 0.5, 0), Vector3(11.0, h, 11.0), Color(0.84, 0.85, 0.83))
	_add_box_to(root, pos + Vector3(0, h + 3.0, 0), Vector3(17.0, 5.5, 17.0), glass_col, true, 0.25, 0.5)
	_add_box_to(root, pos + Vector3(0, h + 6.4, 0), Vector3(18.5, 1.4, 18.5), Color(0.20, 0.23, 0.27))
	_add_box_to(root, pos + Vector3(0, h + 11.5, 0), Vector3(0.8, 9.5, 0.8), Color(0.95, 0.20, 0.16), true)


func _add_windsock(root: Node3D, pos: Vector3) -> MeshInstance3D:
	_add_box_to(root, pos + Vector3(0, 5.0, 0), Vector3(0.4, 10.0, 0.4), Color(0.88, 0.88, 0.88))
	return _add_box_to(root, pos + Vector3(0, 9.8, 0), Vector3(1.1, 1.1, 4.2), Color(0.98, 0.36, 0.10))


func _build_airport_ltfj() -> void:
	# LTFJ Sabiha Gökçen Uluslararası Havalimanı (İstanbul)
	var root := Node3D.new()
	root.name = "LTFJ_SabihaGokcen"
	root.position = Vector3(0.0, MAIN_H, 0.0)
	root.rotation_degrees = Vector3(0.0, -LTFJ_HDG, 0.0)
	add_child(root)

	# Ana pist 06L/24R + sağlam beton taban platformu (arazinin altına ASLA gömülmez!)
	_add_box_to(root, Vector3(0.0, -9.0, 0.0), Vector3(1350.0, 18.08, 3600.0), Color(0.24, 0.28, 0.22), false, 0.96, 0.0)
	_add_runway_strip(root, Vector3.ZERO, LTFJ_RWY_W, LTFJ_RWY_LEN, "06L", "24R")
	_add_box_to(root, Vector3(-165.0, 0.18, 0.0), Vector3(32.0, 0.18, 2860.0), Color(0.19, 0.20, 0.22))
	for tz in [-1320.0, -680.0, 0.0, 680.0, 1320.0]:
		_add_box_to(root, Vector3(-92.0, 0.18, tz), Vector3(135.0, 0.18, 28.0), Color(0.19, 0.20, 0.22))
	_add_box_to(root, Vector3(-340.0, 0.18, 0.0), Vector3(320.0, 0.18, 1280.0), Color(0.32, 0.33, 0.35))

	# Dev Uluslararası Terminal + 6 körük (jetway)
	_add_box_to(root, Vector3(-520.0, 14.0, 0.0), Vector3(95.0, 28.0, 560.0), Color(0.76, 0.80, 0.84), false, 0.55, 0.25)
	_add_box_to(root, Vector3(-470.0, 12.0, 0.0), Vector3(4.0, 18.0, 540.0), Color(0.12, 0.30, 0.46), false, 0.20, 0.65)
	_add_box_to(root, Vector3(-520.0, 29.5, 0.0), Vector3(110.0, 3.2, 580.0), Color(0.22, 0.28, 0.36))
	for jz in [-220.0, -135.0, -50.0, 50.0, 135.0, 220.0]:
		_add_box_to(root, Vector3(-442.0, 8.5, jz), Vector3(62.0, 5.2, 7.0), Color(0.68, 0.72, 0.76))

	# Kontrol kulesi + 3 bakım hangarı + yakıt çiftliği + rüzgar tulumu
	_add_tower(root, Vector3(-380.0, 0.0, -440.0), 56.0, Color(0.18, 0.44, 0.62))
	for hz in [420.0, 535.0, 650.0]:
		_add_box_to(root, Vector3(-460.0, 11.0, hz), Vector3(72.0, 22.0, 88.0), Color(0.78, 0.79, 0.80))
		_add_box_to(root, Vector3(-460.0, 22.6, hz), Vector3(76.0, 2.0, 92.0), Color(0.16, 0.24, 0.34))
	for tx in [-550.0, -585.0]:
		for tz in [380.0, 420.0]:
			_add_cyl_to(root, Vector3(tx, 9.0, tz), 12.0, 18.0, Color(0.88, 0.88, 0.86), 10)
	windsock = _add_windsock(root, Vector3(55.0, 0.0, 1180.0))

	# Güneydeki yeni paralel pist 06R/24L (görsel bütünlük)
	_add_runway_strip(root, Vector3(440.0, 0.0, -140.0), 60.0, 3200.0, "06R", "24L")


func _build_airport_ltby() -> void:
	# LTBY Hasan Polatkan / Anadolu Üniversitesi Havalimanı (Eskişehir)
	var root := Node3D.new()
	root.name = "LTBY_EskisehirAnadolu"
	root.position = Vector3(LTBY_POS.x, LTBY_H, LTBY_POS.y)
	root.rotation_degrees = Vector3(0.0, -90.0, 0.0)
	add_child(root)

	_add_box_to(root, Vector3(-120.0, -9.0, 0.0), Vector3(950.0, 18.08, 3500.0), Color(0.30, 0.31, 0.25), false, 0.96, 0.0)
	_add_runway_strip(root, Vector3.ZERO, ESK_RWY_W, ESK_RWY_LEN, "09", "27")
	_add_box_to(root, Vector3(-135.0, 0.18, 0.0), Vector3(24.0, 0.18, 2800.0), Color(0.19, 0.20, 0.22))
	for tz in [-1320.0, 0.0, 1320.0]:
		_add_box_to(root, Vector3(-75.0, 0.18, tz), Vector3(110.0, 0.18, 24.0), Color(0.19, 0.20, 0.22))
	_add_box_to(root, Vector3(-230.0, 0.18, 80.0), Vector3(165.0, 0.18, 420.0), Color(0.32, 0.33, 0.35))
	# Modern terminal + cam cephe + kule + 2 hangar
	_add_box_to(root, Vector3(-340.0, 9.5, 80.0), Vector3(54.0, 19.0, 180.0), Color(0.82, 0.84, 0.86))
	_add_box_to(root, Vector3(-312.0, 8.0, 80.0), Vector3(3.0, 13.0, 165.0), Color(0.14, 0.34, 0.50), false, 0.22, 0.6)
	_add_tower(root, Vector3(-265.0, 0.0, -180.0), 34.0, Color(0.18, 0.44, 0.62))
	for hz in [360.0, 445.0]:
		_add_box_to(root, Vector3(-315.0, 8.5, hz), Vector3(54.0, 17.0, 62.0), Color(0.74, 0.76, 0.78))
		_add_box_to(root, Vector3(-315.0, 17.5, hz), Vector3(57.0, 1.5, 65.0), Color(0.20, 0.32, 0.44))
	_add_windsock(root, Vector3(48.0, 0.0, 1180.0))


func _build_airport_ltbi() -> void:
	# LTBI Eskişehir 1. Ana Jet Üssü (askeri jet pisti + HAS sığınaklar!)
	var root := Node3D.new()
	root.name = "LTBI_1AnaJetUssu"
	root.position = Vector3(LTBI_POS.x, LTBI_H, LTBI_POS.y)
	root.rotation_degrees = Vector3(0.0, -90.0, 0.0)
	add_child(root)

	_add_box_to(root, Vector3(120.0, -9.0, 0.0), Vector3(950.0, 18.08, 3500.0), Color(0.30, 0.31, 0.25), false, 0.96, 0.0)
	_add_runway_strip(root, Vector3.ZERO, ESK_RWY_W, ESK_RWY_LEN, "09", "27")
	_add_box_to(root, Vector3(145.0, 0.18, 0.0), Vector3(26.0, 0.18, 2860.0), Color(0.19, 0.20, 0.22))
	for tz in [-1320.0, -520.0, 520.0, 1320.0]:
		_add_box_to(root, Vector3(80.0, 0.18, tz), Vector3(120.0, 0.18, 24.0), Color(0.19, 0.20, 0.22))
	_add_box_to(root, Vector3(250.0, 0.18, -120.0), Vector3(180.0, 0.18, 520.0), Color(0.30, 0.31, 0.32))
	# Askeri kule + filo hangarı + 6 beton jet sığınağı (HAS)
	_add_tower(root, Vector3(240.0, 0.0, 240.0), 32.0, Color(0.92, 0.62, 0.18))
	_add_box_to(root, Vector3(345.0, 9.5, -140.0), Vector3(58.0, 19.0, 120.0), Color(0.46, 0.49, 0.44))
	for k in 6:
		var sx := 320.0 + float(k % 2) * 58.0
		var sz := -780.0 + float(k / 2) * 86.0
		_add_box_to(root, Vector3(sx, 5.2, sz), Vector3(34.0, 10.4, 24.0), Color(0.42, 0.45, 0.38))
		_add_box_to(root, Vector3(sx, 10.8, sz), Vector3(30.0, 2.2, 20.0), Color(0.34, 0.37, 0.31))
	_add_windsock(root, Vector3(-48.0, 0.0, 1180.0))


func _populate_clouds() -> void:
	# 28 opak unshaded yüksek bulut (sıfır transparent overdraw -> GeForce 315M dostu!)
	var rng := RandomNumberGenerator.new()
	rng.seed = 314
	var cm := MultiMesh.new()
	cm.transform_format = MultiMesh.TRANSFORM_3D
	var bx := BoxMesh.new()
	bx.size = Vector3(1.0, 1.0, 1.0)
	cm.mesh = bx
	cm.instance_count = 28
	for i in 28:
		var t := float(i) / 27.0
		var cx := lerpf(-12000.0, 118000.0, t) + rng.randf_range(-24000.0, 24000.0)
		var cz := lerpf(-12000.0, 132000.0, t) + rng.randf_range(-24000.0, 24000.0)
		var cy := rng.randf_range(1600.0, 3800.0)
		var b := Basis.IDENTITY.scaled(Vector3(rng.randf_range(900, 2400), rng.randf_range(70, 140), rng.randf_range(700, 1800)))
		cm.set_instance_transform(i, Transform3D(b, Vector3(cx, cy, cz)))
	var cmi := MultiMeshInstance3D.new()
	cmi.multimesh = cm
	var cmat := StandardMaterial3D.new()
	cmat.albedo_color = Color(0.93, 0.95, 0.98)
	cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmi.material_override = cmat
	cm.visible_instance_count = 16 if _quality_tier == 0 else (22 if _quality_tier == 1 else 28)
	_cloud_mm = cmi
	add_child(cmi)


func _populate_boats() -> void:
	# Marmara / İzmit Körfezi / Tuzla kıyısında 6 gemi
	for ll in [
		Vector2(29.22, 40.82), Vector2(29.36, 40.76), Vector2(29.55, 40.74),
		Vector2(29.78, 40.73), Vector2(29.10, 40.85), Vector2(29.02, 40.96),
	]:
		var xz := ll_to_xz(ll.x, ll.y)
		var boat := Node3D.new()
		boat.position = Vector3(xz.x, 1.2, xz.y)
		add_child(boat)
		_add_box_to(boat, Vector3.ZERO, Vector3(14.0, 4.5, 58.0), Color(0.74, 0.22, 0.18))
		_add_box_to(boat, Vector3(0, 5.2, 12.0), Vector3(10.5, 6.5, 16.0), Color(0.92, 0.93, 0.94))
		boat.rotation.y = randf() * TAU
		boats.append(boat)


func _build_course() -> void:
	# LTFJ Sabiha Gökçen -> İzmit Körfezi -> Sapanca -> Sakarya -> Bilecik -> LTBY Eskişehir (10 halka)
	var pts := [
		[29.34, 40.91, 220.0, 60.0],   # Kalkış tırmanış
		[29.44, 40.84, 520.0, 130.0],  # Tuzla / Gebze
		[29.62, 40.74, 780.0, 100.0],  # İzmit Körfezi
		[29.88, 40.73, 950.0, 95.0],   # İzmit
		[30.22, 40.71, 1050.0, 100.0], # Sapanca Gölü
		[30.38, 40.56, 1150.0, 160.0], # Sakarya Vadisi
		[30.18, 40.32, 1250.0, 165.0], # Osmaneli
		[30.06, 40.12, 1250.0, 145.0], # Bilecik
		[30.30, 39.92, 850.0, 120.0],  # İnönü / Eskişehir yaklaşma
		[30.46, 39.81, 240.0, 90.0],   # LTBY Eskişehir 09 Final!
	]
	for item in pts:
		var p2 := ll_to_xz(float(item[0]), float(item[1]))
		var gh := maxf(height(p2.x, p2.y), SEA_LEVEL)
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 48.0
		tm.outer_radius = 52.0
		tm.rings = 16
		tm.ring_segments = 6
		ring.mesh = tm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.92, 0.76, 0.22)
		mat.emission_enabled = true
		mat.emission = Color(0.92, 0.76, 0.22)
		mat.emission_energy_multiplier = 0.9
		ring.material_override = mat
		ring.rotation_degrees = Vector3(90, float(item[3]), 0)
		var wpos := Vector3(p2.x, gh + float(item[2]), p2.y)
		ring.position = wpos
		add_child(ring)
		gates.append({"pos": wpos, "r": 58.0, "passed": false, "mat": mat, "node": ring})


func reset_gates() -> void:
	gates_passed = 0
	for g in gates:
		g["passed"] = false
		var m: StandardMaterial3D = g["mat"]
		m.albedo_color = Color(0.92, 0.76, 0.22)
		m.emission = Color(0.92, 0.76, 0.22)


func update_props(dt: float, wind: Vector3, aircraft_pos: Vector3) -> bool:
	_time_t += dt
	if _sea_mesh != null:
		_sea_mesh.position = Vector3(aircraft_pos.x, SEA_LEVEL - 0.15, aircraft_pos.z)
	for i in boats.size():
		boats[i].position.y = 1.2 + sin(_time_t * 0.9 + i * 1.7) * 0.4
	if windsock != null and wind.length() > 0.2:
		windsock.rotation.y = atan2(wind.x, wind.z)
	var newly_passed := false
	for g in gates:
		if g["passed"]:
			continue
		if aircraft_pos.distance_to(g["pos"]) < float(g["r"]):
			g["passed"] = true
			gates_passed += 1
			var m: StandardMaterial3D = g["mat"]
			m.albedo_color = Color(0.22, 0.90, 0.48)
			m.emission = Color(0.22, 0.90, 0.48)
			newly_passed = true
	return newly_passed
