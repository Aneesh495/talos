-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- SoC Interconnect: Memory Map Crossbar and Slave Route Demultiplexer
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_axi4_pkg.all;

entity talos_axi4_xbar is
    port (
        clk         : in  std_logic;
        rst_n       : in  std_logic;

        -- Ingress Master from CPU Core
        s_axi_m2s   : in  axi4_m2s_t;
        s_axi_s2m   : out axi4_s2m_t;

        -- Slave Port 0: Boot ROM (0x0000_1000)
        rom_m2s     : out axil_m2s_t;
        rom_s2m     : in  axil_s2m_t;

        -- Slave Port 1: Main SRAM Memory (0x8000_0000)
        ram_m2s     : out axi4_m2s_t;
        ram_s2m     : in  axi4_s2m_t;

        -- Slave Port 2: UART (0x1000_0000)
        uart_m2s    : out axil_m2s_t;
        uart_s2m    : in  axil_s2m_t;

        -- Slave Port 3: Timer (0x1100_0000)
        timer_m2s   : out axil_m2s_t;
        timer_s2m   : in  axil_s2m_t
    );
end entity talos_axi4_xbar;

architecture rtl of talos_axi4_xbar is
    type route_t is (NO_ROUTE, RAM_ROUTE, ROM_ROUTE, UART_ROUTE, TIMER_ROUTE);
    type read_state_t is (RD_IDLE, RD_RAM, RD_LITE_ISSUE, RD_LITE_RESPONSE, RD_ERROR);
    type write_state_t is (WR_IDLE, WR_RAM, WR_LITE_DATA, WR_LITE_ISSUE, WR_LITE_RESPONSE, WR_ERROR_DATA, WR_ERROR_RESPONSE);
    signal rd_state : read_state_t := RD_IDLE;
    signal wr_state : write_state_t := WR_IDLE;
    signal rd_route, wr_route : route_t := NO_ROUTE;
    signal rd_addr, wr_addr : std_logic_vector(31 downto 0) := (others=>'0');
    signal rd_id, wr_id : std_logic_vector(AXI4_ID_WIDTH-1 downto 0) := (others=>'0');
    signal rd_prot, wr_prot : std_logic_vector(2 downto 0) := (others=>'0');
    signal rd_left, wr_left : natural range 0 to 255 := 0;
    signal wr_word : std_logic_vector(31 downto 0) := (others=>'0');
    signal rd_error_resp, wr_error : std_logic_vector(1 downto 0) := AXI4_RESP_DECERR;
    signal lite_aw_done, lite_w_done : std_logic := '0';
    signal lite_r, lite_b : axil_s2m_t;
    signal ar_route, aw_route : route_t;

    function decode(addr : std_logic_vector(31 downto 0)) return route_t is
    begin
        if addr(31 downto 28)=x"8" then return RAM_ROUTE;
        elsif unsigned(addr)>=unsigned'(x"00001000") and unsigned(addr)<=unsigned'(x"0000103F") then return ROM_ROUTE;
        elsif addr(31 downto 4)=x"1000000" then return UART_ROUTE;
        elsif addr(31 downto 4)=x"1100000" then return TIMER_ROUTE;
        else return NO_ROUTE;
        end if;
    end function;

    function rom_read_ok(addr : std_logic_vector(31 downto 0); len : std_logic_vector(7 downto 0);
                         size : std_logic_vector(2 downto 0); burst : std_logic_vector(1 downto 0);
                         lock : std_logic) return boolean is
    begin
        return addr(1 downto 0)="00" and size="010" and burst=AXI4_BURST_INCR and lock='0'
           and to_integer(unsigned(addr(5 downto 0))) + 4*(to_integer(unsigned(len))+1)<=64;
    end function;

    function lite_ok(addr : std_logic_vector(31 downto 0); len : std_logic_vector(7 downto 0);
                     size : std_logic_vector(2 downto 0); burst : std_logic_vector(1 downto 0);
                     lock : std_logic) return boolean is
    begin
        return addr(1 downto 0)="00" and len=x"00" and size="010" and burst=AXI4_BURST_INCR and lock='0';
    end function;
