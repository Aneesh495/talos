# Architectural retirement and issue invariants

The core integration fixture supplies a real address-indexed ROM at reset PC 0x1000. Each accepted AXI address returns consecutive words, with the response held until accepted and an explicitly checked single active burst. A monitor follows the physical result broadcasts, then checks the corresponding architectural destination and value in actual in-order retirement signals. A timeout or incorrect write fails the test; a cycle-count-only completion is not acceptance.

The fetch request is independent of the cache response. The PC, predictor advance, and fetch-buffer enqueue operate on the same acceptance event (ready, valid, available space, and no redirect). Advancing before response acceptance loses instruction words and also changes the lookup address during refill. A one-word response advances four bytes; a two-word response advances eight. Redirect recovery and outstanding-burst cancellation require separate tests.

Decode does not pair two instructions requiring the same single-push reservation station. Dispatch either consumes the complete held bundle or stalls it, so a blocked second lane cannot repeatedly allocate the first. The multiply/divide and floating-point source operands have independent PRF read addresses; this change concerns two-operand FPU routing only, not three-operand or rounding support. Divider-busy blocks divider/remainder issue without discarding the waiting RS entry. Multiplication can still issue independently.

The CDB has six independent channels including separate multiplier and divider completion channels. Simultaneous completion preserves both tags, ROB indices and results instead of choosing one and losing the other. All consumers iterate the common channel count. The native test supplies independent synthetic completion events to the actual arbiter, and the addressed ROM extends the four RV32I writes through multiply/divide and dependent loads across three instruction cache lines.

## Addressed data-load acceptance

The core fixture retires 24 exact architectural writes from a literal program, including a word miss, dependent word-seven hit, unsigned and signed byte/halfword hits, two cold subword loads, and independent misses followed by a dependent sum. The responder supplies eight distinct words for the first line and counts exactly five accepted aligned data burst requests.

The data cache line stores little-endian beat i at bits [32i+31:32i]. The MSHR remembers both the word index and byte offset; hit and refill paths use the same shift/extension function for naturally aligned byte and halfword loads. A stable local offer captures address and MSHR ID before the arbiter can stall; the burst retains its ID until the last beat. This prevents the next pending request from receiving another line's result. The fixture exercises overlapping distinct misses, not general same-line miss coalescing or unlimited outstanding load capacity.

This verifies a bounded deterministic instruction sequence, not full ISA compatibility, misaligned or failed AXI response exception delivery, branch/trap recovery, store ordering, dirty eviction correctness, timing performance, physical FPGA synthesis, or execution of all software benchmarks.

## Physical branch and predicted-fetch acceptance

The ROM/interconnect/BRAM regression preloads a literal 24-word instruction
image through real AXI writes, releases reset, and checks the actual
architectural retirement sequence. It contains a taken BEQ, untaken BNE,
JAL and JALR with subsequent link-register dependencies, and a three-iteration
backward BNE loop which rewrites its two destination registers on each
iteration. Three skipped sentinel instructions must never retire.

A two-word cache response does not imply both words belong to a taken
prediction. If lane zero predicts a taken branch, PC generation advances to
the predicted target and the FIFO accepts only lane zero. Its adjacent
sequential word is not on the predicted path. Otherwise the first and any
valid second cache word follow the existing sequential acceptance path.
The fetch-consumption count uses that same lane-valid condition.

The backward loop checks both predicted-taken lane suppression and eighteen
literal register writes, including the final loop exit value; the prior
implementation accepted a fall-through word on a correctly predicted
backedge and retired x12 before the third x11 update. This is a bounded
architectural sequence and does not establish prediction accuracy,
dual-lane branch prediction, all checkpoint history, full ISA support,
or hardware frequency/timing.

## Physical dirty-line acceptance

The separate physical-memory fixture preloads a literal program and seven
data lines using the host side of the actual AXI crossbar and BRAM
controller. It reads a word at 0x80000100, commits a byte store to offset 1
and reads 0x11225544 instead of the initial 0x11223344. Six dependent
pointer loads then target distinct 32-byte lines separated by 0x800 bytes.
With 64 sets, these lines all occupy the same data-cache set, which has four
ways. Dependencies fix the load order independently of instruction issue
timing.

The monitor checks the physical writeback address 0x80000100, AWLEN=7,
each of the eight data words and full strobes, WLAST only on the last beat,
and the accepted successful B response. A subsequent dependent read of the
original line must follow that response and retire the modified word. The
native run exercises thirteen literal register writes and an actual second
physical read of the evicted line, not an LSQ-forwarded-only observation.

