# Physical access-fault retirement

The subsystem's failed-load cohort and cold-store fault paths now have an independent architectural acceptance fixture. The test preloads a literal RV32I image through the actual AXI crossbar into BRAM, releases the core's boot ROM, and executes both an unmapped load and an unmapped cold store at effective addresses 0x40000004 (load) and 0x40000008 (store), on the same AXI-aligned line 0x40000000. The crossbar supplies DECERR; no fabricated CDB exception is injected.

Before the faulting load, x5 holds 42. The instruction at 0x80000010 attempts to overwrite it. The machine handler reads mcause = 5 and mepc = 0x80000010, reads mtval = 0x40000004, increments mepc by eight, and returns. The instruction immediately following the fault would write x7; it must not retire. The resumed instruction computes x8 = x5 + 1 = 43, establishing that the architectural destination survived the failed load.

At 0x80000020 the cold store faults. The handler observes mcause = 7 and mepc = 0x80000020 and mtval = 0x40000008; the younger x10 write is skipped. A later load from real BRAM at 0x80000100 returns 0x12345678 and its dependent addition retires 0x12345679.

The native oracle tracks actual committed destination tags against a shadow physical register file populated by real CDB broadcasts. It checks the exact 17 nonzero destination writes and their values, exactly two unmapped read requests, no faulting store retirement, and no write request to the invalid address. The test executes through the standard NVC runner and detached committed source kit:

    python3 tools/harness/runner.py --suite=unit --filter=tb_talos_access_fault

The first architectural fixture passed the previous RTL for mepc and mcause. Extending it to nonzero data offsets and mtval exposed an actual bug: the old load trap reported the instruction PC 0x80000010 instead of effective address 0x40000004. The memory result mux now publishes the selected precise address on a dedicated fault sideband alongside the memory CDB. A coalesced load retains its original line, word and byte selectors; a cold or misaligned store captures its original AGU address. The ROB captures this sideband only on its valid memory exception receipt and passes the saved value when that head traps. The trap controller selects the data address for data misalignment/access faults, keeping PC and value separate. The subsystem fixture also checks each coalesced target's exact address.

This does not establish all memory ordering, missing terminal bus responses, writeback-machine-check recovery, arbitrary privileged instructions, or complete mtval reporting for all possible exception classes.


## Natural load alignment

The implemented data cache reads and formats bytes inside one 32-bit word. It
does not implement a two-word or two-line read/merge for arbitrary unaligned
halfword or word loads. The memory ingress therefore accepts all byte offsets,
even halfword addresses, and word addresses divisible by four. Other supported
load widths complete as a machine load-address-misaligned exception (cause 4)
with the original effective address and ROB identity, before the LSQ can forward
a value or request a cache fill. The fault carries no physical destination
write. A concurrently completed MSHR retains its receipt until the exceptional
CDB slot has been consumed.

The physical test preloads a literal RV32I image, including aligned LW, LB, LH,
LHU and dependent arithmetic. It exercises warm LH and LW, cold end-of-line
LHU and cold LW; the handler checks cause 4, exact instruction PC and effective
address, and resumes without the younger write or the faulting destination
update. The cold halfword and word addresses must never emit AXI reads. The
direct memory-subsystem fixture asserts the precise fault when it competes
with an unrelated completing refill and checks that the refill survives with
its original data and identity.

    python3 tools/harness/runner.py --suite=unit --filter=tb_talos_load_alignment
    python3 tools/harness/runner.py --suite=unit --filter=tb_talos_writeback

These tests establish the implemented natural-alignment policy, not unaligned
load support or comprehensive memory ordering.
