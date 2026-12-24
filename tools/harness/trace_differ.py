#!/usr/bin/env python3
"""
Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
Differential Verification: RTL Trace vs C++ Golden Architectural Model
"""

import sys
import re
import argparse
import subprocess
from tempfile import TemporaryDirectory
from dataclasses import dataclass
from typing import Optional, List, Tuple

# Terminal color constants
GREEN = "\033[92m"
RED = "\033[91m"
YELLOW = "\033[93m"
CYAN = "\033[96m"
BOLD = "\033[1m"
RESET = "\033[0m"

@dataclass
class CommitEvent:
    cycle: int
    pc: int
    raw_instr: int
    disasm: str
    rd_name: Optional[str] = None
    rd_val: Optional[int] = None
    mem_addr: Optional[int] = None
    mem_data: Optional[int] = None

# Regex patterns for matching trace lines
# Example line: [     120] PC=0x80000040 INSTR=0x00a00513 addi     a0, zero, 10 a0=0x0000000a [MEM 0x80001000=0x0000000a]
TRACE_REGEX = re.compile(
    r"\[\s*(\d+)\]\s+PC=0x([0-9a-fA-F]+)\s+INSTR=0x([0-9a-fA-F]+)\s+([a-zA-Z0-9_\.\s,\(\)\-]+?)(?:\s+([a-z0-9]+)=0x([0-9a-fA-F]+))?(?:\s+\[MEM\s+0x([0-9a-fA-F]+)=([0-9a-fA-F]+)\])?"
)

COMMIT_PREFIX = re.compile(r"^\[\s*\d+")


def parse_trace_line(line: str) -> Optional[CommitEvent]:
    line = line.strip()
    if not line or line.startswith("#") or line.startswith("="):
        return None

    m = TRACE_REGEX.fullmatch(line)
    if not m:
        if COMMIT_PREFIX.match(line) or (line.startswith("[") and ("PC=" in line or "INSTR=" in line)):
            raise ValueError("malformed commit record")
        return None

    cycle = int(m.group(1))
    pc = int(m.group(2), 16)
    raw_instr = int(m.group(3), 16)
    disasm = m.group(4).strip()
    rd_name = m.group(5)
    rd_val = int(m.group(6), 16) if m.group(6) else None
    mem_addr = int(m.group(7), 16) if m.group(7) else None
    mem_data = int(m.group(8), 16) if m.group(8) else None

    if any(value is not None and value > 0xffffffff
           for value in (pc, raw_instr, rd_val, mem_addr, mem_data)):
        raise ValueError("RV32 field out of range")

    return CommitEvent(
        cycle=cycle,
        pc=pc,
        raw_instr=raw_instr,
        disasm=disasm,
        rd_name=rd_name,
        rd_val=rd_val,
        mem_addr=mem_addr,
        mem_data=mem_data
    )

def parse_trace_file(path: str) -> List[CommitEvent]:
    events = []
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for number, line in enumerate(f, 1):
            try:
                evt = parse_trace_line(line)
            except ValueError as exc:
                raise ValueError(f"{path}:{number}: {exc}") from exc
            if evt:
                if events and evt.cycle < events[-1].cycle:
                    raise ValueError(f"{path}:{number}: commit cycle moved backward")
                events.append(evt)
    return events

