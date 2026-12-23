#!/usr/bin/env python3
"""List the clock-tree pins and nets of a LibreLane run that break the slew or capacitance limits, step by step.

Why (sky130 notes 3 and 5.3): on designs with many small clock gates, or a clock net that the global router detoured,
the hold failure shows only after detailed routing, hours into an attempt. The timing checks that LibreLane runs
between the steps already show the cause earlier: a clock gate's clock input or a clock net over the slew or
capacitance limit after global routing. Their reports mix these few clock pins with the many data pins over the same
limits; this tool picks out the clock-tree ones.

What it reads (nothing is run): every `*-openroad-stamidpnr*` step of the run after CTS (after CTS, after the repair
after CTS, after global routing and its repairs; one corner, the default; before CTS the clock nets have no tree yet,
so those steps are skipped), and the sign-off step `*-openroad-stapostpnr` if present (worst over its corners). From each step: the "max slew" and "max capacitance" tables of `checks.rpt`, and
the netlist the step read (`state_in.json`), to tell clock-tree pins from data pins. A pin is on the clock tree when
its net reaches a clock pin of a flip-flop, latch, clock gate or SRAM22 macro through buffers, inverters, delay
cells and clock gates only. The limits are those of the run (the SDC's `MAX_TRANSITION_CONSTRAINT`, 0.75 ns by
default, and its maximum capacitance, 0.2 pF by default); pins below them are not seen.

The warning: at a timing check after CTS and before detailed routing, a clock-tree pin over 1.2 times the slew limit
(0.9 ns by default), or a clock net over 1.5 times the capacitance limit (0.3 pF), or an SRAM22 clock pin over twice
its own limit (0.7 ns; that pin cannot meet its limit at every corner, notes 9.1). Pins a little over the limits are
common in layouts that meet hold (a clock root input at 0.77 ns, clock nets at 0.21-0.24 pF): they are listed but do
not warn.

The thresholds are fitted, not tested: on 23 sky130 layouts (2026-12-23) the slew factor was raised from 1 to 1.2 to
silence the one layout that met hold with a pin just over the limit. With them, it warned in all 5 layouts that failed
hold through slow clock nets, after global routing. These are two designs: a clock net detoured by global routing
(two attempts; 1.4 ns and 0.36 pF; 70 min before each attempt ended) and clock gates with slow inputs (three
attempts; clock pins at 1.1-1.4 ns; 2.3 to 3.2 h before each ended). It gave no warning in the 16 that met hold, and
none in one that failed hold by 42 ps for another reason (weaker clock-tree buffers, slews within the limits): it
does not catch every hold failure. It also warned in one attempt that a routing watchdog stopped.

Usage: check_clock_nets.py <run dir> [--top N] [--fail] [--slew-factor F] [--cap-factor F]
  --top N           list at most N pins per step and kind (default 10)
  --fail            exit with status 1 when the warning is given
  --slew-factor F   warn above F times the slew limit (default 1.2)
  --cap-factor F    warn above F times the capacitance limit (default 1.5)
"""
import argparse
import json
import re
import sys
from pathlib import Path

CELL = r"sky130_\w+__"
FLOP = re.compile(CELL + r"(s?df\w*|edf\w*)$")
LATCH = re.compile(CELL + r"(s?dl[xr]\w*)$")
ICG = re.compile(CELL + r"s?dlclkp\w*$")
BUF = re.compile(CELL + r"(buf|bufbuf|bufinv|clkbuf|clkinv|clkinvlp|inv|dlygate|dlymetal|clkdlybuf)\w*$")
OUTPUTS = {"X", "Y", "Q", "Q_N", "GCLK", "COUT", "SUM", "HI", "LO"}


def clean(name):
    return name.replace("\\", "").strip()


def read_netlist(path):
    """Instances as {name: (cell, {pin: net})}, nets with their driver {net: (inst, pin)}."""
    text = re.sub(r"//[^\n]*", "", Path(path).read_text())
    inst_re = re.compile(r"(?m)^\s*(?P<cell>\S+)\s+(?P<name>\\\S+|\w+)\s*\((?P<body>.*?)\)\s*;", re.S)
    insts, driver = {}, {}
    for m in inst_re.finditer(text):
        cell = m["cell"]
        if cell in ("module", "input", "output", "wire", "assign", "inout", "reg"):
            continue
        name = clean(m["name"])
        conn = {p: clean(n) for p, n in re.findall(r"\.(\w+)\s*\(\s*([^()]*?)\s*\)", m["body"]) if n.strip()}
        insts[name] = (cell, conn)
        for p, n in conn.items():
            if p in OUTPUTS or (ICG.match(cell) and p == "GCLK"):
                driver[n] = (name, p)
    return insts, driver


def clock_nets(insts, driver):
    """Nets that reach a register, latch, clock-gate or macro clock pin through buffers and clock gates only."""
    nets = set()
    for cell, conn in insts.values():
        pins = ()
        if FLOP.match(cell):
            pins = ("CLK", "CLK_N")
        elif LATCH.match(cell):
            pins = ("GATE", "GATE_N")
        elif ICG.match(cell):
            pins = ("CLK",)
        elif "sram22" in cell:
            pins = ("clk",)
        nets.update(conn[p] for p in pins if p in conn)
    todo = list(nets)
    while todo:
        net = todo.pop()
        d = driver.get(net)
        if not d:
            continue
        cell, conn = insts[d[0]]
        src = conn.get("A") if BUF.match(cell) else conn.get("CLK") if ICG.match(cell) else None
        if src and src not in nets:
            nets.add(src)
            todo.append(src)
    return nets


