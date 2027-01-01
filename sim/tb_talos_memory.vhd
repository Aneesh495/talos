library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_memory is end entity;
architecture sim of tb_talos_memory is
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
    constant program : words_t := (x"10008113", x"05000193", x"00518213", x"004100A3",
        x"00012283", x"80001337", x"90032383", x"0003A403",
        x"00042483", x"0004A503", x"00052583", x"0005A603",
        x"00062683", x"00000013", x"00000013", x"00000013");
    constant initial_line : words_t := (x"11223344", x"A1A2A3A4", x"B1B2B3B4", x"C1C2C3C4",
        x"D1D2D3D4", x"E1E2E3E4", x"F1F2F3F4", x"01020304");
    constant written_line : words_t := (x"11225544", x"A1A2A3A4", x"B1B2B3B4", x"C1C2C3C4",
        x"D1D2D3D4", x"E1E2E3E4", x"F1F2F3F4", x"01020304");
    constant expected : words_t := (x"80000000",x"80000100",x"00000050",x"00000055",
        x"11225544",x"80001000",x"80001100",x"80001900",x"80002100",x"80002900",
        x"80003100",x"80000100",x"11225544");
    signal writeback_done : boolean := false;
    signal line_reads : natural := 0;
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
        procedure preload(addr : std_logic_vector(31 downto 0); words : words_t) is
        begin
            host_m.awaddr<=addr; host_m.awid<=x"A";
            host_m.awlen<=std_logic_vector(to_unsigned(words'length-1,8));
            host_m.awvalid<='1'; wait for 1 ns;
            for k in 0 to 30 loop exit when fabric_s.awready='1'; tick; end loop;
            assert fabric_s.awready='1' report "Preboot AW timed out" severity failure;
            tick; host_m.awvalid<='0';
            for n in words'range loop
                host_m.wdata<=words(n); host_m.wstrb<="1111"; host_m.wvalid<='1';
                if n=words'high then host_m.wlast<='1'; else host_m.wlast<='0'; end if;
                wait for 1 ns;
                for k in 0 to 30 loop exit when fabric_s.wready='1'; tick; end loop;
                assert fabric_s.wready='1' report "Preboot W timed out" severity failure;
                tick; host_m.wvalid<='0'; tick;
            end loop;
            for k in 0 to 30 loop exit when fabric_s.bvalid='1'; tick; end loop;
            assert fabric_s.bvalid='1' and fabric_s.bid=x"A" and fabric_s.bresp=AXI4_RESP_OKAY
                report "Preboot write not acknowledged" severity failure;
            host_m.bready<='1'; tick; host_m<=AXI4_M2S_INIT; tick;
        end procedure;
    begin
        tick; rst_n<='1'; tick;
        preload(x"80000000",program);
        preload(x"80000100",initial_line);
        -- All six addresses share the four-way data-cache set. Every next
        -- address depends on the previous physical load, so the refill order
        -- is a real execution dependency, not a testbench scheduling trick.
        preload(x"80000900",words_t'(0=>x"80001100"));
        preload(x"80001100",words_t'(0=>x"80001900"));
        preload(x"80001900",words_t'(0=>x"80002100"));
        preload(x"80002100",words_t'(0=>x"80002900"));
        preload(x"80002900",words_t'(0=>x"80003100"));
        preload(x"80003100",words_t'(0=>x"80000100"));
        core_rst<='1';
        for k in 0 to 2400 loop exit when done; tick; end loop;
        assert done report "Physical memory program did not retire all writes" severity failure;
        assert writeback_done and line_reads=2
            report "Missing physical dirty writeback or subsequent reload" severity failure;
        report "[PASS] tb_talos_memory real BRAM cold byte store, eight-beat dirty eviction and reload";
        stop;
    end process;

    process(clk)
        variable beats : natural := 0;
        variable owner : boolean := false;
    begin
        if rising_edge(clk) and core_rst='1' then
            if ram_m.awvalid='1' and ram_s.awready='1' then
                assert not owner and not writeback_done report "Unexpected second physical writeback" severity failure;
                assert ram_m.awaddr=x"80000100" and ram_m.awlen=x"07"
                    report "Dirty victim AW address or length mismatch" severity failure;
                owner:=true; beats:=0;
                report "Physical dirty AW " & to_hstring(ram_m.awaddr);
            end if;
            if ram_m.wvalid='1' and ram_s.wready='1' then
                assert owner and beats<8 report "Invalid physical writeback beat" severity failure;
                assert ram_m.wdata=written_line(beats) and ram_m.wstrb="1111"
                    report "Dirty victim data mismatch at beat " & integer'image(beats) &
                        " got " & to_hstring(ram_m.wdata) severity failure;
                if beats=7 then
                    assert ram_m.wlast='1' severity failure;
                else
                    assert ram_m.wlast='0' severity failure;
                end if;
                beats:=beats+1;
            end if;
            if ram_s.bvalid='1' and ram_m.bready='1' then
                assert owner and beats=8 and ram_s.bresp=AXI4_RESP_OKAY
                    report "Invalid physical writeback response" severity failure;
                writeback_done<=true;
                owner:=false;
                report "Physical dirty writeback acknowledged after eight matching words";
            end if;
            if ram_m.arvalid='1' and ram_s.arready='1' and ram_m.araddr=x"80000100" then
                assert ram_m.arlen=x"07" severity failure;
                if line_reads>0 then
                    assert writeback_done report "Dirty line reloaded before accepted physical writeback" severity failure;
                end if;
                line_reads<=line_reads+1;
                report "Physical base data read " & integer'image(line_reads+1);
            end if;
        end if;
    end process;
    process
        alias commit0 is << signal .tb_talos_memory.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_memory.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_memory.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_memory.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_memory.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_memory.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_memory.cpu.cdb_bus : cdb_bus_t >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 and n<expected'length then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert dest=n+1 and written(tag) report "Unexpected memory retirement register x" & integer'image(dest) & " tag " & integer'image(tag) & " expected x" & integer'image(n+1) severity failure;
                assert values(tag)=expected(n)
                    report "Memory retirement x" & integer'image(dest) & " got " & to_hstring(values(tag))
                         & " expected " & to_hstring(expected(n)) severity failure;
                report "Memory retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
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
