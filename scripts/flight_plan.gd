class_name FlightPlan
extends RefCounted
## SkylineSim Uçuş Planı (Flight Plan) ve breadcrumb iz motoru.
## Waypoint ekleme/silme, 4 hazır rota, otomatik waypoint geçişi, NM/km/bearing/ETE hesabı.

const CAPTURE_RADIUS_M := 1500.0
const TRAIL_STEP_M := 250.0
const MAX_TRAIL_PTS := 300
const M_TO_NM := 1.0 / 1852.0
const M_TO_FT := 3.28084

var waypoints: Array[Dictionary] = []
var active_idx := 0
var trail: PackedVector2Array = PackedVector2Array()
var route_name := "BOŞ ROTA"
var _last_trail_pos := Vector2(1e12, 1e12)


func clear() -> void:
	waypoints.clear()
	active_idx = 0
	route_name = "BOŞ ROTA"


func reset_progress() -> void:
	active_idx = 0
	for wp in waypoints:
		wp["passed"] = false


func clear_trail() -> void:
	trail.clear()
	_last_trail_pos = Vector2(1e12, 1e12)


func undo() -> void:
	if waypoints.is_empty():
		return
	waypoints.pop_back()
	active_idx = mini(active_idx, maxi(waypoints.size() - 1, 0))
	if waypoints.is_empty():
		route_name = "BOŞ ROTA"


func remove_waypoint(idx: int) -> void:
	if idx < 0 or idx >= waypoints.size():
		return
	waypoints.remove_at(idx)
	active_idx = mini(active_idx, maxi(waypoints.size() - 1, 0))
	if waypoints.is_empty():
		route_name = "BOŞ ROTA"


func set_waypoint_alt_ft(idx: int, alt_ft: float) -> void:
	if idx < 0 or idx >= waypoints.size():
		return
	waypoints[idx]["alt_m"] = clampf(alt_ft, 100.0, 50000.0) / M_TO_FT


func add_vfr_final(world: WorldBuilder, rwy: Dictionary) -> void:
	if world == null:
		return
	var rwy_c := world.ll_to_xz(float(rwy["lon"]), float(rwy["lat"]))
	var hdg_r := deg_to_rad(float(rwy["hdg"]))
	var fwd := Vector2(sin(hdg_r), -cos(hdg_r))
	var thr := rwy_c - fwd * float(rwy.get("thr_back_m", 1480.0))
	var elev_m := float(rwy.get("elev_m", 93.0))
	var base_id := str(rwy.get("id", "RWY"))
	# 3 NM final fix at ~1000 ft AGL (3 deg glideslope ~950 ft) + threshold
	var final_p := thr - fwd * 5556.0
	add_waypoint_xz(world, final_p.x, final_p.y, "%s FIN" % base_id.split(" ")[0], elev_m + 305.0)
	add_waypoint_xz(world, thr.x, thr.y, base_id, elev_m + 15.0)
	if route_name == "BOŞ ROTA" or route_name == "ÖZEL ROTA":
		route_name = "VFR → %s" % base_id


func set_direct_approach(world: WorldBuilder, rwy: Dictionary) -> void:
	if world == null:
		return
	clear()
	var rwy_c := world.ll_to_xz(float(rwy["lon"]), float(rwy["lat"]))
	var hdg_r := deg_to_rad(float(rwy["hdg"]))
	var fwd := Vector2(sin(hdg_r), -cos(hdg_r))
	var thr := rwy_c - fwd * float(rwy.get("thr_back_m", 1480.0))
	var elev_m := float(rwy.get("elev_m", 93.0))
	var base_id := str(rwy.get("id", "RWY"))
	var apt_code := base_id.split(" ")[0]
	var app_6nm := thr - fwd * 11112.0
	var app_3nm := thr - fwd * 5556.0
	add_waypoint_xz(world, app_6nm.x, app_6nm.y, "%s 6NM" % apt_code, elev_m + 580.0)
	add_waypoint_xz(world, app_3nm.x, app_3nm.y, "%s 3NM" % apt_code, elev_m + 305.0)
	add_waypoint_xz(world, thr.x, thr.y, base_id, elev_m + 15.0)
	route_name = "İNİŞ → %s" % base_id


