-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Commit: Machine-mode Control and Status Register (CSR) Bank
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_rv32_pkg.all;

entity talos_csr is
    generic (ENABLE_FP_STATE : boolean := false);
    port (
        clk         : in  std_logic;
        rst_n       : in  std_logic;
        retire0     : in  std_logic := '0';
        retire1     : in  std_logic := '0';
        retire_fp0  : in  std_logic := '0';
        retire_fp1  : in  std_logic := '0';
        retire_flags0 : in std_logic_vector(4 downto 0) := (others => '0');
        retire_flags1 : in std_logic_vector(4 downto 0) := (others => '0');

        -- Instruction Access from Execution / Commit
        csr_en      : in  std_logic;
        csr_addr    : in  std_logic_vector(11 downto 0);
        csr_wdata   : in  std_logic_vector(XLEN-1 downto 0);
        csr_op      : in  std_logic_vector(1 downto 0); -- 01: Write, 10: Set, 11: Clear
        csr_rdata   : out std_logic_vector(XLEN-1 downto 0);
        fp_active   : out std_logic := '0';
        fp_frm      : out std_logic_vector(2 downto 0) := (others=>'0');

        -- Hardware Trap Notification
        trap_in_val : in  std_logic;
        trap_in_pc  : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        trap_in_cau : in  std_logic_vector(4 downto 0);
        trap_in_interrupt : in std_logic := '0';
        trap_in_tval: in  std_logic_vector(XLEN-1 downto 0);

        -- Trap Return (MRET)
        mret_val    : in  std_logic;
        mret_pc     : out std_logic_vector(ADDR_WIDTH-1 downto 0);

        -- External Interrupt Inputs
        ext_int     : in  std_logic;
        timer_int   : in  std_logic;
        sw_int      : in  std_logic;

        -- Hardware Outputs to Core
        trap_vector : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        int_pending : out std_logic;
        ext_pending : out std_logic;
        timer_pending : out std_logic;
        sw_pending : out std_logic
    );
end entity talos_csr;

architecture rtl of talos_csr is

    -- Canonical RISC-V Privileged Registers
    signal mstatus_reg  : std_logic_vector(31 downto 0) := x"00001800"; -- MPP = 3 (M-Mode)
    -- Fixed architectural capability: RV32, integer and multiply/divide.
    -- Floating-point execution units are not an architectural F register bank.
    constant MISA_VALUE : std_logic_vector(31 downto 0) := x"40001100";
    signal mie_reg      : std_logic_vector(31 downto 0) := (others => '0');
    signal mtvec_reg    : std_logic_vector(31 downto 0) := x"00001004";
    signal mscratch_reg : std_logic_vector(31 downto 0) := (others => '0');
    signal mepc_reg     : std_logic_vector(31 downto 0) := (others => '0');
    signal mcause_reg   : std_logic_vector(31 downto 0) := (others => '0');
    signal mtval_reg    : std_logic_vector(31 downto 0) := (others => '0');
    signal mip_reg      : std_logic_vector(31 downto 0) := (others => '0');

    -- 64-bit Hardware Counters
    signal mcycle_reg   : unsigned(63 downto 0) := (others => '0');
    signal minstret_reg : unsigned(63 downto 0) := (others => '0');
    -- CSR writes execute in isolation before their corresponding ROB retirement.
    signal minstret_write_pending : std_logic := '0';

    signal rdata_comb   : std_logic_vector(31 downto 0);
    signal fflags_reg   : std_logic_vector(4 downto 0) := (others=>'0');
    signal frm_reg      : std_logic_vector(2 downto 0) := (others=>'0');
    signal flags0, flags1, fflags_visible : std_logic_vector(4 downto 0);
    signal fp_retiring : std_logic;
    signal mstatus_view : std_logic_vector(31 downto 0);

