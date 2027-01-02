-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Front-End: 2-Way Set-Associative Branch Target Buffer (BTB)
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;

entity talos_btb is
    generic (
        SETS        : integer := 128;
        INDEX_BITS  : integer := 7;
        TAG_BITS    : integer := 23
    );
    port (
        clk             : in  std_logic;
        rst_n           : in  std_logic;

        -- Query Interface (Fetch Stage)
        fetch_pc        : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        hit             : out std_logic;
        target_pc       : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        is_call         : out std_logic;
        is_return       : out std_logic;

        -- Ordered update interface; the legacy first lane is retained for component tests.
        update_valid    : in  std_logic;
        update_pc       : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        update_target   : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        update_is_call  : in  std_logic;
        update_is_return: in  std_logic;
        second_update   : in  btb_update_t := BTB_UPDATE_ZERO;
        query_accept    : in  std_logic := '0'
    );
end entity talos_btb;

architecture rtl of talos_btb is

    type btb_entry_t is record
        valid     : std_logic;
        tag       : std_logic_vector(TAG_BITS-1 downto 0);
        target    : std_logic_vector(ADDR_WIDTH-1 downto 0);
        is_call   : std_logic;
        is_return : std_logic;
    end record btb_entry_t;

    type btb_set_t is array (0 to 1) of btb_entry_t;
    type btb_table_t is array (0 to SETS-1) of btb_set_t;

    signal btb_table : btb_table_t := (others => (others => (
        valid     => '0',
        tag       => (others => '0'),
        target    => (others => '0'),
        is_call   => '0',
        is_return => '0'
    )));

    signal lru_bits  : std_logic_vector(SETS-1 downto 0) := (others => '0');

    -- Extraction helpers
    signal query_idx : integer range 0 to SETS-1;
    signal query_tag : std_logic_vector(TAG_BITS-1 downto 0);

begin

    query_idx <= to_integer(unsigned(fetch_pc(INDEX_BITS+1 downto 2)));
    query_tag <= fetch_pc(ADDR_WIDTH-1 downto ADDR_WIDTH-TAG_BITS);

    -- Combinational lookup across both ways
    process(query_idx, query_tag, btb_table)
        variable way0 : btb_entry_t;
        variable way1 : btb_entry_t;
    begin
        way0 := btb_table(query_idx)(0);
        way1 := btb_table(query_idx)(1);

        if way0.valid = '1' and way0.tag = query_tag then
            hit       <= '1';
            target_pc <= way0.target;
            is_call   <= way0.is_call;
            is_return <= way0.is_return;
        elsif way1.valid = '1' and way1.tag = query_tag then
            hit       <= '1';
            target_pc <= way1.target;
            is_call   <= way1.is_call;
            is_return <= way1.is_return;
        else
            hit       <= '0';
            target_pc <= (others => '0');
            is_call   <= '0';
            is_return <= '0';
        end if;
    end process;

    -- Update only touched sets. If both retirement lanes map to the same
    -- set, the younger lane observes the older lane's tag and replacement
    -- state before the set is written back once.
    process(clk, rst_n)
        variable first_idx, second_idx : integer range 0 to SETS-1;
        variable first_set, second_set : btb_set_t;
        variable first_lru, second_lru, hit_lru : std_logic;
        variable accepted_hit : boolean;
        procedure apply_update(variable entries : inout btb_set_t;
                               variable replace_bit : inout std_logic;
                               packet : btb_update_t) is
            variable tag_value : std_logic_vector(TAG_BITS-1 downto 0);
            variable way : integer range 0 to 1;
        begin
            tag_value := packet.pc(ADDR_WIDTH-1 downto ADDR_WIDTH-TAG_BITS);
            if entries(0).valid='1' and entries(0).tag=tag_value then
                way := 0;
            elsif entries(1).valid='1' and entries(1).tag=tag_value then
                way := 1;
            elsif entries(0).valid='0' then
                way := 0;
            elsif entries(1).valid='0' then
                way := 1;
            elsif replace_bit='0' then
                way := 0;
            else
                way := 1;
            end if;
            entries(way) := ('1',tag_value,packet.target,packet.is_call,packet.is_return);
            if way=0 then replace_bit:='1'; else replace_bit:='0'; end if;
        end procedure;
    begin
        if rst_n='0' then
            for s in 0 to SETS-1 loop
                btb_table(s)(0).valid <= '0';
                btb_table(s)(1).valid <= '0';
            end loop;
            lru_bits <= (others=>'0');
        elsif rising_edge(clk) then
            -- Fetch uses the pre-edge table. An accepted hit is applied to
            -- replacement state before ordered retirement writes on this edge.
            accepted_hit := false;
            hit_lru := '0';
            if query_accept='1' then
                if btb_table(query_idx)(0).valid='1' and btb_table(query_idx)(0).tag=query_tag then
                    accepted_hit := true; hit_lru := '1';
                elsif btb_table(query_idx)(1).valid='1' and btb_table(query_idx)(1).tag=query_tag then
                    accepted_hit := true; hit_lru := '0';
                end if;
            end if;
            if accepted_hit then
                lru_bits(query_idx) <= hit_lru;
            end if;
            if update_valid='1' then
                first_idx := to_integer(unsigned(update_pc(INDEX_BITS+1 downto 2)));
                first_set := btb_table(first_idx);
                first_lru := lru_bits(first_idx);
                if accepted_hit and first_idx=query_idx then first_lru:=hit_lru; end if;
                apply_update(first_set,first_lru,
                             (update_valid,update_pc,update_target,update_is_call,update_is_return));
                if second_update.valid='1' then
                    second_idx := to_integer(unsigned(second_update.pc(INDEX_BITS+1 downto 2)));
                    if second_idx=first_idx then
                        apply_update(first_set,first_lru,second_update);
                    else
                        second_set := btb_table(second_idx);
                        second_lru := lru_bits(second_idx);
                if accepted_hit and second_idx=query_idx then second_lru:=hit_lru; end if;
                        apply_update(second_set,second_lru,second_update);
                        btb_table(second_idx) <= second_set;
                        lru_bits(second_idx) <= second_lru;
                    end if;
                end if;
                btb_table(first_idx) <= first_set;
                lru_bits(first_idx) <= first_lru;
            elsif second_update.valid='1' then
                second_idx := to_integer(unsigned(second_update.pc(INDEX_BITS+1 downto 2)));
                second_set := btb_table(second_idx);
                second_lru := lru_bits(second_idx);
                        if accepted_hit and second_idx=query_idx then second_lru:=hit_lru; end if;
                apply_update(second_set,second_lru,second_update);
                btb_table(second_idx) <= second_set;
                lru_bits(second_idx) <= second_lru;
            end if;
        end if;
    end process;

end architecture rtl;
