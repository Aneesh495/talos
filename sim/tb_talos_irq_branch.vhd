library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_irq_branch is end entity;
architecture sim of tb_talos_irq_branch is
    signal clk : std_logic := '0';
    signal rst_n, core_rst, external_irq : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done, requested, deferred, branch_seen : boolean := false;
    signal redirects : natural := 0;
    signal resumed_history_seen : boolean := false;
    signal trained_before, trained_after : boolean := false;
    signal target_before,target_after : boolean := false;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Literal physical BRAM image. Enable machine external IRQ then
    -- resolve a positively taken forward BEQ. Assert the interrupt during
    -- the actual recovery pulse, before the target instruction can retire.
    constant program : words_t(0 to 36) := (
        0=>x"08008693", 1=>x"30569073",   -- mtvec = base+0x80
        2=>x"00001137", 3=>x"80010113",   -- x2=0x800, mie.MEIE
        4=>x"30411073", 5=>x"30046073",   -- global MIE
        6=>x"00100193", 7=>x"00318663",   -- x3=1; branch to 0x80000028
        8=>x"06300E93", 9=>x"06300F13",   -- wrong path x29/x30
        10=>x"00001463",                 -- BNE x0,x0,+8: not taken after MRET
        11=>x"00218213", 12=>x"00120293", 13=>x"00128313",
        14=>x"0000006F",
        32=>x"342028F3", 33=>x"34102973", 34=>x"343029F3",
        35=>x"07700A13", 36=>x"30200073",
        others=>x"00000013");
    constant expected_regs : regnums_t := (1,13,2,2,3,17,18,19,20,4,5,6);
    constant expected : words_t := (x"80000000", x"80000080", x"00001000",
        x"00000800", x"00000001", x"8000000B", x"80000028", x"00000000",
        x"00000077", x"00000003", x"00000004", x"00000005");
