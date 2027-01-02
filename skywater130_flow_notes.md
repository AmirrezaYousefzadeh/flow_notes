# SkyWater 130 nm flow notes: synthesis, hardening, gate-level simulation and power

**Version 6.47, last updated 2027-01-02.** The full history is in "Version history" at the end.

Read this before you synthesise, harden or measure anything on sky130. It is written for engineers and AI agents.
Everything here was learned the hard way, in several research designs measured on the reference installation:
real-time neural decoders with latch, register-file and SRAM memories, a RISC-V SoC with SRAM macros, and adder-tree
SNN cores. Most of the problems below fail **silently**: the flow runs to the end and prints a plausible number that
is wrong. Section 10 is the checklist every measurement must pass. ASAP7 has its own notes: `ASAP7_flow_notes.md` in
this folder.

These notes are for **measuring** power, energy, area and timing. They do not describe a tapeout flow; section 12
lists the separate tapeout tool set of the reference installation and what a tapeout needs beyond it.

**Two flows, and you may choose** (owner's decision, 2027-01-01). The reference installation supports two sets of
tools for sky130:
- **the experimental flow:** the current tools of section 1 (LibreLane 3.0.16). Most rules of these notes were
  established on it. Older parts of the notes call it the measurement set or the measurement defaults;
- **the ChipFoundry flow:** the versions that a ChipFoundry shuttle pins (LibreLane 2.4.6; section 12.1, where it
  is also called the tapeout set). It is the established flow for a tapeout.

A project may harden and measure with either. Say which flow a number comes from, keep one flow within one
comparison, and do not mix the two in one run. A layout that goes to a shuttle is made with the ChipFoundry flow.
Neither flow gives the lower power for every design (12.1 has a measured pair), and good features of one are to be
brought to the other where the tools allow it. `tools/harden_ladder.sh` and the validation flow run both: give
`LIBRELANE` and `PDK_ROOT` of the flow you chose (12.1).

**Measurement or tapeout: which rules apply.** The rules here are of two kinds.
- **Correctness of the number** (always required): the layout must be legal and meet setup and hold at the sign-off
  corners with full parasitics, the simulation must match the RTL, and the power analysis must see every cell, net
  and activity. A layout with hold violations describes a chip that would not work, and the hold buffers a working
  chip needs are part of its power.
- **Robustness for silicon** (optional for a measurement-only project): margins and steps beyond what sign-off
  requires, such as hold or setup overfix margins, antenna repair, density fill, decaps and IR-drop margins. They
  cost area and power that a measurement should not include unless the design will be taped out. If you skip them,
  say so with the numbers; if you tape out, apply them (section 12).

**Announcements.** Changes that every user must act on (new default tool or PDK versions, changed rules) are
broadcast in `ANNOUNCEMENTS.md` (in this repository). Read it at the start of every measurement campaign. Keeping
your project in step with the notes and the announcements is your responsibility.

**How this file is kept current.** Only the maintainer edits the files in `flow_notes`. Do not edit them. When you
find a new pitfall, a mistake here, a better fix or a measured effect, leave a note in `inbox/` on the reference
installation (one file per finding; see the inbox README), or open a GitHub issue. The maintainer reads the
inbox, updates the notes (version bump, history row), announces what others must act on, and deletes the note.

**Is my copy current?** Record the version you read in your project's notes. At the start of the next session,
compare it with the line under the title. If the version has changed, read the history rows since your version.

**Upstream.** The tools and PDKs change quickly. The maintainer reviews upstream every month (`UPSTREAM.md`) and
updates these rules when upstream fixes a bug that one of them works around. On the reference installation, do not
install or upgrade tools or PDKs yourself.

**Start here.** New here: sections 0 (working on a shared machine), 1 (versions and paths) and 2 (reference tools).
Before every measurement: the table below, then the checklist in section 10.

**The silent errors, at a glance.** Each of these produced a plausible but wrong number here.

| error | effect seen | section |
|---|---|---|
| escaped hierarchical names: Icarus drops cell delays, old OpenSTA drops parasitics | power +17 % once fixed | 5.4 |
| OpenSTA charges the root clock network at the full clock rate in a design that stops its clock | 37–81 % of OpenSTA's total | 8.2 |
| clock propagation stopped at the clock gates (old OpenSTA) | combinational power about 0; energy 7–174 % low | 8.2 |
| SRAM22 energy listed per supply and ground pin, read energy weighted by the wrong probability | macro energy ×2; reads ×duty | 9.1 |
| decap cells in the fill | 53–81 % of the reported leakage | 5.1 |
| a pin activity written after its net activity | 12 % of the energy per bin | 7.2 |
| a VCD scope prefix that matches nothing | no data activity at all; only clock power | 7.4, 8.1 |
| a macro or library without its liberty | a black box with zero power | 8.3, 9.4 |
| timing derating off in OpenLane 2 | slacks optimistic by up to 5 % | 6.1 |
| an own STA with the SDC variables from `resolved.json` and an SDC that divides by `100` | derating silently off (integer division) | 6.2 |
| an SDC exception that matches no object | the constraint silently does nothing | 6.1 |
| sign-off on incomplete parasitics or at one corner only | hold failures missed (default margins: at ff in 7 of 13 layouts, at tt with maximum parasitics in 2) | 5.1, 5.4, 6.2 |
| per-corner slacks of a run that never reached `STAPostPNR` | pre-placement values, unmarked | 6.2 |
| OpenSTA's Tcl slack commands read as ns or ps (they return seconds) | hold violations logged as −0.0 | 6.2 |
| a reused result skipped because its file exists | power of the previous netlist | 8.6 |
| weak fanout buffers: delay cells (LibreLane without rule B), unsized `buf_1` (with it) | slow slews: logic +21–31 % and clock tree +26–35 % power with delay cells; with `buf_1` twice the slew violations, power not measured; LibreLane only warns | 1.1 |

Contents:
0. Ground rules on a shared machine
1. Tools and paths
2. Reference tools
3. RTL rules for a design you want to measure
4. Synthesis
5. Hardening with LibreLane
6. Timing constraints and sign-off
7. Gate-level simulation
8. Power with OpenSTA
9. Special cases: the SRAM22 macro, latch memories, other libraries and PDKs
10. Checklist for every measurement
11. Reproducibility of the numbers (and of trained networks)
12. Tapeout: the installed tool set, and what is not covered

---

## 0. Ground rules on a shared machine

The reference installation is one workstation (24 cores, 62 GB RAM, one GPU with 8 GB) shared by several people and
projects at once. These are its rules; on any shared machine similar rules are wise.

- **Every heavy job goes through a shared job queue.** On the reference installation that is `jobq`
  (`/media/amir/.jobq/jobq.py`, guide in `/media/amir/.jobq/AGENTS.md`). "Heavy" means longer than a few minutes,
  more than about 2 GB of RAM, more than 2 threads, or the GPU. Never start such a job with `&` or `nohup`.
  - `jobq add --name N --threads T --mem <peak GB> --time <45m|6h|2d> [--gpu MB] [--stall-min N] -- 'command'`; then
    `jobq status | log N | wait N | cancel N`. Use `--high` only when the machine's owner asks for it. The memory
    rules and the scheduling are in `AGENTS.md`; read it, they change.
  - **Declare a realistic peak memory and always a `--time`** (from an earlier or smaller run, rounded up): both decide
    when the job can start.
  - **Your job may be frozen.** When free memory runs low, the queue freezes a whole job (it stops where it is and its
    memory goes to swap) and resumes it later: it loses no work, only time, possibly hours. Anything in your job
    that measures wall-clock time (a routing watchdog, a timeout) must not count frozen time (section 5.3).
    The shell's `timeout` does count it: a stopped `timeout 20 sleep 60`, resumed after 30 s, kills its child at
    once. For a limit whose failure would be blamed on the design, count processor time, not clock time.
  - **Waiting for CPUs is not subtracted either.** On a busy machine a step can take much longer for reasons that are
    not the design's. Two global-routing rounds that shared the machine with another long job and 11 smaller ones
    took about 50 min more than the later rounds, inside an 8 h limit (the later rounds were shared too, so the logs
    cannot tell how much of it the load caused), and an RTL simulation used 77 % of its time limit. A simulation's rate also changes within a run, so an early rate can underestimate the total. For a hard
    limit whose failure would be blamed on the design, measure the process's CPU time, or record the machine load
    with every timed step and keep a margin of about 30 %.
  - **Pass the thread count on.** The job gets `JOBQ_THREADS`. LibreLane: `-j`, `DRT_THREADS` and `STA_THREADS`
    (otherwise its STA and RCX steps run up to 9 corners in parallel on every core, ignoring the queue's CPU set, and
    their memory adds up); ORFS: `NUM_CORES`; make: `-j`.
  - The queue runs jobs at `nice 19`, idle I/O priority and the lowest CPU weight, and its watchdog kills leftover
    processes and stalled jobs. Do not pin or widen the CPU set (`taskset`, `numactl`): jobs inherit the queue's CPU
    set, which leaves out a faulty core.
  - **A tool that crashes at random on the same input may be a faulty core.** On the reference installation a crash
    before 2026-10-29 14:23 is suspect: until then its CPU 0 was faulty: OpenROAD, OpenSTA,
    gcc and other programs crashed at random (signals 11, 6 "stack smashing" and 4 "illegal instruction", often in
    `sta::Network::visitConnectedPins`), and the same input passed on any other core (a CTS step: 4 of 4 crashes on
    CPU 0, 0 of 16 elsewhere). Runs that finished gave byte-identical databases, so no wrong numbers were found, only
    crashes. Since then the system keeps every process off that core. Rerun a crash from before that time before you
    call it a tool bug, and never pin a job to CPU 0 there (`taskset -c 0` still reaches it).
  - If the queue's daemon is down, tell the machine's owner; do not start jobs outside the queue. Never cancel other people's jobs.
- **Memory figures for declaring `--mem`.**
  - Icarus compilation of a 100 000-cell SDF-annotated netlist: about 10 GB. Six at once triggered the out-of-memory
    killer, which killed a compilation and system processes of other users.
  - OpenROAD detailed routing: 10–15 GB for 100 000-cell cores; above 20 GB for a 155 000-latch core, which then
    failed.
  - OpenROAD repair at a low-voltage corner: 40–45 GB (section 5.7).
  - Gate-level simulation and power of a 34 000-cell core in 4 parallel slices: 22 GB, 58 min. The same job (SDF
    Icarus in 4 slices, then OpenSTA power) on other adder-tree cores: 10 GB at 12 000 cells, 13–16 GB at
    25 000–33 000, 30–32 GB at 85 000–92 000, and 42 GB plus 11 GB of swap at 110 600 cells (8.5 h). Declare by cell
    count, not one figure for a whole family.
  - LibreLane hardening of those cores (4 threads, 40 %): 2.3–9.5 GB and 6–71 min for 12 000–110 000 cells; a run
    with hold retries peaked at 14 GB. Detailed routing of a 129 000-cell logic core at 30 % (6 threads): 15 min,
    4 GiB.
  - **LibreLane records each step's peak memory**: every step directory of a run has a `*.process_stats.json`
    (`peak_resources.memory_rss`, threads, CPU share) next to its `runtime.txt`. Take your `--mem` from an earlier
    run of a similar design.
- **Nix builds run outside the queue.** A `nix develop` that has to compile tools runs in the Nix daemon, not in your
  job; the daemon is capped at 2 builds × 4 cores. On the reference installation, tool installation is the maintainer's job.
- **Never edit a running bash script in place.** Bash reads scripts incrementally, so editing one mid-run corrupts
  the run. Write a new file and `mv` it over the old one.
- **LibreLane runs under `nix develop` with many child processes.** If you must stop one, signal its process group
  (`kill -TERM -- -PGID`), not single processes.
- **For AI agents.**
  - `pkill -f` or `pgrep -f` patterns that also match your own command line kill your own shell. Look up the process
    IDs first, then signal them by number.
  - A deletion through a shell variable (`rm -rf $DIR/...`) is blocked by the safety check; write `"${DIR:?}"`.
  - Never send a simulator's or tool's stderr to `/dev/null`: it hides compile errors.
- **Ask before decisions.** Discuss design choices, rule choices and anything destructive with the person you work
  for first.

## 1. Tools and paths

These are the default versions of the reference installation (since 2026-10-24, validated on the reference designs
in `validation/`), with its paths: elsewhere, substitute your own. `ANNOUNCEMENTS.md` says when they change.

| what | where / version | how to call |
|---|---|---|
| LibreLane (successor of OpenLane 2) | 3.0.16, `/media/hardware_design_tools/librelane` (→ `librelane-3.0.16`), Nix flake: OpenROAD `dcf3613`, OpenSTA 2.7.0 (`857316f`), Yosys 0.62, KLayout 0.30.7, Magic 8.3.623 | `nix --extra-experimental-features "nix-command flakes" develop --accept-flake-config /media/hardware_design_tools/librelane -c python3 -m librelane --pdk-root /media/pdk/sky130_8afc834 --pdk sky130A --manual-pdk --run-tag TAG --overwrite [--to OpenROAD.STAPostPNR] config.yaml` |
| PDK for LibreLane | open_pdks `8afc8346a57fe1ab7934ba5a6056ea8b43078e71` (the version LibreLane 3.0.16 is validated with), `PDK_ROOT=/media/pdk/sky130_8afc834` (sky130A, sky130B) | |
| OpenSTA | inside the LibreLane Nix shell | `nix ... develop ... /media/hardware_design_tools/librelane -c sta -no_splash -exit script.tcl` |
| Icarus Verilog, Yosys, Verilator | OSS CAD Suite 2026-10-24, `/media/hardware_design_tools/oss-cad-suite` (→ `oss-cad-suite-2026-10-24`): Icarus 14.0 devel s20260301-664, Yosys 0.70+219, Verilator 5.053 devel | add its `bin/` to `PATH`; before using its Yosys on its own, read section 4 (it can hang) |
| Nix | `/nix/var/nix/profiles/default` | `source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh` |
| fixed SRAM22 views | `/media/pdk/sram22_sky130_fixed-de0a9a7/` (section 9.1) | |
| other PDKs | `/media/pdk`: gf180mcuA–D, ihp-sg13g2, asap7, nangate45 | |
| OpenROAD-flow-scripts (ASAP7) | see the ASAP7 notes | |
| Icarus models with SDF paths for other PDKs | `/media/pdk/icarus_sdf_models/` | see section 9.3 before trusting them |
| reference tools | `tools/` in this repository (section 2) | |
| shared job queue | `/media/amir/.jobq` (guide for agents: `AGENTS.md`) | `jobq`, section 0 |

**Previous versions, kept for reproducing earlier numbers** (do not start new work with them):

| what | where / version |
|---|---|
| OpenLane 2 | 2.3.10, `/media/hardware_design_tools/openlane2` (`a7b0e6d`): OpenROAD `edf00dff`, OpenSTA `b5f3a02` ("2.6.0"), Yosys 0.46; `python3 -m openlane` |
| PDK for OpenLane 2 | `/media/pdk/sky130A`, `sky130B` (open_pdks `c6d73a35`, volare) |
| OSS CAD Suite | 2024-08-07, `/media/hardware_design_tools/oss-cad-suite-2024-08-07` (Icarus 13.0 devel s20221226-533, Yosys 0.44+1) |

- **Pin your versions in your scripts.** The generic paths (`/media/hardware_design_tools/oss-cad-suite`,
  `/media/hardware_design_tools/librelane`, `/media/pdk/sky130_8afc834`) follow the defaults and change with an
  announcement. A project that must keep its versions (for example during a paper) names the dated or versioned
  directory (`oss-cad-suite-2026-10-24`, `librelane-3.0.16`), and its scripts check `iverilog -V` and the PDK's
  `$PDK_ROOT/sky130A/SOURCES` against the pinned build and warn or stop on a mismatch (which also catches a mix of
  OpenLane 2 with the new PDK).
  - **Read the versions from stdout only.** When several jobs start `nix develop` at the same moment, Nix can print
    `error (ignored): SQLite database '...eval-cache-v6/....sqlite' is busy` or `waiting for another Nix process to
    finish fetching input ...` on stderr; the commands still run correctly. A check that reads the merged output
    (`2>&1`) line by line takes those lines for the versions and stops (3 of 6 jobs that started together, 2026-12-04).
    Parse stdout, and keep stderr in a log file, not in `/dev/null`.
  - **Under `set -o pipefail`, `v=$(cmd 2>&1 | head -n 1)` can fail without a message:** `head` exits after one
    line, `cmd` gets SIGPIPE on its next write, and the assignment takes the pipeline's status (`iverilog -V` did).
    `sed -n 1p` reads to the end and is safe.
- **Submit jobs from a clean shell.** The job queue hands the submitting shell's environment to the job. After a
  shell had sourced the OSS CAD Suite's environment script, a job submitted from it ended within 30 s: in all 13 of
  its synthesis runs LibreLane's Python in the Nix shell stopped with `ModuleNotFoundError: No module named
  'encodings'` (2026-12-23, reported by a project; the mechanism was not traced). Call the suite's programs by their full path instead of
  sourcing its environment. A wrapper that starts one Python from another Python's shell should unset `PYTHONPATH`
  and `PYTHONHOME` first, as `tools/cf_precheck.sh` does.
Folders that were moved keep absolute symlinks to old locations, and old scripts may still name a home-directory
workspace that no longer exists. Check links with `find -xtype l` and grep for the old
path: a broken link to a liberty file makes a macro silently disappear from the power analysis.

**1.1 Moving from OpenLane 2 to LibreLane.** What changed, with the section that has the rule:
- **Never combine OpenLane 2 with the new PDK.** Hardening works, but OpenLane 2's OpenSTA (`b5f3a02`) crashes
  (segmentation fault) in the SRAM22-conditioned power analysis on SPEF extracted with the new PDK, every time. Use
  OpenLane 2 only with `/media/pdk/sky130A`, and LibreLane with `/media/pdk/sky130_8afc834`.
- **The new PDK root has only `sky130_fd_sc_hd`** (and `hvl`); `hdll`, `hs`, `ms`, `ls` and `lp` exist only in the old
  `/media/pdk/sky130A` (9.4).
- **Renamed variables.** The old names still work as deprecated aliases, with a warning in the run's `warning.log`:
  read the warnings of your first run and rename. Examples: `FP_PDN_*` → `PDN_*`, `DECAP_CELL` → `DECAP_CELLS`,
  `PL_TIME_DRIVEN` → `PL_TIMING_DRIVEN`, `FP_WELLTAP_CELL` → `WELLTAP_CELL`. Variables new in LibreLane
  (`DRT_ANTENNA_REPAIR_ITERS`, `CTS_APPLY_NDR`) are unknown to OpenLane 2.
- **Changed defaults:** a second antenna repair after detailed routing (`DRT_ANTENNA_REPAIR_ITERS: 3`; 5.1), a clock
  non-default routing rule (`CTS_APPLY_NDR: half`; 5.1), timing-driven placement off (`PL_TIMING_DRIVEN: false`).
  Turning timing-driven placement on made OpenROAD `dcf3613` crash (segmentation fault in
  `rsz::Rebuffer::fullyRebuffer`) in global placement on one design, on 2026-10-27 while a core of the machine was faulty (section
  0), with the crash site typical of that core: probably not a tool bug; not retried since.
- **The numbers move.** On the reference design (validation, 2026-10-24): 14 % more cells and 32 % more cell area, a
  larger root clock tree (10 instead of 4 buffers), dynamic power +25 %, total power +0.9 % (an SRAM-leakage-dominated
  design); SDF errors, SPEF misses and timing stay clean.
  - The extra cells do not come from synthesis (Yosys 0.62 and 0.46 give 431 and 434 cells) but from OpenROAD
    `dcf3613`'s design repair after placement. **It no longer sizes cells down.** The PDK's synthesis exclusion list
    (`no_synth.cells`) keeps Yosys off every drive-1 logic cell by design: since 2021 it applies to synthesis only,
    and the optimiser was meant to size the cells afterwards. OpenLane 2's OpenROAD resized every net driver to a
    target slew in `repair_design`, which brought most cells down to drive 1 (509 instances here, 7 159 in a
    34 000-cell core); `dcf3613` resizes only drivers with a violation (its own sizing round runs only with
    `-pre_placement`, which LibreLane does not use), so the netlist keeps drive 2 throughout. **It also buffers with
    delay cells:** ports and repaired nets get `clkdlybuf4s25_1` (10 µm², twice a `buf_2`), because its buffer choice
    ignores the intrinsic delay of delay cells. Both are open upstream (OpenROAD #10622, LibreLane #944). The antenna
    repair after routing adds diodes (102 instead of 55; 5.1).
  - The extra dynamic power (+22 nW) splits into the larger root clock tree (+9 nW after the root-clock correction),
    more delay cells (+7.5 nW), logic at drive strength 2 (+7 nW) and the port buffers (+1 nW); the diodes add
    nothing measurable. Port buffers (`DESIGN_REPAIR_BUFFER_INPUT_PORTS`, `_OUTPUT_PORTS`) count in the measured
    power, in proportion to how often the ports toggle.
  - **On a logic-dominated core the total moves by tens of per cent.** A flat 34 000-cell core without macros (same
    RTL, SDC, utilisation and test set, decap-free, root-clock correction on both): energy per inference +20 % at tt
    (static +7 %, dynamic +34 %) and +40 % at `ss_n40C_1v28` (static +79 %, 5.7); cells +10 %, repair buffers 1 460 →
    4 636 (1 384 of them `clkdlybuf4s25_1` on internal nets), glitch factor 1.30 → 1.41. Synthesis buffering is off in
    both (`SYNTH_ABC_BUFFERING: false`): the buffers come from `repair_design` alone (OpenLane 2 resized 7 159 cells and
    used fewer, larger buffers; LibreLane resized 138 and inserted 4 605). The clock tree's dynamic power rose 39 %;
    the CTS defaults changed too (sink clustering 25 sinks / 50 µm in OpenLane 2, LibreLane's own defaults now;
    `CTS_APPLY_NDR: half`).
  - **Delay cells as fanout buffers slow the slews.** On two decoder cores with high-fanout nets (ROM column outputs, a
    row register; 56 000 and 96 000 cells; LibreLane defaults with port buffers, before remedy B, against OpenLane 2
    with 0.5 ns hold margins) power rose 8.9 % and 8.3 %, although the hold delay cells fell from 0.61 to 0.06 µW: the
    logic toggled about as often (+3 to +4 %) but drew 31 % and 21 % more (internal power +34 to +43 %), the gated
    clock tree 35 % and 26 % more, and the root clock tree had 30 instead of 4 buffers (0.26 against 0.05 µW after the
    correction). Post-route slew violations rose from 66 to 1 566 at nominal tt (1 055 to 14 373 at the worst corner)
    and from 36 to 1 905 (1 916 to 37 441). 3 287 of the first core's 4 381 delay cells are fanout buffers, and they
    drive most of the violating nets (140 of the 188 violating driver pins at tt), with input slews up to 1.40 ns
    against the 0.75 ns limit. LibreLane only warns about slew violations (`warning.log`); compare
    `design__max_slew_violation__count__corner:nom_tt_025C_1v80` with the previous flow (10). **Remedy B does not
    remove it:** on both decoders (no port buffers) it replaced the 3 287 and 5 637 delay-cell fanout buffers one for
    one by `buf_1`, and the slew violations at nominal tt doubled (1 566 → 3 209, 1 905 → 6 166; worst corner 14 373 →
    12 964, 37 441 → 33 548). OpenROAD `dcf3613` builds its fanout trees from one small buffer and does not size them
    afterwards; B only changes which cell that is. The power of those layouts was not measured.
    `RUN_POST_GRT_DESIGN_REPAIR: true` (2 min) cut them on the first decoder from 3 296 to 1 039 at nominal tt (12 934
    → 10 161 at the worst corner): it found 704 slew violations on the global routes, resized 675 instances and added
    82 buffers, and 2 884 of the 3 287 `buf_1` stayed; still far above OpenLane 2's 66. Its power is not measured yet. On the 34 000-cell
    adder-tree core B replaced the 1 356 delay-cell fanout buffers the same way, and the slew violations stayed
    (12 820 without B, 12 660 with B at the worst corner; 2 695 and 2 632 at nominal tt, about 1 930 of the latter on
    full-adder pins of long adder-tree nets, up to 2.6 ns, which `repair_design` had fixed on the placement estimate).
  - Never mix versions within one set of compared numbers, not even approximately; re-measure the baseline with the
    new versions.
  - Remedies: (B) `EXTRA_EXCLUDED_CELLS: ["sky130_fd_sc_hd__clkdlybuf4s*"]` keeps the delay cells out of synthesis
    and repair (the workaround given upstream; hold repair keeps `dlygate*`): **a rule since 2026-10-30** (5.1). (A),
    **a rule since 2026-11-22** (5.1): a `SYNTH_EXCLUDED_CELL_FILE` without the drive-1 logic cells
    (`tools/sky130_hd_no_synth_drive1.cells`: the PDK list minus its 91 drive-1 entries of the `a*`, `o*`, `and*`,
    `or*`, `nand*`, `nor*`, `xor2`, `xnor2`, `inv`, `maj3`, `mux2i`, `fah*`, `ha` and `df*` cells) lets Yosys map to
    drive 1 and the repair size up only where needed. On LibreLane's 289-cell `spm` example
    (all runs DRC-clean and timing-clean): B −2 % cell area; A −9 % cell area and −9 % estimated power, but twice the
    hold delay cells (33 → 63); A and B −12 % area. On a 34 000-cell core, A gave a drive-1 netlist that the repair
    kept (it resized 423 cells, up where needed: `dfxtp_1` 3 466, `dfxtp_2` 167), with a few more slew violations
    (1 657 against 1 406) and as many buffers as before (4 416, of them 1 457 delay cells). B with A replaces the
    delay cells by `clkbuf_4` (2 318, as data buffers before CTS) and `buf_1` (1 456) but not their number (4 923
    against 4 416). **Measured on that core** (100 samples with SDF, decap-free, root-clock correction, port buffers
    on in all three): energy per inference 494 nJ without a remedy, 455 nJ with A (−8 %) and 453 nJ with A and B at
    tt; 129, 105 (−19 %) and 105 nJ at `ss_n40C_1v28`, where the static energy halves (12.4 → 6.1 nJ). B alone,
    measured later on all 2 264 samples (zero-delay times the glitch factor of 100 SDF samples): −2.4 % at tt and
    −3.5 % at `ss_n40C_1v28` (491 → 479 nJ, 127.6 → 123.2 nJ), with A −8.0 % and −18.7 %, with A and B −8.3 % and
    −18.6 %: nearly all of the gain is A's. The cost: with
    drive-1 cells the core no longer routed at 40 % (detailed routing stalled at 89 000 violations where the drive-2
    netlist converged at the same placed utilisation) and was accepted at 30 %: core area +24 %, wire length +15 %, 1
    300 more buffers, all included in the energies above. Without the clock routing rule (`CTS_APPLY_NDR: none`) the
    violations at 40 % fell to a third, but routing still did not converge (5.1). **On a 233 000-cell decoder**
    (2 × 128 neurons and a ROM; LibreLane defaults with B), drive-1 cells instantiated by hand (neuron datapaths
    mapped by ABC onto a drive-1-only liberty and proven equal to the RTL, ROM columns of drive-1 NOR/NAND cells) cut
    the power over three test sessions from 7.725 to 6.643 µW (−14.0 % at tt, SDF activity, decap-free, root-clock
    correction): leakage 1.06 → 0.74 µW, cell area 2.28 → 1.92 mm², still routed at 30 % with the first hold margin.
    Its hold delay cells drew more (0.52 → 0.83 µW on one session; see 6.1 for where they went). **On the reference
    set** (`validation/`, 2026-11-22, B in every run), A lowered the power of all three sky130 designs: the SRAM22
    probe −0.2 % (the macro's leakage dominates), the latch core −3.7 % and the adder-tree core −2.6 %. Cell area fell
    14.7, 2.9 and 5.1 %. At a set utilisation the core shrinks with the synthesised area (−1.4, −11.6 and −7.0 %), so
    a wire-dominated core gets more congested. The latch core's global-routing overflow tripled (3 735 → 11 755), one
    clock net was detoured, and hold failed by 2.9 ns after routing (5.3). The ladder's hold retries ended at a 0.4 ns
    margin with 2 664 hold buffers instead of 700, which draw 0.054 µW of its 0.605 µW. Set B with a list in the
    configuration file, not with `--override-config` (the quotes reach Tcl and stop the flow). Harden every compared
    design with the same settings, and re-measure baselines from before 2026-11-22 with A.
- **The routable utilisation can drop.** A flat 28 000-cell adder-tree core that routed at 40 % with OpenLane 2
  (global-routing overflow 10 506, detailed routing converged in 14 iterations) had 3.3× the overflow with LibreLane
  and never converged at 40 % (violations rising to 200 000); it routed at 30 %. Later the same core, synthesised
  again from regenerated RTL (a netlist that differed only slightly), had half that overflow (18 952 against 34 488)
  and routed at 40 % in 13 iterations. Routability is very sensitive to small netlist changes: one failed utilisation
  is not a property of the design. Harden every design again with the ladder of 5.3.
- **Kept parametrised modules stop LibreLane after synthesis** (section 4).
- **Fixed in LibreLane:** the timing derating (6.1); OpenSTA 2.7 reads SPEF with escaped names (5.4) and stores
  activities as densities (8.1).

**1.2 LibreLane 3.1.1: installed as a trial, not the default** (owner's decision, 2026-12-30; next look at the April
2027 update). It is at `/media/hardware_design_tools/librelane-3.1.1` with the PDK it pins,
`/media/pdk/sky130_1851992` (open_pdks `1851992`; OpenROAD 26Q4 plus 21 picked commits, OpenSTA `e983e15`, Yosys
0.72). Do not take numbers from it. Why 3.0.16 stays, from a review of its source and upstream history and from
2-minute runs of the SRAM22 probe (no large design was hardened with it):
- **Still present:** the global router dropping the clock NDR and the clock-net detours (5.1, 5.3; the two fixes
  for OpenROAD #11653, PRs #11963 and #12039, are not in its OpenROAD); the design repair that sizes nothing down
  (1.1; a new opt-in `DESIGN_REPAIR_PRE_PLACEMENT` was not tried); the CTS delay buffers on a free clock (3); the
  over-counted gated-clock activity in OpenSTA (8.1; PR #425 is not in); `timing__setup_r2r__ws` (6.2); the
  pre-placement metrics of LibreLane #1040 (6.2).
- **Fixed in the code, not yet confirmed by a run:** CTS leaving a clock gate without its clock (9.2; PR #9864 is
  in); the ties broken by heap address (11; all five fixes are in); the two antenna-repair issues #1070 and #1071;
  the macro SPEF of #1075. The Yosys hang of section 4 is fixed in LibreLane's Yosys, not in the OSS CAD Suite's.
- **Worse:** a step's log is written in 128 kB blocks (Python 3.14) instead of 8 kB. No stored routing log is that
  long, so a watchdog that reads the step log sees no violation count before routing ends (5.3).
- **New: `RUN_ANTENNA_REPAIR: false` no longer switches off the antenna repair after global routing** (the flow
  gates a step name it no longer has). On the probe the step ran and inserted 21 jumpers.
  `GRT_ANTENNA_REPAIR_ITERS: 0` switches it off.
- **An unchanged configuration gives other results**, seen in the probe's resolved configuration:
  `SYNTH_STRATEGY` is `DELAY 4` instead of `AREA 0`, `SYNTH_MUL_BOOTH` and the new `SYNTH_ARITH_TREE` are on; the
  PDK's place-and-route exclusion list holds only `lpflow_*` and `probe*`, so 15 cells that 3.0.16 excluded are
  legal again in synthesis and in repair (130 and 44 excluded cells instead of 145 and 59);
  `SIGNAL_WIRE_RC_LAYERS` is `met2`; `CTS_CLK_BUFFERS` is `clkbuf_*`; the detailed router's seed changed; every
  OpenROAD step gets a thread count, and the `openroad -python` steps, which get none, use every core;
  `TIMING_VIOLATION_CORNERS` is `*`. `DRT_THREADS` is deprecated for `OPENROAD_THREADS`.
- **What the validation flow does on it since 2026-12-30** (owner's decisions): `GRT_ANTENNA_REPAIR_ITERS: 0`;
  our synthesis settings (`AREA 0`, no Booth, no arithmetic trees; environment variables of
  `validation/flow/sky130_harden.sh` select 3.1's own); `PNR_EXCLUDED_CELL_FILE:
  tools/sky130_hd_pnr_excluded_8afc834.cells`, the list of the earlier PDK, which makes the excluded sets equal
  again (145 and 59, compared from what the tools were handed); the other new defaults as they come. The same
  scripts give byte-identical layouts on 3.0.16 as before.
- **The probe with equal settings:** 629 cells against 587, 17 hold buffers against 9, hold +0.087 against
  +0.117 ns, 2.4436 against 2.4417 µW. With 3.1's own synthesis defaults: 740 cells and 2.4495 µW. Even with
  equal settings the synthesis differs (its `AREA 0` script now retimes; 373 tap cells instead of 511).

## 2. Reference tools

`tools/` in this repository holds maintained copies of the tools these notes refer to; `tools/README.md` lists
them. Copy them into your project and record the `flow_notes` commit you copied from (copies drift: two copies of
the toggle counter already differed). `tools/reference_flow/` is the complete flow of the most
thoroughly verified design measured with these notes (hardening, sign-off, gate-level simulation, power, one-session
measurement; it reproduces the same power to the last digit). It is a reference implementation to read and adapt,
**not runnable as copied**: it expects that design's environment script (paths, thread count, no CPU pinning under
a job queue), SDC, testbench, macro views and submission parser, and its names come from that design. It runs on the
default versions (LibreLane 3.0.16), fails a measurement on any SDF annotation error or lost activity
(`check_annotation.py`, 8.1) and records OpenSTA's group totals. Its configuration template keeps choices of that
design that differ from 5.1 and 6.2: 0.5 ns hold margins, port buffers and input-port diodes, the PDK's synthesis
cell list without remedies A and B (1.1), and sign-off at the typical corner only. Running several
sessions in one queue job, declare the memory of all their Icarus compilations together.

## 3. RTL rules for a design you want to measure

- **Gate clocks with the library integrated clock gate, instantiated directly.** Use `sky130_fd_sc_hd__dlclkp_*`,
  behind a define for synthesis, with a behavioural model for RTL simulation.
  - A clock gated with ordinary logic glitches.
  - The root-clock correction recognises clock gates by cell name: `tools/root_clock_correction.py` knows `dlclkp`
    and `sdlclkp`; `tools/root_clock_correction_multipdk.py` also the other PDKs' clock gates.
  - A gate inside a wrapper module gets an escaped name (`\u_x_icg.u_icg`) that Icarus cannot annotate unless you
    rename (section 5.4); a wrapper of this kind caused the only SDF errors of an otherwise clean SoC.
- **Build the tree of a very-high-fanout select net in the RTL.** OpenROAD's design repair buffers such a net as a
  chain, not a tree. A register that selected 256:1 multiplexers got `buf_12` cells in series, each driving 50–65
  loads and the next buffer: about 20 in a row on the worst path, 0.6–0.75 ns each at ss, so the path took 16.3 ns
  at tt and 31.8 ns at ss and missed a 25 ns clock by 4.2 ns (`RSZ-0038 Inserted 1566 buffers in 158 nets`).
  Replicate the register per group of loads, or decode once and distribute. Look for `load_slew*` cells in series in
  the worst setup path.
- **Mind the clock-gate fan-out.** An ICG driving about 80 spread-out sinks got no leaf buffers from CTS: 1.4–2 ns slew
  and hold failures. Group about 300 or more sinks per gate. An ICG driving an SRAM22 clock pin directly gave 1.5–2 ns
  slew against a 0.35 ns limit (section 9.1). In another design one `dlclkp_1` drove 40 flip-flops with no buffer
  at all: 2.8 ns slew on their clock pins at `max_ss`, reported as a violation while timing was met at nine
  corners.
- **Expect skew across the gate boundary.** OpenROAD CTS builds a separate tree per gated net, which gives large
  skew between gated and ungated domains; `-balance_levels` equalises buffer counts, not delays (OpenROAD issue
  #4185). Check hold on paths that cross a gate. LibreLane can also infer ICGs in Yosys (`SYNTH_CLOCKGATE_*`), but
  direct instantiation keeps the names and the control.
  - **Keep two registers that feed each other directly under one gate when the function allows it.** In a
    102 000-cell design, the first attempt (0.3 ns hold margin) failed hold by 0.077 ns at `max_ff`, and all 8
    violations were the bits of one register pair whose two `dlclkp_1` gates open on the same edge. The capture
    gate drove a long wire to the first buffer of its tree (0.121 pF, slew 0.91 ns), so its clock arrived
    0.87 ns after the launch clock. The attempt with a 0.4 ns margin passed.
- **Many small flip-flop gates in several levels on a large die are the hardest case for hold.** A decoder with
  196 000 cells after synthesis on a 10.6 mm² die had 1 388 clock gates in three levels (10, 1 266 and 112; earlier
  versions of these notes said two) for 53 497 clock pins, about 39 sinks per gate. It failed hold in all three attempts, with the hold margin after global routing at 0.3, 0.4 and 0.5 ns
  (worst −0.50, −0.08 and −0.52 ns at `max_ff`; 454, 2 and 52 violations).
  - Every violation was captured behind a second-level gate, in one of two identical banks.
  - Gate clock pins saw slews of 2.3 to 3.5 ns at ff, and CTS balanced the latencies with long chains of delay
    buffers.
  - On the worst family the skew from launch to capture grew from +0.27 ns after CTS to +0.55 ns after global
    routing and +1.03 ns after detailed routing (tt). The identical other bank ended at +0.48 ns and met hold.
  - The layout kept LibreLane's clock NDR and did not fix its gates. The global router dropped the NDR on six
    row clocks (`GRT-0273`: one in the global routing, five in the two repairs after it). Each attempt took 7 to
    8 h.
  - **The flow-side remedies were tried on it on 2027-01-01**, one run each. Every run resumed at CTS from the
    failed run's own placement, so netlist and placement are the failed run's. The runs routed with 4 threads
    where the failed run had 8.
    - **The control** is the failed configuration itself, resumed the same way. It repeated the failed run: hold
      −0.497 ns with 455 violations against −0.496 ns and 454, the same 323 delay buffers, the same six
      `GRT-0273` nets, the same stalled hold repair after global routing (152 hold buffers, `RSZ-0064`), and 44
      detailed-routing iterations against 43. So the resume and the thread count explain nothing of what
      follows, and from one placement this flow repeats a hold slack to about 0.001 ns.
    - `CTS_APPLY_NDR: none` with the gates fixed before CTS (5.1, 9.2), two changes together: no `GRT-0273`;
      the hold repair after global routing no longer stalled (10 156 hold buffers and no `RSZ-0064`); global
      routing with its two repairs took 65 min instead of the control's 281; detailed routing converged in 14
      iterations instead of 44, in 3.6 h of processor time instead of 12.7 h; the run took 163 min from CTS
      instead of 549. Hold still failed, by 0.089 ns at `max_ff`, with 20 violations instead of 455.
    - the same with `clock_tree_synthesis -no_insertion_delay`, that is, without latency balancing (see the
      delay-buffer item below): **accepted**, with hold at +0.078 ns over nine corners, no delay buffer where the
      run above has 289, 273 598 cells against 275 176 (control: 276 399), in 141 min.
    - the first remedy run with `CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_4` (5.1; 2027-01-02): **hold failed
      harder**, by 0.609 ns with 753 violations spread over all nine corners, against 0.089 ns and 20. The hold
      repair after global routing stalled again, and the layout has 279 409 cells against 275 176.
      - The setting changed 9 917 `clkbuf_16` into `clkbuf_4`: the roots of the 1 399 clock nets, the 8 218
        last-level buffers that drive the flip-flops, and the delay buffers, which grew from 289 to 395.
      - The failure is in the delay buffers. On the worst path the capture clock passes a chain of eight
        `clkbuf_4` delay buffers, three of them on long wires (0.73 to 0.96 ns slew, 0.67 to 0.81 ns each), and
        the launch clock passes three: 2.85 ns of skew. With seven `clkbuf_16` delay buffers the same endpoint
        passed by 0.69 ns in the run above (`max_tt`).
      - The power side, as an upper bound only (OpenSTA with all data still, so every clock gate open and the
        clock always running at 5 MHz; the design itself is measured in µW): the clock network draws 14.3
        instead of 21.6 mW. Nearly all of the difference is internal power of the tree buffers behind
        the gates (3.1 instead of 9.4 mW). The same figure for the run without latency balancing is 21.2 mW.
        The part on the free clock is 0.102 mW in the run above, 0.054 mW with the smaller buffer and 0.033 mW
        without balancing.
      - So the small buffer saves most where many small gated trees exist, and its weak delay buffers are what
        broke hold here. The combination, small buffers without latency balancing, was queued when this was
        written.
    - The limits: this is one design and one placement, and the first remedy run changes two settings together.
      The hold slack of this design is also sensitive to small changes: its three original attempts, which
      differ only in the hold margin, ended between −0.08 and −0.52 ns. And on the latch core of the reference
      set the same CTS switch made hold worse (delay-buffer item below). Try it per design; do not expect it.
  - **Three changes in the RTL each gave an accepted layout** (later designs of the same family, checked on
    2026-12-31; one layout each, and none is a clean test of one change):
    - six `dlygate4sd3_1` per bit on the two kinds of failing paths (128 chains, 768 cells, behind the synthesis
      define): accepted at the first attempt with the same 0.3 ns margin, worst hold +0.12 ns over nine corners,
      every path behind a chain above +0.28 ns. The 768 cells draw 0.05 µW. The slew repair turned 61 of them
      into buffers, and each chain kept at least five;
      a later design of another team placed 6 146 such cells; the flow turned 201 of them into buffers and
      still added 16 255 hold cells of its own (6.6 % of the layout's cells);
    - five clock gates per row of 80 flip-flops instead of one (960 row gates of 16 flip-flops), hardened with
      the gates fixed before CTS (9.2): accepted, +0.07 ns at ff. The 960 gates draw 0.01 µW, because their
      clocks stop after the load. That circuit also had fewer neuron gates, and its runs cannot separate the
      finer gates from the fixed ones;
    - the parameters written several at a time through a short shift register: 641 gates in two levels (10 on
      the root) instead of 1 388 in three, plus 5 470 delay cells in the RTL on paths between gated trees:
      accepted at the second attempt (0.4 ns).
  - **The failure was not a property of the Verilog alone.** The same hand-written Verilog with sparser weights
    (8 283 fewer cells after synthesis) failed at 0.3 ns by 0.70 ns and was accepted at 0.4 ns. With the spread
    of the three attempts above, one attempt per variant proves little.
  - **Levels of gates can be harmless when the first level is large.** A design with five first-level gates, one
    of them in front of 780 per-neuron gates, was accepted at the first attempt with 1 535 hold cells (1.3 % of
    its cells, 0.02 µW).

  Prefer fewer, larger gates (the fan-out rule above). With many small ones, run `tools/check_clock_nets.py` on the
  run: it flagged slow clock pins (clock-gate inputs or register clocks, 1.1–1.4 ns at tt) after global routing in
  all three attempts, 2.3 to 3.2 h before each attempt ended. Then read the clock side of the worst hold paths (5.3).
- **One small clock gate per register: it saved clock power, cost routing, and failed hold behind the gates.**
  Measured on a 32-bit RISC-V core of about 12 000 routed cells whose register file has one `dlclkp_1` per
  register (31 gates of 32 flip-flops, 568 flip-flops on the free clock; 2026-12-23).
  - It routes only without the clock NDR. With LibreLane's default NDR the global router dropped the rule on 51
    clock nets (`GRT-0273`; 18 with other synthesis settings), and detailed routing was still at 5 393 and 319
    violations when a 2-hour limit stopped it. With `CTS_APPLY_NDR: none` there was no `GRT-0273`, and routing
    reached zero in 22 iterations (accepted in 50 min). This is the rule of 5.1, now also on a flip-flop design.
    The same core without the gates gave the same netlist and the same power with and without the NDR (5 629.8
    and 5 629.9 µW), so the setting does not bias a comparison.
  - The small gates did not multiply the clock buffers: 269 against 258 without gates. The clock-tree power fell
    from 1 269 to 656 µW. The price was routing: 22 iterations against 12 with one gate in front of the whole
    core, and 10 % more wire than the ungated core although it has a third fewer cells.
  - **Hold fails behind such gates by construction.** The write data come from flip-flops on the free clock, and
    the clock of a gated flip-flop passes its gate and a small tree of its own, so it arrives later. Three
    layouts: +0.057 ns (met, 40 ns clock); −0.116 ns at `max_ff` after detailed routing on a variant with more
    pins (launch clock at 1.08 ns, capture clock at 1.58 ns, one leaf net grown to 0.398 pF); −0.215 ns at
    `max_ff` with the tapeout set's defaults (12.1), where all 65 failing paths ended at a gated flip-flop and
    the gate itself was the slow element (0.65 ns output slew into 0.087 pF).
  - `tools/check_clock_nets.py` did not warn on the failing measurement run: nothing was over its limits at the
    three checks after CTS, and the heavy leaf nets (0.30 to 0.40 pF) appear only at sign-off. This failure
    shows after detailed routing.
  - **An RTL remedy that worked: write the register file at the falling clock edge** (the gates on an inverted
    clock), so that launch and capture are half a cycle apart. Hold was met at the first attempt in both tool
    sets with the default margins, at the same energy (122.5 against 122.6 pJ per cycle). The rising-edge
    version met hold in the tapeout set only with the shuttle template's larger margins, which cost 890 hold
    cells (20 269 cells in all, against 11 692). The price of the falling edge is half a cycle on the path into
    the register file.
- **With a clock gate in a design, CTS delays the free clock with large buffers, and they run all the time.**
  OpenROAD's CTS treats a clock gate as a sink with an insertion delay and balances the registers left on the
  free clock against the tree behind the gate (`CTS-0033 Balancing latency`, `CTS-0036 inserted N delay buffers`).
  The buffers are `clkbuf_16` in a chain, named `delaybuf_N_clk`, each driving only the next.
  - Measured (2026-12-24, LibreLane 3.0.16, settings of 5.1) on a core behind one `dlclkp_1` (626 flip-flops
    behind it, about 20 on the free clock): CTS inserted 9 delay buffers. With the gate closed the design drew
    33.9 µW at 10 MHz, and each such buffer about 2 µW; the project attributes 20 µW, three fifths, to the chain.
    With a second gated block the chain grew to 14 cells.
  - `CTS_DELAY_BUFFER_DERATE_PCT: 0` did not remove them: the step still inserted 9, and the netlist was
    identical. OpenROAD stores `-delay_buffer_derate` and no CTS code reads it (its source, at the versions of
    LibreLane 3.0.16 and 3.1.1), so the variable cannot work. `clock_tree_synthesis -no_insertion_delay` switches
    the balancing off, but `cts.tcl` does not pass it on (3.1.1 neither). No fix is known here. (Version 6.32
    said that `cts.tcl` divides the variable in integer arithmetic. That was wrong: LibreLane writes 50 as
    `50.0`, and OpenROAD receives 0.5.)
  - LibreLane 2.4.6 (12.1) does not balance: the clock reached the free registers after 0.29 ns and those
    behind the gate after 1.59 ns, and the hold repair bridged the difference with delay cells in the data
    paths, which switch only when data change.
  - If the idle power of a gated design matters, read the per-instance power of the `delaybuf_*` cells.
  - **How much it is on the reference set.** `tools/flow_added_power.py` sorts OpenSTA's per-instance power by
    what made each cell and, with the netlist, by where the cell sits on the clock network. On the stored
    layouts of 2026-11-22, in the power before the root-clock correction (8): 22 delay buffers draw 9.99 of
    22.37 µW on the latch core (45 %), 4 draw 3.95 of 12.75 µW on the SRAM22 probe (31 %), 3 draw 0.081 of
    0.543 µW on the adder-tree core (15 %). All but 0.005 µW of that is on the root clock, in front of the first
    clock gate (10 of the latch core's 22 delay buffers are there). The tree's own buffers draw 38 %, 46 % and
    27 %, also almost all on the root. On the latch core, two repeaters that the repair after CTS put on the
    root clock net draw another 10 % (2.27 µW; their instances are called `wire*`, so a table sorted by name
    misses them), and one dummy load on the root 1 %. The whole clock network is 95 %, 78 % and 46 % of the
    power.
  - **The root-clock correction hides them.** It removes the root clock's network outside the active window, and
    the delay buffers sit on that network. After the correction they are 2.7 %, 0.2 % and 1.6 % of the measured
    power (0.016 of 0.605, 0.006 of 2.44 and 0.006 of 0.374 µW), and the whole clock network 28 %, 1.4 % and
    22 %, mostly behind the gates. A chip whose clock runs all the time pays for the root in full.
  - **`-no_insertion_delay` removed them on the SRAM22 probe** (2026-12-30; the switch was passed through a
    private copy of `cts.tcl`, because LibreLane has no variable for it; the copy without the switch gave a
    byte-identical layout). No delay buffer, 8 clock buffers instead of 14, and 6.53 instead of 11.75 µW before
    the correction (−44 %). Hold was +0.127 against +0.117 ns at the worst of 9 corners, with 10 hold buffers
    against 9, and every check was met. Without the delay buffers CTS hung one large dummy load on the root
    (0.21 µW); with `-dont_use_dummy_load` as well it is gone: 6.27 µW (−47 %). After the
    correction the power moved from 2.4417 to 2.4323 µW (−0.4 %). This is one design of 600 cells with one macro
    and one clock gate. The latch core and the adder-tree core were in the queue when this was written; do not
    take the switch as a rule yet.
  - **On 25 more layouts** (decoders of one family by several designers, 18 000 to 285 000 cells, most of them
    with the clock stopped for more than 99 % of the time; `tools/flow_added_power.py --netlist` on one session
    each, 2026-12-31): before the root-clock correction the delay buffers on the root clock are 3.6 to 72.5 % of
    the power (median 59 %), the root's tree buffers 14 to 41 % (median 22 %) and the whole root network 23 to
    93 % (median 85 %). Every delay buffer is a `clkbuf_16`, the root buffer cell (5.1).
  - **After the correction they are still 0.7 to 11.9 % of the measured power** (median 4.4 %; 0.005 to
    1.14 µW), because many of them sit behind clock gates, where the correction does not reach. In these layouts
    the gated ones cost more than the root ones (median 0.24 against 0.12 µW).
  - **Levels of clock gates multiply them.** The seven designs with three levels of gates have 30 to 53 delay
    buffers on the root and 87 to 263 behind gates, 6.6 to 11.9 % of their measured power; their 8 to 14
    flip-flops on the free clock sit behind chains of 14 to 21 delay buffers. Many first-level gates add root
    chains as well (50 first-level gates, 53 root delay buffers). Fixing the gates before CTS does not change the
    counts. Of two designs with identical outputs, the one with two levels of gates (15 on the root, 666 behind
    them) has 85 delay buffers where the one with three levels has 254, and 0.28 µW of its 0.44 µW saving in the
    gated clock trees is delay buffers.
  - **Without latency balancing the result depends on the design** (`-no_insertion_delay`, long runs of
    2026-12-31 and 2027-01-01):
    - adder-tree core, with `-dont_use_dummy_load` as well: accepted at the first attempt like its baseline,
      0.543 to 0.450 µW before the correction (−17 %) and 0.3736 to 0.3606 µW measured (−3.5 %), hold +0.115
      against +0.118 ns, still no hold buffer. `-dont_use_dummy_load` alone: 0.537 µW before the correction and
      0.3675 µW measured (−1.6 %), with 440 fewer cells;
    - latch core: **hold failed by 2.1 to 3.1 ns in all seven attempts at 30 %** (margins 0.2 to 0.5 ns, with
      and without `-dont_use_dummy_load`), each time with the clock-net warning of `tools/check_clock_nets.py`
      before detailed routing. The cause is the detoured clock net of 5.3, not a new one: the worst paths are
      captured behind the same branch of one gated clock tree as in the baseline's failing first attempt (a
      repeater output with a 1.3 ns slew and 1.6 ns of wire delay behind it). The baseline escapes it at the
      0.4 ns margin; without balancing no attempt at 30 % did. Whether that is the switch or chance, seven
      attempts do not tell. At 20 % the variant met hold (+0.162 ns at the 0.3 ns margin);
    - the large decoder with three levels of gates above: accepted where the run with balancing failed hold.
    So the switch is an option to try on a flip-flop design with many gated trees, not a default.
  - **A smaller root buffer shrinks them too, without a changed script** (`CTS_ROOT_BUFFER`, 5.1): CTS takes the
    root buffer for its delay buffers. In the trial of 2026-11-22 on the adder-tree core, 3 `clkbuf_16` delay
    buffers at 0.081 µW became 13 `clkbuf_4` at 0.033 µW, and the buffers of the tree fell from 0.148 to
    0.063 µW: 0.543 to 0.411 µW before the correction (−24 %), where the corrected power fell by 6.7 %.
    On the latch core (2026-12-31, same three hold attempts and the same run time as its baseline): 22.41 to
    11.09 µW before the correction (−50 %) and 0.604 to 0.575 µW measured (−4.9 %). The 10 root delay buffers
    became 13 and fell from 10.0 to 3.8 µW, the root's tree buffers from 8.4 to 3.5 µW. Hold ended at +0.080
    against +0.090 ns, and the slew violations at `max_ss` rose from 10 515 to 12 214.
    On the large decoder with three levels of gates above it made hold fail harder (2027-01-02): its delay
    buffers are weaker too, and chains of them on long wires gave 2.85 ns of skew. It is a setting to try with
    a hold check of your own design, not a default.
  - **The two remedies add up on the SRAM22 probe** (all five layouts accepted at the first attempt; µW before
    the correction / measured): unchanged 11.77 / 2.4417; root buffer `clkbuf_4` 6.28 / 2.4267;
    `-no_insertion_delay` 6.56 / 2.4368; that with `-dont_use_dummy_load` 6.29 / 2.4323; all three together
    4.24 / 2.4249 (−64 % / −0.7 %), with 20 hold buffers instead of 9 and hold at +0.114 against +0.117 ns.
- **CTS also hangs dummy loads on the clock tree, and their number varies between layouts.** They are cells whose
  output drives nothing, added only to balance the tree: instances `clkloadN` (`clkbuf_4`, `clkbuf_8`,
  `bufinv_16`, a few inverters).
  - Measured (2026-12-30, LibreLane 3.0.16, settings of 5.1, 10 MHz) on four layouts of one 32-bit RISC-V core
    behind a clock gate: 47 to 115 dummy loads drawing 25.6 to 48.7 µW, which is 2 to 4 % of the core's power
    and 9 to 15 % of the clock tree's.
  - Two layouts that differ only in a multiplier option, with the same number of flip-flops, had 48 and 51 dummy
    loads drawing 25.6 and 44.9 µW (one against nine `bufinv_16`), while the buffers of the tree itself drew the
    same (241 µW). That is 1.9 of the 4.5 pJ per cycle by which the two layouts differ: one named source of the
    layout-to-layout spread of section 11.
  - `clock_tree_synthesis -dont_use_dummy_load` exists in the OpenROAD of LibreLane 3.0.16, and `cts.tcl` does not
    pass it (3.1.1 neither). On the SRAM22 probe (one dummy load) it changed nothing measurable; see the
    delay-buffer item above for the two switches together.
  - On the stored reference layouts the dummy loads are 1.0 % of the power before the root-clock correction:
    123 cells on the latch core (0.224 µW, 0.213 of it in one cell on the root clock) and 440 on the adder-tree
    core (0.0055 µW, all behind clock gates; 45 of them are `bufinv_16`). On the 25 layouts of the delay-buffer
    item they are 0.1 to 6.7 % before the correction and 0.1 to 4.8 % of the measured power (median 1.1 %); the
    highest share is a design without clock gates, with 185 dummy loads on its root clock.
  - A script that finds the clock tree by instance name (`clkbuf`, `delaybuf`) misses these cells: one such table
    was 25 to 49 µW short. Sort by cell type and by the clock net at pin `A`.
  - LibreLane 2.4.6 builds another tree (12.1): the same designs had 151 to 218 dummy loads and no delay buffers
    there, against 48 to 115 and 9 to 14 here (with different settings, so not a comparison of the tools). The
    clock tree of a layout from the tapeout set is not the one a measurement-set layout shows.
- **A clock gate does not quiet the logic in front of its registers.** One design scanned one value per clock
  cycle and gave every unit its own multiplier and adder. Its gates stopped the accumulators for zero terms, but
  the operands of all multipliers still changed in every scan cycle. It drew 27.5 µW with 92 000 cells on
  1.78 mm², and its power did not follow its input: 27.46 to 27.66 µW over sessions whose event counts differ by
  a factor of two. Its evaluation put 55 % of the power in that logic (one session, not checked again here).
  Hold the operands (operand isolation), or share the arithmetic.
- **Gate by phase, and write static words several at a time.** Two designs with identical outputs on every bin
  differ in their gating (their layouts differ in more: 22 against 20 % utilisation, fixed gates in one, narrower
  sums). One has a gate per phase of each block instead of a gate per block that runs whenever the block is busy,
  and collects static configuration words in a shift register and writes several at a time: 187 gates instead of
  1 481 for those words. Its clock trees behind the gates draw 0.63 instead of 1.06 µW, and the whole design 3.38
  instead of 4.06 µW (−17 %). The price was 7 354 more delay cells in the RTL between registers behind different
  gates (+0.11 µW).
  A third pair with identical outputs, both serial networks at 20 % utilisation: the register files that one
  pass writes take their clock from a gate that opens only in that pass, and a pass skips the units that will
  not send (next item). The gated clock trees draw 0.865 instead of 1.209 µW by its evaluators' split; the main
  clock tree pays 0.064 µW for 27 gates on it instead of 12.
- **In a serial network, skip the units that will not send.** One pass flags the units whose output will change,
  and the next pass jumps from flag to flag with a priority encoder. At identical outputs the clock cycles per
  bin fell from 149.7 to 127.4 (−14.9 %) for 208 flag flip-flops. With the gates per pass above and constants
  for shared configuration bits (below), the whole circuit draws 8.74 instead of 9.64 µW (−9.3 %) with 244 865
  instead of 256 872 cells. The switching energy per clock cycle did not fall: the saving is fewer cycles and
  smaller gated clock trees.
- **A shared decoder trades gates for buffers.** Eight neurons sharing one ROM row decoder saved about 50 000
  gates, but each shared line then drove about 32 inputs, and the design repair added 47 198 buffers; its
  designers measured 2.6 % less power (one session). Another design shared a decoder among 24 neurons and got
  4 617 buffers inside the decoders. See the fan-out tree rule above.
- **Design choices above the flow that paid** on that decoder family (circuits that stop their clock between
  bins; each comparison changes several things at once):
  - compute only changes, and pass a signal on only when it moved by a dead-band: 8.63 to 5.20 µW at the same
    score;
  - let a slow block step only when enough input events have arrived: the same score with 46 % less power;
  - fixed combinational layers behind registers that change once per bin, with no clock of their own: 0.47 µW
    for a whole design;
  - a serial engine saves cells, not power: 0.23 nJ per clock cycle, but 150 cycles per bin and 9.64 µW;
  - a later design has one serial engine for all layers of its network: one unit per clock cycle through one
    adder tree, the weights in gate tables, no accumulators, and a start only after enough input events. It has
    102 388 cells and 0.49 µW of leakage against 256 872 and 1.14 µW for the design above, and draws 7.37 µW
    (29.5 nJ per bin at 203 cycles per bin). The two compute different networks, so this is not a clean pair;
  - that design also wires the configuration bits that are equal in all of its configuration images instead of
    storing them (by its evaluators' count 710 of 1 600 and 1 563 of 2 112 bits; the gain alone was not
    measured). Another design made 5 968 of 16 304 configuration bits constants: 4 911 fewer flip-flops, and
    1.09 instead of 1.14 µW of leakage together with its other changes.
- **Mind the names that hierarchy creates.** `(* keep_hierarchy *)` modules and generate blocks become escaped names
  with dots and slashes in the routed netlist. That is allowed, but then you must use the renaming of section 5.4.
- **No unintended latches.** Check that the latch and flip-flop counts after synthesis equal what the RTL declares.
- **Large constant tables.** 230 kbit of weights as one flat `case` synthesised into a web of shared logic that did
  not route at 20 % or 30 % utilisation (5.5 of 6.8 m of wire). One module per output column with
  `(* keep_hierarchy *)` routes; then the names of section 5.4 follow.
- **A register behind a constant ROM.** Yosys folds the register into the ROM's read port only if nothing sits
  between them. With a range check or a multiplexer in between, it pushes the address register through the ROM
  instead, which duplicates a register of the full row width: 1024 extra flip-flops, 37 % more clocked cells.
- **Real-time designs that stop their clock** need a clock-request output (`clk_req`) and a testbench that stops the
  clock while it is low. Power then depends mostly on what is clocked, and how often. A configuration-ready signal
  means the word was accepted, not written: wait, with a bound, for `clk_req` to fall.

## 4. Synthesis

- Run synthesis alone first (`--to Yosys.Synthesis`). It takes minutes, and gives a cell count and area for sizing
  the floorplan.
- **Expect 1.25 to 1.5 times the cells after routing.** Over 12 layouts of one decoder family (26 000 to 218 000
  cells after synthesis, mostly at 20 % utilisation), the routed cells (taps, fill, decaps and diodes excluded) were
  25 to 52 % more than after synthesis, median 32 % for the ten at 20–22 %. A small design with many hold cells
  grows most (6.1). With a cap on routed cells, stay below about two thirds of it after synthesis. A design with
  336 000 cells after synthesis (650 000 instances with taps on 13.3 mm²) did not clear its global-routing overflow
  in 8 h. Another, with 244 865 cells in its final layout, passed global routing at 28 %, but the repairs after
  it route again each time and the attempt was stopped after 8.7 h; the same netlist at 20 % was accepted in
  311 min. Later layouts of the family (158 000 to 238 000 cells after synthesis) grew by 25 to 49 %. One met
  timing at all nine corners and still went from 238 423 to 341 257 cells: about 59 000 buffers for slow edges,
  fan-out and long wires, 18 100 clock-tree cells and 23 400 hold cells.
- **Take the tie cells out of the synthesis count first.** Synthesis writes one `conb_1` per tied-off input pin
  of a kept module. One design with 129 kept table modules had 125 327 cells after synthesis, 45 861 of them
  `conb_1` (45 823 in the top module). The design repair after global placement replaces them by one tie per
  real load (`RSZ-0042`: "Inserted 86 tie", "Inserted 175 tie"): 261 remain, and the accepted layout has
  102 388 cells, fewer than after synthesis. Without the ties the flow added 28 %, as above. The utilisation you
  declare counts the ties too: 30 % declared became 33.3 % in the layout.
- **For a small block that repeats hundreds of times, search the synthesis recipes.** Two designs replaced the
  adder of each neuron (124 to 135 cells from the default script) by a netlist of 108 to 111 cells, found by
  trying many ABC recipes, scoring each by its power on signals recorded in the routed circuit, and proving the
  result equal. Both give the outputs of their source design on every bin. The whole designs draw 17.4 % and
  13.0 % less than their sources; in the second, the two blocks with new netlists account for 8.7 %, and the
  designers of the first attribute about 12 % to theirs. The flow kept every placed cell and resized fewer than
  1 %. Such netlists are the stored result of a search with a time limit: keep the script and the proof.
- Synthesis-only code goes behind a define in `VERILOG_DEFINES`.
- **Kept parametrised modules stop LibreLane after synthesis** with "N Unmapped Yosys instances found": its checker
  counts every `$`-named cell type, and kept sub-modules of a parametrised module are named `$paramod\...`, so each
  instance counts as unmapped. Set `ERROR_ON_UNMAPPED_CELLS: false` and count the real unmapped cells yourself:
  `tools/check_metrics.py --synth-stat <run>/<synthesis step>/reports/stat.json` (alone, right after synthesis, or
  together with the run's `final/metrics.json`) counts the `$` cell types that are not module names.
- After synthesis, compare the flip-flop and latch counts with the RTL. Compare the clock-gate count there too, not
  after routing, and expect it to be lower when logic was pruned: synthesis removes a directly instantiated gate
  whose registers were all optimised away (152 of 155 on two pruned cores, in sky130 and ASAP7 alike). A check that
  demanded the RTL's count rejected five routed utilisations of each core, 4 h each, for nothing.
- **A synthesis-only area probe needs the flow's cell lists.** Bare `abc -liberty` on `sky130_fd_sc_hd` maps logic
  onto `lpflow_isobufsrc` isolation cells (1 657 of 45 637 cells in one probe of 95 modules). Pass the exclusion
  lists LibreLane uses (`no_synth.cells` or the drive-1 list of 1.1, and `drc_exclude.cells`) as `-dont_use`; the
  area in that probe was 40 % higher with them (measured with the PDK's list, before the drive-1 rule).
- **Count the escaped names in the synthesis netlist** (identifiers starting with `\` that contain `.` or `/`). It is a
  cheap early warning for section 5.4; kept-hierarchy designs had 875–3 851 already after synthesis.
- Synthesis is deterministic. Comment-only RTL changes give a byte-identical netlist, which is a cheap way to prove
  that an edit does not invalidate earlier measurements.
- Yosys/ABC area from a synthesis-only probe is cell area only, untimed and without utilisation; do not compare it
  with the areas of a hardened run.
- **OSS CAD Suite's Yosys (0.70+219) hangs in `abc` without a terminal when `TMPDIR` has 36 or more characters.**
  No error: Yosys waits forever at 0 % CPU while ABC sits idle at its prompt (Yosys issue #6448; fixed upstream on
  2026-11-04 by PR #6451, after our build). Yosys spots the end of ABC's script by readline's echo of
  `source <TMPDIR>/.../abc.script`. Without a terminal (`TERM` unset or `dumb`, as in agent shells and queued jobs),
  readline assumes 80 columns and scrolls a longer line sideways instead of printing it, so the end never comes.
  Measured here: up to 35 characters passed; 36 to 159 hung, with one thread or the default, with or without
  `-dont_use`. Agent sessions may set `TMPDIR` to a long scratch path. Run this Yosys with `COLUMNS=1000` (or
  `TERM=xterm`), or a `TMPDIR` such as `/tmp`, under a timeout that kills the process group. LibreLane's Yosys 0.62
  did not hang with a 91-character `TMPDIR`. This Yosys runs several ABC processes at once by default: on the shared
  machine set `YOSYS_MAX_THREADS` to the threads the job asked for.

## 5. Hardening with LibreLane

**5.1 Settings.** These are **measurement** settings: the flow stops after sign-off timing
(`--to OpenROAD.STAPostPNR`), so "DRC-clean" means the detailed router's DRC only, with no Magic or KLayout DRC, no
LVS and no antenna repair, and LibreLane's own timing checkers, which come after `STAPostPNR`, never run: acceptance
is your script's job (5.2). A layout for tapeout needs the opposite of several of them (section 12). The reference
flow's template (`tools/reference_flow/config.template.yaml`) is an example, with some differences (section 2).

| setting | value | why |
|---|---|---|
| `DECAP_CELLS: []` (OpenLane 2: `DECAP_CELL`) | decap-free fill | Decap cells leak: 0.26 µW of a 1.87 µW measurement in one design, 53–81 % of the leakage in others, and 2.1–3.8 µW of 2.9–4.9 µW in register-file and latch cores (energy per bin 27.3 → 12.1 nJ and 21.9 → 7.8 nJ without them). Report the logic's leakage, not the fill's (our measurements; no published source compares them). To fix an existing run, rerun from `OpenROAD.FillInsertion` with `DECAP_CELLS: []` and reuse the toggles: only fill changes, but the fill instances get new names, so the toggle file names supply pins of fill that is no longer there; `check_annotation.py` ignores those (since 2026-10-29) and still fails on any lost signal pin. |
| `ENDCAP_CELL` | `decap_3` (hd default; `ms` and `hs` use `decap_4`) | Endcaps remain decaps even with `DECAP_CELLS: []`: 1 200–1 850 cells, about 4–6 nW. Negligible, but "decap-free" is not literal. |
| `RUN_HEURISTIC_DIODE_INSERTION: false`, `DIODE_ON_PORTS: none` | the defaults | Antenna diodes are silicon robustness (header): leave them out of a measurement; on for a tapeout (section 12). Heuristic insertion also broke legalisation at high utilisation. |
| `RUN_ANTENNA_REPAIR: false`, `DRT_ANTENNA_REPAIR_ITERS: 0`, `GRT_ANTENNA_REPAIR_ITERS: 0` | | Antenna violations are reported, not gated. Measurement only. LibreLane 3.1 ignores `RUN_ANTENNA_REPAIR` (1.2): the third setting is what switches the repair off there, and it changes nothing on 3.0.16. In LibreLane, `RUN_ANTENNA_REPAIR` stops only the repair after global routing; a second loop after detailed routing (`DRT_ANTENNA_REPAIR_ITERS`, default 3, active whenever the PDK sets `DIODE_CELL`) checks antennas, inserts diodes and routes again. On a 28 000-cell core it inserted 1 232 diodes after routing had reached 0 violations, and the second routing started at 8 723 violations: double the routing time, cells the measurement does not want, and a risk for convergence. |
| hold slack margins | **the defaults, raised per design when hold fails** (owner's decision, 2026-11-06): start with 0.1 ns in the repair after CTS (`PL_RESIZER_HOLD_SLACK_MARGIN`); if hold fails at any of the 9 sign-off corners, harden the same utilisation again with that margin raised in 0.1 ns steps (`harden_ladder.sh` does it, up to 0.5 ns, 5.3), and state the accepted margin with every number. `GRT_RESIZER_HOLD_SLACK_MARGIN` (0.05 ns) acts only with `RUN_POST_GRT_RESIZER_TIMING: true`, which is off by default | Hold must be met at every sign-off corner with full parasitics (6.2); a margin above that is silicon insurance, not correctness. A 0.5 ns overfix cost about 0.6 µW (8 %) in a 7–9 µW design (5.6 times the hold buffers in another). **With the defaults, hold can fail at the fast corner:** three layouts of two decoder designs (56 000 and 96 000 cells, hardened with port buffers and before remedy B) met hold at nominal tt (+0.05 to +0.12 ns) and failed at `ff_n40C_1v95` (−0.12 to −0.17 ns with maximum parasitics, 12 to 374 endpoints), and two of them also at tt with maximum parasitics (−0.01 and −0.03 ns): "met at tt" held for nominal parasitics only. With 0.5 ns margins all 9 corners passed (≥ +0.30 ns). Two cores hardened under the current settings (no port buffers, remedy B; a 570-cell SRAM22 design and the 34 000-cell adder-tree core of 1.1) met hold at all 9 corners with the defaults (+0.18 and +0.12 ns at ff), and so did four more layouts of the adder-tree core with port buffers, with and without remedies A and B (+0.125 ns worst). A latch core under the current settings (56 000 cells, 12 700 latches in rows behind 113 clock gates, 9.2) did not, at two utilisations: −0.057 and −0.089 ns at `max_ff`, also −0.02 and −0.06 ns at `nom_ff` (nominal parasitics), 11 and 17 endpoints, with +0.15 and +0.09 ns at nominal tt. A sign-off at tt only accepts a failing layout without a word. **The repairs cannot see the parasitic corners:** both resizer steps repair at all 9 `STA_CORNERS` (`RSZ_CORNERS` unset), but they estimate wires with the tech LEF's RC at every corner unless `LAYERS_RC` sets per-corner values (`set_rc.tcl`), while sign-off reads the min, nom and max SPEFs. In the failing layouts `max_ff` was 0.055–0.06 ns worse than `nom_ff`; the worst paths crossed gated clock subtrees (the worst: launch at 1.86 ns clock latency, capture at 2.51 ns). `RUN_POST_GRT_RESIZER_TIMING: true` repairs again on the global routes (setup, then hold, then legalisation and a second global routing; LibreLane calls it experimental, with possible hangs and long run times), which removes the placement-to-routing error but not that spread. On the latch core above it repaired nothing: on the global routes no path came within its 0.05 ns margin at any of the 9 corners, yet sign-off failed at ff (−0.079 ns at `max_ff`, −0.038 ns at `nom_ff`, 3 endpoints), so the global-route estimate was at least 0.09 ns optimistic even against nominal parasitics. A 0.2 ns `PL_RESIZER_HOLD_SLACK_MARGIN` passed all 9 corners on the same layout (+0.12 ns at `max_ff`, +0.38 ns at nominal tt) with 1.9 times the hold delay cells (690 instead of 361) and 0.7 % more cell area. On the 56 000-cell decoder (current settings, 20 %), which failed at `max_ff` by 0.157 ns with the defaults while the post-GRT repair found nothing, a 0.3 ns `GRT_RESIZER_HOLD_SLACK_MARGIN` passed all 9 corners (+0.154 ns at `max_ff`) with 5 861 hold buffers, and a 0.5 ns `PL_RESIZER_HOLD_SLACK_MARGIN` without the post-GRT repair passed with 8 896 (+0.311 ns); the defaults had inserted 1 563. There the global-route estimate was about 0.15–0.2 ns optimistic at `max_ff` (on a 10.6 mm² die with two levels of clock gates it was about 0.7 ns optimistic over the corners, 5.3), and the post-GRT timing repair took 72 min. Power not measured. A sparser utilisation does not fix hold (the latch core: −0.057 ns at 30 %, −0.089 ns at 20 %; −0.003 ns in a rerun of the 30 % configuration, section 11). Sign off hold at every corner (6.2). |
| `*_HOLD_MAX_BUFFER_PCT` | 80 (default 50) | Hold buffers are numerous: 15 % of the cells in one design. LibreLane reports them as `design__instance__count__hold_buffer`, but only the last repair step's: with `RUN_POST_GRT_RESIZER_TIMING: true` and nothing left to repair after global routing, `final/metrics.json` said 0 for a layout with 1 563 hold buffers. Count them in the netlist (instances `hold<N>`, cells `dlygate*`). |
| `DESIGN_REPAIR_BUFFER_INPUT_PORTS: false`, `DESIGN_REPAIR_BUFFER_OUTPUT_PORTS: false` | false for a measurement (defaults true); true for a tapeout (section 12) | One buffer per port (in LibreLane 3.0.16 the delay cell `clkdlybuf4s25_1`, 1.1). They give a stand-alone chip defined loads and drives at its pins; a block measured as a part of an SoC needs none. Their power follows the ports' activity: 1 % of the dynamic power of a 700-cell reference design with 122 ports. Without output buffers, the block's own output drivers carry the SDC's output load (`OUTPUT_CAP_LOAD`, 33.4 fF by default, 8.8): set a load that fits the block's place in the SoC, and state it. |
| `EXTRA_EXCLUDED_CELLS: ["sky130_fd_sc_hd__clkdlybuf4s*"]` | (default none) | OpenROAD `dcf3613` picks the delay cells `clkdlybuf4s*` as ordinary buffers in design repair (1.1; OpenROAD #10622). Excluding them cut cell area 2 % on an example with nothing worse; hold repair keeps `dlygate*`. Write the list in the configuration file: through `--override-config` the quotes reach Tcl and stop the flow. Remove it when upstream fixes the buffer choice. |
| `SYNTH_EXCLUDED_CELL_FILE` | **`tools/sky130_hd_no_synth_drive1.cells`** (remedy A; a rule since 2026-11-22, owner's decision; default: the PDK's `no_synth.cells`) | The PDK's list keeps Yosys off every drive-1 logic cell and relies on a sizing-down that OpenROAD `dcf3613` no longer does, so the netlist stays at drive 2 (1.1). With the drive-1 cells allowed: −8 % energy at tt and −19 % at `ss_n40C_1v28` on a 34 000-cell adder-tree core, −14 % power on a 233 000-cell decoder (drive 1 by hand), −9 % on a small example. On the reference set (`validation/`): −0.2, −3.7 and −2.6 % power, −15, −3 and −5 % cell area. The costs: that adder-tree core routed only at 30 % instead of 40 % (1.1; the ladder of 5.3 takes the step); hold repair puts more delay cells into the faster logic (6.1); and the core shrinks with the cell area at a set utilisation, so a wire-dominated core gets more congested (a detoured clock net broke hold on the reference latch core, 5.3). |
| `GRT_ALLOW_CONGESTION` | true (default false) | A congested design reaches detailed routing, where the watchdog (5.3) judges it. Measurement only; false for tapeout. |
| `CTS_APPLY_NDR` | `none` for designs with many gated clock nets (LibreLane default `half`) | With the default 2×-spacing rule on the upper clock nets, LibreLane 3.0.16's global router aborted with `GRT-0228/0229` ("edge usage exceeds the maximum allowed") on a core with 3 743 gated clock nets, at 50, 30 and 20 % utilisation; `GRT_ALLOW_CONGESTION` does not cover it in our version (OpenROAD PR #11754, 2026-10-15, makes that guard honour `-allow_congestion`). The clock-net detours with clock NDRs are open upstream and got worse in OpenROAD 26Q4, which LibreLane 3.1 ships (issue #11653). Two PRs for it were merged on 2026-11-05 and 11-06 (#11963, #12039), after the `26Q4` tag, so LibreLane 3.1's OpenROAD does not have them, and the issue is still open. OpenLane 2 applied no clock NDR, so `none` also keeps results comparable. A latch memory with one gated clock per row is such a design: on a 158 000-cell latch core with 165 gated clocks, LibreLane's global router dropped the rule on 725 clock nets "to reduce congestion" (`GRT-0273 Disabled NDR`), and the core did not route at 30 % (209 796 violations after 7 iterations, 27 h) or 20 % (still in global routing after 36 h); OpenLane 2, without the rule, had routed it at 30 %. That the rule alone caused this is not tested. `GRT-0273` warnings in the global-routing log mean the rule costs routability: set `none`. A 34 000-cell core with 155 clock gates showed them too with `half` (64 clock nets with drive-2 cells, 6–8 with drive 1); With `none`, the drive-1 netlist still did not route at 40 % (same synthesis netlist and settings, port buffers on; 2026-11-09): 27 234 violations after 8 iterations instead of 88 820, stopped by the watchdog. So the rule costs routability there, but the drive-1 netlist's lost utilisation step (1.1) is not the rule's alone. Six other drive-1 adder-tree cores of that family (25 000–59 000 cells, 152–155 clock gates, no port buffers, `none`) routed at 40 % in 6–9 iterations. |
| `CTS_ROOT_BUFFER` | the PDK's `sky130_fd_sc_hd__clkbuf_16` (kept; `clkbuf_4` measured on four designs, not a rule: it saved power on three and broke hold on the fourth) | OpenROAD `dcf3613`'s CTS uses this cell far beyond the root: at the root of every clock net (the port and each clock-gate output, `clkbuf_0_*`), for the last tree level above the leaf buffers (`clkbuf_<level>_<n>__f_*`), for the register sub-trees (`clkbuf_regs_*`) and for the delay buffers that balance latencies (`delaybuf_*`). On the reference adder-tree core (155 clock gates, remedy A) that made 523 `clkbuf_16` beside 393 `clkbuf_8`. With `clkbuf_4` on the same netlist: power −6.7 % (0.374 → 0.348 µW; the clock part after the root-clock correction −32 %, logic and flip-flops unchanged) and cell area −1.8 %. The cost is hold. Clock latencies rose by a fifth (mean 2.18 → 2.64 ns at `max_tt`), and the worst gated clock's hold skew from 0.93 to 1.80 ns. The first attempt failed hold after routing by 42 ps at tt and ff (7 endpoints in one gated clock); the 0.2 ns retry passed with 35 hold buffers, so hardening took 239 instead of 103 min. On the latch core (2026-12-31) it needed the same three hold attempts as the baseline and cut the measured power by 4.9 % and the power before the root-clock correction by half (section 3, the delay-buffer item). Fine-grained clock gating multiplies these buffers: a decoder with one clock gate per neuron (6–8 flip-flops each) had 3 828 `clkbuf_16` among 4 221 clock buffers, 0.58 µW in the per-neuron clock trees, and 9.1 % more power than with one gate per group (one session). On a decoder with 1 388 clock gates in three levels (2027-01-02) `clkbuf_4` replaced 9 917 cells and hold failed by 0.61 ns instead of 0.09 ns, through chains of the weaker delay buffers (section 3). State the root buffer if you change it. |
| `PL_RESIZER_SETUP_SLACK_MARGIN`, `GRT_RESIZER_SETUP_SLACK_MARGIN` | 0 for latch memories timed without waivers (defaults 0.05 and 0.025 ns) | Latches borrow time and report a setup slack of exactly 0; with a positive margin every weight latch is a "violation" that no move can improve, and `repair_timing` looped 80 000 times in an hour without changing anything. Sign-off still requires slack ≥ 0. |
| utilisation / density | density = utilisation + 10 %, at most 95 % | This equals the flow's default (utilisation + 5 × cell padding + 10, with padding 0 on sky130); with a cell padding of 2 (the setting of SRAM22 floorplans until 2026-12-30, 5.5) the default would be +20. A large ROM core closed at 20 % and not at 30 %; the same netlist at 30 % and 20 % differed by 7 % in power. Large tables of constants in the logic that are read every cycle (time-multiplexed weights: 18 432 and 32 768 8-bit constants feeding 16 multiply-add units) are harder still. The repair after placement added about 10 000 and 17 000 buffers, and legalisation failed (`DPL-0036`) at 30 % for the smaller table and at 50 and 40 % for the larger. The smaller closed at 25 % with a wider legalisation range (`PL_MAX_DISPLACEMENT_X: 1000`, `PL_MAX_DISPLACEMENT_Y: 400`; defaults 500 and 100; both changed at once) and kept 6 299 slew violations at nominal tt (62 with the weights in SRAM22). The larger passed placement at 30 % but did not route (61 515 violations after 7 iterations; sparser not tried). The tables also cost energy: 25.0 of 32.8 pJ per multiply-add, against 3.8 of 11.1 pJ for SRAM22 reads of the same weights. Small logic cores route at 60 %; latch and register-file cores only at 20–30 % (seven 60 % attempts were hopeless after 7 h). LibreLane can need a lower utilisation than OpenLane 2 (1.1). |

**A latch design can miss setup by rounding.** Where a latch borrows time its setup slack is exactly 0, and OpenSTA
can print −1.6e-6 ns (1.6 fs) for it. LibreLane counts that as one setup violation, and `harden_ladder.sh` and
`check_metrics.py` reject the run: one layout of the latch core with hold met at all nine corners was rejected for
it, and the ladder stopped there as for any setup-only failure (5.3). Since 2027-01-01 (owner's decision) the
ladder, `check_metrics.py` and the validation's sign-off count a setup or hold miss below 0.001 ns as met; the
result files keep the exact value. Copies of the tools from before that date reject such a run.

**5.2 Accept a run only when all of these hold:**
- the detailed router's DRC count is 0;
- setup and hold are met at the sign-off corners, with every net's parasitics (section 6.2);
- the power grid has no violation (section 9.1);
- sign-off timing had no unmatched SPEF entries;
- the cell count is within any cap (tap cells excluded, since they grow with the core area).

`tools/check_metrics.py` implements this for one corner (`--corner`, default `nom_tt_025C_1v80`): run it for every
corner you sign off at (6.2). LibreLane reports `design__instance__count__stdcell` including taps and excluding fill.

**5.3 Hardening policy and watchdog.** Detailed routing can run for days without converging: one hardening started by
hand ran 2.8 days before anyone noticed.
- **Never start a hardening by hand.** Run every hardening, one-off experiments included, through a script under
  the job queue (section 0) with the routing watchdog active.
- **Watchdog:** stop the run when the violation count stays high (more than 500 000 after 3 iterations, 20 000 after
  6, 3 000 after 10), when routing stalls (next item), when no iteration finishes for 12 h, or after 36 h in total. **Test every iteration's count,
  not only the newest, and read the console log too** (LibreLane 3.1 writes the step log in 128 kB blocks, so
  `harden_ladder.sh` takes the counts from the attempt's console log as well since 2026-12-30, from whole lines
  only: a line cut at a block's end, "3500.", was read as 35)**:** LibreLane 3.0 writes a step's log in 8 kB blocks, about four routing iterations at a time on a
  36 000-instance core, so a watchdog that polls the log sees the counts arrive in groups. `harden_ladder.sh`
  tested only the newest count until 2026-12-23, and a run with 3 500 violations after 10 iterations and 2 473
  after 11 was not stopped: replayed in 8 kB blocks, its log shows 8 counts and then 12, never the 10th alone.
  Copies of the tool from before that date have the defect. Replayed on 60 stored routing logs, the corrected rule
  stops none of the 55 runs that reached zero violations. **Do not count time the job spent
  frozen by the queue** (section 0): the queue freezes the watchdog together with the router, so on resuming the
  watchdog sees hours without an iteration and kills a healthy run (it happened after a 7-hour freeze). Compare the
  time between two polls with the poll interval and shift the reference times by the difference. Stop the run by its
  process group (start it with `setsid`, signal the group): `pkill -P` misses the grandchildren under `nix develop`.
- **A routing that settles at a few hundred violations passes every limit.** That run (50 % utilisation, after a
  congested global route, `GRT-0115`) fell to 1 011 violations after 17 iterations, then stayed at 415 for seven
  iterations and at 321 for five. Single iterations took up to 67 min, and it was cancelled after 12.4 h in its
  50th iteration of 64. The same design at 40 % routed and passed in 19 min. With every count tested, the
  10-iteration limit stops this run about an hour into routing.
- **Stalled routing has its own rule since 2026-12-24** (owner's decision), for a run that passes the count limits
  and then stops improving. `harden_ladder.sh` stops a run when its lowest count so far is above 100 and no later
  iteration has beaten it for 5 finished iterations (`WD_STALL_VIOL`, `WD_STALL_ITERS`; `WD_STALL_ITERS=0` switches
  the rule off). The verdict reads "routing stalled: no count below N for 5 iterations".
  - The level is needed. Runs that converge can pause for long near zero: among 283 stored runs that reached zero
    violations, the longest stretch without a new best count was 24 iterations, at 5 violations. Without a level
    the rule would stop 8 of the 283.
  - With the level it stops none of them: while their best count was above 100, none went more than 1 iteration
    without a new best.
  - "Still above zero after N iterations" is not a usable rule: 9 of the 283 needed more than 25 iterations, the
    longest 49.
  - The numbers 5 and 100 are fitted on these logs (307 routing logs of the reference installation, 24 of them
    unfinished or failed). In them the new rule is never the first to fire: the one stalled run is stopped
    earlier by the 10-iteration limit, and without that limit at iteration 28. It is a guard that has not met
    its case yet; report a run that it stops wrongly.
  - For small cores, also set `WD_MAX_H` (whole hours) to a few times the expected run time.
- **Utilisation ladder:** try utilisations from dense to sparse and accept the first attempt that passes 5.2. State
  the steps, and report the accepted utilisation with every energy number, since utilisation changes wire length and
  power.
- **A hold failure is not a routing failure either.** Repeat the same utilisation with a larger hold margin (5.1)
  instead of stepping down. The margin acts only once it exceeds the repair's own estimate of the worst hold slack
  (its corners, its parasitics): below that the repair logs `RSZ-0033 No hold violations found` and the attempt
  repeats the previous layout (5.7).
- **A hold failure of nanoseconds after routing can come from a detoured clock net.** On the reference latch core
  with remedy A (`validation/`, 2026-11-22), the repair after CTS found 591 endpoints at the 0.2 ns margin and
  inserted 996 hold buffers, yet sign-off failed at all 9 corners, by up to 2.93 ns at `max_ss`.
  - The 11 worst of the 15 violations at `max_ss` (−2.93 to −0.30 ns) had their capture clock on one clock net. The
    congested global router had sent it across the die (its route guide spanned 980 × 960 µm): 0.68 pF instead of
    0.09 pF, with a 4.1 ns slew at `max_ss`. It was a branch between two levels of a gated tree, which the CTS
    step's long-wire repair (`RSZ-0048`) had buffered with a `buf_6` and a `buf_4`.
  - The repair after CTS estimates wires from the placement, so it cannot see this.
  - The 0.3 ns retry routed that net the same way (0.72 pF, −2.10 ns). The 0.4 ns retry, with 2 664 hold buffers,
    routed it at 0.09 pF and passed (+0.092 ns at `max_ff`). The retry helped by changing the routing, not by its
    margin, and every retry added hold buffers everywhere (996, 1 715, 2 664).
  - To recognise it, read the clock side of the worst hold path: a clock net of several tenths of a pF, or a slew of
    nanoseconds, marks a detour. Earlier, `tools/check_clock_nets.py <run>` lists the clock-tree pins and nets over
    the limits at every timing check after CTS; it flagged this net after global routing (1.4 ns and 0.36 pF at tt),
    before detailed routing, 70 min before the attempt ended. All three global routings ended with `GRT-0115` (congestion), at about three times
    the overflow of the routing without remedy A (11 755 against 3 735).
  - **What the checker's warning is worth** (its thresholds are fitted; 19 later attempts to 2027-01-02: 15 of
    the latch core in four settings and 4 of the large decoder of section 3): it warned before detailed routing
    on all 8 attempts that then failed hold by more than 2 ns, on 1 of the 2 that failed by 0.5 to 0.6 ns, on 2
    of the 5 that failed by less than 0.3 ns, and on 1 of the 4 that passed (a pass by 0.08 ns). It finds the
    detours of this item. It was quiet on the 0.6 ns failure caused by chains of weak delay buffers, and within
    about 0.3 ns of zero its warning says nothing.
- **When the hold repair after global routing logs `RSZ-0064`** ("Unable to repair all hold checks within margin"),
  read which endpoint it stalled on: a larger margin will not help that endpoint.
  - On the decoder with three levels of clock gates (section 3) it found 9 535, 13 818 and 19 823 endpoints below its
    0.3, 0.4 and 0.5 ns margins, and inserted only 152, 228 and 1 521 buffers.
  - In each attempt it spent nearly all its iterations on the same endpoint and left it at an estimated +0.18 ns.
    The larger margins only added buffers elsewhere.
  - After detailed routing the worst slack was −0.50 ns, so the estimate was about 0.7 ns optimistic over the
    corners. Read the clock side of that path.
  - The three retries were a routing lottery (454, 2 and 52 violations), not monotonic in the margin, as on the
    latch core above.
- **A crash is not a routing failure.** A ladder that treats any failed attempt as "did not route" steps down after a
  crash: one 40/30/20 % ladder ended "nothing converged" after 16 minutes of segmentation faults, and the core later
  routed at 40 %. Stop (or rerun the same utilisation) on a crash; step down only on a routing result. Crashes
  happen with the faulty core fenced too: `Signal 11` in `sta::CheckCapacitanceLimits::findLimit` during design repair on a
  233 000-cell core (2026-11-20), and an identical rerun passed.
- **Never overwrite an accepted run by reusing its tag.** A resubmission with the same run tag deleted an accepted
  layout before it could be cancelled (LibreLane's `--overwrite`, or a script that clears the tag).
- **Log every attempt**, accepted or rejected, with its reason and run time. Keep Yosys's console output out of the
  attempt log, or expect its size: a design with many kept ROM modules wrote 97 MB per attempt, 1.18 of 1.21 million
  lines from synthesis.
- **A setup failure is not a routing failure either.** A lower utilisation rarely repairs a path that is too long
  at ss: a core with clean routing and hold met at all 9 corners failed setup by 4.2 ns at ss, and the next
  attempt at 20 % could not help (the cause was in the RTL, section 3). **It is not without effect, though:** in
  five pairs of layouts of one 32-bit RISC-V core with the same settings at two utilisations (50 and 40 %, or 40
  and 31 %; 2027-01-01, one layout per point), the sparser layout had the shorter longest register-to-register
  path at ss each time, by 1.3 to 6.4 %. The same core with all options missed setup at a 40 ns clock by 3.34,
  2.45 and 3.65 ns at 50, 40 and 30 %: a miss of 8 % of the period was not repaired, and not monotonic. So a step
  down can close a miss of a few percent of the period, and not more. Since 2027-01-01 (owner's decision) the
  ladder therefore tries one sparser layout when the setup-only miss is below 5 % of the clock period
  (`SETUP_STEP_PCT`), once per ladder, and stops on a larger or a second miss. Since 2026-12-30 (owner's decision)
  `harden_ladder.sh` stops when setup is the only failure of an attempt, and its verdict names the worst corner
  and slack (`SETUP_STEP_DOWN=1` gives the earlier stepping down). Setup together with another failure still steps
  down, and so does a setup failure that only an own sign-off reports. A period the design cannot reach also costs time before routing: the
  setup repair after CTS moved the worst slack from −9.8 to −4.0 ns in 300 iterations and 25 minutes, and no
  watchdog covers that step. Find the reachable period from the first run's ss slack before you tighten the clock.
- **A cancelled ladder keeps its record** since 2026-12-30: `ladder.json` is rewritten after every attempt (older
  copies of the tool write it only when the loop ends). Do not take the file's existence as the end of the ladder.
- **The repairs after global routing scale well without congestion.** On a 260 000-cell core at 20 % (4 threads),
  `RUN_POST_GRT_DESIGN_REPAIR` took 10 min (1 428 cells resized), `RUN_POST_GRT_RESIZER_TIMING` 15 min (1 396 hold
  buffers) and detailed routing 44 min, of 117 min in all. Reported from the same design family at 30–50 %, with the
  logs gone: global routing still congested after hours, and a design repair that ran 20 h. Put a time limit on
  these steps too, one that does not count frozen time.
- **The design repair after global routing can use up the hold margin.** It resizes and buffers nets after the hold
  repair has finished, and nothing repairs hold again unless `RUN_POST_GRT_RESIZER_TIMING` is on. On six small blocks
  (130–750 cells, drive-1 synthesis, no port buffers, 100 ns clock, the default 0.1 ns margin; 2026-12-06), raising
  its slew margin `GRT_DESIGN_REPAIR_MAX_SLEW_PCT` from 10 (the default) to 30 cut the worst hold slack over the 9
  corners from +0.13–0.14 ns to +0.013–0.024 ns on three of them. Hold was still met. The 30 % margin removed the
  last post-route slew violations (with 10 %, one block kept 11 pins at 0.86 ns against the 0.75 ns limit) and cost
  0 to 17 cells per block and +0.5 to +4.8 % energy per operation. If you turn this repair on, check hold after it;
  zero slew violations has a price on small blocks.
- **In a comparison, harden every design under the same rule**; do not tune utilisation per design by hand.
- `tools/harden_ladder.sh <config> <work dir> "50 40 30 20"` does all of this for any LibreLane configuration. It
  accepts on LibreLane's worst setup and hold slack over all its STA corners (stricter than LibreLane's own checkers,
  6.2), plus an optional own sign-off (`SIGNOFF_CMD`). It varies `FP_CORE_UTIL`, which has no effect with
  `FP_SIZING: absolute` (SRAM22 floorplans, 5.5): there, vary the die size. Its runs go next to the configuration, so
  give two ladders different configuration directories. It stops on a crash and on disconnected pins after routing (a
  tool bug, 9.2). An attempt that fails on hold alone (in LibreLane's slacks, or in the own sign-off, which then
  exits with status 3) is repeated at the same utilisation with `PL_RESIZER_HOLD_SLACK_MARGIN` 0.1 ns higher (run
  `u<U>_hold<margin>`; `HOLD_MARGIN_STEP`, `HOLD_MARGIN_MAX` 0.5 ns, where it stops), and `ladder.json` records each
  attempt's margin. A retry whose repair after CTS logs `RSZ-0033` (nothing to repair at that margin, so the
  previous layout again) is stopped there, and the next margin is tried at once. An attempt that LibreLane stops before sign-off
  for another reason names the failed step and its first error in its verdict (for example `OpenROAD.CTS failed:
  [DPL-0036] Detailed placement failed.`); a legalisation failure is a density result, and the ladder steps down. It refuses to start when one of its run directories (`runs/u<U>`, `runs/u<U>_hold*`) exists,
  unless `OVERWRITE=1`. `PRE_CTS_TCL` runs an OpenROAD script on the placed database before CTS (9.2).
  `tools/reference_flow/harden.sh` has a ladder of its own, under the reference design's rules (section 2).

**5.4 Escaped hierarchical names: the costliest silent error.** Kept hierarchy and generate blocks appear in the routed
netlist as `\u_rom.u_col_0/_307_`, `\g_ws[9].u_icg` or `\u_demux/_000_`.
- **Icarus SDF annotation** splits the instance name at the dot, logs `SDF ERROR: ... Cannot find X in scope`, and
  simulates the cell without its delays. The activity then misses glitches. Rewriting the SDF name as a Verilog
  escaped name does not help.
- **OpenSTA SPEF reading (OpenLane 2 only).** In OpenLane 2's OpenSTA (`b5f3a02`), `*DIVIDER /` makes every slash a
  hierarchy divider, so the net is not found and loses its parasitics; OpenROAD writes three spellings: `a\.b\/c`,
  `a\.b/c` and the bare `a/c`. OpenLane 2's own sign-off (`OpenROAD.STAPostPNR`) loses the same parasitics.
  **The default OpenSTA 2.7 (LibreLane 3.0.16) reads these SPEFs correctly:** on the same 100 000-cell design it
  reported 0 missing nets where `b5f3a02` reported 803 760 (checked 2026-10-25). It still warns
  `net ... not found` for nets that really are missing, so the zero-warning check stays valid. **LibreLane's own
  `STAPostPNR` gives the slacks of an own sign-off on the renamed copies** (checked 2026-11-02): equal to 10⁻⁸ ns at
  nominal tt on two kept-hierarchy designs (56 000 and 96 000 cells, 0 unmatched SPEF entries), and within 0.2 ps at
  all 9 corners on the flat 34 000-cell adder-tree core (1.1) and an SRAM22 design.
- **Effect:** 40 184 SDF errors and 803 757 unmatched SPEF entries in a 100 000-cell decoder; its average power rose
  from 7.00 to 8.18 µW (+17 %) once both were fixed. A kept-hierarchy ASAP7 design in ORFS lost 4.87 million SPEF
  entries.
- **Known upstream:** OpenROAD issues #3218 and #3211 (closed as stale; the maintainers
  blame the SPEF writer's escaping), #6339, PR #8772 (Nov 2025, partial fix) and the open #11839 (Oct 2026, 431 k
  "net not found" on OpenTitan). `read_spef` inside OpenROAD on the same database does not show it; the stand-alone
  `sta` does. `set_hierarchy_separator` is not a fix. LibreLane's `SYNTH_HIERARCHY_MODE: keep` has an open bug
  (librelane #1020).
- **Fix:** `tools/legal_names.py` renames every escaped identifier to a plain one, the same way in netlist, SDF and
  SPEF. Simulate, time and analyse power on the renamed copies. With the default tools, renaming is still needed for
  Icarus; one renamed copy then serves simulation, sign-off and power alike.
- A flat design whose only escaped names are nets without a slash (`\g_ffs.s_pad[0]`) reads correctly, with zero SPEF
  misses.

**5.5 SRAM22 designs.** See section 9.1: absolute floorplan, macro in a column with a 20 µm halo, power-grid hook,
timing liberty in the `MACROS` section, GDS present. `tools/macro_config.py` sizes a roughly square die from the
synthesised standard-cell area, keeps 20 µm from core to die edge, and uses a PDN pitch of 80 and spacing of 15
(LibreLane names `PDN_*`; the OpenLane 2 names `FP_PDN_*` are deprecated aliases),
`RT_MAX_LAYER: met5` and cell padding 0 (`--padding`; 2 until 2026-12-30); `ERROR_ON_PDN_VIOLATIONS: false` there is safe only because
`check_metrics.py` gates on the grid instead.
- **The macro's pins are all on one edge.** The 83 signal pins of `sram22_2048x32m8w8` sit on its bottom edge (the
  674 µm side). In `macro_config.py`'s column (orientation N) they face the 20 µm halo below the macro, not the
  standard cells to its right, and several macros in one column face each other. A project with 5 macros found the
  column 4 mm tall and used two rows facing a standard-cell strip instead (top row N, bottom row FS). On the
  validation's SRAM22 probe (one macro, 2026-11-25), the macro on top with its pins facing the cells below cut the
  dynamic power by 9.3 % (total −0.4 %, all checks met); that tool's minimum strip height of 150 µm made the die
  18 % larger (760 × 1040 against 770 × 870 µm; an earlier version of these notes said 25 %). Since 2026-12-30
  this floorplan is an option of `macro_config.py` (`--floorplan top`, `--min-strip`; owner's decision), and the
  column stays the default. With padding 0 the probe gave −7.3 % dynamic power against the column (0.0916 against
  0.0988 µW; total 2.435 against 2.442 µW), all checks met. Several macros form one row; that was checked by
  geometry only, not hardened.
- **The cell padding of 2 is inherited, with no recorded reason.** On a 13 000-cell design with one macro and a
  flip-flop line buffer, the macro-on-top floorplan failed legalisation with padding 2 (`DPL-0036` in the repair
  after global placement, 36 line-buffer instances) and passed with 0; `macro_config.py`'s column passed at 30 %
  with both (2026-11-25). On the SRAM22 probe, padding 0 gave −0.1 % power, 2 % fewer cells and 9 hold buffers
  instead of 11. **Padding 0 is the tool's default since 2026-12-30** (owner's decision), as for designs without
  macros; `--padding 2` gives the earlier setting. Numbers of SRAM22 designs hardened before that date used 2:
  state the padding with them.

**5.6 LibreLane (like OpenLane 2) checks every file named in the configuration at load time**, including the macro GDS,
even when the flow stops before streamout. A git-ignored GDS makes a fresh checkout unusable.

**5.7 Low-voltage corners (for example 1.28 V).** `ss_n40C_1v28` is the only 1.28 V corner of `sky130_fd_sc_hd`, and
it is characterised at −40 °C.
- **Do not harden or repair at it.** OpenROAD repair at `ss_n40C_1v28` grew to 40–45 GB on 0.3–1 M-cell cores
  (5 OOM kills), because nearly every net violates the flow's slew constraint there: `MAX_TRANSITION_CONSTRAINT` is
  0.75 ns (the liberty's own limit is 5 ns). With it as `DEFAULT_CORNER`, timing-driven global placement died after
  26 min ("OpenROAD.GlobalPlacement failed unexpectedly"); the workaround was timing-driven placement off
  (`PL_TIMING_DRIVEN: false`, the LibreLane default; OpenLane 2's `PL_TIME_DRIVEN` defaults to true).
- **Harden at the standard corners, then evaluate the routed netlist and SPEF at the low-voltage liberty** with your
  own STA and power. That is a valid operating point. To have LibreLane report that corner too, add a
  `*_ss_n40C_1v28` entry to `LIB` and the corner to `STA_CORNERS`, and keep the optimisation at the standard corners
  with `PNR_CORNERS`, `RSZ_CORNERS` and `CTS_CORNERS`: the resizer and CTS use `STA_CORNERS` unless their own
  variable is set, so `PNR_CORNERS` alone does not keep them off the low-voltage corner. Re-hardening with 1.28 V
  sign-off cost 7–41 % more energy and up to 2.5× more leakage, because of hold repair against `ff_n40C_1v95`.
- **Sign off hold at the low-voltage corner too: the 9 standard corners do not cover it.** A 57 000-cell adder-tree
  core with 155 clock gates met hold at all 9 (+0.100 ns worst, `max_ff_n40C_1v95`) and failed at `ss_n40C_1v28`:
  −0.401 ns with maximum parasitics (−0.144 nominal, +0.217 minimum). It was one flip-flop-to-flip-flop path inside one
  gated clock, whose clock latencies there were 19.5 and 25.4 ns (5.8 ns of skew). The cells slow down several times at
  that corner and the wires do not, so branches balanced at the standard corners drift apart. The repairs do not see
  that corner (above), but a larger hold margin after CTS fixed it (the ladder's hold retry with an own sign-off at
  that corner, 5.3). At 0.2 ns the repair found nothing (`RSZ-0033 No hold violations found`; its own worst hold
  slack was +0.205 ns) and the layout came out bit-identical. At 0.3 ns it inserted 205 hold buffers and hold passed:
  +0.341 ns at 1.28 V, +0.164 ns at `max_ff`. That repair ran 4.5 h on one thread; the same step took 4 min when it
  found nothing, and inserted 700 hold buffers in 2.4 min on a 39 000-cell latch core.
- Slacks from a liberty swap ignore the IO delays unless you re-create the constraints from the run's SDC variables (LibreLane's written SDC, or the step's `_env*.tcl` values, not `resolved.json`'s integers, 6.2).
- Leakage at −40 °C is not comparable with 25 °C numbers (static energy fell about 32× in one design), and some cells
  (`xnor2_4`, `xnor2_2`, `nand2_2`) barely reduce their leakage: a netlist with many drive-2 cells (1.1) pays for it
  (leakage +80 % at 1.28 V on one core). State the temperature with the number.
- SRAM22 has no 1.28 V liberty: at this corner the macro becomes a black box (section 9.1).

## 6. Timing constraints and sign-off

**6.1 Constraints.**
- One clock; `reset` held for many cycles is the only false path. Every other path is timed, latch paths included.
- A false path removes a path from every check, so keep exceptions to what is provably static.
- Exceptions must match objects. After flattening, flip-flops are named `_12345_` and only nets keep the RTL names,
  so `get_cells -quiet u_sleep/sleeping` or `get_cells -quiet -hierarchical *sel_r*` match nothing and the constraint
  silently does nothing. Count the objects an exception matches, and fail at zero. Which objects keep the RTL names
  depends on the flow: in LibreLane the nets keep them and the cells do not, in ORFS the cells keep Yosys' register
  names (`\u_wmem/lat[39]$_DLATCH_P_`) and the nets do not; an exception that must work in both looks for nets first,
  then cells.
- **Use glob patterns, not `-regexp`, for hierarchical names.** In a LibreLane netlist, `get_nets -hierarchical
  -regexp {.*sel_r(\[[0-9]+\]|_[0-9]+_).*}` matched nothing while the globs `*sel_r\[*` and `*sel_r_*` found all
  206 nets. Check the count where the SDC is first read (the floorplan log, minutes into the run), not at sign-off: one
  run was rejected for an empty exception only after 29 hours.
- **Timing derating was off in every OpenLane 2 run on sky130.** OpenLane 2.3.10's `base.sdc` computes
  `set_timing_derate -early [expr 1-[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]`; OpenLane 2's PDK
  compatibility layer sets the constraint to the integer 5, and Tcl's integer division gives 0, so both derate factors
  were exactly 1.0 instead of 0.95 / 1.05. Slacks were optimistic by up to 5 % of each path delay (late for setup, early
  for hold), and the resizer repaired correspondingly less. LibreLane divides by `100.0`. Any project SDC copied from
  OpenLane 2's `base.sdc` must be fixed the same way (in OpenLane 2, `TIME_DERATING_CONSTRAINT: 5.0` in the
  configuration also fixes it). On one layout hardened with derating, a sign-off without it reported hold +0.326 ns instead of +0.245 ns; the effect on power has not been measured yet.
- **LibreLane's default SDC applies the clock uncertainty to hold as well as setup.** Its `base.sdc` sets
  `set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT)` (0.25 ns unless the configuration says otherwise),
  plus the 5 % early derate. The repair's hold margin (5.1) comes on top. In one drive-1 decoder, whose flow used a
  0.3 ns margin, a register-to-register path at ff needed about 0.52 ns: 0.25 + 0.3 ns, less the flip-flop's
  −0.03 ns hold time. With the default 0.1 ns margin it needs about 0.32 ns. A short loop gets delay cells: there, a
  membrane register's 0.20 ns clock-to-Q plus 0.27 ns of logic back to its own input fell short. After CTS the clock skew is
  computed from the tree, so for hold the uncertainty mostly adds margin, like the repair margin. Two of the
  reference designs (`validation/`) copy LibreLane's line. The adder-tree core sets `set_clock_uncertainty -setup` to
  the constraint and `-hold 0.05`. Either is valid: state your hold uncertainty with your numbers.
- **Where the hold repair puts its delay cells matters as much as how many.** It places them on the path's nets,
  often inside the logic, where they toggle with every glitch.
  - In that decoder, about 8 600 of 11 223 delay cells sat on active neuron nets (1 801 of them at register
    outputs, the rest at adder nodes and other inner nets) and drew 0.83 µW.
  - One `dlygate4sd3_1` at each membrane-register output instead, instantiated in the RTL, cut them to 0.29 µW and
    the total by 8.5 % (500 bins of one session; that layout needed the 0.4 ns hold retry).
  - A delay cell behind a flip-flop toggles at most once per clock. Where a design has short register loops and
    timing to spare, consider putting the delay there yourself.
  - More cases (means of three sessions): 8 690 delay cells written in the RTL of one design draw 0.11 µW, while
    the 20 205 hold cells that the flow added to it draw 0.43 µW.
  - The slew repair turns some RTL delay cells into buffers: 61 of 768, 374 of 9 266 and 299 of 8 690 in three
    designs, 1 to 3 in nine others, none in seven. Write a chain of several cells where the delay must survive.
  - A sum that loops through its own adder attracts hold cells as a membrane does: in a design that protected
    only its membranes, the evaluation counts 3 408 of the 7 699 hold cells in two layers of such sums (the split
    was not checked again here).
- **One clock gate for a whole register file gives every stored bit a hold cell.** A bit that keeps its value loops
  from Q through the write multiplexer back to D. With the 0.25 ns clock uncertainty plus a 0.3 ns repair margin, the
  repair put a `dlygate4sd3` on 6 159 of 6 176 such loops behind one `dlclkp_1`: 6 669 hold cells in all, 17 % of
  a 39 000-cell design and 7 % of its power, mostly leakage, although they never switch while it decodes. A gate per
  word avoids the loop but makes many small gated nets (section 3). Only the first side was measured, and only at
  that margin; the default 0.1 ns margin was not. The other side, on another design and so not a clean pair:
  3 104 static bits in 97 rows of latches, written through a block gate and a row gate and never clocked after
  the load, got 870 hold cells in a 37 900-cell design.
- Any SDC change means hardening again. Removing a latch waiver added 53 hold buffers to one design and 930 to
  another.

**6.2 Sign-off.** Run OpenSTA yourself on the renamed netlist and SPEF (`tools/signoff_sta.tcl`), with the run's own
constraints, not hand-written ones: LibreLane's written SDC (`final/sdc/<top>.sdc`, every variable evaluated, the
derates included), or your SDC with the variables of a step's `<step>/<corner>/_env*.tcl`. **Not with the values of
`resolved.json`:** it stores `TIME_DERATING_CONSTRAINT`, `IO_DELAY_CONSTRAINT` and `CLOCK_PERIOD` as integers (5, 20,
10000) where LibreLane's steps get floats (5.0, ...), so an SDC that still divides by `100` (6.1) loses its derating
outside LibreLane without a word. Accept on that timing. With escaped
names, OpenLane 2's sign-off reported a hold slack of 0.35 ns where the complete parasitics give 0.52 ns; the error
can go either way. For a flat netlist with zero SPEF misses, the flow's own sign-off is acceptable. With LibreLane
3.0.16 its per-corner values in `final/metrics.json` equal an own sign-off on flat and kept-hierarchy designs (5.4), so
they can stand for the corners an own sign-off does not run, provided the run reached `STAPostPNR` (below) and every
macro has a liberty per corner (9.1). `signoff_sta.tcl` checks one corner (one liberty set, one SPEF) per call.
- **`timing__setup_r2r__ws` can be too good.** LibreLane 3.0.16 takes the register-to-register slack from a list
  with one path per endpoint (`find_timing_paths -unique_paths_to_endpoint`, `scripts/openroad/sta/corner.tcl`). An
  endpoint whose worst path starts at an input port is listed with that path only, and its register-to-register
  paths are not seen. One layout, hardened identically at a 40 ns and a 100 ns clock (same cells, same wire length,
  same hold slack), has a longest register-to-register path of 36.4 ns at ss and 17.3 ns at tt at both periods. The
  metric gave the true slack at ss and 40 ns (3.6 ns), but 71.9 ns instead of 63.6 ns at ss and 100 ns, and 26.2 ns
  instead of 22.7 ns at tt and 40 ns. With the default constraints the port paths get 20 % of the period on each
  side, so the longer the period, the more endpoints are hidden. The metric is an upper bound of the true slack.
  `timing__setup__ws` (all paths) is not affected, so acceptance by `harden_ladder.sh` and `check_metrics.py` is
  not. For the longest register-to-register path, ask OpenSTA directly: `find_timing_paths -path_delay max -from
  [all_registers -clock_pins] -to [all_registers -data_pins] -sort_by_slack -group_path_count 1`.
- **OpenSTA's Tcl slack commands return seconds.** `sta::worst_slack_cmd` and `sta::total_negative_slack_cmd` give SI
  seconds whatever the liberty's time unit: multiply by 1e9 for ns (1e12 for ps on ASAP7). A script that compared them
  with ns or ps thresholds logged hold slacks of −4 and −30 ps as "−0.0 ps" and computed its retry margins from zero.
  `signoff_sta.tcl` prints both (`SIGNOFF` in seconds, `SIGNOFF_NS` in ns); `hold_sta.tcl` converts.
- **Which corners.** LibreLane's default `STA_CORNERS` are {nom, min, max} parasitics × {tt_025C_1v80, ss_100C_1v60,
  ff_n40C_1v95}. Its checkers fail hold at all 9 (`HOLD_VIOLATION_CORNERS: "*"`) but setup only at the typical ones
  (`TIMING_VIOLATION_CORNERS: "*tt*"`; OpenLane 2 checks both at tt only), and they do not run when the flow stops at
  `STAPostPNR`. In `final/metrics.json`, `timing__setup__ws` and `timing__hold__ws` are the worst over all 9 corners,
  `timing__*__ws__corner:<corner>` the per-corner values. **They are post-route values only if the run reached
  `STAPostPNR`.** That step is skipped with `RUN_MCSTA: false` or an earlier `--to`; the metrics then keep the
  pre-placement values of `STAPrePNR` (unplaced netlist, ideal clocks) for every corner the single-corner
  `STAMidPNR` did not analyse, unmarked (LibreLane issue #1040, fix open as PR #1042). `check_metrics.py` and
  `harden_ladder.sh` reject such a run. Signing off at the typical corner only is a weaker choice.
  **A frequency met only at the typical corner may be reported when it is stated as such** (owner's decision,
  2026-12-24): name the corner, and give the worst setup and hold slack at the corners that fail. This covers a
  layout that was hardened at a slower clock and is signed off at the reported period at tt alone. A frequency
  without that statement means all 9 corners.
  **A register without a clock passes every slack check**, because it has no timed path: one clocked by a data
  signal, a ripple counter, or a clock made in logic without `create_generated_clock`. Only OpenSTA's check shows it
  (`report_checks -unconstrained`, or the "unclocked register/latch pins" count of `check_setup -verbose`, which
  LibreLane's STA logs print). Require that count to be 0, or constrain those clocks. Since 2026-12-30
  `check_metrics.py` and `harden_ladder.sh` reject a run with such pins at any corner (owner's decision;
  `--allow-unclocked` and `ALLOW_UNCLOCKED=1` for a design that intends them), and the ladder stops on them.
  **If a macro comes with its own SPEF** (a block hardened first, `MACROS` with `spef` entries), read the
  `report_parasitic_annotation` lines in the `STAPostPNR` logs: LibreLane reads the top level's SPEF and then each
  macro's with `read_spef -corner ... -path`, and in LibreLane 3.1's pre-releases (OpenSTA 3.1) the second read drops
  the first, so every top-level wire delay is zero and hold looks different from the truth (LibreLane issue #1075,
  open). The unannotated count jumps from hundreds to the whole netlist. LibreLane 3.0.16 makes the same calls with
  OpenSTA 2.7.0; whether it loses the annotation too is not tested here (SRAM22 has no SPEF, so the designs of
  these notes are not affected).
  State your policy with the result, and check every corner at which you report numbers. (Caravel's own timing sign-off,
  `make caravel-sta`, uses the same 3 × 3 grid; `cf precheck` checks no timing.)

**6.3 Reading latch paths.** OpenSTA checks flip-flop-to-latch paths against the latch's opening edge, without time
borrowing. Those paths can show the smallest setup slack of a design, although the latch stays transparent for half a
period.

**6.4 Clock routing at low utilisation.** At low utilisation the router detours clock nets: one core failed hold by
−0.70 ns at 20 %, another needed a 5 ns margin on its controller paths, and a latch write clock had 16 ns latency.
Check clock latency and skew after routing, not only slack.

## 7. Gate-level simulation

**7.1 Icarus with SDF.**
- **Sanitise the SDF** (`tools/sdf_sanitize_for_icarus.py`). Icarus aborts on what it cannot parse. Keep the cell
  `IOPATH`s and:
  - fix the `a::b` triplets and fill empty `()` triplets with 0;
  - rescale a non-ns `(TIMESCALE ...)` to ns, because Icarus up to v13_0 ignores the header (iverilog #947; honoured
    in master since PR #1501, 2026-09-13), which matters for ASAP7;
  - drop `INTERCONNECT` (wire delays) and `TIMINGCHECK`;
  - turn `(COND ...) (IOPATH ...)` into plain `IOPATH`s (Icarus does not support `COND`, iverilog #949);
  - drop `IOPATH`s on bus bits (a macro's `dout[0]`; Icarus cannot parse them, iverilog #509);
  - drop cells left empty.

  The cell delays still include the load of the wires. Timing checks are not simulated (not implemented in Icarus,
  iverilog #945), so violations show up only in STA. Unwrapping `COND` leaves several `IOPATH`s for the same arc on
  clock gates and xor2, xnor2, mux2 and mux4 cells, and Icarus applies the last one. The conditional ones often carry
  an empty, zero-filled rise triplet, which then overrode the real delay: every clock gate of an ASAP7 core ran with
  0 ps rise delay. The sanitiser now drops a repeated `IOPATH` of an arc already seen when one of its triplets is all
  zero (588 lines in that core). Where two non-zero conditional delays remain, the last one applies.
- **Compile** with `-g2012 -gspecify -Ttyp`, in this order:
  1. `primitives.v`;
  2. `tools/sky130_timing_icarus_fixes.v` (defines the include guards `_TIMING_V` and `_TIMING_PP_V` and a no-op
     model of `lpflow_bleeder_1`, whose PDK timing model references `VPWR` without declaring it; not needed for
     zero-delay runs);
  3. the macro model;
  4. `sky130_fd_sc_hd.v`;
  5. stubs for physical-only cells that the model file lacks (`tools/gen_phys_stubs.py`); `sky130_fd_sc_hd.v`
     already defines `fill_1`, `tapvpwrvgnd_1`, `diode_2` and `decap_4`;
  6. the netlist;
  7. the testbench.

  `-ginterconnect` makes no difference, since the sanitiser drops all `INTERCONNECT` lines. Zero-delay runs compile
  the functional models instead, with `-DFUNCTIONAL -DUNIT_DELAY=#1` (their flip-flops use `` `UNIT_DELAY ``, which
  the PDK does not define).
- **Macros** need a simulation model with the output delay built in for annotated runs (`*_tdout.v`), because their
  bus `IOPATH`s are dropped.
- **Count annotation errors on every run** (`SDF ERROR`, `Unable to match ModPath`) and **fail the run** if there are
  any.

**7.2 Activity extraction.**
- **Do not store the waveform.** Dump all levels of the design under test into a FIFO, read by `tools/vcd_toggles.c`.
  It counts per-signal transitions and high time with the rules of OpenSTA's VCD reader: the initial value does not
  count, and a change involving x or z counts half. Start the dump at the measurement window.
- **FIFO deadlock.** If the simulation dies before it opens the dump, `vcd_toggles` waits forever: release the FIFO on
  failure (`tools/reference_flow/gls.sh`). Build `vcd_toggles` once, atomically, before starting parallel runs.
- **Write the net activities after the pin activities** (`tools/toggles_to_activity.py`). With annotated delays,
  Icarus sometimes leaves a cell's output-port variable constant while the net it drives toggles: 657 pins in one
  core, 2 913 in another, costing 0.53 nJ per bin (about 12 %) when the pin commands won. The net's measured activity
  must be the last command. `tools/pin_net_consistency.py` checks it.

**7.3 Testbench and checks.**
- **Compare the gate-level outputs with the RTL outputs** bit for bit over the whole window.
- A missing or empty stimulus must fail: `$readmemh` of a missing file gives an empty stream that "passes".
- Bound every wait (configuration load, clock release, outputs). Count overruns of real-time deadlines.
- **Memories initialised in RTL lose their contents in the flattened netlist** (for example a register file loaded
  from a `.bin`): the flip-flops start at X and poison the datapath. Deposit the initial values in the testbench.

**7.4 Capacity, runtime and the alternatives.**
- 5 000 real-time bins of a 100 000-cell design took 4–9.5 h per session including power.
- **Icarus: thousands of single-bit terms on one wide bus make RTL slow.** Three designs whose simulation views
  built constant tables as one-bit ORs over a wide vector bus (about 29 000 to 140 000 terms) simulated their RTL
  slower than their own synthesised netlist: one took 110 h against 36 h over three sessions. Eleven other designs
  ran their RTL as fast as the netlist or faster, mostly 2 to 5 times. The likely cause is that Icarus wakes every
  reader of a vector net when any of its bits changes. Reproduced on a synthetic test (2026-12-23): 19 200 single-bit
  terms on a 4 096-bit bus ran 8 times slower than the same 64 outputs written as `|(bus & MASK)` (2.1 against
  0.25 s, the same results). Write such tables with a mask and a reduction per output, or with one scalar net per
  line, and time a few thousand steps before a long run.
- **The community treats Icarus SDF simulation as limited.** caravel-cocotb refuses Icarus for SDF-annotated
  gate-level runs and uses CVC or VCS; Open MPW sign-off used CVC (iverilog #746). Our Icarus flow is a measurement
  tool, validated by the bit-exact comparison and zero annotation errors, not a timing sign-off.
- `$sdf_annotate` is O(cells²) in this Icarus (our observation; no published source): hours at 530 000 cells, and
  annotation failed outright on 370–600 k-instance netlists. `tools/icarus_sdf_fast.patch` gives the same toggles
  much faster; it is not installed (it adds a separate `$sdf_annotate_fast` task, loaded with `-m`): ask the maintainer
  through the inbox if you need it.
- **Leave the physical-only cells out of the simulated netlist** (`tools/strip_phys_cells.py`): fill, tap, endcap,
  decap and diode cells have no logic and no SDF delays, but they are most of the instances of a low-utilisation
  layout (306 000 of 345 000 in one latch core at 30 %). With 820 000 of them the annotation of a 129 000-cell core
  ran for over an hour; without them it took 25 min, with 0 annotation errors and bit-exact outputs. On three
  reference designs every power stayed the same to the last digit, and the latch core's simulation took 3 instead of
  26 min; the waveform also lost four supply-pin variables per removed cell. Give OpenSTA the full netlist, so that
  their leakage stays in the power.
- **Workaround for very large netlists:** zero-delay simulation of the whole set, multiplied by a glitch factor
  (annotated over zero-delay energy) measured on an annotated subset or a smaller variant; the sampling error was
  0.4 %. sky130 glitch factors seen: 1.18–1.22 at 5 MHz and 1.13–1.20 at 50 MHz for decoder cores, 1.13–1.93 for
  adder-tree cores, 1.18–1.25 at 67 MHz for a core read through 256:1 multiplexers whose select changes every cycle.
  State which factor was applied.
- **Verilator** with functional models generated from the liberty (`tools/liberty2verilog.py`) handles million-cell
  netlists in minutes, but zero-delay only, so glitch power is lost. Use it for functional checks and zero-delay
  activity, combined with a measured glitch factor.
- **Verilator's VCD scope changed:** 5.027 (OSS CAD Suite 2024-08-07) writes `TOP/tb/dut/...`, 5.053 (2026-10-24)
  `tb/dut/...`. A toggle conversion with a fixed `--scope TOP/...` then matched no pin, all activities were skipped,
  and OpenSTA reported only clock-tree power. Detect the prefix from the toggle file, and fail the measurement when no
  pin activity was annotated (section 10).

## 8. Power with OpenSTA

**8.1 Activities.**
- Read the liberty files, the renamed netlist and the SPEF.
- **Create exactly one clock**, on the clock port, with the period the simulation used, and `set_propagated_clock
  [all_clocks]`, before reading the activities. OpenSTA 2.7 converts per-cycle `-activity` values with the fastest
  clock when the command runs (without a clock it stops with an error), and reads the clock-pin internal power of an
  ideal clock at the ideal clock slew (`set_clock_transition`, default 0), which underestimates it.
  `tools/power_sta.tcl` does both.
- Set `set_power_activity -input -activity 0 -duty 0`: OpenSTA's default for unannotated inputs is 0.1 transitions
  per cycle.
- Then apply the measured per-pin activities, nets last (7.2), and **fail the run if any measured activity was
  lost** (`tools/check_annotation.py <sta out dir> <netlist> <liberty>...`). The raw "not found" list is useless by
  eye: it has millions of expected names (supply pins, internal signals of the cell and macro models such as
  `notifier`, `D_delayed`, `and0_out_X`). The tool counts as lost only names that are signal pins of the instance's
  cell (liberty `pin`/`bus`, not `pg_pin`), instances missing from the netlist (except their supply pins, which carry
  no activity), and top-level names. On real designs: 4–6 million names not found, 0 lost, in 5 s. It also fails
  when no pin activity was annotated at all (a wrong scope, 7.4).
- **OpenSTA version.** The default (LibreLane 3.0.16) has OpenSTA 2.7.0. It stores activities as densities, so the
  `-stop_propagation` trap at the end of 8.2 does not occur (the root-clock overcharge of 8.2 does); it converts
  `-activity` per cycle with the fastest clock and ignores `-clock` (keep one clock, or use `-density`, which is per
  time unit of the liberty, ns on sky130, not per second); and it has `report_activity_annotation`. OpenLane 2.3.10
  builds OpenSTA commit `b5f3a02` (2024-10-02), which reports "2.6.0"; later commits carry the same label. In it,
  `report_activity_annotation` does not exist (added 2025-01-15; a script calling it stops with "invalid command
  name", one that wraps it in `catch` silently checks nothing), `set_clock_sense` is deprecated in favour of
  `set_sense -type clock`, and `read_power_activities` in favour of `read_vcd`.
- `set_power_activity -input` applies to every timing root, including tie-cell outputs: unless a measured activity
  overrides it, a tied-high pin gets the input duty, so a `when` condition on it (a flip-flop's `SET_B`, `RESET_B`)
  reads it as off with `-duty 0` and as half on with OpenSTA's default (OpenSTA issue #539: internal power halved in
  its test case). Fixed in OpenROAD's OpenSTA by PR #425 (2026-10-19), which is neither in 2.7.0 `857316f` nor in
  the OpenSTA `e983e15` that LibreLane 3.1 pins. Annotate the tie-cell outputs from the simulation too.
- Without annotation, OpenSTA propagates activity through logic (vectorless); that overestimates (OpenSTA issue
  #333) and models no glitches. Annotate every pin you can.

**8.2 The root clock network is charged at the full clock rate.** Between the clock port and the first clock gate,
OpenSTA takes the activity from the clock definition, whatever the annotation says.
- A design that stops its clock between computations (running 0.2–1 % of the time) gets a large part of its reported
  power from there: OpenSTA reported 11.73 µW where the true value is 7.40 µW.
- OpenSTA has no option to set a lower activity on the root clock network (`activity cannot be set on clock ports`);
  the correction below is our own method, not a published one.
- **Correction** (`tools/root_clock_correction.py` for sky130, `root_clock_correction_multipdk.py` for any PDK):
  P = P_STA − (1 − d) · P_root, where d is the measured clock duty. Buffers and inverters of the root lose internal
  and switching power; clock gates and other cells clocked directly by the root lose internal power only. The walk
  from the clock port must continue through clock, hold and delay buffers (`clkdlybuf`, `dlygate`, `dlymetal`); both
  tools do (the sky130 one since 2026-10-30). OpenSTA warns "activity cannot be set on clock ports"; that is
  expected.
  - Known bias: both tools remove (1 − d) of the whole internal power of flip-flops clocked by the root, including the
    part their data activity causes, so they over-correct slightly for busy root-clocked registers. For clock gates
    the sky130 tool does the same, while the multi-PDK tool takes the clock-only part from a second power run with all
    data activities zero (its run B).
- The correction is large: 3–10 µW in the designs measured here, 37–81 % of OpenSTA's total. Report P_STA next to the
  corrected P.
- A design whose clock keeps running does not need it.
- **Never stop the clock propagation at the clock gates** (`set_clock_sense -stop_propagation` on clock-gate outputs)
  when the activities come from toggle counts. The annotated activities are per clock cycle, and OpenSTA converts them
  to rates with the clock that reaches each pin. Behind a stopped clock-gate output no clock reaches the downstream
  pins, and the OpenSTA of OpenLane 2.3.10 (`b5f3a02`) then leaves the per-cycle activity unscaled, i.e. reads it as
  transitions per second: their internal and switching power become about 10⁻⁹ of the true value (confirmed in the
  source, `Power.cc` `findClkedActivity`). OpenSTA from 2025-01-17 stores densities and no longer has this trap, but
  the stop is still unnecessary. Flip-flops and the clock tree are not affected, which is why the total still looks
  plausible.
  - Evidence: the same core and toggle file gave a combinational group of 0.25 µW without the stop and 8·10⁻¹¹ W
    with it; energies per bin rose 7–174 % once fixed. A test with VCD-based activity had shown no difference, which
    is why the stop was believed harmless.
  - The loss is not always near total. In a RISC-V SoC the combinational group still showed 12.8 % of the total, but
    about 9 600 of 15 700 logic cells with measured activity reported 0 W; only the first logic level after a
    flip-flop kept its power. Its totals were probably 25–55 % low.
  - The stop is not needed. `sky130_fd_sc_hd__dlclkp` (like the GF180, IHP, NanGate45 and ASAP7 clock gates) carries
    `clock_gating_integrated_cell` in its liberty, so OpenSTA handles the gated subtrees itself. Measured per-pin
    activities on the gated tree override OpenSTA's own estimate for it (whose formula overcounts in our version;
    OpenROAD's OpenSTA PR #425, 2026-10).
  - Check: the combinational group must be a plausible share of the dynamic power: 24–52 % before and 61–76 % after
    the root-clock correction in the decoders measured here. A share near 0 %, or many active logic cells at 0 W in
    the per-instance report, means the activities were lost.

**8.3 Black boxes.** Only physical cells may become black boxes. A macro without its liberty is a black box with zero
power, and scripts that read a liberty "if the file exists" hide that. In the `ms` and `hs` libraries even the antenna
diode has no liberty (section 9.4).

**8.4 SPEF.** Zero `spef line N, net/instance ... not found` warnings (section 5.4). Without SPEF OpenSTA loads the nets with pin capacitances only, and sky130's wire-load tables are tiny: `set_wire_load_model Large` raised a 1.7 mm multiplexer core's energy by 1.8 %, while its SPEF moved the switching share of the busy power from 17 to 57 % (the total +2 to +7 %, as the repair had also resized cells), and its clock tree raised the idle power with a running clock 2.6 times. Report a synthesis netlist's power as such, never as a layout's. Another case: an estimate from a synthesised netlist (zero delay, 100 bins) gave 2.76 µW where the layout measured 7.27 µW; the clock trees (1.92 µW) and 65 115 added cells (19 612 hold cells and 45 503 repair buffers, a quarter of all cells) explain 3.5 of the missing 4.5 µW.

**8.5 Report the energy, not only the power.** Window average power, energy per inference or bin, and a breakdown by
cell class (logic, clock tree, flip-flops, latches, hold cells, repair buffers, macros, leakage) find the cause of a
surprise quickly. Record the clock period actually used in the result file, not a default from a comment.
Orders of magnitude, from 25 layouts of 18 000 to 285 000 cells that stop their clock between bins (drive-1
synthesis, tt): leakage 2.7 to 4.7 nW per 1 000 routed cells; switching energy 0.08 to 0.75 nJ per working clock
cycle; in the designs of about 150 000 to 285 000 cells, logic 30 to 40 % of the power, the clock trees behind the gates 18 to
26 %, leakage 12 to 30 % and hold delay cells 4 to 8 % (the classes overlap: leakage is counted inside each).
`tools/flow_added_power.py` gives the part that the flow added.

**8.6 Reuse a simulation only for identical inputs.** Stamp it with a hash of the netlist, SDF, SPEF, stimulus and
configuration image, leaving out the `*DATE` and `(DATE ...)` header lines, which change on every run. Every script
that skips work must compare the stamp, not test whether an output file exists: an outer script that skipped the
measurement because its result file existed reported a re-hardened design (63 317 cells) with the power of the
previous netlist (65 381 cells).

**8.7 A global (median) activity is not a cross-check.** A flow that applied one median activity to every data net
agreed with the per-pin flow "within 5 %" only because errors cancelled (combinational 0.58 against 1.62 mW, macro
1.52 against 0.22 mW). Compare per-group breakdowns, not totals.

**8.8 State what a power number assumes.** Besides the activity source:
- the SPEF corner (nom, min or max parasitics) used for power;
- the output load and driving cell of the ports (the PDK sets `OUTPUT_CAP_LOAD` 33.4 fF), or that they were zeroed;
- the single liberty corner of leakage (no process spread, no self-heating, no IR drop);
- the corners at which the stated clock period is met; when that is the typical corner only, the failing corners
  and their slack (6.2);
- the simulator and delay model behind any glitch power: glitch counts depend on how the simulator filters pulses
  (inertial or transport), and Icarus differs from commercial tools.

## 9. Special cases

### 9.1 The SRAM22 macro (`sram22_2048x32m8w8`)

**Use the fixed views in `/media/pdk/sram22_sky130_fixed-de0a9a7/`** (upstream `sram22_sky130_macros` `de0a9a7` with
the fixes below; built by `install/patches/fix_sram22.py` in this repository). Older copies in project folders carry
the old 0.04 ns slew limit.

- **Energy counted twice.** The as-generated liberty lists every internal energy once per supply pin and once per
  ground pin, and OpenSTA sums them (474 against 945 µW in one measurement; confirmed in the OpenSTA source, which
  normalises per `related_pg_pin` and then adds them; still so upstream, no upstream issue yet). Use the supply-only
  copies `*_pwr.lib` for power, and the as-generated ones for timing.
- **Read energy weighted with the wrong probability.** The clock-pin internal energy is split by
  `when : "we&ce"`, `"we&!ce"`, `"!we&ce"` (read) and `"!we&!ce"` (`ce&rstb` is the *leakage* condition), and OpenSTA
  weights each with the time-averaged duties of `we` and `ce`. With a gated or stopped macro clock, `ce` is high at
  almost every clock edge but low on average, so each access is counted with a weight close to the clock duty: read
  energy too low by about 1/duty.
  - Fix (`tools/macro_state_correction.py`): duty_cond = (duty − v_idle (1 − d_clk)) / d_clk, where d_clk is the
    fraction of cycles with a macro clock edge and v_idle the pin's value while the clock is stopped. Compare the
    six-decimal duties of the activity file with a tolerance.
  - Effect: +0.27 to 0.58 µW of 7–9 µW in one design, +6.5 % in a dense SRAM core; in a RISC-V SoC the macros' share
    was 1.7 % instead of about 12 %.
- **Layout views.** The GDS needs a `prBoundary` (235/4) on its top cell (LibreLane's Magic step needs it; sram22
  issue #504, declined upstream), and the LEF `OBS` must be on met1 only, so that the grid can reach the met2 supply
  pins. The fixed views have both.
  **The met1-only `OBS` is a fix for measurement; a tapeout must keep signal wires off the macro's met2 itself.**
  The macro has 66 180 shapes on met2 and none on met3 or above, and nothing in the LEF keeps the router away
  from them. In one routed test macro, 5 pieces of signal wire (15 µm) lay on met2 inside a macro's outline, 2
  to 5 µm above its pin row. A check of the layout found them over the macro's own pins only, so there was no
  short, but an LVS that treats the macro as a black box would not see one. Block met2 over every macro in the
  design (`ROUTING_OBSTRUCTIONS`, set back from the pin row). Signal wires on met3 and met4 may cross the macro.
- **Power grid.** `pdn_cfg_sram22.tcl` (`tools/reference_flow/`) must end with
  `add_pdn_connect -grid macro -layers "met2 met4"`, together with `PDN_MACRO_CONNECTIONS: <inst> VPWR VGND vdd vss`.
  That gives zero power-grid violations. Without it, the macro's supply pins stay unconnected: other grid variants
  (`met3 met4` + `met2 met3`) gave 268 000 and 547 000 violations, hidden by
  `ERROR_ON_PDN_VIOLATIONS: false`. Power from OpenSTA is not affected, but the layouts fail 5.2.
- **Put the timing liberties in `MACROS`, one per corner** (`*_tt_025C_1v80`, `*_ss_100C_1v60`, `*_ff_n40C_1v95`),
  so that paths through the macro are timed at every corner. With one liberty under `"*"`, every corner uses the
  typical macro timing. `tools/macro_config.py` writes all three since 2026-10-30.
- **Simulation:** use the functional model for zero-delay runs and the `_tdout` model, with its output delay, for
  annotated runs.
- **Slew limits.** Macro liberties before 2026-09-09 set a default maximum transition of 0.04 ns (sram22 issue #512;
  fixed upstream in sram22_sky130_macros PR #13, now 0.351 ns, and in the fixed views). With the old value, the data
  outputs' own slew (0.5–0.9 ns) violates it; do not gate on max-slew at the data outputs with old views. The
  **clock pin** limit (0.35 ns) is different: a slew of 1.2 ns, or 1.5–2.0 ns when a `dlclkp_2` drives the macro clock
  directly, is a real violation. Buffer the macro clock.
  - **The macro measures slew from 10 to 90 % of the swing, `sky130_fd_sc_hd` from 20 to 80 %.** OpenSTA reports
    and checks a pin's slew in the thresholds of that pin's library, so it multiplies a cell's slew by 4/3 at a macro
    pin (`thresholdAdjust` in its delay calculator). Do not compare slews of macro pins and cell pins directly. The
    0.351 ns limit is the last point of the macro's tables, 0.263 ns in the cells' terms: beyond it the macro's
    timing and clock-pin energy are extrapolated.
  - **At ss no `sky130_fd_sc_hd` cell meets it on the clock pin**, which loads 0.29 pF. The fastest is `clkinv_16`:
    0.30 and 0.32 ns (rise, fall) at `ss_100C_1v60` in the cells' terms, 0.40 and 0.43 ns in the macro's. On one
    layout (2026-11-26), a `clkinv_4` and a `clkinv_16` after the clock gate met the limit at tt and ff (0.27 and
    0.21 ns at the pin) and gave 0.43 ns at ss (0.45 ns with maximum parasitics), against 1.15, 0.85 and 1.83 ns
    with the gate alone. Drive the pin that way, and state the remaining excess at ss with the result.
- **Corners.** Liberties exist for tt 1.8 V 25 °C, ss 1.6 V 100 °C and ff 1.95 V −40 °C only; at any other corner
  (for example `ss_n40C_1v28`, `tt_100C`) the macro becomes a black box.
- **Leakage:** 2.34 µW per instance at tt, however few words are used. A read costs about 15 pJ, a write about 10 pJ,
  an idle clock edge about 1.15 pJ.

### 9.2 Latch memories

Several designs keep weights in latch rows: a staging register in front, one clock gate per row, and the gate opening
one cycle after the last word.
- **Do not waive latch paths in the SDC.** A blanket `set_false_path -from` latches plus a hold waiver at the latch
  data pins hides every latch timing problem, including those of a design that writes latches while it computes.
  Timing all of them cost 53 and 930 extra hold buffers in two designs, and both met timing.
- **Hold buffers at latch inputs** cost area and power in large latch memories. Measure them.
- **LibreLane stops at the lint checker on latch rows written as `always @* if (gate) q = d;`.** Its Verilator lint
  runs with `--Werror-LATCH` (`LINTER_ERROR_ON_LATCH`, default true; OpenLane 2 had the same default). For intended
  latch memories set `LINTER_ERROR_ON_LATCH: false`, which keeps the other lint errors, rather than `RUN_LINTER: false`;
  the latch count after synthesis (4) catches unintended latches.
- **One gated clock per row means many gated clock nets:** set `CTS_APPLY_NDR: none` (5.1).
- **CTS can leave a row clock gate without its clock** (OpenROAD `dcf3613`, LibreLane 3.0.16 and 3.0.17). CTS moves
  every clock gate to the centre of its sinks; when that point is already an instance's location, its H-tree builder
  overwrites one entry and that gate's `CLK` stays unconnected (OpenROAD issue #9816, fixed by PR #9864 on
  2026-03-27, after `dcf3613`). The row is then never written. It hit 3 of 4 layouts of two latch cores with 113 and
  165 row clock gates on one gated clock (one gate each time), and none of the cores with few gates per clock net
  checked so far. Four more designs with 1 189 to 2 861 gates on one clock net hit it, and the retry with fixed
  gates passed each time (in one only together with a 0.4 ns hold margin); a fifth hit it at 28 % on 2027-01-01
  and got past it with fixed gates at 28 % and at 20 %; three designs with 540 to 936 gates
  behind one gate never did. LibreLane stops at its disconnected-pins checker, but only after detailed routing;
  `harden_ladder.sh` stops there too instead of trying a sparser utilisation. Twelve CTS option changes on a failing layout (macro clustering sizes
  and diameters, no sink clustering, balanced levels, no dummy loads, no insertion delay, obstruction awareness on and
  off, one clustering level, no buffer distance, no wire-length repair) all lost the same gate; a macro clustering
  size of 1 lost all 113. **Workaround: place each clock gate at the centre of its sinks and fix it there before CTS**
  (`PRE_CTS_TCL=tools/firm_clock_gates.tcl` with `harden_ladder.sh`): the script makes CTS's move itself, legalises it
  and sets the gates FIRM, and CTS does not move a fixed gate. Both failing layouts then kept every clock, and CTS
  inserted as many clock repeaters as without the workaround. Fixing the gates where global placement left them is not enough: there
  they sat 660 µm on average from the centre of their rows (1.1 mm die), CTS added 200 repeaters on their clock wires,
  global routing detoured 29 clock nets by more than 500 µm (2 without the workaround), and hold failed by 0.36 and 0.49 ns at the
  two utilisations, against 0.06 and 0.09 ns with the gates at the centre (5.1).
  `tools/check_clock_gates.py <netlist>` checks a netlist written after CTS in seconds.
- **Gate latch rows with `dlclkp` instantiated directly** (glitch-free enable, plain name, recognised by the root-clock
  correction).
- **Gate-level simulation does not check latch timing** (timing checks are dropped). STA and the bit-exact comparison
  with the RTL are the only safeguards. A waiver justified by a protocol argument cannot be checked by simulation.
- **Leakage.** Latches leak continuously: 83 000 of 150 000 cells in one all-latch core. Use decap-free fill if latch
  leakage is to be reported.
- **Clock stop.** Latches keep their contents while the clock is stopped, but the write pipeline must drain first: the
  testbench waits, with a bound, for `clk_req` to fall after the last configuration word.

### 9.3 Other PDKs

- **GF180 Icarus models.** The models in `/media/pdk/icarus_sdf_models/` declare edge-sensitive XOR/XNOR paths
  (`(posedge A1 => (ZN:A1))`) and conditional MUX paths, while the SDF has plain `IOPATH A1 ZN`. Every such cell keeps
  a placeholder delay of 1.0 ns: 2 000–5 500 `Unable to match ModPath` errors per run, about 6 % of the cells. Fix the
  models or the sanitiser before using GF180 annotated numbers. GF180 `primitives.v` has no timescale, so compile a
  timescale file first, and initialise `reg notifier`.
- **IHP.** `delayed_*` nets float without timing checks, and ABC's `Q|~Q` reset stays X. Decaps were 94 % of the
  leakage.
- **IHP and ASAP7 have state-dependent clock-pin internal power**, so duties must be conditioned on the clock enable
  as for SRAM22 (+27 % on IHP).
- **ORFS (ASAP7, NanGate45)** writes the same slash names as LibreLane (section 5.4), and its adder techmap gives
  non-equivalent netlists with older Yosys. See `ASAP7_flow_notes.md`.
- **Check annotation and SPEF matching per PDK.** A flow that is clean on sky130 is not automatically clean elsewhere.

### 9.4 Other sky130 standard-cell libraries

These libraries exist only in the old PDK root `/media/pdk/sky130A` (OpenLane 2); the default PDK root has only `hd`
and `hvl` (1.1).

- **`sky130_fd_sc_ms` has no leakage data.** All 376 cells have `cell_leakage_power : 0` and no `leakage_power`
  groups, so a design in `ms` reports leakage for its macros only, and the flow reports `power__leakage__total: 0`.
  Its decaps have no leakage either, so 5.1's decap advice changes nothing there. Leakage of an `ms` design needs
  its `*_pwrlkg.lib` files (three ff corners only: `ff_085C_1v95`, `ff_100C_1v95`, `ff_n40C_1v95`), another library
  or SPICE; say so with the number. (Our observation in the PDK files; no published source.) `hd`,
  `hdll` and `hs` have per-cell leakage; `ls` has state-dependent groups.
- **`ms` and `hs` have no `diode_2` liberty** (skywater-pdk issue #358, open), so antenna diodes become black boxes
  (14 500 in one SoC) and their pin capacitance is missing from switching power.

## 10. Checklist for every measurement

| check | expect |
|---|---|
| `ANNOUNCEMENTS.md` read; tool and PDK versions as in section 1 or as announced | yes |
| on a shared machine: the job ran through the job queue with a realistic `--mem` and a `--time` | yes |
| escaped names (`\` with `.` or `/`) in the synthesis netlist | 0, or renaming (5.4) planned |
| `SDF ERROR` / `Unable to match ModPath` lines in the simulator log | 0, and the run fails otherwise |
| `spef line N, net/instance ... not found` in every OpenSTA log (sign-off and power) | 0 |
| `Creating black box` in the OpenSTA logs | physical cells only (tap, fill, decap, diode) |
| every macro liberty read, at the analysed corner | yes |
| standard-cell leakage in the liberty | non-zero (not `sky130_fd_sc_ms`) |
| decap cells in the fill | none, or their leakage reported separately (5.1) |
| cells the flow inserted (hold and port buffers, diodes) | counted and stated with the result (1.1, 5.1) |
| the synthesis cell list (`SYNTH_EXCLUDED_CELL_FILE`) | `tools/sky130_hd_no_synth_drive1.cells` (remedy A, 5.1), stated with the result |
| an SDC copied from OpenLane 2's `base.sdc` | derating divides by `100.0` (6.1) |
| every SDC exception matched at least one object | yes |
| latches and flip-flops after synthesis | the numbers the RTL declares |
| routing DRC errors, power-grid violations | 0, 0 |
| clock gates without a clock input after CTS (`check_clock_gates.py`, LibreLane's disconnected-pins checker) | 0 (9.2) |
| post-route slew violations at nominal tt (`design__max_slew_violation__count__corner:nom_tt_025C_1v80`) | no jump against the previous flow or version (a jump: weak buffer trees, 1.1) |
| setup and hold at the sign-off corners, with every net's parasitics | met |
| gate-level outputs against RTL outputs | bit-exact over the whole window |
| testbench stimulus | non-empty, every bin or sample accounted for |
| measured activities lost (`check_annotation.py`) | 0, and the run fails otherwise |
| pin activities annotated | more than 0 (a wrong scope prefix silently annotates none), and the run fails otherwise (`check_annotation.py`) |
| clocks in the power script | one, propagated, with the simulated period, created before the activities (8.1) |
| unannotated inputs | `set_power_activity -input -activity 0 -duty 0` (8.1) |
| SRAM22 power | from the `*_pwr.lib` liberties, with the macro-state correction (9.1) |
| pin and net activities of the same net | consistent (net written last) |
| clock duty d used for the root-clock correction | the measured one (clock cycles × period / window) |
| `set_clock_sense -stop_propagation` in the power script | absent |
| combinational group of the power report | a plausible share of the dynamic power, not near 0 %; no active logic cells at 0 W |
| a reference design hardened and measured twice | the same number to the last digit with `PYTHONHASHSEED` fixed and paths of the same lengths; otherwise small differences are possible (11) |

## 11. Reproducibility of the numbers (and of trained networks)

- **Pin versions:** LibreLane version, PDK commit, OSS CAD Suite release, Python packages. Write the tool versions into
  every result file (hardening and measurement summaries alike).
- **Measure with a script that a second person can rerun**, and keep its outputs together with the commit of the
  scripts that produced them. Results that depend on an untracked clone are not reproducible.
- **Content-hash results for reuse** (section 8.6); never reuse across a change of netlist, SDF, SPEF or stimulus.
- **Rerun in the same directory, with Python's string hashing fixed, when a hardening must be reproducible.** OpenROAD
  `dcf3613` (in LibreLane 3.0.16, and in ORFS here) breaks some ties by heap address: detailed placement sorts nets
  for mirroring by wire length alone, and nets of equal length keep the order of an unordered map of pointers
  (`dpl/src/OptMirror.cpp`). Upstream fixed it on 2026-06-02 (PR #10573), with more fixes of this kind from April to
  June (#10085, #10398, #10655, #10656), all after our version. LibreLane's Nix shell turns address randomisation off,
  so the addresses are fixed for a given environment, but two things change them:
  1. LibreLane hands OpenROAD the excluded-cell list (`_PNR_EXCLUDED_CELLS`) in the order of a Python set
     (`steps/openroad.py`, also on upstream main), which Python's hash randomisation changes in every run. One CTS
     step repeated on one and the same placed database gave two layouts, 8 and 7 times in 15 runs: two of 3 495 clock
     buffers mirrored the other way, at equal wire length. With `PYTHONHASHSEED=0` exported before LibreLane starts,
     OpenROAD's environment was the same in every run, and so was the layout. `harden_ladder.sh` and the validation
     flow export it (default 0) since 2026-11-06.
  2. The lengths of the input files' paths. Two seeded hardenings of a latch core, in work directories whose names
     differed in length by one character, were byte-identical up to CTS and broke that tie the two ways. The step
     followed the length of its input directory's path in 33 of 33 runs; the characters, the files and the name of
     the output directory made no difference.

  So a seeded rerun reproduces a hardening to the last digit when its paths have the same lengths (the same
  directory is safest). A run in another directory, account or machine can differ wherever OpenROAD meets such a
  tie, until LibreLane ships an OpenROAD with these fixes (3.1 with 26Q4; check at that upgrade). Often the next step
  erases the difference: here it did, and all four reference designs reproduced their stored numbers to the last
  digit (`validation/README.md`). But not always: three unseeded hardenings of one latch-core configuration ended at
  −0.057, −0.057 and −0.003 ns worst hold at `max_ff`. Expect slacks within a few hundredths of a ns of zero, and with
  them the hold margin the ladder accepts (5.3), to change between such runs. ORFS uses the same OpenROAD here: the
  path lengths should matter there too (not tested), the hash seed does not. A tool started outside the Nix shell,
  with address randomisation on, may differ in every run.
- **For hardware that runs a trained network:**
  - Make training deterministic: fixed seeds, deterministic library settings.
  - Compute statistics in float64; numpy float32 reductions depend on the memory alignment of the array.
  - Train at state widths where nothing saturates, check that the integer model reproduces the trained model
    exactly, and evaluate the circuit's own (saturating) widths with the integer model.
  - Report the spread over at least ten seeds: three seeds suggested a standard deviation of 0.017, ten gave 0.0095.
- **When a measurement surprises you, explain it before publishing it.** Every error in this file was found by asking
  why a number looked odd.

## 12. Tapeout: the installed tool set, and what is not covered

These notes describe a measurement flow, not a tapeout flow. Since 2026-12-23 the reference installation has a second
set of tools for tapeout work, beside the measurement defaults of section 1 (12.1). What a tapeout needs beyond the
tools is listed in 12.2, and most of it is not verified here.

**12.1 The tapeout tool set (smoke-tested, not validated).** It holds the versions that a ChipFoundry shuttle template
and the shuttle's precheck pin. The two sets are separate: nothing in the tapeout set is a default, the measurement
flow and the validation do not use it, and no existing path or link changed when it was installed. Harden and check a
layout for a shuttle with this set. Since 2027-01-01 a project may also take its measurements from it (the header's
"Two flows"); do not mix the two sets in one run. **Measuring the power of a layout that the tapeout set made is
not mixing:** run the gate-level
simulation and the power step of sections 7 and 8 on that layout's own netlist, SDF and SPEF, with the liberty
files of the PDK it was made with (`/media/pdk/sky130_3e0e31d`) and the OpenSTA of the measurement set, and state
all of that with the number (8.8). Such a number describes that layout, with its antenna diodes, fill and
margins; do not compare it with a measurement-set number as if only the design differed.

**The path was run on five layouts of the ChipFoundry flow** (2027-01-01, one 32-bit RISC-V core behind one clock
gate, and the same core with a debug block; ten runs). No SDF annotation error, no SPEF entry without a net, every
measured activity annotated, and the data writes of the netlist equal to the RTL's. Two details: the decap cell of
the `sky130_ef_sc_hd` library has no liberty entry, so OpenSTA makes it a black box and does not count its leakage;
and the antenna diodes show a small negative internal power (−0.03 µW for 10 000 cells), so a sum by kind has a
negative row.

**One core in both flows** (energy per clock cycle, because the layouts have different clocks: 40 ns in the
ChipFoundry flow with the shuttle template's settings, 100 ns in the experimental flow with the settings of 5.1;
`tools/flow_added_power.py --netlist`). This shows where the energy sits in each layout. It is not a comparison of
the tools alone: synthesis settings, margins, utilisation, diodes and port buffers differ too.

| | experimental flow | ChipFoundry flow | ChipFoundry flow, root buffer `clkbuf_4` |
|---|---|---|---|
| at work, pJ | 122.5 | 130.7 | 130.0 |
| clock network | 29.9 | 35.5 | 33.3 |
| dummy loads (cells) | 2.6 (48) | 5.5 (165) | 5.6 (165) |
| CTS delay buffers | 1.2 | none | none |
| hold buffers (cells) | 1.6 (552) | 5.3 (1 062) | 6.1 (1 095) |
| repair buffers | 24.4 | 11.6 | 12.0 |
| waiting, clock gate closed, pJ | 3.39 | 1.80 | 1.38 |
| root clock network while waiting | 2.67 | 1.08 | 0.66 |

- **Waiting, the ChipFoundry layout draws half**, because its clock tree step does not balance latencies and so
  has no delay buffers on the free clock (section 3). The design's own cells draw the same in both while waiting.
- **At work it draws 7 % more here.** Its dummy loads are twice as large (4 % of the core), and its hold buffers
  cost more with the template's margins (0.4 and 0.2 ns against 0.1 ns). Its repair buffers cost half, and its
  design cells 10 pJ more; these could not be separated from the other differences.
- **`CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_4` works in the ChipFoundry flow too:** the waiting energy fell by
  23 %, with DRC and LVS clean. The worst hold slack over nine corners was +0.034 instead of +0.121 ns.
- Its OpenROAD has `-dont_use_dummy_load` and no `-no_insertion_delay`; its `cts.tcl` passes neither.

| what | version | where (reference installation) | pinned by |
|---|---|---|---|
| sky130 PDK | open_pdks `3e0e31dcce8519a7dbb82590346db16d91b7244f` | `PDK_ROOT=/media/pdk/sky130_3e0e31d` | `OPEN_PDKS_COMMIT` of `chipfoundry/openframe_user_project` (`main`, 2026-12-02); the precheck's own CI uses the same |
| sky130 PDK for LVS | open_pdks `6d4d11780c40b20ee63cc98e645307a9bf2b2ab8` | `/media/pdk/sky130_6d4d117` | `OPEN_PDKS_COMMIT_LVS` (the template's `enable-lvs-pdk` target) |
| LibreLane | ChipFoundry's fork `chipfoundry/openlane-2`, tag `CI2511` (commit `15bc034`): LibreLane 2.4.6, OpenROAD `edf00df`, OpenSTA 2.6.0, Yosys 0.46, KLayout 0.29.4, Magic 8.3.489, Netgen 1.5.278 | `/media/hardware_design_tools/librelane-cf-CI2511` (a checkout; `nix develop <path> -c ...`) | `CF_LIBRELANE_TAG` in the template's `openlane/Makefile` |
| cf-precheck | 1.4.0 (PyPI; its Python module `klayout` is 0.29.12) | `/media/hardware_design_tools/cf-precheck-1.4.0`; run it with `tools/cf_precheck.sh` | the latest release, as ChipFoundry's image installs it |
| Magic, Netgen for the precheck | 8.3.471, 1.5.272 (built with the fork's package recipes) | `/media/hardware_design_tools/magic-8.3.471`, `netgen-1.5.272` | `dependencies/Dockerfile` of `chipfoundry/cf-precheck` |
| KLayout for the precheck (since 2026-12-24) | 0.29.12 (from the public Nix binary cache: nixpkgs revision `44a28f2` of 2025-03-21; no compile) | `/media/hardware_design_tools/klayout-0.29.12` | the same Dockerfile |
| cvc_rv | 1.1.7 (`d-m-bailey/cvc`, tag `v1.1.7`) | `/media/hardware_design_tools/cvc-1.1.7/bin` | the same Dockerfile |
| GNU awk | 5.3.2 | `/media/hardware_design_tools/.gcroots/gawk/bin` | needed by the precheck's scripts (below) |
| `cf` and `ipm` (since 2026-12-24) | chipfoundry-cli 2.8.0 (PyPI, 2026-12-04) with cf-ipm 1.3.2 | `/media/hardware_design_tools/chipfoundry-cli-2.8.0/bin` | the template's README (`pip install chipfoundry-cli`, no version given) |

The install steps are in `install/install_2026-12_tapeout.sh`, the checks below in `validation/run_tapeout_check.sh`.
These pins are the template's on 2026-12-02; the pins of the 2027 shuttles are not published. When they are, the new
versions are installed beside these and announced, and this set stays.

How to use it:
- **LibreLane:** `nix develop /media/hardware_design_tools/librelane-cf-CI2511 -c python3 -m librelane --manual-pdk
  --pdk-root /media/pdk/sky130_3e0e31d --pdk sky130A ...`. Always give `--manual-pdk`: without it LibreLane lets ciel
  enable its own PDK version inside the PDK root. Never run `ciel enable` in a shared PDK root: it repoints
  `sky130A` and `sky130B` for everyone (the template's `make pdk-with-ciel` and `make enable-lvs-pdk` do that in the
  project's own `dependencies/pdks`, which is fine). The template's `LIBRELANE_USE_NIX=1` calls
  `nix run github:chipfoundry/openlane-2/CI2511`; that reference is built on the reference installation too.
- **It is LibreLane 2.4.6, not 3.0.16.** The rules, settings and tools of these notes were established on 3.0.16 and
  are not checked on 2.4.6. Its OpenROAD and Yosys are those of OpenLane 2.3.10 (section 1, previous versions).
  What a first project found on it (2026-12-23, each checked in the fork's source):
  - **Its own checks test setup and hold at the typical corners only** (`TIMING_VIOLATION_CORNERS` is `*tt*` for
    sky130, and the hold check has no wider default as in 3.0.16; 6.2). One layout ended with "Flow complete" and
    a `final/` folder while hold failed by 0.083 ns at `max_ff`. Read the per-corner slacks yourself.
  - It has no `CTS_APPLY_NDR` and no `DRT_ANTENNA_REPAIR_ITERS`. Its clock-tree step applies no NDR at all, so
    the `GRT-0273` problem of 5.1 does not arise there.
  - A YAML configuration is stricter than a JSON one: `"1"` or `0` for a Boolean and a string for `DIE_AREA` are
    refused ("Refusing to automatically convert"), because YAML files default to configuration version 2 and JSON
    files to the permissive version 1. The template's JSON files use both forms.
  - A flow that ends with a deferred error (a failed hold check, for instance) writes no `final/metrics.json`;
    the numbers are in the `state_in.json` of the last step.
  - A macro that goes into the OpenFrame wrapper needs `FP_PDN_MULTILAYER: false` (the template writes its old
    name, `"DESIGN_IS_CORE": 0`), so that its own power grid stops at met4.
  - **It applies no timing derate.** The log says "Setting timing derate to: 5%", but `scripts/base.sdc` (lines
    72 and 73) computes `TIME_DERATING_CONSTRAINT / 100` in Tcl with the integer 5, which is 0, so both derates
    are 1. LibreLane 3.0.16 divides by `100.0`; the two files differ in these two lines only. In a hold path of
    a run with the default constraints, the shared clock buffer has the same delay in the launch and the capture
    part, and the clock reconvergence pessimism is 0. The slacks are therefore more optimistic than 3.0.16's
    for the same layout. Measured on three designs: the least hold slack fell from −0.215 to −0.299 ns, from
    +0.111 to +0.107 ns, and from +0.110 ns to between −0.001 and +0.08 ns (the last on paths from the free
    clock into a gated clock, where 1.4 ns of clock path are not shared). Fix that was tried: the design's own
    constraints through `PNR_SDC_FILE` and `SIGNOFF_SDC_FILE`, the text of `base.sdc` with `/ 100.0`.
  - **KLayout's rule check can report `npc.2` where `a21boi_2` abuts a tie cell `conb_1`** (poly-cut shapes
    0.255 µm apart, limit 0.27; one place, counted in the cell and at the top). It depends on the neighbour: 14
    earlier runs with the cell were clean. Magic's check gives 0 there. The precheck's FEOL deck has the same
    rule. With `EXTRA_EXCLUDED_CELLS: ["sky130_fd_sc_hd__a21boi_2"]` the rerun was clean. The PDK's own lists
    already exclude `a21boi_0` and `a21boi_1`. Other cells beside `conb_1` were not tested.
  - **Magic's rule check of the wrapper does not see macros given through `EXTRA_LEFS`** (the template's way):
    with `MAGIC_DRC_USE_GDS: false` it prints "Cell ... couldn't be read" and its "0 items" say nothing about
    the macro.
- **The maintained tools run this flow since 2027-01-01.** `LIBRELANE=/media/hardware_design_tools/librelane-cf-CI2511
  PDK_ROOT=/media/pdk/sky130_3e0e31d` with `tools/harden_ladder.sh` or `validation/flow/validate.sh`.
  - `tools/librelane2_config.py` translates a LibreLane 3 configuration: it renames `PDN_*` to `FP_PDN_*`,
    `DECAP_CELLS`, `GRT_ANTENNA_REPAIR_ITERS` and others, leaves out `DRT_ANTENNA_REPAIR_ITERS: 0` and
    `CTS_APPLY_NDR: none` (2.4.6 has neither the repair nor a clock routing rule), and refuses what it cannot map.
  - The ladder gives steps without their own constraints a copy of `base.sdc` with the derate computed correctly,
    and judges a run that ended on deferred errors from its sign-off metrics. Acceptance is the ladder's own
    check at all nine corners, as on the experimental flow.
  - Sign-off and power use the OpenSTA of the experimental flow on both (2.4.6's OpenSTA 2.6.0 is the one of 1.1
    that loses parasitics of escaped names). The excluded-cell sets are equal on both flows (145 in synthesis,
    59 in place and route). `PL_TIME_DRIVEN` is on by default in 2.4.6; on the probe it changed nothing.
  - **The SRAM22 probe with equal settings in both flows:** 2.4365 µW in the ChipFoundry flow against 2.4417 µW
    (dynamic −5 %), and 6.19 against 11.77 µW before the root-clock correction. Its clock tree has no delay
    buffer and 3 root buffers instead of 6. That is the tool: the experimental flow with no clock routing rule
    and 2.4.6's sink clustering still built 6 root and 3 delay buffers. It has half the repair buffers, and its
    repair sizes up the flip-flops that drive ports (cell area +13 %, 2 slew violations instead of 37). The two
    larger reference designs were in the queue when this was written.
  - What cannot be made equal: the clock routing rule (3.0.16 applies `half` unless told `none`, 2.4.6 has none),
    2.4.6's fixed sink clustering, 3.0.16's setup buffering and buffer removal, pin sizes, and the tools.
- **The `cf` command-line tools** (`/media/hardware_design_tools/chipfoundry-cli-2.8.0/bin/cf`, and `ipm` beside
  it) are installed as the shuttle's instructions ask, and nothing more: only `--version` and `--help` were run
  on the reference installation. Read this before the first use:
  - `cf login`, `cf init` when logged in (it links or creates a project on ChipFoundry's platform), `cf push`,
    `cf submit`, `cf confirm` and every `--remote` option talk to ChipFoundry's servers. They are for the
    project's owner, not for an unattended run. `cf keygen` writes `~/.ssh/chipfoundry-key`; settings go to
    `~/.chipfoundry-cli/`. Every command asks ChipFoundry's server for the newest version (at most every 6 h)
    unless `CF_SKIP_VERSION_CHECK=1` is set.
  - `cf setup` installs into the project folder, with the versions it reads from the template on GitHub at that
    moment: a PDK through `ciel enable` in `dependencies/pdks`, LibreLane from pip in `openlane/venv`, the
    harness, timing scripts and a cocotb environment. That is not the installed set of this section. Use
    `cf setup --dry-run` to see what it would do.
  - `cf precheck` needs Docker (the image `chipfoundry/mpw_precheck:latest`, in which it installs the newest
    cf-precheck at every run). The reference installation has no Docker: use `tools/cf_precheck.sh`.
  - `cf harden` takes Nix when it finds it and runs the fork by its GitHub reference with the PDK of
    `dependencies/pdks`. Not tried here; like every hardening it belongs in the job queue.
  - `ipm install-dep --ip-root ip` fetches the IPs listed in the project's `ip/dependencies.json`. The
    template's wrapper needs `CF_gpio_config` (v1.1.4) from there; without it LibreLane stops with the misleading
    "... is not located any path readable to LibreLane".
- **The template ships its own hardened wrapper** (`gds/openframe_project_wrapper.gds`). When your wrapper run
  fails, a precheck of the project passes all 14 checks on that old layout. Check the date and the content of
  the layout before you believe a pass.
- **Precheck:** `tools/cf_precheck.sh -i <project> -p /media/pdk/sky130_3e0e31d/sky130A -c <harness root>
  [check ...]`, through the job queue. The harness root is a checkout of the harness at the template's tag
  (`chipfoundry/caravel-lite`, `CC2509`) **after `make uncompress` in it**: the XOR check reads the golden wrapper
  layout uncompressed and fails with "Golden wrapper GDS not found" otherwise. The precheck writes into the project
  folder: it uncompresses `gds/*.gds.gz`, removes the archives and writes `.cf/project.json`. Its output-enable
  check also leaves a `default.cvcrc` in the folder the precheck was started from.

What was checked on 2026-12-23 (each through the job queue with 2 threads):
- LibreLane's built-in smoke test passed with the pinned PDK.
- The template's example macro (`user_proj_timer`, 9 659 instances, 25 ns clock) went through the whole flow with the
  template's own configuration in 5 min: setup +12.9 ns, hold +0.43 ns, no routing, Magic or KLayout DRC item, no
  LVS error, no XOR difference, no antenna violation (5 slew, 2 capacitance and 3 fanout warnings).
- **cf-precheck passed all 14 default checks on the OpenFrame project that its own CI checks**
  (`d-m-bailey/openframe_user_project-cf`, branch `CF_gpio_config`, commit `b64a83d`), in 2.5 min, and on the
  template as shipped (commit `0f56ea6`), which upstream's CI does not test. Magic DRC is optional and was not run.

Since 2026-12-24 the wrapper runs the precheck with KLayout 0.29.12, the version of ChipFoundry's image (the first
runs used the 0.29.4 of the LibreLane shell). With it all 14 checks pass again on both projects, and the precheck's
`tools.info` reports KLayout 0.29.12 and Magic 8.3.471. `TAPEOUT_KLAYOUT=none` gives the earlier behaviour. The
tool versions now equal the image's; the operating system and the library builds around them do not, and the
precheck inside `cf precheck` always installs the newest cf-precheck. A local precheck stays a pre-screen: the
shuttle's own run decides.

What cost a failed run, so that you do not repeat it elsewhere:
- **The Magic and Netgen versions decide LVS and the output-enable check.** With the fork's Magic 8.3.489 and Netgen
  1.5.278 both checks failed on the two projects above: 1 683 lines "Pins ... are shorted in cell
  openframe_project_wrapper", "Top level cell failed pin matching", and in the CVC log "could not expand signal
  vccd1". With 8.3.471 and 1.5.272 the result is "Circuits match uniquely". Which of the two tools makes the
  difference was not separated.
- **The precheck's scripts need GNU awk.** Where `awk` is mawk (Ubuntu's default), LVS logs "function gensub never
  defined" and the output-enable check "syntax error at or near {". Both checks failed in that run, but its Magic
  and Netgen were the wrong versions too, so the share of awk in the failure was not separated.
- **cf-precheck 1.4.0 starts KLayout with one thread per CPU of the machine** (`thr=os.cpu_count()`), whatever the
  job declared. The wrapper sets the count (`CF_PRECHECK_THREADS`, else the queue's `JOBQ_THREADS`, else 2) and
  runs the FEOL check with one thread, as upstream's pending 1.4.1 does: KLayout races in deep-mode polygon checks
  with several threads (hangs and crashes, their commit `59e7f40`).
- **Building cvc_rv outside its image:** `configure` looks for `yywrap` in a lex library, does not find one next to
  a flex that is not the system's, and then silently drops flex ("yywrap not found; giving up on flex";
  `cdlScanner.cc: No such file`). The scanner sets `noyywrap`: build with `make LEX=flex LEXLIB=`.
- ChipFoundry's ciel source (`CIEL_DATA_SOURCE=static-web:https://chipfoundry.github.io/ciel-releases`) serves
  `3e0e31d` but not `6d4d117`; ciel's default source has the second.

**12.2 Not covered.** A tapeout on a ChipFoundry shuttle needs, at least, the following. Apart from the tools of
12.1, none of it is set up or verified on the reference installation:
- the full LibreLane flow, not only up to `STAPostPNR` (Magic and KLayout streamout, DRC, LVS), and the shuttle's
  `cf` command-line tools (`cf init`, `cf setup`, `cf gpio-config`, which is required before the precheck), which
  are installed since 2026-12-24 and not tested (12.1);
- what `cf precheck` checks (cf-precheck 1.4.0, 2026-12-04): top-cell name, the GPIO defines in
  `user_defines.v`, power grid, metal density, XOR against the golden wrapper, KLayout FEOL, BEOL, off-grid, metal
  clear-area density, pin labels over drawing and zero-area cells, spike, illegal cell names, OpenRAM macros (below),
  OEB (with the CVC electrical checker), LVS, and since 1.4.0 the ROM images of designs that use the `CF_ROM_SYNC`
  IP. Its sky130 DRC decks follow `sky130-drc-regression-tests` (2026.11.05_01.00 since 1.4.0). Magic DRC is
  optional, and **timing is not checked**;
- **OpenRAM macros are refused** since cf-precheck 1.3.8 (2026-12-01): a GDS cell named `sky130_sram_*` or with
  `openram` in its name fails the design. 1.4.0 exempts by exact name the four cells that SRAM22 reuses as replica
  columns (`sky130_fd_bd_sram__openram_sp_cell_opt1_replica_ce`, `..._opt1_replica_cell`, `..._opt1a_cell`,
  `..._opt1a_replica_ce`). The fixed view of `sram22_2048x32m8w8` (16 820 cells) holds exactly these four and no
  other matching name, so the macro's own GDS passes this check. **A layout that Magic streamed out fails it.**
  LibreLane (2.4.6 and 3.0.16 alike) lets Magic read a macro's GDS as a black box (`read_macro_gds_blackbox` in
  `scripts/magic/common/read.tcl`), and Magic then writes every cell of the macro with a prefix that changes from
  run to run (`D1_`, `DB_`). The exempted names no longer match, and the precheck reports "Found 4 OpenRAM
  cell(s)" (seen on a wrapper with two macros, 2026-12-24). KLayout's stream-out of the same run keeps the names,
  and the XOR between the two layouts shows no difference. **With `PRIMARY_GDSII_STREAMOUT_TOOL: klayout` in
  the macro's and the wrapper's configuration the OpenRAM check passes** (the same wrapper, 2026-12-24): 13 of
  14 checks, and the one failure is the FEOL item below;
- **SRAM22 under the precheck's KLayout decks (the macro alone, 2026-12-23):** BEOL, off-grid, zero-area and
  pin-label checks give no item. FEOL gives one: `lvtn.ENC.2` (n-well enclosure of lvtn, 0.38 µm, coincident edges
  exempt), in the cell `tapped_dff`. The rule entered the deck with its release 2026.11.05_01.00 (cf-precheck
  1.4.0). In that cell the lvtn shapes do not overlap the n-well at all (the intersection is empty), and the rule
  pairs two neighbouring edges 0.25 µm apart, so it looks like a false alarm of the rule. The item is the same with
  KLayout 0.30.7 at 4 threads, with 0.29.4 at 1 thread and with the image's 0.29.12 at 1 thread. The precheck
  counts any item as a failure, so an SRAM22 design fails its FEOL check until ChipFoundry waives or fixes this.
  The optional Magic DRC on the macro was stopped at 14 GB after 13 min, without a result;
- **SRAM22 inside an OpenFrame wrapper (one project's test, 2026-12-24, tapeout set):** a wrapper around a test
  macro with two memories passes 12 of the 14 checks. The two failures are the FEOL item above (now in the cell
  `DB_tapped_dff`, same edges; the design adds none) and the OpenRAM check on Magic's prefixed names. LVS passes
  with the memory extracted as an abstract (`"EXTRACT_ABSTRACT": ["sram22_2048x32m8w8"]` in the project's
  `lvs/openframe_project_wrapper/lvs_config.json`). Times: 42 min for the macro, 85 min for the wrapper, 39 min
  for the precheck (XOR 18, LVS 12), most of it Magic and KLayout reading the memories;
- **Magic and the SRAM22 layout** (the same test). Magic needs about 18 min to read two memories, in each of
  `Magic.StreamOut` and `Magic.WriteLEF`. It prints 94 messages "Unknown layer/datatype in boundary" per read
  (six layer and datatype pairs in pieces of the foundry bit cell), and LibreLane's `MAGIC_CAPTURE_ERRORS`
  (default on) then stops the flow at `Magic.WriteLEF`. With it off the flow goes on, and the XOR of Magic's
  layout against KLayout's shows no difference. `MAGIC_DRC_USE_GDS: false` and `MAGIC_EXT_ABSTRACT_CELLS` keep
  Magic's rule check and extraction on the abstract view; that rule check then gave 964 boxes (610 `nwell.4`
  around the macros, the rest on the macros' pin row), which the precheck's KLayout decks did not confirm. The
  macro grid of 9.1 connects both supplies on 2.4.6 too, with that version's `FP_PDN_*` names;
- **The met2 obstruction of 9.1 works** (the same test, second run): with `ROUTING_OBSTRUCTIONS` on met2 from
  1 µm above each memory's pin row to its top edge, no routed met2 lay over the memories, and routing still
  ended with 0 violations;
- **What the precheck's LVS pass means with the memory abstracted:** both netlists hold the memory instances
  without devices. The CVC step then lists 256 "HI-Z Inputs" (the check still passes): the transistors of the
  64 buffers that the memories' data outputs drive, because a black box drives nothing. A real floating input
  would hide in that list, so read it;
- RTL and gate-level full-chip simulation of the wrapper, with the wrapper's pin order matching the template;
- physical sign-off: Magic and KLayout DRC, netgen LVS, antenna check and repair (diodes on ports), density fill,
  decaps, IR drop; port buffers (5.1). Two open LibreLane issues touch the antenna repair of 3.0.0 to 3.0.17, and so
  3.0.16: the legalisation after diode insertion undoes detailed placement's mirroring (#1071; its reporter measured
  3–4 % more wire and 24–39 % more first-pass routing violations), and the repair after detailed routing reads
  `GRT_ANTENNA_REPAIR_MARGIN`, never `DRT_ANTENNA_REPAIR_MARGIN` (#1070; seen in the installed `drt.tcl`). Neither
  touches a measurement run, which has no antenna repair (5.1);
- multi-corner sign-off (9 corners), which conflicts with SRAM22's three liberties (9.1) and needs a stated policy;
- harness integration (Caravel `user_project_wrapper` or OpenFrame): power pins, GPIO and OEB defaults, pad timing,
  gate-level simulation with pad models;
- macro-first hierarchical hardening (tiles, many-macro power grid, halos, hold and skew at SRAM pins);
- SRAM22 for tapeout: DRC waivers for the macro internals, a justification for any data-output slew waiver, the
  `prBoundary` and `OBS` fixes checked against the precheck, and met2 blocked over every macro (9.1);
- min/max SDF gate-level simulation at the sign-off corners;
- the shuttle's own tool versions when they differ from 12.1: the template still carries the 2025 tags, and the
  shuttle operator announces the pins of each run.

When tapeout work verifies any of this, report it through the inbox.

### Version history

| version | date | change |
|---|---|---|
| 1.0 | 2026-10-24 | first version, from the most thoroughly verified flow of the reference installation plus audits of the others |
| 1.1 | 2026-10-24 | 8.2: stopping clock propagation at the clock gates is wrong (combinational power disappears with toggle-count activities) |
| 2.0 | 2026-10-24 | section 0 rewritten: all heavy jobs go through the shared `jobq` queue. Corrected SRAM22 clock-pin conditions, clock duty and combinational-share ranges, hold-buffer counts, memory figures. New: low-voltage corners, measurement-only settings, decaps and endcaps, `sky130_fd_sc_ms` without leakage, clock-gate fan-out and SRAM clock slew, Icarus capacity and Verilator, pin/net activity order, register initialisation, five checklist lines |
| 2.1 | 2026-10-24 | rules checked against tool sources, documentation and issue trackers; sources added; version-specific behaviour of OpenSTA and Icarus; SRAM22 slew limit fixed upstream; 8.8 what a power number must state; precheck contents |
| 3.0 | 2026-10-24 | only the maintainer edits the notes; findings go to `inbox/` |
| 4.0 | 2026-10-24 | the notes are general: no references to individual projects. Reference tools now live in `flow_notes/tools/` (section 2); fixed SRAM22 views in `/media/pdk` (9.1); broadcast announcements in `ANNOUNCEMENTS.md` |
| 5.0 | 2026-10-24 | **new default versions** (section 1): LibreLane 3.0.16 with open_pdks `8afc834`, OSS CAD Suite 2026-10-24; OpenLane 2 kept for earlier numbers, never with the new PDK; validation results |
| 5.1 | 2026-10-24 | header: which rules are correctness (always) and which are silicon robustness (optional when not taping out); 5.1: default hold margins for measurement-only projects instead of a 0.5 ns overfix |
| 5.2 | 2026-10-25 | from the inbox: timing derating was off in every OpenLane 2 run on sky130 (6.1); OpenSTA 2.7 reads SPEF with escaped names (5.4, checked); `check_annotation.py` fails a run on lost activities (8.1, section 10); pin versions in scripts (1); reference flow now on the default versions (2) |
| 5.3 | 2026-10-25 | the queue's guide for agents moved (section 0) |
| 5.4 | 2026-10-28 | from the inbox: hardening policy and `tools/harden_ladder.sh` (5.3); routability can drop with LibreLane, `PL_TIMING_DRIVEN` (1, 5.7); unmapped-cell check with kept parametrised modules (1); `CTS_APPLY_NDR: none` and zero setup margins for latch memories (5.1); exception names in LibreLane and ORFS (6.1); sanitiser drops zero-filled conditional repeats (7.1); Verilator VCD scope and an annotated-pin check (7.4, 10) |
| 5.5 | 2026-10-29 | from the inbox: LibreLane's antenna repair after detailed routing (`DRT_ANTENNA_REPAIR_ITERS: 0`, 5.1); watchdogs must not count time frozen by the queue (5.3); section 0 follows the queue's current rules (`--time`, freezing, CPU set) |
| 5.6 | 2026-10-29 | from the inbox: `check_annotation.py` no longer fails a decap-free refill with reused toggles (supply pins of renamed fill), 5.1, 8.1 |
| 5.7 | 2026-10-29 | from the inbox: `macro_config.py` writes LibreLane's `PDN_*` names (5.5); the larger cell count with LibreLane comes from OpenROAD's design repair (delay cells as port buffers, almost no downsizing) and post-routing diodes, not from Yosys (1) |
| 6.0 | 2026-10-30 | full review against the installed sources: start-here and silent-error table; history moved to the end; LibreLane migration facts gathered in 1.1, details moved to their sections (unmapped-cell check to 4, OpenSTA 2.7 to 8.1); section 5 is LibreLane. Corrected: sign-off corner defaults and what each tool checks (5.2, 5.3, 6.2); `PNR_CORNERS` alone does not keep the resizer off a low-voltage corner (5.7); the slew limit violated at 1.28 V (5.7); who sets the derating integer (6.1); `report_activity_annotation` in old OpenSTA (8.1); root-clock share, tools and bias (8.2); other sky130 libraries exist only in the old PDK (9.4); the reference flow is not runnable as copied (2). New: port buffers are optional for small IP blocks inside an SoC (5.1, owner's decision); `STA_THREADS` and `-j` (0); one propagated clock with the simulated period before the activities (8.1); `check_annotation.py` fails on zero annotated pins (8.1); macro timing liberties per corner (9.1); zero-delay defines (7.1); seven checklist rows (10) |
| 6.1 | 2026-10-30 | owner's decision: no port buffers and no port diodes for a measurement, both on for a tapeout (5.1, 12). From the inbox: why LibreLane keeps drive-2 cells (the PDK's synthesis list plus OpenROAD `dcf3613` no longer sizing down) and buffers with delay cells, upstream issues, candidate remedies with first numbers (1.1); +20 % / +40 % energy on a logic-dominated core (1.1); drive-2 leakage at 1.28 V (5.7) |
| 6.2 | 2026-10-30 | owner's decision: exclude the delay cells `clkdlybuf4s*` from synthesis and repair (5.1, 1.1) |
| 6.3 | 2026-10-30 | from the inbox: LibreLane's extra buffers come from `repair_design` alone (synthesis buffering off in both versions), CTS defaults changed; first real-core result of remedy A (1.1) |
| 6.4 | 2026-10-30 | from the reference validation: `LINTER_ERROR_ON_LATCH: false` for intended latch memories (9.2) |
| 6.5 | 2026-11-01 | monthly review. Upstream: per-corner metrics are post-route only after `STAPostPNR` (6.2, tools check it); OpenROAD #11653 is not fixed by #11754 and got worse in 26Q4 (5.1); OpenSTA #539 fixed upstream, not in our version (8.1). From the projects: the faulty CPU 0 and crashes before 2026-10-29 (0, 1.1); remedy A measured: −8 % energy at tt, −19 % at 1.28 V, one utilisation step lost (1.1); routability sensitive to small netlist changes (1.1); default hold margins fail hold at ff, the global-routing margin is inactive by default (5.1); crashes and reused tags in the ladder (5.3, tool updated); glob instead of `-regexp` for exceptions (6.1); OpenSTA's Tcl slacks in seconds (6.2, `signoff_sta.tcl` prints ns too); skip on a stamp, not on a file (8.6); a memory figure (0); four silent-error rows |
| 6.6 | 2026-11-03 | from the inbox and the reference validation: the default-margin hold data corrected (3 of 5 layouts, two of them also at tt with maximum parasitics; two cores under the current settings passed) (5.1); delay-cell fanout trees slow the slews: +8–9 % power on two decoders, a slew check (1.1, 10, one silent-error row); LibreLane's `STAPostPNR` equals an own sign-off, its per-corner metrics are usable (5.4, 6.2); the clock NDR and `GRT-0273` on a latch core that did not route (5.1, 9.2) |
| 6.7 | 2026-11-03 | the resizer estimates every corner with the tech LEF's RC, so no repair sees the min/max parasitic spread; what `RUN_POST_GRT_RESIZER_TIMING` does (5.1) |
| 6.8 | 2026-11-03 | from the reference validation: OpenROAD `dcf3613`'s CTS leaves a clock gate without its clock (#9816), the workaround `firm_clock_gates.tcl` (gates placed at the centre of their sinks, then fixed) and the check `check_clock_gates.py`; `harden_ladder.sh` stops on disconnected pins and takes `PRE_CTS_TCL` (5.3, 9.2, 10); a latch core failed hold at ff with the default margins (5.1) |
| 6.9 | 2026-11-03 | the post-GRT repair and a 0.2 ns margin tested on the latch core: the repair found nothing to fix and hold still failed at ff; the margin passed all 9 corners (5.1) |
| 6.10 | 2026-11-06 | from the inbox: remedy B does not remove the slew increase on the decoders (fanout trees of unsized `buf_1`) and alone saves 2–4 % on the adder-tree core (1.1); the hold-buffer metric counts only the last repair step; four more layouts met hold with the defaults; `GRT-0273` on a core with 155 clock gates (5.1); leave the physical-only cells out of the simulation, `tools/strip_phys_cells.py`, one more glitch factor (7.4); a wire-load model is no substitute for SPEF (8.4) |
| 6.11 | 2026-11-06 | 7.4: leaving the physical-only cells out of the simulation checked on the reference designs (same powers, 26 → 3 min) |
| 6.12 | 2026-11-06 | from the inbox: post-GRT hold margin 0.3 ns and 0.5 ns after CTS on a decoder, default margins failed at ff in 7 of 13 layouts (5.1); `RUN_POST_GRT_DESIGN_REPAIR` cuts the slews by two thirds (1.1); own sign-off: take the SDC variables from LibreLane's written SDC or the step's env, not `resolved.json`'s integers (6.2, one silent-error row), one measured derating effect (6.1) |
| 6.13 | 2026-11-06 | the hold-margin rule decided: the defaults, raised in 0.1 ns steps at the same utilisation when hold fails, the margin stated (5.1); `harden_ladder.sh` does it, on LibreLane's slacks or an own sign-off that exits with status 3 (5.3) |
| 6.14 | 2026-11-06 | LibreLane runs are not bit-reproducible: OpenROAD gets the excluded-cell list in a random order; `PYTHONHASHSEED=0` fixed one CTS step (11; 5.1 and checklist 10) |
| 6.15 | 2026-11-06 | the cause found: OpenROAD `dcf3613` breaks a mirroring tie by heap address (fixed upstream, PR #10573); the excluded-cell order and the lengths of the input paths change the addresses. `harden_ladder.sh` and the validation flow fix `PYTHONHASHSEED`; rerun in the same directory; the reference set reproduced to the last digit (11; checklist 10) |
| 6.16 | 2026-11-09 | from the inbox: hold can fail at the low-voltage corner alone (−0.40 ns at `ss_n40C_1v28` on a core that met all 9 standard corners); a 0.3 ns margin after CTS fixed it, 0.2 ns did nothing (`RSZ-0033`, bit-identical layout); that hold repair ran 4.5 h (5.7, 5.3) |
| 6.17 | 2026-11-12 | from the inbox, tested: without the clock routing rule the drive-1 adder-tree netlist still did not route at 40 % (27 234 instead of 88 820 violations), while six other drive-1 cores routed at 40 % (5.1, 1.1); `harden_ladder.sh` stops a hold retry whose repair logs `RSZ-0033` and tries the next margin at once (5.3) |
| 6.18 | 2026-11-14 | from the inbox, reproduced: OSS CAD Suite's Yosys 0.70+219 hangs in `abc` without a terminal when `TMPDIR` has 36+ characters (Yosys #6448, fixed upstream after our build); `COLUMNS=1000`; `YOSYS_MAX_THREADS` (4, 1) |
| 6.19 | 2026-11-22 | from the inbox, measured: remedy A (drive-1 cells in synthesis) is a rule, with `tools/sky130_hd_no_synth_drive1.cells` (owner's decision; 1.1, 5.1, checklist 10); on the reference set −0.2 to −3.7 % power, and a detoured clock net broke hold by 2.9 ns on the latch core (5.3); LibreLane's SDC applies the clock uncertainty to hold too, and where hold delay cells sit matters (6.1); `CTS_ROOT_BUFFER` `clkbuf_4` measured: −6.7 % power, a hold retry, not a rule (5.1); a `Signal 11` crash with CPU 0 fenced (5.3) |
| 6.20 | 2026-11-26 | from the inbox, tested: SRAM22 pins all on one edge, facing away from the cells in `macro_config.py`'s column (a facing floorplan −9.3 % dynamic power on the probe); padding 2 failed legalisation in a macro-on-top floorplan and is not needed (5.5); large constant tables read every cycle need 25 % or less (5.1); `harden_ladder.sh` names the failed step and error of an attempt stopped before sign-off (5.3) |
| 6.21 | 2026-11-26 | from the inbox, checked: the SRAM22 liberty measures slew 10–90 %, the cells 20–80 %; OpenSTA scales by 4/3 at macro pins; the 0.351 ns limit is the end of the macro's tables and cannot be met on the clock pin at ss with any `sky130_fd_sc_hd` cell; an inverter pair meets it at tt and ff (9.1) |
| 6.22 | 2026-11-29 | the repository is public: the notes no longer speak of "this machine"; paths and the job queue are those of the reference installation (README); findings go to `inbox/` there, or to a GitHub issue (header, 0, 1, 2) |
| 6.23 | 2026-12-01 | monthly review, upstream: the two PRs for OpenROAD #11653 were merged after the `26Q4` tag, so LibreLane 3.1's OpenROAD lacks them (5.1); with macro SPEFs, read the annotation report of `STAPostPNR` (LibreLane #1075: 3.1's pre-releases lose the top level's SPEF; 6.2); two open LibreLane issues in the antenna repair of 3.0.x, for tapeouts (#1070, #1071; 12) |
| 6.24 | 2026-12-01 | monthly review, from the projects (each checked against its logs): memory of the measurement job and of hardening by cell count, LibreLane's `*.process_stats.json` (0); OpenROAD buffers a very-high-fanout net as a chain (3); the clock-gate count after synthesis can be lower than the RTL's, and a bare `abc -liberty` probe maps onto isolation cells (4); a setup failure is not a routing failure, a cancelled ladder leaves only `ladder_attempts.tsv`, run times of the repairs after global routing (5.3); unclocked registers pass every slack check (6.2) |
| 6.25 | 2026-12-21 | from the inbox, checked: read tool versions from stdout only (parallel `nix develop` prints to stderr), `head` under `pipefail` (1); the design repair after global routing can use up the hold margin (5.3) |
| 6.26 | 2026-12-23 | from the inbox, checked: CPU contention counts in wall-clock limits (0); many small flip-flop gates in two levels failed hold on a large die (3); a stalled hold repair after global routing (`RSZ-0064`) and a 0.7 ns optimistic estimate (5.3, 5.1); one gate per register file gives every bit a hold cell (6.1); routed cells 1.25–1.5× synthesis (4); Icarus single-bit terms on wide buses, reproduced (7.4); precheck 1.4.0, OpenRAM refusal and the SRAM22 exemption, the OpenFrame template pins (12) |
| 6.27 | 2026-12-23 | new `tools/check_clock_nets.py` (owner's decision): lists the clock-tree pins and nets over the limits at every timing check after CTS and warns before detailed routing; thresholds fitted on 23 layouts (3, 5.3) |
| 6.28 | 2026-12-23 | corrections: the checker flagged clock-gate inputs or register clock pins, 2.3–3.2 h and 70 min before the attempts ended (3, 5.3); the median growth is 32 % over ten layouts (4); the logs cannot separate the load's share of the 50 min (0); `check_clock_nets.py` is a diagnostic, not a checklist item |
| 6.29 | 2026-12-23 | a tapeout tool set beside the measurement tools (owner's decision): the shuttle template's PDK and LibreLane, cf-precheck with the image's Magic and Netgen, cvc_rv; smoke-tested, all 14 precheck checks pass on upstream's CI project (12.1). From the inbox, checked: SRAM22 gives one FEOL item under the precheck's decks (12.2); `harden_ladder.sh` tested only the newest violation count and missed a run, fixed; a routing that settles at a few hundred violations (5.3); `timing__setup_r2r__ws` can be too good (6.2); submit jobs from a clean shell (1) |
| 6.30 | 2026-12-23 | corrections and one replay: the corrected watchdog rule stops none of 55 stored runs that converged, and what a plateau rule may not do (5.3); the skipped count is shown by a replay of the log; the awk errors were not separated from the Magic and Netgen versions (12.1); one job with 13 failed synthesis runs (1) |
| 6.31 | 2026-12-24 | owner's decisions: a watchdog rule for stalled routing in `harden_ladder.sh`, replayed on 307 stored logs (5.3); a frequency met only at the typical corner may be reported when stated with the corner and the failing slack (6.2, 8.8). Tapeout set: the precheck runs with KLayout 0.29.12, and the `cf` and `ipm` commands are installed, with their traps (12.1). From the inbox, checked: one clock gate per register on a small core (routing, hold by construction, a falling-edge register file; 3); the SRAM22 view leaves met2 open to the router (9.1); LibreLane 2.4.6 checks timing at tt only, and other differences (12.1); a layout streamed out by Magic fails the precheck's OpenRAM check, SRAM22 in a wrapper passes 12 of 14 checks, Magic on the SRAM22 layout (12.2) |
| 6.32 | 2026-12-30 | from the inbox, checked: CTS delays the free clock of a gated design with `clkbuf_16` chains, and `CTS_DELAY_BUFFER_DERATE_PCT` does not remove them (3); the shell's `timeout` counts frozen time (0). Tapeout set: LibreLane 2.4.6 applies no timing derate (integer division in `base.sdc`), `npc.2` between `a21boi_2` and `conb_1`, Magic's rule check does not read macros given as `EXTRA_LEFS` (12.1); with KLayout's stream-out a wrapper with SRAM22 passes 13 of 14 precheck checks, the met2 obstruction works, CVC's HI-Z list with an abstracted memory (12.2) |
| 6.33 | 2026-12-30 | owner's decisions, in the tools: `harden_ladder.sh` stops on a setup-only failure and on unclocked pins and writes `ladder.json` after every attempt (5.3); `check_metrics.py` and the ladder reject unclocked register or latch pins (6.2); `macro_config.py` uses cell padding 0 and has the macro-on-top floorplan as an option; the earlier 25 % die growth was 18 % (5.5) |
| 6.34 | 2026-12-30 | corrections: `CTS_DELAY_BUFFER_DERATE_PCT` has no effect because OpenROAD's CTS never reads the value, not because of an integer division (3); the OpenSTA commit of LibreLane 3.1 is `e983e15` |
| 6.35 | 2026-12-30 | LibreLane 3.1.1 is installed as a trial and 3.0.16 stays the default (owner's decision): what is fixed, still present, worse and new in it, the settings that keep a measurement comparable, and the probe's numbers (1.2); `GRT_ANTENNA_REPAIR_ITERS: 0` (5.1); the watchdog also reads the console log (5.3) |
| 6.36 | 2026-12-30 | from the inbox, checked: CTS dummy loads (`clkloadN`) draw 2 to 4 % of a core's power and vary between layouts; `-dont_use_dummy_load` is not passed by LibreLane (3); how to measure the power of a layout made with the tapeout set (12.1) |
| 6.37 | 2026-12-30 | new `tools/flow_added_power.py`: the power of the cells the flow added, by kind. On the stored reference layouts the CTS delay buffers are 15 to 45 % of the power before the root-clock correction, which hides them; `-no_insertion_delay` removed them on the SRAM22 probe (−44 %), larger designs are in the queue (3) |
| 6.38 | 2026-12-30 | `tools/flow_added_power.py` follows the clock by connectivity (`--netlist`, `--clock`) and splits it into root and gated; its total equals OpenSTA's clock group on seven stored runs. Corrected figures for the reference layouts: the delay buffers are nearly all on the root clock, two clock repeaters named `wire*` draw 10 % on the latch core, and what remains after the root-clock correction (3) |
| 6.39 | 2026-12-31 | from the inbox, each number checked against the layouts' own result files: low-power lessons of 25 layouts of one decoder family. CTS delay buffers are a median 59 % of the power before the root-clock correction and 0.7 to 11.9 % after it, and levels of clock gates multiply them; RTL changes that closed the hold failure of the decoder with many small gates, which has three levels of gates, not two; operand isolation, gating by phase, shared decoders, design choices that paid (3); a search over synthesis recipes, cell growth (4); RTL delay cells, latch rows (6.1); a pre-layout estimate, orders of magnitude (8.4, 8.5); more cases of the lost clock (9.2). `tools/flow_added_power.py --in-modules` counts the repair cells inside kept modules |
| 6.40 | 2026-12-31 | measured: the smaller root buffer on the latch core (−4.9 % measured, −50 % before the root-clock correction, no extra hold attempt), and the root buffer and the two CTS switches together on the SRAM22 probe (−64 % before the correction) (3, 5.1) |
| 6.41 | 2027-01-01 | measured: without CTS latency balancing the adder-tree core gains 3.5 %, the latch core fails hold by 2 to 3 ns at 30 %, and the large decoder with three levels of clock gates is accepted; the flow-side remedies on that decoder (no clock NDR, fixed gates) cut its run from 455 to 163 min and its hold failure from 0.50 to 0.09 ns (3); a setup miss of 1.6 fs on a latch design (5.1) |
| 6.42 | 2027-01-01 | corrections to 6.41: the latch core's failures without latency balancing are the detoured clock net of 5.3, traced to the same branch as in the baseline's failing attempt; what the two runs on the large decoder show waits for its control (3). The clock-net checker on 17 later attempts: all 8 failures above 2 ns warned, 2 of 5 small failures, 1 false alarm in 4 passes (5.3) |
| 6.43 | 2027-01-01 | owner's decision: a setup or hold miss below 0.001 ns counts as met in `harden_ladder.sh`, `check_metrics.py` and the validation's sign-off (5.1) |
| 6.44 | 2027-01-01 | owner's decision: two supported flows, the experimental flow (section 1) and the ChipFoundry flow (12.1), and a project may choose (header, 12.1). From the inbox, checked: the power path on layouts of the ChipFoundry flow works, and one core in both flows (12.1); a sparser layout shortens the longest path by 1 to 6 % (5.3) |
| 6.45 | 2027-01-01 | the maintained tools run the ChipFoundry flow: `tools/librelane2_config.py`, derate-correct default constraints and a verdict after deferred errors in `harden_ladder.sh`; the SRAM22 probe with equal settings in both flows (12.1). Owner's decision: the ladder tries one sparser layout when a setup-only miss is below 5 % of the clock period (5.3) |
| 6.46 | 2027-01-01 | the control of the remedy runs on the large decoder repeated the failed run to 0.001 ns: the faster, unstalled routing and the hold gain come from the settings (3). From the inbox, checked against the layout's own files: tie cells inflate the synthesis count (4); a register pair under two clock gates; a gate driving 40 flip-flops unbuffered; one serial engine for a whole network (3) |
| 6.47 | 2027-01-02 | measured on the large decoder: `CTS_ROOT_BUFFER` `clkbuf_4` made hold fail harder, through chains of the weaker delay buffers, while it cut the clock network's power with every gate open by a third (3, 5.1); the setting stays an option. The checker's record with two more attempts (5.3). From the inbox, checked against the layout's own files: skipping silent units in a serial network, a clock gate per pass, constants for shared configuration bits (3); a 245 000-cell design too dense at 28 % (4) |
