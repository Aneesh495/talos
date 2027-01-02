# Conditional branch-history checkpoints

Gshare indexes a two-bit direction counter with the branch PC XOR the speculative conditional-branch history at fetch. Do not update history for ordinary instructions or unconditional jumps. A dual-lane fetch can contain two conditional branches; lane zero shifts its predicted bit first, and lane one's checkpoint includes that bit before its own fallthrough prediction. A taken lane-zero prediction suppresses lane one.

Carry the ten-bit checkpoint in each accepted fetch/decode/rename packet until the branch execution unit resolves it. Update the counter using that saved history, not the live fetch history or a zero placeholder. In the standalone predictor's original mode, a conditional misprediction repairs history from that checkpoint with the actual direction; an unconditional redirect restores its checkpoint without shifting a conditional bit, and a non-branch flush clears speculative history. The physical core now uses the retirement recovery mode below.

The native physical ROM/BRAM test follows two cold taken BEQs and two fallthrough BNEs. At the four resolution points the expected history checkpoints are 0, 1, 3, and 6, with wrong-path writes absent and the final architectural register retired. The previous implementation instead supplied zero for the second branch. These checkpoint controls alone do not establish committed table training, return-stack speculative checkpoint repair, or lane-one prediction; the physical core's committed history is described below.


## Architectural redirect recovery

The physical core now retains a second, committed conditional history.
When a branch resolves, the actual taken bit is placed in its existing
ROB entry; only successful in-order conditional retirement shifts the
committed register. Two retire slots shift in program order, not
execution order. If an architectural redirect occurs, the speculative
register is restored to the next committed history, including any
retiring condition on the redirect edge. This supersedes zeroing it
at a trap or other non-branch flush and avoids repairing the physical
history using a younger execute-time misprediction.

The direct predictor test separately verifies dual retirement, ignored
early wrong-path repair and same-edge redirect/retirement; the ROB test
resolves the younger branch first and checks independent ordered taken
bits. The physical ROM/BRAM IRQ regression preserves the retired taken
BEQ across handler entry and MRET, then observes history one on a resumed
not-taken BNE. The earlier cold and dual-fetch history controls remain.
This is committed-history restoration, not committed PHT or BTB table
training; wrong-path table training and speculative performance remain
separate questions.
