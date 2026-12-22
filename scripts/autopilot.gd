class_name Autopilot
extends RefCounted
## Kademeli (Cascaded) PID Otopilot — JSBSim 1.3.3 & PFM 240Hz uyumlu saf GDScript.
## Modlar:
##   - Master  : AP, FD (Flight Director), A/T (Autothrottle)
##   - Yatay   : ROL (kanat düz), HDG (yön), LNAV (GPS/FlightPlan XTE), LOC (ILS merkez)
##   - Dikey   : PIT (eğim), ALT (yumuşak ALTS yakalama), VS, FLCH (hız ile tırmanış/alçalış), VNAV, GS (3° süzülüş)
## Korumalar : anti-windup, bumpless transfer, uçak bazlı bank limiti & kazanç ölçekleme,
##             stall/Vne zarf koruması, pilot lövye override disconnect.

enum LatMode { ROL, HDG, LNAV, LOC }
enum VertMode { PIT, ALT, VS, FLCH, VNAV, GS, FLARE, ROLLOUT }

const M_TO_FT := 3.28084
const FT_TO_M := 0.3048
const MPS_TO_FPM := 196.8504
const FPM_TO_MPS := 1.0 / 196.8504
const M_TO_NM := 1.0 / 1852.0

# ILS Pist veritabanı (WorldBuilder ile birebir aynı koordinatlar + ters yönler!)
const ILS_RUNWAYS: Array[Dictionary] = [
	{"id": "LTFJ 06L", "airport": "LTFJ", "airport_name": "Sabiha Gökçen",    "rwy": "06L", "lon": 29.3092, "lat": 40.8986, "hdg": 60.0,  "thr_back_m": 1480.0, "elev_m": 93.0,  "gs_deg": 3.0},
	{"id": "LTFJ 24R", "airport": "LTFJ", "airport_name": "Sabiha Gökçen",    "rwy": "24R", "lon": 29.3092, "lat": 40.8986, "hdg": 240.0, "thr_back_m": 1480.0, "elev_m": 93.0,  "gs_deg": 3.0},
	{"id": "LTBY 09",  "airport": "LTBY", "airport_name": "Hasan Polatkan",   "rwy": "09",  "lon": 30.5194, "lat": 39.8099, "hdg": 90.0,  "thr_back_m": 1480.0, "elev_m": 788.0, "gs_deg": 3.0},
	{"id": "LTBY 27",  "airport": "LTBY", "airport_name": "Hasan Polatkan",   "rwy": "27",  "lon": 30.5194, "lat": 39.8099, "hdg": 270.0, "thr_back_m": 1480.0, "elev_m": 788.0, "gs_deg": 3.0},
	{"id": "LTBI 09",  "airport": "LTBI", "airport_name": "1. Ana Jet Üssü",  "rwy": "09",  "lon": 30.5821, "lat": 39.7841, "hdg": 90.0,  "thr_back_m": 1480.0, "elev_m": 783.0, "gs_deg": 3.0},
	{"id": "LTBI 27",  "airport": "LTBI", "airport_name": "1. Ana Jet Üssü",  "rwy": "27",  "lon": 30.5821, "lat": 39.7841, "hdg": 270.0, "thr_back_m": 1480.0, "elev_m": 783.0, "gs_deg": 3.0},
]

signal disconnected(reason: String)
signal mode_changed(fma_sig: String)
signal autoland_needs_runway()

var engaged := false
var fd_on := false
var at_on := false
var apr_armed := false

var lat_mode := LatMode.ROL
var vert_mode := VertMode.ALT
var alt_armed := false
var ils_idx := 0
var ils_user_selected := false

# Hedefler (MCP pencereleri)
var target_hdg_deg := 60.0
var target_alt_ft := 3000.0
var target_vs_fpm := 0.0
var target_ias_kt := 180.0
var target_pitch_deg := 0.0

# Flight Director komutları (derece — HUD'da çizilir!)
var fd_bank_cmd_deg := 0.0
var fd_pitch_cmd_deg := 0.0

# FMA durum metinleri & 5sn capture yanıp sönme
var last_flash_t := 0.0
var disconnect_warn_t := 0.0
var disconnect_reason := ""
var active_xte_m := 0.0
var active_loc_dots := 0.0
var active_gs_dots := 0.0
var flch_climbing := true

# İç PID integratörleri (anti-windup korumalı)
var _i_pitch := 0.0
var _i_roll := 0.0
var _i_spd := 0.0
var _prev_alt_err := 0.0
var _prev_hdg := 0.0
var _last_sig := ""
var _spec_bank_lim := 25.0
var _prev_out_p := 0.0
var _prev_out_r := 0.0
var _retard_latched := false
var _pre_final_ias_kt := -1.0
var _aoa_filt := 2.0


## Genel Autoland hız profili (a = landing/final approach hızı):
##  - Final approach'a (6NM FAF) > 3 NM varsa (>5556 m): hızlı uç (max(cruise_kt, 1.5a), Vne*0.88 tavanlı)
##  - Final approach'a 0..3 NM varsa (<=5556 m): maks 1.5a; yavaş girerse a'ya eşitle (histerezis için latch'li!)
##  - Final approach içinde (6NM geçildi, veya LOC/GS/FLARE aktif): tam iniş hızı a
func _compute_dist_to_faf(fm: JSBSimClient, plan: FlightPlan, real_dist_thr_m: float) -> float:
	if plan != null and not plan.waypoints.is_empty():
		var faf_idx := -1
		for i in range(plan.active_idx, plan.waypoints.size()):
			if bool(plan.waypoints[i].get("passed", false)):
				continue
			if str(plan.waypoints[i].get("name", "")).contains("6NM"):
				faf_idx = i
				break
		if faf_idx >= 0:
			var p_cur := Vector2(fm.pos.x, fm.pos.z)
			var total := p_cur.distance_to(plan.waypoints[faf_idx]["pos"]) if faf_idx == plan.active_idx else 0.0
			if faf_idx > plan.active_idx:
				total = p_cur.distance_to(plan.waypoints[plan.active_idx]["pos"])
				for j in range(plan.active_idx, faf_idx):
					total += (plan.waypoints[j + 1]["pos"] as Vector2).distance_to(plan.waypoints[j]["pos"])
			return total
	return maxf(real_dist_thr_m - 11112.0, 0.0)


