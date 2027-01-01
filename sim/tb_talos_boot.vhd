library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_boot is end entity;
architecture sim of tb_talos_boot is
    signal clk : std_logic := '0';
    signal rst_n, core_rst : std_logic := '0';
    signal core_m, host_m, fabric_m : axi4_m2s_t := AXI4_M2S_INIT;
    signal core_s, fabric_s : axi4_s2m_t;
    signal ram_m : axi4_m2s_t;
    signal ram_s : axi4_s2m_t;
    signal rom_m, uart_m, timer_m : axil_m2s_t;
    signal rom_s : axil_s2m_t;
    signal boot_fetch, done : boolean := false;
    signal branch_seen : std_logic_vector(5 downto 0) := (others=>'0');
    signal predicted_backedge : boolean := false;
    signal csr_writes : natural := 0;
    signal counter_writes : natural := 0;
    signal trap_csr_writes : natural := 0;
    signal trap_redirects : natural := 0;
    type words_t is array(natural range <>) of std_logic_vector(31 downto 0);
    type regnums_t is array(natural range <>) of natural;
    -- Literal RV32I image, crossing the physical BRAM cache-line boundary.
    -- The three skipped instructions write x31, x30, x29 if flushed incorrectly.
    constant program : words_t := (x"00508113", x"00000013", x"00700193", x"00310233",
        x"00420463", x"06300F93", x"008002EF", x"06300F13",
        x"00428313", x"00319463", x"00130393", x"01830467",
        x"06300E93", x"00000013", x"00240493", x"00000013",
        x"00300513", x"00000593", x"00258593", x"FFF50513",
        x"FE051CE3", x"00158613", x"00000013", x"00000013",
        -- Machine scratch CSR: register/immediate operations and a skipped write.
        x"03500113", x"340111F3", x"34002273", x"340162F3",
        x"34027373", x"00000463", x"34001FF3", x"340023F3",
        x"340064F3", x"34003573", x"34001073", x"34002473",
        x"00000013", x"00000013",
        -- Explicit machine trap vector in physical BRAM, then two fault paths.
        x"0D008693", x"30569073", x"00000073", x"05500713",
        x"00100073", x"06600793", x"0400006F", x"00000013",
        x"00000013", x"00000013", x"00000013", x"00000013",
        x"00000013", x"00000013",
        -- Handler at 0x800000D0: capture cause, PC, tval and advance mepc.
        x"342028F3", x"34102973", x"343029F3", x"00490A13",
        x"341A1073", x"30200073", x"00000013", x"00000013",
        x"07700813",
        -- Unsupported CSR read, forbidden read-only write, then two legal reads.
        x"7FF02C73", x"C0001C73", x"C0002AF3", x"C0006B73", x"08800B93",
        -- Read both aliases, with two intervening x0 instructions.
        x"B0202CF3", x"00000013", x"00000013", x"C0202D73", x"09900D93",
        -- Explicit machine counter writes, read-before-write, low-half carry.
        x"B821D073", x"B8202E73", x"B023D073", x"C0202C73", x"00000013", x"C0202C73",
        x"B0201C73", x"C0202C73", x"B8202E73", x"FFF00C13", x"B02C1073", x"00000013",
        x"B8202E73", x"B0202C73", x"B802D073", x"B8002E73", x"FFE00C13", x"B00C1073",
        x"B8002E73", x"B0002C73", x"0AA00D93", x"00000013");
    constant expected_regs : regnums_t := (1,2,3,4,5,6,7,8,9,10,11,11,10,11,10,11,10,12,2,3,4,5,6,7,9,10,8,
        13,17,18,19,20,14,17,18,19,20,15,16,17,18,19,20,17,18,19,20,21,22,23,25,26,27,
        28,24,24,24,24,28,24,28,24,28,24,28,24,27);
    constant expected : words_t := (x"80000000", x"80000005", x"00000007", x"8000000C",
        x"8000001C", x"80000020", x"80000021", x"80000030", x"80000032",
        x"00000003", x"00000000", x"00000002", x"00000002",
        x"00000004", x"00000001", x"00000006", x"00000000", x"00000007",
        x"00000035", x"00000000", x"00000035", x"00000035",
        x"00000037", x"00000033", x"00000033", x"00000033", x"00000000",
        x"800000D0", x"0000000B", x"800000A0", x"00000000", x"800000A4",
        x"00000055", x"00000003", x"800000A8", x"00000000", x"800000AC",
        x"00000066", x"00000077",
        x"00000002", x"800000F4", x"00000000", x"800000F8",
        x"00000002", x"800000F8", x"00000000", x"800000FC",
        x"00000000", x"00000000", x"00000088", x"00000000", x"00000000", x"00000099",
        x"00000003", x"00000007", x"00000009", x"0000000A", x"00000000", x"00000003",
        x"FFFFFFFF", x"00000004", x"00000001", x"00000005", x"FFFFFFFE", x"00000006",
        x"00000000", x"000000AA");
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
        assert fabric_s.awready='1' report "Preboot AW timed out" severity failure;
        tick; host_m.awvalid<='0';
        for n in program'range loop
            host_m.wdata<=program(n); host_m.wstrb<="1111"; host_m.wvalid<='1';
            if n=program'high then host_m.wlast<='1'; end if;
            wait for 1 ns;
            for i in 0 to 30 loop exit when fabric_s.wready='1'; tick; end loop;
            assert fabric_s.wready='1' report "Preboot W timed out" severity failure;
            tick; host_m.wvalid<='0'; tick;
        end loop;
        for i in 0 to 30 loop exit when fabric_s.bvalid='1'; tick; end loop;
        assert fabric_s.bvalid='1' and fabric_s.bid=x"A" and fabric_s.bresp=AXI4_RESP_OKAY
            report "Preboot write not acknowledged" severity failure;
        host_m.bready<='1'; tick; host_m<=AXI4_M2S_INIT; tick; core_rst<='1';
        for i in 0 to 3500 loop exit when done; tick; end loop;
        assert done and boot_fetch report "Boot did not retire the physical BRAM branch/CSR program" severity failure;
        assert branch_seen="111111" report "Missing physical BRAM branch resolution" severity failure;
        assert predicted_backedge report "Backward BNE never exercised a taken front-end prediction" severity failure;
        assert csr_writes=4 report "CSR write count: read-only or wrong-path operation wrote the bank" severity failure;
        assert counter_writes=6 report "Expected six machine counter write strobes" severity failure;
        assert trap_csr_writes=5 report "Expected mtvec and four mepc writes" severity failure;
        assert trap_redirects=8 report "Expected exactly four trap and four MRET redirects" severity failure;
        for i in 0 to 5 loop tick; end loop;
        report "[PASS] tb_talos_boot physical BRAM branch targets and machine counter writes, carry and exact architectural retirement";
        stop;
    end process;
    process(clk)
        alias issue is << signal .tb_talos_boot.cpu.rs_alu_iss_val0 : std_logic >>;
        alias pkt is << signal .tb_talos_boot.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias src is << signal .tb_talos_boot.cpu.prf_rdata0 : std_logic_vector(XLEN-1 downto 0) >>;
        alias redirect is << signal .tb_talos_boot.cpu.br_mispred_val : std_logic >>;
        alias target is << signal .tb_talos_boot.cpu.br_mispred_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias actual_target is << signal .tb_talos_boot.cpu.br_act_target : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias taken is << signal .tb_talos_boot.cpu.br_act_taken : std_logic >>;
        alias link is << signal .tb_talos_boot.cpu.br_link_val : std_logic_vector(XLEN-1 downto 0) >>;
        alias accepted is << signal .tb_talos_boot.cpu.u_front.fetch_accept : std_logic >>;
        alias predicted is << signal .tb_talos_boot.cpu.u_front.pred_taken : std_logic >>;
        alias fpc is << signal .tb_talos_boot.cpu.u_front.fetch_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias bundle is << signal .tb_talos_boot.cpu.u_front.buf_in_bundle : fetch_bundle_t >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            if accepted='1' and predicted='1' then
                assert bundle(0).valid='1' and bundle(1).valid='0'
                    report "Taken lane-zero prediction enqueued its fall-through word" severity failure;
                if fpc=x"80000050" then
                    predicted_backedge<=true;
                    report "Accepted predicted backedge without fall-through lane";
                end if;
            end if;
            if issue='1' and (pkt.is_branch='1' or pkt.is_jump='1') then
                report "Boot branch issued at " & to_hstring(pkt.pc) & " source " & to_hstring(src) &
                    " target " & to_hstring(actual_target) & " taken " & std_logic'image(taken);
                case pkt.pc is
                    when x"80000010" =>
                        assert taken='1' and actual_target=x"80000018" report "BEQ wrong direction/target" severity failure;
                        branch_seen(0)<='1';
                    when x"80000018" =>
                        assert taken='1' and actual_target=x"80000020" and link=x"8000001C"
                            report "JAL wrong direction/target/link" severity failure;
                        branch_seen(1)<='1';
                    when x"80000024" =>
                        assert taken='0' and actual_target=x"8000002C" report "BNE wrong direction/target" severity failure;
                        branch_seen(2)<='1';
                    when x"8000002C" =>
                        assert taken='1' and actual_target=x"80000038" and link=x"80000030"
                            report "JALR wrong direction/target/link" severity failure;
                        branch_seen(3)<='1';
                    when x"80000050" =>
                        assert actual_target=x"80000048" report "Backward BNE wrong target" severity failure;
                        if taken='1' then branch_seen(4)<='1'; else branch_seen(5)<='1'; end if;
                    when others => null;
                end case;
            end if;
            if redirect='1' then report "Boot redirect " & to_hstring(target); end if;
            if core_m.arvalid='1' and core_s.arready='1' then report "Boot AR " & to_hstring(core_m.araddr); end if;
            if core_m.arvalid='1' and core_s.arready='1' and core_m.araddr=x"80000000" then
                assert core_m.arlen=x"07" severity failure;
                boot_fetch<=true;
            end if;
        end if;
    end process;
    process(clk)
        alias redirect is << signal .tb_talos_boot.cpu.trap_redir_val : std_logic >>;
        alias target is << signal .tb_talos_boot.cpu.trap_redir_pc : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
    begin
        if rising_edge(clk) and core_rst='1' and redirect='1' then
            case trap_redirects is
                when 0 => assert target=x"800000D0" report "ECALL redirect mismatch" severity failure;
                when 1 => assert target=x"800000A4" report "First MRET redirect mismatch" severity failure;
                when 2 => assert target=x"800000D0" report "EBREAK redirect mismatch" severity failure;
                when 3 => assert target=x"800000AC" report "Second MRET redirect mismatch" severity failure;
                when 4 => assert target=x"800000D0" report "Unsupported CSR trap redirect mismatch" severity failure;
                when 5 => assert target=x"800000F8" report "Third MRET redirect mismatch" severity failure;
                when 6 => assert target=x"800000D0" report "Read-only CSR trap redirect mismatch" severity failure;
                when 7 => assert target=x"800000FC" report "Fourth MRET redirect mismatch" severity failure;
                when others => assert false report "Additional trap redirect" severity failure;
            end case;
            trap_redirects<=trap_redirects+1;
        end if;
    end process;

    process(clk)
        alias enable is << signal .tb_talos_boot.cpu.csr_write_en : std_logic >>;
        alias data is << signal .tb_talos_boot.cpu.csr_write_data : std_logic_vector(XLEN-1 downto 0) >>;
        alias pkt is << signal .tb_talos_boot.cpu.rs_alu_iss_pkt0 : rename_pkt_t >>;
        alias pending is << signal .tb_talos_boot.cpu.csr_pending : std_logic >>;
        alias older_empty is << signal .tb_talos_boot.cpu.rob_empty : std_logic >>;
        alias alloc0 is << signal .tb_talos_boot.cpu.rob_alloc_val0 : std_logic >>;
        alias alloc1 is << signal .tb_talos_boot.cpu.rob_alloc_val1 : std_logic >>;
        alias renamed is << signal .tb_talos_boot.cpu.rename_bundle : rename_bundle_t >>;
    begin
        if rising_edge(clk) and core_rst='1' then
            if alloc0='1' and renamed(0).is_csr='1' then
                assert older_empty='1' and alloc1='0' report "CSR dispatch was not isolated" severity failure;
            end if;
            if pending='1' then
                assert alloc0='0' and alloc1='0' report "Younger allocation while CSR pending" severity failure;
            end if;
            if enable='1' then
                if pkt.imm(11 downto 0)=x"340" then
                case csr_writes is
                    when 0 => assert pkt.imm(13 downto 12)="01" and data=x"00000035" severity failure;
                    when 1 => assert pkt.imm(13 downto 12)="10" and data=x"00000002" severity failure;
                    when 2 => assert pkt.imm(13 downto 12)="11" and data=x"00000004" severity failure;
                    when 3 => assert pkt.imm(13 downto 12)="01" and data=x"00000000" severity failure;
                    when others => assert false report "Extra CSR write" severity failure;
                end case;
                csr_writes<=csr_writes+1;
                elsif pkt.imm(11 downto 0)=x"B82" or pkt.imm(11 downto 0)=x"B02" or
                      pkt.imm(11 downto 0)=x"B80" or pkt.imm(11 downto 0)=x"B00" then
                    assert pkt.imm(13 downto 12)="01" report "Unexpected counter write operation" severity failure;
                    case counter_writes is
                        when 0 => assert pkt.imm(11 downto 0)=x"B82" and data=x"00000003" severity failure;
                        when 1 => assert pkt.imm(11 downto 0)=x"B02" and data=x"00000007" severity failure;
                        when 2 => assert pkt.imm(11 downto 0)=x"B02" and data=x"00000000" severity failure;
                        when 3 => assert pkt.imm(11 downto 0)=x"B02" and data=x"FFFFFFFF" severity failure;
                        when 4 => assert pkt.imm(11 downto 0)=x"B80" and data=x"00000005" severity failure;
                        when 5 => assert pkt.imm(11 downto 0)=x"B00" and data=x"FFFFFFFE" severity failure;
                        when others => assert false report "Unexpected extra counter write" severity failure;
                    end case;
                    counter_writes<=counter_writes+1;
                else
                    assert pkt.imm(13 downto 12)="01" report "Unexpected trap CSR operation" severity failure;
                    case trap_csr_writes is
                        when 0 => assert pkt.imm(11 downto 0)=x"305" and data=x"800000D0" severity failure;
                        when 1 => assert pkt.imm(11 downto 0)=x"341" and data=x"800000A4" severity failure;
                        when 2 => assert pkt.imm(11 downto 0)=x"341" and data=x"800000AC" severity failure;
                        when 3 => assert pkt.imm(11 downto 0)=x"341" and data=x"800000F8" severity failure;
                        when 4 => assert pkt.imm(11 downto 0)=x"341" and data=x"800000FC" severity failure;
                        when others => assert false report "Unexpected extra trap CSR write" severity failure;
                    end case;
                    trap_csr_writes<=trap_csr_writes+1;
                end if;
            end if;
        end if;
    end process;

    process
        alias commit0 is << signal .tb_talos_boot.cpu.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_boot.cpu.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_boot.cpu.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_boot.cpu.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_boot.cpu.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_boot.cpu.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_boot.cpu.cdb_bus : cdb_bus_t >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others=>(others=>'0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others=>false);
        variable n : natural := 0;
        variable first_cycle : unsigned(31 downto 0) := (others=>'0');
        variable total_retired : natural := 0;
        variable first_instret : unsigned(31 downto 0) := (others=>'0');
        procedure check(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest,tag : natural;
        begin
            if valid='1' and unsigned(arch)/=0 then
                assert unsigned(arch)<29 report "Wrong-path architectural register retired" severity failure;
            end if;
            if valid='1' and unsigned(arch)/=0 and n<expected'length then
                dest:=to_integer(unsigned(arch)); tag:=to_integer(unsigned(phys));
                assert dest=expected_regs(n) and written(tag) report "Unexpected boot retirement register x" & integer'image(dest) & " tag " & integer'image(tag) & " expected x" & integer'image(expected_regs(n)) severity failure;
                if dest=21 then
                    assert unsigned(values(tag))>0 report "cycle read must be positive" severity failure;
                    first_cycle:=unsigned(values(tag));
                elsif dest=22 then
                    assert unsigned(values(tag))>first_cycle report "cycle reads must increase" severity failure;
                elsif dest=25 or dest=26 then
                    assert unsigned(values(tag))=to_unsigned(total_retired,32)
                        report "instret did not count exact prior architectural retirements: got " &
                            to_hstring(values(tag)) & " expected " & integer'image(total_retired) severity failure;
                    if dest=25 then first_instret:=unsigned(values(tag));
                    else assert unsigned(values(tag))=first_instret+3
                        report "instret failed to count two intervening x0 instructions and first read" severity failure;
                    end if;
                elsif n=expected'length-2 then
                    assert dest=24 and unsigned(values(tag))>0 and unsigned(values(tag))<1000
                        report "mcycle low half failed to increment after explicit carry" severity failure;
                else
                    assert values(tag)=expected(n)
                    report "Boot retirement x" & integer'image(dest) & " got " & to_hstring(values(tag))
                         & " expected " & to_hstring(expected(n)) severity failure;
                end if;
                report "Boot retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
                n:=n+1;
            end if;
            if valid='1' then total_retired:=total_retired+1; end if;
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
