# Talos Verification Methodology and Test Framework

The verification environment for Talos employs a multi-tiered validation methodology designed to verify microarchitectural correctness across all out-of-order execution scenarios, pipeline hazards, memory disambiguation violations, branch mispredictions, and IEEE-754 corner cases.

---

## 1. Verification Strategy Overview

```
+-----------------------------------------------------------------------------+
|                            VERIFICATION SUITE                               |
+-----------------------------------------------------------------------------+
|                                                                             |
|   +--------------------------+       +----------------------------------+   |
|   | VHDL-2008 Testbenches    |       | C++20 Architectural Reference  |   |
|   | (35 RTL & System TBs)   |       | (RV32IMF Target Reference) |   |
|   +--------------------------+       +----------------------------------+   |
|                |                                      |                     |
|                | Simulation Waveforms & Traces        | Golden Cycle Trace  |
|                v                                      v                     |
|   +---------------------------------------------------------------------+   |
|   |                   Automated Trace Differ Engine                     |   |
|   |           (Register States, Memory Writes, CSR Updates)             |   |
|   +---------------------------------------------------------------------+   |
|                                     |                                       |
|                                     v                                       |
|   +---------------------------------------------------------------------+   |
|   |                 Automated Regression Test Runner                    |   |
|   |          (Pass/Fail Assertions, Latency, Throughput Metrics)        |   |
|   +---------------------------------------------------------------------+   |
|                                                                             |
+-----------------------------------------------------------------------------+
```

---

## 2. VHDL Unit and Integration Testbenches

The test suite in `sim/` contains 35 dedicated self-checking VHDL testbenches compiled and simulated with `nvc`:

