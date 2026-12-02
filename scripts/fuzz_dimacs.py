#!/usr/bin/env python3
"""Deterministic byte-level fuzzer for the quiescent DIMACS parser.

The fuzzer mutates DIMACS CNF files that live inside this repository and runs
``<cli> solve <mutated-file>`` in a subprocess.  Only the documented CLI exit
codes 1 (UNKNOWN), 2 (usage/parse/I/O error), 10 (SAT) and 20 (UNSAT) are
accepted.  A timeout, a negative exit status, a Windows exception status
(for example 0xC0000005) or any other exit code is treated as a failure.

The mutation schedule is driven by ``random.Random(seed)`` and the corpus is
processed in a fixed order, so a given (seed, corpus, iterations, timeout)
tuple produces the same sequence of mutated inputs.

On the first failure the script keeps a minimized reproduction under
``_build/graph-evidence/OPS-02/`` and exits with status 1.  A successful run
exits with status 0.  Configuration errors exit with status 2.

Usage:
    python -I -B scripts/fuzz_dimacs.py --iterations 2000 --seed 20261202
"""

from __future__ import annotations

import argparse
import json
import os
import random
import shlex
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EVIDENCE_DIR = ROOT / "_build" / "graph-evidence" / "OPS-02"

DEFAULT_SEED = 20261202
DEFAULT_ITERATIONS = 5000
DEFAULT_TIMEOUT = 10.0

ALLOWED_EXIT_CODES = (1, 2, 10, 20)

DEFAULT_CORPUS = (
    ROOT / "examples" / "formula.cnf",
    ROOT / "examples" / "formula_sat.cnf",
    ROOT / "examples" / "search.cnf",
)

CATEGORIES = (
    "insert",
    "delete",
    "replace",
    "truncate",
    "header",
    "oversized",
    "illegal",
    "newline",
)

# Bytes used by insertion/replacement.  Printable graph characters keep some
# mutants close to legal DIMACS, while the rest exercise diagnostics.
GRAPH_POOL = b"0123456789-+ cpnfx\r\n\t"
ILLEGAL_POOL = b"\x00\x01\x02\xff#@{}[]$%^&*()=;:'\",<>?/|\\`~_"


class UsageError(Exception):
    """Invalid command-line or corpus configuration."""


class MinimizeBudgetExceeded(Exception):
    """Internal control flow when the minimization budget is exhausted."""


def hex_status(code: int) -> str:
    """Render an exit status as unsigned hex, which makes Windows NTSTATUS
    values (for example 0xC0000005) readable in reports."""
    return f"0x{code & 0xFFFFFFFF:08X}"


def is_crash(code: int) -> bool:
    """True for POSIX signal-style negative codes and Windows exception
    statuses (any status with the high bit set)."""
    return code < 0 or (code & 0xFFFFFFFF) >= 0x80000000


def failure_kind(code: int | None) -> str | None:
    """Return a short failure label, or None when the exit code is accepted."""
    if code is None:
        return "timeout"
    if code in ALLOWED_EXIT_CODES:
        return None
    if is_crash(code):
        return "crash"
    return "unexpected-exit"


def resolve_cli(value: str | None) -> list[str]:
    """Resolve --cli to an argv prefix.

    An existing path is used verbatim.  Otherwise the value is split like a
    shell command, which makes it possible to run a wrapper without touching
    the real CLI, for example ``--cli "python custom_wrapper.py"``.
    """
    if value:
        candidate = Path(value).expanduser()
        if candidate.exists():
            return [str(candidate.resolve())]
        argv = shlex.split(value)
        if not argv:
            raise UsageError("--cli must not be empty")
        return argv

    candidates = (
        ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main.exe",
        ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main",
    )
    for path in candidates:
        if path.is_file():
            return [str(path)]
    raise UsageError(
        "release CLI not found; run `moon build --target native --release` "
        "or pass --cli PATH"
    )


