-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Memory: Top-Level Memory Subsystem Integration (LSQ, Store Fwd, MSHR, D-Cache)
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity talos_mem_top is
    port (
        clk                 : in  std_logic;
        rst_n               : in  std_logic;
        flush               : in  std_logic;

        -- Allocation from Dispatch
        alloc_load          : in  std_logic;
        alloc_store         : in  std_logic;
        alloc_rob_idx       : in  std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        alloc_rd_phys       : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        alloc_mem_op        : in  mem_op_t;
        lsq_ready           : out std_logic;
        alloc_sq_idx        : out std_logic_vector(SQ_INDEX_BITS-1 downto 0);

        -- Ingress from AGU (Reservation Station)
        agu_val             : in  std_logic;
        agu_is_store        : in  std_logic;
        agu_addr            : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        agu_data            : in  std_logic_vector(XLEN-1 downto 0);
        agu_rob_idx         : in  std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        agu_rd_phys         : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        agu_mem_op          : in  mem_op_t;

        -- In-Order Store Retirement (from ROB)
        commit_store        : in  std_logic;
        commit_rob_idx      : in  std_logic_vector(ROB_INDEX_BITS-1 downto 0);

        -- Egress to Common Data Bus
        mem_cdb_val         : out std_logic;
        mem_cdb_tag         : out std_logic_vector(PHYS_REG_BITS-1 downto 0);
        mem_cdb_rob_idx     : out std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        mem_cdb_data        : out std_logic_vector(XLEN-1 downto 0);
        mem_cdb_exc         : out std_logic;
        mem_cdb_exc_cause   : out std_logic_vector(4 downto 0);
        mem_cdb_fault_addr  : out std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');

        -- Memory Disambiguation Violation Replay to ROB
        mem_order_violation : out std_logic;
        violation_rob_idx   : out std_logic_vector(ROB_INDEX_BITS-1 downto 0);

        -- AXI4 Line Refill Read Channel (from MSHR)
        m_axi_araddr        : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        m_axi_arlen         : out std_logic_vector(7 downto 0);
        m_axi_arsize        : out std_logic_vector(2 downto 0);
        m_axi_arburst       : out std_logic_vector(1 downto 0);
        m_axi_arvalid       : out std_logic;
        m_axi_arready       : in  std_logic;

        m_axi_rdata         : in  std_logic_vector(DATA_WIDTH-1 downto 0);
        m_axi_rresp         : in  std_logic_vector(1 downto 0);
        m_axi_rlast         : in  std_logic;
        m_axi_rvalid        : in  std_logic;
        m_axi_rready        : out std_logic;

        -- AXI4 Dirty Line Eviction Write Channel (from D-Cache)
        m_axi_awaddr        : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        m_axi_awlen         : out std_logic_vector(7 downto 0);
        m_axi_awsize        : out std_logic_vector(2 downto 0);
        m_axi_awburst       : out std_logic_vector(1 downto 0);
        m_axi_awvalid       : out std_logic;
        m_axi_awready       : in  std_logic;

        m_axi_wdata         : out std_logic_vector(DATA_WIDTH-1 downto 0);
        m_axi_wstrb         : out std_logic_vector(3 downto 0);
        m_axi_wlast         : out std_logic;
        m_axi_wvalid        : out std_logic;
        m_axi_wready        : in  std_logic;

        m_axi_bvalid        : in  std_logic;
        m_axi_bresp         : in  std_logic_vector(1 downto 0) := AXI4_RESP_OKAY;
        m_axi_bready        : out std_logic;
        writeback_fault     : out std_logic := '0'
    );
end entity talos_mem_top;

