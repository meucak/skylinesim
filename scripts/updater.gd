class_name AppUpdater
extends CanvasLayer
## S13 Scandinavian Cockpit — Google Drive otomatik sürüm kontrolü ve güncelleme modalı.
## Akış:
##   1. Kullanıcı "GÜNCELLE" butonuna basar -> modal açılır ve Drive'daki version.json okunur.
##   2. Daha yüksek sürüm kodu varsa sürüm notları + "İNDİR VE YÜKLE" butonu gösterilir.
##   3. "İNDİR VE YÜKLE" doğrudan Google Drive APK indirme bağlantısını sistem tarayıcısında /
##      Android İndirme Yöneticisinde açar (Android 7–16 FileProvider uyumlu, sıfır crash!).

const CURRENT_CODE := 5
const CURRENT_NAME := "3.0.4"

# Gerçek Google Drive ID'leri (publish_drive.sh ile otomatik güncellenir)
const DRIVE_FOLDER_URL := "https://drive.google.com/drive/folders/1zcr90E3t6xZNA1iYg3tFj3kgceuucTsL"
const VERSION_URL := "https://drive.usercontent.google.com/download?id=1oFtw-5VofnY3BT9r-aG4bvQJ7_-KyMSn&export=download&confirm=t"
const APK_FALLBACK_URL := "https://drive.usercontent.google.com/download?id=1XWf51lvSDYWWwhBze-MpdDlYN8IWGKRf&export=download&confirm=t"

const C_PANEL := Color("111317f5")
const C_ELEV := Color("1a1d23")
const C_BORDER := Color("252a33")
const C_INK := Color("f2f4f7")
const C_MUTED := Color("8e96a4")
const C_GOLD := Color("d4af37")
const C_GREEN := Color("3bff73")
const C_AMBER := Color("ffae28")
const C_RED := Color("ff4d4d")
const C_VOID := Color("060708")

var _panel: PanelContainer
var _lbl_ver: Label
var _lbl_status: Label
var _lbl_notes: Label
var _bar: ProgressBar
var _btn_primary: Button
var _btn_drive: Button
var _http: HTTPRequest

var _busy := false
var _remote_url := ""
var _remote_name := ""
var _remote_code := 0
var _update_found := false


func _ready() -> void:
	layer = 40
	visible = false
	_build_ui()
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.max_redirects = 10
	_http.timeout = 15.0
	_http.request_completed.connect(_on_check_done)
	add_child(_http)


func _box(bg: Color, border := C_BORDER, bw := 1, rad := 2, px := 16, py := 12) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(rad)
	sb.content_margin_left = px
	sb.content_margin_right = px
	sb.content_margin_top = py
	sb.content_margin_bottom = py
	return sb


