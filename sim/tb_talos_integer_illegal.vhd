library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_integer_illegal is end entity;
architecture sim of tb_talos_integer_illegal is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done : boolean := false;
    signal illegal_faults, retired_traps : natural := 0;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Reserved load/store/branch, zero word, and illegal integer ALU/JALR:
    -- each traps before any unintended data access or architectural write.
    constant program : words_t(0 to 37) := (
       0=>x"08008693",
       1=>x"30569073",
       2=>x"02A00293",
       3=>x"0100B283",
       4=>x"00128413",
       5=>x"0050B823",
       6=>x"00228413",
       7=>x"00002463",
       8=>x"00328413",
       9=>x"00000000",
       10=>x"00428413",
       11=>x"02101293",
       12=>x"00528413",
       13=>x"040002B3",
       14=>x"00628413",
       15=>x"02105293",
       16=>x"00728413",
       17=>x"060092E7",
       18=>x"00828413",
       19=>x"00129493",
       20=>x"0014D513",
       21=>x"405485B3",
       22=>x"06008313",
       23=>x"000303E7",
       24=>x"00928613",
       25=>x"002082D3", -- FADD.S f5,f1,f2 must not alias x5
       26=>x"0000A287", -- FLW f5,0(x1)
       27=>x"0050A227", -- FSW f5,4(x1)
       28=>x"00A28613", -- x12 = x5 + 10, proves x5 preserved
       29=>x"0000006F",
       32=>x"342028F3",
       33=>x"34102973",
       34=>x"343029F3",
       35=>x"00490A13",
       36=>x"341A1073",
       37=>x"30200073",
       others=>x"00000013");
    constant expected_regs : regnums_t := (1,13,5,17,18,19,20,8,17,18,19,20,8,17,18,19,20,8,17,18,19,20,8,17,18,19,20,8,17,18,19,20,8,17,18,19,20,8,17,18,19,20,8,9,10,11,6,7,12,17,18,19,20,17,18,19,20,17,18,19,20,12);
    constant expected : words_t := (
       x"80000000",
       x"80000080",
       x"0000002A",
       x"00000002",
       x"8000000C",
       x"00000000",
       x"80000010",
       x"0000002B",
       x"00000002",
       x"80000014",
       x"00000000",
       x"80000018",
       x"0000002C",
       x"00000002",
       x"8000001C",
       x"00000000",
       x"80000020",
       x"0000002D",
       x"00000002",
       x"80000024",
       x"00000000",
       x"80000028",
       x"0000002E",
       x"00000002",
       x"8000002C",
       x"00000000",
       x"80000030",
       x"0000002F",
       x"00000002",
       x"80000034",
       x"00000000",
       x"80000038",
       x"00000030",
       x"00000002",
       x"8000003C",
       x"00000000",
       x"80000040",
       x"00000031",
       x"00000002",
       x"80000044",
       x"00000000",
       x"80000048",
       x"00000032",
       x"00000054",
       x"0000002A",
       x"0000002A",
       x"80000060",
       x"80000060",
       x"00000033",
       x"00000002",x"80000064",x"00000000",x"80000068",
       x"00000002",x"80000068",x"00000000",x"8000006C",
       x"00000002",x"8000006C",x"00000000",x"80000070",
       x"00000034");
