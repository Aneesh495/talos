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
    signal fl_req0, fl_req1, fl_ready, fl_restore, fl_free : std_logic := '0';
    signal fl_tag0, fl_tag1, fl_free_tag : std_logic_vector(PHYS_REG_BITS-1 downto 0) := (others => '0');
    signal fl_mask, fl_restore_mask : std_logic_vector(PHYS_REG_COUNT-1 downto 0) := (others => '0');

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
            rollback_valid    => '0',
            rollback_id       => (others => '0'),
            commit_val0       => '0',
            commit_rd_arch0   => (others => '0'),
            commit_rd_phys0   => (others => '0'),
            commit_old_phys0  => (others => '0'),
            commit_val1       => '0',
            commit_rd_arch1   => (others => '0'),
            commit_rd_phys1   => (others => '0'),
            commit_old_phys1  => (others => '0'),
            commit_is_branch0 => '0',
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

        assert rename_ready = '1' report "Rename stage should be ready" severity failure;

        -- Instruction 0: addi a0, zero, 10 (rd_arch=10, rs1_arch=0)
        decode_bundle(0).valid     <= '1';
        decode_bundle(0).pc        <= x"80000000";
        decode_bundle(0).rd_arch   <= "01010"; -- 10 (a0)
        decode_bundle(0).has_dest  <= '1';
        decode_bundle(0).rs1_arch  <= "00000"; -- 0 (zero)
        decode_bundle(0).rs2_arch  <= "00000";

        -- Instruction 1: addi a1, a0, 5 (rd_arch=11, rs1_arch=10 -> intra-cycle RAW dependence on inst 0!)
        decode_bundle(1).valid     <= '1';
        decode_bundle(1).pc        <= x"80000004";
        decode_bundle(1).rd_arch   <= "01011"; -- 11 (a1)
        decode_bundle(1).has_dest  <= '1';
        decode_bundle(1).rs1_arch  <= "01010"; -- 10 (a0)
        decode_bundle(1).rs2_arch  <= "00000";

        wait until rising_edge(clk);
        wait for 1 ns;

        -- Verify physical registers were allocated
        assert rename_bundle(0).valid = '1' report "Inst 0 rename invalid" severity failure;
        assert rename_bundle(1).valid = '1' report "Inst 1 rename invalid" severity failure;
        assert unsigned(rename_bundle(0).rd_phys) >= 32 report "Inst 0 rd_phys should be speculative" severity failure;
        assert unsigned(rename_bundle(1).rd_phys) >= 32 report "Inst 1 rd_phys should be speculative" severity failure;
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
        decode_bundle(0).rd_arch <= "01100";
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rs1_arch <= "01010";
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
        decode_bundle(0).rd_arch <= "01101";
        decode_bundle(0).has_dest <= '1';
        decode_bundle(0).rs1_arch <= "01011";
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
        decode_bundle(1).rd_arch <= "01110";
        decode_bundle(1).has_dest <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        verify(rename_bundle(0).rd_phys = (PHYS_REG_BITS-1 downto 0 => '0') and
            unsigned(rename_bundle(1).rd_phys) = 36, "Pipeline lane one must allocate the lowest remaining tag");
        decode_bundle <= (others => DECODE_PKT_ZERO);

        report "Allocation admission failures: " & natural'image(errors);
        assert errors = 0 report "Free-list admission controls failed" severity failure;
        report "[PASS] tb_talos_rename verification successful.";
        std.env.stop;
    end process;

end architecture sim;
