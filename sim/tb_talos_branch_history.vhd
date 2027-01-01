library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_branch_history is end entity;
architecture sim of tb_talos_branch_history is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done : boolean := false;
    signal branch_seen : std_logic_vector(3 downto 0) := (others=>'0');
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Two cold taken branches; next two independent conditional branches
    -- fall through in the same fetch bundle. Skipped writes never retire.
    constant program : words_t := (x"00000463",x"06300F93",x"00000463",x"06300F13",
        x"00001463",x"00001463",x"00700293",x"0000006F");
    constant expected_regs : regnums_t := (1,5);
    constant expected : words_t := (x"80000000",x"00000007");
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
        assert done and branch_seen="1111" report "Physical branch history program did not retire" severity failure;
        for i in 0 to 10 loop tick; end loop;
        report "[PASS] tb_talos_branch_history precise fetch history checkpoints and dual-lane fallthrough";
        stop;
    end process;
    process(clk)
        alias resolved is << signal .tb_talos_branch_history.cpu.br_resolved : std_logic >>;
        alias pkt is << signal .tb_talos_branch_history.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias history is << signal .tb_talos_branch_history.cpu.u_front.resolve_ghr : std_logic_vector(9 downto 0) >>;
        alias taken is << signal .tb_talos_branch_history.cpu.br_act_taken : std_logic >>;
        alias trap is << signal .tb_talos_branch_history.cpu.trap_redir_val : std_logic >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            assert trap='0' report "Unexpected trap in branch history fixture" severity failure;
            if resolved='1' and pkt.is_branch='1' then
                case pkt.pc is
                    when x"80000000" =>
                        assert unsigned(history)=0 and taken='1' report "First branch history mismatch" severity failure;
                        branch_seen(0)<='1';
                    when x"80000008" =>
                        assert unsigned(history)=1 and taken='1' report "Second branch lost repaired taken history" severity failure;
                        branch_seen(1)<='1';
                    when x"80000010" =>
                        assert unsigned(history)=3 and taken='0' report "Lane-zero conditional history mismatch" severity failure;
                        branch_seen(2)<='1';
                    when x"80000014" =>
                        assert unsigned(history)=6 and taken='0' report "Lane-one conditional history did not include lane zero" severity failure;
                        branch_seen(3)<='1';
                    when others=>null;
                end case;
            end if;
        end if;
    end process;
    process
        alias commit0 is << signal .tb_talos_branch_history.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_branch_history.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_branch_history.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_branch_history.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_branch_history.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_branch_history.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_branch_history.cpu.cdb_bus : cdb_bus_t >>;
        alias store0 is << signal .tb_talos_branch_history.cpu.commit_is_store0 : std_logic >>;
        alias store1 is << signal .tb_talos_branch_history.cpu.commit_is_store1 : std_logic >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert n<expected'length report "Unexpected write after branch-history program" severity failure;
                assert dest=expected_regs(n) and written(tag)
                    report "Unexpected branch-history retirement x" & integer'image(dest) & " expected x" & integer'image(expected_regs(n)) severity failure;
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
