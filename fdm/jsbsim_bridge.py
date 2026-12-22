#!/usr/bin/env python3
"""Lockstep C++ JSBSim 1.3.3 UDP Flight Dynamics Bridge for SkylineSim (Godot 4.4).

Protocol (127.0.0.1 loopback UDP):
  PING  -> b"PONG"
  QUIT  -> exits cleanly
  LOAD  -> b"LOAD" + utf8 JSON payload
           replies with b"STAT" packet (<4s30f)
  STEP  -> b"STEP" + <18f:
           (throttle, prop_lever, elev, ail, rud,
            trim_e, trim_a, trim_r,
            flap_norm, gear_cmd, brake_l, brake_r, speedbrake,
            wind_n_mps, wind_e_mps, wind_d_mps, terrain_h_m, dt)
           replies with b"STAT" packet (<4s30f):
           (x_east_m, y_alt_m, z_south_m, cg_to_wheel_m,
            phi_rad, theta_rad, psi_rad,
            vx_east, vy_up, vz_south,
            p_rad, q_rad, r_rad,
            ias_kt, tas_kt, mach, alpha_deg, beta_deg, g_z,
            rpm, rpm_norm, mp_inhg, thrust_n, fuel_pct,
            gear_pos, flap_deg, temp_c, agl_m, on_ground, crashed)

Sign conventions presented to Godot:
  +elev  = pull stick back (nose UP, +q)
  +ail   = bank right (right wing down, +p)
  +rud   = right rudder (nose RIGHT, +r)
  +trim_e = nose UP trim
  +trim_a = right wing down trim
  +trim_r = right rudder trim
"""

import argparse
import json
import math
import os
import socket
import struct
import sys

import jsbsim

FT_TO_M = 0.3048
LBF_TO_N = 4.448221615
MPS_TO_FPS = 3.280839895
FPS_TO_MPS = 0.3048
EARTH_R = 6378137.0
LAT0_DEG = 39.0
LON0_DEG = 30.0
LAT0_RAD = math.radians(LAT0_DEG)
LON0_RAD = math.radians(LON0_DEG)
COS_LAT0 = math.cos(LAT0_RAD)

STEP_FMT = "<4s18f"
STAT_FMT = "<4s35f"
STEP_SIZE = struct.calcsize(STEP_FMT)
SIM_DT = 1.0 / 120.0


def pid_alive(pid: int) -> bool:
    if pid <= 0:
        return True
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def local_to_latlon(x_east_m: float, z_south_m: float) -> tuple[float, float]:
    d_lat = -z_south_m / EARTH_R
    d_lon = x_east_m / (EARTH_R * COS_LAT0)
    return LAT0_DEG + math.degrees(d_lat), LON0_DEG + math.degrees(d_lon)


def latlon_to_local(lat_deg: float, lon_deg: float) -> tuple[float, float]:
    d_lat = math.radians(lat_deg - LAT0_DEG)
    d_lon = math.radians(lon_deg - LON0_DEG)
    x_east_m = d_lon * EARTH_R * COS_LAT0
    z_south_m = -d_lat * EARTH_R
    return x_east_m, z_south_m


