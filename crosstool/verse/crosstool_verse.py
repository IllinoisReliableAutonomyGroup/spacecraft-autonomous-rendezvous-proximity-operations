#!/usr/bin/env python
"""Verse reference data for the cross-tool comparison of the simplified docking benchmark (crosstool/README.md).

Runs, with the agent, sensor and controller of demo/aprod/orbital_docking_demo_ver_simple_same_real.py
(Verse tag tacas27-sensor-programs, artifact v1.0.2-ae):
  * five point simulations (scenario.simulate(3600, 1), numpy seeded with 0 before each) -> sim_k.csv, sim_resets.json
  * one verification (scenario.verify(3600, 1), timed alone)              -> reach_hull.csv, diam.csv, transitions.json,
                                                                              result.json, tree.json

Usage, from the artifact root after `bash env/native.sh` (the script changes into the Verse checkout, nothing there is modified):
  PYTHONWARNINGS=ignore ./venv/bin/python crosstool/verse/crosstool_verse.py --out crosstool/verse/out
--verse-root defaults to the artifact's Verse submodule (../../verse relative to this file).
"""
import argparse
import csv
import json
import os
import platform
import socket
import subprocess
import sys
import time
from enum import Enum, auto

import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument("--verse-root", default=os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "verse")))
ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "out"))
ap.add_argument("--skip-sim", action="store_true")
ap.add_argument("--skip-verify", action="store_true")
args = ap.parse_args()

VERSE = os.path.abspath(args.verse_root)
APROD = os.path.join(VERSE, "demo", "aprod")
OUT = os.path.abspath(args.out)
os.chdir(VERSE)                      # the demo names its controller by a repo-relative path
sys.path[:0] = [APROD, VERSE]        # same module resolution as run_row.sh (PYTHONPATH=$V:$A, script dir first)
os.makedirs(OUT, exist_ok=True)

import plotly.graph_objects as go    # noqa: E402
import webbrowser                    # noqa: E402
go.Figure.show = lambda self, *a, **k: None          # never open a browser
webbrowser.open = webbrowser.open_new = webbrowser.open_new_tab = lambda *a, **k: True

from orbital_docking_agent_simple_same_real import OrbitalAgent, A, B, g, Q, R, n, m, u_limit  # noqa: E402
from orbital_docking_sensor_simple_same_real import OrbitalSensor, epsilon, epsilon_vel          # noqa: E402
from verse import Scenario, ScenarioConfig                                                      # noqa: E402
from verse.utils.star_diams import time_step_diameter_rect                                      # noqa: E402
from scipy.linalg import solve_continuous_are                                                   # noqa: E402

try:
    from parsed_wrap import clear_parse_cache   # the demo clears this cache first; harmless here
    clear_parse_cache()
except Exception as ex:  # pragma: no cover
    print("clear_parse_cache unavailable:", ex)

# ----------------------------------------------------------------------------- scenario, exactly as in the demo
CTRL = "./demo/aprod/orbital_docking_controller_simple_same_real.py"
T, TS = 3600, 1
n_nmt = 0.0012
ry = 75
base = [0, ry + 10, 0, n_nmt / 2 * ry * .9, 0, 0]       # x(0)
x0_nmt = [0, ry, 0, n_nmt / 2 * ry, 0, 0]               # r(0)
x0_l = np.array(base + x0_nmt + [-2.5 for _ in range(3)] + [0 for _ in range(5)])
x0_u = np.array(base + x0_nmt + [2.5 for _ in range(3)] + [0 for _ in range(5)])


class GOMode(Enum):
    Passive = auto()
    Active = auto()


class MoveMode(Enum):
    NMT = auto()
    Docking = auto()


NAMES = ["x", "y", "z", "vx", "vy", "vz", "rx", "ry", "rz", "rvx", "rvy", "rvz",
         "ex", "ey", "ez", "evx", "evy", "evz", "timer", "time"]
