library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_branch_squash is end entity;
architecture sim of tb_talos_branch_squash is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done, younger_resolved, older_resolved, older_target : boolean := false;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Physical BRAM, with a long-latency, data-dependent older branch.
    constant program : words_t(0 to 15) := (
        0=>x"05400113", 1=>x"00700193",  -- x2=84; x3=7
        2=>x"02314233",                  -- DIV x4,x2,x3
        3=>x"00420663",                  -- BEQ x4,x4,+12 -> 0x80000018
        4=>x"0040006F",                  -- wrong-path JAL x0,+4
        5=>x"06300E93",                  -- wrong-path x29=99
        6=>x"00700293", 7=>x"00128313",  -- x5=7; x6=8
        8=>x"0000006F", others=>x"00000013");
    constant expected_regs : regnums_t := (1,2,3,4,5,6);
    constant expected : words_t := (x"80000000",x"00000054",x"00000007",
        x"0000000C",x"00000007",x"00000008");
begin
    clk <= not clk after 5 ns;
    fabric_m <= core_m when core_rst='1' else host_m;
    core_s <= fabric_s when core_rst='1' else AXI4_S2M_INIT;
    cpu : entity work.talos_core port map(clk=>clk,rst_n=>core_rst,ext_int=>'0',
        timer_int=>'0',sw_int=>'0',m_axi_m2s=>core_m,m_axi_s2m=>core_s);
    fabric : entity work.talos_axi4_xbar port map(clk=>clk,rst_n=>rst_n,s_axi_m2s=>fabric_m,s_axi_s2m=>fabric_s,
        ram_m2s=>ram_m,ram_s2m=>ram_s,rom_m2s=>rom_m,rom_s2m=>rom_s,
        uart_m2s=>uart_m,uart_s2m=>AXIL_S2M_INIT,timer_m2s=>timer_m,timer_s2m=>AXIL_S2M_INIT);
    rom : entity work.talos_boot_rom port map(clk=>clk,rst_n=>rst_n,s_axil=>rom_m,s_axil_o=>rom_s);
    bram : entity work.talos_bram_ctrl port map(clk=>clk,rst_n=>rst_n,s_axi_m2s=>ram_m,s_axi_s2m=>ram_s);

    process
        procedure tick is begin wait until rising_edge(clk); wait for 1 ns; end procedure;
    begin
        tick; rst_n<='1'; tick;
        host_m.awaddr<=x"80000000"; host_m.awid<=x"A";
        host_m.awlen<=std_logic_vector(to_unsigned(program'length-1,8)); host_m.awvalid<='1';
        wait for 1 ns;
        for i in 0 to 30 loop exit when fabric_s.awready='1'; tick; end loop;
        assert fabric_s.awready='1' report "Squash preboot AW timed out" severity failure;
        tick; host_m.awvalid<='0';
        for n in program'range loop
            host_m.wdata<=program(n); host_m.wstrb<="1111"; host_m.wvalid<='1';
            if n=program'high then host_m.wlast<='1'; end if;
            wait for 1 ns;
            for i in 0 to 30 loop exit when fabric_s.wready='1'; tick; end loop;
            assert fabric_s.wready='1' report "Squash preboot W timed out" severity failure;
            tick; host_m.wvalid<='0'; tick;
        end loop;
        for i in 0 to 30 loop exit when fabric_s.bvalid='1'; tick; end loop;
        assert fabric_s.bvalid='1' and fabric_s.bid=x"A" and fabric_s.bresp=AXI4_RESP_OKAY
            report "Squash preboot write not acknowledged" severity failure;
        host_m.bready<='1'; tick; host_m<=AXI4_M2S_INIT; tick; core_rst<='1';
        for i in 0 to 2500 loop exit when done; tick; end loop;
        assert done and younger_resolved and older_resolved and older_target
            report "Physical wrong-path branch test did not reach every checkpoint" severity failure;
        for i in 0 to 8 loop tick; end loop;
        report "[PASS] tb_talos_branch_squash younger branch resolved, older branch recovered, only retired target trained";
        stop;
    end process;

    process(clk)
        alias resolved is << signal .tb_talos_branch_squash.cpu.br_resolved : std_logic >>;
        alias packet is << signal .tb_talos_branch_squash.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias actual_taken is << signal .tb_talos_branch_squash.cpu.br_act_taken : std_logic >>;
        alias target is << signal .tb_talos_branch_squash.cpu.br_act_target : std_logic_vector(31 downto 0) >>;
    begin
        if rising_edge(clk) and core_rst='1' and resolved='1' then
            report "Physical squash execute PC=" & to_hstring(packet.pc) & " target=" & to_hstring(target);
            case packet.pc is
                when x"80000010" =>
                    assert not older_resolved and packet.is_jump='1' and actual_taken='1' and target=x"80000014" and
                           unsigned(packet.rs1_phys)=0 and unsigned(packet.rs2_phys)=0
                        report "Younger jump was not resolved ahead of the older branch" severity failure;
                    younger_resolved<=true;
                    report "Physical squash younger jump resolved at " & time'image(now);
                when x"8000000C" =>
                    assert younger_resolved and packet.is_branch='1' and actual_taken='1' and target=x"80000018"
                        report "Older data-dependent branch did not resolve after younger jump" severity failure;
                    older_resolved<=true;
                    report "Physical squash older branch resolved at " & time'image(now);
                when others => null;
            end case;
        end if;
    end process;

    process(clk)
        alias first is << signal .tb_talos_branch_squash.cpu.u_front.retire_btb0 : btb_update_t >>;
        alias second is << signal .tb_talos_branch_squash.cpu.u_front.retire_btb1 : btb_update_t >>;
        procedure observe(packet : btb_update_t) is
        begin
            if packet.valid='1' then
                assert packet.pc/=x"80000010"
                    report "Squashed younger jump supplied a BTB retirement packet" severity failure;
                if packet.pc=x"8000000C" then
                    assert older_resolved and packet.target=x"80000018"
                        report "Retired older branch target mismatch" severity failure;
                    older_target<=true;
                    report "Physical squash older retirement trained correct target";
                end if;
            end if;
        end procedure;
    begin
        if rising_edge(clk) and core_rst='1' then
            observe(first); observe(second);
        end if;
    end process;

    process
        alias commit0 is << signal .tb_talos_branch_squash.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_branch_squash.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_branch_squash.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_branch_squash.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_branch_squash.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_branch_squash.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_branch_squash.cpu.cdb_bus : cdb_bus_t >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1):=(others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1):=(others=>false);
        variable n : natural:=0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest, tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 then
                assert n<expected'length report "Unexpected nonzero destination after complete program" severity failure;
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert dest=expected_regs(n) and written(tag) and values(tag)=expected(n)
                    report "Physical squash retirement x" & integer'image(dest) & " got " &
                        to_hstring(values(tag)) & " expected x" & integer'image(expected_regs(n)) &
                        " = " & to_hstring(expected(n)) severity failure;
                report "Physical squash retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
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