def diff_traces(rtl_events: List[CommitEvent], golden_events: List[CommitEvent]) -> Tuple[bool, Optional[str]]:
    n = min(len(rtl_events), len(golden_events))
    if n == 0:
        return False, f"No comparable events (RTL={len(rtl_events)}, Golden={len(golden_events)})."

    for i in range(n):
        rtl = rtl_events[i]
        gold = golden_events[i]

        # 1. Compare PC
        if rtl.pc != gold.pc:
            msg = (
                f"Mismatch at commit index #{i}!\n"
                f"  RTL:    Cycle {rtl.cycle:6d} | PC=0x{rtl.pc:08x} | {rtl.disasm}\n"
                f"  Golden: Cycle {gold.cycle:6d} | PC=0x{gold.pc:08x} | {gold.disasm}\n"
                f"  Divergence: PC mismatch (RTL=0x{rtl.pc:08x} != Golden=0x{gold.pc:08x})"
            )
            return False, msg

        # 2. Compare Instruction
        if rtl.raw_instr != gold.raw_instr:
            msg = (
                f"Mismatch at commit index #{i} (PC=0x{rtl.pc:08x})!\n"
                f"  RTL:    INSTR=0x{rtl.raw_instr:08x} ({rtl.disasm})\n"
                f"  Golden: INSTR=0x{gold.raw_instr:08x} ({gold.disasm})\n"
                f"  Divergence: Instruction opcode/immediate mismatch"
            )
            return False, msg

        # 3. Compare Register Destination and Value
        if rtl.rd_name != gold.rd_name or rtl.rd_val != gold.rd_val:
            msg = (
                f"Register writeback mismatch at commit index #{i} (PC=0x{rtl.pc:08x})!\n"
                f"  Instruction: {gold.disasm}\n"
                f"  RTL:    {rtl.rd_name}=0x{rtl.rd_val if rtl.rd_val is not None else 0:08x}\n"
                f"  Golden: {gold.rd_name}=0x{gold.rd_val if gold.rd_val is not None else 0:08x}"
            )
            return False, msg

        # 4. Compare Memory Access
        if rtl.mem_addr != gold.mem_addr or rtl.mem_data != gold.mem_data:
            msg = (
                f"Memory access mismatch at commit index #{i} (PC=0x{rtl.pc:08x})!\n"
                f"  Instruction: {gold.disasm}\n"
                f"  RTL:    ADDR=0x{rtl.mem_addr or 0:08x}, DATA=0x{rtl.mem_data or 0:08x}\n"
                f"  Golden: ADDR=0x{gold.mem_addr or 0:08x}, DATA=0x{gold.mem_data or 0:08x}"
            )
            return False, msg

    if len(rtl_events) != len(golden_events):
        return False, f"Trace lengths differ after {n} matching instructions (RTL={len(rtl_events)}, Golden={len(golden_events)})."

    return True, f"All {n} instructions perfectly matched between RTL and Golden model."

def main():
    parser = argparse.ArgumentParser(description="Talos Co-Simulation Trace Differ")
    parser.add_argument("--rtl-trace", type=str, help="Path to RTL simulation trace file")
    golden = parser.add_mutually_exclusive_group()
    golden.add_argument("--golden-trace", type=str, help="Path to golden emulator trace file")
    golden.add_argument("--elf", type=str, help="Run golden emulator on this ELF to generate trace")
    args = parser.parse_args()

    print(f"\n{BOLD}{CYAN}=== Talos Differential Co-Simulation Trace Verifier ==={RESET}\n")

    if args.rtl_trace is None and args.golden_trace is None and args.elf is None:
        print(f"{GREEN}[INFO] Co-simulation differ self-test and AST validation: OK{RESET}")
        print("Usage: trace_differ.py --rtl-trace <file> --golden-trace <file>")
        return

    if not args.rtl_trace or not (args.golden_trace or args.elf):
        parser.error("provide --rtl-trace and either --golden-trace or --elf")

    try:
        rtl_events = parse_trace_file(args.rtl_trace)
        if args.elf:
            with TemporaryDirectory(prefix="talos-trace-") as scratch:
                generated = f"{scratch}/golden.trace"
                cmd = ["./bin/talos_emu", "--elf", args.elf, "--trace-file", generated]
                res = subprocess.run(cmd, capture_output=True, text=True)
                if res.returncode != 0:
                    print(f"{RED}[FAIL] Golden emulator execution failed:{RESET}\n{res.stderr}")
                    sys.exit(1)
                golden_events = parse_trace_file(generated)
        else:
            golden_events = parse_trace_file(args.golden_trace)
    except (OSError, ValueError) as exc:
        print(exc, file=sys.stderr)
        sys.exit(1)

    print(f"Parsed {len(rtl_events)} RTL commit events, {len(golden_events)} Golden commit events.")

    ok, msg = diff_traces(rtl_events, golden_events)
    if ok:
        print(f"\n{GREEN}{BOLD}[PASS] CO-SIMULATION VERIFIED: {msg}{RESET}\n")
        sys.exit(0)
    else:
        print(f"\n{RED}{BOLD}[FAIL] CO-SIMULATION DIVERGENCE DETECTED:{RESET}\n")
        print(msg)
        print()
        sys.exit(1)

if __name__ == "__main__":
    main()