STATE18 = NAMES[:18]


class SimSensor(OrbitalSensor):
    """Simulation branch of the committed sensor, repaired.

    The committed `sense(..., simulate=True)` never fills `disc` and then reads disc['ego.go_mode'] (KeyError), and
    it names the reference coordinates hx..hvz although the controller's State calls them rx..rvz. This subclass
    returns the 20 continuous variables under the controller's names and the two modes, and keeps the committed
    ground-update noise model verbatim: when go_mode is Active the position error is a point uniform in the ball of
    radius `epsilon` (0.5 km) and the velocity error uniform in the ball of radius `epsilon_vel` (1e-5 km/s). The
    verification branch (simulate=False) is the committed code, untouched."""

    def sense(self, agent, state_dict, lane_map=None, simulate=True):
        if not simulate:
            return super().sense(agent, state_dict, lane_map, simulate)
        row, mode = state_dict["deputy"][0], state_dict["deputy"][1]
        cont = {"ego." + nm: row[1 + i] for i, nm in enumerate(NAMES)}
        disc = {"ego.go_mode": mode[0], "ego.move_mode": mode[1]}
        if disc["ego.go_mode"] == "Active":
            dir = np.random.normal(size=3)
            dir /= np.linalg.norm(dir)
            rad = epsilon * np.cbrt(np.random.uniform(0, 1))
            err_pos = rad * dir
            cont["ego.ex"], cont["ego.ey"], cont["ego.ez"] = err_pos[0], err_pos[1], err_pos[2]
            dir_vel = np.random.normal(size=3)
            dir_vel /= np.linalg.norm(dir_vel)
            rad_vel = epsilon_vel * np.cbrt(np.random.uniform(0, 1))
            err_vel = rad_vel * dir_vel
            cont["ego.evx"], cont["ego.evy"], cont["ego.evz"] = err_vel[0], err_vel[1], err_vel[2]
        return cont, disc, {"others": len(state_dict) - 1}


def make_scenario(sensor, lower, upper):
    sc = Scenario(ScenarioConfig(init_seg_length=1, parallel=False))
    sc.add_agent(OrbitalAgent("deputy", file_name=CTRL))
    sc.set_sensor(sensor)
    sc.set_init([[list(map(float, lower)), list(map(float, upper))]], [(GOMode.Passive, MoveMode.NMT)])
    return sc


def deputy_nodes(tree):
    """(node, trace array) for every node that has a deputy trace, by node id."""
    out = []
    for nd in sorted(tree.nodes, key=lambda q: q.id):
        if "deputy" in nd.trace and len(nd.trace["deputy"]) > 0:
            out.append((nd, np.asarray(nd.trace["deputy"], dtype=float)))
    return out


def parent_map(tree):
    par = {tree.root.id: None}
    for nd in tree.nodes:
        for c in nd.child:
            par[c.id] = nd.id
    return par


def control_map(mode):
    """u = M @ (x, r, e) for the mode (target r in NMT, 0 in Docking)."""
    return np.hstack([-g, g if mode[1] == "NMT" else np.zeros((3, 6)), -g])


def u_norm(state20, mode):
    return float(np.linalg.norm(control_map(mode) @ state20[:18]))


def u_bound(lo18, hi18, mode):
    """Sound bound on ||u||_2 over the box [lo18, hi18]: ||M c|| + sum_j ||M[:, j]|| h_j."""
    M = control_map(mode)
    c = (lo18 + hi18) / 2
    h = (hi18 - lo18) / 2
    return float(np.linalg.norm(M @ c) + sum(np.linalg.norm(M[:, j]) * h[j] for j in range(18)))


def u_lower(lo18, hi18, mode):
    """Sound lower bound on ||u||_2 over the box: max(0, ||M c|| - sum_j ||M[:, j]|| h_j)."""
    M = control_map(mode)
    c = (lo18 + hi18) / 2
    h = (hi18 - lo18) / 2
    return float(max(0.0, np.linalg.norm(M @ c) - sum(np.linalg.norm(M[:, j]) * h[j] for j in range(18))))


