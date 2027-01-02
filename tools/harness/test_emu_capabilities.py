#!/usr/bin/env python3
"""Exercise the emulator's advertised ISA using an independent literal program."""
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
EMU = ROOT / "bin" / "talos_emu"
BASE = 0x80000000
EXIT = [0x800010B7, 0x00100113, 0x0020A023]


def execute(words, *arguments):
    with tempfile.TemporaryDirectory() as name:
        image = Path(name) / "program.bin"
        image.write_bytes(struct.pack("<" + "I" * len(words), *words))
        result = subprocess.run(
            [str(EMU), "--bin", str(image), "--trace", "--max-cycles", "300", *arguments],
            capture_output=True, text=True, timeout=10,
        )
        if result.returncode != 0:
            raise AssertionError(result.stdout + result.stderr)
        return result.stdout


def destination(trace, offset):
    pattern = rf"PC=0x{BASE + offset:08x} .*?=0x([0-9a-f]+)\s*$"
    matches = re.findall(pattern, trace, flags=re.MULTILINE | re.IGNORECASE)
    if len(matches) != 1:
        raise AssertionError(f"Expected one destination at {offset:#x}:\n{trace}")
    return int(matches[0], 16)


class MachineCapabilities(unittest.TestCase):
    def test_fixed_misa_read_write_set_clear(self):
        trace = execute([
            0x301023F3, 0x30101473, 0x301FE4F3, 0x301FF573, 0x301025F3, *EXIT,
        ])
        for offset in range(0, 20, 4):
            self.assertEqual(destination(trace, offset), 0x40001100)

    def test_default_fp_execution_traps(self):
        # Establish an aligned handler, then try each unsupported extension
        # operation. The handler reads mcause and mepc before exiting.
        for word in (0x002081D3, 0x0000A287, 0x0050A227, 0x003021F3,
                     0x002021F3, 0x001021F3, 0x00000043, 0x00000001):
            with self.subTest(word=f"{word:08x}"):
                words = [
                    0x800000B7, 0x04008693, 0x30569073, word, *EXIT,
                ]
                words.extend([0x00000013] * (16 - len(words)))
                words.extend([0x342028F3, 0x34102973, *EXIT])
                trace = execute(words)
                self.assertEqual(destination(trace, 64), 2)
                self.assertEqual(destination(trace, 68), BASE + 12)

    def test_experimental_fp_reference_is_explicit(self):
        trace = execute([0x301023F3, 0x002081D3, *EXIT], "--experimental-fp")
        self.assertEqual(destination(trace, 0), 0x40001100)
        self.assertEqual(destination(trace, 4), 0)


if __name__ == "__main__":
    unittest.main()
