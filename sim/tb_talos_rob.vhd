-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Testbench: 32-Entry Circular Reorder Buffer (In-Order Retirement)
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;

entity tb_talos_rob is
end entity tb_talos_rob;

architecture sim of tb_talos_rob is

    constant CLK_PERIOD : time := 10 ns;

    signal clk            : std_logic := '0';
    signal rst_n          : std_logic := '0';
    signal flush          : std_logic := '0';

    -- Allocation interface
    signal alloc_val0     : std_logic := '0';
    signal alloc_pc0      : std_logic_vector(31 downto 0) := x"80000000";
    signal alloc_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0)  := "001010"; -- a0
    signal alloc_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0)  := "0100000"; -- p32
    signal alloc_old_phys0: std_logic_vector(PHYS_REG_BITS-1 downto 0)  := "0001010"; -- p10

    signal alloc_val1     : std_logic := '0';
    signal alloc_pc1      : std_logic_vector(31 downto 0) := x"80000004";
    signal alloc_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0)  := "001011"; -- a1
    signal alloc_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0)  := "0100001"; -- p33
    signal alloc_old_phys1: std_logic_vector(PHYS_REG_BITS-1 downto 0)  := "0001011"; -- p11

    signal rob_has_space1 : std_logic;
    signal rob_has_space2 : std_logic;
    signal alloc_idx0     : std_logic_vector(4 downto 0);
    signal alloc_idx1     : std_logic_vector(4 downto 0);

    -- CDB interface
    signal cdb_bus        : cdb_bus_t := (others => CDB_ENTRY_ZERO);

    -- Commit interface
    signal alloc_branch0,alloc_branch1,alloc_jump0,alloc_jump1,branch_resolved,branch_actual_taken : std_logic := '0';
    signal resolved_recovery,resolved_predict : std_logic_vector(31 downto 0):=(others=>'0');
    signal retire_btb0,retire_btb1 : btb_update_t;
    signal resolved_index : std_logic_vector(4 downto 0) := (others=>'0');
    signal commit_branch0,commit_branch1,commit_taken0,commit_taken1 : std_logic;
    signal alloc_ghr0,alloc_ghr1 : std_logic_vector(9 downto 0) := (others=>'0');
    signal retire_ghr0,retire_ghr1 : std_logic_vector(9 downto 0);
    signal retire_pc0,retire_pc1 : std_logic_vector(31 downto 0);
    signal alloc_ras0,alloc_ras1,commit_ras0,commit_ras1 : ras_update_t := RAS_UPDATE_ZERO;
    signal commit_val0    : std_logic;
    signal commit_val1    : std_logic;
    signal commit_rd_phys0: std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal commit_rd_arch0: std_logic_vector(ARCH_REG_BITS-1 downto 0);
    signal commit_old_phys0: std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal alloc_has_dest0 : std_logic := '1';
    signal commit_rd_phys1: std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal commit_rd_arch1: std_logic_vector(ARCH_REG_BITS-1 downto 0);
    signal commit_old_phys1: std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal alloc_has_dest1 : std_logic := '1';
    signal alloc_fp0, alloc_fp1 : std_logic := '0';
    signal retired_flags0, retired_flags1 : std_logic_vector(4 downto 0);

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.talos_rob
        port map (
            clk               => clk,
            rst_n             => rst_n,
            flush             => flush,
            alloc_val0        => alloc_val0,
            alloc_pc0         => alloc_pc0,
            alloc_rd_arch0    => alloc_rd_arch0,
            alloc_rd_phys0    => alloc_rd_phys0,
            alloc_old_phys0   => alloc_old_phys0,
            alloc_has_dest0   => alloc_has_dest0,
            alloc_is_fpu0     => alloc_fp0,
            alloc_is_store0   => '0',
            alloc_is_branch0  => alloc_branch0,
            alloc_is_jump0    => alloc_jump0,
            alloc_ckpt_id0    => (others => '0'),
            alloc_ras0        => alloc_ras0,
            alloc_ghr0        => alloc_ghr0,
            alloc_val1        => alloc_val1,
            alloc_pc1         => alloc_pc1,
            alloc_rd_arch1    => alloc_rd_arch1,
            alloc_rd_phys1    => alloc_rd_phys1,
            alloc_old_phys1   => alloc_old_phys1,
            alloc_has_dest1   => alloc_has_dest1,
            alloc_is_fpu1     => alloc_fp1,
            alloc_is_store1   => '0',
            alloc_is_branch1  => alloc_branch1,
            alloc_is_jump1    => alloc_jump1,
            alloc_ckpt_id1    => (others => '0'),
            alloc_ras1        => alloc_ras1,
            alloc_ghr1        => alloc_ghr1,
            rob_has_space1    => rob_has_space1,
            rob_has_space2    => rob_has_space2,
            alloc_idx0_out    => alloc_idx0,
            alloc_idx1_out    => alloc_idx1,
            cdb_bus           => cdb_bus,
            branch_resolved   => branch_resolved,
            branch_actual_taken => branch_actual_taken,
            branch_rob_idx    => resolved_index,
            branch_mispred    => '0',
            branch_target_pc  => resolved_recovery,
            branch_predict_target=>resolved_predict,
            commit_val0       => commit_val0,
            commit_fp_flags0  => retired_flags0,
            commit_rd_arch0   => commit_rd_arch0,
            commit_rd_phys0   => commit_rd_phys0,
            commit_old_phys0  => commit_old_phys0,
            commit_is_store0  => open,
            commit_is_branch0 => commit_branch0,
            commit_taken0     => commit_taken0,
            commit_pc0        => retire_pc0,
            commit_ghr0       => retire_ghr0,
            commit_ckpt_id0   => open,
            commit_ras0       => commit_ras0,
            commit_btb0=>retire_btb0,
            commit_val1       => commit_val1,
            commit_fp_flags1  => retired_flags1,
            commit_rd_arch1   => commit_rd_arch1,
            commit_rd_phys1   => commit_rd_phys1,
            commit_old_phys1  => commit_old_phys1,
            commit_is_store1  => open,
            commit_is_branch1 => commit_branch1,
            commit_taken1     => commit_taken1,
            commit_pc1        => retire_pc1,
            commit_ghr1       => retire_ghr1,
            commit_ckpt_id1   => open,
            commit_ras1       => commit_ras1,
            commit_btb1=>retire_btb1,
            trap_val          => open,
            trap_pc           => open,
            trap_cause        => open,
            trap_epc          => open,
            mispred_val       => open,
            mispred_pc        => open,
            mispred_ckpt_id   => open
        );

    process
        variable target_idx0 : std_logic_vector(4 downto 0);
        variable target_idx1 : std_logic_vector(4 downto 0);
    begin
        report "[TEST] Starting tb_talos_rob verification...";

        rst_n <= '0';
        wait for 20 ns;
        rst_n <= '1';
        wait until rising_edge(clk);

        assert rob_has_space1 = '1' and rob_has_space2 = '1'
            report "ROB should have space on reset" severity failure;

        -- 1. Sample allocated indices and allocate two instructions
        target_idx0 := alloc_idx0;
        target_idx1 := alloc_idx1;
        alloc_val0  <= '1';
        alloc_val1  <= '1';
        alloc_ras0<=('1','0',x"80000004"); alloc_ras1<=('1','1',x"80000008");
        wait until rising_edge(clk);
        alloc_val0  <= '0';
        alloc_val1  <= '0';

        -- 2. Out-of-order completion: Complete instruction 1 on CDB first!
        cdb_bus(0).valid    <= '1';
        cdb_bus(0).rob_idx  <= target_idx1;
        cdb_bus(0).phys_tag <= "0100001";
        cdb_bus(0).value    <= x"00000005";
        wait until rising_edge(clk);
        cdb_bus <= (others => CDB_ENTRY_ZERO);

        -- Verify that inst 1 does NOT commit yet (inst 0 at head is still executing!)
        wait for 1 ns;
        assert commit_val0 = '0' and commit_val1 = '0'
            report "ROB committed out of order! Strict in-order commit violated." severity failure;

        assert commit_ras0=RAS_UPDATE_ZERO and commit_ras1=RAS_UPDATE_ZERO report "Unretired hint escaped ROB" severity failure;
        -- 3. Now complete instruction 0 on CDB
        cdb_bus(0).valid    <= '1';
        cdb_bus(0).rob_idx  <= target_idx0;
        cdb_bus(0).phys_tag <= "0100000";
        cdb_bus(0).value    <= x"0000000A";
        wait until rising_edge(clk);
        cdb_bus <= (others => CDB_ENTRY_ZERO);

        -- Both instructions are now ready and should retire in program order
        wait for 1 ns;
        assert commit_val0 = '1' report "Inst 0 should commit" severity failure;
        assert commit_rd_phys0 = "0100000" report "Inst 0 commit phys reg mismatch" severity failure;
        assert commit_val1 = '1' report "Inst 1 should commit" severity failure;
        assert commit_rd_phys1 = "0100001" report "Inst 1 commit phys reg mismatch" severity failure;
        assert commit_ras0=alloc_ras0 and commit_ras1=alloc_ras1 report "Dual retirement lost the distinct RAS actions" severity failure;
        alloc_ras0<=RAS_UPDATE_ZERO; alloc_ras1<=RAS_UPDATE_ZERO;

        wait until rising_edge(clk);
        wait for 1 ns;
        assert commit_val0 = '0' and commit_val1 = '0'
            report "ROB should be empty after commits" severity failure;

        assert commit_ras0=RAS_UPDATE_ZERO and commit_ras1=RAS_UPDATE_ZERO report "Idle retirement replayed a hint" severity failure;
        -- Branch/store encodings may carry nonzero raw rd bits. When no
        -- destination exists, neither lane may remap or free a register.
        target_idx0 := alloc_idx0; target_idx1 := alloc_idx1;
        alloc_has_dest0<='0'; alloc_has_dest1<='0'; alloc_val0<='1'; alloc_val1<='1';
        wait until rising_edge(clk); alloc_val0<='0'; alloc_val1<='0';
        cdb_bus(0).valid<='1'; cdb_bus(0).rob_idx<=target_idx0; cdb_bus(0).phys_tag<=(others=>'0');
        cdb_bus(1).valid<='1'; cdb_bus(1).rob_idx<=target_idx1; cdb_bus(1).phys_tag<=(others=>'0');
        wait until rising_edge(clk); cdb_bus<=(others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert commit_val0='1' and commit_val1='1' report "Destinationless entries did not retire" severity failure;
        assert commit_rd_arch0="000000" and commit_rd_phys0="0000000" and commit_old_phys0="0000000"
            report "Destinationless lane zero exposed stale register ownership" severity failure;
        assert commit_rd_arch1="000000" and commit_rd_phys1="0000000" and commit_old_phys1="0000000"
            report "Destinationless lane one exposed stale register ownership" severity failure;
        -- Resolve younger taken first, then older not-taken. Both retire
        -- together in program order and keep their independent outcomes.
        wait until rising_edge(clk); wait for 1 ns;
        target_idx0:=alloc_idx0; target_idx1:=alloc_idx1;
        alloc_branch0<='1'; alloc_branch1<='1'; alloc_val0<='1'; alloc_val1<='1';
        alloc_ghr0<=std_logic_vector(to_unsigned(37,10)); alloc_ghr1<=std_logic_vector(to_unsigned(84,10));
        wait until rising_edge(clk); alloc_val0<='0'; alloc_val1<='0';
        branch_resolved<='1'; branch_actual_taken<='1'; resolved_index<=target_idx1;
        resolved_recovery<=x"80000080";resolved_predict<=x"80000080";
        cdb_bus(0).valid<='1'; cdb_bus(0).rob_idx<=target_idx1;
        wait until rising_edge(clk); wait for 1 ns;
        assert commit_val0='0' and commit_val1='0' report "Younger branch outcome retired early" severity failure;
        assert retire_btb0.valid='0' and retire_btb1.valid='0' report "Unretired branch exposed target update" severity failure;
        branch_actual_taken<='0'; resolved_index<=target_idx0;
        resolved_recovery<=x"80000004";resolved_predict<=x"80000040";
        cdb_bus(0).rob_idx<=target_idx0;
        wait until rising_edge(clk); branch_resolved<='0'; cdb_bus<=(others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert commit_val0='1' and commit_val1='1' and commit_branch0='1' and commit_branch1='1'
            report "Completed conditional entries did not retire together" severity failure;
        assert commit_taken0='0' and commit_taken1='1' report "Out-of-order outcome capture corrupted retirement history" severity failure;
        assert retire_pc0=x"80000000" and retire_pc1=x"80000004" and unsigned(retire_ghr0)=37 and unsigned(retire_ghr1)=84
            report "ROB lost independent fetch-time predictor training keys" severity failure;
        assert retire_btb0.valid='1' and retire_btb0.pc=x"80000000" and retire_btb0.target=x"80000040" and
               retire_btb1.valid='1' and retire_btb1.pc=x"80000004" and retire_btb1.target=x"80000080"
            report "Target packets lost order or confused not-taken target with recovery PC" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert commit_val0='0' and commit_val1='0' and commit_taken0='0' and commit_taken1='0'
            report "Idle ROB replayed a branch outcome" severity failure;
        assert retire_btb0=BTB_UPDATE_ZERO and retire_btb1=BTB_UPDATE_ZERO
            report "Idle ROB replayed target update" severity failure;

        -- A resolved younger jump remains speculative until the older
        -- instruction retires. A flush discards it, including its hint.
        target_idx0:=alloc_idx0;target_idx1:=alloc_idx1;
        alloc_branch0<='0';alloc_branch1<='0';alloc_jump1<='1';
        alloc_ras1<=('1','0',x"80000008");alloc_val0<='1';alloc_val1<='1';
        wait until rising_edge(clk);alloc_val0<='0';alloc_val1<='0';
        branch_resolved<='1';branch_actual_taken<='1';resolved_index<=target_idx1;
        resolved_recovery<=x"80000100";resolved_predict<=x"80000100";
        wait until rising_edge(clk);wait for 1 ns;
        assert retire_btb0.valid='0' and retire_btb1.valid='0'
            report "Wrong-path jump trained before older instruction" severity failure;
        branch_resolved<='0';flush<='1';wait until rising_edge(clk);wait for 1 ns;flush<='0';
        assert retire_btb0=BTB_UPDATE_ZERO and retire_btb1=BTB_UPDATE_ZERO
            report "Flushed speculative target escaped" severity failure;
        alloc_jump1<='0';alloc_ras1<=RAS_UPDATE_ZERO;
        -- On a fresh allocation an actual jump emits target metadata,
        -- even though it is not a conditional Gshare training packet.
        wait for 1 ns;target_idx0:=alloc_idx0;
        alloc_jump0<='1';alloc_ras0<=('1','1',x"80000004");alloc_val0<='1';
        wait until rising_edge(clk);alloc_val0<='0';
        resolved_index<=target_idx0;branch_resolved<='1';
        resolved_recovery<=x"80000200";resolved_predict<=x"80000200";
        wait until rising_edge(clk);wait for 1 ns;branch_resolved<='0';
        assert commit_val0='1' and commit_branch0='0' and retire_btb0.valid='1' and
               retire_btb0.target=x"80000200" and retire_btb0.is_call='1' and retire_btb0.is_return='1'
            report "Successfully retired jump did not emit both target and RAS hints" severity failure;
        wait until rising_edge(clk);wait for 1 ns;
        alloc_jump0<='0';alloc_ras0<=RAS_UPDATE_ZERO;
        target_idx0:=alloc_idx0;alloc_branch0<='1';alloc_val0<='1';
        wait until rising_edge(clk);alloc_val0<='0';
        branch_resolved<='1';branch_actual_taken<='0';resolved_index<=target_idx0;
        resolved_recovery<=x"80000004";resolved_predict<=x"80000042";
        wait until rising_edge(clk);wait for 1 ns;branch_resolved<='0';
        assert commit_val0='1' and retire_btb0.valid='0'
            report "Non-taken unaligned target should not enter IALIGN32 BTB" severity failure;
        wait until rising_edge(clk);wait for 1 ns;
        -- A same-cycle precise fault overrides a resolved target.
        target_idx0:=alloc_idx0;alloc_val0<='1';
        wait until rising_edge(clk);alloc_val0<='0';
        resolved_index<=target_idx0;branch_resolved<='1';resolved_predict<=x"80000300";
        cdb_bus(0).valid<='1';cdb_bus(0).rob_idx<=target_idx0;
        cdb_bus(0).exception<='1';cdb_bus(0).exc_cause<="00010";
        wait until rising_edge(clk);wait for 1 ns;branch_resolved<='0';
        cdb_bus<=(others=>CDB_ENTRY_ZERO);
        assert commit_val0='0' and retire_btb0.valid='0'
            report "Faulted branch emitted a target packet" severity failure;
        flush<='1';wait until rising_edge(clk);wait for 1 ns;flush<='0';
        assert retire_btb0=BTB_UPDATE_ZERO and retire_btb1=BTB_UPDATE_ZERO severity failure;

        -- Tagged floating status is not visible until the specific instruction
        -- retires; exercise reversed completion, flush and recycled slots.
        flush <= '1'; wait until rising_edge(clk); wait for 1 ns; flush <= '0';
        alloc_branch0 <= '0'; alloc_branch1 <= '0'; alloc_jump0 <= '0'; alloc_jump1 <= '0';
        alloc_has_dest0 <= '1'; alloc_has_dest1 <= '1';
        alloc_rd_phys0 <= std_logic_vector(to_unsigned(72,PHYS_REG_BITS));
        alloc_rd_phys1 <= std_logic_vector(to_unsigned(73,PHYS_REG_BITS));
        alloc_fp0 <= '1'; alloc_fp1 <= '1'; alloc_val0 <= '1'; alloc_val1 <= '1';
        wait for 1 ns; target_idx0 := alloc_idx0; target_idx1 := alloc_idx1;
        wait until rising_edge(clk); alloc_val0 <= '0'; alloc_val1 <= '0';
        cdb_bus(4).valid <= '1'; cdb_bus(4).rob_idx <= target_idx1;
        cdb_bus(4).phys_tag <= std_logic_vector(to_unsigned(73,PHYS_REG_BITS)); cdb_bus(4).fp_flags <= "10001";
        wait until rising_edge(clk); wait for 1 ns;
        assert commit_val0='0' and commit_val1='0' and retired_flags0="00000" and retired_flags1="00000"
            report "Speculative younger FP completion leaked flags" severity failure;
        -- An incorrect tag aimed at the older ROB index cannot retire it.
        cdb_bus(4).rob_idx <= target_idx0; cdb_bus(4).phys_tag <= std_logic_vector(to_unsigned(74,PHYS_REG_BITS));
        cdb_bus(4).fp_flags <= "11111";
        wait until rising_edge(clk); wait for 1 ns;
        assert commit_val0='0' and commit_val1='0' report "Wrong FP physical tag completed ROB entry" severity failure;
        cdb_bus(4).phys_tag <= std_logic_vector(to_unsigned(72,PHYS_REG_BITS)); cdb_bus(4).fp_flags <= "00110";
        wait until rising_edge(clk); cdb_bus <= (others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert commit_val0='1' and commit_val1='1' and retired_flags0="00110" and retired_flags1="10001"
            report "FP flags lost their ordered retirement identity" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert retired_flags0="00000" and retired_flags1="00000" report "Idle ROB repeated FP status" severity failure;

        -- A younger completion is discarded on recovery. Reuse slot zero
        -- as an integer op with the same destination tag; stale FP status
        -- must not complete it or appear at retirement.
        target_idx0 := alloc_idx0; target_idx1 := alloc_idx1;
        alloc_val0 <= '1'; alloc_val1 <= '1';
        wait until rising_edge(clk); alloc_val0 <= '0'; alloc_val1 <= '0';
        cdb_bus(4).valid <= '1'; cdb_bus(4).rob_idx <= target_idx1;
        cdb_bus(4).phys_tag <= std_logic_vector(to_unsigned(73,PHYS_REG_BITS)); cdb_bus(4).fp_flags <= "11111";
        wait until rising_edge(clk); cdb_bus <= (others=>CDB_ENTRY_ZERO);
        flush <= '1'; wait until rising_edge(clk); wait for 1 ns; flush <= '0';
        assert retired_flags0="00000" and retired_flags1="00000" report "Flush exposed wrong-path FP flags" severity failure;
        alloc_fp0 <= '0'; alloc_fp1 <= '0';
        alloc_val0 <= '1'; wait for 1 ns; target_idx0 := alloc_idx0;
        wait until rising_edge(clk); alloc_val0 <= '0';
        cdb_bus(4).valid <= '1'; cdb_bus(4).rob_idx <= target_idx0;
        cdb_bus(4).phys_tag <= std_logic_vector(to_unsigned(72,PHYS_REG_BITS)); cdb_bus(4).fp_flags <= "11111";
        wait until rising_edge(clk); wait for 1 ns;
        assert commit_val0='0' and retired_flags0="00000" report "Reused integer entry accepted FP completion" severity failure;
        cdb_bus <= (others=>CDB_ENTRY_ZERO);
        cdb_bus(0).valid <= '1'; cdb_bus(0).rob_idx <= target_idx0;
        cdb_bus(0).phys_tag <= std_logic_vector(to_unsigned(72,PHYS_REG_BITS));
        wait until rising_edge(clk); cdb_bus <= (others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert commit_val0='1' and retired_flags0="00000" report "Integer commit inherited recycled FP flags" severity failure;
        report "[PASS] tb_talos_rob verification successful.";
        std.env.stop;
    end process;

end architecture sim;
