-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Testbench: Radix-4 Multiplier and Non-Restoring Divider
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;

entity tb_talos_muldiv is
end entity tb_talos_muldiv;

architecture sim of tb_talos_muldiv is

    constant CLK_PERIOD : time := 10 ns;

    signal clk   : std_logic := '0';
    signal rst_n : std_logic := '0';
    signal flush : std_logic := '0';

    -- Multiplier signals
    signal mul_req_val     : std_logic := '0';
    signal mul_op          : muldiv_op_t := MD_MUL;
    signal mul_src1        : std_logic_vector(31 downto 0) := (others => '0');
    signal mul_src2        : std_logic_vector(31 downto 0) := (others => '0');
    signal mul_resp_val    : std_logic;
    signal mul_resp_res    : std_logic_vector(31 downto 0);

    -- Divider signals
    signal div_req_val     : std_logic := '0';
    signal div_op          : muldiv_op_t := MD_DIV;
    signal div_src1        : std_logic_vector(31 downto 0) := (others => '0');
    signal div_src2        : std_logic_vector(31 downto 0) := (others => '0');
    signal div_busy        : std_logic;
    signal div_resp_val    : std_logic;
    signal div_resp_res    : std_logic_vector(31 downto 0);
    signal simultaneous : std_logic := '0';
    signal probe_bus : cdb_bus_t;

begin

    clk <= not clk after CLK_PERIOD / 2;

    u_mult : entity work.talos_multiplier
        port map (
            clk         => clk,
            rst_n       => rst_n,
            flush       => flush,
            req_val     => mul_req_val,
            md_op       => mul_op,
            src1        => mul_src1,
            src2        => mul_src2,
            rob_idx_in  => (others => '0'),
            rd_phys_in  => (others => '0'),
            resp_val    => mul_resp_val,
            resp_res    => mul_resp_res,
            rob_idx_out => open,
            rd_phys_out => open
        );

    u_div : entity work.talos_divider
        port map (
            clk         => clk,
            rst_n       => rst_n,
            flush       => flush,
            req_val     => div_req_val,
            md_op       => div_op,
            src1        => div_src1,
            src2        => div_src2,
            rob_idx_in  => (others => '0'),
            rd_phys_in  => (others => '0'),
            busy        => div_busy,
            resp_val    => div_resp_val,
            resp_res    => div_resp_res,
            rob_idx_out => open,
            rd_phys_out => open
        );

    arbiter_probe : entity work.talos_cdb_arbiter
        port map (
            alu0_val => '0', alu0_tag => (others => '0'), alu0_rob_idx => (others => '0'), alu0_res => (others => '0'),
            alu0_exc => '0', alu0_exc_cause => (others => '0'),
            alu1_val => '0', alu1_tag => (others => '0'), alu1_rob_idx => (others => '0'), alu1_res => (others => '0'),
            mul_val => simultaneous, mul_tag => std_logic_vector(to_unsigned(32, PHYS_REG_BITS)),
            mul_rob_idx => std_logic_vector(to_unsigned(3, ROB_INDEX_BITS)), mul_res => x"00000023",
            div_val => simultaneous, div_tag => std_logic_vector(to_unsigned(33, PHYS_REG_BITS)),
            div_rob_idx => std_logic_vector(to_unsigned(4, ROB_INDEX_BITS)), div_res => x"00000002",
            mem_val => '0', mem_tag => (others => '0'), mem_rob_idx => (others => '0'), mem_res => (others => '0'),
            mem_exc => '0', mem_exc_cause => (others => '0'),
            fpu_val => simultaneous, fpu_tag => std_logic_vector(to_unsigned(75, PHYS_REG_BITS)),
            fpu_rob_idx => std_logic_vector(to_unsigned(7, ROB_INDEX_BITS)), fpu_res => x"3f800000", fpu_flags => "10101",
            cdb_out => probe_bus
        );

    process
        variable saw_mul, saw_div : boolean;
    begin
        report "[TEST] Starting tb_talos_muldiv verification...";

        rst_n <= '0';
        wait for 20 ns;
        rst_n <= '1';
        wait until rising_edge(clk);

        -- 1. Test Multiplier: 12 * 10 = 120
        mul_req_val <= '1';
        mul_op      <= MD_MUL;
        mul_src1    <= std_logic_vector(to_signed(12, 32));
        mul_src2    <= std_logic_vector(to_signed(10, 32));
        wait until rising_edge(clk);
        mul_req_val <= '0';

        -- Wait for 3-stage pipeline latency
        wait until mul_resp_val = '1';
        assert mul_resp_res = std_logic_vector(to_signed(120, 32))
            report "MUL 12*10 failed" severity failure;
        wait until rising_edge(clk);

        -- 2. Test Multiplier: -5 * 20 = -100
        mul_req_val <= '1';
        mul_op      <= MD_MUL;
        mul_src1    <= std_logic_vector(to_signed(-5, 32));
        mul_src2    <= std_logic_vector(to_signed(20, 32));
        wait until rising_edge(clk);
        mul_req_val <= '0';

        wait until mul_resp_val = '1';
        assert mul_resp_res = std_logic_vector(to_signed(-100, 32))
            report "MUL -5*20 failed" severity failure;
        wait until rising_edge(clk);

        -- 3. Test Divider: 100 / 10 = 10
        div_req_val <= '1';
        div_op      <= MD_DIV;
        div_src1    <= std_logic_vector(to_signed(100, 32));
        div_src2    <= std_logic_vector(to_signed(10, 32));
        wait until rising_edge(clk);
        div_req_val <= '0';

        wait until div_resp_val = '1';
        assert div_resp_res = std_logic_vector(to_signed(10, 32))
            report "DIV 100/10 failed" severity failure;
        wait until rising_edge(clk);

        -- 4. Test Remainder: 103 % 10 = 3
        div_req_val <= '1';
        div_op      <= MD_REM;
        div_src1    <= std_logic_vector(to_signed(103, 32));
        div_src2    <= std_logic_vector(to_signed(10, 32));
        wait until rising_edge(clk);
        div_req_val <= '0';

        wait until div_resp_val = '1';
        assert div_resp_res = std_logic_vector(to_signed(3, 32))
            report "REM 103%10 failed" severity failure;
        wait until rising_edge(clk);

        simultaneous <= '1';
        wait for 1 ns;
        saw_mul := false;
        saw_div := false;
        for channel in probe_bus'range loop
            if probe_bus(channel).valid = '1' then
                if unsigned(probe_bus(channel).phys_tag) = 32 then
                    saw_mul := probe_bus(channel).value = x"00000023" and unsigned(probe_bus(channel).rob_idx) = 3;
                elsif unsigned(probe_bus(channel).phys_tag) = 33 then
                    saw_div := probe_bus(channel).value = x"00000002" and unsigned(probe_bus(channel).rob_idx) = 4;
                end if;
            end if;
        end loop;
        assert saw_mul and saw_div report "Simultaneous multiply/divide completions lost a result" severity failure;
        assert probe_bus(4).valid='1' and unsigned(probe_bus(4).phys_tag)=75 and
               unsigned(probe_bus(4).rob_idx)=7 and probe_bus(4).value=x"3f800000" and probe_bus(4).fp_flags="10101"
            report "FPU flags did not travel with result identity" severity failure;
        for c in probe_bus'range loop
            if c/=4 then assert probe_bus(c).fp_flags="00000" report "FP flags leaked onto another CDB channel" severity failure; end if;
        end loop;
        report "[PASS] tb_talos_muldiv verification successful.";
        std.env.stop;
    end process;

end architecture sim;