def read_checks(path):
    """{"slew"|"cap": {pin: (value, limit)}} over every corner of a checks.rpt (worst value per pin)."""
    out, kind = {"slew": {}, "cap": {}}, None
    for line in Path(path).read_text(errors="replace").splitlines():
        if line.startswith("max slew"):
            kind = "slew"
        elif line.startswith("max capacitance"):
            kind = "cap"
        elif line.startswith(("max fanout", "report_", "=====")) or not line.strip():
            if line.startswith(("max fanout", "report_")):
                kind = None
        elif kind and line.rstrip().endswith("(VIOLATED)"):
            f = line.split()
            pin, limit, value = clean(f[0]), float(f[1]), float(f[2])
            if pin not in out[kind] or value > out[kind][pin][0]:
                out[kind][pin] = (value, limit)
    return out


def step_reports(step):
    """The checks.rpt files of a step: one for a mid-PnR step, one per corner for sign-off."""
    direct = step / "checks.rpt"
    return [direct] if direct.is_file() else sorted(step.glob("*/checks.rpt"))


def step_netlist(step):
    try:
        nl = json.loads((step / "state_in.json").read_text()).get("nl")
    except (OSError, ValueError):
        nl = None
    if nl and Path(nl).is_file():
        return nl
    prev = sorted(p for p in step.parent.glob("*/*.nl.v") if p.parent.name < step.name)
    return str(prev[-1]) if prev else None


def role(cell, pin):
    if ICG.match(cell):
        return "clock-gate input" if pin == "CLK" else "clock-gate output"
    if FLOP.match(cell) or LATCH.match(cell):
        return "register clock"
    if "sram22" in cell:
        return "macro clock"
    return "clock buffer"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("run")
    ap.add_argument("--top", type=int, default=10)
    ap.add_argument("--fail", action="store_true")
    ap.add_argument("--slew-factor", type=float, default=1.2)
    ap.add_argument("--cap-factor", type=float, default=1.5)
    a = ap.parse_args()
    run = Path(a.run)
    steps = sorted((p for p in run.iterdir() if p.is_dir() and re.search(r"-openroad-sta(midpnr(-\d+)?|postpnr)$", p.name)),
                   key=lambda p: int(p.name.split("-")[0]))
    if not steps:
        sys.exit(f"{run}: no STAMidPNR or STAPostPNR step")
    cts = [int(p.name.split("-")[0]) for p in run.iterdir() if p.is_dir() and p.name.endswith("-openroad-cts")]
    cache, early = {}, False
    for step in steps:
        if "stamidpnr" in step.name and (not cts or int(step.name.split("-")[0]) < min(cts)):
            print(f"== {step.name}: before CTS, skipped")
            continue
        reports, nl = step_reports(step), step_netlist(step)
        if not reports or not nl:
            print(f"{step.name}: no checks.rpt or no netlist, skipped")
            continue
        if nl not in cache:
            insts, driver = read_netlist(nl)
            cache[nl] = (insts, clock_nets(insts, driver))
        insts, cnets = cache[nl]
        merged = {"slew": {}, "cap": {}}
        for r in reports:
            for kind, pins in read_checks(r).items():
                for pin, v in pins.items():
                    if pin not in merged[kind] or v[0] > merged[kind][pin][0]:
                        merged[kind][pin] = v
        signoff = "stapostpnr" in step.name
        where = f"all {len(reports)} corners" if signoff else "default corner"
        print(f"== {step.name} ({where}; netlist {Path(nl).parent.name})")
        for kind, unit in (("slew", "ns"), ("cap", "pF")):
            hits = []
            for pin, (value, limit) in merged[kind].items():
                inst, _, p = pin.rpartition("/")
                if inst not in insts:
                    continue
                cell, conn = insts[inst]
                if conn.get(p) in cnets:
                    hits.append((value, limit, pin, cell.split("__")[-1], role(cell, p)))
            hits.sort(reverse=True)
            gates = sum(1 for h in hits if h[4] == "clock-gate input")
            data = len(merged[kind]) - len(hits)
            print(f"   {kind}: {len(hits)} clock-tree pins over the limit ({gates} clock-gate inputs); "
                  f"{data} data pins over it, not listed")
            for value, limit, pin, cell, what in hits[:a.top]:
                note = " (notes 9.1; warns above twice its limit)" if what == "macro clock" else ""
                print(f"      {value:8.3f} {unit} (limit {limit:g})  {pin}  {cell}, {what}{note}")
            factor = a.slew_factor if kind == "slew" else a.cap_factor
            if not signoff and any(h[0] > (2.0 if h[4] == "macro clock" else factor) * h[1] for h in hits):
                early = True
    if early:
        print(f"WARNING: clock-tree slews over {a.slew_factor:g} times the limit, or clock nets over {a.cap_factor:g} "
              "times the capacitance limit, before detailed routing. Expect hold trouble in the domains behind "
              "them (sky130 notes 3, 5.3): read the clock side of the worst hold paths, and consider CTS_APPLY_NDR none "
              "and fixed clock gates (notes 5.1, 9.2) before another attempt.")
    sys.exit(1 if (early and a.fail) else 0)


if __name__ == "__main__":
    main()