This is evidence for one same-set dirty eviction and byte-lane store
sequence through the integrated SoC. It does not prove all replacement
histories, concurrent same-line miss coalescing, cache coherence, reset
persistence, full memory ordering, or FPGA timing.

### Serialized machine-scratch CSR access

The decoder carries the 12-bit CSR address, 2-bit read/modify/write selector and original five-bit source encoding in its existing immediate field for SYSTEM CSR operations. The source is an architectural register for register forms and a zero-extended five-bit literal for immediate forms. Unused register operands map to x0. The decode stage consumes a CSR in its own bundle, including when originally fetched in the second lane.

At dispatch, a CSR waits until the reorder buffer is empty and any previously committed store has left the serialized store path. No younger instruction dispatches until the isolated CSR retires. The old combinational bank value is broadcast to its physical destination; the bank updates at the same issue edge only for CSRRW or CSRRS/CSRRC with a nonzero encoded source. A zero destination does not suppress CSRRW. A read-only source encoding suppresses the write, not the read. Redirects suppress the update strobe. This intentionally conservative ordering is not a claim of complete privileged-ISA, interrupt, ECALL or MRET execution.

The physical BRAM boot regression exercises the register and immediate forms against mscratch (0x340), checks old values at real architectural retirement, counts the four actual write strobes, checks dispatch isolation, and branches over a wrong-path write. The existing branch, integer, memory and writeback regressions remain independent.

### Machine synchronous trap and return acceptance

Exact base SYSTEM encodings ECALL and EBREAK travel as CDB exceptions carrying machine-mode causes 11 and 3, respectively. The reorder buffer reaches the exception only at its head; the trap controller captures the faulting PC in mepc, writes mcause and uses zero mtval for these two causes. A legal isolated MRET records completion, then redirects from its actual successful retirement using the saved mepc. Trap redirects restore the speculative map and free list from committed state, including any architectural retirements on that edge.

The physical boot fixture installs mtvec in RAM, takes ECALL and EBREAK, reads cause/PC/tval in the handler, increments mepc by four, and resumes with MRET. It checks the four exact redirects, independent literal handler results and each bank write strobe. This covers synchronous machine-mode traps in the tested path; interrupt prioritization, illegal CSR address/privilege checks, complete mtval semantics and all privileged state transitions remain separate.

### Illegal CSR access in machine mode

Register and immediate CSR forms share the implemented address inventory; absent addresses and writes to architecturally read-only CSR addresses (address bits 11:10 equal 11) raise cause 2 at the instruction's precise retirement boundary. CSRRW always requests a write, even with x0; CSRRS/CSRRC suppress modification only for an encoded zero source. Illegal accesses cannot assert the bank write strobe. The physical BRAM program extends the ECALL/EBREAK controls with an unsupported 0x7ff read, an attempted CSRRW to cycle (0xc00), and legal CSRRS and CSRRSI zero-source reads of the increasing cycle counter. Illegal instruction mtval is zero rather than the faulting PC (the optional instruction-bit capture is not implemented). It checks faulting PC, handler results, return targets and absence of an illegal destination retirement. This is a machine-mode address and read-only access check, not full privilege enforcement, counter write semantics, WARL behavior or complete privileged ISA support.

### Architectural instruction counter

The machine instruction-retirement counter increments by the number of successful ROB commit pulses (zero, one or two per clock). Commit pulses include stores, branches, x0 destinations and MRET; faulting instructions do not generate a successful pulse. Both machine minstret and the read-only instret alias observe this 64-bit counter. The physical boot test compares the returned value against an independent count of the actual architectural commit interface, and checks the exact increase across a first CSR read and two intervening x0 instructions. Machine counter writes, mcountinhibit and privilege-dependent access remain outside this change.

### Writable machine counter halves

The four machine counter CSRs (mcycle/mcycleh and minstret/minstreth) return the old selected half through the existing isolated CSR execution path. A write replaces that half and preserves the other half from the pre-update 64-bit value, taking priority over automatic increment on the write edge. Since a serialized CSR write executes before its successful ROB retirement, the retirement counter holds a one-shot marker that suppresses only the matching write instruction's retirement increment; later successful instructions still count normally. Both counters increment as 64-bit values, including the low-half carry. The physical boot fixture writes both halves, reads the old value, checks exact minstret 7/9/10/0 results and both high-half carries, and observes the changing cycle low half after the write. This is machine-mode counter semantics in the tested isolated path, not full privilege, inhibits, user high-half aliases or precise asynchronous interrupt support.

