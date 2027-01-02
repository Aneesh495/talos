# Talos Microarchitecture: System Architecture and Specification

Talos is a synthesizable, dual-issue speculative out-of-order execution processor core targeting the RISC-V RV32IMF instruction set architecture in strict VHDL-2008. The microarchitecture employs explicit register renaming with a unified physical register file (MIPS R10k / Alpha 21264 style), distributed reservation stations, a circular reorder buffer supporting precise architectural exceptions, retirement-based architectural redirect recovery with a separately exercised speculative checkpoint component, and an experimental non-blocking memory subsystem with store-to-load forwarding and miss status holding registers (MSHRs).

---

## 1. Architectural Highlights

- **Instruction Set**: RISC-V RV32IMF (User-level ISA version 20191213) plus Machine-Mode Privileged Architecture (version 20211203) as the design target; full architectural conformance remains unverified. The current `misa` reports RV32IM only. The independent reserved FP mapping slots do not enable FP operand decoding or CSR state; the FP unit remains separately exercised. See [machine ISA capability](machine-isa-capability.md).
- **Fetch Width**: Dual-instruction (64-bit) decoupled fetch with 8-entry instruction fetch queue.
- **Branch Prediction**:
  - Combined Gshare dynamic two-level predictor (1024-entry pattern history table, 10-bit speculative and committed conditional histories); physical direction-table training is retirement-qualified.
  - 2-way set-associative Branch Target Buffer (128 sets, 256 entries); physical target training occurs at ordered retirement; accepted fetch hits update replacement recency.
  - 16-entry Return Address Stack (RAS) whose integrated core mode consumes ordered retired x1/x5 call/return hints; standalone speculative pointer recovery does not restore overwritten contents.
- **Execution Paradigm**: Out-of-order execution with in-order retirement using an explicit Physical Register File (PRF).
- **Register Renaming**: Speculative Register Alias Table (RAT) supporting intra-cycle dual-instruction RAW forwarding. The eight-entry checkpoint component remains separately testable; the core instead uses committed-map recovery at retirement.
- **Physical Register File**: 128 physical registers (64 initial mappings + 64 initially free tags) with ten combinational read ports and six CDB bypass/write channels.
- **Execution Windows**:
  - 32-entry circular Reorder Buffer (ROB) supporting dual-instruction in-order commit.
  - Distributed reservation stations: 8-entry ALU/Branch, 4-entry Multiplier/Divider, 8-entry Memory, 4-entry Floating-Point Unit.
- **Functional Units**:
  - Two 32-bit single-cycle integer ALUs.
  - Dedicated Branch Resolution Unit.
  - Three registered stages with a signed RTL multiply.
  - Non-restoring iterative integer hardware divider.
  - Pipelined IEEE-754 single-precision floating-point unit (FADD, FSUB, FMUL, FDIV, FSQRT, conversions, comparisons).
- **Memory Subsystem**:
  - 16-entry Load Queue (LQ) and 16-entry Store Queue (SQ).
  - Speculative byte-level store-to-load forwarding crossbar with arbitrary sub-word alignment.
  - Memory order disambiguation violation monitor with pipeline replay trigger.
  - 8 KB 4-way set-associative non-blocking L1 data cache with sixteen shared load-target slots in the integrated core and serialized backing reads (the standalone MSHR entity defaults to four entries) and pseudo-LRU replacement tree.
  - 8 KB 2-way set-associative L1 instruction cache with burst refill engine.
- **System Fabric**:
  - Full AXI4-Full master burst controller for cache line refills and evictions.
  - AXI4-Lite crossbar interconnect interfacing on-chip Boot ROM, high-speed synchronous BRAM, 16550-compatible UART, and 64-bit CLINT real-time timer.

---

