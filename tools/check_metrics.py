#!/usr/bin/env python3
"""Decide from the metrics of a LibreLane run whether the hardened design is accepted (sky130 notes 5.2): routing DRC
clean, setup and hold met at one corner (--corner; run it once per sign-off corner), no power-grid violation, no
unmatched SPEF entry in the own sign-off, no unclocked register or latch pin, and optionally at most --cell-cap
standard cells. Tap cells are not counted: their number grows with the core area, not with the design.

The flow's slacks are post-route only if the run reached OpenROAD.STAPostPNR (skipped with RUN_MCSTA: false or an
earlier --to): otherwise the per-corner metrics keep STAPrePNR's values (unplaced netlist, ideal clocks) for every
corner STAMidPNR did not analyse (LibreLane issue #1040). A <run dir>/final/metrics.json without a STAPostPNR step
directory beside it is rejected unless --signoff gives the timing.

A register or latch without a clock passes every slack check, because none of its paths is timed (sky130 notes 6.2).
OpenSTA counts their clock pins in the check_setup section of the checks report of every corner of the STAPostPNR
step (<run dir>/<N>-openroad-stapostpnr/<corner>/checks.rpt: "There is 1 unclocked register/latch pin.", "There are
N ..."; no line when there is none). A count above zero at any corner rejects the run, whatever --corner says, unless
--allow-unclocked (for a design that intends such pins; the count is still reported). Without those reports (another
run layout, or a metrics.json outside the run's final/) the count is unknown: it is printed as such and rejects nothing.

The timing comes from --signoff, the result of flow/tools/signoff_sta.tcl on the renamed netlist and SPEF that the
simulation and the power analysis also read (with OpenLane 2, the flow's own sign-off lost the parasitics of the nets
inside sub-modules); the flow's own slacks are kept for comparison. Without --signoff the flow's slacks are used.

With --synth-stat (the run's Yosys reports/stat.json), cells left unmapped by synthesis reject the run. LibreLane
3.0.16's own check, which the configuration therefore disables, counts every cell type starting with `$`, including
the kept sub-modules of parametrised modules (named `$paramod...`); those are modules of the design, not unmapped cells.

Usage: check_metrics.py <run dir>/final/metrics.json [--signoff signoff.json] [--synth-stat stat.json]
                        [--corner nom_tt_025C_1v80] [--cell-cap N] [--allow-unclocked] [-o summary.json]
       check_metrics.py --synth-stat stat.json      (right after synthesis: unmapped cells only)
Prints a one-line summary, a note when the unclocked count is unknown or allowed, and PASS or FAIL; exit status 0 on
PASS.
"""
import argparse
import glob
import json
import os
import re


def unmapped(stat_json):
    """Cells of a `$` type that is not a module of the design (kept `$paramod...` sub-modules are modules)."""
    stat = json.load(open(stat_json))
    return sum(n for cell, n in stat["design"]["num_cells_by_type"].items()
               if cell.startswith("$") and cell not in stat["modules"])