def resolve_corpus(values: list[str]) -> list[Path]:
    """Expand and validate corpus arguments.

    Every resolved file must stay inside the repository and end in ``.cnf``.
    Directories are expanded recursively in sorted order.
    """
    raw = [Path(v) for v in values] if values else list(DEFAULT_CORPUS)
    files: list[Path] = []
    for item in raw:
        if not item.is_absolute():
            item = ROOT / item
        try:
            resolved = item.resolve(strict=True)
        except FileNotFoundError as exc:
            raise UsageError(f"corpus path does not exist: {item}") from exc
        try:
            resolved.relative_to(ROOT)
        except ValueError as exc:
            raise UsageError(
                f"corpus path must stay inside the repository: {resolved}"
            ) from exc
        if resolved.is_dir():
            # Re-resolve every expanded entry: a .cnf symlink inside the
            # repository may still point outside of it.
            for child in sorted(resolved.rglob("*.cnf")):
                try:
                    child_resolved = child.resolve(strict=True)
                except (OSError, RuntimeError) as exc:
                    raise UsageError(
                        f"cannot resolve corpus entry {child}: {exc}"
                    ) from exc
                try:
                    child_resolved.relative_to(ROOT)
                except ValueError as exc:
                    raise UsageError(
                        "expanded corpus file escapes the repository: "
                        f"{child_resolved}"
                    ) from exc
                files.append(child_resolved)
        elif resolved.is_file() and resolved.suffix.lower() == ".cnf":
            files.append(resolved)
        else:
            raise UsageError(f"corpus is not a .cnf file or directory: {resolved}")
    # Keep caller order but drop duplicate paths; default order is fixed.
    unique: list[Path] = []
    seen: set[Path] = set()
    for path in files:
        if path not in seen:
            seen.add(path)
            unique.append(path)
    if not unique:
        raise UsageError("corpus contains no .cnf files")
    return unique


