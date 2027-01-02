-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Front-End: Top-Level Integration (PC Gen, BTB, Gshare, RAS, I-Cache, Fetch Buffer)
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity talos_front_top is
    generic (COMMITTED_RAS : boolean := false; COMMITTED_GHR : boolean := false; COMMITTED_BTB : boolean := false);
    port (
        clk                  : in  std_logic;
        rst_n                : in  std_logic;

        -- Pipeline Control / Redirects
        stall                : in  std_logic;
        flush                : in  std_logic;
        trap_redirect_valid  : in  std_logic;
        trap_redirect_pc     : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        branch_mispred_valid : in  std_logic;
        branch_mispred_pc    : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        restore_tos          : in  std_logic_vector(4 downto 0);

        -- Branch Predictor Resolution
        resolve_valid        : in  std_logic;
        resolve_pc           : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        resolve_target       : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        resolve_ghr          : in  std_logic_vector(9 downto 0);
        resolve_taken        : in  std_logic;
        resolve_mispred      : in  std_logic;
        resolve_is_call      : in  std_logic;
        resolve_is_return    : in  std_logic;
        resolve_conditional  : in std_logic := '1';
        retire_ras0, retire_ras1 : in ras_update_t := RAS_UPDATE_ZERO;
        retire_btb0, retire_btb1 : in btb_update_t := BTB_UPDATE_ZERO;
        retire_branch0, retire_taken0 : in std_logic := '0';
        retire_branch1, retire_taken1 : in std_logic := '0';
        retire_pc0, retire_pc1 : in std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');
        retire_ghr0, retire_ghr1 : in std_logic_vector(9 downto 0) := (others=>'0');

        -- Egress Interface to Decode Stage
        decode_pop_count     : in  integer range 0 to FETCH_WIDTH;
        fetch_bundle_out     : out fetch_bundle_t;
        fetch_empty          : out std_logic;

        -- AXI4 Line Refill Interface to System Interconnect
        m_axi_araddr         : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        m_axi_arlen          : out std_logic_vector(7 downto 0);
        m_axi_arsize         : out std_logic_vector(2 downto 0);
        m_axi_arburst        : out std_logic_vector(1 downto 0);
        m_axi_arvalid        : out std_logic;
        m_axi_arready        : in  std_logic;

        m_axi_rdata          : in  std_logic_vector(DATA_WIDTH-1 downto 0);
        m_axi_rresp          : in  std_logic_vector(1 downto 0);
        m_axi_rlast          : in  std_logic;
        m_axi_rvalid         : in  std_logic;
        m_axi_rready         : out std_logic
    );
end entity talos_front_top;

architecture rtl of talos_front_top is

    signal fetch_pc       : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal fetch_pc_next  : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal pc_redirected  : std_logic;

    -- BTB signals
    signal btb_hit        : std_logic;
    signal btb_target     : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal btb_is_call    : std_logic;
    signal btb_is_return  : std_logic;
    signal btb_first, btb_second : btb_update_t;

    -- Gshare predictor signals
    signal gshare_taken   : std_logic;
    signal spec_ghr       : std_logic_vector(9 downto 0);
    signal lane0_conditional, lane1_conditional : std_logic;
    signal history_redirect : std_logic;

    -- RAS signals
    signal ras_pop_addr   : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal ras_pop_valid  : std_logic;
    signal current_tos    : std_logic_vector(4 downto 0);
    signal ras_first, ras_second : ras_update_t;
    signal ras_restore_valid : std_logic;

    -- Branch selection signals
    signal pred_taken     : std_logic;
    signal pred_target    : std_logic_vector(ADDR_WIDTH-1 downto 0);

    -- I-Cache signals
    signal icache_ready   : std_logic;
    signal icache_data0   : std_logic_vector(INSTR_WIDTH-1 downto 0);
    signal icache_data1   : std_logic_vector(INSTR_WIDTH-1 downto 0);
    signal icache_valid0  : std_logic;
    signal icache_valid1  : std_logic;
    signal icache_fault, fault_accept : std_logic;
    signal fault_queued : std_logic := '0';

    -- Fetch Buffer signals
    signal buf_in_bundle  : fetch_bundle_t;
    signal buf_almost_full: std_logic;
    signal fetch_stall    : std_logic;
    signal fetch_accept   : std_logic;
    signal pc_stall       : std_logic;
    signal fetch_words    : integer range 1 to 2;

