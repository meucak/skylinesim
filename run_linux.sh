#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
GODOT="$DIR/tools/Godot_v4.4.1-stable_linux.x86_64"
if [ ! -x "$GODOT" ]; then
  echo "Godot bulunamadi: $GODOT" >&2
  exit 1
fi
exec "$GODOT" --rendering-driver opengl3 --path "$DIR" "$@"