architecture rtl of talos_mem_top is

    signal store_probe_hit : std_logic;
    signal store_supported : std_logic;
    signal store_aligned, load_aligned : std_logic;
    signal access_fault_val : std_logic := '0';
    signal access_fault_idx : std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');
    signal access_fault_addr : std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');
    signal access_fault_cause : std_logic_vector(4 downto 0) := (others => '0');
    -- A serialized architectural store can fetch clean backing bytes before
    -- completing, but its data enters the cache only on the ROB commit pulse.
    type cold_store_state_t is (COLD_IDLE, COLD_WAIT, COLD_REFILL, COLD_READY, COLD_COMMIT);
    signal cold_state : cold_store_state_t := COLD_IDLE;
    signal cold_addr, cold_data : std_logic_vector(31 downto 0) := (others => '0');
    signal cold_rob : std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');
    signal cold_op : mem_op_t := MEM_NONE;
    signal cold_offer, cold_fill_done, cold_fill_failed, cold_replay : std_logic := '0';
    signal refill_can_offer, refill_is_store : std_logic := '0';
    signal cache_install_val : std_logic;
    signal cache_install_addr : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal cache_install_data : std_logic_vector(255 downto 0);
    signal probe_addr, lsq_agu_addr, lsq_agu_data : std_logic_vector(31 downto 0);
    signal lsq_agu_valid, lsq_agu_store : std_logic;
    signal lsq_agu_rob : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal lsq_agu_tag : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal lsq_agu_op : mem_op_t;

    -- LSQ to D-Cache signals
    signal lsq_dcache_req_val : std_logic;
    signal lsq_dcache_req_adr : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal lsq_dcache_req_rob : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal lsq_dcache_req_tag : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal lsq_dcache_req_op  : mem_op_t;

    signal lsq_commit_wr_val  : std_logic;
    signal lsq_commit_wr_adr  : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal lsq_commit_wr_dat  : std_logic_vector(XLEN-1 downto 0);
    signal lsq_commit_wr_msk  : std_logic_vector(3 downto 0);

    signal lsq_fwd_val        : std_logic;
    signal lsq_fwd_tag        : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal lsq_fwd_rob        : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal lsq_fwd_dat        : std_logic_vector(XLEN-1 downto 0);

    -- D-Cache to MSHR signals
    signal dcache_hit_val     : std_logic;
    signal dcache_hit_data    : std_logic_vector(XLEN-1 downto 0);
    signal dcache_hit_rob     : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal dcache_hit_tag     : std_logic_vector(PHYS_REG_BITS-1 downto 0);

    signal dcache_miss_val    : std_logic;
    signal dcache_miss_adr    : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal dcache_miss_rob    : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal dcache_miss_tag    : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal dcache_miss_op     : mem_op_t;

    -- MSHR signals
    signal mshr_targets_full  : std_logic;
    signal mshr_axi_req_val   : std_logic;
    signal mshr_axi_req_addr  : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal mshr_axi_req_id    : std_logic_vector(LQ_INDEX_BITS-1 downto 0);

    signal mshr_refill_done   : std_logic;
    signal mshr_refill_failed : std_logic;
    signal mshr_refill_id     : std_logic_vector(LQ_INDEX_BITS-1 downto 0);
    signal mshr_refill_data   : std_logic_vector(255 downto 0);

    signal mshr_cdb_val       : std_logic;
    signal mshr_cdb_fault     : std_logic;
    signal mshr_cdb_fault_addr: std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal mshr_cdb_ready     : std_logic;
    signal mshr_cdb_tag       : std_logic_vector(PHYS_REG_BITS-1 downto 0);
    signal mshr_cdb_rob       : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal mshr_cdb_data      : std_logic_vector(XLEN-1 downto 0);

    signal mshr_cache_wr_val  : std_logic;
    signal mshr_cache_wr_addr : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal mshr_cache_wr_data : std_logic_vector(255 downto 0);

    -- D-Cache eviction signals
    signal dcache_evict_val   : std_logic;
    signal dcache_evict_addr  : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal dcache_evict_data  : std_logic_vector(255 downto 0);

    -- One stable local offer / accepted read. The MSHR selection may change
    -- as other misses enter the queue, so retain the selected address and ID.
    type refill_state_t is (REF_IDLE, REF_OFFER, REF_DATA, REF_PUBLISH, REF_INSTALL);
    signal refill_state       : refill_state_t := REF_IDLE;
    signal refill_addr        : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal refill_id          : std_logic_vector(LQ_INDEX_BITS-1 downto 0);
    signal refill_discard     : std_logic;
    signal refill_cancelled   : std_logic;
    signal mshr_offer_ready   : std_logic;
    signal cache_refill_ready : std_logic;
    signal victim_ready       : std_logic;
    type wb_state_t is (WB_IDLE, WB_SEND, WB_RESPONSE, WB_FAULT);
    signal wb_state : wb_state_t := WB_IDLE;
    signal wb_addr : std_logic_vector(ADDR_WIDTH-1 downto 0) := (others => '0');
    signal wb_data : std_logic_vector(255 downto 0) := (others => '0');
    signal wb_beat : integer range 0 to 7 := 0;
    signal wb_aw_pending, wb_w_pending : std_logic := '0';
    -- AXI Read assembly buffer
    signal r_beat_cnt         : integer range 0 to 7 := 0;
    signal r_line_buf         : std_logic_vector(255 downto 0) := (others => '0');