class JSBSimBridge:
    def __init__(self, data_dir: str | None = None):
        self.root_dir = data_dir or jsbsim.get_default_root_dir()
        self.fdm: jsbsim.FGFDMExec | None = None
        self.model = ""
        self.num_engines = 1
        self.is_jet = False
        self.has_ap_throttle = False
        self.has_tank_selector = False
        self.cg_to_wheel_m = 1.0
        self.base_elev = 0.0
        self.base_ail = 0.0
        self.base_rud = 0.0
        self.base_pitch_trim = 0.0
        self.base_roll_trim = 0.0
        self.base_yaw_trim = 0.0
        self.rpm_prop = "propulsion/engine[0]/engine-rpm"
        self.rpm_min = 600.0
        self.rpm_max = 2700.0
        self.fuel_cap_lbs = 400.0
        self.infinite_fuel = False
        self._tank_init_lbs: dict[int, float] = {}
        self.crashed = False
        self.prev_on_ground = False
        self.retractable_gear = False
        self.gear_pos_ov = 1.0
        self.flap_cmd_ov = 0.0
        self.flap_pos_ov = 0.0
        self.flap_max_deg = 30.0
        self.flap_transit_s = 1.8
        self._base_gear_fric: list[tuple[float, float, float]] = []

    def _safe_set(self, prop: str, val: float) -> None:
        assert self.fdm is not None
        try:
            self.fdm.set_property_value(prop, float(val))
        except Exception:
            pass

    def _safe_get(self, prop: str, default: float = 0.0) -> float:
        assert self.fdm is not None
        try:
            return float(self.fdm.get_property_value(prop))
        except Exception:
            return default

    def _has_prop(self, prop: str) -> bool:
        assert self.fdm is not None
        return len(self.fdm.query_property_catalog(prop)) > 0

    def _apply_throttle(self, thr: float, prop_lever: float) -> None:
        assert self.fdm is not None
        thr = max(0.0, min(1.0, float(thr)))
        adv = max(0.0, min(1.0, float(prop_lever)))
        for i in range(self.num_engines):
            self._safe_set(f"fcs/throttle-cmd-norm[{i}]", thr)
            if not self.is_jet:
                self._safe_set(f"fcs/advance-cmd-norm[{i}]", adv)
                # Keep Merlin / piston engines rich enough to never starve
                mix = 0.95 if self.model == "p51d" else 1.0
                self._safe_set(f"fcs/mixture-cmd-norm[{i}]", mix)
        if self.has_ap_throttle:
            # Keep P-51D real Merlin MP regulator active (ap_map_hold == 0)
            self._safe_set("ap/ap_map_hold", 0.0)
            self._safe_set("/controls/engines/engine/throttle", thr)
            mp_cur = self._safe_get("propulsion/engine[0]/map-inhg", 29.9)
            self._safe_set("/engines/engine/mp-inhg", mp_cur)
            self._safe_set("propulsion/magneto_cmd", 3.0)

    def _start_engines(self, thr: float) -> None:
        assert self.fdm is not None
        if self.has_tank_selector:
            self._safe_set("/controls/fuel/tank-selector", 0.0)
        self._safe_set("propulsion/magneto_cmd", 3.0)
        self._safe_set("propulsion/cutoff_cmd", 0.0)
        self._apply_throttle(thr, 1.0)
        prop = self.fdm.get_propulsion()
        for i in range(self.num_engines):
            self._safe_set(f"propulsion/engine[{i}]/set-running", 1.0)
            try:
                prop.get_engine(i).init_running()
            except Exception:
                pass
        if self.model == "p51d":
            self._safe_set("propulsion/tank[0]/priority", 1.0)
            self._safe_set("propulsion/tank[0]/contents-lbs", 420.0)
            self._safe_set("propulsion/tank[1]/priority", 1.0)
            self._safe_set("propulsion/tank[1]/contents-lbs", 420.0)
        elif self.model == "X15":
            c0 = self._safe_get("propulsion/tank[0]/capacity-lbs", 8000.0)
            c1 = self._safe_get("propulsion/tank[1]/capacity-lbs", 10000.0)
            if self._safe_get("propulsion/tank[0]/contents-lbs", 0.0) < 100.0:
                self._safe_set("propulsion/tank[0]/contents-lbs", max(c0, 8000.0))
            if self._safe_get("propulsion/tank[1]/contents-lbs", 0.0) < 100.0:
                self._safe_set("propulsion/tank[1]/contents-lbs", max(c1, 10000.0))

    def _measure_rpm_and_type(self) -> None:
        assert self.fdm is not None
        if self._has_prop("propulsion/engine[0]/n1") and not self._has_prop("propulsion/engine[0]/engine-rpm"):
            self.is_jet = True
            self.rpm_prop = "propulsion/engine[0]/n1"
            self.rpm_min = 50.0
            self.rpm_max = 100.0
        elif self.model in ("T38", "f16", "f15", "X15", "B747", "Concorde", "A4", "F80C", "f104", "f22", "A320", "F4N"):
            self.is_jet = True
            self.rpm_prop = "propulsion/engine[0]/n1"
            self.rpm_min = 50.0
            self.rpm_max = 100.0
        else:
            self.is_jet = False
            if self._has_prop("propulsion/engine[0]/propeller-rpm"):
                self.rpm_prop = "propulsion/engine[0]/propeller-rpm"
            else:
                self.rpm_prop = "propulsion/engine[0]/engine-rpm"
            if self.model == "p51d":
                self.rpm_prop = "propulsion/engine[0]/engine-rpm"
                self.rpm_min, self.rpm_max = 600.0, 3000.0
            elif self.model == "t6texan2":
                self.rpm_prop = "propulsion/engine[0]/n1"
                self.rpm_min, self.rpm_max = 50.0, 100.0
            elif self.model == "DHC6":
                self.rpm_min, self.rpm_max = 800.0, 2200.0
            elif self.model == "C130":
                if self._has_prop("propulsion/engine[0]/n2"):
                    self.is_jet = True
                    self.rpm_prop = "propulsion/engine[0]/n2"
                    self.rpm_min, self.rpm_max = 60.0, 100.0
                else:
                    self.rpm_min, self.rpm_max = 700.0, 1020.0
            else:
                self.rpm_min, self.rpm_max = 600.0, 2700.0

    def _live_trim_p51d(self, alt_ft: float, vc_kt: float) -> None:
        """Trim P-51D to true 1G zero-beta hands-off equilibrium with Merlin MP regulator settled."""
        assert self.fdm is not None
        thr = 0.56
        el_trim = -0.38
        ail_trim = 0.085
        rud_trim = 0.0
        for _ in range(14):
            self._safe_set("ic/h-sl-ft", alt_ft)
            self._safe_set("ic/vc-kts", vc_kt)
            self._safe_set("ic/alpha-deg", 0.6)
            self._safe_set("ic/gamma-deg", 0.0)
            self._safe_set("ic/beta-deg", 0.0)
            self._safe_set("ic/phi-deg", 0.0)
            self._safe_set("ic/psi-true-deg", 0.0)
            self._safe_set("ic/p-rad_sec", 0.0)
            self._safe_set("ic/q-rad_sec", 0.0)
            self._safe_set("ic/r-rad_sec", 0.0)
            self._safe_set("gear/gear-cmd-norm", 0.0)
            self.fdm.run_ic()
            self._force_gear_pos(0.0)
            self._start_engines(thr)
            self._safe_set("fcs/elevator-cmd-norm", el_trim)
            self._safe_set("fcs/aileron-cmd-norm", ail_trim)
            self._safe_set("fcs/rudder-cmd-norm", rud_trim)
            # Let Merlin MP regulator settle before measuring rates
            for _j in range(180):
                self._force_gear_pos(0.0)
                self._apply_throttle(thr, 0.90)
                self.fdm.run()
            gz = -self._safe_get("accelerations/n-pilot-z-norm", -1.0)
            if abs(gz) < 0.01:
                gz = self._safe_get("accelerations/Nz", 1.0)
            q_val = self._safe_get("velocities/q-rad_sec", 0.0)
            p_val = self._safe_get("velocities/p-rad_sec", 0.0)
            el_trim = max(-0.55, min(0.55, el_trim - (1.0 - gz) * 0.05 + q_val * 0.25))
            ail_trim = max(-0.35, min(0.35, ail_trim - p_val * 0.45))
            if abs(gz - 1.0) < 0.015 and abs(p_val) < 0.004 and abs(q_val) < 0.005:
                break
        # Final clean initialized state at solved trim with Merlin roaring
        self._safe_set("ic/h-sl-ft", alt_ft)
        self._safe_set("ic/vc-kts", vc_kt)
        self._safe_set("ic/alpha-deg", 0.6)
        self._safe_set("ic/gamma-deg", 0.0)
        self._safe_set("ic/beta-deg", 0.0)
        self._safe_set("ic/phi-deg", 0.0)
        self._safe_set("ic/psi-true-deg", 0.0)
        self._safe_set("ic/p-rad_sec", 0.0)
        self._safe_set("ic/q-rad_sec", 0.0)
        self._safe_set("ic/r-rad_sec", 0.0)
        self._safe_set("gear/gear-cmd-norm", 0.0)
        self.fdm.run_ic()
        self._force_gear_pos(0.0)
        self._start_engines(thr)
        self._safe_set("fcs/elevator-cmd-norm", el_trim)
        self._safe_set("fcs/aileron-cmd-norm", ail_trim)
        self._safe_set("fcs/rudder-cmd-norm", rud_trim)
        for _ in range(30):
            self._force_gear_pos(0.0)
            self._apply_throttle(thr, 0.90)
            self.fdm.run()
        self.base_elev = el_trim
        self.base_ail = ail_trim
        self.base_rud = rud_trim

    def _live_trim_x15(self, alt_ft: float, vc_kt: float) -> None:
        """Trim X-15 rocket aircraft cleanly in level flight with XLR-99 lit."""
        assert self.fdm is not None
        thr = 0.42
        alpha_deg = 4.0
        el_trim = 0.0
        for _ in range(10):
            self._safe_set("ic/h-sl-ft", alt_ft)
            self._safe_set("ic/vc-kts", vc_kt)
            self._safe_set("ic/alpha-deg", alpha_deg)
            self._safe_set("ic/gamma-deg", 0.0)
            self._safe_set("ic/beta-deg", 0.0)
            self._safe_set("ic/phi-deg", 0.0)
            self._safe_set("ic/psi-true-deg", 0.0)
            self._safe_set("ic/p-rad_sec", 0.0)
            self._safe_set("ic/q-rad_sec", 0.0)
            self._safe_set("ic/r-rad_sec", 0.0)
            self._safe_set("gear/gear-cmd-norm", 0.0)
            self.fdm.run_ic()
            self._force_gear_pos(0.0)
            self._start_engines(thr)
            self._safe_set("fcs/elevator-cmd-norm", el_trim)
            nz_sum = 0.0
            q_sum = 0.0
            n = 12
            for _j in range(n):
                self._force_gear_pos(0.0)
                self._apply_throttle(thr, 1.0)
                self.fdm.run()
                nz_sum += self._safe_get("accelerations/Nz", 1.0)
                q_sum += self._safe_get("velocities/q-rad_sec", 0.0)
            nz = nz_sum / n
            q_avg = q_sum / n
            alpha_deg = max(-2.0, min(12.0, alpha_deg + (1.0 - nz) * 2.0))
            el_trim = max(-0.5, min(0.5, el_trim + q_avg * 0.6))
            if abs(nz - 1.0) < 0.03 and abs(q_avg) < 0.01:
                break
        self._safe_set("ic/h-sl-ft", alt_ft)
        self._safe_set("ic/vc-kts", vc_kt)
        self._safe_set("ic/alpha-deg", alpha_deg)
        self._safe_set("ic/gamma-deg", 0.0)
        self._safe_set("ic/beta-deg", 0.0)
        self._safe_set("ic/phi-deg", 0.0)
        self._safe_set("ic/psi-true-deg", 0.0)
        self._safe_set("ic/p-rad_sec", 0.0)
        self._safe_set("ic/q-rad_sec", 0.0)
        self._safe_set("ic/r-rad_sec", 0.0)
        self._safe_set("gear/gear-cmd-norm", 0.0)
        self.fdm.run_ic()
        self._force_gear_pos(0.0)
        self._start_engines(thr)
        self._safe_set("fcs/elevator-cmd-norm", el_trim)
        for _ in range(15):
            self._force_gear_pos(0.0)
            self._apply_throttle(thr, 1.0)
            self.fdm.run()
        self.base_elev = el_trim
        self.base_ail = 0.0
        self.base_rud = 0.0

    def load(self, cfg: dict) -> bytes:
        model = str(cfg.get("model", "c172p"))
        start_mode = int(cfg.get("start_mode", 1))
        x_east_m = float(cfg.get("x", 0.0))
        z_south_m = float(cfg.get("z", 0.0))
        terrain_h_m = float(cfg.get("terrain_h", 6.0))
        alt_agl_m = float(cfg.get("alt_agl", 250.0))
        cruise_kt = float(cfg.get("cruise_kt", 120.0))
        heading_deg = float(cfg.get("heading_deg", 0.0))
        self.crashed = False
        self.prev_on_ground = False
        self.retractable_gear = model in ("p51d", "T38", "t6texan2", "f16", "f15", "X15", "B747", "Concorde", "f104", "A4", "f22", "A320", "C130", "F4N")
        self.gear_pos_ov = 1.0
        self.flap_cmd_ov = 0.0
        self.flap_pos_ov = 0.0
        self.flap_max_deg = {
            "c172p": 30.0,
            "t6texan2": 30.0,
            "T38": 40.0,
            "DHC6": 40.0,
            "p51d": 47.0,
            "f16": 20.0,
            "f15": 30.0,
            "X15": 0.0,
            "B747": 30.0,
            "Concorde": 0.0,
            "f104": 45.0,
            "A4": 30.0,
            "f22": 30.0,
            "A320": 35.0,
            "C130": 100.0,
            "F4N": 40.0,
        }.get(model, 30.0)
        self.flap_transit_s = 1.8

        # Silence JSBSim stdout noise during XML parsing
        old_stdout = sys.stdout
        try:
            self.fdm = jsbsim.FGFDMExec(self.root_dir)
            self.fdm.set_debug_level(0)
            override_root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "overrides")
            if os.path.isfile(os.path.join(override_root, model, f"{model}.xml")):
                self.fdm.set_aircraft_path(override_root)
            self.fdm.set_dt(SIM_DT)
            if not self.fdm.load_model(model):
                raise RuntimeError(f"Failed to load JSBSim model: {model}")
        finally:
            sys.stdout = old_stdout

        if model == "f104":
            self._safe_set("systems/radar/range", 0.0)

        self.model = model
        self.num_engines = max(1, self.fdm.get_propulsion().get_num_engines())
        self.has_ap_throttle = self._has_prop("ap/throttle-cmd-norm")
        self.has_tank_selector = self._has_prop("/controls/fuel/tank-selector")
        self._measure_rpm_and_type()

        # Total fuel capacity (fallback to initial contents when XML omits capacity-lbs, e.g. Concorde / X15)
        cap = 0.0
        cont = 0.0
        for ti in range(20):
            has_any = False
            try:
                v = float(self.fdm.get_property_value(f"propulsion/tank[{ti}]/contents-lbs"))
                cont += v
                has_any = True
            except Exception:
                pass
            try:
                c = float(self.fdm.get_property_value(f"propulsion/tank[{ti}]/capacity-lbs"))
                cap += c
                has_any = True
            except Exception:
                pass
            if not has_any:
                break
        self.fuel_cap_lbs = max(cap if cap > 10.0 else cont, 100.0)

        lat_deg, lon_deg = local_to_latlon(x_east_m, z_south_m)
        self._safe_set("ic/lat-gc-deg", lat_deg)
        self._safe_set("ic/long-gc-deg", lon_deg)
        self._safe_set("ic/psi-true-deg", heading_deg)
        self._safe_set("position/terrain-elevation-asl-ft", terrain_h_m / FT_TO_M)
        self._safe_set("fcs/flap-cmd-norm", 0.0)
        self._safe_set("fcs/speedbrake-cmd-norm", 0.0)

        self.base_elev = 0.0
        self.base_ail = 0.0
        self.base_rud = 0.0
        self.base_pitch_trim = 0.0
        self.base_roll_trim = 0.0
        self.base_yaw_trim = 0.0

        # Ground-height calibration helper: first settle on ground to know exact CG->wheel offset
        self._safe_set("gear/gear-cmd-norm", 1.0)
        self._safe_set("ic/h-agl-ft", 6.5)
        self._safe_set("ic/vc-kts", 0.0)
        self.fdm.run_ic()
        self._start_engines(0.10)
        try:
            self.fdm.do_trim(2)  # tGround
        except Exception:
            for _ in range(90):
                self._apply_throttle(0.08, 1.0)
                self.fdm.run()
        self.cg_to_wheel_m = max(0.35, min(6.0, self._safe_get("position/h-agl-ft", 3.5) * FT_TO_M))

        if start_mode == 0:
            # Runway takeoff ready
            self._safe_set("ic/lat-gc-deg", lat_deg)
            self._safe_set("ic/long-gc-deg", lon_deg)
            self._safe_set("ic/psi-true-deg", heading_deg)
            self._safe_set("position/terrain-elevation-asl-ft", terrain_h_m / FT_TO_M)
            self._safe_set("gear/gear-cmd-norm", 1.0)
            self._safe_set("fcs/left-brake-cmd-norm", 1.0)
            self._safe_set("fcs/right-brake-cmd-norm", 1.0)
            self._safe_set("fcs/center-brake-cmd-norm", 1.0)
            self._safe_set("ic/vc-kts", 0.0)
            self._safe_set("ic/h-agl-ft", 6.0)
            self.fdm.run_ic()
            self._start_engines(0.10)
            try:
                self.fdm.do_trim(2)
            except Exception:
                pass
            # Re-verify engines alive (p51d needs init_running after do_trim)
            if self._safe_get(self.rpm_prop, 0.0) < 200.0 and not self.is_jet:
                self._start_engines(0.10)
                for _ in range(45):
                    self._apply_throttle(0.10, 1.0)
                    self.fdm.run()
            self.cg_to_wheel_m = max(0.35, min(6.0, self._safe_get("position/h-agl-ft", 3.5) * FT_TO_M))
            self.gear_pos_ov = 1.0
            self.prev_on_ground = True
            # P-51D gerçekte kalkış öncesi trim tab'ı ile havalanır; sıfır bırakınca -2G pike yapıyor!
            if self.model == "p51d":
                self.base_elev = -0.379
                self.base_ail = 0.087
                self.base_rud = 0.0
        else:
            # Airborne exact 6-DOF trim — tekerlekler ANINDA kapalı başlar!
            alt_ft = (terrain_h_m + alt_agl_m) / FT_TO_M
            self._safe_set("ic/lat-gc-deg", lat_deg)
            self._safe_set("ic/long-gc-deg", lon_deg)
            self._safe_set("ic/psi-true-deg", heading_deg)
            self._safe_set("position/terrain-elevation-asl-ft", terrain_h_m / FT_TO_M)
            self._safe_set("gear/gear-cmd-norm", 0.0)
            if self.retractable_gear:
                self._force_gear_pos(0.0)
            self.gear_pos_ov = 0.0 if self.retractable_gear else 1.0
            self._safe_set("ic/h-sl-ft", alt_ft)
            self._safe_set("ic/vc-kts", cruise_kt)
            self.fdm.run_ic()
            self._start_engines(0.65)
            # Warm engine briefly
            if self.model == "p51d":
                for _ in range(60):
                    self._apply_throttle(0.56, 0.90)
                    self.fdm.run()
                self._live_trim_p51d(alt_ft, cruise_kt)
            elif self.model == "X15":
                self._live_trim_x15(alt_ft, cruise_kt)
            elif self.model in ("f22", "A320", "C130", "F4N", "DHC6"):
                # Hızlı ve tam 1.00G boylamsal trim (tLongitudinal: 9-83 ms)
                for _ in range(15):
                    self._apply_throttle(0.60, 1.0)
                    self.fdm.run()
                self._safe_set("ic/h-sl-ft", alt_ft)
                self._safe_set("ic/vc-kts", cruise_kt)
                self._safe_set("ic/gamma-deg", 0.0)
                self._safe_set("ic/beta-deg", 0.0)
                self._safe_set("ic/phi-deg", 0.0)
                try:
                    self.fdm.do_trim(0)  # tLongitudinal
                except Exception:
                    pass
                self.base_elev = self._safe_get("fcs/elevator-cmd-norm", 0.0)
                self.base_ail = self._safe_get("fcs/aileron-cmd-norm", 0.0)
                self.base_rud = self._safe_get("fcs/rudder-cmd-norm", 0.0)
                self.base_pitch_trim = self._safe_get("fcs/pitch-trim-cmd-norm", 0.0)
                self.base_roll_trim = self._safe_get("fcs/roll-trim-cmd-norm", 0.0)
                self.base_yaw_trim = self._safe_get("fcs/yaw-trim-cmd-norm", 0.0)
            else:
                for _ in range(15):
                    self._apply_throttle(0.65, 1.0)
                    self.fdm.run()
                self._safe_set("ic/h-sl-ft", alt_ft)
                self._safe_set("ic/vc-kts", cruise_kt)
                try:
                    self.fdm.do_trim(1)  # tFull 6-DOF
                except Exception:
                    try:
                        self.fdm.do_trim(0)  # tLongitudinal
                    except Exception:
                        pass
                self.base_elev = self._safe_get("fcs/elevator-cmd-norm", 0.0)
                self.base_ail = self._safe_get("fcs/aileron-cmd-norm", 0.0)
                self.base_rud = self._safe_get("fcs/rudder-cmd-norm", 0.0)
                self.base_pitch_trim = self._safe_get("fcs/pitch-trim-cmd-norm", 0.0)
                self.base_roll_trim = self._safe_get("fcs/roll-trim-cmd-norm", 0.0)
                self.base_yaw_trim = self._safe_get("fcs/yaw-trim-cmd-norm", 0.0)
            if self.retractable_gear:
                self._force_gear_pos(0.0)
            self.prev_on_ground = False

        # Neutralize p51d crash-detect freeze flag if tripped during settle
        self._safe_set("systems/crash-detect/crashed", 0.0)
        # Re-capture actual fuel contents if higher (e.g. X15 tanks filled during _start_engines)
        self._tank_init_lbs = {}
        fuel_now = 0.0
        for ti in range(20):
            try:
                v = float(self.fdm.get_property_value(f"propulsion/tank[{ti}]/contents-lbs"))
                self._tank_init_lbs[ti] = v
                fuel_now += v
            except Exception:
                break
        if fuel_now > self.fuel_cap_lbs:
            self.fuel_cap_lbs = fuel_now
        # Save stock per-unit gear friction coeffs for crisp Space wheel braking + clean restore
        self._base_gear_fric = []
        for gi in range(4):
            self._base_gear_fric.append((
                self._safe_get(f"gear/unit[{gi}]/rolling_friction_coeff", 0.02),
                self._safe_get(f"gear/unit[{gi}]/dynamic_friction_coeff", 0.50),
                self._safe_get(f"gear/unit[{gi}]/static_friction_coeff", 0.80),
            ))
        return self.pack_state()

    def step(self, data: bytes) -> bytes:
        assert self.fdm is not None
        (
            _tag,
            throttle, prop_lever, elev, ail, rud,
            trim_e, trim_a, trim_r,
            flap_norm, gear_cmd, brake_l, brake_r, speedbrake,
            wind_n_mps, wind_e_mps, wind_d_mps, terrain_h_m, dt
        ) = struct.unpack(STEP_FMT, data)

        # Standard JSBSim sign conversions:
        #   -elevator = nose UP (+elev)
        #   +aileron  = bank RIGHT (+ail)
        #   -rudder   = yaw RIGHT (+rud)
        el_cmd = max(-1.0, min(1.0, self.base_elev - elev - trim_e))
        al_cmd = max(-1.0, min(1.0, self.base_ail + ail + trim_a))
        rd_cmd = max(-1.0, min(1.0, self.base_rud - rud - trim_r))

        self._apply_throttle(throttle, prop_lever)
        self._safe_set("fcs/elevator-cmd-norm", el_cmd)
        self._safe_set("fcs/aileron-cmd-norm", al_cmd)
        self._safe_set("fcs/rudder-cmd-norm", rd_cmd)
        self._safe_set("fcs/pitch-trim-cmd-norm", self.base_pitch_trim)
        self._safe_set("fcs/roll-trim-cmd-norm", self.base_roll_trim)
        self._safe_set("fcs/yaw-trim-cmd-norm", self.base_yaw_trim)
        tgt_flap = max(0.0, min(1.0, flap_norm))
        if not self.crashed:
            step_f = max(dt, SIM_DT) / self.flap_transit_s
            if self.flap_pos_ov < tgt_flap:
                self.flap_pos_ov = min(tgt_flap, self.flap_pos_ov + step_f)
            elif self.flap_pos_ov > tgt_flap:
                self.flap_pos_ov = max(tgt_flap, self.flap_pos_ov - step_f)
            self.flap_cmd_ov = self.flap_pos_ov
        self._force_flap_pos(self.flap_pos_ov)
        tgt_gear = 1.0 if gear_cmd > 0.5 else 0.0
        self._safe_set("gear/gear-cmd-norm", tgt_gear)
        # Sabit 1.0 sn iniş takımı hareketi (tüm katlanır takımlı uçaklarda!)
        if self.retractable_gear and not self.crashed:
            step_g = max(dt, SIM_DT) / 1.0
            if self.gear_pos_ov < tgt_gear:
                self.gear_pos_ov = min(tgt_gear, self.gear_pos_ov + step_g)
            elif self.gear_pos_ov > tgt_gear:
                self.gear_pos_ov = max(tgt_gear, self.gear_pos_ov - step_g)
            self._force_gear_pos(self.gear_pos_ov)
        bl_c = max(0.0, min(1.0, brake_l))
        br_c = max(0.0, min(1.0, brake_r))
        both_brk = min(bl_c, br_c)
        self._safe_set("fcs/left-brake-cmd-norm", bl_c)
        self._safe_set("fcs/right-brake-cmd-norm", br_c)
        self._safe_set("fcs/center-brake-cmd-norm", both_brk)
        self._safe_set("fcs/speedbrake-cmd-norm", max(0.0, min(1.0, speedbrake)))
        # Strong anti-skid braking on ALL gear units (fixes X-15 NONE brake_group & weak 0.50 XML tires!)
        if self._base_gear_fric and self.model != "p51d":
            rf_tgt, df_tgt, sf_tgt = (0.55, 0.80, 0.90) if self.model == "c172p" else (0.95, 1.15, 1.20)
            for gi, (rf0, df0, sf0) in enumerate(self._base_gear_fric):
                if both_brk > 0.05:
                    self._safe_set(f"gear/unit[{gi}]/rolling_friction_coeff", max(rf0, rf0 + (rf_tgt - rf0) * both_brk))
                    self._safe_set(f"gear/unit[{gi}]/dynamic_friction_coeff", max(df0, df0 + (df_tgt - df0) * both_brk))
                    self._safe_set(f"gear/unit[{gi}]/static_friction_coeff", max(sf0, sf0 + (sf_tgt - sf0) * both_brk))
                else:
                    self._safe_set(f"gear/unit[{gi}]/rolling_friction_coeff", rf0)
                    self._safe_set(f"gear/unit[{gi}]/dynamic_friction_coeff", df0)
                    self._safe_set(f"gear/unit[{gi}]/static_friction_coeff", sf0)

        self._safe_set("atmosphere/wind-north-fps", wind_n_mps * MPS_TO_FPS)
        self._safe_set("atmosphere/wind-east-fps", wind_e_mps * MPS_TO_FPS)
        self._safe_set("atmosphere/wind-down-fps", wind_d_mps * MPS_TO_FPS)
        self._safe_set("position/terrain-elevation-asl-ft", terrain_h_m / FT_TO_M)
        self._safe_set("systems/crash-detect/crashed", 0.0)

        n_ticks = max(1, min(32, int(round(dt / SIM_DT)))) if dt > 0.0 else 1
        if not self.crashed:
            for _ in range(n_ticks):
                if self.infinite_fuel and self._tank_init_lbs:
                    for ti, init_lbs in self._tank_init_lbs.items():
                        self._safe_set(f"propulsion/tank[{ti}]/contents-lbs", init_lbs)
                if self.model == "Concorde":
                    self._pump_concorde_collectors()
                if self.retractable_gear:
                    self._force_gear_pos(self.gear_pos_ov)
                self._force_flap_pos(self.flap_pos_ov)
                self.fdm.run()
                # Clean crash detection (prevents +1000G spring explosion / freeze jitter!)
                agl_m = self._safe_get("position/h-agl-ft", 10.0) * FT_TO_M
                phi = self._safe_get("attitude/phi-rad", 0.0)
                vy_up = -self._safe_get("velocities/v-down-fps", 0.0) * FPS_TO_MPS
                gz_chk = abs(self._safe_get("accelerations/Nz", 1.0))
                on_gnd = self._any_wow()
                if (on_gnd and not self.prev_on_ground and vy_up < -10.5):
                    self.crashed = True
                    break
                if agl_m < self.cg_to_wheel_m * 0.45 and abs(vy_up) > 3.5:
                    self.crashed = True
                    break
                if agl_m < 1.65 and (abs(phi) > 1.15 or gz_chk > 13.5):
                    self.crashed = True
                    break
                if self.retractable_gear and self.gear_pos_ov < 0.35 and agl_m < max(0.9, self.cg_to_wheel_m * 0.92) and (vy_up < -1.5 or gz_chk > 8.0):
                    self.crashed = True
                    break
                self.prev_on_ground = on_gnd

        return self.pack_state()

    def _pump_concorde_collectors(self) -> None:
        # Concorde.xml feeds Olympus engines 0..3 from tiny 46 lb collector tanks (13..16).
        # Transfer fuel from main tanks (0..12) to prevent false 9.4s flameout in standalone JSBSim.
        for ci in (13, 14, 15, 16):
            cur = self._safe_get(f"propulsion/tank[{ci}]/contents-lbs", -1.0)
            if cur < 0.0 or cur >= 42.0:
                continue
            need = 46.0 - cur
            for mi in range(13):
                avail = self._safe_get(f"propulsion/tank[{mi}]/contents-lbs", 0.0)
                if avail <= 0.5:
                    continue
                take = min(need, avail - 0.5)
                if take <= 0.0:
                    continue
                self._safe_set(f"propulsion/tank[{mi}]/contents-lbs", avail - take)
                cur += take
                need -= take
                if need <= 0.01:
                    break
            self._safe_set(f"propulsion/tank[{ci}]/contents-lbs", cur)

    def _force_gear_pos(self, val: float) -> None:
        self._safe_set("gear/gear-pos-norm", val)
        for i in range(4):
            self._safe_set(f"gear/unit[{i}]/pos-norm", val)

    def _force_flap_pos(self, val: float) -> None:
        val = max(0.0, min(1.0, float(val)))
        self._safe_set("fcs/flap-cmd-norm", val)
        self._safe_set("fcs/flap-pos-norm", val)
        self._safe_set("fcs/flap-pos-deg", val * self.flap_max_deg)

    def _any_wow(self) -> bool:
        assert self.fdm is not None
        agl_m = self._safe_get("position/h-agl-ft", 10.0) * FT_TO_M
        if agl_m > self.cg_to_wheel_m + 1.0:
            return False
        for i in range(4):
            if self._safe_get(f"gear/unit[{i}]/WOW", 0.0) > 0.5:
                return True
        return False

    def pack_state(self) -> bytes:
        assert self.fdm is not None
        lat_deg = self._safe_get("position/lat-gc-deg", LAT0_DEG)
        lon_deg = self._safe_get("position/long-gc-deg", LON0_DEG)
        x_east_m, z_south_m = latlon_to_local(lat_deg, lon_deg)
        y_alt_m = self._safe_get("position/h-sl-ft", 0.0) * FT_TO_M
        agl_m = self._safe_get("position/h-agl-ft", 0.0) * FT_TO_M

        phi = self._safe_get("attitude/phi-rad", 0.0)
        theta = self._safe_get("attitude/theta-rad", 0.0)
        psi = self._safe_get("attitude/psi-rad", 0.0)

        vx_east = self._safe_get("velocities/v-east-fps", 0.0) * FPS_TO_MPS
        vy_up = -self._safe_get("velocities/v-down-fps", 0.0) * FPS_TO_MPS
        vz_south = -self._safe_get("velocities/v-north-fps", 0.0) * FPS_TO_MPS

        p_rad = self._safe_get("velocities/p-rad_sec", 0.0)
        q_rad = self._safe_get("velocities/q-rad_sec", 0.0)
        r_rad = self._safe_get("velocities/r-rad_sec", 0.0)

        ias_kt = self._safe_get("velocities/vc-kts", 0.0)
        tas_kt = self._safe_get("velocities/vtrue-kts", 0.0)
        mach = self._safe_get("velocities/mach", 0.0)
        alpha_deg = self._safe_get("aero/alpha-deg", 0.0)
        beta_deg = self._safe_get("aero/beta-deg", 0.0)

        # Positive = pulling Gs upward along pilot spine
        g_z = self._safe_get("accelerations/n-pilot-z-norm", 0.0)
        if abs(g_z) < 0.001:
            g_z = self._safe_get("accelerations/Nz", 1.0)
        else:
            # In JSBSim n-pilot-z-norm is negative when pulling upright +G!
            g_z = -g_z

        thrust_n = sum(
            self._safe_get(f"propulsion/engine[{i}]/thrust-lbs", 0.0)
            for i in range(self.num_engines)
        ) * LBF_TO_N
        if self.model == "X15":
            rpm = max(0.0, min(100.0, thrust_n / 165000.0 * 100.0))
            rpm_norm = rpm / 100.0
            mp_inhg = rpm
        else:
            rpm = self._safe_get(self.rpm_prop, 0.0)
            rpm_norm = max(0.0, min(1.2, (rpm - self.rpm_min) / max(self.rpm_max - self.rpm_min, 1.0)))
            mp_inhg = rpm if self.is_jet else self._safe_get("propulsion/engine[0]/map-inhg", 0.0)

        fuel_lbs = 0.0
        for ti in range(20):
            try:
                fuel_lbs += float(self.fdm.get_property_value(f"propulsion/tank[{ti}]/contents-lbs"))
            except Exception:
                break
        fuel_pct = max(0.0, min(1.0, fuel_lbs / self.fuel_cap_lbs))

        gear_pos = self.gear_pos_ov if self.retractable_gear else 1.0
        flap_deg = self.flap_pos_ov * self.flap_max_deg
        temp_f = self._safe_get("propulsion/engine[0]/cht-degF", 180.0) if not self.is_jet else self._safe_get("propulsion/engine[0]/egt-degf", 900.0)
        temp_c = (temp_f - 32.0) * 5.0 / 9.0
        on_ground = 1.0 if self._any_wow() else 0.0

        # Temiz kaza dondurma (sıfır +1000G / kamera titreme / salınım!)
        if self.crashed:
            vx_east = vy_up = vz_south = 0.0
            p_rad = q_rad = r_rad = 0.0
            g_z = 1.0
            thrust_n = 0.0
            rpm = 0.0
            rpm_norm = 0.0
            ias_kt = tas_kt = mach = 0.0
            on_ground = 1.0
        else:
            g_z = max(-12.0, min(15.0, g_z))

        # Real JSBSim articulated control surface outputs (fallback to cmd if XML doesn't export pos-rad, e.g. T38)
        el_c = self._safe_get("fcs/elevator-cmd-norm", 0.0)
        al_c = self._safe_get("fcs/aileron-cmd-norm", 0.0)
        rd_c = self._safe_get("fcs/rudder-cmd-norm", 0.0)
        sb_c = self._safe_get("fcs/speedbrake-cmd-norm", 0.0)
        ail_l_rad = self._safe_get("fcs/left-aileron-pos-rad", 0.0)
        ail_r_rad = self._safe_get("fcs/right-aileron-pos-rad", 0.0)
        elev_rad = self._safe_get("fcs/elevator-pos-rad", 0.0)
        rud_rad = self._safe_get("fcs/rudder-pos-rad", 0.0)
        sb_pos = self._safe_get("fcs/speedbrake-pos-norm", 0.0)
        if abs(ail_l_rad) < 1e-5 and abs(ail_r_rad) < 1e-5 and abs(al_c) > 0.01:
            ail_l_rad = al_c * 0.35
            ail_r_rad = -al_c * 0.35
        if abs(elev_rad) < 1e-5 and abs(el_c) > 0.01:
            elev_rad = el_c * 0.35
        if abs(rud_rad) < 1e-5 and abs(rd_c) > 0.01:
            rud_rad = rd_c * 0.38
        if sb_pos < 1e-4 and sb_c > 0.01:
            sb_pos = sb_c

        return struct.pack(
            STAT_FMT, b"STAT",
            x_east_m, y_alt_m, z_south_m, self.cg_to_wheel_m,
            phi, theta, psi,
            vx_east, vy_up, vz_south,
            p_rad, q_rad, r_rad,
            ias_kt, tas_kt, mach, alpha_deg, beta_deg, g_z,
            rpm, rpm_norm, mp_inhg, thrust_n, fuel_pct,
            gear_pos, flap_deg, temp_c, agl_m, on_ground, 1.0 if self.crashed else 0.0,
            ail_l_rad, ail_r_rad, elev_rad, rud_rad, sb_pos,
        )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=45151)
    parser.add_argument("--parent-pid", type=int, default=0)
    parser.add_argument("--data-dir", type=str, default=None)
    args = parser.parse_args()

    bridge = JSBSimBridge(data_dir=args.data_dir)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("127.0.0.1", args.port))
    sock.settimeout(0.25)

    try:
        while True:
            if not pid_alive(args.parent_pid):
                break
            try:
                data, addr = sock.recvfrom(4096)
            except socket.timeout:
                continue
            if len(data) < 4:
                continue
            cmd = data[:4]
            if cmd == b"PING":
                sock.sendto(b"PONG", addr)
            elif cmd == b"INF1":
                bridge.infinite_fuel = True
                sock.sendto(b"OK!!", addr)
            elif cmd == b"INF0":
                bridge.infinite_fuel = False
                sock.sendto(b"OK!!", addr)
            elif cmd == b"QUIT":
                break
            elif cmd == b"LOAD":
                try:
                    cfg = json.loads(data[4:].decode("utf-8"))
                    resp = bridge.load(cfg)
                    sock.sendto(resp, addr)
                except Exception as exc:
                    err = b"ERR!" + str(exc).encode("utf-8")[:500]
                    sock.sendto(err, addr)
            elif cmd == b"STEP" and len(data) >= STEP_SIZE and bridge.fdm is not None:
                try:
                    resp = bridge.step(data[:STEP_SIZE])
                    sock.sendto(resp, addr)
                except Exception as exc:
                    err = b"ERR!" + str(exc).encode("utf-8")[:500]
                    sock.sendto(err, addr)
    finally:
        sock.close()


if __name__ == "__main__":
    main()