def unclocked(run_dir):
    """Unclocked register/latch pins per corner, from OpenSTA's check_setup in the checks reports of the run's last
    STAPostPNR step; a corner whose report has no check_setup section is left out, so {} means unknown."""
    steps = glob.glob(os.path.join(run_dir, "*-openroad-stapostpnr*"))
    if not steps:
        return {}
    step = max(steps, key=lambda p: int(re.match(r"\d*", os.path.basename(p)).group() or -1))
    counts = {}
    for rpt in glob.glob(os.path.join(step, "*", "checks.rpt")):
        text = open(rpt, errors="replace").read()
        if re.search(r"^check_setup", text, re.M):       # the check ran: no warning line means no such pin
            counts[os.path.basename(os.path.dirname(rpt))] = sum(
                int(n) for n in re.findall(r"There (?:is|are) (\d+) unclocked register/latch pin", text))
    return counts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("metrics", nargs="?")
    ap.add_argument("--corner", default="nom_tt_025C_1v80")
    ap.add_argument("--cell-cap", type=int, default=None)
    ap.add_argument("--signoff", default=None, help="signoff.json of flow/tools/signoff_sta.tcl")
    ap.add_argument("--synth-stat", default=None, help="reports/stat.json of the run's Yosys synthesis")
    ap.add_argument("--allow-unclocked", action="store_true", help="a design that intends unclocked registers")
    ap.add_argument("-o", "--out", default=None)
    a = ap.parse_args()

    if a.metrics is None:
        if not a.synth_stat:
            ap.error("give the run's final/metrics.json, or --synth-stat alone")
        n = unmapped(a.synth_stat)
        print(f"{n} cells left unmapped by synthesis")
        print("PASS" if n == 0 else "FAIL")
        raise SystemExit(0 if n == 0 else 1)
    m = json.load(open(a.metrics))
    taps = m.get("design__instance__count__class:tap_cell", 0)
    all_cells = m.get("design__instance__count__stdcell")
    summary = {
        "cells": None if all_cells is None else all_cells - taps,
        "tap_cells": taps,
        "cell_area_um2": m.get("design__instance__area__stdcell"),
        "die_area_um2": m.get("design__die__area"),
        "core_area_um2": m.get("design__core__area"),
        "utilization": m.get("design__instance__utilization"),
        "setup_ws_ns": m.get(f"timing__setup__ws__corner:{a.corner}"),
        "hold_ws_ns": m.get(f"timing__hold__ws__corner:{a.corner}"),
        "drc_errors": m.get("route__drc_errors"),
        "power_grid_violations": m.get("design__power_grid_violation__count", 0),
        "antenna_violating_nets": m.get("antenna__violating__nets"),   # reported only: no antenna repair in the flow
        "corner": a.corner,
        "cell_cap": a.cell_cap,
    }
    final_dir = os.path.dirname(os.path.abspath(a.metrics))
    counts = {}
    if os.path.basename(final_dir) == "final":
        summary["librelane_timing_post_route"] = bool(
            glob.glob(os.path.join(os.path.dirname(final_dir), "*-openroad-stapostpnr*")))
        counts = unclocked(os.path.dirname(final_dir))
    summary["unclocked_pins"] = max(counts.values()) if counts else None    # the worst corner; None: unknown
    summary["allow_unclocked"] = a.allow_unclocked
    if a.signoff:
        signoff = json.load(open(a.signoff))
        summary["librelane_setup_ws_ns"], summary["librelane_hold_ws_ns"] = summary["setup_ws_ns"], summary["hold_ws_ns"]
        summary["setup_ws_ns"], summary["hold_ws_ns"] = signoff["setup_ws_ns"], signoff["hold_ws_ns"]
        summary["timing"] = "flow/tools/signoff_sta.tcl (renamed netlist and SPEF)"
        summary["spef_unmatched"] = signoff["spef_unmatched"]
    if a.synth_stat:
        summary["unmapped_cells"] = unmapped(a.synth_stat)
    reasons = []
    if summary.get("unmapped_cells"):
        reasons.append(f"{summary['unmapped_cells']} cells left unmapped by synthesis")
    if summary["drc_errors"] != 0:
        reasons.append(f"routing DRC errors: {summary['drc_errors']}")
    if not a.signoff and summary.get("librelane_timing_post_route") is False:
        reasons.append("no STAPostPNR step in the run (RUN_MCSTA off or the run stopped earlier): its slacks are "
                       "pre-placement values")
    # a miss below 0.001 ns counts as met (owner's decision, 2027-01-01): where a latch borrows time its slack is
    # exactly 0, and OpenSTA can print -1.6e-6 ns for it (sky130 notes 5.1). The summary keeps the exact value.
    if summary["setup_ws_ns"] is None or summary["setup_ws_ns"] < -0.001:
        reasons.append(f"setup slack {summary['setup_ws_ns']} ns at {a.corner}")
    if summary["hold_ws_ns"] is None or summary["hold_ws_ns"] < -0.001:
        reasons.append(f"hold slack {summary['hold_ws_ns']} ns at {a.corner}")
    if summary.get("spef_unmatched"):
        reasons.append(f"{summary['spef_unmatched']} SPEF entries without a match in the sign-off timing")
    if summary["power_grid_violations"]:
        reasons.append(f"{summary['power_grid_violations']} power-grid violations (unconnected supply pins)")
    if summary["unclocked_pins"] and not a.allow_unclocked:
        reasons.append(f"{summary['unclocked_pins']} unclocked register/latch pins in LibreLane's sign-off timing "
                       f"({sum(1 for n in counts.values() if n)} of {len(counts)} corners): their paths are not timed "
                       "(--allow-unclocked if intended)")
    if summary["cells"] is None or (a.cell_cap is not None and summary["cells"] > a.cell_cap):
        reasons.append(f"{summary['cells']} standard cells, cap {a.cell_cap}")
    summary["pass"] = not reasons
    summary["reasons"] = reasons

    print(f"cells {summary['cells']} (+ {taps} taps)  cell area {summary['cell_area_um2']} µm²  "
          f"die {summary['die_area_um2']} µm²  "
          f"setup {summary['setup_ws_ns']} ns  hold {summary['hold_ws_ns']} ns  drc {summary['drc_errors']}  "
          f"pdn {summary['power_grid_violations']}  "
          f"unclocked {'unknown' if summary['unclocked_pins'] is None else summary['unclocked_pins']}")
    if summary["unclocked_pins"] is None:
        print("note: unclocked register/latch pins not checked: no check_setup report of a STAPostPNR step in the run")
    elif summary["unclocked_pins"] and a.allow_unclocked:
        print(f"note: {summary['unclocked_pins']} unclocked register/latch pins allowed (--allow-unclocked)")
    print("PASS" if summary["pass"] else "FAIL: " + "; ".join(reasons))
    if a.out:
        json.dump(summary, open(a.out, "w"), indent=1)
    raise SystemExit(0 if summary["pass"] else 1)


if __name__ == "__main__":
    main()
