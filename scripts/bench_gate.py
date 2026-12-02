#!/usr/bin/env python3
"""Compare a quiescent benchmark run against a pinned baseline.

The gate reads a baseline JSON (``--baseline``) and either a previously
produced candidate report (``--candidate``) or runs the selected instances
live through the native release CLI.  Every instance is compared on its
satisfiability conclusion and conflict count:

* a conclusion change (SAT/UNSAT/UNKNOWN) is a regression, except that a
  baseline UNKNOWN/timeout that becomes SAT/UNSAT counts as an improvement;
* when both sides solved, candidate conflicts above
  ``baseline_conflicts * (1 + --tolerance)`` are a regression;
* a baseline solved instance that becomes UNKNOWN/timeout/error is a
  regression; UNKNOWN and timeout are reported with their raw status.

Exit codes: 0 when no regression is found, 1 on a regression or a missing /
malformed instance, 2 on command-line or input errors.

Usage:
    python -I -B scripts/bench_gate.py --baseline docs/bench-baseline.json \
        --manifest examples/bench/industrial/manifest.json --tolerance 0.05

    python -I -B scripts/bench_gate.py --baseline docs/bench-baseline.json \
        --candidate _build/bench-candidate.json --tolerance 0.05 \
        --json _build/bench-gate.json

    # Gate only the first 10 selected instances (stable manifest order).
    python -I -B scripts/bench_gate.py --baseline docs/bench-baseline.json \
        --manifest examples/bench/industrial/manifest.json --tolerance 0.05 \
        --limit 10
"""
from __future__ import annotations

import argparse
import json
import math
import os
import platform
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESULTS = {10: "sat", 20: "unsat", 1: "unknown"}
SOLVED = ("sat", "unsat")
UNDECIDED = ("unknown", "timeout", "error")


def resolve_cli(raw: Path | None) -> Path:
    """Locate the native release CLI the same way the benchmark runners do."""
    if raw is not None:
        path = raw if raw.is_absolute() else (Path.cwd() / raw)
        return path.resolve()
    base = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main"
    for name in ("main.exe", "main"):
        candidate = base / name
        if candidate.is_file():
            return candidate
    return base / ("main.exe" if os.name == "nt" else "main")


def read_json(path: Path, parser: argparse.ArgumentParser, what: str) -> object:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except OSError as error:
        parser.error(f"cannot read {what} {path}: {error}")
    except json.JSONDecodeError as error:
        parser.error(f"invalid JSON in {what} {path}: {error}")
    raise AssertionError("unreachable")


def resolve_instance(raw: str, manifest_dir: Path) -> Path | None:
    """Resolve an instance path against the manifest directory, repository,
    working directory, and the two known local caches (``_build/sc`` and
    ``_build/public``)."""
    path = Path(raw)
    if path.is_absolute():
        return path if path.is_file() else None
    candidates = [manifest_dir, ROOT, Path.cwd(), ROOT / "_build" / "sc", ROOT / "_build" / "public"]
    cache = os.environ.get("QUIESCENT_INDUSTRIAL_CACHE")
    if cache:
        candidates.append(Path(cache))
    local = os.environ.get("LOCALAPPDATA")
    if local:
        candidates.append(Path(local) / "quiescent-sat-competition")
    for base in candidates:
        candidate = base / path
        if candidate.is_file():
            return candidate
    # Last resort: a bare filename cached by id, e.g. _build/sc/<id>/<name>.
    if path.name and len(path.parts) <= 2:
        for base in (ROOT / "_build" / "sc", ROOT / "_build" / "public"):
            if base.is_dir():
                for found in base.rglob(path.name):
                    if found.is_file():
                        return found
    return None


def manifest_entries(
    manifest: Path, parser: argparse.ArgumentParser
) -> list[dict]:
    data = read_json(manifest, parser, "manifest")
    if isinstance(data, dict):
        listed = data.get("instances")
    elif isinstance(data, list):
        listed = data
    else:
        listed = None
    if not isinstance(listed, list):
        parser.error(f"manifest has no instances[]: {manifest}")
    entries: list[dict] = []
    for entry in listed:
        if not isinstance(entry, dict):
            parser.error(f"manifest entry is not an object: {entry!r}")
        raw = entry.get("path") or entry.get("name")
        if not raw:
            parser.error(f"manifest entry without path/name: {entry!r}")
        resolved = resolve_instance(str(raw), manifest.parent)
        if resolved is None:
            parser.error(f"instance not found: {raw} (manifest {manifest})")
        entries.append(
            {
                "name": entry.get("name") or Path(str(raw)).stem,
                "path": str(raw),
                "resolved_path": str(resolved),
            }
        )
    return entries


