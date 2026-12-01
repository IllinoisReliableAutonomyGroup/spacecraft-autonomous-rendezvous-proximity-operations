#!/usr/bin/env python
"""Tabulate the rows under out/ and check them against expected_results.json.

For every out/<row>/ written by run_row.sh: runtime and node count from tree_runs.jsonl, A/I and F/I from the scenario
script's output in run.log, the property check from verdict.json (docking rows) or separation.json (the others), and the
constants in effect from config.txt, and on the docking sensitivity rows the witness counts of the simulation probe from
sim_summary.json (seed 0, 20 runs) and any sim_summary_s<seed>_n<N>.json a SIM_ONLY run left. Each present row is compared with
expected_results.json: the constants exactly, the verdict exactly ('violated' accepted where 'inconclusive' is expected), A/I and
F/I within the tolerance given there (the continuous post bloats sampled trajectories, so they vary between runs), certified
separations within theirs, witness counts within witness_abs. Runtimes are reported, not checked. Exit status 1 if a present row fails.

usage: python collect_results.py <out_dir> [--expected expected_results.json] [--markdown table.md]
"""
import sys, os, re, json, argparse, glob

ap = argparse.ArgumentParser()
ap.add_argument("out_dir")
ap.add_argument("--expected", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "expected_results.json"))
ap.add_argument("--markdown", default=None, help="also write the table to this file")
a = ap.parse_args()
exp = json.load(open(a.expected)); tol = exp["tolerance"]


def close(x, y, rel, ab):
    return x is not None and y is not None and abs(x - y) <= max(ab, rel * abs(y))


def read_log(path):
    ai = fi = ai_sim = fi_sim = None; traceback = False
    for line in open(path, errors="replace"):
        m = re.match(r"\s*F/I:\s*([0-9.]+),\s*A/I:\s*([0-9.]+)", line)
        if m and fi is None:
            fi, ai = float(m.group(1)), float(m.group(2))
        m = re.search(r"Sim results:\s*F/I:\s*([0-9.]+),\s*A/I:\s*([0-9.]+)", line)
        if m:
            fi_sim, ai_sim = float(m.group(1)), float(m.group(2))
        traceback |= "Traceback" in line
    return ai, fi, ai_sim, fi_sim, traceback


def read_config(path):
    """{'dock': [epsilon, timer], 'ra': [epsilon, timer]} from the lines run_row.sh recorded."""
    cfg = {"dock": [None, None], "ra": [None, None]}
    for line in open(path):
        fam = "dock" if "orbital_docking" in line else "ra" if "orbital_ra" in line else None
        if fam is None:
            continue
        m = re.search(r"epsilon = ([0-9.]+)", line)
        if m: cfg[fam][0] = float(m.group(1))
        m = re.search(r"ego\.timer >= ([0-9]+)", line)
        if m: cfg[fam][1] = int(m.group(1))
    return cfg


def fmt(x, nd=2):
    return "–" if x is None else f"{x:.{nd}f}"


