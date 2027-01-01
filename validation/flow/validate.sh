#!/usr/bin/env bash
# Validate a tool and PDK set on the reference designs: one jobq job per design (its JOB_THREADS, JOB_MEM, JOB_TIME),
# then compare the results with a stored set (compare.py).
# Usage: validate.sh <label> [design ...]       (default: every design in ../designs)
#   Work directories: ../work_<label>/<design> (not in git). Tool versions: the defaults, or LIBRELANE, PDK_ROOT,
#   OSSCAD, ORFS from the environment (they are passed to the jobs), as are the synthesis settings SYNTH_STRATEGY,
#   SYNTH_MUL_BOOTH and SYNTH_ARITH_TREE (sky130_harden.sh) and STA_LIBRELANE (env.sh). The ChipFoundry flow:
#   LIBRELANE=/media/hardware_design_tools/librelane-cf-CI2511 PDK_ROOT=/media/pdk/sky130_3e0e31d validate.sh <label> ...
# When the jobs are done: compare.py ../work_<label> ../results/<stored set>; store a new set with compare.py --store.
set -euo pipefail
[[ $# -ge 1 ]] || { sed -n '3p' "$0"; exit 2; }
FLOW="$(cd "$(dirname "$0")" && pwd)"
LABEL="$1"; shift
DESIGNS=("$@")
[[ ${#DESIGNS[@]} -gt 0 ]] || mapfile -t DESIGNS < <(ls "$FLOW/../designs")
WORK="$(cd "$FLOW/.." && pwd)/work_$LABEL"
mkdir -p "$WORK"
ENVS=""
for v in LIBRELANE PDK_ROOT PDK OSSCAD ORFS SRAM22 SYNTH_STRATEGY SYNTH_MUL_BOOTH SYNTH_ARITH_TREE STA_LIBRELANE; do
  [[ -z "${!v:-}" ]] || ENVS+="$v=$(printf '%q' "${!v}") "      # quoted: "DELAY 4" has a blank
done
for d in "${DESIGNS[@]}"; do
  D="$FLOW/../designs/$d"
  ( source "$D/design.sh"
    jobq add --name "val_${LABEL}_$d" --threads "$JOB_THREADS" --mem "$JOB_MEM" --time "$JOB_TIME" -- \
      "cd '$WORK' && ${ENVS}'$FLOW/run_design.sh' '$D' '$WORK/$d' > '$WORK/$d.log' 2>&1" )
done
echo "submitted ${#DESIGNS[@]} designs; logs in $WORK/<design>.log"
