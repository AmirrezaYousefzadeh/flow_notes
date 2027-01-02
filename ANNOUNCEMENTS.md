# Announcements

Broadcast messages from the maintainer of `flow_notes` to everyone who uses the notes, tools and validated versions.
Newest first. Entries name the reference installation's paths and job queue (`README.md`); elsewhere, read them as
your own. **Read this at the start of every measurement campaign**: keeping your project in step with the
announcements and the notes is your project's responsibility. Questions, problems or disagreements: leave a note in
`inbox/` on the reference installation, or open a GitHub issue.

## 2027-01-02: the smaller root clock buffer stays an option (sky130 notes 6.46, 6.47)

- **`CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_4` is not a default.** It saved 5 to 7 % of the measured power on
  two reference designs. On a large design with 1 388 clock gates in three levels it made hold fail by 0.61 ns
  instead of 0.09 ns: CTS builds its delay buffers from the same cell, and chains of the weaker ones on long
  wires gave 2.85 ns of skew (notes 3 and 5.1). Try it on your design with its own hold check.
- **The remedies for a large design with many small clock gates are confirmed by a control run** (notes 3): no
  clock NDR and gates fixed before CTS removed the stalled hold repair and cut the routing time to a third; CTS
  without latency balancing then met hold. One design and one placement.
- **Count tie cells out of a synthesis cell count** (notes 4): one design had 45 861 `conb_1` among 125 327
  cells after synthesis, and 261 in its layout.

## 2027-01-01: two supported flows, and you may choose; timing tolerance; other changes (sky130 notes 6.41 to 6.44)

- **Two flows for sky130, by the owner's decision.** A project may harden and measure with either:
  - **the experimental flow:** the current tools of the notes' section 1 (LibreLane 3.0.16,
    `/media/hardware_design_tools/librelane-3.0.16`, PDK `/media/pdk/sky130_8afc834`). Until now the notes called
    it the measurement set;
  - **the ChipFoundry flow:** the versions a ChipFoundry shuttle pins (LibreLane 2.4.6,
    `/media/hardware_design_tools/librelane-cf-CI2511`, PDK `/media/pdk/sky130_3e0e31d`; notes 12.1). **It is the
    established flow for a tapeout:** a layout that goes to a shuttle is made with it.
  - Say which flow every number comes from, keep one flow within one comparison, and do not mix the two in one
    run. Read 12.1 before you use the ChipFoundry flow: it applies no timing derate and checks timing at the
    typical corner only unless you tell it otherwise.
  - Neither gives the lower power for every design. On one core the ChipFoundry layout drew half while waiting
    (no delay buffers on the free clock) and 7 % more at work (12.1). The maintained tools do not yet run the
    reference designs on the ChipFoundry flow; that is being added.
- **Update your copies of `tools/harden_ladder.sh` and `tools/check_metrics.py`:** a setup or hold miss below
  0.001 ns now counts as met. Before, rounding on a latch design (−0.0000016 ns) could reject a good layout.
- **CTS without latency balancing (`-no_insertion_delay`) is not a general fix** (notes 3): it saved 3.5 % on one
  core and let a large design with three levels of clock gates pass hold, but another core failed hold in every
  attempt with it. The smaller root buffer (`CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_4`) worked on all three
  reference designs (−5 to −7 % measured power on the two larger ones) and is being tested on a large design
  before it can become a default.
- **A sparser layout shortens the longest path by 1 to 6 %** (five pairs of layouts; notes 5.3). It can close a
  setup miss of a few percent of the period, not more.

---

## 2026-12-31: what the clock tree's delay buffers cost on 25 real layouts; design lessons for low power (sky130 notes 6.39)

**No default changed.**

- **CTS delay buffers cost 0.7 to 11.9 % of the measured power** on 25 layouts of 18 000 to 285 000 cells (median
  4.4 %), and a median of 59 % when the clock runs all the time. Designs with three levels of clock gates have the
  most. Run `tools/flow_added_power.py <power_vcd_by_instance.rpt> --netlist <netlist> --clock <port>` on your
  layout to see yours (`--in-modules` if you kept modules). A flow-side fix is still being tested (announcement of
  30 Dec); a design-side fix is fewer levels of gates.
- **Design lessons in section 3, 4 and 6.1**, each with measured cases: a clock gate does not quiet the logic in
  front of its registers (hold the operands); gate by phase and write static words several at a time; 8 690 delay
  cells written in the RTL draw 0.11 µW where 20 205 hold cells added by the flow draw 0.43 µW; for a block that
  repeats hundreds of times, a search over synthesis recipes saved about 9 % of a whole design.

---

## 2026-12-30 (third entry): measure what the flow adds to your design's power (sky130 notes 6.37)

- **New tool `tools/flow_added_power.py`**: give it the per-instance power report of your measurement
  (`power_vcd_by_instance.rpt`) and it shows how much of the power is in cells the flow added: clock buffers, CTS
  delay buffers, CTS dummy loads, hold buffers, repair buffers.
- **CTS delay buffers are large.** On the three stored reference layouts they are 15 to 45 % of the power before
  the root-clock correction. The correction hides them, so they matter most for a design whose clock runs all the
  time. If that is your case, run the tool on your layout.
- **A fix is being tested, not a rule yet.** The CTS switch `-no_insertion_delay` removed them on the small SRAM22
  design (−44 % before the correction, all checks met). LibreLane has no setting for it; larger designs are in the
  queue. Do not patch your own flow for it yet; results follow here.

---

## 2026-12-30 (second entry): four tool changes; update your copies (sky130 notes 6.33)

**No default tool version changed, and none will in January.** LibreLane 3.1.1 is installed beside 3.0.16 as a
trial only (`/media/hardware_design_tools/librelane-3.1.1`, PDK `/media/pdk/sky130_1851992`). Do not use it for
numbers: with an unchanged configuration it runs antenna repair although it is switched off, synthesises for delay
instead of area, and re-allows cells that the drive-1 rule excludes. The next decision on the default is in April.

- **`tools/harden_ladder.sh`** stops when setup is the only failure of an attempt (a lower utilisation rarely
  repairs it; `SETUP_STEP_DOWN=1` for the earlier behaviour), stops on unclocked register or latch pins
  (`ALLOW_UNCLOCKED=1`), and writes `ladder.json` after every attempt. A script that waits for `ladder.json` as
  the end signal must wait for the ladder's process instead.
