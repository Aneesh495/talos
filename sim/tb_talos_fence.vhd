library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_fence is end entity;
architecture sim of tb_talos_fence is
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
    constant program : words_t := (x"10008113", x"18008193", x"00012283", x"0330000F",
        x"0001A303", x"00128393", x"00130413", x"00712223",
        x"0330000F", x"00412483", x"0000006F");
    constant first_line : words_t := (x"11223344",x"00000000",x"00000000",x"00000000",
        x"00000000",x"00000000",x"00000000",x"00000000");
    constant second_line : words_t := (x"55667788",x"00000000",x"00000000",x"00000000",
        x"00000000",x"00000000",x"00000000",x"00000000");
    constant expected : words_t := (x"80000000",x"80000100",x"80000180",
        x"11223344",x"55667788",x"11223345",x"55667789",x"11223345");
    type regs_t is array(natural range <>) of natural;
    constant dest_regs : regs_t := (1,2,3,5,6,7,8,9);
    signal two_fences, two_loads : boolean := false;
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
        preload(x"80000100",first_line);
        preload(x"80000180",second_line);
        core_rst<='1';
        for k in 0 to 2400 loop exit when done; tick; end loop;
        assert done and two_fences and two_loads report "Fence program did not retire ordered loads" severity failure;
        report "[PASS] tb_talos_fence physical loads and committed store ordered by two fences";
        stop;
    end process;

    process
        alias alloc0 is << signal .tb_talos_fence.cpu.rob_alloc_val0 : std_logic >>;
        alias alloc1 is << signal .tb_talos_fence.cpu.rob_alloc_val1 : std_logic >>;
        alias empty is << signal .tb_talos_fence.cpu.rob_empty : std_logic >>;
        alias pending_store is << signal .tb_talos_fence.cpu.store_pending : std_logic >>;
        alias renamed is << signal .tb_talos_fence.cpu.rename_bundle : rename_bundle_t >>;
        alias issue is << signal .tb_talos_fence.cpu.rs_mem_iss_val : std_logic >>;
        alias mem_packet is << signal .tb_talos_fence.cpu.rs_mem_iss_pkt : rename_pkt_t >>;
        alias commit0 is << signal .tb_talos_fence.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_fence.cpu.commit_val1 : std_logic >>;
        alias pc0 is << signal .tb_talos_fence.cpu.commit_pc0 : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias pc1 is << signal .tb_talos_fence.cpu.commit_pc1 : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        variable older_load_retired, older_store_retired : boolean := false;
        variable fence1_retired, fence2_retired : boolean := false;
        variable first_younger, second_younger : boolean := false;
        procedure observe_commit(valid : std_logic; pc : std_logic_vector) is
        begin
            if valid='1' then
                case pc is
                    when x"80000008" => older_load_retired:=true;
                    when x"8000001C" => older_store_retired:=true;
                    when x"8000000C" => fence1_retired:=true; report "Physical fence 1 retired";
                    when x"80000020" => fence2_retired:=true; report "Physical fence 2 retired";
                    when others => null;
                end case;
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if core_rst='1' then
            -- Commit outputs and the already-drained ROB can be observed
            -- on the same clock edge as isolated allocation. Account for
            -- the accepted retirement before testing the fence boundary.
            observe_commit(commit0,pc0); observe_commit(commit1,pc1);
            if (alloc0='1' and (renamed(0).pc=x"8000000C" or renamed(0).pc=x"80000020")) or
               (alloc1='1' and (renamed(1).pc=x"8000000C" or renamed(1).pc=x"80000020")) then
                assert alloc0='1' and alloc1='0' and empty='1' and pending_store='0'
                    report "Physical fence dispatched before all older work drained, or was not isolated" severity failure;
                if renamed(0).pc=x"8000000C" then
                    assert older_load_retired report "Fence 1 allocated before older load retired" severity failure;
                else
                    assert older_store_retired report "Fence 2 allocated before older store retired" severity failure;
                end if;
                report "Physical fence allocated alone " & to_hstring(renamed(0).pc);
            end if;
            if issue='1' and mem_packet.pc=x"80000010" then
                assert older_load_retired and fence1_retired report "Younger cold load issued before fence 1 retired" severity failure;
                first_younger:=true; report "Physical younger load 1 issued";
            elsif issue='1' and mem_packet.pc=x"80000024" then
                assert older_store_retired and fence2_retired and pending_store='0'
                    report "Younger reload issued before fence 2 retired or store publication" severity failure;
                second_younger:=true; report "Physical younger load 2 issued";
            end if;
            if fence1_retired and fence2_retired then two_fences<=true; end if;
            if first_younger and second_younger then two_loads<=true; end if;
        end if;
    end process;

    process
        alias commit0 is << signal .tb_talos_fence.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_fence.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_fence.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_fence.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_fence.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_fence.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_fence.cpu.cdb_bus : cdb_bus_t >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 and n<expected'length then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert dest=dest_regs(n) and written(tag) report "Unexpected memory retirement register x" & integer'image(dest) & " tag " & integer'image(tag) & " expected x" & integer'image(dest_regs(n)) severity failure;
                assert values(tag)=expected(n)
                    report "Fence retirement x" & integer'image(dest) & " got " & to_hstring(values(tag))
                         & " expected " & to_hstring(expected(n)) severity failure;
                report "Fence retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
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
