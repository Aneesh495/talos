#!/usr/bin/env python3
"""Create and verify a deterministic source kit from the exact committed tree."""

import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import subprocess
import tarfile
import tempfile


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args])


def sha(data):
    return hashlib.sha256(data).hexdigest()


def write_atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(data)
        name = tmp.name
    try:
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def committed_manifest(root, commit):
    result = {}
    for record in git(root, "ls-tree", "-r", "-z", "--full-tree", commit).split(b"\0"):
        if not record:
            continue
        header, raw_name = record.split(b"\t", 1)
        mode, kind, oid = header.decode("ascii").split()
        name = raw_name.decode("utf-8")
        path = PurePosixPath(name)
        if kind != "blob" or mode not in {"100644", "100755"}:
            raise ValueError(f"Unsupported source-kit object: {name} ({mode}, {kind})")
        if path.is_absolute() or ".." in path.parts or name in result:
            raise ValueError(f"Invalid source-kit member: {name}")
        contents = git(root, "cat-file", "blob", oid)
        result[name] = {
            "path": name, "git_mode": mode, "git_blob": oid,
            "bytes": len(contents), "sha256": sha(contents),
        }
    if not result:
        raise ValueError("Source kit has no tracked files")
    return result


def build(root, output):
    commit = git(root, "rev-parse", "--verify", "HEAD").decode("ascii").strip()
    expected = committed_manifest(root, commit)
    raw = git(root, "-c", "tar.umask=0022", "archive", "--format=tar", "--prefix=talos/", commit)
    members = {}
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as archive:
        for entry in archive:
            if entry.isdir():
                continue
            if not entry.isfile() or not entry.name.startswith("talos/"):
                raise ValueError(f"Unexpected archive object: {entry.name}")
            name = entry.name[6:]
            if name in members or name not in expected:
                raise ValueError(f"Unexpected or duplicate archive member: {name}")
            contents = archive.extractfile(entry).read()
            expected_file = expected[name]
            if (entry.mode & 0o777) != int(expected_file["git_mode"][-3:], 8):
                raise ValueError(f"Source mode mismatch: {name}")
            if len(contents) != expected_file["bytes"] or sha(contents) != expected_file["sha256"]:
                raise ValueError(f"Source bytes mismatch: {name}")
            members[name] = expected_file
    if set(members) != set(expected):
        raise ValueError(f"Archive omitted tracked files: {sorted(set(expected) - set(members))}")
    buffer = io.BytesIO()
    with gzip.GzipFile(filename="", fileobj=buffer, mode="wb", mtime=0) as gz:
        gz.write(raw)
    compressed = buffer.getvalue()
    digest = sha(compressed)
    manifest = {
        "format": "talos-source-kit-v1", "commit": commit, "source_files": len(members),
        "archive_bytes": len(compressed), "archive_sha256": digest,
        "files": [members[name] for name in sorted(members)],
    }
    output = Path(output)
    write_atomic(output, compressed)
    write_atomic(Path(str(output) + ".sha256"), f"{digest}  {output.name}\n".encode("ascii"))
    write_atomic(Path(str(output) + ".manifest.json"),
                 (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode("utf-8"))
    print(f"Verified {len(members)} tracked files @ {commit}; {len(compressed)} bytes SHA256={digest}")
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--out", type=Path, default=Path("build/talos-source.tar.gz"))
    args = parser.parse_args()
    build(args.root, args.out)


if __name__ == "__main__":
    main()
