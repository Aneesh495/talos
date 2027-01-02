library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_irq_csr is end entity;
architecture sim of tb_talos_irq_csr is
    signal clk : std_logic := '0';
    signal rst_n, core_rst, software_irq : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal done, requested, deferred : boolean := false;
    signal redirects, scratch_writes : natural := 0;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Enable machine software interrupts. Assert the pending source while
    -- CSRRW mscratch owns the serialized CSR execution boundary.
    constant program : words_t(0 to 36) := (
        0=>x"08008693", 1=>x"30569073",  -- mtvec = base+0x80
        2=>x"00800113", 3=>x"30411073",  -- mie.MSIE
        4=>x"30046073", 5=>x"03500193",  -- global MIE, x3=0x35
        6=>x"34019273",                  -- csrrw x4,mscratch,x3
        7=>x"340022F3", 8=>x"00128313",  -- read committed scratch; add one
        9=>x"301023F3", 10=>x"30101473", 11=>x"301FE4F3", -- misa read, overwrite, set
        12=>x"301FF573", 13=>x"301025F3", -- clear, read back
        14=>x"0000006F",
        32=>x"342028F3", 33=>x"34102973", 34=>x"343029F3",
        35=>x"07700A13", 36=>x"30200073",
        others=>x"00000013");
    constant expected_regs : regnums_t := (1,13,2,3,4,17,18,19,20,5,6,7,8,9,10,11);
    constant expected : words_t := (x"80000000", x"80000080", x"00000008",
        x"00000035", x"00000000", x"80000003", x"8000001C", x"00000000",
        x"00000077", x"00000035", x"00000036",
        x"40001100", x"40001100", x"40001100", x"40001100", x"40001100");
begin
    clk <= not clk after 5 ns;
    fabric_m <= core_m when core_rst='1' else host_m;
    core_s <= fabric_s when core_rst='1' else AXI4_S2M_INIT;
    cpu : entity work.talos_core port map(clk=>clk,rst_n=>core_rst,ext_int=>'0',
        timer_int=>'0',sw_int=>software_irq,m_axi_m2s=>core_m,m_axi_s2m=>core_s);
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
        assert done and requested and deferred
            report "Physical CSR interrupt did not reach all checkpoints" severity failure;
        assert redirects=2 and scratch_writes=1
            report "Expected one software trap, one MRET and one scratch write" severity failure;
        for i in 0 to 8 loop tick; end loop;
        report "[PASS] tb_talos_irq_csr software IRQ defers CSR ownership and resumes committed scratch state";
        stop;
    end process;

    process
        alias csr_enable is << signal .tb_talos_irq_csr.cpu.csr_write_en : std_logic >>;
        alias csr_pending is << signal .tb_talos_irq_csr.cpu.csr_pending : std_logic >>;
        alias pkt is << signal .tb_talos_irq_csr.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias redirect is << signal .tb_talos_irq_csr.cpu.trap_redir_val : std_logic >>;
        alias target is << signal .tb_talos_irq_csr.cpu.trap_redir_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
    begin
        wait until core_rst='1';
        wait until csr_enable='1' and pkt.imm(11 downto 0)=x"340";
        requested<=true; software_irq<='1';
        report "Physical IRQ asserted during isolated mscratch write";
        wait for 1 ns;
        assert csr_pending='1' and redirect='0'
            report "Software IRQ escaped the pending CSR ownership boundary" severity failure;
        deferred<=true;
        wait until redirect='1';
        assert target=x"80000080" report "Software interrupt did not reach the handler" severity failure;
        wait until rising_edge(clk);
        software_irq<='0';
        wait;
    end process;

    process(clk)
        alias redirect is << signal .tb_talos_irq_csr.cpu.trap_redir_val : std_logic >>;
        alias target is << signal .tb_talos_irq_csr.cpu.trap_redir_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias csr_pending is << signal .tb_talos_irq_csr.cpu.csr_pending : std_logic >>;
        alias csr_enable is << signal .tb_talos_irq_csr.cpu.csr_write_en : std_logic >>;
        alias data is << signal .tb_talos_irq_csr.cpu.csr_write_data : std_logic_vector(XLEN-1 downto 0) >>;
        alias pkt is << signal .tb_talos_irq_csr.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            if csr_enable='1' and pkt.imm(11 downto 0)=x"340" then
                assert scratch_writes=0 and data=x"00000035" report "Duplicate or wrong scratch write" severity failure;
                scratch_writes<=scratch_writes+1;
                report "Physical IRQ mscratch bank write 00000035";
            end if;
            if redirect='1' then
                if redirects=0 then
                    assert requested and deferred and csr_pending='0' and scratch_writes=1 and target=x"80000080"
                        report "Software interrupt did not follow completed CSR execution" severity failure;
                    report "Physical IRQ software trap redirect " & to_hstring(target);
                elsif redirects=1 then
                    assert target=x"8000001C" report "MRET did not resume after completed CSRRW" severity failure;
                    report "Physical IRQ software MRET redirect " & to_hstring(target);
                else
                    assert false report "Unexpected additional software interrupt or trap" severity failure;
                end if;
                redirects<=redirects+1;
            end if;
        end if;
    end process;

    process
        alias commit0 is << signal .tb_talos_irq_csr.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_irq_csr.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_irq_csr.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_irq_csr.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_irq_csr.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_irq_csr.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_irq_csr.cpu.cdb_bus : cdb_bus_t >>;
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
