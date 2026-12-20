#!/usr/bin/env bash
set -euo pipefail

# SkylineSim Android APK Build & Google Drive Publisher
# Kullanım: ./tools/publish_drive.sh [versionCode] [versionName] [notes]

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT_BIN:-godot4}"
REMOTE="${RCLONE_REMOTE:-gdrive:apps/skylinesim}"
RCLONE_HOST="${RCLONE_HOST:-local}" # Kasa üzerinden doğrudan Google Drive'a yükler

CODE="${1:-1}"
NAME="${2:-1.0.0}"
NOTES="${3:-SkylineSim mobil ilk sürüm (12 uçak, İstanbul–Eskişehir haritası, PFM 240Hz, dokunmatik kontroller, Drive güncelleyici).}"

echo "[1/5] Export presets ve updater sürümü güncelleniyor: v${NAME} (${CODE})"
sed -i -E "s|^version/code=[0-9]+|version/code=${CODE}|" "$ROOT/export_presets.cfg"
sed -i -E "s|^version/name=\".*\"|version/name=\"${NAME}\"|" "$ROOT/export_presets.cfg"
sed -i -E "s|const CURRENT_CODE := [0-9]+|const CURRENT_CODE := ${CODE}|" "$ROOT/scripts/updater.gd"
sed -i -E "s|const CURRENT_NAME := \".*\"|const CURRENT_NAME := \"${NAME}\"|" "$ROOT/scripts/updater.gd"

mkdir -p "$ROOT/build"
echo "[2/5] Godot project import & Android APK export…"
export JAVA_HOME="${JAVA_HOME:-/home/kasa/.cache/jdk}"
export PATH="$JAVA_HOME/bin:$PATH"
"$GODOT" --headless --path "$ROOT" --import --quit >/dev/null
"$GODOT" --headless --path "$ROOT" --export-debug "Android" "$ROOT/build/skylinesim.apk"

APKSIGNER="${APKSIGNER:-/home/kasa/.cache/android-sdk/build-tools/34.0.0/apksigner}"
KEYSTORE="${DEBUG_KEYSTORE:-/home/kasa/.local/share/godot/keystores/debug.keystore}"
if [[ -x "$APKSIGNER" && -f "$KEYSTORE" ]]; then
  if ! "$APKSIGNER" verify "$ROOT/build/skylinesim.apk" >/dev/null 2>&1; then
    echo "      APK imzalanıyor (apksigner v1/v2/v3)…"
    "$APKSIGNER" sign \
      --ks "$KEYSTORE" \
      --ks-pass pass:android --key-pass pass:android --ks-key-alias androiddebugkey \
      --out "$ROOT/build/skylinesim-signed.apk" \
      "$ROOT/build/skylinesim.apk"
    mv "$ROOT/build/skylinesim-signed.apk" "$ROOT/build/skylinesim.apk"
  fi
  "$APKSIGNER" verify "$ROOT/build/skylinesim.apk" >/dev/null
fi

APK_SIZE_BYTES=$(stat -c%s "$ROOT/build/skylinesim.apk")
APK_SIZE_MB=$(python3 -c "print(round(${APK_SIZE_BYTES} / 1048576.0, 2))")
echo "[3/5] APK hazır: ${APK_SIZE_MB} MB"

APK_ID=$(grep -oE 'id=[^&"]+' "$ROOT/scripts/updater.gd" | sed -n '2p' | cut -d= -f2 || true)
APK_URL=""
if [[ -n "$APK_ID" && "$APK_ID" != "__APK_ID__" ]]; then
  APK_URL="https://drive.usercontent.google.com/download?id=${APK_ID}&export=download&confirm=t"
fi

python3 - "$ROOT/build/version.json" "$CODE" "$NAME" "$APK_URL" "$APK_SIZE_MB" "$NOTES" <<'PY'
import json, sys, datetime
out, code, name, url, size_mb, notes = sys.argv[1:]
data = {
    "versionCode": int(code),
    "versionName": name,
    "apkUrl": url,
    "driveFolderUrl": "https://drive.google.com/drive/folders/1zcr90E3t6xZNA1iYg3tFj3kgceuucTsL",
    "sizeMb": float(size_mb),
    "notes": notes,
    "updatedAt": datetime.datetime.utcnow().isoformat() + "Z",
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
PY

echo "[4/5] Google Drive'a yükleniyor: ${REMOTE}"
if [[ "$RCLONE_HOST" == "local" ]]; then
  rclone copyto "$ROOT/build/skylinesim.apk" "${REMOTE}/skylinesim.apk"
  rclone copyto "$ROOT/build/version.json" "${REMOTE}/version.json"
else
  scp "$ROOT/build/skylinesim.apk" "$ROOT/build/version.json" "${RCLONE_HOST}:/tmp/"
  ssh "$RCLONE_HOST" "rclone copyto /tmp/skylinesim.apk '${REMOTE}/skylinesim.apk' && rclone copyto /tmp/version.json '${REMOTE}/version.json' && rm -f /tmp/skylinesim.apk /tmp/version.json"
fi

echo "[5/5] Tamamlandı! Drive: ${REMOTE}"
