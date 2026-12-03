#!/usr/bin/env python3
"""Fetch the pinned SAT Competition industrial/applications subset by id.

`scripts/sat_competition_manifest.json` records, for each instance, the
benchmark-database.de id (`gbd_id`), size, SHA-256, competition track and year.
Files are stored at `<cache>/<gbd_id>/<name>`.

The cache directory must live outside this repository; the default is
`%LOCALAPPDATA%/quiescent-sat-competition` on Windows and
`~/.cache/quiescent-sat-competition` elsewhere. Set
`QUIESCENT_INDUSTRIAL_CACHE` to override.

benchmark-database.de serves instances through `/file/<gbd_id>` as XZ-compressed
DIMACS. The manifest pins both the compressed hash (`compressed_sha256`) and the
hash of the decompressed CNF (`sha256`), so downloads are verified before they
are written to the cache. The same collection is archived at
https://zenodo.org/records/15125952 (`sc02to24.zip` plus a filename/hash index);
if the site is down, extract the needed files from that archive and place the
decompressed CNFs at the same paths.

A specific instance can be selected with the repeatable `--gbd-id` option; the
selection is then combined with `--track`/`--year`/`--limit` (the id filter is
applied first). Unknown ids are usage errors and exit with code 2.

Usage:
    python scripts/fetch_industrial.py --cache DIR
    python scripts/fetch_industrial.py --cache DIR --verify-only
    python scripts/fetch_industrial.py --verify-only --track main_2024
    python scripts/fetch_industrial.py --cache DIR --gbd-id ID [--gbd-id ID ...]
    python scripts/fetch_industrial.py --list
"""
from __future__ import annotations

