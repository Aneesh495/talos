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
