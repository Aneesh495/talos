-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Memory: 4-Entry Miss Status Holding Register (MSHR) Non-Blocking Controller
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;

entity talos_mshr is
    generic (
        DEPTH      : integer := MSHR_DEPTH; -- 4 entries
        INDEX_BITS : integer := MSHR_INDEX_BITS
    );
    port (
        clk             : in  std_logic;
        rst_n           : in  std_logic;
        flush           : in  std_logic;

        -- Allocation Interface from L1 D-Cache (on Cache Miss)
        alloc_val       : in  std_logic;
        alloc_addr      : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        alloc_rob_idx   : in  std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        alloc_rd_phys   : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        alloc_op        : in  mem_op_t;

        mshr_full       : out std_logic;
        mshr_merged     : out std_logic;
        alloc_idx_out   : out std_logic_vector(INDEX_BITS-1 downto 0);

        -- Memory Refill Dispatch (to AXI4 Master)
        axi_req_val     : out std_logic;
        axi_req_addr    : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        axi_req_mshr_id : out std_logic_vector(INDEX_BITS-1 downto 0);
        axi_req_ready   : in  std_logic;

        -- Memory Refill Completion (from AXI4 Master)
        refill_done_val : in  std_logic;
        refill_fail_val : in  std_logic := '0';
        refill_mshr_id  : in  std_logic_vector(INDEX_BITS-1 downto 0);
        refill_data     : in  std_logic_vector(LINE_SIZE_BITS-1 downto 0);

        -- CDB Broadcast for Pending Load Targets
        cdb_ready       : in  std_logic := '1';
        cdb_val         : out std_logic;
        cdb_tag         : out std_logic_vector(PHYS_REG_BITS-1 downto 0);
        cdb_rob_idx     : out std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        cdb_data        : out std_logic_vector(XLEN-1 downto 0);
        cdb_fault       : out std_logic := '0';
        cdb_fault_addr  : out std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');

        -- D-Cache Line Write-Back Interface
        cache_wr_val    : out std_logic;
        cache_wr_addr   : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        cache_wr_data   : out std_logic_vector(LINE_SIZE_BITS-1 downto 0)
    );
end entity talos_mshr;

architecture rtl of talos_mshr is

    type mshr_entry_t is record
        valid       : std_logic;
        dispatched  : std_logic; -- Owns or shares an accepted line request
        ready       : std_logic; -- Completed backing line, awaits CDB
        fault       : std_logic; -- Failed backing read; no cache install
        line_addr   : std_logic_vector(ADDR_WIDTH-1 downto 5);
        word_offset : std_logic_vector(2 downto 0);
        byte_offset : std_logic_vector(1 downto 0);
        rob_idx     : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        rd_phys     : std_logic_vector(PHYS_REG_BITS-1 downto 0);
        mem_op      : mem_op_t;
    end record mshr_entry_t;

    type mshr_array_t is array (0 to DEPTH-1) of mshr_entry_t;
    signal entries : mshr_array_t := (others => (
        valid       => '0',
        dispatched  => '0',
        ready       => '0',
        fault       => '0',
        line_addr   => (others => '0'),
        word_offset => (others => '0'),
        byte_offset => (others => '0'),
        rob_idx     => (others => '0'),
        rd_phys     => (others => '0'),
        mem_op      => MEM_NONE
    ));

    signal free_id_found : boolean;
    signal free_id_idx   : integer range 0 to DEPTH-1;

    signal merge_found   : boolean;
    signal merge_idx     : integer range 0 to DEPTH-1;
    signal response_active : boolean;
    signal response_idx : integer range 0 to DEPTH-1;
    signal response_held : std_logic := '0';
    signal held_idx : integer range 0 to DEPTH-1 := 0;
    signal response_line : std_logic_vector(LINE_SIZE_BITS-1 downto 0) := (others => '0');
    signal response_addr : std_logic_vector(ADDR_WIDTH-1 downto 5) := (others => '0');
    signal install_window : std_logic := '0';
    signal window_match : boolean;

