# Talos

[![Language](https://img.shields.io/badge/Language-VHDL--2008-blue.svg)](https://en.wikipedia.org/wiki/VHDL)
[![ISA](https://img.shields.io/badge/ISA-RISC--V%20RV32IM-orange.svg)](https://riscv.org/)
[![VHDL verification](https://github.com/Aneesh495/talos/actions/workflows/verification.yml/badge.svg)](https://github.com/Aneesh495/talos/actions/workflows/verification.yml)
[![Simulation](https://img.shields.io/badge/Sim-nvc%20%7C%20C%2B%2B20%20Golden%20Emu-purple.svg)]()
[![License](https://img.shields.io/badge/License-MIT-lightgrey.svg)](LICENSE)

**Talos** is a synthesizable, dual-issue speculative out-of-order execution RISC-V processor core and System-on-Chip (SoC) authored in strict VHDL-2008.

Talos explores superscalar microarchitecture through explicit physical register renaming, distributed reservation stations, retirement-based redirect recovery, cache refill structures and store-to-load forwarding logic. These are architectural mechanisms under development; the verification section distinguishes integrated behavior from intended capability.

The RTL targets RV32IMF and machine-mode CSRs. The default core advertises and executes a bounded RV32IM subset (`misa = 0x40001100`). The opt-in `ENABLE_FP_SUBSET` generic enables distinct floating-point registers, scalar add/subtract/multiply/divide/square-root and fused multiply-add variants, signed and unsigned word conversions, comparisons, min/max, sign injection, raw register moves, classification, FLW/FSW and FP control state; the incomplete F extension remains absent from MISA even in that configuration. Actual architectural BRAM workloads verify portions of both modes. See [machine ISA capability](docs/machine-isa-capability.md) for the exact boundary. Full ISA conformance and complete trap, branch recovery and memory-ordering behavior are not established.

---

## Microarchitectural Architecture Overview

```
+---------------------------------------------------------------------------------------+
|                                    TALOS CPU CORE                                     |
+---------------------------------------------------------------------------------------+
|                                                                                       |
|   +------------------+       +-------------------+       +------------------------+   |
|   |   Next-PC Gen    | ----> | 8KB L1 I-Cache    | ----> | 8-Entry Fetch Buffer   |   |
|   | (Gshare/BTB/RAS) |       | (2-Way Burst AXI) |       | (Decoupled Front-End)  |   |
|   +------------------+       +-------------------+       +------------------------+   |
|            ^                                                         |                |
|            | Redirect (Branch mispredict / Trap)                     v                |
|            |                                             +------------------------+   |
|            |                                             | Dual-Way RV32 Decoder  |   |
|            |                                             | (Immediate & Trap Det) |   |
|            |                                             +------------------------+   |
|            |                                                         |                |
|            |                                                         v                |
|            |                                             +------------------------+   |
|            |                                             | Register Renaming      |   |
|            |                                             | (Spec RAT + 8x Ckpts)  |   |
|            |                                             +------------------------+   |
|            |                                                         |                |
|            |                                                         v                |
|            |                                             +------------------------+   |
|            |             +-----------------------------> | 2-Way Dispatch Engine  |   |
|            |             |                               | (ROB / RS Allocator)   |   |
|            |             |                               +------------------------+   |
|            |             |                                           |                |
|            |             |              +----------------------------+                |
|            |             |              |                                             |
|            |             |              v                                             |
|            |   +------------------------------------------------------------------+   |
|            |   |               Distributed Reservation Stations                   |   |
|            |   |  +----------------+ +---------------+ +-----------+ +----------+ |   |
|            |   |  | RS ALU (8 Ent) | | RS MulDiv (4) | | RS Mem(8) | | RS FP(4) | |   |
|            |   |  +----------------+ +---------------+ +-----------+ +----------+ |   |
|            |   +------------------------------------------------------------------+   |
|            |            |                   |               |             |           |
|            |            v                   v               v             v           |
|            |   +----------------+   +---------------+ +-----------+ +----------+      |
|            |   | 2x Integer ALU |   | Pipelined Mul | | AGU / LSQ | | IEEE-754 |      |
|            |   | & Branch Unit  |   | Radix-4 / Div | | (16L/16S) | | Pipe FPU |      |
|            |   +----------------+   +---------------+ +-----------+ +----------+      |
|            |            |                   |               |             |           |
|            |            v                   v               v             v           |
|            |   +------------------------------------------------------------------+   |
|            |   |          Common Data Bus (CDB) - 6 Writeback Channels            |   |
|            |   +------------------------------------------------------------------+   |
|            |            |                   |                             |           |
|            |            v                   v                             v           |
|            |   +------------------+   +-------------------+      +----------------+   |
|            |   | 64-Entry PRF     |   | 32-Entry ROB      |      | 8KB Non-Blk    |   |
|            |   | (Unified 10R/6W)  |   | (In-Order Commit) |      | D-Cache + MSHR |   |
|            |   +------------------+   +-------------------+      +----------------+   |
|            |                                |                             |           |
|            +--------------------------------+                             |           |
|                                                                           v           |
+---------------------------------------------------------------------------+-----------+
                                                                            |
                                                                            v
                                                                    AXI4 Interconnect
```

---

## Key Microarchitectural Specifications

| Subsystem | Parameter | Microarchitectural Description |
|:---|:---|:---|
| **ISA** | RV32IMF + Zicsr | Target ISA; default bounded RV32IM, with opt-in scalar FP subset and physical boot evidence. |
| **Pipeline Depth** | 8 Stages | Fetch (IF), Decode (ID), Rename (RN), Dispatch (DP), Issue (IS), Execute (EX), Memory (ME), Commit (CM). |
| **Fetch Width** | 2 Instructions | Decoupled 64-bit fetch packet with 8-entry Fetch FIFO buffer. |
| **Branch Predictor** | Gshare + BTB + RAS | 1024-entry PHT and 10-bit conditional GHR trained/restored at retirement; 2-way 256-entry physical BTB trained at retirement with accepted-hit replacement recency; 16-entry committed RAS. |
| **Register Renaming** | Unified PRF (R10k) | Speculative RAT (sRAT) with intra-cycle RAW forwarding; 64 hardware mapping slots (32 integer, 32 FP) backed by 128 physical registers; FP decoding enabled only by the experimental generic. |
| **Redirect Recovery** | Committed state | Integrated core restores the committed RAT and free/ready masks, including the retiring instruction. Eight speculative snapshots remain a separately tested component. |
| **Issue Window** | 24 RS Entries | Distributed: 8-entry ALU/Branch, 4-entry Multiplier/Divider, 8-entry Memory/AGU, 4-entry FPU. |
| **Reorder Buffer** | 32 Entries | Circular FIFO supporting dual-way retirement, precise architectural state recovery, and trap handling. |
| **Integer Execution** | Dual ALU + Branch | Two single-cycle 32-bit ALUs; dedicated branch evaluator calculating direction and target. |
| **Multiply / Divide** | Radix-4 + Non-restoring | Three registered multiply stages using sign extension and a signed RTL multiply; iterative divide/remainder. |
| **Floating-Point Unit** | IEEE-754 Single | RTL scalar units with opt-in architectural register, rounding, flags and memory paths; full IEEE-754/F conformance not established. |
| **Load-Store Queues** | 16 LQ / 16 SQ Entries | Decoupled queues and a basic matching-address store-forwarding path; general age/byte ordering is not verified. |
| **Memory Disambiguation** | Speculative Tracking | Experimental violation logic; the core conservatively serializes stores around retirement. |
| **L1 Data Cache** | 8 KB, 4-Way Set-Assoc | 32-byte line, refill-driven pseudo-LRU tree, buffered dirty writeback; serialized cold-store allocation. |
| **MSHR target bank** | 16 load targets | Coalesces matching-line misses behind one serialized AXI read; retains each destination and subword selector through completion. |
| **L1 Instruction Cache** | 8 KB, 2-Way Set-Assoc | 32-byte line, burst refill FSM interfacing system memory over AXI4. |
| **System Interconnect** | AXI4-Full / AXI4-Lite | Full burst master for cache refills; crossbar routing to Boot ROM, SRAM, 16550 UART, and CLINT. |

---

## Detailed Pipeline Breakdown

The 8-stage pipeline cleanly decouples speculative in-order front-end processing from out-of-order dynamic scheduling and in-order retirement:

```
+----+     +----+     +----+     +----+     +----+     +----+     +----+     +----+
| IF | --> | ID | --> | RN | --> | DP | --> | IS | --> | EX | --> | ME | --> | CM |
+----+     +----+     +----+     +----+     +----+     +----+     +----+     +----+
Fetch      Decode     Rename     Dispatch   Issue      Execute    Memory     Commit
```

- **IF (Instruction Fetch)**: The `talos_pc_gen` engine selects between commit redirects, branch recovery targets, speculative branch targets (BTB/Gshare), and sequential increments. Two 32-bit instructions are read from the 8 KB 2-way L1 I-Cache and enqueued into the 8-entry Fetch Buffer.
- **ID (Instruction Decode)**: Parallel decoders unpack instruction bundles, parse immediate encodings, detect machine instructions, and identify potential pre-decode trap conditions.
- **RN (Register Rename)**: Consults the Free List to allocate destination physical registers (`p0` through `p127`). The Speculative Register Alias Table (sRAT) resolves source operand tags. Intra-cycle forwarding allows instruction 1 to read instruction 0's destination register in the same clock cycle. The integrated core uses committed-state reconstruction on an architectural redirect; speculative checkpoint allocation is disabled in this mode.
- **DP (Dispatch)**: Validates resource availability across the 32-entry ROB, target Reservation Stations, and the LSQ. On success, dual instructions are simultaneously allocated into ROB slots and routed to their respective reservation station queues.
- **IS (Issue)**: Distributed Reservation Stations snoop the 6 Common Data Bus (CDB) channels. When all source tags become valid, an oldest-first arbiter selects ready operations and issues them to functional units.
- **EX (Execute)**: Functional units perform execution in parallel:
  - ALU 0 & ALU 1: Single-cycle arithmetic, logic, shifts.
  - Branch Unit: resolves direction and target at execution; the ROB records a misprediction and redirects when that branch retires.
  - Multiplier: Three registered multiply stages; no explicit Booth partial-product array.
  - Divider: Iterative non-restoring state machine.
  - FPU: Pipelined single-precision floating-point arithmetic.
- **ME (Memory Access)**: The AGU calculates effective memory addresses. Stores write to the Store Queue; loads query the store-to-load forwarding crossbar for matching older stores before accessing the 4-way L1 Data Cache.
- **CM (Commit)**: The Reorder Buffer commits up to two completed instructions per cycle in strict program order, updates the Architectural RAT (aRAT), frees reclaimed physical registers, drains confirmed stores to the cache, and commits CSR updates.

---

## Directory Organization

```
talos/
├── rtl/                        # Synthesizable VHDL-2008 RTL sources
│   ├── core/                   # CPU packages, FIFO, and shared types
│   ├── frontend/               # PC gen, Gshare, BTB, RAS, I-Cache, Fetch buffer
│   ├── decode/                 # Dual-way instruction decoder
│   ├── rename/                 # Free list, Speculative RAT, Checkpoint store
│   ├── dispatch/               # Dual-way dispatch unit and hazard arbitrator
│   ├── rs/                     # Distributed reservation stations (ALU, MulDiv, Mem, FPU)
│   ├── fu/                     # Dual ALU, Branch unit, Booth multiplier, Divider, FPU
│   ├── prf/                    # 128-entry unified Physical Register File (10R/6W)
│   ├── memory/                 # LSQ, Store-Load crossbar, Disambiguation, MSHR, D-Cache
│   ├── rob/                    # 32-entry circular Reorder Buffer with dual retirement
│   ├── csr/                    # Machine-mode CSR bank and trap controller
│   └── soc/                    # Talos CPU Core, AXI4 Interconnect, UART, CLINT, SoC top
├── sim/                        # VHDL-2008 self-checking unit and system testbenches
├── sw/                         # Bare-metal software suite and benchmarks
│   ├── common/                 # Linker script (link.ld), CRT0 (crt0.s), headers, syscalls
│   ├── tests/                  # 10 unit test programs (ALU, Branch, Mem, FPU, Hazards, etc.)
│   └── benchmarks/             # Dhrystone 2.1, CoreMark, Quicksort, GEMM, SHA-256
├── tools/                      # Tooling and verification infrastructure
│   ├── emulator/               # C++20 sequential architectural reference & ELF loader
│   ├── harness/                # Python regression test runner and trace differ
│   └── dashboard/              # Interactive curses terminal pipeline monitor
├── docs/                       # Technical specifications and documentation
│   ├── architecture.md         # Full microarchitectural specification
│   ├── pipeline.md             # 8-stage pipeline deep-dive and hazard resolution
│   ├── memory_subsystem.md     # LSQ forwarding crossbar, MSHR, and cache hierarchy
│   ├── verification.md         # Verification methodology, testbenches, and trace diffing
│   └── synthesis.md            # FPGA resource utilization and timing closure guide
├── Makefile                    # Unified build automation
└── README.md                   # This project overview
```

---

## Verification and Test Results

The standard GitHub Actions workflow builds the C++ reference, analyzes and executes 37 NVC VHDL testbenches, and runs the trace-differ unit tests. A literal decoder oracle checks 17 integer/CSR/FENCE source-role and nineteen reserved or unsupported encoding cases; a physical fixture checks eleven precise reserved or unsupported instruction traps before valid execution resumes, with no FP issue or data-side request. The native core fixture checks 25 architectural destination writes from a real address-indexed RV32IM ROM across three instruction cache lines and five data-line refills, including dependent cache hits, aligned subword loads and overlapping distinct misses, and an aligned computed store to a warmed cache line with committed write and readback checks. Store dispatch drains older ROB entries and younger memory waits for cache publication; serialized cold stores fetch the clean backing line before retirement; base FENCE adds an isolated local retirement and store-publication barrier, checked in a physical BRAM workload. General RVWMO, coherence and FENCE.I remain unimplemented. A separate memory-top regression verifies cold word/byte/halfword allocation, failed read receipts for stores and coalesced loads, a full sixteen-target load window, and two complete dirty-victim AXI bursts with independent channel stalls and retained victim ownership on a failed write response. The physical BRAM program checks a cold byte store, dirty eviction and reload; a separate addressed BRAM program now checks real load/store access faults through the crossbar, precise cause and PC, preserved pre-fault destination, younger instruction suppression and resumed load. General architectural machine-check recovery is not established. See [cold-store allocation](docs/cold-store-allocation.md). The independent retirement oracle checks destination register and value, and the multiply/divide unit tests check simultaneous completion tags. Separate physical BRAM programs cover branch and machine CSR/trap behavior (67 register writes), and timer, external and software interrupt entry at store, branch-recovery and CSR boundaries with exact cause, return PC and resumed state. Additional physical programs verify precise instruction/data alignment and access faults, nested x1/x5 return links and a changed-caller warmed return, conditional history across IRQ/MRET, retired direction-table training, and a younger resolved jump squashed by an older DIV-dependent branch before BTB retirement. The opt-in FP BRAM programs also verify distinct x/f register identities, signed conversion, arithmetic/comparison, committed dynamic rounding, min/max, accrued flags, aligned FLW/FSW and precise FS-off, misalignment, unmapped memory access and invalid-rounding traps. These are bounded machine-mode and FP-subset cases, not full privileged/F ISA or timing closure. See [conditional-history recovery and training](docs/conditional-branch-history.md) and [return-stack occupancy and retirement](docs/return-stack-occupancy.md). See the [verification workflow](https://github.com/Aneesh495/talos/actions/workflows/verification.yml) for current results and [retirement and issue invariants](docs/retirement_and_issue.md) for exact coverage.

## Benchmark and synthesis status

The bare-metal benchmark sources are included as development workloads. The C++ emulator executes instructions sequentially and increments its modeled cycle count once per two retired instructions; that accounting is not a measured RTL throughput or IPC result. The native CI does not run the benchmark binaries or a full reference-versus-RTL trace comparison. No current source-bound FPGA timing/utilization report has been verified. [Synthesis guidance](docs/synthesis.md) describes a prospective flow, not measured frequency or resource usage.

---

## Quickstart Guide

### Prerequisites
- **VHDL Compiler/Simulator**: `nvc` (v1.12+ recommended) for the automated suite.
- **C++ Compiler**: `clang++` or `g++` supporting C++20.
- **Python**: Python 3.10+ (standard library only; no external dependencies required).

### 1. Compile and Run Full VHDL Verification Suite
```bash
# Clone the repository
git clone https://github.com/Aneesh495/talos.git
cd talos

# Execute the native testbenches through the automated runner
python3 tools/harness/runner.py --suite=all
```

### 2. Build and Execute the C++20 Golden Emulator
```bash
# Build the golden emulator binary
make emu

# Run an architectural simulation with cycle tracing
./bin/talos_emu --help
# With a separately built binary:
# ./bin/talos_emu --elf path/to/program.elf --max-cycles 1000 --trace-file exec.trace
```

### 3. Launch the Interactive Terminal Pipeline Monitor
```bash
# Launch live curses dashboard visualizing pipeline stages and ROB occupancy
python3 tools/dashboard/talos_monitor.py
```

### 4. Run Make Automation Targets
```bash
make check          # Syntax check all VHDL-2008 RTL files
make test           # Build the emulator and execute the full testbench suite
make source-kit     # Archive and verify the exact committed source tree
make clean          # Remove simulation artifacts and build binaries
```

The source-kit target packages the exact committed HEAD, not dirty or
untracked files. Its deterministic tar.gz has a SHA-256 checksum and a
manifest binding every tracked regular file to its Git blob, mode and hash.
CI rebuilds the same archive twice, extracts it outside the checkout, and
reruns native verification without a Git directory. The CI artifact is a
source kit, not a published binary or versioned release.

---

## Technical Documentation

Deep-dive architectural documentation is available in the `docs/` directory:
- [System Architecture and Specifications](docs/architecture.md)
- [8-Stage Pipeline Deep-Dive and Hazard Handling](docs/pipeline.md)
- [Memory Subsystem, Forwarding Crossbar, and MSHRs](docs/memory_subsystem.md)
- [Verification Methodology and Co-Simulation](docs/verification.md)
- [FPGA Synthesis and Timing Closure Guide](docs/synthesis.md)

---

## License

This project is open-source hardware licensed under the [MIT License](LICENSE).
