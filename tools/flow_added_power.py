#!/usr/bin/env python3
"""Power of the cells that the flow added to a design, by kind (sky130 notes 3 and 8).

Usage: flow_added_power.py <power_vcd_by_instance.rpt> [--synth <synthesised netlist>] [--in-modules] [--json <file>]
                           [--top N]
                           [--netlist <netlist the power run read> --clock <port>[,<port>...]]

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
The repairs put their cells into the module of the net they repair, so in a design with kept modules half of the
hold and repair buffers can carry a module path in front of their name (u_core_u_row_3_hold12 after the renaming of
tools/legal_names.py). --in-modules counts a name that ENDS like a hold or repair buffer after such a path as one
(port buffers and clock cells are never inside a module). A designer's instance with such an ending would then be
miscounted: --synth protects every name, and every ending of a name after a path separator, that the synthesised
netlist has. Without --in-modules the table is by the start of the name only, and a note says how many it missed.

Names miss the clock cells that have another name: the design repair after CTS puts repeaters (wire*, max_length*,
...) on clock nets. With --netlist (the netlist the power run read) and --clock (its clock ports) the tool first walks
the clock network by connectivity, from each port through buffers and inverters of any name and through clock gates
(dlclkp, sdlclkp, or any cell with a GCLK pin, entered at its CLK pin) down to the sinks: the clock pins of
flip-flops, latches and macros. It decides from the cell type name alone, not from a liberty: a sky130 buffer or
inverter family passes the clock on; a logic family (nand2, a21oi, mux2, ...) stops the walk and counts as clock
logic; flip-flop and latch families (df*, edf*, sdf*, dl[xr]*, ...) and every type without the "<library>__" prefix
of a standard cell (a macro) are sinks; a standard cell of any other family is a sink too, counted as not classified.
It prints how many flip-flops, latches and macros of the netlist it reached at a clock pin (CLK, a latch's GATE, a
macro's *clk*). Every cell of the network but the sinks is on the clock, whatever its name: root when no clock gate
lies between it and the port (what tools/root_clock_correction.py corrects; the first gates are root), gated
behind a gate; and by kind:
  tree buffers   clkbuf_*
  delay buffers  delaybuf_*
  dummy loads    a buffer or inverter on the clock whose output drives nothing: found by connectivity, which beats
                 the name (CTS calls them clkload*; the tool lists those with another name)
  repair cells   a repair, hold or port buffer of the list above that sits on a clock net
  other buffers  any other buffer or inverter on the clock (synthesis, the designer)
  clock gates    the gates themselves (design cells)
  clock logic    the logic cells where the walk stopped
All other cells, the sinks included, are on data and keep the kinds above; "added by the flow" stays by name. The
Clock row of OpenSTA's group table (power_vcd.rpt) holds every cell whose outputs all carry a clock, which are the
cells on the clock here, but also every cell without an output pin (decap cells and antenna diodes: leakage only) and
the cells behind clock logic (OpenSTA follows a clock through logic). The tool prints its total with and without the
cells that have no output pin; with them it equals OpenSTA's Clock row to 0.01 % on seven validation layouts.
--json gets the same blocks, --top the class of each instance it lists.
"""
import argparse, json, re, sys
from collections import Counter

KINDS = [("clock buffers", r"clkbuf_"), ("delay buffers", r"delaybuf_"), ("dummy loads", r"clkload\d+$"),
         ("hold buffers", r"hold\d+$"),
         ("repair buffers", r"(rebuffer|split|place|fanout|max_cap|max_length|load_slew|wire|clone)\d+$"),
         ("port buffers", r"(input|output)\d+$"), ("antenna", r"ANTENNA_"),
         ("physical", r"(FILLER_|TAP_|PHY_|decap)")]
KINDS = [(k, re.compile(p)) for k, p in KINDS]

# --netlist: sky130 standard-cell families, from the type name without library and drive ("..._hd__clkbuf_4": clkbuf)
BUFFER = re.compile(r"(buf|bufbuf|bufinv|inv|clkbuf|clkinv|clkinvlp|clkdly\w+|dlygate\w+|dlymetal\w+|dlybuf\w*|"
                    r"probec?_p|lpflow_clk(buf|inv)kapwr)$")
