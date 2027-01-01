# Validation of tool and PDK versions

Every new set of default versions is validated here before it is announced (upgrade policy, `UPSTREAM.md`): the
reference designs are hardened and measured with the new set, and their numbers are compared with the stored set.
The same tools must reproduce a stored set to the last digit; a new set moves the numbers, and the report explains
every difference.

## The reference set (since 2026-10-30)

| design | kind | what it exercises | simulation |
|---|---|---|---|
| `designs/sram_probe` | sky130, one SRAM22 macro, 432 cells after synthesis | macro floorplan and power grid, SRAM22 state correction, root-clock correction | SDF, 200 bins |
| `designs/lmem16` | sky130 latch-memory core, 12 672 latches in 97 rows plus 16 words, 113 row clock gates, no latch waivers | latch timing without waivers, hold at latch inputs, per-row clock gates without clock NDR | SDF, 50 bins |
| `designs/snn2_d` | sky130 adder-tree core, ~34 k cells, 155 clock gates | routing congestion (one netlist of it failed at 40 % with LibreLane, a slightly different one routed), adder trees, glitches | SDF, 25 samples |
| `designs/min32_asap7` | ASAP7 SRAM-Vt core, ~18 k cells | ORFS at TT, own hold check, 1 ps Icarus models, ICG delays, multi-PDK root-clock correction | SDF, 50 bins |

Each directory is a frozen copy (RTL, testbench, stimulus, expected outputs, constraints) with `ORIGIN` (project,
commit, source of every file and every change) and `design.sh` (the contract of `flow/README.md`). The flow in
`flow/` uses only the maintained tools and the notes' settings: LibreLane with the measurement settings of sky130 5.1,
the hardening ladder, a 9-corner own sign-off, bit-exact gate-level simulation, OpenSTA per-pin power with the
corrections; ORFS at TT for ASAP7.

**ChipFoundry flow:** `LIBRELANE=/media/hardware_design_tools/librelane-cf-CI2511 PDK_ROOT=/media/pdk/sky130_3e0e31d flow/validate.sh <label> <design>`; sign-off and power use the default LibreLane's OpenSTA (`STA_LIBRELANE`); `CONFIG_ONLY=1 flow/sky130_harden.sh` checks a design's settings without running the flow. No set of this flow is stored yet.

**Run:** `flow/validate.sh <label>` (one job per design in the job queue, `jobq` on the reference installation; work in `work_<label>/`, not in git), then
`flow/compare.py work_<label> results/<stored set>`; store an accepted set with `--store` into `results/<set>/`.
Budget, with 4 threads per design: the SRAM22 design a few minutes, the ASAP7 core about 15 min, the latch core 40 to
90 min per attempt (about 4 h since remedy A, with two hold retries), the adder-tree core about 2 h; longer when the
machine is busy.
The output load is the PDK's default (`OUTPUT_CAP_LOAD` 33.442 fF, recorded in each `harden.json`), with no port
buffers (sky130 5.1).

**The latch core was replaced on 2026-11-03.** The first set had the source project's 64-neuron core `lmem2g` (50 688 latches,
~158 k cells; still in git at commit `37c170b`). With LibreLane and the default clock NDR it did not route: at 30 %
detailed routing stopped after 27 h at 209 796 violations (7 iterations), at 20 % global routing was still running
after 36 h; the global router had dropped the NDR on 725 clock nets "to reduce congestion" (`GRT-0273`). OpenLane 2
had routed it at 30 %. A set that takes days cannot be rerun after every tool change, so the owner agreed to a
smaller core: `lmem16` is the same RTL and testbench with 16 instead of 64 hidden neurons (`designs/lmem16/ORIGIN`).

`lmem16` also needed two workarounds, both in its `design.sh` and `ORIGIN`:
- Its clock gates are placed at the centre of their rows and fixed before CTS (`FIRM_CLOCK_GATES`). Without this,
  OpenROAD `dcf3613`'s CTS left one row clock gate without its clock (sky130 notes 9.2).
