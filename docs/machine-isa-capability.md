# Machine ISA capability and architectural isolation

The architectural contract is the machine-visible state, not the list of
available execution units. The target remains RV32IMF; current software must
only rely on RV32IM and the implemented machine CSRs. This capability report
is not a full RV32IM conformance certificate.

## Fixed capability mask

The RV32 MXL field is bits 31:30; value 01 encodes a 32-bit machine. Each
extension bit is indexed by its alphabet letter starting at A=0. Thus
I=8 and M=12, giving

```
misa = (1 << 30) | (1 << 8) | (1 << 12) = 0x40001100
```

C=2 is absent because instruction alignment is 32 bits; F=5 is absent
because the architectural rename state contains 32 integer entries, not
independent f0–f31 state, and the machine CSR bank has no fflags, frm or
fcsr. U=20 is absent because the bounded core is machine-mode only.
The former RTL value 0x40001124 included C and F; the C++ reference also
included U (0x40101124). Both now return the same fixed mask. The CSR bank
retains the supported mask when software writes, sets or clears bits;
the fixed machine implementation does not permit arbitrary extension
activation by a MISA write.

## Decode and retirement boundary

OP-FP, LOAD-FP and STORE-FP cannot be safely sent to the existing FPU or
memory path: the rename map would interpret floating-point register numbers
as integer register numbers. Decode emits the normal illegal-instruction
token instead. The common normalization clears architectural source and
destination fields and removes branch, memory and FP effects. The token
retires through the precise machine exception path, without issue to the FP
station or memory reservation station. Unsupported CSR addresses similarly
become illegal before rename; the execution stage still checks CSR support
and read-only restrictions defensively.

The existing standalone FPU hardware and its native directed tests remain
intact. Architectural F requires distinct FP architectural mappings, the
floating-point CSR/exception state, correct operand classes and width and
rounding encodings, and integrated retirement and memory tests before bit F
can be advertised. None of that is claimed by this correction.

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
trace results, including the explicit experimental mode. CI repeats these
tests from a detached exact committed source kit.