LOGIC = re.compile(r"(a[0-9b]+oi?|o[0-9b]+ai?|n?and\d+b*|n?or\d+b*|xn?or\d+|mux\d+i?|maj3|fa\w*|ha|conb|ebufn|einv[np]|"
                   r"lpflow_(inputiso\w+|isobufsrc\w*|lsbuf\w+))$")
ICG = re.compile(r"s?dlclkp$")
SEQUENTIAL = re.compile(r"(sr)?(s?e?df|s?dl[xr])\w*$|lpflow_inputisolatch$")
NO_OUTPUT = re.compile(r"(decap|diode|fill|tap|fakediode|lpflow_decapkapwr|lpflow_bleeder)\w*$")
OUTPUT_PINS = {"X", "Y", "Q", "Q_N", "GCLK", "HI", "LO", "COUT", "COUT_N", "SUM", "Z"}
KEYWORDS = {"module", "endmodule", "input", "inout", "wire", "reg", "tri", "supply0", "supply1", "parameter",
            "localparam", "defparam", "specify", "endspecify"}
CLOCK_ROWS = ["tree buffers", "delay buffers", "dummy loads", "repair cells", "other buffers", "clock gates",
              "clock logic"]
ON_CLOCK = {"clock buffers": "tree buffers", "delay buffers": "delay buffers", "hold buffers": "repair cells",
            "repair buffers": "repair cells", "port buffers": "repair cells"}
FIELDS = ("cells", "internal_W", "switching_W", "leakage_W", "total_W")


INSIDE = re.compile(r".*[_/.](hold|rebuffer|split|place|fanout|max_cap|max_length|load_slew|wire|clone)\d+$")
OPT = {"inside": False, "plain": set(), "missed": 0, "example": ""}      # --in-modules, set in main()


def plain(name):                                   # the plain name tools/legal_names.py gives an escaped identifier
    return re.sub(r"[^A-Za-z0-9_]", "_", name.replace("\\", ""))


def kind_of(name, synth):
    if name in synth:
        return "design"
    for kind, pat in KINDS:
        if pat.match(name):
            return kind
    m = INSIDE.match(name)
    if m:                                          # ends like a repair cell after a module path
        p = plain(name)
        if not any(p[i:] in OPT["plain"] for i in [0] + [j + 1 for j, c in enumerate(p) if c == "_"]):
            if OPT["inside"]:
                return "hold buffers" if m.group(1) == "hold" else "repair buffers"
            OPT["missed"] += 1; OPT["example"] = OPT["example"] or name
    return "design"


def missed_note():
    if OPT["missed"]:
        print(f"note: {OPT['missed']} instances counted as design end like a hold or repair buffer inside a module "
              f"(e.g. {OPT['example']}): --in-modules counts them as such")


def norm(name):
    return name.replace("\\", "").strip()          # escaped identifiers as OpenSTA prints them, without backslash


def family(cell):
    return re.sub(r"_\d+$", "", cell.split("__", 1)[1]) if "__" in cell else None     # None: a macro


def read_netlist(path):
    """Flat structural Verilog: {instance: (type, [(pin, net)])}, the output ports, the assigns {right: [left]}."""
    text = re.sub(r"//[^\n]*|/\*.*?\*/", "", open(path, errors="replace").read(), flags=re.S)
    cells, outports, alias = {}, set(), {}
    for st in text.split(";"):
        f = st.split(None, 1)
        if len(f) < 2 or f[0] in KEYWORDS:
            continue
        if f[0] == "output":
            outports.update(re.sub(r"\[[^]]*\]|\bwire\b|,", " ", norm(f[1])).split())
        elif f[0] == "assign":
            left, _, right = f[1].partition("=")
            alias.setdefault(norm(right), []).append(norm(left))
        elif m := re.match(r"(\\\S+|[A-Za-z_][\w$]*)\s*\((.*)\)\s*$", f[1], re.S):
            cells[norm(m[1])] = (f[0], [(p, norm(n)) for p, c in re.findall(r"\.(\w+)\s*\(([^()]*)\)", m[2])
                                        for n in c.strip(" \t\r\n{}").split(",") if n.strip()])
    return cells, outports, alias


