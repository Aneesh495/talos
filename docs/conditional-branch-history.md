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
This restores committed history. The following sections describe retirement-qualified PHT and physical BTB training separately.


## Retirement-qualified direction training

The physical Gshare PHT now uses the PC and speculative history saved
with the original accepted branch packet, carried through the ROB
alongside its actual direction. Retirement, not execution, admits the
update. Unretired younger branches cannot train the physical table.
The standalone predictor mode retains its execution update interface.

The two retirement lanes may index the same PHT bucket because PC XOR
history is not injective. Apply the first saturating two-bit transition
to the old counter and feed that intermediate result into the second
when both indices match. For example, weak taken (10) followed by two
not-taken outcomes becomes strongly not taken (00), not weakly not
taken (01). A direct test makes distinct PC/history pairs alias, then
probes the subsequent transitions. The physical IRQ path also checks
both actual retirement training packets' original PC, history and
actual direction, and the ROB checks distinct fetch-time keys even
when younger resolution arrives first. The physical BTB target-table
uses the separate retirement-qualified packet described below; no universal
performance improvement or speculative isolation claim is made.

## Retirement-qualified target updates

The physical front-end enables `COMMITTED_BTB` alongside committed direction and return-stack modes. Execute recovery still computes both the encoded target and architectural next PC; the ROB preserves them separately, records a target only for resolved aligned control flow and emits a packet only at successful in-order retirement. A not-taken conditional can thus install its encoded target without caching its fall-through as the target. A fault or discarded entry cannot train the table. Both retirement lanes carry their own PC, target and call/return bits. The two-way target buffer composes same-set writes in program order, using two local set values rather than losing the older update. Standalone front-end mode retains execute training for component tests. Replacement recency is updated on accepted fetch hits and on target writes. The pre-edge accepted hit affects the victim selection for an ordered write on the same cycle; a stalled or redirected query does not touch the replacement state. Accepted fetch may be speculative: this changes replacement metadata only, not the physical core's retirement-qualified target payloads. Comprehensive speculative-state isolation remains separate scope.


The physical squash fixture places a direct JAL after a DIV-dependent older BEQ. A J-format instruction has no register source operands: decode must clear both apparent register fields, since those bit positions contain immediate bits. Otherwise `JAL x0,+4` incorrectly waits for x4, the division destination. The fixture checks actual execution order and zero physical source tags on the JAL, then proves the squashed jump supplies no retirement target packet; the older branch retains its encoded target and only the correct-path register writes retire. This is a bounded native execution test, not a universal speculation guarantee.


The integer decoder also distinguishes I-format (one register source) and U-format (no register source) from R, B and S formats (two register sources). The decoded architectural source indices feed the rename table and its ready bits; assigning unused fields to x0 makes them ready without suppressing genuine dependencies. Fifteen literal native controls cover ADDI, shifts, integer loads, JALR, LUI, AUIPC, JAL, register arithmetic/divide, branch, store and CSR forms. Floating-point and fence semantics remain outside this operand-role fixture.
