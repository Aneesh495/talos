#!/usr/bin/env python3
"""
Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
Verification Harness: Automated Regression Runner and Test Orchestrator
"""

import sys
import os
import argparse
import shutil
import subprocess
import tempfile
import time
import json
from pathlib import Path

# Color terminal formatting
GREEN = "\033[92m"
RED = "\033[91m"
YELLOW = "\033[93m"
CYAN = "\033[96m"
BOLD = "\033[1m"
RESET = "\033[0m"

UNIT_TESTS = [
    {"name": "tb_talos_committed_ras", "description": "Physical nested calls and committed return-stack links", "vhd": "sim/tb_talos_committed_ras.vhd", "category": "unit"},
    {"name": "tb_talos_front_ras", "description": "Return-stack prediction acceptance under fetch and refill stalls", "vhd": "sim/tb_talos_front_ras.vhd", "category": "unit"},
    {"name": "tb_talos_icache", "description": "Instruction cache redirect ownership and malformed refill rejection", "vhd": "sim/tb_talos_icache.vhd", "category": "unit"},
    {"name": "tb_talos_fp_memory_fault", "description": "Physical FP memory FS and alignment exceptions", "vhd": "sim/tb_talos_fp_memory_fault.vhd", "category": "unit"},
    {"name": "tb_talos_fp_boot", "description": "Physical BRAM scalar FP and precise FP traps", "vhd": "sim/tb_talos_fp_boot.vhd", "category": "unit"},
    {"name": "tb_talos_boot", "description": "ROM redirect and physical BRAM instruction retirement", "vhd": "sim/tb_talos_boot.vhd", "category": "unit"},
    {"name": "tb_talos_irq", "description": "Machine interrupt qualification and cause encoding", "vhd": "sim/tb_talos_irq.vhd", "category": "unit"},
    {"name": "tb_talos_irq_boot", "description": "Physical BRAM timer interrupt and committed store boundary", "vhd": "sim/tb_talos_irq_boot.vhd", "category": "unit"},
    {"name": "tb_talos_decode_operands", "description": "Literal RV32 integer and CSR architectural source roles", "vhd": "sim/tb_talos_decode_operands.vhd", "category": "unit"},
    {"name": "tb_talos_branch_squash", "description": "Physical older branch squashes a resolved younger jump", "vhd": "sim/tb_talos_branch_squash.vhd", "category": "unit"},
    {"name": "tb_talos_irq_branch", "description": "Physical BRAM external interrupt after taken-branch recovery", "vhd": "sim/tb_talos_irq_branch.vhd", "category": "unit"},
    {"name": "tb_talos_irq_csr", "description": "Physical BRAM software interrupt after serialized CSR write", "vhd": "sim/tb_talos_irq_csr.vhd", "category": "unit"},
    {"name": "tb_talos_access_fault", "description": "Physical BRAM architectural load/store access fault and resumed retirement", "vhd": "sim/tb_talos_access_fault.vhd", "category": "unit"},
    {"name": "tb_talos_load_alignment", "description": "Physical BRAM precise load alignment traps and aligned controls", "vhd": "sim/tb_talos_load_alignment.vhd", "category": "unit"},
    {"name": "tb_talos_integer_illegal", "description": "Physical reserved integer encodings trap precisely", "vhd": "sim/tb_talos_integer_illegal.vhd", "category": "unit"},
    {"name": "tb_talos_instruction_alignment", "description": "Physical BRAM taken instruction-address traps and aligned controls", "vhd": "sim/tb_talos_instruction_alignment.vhd", "category": "unit"},
    {"name": "tb_talos_instruction_access_fault", "description": "Physical BRAM instruction fetch DECERR and resumed execution", "vhd": "sim/tb_talos_instruction_access_fault.vhd", "category": "unit"},
    {"name": "tb_talos_branch_history", "description": "Physical conditional branch history checkpoints and two-lane fetch", "vhd": "sim/tb_talos_branch_history.vhd", "category": "unit"},
    {"name": "tb_talos_fence", "description": "Physical FENCE local load and store ordering", "vhd": "sim/tb_talos_fence.vhd", "category": "unit"},
    {"name": "tb_talos_memory", "description": "Physical BRAM store, dirty eviction and dependent reload", "vhd": "sim/tb_talos_memory.vhd", "category": "unit"},
    {"name": "tb_talos_xbar", "description": "SoC address ownership, ROM read burst and decode errors", "vhd": "sim/tb_talos_xbar.vhd", "category": "unit"},
    {"name": "tb_talos_bram", "description": "SoC BRAM burst ownership and synchronous readback", "vhd": "sim/tb_talos_bram.vhd", "category": "unit"},
    {"name": "tb_talos_writeback", "description": "Dirty victim burst data and independent AXI write handshakes", "vhd": "sim/tb_talos_writeback.vhd", "category": "unit"},
    {"name": "tb_talos_axi_read", "description": "AXI read ownership and stalled-burst handshakes", "vhd": "sim/tb_talos_axi_read.vhd", "category": "unit"},
    {
        "name": "tb_talos_pkg",
        "description": "Microarchitectural package definitions, constants, and record types",
        "vhd": "sim/tb_talos_pkg.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_fifo",
        "description": "Generic synchronous FIFO with almost-full and almost-empty thresholds",
        "vhd": "sim/tb_talos_fifo.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_alu",
        "description": "Dual ALU units, arithmetic, shifts, logic, and comparison operations",
        "vhd": "sim/tb_talos_alu.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_muldiv",
        "description": "Radix-4 Booth multiplier and non-restoring iterative integer divider",
        "vhd": "sim/tb_talos_muldiv.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_fpu",
        "description": "IEEE-754 single precision floating-point adder, multiplier, converter",
        "vhd": "sim/tb_talos_fpu.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_bpred",
        "description": "Gshare branch predictor, BTB, and RAS return address stack repair",
        "vhd": "sim/tb_talos_bpred.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_rename",
        "description": "Speculative RAT, Free List allocation, and Checkpoint restore engine",
        "vhd": "sim/tb_talos_rename.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_rs",
        "description": "Distributed reservation stations, tag matching, and CDB snooping",
        "vhd": "sim/tb_talos_rs.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_rob",
        "description": "32-entry circular Reorder Buffer in-order commit and exception handling",
        "vhd": "sim/tb_talos_rob.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_lsq",
        "description": "Load Queue, Store Queue, and speculative store-to-load byte forwarding",
        "vhd": "sim/tb_talos_lsq.vhd",
        "category": "unit"
    },
    {
        "name": "tb_talos_dcache",
        "description": "4-way set-associative non-blocking L1 data cache and MSHR controller",
        "vhd": "sim/tb_talos_dcache.vhd",
        "category": "unit"
    }
]

