# Paths and helpers of the validation flow (sourced). The versions are the installed defaults of the sky130 and ASAP7
# notes, section 1; override them in the environment to validate another set (LIBRELANE, PDK_ROOT, OSSCAD, ORFS).
# Two sky130 flows (sky130 notes, header): the experimental flow (the defaults) and the ChipFoundry flow, selected with
# LIBRELANE=<its LibreLane 2.4 tree> PDK_ROOT=<its PDK> (sky130 notes 12.1). STA_LIBRELANE: the LibreLane tree whose
# OpenSTA signs off and measures (default: LIBRELANE from 3.0 on, the default LibreLane under a LibreLane 2).
FLOW="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS="$(cd "$FLOW/../../tools" && pwd)"
LIBRELANE="${LIBRELANE:-/media/hardware_design_tools/librelane}"
PDK_ROOT="${PDK_ROOT:-/media/pdk/sky130_8afc834}"
PDK="${PDK:-sky130A}"
OSSCAD="${OSSCAD:-/media/hardware_design_tools/oss-cad-suite}"
ORFS="${ORFS:-/media/pdk/OpenROAD-flow-scripts-ef2cb37}"
SRAM22="${SRAM22:-/media/pdk/sram22_sky130_fixed-de0a9a7}"
THREADS="${JOBQ_THREADS:-4}"
export PATH="$OSSCAD/bin:$PATH"
export PYTHONPYCACHEPREFIX="${TMPDIR:-/tmp}/flow_notes_pycache"
# a fixed hash seed: LibreLane hands OpenROAD its excluded-cell list in the order of a Python set, and OpenROAD
# breaks ties by that order (sky130 notes 11)
export PYTHONHASHSEED="${PYTHONHASHSEED:-0}"
source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh

in_librelane() {   # run a command inside LibreLane's Nix environment (OpenROAD, OpenSTA, Yosys of the flow)
  nice -n 19 nix --extra-experimental-features "nix-command flakes" develop --accept-flake-config "$LIBRELANE" -c "$@"
}

librelane_version() {   # the version of the LibreLane tree $LIBRELANE (its pyproject.toml), e.g. 3.1.1
  sed -nE 's/^version *= *"([^"]+)".*/\1/p' "$LIBRELANE/pyproject.toml" 2> /dev/null | head -n 1 || true
}

librelane_at_least() {  # <version>: true when $LIBRELANE is that version or newer; stops the script when unknown
  local v; v=$(librelane_version)
  [[ -n "$v" ]] || { echo "cannot read the LibreLane version from $LIBRELANE/pyproject.toml" >&2; exit 2; }
  [[ "$(printf '%s\n' "$1" "$v" | sort -V | head -n 1)" == "$1" ]]
}

librelane2() {     # true for a LibreLane of the OpenLane 2 line (2.x; the ChipFoundry flow's 2.4.6): the flow's one version
                   # decision between the two flows. Such a tree takes other variable names (the configuration is written
                   # in LibreLane 3 names and translated by tools/librelane2_config.py), and its OpenSTA is not used
  ! librelane_at_least 3.0
}

sta_librelane() {  # the LibreLane tree whose OpenSTA signs off and measures a layout: STA_LIBRELANE if set, else LibreLane's
                   # own from 3.0 on; under a LibreLane 2 the default LibreLane's, because the OpenSTA of the OpenLane 2 line
                   # crashes in the SRAM22 power analysis on SPEF of the newer PDKs and splits escaped names in SPEF
                   # (sky130 notes 1.1, 5.4, 12.1). The liberties and cell models stay those of PDK_ROOT.
  if [[ -n "${STA_LIBRELANE:-}" ]]; then echo "$STA_LIBRELANE"
  elif librelane2; then echo /media/hardware_design_tools/librelane
  else echo "$LIBRELANE"; fi
}

in_sta() {         # run a command (OpenSTA) inside the Nix environment of sta_librelane
  local tree; tree=$(sta_librelane)
  nice -n 19 nix --extra-experimental-features "nix-command flakes" develop --accept-flake-config "$tree" -c "$@"
}

load_design() {    # <design dir>: sets D and sources its design.sh
  D="$(cd "$1" && pwd)"
  [[ -f "$D/design.sh" ]] || { echo "no design.sh in $D"; exit 2; }
  source "$D/design.sh"
}

sim_ok() {         # <sim.log>: the testbench passed (PASS_REGEX), printed no FAIL/MISMATCH, and met real time
  grep -qE "$PASS_REGEX" "$1" || return 1
  ! grep -qE "^FAIL|^MISMATCH" "$1" || return 1
  local o; o=$(grep -oE "overruns=[0-9]+" "$1" | tail -n 1 | cut -d= -f2)
  [[ -z "$o" || "$o" == 0 ]]
}

versions_json() {  # the tool and PDK versions of a result, as JSON (sta_librelane only when it is not LIBRELANE)
  python3 - "$LIBRELANE" "$PDK_ROOT/$PDK/SOURCES" "$OSSCAD" "$ORFS" "$TOOLS" "$(sta_librelane)" <<'PY'
import json, os, subprocess, sys
librelane, sources, osscad, orfs, tools, sta = sys.argv[1:]
def git(path):
    try:
        return subprocess.run(["git", "-C", path, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    except OSError:
        return ""
iv = subprocess.run([f"{osscad}/bin/iverilog", "-V"], capture_output=True, text=True).stdout.splitlines()
print(json.dumps({"librelane": os.path.realpath(librelane),
                  "pdk": open(sources).readline().strip() if os.path.exists(sources) else "",
                  "icarus": iv[0] if iv else "", "orfs": os.path.realpath(orfs) + " " + git(orfs),
                  "flow_notes": git(tools)}
                 | ({"sta_librelane": os.path.realpath(sta)} if os.path.realpath(sta) != os.path.realpath(librelane) else {})))
PY
}
