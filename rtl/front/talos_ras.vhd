-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Front-End: 16-Entry Return Address Stack (RAS) with Speculative Pointer Repair
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;

entity talos_ras is
    generic (
        DEPTH      : integer := 16;
        INDEX_BITS : integer := 4
    );
    port (
        clk             : in  std_logic;
        rst_n           : in  std_logic;

        -- Speculative Fetch Operations
        push_valid      : in  std_logic;
        push_addr       : in  std_logic_vector(ADDR_WIDTH-1 downto 0);

        pop_valid       : in  std_logic;
        pop_addr        : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        pop_valid_out   : out std_logic;

        -- Current Speculative TOS Pointer (for branch checkpointing)
        current_tos     : out std_logic_vector(INDEX_BITS downto 0);

        -- Misprediction Recovery Interface
        restore_valid   : in  std_logic;
        restore_tos     : in  std_logic_vector(INDEX_BITS downto 0)
    );
end entity talos_ras;

architecture rtl of talos_ras is

    type stack_array_t is array (0 to DEPTH-1) of std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal stack : stack_array_t := (others => (others => '0'));

    -- A count distinguishes all DEPTH entries from empty. A modulo
    -- address alone cannot represent both states.
    signal occupancy : natural range 0 to DEPTH := 0;

begin

    current_tos <= std_logic_vector(to_unsigned(occupancy, INDEX_BITS+1));

    process(occupancy, stack)
    begin
        if occupancy=0 then
            pop_addr<=(others=>'0');
            pop_valid_out<='0';
        else
            pop_addr<=stack(occupancy-1);
            pop_valid_out<='1';
        end if;
    end process;

    process(clk, rst_n)
        variable restored : natural;
    begin
        if rst_n='0' then
            occupancy<=0;
            stack<=(others=>(others=>'0'));
        elsif rising_edge(clk) then
            if restore_valid='1' then
                restored:=to_integer(unsigned(restore_tos));
                if restored<=DEPTH then occupancy<=restored; end if;
            elsif push_valid='1' then
                if pop_valid='1' and occupancy>0 then
                    -- Coroutine-style replacement of the current top.
                    stack(occupancy-1)<=push_addr;
                elsif occupancy<DEPTH then
                    stack(occupancy)<=push_addr;
                    occupancy<=occupancy+1;
                else
                    -- Keep the newest DEPTH links, discarding the oldest.
                    for i in 0 to DEPTH-2 loop
                        stack(i)<=stack(i+1);
                    end loop;
                    stack(DEPTH-1)<=push_addr;
                end if;
            elsif pop_valid='1' and occupancy>0 then
                occupancy<=occupancy-1;
            end if;
        end if;
    end process;

end architecture rtl;