| Testbench | Target Module | Scope of Verification |
|:---|:---|:---|
| `tb_talos_access_fault.vhd` | Physical core, AXI crossbar and BRAM | Actual unmapped load/store bus faults, exact cause/PC, old destination preserved, younger instructions suppressed and clean reload. |
| `tb_talos_icache.vhd` | Instruction cache | Redirect ownership and malformed refill rejection. |
| `tb_talos_boot.vhd` | Physical core, boot ROM and BRAM | Branch, CSR, synchronous trap and exact retirement fixtures. |
| `tb_talos_irq.vhd` | Machine interrupt qualification | Cause encoding and interrupt eligibility. |
| `tb_talos_irq_boot.vhd` | Physical core/BRAM | Timer interrupt at committed store boundary. |
| `tb_talos_irq_branch.vhd` | Physical core/BRAM | External interrupt after taken-branch recovery. |
| `tb_talos_decode_operands.vhd` | Integer decoder | Fifteen literal source-role and ten reserved integer encoding controls. |
| `tb_talos_branch_squash.vhd` | Physical core/ROM/BRAM | Actual younger jump resolves before a divide-dependent older branch; the older target trains at retirement and the squashed jump never trains. |
| `tb_talos_committed_ras.vhd` | Physical core/ROM/BRAM | Nested calls, committed return-stack links and resumed return targets. |
| `tb_talos_front_ras.vhd` | Physical fetch front end | Accepted prediction, refill and redirect stalls, retirement-qualified target and replacement metadata. |
| `tb_talos_load_alignment.vhd` | Physical core/BRAM | Precise data alignment traps and aligned load controls. |
| `tb_talos_fence.vhd` | Physical core/ROM/BRAM | Two FENCE instructions isolate older cold load/committed store publication and younger dependent and independent memory issue. |
| `tb_talos_integer_illegal.vhd` | Physical core/ROM/BRAM | Eleven precise integer/unsupported FP traps, no FP issue or memory access, preserved register state. |
| `tb_talos_instruction_alignment.vhd` | Physical core/BRAM | Precise taken instruction-address alignment traps and aligned controls. |
| `tb_talos_instruction_access_fault.vhd` | Physical core/AXI fabric | Instruction fetch DECERR and resumed execution. |
| `tb_talos_branch_history.vhd` | Physical core/BRAM | Conditional branch history, checkpoints and two-lane fetch. |
| `tb_talos_irq_csr.vhd` | Physical core/BRAM | Software interrupt isolation and fixed MISA read/write/set/clear results. |
| `tb_talos_memory.vhd` | Physical core/BRAM | Cold byte store, dirty eviction and dependent reload. |
| `tb_talos_xbar.vhd` | SoC AXI crossbar | Address ownership, ROM read burst and decode errors. |
| `tb_talos_bram.vhd` | SoC BRAM controller | Burst ownership and synchronous readback. |
| `tb_talos_writeback.vhd` | `talos_mem_top.vhd` | Cold word/byte/halfword allocation, delayed AR/R, a failed read, redirect with reused ROB identity; two eight-beat dirty victims, independent AW/W stalls and successful/failed B. |
| `tb_talos_axi_read.vhd` | `talos_axi4_master.vhd` | Stalled read address arbitration and accepted final-beat ownership. |
| `tb_talos_pkg.vhd` | `talos_pkg.vhd` | Type definitions, record pack/unpack, bitfield slicing, encoding constants. |
| `tb_talos_fifo.vhd` | `talos_fifo.vhd` | Dual-port FIFO, full/empty flag transitions, wrap-around pointers, simultaneous read/write. |
| `tb_talos_alu.vhd` | `talos_alu.vhd` | 32-bit arithmetic, logic, barrel shifters (SLL, SRL, SRA), SLT/SLTU comparisons. |
| `tb_talos_muldiv.vhd` | `talos_multiplier.vhd`, `talos_divider.vhd` | Signed/unsigned multiply and divide examples, with simultaneous completion arbitration. |
| `tb_talos_fpu.vhd` | `talos_fpu_top.vhd` | 400 binary32 add/subtract and 230 multiplication rounding/exception controls; 410 division controls; signed/unsigned word conversions and comparisons; tagged adjacent issues and flush recovery. Square root is not implemented. |
| `tb_talos_bpred.vhd` | `talos_gshare.vhd`, `talos_btb.vhd`, `talos_ras.vhd` | PHT training, dual ordered same-set BTB writes and accepted-hit recency, plus RAS push/pop/recovery. Physical front/ROB/IRQ tests independently cover retirement-qualified targets. |
| `tb_talos_rename.vhd` | `talos_rename.vhd`, `talos_rat.vhd`, `talos_free_list.vhd`, `talos_checkpoint.vhd` | Speculative RAT allocation, intra-cycle RAW forwarding between dual instructions, snapshot checkpoint restore. |
| `tb_talos_rs.vhd` | `talos_rs_alu.vhd`, `talos_rs_mem.vhd`, `talos_rs_muldiv.vhd`, `talos_rs_fpu.vhd` | Distributed RS entry allocation, CDB operand wakeup, oldest-first grant arbitration. |
| `tb_talos_rob.vhd` | `talos_rob.vhd` | Circular buffer index management, speculative state tracking, dual-way in-order retirement, exception squashing. |
| `tb_talos_lsq.vhd` | `talos_lsq.vhd` | Matching-address forwarding, committed store receipts, queue reuse, redirect preservation, cold-store wait and misaligned-store fault checks. |
| `tb_talos_dcache.vhd` | `talos_dcache.vhd`, `talos_mshr.vhd` | Four congruent resident lines, subword load lanes, retired store/redirect, stalled copied victim and accepted refill. |
| `tb_talos_core.vhd` | `talos_core.vhd` | 25 addressed RV32IM destination writes, five data refills, and committed warmed store/readback checks. |
| `tb_talos_soc.vhd` | `talos_soc.vhd` | Bounded SoC smoke fixture; not complete UART/timer/software acceptance. |


---

## 3. C++20 Sequential Architectural Reference