func add_waypoint_xz(world: WorldBuilder, x: float, z: float, custom_name := "", alt_m := -1.0) -> void:
	var ll := world.xz_to_ll(x, z) if world != null else Vector2.ZERO
	var gh := maxf(world.height(x, z), WorldBuilder.SEA_LEVEL) if world != null else 0.0
	var target_alt := alt_m if alt_m >= 0.0 else (gh + 900.0)
	var nm := custom_name if custom_name != "" else ("WP%d" % (waypoints.size() + 1))
	waypoints.append({
		"name": nm,
		"pos": Vector2(x, z),
		"lon": ll.x,
		"lat": ll.y,
		"alt_m": target_alt,
		"passed": false,
	})
	if route_name == "BOŞ ROTA":
		route_name = "ÖZEL ROTA"


func add_waypoint_ll(world: WorldBuilder, lon: float, lat: float, custom_name := "", alt_m := -1.0) -> void:
	if world == null:
		return
	var xz := world.ll_to_xz(lon, lat)
	add_waypoint_xz(world, xz.x, xz.y, custom_name, alt_m)


func load_preset(world: WorldBuilder, preset_id: String) -> void:
	clear()
	if world == null:
		return
	match preset_id:
		"direct":
			route_name = "LTFJ → LTBY DİREKT"
			add_waypoint_ll(world, 29.3092, 40.8986, "LTFJ", 250.0)
			add_waypoint_ll(world, 30.5194, 39.8099, "LTBY", 1050.0)
		"bosphorus":
			route_name = "BOĞAZ & MARMARA TURU"
			add_waypoint_ll(world, 29.3092, 40.8986, "LTFJ", 350.0)
			add_waypoint_ll(world, 29.1200, 40.9800, "KADIKÖY", 750.0)
			add_waypoint_ll(world, 29.0450, 41.0750, "BOĞAZ", 850.0)
			add_waypoint_ll(world, 28.9800, 40.9000, "ADALAR", 700.0)
			add_waypoint_ll(world, 29.3092, 40.8986, "LTFJ", 250.0)
		"uludag":
			route_name = "LTFJ → ULUDAĞ → LTBY"
			add_waypoint_ll(world, 29.3092, 40.8986, "LTFJ", 400.0)
			add_waypoint_ll(world, 29.3800, 40.6200, "YALOVA", 1100.0)
			add_waypoint_ll(world, 29.1600, 40.0700, "ULUDAĞ", 3100.0)
			add_waypoint_ll(world, 29.8500, 39.9600, "İNEGÖL", 1600.0)
			add_waypoint_ll(world, 30.5194, 39.8099, "LTBY", 1050.0)
		_: # "ist_esk"
			route_name = "İST → ESK KORİDORU"
			add_waypoint_ll(world, 29.3092, 40.8986, "LTFJ", 350.0)
			add_waypoint_ll(world, 29.6200, 40.7400, "İZMİT KRF", 900.0)
			add_waypoint_ll(world, 30.2200, 40.7100, "SAPANCA", 1150.0)
			add_waypoint_ll(world, 30.0600, 40.1200, "BİLECİK", 1350.0)
			add_waypoint_ll(world, 30.5194, 39.8099, "LTBY", 1050.0)


func sample_trail(aircraft_pos: Vector3) -> void:
	var p2 := Vector2(aircraft_pos.x, aircraft_pos.z)
	if p2.distance_to(_last_trail_pos) >= TRAIL_STEP_M:
		trail.append(p2)
		_last_trail_pos = p2
		if trail.size() > MAX_TRAIL_PTS:
			trail.remove_at(0)


