# Architectural retirement and issue invariants

The core integration fixture supplies a real address-indexed ROM at reset PC 0x1000. Each accepted AXI address returns consecutive words, with the response held until accepted and an explicitly checked single active burst. A monitor follows the physical result broadcasts, then checks the corresponding architectural destination and value in actual in-order retirement signals. A timeout or incorrect write fails the test; a cycle-count-only completion is not acceptance.

The fetch request is independent of the cache response. The PC, predictor advance, and fetch-buffer enqueue operate on the same acceptance event (ready, valid, available space, and no redirect). Advancing before response acceptance loses instruction words and also changes the lookup address during refill. A one-word response advances four bytes; a two-word response advances eight. Redirect recovery and outstanding-burst cancellation require separate tests.

Decode does not pair two instructions requiring the same single-push reservation station. Dispatch either consumes the complete held bundle or stalls it, so a blocked second lane cannot repeatedly allocate the first. The multiply/divide and floating-point source operands have independent PRF read addresses; this change concerns two-operand FPU routing only, not three-operand or rounding support. Divider-busy blocks divider/remainder issue without discarding the waiting RS entry. Multiplication can still issue independently.

The CDB has six independent channels including separate multiplier and divider completion channels. Simultaneous completion preserves both tags, ROB indices and results instead of choosing one and losing the other. All consumers iterate the common channel count. The native test supplies independent synthetic completion events to the actual arbiter, and the addressed ROM extends the four RV32I writes through multiply/divide and dependent loads across three instruction cache lines.

## Addressed data-load acceptance

The core fixture retires 24 exact architectural writes from a literal program, including a word miss, dependent word-seven hit, unsigned and signed byte/halfword hits, two cold subword loads, and independent misses followed by a dependent sum. The responder supplies eight distinct words for the first line and counts exactly five accepted aligned data burst requests.

The data cache line stores little-endian beat i at bits [32i+31:32i]. The MSHR remembers both the word index and byte offset; hit and refill paths use the same shift/extension function for naturally aligned byte and halfword loads. A stable local offer captures address and MSHR ID before the arbiter can stall; the burst retains its ID until the last beat. This prevents the next pending request from receiving another line's result. The fixture exercises overlapping distinct misses, not general same-line miss coalescing or unlimited outstanding load capacity.

This verifies a bounded deterministic instruction sequence, not full ISA compatibility, misaligned or failed AXI response exception delivery, branch/trap recovery, store ordering, dirty eviction correctness, timing performance, physical FPGA synthesis, or execution of all software benchmarks.