begin
    clk <= not clk after 5 ns;
    fabric_m <= core_m when core_rst='1' else host_m;
    core_s <= fabric_s when core_rst='1' else AXI4_S2M_INIT;
    cpu : entity work.talos_core port map(clk=>clk,rst_n=>core_rst,ext_int=>external_irq,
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
        assert fabric_s.awready='1' report "IRQ preboot AW timed out" severity failure;
        tick; host_m.awvalid<='0';
        for n in program'range loop
            host_m.wdata<=program(n); host_m.wstrb<="1111"; host_m.wvalid<='1';
            if n=program'high then host_m.wlast<='1'; end if;
            wait for 1 ns;
            for i in 0 to 30 loop exit when fabric_s.wready='1'; tick; end loop;
            assert fabric_s.wready='1' report "IRQ preboot W timed out" severity failure;
            tick; host_m.wvalid<='0'; tick;
        end loop;
        for i in 0 to 30 loop exit when fabric_s.bvalid='1'; tick; end loop;
        assert fabric_s.bvalid='1' and fabric_s.bid=x"A" and fabric_s.bresp=AXI4_RESP_OKAY
            report "IRQ preboot write not acknowledged" severity failure;
        host_m.bready<='1'; tick; host_m<=AXI4_M2S_INIT; tick; core_rst<='1';
        for i in 0 to 2500 loop exit when done; tick; end loop;
        assert done and requested and deferred and branch_seen and resumed_history_seen and trained_before and trained_after and target_before and target_after
            report "Physical branch interrupt did not reach all checkpoints" severity failure;
        assert redirects=2 report "Expected one external trap and one MRET redirect" severity failure;
        for i in 0 to 8 loop tick; end loop;
        report "[PASS] tb_talos_irq_branch external IRQ defers branch recovery, exact resolved target and resumed registers";
        stop;
    end process;

    process
        alias branch_redirect is << signal .tb_talos_irq_branch.cpu.br_mispred_val : std_logic >>;
        alias branch_target is << signal .tb_talos_irq_branch.cpu.br_mispred_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias redirect is << signal .tb_talos_irq_branch.cpu.trap_redir_val : std_logic >>;
        alias target is << signal .tb_talos_irq_branch.cpu.trap_redir_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
    begin
        wait until core_rst='1';
        wait until branch_redirect='1' and branch_target=x"80000028";
        branch_seen<=true; requested<=true; external_irq<='1';
        report "Physical IRQ asserted during taken-branch recovery to 80000028";
        wait for 1 ns;
        assert branch_redirect='1' and redirect='0'
            report "External IRQ escaped the pending branch recovery" severity failure;
        deferred<=true;
        wait until redirect='1';
        assert target=x"80000080" report "External interrupt did not reach the handler" severity failure;
        wait until rising_edge(clk);
        external_irq<='0';
        wait;
    end process;

    process(clk)
        alias redirect is << signal .tb_talos_irq_branch.cpu.trap_redir_val : std_logic >>;
        alias target is << signal .tb_talos_irq_branch.cpu.trap_redir_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias branch_redirect is << signal .tb_talos_irq_branch.cpu.br_mispred_val : std_logic >>;
    begin
        if rising_edge(clk) and core_rst='1' and redirect='1' then
            if redirects=0 then
                assert requested and deferred and branch_seen and branch_redirect='0' and target=x"80000080"
                    report "External interrupt did not follow completed branch recovery" severity failure;
                report "Physical IRQ external trap redirect " & to_hstring(target);
            elsif redirects=1 then
                assert target=x"80000028" report "MRET used fall-through instead of resolved branch target" severity failure;
                report "Physical IRQ external MRET redirect " & to_hstring(target);
            else
                assert false report "Unexpected additional external interrupt or trap" severity failure;
            end if;
            redirects<=redirects+1;
        end if;
    end process;

    process(clk)
        alias resolved is << signal .tb_talos_irq_branch.cpu.br_resolved : std_logic >>;
        alias packet is << signal .tb_talos_irq_branch.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias actual_taken is << signal .tb_talos_irq_branch.cpu.br_act_taken : std_logic >>;
    begin
        if rising_edge(clk) and core_rst='1' and redirects=2 and
           resolved='1' and packet.pc=x"80000028" then
            assert packet.is_branch='1' and actual_taken='0' severity failure;
            assert unsigned(packet.pred_ghr)=1
                report "Resumed branch lost the committed pre-interrupt taken history" severity failure;
            resumed_history_seen<=true;
        end if;
    end process;

    process(clk)
        alias first_valid is << signal .tb_talos_irq_branch.cpu.u_front.retire_branch0 : std_logic >>;
        alias second_valid is << signal .tb_talos_irq_branch.cpu.u_front.retire_branch1 : std_logic >>;
        alias first_pc is << signal .tb_talos_irq_branch.cpu.u_front.retire_pc0 : std_logic_vector(31 downto 0) >>;
        alias second_pc is << signal .tb_talos_irq_branch.cpu.u_front.retire_pc1 : std_logic_vector(31 downto 0) >>;
        alias first_ghr is << signal .tb_talos_irq_branch.cpu.u_front.retire_ghr0 : std_logic_vector(9 downto 0) >>;
        alias second_ghr is << signal .tb_talos_irq_branch.cpu.u_front.retire_ghr1 : std_logic_vector(9 downto 0) >>;
        alias first_taken is << signal .tb_talos_irq_branch.cpu.u_front.retire_taken0 : std_logic >>;
        alias second_taken is << signal .tb_talos_irq_branch.cpu.u_front.retire_taken1 : std_logic >>;
        procedure observe(valid : std_logic; pc : std_logic_vector(31 downto 0);
                          history : std_logic_vector(9 downto 0); taken : std_logic) is
        begin
            if valid='1' then
                case pc is
                    when x"8000001C" =>
                        assert unsigned(history)=0 and taken='1' report "First actual retirement training key mismatch" severity failure;
                        trained_before<=true;
                    when x"80000028" =>
                        assert redirects=2 and unsigned(history)=1 and taken='0'
                            report "Post-MRET retirement training key mismatch" severity failure;
                        trained_after<=true;
                    when others =>
                        assert false report "Unexpected conditional retirement training packet" severity failure;
                end case;
            end if;
        end procedure;
    begin
        if rising_edge(clk) and core_rst='1' then
            observe(first_valid,first_pc,first_ghr,first_taken);
            observe(second_valid,second_pc,second_ghr,second_taken);
        end if;
    end process;

    process(clk)
        alias first is << signal .tb_talos_irq_branch.cpu.u_front.retire_btb0 : btb_update_t >>;
        alias second is << signal .tb_talos_irq_branch.cpu.u_front.retire_btb1 : btb_update_t >>;
        procedure observe(packet : btb_update_t) is
        begin
            if packet.valid='1' then
                if packet.pc=x"8000001C" then
                    assert packet.target=x"80000028" report "Taken branch target packet mismatch" severity failure;
                    target_before<=true;
                elsif packet.pc=x"80000028" then
                    assert redirects=2 and packet.target=x"80000030"
                        report "Not-taken branch target was replaced by fall-through PC" severity failure;
                    target_after<=true;
                end if;
            end if;
        end procedure;
    begin
        if rising_edge(clk) and core_rst='1' then
            observe(first);observe(second);
        end if;
    end process;

    process
        alias commit0 is << signal .tb_talos_irq_branch.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_irq_branch.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_irq_branch.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_irq_branch.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_irq_branch.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_irq_branch.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_irq_branch.cpu.cdb_bus : cdb_bus_t >>;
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
                    report "Physical IRQ retirement x" & integer'image(dest) & " got " &
                        to_hstring(values(tag)) & " expected x" & integer'image(expected_regs(n)) &
                        " = " & to_hstring(expected(n)) severity failure;
                report "Physical IRQ retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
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
