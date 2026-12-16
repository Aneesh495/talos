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

    def test_comment_and_banner_are_not_commit_records(self):
        result = self.compare("# a trace\n=== banner ===\n\n" + NOP, NOP)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("All 1 instructions", result.stdout)


if __name__ == "__main__":
    unittest.main()
