#!/usr/bin/env python3
"""Run the deterministic industrial benchmark matrix for Quiescent.

Usage:
    python -I -B scripts/bench_matrix.py [--runs 2] [--timeout-ms 300000]

The script reads examples/bench/industrial/manifest.json, verifies every file's
SHA-256 and DIMACS header, then invokes the native release CLI once per run:

    _build/native/release/build/cmd/main/main.exe solve --json --quiet <file>

Wall time is measured with time.perf_counter() around the child process, so it
includes process startup, input parsing, solving and JSON output.  Solver
statistics must be identical across runs; timing takes the minimum.  A
timeout is reported as UNKNOWN.  Markdown goes to stdout.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "examples" / "bench" / "industrial" / "manifest.json"
DEFAULT_CLI = (
    ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main.exe"
)
STAT_FIELDS = (
    "decisions",
    "propagations",
    "conflicts",
    "restarts",
    "learnt_clauses",
    "deleted_clauses",
    "peak_learnt_clauses",
)
EXIT_RESULTS = {10: "sat", 20: "unsat", 1: "unknown"}


class BenchError(RuntimeError):
    pass


def resolve_cli(override: Path | None) -> Path:
    if override is not None:
        cli = override.resolve()
        if not cli.is_file():
            raise BenchError(f"CLI not found: {cli}")
        return cli
    for name in ("main.exe", "main"):
        candidate = DEFAULT_CLI.parent / name
        if candidate.is_file():
            return candidate
    raise BenchError(
        f"release CLI not found under {DEFAULT_CLI.parent}; "
        "run: moon build --target native --release"
    )


def load_manifest() -> list[dict]:
    if not MANIFEST.is_file():
        raise BenchError(
            f"manifest not found: {MANIFEST}; run: python -I -B scripts/gen_instances.py"
        )
    document = json.loads(MANIFEST.read_text(encoding="utf-8"))
    instances = document.get("instances")
    if not isinstance(instances, list) or not instances:
        raise BenchError("manifest has no instances")
    required = {"name", "path", "sha256", "variables", "clauses", "expected"}
    for entry in instances:
        missing = required.difference(entry)
        if missing:
            raise BenchError(f"manifest entry {entry.get('name')} misses {sorted(missing)}")
        path = ROOT / entry["path"]
        if not path.is_file():
            raise BenchError(f"instance missing: {path}")
        data = path.read_bytes()
        actual = hashlib.sha256(data).hexdigest()
        if actual != entry["sha256"]:
            raise BenchError(
                f"sha256 mismatch for {entry['path']}: {actual} != {entry['sha256']}"
            )
        header = None
        for line in data.decode("ascii").splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("c"):
                continue
            if stripped.startswith("p "):
                header = stripped
            break
        if header is None:
            raise BenchError(f"missing DIMACS header: {entry['path']}")
        parts = header.split()
        if len(parts) != 4 or parts[0] != "p" or parts[1] != "cnf":
            raise BenchError(f"bad DIMACS header in {entry['path']}: {header}")
        if int(parts[2]) != entry["variables"] or int(parts[3]) != entry["clauses"]:
            raise BenchError(
                f"DIMACS header disagrees with manifest for {entry['path']}: {header}"
            )
    return instances


def is_deadline_reason(reason: str) -> bool:
    lowered = reason.lower()
    return (
        "deadline" in lowered
        or "timeout" in lowered
        or "截止" in reason
        or ("时间" in reason and "用完" in reason)
    )


def run_once(cli: Path, instance: Path, timeout_ms: int | None) -> dict:
    command = [str(cli), "solve", "--json", "--quiet"]
    if timeout_ms is not None:
        command.extend(["--timeout-ms", str(timeout_ms)])
    command.append(str(instance))

    guard = None if timeout_ms is None else timeout_ms / 1000.0 + 10.0
    start = time.perf_counter()
    try:
        process = subprocess.run(
            command,
            cwd=ROOT,
            capture_output=True,
            timeout=guard,
        )
    except subprocess.TimeoutExpired:
        elapsed_ms = (time.perf_counter() - start) * 1000.0
        return {
            "result": "unknown",
            "reason": "process timeout",
            "stats": {field: 0 for field in STAT_FIELDS},
            "peak_rss_kb": None,
            "elapsed_ms": elapsed_ms,
            "exit_code": None,
            "timed_out": True,
        }
    elapsed_ms = (time.perf_counter() - start) * 1000.0
    stdout = process.stdout.decode("utf-8", errors="replace").strip()
    stderr = process.stderr.decode("utf-8", errors="replace").strip()
    if not stdout:
        raise BenchError(
            f"{instance.name}: empty stdout; exit={process.returncode}; stderr={stderr[:500]!r}"
        )
    try:
        payload = json.loads(stdout.splitlines()[-1])
    except json.JSONDecodeError as error:
        raise BenchError(
            f"{instance.name}: invalid JSON: {error}; stdout={stdout[:500]!r}; "
            f"stderr={stderr[:500]!r}"
        ) from error

    result = payload.get("result")
    if result not in ("sat", "unsat", "unknown"):
        raise BenchError(f"{instance.name}: unexpected result {result!r}")
    expected_exit = next(code for code, name in EXIT_RESULTS.items() if name == result)
    if process.returncode != expected_exit:
        raise BenchError(
            f"{instance.name}: exit code {process.returncode} disagrees with "
            f"result {result!r} (expected {expected_exit}); stderr={stderr[:500]!r}"
        )
    stats = payload.get("stats")
    if not isinstance(stats, dict):
        raise BenchError(f"{instance.name}: JSON has no stats object")
    for field in STAT_FIELDS:
        value = stats.get(field)
        if not isinstance(value, int):
            raise BenchError(f"{instance.name}: stats.{field} is not an integer")
    reason = payload.get("reason", "")
    timed_out = result == "unknown" and is_deadline_reason(reason)
    return {
        "result": result,
        "reason": reason,
        "stats": {field: stats[field] for field in STAT_FIELDS},
        "peak_rss_kb": payload.get("peak_rss_kb"),
        "elapsed_ms": elapsed_ms,
        "exit_code": process.returncode,
        "timed_out": timed_out,
    }


def run_instance(cli: Path, instance: dict, runs: int, timeout_ms: int | None) -> dict:
    path = ROOT / instance["path"]
    samples = [run_once(cli, path, timeout_ms) for _ in range(runs)]

    results = {sample["result"] for sample in samples}
    if len(results) != 1:
        raise BenchError(
            f"{instance['name']}: result changed across runs: {sorted(results)}"
        )
    result = samples[0]["result"]

    completed = [sample for sample in samples if not sample["timed_out"]]
    timeout_count = runs - len(completed)
    if len(completed) >= 2:
        signatures = {tuple(sample["stats"][field] for field in STAT_FIELDS) for sample in completed}
        if len(signatures) != 1:
            rendered = [dict(sample["stats"]) for sample in completed]
            raise BenchError(
                f"{instance['name']}: nondeterministic solver statistics across runs: {rendered}"
            )
    elif timeout_count and len(completed) == 1:
        # A deadline-dependent UNKNOWN legitimately stops at different points.
        pass

    representative = completed[0] if completed else samples[0]
    peak_values = [
        sample["peak_rss_kb"]
        for sample in samples
        if isinstance(sample["peak_rss_kb"], int) and sample["peak_rss_kb"] >= 0
    ]
    return {
        "name": instance["name"],
        "variables": instance["variables"],
        "clauses": instance["clauses"],
        "expected": instance["expected"],
        "result": result,
        "stats": representative["stats"],
        "peak_rss_kb": max(peak_values) if peak_values else None,
        "time_ms": min(sample["elapsed_ms"] for sample in samples),
        "timeout_count": timeout_count,
        "deterministic": timeout_count == 0,
    }


def render_table(rows: list[dict]) -> str:
    lines = [
        "| 实例 | 变量 | 子句 | 预期 | 结果 | conflicts | decisions | time_ms | peak_rss_kb |",
        "| --- | ---: | ---: | :---: | :---: | ---: | ---: | ---: | ---: |",
    ]
    for row in rows:
        peak = row["peak_rss_kb"]
        peak_text = str(peak) if peak is not None else "n/a"
        lines.append(
            f"| {row['name']} | {row['variables']} | {row['clauses']} | "
            f"{row['expected'].upper()} | {row['result'].upper()} | "
            f"{row['stats']['conflicts']} | {row['stats']['decisions']} | "
            f"{row['time_ms']:.2f} | {peak_text} |"
        )
    return "\n".join(lines)


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if reconfigure is not None:
            reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=2)
    parser.add_argument(
        "--timeout-ms",
        type=int,
        default=None,
        help="per-run wall-clock deadline in ms (forwarded to the CLI; UNKNOWN on expiry)",
    )
    parser.add_argument("--cli", type=Path, default=None)
    args = parser.parse_args()
    if args.runs < 2:
        parser.error("--runs must be >= 2")
    if args.timeout_ms is not None and args.timeout_ms < 0:
        parser.error("--timeout-ms must be >= 0")

    try:
        cli = resolve_cli(args.cli)
        instances = load_manifest()
        rows = [run_instance(cli, instance, args.runs, args.timeout_ms) for instance in instances]
    except BenchError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    print(f"CLI: {cli}")
    timeout_text = "none" if args.timeout_ms is None else f"{args.timeout_ms} ms"
    print(f"runs: {args.runs}; per-run timeout: {timeout_text}; instances: {len(rows)}")
    print()
    print(render_table(rows))
    print()

    counts = {"sat": 0, "unsat": 0, "unknown": 0}
    total_conflicts = 0
    known_expected = 0
    expected_matches = 0
    expected_unknown = 0
    mismatches = []
    for row in rows:
        counts[row["result"]] += 1
        total_conflicts += row["stats"]["conflicts"]
        if row["expected"] == "unknown":
            expected_unknown += 1
        else:
            known_expected += 1
            if row["result"] == row["expected"]:
                expected_matches += 1
            else:
                mismatches.append(f"{row['name']} (expected {row['expected']}, got {row['result']})")

    checked = sum(1 for row in rows if row["deterministic"])
    skipped = [row["name"] for row in rows if not row["deterministic"]]
    if skipped:
        shown = ", ".join(skipped[:5])
        if len(skipped) > 5:
            shown += f" 等 {len(skipped)} 个"
        skipped_text = f"（超时豁免：{shown}）"
    else:
        skipped_text = ""
    print(
        f"汇总：SAT={counts['sat']} UNSAT={counts['unsat']} UNKNOWN={counts['unknown']}；"
        f"总冲突={total_conflicts}（各实例一次运行之和）"
    )
    print(
        f"确定性检查：通过；{checked}/{len(rows)} 个实例的求解统计在 {args.runs} 次运行中逐项一致"
        + skipped_text
    )
    print(
        f"预期核对：已知预期 {known_expected} 个，一致 {expected_matches} 个，"
        f"未决 {known_expected - expected_matches} 个；预期 unknown {expected_unknown} 个"
    )
    if mismatches:
        shown = "；".join(mismatches[:8])
        if len(mismatches) > 8:
            shown += f" 等 {len(mismatches)} 个"
        print("预期未命中：" + shown)
    return 0


if __name__ == "__main__":
    sys.exit(main())
