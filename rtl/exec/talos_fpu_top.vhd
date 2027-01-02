-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Execution: Integrated IEEE-754 Single-Precision FPU Execution Pipeline
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_fpu_pkg.all;

entity talos_fpu_top is
    port (
        clk         : in  std_logic;
        rst_n       : in  std_logic;
        flush       : in  std_logic;

        -- Ingress from FPU Reservation Station
        req_val     : in  std_logic;
        fpu_op      : in  fpu_op_t;
        src1        : in  std_logic_vector(XLEN-1 downto 0);
        src2        : in  std_logic_vector(XLEN-1 downto 0);
        src3        : in  std_logic_vector(XLEN-1 downto 0);
        rm          : in  std_logic_vector(2 downto 0);
        rob_idx_in  : in  std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        rd_phys_in  : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);

        -- Egress to Common Data Bus Arbiter
        resp_val    : out std_logic;
        resp_data   : out std_logic_vector(XLEN-1 downto 0);
        resp_flags  : out std_logic_vector(4 downto 0);
        rob_idx_out : out std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        rd_phys_out : out std_logic_vector(PHYS_REG_BITS-1 downto 0)
    );
end entity talos_fpu_top;

architecture rtl of talos_fpu_top is

    signal add_req     : std_logic;
    signal is_sub      : std_logic;
    signal add_val     : std_logic;
    signal add_data    : std_logic_vector(31 downto 0);
    signal add_flags   : std_logic_vector(4 downto 0);

    signal mul_req     : std_logic;
    signal mul_val     : std_logic;
    signal mul_data    : std_logic_vector(31 downto 0);
    signal mul_flags   : std_logic_vector(4 downto 0);

    signal pipe_rob_idx: std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');
    signal pipe_rd_phys: std_logic_vector(PHYS_REG_BITS-1 downto 0) := (others => '0');
    signal pipe_op     : fpu_op_t := FPU_NONE;

    signal misc_val    : std_logic := '0';
    signal misc_data   : std_logic_vector(31 downto 0) := (others => '0');
    signal misc_flags  : std_logic_vector(4 downto 0) := (others => '0');

    -- Additional one-cycle operations share the same result/tag path.
    function is_misc(op : fpu_op_t) return boolean is
    begin
        case op is
            when FPU_FEQ | FPU_FLT | FPU_FLE | FPU_CVT_W_S | FPU_CVT_S_W |
                 FPU_FMIN | FPU_FMAX | FPU_FSGNJ | FPU_FSGNJN | FPU_FSGNJX |
                 FPU_FMV_X_W | FPU_FMV_W_X | FPU_FCLASS |
                 FPU_CVT_WU_S | FPU_CVT_S_WU | FPU_DIV | FPU_SQRT | FPU_FMADD | FPU_FMSUB | FPU_FNMSUB | FPU_FNMADD => return true;
            when others => return false;
        end case;
    end function;

    -- Convert an IEEE binary32 input to a signed or unsigned RV32 word with one
    -- resolved static rounding mode.  The extra magnitude bit keeps
    -- the range check independent of host integer width.
    procedure convert_binary32_to_word(
        value : in std_logic_vector(31 downto 0);
        mode : in std_logic_vector(2 downto 0);
        variable result : out std_logic_vector(31 downto 0);
        variable exceptions : out std_logic_vector(4 downto 0);
        unsigned_word : in boolean := false
    ) is
        constant POS_LIMIT : unsigned(32 downto 0) := '0' & x"7FFFFFFF";
        constant NEG_LIMIT : unsigned(32 downto 0) := '0' & x"80000000";
        variable exponent : integer range -126 to 128;
        variable right_count : integer range -8 to 149;
        variable significand : unsigned(23 downto 0);
        variable magnitude : unsigned(32 downto 0);
        variable guard_bit, sticky, inexact, increment : boolean;
        variable negative : boolean;
    begin
        exceptions := (others => '0');
        result := (others => '0');
        negative := value(31) = '1';
        if mode /= RM_RNE and mode /= RM_RTZ and mode /= RM_RDN and
           mode /= RM_RUP and mode /= RM_RMM then
            -- Reserved/unresolved encodings do not perform a valid
            -- standalone conversion; architectural frm is resolved before issue.
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        end if;
        if fp_is_nan(value) or fp_is_inf(value) then
            exceptions(FP_FLAG_NV_BIT) := '1';
            if negative and not fp_is_nan(value) then
                if unsigned_word then result := x"00000000";
                else result := x"80000000"; end if;
            else
                if unsigned_word then result := x"FFFFFFFF";
                else result := x"7FFFFFFF"; end if;
            end if;
            return;
        end if;

        if value(30 downto 23) = x"00" then
            exponent := -126;
            significand := unsigned('0' & value(22 downto 0));
        else
            exponent := to_integer(unsigned(value(30 downto 23))) - 127;
            significand := unsigned('1' & value(22 downto 0));
        end if;

        if exponent >= 32 then
            exceptions(FP_FLAG_NV_BIT) := '1';
            if negative then
                if unsigned_word then result := x"00000000";
                else result := x"80000000"; end if;
            else
                if unsigned_word then result := x"FFFFFFFF";
                else result := x"7FFFFFFF"; end if;
            end if;
            return;
        end if;

        right_count := 23 - exponent;
        magnitude := (others => '0');
        guard_bit := false;
        sticky := false;
        if right_count <= 0 then
            magnitude := shift_left(resize(significand, magnitude'length), -right_count);
        elsif right_count > 24 then
            sticky := significand /= 0;
        else
            magnitude := resize(shift_right(significand, right_count), magnitude'length);
            guard_bit := significand(right_count - 1) = '1';
            -- Constant loop bound; the retained integer LSB is kept
            -- separate for nearest-even tie breaking.
            for i in 0 to 23 loop
                if i < right_count - 1 and significand(i) = '1' then
                    sticky := true;
                end if;
            end loop;
        end if;

        inexact := guard_bit or sticky;
        increment := false;
        case mode is
            when RM_RNE =>
                increment := guard_bit and (sticky or magnitude(0) = '1');
            when RM_RMM =>
                increment := guard_bit;
            when RM_RDN =>
                increment := negative and inexact;
            when RM_RUP =>
                increment := not negative and inexact;
            when others =>
                null;
        end case;
        if increment then magnitude := magnitude + 1; end if;

        -- Range is checked after rounding.  Invalid suppresses NX;
        -- exactly -2**31 is a valid signed result.
        if unsigned_word then
            if negative and magnitude /= 0 then
                exceptions(FP_FLAG_NV_BIT) := '1';
                result := x"00000000";
            elsif magnitude(32) = '1' then
                exceptions(FP_FLAG_NV_BIT) := '1';
                result := x"FFFFFFFF";
            else
                result := std_logic_vector(magnitude(31 downto 0));
                if inexact then exceptions(FP_FLAG_NX_BIT) := '1'; end if;
            end if;
        elsif (negative and magnitude > NEG_LIMIT) or
           (not negative and magnitude > POS_LIMIT) then
            exceptions(FP_FLAG_NV_BIT) := '1';
            if negative then result := x"80000000";
            else result := x"7FFFFFFF"; end if;
        else
            if negative then
                result := std_logic_vector(-signed(magnitude(31 downto 0)));
            else
                result := std_logic_vector(magnitude(31 downto 0));
            end if;
            if inexact then exceptions(FP_FLAG_NX_BIT) := '1'; end if;
        end if;
    end procedure;

    -- An integer word is a raw bit pattern, never an FP operand.
    -- Normalize its unsigned magnitude and round the retained 24 bits.
    procedure convert_word_to_binary32(
        value : in std_logic_vector(31 downto 0);
        mode : in std_logic_vector(2 downto 0);
        variable result : out std_logic_vector(31 downto 0);
        variable exceptions : out std_logic_vector(4 downto 0);
        unsigned_word : in boolean := false
    ) is
        variable negative : boolean;
        variable magnitude : unsigned(31 downto 0);
        variable leading : integer range 0 to 31;
        variable shift_count : integer range -23 to 8;
        variable exponent : integer range 127 to 159;
        variable retained : unsigned(24 downto 0);
        variable guard_bit, sticky, inexact, increment : boolean;
    begin
        result := (others => '0');
        exceptions := (others => '0');
        if mode /= RM_RNE and mode /= RM_RTZ and mode /= RM_RDN and
           mode /= RM_RUP and mode /= RM_RMM then
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        end if;
        if value = x"00000000" then return; end if;
        negative := not unsigned_word and value(31) = '1';
        if negative then
            -- Unsigned two's-complement magnitude also handles INT_MIN.
            magnitude := unsigned(not value) + 1;
        else
            magnitude := unsigned(value);
        end if;
        leading := 0;
        for i in 31 downto 0 loop
            if magnitude(i) = '1' then
                leading := i;
                exit;
            end if;
        end loop;

        exponent := 127 + leading;
        shift_count := leading - 23;
        guard_bit := false;
        sticky := false;
        if shift_count <= 0 then
            retained := resize(shift_left(magnitude, -shift_count), retained'length);
        else
            retained := resize(shift_right(magnitude, shift_count), retained'length);
            guard_bit := magnitude(shift_count - 1) = '1';
            for i in 0 to 7 loop
                if i < shift_count - 1 and magnitude(i) = '1' then
                    sticky := true;
                end if;
            end loop;
        end if;

        inexact := guard_bit or sticky;
        increment := false;
        case mode is
            when RM_RNE =>
                increment := guard_bit and (sticky or retained(0) = '1');
            when RM_RMM =>
                increment := guard_bit;
            when RM_RDN =>
                increment := negative and inexact;
            when RM_RUP =>
                increment := not negative and inexact;
            when others =>
                null;
        end case;
        if increment then retained := retained + 1; end if;
        if retained(24) = '1' then
            retained := shift_right(retained, 1);
            exponent := exponent + 1;
        end if;
        result := bool_to_sl(negative) & std_logic_vector(to_unsigned(exponent, 8)) &
                  std_logic_vector(retained(22 downto 0));
        if inexact then exceptions(FP_FLAG_NX_BIT) := '1'; end if;
    end procedure;

    -- Divide the normalized significands exactly; quantize subnormals
    -- directly rather than rounding a normal significand and shifting.
    -- The fixed-width restoring loop has no unbounded data-dependent latency.
    procedure divide_binary32(
        lhs, rhs : in std_logic_vector(31 downto 0);
        mode : in std_logic_vector(2 downto 0);
        variable result : out std_logic_vector(31 downto 0);
        variable exceptions : out std_logic_vector(4 downto 0)
    ) is
        variable a, b, remn : unsigned(24 downto 0);
        variable numerator, quotient : unsigned(47 downto 0);
        variable retained : unsigned(24 downto 0);
        variable twice_rem : unsigned(25 downto 0);
        variable ea, eb, exponent : integer range -300 to 300;
        variable scale : integer range -151 to 23;
        variable half_or_more, above_half, inexact, increment, negative : boolean;
    begin
        negative := lhs(31) /= rhs(31);
        result := (others => '0');
        result(31) := bool_to_sl(negative);
        exceptions := (others => '0');
        if mode /= RM_RNE and mode /= RM_RTZ and mode /= RM_RDN and
           mode /= RM_RUP and mode /= RM_RMM then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        end if;
        if fp_is_nan(lhs) or fp_is_nan(rhs) then
            result := FP32_CANONICAL_QNAN;
            if fp_is_snan(lhs) or fp_is_snan(rhs) then
                exceptions(FP_FLAG_NV_BIT) := '1';
            end if;
            return;
        elsif (fp_is_zero(lhs) and fp_is_zero(rhs)) or
              (fp_is_inf(lhs) and fp_is_inf(rhs)) then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        elsif fp_is_inf(lhs) then
            result(30 downto 23) := x"FF";
            return;
        elsif fp_is_zero(rhs) then
            result(30 downto 23) := x"FF";
            exceptions(FP_FLAG_DZ_BIT) := '1';
            return;
        elsif fp_is_zero(lhs) or fp_is_inf(rhs) then
            return;
        end if;

        a := resize(unsigned('0' & lhs(22 downto 0)), a'length);
        b := resize(unsigned('0' & rhs(22 downto 0)), b'length);
        ea := -126; eb := -126;
        if lhs(30 downto 23) /= x"00" then
            a(23) := '1';
            ea := to_integer(unsigned(lhs(30 downto 23))) - 127;
        end if;
        if rhs(30 downto 23) /= x"00" then
            b(23) := '1';
            eb := to_integer(unsigned(rhs(30 downto 23))) - 127;
        end if;
        for i in 1 to 23 loop
            if a(23) = '0' then a := shift_left(a, 1); ea := ea - 1; end if;
            if b(23) = '0' then b := shift_left(b, 1); eb := eb - 1; end if;
        end loop;
        exponent := ea - eb;
        if a < b then a := shift_left(a, 1); exponent := exponent - 1; end if;

        if exponent <= 127 then
            if exponent >= -126 then scale := 23;
            else scale := exponent + 149; end if;
            retained := (others => '0');
            half_or_more := false; above_half := false;
            inexact := true;
            if scale >= 0 then
                numerator := shift_left(resize(a, numerator'length), scale);
                quotient := (others => '0');
                remn := (others => '0');
                for i in numerator'range loop
                    remn := shift_left(remn, 1);
                    remn(0) := numerator(i);
                    if remn >= b then
                        remn := remn - b;
                        quotient(i) := '1';
                    end if;
                end loop;
                retained := resize(quotient, retained'length);
                inexact := remn /= 0;
                twice_rem := shift_left(resize(remn, twice_rem'length), 1);
                half_or_more := twice_rem >= resize(b, twice_rem'length);
                above_half := twice_rem > resize(b, twice_rem'length);
            elsif scale = -1 then
                -- The exact magnitude lies between half and one subnormal ulp.
                half_or_more := true;
                above_half := a > b;
            end if;

            increment := false;
            case mode is
                when RM_RNE => increment := above_half or (half_or_more and retained(0) = '1');
                when RM_RMM => increment := half_or_more;
                when RM_RDN => increment := negative and inexact;
                when RM_RUP => increment := not negative and inexact;
                when others => null;
            end case;
            if increment then retained := retained + 1; end if;
            if exponent >= -126 and retained(24) = '1' then
                retained := shift_right(retained, 1);
                exponent := exponent + 1;
            end if;

            if exponent <= 127 then
                if exponent >= -126 then
                    result(30 downto 23) := std_logic_vector(to_unsigned(exponent + 127, 8));
                elsif retained(23) = '1' then
                    result(30 downto 23) := x"01"; -- rounded to minimum normal
                elsif inexact then
                    exceptions(FP_FLAG_UF_BIT) := '1'; -- tininess after rounding
                end if;
                result(22 downto 0) := std_logic_vector(retained(22 downto 0));
                if inexact then exceptions(FP_FLAG_NX_BIT) := '1'; end if;
                return;
            end if;
        end if;

        exceptions(FP_FLAG_OF_BIT) := '1';
        exceptions(FP_FLAG_NX_BIT) := '1';
        if mode = RM_RNE or mode = RM_RMM or
           (mode = RM_RUP and not negative) or (mode = RM_RDN and negative) then
            result(30 downto 23) := x"FF";
        else
            result(30 downto 0) := std_logic_vector(to_unsigned(16#7F7FFFFF#,31));
        end if;
    end procedure;

    -- Positive finite binary32 square roots are always normal.  Consume the
    -- exact 48-bit scaled radicand two bits at a time, retaining the integer
    -- root and remainder; rounding uses the exact squared midpoint.
    procedure sqrt_binary32(
        value : in std_logic_vector(31 downto 0);
        mode : in std_logic_vector(2 downto 0);
        variable result : out std_logic_vector(31 downto 0);
        variable exceptions : out std_logic_vector(4 downto 0)
    ) is
        variable significand : unsigned(24 downto 0);
        variable radicand : unsigned(47 downto 0);
        variable root : unsigned(24 downto 0);
        variable remainder, trial : unsigned(25 downto 0);
        variable exponent : integer range -150 to 128;
        variable midpoint_left, midpoint_right : unsigned(27 downto 0);
        variable increment : boolean;
    begin
        result := (others => '0');
        exceptions := (others => '0');
        if mode /= RM_RNE and mode /= RM_RTZ and mode /= RM_RDN and
           mode /= RM_RUP and mode /= RM_RMM then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        end if;
        if fp_is_nan(value) then
            result := FP32_CANONICAL_QNAN;
            if fp_is_snan(value) then exceptions(FP_FLAG_NV_BIT) := '1'; end if;
            return;
        elsif fp_is_zero(value) then
            result := value; -- including negative zero
            return;
        elsif value(31) = '1' then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        elsif fp_is_inf(value) then
            result := value;
            return;
        end if;

        significand := resize(unsigned(value(22 downto 0)), significand'length);
        exponent := -126;
        if value(30 downto 23) /= x"00" then
            significand(23) := '1';
            exponent := to_integer(unsigned(value(30 downto 23))) - 127;
        end if;
        for i in 1 to 23 loop
            if significand(23) = '0' then
                significand := shift_left(significand, 1);
                exponent := exponent - 1;
            end if;
        end loop;
        if exponent mod 2 /= 0 then
            significand := shift_left(significand, 1);
            exponent := exponent - 1;
        end if;
        exponent := exponent / 2;
        radicand := shift_left(resize(significand, radicand'length), 23);
        root := (others => '0');
        remainder := (others => '0');
        for i in 23 downto 0 loop
            remainder := shift_left(remainder, 2);
            remainder(1 downto 0) := radicand(2*i+1 downto 2*i);
            trial := shift_left(resize(root, trial'length), 2);
            trial(0) := '1';
            root := shift_left(root, 1);
            if remainder >= trial then
                remainder := remainder - trial;
                root(0) := '1';
            end if;
        end loop;
        -- N=q^2+r. sqrt(N) is above q+1/2 iff 4r>4q+1.
        -- Equality is impossible because the right side is odd.
        midpoint_left := shift_left(resize(remainder, midpoint_left'length), 2);
        midpoint_right := shift_left(resize(root, midpoint_right'length), 2);
        midpoint_right(0) := '1';
        increment := (mode = RM_RUP and remainder /= 0) or
            ((mode = RM_RNE or mode = RM_RMM) and midpoint_left > midpoint_right);
        if increment then root := root + 1; end if;
        if root(24) = '1' then
            root := shift_right(root, 1);
            exponent := exponent + 1;
        end if;
        if remainder /= 0 then exceptions(FP_FLAG_NX_BIT) := '1'; end if;
        result(30 downto 23) := std_logic_vector(to_unsigned(exponent + 127, 8));
        result(22 downto 0) := std_logic_vector(root(22 downto 0));
    end procedure;

    -- Exact fused product and addend in units of 2**-298. This wide
    -- correctness-first datapath deliberately avoids any intermediate
    -- product rounding; synthesis timing and area are not established.
    procedure fused_binary32(
        lhs, rhs, addend : in std_logic_vector(31 downto 0);
        mode : in std_logic_vector(2 downto 0);
        negate_product, negate_addend : in boolean;
        variable result : out std_logic_vector(31 downto 0);
        variable exceptions : out std_logic_vector(4 downto 0)
    ) is
        variable sig_a, sig_b, sig_c : unsigned(23 downto 0);
        variable sh_a, sh_b, sh_c : integer range 0 to 253;
        variable prod, term, magnitude : unsigned(555 downto 0);
        variable retained : unsigned(24 downto 0);
        variable product_negative, addend_negative, negative : boolean;
        variable invalid_product, product_infinite : boolean;
        variable leading, discard : integer range 0 to 555;
        variable exponent : integer range -298 to 258;
        variable guard_bit, sticky, inexact, increment : boolean;
    begin
        result := (others => '0');
        exceptions := (others => '0');
        product_negative := (lhs(31) /= rhs(31)) xor negate_product;
        addend_negative := (addend(31) = '1') xor negate_addend;
        invalid_product := (fp_is_zero(lhs) and fp_is_inf(rhs)) or
                           (fp_is_inf(lhs) and fp_is_zero(rhs));
        product_infinite := fp_is_inf(lhs) or fp_is_inf(rhs);
        if mode /= RM_RNE and mode /= RM_RTZ and mode /= RM_RDN and
           mode /= RM_RUP and mode /= RM_RMM then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        end if;
        if invalid_product or fp_is_snan(lhs) or fp_is_snan(rhs) or fp_is_snan(addend) then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        elsif fp_is_nan(lhs) or fp_is_nan(rhs) or fp_is_nan(addend) then
            result := FP32_CANONICAL_QNAN;
            return;
        elsif product_infinite and fp_is_inf(addend) and
              product_negative /= addend_negative then
            result := FP32_CANONICAL_QNAN;
            exceptions(FP_FLAG_NV_BIT) := '1';
            return;
        elsif product_infinite then
            result(31) := bool_to_sl(product_negative);
            result(30 downto 23) := x"FF";
            return;
        elsif fp_is_inf(addend) then
            result(31) := bool_to_sl(addend_negative);
            result(30 downto 23) := x"FF";
            return;
        end if;

        sig_a := unsigned('0' & lhs(22 downto 0));
        sig_b := unsigned('0' & rhs(22 downto 0));
        sig_c := unsigned('0' & addend(22 downto 0));
        sh_a := 0; sh_b := 0; sh_c := 0;
        if lhs(30 downto 23) /= x"00" then
            sig_a(23) := '1'; sh_a := to_integer(unsigned(lhs(30 downto 23))) - 1;
        end if;
        if rhs(30 downto 23) /= x"00" then
            sig_b(23) := '1'; sh_b := to_integer(unsigned(rhs(30 downto 23))) - 1;
        end if;
        if addend(30 downto 23) /= x"00" then
            sig_c(23) := '1'; sh_c := to_integer(unsigned(addend(30 downto 23))) - 1;
        end if;
        prod := shift_left(resize(sig_a * sig_b, prod'length), sh_a + sh_b);
        term := shift_left(resize(sig_c, term'length), sh_c + 149);
        if product_negative = addend_negative then
            magnitude := prod + term;
            negative := product_negative;
        elsif prod > term then
            magnitude := prod - term;
            negative := product_negative;
        elsif term > prod then
            magnitude := term - prod;
            negative := addend_negative;
        else
            magnitude := (others => '0');
            negative := mode = RM_RDN;
        end if;
        result(31) := bool_to_sl(negative);
        if magnitude = 0 then return; end if;

        leading := 0;
        for i in magnitude'range loop
            if magnitude(i) = '1' then leading := i; exit; end if;
        end loop;
        exponent := leading - 298;
        if exponent <= 127 then
            if exponent >= -126 then discard := leading - 23;
            else discard := 149; end if;
            retained := resize(shift_right(magnitude, discard), retained'length);
            guard_bit := magnitude(discard-1) = '1';
            sticky := false;
            for i in magnitude'range loop
                if i < discard-1 and magnitude(i) = '1' then sticky := true; end if;
            end loop;
            inexact := guard_bit or sticky;
            increment := false;
            case mode is
                when RM_RNE => increment := guard_bit and (sticky or retained(0) = '1');
                when RM_RMM => increment := guard_bit;
                when RM_RDN => increment := negative and inexact;
                when RM_RUP => increment := not negative and inexact;
                when others => null;
            end case;
            if increment then retained := retained + 1; end if;
            if exponent >= -126 and retained(24) = '1' then
                retained := shift_right(retained, 1); exponent := exponent + 1;
            end if;
            if exponent <= 127 then
                if exponent >= -126 then
                    result(30 downto 23) := std_logic_vector(to_unsigned(exponent+127,8));
                elsif retained(23) = '1' then
                    result(30 downto 23) := x"01";
                elsif inexact then
                    exceptions(FP_FLAG_UF_BIT) := '1';
                end if;
                result(22 downto 0) := std_logic_vector(retained(22 downto 0));
                if inexact then exceptions(FP_FLAG_NX_BIT) := '1'; end if;
                return;
            end if;
        end if;
        exceptions(FP_FLAG_OF_BIT) := '1';
        exceptions(FP_FLAG_NX_BIT) := '1';
        if mode = RM_RNE or mode = RM_RMM or (mode = RM_RUP and not negative)
                or (mode = RM_RDN and negative) then
            result(30 downto 23) := x"FF";
        else
            result(30 downto 0) := std_logic_vector(to_unsigned(16#7F7FFFFF#,31));
        end if;
    end procedure;

begin

    add_req <= req_val when flush = '0' and (fpu_op = FPU_ADD or fpu_op = FPU_SUB) else '0';
    is_sub  <= '1' when fpu_op = FPU_SUB else '0';
    mul_req <= req_val when flush = '0' and fpu_op = FPU_MUL else '0';

    -- 1. FPU Adder
    u_adder : entity work.talos_fpu_adder
        port map (
            clk       => clk,
            rst_n     => rst_n,
            req_val   => add_req,
            is_sub    => is_sub,
            src1      => src1,
            src2      => src2,
            rm        => rm,
            res_val   => add_val,
            res_data  => add_data,
            res_flags => add_flags
        );

    -- 2. FPU Multiplier
    u_mult : entity work.talos_fpu_mult
        port map (
            clk       => clk,
            rst_n     => rst_n,
            req_val   => mul_req,
            src1      => src1,
            src2      => src2,
            rm        => rm,
            res_val   => mul_val,
            res_data  => mul_data,
            res_flags => mul_flags
        );

    -- 3. Float Conversions and Comparisons (Single cycle execution)
    process(clk, rst_n)
        variable s1_f, s2_f : std_logic_vector(31 downto 0);
        variable feq, flt   : boolean;
        variable flags      : std_logic_vector(4 downto 0);
        variable res        : std_logic_vector(31 downto 0);
    begin
        if rst_n = '0' then
            misc_val   <= '0';
            misc_data  <= (others => '0');
            misc_flags <= (others => '0');
        elsif rising_edge(clk) then
            if flush = '1' then
                misc_val <= '0';
            else
                misc_val <= req_val and bool_to_sl(is_misc(fpu_op));
                flags    := (others => '0');
                res      := (others => '0');
                s1_f     := src1;
                s2_f     := src2;

                if fpu_op = FPU_FMADD or fpu_op = FPU_FMSUB or fpu_op = FPU_FNMSUB or fpu_op = FPU_FNMADD then
                    fused_binary32(s1_f, s2_f, src3, rm,
                        fpu_op = FPU_FNMSUB or fpu_op = FPU_FNMADD,
                        fpu_op = FPU_FMSUB or fpu_op = FPU_FNMADD, res, flags);
                elsif fpu_op = FPU_DIV then
                    divide_binary32(s1_f, s2_f, rm, res, flags);
                elsif fpu_op = FPU_SQRT then
                    sqrt_binary32(s1_f, rm, res, flags);
                elsif fpu_op = FPU_CVT_W_S or fpu_op = FPU_CVT_WU_S then
                    convert_binary32_to_word(s1_f, rm, res, flags, fpu_op = FPU_CVT_WU_S);
                elsif fpu_op = FPU_CVT_S_W or fpu_op = FPU_CVT_S_WU then
                    convert_word_to_binary32(s1_f, rm, res, flags, fpu_op = FPU_CVT_S_WU);
                elsif fpu_op = FPU_FSGNJ or fpu_op = FPU_FSGNJN or fpu_op = FPU_FSGNJX then
                    -- Copy the entire magnitude bit pattern, even for NaNs.
                    res := s1_f;
                    case fpu_op is
                        when FPU_FSGNJ  => res(31) := s2_f(31);
                        when FPU_FSGNJN => res(31) := not s2_f(31);
                        when FPU_FSGNJX => res(31) := s1_f(31) xor s2_f(31);
                        when others => null;
                    end case;
                elsif fpu_op = FPU_FMV_X_W or fpu_op = FPU_FMV_W_X then
                    -- RV32 has the same register width on both sides.
                    res := s1_f;
                elsif fpu_op = FPU_FCLASS then
                    -- Exactly one of the ten RISC-V classes, including
                    -- signaling NaN, without signaling an FP exception.
                    if fp_is_nan(s1_f) then
                        if fp_is_snan(s1_f) then res(8) := '1';
                        else res(9) := '1'; end if;
                    elsif s1_f(30 downto 23) = x"FF" then
                        if s1_f(31) = '1' then res(0) := '1';
                        else res(7) := '1'; end if;
                    elsif s1_f(30 downto 23) = x"00" then
                        if fp_is_zero(s1_f) then
                            if s1_f(31) = '1' then res(3) := '1';
                            else res(4) := '1'; end if;
                        else
                            if s1_f(31) = '1' then res(2) := '1';
                            else res(5) := '1'; end if;
                        end if;
                    else
                        if s1_f(31) = '1' then res(1) := '1';
                        else res(6) := '1'; end if;
                    end if;
                elsif fpu_op = FPU_FMIN or fpu_op = FPU_FMAX then
                    -- RISC-V minimumNumber/maximumNumber selects the numeric
                    -- operand when only one is NaN. Signaling NaNs raise NV;
                    -- two NaNs yield the canonical result. No rounding occurs.
                    if fp_is_snan(s1_f) or fp_is_snan(s2_f) then
                        flags(FP_FLAG_NV_BIT) := '1';
                    end if;
                    if fp_is_nan(s1_f) and fp_is_nan(s2_f) then
                        res := FP32_CANONICAL_QNAN;
                    elsif fp_is_nan(s1_f) then
                        res := s2_f;
                    elsif fp_is_nan(s2_f) then
                        res := s1_f;
                    else
                        -- Unlike FEQ, order -0 below +0 for min/max.
                        if s1_f(31) /= s2_f(31) then
                            flt := s1_f(31) = '1';
                        elsif s1_f(31) = '0' then
                            flt := unsigned(s1_f) < unsigned(s2_f);
                        else
                            flt := unsigned(s1_f) > unsigned(s2_f);
                        end if;
                        if (fpu_op = FPU_FMIN and flt) or (fpu_op = FPU_FMAX and not flt) then
                            res := s1_f;
                        else
                            res := s2_f;
                        end if;
                    end if;
                elsif fp_is_nan(s1_f) or fp_is_nan(s2_f) then
                    -- FEQ is quiet for qNaN, but signaling NaNs raise
                    -- invalid. Ordered FLT/FLE signal for any NaN.
                    if fpu_op /= FPU_FEQ or fp_is_snan(s1_f) or fp_is_snan(s2_f) then
                        flags(FP_FLAG_NV_BIT) := '1';
                    end if;
                else
                    feq := (s1_f = s2_f) or (fp_is_zero(s1_f) and fp_is_zero(s2_f));
                    if s1_f(31) /= s2_f(31) then
                        flt := (s1_f(31) = '1');
                    elsif s1_f(31) = '0' then
                        flt := (unsigned(s1_f) < unsigned(s2_f));
                    else
                        flt := (unsigned(s1_f) > unsigned(s2_f));
                    end if;

                    case fpu_op is
                        when FPU_FEQ =>
                            if feq then res := (0 => '1', others => '0'); end if;
                        when FPU_FLT =>
                            if flt and not feq then res := (0 => '1', others => '0'); end if;
                        when FPU_FLE =>
                            if flt or feq then res := (0 => '1', others => '0'); end if;
                        when others =>
                            null;
                    end case;
                end if;

                misc_data  <= res;
                misc_flags <= flags;
            end if;
        end if;
    end process;

    -- Pipeline metadata registers
    process(clk, rst_n)
    begin
        if rst_n = '0' then
            pipe_rob_idx <= (others => '0');
            pipe_rd_phys <= (others => '0');
            pipe_op      <= FPU_NONE;
        elsif rising_edge(clk) then
            if flush = '1' then
                pipe_rob_idx <= (others => '0');
                pipe_rd_phys <= (others => '0');
                pipe_op      <= FPU_NONE;
            elsif req_val = '1' then
                pipe_rob_idx <= rob_idx_in;
                pipe_rd_phys <= rd_phys_in;
                pipe_op      <= fpu_op;
            else
                pipe_op      <= FPU_NONE;
            end if;
        end if;
    end process;

    -- The selected subunit and its metadata describe the same accepted
    -- one-cycle issue. Flush suppresses both in-flight visibility and new
    -- captures; a killed arithmetic request cannot reappear on release.
    process(all)
    begin
        rob_idx_out <= pipe_rob_idx;
        rd_phys_out <= pipe_rd_phys;
        resp_val   <= '0';
        resp_data  <= (others => '0');
        resp_flags <= (others => '0');

        if flush = '0' then
            if (pipe_op = FPU_ADD or pipe_op = FPU_SUB) and add_val = '1' then
                resp_val   <= '1';
                resp_data  <= add_data;
                resp_flags <= add_flags;
            elsif pipe_op = FPU_MUL and mul_val = '1' then
                resp_val   <= '1';
                resp_data  <= mul_data;
                resp_flags <= mul_flags;
            elsif is_misc(pipe_op) and misc_val = '1' then
                resp_val   <= '1';
                resp_data  <= misc_data;
                resp_flags <= misc_flags;
            end if;
        end if;
    end process;

end architecture rtl;