begin
    clk <= not clk after 5 ns;
    fabric_m <= core_m when core_rst='1' else host_m;
    core_s <= fabric_s when core_rst='1' else AXI4_S2M_INIT;
    cpu : entity work.talos_core port map(clk=>clk,rst_n=>core_rst,ext_int=>'0',timer_int=>'0',
        sw_int=>'0',m_axi_m2s=>core_m,m_axi_s2m=>core_s);
    fabric : entity work.talos_axi4_xbar port map(clk=>clk,rst_n=>rst_n,s_axi_m2s=>fabric_m,s_axi_s2m=>fabric_s,
        ram_m2s=>ram_m,ram_s2m=>ram_s,rom_m2s=>rom_m,rom_s2m=>rom_s,
        uart_m2s=>uart_m,uart_s2m=>AXIL_S2M_INIT,timer_m2s=>timer_m,timer_s2m=>AXIL_S2M_INIT);
    rom : entity work.talos_boot_rom port map(clk=>clk,rst_n=>rst_n,s_axil=>rom_m,s_axil_o=>rom_s);
    bram : entity work.talos_bram_ctrl port map(clk=>clk,rst_n=>rst_n,s_axi_m2s=>ram_m,s_axi_s2m=>ram_s);
    process
        procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end procedure;
    begin
        tick; rst_n<='1'; tick;
        host_m.awaddr<=x"80000000"; host_m.awid<=x"A"; host_m.awlen<=std_logic_vector(to_unsigned(program'length-1,8)); host_m.awvalid<='1'; wait for 1 ns;
        for i in 0 to 30 loop exit when fabric_s.awready='1'; tick; end loop;
        assert fabric_s.awready='1' severity failure;
        tick; host_m.awvalid<='0';
        for n in program'range loop
            host_m.wdata<=program(n); host_m.wstrb<="1111"; host_m.wvalid<='1';
            if n=program'high then host_m.wlast<='1'; end if;
            wait for 1 ns;
            for i in 0 to 30 loop exit when fabric_s.wready='1'; tick; end loop;
            assert fabric_s.wready='1' severity failure;
            tick; host_m.wvalid<='0'; tick;
        end loop;
        for i in 0 to 30 loop exit when fabric_s.bvalid='1'; tick; end loop;
        assert fabric_s.bvalid='1' and fabric_s.bid=x"A" and fabric_s.bresp=AXI4_RESP_OKAY severity failure;
        host_m.bready<='1'; tick; host_m<=AXI4_M2S_INIT; tick; core_rst<='1';
        for i in 0 to 3200 loop exit when done; tick; end loop;
        assert done report "Physical core did not retire illegal-encoding handlers and resumed control flow" severity failure;
        assert retired_traps=11 report "Expected exactly eleven architectural illegal-instruction traps" severity failure;
        assert illegal_faults>=11 report "Missing illegal-encoding exception receipts" severity failure;
        report "Physical illegal receipts=" & integer'image(illegal_faults) &
            " retired traps=" & integer'image(retired_traps);
        for i in 0 to 10 loop tick; end loop;
        report "[PASS] tb_talos_integer_illegal eleven precise reserved/unsupported encodings, preserved destination and legal controls";
        stop;
    end process;
    process
        alias recovered is << signal .tb_talos_integer_illegal.cpu.br_mispred_val : std_logic >>;
        alias target is << signal .tb_talos_integer_illegal.cpu.br_mispred_pc : std_logic_vector(31 downto 0) >>;
        alias trap_redirect is << signal .tb_talos_integer_illegal.cpu.trap_redir_val : std_logic >>;
        alias trap_target is << signal .tb_talos_integer_illegal.cpu.trap_redir_pc : std_logic_vector(31 downto 0) >>;
        alias memory_issue is << signal .tb_talos_integer_illegal.cpu.rs_mem_iss_val : std_logic >>;
        alias fpu_issue is << signal .tb_talos_integer_illegal.cpu.rs_fpu_iss_val : std_logic >>;
        alias resolved is << signal .tb_talos_integer_illegal.cpu.br_resolved : std_logic >>;
        alias branch_packet is << signal .tb_talos_integer_illegal.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
            assert not (recovered='1' and target(1 downto 0)/="00")
                report "Misaligned instruction target escaped into branch recovery" severity failure;
            assert fpu_issue='0' report "Unsupported FP encoding reached FPU issue" severity failure;
            assert core_m.awvalid='0' and memory_issue='0'
                report "Reserved memory encoding entered the data path" severity failure;
            assert not (resolved='1' and (branch_packet.pc=x"80000044" or branch_packet.pc=x"8000001C"))
                report "Reserved branch/JALR reached branch resolution" severity failure;
            if trap_redirect='1' and trap_target=x"80000080" then
                retired_traps<=retired_traps+1;
            end if;
        end if;
    end process;
    process
        alias commit0 is << signal .tb_talos_integer_illegal.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_integer_illegal.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_integer_illegal.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_integer_illegal.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_integer_illegal.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_integer_illegal.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_integer_illegal.cpu.cdb_bus : cdb_bus_t >>;
        alias store0 is << signal .tb_talos_integer_illegal.cpu.commit_is_store0 : std_logic >>;
        alias store1 is << signal .tb_talos_integer_illegal.cpu.commit_is_store1 : std_logic >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert n<expected'length report "Unexpected write after illegal-encoding program" severity failure;
                assert dest=expected_regs(n) and written(tag)
                    report "Unexpected illegal-encoding retirement x" & integer'image(dest) & " expected x" & integer'image(expected_regs(n)) severity failure;
                assert values(tag)=expected(n)
                    report "Illegal-encoding retirement x" & integer'image(dest) & " got " & to_hstring(values(tag)) & " expected " & to_hstring(expected(n)) severity failure;
                report "Illegal-encoding retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
                n:=n+1;
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
            assert not ((commit0='1' and store0='1') or (commit1='1' and store1='1'))
                report "Control-flow fixture retired a store" severity failure;
            if broadcasts(0).valid='1' and broadcasts(0).exception='1' and broadcasts(0).exc_cause="00010" then
                assert unsigned(broadcasts(0).phys_tag)=0
                    report "Illegal encoding broadcast a destination" severity failure;
                illegal_faults<=illegal_faults+1;
            end if;
            for channel in broadcasts'range loop
                if broadcasts(channel).valid='1' and unsigned(broadcasts(channel).phys_tag)/=0 then
                    values(to_integer(unsigned(broadcasts(channel).phys_tag))):=broadcasts(channel).value;
                    written(to_integer(unsigned(broadcasts(channel).phys_tag))):=true;
                end if;
            end loop;
            check(commit0,arch0,phys0); check(commit1,arch1,phys1);
            if n=expected'length then done<=true; end if;
        end if;
    end process;
end architecture;
