-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Front-End: Gshare Directional Branch Predictor with Speculative History Repair
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;

entity talos_bpred_gshare is
    generic (
        GHR_BITS   : integer := 10;
        PHT_ENTRIES: integer := 1024;
        RETIRE_HISTORY : boolean := false
    );
    port (
        clk                 : in  std_logic;
        rst_n               : in  std_logic;

        -- Query Interface (Fetch Stage)
        fetch_pc            : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        pred_taken          : out std_logic;
        spec_ghr_out        : out std_logic_vector(GHR_BITS-1 downto 0);

        -- Speculative Fetch Advance
        fetch_advance       : in  std_logic;
        fetch_pred_taken    : in  std_logic;
        fetch_advance1      : in std_logic := '0';
        fetch_pred_taken1   : in std_logic := '0';
        history_reset       : in std_logic := '0';
        retire_valid0       : in std_logic := '0';
        retire_taken0       : in std_logic := '0';
        retire_valid1       : in std_logic := '0';
        retire_taken1       : in std_logic := '0';
        retire_pc0, retire_pc1 : in std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');
        retire_ghr0, retire_ghr1 : in std_logic_vector(GHR_BITS-1 downto 0) := (others=>'0');

        -- Resolution and Repair Interface (Execution / Branch Unit)
        resolve_valid       : in  std_logic;
        resolve_pc          : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        resolve_ghr         : in  std_logic_vector(GHR_BITS-1 downto 0);
        resolve_taken       : in  std_logic;
        resolve_mispred     : in  std_logic;
        resolve_conditional : in std_logic := '1'
    );
end entity talos_bpred_gshare;

architecture rtl of talos_bpred_gshare is

    type pht_table_t is array (0 to PHT_ENTRIES-1) of std_logic_vector(1 downto 0);
    signal pht : pht_table_t := (others => "10"); -- Initialize to weakly taken

    signal ghr_reg : std_logic_vector(GHR_BITS-1 downto 0) := (others => '0');
    signal retired_ghr : std_logic_vector(GHR_BITS-1 downto 0) := (others => '0');

    signal query_idx   : integer range 0 to PHT_ENTRIES-1;
    signal resolve_idx : integer range 0 to PHT_ENTRIES-1;

begin

    -- Gshare hash: PC xor GHR
    process(fetch_pc, ghr_reg)
        variable pc_slice : std_logic_vector(GHR_BITS-1 downto 0);
    begin
        pc_slice := fetch_pc(GHR_BITS+1 downto 2);
        query_idx <= to_integer(unsigned(pc_slice xor ghr_reg));
    end process;

    -- Prediction is taken if MSB of 2-bit counter is '1' ("10" or "11")
    pred_taken   <= pht(query_idx)(1);
    spec_ghr_out <= ghr_reg;

    -- Resolution index calculation
    process(resolve_pc, resolve_ghr)
        variable pc_slice : std_logic_vector(GHR_BITS-1 downto 0);
    begin
        pc_slice := resolve_pc(GHR_BITS+1 downto 2);
        resolve_idx <= to_integer(unsigned(pc_slice xor resolve_ghr));
    end process;

    -- Global History Register and PHT Update Process
    process(clk, rst_n)
        variable first_index, second_index : integer range 0 to PHT_ENTRIES-1;
        variable first_counter, second_counter : std_logic_vector(1 downto 0);
        function step_counter(counter : std_logic_vector(1 downto 0); direction : std_logic)
            return std_logic_vector is
        begin
            if direction='1' then
                case counter is
                    when "00" => return "01";
                    when "01" => return "10";
                    when "10" | "11" => return "11";
                    when others => return "10";
                end case;
            else
                case counter is
                    when "11" => return "10";
                    when "10" => return "01";
                    when "01" | "00" => return "00";
                    when others => return "01";
                end case;
            end if;
        end function;
        variable next_history    : std_logic_vector(GHR_BITS-1 downto 0);
        variable next_retired    : std_logic_vector(GHR_BITS-1 downto 0);
    begin
        if rst_n = '0' then
            ghr_reg <= (others => '0');
            retired_ghr <= (others => '0');
            pht     <= (others => "10");
        elsif rising_edge(clk) then
            -- 1. Train the physical table only from retirement-qualified
            -- conditional packets. Two updates to one bucket compose in
            -- program order, rather than letting the last signal write
            -- discard the first increment or decrement.
            if RETIRE_HISTORY then
                if retire_valid0='1' then
                    first_index:=to_integer(unsigned(retire_pc0(GHR_BITS+1 downto 2) xor retire_ghr0));
                    first_counter:=step_counter(pht(first_index),retire_taken0);
                    pht(first_index)<=first_counter;
                end if;
                if retire_valid1='1' then
                    second_index:=to_integer(unsigned(retire_pc1(GHR_BITS+1 downto 2) xor retire_ghr1));
                    if retire_valid0='1' and first_index=second_index then
                        second_counter:=step_counter(first_counter,retire_taken1);
                    else
                        second_counter:=step_counter(pht(second_index),retire_taken1);
                    end if;
                    pht(second_index)<=second_counter;
                end if;
            elsif resolve_valid='1' and resolve_conditional='1' then
                pht(resolve_idx)<=step_counter(pht(resolve_idx),resolve_taken);
            end if;

            -- 2. Retired outcomes are ordered independent of execution.
            next_retired:=retired_ghr;
            if RETIRE_HISTORY then
                if retire_valid0='1' then
                    next_retired:=next_retired(GHR_BITS-2 downto 0) & retire_taken0;
                end if;
                if retire_valid1='1' then
                    next_retired:=next_retired(GHR_BITS-2 downto 0) & retire_taken1;
                end if;
                retired_ghr<=next_retired;
            end if;

            -- 3. In the physical core, the actual architectural redirect
            -- restores the history including the redirecting retirement.
            -- An execute-time wrong-path resolution cannot repair it early.
            if history_reset='1' then
                if RETIRE_HISTORY then ghr_reg<=next_retired;
                else ghr_reg<=(others=>'0'); end if;
            elsif not RETIRE_HISTORY and resolve_valid='1' and resolve_mispred='1' then
                if resolve_conditional='1' then
                    ghr_reg <= resolve_ghr(GHR_BITS-2 downto 0) & resolve_taken;
                else
                    ghr_reg <= resolve_ghr;
                end if;
            else
                next_history := ghr_reg;
                if fetch_advance='1' then
                    next_history := next_history(GHR_BITS-2 downto 0) & fetch_pred_taken;
                end if;
                if fetch_advance1='1' then
                    next_history := next_history(GHR_BITS-2 downto 0) & fetch_pred_taken1;
                end if;
                ghr_reg <= next_history;
            end if;
        end if;
    end process;

end architecture rtl;
