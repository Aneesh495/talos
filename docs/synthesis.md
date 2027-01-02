# Talos FPGA and ASIC Synthesis Guide

Talos is authored in strict, synthesizable VHDL-2008. The RTL uses explicit reset semantics and registered BRAM interfaces. Synthesis compatibility and combinational path balance must be established by actual tool runs rather than inferred from simulation.

---

## 1. Synthesis status

The repository contains VHDL-2008 RTL and a topologically ordered source manifest at `tools/harness/rtl.f`. NVC simulation is verified by CI. No current Vivado, Quartus, or GHDL/Yosys device synthesis, place-and-route, timing-closure, or utilization report is archived here; frequencies and resource figures should not be inferred from the architectural dimensions.

A real FPGA experiment should record exact source SHA, tool version, device part, clock constraints, synthesis and implementation settings, timing slack, utilization, and any unsupported constructs. The current physical register file has eleven combinational read ports and six CDB input channels; mapping this structure naively to block RAM may be expensive. The opt-in FP datapath also includes a 556-bit exact fused accumulator and fixed-bound combinational divide and square-root paths. They have functional evidence, not measured timing or area, and are explicit targets for staged or iterative implementation after a synthesis baseline.

---

## 2. Candidate Critical Path Analysis and Optimization Strategies

### 1. Speculative RAT Intra-Cycle Forwarding
- **Path**: Dual instruction decode outputs -> sRAT map lookup -> Intra-cycle RAW dependency detection (`rd0 == rs1_1`, `rd0 == rs2_1`, or `rd0 == rs3_1`) -> Physical register tag selection.
- **Microarchitectural Countermeasure**: The rename stage is partitioned into two sub-phases: tag lookup occurs combinationally off the decoded instruction indices, while dependency cross-checking computes in parallel with free-list pop operations before final tag latching.

### 2. Store-to-Load Byte Forwarding Crossbar
- **Path**: AGU output address generation -> SQ content-addressable memory (CAM) comparison -> Byte mask generation -> 4-byte priority multiplexer -> Common Data Bus broadcast.
- **Microarchitectural Countermeasure**: The memory reservation station pre-computes CAM tags using base register physical tags. Address comparison runs at word granularity (`addr[31:2]`), while byte-lane extraction uses dedicated single-gate select trees.

### 3. Distributed RS Wakeup Logic
- **Path**: Execution unit completion -> CDB tag broadcast across 6 channels -> 24 reservation station operand comparison gates -> Issue queue priority arbiter.
- **Microarchitectural Countermeasure**: Split wakeup where tag comparison generates single-bit ready pulses, while operand data is retrieved from the Physical Register File in the cycle following issue grant.

---

## 3. Synthesis with AMD Vivado (TCL Automation)

To synthesize Talos using AMD Vivado, adapt the proposed synthesis sequence below. It has not been executed in the current verification workflow:

```tcl
# Create project
create_project talos_synth ./build_synth -part xcku5p-ffvb676-2-e

# Set VHDL-2008 standard
set_property target_language VHDL [current_project]

# Add packages first (strict topological dependency order)
set manifest [open tools/harness/rtl.f r]
foreach line [split [read $manifest] "\n"] {
    set path [string trim $line]
    if {$path ne "" && [string index $path 0] ne "#"} {
        add_files -norecurse $path
    }
}
close $manifest
set_property FILE_TYPE {VHDL 2008} [get_files *.vhd]

# Set top-level module
set_property top talos_soc [current_fileset]

# Run synthesis
launch_runs synth_1 -jobs 8
wait_on_run synth_1

# Generate timing and utilization reports
open_run synth_1
file mkdir reports
report_utilization -file reports/utilization.rpt
report_timing_summary -file reports/timing.rpt
```

---

## 4. Open-Source Synthesis Flow (GHDL + Yosys)

A prospective open-source synthesis experiment can use GHDL and the Yosys plugin; full-project compatibility is unverified:

```bash
# 1. Analyze all VHDL-2008 sources in topological order
mkdir -p build
while IFS= read -r source; do
  case "$source" in ''|\#*) continue ;; esac
  ghdl -a --std=08 --work=work "$source" || exit 1
done < tools/harness/rtl.f

# 2. Synthesize with Yosys GHDL plugin
yosys -m ghdl -p "
    ghdl --std=08 talos_soc;
    hierarchy -check -top talos_soc;
    proc; opt; memory; opt; fsm; opt;
    synth -top talos_soc;
    write_verilog build/talos_soc_netlist.v
"
```
