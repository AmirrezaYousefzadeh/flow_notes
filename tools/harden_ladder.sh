#!/usr/bin/env bash
# Harden a design with LibreLane under the hardening policy of the sky130 notes (section 5.3): utilisations tried from
# dense to sparse, every attempt watched by the routing watchdog and stopped by its process group, the first attempt
# that passes the acceptance checks accepted, every attempt logged. Submit it through a job queue (jobq on the reference installation); never harden by hand.
#
# Usage: harden_ladder.sh <config.yaml|json> <work dir> "<utilisations, dense to sparse, e.g. 50 40 30 20>"
# Result: <work dir>/runs/accepted -> the accepted run (absent if none passed), <work dir>/ladder.json (all attempts),
#         <work dir>/logs/librelane_u<U>.log per attempt. Exit status 0 if a run was accepted, 1 otherwise.
#         ladder.json is rewritten after every attempt, so a cancelled ladder keeps the attempts it finished.
# Acceptance (from the run's final/metrics.json): route__drc_errors 0, timing__setup__ws and timing__hold__ws >= 0
# (a miss below 0.001 ns counts as met: rounding of a latch's borrowed slack)
# (LibreLane's worst over all its STA corners, setup included: stricter than its own checkers, which check setup at
# the typical corners only and do not run with --to OpenROAD.STAPostPNR), design__power_grid_violation__count 0, and a
# STAPostPNR step in the run (without it, RUN_MCSTA: false or an earlier LAST_STEP, the slacks are pre-placement
# values; LibreLane issue #1040), with no unclocked register/latch pin at any of its corners (OpenSTA's check_setup
# count in <step>/<corner>/checks.rpt, as in check_metrics.py: a register without a clock passes every slack check,
# sky130 notes 6.2; ALLOW_UNCLOCKED=1 accepts them for a design that intends them; a run without those reports is not
# checked for them, with a note on stderr). If SIGNOFF_CMD is set, it is
# run as `$SIGNOFF_CMD <run dir>` after those checks and must exit 0 as well (your own sign-off, notes 6.2); exit
# status 3 tells the ladder that hold alone failed (the hold retry below).
# A crashed attempt (a signal such as "Signal 11 received", "Segmentation fault", "Illegal instruction", "stack
# smashing") says nothing about routability: the ladder stops there instead of trying a sparser utilisation. So does
# an attempt that LibreLane stops for disconnected pins after routing: in OpenROAD dcf3613 that is CTS losing a clock
# gate's clock input (issue #9816, sky130 notes 9.2), a tool bug and not a routing result; PRE_CTS_TCL works around it.
# An attempt that LibreLane stops before sign-off for any other reason gets the failed step and its first error in its
# verdict (for example "OpenROAD.CTS failed: [DPL-0036] Detailed placement failed.": a legalisation that fails is a
# density result, and the ladder tries the next, sparser utilisation).
# An attempt that fails on hold alone (in LibreLane's metrics, or in the own sign-off with exit status 3) is repeated
# at the same utilisation with PL_RESIZER_HOLD_SLACK_MARGIN raised by HOLD_MARGIN_STEP (tag u<U>_hold<margin>), up to
# HOLD_MARGIN_MAX; a sparser utilisation does not fix hold (sky130 notes 5.1). Hold still failing at the limit stops
# the ladder. A retry whose hold repair after CTS finds nothing at the raised margin (`RSZ-0033 No hold violations
# found`) would repeat the previous layout: the ladder stops it as soon as the repair logs that and goes on to the
# next margin (sky130 notes 5.3).
# An attempt that fails on setup alone (routing clean, hold met, every other check passed) stops the ladder too: a
# lower utilisation rarely repairs a path that is too long (sky130 notes 5.3); the verdict names the worst corner and
# its slack. A miss below SETUP_STEP_PCT percent of the clock period gets one sparser attempt first, once per ladder.
# SETUP_STEP_DOWN=1 always tries the next utilisation instead. Any other failure, setup together with something
# else included, tries the next utilisation. Unclocked register or latch pins stop the ladder as well: no
# utilisation gives a register its clock.
# Existing runs with the ladder's tags (runs/u<U>, runs/u<U>_hold* beside the configuration) are never overwritten
# unless OVERWRITE=1.
# With LibreLane 3.1 or later, an attempt whose configuration sets RUN_ANTENNA_REPAIR: false and leaves
# GRT_ANTENNA_REPAIR_ITERS above 0 gets a note after its verdict: 3.1 repairs antennas after global routing anyway.
# With LibreLane 2 (the OpenLane 2 line: the ChipFoundry flow's 2.4.6, sky130 notes 12.1) two of its defects are
# neutralised. Its default constraints (scripts/base.sdc) divide the timing derate by the integer 100, which applies no
# derate at all: the steps without a constraints file of their own (PNR_SDC_FILE, SIGNOFF_SDC_FILE) get a copy that
# divides by 100.0, as LibreLane 3 does (FALLBACK_SDC_FILE=<work dir>/base_derate.sdc), unless the configuration sets
# FALLBACK_SDC_FILE itself. And it raises the errors that its checkers defer to the end of the flow (routing DRC, power
# grid) before it writes the final views: such an attempt is judged from the metrics of its last STAPostPNR step, and
# its verdict names those errors.
# Environment (defaults in brackets):
#   LIBRELANE [/media/hardware_design_tools/librelane]   PDK_ROOT [/media/pdk/sky130_8afc834]   PDK [sky130A]
#   DENSITY_ADD [10]: PL_TARGET_DENSITY_PCT = utilisation + DENSITY_ADD, at most 95
#   LAST_STEP [OpenROAD.STAPostPNR]   EXTRA_OVERRIDES: more "KEY=VALUE" overrides, space separated (JSON values)
#   HOLD_MARGIN_STEP [0.1], HOLD_MARGIN_MAX [0.5]: the hold retries above, in ns (the first attempt at each utilisation
#   uses the configuration's margin, LibreLane's default 0.1 if it sets none)
#   SETUP_STEP_DOWN [0]: 1 steps down after a setup-only failure instead of stopping (the behaviour before 2026-12-30)
#   SETUP_STEP_PCT [5]: a setup-only miss below this percentage of the clock period gets one sparser attempt (once
#   per ladder) before the ladder stops; 0 stops at once (the behaviour of 2026-12-30)
#   ALLOW_UNCLOCKED [0]: 1 accepts unclocked register/latch pins (their count still goes to stderr)
#   PRE_CTS_TCL: an OpenROAD script run on the placed database before CTS (ODB=<file>, rewritten in place); the attempt
#   then runs in two LibreLane calls on the same run directory (--to OpenROAD.DetailedPlacement, --from OpenROAD.CTS).
#   tools/firm_clock_gates.tcl is the workaround for the lost clock-gate inputs above.
#   watchdog: WD_VIOL3 [500000] after 3 routing iterations, WD_VIOL6 [20000] after 6, WD_VIOL10 [3000] after 10,
#             WD_STALL_ITERS [5] and WD_STALL_VIOL [100]: stop a routing that stalls, i.e. when the lowest count so
#             far is above WD_STALL_VIOL and no later iteration has beaten it for WD_STALL_ITERS finished iterations
#             (WD_STALL_ITERS=0 switches this rule off);
#             WD_IDLE_H [12] hours without a finished iteration, WD_MAX_H [36] hours for any attempt;
#             WD_POLL_S [60]: seconds between its checks;
#             WD_TRACE: a file to which every check appends one line "<epoch s> <counts in the step log> <counts in the
#             console log> <step log bytes>", to see when the watchdog saw each iteration
#             The counts come from the routing step's log and from the attempt's console log (logs/librelane_<tag>.log),
#             whichever has more: LibreLane writes the step log in blocks (8 kB under LibreLane 3.0; about 128 kB under
#             3.1's Python 3.14, where the first count reaches the file only after about 50 iterations, usually when
#             routing has ended) and echoes each line to the console at once.
#   JOBQ_THREADS (set by jobq on the reference installation; default 4): LibreLane's worker limit (-j; also caps the
#   parallel STA and RCX corners, whose STA_THREADS default would otherwise be every core) and OpenROAD's threads:
#   DRT_THREADS (detailed routing only) up to LibreLane 3.0, OPENROAD_THREADS (every OpenROAD step) from 3.1 on; the
#   version is read from $LIBRELANE/pyproject.toml
#   PYTHONHASHSEED [0]: fixed, because LibreLane hands OpenROAD its excluded-cell list in the order of a Python set,
#   which moves OpenROAD's heap addresses, and OpenROAD dcf3613 breaks some ties by address; with Python's hash
#   randomisation, reruns differ (sky130 notes 11)
set -euo pipefail
[[ $# -eq 3 ]] || { sed -n '6,7p' "$0"; exit 2; }
CFG="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
mkdir -p "$2/logs"; WORK="$(cd "$2" && pwd)"; UTILS="$3"
LIBRELANE="${LIBRELANE:-/media/hardware_design_tools/librelane}"
PDK_ROOT="${PDK_ROOT:-/media/pdk/sky130_8afc834}"; export PDK="${PDK:-sky130A}"
LAST_STEP="${LAST_STEP:-OpenROAD.STAPostPNR}"
THREADS="${JOBQ_THREADS:-4}"
LL_VERSION=$(sed -nE 's/^version *= *"([^"]+)".*/\1/p' "$LIBRELANE/pyproject.toml" 2> /dev/null | head -n 1 || true)
ll_at_least() {    # <version>: the LibreLane in use is that version or newer (false when its version is unknown)
  [[ -n "$LL_VERSION" && "$(printf '%s\n' "$1" "$LL_VERSION" | sort -V | head -n 1)" == "$1" ]]
}
# the version decision, made once: LL2 for the OpenLane 2 line (LibreLane 2.x), LL31 for 3.1 and later; 3.0 and a tree
# without a version set neither
LL2=""; LL31=""
if [[ -z "$LL_VERSION" ]]; then
  echo "note: no LibreLane version in $LIBRELANE/pyproject.toml: treated as before 3.1 (DRT_THREADS)" >&2
elif ! ll_at_least 3.0; then LL2=1
elif ll_at_least 3.1; then LL31=1; fi
# LibreLane 3.1 renamed DRT_THREADS to OPENROAD_THREADS (the old name still works, with a deprecation warning) and
# passes it to every OpenROAD step; 3.0 rejects the new name
THREADS_VAR=DRT_THREADS; [[ -z "$LL31" ]] || THREADS_VAR=OPENROAD_THREADS
export PYTHONHASHSEED="${PYTHONHASHSEED:-0}"
HOLD_STEP="${HOLD_MARGIN_STEP:-0.1}"; HOLD_MAX="${HOLD_MARGIN_MAX:-0.5}"
for U in $UTILS; do [[ "$U" =~ ^[0-9]+$ ]] || { echo "utilisations must be whole numbers: $UTILS"; exit 2; }; done
source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh

ACTIVE=""
stop_group() {     # <pgid>: TERM to the whole process group, KILL after a minute
  kill -TERM -- "-$1" 2> /dev/null || return 0
  for _ in {1..12}; do kill -0 -- "-$1" 2> /dev/null || return 0; sleep 5; done
  kill -KILL -- "-$1" 2> /dev/null || true
}
trap '[[ -n "$ACTIVE" ]] && stop_group "$ACTIVE"' INT TERM EXIT

violations() {     # stdin: a routing log; prints the violation count of each finished iteration, in order. Whole
                   # lines only: a log written in blocks can end inside "Number of violations = 3500." (read as 35)
  grep -aoE 'Number of violations = [0-9,]+\.' | grep -oE '[0-9,]+' | tr -d ',' || true
}

watchdog() {       # <run dir> <hold retry: non-empty> <console log of the attempt>: stop the active attempt when
                   # detailed routing cannot converge, or, in a hold retry, when the hold repair after CTS found
                   # nothing; prints the reason
  local run="$1" retry="${2:-}" clog="${3:-}" seen=0 checked=0 best=0 besti=0 i last_change start now log reason prev gap
  local poll="${WD_POLL_S:-60}" stall="${WD_STALL_ITERS:-5}" coff="" cscan=0 csize m v vc n ns
  last_change=$(date +%s); start=$last_change; prev=$last_change
  while kill -0 "$ACTIVE" 2> /dev/null; do
    sleep "$poll"
    now=$(date +%s); reason=""
    if [[ -n "$retry" ]] && grep -qs 'RSZ-0033' "$run"/*-openroad-resizertimingpostcts/*.log; then
      stop_group "$ACTIVE"; echo "hold repair found nothing"; return
    fi
    # time spent frozen by jobq's memory guard (the watchdog is frozen too) is neither idle nor run time
    gap=$(( now - prev - poll )); prev=$now
    (( gap > 180 )) && { last_change=$(( last_change + gap )); start=$(( start + gap )); }
    log=$(ls -t "$run"/*openroad-detailedrouting*/*.log 2> /dev/null | head -n 1 || true)
    # The counts reach the step's log late: LibreLane writes it in blocks, 8 kB under LibreLane 3.0 and about 128 kB
    # under 3.1 (Python 3.14). Under 3.1 routing starts about 40 kB into that log and an iteration adds about 1.7 kB,
    # so the first count is written after about 50 iterations (the 336 routing logs of the reference installation had
    # at most 49). The attempt's console log gets each line at once. Find where detailed
    # routing starts in it, reading each part of the growing log once (Yosys alone can write 100 MB there), with an
    # overlap for a line cut by the previous read.
    if [[ -z "$coff" && -n "$clog" && -f "$clog" ]]; then
      csize=$(stat -c %s "$clog")
      m=$(tail -c +$(( cscan + 1 )) "$clog" | grep -a -b -m 1 -F "Running 'OpenROAD.DetailedRouting'" | cut -d: -f1 || true)
      if [[ -n "$m" ]]; then coff=$(( cscan + m )); elif (( csize > 4096 )); then cscan=$(( csize - 4096 )); fi
    fi
    v=(); vc=()
    [[ -z "$log" ]] || mapfile -t v < <(violations < "$log")
    # Both logs have the same lines in the same order (the console's up to the next step's title, a line of ─), so the
    # step log's counts are a prefix of the console's: the longer list is the routing so far, nothing counted twice.
    # Without console lines (LibreLane's --condensed, another log format) the step log alone counts, as before.
    [[ -z "$coff" ]] || mapfile -t vc < <(tail -c +$(( coff + 1 )) "$clog" | awk 'index($0, "───") == 1 { exit } { print }' | violations)
    ns=${#v[@]}; (( ${#vc[@]} <= ns )) || v=("${vc[@]}")
    [[ -z "${WD_TRACE:-}" ]] || echo "$now $ns ${#vc[@]} $(stat -c %s "$log" 2> /dev/null || echo 0)" >> "$WD_TRACE"
    if [[ -n "$log$coff" ]]; then
      n=${#v[@]}
      [[ $n -ne $seen ]] && { seen=$n; last_change=$now; }
      # Several iterations can arrive at once (the step log's blocks, or a poll interval longer than an iteration):
      # test every count that is new since the last look, not only the newest (a run at 3 500 after 10 iterations
      # was missed that way)
      (( n < checked )) && checked=0                       # another log than at the last look: start again
      for (( i = checked; i < n; i++ )); do
        if (( i == 0 || v[i] < best )); then best=${v[i]}; besti=$i; fi
        if (( (i >= 2 && v[i] > ${WD_VIOL3:-500000}) || (i >= 5 && v[i] > ${WD_VIOL6:-20000})
              || (i >= 9 && v[i] > ${WD_VIOL10:-3000}) )); then
          reason="${v[i]} routing violations after $(( i + 1 )) iterations"; break
        fi
        # A routing that stalls: the count stays at a few hundred, iterations still finish (so the idle rule is
        # silent) and get slower. One such run was at 321 after 48 iterations and 12.4 h. Converged runs pause for
        # a few iterations only near zero, hence the level.
        if (( stall > 0 && i - besti >= stall && best > ${WD_STALL_VIOL:-100} )); then
          reason="routing stalled: no count below $best for $(( i - besti )) iterations (iteration $(( i + 1 )))"; break
        fi
      done
      checked=$n
      (( now - last_change > ${WD_IDLE_H:-12} * 3600 )) && reason="no completed routing iteration for ${WD_IDLE_H:-12} h"
    else
      last_change=$now
    fi
    (( now - start > ${WD_MAX_H:-36} * 3600 )) && reason="longer than ${WD_MAX_H:-36} h"
    if [[ -n "$reason" ]]; then stop_group "$ACTIVE"; echo "$reason"; return; fi
  done
}

check() {          # <run dir>: prints "pass" or the reason for rejecting the run
  python3 - "$1/final/metrics.json" "$1" <<'PY'
import glob, json, os, re, sys
problems, late = [], ""
ordinal = lambda p: int(re.match(r"\d*", os.path.basename(p)).group() or -1)
steps = glob.glob(os.path.join(sys.argv[2], "*-openroad-stapostpnr*"))
try:
    m = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    # LibreLane 2 raises the errors that its checkers defer to the end of the flow (routing DRC, power grid) before it
    # writes the final views (LibreLane 3 writes them first): judge such a run from the metrics of its last STAPostPNR
    # step and name the errors (sky130 notes 12.1)
    states = [s for s in (os.path.join(p, "state_out.json") for p in steps) if os.path.isfile(s)]
    if not states:
        print("no final metrics (the flow stopped before sign-off)"); sys.exit()
    m = json.load(open(max(states, key=lambda s: ordinal(os.path.dirname(s))))).get("metrics", {})
    try:
        errors = [line.strip()[:-len("- deferred")].strip() for line in open(os.path.join(sys.argv[2], "error.log"),
                  errors="replace") if line.rstrip().endswith("- deferred")]
    except OSError:
        errors = []
    late = ("no final views: LibreLane ended on deferred errors after sign-off: " + " ".join(errors) if errors else
            "no final views after sign-off: LibreLane 2 writes none when it ends on deferred errors, see the attempt's log")
    late = late.replace(";", ",")      # a note, not a failure of its own (the hold retry reads the verdict's ';')
if not steps:
    problems.append("no STAPostPNR step (RUN_MCSTA off or LAST_STEP earlier): slacks are pre-placement values")
def get(key):
    if key not in m:
        problems.append(f"{key} missing")
    return m.get(key)
drc, setup, hold, pdn = (get(k) for k in ("route__drc_errors", "timing__setup__ws", "timing__hold__ws",
                                          "design__power_grid_violation__count"))
corners = {k.split(":", 1)[1]: v for k, v in m.items() if k.startswith("timing__setup__ws__corner:") and v is not None}
if drc: problems.append(f"{drc} routing DRC errors")
# a miss below 0.001 ns counts as met, as in check_metrics.py: a latch that borrows time has slack 0, which OpenSTA
# can print as -1.6e-6 ns (sky130 notes 5.1)
if setup is not None and setup < -0.001:     # with the worst corner, which the setup-only stop names
    problems.append(f"setup slack {setup:.3f} ns" + (f" at {min(corners, key=corners.get)}" if corners else ""))
if hold is not None and hold < -0.001: problems.append(f"hold slack {hold:.3f} ns")
if pdn: problems.append(f"{pdn} power-grid violations")
# registers and latches without a clock, as in check_metrics.py: OpenSTA's check_setup count at every corner of the
# last STAPostPNR step (no line: none; no check_setup section: not known)
counts = []
if steps:
    last = max(steps, key=ordinal)
    for rpt in glob.glob(os.path.join(last, "*", "checks.rpt")):
        text = open(rpt, errors="replace").read()
        if re.search(r"^check_setup", text, re.M):
            counts.append(sum(int(n) for n in re.findall(r"There (?:is|are) (\d+) unclocked register/latch pin", text)))
    if not counts:
        print(f"unclocked register/latch pins not checked: no check_setup report in {last}", file=sys.stderr)
if max(counts, default=0) and os.environ.get("ALLOW_UNCLOCKED") == "1":
    print(f"{max(counts)} unclocked register/latch pins, allowed (ALLOW_UNCLOCKED=1)", file=sys.stderr)
elif max(counts, default=0):
    problems.append(f"{max(counts)} unclocked register/latch pins ({sum(map(bool, counts))} of {len(counts)} corners): "
                    "their paths are not timed (ALLOW_UNCLOCKED=1 if intended)")
# a run without final views never passes; with other failures the note follows them
print("; ".join(problems) + (f" ({late})" if late else "") if problems else late or "pass")
PY
}

write_ladder() {   # ladder.json from the attempts so far (after every attempt, so that a cancelled ladder keeps them)
  python3 - "$ATTEMPTS" "$WORK/ladder.json" "$CFG" "$PDK_ROOT" "$LIBRELANE" "${ACCEPTED:-}" <<'PY'
import json, os, subprocess, sys
attempts_file, out, cfg, pdk_root, librelane, accepted = sys.argv[1:]
attempts = [dict(zip(("utilisation_pct", "density_pct", "tag", "hold_margin_ns", "minutes", "verdict"),
                     line.rstrip("\n").split("\t"))) for line in open(attempts_file) if line.strip()]
for a in attempts:
    for k in ("utilisation_pct", "density_pct", "minutes"):
        a[k] = int(a[k])
    a["hold_margin_ns"] = float(a["hold_margin_ns"]) if a["hold_margin_ns"] else None
sources = os.path.join(pdk_root, os.environ.get("PDK", "sky130A"), "SOURCES")
acc = [a for a in attempts if a["verdict"] == "pass"]
summary = {"config": cfg, "accepted_utilisation_pct": int(accepted) if accepted else None,
           "accepted_hold_margin_ns": acc[0]["hold_margin_ns"] if acc else None,
           "accepted_tag": acc[0]["tag"] if acc else None, "attempts": attempts,
           "librelane": os.path.realpath(librelane),
           "pdk": open(sources).read().strip() if os.path.exists(sources) else os.path.realpath(pdk_root),
           "pythonhashseed": os.environ.get("PYTHONHASHSEED")}
json.dump(summary, open(out + ".tmp", "w"), indent=1)
os.replace(out + ".tmp", out)          # never half a file, even when the ladder is killed while writing
PY
}

if [[ "${OVERWRITE:-0}" != 1 ]]; then
  for U in $UTILS; do
    for r in "$(dirname "$CFG")/runs/u$U" "$(dirname "$CFG")/runs/u${U}_hold"*; do
      [[ -e "$r" ]] && { echo "run $r exists; move it away or set OVERWRITE=1"; exit 2; }
    done
  done
fi
# LibreLane 2: default constraints that apply the timing derate (see the head of this file)
SDC_FIX=()
if [[ -n "$LL2" ]]; then
  SDC_RE='(^|[^A-Za-z0-9_])(FALLBACK_SDC_FILE|BASE_SDC_FILE|SDC_FILE)([^A-Za-z0-9_]|$)'
  if grep -qE "$SDC_RE" "$CFG" || grep -qE "$SDC_RE" <<< "${EXTRA_OVERRIDES:-}"; then
    echo "note: the configuration sets FALLBACK_SDC_FILE itself (LibreLane 2's own base.sdc applies no timing derate)" >&2
  else
    BASE_SDC="$LIBRELANE/librelane/scripts/base.sdc"
    n=$(grep -cE 'TIME_DERATING_CONSTRAINT\) / 100\]' "$BASE_SDC" || true)
    if [[ "$n" == 2 ]]; then
      { echo "# $BASE_SDC with the timing derate divided by 100.0 instead of the integer 100 (harden_ladder.sh)"
        sed -E 's#(TIME_DERATING_CONSTRAINT\) / 100)\]#\1.0]#' "$BASE_SDC"; } > "$WORK/base_derate.sdc"
      SDC_FIX=(--override-config "FALLBACK_SDC_FILE=$WORK/base_derate.sdc")
    elif [[ "$n" != 0 ]] || ! grep -q 'TIME_DERATING_CONSTRAINT) / 100\.0\]' "$BASE_SDC"; then
      echo "cannot find the two timing-derate lines of $BASE_SDC"; exit 2
    fi
  fi
fi
ATTEMPTS="$WORK/ladder_attempts.tsv"; : > "$ATTEMPTS"
CRASHED=""; HOLDSTOP=""; SETUPSTOP=""; SETUPTRIED=""; UNCLOCKEDSTOP=""
rm -f "$WORK/runs/accepted"
ACCEPTED=""
for U in $UTILS; do
  DENS=$(( U + ${DENSITY_ADD:-10} )); (( DENS > 95 )) && DENS=95
  MARGIN=""                   # empty: the configuration's own hold margin
  while :; do
    TAG="u$U${MARGIN:+_hold$MARGIN}"; LOG="$WORK/logs/librelane_$TAG.log"; T0=$(date +%s)
    echo "==== utilisation $U %, density $DENS %${MARGIN:+, hold margin $MARGIN ns}, run $TAG  ($(date '+%F %H:%M'))"
    OVR=(--override-config "FP_CORE_UTIL=$U" --override-config "PL_TARGET_DENSITY_PCT=$DENS"
         --override-config "$THREADS_VAR=$THREADS" ${SDC_FIX[@]+"${SDC_FIX[@]}"})
    for o in ${EXTRA_OVERRIDES:-}; do
      [[ -n "$MARGIN" && "$o" == PL_RESIZER_HOLD_SLACK_MARGIN=* ]] || OVR+=(--override-config "$o")
    done
    [[ -z "$MARGIN" ]] || OVR+=(--override-config "PL_RESIZER_HOLD_SLACK_MARGIN=$MARGIN")
    ( cd "$WORK" && export _OPENLANE_MAX_CORES="$THREADS" THREADS PDK_ROOT TAG LIBRELANE LAST_STEP LL31 \
        PRE_CTS_TCL="${PRE_CTS_TCL:-}" && exec setsid nice -n 19 bash -c '
      set -euo pipefail
      cfg=$1; shift
      dev=(nix --extra-experimental-features "nix-command flakes" develop --accept-flake-config "$LIBRELANE" -c)
      ll=(python3 -m librelane -j "$THREADS" --pdk-root "$PDK_ROOT" --pdk "$PDK" --manual-pdk --run-tag "$TAG")
      [[ -n "$PRE_CTS_TCL" ]] || exec "${dev[@]}" "${ll[@]}" --overwrite --to "$LAST_STEP" "$@" "$cfg"
      "${dev[@]}" "${ll[@]}" --overwrite --to OpenROAD.DetailedPlacement "$@" "$cfg"
      odb=$(ls -t "$(dirname "$cfg")/runs/$TAG"/*-openroad-detailedplacement/*.odb | head -n 1)
      echo "PRE_CTS_TCL: $PRE_CTS_TCL on $odb"
      # the OpenROAD of LibreLane 3.1 takes every core unless told otherwise (the one of 3.0 takes one)
      ODB="$odb" "${dev[@]}" openroad -exit -no_splash ${LL31:+-threads "$THREADS"} "$PRE_CTS_TCL"
      exec "${dev[@]}" "${ll[@]}" --from OpenROAD.CTS --to "$LAST_STEP" "$@" "$cfg"' bash "$CFG" "${OVR[@]}" ) > "$LOG" 2>&1 &
    ACTIVE=$!
    STOPPED=$(watchdog "$(dirname "$CFG")/runs/$TAG" "$MARGIN" "$LOG")
    wait "$ACTIVE" || true; ACTIVE=""
    RUN="$(dirname "$CFG")/runs/$TAG"
    if [[ "$STOPPED" == "hold repair found nothing" ]]; then
      VERDICT="hold repair found nothing at this margin (RSZ-0033): the previous layout again; stopped after the repair"
    elif [[ -n "$STOPPED" ]]; then
      VERDICT="stopped by the watchdog: $STOPPED"
    else
      VERDICT=$(check "$RUN")
      if [[ "$VERDICT" == "no final metrics"* ]]; then     # name the failed step and its first error
        FAILED=$(grep -m1 -aoE '[A-Z][A-Za-z]+\.[A-Za-z]+ failed' "$LOG" || true)
        ERR=$(head -n 1 "$RUN/error.log" 2> /dev/null | tr -d '\t' | cut -c1-120 || true)
        [[ -z "$FAILED$ERR" ]] || VERDICT="$VERDICT: $FAILED${FAILED:+${ERR:+: }}$ERR"
      fi
      CRASH=$(grep -m1 -aoE 'Signal (4|6|7|8|11) received|Segmentation fault|Illegal instruction|stack smashing detected|Bus error' "$LOG" || true)
      if [[ "$VERDICT" != pass && -n "$CRASH" ]]; then
        VERDICT="crashed ($CRASH): not a routability result, ladder stopped; rerun this utilisation"; CRASHED=$U
      elif [[ "$VERDICT" != pass ]] && grep -qa 'critical disconnected pins found' "$LOG"; then
        PINS=$(grep -ahoE "instance '[^']+' are not connected" "$RUN/error.log" "$LOG" 2> /dev/null | sort -u | tr '\n' ' ' || true)
        VERDICT="disconnected pins after routing ($PINS): a tool bug, not a routability result (sky130 notes 9.2), ladder stopped"
        CRASHED=$U
      elif [[ "$VERDICT" == *"unclocked register/latch pins"* ]]; then
        # no utilisation gives a register its clock: constrain the clock or fix the design
        VERDICT="$VERDICT, ladder stopped"; UNCLOCKEDSTOP=$U
      elif [[ "$VERDICT" == "setup slack -"* && "$VERDICT" != *";"* && "${SETUP_STEP_DOWN:-0}" != 1 ]]; then
        # setup alone failed. A sparser layout shortened the longest path by 1 to 6 % in five pairs of layouts and did
        # not repair a miss of 8 % (sky130 notes 5.3): one sparser attempt for a miss below SETUP_STEP_PCT percent of
        # the clock period, once per ladder; a larger miss, or a second one, stops the ladder
        MISS=$(python3 - "$RUN/resolved.json" "$VERDICT" <<'PY' 2> /dev/null || true
import json, re, sys
period = float(json.load(open(sys.argv[1]))["CLOCK_PERIOD"])
print(f"{100 * -float(re.match(r'setup slack (-[0-9.]+) ns', sys.argv[2]).group(1)) / period:.1f}")
PY
)
        if [[ -n "$MISS" && -z "$SETUPTRIED" ]] && python3 -c "import sys; sys.exit(not float('$MISS') < float('${SETUP_STEP_PCT:-5}'))"; then
          VERDICT="$VERDICT, nothing else failed: $MISS % of the clock period, one sparser layout is tried (sky130 notes 5.3)"
          SETUPTRIED=$U
        else
          VERDICT="$VERDICT, nothing else failed${MISS:+ ($MISS % of the clock period)}: a lower utilisation rarely repairs a path"
          VERDICT+=" that is too long, fix the design or the clock period (sky130 notes 5.3), ladder stopped"; SETUPSTOP=$U
        fi
      fi
      if [[ "$VERDICT" == pass && -n "${SIGNOFF_CMD:-}" ]]; then
        SO=0; $SIGNOFF_CMD "$RUN" > "$WORK/logs/signoff_$TAG.log" 2>&1 || SO=$?
        if (( SO == 3 )); then VERDICT="own sign-off: hold failed, nothing else (logs/signoff_$TAG.log)"
        elif (( SO != 0 )); then VERDICT="own sign-off failed (logs/signoff_$TAG.log)"; fi
      fi
    fi
    MIN=$(( ($(date +%s) - T0) / 60 ))
    USED=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("PL_RESIZER_HOLD_SLACK_MARGIN", ""))' \
             "$RUN/resolved.json" 2> /dev/null || true)
    VERDICT=${VERDICT//[$'\t\n']/ }           # one line of the attempts file, whatever a grep above returned
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$U" "$DENS" "$TAG" "$USED" "$MIN" "$VERDICT" >> "$ATTEMPTS"
    echo "   $VERDICT  ($MIN min)"
    # LibreLane 3.1's RUN_ANTENNA_REPAIR no longer switches off the antenna repair after global routing (it gates a
    # step name the flow no longer has): say so when a configuration relies on it
    [[ -z "$LL31" ]] || python3 - "$RUN" <<'PY' || true
import glob, json, sys
try:
    c = json.load(open(f"{sys.argv[1]}/resolved.json"))
except (OSError, ValueError):
    sys.exit()
if (c.get("RUN_ANTENNA_REPAIR") is False and c.get("GRT_ANTENNA_REPAIR_ITERS") and c.get("DIODE_CELL")
        and glob.glob(f"{sys.argv[1]}/*-openroad-repairantennaspostgrt")):
    print("   note: RUN_ANTENNA_REPAIR is false, yet LibreLane 3.1 ran its antenna repair after global routing "
          "(GRT_ANTENNA_REPAIR_ITERS: 0 switches it off; sky130 notes 5.1)")
PY
    if [[ "$VERDICT" == pass ]]; then
      mkdir -p "$WORK/runs"; ln -sfn "$RUN" "$WORK/runs/accepted"; ACCEPTED=$U
    fi
    write_ladder || echo "   ladder.json not written (error above); the ladder goes on"
    [[ -n "$ACCEPTED$CRASHED$SETUPSTOP$UNCLOCKEDSTOP" ]] && break 2
    # hold alone failed: the same utilisation again with a larger hold margin after CTS
    if [[ ( "$VERDICT" == "hold slack -"* && "$VERDICT" != *";"* ) || "$VERDICT" == "own sign-off: hold failed"* \
          || "$VERDICT" == "hold repair found nothing"* ]] && [[ -n "$USED" ]]; then
      MARGIN=$(awk -v m="$USED" -v s="$HOLD_STEP" -v x="$HOLD_MAX" 'BEGIN { if (m + s <= x + 1e-9) printf "%g", m + s }')
      [[ -n "$MARGIN" ]] && continue
      echo "   hold still fails with a $USED ns margin, the limit (HOLD_MARGIN_MAX $HOLD_MAX ns): ladder stopped"
      HOLDSTOP=$U; break 2
    fi
    break
  done
done

write_ladder
rm -f "$ATTEMPTS"
[[ -n "$ACCEPTED" ]] && { echo "accepted at $ACCEPTED %: $WORK/runs/accepted"; exit 0; }
[[ -n "$CRASHED" ]] && { echo "stopped at $CRASHED % by a crash or a tool bug (see $WORK/logs/librelane_u$CRASHED.log); see $WORK/ladder.json"; exit 1; }
[[ -n "$HOLDSTOP" ]] && { echo "stopped at $HOLDSTOP %: hold fails up to the margin limit; see $WORK/ladder.json"; exit 1; }
[[ -n "$UNCLOCKEDSTOP" ]] && { echo "stopped at $UNCLOCKEDSTOP %: unclocked register or latch pins (ALLOW_UNCLOCKED=1 accepts them); see $WORK/ladder.json"; exit 1; }
[[ -n "$SETUPSTOP" ]] && { echo "stopped at $SETUPSTOP %: setup fails alone (SETUP_STEP_DOWN=1 steps down); see $WORK/ladder.json"; exit 1; }
echo "no utilisation passed; see $WORK/ladder.json"; exit 1
