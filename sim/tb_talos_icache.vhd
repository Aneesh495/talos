library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_icache is end entity;
architecture sim of tb_talos_icache is
    signal clk : std_logic := '0';
    signal rst_n, flush, req : std_logic := '0';
    signal addr, data0, data1, araddr, rdata : std_logic_vector(31 downto 0) := (others=>'0');
    signal ready, val0, val1, arvalid, arready, rvalid, rready, rlast : std_logic := '0';
    signal arlen : std_logic_vector(7 downto 0);
    signal rresp : std_logic_vector(1 downto 0) := AXI4_RESP_OKAY;
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_icache port map(clk=>clk,rst_n=>rst_n,flush=>flush,fetch_req=>req,fetch_addr=>addr,
        fetch_ready=>ready,fetch_data0=>data0,fetch_data1=>data1,fetch_valid0=>val0,fetch_valid1=>val1,
        m_axi_araddr=>araddr,m_axi_arlen=>arlen,m_axi_arsize=>open,m_axi_arburst=>open,
        m_axi_arvalid=>arvalid,m_axi_arready=>arready,m_axi_rdata=>rdata,m_axi_rresp=>rresp,
        m_axi_rlast=>rlast,m_axi_rvalid=>rvalid,m_axi_rready=>rready);
    process
        procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end procedure;
        procedure wait_ar(expected : std_logic_vector(31 downto 0)) is
        begin
            for i in 0 to 20 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=expected and arlen=x"07" report "Unexpected instruction refill address" severity failure;
        end procedure;
        procedure accept_ar is begin arready<='1'; tick; arready<='0'; end procedure;
        procedure beat(value : natural; last : std_logic; resp : std_logic_vector(1 downto 0):=AXI4_RESP_OKAY) is
        begin
            rdata<=std_logic_vector(to_unsigned(value,32)); rvalid<='1'; rlast<=last; rresp<=resp;
            wait for 1 ns;
            assert rready='1' report "Outstanding instruction refill was abandoned" severity failure;
            tick; rvalid<='0'; rlast<='0'; rresp<=AXI4_RESP_OKAY; tick;
        end procedure;
        procedure line(seed : natural) is
        begin
            for n in 0 to 7 loop
                if n=7 then beat(seed+n,'1'); else beat(seed+n,'0'); end if;
            end loop;
        end procedure;
        procedure hit(seed : natural) is
        begin
            assert ready='1' and val0='1' and val1='1' and
                data0=std_logic_vector(to_unsigned(seed,32)) and data1=std_logic_vector(to_unsigned(seed+1,32))
                report "Instruction refill installed at wrong address or wrong data" severity failure;
        end procedure;
    begin
        tick; rst_n<='1'; tick;
        req<='1'; addr<=x"00000100"; tick; wait_ar(x"00000100");
        -- Flush while the address is offered but not accepted.
        flush<='1'; addr<=x"00000200"; tick; flush<='0'; tick;
        wait_ar(x"00000100"); accept_ar;
        beat(16#100#,'0'); beat(16#101#,'0');
        -- Further redirect while the burst is in flight.
        flush<='1'; addr<=x"00000300"; tick; flush<='0'; tick;
        for n in 2 to 7 loop
            if n=7 then beat(16#100#+n,'1'); else beat(16#100#+n,'0'); end if;
        end loop;
        wait_ar(x"00000300"); accept_ar; line(16#300#); hit(16#300#);
        -- The discarded original line must not be a cache hit.
        addr<=x"00000100"; tick; wait_ar(x"00000100"); accept_ar;
        -- Change input without a flush; the retained refill still belongs
        -- to its accepted address, never to the new combinational tag.
        addr<=x"00000400"; line(16#110#); wait_ar(x"00000400"); accept_ar;
        line(16#400#); hit(16#400#);
        addr<=x"00000100"; tick; hit(16#110#);
        -- Early RLAST cannot install a partially filled line.
        addr<=x"00000500"; tick; wait_ar(x"00000500"); accept_ar;
        beat(16#500#,'1'); wait_ar(x"00000500"); accept_ar;
        -- An accepted failed response poisons the entire refill.
        beat(16#500#,'0',AXI4_RESP_SLVERR);
        for n in 1 to 7 loop
            if n=7 then beat(16#500#+n,'1'); else beat(16#500#+n,'0'); end if;
        end loop;
        wait_ar(x"00000500"); accept_ar;
        -- Late RLAST is drained without a partial publication.
        for n in 0 to 7 loop beat(16#500#+n,'0'); end loop;
        beat(16#999#,'1'); wait_ar(x"00000500"); accept_ar;
        line(16#550#); hit(16#550#);
        report "[PASS] tb_talos_icache redirected burst drain, latched tags, malformed and failed refill rejection";
        stop;
    end process;
end architecture;