func _build_ui() -> void:
	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.025, 0.032, 0.72)
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(460, 0)
	var psb := _box(C_PANEL, C_GOLD, 1, 2, 26, 22)
	psb.border_width_top = 3
	_panel.add_theme_stylebox_override("panel", psb)
	center.add_child(_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	_panel.add_child(vb)

	var hdr := Label.new()
	hdr.text = "GÜNCELLEME MERKEZİ · GOOGLE DRIVE"
	hdr.add_theme_font_size_override("font_size", 11)
	hdr.add_theme_color_override("font_color", C_GOLD)
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(hdr)

	var title := Label.new()
	title.text = "SKYLINE SIM"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", C_INK)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)

	_lbl_ver = Label.new()
	_lbl_ver.text = "Kurulu sürüm: v%s (yapı %d)" % [CURRENT_NAME, CURRENT_CODE]
	_lbl_ver.add_theme_font_size_override("font_size", 12)
	_lbl_ver.add_theme_color_override("font_color", C_MUTED)
	_lbl_ver.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_lbl_ver)

	var sep := ColorRect.new()
	sep.color = C_BORDER
	sep.custom_minimum_size = Vector2(0, 1)
	vb.add_child(sep)

	_lbl_status = Label.new()
	_lbl_status.text = "Drive üzerinden en son sürüm kontrol ediliyor…"
	_lbl_status.add_theme_font_size_override("font_size", 14)
	_lbl_status.add_theme_color_override("font_color", C_INK)
	_lbl_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_lbl_status)

	_bar = ProgressBar.new()
	_bar.indeterminate = true
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 8)
	_bar.visible = false
	vb.add_child(_bar)

	_lbl_notes = Label.new()
	_lbl_notes.add_theme_font_size_override("font_size", 12)
	_lbl_notes.add_theme_color_override("font_color", C_MUTED)
	_lbl_notes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_notes.visible = false
	vb.add_child(_lbl_notes)

	_btn_primary = Button.new()
	_btn_primary.text = "TEKRAR KONTROL ET"
	_btn_primary.custom_minimum_size = Vector2(0, 48)
	_btn_primary.add_theme_font_size_override("font_size", 14)
	_btn_primary.add_theme_stylebox_override("normal", _box(C_GOLD, C_GOLD, 1, 2))
	_btn_primary.add_theme_stylebox_override("hover", _box(Color("e2c155"), C_GOLD, 1, 2))
	_btn_primary.add_theme_stylebox_override("pressed", _box(Color("b89427"), C_GOLD, 1, 2))
	_btn_primary.add_theme_color_override("font_color", C_VOID)
	_btn_primary.add_theme_color_override("font_hover_color", C_VOID)
	_btn_primary.add_theme_color_override("font_pressed_color", C_VOID)
	_btn_primary.pressed.connect(_on_primary_pressed)
	vb.add_child(_btn_primary)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	vb.add_child(row)

	_btn_drive = Button.new()
	_btn_drive.text = "DRIVE KLASÖRÜ"
	_btn_drive.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_drive.custom_minimum_size = Vector2(0, 44)
	_btn_drive.add_theme_font_size_override("font_size", 12)
	_btn_drive.add_theme_stylebox_override("normal", _box(C_ELEV, C_BORDER, 1, 2))
	_btn_drive.add_theme_stylebox_override("hover", _box(Color("232730"), C_GOLD, 1, 2))
	_btn_drive.add_theme_color_override("font_color", C_INK)
	_btn_drive.pressed.connect(_open_drive_folder)
	row.add_child(_btn_drive)

	var btn_close := Button.new()
	btn_close.text = "KAPAT"
	btn_close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_close.custom_minimum_size = Vector2(0, 44)
	btn_close.add_theme_font_size_override("font_size", 12)
	btn_close.add_theme_stylebox_override("normal", _box(C_ELEV, C_BORDER, 1, 2))
	btn_close.add_theme_stylebox_override("hover", _box(Color("232730"), C_MUTED, 1, 2))
	btn_close.add_theme_color_override("font_color", C_MUTED)
	btn_close.pressed.connect(func():
		if _busy:
			_http.cancel_request()
			_busy = false
		visible = false)
	row.add_child(btn_close)


func open_and_check() -> void:
	visible = true
	start_check()


func start_check() -> void:
	if _busy or _lbl_status == null:
		return
	if "__VERSION_ID__" in VERSION_URL:
		_lbl_status.text = "Drive güncelleme bağlantısı henüz ayarlanmadı.\nDrive klasörünü açıp en son APK'yı indirebilirsiniz."
		_lbl_status.add_theme_color_override("font_color", C_AMBER)
		_btn_primary.text = "DRIVE KLASÖRÜNÜ AÇ"
		_update_found = false
		return

	_busy = true
	_update_found = false
	_bar.visible = true
	_lbl_notes.visible = false
	_btn_primary.disabled = true
	_btn_primary.text = "KONTROL EDİLİYOR…"
	_lbl_status.text = "Google Drive sürüm bilgisi alınıyor…"
	_lbl_status.add_theme_color_override("font_color", C_INK)

	var sep := "&" if "?" in VERSION_URL else "?"
	var url := VERSION_URL + "%st=%d" % [sep, Time.get_unix_time_from_system()]
	var headers := PackedStringArray([
		"Cache-Control: no-cache",
		"Pragma: no-cache",
		"User-Agent: SkylineSim/%s (%s)" % [CURRENT_NAME, OS.get_name()],
	])
	var err := _http.request(url, headers)
	if err != OK:
		_finish_error("Bağlantı başlatılamadı (hata %d)." % err)


