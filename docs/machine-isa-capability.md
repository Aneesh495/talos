# Machine ISA capability and architectural isolation

The architectural contract is the machine-visible state, not the list of
available execution units. The target remains RV32IMF; default software must only rely on the bounded
RV32IM and implemented machine CSRs. An experimental scalar FP subset can
be enabled by the RTL generic `ENABLE_FP_SUBSET` (default false), but the
full F extension is not advertised. This is not a full ISA conformance certificate.

## Fixed capability mask

The RV32 MXL field is bits 31:30; value 01 encodes a 32-bit machine. Each
extension bit is indexed by its alphabet letter starting at A=0. Thus
I=8 and M=12, giving

```
misa = (1 << 30) | (1 << 8) | (1 << 12) = 0x40001100
```

C=2 is absent because instruction alignment is 32 bits; F=5 is absent
because the opt-in FP subset is incomplete even though its register and
control state now exist. U=20 is absent because the bounded core is
machine-mode only.
The former RTL value 0x40001124 included C and F; the C++ reference also
included U (0x40101124). Both now return the same fixed mask. The CSR bank
retains the supported mask when software writes, sets or clears bits;
the fixed machine implementation does not permit arbitrary extension
activation by a MISA write.

## Decode and retirement boundary

With the default generic value, OP-FP, LOAD-FP and STORE-FP decode as
illegal instruction tokens, with no FP or memory request. Unsupported CSR
addresses similarly become illegal before rename or at actual execution.

With the opt-in generic, decode distinguishes integer architectural indexes
0–31 from floating indexes 32–63. Even f0 is a real destination, unlike x0.
The subset supports FADD.S, FSUB.S, FMUL.S, FDIV.S, FSQRT.S, FMADD.S, FMSUB.S, FNMSUB.S, FNMADD.S, FCVT.W.S, FCVT.S.W, FCVT.WU.S, FCVT.S.WU with signed and unsigned
word operands, FEQ.S, FLT.S, FLE.S, FMIN.S, FMAX.S, FSGNJ.S, FSGNJN.S, FSGNJX.S, FMV.X.W, FMV.W.X, FCLASS.S, FLW and FSW. All other F encodings
remain illegal. FP and CSR work is serialized at the relevant dispatch
boundaries: committed FS and frm are consulted before execution, static
rounding modes 0–4 are accepted, dynamic mode uses committed frm, and
unsupported modes or FS=Off become precise illegal instructions.

The experimental CSR bank implements fflags, frm and fcsr aliases. FP
arithmetic status is associated with the matching reorder-buffer entry and
accrues only at successful retirement; an FP load marks FS dirty only when
its floating destination retires, and an FP store does not itself change FS.
No incomplete F capability bit is enabled. Full F and IEEE-754 conformance, timing and area remain unverified, so F remains unadvertised.

## Reference emulator

The C++ reference has partial independent FP operations but does not
implement architectural F control state. Default execution rejects FP
operations, fused FP opcodes, FP CSRs and compressed words with illegal
instruction cause 2. Its optional `--experimental-fp` mode retains the
existing partial FLW/FSW and OP-FP reference calculations for functional-unit
experiments; the advertised mask stays RV32IM and unimplemented fused
operations and FP CSRs remain illegal. This mode is not an architectural
conformance oracle. In particular its trap-value and cycle accounting
need not match the hardware in general.

## Reproduction

Run `make check emu`, `python3 tools/harness/test_emu_capabilities.py`,
then `python3 tools/harness/runner.py --suite=all`. The machine CSR BRAM
program reads, overwrites, sets, clears and re-reads MISA with five literal
expected values after a real software interrupt and return. The existing
physical illegal-encoding fixture now includes FADD.S, FLW and FSW in
addition to its eight integer cases; all eleven require exact exception PC,
cause, resumed execution and preserved integer data, with no FP issue or
data-side access. A separate decoder oracle covers FP CSR and compressed
words. The C++ test uses independent binary programs and checks actual
trace results, including the explicit experimental mode. In the opt-in core,
`tb_talos_fp_boot` boots real BRAM words through the ROM and AXI, verifies
actual integer and floating register retirement, dynamic RNE/RUP, NX flags,
FS-off and invalid dynamic-rounding traps, wrong-path suppression and
aligned floating load/store readback. The separate FP memory exception program verifies FS-off, misaligned and unmapped loads/stores, exact trap causes and architectural addresses, preserved registers, status, and RAM. CI repeats these tests from a detached
exact committed source kit.

