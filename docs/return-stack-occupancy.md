# Return address stack occupancy

The sixteen-entry return stack needs to distinguish empty from full. A four-bit modulo index cannot do so. The checkpoint interface now represents the occupancy 0 through 16 with five bits. Empty pop is a no-op; simultaneous pop/push at empty pushes the link, and at nonempty replaces the top. Overflow shifts out the oldest entry and retains the newest sixteen, so reverse order remains defined. A restore request outside the representable capacity leaves the current occupancy unchanged.

At the front-end integration boundary, speculative call/return requests are gated on a BTB hit and accepted taken prediction; a stalled fetch or cache refill cannot repeatedly push or pop the same logical call. The direct front-end native test trains a call and return, holds both explicit fetch stalls and AXI refill stalls, and checks exactly one accepted push and one accepted pop. The direct RAS tests cover full depth, pointer restoration without intervening overwritten contents, empty replacement and overflow.

## Physical core retirement

The physical CPU classifies RISC-V JAL/JALR hints using architectural x1 and x5, before physical register renaming hides the source register. JAL pushes only for a link destination. JALR pops for a link source with a different destination; it pushes for a link destination. With distinct link registers both actions occur (pop then push), including coroutine switches. The link is PC+4 modulo 2^32.

The rename packet carries the two actions and link into the ROB. Only successfully retired entries emit updates; a retiring mispredicted branch still emits its own action, while an exception or squashed younger instruction does not. Both retirement lanes update the bounded stack in program order. A branch, trap or memory redirect does not restore or clear this committed stack. Resolving branches trains the BTB with the corresponding call/return hints.

This conservative committed-stack prediction mode cannot predict from unretired call links, nor does it implement full speculative stack-content checkpoint repair. BTB resolution training remains speculative. The direct front-end test still exercises fetch-accepted speculative mode separately. The physical ROM/BRAM nested-call regression checks six ordered retirement actions and the actual stack links, while separate component tests cover both retirement lanes and all architectural register pairings.
