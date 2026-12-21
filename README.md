# SkylineSim v3.0.3 — 6-DOF Flight Simulator (Linux Desktop & Android Mobile)

Godot 4.4.1 (**GL Compatibility / OpenGL 3.3 / GLES3**) üzerinde çift motorlu gerçekçi uçuş simülatörü:
- **Masaüstü (Linux):** NASA/FlightGear onaylı C++ **JSBSim 1.3.3** (120 Hz lockstep UDP köprüsü, ~0.28 ms/adım) — Python venv yoksa otomatik olarak dahili PFM motoruna geçer.
- **Mobil (Android APK):** Dahili saf GDScript **240 Hz 13-Elemanlı PFM** (`AeroModel`).

## v3.0.3 Yenilikleri
- **Dinamik İrtifa Bazlı Arazi LOD & Kesintisiz Ufuk:** `cam.far` artık irtifaya göre dinamik ölçeklenir (alçakta 28–65 km, yüksekte **260 km**'ye kadar — ön taraftaki arazi asla kesilmez), yüksek irtifada (>3200 m) düşük poligonlu araziye geçilir ve mikro yamalar (>5500 m) gizlenir, alçakta yüksek çözünürlüğe döner; deniz düzlemi `440×440 km` ve kamerayı takip eder.
- **Dinamik UDP Portu & Sıfır Paket Çakışması:** `JSBSimClient` her oturum için boş localhost portu seçer ve `STEP` öncesi bayat paketleri temizler (çoklu pencere/test çakışması ve `A↔B` ışınlanma tamamen bitti).
- **P-51D Trim & X-15 Yakıt Düzeltmesi:** `_live_trim_p51d` daha hassas yatış trimi ile düz uçuşta kaymayı azaltır; `X-15` yakıt yüzdesi gerçek tank doluluğundan (`100%→0%`) hesaplanır.

## v3.0.2 Yenilikleri
- **Tam Kademeli PID Otopilot (`Autopilot`):** `AP`, `FD`, `A/T`, `ROL`, `HDG`, `LNAV` (XTE + dönüş önlemesi), `PIT`, `ALT` + `ALTS` yumuşak yakalama, `VS`, `FLCH`, `VNAV`, `APR/ILS` (`LTFJ 06L`, `LTBY 09`, `LTBI 09`), anti-windup, bumpless transfer, stall/Vne zarf koruması ve pilot override disconnect.
- **Açık Kaynak Aviyonik Arayüz:** Airbus/ENAC **`B612` & `B612 Mono`** fontları, Garmin G1000 üst FMA şeridi, açılır FlyByWire A32NX MCP/FCU paneli (`Alt+M`, varsayılan kapalı), flyPadOS EFB ana menü ve çakışmasız HUD (`1280×720` / `1366×768`).
- **JSBSim 1.3.3 Düzeltmeleri (16/16 Uçak Doğrulandı):** `fdm/overrides/f22/f22.xml` (temiz rate-damper + `alpha-cas` FBW), `fdm/overrides/C130/C130.xml` (4× `direct` thruster + `n2` devir), tüm yeni uçaklarda `do_trim(0)` (`1.00G`, `9–111 ms`), uçuş bazlı PFM 240Hz fallback.
- **Pist & Kayıt Güvenilirliği:** `LTFJ`/`LTBY`/`LTBI` pistleri arazi üçgenlerinin **+6.89 m..+13.16 m** üstünde; `FlightRecorder` `MAX_LOG_FILES=100`, standalone yazılabilir `logs/` dizini, anlık kayıt bildirimi ve görünür `R ●` rozeti.

## v2.0.0 Özellikleri
- **16 Uçak Filosu (Sculta ile 4 yeni uçak):** `F-22A Raptor`, `Airbus A320neo`, `C-130H Hercules` (4 pervaneli), `F-4N Phantom II` eklendi (mevcut 12 uçak: `Kırlangıç 172P`, `Şahin P-51D`, `Bora T-38`, `Akro T-6`, `Kargo DHC-6`, `F-16C Falcon`, `F-15C Eagle`, `North American X-15`, `Boeing 747-200`, `Concorde SST`, `F-104G Starfighter`, `A-4 Skyhawk`).
- **Tüm 16 Uçakta 3B Kokpit & Kokpit Kamerası (`F1`):** 4 özgün arketip (`prop_classic`, `fighter_jet`, `airliner`, `cargo_prop`) — canlı hareketli lövye/yoke/sidestick, gaz kolları, rudder pedalları, 3B analog kadranlar ve ibreler, HUD cam combiner, MFD ekranları, uyarı LED'leri (`STL`, `GER`, `AB`, `BRK`), G-kuvveti kafa ataleti, `cam.near = 0.08` ve bakış ortalama (`Home` / mobilde çift tık).
- **Gerçek Havacılık Ses Sistemi (`AeroAudio`):** FlightGear (GPLv2+) gerçek kayıtlarından normalize edilmiş 13 mono OGG Vorbis ses dosyası (toplam 232 KB!) — 4 motor profili (`piston`, `turboprop`, `fighter_jet`, `airliner_jet`), afterburner, rüzgar, stall/buffet uğultusu, iniş takımı hidroliği, flap motoru, stall kornası, touchdown lastik cırtı, kokpit switch tıkı ve waypoint geçiş çanı + `"Aircraft"` ses veri yolunda **1650 Hz LowPassFilter** ile kokpit içi boğuk kabin akustiği.
- **Açılır Uydu Haritası & Uçuş Planı (`P` / `[MAP]` / Minimap tıkla):** İndirilen gerçek `sat_base.jpg` + yüksek çözünürlüklü `sat_ltfj.jpg` ve `sat_esk.jpg` uydu görüntüleri Web-Mercator piksel hassasiyetinde birleştirildi. Pan, pinch-zoom, dokun/tıkla waypoint ekleme, 4 hazır rota (`İST→ESK`, `DİREKT`, `BOĞAZ`, `ULUDAĞ`), canlı breadcrumb izi, otomatik waypoint geçişi, HUD pusula bearing bug, NAV kutusu ve 3B waypoint elması.
- **Tam Mobil Adaptasyon & Kaza Kurtarma:**
  - Kalıcı **`SettingsStore` (`user://settings.cfg`)** ve S13 **`⚙ AYARLAR`** modalı: ayarlanabilir **Joystick (Lövye) Boyutu (`%65–%165`)**, **Buton & UI Ölçeği (`%75–%145`)**, **Kontrol Opaklığı**, **Sol El Modu**, **Yüzer (Floating) Joystick**, **Expo hassasiyeti**, **Eğim/Gyro**, **Pitch ters**, **Grafik Kalitesi**, **V-Sync** ve **Ana Ses**.
  - Çentik/safe-area korumalı kontroller, `[☰ MENÜ]` (ESC gibi), Android geri tuşu desteği (`NOTIFICATION_WM_GO_BACK_REQUEST`), 2 sütunlu responsive duraklatma menüsü, hangar dokunmatik döndürme.
  - **Kaza Kurtarma Ekranı (`crash_layer`):** Kaza sonrası klavyesiz mobil cihazlarda büyük dokunmatik **`↺ PİSTTE YENİDEN BAŞLA`**, **`✈ HAVADA YENİDEN BAŞLA`** ve **`☰ DURAKLATMA MENÜSÜ / HANGAR`** butonları + uçuş süresi, hız ve maksimum G özeti.
  - Mobilde klavye ipuçları otomatik gizlenir.
- **Linux Optimizasyonu (Alan & Akıcılık):**
  - Önceden pişirilmiş normal haritalar (`dem_normal.png`, `patch_normal.png`) ile başlangıç donması kaldırıldı (`WORLD_BUILD_MS ≈ 309 ms`).
  - Pist boyaları, ışıklar ve stopway blokları **`MultiMeshInstance3D`** ile gruplandı (500+ yerine **129 draw call**).
  - 3 kalite kademesi (`DÜŞÜK`, `DENGELİ`, `YÜKSEK`) + zayıf GPU otomatik `DÜŞÜK` (GeForce 315M / NVA8 / llvmpipe).
  - `logs/` dizinine `.gdignore` ve `MAX_LOG_FILES=10` otomatik temizlik (20 MB -> 12 KB).
  - Lean `Linux x86_64` export preset + `run_linux.sh` release öncelikli çalıştırma + harici binary yanında `.venv/fdm` otomatik bulma.

## Masaüstü Kontrolleri
- **Uçuş:** `W / S` (`↑ / ↓`) Pitch · `A / D` (`← / →`) Roll · `Q / E` Rudder · `Shift / Ctrl` (`PgUp/PgDn`) Gaz · `[ / ]` Pervane RPM · `M` Fare lövyesi · `I` Pitch ters
- **Trim:** `Alt + Ok / WS / QE` · `Alt + T` Sıfırla · `Alt + 6` P-51 kalkış trimi
- **Otopilot:** `Alt + A` AP Aç/Kapat · `Alt + M` MCP Panel · `Alt + L` LNAV Rota
- **Sistemler:** `G` İniş takımı · `F` Flap indir / `V` Flap topla · `B` Hava freni · `Space` Fren · `Z / X` Sol/Sağ fren · `H` SIM/ASSIST · `N` Hava
- **Kameralar:** `F1` 3B Kokpit (`Home` ortalama) · `F2` Orbit · `F3` Flyby · `F4` Takip · `F5` Burun · `C` Sırayla
- **Harita & Arayüz:** `P` Uydu Harita & Uçuş Planı · `U` HUD Declutter · `Y` HUD Rengi · `0` Telemetri CSV · `K` Tuş rehberi · `F10` Dokunmatik önizleme · `R` Pist · `T` Havada · `Esc` Menü

## Ses Lisansları
Gerçek havacılık sesleri FlightGear açık kaynak uçak depolarından (GPLv2+) alınmıştır; detaylar `assets/audio/CREDITS.txt` dosyasındadır.

## Doğrulama Testleri
```bash
./tools/Godot_v4.4.1-stable_linux.x86_64 --headless --path . --script tests/test_mobile.gd
./tools/Godot_v4.4.1-stable_linux.x86_64 --headless --path . --script tests/test_pfm.gd
./tools/Godot_v4.4.1-stable_linux.x86_64 --headless --path . --script tests/test_aero.gd
.venv/bin/python tests/test_jsbsim_validation.py
```

## Build & Yayın (Android APK + Linux Release)
```bash
./tools/publish_drive.sh 4 3.0.3 "Sürüm notları..."
godot4 --headless --path . --export-release "Linux" build/linux/skylinesim.x86_64
```
