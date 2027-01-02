-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Integration Testbench: CPU Core with Simulated AXI4 Memory Subsystem
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_core is
end entity tb_talos_core;

architecture sim of tb_talos_core is

    constant CLK_PERIOD : time := 10 ns;

    signal clk       : std_logic := '0';
    signal rst_n     : std_logic := '0';

    signal m_axi_m2s : axi4_m2s_t;
    signal m_axi_s2m : axi4_s2m_t;

    type words_t is array (natural range <>) of std_logic_vector(31 downto 0);
    -- RV32IM literal reference: dependencies, paired divisions and a second cache line.
    constant program : words_t := (
        x"00500093", x"00700113", x"002081B3", x"FFD18213",
        x"022082B3", x"0211C333", x"0221E3B3", x"00730433",
        x"022204B3", x"00848533",
        x"10002583", x"00458613", x"00062683", x"00168713",
        x"FE560783", x"00364803", x"00261883", x"00265903",
        x"12278983", x"15198A13", x"000A1A83",
        x"01EA2B03", x"03EA2B83", x"017B0C33",
        x"01862023", x"00062C83");
    constant expected : words_t := (
        x"00000005", x"00000007", x"0000000C", x"00000009",
        x"00000023", x"00000002", x"00000005", x"00000007",
        x"0000003F", x"00000046",
        x"00000118", x"0000011C", x"A1B2C3D4", x"A1B2C3D5",
        x"00000001", x"000000A1", x"FFFFA1B2", x"0000A1B2",
        x"FFFFFFF1", x"00000142", x"FFFF8123",
        x"00001234", x"00003456", x"0000468A", x"0000468A");

    function instruction_at(addr : unsigned(31 downto 0)) return std_logic_vector is
        variable offset : unsigned(31 downto 0);
    begin
        if addr >= x"00000100" and addr < x"00000120" then
            case to_integer(addr(4 downto 2)) is
                when 0 => return x"00000118";
                when 1 => return x"11223344";
                when 2 => return x"22334455";
                when 3 => return x"33445566";
                when 4 => return x"44556677";
                when 5 => return x"55667788";
                when 6 => return x"66778899";
                when others => return x"A1B2C3D4";
            end case;
        end if;
        if addr = x"00000120" then return x"F1807F04"; end if;
        if addr = x"00000140" then return x"81237F07"; end if;
        if addr = x"00000160" then return x"00001234"; end if;
        if addr = x"00000180" then return x"00003456"; end if;
        if addr >= x"00001000" and addr < x"00001068" then
            offset := addr - unsigned'(x"00001000");
            return program(to_integer(offset(6 downto 2)));
        end if;
        return x"00000013";
    end function;
    signal finished : boolean := false;
    signal data_refills : natural := 0;
    signal store_retired : boolean := false;
    signal cache_write_seen : boolean := false;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.talos_core
        port map (
            clk       => clk,
            rst_n     => rst_n,
            ext_int   => '0',
            timer_int => '0',
            sw_int    => '0',
            m_axi_m2s => m_axi_m2s,
            m_axi_s2m => m_axi_s2m
        );

    -- Simulated AXI4 Memory Responder
    process(clk, rst_n)
        variable beat_count : integer range 0 to 255 := 0;
        variable beat_addr : unsigned(31 downto 0) := (others => '0');
    begin
        if rst_n = '0' then
            m_axi_s2m.arready <= '1';
            m_axi_s2m.awready <= '1';
            m_axi_s2m.wready  <= '1';
            m_axi_s2m.bvalid  <= '0';
            m_axi_s2m.bresp   <= AXI4_RESP_OKAY;
            m_axi_s2m.bid     <= (others => '0');
            m_axi_s2m.rvalid  <= '0';
            m_axi_s2m.rdata   <= (others => '0');
            m_axi_s2m.rresp   <= AXI4_RESP_OKAY;
            m_axi_s2m.rlast   <= '0';
            m_axi_s2m.rid     <= (others => '0');
            beat_count        := 0;
            data_refills <= 0;
        elsif rising_edge(clk) then
            -- Read channel responder (burst generator for instruction fetches)
            if m_axi_m2s.arvalid = '1' and m_axi_s2m.arready = '1' then
                m_axi_s2m.rvalid <= '1';
                m_axi_s2m.rid    <= m_axi_m2s.arid;
                assert m_axi_s2m.rvalid = '0' report "AXI responder received overlapping burst" severity failure;
                beat_addr := unsigned(m_axi_m2s.araddr);
                if beat_addr = x"00000100" or beat_addr = x"00000120" or beat_addr = x"00000140" or
                   beat_addr = x"00000160" or beat_addr = x"00000180" then
                    data_refills <= data_refills + 1;
                    assert m_axi_m2s.arlen = x"07" report "Data refill must be eight words" severity failure;
                end if;
                m_axi_s2m.rdata <= instruction_at(beat_addr);
                m_axi_s2m.arready <= '0';
                beat_count       := to_integer(unsigned(m_axi_m2s.arlen));
                if beat_count = 0 then
                    m_axi_s2m.rlast <= '1';
                else
                    m_axi_s2m.rlast <= '0';
                end if;
            elsif m_axi_s2m.rvalid = '1' and m_axi_m2s.rready = '1' then
                if beat_count > 0 then
                    beat_count := beat_count - 1;
                    beat_addr := beat_addr + 4;
                    m_axi_s2m.rdata <= instruction_at(beat_addr);
                    if beat_count = 0 then
                        m_axi_s2m.rlast <= '1';
                    end if;
                else
                    m_axi_s2m.rvalid <= '0';
                    m_axi_s2m.rlast  <= '0';
                    m_axi_s2m.arready <= '1';
                end if;
            end if;

            -- Write channel responder
            if m_axi_m2s.awvalid = '1' and m_axi_m2s.wvalid = '1' then
                m_axi_s2m.bvalid <= '1';
                m_axi_s2m.bid    <= m_axi_m2s.awid;
            elsif m_axi_m2s.bready = '1' then
                m_axi_s2m.bvalid <= '0';
            end if;
        end if;
    end process;

    -- Observe architecturally retired destination tags, not speculative issue.
    -- The CDB monitor maintains a shadow physical register file, independent
    -- of the datapath, and checks values only when a real commit occurs.
    process
        alias commit0 is << signal .tb_talos_core.dut.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_core.dut.commit_val1 : std_logic >>;
        alias arch0 is << signal .tb_talos_core.dut.commit_rd_arch0 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias arch1 is << signal .tb_talos_core.dut.commit_rd_arch1 : std_logic_vector(ARCH_REG_BITS-1 downto 0) >>;
        alias phys0 is << signal .tb_talos_core.dut.commit_rd_phys0 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias phys1 is << signal .tb_talos_core.dut.commit_rd_phys1 : std_logic_vector(PHYS_REG_BITS-1 downto 0) >>;
        alias broadcasts is << signal .tb_talos_core.dut.cdb_bus : cdb_bus_t >>;
        variable values : words_t(0 to PHYS_REG_COUNT-1) := (others => (others => '0'));
        variable written : boolean_vector(0 to PHYS_REG_COUNT-1) := (others => false);
        variable count : natural := 0;

        procedure check_commit(valid : std_logic; arch, phys : std_logic_vector) is
            variable dest, tag : natural;
        begin
            if valid = '1' and unsigned(arch) /= 0 and count < expected'length then
                dest := to_integer(unsigned(arch));
                tag := to_integer(unsigned(phys));
                assert dest = count + 1
                    report "Retirement register mismatch: expected x" & integer'image(count+1) &
                           ", got x" & integer'image(dest) severity failure;
                if count=0 then
                    assert tag >= 64 report "First real CPU destination must use a high physical tag" severity failure;
                    report "First architectural retirement uses physical tag " & natural'image(tag);
                end if;
                assert written(tag) report "Retirement before destination value was broadcast" severity failure;
                assert values(tag) = expected(count)
                    report "Retirement value mismatch x" & integer'image(dest) &
                           ": actual " & to_hstring(values(tag)) &
                           ", expected " & to_hstring(expected(count)) severity failure;
                count := count + 1;
                report "Retired x" & integer'image(dest) & " = " & to_hstring(values(tag));
            end if;
        end procedure;
    begin
        wait until rising_edge(clk);
        if rst_n = '1' then
            for channel in broadcasts'range loop
                if broadcasts(channel).valid = '1' and unsigned(broadcasts(channel).phys_tag) /= 0 then
                    values(to_integer(unsigned(broadcasts(channel).phys_tag))) := broadcasts(channel).value;
                    written(to_integer(unsigned(broadcasts(channel).phys_tag))) := true;
                end if;
            end loop;
            check_commit(commit0, arch0, phys0);
            check_commit(commit1, arch1, phys1);
            if count = expected'length then
                finished <= true;
            end if;
        end if;
    end process;

    -- Retirement and cache-write receipts are separate: a forwarded load
    -- alone cannot prove the store reached the committed cache state.
    process
        alias commit0 is << signal .tb_talos_core.dut.commit_val0 : std_logic >>;
        alias commit1 is << signal .tb_talos_core.dut.commit_val1 : std_logic >>;
        alias store0 is << signal .tb_talos_core.dut.commit_is_store0 : std_logic >>;
        alias store1 is << signal .tb_talos_core.dut.commit_is_store1 : std_logic >>;
        alias write_val is << signal .tb_talos_core.dut.u_mem.lsq_commit_wr_val : std_logic >>;
        alias write_addr is << signal .tb_talos_core.dut.u_mem.lsq_commit_wr_adr : std_logic_vector(ADDR_WIDTH-1 downto 0) >>;
        alias write_data is << signal .tb_talos_core.dut.u_mem.lsq_commit_wr_dat : std_logic_vector(XLEN-1 downto 0) >>;
        alias write_mask is << signal .tb_talos_core.dut.u_mem.lsq_commit_wr_msk : std_logic_vector(3 downto 0) >>;
    begin
        wait until rising_edge(clk);
        if rst_n = '1' then
            if (commit0 = '1' and store0 = '1') or (commit1 = '1' and store1 = '1') then
                assert not store_retired report "Store retired more than once" severity failure;
                store_retired <= true;
                report "Retired store to warmed cache line";
            end if;
            if write_val = '1' then
                assert store_retired report "Store reached cache before retirement" severity failure;
                assert not cache_write_seen report "Duplicate cache write" severity failure;
                assert write_addr = x"0000011C" and write_data = x"0000468A" and write_mask = "1111"
                    report "Committed store address/data/mask mismatch" severity failure;
                cache_write_seen <= true;
                report "Committed cache write 0000011C = 0000468A";
            end if;
        end if;
    end process;

    process
        alias md_push is << signal .tb_talos_core.dut.rs_md_push_val : std_logic >>;
        alias md_push_pkt is << signal .tb_talos_core.dut.rs_md_push_pkt : rename_pkt_t >>;
        alias md_issue is << signal .tb_talos_core.dut.rs_md_iss_val : std_logic >>;
        alias md_issue_pkt is << signal .tb_talos_core.dut.rs_md_iss_pkt : rename_pkt_t >>;
        alias mul_done is << signal .tb_talos_core.dut.mul_resp_val : std_logic >>;
        alias div_done is << signal .tb_talos_core.dut.div_resp_val : std_logic >>;
        alias decode is << signal .tb_talos_core.dut.decode_bundle : decode_bundle_t >>;
        alias rename is << signal .tb_talos_core.dut.rename_bundle : rename_bundle_t >>;
        alias stalled is << signal .tb_talos_core.dut.stall_rename : std_logic >>;
    begin
        wait until rising_edge(clk);
        if rst_n = '1' and now < 1200 ns then
            if decode(0).valid = '1' and decode(0).fu_type = FU_MULDIV then
                report "MD decode0 pc=" & to_hstring(decode(0).pc) & " stall=" & std_logic'image(stalled);
            end if;
            if rename(0).valid = '1' and rename(0).fu_type = FU_MULDIV and stalled = '0' then
                report "MD rename0 pc=" & to_hstring(rename(0).pc);
            end if;
            if md_push = '1' then
                report "MD push pc=" & to_hstring(md_push_pkt.pc) &
                    " op=" & muldiv_op_t'image(md_push_pkt.md_op) &
                    " src=" & to_hstring(md_push_pkt.rs1_phys) & "/" & to_hstring(md_push_pkt.rs2_phys) &
                    " ready=" & std_logic'image(md_push_pkt.rs1_ready) & std_logic'image(md_push_pkt.rs2_ready);
            end if;
            if md_issue = '1' then
                report "MD issue pc=" & to_hstring(md_issue_pkt.pc) & " op=" & muldiv_op_t'image(md_issue_pkt.md_op);
            end if;
            if mul_done = '1' then report "MD multiply completion"; end if;
            if div_done = '1' then report "MD divide completion"; end if;
        end if;
    end process;

    process
    begin
        report "[TEST] Starting tb_talos_core addressed RV32IM retirement verification...";
        rst_n <= '0';
        wait for 30 ns;
        rst_n <= '1';
        for cycle in 1 to 500 loop
            wait until rising_edge(clk);
            if finished then
                assert data_refills = 5 report "Expected five distinct cold data lines and no refill for dependent hit accesses" severity failure;
                assert store_retired and cache_write_seen report "Missing committed cache store receipt" severity failure;
                report "[PASS] tb_talos_core twenty-five register writes, five refills and committed warmed-line store readback match the reference.";
                std.env.stop;
                wait;
            end if;
        end loop;
        assert false report "Addressed sequence did not retire all twenty-five expected writes and store" severity failure;
        wait;
    end process;

end architecture sim;
