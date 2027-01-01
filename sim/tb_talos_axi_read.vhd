library ieee;
use ieee.std_logic_1164.all;
use std.env.all;
library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_axi_read is end entity;
architecture sim of tb_talos_axi_read is
    signal clk : std_logic := '0';
    signal rst_n : std_logic := '0';
    signal iaddr, daddr : std_logic_vector(ADDR_WIDTH-1 downto 0) := (others => '0');
    signal iv, dv, ir, dr, irv, drv, ilast, dlast, irdy, drdy : std_logic := '0';
    signal idata, ddata : std_logic_vector(DATA_WIDTH-1 downto 0);
    signal iresp, dresp, dbresp : std_logic_vector(1 downto 0);
    signal dbvalid, dbready : std_logic := '0';
    signal m : axi4_m2s_t;
    signal s : axi4_s2m_t := AXI4_S2M_INIT;
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_axi4_master port map (
        clk => clk, rst_n => rst_n,
        icache_araddr => iaddr, icache_arlen => x"01", icache_arsize => "010",
        icache_arburst => AXI4_BURST_INCR, icache_arvalid => iv, icache_arready => ir,
        icache_rdata => idata, icache_rresp => iresp, icache_rlast => ilast,
        icache_rvalid => irv, icache_rready => irdy,
        dcache_araddr => daddr, dcache_arlen => x"00", dcache_arsize => "010",
        dcache_arburst => AXI4_BURST_INCR, dcache_arvalid => dv, dcache_arready => dr,
        dcache_rdata => ddata, dcache_rresp => dresp, dcache_rlast => dlast,
        dcache_rvalid => drv, dcache_rready => drdy,
        dcache_awaddr => (others => '0'), dcache_awlen => (others => '0'),
        dcache_awsize => "010", dcache_awburst => AXI4_BURST_INCR,
        dcache_awvalid => '0', dcache_awready => open,
        dcache_wdata => (others => '0'), dcache_wstrb => (others => '0'),
        dcache_wlast => '0', dcache_wvalid => '0', dcache_wready => open,
        dcache_bvalid => dbvalid, dcache_bresp => dbresp, dcache_bready => dbready,
        m_axi_m2s => m, m_axi_s2m => s
    );
    process
        procedure tick is
        begin
            wait until rising_edge(clk);
            wait for 1 ns;
        end procedure;
    begin
        tick; tick;
        rst_n <= '1';
        iaddr <= x"00001000"; iv <= '1';
        s.arready <= '0';
        tick; tick;
        assert m.arvalid = '1' and m.araddr = x"00001000" and ir = '0'
            report "instruction address must be held until downstream handshake" severity failure;

        -- Higher-priority data miss arrives while address valid is stalled.
        daddr <= x"80000000"; dv <= '1';
        tick; tick;
        assert m.arvalid = '1' and m.araddr = x"00001000" and m.arid = "0000"
            report "stalled instruction address was replaced by data miss" severity failure;
        assert ir = '0' and dr = '0' report "premature upstream acknowledgement" severity failure;

        s.arready <= '1'; wait for 1 ns;
        assert ir = '1' and dr = '0' report "only selected request may handshake" severity failure;
        tick; iv <= '0'; s.arready <= '0';
        -- First response held while consumer stalls, including last beat.
        s.rvalid <= '1'; s.rdata <= x"11223344"; s.rlast <= '0'; s.rid <= "0000";
        wait for 1 ns;
        assert irv = '1' and drv = '0' and idata = x"11223344" and m.rready = '0'
            report "read beat not routed with backpressure" severity failure;
        tick; tick;
        assert m.rready = '0' and irv = '1' and idata = x"11223344"
            report "stalled beat was lost" severity failure;
        irdy <= '1'; wait for 1 ns;
        assert m.rready = '1' report "consumer ready not propagated" severity failure;
        tick;
        irdy <= '0'; s.rdata <= x"55667788"; s.rlast <= '1';
        wait for 1 ns;
        assert ilast = '1' and irv = '1' and m.rready = '0'
            report "final beat not held" severity failure;
        tick; tick;
        assert m.arvalid = '0' and ilast = '1' and irv = '1' and drv = '0'
            report "owner changed before final accepted beat" severity failure;
        irdy <= '1'; tick;
        s.rvalid <= '0'; s.rlast <= '0'; irdy <= '0';
        tick; tick;
        assert m.arvalid = '1' and m.araddr = x"80000000" and m.arid = "0001"
            report "queued data miss not selected after instruction refill" severity failure;
        s.arready <= '1'; wait for 1 ns;
        assert dr = '1' and ir = '0' report "data address acknowledgement mismatch" severity failure;
        tick; dv <= '0'; s.arready <= '0';
        s.rvalid <= '1'; s.rdata <= x"AABBCCDD"; s.rlast <= '1'; s.rid <= "0001"; drdy <= '1';
        wait for 1 ns;
        assert drv = '1' and irv = '0' and dlast = '1' and ddata = x"AABBCCDD" and m.rready = '1'
            report "single-beat data response not delivered" severity failure;
        tick; s.rvalid <= '0'; drdy <= '0'; tick;
        assert irv = '0' and drv = '0' report "spurious response after accepted last beat" severity failure;
        -- The write response (including its error code) reaches the owner
        -- without inventing a ready handshake while the owner is stalled.
        s.bvalid <= '1'; s.bresp <= AXI4_RESP_SLVERR;
        wait for 1 ns;
        assert dbvalid='1' and dbresp=AXI4_RESP_SLVERR and m.bready='0'
            report "Write response error lost at AXI master" severity failure;
        tick; dbready <= '1'; wait for 1 ns;
        assert m.bready='1' and dbvalid='1' and dbresp=AXI4_RESP_SLVERR severity failure;
        tick; s.bvalid<='0'; dbready<='0'; tick;
        assert dbvalid='0' severity failure;
        report "[PASS] tb_talos_axi_read address stability and bidirectional backpressure";
        stop;
    end process;
end architecture;
