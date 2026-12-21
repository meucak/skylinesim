class_name AircraftRig
extends Node3D
## Sculta .glb yükleyici + GERÇEK JSBSim hareketli kontrol yüzeyleri:
## Aileron (L/R), Flap (L/R), Elevator, Rudder, Airbrake/Speedbrake (L/R), Katlanır İniş Takımı, Pervane, AB.

var model_root: Node3D
var cockpit_root: CockpitBuilder
var prop_pivots: Array[Node3D] = []
var burner_nodes: Array[Node3D] = []
var gear_node: Node3D
var _gear_base_y := 0.0
var is_jet := false
var retractable := false

# Hareketli kontrol yüzeyi pivotları (Godot -Z ileri, +Y yukarı, +X sağ)
var ail_l_pv: Node3D
var ail_r_pv: Node3D
var flap_l_pv: Node3D
var flap_r_pv: Node3D
var elev_pv: Node3D
var elev_l_pv: Node3D
var elev_r_pv: Node3D
var rud_pv: Node3D
var rud_r_pv: Node3D
var elevon_delta := false
var sb_l_pv: Node3D
var sb_r_pv: Node3D


func load_aircraft(spec: Dictionary) -> void:
	for c in get_children():
		c.queue_free()
	cockpit_root = null
	prop_pivots.clear()
	burner_nodes.clear()
	gear_node = null
	ail_l_pv = null; ail_r_pv = null
	flap_l_pv = null; flap_r_pv = null
	elev_pv = null; elev_l_pv = null; elev_r_pv = null
	rud_pv = null; rud_r_pv = null
	elevon_delta = false
	sb_l_pv = null; sb_r_pv = null
	is_jet = str(spec["engine"]) == "jet"
	retractable = bool(spec["retractable_gear"])

	var ps: PackedScene = load(str(spec["model"]))
	if ps == null:
		return
	model_root = ps.instantiate() as Node3D
	model_root.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	add_child(model_root)

	for pname in spec["props"]:
		var node := model_root.find_child(str(pname), true, false) as MeshInstance3D
		if node == null or node.mesh == null:
			continue
		var aabb := node.mesh.get_aabb()
		var center := aabb.position + aabb.size * 0.5
		var parent := node.get_parent()
		var pivot := Node3D.new()
		pivot.name = str(pname) + "_pivot"
		pivot.position = node.position + center
		parent.add_child(pivot)
		parent.remove_child(node)
		pivot.add_child(node)
		node.position = -center
		prop_pivots.append(pivot)

	for bname in spec["burners"]:
		var bnode := model_root.find_child(str(bname), true, false) as MeshInstance3D
		if bnode == null or bnode.mesh == null:
			continue
		var bb := bnode.mesh.get_aabb()
		# Pivot'u nozül ağzına (max_x, merkez y/z) yerleştir — böylece scale artınca alev arkaya KAYMAZ!
		var nozzle_local := Vector3(
			bb.position.x + bb.size.x,
			bb.position.y + bb.size.y * 0.5,
			bb.position.z + bb.size.z * 0.5
		)
		var bparent := bnode.get_parent()
		var bpivot := Node3D.new()
		bpivot.name = str(bname) + "_pivot"
		bpivot.position = bnode.position + nozzle_local
		bparent.add_child(bpivot)
		bparent.remove_child(bnode)
		bpivot.add_child(bnode)
		bnode.position = -nozzle_local
		burner_nodes.append(bpivot)

	var gn := model_root.find_child("gear", true, false) as Node3D
	if gn != null:
		gear_node = gn
		_gear_base_y = gn.position.y

	_attach_control_surfaces(spec)

	# 3B Kokpit (F1 kokpit kamerasında aktif, dış kameralarda gizli!)
	cockpit_root = CockpitBuilder.new()
	cockpit_root.name = "cockpit_3d"
	cockpit_root.position = Vector3(spec["cockpit_pos"])
	cockpit_root.build(spec)
	cockpit_root.visible = false
	add_child(cockpit_root)


func _make_hinged_panel(pivot_pos: Vector3, panel_size: Vector3, panel_offset: Vector3, col: Color, name_: String) -> Node3D:
	var pv := Node3D.new()
	pv.name = name_
	pv.position = pivot_pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = panel_size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.35
	mat.metallic = 0.25
	mi.material_override = mat
	mi.position = panel_offset
	pv.add_child(mi)
	add_child(pv)
	return pv


