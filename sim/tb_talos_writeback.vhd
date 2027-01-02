library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity tb_talos_writeback is end entity;
architecture sim of tb_talos_writeback is
    signal clk : std_logic := '0';
    signal rst_n, flush, al, ast, agu, st, commit : std_logic := '0';
    signal rob : std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');
    signal tag : std_logic_vector(PHYS_REG_BITS-1 downto 0) := "0100001";
    signal op : mem_op_t := MEM_LW;
    signal addr, data : std_logic_vector(31 downto 0) := (others => '0');
    signal cv, ce : std_logic;
    signal ci : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal ct : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal cd : std_logic_vector(31 downto 0);
    signal araddr, rdata, awaddr, wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal arlen, awlen : std_logic_vector(7 downto 0);
    signal awsize : std_logic_vector(2 downto 0);
    signal awburst : std_logic_vector(1 downto 0);
    signal arvalid, rready, awvalid, wvalid, wlast, bready : std_logic;
    signal rvalid, rlast, awready, wready, bvalid : std_logic := '0';
    signal wstrb : std_logic_vector(3 downto 0);
    signal bresp, rresp : std_logic_vector(1 downto 0) := AXI4_RESP_OKAY;
    signal arready : std_logic := '1';
    signal cause : std_logic_vector(4 downto 0);
    signal wb_fault, lsq_ready : std_logic;
    signal fault_addr : std_logic_vector(ADDR_WIDTH-1 downto 0);
    function word_at(base, beat : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(base + 16#10000# + beat * 17, 32));
    end function;
begin
    clk <= not clk after 5 ns;
    dut : entity work.talos_mem_top port map (
        clk=>clk, rst_n=>rst_n, flush=>flush,
        alloc_load=>al, alloc_store=>ast, alloc_rob_idx=>rob, alloc_rd_phys=>tag, alloc_mem_op=>op,
        lsq_ready=>lsq_ready, alloc_sq_idx=>open,
        agu_val=>agu, agu_is_store=>st, agu_addr=>addr, agu_data=>data,
        agu_rob_idx=>rob, agu_rd_phys=>tag, agu_mem_op=>op,
        commit_store=>commit, commit_rob_idx=>rob,
        mem_cdb_val=>cv, mem_cdb_tag=>ct, mem_cdb_rob_idx=>ci, mem_cdb_data=>cd,
        mem_cdb_exc=>ce, mem_cdb_exc_cause=>cause, mem_cdb_fault_addr=>fault_addr, mem_order_violation=>open, violation_rob_idx=>open,
        m_axi_araddr=>araddr, m_axi_arlen=>arlen, m_axi_arsize=>open, m_axi_arburst=>open,
        m_axi_arvalid=>arvalid, m_axi_arready=>arready,
        m_axi_rdata=>rdata, m_axi_rresp=>rresp, m_axi_rlast=>rlast,
        m_axi_rvalid=>rvalid, m_axi_rready=>rready,
        m_axi_awaddr=>awaddr, m_axi_awlen=>awlen, m_axi_awsize=>awsize,
        m_axi_awburst=>awburst, m_axi_awvalid=>awvalid, m_axi_awready=>awready,
        m_axi_wdata=>wdata, m_axi_wstrb=>wstrb, m_axi_wlast=>wlast,
        m_axi_wvalid=>wvalid, m_axi_wready=>wready,
        m_axi_bvalid=>bvalid, m_axi_bresp=>bresp, m_axi_bready=>bready, writeback_fault=>wb_fault
    );
    process
        procedure tick is
        begin
            wait until rising_edge(clk); wait for 1 ns;
        end procedure;
        procedure issue_load(base, id : natural; load_op : mem_op_t := MEM_LW) is
        begin
            rob <= std_logic_vector(to_unsigned(id, ROB_INDEX_BITS));
            addr <= std_logic_vector(to_unsigned(base,32)); op <= load_op; st <= '0';
            al <= '1'; tick; al <= '0'; agu <= '1'; tick; agu <= '0';
        end procedure;
        procedure serve_load(base, id : natural; expected_tag : integer := -1) is
        begin
            for n in 0 to 30 loop
                exit when arvalid = '1'; tick;
            end loop;
            assert arvalid='1' and araddr=std_logic_vector(to_unsigned(base,32)) and arlen=x"07"
                report "Expected aligned eight-beat read at " & integer'image(base) & ", got " & to_hstring(araddr) severity failure;
            tick;
            for beat in 0 to 7 loop
                rvalid <= '1'; rdata <= word_at(base,beat);
                if beat=7 then rlast <= '1'; end if;
                assert rready='1' report "Read burst not ready" severity failure;
                tick;
            end loop;
            rvalid <= '0'; rlast <= '0';
            for n in 0 to 30 loop
                exit when cv='1'; tick;
            end loop;
            assert cv='1' and ce='0' and ci=std_logic_vector(to_unsigned(id,ROB_INDEX_BITS)) and cd=word_at(base,0)
                report "Expected load response" severity failure;
            if expected_tag >= 0 then
                assert ct=std_logic_vector(to_unsigned(expected_tag,PHYS_REG_BITS))
                    report "Load response destination mismatch" severity failure;
            end if;
            tick;
        end procedure;
        procedure cold_load(base, id : natural) is
        begin
            issue_load(base,id); serve_load(base,id);
        end procedure;
        procedure check_beat(beat : natural; base : natural := 16#100#) is
            variable expected : std_logic_vector(31 downto 0);
        begin
            expected := word_at(base,beat);
            if beat=3 then expected := x"DEADBEEF"; end if;
            assert wvalid='1' and wdata=expected and wstrb="1111"
                report "Writeback beat " & integer'image(beat) & " data or valid mismatch" severity failure;
            assert (wlast='1') = (beat=7)
                report "WLAST must mark only the eighth accepted beat" severity failure;
        end procedure;
        procedure cold_store_issue(target, id : natural; store_op : mem_op_t; value : std_logic_vector(31 downto 0)) is
        begin
            rob <= std_logic_vector(to_unsigned(id,ROB_INDEX_BITS));
            addr <= std_logic_vector(to_unsigned(target,32)); data <= value; op <= store_op; st <= '1';
            ast <= '1'; tick; ast <= '0'; agu <= '1'; tick; agu <= '0';
            assert cv='0' report "Cold store completed before cache allocation" severity failure;
        end procedure;
        procedure serve_store(base, id : natural; fail_read : boolean := false) is
        begin
            arready <= '0';
            for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=std_logic_vector(to_unsigned(base,32)) and arlen=x"07"
                report "Cold store did not request its aligned line" severity failure;
            tick;
            assert arvalid='1' and araddr=std_logic_vector(to_unsigned(base,32)) and cv='0'
                report "Stalled cold-store address or premature completion" severity failure;
            arready <= '1'; tick;
            for beat in 0 to 7 loop
                rvalid <= '0'; tick;
                assert cv='0' and rready='1' report "Cold store retired before final refill beat" severity failure;
                rvalid <= '1'; rdata <= word_at(base,beat);
                if fail_read and beat=2 then rresp <= AXI4_RESP_SLVERR; else rresp <= AXI4_RESP_OKAY; end if;
                if beat=7 then rlast <= '1'; end if;
                tick;
            end loop;
            rvalid <= '0'; rlast <= '0'; rresp <= AXI4_RESP_OKAY;
            for n in 0 to 30 loop exit when cv='1'; tick; end loop;
            assert cv='1' and ci=std_logic_vector(to_unsigned(id,ROB_INDEX_BITS))
                report "Cold store lost its retirement identity" severity failure;
            if fail_read then
                assert ce='1' and cause="00111" report "Refill fault must be a store access fault" severity failure;
            else
                assert ce='0' report "Successful fill must complete original store" severity failure;
            end if;
        end procedure;
        procedure check_resident(target, id : natural; expected : std_logic_vector(31 downto 0)) is
        begin
            issue_load(target,id);
            for n in 0 to 8 loop exit when cv='1'; tick; end loop;
            assert cv='1' and ce='0' and ci=std_logic_vector(to_unsigned(id,ROB_INDEX_BITS)) and cd=expected
                report "Resident readback wrong at " & integer'image(target) & ": " & to_hstring(cd) severity failure;
            assert arvalid='0' report "Resident read triggered another refill" severity failure;
            tick;
        end procedure;
        procedure same_line_targets is
            variable seen : boolean_vector(0 to 2) := (others=>false);
            variable count : natural := 0;
            variable idx : natural;
        begin
            arready <= '0'; tag <= "0100011";
            issue_load(16#820#,22);
            for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=x"00000820" severity failure;
            tag <= "0100100"; issue_load(16#824#,23);
            tag <= "0100101"; issue_load(16#825#,24,MEM_LBU);
            assert arvalid='1' and araddr=x"00000820" and cv='0'
                report "Same-line load replaced stalled primary offer" severity failure;
            arready <= '1'; tick;
            for beat in 0 to 7 loop
                rvalid <= '1'; rdata <= word_at(16#820#,beat);
                if beat=7 then
                    rlast <= '1';
                    -- Allocate an unrelated warm hit on the RLAST edge,
                    -- issue it on the edge that publishes the refill cohort.
                    rob <= "11001"; tag <= "0100110"; addr <= x"00000C00"; op <= MEM_LW;
                    al <= '1';
                end if;
                assert rready='1' and cv='0' severity failure;
                tick;
            end loop;
            rvalid <= '0'; rlast <= '0'; al <= '0'; agu <= '1'; st <= '0'; tick; agu <= '0';
            assert cv='1' and ce='0' and ci="11001" and ct="0100110" and cd=word_at(16#C00#,0)
                report "Expected deliberate warm hit to win shared CDB" severity failure;
            tick;
            for n in 0 to 30 loop
                if cv='1' then
                    assert ce='0' and unsigned(ci)>=22 and unsigned(ci)<=24
                        report "Unexpected same-line completion" severity failure;
                    idx:=to_integer(unsigned(ci))-22;
                    assert not seen(idx) report "Duplicate load target receipt" severity failure;
                    seen(idx):=true; count:=count+1;
                    assert unsigned(ct)=35+idx report "Merged load lost destination identity" severity failure;
                    case idx is
                        when 0 => assert cd=word_at(16#820#,0) severity failure;
                        when 1 => assert cd=word_at(16#820#,1) severity failure;
                        when others => assert cd=x"00000008" severity failure;
                    end case;
                end if;
                assert arvalid='0' report "Same-line targets generated duplicate AXI fetch" severity failure;
                tick;
            end loop;
            assert count=3 report "Expected three distinct same-line load receipts; got " & integer'image(count) severity failure;
            report "One read burst completed three original load targets after warm-hit CDB collision";
        end procedure;
        procedure late_join_target is
        begin
            tag <= "0100111"; issue_load(16#A60#,27);
            for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=x"00000A60" severity failure;
            tick;
            for beat in 0 to 7 loop
                rvalid <= '1'; rdata <= word_at(16#A60#,beat);
                if beat=7 then
                    rlast <= '1'; al <= '1'; rob <= "11100"; tag <= "0101000";
                    addr <= x"00000A64"; op <= MEM_LW;
                end if;
                assert cv='0' and rready='1' severity failure;
                tick;
            end loop;
            rvalid <= '0'; rlast <= '0'; al <= '0'; agu <= '1'; tick; agu <= '0';
            assert cv='1' and ci="11011" and ct="0100111" and cd=word_at(16#A60#,0)
                report "Primary load completion missing at refill publication" severity failure;
            tick;
            assert cv='1' and ci="11100" and ct="0101000" and cd=word_at(16#A60#,1)
                report "Load joining cache-install edge lost its receipt" severity failure;
            tick;
            for n in 0 to 10 loop
                assert arvalid='0' and cv='0' report "Late join generated duplicate fetch or receipt" severity failure;
                tick;
            end loop;
            report "Load arriving in cache installation window joined exact response line";
        end procedure;
        procedure alignment_fault_during_refill is
        begin
            tag <= "0101001"; issue_load(16#4A00#,10);
            for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=x"00004A00" severity failure;
            tick;
            for beat in 0 to 7 loop
                rvalid <= '1'; rdata <= word_at(16#4A00#,beat);
                if beat=7 then
                    rlast <= '1'; al <= '1'; rob <= "01011"; tag <= "0101010";
                    addr <= x"00004A41"; op <= MEM_LW;
                end if;
                assert cv='0' and rready='1' severity failure;
                tick;
            end loop;
            rvalid <= '0'; rlast <= '0'; al <= '0'; agu <= '1'; tick; agu <= '0';
            assert cv='1' and ce='1' and cause="00100" and ci="01011" and
                ct=(ct'range=>'0') and fault_addr=x"00004A41"
                report "Misaligned AGU fault did not own the refill collision CDB" severity failure;
            tick;
            assert cv='1' and ce='0' and ci="01010" and ct="0101001" and cd=word_at(16#4A00#,0)
                report "Independent pending refill lost after alignment fault" severity failure;
            tick;
            for n in 0 to 15 loop
                assert arvalid='0' and cv='0' report "Alignment fault generated an AXI read or duplicate receipt" severity failure;
                tick;
            end loop;
            report "Misaligned load fault won shared CDB; older refill retained exact target";
        end procedure;
        procedure full_load_window is
        begin
            arready <= '0';
            for idx in 0 to LQ_DEPTH-1 loop
                assert lsq_ready='1' report "Load window closed before all allocated targets" severity failure;
                tag <= std_logic_vector(to_unsigned(16+idx, PHYS_REG_BITS));
                issue_load(16#4000#+idx*32,idx);
            end loop;
            tick;
            assert lsq_ready='0' report "Full LQ did not signal backpressure" severity failure;
            assert arvalid='1' and araddr=x"00004000"
                report "Stalled first request lost under full window" severity failure;
            arready <= '1';
            for idx in 0 to LQ_DEPTH-1 loop
                serve_load(16#4000#+idx*32,idx,16+idx);
            end loop;
            assert lsq_ready='1' report "Load window did not reopen after receipts" severity failure;
            for n in 1 to 15 loop
                assert arvalid='0' and cv='0' report "Duplicate load after draining full window" severity failure;
                tick;
            end loop;
            report "All allocated loads completed through a stalled, bounded memory window";
        end procedure;
        procedure failed_load_cohort(base, first_id : natural; early_last : boolean) is
            variable seen : boolean_vector(0 to 2) := (others=>false);
            variable count, idx : natural := 0;
        begin
            arready <= '0';
            for i in 0 to 2 loop
                tag <= std_logic_vector(to_unsigned(40+i,PHYS_REG_BITS));
                issue_load(base+i*4,first_id+i);
            end loop;
            for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=std_logic_vector(to_unsigned(base,32)) severity failure;
            arready <= '1'; tick;
            for beat in 0 to 7 loop
                rvalid <= '1'; rdata <= word_at(base,beat);
                if beat=2 and not early_last then rresp <= AXI4_RESP_SLVERR;
                else rresp <= AXI4_RESP_OKAY; end if;
                if beat=7 or (early_last and beat=1) then rlast <= '1'; end if;
                assert rready='1' and cv='0' severity failure;
                tick;
                exit when early_last and beat=1;
            end loop;
            rvalid <= '0'; rlast <= '0'; rresp <= AXI4_RESP_OKAY;
            for n in 0 to 35 loop
                if cv='1' then
                    assert ce='1' and cause="00101" and unsigned(ci)>=first_id and unsigned(ci)<=first_id+2
                        report "Malformed read must fault the original load target" severity failure;
                    idx:=to_integer(unsigned(ci))-first_id;
                    assert not seen(idx) and unsigned(ct)=40+idx
                        report "Duplicate or misidentified load fault" severity failure;
                    assert fault_addr=std_logic_vector(to_unsigned(base+idx*4,ADDR_WIDTH))
                        report "Merged fault lost exact effective target address" severity failure;
                    seen(idx):=true; count:=count+1;
                end if;
                assert arvalid='0' report "Failed shared response retried without a new request" severity failure;
                tick;
            end loop;
            assert count=3 report "Expected three load access faults; got " & integer'image(count) severity failure;
            tag <= "0100001"; cold_load(base,first_id);
            report "Failed read cohort delivered precise access faults, then retried from cold cache";
        end procedure;
        procedure stale_failed_load is
        begin
            arready <= '0'; tag <= "0101101"; issue_load(16#4600#,9);
            for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
            assert arvalid='1' and araddr=x"00004600" severity failure;
            flush <= '1'; tick; flush <= '0';
            tag <= "0101110"; issue_load(16#4620#,9);
            assert arvalid='1' and araddr=x"00004600" severity failure;
            arready <= '1'; tick;
            rvalid <= '1'; rdata <= word_at(16#4600#,0);
            rresp <= AXI4_RESP_SLVERR; rlast <= '1'; tick;
            rvalid <= '0'; rlast <= '0'; rresp <= AXI4_RESP_OKAY;
            for n in 0 to 30 loop
                assert cv='0' report "Redirected error escaped into reused target" severity failure;
                exit when arvalid='1'; tick;
            end loop;
            serve_load(16#4620#,9,46);
            report "Redirected failed burst drained without corrupting reused ROB or MSHR identity";
        end procedure;
    begin
        tick; tick; rst_n <= '1'; tick;
        full_load_window;
        rst_n <= '0'; tick; rst_n <= '1'; tick;
        alignment_fault_during_refill;
        failed_load_cohort(16#4400#,1,false);
        failed_load_cohort(16#4420#,4,true);
        stale_failed_load;
        rst_n <= '0'; tick; rst_n <= '1'; tick;
        cold_load(16#C00#,26);
        same_line_targets;
        late_join_target;
        -- First write to a cold line: refill clean bytes, then commit exactly once.
        cold_store_issue(16#10C#,2,MEM_SW,x"DEADBEEF");
        serve_store(16#100#,2);
        commit <= '1'; tick; commit <= '0'; tick;
        check_resident(16#10C#,11,x"DEADBEEF");
        check_resident(16#110#,12,word_at(16#100#,4));
        -- Byte and upper-halfword allocation preserve the other bytes.
        cold_store_issue(16#341#,13,MEM_SB,x"000000AB");
        serve_store(16#340#,13);
        commit <= '1'; tick; commit <= '0'; tick;
        check_resident(16#340#,14,x"0001AB40");
        cold_store_issue(16#462#,15,MEM_SH,x"0000CDEF");
        serve_store(16#460#,15);
        commit <= '1'; tick; commit <= '0'; tick;
        check_resident(16#460#,16,x"CDEF0460");
        -- An earlier failing R beat followed by OKAY RLAST must fault,
        -- not fill or authorize the store.
        cold_store_issue(16#580#,17,MEM_SW,x"87654321");
        serve_store(16#580#,17,true);
        tick; flush <= '1'; tick; flush <= '0'; tick;
        cold_load(16#580#,18);

        -- A redirected offer must drain without publishing a stale store
        -- completion, even when the new store reuses the same ROB identity.
        arready <= '0';
        cold_store_issue(16#6A0#,19,MEM_SW,x"11111111");
        for n in 0 to 30 loop exit when arvalid='1'; tick; end loop;
        assert arvalid='1' and araddr=x"000006A0" severity failure;
        flush <= '1'; tick; flush <= '0';
        cold_store_issue(16#6E0#,19,MEM_SW,x"22222222");
        assert arvalid='1' and araddr=x"000006A0" report "Redirect reassigned an exposed AR" severity failure;
        arready <= '1'; tick;
        for beat in 0 to 7 loop
            rvalid <= '1'; rdata <= word_at(16#6A0#,beat);
            if beat=7 then rlast <= '1'; end if;
            assert rready='1' and cv='0' report "Stale redirected fill escaped its owner" severity failure;
            tick;
        end loop;
        rvalid <= '0'; rlast <= '0';
        assert cv='0' report "Stale fill completed reused store identity" severity failure;
        serve_store(16#6E0#,19);
        commit <= '1'; tick; commit <= '0'; tick;
        check_resident(16#6E0#,20,x"22222222");
        cold_load(16#6A0#,21);
        cold_load(16#900#,3); cold_load(16#1100#,4); cold_load(16#1900#,5);
        cold_load(16#2100#,6);
        for n in 0 to 20 loop
            exit when awvalid='1' and wvalid='1'; tick;
        end loop;
        assert awvalid='1' and awaddr=x"00000100" and awlen=x"07" and awsize="010" and awburst="01"
            report "Dirty victim address held with eight-beat burst" severity failure;
        check_beat(0);
        tick; check_beat(0);
        assert awvalid='1' and awaddr=x"00000100" report "Stalled AW lost" severity failure;
        -- W progresses while AW is stalled; data remains stable during stalls.
        wready <= '1'; tick; wready <= '0';
        check_beat(1); tick; check_beat(1);
        awready <= '1'; tick; awready <= '0';
        assert awvalid='0' report "Duplicate address after handshake" severity failure;
        for beat in 1 to 7 loop
            check_beat(beat);
            wready <= '1'; tick; wready <= '0';
            if beat<7 then check_beat(beat+1); tick; end if;
        end loop;
        assert wvalid='0' and bready='1' report "Await response only after all eight beats" severity failure;
        flush <= '1'; tick; flush <= '0'; tick;
        assert wvalid='0' and awvalid='0' and bready='1' report "Duplicate write while waiting for B" severity failure;
        -- A queued independent miss remains pending until the successful B.
        issue_load(16#220#,10);
        for n in 0 to 3 loop
            assert arvalid='0' and bready='1' report "Refill overlapped outstanding writeback" severity failure;
            tick;
        end loop;
        bvalid <= '1'; tick; bvalid <= '0';
        assert wvalid='0' and awvalid='0' and bready='0' report "Duplicate transaction after B" severity failure;
        serve_load(16#220#,10);
        -- A second victim exercises AW-first ordering and a failing B.
        rob <= "00111"; addr <= x"0000090C"; data <= x"DEADBEEF"; op <= MEM_SW; st <= '1';
        ast <= '1'; tick; ast <= '0'; agu <= '1'; tick; agu <= '0';
        assert cv='1' and ce='0' and ci="00111" report "Second warmed store did not complete" severity failure;
        commit <= '1'; tick; commit <= '0'; tick;
        cold_load(16#2900#,8);
        for n in 0 to 20 loop
            exit when awvalid='1' and wvalid='1'; tick;
        end loop;
        assert awvalid='1' and awaddr=x"00000900" report "Second victim address mismatch" severity failure;
        awready <= '1'; tick; awready <= '0';
        assert awvalid='0' and wvalid='1' report "AW-first handshake lost pending W" severity failure;
        for beat in 0 to 7 loop
            check_beat(beat,16#900#);
            wready <= '1'; tick; wready <= '0';
        end loop;
        assert bready='1' severity failure;
        bresp <= AXI4_RESP_SLVERR; bvalid <= '1'; tick; bvalid <= '0';
        assert wb_fault='1' and bready='0' report "Write response error discarded victim ownership" severity failure;
        -- Fail closed: no new refill offer, including across a redirect.
        flush <= '1'; tick; flush <= '0'; tick;
        rob <= "01001"; addr <= x"00003100"; op <= MEM_LW; st <= '0';
        al <= '1'; tick; al <= '0'; agu <= '1'; tick; agu <= '0';
        for n in 0 to 20 loop
            assert arvalid='0' and awvalid='0' and wvalid='0' and wb_fault='1'
                report "Faulted writeback released memory traffic" severity failure;
            tick;
        end loop;
        report "[PASS] tb_talos_writeback two eight-beat dirty victims with committed words, independent stalls, queued refill, flush preservation and failed-response hold";
        stop;
    end process;
end architecture;
