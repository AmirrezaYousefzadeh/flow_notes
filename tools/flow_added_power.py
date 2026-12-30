#!/usr/bin/env python3
"""Power of the cells that the flow added to a design, by kind (sky130 notes 3 and 8).

Usage: flow_added_power.py <power_vcd_by_instance.rpt> [--synth <synthesised netlist>] [--json <file>] [--top N]

Reads OpenSTA's per-instance power report (tools/power_sta.tcl writes it: `report_power -instances`, one line per
instance: internal, switching, leakage, total in W, name) and sorts the instances by what made them, from the
names OpenROAD gives its own cells:
  clock buffers  clkbuf_*            the clock tree itself
  delay buffers  delaybuf_*          CTS latency balancing: they delay one branch of a clock to match another
  dummy loads    clkload*            CTS balancing cells whose output drives nothing
  hold buffers   hold*               the hold repairs
  repair buffers rebuffer* split* place* fanout* max_cap* max_length* load_slew* wire* clone*   design repair
  port buffers   input* output*
  antenna        ANTENNA_*           diodes
  physical       FILLER_* TAP_* PHY_* decap cells (leakage only)
  design         everything else: what synthesis wrote, clock gates included
With --synth, a name that the synthesised netlist already has counts as design whatever it looks like (a designer
may call an instance wire1). A power number says little about a design if a fifth of it is cells nobody designed:
read this table before comparing two layouts, and before blaming the RTL for a difference.
The report is the power before any root-clock correction (tools/root_clock_correction.py).
"""
import argparse, json, re, sys

KINDS = [("clock buffers", r"clkbuf_"), ("delay buffers", r"delaybuf_"), ("dummy loads", r"clkload\d+$"),
         ("hold buffers", r"hold\d+$"),
         ("repair buffers", r"(rebuffer|split|place|fanout|max_cap|max_length|load_slew|wire|clone)\d+$"),
         ("port buffers", r"(input|output)\d+$"), ("antenna", r"ANTENNA_"),
         ("physical", r"(FILLER_|TAP_|PHY_|decap)")]
KINDS = [(k, re.compile(p)) for k, p in KINDS]


def kind_of(name, synth):
    if name in synth:
        return "design"
    for kind, pat in KINDS:
        if pat.match(name):
            return kind
    return "design"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("report")
    ap.add_argument("--synth", help="synthesised netlist: its instance names are design cells")
    ap.add_argument("--json")
    ap.add_argument("--top", type=int, default=0, help="also list the N largest flow-added instances")
    a = ap.parse_args()
    synth = set()
    if a.synth:      # instance names of a structural netlist: "<cell> <name> (", escaped names up to the blank
        synth = set(re.findall(r"^\s*[A-Za-z_]\w*\s+(\\\S+|[A-Za-z_][\w$]*)\s*\(", open(a.synth, errors="replace").read(), re.M))
    sums, rows = {}, []
    for line in open(a.report, errors="replace"):
        f = line.split()
        if len(f) != 5:
            continue
        try:
            internal, switching, leakage, total = map(float, f[:4])
        except ValueError:
            continue
        k = kind_of(f[4], synth)
        s = sums.setdefault(k, [0, 0.0, 0.0, 0.0, 0.0])
        s[0] += 1; s[1] += internal; s[2] += switching; s[3] += leakage; s[4] += total
        if k != "design":
            rows.append((total, k, f[4]))
    if not sums:
        sys.exit(f"no instance lines in {a.report}")
    grand = sum(s[4] for s in sums.values())
    added = sum(s[4] for k, s in sums.items() if k != "design")
    print(f"{'kind':15s} {'cells':>8s} {'internal':>10s} {'switching':>10s} {'leakage':>10s} {'total µW':>10s} {'share':>7s}")
    for k in ["design"] + [k for k, _ in KINDS]:
        if k in sums:
            n, i, sw, lk, t = sums[k]
            print(f"{k:15s} {n:8d} {i*1e6:10.4f} {sw*1e6:10.4f} {lk*1e6:10.4f} {t*1e6:10.4f} {100*t/grand:6.1f}%")
    print(f"{'all':15s} {sum(s[0] for s in sums.values()):8d} {'':10s} {'':10s} {'':10s} {grand*1e6:10.4f}")
    print(f"added by the flow: {added*1e6:.4f} µW, {100*added/grand:.1f} % of the report's total")
    for total, k, name in sorted(rows, reverse=True)[:a.top]:
        print(f"  {total*1e6:10.4f} µW  {k:14s} {name}")
    if a.json:
        json.dump({"total_W": grand, "flow_added_W": added,
                   "kinds": {k: dict(zip(("cells", "internal_W", "switching_W", "leakage_W", "total_W"), s))
                             for k, s in sums.items()}}, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