begin

    store_aligned <= '1' when agu_mem_op = MEM_SB or
        (agu_mem_op = MEM_SH and agu_addr(0) = '0') or
        (agu_mem_op = MEM_SW and agu_addr(1 downto 0) = "00") else '0';
    -- The implemented cache formatter works within one naturally aligned
    -- word. Reject unsupported misalignment at AGU ingress, before either
    -- forwarding or allocating a cache/MSHR transaction.
    load_aligned <= '1' when agu_mem_op = MEM_LB or agu_mem_op = MEM_LBU or
        ((agu_mem_op = MEM_LH or agu_mem_op = MEM_LHU) and agu_addr(0) = '0') or
        (agu_mem_op = MEM_LW and agu_addr(1 downto 0) = "00") else '0';
    store_supported <= store_probe_hit and store_aligned;
    probe_addr <= cold_addr when cold_state = COLD_READY else agu_addr;
    cold_replay <= '1' when cold_state = COLD_READY and store_probe_hit = '1' and flush = '0' else '0';
    lsq_agu_valid <= cold_replay or (agu_val and
        ((not agu_is_store and load_aligned) or
         (agu_is_store and store_supported and bool_to_sl(cold_state = COLD_IDLE))));
    lsq_agu_store <= '1' when cold_replay = '1' else agu_is_store;
    lsq_agu_addr <= cold_addr when cold_replay = '1' else agu_addr;
    lsq_agu_data <= cold_data when cold_replay = '1' else agu_data;
    lsq_agu_rob <= cold_rob when cold_replay = '1' else agu_rob_idx;
    lsq_agu_tag <= (others => '0') when cold_replay = '1' else agu_rd_phys;
    lsq_agu_op <= cold_op when cold_replay = '1' else agu_mem_op;

    process(clk, rst_n)
    begin
        if rst_n = '0' then
            access_fault_val <= '0';
            access_fault_addr <= (others=>'0');
            cold_state <= COLD_IDLE;
            cold_addr <= (others => '0');
            cold_data <= (others => '0');
            cold_rob <= (others => '0');
            cold_op <= MEM_NONE;
        elsif rising_edge(clk) then
            access_fault_val <= '0';
            if flush = '1' then
                cold_state <= COLD_IDLE;
            else
                if agu_val = '1' and agu_is_store = '1' and store_aligned = '0' then
                    access_fault_val <= '1';
                    access_fault_idx <= agu_rob_idx;
                    access_fault_addr <= agu_addr;
                    access_fault_cause <= "00110";
                elsif agu_val = '1' and agu_is_store = '0' and load_aligned = '0' then
                    access_fault_val <= '1';
                    access_fault_idx <= agu_rob_idx;
                    access_fault_addr <= agu_addr;
                    access_fault_cause <= "00100";
                end if;
                case cold_state is
                    when COLD_IDLE =>
                        if agu_val = '1' and agu_is_store = '1' and store_aligned = '1' and store_probe_hit = '0' then
                            cold_addr <= agu_addr;
                            cold_data <= agu_data;
                            cold_rob <= agu_rob_idx;
                            cold_op <= agu_mem_op;
                            cold_state <= COLD_WAIT;
                        end if;
                    when COLD_WAIT =>
                        if cold_offer = '1' then cold_state <= COLD_REFILL; end if;
                    when COLD_REFILL =>
                        if cold_fill_failed = '1' then
                            access_fault_val <= '1';
                            access_fault_idx <= cold_rob;
                            access_fault_addr <= cold_addr;
                            access_fault_cause <= "00111";
                            cold_state <= COLD_IDLE;
                        elsif cold_fill_done = '1' then
                            cold_state <= COLD_READY;
                        end if;
                    when COLD_READY =>
                        if cold_replay = '1' then cold_state <= COLD_COMMIT; end if;
                    when COLD_COMMIT =>
                        if commit_store = '1' and commit_rob_idx = cold_rob then
                            -- No replacement read may install until the LSQ
                            -- has emitted the committed store to this line.
                            cold_state <= COLD_IDLE;
                        end if;
                end case;
            end if;
        end if;
    end process;

    -- 1. Load-Store Queue (LSQ)
    u_lsq : entity work.talos_lsq
        port map (
            clk                 => clk,
            rst_n               => rst_n,
            flush               => flush,
            alloc_load          => alloc_load,
            alloc_store         => alloc_store,
            alloc_rob_idx       => alloc_rob_idx,
            alloc_rd_phys       => alloc_rd_phys,
            alloc_mem_op        => alloc_mem_op,
            lsq_ready           => lsq_ready,
            alloc_sq_idx        => alloc_sq_idx,
            agu_val             => lsq_agu_valid,
            agu_is_store        => lsq_agu_store,
            agu_addr            => lsq_agu_addr,
            agu_data            => lsq_agu_data,
            agu_rob_idx         => lsq_agu_rob,
            agu_rd_phys         => lsq_agu_tag,
            agu_mem_op          => lsq_agu_op,
            dcache_req_val      => lsq_dcache_req_val,
            dcache_req_addr     => lsq_dcache_req_adr,
            dcache_req_rob_idx  => lsq_dcache_req_rob,
            dcache_req_rd_phys  => lsq_dcache_req_tag,
            dcache_req_op       => lsq_dcache_req_op,
            commit_store        => commit_store,
            commit_rob_idx      => commit_rob_idx,
            load_complete       => mem_cdb_val,
            load_complete_idx   => mem_cdb_rob_idx,
            dcache_wr_val       => lsq_commit_wr_val,
            dcache_wr_addr      => lsq_commit_wr_adr,
            dcache_wr_data      => lsq_commit_wr_dat,
            dcache_wr_mask      => lsq_commit_wr_msk,
            fwd_cdb_val         => lsq_fwd_val,
            fwd_cdb_tag         => lsq_fwd_tag,
            fwd_cdb_rob_idx     => lsq_fwd_rob,
            fwd_cdb_data        => lsq_fwd_dat,
            mem_order_violation => mem_order_violation,
            violation_rob_idx   => violation_rob_idx
        );

    -- 2. L1 Data Cache
    u_dcache : entity work.talos_dcache
        port map (
            clk              => clk,
            rst_n            => rst_n,
            flush            => flush,
            load_req_val     => lsq_dcache_req_val,
            load_addr        => lsq_dcache_req_adr,
            load_rob_idx     => lsq_dcache_req_rob,
            load_rd_phys     => lsq_dcache_req_tag,
            load_op          => lsq_dcache_req_op,
            load_hit_val     => dcache_hit_val,
            load_hit_data    => dcache_hit_data,
            load_hit_rob_idx => dcache_hit_rob,
            load_hit_rd_phys => dcache_hit_tag,
            load_miss_val    => dcache_miss_val,
            load_miss_addr   => dcache_miss_adr,
            load_miss_rob    => dcache_miss_rob,
            load_miss_tag    => dcache_miss_tag,
            load_miss_op     => dcache_miss_op,
            store_commit_val => lsq_commit_wr_val,
            store_commit_adr => lsq_commit_wr_adr,
            store_commit_dat => lsq_commit_wr_dat,
            store_commit_msk => lsq_commit_wr_msk,
            store_probe_adr  => probe_addr,
            store_probe_hit  => store_probe_hit,
            refill_wr_val    => cache_install_val,
            refill_wr_addr   => cache_install_addr,
            refill_wr_data   => cache_install_data,
            evict_wr_val     => dcache_evict_val,
            evict_wr_addr    => dcache_evict_addr,
            evict_wr_data    => dcache_evict_data,
            refill_wr_ready  => cache_refill_ready,
            evict_wr_ready   => victim_ready
        );

    -- 3. Miss Status Holding Register (MSHR) Controller
    -- One retained target per allocated load. The backing AXI read is
    -- still serialized, so target capacity does not imply sixteen
    -- simultaneously outstanding line transactions. The LSQ bounds
    -- the number of possible unresolved target identities.
    u_mshr : entity work.talos_mshr
        generic map (DEPTH => LQ_DEPTH, INDEX_BITS => LQ_INDEX_BITS)
        port map (
            clk             => clk,
            rst_n           => rst_n,
            flush           => flush,
            alloc_val       => dcache_miss_val,
            alloc_addr      => dcache_miss_adr,
            alloc_rob_idx   => dcache_miss_rob,
            alloc_rd_phys   => dcache_miss_tag,
            alloc_op        => dcache_miss_op,
            mshr_full       => mshr_targets_full,
            mshr_merged     => open,
            alloc_idx_out   => open,
            axi_req_val     => mshr_axi_req_val,
            axi_req_addr    => mshr_axi_req_addr,
            axi_req_mshr_id => mshr_axi_req_id,
            axi_req_ready   => mshr_offer_ready,
            refill_done_val => mshr_refill_done,
            refill_fail_val => mshr_refill_failed,
            refill_mshr_id  => mshr_refill_id,
            refill_data     => mshr_refill_data,
            cdb_ready       => mshr_cdb_ready,
            cdb_val         => mshr_cdb_val,
            cdb_tag         => mshr_cdb_tag,
            cdb_rob_idx     => mshr_cdb_rob,
            cdb_data        => mshr_cdb_data,
            cdb_fault       => mshr_cdb_fault,
            cdb_fault_addr  => mshr_cdb_fault_addr,
            cache_wr_val    => mshr_cache_wr_val,
            cache_wr_addr   => mshr_cache_wr_addr,
            cache_wr_data   => mshr_cache_wr_data
        );

    process(clk)
    begin
        if rising_edge(clk) and rst_n = '1' and flush = '0' then
            assert not (dcache_miss_val = '1' and mshr_targets_full = '1')
                report "Allocated load escaped bounded MSHR target capacity" severity failure;
        end if;
    end process;

    mshr_cdb_ready <= not (access_fault_val or lsq_fwd_val or dcache_hit_val or flush);

    -- Immediate AGU alignment faults take the same registered LSQ issue\n    -- slot as forwarded/cache-hit results. A pending refill waits for it.
    process(all)
    begin
        mem_cdb_exc       <= '0';
        mem_cdb_exc_cause <= (others => '0');
        mem_cdb_fault_addr <= (others=>'0');

        if access_fault_val = '1' then
            mem_cdb_val       <= '1';
            mem_cdb_tag       <= (others => '0');
            mem_cdb_rob_idx   <= access_fault_idx;
            mem_cdb_data      <= (others => '0');
            mem_cdb_exc       <= '1';
            mem_cdb_exc_cause <= access_fault_cause;
            mem_cdb_fault_addr <= access_fault_addr;
        elsif lsq_fwd_val = '1' then
            mem_cdb_val     <= '1';
            mem_cdb_tag     <= lsq_fwd_tag;
            mem_cdb_rob_idx <= lsq_fwd_rob;
            mem_cdb_data    <= lsq_fwd_dat;
        elsif dcache_hit_val = '1' then
            mem_cdb_val     <= '1';
            mem_cdb_tag     <= dcache_hit_tag;
            mem_cdb_rob_idx <= dcache_hit_rob;
            mem_cdb_data    <= dcache_hit_data;
        elsif mshr_cdb_val = '1' then
            mem_cdb_val     <= '1';
            mem_cdb_tag     <= mshr_cdb_tag;
            mem_cdb_rob_idx <= mshr_cdb_rob;
            mem_cdb_data    <= mshr_cdb_data;
            mem_cdb_exc     <= mshr_cdb_fault;
            if mshr_cdb_fault = '1' then
                mem_cdb_exc_cause <= "00101";
                mem_cdb_fault_addr <= mshr_cdb_fault_addr;
            end if;
        else
            mem_cdb_val     <= '0';
            mem_cdb_tag     <= (others => '0');
            mem_cdb_rob_idx <= (others => '0');
            mem_cdb_data    <= (others => '0');
        end if;
    end process;

    -- Capture the MSHR offer locally before making it visible to the AXI
    -- arbiter. The selected ID remains bound to the burst through RLAST.
    -- A read owns the refill pipeline through cache installation. No new
    -- read starts while a copied victim awaits its write response.
    refill_can_offer <= '1' when refill_state = REF_IDLE and flush = '0' and
        wb_state = WB_IDLE and dcache_evict_val = '0' and cache_refill_ready = '1' else '0';
    cold_offer <= '1' when refill_can_offer = '1' and cold_state = COLD_WAIT and
        mshr_axi_req_val = '0' and mshr_cdb_val = '0' else '0';
    mshr_offer_ready <= '1' when refill_can_offer = '1' and
        (cold_state = COLD_IDLE or (cold_state = COLD_WAIT and cold_offer = '0')) else '0';
    cache_install_val <= cold_fill_done or mshr_cache_wr_val;
    cache_install_addr <= refill_addr when cold_fill_done = '1' else mshr_cache_wr_addr;
    cache_install_data <= mshr_refill_data when cold_fill_done = '1' else mshr_cache_wr_data;
    m_axi_araddr  <= refill_addr;
    m_axi_arlen   <= x"07";
    m_axi_arsize  <= "010";
    m_axi_arburst <= AXI4_BURST_INCR;
    m_axi_arvalid <= '1' when refill_state = REF_OFFER else '0';
    m_axi_rready  <= '1' when refill_state = REF_DATA else '0';

    process(clk, rst_n)
        variable line_next : std_logic_vector(255 downto 0);
    begin
        if rst_n = '0' then
            refill_state     <= REF_IDLE;
            refill_addr      <= (others => '0');
            refill_id        <= (others => '0');
            refill_discard   <= '0';
            refill_cancelled <= '0';
            refill_is_store  <= '0';
            cold_fill_done   <= '0';
            cold_fill_failed <= '0';
            r_beat_cnt       <= 0;
            r_line_buf       <= (others => '0');
            mshr_refill_done <= '0';
            mshr_refill_failed <= '0';
            mshr_refill_id   <= (others => '0');
            mshr_refill_data <= (others => '0');
        elsif rising_edge(clk) then
            mshr_refill_done <= '0';
            mshr_refill_failed <= '0';
            cold_fill_done <= '0';
            cold_fill_failed <= '0';
            -- A pending external offer cannot be withdrawn after the arbiter
            -- has sampled it. Drain an invalidated burst without publishing it
            -- into an MSHR slot that may have been allocated after the flush.
            if flush = '1' and refill_state /= REF_IDLE then
                refill_discard <= '1';
                refill_cancelled <= '1';
            end if;
            case refill_state is
                when REF_IDLE =>
                    if cold_offer = '1' then
                        refill_addr <= cold_addr(ADDR_WIDTH-1 downto 5) & "00000";
                        refill_is_store <= '1';
                        refill_discard <= '0';
                        refill_cancelled <= '0';
                        r_beat_cnt <= 0;
                        r_line_buf <= (others => '0');
                        refill_state <= REF_OFFER;
                    elsif mshr_axi_req_val = '1' and mshr_offer_ready = '1' then
                        refill_is_store <= '0';
                        refill_addr <= mshr_axi_req_addr;
                        refill_id <= mshr_axi_req_id;
                        refill_discard <= '0';
                        refill_cancelled <= '0';
                        r_beat_cnt <= 0;
                        r_line_buf <= (others => '0');
                        refill_state <= REF_OFFER;
                    end if;
                when REF_OFFER =>
                    if m_axi_arready = '1' then
                        refill_state <= REF_DATA;
                    end if;
                when REF_DATA =>
                    if m_axi_rvalid = '1' then
                        line_next := r_line_buf;
                        line_next((r_beat_cnt+1)*32-1 downto r_beat_cnt*32) := m_axi_rdata;
                        r_line_buf <= line_next;
                        if m_axi_rlast = '1' then
                            if r_beat_cnt = 7 and refill_discard = '0' and
                               flush = '0' and m_axi_rresp = AXI4_RESP_OKAY then
                                mshr_refill_data <= line_next;
                                if refill_is_store = '1' then
                                    cold_fill_done <= '1';
                                else
                                    mshr_refill_done <= '1';
                                    mshr_refill_id <= refill_id;
                                end if;
                            elsif flush = '0' and refill_cancelled = '0' then
                                if refill_is_store = '1' and cold_state = COLD_REFILL then
                                    cold_fill_failed <= '1';
                                elsif refill_is_store = '0' then
                                    mshr_refill_failed <= '1';
                                    mshr_refill_id <= refill_id;
                                end if;
                            end if;
                            refill_state <= REF_PUBLISH;
                        elsif r_beat_cnt < 7 then
                            r_beat_cnt <= r_beat_cnt + 1;
                        else
                            refill_discard <= '1';
                        end if;
                        if m_axi_rresp /= AXI4_RESP_OKAY then
                            refill_discard <= '1';
                        end if;
                    end if;
                when REF_PUBLISH =>
                    -- MSHR consumes the registered completed line on this edge.
                    refill_state <= REF_INSTALL;
                when REF_INSTALL =>
                    -- Cache consumes the registered MSHR output on this edge.
                    assert cache_install_val = '0' or cache_refill_ready = '1'
                        report "Refill reached an unavailable cache victim buffer" severity failure;
                    refill_state <= REF_IDLE;
            end case;
        end if;
    end process;

    -- Capture a complete victim independently of the external AW/W ready.
    -- Neither redirect nor a delayed response may release this ownership.
    victim_ready <= '1' when wb_state = WB_IDLE else '0';
    m_axi_awaddr  <= wb_addr;
    m_axi_awlen   <= x"07";
    m_axi_awsize  <= "010";
    m_axi_awburst <= AXI4_BURST_INCR;
    m_axi_awvalid <= wb_aw_pending when wb_state = WB_SEND else '0';
    m_axi_wdata   <= wb_data((wb_beat+1)*32-1 downto wb_beat*32);
    m_axi_wstrb   <= "1111";
    m_axi_wlast   <= '1' when wb_state = WB_SEND and wb_w_pending = '1' and wb_beat = 7 else '0';
    m_axi_wvalid  <= wb_w_pending when wb_state = WB_SEND else '0';
    m_axi_bready  <= '1' when wb_state = WB_RESPONSE else '0';
    writeback_fault <= '1' when wb_state = WB_FAULT else '0';

    process(clk, rst_n)
    begin
        if rst_n = '0' then
            wb_state <= WB_IDLE;
            wb_addr <= (others => '0');
            wb_data <= (others => '0');
            wb_beat <= 0;
            wb_aw_pending <= '0';
            wb_w_pending <= '0';
        elsif rising_edge(clk) then
            case wb_state is
                when WB_IDLE =>
                    if dcache_evict_val = '1' then
                        wb_addr <= dcache_evict_addr;
                        wb_data <= dcache_evict_data;
                        wb_beat <= 0;
                        wb_aw_pending <= '1';
                        wb_w_pending <= '1';
                        wb_state <= WB_SEND;
                    end if;
                when WB_SEND =>
                    if wb_aw_pending = '1' and m_axi_awready = '1' then
                        wb_aw_pending <= '0';
                    end if;
                    if wb_w_pending = '1' and m_axi_wready = '1' then
                        if wb_beat = 7 then
                            wb_w_pending <= '0';
                        else
                            wb_beat <= wb_beat + 1;
                        end if;
                    end if;
                    if (wb_aw_pending = '0' or m_axi_awready = '1') and
                       (wb_w_pending = '0' or (wb_beat = 7 and m_axi_wready = '1')) then
                        wb_state <= WB_RESPONSE;
                    end if;
                when WB_RESPONSE =>
                    if m_axi_bvalid = '1' then
                        if m_axi_bresp = AXI4_RESP_OKAY then
                            wb_state <= WB_IDLE;
                        else
                            -- No architectural machine-check recovery yet:
                            -- retain the victim and stop new refills until reset.
                            wb_state <= WB_FAULT;
                        end if;
                    end if;
                when WB_FAULT =>
                    null;
            end case;
        end if;
    end process;

end architecture rtl;
