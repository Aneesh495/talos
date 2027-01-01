library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_committed_ras is end entity;
architecture sim of tb_talos_committed_ras is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done : boolean := false;
    signal hint_seen : std_logic_vector(3 downto 0) := (others=>'0');
    signal depth_seen : natural := 0;
    signal warmed_return_seen : boolean := false;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Nested x1/x5 calls; the same x5 return then executes from another caller.
    -- An unconditional taken branch skips a wrong-path call.
    constant program : words_t := (x"018000EF",x"00700313",x"018002EF",x"00900393",
        x"00000C63",x"004000EF",x"008002EF",x"00008067",x"00028067",x"06300F93",x"0000006F");
    constant expected_regs : regnums_t := (1,1,5,6,5,7);
    constant expected : words_t := (x"80000000",x"80000004",x"8000001C",x"00000007",x"8000000C",x"00000009");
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
        assert done and hint_seen="1111" report "Physical call/return program did not retire and resolve" severity failure;
        for i in 0 to 10 loop tick; end loop;
        assert depth_seen=7 report "Expected boot pop and six application RAS actions" severity failure;
        assert warmed_return_seen report "Repeated x5 return was never predicted to the new caller" severity failure;
        report "[PASS] tb_talos_committed_ras physical link hints and nested committed stack";
        stop;
    end process;
    process(clk)
        alias resolved is << signal .tb_talos_committed_ras.cpu.br_resolved : std_logic >>;
        alias pkt is << signal .tb_talos_committed_ras.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias call_hint is << signal .tb_talos_committed_ras.cpu.u_front.resolve_is_call : std_logic >>;
        alias return_hint is << signal .tb_talos_committed_ras.cpu.u_front.resolve_is_return : std_logic >>;
        alias trap is << signal .tb_talos_committed_ras.cpu.trap_redir_val : std_logic >>;
        alias actual_target is << signal .tb_talos_committed_ras.cpu.br_act_target : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            assert trap='0' report "Unexpected trap in return-stack fixture" severity failure;
            if resolved='1' then
                case pkt.pc is
                    when x"00001004" =>
                        assert call_hint='0' and return_hint='1' report "Boot JR hint missing" severity failure;
                    when x"80000000" | x"80000008" =>
                        assert call_hint='1' and return_hint='0' report "JAL link hint missing at physical execution" severity failure;
                        hint_seen(0)<='1';
                    when x"80000018" =>
                        assert call_hint='1' and return_hint='0' report "Nested x5 call hint missing" severity failure;
                        hint_seen(1)<='1';
                    when x"8000001C" =>
                        assert call_hint='0' and return_hint='1' report "x1 return hint missing" severity failure;
                        hint_seen(2)<='1';
                    when x"80000020" =>
                        assert call_hint='0' and return_hint='1' report "x5 return hint missing" severity failure;
                        hint_seen(3)<='1';
                        if actual_target=x"8000000C" and pkt.pred_taken='1' and pkt.pred_target=x"8000000C" then
                            warmed_return_seen<=true;
                        end if;
                    when others=>null;
                end case;
            end if;
        end if;
    end process;
    process
        alias tos is << signal .tb_talos_committed_ras.cpu.u_front.current_tos : std_logic_vector(4 downto 0) >>;
        alias top is << signal .tb_talos_committed_ras.cpu.u_front.ras_pop_addr : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias first is << signal .tb_talos_committed_ras.cpu.commit_ras0 : ras_update_t >>;
        alias second is << signal .tb_talos_committed_ras.cpu.commit_ras1 : ras_update_t >>;
        constant depths : regnums_t := (0,1,2,1,0,1,0);
        constant links : words_t := (x"00000000",x"80000004",x"8000001C",x"80000004",x"00000000",x"8000000C",x"00000000");
        constant pushes : std_logic_vector(0 to 6) := "0110010";
        variable n : natural := 0;
        variable depth : natural := 0;
        variable link : std_logic_vector(31 downto 0) := (others=>'0');
        procedure observe(action : ras_update_t) is
        begin
            if action.push='1' or action.pop='1' then
                assert n<depths'length report "Unexpected retired return-stack action" severity failure;
                assert action.push=pushes(n) and action.pop=not pushes(n)
                    report "Wrong-path or incorrectly classified RAS retirement" severity failure;
                if action.push='1' then
                    assert action.link=links(n) report "Retired PC+4 link mismatch" severity failure;
                end if;
                depth:=depths(n); link:=links(n); n:=n+1;
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
            observe(first); observe(second);
            wait for 1 ns;
            assert unsigned(tos)=depth and top=link report "Committed RAS depth/link mismatch" severity failure;
            depth_seen<=n;
        end if;
    end process;
    process
        alias commit0 is << signal .tb_talos_committed_ras.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_committed_ras.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_committed_ras.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_committed_ras.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_committed_ras.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_committed_ras.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_committed_ras.cpu.cdb_bus : cdb_bus_t >>;
        alias store0 is << signal .tb_talos_committed_ras.cpu.commit_is_store0 : std_logic >>;
        alias store1 is << signal .tb_talos_committed_ras.cpu.commit_is_store1 : std_logic >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert n<expected'length report "Unexpected write after return-stack program" severity failure;
                assert dest=expected_regs(n) and written(tag)
                    report "Unexpected return-stack retirement x" & integer'image(dest) & " expected x" & integer'image(expected_regs(n)) severity failure;
                assert values(tag)=expected(n)
                    report "Branch-history retirement x" & integer'image(dest) & " got " & to_hstring(values(tag)) & " expected " & to_hstring(expected(n)) severity failure;
                report "Branch-history retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
                n:=n+1;
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
            assert not ((commit0='1' and store0='1') or (commit1='1' and store1='1'))
                report "Control-flow fixture retired a store" severity failure;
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