def explicit_entries(
    values: list[str], parser: argparse.ArgumentParser
) -> list[dict]:
    entries: list[dict] = []
    for raw in values:
        path = Path(raw)
        if not path.is_absolute():
            path = Path.cwd() / path
        if not path.is_file():
            path = ROOT / raw
        if not path.is_file():
            parser.error(f"--instance not found: {raw}")
        entries.append(
            {
                "name": path.stem,
                "path": raw,
                "resolved_path": str(path.resolve()),
            }
        )
    return entries


def canonical_status(raw: object) -> str:
    text = str(raw or "unknown").strip().lower()
    if text in ("sat", "satisfiable"):
        return "sat"
    if text in ("unsat", "unsatisfiable"):
        return "unsat"
    if text in ("unknown", "timeout", "timed_out", "budget"):
        return "unknown"
    return "error"


def run_live(
    cli: Path, resolved_path: str, budget: int, timeout: float
) -> dict:
    command = [
        str(cli),
        "solve",
        "--json",
        "--budget",
        str(budget),
        "--timeout-ms",
        str(int(timeout * 1000)),
        resolved_path,
    ]
    started = time.perf_counter()
    try:
        completed = subprocess.run(
            command,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout + 10,
        )
    except subprocess.TimeoutExpired:
        return {
            "status": "timeout",
            "conflicts": None,
            "wall_ms": (time.perf_counter() - started) * 1000.0,
            "exit_code": None,
            "reason": f"process exceeded {timeout + 10:g}s watchdog",
            "command": command,
        }
    except OSError as error:
        return {
            "status": "error",
            "conflicts": None,
            "wall_ms": (time.perf_counter() - started) * 1000.0,
            "exit_code": None,
            "reason": f"cannot execute CLI: {error}",
            "command": command,
        }
    wall_ms = (time.perf_counter() - started) * 1000.0
    payload: dict = {}
    parse_error = None
    try:
        parsed = json.loads(completed.stdout)
        if isinstance(parsed, dict):
            payload = parsed
        else:
            parse_error = "JSON root is not an object"
    except json.JSONDecodeError as error:
        parse_error = str(error)
    stats = payload.get("stats") if isinstance(payload.get("stats"), dict) else {}
    declared = payload.get("result")
    if declared is not None:
        status = canonical_status(declared)
    else:
        status = canonical_status(RESULTS.get(completed.returncode, "error"))
    if status == "unknown" and completed.returncode not in (1,):
        # JSON without a result and a non-UNKNOWN exit code is an error, not
        # an honest UNKNOWN.
        if parse_error is None and declared is None:
            status = "error"
    reason = payload.get("reason")
    if status == "error" and reason is None:
        reason = parse_error or (completed.stderr or completed.stdout or "")[-500:]
    return {
        "status": status,
        "conflicts": stats.get("conflicts"),
        "wall_ms": wall_ms,
        "exit_code": completed.returncode,
        "reason": reason,
        "command": command,
    }


def item_result(item: dict, requested_timeout: float | None) -> dict:
    """Normalize one candidate instance entry from any supported schema."""
    name = item.get("name") or Path(str(item.get("path") or "")).stem
    if "status" in item and "results" not in item:
        return {
            "name": name,
            "status": canonical_status(item.get("status")),
            "conflicts": item.get("conflicts"),
            "wall_ms": item.get("wall_ms"),
            "raw_status": item.get("status"),
        }
    results = item.get("results")
    if isinstance(results, list) and results:
        selected = None
        if requested_timeout is not None:
            for result in results:
                tier = result.get("timeout_s")
                if tier is not None and abs(float(tier) - requested_timeout) < 1e-9:
                    selected = result
                    break
        if selected is None:
            selected = results[-1]
        return {
            "name": name,
            "status": canonical_status(selected.get("status")),
            "conflicts": selected.get("conflicts"),
            "wall_ms": selected.get("wall_ms"),
            "raw_status": selected.get("status"),
        }
    return {
        "name": name,
        "status": canonical_status(item.get("status")),
        "conflicts": item.get("conflicts"),
        "wall_ms": item.get("wall_ms"),
        "raw_status": item.get("status"),
    }


def load_candidate(
    path: Path, requested_timeout: float | None, parser: argparse.ArgumentParser
) -> dict[str, dict]:
    data = read_json(path, parser, "candidate")
    items: list[dict] = []
    if isinstance(data, dict) and isinstance(data.get("instances"), list):
        items = [item for item in data["instances"] if isinstance(item, dict)]
    elif isinstance(data, list):
        items = [item for item in data if isinstance(item, dict)]
    elif isinstance(data, dict):
        for name, value in data.items():
            if isinstance(value, dict):
                item = dict(value)
                item.setdefault("name", name)
                items.append(item)
    else:
        parser.error(f"unsupported candidate schema: {path}")
    if not items:
        parser.error(f"candidate has no instances: {path}")
    return {entry["name"]: entry for entry in (item_result(i, requested_timeout) for i in items)}


