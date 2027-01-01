library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_irq_boot is end entity;
architecture sim of tb_talos_irq_boot is
    signal clk : std_logic := '0';
    signal rst_n, core_rst, timer_irq : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done, requested, deferred, warm_read : boolean := false;
    signal store_retire_count, store_write_count, redirects : natural := 0;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- ROM first establishes x1=0x80000000 and jumps to the BRAM image.
    -- The program enables machine timer IRQ, loads the data line, then
    -- stores 0x55. The fixture asserts IRQ during the pending store.
    -- Its handler reads cause/epc/tval and returns without changing mepc.
    constant program : words_t(0 to 64) := (
        0=>x"08008693", 1=>x"30569073",  -- mtvec = base+0x80
        2=>x"08000113", 3=>x"30411073",  -- mie.MTIE
        4=>x"30046073",                   -- csrsi mstatus,8
        5=>x"10008193", 6=>x"0001A403",  -- x3=data base; warm load x8
        7=>x"05500213", 8=>x"0041A023",  -- store x4=0x55
        9=>x"0001A283", 10=>x"00128313", 11=>x"00130393",
        12=>x"0000006F",                   -- stop-loop
        32=>x"342028F3", 33=>x"34102973", 34=>x"343029F3",
        35=>x"07700A13", 36=>x"30200073",  -- no mepc increment
        64=>x"00000012",                   -- retained BRAM data word
        others=>x"00000013");
    constant expected_regs : regnums_t := (1,13,2,3,8,4,17,18,19,20,5,6,7);
    constant expected : words_t := (x"80000000", x"80000080", x"00000080",
        x"80000100", x"00000012", x"00000055",
        x"80000007", x"80000024", x"00000000", x"00000077",
        x"00000055", x"00000056", x"00000057");
begin
    clk <= not clk after 5 ns;
    fabric_m <= core_m when core_rst='1' else host_m;
    core_s <= fabric_s when core_rst='1' else AXI4_S2M_INIT;
    cpu : entity work.talos_core port map(clk=>clk,rst_n=>core_rst,ext_int=>'0',
        timer_int=>timer_irq,sw_int=>'0',m_axi_m2s=>core_m,m_axi_s2m=>core_s);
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
        assert done and requested and deferred and warm_read
            report "Physical interrupt program did not reach all checkpoints" severity failure;
        assert store_retire_count=1 and store_write_count=1 and redirects=2
            report "Physical interrupt duplicated/missed store or redirect" severity failure;
        for i in 0 to 8 loop tick; end loop;
        report "[PASS] tb_talos_irq_boot timer defers committed store, exact mepc and resumed register sequence";
        stop;
    end process;

    process(clk)
        alias pending is << signal .tb_talos_irq_boot.cpu.store_pending : std_logic >>;
        alias retired is << signal .tb_talos_irq_boot.cpu.retired_store : std_logic >>;
        alias write_val is << signal .tb_talos_irq_boot.cpu.u_mem.lsq_commit_wr_val : std_logic >>;
        alias write_adr is << signal .tb_talos_irq_boot.cpu.u_mem.lsq_commit_wr_adr : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias write_dat is << signal .tb_talos_irq_boot.cpu.u_mem.lsq_commit_wr_dat : std_logic_vector(XLEN-1 downto 0) >>;
        alias write_msk is << signal .tb_talos_irq_boot.cpu.u_mem.lsq_commit_wr_msk : std_logic_vector(3 downto 0) >>;
        alias redirect is << signal .tb_talos_irq_boot.cpu.trap_redir_val : std_logic >>;
        alias target is << signal .tb_talos_irq_boot.cpu.trap_redir_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            if ram_m.arvalid='1' and ram_s.arready='1' and ram_m.araddr=x"80000100" then
                assert ram_m.arlen=x"07" severity failure;
                warm_read<=true;
            end if;
            if pending='1' and not requested then
                assert warm_read report "Store reached dispatch before warm data line" severity failure;
                timer_irq<='1'; requested<=true;
                report "Physical IRQ asserted during serialized store";
            end if;
            if timer_irq='1' and pending='1' then
                deferred<=true;
                assert redirect='0' report "Timer escaped before committed store barrier" severity failure;
            end if;
            if retired='1' then
                assert store_retire_count=0 report "Duplicate architectural store retirement" severity failure;
                store_retire_count<=store_retire_count+1;
            end if;
            if write_val='1' then
                assert store_write_count=0 and write_adr=x"80000100" and write_dat=x"00000055" and write_msk="1111"
                    report "Committed cache write identity or count mismatch" severity failure;
                store_write_count<=store_write_count+1;
                report "Physical IRQ store cache write 80000100 = 00000055";
            end if;
            if redirect='1' then
                if redirects=0 then
                    assert requested and deferred and pending='0' and retired='0' and
                           store_retire_count=1 and store_write_count=1 and target=x"80000080"
                        report "Asynchronous trap was not after the committed cache write" severity failure;
                    timer_irq<='0';
                    report "Physical IRQ trap redirect " & to_hstring(target);
                elsif redirects=1 then
                    assert target=x"80000024" report "Asynchronous MRET resumed wrong PC" severity failure;
                    report "Physical IRQ MRET redirect " & to_hstring(target);
                else
                    assert false report "Unexpected additional interrupt or trap" severity failure;
                end if;
                redirects<=redirects+1;
            end if;
        end if;
    end process;

    process
        alias commit0 is << signal .tb_talos_irq_boot.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_irq_boot.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_irq_boot.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_irq_boot.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_irq_boot.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_irq_boot.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_irq_boot.cpu.cdb_bus : cdb_bus_t >>;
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
