#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
RELEASE_BIN="$DIR/build/linux/skylinesim.x86_64"
if [ -x "$RELEASE_BIN" ] && [ "${SKYLINESIM_DEV:-0}" != "1" ]; then
  exec "$RELEASE_BIN" --rendering-driver opengl3 "$@"
fi
if [ -x "$DIR/tools/Godot_v4.4.1-stable_linux.x86_64" ]; then
  exec "$DIR/tools/Godot_v4.4.1-stable_linux.x86_64" --rendering-driver opengl3 --path "$DIR" "$@"
fi
if command -v godot4 >/dev/null 2>&1; then
  exec godot4 --rendering-driver opengl3 --path "$DIR" "$@"
fi
echo "Ne release binary ($RELEASE_BIN) ne de Godot bulunamadi!" >&2
exit 1