def load_baseline(
    path: Path, parser: argparse.ArgumentParser
) -> tuple[dict[str, dict], int, float]:
    data = read_json(path, parser, "baseline")
    if not isinstance(data, dict) or not isinstance(data.get("instances"), list):
        parser.error(f"baseline has no instances[]: {path}")
    budget = int(data.get("budget", 100_000))
    timeout = float(data.get("timeout_s", 5.0))
    entries: dict[str, dict] = {}
    for entry in data["instances"]:
        if not isinstance(entry, dict):
            parser.error(f"baseline instance is not an object: {entry!r}")
        name = entry.get("name")
        if not name:
            parser.error(f"baseline instance without name: {entry!r}")
        if name in entries:
            parser.error(f"duplicate baseline instance: {name}")
        entries[str(name)] = entry
    return entries, budget, timeout


def conflict_regression(
    baseline: int | None, candidate: int | None, tolerance: float
) -> tuple[bool, float | None]:
    if baseline is None or candidate is None:
        return False, None
    if baseline == 0:
        ratio = 0.0 if candidate == 0 else float("inf")
    else:
        ratio = (candidate - baseline) / baseline
    return ratio > tolerance, ratio


def compare(
    baseline: dict[str, dict],
    candidate: dict[str, dict],
    scope: list[str],
    tolerance: float,
) -> list[dict]:
    rows: list[dict] = []
    for name in scope:
        base = baseline.get(name)
        if base is None:
            rows.append(
                {
                    "name": name,
                    "outcome": "missing-baseline",
                    "detail": "instance is not present in the baseline",
                }
            )
            continue
        cand = candidate.get(name)
        if cand is None:
            rows.append(
                {
                    "name": name,
                    "outcome": "missing-candidate",
                    "baseline": base,
                    "detail": "instance is not present in the candidate run",
                }
            )
            continue
        base_status = canonical_status(base.get("status"))
        cand_status = cand["status"]
        row = {
            "name": name,
            "baseline_status": base.get("status"),
            "candidate_status": cand.get("raw_status", cand_status),
            "baseline_conflicts": base.get("conflicts"),
            "candidate_conflicts": cand.get("conflicts"),
            "baseline_wall_ms": base.get("wall_ms"),
            "candidate_wall_ms": cand.get("wall_ms"),
        }
        if base_status in SOLVED and cand_status in SOLVED:
            if base_status != cand_status:
                row["outcome"] = "regressed"
                row["detail"] = f"conclusion changed: {base_status} -> {cand_status}"
            else:
                regressed, ratio = conflict_regression(
                    base.get("conflicts"), cand.get("conflicts"), tolerance
                )
                row["conflict_ratio"] = ratio
                if regressed:
                    row["outcome"] = "regressed"
                    row["detail"] = (
                        f"conflict regression {(ratio * 100):.1f}% exceeds "
                        f"{tolerance * 100:.1f}%"
                    )
                else:
                    row["outcome"] = "unchanged"
        elif base_status in SOLVED and cand_status not in SOLVED:
            row["outcome"] = "regressed"
            row["detail"] = (
                f"baseline {base_status} became {cand.get('raw_status', cand_status)}"
            )
        elif base_status not in SOLVED and cand_status in SOLVED:
            row["outcome"] = "improved"
            row["detail"] = (
                f"baseline {base.get('status')} became {cand.get('raw_status', cand_status)}"
            )
        elif cand_status == "error":
            row["outcome"] = "error"
            row["detail"] = cand.get("reason") or "candidate reported an error"
        else:
            row["outcome"] = "unchanged"
            row["detail"] = "both sides undecided (UNKNOWN/timeout)"
        rows.append(row)
    return rows


def machine_info() -> dict:
    return {
        "platform": platform.platform(),
        "system": platform.system(),
        "release": platform.release(),
        "machine": platform.machine(),
        "python": platform.python_version(),
    }


