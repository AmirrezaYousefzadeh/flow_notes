#!/usr/bin/env bash
# Run ChipFoundry's cf-precheck with the tapeout tool set (sky130 notes, section 12).
#   cf_precheck.sh -i <project> -p <PDK root>/sky130A -c <harness root> [-o <output>] [check ...]
# All arguments go to cf-precheck unchanged. What this wrapper adds:
# - KLayout, Magic and Netgen are the versions of the precheck's image (0.29.12, 8.3.471, 1.5.272), each from its own
#   folder and put in front of the tapeout LibreLane's Nix shell, which supplies the rest. With the shell's newer
#   Magic and Netgen (8.3.489, 1.5.278) LVS and the output-enable check fail on the project that the precheck's own
#   CI passes. TAPEOUT_KLAYOUT=none uses the shell's KLayout 0.29.4 instead. cvc_rv comes from its own folder.
# - awk is GNU awk: the LVS and output-enable scripts use gensub, and a system whose awk is mawk fails them
#   ("function gensub never defined", "syntax error at or near {").
# - cf-precheck runs in its own Python environment. The shell's Python variables are removed first: a Python that
#   inherits another Python's PYTHONPATH or PYTHONHOME stops with "No module named 'encodings'".
# - Threads: cf-precheck 1.4.0 starts KLayout with thr=os.cpu_count(), every CPU of the machine. Here the count is
#   CF_PRECHECK_THREADS, else JOBQ_THREADS (set by the job queue), else 2. The FEOL check gets one thread, as
#   upstream's pending 1.4.1 does: KLayout races in deep-mode polygon checks with several threads (hangs, crashes).
# Paths (defaults: the reference installation): TAPEOUT_LIBRELANE, TAPEOUT_PRECHECK, TAPEOUT_CVC, TAPEOUT_GAWK,
# TAPEOUT_MAGIC, TAPEOUT_NETGEN, TAPEOUT_KLAYOUT.
set -euo pipefail
T=${TAPEOUT_TOOLS:-/media/hardware_design_tools}
LL=${TAPEOUT_LIBRELANE:-$T/librelane-cf-CI2511}
PC=${TAPEOUT_PRECHECK:-$T/cf-precheck-1.4.0}
CVC=${TAPEOUT_CVC:-$T/cvc-1.1.7}
GAWK=${TAPEOUT_GAWK:-$T/.gcroots/gawk}
MAGIC=${TAPEOUT_MAGIC:-$T/magic-8.3.471}
NETGEN=${TAPEOUT_NETGEN:-$T/netgen-1.5.272}
KLAYOUT=${TAPEOUT_KLAYOUT:-$T/klayout-0.29.12}
for f in "$LL/flake.nix" "$PC/bin/python" "$CVC/bin/cvc_rv" "$GAWK/bin/awk" "$MAGIC/bin/magic" "$NETGEN/bin/netgen"; do
  [[ -e $f ]] || { echo "cf_precheck.sh: missing $f" >&2; exit 2; }
done
ADD="$CVC/bin:$GAWK/bin:$MAGIC/bin:$NETGEN/bin"
if [[ $KLAYOUT != none ]]; then
  [[ -x $KLAYOUT/bin/klayout ]] || { echo "cf_precheck.sh: missing $KLAYOUT/bin/klayout" >&2; exit 2; }
  ADD="$KLAYOUT/bin:$ADD"
fi
command -v nix >/dev/null || source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
export QT_QPA_PLATFORM=offscreen
export CF_PRECHECK_THREADS=${CF_PRECHECK_THREADS:-${JOBQ_THREADS:-2}}
launcher='import inspect, os, sys
n = int(os.environ["CF_PRECHECK_THREADS"])
state = {"n": n}
os.cpu_count = lambda: state["n"]
sys.argv[0] = "cf-precheck"
import cf_precheck.checks.klayout_drc as kd
if "threads" not in inspect.signature(kd.klayout_gds_drc_check).parameters:    # before 1.4.1
    _run = kd.KlayoutFEOL.run
    def _feol_run(self):
        state["n"] = 1
        try:
            return _run(self)
        finally:
            state["n"] = n
    kd.KlayoutFEOL.run = _feol_run
from cf_precheck.cli import main
main()'
exec nix --extra-experimental-features "nix-command flakes" develop --accept-flake-config "$LL" -c \
  env -u PYTHONPATH -u PYTHONHOME -u NIX_PYTHONPATH _ADD="$ADD" _PC_PY="$PC/bin/python" \
  _LAUNCHER="$launcher" bash -c 'export PATH="$_ADD:$PATH"; exec "$_PC_PY" -c "$_LAUNCHER" "$@"' cf-precheck "$@"