INTEGRATION_TESTS = [
    {
        "name": "tb_talos_core",
        "description": "Dual-issue out-of-order CPU core instruction execution and branch recovery",
        "vhd": "sim/tb_talos_core.vhd",
        "category": "integration"
    },
    {
        "name": "tb_talos_soc",
        "description": "Top-level SoC integration: AXI4 crossbar, Boot ROM, BRAM, UART, and CLINT",
        "vhd": "sim/tb_talos_soc.vhd",
        "category": "integration"
    }
]

def run_nvc_test(test, nvc, verbose=False):
    start_time = time.time()
    vhd_path = test["vhd"]
    if not os.path.exists(vhd_path):
        return {
            "name": test["name"],
            "status": "SKIP",
            "time_ms": 0,
            "message": f"File {vhd_path} not found"
        }

    # Analyze testbench
    cmd_a = [*nvc, "-a", vhd_path]
    res_a = subprocess.run(cmd_a, capture_output=True, text=True)
    if res_a.returncode != 0:
        return {
            "name": test["name"],
            "status": "FAIL",
            "time_ms": (time.time() - start_time) * 1000,
            "message": f"Analysis failed:\n{res_a.stderr or res_a.stdout}"
        }

    # Elaborate
    cmd_e = [*nvc, "-e", test["name"]]
    res_e = subprocess.run(cmd_e, capture_output=True, text=True)
    if res_e.returncode != 0:
        return {
            "name": test["name"],
            "status": "FAIL",
            "time_ms": (time.time() - start_time) * 1000,
            "message": f"Elaboration failed:\n{res_e.stderr or res_e.stdout}"
        }

    # Run simulation
    # The physical-memory fixture preloads seven independent data lines over
    # AXI, then has its own 2400-cycle retirement deadline inside simulation.
    stop_time = "60us" if test["name"] == "tb_talos_fpu" else "40us" if test["name"] in {"tb_talos_fp_boot", "tb_talos_fp_memory_fault", "tb_talos_boot", "tb_talos_irq_boot", "tb_talos_irq_branch", "tb_talos_branch_squash", "tb_talos_irq_csr", "tb_talos_load_alignment", "tb_talos_instruction_alignment", "tb_talos_integer_illegal", "tb_talos_instruction_access_fault", "tb_talos_branch_history"} else ("30us" if test["name"] in {"tb_talos_memory", "tb_talos_fence"} else "10us")
    cmd_r = [*nvc, "-r", f"--stop-time={stop_time}", test["name"]]
    res_r = subprocess.run(cmd_r, capture_output=True, text=True)
    elapsed_ms = (time.time() - start_time) * 1000

    output = (res_r.stdout + "\n" + res_r.stderr).strip()
    pass_marker = f"[PASS] {test['name']} "
    if res_r.returncode == 0 and pass_marker in output and "ERROR" not in output.upper():
        summary = ""
        if test["name"] == "tb_talos_core":
            summary = "\n".join(line for line in output.splitlines() if "Retired x" in line)
        elif test["name"] in {"tb_talos_fp_boot", "tb_talos_fp_memory_fault"}:
            summary = "\n".join(line for line in output.splitlines() if "Physical FP " in line or pass_marker in line)
        elif test["name"] == "tb_talos_boot":
            summary = "\n".join(line for line in output.splitlines() if "Boot " in line or pass_marker in line)
        elif test["name"] in {"tb_talos_irq_boot", "tb_talos_irq_branch", "tb_talos_irq_csr"}:
            summary = "\n".join(line for line in output.splitlines() if "Physical IRQ" in line or pass_marker in line)
        elif test["name"] == "tb_talos_integer_illegal":
            summary = "\n".join(line for line in output.splitlines() if "Illegal-encoding retired" in line or pass_marker in line)
        elif test["name"] == "tb_talos_branch_squash":
            summary = "\n".join(line for line in output.splitlines() if "Physical squash" in line or pass_marker in line)
        elif test["name"] in {"tb_talos_memory", "tb_talos_fence"}:
            summary = "\n".join(line for line in output.splitlines() if "Memory retired" in line or "Fence retired" in line or "Physical " in line or pass_marker in line)
        elif test["name"] in {"tb_talos_writeback", "tb_talos_bram", "tb_talos_xbar", "tb_talos_icache"}:
            summary = "\n".join(line for line in output.splitlines() if pass_marker in line)
        return {
            "name": test["name"],
            "status": "PASS",
            "time_ms": elapsed_ms,
            "message": output if verbose else summary
        }
    else:
        return {
            "name": test["name"],
            "status": "FAIL",
            "time_ms": elapsed_ms,
            "message": output or f"Simulation ended before reporting {pass_marker.strip()}"
        }

