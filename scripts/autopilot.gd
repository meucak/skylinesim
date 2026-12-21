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

# ILS Pist veritabanı (WorldBuilder ile birebir aynı koordinatlar!)
const ILS_RUNWAYS: Array[Dictionary] = [
	{"id": "LTFJ 06L", "lon": 29.3092, "lat": 40.8986, "hdg": 60.0, "thr_back_m": 1480.0, "elev_m": 93.0, "gs_deg": 3.0},
	{"id": "LTBY 09",  "lon": 30.5194, "lat": 39.8099, "hdg": 90.0, "thr_back_m": 1480.0, "elev_m": 788.0, "gs_deg": 3.0},
	{"id": "LTBI 09",  "lon": 30.5821, "lat": 39.7841, "hdg": 90.0, "thr_back_m": 1480.0, "elev_m": 783.0, "gs_deg": 3.0},
]

signal disconnected(reason: String)
signal mode_changed(fma_sig: String)

var engaged := false
var fd_on := false
var at_on := false
var apr_armed := false

var lat_mode := LatMode.ROL
var vert_mode := VertMode.ALT
var alt_armed := false
var ils_idx := 0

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
	engaged = true
	fd_on = true
	disconnect_warn_t = 0.0
	disconnect_reason = ""
	_mark_changed()


func disengage(reason := "AP OFF") -> void:
	if not engaged and reason == "SILENT":
		return
	var was := engaged
	engaged = false
	apr_armed = false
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


