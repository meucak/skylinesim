class_name AvionicsTheme
extends RefCounted
## Açık kaynak havacılık HMI standardı:
## - Font: Airbus / ENAC B612 & B612 Mono (SIL OFL, github.com/polarsys/b612)
## - Renk Dili: Garmin G1000 / GFC 700 + FlyByWire A32NX (flyPadOS / FCU)
##   • Aktif otomasyon  : Fosfor Yeşili (#00E054)
##   • Armed / Hazır    : Beyaz (#F0F4F8)
##   • Seçili hedef bug : Camgöbeği / Cyan (#00D4FF)
##   • GPS / LNAV rota  : Magenta (#FF2EF0)
##   • Caution / Dikkat : Amber (#FFB020)
##   • Warning / DISC   : Kırmızı (#FF3B30)

const C_BG := Color("0a0d12")
const C_PANEL := Color("11161e")
const C_PANEL_ALPHA := Color(0.055, 0.075, 0.105, 0.88)
const C_BAR := Color(0.035, 0.047, 0.066, 0.92)
const C_ELEV := Color("19202b")
const C_BORDER := Color("2a3444")
const C_BORDER_HI := Color("43536b")

const C_INK := Color("f0f4f8")
const C_MUTED := Color("8896ab")
const C_ACTIVE := Color("00e054")     # Garmin/Airbus aktif yeşil
const C_ARMED := Color("f0f4f8")      # Armed beyaz
const C_CYAN := Color("00d4ff")       # Seçili hedef (HDG/ALT/SPD)
const C_MAGENTA := Color("ff2ef0")    # GPS / LNAV rota
const C_AMBER := Color("ffb020")      # Caution
const C_RED := Color("ff3b30")        # Warning / AP DISC

static var _font_ui: Font
static var _font_bold: Font
static var _font_mono: Font
static var _font_mono_bold: Font


static func font_ui() -> Font:
	if _font_ui == null:
		var p := "res://assets/fonts/B612-Regular.ttf"
		_font_ui = load(p) if ResourceLoader.exists(p) else ThemeDB.fallback_font
	return _font_ui


static func font_bold() -> Font:
	if _font_bold == null:
		var p := "res://assets/fonts/B612-Bold.ttf"
		_font_bold = load(p) if ResourceLoader.exists(p) else font_ui()
	return _font_bold


static func font_mono() -> Font:
	if _font_mono == null:
		var p := "res://assets/fonts/B612Mono-Regular.ttf"
		_font_mono = load(p) if ResourceLoader.exists(p) else font_ui()
	return _font_mono


static func font_mono_bold() -> Font:
	if _font_mono_bold == null:
		var p := "res://assets/fonts/B612Mono-Bold.ttf"
		_font_mono_bold = load(p) if ResourceLoader.exists(p) else font_mono()
	return _font_mono_bold


static func box(bg: Color, border := C_BORDER, bw := 1, rad := 3, px := 10, py := 6) -> StyleBoxFlat:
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


static func make_button(txt: String, bg := C_ELEV, border := C_BORDER, fg := C_INK, min_sz := Vector2(64, 34), fsz := 11, use_mono := false) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = min_sz
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", font_mono_bold() if use_mono else font_bold())
	b.add_theme_font_size_override("font_size", fsz)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", C_INK)
	b.add_theme_color_override("font_pressed_color", C_INK)
	b.add_theme_stylebox_override("normal", box(bg, border, 1, 3, 8, 4))
	b.add_theme_stylebox_override("hover", box(bg.lightened(0.14), C_CYAN, 1, 3, 8, 4))
	b.add_theme_stylebox_override("pressed", box(bg.darkened(0.14), C_ACTIVE, 1, 3, 8, 4))
	b.add_theme_stylebox_override("focus", box(bg, C_CYAN, 1, 3, 8, 4))
	return b