## Standalone signed binary32-to-word conversion

The functional unit's FCVT.W.S operation now decodes sign, effective
unbiased exponent and significand. Finite values are represented as
`(-1)^sign × significand × 2^(exponent-23)`; subnormals use exponent -126
without the implicit leading bit. Integer extraction keeps an extra
magnitude bit and tracks the first discarded bit and the OR of all lower
bits. Right shifts greater than 24 produce zero integer magnitude with a
nonzero sticky bit for any nonzero input.

RNE increments on a greater-than-half remainder or a tie with an odd
retained integer; RMM increments at half or above. RDN and RUP increment
magnitude only for a nonzero remainder in the appropriate sign direction,
and RTZ never increments. The range check follows rounding: positive
overflow and any NaN saturate to 0x7fffffff; negative overflow saturates to
0x80000000. Exact -2^31 is valid. Invalid sets NV alone; an in-range
fractional conversion sets NX, while an exact conversion sets neither.
The unused second source does not affect this unary operation.

The native testbench includes 39 independent encoded inputs and expected
words/flags, including ties, subnormals, signed zero, both range limits,
NaNs and infinities. This is a standalone single-cycle functional-unit
contract for the five resolved static rounding modes, not architectural F
support. Dynamic or reserved modes return invalid in this standalone unit; the
opt-in architectural dispatcher resolves dynamic frm before issue. The
RV32IM mask and default illegal FP instruction boundary are unchanged.

## Standalone signed word-to-binary32 conversion

FCVT.S.W interprets its source as a signed 32-bit integer, including bit
patterns that would mean NaN if read as binary32. Two's-complement magnitude
is formed in an unsigned word, so INT_MIN is exact. Its leading one sets the
unbiased exponent. Up to 24 significant bits are retained; discarded bits
supply the same guard/sticky rounding decision as the inverse conversion.
A carry into the 25th bit shifts the significand and increases the exponent.
All signed 32-bit inputs are finite in binary32: NX reports discarded
nonzero bits, and exact integers set no flags. The unused second source
does not participate in unary conversion.

The native directed testbench adds 66 independent expected words/flags,
including ties at 2^24, signed extrema, rounding-induced exponent carry,
integer bit patterns resembling NaNs, and the ignored second input.
Expected values are derived from exact integer quotient/remainder rounding,
with nearest-even encodings cross-checked against an independent binary32
conversion. These directed functional-unit tests do not certify the entire F extension;
F remains absent from MISA and default decoded FP instructions trap.

## Standalone comparison exception semantics

FEQ.S is a quiet comparison: an unordered operand yields false, with NV
only for a signaling NaN. FLT.S and FLE.S signal NV for either quiet or
signaling NaNs and also return false. Ordinary ordered comparisons keep
the existing sign/magnitude ordering and treat both signed zero encodings
as numerically equal. The native testbench exercises 29 independent
comparison cases, including NaN position/sign, signaling versus quiet
NaNs, signed zeros, negative ordering, subnormals and infinities.
These are standalone numeric controls; the separate opt-in architecture
exercises its own FP CSR and comparison retirement path.

## Standalone binary32 multiplication

For any finite, nonzero input, encode its magnitude as an integer significand
\(M\) times \(2^{E-23}\). A normal operand has a hidden leading bit and
\(E=e-127\); a subnormal has no hidden bit and \(E=-126\).
The exact integer product \(P=M_1 M_2\) fits in 48 bits, and the real
magnitude is \(P 2^{E_1+E_2-46}\).

