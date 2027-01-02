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
    signal fp0, fp1, flush : std_logic := '0';
    signal csr_op : std_logic_vector(1 downto 0) := "01";
    signal default_rdata : std_logic_vector(31 downto 0);
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_commit_top generic map(ENABLE_FP_STATE=>true) port map (
        clk=>clk, rst_n=>rst_n, flush=>flush,
        alloc_val0=>alloc, alloc_pc0=>pc0,
        alloc_rd_arch0=>(others=>'0'), alloc_rd_phys0=>(others=>'0'), alloc_old_phys0=>(others=>'0'),
        alloc_has_dest0=>'0', alloc_is_fpu0=>fp0, alloc_is_store0=>'0', alloc_is_branch0=>alloc_branch, alloc_ckpt_id0=>(others=>'0'),
        alloc_val1=>alloc1, alloc_pc1=>pc1, alloc_rd_arch1=>(others=>'0'),
        alloc_rd_phys1=>(others=>'0'), alloc_old_phys1=>(others=>'0'),
        alloc_has_dest1=>'0', alloc_is_fpu1=>fp1, alloc_is_store1=>'0', alloc_is_branch1=>'0', alloc_ckpt_id1=>(others=>'0'),
        rob_has_space1=>open, rob_has_space2=>open, alloc_idx0_out=>alloc_idx, alloc_idx1_out=>alloc_idx1,
        rob_empty=>open, commit_idx0=>open, commit_idx1=>open, cdb_bus=>cdb,
        branch_resolved=>branch_done, branch_rob_idx=>branch_idx, branch_mispred=>'0',
        branch_target_pc=>branch_target, commit_val0=>retire0, commit_rd_arch0=>open,
        commit_rd_phys0=>open, commit_old_phys0=>open, commit_is_store0=>open, commit_is_branch0=>open,
        commit_ckpt_id0=>open, commit_val1=>retire1, commit_rd_arch1=>open, commit_rd_phys1=>open,
        commit_old_phys1=>open, commit_is_store1=>open, commit_is_branch1=>open, commit_ckpt_id1=>open,
        csr_en=>csr_en, csr_addr=>csr_addr, csr_wdata=>csr_wdata, csr_op=>csr_op, csr_rdata=>csr_rdata,
        mret_val=>mret, ext_int=>ext_irq, timer_int=>timer_irq, sw_int=>sw_irq, interrupt_safe=>interrupt_safe,
        trap_redirect_valid=>redirect, trap_redirect_pc=>redirect_pc,
        branch_mispred_valid=>open, branch_mispred_pc=>open, branch_mispred_ckpt=>open);
    -- Independent default bank sees the same software inputs and artificial
    -- retire pulses, but must expose neither writable FS nor floating flags.
    legacy : entity work.talos_csr port map (
        clk=>clk, rst_n=>rst_n, retire0=>retire0, retire1=>retire1,
        retire_fp0=>'1', retire_fp1=>'1', retire_flags0=>"11111", retire_flags1=>"11111",
        csr_en=>csr_en, csr_addr=>csr_addr, csr_wdata=>csr_wdata, csr_op=>csr_op, csr_rdata=>default_rdata,
        trap_in_val=>'0', trap_in_pc=>(others=>'0'), trap_in_cau=>(others=>'0'),
        trap_in_tval=>(others=>'0'), mret_val=>'0', mret_pc=>open,
        ext_int=>'0', timer_int=>'0', sw_int=>'0', trap_vector=>open,
        int_pending=>open, ext_pending=>open, timer_pending=>open, sw_pending=>open);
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
        -- The experimental bank is isolated from the architectural default.
        rst_n<='0'; tick; rst_n<='1'; tick;
        write_csr(CSR_FCSR,x"000000ff"); check_csr(CSR_FCSR,x"00000000","FS Off ignored FP CSR write");
        write_csr(CSR_MSTATUS,x"00003800"); check_csr(CSR_MSTATUS,x"00003800","Initial floating state");
        assert default_rdata=x"00001800" report "Disabled bank accepted FS write" severity failure;
        write_csr(CSR_FCSR,x"ffffffa5"); check_csr(CSR_FCSR,x"000000a5","FCSR masks to eight bits");
        assert default_rdata=x"00000000" report "Disabled bank advertised FCSR" severity failure;
        check_csr(CSR_FFLAGS,x"00000005","FFLAGS alias");
        check_csr(CSR_FRM,x"00000005","FRM alias");
        csr_op<="10"; write_csr(CSR_FFLAGS,x"00000012"); csr_op<="01"; wait for 1 ns;
        check_csr(CSR_FCSR,x"000000b7","FFLAGS set preserves FRM");
        csr_op<="11"; write_csr(CSR_FFLAGS,x"00000001"); csr_op<="01"; wait for 1 ns;
        check_csr(CSR_FCSR,x"000000b6","FFLAGS clear preserves FRM");
        write_csr(CSR_FRM,x"00000002"); check_csr(CSR_FCSR,x"00000056","FRM write retains flags");
        write_csr(CSR_FFLAGS,x"00000000");
        write_csr(CSR_MSTATUS,x"00003800");
        -- Allocate two destinationless FPU results. The younger completes
        -- first but contributes nothing until the older result retires.
        fp0<='1'; fp1<='1'; target:=alloc_idx; target1:=alloc_idx1;
        alloc<='1'; alloc1<='1'; tick; alloc<='0'; alloc1<='0';
        cdb(4).valid<='1'; cdb(4).rob_idx<=target1; cdb(4).fp_flags<="10001";
        tick;
        assert retire0='0' and retire1='0' report "Younger FPU status retired early" severity failure;
        check_csr(CSR_FFLAGS,x"00000000","Speculative flags invisible");
        check_csr(CSR_MSTATUS,x"00003800","Speculative FPU did not dirty FS");
        cdb(4).rob_idx<=target; cdb(4).fp_flags<="00110"; tick; cdb<=(others=>CDB_ENTRY_ZERO);
        assert retire0='1' and retire1='1' report "FPU status fixture failed dual retirement" severity failure;
        tick;
        check_csr(CSR_FCSR,x"00000057","Both retired flags OR into FCSR");
        check_csr(CSR_MSTATUS,x"80007800","Retirement dirties FS and derives SD");
        write_csr(CSR_FFLAGS,x"00000000"); write_csr(CSR_MSTATUS,x"00003800");
        target:=alloc_idx; target1:=alloc_idx1; alloc<='1';alloc1<='1';tick;alloc<='0';alloc1<='0';
        cdb(4).valid<='1';cdb(4).rob_idx<=target1;cdb(4).fp_flags<="11111";tick;cdb<=(others=>CDB_ENTRY_ZERO);
        flush<='1';tick;flush<='0';tick;
        check_csr(CSR_FFLAGS,x"00000000","Recovery discarded unretired flags");
        check_csr(CSR_MSTATUS,x"00003800","Recovery did not dirty FS");
        target:=alloc_idx;alloc<='1';tick;alloc<='0';
        cdb(4).valid<='1';cdb(4).rob_idx<=target;cdb(4).fp_flags<="00000";tick;cdb<=(others=>CDB_ENTRY_ZERO);tick;
        check_csr(CSR_FFLAGS,x"00000000","Exact FPU result changed no flags");
        check_csr(CSR_MSTATUS,x"80007800","Exact FPU retirement still dirties FS");
        check_csr(CSR_MISA,x"40001100","Experimental status bank does not advertise F");
        report "[PASS] tb_talos_irq enabled interrupt priority, cause flag and architectural resume boundaries";
        stop;
    end process;
end architecture;
