#!/usr/bin/env python3
"""Fetch the pinned SAT Competition industrial subset by benchmark-database id.

`scripts/sat_competition_manifest.json` records, for each instance, the
benchmark-database.de id (`gbd_id`), size and SHA-256. Files are stored at
`<cache>/<gbd_id>/<name>`. Existing files are verified and never re-downloaded
when the hash already matches.

The same collection is archived at https://zenodo.org/records/15125952
(`sc02to24.zip` plus a filename/hash index); if benchmark-database.de is down,
extract the needed files from that archive and place them at the same paths.

Usage:
    python scripts/fetch_industrial.py --cache DIR
    python scripts/fetch_industrial.py --cache DIR --verify-only
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

MANIFEST = Path(__file__).resolve().parent / "sat_competition_manifest.json"
URLS = (
    "https://benchmark-database.de/getinstance?getinst={id}",
    "https://benchmark-database.de/getinstance/{id}",
)


def default_cache() -> Path:
    if os.environ.get("QUIESCENT_INDUSTRIAL_CACHE"):
        return Path(os.environ["QUIESCENT_INDUSTRIAL_CACHE"]).expanduser()
    local = os.environ.get("LOCALAPPDATA")
    if local:
        return Path(local) / "quiescent-sat-competition"
    return Path.home() / ".cache" / "quiescent-sat-competition"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def download(entry: dict, target: Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    last_error: Exception | None = None
    for template in URLS:
        url = template.format(id=entry["gbd_id"])
        for attempt in range(3):
            try:
                print(f"download {entry['name']} ({entry['bytes']} bytes) attempt {attempt + 1}", flush=True)
                with urllib.request.urlopen(url, timeout=60) as response:
                    data = response.read()
                if len(data) < 64 or not data.lstrip().startswith((b"c", b"p", b"%")):
                    raise ValueError("response does not look like DIMACS")
                target.write_bytes(data)
                return
            except (urllib.error.URLError, TimeoutError, ValueError) as error:
                last_error = error
                time.sleep(2)
    raise SystemExit(f"could not download {entry['name']}: {last_error}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=default_cache())
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    cache: Path = args.cache
    cache.mkdir(parents=True, exist_ok=True)
    failures = []
    downloaded = 0
    for entry in manifest["instances"]:
        target = cache / entry["path"]
        if not target.exists():
            if args.verify_only:
                failures.append((entry["path"], "missing"))
                continue
            download(entry, target)
            downloaded += 1
        if sha256(target) != entry["sha256"]:
            failures.append((entry["path"], "sha256 mismatch"))
    for path, reason in failures:
        print(f"FAIL {path}: {reason}", file=sys.stderr)
    print(
        f"instances={len(manifest['instances'])} downloaded={downloaded} "
        f"failed={len(failures)} cache={cache}",
        flush=True,
    )
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
