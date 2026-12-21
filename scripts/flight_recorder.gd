class_name FlightRecorder
extends RefCounted
## 60 Hz vektörel uçuş telemetri kara kutusu (CSV).
## Konum, hız, yönelim, açısal hız, G, aerodinamik, girdiler, kontrol yüzeyi açıları, motor ve rüzgar.

const HEADER := "t,model,x,y,z,agl,vx,vy,vz,roll_deg,pitch_deg,yaw_deg,p_rad,q_rad,r_rad,ias_kt,tas_kt,mach,aoa_deg,beta_deg,g_z,on_ground,stall,throttle,prop_lever,in_pitch,in_roll,in_yaw,trim_e,trim_a,trim_r,ail_l_deg,ail_r_deg,elev_deg,rud_deg,flap_deg,gear_pos,sb_pos,brake_l,brake_r,rpm,mp_inhg,thrust_n,fuel_pct,temp_c,wind_x,wind_y,wind_z"

var recording := false
var elapsed_s := 0.0
var sample_count := 0
var last_path := ""
var last_status := ""
var status_timer := 0.0

var _file: FileAccess
var _accum := 0.0
const SAMPLE_DT := 1.0 / 60.0
const MAX_LOG_FILES := 100


func _resolve_log_dir() -> String:
	if OS.get_name() == "Android" or OS.get_name() == "iOS" or OS.has_feature("mobile"):
		var mob := ProjectSettings.globalize_path("user://logs")
		DirAccess.make_dir_recursive_absolute(mob)
		return mob
	if OS.has_feature("standalone"):
		var exe_logs := OS.get_executable_path().get_base_dir().path_join("logs")
		if DirAccess.make_dir_recursive_absolute(exe_logs) == OK:
			return exe_logs
		var fb := ProjectSettings.globalize_path("user://logs")
		DirAccess.make_dir_recursive_absolute(fb)
		return fb
	var dev_logs := ProjectSettings.globalize_path("res://logs")
	DirAccess.make_dir_recursive_absolute(dev_logs)
	return dev_logs


func _prune_old_logs(dir_abs: String) -> void:
	var da := DirAccess.open(dir_abs)
	if da == null:
		return
	var files: Array[String] = []
	da.list_dir_begin()
	var nm := da.get_next()
	while nm != "":
		if not da.current_is_dir() and nm.ends_with(".csv"):
			files.append(nm)
		nm = da.get_next()
	da.list_dir_end()
	files.sort()
	while files.size() >= MAX_LOG_FILES:
		var old_f: String = files.pop_front()
		da.remove(old_f)


func toggle(model_id: String) -> bool:
	if recording:
		stop()
	else:
		start(model_id)
	return recording


func start(model_id: String) -> void:
	if recording:
		return
	var dir_abs := _resolve_log_dir()
	var gdi := dir_abs.path_join(".gdignore")
	if not FileAccess.file_exists(gdi):
		var gf := FileAccess.open(gdi, FileAccess.WRITE)
		if gf != null:
			gf.close()
	_prune_old_logs(dir_abs)
	var dt_str := Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "_")
	var fname := "flight_%s_%s.csv" % [dt_str, model_id]
	last_path = dir_abs.path_join(fname)
	_file = FileAccess.open(last_path, FileAccess.WRITE)
	if _file == null:
		last_status = "KAYIT HATASI: DOSYA AÇILAMADI"
		status_timer = 3.5
		return
	_file.store_line(HEADER)
	recording = true
	elapsed_s = 0.0
	sample_count = 0
	_accum = SAMPLE_DT  # ilk örneği hemen yaz
	last_status = "● KAYIT BAŞLADI (%s) · [0] DURDUR" % fname
	status_timer = 2.5


func stop() -> void:
	if not recording:
		return
	recording = false
	if _file != null:
		_file.flush()
		_file.close()
		_file = null
	last_status = "LOG KAYDEDİLDİ: %d SATIR (%s)" % [sample_count, last_path.get_file()]
	status_timer = 4.0


func tick_status(dt: float) -> void:
	if status_timer > 0.0:
		status_timer = maxf(status_timer - dt, 0.0)


func record_step(fm: JSBSimClient, dt: float) -> void:
	if not recording or _file == null or fm == null:
		return
	elapsed_s += dt
	_accum += dt
	if _accum < SAMPLE_DT:
		return
	_accum -= SAMPLE_DT

	# Godot w_body = (wx=q, wy=-r, wz=-p) -> havacılık (p=roll+, q=pitch+, r=yaw+)
	var p_rad := -fm.w_body.z
	var q_rad := fm.w_body.x
	var r_rad := -fm.w_body.y
	var model_id := str(fm.spec.get("jsbsim_id", "unknown"))

	var row := "%.3f,%s,%.3f,%.3f,%.3f,%.2f,%.3f,%.3f,%.3f,%.2f,%.2f,%.2f,%.4f,%.4f,%.4f,%.2f,%.2f,%.3f,%.2f,%.2f,%.3f,%d,%d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.2f,%.2f,%.2f,%.2f,%.2f,%.3f,%.3f,%.2f,%.2f,%.1f,%.2f,%.1f,%.3f,%.1f,%.2f,%.2f,%.2f" % [
		elapsed_s, model_id,
		fm.pos.x, fm.pos.y, fm.pos.z, fm.out_agl,
		fm.vel.x, fm.vel.y, fm.vel.z,
		rad_to_deg(fm.roll_angle()), rad_to_deg(fm.pitch_angle()), fm.heading_deg(),
		p_rad, q_rad, r_rad,
		fm.out_ias_kt, fm.out_tas_kt, fm.out_mach,
		fm.out_aoa_deg, fm.out_beta_deg, fm.out_g,
		1 if fm.out_on_ground else 0,
		1 if fm.out_stall else 0,
		fm.throttle, fm.prop_lever,
		fm.in_pitch, fm.in_roll, fm.in_yaw,
		fm.trim_elev, fm.trim_ail, fm.trim_rud,
		rad_to_deg(fm.out_ail_l_rad), rad_to_deg(fm.out_ail_r_rad),
		rad_to_deg(fm.out_elev_rad), rad_to_deg(fm.out_rud_rad),
		fm.flaps_deg, fm.gear_pos, fm.out_sb_pos,
		maxf(fm.brake_l, 1.0 if fm.airbrake else 0.0),
		maxf(fm.brake_r, 1.0 if fm.airbrake else 0.0),
		fm.out_rpm, fm.out_mp_inhg, fm.out_thrust, fm.out_fuel_pct, fm.out_temp_c,
		fm.wind.x, fm.wind.y, fm.wind.z,
	]
	_file.store_line(row)
	sample_count += 1
