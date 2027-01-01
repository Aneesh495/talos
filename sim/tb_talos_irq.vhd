library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_rv32_pkg.all;

entity tb_talos_irq is end entity;
architecture sim of tb_talos_irq is
    signal clk : std_logic := '0';
    signal rst_n, csr_en, mret, ext_irq, sw_irq, timer_irq, alloc, alloc1 : std_logic := '0';
    signal branch_done, alloc_branch : std_logic := '0';
    signal pc0 : std_logic_vector(31 downto 0) := x"80000040";
    signal pc1 : std_logic_vector(31 downto 0) := x"80000044";
    signal branch_target : std_logic_vector(31 downto 0) := (others=>'0');
    signal branch_idx : std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others=>'0');
    signal csr_addr : std_logic_vector(11 downto 0) := (others=>'0');
    signal csr_wdata, csr_rdata, redirect_pc : std_logic_vector(31 downto 0);
    signal redirect, retire0, retire1 : std_logic;
    signal interrupt_safe : std_logic := '1';
    signal alloc_idx, alloc_idx1 : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal cdb : cdb_bus_t := (others=>CDB_ENTRY_ZERO);
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_commit_top port map (
        clk=>clk, rst_n=>rst_n, flush=>'0',
        alloc_val0=>alloc, alloc_pc0=>pc0,
        alloc_rd_arch0=>(others=>'0'), alloc_rd_phys0=>(others=>'0'), alloc_old_phys0=>(others=>'0'),
        alloc_has_dest0=>'0', alloc_is_store0=>'0', alloc_is_branch0=>alloc_branch, alloc_ckpt_id0=>(others=>'0'),
        alloc_val1=>alloc1, alloc_pc1=>pc1, alloc_rd_arch1=>(others=>'0'),
        alloc_rd_phys1=>(others=>'0'), alloc_old_phys1=>(others=>'0'),
        alloc_has_dest1=>'0', alloc_is_store1=>'0', alloc_is_branch1=>'0', alloc_ckpt_id1=>(others=>'0'),
        rob_has_space1=>open, rob_has_space2=>open, alloc_idx0_out=>alloc_idx, alloc_idx1_out=>alloc_idx1,
        rob_empty=>open, commit_idx0=>open, commit_idx1=>open, cdb_bus=>cdb,
        branch_resolved=>branch_done, branch_rob_idx=>branch_idx, branch_mispred=>'0',
        branch_target_pc=>branch_target, commit_val0=>retire0, commit_rd_arch0=>open,
        commit_rd_phys0=>open, commit_old_phys0=>open, commit_is_store0=>open, commit_is_branch0=>open,
        commit_ckpt_id0=>open, commit_val1=>retire1, commit_rd_arch1=>open, commit_rd_phys1=>open,
        commit_old_phys1=>open, commit_is_store1=>open, commit_is_branch1=>open, commit_ckpt_id1=>open,
        csr_en=>csr_en, csr_addr=>csr_addr, csr_wdata=>csr_wdata, csr_op=>"01", csr_rdata=>csr_rdata,
        mret_val=>mret, ext_int=>ext_irq, timer_int=>timer_irq, sw_int=>sw_irq, interrupt_safe=>interrupt_safe,
        trap_redirect_valid=>redirect, trap_redirect_pc=>redirect_pc,
        branch_mispred_valid=>open, branch_mispred_pc=>open, branch_mispred_ckpt=>open);
    process
        procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end procedure;
        procedure write_csr(addr : std_logic_vector(11 downto 0); value : std_logic_vector(31 downto 0)) is
        begin
            csr_addr<=addr; csr_wdata<=value; csr_en<='1'; tick; csr_en<='0'; wait for 1 ns;
        end procedure;
        procedure check_csr(addr : std_logic_vector(11 downto 0); value : std_logic_vector(31 downto 0); label_text : string) is
        begin
            csr_addr<=addr; wait for 1 ns;
            assert csr_rdata=value report label_text & " got " & to_hstring(csr_rdata) & " expected " & to_hstring(value) severity failure;
        end procedure;
        procedure take_irq(mask : std_logic_vector(31 downto 0); e,s,t : std_logic; cause : std_logic_vector(31 downto 0)) is
        begin
            write_csr(CSR_MIE,mask);
            write_csr(CSR_MSTATUS,x"00001808");
            ext_irq<=e; sw_irq<=s; timer_irq<=t; wait for 1 ns;
            assert redirect='1' and redirect_pc=x"80000080" report "Qualified interrupt did not redirect" severity failure;
            tick;
            assert redirect='0' report "MIE not cleared on interrupt entry" severity failure;
            check_csr(CSR_MCAUSE,cause,"Interrupt cause and interrupt flag");
            check_csr(CSR_MTVAL,x"00000000","Interrupt tval");
            check_csr(CSR_MSTATUS,x"00001880","Interrupt entry MIE/MPIE");
            ext_irq<='0'; sw_irq<='0'; timer_irq<='0'; tick;
            mret<='1'; tick; mret<='0'; wait for 1 ns;
            check_csr(CSR_MSTATUS,x"00001888","MRET restores MIE");
        end procedure;
        variable target, target1 : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    begin
        tick; rst_n<='1'; tick;
        write_csr(CSR_MTVEC,x"80000080");
        write_csr(CSR_MIE,x"00000080");
        write_csr(CSR_MSTATUS,x"00001808");
        ext_irq<='1'; tick;
        assert redirect='0' report "Disabled external interrupt caused a trap" severity failure;
        check_csr(CSR_MIP,x"00000800","Raw pending external bit remains visible");
        ext_irq<='0'; tick;
        -- A disabled external line must not steal the enabled timer's cause.
        take_irq(x"00000080",'1','0','1',x"80000007");
        -- Enabled software outranks timer even when a disabled external line is asserted.
        take_irq(x"00000088",'1','1','1',x"80000003");
        -- With all three enabled, external has the specified priority.
        take_irq(x"00000888",'1','1','1',x"8000000B");
        -- A genuine ROB synchronous ECALL remains non-interrupt, same low cause as MEI.
        target:=alloc_idx; alloc<='1'; tick; alloc<='0';
        cdb(0).valid<='1'; cdb(0).rob_idx<=target; cdb(0).exception<='1'; cdb(0).exc_cause<=CAUSE_ECALL_M_MODE;
        tick; cdb<=(others=>CDB_ENTRY_ZERO);
        assert redirect='1' and redirect_pc=x"80000080" report "ROB ECALL did not redirect" severity failure;
        assert retire0='0' and retire1='0' report "Faulting instruction retired" severity failure;
        tick;
        check_csr(CSR_MCAUSE,x"0000000B","Synchronous ECALL cause");
        check_csr(CSR_MEPC,x"80000040","Synchronous ECALL PC");
        -- Reset independently to exercise the architectural resume boundary
        -- with no allocated instruction, then actual dual retirement and a
        -- resolved taken branch. Direct CSR writes only arm the fixture.
        rst_n<='0'; tick; rst_n<='1'; tick;
        write_csr(CSR_MTVEC,x"80000080");
        take_irq(x"00000080",'0','0','1',x"80000007");
        check_csr(CSR_MEPC,x"00001000","Interrupt before first retirement resumes at reset vector");

        pc0<=x"800000A0"; pc1<=x"800000A4"; wait for 1 ns;
        target:=alloc_idx; target1:=alloc_idx1;
        alloc<='1'; alloc1<='1'; tick; alloc<='0'; alloc1<='0';
        cdb(0).valid<='1'; cdb(0).rob_idx<=target;
        cdb(1).valid<='1'; cdb(1).rob_idx<=target1;
        tick; cdb<=(others=>CDB_ENTRY_ZERO);
        assert retire0='1' and retire1='1' report "Two known sequential instructions did not retire" severity failure;
        take_irq(x"00000080",'0','0','1',x"80000007");
        check_csr(CSR_MEPC,x"800000A8","Interrupt after dual retirement resumes at last PC plus four");

        pc0<=x"800000A8"; alloc_branch<='1'; wait for 1 ns;
        target:=alloc_idx; alloc<='1'; tick; alloc<='0'; alloc_branch<='0';
        branch_idx<=target; branch_target<=x"800000C0"; branch_done<='1';
        tick; branch_done<='0';
        assert retire0='1' report "Known resolved branch did not retire" severity failure;
        take_irq(x"00000080",'0','0','1',x"80000007");
        check_csr(CSR_MEPC,x"800000C0","Interrupt after taken branch resumes at resolved target");
        take_irq(x"00000080",'0','0','1',x"80000007");
        check_csr(CSR_MEPC,x"800000C0","MRET restores the architectural next PC before another interrupt");
        -- Eligibility can remain pending while a serialized side effect
        -- owns the architectural boundary; no interrupt redirect may escape.
        interrupt_safe<='0'; timer_irq<='1'; tick;
        assert redirect='0' report "Interrupt escaped an unsafe retirement boundary" severity failure;
        interrupt_safe<='1'; wait for 1 ns;
        assert redirect='1' report "Pending interrupt lost when boundary became safe" severity failure;
        tick; timer_irq<='0'; wait for 1 ns;
        check_csr(CSR_MEPC,x"800000C0","Deferred interrupt retained next PC");
        report "[PASS] tb_talos_irq enabled interrupt priority, cause flag and architectural resume boundaries";
        stop;
    end process;
end architecture;