begin

    -- Free slot search & Primary Miss vs Secondary Miss detection
    process(entries, alloc_addr)
        variable f_free : boolean;
        variable i_free : integer range 0 to DEPTH-1;
        variable f_merg : boolean;
        variable i_merg : integer range 0 to DEPTH-1;
    begin
        f_free := false;
        i_free := 0;
        f_merg := false;
        i_merg := 0;

        for i in 0 to DEPTH-1 loop
            if entries(i).valid = '0' and not f_free then
                i_free := i;
                f_free := true;
            elsif entries(i).valid = '1' and entries(i).line_addr = alloc_addr(ADDR_WIDTH-1 downto 5) and not f_merg then
                i_merg := i;
                f_merg := true;
            end if;
        end loop;

        free_id_found <= f_free;
        free_id_idx   <= i_free;
        merge_found   <= f_merg;
        merge_idx     <= i_merg;
    end process;

    window_match <= install_window = '1' and alloc_addr(ADDR_WIDTH-1 downto 5) = response_addr;
    -- Each target consumes a slot even when it shares an existing fetch.
    mshr_full <= bool_to_sl(not free_id_found);
    mshr_merged <= bool_to_sl(merge_found or window_match);
    alloc_idx_out <= std_logic_vector(to_unsigned(free_id_idx, INDEX_BITS));

    -- Retain a completed line while its independently tagged targets
    -- serialize through the memory CDB. Higher-priority hits may stall it.
    process(all)
        variable found : boolean;
        variable idx : integer range 0 to DEPTH-1;
        variable word_index : integer range 0 to 7;
        variable word32 : std_logic_vector(31 downto 0);
    begin
        found := false; idx := 0;
        for i in 0 to DEPTH-1 loop
            if entries(i).valid = '1' and entries(i).ready = '1' and not found then
                found := true; idx := i;
            end if;
        end loop;
        if response_held = '1' then
            idx := held_idx;
            found := entries(idx).valid = '1' and entries(idx).ready = '1';
        end if;
        response_active <= found;
        response_idx <= idx;
        word_index := to_integer(unsigned(entries(idx).word_offset));
        word32 := response_line((word_index+1)*32-1 downto word_index*32);
        cdb_val <= bool_to_sl(found) and not flush;
        cdb_tag <= entries(idx).rd_phys;
        cdb_rob_idx <= entries(idx).rob_idx;
        cdb_fault <= bool_to_sl(found) and entries(idx).fault and not flush;
        cdb_fault_addr <= (others=>'0');
        if found and entries(idx).fault='1' then
            cdb_fault_addr <= entries(idx).line_addr & entries(idx).word_offset & entries(idx).byte_offset;
        end if;
        if entries(idx).fault = '1' then
            cdb_data <= (others => '0');
        else
            cdb_data <= format_load_word(word32, entries(idx).byte_offset, entries(idx).mem_op);
        end if;
    end process;

    -- Search for pending undispatched entries to send to AXI4 Master
    process(entries, response_active, install_window)
        variable f   : boolean;
        variable idx : integer range 0 to DEPTH-1;
    begin
        f   := false;
        idx := 0;
        for i in 0 to DEPTH-1 loop
            if entries(i).valid = '1' and entries(i).dispatched = '0' and not f then
                idx := i;
                f   := true;
            end if;
        end loop;

        axi_req_val     <= bool_to_sl(f and not response_active and install_window = '0');
        axi_req_mshr_id <= std_logic_vector(to_unsigned(idx, INDEX_BITS));
        axi_req_addr    <= entries(idx).line_addr & "00000";
    end process;

    -- Only one backing line may be returned while a response cohort
    -- owns the shared buffer. The arbiter consumes axi_req_val with ready.
    process(clk, rst_n)
        variable ref_idx : integer range 0 to DEPTH-1;
        variable incoming_match : boolean;
        variable completed_match : boolean;
        variable failed_match : boolean;
    begin
        if rst_n = '0' then
            for i in 0 to DEPTH-1 loop
                entries(i).valid <= '0';
                entries(i).dispatched <= '0';
                entries(i).ready <= '0';
                entries(i).fault <= '0';
            end loop;
            response_line <= (others => '0');
            response_addr <= (others => '0');
            install_window <= '0';
            response_held <= '0';
            held_idx <= 0;
            cache_wr_val <= '0';
            cache_wr_addr <= (others => '0');
            cache_wr_data <= (others => '0');
        elsif rising_edge(clk) then
            cache_wr_val <= '0';
            install_window <= '0';
            if flush = '1' then
                response_held <= '0';
                for i in 0 to DEPTH-1 loop
                    entries(i).valid <= '0';
                    entries(i).ready <= '0';
                end loop;
            else
                if response_active then
                    if cdb_ready = '1' then
                        entries(response_idx).valid <= '0';
                        entries(response_idx).ready <= '0';
                        response_held <= '0';
                    else
                        response_held <= '1';
                        held_idx <= response_idx;
                    end if;
                else
                    response_held <= '0';
                end if;

                if axi_req_val = '1' and axi_req_ready = '1' then
                    entries(to_integer(unsigned(axi_req_mshr_id))).dispatched <= '1';
                end if;

                ref_idx := to_integer(unsigned(refill_mshr_id));
                if (refill_done_val = '1' or refill_fail_val = '1') and entries(ref_idx).valid = '1' then
                    -- Existing targets all share the same line. Do not
                    -- overwrite their destination or subword selectors.
                    assert not response_active report "Overlapping completed MSHR response lines" severity failure;
                    response_line <= refill_data;
                    response_addr <= entries(ref_idx).line_addr;
                    install_window <= refill_done_val;
                    for i in 0 to DEPTH-1 loop
                        if entries(i).valid = '1' and entries(i).line_addr = entries(ref_idx).line_addr then
                            entries(i).ready <= '1';
                            entries(i).fault <= refill_fail_val;
                            entries(i).dispatched <= '1';
                        end if;
                    end loop;
                    cache_wr_val <= refill_done_val;
                    cache_wr_addr <= entries(ref_idx).line_addr & "00000";
                    cache_wr_data <= refill_data;
                end if;

                -- One independent slot per target. Join both an in-flight
                -- cohort and a returning line during its cache-install edge.
                if alloc_val = '1' and free_id_found then
                    incoming_match := (refill_done_val = '1' or refill_fail_val = '1') and entries(ref_idx).valid = '1'
                        and entries(ref_idx).line_addr = alloc_addr(ADDR_WIDTH-1 downto 5);
                    completed_match := window_match or
                        (merge_found and entries(merge_idx).ready = '1') or incoming_match;
                    failed_match := (incoming_match and refill_fail_val = '1') or
                        (merge_found and entries(merge_idx).ready = '1' and entries(merge_idx).fault = '1');
                    entries(free_id_idx).valid <= '1';
                    entries(free_id_idx).fault <= bool_to_sl(failed_match);
                    entries(free_id_idx).dispatched <= bool_to_sl(merge_found or completed_match);
                    entries(free_id_idx).ready <= bool_to_sl(completed_match);
                    entries(free_id_idx).line_addr <= alloc_addr(ADDR_WIDTH-1 downto 5);
                    entries(free_id_idx).word_offset <= alloc_addr(4 downto 2);
                    entries(free_id_idx).byte_offset <= alloc_addr(1 downto 0);
                    entries(free_id_idx).rob_idx <= alloc_rob_idx;
                    entries(free_id_idx).rd_phys <= alloc_rd_phys;
                    entries(free_id_idx).mem_op <= alloc_op;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