begin

    -- Combined branch prediction decision
    process(btb_hit, btb_target, btb_is_return, ras_pop_addr, ras_pop_valid, gshare_taken, icache_data0, icache_valid0)
    begin
        if btb_hit = '1' then
            if btb_is_return = '1' and ras_pop_valid = '1' then
                pred_taken  <= '1';
                pred_target <= ras_pop_addr;
            elsif (icache_valid0='1' and (icache_data0(6 downto 0)="1101111" or icache_data0(6 downto 0)="1100111")) or gshare_taken = '1' then
                pred_taken  <= '1';
                pred_target <= btb_target;
            else
                pred_taken  <= '0';
                pred_target <= (others => '0');
            end if;
        else
            pred_taken  <= '0';
            pred_target <= (others => '0');
        end if;
    end process;

    lane0_conditional <= '1' when icache_data0(6 downto 0)="1100011" else '0';
    lane1_conditional <= '1' when icache_data1(6 downto 0)="1100011" else '0';
    fetch_stall <= stall or buf_almost_full or fault_queued;
    fault_accept <= icache_fault and not fetch_stall and not flush and
                    not branch_mispred_valid and not trap_redirect_valid;
    process(clk,rst_n)
    begin
        if rst_n='0' then fault_queued<='0';
        elsif rising_edge(clk) then
            if flush='1' or branch_mispred_valid='1' or trap_redirect_valid='1' then
                fault_queued<='0';
            elsif fault_accept='1' then fault_queued<='1'; end if;
        end if;
    end process;
    fetch_accept <= icache_ready and icache_valid0 and not fetch_stall and not flush
                    and not branch_mispred_valid and not trap_redirect_valid;
    pc_stall <= not fetch_accept;
    -- A taken lane-zero prediction selects the target, not the adjacent
    -- fall-through word. Only accepted instructions enter the fetch FIFO.
    fetch_words <= 2 when icache_valid1 = '1' and pred_taken = '0' else 1;

    -- 1. PC Generation
    u_pc_gen : entity work.talos_pc_gen
        port map (
            clk                  => clk,
            rst_n                => rst_n,
            stall                => pc_stall,
            fetch_words          => fetch_words,
            trap_redirect_valid  => trap_redirect_valid,
            trap_redirect_pc     => trap_redirect_pc,
            branch_mispred_valid => branch_mispred_valid,
            branch_mispred_pc    => branch_mispred_pc,
            pred_taken           => pred_taken,
            pred_target_pc       => pred_target,
            fetch_pc             => fetch_pc,
            fetch_pc_next        => fetch_pc_next,
            pc_redirected        => pc_redirected
        );

    -- 2. Branch Target Buffer: only committed packets train the physical core.
    btb_first <= retire_btb0 when COMMITTED_BTB else
        (resolve_valid,resolve_pc,resolve_target,resolve_is_call,resolve_is_return);
    btb_second <= retire_btb1 when COMMITTED_BTB else BTB_UPDATE_ZERO;
    u_btb : entity work.talos_btb
        port map (
            clk              => clk,
            rst_n            => rst_n,
            fetch_pc         => fetch_pc,
            hit              => btb_hit,
            target_pc        => btb_target,
            is_call          => btb_is_call,
            is_return        => btb_is_return,
            update_valid     => btb_first.valid,
            update_pc        => btb_first.pc,
            update_target    => btb_first.target,
            update_is_call   => btb_first.is_call,
            update_is_return => btb_first.is_return,
            second_update    => btb_second,
            query_accept     => fetch_accept
        );

    -- 3. Gshare Direction Predictor
    history_redirect <= flush or branch_mispred_valid or trap_redirect_valid when COMMITTED_GHR
                        else flush and not branch_mispred_valid;
    u_gshare : entity work.talos_bpred_gshare
        generic map (RETIRE_HISTORY => COMMITTED_GHR)
        port map (
            clk              => clk,
            rst_n            => rst_n,
            fetch_pc         => fetch_pc,
            pred_taken       => gshare_taken,
            spec_ghr_out     => spec_ghr,
            fetch_advance    => fetch_accept and lane0_conditional,
            fetch_pred_taken => pred_taken,
            fetch_advance1   => fetch_accept and lane1_conditional and icache_valid1 and not pred_taken,
            fetch_pred_taken1=> '0',
            history_reset    => history_redirect,
            retire_valid0    => retire_branch0,
            retire_taken0    => retire_taken0,
            retire_valid1    => retire_branch1,
            retire_taken1    => retire_taken1,
            retire_pc0       => retire_pc0,
            retire_pc1       => retire_pc1,
            retire_ghr0      => retire_ghr0,
            retire_ghr1      => retire_ghr1,
            resolve_valid    => resolve_valid,
            resolve_pc       => resolve_pc,
            resolve_ghr      => resolve_ghr,
            resolve_taken    => resolve_taken,
            resolve_mispred  => resolve_mispred,
            resolve_conditional => resolve_conditional
        );

    -- 4. Return Address Stack
    -- The physical CPU uses in-order retirement; a wrong-path fetch or
    -- a redirect cannot mutate or restore its committed contents.
    ras_first <= retire_ras0 when COMMITTED_RAS else
        (fetch_accept and pred_taken and btb_hit and btb_is_call,
         fetch_accept and pred_taken and btb_hit and btb_is_return,
         std_logic_vector(unsigned(fetch_pc)+4));
    ras_second <= retire_ras1 when COMMITTED_RAS else RAS_UPDATE_ZERO;
    ras_restore_valid <= '0' when COMMITTED_RAS else branch_mispred_valid;
    u_ras : entity work.talos_ras
        port map (
            clk           => clk,
            rst_n         => rst_n,
            push_valid    => ras_first.push,
            push_addr     => ras_first.link,
            pop_valid     => ras_first.pop,
            second_update => ras_second,
            pop_addr      => ras_pop_addr,
            pop_valid_out => ras_pop_valid,
            current_tos   => current_tos,
            restore_valid => ras_restore_valid,
            restore_tos   => restore_tos
        );

    -- 5. L1 Instruction Cache
    u_icache : entity work.talos_icache
        port map (
            clk           => clk,
            rst_n         => rst_n,
            flush         => flush,
            fetch_req     => not fetch_stall,
            fetch_addr    => fetch_pc,
            fetch_ready   => icache_ready,
            fetch_data0   => icache_data0,
            fetch_data1   => icache_data1,
            fetch_valid0  => icache_valid0,
            fetch_valid1  => icache_valid1,
            fetch_fault   => icache_fault,
            fault_accept  => fault_accept,
            m_axi_araddr  => m_axi_araddr,
            m_axi_arlen   => m_axi_arlen,
            m_axi_arsize  => m_axi_arsize,
            m_axi_arburst => m_axi_arburst,
            m_axi_arvalid => m_axi_arvalid,
            m_axi_arready => m_axi_arready,
            m_axi_rdata   => m_axi_rdata,
            m_axi_rresp   => m_axi_rresp,
            m_axi_rlast   => m_axi_rlast,
            m_axi_rvalid  => m_axi_rvalid,
            m_axi_rready  => m_axi_rready
        );

    -- Assemble bundle for Fetch Buffer
    buf_in_bundle(0).valid       <= (icache_valid0 and fetch_accept) or fault_accept;
    buf_in_bundle(0).pc          <= fetch_pc;
    buf_in_bundle(0).instr       <= icache_data0;
    buf_in_bundle(0).pred_taken  <= pred_taken;
    buf_in_bundle(0).pred_target <= pred_target;
    buf_in_bundle(0).pred_ghr <= spec_ghr;
    buf_in_bundle(0).is_rvc      <= '0';
    buf_in_bundle(0).instr_fault <= fault_accept;

    buf_in_bundle(1).valid       <= icache_valid1 and fetch_accept and not pred_taken;
    buf_in_bundle(1).pc          <= std_logic_vector(unsigned(fetch_pc) + 4);
    buf_in_bundle(1).instr       <= icache_data1;
    buf_in_bundle(1).pred_taken  <= '0';
    buf_in_bundle(1).pred_target <= (others => '0');
    buf_in_bundle(1).pred_ghr <= spec_ghr(8 downto 0) & pred_taken when lane0_conditional='1' else spec_ghr;
    buf_in_bundle(1).is_rvc      <= '0';
    buf_in_bundle(1).instr_fault <= '0';

    -- 6. Decoupled Fetch Buffer
    u_fetch_buffer : entity work.talos_fetch_buffer
        port map (
            clk         => clk,
            rst_n       => rst_n,
            flush       => flush or branch_mispred_valid or trap_redirect_valid,
            in_bundle   => buf_in_bundle,
            full        => open,
            almost_full => buf_almost_full,
            pop_count   => decode_pop_count,
            out_bundle  => fetch_bundle_out,
            empty       => fetch_empty
        );

end architecture rtl;