begin

    trap_vector <= mtvec_reg;
    mret_pc     <= mepc_reg;

    -- Keep individual enabled sources distinct from raw pending lines.
    -- The aggregate only announces eligibility; priority uses qualified bits.
    ext_pending <= mstatus_reg(3) and mie_reg(11) and ext_int;
    timer_pending <= mstatus_reg(3) and mie_reg(7) and timer_int;
    sw_pending <= mstatus_reg(3) and mie_reg(3) and sw_int;
    int_pending <= ext_pending or timer_pending or sw_pending;

    fp_active <= '1' when ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" else '0';
    fp_frm <= frm_reg when ENABLE_FP_STATE else (others=>'0');

    -- Only successful retirement of an FP operation can accrue status.
    -- The experimental bank remains disabled by default; no F instruction
    -- or MISA capability is advertised by this generic.
    flags0 <= retire_flags0 when ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" and
                                retire0='1' and retire_fp0='1' else (others=>'0');
    flags1 <= retire_flags1 when ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" and
                                retire1='1' and retire_fp1='1' else (others=>'0');
    fflags_visible <= fflags_reg or flags0 or flags1;
    fp_retiring <= '1' when ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" and
                      ((retire0='1' and retire_fp0='1') or (retire1='1' and retire_fp1='1')) else '0';
    process(all)
        variable v : std_logic_vector(31 downto 0);
    begin
        v := mstatus_reg;
        if ENABLE_FP_STATE then
            if fp_retiring='1' then v(14 downto 13):="11"; end if;
            v(31) := bool_to_sl(v(14 downto 13)="11");
        else
            v(14 downto 13) := "00";
            v(31) := '0';
        end if;
        mstatus_view <= v;
    end process;

    -- Combinational CSR Read Multiplexer
    process(all)
    begin
        case csr_addr is
            when CSR_MSTATUS   => rdata_comb <= mstatus_view;
            when CSR_FFLAGS =>
                rdata_comb <= (others=>'0');
                if ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" then
                    rdata_comb(4 downto 0) <= fflags_visible;
                end if;
            when CSR_FRM =>
                rdata_comb <= (others=>'0');
                if ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" then
                    rdata_comb(2 downto 0) <= frm_reg;
                end if;
            when CSR_FCSR =>
                rdata_comb <= (others=>'0');
                if ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" then
                    rdata_comb(7 downto 0) <= frm_reg & fflags_visible;
                end if;
            when CSR_MISA      => rdata_comb <= MISA_VALUE;
            when CSR_MIE       => rdata_comb <= mie_reg;
            when CSR_MTVEC     => rdata_comb <= mtvec_reg;
            when CSR_MSCRATCH  => rdata_comb <= mscratch_reg;
            when CSR_MEPC      => rdata_comb <= mepc_reg;
            when CSR_MCAUSE    => rdata_comb <= mcause_reg;
            when CSR_MTVAL     => rdata_comb <= mtval_reg;
            when CSR_MIP       => rdata_comb <= mip_reg;
            when CSR_MCYCLE | CSR_CYCLE =>
                rdata_comb <= std_logic_vector(mcycle_reg(31 downto 0));
            when CSR_MCYCLEH =>
                rdata_comb <= std_logic_vector(mcycle_reg(63 downto 32));
            when CSR_MINSTRET | CSR_INSTRET =>
                rdata_comb <= std_logic_vector(minstret_reg(31 downto 0));
            when CSR_MINSTRETH =>
                rdata_comb <= std_logic_vector(minstret_reg(63 downto 32));
            when CSR_MVENDORID =>
                rdata_comb <= x"00000000";
            when CSR_MARCHID =>
                rdata_comb <= x"00000000";
            when CSR_MIMPID =>
                rdata_comb <= x"00000001";
            when CSR_MHARTID =>
                rdata_comb <= x"00000000";
            when others =>
                rdata_comb <= (others => '0');
        end case;
    end process;

    csr_rdata <= rdata_comb;

    -- CSR Synchronous State Machine
    process(clk, rst_n)
        variable new_val : std_logic_vector(31 downto 0);
    begin
        if rst_n = '0' then
            mstatus_reg  <= x"00001800";
            mie_reg      <= (others => '0');
            mtvec_reg    <= x"00001004";
            mscratch_reg <= (others => '0');
            mepc_reg     <= (others => '0');
            mcause_reg   <= (others => '0');
            mtval_reg    <= (others => '0');
            mip_reg      <= (others => '0');
            mcycle_reg   <= (others => '0');
            minstret_reg <= (others => '0');
            minstret_write_pending <= '0';
            fflags_reg <= (others=>'0');
            frm_reg <= (others=>'0');
        elsif rising_edge(clk) then
            mcycle_reg <= mcycle_reg + 1;
            -- Retiring instructions precede an isolated software CSR write.
            -- Read data reflects their accrued flags; explicit CSR writes
            -- override the addressed field, while unrelated bits stay sticky.
            if ENABLE_FP_STATE then
                fflags_reg <= fflags_visible;
                if fp_retiring='1' then mstatus_reg(14 downto 13) <= "11"; end if;
            end if;
            -- Only successful ROB retirement pulses contribute, including
            -- instructions with no architectural register destination.
            if minstret_write_pending = '1' and retire0 = '1' then
                -- The explicit counter write wins against the increment
                -- attributable to that instruction, not a later instruction.
                minstret_write_pending <= '0';
                if retire1 = '1' then
                    minstret_reg <= minstret_reg + 1;
                end if;
            elsif retire0 = '1' and retire1 = '1' then
                minstret_reg <= minstret_reg + 2;
            elsif retire0 = '1' or retire1 = '1' then
                minstret_reg <= minstret_reg + 1;
            end if;

            -- Update interrupt pending bits
            mip_reg(11) <= ext_int;
            mip_reg(7)  <= timer_int;
            mip_reg(3)  <= sw_int;

            -- Handle Hardware Trap Entry
            if trap_in_val = '1' then
                mepc_reg       <= trap_in_pc;
                mcause_reg     <= trap_in_interrupt & (30 downto 5 => '0') & trap_in_cau;
                mtval_reg      <= trap_in_tval;
                minstret_write_pending <= '0';
                mstatus_reg(7) <= mstatus_reg(3); -- MPIE <= MIE
                mstatus_reg(3) <= '0';            -- MIE <= 0

            -- Handle MRET Return
            elsif mret_val = '1' then
                mstatus_reg(3) <= mstatus_reg(7); -- MIE <= MPIE
                mstatus_reg(7) <= '1';            -- MPIE <= 1

            -- Handle Normal Software CSR Updates
            elsif csr_en = '1' then
                case csr_op is
                    when "01" => new_val := csr_wdata;                  -- CSRRW
                    when "10" => new_val := rdata_comb or csr_wdata;   -- CSRRS
                    when "11" => new_val := rdata_comb and not csr_wdata;-- CSRRC
                    when others => new_val := rdata_comb;
                end case;

                case csr_addr is
                    when CSR_MSTATUS  =>
                        new_val(31) := '0';
                        if not ENABLE_FP_STATE then new_val(14 downto 13) := "00"; end if;
                        mstatus_reg <= new_val;
                    when CSR_FFLAGS =>
                        if ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" and csr_op/="00" then
                            fflags_reg <= new_val(4 downto 0);
                            mstatus_reg(14 downto 13) <= "11";
                        end if;
                    when CSR_FRM =>
                        if ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" and csr_op/="00" then
                            frm_reg <= new_val(2 downto 0);
                            mstatus_reg(14 downto 13) <= "11";
                        end if;
                    when CSR_FCSR =>
                        if ENABLE_FP_STATE and mstatus_reg(14 downto 13)/="00" and csr_op/="00" then
                            frm_reg <= new_val(7 downto 5);
                            fflags_reg <= new_val(4 downto 0);
                            mstatus_reg(14 downto 13) <= "11";
                        end if;
                    when CSR_MIE      => mie_reg      <= new_val;
                    when CSR_MTVEC    => mtvec_reg    <= new_val;
                    when CSR_MSCRATCH => mscratch_reg <= new_val;
                    when CSR_MEPC     => mepc_reg     <= new_val;
                    when CSR_MCAUSE   => mcause_reg   <= new_val;
                    when CSR_MTVAL    => mtval_reg    <= new_val;
                    -- Whole-register assignments preserve the unwritten half
                    -- and override the automatic increment on this edge.
                    when CSR_MCYCLE =>
                        mcycle_reg <= mcycle_reg(63 downto 32) & unsigned(new_val);
                    when CSR_MCYCLEH =>
                        mcycle_reg <= unsigned(new_val) & mcycle_reg(31 downto 0);
                    when CSR_MINSTRET =>
                        minstret_reg <= minstret_reg(63 downto 32) & unsigned(new_val);
                        minstret_write_pending <= '1';
                    when CSR_MINSTRETH =>
                        minstret_reg <= unsigned(new_val) & minstret_reg(31 downto 0);
                        minstret_write_pending <= '1';
                    when others => null;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
