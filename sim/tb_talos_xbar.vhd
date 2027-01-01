library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_axi4_pkg.all;

entity tb_talos_xbar is end entity;
architecture sim of tb_talos_xbar is
    signal clk : std_logic := '0';
    signal rst_n : std_logic := '0';
    signal m : axi4_m2s_t := AXI4_M2S_INIT;
    signal s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, timer_m, uart_m : axil_m2s_t;
    signal rom_s, timer_s : axil_s2m_t;
    signal uart_s : axil_s2m_t := AXIL_S2M_INIT;
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_axi4_xbar port map
        (clk=>clk, rst_n=>rst_n, s_axi_m2s=>m, s_axi_s2m=>s,
         rom_m2s=>rom_m,rom_s2m=>rom_s,ram_m2s=>ram_m,ram_s2m=>ram_s,
         uart_m2s=>uart_m,uart_s2m=>uart_s,timer_m2s=>timer_m,timer_s2m=>timer_s);
    ram : entity work.talos_bram_ctrl port map(clk=>clk,rst_n=>rst_n,s_axi_m2s=>ram_m,s_axi_s2m=>ram_s);
    rom : entity work.talos_boot_rom port map(clk=>clk,rst_n=>rst_n,s_axil=>rom_m,s_axil_o=>rom_s);
    timer : entity work.talos_timer port map(clk=>clk,rst_n=>rst_n,s_axil=>timer_m,s_axil_o=>timer_s,timer_int=>open);
    process
        procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end procedure;
        procedure aw(addr : std_logic_vector(31 downto 0); id, len : natural) is
        begin
            m.awaddr<=addr; m.awid<=std_logic_vector(to_unsigned(id,4));
            m.awlen<=std_logic_vector(to_unsigned(len,8)); m.awvalid<='1'; wait for 1 ns;
            for i in 0 to 30 loop exit when s.awready='1'; tick; end loop;
            assert s.awready='1' report "Crossbar AW not accepted" severity failure;
            tick; m.awvalid<='0'; m.awaddr<=x"10000000"; m.awid<=x"F";
        end procedure;
        procedure beat(data : std_logic_vector(31 downto 0); last : std_logic) is
        begin
            m.wdata<=data; m.wlast<=last; m.wstrb<="1111"; m.wvalid<='1'; wait for 1 ns;
            for i in 0 to 30 loop exit when s.wready='1'; tick; end loop;
            assert s.wready='1' report "Crossbar lost W destination after AW" severity failure;
            tick; m.wvalid<='0'; wait for 1 ns;
        end procedure;
        procedure b(id : natural; resp : std_logic_vector(1 downto 0):=AXI4_RESP_OKAY) is
        begin
            for i in 0 to 30 loop exit when s.bvalid='1'; tick; end loop;
            for i in 0 to 2 loop
                assert s.bvalid='1' and s.bid=std_logic_vector(to_unsigned(id,4)) and s.bresp=resp
                    report "Crossbar lost B destination, identity or status" severity failure;
                assert uart_m.wvalid='0' and uart_m.awvalid='0' report "Unrelated peripheral received write" severity failure;
                tick;
            end loop;
            m.bready<='1'; tick; m.bready<='0';
        end procedure;
        procedure ar(addr : std_logic_vector(31 downto 0); id,n : natural) is
        begin
            m.araddr<=addr; m.arid<=std_logic_vector(to_unsigned(id,4)); m.arlen<=std_logic_vector(to_unsigned(n,8));
            m.arvalid<='1'; wait for 1 ns;
            for i in 0 to 30 loop exit when s.arready='1'; tick; end loop;
            assert s.arready='1' report "Crossbar AR not accepted" severity failure;
            tick; m.arvalid<='0'; m.araddr<=x"10000000"; m.arid<=x"F";
        end procedure;
        procedure r(data : std_logic_vector(31 downto 0); id : natural; last : std_logic;
                    resp : std_logic_vector(1 downto 0):=AXI4_RESP_OKAY) is
        begin
            for i in 0 to 30 loop exit when s.rvalid='1'; tick; end loop;
            for i in 0 to 2 loop
                assert s.rvalid='1' and s.rdata=data and s.rid=std_logic_vector(to_unsigned(id,4))
                    and s.rlast=last and s.rresp=resp report "Crossbar R mismatch: " & to_hstring(s.rdata) severity failure;
                tick;
            end loop;
            m.rready<='1'; tick; m.rready<='0'; wait for 1 ns;
        end procedure;
    begin
        tick; rst_n<='1'; tick;
        aw(x"80000100",3,1);
        beat(x"12345678",'0'); beat(x"ABCDEF01",'1'); b(3);
        ar(x"80000100",4,1); r(x"12345678",4,'0'); r(x"ABCDEF01",4,'1');
        -- AXI fetch burst must traverse ROM, with its own ID, eight words
        -- and exactly one terminal response despite changing ARADDR.
        ar(x"00001000",5,7); r(x"800000B7",5,'0'); r(x"00008067",5,'0');
        for i in 2 to 7 loop
            if i=7 then r(x"00000013",5,'1'); else r(x"00000013",5,'0'); end if;
        end loop;
        -- Another address cannot overwrite the active read owner.
        ar(x"80000100",6,1);
        m.arvalid<='1'; m.araddr<=x"00001000"; m.arid<=x"7"; m.arlen<=x"00"; wait for 1 ns;
        assert s.arready='0' report "Read owner overwritten by second AR" severity failure;
        r(x"12345678",6,'0');
        assert s.arready='0' report "Read owner released before RLAST" severity failure;
        r(x"ABCDEF01",6,'1');
        -- AR now waiting and must be accepted exactly once.
        assert s.arready='1' severity failure;
        tick; m.arvalid<='0'; r(x"800000B7",7,'1');
        -- Legacy AXI-Lite timer receives a single joined address/data pair.
        aw(x"11000008",8,0); beat(x"12345678",'1'); b(8);
        ar(x"11000008",9,0); r(x"12345678",9,'1');
        -- Unmapped addresses are never aliased to BRAM.
        aw(x"40000100",10,0); beat(x"FFFFFFFF",'1'); b(10,AXI4_RESP_DECERR);
        ar(x"40000100",11,1); r(x"00000000",11,'0',AXI4_RESP_DECERR); r(x"00000000",11,'1',AXI4_RESP_DECERR);
        ar(x"80000100",12,0); r(x"12345678",12,'1');
        aw(x"00001000",13,0); beat(x"FFFFFFFF",'1'); b(13,AXI4_RESP_DECERR);
        report "[PASS] tb_talos_xbar latched write/read routes, ROM burst, timer split channels and unmapped-address rejection";
        stop;
    end process;
end architecture;
