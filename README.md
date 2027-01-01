# flow_notes

General knowledge for measuring power, energy, area and timing of digital designs with open-source hardware tools:
sky130 with LibreLane, ASAP7 with OpenROAD-flow-scripts, gate-level simulation with Icarus Verilog and power with
OpenSTA. It holds the notes, maintained reference tools, a validation set of four designs, and the record of the tool
and PDK versions the notes were validated with.

**The reference installation.** The notes were written and validated on one shared Linux workstation, called the
reference installation in these files. Paths such as `/media/hardware_design_tools/...` and `/media/pdk/...` are its
paths: elsewhere, substitute your own. Its local rules (a job queue for heavy jobs, section 0 of the sky130 notes)
apply there; on any shared machine similar rules are wise.

**For users:**

| file | read it |
|---|---|
| [ANNOUNCEMENTS.md](ANNOUNCEMENTS.md) | at the start of every measurement campaign: new default versions, changed rules |
| [skywater130_flow_notes.md](skywater130_flow_notes.md) | before any sky130 work (two supported flows: the experimental flow with current tools, and the ChipFoundry flow that a shuttle pins; its header says how to choose): LibreLane hardening, sign-off, Icarus gate-level simulation with SDF, OpenSTA per-pin power, SRAM22, latch memories, other sky130 libraries and PDKs |
| [ASAP7_flow_notes.md](ASAP7_flow_notes.md) | before any ASAP7 work: OpenROAD-flow-scripts, library flavours, corners and units, gate-level simulation, power |
| [tools/](tools/README.md) | maintained reference tools the notes refer to; copy them, and record the commit you copied |
| [validation/](validation/README.md) | the four reference designs, the flow that hardens and measures them, and their stored results |
| [inbox/](inbox/README.md) | to report a finding, a fix or a disagreement (users of the reference installation); everyone else can open a GitHub issue |

Only the maintainer edits anything here. The notes are general and do not refer to individual projects; keeping a
project in step with them and with the announcements is that project's responsibility.

**Maintenance:**

| file | what |
|---|---|
| [UPSTREAM.md](UPSTREAM.md) | the reference installation's versions against upstream, review procedure, upgrade candidates |
| [maintenance/](maintenance/README.md) | the monthly automated review (1st of the month) and its reports |
| [install/](install/) | how each tool and PDK version was installed on the reference installation, and the patches applied |

The maintainer processes the inbox (acts, updates notes or tools, announces, deletes the note) and keeps it empty.
