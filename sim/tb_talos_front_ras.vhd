library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_front_ras is end entity;
architecture sim of tb_talos_front_ras is
    signal clk : std_logic := '0';
    signal rst_n, stall, train, call_hint, return_hint, redirect : std_logic := '0';
    signal redirect_pc : std_logic_vector(31 downto 0):=(others=>'0');
    signal train_pc, train_target, araddr : std_logic_vector(31 downto 0) := (others=>'0');
    signal arvalid, arready, rvalid, rready, rlast : std_logic := '0';
    signal physical_first, physical_second : btb_update_t := BTB_UPDATE_ZERO;
    signal rdata : std_logic_vector(31 downto 0) := (others=>'0');
begin
    clk<=not clk after 5 ns;
    front : entity work.talos_front_top port map(
        clk=>clk,rst_n=>rst_n,stall=>stall,flush=>'0',
        trap_redirect_valid=>redirect,trap_redirect_pc=>redirect_pc,
        branch_mispred_valid=>'0',branch_mispred_pc=>(others=>'0'),restore_tos=>(others=>'0'),
        resolve_valid=>train,resolve_pc=>train_pc,resolve_target=>train_target,
        resolve_ghr=>(others=>'0'),resolve_taken=>'1',resolve_mispred=>'0',
        resolve_is_call=>call_hint,resolve_is_return=>return_hint,resolve_conditional=>'0',
        decode_pop_count=>0,fetch_bundle_out=>open,fetch_empty=>open,
        m_axi_araddr=>araddr,m_axi_arlen=>open,m_axi_arsize=>open,m_axi_arburst=>open,
        m_axi_arvalid=>arvalid,m_axi_arready=>arready,m_axi_rdata=>rdata,
        m_axi_rresp=>AXI4_RESP_OKAY,m_axi_rlast=>rlast,m_axi_rvalid=>rvalid,m_axi_rready=>rready);
    committed_front : entity work.talos_front_top
        generic map(COMMITTED_RAS=>true,COMMITTED_GHR=>true,COMMITTED_BTB=>true)
        port map(
            clk=>clk,rst_n=>rst_n,stall=>'1',flush=>'0',
            trap_redirect_valid=>'0',trap_redirect_pc=>(others=>'0'),
            branch_mispred_valid=>'0',branch_mispred_pc=>(others=>'0'),restore_tos=>(others=>'0'),
            resolve_valid=>train,resolve_pc=>train_pc,resolve_target=>train_target,
            resolve_ghr=>(others=>'0'),resolve_taken=>'1',resolve_mispred=>'0',
            resolve_is_call=>call_hint,resolve_is_return=>return_hint,resolve_conditional=>'0',
            retire_btb0=>physical_first,retire_btb1=>physical_second,
            decode_pop_count=>0,fetch_bundle_out=>open,fetch_empty=>open,
            m_axi_araddr=>open,m_axi_arlen=>open,m_axi_arsize=>open,m_axi_arburst=>open,
            m_axi_arvalid=>open,m_axi_arready=>'0',m_axi_rdata=>(others=>'0'),
            m_axi_rresp=>AXI4_RESP_OKAY,m_axi_rlast=>'0',m_axi_rvalid=>'0',m_axi_rready=>open);
    process
        alias committed_target is << signal .tb_talos_front_ras.committed_front.btb_target : std_logic_vector(31 downto 0) >>;
        alias committed_call is << signal .tb_talos_front_ras.committed_front.btb_is_call : std_logic >>;
        alias committed_hit is << signal .tb_talos_front_ras.committed_front.btb_hit : std_logic >>;
        alias depth is << signal .tb_talos_front_ras.front.current_tos : std_logic_vector(4 downto 0) >>;
        alias top is << signal .tb_talos_front_ras.front.ras_pop_addr : std_logic_vector(31 downto 0) >>;
        alias lookup_hit is << signal .tb_talos_front_ras.front.btb_hit : std_logic >>;
        alias accepted is << signal .tb_talos_front_ras.front.fetch_accept : std_logic >>;
        alias pc is << signal .tb_talos_front_ras.front.fetch_pc : std_logic_vector(31 downto 0) >>;
        procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end procedure;
        procedure refill(addr, first_word : std_logic_vector(31 downto 0)) is
        begin
            for k in 0 to 20 loop exit when arvalid='1';tick;end loop;
            assert arvalid='1' and araddr=addr report "Expected front-end refill" severity failure;
            arready<='1';tick;arready<='0';
            for k in 0 to 7 loop
                if k=0 then rdata<=first_word;else rdata<=x"00000013";end if;
                rvalid<='1';
                if k=7 then rlast<='1';else rlast<='0';end if;
                wait for 1 ns;
                assert rready='1' severity failure;
                tick;
            end loop;
            rvalid<='0';rlast<='0';tick;
        end procedure;
    begin
        stall<='1';tick;rst_n<='1';tick;
        train_pc<=x"00001000";train_target<=x"00002000";call_hint<='1';train<='1';tick;train<='0';
        assert committed_hit='0' report "Execution-only resolution trained physical BTB before retirement" severity failure;
        physical_first<=('1',x"00001000",x"00003000",'1','0');tick;physical_first<=BTB_UPDATE_ZERO;
        assert committed_hit='1' and committed_target=x"00003000" and committed_call='1'
            report "Physical retirement failed to install exact target and hint" severity failure;
        -- A younger execute-only packet must not overwrite the committed target.
        train<='1';tick;train<='0';
        assert committed_hit='1' and committed_target=x"00003000"
            report "Unretired resolution overwrote committed target" severity failure;
        for k in 0 to 3 loop tick; end loop;
        assert unsigned(depth)=0 report "Stalled BTB call pushed speculative return entries" severity failure;
        stall<='0';for k in 0 to 3 loop tick;end loop;
        assert unsigned(depth)=0 report "Refill-stalled call changed return stack" severity failure;
        refill(x"00001000",x"000010EF");
        tick;stall<='1';tick;
        assert pc=x"00002000" and unsigned(depth)=1 and top=x"00001004"
            report "Accepted call did not push exactly one return link" severity failure;
        train_pc<=x"00002000";train_target<=x"00001004";call_hint<='0';return_hint<='1';train<='1';tick;train<='0';
        for k in 0 to 3 loop tick;end loop;
        assert unsigned(depth)=1 report "Stalled BTB return consumed a link" severity failure;
        stall<='0';for k in 0 to 3 loop tick;end loop;
        assert unsigned(depth)=1 report "Refill-stalled return consumed a link" severity failure;
        refill(x"00002000",x"00008067");
        tick;stall<='1';tick;
        assert pc=x"00001004" and unsigned(depth)=0
            report "Accepted return did not predict and consume exactly one link" severity failure;
        -- 0x1000 and 0x2000 conflict in the same BTB set. The return
        -- was the last write; an accepted hit on the older call must now
        -- make the return the victim of the next conflicting installation.
        redirect_pc<=x"00001000";redirect<='1';tick;redirect<='0';wait for 1 ns;
        assert pc=x"00001000" and lookup_hit='1' severity failure;
        stall<='0';wait for 1 ns;
        for k in 0 to 30 loop exit when accepted='1' or arvalid='1';tick;end loop;
        if arvalid='1' then refill(x"00001000",x"000010EF");end if;
        for k in 0 to 12 loop exit when pc=x"00002000";tick;end loop;
        assert pc=x"00002000" report "Older call did not execute a real accepted BTB hit" severity failure;
        stall<='1';tick;
        train_pc<=x"00003000";train_target<=x"00006000";call_hint<='0';return_hint<='0';
        train<='1';tick;train<='0';
        redirect_pc<=x"00001000";redirect<='1';tick;redirect<='0';wait for 1 ns;
        assert lookup_hit='1' report "Accepted BTB hit failed to protect the older entry from eviction" severity failure;
        redirect_pc<=x"00002000";redirect<='1';tick;redirect<='0';wait for 1 ns;
        assert lookup_hit='0' report "Least-recently-used return was not evicted" severity failure;
        -- A stalled lookup on the older call must not protect it.
        redirect_pc<=x"00001000";redirect<='1';tick;redirect<='0';
        for k in 0 to 3 loop tick;end loop;
        assert lookup_hit='1' and accepted='0' severity failure;
        train_pc<=x"00004000";train_target<=x"00007000";train<='1';tick;train<='0';wait for 1 ns;
        assert lookup_hit='0' report "Stalled BTB lookup incorrectly refreshed replacement recency" severity failure;
        redirect_pc<=x"00003000";redirect<='1';tick;redirect<='0';wait for 1 ns;
        assert lookup_hit='1' report "Most recently installed target was incorrectly evicted" severity failure;
        report "[PASS] tb_talos_front_ras accepted predicted call and return only";
        stop;
    end process;
end architecture;