def intervals(ts):
    """Maximal runs of consecutive integers in the sorted list ts, as [first, last] pairs."""
    out = []
    for t in ts:
        if out and t == out[-1][1] + 1:
            out[-1][1] = t
        else:
            out.append([int(t), int(t)])
    return out


def fmt(v):
    return repr(float(v))


def git(cmd, cwd):
    try:
        return subprocess.check_output(["git"] + cmd, cwd=cwd, text=True).strip()
    except Exception:
        return None


# ----------------------------------------------------------------------------- 4a: simulations
E0 = [(2.5, 2.5, 2.5), (-2.5, -2.5, -2.5), (2.5, -2.5, 0.0), (0.0, 0.0, 0.0), (-1.25, 2.5, -0.5)]
sim_summary = {"seed": 0, "rng": "np.random.seed(0) immediately before each scenario.simulate(3600, 1)",
               "u_limit": u_limit, "runs": []}
if not args.skip_sim:
    for k, e0 in enumerate(E0, 1):
        pt = np.array(base + x0_nmt + list(e0) + [0.0] * 5)
        np.random.seed(0)
        sc = make_scenario(SimSensor(), pt, pt)
        t0 = time.perf_counter()
        tree = sc.simulate(T, TS)
        sim_time = time.perf_counter() - t0
        par = parent_map(tree)
        byid = {nd.id: nd for nd in tree.nodes}
        rows = {}                       # t -> (height, row, mode); the deepest node wins at a transition time
        umax, umax_t, umax_mode = -1.0, None, None
        for nd, arr in deputy_nodes(tree):
            mode = tuple(nd.mode["deputy"])
            for row in arr:
                t = int(round(row[0]))
                assert abs(row[0] - t) < 1e-9, row[0]
                un = u_norm(row[1:], mode)
                if un > umax:
                    umax, umax_t, umax_mode = un, t, mode
                if t not in rows or nd.height >= rows[t][0]:
                    rows[t] = (nd.height, row, mode)
        assert set(rows) == set(range(T + 1)), sorted(set(range(T + 1)) - set(rows))[:5]
        resets = []
        for nd, arr in deputy_nodes(tree):
            mode = tuple(nd.mode["deputy"])
            if mode[0] != "Active":
                continue
            assert arr.shape[0] == 1 and len(nd.child) == 1
            child = nd.child[0]
            crow = np.asarray(child.trace["deputy"][0], dtype=float)
            prow = np.asarray(byid[par[nd.id]].trace["deputy"][-1], dtype=float)
            assert crow[0] == arr[0, 0] == prow[0]
            resets.append({
                "t": float(arr[0, 0]),
                "mode_before": list(byid[par[nd.id]].mode["deputy"]),
                "mode_transient": list(mode),
                "mode_after": list(child.mode["deputy"]),
                "timer_before": float(prow[19]),
                "e_before": prow[13:19].tolist(),
                "e_after": crow[13:19].tolist(),
                "e_after_pos_norm": float(np.linalg.norm(crow[13:16])),
                "e_after_vel_norm": float(np.linalg.norm(crow[16:19])),
                "x_at_reset": crow[1:7].tolist(),
                "r_at_reset": crow[7:13].tolist(),
            })
        with open(os.path.join(OUT, f"sim_{k}.csv"), "w", newline="") as fh:
            w = csv.writer(fh)
            w.writerow(["t"] + STATE18)
            for t in range(T + 1):
                row = rows[t][1]
                w.writerow([t] + [fmt(v) for v in row[1:19]])
        u_t = np.array([u_norm(rows[t][1][1:], rows[t][2]) for t in range(T + 1)])   # unclamped ||u|| on the CSV rows
        above = [t for t in range(T + 1) if u_t[t] > u_limit]
        sim_summary["runs"].append({
            "k": k, "file": f"sim_{k}.csv", "e0": list(e0),
            "x0": list(map(float, base)), "r0": list(map(float, x0_nmt)),
            "n_nodes": len(tree.nodes), "simulate_s": sim_time,
            "node_modes_and_starts": [[list(nd.mode["deputy"]), float(nd.start_time)] for nd in sorted(tree.nodes, key=lambda q: q.id)],
            "resets": resets,
            "max_u_norm": umax, "max_u_norm_t": umax_t, "max_u_norm_mode": list(umax_mode),
            "clamp_active": bool(umax > u_limit),
            "u_above_limit_steps": len(above), "u_above_limit_intervals": intervals(above),
            "u_norm_at": {str(t): float(u_t[t]) for t in (0, 899, 900, 1799, 1800, 1801, 1850, 1883, 1884, 1900, 2000, 2700, 3600)},
            "final_state": rows[T][1][1:19].tolist(),
        })
        print(f"[sim {k}] e0={e0} nodes={len(tree.nodes)} max||u||={umax:.4f} at t={umax_t} resets at "
              f"{[r['t'] for r in resets]} ({sim_time:.2f} s)", flush=True)
    with open(os.path.join(OUT, "sim_resets.json"), "w") as fh:
        json.dump(sim_summary, fh, indent=1)