func _attach_control_surfaces(spec: Dictionary) -> void:
	var id := str(spec["id"])
	var c_accent := Color(0.83, 0.69, 0.22)  # S13 gold kontrol yüzeyi kenar rengi
	var c_flap := Color(0.22, 0.25, 0.30)
	var c_sb := Color(0.86, 0.26, 0.18)

	# Uçak başına .glb geometrisine tam oturan menteşe konumları (Godot -Z ileri)
	var cfg := {
		"cessna_172": {"wy": 2.04, "wz": 0.40, "ax": 3.85, "aw": 2.25, "fx": 1.65, "fw": 1.85, "ez": 4.32, "ey": 1.66, "ew": 3.10, "rz": 4.38, "ry": 2.22, "rh": 1.15, "sby": 1.75, "sbz": 1.25},
		"mustang_p51": {"wy": 1.18, "wz": 0.68, "ax": 3.95, "aw": 2.15, "fx": 1.72, "fw": 2.00, "ez": 4.82, "ey": 1.66, "ew": 3.30, "rz": 4.95, "ry": 2.28, "rh": 1.25, "sby": 1.15, "sbz": 1.35},
		"jet_trainer": {"wy": 1.32, "wz": 1.92, "ax": 3.10, "aw": 1.65, "fx": 1.48, "fw": 1.45, "ez": 5.05, "ey": 1.34, "ew": 2.90, "rz": 5.55, "ry": 2.65, "rh": 1.65, "sby": 1.55, "sbz": 1.85},
		"stunt_extra": {"wy": 1.32, "wz": 0.44, "ax": 2.85, "aw": 1.95, "fx": 1.22, "fw": 1.15, "ez": 3.72, "ey": 1.48, "ew": 2.75, "rz": 3.92, "ry": 2.08, "rh": 1.20, "sby": 1.45, "sbz": 1.10},
		"cargo_twin": {"wy": 2.86, "wz": 0.60, "ax": 5.75, "aw": 2.90, "fx": 2.65, "fw": 2.85, "ez": 6.82, "ey": 4.72, "ew": 5.20, "rz": 6.55, "ry": 3.62, "rh": 2.00, "sby": 2.00, "sbz": 1.65},
		"f16_falcon": {"wy": 1.46, "wz": 3.22, "fy": 1.47, "fz": 3.44, "ax": 3.30, "aw": 1.65, "fx": 1.65, "fw": 1.45, "ez": 6.53, "ey": 1.37, "ew": 4.50, "rz": 6.45, "ry": 3.05, "rh": 2.30, "sby": 1.48, "sbz": 4.20},
		"f15_eagle": {"wy": 1.85, "wz": 5.16, "fy": 1.87, "fz": 5.19, "ax": 4.60, "aw": 2.45, "fx": 2.25, "fw": 2.15, "ez": 9.22, "ey": 1.70, "ew": 7.50, "rz": 8.76, "ry": 3.60, "rh": 2.65, "rud_x": 1.36, "sby": 2.15, "sbz": 3.40},
		"x15_rocket": {"wy": 1.37, "wz": 3.88, "fy": 1.37, "fz": 3.99, "ax": 2.35, "aw": 1.55, "fx": 1.25, "fw": 1.00, "ez": 7.19, "ey": 1.13, "ew": 4.50, "rz": 7.34, "ry": 2.55, "rh": 1.65, "sby": 1.38, "sbz": 5.10},
		"b747_jumbo": {"wy": 3.04, "wz": 5.58, "fy": 2.38, "fz": 4.20, "ax": 8.80, "aw": 3.80, "fx": 4.20, "fw": 4.40, "ez": 13.17, "ey": 3.40, "ew": 9.20, "rz": 13.06, "ry": 5.30, "rh": 4.20, "sby": 2.85, "sbz": 3.50},
		"concorde_sst": {"wy": 1.69, "wz": 11.52, "ax": 4.75, "aw": 2.40, "fx": 2.25, "fw": 2.15, "ez": 11.51, "ey": 1.72, "ew": 2.15, "elevon_delta": true, "rz": 13.34, "ry": 3.75, "rh": 2.90, "sby": 1.98, "sbz": 4.80},
		"f104_starfighter": {"wy": 1.25, "wz": 3.20, "fy": 1.46, "fz": 3.43, "ax": 2.35, "aw": 1.40, "fx": 1.15, "fw": 1.10, "ez": 8.04, "ey": 4.02, "ew": 3.20, "rz": 8.18, "ry": 2.90, "rh": 2.10, "sby": 1.48, "sbz": 4.10},
		"a4_skyhawk": {"wy": 1.28, "wz": 3.75, "fy": 1.28, "fz": 3.73, "ax": 2.95, "aw": 1.85, "fx": 1.35, "fw": 1.45, "ez": 6.00, "ey": 1.94, "ew": 3.90, "rz": 5.93, "ry": 3.10, "rh": 2.20, "sby": 1.62, "sbz": 3.40},
		"f22_raptor": {"wy": 1.50, "wz": 4.25, "fy": 1.50, "fz": 4.35, "ax": 4.65, "aw": 2.40, "fx": 2.15, "fw": 1.90, "ez": 8.45, "ey": 1.46, "ew": 5.80, "rz": 8.35, "ry": 3.30, "rh": 2.35, "rud_x": 1.55, "sby": 1.60, "sbz": 4.00},
		"airbus_a320": {"wy": 2.80, "wz": 4.45, "fy": 2.80, "fz": 3.15, "ax": 12.2, "aw": 4.60, "fx": 5.80, "fw": 5.20, "ez": 17.4, "ey": 3.98, "ew": 9.80, "rz": 17.6, "ry": 7.80, "rh": 5.20, "sby": 3.60, "sbz": 3.20},
		"c130_hercules": {"wy": 4.80, "wz": 1.55, "fy": 4.80, "fz": 1.95, "ax": 15.2, "aw": 5.60, "fx": 6.80, "fw": 6.00, "ez": 14.3, "ey": 4.40, "ew": 13.0, "rz": 14.6, "ry": 8.20, "rh": 6.00, "sby": 2.80, "sbz": 2.00},
		"f4_phantom": {"wy": 1.38, "wz": 3.65, "fy": 1.38, "fz": 3.55, "ax": 3.40, "aw": 1.75, "fx": 1.90, "fw": 1.45, "ez": 8.35, "ey": 1.25, "ew": 5.20, "rz": 8.55, "ry": 3.65, "rh": 2.50, "sby": 1.60, "sbz": 3.80},
	}
	var c: Dictionary = cfg.get(id, cfg["mustang_p51"])
	var wy: float = c["wy"]
	var wz: float = c["wz"]
	var fy: float = float(c.get("fy", wy - 0.02))
	var fz: float = float(c.get("fz", wz + 0.02))
	var ax: float = c["ax"]
	var aw: float = c["aw"]
	var fx: float = c["fx"]
	var fw: float = c["fw"]

	# Ailerons (dış kanat arka kenar)
	ail_l_pv = _make_hinged_panel(Vector3(-ax, wy, wz), Vector3(aw, 0.08, 0.36), Vector3(0, 0, 0.18), c_accent, "ail_l")
	ail_r_pv = _make_hinged_panel(Vector3( ax, wy, wz), Vector3(aw, 0.08, 0.36), Vector3(0, 0, 0.18), c_accent, "ail_r")

	# Flaps (iç kanat arka kenar)
	if (spec["flap_stages"] as Array).size() > 1:
		flap_l_pv = _make_hinged_panel(Vector3(-fx, fy, fz), Vector3(fw, 0.08, 0.44), Vector3(0, 0, 0.22), c_flap, "flap_l")
		flap_r_pv = _make_hinged_panel(Vector3( fx, fy, fz), Vector3(fw, 0.08, 0.44), Vector3(0, 0, 0.22), c_flap, "flap_r")

	# Elevator (yatay kuyruk arka kenar) veya kuyruksuz delta iç elevonları (Concorde)
	elevon_delta = bool(c.get("elevon_delta", false))
	if elevon_delta:
		elev_l_pv = _make_hinged_panel(Vector3(-fx, float(c["ey"]), float(c["ez"])), Vector3(float(c["ew"]), 0.08, 0.40), Vector3(0, 0, 0.20), c_accent, "elev_l")
		elev_r_pv = _make_hinged_panel(Vector3( fx, float(c["ey"]), float(c["ez"])), Vector3(float(c["ew"]), 0.08, 0.40), Vector3(0, 0, 0.20), c_accent, "elev_r")
	else:
		elev_pv = _make_hinged_panel(Vector3(0, float(c["ey"]), float(c["ez"])), Vector3(float(c["ew"]), 0.075, 0.38), Vector3(0, 0, 0.19), c_accent, "elev")

	# Rudder (tek orta dikey kuyruk veya F-15 çift dikey kuyruk)
	var rud_x: float = float(c.get("rud_x", 0.0))
	if rud_x > 0.01:
		rud_pv = _make_hinged_panel(Vector3(-rud_x, float(c["ry"]), float(c["rz"])), Vector3(0.09, float(c["rh"]), 0.46), Vector3(0, 0, 0.23), c_accent, "rud_l")
		rud_r_pv = _make_hinged_panel(Vector3( rud_x, float(c["ry"]), float(c["rz"])), Vector3(0.09, float(c["rh"]), 0.46), Vector3(0, 0, 0.23), c_accent, "rud_r")
	else:
		rud_pv = _make_hinged_panel(Vector3(0, float(c["ry"]), float(c["rz"])), Vector3(0.09, float(c["rh"]), 0.46), Vector3(0, 0, 0.23), c_accent, "rud")

	# Speedbrake / Airbrake (gövde yan panelleri)
	sb_l_pv = _make_hinged_panel(Vector3(-0.62, float(c["sby"]), float(c["sbz"])), Vector3(0.06, 0.42, 0.95), Vector3(0, 0, 0.46), c_sb, "sb_l")
	sb_r_pv = _make_hinged_panel(Vector3( 0.62, float(c["sby"]), float(c["sbz"])), Vector3(0.06, 0.42, 0.95), Vector3(0, 0, 0.46), c_sb, "sb_r")


