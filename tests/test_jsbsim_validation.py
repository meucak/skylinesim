#!/usr/bin/env python3
"""Scientific JSBSim 1.3.3 UDP Validation Suite for SkylineSim.

Tests ALL 5 real datasets over real loopback UDP:
  1. 6-DOF trim stability (hands-off 5 s)
  2. Unified control signs (+elev -> nose UP, +ail -> bank RIGHT, +rud -> yaw RIGHT)
  3. NACA TR-868 P-51D roll rate curve (200 / 250 / 300 / 350 mph IAS)
  4. Elevator doublet short-period response & damping
  5. P-51D runway takeoff roll + liftoff
  6. UDP lockstep latency benchmark (< 1.0 ms/step)
"""

import json
import math
import socket
import struct
import subprocess
import sys
import time

PORT = 45199
STEP_FMT = "<4s18f"
STAT_FMT = "<4s35f"
STAT_NAMES = [
    "tag",
    "x", "y", "z", "cg_wheel",
    "phi", "theta", "psi",
    "vx", "vy", "vz",
    "p", "q", "r",
    "ias", "tas", "mach", "alpha", "beta", "g_z",
    "rpm", "rpm_norm", "mp", "thrust", "fuel",
    "gear_pos", "flap_deg", "temp_c", "agl", "on_ground", "crashed",
    "ail_l", "ail_r", "elev", "rud", "sb_pos",
]

FLEET = [
    ("c172p",    105.0),
    ("p51d",     240.0),
    ("T38",      340.0),
    ("t6texan2", 180.0),
    ("DHC6",     135.0),
    ("f16",      320.0),
    ("f15",      340.0),
    ("X15",      450.0),
    ("B747",     250.0),
    ("Concorde", 300.0),
    ("f104",     360.0),
    ("A4",       280.0),
    ("f22",      280.0),
    ("A320",     260.0),
    ("C130",     220.0),
    ("F4N",      280.0),
]

THR_MAP = {
    "c172p": 0.75,
    "p51d": 0.56,
    "T38": 0.42,
    "t6texan2": 0.65,
    "DHC6": 0.90,
    "f16": 0.28,
    "f15": 0.56,
    "X15": 0.42,
    "B747": 0.48,
    "Concorde": 0.62,
    "f104": 0.65,
    "A4": 0.45,
    "f22": 0.43,
    "A320": 0.54,
    "C130": 0.70,
    "F4N": 0.54,
}

fails = 0


def check(name: str, ok: bool, info: str = "") -> None:
    global fails
    print(f"{'PASS' if ok else 'FAIL'}  {name:48s}  {info}")
    if not ok:
        fails += 1


def recv_stat(sock: socket.socket) -> dict:
    data, _ = sock.recvfrom(4096)
    if data[:4] == b"ERR!":
        raise RuntimeError(data[4:].decode("utf-8", errors="replace"))
    vals = struct.unpack(STAT_FMT, data)
    return dict(zip(STAT_NAMES, vals))


def load_ac(sock, addr, model, start_mode, cruise_kt, alt_agl=800.0, terrain_h=6.0):
    payload = json.dumps({
        "model": model,
        "start_mode": start_mode,
        "x": 0.0,
        "z": 0.0,
        "terrain_h": terrain_h,
        "alt_agl": alt_agl,
        "cruise_kt": cruise_kt,
        "heading_deg": 0.0,
    }).encode("utf-8")
    sock.sendto(b"LOAD" + payload, addr)
    return recv_stat(sock)


def step_ac(sock, addr, thr=0.65, prop=1.0, el=0.0, ail=0.0, rud=0.0,
            te=0.0, ta=0.0, tr=0.0, flap=0.0, gear=0.0, bl=0.0, br=0.0,
            sb=0.0, wn=0.0, we=0.0, wd=0.0, th=6.0, dt=1.0/120.0):
    pkt = struct.pack(
        STEP_FMT, b"STEP",
        thr, prop, el, ail, rud,
        te, ta, tr,
        flap, gear, bl, br, sb,
        wn, we, wd, th, dt
    )
    sock.sendto(pkt, addr)
    return recv_stat(sock)