- It uses a 0.2 ns hold margin after CTS, by the owner's decision. With the default 0.1 ns, hold failed at ff
  (sky130 notes 5.1). With remedy A (2026-11-22) the ladder raised it to 0.4 ns: at 0.2 and 0.3 ns the congested
  global routing detoured one clock net, and hold failed by 2.9 and 2.1 ns (sky130 notes 5.3).

## Stored set `results/2026-11-22_defaults`

The current defaults: LibreLane 3.0.16, open_pdks `8afc834`, ORFS `ef2cb37` (ASAP7 SRAM-Vt), OSS CAD Suite 2026-10-24
(Icarus 14), and in sky130 synthesis remedy A (`tools/sky130_hd_no_synth_drive1.cells`, a rule since 2026-11-22, sky130
notes 5.1). Every check passes: DRC 0, setup and hold met (9 corners for sky130), SDF errors 0, testbenches pass.
Every later set is compared with this one.

The three sky130 designs were hardened again with remedy A (label `drv1a`, `PYTHONHASHSEED` 0). `min32_asap7` is the
entry of 2026-11-20 (label `fixlk`): remedy A is a sky130 setting.

| design | accepted utilisation | cells | hold buffers | worst hold | power (window average) | run time |
|---|---|---|---|---|---|---|
| `sram_probe` | 30 % | 601 | 11 | +0.124 ns | 2.445 µW | 1 min |
| `lmem16` | 30 %, hold margin 0.4 ns | 41 711 | 2 664 | +0.092 ns | 0.605 µW (2.42 nJ per bin) | 255 min, 3 attempts |
| `snn2_d` | 30 % | 36 688 | 0 | +0.118 ns | 0.374 µW | 103 min |
| `min32_asap7` | 60 % | 16 667 | (ORFS) | +0.044 ns (TT) | 0.564 µW | 14 min |

Cells exclude tap cells. The powers include leakage and the root-clock correction. Run times are for one queued job
each, with 4 threads, once the job had started.