def run_suite(tests, nvc, verbose=False):
    passed = 0
    failed = 0
    skipped = 0
    results = []

    print(f"\n{BOLD}{CYAN}=== Talos Microarchitecture Verification Regression ==={RESET}\n")

    for t in tests:
        res = run_nvc_test(t, nvc, verbose)
        results.append(res)
        name_str = f"{t['name']:<18}"
        desc_str = f"{t['description'][:52]:<54}"

        if res["status"] == "PASS":
            passed += 1
            status_str = f"{GREEN}[PASS]{RESET}"
            time_str = f"({res['time_ms']:.1f} ms)"
            print(f"  {status_str} {name_str} {desc_str} {time_str}")
            if res["message"]:
                for line in res["message"].splitlines():
                    print(f"         {line}")
        elif res["status"] == "SKIP":
            skipped += 1
            status_str = f"{YELLOW}[SKIP]{RESET}"
            print(f"  {status_str} {name_str} {desc_str} {res['message']}")
        else:
            failed += 1
            status_str = f"{RED}[FAIL]{RESET}"
            time_str = f"({res['time_ms']:.1f} ms)"
            print(f"  {status_str} {name_str} {desc_str} {time_str}")
            print(f"\n{RED}Error details for {t['name']}:{RESET}")
            lines = res["message"].splitlines()
            excerpt = lines if len(lines) <= 100 else lines[:5] + ["..."] + lines[-95:]
            for line in excerpt:
                print(f"    {line}")
            print()

    total = passed + failed + skipped
    print(f"\n{BOLD}------------------------------------------------------------{RESET}")
    print(f"Regression Summary: {passed}/{total} Passed, {failed} Failed, {skipped} Skipped.")
    if failed == 0:
        print(f"{GREEN}{BOLD}Result: 100% PASS RATE - VERIFICATION CLEAN{RESET}\n")
    else:
        print(f"{RED}{BOLD}Result: REGRESSION FAILED{RESET}\n")

    return failed == 0

def main():
    parser = argparse.ArgumentParser(description="Talos Verification Regression Runner")
    parser.add_argument("--suite", choices=["unit", "integration", "all"], default="all",
                        help="Verification suite category to execute")
    parser.add_argument("--verbose", "-v", action="store_true",
                        help="Display detailed simulation outputs")
    parser.add_argument("--filter", type=str, default="",
                        help="Filter tests by name substring")
    args = parser.parse_args()

    tests = []
    if args.suite in ("unit", "all"):
        tests.extend(UNIT_TESTS)
    if args.suite in ("integration", "all"):
        tests.extend(INTEGRATION_TESTS)

    if args.filter:
        tests = [t for t in tests if args.filter in t["name"]]

    if not tests:
        parser.error("no testbenches match the requested suite and filter")

    simulator = shutil.which("nvc")
    if simulator is None:
        parser.error("nvc is required to run the VHDL testbenches")

    repo_root = Path(__file__).resolve().parents[2]
    os.chdir(repo_root)
    with tempfile.TemporaryDirectory(prefix="talos-nvc-") as library:
        nvc = [simulator, "--std=2008", f"--work=work:{Path(library) / 'work'}"]
        rtl = subprocess.run([*nvc, "-a", "-f", "tools/harness/rtl.f"])
        if rtl.returncode != 0:
            sys.exit("Talos RTL analysis failed")
        success = run_suite(tests, nvc, args.verbose)
    sys.exit(0 if success else 1)

if __name__ == "__main__":
    main()
