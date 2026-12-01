#!/usr/bin/env python
"""Certified separation between agents over a saved Verse tree.

For every node and time step, the reach boxes of two agents give a lower bound (the gap between the boxes) and an upper
bound on the distance between the agents' positions. The minimum over the run of the lower bound certifies that the
separation never drops below it. Positions are the trace columns named by --pos, counting from 1 after the time column:
1 2 3 for the spacecraft models (x, y, z in km); 1 2 for the planar rendezvous agents (x, y in m), whose column 3 is the
heading and is not a position.

--leaves adds, over the leaves of the tree (branches ended by an assert or by the horizon), the lower and upper bounds on
the separation at the final time step and the modes each agent ends in. The rendezvous property (every agent in Complete by
the horizon within eps_R of its partner, no two agents within d_min) is read off the two reports: the largest leaf upper
bound certifies eps_R, the smallest lower bound over the run certifies d_min.

usage: python pair_separation.py <verse_repo_root> <tree.json> [--pos 1 2 3] [--unit km]
                                 [--leaves] [--leaf-mode Complete] [--json out.json]
"""
import sys, os, argparse, itertools, json
import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument("repo"); ap.add_argument("tree")
ap.add_argument("--pos", type=int, nargs="+", default=[1, 2, 3], help="position columns, counting from 1 after the time column")
ap.add_argument("--unit", default="km", help="length unit of the model, for printing only")
ap.add_argument("--leaves", action="store_true", help="also report the separations and modes at the leaves")
ap.add_argument("--leaf-mode", default=None, help="with --leaves: check that every agent is in this mode at every leaf")
ap.add_argument("--json", default=None, help="write a machine-readable summary here")
a = ap.parse_args()
sys.path.insert(0, os.path.abspath(a.repo))
from verse.analysis.analysis_tree import AnalysisTree
tree = AnalysisTree.load(a.tree)
agents = list(tree.nodes[0].trace.keys())
idx = a.pos


def bounds(A, B):
    """Per time step, lower and upper bounds on the distance between the position boxes of traces A and B,
    whose rows alternate lower and upper bounds."""
    la, ha = np.minimum(A[0::2, idx], A[1::2, idx]), np.maximum(A[0::2, idx], A[1::2, idx])
    lb, hb = np.minimum(B[0::2, idx], B[1::2, idx]), np.maximum(B[0::2, idx], B[1::2, idx])
    gap = np.maximum(0, np.maximum(lb - ha, la - hb))          # per-coordinate gap between the boxes
    far = np.maximum(np.abs(hb - la), np.abs(ha - lb))         # per-coordinate largest difference
    return np.linalg.norm(gap, axis=1), np.linalg.norm(far, axis=1)


summary = {"tree": a.tree, "pos": idx, "unit": a.unit, "pairs": {}, "leaves": None}
for p, q in itertools.combinations(agents, 2):
    lo_min, hi_at, t_at, node_at = np.inf, None, None, None
    for k, nd in enumerate(tree.nodes):
        A, B = np.array(nd.trace.get(p, []), dtype=float), np.array(nd.trace.get(q, []), dtype=float)
        if len(A) < 2 or len(B) < 2 or len(A) != len(B):
            continue
        dmin, dmax = bounds(A, B)
        j = int(dmin.argmin())
        if dmin[j] < lo_min:
            lo_min, hi_at, t_at, node_at = float(dmin[j]), float(dmax[j]), float(A[2 * j, 0]), k
    summary["pairs"][f"{p} vs {q}"] = dict(min_lower=lo_min, upper_there=hi_at, t=t_at, node=node_at)
    print(f"{p} vs {q}: min lower-bound separation {lo_min:.3f} {a.unit} (upper bound there {hi_at:.3f} {a.unit}) at t={t_at:g} s, node {node_at}")

if a.leaves:
    rows = []
    for k, nd in enumerate(tree.nodes):
        if nd.child:
            continue
        traces = {ag: np.array(nd.trace.get(ag, []), dtype=float) for ag in agents}
        if any(len(tr) < 2 for tr in traces.values()):
            continue   # a node created after an assert carries no trace
        seps = {}
        for p, q in itertools.combinations(agents, 2):
            dmin, dmax = bounds(traces[p][-2:], traces[q][-2:])
            seps[f"{p} vs {q}"] = [float(dmin[0]), float(dmax[0])]
        rows.append(dict(node=k, t_end=float(traces[agents[0]][-1, 0]), modes={ag: list(nd.mode[ag]) for ag in agents}, separation=seps))
    lo_all = [s[0] for r in rows for s in r["separation"].values()]
    hi_all = [s[1] for r in rows for s in r["separation"].values()]
    t_ends = sorted(set(round(r["t_end"], 3) for r in rows))
    print(f"leaves: {len(rows)}, ending at t = {', '.join(f'{t:g}' for t in t_ends)} s; separation at the final step: "
          f"lower bounds in [{min(lo_all):.3f}, {max(lo_all):.3f}] {a.unit}, upper bounds in [{min(hi_all):.3f}, {max(hi_all):.3f}] {a.unit}")
    for r in rows:
        print(f"  leaf node {r['node']:3d} t_end={r['t_end']:g}: " + "; ".join(f"{ag} {'/'.join(m)}" for ag, m in r["modes"].items())
              + " | " + "; ".join(f"{k}: [{v[0]:.3f}, {v[1]:.3f}]" for k, v in r["separation"].items()))
    summary["leaves"] = rows
    summary["leaf_lower_min"], summary["leaf_upper_max"] = float(min(lo_all)), float(max(hi_all))
    if a.leaf_mode:
        ok = all(all(a.leaf_mode in m for m in r["modes"].values()) for r in rows)
        bad = sum(1 for r in rows if not all(a.leaf_mode in m for m in r["modes"].values()))
        print(f"every agent in {a.leaf_mode} at every leaf: {'yes' if ok else f'NO ({bad} of {len(rows)} leaves)'}")
        summary["all_leaves_in_mode"], summary["leaf_mode"] = ok, a.leaf_mode

if a.json:
    json.dump(summary, open(a.json, "w"), indent=1)
