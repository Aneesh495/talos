-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Testbench: IEEE-754 Floating-Point Unit Top Pipeline
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;
use work.talos_fpu_pkg.all;

entity tb_talos_fpu is
end entity tb_talos_fpu;

architecture sim of tb_talos_fpu is

    constant CLK_PERIOD : time := 10 ns;

    signal clk         : std_logic := '0';
    signal rst_n       : std_logic := '0';
    signal flush       : std_logic := '0';

    signal req_val     : std_logic := '0';
    signal fpu_op      : fpu_op_t := FPU_ADD;
    signal src1        : std_logic_vector(31 downto 0) := (others => '0');
    signal src2        : std_logic_vector(31 downto 0) := (others => '0');
    signal src3        : std_logic_vector(31 downto 0) := (others => '0');
    signal rm          : std_logic_vector(2 downto 0) := "000";
    signal resp_val    : std_logic;
    signal resp_data   : std_logic_vector(31 downto 0);
    signal resp_flags  : std_logic_vector(4 downto 0);
    signal rob_idx_in  : std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');
    signal rd_phys_in  : std_logic_vector(PHYS_REG_BITS-1 downto 0) := (others => '0');
    signal rob_idx_out : std_logic_vector(ROB_INDEX_BITS-1 downto 0);
    signal rd_phys_out : std_logic_vector(PHYS_REG_BITS-1 downto 0);

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.talos_fpu_top
        port map (
            clk         => clk,
            rst_n       => rst_n,
            flush       => flush,
            req_val     => req_val,
            fpu_op      => fpu_op,
            src1        => src1,
            src2        => src2,
            src3        => src3,
            rm          => rm,
            rob_idx_in  => rob_idx_in,
            rd_phys_in  => rd_phys_in,
            resp_val    => resp_val,
            resp_data   => resp_data,
            resp_flags  => resp_flags,
            rob_idx_out => rob_idx_out,
            rd_phys_out => rd_phys_out
        );

    process
        variable conversion_failures : natural := 0;
        variable conversion_cases : natural := 0;
        type words_by_mode_t is array (0 to 4) of std_logic_vector(31 downto 0);
        type flags_by_mode_t is array (0 to 4) of std_logic_vector(4 downto 0);
        type modes_t is array (0 to 4) of std_logic_vector(2 downto 0);
        constant MUL_MODES : modes_t := (RM_RNE, RM_RTZ, RM_RDN, RM_RUP, RM_RMM);
        type mul_case_t is record
            a, b : std_logic_vector(31 downto 0);
            values : words_by_mode_t;
            flags : flags_by_mode_t;
        end record;
        type mul_cases_t is array (natural range <>) of mul_case_t;
        -- Expected results from exact dyadic integer magnitudes and
        -- neighboring binary32 encodings, not the RTL normalization path.
        constant MUL_CASES : mul_cases_t := (
            (x"3F800000", x"3F800000", (x"3F800000", x"3F800000", x"3F800000", x"3F800000", x"3F800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800001", x"3FC00000", (x"3FC00002", x"3FC00001", x"3FC00001", x"3FC00002", x"3FC00002"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"BF800001", x"3FC00000", (x"BFC00002", x"BFC00001", x"BFC00002", x"BFC00001", x"BFC00002"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800003", x"3FC00000", (x"3FC00004", x"3FC00004", x"3FC00004", x"3FC00005", x"3FC00005"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3FFFFFFF", x"3F800001", (x"40000000", x"40000000", x"40000000", x"40000001", x"40000000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"00800000", x"3F000000", (x"00400000", x"00400000", x"00400000", x"00400000", x"00400000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00800000", x"3F7FFFFF", (x"00800000", x"007FFFFF", x"007FFFFF", x"00800000", x"00800000"),
             ("00001", "00011", "00011", "00001", "00001")),
            (x"80800000", x"3F7FFFFF", (x"80800000", x"807FFFFF", x"80800000", x"807FFFFF", x"80800000"),
             ("00001", "00011", "00001", "00011", "00001")),
            (x"00000001", x"3F000000", (x"00000000", x"00000000", x"00000000", x"00000001", x"00000001"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"80000001", x"3F000000", (x"80000000", x"80000000", x"80000001", x"80000000", x"80000001"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"00000003", x"3F000000", (x"00000002", x"00000001", x"00000001", x"00000002", x"00000002"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"00000001", x"40000000", (x"00000002", x"00000002", x"00000002", x"00000002", x"00000002"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"007FFFFF", x"3F800000", (x"007FFFFF", x"007FFFFF", x"007FFFFF", x"007FFFFF", x"007FFFFF"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"007FFFFF", x"40000000", (x"00FFFFFE", x"00FFFFFE", x"00FFFFFE", x"00FFFFFE", x"00FFFFFE"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00000001", x"00000001", (x"00000000", x"00000000", x"00000000", x"00000001", x"00000000"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"80000001", x"00000001", (x"80000000", x"80000000", x"80000001", x"80000000", x"80000000"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"7F7FFFFF", x"40000000", (x"7F800000", x"7F7FFFFF", x"7F7FFFFF", x"7F800000", x"7F800000"),
             ("00101", "00101", "00101", "00101", "00101")),
            (x"FF7FFFFF", x"40000000", (x"FF800000", x"FF7FFFFF", x"FF800000", x"FF7FFFFF", x"FF800000"),
             ("00101", "00101", "00101", "00101", "00101")),
            (x"7F7FFFFF", x"3F800000", (x"7F7FFFFF", x"7F7FFFFF", x"7F7FFFFF", x"7F7FFFFF", x"7F7FFFFF"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F800000", x"00000000", (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"FF800000", x"80000000", (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"7FC00000", x"3F800000", (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F800001", x"3F800000", (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"FF800000", x"BF800000", (x"7F800000", x"7F800000", x"7F800000", x"7F800000", x"7F800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"80000000", x"3F800000", (x"80000000", x"80000000", x"80000000", x"80000000", x"80000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00000000", x"BF800000", (x"80000000", x"80000000", x"80000000", x"80000000", x"80000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"1FAA70EE", x"7F538375", (x"5F8CD29A", x"5F8CD299", x"5F8CD299", x"5F8CD29A", x"5F8CD29A"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"80680C02", x"FF325B79", (x"4010FB0E", x"4010FB0D", x"4010FB0D", x"4010FB0E", x"4010FB0E"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"002FEE56", x"053A51BD", (x"00000000", x"00000000", x"00000000", x"00000001", x"00000000"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"1FD4EBEA", x"05182A41", (x"00000000", x"00000000", x"00000000", x"00000001", x"00000000"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"800D18BE", x"BF82E905", (x"000D64F9", x"000D64F8", x"000D64F8", x"000D64F9", x"000D64F9"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"1F85C8D2", x"BFBFD209", (x"9FC87D30", x"9FC87D30", x"9FC87D31", x"9FC87D30", x"9FC87D30"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"00379026", x"3FE6694D", (x"006404BA", x"006404B9", x"006404B9", x"006404BA", x"006404BA"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"C07A42BA", x"056472D1", (x"865F53AC", x"865F53AB", x"865F53AC", x"865F53AB", x"865F53AC"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"8058F48E", x"FF41F295", (x"4006C954", x"4006C954", x"4006C954", x"4006C955", x"4006C954"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"9FA5F9A2", x"85252C99", (x"00000000", x"00000000", x"00000000", x"00000001", x"00000000"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"004EE5F6", x"3F96A4DD", (x"005CDB1B", x"005CDB1B", x"005CDB1B", x"005CDB1C", x"005CDB1B"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"40708D8A", x"05051F61", (x"05FA2E0A", x"05FA2E09", x"05FA2E09", x"05FA2E0A", x"05FA2E0A"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"C02B045E", x"FF09A025", (x"7F800000", x"7F7FFFFF", x"7F7FFFFF", x"7F800000", x"7F800000"),
             ("00101", "00101", "00101", "00101", "00101")),
            (x"9FB59E72", x"7F6B6B29", (x"DFA70479", x"DFA70478", x"DFA70479", x"DFA70478", x"DFA70479"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"9FB2EFC6", x"BFE4046D", (x"201F60A4", x"201F60A4", x"201F60A4", x"201F60A5", x"201F60A4"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"9FC4CC5A", x"3FA32FF1", (x"9FFAE5F0", x"9FFAE5F0", x"9FFAE5F1", x"9FFAE5F0", x"9FFAE5F0"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"1FE0482E", x"FF12F1B5", (x"DF80BCED", x"DF80BCEC", x"DF80BCED", x"DF80BCEC", x"DF80BCED"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"1FE1B742", x"055B8DB9", (x"00000000", x"00000000", x"00000000", x"00000001", x"00000000"),
             ("00011", "00011", "00011", "00011", "00011")),
            (x"C060AD96", x"3FA787FD", (x"C0930896", x"C0930896", x"C0930897", x"C0930896", x"C0930896"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"8043FF2A", x"0527A481", (x"80000000", x"80000000", x"80000001", x"80000000", x"80000000"),
             ("00011", "00011", "00011", "00011", "00011"))
        );
        type add_case_t is record
            a, b : std_logic_vector(31 downto 0);
            operation : fpu_op_t;
            values : words_by_mode_t;
            flags : flags_by_mode_t;
        end record;
        type add_cases_t is array (natural range <>) of add_case_t;
        -- Exact signed sums in units of the smallest subnormal; rounded
        -- neighboring encodings are independent of the alignment circuit.
        constant ADD_CASES : add_cases_t := (
            (x"3F800000", x"33800000", FPU_ADD,
             (x"3F800000", x"3F800000", x"3F800000", x"3F800001", x"3F800001"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"33800000", FPU_SUB,
             (x"3F7FFFFF", x"3F7FFFFF", x"3F7FFFFF", x"3F7FFFFF", x"3F7FFFFF"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800001", x"33800000", FPU_ADD,
             (x"3F800002", x"3F800001", x"3F800001", x"3F800002", x"3F800002"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800001", x"33800000", FPU_SUB,
             (x"3F800000", x"3F800000", x"3F800000", x"3F800001", x"3F800001"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"BF800000", x"B3800000", FPU_ADD,
             (x"BF800000", x"BF800000", x"BF800001", x"BF800000", x"BF800001"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"BF800000", x"B3800000", FPU_SUB,
             (x"BF7FFFFF", x"BF7FFFFF", x"BF7FFFFF", x"BF7FFFFF", x"BF7FFFFF"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800000", x"00000001", FPU_ADD,
             (x"3F800000", x"3F800000", x"3F800000", x"3F800001", x"3F800000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"00000001", FPU_SUB,
             (x"3F800000", x"3F7FFFFF", x"3F7FFFFF", x"3F800000", x"3F800000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"BF800000", x"00000001", FPU_ADD,
             (x"BF800000", x"BF7FFFFF", x"BF800000", x"BF7FFFFF", x"BF800000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"BF800000", x"00000001", FPU_SUB,
             (x"BF800000", x"BF800000", x"BF800001", x"BF800000", x"BF800000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800001", x"3F800000", FPU_ADD,
             (x"40000000", x"40000000", x"40000000", x"40000001", x"40000001"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800001", x"3F800000", FPU_SUB,
             (x"34000000", x"34000000", x"34000000", x"34000000", x"34000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800000", x"3F7FFFFF", FPU_ADD,
             (x"40000000", x"3FFFFFFF", x"3FFFFFFF", x"40000000", x"40000000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"3F7FFFFF", FPU_SUB,
             (x"33800000", x"33800000", x"33800000", x"33800000", x"33800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800000", x"BF800000", FPU_ADD,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800000", x"BF800000", FPU_SUB,
             (x"40000000", x"40000000", x"40000000", x"40000000", x"40000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00800000", x"807FFFFF", FPU_ADD,
             (x"00000001", x"00000001", x"00000001", x"00000001", x"00000001"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00800000", x"807FFFFF", FPU_SUB,
             (x"00FFFFFF", x"00FFFFFF", x"00FFFFFF", x"00FFFFFF", x"00FFFFFF"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00800000", x"00000001", FPU_ADD,
             (x"00800001", x"00800001", x"00800001", x"00800001", x"00800001"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00800000", x"00000001", FPU_SUB,
             (x"007FFFFF", x"007FFFFF", x"007FFFFF", x"007FFFFF", x"007FFFFF"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"007FFFFF", x"00000001", FPU_ADD,
             (x"00800000", x"00800000", x"00800000", x"00800000", x"00800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"007FFFFF", x"00000001", FPU_SUB,
             (x"007FFFFE", x"007FFFFE", x"007FFFFE", x"007FFFFE", x"007FFFFE"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00000001", x"00000001", FPU_ADD,
             (x"00000002", x"00000002", x"00000002", x"00000002", x"00000002"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00000001", x"00000001", FPU_SUB,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"80000001", x"00000001", FPU_ADD,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"80000001", x"00000001", FPU_SUB,
             (x"80000002", x"80000002", x"80000002", x"80000002", x"80000002"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00000000", x"80000000", FPU_ADD,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"00000000", x"80000000", FPU_SUB,
             (x"00000000", x"00000000", x"00000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"80000000", x"80000000", FPU_ADD,
             (x"80000000", x"80000000", x"80000000", x"80000000", x"80000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"80000000", x"80000000", FPU_SUB,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F7FFFFF", x"7F7FFFFF", FPU_ADD,
             (x"7F800000", x"7F7FFFFF", x"7F7FFFFF", x"7F800000", x"7F800000"),
             ("00101", "00101", "00101", "00101", "00101")),
            (x"7F7FFFFF", x"7F7FFFFF", FPU_SUB,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"FF7FFFFF", x"FF7FFFFF", FPU_ADD,
             (x"FF800000", x"FF7FFFFF", x"FF800000", x"FF7FFFFF", x"FF800000"),
             ("00101", "00101", "00101", "00101", "00101")),
            (x"FF7FFFFF", x"FF7FFFFF", FPU_SUB,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F800000", x"FF800000", FPU_ADD,
             (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"7F800000", x"FF800000", FPU_SUB,
             (x"7F800000", x"7F800000", x"7F800000", x"7F800000", x"7F800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F800000", x"7F800000", FPU_ADD,
             (x"7F800000", x"7F800000", x"7F800000", x"7F800000", x"7F800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F800000", x"7F800000", FPU_SUB,
             (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"FF800000", x"3F800000", FPU_ADD,
             (x"FF800000", x"FF800000", x"FF800000", x"FF800000", x"FF800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"FF800000", x"3F800000", FPU_SUB,
             (x"FF800000", x"FF800000", x"FF800000", x"FF800000", x"FF800000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7FC00000", x"3F800000", FPU_ADD,
             (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7FC00000", x"3F800000", FPU_SUB,
             (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"7F800001", x"3F800000", FPU_ADD,
             (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"7F800001", x"3F800000", FPU_SUB,
             (x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000", x"7FC00000"),
             ("10000", "10000", "10000", "10000", "10000")),
            (x"C1200000", x"41200000", FPU_ADD,
             (x"00000000", x"00000000", x"80000000", x"00000000", x"00000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"C1200000", x"41200000", FPU_SUB,
             (x"C1A00000", x"C1A00000", x"C1A00000", x"C1A00000", x"C1A00000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"4F000000", x"3F800000", FPU_ADD,
             (x"4F000000", x"4F000000", x"4F000000", x"4F000001", x"4F000000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"4F000000", x"3F800000", FPU_SUB,
             (x"4F000000", x"4EFFFFFF", x"4EFFFFFF", x"4F000000", x"4F000000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"3E800001", FPU_ADD,
             (x"3FA00000", x"3FA00000", x"3FA00000", x"3FA00001", x"3FA00000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"3E800001", FPU_SUB,
             (x"3F400000", x"3F3FFFFF", x"3F3FFFFF", x"3F400000", x"3F400000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"3DFFFFFF", FPU_ADD,
             (x"3F900000", x"3F8FFFFF", x"3F8FFFFF", x"3F900000", x"3F900000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800000", x"3DFFFFFF", FPU_SUB,
             (x"3F600000", x"3F600000", x"3F600000", x"3F600001", x"3F600000"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3FFFFFFF", x"3F800001", FPU_ADD,
             (x"40400000", x"40400000", x"40400000", x"40400000", x"40400000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3FFFFFFF", x"3F800001", FPU_SUB,
             (x"3F7FFFFC", x"3F7FFFFC", x"3F7FFFFC", x"3F7FFFFC", x"3F7FFFFC"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"3F800002", x"3F800001", FPU_ADD,
             (x"40000002", x"40000001", x"40000001", x"40000002", x"40000002"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"3F800002", x"3F800001", FPU_SUB,
             (x"34000000", x"34000000", x"34000000", x"34000000", x"34000000"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"DD57248E", x"DD4A6295", FPU_ADD,
             (x"DDD0C392", x"DDD0C391", x"DDD0C392", x"DDD0C391", x"DDD0C392"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"DD57248E", x"DD4A6295", FPU_SUB,
             (x"DB4C1F90", x"DB4C1F90", x"DB4C1F90", x"DB4C1F90", x"DB4C1F90"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"000A52F0", x"8B70C98F", FPU_ADD,
             (x"8B70C98F", x"8B70C98E", x"8B70C98F", x"8B70C98E", x"8B70C98F"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"000A52F0", x"8B70C98F", FPU_SUB,
             (x"0B70C98F", x"0B70C98F", x"0B70C98F", x"0B70C990", x"0B70C98F"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"F06F29A2", x"CD7C9C99", FPU_ADD,
             (x"F06F29A2", x"F06F29A2", x"F06F29A3", x"F06F29A2", x"F06F29A2"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"F06F29A2", x"CD7C9C99", FPU_SUB,
             (x"F06F29A2", x"F06F29A1", x"F06F29A2", x"F06F29A1", x"F06F29A2"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"9D18DD24", x"9D528633", FPU_ADD,
             (x"9DB5B1AC", x"9DB5B1AB", x"9DB5B1AC", x"9DB5B1AB", x"9DB5B1AC"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"9D18DD24", x"9D528633", FPU_SUB,
             (x"1C66A43C", x"1C66A43C", x"1C66A43C", x"1C66A43C", x"1C66A43C"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"801315F6", x"E52D14DD", FPU_ADD,
             (x"E52D14DD", x"E52D14DD", x"E52D14DE", x"E52D14DD", x"E52D14DD"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"801315F6", x"E52D14DD", FPU_SUB,
             (x"652D14DD", x"652D14DC", x"652D14DC", x"652D14DD", x"652D14DD"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"DF9E1098", x"30EA5B17", FPU_ADD,
             (x"DF9E1098", x"DF9E1097", x"DF9E1098", x"DF9E1097", x"DF9E1098"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"DF9E1098", x"30EA5B17", FPU_SUB,
             (x"DF9E1098", x"DF9E1098", x"DF9E1099", x"DF9E1098", x"DF9E1098"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"FDDFBD8A", x"FDCA8F61", FPU_ADD,
             (x"FE552676", x"FE552675", x"FE552676", x"FE552675", x"FE552676"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"FDDFBD8A", x"FDCA8F61", FPU_SUB,
             (x"FC297148", x"FC297148", x"FC297148", x"FC297148", x"FC297148"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"0051E14C", x"B4C7AC3B", FPU_ADD,
             (x"B4C7AC3B", x"B4C7AC3A", x"B4C7AC3B", x"B4C7AC3A", x"B4C7AC3B"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"0051E14C", x"B4C7AC3B", FPU_SUB,
             (x"34C7AC3B", x"34C7AC3B", x"34C7AC3B", x"34C7AC3C", x"34C7AC3B"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"CAF5345E", x"5AEE1025", FPU_ADD,
             (x"5AEE1025", x"5AEE1024", x"5AEE1024", x"5AEE1025", x"5AEE1025"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"CAF5345E", x"5AEE1025", FPU_SUB,
             (x"DAEE1025", x"DAEE1025", x"DAEE1026", x"DAEE1025", x"DAEE1025"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"48918340", x"C8DE1D9F", FPU_ADD,
             (x"C81934BE", x"C81934BE", x"C81934BE", x"C81934BE", x"C81934BE"),
             ("00000", "00000", "00000", "00000", "00000")),
            (x"48918340", x"C8DE1D9F", FPU_SUB,
             (x"4937D070", x"4937D06F", x"4937D06F", x"4937D070", x"4937D070"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"800ACE72", x"EADEDB29", FPU_ADD,
             (x"EADEDB29", x"EADEDB29", x"EADEDB2A", x"EADEDB29", x"EADEDB29"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"800ACE72", x"EADEDB29", FPU_SUB,
             (x"6ADEDB29", x"6ADEDB28", x"6ADEDB28", x"6ADEDB29", x"6ADEDB29"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"5C136A74", x"0B299343", FPU_ADD,
             (x"5C136A74", x"5C136A74", x"5C136A74", x"5C136A75", x"5C136A74"),
             ("00001", "00001", "00001", "00001", "00001")),
            (x"5C136A74", x"0B299343", FPU_SUB,
             (x"5C136A74", x"5C136A73", x"5C136A73", x"5C136A74", x"5C136A74"),
             ("00001", "00001", "00001", "00001", "00001"))
        );
        variable pipeline_failures : natural := 0;
        variable pipeline_cases : natural := 0;

        procedure issue_tagged(
            operation : fpu_op_t;
            a, b : std_logic_vector(31 downto 0);
            rob, phys : natural;
            kill : std_logic := '0'
        ) is
        begin
            req_val <= '1';
            fpu_op <= operation;
            src1 <= a;
            src2 <= b;
            rm <= RM_RNE;
            rob_idx_in <= std_logic_vector(to_unsigned(rob, ROB_INDEX_BITS));
            rd_phys_in <= std_logic_vector(to_unsigned(phys, PHYS_REG_BITS));
            flush <= kill;
            wait until rising_edge(clk);
            req_val <= '0';
            wait for 1 ns;
            -- Release the flush before checking: a killed operation must
            -- not reappear as valid even with the output mask removed.
            flush <= '0';
            wait for 1 ns;
        end procedure;

        procedure expect_response(
            label_text : string;
            expected : std_logic_vector(31 downto 0);
            rob, phys : natural
        ) is
        begin
            pipeline_cases := pipeline_cases + 1;
            if resp_val /= '1' or resp_data /= expected or resp_flags /= "00000" or
               unsigned(rob_idx_out) /= rob or unsigned(rd_phys_out) /= phys then
                pipeline_failures := pipeline_failures + 1;
                report label_text & ": valid=" & std_logic'image(resp_val) &
                    " data=" & to_hstring(resp_data) &
                    " rob=" & to_hstring(rob_idx_out) & " phys=" & to_hstring(rd_phys_out)
                    severity note;
            end if;
        end procedure;

        procedure expect_killed(label_text : string) is
        begin
            pipeline_cases := pipeline_cases + 1;
            if resp_val /= '0' then
                pipeline_failures := pipeline_failures + 1;
                report label_text & ": unexpected valid data=" & to_hstring(resp_data) &
                    " rob=" & to_hstring(rob_idx_out) & " phys=" & to_hstring(rd_phys_out)
                    severity note;
            end if;
        end procedure;

        procedure check_signed_cvt(
            value : std_logic_vector(31 downto 0);
            mode : std_logic_vector(2 downto 0);
            expected : std_logic_vector(31 downto 0);
            expected_flags : std_logic_vector(4 downto 0);
            unused : std_logic_vector(31 downto 0) := x"00000000";
            operation : fpu_op_t := FPU_CVT_W_S;
            third : std_logic_vector(31 downto 0) := x"00000000"
        ) is
        begin
            req_val <= '1';
            fpu_op <= operation;
            src1 <= value;
            src2 <= unused;
            src3 <= third;
            rm <= mode;
            wait until rising_edge(clk);
            req_val <= '0';
            wait for 1 ns;
            conversion_cases := conversion_cases + 1;
            if resp_val /= '1' or resp_data /= expected or resp_flags /= expected_flags then
                conversion_failures := conversion_failures + 1;
                report fpu_op_t'image(operation) & " " & to_hstring(value) & " second=" & to_hstring(unused) & " rm=" & to_hstring(mode) &
                    " expected=" & to_hstring(expected) & "/" & to_hstring(expected_flags) &
                    " observed=" & to_hstring(resp_data) & "/" & to_hstring(resp_flags)
                    severity note;
            end if;
            wait until rising_edge(clk);
        end procedure;
    begin
        report "[TEST] Starting tb_talos_fpu verification...";

        rst_n <= '0';
        wait for 20 ns;
        rst_n <= '1';
        wait until rising_edge(clk);

        -- 1. FADD: 1.5f + 2.5f = 4.0f (0x3FC00000 + 0x40200000 = 0x40800000)
        req_val <= '1';
        fpu_op  <= FPU_ADD;
        src1    <= x"3FC00000";
        src2    <= x"40200000";
        wait until rising_edge(clk);
        req_val <= '0';

        wait until resp_val = '1';
        assert resp_data = x"40800000" report "FADD failed" severity failure;
        wait until rising_edge(clk);

        -- 2. FSUB: 4.0f - 1.5f = 2.5f (0x40800000 - 0x3FC00000 = 0x40200000)
        req_val <= '1';
        fpu_op  <= FPU_SUB;
        src1    <= x"40800000";
        src2    <= x"3FC00000";
        wait until rising_edge(clk);
        req_val <= '0';

        wait until resp_val = '1';
        assert resp_data = x"40200000" report "FSUB failed" severity failure;
        wait until rising_edge(clk);

        -- 3. FMUL: 2.0f * 3.0f = 6.0f (0x40000000 * 0x40400000 = 0x40C00000)
        req_val <= '1';
        fpu_op  <= FPU_MUL;
        src1    <= x"40000000";
        src2    <= x"40400000";
        wait until rising_edge(clk);
        req_val <= '0';

        wait until resp_val = '1';
        assert resp_data = x"40C00000" report "FMUL failed" severity failure;
        wait until rising_edge(clk);

        -- 4. FCVT_S_W: integer 10 -> float 10.0f (0x41200000)
        req_val <= '1';
        fpu_op  <= FPU_CVT_S_W;
        src1    <= std_logic_vector(to_signed(10, 32));
        wait until rising_edge(clk);
        req_val <= '0';

        wait until resp_val = '1';
        assert resp_data = x"41200000" report "FCVT_S_W failed" severity failure;
        wait until rising_edge(clk);


        -- Independent binary32 encodings, signed results and fflags.
        check_signed_cvt(x"3F800000", RM_RNE, x"00000001", "00000");
        check_signed_cvt(x"BF800000", RM_RNE, x"FFFFFFFF", "00000");
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000");
        check_signed_cvt(x"80000000", RM_RDN, x"00000000", "00000");
        check_signed_cvt(x"C0300000", RM_RNE, x"FFFFFFFD", "00001");
        check_signed_cvt(x"C0300000", RM_RTZ, x"FFFFFFFE", "00001");
        check_signed_cvt(x"C0300000", RM_RDN, x"FFFFFFFD", "00001");
        check_signed_cvt(x"C0300000", RM_RUP, x"FFFFFFFE", "00001");
        check_signed_cvt(x"C0300000", RM_RMM, x"FFFFFFFD", "00001");
        check_signed_cvt(x"40200000", RM_RNE, x"00000002", "00001");
        check_signed_cvt(x"40600000", RM_RNE, x"00000004", "00001");
        check_signed_cvt(x"40200000", RM_RMM, x"00000003", "00001");
        check_signed_cvt(x"C0200000", RM_RNE, x"FFFFFFFE", "00001");
        check_signed_cvt(x"C0200000", RM_RMM, x"FFFFFFFD", "00001");
        check_signed_cvt(x"3EFFFFFF", RM_RNE, x"00000000", "00001");
        check_signed_cvt(x"3F000000", RM_RNE, x"00000000", "00001");
        check_signed_cvt(x"3F000001", RM_RNE, x"00000001", "00001");
        check_signed_cvt(x"BF000000", RM_RMM, x"FFFFFFFF", "00001");
        check_signed_cvt(x"3F000000", RM_RMM, x"00000001", "00001");
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00001");
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00001");
        check_signed_cvt(x"80000001", RM_RDN, x"FFFFFFFF", "00001");
        check_signed_cvt(x"80000001", RM_RUP, x"00000000", "00001");
        check_signed_cvt(x"4EFFFFFF", RM_RNE, x"7FFFFF80", "00000");
        check_signed_cvt(x"4F000000", RM_RTZ, x"7FFFFFFF", "10000");
        check_signed_cvt(x"CF000000", RM_RNE, x"80000000", "00000");
        check_signed_cvt(x"CF000001", RM_RUP, x"80000000", "10000");
        check_signed_cvt(x"4F800000", RM_RNE, x"7FFFFFFF", "10000");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7FFFFFFF", "10000");
        check_signed_cvt(x"FF7FFFFF", RM_RUP, x"80000000", "10000");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FFFFFFF", "10000");
        check_signed_cvt(x"FF800000", RM_RNE, x"80000000", "10000");
        check_signed_cvt(x"7FC00000", RM_RNE, x"7FFFFFFF", "10000");
        check_signed_cvt(x"FFC00000", RM_RNE, x"7FFFFFFF", "10000");
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FFFFFFF", "10000");
        check_signed_cvt(x"3F800000", RM_RNE, x"00000001", "00000", x"7FC00000");
        check_signed_cvt(x"3F400000", RM_RDN, x"00000000", "00001");
        check_signed_cvt(x"3F400000", RM_RUP, x"00000001", "00001");
        check_signed_cvt(x"BF400000", RM_RTZ, x"00000000", "00001");
        assert conversion_failures = 0
            report integer'image(conversion_failures) & " of " & integer'image(conversion_cases) &
                " signed conversion checks failed" severity failure;
        report "Signed conversion checks passed: " & integer'image(conversion_cases);


        conversion_cases := 0;
        conversion_failures := 0;
        -- Signed integer bits are not binary32 inputs. Expected words
        -- independently derived by exact integer quotient and remainder.
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"00000001", RM_RNE, x"3F800000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FFFFFFFF", RM_RNE, x"BF800000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"0000000A", RM_RNE, x"41200000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FFFFFFF6", RM_RNE, x"C1200000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"4AFFFFFE", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"00800000", RM_RNE, x"4B000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"00FFFFFF", RM_RNE, x"4B7FFFFF", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000000", RM_RNE, x"4B800000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000001", RM_RNE, x"4B800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000001", RM_RTZ, x"4B800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000001", RM_RDN, x"4B800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000001", RM_RUP, x"4B800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000001", RM_RMM, x"4B800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000003", RM_RNE, x"4B800002", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000003", RM_RTZ, x"4B800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000003", RM_RDN, x"4B800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000003", RM_RUP, x"4B800002", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"01000003", RM_RMM, x"4B800002", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFF", RM_RNE, x"CB800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFF", RM_RTZ, x"CB800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFF", RM_RDN, x"CB800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFF", RM_RUP, x"CB800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFF", RM_RMM, x"CB800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFD", RM_RNE, x"CB800002", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFD", RM_RTZ, x"CB800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFD", RM_RDN, x"CB800002", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFD", RM_RUP, x"CB800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FEFFFFFD", RM_RMM, x"CB800002", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FFFFFFF", RM_RNE, x"4F000000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FFFFFFF", RM_RTZ, x"4EFFFFFF", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FFFFFFF", RM_RDN, x"4EFFFFFF", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FFFFFFF", RM_RUP, x"4F000000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FFFFFFF", RM_RMM, x"4F000000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000000", RM_RNE, x"CF000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000000", RM_RTZ, x"CF000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000000", RM_RDN, x"CF000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000000", RM_RUP, x"CF000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000000", RM_RMM, x"CF000000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000001", RM_RNE, x"CF000000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000001", RM_RTZ, x"CEFFFFFF", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000001", RM_RDN, x"CF000000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000001", RM_RUP, x"CEFFFFFF", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"80000001", RM_RMM, x"CF000000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FC00000", RM_RNE, x"4EFF8000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FC00000", RM_RTZ, x"4EFF8000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FC00000", RM_RDN, x"4EFF8000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FC00000", RM_RUP, x"4EFF8000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7FC00000", RM_RMM, x"4EFF8000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"FFC00000", RM_RNE, x"CA800000", "00000", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7F800001", RM_RNE, x"4EFF0000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7F800001", RM_RTZ, x"4EFF0000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7F800001", RM_RDN, x"4EFF0000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7F800001", RM_RUP, x"4EFF0001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"7F800001", RM_RMM, x"4EFF0000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"40000040", RM_RNE, x"4E800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"40000040", RM_RTZ, x"4E800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"40000040", RM_RDN, x"4E800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"40000040", RM_RUP, x"4E800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"40000040", RM_RMM, x"4E800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"BFFFFFC0", RM_RNE, x"CE800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"BFFFFFC0", RM_RTZ, x"CE800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"BFFFFFC0", RM_RDN, x"CE800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"BFFFFFC0", RM_RUP, x"CE800000", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"BFFFFFC0", RM_RMM, x"CE800001", "00001", x"00000000", FPU_CVT_S_W);
        check_signed_cvt(x"0000000A", RM_RNE, x"41200000", "00000", x"7FC00000", FPU_CVT_S_W);
        assert conversion_failures = 0
            report integer'image(conversion_failures) & " of " & integer'image(conversion_cases) &
                " signed word-to-float checks failed" severity failure;
        report "Signed word-to-float checks passed: " & integer'image(conversion_cases);


        conversion_cases := 0;
        conversion_failures := 0;
        -- Ordered comparisons distinguish quiet equality from signaling
        -- relational operations; signed zeroes compare equal.
        check_signed_cvt(x"7FC00000", RM_RNE, x"00000000", "00000", x"3F800000", FPU_FEQ);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "00000", x"FFC00000", FPU_FEQ);
        check_signed_cvt(x"7FC00000", RM_RNE, x"00000000", "00000", x"7FC00000", FPU_FEQ);
        check_signed_cvt(x"7F800001", RM_RNE, x"00000000", "10000", x"3F800000", FPU_FEQ);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "10000", x"FF800001", FPU_FEQ);
        check_signed_cvt(x"7FC00000", RM_RNE, x"00000000", "10000", x"7F800001", FPU_FEQ);
        check_signed_cvt(x"7FC00000", RM_RNE, x"00000000", "10000", x"3F800000", FPU_FLT);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "10000", x"FFC00000", FPU_FLT);
        check_signed_cvt(x"7FC00000", RM_RNE, x"00000000", "10000", x"3F800000", FPU_FLE);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "10000", x"FF800001", FPU_FLE);
        check_signed_cvt(x"00000000", RM_RNE, x"00000001", "00000", x"80000000", FPU_FEQ);
        check_signed_cvt(x"80000000", RM_RNE, x"00000001", "00000", x"00000000", FPU_FEQ);
        check_signed_cvt(x"80000000", RM_RNE, x"00000000", "00000", x"00000000", FPU_FLT);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"80000000", FPU_FLT);
        check_signed_cvt(x"80000000", RM_RNE, x"00000001", "00000", x"00000000", FPU_FLE);
        check_signed_cvt(x"00000000", RM_RNE, x"00000001", "00000", x"80000000", FPU_FLE);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000001", "00000", x"3F800000", FPU_FEQ);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "00000", x"BF800000", FPU_FEQ);
        check_signed_cvt(x"BF800000", RM_RNE, x"00000001", "00000", x"3F800000", FPU_FLT);
        check_signed_cvt(x"C0000000", RM_RNE, x"00000001", "00000", x"BF800000", FPU_FLT);
        check_signed_cvt(x"BF800000", RM_RNE, x"00000000", "00000", x"C0000000", FPU_FLT);
        check_signed_cvt(x"C0000000", RM_RNE, x"00000001", "00000", x"C0000000", FPU_FLE);
        check_signed_cvt(x"FF800000", RM_RNE, x"00000001", "00000", x"80000001", FPU_FLT);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"00000001", "00000", x"7F800000", FPU_FLT);
        check_signed_cvt(x"7F800000", RM_RNE, x"00000001", "00000", x"7F800000", FPU_FEQ);
        check_signed_cvt(x"FF800000", RM_RNE, x"00000000", "00000", x"7F800000", FPU_FEQ);
        check_signed_cvt(x"80000001", RM_RNE, x"00000001", "00000", x"80000000", FPU_FLT);
        check_signed_cvt(x"00000000", RM_RNE, x"00000001", "00000", x"00000001", FPU_FLT);
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00000", x"00000000", FPU_FLE);
        assert conversion_failures = 0
            report integer'image(conversion_failures) & " of " & integer'image(conversion_cases) &
                " comparison checks failed" severity failure;
        report "FP comparison checks passed: " & integer'image(conversion_cases);

        -- Min/max selection uses the IEEE numeric ordering, with signed zero,
        -- a single numeric operand in a NaN pair, and signaling-NaN invalid.
        conversion_cases := 0;
        conversion_failures := 0;
        check_signed_cvt(x"00000000", RM_RNE, x"80000000", "00000", x"80000000", FPU_FMIN);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"80000000", FPU_FMAX);
        check_signed_cvt(x"80000000", RM_RNE, x"80000000", "00000", x"00000000", FPU_FMIN);
        check_signed_cvt(x"80000000", RM_RNE, x"00000000", "00000", x"00000000", FPU_FMAX);
        check_signed_cvt(x"80000000", RM_RNE, x"80000000", "00000", x"80000000", FPU_FMIN);
        check_signed_cvt(x"80000000", RM_RNE, x"80000000", "00000", x"80000000", FPU_FMAX);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"00000000", FPU_FMIN);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"00000000", FPU_FMAX);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"40000000", FPU_FMIN);
        check_signed_cvt(x"3F800000", RM_RNE, x"40000000", "00000", x"40000000", FPU_FMAX);
        check_signed_cvt(x"40000000", RM_RNE, x"3F800000", "00000", x"3F800000", FPU_FMIN);
        check_signed_cvt(x"40000000", RM_RNE, x"40000000", "00000", x"3F800000", FPU_FMAX);
        check_signed_cvt(x"BF800000", RM_RNE, x"C0000000", "00000", x"C0000000", FPU_FMIN);
        check_signed_cvt(x"BF800000", RM_RNE, x"BF800000", "00000", x"C0000000", FPU_FMAX);
        check_signed_cvt(x"C0000000", RM_RNE, x"C0000000", "00000", x"BF800000", FPU_FMIN);
        check_signed_cvt(x"C0000000", RM_RNE, x"BF800000", "00000", x"BF800000", FPU_FMAX);
        check_signed_cvt(x"BF800000", RM_RNE, x"BF800000", "00000", x"3F800000", FPU_FMIN);
        check_signed_cvt(x"BF800000", RM_RNE, x"3F800000", "00000", x"3F800000", FPU_FMAX);
        check_signed_cvt(x"3F800000", RM_RNE, x"BF800000", "00000", x"BF800000", FPU_FMIN);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"BF800000", FPU_FMAX);
        check_signed_cvt(x"7F800000", RM_RNE, x"7F7FFFFF", "00000", x"7F7FFFFF", FPU_FMIN);
        check_signed_cvt(x"7F800000", RM_RNE, x"7F800000", "00000", x"7F7FFFFF", FPU_FMAX);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F7FFFFF", "00000", x"7F800000", FPU_FMIN);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F800000", "00000", x"7F800000", FPU_FMAX);
        check_signed_cvt(x"FF800000", RM_RNE, x"FF800000", "00000", x"FF7FFFFF", FPU_FMIN);
        check_signed_cvt(x"FF800000", RM_RNE, x"FF7FFFFF", "00000", x"FF7FFFFF", FPU_FMAX);
        check_signed_cvt(x"FF7FFFFF", RM_RNE, x"FF800000", "00000", x"FF800000", FPU_FMIN);
        check_signed_cvt(x"FF7FFFFF", RM_RNE, x"FF7FFFFF", "00000", x"FF800000", FPU_FMAX);
        check_signed_cvt(x"7F800000", RM_RNE, x"FF800000", "00000", x"FF800000", FPU_FMIN);
        check_signed_cvt(x"7F800000", RM_RNE, x"7F800000", "00000", x"FF800000", FPU_FMAX);
        check_signed_cvt(x"FF800000", RM_RNE, x"FF800000", "00000", x"7F800000", FPU_FMIN);
        check_signed_cvt(x"FF800000", RM_RNE, x"7F800000", "00000", x"7F800000", FPU_FMAX);
        check_signed_cvt(x"00000001", RM_RNE, x"80000001", "00000", x"80000001", FPU_FMIN);
        check_signed_cvt(x"00000001", RM_RNE, x"00000001", "00000", x"80000001", FPU_FMAX);
        check_signed_cvt(x"80000001", RM_RNE, x"80000001", "00000", x"00000001", FPU_FMIN);
        check_signed_cvt(x"80000001", RM_RNE, x"00000001", "00000", x"00000001", FPU_FMAX);
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00000", x"00000000", FPU_FMIN);
        check_signed_cvt(x"00000001", RM_RNE, x"00000001", "00000", x"00000000", FPU_FMAX);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"00000001", FPU_FMIN);
        check_signed_cvt(x"00000000", RM_RNE, x"00000001", "00000", x"00000001", FPU_FMAX);
        check_signed_cvt(x"80000001", RM_RNE, x"80000001", "00000", x"80000000", FPU_FMIN);
        check_signed_cvt(x"80000001", RM_RNE, x"80000000", "00000", x"80000000", FPU_FMAX);
        check_signed_cvt(x"80000000", RM_RNE, x"80000001", "00000", x"80000001", FPU_FMIN);
        check_signed_cvt(x"80000000", RM_RNE, x"80000000", "00000", x"80000001", FPU_FMAX);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"007FFFFF", "00000", x"00800000", FPU_FMIN);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"00800000", "00000", x"00800000", FPU_FMAX);
        check_signed_cvt(x"00800000", RM_RNE, x"007FFFFF", "00000", x"007FFFFF", FPU_FMIN);
        check_signed_cvt(x"00800000", RM_RNE, x"00800000", "00000", x"007FFFFF", FPU_FMAX);
        check_signed_cvt(x"807FFFFF", RM_RNE, x"80800000", "00000", x"80800000", FPU_FMIN);
        check_signed_cvt(x"807FFFFF", RM_RNE, x"807FFFFF", "00000", x"80800000", FPU_FMAX);
        check_signed_cvt(x"80800000", RM_RNE, x"80800000", "00000", x"807FFFFF", FPU_FMIN);
        check_signed_cvt(x"80800000", RM_RNE, x"807FFFFF", "00000", x"807FFFFF", FPU_FMAX);
        check_signed_cvt(x"7FC12345", RM_RNE, x"3F800000", "00000", x"3F800000", FPU_FMIN);
        check_signed_cvt(x"7FC12345", RM_RNE, x"3F800000", "00000", x"3F800000", FPU_FMAX);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"7FC12345", FPU_FMIN);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"7FC12345", FPU_FMAX);
        check_signed_cvt(x"7F800001", RM_RNE, x"BF800000", "10000", x"BF800000", FPU_FMIN);
        check_signed_cvt(x"7F800001", RM_RNE, x"BF800000", "10000", x"BF800000", FPU_FMAX);
        check_signed_cvt(x"BF800000", RM_RNE, x"BF800000", "10000", x"7F800001", FPU_FMIN);
        check_signed_cvt(x"BF800000", RM_RNE, x"BF800000", "10000", x"7F800001", FPU_FMAX);
        check_signed_cvt(x"FF800001", RM_RNE, x"00000000", "10000", x"00000000", FPU_FMIN);
        check_signed_cvt(x"FF800001", RM_RNE, x"00000000", "10000", x"00000000", FPU_FMAX);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "10000", x"FF800001", FPU_FMIN);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "10000", x"FF800001", FPU_FMAX);
        check_signed_cvt(x"7FC00000", RM_RNE, x"7FC00000", "00000", x"FFC12345", FPU_FMIN);
        check_signed_cvt(x"7FC00000", RM_RNE, x"7FC00000", "00000", x"FFC12345", FPU_FMAX);
        check_signed_cvt(x"FFC12345", RM_RNE, x"7FC00000", "00000", x"7FC00000", FPU_FMIN);
        check_signed_cvt(x"FFC12345", RM_RNE, x"7FC00000", "00000", x"7FC00000", FPU_FMAX);
        check_signed_cvt(x"7FC00000", RM_RNE, x"7FC00000", "10000", x"7F800001", FPU_FMIN);
        check_signed_cvt(x"7FC00000", RM_RNE, x"7FC00000", "10000", x"7F800001", FPU_FMAX);
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"7FC00000", FPU_FMIN);
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"7FC00000", FPU_FMAX);
        check_signed_cvt(x"FF800001", RM_RNE, x"7FC00000", "10000", x"7F800001", FPU_FMIN);
        check_signed_cvt(x"FF800001", RM_RNE, x"7FC00000", "10000", x"7F800001", FPU_FMAX);
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"FF800001", FPU_FMIN);
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"FF800001", FPU_FMAX);
        check_signed_cvt(x"3F800001", RM_RNE, x"3F800000", "00000", x"3F800000", FPU_FMIN);
        check_signed_cvt(x"3F800001", RM_RNE, x"3F800001", "00000", x"3F800000", FPU_FMAX);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"3F800001", FPU_FMIN);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800001", "00000", x"3F800001", FPU_FMAX);
        check_signed_cvt(x"5FFFFFF0", RM_RNE, x"5FFFFFF0", "00000", x"5FFFFFF0", FPU_FMIN);
        check_signed_cvt(x"5FFFFFF0", RM_RNE, x"5FFFFFF0", "00000", x"5FFFFFF0", FPU_FMAX);
        assert conversion_failures = 0
            report integer'image(conversion_failures) & " of " & integer'image(conversion_cases) &
                " min/max checks failed" severity failure;
        report "FP min/max checks passed: " & integer'image(conversion_cases);

        -- Literal binary32 classes and bit-pattern operations. Non-arithmetic
        -- operations ignore rounding and must never raise FP exceptions.
        conversion_cases := 0;
        conversion_failures := 0;
        check_signed_cvt(x"FF800000", "111", x"00000001", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"FF7FFFFF", "111", x"00000002", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"80800000", "111", x"00000002", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"BF800000", "111", x"00000002", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"807FFFFF", "111", x"00000004", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"80000001", "111", x"00000004", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"80000000", "111", x"00000008", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"00000000", "111", x"00000010", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"00000001", "111", x"00000020", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"007FFFFF", "111", x"00000020", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"00800000", "111", x"00000040", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"3F800000", "111", x"00000040", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"7F7FFFFF", "111", x"00000040", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"7F800000", "111", x"00000080", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"7F800001", "111", x"00000100", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"FFBFFFFF", "111", x"00000100", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"7FC00000", "111", x"00000200", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"FFC12345", "111", x"00000200", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"FFFFFFFF", "111", x"00000200", "00000", x"7F800001", FPU_FCLASS);
        check_signed_cvt(x"00000000", "110", x"00000000", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"00000000", "110", x"80000000", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"00000000", "110", x"00000000", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"00000000", "110", x"80000000", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"00000000", "110", x"00000000", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"00000000", "110", x"80000000", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"00000000", "101", x"00000000", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"00000000", "101", x"00000000", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"80000000", "110", x"00000000", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"80000000", "110", x"80000000", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"80000000", "110", x"80000000", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"80000000", "110", x"80000000", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"80000000", "110", x"00000000", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"80000000", "110", x"00000000", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"80000000", "101", x"80000000", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"80000000", "101", x"80000000", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"00000001", "110", x"00000001", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"00000001", "110", x"80000001", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"00000001", "110", x"00000001", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"00000001", "110", x"80000001", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"00000001", "110", x"00000001", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"00000001", "110", x"80000001", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"00000001", "101", x"00000001", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"00000001", "101", x"00000001", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"807FFFFF", "110", x"007FFFFF", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"807FFFFF", "110", x"807FFFFF", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"807FFFFF", "110", x"807FFFFF", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"807FFFFF", "110", x"807FFFFF", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"807FFFFF", "110", x"007FFFFF", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"807FFFFF", "110", x"007FFFFF", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"807FFFFF", "101", x"807FFFFF", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"807FFFFF", "101", x"807FFFFF", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"3F800000", "110", x"3F800000", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"3F800000", "110", x"BF800000", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"3F800000", "110", x"3F800000", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"3F800000", "110", x"BF800000", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"3F800000", "110", x"3F800000", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"3F800000", "110", x"BF800000", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"3F800000", "101", x"3F800000", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"3F800000", "101", x"3F800000", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"BF800000", "110", x"3F800000", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"BF800000", "110", x"BF800000", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"BF800000", "110", x"BF800000", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"BF800000", "110", x"BF800000", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"BF800000", "110", x"3F800000", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"BF800000", "110", x"3F800000", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"BF800000", "101", x"BF800000", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"BF800000", "101", x"BF800000", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"7F800000", "110", x"7F800000", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"7F800000", "110", x"FF800000", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"7F800000", "110", x"7F800000", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"7F800000", "110", x"FF800000", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"7F800000", "110", x"7F800000", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"7F800000", "110", x"FF800000", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"7F800000", "101", x"7F800000", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"7F800000", "101", x"7F800000", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"FF800000", "110", x"7F800000", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"FF800000", "110", x"FF800000", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"FF800000", "110", x"FF800000", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"FF800000", "110", x"FF800000", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"FF800000", "110", x"7F800000", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"FF800000", "110", x"7F800000", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"FF800000", "101", x"FF800000", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"FF800000", "101", x"FF800000", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"7F800001", "110", x"7F800001", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"7F800001", "110", x"FF800001", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"7F800001", "110", x"7F800001", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"7F800001", "110", x"FF800001", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"7F800001", "110", x"7F800001", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"7F800001", "110", x"FF800001", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"7F800001", "101", x"7F800001", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"7F800001", "101", x"7F800001", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        check_signed_cvt(x"FFC12345", "110", x"7FC12345", "00000", x"00000001", FPU_FSGNJ);
        check_signed_cvt(x"FFC12345", "110", x"FFC12345", "00000", x"00000001", FPU_FSGNJN);
        check_signed_cvt(x"FFC12345", "110", x"FFC12345", "00000", x"00000001", FPU_FSGNJX);
        check_signed_cvt(x"FFC12345", "110", x"FFC12345", "00000", x"80000001", FPU_FSGNJ);
        check_signed_cvt(x"FFC12345", "110", x"7FC12345", "00000", x"80000001", FPU_FSGNJN);
        check_signed_cvt(x"FFC12345", "110", x"7FC12345", "00000", x"80000001", FPU_FSGNJX);
        check_signed_cvt(x"FFC12345", "101", x"FFC12345", "00000", x"FFFFFFFF", FPU_FMV_X_W);
        check_signed_cvt(x"FFC12345", "101", x"FFC12345", "00000", x"FFFFFFFF", FPU_FMV_W_X);
        assert conversion_failures = 0 report "Raw FP bit-operation controls failed" severity failure;
        report "Raw FP bit-operation checks passed: " & integer'image(conversion_cases);

        -- Independent unsigned integer / binary32 boundary controls,
        -- including rounded negative zero, saturating invalid and 2**32 carry.
        conversion_cases := 0;
        conversion_failures := 0;
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000000", RM_RDN, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000000", RM_RNE, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000000", RM_RTZ, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000000", RM_RDN, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000000", RM_RUP, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000000", RM_RMM, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000001", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000001", RM_RDN, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000001", RM_RMM, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000001", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000001", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000001", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000001", RM_RUP, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"80000001", RM_RMM, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"007FFFFF", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"007FFFFF", RM_RDN, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"007FFFFF", RM_RUP, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"007FFFFF", RM_RMM, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"807FFFFF", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"807FFFFF", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"807FFFFF", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"807FFFFF", RM_RUP, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"807FFFFF", RM_RMM, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3EFFFFFF", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3EFFFFFF", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3EFFFFFF", RM_RDN, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3EFFFFFF", RM_RUP, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3EFFFFFF", RM_RMM, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000000", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000000", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000000", RM_RDN, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000000", RM_RUP, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000000", RM_RMM, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000001", RM_RNE, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000001", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000001", RM_RDN, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000001", RM_RUP, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F000001", RM_RMM, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BEFFFFFF", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BEFFFFFF", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BEFFFFFF", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BEFFFFFF", RM_RUP, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BEFFFFFF", RM_RMM, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000000", RM_RNE, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000000", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000000", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000000", RM_RUP, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000000", RM_RMM, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000001", RM_RNE, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000001", RM_RTZ, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000001", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000001", RM_RUP, x"00000000", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF000001", RM_RMM, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF800000", RM_RNE, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF800000", RM_RTZ, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF800000", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF800000", RM_RUP, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"BF800000", RM_RMM, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F800000", RM_RNE, x"00000001", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F800000", RM_RTZ, x"00000001", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F800000", RM_RDN, x"00000001", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F800000", RM_RUP, x"00000001", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3F800000", RM_RMM, x"00000001", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3FC00000", RM_RNE, x"00000002", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3FC00000", RM_RTZ, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3FC00000", RM_RDN, x"00000001", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3FC00000", RM_RUP, x"00000002", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"3FC00000", RM_RMM, x"00000002", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"40200000", RM_RNE, x"00000002", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"40200000", RM_RTZ, x"00000002", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"40200000", RM_RDN, x"00000002", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"40200000", RM_RUP, x"00000003", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"40200000", RM_RMM, x"00000003", "00001", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4EFFFFFF", RM_RNE, x"7FFFFF80", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4EFFFFFF", RM_RTZ, x"7FFFFF80", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4EFFFFFF", RM_RDN, x"7FFFFF80", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4EFFFFFF", RM_RUP, x"7FFFFF80", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4EFFFFFF", RM_RMM, x"7FFFFF80", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F000000", RM_RNE, x"80000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F000000", RM_RTZ, x"80000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F000000", RM_RDN, x"80000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F000000", RM_RUP, x"80000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F000000", RM_RMM, x"80000000", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F7FFFFF", RM_RNE, x"FFFFFF00", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F7FFFFF", RM_RTZ, x"FFFFFF00", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F7FFFFF", RM_RDN, x"FFFFFF00", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F7FFFFF", RM_RUP, x"FFFFFF00", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F7FFFFF", RM_RMM, x"FFFFFF00", "00000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F800000", RM_RNE, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F800000", RM_RTZ, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F800000", RM_RDN, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F800000", RM_RUP, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"4F800000", RM_RMM, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"CF800000", RM_RNE, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"CF800000", RM_RTZ, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"CF800000", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"CF800000", RM_RUP, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"CF800000", RM_RMM, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7F800000", RM_RNE, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7F800000", RM_RTZ, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7F800000", RM_RDN, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7F800000", RM_RUP, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7F800000", RM_RMM, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800000", RM_RNE, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800000", RM_RTZ, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800000", RM_RDN, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800000", RM_RUP, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800000", RM_RMM, x"00000000", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7FC12345", RM_RNE, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7FC12345", RM_RTZ, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7FC12345", RM_RDN, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7FC12345", RM_RUP, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"7FC12345", RM_RMM, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800001", RM_RNE, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800001", RM_RTZ, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800001", RM_RDN, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800001", RM_RUP, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"FF800001", RM_RMM, x"FFFFFFFF", "10000", x"FFFFFFFF", FPU_CVT_WU_S);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000000", RM_RDN, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000001", RM_RNE, x"3F800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000001", RM_RTZ, x"3F800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000001", RM_RDN, x"3F800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000001", RM_RUP, x"3F800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00000001", RM_RMM, x"3F800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00FFFFFF", RM_RNE, x"4B7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00FFFFFF", RM_RTZ, x"4B7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00FFFFFF", RM_RDN, x"4B7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00FFFFFF", RM_RUP, x"4B7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"00FFFFFF", RM_RMM, x"4B7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000000", RM_RNE, x"4B800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000000", RM_RTZ, x"4B800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000000", RM_RDN, x"4B800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000000", RM_RUP, x"4B800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000000", RM_RMM, x"4B800000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000001", RM_RNE, x"4B800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000001", RM_RTZ, x"4B800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000001", RM_RDN, x"4B800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000001", RM_RUP, x"4B800001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000001", RM_RMM, x"4B800001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000003", RM_RNE, x"4B800002", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000003", RM_RTZ, x"4B800001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000003", RM_RDN, x"4B800001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000003", RM_RUP, x"4B800002", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"01000003", RM_RMM, x"4B800002", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"7FFFFFFF", RM_RNE, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"7FFFFFFF", RM_RTZ, x"4EFFFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"7FFFFFFF", RM_RDN, x"4EFFFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"7FFFFFFF", RM_RUP, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"7FFFFFFF", RM_RMM, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000000", RM_RNE, x"4F000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000000", RM_RTZ, x"4F000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000000", RM_RDN, x"4F000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000000", RM_RUP, x"4F000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000000", RM_RMM, x"4F000000", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000001", RM_RNE, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000001", RM_RTZ, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000001", RM_RDN, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000001", RM_RUP, x"4F000001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000001", RM_RMM, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000080", RM_RNE, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000080", RM_RTZ, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000080", RM_RDN, x"4F000000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000080", RM_RUP, x"4F000001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000080", RM_RMM, x"4F000001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000180", RM_RNE, x"4F000002", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000180", RM_RTZ, x"4F000001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000180", RM_RDN, x"4F000001", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000180", RM_RUP, x"4F000002", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"80000180", RM_RMM, x"4F000002", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF00", RM_RNE, x"4F7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF00", RM_RTZ, x"4F7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF00", RM_RDN, x"4F7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF00", RM_RUP, x"4F7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF00", RM_RMM, x"4F7FFFFF", "00000", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF7F", RM_RNE, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF7F", RM_RTZ, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF7F", RM_RDN, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF7F", RM_RUP, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF7F", RM_RMM, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF80", RM_RNE, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF80", RM_RTZ, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF80", RM_RDN, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF80", RM_RUP, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFF80", RM_RMM, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFFFF", RM_RNE, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFFFF", RM_RTZ, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFFFF", RM_RDN, x"4F7FFFFF", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFFFF", RM_RUP, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        check_signed_cvt(x"FFFFFFFF", RM_RMM, x"4F800000", "00001", x"FFFFFFFF", FPU_CVT_S_WU);
        assert conversion_failures = 0 report "Unsigned FP conversion controls failed" severity failure;
        report "Unsigned FP conversion checks passed: " & integer'image(conversion_cases);

        -- Different arithmetic paths can be used on consecutive cycles.
        issue_tagged(FPU_ADD, x"3FC00000", x"40200000", 3, 17);
        expect_response("tagged add", x"40800000", 3, 17);
        issue_tagged(FPU_MUL, x"40000000", x"40400000", 8, 21);
        expect_response("tagged multiply", x"40C00000", 8, 21);
        issue_tagged(FPU_FEQ, x"3F800000", x"3F800000", 10, 25);
        expect_response("tagged compare", x"00000001", 10, 25);

        issue_tagged(FPU_FMIN, x"80000000", x"00000000", 18, 34);
        expect_response("tagged minimum", x"80000000", 18, 34);
        issue_tagged(FPU_FMAX, x"7FC00000", x"40000000", 19, 35);
        expect_response("tagged maximum", x"40000000", 19, 35);
        issue_tagged(FPU_FMIN, x"40000000", x"3F800000", 20, 36, '1');
        expect_killed("flushed minimum");

        issue_tagged(FPU_FSGNJ, x"7F800001", x"80000000", 21, 37);
        expect_response("tagged sign", x"FF800001", 21, 37);
        issue_tagged(FPU_FMV_X_W, x"FFC12345", x"00000000", 22, 38);
        expect_response("tagged raw move", x"FFC12345", 22, 38);
        issue_tagged(FPU_FCLASS, x"7F800001", x"00000000", 23, 39);
        expect_response("tagged class", x"00000100", 23, 39);
        issue_tagged(FPU_FSGNJX, x"7F800001", x"80000000", 24, 40, '1');
        expect_killed("flushed sign");

        -- Valid ingress during a flush is killed even though the flush is
        -- deasserted before the following clock edge.
        issue_tagged(FPU_ADD, x"3FC00000", x"40200000", 11, 27, '1');
        expect_killed("flushed add");
        issue_tagged(FPU_MUL, x"40000000", x"40400000", 12, 28);
        expect_response("multiply after flush", x"40C00000", 12, 28);
        issue_tagged(FPU_MUL, x"40000000", x"40400000", 13, 29, '1');
        expect_killed("flushed multiply");
        issue_tagged(FPU_SUB, x"40800000", x"3FC00000", 14, 30);
        expect_response("subtract after flush", x"40200000", 14, 30);
        issue_tagged(FPU_SUB, x"40800000", x"3FC00000", 15, 31, '1');
        expect_killed("flushed subtract");
        issue_tagged(FPU_FEQ, x"3F800000", x"3F800000", 16, 32, '1');
        expect_killed("flushed compare control");
        issue_tagged(FPU_CVT_S_W, x"00000002", x"7FC00000", 17, 33);
        expect_response("conversion after flush", x"40000000", 17, 33);
        wait until rising_edge(clk);
        wait for 1 ns;
        expect_killed("idle after accepted result");
        report "Tagged pipeline controls: " & integer'image(pipeline_cases) &
            ", failures: " & integer'image(pipeline_failures);
        assert pipeline_failures = 0 report "FPU pipeline control failure" severity failure;

        conversion_cases := 0;
        conversion_failures := 0;
        for c in MUL_CASES'range loop
            for mode in MUL_MODES'range loop
                check_signed_cvt(MUL_CASES(c).a, MUL_MODES(mode),
                    MUL_CASES(c).values(mode), MUL_CASES(c).flags(mode),
                    MUL_CASES(c).b, FPU_MUL);
            end loop;
        end loop;
        report "Binary32 multiplication controls: " & integer'image(conversion_cases) &
            ", failures: " & integer'image(conversion_failures);
        assert conversion_failures = 0 report "Binary32 multiplication control failure" severity failure;

        conversion_cases := 0;
        conversion_failures := 0;
        for c in ADD_CASES'range loop
            for mode in MUL_MODES'range loop
                check_signed_cvt(ADD_CASES(c).a, MUL_MODES(mode),
                    ADD_CASES(c).values(mode), ADD_CASES(c).flags(mode),
                    ADD_CASES(c).b, ADD_CASES(c).operation);
            end loop;
        end loop;
        report "Binary32 add/subtract controls: " & integer'image(conversion_cases) &
            ", failures: " & integer'image(conversion_failures);
        assert conversion_failures = 0 report "Binary32 add/subtract control failure" severity failure;

        -- Independent exact-rational oracle using ordered binary32 encodings.
        conversion_cases := 0;
        conversion_failures := 0;
        check_signed_cvt(x"3F800000", RM_RNE, x"3F000000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RTZ, x"3F000000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RDN, x"3F000000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RUP, x"3F000000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RMM, x"3F000000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RNE, x"3EAAAAAB", "00001", x"40400000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RTZ, x"3EAAAAAA", "00001", x"40400000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RDN, x"3EAAAAAA", "00001", x"40400000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RUP, x"3EAAAAAB", "00001", x"40400000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RMM, x"3EAAAAAB", "00001", x"40400000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RNE, x"40000000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RTZ, x"40000000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RDN, x"40000000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RUP, x"40000000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RMM, x"40000000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RNE, x"3F800000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RTZ, x"3F800000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RDN, x"3F800000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RUP, x"3F800000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"40000000", RM_RMM, x"3F800000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RNE, x"7F800000", "01000", x"00000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RTZ, x"7F800000", "01000", x"00000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RDN, x"7F800000", "01000", x"00000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RUP, x"7F800000", "01000", x"00000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RMM, x"7F800000", "01000", x"00000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RNE, x"FF800000", "01000", x"80000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RTZ, x"FF800000", "01000", x"80000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RDN, x"FF800000", "01000", x"80000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RUP, x"FF800000", "01000", x"80000000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RMM, x"FF800000", "01000", x"80000000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RNE, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RTZ, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RDN, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RUP, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RMM, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"80000000", RM_RNE, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"80000000", RM_RTZ, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"80000000", RM_RDN, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"80000000", RM_RUP, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"80000000", RM_RMM, x"7FC00000", "10000", x"00000000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RNE, x"7F800000", "00000", x"00000000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RTZ, x"7F800000", "00000", x"00000000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RDN, x"7F800000", "00000", x"00000000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RUP, x"7F800000", "00000", x"00000000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RMM, x"7F800000", "00000", x"00000000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RNE, x"7F800000", "00000", x"80000000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RTZ, x"7F800000", "00000", x"80000000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RDN, x"7F800000", "00000", x"80000000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RUP, x"7F800000", "00000", x"80000000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RMM, x"7F800000", "00000", x"80000000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"7F800000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"7F800000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RDN, x"00000000", "00000", x"7F800000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"7F800000", FPU_DIV);
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"7F800000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RNE, x"80000000", "00000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RTZ, x"80000000", "00000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RDN, x"80000000", "00000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RUP, x"80000000", "00000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RMM, x"80000000", "00000", x"FF800000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RNE, x"FF800000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RTZ, x"FF800000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RDN, x"FF800000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RUP, x"FF800000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"FF800000", RM_RMM, x"FF800000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7F800001", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7F800001", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7F800001", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "10000", x"7F800001", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "10000", x"7F800001", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "10000", x"7F800001", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "10000", x"7F800001", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "10000", x"7F800001", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "00000", x"7FC12345", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "00000", x"7FC12345", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "00000", x"7FC12345", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "00000", x"7FC12345", FPU_DIV);
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "00000", x"7FC12345", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RTZ, x"00000000", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RDN, x"00000000", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RMM, x"00000001", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000003", RM_RNE, x"00000002", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000003", RM_RTZ, x"00000001", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000003", RM_RDN, x"00000001", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000003", RM_RUP, x"00000002", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"00000003", RM_RMM, x"00000002", "00011", x"40000000", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"007FFFFF", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RTZ, x"007FFFFF", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RDN, x"007FFFFF", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RUP, x"007FFFFF", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RMM, x"007FFFFF", "00000", x"3F800000", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RNE, x"00400000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RTZ, x"00400000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RDN, x"00400000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RUP, x"00400000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RMM, x"00400000", "00000", x"40000000", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RNE, x"007FFFFF", "00011", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RTZ, x"007FFFFF", "00011", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RDN, x"007FFFFF", "00011", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RUP, x"00800000", "00001", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RMM, x"007FFFFF", "00011", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RNE, x"00800001", "00001", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RTZ, x"00800000", "00001", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RDN, x"00800000", "00001", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RUP, x"00800001", "00001", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00800000", RM_RMM, x"00800001", "00001", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RNE, x"3F800000", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RTZ, x"3F800000", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RDN, x"3F800000", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RUP, x"3F800000", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RMM, x"3F800000", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"4AFFFFFE", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RTZ, x"4AFFFFFE", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RDN, x"4AFFFFFE", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RUP, x"4AFFFFFE", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"007FFFFF", RM_RMM, x"4AFFFFFE", "00000", x"00000001", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RNE, x"34000001", "00001", x"007FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RTZ, x"34000001", "00001", x"007FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RDN, x"34000001", "00001", x"007FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RUP, x"34000002", "00001", x"007FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RMM, x"34000001", "00001", x"007FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F800000", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFF", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFF", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F800000", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F800000", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"FF7FFFFF", RM_RNE, x"FF800000", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"FF7FFFFF", RM_RTZ, x"FF7FFFFF", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"FF7FFFFF", RM_RDN, x"FF800000", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"FF7FFFFF", RM_RUP, x"FF7FFFFF", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"FF7FFFFF", RM_RMM, x"FF800000", "00101", x"3F000000", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F800000", "00101", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFF", "00101", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFF", "00101", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F800000", "00101", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F800000", "00101", x"3F7FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F7FFFFD", "00001", x"3F800001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFD", "00001", x"3F800001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFD", "00001", x"3F800001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F7FFFFE", "00001", x"3F800001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F7FFFFD", "00001", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00011", x"7F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RTZ, x"00000000", "00011", x"7F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RDN, x"00000000", "00011", x"7F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00011", x"7F7FFFFF", FPU_DIV);
        check_signed_cvt(x"00000001", RM_RMM, x"00000000", "00011", x"7F7FFFFF", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F800000", "00101", x"00000001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFF", "00101", x"00000001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFF", "00101", x"00000001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F800000", "00101", x"00000001", FPU_DIV);
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F800000", "00101", x"00000001", FPU_DIV);
        check_signed_cvt(x"00800001", RM_RNE, x"00800000", "00000", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800001", RM_RTZ, x"00800000", "00000", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800001", RM_RDN, x"00800000", "00000", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800001", RM_RUP, x"00800000", "00000", x"3F800001", FPU_DIV);
        check_signed_cvt(x"00800001", RM_RMM, x"00800000", "00000", x"3F800001", FPU_DIV);
        check_signed_cvt(x"D78F5A0C", RM_RNE, x"FF3BE6CF", "00001", x"17C34DFB", FPU_DIV);
        check_signed_cvt(x"D78F5A0C", RM_RTZ, x"FF3BE6CE", "00001", x"17C34DFB", FPU_DIV);
        check_signed_cvt(x"D78F5A0C", RM_RDN, x"FF3BE6CF", "00001", x"17C34DFB", FPU_DIV);
        check_signed_cvt(x"D78F5A0C", RM_RUP, x"FF3BE6CE", "00001", x"17C34DFB", FPU_DIV);
        check_signed_cvt(x"D78F5A0C", RM_RMM, x"FF3BE6CF", "00001", x"17C34DFB", FPU_DIV);
        check_signed_cvt(x"DFEEEB1E", RM_RNE, x"5C30EEA7", "00001", x"C32CD7E5", FPU_DIV);
        check_signed_cvt(x"DFEEEB1E", RM_RTZ, x"5C30EEA7", "00001", x"C32CD7E5", FPU_DIV);
        check_signed_cvt(x"DFEEEB1E", RM_RDN, x"5C30EEA7", "00001", x"C32CD7E5", FPU_DIV);
        check_signed_cvt(x"DFEEEB1E", RM_RUP, x"5C30EEA8", "00001", x"C32CD7E5", FPU_DIV);
        check_signed_cvt(x"DFEEEB1E", RM_RMM, x"5C30EEA7", "00001", x"C32CD7E5", FPU_DIV);
        check_signed_cvt(x"19182800", RM_RNE, x"4DFE9E4B", "00001", x"0A98FB5F", FPU_DIV);
        check_signed_cvt(x"19182800", RM_RTZ, x"4DFE9E4A", "00001", x"0A98FB5F", FPU_DIV);
        check_signed_cvt(x"19182800", RM_RDN, x"4DFE9E4A", "00001", x"0A98FB5F", FPU_DIV);
        check_signed_cvt(x"19182800", RM_RUP, x"4DFE9E4B", "00001", x"0A98FB5F", FPU_DIV);
        check_signed_cvt(x"19182800", RM_RMM, x"4DFE9E4B", "00001", x"0A98FB5F", FPU_DIV);
        check_signed_cvt(x"46A29132", RM_RNE, x"BFB0291E", "00001", x"C66C3EE9", FPU_DIV);
        check_signed_cvt(x"46A29132", RM_RTZ, x"BFB0291E", "00001", x"C66C3EE9", FPU_DIV);
        check_signed_cvt(x"46A29132", RM_RDN, x"BFB0291F", "00001", x"C66C3EE9", FPU_DIV);
        check_signed_cvt(x"46A29132", RM_RUP, x"BFB0291E", "00001", x"C66C3EE9", FPU_DIV);
        check_signed_cvt(x"46A29132", RM_RMM, x"BFB0291E", "00001", x"C66C3EE9", FPU_DIV);
        check_signed_cvt(x"95BFFB34", RM_RNE, x"00000039", "00011", x"DD596D03", FPU_DIV);
        check_signed_cvt(x"95BFFB34", RM_RTZ, x"00000038", "00011", x"DD596D03", FPU_DIV);
        check_signed_cvt(x"95BFFB34", RM_RDN, x"00000038", "00011", x"DD596D03", FPU_DIV);
        check_signed_cvt(x"95BFFB34", RM_RUP, x"00000039", "00011", x"DD596D03", FPU_DIV);
        check_signed_cvt(x"95BFFB34", RM_RMM, x"00000039", "00011", x"DD596D03", FPU_DIV);
        check_signed_cvt(x"C0B3AE86", RM_RNE, x"58040668", "00001", x"A82E342D", FPU_DIV);
        check_signed_cvt(x"C0B3AE86", RM_RTZ, x"58040667", "00001", x"A82E342D", FPU_DIV);
        check_signed_cvt(x"C0B3AE86", RM_RDN, x"58040667", "00001", x"A82E342D", FPU_DIV);
        check_signed_cvt(x"C0B3AE86", RM_RUP, x"58040668", "00001", x"A82E342D", FPU_DIV);
        check_signed_cvt(x"C0B3AE86", RM_RMM, x"58040668", "00001", x"A82E342D", FPU_DIV);
        check_signed_cvt(x"47F687A8", RM_RNE, x"2A079000", "00001", x"5D68C6E7", FPU_DIV);
        check_signed_cvt(x"47F687A8", RM_RTZ, x"2A079000", "00001", x"5D68C6E7", FPU_DIV);
        check_signed_cvt(x"47F687A8", RM_RDN, x"2A079000", "00001", x"5D68C6E7", FPU_DIV);
        check_signed_cvt(x"47F687A8", RM_RUP, x"2A079001", "00001", x"5D68C6E7", FPU_DIV);
        check_signed_cvt(x"47F687A8", RM_RMM, x"2A079000", "00001", x"5D68C6E7", FPU_DIV);
        check_signed_cvt(x"2690171A", RM_RNE, x"8990F2F7", "00001", x"DC7E7BB1", FPU_DIV);
        check_signed_cvt(x"2690171A", RM_RTZ, x"8990F2F6", "00001", x"DC7E7BB1", FPU_DIV);
        check_signed_cvt(x"2690171A", RM_RDN, x"8990F2F7", "00001", x"DC7E7BB1", FPU_DIV);
        check_signed_cvt(x"2690171A", RM_RUP, x"8990F2F6", "00001", x"DC7E7BB1", FPU_DIV);
        check_signed_cvt(x"2690171A", RM_RMM, x"8990F2F7", "00001", x"DC7E7BB1", FPU_DIV);
        check_signed_cvt(x"E86CC15C", RM_RNE, x"E6F10FFE", "00001", x"40FB6D0B", FPU_DIV);
        check_signed_cvt(x"E86CC15C", RM_RTZ, x"E6F10FFD", "00001", x"40FB6D0B", FPU_DIV);
        check_signed_cvt(x"E86CC15C", RM_RDN, x"E6F10FFE", "00001", x"40FB6D0B", FPU_DIV);
        check_signed_cvt(x"E86CC15C", RM_RUP, x"E6F10FFD", "00001", x"40FB6D0B", FPU_DIV);
        check_signed_cvt(x"E86CC15C", RM_RMM, x"E6F10FFE", "00001", x"40FB6D0B", FPU_DIV);
        check_signed_cvt(x"5CB8DEEE", RM_RNE, x"3C5065BB", "00001", x"5FE31975", FPU_DIV);
        check_signed_cvt(x"5CB8DEEE", RM_RTZ, x"3C5065BB", "00001", x"5FE31975", FPU_DIV);
        check_signed_cvt(x"5CB8DEEE", RM_RDN, x"3C5065BB", "00001", x"5FE31975", FPU_DIV);
        check_signed_cvt(x"5CB8DEEE", RM_RUP, x"3C5065BC", "00001", x"5FE31975", FPU_DIV);
        check_signed_cvt(x"5CB8DEEE", RM_RMM, x"3C5065BB", "00001", x"5FE31975", FPU_DIV);
        check_signed_cvt(x"1388DC50", RM_RNE, x"0D0C2342", "00001", x"45FA036F", FPU_DIV);
        check_signed_cvt(x"1388DC50", RM_RTZ, x"0D0C2342", "00001", x"45FA036F", FPU_DIV);
        check_signed_cvt(x"1388DC50", RM_RDN, x"0D0C2342", "00001", x"45FA036F", FPU_DIV);
        check_signed_cvt(x"1388DC50", RM_RUP, x"0D0C2343", "00001", x"45FA036F", FPU_DIV);
        check_signed_cvt(x"1388DC50", RM_RMM, x"0D0C2342", "00001", x"45FA036F", FPU_DIV);
        check_signed_cvt(x"BD565A02", RM_RNE, x"F0F4A02D", "00001", x"0BE05179", FPU_DIV);
        check_signed_cvt(x"BD565A02", RM_RTZ, x"F0F4A02D", "00001", x"0BE05179", FPU_DIV);
        check_signed_cvt(x"BD565A02", RM_RDN, x"F0F4A02E", "00001", x"0BE05179", FPU_DIV);
        check_signed_cvt(x"BD565A02", RM_RUP, x"F0F4A02D", "00001", x"0BE05179", FPU_DIV);
        check_signed_cvt(x"BD565A02", RM_RMM, x"F0F4A02D", "00001", x"0BE05179", FPU_DIV);
        check_signed_cvt(x"2C1A4C84", RM_RNE, x"00077633", "00011", x"6D256E13", FPU_DIV);
        check_signed_cvt(x"2C1A4C84", RM_RTZ, x"00077632", "00011", x"6D256E13", FPU_DIV);
        check_signed_cvt(x"2C1A4C84", RM_RDN, x"00077632", "00011", x"6D256E13", FPU_DIV);
        check_signed_cvt(x"2C1A4C84", RM_RUP, x"00077633", "00011", x"6D256E13", FPU_DIV);
        check_signed_cvt(x"2C1A4C84", RM_RMM, x"00077633", "00011", x"6D256E13", FPU_DIV);
        check_signed_cvt(x"710C1C56", RM_RNE, x"FF800000", "00101", x"91BCA7BD", FPU_DIV);
        check_signed_cvt(x"710C1C56", RM_RTZ, x"FF7FFFFF", "00101", x"91BCA7BD", FPU_DIV);
        check_signed_cvt(x"710C1C56", RM_RDN, x"FF800000", "00101", x"91BCA7BD", FPU_DIV);
        check_signed_cvt(x"710C1C56", RM_RUP, x"FF7FFFFF", "00101", x"91BCA7BD", FPU_DIV);
        check_signed_cvt(x"710C1C56", RM_RMM, x"FF800000", "00101", x"91BCA7BD", FPU_DIV);
        check_signed_cvt(x"2F4DC5F8", RM_RNE, x"800001A4", "00011", x"F57AD0F7", FPU_DIV);
        check_signed_cvt(x"2F4DC5F8", RM_RTZ, x"800001A4", "00011", x"F57AD0F7", FPU_DIV);
        check_signed_cvt(x"2F4DC5F8", RM_RDN, x"800001A5", "00011", x"F57AD0F7", FPU_DIV);
        check_signed_cvt(x"2F4DC5F8", RM_RUP, x"800001A4", "00011", x"F57AD0F7", FPU_DIV);
        check_signed_cvt(x"2F4DC5F8", RM_RMM, x"800001A4", "00011", x"F57AD0F7", FPU_DIV);
        check_signed_cvt(x"0B0CF9EA", RM_RNE, x"00000000", "00011", x"5F84E041", FPU_DIV);
        check_signed_cvt(x"0B0CF9EA", RM_RTZ, x"00000000", "00011", x"5F84E041", FPU_DIV);
        check_signed_cvt(x"0B0CF9EA", RM_RDN, x"00000000", "00011", x"5F84E041", FPU_DIV);
        check_signed_cvt(x"0B0CF9EA", RM_RUP, x"00000001", "00011", x"5F84E041", FPU_DIV);
        check_signed_cvt(x"0B0CF9EA", RM_RMM, x"00000000", "00011", x"5F84E041", FPU_DIV);
        check_signed_cvt(x"EDE13CAC", RM_RNE, x"3185BE92", "00001", x"FBD7901B", FPU_DIV);
        check_signed_cvt(x"EDE13CAC", RM_RTZ, x"3185BE92", "00001", x"FBD7901B", FPU_DIV);
        check_signed_cvt(x"EDE13CAC", RM_RDN, x"3185BE92", "00001", x"FBD7901B", FPU_DIV);
        check_signed_cvt(x"EDE13CAC", RM_RUP, x"3185BE93", "00001", x"FBD7901B", FPU_DIV);
        check_signed_cvt(x"EDE13CAC", RM_RMM, x"3185BE92", "00001", x"FBD7901B", FPU_DIV);
        check_signed_cvt(x"FC6F06BE", RM_RNE, x"48931889", "00001", x"F34FFF05", FPU_DIV);
        check_signed_cvt(x"FC6F06BE", RM_RTZ, x"48931888", "00001", x"F34FFF05", FPU_DIV);
        check_signed_cvt(x"FC6F06BE", RM_RDN, x"48931888", "00001", x"F34FFF05", FPU_DIV);
        check_signed_cvt(x"FC6F06BE", RM_RUP, x"48931889", "00001", x"F34FFF05", FPU_DIV);
        check_signed_cvt(x"FC6F06BE", RM_RMM, x"48931889", "00001", x"F34FFF05", FPU_DIV);
        check_signed_cvt(x"5E97E4A0", RM_RNE, x"BB2FB39F", "00001", x"E2DD4F7F", FPU_DIV);
        check_signed_cvt(x"5E97E4A0", RM_RTZ, x"BB2FB39F", "00001", x"E2DD4F7F", FPU_DIV);
        check_signed_cvt(x"5E97E4A0", RM_RDN, x"BB2FB3A0", "00001", x"E2DD4F7F", FPU_DIV);
        check_signed_cvt(x"5E97E4A0", RM_RUP, x"BB2FB39F", "00001", x"E2DD4F7F", FPU_DIV);
        check_signed_cvt(x"5E97E4A0", RM_RMM, x"BB2FB39F", "00001", x"E2DD4F7F", FPU_DIV);
        check_signed_cvt(x"B2BF96D2", RM_RNE, x"917B28E4", "00001", x"60C34809", FPU_DIV);
        check_signed_cvt(x"B2BF96D2", RM_RTZ, x"917B28E3", "00001", x"60C34809", FPU_DIV);
        check_signed_cvt(x"B2BF96D2", RM_RDN, x"917B28E4", "00001", x"60C34809", FPU_DIV);
        check_signed_cvt(x"B2BF96D2", RM_RUP, x"917B28E3", "00001", x"60C34809", FPU_DIV);
        check_signed_cvt(x"B2BF96D2", RM_RMM, x"917B28E4", "00001", x"60C34809", FPU_DIV);
        check_signed_cvt(x"FDEE31D4", RM_RNE, x"564B53DA", "00001", x"E715F323", FPU_DIV);
        check_signed_cvt(x"FDEE31D4", RM_RTZ, x"564B53D9", "00001", x"E715F323", FPU_DIV);
        check_signed_cvt(x"FDEE31D4", RM_RDN, x"564B53D9", "00001", x"E715F323", FPU_DIV);
        check_signed_cvt(x"FDEE31D4", RM_RUP, x"564B53DA", "00001", x"E715F323", FPU_DIV);
        check_signed_cvt(x"FDEE31D4", RM_RMM, x"564B53DA", "00001", x"E715F323", FPU_DIV);
        check_signed_cvt(x"75D73E26", RM_RNE, x"7F800000", "00101", x"0CD63F4D", FPU_DIV);
        check_signed_cvt(x"75D73E26", RM_RTZ, x"7F7FFFFF", "00101", x"0CD63F4D", FPU_DIV);
        check_signed_cvt(x"75D73E26", RM_RDN, x"7F7FFFFF", "00101", x"0CD63F4D", FPU_DIV);
        check_signed_cvt(x"75D73E26", RM_RUP, x"7F800000", "00101", x"0CD63F4D", FPU_DIV);
        check_signed_cvt(x"75D73E26", RM_RMM, x"7F800000", "00101", x"0CD63F4D", FPU_DIV);
        check_signed_cvt(x"6F0DD848", RM_RNE, x"FF800000", "00101", x"83579F07", FPU_DIV);
        check_signed_cvt(x"6F0DD848", RM_RTZ, x"FF7FFFFF", "00101", x"83579F07", FPU_DIV);
        check_signed_cvt(x"6F0DD848", RM_RDN, x"FF800000", "00101", x"83579F07", FPU_DIV);
        check_signed_cvt(x"6F0DD848", RM_RUP, x"FF7FFFFF", "00101", x"83579F07", FPU_DIV);
        check_signed_cvt(x"6F0DD848", RM_RMM, x"FF800000", "00101", x"83579F07", FPU_DIV);
        check_signed_cvt(x"58EDD0BA", RM_RNE, x"B48DCEC6", "00001", x"E3D6A8D1", FPU_DIV);
        check_signed_cvt(x"58EDD0BA", RM_RTZ, x"B48DCEC6", "00001", x"E3D6A8D1", FPU_DIV);
        check_signed_cvt(x"58EDD0BA", RM_RDN, x"B48DCEC7", "00001", x"E3D6A8D1", FPU_DIV);
        check_signed_cvt(x"58EDD0BA", RM_RUP, x"B48DCEC6", "00001", x"E3D6A8D1", FPU_DIV);
        check_signed_cvt(x"58EDD0BA", RM_RMM, x"B48DCEC6", "00001", x"E3D6A8D1", FPU_DIV);
        check_signed_cvt(x"D201CBFC", RM_RNE, x"7F800000", "00101", x"8968B72B", FPU_DIV);
        check_signed_cvt(x"D201CBFC", RM_RTZ, x"7F7FFFFF", "00101", x"8968B72B", FPU_DIV);
        check_signed_cvt(x"D201CBFC", RM_RDN, x"7F7FFFFF", "00101", x"8968B72B", FPU_DIV);
        check_signed_cvt(x"D201CBFC", RM_RUP, x"7F800000", "00101", x"8968B72B", FPU_DIV);
        check_signed_cvt(x"D201CBFC", RM_RMM, x"7F800000", "00101", x"8968B72B", FPU_DIV);
        check_signed_cvt(x"D2EE628E", RM_RNE, x"7F800000", "00101", x"8DAC8895", FPU_DIV);
        check_signed_cvt(x"D2EE628E", RM_RTZ, x"7F7FFFFF", "00101", x"8DAC8895", FPU_DIV);
        check_signed_cvt(x"D2EE628E", RM_RDN, x"7F7FFFFF", "00101", x"8DAC8895", FPU_DIV);
        check_signed_cvt(x"D2EE628E", RM_RUP, x"7F800000", "00101", x"8DAC8895", FPU_DIV);
        check_signed_cvt(x"D2EE628E", RM_RMM, x"7F800000", "00101", x"8DAC8895", FPU_DIV);
        check_signed_cvt(x"832A40F0", RM_RNE, x"AFBF44B0", "00001", x"12E3DF8F", FPU_DIV);
        check_signed_cvt(x"832A40F0", RM_RTZ, x"AFBF44B0", "00001", x"12E3DF8F", FPU_DIV);
        check_signed_cvt(x"832A40F0", RM_RDN, x"AFBF44B1", "00001", x"12E3DF8F", FPU_DIV);
        check_signed_cvt(x"832A40F0", RM_RUP, x"AFBF44B0", "00001", x"12E3DF8F", FPU_DIV);
        check_signed_cvt(x"832A40F0", RM_RMM, x"AFBF44B0", "00001", x"12E3DF8F", FPU_DIV);
        check_signed_cvt(x"D20B47A2", RM_RNE, x"AD208364", "00001", x"645E2299", FPU_DIV);
        check_signed_cvt(x"D20B47A2", RM_RTZ, x"AD208363", "00001", x"645E2299", FPU_DIV);
        check_signed_cvt(x"D20B47A2", RM_RDN, x"AD208364", "00001", x"645E2299", FPU_DIV);
        check_signed_cvt(x"D20B47A2", RM_RUP, x"AD208363", "00001", x"645E2299", FPU_DIV);
        check_signed_cvt(x"D20B47A2", RM_RMM, x"AD208364", "00001", x"645E2299", FPU_DIV);
        check_signed_cvt(x"37F0AB24", RM_RNE, x"C90C08E7", "00001", x"AE5BFC33", FPU_DIV);
        check_signed_cvt(x"37F0AB24", RM_RTZ, x"C90C08E6", "00001", x"AE5BFC33", FPU_DIV);
        check_signed_cvt(x"37F0AB24", RM_RDN, x"C90C08E7", "00001", x"AE5BFC33", FPU_DIV);
        check_signed_cvt(x"37F0AB24", RM_RUP, x"C90C08E6", "00001", x"AE5BFC33", FPU_DIV);
        check_signed_cvt(x"37F0AB24", RM_RMM, x"C90C08E7", "00001", x"AE5BFC33", FPU_DIV);
        check_signed_cvt(x"5E9213F6", RM_RNE, x"6D3069A9", "00001", x"30D3FADD", FPU_DIV);
        check_signed_cvt(x"5E9213F6", RM_RTZ, x"6D3069A9", "00001", x"30D3FADD", FPU_DIV);
        check_signed_cvt(x"5E9213F6", RM_RDN, x"6D3069A9", "00001", x"30D3FADD", FPU_DIV);
        check_signed_cvt(x"5E9213F6", RM_RUP, x"6D3069AA", "00001", x"30D3FADD", FPU_DIV);
        check_signed_cvt(x"5E9213F6", RM_RMM, x"6D3069A9", "00001", x"30D3FADD", FPU_DIV);
        check_signed_cvt(x"ACBBBE98", RM_RNE, x"801F4271", "00011", x"6CC03117", FPU_DIV);
        check_signed_cvt(x"ACBBBE98", RM_RTZ, x"801F4270", "00011", x"6CC03117", FPU_DIV);
        check_signed_cvt(x"ACBBBE98", RM_RDN, x"801F4271", "00011", x"6CC03117", FPU_DIV);
        check_signed_cvt(x"ACBBBE98", RM_RUP, x"801F4270", "00011", x"6CC03117", FPU_DIV);
        check_signed_cvt(x"ACBBBE98", RM_RMM, x"801F4271", "00011", x"6CC03117", FPU_DIV);
        check_signed_cvt(x"20FF9B8A", RM_RNE, x"80000000", "00011", x"F1DCD561", FPU_DIV);
        check_signed_cvt(x"20FF9B8A", RM_RTZ, x"80000000", "00011", x"F1DCD561", FPU_DIV);
        check_signed_cvt(x"20FF9B8A", RM_RDN, x"80000001", "00011", x"F1DCD561", FPU_DIV);
        check_signed_cvt(x"20FF9B8A", RM_RUP, x"80000000", "00011", x"F1DCD561", FPU_DIV);
        check_signed_cvt(x"20FF9B8A", RM_RMM, x"80000000", "00011", x"F1DCD561", FPU_DIV);
        check_signed_cvt(x"58236F4C", RM_RNE, x"E4A38250", "00001", x"B2FFE23B", FPU_DIV);
        check_signed_cvt(x"58236F4C", RM_RTZ, x"E4A3824F", "00001", x"B2FFE23B", FPU_DIV);
        check_signed_cvt(x"58236F4C", RM_RDN, x"E4A38250", "00001", x"B2FFE23B", FPU_DIV);
        check_signed_cvt(x"58236F4C", RM_RUP, x"E4A3824F", "00001", x"B2FFE23B", FPU_DIV);
        check_signed_cvt(x"58236F4C", RM_RMM, x"E4A38250", "00001", x"B2FFE23B", FPU_DIV);
        check_signed_cvt(x"5F53F25E", RM_RNE, x"6D6079CA", "00001", x"3171B625", FPU_DIV);
        check_signed_cvt(x"5F53F25E", RM_RTZ, x"6D6079C9", "00001", x"3171B625", FPU_DIV);
        check_signed_cvt(x"5F53F25E", RM_RDN, x"6D6079C9", "00001", x"3171B625", FPU_DIV);
        check_signed_cvt(x"5F53F25E", RM_RUP, x"6D6079CA", "00001", x"3171B625", FPU_DIV);
        check_signed_cvt(x"5F53F25E", RM_RMM, x"6D6079CA", "00001", x"3171B625", FPU_DIV);
        check_signed_cvt(x"D764F140", RM_RNE, x"22F58893", "00001", x"F3EEB39F", FPU_DIV);
        check_signed_cvt(x"D764F140", RM_RTZ, x"22F58893", "00001", x"F3EEB39F", FPU_DIV);
        check_signed_cvt(x"D764F140", RM_RDN, x"22F58893", "00001", x"F3EEB39F", FPU_DIV);
        check_signed_cvt(x"D764F140", RM_RUP, x"22F58894", "00001", x"F3EEB39F", FPU_DIV);
        check_signed_cvt(x"D764F140", RM_RMM, x"22F58893", "00001", x"F3EEB39F", FPU_DIV);
        check_signed_cvt(x"45A66C72", RM_RNE, x"D8E53461", "00001", x"AC39E129", FPU_DIV);
        check_signed_cvt(x"45A66C72", RM_RTZ, x"D8E53461", "00001", x"AC39E129", FPU_DIV);
        check_signed_cvt(x"45A66C72", RM_RDN, x"D8E53462", "00001", x"AC39E129", FPU_DIV);
        check_signed_cvt(x"45A66C72", RM_RUP, x"D8E53461", "00001", x"AC39E129", FPU_DIV);
        check_signed_cvt(x"45A66C72", RM_RMM, x"D8E53461", "00001", x"AC39E129", FPU_DIV);
        check_signed_cvt(x"0816B874", RM_RNE, x"9125EDC7", "00001", x"B6688943", FPU_DIV);
        check_signed_cvt(x"0816B874", RM_RTZ, x"9125EDC6", "00001", x"B6688943", FPU_DIV);
        check_signed_cvt(x"0816B874", RM_RDN, x"9125EDC7", "00001", x"B6688943", FPU_DIV);
        check_signed_cvt(x"0816B874", RM_RUP, x"9125EDC6", "00001", x"B6688943", FPU_DIV);
        check_signed_cvt(x"0816B874", RM_RMM, x"9125EDC7", "00001", x"B6688943", FPU_DIV);
        check_signed_cvt(x"8DF99DC6", RM_RNE, x"8004D3B1", "00011", x"4F4EDA6D", FPU_DIV);
        check_signed_cvt(x"8DF99DC6", RM_RTZ, x"8004D3B1", "00011", x"4F4EDA6D", FPU_DIV);
        check_signed_cvt(x"8DF99DC6", RM_RDN, x"8004D3B2", "00011", x"4F4EDA6D", FPU_DIV);
        check_signed_cvt(x"8DF99DC6", RM_RUP, x"8004D3B1", "00011", x"4F4EDA6D", FPU_DIV);
        check_signed_cvt(x"8DF99DC6", RM_RMM, x"8004D3B1", "00011", x"4F4EDA6D", FPU_DIV);
        check_signed_cvt(x"031C78E8", RM_RNE, x"B6DCAA4D", "00001", x"8BB58727", FPU_DIV);
        check_signed_cvt(x"031C78E8", RM_RTZ, x"B6DCAA4D", "00001", x"8BB58727", FPU_DIV);
        check_signed_cvt(x"031C78E8", RM_RDN, x"B6DCAA4E", "00001", x"8BB58727", FPU_DIV);
        check_signed_cvt(x"031C78E8", RM_RUP, x"B6DCAA4D", "00001", x"8BB58727", FPU_DIV);
        check_signed_cvt(x"031C78E8", RM_RMM, x"B6DCAA4D", "00001", x"8BB58727", FPU_DIV);
        check_signed_cvt(x"DB4F5A5A", RM_RNE, x"4A89F2FE", "00001", x"D04065F1", FPU_DIV);
        check_signed_cvt(x"DB4F5A5A", RM_RTZ, x"4A89F2FD", "00001", x"D04065F1", FPU_DIV);
        check_signed_cvt(x"DB4F5A5A", RM_RDN, x"4A89F2FD", "00001", x"D04065F1", FPU_DIV);
        check_signed_cvt(x"DB4F5A5A", RM_RUP, x"4A89F2FE", "00001", x"D04065F1", FPU_DIV);
        check_signed_cvt(x"DB4F5A5A", RM_RMM, x"4A89F2FE", "00001", x"D04065F1", FPU_DIV);
        check_signed_cvt(x"6CDB269C", RM_RNE, x"D22126DE", "00001", x"DA2E114B", FPU_DIV);
        check_signed_cvt(x"6CDB269C", RM_RTZ, x"D22126DE", "00001", x"DA2E114B", FPU_DIV);
        check_signed_cvt(x"6CDB269C", RM_RDN, x"D22126DF", "00001", x"DA2E114B", FPU_DIV);
        check_signed_cvt(x"6CDB269C", RM_RUP, x"D22126DE", "00001", x"DA2E114B", FPU_DIV);
        check_signed_cvt(x"6CDB269C", RM_RMM, x"D22126DE", "00001", x"DA2E114B", FPU_DIV);
        check_signed_cvt(x"5BFCB62E", RM_RNE, x"3815636F", "00001", x"635887B5", FPU_DIV);
        check_signed_cvt(x"5BFCB62E", RM_RTZ, x"3815636F", "00001", x"635887B5", FPU_DIV);
        check_signed_cvt(x"5BFCB62E", RM_RDN, x"3815636F", "00001", x"635887B5", FPU_DIV);
        check_signed_cvt(x"5BFCB62E", RM_RUP, x"38156370", "00001", x"635887B5", FPU_DIV);
        check_signed_cvt(x"5BFCB62E", RM_RMM, x"3815636F", "00001", x"635887B5", FPU_DIV);
        check_signed_cvt(x"CEACF590", RM_RNE, x"6E0B6AB4", "00001", x"A01ECBAF", FPU_DIV);
        check_signed_cvt(x"CEACF590", RM_RTZ, x"6E0B6AB3", "00001", x"A01ECBAF", FPU_DIV);
        check_signed_cvt(x"CEACF590", RM_RDN, x"6E0B6AB3", "00001", x"A01ECBAF", FPU_DIV);
        check_signed_cvt(x"CEACF590", RM_RUP, x"6E0B6AB4", "00001", x"A01ECBAF", FPU_DIV);
        check_signed_cvt(x"CEACF590", RM_RMM, x"6E0B6AB4", "00001", x"A01ECBAF", FPU_DIV);
        check_signed_cvt(x"873E0542", RM_RNE, x"80000000", "00011", x"541F83B9", FPU_DIV);
        check_signed_cvt(x"873E0542", RM_RTZ, x"80000000", "00011", x"541F83B9", FPU_DIV);
        check_signed_cvt(x"873E0542", RM_RDN, x"80000001", "00011", x"541F83B9", FPU_DIV);
        check_signed_cvt(x"873E0542", RM_RUP, x"80000000", "00011", x"541F83B9", FPU_DIV);
        check_signed_cvt(x"873E0542", RM_RMM, x"80000000", "00011", x"541F83B9", FPU_DIV);
        check_signed_cvt(x"ED9559C4", RM_RNE, x"7F800000", "00101", x"92EC9A53", FPU_DIV);
        check_signed_cvt(x"ED9559C4", RM_RTZ, x"7F7FFFFF", "00101", x"92EC9A53", FPU_DIV);
        check_signed_cvt(x"ED9559C4", RM_RDN, x"7F7FFFFF", "00101", x"92EC9A53", FPU_DIV);
        check_signed_cvt(x"ED9559C4", RM_RUP, x"7F800000", "00101", x"92EC9A53", FPU_DIV);
        check_signed_cvt(x"ED9559C4", RM_RMM, x"7F800000", "00101", x"92EC9A53", FPU_DIV);
        check_signed_cvt(x"0A0ADB96", RM_RNE, x"C55E5B68", "00001", x"841FDDFD", FPU_DIV);
        check_signed_cvt(x"0A0ADB96", RM_RTZ, x"C55E5B67", "00001", x"841FDDFD", FPU_DIV);
        check_signed_cvt(x"0A0ADB96", RM_RDN, x"C55E5B68", "00001", x"841FDDFD", FPU_DIV);
        check_signed_cvt(x"0A0ADB96", RM_RUP, x"C55E5B67", "00001", x"841FDDFD", FPU_DIV);
        check_signed_cvt(x"0A0ADB96", RM_RMM, x"C55E5B68", "00001", x"841FDDFD", FPU_DIV);
        check_signed_cvt(x"52350738", RM_RNE, x"533A64FE", "00001", x"3E78A137", FPU_DIV);
        check_signed_cvt(x"52350738", RM_RTZ, x"533A64FE", "00001", x"3E78A137", FPU_DIV);
        check_signed_cvt(x"52350738", RM_RDN, x"533A64FE", "00001", x"3E78A137", FPU_DIV);
        check_signed_cvt(x"52350738", RM_RUP, x"533A64FF", "00001", x"3E78A137", FPU_DIV);
        check_signed_cvt(x"52350738", RM_RMM, x"533A64FE", "00001", x"3E78A137", FPU_DIV);
        check_signed_cvt(x"372A0D2A", RM_RNE, x"62B9C22E", "00001", x"13EA5A81", FPU_DIV);
        check_signed_cvt(x"372A0D2A", RM_RTZ, x"62B9C22E", "00001", x"13EA5A81", FPU_DIV);
        check_signed_cvt(x"372A0D2A", RM_RDN, x"62B9C22E", "00001", x"13EA5A81", FPU_DIV);
        check_signed_cvt(x"372A0D2A", RM_RUP, x"62B9C22F", "00001", x"13EA5A81", FPU_DIV);
        check_signed_cvt(x"372A0D2A", RM_RMM, x"62B9C22E", "00001", x"13EA5A81", FPU_DIV);
        assert conversion_failures = 0 report "Binary32 division controls failed" severity failure;
        report "Binary32 division checks: " & integer'image(conversion_cases);
        issue_tagged(FPU_DIV, x"40800000", x"40000000", 24, 41);
        expect_response("tagged division", x"40000000", 24, 41);
        issue_tagged(FPU_DIV, x"3F800000", x"00000000", 25, 42, '1');
        expect_killed("flushed division");
        issue_tagged(FPU_FCLASS, x"40000000", x"00000000", 26, 43);
        expect_response("class after division flush", x"00000040", 26, 43);
        assert pipeline_failures = 0 report "Division pipeline controls failed" severity failure;
        -- Exact squared comparisons against adjacent positive binary32 words.
        conversion_cases := 0;
        conversion_failures := 0;
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000000", RM_RDN, x"00000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000000", RM_RNE, x"80000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000000", RM_RTZ, x"80000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000000", RM_RDN, x"80000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000000", RM_RUP, x"80000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000000", RM_RMM, x"80000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800000", RM_RTZ, x"3F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800000", RM_RDN, x"3F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800000", RM_RUP, x"3F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800000", RM_RMM, x"3F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40000000", RM_RNE, x"3FB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40000000", RM_RTZ, x"3FB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40000000", RM_RDN, x"3FB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40000000", RM_RUP, x"3FB504F4", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40000000", RM_RMM, x"3FB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40800000", RM_RNE, x"40000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40800000", RM_RTZ, x"40000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40800000", RM_RDN, x"40000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40800000", RM_RUP, x"40000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"40800000", RM_RMM, x"40000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"41100000", RM_RNE, x"40400000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"41100000", RM_RTZ, x"40400000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"41100000", RM_RDN, x"40400000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"41100000", RM_RUP, x"40400000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"41100000", RM_RMM, x"40400000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F000000", RM_RNE, x"3F3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F000000", RM_RTZ, x"3F3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F000000", RM_RDN, x"3F3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F000000", RM_RUP, x"3F3504F4", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F000000", RM_RMM, x"3F3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F7FFFFF", RM_RNE, x"3F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F7FFFFF", RM_RTZ, x"3F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F7FFFFF", RM_RDN, x"3F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F7FFFFF", RM_RUP, x"3F800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F7FFFFF", RM_RMM, x"3F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800001", RM_RNE, x"3F800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800001", RM_RTZ, x"3F800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800001", RM_RDN, x"3F800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800001", RM_RUP, x"3F800001", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3F800001", RM_RMM, x"3F800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000001", RM_RNE, x"1A3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000001", RM_RTZ, x"1A3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000001", RM_RDN, x"1A3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000001", RM_RUP, x"1A3504F4", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000001", RM_RMM, x"1A3504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000002", RM_RNE, x"1A800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000002", RM_RTZ, x"1A800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000002", RM_RDN, x"1A800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000002", RM_RUP, x"1A800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000002", RM_RMM, x"1A800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000003", RM_RNE, x"1A9CC471", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000003", RM_RTZ, x"1A9CC470", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000003", RM_RDN, x"1A9CC470", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000003", RM_RUP, x"1A9CC471", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00000003", RM_RMM, x"1A9CC471", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"007FFFFF", RM_RNE, x"1FFFFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"007FFFFF", RM_RTZ, x"1FFFFFFE", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"007FFFFF", RM_RDN, x"1FFFFFFE", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"007FFFFF", RM_RUP, x"1FFFFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"007FFFFF", RM_RMM, x"1FFFFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800000", RM_RNE, x"20000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800000", RM_RTZ, x"20000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800000", RM_RDN, x"20000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800000", RM_RUP, x"20000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800000", RM_RMM, x"20000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800001", RM_RNE, x"20000000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800001", RM_RTZ, x"20000000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800001", RM_RDN, x"20000000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800001", RM_RUP, x"20000001", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"00800001", RM_RMM, x"20000000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"5F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"5F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"5F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"5F800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"5F7FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800000", RM_RNE, x"7F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800000", RM_RTZ, x"7F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800000", RM_RDN, x"7F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800000", RM_RUP, x"7F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800000", RM_RMM, x"7F800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800000", RM_RNE, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800000", RM_RTZ, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800000", RM_RDN, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800000", RM_RUP, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800000", RM_RMM, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800001", RM_RDN, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800001", RM_RUP, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7F800001", RM_RMM, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FFC12345", RM_RNE, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FFC12345", RM_RTZ, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FFC12345", RM_RDN, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FFC12345", RM_RUP, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FFC12345", RM_RMM, x"7FC00000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800001", RM_RNE, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800001", RM_RTZ, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800001", RM_RDN, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800001", RM_RUP, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"FF800001", RM_RMM, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"BF800000", RM_RNE, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"BF800000", RM_RTZ, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"BF800000", RM_RDN, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"BF800000", RM_RUP, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"BF800000", RM_RMM, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000001", RM_RNE, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000001", RM_RTZ, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000001", RM_RDN, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000001", RM_RUP, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"80000001", RM_RMM, x"7FC00000", "10000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E800000", RM_RNE, x"3F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E800000", RM_RTZ, x"3F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E800000", RM_RDN, x"3F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E800000", RM_RUP, x"3F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E800000", RM_RMM, x"3F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E000000", RM_RNE, x"3EB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E000000", RM_RTZ, x"3EB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E000000", RM_RDN, x"3EB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E000000", RM_RUP, x"3EB504F4", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"3E000000", RM_RMM, x"3EB504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B800000", RM_RNE, x"45800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B800000", RM_RTZ, x"45800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B800000", RM_RDN, x"45800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B800000", RM_RUP, x"45800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B800000", RM_RMM, x"45800000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B7FFFFF", RM_RNE, x"457FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B7FFFFF", RM_RTZ, x"457FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B7FFFFF", RM_RDN, x"457FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B7FFFFF", RM_RUP, x"45800000", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"4B7FFFFF", RM_RMM, x"457FFFFF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E800000", RM_RNE, x"5F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E800000", RM_RTZ, x"5F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E800000", RM_RDN, x"5F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E800000", RM_RUP, x"5F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E800000", RM_RMM, x"5F000000", "00000", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"01000000", RM_RNE, x"203504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"01000000", RM_RTZ, x"203504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"01000000", RM_RDN, x"203504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"01000000", RM_RUP, x"203504F4", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"01000000", RM_RMM, x"203504F3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"388766D6", RM_RNE, x"3C03A61B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"388766D6", RM_RTZ, x"3C03A61A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"388766D6", RM_RDN, x"3C03A61A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"388766D6", RM_RUP, x"3C03A61B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"388766D6", RM_RMM, x"3C03A61B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"192E703D", RM_RNE, x"2C5351FA", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"192E703D", RM_RTZ, x"2C5351FA", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"192E703D", RM_RDN, x"2C5351FA", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"192E703D", RM_RUP, x"2C5351FB", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"192E703D", RM_RMM, x"2C5351FA", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7A77F478", RM_RNE, x"5CFBF204", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7A77F478", RM_RTZ, x"5CFBF203", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7A77F478", RM_RDN, x"5CFBF203", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7A77F478", RM_RUP, x"5CFBF204", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7A77F478", RM_RMM, x"5CFBF204", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1FA62D77", RM_RNE, x"2F91D84B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1FA62D77", RM_RTZ, x"2F91D84A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1FA62D77", RM_RDN, x"2F91D84A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1FA62D77", RM_RUP, x"2F91D84B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1FA62D77", RM_RMM, x"2F91D84B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E9BAC6A", RM_RNE, x"5F0D2904", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E9BAC6A", RM_RTZ, x"5F0D2904", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E9BAC6A", RM_RDN, x"5F0D2904", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E9BAC6A", RM_RUP, x"5F0D2905", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7E9BAC6A", RM_RMM, x"5F0D2904", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0762F0C1", RM_RNE, x"2371085E", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0762F0C1", RM_RTZ, x"2371085D", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0762F0C1", RM_RDN, x"2371085D", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0762F0C1", RM_RUP, x"2371085E", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0762F0C1", RM_RMM, x"2371085E", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0B3B132C", RM_RNE, x"255AD72C", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0B3B132C", RM_RTZ, x"255AD72C", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0B3B132C", RM_RDN, x"255AD72C", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0B3B132C", RM_RUP, x"255AD72D", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"0B3B132C", RM_RMM, x"255AD72C", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"375E749B", RM_RNE, x"3B6EA39A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"375E749B", RM_RTZ, x"3B6EA39A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"375E749B", RM_RDN, x"3B6EA39A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"375E749B", RM_RUP, x"3B6EA39B", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"375E749B", RM_RMM, x"3B6EA39A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"11D3A13E", RM_RNE, x"28A49612", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"11D3A13E", RM_RTZ, x"28A49611", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"11D3A13E", RM_RDN, x"28A49611", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"11D3A13E", RM_RUP, x"28A49612", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"11D3A13E", RM_RMM, x"28A49612", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"357AD785", RM_RNE, x"3A7D6866", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"357AD785", RM_RTZ, x"3A7D6866", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"357AD785", RM_RDN, x"3A7D6866", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"357AD785", RM_RUP, x"3A7D6867", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"357AD785", RM_RMM, x"3A7D6866", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7187E320", RM_RNE, x"5883E279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7187E320", RM_RTZ, x"5883E278", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7187E320", RM_RDN, x"5883E278", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7187E320", RM_RUP, x"5883E279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"7187E320", RM_RMM, x"5883E279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"52F43BFF", RM_RNE, x"4930CF85", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"52F43BFF", RM_RTZ, x"4930CF85", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"52F43BFF", RM_RDN, x"4930CF85", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"52F43BFF", RM_RUP, x"4930CF86", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"52F43BFF", RM_RMM, x"4930CF85", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1EA49952", RM_RNE, x"2F112685", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1EA49952", RM_RTZ, x"2F112685", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1EA49952", RM_RDN, x"2F112685", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1EA49952", RM_RUP, x"2F112686", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1EA49952", RM_RMM, x"2F112685", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"58E36889", RM_RNE, x"4C2A9C88", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"58E36889", RM_RTZ, x"4C2A9C88", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"58E36889", RM_RDN, x"4C2A9C88", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"58E36889", RM_RUP, x"4C2A9C89", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"58E36889", RM_RMM, x"4C2A9C88", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1102D854", RM_RNE, x"28370520", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1102D854", RM_RTZ, x"28370520", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1102D854", RM_RDN, x"28370520", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1102D854", RM_RUP, x"28370521", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"1102D854", RM_RMM, x"28370520", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"5BF967A3", RM_RNE, x"4DB2AC21", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"5BF967A3", RM_RTZ, x"4DB2AC20", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"5BF967A3", RM_RDN, x"4DB2AC20", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"5BF967A3", RM_RUP, x"4DB2AC21", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"5BF967A3", RM_RMM, x"4DB2AC21", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"664F28A6", RM_RNE, x"52E649C7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"664F28A6", RM_RTZ, x"52E649C6", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"664F28A6", RM_RDN, x"52E649C6", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"664F28A6", RM_RUP, x"52E649C7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"664F28A6", RM_RMM, x"52E649C7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"70DC27CD", RM_RNE, x"5827DE63", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"70DC27CD", RM_RTZ, x"5827DE63", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"70DC27CD", RM_RDN, x"5827DE63", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"70DC27CD", RM_RUP, x"5827DE64", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"70DC27CD", RM_RMM, x"5827DE63", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"127DA6C8", RM_RNE, x"28FED2B3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"127DA6C8", RM_RTZ, x"28FED2B2", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"127DA6C8", RM_RDN, x"28FED2B2", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"127DA6C8", RM_RUP, x"28FED2B3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"127DA6C8", RM_RMM, x"28FED2B3", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"06CC1B87", RM_RNE, x"2321A279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"06CC1B87", RM_RTZ, x"2321A279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"06CC1B87", RM_RDN, x"2321A279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"06CC1B87", RM_RUP, x"2321A27A", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"06CC1B87", RM_RMM, x"2321A279", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"17F3233A", RM_RNE, x"2BB069C7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"17F3233A", RM_RTZ, x"2BB069C6", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"17F3233A", RM_RDN, x"2BB069C6", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"17F3233A", RM_RUP, x"2BB069C7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"17F3233A", RM_RMM, x"2BB069C7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"447AD951", RM_RNE, x"41FD694F", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"447AD951", RM_RTZ, x"41FD694E", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"447AD951", RM_RDN, x"41FD694E", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"447AD951", RM_RUP, x"41FD694F", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"447AD951", RM_RMM, x"41FD694F", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"622B427C", RM_RNE, x"50D162CF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"622B427C", RM_RTZ, x"50D162CE", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"622B427C", RM_RDN, x"50D162CE", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"622B427C", RM_RUP, x"50D162CF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"622B427C", RM_RMM, x"50D162CF", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"733ABBAB", RM_RNE, x"595AA3F8", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"733ABBAB", RM_RTZ, x"595AA3F7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"733ABBAB", RM_RDN, x"595AA3F7", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"733ABBAB", RM_RUP, x"595AA3F8", "00001", x"7FC01234", FPU_SQRT);
        check_signed_cvt(x"733ABBAB", RM_RMM, x"595AA3F8", "00001", x"7FC01234", FPU_SQRT);
        assert conversion_failures = 0 report "Binary32 square root controls failed" severity failure;
        report "Binary32 square root checks: " & integer'image(conversion_cases);
        issue_tagged(FPU_SQRT, x"40800000", x"7FC00000", 24, 41);
        expect_response("tagged square root", x"40000000", 24, 41);
        issue_tagged(FPU_SQRT, x"BF800000", x"00000000", 25, 42, '1');
        expect_killed("flushed square root");
        issue_tagged(FPU_ADD, x"3F800000", x"3F800000", 26, 43);
        expect_response("add after square root flush", x"40000000", 26, 43);
        assert pipeline_failures = 0 report "Square root pipeline controls failed" severity failure;
        -- Exact signed product-plus-addend integer oracle; no intermediate rounding.
        conversion_cases := 0;
        conversion_failures := 0;
        check_signed_cvt(x"3F800000", RM_RNE, x"40A00000", "00000", x"40000000", FPU_FMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"40A00000", "00000", x"40000000", FPU_FMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RDN, x"40A00000", "00000", x"40000000", FPU_FMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RUP, x"40A00000", "00000", x"40000000", FPU_FMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RMM, x"40A00000", "00000", x"40000000", FPU_FMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RNE, x"BF800000", "00000", x"40000000", FPU_FMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"BF800000", "00000", x"40000000", FPU_FMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RDN, x"BF800000", "00000", x"40000000", FPU_FMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RUP, x"BF800000", "00000", x"40000000", FPU_FMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RMM, x"BF800000", "00000", x"40000000", FPU_FMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RNE, x"3F800000", "00000", x"40000000", FPU_FNMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"3F800000", "00000", x"40000000", FPU_FNMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RDN, x"3F800000", "00000", x"40000000", FPU_FNMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RUP, x"3F800000", "00000", x"40000000", FPU_FNMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RMM, x"3F800000", "00000", x"40000000", FPU_FNMSUB, x"40400000");
        check_signed_cvt(x"3F800000", RM_RNE, x"C0A00000", "00000", x"40000000", FPU_FNMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"C0A00000", "00000", x"40000000", FPU_FNMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RDN, x"C0A00000", "00000", x"40000000", FPU_FNMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RUP, x"C0A00000", "00000", x"40000000", FPU_FNMADD, x"40400000");
        check_signed_cvt(x"3F800000", RM_RMM, x"C0A00000", "00000", x"40000000", FPU_FNMADD, x"40400000");
        check_signed_cvt(x"3F800001", RM_RNE, x"A8800000", "00000", x"3F7FFFFE", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"A8800000", "00000", x"3F7FFFFE", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"A8800000", "00000", x"3F7FFFFE", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"A8800000", "00000", x"3F7FFFFE", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"A8800000", "00000", x"3F7FFFFE", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"40000000", "00001", x"3F7FFFFE", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"3FFFFFFF", "00001", x"3F7FFFFE", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"3FFFFFFF", "00001", x"3F7FFFFE", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"40000000", "00001", x"3F7FFFFE", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"40000000", "00001", x"3F7FFFFE", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"C0000000", "00001", x"3F7FFFFE", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"BFFFFFFF", "00001", x"3F7FFFFE", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"C0000000", "00001", x"3F7FFFFE", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"BFFFFFFF", "00001", x"3F7FFFFE", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"C0000000", "00001", x"3F7FFFFE", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"28800000", "00000", x"3F7FFFFE", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"28800000", "00000", x"3F7FFFFE", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"28800000", "00000", x"3F7FFFFE", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"28800000", "00000", x"3F7FFFFE", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"28800000", "00000", x"3F7FFFFE", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"337FFFFE", "00000", x"3F7FFFFF", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"337FFFFE", "00000", x"3F7FFFFF", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"337FFFFE", "00000", x"3F7FFFFF", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"337FFFFE", "00000", x"3F7FFFFF", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"337FFFFE", "00000", x"3F7FFFFF", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"40000000", "00001", x"3F7FFFFF", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"40000000", "00001", x"3F7FFFFF", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"40000000", "00001", x"3F7FFFFF", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"40000001", "00001", x"3F7FFFFF", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"40000000", "00001", x"3F7FFFFF", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"C0000000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"C0000000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"C0000001", "00001", x"3F7FFFFF", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"C0000000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"C0000000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RNE, x"B37FFFFE", "00000", x"3F7FFFFF", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RTZ, x"B37FFFFE", "00000", x"3F7FFFFF", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RDN, x"B37FFFFE", "00000", x"3F7FFFFF", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RUP, x"B37FFFFE", "00000", x"3F7FFFFF", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800001", RM_RMM, x"B37FFFFE", "00000", x"3F7FFFFF", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F7FFFFF", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFF", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFF", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F7FFFFF", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F7FFFFF", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F800000", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFF", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFF", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F800000", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F800000", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"FF800000", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"FF7FFFFF", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"FF800000", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"FF7FFFFF", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"FF800000", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"FF7FFFFF", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"FF7FFFFF", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"FF7FFFFF", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"FF7FFFFF", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"FF7FFFFF", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"7F800000", "00101", x"3F800000", FPU_FMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"7F7FFFFF", "00101", x"3F800000", FPU_FMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"7F7FFFFF", "00101", x"3F800000", FPU_FMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"7F800000", "00101", x"3F800000", FPU_FMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"7F800000", "00101", x"3F800000", FPU_FMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"00000000", "00000", x"3F800000", FPU_FMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"00000000", "00000", x"3F800000", FPU_FMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"80000000", "00000", x"3F800000", FPU_FMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"00000000", "00000", x"3F800000", FPU_FMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"00000000", "00000", x"3F800000", FPU_FMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"00000000", "00000", x"3F800000", FPU_FNMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"00000000", "00000", x"3F800000", FPU_FNMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"80000000", "00000", x"3F800000", FPU_FNMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"00000000", "00000", x"3F800000", FPU_FNMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"00000000", "00000", x"3F800000", FPU_FNMSUB, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"FF800000", "00101", x"3F800000", FPU_FNMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"FF7FFFFF", "00101", x"3F800000", FPU_FNMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"FF800000", "00101", x"3F800000", FPU_FNMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"FF7FFFFF", "00101", x"3F800000", FPU_FNMADD, x"7F7FFFFF");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"FF800000", "00101", x"3F800000", FPU_FNMADD, x"7F7FFFFF");
        check_signed_cvt(x"00800000", RM_RNE, x"00400001", "00000", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"00400001", "00000", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RDN, x"00400001", "00000", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RUP, x"00400001", "00000", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RMM, x"00400001", "00000", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RNE, x"003FFFFF", "00000", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"003FFFFF", "00000", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RDN, x"003FFFFF", "00000", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RUP, x"003FFFFF", "00000", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RMM, x"003FFFFF", "00000", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RNE, x"803FFFFF", "00000", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"803FFFFF", "00000", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RDN, x"803FFFFF", "00000", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RUP, x"803FFFFF", "00000", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RMM, x"803FFFFF", "00000", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00800000", RM_RNE, x"80400001", "00000", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"80400001", "00000", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RDN, x"80400001", "00000", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RUP, x"80400001", "00000", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00800000", RM_RMM, x"80400001", "00000", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00011", x"3F000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RTZ, x"00000000", "00011", x"3F000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RDN, x"00000000", "00011", x"3F000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00011", x"3F000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RMM, x"00000001", "00011", x"3F000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00011", x"3F000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RTZ, x"00000000", "00011", x"3F000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RDN, x"00000000", "00011", x"3F000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00011", x"3F000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RMM, x"00000001", "00011", x"3F000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RNE, x"80000000", "00011", x"3F000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RTZ, x"80000000", "00011", x"3F000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RDN, x"80000001", "00011", x"3F000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RUP, x"80000000", "00011", x"3F000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RMM, x"80000001", "00011", x"3F000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"00000001", RM_RNE, x"80000000", "00011", x"3F000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RTZ, x"80000000", "00011", x"3F000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RDN, x"80000001", "00011", x"3F000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RUP, x"80000000", "00011", x"3F000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RMM, x"80000001", "00011", x"3F000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"00000001", RM_RNE, x"00000002", "00011", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RTZ, x"00000001", "00011", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RDN, x"00000001", "00011", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RUP, x"00000002", "00011", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RMM, x"00000002", "00011", x"3F000000", FPU_FMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RNE, x"80000000", "00011", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RTZ, x"80000000", "00011", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RDN, x"80000001", "00011", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RUP, x"80000000", "00011", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RMM, x"80000001", "00011", x"3F000000", FPU_FMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RNE, x"00000000", "00011", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RTZ, x"00000000", "00011", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RDN, x"00000000", "00011", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RUP, x"00000001", "00011", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RMM, x"00000001", "00011", x"3F000000", FPU_FNMSUB, x"00000001");
        check_signed_cvt(x"00000001", RM_RNE, x"80000002", "00011", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RTZ, x"80000001", "00011", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RDN, x"80000002", "00011", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RUP, x"80000001", "00011", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"00000001", RM_RMM, x"80000002", "00011", x"3F000000", FPU_FNMADD, x"00000001");
        check_signed_cvt(x"80000001", RM_RNE, x"80000000", "00011", x"3F000000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RTZ, x"80000000", "00011", x"3F000000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RDN, x"80000001", "00011", x"3F000000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RUP, x"80000000", "00011", x"3F000000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RMM, x"80000001", "00011", x"3F000000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RNE, x"80000000", "00011", x"3F000000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RTZ, x"80000000", "00011", x"3F000000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RDN, x"80000001", "00011", x"3F000000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RUP, x"80000000", "00011", x"3F000000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RMM, x"80000001", "00011", x"3F000000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RNE, x"00000000", "00011", x"3F000000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RTZ, x"00000000", "00011", x"3F000000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RDN, x"00000000", "00011", x"3F000000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RUP, x"00000001", "00011", x"3F000000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RMM, x"00000001", "00011", x"3F000000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"80000001", RM_RNE, x"00000000", "00011", x"3F000000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RTZ, x"00000000", "00011", x"3F000000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RDN, x"00000000", "00011", x"3F000000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RUP, x"00000001", "00011", x"3F000000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"80000001", RM_RMM, x"00000001", "00011", x"3F000000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"00800000", RM_RNE, x"007FFFFE", "00011", x"3F7FFFFF", FPU_FMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"007FFFFE", "00011", x"3F7FFFFF", FPU_FMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RDN, x"007FFFFE", "00011", x"3F7FFFFF", FPU_FMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RUP, x"007FFFFF", "00011", x"3F7FFFFF", FPU_FMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RMM, x"007FFFFF", "00011", x"3F7FFFFF", FPU_FMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RNE, x"00800000", "00001", x"3F7FFFFF", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"00800000", "00001", x"3F7FFFFF", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RDN, x"00800000", "00001", x"3F7FFFFF", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RUP, x"00800001", "00001", x"3F7FFFFF", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RMM, x"00800001", "00001", x"3F7FFFFF", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RNE, x"80800000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"80800000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RDN, x"80800001", "00001", x"3F7FFFFF", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RUP, x"80800000", "00001", x"3F7FFFFF", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RMM, x"80800001", "00001", x"3F7FFFFF", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"00800000", RM_RNE, x"807FFFFE", "00011", x"3F7FFFFF", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RTZ, x"807FFFFE", "00011", x"3F7FFFFF", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RDN, x"807FFFFF", "00011", x"3F7FFFFF", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RUP, x"807FFFFE", "00011", x"3F7FFFFF", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"00800000", RM_RMM, x"807FFFFF", "00011", x"3F7FFFFF", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"00000000", RM_RNE, x"80000000", "00000", x"BF800000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RTZ, x"80000000", "00000", x"BF800000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RDN, x"80000000", "00000", x"BF800000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RUP, x"80000000", "00000", x"BF800000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RMM, x"80000000", "00000", x"BF800000", FPU_FMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"BF800000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"BF800000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RDN, x"80000000", "00000", x"BF800000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"BF800000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"BF800000", FPU_FMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"BF800000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"BF800000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RDN, x"80000000", "00000", x"BF800000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"BF800000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"BF800000", FPU_FNMSUB, x"80000000");
        check_signed_cvt(x"00000000", RM_RNE, x"00000000", "00000", x"BF800000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RTZ, x"00000000", "00000", x"BF800000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RDN, x"00000000", "00000", x"BF800000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RUP, x"00000000", "00000", x"BF800000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"00000000", RM_RMM, x"00000000", "00000", x"BF800000", FPU_FNMADD, x"80000000");
        check_signed_cvt(x"80000000", RM_RNE, x"00000000", "00000", x"40000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RTZ, x"00000000", "00000", x"40000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RDN, x"80000000", "00000", x"40000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RUP, x"00000000", "00000", x"40000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RMM, x"00000000", "00000", x"40000000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RNE, x"80000000", "00000", x"40000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RTZ, x"80000000", "00000", x"40000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RDN, x"80000000", "00000", x"40000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RUP, x"80000000", "00000", x"40000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RMM, x"80000000", "00000", x"40000000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RNE, x"00000000", "00000", x"40000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RTZ, x"00000000", "00000", x"40000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RDN, x"00000000", "00000", x"40000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RUP, x"00000000", "00000", x"40000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RMM, x"00000000", "00000", x"40000000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"80000000", RM_RNE, x"00000000", "00000", x"40000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RTZ, x"00000000", "00000", x"40000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RDN, x"80000000", "00000", x"40000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RUP, x"00000000", "00000", x"40000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"80000000", RM_RMM, x"00000000", "00000", x"40000000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"00000000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"00000000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"00000000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"00000000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"00000000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"00000000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"00000000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"00000000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"00000000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"00000000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"00000000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"00000000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"00000000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"00000000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"00000000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"00000000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"00000000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"00000000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"00000000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"00000000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RNE, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RDN, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RUP, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RMM, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RNE, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RTZ, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RDN, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RUP, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RMM, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"7F800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7F800001", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7F800001", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"7FC12345", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"00000000");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FNMSUB, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800001");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FNMSUB, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RNE, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RDN, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RUP, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RMM, x"7FC00000", "00000", x"3F800000", FPU_FNMADD, x"7FC12345");
        check_signed_cvt(x"3F800000", RM_RNE, x"FF800000", "00000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"FF800000", "00000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"FF800000", "00000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"FF800000", "00000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"FF800000", "00000", x"3F800000", FPU_FMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RNE, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"7F800000", "00000", x"3F800000", FPU_FMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RNE, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"FF800000", "00000", x"3F800000", FPU_FNMSUB, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RNE, x"7F800000", "00000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"7F800000", "00000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"7F800000", "00000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"7F800000", "00000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"7F800000", "00000", x"3F800000", FPU_FNMADD, x"FF800000");
        check_signed_cvt(x"FF800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RNE, x"FF800000", "00000", x"3F800000", FPU_FMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RTZ, x"FF800000", "00000", x"3F800000", FPU_FMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RDN, x"FF800000", "00000", x"3F800000", FPU_FMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RUP, x"FF800000", "00000", x"3F800000", FPU_FMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RMM, x"FF800000", "00000", x"3F800000", FPU_FMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RNE, x"7F800000", "00000", x"3F800000", FPU_FNMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RTZ, x"7F800000", "00000", x"3F800000", FPU_FNMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RDN, x"7F800000", "00000", x"3F800000", FPU_FNMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RUP, x"7F800000", "00000", x"3F800000", FPU_FNMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RMM, x"7F800000", "00000", x"3F800000", FPU_FNMSUB, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RNE, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RTZ, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RDN, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RUP, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800000");
        check_signed_cvt(x"FF800000", RM_RMM, x"7FC00000", "10000", x"3F800000", FPU_FNMADD, x"7F800000");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"34FFFFFF", "00001", x"00000001", FPU_FMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"34FFFFFE", "00001", x"00000001", FPU_FMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"34FFFFFE", "00001", x"00000001", FPU_FMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"34FFFFFF", "00001", x"00000001", FPU_FMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"34FFFFFF", "00001", x"00000001", FPU_FMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"34FFFFFF", "00001", x"00000001", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"34FFFFFF", "00001", x"00000001", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"34FFFFFF", "00001", x"00000001", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"35000000", "00001", x"00000001", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"34FFFFFF", "00001", x"00000001", FPU_FMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"B4FFFFFF", "00001", x"00000001", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"B4FFFFFF", "00001", x"00000001", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"B5000000", "00001", x"00000001", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"B4FFFFFF", "00001", x"00000001", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"B4FFFFFF", "00001", x"00000001", FPU_FNMSUB, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RNE, x"B4FFFFFF", "00001", x"00000001", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RTZ, x"B4FFFFFE", "00001", x"00000001", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RDN, x"B4FFFFFF", "00001", x"00000001", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RUP, x"B4FFFFFE", "00001", x"00000001", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"7F7FFFFF", RM_RMM, x"B4FFFFFF", "00001", x"00000001", FPU_FNMADD, x"80000001");
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "00000", x"3F800000", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"00000000", "00000", x"3F800000", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"80000000", "00000", x"3F800000", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"00000000", "00000", x"3F800000", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"00000000", "00000", x"3F800000", FPU_FMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RNE, x"40000000", "00000", x"3F800000", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"40000000", "00000", x"3F800000", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"40000000", "00000", x"3F800000", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"40000000", "00000", x"3F800000", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"40000000", "00000", x"3F800000", FPU_FMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RNE, x"C0000000", "00000", x"3F800000", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"C0000000", "00000", x"3F800000", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"C0000000", "00000", x"3F800000", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"C0000000", "00000", x"3F800000", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"C0000000", "00000", x"3F800000", FPU_FNMSUB, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RNE, x"00000000", "00000", x"3F800000", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RTZ, x"00000000", "00000", x"3F800000", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RDN, x"80000000", "00000", x"3F800000", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RUP, x"00000000", "00000", x"3F800000", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"3F800000", RM_RMM, x"00000000", "00000", x"3F800000", FPU_FNMADD, x"BF800000");
        check_signed_cvt(x"40000000", RM_RNE, x"00000000", "00000", x"40400000", FPU_FMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RTZ, x"00000000", "00000", x"40400000", FPU_FMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RDN, x"80000000", "00000", x"40400000", FPU_FMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RUP, x"00000000", "00000", x"40400000", FPU_FMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RMM, x"00000000", "00000", x"40400000", FPU_FMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RNE, x"41400000", "00000", x"40400000", FPU_FMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RTZ, x"41400000", "00000", x"40400000", FPU_FMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RDN, x"41400000", "00000", x"40400000", FPU_FMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RUP, x"41400000", "00000", x"40400000", FPU_FMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RMM, x"41400000", "00000", x"40400000", FPU_FMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RNE, x"C1400000", "00000", x"40400000", FPU_FNMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RTZ, x"C1400000", "00000", x"40400000", FPU_FNMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RDN, x"C1400000", "00000", x"40400000", FPU_FNMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RUP, x"C1400000", "00000", x"40400000", FPU_FNMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RMM, x"C1400000", "00000", x"40400000", FPU_FNMSUB, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RNE, x"00000000", "00000", x"40400000", FPU_FNMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RTZ, x"00000000", "00000", x"40400000", FPU_FNMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RDN, x"80000000", "00000", x"40400000", FPU_FNMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RUP, x"00000000", "00000", x"40400000", FPU_FNMADD, x"C0C00000");
        check_signed_cvt(x"40000000", RM_RMM, x"00000000", "00000", x"40400000", FPU_FNMADD, x"C0C00000");
        check_signed_cvt(x"7F000000", RM_RNE, x"73800000", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RTZ, x"73800000", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RDN, x"73800000", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RUP, x"73800000", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RMM, x"73800000", "00000", x"40000000", FPU_FMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RNE, x"7F800000", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RTZ, x"7F7FFFFF", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RDN, x"7F7FFFFF", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RUP, x"7F800000", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RMM, x"7F800000", "00101", x"40000000", FPU_FMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RNE, x"FF800000", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RTZ, x"FF7FFFFF", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RDN, x"FF800000", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RUP, x"FF7FFFFF", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RMM, x"FF800000", "00101", x"40000000", FPU_FNMSUB, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RNE, x"F3800000", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RTZ, x"F3800000", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RDN, x"F3800000", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RUP, x"F3800000", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"7F000000", RM_RMM, x"F3800000", "00000", x"40000000", FPU_FNMADD, x"FF7FFFFF");
        check_signed_cvt(x"2953BC35", RM_RNE, x"95D2742F", "00001", x"13D9A010", FPU_FMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RTZ, x"95D2742E", "00001", x"13D9A010", FPU_FMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RDN, x"95D2742F", "00001", x"13D9A010", FPU_FMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RUP, x"95D2742E", "00001", x"13D9A010", FPU_FMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RMM, x"95D2742F", "00001", x"13D9A010", FPU_FMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RNE, x"15D2742F", "00001", x"13D9A010", FPU_FMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RTZ, x"15D2742F", "00001", x"13D9A010", FPU_FMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RDN, x"15D2742F", "00001", x"13D9A010", FPU_FMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RUP, x"15D27430", "00001", x"13D9A010", FPU_FMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RMM, x"15D2742F", "00001", x"13D9A010", FPU_FMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RNE, x"95D2742F", "00001", x"13D9A010", FPU_FNMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RTZ, x"95D2742F", "00001", x"13D9A010", FPU_FNMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RDN, x"95D27430", "00001", x"13D9A010", FPU_FNMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RUP, x"95D2742F", "00001", x"13D9A010", FPU_FNMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RMM, x"95D2742F", "00001", x"13D9A010", FPU_FNMSUB, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RNE, x"15D2742F", "00001", x"13D9A010", FPU_FNMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RTZ, x"15D2742E", "00001", x"13D9A010", FPU_FNMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RDN, x"15D2742E", "00001", x"13D9A010", FPU_FNMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RUP, x"15D2742F", "00001", x"13D9A010", FPU_FNMADD, x"95D2742F");
        check_signed_cvt(x"2953BC35", RM_RMM, x"15D2742F", "00001", x"13D9A010", FPU_FNMADD, x"95D2742F");
        check_signed_cvt(x"0B0093C2", RM_RNE, x"3FC8A6CF", "00001", x"7447C039", FPU_FMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RTZ, x"3FC8A6CE", "00001", x"7447C039", FPU_FMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RDN, x"3FC8A6CE", "00001", x"7447C039", FPU_FMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RUP, x"3FC8A6CF", "00001", x"7447C039", FPU_FMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RMM, x"3FC8A6CF", "00001", x"7447C039", FPU_FMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RNE, x"3FC8A6CF", "00001", x"7447C039", FPU_FMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RTZ, x"3FC8A6CE", "00001", x"7447C039", FPU_FMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RDN, x"3FC8A6CE", "00001", x"7447C039", FPU_FMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RUP, x"3FC8A6CF", "00001", x"7447C039", FPU_FMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RMM, x"3FC8A6CF", "00001", x"7447C039", FPU_FMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RNE, x"BFC8A6CF", "00001", x"7447C039", FPU_FNMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RTZ, x"BFC8A6CE", "00001", x"7447C039", FPU_FNMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RDN, x"BFC8A6CF", "00001", x"7447C039", FPU_FNMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RUP, x"BFC8A6CE", "00001", x"7447C039", FPU_FNMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RMM, x"BFC8A6CF", "00001", x"7447C039", FPU_FNMSUB, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RNE, x"BFC8A6CF", "00001", x"7447C039", FPU_FNMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RTZ, x"BFC8A6CE", "00001", x"7447C039", FPU_FNMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RDN, x"BFC8A6CF", "00001", x"7447C039", FPU_FNMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RUP, x"BFC8A6CE", "00001", x"7447C039", FPU_FNMADD, x"803B6C44");
        check_signed_cvt(x"0B0093C2", RM_RMM, x"BFC8A6CF", "00001", x"7447C039", FPU_FNMADD, x"803B6C44");
        check_signed_cvt(x"FF3A8AD3", RM_RNE, x"D419CD9A", "00001", x"14531216", FPU_FMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RTZ, x"D419CD99", "00001", x"14531216", FPU_FMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RDN, x"D419CD9A", "00001", x"14531216", FPU_FMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RUP, x"D419CD99", "00001", x"14531216", FPU_FMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RMM, x"D419CD9A", "00001", x"14531216", FPU_FMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RNE, x"D419CD9A", "00001", x"14531216", FPU_FMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RTZ, x"D419CD99", "00001", x"14531216", FPU_FMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RDN, x"D419CD9A", "00001", x"14531216", FPU_FMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RUP, x"D419CD99", "00001", x"14531216", FPU_FMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RMM, x"D419CD9A", "00001", x"14531216", FPU_FMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RNE, x"5419CD9A", "00001", x"14531216", FPU_FNMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RTZ, x"5419CD99", "00001", x"14531216", FPU_FNMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RDN, x"5419CD99", "00001", x"14531216", FPU_FNMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RUP, x"5419CD9A", "00001", x"14531216", FPU_FNMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RMM, x"5419CD9A", "00001", x"14531216", FPU_FNMSUB, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RNE, x"5419CD9A", "00001", x"14531216", FPU_FNMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RTZ, x"5419CD99", "00001", x"14531216", FPU_FNMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RDN, x"5419CD99", "00001", x"14531216", FPU_FNMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RUP, x"5419CD9A", "00001", x"14531216", FPU_FNMADD, x"2201A27D");
        check_signed_cvt(x"FF3A8AD3", RM_RMM, x"5419CD9A", "00001", x"14531216", FPU_FNMADD, x"2201A27D");
        check_signed_cvt(x"7B7701B8", RM_RNE, x"75BE6BAA", "00001", x"172159B7", FPU_FMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RTZ, x"75BE6BAA", "00001", x"172159B7", FPU_FMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RDN, x"75BE6BAA", "00001", x"172159B7", FPU_FMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RUP, x"75BE6BAB", "00001", x"172159B7", FPU_FMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RMM, x"75BE6BAA", "00001", x"172159B7", FPU_FMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RNE, x"F5BE6BAA", "00001", x"172159B7", FPU_FMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RTZ, x"F5BE6BA9", "00001", x"172159B7", FPU_FMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RDN, x"F5BE6BAA", "00001", x"172159B7", FPU_FMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RUP, x"F5BE6BA9", "00001", x"172159B7", FPU_FMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RMM, x"F5BE6BAA", "00001", x"172159B7", FPU_FMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RNE, x"75BE6BAA", "00001", x"172159B7", FPU_FNMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RTZ, x"75BE6BA9", "00001", x"172159B7", FPU_FNMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RDN, x"75BE6BA9", "00001", x"172159B7", FPU_FNMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RUP, x"75BE6BAA", "00001", x"172159B7", FPU_FNMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RMM, x"75BE6BAA", "00001", x"172159B7", FPU_FNMSUB, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RNE, x"F5BE6BAA", "00001", x"172159B7", FPU_FNMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RTZ, x"F5BE6BAA", "00001", x"172159B7", FPU_FNMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RDN, x"F5BE6BAB", "00001", x"172159B7", FPU_FNMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RUP, x"F5BE6BAA", "00001", x"172159B7", FPU_FNMADD, x"75BE6BAA");
        check_signed_cvt(x"7B7701B8", RM_RMM, x"F5BE6BAA", "00001", x"172159B7", FPU_FNMADD, x"75BE6BAA");
        check_signed_cvt(x"999A2701", RM_RNE, x"B35044DB", "00001", x"43E6546C", FPU_FMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RTZ, x"B35044DB", "00001", x"43E6546C", FPU_FMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RDN, x"B35044DC", "00001", x"43E6546C", FPU_FMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RUP, x"B35044DB", "00001", x"43E6546C", FPU_FMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RMM, x"B35044DB", "00001", x"43E6546C", FPU_FMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RNE, x"335044DB", "00001", x"43E6546C", FPU_FMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RTZ, x"335044DA", "00001", x"43E6546C", FPU_FMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RDN, x"335044DA", "00001", x"43E6546C", FPU_FMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RUP, x"335044DB", "00001", x"43E6546C", FPU_FMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RMM, x"335044DB", "00001", x"43E6546C", FPU_FMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RNE, x"B35044DB", "00001", x"43E6546C", FPU_FNMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RTZ, x"B35044DA", "00001", x"43E6546C", FPU_FNMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RDN, x"B35044DB", "00001", x"43E6546C", FPU_FNMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RUP, x"B35044DA", "00001", x"43E6546C", FPU_FNMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RMM, x"B35044DB", "00001", x"43E6546C", FPU_FNMSUB, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RNE, x"335044DB", "00001", x"43E6546C", FPU_FNMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RTZ, x"335044DB", "00001", x"43E6546C", FPU_FNMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RDN, x"335044DB", "00001", x"43E6546C", FPU_FNMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RUP, x"335044DC", "00001", x"43E6546C", FPU_FNMADD, x"B35044DB");
        check_signed_cvt(x"999A2701", RM_RMM, x"335044DB", "00001", x"43E6546C", FPU_FNMADD, x"B35044DB");
        check_signed_cvt(x"0C54B47E", RM_RNE, x"A9A89860", "00001", x"3CF451C5", FPU_FMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RTZ, x"A9A8985F", "00001", x"3CF451C5", FPU_FMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RDN, x"A9A89860", "00001", x"3CF451C5", FPU_FMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RUP, x"A9A8985F", "00001", x"3CF451C5", FPU_FMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RMM, x"A9A89860", "00001", x"3CF451C5", FPU_FMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RNE, x"29A89860", "00001", x"3CF451C5", FPU_FMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RTZ, x"29A89860", "00001", x"3CF451C5", FPU_FMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RDN, x"29A89860", "00001", x"3CF451C5", FPU_FMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RUP, x"29A89861", "00001", x"3CF451C5", FPU_FMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RMM, x"29A89860", "00001", x"3CF451C5", FPU_FMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RNE, x"A9A89860", "00001", x"3CF451C5", FPU_FNMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RTZ, x"A9A89860", "00001", x"3CF451C5", FPU_FNMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RDN, x"A9A89861", "00001", x"3CF451C5", FPU_FNMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RUP, x"A9A89860", "00001", x"3CF451C5", FPU_FNMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RMM, x"A9A89860", "00001", x"3CF451C5", FPU_FNMSUB, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RNE, x"29A89860", "00001", x"3CF451C5", FPU_FNMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RTZ, x"29A8985F", "00001", x"3CF451C5", FPU_FNMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RDN, x"29A8985F", "00001", x"3CF451C5", FPU_FNMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RUP, x"29A89860", "00001", x"3CF451C5", FPU_FNMADD, x"A9A89860");
        check_signed_cvt(x"0C54B47E", RM_RMM, x"29A89860", "00001", x"3CF451C5", FPU_FNMADD, x"A9A89860");
        check_signed_cvt(x"E814F03F", RM_RNE, x"7C01E2D8", "00001", x"D35F4092", FPU_FMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RTZ, x"7C01E2D7", "00001", x"D35F4092", FPU_FMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RDN, x"7C01E2D7", "00001", x"D35F4092", FPU_FMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RUP, x"7C01E2D8", "00001", x"D35F4092", FPU_FMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RMM, x"7C01E2D8", "00001", x"D35F4092", FPU_FMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RNE, x"7C01E2D8", "00001", x"D35F4092", FPU_FMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RTZ, x"7C01E2D7", "00001", x"D35F4092", FPU_FMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RDN, x"7C01E2D7", "00001", x"D35F4092", FPU_FMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RUP, x"7C01E2D8", "00001", x"D35F4092", FPU_FMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RMM, x"7C01E2D8", "00001", x"D35F4092", FPU_FMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RNE, x"FC01E2D8", "00001", x"D35F4092", FPU_FNMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RTZ, x"FC01E2D7", "00001", x"D35F4092", FPU_FNMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RDN, x"FC01E2D8", "00001", x"D35F4092", FPU_FNMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RUP, x"FC01E2D7", "00001", x"D35F4092", FPU_FNMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RMM, x"FC01E2D8", "00001", x"D35F4092", FPU_FNMSUB, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RNE, x"FC01E2D8", "00001", x"D35F4092", FPU_FNMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RTZ, x"FC01E2D7", "00001", x"D35F4092", FPU_FNMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RDN, x"FC01E2D8", "00001", x"D35F4092", FPU_FNMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RUP, x"FC01E2D7", "00001", x"D35F4092", FPU_FNMADD, x"3A4166C9");
        check_signed_cvt(x"E814F03F", RM_RMM, x"FC01E2D8", "00001", x"D35F4092", FPU_FNMADD, x"3A4166C9");
        check_signed_cvt(x"4A564194", RM_RNE, x"FE32A3E6", "00001", x"C8653FE3", FPU_FMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RTZ, x"FE32A3E6", "00001", x"C8653FE3", FPU_FMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RDN, x"FE32A3E7", "00001", x"C8653FE3", FPU_FMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RUP, x"FE32A3E6", "00001", x"C8653FE3", FPU_FMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RMM, x"FE32A3E6", "00001", x"C8653FE3", FPU_FMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RNE, x"7E32A3E6", "00001", x"C8653FE3", FPU_FMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RTZ, x"7E32A3E5", "00001", x"C8653FE3", FPU_FMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RDN, x"7E32A3E5", "00001", x"C8653FE3", FPU_FMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RUP, x"7E32A3E6", "00001", x"C8653FE3", FPU_FMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RMM, x"7E32A3E6", "00001", x"C8653FE3", FPU_FMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RNE, x"FE32A3E6", "00001", x"C8653FE3", FPU_FNMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RTZ, x"FE32A3E5", "00001", x"C8653FE3", FPU_FNMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RDN, x"FE32A3E6", "00001", x"C8653FE3", FPU_FNMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RUP, x"FE32A3E5", "00001", x"C8653FE3", FPU_FNMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RMM, x"FE32A3E6", "00001", x"C8653FE3", FPU_FNMSUB, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RNE, x"7E32A3E6", "00001", x"C8653FE3", FPU_FNMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RTZ, x"7E32A3E6", "00001", x"C8653FE3", FPU_FNMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RDN, x"7E32A3E6", "00001", x"C8653FE3", FPU_FNMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RUP, x"7E32A3E7", "00001", x"C8653FE3", FPU_FNMADD, x"FE32A3E6");
        check_signed_cvt(x"4A564194", RM_RMM, x"7E32A3E6", "00001", x"C8653FE3", FPU_FNMADD, x"FE32A3E6");
        assert conversion_failures = 0 report "Fused arithmetic controls failed" severity failure;
        report "Fused arithmetic checks: " & integer'image(conversion_cases);
        report "[PASS] tb_talos_fpu verification successful.";
        std.env.stop;
    end process;

end architecture sim;
