"""Reproducible end-to-end benchmark runner for Quiescent's bundled CNFs.

Usage:
  python -I scripts/bench_solver.py [--runs 10] [--budget 1000000]

Builds the native release CLI, runs each selected instance repeatedly, verifies
exit status and deterministic solver statistics, and reports median wall time.
Times include process startup, input parsing, solving, and output.
"""

import argparse
import os
import re
import statistics
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def resolve_cli():
    """MoonBit emits main.exe on every platform; accept a bare name as fallback."""
    base = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main"
    for name in ("main.exe", "main"):
        candidate = base / name
        if candidate.is_file():
            return candidate
    return base / ("main.exe" if os.name == "nt" else "main")


CLI = resolve_cli()
STATS = re.compile(rb"c stats (.+)")
MEMORY = re.compile(rb"c memory peak_rss_kb=(\d+)")
CASES = [
    ("random-3sat-100", "examples/bench/random_3sat_100_426_seed12345.cnf", 10),
    ("php-7-6", "examples/bench/php_7_6.cnf", 20),
    ("php-8-7", "_build/php_8_7.cnf", 20),
]


def write_php(holes, path):
    pigeons = holes + 1
    var = lambda pigeon, hole: pigeon * holes + hole + 1
    clauses = [[var(pigeon, hole) for hole in range(holes)] for pigeon in range(pigeons)]
    clauses.extend(
        [-var(pigeon, hole), -var(other, hole)]
        for hole in range(holes)
        for pigeon in range(pigeons)
        for other in range(pigeon + 1, pigeons)
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii", newline="\n") as output:
        output.write(f"p cnf {pigeons * holes} {len(clauses)}\n")
        for clause in clauses:
            output.write(" ".join(map(str, clause)) + " 0\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--budget", type=int, default=1_000_000)
    parser.add_argument("--cli", type=Path, default=CLI)
    args = parser.parse_args()
    if args.runs < 2 or args.budget < 0:
        parser.error("--runs must be >= 2 and --budget must be >= 0")
    write_php(7, ROOT / "_build" / "php_8_7.cnf")
    cli = args.cli.resolve()
    if not cli.is_file():
        parser.error(f"CLI not found: {cli}; run moon build --target native --release")

    print(f"CLI: {cli}")
    print(f"Runs: {args.runs}; budget: {args.budget}; clock: perf_counter wall time")
    print("Times include process startup, parsing, solving, and output.")
    for name, relative_input, expected_exit in CASES:
        instance = ROOT / relative_input
        if not instance.is_file():
            parser.error(f"input not found: {instance}")
        samples = []
        peak_rss = []
        stable_stats = None
        for index in range(args.runs):
            start = time.perf_counter()
            proc = subprocess.run(
                [str(cli), "solve", "--quiet", "--budget", str(args.budget), str(instance)],
                cwd=ROOT,
                capture_output=True,
            )
            elapsed = time.perf_counter() - start
            if proc.returncode != expected_exit:
                raise SystemExit(
                    f"{name}: run {index + 1} exit={proc.returncode}, expected={expected_exit}; "
                    f"stderr={proc.stderr.decode(errors='replace')}"
                )
            match = STATS.search(proc.stderr + proc.stdout)
            if not match:
                raise SystemExit(f"{name}: run {index + 1} missing statistics")
            current_stats = match.group(1)
            if stable_stats is None:
                stable_stats = current_stats
            elif current_stats != stable_stats:
                raise SystemExit(f"{name}: nondeterministic statistics: {stable_stats!r} != {current_stats!r}")
            memory = MEMORY.search(proc.stderr + proc.stdout)
            if memory:
                peak_rss.append(int(memory.group(1)))
            if index > 0:
                samples.append(elapsed)
        median_ms = statistics.median(samples) * 1000
        memory_text = f" peak_rss_kb={max(peak_rss)}" if peak_rss else ""
        print(f"{name}: result={'SAT' if expected_exit == 10 else 'UNSAT'} "
              f"median_ms={median_ms:.2f} n={len(samples)} exit={expected_exit}"
              f"{memory_text}")
        print(f"  stats: {stable_stats.decode('ascii')}")


if __name__ == "__main__":
    main()
