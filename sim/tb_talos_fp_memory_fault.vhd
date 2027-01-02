library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_fp_memory_fault is end entity;
architecture sim of tb_talos_fp_memory_fault is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done : boolean := false;
    signal fault_reads, unmapped_reads, redirects : natural := 0;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Actual BRAM program: FS-off, misaligned and unmapped FP
    -- memory operations, with separate precise causes and fault addresses.
    -- The handler preserves the FP state, flags and backing RAM.
    constant program : words_t(0 to 65) := (
       0=>x"0C008693", 1=>x"30569073", 2=>x"10008313", 3=>x"000022B7",
       4=>x"3002A073", 5=>x"02A00113", 6=>x"D00100D3", 7=>x"0010D073",
       8=>x"000062B7", 9=>x"3002B073", 10=>x"00032087", 11=>x"00132227",
       12=>x"00432483", 13=>x"30002573", 14=>x"000022B7", 15=>x"3002A073",
       16=>x"C00085D3", 17=>x"00102673", 18=>x"30029073", 19=>x"00232087",
       20=>x"34302773", 21=>x"300027F3", 22=>x"00132327", 23=>x"34302873",
       24=>x"30002CF3", 25=>x"400003B7", 26=>x"0043A087", 27=>x"34302DF3",
       28=>x"30002E73", 29=>x"0013A427", 30=>x"34302EF3", 31=>x"30002F73",
       32=>x"00432D03", 33=>x"C0008AD3", 34=>x"00102B73", 35=>x"00032107",
       36=>x"C0010BD3", 37=>x"30002C73", 38=>x"0000006F", 48=>x"342028F3",
       49=>x"34102973", 50=>x"00490A13", 51=>x"341A1073", 52=>x"30200073",
       64=>x"40400000", 65=>x"12345678", others=>x"00000013");
    constant expected_regs : regnums_t := (1,13,6,5,2,33,5,17,18,20,17,18,20,9,10,5,11,12,17,18,20,14,15,17,18,20,16,25,7,17,18,20,27,28,17,18,20,29,30,26,21,22,34,23,24);
    constant expected : words_t := (
        x"80000000", x"800000C0", x"80000100", x"00002000", x"0000002A", x"42280000",
        x"00006000", x"00000002", x"80000028", x"8000002C", x"00000002", x"8000002C",
        x"80000030", x"12345678", x"00000000", x"00002000", x"0000002A", x"00000001",
        x"00000004", x"8000004C", x"80000050", x"80000102", x"00002000", x"00000006",
        x"80000058", x"8000005C", x"80000106", x"00002000", x"40000000", x"00000005",
        x"80000068", x"8000006C", x"40000004", x"00002000", x"00000007", x"80000074",
        x"80000078", x"40000008", x"00002000", x"12345678", x"0000002A", x"00000001",
        x"40400000", x"00000003", x"80006000");

begin
    clk <= not clk after 5 ns;
    fabric_m <= core_m when core_rst='1' else host_m;
    core_s <= fabric_s when core_rst='1' else AXI4_S2M_INIT;
    cpu : entity work.talos_core generic map(ENABLE_FP_SUBSET=>true) port map(clk=>clk,rst_n=>core_rst,ext_int=>'0',timer_int=>'0',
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
        assert done report "Physical FP memory exception program did not retire" severity failure;
        assert fault_reads=0 report "FS-off memory accessed BRAM before both traps returned" severity failure;
        assert redirects=12 report "Expected six exceptions and six MRET redirects" severity failure;
        assert unmapped_reads=2 report "Expected two actual unmapped access attempts" severity failure;
        for i in 0 to 10 loop tick; end loop;
        report "[PASS] tb_talos_fp_memory_fault precise FS-off, alignment and access traps, preserved FP register, flags, FS and BRAM";
        stop;
    end process;
    process(clk)
        alias redirect is << signal .tb_talos_fp_memory_fault.cpu.trap_redir_val : std_logic >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            if redirect='1' then redirects<=redirects+1; end if;
            if redirects<4 and core_m.arvalid='1' and core_s.arready='1' and core_m.araddr=x"80000100" then
                fault_reads<=fault_reads+1;
            end if;
            if core_m.arvalid='1' and core_s.arready='1' and core_m.araddr=x"40000000" then
                unmapped_reads<=unmapped_reads+1;
            end if;
            assert core_m.awvalid='0' report "Faulting FP store emitted a write transaction" severity failure;
        end if;
    end process;
    process
        alias commit0 is << signal .tb_talos_fp_memory_fault.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_fp_memory_fault.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_fp_memory_fault.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_fp_memory_fault.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_fp_memory_fault.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_fp_memory_fault.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_fp_memory_fault.cpu.cdb_bus : cdb_bus_t >>;
        alias store0 is << signal .tb_talos_fp_memory_fault.cpu.commit_is_store0 : std_logic >>;
        alias store1 is << signal .tb_talos_fp_memory_fault.cpu.commit_is_store1 : std_logic >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
            variable observed : std_logic_vector(31 downto 0);
        begin
            if valid='1' and unsigned(arch)/=0 then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert n<expected'length report "Unexpected write after FP memory exception program" severity failure;
                assert dest=expected_regs(n) and written(tag)
                    report "Unexpected physical FP memory retirement register " & integer'image(dest) & " expected x" & integer'image(expected_regs(n)) severity failure;
                observed := values(tag);
                -- Check FS and SD independently of MPP/MPIE changed by MRET.
                if dest=10 or dest=15 or dest=25 or dest=24 or dest=28 or dest=30 then
                    observed := observed and x"80006000";
                end if;
                assert observed=expected(n)
                    report "Physical FP memory retirement register " & integer'image(dest) & " got " & to_hstring(observed) & " expected " & to_hstring(expected(n)) severity failure;
                report "Physical FP memory retired " & integer'image(dest) & " = " & to_hstring(values(tag));
                n:=n+1;
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
            assert not ((commit0='1' and store0='1') or (commit1='1' and store1='1'))
                report "Faulting store retired as a committed store" severity failure;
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