begin
    ar_route <= decode(s_axi_m2s.araddr);
    aw_route <= decode(s_axi_m2s.awaddr);
    lite_r <= rom_s2m when rd_route=ROM_ROUTE else uart_s2m when rd_route=UART_ROUTE else timer_s2m;
    lite_b <= uart_s2m when wr_route=UART_ROUTE else timer_s2m;

    process(all)
        variable upstream : axi4_s2m_t;
        variable memory : axi4_m2s_t;
        variable rom, uart, timer, rd, wr : axil_m2s_t;
    begin
        upstream := AXI4_S2M_INIT;
        memory := AXI4_M2S_INIT;
        rom := AXIL_M2S_INIT; uart := AXIL_M2S_INIT; timer := AXIL_M2S_INIT;
        rd := AXIL_M2S_INIT; wr := AXIL_M2S_INIT;
        if rst_n='1' then
            case rd_state is
                when RD_IDLE =>
                    if ar_route=RAM_ROUTE then
                        memory.arid:=s_axi_m2s.arid; memory.araddr:=s_axi_m2s.araddr;
                        memory.arlen:=s_axi_m2s.arlen; memory.arsize:=s_axi_m2s.arsize;
                        memory.arburst:=s_axi_m2s.arburst; memory.arlock:=s_axi_m2s.arlock;
                        memory.arcache:=s_axi_m2s.arcache; memory.arprot:=s_axi_m2s.arprot;
                        memory.arqos:=s_axi_m2s.arqos; memory.arvalid:=s_axi_m2s.arvalid;
                        upstream.arready:=ram_s2m.arready;
                    else
                        upstream.arready:='1';
                    end if;
                when RD_RAM =>
                    memory.rready:=s_axi_m2s.rready;
                    upstream.rid:=ram_s2m.rid; upstream.rdata:=ram_s2m.rdata;
                    upstream.rresp:=ram_s2m.rresp; upstream.rlast:=ram_s2m.rlast;
                    upstream.rvalid:=ram_s2m.rvalid;
                when RD_LITE_ISSUE =>
                    rd.araddr:=rd_addr; rd.arprot:=rd_prot; rd.arvalid:='1';
                when RD_LITE_RESPONSE =>
                    rd.rready:=s_axi_m2s.rready;
                    upstream.rid:=rd_id; upstream.rdata:=lite_r.rdata;
                    upstream.rresp:=lite_r.rresp; upstream.rvalid:=lite_r.rvalid;
                    if rd_left=0 then upstream.rlast:='1'; end if;
                when RD_ERROR =>
                    upstream.rid:=rd_id; upstream.rresp:=rd_error_resp; upstream.rvalid:='1';
                    if rd_left=0 then upstream.rlast:='1'; end if;
            end case;
            case wr_state is
                when WR_IDLE =>
                    if aw_route=RAM_ROUTE then
                        memory.awid:=s_axi_m2s.awid; memory.awaddr:=s_axi_m2s.awaddr;
                        memory.awlen:=s_axi_m2s.awlen; memory.awsize:=s_axi_m2s.awsize;
                        memory.awburst:=s_axi_m2s.awburst; memory.awlock:=s_axi_m2s.awlock;
                        memory.awcache:=s_axi_m2s.awcache; memory.awprot:=s_axi_m2s.awprot;
                        memory.awqos:=s_axi_m2s.awqos; memory.awvalid:=s_axi_m2s.awvalid;
                        upstream.awready:=ram_s2m.awready;
                    else
                        upstream.awready:='1';
                    end if;
                when WR_RAM =>
                    memory.wdata:=s_axi_m2s.wdata; memory.wstrb:=s_axi_m2s.wstrb;
                    memory.wlast:=s_axi_m2s.wlast; memory.wvalid:=s_axi_m2s.wvalid;
                    memory.bready:=s_axi_m2s.bready;
                    upstream.wready:=ram_s2m.wready; upstream.bid:=ram_s2m.bid;
                    upstream.bresp:=ram_s2m.bresp; upstream.bvalid:=ram_s2m.bvalid;
                when WR_LITE_DATA | WR_ERROR_DATA =>
                    upstream.wready:='1';
                when WR_LITE_ISSUE =>
                    wr.awaddr:=wr_addr; wr.awprot:=wr_prot; wr.awvalid:=not lite_aw_done;
                    wr.wdata:=wr_word; wr.wstrb:="1111"; wr.wvalid:=not lite_w_done;
                when WR_LITE_RESPONSE =>
                    wr.bready:=s_axi_m2s.bready;
                    upstream.bid:=wr_id; upstream.bresp:=lite_b.bresp; upstream.bvalid:=lite_b.bvalid;
                when WR_ERROR_RESPONSE =>
                    upstream.bid:=wr_id; upstream.bresp:=wr_error; upstream.bvalid:='1';
            end case;
            if rd_route=ROM_ROUTE then
                rom.araddr:=rd.araddr; rom.arprot:=rd.arprot; rom.arvalid:=rd.arvalid; rom.rready:=rd.rready;
            elsif rd_route=UART_ROUTE then
                uart.araddr:=rd.araddr; uart.arprot:=rd.arprot; uart.arvalid:=rd.arvalid; uart.rready:=rd.rready;
            elsif rd_route=TIMER_ROUTE then
                timer.araddr:=rd.araddr; timer.arprot:=rd.arprot; timer.arvalid:=rd.arvalid; timer.rready:=rd.rready;
            end if;
            if wr_route=UART_ROUTE then
                uart.awaddr:=wr.awaddr; uart.awprot:=wr.awprot; uart.awvalid:=wr.awvalid;
                uart.wdata:=wr.wdata; uart.wstrb:=wr.wstrb; uart.wvalid:=wr.wvalid; uart.bready:=wr.bready;
            elsif wr_route=TIMER_ROUTE then
                timer.awaddr:=wr.awaddr; timer.awprot:=wr.awprot; timer.awvalid:=wr.awvalid;
                timer.wdata:=wr.wdata; timer.wstrb:=wr.wstrb; timer.wvalid:=wr.wvalid; timer.bready:=wr.bready;
            end if;
        end if;
        s_axi_s2m<=upstream; ram_m2s<=memory; rom_m2s<=rom; uart_m2s<=uart; timer_m2s<=timer;
    end process;

    process(clk,rst_n)
    begin
        if rst_n='0' then
            rd_state<=RD_IDLE; rd_route<=NO_ROUTE; rd_addr<=(others=>'0');
            rd_id<=(others=>'0'); rd_left<=0; rd_prot<=(others=>'0'); rd_error_resp<=AXI4_RESP_DECERR;
            wr_state<=WR_IDLE; wr_route<=NO_ROUTE; wr_addr<=(others=>'0');
            wr_id<=(others=>'0'); wr_left<=0; wr_prot<=(others=>'0'); wr_word<=(others=>'0');
            wr_error<=AXI4_RESP_DECERR; lite_aw_done<='0'; lite_w_done<='0';
        elsif rising_edge(clk) then
            case rd_state is
                when RD_IDLE =>
                    if s_axi_m2s.arvalid='1' and s_axi_s2m.arready='1' then
                        rd_route<=ar_route; rd_addr<=s_axi_m2s.araddr; rd_prot<=s_axi_m2s.arprot;
                        rd_id<=s_axi_m2s.arid; rd_left<=to_integer(unsigned(s_axi_m2s.arlen));
                        case ar_route is
                            when RAM_ROUTE => rd_state<=RD_RAM;
                            when ROM_ROUTE =>
                                if rom_read_ok(s_axi_m2s.araddr,s_axi_m2s.arlen,s_axi_m2s.arsize,s_axi_m2s.arburst,s_axi_m2s.arlock) then
                                    rd_state<=RD_LITE_ISSUE;
                                else rd_state<=RD_ERROR; rd_error_resp<=AXI4_RESP_SLVERR; end if;
                            when UART_ROUTE | TIMER_ROUTE =>
                                if lite_ok(s_axi_m2s.araddr,s_axi_m2s.arlen,s_axi_m2s.arsize,s_axi_m2s.arburst,s_axi_m2s.arlock) then
                                    rd_state<=RD_LITE_ISSUE;
                                else rd_state<=RD_ERROR; rd_error_resp<=AXI4_RESP_SLVERR; end if;
                            when NO_ROUTE => rd_state<=RD_ERROR; rd_error_resp<=AXI4_RESP_DECERR;
                        end case;
                    end if;
                when RD_RAM =>
                    if ram_s2m.rvalid='1' and s_axi_m2s.rready='1' and ram_s2m.rlast='1' then rd_state<=RD_IDLE; end if;
                when RD_LITE_ISSUE =>
                    if lite_r.arready='1' then rd_state<=RD_LITE_RESPONSE; end if;
                when RD_LITE_RESPONSE =>
                    if lite_r.rvalid='1' and s_axi_m2s.rready='1' then
                        if rd_left=0 then rd_state<=RD_IDLE;
                        else rd_left<=rd_left-1; rd_addr<=std_logic_vector(unsigned(rd_addr)+4); rd_state<=RD_LITE_ISSUE;
                        end if;
                    end if;
                when RD_ERROR =>
                    if s_axi_m2s.rready='1' then
                        if rd_left=0 then rd_state<=RD_IDLE; else rd_left<=rd_left-1; end if;
                    end if;
            end case;
            case wr_state is
                when WR_IDLE =>
                    if s_axi_m2s.awvalid='1' and s_axi_s2m.awready='1' then
                        wr_route<=aw_route; wr_addr<=s_axi_m2s.awaddr; wr_prot<=s_axi_m2s.awprot;
                        wr_id<=s_axi_m2s.awid; wr_left<=to_integer(unsigned(s_axi_m2s.awlen));
                        case aw_route is
                            when RAM_ROUTE => wr_state<=WR_RAM;
                            when UART_ROUTE | TIMER_ROUTE =>
                                if lite_ok(s_axi_m2s.awaddr,s_axi_m2s.awlen,s_axi_m2s.awsize,s_axi_m2s.awburst,s_axi_m2s.awlock) then
                                    wr_state<=WR_LITE_DATA;
                                else wr_state<=WR_ERROR_DATA; wr_error<=AXI4_RESP_SLVERR; end if;
                            when others => wr_state<=WR_ERROR_DATA; wr_error<=AXI4_RESP_DECERR;
                        end case;
                    end if;
                when WR_RAM =>
                    if ram_s2m.bvalid='1' and s_axi_m2s.bready='1' then wr_state<=WR_IDLE; end if;
                when WR_LITE_DATA =>
                    if s_axi_m2s.wvalid='1' then
                        if s_axi_m2s.wlast='1' and s_axi_m2s.wstrb="1111" then
                            wr_word<=s_axi_m2s.wdata; lite_aw_done<='0'; lite_w_done<='0'; wr_state<=WR_LITE_ISSUE;
                        else wr_state<=WR_ERROR_RESPONSE; wr_error<=AXI4_RESP_SLVERR; end if;
                    end if;
                when WR_LITE_ISSUE =>
                    if lite_b.awready='1' then lite_aw_done<='1'; end if;
                    if lite_b.wready='1' then lite_w_done<='1'; end if;
                    if (lite_aw_done='1' or lite_b.awready='1') and (lite_w_done='1' or lite_b.wready='1') then
                        wr_state<=WR_LITE_RESPONSE;
                    end if;
                when WR_LITE_RESPONSE =>
                    if lite_b.bvalid='1' and s_axi_m2s.bready='1' then wr_state<=WR_IDLE; end if;
                when WR_ERROR_DATA =>
                    if s_axi_m2s.wvalid='1' then
                        if wr_left=0 or s_axi_m2s.wlast='1' then wr_state<=WR_ERROR_RESPONSE;
                        else wr_left<=wr_left-1; end if;
                    end if;
                when WR_ERROR_RESPONSE =>
                    if s_axi_m2s.bready='1' then wr_state<=WR_IDLE; end if;
            end case;
        end if;
    end process;
end architecture rtl;
