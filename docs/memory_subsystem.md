# Talos Memory Subsystem: Architecture and Verification

The memory hierarchy of the Talos processor is engineered to deliver high memory bandwidth and low effective load latency in the presence of dynamic out-of-order execution. The memory subsystem combines a split L1 cache architecture with a decoupled Load-Store Queue (LSQ), speculative store-to-load byte forwarding crossbar, memory disambiguation violation detection, a load-queue-sized Miss Status Holding Register (MSHR) target bank, and an AXI4 system fabric.

---

## 1. Architectural Overview

```
                        +---------------------------------------+
                        |           Dispatch Stage              |
                        +---------------------------------------+
                                   |                 |
                   Alloc Load      |                 | Alloc Store
                                   v                 v
                        +-----------------+   +-----------------+
                        |   Load Queue    |   |   Store Queue   |
                        |   (16 Entries)  |   |   (16 Entries)  |
                        +-----------------+   +-----------------+
                                   |                 |
                         AGU Exec  |                 | Store Commit
                                   v                 v
                        +---------------------------------------+
                        | Store-to-Load Byte Forwarding Crossbar|
                        +---------------------------------------+
                                   |                 |
                      Cache Access |                 | Write-Back Buffer
                                   v                 v
                        +---------------------------------------+
                        |        Non-Blocking L1 D-Cache        |
                        |     (8 KB, 4-Way Set-Associative)     |
                        +---------------------------------------+
                                   |                 ^
                        Miss Evict |                 | Refill Response
                                   v                 |
                        +---------------------------------------+
                        |      16-Target MSHR Bank               |
                        +---------------------------------------+
                                           |
                               AXI4 Master | 32-Byte Bursts
                                           v
                        +---------------------------------------+
                        |        System AXI4 Interconnect       |
                        +---------------------------------------+
```

---

## 2. Load-store queue and memory ordering

The 16-entry load and store queues use free-slot searches and ROB identity. A load completion releases its queue entry; a retired store publishes its masked word into the cache rather than writing directly to external memory. A redirect clears speculative queue entries but does not discard an already committed cache write. The current matching-address forwarding path is bounded: it does not implement complete age-ordered byte reconstruction from multiple stores. The core therefore conservatively serializes stores around retirement. Speculative memory-order violation detection exists, but complete ordering/replay correctness is not established.

## 3. Four-way data cache

The data cache has 64 sets, four ways and eight 32-bit words per 32-byte line (8 KiB). Address bits [31:11] are tag, [10:5] set, [4:2] word and [1:0] byte lane. The current RTL has combinational tag/word lookup and registered cache updates; it is not a measured two-cycle SRAM macro implementation.

For each set, the three replacement bits encode a root (bit 0), left child (bit 1), and right child (bit 2). Root selects an eligible subtree and its child selects a way. On refill, the selected path is marked recently used by directing the next victim search to the opposite subtree and child, preserving the other child. With initially zero bits and no hit updates the four initial refill choices are 3, 1, 2, 0; only the fifth refill revisits way 3. The tree currently updates on refill, not every load hit. Native regression checks that four congruent lines remain resident before a fifth replaces a way.

Stores require natural alignment for word/halfword operations. Under the integrated core's serialized store contract, a cold store captures the AGU operands, fetches a clean backing line, and completes the original LSQ entry only after installation; the actual masked data write still occurs only at ROB retirement. Failed read bursts produce a scoped store access-fault receipt. See [cold-store allocation](cold-store-allocation.md); general nonblocking store scheduling and complete architectural exception handling remain future work.

## 4. Dirty victim ownership and AXI write burst

A cache refill may replace a dirty line only when the cache's one-entry copied-victim buffer can accept it. The register holds the complete aligned address and all 256 data bits until the downstream controller accepts them. A simultaneous older committed store to the selected victim overlays its byte mask on the copied data before the line is replaced. A stalled victim denies subsequent refill acceptance. Redirects can discard speculative refill requests, but cannot erase committed victim data.

The memory top captures this immutable victim into a second local register and drives independent AXI AW and W channels. The burst is eight 32-bit incrementing beats (AWLEN=7, AWSIZE=2, WSTRB=1111). Each valid channel remains asserted with stable contents until its own ready handshake; W advances only on WVALID and WREADY. WLAST is true only for beat seven. The controller waits until both the address and all eight words have transferred, then accepts exactly one B response. An OKAY response releases the buffer. A non-OKAY response retains the victim and latches a memory-top fault, withholding new refills until reset. The core wires the response and the internal fault signal, but no full architectural machine-check trap/reconciliation is implemented.

