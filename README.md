# SkylineSim — 6-DOF Flight Simulator (Linux Desktop & Android Mobile)

Godot 4.4.1 (**GL Compatibility / OpenGL 3.3 / GLES3**) görsel katmanı üzerinde çift motorlu gerçekçi uçuş simülatörü:
- **Masaüstü (Linux):** NASA/FlightGear onaylı C++ **JSBSim 1.3.3** (120 Hz lockstep UDP köprüsü, ~0.28 ms/adım) — Python venv yoksa otomatik olarak dahili PFM motoruna geçer.
- **Mobil (Android APK):** Dahili saf GDScript **240 Hz 13-Elemanlı PFM** (`AeroModel`, ~0.8 ms/kare) — harici Python/JSBSim kurulumu gerekmez.

## Öne Çıkan Özellikler
- **12 Uçak Filosu:** `Kırlangıç 172P`, `Şahin P-51D`, `Bora T-38`, `Akro T-6`, `Kargo DHC-6`, `F-16 Falcon`, `F-15 Eagle`, `X-15 Rocket`, `B747 Jumbo`, `Concorde SST`, `F-104 Starfighter`, `A-4 Skyhawk`
- **Gerçek İstanbul–Eskişehir Haritası (236×238 km):** AWS Terrarium DEM (512×512) + Sentinel-2 uydu kaplamaları + yüksek çözünürlüklü havalimanı yamaları + 3 tam 3B havalimanı (`LTFJ`, `LTBY`, `LTBI`)
- **MIL-STD-1787 HUD:** Kırpılmış Pitch Ladder, Flight Path Marker (FPM), AoA E-Bracket, IAS/ALT şeritleri, pusula, bank yayı, spin kurtarma uyarısı, minimap, Declutter (`FULL`/`CLEAN`/`OFF`) ve renk seçimi
- **Hareketli Kontrol Yüzeyleri:** Aileron, flap, elevator/elevon, rudder, speedbrake, katlanır iniş takımı, pervane devri, jet afterburner alevi
- **Mobil Uyarlamalar (Android):**
  - S13 Scandinavian Cockpit tasarımlı çoklu dokunmatik (**multi-touch**) kontroller: dikey gaz quadrant'ı (WE/AB kademeli), yaylı sanal lövye (Pitch/Roll), yaylı Rudder pedalları, isteğe bağlı **Eğim/Gyro** modu
  - Sistem düğmeleri: `[TAKIM]`, `[F-]`/`[F+]`, `[H.FRN]`, `[FREN]`, `[TRİM]`, `[SIM/AST]`, `[HUD]`, `[CAM]`, `[II]`
  - Boş gökyüzünde sürükleyerek F1 kokpit bakışı / F2 orbit kamera + çift parmak pinch zoom
  - Menüde ve duraklatma ekranında **↻ GÜNCELLE** butonu: Google Drive üzerinden `version.json` kontrolü yapar ve yeni APK varsa doğrudan indirir.
- **60 Hz Kara Kutu Telemetri Kaydı:** Masaüstünde `res://logs/*.csv`, Android'de `user://logs/*.csv`

## Masaüstü Kontrolleri
- **Uçuş:** `W / S` (`↑ / ↓`) Pitch · `A / D` (`← / →`) Roll · `Q / E` Rudder · `Shift / Ctrl` (`PgUp/PgDn`) Gaz · `[ / ]` Pervane RPM · `M` Fare lövyesi · `I` Pitch ters
- **Trim:** `Alt + WASD / QE` · `Alt + T` Sıfırla · `Alt + 6` P-51 kalkış trimi
- **Sistemler:** `G` İniş takımı · `F` Flap indir / `V` Flap topla · `B` Hava freni · `Space` Teker freni · `Z / X` Diferansiyel fren · `H` SIM/ASSIST · `N` Hava durumu
- **Kamera & Arayüz:** `F1` Kokpit · `F2` Orbit · `F3` Flyby · `F4` Takip · `F5` Burun · `C` Sırala · `U` Declutter · `Y` HUD rengi · `K` Tuş rehberi · `0` Telemetri kaydı · `F10` Dokunmatik önizleme · `R` Pist · `T` Havada · `Esc` Duraklat

## Doğrulama Testleri
```bash
# Saf GDScript PFM 240Hz doğrulaması (12 uçak)
godot4 --headless --path . -s tests/test_pfm.gd

# Mobil entegrasyon (dual-backend, TouchControls, AppUpdater, MenuUI)
godot4 --headless --path . -s tests/test_mobile.gd

# Masaüstü JSBSim doğrulaması (opsiyonel .venv)
.venv/bin/python tests/test_jsbsim_validation.py
```

## Android APK Derleme & Drive Yayınlama
```bash
# Tek komutla sürüm artır, APK derle ve Google Drive'a yükle:
./tools/publish_drive.sh 2 "1.1.0" "Sürüm notları..."
```

> **Android Kurulum Notu:** İlk kurulumda Android *"Bilinmeyen kaynaklardan uygulama yükle"* izni isteyebilir. Menüdeki **↻ GÜNCELLE** butonu `version.json` dosyasını kontrol eder; yeni sürüm bulunduğunda **İNDİR VE YÜKLE** ile en güncel APK'yı doğrudan Google Drive'dan indirir.
