# Instruction access faults

An owned instruction-cache refill returning an AXI error must not retry forever. Carry the faulting fetch PC through the pipeline and retire the exception in program order. Earlier instructions, including the link register of an aligned jump, may retire normally; the failed fetch itself must not write a destination. Redirected refill responses are drained without delivering an exception for the abandoned path.

The physical CPU regression jumps to an unmapped address, checks cause 1, mepc and mtval, resumes through the trap handler, and counts failed fetch traffic. This covers the tested instruction-access error path, not every possible AXI protocol violation or platform mapping.