func set_cockpit_hidden(in_cockpit: bool) -> void:
	if cockpit_root != null:
		cockpit_root.visible = in_cockpit
	if model_root == null:
		return
	for n in ["canopy", "fuselage"]:
		var nd := model_root.find_child(n, true, false) as Node3D
		if nd != null:
			nd.visible = not in_cockpit


func update_cockpit(fm: JSBSimClient, dt: float) -> void:
	if cockpit_root != null and cockpit_root.visible:
		cockpit_root.update_instruments(fm, dt)


func sync_gear(gear_pos: float) -> void:
	if gear_node != null and retractable:
		gear_node.visible = gear_pos > 0.12
		gear_node.position.y = _gear_base_y + (1.0 - gear_pos) * 1.15


func animate(
	rpm_norm: float,
	ab_level: float,
	gear_pos: float,
	dt: float,
	ail_l_rad := 0.0,
	ail_r_rad := 0.0,
	elev_rad := 0.0,
	rud_rad := 0.0,
	flap_deg := 0.0,
	sb_pos := 0.0
) -> void:
	# Gerçek RPM oranıyla pervane dönüşü
	var spin_rps := 3.0 + clampf(rpm_norm, 0.0, 1.2) * 32.0
	for pv in prop_pivots:
		pv.rotation.x += spin_rps * TAU * dt

	# Katlanır iniş takımı (yuva içine pürüzsüz toplanma)
	if gear_node != null and retractable:
		gear_node.visible = gear_pos > 0.12
		gear_node.position.y = _gear_base_y + (1.0 - gear_pos) * 1.15

	# Jet afterburner alevi
	for bn in burner_nodes:
		var active := ab_level > 0.05
		bn.visible = active
		if active:
			var sc := clampf(0.45 + ab_level * 1.65 + randf_range(-0.1, 0.1), 0.25, 2.5)
			bn.scale = Vector3(sc, 0.85 + ab_level * 0.3, 0.85 + ab_level * 0.3)

	# Gerçek JSBSim kontrol yüzeyi animasyonları
	if elevon_delta:
		var ev_l := clampf((elev_rad + ail_l_rad) * 1.25, -0.55, 0.55)
		var ev_r := clampf((elev_rad + ail_r_rad) * 1.25, -0.55, 0.55)
		if ail_l_pv != null:
			ail_l_pv.rotation.x = ev_l
		if ail_r_pv != null:
			ail_r_pv.rotation.x = ev_r
		if elev_l_pv != null:
			elev_l_pv.rotation.x = ev_l
		if elev_r_pv != null:
			elev_r_pv.rotation.x = ev_r
	else:
		if ail_l_pv != null:
			ail_l_pv.rotation.x = clampf(ail_l_rad * 1.4, -0.55, 0.55)
		if ail_r_pv != null:
			ail_r_pv.rotation.x = clampf(ail_r_rad * 1.4, -0.55, 0.55)
		if elev_pv != null:
			elev_pv.rotation.x = clampf(elev_rad * 1.4, -0.55, 0.55)
	if flap_l_pv != null and flap_r_pv != null:
		var fd := clampf(deg_to_rad(flap_deg), 0.0, 0.92)
		flap_l_pv.rotation.x = fd
		flap_r_pv.rotation.x = fd
	if rud_pv != null:
		rud_pv.rotation.y = clampf(-rud_rad * 1.4, -0.60, 0.60)
	if rud_r_pv != null:
		rud_r_pv.rotation.y = clampf(-rud_rad * 1.4, -0.60, 0.60)
	if sb_l_pv != null and sb_r_pv != null:
		var sba := clampf(sb_pos, 0.0, 1.0) * 0.92
		sb_l_pv.rotation.y = -sba
		sb_r_pv.rotation.y = sba
