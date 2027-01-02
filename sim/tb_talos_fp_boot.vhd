library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_fp_boot is end entity;
architecture sim of tb_talos_fp_boot is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal boot_fetch, done : boolean := false;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Physical BRAM image: FS-off and reserved dynamic rounding trap,
    -- integer-to-FP and FP-to-integer conversions, arithmetic, comparison,
    -- two rounding CSR updates, a wrong-path FP destination, raw min/max, sign/move/classification cases.
    constant program : words_t := (
        x"800006B7", x"10068693", x"30569073", x"00000353", x"000022B7", x"3002A073", x"00300093", x"00200113",
        x"D0008053", x"D00100D3", x"00100153", x"101001D3", x"C0010353", x"C00183D3", x"A0009453", x"010004B7",
        x"00148493", x"00205073", x"D004F253", x"C0020553", x"0021D073", x"D004F2D3", x"C00285D3", x"00102673",
        x"00000463", x"00000353", x"0022D073", x"D004F353", x"00205073", x"C0000053", x"001028F3", x"30102973",
        x"05500993", x"30029073", x"0426A027", x"30002A73", x"0406A387", x"30002AF3", x"C0038B53", x"0406A007",
        x"C0000BD3", x"00102C73", x"0506A507", x"0546A587", x"0586A607", x"05C6A687", x"28250753", x"00102CF3",
        x"283597D3", x"28B50853", x"28D608D3", x"28C69953", x"00102D73", x"0010D073", x"E0058DD3", x"20C589D3",
        x"20C59A53", x"20C9AAD3", x"E0099E53", x"F00D8053", x"E0000ED3", x"E0051F53", x"00102FF3", x"0640006F",
        x"34202773", x"341027F3", x"00478813", x"34181073", x"30200073", x"00000013", x"00000013", x"00000013",
        x"00000013", x"00000013", x"00000013", x"00000013", x"00000013", x"00000013", x"00000013", x"00000013",
        x"00000013", x"00000013", x"00000013", x"00000013", x"7FC12345", x"7F800001", x"80000000", x"00000000",
        x"FFF00093", x"D010FBD3", x"C01B8153", x"4F8001B7", x"FFF18193", x"F0018C53", x"C01C0253", x"BF0002B7", x"F0028CD3", x"00105073", x"C01C9353", x"001023F3", x"00215073", x"C01CF453", x"001024F3", x"30102573",
        x"00105073", x"3F8000B7", x"F0008053", x"40400137", x"F00100D3", x"18107153", x"001021F3", x"00105073", x"F0000253", x"184001D3", x"00102273", x"00105073", x"184202D3", x"001022F3", x"00105073", x"00800337", x"F0030353", x"400003B7", x"F00383D3", x"18730453", x"00102473", x"00105073", x"00100393", x"F00383D3", x"1813B453", x"00102473", x"30102573",
        x"00105073", x"400000B7", x"F0008053", x"58007153", x"001021F3", x"00105073", x"580031D3", x"00102273", x"00105073", x"408002B7", x"F0028253", x"580202D3", x"001022F3", x"00105073", x"80000337", x"F0030353", x"58030453", x"00102473", x"BF800337", x"F0030353", x"58030453", x"00102473", x"30102573",
        x"00105073", x"30407443", x"304004C7", x"3040054B", x"304005CF", x"00102573", x"3F8000B7", x"00108093", x"F0008053", x"3F800137", x"FFE10113", x"F00100D3", x"BF8001B7", x"F0018353", x"30100143", x"00102573", x"30102573", x"0000006F");
    constant expected_regs : regnums_t := (1, 13, 13, 14, 15, 16, 5, 1, 2, 32, 33, 34,
        35, 6, 7, 8, 9, 9, 36, 10, 37, 11, 12, 14,
        15, 16, 17, 18, 19, 20, 39, 21, 22, 32, 23, 24,
        42,43,44,45,46,25,47,48,49,50,26,27,51,52,53,28,32,29,30,31,
        1, 55, 2, 3, 3, 56, 4, 5, 57, 6, 7, 8, 9, 10,
        1, 32, 2, 33, 34, 3, 36, 35, 4, 37, 5, 6, 38, 7, 39, 40, 8, 7, 39, 40, 8, 10,
        1, 32, 34, 3, 35, 4, 5, 36, 37, 5, 6, 38, 40, 8, 6, 38, 40, 8, 10,
        40, 41, 42, 43, 10, 1, 1, 32, 2, 2, 33, 3, 38, 34, 10, 10);
    constant expected : words_t := (x"80000000", x"80000000", x"80000100", x"00000002", x"8000000C", x"80000010",
        x"00002000", x"00000003", x"00000002", x"40400000", x"40000000", x"40A00000",
        x"40C00000", x"00000005", x"00000006", x"00000001", x"01000000", x"01000001",
        x"4B800000", x"01000000", x"4B800001", x"01000002", x"00000001", x"00000002",
        x"8000006C", x"80000070", x"00000001", x"40001100", x"00000055", x"00002000", x"40A00000", x"80006000", x"00000005", x"40A00000", x"00000005", x"00000001",
        x"7FC12345", x"7F800001", x"80000000", x"00000000", x"40A00000", x"00000001", x"40C00000",
        x"7FC00000", x"80000000", x"00000000", x"00000011",
        x"7F800001", x"FF800001", x"7F800001", x"7F800001", x"00000100", x"7F800001", x"7F800001", x"00000200", x"00000001",
        x"FFFFFFFF", x"4F800000", x"FFFFFFFF", x"4F800000", x"4F7FFFFF", x"4F7FFFFF", x"FFFFFF00", x"BF000000", x"BF000000", x"00000000", x"00000001", x"00000000", x"00000011", x"40001100",
        x"3F800000", x"3F800000", x"40400000", x"40400000", x"3EAAAAAA", x"00000001", x"00000000", x"7F800000", x"00000008", x"7FC00000", x"00000010", x"00800000", x"00800000", x"40000000", x"40000000", x"00400000", x"00000000", x"00000001", x"00000001", x"00000001", x"00000003", x"40001100",
        x"40000000", x"40000000", x"3FB504F3", x"00000001", x"3FB504F4", x"00000001", x"40800000", x"40800000", x"40000000", x"00000000", x"80000000", x"80000000", x"80000000", x"00000000", x"BF800000", x"BF800000", x"7FC00000", x"00000010", x"40001100",
        x"40E00000", x"41100000", x"C1100000", x"C0E00000", x"00000000", x"3F800000", x"3F800001", x"3F800001", x"3F800000", x"3F7FFFFE", x"3F7FFFFE", x"BF800000", x"BF800000", x"A8800000", x"00000000", x"40001100");
    signal redirects : natural := 0;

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
        assert fabric_s.awready='1' report "Preboot AW timed out" severity failure;
        tick; host_m.awvalid<='0';
        for n in program'range loop
            host_m.wdata<=program(n); host_m.wstrb<="1111"; host_m.wvalid<='1';
            if n=program'high then host_m.wlast<='1'; end if;
            wait for 1 ns;
            for i in 0 to 30 loop exit when fabric_s.wready='1'; tick; end loop;
            assert fabric_s.wready='1' report "Preboot W timed out" severity failure;
            tick; host_m.wvalid<='0'; tick;
        end loop;
        for i in 0 to 30 loop exit when fabric_s.bvalid='1'; tick; end loop;
        assert fabric_s.bvalid='1' and fabric_s.bid=x"A" and fabric_s.bresp=AXI4_RESP_OKAY
            report "Preboot write not acknowledged" severity failure;
        host_m.bready<='1'; tick; host_m<=AXI4_M2S_INIT; tick; core_rst<='1';
        for i in 0 to 3500 loop exit when done; tick; end loop;
        assert done and boot_fetch report "Physical FP program did not retire" severity failure;
        assert redirects=4 report "Expected exactly two traps and two MRET redirects" severity failure;
        report "[PASS] tb_talos_fp_boot physical BRAM scalar FP instructions, precise FS/frm traps, min/max, raw sign/move/classification, unsigned conversion, division, square root, fused arithmetic and flags";
        stop;
    end process;
    process(clk)
        alias redirect is << signal .tb_talos_fp_boot.cpu.trap_redir_val : std_logic >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            if core_m.arvalid='1' and core_s.arready='1' and core_m.araddr=x"80000000" then
                assert core_m.arlen=x"07" severity failure;
                boot_fetch<=true;
            end if;
            if redirect='1' then redirects<=redirects+1; end if;
        end if;
    end process;
    process
        alias commit0 is << signal .tb_talos_fp_boot.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_fp_boot.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_fp_boot.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_fp_boot.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_fp_boot.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_fp_boot.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_fp_boot.cpu.cdb_bus : cdb_bus_t >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch,phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 and n<expected'length then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert dest=expected_regs(n) and written(tag)
                    report "Unexpected physical FP retirement register " & integer'image(dest) &
                           " expected " & integer'image(expected_regs(n)) severity failure;
                assert values(tag)=expected(n)
                    report "Physical FP retirement " & integer'image(dest) & " got " & to_hstring(values(tag)) &
                           " expected " & to_hstring(expected(n)) severity failure;
                report "Physical FP retired " & integer'image(dest) & " = " & to_hstring(values(tag));
                n:=n+1;
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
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
