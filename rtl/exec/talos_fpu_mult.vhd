-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Execution: IEEE-754 Single-Precision Floating-Point Multiplier
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_fpu_pkg.all;

entity talos_fpu_mult is
    port (
        clk        : in  std_logic;
        rst_n      : in  std_logic;
        req_val    : in  std_logic;
        src1       : in  std_logic_vector(31 downto 0);
        src2       : in  std_logic_vector(31 downto 0);
        rm         : in  std_logic_vector(2 downto 0);
        res_val    : out std_logic;
        res_data   : out std_logic_vector(31 downto 0);
        res_flags  : out std_logic_vector(4 downto 0)
    );
end entity talos_fpu_mult;

architecture rtl of talos_fpu_mult is

    signal s_valid : std_logic := '0';
    signal s_res   : std_logic_vector(31 downto 0) := (others => '0');
    signal s_flags : std_logic_vector(4 downto 0) := (others => '0');

begin

    -- A finite nonzero binary32 operand is M * 2**(E-23):
    -- M is the integer significand, with no hidden bit for a subnormal.
    -- The 48-bit product is exact. Round it once, at either the normal
    -- significand precision or the subnormal quantum (2**-149).
    process(clk, rst_n)
        variable res_sign : std_logic;
        variable exp1, exp2 : integer range -126 to 127;
        variable scale : integer range -298 to 208;
        variable lead : integer range 0 to 47;
        variable exponent : integer range -298 to 256;
        variable shift_count : integer range -23 to 149;
        variable man1, man2 : unsigned(23 downto 0);
        variable product : unsigned(47 downto 0);
        variable retained : unsigned(24 downto 0);
        variable guard_bit, sticky, inexact, increment, to_inf : boolean;
        variable flags : std_logic_vector(4 downto 0);
    begin
        if rst_n = '0' then
            s_valid <= '0';
            s_res   <= (others => '0');
            s_flags <= (others => '0');
        elsif rising_edge(clk) then
            s_valid <= req_val;
            flags := (others => '0');

            if req_val = '1' then
                res_sign := src1(31) xor src2(31);
                if rm /= RM_RNE and rm /= RM_RTZ and rm /= RM_RDN and
                   rm /= RM_RUP and rm /= RM_RMM then
                    -- Dynamic/reserved encodings need architectural resolution.
                    s_res <= FP32_CANONICAL_QNAN;
                    flags(FP_FLAG_NV_BIT) := '1';
                elsif fp_is_nan(src1) or fp_is_nan(src2) then
                    s_res <= FP32_CANONICAL_QNAN;
                    if fp_is_snan(src1) or fp_is_snan(src2) then
                        flags(FP_FLAG_NV_BIT) := '1';
                    end if;
                elsif (fp_is_zero(src1) and fp_is_inf(src2)) or
                      (fp_is_inf(src1) and fp_is_zero(src2)) then
                    s_res <= FP32_CANONICAL_QNAN;
                    flags(FP_FLAG_NV_BIT) := '1';
                elsif fp_is_inf(src1) or fp_is_inf(src2) then
                    s_res <= res_sign & x"FF" & (22 downto 0 => '0');
                elsif fp_is_zero(src1) or fp_is_zero(src2) then
                    s_res <= res_sign & (30 downto 0 => '0');
                else
                    if src1(30 downto 23) = x"00" then
                        exp1 := -126;
                        man1 := unsigned('0' & src1(22 downto 0));
                    else
                        exp1 := to_integer(unsigned(src1(30 downto 23))) - 127;
                        man1 := unsigned('1' & src1(22 downto 0));
                    end if;
                    if src2(30 downto 23) = x"00" then
                        exp2 := -126;
                        man2 := unsigned('0' & src2(22 downto 0));
                    else
                        exp2 := to_integer(unsigned(src2(30 downto 23))) - 127;
                        man2 := unsigned('1' & src2(22 downto 0));
                    end if;

                    product := man1 * man2;
                    scale := exp1 + exp2 - 46;
                    lead := 0;
                    for bit_idx in 47 downto 0 loop
                        if product(bit_idx) = '1' then
                            lead := bit_idx;
                            exit;
                        end if;
                    end loop;
                    exponent := scale + lead;

                    if exponent >= -126 then
                        shift_count := lead - 23;
                    else
                        shift_count := -149 - scale;
                    end if;

                    retained := (others => '0');
                    guard_bit := false;
                    sticky := false;
                    if shift_count <= 0 then
                        retained := resize(shift_left(product, -shift_count), retained'length);
                    elsif shift_count > 48 then
                        sticky := product /= 0;
                    else
                        retained := resize(shift_right(product, shift_count), retained'length);
                        guard_bit := product(shift_count - 1) = '1';
                        for bit_idx in 0 to 47 loop
                            if bit_idx < shift_count - 1 and product(bit_idx) = '1' then
                                sticky := true;
                            end if;
                        end loop;
                    end if;
                    inexact := guard_bit or sticky;
                    increment := false;
                    case rm is
                        when RM_RNE =>
                            increment := guard_bit and (sticky or retained(0) = '1');
                        when RM_RMM =>
                            increment := guard_bit;
                        when RM_RDN =>
                            increment := res_sign = '1' and inexact;
                        when RM_RUP =>
                            increment := res_sign = '0' and inexact;
                        when others =>
                            null;
                    end case;
                    if increment then retained := retained + 1; end if;

                    if exponent >= -126 and retained(24) = '1' then
                        retained := shift_right(retained, 1);
                        exponent := exponent + 1;
                    end if;
                    if exponent > 127 then
                        to_inf := rm = RM_RNE or rm = RM_RMM or
                                  (rm = RM_RUP and res_sign = '0') or
                                  (rm = RM_RDN and res_sign = '1');
                        if to_inf then
                            s_res <= res_sign & x"FF" & (22 downto 0 => '0');
                        else
                            s_res <= res_sign & x"FE" & (22 downto 0 => '1');
                        end if;
                        flags(FP_FLAG_OF_BIT) := '1';
                        flags(FP_FLAG_NX_BIT) := '1';
                    elsif exponent < -126 then
                        if retained(23) = '1' then
                            -- Rounded to the least normal: tininess is
                            -- detected after rounding, so UF remains clear.
                            s_res <= res_sign & x"01" & (22 downto 0 => '0');
                        else
                            s_res <= res_sign & x"00" & std_logic_vector(retained(22 downto 0));
                            if inexact then flags(FP_FLAG_UF_BIT) := '1'; end if;
                        end if;
                        if inexact then flags(FP_FLAG_NX_BIT) := '1'; end if;
                    else
                        s_res <= res_sign & std_logic_vector(to_unsigned(exponent + 127, 8)) &
                                 std_logic_vector(retained(22 downto 0));
                        if inexact then flags(FP_FLAG_NX_BIT) := '1'; end if;
                    end if;
                end if;
                s_flags <= flags;
            end if;
        end if;
    end process;

    res_val   <= s_valid;
    res_data  <= s_res;
    res_flags <= s_flags;

end architecture rtl;