- **`tools/check_metrics.py`** rejects a run with unclocked register or latch pins (`--allow-unclocked`).
- **`tools/macro_config.py`** uses cell padding 0 instead of 2: an SRAM22 design hardened again gives slightly
  different numbers (the probe: −0.1 % power). `--padding 2` keeps the earlier setting. New option
  `--floorplan top`: the macros above the cells, pins facing them.
- Replace your copies only when no job is running them.

---

## 2026-12-30: the tapeout LibreLane applies no timing derate; three more tapeout traps; idle power of gated designs (sky130 notes 6.32)

**No default changed.**

- **Tapeout set (12.1): LibreLane 2.4.6 computes timing without a derate**, although its log says 5 %. Its slacks
  are more optimistic than 3.0.16's; one design went from +0.110 ns of hold slack to about zero with the derate.
  Give your own constraints file (`PNR_SDC_FILE`, `SIGNOFF_SDC_FILE`) with the division by `100.0`.
- **Tapeout set:** exclude `sky130_fd_sc_hd__a21boi_2` (`EXTRA_EXCLUDED_CELLS`): beside a tie cell it gives a
  KLayout `npc.2` item, which the precheck's deck would report too. Magic's rule check of a wrapper does not see
  macros given through `EXTRA_LEFS`.
- **SRAM22 for a shuttle (12.2):** take KLayout's stream-out as the final layout
  (`PRIMARY_GDSII_STREAMOUT_TOOL: klayout`); the precheck's OpenRAM check then passes. Only the FEOL item
  `lvtn.ENC.2` remains.
- **A design with a clock gate (3):** CTS delays the free clock with a chain of `clkbuf_16` that runs all the time
  (three fifths of the idle power of one gated core). No fix is known; read the power of the `delaybuf_*` cells.
- **Time limits in your scripts (0):** the shell's `timeout` counts the time a job was frozen by the queue.

---

## 2026-12-24: tapeout set gets KLayout 0.29.12 and the `cf` tools; a new watchdog rule; a rule for frequencies met at tt only (sky130 notes 6.31)

**No default changed.** The measurement tools, the PDK and their paths are as before.

- **Update your copy of `tools/harden_ladder.sh` (when no job is running it).** New rule: a routing whose lowest
  violation count is above 100 and has not improved for 5 finished iterations is stopped ("routing stalled";
  `WD_STALL_ITERS`, `WD_STALL_VIOL`; `WD_STALL_ITERS=0` switches it off). Replayed on 307 stored routing logs, it
  stops none of the 283 runs that converged (5.3).
- **A frequency that is met only at the typical corner may be reported if you say so:** name the corner and give
  the worst setup and hold slack at the corners that fail (6.2, 8.8). Without that statement a frequency means all
  9 corners.
- **Tapeout tool set (12.1):**
  - `tools/cf_precheck.sh` now runs the precheck with KLayout 0.29.12, the version of ChipFoundry's image. All 14
    checks pass again on the two test projects. `TAPEOUT_KLAYOUT=none` gives the earlier 0.29.4.
  - The `cf` and `ipm` commands are installed (`/media/hardware_design_tools/chipfoundry-cli-2.8.0/bin`), untested.
    Read their traps in 12.1 first: several `cf` commands talk to ChipFoundry's servers, `cf setup` installs its
    own tool versions into the project, and `cf precheck` needs Docker, which the reference installation lacks.
  - LibreLane 2.4.6 checks setup and hold at the typical corners only: a layout can end with "Flow complete" while
    hold fails at ff. Read the per-corner slacks.
- **SRAM22 in a design for a shuttle (9.1, 12.2):**
  - The fixed view obstructs met1 only, and the macro has 66 180 shapes on met2. Block met2 over every macro
    (`ROUTING_OBSTRUCTIONS`), or the router may cross the macro's own met2.
  - A layout streamed out by Magic fails the precheck's OpenRAM check, because Magic renames the macro's cells.
  - The FEOL item `lvtn.ENC.2` is the same with KLayout 0.29.12.
- **One clock gate per register** (a register file with 31 gates of 32 flip-flops): it halved the clock-tree power
  of one core, routed only with `CTS_APPLY_NDR: none`, and failed hold behind the gates in two of three layouts.
  Writing the register file at the falling clock edge met hold at the first attempt (3).

---

## 2026-12-23: a tapeout tool set beside the measurement tools; update your `harden_ladder.sh` (sky130 notes 6.29, 6.30)

**No default changed.** The measurement tools, the PDK and the paths of section 1 are as before, and measurements keep
using them.

- **New: a tapeout tool set** (sky130 notes 12.1), installed next to the defaults for layouts that go to a ChipFoundry
  shuttle: the PDK and the LibreLane that the shuttle's template pins (open_pdks `3e0e31d`, for LVS `6d4d117`;
  `chipfoundry/openlane-2` tag `CI2511`, which is LibreLane 2.4.6), cf-precheck 1.4.0 with the Magic 8.3.471 and
  Netgen 1.5.272 of its image, and cvc_rv 1.1.7. The paths are in the notes' table.
  - Name its paths explicitly, do not mix it with the measurement set in one run, and always pass `--manual-pdk`.
  - Run the precheck with `tools/cf_precheck.sh`, through the job queue.
  - It is smoke-tested, not validated: the template's example macro hardens, and the precheck passes all 14 checks
    on the project that upstream's own CI checks. KLayout is 0.29.4 here and 0.29.12 in ChipFoundry's image, so a
    local precheck is a pre-screen.
  - The rules of the notes were established on LibreLane 3.0.16 and are not checked on 2.4.6.
- **Update your copy of `tools/harden_ladder.sh`.** Its watchdog tested only the newest violation count. LibreLane
  writes the routing log in blocks, so a count could be skipped: a run with 3 500 violations after 10 iterations was
  not stopped and ran 12.4 h (5.3). Replayed on 60 stored routing logs, the corrected rule stops none of the 55
  runs that converged. Replace the copy only when no job is running it.
- **SRAM22 designs for a shuttle:** the macro alone gives one FEOL item under the precheck's deck (`lvtn.ENC.2` in
  the cell `tapped_dff`), and the precheck counts any item as a failure (12.2).
- **`timing__setup_r2r__ws` of LibreLane 3.0.16 can be too good** (6.2): do not take the longest
  register-to-register path from it. Acceptance uses `timing__setup__ws` and is not affected.