func _autoland_target_ias(spec: Dictionary, cur_ias_kt: float, dist_to_faf_m: float, on_final: bool) -> float:
	var a_kt := get_vapp_kt(spec)
	var vne_kt := maxf(float(spec.get("vne_kt", 420.0)), 180.0)
	var pre_max_kt := clampf(a_kt * 1.5, a_kt, vne_kt * 0.88)
	var cruise_kt := float(spec.get("cruise_kt", pre_max_kt))
	var fast_kt := clampf(maxf(cruise_kt, pre_max_kt), a_kt, vne_kt * 0.88)
	if on_final or dist_to_faf_m <= 0.0:
		_pre_final_ias_kt = -1.0
		return round(a_kt)
	if dist_to_faf_m <= 5556.0:
		if _pre_final_ias_kt < 0.0:
			_pre_final_ias_kt = round(a_kt) if cur_ias_kt < pre_max_kt else round(pre_max_kt)
		return _pre_final_ias_kt
	_pre_final_ias_kt = -1.0
	return round(fast_kt)


func update_autoland_speed(fm: JSBSimClient, world: WorldBuilder, plan: FlightPlan = null) -> void:
	if fm == null:
		return
	var d_thr := 99999.0
	if world != null:
		var rwy_sel: Dictionary = ILS_RUNWAYS[ils_idx]
		var c0 := world.ll_to_xz(float(rwy_sel["lon"]), float(rwy_sel["lat"]))
		var h0 := deg_to_rad(float(rwy_sel["hdg"]))
		var f0 := Vector2(sin(h0), -cos(h0))
		var t0 := c0 - f0 * float(rwy_sel["thr_back_m"])
		d_thr = Vector2(fm.pos.x, fm.pos.z).distance_to(t0)
	var on_final := vert_mode in [VertMode.GS, VertMode.FLARE] or lat_mode == LatMode.LOC
	var d_faf := _compute_dist_to_faf(fm, plan, d_thr)
	target_ias_kt = _autoland_target_ias(fm.spec, fm.out_ias_kt, d_faf, on_final)


func sync_targets_from_aircraft(fm: JSBSimClient) -> void:
	if fm == null:
		return
	target_hdg_deg = fposmod(round(fm.heading_deg()), 360.0)
	target_alt_ft = clampf(round(fm.pos.y * M_TO_FT / 100.0) * 100.0, 500.0, 45000.0)
	target_vs_fpm = clampf(round(fm.vel.y * MPS_TO_FPM / 100.0) * 100.0, -4000.0, 4000.0)
	target_ias_kt = clampf(round(fm.out_ias_kt / 5.0) * 5.0, 75.0, 580.0)
	target_pitch_deg = clampf(rad_to_deg(fm.pitch_angle()), -12.0, 15.0)
	_i_pitch = 0.0
	_i_roll = 0.0
	_i_spd = 0.0
	_prev_out_p = 0.0
	_prev_out_r = 0.0
	_aoa_filt = clampf(fm.out_aoa_deg, -3.0, 14.0)


func toggle_ap(fm: JSBSimClient) -> void:
	if engaged:
		disengage("PILOT")
	else:
		engage(fm)


func engage(fm: JSBSimClient) -> void:
	if fm == null or fm.crashed or fm.out_on_ground:
		return
	if not engaged:
		# Bumpless transfer: hedef değerleri mevcut uçuştan başlat (sadece eğer açık değilse)
		target_pitch_deg = clampf(rad_to_deg(fm.pitch_angle()), -12.0, 15.0)
		_i_pitch = 0.0
		_i_roll = 0.0
		_i_spd = 0.0
		_prev_out_p = fm.in_pitch
		_prev_out_r = fm.in_roll
		_aoa_filt = clampf(fm.out_aoa_deg, -3.0, 14.0)
	engaged = true
	fd_on = true
	_retard_latched = false
	disconnect_warn_t = 0.0
	disconnect_reason = ""
	_mark_changed()


func disengage(reason := "AP OFF") -> void:
	if not engaged and reason == "SILENT":
		return
	var was := engaged
	engaged = false
	apr_armed = false
	_retard_latched = false
	_pre_final_ias_kt = -1.0
	if lat_mode == LatMode.LOC:
		lat_mode = LatMode.ROL
	if vert_mode in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT]:
		vert_mode = VertMode.ALT
	_i_pitch = 0.0
	_i_roll = 0.0
	_i_spd = 0.0
	if was:
		disconnect_warn_t = 4.0
		disconnect_reason = reason
		disconnected.emit(reason)
	_mark_changed()


func set_fd(on: bool, fm: JSBSimClient = null) -> void:
	fd_on = on
	if not on and engaged:
		disengage("FD OFF")
	elif on and fm != null and not engaged:
		sync_targets_from_aircraft(fm)
	_mark_changed()


func set_at(on: bool, fm: JSBSimClient = null) -> void:
	at_on = on
	if on and fm != null:
		target_ias_kt = clampf(round(maxf(fm.out_ias_kt, float(fm.spec.get("v_ref", 120.0))) / 5.0) * 5.0, 70.0, 620.0)
		_i_spd = 0.0
	_mark_changed()


func set_lat_mode(m: LatMode, fm: JSBSimClient = null) -> void:
	if m == LatMode.HDG and fm != null and lat_mode != LatMode.HDG:
		target_hdg_deg = fposmod(round(fm.heading_deg()), 360.0)
	lat_mode = m
	apr_armed = (m == LatMode.LOC)
	_mark_changed()


