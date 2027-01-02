# Precise handling of reserved integer encodings

Integer instruction decoding distinguishes the actual function tuple rather than
only the primary opcode or one bit of funct7. SLLI accepts the base funct7;
SRLI/SRAI accept base or alternate. Register ALU alternate funct7 is valid only
for SUB and SRA; the separate RV32M funct7 follows its own operation table.
JALR requires funct3 zero. Other reserved combinations in these classes produce
an illegal-instruction token.

A flagged illegal token retains the instruction PC and word, but does not
allocate a destination, read fictitious operands, issue a memory or CSR side
effect, or request branch training. It uses the ALU0 exception-capable issue
path; the ALU1 selector excludes such tokens. The ROB observes the exception
receipt with no destination tag and takes the trap at retirement. The
architectural result is an illegal-instruction cause and the faulting PC, not
the result of executing a nearby valid opcode.

The physical fixture loads literal words through the ROM, AXI crossbar and
BRAM, checks eight misencoded instructions (including already-flagged reserved load/store/branch and the zero word) with preserved x5, handler mcause
and mepc, and resumed valid integer and JALR operations. The fixture also proves reserved memory encodings never enter the memory issue path and reserved branch/JALR never resolve as control flow. The architectural trap count is exactly eight; speculative exception receipts can be discarded and therefore need not equal the retirement count. A separate decoder
oracle covers ten reserved combinations and the existing 15 valid operand-role
controls. The implementation continues to use zero mtval for illegal
instruction receipts. These bounded tests do not establish full ISA conformance
or cover every unsupported extension encoding.
