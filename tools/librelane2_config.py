#!/usr/bin/env python3
"""Translate a LibreLane 3 configuration (YAML) for LibreLane 2, the LibreLane of the ChipFoundry flow (2.4.6, sky130
notes 12.1), so that one configuration gives both flows the same settings.

Usage: librelane2_config.py <config.yaml> [<out.yaml>]       (without <out.yaml>: <config.yaml> is rewritten)
Only the top-level keys (names at the start of a line) change; their values are kept.
- RENAMED: LibreLane 3 renamed these variables and still reads the old names as deprecated aliases; LibreLane 2 knows
  only the old names (the power-grid variables PDN_* -> FP_PDN_*, DECAP_CELLS -> DECAP_CELL, ...).
- DROPPED: variables that LibreLane 2 does not have, with the one value that asks for what LibreLane 2 always does
  (no antenna repair after detailed routing, no non-default routing rule on clock nets): the line becomes a comment.
  Any other value stops the tool.
- A power-grid script (PDN_CFG) that reads LibreLane 3 names gets its LibreLane 2 variant, a file <name>_librelane2.tcl
  next to it (for SRAM22 designs reference_flow/pdn_cfg_sram22_librelane2.tcl); without one the tool stops.
Every other key is kept. LibreLane 2 refuses an unknown key of a YAML configuration when it loads it, so a variable
that exists in LibreLane 3 only stops the run at once (validation/flow/sky130_harden.sh with CONFIG_ONLY=1 checks a
configuration that way without running the flow). Prints what it changed. Exit status 0, or 1 with the reasons.
"""
import os
import re
import sys

PDN = ("CORE_RING", "CORE_RING_HOFFSET", "CORE_RING_HSPACING", "CORE_RING_HWIDTH", "CORE_RING_VOFFSET",
       "CORE_RING_VSPACING", "CORE_RING_VWIDTH", "ENABLE_RAILS", "HOFFSET", "HORIZONTAL_HALO", "HORIZONTAL_LAYER",
       "HPITCH", "HSPACING", "HWIDTH", "MULTILAYER", "RAIL_LAYER", "RAIL_OFFSET", "RAIL_WIDTH", "SKIPTRIM",
       "VERTICAL_HALO", "VERTICAL_LAYER", "VOFFSET", "VPITCH", "VSPACING", "VWIDTH")
# LibreLane 3.0 name -> LibreLane 2.4 name, for variables whose meaning and type did not change (read from the
# variable definitions of LibreLane 3.0.16 and 2.4.6)
RENAMED = {
    "PDN_CFG": "FP_PDN_CFG", **{f"PDN_{s}": f"FP_PDN_{s}" for s in PDN},
    "DECAP_CELLS": "DECAP_CELL", "FILL_CELLS": "FILL_CELL",
    "PL_TIMING_DRIVEN": "PL_TIME_DRIVEN",
    "GRT_ANTENNA_REPAIR_ITERS": "GRT_ANTENNA_ITERS", "GRT_ANTENNA_REPAIR_MARGIN": "GRT_ANTENNA_MARGIN",
    "PL_RESIZER_SETUP_GATE_CLONING": "PL_RESIZER_GATE_CLONING",
    "GRT_RESIZER_SETUP_GATE_CLONING": "GRT_RESIZER_GATE_CLONING",
    "FALLBACK_SDC": "FALLBACK_SDC_FILE", "EXTRA_GDS": "EXTRA_GDS_FILES",
    "IO_PIN_ORDER_CFG": "FP_PIN_ORDER_CFG", "IO_PIN_MIN_DISTANCE": "FP_IO_MIN_DISTANCE",
    "IO_PIN_H_LAYER": "FP_IO_HLAYER", "IO_PIN_V_LAYER": "FP_IO_VLAYER",
    "IO_PIN_H_EXTENSION": "FP_IO_HEXTEND", "IO_PIN_V_EXTENSION": "FP_IO_VEXTEND",
    "IO_PIN_H_LENGTH": "FP_IO_HLENGTH", "IO_PIN_V_LENGTH": "FP_IO_VLENGTH",
    "IO_PIN_H_THICKNESS_MULT": "FP_IO_HTHICKNESS_MULT", "IO_PIN_V_THICKNESS_MULT": "FP_IO_VTHICKNESS_MULT",
}
# LibreLane 3 only: the value that equals LibreLane 2's fixed behaviour, and that behaviour
DROPPED = {
    "DRT_ANTENNA_REPAIR_ITERS": ("0", "LibreLane 2 has no antenna repair after detailed routing"),
    "CTS_APPLY_NDR": ("none", "LibreLane 2's clock-tree step applies no non-default routing rule"),
}
KEY = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)(\s*:)(.*)$")


def scalar(rest):
    """The scalar value after 'KEY:', without a comment and quotes ('' for a block or a list)."""
    v = re.sub(r"\s+#.*$", "", rest).strip()
    return v[1:-1] if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'" else v


def pdn_script(value, where):
    """The LibreLane 2 variant of a power-grid script that reads LibreLane 3 names."""
    path = os.path.join(where, value) if not os.path.isabs(value) else value
    try:
        text = open(path).read()
    except OSError:
        raise SystemExit(f"librelane2_config.py: PDN_CFG {value}: cannot read it")
    if not re.search(r"\$::env\((?:%s)\)" % "|".join(RENAMED), text):
        return value                             # reads no renamed variable: fit for both
    twin = re.sub(r"\.tcl$", "", value) + "_librelane2.tcl"
    if not os.path.isfile(os.path.join(where, twin) if not os.path.isabs(twin) else twin):
        raise SystemExit(f"librelane2_config.py: PDN_CFG {value} reads LibreLane 3 names, and there is no {twin}")
    return twin


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__.split("\n\n")[1].splitlines()[0])
    src = sys.argv[1]
    dst = sys.argv[2] if len(sys.argv) == 3 else src
    lines = open(src).read().splitlines()
    keys = {m.group(1) for m in map(KEY.match, lines) if m}
    out, done, errors = [], [], []
    for line in lines:
        m = KEY.match(line)
        if not m:
            out.append(line)
            continue
        key, colon, rest = m.groups()
        if key in DROPPED:
            value, why = DROPPED[key]
            if scalar(rest) == value:
                done.append(f"{key}: {value} left out ({why})")
                out.append(f"# left out for LibreLane 2 ({why}): {line}")
            else:
                errors.append(f"{key}: {scalar(rest) or rest.strip()} cannot be set on LibreLane 2 ({why})")
            continue
        if key in RENAMED:
            new = RENAMED[key]
            if new in keys:
                errors.append(f"{key} and {new} both set")
                continue
            if key == "PDN_CFG":
                value = scalar(rest)
                twin = pdn_script(value, os.path.dirname(os.path.abspath(src)))
                if twin != value:
                    rest = f' "{twin}"'
                    done.append(f"PDN_CFG -> FP_PDN_CFG {os.path.basename(twin)}")
                else:
                    done.append("PDN_CFG -> FP_PDN_CFG")
            else:
                done.append(f"{key} -> {new}")
            line = new + colon + rest
        out.append(line)
    if errors:
        print("librelane2_config.py: " + "; ".join(errors), file=sys.stderr)
        sys.exit(1)
    tmp = dst + ".tmp"
    with open(tmp, "w") as f:
        f.write("\n".join(out) + "\n")
    os.replace(tmp, dst)
    print(f"{dst}: for LibreLane 2: " + ("; ".join(done) if done else "nothing to translate"))


if __name__ == "__main__":
    main()