func set_vert_mode(m: VertMode, fm: JSBSimClient = null) -> void:
	if fm != null:
		if m == VertMode.ALT and vert_mode != VertMode.ALT:
			target_alt_ft = clampf(round(fm.pos.y * M_TO_FT / 100.0) * 100.0, 500.0, 45000.0)
			alt_armed = false
		elif m == VertMode.VS and vert_mode != VertMode.VS:
			target_vs_fpm = clampf(round(fm.vel.y * MPS_TO_FPM / 100.0) * 100.0, -4000.0, 4000.0)
			alt_armed = true
		elif m == VertMode.FLCH:
			flch_climbing = (target_alt_ft > fm.pos.y * M_TO_FT)
			alt_armed = true
		elif m == VertMode.PIT:
			target_pitch_deg = clampf(rad_to_deg(fm.pitch_angle()), -12.0, 15.0)
	vert_mode = m
	if m != VertMode.FLARE:
		_retard_latched = false
	_mark_changed()


func toggle_apr(fm: JSBSimClient = null) -> void:
	apr_armed = not apr_armed
	if apr_armed and fm != null:
		# En yakın pisti otomatik seç (istersen panelden değiştir)
		pass
	if not apr_armed:
		if lat_mode == LatMode.LOC:
			lat_mode = LatMode.HDG
		if vert_mode in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT]:
			vert_mode = VertMode.ALT
	_mark_changed()


func toggle_autoland(fm: JSBSimClient, world: WorldBuilder, plan: FlightPlan = null) -> bool:
	if fm == null or fm.crashed:
		return false
	if engaged and (apr_armed or vert_mode in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT]):
		apr_armed = false
		_retard_latched = false
		if lat_mode == LatMode.LOC:
			lat_mode = LatMode.HDG
		if vert_mode in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT]:
			vert_mode = VertMode.ALT
		_mark_changed()
		return true
	if fm.out_on_ground:
		return false
	# Kullanıcı açıkça pist seçmediyse kafasına göre en yakın piste atma; haritadan seçmesini iste!
	if not ils_user_selected:
		autoland_needs_runway.emit()
		return false
	engage(fm)
	at_on = true
	_pre_final_ias_kt = -1.0
	apr_armed = true
	# Aktif bir rota/yaklaşma planı varsa LNAV'ı KORU (kapalıysa otomatik aç!) — LOC yakalanınca LNAV -> LOC geçer
	var rwy_sel: Dictionary = ILS_RUNWAYS[ils_idx]
	update_autoland_speed(fm, world, plan)
	var has_route := (plan != null and not plan.waypoints.is_empty() and plan.active_idx < plan.waypoints.size() and not bool(plan.waypoints[plan.active_idx]["passed"]))
	# Eğer kullanıcı piste çok yakın (< 2.5 km) / geçmişken AUTOLAND bastıysa ve önünde 6NM fix yoksa:
	# Düz pist üstüne 500 ft dalıp çakılmak yerine güvenli 6NM yaklaşma rotasına çık!
	if world != null and plan != null:
		var c_chk := world.ll_to_xz(float(rwy_sel["lon"]), float(rwy_sel["lat"]))
		var h_chk := deg_to_rad(float(rwy_sel["hdg"]))
		var fwd_chk := Vector2(sin(h_chk), -cos(h_chk))
		var thr_chk := c_chk - fwd_chk * float(rwy_sel["thr_back_m"])
		var along_chk := (Vector2(fm.pos.x, fm.pos.z) - thr_chk).dot(fwd_chk)
		var cur_wp_name := str(plan.waypoints[plan.active_idx].get("name", "")) if has_route else ""
		if along_chk > -2500.0 and not cur_wp_name.contains("6NM"):
			plan.set_direct_approach(world, rwy_sel)
			has_route = true
	var keep_lnav := (lat_mode == LatMode.LNAV) or has_route
	if has_route and lat_mode != LatMode.LOC:
		lat_mode = LatMode.LNAV
		if vert_mode not in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT]:
			vert_mode = VertMode.VNAV
	# Rota yoksa ve pist merkez hattından uzaksa yaklaşma fix'ine HDG ile yönel
	if not keep_lnav and world != null:
		var c2 := world.ll_to_xz(float(rwy_sel["lon"]), float(rwy_sel["lat"]))
		var hdg_r := deg_to_rad(float(rwy_sel["hdg"]))
		var fwd := Vector2(sin(hdg_r), -cos(hdg_r))
		var fix := c2 - fwd * (float(rwy_sel["thr_back_m"]) + 7500.0)
		var to_fix := fix - Vector2(fm.pos.x, fm.pos.z)
		if to_fix.length() > 1500.0:
			lat_mode = LatMode.HDG
			target_hdg_deg = fposmod(rad_to_deg(atan2(to_fix.x, -to_fix.y)), 360.0)
	_mark_changed()
	return true


func select_ils(idx: int) -> void:
	if idx < 0 or idx >= ILS_RUNWAYS.size():
		return
	ils_idx = idx
	ils_user_selected = true
	_mark_changed()


func clear_ils_selection() -> void:
	ils_user_selected = false
	if apr_armed and vert_mode not in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT]:
		apr_armed = false
	_mark_changed()


func cycle_ils() -> void:
	ils_idx = (ils_idx + 1) % ILS_RUNWAYS.size()
	ils_user_selected = true
	_mark_changed()


func get_ils_name() -> String:
	return str(ILS_RUNWAYS[ils_idx]["id"])


func _mark_changed() -> void:
	last_flash_t = 5.0
	var s := fma_signature()
	if s != _last_sig:
		_last_sig = s
		mode_changed.emit(s)


func fma_signature() -> String:
	return "%d|%d|%d|%d|%d|%d|%d" % [1 if engaged else 0, 1 if fd_on else 0, 1 if at_on else 0, int(lat_mode), int(vert_mode), 1 if apr_armed else 0, 1 if alt_armed else 0]


func lat_label() -> String:
	match lat_mode:
		LatMode.HDG: return "HDG"
		LatMode.LNAV: return "LNAV"
		LatMode.LOC: return "LOC"
		_: return "ROL"


func vert_label() -> String:
	match vert_mode:
		VertMode.ALT: return "ALT"
		VertMode.VS: return "VS"
		VertMode.FLCH: return "FLCH"
		VertMode.VNAV: return "VNAV"
		VertMode.GS: return "GS"
		VertMode.FLARE: return "FLARE"
		VertMode.ROLLOUT: return "RLOUT"
		_: return "PIT"


