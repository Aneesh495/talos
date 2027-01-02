# Binary32 and RV32 word conversion: rounding and retirement

This note derives the integer conversion datapath in
[`talos_fpu_top.vhd`](../rtl/exec/talos_fpu_top.vhd), including the
signed/unsigned range distinction, flags, and exact control boundaries.
It describes only the opt-in scalar RTL subset, not a complete F
conformance result or synthesis timing measurement.

## 1. Representation

Let (s) be the sign bit, (e) the unsigned eight-bit exponent field,
and (f) the unsigned 23-bit fraction field. For a finite binary32:

| Encoding | Unbiased exponent (E) | Significand integer (M) |
| --- | ---: | ---: |
| Normal (1 <= e <= 254) | e - 127 | 2^23 + f |
| Subnormal or zero (e = 0) | -126 | f |

The mathematical value is

```text
x = (-1)^s * M * 2^(E - 23)
```

There is no hidden leading one in a subnormal. When e=255, the fraction
distinguishes infinity (zero fraction) from NaN (nonzero fraction);
fraction bit 22 distinguishes quiet from signaling NaN.

The datapath does not use host floating-point arithmetic. The conversion
from binary32 computes the integer magnitude with 33 bits, so overflow
detection and the signed minimum do not depend on the behavior of an
implementation-language signed integer.

## 2. Binary32 to integer word

Write the exact magnitude as (M / 2^k) for (k=23-E). If (k<=0),
the value is integral and a left shift suffices (exponents >=32 saturate
before the shift). For (k>0), let

```text
q = floor(M / 2^k)
r = M - q * 2^k
g = bit k-1 of M (zero if k > 24)
t = OR of bits below k-1
inexact = g OR t
```

For k>24 the whole significand is below half an integer: q=0, g=0,
and t is true precisely when M is nonzero. This handles subnormals and
very small normals without building a 149-bit shifter. The two bits
distinguish exactly the cases r=0, 0<r<half, r=half, r>half; retained
parity distinguishes the even endpoint in the tie case.

The shared rounding rule increments the **magnitude** q as follows.
A negative result is negated after rounding, so the directed modes
must take sign into account.

| Mode | Increment condition |
| --- | --- |
| RNE (nearest even) | g and (t or q[0]) |
| RTZ (toward zero) | never |
| RDN (toward minus infinity) | s and inexact |
| RUP (toward plus infinity) | not s and inexact |
| RMM (nearest, ties away) | g |

This is exact because changing the magnitude by one is the distance
between adjacent representable integers. Nearest chooses the closest
endpoint; at a midpoint the parity test chooses the unique even integer,
while the RMM rule chooses the endpoint farther from zero. The directed
conditions choose the adjacent endpoint on the corresponding real-number
side.

### Range checks happen after rounding

Let Q be the rounded nonnegative magnitude. Signed and unsigned
destinations apply different predicates:

```text
signed:    (s and Q <= 2^31) or (!s and Q <= 2^31-1)
unsigned:  (s and Q == 0) or (!s and Q <= 2^32-1)
```

The extra accumulator bit detects the unsigned carry. The signed minimum
is representable using two's-complement negation; no intermediate signed
absolute-value operation is needed. An unsigned negative input is not
automatically invalid: -0.5 rounds to zero in RTZ, RUP and RNE, with NX;
RDN and RMM round to -1, which is outside the unsigned range.

| Invalid input/range | Signed result | Unsigned result |
| --- | --- | --- |
| Positive overflow or NaN | 0x7fffffff | 0xffffffff |
| Negative overflow | 0x80000000 | 0x00000000 |

Infinity follows the respective overflow direction. Invalid raises NV
and suppresses NX. An **in-range** rounded value raises NX exactly when
the discarded remainder is nonzero. Integer destination conversion
does not report FP overflow or underflow; those are distinct from
the integer representability test.

For example 0x4f7fffff represents 4294967040 exactly and converts
to 0xffffff00 under FCVT.WU.S. The next power-of-two encoding
0x4f800000 represents 4294967296, outside 32-bit unsigned range,
so it returns 0xffffffff with NV.

## 3. Integer word to binary32

For FCVT.S.W, decode the word as a signed two's-complement value and
form its unsigned magnitude via invert-plus-one when negative.
For FCVT.S.WU, treat all 32 bits as magnitude and set sign to zero.
This distinction avoids treating 0xffffffff as -1 in the latter case.