func cycle_ils() -> void:
	ils_idx = (ils_idx + 1) % ILS_RUNWAYS.size()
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
		return _hdg_to_bank(target_hdg_deg - fm.heading_deg(), fm.out_speed, max_bank)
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
	var along_m := rel.dot(fwd)        # <0 = yaklaşma tarafında
	var xte_m := rel.dot(right_n)      # + = merkez hattının sağında
	var dist_to_thr := maxf(-along_m, 100.0)
	var loc_deg := rad_to_deg(atan2(xte_m, dist_to_thr + 300.0))
	active_loc_dots = clampf(loc_deg / 2.5, -2.5, 2.5)
	var gs_alt_m := float(rwy["elev_m"]) + 15.0 + dist_to_thr * tan(deg_to_rad(float(rwy["gs_deg"])))
	var gs_err_m := fm.pos.y - gs_alt_m
	var gs_deg := rad_to_deg(atan2(gs_err_m, dist_to_thr))
	active_gs_dots = clampf(gs_deg / 0.7, -2.5, 2.5)

	var loc_corr := clampf(-rad_to_deg(atan2(xte_m, 1400.0)), -35.0, 35.0)
	var want_hdg := fposmod(hdg + loc_corr, 360.0)
	var bank_cmd := _hdg_to_bank(wrapf(want_hdg - fm.heading_deg(), -180.0, 180.0), fm.out_speed, max_bank)
	var gs_vs_mps := -fm.out_speed * tan(deg_to_rad(float(rwy["gs_deg"]))) - gs_err_m * 0.10
	gs_vs_mps = clampf(gs_vs_mps, -10.0, 2.0)
	return {
		"loc_captured": absf(xte_m) < 900.0 and along_m < 200.0 and dist_to_thr < 28000.0,
		"gs_captured": absf(gs_err_m) < 95.0 and absf(xte_m) < 600.0 and along_m < 100.0 and dist_to_thr < 20000.0,
		"bank_cmd": bank_cmd,
		"gs_vs_mps": gs_vs_mps,
		"dist_to_thr": dist_to_thr,
		"elev_m": float(rwy["elev_m"]),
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
	if engaged and fm.out_on_ground:
		if vert_mode == VertMode.FLARE or vert_mode == VertMode.GS:
			vert_mode = VertMode.ROLLOUT
			_mark_changed()
		if vert_mode == VertMode.ROLLOUT:
			if fm.out_speed < 7.7:
				disengage("AUTOLAND OK")
				return {"override": false}
			var rwy: Dictionary = ILS_RUNWAYS[ils_idx]
			var hdg_err := wrapf(float(rwy["hdg"]) - fm.heading_deg(), -180.0, 180.0)
			return {
				"override": true,
				"pitch": 0.0,
				"roll": 0.0,
				"yaw": clampf(hdg_err * 0.045, -0.55, 0.55),
				"throttle": 0.0,
				"brake": 0.65,
				"speedbrake": true,
			}
		disengage("GROUND")
		return {"override": false}

	# Pilot lövyeye sert basarsa otomatik AP disengage (gerçek uçak koruması!)
	if engaged and (absf(pilot_pitch) > 0.55 or absf(pilot_roll) > 0.55):
		disengage("OVERRIDE")
		return {"override": false}

	if not engaged and not fd_on:
		return {"override": false}

	var spec: Dictionary = fm.spec
	_spec_bank_lim = get_bank_limit_deg(spec)
	var v_ref := maxf(float(spec.get("v_ref", 120.0)), 45.0)
	var v_stall_kt := maxf(v_ref * 0.60, 48.0)
	var vne_kt := maxf(float(spec.get("vne_kt", 420.0)), 180.0)

	# --- 1) APR / ILS Yakalama Kontrolü ---
	var ils_data := {}
	if apr_armed:
		ils_data = _compute_ils(fm, world, _spec_bank_lim)
		if bool(ils_data["loc_captured"]) and lat_mode != LatMode.LOC:
			lat_mode = LatMode.LOC
			_mark_changed()
		if bool(ils_data["gs_captured"]) and lat_mode == LatMode.LOC and vert_mode != VertMode.GS:
			vert_mode = VertMode.GS
			_mark_changed()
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

	# Yumuşak ALTS (Altitude Capture) kontrolü — VS / FLCH modlarından hedef irtifaya girince ALT'a geç!
	if alt_armed and (vert_mode == VertMode.VS or vert_mode == VertMode.FLCH):
		var err_ft := target_alt_ft - alt_ft
		if absf(err_ft) < clampf(absf(vs_mps * MPS_TO_FPM) * 0.14 + 60.0, 80.0, 350.0):
			vert_mode = VertMode.ALT
			alt_armed = false
			_mark_changed()

	match vert_mode:
		VertMode.ALT, VertMode.VNAV:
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
			var agl_gs := maxf(fm.pos.y - float(ils_data["elev_m"]), 0.0)
			if engaged and agl_gs < 16.0 and float(ils_data["dist_to_thr"]) < 900.0:
				vert_mode = VertMode.FLARE
				_mark_changed()
				thr_override = 0.0
				want_pitch_deg = clampf(rad_to_deg(fm.pitch_angle()) + 2.0, 1.5, 11.0)
			else:
				vs_cmd_mps = float(ils_data["gs_vs_mps"])
				want_pitch_deg = _vs_to_pitch_deg(fm, vs_cmd_mps, vs_mps)
		VertMode.FLARE:
			if ils_data.is_empty():
				ils_data = _compute_ils(fm, world, _spec_bank_lim)
			var agl_fl := maxf(fm.pos.y - float(ils_data["elev_m"]), 0.0)
			if agl_fl < 8.0:
				bank_cmd_deg = clampf(bank_cmd_deg, -5.0, 5.0)
				fd_bank_cmd_deg = bank_cmd_deg
			thr_override = 0.0
			var flare_vs := clampf(-0.7 - (agl_fl / 16.0) * 1.9, -2.8, -0.7)
			want_pitch_deg = clampf(_vs_to_pitch_deg(fm, flare_vs, vs_mps), 1.5, 11.0)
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
	var pitch_rate_cmd := clampf(pitch_err_rad * 1.55, -0.45, 0.45)
	var q_err := pitch_rate_cmd - q_body_rad
	if absf(_prev_out_p) < 0.78:
		_i_pitch = clampf(_i_pitch + pitch_err_rad * dt, -0.35, 0.35)
	var out_pitch := (q_err * 0.88 + _i_pitch * 0.48 + (1.0 / maxf(cos(deg_to_rad(cur_bank_deg)), 0.5) - 1.0) * 0.32) * (spd_scale / elev_auth)
	out_pitch = clampf(out_pitch, -0.82, 0.82)
	_prev_out_p = lerpf(_prev_out_p, out_pitch, clampf(dt * 10.0, 0.0, 1.0))

	# --- 6) Autothrottle (A/T) Hız PID ---
	var out_thr := fm.throttle
	if thr_override >= 0.0:
		out_thr = lerpf(fm.throttle, thr_override, clampf(dt * 1.6, 0.0, 1.0))
	elif at_on:
		var spd_err := target_ias_kt - fm.out_ias_kt
		if absf(out_thr - 0.5) < 0.48:
			_i_spd = clampf(_i_spd + spd_err * dt * 0.008, -0.25, 0.25)
		var ff := 0.56 if str(spec.get("engine", "prop")) == "prop" else 0.48
		out_thr = clampf(ff + spd_err * 0.018 + _i_spd, 0.05, 0.96)

	_prev_alt_err = target_alt_ft - alt_ft
	_prev_hdg = fm.heading_deg()

	return {
		"override": true,
		"pitch": _prev_out_p,
		"roll": _prev_out_r,
		"yaw": clampf(-fm.out_beta_deg * 0.035, -0.25, 0.25), # Hafif Yaw Damper (YD)
		"throttle": out_thr,
	}


func _vs_to_pitch_deg(fm: JSBSimClient, vs_cmd_mps: float, cur_vs_mps: float) -> float:
	var spd := maxf(fm.out_speed, 35.0)
	var gamma_deg := rad_to_deg(asin(clampf(vs_cmd_mps / spd, -0.35, 0.35)))
	var trim_aoa := clampf(fm.out_aoa_deg, -2.0, 8.0)
	var vs_corr := clampf((vs_cmd_mps - cur_vs_mps) * 0.55, -5.0, 5.0)
	return clampf(gamma_deg + trim_aoa * 0.65 + vs_corr * 0.5, -12.0, 16.0)