func get_vapp_kt(spec: Dictionary) -> float:
	var jid := str(spec.get("jsbsim_id", ""))
	match jid:
		"c172p": return 65.0
		"p51d": return 115.0
		"T38": return 155.0
		"t6texan2": return 95.0
		"DHC6": return 75.0
		"f16": return 150.0
		"f15": return 165.0
		"X15": return 195.0
		"B747": return 145.0
		"Concorde": return 165.0
		"f104": return 175.0
		"A4": return 138.0
		"f22": return 148.0
		"A320": return 164.0
		"C130": return 120.0
		"F4N": return 152.0
		_:
			var v_ref_kt := float(spec.get("v_ref", 100.0)) * 1.94384
			return clampf(v_ref_kt * 0.56, 65.0, 195.0)


func get_bank_limit_deg(spec: Dictionary) -> float:
	var id := str(spec.get("id", ""))
	if id in ["b747_jumbo", "airbus_a320", "concorde_sst"]:
		return 25.0
	if id in ["cessna_172", "cargo_twin", "c130_hercules"]:
		return 22.0
	return 32.0


func _compute_lnav_bank(fm: JSBSimClient, plan: FlightPlan, max_bank: float) -> float:
	active_xte_m = 0.0
	if plan == null or plan.waypoints.is_empty():
		return _hdg_to_bank(target_hdg_deg - fm.heading_deg(), fm.out_speed, max_bank)
	var idx := clampi(plan.active_idx, 0, plan.waypoints.size() - 1)
	var wp: Dictionary = plan.waypoints[idx]
	if bool(wp["passed"]):
		return 0.0
	var p2 := Vector2(fm.pos.x, fm.pos.z)
	var to_wp: Vector2 = wp["pos"]
	var d_vec := to_wp - p2
	var dist_m := d_vec.length()
	var brg_to := fposmod(rad_to_deg(atan2(d_vec.x, -d_vec.y)), 360.0)

	# Önceki waypoint varsa gerçek Cross-Track Error (XTE) ile bacak hattına otur!
	var intercept_hdg := brg_to
	if idx > 0:
		var from_wp: Vector2 = plan.waypoints[idx - 1]["pos"]
		var leg := to_wp - from_wp
		var leg_len := leg.length()
		if leg_len > 50.0:
			var leg_dir := leg / leg_len
			var leg_hdg := fposmod(rad_to_deg(atan2(leg_dir.x, -leg_dir.y)), 360.0)
			# Sağ taraf normali (+X doğu, +Z güney)
			var right_n := Vector2(-leg_dir.y, leg_dir.x)
			var xte := (p2 - from_wp).dot(right_n)
			active_xte_m = xte
			# 45°'ye kadar yumuşak intercept açısı (1200 m XTE -> ~35°)
			var corr := clampf(-rad_to_deg(atan2(xte, 1800.0)), -40.0, 40.0)
			intercept_hdg = fposmod(leg_hdg + corr, 360.0)

	# Turn anticipation: sıradaki bacağa yumuşak geçiş (hıza bağlı)
	if idx + 1 < plan.waypoints.size() and dist_m < maxf(fm.out_speed * 6.5, 900.0):
		var nxt: Vector2 = plan.waypoints[idx + 1]["pos"]
		var nvec := nxt - to_wp
		if nvec.length() > 100.0:
			var nxt_hdg := fposmod(rad_to_deg(atan2(nvec.x, -nvec.y)), 360.0)
			var turn_err := wrapf(nxt_hdg - intercept_hdg, -180.0, 180.0)
			var blend := clampf(1.0 - dist_m / maxf(fm.out_speed * 6.5, 900.0), 0.0, 0.7)
			intercept_hdg = fposmod(intercept_hdg + turn_err * blend, 360.0)

	var hdg_err := wrapf(intercept_hdg - fm.heading_deg(), -180.0, 180.0)
	return _hdg_to_bank(hdg_err, fm.out_speed, max_bank)


func _compute_ils(fm: JSBSimClient, world: WorldBuilder, max_bank: float) -> Dictionary:
	var rwy: Dictionary = ILS_RUNWAYS[ils_idx]
	var center := world.ll_to_xz(float(rwy["lon"]), float(rwy["lat"])) if world != null else Vector2.ZERO
	var hdg := float(rwy["hdg"])
	var hdg_r := deg_to_rad(hdg)
	var fwd := Vector2(sin(hdg_r), -cos(hdg_r))
	var right_n := Vector2(cos(hdg_r), sin(hdg_r))
	var thr := center - fwd * float(rwy["thr_back_m"])
	var p2 := Vector2(fm.pos.x, fm.pos.z)
	var rel := p2 - thr
	var along_m := rel.dot(fwd)        # <0 = yaklaşma tarafında, >0 = pist üzerinde
	var xte_m := rel.dot(right_n)      # + = merkez hattının sağında
	var dist_to_thr := maxf(-along_m, 0.0)
	var real_dist_to_thr := rel.length()
	var loc_deg := rad_to_deg(atan2(xte_m, maxf(dist_to_thr, 400.0) + 300.0))
	active_loc_dots = clampf(loc_deg / 2.5, -2.5, 2.5)
	# Eşikte (along_m = 0) 18 m, eşiğin ~343 m ötesinde (aiming point) 0 m hedefi
	var gs_alt_m := float(rwy["elev_m"]) + maxf(18.0 - along_m * tan(deg_to_rad(float(rwy["gs_deg"]))), 0.0)
	var gs_err_m := fm.pos.y - gs_alt_m
	var gs_deg := rad_to_deg(atan2(gs_err_m, maxf(dist_to_thr, 250.0)))
	active_gs_dots = clampf(gs_deg / 0.7, -2.5, 2.5)

	var loc_corr := clampf(-rad_to_deg(atan2(xte_m, 750.0)), -40.0, 40.0)
	var want_hdg := fposmod(hdg + loc_corr, 360.0)
	var bank_lim := max_bank
	var agl_wheel := maxf(fm.pos.y - float(rwy["elev_m"]), 0.0)
	# Sadece merkez hattına gerçekten yakınken yatışı kısıtla; yanda kaldıysak piste yetişebilelim!
	if agl_wheel < 60.0 and absf(xte_m) < 35.0:
		bank_lim = minf(bank_lim, 12.0)
	if agl_wheel < 10.0 and absf(xte_m) < 15.0:
		bank_lim = minf(bank_lim, 5.0)
	var bank_cmd := _hdg_to_bank(wrapf(want_hdg - fm.heading_deg(), -180.0, 180.0), fm.out_speed, bank_lim)
	var gs_vs_mps := -fm.out_speed * tan(deg_to_rad(float(rwy["gs_deg"]))) - gs_err_m * 0.18
	gs_vs_mps = clampf(gs_vs_mps, -12.0, 3.0)
	var hdg_diff_rwy := absf(wrapf(hdg - fm.heading_deg(), -180.0, 180.0))
	return {
		# Ters yönde (fix'e doğru uzaklaşırken) veya pistin üstündeyken LOC yakalamasını engelle!
		"loc_captured": absf(xte_m) < 650.0 and along_m < -1200.0 and dist_to_thr < 28000.0 and hdg_diff_rwy < 95.0,
		"gs_captured": absf(gs_err_m) < 95.0 and absf(xte_m) < 400.0 and along_m < 100.0 and dist_to_thr < 20000.0 and hdg_diff_rwy < 65.0,
		"gs_err_m": gs_err_m,
		"hdg_diff_rwy": hdg_diff_rwy,
		"bank_cmd": bank_cmd,
		"gs_vs_mps": gs_vs_mps,
		"dist_to_thr": dist_to_thr,
		"real_dist_to_thr": real_dist_to_thr,
		"along_m": along_m,
		"xte_m": xte_m,
		"rwy_hdg": hdg,
		"elev_m": float(rwy["elev_m"]),
		"agl_wheel": agl_wheel,
	}