def walk(cells, outports, alias, ports):
    """The clock network: {instance: [kind, root|gated]} on the clock, sinks {instance: {pin: root|gated}}, and the
    root network as tools/root_clock_correction.py classifies it {instance: buffer|gate|other}."""
    loads = {}
    for name, (_, pins) in cells.items():
        for pin, net in pins:
            if pin not in OUTPUT_PINS:
                loads.setdefault(net, []).append((name, pin))
    missing = [p for p in ports if p not in loads and p not in alias]
    if missing:
        sys.exit(f"clock port(s) {missing} drive nothing in the netlist")
    driven = lambda net: net in loads or net in alias or net.split("[")[0] in outports
    on, sinks, root, seen, todo = {}, {}, {}, set(), [(p, "root") for p in ports]
    while todo:
        net, place = todo.pop()
        if net in seen:
            continue
        seen.add(net)
        todo += [(n, place) for n in alias.get(net, ())]
        for inst, pin in loads.get(net, ()):
            cell, pins = cells[inst]
            fam = family(cell)
            outs = [n for p, n in pins if p in OUTPUT_PINS]
            gate = bool(fam and ICG.match(fam)) or any(p == "GCLK" for p, _ in pins)
            buffer = bool(fam and BUFFER.match(fam))
            if place == "root":
                root[inst] = "gate" if gate else "buffer" if buffer else "other"
            if fam and NO_OUTPUT.match(fam):
                continue                                       # an antenna diode on a clock net
            if gate and pin == "CLK":
                kind = "clock gates"
                todo += [(n, "gated") for n in outs]
            elif buffer:
                kind = "buffer" if any(map(driven, outs)) else "dummy loads"
                todo += [(n, place) for n in outs]
            elif gate or (fam and LOGIC.match(fam)):
                kind = "clock logic"
            else:
                sinks.setdefault(inst, {})[pin] = place
                continue
            if inst not in on or kind == "clock gates":
                on[inst] = [kind, place]
            elif place == "root":
                on[inst][1] = "root"
    return on, sinks, root


def add(s, p):
    s[0] += 1
    for i in range(4):
        s[i + 1] += p[i]


