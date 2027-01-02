-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Execution: IEEE-754 Single-Precision Floating-Point Adder and Subtractor
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_fpu_pkg.all;

entity talos_fpu_adder is
    port (
        clk        : in  std_logic;
        rst_n      : in  std_logic;
        req_val    : in  std_logic;
        is_sub     : in  std_logic;
        src1       : in  std_logic_vector(31 downto 0);
        src2       : in  std_logic_vector(31 downto 0);
        rm         : in  std_logic_vector(2 downto 0);
        res_val    : out std_logic;
        res_data   : out std_logic_vector(31 downto 0);
        res_flags  : out std_logic_vector(4 downto 0)
    );
end entity talos_fpu_adder;

architecture rtl of talos_fpu_adder is

    signal s_valid : std_logic := '0';
    signal s_res   : std_logic_vector(31 downto 0) := (others => '0');
    signal s_flags : std_logic_vector(4 downto 0) := (others => '0');

    subtype aligned_t is unsigned(27 downto 0);

    -- Preserve information about every discarded bit while aligning the
    -- smaller operand. The low bit is a sticky bit, not another payload bit.
    function shift_right_jam(value : aligned_t; distance : natural)
        return aligned_t is
        variable result : aligned_t := shift_right(value, distance);
        variable sticky : boolean := false;
    begin
        for bit_idx in 0 to 27 loop
            if bit_idx < distance and value(bit_idx) = '1' then
                sticky := true;
            end if;
        end loop;
        if sticky then result(0) := '1'; end if;
        return result;
    end function;

begin

    process(clk, rst_n)
        variable sign1, sign2, res_sign : std_logic;
        variable exp1, exp2 : integer range -126 to 127;
        variable exponent : integer range -126 to 129;
        variable man1, man2 : unsigned(23 downto 0);
        variable big, small, magnitude : aligned_t;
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
                sign1 := src1(31);
                sign2 := src2(31) xor is_sub;
                if rm /= RM_RNE and rm /= RM_RTZ and rm /= RM_RDN and
                   rm /= RM_RUP and rm /= RM_RMM then
                    s_res <= FP32_CANONICAL_QNAN;
                    flags(FP_FLAG_NV_BIT) := '1';
                elsif fp_is_nan(src1) or fp_is_nan(src2) then
                    s_res <= FP32_CANONICAL_QNAN;
                    if fp_is_snan(src1) or fp_is_snan(src2) then
                        flags(FP_FLAG_NV_BIT) := '1';
                    end if;
                elsif fp_is_inf(src1) and fp_is_inf(src2) and sign1 /= sign2 then
                    s_res <= FP32_CANONICAL_QNAN;
                    flags(FP_FLAG_NV_BIT) := '1';
                elsif fp_is_inf(src1) then
                    s_res <= sign1 & x"FF" & (22 downto 0 => '0');
                elsif fp_is_inf(src2) then
                    s_res <= sign2 & x"FF" & (22 downto 0 => '0');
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

                    -- Magnitude order is exact before the smaller operand
                    -- is shifted. Three low bits reserve guard/round/sticky.
                    if exp1 > exp2 or (exp1 = exp2 and man1 >= man2) then
                        exponent := exp1;
                        res_sign := sign1;
                        big := shift_left(resize(man1, big'length), 3);
                        small := shift_right_jam(shift_left(resize(man2, small'length), 3),
                                                 natural(exp1 - exp2));
                    else
                        exponent := exp2;
                        res_sign := sign2;
                        big := shift_left(resize(man2, big'length), 3);
                        small := shift_right_jam(shift_left(resize(man1, small'length), 3),
                                                 natural(exp2 - exp1));
                    end if;

                    if sign1 = sign2 then
                        magnitude := big + small;
                    else
                        magnitude := big - small;
                    end if;
                    if magnitude = 0 then
                        -- Exact cancellation is negative only for RDN,
                        -- except that equal-sign zeros preserve their sign.
                        if sign1 /= sign2 then
                            if rm = RM_RDN then res_sign := '1';
                            else res_sign := '0'; end if;
                        end if;
                        s_res <= res_sign & (30 downto 0 => '0');
                    else
                        if magnitude(27) = '1' then
                            magnitude := shift_right_jam(magnitude, 1);
                            exponent := exponent + 1;
                        end if;
                        -- Close cancellation may need many left shifts;
                        -- do not normalize below the subnormal exponent.
                        for bit_idx in 0 to 25 loop
                            if magnitude(26) = '1' or exponent = -126 then
                                exit;
                            end if;
                            magnitude := shift_left(magnitude, 1);
                            exponent := exponent - 1;
                        end loop;

                        retained := magnitude(27 downto 3);
                        guard_bit := magnitude(2) = '1';
                        sticky := magnitude(1 downto 0) /= 0;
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
                        if retained(24) = '1' then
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
                        elsif retained(23) = '0' then
                            s_res <= res_sign & x"00" & std_logic_vector(retained(22 downto 0));
                            if inexact then
                                flags(FP_FLAG_UF_BIT) := '1';
                                flags(FP_FLAG_NX_BIT) := '1';
                            end if;
                        else
                            s_res <= res_sign & std_logic_vector(to_unsigned(exponent + 127, 8)) &
                                     std_logic_vector(retained(22 downto 0));
                            if inexact then flags(FP_FLAG_NX_BIT) := '1'; end if;
                        end if;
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
