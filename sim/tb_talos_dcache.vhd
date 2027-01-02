-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Testbench: 4-Way 8KB Non-Blocking L1 Data Cache and MSHR Interface
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

library work;
use work.talos_pkg.all;

entity tb_talos_dcache is
end entity tb_talos_dcache;

architecture sim of tb_talos_dcache is

    constant CLK_PERIOD : time := 10 ns;

    signal clk              : std_logic := '0';
    signal rst_n            : std_logic := '0';
    signal flush            : std_logic := '0';

    signal load_req_val     : std_logic := '0';
    signal load_addr        : std_logic_vector(31 downto 0) := (others => '0');
    signal load_hit_val     : std_logic;
    signal load_hit_data    : std_logic_vector(31 downto 0);
    signal load_op          : mem_op_t := MEM_LW;
    signal load_miss_val    : std_logic;
    signal load_miss_addr   : std_logic_vector(31 downto 0);

    signal store_commit_val : std_logic := '0';
    signal store_commit_dat : std_logic_vector(31 downto 0) := (others => '0');

    signal refill_wr_val    : std_logic := '0';
    signal refill_wr_addr   : std_logic_vector(31 downto 0) := (others => '0');
    signal refill_wr_data   : std_logic_vector(255 downto 0) := (others => '0');
    signal refill_ready, evict_valid : std_logic;
    signal evict_ready : std_logic := '1';
    signal evict_address : std_logic_vector(31 downto 0);
    signal evict_data : std_logic_vector(255 downto 0);

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.talos_dcache
        generic map (
            SETS        => 64,
            WAYS        => 4,
            INDEX_BITS  => 6,
            OFFSET_BITS => 5,
            TAG_BITS    => 21
        )
        port map (
            clk              => clk,
            rst_n            => rst_n,
            flush            => flush,
            load_req_val     => load_req_val,
            load_addr        => load_addr,
            load_rob_idx     => "00001",
            load_rd_phys     => "0100000",
            load_op          => load_op,
            load_hit_val     => load_hit_val,
            load_hit_data    => load_hit_data,
            load_hit_rob_idx => open,
            load_hit_rd_phys => open,
            load_miss_val    => load_miss_val,
            load_miss_addr   => load_miss_addr,
            load_miss_rob    => open,
            load_miss_tag    => open,
            load_miss_op     => open,
            store_commit_val => store_commit_val,
            store_commit_adr => x"80001000",
            store_commit_dat => store_commit_dat,
            store_commit_msk => "1111",
            refill_wr_val    => refill_wr_val,
            refill_wr_addr   => refill_wr_addr,
            refill_wr_data   => refill_wr_data,
            refill_wr_ready  => refill_ready,
            evict_wr_val     => evict_valid,
            evict_wr_addr    => evict_address,
            evict_wr_data    => evict_data,
            evict_wr_ready   => evict_ready
        );

    process
    begin
        report "[TEST] Starting tb_talos_dcache verification...";

        rst_n <= '0';
        wait for 20 ns;
        rst_n <= '1';
        wait until rising_edge(clk);

        -- 1. Refill a cache line at 0x80001000 with known data
        refill_wr_val           <= '1';
        refill_wr_addr          <= x"80001000";
        refill_wr_data(31 downto 0) <= x"12345678"; -- Word at offset 0
        wait until rising_edge(clk);
        refill_wr_val <= '0';
        wait until rising_edge(clk);

        -- 2. Query the cached address: should be an immediate cache hit!
        load_req_val <= '1';
        load_addr    <= x"80001000";
        wait for 1 ns;
        assert load_hit_val = '1' report "Expected cache hit on 0x80001000" severity failure;
        assert load_hit_data = x"12345678" report "Hit data mismatch" severity failure;
        wait until rising_edge(clk);
        load_req_val <= '0';
        wait until rising_edge(clk);

        -- Each byte lane and both naturally aligned halfword lanes.
        load_req_val <= '1';
        load_op <= MEM_LBU;
        for n in 0 to 3 loop
            load_addr <= std_logic_vector(unsigned'(x"80001000") + n);
            wait for 1 ns;
            case n is
                when 0 => assert load_hit_data = x"00000078" severity failure;
                when 1 => assert load_hit_data = x"00000056" severity failure;
                when 2 => assert load_hit_data = x"00000034" severity failure;
                when others => assert load_hit_data = x"00000012" severity failure;
            end case;
        end loop;
        load_op <= MEM_LH;
        load_addr <= x"80001002";
        wait for 1 ns;
        assert load_hit_data = x"00001234" report "Upper halfword must select upper lane" severity failure;
        load_req_val <= '0';
        load_op <= MEM_LW;
        wait until rising_edge(clk);

        -- 3. Query an un-cached address: should trigger a cache miss to MSHR!
        load_req_val <= '1';
        load_addr    <= x"80005000";
        wait for 1 ns;
        assert load_miss_val = '1' report "Expected cache miss on 0x80005000" severity failure;
        assert load_miss_addr = x"80005000" report "Miss address mismatch" severity failure;
        wait until rising_edge(clk);
        load_req_val <= '0';
        wait until rising_edge(clk);

        -- A pipeline redirect must not invalidate a retired dirty line.
        store_commit_val <= '1';
        store_commit_dat <= x"CAFEBABE";
        wait until rising_edge(clk);
        store_commit_val <= '0';
        flush <= '1';
        wait until rising_edge(clk);
        flush <= '0';
        load_req_val <= '1';
        load_addr <= x"80001000";
        wait for 1 ns;
        assert load_hit_val = '1' and load_hit_data = x"CAFEBABE"
            report "Pipeline flush lost a committed dirty cache line" severity failure;

        -- Also retain a committed write arriving on the flush edge itself.
        load_req_val <= '0';
        store_commit_val <= '1';
        store_commit_dat <= x"DEADBEEF";
        flush <= '1';
        wait until rising_edge(clk);
        store_commit_val <= '0';
        flush <= '0';
        load_req_val <= '1';
        wait for 1 ns;
        assert load_hit_val = '1' and load_hit_data = x"DEADBEEF"
            report "Concurrent redirect suppressed an older retired cache write" severity failure;

        -- Four colliding addresses must occupy all four ways before a
        -- fifth line is allowed to evict the oldest resident.
        load_req_val <= '0';
        for n in 1 to 3 loop
            refill_wr_addr <= std_logic_vector(unsigned'(x"80001000") + n*16#800#);
            refill_wr_data(31 downto 0) <= std_logic_vector(to_unsigned(n,32));
            refill_wr_val <= '1'; wait until rising_edge(clk);
            refill_wr_val <= '0'; wait until rising_edge(clk);
        end loop;
        load_req_val <= '1';
        for n in 0 to 3 loop
            load_addr <= std_logic_vector(unsigned'(x"80001000") + n*16#800#);
            wait for 1 ns;
            assert load_hit_val = '1' report "Four congruent lines did not occupy four distinct ways" severity failure;
            if n=0 then
                assert load_hit_data=x"DEADBEEF" report "Premature dirty victim replacement" severity failure;
            else
                assert load_hit_data=std_logic_vector(to_unsigned(n,32)) severity failure;
            end if;
        end loop;
        load_req_val <= '0';
        -- A simultaneous retired store must be included in the copied line.
        evict_ready <= '0';
        refill_wr_addr <= x"80003000"; refill_wr_data(31 downto 0) <= x"00000004";
        refill_wr_val <= '1'; store_commit_val <= '1'; store_commit_dat <= x"B16B00B5";
        wait until rising_edge(clk); wait for 1 ns;
        refill_wr_val <= '0'; store_commit_val <= '0';
        assert evict_valid='1' and evict_address=x"80001000" and evict_data(31 downto 0)=x"B16B00B5"
            report "Copied dirty victim missed simultaneous retired store" severity failure;
        assert refill_ready='0' report "Busy victim buffer advertised refill acceptance" severity failure;

        -- Hold the next refill while the old dirty line is not accepted.
        refill_wr_val <= '1'; refill_wr_addr <= x"80003800"; refill_wr_data(31 downto 0) <= x"00000005";
        flush <= '1'; wait until rising_edge(clk); wait for 1 ns; flush <= '0';
        wait until rising_edge(clk); wait for 1 ns;
        assert evict_valid='1' and evict_data(31 downto 0)=x"B16B00B5" and refill_ready='0'
            report "Stalled dirty victim lost ownership across flush or refill" severity failure;
        load_req_val <= '1'; load_addr <= x"80003800"; wait for 1 ns;
        assert load_hit_val='0' report "Unaccepted refill became resident" severity failure;
        evict_ready <= '1'; wait until rising_edge(clk); wait for 1 ns;
        refill_wr_val <= '0';
        assert load_hit_val='1' and load_hit_data=x"00000005"
            report "Held refill not installed upon victim acceptance" severity failure;
        report "[PASS] tb_talos_dcache verification successful.";
        std.env.stop;
    end process;

end architecture sim;