Let \(k\) be the index of the highest set bit of \(P\) and
\(q=E_1+E_2-46+k\). For \(q\geq-126\), keep 24 significant bits by
shifting \(P\) right by \(k-23\) (a negative shift means left).
For \(q<-126\), instead round directly in units of \(2^{-149}\), using
shift \(-149-(E_1+E_2-46)\). This is one rounding operation, not an
intermediate normal rounding followed by a subnormal shift.

The discarded high bit and the OR of all lower discarded bits identify
the halfway case and inexactness. RNE increments on greater-than-half
or a half with an odd retained significand; RMM increments on a half
or greater. RTZ truncates; RDN and RUP increment the magnitude only
if the sign and inexactness require it. A 25th retained bit carries
into the exponent; a rounded subnormal at \(2^{-126}\) becomes normal.
Overflow selects signed infinity or largest finite according to the
resolved rounding mode. Underflow is a tiny *and inexact* rounded result;
exact subnormals and a result rounded to the least normal do not set UF.
Quiet NaN propagation is canonical without NV; signaling NaNs and
zero times infinity set NV.

In `tb_talos_fpu.vhd`, the 46 literal operand pairs are each exercised
with five modes. A separate integer reference can reproduce the expected
values by expressing every binary32 finite magnitude and the exact product
in units of \(2^{-298}\). Binary-search positive encodings for the
adjacent representable values, comparing these integers rather than
performing the RTL's leading-bit/shift algorithm. Use \(2^{128}\) as
the virtual upper neighbor of the largest finite value to determine
rounded overflow. Choose the neighbor according to distance, parity,
sign and rounding mode; determine NX by exact equality and UF by the
rounded exponent. Special values are classified separately. This covers
normal rounding ties, exact and inexact subnormals, the least-normal
boundary, directed overflow, signed zeros, and signaling versus quiet NaNs.
All non-NaN RNE outcomes were additionally cross-checked against
binary32 rounding of binary64 products (finite significand products are
exact in binary64).

The implementation is fixed-width VHDL with a 24-by-24 integer multiplier,
bounded leading-bit scan, shift and sticky reduction. This proves neither
timing closure nor the complete architectural F extension; the architectural
capability remains RV32IM; standalone numeric evidence is distinct from
the opt-in architectural subset.

## Standalone binary32 addition and subtraction

For finite operands, compare the effective unbiased exponents and integer
significands before alignment; normals have a hidden leading bit, subnormals
do not. Subtraction toggles the sign of the second operand. Three low
alignment bits retain guard, round and sticky information. A right shift
with jamming ORs *all* discarded bits into the least significant retained
bit. Add magnitudes for equal effective signs and subtract the smaller
magnitude from the larger otherwise.

The 28-bit magnitude can hold the carry from two 24-bit significands
shifted left by three bits. A carry shifts right once with jamming and
advances the exponent. Cancellation shifts left until the leading bit is
restored or the exponent reaches -126. A close cancellation can lose many
leading bits only when the initial exponents differ by at most one; in
that case alignment discards none of the original significand bits. At
larger exponent differences, the smaller magnitude is less than half the
larger's scale, so cancellation requires at most one left shift. The
guard/round/sticky information is sufficient to decide the final rounded
neighbor in all five resolved modes without a 278-bit datapath.

Round only after normalizing, including exact subnormals. Return negative
zero for an exact cancellation under RDN and positive zero otherwise;
same-sign zeros preserve their sign. Opposite effective infinities are
invalid; quiet NaNs canonicalize without NV and signaling NaNs set NV.
Directed overflow selects infinity or largest finite. The encoding uses
the post-round exponent and significand, not the original operand exponent.

The native test table contains 40 operand pairs in both add and subtract
forms under all five resolved modes (400 controls). Independent expectations
come from exact signed integer sums in units of 2^-149, then selection
between neighboring binary32 words by exact integer comparison. Cases
exercise deep cancellation, normal/subnormal boundaries, all signed-zero
combinations reachable through the two operations, discarded operands and
ties, infinities/NaNs, directed overflow, plus seeded mixed exponents.
The testbench has a larger simulated time bound for the expanded literal
suite; it still must reach its pass marker. The table verifies the standalone functional unit; no complete architectural
F claim, timing closure or silicon frequency claim follows from these tests.

