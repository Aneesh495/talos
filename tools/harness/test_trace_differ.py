"""CLI regressions for trace comparison."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("trace_differ.py")
NOP = "[ 1] PC=0x80000000 INSTR=0x00000013 nop\n"
TRUNCATED = "[ 2] PC=0x80000004 INSTR=truncated\n"


class TraceDifferTests(unittest.TestCase):
    def compare(self, rtl, golden):
        with tempfile.TemporaryDirectory() as tmp:
            rtl_path = Path(tmp, "rtl.trace")
            golden_path = Path(tmp, "golden.trace")
            rtl_path.write_text(rtl, encoding="utf-8")
            golden_path.write_text(golden, encoding="utf-8")
            return subprocess.run(
                [sys.executable, str(SCRIPT), "--rtl-trace", str(rtl_path),
                 "--golden-trace", str(golden_path)],
                capture_output=True, text=True, check=False,
            )

    def test_malformed_commit_cannot_disappear(self):
        for rtl, golden, filename in (
            (NOP + TRUNCATED, NOP, "rtl.trace"),
            (NOP, NOP + TRUNCATED, "golden.trace"),
        ):
            with self.subTest(filename=filename):
                result = self.compare(rtl, golden)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(f"{filename}:2: malformed commit record", result.stderr)

    def test_corrupt_commit_cycle_and_disassembly_cannot_disappear(self):
        for bad in ("[broken] PC=0x80000004 INSTR=0x00000013 nop",
                    "[] PC=0x80000004 INSTR=0x00000013 nop",
                    "[ x] PC=0x80000004 INSTR=0x00000013 nop",
                    "[ 2] PC=0x80000004 INSTR=0x00000013    "):
            with self.subTest(bad=bad):
                result = self.compare(NOP + bad + "\n", NOP)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("rtl.trace:2: malformed commit record", result.stderr)

    def test_out_of_range_rv32_record_cannot_match_itself(self):
        for bad in (
            "[ 2] PC=0x100000000 INSTR=0x00000013 nop",
            "[ 2] PC=0x80000004 INSTR=0x100000000 nop",
            "[ 2] PC=0x80000004 INSTR=0x00000013 nop a0=0x100000000",
            "[ 2] PC=0x80000004 INSTR=0x00000013 nop [MEM 0x100000000=00000001]",
            "[ 2] PC=0x80000004 INSTR=0x00000013 nop [MEM 0x80001000=100000000]",
        ):
            with self.subTest(bad=bad):
                trace = NOP + bad + "\n"
                result = self.compare(trace, trace)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("rtl.trace:2: RV32 field out of range", result.stderr)

    def test_cycle_order_is_nondecreasing_with_dual_retirement_allowed(self):
        second = "[ 1] PC=0x80000004 INSTR=0x00000013 nop\n"
        third = "[ 2] PC=0x80000008 INSTR=0x00000013 nop\n"
        valid = NOP + second + third
        self.assertEqual(self.compare(valid, valid).returncode, 0)
        backward = valid + "[ 1] PC=0x8000000c INSTR=0x00000013 nop\n"
        result = self.compare(backward, backward)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("rtl.trace:4: commit cycle moved backward", result.stderr)

    def test_maximum_rv32_fields_remain_valid(self):
        trace = "[ 1] PC=0xffffffff INSTR=0xffffffff nop a0=0xffffffff [MEM 0xffffffff=ffffffff]\n"
        self.assertEqual(self.compare(trace, trace).returncode, 0)

    def test_partial_cli_invocation_is_not_a_self_test(self):
        with tempfile.TemporaryDirectory() as tmp:
            # A valid, harmless stand-in distinguishes wrong argument handling
            # from a missing emulator tool.
            emulator = Path(tmp, "bin", "talos_emu")
            emulator.parent.mkdir()
            emulator.write_text("#!/bin/sh\ntouch emulator-invoked\n", encoding="utf-8")
            emulator.chmod(0o755)
            for option in ("--rtl-trace", "--golden-trace", "--elf"):
                with self.subTest(option=option):
                    result = subprocess.run(
                        [sys.executable, str(SCRIPT), option, "not-opened"], cwd=tmp,
                        capture_output=True, text=True, check=False,
                    )
                    self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                    self.assertIn("--rtl-trace and either --golden-trace or --elf", result.stderr)
                    self.assertNotIn("self-test", result.stdout)
            self.assertFalse(Path(tmp, "emulator-invoked").exists())

    def test_generated_trace_is_private_to_the_invocation(self):
        import os

        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            scratch = root / "scratch"
            scratch.mkdir()
            rtl = root / "rtl.trace"
            rtl.write_text(NOP, encoding="utf-8")
            fixture = root / "fixed.elf"
            fixture.touch()
            emulator = root / "bin" / "talos_emu"
            emulator.parent.mkdir()
            emulator.write_text(
                f"#!{sys.executable}\n"
                "from pathlib import Path\nimport sys\n"
                "target = Path(sys.argv[sys.argv.index('--trace-file') + 1])\n"
                "with Path('paths').open('a') as f: print(target, file=f)\n"
                f"target.write_text({NOP!r}, encoding='utf-8')\n", encoding="utf-8",
            )
            emulator.chmod(0o700)
            env = dict(os.environ, TMPDIR=str(scratch))
            for _ in range(2):
                run = subprocess.run(
                    [sys.executable, str(SCRIPT), "--rtl-trace", str(rtl), "--elf", str(fixture)],
                    cwd=root, env=env, capture_output=True, text=True, timeout=10,
                )
                self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            paths = [Path(x) for x in (root / "paths").read_text().splitlines()]
            self.assertEqual(len(set(paths)), 2)
            self.assertTrue(all(path.is_relative_to(scratch) for path in paths))
            self.assertFalse(any(path.exists() for path in paths))

    def test_golden_file_and_elf_cannot_be_combined(self):
        result = subprocess.run(
            [sys.executable, str(SCRIPT), "--rtl-trace", "not-opened",
             "--golden-trace", "also-not-opened", "--elf", "not-run"],
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("not allowed with", result.stderr)

    def test_no_arguments_keeps_the_makefile_smoke(self):
        result = subprocess.run(
            [sys.executable, str(SCRIPT)], capture_output=True, text=True, check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("self-test", result.stdout)

    def test_comment_and_banner_are_not_commit_records(self):
        result = self.compare("# a trace\n=== banner ===\n\n" + NOP, NOP)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("All 1 instructions", result.stdout)


if __name__ == "__main__":
    unittest.main()