What remedy A changed against `results/2026-11-20_defaults` (the same tools otherwise):
- Power −0.2 % (`sram_probe`, where the macro's leakage dominates), −3.7 % (`lmem16`) and −2.6 % (`snn2_d`). Leakage
  fell 0.0, 5.7 and 3.1 %, dynamic power 4.5, 2.7 and 2.1 %.
- Cell area −14.7, −2.9 and −5.1 %, with 6.2, 5.9 and 2.8 % more cells. The core shrank 1.4, 11.6 and 7.0 %, since
  the utilisation is relative to the synthesised area.
- `lmem16`: the global-routing overflow tripled (3 735 → 11 755). At the 0.2 ns and 0.3 ns margins one clock net was
  detoured (0.68 and 0.72 pF instead of 0.09 pF), and hold failed after routing by 2.93 and 2.10 ns. The 0.4 ns retry
  routed it normally and passed (sky130 notes 5.3). Its 2 664 hold buffers draw 0.054 µW; the 700 before drew
  0.018 µW.
- `snn2_d` and `sram_probe`: accepted at the first attempt; hold buffers 1 → 0 and 4 → 11.

A trial with `CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_4` on `snn2_d` (label `rbuf4`, not stored) gave −6.7 % power
and needed a hold retry (sky130 notes 5.1).

## Previous set `results/2026-11-20_defaults` (kept)

It is the set of 2026-11-06 (`results/2026-11-06_defaults`, kept) with a new `min32_asap7`. Since 2026-11-20 the ASAP7
power reads the leakage-corrected liberty copies (ASAP7 notes 9.5). The hardening is identical, and internal and
switching power are byte-identical. Leakage rose 19.0 % (0.4577 → 0.5449 µW), so total power rose 18.3 %. The three
sky130 results are unchanged.

| design | accepted utilisation | cells | hold buffers | worst hold | power (window average) | run time |
|---|---|---|---|---|---|---|
| `sram_probe` | 30 % | 566 | 4 | +0.179 ns | 2.450 µW | 1 min |
| `lmem16` | 30 % | 39 390 | 700 | +0.124 ns | 0.628 µW (2.51 nJ per bin) | 119 min |
| `snn2_d` | 30 % | 35 702 | 1 | +0.125 ns | 0.384 µW | 140 min |
| `min32_asap7` | 60 % | 16 667 | (ORFS) | +0.044 ns (TT) | 0.564 µW (2026-11-06: 0.477) | 14 min |

Run times depend on the machine's load and on the flow: a rerun on 2026-11-06 took 1, 41, 110 and 15 min. The stored `lmem16` hardening (91 min, now 39) had run beside another long
job, and the simulations, now without physical-only cells, take under a minute and 4 min instead of 26 and 28.

## Reproducing a stored set

LibreLane's runs are not always bit-identical (sky130 notes 11): OpenROAD `dcf3613` breaks some ties by heap address,
and Python's hash randomisation and the lengths of the paths change the addresses. The flow fixes `PYTHONHASHSEED` (0)
since 2026-11-06; the sets up to 2026-11-20 were hardened before, without it, and the set of 2026-11-22 with it. A seeded rerun on 2026-11-06 (`work_seed0`, a
label as long as the stored set's `trial`) reproduced every number of the four designs to the last digit, and the
design files of every hardening step of the three sky130 designs byte for byte (dates and paths aside). A second
seeded hardening of `lmem16`, in `work_seed0b` (a path one character longer), broke one tie in CTS the other way (two
clock buffers mirrored); the next step erased it, and it too ended on the stored layout. **To compare with a stored
set to the last digit, use a label as long as the stored set's** (5 characters: `drv1a` for the sky130 entries of
2026-11-22, `trial` for those of 2026-11-06, and `fixlk` for the ASAP7 entry): with another length, a tie
can move a number slightly, until LibreLane ships an OpenROAD with the upstream fixes. One unseeded rerun with the
default 0.1 ns margin did not reproduce an earlier one (worst hold −0.003 instead of −0.057 ns).

**The repository's own path counts too.** On 2026-12-18 the reference installation's copy moved to a folder whose
name is 2 characters longer (`flow_notes` → `openpdk_flow`, same parent folder). A 3-character label keeps the work
directories as long as before, but the designs' own files now have longer paths. The stored sets were not hardened
again after the move, so a rerun may differ from them in a tie.

## The tapeout tool set: smoke test (2026-12-23)

The tapeout tool set (sky130 notes 12.1) is not part of the reference set, and no result of it is stored here.
`run_tapeout_check.sh` checks it on public projects, which its `fetch` step clones into `work_tapeout/`:

| step | what runs | result on 2026-12-23 (2 threads each) |
|---|---|---|
| `smoke` | LibreLane 2.4.6's built-in example with open_pdks `3e0e31d` | passed, 1.5 min |
| `timer` | the shuttle template's example macro `user_proj_timer` with the template's configuration, whole flow | 9 659 instances, setup +12.9 ns, hold +0.43 ns, no DRC, LVS, XOR or antenna item, 5 min |
| `precheck` | cf-precheck 1.4.0, all 14 default checks, on the OpenFrame project that upstream's CI checks (`d-m-bailey/openframe_user_project-cf`, `b64a83d`) | 14 of 14 pass, 2.5 min |
| `precheck` with `PROJECT=template` | the same on the template as shipped (`0f56ea6`) | 14 of 14 pass, 3 min |
| `feol <gds>` | the precheck's FEOL deck on one layout, one thread | the fixed SRAM22 macro: 1 item (`lvtn.ENC.2`), 3.5 min |

On 2026-12-24 the precheck's KLayout became 0.29.12, the version of ChipFoundry's image (the runs above used the
0.29.4 of the LibreLane shell). Repeated with it: 14 of 14 checks pass on both projects (2.5 min each, `tools.info`:
KLayout 0.29.12, Magic 8.3.471), and the SRAM22 macro gives the same single FEOL item with the same edge pair.

With the Magic 8.3.489 and Netgen 1.5.278 of the LibreLane shell, LVS and the output-enable check failed on both
projects; they pass with the 8.3.471 and 1.5.272 of the precheck's image. This is a smoke test: the set runs and
reproduces upstream's own test. It is not a validation, and no design of the reference set was hardened with it.

## Previous procedure

Until 2026-10-29 only the SRAM22 design was validated, with a private copy of its project's flow and ORFS's own
`gcd` example (`run_orfs_check.sh`). Its summaries are in `results/old`, `results/new`, `results/openlane2_newpdk`
and `results/orfs_gcd_*`. The private copy and its script (`run_validation.sh`) were removed on 2026-12-24; the
script is in the git history.

## 2026-10-24: LibreLane 3.0.16, open_pdks 8afc834, OSS CAD Suite 2026-10-24, ORFS ef2cb37

| quantity | old (OpenLane 2.3.10, open_pdks c6d73a35, Icarus 13) | new (LibreLane 3.0.16, open_pdks 8afc834, Icarus 14) |
|---|---|---|
| hardening | accepted at 30 %, DRC 0, power grid 0 | accepted at 30 %, DRC 0, power grid 0 |
| cells / cell area | 727 / 6 332 µm² | 828 / 8 356 µm² (OpenROAD's design repair, see below) |
| setup / hold slack (own sign-off, TT) | 118.04 / 0.95 ns | 117.31 / 1.13 ns |
| antenna-violating nets | 11 | 0 |
| unmatched SPEF entries, SDF errors | 0, 0 | 0, 0 |
| gate-level vs RTL | bit-exact, real time met | bit-exact, real time met |
| root clock tree | 4 buffers | 10 buffers |
| P_STA / removed by root-clock correction | 6.165 / 3.731 µW | 12.863 / 10.407 µW |
| dynamic power | 0.0900 µW | 0.1120 µW (+25 %) |
| leakage | 2.3435 µW | 2.3440 µW |
| **total power** | **2.4334 µW** | **2.4560 µW (+0.9 %)** |

- The old set reproduces itself to the last digit (2.433446750552603 µW in two runs).
- **Where the extra cells come from** (checked 2026-10-29 step by step on an equivalent LibreLane run of the same
  design, 836 cells): not synthesis (431 cells with Yosys 0.62, 434 with 0.46), but OpenROAD's design repair after
  global placement. The new OpenROAD buffers the ports with the delay cell `clkdlybuf4s25_1` (121 of 122 port
  buffers, 10 µm² each; the old one used mostly `buf_2`, 5 µm²) and resizes 1 instance instead of 509, so cells keep Yosys's drive strength 2
  instead of being sized down to 1 (167 instead of 397 drive-1 cells after the repair). LibreLane's antenna repair
  after detailed routing adds 102 diodes (OpenLane 2: 55); that run predates `DRT_ANTENNA_REPAIR_ITERS: 0`, and so
  does this validation, whose new column includes those diodes.
- **Where the extra dynamic power comes from** (+22 nW; per-instance power reports of the old and new runs, after the
  root-clock correction): the root clock tree with 10 instead of 4 buffers +9 nW, delay cells +7.5 nW, logic at drive
  strength 2 +7 nW, port buffers +1 nW (1.3 of 112 nW), other buffers −3 nW, diodes about 0.
- **OpenLane 2.3.10 with the new PDK fails:** hardening is identical to the old set, but its OpenSTA (`b5f3a02`)
  crashes with a segmentation fault in the SRAM22-conditioned power run, reproducibly (the liberty files are
  identical; the SPEF extracted with the new PDK's RC data differs). The same OpenSTA also crashed on the new
  LibreLane netlist. Hence `/media/pdk/sky130A` stays on the old PDK for OpenLane 2.
- ORFS `ef2cb37` with the LibreLane binaries: `gcd` routes DRC-clean in RVT and SRAM-Vt at TT, with the TT liberties
  (`*_SRAMVT_TT_*` for SRAM-Vt), and reports hold slack. Setup is negative at TT because `gcd`'s 310 ps clock is set
  for the FF corner.