### Interrupt cause qualification

The machine CSR bank exposes separate external, timer and software eligibility bits, each qualified by global MSTATUS.MIE and its matching MIE enable. Raw interrupt levels still appear in MIP even when masked. The commit trap arbiter chooses among qualified sources in external, software, timer order. It sends the numerical cause separately from the interrupt flag; the CSR bank records that flag in mcause bit 31, not in the low cause bits. The native commit-subsystem fixture overlaps a masked external line with an enabled timer or software interrupt, tests all-enabled priority, entry MIE/MPIE and MRET restoration, then generates an actual ROB ECALL completion with a synchronous cause 11 and exact synchronous PC. Asynchronous resume-PC selection, pending-store/CSR ordering and precise interrupt delivery at architectural boundaries remain separate requirements; this fixture is not an end-to-end asynchronous execution claim.

### Architectural interrupt resume boundary

Every ROB entry initializes its next PC to PC+4; resolution overwrites it with the actual branch or jump target. Successful retirement updates the architectural next-PC register in lane order, so a dual retirement leaves the second instruction's next address. The machine reset vector and architectural trap/MRET redirects initialize or restore that boundary; speculative predictions do not change it. Hardware interrupt entry uses this tracked address rather than the stale synchronous exception PC. The core defers asynchronous delivery during serialized CSR/store ownership and recovery redirects (and while MRET is completing); synchronous exceptions are not gated by that condition. Native commit-subsystem controls use explicit reset, retirement and taken-branch addresses, repeat MRET/interrupt, and hold eligibility through a deliberately unsafe boundary. The physical-core asynchronous boot sequence below verifies one real serialized-store boundary; ongoing blocked stores can conservatively defer interrupt delivery.


### Physical timer interrupt with a committed store

The native test boots an actual BRAM instruction image through the ROM and
AXI crossbar, sets mtvec, enables the machine timer source and global MIE,
and loads a data word before its warm-cache store. It asserts a timer
request while the store owns the serialized boundary. The monitor checks
there is no early redirect, exactly one store retirement and exactly one
cache write at 0x80000100 with mask 1111 and value 0x55, then the interrupt
redirect to 0x80000080. The machine handler observes mcause 0x80000007,
mepc 0x80000024 and zero mtval. Unlike the synchronous fault handler, this
handler does not change mepc. The actual MRET returns to 0x80000024; the
resumed load reads the committed 0x55 rather than the preloaded 0x12, and
the next two dependent results are 0x56 and 0x57. All thirteen nonzero
architectural register writes match the literal expected sequence.
This is a tested machine-mode timer path and cache-resident committed
store, not complete privilege support, interrupt latency bounds, or an
external-memory durability claim.


### Physical external interrupt during branch recovery

A separate literal BRAM image enables MEIE and global machine MIE, takes
a forward branch from 0x8000001c to 0x80000028, and drives the external
request on the actual mispredict recovery pulse. The monitor checks that
the interrupt cannot redirect while branch recovery owns the boundary.
After the recovery, the handler reads mcause 0x8000000b, mepc 0x80000028,
and zero mtval. MRET uses the resolved target without adjusting mepc.
The twelve nonzero architectural writes include the handler and the
three dependent target results 3, 4 and 5; wrong-path writes to x29/x30
must never occur. This independently checks the machine external source
and resolved-target boundary, not all possible interrupt coincidences.


### Physical software interrupt during isolated CSR execution

The third independent BRAM image enables MSIE and machine MIE, then
executes CSRRW to mscratch with value 0x35. The test drives the software
interrupt while the actual CSR write strobe is active, observes the
pending ownership guard, and checks a single bank write before the
handler redirect. The handler records mcause 0x80000003, mepc 0x8000001c
(the instruction after CSRRW), and zero mtval; MRET returns to that exact
address. The committed old CSR value is zero, the resumed CSR read
returns 0x35, and the subsequent dependent instruction returns 0x36.
All eleven nonzero register retirements are compared with the literal
program. This physical software-source test isolates the CSR ownership
boundary in addition to the existing timer/store and external/branch
cases; it does not establish complete machine interrupt or privilege
conformance.
