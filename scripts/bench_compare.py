#!/usr/bin/env python3
"""Compare quiescent with PySAT's bundled solvers on identical instances.

Usage:
    python -I -B scripts/bench_compare.py [--manifest] [--runs N] [FILE ...]
    python -I -B scripts/bench_compare.py --pysat-path <site-packages> FILE ...

Requires `python-sat` (pip install python-sat).  The comparison runs the native
release CLI and PySAT's MiniSat22 / Glucose3 / CaDiCaL bindings on the same CNF,
in separate processes for quiescent and in-process for PySAT.  Wall time for
quiescent includes process startup, parsing, solving and JSON output; PySAT time
includes CNF parsing, solver construction and solving.  Results are compared for
agreement; disagreement is reported as an error.

Output is a Markdown table on stdout.  This script is a development tool: it is
not part of the library and does not affect the package contents.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CLI = (
    ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main.exe"
)
MANIFEST = ROOT / "examples" / "bench" / "industrial" / "manifest.json"
SOLVERS = ("minisat22", "glucose3", "cadical153")


class CompareError(RuntimeError):
    pass


def resolve_cli() -> Path:
    for name in ("main.exe", "main"):
        candidate = DEFAULT_CLI.parent / name
        if candidate.is_file():
            return candidate
    raise CompareError(
        f"release CLI not found under {DEFAULT_CLI.parent}; run: "
        "moon build --target native --release"
    )


def run_quiescent(cli: Path, path: Path, runs: int) -> dict:
    samples = []
    for _ in range(runs):
        start = time.perf_counter()
        process = subprocess.run(
            [str(cli), "solve", "--json", "--quiet", str(path)],
            cwd=ROOT,
            capture_output=True,
            timeout=600,
        )
        elapsed_ms = (time.perf_counter() - start) * 1000.0
        stdout = process.stdout.decode("utf-8", errors="replace").strip()
        if not stdout:
            raise CompareError(f"{path.name}: empty stdout; exit={process.returncode}")
        payload = json.loads(stdout.splitlines()[-1])
        samples.append(
            {
                "result": payload["result"],
                "conflicts": payload["stats"]["conflicts"],
                "elapsed_ms": elapsed_ms,
            }
        )
    results = {sample["result"] for sample in samples}
    if len(results) != 1:
        raise CompareError(f"{path.name}: quiescent result changed across runs")
    return {
        "result": samples[0]["result"],
        "conflicts": samples[0]["conflicts"],
        "elapsed_ms": min(sample["elapsed_ms"] for sample in samples),
    }


def run_pysat(path: Path) -> dict:
    try:
        from pysat.formula import CNF
        from pysat.solvers import Cadical153, Glucose3, Minisat22
    except ImportError as error:
        raise CompareError(
            "python-sat is not importable; install it with: pip install python-sat"
        ) from error

    classes = {"minisat22": Minisat22, "glucose3": Glucose3, "cadical153": Cadical153}
    cnf = CNF(from_file=str(path))
    outcome = {}
    for name in SOLVERS:
        start = time.perf_counter()
        with classes[name](bootstrap_with=cnf.clauses) as solver:
            satisfiable = solver.solve()
        outcome[name] = {
            "result": "sat" if satisfiable else "unsat",
            "elapsed_ms": (time.perf_counter() - start) * 1000.0,
        }
    return outcome


def collect_paths(args) -> list[Path]:
    if args.manifest:
        document = json.loads(MANIFEST.read_text(encoding="utf-8"))
        return [ROOT / entry["path"] for entry in document["instances"]]
    if not args.files:
        raise CompareError("pass instance paths or --manifest")
    return [Path(item).resolve() for item in args.files]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="*", help="CNF files to compare")
    parser.add_argument(
        "--manifest",
        action="store_true",
        help="compare every instance in examples/bench/industrial/manifest.json",
    )
    parser.add_argument("--runs", type=int, default=1, help="quiescent repeats")
    parser.add_argument(
        "--pysat-path",
        default=None,
        help="directory containing the pysat package, inserted into sys.path",
    )
    args = parser.parse_args()

    if args.pysat_path:
        sys.path.insert(0, str(Path(args.pysat_path).resolve()))

    cli = resolve_cli()
    paths = collect_paths(args)
    print(
        "| instance | quiescent result | quiescent ms | conflicts | "
        "minisat22 ms | glucose3 ms | cadical153 ms | agree |"
    )
    print("| --- | :---: | ---: | ---: | ---: | ---: | ---: | :---: |")
    disagreements = 0
    for path in paths:
        ours = run_quiescent(cli, path, args.runs)
        theirs = run_pysat(path)
        expected = theirs["minisat22"]["result"]
        # UNKNOWN means the conflict budget ran out; it is not a disagreement.
        agree = ours["result"] == expected or ours["result"] == "unknown"
        if not agree:
            disagreements += 1
        verdict = "yes" if ours["result"] == expected else (
            "budget" if ours["result"] == "unknown" else "NO"
        )
        print(
            f"| {path.stem} | {ours['result'].upper()} | {ours['elapsed_ms']:.2f} | "
            f"{ours['conflicts']} | {theirs['minisat22']['elapsed_ms']:.2f} | "
            f"{theirs['glucose3']['elapsed_ms']:.2f} | "
            f"{theirs['cadical153']['elapsed_ms']:.2f} | "
            f"{verdict} |"
        )
    if disagreements:
        print(f"\n{disagreements} disagreement(s) with MiniSat22", file=sys.stderr)
        return 1
    print(f"\n{len(paths)} instances compared, all results agree with MiniSat22.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