def run_cli(argv: list[str], case_path: Path, timeout: float) -> int | None:
    """Run the CLI on one input.  Return the exit code, or None on timeout."""
    command = argv + ["solve", str(case_path)]
    try:
        completed = subprocess.run(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return None
    return completed.returncode


def _random_chunk(rng: random.Random, pool: bytes, low: int = 1, high: int = 8) -> bytes:
    length = rng.randint(low, high)
    return bytes(rng.choice(pool) for _ in range(length))


def mutate_insert(data: bytearray, rng: random.Random) -> None:
    pool = GRAPH_POOL + ILLEGAL_POOL
    position = rng.randrange(len(data) + 1)
    data[position:position] = _random_chunk(rng, pool)


def mutate_delete(data: bytearray, rng: random.Random) -> None:
    if not data:
        data.extend(b"x")
        return
    position = rng.randrange(len(data))
    length = rng.randint(1, min(16, len(data) - position))
    del data[position : position + length]


def mutate_replace(data: bytearray, rng: random.Random) -> None:
    if not data:
        data.extend(b"x")
    position = rng.randrange(len(data))
    pool = GRAPH_POOL + ILLEGAL_POOL
    replacement = data[position]
    for _ in range(8):
        candidate = rng.choice(pool)
        if candidate != replacement:
            replacement = candidate
            break
    data[position] = replacement


def mutate_truncate(data: bytearray, rng: random.Random) -> None:
    if len(data) >= 2:
        cut = rng.randrange(1, len(data))
        del data[cut:]
    else:
        data.extend(b"p cnf")


def mutate_header(data: bytearray, rng: random.Random) -> None:
    needle = b"p cnf"
    index = data.find(needle)
    if index < 0:
        position = rng.randrange(len(data) + 1)
        data[position:position] = b"p cn 1 1\n"
        return
    end = data.find(b"\n", index)
    if end < 0:
        end = len(data)
    mode = rng.randrange(6)
    if mode == 0:
        data[index : index + 1] = b"q"
    elif mode == 1:
        data[index + 2 : index + 5] = b"xyz"
    elif mode == 2:
        del data[index + 1 : index + 2]  # "pcnf"
    elif mode == 3:
        data[index:end] = b"p cnf -1 -1"
    elif mode == 4:
        data[index:end] = b"c header removed"
    else:
        # Drop the newline after the header so the first clause is glued onto
        # the declared counts token.
        if end < len(data):
            del data[end : end + 1]


def mutate_oversized(data: bytearray, rng: random.Random) -> None:
    digits = b"9" * rng.randint(20, 60)
    token = digits + b" 0\n"
    if rng.randrange(2) == 0:
        token = b"-" + token
    line_end = data.find(b"\n")
    if line_end < 0:
        data.extend(b"\n" + token)
    else:
        position = line_end + 1
        data[position:position] = token


def mutate_illegal(data: bytearray, rng: random.Random) -> None:
    position = rng.randrange(len(data) + 1)
    data[position:position] = _random_chunk(rng, ILLEGAL_POOL, 1, 4)


def mutate_newline(data: bytearray, rng: random.Random) -> None:
    newlines = [i for i, byte in enumerate(data) if byte == 0x0A]
    spaces = [i for i, byte in enumerate(data) if byte == 0x20]
    mode = rng.randrange(5)
    if mode == 0 and newlines:
        position = rng.choice(newlines)
        data[position : position + 1] = b"\r\n"
    elif mode == 1 and newlines:
        position = rng.choice(newlines)
        del data[position : position + 1]
    elif mode == 2 and spaces:
        position = rng.choice(spaces)
        data[position] = 0x0A
    elif mode == 3:
        data.extend(b"\r\n")
    elif newlines:
        for position in reversed(newlines):
            data[position] = 0x0D
    else:
        data[0:0] = b"\r\n"


MUTATORS = {
    "insert": mutate_insert,
    "delete": mutate_delete,
    "replace": mutate_replace,
    "truncate": mutate_truncate,
    "header": mutate_header,
    "oversized": mutate_oversized,
    "illegal": mutate_illegal,
    "newline": mutate_newline,
}


def apply_mutation(data: bytearray, category: str, rng: random.Random) -> None:
    MUTATORS[category](data, rng)


def minimize(
    data: bytes,
    predicate,
    budget_seconds: float,
    max_attempts: int = 400,
) -> tuple[bytes, int, bool]:
    """Greedy ddmin over byte chunks followed by a single-byte sweep.

    ``predicate`` must return True when the candidate still exhibits the
    failure.  Returns (minimized_bytes, attempts, budget_exhausted).
    """
    attempts = 0
    start_time = time.monotonic()

    def still_fails(candidate: bytes) -> bool:
        nonlocal attempts
        attempts += 1
        if attempts > max_attempts or time.monotonic() - start_time > budget_seconds:
            raise MinimizeBudgetExceeded
        return predicate(candidate)

    best = data
    exhausted = False
    try:
        if best:
            chunks = 2
            while len(best) >= 2:
                chunk_size = max(1, (len(best) + chunks - 1) // chunks)
                reduced = False
                for offset in range(0, len(best), chunk_size):
                    candidate = best[:offset] + best[offset + chunk_size :]
                    if candidate and still_fails(candidate):
                        best = candidate
                        chunks = max(chunks - 1, 2)
                        reduced = True
                        break
                if not reduced:
                    if chunks >= len(best):
                        break
                    chunks = min(chunks * 2, len(best))
        changed = True
        while changed and best:
            changed = False
            for offset in range(len(best)):
                candidate = best[:offset] + best[offset + 1 :]
                if candidate and still_fails(candidate):
                    best = candidate
                    changed = True
                    break
    except MinimizeBudgetExceeded:
        exhausted = True
    return best, attempts, exhausted


def describe_failure(code: int | None) -> dict:
    kind = failure_kind(code)
    info = {"kind": kind}
    if code is None:
        info["exit_code"] = None
    else:
        info["exit_code"] = code
        info["exit_code_hex"] = hex_status(code)
    return info


def write_failure_evidence(
    seed: int,
    iteration: int,
    category: str,
    corpus: Path,
    original: bytes,
    minimized: bytes,
    code: int | None,
    attempts: int,
    budget_exhausted: bool,
    keep_failures: bool,
) -> dict:
    EVIDENCE_DIR.mkdir(parents=True, exist_ok=True)
    stem = f"failure-seed{seed}-iter{iteration}-{category}"
    minimal_path = EVIDENCE_DIR / f"{stem}.cnf"
    minimal_path.write_bytes(minimized)
    evidence = {
        "seed": seed,
        "iteration": iteration,
        "category": category,
        "corpus": str(corpus),
        "original_bytes": len(original),
        "minimal_bytes": len(minimized),
        "minimize_attempts": attempts,
        "minimize_budget_exhausted": budget_exhausted,
        "minimal_repro": str(minimal_path),
        **describe_failure(code),
    }
    if keep_failures:
        original_path = EVIDENCE_DIR / f"{stem}-original.cnf"
        original_path.write_bytes(original)
        evidence["original_repro"] = str(original_path)
    metadata_path = EVIDENCE_DIR / f"{stem}.json"
    metadata_path.write_text(
        json.dumps(evidence, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    evidence["metadata"] = str(metadata_path)
    return evidence


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Deterministic byte-level mutation fuzzer for the quiescent "
            "DIMACS parser. On failure a minimized reproduction is written "
            "to _build/graph-evidence/OPS-02/ and the exit status is 1."
        )
    )
    parser.add_argument(
        "--iterations",
        type=int,
        default=DEFAULT_ITERATIONS,
        help=f"number of mutated inputs to run (default: {DEFAULT_ITERATIONS})",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=DEFAULT_SEED,
        help=f"deterministic RNG seed (default: {DEFAULT_SEED})",
    )
    parser.add_argument(
        "--cli",
        default=None,
        help=(
            "CLI to invoke; an existing path, or a command line split with "
            "shell quoting (default: _build/native/release/.../main)"
        ),
    )
    parser.add_argument(
        "--corpus",
        action="append",
        default=[],
        metavar="PATH",
        help=(
            "repository CNF file or directory; may be repeated "
            "(default: examples/formula.cnf, formula_sat.cnf, search.cnf)"
        ),
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=DEFAULT_TIMEOUT,
        metavar="SECONDS",
        help=f"per-case subprocess timeout (default: {DEFAULT_TIMEOUT})",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="print a single machine-readable JSON summary to stdout",
    )
    parser.add_argument(
        "--keep-failures",
        action="store_true",
        help="also keep the unminimized failing input on disk",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.iterations < 0:
        parser.error("--iterations must be non-negative")
    if args.timeout <= 0:
        parser.error("--timeout must be positive")

    started = time.monotonic()
    try:
        cli_argv = resolve_cli(args.cli)
        corpus = resolve_corpus(args.corpus)
    except UsageError as exc:
        print(f"fuzz-dimacs: error: {exc}", file=sys.stderr)
        return 2

    corpus_bytes: list[bytes] = []
    for path in corpus:
        try:
            corpus_bytes.append(path.read_bytes())
        except OSError as exc:
            print(f"fuzz-dimacs: error: cannot read {path}: {exc}", file=sys.stderr)
            return 2

    rng = random.Random(args.seed)
    category_counts = {name: 0 for name in CATEGORIES}
    exit_counts: dict[str, int] = {str(code): 0 for code in ALLOWED_EXIT_CODES}
    completed = 0
    failure = None
    minimized_path = None

    with tempfile.TemporaryDirectory(prefix="quiescent-dimacs-fuzz-") as tmp:
        case_path = Path(tmp) / "case.cnf"
        for iteration in range(args.iterations):
            corpus_path = corpus[iteration % len(corpus)]
            base = corpus_bytes[iteration % len(corpus)]
            category = CATEGORIES[iteration % len(CATEGORIES)]
            mutated = bytearray(base)
            apply_mutation(mutated, category, rng)
            category_counts[category] += 1
            for _ in range(rng.randint(0, 2)):
                extra = CATEGORIES[rng.randrange(len(CATEGORIES))]
                apply_mutation(mutated, extra, rng)
                category_counts[extra] += 1
            case_path.write_bytes(bytes(mutated))

            code = run_cli(cli_argv, case_path, args.timeout)
            if code is not None:
                exit_counts[str(code)] = exit_counts.get(str(code), 0) + 1
            kind = failure_kind(code)
            if kind is not None:
                failure = {
                    "iteration": iteration,
                    "category": category,
                    "corpus": str(corpus_path),
                    **describe_failure(code),
                }
                break
            completed += 1
            if not args.json and args.iterations >= 100:
                step = max(1, args.iterations // 10)
                if (iteration + 1) % step == 0:
                    print(
                        f"fuzz-dimacs: {iteration + 1}/{args.iterations} cases"
                        f" ({time.monotonic() - started:.1f}s)",
                        file=sys.stderr,
                    )

        if failure is not None:
            original = bytes(mutated)

            def predicate(candidate: bytes) -> bool:
                case_path.write_bytes(candidate)
                candidate_code = run_cli(cli_argv, case_path, args.timeout)
                return failure_kind(candidate_code) is not None

            budget = min(120.0, max(10.0, args.timeout * 8))
            minimized, attempts, exhausted = minimize(original, predicate, budget)
            evidence = write_failure_evidence(
                args.seed,
                failure["iteration"],
                failure["category"],
                corpus[failure["iteration"] % len(corpus)],
                original,
                minimized,
                code,
                attempts,
                exhausted,
                args.keep_failures,
            )
            minimized_path = evidence["minimal_repro"]
            failure.update(evidence)
            failure["minimized"] = len(minimized) < len(original)

    duration = time.monotonic() - started
    report = {
        "status": "failed" if failure is not None else "ok",
        "seed": args.seed,
        "iterations_requested": args.iterations,
        "iterations_completed": completed,
        "duration_seconds": round(duration, 3),
        "cli": cli_argv,
        "corpus": [str(path) for path in corpus],
        "timeout_seconds": args.timeout,
        "allowed_exit_codes": list(ALLOWED_EXIT_CODES),
        "exit_codes": exit_counts,
        "categories": category_counts,
        "failures": [failure] if failure is not None else [],
        "minimal_repro": minimized_path,
    }

    if args.json:
        # ASCII-escaped JSON keeps redirected output parseable even when the
        # Windows console code page is not UTF-8.
        print(json.dumps(report, indent=2, ensure_ascii=True))
    else:
        if failure is None:
            print(
                "fuzz-dimacs: OK "
                f"seed={args.seed} cases={completed} duration={duration:.1f}s "
                f"exit_codes={exit_counts} categories={category_counts}"
            )
        else:
            print(
                "fuzz-dimacs: FAILED "
                f"seed={args.seed} iteration={failure['iteration']} "
                f"kind={failure['kind']} exit={failure.get('exit_code')} "
                f"minimal_repro={failure['minimal_repro']}",
                file=sys.stderr,
            )

    return 1 if failure is not None else 0


if __name__ == "__main__":
    sys.exit(main())