## Scalar minimum and maximum

The opt-in FMIN.S/FMAX.S path selects the exact binary32 operand without rounding. Signed zero is ordered with -0 below +0 for selection (distinct from FEQ's equality semantics). With one NaN, return the numeric operand; with two, return canonical quiet NaN. A signaling NaN raises NV regardless of the selected result; quiet NaNs alone do not. The directed controls compare independently decoded binary32 values and raw expected encodings, including swapped operand order, zeros, subnormals, infinities and NaN payloads. The physical boot program checks the selected register bits and accrued NV while preserving previous NX. Reserved funct3 values remain illegal, and the default core rejects both operations.
 
The sign-injection operations preserve bits 30:0 of the first source, even
for a signaling NaN, and derive bit 31 from the second sign, its inverse,
or XOR of both signs. RV32 raw moves preserve every bit across distinct
integer and floating-point registers; writing x0 has no destination, while
f0 is an ordinary writable register. Classification produces exactly one
of the ten RISC-V binary32 class bits: negative infinity, normal,
subnormal, zero; positive zero, subnormal, normal, infinity; signaling
and quiet NaN. No rounding or exception flags are produced by these
operations, including classification and movement of signaling NaNs.
The native test vectors include the exponent and fraction boundaries
and both signs, with deliberately irrelevant rounding fields. The
physical BRAM program clears NV while retaining NX, moves a signaling
NaN across register banks, exercises all sign selectors, then classifies
quiet/signaling NaNs and reads back unchanged NX. Reserved selectors and
nonzero unary rs2 fields are rejected. These are subset guarantees, not
a claim of complete F support.


## Unsigned word conversion

See [binary32 word conversion: rounding and retirement](binary32-word-conversion.md) for the mathematical derivation, range proofs, and native verification path.

`FCVT.WU.S` rounds the finite input before checking the unsigned range 0 through 2^32−1. Negative inputs that round to zero are valid (NX if inexact); negative rounded integers outside the range return zero with NV, while positive overflow and NaNs return all ones with NV. Invalid suppresses NX. `FCVT.S.WU` uses the raw unsigned magnitude, including bit 31; rounding can carry the result to exactly 2^32. Both directions use the same five static rounding modes as signed conversion and the resolved committed `frm` for dynamic mode. The 33-bit magnitude, guard, sticky, and retained parity ensure exact boundary checks without host integer overflow. The native 200-vector set covers all rounding modes, signed zeros, edge subnormals, half ties, infinities, NaNs and unsigned high-bit inputs. The physical boot uses both static and dynamic conversions, exact high-bit words, a rounded negative half and independently observed exception flags. Reserved conversion selectors remain illegal.

## Standalone binary32 division

Normalize both finite nonzero operands to 24-bit significands and unbiased
exponents. Subnormal inputs are normalized by shifting their significand
and decrementing the exponent together. For normalized magnitudes A/B,
double A and decrement the exponent difference if A < B; the resulting
ratio lies in [1,2). Normal results retain floor(A × 2^23 / B). The
restoring division emits the exact remainder alongside the quotient.

Tiny results are instead quantized directly in units of 2^-149. With an
unbiased ratio exponent E, divide A × 2^(E+149) by B when E+149 is
nonnegative. For E+149 = -1 the ratio is at least half an output unit;
for smaller exponents it is strictly below half. No intermediate normal
rounding occurs. Compare twice the remainder against B, with retained
parity for nearest-even; directed modes use the result sign and nonzero
remainder. Rounded minimum normal is not tiny. Overflow selects infinity
or maximum finite according to the rounding mode. Canonical NaN is invalid
only for signaling inputs, 0/0 and infinity/infinity; finite nonzero
divided by zero sets DZ and returns signed infinity.

The 48-bit restoring loop maintains remainder < B after every quotient
bit, and its 25-bit temporary holds 2 × remainder + next bit without
overflow. This bounded combinational path shares the existing registered
tag/flush interface. Synthesis timing and area are not established.
The native literal suite checks 82 pairs across five rounding modes
against independent exact rational comparisons between adjacent binary32
encodings. `python3 tools/harness/test_fpu_division_oracle.py` independently recomputes every committed literal using exact Python fractions and checks each operand pair has all five modes. `make check` runs it automatically before native simulation; the physical boot program checks committed rounding and flags,
with default ISA capability unchanged. Later sections specify the
separately verified square-root and fused paths; full F conformance
remains outside the verified contract.

## Standalone binary32 square root

For positive finite input, normalize A × 2^(E−23), where A has 24 bits.
For odd E, double A and decrement E; the square-root exponent is now E/2.
The desired retained significand is floor(sqrt(A × 2^23)), with exact
48-bit integer radicand N. The restoring radix-4 loop consumes two bits
at a time. If the partial prefix is q²+r with 0≤r<2q+1, appending a base-4
digit d gives (2q)²+(4r+d). Trial 4q+1 is the extra square contribution
of appending root bit one. Subtract it when permitted; otherwise append
zero. Induction gives N=q²+r with 0≤r<2q+1 after exactly 24 iterations.

Compare 4r with 4q+1 to decide whether sqrt(N) exceeds q+1/2. Equality is
impossible for integers, so RNE and RMM agree. RUP increments for any
nonzero r; RDN and RTZ truncate positive finite results. Every finite
positive binary32 square root is normal, so it cannot raise OF or UF.
Exact roots raise no flags, negative zero is preserved, negative nonzero
inputs including negative infinity raise NV, and signaling NaNs raise NV.

The independent rational Python checker compares the source to squares
of adjacent exact binary32 magnitudes and their exact midpoint rather
than implementing a restoring root. The native 270 controls include
five rounding modes across 54 inputs; physical retirement exercises
dynamic RDN, static RUP, exact roots, signed zero and invalid negative
inputs. Timing and area of the combinational datapath are not established.

## Exact single-round fused binary32 arithmetic

Finite binary32 values are signed integers in units of 2^-149. A normal
significand has 24 bits, shifted by the biased exponent minus one;
subnormal significands use shift zero. The exact product therefore has at
most 554 bits in units of 2^-298, while the addend in those same units has
at most 426 bits. A 556-bit unsigned magnitude accumulator with explicit
sign handles their addition or cancellation without dropping any bits.

The four R4 instructions select product and addend signs before the
sum. A zero times infinity is invalid even with a quiet NaN addend;
signaling NaNs and opposing infinite contributions raise NV. A finite
exact cancellation yields negative zero only under RDN unless both
effective inputs are zeros of the same sign. For nonzero magnitude with
leading bit L, the unbiased exponent is L−298. Normal results retain
24 significand bits, while tiny results round directly at bit 149,
the 2^-149 subnormal unit. Guard and sticky bits below the retained
integer select the neighbor once, including carries, directed overflow
and tininess after rounding. No intermediate product rounding occurs.

This implementation favors a transparent exact reference datapath over
area or critical-path claims. The 640 literal controls (32 triples,
four sign variants and five rounding modes) are independently validated
using exact rational arithmetic in the standard make check. The R4
decoder uses three distinct floating register operands, rejects nonzero
format and reserved modes, and resolves dynamic mode at dispatch through
the existing committed frm/FS machinery. The RAT carries source three,
including same-cycle forwarding and CDB readiness; the eleventh PRF port
uses the same bypass rule. The physical BRAM program distinguishes fused
from separate multiplication/addition using
(1+2^-23)(1−2^-23)−1 = −2^-46 exactly. It also checks each sign variant,
an actual third-source dependency and unchanged MISA. This is not a
complete F conformance, silicon timing, or full throughput claim.