func _on_check_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	_bar.visible = false
	_btn_primary.disabled = false

	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_finish_error("Google Drive'a ulaşılamadı (sonuç %d, HTTP %d).\nİnternet bağlantınızı kontrol edin." % [result, code])
		return

	var text := body.get_string_from_utf8()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		_finish_error("Sürüm manifesti okunamadı.")
		return

	var d: Dictionary = parsed
	_remote_code = int(d.get("versionCode", d.get("code", 0)))
	_remote_name = str(d.get("versionName", d.get("name", str(_remote_code))))
	_remote_url = str(d.get("apkUrl", d.get("url", APK_FALLBACK_URL)))
	var notes := str(d.get("notes", ""))
	var size_mb := float(d.get("sizeMb", 0.0))

	if _remote_code <= 0:
		_finish_error("Geçersiz sürüm bilgisi alındı.")
		return

	if _remote_code > CURRENT_CODE:
		_update_found = true
		var size_txt := (" (%.1f MB)" % size_mb) if size_mb > 0.1 else ""
		_lbl_status.text = "YENİ SÜRÜM MEVCUT: v%s%s\n(Kurulu: v%s)" % [_remote_name, size_txt, CURRENT_NAME]
		_lbl_status.add_theme_color_override("font_color", C_GOLD)
		if notes != "":
			_lbl_notes.text = "Değişiklikler:\n" + notes
			_lbl_notes.visible = true
		_btn_primary.text = "İNDİR VE YÜKLE (v%s)" % _remote_name
	else:
		_update_found = false
		_lbl_status.text = "✓ Güncelsiniz! (v%s · yapı %d)\nDrive'daki en son sürüm zaten kurulu." % [CURRENT_NAME, CURRENT_CODE]
		_lbl_status.add_theme_color_override("font_color", C_GREEN)
		if notes != "":
			_lbl_notes.text = "Son sürüm notu:\n" + notes
			_lbl_notes.visible = true
		_btn_primary.text = "TEKRAR KONTROL ET"


func _finish_error(msg: String) -> void:
	_busy = false
	_bar.visible = false
	_btn_primary.disabled = false
	_update_found = false
	_lbl_status.text = msg
	_lbl_status.add_theme_color_override("font_color", C_RED)
	_btn_primary.text = "TEKRAR DENE"


func _on_primary_pressed() -> void:
	if _update_found and _remote_url != "" and not ("__APK_ID__" in _remote_url):
		_lbl_status.text = "v%s indiriliyor…\nİndirme bitince bildirime dokunarak kurun." % _remote_name
		_lbl_status.add_theme_color_override("font_color", C_GREEN)
		OS.shell_open(_remote_url)
	elif "__VERSION_ID__" in VERSION_URL:
		_open_drive_folder()
	else:
		start_check()


func _open_drive_folder() -> void:
	if not ("__FOLDER_ID__" in DRIVE_FOLDER_URL):
		OS.shell_open(DRIVE_FOLDER_URL)
	else:
		_lbl_status.text = "Drive klasör bağlantısı henüz tanımlanmadı."
		_lbl_status.add_theme_color_override("font_color", C_AMBER)


func _unhandled_key_input(ev: InputEvent) -> void:
	if visible and ev is InputEventKey and ev.pressed and not ev.echo and ev.keycode == KEY_ESCAPE:
		visible = false
		get_viewport().set_input_as_handled()
