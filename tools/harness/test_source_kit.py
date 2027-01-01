"""Source archive controls with a temporary, synthetic Git repository."""
import gzip
import io
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

from source_kit import build


class SourceKitTests(unittest.TestCase):
    def git(self, root, *args):
        subprocess.run(["git", "-C", str(root), *args], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def test_exact_committed_tree_deterministic_modes_and_no_dirty_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "source"
            root.mkdir()
            self.git(root, "init", "-q")
            self.git(root, "config", "user.name", "Synthetic fixture")
            self.git(root, "config", "user.email", "fixture@example.invalid")
            (root / "a.txt").write_bytes(b"committed\n")
            (root / "run.sh").write_bytes(b"#!/bin/sh\nexit 0\n")
            (root / "run.sh").chmod(0o755)
            self.git(root, "add", "a.txt", "run.sh")
            self.git(root, "commit", "-qm", "literal fixture")
            (root / "a.txt").write_bytes(b"dirty\n")
            (root / "untracked.txt").write_bytes(b"untracked")
            a = Path(directory) / "a" / "talos-source.tar.gz"
            b = Path(directory) / "b" / "talos-source.tar.gz"
            self.assertEqual(build(root, a), build(root, b))
            self.assertEqual(a.read_bytes(), b.read_bytes())
            with tarfile.open(fileobj=io.BytesIO(gzip.decompress(a.read_bytes()))) as archive:
                self.assertEqual({m.name for m in archive if m.isfile()},
                                 {"talos/a.txt", "talos/run.sh"})
                self.assertEqual(archive.extractfile("talos/a.txt").read(), b"committed\n")
                self.assertEqual(archive.getmember("talos/run.sh").mode, 0o755)

    def test_export_ignore_cannot_silently_drop_tracked_file(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.git(root, "init", "-q")
            self.git(root, "config", "user.name", "Synthetic fixture")
            self.git(root, "config", "user.email", "fixture@example.invalid")
            (root / "missing.txt").write_text("tracked")
            (root / ".gitattributes").write_text("missing.txt export-ignore\n")
            self.git(root, "add", ".gitattributes", "missing.txt")
            self.git(root, "commit", "-qm", "literal fixture")
            output = root / "kit.tar.gz"
            with self.assertRaisesRegex(ValueError, "omitted tracked files"):
                build(root, output)
            self.assertFalse(output.exists())


if __name__ == "__main__":
    unittest.main()
