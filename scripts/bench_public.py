#!/usr/bin/env python3
"""Run the pinned public SATLIB subset through quiescent and MiniSat22.

Every instance is run `--repetitions` times with the same conflict budget and
wall-clock cap. Determinism is checked on the solver statistics (not on wall
time or RSS). PAR-2 charges twice the wall cap for unsolved instances.

Usage:
    python scripts/fetch_public.py --cache CACHE
    python scripts/bench_public.py --manifest CACHE/manifest.json \
        --cli _build/native/release/build/cmd/main/main.exe \
        --budget 100000 --timeout 60 --repetitions 3 \
        --json _build/public/results.json --markdown docs/PUBLIC-BENCHMARKS.md
"""
from __future__ import annotations

import argparse
import json
import platform
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

RESULTS = {10: "sat", 20: "unsat", 1: "unknown"}


def run_quiescent(cli: Path, cnf: Path, budget: int, timeout: float) -> dict:
    command = [str(cli), "solve", "--json", "--budget", str(budget), "--timeout-ms", str(int(timeout * 1000)), str(cnf)]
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
        return {"status": "timeout", "wall_ms": timeout * 1000.0}
    wall_ms = (time.perf_counter() - started) * 1000.0
    status = RESULTS.get(completed.returncode)
    if status is None:
        return {"status": "error", "wall_ms": wall_ms, "detail": (completed.stderr or completed.stdout)[-500:]}
    try:
        payload = json.loads(completed.stdout)
    except json.JSONDecodeError:
        return {"status": "error", "wall_ms": wall_ms, "detail": "invalid JSON output"}
    stats = payload.get("stats", {})
    return {
        "status": status,
        "wall_ms": wall_ms,
        "peak_rss_kb": payload.get("peak_rss_kb"),
        "decisions": stats.get("decisions"),
        "propagations": stats.get("propagations"),
        "conflicts": stats.get("conflicts"),
        "restarts": stats.get("restarts"),
        "learnt": stats.get("learnt_clauses"),
        "deleted": stats.get("deleted_clauses"),
        "peak_learnt": stats.get("peak_learnt_clauses"),
    }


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