def main() -> int:
    proc = subprocess.Popen(
        [sys.executable, "fdm/jsbsim_bridge.py", "--port", str(PORT)],
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE
    )
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(5.0)
    addr = ("127.0.0.1", PORT)
    try:
        # Handshake
        for _ in range(25):
            sock.sendto(b"PING", addr)
            try:
                resp, _ = sock.recvfrom(64)
                if resp == b"PONG":
                    break
            except socket.timeout:
                time.sleep(0.1)
        else:
            raise RuntimeError("Bridge PING timeout")

        # 1) 6-DOF TRIM + 5s STABILITY + CONTROL SIGNS (ALL 16 AIRCRAFT)
        for model, kt in FLEET:
            t_load = time.perf_counter()
            s0 = load_ac(sock, addr, model, 1, kt, alt_agl=5000.0 if model == "X15" else 800.0)
            load_ms = (time.perf_counter() - t_load) * 1000.0
            check(f"load speed (<1000ms): {model}", load_ms < 1000.0, f"{load_ms:.1f} ms")
            thr_hold = THR_MAP.get(model, 0.65)
            # Check hands-off 5 s stability (600 ticks @ 120 Hz)
            for _ in range(600):
                st = step_ac(sock, addr, thr=thr_hold, gear=0.0)
            ok_trim = (
                not math.isnan(st["y"])
                and st["crashed"] < 0.5
                and abs(st["g_z"] - 1.0) < 0.45
                and abs(math.degrees(st["phi"])) < 20.0
                and abs(st["vy"]) < 8.0
                and st["thrust"] > 0.0
                and st["rpm"] > 10.0
            )
            check(f"trim+cruise 5s: {model}", ok_trim,
                  f"ias={st['ias']:.0f}kt g={st['g_z']:+.2f} vs={st['vy']:+.1f} roll={math.degrees(st['phi']):+.1f}° rpm={st['rpm']:.0f} T={st['thrust']:.0f}N")

            # Verify unified control signs + live articulated control surface outputs!
            load_ac(sock, addr, model, 1, kt, alt_agl=5000.0 if model == "X15" else 800.0)
            el_peak = 0.0
            for _ in range(25):
                s_el = step_ac(sock, addr, thr=thr_hold, el=0.45, gear=0.0)
                if abs(s_el["elev"]) > abs(el_peak):
                    el_peak = s_el["elev"]
            load_ac(sock, addr, model, 1, kt, alt_agl=5000.0 if model == "X15" else 800.0)
            al_peak = 0.0
            for _ in range(25):
                s_al = step_ac(sock, addr, thr=thr_hold, ail=0.45, gear=0.0)
                if abs(s_al["ail_l"]) > abs(al_peak):
                    al_peak = s_al["ail_l"]
            load_ac(sock, addr, model, 1, kt, alt_agl=5000.0 if model == "X15" else 800.0)
            for _ in range(25):
                s_rd = step_ac(sock, addr, thr=thr_hold, rud=0.45, gear=0.0)
            # Note: B747/Concorde/C130 are massive aircraft and f16 rudder authority is FBW-damped
            min_r = 0.003 if model == "f16" else (0.008 if model in ("B747", "Concorde", "C130") else 0.01)
            min_p = 0.02 if model in ("B747", "C130") else 0.05
            min_ail_surf = 0.005 if model == "X15" else 0.01
            surf_ok = abs(el_peak) > 0.01 and abs(al_peak) > min_ail_surf
            signs_ok = s_el["q"] > 0.02 and s_al["p"] > min_p and s_rd["r"] > min_r and surf_ok
            check(f"control signs+surfaces: {model}", signs_ok,
                  f"q={s_el['q']:+.3f} p={s_al['p']:+.3f} r={s_rd['r']:+.3f} el={el_peak:+.2f} al={al_peak:+.2f}")

        # 1b) RUNWAY GROUND TRIM + 6s FULL-THROTTLE ACCEL (4 NEW AIRCRAFT @ LTFJ 93m & LTBY 788m)
        for model in ("f22", "A320", "C130", "F4N"):
            for rwy_name, th_m in (("LTFJ", 93.0), ("LTBY", 788.0)):
                sg = load_ac(sock, addr, model, 0, 0.0, terrain_h=th_m)
                for _ in range(720):  # 6 s @ 120 Hz
                    sg = step_ac(sock, addr, thr=1.0, gear=1.0, th=th_m)
                rwy_ok = (sg["crashed"] < 0.5) and (sg["ias"] > 8.0) and (sg["thrust"] > 15000.0)
                check(f"rwy accel {rwy_name}: {model}", rwy_ok,
                      f"ias={sg['ias']:.1f}kt T={sg['thrust']:.0f}N rpm={sg['rpm']:.0f} crs={int(sg['crashed'])}")

        # 2) NACA TR-868 P-51D ROLL RATE CURVE
        for mph in [200, 250, 300, 350]:
            kt_v = mph * 0.868976
            load_ac(sock, addr, "p51d", 1, kt_v, alt_agl=1200.0)
            p_max = 0.0
            for _ in range(90):
                st = step_ac(sock, addr, thr=0.60, ail=1.0, gear=0.0)
                p_max = max(p_max, math.degrees(st["p"]))
            check(f"P-51D roll rate @ {mph} mph", 40.0 <= p_max <= 165.0,
                  f"p_max={p_max:.1f} deg/s (ias={st['ias']:.0f}kt)")

        # 3) ELEVATOR DOUBLET (Short period damping on c172p)
        load_ac(sock, addr, "c172p", 1, 105.0, alt_agl=900.0)
        q_peak = 0.0
        for _ in range(60):
            st = step_ac(sock, addr, thr=0.72, el=0.45, gear=0.0)
            q_peak = max(q_peak, st["q"])
        for _ in range(240):
            st = step_ac(sock, addr, thr=0.72, el=0.0, gear=0.0)
        check("c172p elevator doublet damped", q_peak > 0.05 and abs(st["q"]) < q_peak * 0.65,
              f"q_peak={q_peak:+.3f} -> settled={st['q']:+.3f} rad/s")

        # 4) P-51D RUNWAY TAKEOFF (Real Packard Merlin!)
        s_g = load_ac(sock, addr, "p51d", 0, 0.0, terrain_h=6.0)
        check("P-51D ground trim on runway", s_g["on_ground"] > 0.5 or s_g["agl"] < 2.2,
              f"agl={s_g['agl']:.2f}m cg_wh={s_g['cg_wheel']:.2f}m θ={math.degrees(s_g['theta']):+.1f}° rpm={s_g['rpm']:.0f}")
        for i in range(2520):
            t_sec = i / 120.0
            thr = min(0.95, 0.25 + t_sec * 0.4)
            # Gerçek pilot gibi kapalı çevrim rudder & kanat düzeltme (p51d P-factor + tork!)
            psi_err = math.atan2(math.sin(s_g["psi"]), math.cos(s_g["psi"]))
            rud = max(-0.85, min(0.85, -psi_err * 2.5 - s_g["r"] * 1.4))
            ail = max(-0.5, min(0.5, -s_g["phi"] * 1.2 - s_g["p"] * 0.6))
            el = 0.0 if s_g["ias"] < 95.0 else 0.55
            s_g = step_ac(sock, addr, thr=thr, el=el, ail=ail, rud=rud, flap=0.4, gear=1.0, th=6.0)
        check("P-51D runway takeoff liftoff", s_g["agl"] > 4.0 and s_g["crashed"] < 0.5,
              f"agl={s_g['agl']:.1f}m ias={s_g['ias']:.0f}kt vs={s_g['vy']:+.1f}m/s crashed={int(s_g['crashed'])}")

        # 5) UDP LOCKSTEP LATENCY BENCHMARK (600 steps = 5 s @ 120 Hz)
        load_ac(sock, addr, "p51d", 1, 240.0, alt_agl=1000.0)
        t0 = time.perf_counter()
        for _ in range(600):
            step_ac(sock, addr, thr=0.60, gear=0.0)
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        ms_per_step = elapsed_ms / 600.0
        check("UDP lockstep RTT (<1.0 ms/step)", ms_per_step < 1.0,
              f"{ms_per_step:.3f} ms/step ({elapsed_ms:.1f} ms / 600 steps)")

        # 6) CONTROL SURFACES & RETRACTABLE GEAR (T38 + P-51D + T-6)
        load_ac(sock, addr, "T38", 1, 220.0, alt_agl=1000.0)
        st_g1 = step_ac(sock, addr, thr=0.5, gear=1.0, sb=1.0, el=0.6, ail=0.6, rud=0.6)
        for _ in range(360):
            st_g1 = step_ac(sock, addr, thr=0.5, gear=1.0, sb=1.0, el=0.6, ail=0.6, rud=0.6)
        for _ in range(420):
            st_g0 = step_ac(sock, addr, thr=0.5, gear=0.0, sb=0.0, el=-0.5, ail=-0.5, rud=-0.5)
        check("T38 gear retract (G)", st_g1["gear_pos"] > 0.9 and st_g0["gear_pos"] < 0.1,
              f"dn={st_g1['gear_pos']:.2f} -> up={st_g0['gear_pos']:.2f}")
        check("T38 live control surfaces move",
              abs(st_g1["elev"] - st_g0["elev"]) > 0.1 and abs(st_g1["ail_l"] - st_g0["ail_l"]) > 0.1 and abs(st_g1["rud"] - st_g0["rud"]) > 0.1,
              f"dE={st_g1['elev']-st_g0['elev']:+.2f} dA={st_g1['ail_l']-st_g0['ail_l']:+.2f} dR={st_g1['rud']-st_g0['rud']:+.2f} sb={st_g1['sb_pos']:.2f}")

        # 7) B747 GROUND HEIGHT (>3.5m) & F-16 1.0s GEAR TRANSIT
        b747_g = load_ac(sock, addr, "B747", 0, 0.0, terrain_h=6.0)
        check("B747 ground trim (cg_wheel > 3.5m)", b747_g["cg_wheel"] > 3.5 and b747_g["crashed"] < 0.5,
              f"cg_wh={b747_g['cg_wheel']:.2f}m agl={b747_g['agl']:.2f}m crashed={int(b747_g['crashed'])}")

        load_ac(sock, addr, "f16", 1, 320.0, alt_agl=1000.0)
        t_ext = None
        for i in range(1, 200):
            s_f = step_ac(sock, addr, thr=0.28, gear=1.0)
            if s_f["gear_pos"] >= 0.999:
                t_ext = i / 120.0
                break
        t_ret = None
        for i in range(1, 200):
            s_f = step_ac(sock, addr, thr=0.28, gear=0.0)
            if s_f["gear_pos"] <= 0.001:
                t_ret = i / 120.0
                break
        check("f16 1.0s gear extend/retract",
              t_ext is not None and t_ret is not None and 0.95 <= t_ext <= 1.05 and 0.95 <= t_ret <= 1.05,
              f"extend={t_ext}s retract={t_ret}s")

        sock.sendto(b"QUIT", addr)
    finally:
        sock.close()
        try:
            proc.wait(timeout=2.0)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()

    print(f"---- FAILS: {fails}")
    return 1 if fails > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())
