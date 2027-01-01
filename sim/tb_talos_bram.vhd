library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_axi4_pkg.all;

entity tb_talos_bram is end entity;
architecture sim of tb_talos_bram is
    signal clk : std_logic := '0';
    signal rst_n : std_logic := '0';
    signal m : axi4_m2s_t := AXI4_M2S_INIT;
    signal s : axi4_s2m_t;
    function pattern(seed, n : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(seed + n * 257,32));
    end function;
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_bram_ctrl generic map (ADDR_WIDTH=>14)
        port map (clk=>clk, rst_n=>rst_n, s_axi_m2s=>m, s_axi_s2m=>s);
    process
        procedure tick is
        begin
            wait until rising_edge(clk); wait for 1 ns;
        end procedure;
        procedure aw(addr : std_logic_vector(31 downto 0); id, len : natural) is
        begin
            m.awaddr<=addr; m.awid<=std_logic_vector(to_unsigned(id,4));
            m.awlen<=std_logic_vector(to_unsigned(len,8)); m.awvalid<='1';
            wait for 1 ns;
            for i in 0 to 15 loop
                exit when s.awready='1'; tick;
            end loop;
            assert s.awready='1' report "AW timed out" severity failure;
            tick; m.awvalid<='0'; m.awaddr<=x"10000000"; m.awid<=x"F";
        end procedure;
        procedure beat(data : std_logic_vector(31 downto 0); last : std_logic; mask : std_logic_vector(3 downto 0):="1111") is
        begin
            m.wdata<=data; m.wlast<=last; m.wstrb<=mask; m.wvalid<='1';
            wait for 1 ns;
            for i in 0 to 15 loop
                exit when s.wready='1'; tick;
            end loop;
            assert s.wready='1' report "W timed out" severity failure;
            tick; m.wvalid<='0'; wait for 1 ns;
        end procedure;
        procedure response(id : natural; resp : std_logic_vector(1 downto 0)) is
        begin
            for i in 0 to 15 loop
                exit when s.bvalid='1'; tick;
            end loop;
            for i in 0 to 3 loop
                assert s.bvalid='1' and s.bid=std_logic_vector(to_unsigned(id,4)) and s.bresp=resp
                    report "B response lost ownership or incorrect status" severity failure;
                tick;
            end loop;
            m.bready<='1'; tick; m.bready<='0'; tick;
            assert s.bvalid='0' report "Duplicate B" severity failure;
        end procedure;
        procedure ar(addr : std_logic_vector(31 downto 0); id, len : natural) is
        begin
            m.araddr<=addr; m.arid<=std_logic_vector(to_unsigned(id,4));
            m.arlen<=std_logic_vector(to_unsigned(len,8)); m.arvalid<='1';
            wait for 1 ns;
            for i in 0 to 15 loop
                exit when s.arready='1'; tick;
            end loop;
            assert s.arready='1' report "AR timed out" severity failure;
            tick; m.arvalid<='0'; m.araddr<=x"80000300"; m.arid<=x"F";
        end procedure;
        procedure read_beat(data : std_logic_vector(31 downto 0); id : natural; last : std_logic;
                            resp : std_logic_vector(1 downto 0):=AXI4_RESP_OKAY) is
        begin
            for i in 0 to 15 loop
                exit when s.rvalid='1'; tick;
            end loop;
            for i in 0 to 2 loop
                assert s.rvalid='1' and s.rid=std_logic_vector(to_unsigned(id,4)) and s.rdata=data
                       and s.rlast=last and s.rresp=resp
                    report "R beat mismatch: got " & to_hstring(s.rdata) & " expected " & to_hstring(data) severity failure;
                tick;
            end loop;
            m.rready<='1'; tick; m.rready<='0'; wait for 1 ns;
        end procedure;
    begin
        tick; rst_n<='1'; tick;
        -- AW-first with a changed address and ID after handshaking.
        aw(x"80000100",3,7);
        for n in 0 to 7 loop
            tick;
            assert s.bvalid='0' report "Premature B" severity failure;
            if n=7 then beat(pattern(16#123400#,n),'1');
            else beat(pattern(16#123400#,n),'0'); end if;
        end loop;
        response(3,AXI4_RESP_OKAY);
        ar(x"80000100",7,7);
        for n in 0 to 7 loop
            if n=7 then read_beat(pattern(16#123400#,n),7,'1');
            else read_beat(pattern(16#123400#,n),7,'0'); end if;
        end loop;
        -- W may be offered before AW but must not be lost.
        m.wvalid<='1'; m.wdata<=x"11223344"; m.wstrb<="1111"; m.wlast<='1'; tick;
        assert s.wready='0' report "W accepted without owned address" severity failure;
        aw(x"80000200",5,0);
        tick; m.wvalid<='0'; response(5,AXI4_RESP_OKAY);
        aw(x"80000200",6,0); beat(x"AABBCCDD",'1',"0101"); response(6,AXI4_RESP_OKAY);
        ar(x"80000200",4,0); read_beat(x"11BB33DD",4,'1');
        -- Ready-high consumer must see a real final beat, not a withdrawn one.
        m.rready<='1'; ar(x"80000200",8,0);
        for i in 0 to 15 loop
            exit when s.rvalid='1'; tick;
        end loop;
        assert s.rvalid='1' and s.rlast='1' and s.rid=x"8" and s.rdata=x"11BB33DD"
            report "Ready-high single beat lost" severity failure;
        tick; m.rready<='0'; tick; assert s.rvalid='0' severity failure;
        -- A burst that overruns the mapped window must not wrap to word zero.
        aw(x"80003FFC",9,1); beat(x"DEADBEEF",'0'); beat(x"CAFEBABE",'1');
        response(9,AXI4_RESP_SLVERR);
        ar(x"80000000",2,0); read_beat(x"00000000",2,'1');
        ar(x"80003FFC",1,1); read_beat(x"00000000",1,'0',AXI4_RESP_SLVERR); read_beat(x"00000000",1,'1',AXI4_RESP_SLVERR);
        -- Malformed early WLAST must report failure; no write to its beat.
        aw(x"80000300",10,1); beat(x"DEADBEEF",'1'); response(10,AXI4_RESP_SLVERR);
        ar(x"80000300",0,0); read_beat(x"00000000",0,'1');
        -- Reject unsupported transfer semantics before enabling RAM.
        m.awsize<="001"; aw(x"80000300",11,0); beat(x"FFFFFFFF",'1'); response(11,AXI4_RESP_SLVERR);
        m.awsize<="010"; m.awburst<=AXI4_BURST_FIXED;
        aw(x"80000300",11,0); beat(x"FFFFFFFF",'1'); response(11,AXI4_RESP_SLVERR);
        m.awburst<=AXI4_BURST_INCR;
        aw(x"80000300",11,0); beat(x"FFFFFFFF",'0'); response(11,AXI4_RESP_SLVERR);
        aw(x"80000FFC",12,1); beat(x"FFFFFFFF",'0'); beat(x"FFFFFFFF",'1'); response(12,AXI4_RESP_SLVERR);
        aw(x"80004300",12,0); beat(x"FFFFFFFF",'1'); response(12,AXI4_RESP_SLVERR);
        ar(x"80000300",0,0); read_beat(x"00000000",0,'1');
        ar(x"80000FFC",0,0); read_beat(x"00000000",0,'1');
        ar(x"80001000",0,0); read_beat(x"00000000",0,'1');
        m.arsize<="011"; ar(x"80000300",13,0); read_beat(x"00000000",13,'1',AXI4_RESP_SLVERR);
        m.arsize<="010";
        -- Simultaneous address offers must select only one owner.
        m.arvalid<='1'; m.araddr<=x"80000300"; m.arid<=x"E"; m.arlen<=x"00";
        m.awvalid<='1'; m.awaddr<=x"80000300"; m.awid<=x"D"; m.awlen<=x"00"; wait for 1 ns;
        assert s.awready='1' and s.arready='0' report "Both address channels accepted" severity failure;
        tick; m.awvalid<='0'; beat(x"ABCDEF12",'1');
        assert s.arready='0' report "Read accepted during write response" severity failure;
        -- Keep AR pending until B has transferred; response helper's last
        -- idle edge would accept it, so explicitly handshake here.
        assert s.bvalid='1' and s.bid=x"D" and s.bresp=AXI4_RESP_OKAY severity failure;
        m.bready<='1'; tick; m.bready<='0';
        assert s.arready='1' report "Read not released after B" severity failure;
        tick; m.arvalid<='0'; read_beat(x"ABCDEF12",14,'1');
        report "[PASS] tb_talos_bram ordered burst words, address ownership, stalls, byte masks, ready-high and invalid bursts";
        stop;
    end process;
end architecture;