table, failed, seen = [], [], set()
for row, e in exp["rows"].items():
    d = os.path.join(a.out_dir, row)
    if not os.path.isdir(d):
        continue
    seen.add(row)
    problems = []
    runtime = nodes = None
    runs = os.path.join(d, "tree_runs.jsonl")
    if os.path.exists(runs):
        last = json.loads(open(runs).read().strip().splitlines()[-1])
        runtime, nodes = last["runtime_s"], last["nodes"]
    else:
        problems.append("no tree")
    ai = fi = None
    log = os.path.join(d, "run.log")
    if os.path.exists(log):
        ai, fi, ai_sim, fi_sim, tb = read_log(log)
        if tb: problems.append("traceback in run.log")
        if ai is None: problems.append("no A/I, F/I in run.log")
        else:
            if not close(ai, e["AI"], tol["ratio_rel"], tol["ratio_abs"]): problems.append(f"A/I {ai:.2f} vs {e['AI']:.2f}")
            if not close(fi, e["FI"], tol["ratio_rel"], tol["ratio_abs"]): problems.append(f"F/I {fi:.2f} vs {e['FI']:.2f}")
    else:
        problems.append("no run.log")
    cfg_txt = ""
    cfgf = os.path.join(d, "config.txt")
    if os.path.exists(cfgf) and e.get("config"):
        cfg = read_config(cfgf)
        for fam, want in e["config"].items():
            have = cfg[fam]
            cfg_txt = f"{fam}: eps {have[0]} km, T {have[1]} s"
            if have != want: problems.append(f"constants in effect {fam} {have} differ from {want}")
    verdict, check_txt = None, ""
    try:
        if e["check"] == "docking":
            v = json.load(open(os.path.join(d, "verdict.json")))
            verdict = "verified" if v["goal_verified"] and v["mode_entry_verified"] else "inconclusive"
            check_txt = f"goal {'holds' if v['goal_verified'] else 'FAILS'}; entry box {'inside B' if v['mode_entry_verified'] else 'leaves B'}"
        elif e["check"] == "separation":
            s = json.load(open(os.path.join(d, "separation.json")))
            m = min(p["min_lower"] for p in s["pairs"].values())
            verdict = "verified" if m >= e["threshold"] else "inconclusive"
            check_txt = f"certified separation {m:.2f} {s['unit']} (threshold {e['threshold']})"
            if not close(m, e["min_separation"], tol["separation_rel"], tol["separation_abs"]): problems.append(f"separation {m:.3f} vs {e['min_separation']}")
        elif e["check"] == "rdv":
            s = json.load(open(os.path.join(d, "separation.json")))
            m = min(p["min_lower"] for p in s["pairs"].values())
            ok = bool(s.get("all_leaves_in_mode")) and s["leaf_upper_max"] <= e["eps_R"] and m >= e["d_min"]
            verdict = "verified" if ok else "inconclusive"
            check_txt = (f"leaves {'all' if s.get('all_leaves_in_mode') else 'NOT all'} Complete; leaf upper bound {s['leaf_upper_max']:.2f} {s['unit']} "
                         f"(eps_R {e['eps_R']}); lower bound over the run {m:.2f} {s['unit']} (d_min {e['d_min']})")
            if not close(m, e["min_separation"], tol["separation_rel"], tol["separation_abs"]): problems.append(f"separation {m:.3f} vs {e['min_separation']}")
    except FileNotFoundError as err:
        problems.append(f"missing {os.path.basename(err.filename)}")
    simf = os.path.join(d, "sim_summary.json")
    if e.get("sim") and os.path.exists(simf):
        sm = json.load(open(simf))
        check_txt += f"; simulation: {sm['witnesses']} of {sm['N']} runs enter Docking outside B (seed {sm['seed']})"
        want = e["sim"].get("witnesses")
        if want is not None and abs(sm["witnesses"] - want) > tol.get("witness_abs", 0): problems.append(f"witnesses {sm['witnesses']} vs {want} (seed {sm['seed']})")
        if sm["witnesses"] > 0: verdict = "violated"
        for f in sorted(glob.glob(os.path.join(d, "sim_summary_s*_n*.json"))):
            s2 = json.load(open(f))
            check_txt += f"; {s2['N']}-run probe (seed {s2['seed']}): {s2['witnesses']} outside B"
            want2 = e["sim"].get(f"witnesses_seed{s2['seed']}_n{s2['N']}")
            if want2 is not None and abs(s2["witnesses"] - want2) > tol.get("witness_abs", 0): problems.append(f"{s2['N']}-run witnesses {s2['witnesses']} vs {want2}")
            if s2["witnesses"] > 0: verdict = "violated"
    elif e.get("sim"):
        check_txt += "; simulation probe not run"
    if e.get("verdict") and verdict != e["verdict"] and not (verdict == "violated" and e["verdict"] == "inconclusive"):
        problems.append(f"verdict {verdict} vs {e['verdict']}")
    status = "ok" if not problems else "FAIL: " + "; ".join(problems)
    if problems: failed.append(row)
    table.append((row, e["n"], runtime, e.get("runtime_s"), ai, e["AI"], fi, e["FI"], verdict, e.get("verdict"), check_txt, cfg_txt, status))

for row in sorted(os.listdir(a.out_dir)) if os.path.isdir(a.out_dir) else []:
    if row not in exp["rows"] and os.path.isdir(os.path.join(a.out_dir, row)):
        table.append((row, None, None, None, None, None, None, None, None, None, "", "", "not in expected_results.json"))

lines = ["| row | n | runtime s (expected) | A/I (expected) | F/I (expected) | verdict (expected) | check | constants | status |",
         "|---|---:|---:|---:|---:|---|---|---|---|"]
for (row, n, rt, rt_e, ai, ai_e, fi, fi_e, v, v_e, chk, cfg, st) in table:
    lines.append(f"| {row} | {n if n is not None else ''} | {fmt(rt, 0)} ({fmt(rt_e, 0)}) | {fmt(ai)} ({fmt(ai_e)}) | {fmt(fi)} ({fmt(fi_e)}) | {v or '–'} ({v_e or '–'}) | {chk} | {cfg} | {st} |")
out = "\n".join(lines)
print(out)
missing = [r for r in exp["rows"] if r not in seen]
print(f"\n{len(seen)} of {len(exp['rows'])} rows present; {len(failed)} failing" + (f": {', '.join(failed)}" if failed else "") + (f"; not run: {', '.join(missing)}" if missing else ""))
if a.markdown:
    open(a.markdown, "w").write(out + "\n")
sys.exit(1 if failed else 0)