import argparse
import hashlib
import json
import lzma
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
MANIFEST = Path(__file__).resolve().parent / "sat_competition_manifest.json"
XZ_MAGIC = b"\xfd7zXZ\x00"
URLS = (
    "https://benchmark-database.de/file/{id}",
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


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def entry_path(entry: dict) -> str:
    if entry.get("path"):
        return entry["path"]
    return f"{entry['gbd_id']}/{entry['name']}"


def materialize(raw: bytes, entry: dict) -> bytes:
    """Return decompressed DIMACS bytes, checking the compressed hash if pinned."""
    if raw.startswith(XZ_MAGIC):
        if entry.get("compressed_bytes") is not None and len(raw) != entry["compressed_bytes"]:
            raise ValueError(
                f"compressed size mismatch: expected {entry['compressed_bytes']}, got {len(raw)}"
            )
        if entry.get("compressed_sha256"):
            actual = sha256_bytes(raw)
            if actual != entry["compressed_sha256"]:
                raise ValueError(
                    f"compressed sha256 mismatch: expected {entry['compressed_sha256']}, got {actual}"
                )
        try:
            return lzma.decompress(raw)
        except lzma.LZMAError as error:
            raise ValueError(f"xz decompression failed: {error}") from error
    return raw


def verify_bytes(cnf: bytes, entry: dict) -> str | None:
    if entry.get("bytes") is not None and len(cnf) != entry["bytes"]:
        return f"size mismatch: expected {entry['bytes']}, got {len(cnf)}"
    actual = sha256_bytes(cnf)
    if actual != entry["sha256"]:
        return f"sha256 mismatch: expected {entry['sha256']}, got {actual}"
    return None


def download(entry: dict, target: Path) -> str | None:
    target.parent.mkdir(parents=True, exist_ok=True)
    # Write next to the target and atomically replace it so an interrupted
    # process cannot leave a truncated CNF behind.
    tmp = target.with_name(f".{target.name}.{os.getpid()}.tmp")
    last_error: str = ""
    try:
        for template in URLS:
            url = template.format(id=entry["gbd_id"])
            for attempt in range(3):
                try:
                    print(
                        f"download {entry['name']} ({entry.get('bytes', '?')} bytes) attempt {attempt + 1}",
                        flush=True,
                    )
                    with urllib.request.urlopen(url, timeout=120) as response:
                        raw = response.read()
                    cnf = materialize(raw, entry)
                    if len(cnf) < 16 or not cnf.lstrip().startswith((b"c", b"p", b"%")):
                        raise ValueError("response does not look like DIMACS")
                    problem = verify_bytes(cnf, entry)
                    if problem:
                        raise ValueError(problem)
                    tmp.write_bytes(cnf)
                    os.replace(tmp, target)
                    return None
                except (urllib.error.URLError, TimeoutError, ValueError, OSError) as error:
                    last_error = str(error)
                    time.sleep(2)
        return f"could not download {entry['name']}: {last_error}"
    finally:
        try:
            tmp.unlink()
        except FileNotFoundError:
            pass
        except OSError:
            pass


def verify_cached(entry: dict, target: Path) -> str | None:
    if not target.exists():
        return "missing"
    if entry.get("bytes") is not None and target.stat().st_size != entry["bytes"]:
        return f"size mismatch: expected {entry['bytes']}, got {target.stat().st_size}"
    actual = sha256(target)
    if actual != entry["sha256"]:
        return f"sha256 mismatch: expected {entry['sha256']}, got {actual}"
    return None


def select(
    instances: list[dict],
    tracks: list[str],
    years: list[int],
    limit: int | None,
    gbd_ids: list[str] | None = None,
) -> list[dict]:
    selected = instances
    if gbd_ids:
        wanted_ids = set(gbd_ids)
        selected = [entry for entry in selected if entry.get("gbd_id") in wanted_ids]
    if tracks:
        wanted = set(tracks)
        selected = [entry for entry in selected if entry.get("track") in wanted]
    if years:
        wanted_years = set(years)
        selected = [entry for entry in selected if entry.get("year") in wanted_years]
    if limit is not None:
        selected = selected[:limit]
    return selected


def cache_is_outside_repo(cache: Path) -> bool:
    try:
        cache_path = os.path.normcase(str(cache.resolve()))
        repo_path = os.path.normcase(str(REPO_ROOT.resolve()))
        return os.path.commonpath([cache_path, repo_path]) != repo_path
    except ValueError:
        # Different drives on Windows are necessarily outside the repository.
        return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cache", type=Path, default=default_cache())
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify-only", action="store_true", help="verify the cache without downloading")
    mode.add_argument("--list", action="store_true", help="print the manifest as JSON without downloading")
    parser.add_argument("--track", action="append", default=[], help="only consider this track (repeatable)")
    parser.add_argument("--year", action="append", type=int, default=[], help="only consider this year (repeatable)")
    parser.add_argument(
        "--gbd-id",
        action="append",
        default=[],
        metavar="ID",
        help="only consider this benchmark-database id (repeatable)",
    )
    parser.add_argument("--limit", type=int, default=None, help="only consider the first N selected instances")
    parser.add_argument("--manifest", type=Path, default=MANIFEST, help="manifest path (default: pinned manifest)")
    args = parser.parse_args()

    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    gbd_ids = list(dict.fromkeys(args.gbd_id))
    if gbd_ids:
        known = {entry.get("gbd_id") for entry in manifest["instances"]}
        unknown = [gbd_id for gbd_id in gbd_ids if gbd_id not in known]
        if unknown:
            print(
                "error: unknown --gbd-id value(s): " + ", ".join(unknown),
                file=sys.stderr,
            )
            return 2
    instances = select(manifest["instances"], args.track, args.year, args.limit, gbd_ids)
    if gbd_ids and not instances:
        print(
            "error: --gbd-id selection is empty after applying --track/--year/--limit",
            file=sys.stderr,
        )
        return 2

    if args.list:
        payload = {
            "count": len(instances),
            "instances": [
                {
                    "gbd_id": entry.get("gbd_id"),
                    "name": entry.get("name"),
                    "bytes": entry.get("bytes"),
                    "sha256": entry.get("sha256"),
                    "track": entry.get("track"),
                    "year": entry.get("year"),
                }
                for entry in instances
            ],
        }
        json.dump(payload, sys.stdout, ensure_ascii=False)
        sys.stdout.write("\n")
        return 0

    cache: Path = args.cache
    if not cache_is_outside_repo(cache):
        print(
            f"error: cache directory must be outside the repository: {cache} (repo: {REPO_ROOT})",
            file=sys.stderr,
        )
        return 2
    if args.verify_only and not cache.is_dir():
        # Verification must never create the cache it is asked to check.
        failures = [(entry_path(entry), "missing") for entry in instances]
        for path, reason in failures:
            print(f"FAIL {path}: {reason}", file=sys.stderr)
        print(
            f"instances={len(instances)} downloaded=0 failed={len(failures)} cache={cache}",
            flush=True,
        )
        return 1
    cache.mkdir(parents=True, exist_ok=True)

    failures: list[tuple[str, str]] = []
    downloaded = 0
    for entry in instances:
        target = cache / entry_path(entry)
        if not target.exists():
            if args.verify_only:
                failures.append((entry_path(entry), "missing"))
                continue
            problem = download(entry, target)
            if problem:
                failures.append((entry_path(entry), problem))
                continue
            downloaded += 1
        problem = verify_cached(entry, target)
        if problem:
            failures.append((entry_path(entry), problem))

    for path, reason in failures:
        print(f"FAIL {path}: {reason}", file=sys.stderr)
    print(
        f"instances={len(instances)} downloaded={downloaded} failed={len(failures)} cache={cache}",
        flush=True,
    )
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