The bounded writeback storage is two 256-bit copies and associated addresses/control. For each dirty eviction the wire traffic is one address, eight data transfers and one response. This count is a protocol invariant rather than a throughput or latency claim: independent stalls can extend the transaction indefinitely.

## 5. Refill ownership and MSHR limits

The integrated bank has one retained target per load-queue slot (16), each holding a line address, ROB identity, destination tag, word/byte offset and operation. A standalone MSHR defaults to four slots; the memory top instantiates it at the LQ bound and widens the internal slot ID accordingly. An allocated unresolved load cannot consume more than one target slot, and the LQ releases capacity only on a completion or flush. The integration asserts that a cache miss never arrives without a free slot. This is target capacity, **not** sixteen simultaneous bus transactions.

Matching-line targets share the selected backing request and completed line, but independently serialize through the memory CDB. The memory top captures one aligned address and MSHR ID, holds AR until accepted, assembles eight ordered accepted words, and publishes the matching cohort before cache installation. A warm cache hit can stall the cohort without losing its tag or selected word. While a dirty victim is pending or awaiting B, a new read cannot start.

A non-OKAY RRESP on any beat or malformed terminal beat count invalidates the entire backing response. Every retained target receives a load access-fault receipt (cause 5), with its original ROB and destination identity and no cache line installed. A separate cancellation flag distinguishes a redirected read from a failed current read: a previously exposed request drains through RLAST even after flush, but cannot publish a fault or a line into a recycled slot. A new correctly formed read can retry the line after the fault cohort drains.

These are bounded memory-subsystem guarantees, not fully nonblocking dirty traffic, arbitrary missing-RLAST recovery, general memory ordering, or full architectural exception conformance.

## 6. Native acceptance

Run `python3 tools/harness/runner.py --suite=unit --filter=tb_talos_writeback` and `python3 tools/harness/runner.py --suite=unit --filter=tb_talos_dcache` after installing the pinned NVC toolchain. The memory-top fixture loads four congruent lines, commits a known word, causes an eviction, and checks every accepted word against distinct literal data, independent AW-first and W-first stalls, WLAST, response completion, redirect behavior and a retained fault. The cache fixture also checks congruent residency and a simultaneous committed store copied into a stalled victim. The same fixture stalls the first AR while issuing all sixteen distinct cold loads, then checks every ROB/tag/data receipt, backpressure and no duplicate requests. It exercises three coalesced targets under intermediate RRESP failure and early RLAST, verifies cold retry, and checks a failed old response after redirect and identity reuse. These are subsystem tests. The existing core retirement fixture remains separate; the internal SoC crossbar's complete dirty-burst behavior, external memory integration and system-wide error recovery are not established.

---

## 7. L1 Instruction Cache

The L1 instruction cache (`talos_icache.vhd`) provides a steady instruction stream to the front-end fetch queue:
- **Capacity**: 8 KB
- **Associativity**: 2-way set-associative (128 sets, 32 bytes per line).
- **Access Width**: 64 bits per cycle (two consecutive 32-bit instructions).
- **Refill Engine**: Dedicated AXI4 master burst read interface operating independently of the data cache.

---

## 8. AXI4 System Interconnect and Peripheral Fabric

Talos connects to memory and peripherals via an AXI4 crossbar hierarchy:
1. **AXI4-Full Cache Interconnect**: Bridges the L1 I-Cache and L1 D-Cache burst interfaces to external DDR or high-capacity system memory.
2. **AXI4-Lite Peripheral Crossbar**: Bridges single-word memory-mapped I/O transactions to:
   - **Boot ROM** (`0x0000_1000`): Contains reset bootstrap code and self-tests.
   - **Synchronous BRAM** (`0x8000_0000`): Primary low-latency scratchpad memory.
   - **16550 UART** (`0x1000_0000`): Full-duplex serial console with 16-byte FIFO buffers and baud rate generator.
   - **Core-Local Interruptor (CLINT)** (`0x0200_0000`): Provides 64-bit `mtime` and `mtimecmp` registers driving timer interrupt lines to the CPU core.