func _hdg_to_bank(err_deg: float, speed_mps: float, max_bank: float) -> float:
	var e := wrapf(err_deg, -180.0, 180.0)
	# Hız duyarlı yumuşak kazanç: 25° hata -> tam bank
	var gain := clampf(1.35 * clampf(110.0 / maxf(speed_mps, 50.0), 0.55, 1.35), 0.75, 1.85)
	return clampf(e * gain, -max_bank, max_bank)


func step(fm: JSBSimClient, world: WorldBuilder, plan: FlightPlan, dt: float, pilot_pitch: float, pilot_roll: float) -> Dictionary:
	last_flash_t = maxf(last_flash_t - dt, 0.0)
	disconnect_warn_t = maxf(disconnect_warn_t - dt, 0.0)

	if fm == null or dt <= 0.0001:
		return {"override": false}
	if fm.crashed:
		if engaged:
			disengage("CRASH")
		return {"override": false}
	if engaged and (fm.out_on_ground or (vert_mode == VertMode.ROLLOUT and fm.out_agl < 8.0)):
		if vert_mode == VertMode.FLARE or vert_mode == VertMode.GS:
			vert_mode = VertMode.ROLLOUT
			_mark_changed()
		if vert_mode == VertMode.ROLLOUT:
			if fm.out_speed < 1.2:
				# Jet rölanti itkisi (ör. F-16 ~3.87 kN) uçağı tekrar yürütmesin: park frenini kilitle!
				fm.parking_brake = true
				fm.throttle = 0.0
				disengage("AUTOLAND OK")
				return {"override": false}
			var rwy_info := _compute_ils(fm, world, 25.0)
			var xte_r := float(rwy_info["xte_m"])
			var ias_r := fm.out_ias_kt
			# Sakin merkez hattı direksiyonu + yaw-rate sönümü (ground-loop / spin önleme!)
			var want_rwy_hdg := fposmod(float(rwy_info["rwy_hdg"]) + clampf(-rad_to_deg(atan2(xte_r, 180.0)), -12.0, 12.0), 360.0)
			var hdg_err := wrapf(want_rwy_hdg - fm.heading_deg(), -180.0, 180.0)
			var yaw_rate_dps := rad_to_deg(-fm.w_body.y)
			var is_td := str(fm.spec.get("gear_type", "tricycle")) == "taildragger"
			var brk := 0.0
			var roll_pitch := 0.0
			if is_td:
				# Taildragger (P-51D): yüksek hızda zıplama/balloon önle, hız düştükçe kuyruğu bastır;
				# fren yalnızca teker yerdeyken ve kuyruk oturmuşken (pitch >= 6°) kademeli uygulanır!
				var pitch_d := rad_to_deg(fm.pitch_angle())
				var t_slow := clampf((105.0 - ias_r) / 55.0, 0.0, 1.0)
				roll_pitch = lerpf(0.05, 0.92, t_slow)
				if not fm.out_on_ground or pitch_d < 6.0:
					brk = 0.0
				elif ias_r > 75.0:
					brk = 0.18
				elif ias_r > 40.0:
					brk = 0.32
				else:
					brk = 0.50
			else:
				# Hıza bağlı kademeli fren: yüksek hızda sert fren burun çakıp spin attırıyor!
				brk = 0.45 if ias_r > 110.0 else (lerpf(0.78, 0.45, (ias_r - 70.0) / 40.0) if ias_r > 70.0 else 0.85)
				roll_pitch = 0.08 if ias_r > 85.0 else 0.0
			return {
				"override": true,
				"pitch": roll_pitch,
				"roll": 0.0,
				"yaw": clampf(hdg_err * 0.065 - yaw_rate_dps * 0.028, -0.75, 0.75),
				"throttle": 0.0,
				"brake": brk,
				"speedbrake": not is_td,
			}
		disengage("GROUND")
		return {"override": false}

	# Pilot lövyeye sert basarsa otomatik AP disengage (gerçek uçak koruması!)
	if engaged and (absf(pilot_pitch) > 0.55 or absf(pilot_roll) > 0.55):
		disengage("OVERRIDE")
		return {"override": false}

	if not engaged and not fd_on:
		return {"override": false}

	# Anlık AoA sıçramalarının pitch salınımı (yunuslama) yapmaması için yumuşak alçak-geçiren filtre
	_aoa_filt = lerpf(_aoa_filt, clampf(fm.out_aoa_deg, -3.0, 14.0), clampf(dt * 2.2, 0.0, 1.0))

	var spec: Dictionary = fm.spec
	_spec_bank_lim = get_bank_limit_deg(spec)
	var v_app_kt := get_vapp_kt(spec)
	var v_stall_kt := maxf(v_app_kt * 0.76, 48.0)
	var vne_kt := maxf(float(spec.get("vne_kt", 420.0)), 180.0)
	var cmd_gear_down := false
	var cmd_flap_idx := -1
	var cmd_sb := -1  # -1 dokunma, 0 kapat, 1 aç
	var retard_active := false
	var decrab_yaw := 999.0

	# --- 1) APR / ILS Yakalama Kontrolü ---
	var ils_data := {}
	if apr_armed:
		ils_data = _compute_ils(fm, world, _spec_bank_lim)
		var allow_loc := bool(ils_data["loc_captured"])
		# LNAV bir 6NM yaklaşma fix'ine gidiyorsa, piste çok yakın/yüksek/hızlıyken LOC'u erken yakalayıp kaçırma!
		if allow_loc and lat_mode == LatMode.LNAV and plan != null and plan.active_idx < plan.waypoints.size():
			var awp_name := str(plan.waypoints[plan.active_idx].get("name", ""))
			if awp_name.contains("6NM"):
				var along_c := float(ils_data["along_m"])
				var xte_c := absf(float(ils_data["xte_m"]))
				var hd_c := float(ils_data["hdg_diff_rwy"])
				var gse_c := absf(float(ils_data["gs_err_m"]))
				if not (along_c < -2800.0 and along_c > -11500.0 and xte_c < 400.0 and hd_c < 40.0 and gse_c < 120.0):
					allow_loc = false
		if allow_loc and lat_mode != LatMode.LOC:
			lat_mode = LatMode.LOC
			_mark_changed()
		if bool(ils_data["gs_captured"]) and lat_mode == LatMode.LOC and vert_mode != VertMode.GS:
			vert_mode = VertMode.GS
			_mark_changed()
		# Genel Autoland hız profili: FAF (6NM) öncesi >3NM hızlı (cruise), 0..3NM maks 1.5a (yavaşsa a), finalde tam a
		if engaged:
			var on_final_spd := vert_mode in [VertMode.GS, VertMode.FLARE] or lat_mode == LatMode.LOC
			var d_thr_spd := float(ils_data.get("real_dist_to_thr", ils_data["dist_to_thr"]))
			var d_faf_spd := _compute_dist_to_faf(fm, plan, d_thr_spd)
			if apr_armed or on_final_spd:
				at_on = true
				target_ias_kt = _autoland_target_ias(spec, fm.out_ias_kt, d_faf_spd, on_final_spd)
			if vert_mode != VertMode.FLARE:
				if (float(ils_data["agl_wheel"]) < 60.0 or fm.vel.y < -6.5) and fm.speedbrake:
					cmd_sb = 0
				elif fm.out_ias_kt > target_ias_kt + 25.0 and float(ils_data["agl_wheel"]) >= 60.0 and fm.vel.y >= -5.5:
					cmd_sb = 1
				elif fm.out_ias_kt < target_ias_kt + 10.0 and fm.speedbrake:
					cmd_sb = 0
		if engaged and (lat_mode == LatMode.LOC or vert_mode == VertMode.GS or vert_mode == VertMode.FLARE):
			var d_thr_cfg := float(ils_data.get("real_dist_to_thr", ils_data["dist_to_thr"]))
			var d_faf_cfg := _compute_dist_to_faf(fm, plan, d_thr_cfg)
			if d_faf_cfg <= 0.0 or vert_mode == VertMode.GS or vert_mode == VertMode.FLARE:
				if fm.out_ias_kt <= float(spec.get("gear_limit_kt", 250.0)) or d_thr_cfg < 4500.0:
					cmd_gear_down = true
				var stages: Array = spec.get("flap_stages", [0.0])
				if stages.size() > 1:
					if fm.out_ias_kt <= v_app_kt + 35.0:
						cmd_flap_idx = stages.size() - 1
					elif fm.out_ias_kt <= v_app_kt + 65.0 and fm.flap_idx < 1:
						cmd_flap_idx = 1
	else:
		active_loc_dots = 0.0
		active_gs_dots = 0.0

	# --- 2) Yatay Rehberlik -> Hedef Bank Açısı (derece) ---
	var bank_cmd_deg := 0.0
	match lat_mode:
		LatMode.HDG:
			bank_cmd_deg = _hdg_to_bank(target_hdg_deg - fm.heading_deg(), fm.out_speed, _spec_bank_lim)
		LatMode.LNAV:
			bank_cmd_deg = _compute_lnav_bank(fm, plan, _spec_bank_lim)
		LatMode.LOC:
			if ils_data.is_empty():
				ils_data = _compute_ils(fm, world, _spec_bank_lim)
			bank_cmd_deg = float(ils_data["bank_cmd"])
		_: # ROL
			bank_cmd_deg = 0.0
	fd_bank_cmd_deg = bank_cmd_deg

	# --- 3) Dikey Rehberlik -> Hedef Pitch Açısı (derece) ---
	var alt_ft := fm.pos.y * M_TO_FT
	var vs_mps := fm.vel.y
	var vs_cmd_mps := 0.0
	var want_pitch_deg := 0.0
	var thr_override := -1.0

	# VNAV hedef irtifasını aktif waypoint'ten al
	if vert_mode == VertMode.VNAV and plan != null:
		var nav := plan.get_nav_info(fm.pos, fm.out_speed)
		if bool(nav.get("has_wp", false)):
			target_alt_ft = clampf(round(float(nav["alt_ft"]) / 100.0) * 100.0, 500.0, 45000.0)
		# Güvenlik kuralı: GS yakalanmadan önce VNAV asla pist eşiğine (500 ft) dalmasın (en az +1000 ft AGL)!
		if apr_armed and vert_mode != VertMode.GS:
			var rwy_msa_ft := (float(ILS_RUNWAYS[ils_idx]["elev_m"]) + 305.0) * M_TO_FT
			target_alt_ft = maxf(target_alt_ft, ceil(rwy_msa_ft / 100.0) * 100.0)
	# LOC yakalandıysa ve GS beam'in üstündeysek (ör. yüksekte / WP0 geride kalmışsa),
	# sabit 2200 ft'de pistin üstünden geçip gitme: GS'i yakalamak için alçal!
	var force_gs_intercept_vs := 999.0
	if apr_armed and lat_mode == LatMode.LOC and vert_mode not in [VertMode.GS, VertMode.FLARE, VertMode.ROLLOUT] and not ils_data.is_empty():
		var gs_e := float(ils_data.get("gs_err_m", 0.0))
		var d_thr := float(ils_data.get("dist_to_thr", 99999.0))
		var hd_d := float(ils_data.get("hdg_diff_rwy", 180.0))
		if gs_e > 35.0 and d_thr < 20000.0 and float(ils_data.get("along_m", 100.0)) < 0.0 and hd_d < 65.0:
			force_gs_intercept_vs = clampf(-fm.out_speed * tan(deg_to_rad(3.0)) - gs_e * 0.08, -10.5, -2.5)

	# Yumuşak ALTS (Altitude Capture) kontrolü — VS / FLCH modlarından hedef irtifaya girince ALT'a geç!
	if alt_armed and (vert_mode == VertMode.VS or vert_mode == VertMode.FLCH):
		var err_ft := target_alt_ft - alt_ft
		if absf(err_ft) < clampf(absf(vs_mps * MPS_TO_FPM) * 0.14 + 60.0, 80.0, 350.0):
			vert_mode = VertMode.ALT
			alt_armed = false
			_mark_changed()

	match vert_mode:
		VertMode.ALT, VertMode.VNAV:
			if force_gs_intercept_vs < 900.0:
				vs_cmd_mps = force_gs_intercept_vs
			else:
				var alt_err_m := (target_alt_ft - alt_ft) * FT_TO_M
				vs_cmd_mps = clampf(alt_err_m * 0.12, -16.0, 16.0)
				# Çok yumuşak sönüm
				if absf(alt_err_m) < 40.0:
					vs_cmd_mps = alt_err_m * 0.085
			want_pitch_deg = _vs_to_pitch_deg(fm, vs_cmd_mps, vs_mps)
		VertMode.VS:
			vs_cmd_mps = clampf(target_vs_fpm * FPM_TO_MPS, -20.0, 20.0)
			want_pitch_deg = _vs_to_pitch_deg(fm, vs_cmd_mps, vs_mps)
		VertMode.FLCH:
			var alt_diff_ft := target_alt_ft - alt_ft
			var spd_err_kt := fm.out_ias_kt - target_ias_kt
			if alt_diff_ft > 60.0:
				thr_override = 0.88
				want_pitch_deg = clampf(6.0 + spd_err_kt * 0.25, -2.0, 15.0)
			elif alt_diff_ft < -60.0:
				thr_override = 0.12
				want_pitch_deg = clampf(-5.0 + spd_err_kt * 0.22, -12.0, 2.0)
			else:
				want_pitch_deg = _vs_to_pitch_deg(fm, 0.0, vs_mps)
		VertMode.GS:
			if ils_data.is_empty():
				ils_data = _compute_ils(fm, world, _spec_bank_lim)
			var agl_gs := float(ils_data["agl_wheel"])
			var flare_h := 11.0 if str(spec.get("engine", "prop")) == "prop" else 18.0
			var near_rwy := float(ils_data["dist_to_thr"]) < 260.0 and float(ils_data["along_m"]) < 2200.0
			if engaged and agl_gs <= flare_h and near_rwy:
				vert_mode = VertMode.FLARE
				_retard_latched = true
				_mark_changed()
				retard_active = true
				thr_override = 0.0
				var flare_vs0 := -clampf(0.45 + 0.16 * agl_gs, 0.50, 3.4)
				want_pitch_deg = clampf(_vs_to_pitch_deg(fm, flare_vs0, vs_mps), -5.0, 13.0)
			else:
				vs_cmd_mps = float(ils_data["gs_vs_mps"])
				want_pitch_deg = _vs_to_pitch_deg(fm, vs_cmd_mps, vs_mps)
			# De-crab: 20 m altında burnu pist yönüne hizala
			if agl_gs < 20.0 and absf(float(ils_data["xte_m"])) < 120.0:
				decrab_yaw = clampf(wrapf(float(ils_data["rwy_hdg"]) - fm.heading_deg(), -180.0, 180.0) * 0.05, -0.5, 0.5)
		VertMode.FLARE:
			if ils_data.is_empty():
				ils_data = _compute_ils(fm, world, _spec_bank_lim)
			var agl_fl := float(ils_data["agl_wheel"])
			if agl_fl < 10.0:
				bank_cmd_deg = clampf(bank_cmd_deg, -5.0, 5.0)
				fd_bank_cmd_deg = bank_cmd_deg
			# RETARD kalıcı kilit: FLARE'e girince gaz IDLE'a çekilir ve tekrar açılmaz!
			_retard_latched = true
			retard_active = true
			thr_override = 0.0
			# Gerçek üstel çöküş sönüm yasası: h_dot = -(0.45 + 0.16 * h_AGL)
			var flare_vs := -clampf(0.45 + 0.16 * agl_fl, 0.50, 3.4)
			var p_min := -5.5 if (vs_mps > -0.2 or agl_fl > 6.0) else -1.5
			var f_trim := clampf(fm.out_aoa_deg, -4.0, 9.0)
			var f_gamma := rad_to_deg(asin(clampf(flare_vs / maxf(fm.out_speed, 35.0), -0.35, 0.35)))
			want_pitch_deg = clampf(f_gamma + f_trim * 0.70 + clampf((flare_vs - vs_mps) * 1.15, -7.0, 7.0), p_min, 13.0)
			if absf(float(ils_data["xte_m"])) < 120.0:
				decrab_yaw = clampf(wrapf(float(ils_data["rwy_hdg"]) - fm.heading_deg(), -180.0, 180.0) * 0.05, -0.5, 0.5)
		_: # PIT
			want_pitch_deg = clampf(target_pitch_deg, -14.0, 18.0)

	# --- 4) Stall & Vne Zarf Koruması ---
	if fm.out_ias_kt < v_stall_kt * 1.15:
		want_pitch_deg = minf(want_pitch_deg, 1.5)
		if at_on:
			thr_override = 0.95
	elif fm.out_ias_kt > vne_kt * 0.96:
		want_pitch_deg = maxf(want_pitch_deg, 2.0)
		if at_on:
			thr_override = 0.10

	fd_pitch_cmd_deg = clampf(want_pitch_deg, -14.0, 18.0)

	if not engaged:
		return {"override": false}

	# --- 5) Kademeli İç Döngü PID (Roll & Pitch -> Normalize Lövye Komutu) ---
	var ail_auth := clampf(float(spec.get("ail_auth", 0.8)), 0.35, 1.5)
	var elev_auth := clampf(float(spec.get("elev_auth", 0.8)), 0.35, 1.5)
	var spd_scale := clampf(115.0 / maxf(fm.out_speed, 45.0), 0.45, 1.45)

	# Bank açısı -> roll rate -> aileron
	var cur_bank_deg := rad_to_deg(fm.roll_angle())
	var bank_err_rad := deg_to_rad(bank_cmd_deg - cur_bank_deg)
	var p_body_rad := -fm.w_body.z # + sağa yuvarlanma hızı
	var roll_rate_cmd := clampf(bank_err_rad * 1.85, -0.75, 0.75)
	var r_rate_err := roll_rate_cmd - p_body_rad
	_i_roll = clampf(_i_roll + bank_err_rad * dt, -0.25, 0.25)
	var out_roll := (r_rate_err * 0.72 + _i_roll * 0.22) * (spd_scale / ail_auth)
	out_roll = clampf(out_roll, -0.85, 0.85)
	_prev_out_r = lerpf(_prev_out_r, out_roll, clampf(dt * 12.0, 0.0, 1.0))

	# Pitch açısı -> pitch rate -> elevator
	var cur_pitch_deg := rad_to_deg(fm.pitch_angle())
	var pitch_err_rad := deg_to_rad(fd_pitch_cmd_deg - cur_pitch_deg)
	var q_body_rad := fm.w_body.x # + burun yukarı hız
	var pitch_rate_cmd := clampf(pitch_err_rad * 1.65, -0.50, 0.50)
	var q_err := pitch_rate_cmd - q_body_rad
	if absf(_prev_out_p) < 0.82:
		_i_pitch = clampf(_i_pitch + pitch_err_rad * dt, -0.55, 0.55)
	var out_pitch := (q_err * 0.92 + _i_pitch * 0.65 + (1.0 / maxf(cos(deg_to_rad(cur_bank_deg)), 0.5) - 1.0) * 0.32) * (spd_scale / elev_auth)
	out_pitch = clampf(out_pitch, -0.88, 0.88)
	_prev_out_p = lerpf(_prev_out_p, out_pitch, clampf(dt * 10.0, 0.0, 1.0))

	# --- 6) Autothrottle (A/T) Hız PID ---
	var out_thr := fm.throttle
	if retard_active or _retard_latched:
		out_thr = move_toward(fm.throttle, 0.0, dt * 1.5)
	elif thr_override >= 0.0:
		out_thr = lerpf(fm.throttle, thr_override, clampf(dt * 1.6, 0.0, 1.0))
	elif at_on:
		var spd_err := target_ias_kt - fm.out_ias_kt
		var ff := 0.50 if str(spec.get("engine", "prop")) == "prop" else 0.44
		var raw_thr := ff + spd_err * 0.025 + _i_spd
		if (raw_thr > 0.05 and raw_thr < 0.92) or (raw_thr <= 0.05 and spd_err > 0.0) or (raw_thr >= 0.92 and spd_err < 0.0):
			_i_spd = clampf(_i_spd + spd_err * dt * 0.010, -0.20, 0.25)
		var want_thr := clampf(ff + spd_err * 0.025 + _i_spd, 0.0, 0.96)
		# Yumuşak oransal çöküş desteği (eski ani 0.55 bang-bang sıçraması/jerk kalktı!)
		if vert_mode == VertMode.GS and vs_mps < -5.5 and fm.out_ias_kt < target_ias_kt + 20.0:
			var sink_boost := clampf((-vs_mps - 5.5) * 0.07, 0.0, 0.22)
			want_thr = clampf(want_thr + sink_boost, 0.0, 0.90)
		# Gerçek gaz kolu hız sınırı: tek karede 0.10 <-> 0.55 <-> 0.00 zıplamasını engeller!
		out_thr = move_toward(fm.throttle, want_thr, dt * 0.35)

	_prev_alt_err = target_alt_ft - alt_ft
	_prev_hdg = fm.heading_deg()

	var yaw_cmd := decrab_yaw if decrab_yaw < 900.0 else clampf(fm.out_beta_deg * 0.045, -0.25, 0.25)
	var out := {
		"override": true,
		"pitch": _prev_out_p,
		"roll": _prev_out_r,
		"yaw": yaw_cmd,
		"throttle": out_thr,
	}
	if cmd_gear_down:
		out["gear_down"] = true
	if cmd_flap_idx >= 0:
		out["flap_idx"] = cmd_flap_idx
	if cmd_sb == 1:
		out["speedbrake"] = true
	elif cmd_sb == 0:
		out["speedbrake"] = false
	return out


func _vs_to_pitch_deg(fm: JSBSimClient, vs_cmd_mps: float, cur_vs_mps: float) -> float:
	var spd := maxf(fm.out_speed, 35.0)
	var gamma_deg := rad_to_deg(asin(clampf(vs_cmd_mps / spd, -0.35, 0.35)))
	# Fiziksel özdeşlik: θ = γ + α_filtreli (salınımsız ve yüksek AoA'lı jetlerde de doğru!)
	var vs_corr := clampf((vs_cmd_mps - cur_vs_mps) * 0.62, -6.0, 6.0)
	return clampf(gamma_deg + _aoa_filt + vs_corr, -12.0, 18.0)
