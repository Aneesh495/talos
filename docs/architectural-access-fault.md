# Physical access-fault retirement

The subsystem's failed-load cohort and cold-store fault paths now have an independent architectural acceptance fixture. The test preloads a literal RV32I image through the actual AXI crossbar into BRAM, releases the core's boot ROM, and executes both an unmapped load and an unmapped cold store at address 0x40000000. The crossbar supplies DECERR; no fabricated CDB exception is injected.

Before the faulting load, x5 holds 42. The instruction at 0x80000010 attempts to overwrite it. The machine handler reads mcause = 5 and mepc = 0x80000010, increments mepc by eight, and returns. The instruction immediately following the fault would write x7; it must not retire. The resumed instruction computes x8 = x5 + 1 = 43, establishing that the architectural destination survived the failed load.

At 0x80000020 the cold store faults. The handler observes mcause = 7 and mepc = 0x80000020; the younger x10 write is skipped. A later load from real BRAM at 0x80000100 returns 0x12345678 and its dependent addition retires 0x12345679.

The native oracle tracks actual committed destination tags against a shadow physical register file populated by real CDB broadcasts. It checks the exact 15 nonzero destination writes and their values, exactly two unmapped read requests, no faulting store retirement, and no write request to the invalid address. The test executes through the standard NVC runner and detached committed source kit:

    python3 tools/harness/runner.py --suite=unit --filter=tb_talos_access_fault

The unmodified RTL passed this added acceptance fixture; this is new architectural evidence for the previously implemented subsystem fault behavior, not a claim that the fixture discovered another bug. It does not establish all memory ordering, missing terminal bus responses, writeback-machine-check recovery, arbitrary privileged instructions, or complete mtval reporting.