### Synchronous BRAM transaction boundary

The mapped BRAM accepts one owner at a time at base `0x80000000`, prioritizing AW if both address channels are offered. Its supported transfers are aligned 32-bit incrementing bursts entirely within the configured memory window and a single 4 KiB AXI boundary. AW captures address, ID and length before accepting W; each accepted beat advances by four bytes, and byte enables preserve masked bytes. Invalid address, size, burst or lock requests generate SLVERR without modifying RAM. A WLAST mismatch generates SLVERR and suppresses the mismatched beat; earlier correctly accepted words are not rolled back. This is not transactional burst atomicity.

A read has an issue edge (synchronous memory access), a capture edge, and a stable response held until RREADY. Each accepted response advances exactly one word; the final beat is valid even when RREADY was already high. The state machine serializes reads and writes to the single RAM port, not a pipelined bandwidth optimization. The native `tb_talos_bram` test exercises eight distinct words, independent address/data arrival, masked writes, response stalls, invalid range and WLAST, and readback. The fabric's crossbar ownership and system-wide exception recovery remain separate.

### Crossbar ownership and ROM bridge

The crossbar has separate one-outstanding read and write state machines. Each accepted address owns its route until the terminal response is accepted. RAM transfers preserve the full AXI channels; changing the input address after acceptance cannot send W, B or R to another slave. At the boot ROM, an aligned incrementing burst inside its 64-byte window is decomposed into individual AXI-Lite reads and reassembled with the original ID and exact remaining-beat count. The reset words are LUI x1,0x80000 and JALR x0,x1,0, targeting the BRAM base without a PC-relative offset. The native crossbar test checks the actual ROM words, not core retirement of the bootstrap.

The timer and UART bridge supports only aligned single full-word transactions; the existing endpoints do not implement independent general-purpose AXI-Lite ownership or partial write masks. The bridge buffers the upstream write data and issues it together with the retained address; unsupported requests return SLVERR, unmapped addresses and ROM writes return DECERR. The timer is mapped at `0x11000000`, the UART at `0x10000000`, each occupying 16 bytes, while the BRAM enforces its own window. Error reads return the requested number of zero-data beats with the original ID. No full AXI4 compliance, cacheable MMIO semantics or end-to-end exception handling is claimed.

### Instruction refill ownership across redirects

An instruction-cache miss retains the original set, tag, selected way and
aligned AR address. The address offer cannot be withdrawn once presented;
while a redirect invalidates visible lines, any offered or accepted refill
must still drain through its final RLAST handshake. A poisoned refill is
never installed under the new fetch address. The controller also rejects
failed response codes and early/missing final markers, draining an
oversized response without indexing beyond the eight-word buffer. Only an
unpoisoned accepted eighth word with RLAST can enter the installation state.
A later redirect discards that installation as well.

The native direct fixture stalls AR, redirects before and during the burst,
changes the live fetch address while data is outstanding, and verifies
exact subsequent words and malformed/failed transfers. The integrated boot
fixture exercises an actual outstanding ROM refill during the jump to
physical BRAM, rather than a simulated zero-latency instruction source.
This is not a guarantee of forward progress if an external slave never
supplies its terminal response, nor a complete architectural bus fault trap.

### Precise retirement redirect recovery

The integrated core generates branch redirection at ROB retirement, when
all older instructions and the redirecting instruction are architectural.
A snapshot captured before the decoded branch bundle therefore cannot be
used directly: it may omit an older lane's destination, a completed value,
or the jump's own link destination. The core selects retirement recovery,
which reconstructs the speculative RAT from the committed RAT plus valid
same-edge retirement writes in lane order. Exactly the mapped physical tags
(including zero) are ready and unavailable for allocation; all other tags
are free. The separate checkpoint mechanism remains available to standalone
speculative recovery, but is not consumed by this retirement-only mode.
No-destination ROB entries carry zero destination tags and cannot free or
remap registers. ALU instructions with destination zero still broadcast a
completion to the ROB; the physical register file ignores tag zero.

The physical boot test checks the actual ROM jump and instruction fetch
through the crossbar and BRAM, then an ADDI that uses the already committed
boot register, a destination-zero NOP, and a dependent arithmetic result.
This is scoped retirement redirect and integer completion evidence, not a
claim of speculative early branch recovery or full CSR/exception handling.