## 2. Microarchitectural Block Diagram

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
|            |                                             | Dual-Issue Dispatch    |   |
|            |                                             | (ROB & LSQ Allocation) |   |
|            |                                             +------------------------+   |
|            |                                                         |                |
|            |         +-----------------------+-----------------------+                |
|            |         |                       |                       |                |
|            |         v                       v                       v                |
|            |   +-----------+           +-----------+           +-----------+          |
|            |   | ALU/BR RS |           | MulDiv RS |           | Memory RS |          |
|            |   | (8 slots) |           | (4 slots) |           | (8 slots) |          |
|            |   +-----------+           +-----------+           +-----------+          |
|            |         |                       |                       |                |
|            |         v                       v                       v                |
|            |   +-----------+           +-----------+           +-----------+          |
|            |   | ALU0 / BR |           | Radix-4 * |           | AGU / LSQ |          |
|            |   | ALU1 Unit |           | Iter Div  |           | (16L/16S) |          |
|            |   +-----------+           +-----------+           +-----------+          |
|            |         |                       |                       |                |
|            |         +-----------------------+-----------------------+                |
|            |                                 |                                        |
|            |                                 v                                        |
|            |                   +---------------------------+                          |
|            |                   | Common Data Bus Arbiter   |                          |
|            |                   | (6-Channel CDB Broadcast) |                          |
|            |                   +---------------------------+                          |
|            |                      |          |         |                              |
|            |       +--------------+          |         +-------------+                |
|            |       v                         v                       v                |
|            |   +--------+               +----------+            +---------+           |
|            |   | 64-reg |               | 32-Entry |            | 8KB L1  |           |
|            |   |  PRF   |               |   ROB    |            | D-Cache |           |
|            |   +--------+               +----------+            +---------+           |
|            |                                 |                       |                |
|            +---------------------------------+                       |                |
|                                                                      v                |
|                                                       +---------------------------+   |
|                                                       | AXI4-Full Master Bridge   |   |
+-------------------------------------------------------+---------------------------+---+
                                                                       |
                                                                       v
                                                       +---------------------------+
                                                       | AXI4 Interconnect Xbar    |
                                                       +---------------------------+
                                                         |       |       |       |
                                                         v       v       v       v
                                                       [ROM]   [RAM]   [UART]  [CLINT]
