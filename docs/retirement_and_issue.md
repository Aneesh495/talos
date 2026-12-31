# Architectural retirement and issue invariants

The core integration fixture supplies a real address-indexed ROM at reset PC 0x1000. Each accepted AXI address returns consecutive words, with the response held until accepted and an explicitly checked single active burst. A monitor follows the physical result broadcasts, then checks the corresponding architectural destination and value in actual in-order retirement signals. A timeout or incorrect write fails the test; a cycle-count-only completion is not acceptance.

The fetch request is independent of the cache response. The PC, predictor advance, and fetch-buffer enqueue operate on the same acceptance event (ready, valid, available space, and no redirect). Advancing before response acceptance loses instruction words and also changes the lookup address during refill. A one-word response advances four bytes; a two-word response advances eight. Redirect recovery and outstanding-burst cancellation require separate tests.

Decode does not pair two instructions requiring the same single-push reservation station. Dispatch either consumes the complete held bundle or stalls it, so a blocked second lane cannot repeatedly allocate the first. The multiply/divide and floating-point source operands have independent PRF read addresses; this change concerns two-operand FPU routing only, not three-operand or rounding support. Divider-busy blocks divider/remainder issue without discarding the waiting RS entry. Multiplication can still issue independently.

The CDB has six independent channels including separate multiplier and divider completion channels. Simultaneous completion preserves both tags, ROB indices and results instead of choosing one and losing the other. All consumers iterate the common channel count. The native test supplies independent synthetic completion events to the actual arbiter, and the addressed ROM extends the four RV32I writes to ten RV32IM writes across two cache lines.

This verifies a bounded deterministic instruction sequence, not full ISA compatibility, branch/trap recovery, memory ordering, timing performance, physical FPGA synthesis, or execution of all software benchmarks.