For nonzero magnitude N, let (L) be the index of its highest set bit.
Then (2^L<=N<2^{L+1}), so the stored exponent is 127+L.
The target significand has 24 bits including the implicit one.

* For L<=23, left-shift by 23-L; no bits are discarded.
* For L>23, keep the top 24 bits, extract guard and sticky from the
  bottom L-23 bits, and apply the same sign-aware rounding table.
* If increment produces a 25th bit (2^24), shift it right once and
  increment the exponent. This normalization preserves the numerical
  value of the rounded result.

The largest unsigned magnitude can round to 2^32, which is a normal
binary32, not FP overflow. No nonzero RV32 integer can underflow in
binary32; its absolute value is at least one. Hence the only ordinary
rounding flag here is NX. The sign bit always follows the signed input
interpretation, not the high bit of an unsigned word.

| Input word | Meaning | RNE binary32 | Flags |
| --- | --- | --- | --- |
| 0x01000000 | 16777216 | 0x4b800000 | 0 |
| 0x01000001 | 16777217 | 0x4b800000 | NX |
| 0x80000000 (signed) | -2147483648 | 0xcf000000 | 0 |
| 0x80000000 (unsigned) | 2147483648 | 0x4f000000 | 0 |
| 0xffffffff (unsigned) | 4294967295 | 0x4f800000 | NX |

At 2^24, the binary32 spacing is two. 16777217 lies exactly halfway;
RNE selects the even retained significand, while RUP selects 16777218.
This is why integer-to-float and back is not an identity for arbitrary
32-bit integers.

## 4. Fixed-width implementation and architectural correctness

The RTL scans at most 24 fraction bits for the binary32-to-word remainder
and at most 32 word bits for normalization in the reverse direction.
These are bounded loops over fixed register widths, not software loops
proportional to exponent or integer magnitude. The former uses a 33-bit
magnitude; the latter a 25-bit retained significand. These are size and
dataflow bounds, not measured gate area, maximum clock frequency, or
proof of timing closure.

The decoder distinguishes the signed and unsigned rs2 selectors; rs2 is
an opcode subfield, not a second register operand. Other selectors and
reserved static rounding modes become illegal tokens. Dynamic rounding
is resolved using committed frm at dispatch, after the serial CSR
boundary. The default core rejects these instructions; opt-in FS=Off
also traps precisely. The execution result and flags travel with the
accepted ROB index and physical destination, and flags become visible
only on successful retirement. Integer x0 discards a destination without
suppressing valid FP flags; floating f0 remains an ordinary destination.

The underlying RISC-V rounding and conversion definitions are specified
in [F extension, single-precision floating-point instructions](https://docs.riscv.org/reference/isa/unpriv/f-st-ext.html).

## 5. Verification and limitations

The native tests in
[`tb_talos_fpu.vhd`](../sim/tb_talos_fpu.vhd) compare raw output bits
and all five flags, including 200 unsigned conversion input/mode cases
with exact boundary words, zeros/subnormals, infinities and NaNs. The
signed controls remain in the same suite. In
[`tb_talos_decode_operands.vhd`](../sim/tb_talos_decode_operands.vhd),
literal instruction words verify operand banks, x0/f0, dynamic rm and
reserved selectors.

[`tb_talos_fp_boot.vhd`](../sim/tb_talos_fp_boot.vhd) runs actual
instruction words from physical BRAM through the CPU and AXI fabric,
checks the CDB result associated with each retiring physical register,
and reads fflags/frm/misa via instructions. Its unsigned tail verifies
0xffffffff -> 0x4f800000, explicit saturating conversion back, the last
representable binary32 below 2^32, and negative-half rounding with
NX versus NV. It also retains prior FS-off, invalid frm, wrong-path
and min/max/sign/move/classification acceptance.

Run `make test` for the unit and integration suites, or
`python3 tools/harness/runner.py --suite=all` after `make check emu`.
The authoritative CI recipe is [`.github/workflows/verification.yml`](../.github/workflows/verification.yml),
which repeats native verification after unpacking a detached source kit. Do not infer full ISA correctness from a bounded set
of vectors. Missing operations, complete IEEE-754 behavior across all
possible inputs, and synthesis/timing closure are separate obligations.