func update_progress(aircraft_pos: Vector3, ground_speed_mps := 0.0, heading_deg := -1.0) -> bool:
	sample_trail(aircraft_pos)
	if waypoints.is_empty() or active_idx >= waypoints.size():
		return false
	var wp: Dictionary = waypoints[active_idx]
	if bool(wp["passed"]):
		return false
	var p2 := Vector2(aircraft_pos.x, aircraft_pos.z)
	var w2: Vector2 = wp["pos"]
	var d_m := p2.distance_to(w2)
	var cap_r := maxf(CAPTURE_RADIUS_M, ground_speed_mps * 14.0)
	var advance := (d_m <= cap_r)
	if not advance and active_idx + 1 < waypoints.size():
		# 1) Bacak boyunca abeam (hizadan geçip uzaklaşma) kontrolü
		if active_idx > 0:
			var from_wp: Vector2 = waypoints[active_idx - 1]["pos"]
			var leg := w2 - from_wp
			if leg.length() > 50.0:
				var leg_dir := leg.normalized()
				if (p2 - w2).dot(leg_dir) > 0.0 and d_m < maxf(cap_r * 2.5, 6000.0):
					advance = true
		# 2) Minimum dönüş dairesi içinde kalan (ulaşılamaz) WP otomatik atlama (ör. X-15 @ 500 kt!)
		if not advance and heading_deg >= 0.0 and ground_speed_mps > 30.0:
			var r_turn := (ground_speed_mps * ground_speed_mps) / (9.81 * tan(deg_to_rad(30.0)))
			var hr := deg_to_rad(heading_deg)
			var fwd := Vector2(sin(hr), -cos(hr))
			var rt := Vector2(-fwd.y, fwd.x)
			var c_r := p2 + rt * r_turn
			var c_l := p2 - rt * r_turn
			if (w2.distance_to(c_r) < r_turn * 0.96 or w2.distance_to(c_l) < r_turn * 0.96) and d_m < r_turn * 1.8:
				advance = true
	if advance:
		wp["passed"] = true
		if active_idx + 1 < waypoints.size():
			active_idx += 1
		return true
	return false


func get_total_distance_nm() -> float:
	if waypoints.size() < 2:
		return 0.0
	var d_m := 0.0
	for i in range(waypoints.size() - 1):
		d_m += (waypoints[i]["pos"] as Vector2).distance_to(waypoints[i + 1]["pos"] as Vector2)
	return d_m * M_TO_NM


func get_nav_info(aircraft_pos: Vector3, ground_speed_mps: float) -> Dictionary:
	if waypoints.is_empty() or active_idx >= waypoints.size():
		return {"has_wp": false}
	var wp: Dictionary = waypoints[active_idx]
	if bool(wp["passed"]):
		return {"has_wp": false}
	var p2 := Vector2(aircraft_pos.x, aircraft_pos.z)
	var w2: Vector2 = wp["pos"]
	var rel := w2 - p2
	var d_m := rel.length()
	var brg := fposmod(rad_to_deg(atan2(rel.x, -rel.y)), 360.0)
	var rem_m := d_m
	for i in range(active_idx, waypoints.size() - 1):
		rem_m += (waypoints[i]["pos"] as Vector2).distance_to(waypoints[i + 1]["pos"] as Vector2)
	var gs := maxf(ground_speed_mps, 1.0)
	var ete_s := d_m / gs if ground_speed_mps > 5.0 else -1.0
	return {
		"has_wp": true,
		"idx": active_idx,
		"count": waypoints.size(),
		"name": str(wp["name"]),
		"dist_m": d_m,
		"dist_km": d_m / 1000.0,
		"dist_nm": d_m * M_TO_NM,
		"brg_deg": brg,
		"alt_ft": float(wp["alt_m"]) * M_TO_FT,
		"ete_s": ete_s,
		"total_rem_nm": rem_m * M_TO_NM,
		"wp_pos_3d": Vector3(w2.x, float(wp["alt_m"]), w2.y),
	}