def toolchain_text() -> str:
    try:
        completed = subprocess.run(
            ["moon", "version", "--all"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        return completed.stdout.strip() or "unavailable"
    except (OSError, subprocess.TimeoutExpired):
        return "unavailable"


def summary_line(rows: list[dict]) -> str:
    counts: dict[str, int] = {}
    for row in rows:
        counts[row["outcome"]] = counts.get(row["outcome"], 0) + 1
    order = (
        "unchanged",
        "improved",
        "regressed",
        "error",
        "missing-baseline",
        "missing-candidate",
    )
    return "instances={} ".format(len(rows)) + " ".join(
        f"{key}={counts.get(key, 0)}" for key in order
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--instance", action="append", default=[])
    parser.add_argument("--budget", type=int)
    parser.add_argument("--timeout", type=float)
    parser.add_argument("--tolerance", type=float, default=0.05)
    parser.add_argument(
        "--limit",
        type=int,
        help="gate only the first N selected instances, in stable order",
    )
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()

    if not math.isfinite(args.tolerance) or args.tolerance < 0:
        parser.error("--tolerance must be a finite non-negative number")
    if args.limit is not None and args.limit <= 0:
        parser.error("--limit must be a positive integer")

    baseline, baseline_budget, baseline_timeout = load_baseline(args.baseline, parser)
    budget = args.budget if args.budget is not None else baseline_budget
    timeout = args.timeout if args.timeout is not None else baseline_timeout
    if budget < 0:
        parser.error("--budget must be >= 0")
    if timeout <= 0:
        parser.error("--timeout must be > 0")

    entries: list[dict] = []
    if args.manifest is not None:
        if not args.manifest.is_file():
            parser.error(f"manifest not found: {args.manifest}")
        entries.extend(manifest_entries(args.manifest, parser))
    entries.extend(explicit_entries(args.instance, parser))
    if args.limit is not None:
        # Truncate after selection and before any live execution so the run
        # order and the gated set stay stable.
        entries = entries[: args.limit]

    cli = resolve_cli(args.cli)
    candidate: dict[str, dict] = {}
    candidate_source: str
    if args.candidate is not None:
        if not args.candidate.is_file():
            parser.error(f"candidate not found: {args.candidate}")
        candidate = load_candidate(args.candidate, timeout, parser)
        candidate_source = str(args.candidate)
        if not entries:
            # No explicit scope: gate exactly the instances the candidate ran.
            scope = list(candidate)
            if args.limit is not None:
                scope = scope[: args.limit]
        else:
            scope = [entry["name"] for entry in entries]
    else:
        if not entries:
            parser.error("provide --candidate or --manifest/--instance")
        if not cli.is_file():
            print(
                f"CLI not found: {cli}; run `moon build --target native --release` "
                "or pass --cli",
                file=sys.stderr,
            )
            return 2
        candidate_source = f"live run via {cli}"
        for entry in entries:
            result = run_live(cli, entry["resolved_path"], budget, timeout)
            candidate[entry["name"]] = {
                "name": entry["name"],
                "path": entry["resolved_path"],
                "status": result["status"],
                "raw_status": result["status"],
                "conflicts": result["conflicts"],
                "wall_ms": result["wall_ms"],
                "exit_code": result["exit_code"],
                "reason": result.get("reason"),
            }
        scope = [entry["name"] for entry in entries]

    rows = compare(baseline, candidate, scope, args.tolerance)
    regressions = [row for row in rows if row["outcome"] == "regressed"]
    failures = [
        row
        for row in rows
        if row["outcome"]
        in ("regressed", "error", "missing-baseline", "missing-candidate")
    ]

    for row in rows:
        if row["outcome"] == "regressed":
            print(
                f"REGRESS {row['name']}: baseline={row.get('baseline_status')} "
                f"conflicts={row.get('baseline_conflicts')} -> "
                f"candidate={row.get('candidate_status')} "
                f"conflicts={row.get('candidate_conflicts')} ({row.get('detail')})"
            )
        elif row["outcome"] == "improved":
            print(
                f"IMPROVED {row['name']}: baseline={row.get('baseline_status')} -> "
                f"candidate={row.get('candidate_status')}"
            )
        elif row["outcome"] in ("error", "missing-baseline", "missing-candidate"):
            print(f"{row['outcome'].upper()} {row['name']}: {row.get('detail')}")

    print(
        f"GATE {'FAIL' if failures else 'PASS'} {summary_line(rows)} "
        f"budget={budget} timeout={timeout:g}s tolerance={args.tolerance:g}"
    )

    if args.json is not None:
        report = {
            "schema_version": 1,
            "baseline": str(args.baseline),
            "candidate_source": candidate_source,
            "machine": machine_info(),
            "toolchain": toolchain_text(),
            "config": {
                "budget": budget,
                "timeout_s": timeout,
                "tolerance": args.tolerance,
                "limit": args.limit,
                "manifest": str(args.manifest) if args.manifest else None,
                "instances": list(args.instance),
                "cli": str(cli),
            },
            "summary": {
                "instances": len(rows),
                "regressed": len(regressions),
                "failed": len(failures),
                "exit_code": 1 if failures else 0,
            },
            "results": rows,
        }
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(
            json.dumps(report, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )

    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