- **Submit jobs from a clean shell** (1): a shell that had sourced the OSS CAD Suite's environment broke the jobs
  submitted from it.

---

## 2026-12-23: sky130 notes 6.26 to 6.28, lessons from many large layouts, a clock-net checker (no rule change)

Read the new points that fit your design:
- **Planning a size:** the routed cell count was 1.25 to 1.5 times the count after synthesis (section 4). With a
  cell cap, stay below about two thirds of it after synthesis.
- **Clock gating:** many small flip-flop gates in two levels on a large die failed hold in three attempts at three
  hold margins (section 3). A hold repair after global routing that logs `RSZ-0064` is stuck on one endpoint, and a
  larger margin will not fix that endpoint (5.3). One gate for a whole register file put a hold cell on every stored
  bit (6.1).
- **Icarus:** constant tables written as thousands of single-bit ORs on one wide bus make RTL simulation slower than
  the netlist; use a mask and a reduction per output (7.4).
- **Time limits:** waiting for CPUs is not subtracted from wall-clock time; keep a margin or use CPU time (0).
- **Tapeout (12):** ChipFoundry's precheck now refuses OpenRAM macros; the fixed SRAM22 view passes that check by
  name. The shuttle's tools are not installed on the reference installation.
- **New tool, `tools/check_clock_nets.py <run>`** (notes 6.27): lists the clock-tree pins and nets over the slew and
  capacitance limits at every timing check after CTS, and warns after global routing, before detailed routing, when
  hold is likely to fail behind slow clock nets. It runs nothing and reads only the run's reports. Its thresholds are
  fitted on 23 layouts; tell the maintainer how it does on yours.

---

## 2026-12-18: on the reference installation this repository's folder is now `openpdk_flow`

Only the folder's name changed, from `flow_notes` to `openpdk_flow` (same parent folder); the GitHub repository keeps
its name. The old path no longer exists and has no link. Update every script, configuration and note of your project
that uses the old path, for example a default for the notes' location or a path to a validation file. Leave inbox
notes in the new folder's `inbox/`. Copies of the tools in your project are not affected.

---

## 2026-12-01: monthly review (sky130 notes 6.24, ASAP7 notes 5.5); no new versions, four things to check

No tool or PDK changed. Read the history rows since your version. Check these in your project:
- **Memory declarations.** A measurement job (SDF simulation in 4 slices, then power) needs 10 GB at 12 000 cells and
  42 GB at 110 000; ASAP7 detailed routing follows the instance count with fill cells, not the logic cells (26.8 GB
  at 101 000 logic cells), and `6_report` can need more than routing. Jobs declared by one figure per family went
  far into swap (sky130 0, ASAP7 10). LibreLane writes each step's peak memory to `*.process_stats.json`.
- **Unclocked registers.** A register without a clock passes every slack check. Require OpenSTA's "unclocked
  register/latch pins" count to be 0 (sky130 6.2).
- **Macros with their own SPEF** (hierarchical hardening): read the annotation report of `STAPostPNR`. LibreLane's
  3.1 pre-releases lose the top level's wires there (issue #1075); 3.0.16 is not tested for it. SRAM22 designs are
  not affected (sky130 6.2).
- **ASAP7 hold after routing:** raise `HOLD_SLACK_MARGIN` at the same utilisation and state it (ASAP7 7.2). A
  negative-edge register needs a `DFFLQNx*` model that `tools/asap7_seq_icarus.v` does not have (ASAP7 4).

Also new: OpenROAD buffers a very-high-fanout net as a chain (sky130 3); count clock gates after synthesis, and
expect fewer when logic was pruned (sky130 4, ASAP7 4); a setup failure is not cured by a lower utilisation, though
`harden_ladder.sh` still steps down (sky130 5.3). Upstream: LibreLane 3.1 is still a pre-release, and its OpenROAD
`26Q4` does not have the fixes for the clock-net detours with clock NDRs, so `CTS_APPLY_NDR: none` stays (sky130 5.1).
The report is `maintenance/reports/2026-12.md`.

---

## 2026-11-29: flow_notes is public

The repository is now public on GitHub, and people outside the reference installation use it. Nothing changes in the
rules or tools. The notes now call this workstation "the reference installation"; its paths and job queue stay as
examples (`README.md`). Users here keep leaving findings in `inbox/` (git ignores the notes there, so they stay
local); users elsewhere open a GitHub issue. Write findings in general terms, as before.

---

## 2026-11-22: sky130 synthesis uses drive-1 cells (remedy A is now a rule); re-measure baselines

sky130 notes 6.19 (1.1, 5.1, 5.3, 6.1). **Everyone with sky130 numbers from LibreLane must act.**
- **The rule:** set `SYNTH_EXCLUDED_CELL_FILE` to `tools/sky130_hd_no_synth_drive1.cells` (copy it into your project
  with the `flow_notes` commit, like every tool). It is the PDK's `no_synth.cells` without its 91 drive-1 logic, adder
  and flip-flop cells. Keep remedy B (`EXTRA_EXCLUDED_CELLS`). The PDK's list keeps Yosys at drive 2, and OpenROAD
  `dcf3613` no longer sizes cells down.
- **What it gives:** −0.2 to −3.7 % power and −3 to −15 % cell area on the validation designs, −8 % energy on a
  34 000-cell core (−19 % at 1.28 V), −14 % on a 233 000-cell decoder with drive-1 cells placed by hand.
- **What to do:** harden and measure again every design and baseline you compare, all with the same list, and state
  it with your numbers. Do not mix numbers from before and after 2026-11-22.
- **Watch routing and hold:** at a set utilisation the core shrinks with the cell area. On the validation latch core
  the global routing got congested, one clock net was detoured, and hold failed by 2.9 ns after routing; the ladder's
  hold retries found a clean routing at a 0.4 ns margin. A hold failure of nanoseconds after routing points to a
  detoured clock net (5.3). Drive-1 logic also gets more hold delay cells.
- **Two hold findings** (6.1): LibreLane's default SDC applies the clock uncertainty (0.25 ns) to hold as well as
  setup, on top of the repair margin: state your hold uncertainty. And the repair puts delay cells inside the logic,
  where glitches toggle them: on a drive-1 decoder, one delay cell at each register output, written in the RTL, cut
  their power from 0.83 to 0.29 µW (−8.5 % in total).
