# Precise instruction-address alignment

Talos currently executes RV32IM with 32-bit instruction alignment
(IALIGN=32), not compressed instructions. A taken branch or jump whose
target is not divisible by four must raise instruction-address-misaligned
(cause 0) on the control-transfer instruction. An untaken conditional
branch must not trap merely because its encoded displacement is not
word aligned. JALR first clears target bit zero, then alignment is checked.

The ALU0 branch result qualifies an alignment exception only when a
valid taken instruction targets a nonaligned address. It suppresses the
normal branch recovery and predictor update, removes the physical
destination tag from the exception receipt, and transfers the actual
target on a dedicated ROB fault-address sideband. The in-order ROB
retains that address until the synchronous head exception; mtval reports
the effective target, whereas mepc reports the instruction address.
The faulting JAL or JALR must not commit a link value.

A literal RV32I BRAM program exercises an untaken BNE with a halfword
target, taken BEQ, JAL and JALR with such targets, an aligned BEQ and
an aligned JALR after clearing bit zero. Three machine traps must expose
exact cause zero, instruction PC and target address, preserving the
original x5 register and skipping younger instructions. The final
aligned JALR commits the actual return address. The native monitor
also rejects misaligned branch recovery and nonzero physical tags on
the alignment exception channel. The old physical core incorrectly
redirected to the misaligned target, reproduced by the standard NVC
testbench.

    python3 tools/harness/runner.py --suite=unit --filter=tb_talos_instruction_alignment

This validates these taken-control-transfer cases. It does not establish
full privileged compliance, compressed execution, instruction-bus fault
handling, or every concurrent interrupt ordering.
