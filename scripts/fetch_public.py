#!/usr/bin/env python3
"""Fetch a fixed public SATLIB/DIMACS subset and pin it by SHA-256.

The cache lives outside the repository by default. Re-running with the same
selection verifies existing files against the recorded manifest and only
downloads missing or mismatching files.

Usage:
    python scripts/fetch_public.py                 # fetch into the default cache
    python scripts/fetch_public.py --cache DIR     # choose another cache
    python scripts/fetch_public.py --verify-only   # check the cache, no network
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

BASE = "https://www.cs.ubc.ca/~hoos/SATLIB/Benchmarks/SAT/DIMACS"

FAMILIES = {
    "dubois": ("DUBOIS/dubois.tar.gz", [f"dubois{n}.cnf" for n in range(20, 26)], "unsat"),
    "jnh": ("JNH/jnh.tar.gz", [f"jnh{n}.cnf" for n in range(1, 21)], "mixed"),
    "parity": (
        "PARITY/parity.tar.gz",
        [f"par16-{n}.cnf" for n in range(1, 6)]
        + [f"par16-{n}-c.cnf" for n in range(1, 6)],
        "sat",
    ),
    "ssa": (
        "SSA/ssa.tar.gz",
        ["ssa0432-003.cnf", "ssa2670-130.cnf", "ssa2670-141.cnf", "ssa7552-038.cnf"],
        "unknown",
    ),
    "bf": (
        "BF/bf.tar.gz",
        ["bf0432-007.cnf", "bf1355-075.cnf", "bf2670-001.cnf"],
        "unknown",
    ),
    "aim": (
        "AIM/aim.tar.gz",
        [f"aim-100-1_6-yes1-{n}.cnf" for n in range(1, 4)]
        + [f"aim-100-1_6-no-{n}.cnf" for n in range(1, 4)],
        "labeled",
    ),
    "ii": ("II/inductive-inference.tar.gz", ["ii16a1.cnf"], "unknown"),
}


def default_cache() -> Path:
    if os.environ.get("QUIESCENT_PUBLIC_CACHE"):
        return Path(os.environ["QUIESCENT_PUBLIC_CACHE"]).expanduser()
    local = os.environ.get("LOCALAPPDATA")
    if local:
        return Path(local) / "quiescent-satlib"
    return Path.home() / ".cache" / "quiescent-satlib"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def dimacs_header(path: Path) -> tuple[int, int]:
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if line.startswith("p cnf "):
                _, _, variables, clauses = line.split()
                return int(variables), int(clauses)
    raise ValueError(f"{path}: missing 'p cnf' header")


def expected_label(name: str, family_expected: str) -> str:
    if family_expected == "mixed":
        return "mixed"
    if family_expected != "labeled":
        return family_expected
    if "-yes" in name:
        return "sat"
    if "-no" in name:
        return "unsat"
    return "unknown"


def download(url: str, target: Path) -> None:
    print(f"download {url}", flush=True)
    with urllib.request.urlopen(url, timeout=120) as response:
        target.write_bytes(response.read())


def extract_selection(archive: Path, wanted: set[str], dest: Path) -> None:
    with tarfile.open(archive, "r:gz") as tar:
        members = {Path(member.name).name: member for member in tar.getmembers() if member.isfile()}
        for name in sorted(wanted):
            member = members.get(name)
            if member is None:
                raise SystemExit(f"{archive.name}: missing member {name}")
            source = tar.extractfile(member)
            assert source is not None
            (dest / name).write_bytes(source.read())


def build_manifest(cache: Path) -> dict:
    instances = []
    for family, (_, names, family_expected) in FAMILIES.items():
        for name in names:
            path = cache / family / name
            variables, clauses = dimacs_header(path)
            instances.append(
                {
                    "family": family,
                    "name": name,
                    "path": f"{family}/{name}",
                    "sha256": sha256(path),
                    "variables": variables,
                    "clauses": clauses,
                    "expected": expected_label(name, family_expected),
                }
            )
    return {
        "source": "SATLIB DIMACS benchmark collection (UBC)",
        "base_url": BASE,
        "license_note": "Original DIMACS Challenge instances, distributed by SATLIB for research use.",
        "instance_count": len(instances),
        "instances": instances,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=default_cache())
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    cache: Path = args.cache
    cache.mkdir(parents=True, exist_ok=True)
    manifest_path = cache / "manifest.json"
    previous = {}
    if manifest_path.exists():
        previous = {
            entry["path"]: entry["sha256"]
            for entry in json.loads(manifest_path.read_text(encoding="utf-8"))["instances"]
        }
    missing = {
        family: [name for name in names if not (cache / family / name).exists()]
        for family, (_, names, _) in FAMILIES.items()
    }
    if args.verify_only:
        if not manifest_path.exists():
            raise SystemExit(f"{manifest_path} missing; run without --verify-only first")
    else:
        with tempfile.TemporaryDirectory(prefix="quiescent-satlib-") as scratch:
            for family, (relative, names, _) in FAMILIES.items():
                if not missing[family]:
                    continue
                archive = Path(scratch) / f"{family}.tar.gz"
                download(f"{BASE}/{relative}", archive)
                (cache / family).mkdir(parents=True, exist_ok=True)
                extract_selection(archive, set(names), cache / family)
        manifest = build_manifest(cache)
        manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    bad = []
    for entry in manifest["instances"]:
        path = cache / entry["path"]
        if not path.exists():
            bad.append((entry["path"], "missing"))
        elif sha256(path) != entry["sha256"]:
            bad.append((entry["path"], "sha256 mismatch"))
        elif previous and entry["path"] in previous and previous[entry["path"]] != entry["sha256"]:
            bad.append((entry["path"], "changed since last manifest"))
    if bad:
        for path, reason in bad:
            print(f"FAIL {path}: {reason}", file=sys.stderr)
        return 1
    total = sum(1 for _ in manifest["instances"])
    print(f"verified {total} instances, manifest={manifest_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