def summarize(name: str, runs: list[dict], timeout_ms: float) -> dict:
    first = runs[0]
    return {
        "name": name,
        "status": first["status"],
        "deterministic": all(deterministic(first, other) for other in runs[1:]),
        "wall_ms_median": sorted(run["wall_ms"] for run in runs)[len(runs) // 2],
        "wall_ms": first["wall_ms"],
        "conflicts": first.get("conflicts"),
        "decisions": first.get("decisions"),
        "propagations": first.get("propagations"),
        "restarts": first.get("restarts"),
        "learnt": first.get("learnt"),
        "deleted": first.get("deleted"),
        "peak_learnt": first.get("peak_learnt"),
        "peak_rss_kb": first.get("peak_rss_kb"),
        "par2_ms": par2(runs, timeout_ms),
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


def markdown(report: dict) -> str:
    meta = report["environment"]
    lines = []
    lines.append(f"# {meta['title']}")
    lines.append("")
    lines.append("本文件由 `scripts/bench_public.py` 生成。")
    lines.append(f"实例集合：{meta['source']}；逐实例来源与 SHA-256 记录在缓存目录的 `manifest.json` 中。")
    if meta.get("note"):
        lines.append(meta["note"])
    lines.append("")
    lines.append(f"- 日期：{meta['date']}")
    lines.append(f"- 机器：{meta['platform']}")
    lines.append(f"- MoonBit：`{meta['moon']}`")
    lines.append(f"- 冲突预算：{meta['budget']}；墙钟上限：{meta['timeout_s']} 秒；重复次数：{meta['repetitions']}")
    lines.append("- quiescent 的墙钟与 RSS 包含进程启动、DIMACS 解析与 JSON 输出；MiniSat22 的墙钟只包含 `solve_limited`，解析单独记录。两者不是内核速度比。")
    lines.append("")
    summary = report["summary"]
    lines.append("## 汇总")
    lines.append("")
    lines.append("| 求解器 | SAT | UNSAT | UNKNOWN | 超时/错误 | 总冲突 | PAR-2 总和 (秒) | 已判定统计一致 |")
    lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
    for key, label in (("quiescent", "quiescent"), ("minisat", "MiniSat22")):
        entry = summary[key]
        if entry.get("unavailable"):
            lines.append(f"| {label} | - | - | - | - | - | - | 未安装 |")
            continue
        lines.append(
            f"| {label} | {entry['sat']} | {entry['unsat']} | {entry['unknown']} | {entry['failed']} | "
            f"{entry['conflicts']} | {entry['par2_s']:.2f} | "
            + f"{entry['deterministic']}/{entry['runs']} |"
        )
    agree = sum(
        1
        for row in report["instances"]
        if row["quiescent"]["status"] in ("sat", "unsat")
        and row["quiescent"]["status"] == row["minisat"].get("status")
    )
    solved = sum(1 for row in report["instances"] if row["quiescent"]["status"] in ("sat", "unsat"))
    lines.append("")
    lines.append(f"已判定实例的结论一致：{agree}/{solved}（只比较两边都给出 SAT/UNSAT 的实例）。")
    lines.append("")
    lines.append("## 单实例结果")
    lines.append("")
    lines.append("| 实例 | 家族 | 预期 | quiescent | 冲突 | 墙钟 ms | 峰值学习子句 | RSS KB | MiniSat22 | 冲突 | 墙钟 ms | PAR-2 ms | 一致 |")
    lines.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for row in report["instances"]:
        mini = row["minisat"]
        mini_cell = mini.get("status", "-")
        mini_conflicts = mini.get("conflicts", "-")
        mini_wall = f"{mini['wall_ms']:.1f}" if "wall_ms" in mini else "-"
        lines.append(
            f"| {row['name']} | {row['family']} | {row['expected']} | {row['quiescent']['status']} | "
            f"{row['quiescent'].get('conflicts', '-')} | {row['quiescent']['wall_ms']:.1f} | "
            f"{row['quiescent'].get('peak_learnt', '-')} | {row['quiescent'].get('peak_rss_kb', '-')} | "
            f"{mini_cell} | {mini_conflicts} | {mini_wall} | {row['quiescent']['par2_ms']:.0f} | "
            + (
                "—"
                if row["quiescent"]["status"] not in ("sat", "unsat")
                else ("是" if row["quiescent"]["deterministic"] else "否")
            )
            + " |"
        )
    lines.append("")
    lines.append("结论范围：只覆盖上述实例、预算与本机工具链；未决与超时如实保留，不做剔除。")
    lines.append("")
    lines.append("## 复现")
    lines.append("")
    lines.append("```powershell")
    lines.append("python scripts/fetch_public.py --cache $env:LOCALAPPDATA/quiescent-satlib")
    lines.append("moon build cmd/main --release")
    lines.append("python scripts/bench_public.py --manifest $env:LOCALAPPDATA/quiescent-satlib/manifest.json `")
    lines.append("  --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 60 --repetitions 3 `")
    lines.append("  --json _build/public/results.json --markdown docs/PUBLIC-BENCHMARKS.md")
    lines.append("```")
    lines.append("")
    lines.append("需要 `python-sat`（`pip install python-sat`）才能运行 MiniSat22 对照；未安装时表格标记为 `unavailable`。")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--minisat-worker", nargs=2)
    parser.add_argument("--budget", type=int, default=100_000)
    parser.add_argument("--timeout", type=float, default=60.0)
    parser.add_argument("--repetitions", type=int, default=3)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--markdown", type=Path)
    parser.add_argument("--skip-minisat", action="store_true")
    parser.add_argument("--limit", type=int)
    parser.add_argument("--title", default="公开 SAT 基准")
    parser.add_argument("--note", default="")
    args = parser.parse_args()
    if args.minisat_worker:
        cnf_path, timeout_text = args.minisat_worker
        print(json.dumps(run_minisat_worker(Path(cnf_path), float(timeout_text))))
        return 0

    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    cache = args.manifest.parent
    entries = manifest["instances"][: args.limit] if args.limit else manifest["instances"]
    runs_by_instance = []
    mini_runs = []
    for entry in entries:
        cnf = cache / entry["path"]
        runs = [run_quiescent(args.cli, cnf, args.budget, args.timeout) for _ in range(args.repetitions)]
        summary = summarize(entry["name"], runs, args.timeout * 1000.0)
        summary.update(external=entry["path"], family=entry["family"], expected=entry["expected"])
        runs_by_instance.append(summary)
        mini = (
            {"status": "skipped"}
            if args.skip_minisat
            else summarize_minisat(
                [run_minisat(cnf, args.timeout) for _ in range(args.repetitions)],
                args.timeout * 1000.0,
            )
        )
        mini_runs.append((entry["name"], mini))

    instances = []
    for summary, (_, mini) in zip(runs_by_instance, mini_runs):
        instances.append(
            {
                "name": summary["name"],
                "family": summary["family"],
                "expected": summary["expected"],
                "quiescent": summary,
                "minisat": mini,
            }
        )

    def aggregate(key: str, rows: list[dict]) -> dict:
        if key == "quiescent":
            statuses = [row["quiescent"]["status"] for row in rows]
            conflicts = sum(row["quiescent"].get("conflicts") or 0 for row in rows)
            par = sum(row["quiescent"]["par2_ms"] for row in rows)
            resolved = [
                row for row in rows
                if row["quiescent"]["status"] in ("sat", "unsat")
            ]
            runs = len(resolved) * args.repetitions
            deterministic_count = (
                sum(1 for row in resolved if row["quiescent"]["deterministic"])
                * args.repetitions
            )
        else:
            statuses = [row["minisat"].get("status", "unavailable") for row in rows]
            conflicts = sum(row["minisat"].get("conflicts") or 0 for row in rows)
            par = sum(row["minisat"].get("par2_ms") or 0 for row in rows)
            resolved = [
                row for row in rows
                if row["minisat"].get("status") in ("sat", "unsat")
            ]
            runs = len(resolved) * args.repetitions
            deterministic_count = sum(
                1 for row in resolved if row["minisat"].get("deterministic")
            ) * args.repetitions
        return {
            "sat": statuses.count("sat"),
            "unsat": statuses.count("unsat"),
            "unknown": statuses.count("unknown"),
            "failed": sum(1 for status in statuses if status in ("timeout", "error")),
            "conflicts": conflicts,
            "par2_s": par / 1000.0,
            "runs": runs,
            "deterministic": deterministic_count,
            "unavailable": "unavailable" in statuses,
        }

    report = {
        "environment": {
            "date": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
            "platform": f"{platform.system()} {platform.release()} {platform.machine()}",
            "moon": subprocess.run(["moon", "version", "--all"], capture_output=True, text=True).stdout.strip().replace("\n", "; "),
            "budget": args.budget,
            "timeout_s": args.timeout,
            "repetitions": args.repetitions,
            "source": manifest["source"],
            "title": args.title,
            "note": args.note,
        },
        "summary": {
            "quiescent": aggregate("quiescent", instances),
            "minisat": aggregate("minisat", instances),
        },
        "instances": instances,
    }
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    if args.markdown:
        args.markdown.write_text(markdown(report), encoding="utf-8")
    summary = report["summary"]["quiescent"]
    print(
        f"instances={len(instances)} sat={summary['sat']} unsat={summary['unsat']} "
        f"unknown={summary['unknown']} failed={summary['failed']} conflicts={summary['conflicts']} "
        f"par2_s={summary['par2_s']:.2f} deterministic={summary['deterministic']}/{summary['runs']}",
        flush=True,
    )
    return 0 if summary["failed"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