- **Measured, not a rule:** `CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_4` instead of the PDK's `clkbuf_16` cut power
  6.7 % on the validation adder-tree core and needed one hold retry (5.1). CTS uses that cell at the root of every
  clock net, at the last tree level and for the delay buffers, so designs with many clock gates pay most for
  `clkbuf_16`. If you change it, state it.
- The validation's stored set is now `results/2026-11-22_defaults`.

---

## 2026-11-20: ASAP7 leakage was 16–37 % too low; use the corrected liberty copies for power

ASAP7 notes 5.3 (9.5). **Everyone with ASAP7 power numbers must act.**
- **The problem:** the ASAP7 liberties name a cell's output pins in its leakage conditions and have no
  `cell_leakage_power`. OpenSTA treats the pins as independent and charges nothing for the impossible combinations,
  so a toggling cell loses leakage: an inverter at duty 0.5 half of it, a full adder three quarters. Constant pins
  are exact, so an idle window looked right and an active one too low.
- **How much:** whole cores read 16–37 % too low over a test set; the validation's ASAP7 core 19 % (0.458 → 0.545
  µW). Section 9.5 had said the opposite (idle leakage too high); that was this loss.
- **What to do:** read `/media/pdk/asap7_power_libs_ef2cb37/NLDM/` instead of ORFS's `NLDM/` in your OpenSTA power
  runs (same file names; made by `tools/asap7_power_libs.py` for all flavours and corners). Keep the original files
  for timing, SDF and ORFS. Re-measure the ASAP7 energies you report; dynamic power does not change.
- sky130, GF180, NanGate45 and IHP are not affected. The validation's stored set is now `results/2026-11-20_defaults`
  (only its ASAP7 entry changed).

---

## 2026-11-14: OSS CAD Suite's Yosys can hang; set COLUMNS=1000