```

---

## 3. Execution Latency and Throughput Specifications

| Functional Unit | Target Operations | Latency (Cycles) | Issue Rate (Pipelined) | Common Data Bus Channel |
| :--- | :--- | :--- | :--- | :--- |
| **ALU 0** | ADD, SUB, shifts, logic, compares, jumps | 1 | 1 inst/cycle | Channel 0 |
| **ALU 1** | ADD, SUB, shifts, logic, compares | 1 | 1 inst/cycle | Channel 1 |
| **Branch Unit** | BEQ, BNE, BLT, BGE, BLTU, BGEU, JAL, JALR | 1 | 1 inst/cycle | Channel 0 |
| **Multiplier** | MUL, MULH, MULHSU, MULHU | 3 | 1 inst/cycle | Channel 2 |
| **Divider** | DIV, DIVU, REM, REMU | 32 (non-restoring) | 1 per 32 cycles | Channel 3 |
| **FPU Adder** | FADD.S, FSUB.S | 3 | 1 inst/cycle | Channel 4 |
| **FPU Multiplier** | FMUL.S | 3 | 1 inst/cycle | Channel 4 |
| **FPU Misc** | FCVT, FEQ, FLT, FLE, FMIN, FMAX | 1 | 1 inst/cycle | Channel 4 |
| **Load Unit** | LB, LH, LW, LBU, LHU (L1 hit / forward) | 2 | 1 inst/cycle | Channel 4 |
| **Store Unit** | SB, SH, SW (Store Queue buffer) | 1 (retire to L1)| 1 inst/cycle | Internal LSQ / D-Cache |

---

## 4. Register Renaming Paradigm

Talos implements an explicit physical register renaming scheme:
- Architectural mapping slots 0–31 are integer registers x0–x31; slots 32–63 reserve independent FP mappings but are not exposed by enabled instruction decoding. The unified pool contains p0–p127.
- At system reset, architectural slot i is mapped to physical register pi in both the Speculative Register Alias Table (sRAT) and the Committed Register Alias Table (cRAT).
- Physical registers `p64` through `p127` are initialized into the Physical Register Free List.
- The isolated free-list and alias-table entities support configurable bank geometry. The native rename testbench exhausts an 8-entry allocator and a 128-entry allocator with 64 initial mappings, then tests a 64-address/128-tag speculative and committed table through WAW/RAW forwarding, full-width completion and rollback. The integrated CPU now uses six-bit mapping addresses and seven-bit physical tags. Native addressed RV32IM retirement verifies a high physical destination and its dependent consumers. The upper 32 mapping slots remain reserved, not enabled as architectural F; these checks are not an RV32F conformance test. RAT and physical-register-file completion inputs are packed per channel at the configured tag width (`cdb_valid`, `cdb_tags`), with PRF data in `cdb_values`; the existing wrapper adapts its CDB record bus without truncating the default tag width. The isolated 128-entry PRF test compares same-cycle value forwarding against stored values on all ten read ports and exercises simultaneous distinct tags on six channels, including the hardwired p0 and upper tags. Valid completion tags are required to identify distinct live destinations; no change to duplicate-channel arbitration is implied.
- When an instruction with a destination register is dispatched:
  1. A new physical register `P_new` is popped from the Free List.
  2. The old mapping `P_old` in the sRAT is recorded in the allocated Reorder Buffer entry.
  3. The sRAT mapping is updated to `P_new`.
- When an instruction commits in the Reorder Buffer:
  1. The cRAT mapping is permanently updated to `P_new`.
  2. The old physical register `P_old` is reclaimed and pushed back onto the Free List.
- If a branch misprediction retires or a precise redirect invalidates younger work:
  - The integrated path restores the sRAT from the committed map, overlaying valid retiring destinations on the redirect edge. The live physical-register set derived from that map defines the ready and free masks.
  - The committed conditional history includes both ordered retiring conditionals before restoring speculative GHR. PHT training consumes each retired branch's saved fetch PC/history; same-counter dual updates compose. The committed RAS preserves its contents across redirects. The physical BTB trains on resolved, aligned retiring control-flow packets; the encoded target is distinct from the recovery PC. Accepted fetch hits update replacement metadata, which can be speculative.
  - This is an architectural recovery mechanism, not a measured single-cycle end-to-end latency or a full speculative checkpoint restore. See [conditional history](conditional-branch-history.md) and [return-stack occupancy](return-stack-occupancy.md).


### Precise floating-point status transport (pre-enablement)

The dedicated FPU completion channel carries its five IEEE/RISC-V status
bits with the ROB index, physical destination and result. The reorder
buffer records an allocation's execution class, rejects mismatched FPU
completion tags or reused non-FPU slots, and emits status only alongside
successful in-order retirement. A younger completion cannot change the
architectural state while an older instruction is unresolved. Per-lane
status bits are ORed, never reassociated with another destination.

An explicitly enabled experimental CSR bank implements the fflags, frm
and fcsr aliases and masks, sticky retired flags and FS dirty/SD behavior.
The normal core leaves that generic disabled: FCSR and FS are not writable
in that bank, F instructions remain illegal, and MISA remains RV32IM.
A real commit-top test drives reversed native ROB completion, dual
retirement, wrong-path flush, a flag-free retired result, and compares
alias accesses to an independent disabled bank. The execution unit's flags
are already routed through the real core CDB. These are status transport
and retirement prerequisites, not architectural F instruction execution
or a claim of complete floating-point CSR/rounding compliance.


### Per-request resolved rounding mode

The decode/rename packet ABI carries a resolved three-bit static rounding
mode independently for each lane. It survives register renaming, reservation
station buffering, out-of-order wakeup and issue, and is wired to the native
FPU rather than forcing nearest-even. A fixture issues two conversions of
1.5 with different modes while the older request waits for a physical tag:
younger round-toward-zero produces 1, older round-up produces 2, both with
inexact status and their original ROB/physical destination identities.
Flushing a blocked request discards its mode. This fixture injects resolved
packets, not architectural F encodings. The architectural decoder still
rejects F; dynamic frm resolution and FS gating need a proper serialized
front-end/issue contract before any optional architectural subset is enabled.
