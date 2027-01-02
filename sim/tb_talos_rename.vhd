-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Testbench: Register Renaming, Speculative RAT, and Checkpointing
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;

entity tb_talos_rename is
end entity tb_talos_rename;

architecture sim of tb_talos_rename is

    constant CLK_PERIOD : time := 10 ns;

    signal clk           : std_logic := '0';
    signal rst_n         : std_logic := '0';
    signal flush         : std_logic := '0';
    signal stall         : std_logic := '0';

    signal decode_bundle : decode_bundle_t := (others => DECODE_PKT_ZERO);
    signal rename_ready  : std_logic;
    signal cdb_bus       : cdb_bus_t := (others => CDB_ENTRY_ZERO);
    signal rename_bundle : rename_bundle_t;
    signal rename_rollback, rename_precise : std_logic := '0';
    signal retire_valid, retire_branch : std_logic := '0';
    signal retire_arch : std_logic_vector(ARCH_REG_BITS-1 downto 0) := (others => '0');
    signal retire_phys, retire_old : std_logic_vector(PHYS_REG_BITS-1 downto 0) := (others => '0');
    signal fl_req0, fl_req1, fl_ready, fl_restore, fl_free : std_logic := '0';
    signal fl_tag0, fl_tag1, fl_free_tag : std_logic_vector(PHYS_REG_BITS-1 downto 0) := (others => '0');
    signal fl_mask, fl_restore_mask : std_logic_vector(PHYS_REG_COUNT-1 downto 0) := (others => '0');

    signal wide_req0, wide_req1, wide_ready, wide_restore, wide_free : std_logic := '0';
    signal wide_tag0, wide_tag1, wide_free_tag : std_logic_vector(6 downto 0) := (others => '0');
    signal wide_mask, wide_restore_mask : std_logic_vector(127 downto 0) := (others => '0');

    signal bank_req0, bank_req1, bank_ready, bank_restore, bank_free : std_logic := '0';
    signal bank_tag0, bank_tag1, bank_free_tag : std_logic_vector(6 downto 0) := (others => '0');
    signal bank_mask, bank_restore_mask : std_logic_vector(127 downto 0) := (others => '0');
    signal wr_req0, wr_req1, wr_dest0, wr_dest1, wr_restore, wr_commit0, wr_commit1 : std_logic := '0';
    signal wr_addr0, wr_addr1, wr_src0, wr_src1 : std_logic_vector(5 downto 0) := (others => '0');
    signal wr_grant0, wr_grant1, wr_phys0, wr_phys1, wr_old0, wr_old1 : std_logic_vector(6 downto 0) := (others => '0');
    signal wr_src_ready0, wr_src_ready1 : std_logic;
    signal wr_cdb_valid : std_logic_vector(CDB_CHANNELS-1 downto 0) := (others => '0');
    signal wr_cdb_values : std_logic_vector(CDB_CHANNELS*XLEN-1 downto 0) := (others => '0');
    type prf_read_array is array (0 to 10) of std_logic_vector(XLEN-1 downto 0);
    signal wide_prf_read : prf_read_array;
    signal wr_cdb_tags : std_logic_vector(CDB_CHANNELS*7-1 downto 0) := (others => '0');
    signal wr_saved_table, wr_committed : std_logic_vector(447 downto 0) := (others => '0');
    signal wr_saved_ready : std_logic_vector(127 downto 0) := (others => '0');
    signal rat_ready_wide : std_logic_vector(127 downto 0);
    signal rat_table_wide : std_logic_vector(447 downto 0);
    signal small_req0, small_req1, small_ready, small_restore, small_free : std_logic := '0';
    signal small_tag0, small_tag1, small_free_tag : std_logic_vector(2 downto 0) := (others => '0');
    signal small_mask, small_restore_mask : std_logic_vector(7 downto 0) := (others => '0');

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.talos_rename_top
        port map (
            clk               => clk,
            rst_n             => rst_n,
            flush             => flush,
            stall             => stall,
            decode_bundle     => decode_bundle,
            rename_ready      => rename_ready,
            current_ghr       => (others => '0'),
            current_tos       => (others => '0'),
            cdb_bus           => cdb_bus,
            rollback_valid    => rename_rollback,
            rollback_id       => (others => '0'),
            retire_recovery_mode => rename_precise,
            commit_val0       => retire_valid,
            commit_rd_arch0   => retire_arch,
            commit_rd_phys0   => retire_phys,
            commit_old_phys0  => retire_old,
            commit_val1       => '0',
            commit_rd_arch1   => (others => '0'),
            commit_rd_phys1   => (others => '0'),
            commit_old_phys1  => (others => '0'),
            commit_is_branch0 => retire_branch,
            commit_ckpt_id0   => (others => '0'),
            commit_is_branch1 => '0',
            commit_ckpt_id1   => (others => '0'),
            rename_bundle     => rename_bundle
        );

    allocator : entity work.talos_free_list
        port map (
            clk => clk, rst_n => rst_n, alloc_req0 => fl_req0, alloc_req1 => fl_req1,
            alloc_tag0 => fl_tag0, alloc_tag1 => fl_tag1, alloc_ready => fl_ready,
            commit_free_val0 => fl_free, commit_free_tag0 => fl_free_tag,
            commit_free_val1 => '0', commit_free_tag1 => (others => '0'),
            restore_valid => fl_restore, restore_mask => fl_restore_mask, current_mask => fl_mask
        );

    wide_allocator : entity work.talos_free_list
        generic map (TOTAL_PREGS => 128, TAG_BITS => 7, INITIAL_ARCH_REGS => 32)
        port map (
            clk => clk, rst_n => rst_n, alloc_req0 => wide_req0, alloc_req1 => wide_req1,
            alloc_tag0 => wide_tag0, alloc_tag1 => wide_tag1, alloc_ready => wide_ready,
            commit_free_val0 => wide_free, commit_free_tag0 => wide_free_tag,
            commit_free_val1 => '0', commit_free_tag1 => (others => '0'),
            restore_valid => wide_restore, restore_mask => wide_restore_mask, current_mask => wide_mask
        );

    bank_allocator : entity work.talos_free_list
        generic map (TOTAL_PREGS => 128, TAG_BITS => 7, INITIAL_ARCH_REGS => 64)
        port map (
            clk => clk, rst_n => rst_n, alloc_req0 => bank_req0, alloc_req1 => bank_req1,
            alloc_tag0 => bank_tag0, alloc_tag1 => bank_tag1, alloc_ready => bank_ready,
            commit_free_val0 => bank_free, commit_free_tag0 => bank_free_tag,
            commit_free_val1 => '0', commit_free_tag1 => (others => '0'),
            restore_valid => bank_restore, restore_mask => bank_restore_mask, current_mask => bank_mask
        );
    wide_rat : entity work.talos_rat
        generic map (ARCH_REGS => 64, PHYS_REGS => 128, TAG_BITS => 7, ARCH_BITS => 6)
        port map (
            clk => clk, rst_n => rst_n,
            ren_req0 => wr_req0, rs1_arch0 => wr_src0, rs2_arch0 => (others => '0'), rs3_arch0 => (others => '0'),
            rd_arch0 => wr_addr0, alloc_tag0 => wr_grant0, has_dest0 => wr_dest0,
            rs1_phys0 => wr_phys0, rs1_ready0 => wr_src_ready0, rs2_phys0 => open, rs2_ready0 => open, rs3_phys0 => open, rs3_ready0 => open,
            old_rd_phys0 => wr_old0,
            ren_req1 => wr_req1, rs1_arch1 => wr_src1, rs2_arch1 => (others => '0'), rs3_arch1 => (others => '0'),
            rd_arch1 => wr_addr1, alloc_tag1 => wr_grant1, has_dest1 => wr_dest1,
            rs1_phys1 => wr_phys1, rs1_ready1 => wr_src_ready1, rs2_phys1 => open, rs2_ready1 => open, rs3_phys1 => open, rs3_ready1 => open,
            old_rd_phys1 => wr_old1, cdb_valid => wr_cdb_valid, cdb_tags => wr_cdb_tags,
            restore_valid => wr_restore, restore_rat_table => wr_saved_table, restore_ready_mask => wr_saved_ready,
            current_rat_table => rat_table_wide, current_ready_mask => rat_ready_wide
        );
    wide_prf : entity work.talos_prf
        generic map (PREGS => 128, TAG_BITS => 7)
        port map (
            clk => clk, rst_n => rst_n,
            raddr0 => wr_phys0, rdata0 => wide_prf_read(0),
            raddr1 => wr_phys1, rdata1 => wide_prf_read(1),
            raddr2 => "0000000", rdata2 => wide_prf_read(2),
            raddr3 => "0111111", rdata3 => wide_prf_read(3),
            raddr4 => "1000000", rdata4 => wide_prf_read(4),
            raddr5 => "1111111", rdata5 => wide_prf_read(5),
            raddr6 => "0000001", rdata6 => wide_prf_read(6),
            raddr7 => "0100000", rdata7 => wide_prf_read(7),
            raddr8 => "1111110", rdata8 => wide_prf_read(8),
            raddr9 => "1111111", rdata9 => wide_prf_read(9),
            raddr10 => "1111110", rdata10 => wide_prf_read(10),
            cdb_valid => wr_cdb_valid, cdb_tags => wr_cdb_tags, cdb_values => wr_cdb_values
        );
    wide_crat : entity work.talos_crat
        generic map (ARCH_REGS => 64, TAG_BITS => 7, ARCH_BITS => 6)
        port map (
            clk => clk, rst_n => rst_n, commit_val0 => wr_commit0, commit_rd_arch0 => wr_addr0,
            commit_rd_phys0 => wr_grant0, commit_val1 => wr_commit1, commit_rd_arch1 => wr_addr1,
            commit_rd_phys1 => wr_grant1, crat_table_out => wr_committed
        );
    small_allocator : entity work.talos_free_list
        generic map (TOTAL_PREGS => 8, TAG_BITS => 3, INITIAL_ARCH_REGS => 4)
        port map (
            clk => clk, rst_n => rst_n, alloc_req0 => small_req0, alloc_req1 => small_req1,
            alloc_tag0 => small_tag0, alloc_tag1 => small_tag1, alloc_ready => small_ready,
            commit_free_val0 => small_free, commit_free_tag0 => small_free_tag,
            commit_free_val1 => '0', commit_free_tag1 => (others => '0'),
            restore_valid => small_restore, restore_mask => small_restore_mask, current_mask => small_mask
        );

    process
        variable errors : natural := 0;
        procedure verify(ok : boolean; label_text : string) is
        begin
            if not ok then
                errors := errors + 1;
                report label_text severity note;
            end if;
        end procedure;
        variable tag10, tag11 : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    begin
        report "[TEST] Starting tb_talos_rename verification...";

        rst_n <= '0';
        wait for 20 ns;
        rst_n <= '1';
        wait until rising_edge(clk);

        assert wide_mask(127 downto 32) = (95 downto 0 => '1') and wide_mask(31 downto 0) = x"00000000"
            report "128-entry allocator must reset according to its geometry" severity failure;

        assert rat_ready_wide(127 downto 64) = x"0000000000000000" and rat_ready_wide(63 downto 0) = x"FFFFFFFFFFFFFFFF"
            report "All initial architectural mappings must be ready in a 64-register RAT" severity failure;
        verify(small_mask = x"F0", "Eight-entry bank reserves four mappings");
        verify(bank_mask(127 downto 64) = x"FFFFFFFFFFFFFFFF" and bank_mask(63 downto 0) = x"0000000000000000",
            "Expanded bank reserves sixty-four mappings");

        assert rename_ready = '1' report "Rename stage should be ready" severity failure;

        -- Instruction 0: addi a0, zero, 10 (rd_arch=10, rs1_arch=0)
        decode_bundle(0).valid     <= '1';
        decode_bundle(0).pc        <= x"80000000";
        decode_bundle(0).rd_arch   <= "001010"; -- 10 (a0)
        decode_bundle(0).has_dest  <= '1';
        decode_bundle(0).rs1_arch  <= "000000"; -- 0 (zero)
        decode_bundle(0).rs2_arch  <= "000000";

        -- Instruction 1: addi a1, a0, 5 (rd_arch=11, rs1_arch=10 -> intra-cycle RAW dependence on inst 0!)
        decode_bundle(1).valid     <= '1';
        decode_bundle(1).pc        <= x"80000004";
        decode_bundle(1).rd_arch   <= "001011"; -- 11 (a1)
        decode_bundle(1).has_dest  <= '1';
        decode_bundle(1).rs1_arch  <= "001010"; -- 10 (a0)
        decode_bundle(1).rs2_arch  <= "000000";

        wait until rising_edge(clk);
        wait for 1 ns;

        -- Verify physical registers were allocated
        assert rename_bundle(0).valid = '1' report "Inst 0 rename invalid" severity failure;
        assert rename_bundle(1).valid = '1' report "Inst 1 rename invalid" severity failure;
        assert unsigned(rename_bundle(0).rd_phys) >= ARCH_REG_COUNT report "Inst 0 rd_phys should be speculative" severity failure;
        assert unsigned(rename_bundle(1).rd_phys) >= ARCH_REG_COUNT report "Inst 1 rd_phys should be speculative" severity failure;
        assert rename_bundle(0).rd_phys /= rename_bundle(1).rd_phys report "Allocated tags should be distinct" severity failure;

        -- Verify intra-cycle forwarding: rs1_phys of inst 1 must match rd_phys of inst 0!
        assert rename_bundle(1).rs1_phys = rename_bundle(0).rd_phys
            report "Intra-cycle rename forwarding failed" severity failure;

        tag10 := rename_bundle(0).rd_phys;
        tag11 := rename_bundle(1).rd_phys;
        decode_bundle <= (others => DECODE_PKT_ZERO);
        wait until rising_edge(clk);

        -- The producer result arrives on the exact edge on which a new
        -- consumer is renamed. The next-stage packet must carry readiness.
        decode_bundle(0).valid <= '1';
        decode_bundle(0).rd_arch <= "001100";
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rs1_arch <= "001010";
        cdb_bus(0).valid <= '1';
        cdb_bus(0).phys_tag <= tag10;
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rename_bundle(0).rs1_phys = tag10 and rename_bundle(0).rs1_ready = '1'
            report "Rename missed same-edge producer completion" severity failure;
        cdb_bus <= (others => CDB_ENTRY_ZERO);
        decode_bundle <= (others => DECODE_PKT_ZERO);
        wait until rising_edge(clk);

        -- A result also may arrive while a renamed consumer is held by
        -- downstream backpressure, before it can be allocated into the RS.
        decode_bundle(0).valid <= '1';
        decode_bundle(0).rd_arch <= "001101";
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rs1_arch <= "001011";
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rename_bundle(0).rs1_phys = tag11 and rename_bundle(0).rs1_ready = '0'
            report "Held consumer should initially await its source" severity failure;
        decode_bundle <= (others => DECODE_PKT_ZERO);
        stall <= '1';
        cdb_bus(0).valid <= '1';
        cdb_bus(0).phys_tag <= tag11;
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rename_bundle(0).valid = '1' and rename_bundle(0).rs1_ready = '1'
            report "Held rename packet missed producer completion" severity failure;
        cdb_bus <= (others => CDB_ENTRY_ZERO);
        stall <= '0';

        -- A lane-one-only destination must receive the first free tag.
        fl_restore <= '1';
        fl_restore_mask <= (63 => '1', 0 => '1', others => '0');
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(fl_mask(0) = '0', "Restore may not mark p0 free");
        fl_restore <= '0';
        fl_req1 <= '1';
        wait for 1 ns;
        verify(fl_ready = '1' and unsigned(fl_tag1) = 63, "Only lane one must be granted p63");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(fl_mask(63) = '0' and fl_ready = '0', "Lane one must consume its grant");

        -- An unadmitted pair cannot consume the sole available tag.
        fl_req1 <= '0';
        fl_restore <= '1';
        fl_restore_mask <= (63 => '1', others => '0');
        wait until rising_edge(clk);
        wait for 1 ns;
        fl_restore <= '0';
        fl_req0 <= '1';
        fl_req1 <= '1';
        wait for 1 ns;
        verify(fl_ready = '0', "A pair needs two free registers");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(fl_mask(63) = '1', "Rejected pair must preserve its only free register");
        fl_free <= '1';
        fl_free_tag <= std_logic_vector(to_unsigned(62, PHYS_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        fl_free <= '0';
        verify(fl_ready = '1' and unsigned(fl_tag0) = 62 and unsigned(fl_tag1) = 63,
            "Retirement supplies a later pair of distinct grants");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(fl_mask = (fl_mask'range => '0'), "Accepted pair consumes both grants");
        fl_req0 <= '0';
        fl_req1 <= '0';

        -- Exercise the actual rename pipeline with lane zero valid but destinationless.
        decode_bundle(0).valid <= '1';
        decode_bundle(1).valid <= '1';
        decode_bundle(1).rd_arch <= "001110";
        decode_bundle(1).has_dest <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_bundle(0).rd_phys = (PHYS_REG_BITS-1 downto 0 => '0') and
            unsigned(rename_bundle(1).rd_phys) = ARCH_REG_COUNT + 4, "Pipeline lane one must allocate the lowest remaining tag");
        decode_bundle <= (others => DECODE_PKT_ZERO);

        report "Allocation admission failures: " & natural'image(errors);
        assert errors = 0 report "Free-list admission controls failed" severity failure;

        -- Exhaust the integrated speculative bank without retirement.
        rst_n <= '0';
        decode_bundle <= (others => DECODE_PKT_ZERO);
        wait until rising_edge(clk);
        wait for 1 ns;
        rst_n <= '1';
        decode_bundle(0).valid <= '1';
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rd_arch <= "000001";
        decode_bundle(1).valid <= '1';
        decode_bundle(1).has_dest <= '1';
        decode_bundle(1).rd_arch <= "000010";
        for i in 0 to (PHYS_REG_COUNT-ARCH_REG_COUNT)/2-1 loop
            wait until rising_edge(clk);
            wait for 1 ns;
            verify(unsigned(rename_bundle(0).rd_phys) = ARCH_REG_COUNT + 2*i and
                unsigned(rename_bundle(1).rd_phys) = ARCH_REG_COUNT + 1 + 2*i, "Unique grants while draining the bank");
        end loop;
        verify(rename_ready = '0', "Exhausted integrated bank must backpressure decode");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_bundle(0).valid = '0' and rename_bundle(1).valid = '0',
            "Denied rename input must become a bubble after output consumption");
        retire_valid <= '1';
        retire_arch <= "000001";
        retire_phys <= std_logic_vector(to_unsigned(ARCH_REG_COUNT, PHYS_REG_BITS));
        retire_old <= std_logic_vector(to_unsigned(1, PHYS_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        retire_valid <= '0';
        verify(rename_ready = '0' and rename_bundle(0).valid = '0',
            "One retiring tag cannot admit a pair or mutate the RAT");
        retire_valid <= '1';
        retire_arch <= "000010";
        retire_phys <= std_logic_vector(to_unsigned(ARCH_REG_COUNT+1, PHYS_REG_BITS));
        retire_old <= std_logic_vector(to_unsigned(2, PHYS_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        retire_valid <= '0';
        verify(rename_ready = '1', "Second retirement makes the pending pair eligible");
        stall <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_ready = '1' and rename_bundle(0).valid = '0',
            "Capacity readiness is independent of downstream hold");
        stall <= '0';
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_bundle(0).valid = '1' and unsigned(rename_bundle(0).rd_phys) = 1 and
            unsigned(rename_bundle(0).old_rd_phys) = PHYS_REG_COUNT-2 and unsigned(rename_bundle(1).rd_phys) = 2 and
            unsigned(rename_bundle(1).old_rd_phys) = PHYS_REG_COUNT-1,
            "Retried pair must receive freed tags and the unchanged old RAT mappings");

        -- Checkpoint saturation is independent of the physical bank.
        rst_n <= '0';
        decode_bundle <= (others => DECODE_PKT_ZERO);
        wait until rising_edge(clk);
        wait for 1 ns;
        rst_n <= '1';
        decode_bundle(0).valid <= '1';
        decode_bundle(0).is_branch <= '1';
        for i in 0 to 7 loop
            wait until rising_edge(clk);
            wait for 1 ns;
            verify(rename_bundle(0).valid = '1' and unsigned(rename_bundle(0).ckpt_id) = i,
                "Every branch consumes a distinct checkpoint");
        end loop;
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rd_arch <= "000011";
        wait for 1 ns;
        verify(rename_ready = '0', "Checkpoint saturation blocks a branch with destination");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_bundle(0).valid = '0', "Checkpoint-blocked branch cannot issue");
        retire_branch <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        retire_branch <= '0';
        verify(rename_ready = '1', "Released checkpoint admits the pending branch");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_bundle(0).valid = '1' and unsigned(rename_bundle(0).rd_phys) = ARCH_REG_COUNT and
            unsigned(rename_bundle(0).old_rd_phys) = 3 and unsigned(rename_bundle(0).ckpt_id) = 0,
            "Checkpoint-blocked branch retained the original RAT and free register");

        -- Standalone geometries: reset, then consume the exact high tag range.
        rst_n <= '0';
        decode_bundle <= (others => DECODE_PKT_ZERO);
        wait until rising_edge(clk);
        wait for 1 ns;
        rst_n <= '1';
        small_req1 <= '1';
        bank_req1 <= '1';
        wait for 1 ns;
        verify(unsigned(small_tag1) = 4 and unsigned(bank_tag1) = 64,
            "Lane-one grant spans the configured initial architectural boundary");
        wait until rising_edge(clk);
        wait for 1 ns;
        small_req0 <= '1';
        bank_req0 <= '1';
        wait for 1 ns;
        verify(unsigned(small_tag0) = 5 and unsigned(small_tag1) = 6,
            "Small bank grants consecutive available tags");
        for i in 0 to 30 loop
            verify(bank_ready = '1' and unsigned(bank_tag0) = 65 + 2*i and
                unsigned(bank_tag1) = 66 + 2*i, "Expanded bank grants every wide pair");
            wait until rising_edge(clk);
            wait for 1 ns;
        end loop;
        verify(bank_ready = '0' and bank_mask(127) = '1',
            "Denied expanded pair preserves last high tag");
        verify(small_ready = '0' and small_mask = x"80",
            "Denied small pair preserves last tag");
        bank_req0 <= '0';
        small_req0 <= '0';
        wait for 1 ns;
        verify(unsigned(bank_tag1) = 127 and unsigned(small_tag1) = 7,
            "Last high tags remain individually allocatable");
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(bank_mask = (bank_mask'range => '0') and small_mask = x"00",
            "Both banks exhausted without duplicate grants");
        bank_req1 <= '0';
        small_req1 <= '0';
        bank_free <= '1';
        small_free <= '1';
        bank_free_tag <= std_logic_vector(to_unsigned(127,7));
        small_free_tag <= "111";
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(bank_mask(127) = '1' and small_mask = x"80",
            "Retirement preserves full-width tag identities");
        bank_free <= '0';
        small_free <= '0';
        bank_restore <= '1';
        small_restore <= '1';
        bank_restore_mask <= (127 => '1', 64 => '1', 0 => '1', others => '0');
        small_restore_mask <= x"11";
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(bank_mask(127) = '1' and bank_mask(126 downto 65) = (61 downto 0 => '0') and bank_mask(64) = '1' and bank_mask(63 downto 0) = x"0000000000000000" and small_mask = x"10",
            "Rollback restores configured masks but excludes physical zero");

        -- Expanded RAT/cRAT geometry: retain upper architectural index bits
        -- and full physical tags through same-cycle forwarding and completion.
        wr_src0 <= "111111";
        wr_src1 <= "100000";
        wr_addr0 <= "111111";
        wr_addr1 <= "111111";
        wr_grant0 <= std_logic_vector(to_unsigned(64,7));
        wr_grant1 <= std_logic_vector(to_unsigned(127,7));
        wait for 1 ns;
        verify(unsigned(wr_phys0) = 63 and wr_src_ready0 = '1' and
            unsigned(wr_phys1) = 32 and wr_src_ready1 = '1',
            "Upper architectural mappings reset ready without truncation");
        wr_saved_table <= rat_table_wide;
        wr_saved_ready <= rat_ready_wide;
        wr_src1 <= "111111";
        wr_req0 <= '1';
        wr_req1 <= '1';
        wr_dest0 <= '1';
        wr_dest1 <= '1';
        wait for 1 ns;
        verify(unsigned(wr_old0) = 63 and unsigned(wr_old1) = 64 and
            unsigned(wr_phys1) = 64 and wr_src_ready1 = '0',
            "Wide intra-cycle RAW and WAW forwarding");
        wait until rising_edge(clk);
        wait for 1 ns;
        wr_req0 <= '0';
        wr_req1 <= '0';
        wait for 1 ns;
        verify(unsigned(wr_phys0) = 127 and wr_src_ready0 = '0' and rat_ready_wide(64) = '0',
            "Wide RAT retains final same-register destination, initially unready");
        wr_cdb_valid(0) <= '1';
        wr_cdb_tags(6 downto 0) <= std_logic_vector(to_unsigned(63,7));
        wr_cdb_values(XLEN-1 downto 0) <= x"11223344";
        wait for 1 ns;
        verify(wr_src_ready0 = '0' and wide_prf_read(0) = x"00000000" and
            wide_prf_read(3) = x"11223344", "Low-tag broadcast must not alias p127");
        wr_cdb_tags(6 downto 0) <= std_logic_vector(to_unsigned(127,7));
        wr_cdb_values(XLEN-1 downto 0) <= x"A5A55A5A";
        wait for 1 ns;
        verify(wr_src_ready0 = '1' and wide_prf_read(0) = x"A5A55A5A",
            "Same-edge completion and value bypass of full-width renamed tag");
        wr_commit0 <= '1';
        wr_commit1 <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        wr_cdb_valid <= (others => '0');
        wr_commit0 <= '0';
        wr_commit1 <= '0';
        verify(rat_ready_wide(127) = '1' and unsigned(wr_committed(447 downto 441)) = 127,
            "Full-width completion and younger committed mapping persist");
        wr_restore <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(unsigned(wr_phys0) = 63 and wr_src_ready0 = '1' and
            rat_ready_wide(127) = '0' and unsigned(wr_committed(447 downto 441)) = 127,
            "Speculative rollback restores upper mapping without changing committed map");
        wr_restore <= '0';

        -- Exercise six independent completion channels through all eleven
        -- read ports of a 128-entry PRF; compare bypass and stored values.
        wr_cdb_valid <= (others => '1');
        wr_cdb_tags(6 downto 0) <= "0000000";
        wr_cdb_tags(13 downto 7) <= "0111111";
        wr_cdb_tags(20 downto 14) <= "1000000";
        wr_cdb_tags(27 downto 21) <= "1111111";
        wr_cdb_tags(34 downto 28) <= "0000001";
        wr_cdb_tags(41 downto 35) <= "1111110";
        wr_cdb_values(31 downto 0) <= x"FFFFFFFF";
        wr_cdb_values(63 downto 32) <= x"0000003F";
        wr_cdb_values(95 downto 64) <= x"00000040";
        wr_cdb_values(127 downto 96) <= x"0000007F";
        wr_cdb_values(159 downto 128) <= x"00000001";
        wr_cdb_values(191 downto 160) <= x"0000007E";
        wait for 1 ns;
        verify(wide_prf_read(0) = x"0000003F" and wide_prf_read(1) = x"0000003F" and
            wide_prf_read(2) = x"00000000" and wide_prf_read(3) = x"0000003F" and
            wide_prf_read(4) = x"00000040" and wide_prf_read(5) = x"0000007F" and
            wide_prf_read(6) = x"00000001" and wide_prf_read(7) = x"00000000" and
            wide_prf_read(8) = x"0000007E" and wide_prf_read(9) = x"0000007F" and
            wide_prf_read(10) = x"0000007E",
            "Every wide read port sees its exact same-cycle completion; p0 ignores writes");
        wait until rising_edge(clk);
        wait for 1 ns;
        wr_cdb_valid <= (others => '0');
        wait for 1 ns;
        verify(wide_prf_read(0) = x"0000003F" and wide_prf_read(1) = x"0000003F" and
            wide_prf_read(2) = x"00000000" and wide_prf_read(3) = x"0000003F" and
            wide_prf_read(4) = x"00000040" and wide_prf_read(5) = x"0000007F" and
            wide_prf_read(6) = x"00000001" and wide_prf_read(7) = x"00000000" and
            wide_prf_read(8) = x"0000007E" and wide_prf_read(9) = x"0000007F" and
            wide_prf_read(10) = x"0000007E",
            "Stored data agrees with bypass across the full tag geometry");
        rst_n <= '0';
        wait for 1 ns;
        for k in wide_prf_read'range loop
            verify(wide_prf_read(k) = x"00000000", "Expanded register file clears on reset");
        end loop;

        -- Inject an upper-bank index at the actual rename interface without
        -- enabling any FP instruction in the architectural decoder.
        decode_bundle <= (others => DECODE_PKT_ZERO);
        rst_n <= '0';
        wait until rising_edge(clk);
        wait for 1 ns;
        rst_n <= '1';
        decode_bundle(0).valid <= '1';
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rd_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        decode_bundle(0).fp_rm <= "010";
        decode_bundle(1).fp_rm <= "011";
        decode_bundle(1).valid <= '1';
        decode_bundle(1).has_dest <= '1';
        decode_bundle(1).rd_arch <= std_logic_vector(to_unsigned(1,ARCH_REG_BITS));
        decode_bundle(1).rs1_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        decode_bundle(1).rs3_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(unsigned(rename_bundle(0).rd_phys)=64 and unsigned(rename_bundle(0).old_rd_phys)=32 and
            unsigned(rename_bundle(1).rd_phys)=65 and unsigned(rename_bundle(1).rs1_phys)=64 and
            unsigned(rename_bundle(1).rs3_phys)=64 and rename_bundle(1).rs3_ready='0',
            "Reserved f0 index renames independently from x0 and forwards to the next lane");
        verify(rename_bundle(0).fp_rm="010" and rename_bundle(1).fp_rm="011",
            "Independent resolved rounding modes survive actual dual rename");
        decode_bundle <= (others => DECODE_PKT_ZERO);
        retire_valid <= '1';
        retire_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        retire_phys <= std_logic_vector(to_unsigned(64,PHYS_REG_BITS));
        retire_old <= std_logic_vector(to_unsigned(32,PHYS_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        retire_valid <= '0';
        decode_bundle(0).valid <= '1';
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rd_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(unsigned(rename_bundle(0).rd_phys)=32 and unsigned(rename_bundle(0).old_rd_phys)=64,
            "Retired upper-slot mapping permits reuse of its previous physical tag");
        decode_bundle <= (others => DECODE_PKT_ZERO);
        rename_precise <= '1';
        rename_rollback <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        rename_rollback <= '0';
        rename_precise <= '0';
        decode_bundle(0).valid <= '1';
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rd_arch <= std_logic_vector(to_unsigned(2,ARCH_REG_BITS));
        decode_bundle(0).rs1_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        decode_bundle(0).rs2_arch <= (others=>'0');
        decode_bundle(0).rs3_arch <= std_logic_vector(to_unsigned(32,ARCH_REG_BITS));
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(unsigned(rename_bundle(0).rs1_phys)=64 and rename_bundle(0).rs1_ready='1' and
            unsigned(rename_bundle(0).rs2_phys)=0 and rename_bundle(0).rs2_ready='1' and
            unsigned(rename_bundle(0).rs3_phys)=64 and rename_bundle(0).rs3_ready='1' and
            unsigned(rename_bundle(0).rd_phys)=32 and unsigned(rename_bundle(0).old_rd_phys)=2,
            "Precise recovery preserves the committed upper mapping and reclaims only uncommitted tags");

        report "Integrated rename admission failures: " & natural'image(errors);
        assert errors = 0 report "Free-list admission controls failed" severity failure;
        report "[PASS] tb_talos_rename verification successful.";
        std.env.stop;
    end process;

end architecture sim;
