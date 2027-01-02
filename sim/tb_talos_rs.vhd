-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Testbench: Distributed Reservation Stations (Tag Matching and CDB Wakeup)
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;
use work.talos_fpu_pkg.all;

entity tb_talos_rs is
end entity tb_talos_rs;

architecture sim of tb_talos_rs is

    constant CLK_PERIOD : time := 10 ns;

    signal clk        : std_logic := '0';
    signal rst_n      : std_logic := '0';
    signal flush      : std_logic := '0';

    signal push_val0  : std_logic := '0';
    signal push_pkt0  : rename_pkt_t := RENAME_PKT_ZERO;
    signal push_val1  : std_logic := '0';
    signal push_pkt1  : rename_pkt_t := RENAME_PKT_ZERO;
    signal rs_ready   : std_logic;

    signal cdb_bus    : cdb_bus_t := (others => CDB_ENTRY_ZERO);

    signal issue_val0 : std_logic;
    signal issue_pkt0 : rename_pkt_t;
    signal issue_val1 : std_logic;
    signal issue_pkt1 : rename_pkt_t;
    signal fp_push, fp_ready, fp_issue, fp_result : std_logic := '0';
    signal fp_pkt, fp_issued : rename_pkt_t := RENAME_PKT_ZERO;
    signal fp_cdb : cdb_bus_t := (others=>CDB_ENTRY_ZERO);
    signal fp_data : std_logic_vector(31 downto 0);
    signal fp_flags : std_logic_vector(4 downto 0);
    signal fp_rob : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal fp_tag : std_logic_vector(PHYS_REG_BITS-1 downto 0);

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.talos_rs_alu
        port map (
            clk        => clk,
            rst_n      => rst_n,
            flush      => flush,
            push_val0  => push_val0,
            push_pkt0  => push_pkt0,
            push_val1  => push_val1,
            push_pkt1  => push_pkt1,
            rs_ready   => rs_ready,
            cdb_bus    => cdb_bus,
            issue_val0 => issue_val0,
            issue_pkt0 => issue_pkt0,
            issue_val1 => issue_val1,
            issue_pkt1 => issue_pkt1
        );

    floating_rs : entity work.talos_rs_fpu port map (
        clk=>clk,rst_n=>rst_n,flush=>flush,push_val=>fp_push,push_pkt=>fp_pkt,
        rs_ready=>fp_ready,cdb_bus=>fp_cdb,issue_val=>fp_issue,issue_pkt=>fp_issued);
    floating_unit : entity work.talos_fpu_top port map (
        clk=>clk,rst_n=>rst_n,flush=>flush,req_val=>fp_issue,fpu_op=>fp_issued.fpu_op,
        src1=>x"3fc00000",src2=>x"40000000",src3=>x"40800000",rm=>fp_issued.fp_rm,
        rob_idx_in=>fp_issued.rob_idx,rd_phys_in=>fp_issued.rd_phys,
        resp_val=>fp_result,resp_data=>fp_data,resp_flags=>fp_flags,
        rob_idx_out=>fp_rob,rd_phys_out=>fp_tag);
    process
    begin
        report "[TEST] Starting tb_talos_rs verification...";

        rst_n <= '0';
        wait for 20 ns;
        rst_n <= '1';
        wait until rising_edge(clk);

        assert rs_ready = '1' report "RS should be ready after reset" severity failure;

        -- 1. Push an instruction dependent on physical tag p45 (rs1_ready = '0')
        push_val0 <= '1';
        push_pkt0.valid     <= '1';
        push_pkt0.pc        <= x"80000020";
        push_pkt0.alu_op    <= ALU_ADD;
        push_pkt0.rs1_phys  <= "0101101"; -- tag 45
        push_pkt0.rs1_ready <= '0';      -- pending producer!
        push_pkt0.rs2_phys  <= "0000000"; -- zero
        push_pkt0.rs2_ready <= '1';
        push_pkt0.rd_phys   <= "0110000"; -- tag 48
        push_pkt0.has_dest  <= '1';
        wait until rising_edge(clk);
        push_val0 <= '0';
        push_pkt0 <= RENAME_PKT_ZERO;

        -- Wait 1 cycle: instruction is queued in RS but NOT ready to issue
        wait until rising_edge(clk);
        assert issue_val0 = '0' and issue_val1 = '0'
            report "Instruction should not issue while operand is pending" severity failure;

        -- 2. Broadcast tag p45 on CDB (Producer completes execution)
        cdb_bus(0).valid    <= '1';
        cdb_bus(0).phys_tag <= "0101101"; -- matches tag 45
        cdb_bus(0).value    <= x"0000002A"; -- result 42
        wait until rising_edge(clk);
        cdb_bus <= (others => CDB_ENTRY_ZERO);

        -- 3. Now operands are satisfied: instruction should wake up and issue!
        wait for 1 ns;
        assert issue_val0 = '1' report "Instruction failed to wake up and issue" severity failure;
        assert issue_pkt0.rd_phys = "0110000" report "Issued packet rd tag mismatch" severity failure;

        wait until rising_edge(clk);
        wait for 1 ns;
        assert issue_val0 = '0' report "RS slot should be cleared after issue" severity failure;

        -- Two native conversion requests share the same 1.5 source but
        -- carry different resolved modes. The older one waits on p76;
        -- the younger RTZ must issue first and produce one, not two.
        fp_pkt <= RENAME_PKT_ZERO;
        fp_pkt.valid <= '1'; fp_pkt.fpu_op <= FPU_CVT_W_S; fp_pkt.fp_rm <= RM_RUP;
        fp_pkt.rs1_phys <= std_logic_vector(to_unsigned(76,PHYS_REG_BITS));
        fp_pkt.rs1_ready <= '0'; fp_pkt.rs2_ready <= '1'; fp_pkt.rs3_ready <= '1';
        fp_pkt.rob_idx <= std_logic_vector(to_unsigned(8,ROB_INDEX_BITS));
        fp_pkt.rd_phys <= std_logic_vector(to_unsigned(72,PHYS_REG_BITS));
        fp_push <= '1'; wait until rising_edge(clk); wait for 1 ns; fp_push <= '0';
        assert fp_issue='0' report "Blocked FPU request issued before operand readiness" severity failure;
        fp_pkt.fp_rm <= RM_RTZ; fp_pkt.rs1_ready <= '1';
        fp_pkt.rob_idx <= std_logic_vector(to_unsigned(9,ROB_INDEX_BITS));
        fp_pkt.rd_phys <= std_logic_vector(to_unsigned(73,PHYS_REG_BITS));
        fp_push <= '1'; wait until rising_edge(clk); wait for 1 ns; fp_push <= '0';
        assert fp_issue='1' and fp_issued.fp_rm=RM_RTZ and unsigned(fp_issued.rd_phys)=73
            report "Younger conversion mode or destination changed in reservation station" severity failure;
        fp_cdb(0).valid<='1'; fp_cdb(0).phys_tag<=std_logic_vector(to_unsigned(76,PHYS_REG_BITS));
        wait until rising_edge(clk); fp_cdb <= (others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert fp_result='1' and fp_data=x"00000001" and fp_flags="00001" and
               unsigned(fp_rob)=9 and unsigned(fp_tag)=73
            report "RTZ result took another request's rounding mode" severity failure;
        assert fp_issue='1' and fp_issued.fp_rm=RM_RUP and unsigned(fp_issued.rd_phys)=72
            report "Woken FPU request lost its captured rounding mode" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert fp_result='1' and fp_data=x"00000002" and fp_flags="00001" and
               unsigned(fp_rob)=8 and unsigned(fp_tag)=72
            report "RUP result not tied to original execution identity" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert fp_result='0' and fp_issue='0' report "FPU reservation station replayed a retired request" severity failure;
        -- A queued, blocked third request is killed with its mode on flush.
        fp_pkt.fp_rm<=RM_RDN; fp_pkt.rs1_ready<='0'; fp_push<='1';
        wait until rising_edge(clk); fp_push<='0'; wait for 1 ns;
        flush<='1'; fp_cdb(0).valid<='1'; fp_cdb(0).phys_tag<=std_logic_vector(to_unsigned(76,PHYS_REG_BITS));
        wait until rising_edge(clk); fp_cdb<=(others=>CDB_ENTRY_ZERO); wait for 1 ns; flush<='0';
        wait until rising_edge(clk); wait for 1 ns;
        assert fp_result='0' and fp_issue='0' report "Flushed FPU mode resurfaced" severity failure;
        -- Third source must participate in the same exact CDB tag contract
        -- as sources one and two, independently of destination and rm.
        fp_pkt <= RENAME_PKT_ZERO;
        fp_pkt.valid <= '1'; fp_pkt.fpu_op <= FPU_FMADD; fp_pkt.fp_rm <= RM_RNE;
        fp_pkt.rs1_phys <= std_logic_vector(to_unsigned(65,PHYS_REG_BITS));
        fp_pkt.rs2_phys <= std_logic_vector(to_unsigned(66,PHYS_REG_BITS));
        fp_pkt.rs3_phys <= std_logic_vector(to_unsigned(117,PHYS_REG_BITS));
        fp_pkt.rs1_ready <= '1'; fp_pkt.rs2_ready <= '1'; fp_pkt.rs3_ready <= '0';
        fp_pkt.rob_idx <= std_logic_vector(to_unsigned(12,ROB_INDEX_BITS));
        fp_pkt.rd_phys <= std_logic_vector(to_unsigned(118,PHYS_REG_BITS));
        fp_push <= '1'; wait until rising_edge(clk); fp_push <= '0'; wait for 1 ns;
        assert fp_issue='0' report "Fused issue ignored blocked third source" severity failure;
        fp_cdb(0).valid <= '1'; fp_cdb(0).phys_tag <= std_logic_vector(to_unsigned(116,PHYS_REG_BITS));
        wait until rising_edge(clk); fp_cdb <= (others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert fp_issue='0' report "Unrelated CDB tag woke third source" severity failure;
        fp_cdb(5).valid <= '1'; fp_cdb(5).phys_tag <= std_logic_vector(to_unsigned(117,PHYS_REG_BITS));
        wait until rising_edge(clk); fp_cdb <= (others=>CDB_ENTRY_ZERO); wait for 1 ns;
        assert fp_issue='1' and unsigned(fp_issued.rs3_phys)=117 and fp_issued.fp_rm=RM_RNE
            report "Third source did not wake with correct original identity" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert fp_result='1' and fp_data=x"40E00000" and fp_flags="00000" and
               unsigned(fp_tag)=118 and unsigned(fp_rob)=12
            report "Fused result lost source, tag or flags after wakeup" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert fp_issue='0' and fp_result='0' report "Fused result issued twice" severity failure;
        fp_push <= '1'; wait until rising_edge(clk); fp_push <= '0'; wait for 1 ns;
        assert fp_issue='0' severity failure;
        flush <= '1'; fp_cdb(5).valid <= '1';
        fp_cdb(5).phys_tag <= std_logic_vector(to_unsigned(117,PHYS_REG_BITS));
        wait until rising_edge(clk); fp_cdb <= (others=>CDB_ENTRY_ZERO); wait for 1 ns;
        flush <= '0'; wait until rising_edge(clk); wait for 1 ns;
        assert fp_issue='0' and fp_result='0' report "Flushed third-source request resurfaced" severity failure;
        report "[PASS] tb_talos_rs verification successful.";
        std.env.stop;
    end process;

end architecture sim;