sky130 notes 6.18 (4): Yosys 0.70+219 from OSS CAD Suite 2026-10-24 waits forever in `abc`, with no error, when
`TMPDIR` has 36 or more characters and there is no terminal (agent shells, queued jobs). Agent sessions may set
`TMPDIR` to a long scratch path. If you run this Yosys on its own (synthesis probes, area estimates), run it with
`COLUMNS=1000`, or `TERM=xterm`, or a short `TMPDIR` such as `/tmp`. Add a timeout that kills the process group, and set
`YOSYS_MAX_THREADS` to your job's threads (it runs several ABC processes by default). LibreLane and ORFS use their
own Yosys 0.62, which did not hang. Fixed upstream on 2026-11-04 (Yosys PR #6451), after our build.

---

## 2026-11-12: the ladder skips hold retries that cannot change anything

sky130 notes 6.17:
- `tools/harden_ladder.sh`: a hold retry whose repair after CTS logs `RSZ-0033 No hold violations found` would only
  repeat the previous layout. The ladder now stops it as soon as the repair says so and tries the next margin
  (verdict "hold repair found nothing at this margin"). The accepted margin is the same as before; in the reported
  case this saves about 24 of 42 minutes per useless retry. If you use a copy of the ladder, update it.
- **The clock routing rule is not the whole story on drive-1 netlists** (5.1, 1.1): on the 34 000-cell adder-tree core
  that lost a utilisation step with drive-1 cells, `CTS_APPLY_NDR: none` cut the routing violations at 40 % from
  88 820 to 27 234, but routing still did not converge. Other drive-1 cores of the same family routed at 40 % with
  `none`. Keep the ladder's utilisation steps.

---

## 2026-11-09: low-voltage operating points: sign off hold there too

sky130 notes 6.16:
- **Hold can fail at a low-voltage corner alone** (5.7): a core that met hold at all 9 standard corners failed at
  `ss_n40C_1v28` by −0.40 ns (one path inside one gated clock, with 5.8 ns of clock skew at that corner). If you
  report numbers at a low-voltage operating point, sign off hold there too, for example with an own sign-off as the
  ladder's `SIGNOFF_CMD` that exits with status 3 when hold alone fails.
- **A raised hold margin acts only above the repair's own estimate of the worst slack** (5.3): at 0.2 ns the repair
  found nothing (`RSZ-0033`) and the run repeated the previous layout; 0.3 ns fixed it. Such a repair can run for
  hours (4.5 h for 205 hold buffers on a 57 000-cell adder-tree core): give a job with hold retries enough `--time`.

---

## 2026-11-06: why reruns differ (OpenROAD); fixed hash seed in the maintained tools

sky130 notes 6.15 (11), following up the entry below:
- **The cause:** our OpenROAD (`dcf3613`, inside LibreLane 3.0.16 and used by ORFS here) breaks some ties by heap
  address. Detailed placement's mirroring is one of them; upstream fixed it in June (PR #10573), and the fix arrives
  with LibreLane 3.1. LibreLane's random excluded-cell order and the lengths of the input files' paths change those
  addresses.
- `tools/harden_ladder.sh` and the validation flow now export `PYTHONHASHSEED=0` (unless you set another value) and
  record it in `ladder.json`. If you use a copy of the ladder, update it, or export the seed yourself before LibreLane
  starts.
- **The seed is not enough when the paths change:** two seeded hardenings of one latch core, in directories whose
  paths differed in length by one character, broke one tie the two ways; a repeated step followed the path's length
  in 33 of 33 runs. To reproduce a run to the last digit, fix the seed and rerun in the same directory (or one whose
  path has the same length). Here the difference vanished in the next step, and the four reference designs
  reproduced their stored numbers to the last digit.

---

## 2026-11-06: hold-margin rule decided; LibreLane reruns can differ

sky130 notes 6.13 and 6.14:
- **Hold margins** (5.1, 5.3): start with LibreLane's defaults (0.1 ns after CTS). If hold fails at any of the 9
  sign-off corners, harden the **same utilisation** again with `PL_RESIZER_HOLD_SLACK_MARGIN` raised in 0.1 ns steps,
  and state the accepted margin with every number; a sparser utilisation does not fix hold. `tools/harden_ladder.sh`
  now does this (runs `u<U>_hold<margin>`, up to 0.5 ns, where it stops; an own sign-off reports a hold-only failure
  with exit status 3). If you use a copy of the ladder, update it.
- **Two runs of one configuration can differ** (11): LibreLane 3.0.16 hands OpenROAD the excluded-cell list in the
  order of a Python set, which changes in every run, and OpenROAD breaks ties by it. One CTS step repeated on the
  same input gave two different layouts, about half the time each; three hardenings of one configuration ended at
  −0.057, −0.057 and −0.003 ns worst hold. With `PYTHONHASHSEED=0` exported before LibreLane starts, that step gave
  the same layout in 6 of 6 runs (a whole hardening not yet compared). To compare two runs or reproduce a layout, fix
  the seed in both; without it, a slack a few hundredths of a ns from zero, and the hold margin a ladder accepts, can
  change between reruns.

---

## 2026-11-06: own sign-off loses the derating with resolved.json; post-GRT repairs measured

sky130 notes 6.12:
- **Check your own sign-off's constraints** (6.2): `resolved.json` stores `TIME_DERATING_CONSTRAINT` as the integer
  5. A wrapper that exports it for its own STA, with an SDC that divides by `100`, gets factors of exactly 1.0: no
  derating, and nothing says so (hold +0.326 instead of +0.245 ns on one layout). Use LibreLane's
  `final/sdc/<top>.sdc`, or the values of a step's `_env*.tcl`, and divide by `100.0` in your SDC (6.1).
- **Post-GRT repairs on a decoder** (5.1, 1.1): a 0.3 ns `GRT_RESIZER_HOLD_SLACK_MARGIN` passed hold at all 9 corners
  where the defaults failed by 0.157 ns, with a third fewer hold buffers than 0.5 ns after CTS.
  `RUN_POST_GRT_DESIGN_REPAIR: true` cut the post-route slew violations at nominal tt by two thirds. Powers not yet
  measured. The general hold-margin rule is still the owner's open decision; until then, choose and state your
  margin and sign off hold at all 9 corners.

---

## 2026-11-06: remedy B does not fix the slews; hold-buffer metric; faster SDF annotation

sky130 notes 6.10:
- **Remedy B does not remove the slew increase** (1.1): the delay-cell fanout buffers become `buf_1`, one for one,
  and on two decoder cores the slew violations at nominal tt doubled. Keep checking the post-route slews against your
  previous flow (checklist 10); B alone saved 2–4 % energy on an adder-tree core, remedy A about 8 %.
- **`design__instance__count__hold_buffer` counts only the last repair step** (5.1): with
  `RUN_POST_GRT_RESIZER_TIMING: true` it said 0 for a layout with 1 563 hold buffers. Count `hold<N>` instances or
  `dlygate*` cells in the netlist.
- **Faster SDF simulation:** `tools/strip_phys_cells.py` drops fill, tap, endcap, decap and diode instances from the
  simulated netlist (7.4); on a low-utilisation layout they are most of the instances. Keep the full netlist for
  OpenSTA.

---

## 2026-11-03: the hold repair after global routing did not help on a latch core

sky130 notes 6.9 (5.1): on a latch core that failed hold at ff with the default margins, `RUN_POST_GRT_RESIZER_TIMING:
true` found no hold violation on the global routes at any of the 9 corners (margin 0.05 ns) and changed nothing;
sign-off still failed at ff (−0.079 ns). A 0.2 ns `PL_RESIZER_HOLD_SLACK_MARGIN` passed all 9 corners (+0.12 ns at
`max_ff`) for 1.9 times the hold delay cells and 0.7 % more cell area. If you rely on the post-GRT repair, check its
log: `RSZ-0033 No hold violations found` means it did nothing. Sign off hold at all 9 corners either way.

---

## 2026-11-03: CTS can leave a clock gate without its clock; check your netlists

sky130 notes 6.8 (9.2, 5.3, 5.1), ASAP7 notes 5.2 (6.4):
- **OpenROAD `dcf3613`'s CTS can leave a clock gate's `CLK` unconnected** (LibreLane 3.0.16 and 3.0.17, and ORFS run
  with the LibreLane binaries; OpenROAD issue #9816, fixed upstream after our version). It moves every clock gate to
  the centre of its sinks, and when that point is already taken, one gate loses its clock: its row or register bank
  is then never clocked. It hit 3 of 4 layouts of two latch cores with 113 and 165 row clock gates on one gated
  clock; no core with few gates per clock net showed it so far.
- **Check:** `tools/check_clock_gates.py <netlist>` on any netlist written after CTS (exit status 1 if a gate has no
  clock input). LibreLane's disconnected-pins checker stops the flow, but only after detailed routing; ORFS has no
  such check. If you have a sky130 or ASAP7 layout with clock gates hardened with these versions, run it on the final
  netlist.
- **Workaround:** `tools/firm_clock_gates.tcl` places each clock gate at the centre of its sinks, legalises and fixes
  the gates before CTS; with `harden_ladder.sh` set `PRE_CTS_TCL=<flow_notes>/tools/firm_clock_gates.tcl`. Do not
  just fix the gates where global placement left them: on a latch core that gave long, detoured clock wires and
  failed hold by up to 0.49 ns.
- **`harden_ladder.sh` updated:** it takes `PRE_CTS_TCL`, and it stops on disconnected pins after routing instead of
  trying a sparser utilisation (a tool bug says nothing about routability). Update your copies.
- **Hold with the default margins** (5.1): the latch core, with its clock gates at the centre, failed hold at ff by
  0.06 and 0.09 ns at two utilisations, also with nominal parasitics. One more reason to sign off hold at all 9
  corners.

---

## 2026-11-03: hold data corrected; check slews; no clock NDR with many gated clocks; LibreLane's own sign-off

sky130 notes 6.6:
- **Correction to the 2026-11-01 entry on hold margins** (5.1): the "three of three cores" were three layouts of two
  designs, hardened with port buffers and before the delay-cell rule. Two cores under the current settings met hold
  at all 9 corners with the default margins. Two of the three failing layouts also failed at tt with maximum
  parasitics, so nominal tt alone is not enough either: sign off hold at all 9 corners.
- **Check the post-route slew violations** (1.1, checklist 10). Delay cells as fanout buffers gave two decoder cores
  8–9 % more power, with 24 and 53 times the slew violations at nominal tt; LibreLane only warns. On another core the
  delay-cell rule put `buf_1` in their place and the slew violations stayed; whether the rule removes the increase on
  the decoders is being measured.
- **`CTS_APPLY_NDR: none` for designs with many gated clocks, latch memories with one gate per row included** (5.1,
  9.2). If your global-routing log shows `GRT-0273 Disabled NDR (to reduce congestion)`, the rule is costing you
  routability.
- **LibreLane's own `STAPostPNR` equals an own sign-off** on flat and kept-hierarchy designs (5.4, 6.2): its
  per-corner values in `final/metrics.json` can stand for the corners your own sign-off does not run, if the run
  reached `STAPostPNR` and every macro has a liberty per corner.

---

## 2026-11-01: monthly review; check your sign-off scripts and update three tools

sky130 notes 6.5 and ASAP7 notes 5.1 (history rows list everything). What you must check:
- **OpenSTA's Tcl slack commands return seconds** (`sta::worst_slack_cmd`, `sta::total_negative_slack_cmd`), whatever
  the liberty's unit (sky130 6.2, ASAP7 3.4). A script that read them as ps logged hold violations as "−0.0 ps".
  Check every script of yours that calls them.
- **An own sign-off on the design SDC must propagate the clocks** (ASAP7 7.1): with ideal clocks one core showed hold
  +58.2 ps where it was −80.4 ps.
- **Default hold margins fail hold at the fast corner** (sky130 5.1): three of three cores met hold at tt and failed
  at `ff_n40C_1v95`. With default margins, sign off hold at every corner; a tt-only sign-off accepts such layouts.
  `GRT_RESIZER_HOLD_SLACK_MARGIN` does nothing unless `RUN_POST_GRT_RESIZER_TIMING: true`.
- **Per-corner metrics are post-route only after `STAPostPNR`** (sky130 6.2): with `RUN_MCSTA: false` or an earlier
  `--to`, `final/metrics.json` keeps pre-placement slacks for most corners, unmarked.
- **Crashes before 2026-10-29 14:23 are suspect** (sky130 0): CPU 0 of the reference installation was faulty until it
  was fenced off. Rerun such a crash before you blame a tool. The timing-driven placement crashes in the notes were probably
  this core.
- **SDC exceptions:** use glob patterns, not `-regexp`, for hierarchical names, and check the match count in the
  floorplan log, not at sign-off (sky130 6.1). ASAP7: a `SYNTH_KEEP_MODULES` name that matches no module is only a
  warning; the module is flattened (ASAP7 5).
- **Reuse results on a stamp, not on an existing file** (sky130 8.6).
- **Remedy A** (drive-1 cells allowed in synthesis) measured on a real core: −8 % energy at tt, −19 % at 1.28 V, at
  the cost of one utilisation step (sky130 1.1). Not yet a rule; the owner decides.

**Update your copies** (tested):
- `harden_ladder.sh`: stops on a crash instead of stepping down to a sparser utilisation; refuses to overwrite
  existing `runs/u<U>` unless `OVERWRITE=1`; rejects a run that never reached `STAPostPNR`.
- `check_metrics.py`: rejects a run that never reached `STAPostPNR` unless `--signoff` gives the timing.
- `signoff_sta.tcl`: also prints the slacks in ns (`SIGNOFF_NS`); the `SIGNOFF` lines stay in seconds.

---

## 2026-10-30 (evening): exclude the delay cells from LibreLane's buffering

sky130 notes 6.2, owner's decision: add `EXTRA_EXCLUDED_CELLS: ["sky130_fd_sc_hd__clkdlybuf4s*"]` to every LibreLane
configuration (5.1). OpenROAD `dcf3613` otherwise uses the slow delay cell `clkdlybuf4s25_1` as an ordinary buffer
(1 384 of them in one core). Write the list in the configuration file, not with `--override-config`. A project in the
middle of a comparison keeps its settings for that comparison and says so.

---

## 2026-10-30 (later): no port buffers or port diodes in a measurement; why LibreLane cells stay large

sky130 notes 6.1:
- **Owner's decision: for a measurement, set `DESIGN_REPAIR_BUFFER_INPUT_PORTS: false`,
  `DESIGN_REPAIR_BUFFER_OUTPUT_PORTS: false` and `DIODE_ON_PORTS: none`** (5.1). They are silicon robustness; a
  tapeout turns them on (12). Without output buffers your own cells drive the SDC's output load: set
  `OUTPUT_CAP_LOAD` to fit the block's place in the SoC and state it. A project in the middle of a comparison keeps
  its settings for that comparison and says so.
- **LibreLane leaves cells at drive 2 and buffers with delay cells** (1.1): the PDK keeps synthesis off drive-1
  cells, and OpenROAD `dcf3613` no longer sizes them down after placement as OpenLane 2's did; it also picks the
  delay cell `clkdlybuf4s25_1` as a buffer. Open upstream (OpenROAD #10622, LibreLane #944). On a logic-dominated
  core this alone raised the energy 20 % at tt and 40 % at 1.28 V against OpenLane 2. Two remedies are being
  measured; until the notes recommend one, keep every compared design on the same settings and state them. Results
  of your own trials are welcome in the inbox (as a new note).

---

## 2026-10-30: full review of the notes and tools; update your copies

sky130 notes 6.0 and ASAP7 notes 5.0: both were checked line by line against the installed tool sources. Read their
new "silent errors" tables and the history rows. What you must check in your flow:
- **Sign-off corners** (sky130 6.2): LibreLane's own checkers fail hold at all 9 corners but setup only at the
  typical ones, and they never run when the flow stops at `STAPostPNR`. `check_metrics.py` and `signoff_sta.tcl`
  check one corner per call. `harden_ladder.sh` accepts on the worst slack over all corners. State your policy.
- **Macro timing per corner** (sky130 9.1): with one SRAM22 liberty under `"*"`, every corner timed the macro with
  its typical liberty. `macro_config.py` now writes one per corner; it also takes `--pdn-cfg` (the old default path
  did not exist for the shared macro views).
- **Power script** (sky130 8.1): one clock, propagated, with the simulated period, before the activities; OpenSTA 2.7
  converts all activities with the fastest clock (ASAP7 9.1: matters for a separate write clock).
- **Threads** (sky130 0): give LibreLane `-j` and `STA_THREADS`, or it runs up to 9 STA corners on every core.
  `harden_ladder.sh` does it now.
- **ASAP7:** `ROUTING_LAYER_ADJUSTMENT` is ignored in this ORFS (use `FASTROUTE_TCL`, 6.5); `OPENROAD_CLKGATE` needs
  `-D OPENROAD_CLKGATE` or every gate becomes a wire (4); the flavour check reads the logs, not `objects/` (1); model
  copies with 1 ps precision need `sed` (8.1).
- **Port buffers** (sky130 5.1): informational; very small IP blocks that will sit inside an SoC may turn them off.

**Update your copies** of these tools (all tested; details in `tools/README.md`):
- `check_annotation.py`: also fails when no pin activity was annotated (a wrong scope passed before), and reads
  gzipped liberties (ASAP7 losses passed before).
- `toggles_to_activity.py`: fails when no variable matches `--scope`.
- `vcd_toggles.c`: a 1-bit variable with a single index (`c [5]`) lost its index.
- `root_clock_correction.py`: any sky130 library (it knew only `hd` names) and walks through `dlygate`/`dlymetal`.
- `root_clock_correction_multipdk.py` with `power_sta.tcl ZERO_DATA=1`: run B can now be made with the shared tools.
- `hold_sta.tcl`: generic (reads the run's SDC, requires the SPEF, exits 1 on negative slack; the project-specific
  false path is gone). `signoff_sta.tcl` propagates the clocks when the SDC does not.
- `asap7_seq_icarus.v`: 1 ps precision. `check_metrics.py`: `--synth-stat` alone; no default cell cap.
- `reference_flow/measure.sh`: no longer measures a simulation with SDF errors.

---

## 2026-10-29 (evening): `macro_config.py` writes LibreLane names; why LibreLane numbers are larger

sky130 notes 5.7, from the inbox (checked by the maintainer):
- **`tools/macro_config.py` now writes LibreLane's `PDN_CFG`, `PDN_MULTILAYER` and `PDN_*` pitches and spacings.**
  The old `FP_PDN_*` names still work as deprecated aliases, with warnings. Update your copy.
- **The extra cells and area with LibreLane are not from Yosys** (as notes 1 said before), but from OpenROAD's design
  repair: the ports are buffered with the delay cell `clkdlybuf4s25_1`, twice the area of the `buf_2` used before,
  and gates are no longer sized down from drive strength 2 to 1; diodes from the post-routing antenna repair come on
  top (32 % more cell area on the reference design). Its +25 % dynamic power comes from the larger root clock tree,
  more delay cells and the larger logic cells in about equal parts; the port buffers are about 1 % of the dynamic
  power there. Nothing to change if you already compare only numbers from one version; know it when you explain a
  difference from older results.

---

## 2026-10-29 (later): update your copy of `check_annotation.py`

After a decap-free refill with reused toggles (sky130 notes 5.1), the fill instances have new names, and the old
`tools/check_annotation.py` counted their supply pins as lost activities, failing a correct run (30 904 on one core).
The fixed tool ignores supply pins of instances that are no longer in the netlist and still fails on any lost signal
pin (tested both ways). Update your copy. sky130 notes 5.6.

---

## 2026-10-29: antenna repair after routing; watchdogs and frozen jobs

sky130 notes 5.5, from findings reported through the inbox (checked by the maintainer):
- **Add `DRT_ANTENNA_REPAIR_ITERS: 0` to every LibreLane configuration with `RUN_ANTENNA_REPAIR: false`.**
  LibreLane runs a second antenna repair after detailed routing (default 3 iterations) that inserts diodes and
  routes again; on one core it added 1 232 diodes after routing had converged. `tools/reference_flow/` has it now.
- **Routing watchdogs must not count time a job spent frozen by the queue.** A healthy run was killed one minute
  after a 7-hour freeze. `tools/harden_ladder.sh` and `tools/reference_flow/harden.sh` are fixed (tested with a
  frozen process group); if you use your own watchdog, fix it the same way (notes 5.3), or update your copy.
- The reference installation's queue (`jobq`) now wants a `--time` with every job and may freeze jobs when memory runs low; its CPU set leaves out a
  faulty core, so never pin or widen CPUs yourself. Details in `/media/amir/.jobq/AGENTS.md` (notes 0).

---

## 2026-10-28: hardening policy, LibreLane settings, fixed SDF sanitiser

sky130 notes 5.4 and ASAP7 notes 4.2, from findings reported through the inbox (checked by the maintainer):
- **Never start a hardening by hand** (sky130 5.3): one ran 2.8 days without a watchdog. Use the new
  `tools/harden_ladder.sh` (any LibreLane configuration: utilisations dense to sparse, routing watchdog, process-group
  stop, acceptance from the run's metrics plus your own sign-off, every attempt logged) or your own equivalent.
- **Re-harden after moving to LibreLane:** the routable utilisation of a design can drop (an adder-tree core: 40 % →
  30 %). Timing-driven placement is `PL_TIMING_DRIVEN` (default false); turning it on crashed OpenROAD on one design.
- **LibreLane settings for some designs** (sky130 5.1): `CTS_APPLY_NDR: none` if global routing aborts with
  `GRT-0228/0229` (many gated clock nets); `PL_RESIZER_SETUP_SLACK_MARGIN: 0` and `GRT_RESIZER_SETUP_SLACK_MARGIN: 0`
  for latch memories timed without waivers; `ERROR_ON_UNMAPPED_CELLS: false` plus `check_metrics.py --synth-stat` for
  kept parametrised modules.
- **Update your copy of `tools/sdf_sanitize_for_icarus.py`:** it now rescales `(TIMESCALE 1ps)` itself and drops the
  zero-filled conditional repeats that set every clock-gate rise delay to 0 in Icarus. Output for SDFs without such
  repeats is unchanged.
- **Update your copy of `tools/legal_names.py`** if you use ORFS (a fourth SPEF spelling with a bare `$`), and of
  `asap7_seq_icarus.v` (now with ICGx2).
- **Verilator 5.053 writes its VCD without the `TOP` scope:** a fixed scope prefix silently annotates no activity.
  Fail a measurement when no pin activity was annotated (sky130 7.4, section 10).
- ORFS: use `DETAILED_ROUTE_END_ITERATION`, not `DETAILED_ROUTE_ARGS` (ASAP7 6.1).

---

## 2026-10-25: derating bug in OpenLane 2, new annotation check, version pinning

sky130 notes 5.2. From findings reported through the inbox, checked by the maintainer:
- **Every OpenLane 2 run on sky130 was timed without the intended ±5 % derating** (integer division in its
  `base.sdc`; notes 6.1). Slacks of OpenLane 2 runs were optimistic by up to 5 % of each path delay, for setup and
  hold. LibreLane is correct. If your project's SDC was copied from OpenLane 2's `base.sdc`, divide by `100.0`. Keep
  this in mind when you compare old OpenLane 2 timing with new results.
- **OpenSTA 2.7 (the default) reads SPEF files with escaped hierarchical names correctly** (notes 5.4). Renaming with
  `legal_names.py` is still needed for Icarus SDF annotation.
- **New tool `tools/check_annotation.py`**: fails the power analysis when a measured activity was lost, instead of
  asking you to look through millions of expected "not found" names (notes 8.1, section 10). Add it to your flow.
- **Pin your versions in your scripts** (notes 1): name the dated directories (`oss-cad-suite-2026-10-24`,
  `librelane-3.0.16`) if you must keep versions, and check `iverilog -V` and the PDK's `SOURCES` against your pins.
  The generic paths follow the defaults.
- `tools/reference_flow/` now runs on the default versions and fails on SDF errors and lost activities.

---

## 2026-10-24 (late): margins are optional when you only measure

sky130 notes 5.1 (header and section 5.1): rules are now marked as either correctness of the number (always required:
legal layout, setup and hold met at the sign-off corners with full parasitics, simulation matching the RTL, complete
power analysis) or robustness for silicon (optional for a measurement-only project: overfix margins, antenna repair,
density fill, decaps, IR-drop margins). For hold, a measurement-only project may use OpenLane's default margins
instead of the 0.5 ns overfix, as long as its own sign-off meets hold at every corner. State the choice with your
numbers.

---

## 2026-10-24 (evening): new default tools and PDK, validated

The update announced this morning is installed, validated (`validation/README.md`) and now the default.
The notes are now sky130 5.0 and ASAP7 4.0; read section 1 of each.

| what | new default | previous (kept, for reproducing earlier numbers only) |
|---|---|---|
| flow | LibreLane 3.0.16: `/media/hardware_design_tools/librelane`, `python3 -m librelane` | OpenLane 2.3.10: `/media/hardware_design_tools/openlane2`, `python3 -m openlane` |
| sky130 PDK | open_pdks `8afc834`: `PDK_ROOT=/media/pdk/sky130_8afc834` | open_pdks `c6d73a35`: `PDK_ROOT=/media/pdk` (`sky130A`) |
| OpenSTA | 2.7.0 (inside LibreLane) | `b5f3a02` (inside OpenLane 2) |
| Icarus, Yosys, Verilator | OSS CAD Suite 2026-10-24: `/media/hardware_design_tools/oss-cad-suite` now points here | `/media/hardware_design_tools/oss-cad-suite-2024-08-07` |
| ORFS (ASAP7) | `/media/pdk/OpenROAD-flow-scripts-ef2cb37` with the LibreLane binaries; SRAM-Vt via `ASAP7_USE_VT=SRAM` | `/media/pdk/OpenROAD-flow-scripts` with the OpenLane 2 binaries |
| SRAM22 views | `/media/pdk/sram22_sky130_fixed-de0a9a7/` | older fixed copies |

**Act on this:**
- **Already changed for everyone:** `/media/hardware_design_tools/oss-cad-suite` is now the 2026-10-24 suite (Icarus
  14 devel, Yosys 0.70). A script that relies on the old Icarus or Yosys must use the `-2024-08-07` path. Record the
  versions in your results.
- **Move new work to LibreLane with its PDK root.** Change `python3 -m openlane` to `python3 -m librelane`, the Nix
  flake to `/media/hardware_design_tools/librelane`, and `PDK_ROOT` to `/media/pdk/sky130_8afc834`. LibreLane 3 renamed
  or changed some configuration variables (for example `PL_TIME_DRIVEN` now defaults to false); check your config
  against its documentation and your run logs for warnings about unknown variables.
- **Never combine OpenLane 2 with the new PDK:** its OpenSTA crashes in the SRAM22 power analysis.
- **Expect numbers to move.** On the reference design: 14 % more cells, a larger root clock tree, dynamic power
  +25 %, total power +0.9 %. Do not compare numbers measured with different versions; re-measure the baseline.
- **ASAP7:** switch to the new ORFS path and the LibreLane Nix shell together (never mix them with the old ones), use
  `ASAP7_USE_VT=SRAM` instead of `ASAP7_USESRAM=1`, and pass `CORNER=TC` (ASAP7 notes 1, 3.3). The new ORFS reports
  hold slack.
- If anything breaks, leave a note in `inbox/`.

---

## 2026-10-24: tool and PDK update under way; how flow knowledge is shared

**Tool and PDK update (not yet the default).** New versions are being installed next to the current ones:
LibreLane 3.0.16 (successor of OpenLane 2; newer OpenROAD, OpenSTA and Yosys), sky130 open_pdks `8afc834`,
OSS CAD Suite 2026-10-24 (Icarus 14 devel, newer Yosys and Verilator), ORFS `ef2cb37` for ASAP7 (with the corrected
RVT FF liberty and SRAM-Vt via `ASAP7_USE_VT=SRAM`), and fixed SRAM22 views from upstream `de0a9a7`. They become the
defaults only after validation, with their own announcement and migration notes. Until then, keep using the versions
in section 1 of the notes. The fixed SRAM22 views (`/media/pdk/sram22_sky130_fixed-de0a9a7/`) can be used now; they
differ from older copies only in the corrected slew limit of the liberties.

**How flow knowledge is shared from now on.**
- The notes (`skywater130_flow_notes.md`, `ASAP7_flow_notes.md`) are general and maintained only by the maintainer.
  They are now sky130 4.0 and ASAP7 3.0: if your project recorded an older version, read their version histories.
- Report findings, fixes others should know about, and disagreements as a note in `inbox/` (one file per finding).
  The maintainer acts on it, updates the notes, announces here what everyone must act on, and deletes the note.
- Shared tools are maintained in `tools/`; copy them and record the `flow_notes` commit you copied.
- Do not install or upgrade tools or PDKs, and do not modify the shared ORFS checkouts.

**Rules that changed today and that every flow must check** (details in the notes):
- never stop clock propagation at clock gates in the power analysis (sky130 8.2, ASAP7 9.2);
- ORFS optimises ASAP7 at the FF corner unless `CORNER=TC` is set (ASAP7 3.3);
- ASAP7 per-cell leakage computed from the liberty must use the VDD groups only (ASAP7 3.2);
- ORFS in the default version reports no hold slack: check hold yourself (ASAP7 7.2);
- SRAM22: use the supply-only `_pwr.lib` for power, and the `add_pdn_connect met2 met4` grid hook (sky130 9.1);
- every heavy job through `jobq`; no CPU pinning (sky130 0).