Located in `tools/emulator/`, the C++20 golden simulator provides an architectural reference for verification:
- **ELF Loader** (`talos_elf.cpp`): Direct ingestion of RV32IMF ELF binaries, parsing 32-bit ELF headers, program headers, and symbol tables.
- **Instruction Disassembler** (`talos_disasm.cpp`): Real-time instruction decoding with disassembled assembly output.
- **Execution Engine** (`talos_emu.cpp`): Models architectural register state, CSR bank, memory hierarchy, and peripherals as a functional development reference; full ISA compliance is not established.
- **Instruction-by-Instruction Tracing**: Generates a standardized execution trace recording program counter, instruction opcode, destination register value, and memory access addresses.

### Building the Golden Emulator
```bash
make emu
# Outputs compiled binary to bin/talos_emu
```

### Running an ELF Binary on the Emulator
```bash
# Supply a separately built ELF; CI does not build this benchmark.
./bin/talos_emu --elf path/to/program.elf --max-cycles 50000 --trace-file exec.trace
```

---

## 4. Automated Trace Differ and Discrepancy Localization

The Python trace comparison tool (`tools/harness/trace_differ.py`) supports comparing supplied traces; CI runs its unit tests, not full RTL/emulator lockstep. The native ROM test uses an independent literal retirement oracle. The emulator accounts for cycles at a fixed nominal rate rather than measuring RTL IPC:
- **State Fields Checked**: Architectural register write commits (`rd`, `data`), memory store commits (`addr`, `data`, `mask`), and CSR modifications (`csr_addr`, `val`).
- **Out-of-Order Retirement Matching**: Compares state strictly at the commit point to decouple internal speculative scheduling differences from architectural outcome.
- **Error Localization**: Pinpoints the exact cycle, PC, instruction, and divergent bit on mismatch.

---

## 5. Software Regression Suite and Benchmarks

The software sources in `sw/` are intended to exercise both basic pipeline functionality and demanding compute benchmarks:

### Functional Unit and ISA Source Workloads (`sw/tests/`)

- `test_alu.c`, `test_muldiv.c`, `test_fpu.c`: arithmetic workloads.
- `test_branch.s`, `test_ooo_dep.s`: control flow and register dependencies.
- `test_store_fwd.s`, `test_mshr_stress.c`: memory forwarding and refill stress.
- `test_traps.s`, `test_timer.c`, `test_uart.c`: trap/peripheral workloads.

These files are not currently compiled or executed by the standard native workflow.

### Standardized Microarchitectural Benchmarks (`sw/benchmarks/`)
- **Dhrystone 2.1**: Integer compute and string manipulation benchmark measuring Dhrystones per second and DMIPS/MHz.
- **CoreMark**: Embedded benchmark exercising list processing, matrix manipulation, state machine transitions, and CRC calculation.
- **Quicksort**: Memory-intensive sorting benchmark evaluating cache hit rates and memory disambiguation efficiency.
- **GEMM**: Floating-point and integer linear algebra kernel measuring sustained FPU and ALU issue rates.
- **SHA-256**: Cryptographic hashing kernel stressing 32-bit bitwise logic and iterative scheduling.

---

## 6. Regression Test Runner (`tools/harness/runner.py`)

The Python regression runner uses NVC to analyze `tools/harness/rtl.f` in a fresh work library before compiling, elaborating, and running each selected testbench:

```bash
# Run all 35 VHDL testbenches
python3 tools/harness/runner.py --suite=all

# Run specific functional group
python3 tools/harness/runner.py --suite=unit
python3 tools/harness/runner.py --suite=integration
python3 tools/harness/runner.py --suite=integration --filter=tb_talos_core

# Show simulation output for passing testbenches
python3 tools/harness/runner.py --suite=all --verbose
```

---

## 7. Interactive Terminal Monitor (`tools/dashboard/talos_monitor.py`)

For real-time pipeline visualization, Talos includes an interactive curses-based terminal monitor:
- Displays live pipeline stage status (IF, ID, RN, DP, IS, EX, ME, CM).
- Visualizes Reorder Buffer (ROB) occupancy, head/tail pointers, and commit activity.
- Graphs reservation station queues and Common Data Bus broadcasts.
- Computes real-time Instructions Per Cycle (IPC) and branch prediction accuracy statistics.

```bash
python3 tools/dashboard/talos_monitor.py --trace=sim_output.trace
```
