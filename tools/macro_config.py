#!/usr/bin/env python3
"""Add SRAM22 macro instances to a LibreLane configuration (sky130 notes 5.5, 9.1).

Usage: macro_config.py <config.yaml> <macros dir> <cell> <instance> [<instance> ...] [--synthesis-only]
                       [--std-area <µm²> --utilisation <percent>] [--floorplan column|top] [--min-strip <µm>]
                       [--padding <sites>] [--pdn-cfg <tcl>] [--max-instances N]
<macros dir>/<cell>/ holds the views, e.g. /media/pdk/sram22_sky130_fixed-de0a9a7/sram22_2048x32m8w8/.
Appends the MACROS section (GDS, LEF, blackbox, and one timing liberty per corner present: tt, ss, ff), the
power-grid hooks (--pdn-cfg, default reference_flow/pdn_cfg_sram22.tcl next to this tool, connects the macros' supply
pins), the cell padding (--padding, GPL_CELL_PADDING and DPL_CELL_PADDING in sites: default 0, as for designs without
macros; 2 until 2026-12-30) and, unless --synthesis-only, an absolute floorplan whose standard-cell region is the
synthesis area divided by the declared utilisation. The macros keep HALO µm from each other and from the core edge,
in orientation N, with their signal pins on the bottom edge (all 83 of sram22_2048x32m8w8):
  --floorplan column (default): the macros stand in a column on the left of the core, and the core is about square,
    its standard-cell region to the right of the column; the pins face the halo below each macro, not the cells;
  --floorplan top: the macros stand in one row along the top of the core, and the standard cells fill a strip below
    them, as wide as the row and at least --min-strip µm high (default 150), so that the pins face the cells.
    Hardened with one macro only (sky130 notes 5.5); several macros make a wider row.
The variables get their LibreLane 3 names (PDN_*). For LibreLane 2 (the ChipFoundry flow, sky130 notes 12.1) run
librelane2_config.py on the configuration afterwards: it renames them (FP_PDN_*) and puts the LibreLane 2 variant of the
power-grid script in place (reference_flow/pdn_cfg_sram22_librelane2.tcl).
"""
import argparse
import math
import re
from pathlib import Path

HALO = 20.0              # µm between the macros, the core edge and the standard cells
MARGIN = 20.0            # µm from the core to the die edge
CORNERS = ("tt_025C_1v80", "ss_100C_1v60", "ff_n40C_1v95")


def lef_size(lef):
    """Width and height of the macro, from the SIZE statement of its LEF."""
    m = re.search(r"\bSIZE\s+([\d.]+)\s+BY\s+([\d.]+)", Path(lef).read_text())
    if not m:
        raise SystemExit(f"no SIZE statement in {lef}")
    return float(m.group(1)), float(m.group(2))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("config")
    ap.add_argument("macros_dir")
    ap.add_argument("cell")
    ap.add_argument("instances", nargs="+")
    ap.add_argument("--synthesis-only", action="store_true")
    ap.add_argument("--std-area", type=float, default=None)
    ap.add_argument("--utilisation", type=float, default=None)
    ap.add_argument("--floorplan", choices=("column", "top"), default="column")
    ap.add_argument("--min-strip", type=float, default=150.0)
    ap.add_argument("--padding", type=int, default=0)
    ap.add_argument("--pdn-cfg", default=str(Path(__file__).resolve().parent / "reference_flow" / "pdn_cfg_sram22.tcl"))
    ap.add_argument("--max-instances", type=int, default=None)
    a = ap.parse_args()
    if a.max_instances is not None and len(a.instances) > a.max_instances:
        raise SystemExit(f"at most {a.max_instances} macro instances")
    if not Path(a.pdn_cfg).is_file():
        raise SystemExit(f"no power-grid script {a.pdn_cfg}")
    mdir = Path(a.macros_dir).resolve() / a.cell
    width, height = lef_size(mdir / f"{a.cell}.lef")
    n = len(a.instances)
    if not a.synthesis_only and (a.std_area is None or a.utilisation is None):
        raise SystemExit("--std-area and --utilisation are needed for the floorplan")
    std_area = None if a.synthesis_only else a.std_area / (a.utilisation / 100.0)

    if a.floorplan == "top":
        core_w = n * (width + HALO) + HALO
        strip_h = 0.0 if std_area is None else max(std_area / core_w, a.min_strip)
        core_h = HALO + strip_h + HALO + height + HALO
        places = [(MARGIN + HALO + i * (width + HALO), MARGIN + core_h - HALO - height) for i in range(n)]
    else:
        places = [(MARGIN + HALO, MARGIN + HALO + i * (height + HALO)) for i in range(n)]
        if std_area is not None:
            column_w = width + 2 * HALO
            column_h = n * (height + HALO) + HALO
            core_h = max(column_h, math.sqrt(std_area + column_w * column_h))     # about square, at least the column
            core_w = column_w + std_area / core_h

    lines = ["", "# ---- macros (macro_config.py)", "MACROS:", f"  {a.cell}:", "    instances:"]
    for inst, (x, y) in zip(a.instances, places):
        lines += [f"      {inst}:", f"        location: [{x:.2f}, {y:.2f}]", "        orientation: N"]
    lines += [f"    gds: [\"{mdir}/{a.cell}.gds\"]", f"    lef: [\"{mdir}/{a.cell}.lef\"]",
              f"    vh: [\"{mdir}/{a.cell}.bb.v\"]",
              "    lib:"]
    libs = [(c, mdir / f"{a.cell}_{c}.lib") for c in CORNERS if (mdir / f"{a.cell}_{c}.lib").is_file()]
    if not libs:
        raise SystemExit(f"no timing liberty in {mdir}")
    lines += [f"      \"*_{c}\": [\"{lib}\"]" for c, lib in libs]   # one per corner: the macro is timed at each
    lines += ["VDD_NETS: [VPWR]", "GND_NETS: [VGND]", "PDN_MACRO_CONNECTIONS:"]
    lines += [f"  - {inst} VPWR VGND vdd vss" for inst in a.instances]
    lines += [f"PDN_CFG: \"{Path(a.pdn_cfg).resolve()}\"",
              "PDN_MULTILAYER: true", "PDN_VPITCH: 80", "PDN_HPITCH: 80",
              "PDN_VSPACING: 15", "PDN_HSPACING: 15",
              "ERROR_ON_PDN_VIOLATIONS: false     # gated by check_metrics.py instead (sky130 notes 5.5)",
              "RT_MAX_LAYER: met5", f"GPL_CELL_PADDING: {a.padding}", f"DPL_CELL_PADDING: {a.padding}"]
    die = ""
    if std_area is not None:
        die_w = math.ceil((core_w + 2 * MARGIN) / 10.0) * 10
        die_h = math.ceil((core_h + 2 * MARGIN) / 10.0) * 10
        lines += ["FP_SIZING: absolute", f"DIE_AREA: [0, 0, {die_w}, {die_h}]",
                  f"CORE_AREA: [{MARGIN:.0f}, {MARGIN:.0f}, {die_w - MARGIN:.0f}, {die_h - MARGIN:.0f}]"]
        die = f", die {die_w} x {die_h} µm"
    text = Path(a.config).read_text()
    text = "\n".join(line for line in text.splitlines() if not line.startswith(("FP_SIZING:", "FP_CORE_UTIL:")))
    Path(a.config).write_text(text + "\n" + "\n".join(lines) + "\n")
    print(f"{a.config}: {len(a.instances)} x {a.cell} ({width} x {height} µm){die}")


if __name__ == "__main__":
    main()
