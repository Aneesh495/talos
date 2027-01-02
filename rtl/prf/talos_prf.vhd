-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Physical Register File: Configurable Multi-Port Register File with CDB Write Bypass
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;

entity talos_prf is
    generic (
        PREGS    : integer := PHYS_REG_COUNT;
        TAG_BITS : integer := PHYS_REG_BITS
    );
    port (
        clk      : in  std_logic;
        rst_n    : in  std_logic;

        -- 11 Read Ports (Combinational with Intra-Cycle CDB Bypass)
        raddr0   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata0   : out std_logic_vector(XLEN-1 downto 0);

        raddr1   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata1   : out std_logic_vector(XLEN-1 downto 0);

        raddr2   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata2   : out std_logic_vector(XLEN-1 downto 0);

        raddr3   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata3   : out std_logic_vector(XLEN-1 downto 0);

        raddr4   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata4   : out std_logic_vector(XLEN-1 downto 0);

        raddr5   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata5   : out std_logic_vector(XLEN-1 downto 0);

        raddr6   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata6   : out std_logic_vector(XLEN-1 downto 0);
        raddr7   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata7   : out std_logic_vector(XLEN-1 downto 0);
        raddr8   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata8   : out std_logic_vector(XLEN-1 downto 0);
        raddr9   : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata9   : out std_logic_vector(XLEN-1 downto 0);
        raddr10  : in  std_logic_vector(TAG_BITS-1 downto 0);
        rdata10  : out std_logic_vector(XLEN-1 downto 0);

        -- Common Data Bus Write Ports (6 Concurrent Channels)
        cdb_valid  : in std_logic_vector(CDB_CHANNELS-1 downto 0);
        cdb_tags   : in std_logic_vector(CDB_CHANNELS*TAG_BITS-1 downto 0);
        cdb_values : in std_logic_vector(CDB_CHANNELS*XLEN-1 downto 0)
    );
end entity talos_prf;

architecture rtl of talos_prf is

    type reg_array_t is array (0 to PREGS-1) of std_logic_vector(XLEN-1 downto 0);
    signal reg_file : reg_array_t := (others => (others => '0'));

    function required_bits(entries : integer) return natural is
        variable n : integer := entries-1;
        variable bits : natural := 0;
    begin
        while n > 0 loop
            n := n / 2;
            bits := bits + 1;
        end loop;
        return bits;
    end function;

    -- Read port with priority CDB bypass
    function read_with_bypass(
        addr     : std_logic_vector(TAG_BITS-1 downto 0);
        storage  : reg_array_t;
        valids   : std_logic_vector(CDB_CHANNELS-1 downto 0);
        tags     : std_logic_vector(CDB_CHANNELS*TAG_BITS-1 downto 0);
        values   : std_logic_vector(CDB_CHANNELS*XLEN-1 downto 0)
    ) return std_logic_vector is
        variable a_int : integer range 0 to PREGS-1;
    begin
        a_int := to_integer(unsigned(addr));
        -- p0 is hardwired zero
        if a_int = 0 then
            return (XLEN-1 downto 0 => '0');
        end if;

        -- Intra-cycle bypass: Check active CDB broadcasts
        for c in 0 to CDB_CHANNELS-1 loop
            if valids(c) = '1' and tags((c+1)*TAG_BITS-1 downto c*TAG_BITS) = addr then
                return values((c+1)*XLEN-1 downto c*XLEN);
            end if;
        end loop;

        -- Return storage value
        return storage(a_int);
    end function read_with_bypass;

begin

    assert PREGS >= 2 and TAG_BITS >= required_bits(PREGS)
        report "Physical register file geometry cannot represent all entries" severity failure;

    -- Combinational Read Ports
    rdata0 <= read_with_bypass(raddr0, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata1 <= read_with_bypass(raddr1, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata2 <= read_with_bypass(raddr2, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata3 <= read_with_bypass(raddr3, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata4 <= read_with_bypass(raddr4, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata5 <= read_with_bypass(raddr5, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata6 <= read_with_bypass(raddr6, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata7 <= read_with_bypass(raddr7, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata8 <= read_with_bypass(raddr8, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata9 <= read_with_bypass(raddr9, reg_file, cdb_valid, cdb_tags, cdb_values);
    rdata10 <= read_with_bypass(raddr10, reg_file, cdb_valid, cdb_tags, cdb_values);

    -- Synchronous Write Ports from CDB
    process(clk, rst_n)
        variable tag_int : integer range 0 to PREGS-1;
    begin
        if rst_n = '0' then
            reg_file <= (others => (others => '0'));
        elsif rising_edge(clk) then
            for c in 0 to CDB_CHANNELS-1 loop
                if cdb_valid(c) = '1' then
                    tag_int := to_integer(unsigned(cdb_tags((c+1)*TAG_BITS-1 downto c*TAG_BITS)));
                    if tag_int /= 0 then
                        reg_file(tag_int) <= cdb_values((c+1)*XLEN-1 downto c*XLEN);
                    end if;
                end if;
            end loop;
        end if;
    end process;

end architecture rtl;