# ----------------------------------------------------------------------------- 4b: verification
if not args.skip_verify:
    sc = make_scenario(OrbitalSensor(), x0_l, x0_u)
    t0 = time.perf_counter()
    tree = sc.verify(T, TS)
    runtime = time.perf_counter() - t0
    print(f"[verify] {runtime:.3f} s, {len(tree.nodes)} nodes", flush=True)
    try:
        tree.dump(os.path.join(OUT, "tree.json"))
    except Exception as ex:
        print("tree.dump failed:", ex)

    diam_verse = [float(d) for d in time_step_diameter_rect(tree, T, TS)]   # the demo's metric, verbatim
    assert len(diam_verse) == T, len(diam_verse)

    par = parent_map(tree)
    segs = {}            # step t -> [(node id, mode, lo20, hi20)] for the tube segment over [t, t+1]
    nodes_info = []
    for nd, arr in deputy_nodes(tree):
        mode = tuple(nd.mode["deputy"])
        lo, hi = arr[0::2], arr[1::2]
        assert lo.shape == hi.shape and np.allclose(hi[:, 0] - lo[:, 0], TS), nd.id
        for l, h in zip(lo, hi):
            t = int(round(l[0]))
            assert abs(l[0] - t) < 1e-9
            segs.setdefault(t, []).append((nd.id, mode, l[1:], h[1:]))
        init = np.asarray(nd.init["deputy"], dtype=float).reshape(2, -1)
        nodes_info.append({
            "id": nd.id, "parent": par[nd.id], "children": [c.id for c in nd.child], "height": nd.height,
            "mode": list(mode), "start_time": float(nd.start_time),
            "t_first": float(lo[0, 0]), "t_end": float(hi[-1, 0]), "n_segments": int(lo.shape[0]),
            "init_lower": init[0].tolist(), "init_upper": init[1].tolist(),
        })
    assert sorted(segs) == list(range(T)), (min(segs), max(segs), len(segs))

    L1_verse, L1_18, Linf_18, ub, lb, hull_lo, hull_hi, alive, w_timer, w_time = [], [], [], [], [], [], [], [], [], []
    for t in range(T):
        S = segs[t]
        L1_verse.append(max(float(np.sum(np.abs(h - l))) for _, _, l, h in S))
        L1_18.append(max(float(np.sum(np.abs(h[:18] - l[:18]))) for _, _, l, h in S))
        Linf_18.append(max(float(np.max(h[:18] - l[:18])) for _, _, l, h in S))
        ub.append(max(u_bound(l[:18], h[:18], md) for _, md, l, h in S))
        lb.append(min(u_lower(l[:18], h[:18], md) for _, md, l, h in S))
        hull_lo.append(np.min([l for *_, l, _h in S], axis=0))
        hull_hi.append(np.max([h for *_, _l, h in S], axis=0))
        alive.append(";".join(str(i) for i, *_ in S))
        w_timer.append(max(float(h[18] - l[18]) for _, _, l, h in S))
        w_time.append(max(float(h[19] - l[19]) for _, _, l, h in S))
    assert np.allclose(L1_verse, diam_verse, rtol=0, atol=1e-9), np.max(np.abs(np.array(L1_verse) - diam_verse))

    with open(os.path.join(OUT, "reach_hull.csv"), "w", newline="") as fh:
        w = csv.writer(fh)
        hdr = ["t"]
        for nm in NAMES:
            hdr += [nm + "_lo", nm + "_hi"]
        w.writerow(hdr + ["nodes_alive"])
        for t in range(T):
            vals = []
            for j in range(20):
                vals += [fmt(hull_lo[t][j]), fmt(hull_hi[t][j])]
            w.writerow([t] + vals + [alive[t]])

    with open(os.path.join(OUT, "diam.csv"), "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["t", "diam_L1_verse", "diam_L1_state18", "width_inf_state18", "u_bound", "u_lower_bound", "width_timer", "width_time", "nodes_alive"])
        for t in range(T):
            w.writerow([t, fmt(diam_verse[t]), fmt(L1_18[t]), fmt(Linf_18[t]), fmt(ub[t]), fmt(lb[t]), fmt(w_timer[t]), fmt(w_time[t]), alive[t]])

    ground_updates = []
    for info in nodes_info:
        if info["mode"][0] == "Active":
            ch = next(q for q in nodes_info if q["id"] == info["children"][0])
            ground_updates.append({"t": info["start_time"], "mode_before": next(q for q in nodes_info if q["id"] == info["parent"])["mode"],
                                   "mode_after": ch["mode"], "transient_node": info["id"], "node_after": ch["id"],
                                   "e_box_after": [ch["init_lower"][12:18], ch["init_upper"][12:18]]})
    with open(os.path.join(OUT, "transitions.json"), "w") as fh:
        json.dump({"horizon": T, "time_step": TS, "n_nodes": len(tree.nodes), "nodes": nodes_info,
                   "ground_updates": ground_updates,
                   "semantics": [
                       "Each node's trace is a list of 1 s segments; row 2k is the lower corner at time t_k, row 2k+1 the upper corner at t_k+1; "
                       "the rectangle over-approximates the flow on [t_k, t_k+1]. t_first/t_end are the first lower and last upper times.",
                       "A guard is evaluated once per segment on the lower-time row's clocks; `timer >= 900` fires on the segment [900, 901]. "
                       "The child (go_mode Active) starts at 900 with init = reset of the parent's rectangle over [900, 901]; it has one segment "
                       "[900, 901]; its own child (Passive, error reset) also starts at 900 with init = that rectangle with e replaced by the box. "
                       "The parent's trace keeps its segment [900, 901], so three nodes are alive on step 900.",
                   ]}, fh, indent=1)

    diam_0 = 15.0
    FI, AI = diam_verse[-1] / diam_0, float(np.mean(diam_verse)) / diam_0
    FI18, AI18 = L1_18[-1] / diam_0, float(np.mean(L1_18)) / diam_0
    ub_arg = int(np.argmax(ub))
    S_care = solve_continuous_are(A, B, Q, R)
    g_care = np.linalg.inv(R) @ B.T @ S_care
    cpu = None
    try:
        for line in subprocess.check_output(["lscpu"], text=True).splitlines():
            if line.startswith("Model name"):
                cpu = line.split(":", 1)[1].strip()
    except Exception:
        cpu = platform.processor()
    import scipy
    sim_umax = max((r["max_u_norm"] for r in sim_summary["runs"]), default=None)
    result = {
        "tool": "Verse",
        "verse_commit": git(["rev-parse", "HEAD"], VERSE), "verse_tag": git(["tag", "--points-at", "HEAD"], VERSE),
        "artifact": "IllinoisReliableAutonomyGroup/spacecraft-autonomous-rendezvous-proximity-operations",
        "artifact_tag": git(["describe", "--tags", "--always"], os.path.dirname(VERSE)),
        "driver": "orbital_docking_demo_ver_simple_same_real.py (agent, sensor, controller imported unchanged; see crosstool_verse.py)",
        "hostname": socket.gethostname(), "cpu_model": cpu, "os": platform.platform(),
        "python_version": platform.python_version(), "numpy_version": np.__version__, "scipy_version": scipy.__version__,
        "reachability_method": "DryVR (ScenarioConfig(init_seg_length=1, parallel=False), default method)",
        "horizon_s": T, "time_step_s": TS, "runtime_s": runtime, "runtime_note": "time.perf_counter() around scenario.verify(3600, 1) only",
        "n_nodes": len(tree.nodes), "n_steps": T,
        "diam_0": diam_0,
        "F_I": FI, "A_I": AI, "diam_final": diam_verse[-1], "diam_mean": float(np.mean(diam_verse)),
        "F_I_state18": FI18, "A_I_state18": AI18, "diam_final_state18": L1_18[-1], "diam_mean_state18": float(np.mean(L1_18)),
        "width_inf_final_state18": Linf_18[-1], "width_inf_max_state18": max(Linf_18),
        "metric_note": "F_I and A_I use time_step_diameter_rect verbatim (as the demo prints): L1 width of each node's segment "
                       "rectangle over all 20 trace coordinates, clocks included, max over nodes alive at the step, divided by 15. "
                       "The *_state18 values drop the two clock coordinates.",
        "u_limit": u_limit,
        "u_bound_max": max(ub), "u_bound_argmax_t": ub_arg, "u_bound_final": ub[-1],
        "u_bound_max_before_docking": max(ub[:1800]), "u_bound_argmax_t_before_docking": int(np.argmax(ub[:1800])),
        "u_bound_steps_above_limit": int(sum(1 for v in ub if v > u_limit)),
        "u_bound_intervals_above_limit": intervals([t for t in range(T) if ub[t] > u_limit]),
        "u_lower_bound_intervals_above_limit": intervals([t for t in range(T) if lb[t] > u_limit]),
        "u_bound_note": "u_bound per step: max over nodes alive of ||M c||_2 + sum_j ||M[:,j]||_2 h_j, M = [-g, g or 0, -g] on (x, r, e), "
                        "c and h the center and half-widths of the node's segment rectangle (a sound upper bound on ||u||_2 before the clamp "
                        "over the reach set). u_lower_bound: min over nodes alive of max(0, ||M c|| - sum_j ||M[:,j]|| h_j); where it exceeds "
                        "u_limit the clamp is active on the whole reach set.",
        "u_sim_max": sim_umax,
        "u_sim_intervals_above_limit": {str(r["k"]): r["u_above_limit_intervals"] for r in sim_summary["runs"]},
        "ground_updates": ground_updates,
        "transition_times": [gu["t"] for gu in ground_updates],
        "n_mean_motion": n, "mass": m,
        "A": A.tolist(), "B": B.tolist(), "Q": Q.tolist(), "R": R.tolist(),
        "g_12digits": [[float(f"{v:.12g}") for v in row] for row in g],
        "g_full": g.tolist(),
        "g_recomputed_care_max_abs_diff": float(np.max(np.abs(g - g_care))),
        "notes": [
            "The 2-norm clamp IS active: at the switch to Docking (t = 1800) the target jumps from r to 0 while x is about (32, -42, 0) km, "
            "so ||g (0 - x - e)||_2 is about 60 > 25. In every simulation the unclamped ||u|| exceeds 25 on t = 1800..1883 (84 steps) and "
            "the applied thrust is saturated at 25 there; on the reach set the box bound exceeds 25 on the intervals listed in "
            "u_bound_intervals_above_limit and the lower bound certifies saturation on u_lower_bound_intervals_above_limit. The closed loop "
            "is therefore nonlinear on that window and the other tools must implement u = sat_25(g(target - x - e)). Before 1800 no simulation "
            "clamps (max ||u|| 12.98 at t = 0); the box bound before 1800 peaks at about 31.9 at t = 900 because x and e widths are added "
            "although they are anti-correlated (x + e tracks r), so it does not certify linearity on 673..900 either.",
            "Transition timing: the timer guard is checked once per 1 s segment on the lower-time row (the sensor passes trace[0][19] "
            "for both bounds of timer and time); it fires on the segment [900, 901]. The Active node and the following Passive node "
            "both start at t = 900 (not 901): the error reset to [-0.5, 0.5]^3 x [-1e-5, 1e-5]^3 is in force from t = 900 on. "
            "Same at 1800 (with the switch to Docking) and 2700. Simulation does the same at the trace row t = 900, 1800, 2700.",
            "Reset set: the child's initial rectangle is the parent's whole segment rectangle over [900, 901] (hull of 1 s of flow), "
            "and the Passive grandchild starts from the Active node's segment rectangle over [900, 901] again, so x and r are smeared "
            "by two 1 s hulls at every ground update. The parent keeps its segment [900, 901]; three nodes are alive on step 900.",
            "Clocks have nonzero width in the tube: each segment rectangle spans [t_k, t_k+1] (width 1 for timer and time), the agent "
            "truncates the clocks with int() in TC_simulate, and the reset rectangles carry the widths forward, so by the last node "
            "timer has width 1..1.5 and time 6.5. time_step_diameter_rect sums all 20 coordinates, so the demo's F/I and A/I include "
            "about 7.5 units of clock width at the end; F_I_state18 and A_I_state18 are the 18-state values crosstool/README.md defines.",
            "The committed sensor's simulation branch raises KeyError('ego.go_mode') (disc never filled, reference named hx not rx); "
            "scenario.simulate cannot run with it. SimSensor in crosstool_verse.py repairs the branch and keeps the committed noise model "
            "(uniform in the ball of radius 0.5 km / 1e-5 km/s, normal direction times cbrt(uniform) radius). Verification uses the committed sensor.",
            "The reset values that appear in sim_k.csv at t = 900, 1800, 2700 are the ones Verse applied; Verse calls the sensor more than once "
            "per Active node, so they are not the first draws after the seed. scenario.simulate also draws one np.random.uniform of 20 values "
            "for the (degenerate) initial rectangle before the run. The draw sequence does not depend on the state, so all five runs apply "
            "the same reset values (see sim_resets.json).",
            "Each row t of reach_hull.csv and diam.csv is the segment [t, t+1] (t = 0..3599), the same window time_step_diameter_rect uses; "
            "the final step is [3599, 3600].",
            "DryVR seeds its sample points with random.seed(i), so verify is deterministic; the demo does not seed numpy before verify and neither does this script.",
        ],
    }
    with open(os.path.join(OUT, "result.json"), "w") as fh:
        json.dump(result, fh, indent=1)
    print(f"[verify] F/I: {FI:.5f}, A/I: {AI:.5f} (raw final {diam_verse[-1]:.5f}, raw average {np.mean(diam_verse):.5f}); "
          f"state18: F/I {FI18:.5f}, A/I {AI18:.5f}; u bound max {max(ub):.4f} at t={ub_arg}; sim max ||u|| {sim_umax}", flush=True)
    print("[verify] nodes:", [(q["id"], q["mode"], q["start_time"], q["t_first"], q["t_end"]) for q in nodes_info], flush=True)
