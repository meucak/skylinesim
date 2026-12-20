#!/usr/bin/env python3
"""Offline normal map baker for SkylineSim (eliminates 262k-pixel GDScript startup freeze)."""
import math
import os
import random
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAP_DIR = os.path.join(ROOT, "assets", "maps", "ist_esk")


def write_png_rgb(path: str, w: int, h: int, pixels: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = w * 3
    for y in range(h):
        raw.append(0)  # filter type 0 (None)
        raw.extend(pixels[y * stride : (y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(data)


def bake_dem_normal() -> None:
    dem_path = os.path.join(MAP_DIR, "dem_512.bin")
    with open(dem_path, "rb") as f:
        dw, dh = struct.unpack("<II", f.read(8))
        dem = struct.unpack(f"<{dw * dh}h", f.read(dw * dh * 2))

    cell_m = 236000.0 / float(dw)
    strength = 3.2
    rng = random.Random(1337)
    out = bytearray(dw * dh * 3)
    for j in range(dh):
        jm = max(j - 1, 0)
        jp = min(j + 1, dh - 1)
        for i in range(dw):
            im = max(i - 1, 0)
            ip = min(i + 1, dw - 1)
            h_l = float(dem[j * dw + im])
            h_r = float(dem[j * dw + ip])
            h_u = float(dem[jm * dw + i])
            h_d = float(dem[jp * dw + i])
            hc = float(dem[j * dw + i])
            nx = -(h_r - h_l) / (2.0 * cell_m) * strength
            nz = -(h_d - h_u) / (2.0 * cell_m) * strength
            if hc > 2.0:
                nx += rng.uniform(-0.08, 0.08)
                nz += rng.uniform(-0.08, 0.08)
            ln = math.sqrt(nx * nx + nz * nz + 1.0)
            nx /= ln
            nz /= ln
            ny = 1.0 / ln
            idx = (j * dw + i) * 3
            out[idx] = max(0, min(255, int(round((nx * 0.5 + 0.5) * 255.0))))
            out[idx + 1] = max(0, min(255, int(round((nz * 0.5 + 0.5) * 255.0))))
            out[idx + 2] = max(0, min(255, int(round((ny * 0.5 + 0.5) * 255.0))))

    out_path = os.path.join(MAP_DIR, "dem_normal.png")
    write_png_rgb(out_path, dw, dh, bytes(out))
    print(f"Wrote {out_path} ({os.path.getsize(out_path)} bytes)")


def bake_patch_normal() -> None:
    w = h = 128
    rng = random.Random(4242)
    out = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            nx = math.sin(x * 0.35 + math.cos(y * 0.25)) * 0.08 + rng.uniform(-0.06, 0.06)
            nz = math.cos(y * 0.35 - math.sin(x * 0.22)) * 0.08 + rng.uniform(-0.06, 0.06)
            ln = math.sqrt(nx * nx + nz * nz + 1.0)
            nx /= ln
            nz /= ln
            ny = 1.0 / ln
            idx = (y * w + x) * 3
            out[idx] = max(0, min(255, int(round((nx * 0.5 + 0.5) * 255.0))))
            out[idx + 1] = max(0, min(255, int(round((nz * 0.5 + 0.5) * 255.0))))
            out[idx + 2] = max(0, min(255, int(round((ny * 0.5 + 0.5) * 255.0))))

    out_path = os.path.join(MAP_DIR, "patch_normal.png")
    write_png_rgb(out_path, w, h, bytes(out))
    print(f"Wrote {out_path} ({os.path.getsize(out_path)} bytes)")


if __name__ == "__main__":
    bake_dem_normal()
    bake_patch_normal()
