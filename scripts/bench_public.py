#!/usr/bin/env python3
"""Run pinned SAT benchmark instances through quiescent (and optional MiniSat22).

Instances come from a manifest (``--manifest``) and/or explicit files
(``--instance``, repeatable), can be filtered by ``--track`` / ``--year`` and
truncated by ``--limit``.  Each instance is run at every ``--timeout`` tier
(repeatable) with ``--repetitions`` runs per tier; determinism is checked on the
solver statistics (never on wall time or RSS).  PAR-2 charges twice the wall
cap for unsolved runs.

The JSON report carries ``schema_version``, ``machine``, ``toolchain``,
``config``, ``instances[]`` and ``summary``.  Each instance records its track,
year, SHA-256, size and one result per timeout tier.

Usage:
    python scripts/bench_public.py --self-test
    python scripts/bench_public.py --instance examples/formula.cnf \
        --instance examples/formula_sat.cnf --budget 1000 --timeout 5 \
        --json _build/bench-smoke.json --markdown _build/bench-smoke.md
    python scripts/bench_public.py --manifest CACHE/manifest.json \
        --track planning --year 2005 --limit 5 \
        --budget 100000 --timeout 5 --timeout 60 --repetitions 3 \
        --json _build/public/results.json --markdown docs/PUBLIC-BENCHMARKS.md

Manifests without ``track``/``year`` fall back to ``kind`` (then ``family``)
as the track and ``"unknown"`` as the year; no instance is dropped because of
missing metadata.  ``--cli`` defaults to the native release CLI located the
same way as ``scripts/bench_solver.py``.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import shlex
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

SCHEMA_VERSION = "1"
ROOT = Path(__file__).resolve().parent.parent
RESULTS = {10: "sat", 20: "unsat", 1: "unknown"}
RESULT_KEYS = (
    "timeout_s",
    "timeout_ms",
    "exit_code",
    "status",
    "wall_ms",
    "conflicts",
    "propagations",
    "decisions",
    "peak_rss_kb",
    "stats",
)


def resolve_cli() -> Path:
    """Locate the native release CLI exactly like scripts/bench_solver.py."""
    base = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main"
    for name in ("main.exe", "main"):
        candidate = base / name
        if candidate.is_file():
            return candidate
    return base / ("main.exe" if os.name == "nt" else "main")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def dimacs_header(path: Path) -> tuple[int | None, int | None]:
    try:
        with path.open("r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                if line.startswith("p cnf "):
                    _, _, variables, clauses = line.split()
                    return int(variables), int(clauses)
    except (OSError, ValueError):
        pass
    return None, None


def run_quiescent(cli: Path, cnf: Path, budget: int, timeout: float) -> dict:
    command = [
        str(cli),
        "solve",
        "--json",
        "--budget",
        str(budget),
        "--timeout-ms",
        str(int(timeout * 1000)),
        str(cnf),
    ]
    started = time.perf_counter()
    try:
        completed = subprocess.run(
            command,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout + 5,
        )
    except subprocess.TimeoutExpired:
        return {
            "exit_code": None,
            "status": "timeout",
            "wall_ms": timeout * 1000.0,
            "detail": f"process exceeded {timeout + 5:g}s watchdog",
            "stats": {},
        }
    wall_ms = (time.perf_counter() - started) * 1000.0
    exit_code = completed.returncode
    status = RESULTS.get(exit_code, "error")
    detail = None
    payload: dict = {}
    try:
        parsed = json.loads(completed.stdout)
        if not isinstance(parsed, dict):
            raise ValueError("JSON root is not an object")
        payload = parsed
    except (json.JSONDecodeError, ValueError):
        if status != "error":
            status = "error"
        detail = "invalid JSON output"
    stats = payload.get("stats")
    if not isinstance(stats, dict):
        stats = {}
    result = {
        "exit_code": exit_code,
        "status": status,
        "wall_ms": wall_ms,
        "peak_rss_kb": payload.get("peak_rss_kb"),
        "reason": payload.get("reason"),
        "model_present": "model" in payload,
        "conflicts": stats.get("conflicts"),
        "propagations": stats.get("propagations"),
        "decisions": stats.get("decisions"),
        "restarts": stats.get("restarts"),
        "learnt": stats.get("learnt_clauses"),
        "deleted": stats.get("deleted_clauses"),
        "peak_learnt": stats.get("peak_learnt_clauses"),
        "stats": stats,
    }
    if status == "error" and detail is None:
        detail = (completed.stderr or completed.stdout or "")[-500:]
    if detail:
        result["detail"] = detail
    return result


def read_dimacs(path: Path) -> list[list[int]]:
    """Token-level DIMACS reader; tolerates clauses spanning lines and SATLIB
    files whose final clause lacks a trailing zero (which PySAT's parser rejects)."""
    clauses: list[list[int]] = []
    current: list[int] = []
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            stripped = line.strip()
            if not stripped or stripped.startswith("c") or stripped.startswith("%"):
                continue
            if stripped.startswith("p"):
                continue
            for token in stripped.split():
                value = int(token)
                if value == 0:
                    if current:
                        clauses.append(current)
                        current = []
                else:
                    current.append(value)
    if current:
        clauses.append(current)
    return clauses


def run_minisat_worker(cnf: Path, timeout: float) -> dict:
    """Run one MiniSat22 solve in-process; invoked in a child process by
    `run_minisat` so that a native crash in PySAT cannot kill the benchmark."""
    try:
        from pysat.solvers import Minisat22
    except ImportError:
        return {"status": "unavailable"}
    started = time.perf_counter()
    clauses = read_dimacs(cnf)
    parse_ms = (time.perf_counter() - started) * 1000.0
    import threading

    solver = Minisat22(bootstrap_with=clauses, use_timer=True)
    watchdog = threading.Timer(timeout, solver.interrupt)
    watchdog.daemon = True
    started = time.perf_counter()
    watchdog.start()
    try:
        solved = solver.solve_limited(expect_interrupt=True)
    finally:
        watchdog.cancel()
        wall_ms = (time.perf_counter() - started) * 1000.0
        try:
            stats = solver.accum_stats()
        except Exception:  # noqa: BLE001 - interrupted solver may refuse stats
            stats = {}
        solver.delete()
    if solved is None:
        return {"status": "timeout", "wall_ms": wall_ms, "parse_ms": parse_ms}
    return {
        "status": "sat" if solved else "unsat",
        "wall_ms": wall_ms,
        "parse_ms": parse_ms,
        "conflicts": stats.get("conflicts", 0),
        "decisions": stats.get("decisions", 0),
        "propagations": stats.get("propagations", 0),
    }


def run_minisat(cnf: Path, timeout: float) -> dict:
    """Isolate PySAT in a child process: native solvers can segfault or leak
    memory on very large instances, which must not abort the whole report."""
    command = [
        sys.executable, "-I", str(Path(__file__).resolve()),
        "--minisat-worker", str(cnf), str(timeout),
    ]
    started = time.perf_counter()
    try:
        completed = subprocess.run(
            command, capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=timeout + 10,
        )
    except subprocess.TimeoutExpired:
        return {"status": "timeout", "wall_ms": (time.perf_counter() - started) * 1000.0}
    if completed.returncode != 0 or not completed.stdout.strip():
        return {
            "status": "error",
            "wall_ms": (time.perf_counter() - started) * 1000.0,
            "detail": f"exit={completed.returncode} {completed.stderr[-200:]}",
        }
    try:
        return json.loads(completed.stdout)
    except json.JSONDecodeError:
        return {"status": "error", "wall_ms": (time.perf_counter() - started) * 1000.0}


def deterministic(first: dict, other: dict) -> bool:
    keys = ("status", "decisions", "propagations", "conflicts", "restarts", "learnt", "deleted")
    return all(first.get(key) == other.get(key) for key in keys)


def par2(runs: list[dict], timeout_ms: float) -> float:
    solved = [run["wall_ms"] for run in runs if run["status"] in ("sat", "unsat")]
    if len(solved) < len(runs):
        return 2.0 * timeout_ms
    sorted_walls = sorted(solved)
    return sorted_walls[len(sorted_walls) // 2]


def summarize_tier(runs: list[dict], timeout_s: float) -> dict:
    first = runs[0]
    timeout_ms = timeout_s * 1000.0
    walls = sorted(run["wall_ms"] for run in runs)
    peak_values = [run.get("peak_rss_kb") for run in runs if run.get("peak_rss_kb") is not None]
    return {
        "timeout_s": float(timeout_s),
        "timeout_ms": timeout_ms,
        "exit_code": first.get("exit_code"),
        "status": first["status"],
        "wall_ms": first["wall_ms"],
        "wall_ms_median": walls[len(walls) // 2],
        "conflicts": first.get("conflicts"),
        "propagations": first.get("propagations"),
        "decisions": first.get("decisions"),
        "restarts": first.get("restarts"),
        "learnt": first.get("learnt"),
        "deleted": first.get("deleted"),
        "peak_learnt": first.get("peak_learnt"),
        "peak_rss_kb": max(peak_values) if peak_values else None,
        "stats": first.get("stats") or {},
        "par2_ms": par2(runs, timeout_ms),
        "deterministic": all(deterministic(first, other) for other in runs[1:]),
        "runs": len(runs),
        "reason": first.get("reason"),
        "detail": first.get("detail"),
        "samples": [
            {
                "exit_code": run.get("exit_code"),
                "status": run.get("status"),
                "wall_ms": run.get("wall_ms"),
                "conflicts": run.get("conflicts"),
                "propagations": run.get("propagations"),
                "decisions": run.get("decisions"),
                "peak_rss_kb": run.get("peak_rss_kb"),
            }
            for run in runs
        ],
    }


def summarize_minisat(runs: list[dict], timeout_ms: float) -> dict:
    if any(run.get("status") == "unavailable" for run in runs):
        return {"status": "unavailable"}
    statuses = [run.get("status") for run in runs]
    if any(status in ("timeout", "error") for status in statuses):
        solved = [run["wall_ms"] for run in runs if run.get("status") in ("sat", "unsat")]
        wall = sorted(solved)[len(solved) // 2] if solved else timeout_ms
        return {
            "status": next(status for status in statuses if status in ("timeout", "error")),
            "wall_ms": wall,
            "par2_ms": 2.0 * timeout_ms,
            "conflicts": runs[0].get("conflicts"),
            "deterministic": len(set(statuses)) == 1,
        }
    walls = sorted(run["wall_ms"] for run in runs)
    return {
        "status": statuses[0],
        "wall_ms": walls[len(walls) // 2],
        "par2_ms": walls[len(walls) // 2],
        "conflicts": runs[0].get("conflicts"),
        "deterministic": len(set(statuses)) == 1,
    }


def manifest_track(entry: dict) -> str:
    track = entry.get("track")
    if track:
        return str(track)
    kind = entry.get("kind")
    if kind:
        return str(kind)
    family = entry.get("family")
    if family:
        return str(family)
    return "unknown"


def manifest_year(entry: dict) -> str:
    year = entry.get("year")
    if year is None or year == "":
        return "unknown"
    return str(year)


def resolve_instance_path(raw: str, manifest_dir: Path) -> Path | None:
    path = Path(raw)
    if path.is_absolute():
        return path if path.is_file() else None
    for base in (manifest_dir, ROOT, Path.cwd()):
        candidate = base / path
        if candidate.is_file():
            return candidate
    return None


def entry_from_manifest(entry: dict, manifest_dir: Path, parser: argparse.ArgumentParser) -> dict:
    raw_path = entry.get("path") or entry.get("name")
    if not raw_path:
        parser.error(f"manifest entry without path/name: {entry!r}")
    resolved = resolve_instance_path(str(raw_path), manifest_dir)
    if resolved is None:
        parser.error(f"instance not found: {raw_path} (manifest directory {manifest_dir})")
    digest = sha256_file(resolved)
    manifest_digest = entry.get("sha256")
    variables = entry.get("variables")
    clauses = entry.get("clauses")
    if variables is None or clauses is None:
        header_variables, header_clauses = dimacs_header(resolved)
        variables = header_variables if variables is None else variables
        clauses = header_clauses if clauses is None else clauses
    return {
        "name": entry.get("name") or Path(str(raw_path)).stem,
        "path": str(raw_path),
        "resolved_path": str(resolved),
        "track": manifest_track(entry),
        "year": manifest_year(entry),
        "family": entry.get("family"),
        "kind": entry.get("kind"),
        "expected": entry.get("expected", "unknown"),
        "sha256": digest,
        "size": resolved.stat().st_size,
        "variables": variables,
        "clauses": clauses,
        "manifest_sha256": manifest_digest,
        "sha256_matches": (digest == manifest_digest) if manifest_digest else None,
    }


def entry_from_instance(raw: str, parser: argparse.ArgumentParser) -> dict:
    path = Path(raw)
    if not path.is_absolute():
        path = Path.cwd() / path
    path = path.resolve()
    if not path.is_file():
        parser.error(f"--instance not found: {raw}")
    variables, clauses = dimacs_header(path)
    return {
        "name": path.stem,
        "path": raw,
        "resolved_path": str(path),
        "track": "adhoc",
        "year": "unknown",
        "family": "adhoc",
        "kind": "adhoc",
        "expected": "unknown",
        "sha256": sha256_file(path),
        "size": path.stat().st_size,
        "variables": variables,
        "clauses": clauses,
        "manifest_sha256": None,
        "sha256_matches": None,
    }


def collect_entries(args: argparse.Namespace, parser: argparse.ArgumentParser) -> tuple[list[dict], str]:
    entries: list[dict] = []
    sources: list[str] = []
    if args.manifest:
        manifest_path: Path = args.manifest
        if not manifest_path.is_file():
            parser.error(f"manifest not found: {manifest_path}")
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        source = manifest.get("source") or manifest.get("notes") or str(manifest_path)
        sources.append(str(source))
        listed = manifest.get("instances")
        if not isinstance(listed, list):
            parser.error(f"manifest has no instances[]: {manifest_path}")
        for entry in listed:
            entries.append(entry_from_manifest(entry, manifest_path.parent, parser))
    if args.instance:
        for raw in args.instance:
            entries.append(entry_from_instance(raw, parser))
        sources.append("explicit --instance")
    if args.track:
        wanted = {str(value).casefold() for value in args.track}
        entries = [entry for entry in entries if str(entry["track"]).casefold() in wanted]
    if args.year:
        wanted = {str(value).casefold() for value in args.year}
        entries = [entry for entry in entries if str(entry["year"]).casefold() in wanted]
    if args.limit is not None:
        entries = entries[: args.limit]
    return entries, "; ".join(sources) if sources else "explicit --instance"


def stats_for_tier(instances: list[dict], index: int, repetitions: int) -> dict:
    results = [instance["results"][index] for instance in instances]
    statuses = [result["status"] for result in results]
    solved = [result for result in results if result["status"] in ("sat", "unsat")]
    return {
        "instances": len(results),
        "sat": statuses.count("sat"),
        "unsat": statuses.count("unsat"),
        "unknown": statuses.count("unknown"),
        "timeout": statuses.count("timeout"),
        "error": statuses.count("error"),
        "failed": sum(1 for status in statuses if status in ("timeout", "error")),
        "solved": len(solved),
        "conflicts": sum(result.get("conflicts") or 0 for result in results),
        "propagations": sum(result.get("propagations") or 0 for result in results),
        "par2_ms": sum(result["par2_ms"] for result in results),
        "par2_s": sum(result["par2_ms"] for result in results) / 1000.0,
        "runs": len(solved) * repetitions,
        "deterministic": sum(1 for result in solved if result["deterministic"]) * repetitions,
    }


def mini_stats_for_tier(instances: list[dict], index: int, repetitions: int) -> dict:
    results = [instance["results"][index].get("minisat", {}) for instance in instances]
    statuses = [result.get("status", "unavailable") for result in results]
    solved = [result for result in results if result.get("status") in ("sat", "unsat")]
    return {
        "instances": len(results),
        "sat": statuses.count("sat"),
        "unsat": statuses.count("unsat"),
        "unknown": statuses.count("unknown"),
        "timeout": statuses.count("timeout"),
        "error": statuses.count("error"),
        "failed": sum(1 for status in statuses if status in ("timeout", "error")),
        "unavailable": statuses.count("unavailable"),
        "skipped": statuses.count("skipped"),
        "conflicts": sum(result.get("conflicts") or 0 for result in results),
        "par2_ms": sum(result.get("par2_ms") or 0 for result in results),
        "par2_s": sum(result.get("par2_ms") or 0 for result in results) / 1000.0,
        "runs": len(solved) * repetitions,
        "deterministic": sum(1 for result in solved if result.get("deterministic")) * repetitions,
    }


def build_summary(instances: list[dict], tiers: list[float], repetitions: int) -> dict:
    primary_index = len(tiers) - 1
    by_timeout = {
        f"{tier:g}": stats_for_tier(instances, index, repetitions)
        for index, tier in enumerate(tiers)
    }
    by_track: dict[str, dict] = {}
    for track in sorted({str(instance["track"]) for instance in instances}):
        rows = [instance for instance in instances if str(instance["track"]) == track]
        by_track[track] = {
            "instances": len(rows),
            "by_timeout": {
                f"{tier:g}": stats_for_tier(rows, index, repetitions)
                for index, tier in enumerate(tiers)
            },
        }
        by_track[track].update(by_track[track]["by_timeout"][f"{tiers[primary_index]:g}"])
    primary = dict(by_timeout[f"{tiers[primary_index]:g}"])
    summary = {
        "instances": len(instances),
        "timeouts_s": tiers,
        "primary_timeout_s": tiers[primary_index],
        "by_timeout": by_timeout,
        "by_track": by_track,
    }
    summary.update(primary)
    return summary


def toolchain_info(cli: Path) -> dict:
    try:
        completed = subprocess.run(
            ["moon", "version", "--all"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        raw = completed.stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        raw = ""
    components = {}
    for line in raw.splitlines():
        parts = line.split()
        if parts:
            components[parts[0]] = line.strip()
    return {
        "moon": raw or "unavailable",
        "components": components,
        "python": platform.python_version(),
        "cli": str(cli),
    }


def machine_info() -> dict:
    return {
        "platform": platform.platform(),
        "system": platform.system(),
        "release": platform.release(),
        "version": platform.version(),
        "machine": platform.machine(),
        "processor": platform.processor(),
        "python": platform.python_version(),
    }


def write_outputs(report: dict, json_path: Path | None, markdown_path: Path | None) -> None:
    if json_path:
        json_path.parent.mkdir(parents=True, exist_ok=True)
        json_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    if markdown_path:
        markdown_path.parent.mkdir(parents=True, exist_ok=True)
        markdown_path.write_text(markdown(report), encoding="utf-8")


def run_benchmark(
    entries: list[dict],
    cli: Path,
    budget: int,
    tiers: list[float],
    repetitions: int,
    skip_minisat: bool,
    meta: dict,
) -> dict:
    instances = []
    for entry in entries:
        cnf = Path(entry["resolved_path"])
        results = []
        for tier in tiers:
            runs = [run_quiescent(cli, cnf, budget, tier) for _ in range(repetitions)]
            tier_result = summarize_tier(runs, tier)
            tier_result["minisat"] = (
                {"status": "skipped"}
                if skip_minisat
                else summarize_minisat(
                    [run_minisat(cnf, tier) for _ in range(repetitions)],
                    tier * 1000.0,
                )
            )
            results.append(tier_result)
        instances.append(
            {
                "name": entry["name"],
                "path": entry["path"],
                "resolved_path": entry["resolved_path"],
                "track": entry["track"],
                "year": entry["year"],
                "family": entry.get("family"),
                "kind": entry.get("kind"),
                "expected": entry.get("expected", "unknown"),
                "sha256": entry["sha256"],
                "size": entry["size"],
                "variables": entry.get("variables"),
                "clauses": entry.get("clauses"),
                "manifest_sha256": entry.get("manifest_sha256"),
                "sha256_matches": entry.get("sha256_matches"),
                "results": results,
            }
        )
    return {
        "schema_version": SCHEMA_VERSION,
        "machine": meta["machine"],
        "toolchain": meta["toolchain"],
        "config": meta["config"],
        "environment": meta["environment"],
        "summary": build_summary(instances, tiers, repetitions),
        "instances": instances,
    }


def markdown(report: dict) -> str:
    config = report["config"]
    environment = report["environment"]
    machine = report["machine"]
    toolchain = report["toolchain"]
    tiers = config["timeouts_s"]
    primary_tier = tiers[-1]
    lines: list[str] = []
    lines.append(f"# {environment['title']}")
    lines.append("")
    lines.append("本文件由 `scripts/bench_public.py` 生成。")
    lines.append(f"实例集合：{environment['source']}。")
    if environment.get("note"):
        lines.append(environment["note"])
    lines.append("")
    lines.append(f"- 日期：{environment['date']}")
    lines.append(f"- 机器：{machine['system']} {machine['release']} {machine['machine']}（{machine['platform']}）")
    lines.append(f"- 工具链：`{toolchain.get('moon', 'unavailable')}`")
    lines.append(f"- Python：`{toolchain.get('python', '-')}`；CLI：`{toolchain.get('cli', '-')}`")
    lines.append(
        f"- 冲突预算：{config['budget']}；timeout 档："
        + "、".join(f"{tier:g} 秒" for tier in tiers)
        + f"；重复次数：{config['repetitions']}"
    )
    lines.append(f"- 命令：`{config['command']}`")
    lines.append(
        "- quiescent 的墙钟与 RSS 包含进程启动、DIMACS 解析与 JSON 输出；"
        "MiniSat22 的墙钟只包含 `solve_limited`，解析单独记录。两者不是内核速度比。"
    )
    lines.append("")

    lines.append("## 汇总")
    lines.append("")
    lines.append("| timeout 档 | 实例 | SAT | UNSAT | UNKNOWN | 超时 | 错误 | 总冲突 | PAR-2 总和 (秒) | 已判定统计一致 |")
    lines.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for tier in tiers:
        entry = report["summary"]["by_timeout"][f"{tier:g}"]
        lines.append(
            f"| {tier:g}s | {entry['instances']} | {entry['sat']} | {entry['unsat']} | "
            f"{entry['unknown']} | {entry['timeout']} | {entry['error']} | {entry['conflicts']} | "
            f"{entry['par2_s']:.2f} | {entry['deterministic']}/{entry['runs']} |"
        )
    lines.append("")
    lines.append(
        f"顶层 `summary` 的计数、PAR-2 与总冲突取最大 timeout 档（{primary_tier:g} 秒）；"
        "各档明细保留在 `summary.by_timeout` 中。"
    )
    lines.append("")

    mini_rows = []
    for index, tier in enumerate(tiers):
        mini = mini_stats_for_tier(report["instances"], index, config["repetitions"])
        if mini["unavailable"] == mini["instances"] or mini["skipped"] == mini["instances"]:
            continue
        mini_rows.append((tier, mini))
    if mini_rows:
        lines.append("### MiniSat22 对照")
        lines.append("")
        lines.append("| timeout 档 | SAT | UNSAT | UNKNOWN | 超时/错误 | 总冲突 | PAR-2 总和 (秒) |")
        lines.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: |")
        for tier, mini in mini_rows:
            lines.append(
                f"| {tier:g}s | {mini['sat']} | {mini['unsat']} | {mini['unknown']} | "
                f"{mini['failed']} | {mini['conflicts']} | {mini['par2_s']:.2f} |"
            )
        lines.append("")

    tracks: dict[str, list[dict]] = {}
    for instance in report["instances"]:
        tracks.setdefault(str(instance["track"]), []).append(instance)
    for track in sorted(tracks):
        rows = tracks[track]
        years = sorted({str(instance["year"]) for instance in rows})
        primary = stats_for_tier(rows, len(tiers) - 1, config["repetitions"])
        lines.append(f"## 赛道：{track}")
        lines.append("")
        lines.append(f"实例数：{len(rows)}；年份：{', '.join(years)}。")
        lines.append(
            f"本赛道汇总（timeout={primary_tier:g} 秒）：SAT={primary['sat']}，"
            f"UNSAT={primary['unsat']}，UNKNOWN={primary['unknown']}，"
            f"超时={primary['timeout']}，错误={primary['error']}，"
            f"总冲突={primary['conflicts']}，PAR-2={primary['par2_s']:.2f} 秒。"
        )
        lines.append("")
        lines.append(
            "| 实例 | 年份 | 期望 | timeout | 状态 | 退出码 | 冲突 | 传播 | 决策 | 墙钟中位 ms | RSS KB | PAR-2 ms | 确定 | MiniSat22 |"
        )
        lines.append("| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |")
        for instance in rows:
            for result in instance["results"]:
                mini = result.get("minisat") or {}
                mini_status = mini.get("status", "-")
                if mini_status == "skipped":
                    mini_status = "跳过"
                elif mini_status == "unavailable":
                    mini_status = "不可用"
                wall = result.get("wall_ms_median")
                conflicts = result.get("conflicts")
                deterministic_cell = (
                    "—"
                    if result["status"] not in ("sat", "unsat")
                    else ("是" if result["deterministic"] else "否")
                )
                lines.append(
                    f"| {instance['name']} | {instance['year']} | {instance['expected']} | "
                    f"{result['timeout_s']:g}s | {result['status']} | "
                    f"{result['exit_code'] if result['exit_code'] is not None else '-'} | "
                    f"{conflicts if conflicts is not None else '-'} | "
                    f"{result.get('propagations') if result.get('propagations') is not None else '-'} | "
                    f"{result.get('decisions') if result.get('decisions') is not None else '-'} | "
                    f"{wall:.1f} | "
                    f"{result.get('peak_rss_kb') if result.get('peak_rss_kb') is not None else '-'} | "
                    f"{result['par2_ms']:.0f} | {deterministic_cell} | {mini_status} |"
                )
        lines.append("")

    lines.append("未决（UNKNOWN）与超时实例如实保留，不剔除；每个实例在每个 timeout 档都有一行。")
    lines.append("")
    lines.append("## 报告格式")
    lines.append("")
    lines.append(
        '- `schema_version`：固定字符串 `"1"`，字段语义变化时递增。'
    )
    lines.append("- `machine`：`platform`/`system`/`release`/`machine`/`processor`/`python`。")
    lines.append("- `toolchain`：`moon version --all` 原文、拆分组件、Python 版本与 CLI 路径。")
    lines.append("- `config`：manifest、显式实例、过滤条件、预算、timeout 档、重复次数、CLI 与完整命令。")
    lines.append(
        "- `instances[]`：`name`、`path`、`track`、`year`、`sha256`、`size`、`expected`，"
        "以及每个 timeout 档的 `results[]`（`exit_code`、`status`、`wall_ms`、`conflicts`、"
        "`propagations`、`decisions`、`peak_rss_kb`、`stats`、`par2_ms`、`deterministic`、`samples`）。"
    )
    lines.append(
        "- `summary`：各 timeout 档的 SAT/UNSAT/UNKNOWN/timeout/error 计数、总冲突、PAR-2、"
        "以及按赛道（`by_track`）的同一组计数。"
    )
    lines.append("- manifest 缺少 `track` 时回退到 `kind`（再回退 `family`）；缺少 `year` 时记为 `unknown`。")
    lines.append("")
    lines.append("## 复现")
    lines.append("")
    lines.append("```powershell")
    lines.append(config["command"])
    lines.append("```")
    lines.append("")
    lines.append(
        "需要 `python-sat`（`pip install python-sat`）才能运行 MiniSat22 对照；"
        "未安装时表格标记为 `不可用`，JSON 中为 `unavailable`。"
    )
    lines.append("")
    return "\n".join(lines)


def build_meta(
    args: argparse.Namespace,
    cli: Path,
    tiers: list[float],
    repetitions: int,
    source: str,
) -> dict:
    command = shlex.join([sys.executable, "-I", "-B", *sys.argv])
    config = {
        "manifest": str(args.manifest) if args.manifest else None,
        "instances": [str(value) for value in (args.instance or [])],
        "track": [str(value) for value in (args.track or [])],
        "year": [str(value) for value in (args.year or [])],
        "limit": args.limit,
        "budget": args.budget,
        "timeouts_s": tiers,
        "repetitions": repetitions,
        "skip_minisat": bool(args.skip_minisat),
        "cli": str(cli),
        "json": str(args.json) if args.json else None,
        "markdown": str(args.markdown) if args.markdown else None,
        "command": command,
    }
    toolchain = toolchain_info(cli)
    machine = machine_info()
    environment = {
        "date": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
        "platform": f"{machine['system']} {machine['release']} {machine['machine']}",
        "moon": toolchain.get("moon", "unavailable"),
        "budget": args.budget,
        "timeout_s": tiers[-1],
        "timeouts_s": tiers,
        "repetitions": repetitions,
        "source": source,
        "title": args.title,
        "note": args.note,
    }
    return {
        "machine": machine,
        "toolchain": toolchain,
        "config": config,
        "environment": environment,
    }


def self_test(args: argparse.Namespace, cli: Path, tiers: list[float]) -> int:
    cases = (
        ("examples/formula.cnf", "unsat", 20),
        ("examples/formula_sat.cnf", "sat", 10),
    )
    entries = []
    expected_by_name = {}
    for relative, expected, _ in cases:
        path = ROOT / relative
        if not path.is_file():
            print(f"SELF-TEST FAIL missing repository formula: {path}", file=sys.stderr)
            return 1
        variables, clauses = dimacs_header(path)
        entries.append(
            {
                "name": path.stem,
                "path": relative,
                "resolved_path": str(path),
                "track": "self-test",
                "year": "unknown",
                "family": "self-test",
                "kind": "self-test",
                "expected": expected,
                "sha256": sha256_file(path),
                "size": path.stat().st_size,
                "variables": variables,
                "clauses": clauses,
                "manifest_sha256": None,
                "sha256_matches": None,
            }
        )
        expected_by_name[path.stem] = (expected, 20 if expected == "unsat" else 10)
    repetitions = max(2, args.repetitions)
    meta = build_meta(args, cli, tiers, repetitions, "repository self-test formulas")
    report = run_benchmark(entries, cli, args.budget, tiers, repetitions, True, meta)
    write_outputs(report, args.json, args.markdown)

    failures: list[str] = []

    def check(condition: bool, message: str) -> None:
        if not condition:
            failures.append(message)

    check(report.get("schema_version") == SCHEMA_VERSION, "schema_version missing or wrong")
    check(isinstance(report.get("machine"), dict) and report["machine"], "machine missing")
    check(isinstance(report.get("toolchain"), dict) and report["toolchain"], "toolchain missing")
    check(isinstance(report.get("config"), dict) and report["config"], "config missing")
    check(len(report.get("instances", [])) == len(cases), "instance count changed")
    summary = report.get("summary", {})
    for key in ("sat", "unsat", "unknown", "timeout", "error", "conflicts", "par2_ms"):
        check(key in summary, f"summary.{key} missing")
    check(len(report.get("instances", [])) == len(entries), "instances were dropped")
    for instance in report.get("instances", []):
        for key in ("name", "path", "track", "year", "sha256", "size", "results"):
            check(key in instance, f"{instance.get('name')}: instance.{key} missing")
        check(len(instance.get("sha256", "")) == 64, f"{instance.get('name')}: sha256 length")
        check(instance.get("size", 0) > 0, f"{instance.get('name')}: size")
        check(len(instance.get("results", [])) == len(tiers), f"{instance.get('name')}: timeout tiers")
        expected, expected_exit = expected_by_name[instance["name"]]
        for result in instance.get("results", []):
            for key in RESULT_KEYS:
                check(key in result, f"{instance['name']}: result.{key} missing")
            check(result.get("status") == expected, f"{instance['name']}: expected {expected}, got {result.get('status')}")
            check(result.get("exit_code") == expected_exit, f"{instance['name']}: expected exit {expected_exit}")
            check(result.get("par2_ms", 0) > 0, f"{instance['name']}: par2_ms not positive")
            check(isinstance(result.get("stats"), dict), f"{instance['name']}: stats not an object")
    check(summary.get("sat") == 1, "summary.sat should be 1")
    check(summary.get("unsat") == 1, "summary.unsat should be 1")
    check(summary.get("timeout") == 0, "summary.timeout should be 0")
    check(isinstance(summary.get("conflicts"), int), "summary.conflicts not an integer")
    check(summary.get("par2_ms", 0) > 0, "summary.par2_ms not positive")

    for instance in report.get("instances", []):
        for result in instance.get("results", []):
            print(
                f"SELF-TEST instance={instance['name']} timeout={result['timeout_s']:g}s "
                f"status={result['status']} exit={result['exit_code']} "
                f"conflicts={result.get('conflicts')} deterministic={result['deterministic']}"
            )
    if failures:
        for failure in failures:
            print(f"SELF-TEST FAIL {failure}", file=sys.stderr)
        return 1
    print(f"SELF-TEST PASS instances={len(report['instances'])} tiers={len(tiers)}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--minisat-worker", nargs=2)
    parser.add_argument("--instance", action="append", default=[], help="explicit CNF path; repeatable")
    parser.add_argument("--track", action="append", default=[], help="filter by track; repeatable")
    parser.add_argument("--year", action="append", default=[], help="filter by year; repeatable")
    parser.add_argument("--limit", type=int)
    parser.add_argument("--budget", type=int, default=100_000)
    parser.add_argument(
        "--timeout",
        type=float,
        action="append",
        default=None,
        help="wall-clock tier in seconds; repeatable, default 60",
    )
    parser.add_argument("--repetitions", type=int, default=3)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--markdown", type=Path)
    parser.add_argument("--skip-minisat", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--title", default="公开 SAT 基准")
    parser.add_argument("--note", default="")
    args = parser.parse_args()

    if args.minisat_worker:
        cnf_path, timeout_text = args.minisat_worker
        print(json.dumps(run_minisat_worker(Path(cnf_path), float(timeout_text))))
        return 0

    tiers = sorted({float(value) for value in (args.timeout or [60.0])})
    if any(tier <= 0 for tier in tiers):
        parser.error("--timeout values must be positive")
    if args.repetitions < 1:
        parser.error("--repetitions must be >= 1")
    if args.budget < 0:
        parser.error("--budget must be >= 0")
    if args.limit is not None and args.limit < 0:
        parser.error("--limit must be >= 0")

    cli = Path(args.cli) if args.cli else resolve_cli()
    if not cli.is_absolute():
        cli = (Path.cwd() / cli).resolve()
    if not cli.is_file():
        print(
            f"CLI not found: {cli}; run `moon build --target native --release` "
            "or pass --cli",
            file=sys.stderr,
        )
        return 2

    if args.self_test:
        return self_test(args, cli, tiers)

    if not args.manifest and not args.instance:
        parser.error("provide --manifest, at least one --instance, or --self-test")

    entries, source = collect_entries(args, parser)
    if not entries:
        parser.error("no instances selected after --track/--year/--limit filtering")

    meta = build_meta(args, cli, tiers, args.repetitions, source)
    report = run_benchmark(
        entries, cli, args.budget, tiers, args.repetitions, args.skip_minisat, meta
    )
    write_outputs(report, args.json, args.markdown)
    summary = report["summary"]
    print(
        f"instances={len(report['instances'])} tiers={','.join(f'{tier:g}' for tier in tiers)} "
        f"sat={summary['sat']} unsat={summary['unsat']} unknown={summary['unknown']} "
        f"timeout={summary['timeout']} error={summary['error']} conflicts={summary['conflicts']} "
        f"par2_s={summary['par2_s']:.2f} deterministic={summary['deterministic']}/{summary['runs']}",
        flush=True,
    )
    return 0 if summary["failed"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
