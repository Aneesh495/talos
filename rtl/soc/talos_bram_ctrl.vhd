-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- SoC Peripherals: AXI4-to-SRAM Block RAM Controller
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity talos_bram_ctrl is
    generic (
        ADDR_WIDTH : integer := 14 -- 16KB default on-chip BRAM (16384 bytes = 4096 words)
    );
    port (
        clk       : in  std_logic;
        rst_n     : in  std_logic;

        -- AXI4 Slave Interface
        s_axi_m2s : in  axi4_m2s_t;
        s_axi_s2m : out axi4_s2m_t
    );
end entity talos_bram_ctrl;

architecture rtl of talos_bram_ctrl is
    type state_t is (IDLE, WRITE_DATA, WRITE_RESPONSE, READ_ISSUE, READ_CAPTURE, READ_RESPONSE);
    signal state : state_t := IDLE;
    signal address : unsigned(31 downto 0) := (others => '0');
    signal remaining : natural range 0 to 255 := 0;
    signal owner_id : std_logic_vector(AXI4_ID_WIDTH-1 downto 0) := (others => '0');
    signal response : std_logic_vector(1 downto 0) := AXI4_RESP_OKAY;
    signal read_word : std_logic_vector(31 downto 0) := (others => '0');
    signal ram_en : std_logic;
    signal ram_we : std_logic_vector(3 downto 0);
    signal ram_addr : std_logic_vector(ADDR_WIDTH-3 downto 0);
    signal ram_do : std_logic_vector(31 downto 0);

    -- The mapped on-chip memory starts at 0x80000000. Only aligned,
    -- incrementing 32-bit bursts inside both the window and one 4 KiB
    -- AXI boundary are supported; check the inclusive final byte.
    function supported(addr : std_logic_vector(31 downto 0);
                       len : std_logic_vector(7 downto 0);
                       size : std_logic_vector(2 downto 0);
                       burst : std_logic_vector(1 downto 0);
                       lock : std_logic) return boolean is
        constant base : unsigned(32 downto 0) := '0' & x"80000000";
        variable first_byte, last_byte, limit : unsigned(32 downto 0);
    begin
        first_byte := resize(unsigned(addr),33);
        last_byte := first_byte + to_unsigned(4 * (to_integer(unsigned(len)) + 1) - 1,33);
        limit := base + shift_left(to_unsigned(1,33), ADDR_WIDTH);
        return size="010" and burst=AXI4_BURST_INCR and lock='0' and addr(1 downto 0)="00"
            and first_byte>=base and last_byte<limit
            and first_byte(32 downto 12)=last_byte(32 downto 12);
    end function;
begin
    assert ADDR_WIDTH>=3 and ADDR_WIDTH<=28 report "Invalid BRAM address width" severity failure;

    u_ram : entity work.talos_ram_sp
        generic map (DATA_WIDTH=>32, ADDR_WIDTH=>ADDR_WIDTH-2, BYTE_SIZE=>8)
        port map (clk=>clk, en=>ram_en, we=>ram_we, addr=>ram_addr,
                  di=>s_axi_m2s.wdata, do=>ram_do);

    ram_addr <= std_logic_vector(address(ADDR_WIDTH-1 downto 2));

    -- One synchronous RAM port, one transaction owner. AW has priority
    -- when both address channels are offered. W can arrive earlier and
    -- must be held by the master until the accepted AW creates an owner.
    process(all)
        variable out_bus : axi4_s2m_t;
    begin
        out_bus := AXI4_S2M_INIT;
        ram_en <= '0';
        ram_we <= "0000";
        if rst_n='1' then
            case state is
                when IDLE =>
                    out_bus.awready := '1';
                    if s_axi_m2s.awvalid='0' then out_bus.arready := '1'; end if;
                when WRITE_DATA =>
                    out_bus.wready := '1';
                    if s_axi_m2s.wvalid='1' and response=AXI4_RESP_OKAY
                        and ((remaining=0 and s_axi_m2s.wlast='1')
                            or (remaining/=0 and s_axi_m2s.wlast='0')) then
                        ram_en <= '1';
                        ram_we <= s_axi_m2s.wstrb;
                    end if;
                when WRITE_RESPONSE =>
                    out_bus.bvalid := '1';
                    out_bus.bid := owner_id;
                    out_bus.bresp := response;
                when READ_ISSUE =>
                    if response=AXI4_RESP_OKAY then ram_en <= '1'; end if;
                when READ_CAPTURE =>
                    null;
                when READ_RESPONSE =>
                    out_bus.rvalid := '1';
                    out_bus.rid := owner_id;
                    out_bus.rdata := read_word;
                    out_bus.rresp := response;
                    if remaining=0 then out_bus.rlast := '1'; end if;
            end case;
        end if;
        s_axi_s2m <= out_bus;
    end process;

    process(clk, rst_n)
    begin
        if rst_n='0' then
            state <= IDLE;
            address <= (others=>'0');
            remaining <= 0;
            owner_id <= (others=>'0');
            response <= AXI4_RESP_OKAY;
            read_word <= (others=>'0');
        elsif rising_edge(clk) then
            case state is
                when IDLE =>
                    if s_axi_m2s.awvalid='1' then
                        address <= unsigned(s_axi_m2s.awaddr);
                        remaining <= to_integer(unsigned(s_axi_m2s.awlen));
                        owner_id <= s_axi_m2s.awid;
                        if supported(s_axi_m2s.awaddr,s_axi_m2s.awlen,s_axi_m2s.awsize,
                                     s_axi_m2s.awburst,s_axi_m2s.awlock) then
                            response <= AXI4_RESP_OKAY;
                        else
                            response <= AXI4_RESP_SLVERR;
                        end if;
                        state <= WRITE_DATA;
                    elsif s_axi_m2s.arvalid='1' then
                        address <= unsigned(s_axi_m2s.araddr);
                        remaining <= to_integer(unsigned(s_axi_m2s.arlen));
                        owner_id <= s_axi_m2s.arid;
                        if supported(s_axi_m2s.araddr,s_axi_m2s.arlen,s_axi_m2s.arsize,
                                     s_axi_m2s.arburst,s_axi_m2s.arlock) then
                            response <= AXI4_RESP_OKAY;
                        else
                            response <= AXI4_RESP_SLVERR;
                        end if;
                        state <= READ_ISSUE;
                    end if;
                when WRITE_DATA =>
                    if s_axi_m2s.wvalid='1' then
                        if (remaining=0 and s_axi_m2s.wlast/='1')
                            or (remaining/=0 and s_axi_m2s.wlast/='0') then
                            response <= AXI4_RESP_SLVERR;
                            state <= WRITE_RESPONSE;
                        elsif remaining=0 then
                            state <= WRITE_RESPONSE;
                        else
                            address <= address + 4;
                            remaining <= remaining - 1;
                        end if;
                    end if;
                when WRITE_RESPONSE =>
                    if s_axi_m2s.bready='1' then state <= IDLE; end if;
                when READ_ISSUE =>
                    state <= READ_CAPTURE;
                when READ_CAPTURE =>
                    if response=AXI4_RESP_OKAY then read_word <= ram_do;
                    else read_word <= (others=>'0'); end if;
                    state <= READ_RESPONSE;
                when READ_RESPONSE =>
                    if s_axi_m2s.rready='1' then
                        if remaining=0 then state <= IDLE;
                        else
                            address <= address + 4;
                            remaining <= remaining - 1;
                            state <= READ_ISSUE;
                        end if;
                    end if;
            end case;
        end if;
    end process;
end architecture rtl;