def by_connectivity(a, synth):
    cells, outports, alias = read_netlist(a.netlist)
    ports = [norm(p) for p in a.clock.split(",")]
    synth = {norm(n) for n in synth}
    on, sinks, root = walk(cells, outports, alias, ports)
    unnamed = sorted(i for i, (k, _) in on.items() if k == "dummy loads" and not re.match(r"clkload\d+$", i))
    driving = sorted(i for i, (k, _) in on.items() if k == "buffer" and re.match(r"clkload\d+$", i))
    for i, v in on.items():
        if v[0] == "buffer":
            v[0] = ON_CLOCK.get(kind_of(i, synth), "other buffers")
    power = {}
    for line in open(a.report, errors="replace"):
        f = line.split()
        if len(f) == 5:
            try:
                power[norm(f[4])] = tuple(map(float, f[:4]))
            except ValueError:
                pass
    if not power:
        sys.exit(f"no instance lines in {a.report}")
    clock, data, named, rows, nout = {}, {}, {}, [], [0, 0.0, 0.0, 0.0, 0.0]
    for name, p in power.items():
        k = kind_of(name, synth)
        add(named.setdefault(k, [0, 0.0, 0.0, 0.0, 0.0]), p)
        if name in on:
            add(clock.setdefault(tuple(on[name]), [0, 0.0, 0.0, 0.0, 0.0]), p)
            label = f"{on[name][0]}, {on[name][1]} clock"
        else:
            add(data.setdefault(k, [0, 0.0, 0.0, 0.0, 0.0]), p)
            label = k
        fam = family(cells[name][0]) if name in cells else None
        if fam and NO_OUTPUT.match(fam) and any(p):
            add(nout, p)
        if k != "design":
            rows.append((p[3], label, name))
    grand = sum(s[4] for s in named.values())
    added = sum(s[4] for k, s in named.items() if k != "design")
    total = lambda sums: [sum(col) for col in zip(*sums)] if sums else [0, 0.0, 0.0, 0.0, 0.0]
    allclk = total(list(clock.values()))

    # what the walk reached: the sinks by their type name, at a clock pin (CLK, GATE for a latch, *clk* of a macro)
    sort = lambda f: "macros" if f is None else "not classified" if not SEQUENTIAL.match(f) else \
        "latches" if re.match(r"(sr)?s?dl|lpflow_inputisolatch", f) else "flip-flops"
    seq = {i for i, (c, _) in cells.items() if sort(family(c)) != "not classified"}
    clocked = {i: {pl for p, pl in pins.items() if re.fullmatch(r"(?i)\w*(clk|clock)\w*|GATE(_N)?", p)}
               for i, pins in sinks.items()}
    reached = {i for i in seq if clocked.get(i)}
    sink_kinds = Counter(sort(family(cells[i][0])) for i in reached)
    unreached, at_data = sorted(seq - reached), sorted(i for i, pl in clocked.items() if not pl)
    unknown = [i for i in sinks if sort(family(cells[i][0])) == "not classified"]
    unknown_types = sorted({family(cells[i][0]) for i in unknown})
    gates = [sum(1 for k, _ in on.values() if k == "clock gates"), sum(1 for c, _ in cells.values() if
                                                                           family(c) and ICG.match(family(c)))]
    logic = sorted(i for i, (k, _) in on.items() if k == "clock logic")
    rootc = {k: sum(1 for v in root.values() if v == k) for k in ("buffer", "gate", "other")}
    some = lambda names: f": {' '.join(names[:5])}{' ...' if len(names) > 5 else ''}" if names else ""
    print(f"clock walk from {', '.join(ports)}: {len(reached)} of the {len(seq)} flip-flops, latches and macros "
          f"reached at a clock pin ({', '.join(f'{k} {n}' for k, n in sorted(sink_kinds.items()))}; "
          f"{sum(1 for i in reached if 'root' in clocked[i])} from the root); {gates[0]} of {gates[1]} clock "
          f"gates; {len(logic)} clock logic cells{some(logic)}; "
          f"{len(unknown)} cells not classified{some(unknown_types)}")
    if unreached or at_data:
        print(f"  {len(unreached)} flip-flops, latches or macros not reached at a clock pin{some(unreached)}; "
              f"{len(at_data)} cells reached at a data pin only{some(at_data)}")
    print(f"root network as tools/root_clock_correction.py sees it: {rootc['buffer']} buffers and inverters, "
          f"{rootc['gate']} clock gates, {rootc['other']} other cells (sinks, logic)")
    ndummy = sum(1 for k, _ in on.values() if k == "dummy loads")
    print(f"dummy loads found by connectivity: {ndummy}"
          + (f", {len(unnamed)} not named clkload*{some(unnamed)}" if unnamed else ", all named clkload*" if ndummy else "")
          + (f"; clkload* cells that drive something{some(driving)}" if driving else ""))
    lost, stray = [i for i in on if i not in power], [n for n in power if n not in cells]
    if lost or stray:
        print(f"WARNING: {len(lost)} cells on the clock without a line in the report{some(lost)}; "
              f"{len(stray)} report lines without an instance in the netlist{some(stray)}")

    line = lambda label, s: print(f"{label:28s} {s[0]:8d} {s[1]*1e6:10.4f} {s[2]*1e6:10.4f} {s[3]*1e6:10.4f} "
                                  f"{s[4]*1e6:10.4f} {100*s[4]/grand:6.1f}%")
    print(f"{'kind':28s} {'cells':>8s} {'internal':>10s} {'switching':>10s} {'leakage':>10s} {'total µW':>10s} {'share':>7s}")
    print("on the clock")
    for k in CLOCK_ROWS:
        for place in ("root", "gated"):
            if (k, place) in clock:
                line(f"  {k:15s} {place}", clock[(k, place)])
    for place in ("root", "gated"):
        line(f"  {'all':15s} {place}", total([s for (k, pl), s in clock.items() if pl == place]))
    line("  all", allclk)
    print("on data")
    for k in ["design"] + [k for k, _ in KINDS]:
        if k in data:
            line(f"  {k}", data[k])
    print(f"{'all':28s} {len(power):8d} {'':10s} {'':10s} {'':10s} {grand*1e6:10.4f}")
    print(f"added by the flow: {added*1e6:.4f} µW, {100*added/grand:.1f} % of the report's total")
    print(f"on the clock: {allclk[4]*1e6:.4f} µW (internal {allclk[1]*1e6:.4f}, switching {allclk[2]*1e6:.4f}, "
          f"leakage {allclk[3]*1e6:.4f}), every cell of the clock network but its sinks, with all of its power;\n"
          f"  with the {nout[0]} cells that have no output pin (decap, diode: {nout[4]*1e6:.4f} µW of leakage) "
          f"{(allclk[4] + nout[4])*1e6:.4f} µW: compare with the Clock row of OpenSTA's group table (power_vcd.rpt)")
    for t, label, name in sorted(rows, reverse=True)[:a.top]:
        print(f"  {t*1e6:10.4f} µW  {label:27s} {name}")
    if a.json:
        out = lambda s: dict(zip(FIELDS, s))
        json.dump({"total_W": grand, "flow_added_W": added, "kinds": {k: out(s) for k, s in named.items()},
                   "on_clock": {pl: {k: out(s) for (k, p), s in clock.items() if p == pl} for pl in ("root", "gated")},
                   "on_clock_total": out(allclk), "no_output_cells": out(nout),
                   "on_data": {k: out(s) for k, s in data.items()},
                   "walk": {"clock_ports": ports, "sequential_cells_and_macros": len(seq),
                            "reached_at_a_clock_pin": dict(sink_kinds), "not_reached": unreached,
                            "reached_at_a_data_pin_only": at_data, "clock_gates_reached_of": gates,
                            "clock_logic": logic, "not_classified": sorted(unknown), "root_cells": rootc,
                            "dummy_loads": ndummy, "dummy_loads_not_named_clkload": unnamed,
                            "clkload_driving": driving, "on_clock_without_report_line": lost,
                            "report_lines_without_instance": len(stray)}},
                  open(a.json, "w"), indent=1)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("report")
    ap.add_argument("--synth", help="synthesised netlist: its instance names are design cells")
    ap.add_argument("--in-modules", action="store_true",
                    help="count names that end like a hold or repair buffer after a module path as such")
    ap.add_argument("--json")
    ap.add_argument("--top", type=int, default=0, help="also list the N largest flow-added instances")
    ap.add_argument("--netlist", help="the netlist the power run read: find the cells on the clock by connectivity")
    ap.add_argument("--clock", help="with --netlist: the clock port, or several separated by commas")
    a = ap.parse_args()
    if bool(a.netlist) != bool(a.clock):
        ap.error("--netlist and --clock go together")
    synth = set()
    if a.synth:      # instance names of a structural netlist: "<cell> <name> (", escaped names up to the blank
        synth = set(re.findall(r"^\s*[A-Za-z_]\w*\s+(\\\S+|[A-Za-z_][\w$]*)\s*\(", open(a.synth, errors="replace").read(), re.M))
    OPT["inside"], OPT["plain"] = a.in_modules, {plain(n) for n in synth}
    if a.netlist:
        by_connectivity(a, synth)
        return missed_note()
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
    missed_note()
    if a.json:
        json.dump({"total_W": grand, "flow_added_W": added,
                   "kinds": {k: dict(zip(("cells", "internal_W", "switching_W", "leakage_W", "total_W"), s))
                             for k, s in sums.items()}}, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
